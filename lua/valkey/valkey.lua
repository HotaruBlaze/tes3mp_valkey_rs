local tes3mp_redis = require("libtes3mp_valkey_rs")

local Valkey = {}

Valkey.version = "v1.0.0"
Valkey.scriptName = "Valkey"
Valkey.debugMode = false
Valkey.maxMessageLength = 2048

-- Internal state
local redisInitialized = false
local redisUrl = ""
local lastMessage = ""
local subscriberCounter = 0

-- Channel -> List of callbacks
local channelCallbacks = {}

-- Track which channels are subscribed to
local subscribedChannels = {}

-- Timer ID for polling
local ValkeyTimerId = nil

-- Helper function for logging
local function ValkeyLog(msg)
    tes3mp.LogMessage(enumerations.log.INFO, "[Valkey] " .. msg)
    if Valkey.debugMode then
        print("[Valkey] " .. msg)
    end
end

-- Initialize Valkey connection
-- config table can contain:
--   url: Redis connection URL (default: "redis://localhost:6379")
--   username: Username for ACL authentication (optional)
--   password: Password for ACL authentication (optional)
--   rootpath: Prefix for all keys/channels (optional, e.g., "tes3mp_1")
Valkey.initialize = function(config)
    if redisInitialized then
        ValkeyLog("Valkey is already initialized")
        return true
    end

    config = config or {}
    redisUrl = config.url or "redis://localhost:6379"
    local username = config.username
    local password = config.password
    local rootpath = config.rootpath
    
    ValkeyLog("Initializing Valkey connection to: " .. redisUrl)
    if rootpath then
        ValkeyLog("Using rootpath: " .. rootpath)
    end
    
    local initResult = tes3mp_redis.initialize(redisUrl, username, password, rootpath)
    
    if initResult then
        ValkeyLog("Valkey initialized successfully")
        redisInitialized = true
        return true
    else
        ValkeyLog("ERROR: Failed to initialize Valkey")
        return false
    end
end

-- Subscribe to a channel with a callback
-- Returns a subscriber ID for later unregistration
Valkey.subscribe = function(channel, callback, subscriberName)
    if not redisInitialized then
        ValkeyLog("ERROR: Valkey not initialized, cannot subscribe")
        return nil
    end

    -- Generate unique subscriber ID
    subscriberCounter = subscriberCounter + 1
    local subscriberId = (subscriberName or "unknown") .. "-" .. subscriberCounter

    -- Add callback to channel registry
    if channelCallbacks[channel] == nil then
        channelCallbacks[channel] = {}
    end
    
    table.insert(channelCallbacks[channel], {
        id = subscriberId,
        name = subscriberName or "unknown",
        callback = callback
    })

    -- Subscribe to channel if not already subscribed (call Rust library)
    if subscribedChannels[channel] == nil then
        subscribedChannels[channel] = true
        local result = tes3mp_redis.subscribe(channel)
        if result then
            ValkeyLog("Subscribed to channel: " .. channel .. " (Rust: " .. tostring(result) .. ")")
        else
            ValkeyLog("Subscribed to channel: " .. channel)
        end
    end

    ValkeyLog("Registered subscriber " .. subscriberId .. " for channel: " .. channel)
    return subscriberId
end

-- Unsubscribe a specific callback
Valkey.unsubscribe = function(subscriberId)
    local found = false
    
    for channel, callbacks in pairs(channelCallbacks) do
        for i = #callbacks, 1, -1 do
            if callbacks[i].id == subscriberId then
                table.remove(callbacks, i)
                found = true
                ValkeyLog("Unsubscribed " .. subscriberId .. " from channel: " .. channel)
                
                -- If no more callbacks for this channel, unsubscribe from Redis
                if #callbacks == 0 then
                    subscribedChannels[channel] = nil
                    ValkeyLog("No more subscribers for channel: " .. channel)
                end
                break
            end
        end
        if found then
            break
        end
    end
    
    if not found then
        ValkeyLog("WARNING: Subscriber " .. subscriberId .. " not found")
    end
