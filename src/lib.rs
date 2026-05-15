use mlua::{Lua, Table, UserData, Value as LuaValue, Error as LuaError};
use redis::AsyncCommands;
use std::sync::Arc;
use tokio::sync::{Mutex, RwLock};
use futures::StreamExt;
use std::fs::OpenOptions;
use std::io::Write;
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, Ordering};
use std::collections::HashMap;
use serde::{Serialize, Deserialize};

type LuaResult<T> = Result<T, LuaError>;

static DEBUG_MODE: AtomicBool = AtomicBool::new(false);

fn log_msg(msg: &str, level: LogMessageLevel) {
    let should_log = match level {
        LogMessageLevel::Initialization => true,
        LogMessageLevel::Debug => DEBUG_MODE.load(Ordering::Relaxed),
    };

    if !should_log {
        return;
    }

    eprintln!("[TES3MP Valkey] {}", msg);
    
    if let Ok(mut file) = OpenOptions::new()
        .create(true)
        .append(true)
        .open("valkey_plugin.log")
    {
        let timestamp = chrono::Local::now().format("%Y-%m-%d %H:%M:%S");
        let _ = writeln!(file, "[{}] {}", timestamp, msg);
        let _ = file.flush();
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum LogMessageLevel {
    Initialization,
    Debug,
}

fn log_init(msg: &str) {
    log_msg(msg, LogMessageLevel::Initialization);
}

fn log_debug(msg: &str) {
    log_msg(msg, LogMessageLevel::Debug);
}

async fn ping_connection<C>(conn: &mut C) -> redis::RedisResult<String> 
where
    C: redis::aio::ConnectionLike + Send + Sync,
{
    redis::cmd("PING").query_async(conn).await
}

static GLOBAL_RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();

#[derive(Debug, Clone, Serialize, Deserialize)]
struct ValkeyMessage {
    channel: String,
    payload: String,
    timestamp: i64,
    message_type: String,
}

struct ChannelState {
    message_queue: Arc<Mutex<Vec<ValkeyMessage>>>,
}

struct GlobalState {
    initialized: Arc<RwLock<bool>>,
    client: Arc<Mutex<Option<redis::Client>>>,
    connection_manager: Arc<Mutex<Option<redis::aio::ConnectionManager>>>,
    channels: Arc<RwLock<HashMap<String, Arc<ChannelState>>>>,
    username: Arc<RwLock<Option<String>>>,
    password: Arc<RwLock<Option<String>>>,
    rootpath: Arc<RwLock<Option<String>>>,
}

impl UserData for GlobalState {}

fn get_rootpath_key(rootpath: &Option<String>, key: &str) -> String {
    if let Some(ref rp) = rootpath {
        format!("{}_{}", rp, key)
    } else {
        key.to_string()
    }
}

fn get_runtime_handle() -> tokio::runtime::Handle {
    GLOBAL_RUNTIME.get_or_init(|| {
        log_debug("Creating global Tokio runtime");
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .worker_threads(4)
            .thread_name("tes3mp-valkey")
            .build()
            .expect("Failed to create Tokio runtime")
    }).handle().clone()
}

async fn subscribe_to_channel(
    client: redis::Client,
    channel_name: String,
    message_queue: Arc<Mutex<Vec<ValkeyMessage>>>,
) -> redis::RedisResult<()> {
    log_debug(&format!("Opening subscriber connection for channel: {}", channel_name));
    
    let mut sub_conn = client.get_multiplexed_async_connection().await?;
    
    log_debug(&format!("Subscriber connection established for {}, validating with PING", channel_name));
    let response = ping_connection(&mut sub_conn).await?;
    log_debug(&format!("Subscriber PING verified for {}: {}", channel_name, response));
    
    let mut pubsub = client.get_async_pubsub().await?;

    pubsub.subscribe(channel_name.clone()).await?;
    log_debug(&format!("Successfully subscribed to channel: {}", channel_name));
    
    let channel_for_log = channel_name.clone();
    let queue = message_queue.clone();

    tokio::spawn(async move {
        let mut stream = pubsub.on_message();
        log_debug(&format!("Subscriber ready for channel: {}", channel_for_log));
        
        while let Some(msg) = stream.next().await {
            let text: String = match msg.get_payload() {
                Ok(p) => p,
                Err(e) => {
                    log_debug(&format!("Error getting payload: {}", e));
                    continue;
                }
            };

            // Log immediately
            log_debug(&format!("Received message on {}: {}", channel_for_log, text));
            log_debug(&format!("[{}] {} -> {}", chrono::Utc::now(), channel_for_log, text));

            // Move a clone into the queue
            let valkey_msg = ValkeyMessage {
                channel: channel_for_log.clone(),
                payload: text.clone(),
                timestamp: chrono::Utc::now().timestamp(),
                message_type: "raw".to_string(),
            };

            let mut q = queue.lock().await;
            q.push(valkey_msg);
        }
    });
    
    Ok(())
}

#[mlua::lua_module]
fn libtes3mp_valkey_rs(lua: &Lua) -> mlua::Result<Table<'_>> {
    log_debug("TES3MP Valkey plugin loaded");
    
    let exports = lua.create_table()?;
    
    let _handle = get_runtime_handle();
    
    let state = Arc::new(GlobalState {
        initialized: Arc::new(RwLock::new(false)),
        client: Arc::new(Mutex::new(None)),
        connection_manager: Arc::new(Mutex::new(None)),
        channels: Arc::new(RwLock::new(HashMap::new())),
        username: Arc::new(RwLock::new(None)),
        password: Arc::new(RwLock::new(None)),
        rootpath: Arc::new(RwLock::new(None)),
    });
    
    lua.set_app_data(state.clone());

    let init_state = state.clone();
    let initialize = lua.create_function(move |_lua: &Lua, (url, username, password, rootpath): (String, Option<String>, Option<String>, Option<String>)| -> LuaResult<String> {
        let inner_state = init_state.clone();
        let handle = get_runtime_handle();
        
        log_debug(&format!("Lua called initialize({}, username={:?}, password={:?}, rootpath={:?})", url, username, password, rootpath));
        
        // Handle empty URL - throw Lua error
        if url.trim().is_empty() {
            log_debug("Empty URL provided");
            return Err(LuaError::RuntimeError("Redis URL cannot be empty".to_string()));
        }
        
        let result = handle.block_on(async move {
            // Build URL with credentials if provided
            let full_url = if let (Some(ref user), Some(ref _pass)) = (&username, &password) {
                // Parse the base URL and insert credentials
                if url.contains('@') {
                    url.clone()
                } else {
                    if let Some(at_pos) = url.find("://") {
                        let scheme = &url[..at_pos + 3];
                        let rest = &url[at_pos + 3..];
                        format!("{}:{}@{}", scheme, user, rest)
                    } else {
                        url.clone()
                    }
                }
            } else {
                url.clone()
            };
            
            log_debug(&format!("Connecting to {}", full_url));
            
            let client = redis::Client::open(full_url.as_str())
                .map_err(|e| LuaError::RuntimeError(format!("Connection error: {}", e)))?;
            
            let conn = client.get_connection_manager().await
                .map_err(|e| LuaError::RuntimeError(format!("Connection manager error: {}", e)))?;
            
            log_debug("Testing connection with PING");
            let mut test_conn = conn.clone();
            let response = ping_connection(&mut test_conn).await
                .map_err(|e| LuaError::RuntimeError(format!("PING failed - connection invalid: {}", e)))?;
            log_debug(&format!("Connection established successfully (PING verified: {})", response));
            
            *inner_state.client.lock().await = Some(client);
            *inner_state.connection_manager.lock().await = Some(conn);
            *inner_state.username.write().await = username;
            *inner_state.password.write().await = password;
            *inner_state.rootpath.write().await = rootpath;
            *inner_state.initialized.write().await = true;
            
            log_debug("Valkey plugin fully initialized");
            
            Ok::<_, LuaError>("OK".to_string())
        });
        
        // Throw Lua error for connection failures
        result.map_err(|e| {
            log_debug(&format!("initialize returned: {}", e));
            LuaError::RuntimeError(format!("Connection error: {}", e))
        })
    })?;

    let sub_state = state.clone();
    let subscribe = lua.create_function(move |_lua: &Lua, channel: String| -> LuaResult<()> {
        let inner_state = sub_state.clone();
        let handle = get_runtime_handle();
        
        let result = handle.block_on(async move {
            let client_opt = inner_state.client.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let client = client_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_channel = get_rootpath_key(&rootpath, &channel);
            let channel_for_log = prefixed_channel.clone();
            
            let message_queue = Arc::new(Mutex::new(Vec::new()));
            
            subscribe_to_channel(client, prefixed_channel.clone(), message_queue.clone()).await
                .map_err(|e| LuaError::RuntimeError(format!("Subscribe error: {}", e)))?;
            
            let channel_state = Arc::new(ChannelState {
                message_queue,
            });
            
            // Store with original channel name for lookup
            inner_state.channels.write().await.insert(channel.clone(), channel_state);
            log_debug(&format!("Channel '{}' registered in state", channel_for_log));
            
            Ok::<_, LuaError>(())
        });
        
        result
    })?;

    let sub_all_state = state.clone();
    let subscribe_multiple = lua.create_function(move |_lua: &Lua, channels_table: Table| -> LuaResult<()> {
        let inner_state = sub_all_state.clone();
        let handle = get_runtime_handle();
        
        let mut channels: Vec<String> = Vec::new();
        for pair in channels_table.pairs::<mlua::Value, mlua::Value>() {
            match pair {
                Ok((_, value)) => {
                    if let Some(s) = value_to_string(value) {
                        channels.push(s);
                    }
                }
                Err(_) => continue,
            }
        }
        
        let result = handle.block_on(async move {
            let client_opt = inner_state.client.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let client = client_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            for channel in channels {
                let prefixed_channel = get_rootpath_key(&rootpath, &channel);
                let message_queue = Arc::new(Mutex::new(Vec::new()));
                
                subscribe_to_channel(client.clone(), prefixed_channel.clone(), message_queue.clone()).await
                    .map_err(|e| LuaError::RuntimeError(format!("Subscribe error for '{}': {}", prefixed_channel, e)))?;
                
                let channel_state = Arc::new(ChannelState {
                    message_queue,
                });
                
                // Store with original channel name for lookup
                inner_state.channels.write().await.insert(channel.clone(), channel_state);
                log_debug(&format!("Channel '{}' registered in state", prefixed_channel));
            }
            
            Ok::<_, LuaError>(())
        });
        
        result
    })?;

    let pub_state = state.clone();
    let publish = lua.create_function(move |_lua: &Lua, (channel, message): (String, String)| -> LuaResult<i64> {
        // Validate empty message
        if message.trim().is_empty() {
            return Err(LuaError::RuntimeError("Message cannot be empty".to_string()));
        }
        
        let inner_state = pub_state.clone();
        let handle = get_runtime_handle();
        
        let result = handle.block_on(async move {
            let conn_mgr_opt = inner_state.connection_manager.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let mut conn = conn_mgr_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_channel = get_rootpath_key(&rootpath, &channel);
            let channel_for_log = prefixed_channel.clone();
            let msg_for_log = message.clone();
            
            log_debug(&format!("Publishing to channel '{}'", channel_for_log));
            let subscribers: i64 = conn.publish(channel_for_log.as_str(), msg_for_log.as_str()).await
                .map_err(|e| LuaError::RuntimeError(format!("Publish error to '{}': {}", channel_for_log, e)))?;
            
            log_debug(&format!("PUBLISH SUCCESS to '{}' - Subscribers: {}", channel_for_log, subscribers));
            
            Ok(subscribers)
        });
        
        result
    })?;

    let poll_state = state.clone();
    let poll_messages = lua.create_function(move |lua: &Lua, ()| -> LuaResult<(Table<'_>, usize)> {
        let inner_state = poll_state.clone();
        let handle = get_runtime_handle();
        
        let all_messages: Vec<ValkeyMessage> = handle.block_on(async {
            let mut all = Vec::new();
            let channels = inner_state.channels.read().await;
            
            for (channel_name, channel_state) in channels.iter() {
                let mut queue = channel_state.message_queue.lock().await;
                let msgs = std::mem::take(&mut *queue);
                log_debug(&format!("Polling channel '{}': {} message(s)", channel_name, msgs.len()));
                all.extend(msgs);
            }
            
            all
        });
        
        let result = lua.create_table()?;
        for (i, msg) in all_messages.iter().enumerate() {
            let msg_table = lua.create_table()?;
            msg_table.set("channel", msg.channel.clone())?;
            msg_table.set("payload", msg.payload.clone())?;
            msg_table.set("timestamp", msg.timestamp)?;
            msg_table.set("type", msg.message_type.clone())?;
            result.set(i + 1, msg_table)?;
        }
        
        Ok((result, all_messages.len()))
    })?;

    let poll_channel_state = state.clone();
    let poll_channel = lua.create_function(move |lua: &Lua, channel: String| -> LuaResult<(Table<'_>, usize)> {
        let inner_state = poll_channel_state.clone();
        let handle = get_runtime_handle();
        
        let messages = handle.block_on(async {
            let channels = inner_state.channels.read().await;
            
            if let Some(channel_state) = channels.get(&channel) {
                let mut queue = channel_state.message_queue.lock().await;
                log_debug(&format!("Polling specific channel '{}': {} message(s)", channel, queue.len()));
                std::mem::take(&mut *queue)
            } else {
                log_debug(&format!("Channel '{}' not found for polling", channel));
                Vec::new()
            }
        });
        
        let result = lua.create_table()?;
        for (i, msg) in messages.iter().enumerate() {
            let msg_table = lua.create_table()?;
            msg_table.set("channel", msg.channel.clone())?;
            msg_table.set("payload", msg.payload.clone())?;
            msg_table.set("timestamp", msg.timestamp)?;
            msg_table.set("type", msg.message_type.clone())?;
            result.set(i + 1, msg_table)?;
        }
        
        Ok((result, messages.len()))
    })?;

    let get_state = state.clone();
    let get_valkey = lua.create_function(move |_lua: &Lua, key: String| -> LuaResult<Option<String>> {
        let inner_state = get_state.clone();
        let handle = get_runtime_handle();
        
        let result = handle.block_on(async move {
            let conn_mgr_opt = inner_state.connection_manager.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let mut conn = conn_mgr_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_key = get_rootpath_key(&rootpath, &key);
            let key_for_log = prefixed_key.clone();
            
            // Handle Redis errors gracefully by returning nil instead of throwing
            let value: Option<String> = match conn.get(key_for_log.as_str()).await {
                Ok(v) => v,
                Err(e) => {
                    log_debug(&format!("GET error for '{}': {} - returning nil", key_for_log, e));
                    return Ok(None);
                }
            };
            
            Ok(value)
        });
        
        result
    })?;

    let set_state = state.clone();
    let set_valkey = lua.create_function(move |_lua: &Lua, (key, value): (String, String)| -> LuaResult<()> {
        let inner_state = set_state.clone();
        let handle = get_runtime_handle();
        
        let result = handle.block_on(async move {
            let conn_mgr_opt = inner_state.connection_manager.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let mut conn = conn_mgr_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_key = get_rootpath_key(&rootpath, &key);
            let key_for_log = prefixed_key.clone();
            let value_for_log = value.clone();
            
            conn.set::<_, _, ()>(key_for_log.as_str(), value_for_log.as_str()).await
                .map_err(|e| LuaError::RuntimeError(format!("SET error for '{}': {}", key_for_log, e)))?;
            
            log_debug(&format!("SET success for '{}'", key_for_log));
            
            Ok(())
        });
        
        result
    })?;

    let setex_state = state.clone();
    let setex_valkey = lua.create_function(move |_lua: &Lua, (key, seconds, value): (String, i64, String)| -> LuaResult<()> {
        let inner_state = setex_state.clone();
        let handle = get_runtime_handle();
        
        let result = handle.block_on(async move {
            let conn_mgr_opt = inner_state.connection_manager.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let mut conn = conn_mgr_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_key = get_rootpath_key(&rootpath, &key);
            let key_for_log = prefixed_key.clone();
            let seconds_for_log = seconds;
            
            conn.set_ex::<_, _, ()>(key_for_log.as_str(), value.as_str(), seconds_for_log as u64).await
                .map_err(|e| LuaError::RuntimeError(format!("SETEX error for '{}': {}", key_for_log, e)))?;
            
            log_debug(&format!("SETEX success for '{}' (TTL: {}s)", key_for_log, seconds_for_log));
            
            Ok(())
        });
        
        result
    })?;

    let del_state = state.clone();
    let del_valkey = lua.create_function(move |_lua: &Lua, key: String| -> LuaResult<i32> {
        let inner_state = del_state.clone();
        let handle = get_runtime_handle();
        
        let result = handle.block_on(async move {
            let conn_mgr_opt = inner_state.connection_manager.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let mut conn = conn_mgr_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_key = get_rootpath_key(&rootpath, &key);
            let key_for_log = prefixed_key.clone();
            
            let count: i32 = conn.del(key_for_log.as_str()).await
                .map_err(|e| LuaError::RuntimeError(format!("DEL error for '{}': {}", key_for_log, e)))?;
            
            log_debug(&format!("DEL success: {} key(s) deleted", count));
            
            Ok(count)
        });
        
        result
    })?;

    let exists_state = state.clone();
    let exists_valkey = lua.create_function(move |_lua: &Lua, key: String| -> LuaResult<bool> {
        let inner_state = exists_state.clone();
        let handle = get_runtime_handle();
        
        let result = handle.block_on(async move {
            let conn_mgr_opt = inner_state.connection_manager.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let mut conn = conn_mgr_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_key = get_rootpath_key(&rootpath, &key);
            let key_for_log = prefixed_key.clone();
            
            let exists: bool = conn.exists(key_for_log.as_str()).await
                .map_err(|e| LuaError::RuntimeError(format!("EXISTS error for '{}': {}", key_for_log, e)))?;
            
            Ok(exists)
        });
        
        result
    })?;

    let json_get_state = state.clone();
    let json_get = lua.create_function(move |lua: &Lua, (key, path): (String, Option<String>)| -> LuaResult<LuaValue> {
        let inner_state = json_get_state.clone();
        let handle = get_runtime_handle();
        let path_str = path.unwrap_or_else(|| "$".to_string());
        
        let result: LuaResult<Option<String>> = handle.block_on(async move {
            let conn_mgr_opt = inner_state.connection_manager.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let mut conn = conn_mgr_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_key = get_rootpath_key(&rootpath, &key);
            let key_for_log = prefixed_key.clone();
            
            let json_result: Option<String> = redis::cmd("JSON.GET")
                .arg(key_for_log.as_str())
                .arg(path_str.as_str())
                .query_async(&mut conn)
                .await
                .map_err(|e| LuaError::RuntimeError(format!("JSON.GET error for '{}': {}", key_for_log, e)))?;
            
            Ok(json_result)
        });
        
        let json_str = result?;
        
        if let Some(json_str) = json_str {
            match serde_json::from_str::<serde_json::Value>(&json_str) {
                Ok(parsed) => {
                    match parsed {
                        serde_json::Value::Object(map) => {
                            let table = lua.create_table()?;
                                for (k, v) in map {
                                    match v {
                                        serde_json::Value::String(s) => {
                                            table.set(k, lua.create_string(s)?)?;
                                        }
                                        serde_json::Value::Number(n) => {
                                            if let Some(f) = n.as_f64() {
                                                table.set(k, f)?;
                                            } else if let Some(i) = n.as_i64() {
                                                table.set(k, i)?;
                                            }
                                        }
                                        serde_json::Value::Bool(b) => {
                                            table.set(k, b)?;
                                        }
                                        serde_json::Value::Array(arr) => {
                                            let arr_table = lua.create_table()?;
                                            for (i, item) in arr.iter().enumerate() {
                                                match item {
                                                    serde_json::Value::String(s) => {
                                                        arr_table.set(i + 1, lua.create_string(s.as_str())?)?;
                                                    }
                                                    serde_json::Value::Number(n) => {
                                                        if let Some(f) = n.as_f64() {
                                                            arr_table.set(i + 1, f)?;
                                                        }
                                                    }
                                                    serde_json::Value::Bool(b) => {
                                                        arr_table.set(i + 1, *b)?;
                                                    }
                                                    _ => {}
                                                }
                                            }
                                            table.set(k, arr_table)?;
                                        }
                                        serde_json::Value::Null => {
                                            table.set(k, LuaValue::Nil)?;
                                        }
                                        serde_json::Value::Object(_) => {
                                            table.set(k, LuaValue::Nil)?;
                                        }
                                    }
                                }
                            Ok(LuaValue::Table(table))
                        }
                        serde_json::Value::Array(arr) => {
                            // If array has exactly one element, return that element directly
                            // This handles JSONPath queries that return single values wrapped in arrays
                            if arr.len() == 1 {
                                match &arr[0] {
                                    serde_json::Value::String(s) => Ok(LuaValue::String(lua.create_string(s.as_str())?)),
                                    serde_json::Value::Number(n) => {
                                        if let Some(f) = n.as_f64() {
                                            Ok(LuaValue::Number(f))
                                        } else if let Some(i) = n.as_i64() {
                                            Ok(LuaValue::Number(i as f64))
                                        } else {
                                            Ok(LuaValue::Nil)
                                        }
                                    }
                                    serde_json::Value::Bool(b) => Ok(LuaValue::Boolean(*b)),
                                    serde_json::Value::Null => Ok(LuaValue::Nil),
                                    serde_json::Value::Object(map) => {
                                        let table = lua.create_table()?;
                                        for (k, v) in map {
                                            match v {
                                                serde_json::Value::String(s) => {
                                                    table.set(k.clone(), lua.create_string(s)?)?;
                                                }
                                                serde_json::Value::Number(n) => {
                                                    if let Some(f) = n.as_f64() {
                                                        table.set(k.clone(), f)?;
                                                    } else if let Some(i) = n.as_i64() {
                                                        table.set(k.clone(), i)?;
                                                    }
                                                }
                                                serde_json::Value::Bool(b) => {
                                                    table.set(k.clone(), *b)?;
                                                }
                                                serde_json::Value::Array(inner_arr) => {
                                                    let arr_table = lua.create_table()?;
                                                    for (i, item) in inner_arr.iter().enumerate() {
                                                        match item {
                                                            serde_json::Value::String(s) => {
                                                                arr_table.set(i + 1, lua.create_string(s.as_str())?)?;
                                                            }
                                                            serde_json::Value::Number(n) => {
                                                                if let Some(f) = n.as_f64() {
                                                                    arr_table.set(i + 1, f)?;
                                                                }
                                                            }
                                                            serde_json::Value::Bool(b) => {
                                                                arr_table.set(i + 1, *b)?;
                                                            }
                                                            _ => {}
                                                        }
                                                    }
                                                    table.set(k.clone(), arr_table)?;
                                                }
                                                serde_json::Value::Null => {
                                                    table.set(k.clone(), LuaValue::Nil)?;
                                                }
                                                serde_json::Value::Object(_) => {
                                                    table.set(k.clone(), LuaValue::Nil)?;
                                                }
                                            }
                                        }
                                        Ok(LuaValue::Table(table))
                                    }
                                    serde_json::Value::Array(inner_arr) => {
                                        let table = lua.create_table()?;
                                        for (i, v) in inner_arr.iter().enumerate() {
                                            match v {
                                                serde_json::Value::String(s) => {
                                                    table.set(i + 1, lua.create_string(s.as_str())?)?;
                                                }
                                                serde_json::Value::Number(n) => {
                                                    if let Some(f) = n.as_f64() {
                                                        table.set(i + 1, f)?;
                                                    }
                                                }
                                                serde_json::Value::Bool(b) => {
                                                    table.set(i + 1, *b)?;
                                                }
                                                _ => {}
                                            }
                                        }
                                        Ok(LuaValue::Table(table))
                                    }
                                }
                            } else {
                                // Multiple elements - return as array table
                                let table = lua.create_table()?;
                                for (i, v) in arr.iter().enumerate() {
                                    match v {
                                        serde_json::Value::String(s) => {
                                            table.set(i + 1, lua.create_string(s.as_str())?)?;
                                        }
                                        serde_json::Value::Number(n) => {
                                            if let Some(f) = n.as_f64() {
                                                table.set(i + 1, f)?;
                                            }
                                        }
                                        serde_json::Value::Bool(b) => {
                                            table.set(i + 1, *b)?;
                                        }
                                        _ => {}
                                    }
                                }
                                Ok(LuaValue::Table(table))
                            }
                        }
                        serde_json::Value::String(s) => Ok(LuaValue::String(lua.create_string(s)?)),
                        serde_json::Value::Number(n) => {
                            if let Some(f) = n.as_f64() {
                                Ok(LuaValue::Number(f))
                            } else if let Some(i) = n.as_i64() {
                                Ok(LuaValue::Number(i as f64))
                            } else {
                                Ok(LuaValue::Nil)
                            }
                        }
                        serde_json::Value::Bool(b) => Ok(LuaValue::Boolean(b)),
                        serde_json::Value::Null => Ok(LuaValue::Nil),
                    }
                }
                Err(_) => Ok(LuaValue::String(lua.create_string(json_str.as_str())?)),
            }
        } else {
            Ok(LuaValue::Nil)
        }
    })?;

    let json_set_state = state.clone();
    let json_set = lua.create_function(move |_lua: &Lua, (key, path, value): (String, Option<String>, String)| -> LuaResult<()> {
        let inner_state = json_set_state.clone();
        let handle = get_runtime_handle();
        let path_str = path.unwrap_or_else(|| "$".to_string());
        
        let result = handle.block_on(async move {
            let conn_mgr_opt = inner_state.connection_manager.lock().await.clone();
            let rootpath = inner_state.rootpath.read().await.clone();
            
            let mut conn = conn_mgr_opt.ok_or_else(|| {
                LuaError::RuntimeError("Valkey not initialized. Call initialize() first.".to_string())
            })?;
            
            let prefixed_key = get_rootpath_key(&rootpath, &key);
            let key_for_log = prefixed_key.clone();
            
            redis::cmd("JSON.SET")
                .arg(key_for_log.as_str())
                .arg(path_str.as_str())
                .arg(value.as_str())
                .query_async::<()>(&mut conn)
                .await
                .map_err(|e| LuaError::RuntimeError(format!("JSON.SET error for '{}': {}", key_for_log, e)))?;
            
            log_debug(&format!("JSON.SET success for '{}'", key_for_log));
            
            Ok(())
        });
        
        result
    })?;

    let set_debug = lua.create_function(move |_lua: &Lua, enabled: bool| -> LuaResult<()> {
        let previous = DEBUG_MODE.swap(enabled, Ordering::Relaxed);
        log_init(&format!("Debug mode: {} -> {}", previous, enabled));
        Ok(())
    })?;

    let get_debug = lua.create_function(move |_lua: &Lua, ()| -> LuaResult<bool> {
        Ok(DEBUG_MODE.load(Ordering::Relaxed))
    })?;

    let username_state = state.clone();
    let get_username = lua.create_function(move |_lua: &Lua, ()| -> LuaResult<Option<String>> {
        let handle = get_runtime_handle();
        let state_clone = username_state.clone();
        Ok(handle.block_on(async move {
            state_clone.username.read().await.clone()
        }))
    })?;

    let password_state = state.clone();
    let get_password = lua.create_function(move |_lua: &Lua, ()| -> LuaResult<Option<String>> {
        let handle = get_runtime_handle();
        let state_clone = password_state.clone();
        Ok(handle.block_on(async move {
            state_clone.password.read().await.clone()
        }))
    })?;

    let rootpath_state = state.clone();
    let get_rootpath = lua.create_function(move |_lua: &Lua, ()| -> LuaResult<Option<String>> {
        let handle = get_runtime_handle();
        let state_clone = rootpath_state.clone();
        Ok(handle.block_on(async move {
            state_clone.rootpath.read().await.clone()
        }))
    })?;

    let set_rootpath_state = state.clone();
    let set_rootpath = lua.create_function(move |_lua: &Lua, rootpath: Option<String>| -> LuaResult<()> {
        let handle = get_runtime_handle();
        let state_clone = set_rootpath_state.clone();
        handle.block_on(async move {
            *state_clone.rootpath.write().await = rootpath.clone();
            log_debug(&format!("Rootpath set to: {:?}", rootpath));
            Ok(())
        })
    })?;

    exports.set("initialize", initialize)?;
    exports.set("subscribe", subscribe)?;
    exports.set("subscribe_multiple", subscribe_multiple)?;
    exports.set("publish", publish)?;
    exports.set("poll_messages", poll_messages)?;
    exports.set("poll_channel", poll_channel)?;
    exports.set("get", get_valkey)?;
    exports.set("set", set_valkey)?;
    exports.set("setex", setex_valkey)?;
    exports.set("del", del_valkey)?;
    exports.set("exists", exists_valkey)?;
    exports.set("json_get", json_get)?;
    exports.set("json_set", json_set)?;
    exports.set("set_debug", set_debug)?;
    exports.set("get_debug", get_debug)?;
    exports.set("get_username", get_username)?;
    exports.set("get_password", get_password)?;
    exports.set("get_rootpath", get_rootpath)?;
    exports.set("set_rootpath", set_rootpath)?;

    Ok(exports)
}

fn value_to_string(value: mlua::Value) -> Option<String> {
    match value {
        mlua::Value::String(s) => s.to_str().ok().map(|s| s.to_string()),
        mlua::Value::Number(n) => Some(n.to_string()),
        mlua::Value::Integer(i) => Some(i.to_string()),
        mlua::Value::Boolean(b) => Some(b.to_string()),
        _ => None,
    }
}