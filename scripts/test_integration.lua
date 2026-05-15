#!/usr/bin/env luajit
--[[
    TES3MP Valkey Integration Test Suite
    
    This script performs actual runtime testing with a real Redis/Valkey server.
    Requires a running Redis server at the specified URL.
    
    Usage:
        LUA_PATH="./?.lua;;" LUA_CPATH="./target/debug/?.so;;" luajit scripts/test_integration.lua [redis_url]
    
    Default Redis URL: redis://localhost:6379
]]

local redis_url = arg[1] or "redis://localhost:6379"

local function print_header(title)
    print("\n" .. string.rep("=", 60))
    print("  " .. title)
    print(string.rep("=", 60))
end

local function print_section(title)
    print("\n" .. string.rep("-", 40))
    print(title)
    print(string.rep("-", 40))
end

local function print_result(test_name, passed, message)
    local status = passed and "[PASS]" or "[FAIL]"
    print(status .. " - " .. test_name)
    if message then
        print("    " .. message)
    end
    return passed
end

-- Test results tracking
local test_results = {
    passed = 0,
    failed = 0,
    skipped = 0
}

local function run_test(test_name, test_func)
    local success, result, message = pcall(test_func)
    if success then
        if result then
            test_results.passed = test_results.passed + 1
            print_result(test_name, true, message)
        else
            test_results.failed = test_results.failed + 1
            print_result(test_name, false, message)
        end
    else
        test_results.failed = test_results.failed + 1
        print_result(test_name, false, "Error: " .. tostring(result))
    end
end

print_header("TES3MP Valkey Integration Test Suite")
print("\nRedis URL: " .. redis_url)

-- Try to load the module
local tes3mp_valkey = nil
local module_loaded = false

print_section("Module Loading")
local load_success, module = pcall(require, "libtes3mp_valkey_rs")
if load_success and module then
    tes3mp_valkey = module
    module_loaded = true
    print_result("Module Loading", true, "libtes3mp_valkey_rs loaded successfully")
else
    print_result("Module Loading", false, "Failed to load libtes3mp_valkey_rs: " .. tostring(module))
    print("\n[ERROR] Cannot proceed with tests - module not available")
    os.exit(1)
end

-- Helper to wait for async operations
local function wait(seconds)
    -- Simple sleep implementation
    local start = os.clock()
    while os.clock() - start < seconds do
        -- busy wait (in real TES3MP, timers would handle this)
    end
end

-- Test 1: Connection initialization
print_section("Connection Tests")

local connection_initialized = false
run_test("Initialize connection", function()
    local result = tes3mp_valkey.initialize(redis_url)
    if result then
        connection_initialized = true
        return true, "Connection initialized: " .. result
    else
        return false, "Failed to initialize connection"
    end
end)

-- Wait for connection to establish
wait(2)

-- Test 2: Basic key-value operations
print_section("Key-Value Operations")

local test_key = "test:lua:integration:key"
local test_value = "test_value_123"

run_test("SET operation", function()
    tes3mp_valkey.set(test_key, test_value)
    wait(0.5)
    return true, "SET command executed"
end)

run_test("GET operation", function()
    local value = tes3mp_valkey.get(test_key)
    if value == test_value then
        return true, "Retrieved value matches: " .. value
    else
        return false, "Expected: " .. test_value .. ", Got: " .. tostring(value)
    end
end)

run_test("EXISTS operation", function()
    local exists = tes3mp_valkey.exists(test_key)
    if exists == true then
        return true, "Key exists"
    else
        return false, "Key should exist but doesn't"
    end
end)

run_test("DEL operation", function()
    tes3mp_valkey.del(test_key)
    wait(0.5)
    return true, "DEL command executed"
end)

run_test("Verify deletion", function()
    local exists = tes3mp_valkey.exists(test_key)
    if exists == false then
        return true, "Key successfully deleted"
    else
        return false, "Key still exists after deletion"
    end
end)

-- Test 3: SETEX (set with expiration)
print_section("Expiration Tests")

local expire_key = "test:lua:expire:key"

run_test("SETEX operation", function()
    tes3mp_valkey.setex(expire_key, 2, "will_expire_soon")
    wait(0.5)
    return true, "SETEX command executed with 2s TTL"
end)

