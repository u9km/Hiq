SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
MAKEFLAGS   += --no-print-directory

HERE     := $(CURDIR)
SRC      := $(HERE)/src
WORK     := $(HERE)/.build
OUT      := $(HERE)/MeemoApp_vA1.dylib
LD64_ENV := $(WORK)/ld64.env
SDK_DIR  := $(HERE)/vendor/sdk

SDK ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
LUA ?= /tmp/lua-5.4.6
ZIG ?= $(shell command -v zig 2>/dev/null)

LUA_SRCS := $(filter-out lua luac onelua,$(basename $(notdir $(wildcard $(LUA)/src/*.c))))
LUA_OBJS := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_SRCS)))

PROJ_C    := types widgets bindings main stubs
PROJ_MM   := overlay menu
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C) $(PROJ_MM)))
SDK_OBJS  := $(WORK)/sdk_impl.o
ALL_OBJS  := $(LUA_OBJS) $(SDK_OBJS) $(PROJ_OBJS)

CFLAGS := -target aarch64-ios.14.0 -isysroot $(SDK) -isystem $(SDK)/usr/include \
          -F$(SDK)/System/Library/Frameworks -O2 -fvisibility=hidden \
          -I$(SRC) -I$(LUA)/src -I$(SDK_DIR) -fno-objc-arc -c

CFLAGS_SDK := -target aarch64-ios.14.0 -isysroot $(SDK) -isystem $(SDK)/usr/include \
              -F$(SDK)/System/Library/Frameworks -O2 -fvisibility=hidden \
              -I$(SRC) -I$(SDK_DIR) \
              -x objective-c++ -std=c++17 \
              -fno-exceptions -fno-rtti -fno-objc-arc \
              -include cstdint -c

LDFLAGS := -dylib -arch arm64 -platform_version ios 14.0 16.5 \
           -undefined dynamic_lookup -x -adhoc_codesign \
           -install_name @executable_path/Frameworks/MeemoApp.dylib

.PHONY: all build clean setup check-sdk setup-zig setup-sdk setup-lld setup-lua

all: check-sdk setup
	@$(MAKE) build

build: $(OUT)

check-sdk:
	@test -d "$(SDK_DIR)" || { \
	    echo "[setup] vendor/sdk missing — extracting sdk.zip"; \
	    test -f "$(HERE)/sdk.zip" || { echo "ERROR: sdk.zip missing"; exit 1; }; \
	    mkdir -p "$(SDK_DIR)"; \
	    unzip -qo "$(HERE)/sdk.zip" -d "$(SDK_DIR)"; \
	    if [ -d "$(SDK_DIR)/SDK" ]; then \
	        mv "$(SDK_DIR)/SDK"/* "$(SDK_DIR)/"; \
	        rmdir "$(SDK_DIR)/SDK"; \
	    fi; \
	}
	@test -f "$(SDK_DIR)/LUCFER-XO_Basic.hpp" || { echo "ERROR: SDK incomplete"; exit 1; }
	@echo "[check] SDK: $(SDK_DIR) ($$(ls $(SDK_DIR)/*.hpp 2>/dev/null | wc -l) hpp files)"

setup: setup-zig setup-sdk setup-lld setup-lua
	@echo "[setup] all tools verified"

setup-zig:
	@test -x "$(ZIG)" || { echo "ERROR: zig not found"; exit 1; }
	@$(ZIG) version

setup-sdk:
	@if [ ! -d "$(SDK)" ]; then \
	    echo "[setup] downloading iOS SDK"; \
	    rm -rf /tmp/theos-sdks && \
	    git clone --filter=blob:none --sparse --depth 1 https://github.com/theos/sdks /tmp/theos-sdks && \
	    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS16.5.sdk; \
	fi
	@test -d "$(SDK)" || { echo "ERROR: iOS SDK missing"; exit 1; }

setup-lua:
	@if [ ! -d "$(LUA)/src" ]; then \
	    echo "[setup] downloading Lua"; \
	    curl -fsSL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o /tmp/lua.tgz && \
	    tar xzf /tmp/lua.tgz -C /tmp; \
	fi
	@test -d "$(LUA)/src" || { echo "ERROR: Lua missing"; exit 1; }

setup-lld:
	@mkdir -p $(WORK); rm -f $(LD64_ENV) $(WORK)/ld64.lld; \
	FOUND=""; \
	for c in /usr/lib/llvm-*/bin/ld64.lld /usr/bin/ld64.lld /usr/bin/ld64.lld-*; do \
	    if [ -x "$$c" ] && "$$c" --version >/dev/null 2>&1; then FOUND="$$c"; break; fi; \
	done; \
	if [ -z "$$FOUND" ]; then \
	    for d in /usr/lib/llvm-*/bin/lld /usr/bin/lld /usr/bin/lld-[0-9]*; do \
	        [ -x "$$d" ] || continue; \
	        ln -sf "$$d" $(WORK)/ld64.lld; \
	        if $(WORK)/ld64.lld --version >/dev/null 2>&1; then FOUND="$(WORK)/ld64.lld"; break; fi; \
	    done; \
	fi; \
	if [ -z "$$FOUND" ]; then \
	    rm -rf /tmp/lld-ext /tmp/lld-*.deb /tmp/libllvm*.deb; mkdir -p /tmp/lld-ext; \
	    for v in 19 18 17 16; do \
	        (cd /tmp && apt-get download lld-$$v libllvm$$v >/dev/null 2>&1) && break; \
	    done; \
	    for f in /tmp/lld-*.deb /tmp/libllvm*.deb; do \
	        if [ -f "$$f" ]; then dpkg-deb -x "$$f" /tmp/lld-ext; fi; \
	    done; \
	    BIN=$$(find /tmp/lld-ext -name lld -type f | head -1); \
	    LIB=$$(find /tmp/lld-ext -name 'libLLVM*.so*' | head -1); \
	    if [ -n "$$BIN" ]; then \
	        ln -sf "$$BIN" $(WORK)/ld64.lld; FOUND="$(WORK)/ld64.lld"; \
	        if [ -n "$$LIB" ]; then echo "export LD_LIBRARY_PATH=\"$${LIB%/*}:\$$LD_LIBRARY_PATH\"" >> $(LD64_ENV); fi; \
	    fi; \
	fi; \
	[ -n "$$FOUND" ] || { echo "ERROR: lld not found"; exit 1; }; \
	echo "export LLD_BIN=\"$$FOUND\"" >> $(LD64_ENV); \
	. $(LD64_ENV) && "$$LLD_BIN" --version | head -1

$(SRC)/payload.h: $(HERE)/script.lua
	@mkdir -p $(SRC)
	@echo "[gen] payload.h"
	@xxd -i $< > $@
	@sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' $@
	@sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' $@
	@wc -c < $@

$(WORK):
	@mkdir -p $@

$(WORK)/lua_%.o: $(LUA)/src/%.c | $(WORK)
	@printf "[cc] lua_%-12s " "$*.c"
	@$(ZIG) cc -x c -DLUA_USE_IOS $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -20 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/sdk_impl.o: $(SRC)/sdk_impl.c check-sdk | $(WORK)
	@printf "[cc] sdk_impl.c     "
	@$(ZIG) cc $(CFLAGS_SDK) $< -o $@ 2>$(WORK)/sdk_impl.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/sdk_impl.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.c $(SRC)/payload.h | $(WORK)
	@printf "[cc] %-16s " "$*.c"
	@$(ZIG) cc -x objective-c $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -30 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.mm $(SRC)/payload.h | $(WORK)
	@printf "[cc] %-16s " "$*.mm"
	@$(ZIG) c++ -x objective-c++ $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -30 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(OUT): $(ALL_OBJS) | setup-lld
	@test $(words $(LUA_SRCS)) -ge 30 || { echo "ERROR: Lua incomplete"; exit 1; }
	@rm -f $@
	@. $(LD64_ENV) && "$$LLD_BIN" $(LDFLAGS) -o $@ $(ALL_OBJS) 2>$(WORK)/link.err \
	    || { echo "LINK FAILED"; head -40 $(WORK)/link.err; exit 1; }
	@file $@
	@ls -lh $@
	@echo "✓ built $@"

clean:
	@rm -rf $(WORK) $(OUT)
