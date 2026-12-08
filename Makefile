# ==================================================================
# Mode A — NyxAimbot for PUBG Mobile
# Cross-compiles iOS arm64 dylib on Linux using zig + ld64.lld.
# No Xcode required.
#
# Usage:
#   make            — build (installs tools if missing)
#   make -j8        — parallel build
#   make check      — verify toolchain
#   make clean      — remove build artifacts
#
# Layout expected:
#   ./script.lua
#   ./src/{offsets.h, ue.h, ue.c, types.h, types.c,
#         widgets.h, widgets.c, overlay.mm,
#         bindings.c, main.c}
# ==================================================================

SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
MAKEFLAGS   += --no-print-directory

HERE  := $(shell pwd)
SRC   := $(HERE)/src
WORK  := $(HERE)/.build
OUT   := $(HERE)/MeemoApp_vA1.dylib

# --- external caches (shared across runs) -------------------------
SDK   ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
LUA   ?= /tmp/lua-5.4.6
LD    ?= /tmp/lld-ext/ld64.lld

# --- zig discovery (at recipe time, after pip install) ------------
ZIG = $$(command -v zig 2>/dev/null \
        || ls /usr/local/lib/python3.*/site-packages/ziglang/zig 2>/dev/null | head -1)

# ------------------------------------------------------------------
# Source lists
# ------------------------------------------------------------------
LUA_SRCS := lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem load \
            lobject lopcodes loslib lparser lstate lstring ltable ltablib \
            ltm lundump lvm lzio lauxlib lbaselib ldblib liolib lmathlib \
            lcorolib lstrlib lutf8lib linit
LUA_OBJS := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_SRCS)))

PROJ_C   := ue types widgets bindings main
PROJ_MM  := overlay
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C) $(PROJ_MM)))

# ------------------------------------------------------------------
# Compiler flags
# ------------------------------------------------------------------
CFLAGS := -target aarch64-ios \
          -isysroot $(SDK) \
          -isystem $(SDK)/usr/include \
          -F$(SDK)/System/Library/Frameworks \
          -O2 -fno-objc-arc -fvisibility=hidden \
          -I$(SRC) -I$(LUA)/src \
          -x objective-c -c

# ------------------------------------------------------------------
# Phony targets
# ------------------------------------------------------------------
.PHONY: all clean setup check setup-zig setup-sdk setup-lld setup-lua

all: $(OUT)

# ---- final dylib ----
$(OUT): $(LUA_OBJS) $(PROJ_OBJS) | setup-lld
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " LINK   $(notdir $@)"
	@echo "═══════════════════════════════════════════════════════════"
	@$(LD) -dylib -arch arm64 -platform_version ios 14.0 16.5 \
	       -undefined dynamic_lookup -x -adhoc_codesign \
	       -install_name @executable_path/Frameworks/MeemoApp.dylib \
	       -o $@ $(LUA_OBJS) $(PROJ_OBJS)
	@file $@
	@ls -la $@
	@echo "✓ built $@"

# ==================================================================
# Setup targets
# ==================================================================
setup: setup-zig setup-sdk setup-lld setup-lua
	@echo "[setup] all tools ready"

setup-zig:
	@if [ -z "$$(command -v zig 2>/dev/null)" ] && \
	    [ -z "$$(ls /usr/local/lib/python3.*/site-packages/ziglang/zig 2>/dev/null | head -1)" ]; then \
	    echo "[setup] installing zig 0.13.0"; \
	    pip install -q ziglang==0.13.0 || { echo "ERROR: pip install ziglang failed"; exit 1; }; \
	fi
	@echo "[setup] zig: $(ZIG)"
	@$(ZIG) version

setup-sdk:
	@if [ ! -d "$(SDK)" ]; then \
	    echo "[setup] downloading iPhoneOS16.5.sdk (~221MB)"; \
	    rm -rf /tmp/theos-sdks; \
	    git clone --filter=blob:none --sparse --depth 1 \
	        https://github.com/theos/sdks /tmp/theos-sdks || \
	        { echo "ERROR: git clone failed"; exit 1; }; \
	    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS16.5.sdk || \
	        { echo "ERROR: sparse-checkout failed"; exit 1; }; \
	fi
	@test -d "$(SDK)" || { echo "ERROR: SDK missing at $(SDK)"; exit 1; }
	@echo "[setup] SDK: $(SDK)"