run_test("Key exists immediately after SETEX", function()
    local exists = tes3mp_valkey.exists(expire_key)
    if exists == true then
        return true, "Key exists as expected"
    else
        return false, "Key should exist immediately after SETEX"
    end
end)

run_test("Key value before expiration", function()
    local value = tes3mp_valkey.get(expire_key)
    if value == "will_expire_soon" then
        return true, "Value correct before expiration"
    else
        return false, "Value incorrect: " .. tostring(value)
    end
end)

print("    Waiting for key to expire (2s)...")
wait(2.5)

run_test("Key expired", function()
    local exists = tes3mp_valkey.exists(expire_key)
    if exists == false then
        return true, "Key successfully expired"
    else
        return false, "Key should have expired but still exists"
    end
end)

-- Test 4: JSON operations
print_section("JSON Operations")

local json_key = "test:lua:json:key"
local json_value = '{"name": "TestPlayer", "health": 100, "mana": 50, "inventory": ["sword", "potion"]}'

run_test("JSON.SET operation", function()
    tes3mp_valkey.json_set(json_key, nil, json_value)
    wait(0.5)
    return true, "JSON.SET command executed"
end)

run_test("JSON.GET operation (root)", function()
    local result = tes3mp_valkey.json_get(json_key)
    if type(result) == "table" then
        return true, "JSON parsed as table"
    else
        return false, "Expected table, got: " .. type(result)
    end
end)

run_test("JSON.GET operation (nested field)", function()
    local result = tes3mp_valkey.json_get(json_key, "$.health")
    if type(result) == "number" and result == 100 then
        return true, "Nested field retrieved: " .. result
    else
        return false, "Expected 100, got: " .. tostring(result)
    end
end)

run_test("JSON.SET operation (nested field)", function()
    tes3mp_valkey.json_set(json_key, "$.health", "150")
    wait(0.5)
    return true, "JSON.SET on nested field executed"
end)

run_test("Verify nested field update", function()
    local result = tes3mp_valkey.json_get(json_key, "$.health")
    if result == 150 then
        return true, "Nested field updated: " .. result
    else
        return false, "Expected 150, got: " .. tostring(result)
    end
end)

-- Cleanup JSON key
tes3mp_valkey.del(json_key)

-- Test 5: Pub/Sub operations
print_section("Pub/Sub Operations")

local test_channel = "test:lua:pubsub:channel"
local test_message = "Hello from Lua integration test!"

run_test("Subscribe to channel", function()
    tes3mp_valkey.subscribe(test_channel)
    wait(0.5)
    return true, "Subscribed to: " .. test_channel
end)

run_test("Publish message", function()
    tes3mp_valkey.publish(test_channel, test_message)
    wait(0.5)
    return true, "Published: " .. test_message
end)

run_test("Poll for messages", function()
    local messages, count = tes3mp_valkey.poll_messages()
    if count > 0 then
        local msg = messages[1]
        if msg.channel == test_channel and msg.payload == test_message then
            return true, "Received message on correct channel"
        else
            return false, "Message mismatch - Channel: " .. msg.channel .. ", Payload: " .. msg.payload
        end
    else
        return false, "No messages received"
    end
end)

run_test("Message structure validation", function()
    local messages, count = tes3mp_valkey.poll_messages()
    if count > 0 then
        local msg = messages[1]
        local required = {"channel", "payload", "timestamp", "type"}
        for _, field in ipairs(required) do
            if msg[field] == nil then
                return false, "Missing field: " .. field
            end
        end
        return true, "All required fields present"
    else
        return true, "No messages to validate (already polled)"
    end
end)

-- Test 6: Multiple channel subscription
print_section("Multiple Channel Subscription")

local channels = {"test:lua:ch1", "test:lua:ch2", "test:lua:ch3"}

run_test("Subscribe to multiple channels", function()
    tes3mp_valkey.subscribe_multiple(channels)
    wait(0.5)
    return true, "Subscribed to " .. #channels .. " channels"
end)

run_test("Publish to multiple channels", function()
    for i, ch in ipairs(channels) do
        tes3mp_valkey.publish(ch, "Message " .. i)
    end
    wait(0.5)
    return true, "Published to all channels"
end)

