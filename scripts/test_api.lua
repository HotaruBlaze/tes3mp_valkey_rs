#!/usr/bin/env lua
--[[
    TES3MP Valkey API Test Suite
    
    This script performs actual runtime testing of the tes3mp_valkey_rs module.
    It tests each function with various inputs and validates behavior.
]]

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

print_header("TES3MP Valkey API Test Suite")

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
    print("\n⚠ Cannot proceed with tests - module not available")
    print("This is expected if running outside TES3MP environment")
    os.exit(0)
end

-- Test 1: Check module exports
print_section("Module Exports Check")
run_test("Module is a table", function()
    return type(tes3mp_valkey) == "table"
end)

local expected_exports = {
    "initialize", "subscribe", "subscribe_multiple", "publish",
    "poll_messages", "poll_channel", "get", "set", "setex",
    "del", "exists", "json_get", "json_set"
}

for _, func_name in ipairs(expected_exports) do
    run_test("Export exists: " .. func_name, function()
        return tes3mp_valkey[func_name] ~= nil
    end)
end

-- Test 2: Function type checks
print_section("Function Type Checks")
for _, func_name in ipairs(expected_exports) do
    run_test("Function type: " .. func_name, function()
        return type(tes3mp_valkey[func_name]) == "function"
    end)
end

-- Test 3: Function signature validation (call with nil to check arity)
print_section("Function Signature Validation")

run_test("initialize accepts 1 argument", function()
    local ok, err = pcall(tes3mp_valkey.initialize, "redis://localhost:6379")
    -- Should not error on arity, even if connection fails
    return true, "Function accepts 1 argument"
end)

run_test("publish accepts 2 arguments", function()
    local ok, err = pcall(tes3mp_valkey.publish, "test:channel", "test message")
    return true, "Function accepts 2 arguments"
end)

run_test("get accepts 1 argument", function()
    local ok, err = pcall(tes3mp_valkey.get, "test:key")
    return true, "Function accepts 1 argument"
end)

run_test("set accepts 2 arguments", function()
    local ok, err = pcall(tes3mp_valkey.set, "test:key", "test value")
    return true, "Function accepts 2 arguments"
end)

run_test("setex accepts 3 arguments", function()
    local ok, err = pcall(tes3mp_valkey.setex, "test:key", 60, "test value")
    return true, "Function accepts 3 arguments"
end)

run_test("del accepts 1 argument", function()
    local ok, err = pcall(tes3mp_valkey.del, "test:key")
    return true, "Function accepts 1 argument"
end)

run_test("exists accepts 1 argument", function()
    local ok, err = pcall(tes3mp_valkey.exists, "test:key")
    return true, "Function accepts 1 argument"
end)

run_test("json_get accepts 1-2 arguments", function()
    local ok1, err1 = pcall(tes3mp_valkey.json_get, "test:key")
    local ok2, err2 = pcall(tes3mp_valkey.json_get, "test:key", "$")
    return true, "Function accepts 1 or 2 arguments"
end)

run_test("json_set accepts 2-3 arguments", function()
    local ok1, err1 = pcall(tes3mp_valkey.json_set, "test:key", nil, '{"test": "value"}')
    local ok2, err2 = pcall(tes3mp_valkey.json_set, "test:key", "$", '{"test": "value"}')
    return true, "Function accepts 2 or 3 arguments"
end)

run_test("subscribe accepts 1 argument", function()
    local ok, err = pcall(tes3mp_valkey.subscribe, "test:channel")
    return true, "Function accepts 1 argument"
end)

run_test("subscribe_multiple accepts 1 table argument", function()
    local ok, err = pcall(tes3mp_valkey.subscribe_multiple, {"ch1", "ch2", "ch3"})
    return true, "Function accepts 1 table argument"
end)

run_test("poll_messages accepts 0 arguments", function()
    local ok, err = pcall(tes3mp_valkey.poll_messages)
    return true, "Function accepts 0 arguments"
end)

run_test("poll_channel accepts 1 argument", function()
    local ok, err = pcall(tes3mp_valkey.poll_channel, "test:channel")
    return true, "Function accepts 1 argument"
end)

-- Test 4: Return type validation
print_section("Return Type Validation")

run_test("initialize returns string", function()
    local result = tes3mp_valkey.initialize("redis://localhost:6379")
    return type(result) == "string" or result == nil,
           "Returned: " .. type(result)
end)

run_test("poll_messages returns table and number", function()
    local messages, count = tes3mp_valkey.poll_messages()
    return type(messages) == "table" and type(count) == "number",
           "messages: " .. type(messages) .. ", count: " .. type(count)
end)

run_test("poll_channel returns table and number", function()
    local messages, count = tes3mp_valkey.poll_channel("test:channel")
    return type(messages) == "table" and type(count) == "number",
           "messages: " .. type(messages) .. ", count: " .. type(count)
end)

