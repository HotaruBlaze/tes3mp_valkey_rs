--[[
    TES3MP Valkey Bridge - Type Definitions
    
    This file provides type hints and documentation for the tes3mp_valkey_rs module.
    Use this for IDE autocomplete and reference.
    
    Module: tes3mp_valkey_rs
]]

---@class ValkeyMessage
---@field channel string The channel name the message was received on
---@field payload string The message content
---@field timestamp number Unix timestamp when the message was received
---@field type string The message type (typically "raw")

---@class tes3mp_valkey_rs
local M = {}

--[[
    Initialize the Valkey/Redis connection.
    
    This function establishes a connection to the Valkey server and performs
    a PING test to verify connectivity. The connection is established asynchronously.
    
    @param url string - The connection URL (e.g., "redis://127.0.0.1:6379")
    @return string - Returns "Initializing connection" immediately, actual connection happens asynchronously
    
    @usage
    local valkey = require("tes3mp_valkey_rs")
    valkey.initialize("redis://127.0.0.1:6379")
]]
function M.initialize(url) end

--[[
    Subscribe to a single Valkey pub/sub channel.
    
    Messages received on this channel will be queued and can be retrieved
    using poll_messages() or poll_channel().
    
    @param channel string - The channel name to subscribe to
    @return nil
    
    @usage
    valkey.subscribe("chat:global")
]]
function M.subscribe(channel) end

--[[
    Subscribe to multiple Valkey pub/sub channels at once.
    
    @param channels table - A table/array of channel names to subscribe to
    @return nil
    
    @usage
    valkey.subscribe_multiple({"chat:global", "chat:local", "events:player"})
]]
function M.subscribe_multiple(channels) end

--[[
    Publish a message to a Valkey pub/sub channel.
    
    @param channel string - The channel name to publish to
    @param message string - The message content to publish
    @return nil
    
    @usage
    valkey.publish("chat:global", "Hello from TES3MP!")
]]
function M.publish(channel, message) end

--[[
    Poll all queued messages from all subscribed channels.
    
    This function retrieves all pending messages from all subscribed channels
    and clears the message queue. Each message is returned as a table with
    channel, payload, timestamp, and type fields.
    
    @return table messages - Array of ValkeyMessage tables
    @return number count - The number of messages retrieved
    
    @usage
    local messages, count = valkey.poll_messages()
    for i, msg in ipairs(messages) do
        print(msg.channel, msg.payload, msg.timestamp)
    end
]]
function M.poll_messages() end

--[[
    Poll queued messages from a specific channel.
    
    This function retrieves all pending messages from a specific channel
    and clears that channel's message queue.
    
    @param channel string - The channel name to poll
    @return table messages - Array of ValkeyMessage tables
    @return number count - The number of messages retrieved
    
    @usage
    local messages, count = valkey.poll_channel("chat:global")
]]
function M.poll_channel(channel) end

--[[
    Get a value from Valkey by key.
    
    @param key string - The key to retrieve
    @return string|nil value - The value if found, nil otherwise
    
    @usage
    local value = valkey.get("player:123:name")
    if value then
        print("Player name:", value)
    end
]]
function M.get(key) end

--[[
    Set a value in Valkey.
    
    @param key string - The key to set
    @param value string - The value to store
    @return nil
    
    @usage
    valkey.set("player:123:name", "PlayerName")
]]
function M.set(key, value) end

--[[
    Set a value in Valkey with an expiration time (TTL).
    
    @param key string - The key to set
    @param seconds number - Time-to-live in seconds
    @param value string - The value to store
    @return nil
    
    @usage
    valkey.setex("session:123", 3600, "active")  -- Expires in 1 hour
]]
function M.setex(key, seconds, value) end

--[[
    Delete a key from Valkey.
    
    @param key string - The key to delete
    @return nil
    
    @usage
    valkey.del("player:123:name")
]]
function M.del(key) end

--[[
    Check if a key exists in Valkey.
    
    @param key string - The key to check
    @return boolean exists - True if the key exists, false otherwise
    
    @usage
    if valkey.exists("player:123:name") then
        print("Player name is stored")
    end
]]
function M.exists(key) end

--[[
    Get a JSON value from Valkey.
    
    This function retrieves a JSON value from Valkey and automatically
    converts it to appropriate Lua types (tables, strings, numbers, booleans).
    
    @param key string - The key to retrieve
    @param path string|nil - Optional JSONPath expression (defaults to "$" for root)
    @return table|string|number|boolean|nil - The parsed JSON value or nil if not found
    
    @usage
    -- Get entire JSON object
    local data = valkey.json_get("player:123:stats")
    
    -- Get specific field using JSONPath
    local health = valkey.json_get("player:123:stats", "$.health")
]]
function M.json_get(key, path) end

--[[
    Set a JSON value in Valkey.
    
    @param key string - The key to set
    @param path string|nil - Optional JSONPath expression (defaults to "$" for root)
    @param value string - The JSON string to store
    @return nil
    
    @usage
    -- Set entire JSON object
    valkey.json_set("player:123:stats", nil, '{"health": 100, "mana": 50}')
    
    -- Set specific field using JSONPath
    valkey.json_set("player:123:stats", "$.health", '150')
]]
function M.json_set(key, path, value) end

--[[
    Unsubscribe a specific callback from a channel.
    
    @param subscriberId string - The subscriber ID returned by subscribe()
    @return nil
    
    @usage
    local id = valkey.subscribe("chat:global", function(msg) print(msg) end)
    valkey.unsubscribe(id)
]]
function M.unsubscribe(subscriberId) end

--[[
    Poll for messages and route them to registered subscribers.
    
    This function is typically called automatically by the timer.
    It retrieves messages from Valkey and dispatches them to callbacks.
    
    @return nil
    
    @usage
    valkey.poll()  -- Usually called by timer
]]
function M.poll() end

--[[
    Close the Valkey connection and cleanup resources.
    
    Stops the polling timer and clears all subscribers.
    
    @return nil
    
    @usage
    valkey.close()
]]
function M.close() end

--[[
    Get list of active subscribers (for debugging).
    
    @return table subscribers - Array of subscriber info tables with id, name, channel fields
    
    @usage
    local subs = valkey.getSubscribers()
    for _, sub in ipairs(subs) do
        print(sub.id, sub.name, sub.channel)
    end
]]
function M.getSubscribers() end

--[[
    Start the polling timer.
    
    Begins automatic polling for messages at 1-second intervals.
    
    @return boolean success - True if started, false if already running or not initialized
    
    @usage
    valkey.start()
]]
function M.start() end

--[[
    Stop the polling timer.
    
    Stops automatic polling for messages.
    
    @return boolean success - True if stopped, false if already stopped
    
    @usage
    valkey.stop()
]]
function M.stop() end

return M
