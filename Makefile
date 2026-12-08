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

# FIX: LD is reserved by make (defaults to "ld").
# Rename to LD64 to avoid the built-in.
LD64  ?= /tmp/lld-ext/ld64.lld

ZIG ?= $(shell command -v zig 2>/dev/null)

LUA_SRCS  := lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem load \
             lobject lopcodes loslib lparser lstate lstring ltable ltablib \
             ltm lundump lvm lzio lauxlib lbaselib ldblib liolib lmathlib \
             lcorolib lstrlib lutf8lib linit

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

.PHONY: all clean setup check \
        setup-zig setup-sdk setup-lld setup-lua

all: $(OUT)

setup-zig:
	@if [ -z "$(ZIG)" ] || [ ! -x "$(ZIG)" ]; then \
	    echo "ERROR: zig not found in PATH"; \
	    exit 1; \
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
	@if [ ! -x "$(LD64)" ]; then \
	    echo "[setup] downloading lld"; \
	    rm -rf /tmp/lld-ext /tmp/lld-*.deb; \
	    mkdir -p /tmp/lld-ext; \
	    cd /tmp; \
	    DL_PKG=""; \
	    for pkg in lld-19 lld-18 lld-17 lld; do \
	        if apt-get download $$pkg >/dev/null 2>&1; then \
	            DL_PKG=$$pkg; echo "  got: $$pkg"; break; \
	        fi; \
	    done; \
	    [ -n "$$DL_PKG" ] || { echo "ERROR: no lld package"; exit 1; }; \
	    for f in /tmp/$$DL_PKG*.deb; do \
	        [ -f "$$f" ] && dpkg-deb -x "$$f" /tmp/lld-ext; \
	    done; \
	    LD64_FOUND=$$(find /tmp/lld-ext -name "ld64.lld" 2>/dev/null | head -1); \
	    if [ -z "$$LD64_FOUND" ]; then \
	        LLD_DISP=$$(find /tmp/lld-ext -name "lld" -type f 2>/dev/null | head -1); \
	        [ -n "$$LLD_DISP" ] || { echo "ERROR: no lld binary"; exit 1; }; \
	        LD64_FOUND="$${LLD_DISP%/*}/ld64.lld"; \
	        ln -sf "$$LLD_DISP" "$$LD64_FOUND"; \
	    fi; \
	    ln -sf "$$LD64_FOUND" "$(LD64)"; \
	    echo "  linked: $(LD64) -> $$LD64_FOUND"; \
	fi
	@test -x "$(LD64)" || { echo "ERROR: $(LD64) missing"; exit 1; }
	@echo "[check] ld64.lld: $(LD64)"
	@$(LD64) --version 2>&1 | head -1

setup-lua:
	@if [ ! -d "$(LUA)" ]; then \
	    echo "[setup] downloading Lua 5.4.6"; \
	    cd /tmp && \
	        curl -sL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz && \
	        tar xzf lua.tgz -C /tmp/ || \
	        { echo "ERROR: Lua download failed"; exit 1; }; \
	fi
	@test -d "$(LUA)" || { echo "ERROR: Lua missing"; exit 1; }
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
	@printf "  ld64.lld  : "; [ -x "$(LD64)" ] && echo "$(LD64)" || echo "MISSING"
	@printf "  Lua       : "; [ -d "$(LUA)" ] && echo "$(LUA)" || echo "MISSING"
	@printf "  script.lua: "; [ -f "$(HERE)/script.lua" ] && echo "$$(wc -c < $(HERE)/script.lua) bytes" || echo "MISSING"
	@echo ""

$(SRC)/payload.h: $(HERE)/script.lua
	@mkdir -p $(SRC)
	@echo "[gen] payload.h from script.lua"
	@xxd -i $< > $@
	@sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' $@
	@sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' $@
	@printf "  size: "; wc -c < $@

$(WORK):
	@mkdir -p $(WORK)

$(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-14s " "$*.c"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/lua_$*.err \
	    || { printf "FAILED\n"; head -25 $(WORK)/lua_$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.c $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.c"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.mm $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.mm"
	@$(ZIG) cc $(CFLAGS) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(OUT): $(ALL_OBJS) | setup-lld
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " LINK   $(notdir $@)"
	@echo "═══════════════════════════════════════════════════════════"
	@rm -f $@
	@$(LD64) -dylib -arch arm64 -platform_version ios 14.0 16.5 \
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
