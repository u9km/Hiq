# ==================================================================
# Mode A — NyxAimbot for PUBG Mobile
# Cross-compiles iOS arm64 dylib on Linux using zig + ld64.lld.
# No Xcode required.
#
# Usage:
#   make           — build
#   make -j8       — parallel build
#   make check     — verify toolchain
#   make clean     — remove artifacts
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

# External caches (shared, survive make clean)
SDK   ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
LUA   ?= /tmp/lua-5.4.6
LD    ?= /tmp/lld-ext/ld64.lld

# zig resolution — requires zig in PATH.
# CI installs it explicitly via YAML. For local:
#   pip install ziglang==0.13.0
#   ZIG=$$(python3 -c "import ziglang,os;print(os.path.join(os.path.dirname(ziglang.__file__),'zig'))")
#   sudo ln -sf "$$ZIG" /usr/local/bin/zig
ZIG ?= $(shell command -v zig 2>/dev/null)

# ------------------------------------------------------------------
# Source lists
# ------------------------------------------------------------------
LUA_SRCS  := lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem load \
             lobject lopcodes loslib lparser lstate lstring ltable ltablib \
             ltm lundump lvm lzio lauxlib lbaselib ldblib liolib lmathlib \
             lcorolib lstrlib lutf8lib linit

LUA_OBJS  := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_SRCS)))

PROJ_C    := ue types widgets bindings main
PROJ_MM   := overlay
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C) $(PROJ_MM)))

ALL_OBJS  := $(LUA_OBJS) $(PROJ_OBJS)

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
# Phony
# ------------------------------------------------------------------
.PHONY: all clean setup check \
        setup-zig setup-sdk setup-lld setup-lua

all: $(OUT)

# ==================================================================
# Setup — verify, don't silently install
# ==================================================================
setup-zig:
	@if [ -z "$(ZIG)" ] || [ ! -x "$(ZIG)" ]; then \
	    echo "ERROR: zig not found in PATH"; \
	    echo "  fix (CI / sandbox):"; \
	    echo "    pip install ziglang==0.13.0"; \
	    echo "    ZIG=\$$(python3 -c 'import ziglang,os;print(os.path.join(os.path.dirname(ziglang.__file__),\"zig\"))')"; \
	    echo "    sudo ln -sf \"\$$ZIG\" /usr/local/bin/zig"; \
	    exit 1; \
	fi
	@echo "[check] zig: $(ZIG) (v$$($(ZIG) version))"

setup-sdk:
	@if [ ! -d "$(SDK)" ]; then \
	    echo "[setup] downloading iPhoneOS16.5.sdk (~221 MB)"; \
	    rm -rf /tmp/theos-sdks; \
	    git clone --filter=blob:none --sparse --depth 1 \
	        https://github.com/theos/sdks /tmp/theos-sdks || \
	        { echo "ERROR: git clone failed"; exit 1; }; \
	    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS16.5.sdk || \
	        { echo "ERROR: sparse-checkout failed"; exit 1; }; \
	fi
	@test -d "$(SDK)" || { echo "ERROR: SDK missing at $(SDK)"; exit 1; }
	@echo "[check] SDK: $(SDK)"

