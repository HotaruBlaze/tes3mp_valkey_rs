# TES3MP Valkey Plugin

A Valkey based replacement for IRC used by GoTES3MP

## Features

### Real-time Pub/Sub (IRC Replacement)
- Multi-channel subscription support
- Real-time message delivery
- Discord bridge integration
- Structured JSON messages

## Installation

### Prerequisites
- TES3MP Server
- Valkey or Redis instance
- Rust toolchain (for building the plugin)

### Setup
1. Build the plugin:
   ```bash
   cargo build --release
   ```

2. Copy `target/release/tes3mp_valkey_rs.dll` to `server/scripts/lua/modules/`

3. Copy an example file to `server/scripts/custom/`:
   - `example_multi_channel.lua` - Basic multi-channel chat
   - `example_advanced.lua` - Full-featured with playerfiles and metrics


## API Reference

### Initialization
- `initialize(url)` - Connect to Valkey server

### Pub/Sub Operations
- `subscribe(channel)` - Subscribe to single channel
- `subscribe_multiple(channels_table)` - Subscribe to multiple channels
- `publish(channel, message)` - Publish message to channel
- `poll_messages()` - Poll messages from all channels (returns: messages, count)
- `poll_channel(channel)` - Poll messages from specific channel

### Key-Value Operations
- `get(key)` - Get value by key
- `set(key, value)` - Set key-value pair
- `setex(key, seconds, value)` - Set with TTL
- `del(key)` - Delete key
- `exists(key)` - Check if key exists

### JSON Operations
- `json_get(key, path)` - Get JSON value (path defaults to "$")
- `json_set(key, path, value)` - Set JSON value (path defaults to "$")

## Message Format

### Chat Messages
```json
{
  "method": "Chat",
  "source": "tes3mp",
  "data": {
    "User": "PlayerName",
    "PID": 1,
    "Message": "Hello world",
    "Timestamp": 1234567890
  }
}
```

### Remote Commands
```json
{
  "method": "Command",
  "data": {
    "command": "edit_player",
    "commandArgs": {
      "pid": 1,
      "content": "{...playerfile content...}"
    }
  }
}
```

### Discord Messages
```json
{
  "method": "DiscordChat",
  "source": "Discord",
  "data": {
    "User": "DiscordUser",
    "RoleName": "Admin",
    "RoleColor": "ff0000",
    "Message": "Hello from Discord",
    "Timestamp": 1234567890
  }
}
```

## Architecture

### Rust Component (`src/lib.rs`)
- Connection management with pooling
- Multi-threaded async operations
- Message queue management
- JSON handling

### Lua Component (Examples)
- Event hooks integration
- Message routing
- Player file management
- Metrics publishing

## Performance

- Connection pooling for efficiency
- Multiplexed connections
- Async non-blocking I/O
- Worker thread pool (4 threads)

## Compatibility

- Valkey (Redis 7+ compatible)
- Redis 6.x+ (with JSON module)
- TES3MP (latest)

## Contributing

Feel free to submit issues and pull requests for improvements.