end

-- Publish to a channel
Valkey.publish = function(channel, message)
    if not redisInitialized then
        ValkeyLog("ERROR: Valkey not initialized, cannot publish")
        return false
    end
    
    if string.len(message) > Valkey.maxMessageLength then
        ValkeyLog("SendSystemMessage was skipped due to message length exceeding limit.")
        return false
    end
    
    if message ~= lastMessage then
        tes3mp_redis.publish(channel, message)
        lastMessage = message
        return true
    end
    
    return false
end

-- Poll for messages and route to subscribers
Valkey.poll = function()
    if not redisInitialized then
        return
    end
    
    local messages, count = tes3mp_redis.poll_messages()
    if count > 0 then
        ValkeyLog("Received " .. count .. " message(s) from Valkey")
        
        for i = 1, #messages do
            local msg = messages[i]
            local channel = msg.channel
            local payload = msg.payload
            
            -- Create a unique key for deduplication
            local messageKey = channel .. ":" .. payload
            
            if messageKey ~= lastMessage then
                if Valkey.debugMode then
                    print("ValkeyDebug [" .. channel .. "]: " .. payload)
                end
                
                -- Route message only to callbacks registered for this specific channel
                if channelCallbacks[channel] ~= nil then
                    for _, subscriber in ipairs(channelCallbacks[channel]) do
                        local success, err = pcall(subscriber.callback, payload, msg)
                        if not success then
                            ValkeyLog("ERROR in callback " .. subscriber.id .. ": " .. tostring(err))
                        end
                    end
                else
                    if Valkey.debugMode then
                        ValkeyLog("No subscribers for channel: " .. channel)
                    end
                end
                
                lastMessage = messageKey
            end
        end
    end
    
    -- Restart timer
    if ValkeyTimerId ~= nil then
        tes3mp.RestartTimer(ValkeyTimerId, time.seconds(1))
    end
end

-- Close connection
Valkey.close = function()
    if ValkeyTimerId ~= nil then
        tes3mp.StopTimer(ValkeyTimerId)
        ValkeyTimerId = nil
    end
    
    if redisInitialized then
        ValkeyLog("Closing Valkey connection")
        redisInitialized = false
        channelCallbacks = {}
        subscribedChannels = {}
    end
end

-- Get list of active subscribers (for debugging)
Valkey.getSubscribers = function()
    local subscribers = {}
    
    for channel, callbacks in pairs(channelCallbacks) do
        for _, subscriber in ipairs(callbacks) do
            table.insert(subscribers, {
                id = subscriber.id,
                name = subscriber.name,
                channel = channel
            })
        end
    end
    
    return subscribers
end

-- Start the polling timer
Valkey.start = function()
    if not redisInitialized then
        ValkeyLog("ERROR: Cannot start, Valkey not initialized")
        return false
    end
    
    if ValkeyTimerId == nil then
        ValkeyTimerId = tes3mp.CreateTimer("OnValkeyUpdate", time.seconds(1))
        tes3mp.StartTimer(ValkeyTimerId)
        ValkeyLog("Valkey polling started")
        return true
    else
        ValkeyLog("Valkey polling already started")
        return false
    end
end

-- Stop the polling timer
Valkey.stop = function()
    if ValkeyTimerId ~= nil then
        tes3mp.StopTimer(ValkeyTimerId)
        ValkeyTimerId = nil
        ValkeyLog("Valkey polling stopped")
        return true
    else
        ValkeyLog("Valkey polling already stopped")
        return false
    end
end

-- Register the timer callback
customEventHooks.registerValidator(
    "OnServerInit",
    function()
        -- Auto-initialize if config is available
        -- This allows scripts to call Valkey.initialize() later
        ValkeyLog(Valkey.version .. " Loaded")
    end
)

customEventHooks.registerValidator(
    "OnServerExit",
    function()
        Valkey.close()
    end
)

-- Register the polling function
function OnValkeyUpdate()
    Valkey.poll()
end

return Valkey