setup-lld:
	@if [ ! -x "$(LD)" ]; then \
	    echo "[setup] downloading ld64.lld"; \
	    rm -rf /tmp/lld-ext && mkdir -p /tmp/lld-ext; \
	    cd /tmp; \
	    got=0; \
	    for pkg in lld-19 lld-18 lld-17 lld; do \
	        if apt-get download $$pkg >/dev/null 2>&1; then \
	            echo "  downloaded: $$pkg"; got=1; break; \
	        fi; \
	    done; \
	    if [ $$got -eq 0 ]; then \
	        echo "ERROR: no lld package available via apt-get download"; exit 1; \
	    fi; \
	    for f in /tmp/lld-*.deb; do dpkg-deb -x "$$f" /tmp/lld-ext; done; \
	    LDBIN=$$(find /tmp/lld-ext -name ld64.lld -type f | head -1); \
	    if [ -z "$$LDBIN" ]; then \
	        echo "ERROR: ld64.lld not found after extraction"; \
	        find /tmp/lld-ext -name "*.lld" | head; exit 1; \
	    fi; \
	    ln -sf "$$LDBIN" "$(LD)"; \
	    echo "  linked: $(LD) -> $$LDBIN"; \
	fi
	@test -x "$(LD)" || { echo "ERROR: $(LD) missing"; exit 1; }
	@echo "[setup] ld64.lld: $(LD)"

setup-lua:
	@if [ ! -d "$(LUA)" ]; then \
	    echo "[setup] downloading Lua 5.4.6"; \
	    cd /tmp && \
	        curl -sL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz && \
	        tar xzf lua.tgz -C /tmp/ || \
	        { echo "ERROR: Lua download/extract failed"; exit 1; }; \
	fi
	@test -d "$(LUA)" || { echo "ERROR: Lua missing at $(LUA)"; exit 1; }
	@echo "[setup] Lua: $(LUA)"

# ==================================================================
# Generated payload.h
# ==================================================================
$(SRC)/payload.h: $(HERE)/script.lua
	@echo "[gen] payload.h from script.lua"
	@mkdir -p $(SRC)
	@xxd -i $< > $@
	@sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' $@
	@sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' $@
	@printf "  size: "; wc -c < $@

# ==================================================================
# Build directory
# ==================================================================
$(WORK):
	@mkdir -p $(WORK)

# ==================================================================
# Compile: Lua objects
# ==================================================================
$(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-12s " "$*.c"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/lua_$*.err \
	    || { printf "FAILED\n"; head -25 $(WORK)/lua_$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Compile: project C
# ==================================================================
$(WORK)/%.o: $(SRC)/%.c $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.c"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Compile: project ObjC
# ==================================================================
$(WORK)/%.o: $(SRC)/%.mm $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.mm"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Diagnostics
# ==================================================================
check: setup
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " Toolchain status"
	@echo "═══════════════════════════════════════════════════════════"
	@printf "  zig       : "; $(ZIG) version
	@printf "  SDK       : "; [ -d "$(SDK)" ] && echo "$(SDK)" || echo "MISSING"
	@printf "  ld64.lld  : "; [ -x "$(LD)" ] && { $(LD) --version 2>&1 | head -1; } || echo "MISSING"
	@printf "  Lua       : "; [ -d "$(LUA)" ] && echo "$(LUA) ($$(ls $(LUA)/src/*.c | wc -l) sources)" || echo "MISSING"
	@printf "  script.lua: "; [ -f "$(HERE)/script.lua" ] && echo "$$(wc -c < $(HERE)/script.lua) bytes" || echo "MISSING"
	@echo ""

# ==================================================================
# Clean
# ==================================================================
clean:
	@echo "[clean] removing $(WORK) and $(OUT)"
	@rm -rf $(WORK)
	@rm -f $(OUT)