# FIXED: find works on symlinks too, with lld dispatcher fallback
setup-lld:
	@if [ ! -x "$(LD)" ]; then \
	    echo "[setup] downloading lld"; \
	    rm -rf /tmp/lld-ext /tmp/lld-*.deb; \
	    mkdir -p /tmp/lld-ext; \
	    cd /tmp; \
	    DL_PKG=""; \
	    for pkg in lld-19 lld-18 lld-17 lld; do \
	        if apt-get download $$pkg >/dev/null 2>&1; then \
	            DL_PKG=$$pkg; \
	            echo "  got: $$pkg"; \
	            break; \
	        fi; \
	    done; \
	    [ -n "$$DL_PKG" ] || { echo "ERROR: no lld package available"; exit 1; }; \
	    for f in /tmp/$$DL_PKG*.deb; do \
	        [ -f "$$f" ] && dpkg-deb -x "$$f" /tmp/lld-ext; \
	    done; \
	    echo "  --- package layout ---"; \
	    find /tmp/lld-ext -name "*lld*" -maxdepth 6 2>/dev/null | head -20; \
	    echo "  ----------------------"; \
	    LD64_FOUND=$$(find /tmp/lld-ext -name "ld64.lld" 2>/dev/null | head -1); \
	    if [ -z "$$LD64_FOUND" ]; then \
	        echo "  ld64.lld not present, creating from lld dispatcher"; \
	        LLD_DISP=$$(find /tmp/lld-ext -name "lld" -type f 2>/dev/null | head -1); \
	        if [ -z "$$LLD_DISP" ]; then \
	            LLD_DISP=$$(find /tmp/lld-ext -name "lld*" -type f 2>/dev/null | head -1); \
	        fi; \
	        [ -n "$$LLD_DISP" ] || { echo "ERROR: no lld binary in package"; exit 1; }; \
	        echo "  lld dispatcher: $$LLD_DISP"; \
	        LD64_FOUND="$${LLD_DISP%/*}/ld64.lld"; \
	        ln -sf "$$LLD_DISP" "$$LD64_FOUND"; \
	        echo "  created: $$LD64_FOUND -> $$LLD_DISP"; \
	    fi; \
	    ln -sf "$$LD64_FOUND" "$(LD)"; \
	    echo "  linked: $(LD) -> $$LD64_FOUND"; \
	fi
	@test -x "$(LD)" || { echo "ERROR: $(LD) missing"; exit 1; }
	@echo "[check] ld64.lld: $(LD)"
	@$(LD) --version 2>&1 | head -1

setup-lua:
	@if [ ! -d "$(LUA)" ]; then \
	    echo "[setup] downloading Lua 5.4.6"; \
	    cd /tmp && \
	        curl -sL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz && \
	        tar xzf lua.tgz -C /tmp/ || \
	        { echo "ERROR: Lua download/extract failed"; exit 1; }; \
	fi
	@test -d "$(LUA)" || { echo "ERROR: Lua missing at $(LUA)"; exit 1; }
	@echo "[check] Lua: $(LUA)"

setup: setup-zig setup-sdk setup-lld setup-lua
	@echo "[setup] all tools verified"

check: setup
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " Toolchain status"
	@echo "═══════════════════════════════════════════════════════════"
	@printf "  zig       : "; $(ZIG) version
	@printf "  SDK       : "; [ -d "$(SDK)" ] && echo "$(SDK)" || echo "MISSING"
	@printf "  ld64.lld  : "; [ -x "$(LD)" ] && echo "$(LD)" || echo "MISSING"
	@printf "  Lua       : "; [ -d "$(LUA)" ] && echo "$(LUA) ($$(ls $(LUA)/src/*.c 2>/dev/null | wc -l) sources)" || echo "MISSING"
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
# Compile — Lua (C)
# ==================================================================
$(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-14s " "$*.c"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/lua_$*.err \
	    || { printf "FAILED\n"; echo "--- $(WORK)/lua_$*.err ---"; \
	         head -25 $(WORK)/lua_$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Compile — project C
# ==================================================================
$(WORK)/%.o: $(SRC)/%.c $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.c"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; echo "--- $(WORK)/$*.err ---"; \
	         head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Compile — project ObjC
# ==================================================================
$(WORK)/%.o: $(SRC)/%.mm $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.mm"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; echo "--- $(WORK)/$*.err ---"; \
	         head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Link — final dylib
# ==================================================================
$(OUT): $(ALL_OBJS) | setup-lld
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " LINK   $(notdir $@)"
	@echo "═══════════════════════════════════════════════════════════"
	@rm -f $@
	@$(LD) -dylib -arch arm64 -platform_version ios 14.0 16.5 \
	       -undefined dynamic_lookup -x -adhoc_codesign \
	       -install_name @executable_path/Frameworks/MeemoApp.dylib \
	       -o $@ $(ALL_OBJS) 2>$(WORK)/link.err \
	    || { echo "LINK FAILED"; echo "--- $(WORK)/link.err ---"; \
	         head -40 $(WORK)/link.err; rm -f $@; exit 1; }
	@file $@
	@ls -la $@
	@echo "✓ built $@"

# ==================================================================
clean:
	@echo "[clean] removing $(WORK) and $(OUT)"
	@rm -rf $(WORK)
	@rm -f $(OUT)
