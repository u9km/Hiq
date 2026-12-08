# ==================================================================
# Mode A — NyxAimbot for PUBG Mobile
# Cross-compiles iOS arm64 dylib on Linux using zig + ld64.lld.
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
# Lua sources — auto-discovered via wildcard.
# Skips standalone interpreter (lua.c) and compiler (luac.c).
# This avoids the "load.c vs loadlib.c" class of errors.
# ══════════════════════════════════════════════════════════════════
LUA_ALL   := $(notdir $(wildcard $(LUA)/src/*.c))
LUA_SKIP  := lua.c luac.c onelua.c
LUA_SRCS  := $(basename $(filter-out $(LUA_SKIP),$(LUA_ALL)))

# Sanity check: Lua must be present
ifeq ($(strip $(LUA_SRCS)),)
  $(error Lua sources not found at $(LUA)/src — run 'make setup-lua' first)
endif

LUA_OBJS  := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_SRCS)))

PROJ_C    := ue types widgets bindings main
PROJ_MM   := overlay
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C) $(PROJ_MM)))

ALL_OBJS  := $(LUA_OBJS) $(PROJ_OBJS)

CFLAGS := -target aarch64-ios \
          -isysroot $(SDK) \
          -isystem $(SDK)/usr/include \
          -F$(SDK)/System/Library/Frameworks \
          -O2 -fno-objc-arc -fvisibility=hidden \
          -I$(SRC) -I$(LUA)/src \
          -x objective-c -c

LD_ENV := /tmp/lld-ext/env.sh

.PHONY: all clean setup check \
        setup-zig setup-sdk setup-lld setup-lua info

all: $(OUT)

# ==================================================================
# Info — print discovered Lua sources (useful for debugging)
# ==================================================================
info:
	@echo "Lua sources ($(words $(LUA_SRCS)) files):"
	@echo "  $(LUA_SRCS)"
	@echo ""
	@echo "Project C:  $(PROJ_C)"
	@echo "Project MM: $(PROJ_MM)"
	@echo "Total objects: $(words $(ALL_OBJS))"

# ==================================================================
# Setup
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
	        LLD_PKG=""; \
	        for pkg in lld-19 lld-18 lld-17 lld-16 lld; do \
	            if apt-get download "$$pkg" >/dev/null 2>&1; then \
	                LLD_PKG=$$pkg; echo "  lld: $$pkg"; break; \
	            fi; \
	        done; \
	        LLVM_PKG=""; \
	        for pkg in libllvm19 libllvm18 libllvm17 libllvm16 libllvm; do \
	            if apt-get download "$$pkg" >/dev/null 2>&1; then \
	                LLVM_PKG=$$pkg; echo "  llvm: $$pkg"; break; \
	            fi; \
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
	        echo "  dispatcher: $$LD64_BIN -> $$LLD_BIN"; \
	    fi; \
	    LLVM_LIB=$$(find /tmp/lld-ext /usr/lib -name "libLLVM*.so*" 2>/dev/null | head -1); \
	    if [ -n "$$LLVM_LIB" ]; then \
	        echo "  libLLVM: $$LLVM_LIB"; \
	        mkdir -p "$$(dirname $(LD_ENV))"; \
	        echo "export LD_LIBRARY_PATH=\"$${LLVM_LIB%/*}:\$$LD_LIBRARY_PATH\"" > $(LD_ENV); \
	    fi; \
	    mkdir -p "$$(dirname "$(LD64)")"; \
	    ln -sf "$$LD64_BIN" "$(LD64)"; \
	    echo "  linked: $(LD64) -> $$LD64_BIN"; \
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
	@test -d "$(LUA)" || { echo "ERROR: Lua missing"; exit 1; }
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
	@printf "  Lua       : "; [ -d "$(LUA)" ] && echo "$(LUA) ($$(ls $(LUA)/src/*.c | wc -l) files)" || echo "MISSING"
	@printf "  Lua objs  : "; echo "$(words $(LUA_SRCS)) discovered"
	@printf "  script.lua: "; [ -f "$(HERE)/script.lua" ] && echo "$$(wc -c < $(HERE)/script.lua) bytes" || echo "MISSING"
	@echo ""

# ==================================================================
# Generated payload.h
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
# Compile — Lua (auto-matched from wildcard)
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
