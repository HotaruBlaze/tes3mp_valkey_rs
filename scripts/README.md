# TES3MP Valkey Testing Suite

This directory contains testing scripts for the TES3MP Valkey bridge module.

## Overview

The testing suite provides three levels of validation:

1. **API Validation** (`validate_api.lua`) - Static analysis comparing Rust exports, Lua wrapper, and type definitions
2. **Unit Tests** (`test_api.lua`) - Runtime testing of function signatures and return types
3. **Integration Tests** (`test_integration.lua`) - Full end-to-end testing with a real Redis server

## Running the Tests

### Prerequisites

- Compiled Rust module: `target/debug/libtes3mp_valkey_rs.so`
- LuaJIT (for testing)
- Redis/Valkey server (for integration tests)


**Checks performed:**
- All Rust exports have type definitions
- No extra functions in type definitions
- Lua wrapper uses correct Rust functions
- Parameter signature matching
- Return type validation

### Unit Tests

Tests function signatures and return types without requiring a Redis server:

```bash
LUA_PATH="./?.lua;;" LUA_CPATH="./target/debug/?.so;;" luajit scripts/test_api.lua
```

**Test coverage:**
- Module loading and exports
- Function type checks
- Function signature validation
- Return type validation
- Edge cases and error handling
- Message structure validation
- Type coercion tests

### Integration Tests

Full end-to-end testing with a real Redis server:

```bash
LUA_PATH="./?.lua;;" LUA_CPATH="./target/debug/?.so;;" luajit scripts/test_integration.lua [redis_url]
```

Default Redis URL: `redis://localhost:6379`

**Test coverage:**
- Connection initialization
- Key-value operations (SET, GET, DEL, EXISTS)
- Expiration operations (SETEX)
- Pub/Sub operations (subscribe, publish, poll)
- Multiple channel subscription
- Channel-specific polling
- Error handling
- Data type handling
- JSON operations (requires RedisJSON module)

## Test Results Summary

### Unit Tests
- **Total Tests:** 58
- **Passed:** 58
- **Failed:** 0
- **Success Rate:** 100%

### Integration Tests
- **Total Tests:** 32
- **Passed:** 29
- **Failed:** 3
- **Success Rate:** 90.6%

**Note:** The 3 integration test failures are JSON operations that require the RedisJSON module. These are expected when testing against standard Redis without JSON support.

## Files

| File | Purpose |
|------|---------|
| `test_api.lua` | Unit tests (no Redis required) |
| `test_integration.lua` | Integration tests (Redis required) |
| `README.md` | This file |

## Type Definitions

Type definitions are provided in [`lua/valkey/types.lua`](../lua/valkey/types.lua) with EmmyLua annotations for IDE autocomplete.

### Documented Functions

**Rust Exports (13 functions):**
- `initialize(url)` - Connect to Valkey
- `subscribe(channel)` - Subscribe to a channel
- `subscribe_multiple(channels)` - Subscribe to multiple channels
- `publish(channel, message)` - Publish a message
- `poll_messages()` - Get all queued messages
- `poll_channel(channel)` - Get messages from specific channel
- `get(key)` - Get a value by key
- `set(key, value)` - Set a value
- `setex(key, seconds, value)` - Set with expiration
- `del(key)` - Delete a key
- `exists(key)` - Check if key exists
- `json_get(key, path?)` - Get JSON value
- `json_set(key, path?, value)` - Set JSON value

**Lua Wrapper Functions (6 additional):**
- `unsubscribe(subscriberId)` - Unsubscribe a callback
- `poll()` - Poll and route messages
- `close()` - Close connection
- `getSubscribers()` - Get active subscribers
- `start()` - Start polling timer
- `stop()` - Stop polling timer

## Known Issues

### JSON Operations

JSON operations (`json_get`, `json_set`) require the RedisJSON module. When testing against standard Redis without this module, these operations will fail with:

```
unknown command 'JSON.SET'
unknown command 'JSON.GET'
```

This is expected behavior. To test JSON operations, use:
- Redis with RedisJSON module enabled
- Valkey (which includes JSON support by default)

### Async Operations

The Rust module uses async operations with Tokio. The test scripts use simple busy-wait loops for timing. In production TES3MP environment, proper timers should be used.

## Bug Fixes Applied

### Fixed Issues

1. **Lua wrapper bug** ([`lua/valkey/valkey.lua:51`](../lua/valkey/valkey.lua:51))
   - **Issue:** `initialize()` was called with 2 arguments but Rust expects 1
   - **Fix:** Removed the empty second argument

## Recommendations

### For Development

1. Run `validate_api.lua` after modifying any API to ensure consistency
2. Run `test_api.lua` for quick validation without Redis
3. Run `test_integration.lua` before releases with a real Redis server

### For Production

1. Consider exposing unused Rust functions in the Lua wrapper:
   - `subscribe` - Direct channel subscription
   - `subscribe_multiple` - Batch channel subscription
   - `poll_channel` - Channel-specific polling
   - `get`, `set`, `setex`, `del`, `exists` - Direct key operations
   - `json_get`, `json_set` - JSON operations

2. Add proper error handling and logging in production code

3. Use TES3MP's timer system instead of busy-wait loops

## License

See project LICENSE file.
