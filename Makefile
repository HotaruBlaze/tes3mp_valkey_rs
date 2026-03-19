# --------------------------------------------------
# Config
# --------------------------------------------------
CRATE_NAME = tes3mp_valkey_rs
TARGET_DIR = target
PROFILE ?= debug

# Base deployment path
BASE_DEPLOY_PATH = /home/phoenix/TES3MP-Server/server

# Subpaths
LIB_DEPLOY_DIR = $(BASE_DEPLOY_PATH)/lib
LUA_DEPLOY_DIR = $(BASE_DEPLOY_PATH)/scripts/custom

LUA_DIR = lua

# --------------------------------------------------
# Platform-specific library file extension
# --------------------------------------------------
ifeq ($(OS),Windows_NT)
	LIB_EXT = dll
	LIB_FILE = $(TARGET_DIR)/$(PROFILE)/$(CRATE_NAME).$(LIB_EXT)
else
	UNAME_S := $(shell uname -s)
	ifeq ($(UNAME_S),Darwin)
		LIB_EXT = dylib
		LIB_FILE = $(TARGET_DIR)/$(PROFILE)/lib$(CRATE_NAME).$(LIB_EXT)
	else
		LIB_EXT = so
		LIB_FILE = $(TARGET_DIR)/$(PROFILE)/lib$(CRATE_NAME).$(LIB_EXT)
	endif
endif

# --------------------------------------------------
# Reusable tasks
# --------------------------------------------------
mkdir-lib-deploy:
	mkdir -p "$(LIB_DEPLOY_DIR)"

mkdir-lua-deploy:
	mkdir -p "$(LUA_DEPLOY_DIR)"

copy-lib: mkdir-lib-deploy
	@echo "Copying library: $(LIB_FILE) -> $(LIB_DEPLOY_DIR)/"
	@if [ -f "$(LIB_FILE)" ]; then \
		cp "$(LIB_FILE)" "$(LIB_DEPLOY_DIR)/"; \
	else \
		echo "ERROR: Library file not found: $(LIB_FILE)"; \
		exit 1; \
	fi

copy-lua: mkdir-lua-deploy
	@echo "Copying Lua scripts: $(LUA_DIR) -> $(LUA_DEPLOY_DIR)/"
	cp -r "$(LUA_DIR)"/* "$(LUA_DEPLOY_DIR)/"

# --------------------------------------------------
# Main targets
# --------------------------------------------------
clean:
	cargo clean

dev: PROFILE = debug
dev:
	cargo build

dev-push: PROFILE = debug
dev-push: dev
	$(MAKE) copy-lib
	$(MAKE) copy-lua

dev-fast: PROFILE = debug
dev-fast:
	cargo build

release: PROFILE = release
release: clean
	cargo build --release

release-push: release
	$(MAKE) copy-lib
	$(MAKE) copy-lua

print-lib:
	@echo "LIB_FILE='$(LIB_FILE)'"

# --------------------------------------------------
# Test targets
# --------------------------------------------------
test-unit: PROFILE = debug
test-unit:
	@echo "Running unit tests..."
	@cargo build
	@LUA_PATH="./?.lua;;" LUA_CPATH="./target/debug/?.so;;" luajit scripts/test_api.lua

test-integration: PROFILE = debug
test-integration:
	@echo "Running integration tests..."
	@cargo build
	@LUA_PATH="./?.lua;;" LUA_CPATH="./target/debug/?.so;;" luajit scripts/test_integration.lua $(REDIS_URL)

test-all: test-unit test-integration
	@echo "All tests completed!"

deploy:
	$(MAKE) copy-lib
	$(MAKE) copy-lua
	@echo "Deployment complete:"
	@echo "  Library -> $(LIB_DEPLOY_DIR)"
	@echo "  Lua scripts -> $(LUA_DEPLOY_DIR)"