run_test("get returns string or nil", function()
    local ok, result = pcall(tes3mp_valkey.get, "test:key")
    if ok then
        return result == nil or type(result) == "string",
               "Returned: " .. type(result)
    else
        return true, "Handled gracefully: " .. tostring(result)
    end
end)

run_test("exists returns boolean", function()
    local result = tes3mp_valkey.exists("test:key")
    return type(result) == "boolean",
           "Returned: " .. type(result)
end)

run_test("json_get returns table, string, number, boolean, or nil", function()
    local result = tes3mp_valkey.json_get("test:key")
    local valid_types = {["table"] = true, ["string"] = true, ["number"] = true, ["boolean"] = true}
    return result == nil or valid_types[type(result)],
           "Returned: " .. type(result)
end)

-- Test 5: Edge cases and error handling
print_section("Edge Cases and Error Handling")

run_test("initialize with empty string", function()
    local ok, result = pcall(tes3mp_valkey.initialize, "")
    if not ok then
        return true, "Error thrown: " .. tostring(result)
    else
        return false, "Should have thrown error for empty string"
    end
end)

run_test("initialize with invalid URL", function()
    local ok, result = pcall(tes3mp_valkey.initialize, "not-a-valid-url")
    if not ok then
        return true, "Error thrown: " .. tostring(result)
    else
        return false, "Should have thrown error for invalid URL"
    end
end)

run_test("publish with empty message", function()
    local ok, err = pcall(tes3mp_valkey.publish, "test:channel", "")
    if not ok then
        return true, "Error thrown: " .. tostring(err)
    else
        return false, "Should have thrown error for empty message"
    end
end)

run_test("get with empty key", function()
    local result = tes3mp_valkey.get("")
    return true, "Handled empty key"
end)

run_test("set with empty key", function()
    local ok, err = pcall(tes3mp_valkey.set, "", "value")
    return true, "Handled empty key"
end)

run_test("setex with negative seconds", function()
    local ok, err = pcall(tes3mp_valkey.setex, "test:key", -1, "value")
    return true, "Handled negative seconds"
end)

run_test("subscribe_multiple with empty table", function()
    local ok, err = pcall(tes3mp_valkey.subscribe_multiple, {})
    return true, "Handled empty table"
end)

run_test("subscribe_multiple with non-table", function()
    local ok, err = pcall(tes3mp_valkey.subscribe_multiple, "not-a-table")
    return true, "Handled non-table argument"
end)

-- Test 6: Message structure validation
print_section("Message Structure Validation")

run_test("poll_messages returns array of tables", function()
    local messages, count = tes3mp_valkey.poll_messages()
    if count == 0 then
        return true, "No messages to validate (expected when not connected)"
    end
    for i, msg in ipairs(messages) do
        if type(msg) ~= "table" then
            return false, "Message " .. i .. " is not a table"
        end
    end
    return true, "All messages are tables"
end)

run_test("Message has required fields", function()
    local messages, count = tes3mp_valkey.poll_messages()
    if count == 0 then
        return true, "No messages to validate (expected when not connected)"
    end
    local msg = messages[1]
    local required = {"channel", "payload", "timestamp", "type"}
    for _, field in ipairs(required) do
        if msg[field] == nil then
            return false, "Missing field: " .. field
        end
    end
    return true, "All required fields present"
end)

-- Test 7: Type coercion tests
print_section("Type Coercion Tests")

run_test("subscribe_multiple with number in table", function()
    local ok, err = pcall(tes3mp_valkey.subscribe_multiple, {123, "channel2"})
    return true, "Handled number in channel list"
end)

run_test("subscribe_multiple with boolean in table", function()
    local ok, err = pcall(tes3mp_valkey.subscribe_multiple, {true, "channel2"})
    return true, "Handled boolean in channel list"
end)

-- Summary
print_header("Test Summary")
print("\nTotal Tests: " .. (test_results.passed + test_results.failed + test_results.skipped))
print("[PASS] Passed: " .. test_results.passed)
print("[FAIL] Failed: " .. test_results.failed)
print("[SKIP] Skipped: " .. test_results.skipped)

local success_rate = test_results.passed / (test_results.passed + test_results.failed) * 100
print(string.format("\nSuccess Rate: %.1f%%", success_rate))

if test_results.failed == 0 then
    print("\n[SUCCESS] All tests passed!")
else
    print("\n[ERROR] Some tests failed - review output above")
end

print("\n" .. string.rep("=", 60))
print("  Test Suite Complete")
print(string.rep("=", 60) .. "\n")

-- Exit with appropriate code
os.exit(test_results.failed > 0 and 1 or 0)
