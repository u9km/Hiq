# ==================================================================
# Mode A — NyxAimbot for PUBG Mobile
# Full Lua 5.4.6 build — every .c file, no skips.
# ==================================================================

SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
MAKEFLAGS   += --no-print-directory

HERE  := $(shell pwd)
SRC   := $(HERE)/src
WORK  := $(HERE)/.build
OUT   := $(HERE)/MeemoApp_vA1.dylib

SDK   ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
LUA   ?= /tmp/lua-5.4.6
LD64  ?= /tmp/lld-ext/ld64.lld

ZIG ?= $(shell command -v zig 2>/dev/null)

# ══════════════════════════════════════════════════════════════════
# ALL Lua .c files — zero skips.
# lua.c and luac.c both have main() → renamed via -Dmain=... to avoid
# collision with the game's main binary.
# ══════════════════════════════════════════════════════════════════
LUA_ALL_SRCS  := $(basename $(notdir $(wildcard $(LUA)/src/*.c)))

ifeq ($(strip $(LUA_ALL_SRCS)),)
  LUA_ALL_SRCS := _NEED_SETUP_LUA_
endif

LUA_REAL_SRCS := $(filter-out _NEED_SETUP_LUA_,$(LUA_ALL_SRCS))
LUA_OBJS      := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_REAL_SRCS)))

# Files with main() — override -Dmain
LUA_MAIN_FILES := lua luac onelua
LUA_MAIN_OBJS  := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_MAIN_FILES)))

PROJ_C    := ue types widgets bindings main
PROJ_MM   := overlay
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C) $(PROJ_MM)))

ALL_OBJS  := $(LUA_OBJS) $(PROJ_OBJS)

# Common flags
BASE_CFLAGS := -target aarch64-ios \
               -isysroot $(SDK) \
               -isystem $(SDK)/usr/include \
               -F$(SDK)/System/Library/Frameworks \
               -O2 -fvisibility=hidden \
               -I$(SRC) -I$(LUA)/src \
               -x objective-c

CFLAGS      := $(BASE_CFLAGS) -fno-objc-arc -c
CFLAGS_MAIN := $(BASE_CFLAGS) -fno-objc-arc -c \
               -Dmain=lua_standalone_main \
               -Dlua_main=lua_standalone_lua_main \
               -Dluac_main=lua_standalone_luac_main

LD_ENV := /tmp/lld-ext/env.sh

.PHONY: all clean setup check info \
        setup-zig setup-sdk setup-lld setup-lua

all: $(OUT)

# ==================================================================
info:
	@echo "Lua sources ($(words $(LUA_REAL_SRCS)) files, 0 skipped):"
	@echo "  $(LUA_REAL_SRCS)"
	@echo ""
	@echo "Lua main() files (renamed): $(LUA_MAIN_FILES)"
	@echo "Project C:  $(PROJ_C)"
	@echo "Project MM: $(PROJ_MM)"
	@echo "Total objects: $(words $(ALL_OBJS))"

# ==================================================================
setup-zig:
	@if [ -z "$(ZIG)" ] || [ ! -x "$(ZIG)" ]; then \
	    echo "ERROR: zig not found in PATH"; exit 1; \
	fi
	@echo "[check] zig: $(ZIG) (v$$($(ZIG) version))"

setup-sdk:
	@if [ ! -d "$(SDK)" ]; then \
	    echo "[setup] downloading iPhoneOS16.5.sdk"; \
	    rm -rf /tmp/theos-sdks; \
	    git clone --filter=blob:none --sparse --depth 1 \
	        https://github.com/theos/sdks /tmp/theos-sdks || \
	        { echo "ERROR: git clone failed"; exit 1; }; \
	    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS16.5.sdk || \
	        { echo "ERROR: sparse-checkout failed"; exit 1; }; \
	fi
	@test -d "$(SDK)" || { echo "ERROR: SDK missing"; exit 1; }
	@echo "[check] SDK: $(SDK)"

setup-lld:
	@rm -f $(LD_ENV)
	@if ! { [ -f $(LD_ENV) ] && . $(LD_ENV) && "$(LD64)" --version >/dev/null 2>&1; }; then \
	    echo "[setup] installing lld"; \
	    APT_OK=""; \
	    for pkg in lld lld-19 lld-18 lld-17 lld-16; do \
	        if sudo apt-get install -y -q "$$pkg" >/dev/null 2>&1; then \
	            APT_OK=$$pkg; echo "  apt: $$pkg installed"; break; \
	        fi; \
	    done; \
	    if [ -z "$$APT_OK" ]; then \
	        echo "  apt unavailable, extracting manually"; \
	        rm -rf /tmp/lld-ext /tmp/lld-*.deb /tmp/libllvm*.deb; \
	        mkdir -p /tmp/lld-ext; \
	        cd /tmp; \
	        for pkg in lld-19 lld-18 lld-17 lld-16 lld; do \
	            apt-get download "$$pkg" >/dev/null 2>&1 && \
	                { echo "  lld: $$pkg"; break; }; \
	        done; \
	        for pkg in libllvm19 libllvm18 libllvm17 libllvm16 libllvm; do \
	            apt-get download "$$pkg" >/dev/null 2>&1 && \
	                { echo "  llvm: $$pkg"; break; }; \
	        done; \
	        for f in /tmp/lld-*.deb /tmp/libllvm*.deb; do \
	            [ -f "$$f" ] && dpkg-deb -x "$$f" /tmp/lld-ext; \
	        done; \
	    fi; \
	    LD64_BIN=$$(find /usr/lib/llvm-*/bin /tmp/lld-ext -name "ld64.lld" 2>/dev/null | head -1); \
	    if [ -z "$$LD64_BIN" ]; then \
	        LLD_BIN=$$(find /usr/lib/llvm-*/bin /tmp/lld-ext -name "lld" -type f 2>/dev/null | head -1); \
	        [ -n "$$LLD_BIN" ] || { echo "ERROR: no lld binary"; exit 1; }; \
	        LD64_BIN="$${LLD_BIN%/*}/ld64.lld"; \
	        ln -sf "$$LLD_BIN" "$$LD64_BIN"; \
	    fi; \
	    LLVM_LIB=$$(find /tmp/lld-ext /usr/lib -name "libLLVM*.so*" 2>/dev/null | head -1); \
	    if [ -n "$$LLVM_LIB" ]; then \
	        mkdir -p "$$(dirname $(LD_ENV))"; \
	        echo "export LD_LIBRARY_PATH=\"$${LLVM_LIB%/*}:\$$LD_LIBRARY_PATH\"" > $(LD_ENV); \
	    fi; \
	    mkdir -p "$$(dirname "$(LD64)")"; \
	    ln -sf "$$LD64_BIN" "$(LD64)"; \
	fi
	@echo "[check] ld64.lld: $(LD64)"
	@if [ -f $(LD_ENV) ]; then . $(LD_ENV); fi; \
	 "$(LD64)" --version 2>&1 | head -1 || \
	 { echo "ERROR: ld64.lld broken"; exit 1; }

setup-lua:
	@if [ ! -d "$(LUA)" ]; then \
	    echo "[setup] downloading Lua 5.4.6"; \
	    cd /tmp && \
	        curl -sL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz && \
	        tar xzf lua.tgz -C /tmp/ || \
	        { echo "ERROR: Lua download failed"; exit 1; }; \
	fi
	@test -d "$(LUA)/src" || { echo "ERROR: Lua src missing"; exit 1; }
	@echo "[check] Lua: $(LUA) ($$(ls $(LUA)/src/*.c | wc -l) .c files)"

setup: setup-zig setup-sdk setup-lld setup-lua
	@echo "[setup] all tools verified"

check: setup
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " Toolchain status"
	@echo "═══════════════════════════════════════════════════════════"
	@printf "  zig       : "; $(ZIG) version
	@printf "  SDK       : "; [ -d "$(SDK)" ] && echo "$(SDK)" || echo "MISSING"
	@printf "  ld64.lld  : "; [ -x "$(LD64)" ] && echo "$(LD64)" || echo "MISSING"
	@printf "  Lua       : "; [ -d "$(LUA)" ] && echo "$(LUA)" || echo "MISSING"
	@printf "  Lua objs  : "; echo "$(words $(LUA_REAL_SRCS)) files, 0 skipped"
	@printf "  Lua main  : "; echo "$(LUA_MAIN_FILES) (renamed at compile)"
	@printf "  script.lua: "; [ -f "$(HERE)/script.lua" ] && echo "$$(wc -c < $(HERE)/script.lua) bytes" || echo "MISSING"
	@echo ""

# ==================================================================
$(SRC)/payload.h: $(HERE)/script.lua
	@mkdir -p $(SRC)
	@echo "[gen] payload.h from script.lua"
	@xxd -i $< > $@
	@sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' $@
	@sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' $@
	@printf "  size: "; wc -c < $@

$(WORK):
	@mkdir -p $(WORK)

# ==================================================================
# Compile — Lua main() files (renamed)
# ==================================================================
$(LUA_MAIN_OBJS): $(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-14s " "$*.c (main→lua_standalone_main)"
	@$(ZIG) cc $(CFLAGS_MAIN) $< -o $@ 2>$(WORK)/lua_$*.err \
	    || { printf "FAILED\n"; head -25 $(WORK)/lua_$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Compile — all other Lua files
# ==================================================================
$(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-14s " "$*.c"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/lua_$*.err \
	    || { printf "FAILED\n"; head -25 $(WORK)/lua_$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Compile — project C
# ==================================================================
$(WORK)/%.o: $(SRC)/%.c $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.c"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Compile — project ObjC
# ==================================================================
$(WORK)/%.o: $(SRC)/%.mm $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.mm"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Link
# ==================================================================
$(OUT): $(ALL_OBJS) | setup-lld
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " LINK   $(notdir $@)  [$(words $(ALL_OBJS)) objects]"
	@echo "═══════════════════════════════════════════════════════════"
	@if [ "$(words $(LUA_REAL_SRCS))" -lt 30 ]; then \
	    echo "ERROR: only $(words $(LUA_REAL_SRCS)) Lua sources — expected 33"; \
	    exit 1; \
	fi
	@rm -f $@
	@if [ -f $(LD_ENV) ]; then . $(LD_ENV); fi; \
	 "$(LD64)" -dylib -arch arm64 -platform_version ios 14.0 16.5 \
	       -undefined dynamic_lookup -x -adhoc_codesign \
	       -install_name @executable_path/Frameworks/MeemoApp.dylib \
	       -o $@ $(ALL_OBJS) 2>$(WORK)/link.err \
	    || { echo "LINK FAILED"; head -40 $(WORK)/link.err; rm -f $@; exit 1; }
	@file $@
	@ls -la $@
	@echo "✓ built $@"

clean:
	@echo "[clean] removing $(WORK) and $(OUT)"
	@rm -rf $(WORK)
	@rm -f $(OUT)