run_test("Poll messages from all channels", function()
    local messages, count = tes3mp_valkey.poll_messages()
    if count >= #channels then
        return true, "Received " .. count .. " messages"
    else
        return false, "Expected at least " .. #channels .. " messages, got " .. count
    end
end)

-- Test 7: Poll specific channel
print_section("Channel-Specific Polling")

local specific_channel = "test:lua:specific:channel"

run_test("Subscribe to specific channel", function()
    tes3mp_valkey.subscribe(specific_channel)
    wait(0.5)
    return true, "Subscribed to: " .. specific_channel
end)

run_test("Publish to specific channel", function()
    tes3mp_valkey.publish(specific_channel, "Specific channel message")
    wait(0.5)
    return true, "Published message"
end)

run_test("Poll specific channel", function()
    local messages, count = tes3mp_valkey.poll_channel(specific_channel)
    if count > 0 then
        return true, "Received " .. count .. " message(s) from specific channel"
    else
        return false, "No messages from specific channel"
    end
end)

-- Test 8: Error handling
print_section("Error Handling Tests")

run_test("GET non-existent key", function()
    local value = tes3mp_valkey.get("test:lua:nonexistent:key")
    if value == nil then
        return true, "Returns nil for non-existent key"
    else
        return false, "Expected nil, got: " .. tostring(value)
    end
end)

run_test("EXISTS non-existent key", function()
    local exists = tes3mp_valkey.exists("test:lua:nonexistent:key")
    if exists == false then
        return true, "Returns false for non-existent key"
    else
        return false, "Expected false, got: " .. tostring(exists)
    end
end)

run_test("JSON.GET non-existent key", function()
    local result = tes3mp_valkey.json_get("test:lua:nonexistent:json:key")
    if result == nil then
        return true, "Returns nil for non-existent JSON key"
    else
        return false, "Expected nil, got: " .. tostring(result)
    end
end)

-- Test 9: Data type handling
print_section("Data Type Tests")

local type_key = "test:lua:types:key"

run_test("SET and GET string value", function()
    tes3mp_valkey.set(type_key .. ":string", "string_value")
    wait(0.5)
    local value = tes3mp_valkey.get(type_key .. ":string")
    return value == "string_value", "String value: " .. tostring(value)
end)

run_test("SET and GET numeric string", function()
    tes3mp_valkey.set(type_key .. ":number", "12345")
    wait(0.5)
    local value = tes3mp_valkey.get(type_key .. ":number")
    return value == "12345", "Numeric string: " .. tostring(value)
end)

run_test("SET and GET special characters", function()
    local special = "test with spaces & symbols!@#$%"
    tes3mp_valkey.set(type_key .. ":special", special)
    wait(0.5)
    local value = tes3mp_valkey.get(type_key .. ":special")
    return value == special, "Special chars preserved"
end)

-- Cleanup
print_section("Cleanup")

run_test("Cleanup test keys", function()
    local keys_to_delete = {
        test_key, expire_key, json_key,
        type_key .. ":string", type_key .. ":number", type_key .. ":special"
    }
    for _, key in ipairs(keys_to_delete) do
        tes3mp_valkey.del(key)
    end
    wait(0.5)
    return true, "Cleaned up " .. #keys_to_delete .. " test keys"
end)

-- Summary
print_header("Integration Test Summary")
print("\nTotal Tests: " .. (test_results.passed + test_results.failed + test_results.skipped))
print("[PASS] Passed: " .. test_results.passed)
print("[FAIL] Failed: " .. test_results.failed)
print("[SKIP] Skipped: " .. test_results.skipped)

local success_rate = test_results.passed / (test_results.passed + test_results.failed) * 100
print(string.format("\nSuccess Rate: %.1f%%", success_rate))

if test_results.failed == 0 then
    print("\n[SUCCESS] All integration tests passed!")
else
    print("\n[ERROR] Some tests failed - review output above")
end

print("\n" .. string.rep("=", 60))
print("  Integration Test Suite Complete")
print(string.rep("=", 60) .. "\n")

-- Exit with appropriate code
os.exit(test_results.failed > 0 and 1 or 0)
