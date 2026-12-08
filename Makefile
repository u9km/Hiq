SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
MAKEFLAGS   += --no-print-directory

HERE  := $(shell pwd)
SRC   := $(HERE)/src
WORK  := $(HERE)/.build
OUT   := $(HERE)/MeemoApp_vA1.dylib

SDK   ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
LUA   ?= /tmp/lua-5.4.6
LD    ?= /tmp/lld-ext/ld64.lld

# ═══════════════════════════════════════════════════════════════
# zig resolution — requires zig to be in PATH.
# CI installs it explicitly; locally install with:
#   pip install ziglang==0.13.0
#   sudo ln -sf $(python3 -c "import ziglang,os;print(os.path.join(os.path.dirname(ziglang.__file__),'zig'))") /usr/local/bin/zig
# ═══════════════════════════════════════════════════════════════
ZIG ?= $(shell command -v zig 2>/dev/null)

LUA_SRCS  := lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem load \
             lobject lopcodes loslib lparser lstate lstring ltable ltablib \
             ltm lundump lvm lzio lauxlib lbaselib ldblib liolib lmathlib \
             lcorolib lstrlib lutf8lib linit
LUA_OBJS  := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_SRCS)))

PROJ_C    := ue types widgets bindings main
PROJ_MM   := overlay
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C) $(PROJ_MM)))

CFLAGS := -target aarch64-ios \
          -isysroot $(SDK) \
          -isystem $(SDK)/usr/include \
          -F$(SDK)/System/Library/Frameworks \
          -O2 -fno-objc-arc -fvisibility=hidden \
          -I$(SRC) -I$(LUA)/src \
          -x objective-c -c

.PHONY: all clean setup check setup-zig setup-sdk setup-lld setup-lua

all: $(OUT)

# ═══════════════════════════════════════════════════════════════
# Setup checks — each target VERIFIES, doesn't install silently
# ═══════════════════════════════════════════════════════════════
setup-zig:
	@if [ -z "$(ZIG)" ] || [ ! -x "$(ZIG)" ]; then \
	    echo "ERROR: zig not found in PATH"; \
	    echo "  fix: pip install ziglang==0.13.0"; \
	    echo "       sudo ln -sf \$$(python3 -c 'import ziglang,os;print(os.path.join(os.path.dirname(ziglang.__file__),\"zig\"))') /usr/local/bin/zig"; \
	    exit 1; \
	fi
	@echo "[check] zig: $(ZIG) (v$$($(ZIG) version))"

setup-sdk:
	@if [ ! -d "$(SDK)" ]; then \
	    echo "[setup] downloading iPhoneOS16.5.sdk (~221MB)"; \
	    rm -rf /tmp/theos-sdks; \
	    git clone --filter=blob:none --sparse --depth 1 \
	        https://github.com/theos/sdks /tmp/theos-sdks; \
	    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS16.5.sdk; \
	fi
	@test -d "$(SDK)" || { echo "ERROR: SDK missing at $(SDK)"; exit 1; }
	@echo "[check] SDK: $(SDK)"

setup-lld:
	@if [ ! -x "$(LD)" ]; then \
	    echo "[setup] downloading ld64.lld"; \
	    rm -rf /tmp/lld-ext && mkdir -p /tmp/lld-ext; \
	    cd /tmp; \
	    for pkg in lld-19 lld-18 lld-17 lld; do \
	        apt-get download $$pkg >/dev/null 2>&1 && { echo "  got: $$pkg"; break; }; \
	    done; \
	    for f in /tmp/lld-*.deb; do dpkg-deb -x "$$f" /tmp/lld-ext; done; \
	    LDBIN=$$(find /tmp/lld-ext -name ld64.lld -type f | head -1); \
	    [ -n "$$LDBIN" ] || { echo "ERROR: ld64.lld not found"; exit 1; }; \
	    ln -sf "$$LDBIN" "$(LD)"; \
	fi
	@test -x "$(LD)" || { echo "ERROR: $(LD) missing"; exit 1; }
	@echo "[check] ld64.lld: $(LD)"

setup-lua:
	@if [ ! -d "$(LUA)" ]; then \
	    echo "[setup] downloading Lua 5.4.6"; \
	    cd /tmp && curl -sL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz && \
	        tar xzf lua.tgz -C /tmp/; \
	fi
	@test -d "$(LUA)" || { echo "ERROR: Lua missing at $(LUA)"; exit 1; }
	@echo "[check] Lua: $(LUA)"

setup: setup-zig setup-sdk setup-lld setup-lua
	@echo "[setup] all tools verified"

check: setup

# ═══════════════════════════════════════════════════════════════
$(SRC)/payload.h: $(HERE)/script.lua
	@mkdir -p $(SRC)
	@echo "[gen] payload.h from script.lua"
	@xxd -i $< > $@
	@sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' $@
	@sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' $@
	@printf "  size: "; wc -c < $@

$(WORK):
	@mkdir -p $(WORK)

# ═══════════════════════════════════════════════════════════════
$(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-12s " "$*.c"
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

clean:
	@echo "[clean] removing $(WORK) and $(OUT)"
	@rm -rf $(WORK)
	@rm -f $(OUT)
