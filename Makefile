# ==================================================================
# Mode A — NyxAimbot for PUBG Mobile
# Target: arm64 iOS (works on arm64 and arm64e devices)
# Build: zig cc + ld64.lld (Linux, no Xcode)
# ==================================================================

SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
MAKEFLAGS   += --no-print-directory

# ── Target platform ────────────────────────────────────────────────
ARCH       := arm64
TARGET     := arm64-ios
MIN_IOS    := 14.0
IOS_VER    := 16.5

# ── Paths ──────────────────────────────────────────────────────────
HERE     := $(CURDIR)
SRC      := $(HERE)/src
WORK     := $(HERE)/.build
OUT      := $(HERE)/MeemoApp_vA1.dylib
LD64_ENV := $(WORK)/ld64.env
SDK_DIR  := $(HERE)/vendor/sdk
ENTS     := $(HERE)/entitlements.plist

# ── External tool paths ────────────────────────────────────────────
SDK ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
LUA ?= /tmp/lua-5.4.6
ZIG ?= $(shell command -v zig 2>/dev/null)

# ══════════════════════════════════════════════════════════════════
# Source lists
# ══════════════════════════════════════════════════════════════════
LUA_SRCS  := $(filter-out lua luac onelua,$(basename $(notdir $(wildcard $(LUA)/src/*.c))))
LUA_OBJS  := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_SRCS)))

PROJ_C      := types widgets bindings main stubs
PROJ_C_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C)))

PROJ_MM      := overlay menu nyxlog
PROJ_MM_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_MM)))

SDK_OBJ   := $(WORK)/sdk_impl.o
ALL_OBJS  := $(LUA_OBJS) $(SDK_OBJ) $(PROJ_C_OBJS) $(PROJ_MM_OBJS)

# ══════════════════════════════════════════════════════════════════
# Compiler flags — target arm64
# ══════════════════════════════════════════════════════════════════
COMMON_CFLAGS := -target $(TARGET)$(MIN_IOS) \
                 -arch $(ARCH) \
                 -isysroot $(SDK) \
                 -isystem $(SDK)/usr/include \
                 -F$(SDK)/System/Library/Frameworks \
                 -O2 -fvisibility=hidden \
                 -I$(SRC) -I$(LUA)/src -I$(SDK_DIR)

CFLAGS_LUA := $(COMMON_CFLAGS) -x c -DLUA_USE_IOS -c
CFLAGS_C   := $(COMMON_CFLAGS) -x objective-c -fno-objc-arc -c
CFLAGS_MM  := $(COMMON_CFLAGS) -x objective-c++ -fno-objc-arc -c
CFLAGS_SDK := $(COMMON_CFLAGS) -x objective-c++ -std=c++17 \
              -fno-exceptions -fno-rtti -fno-objc-arc \
              -include cstdint -c

# ══════════════════════════════════════════════════════════════════
# Linker flags
# ══════════════════════════════════════════════════════════════════
LDFLAGS := -dylib \
           -arch $(ARCH) \
           -platform_version ios $(MIN_IOS) $(IOS_VER) \
           -undefined dynamic_lookup \
           -install_name @executable_path/Frameworks/MeemoApp.dylib \
           -x -S

# ══════════════════════════════════════════════════════════════════
.PHONY: all build clean setup check check-sdk info sign \
        setup-zig setup-sdk setup-lld setup-lua

all: check-sdk setup
	@$(MAKE) build

build: $(OUT) sign

# ══════════════════════════════════════════════════════════════════
info:
	@echo "Target:         $(TARGET)$(MIN_IOS)  (arch=$(ARCH))"
	@echo "Lua sources:    $(words $(LUA_SRCS)) files"
	@echo "Project C:      $(PROJ_C)"
	@echo "Project MM:     $(PROJ_MM)"
	@echo "SDK impl:       sdk_impl.c (C++)"
	@echo "Total objects:  $(words $(ALL_OBJS))"
	@echo ""
	@echo "SDK dir:        $(SDK_DIR)  ($$(ls $(SDK_DIR)/*.hpp 2>/dev/null | wc -l) files)"

# ══════════════════════════════════════════════════════════════════
# Sign with ldid — ad-hoc
# ══════════════════════════════════════════════════════════════════
sign: $(OUT)
	@echo "[sign] ldid ad-hoc $(notdir $(OUT))"
	@if [ -f "$(ENTS)" ]; then \
	    ldid -S"$(ENTS)" $(OUT) && echo "  with entitlements"; \
	else \
	    ldid -S $(OUT) && echo "  ad-hoc"; \
	fi
	@echo "[verify] file:       $$(file $(OUT) | sed 's/.*: //')"
	@echo "[verify] arch:       $$(lipo -archs $(OUT) 2>/dev/null || echo n/a)"
	@echo "[verify] signature:  $$(ldid -h $(OUT) 2>&1 | head -1 || echo n/a)"

# ══════════════════════════════════════════════════════════════════
# check-sdk — extract sdk.zip (any case), flatten properly
# ══════════════════════════════════════════════════════════════════
check-sdk:
	@SDK_ZIP=""; \
	for cand in sdk.zip SDK.zip Sdk.zip SDK.ZIP; do \
	    if [ -f "$(HERE)/$$cand" ]; then SDK_ZIP="$(HERE)/$$cand"; break; fi; \
	done; \
	if [ -z "$$SDK_ZIP" ]; then \
	    echo "ERROR: no sdk zip found"; \
	    echo "  expected one of: sdk.zip, SDK.zip, Sdk.zip, SDK.ZIP"; \
	    ls -la $(HERE) | head -20; \
	    exit 1; \
	fi; \
	echo "[check] SDK zip: $$SDK_ZIP ($$(ls -lh $$SDK_ZIP | awk '{print $$5}'))"; \
	if [ ! -f "$(SDK_DIR)/LUCFER-XO_Basic.hpp" ]; then \
	    echo "[setup] extracting to $(SDK_DIR)"; \
	    rm -rf "$(SDK_DIR)"; \
	    mkdir -p "$(SDK_DIR)"; \
	    unzip -qo "$$SDK_ZIP" -d "$(SDK_DIR)"; \
	    if [ -d "$(SDK_DIR)/SDK" ]; then \
	        echo "  flattening SDK/ prefix"; \
	        cp -a "$(SDK_DIR)/SDK/." "$(SDK_DIR)/"; \
	        rm -rf "$(SDK_DIR)/SDK"; \
	    fi; \
	fi; \
	if [ ! -f "$(SDK_DIR)/LUCFER-XO_Basic.hpp" ]; then \
	    echo "ERROR: LUCFER-XO_Basic.hpp missing after extract"; \
	    echo "  contents:"; ls -la $(SDK_DIR) | head -30; \
	    exit 1; \
	fi
	@test -f "$(SDK_DIR)/LUCFER-XO_ShadowTrackerExtra_classes.hpp" || { \
	    echo "ERROR: ShadowTrackerExtra_classes.hpp missing"; exit 1; \
	}
	@echo "[check] SDK ready: $$(ls $(SDK_DIR)/*.hpp 2>/dev/null | wc -l) hpp files"

# ══════════════════════════════════════════════════════════════════
setup: setup-zig setup-sdk setup-lld setup-lua
	@echo "[setup] all tools verified"

setup-zig:
	@test -x "$(ZIG)" || { echo "ERROR: zig not found"; exit 1; }
	@echo "[check] zig: $(ZIG) (v$$($(ZIG) version))"

setup-sdk:
	@if [ ! -d "$(SDK)" ]; then \
	    echo "[setup] downloading iPhoneOS$(IOS_VER).sdk"; \
	    rm -rf /tmp/theos-sdks; \
	    git clone --filter=blob:none --sparse --depth 1 \
	        https://github.com/theos/sdks /tmp/theos-sdks || \
	        { echo "ERROR: git clone failed"; exit 1; }; \
	    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS$(IOS_VER).sdk; \
	fi
	@test -d "$(SDK)" || { echo "ERROR: iOS SDK missing"; exit 1; }
	@echo "[check] iOS SDK: $(SDK)"

setup-lua:
	@if [ ! -d "$(LUA)/src" ]; then \
	    echo "[setup] downloading Lua 5.4.6"; \
	    cd /tmp && \
	        curl -fsSL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz && \
	        tar xzf lua.tgz -C /tmp/ || \
	        { echo "ERROR: Lua download failed"; exit 1; }; \
	fi
	@test -d "$(LUA)/src" || { echo "ERROR: Lua src missing"; exit 1; }
	@echo "[check] Lua: $(LUA) ($$(ls $(LUA)/src/*.c | wc -l) files)"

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
	    echo "[setup] extracting lld from apt"; \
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

check: check-sdk setup
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " Toolchain status"
	@echo "═══════════════════════════════════════════════════════════"
	@printf "  Target    : %s (%s)\n" "$(TARGET)$(MIN_IOS)" "$(ARCH)"
	@printf "  zig       : "; $(ZIG) version
	@printf "  iOS SDK   : "; [ -d "$(SDK)" ] && echo "$(SDK)" || echo "MISSING"
	@printf "  lld       : "; . $(LD64_ENV) 2>/dev/null && echo "$$LLD_BIN" || echo "MISSING"
	@printf "  Lua       : "; [ -d "$(LUA)/src" ] && echo "$$(ls $(LUA)/src/*.c | wc -l) files" || echo "MISSING"
	@printf "  UESDK     : "; [ -d "$(SDK_DIR)" ] && echo "$$(ls $(SDK_DIR)/*.hpp 2>/dev/null | wc -l) files" || echo "MISSING"
	@printf "  script.lua: "; [ -f "$(HERE)/script.lua" ] && echo "$$(wc -c < $(HERE)/script.lua) bytes" || echo "MISSING"
	@echo ""

# ══════════════════════════════════════════════════════════════════
# payload.h generation
# ══════════════════════════════════════════════════════════════════
$(SRC)/payload.h: $(HERE)/script.lua
	@mkdir -p $(SRC)
	@echo "[gen] payload.h"
	@if command -v xxd >/dev/null 2>&1; then \
	    xxd -i $< > $@; \
	else \
	    python3 -c 'import sys; d=open(sys.argv[1],"rb").read(); print("unsigned char script_lua[] = {" + ",".join(f"0x{b:02x}" for b in d) + "};\nunsigned int script_lua_len = " + str(len(d)) + ";")' $< > $@; \
	fi
	@sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' $@
	@sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' $@
	@wc -c < $@

$(WORK):
	@mkdir -p $(WORK)

# ══════════════════════════════════════════════════════════════════
# Compile rules
# ══════════════════════════════════════════════════════════════════
$(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-14s " "$*.c"
	@$(ZIG) cc $(CFLAGS_LUA) $< -o $@ 2>$(WORK)/lua_$*.err \
	    || { printf "FAILED\n"; head -20 $(WORK)/lua_$*.err; exit 1; }
	@printf "ok\n"

$(SDK_OBJ): $(SRC)/sdk_impl.c check-sdk | setup-zig setup-sdk $(WORK)
	@printf "[cc] sdk_impl.c       "
	@$(ZIG) cc $(CFLAGS_SDK) $< -o $@ 2>$(WORK)/sdk_impl.err \
	    || { printf "FAILED\n"; head -60 $(WORK)/sdk_impl.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.c $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.c"
	@$(ZIG) cc $(CFLAGS_C) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -30 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.mm $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.mm"
	@$(ZIG) c++ $(CFLAGS_MM) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -30 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

# ══════════════════════════════════════════════════════════════════
# Link
# ══════════════════════════════════════════════════════════════════
$(OUT): $(ALL_OBJS) | setup-lld
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " LINK   $(notdir $@)  [$(ARCH)]"
	@echo "        $(words $(ALL_OBJS)) objects"
	@echo "═══════════════════════════════════════════════════════════"
	@test $(words $(LUA_SRCS)) -ge 30 || { echo "ERROR: Lua incomplete"; exit 1; }
	@test -f $(LD64_ENV) || { echo "ERROR: $(LD64_ENV) missing"; exit 1; }
	@rm -f $@
	@. $(LD64_ENV) && "$$LLD_BIN" $(LDFLAGS) -o $@ $(ALL_OBJS) 2>$(WORK)/link.err \
	    || { echo "LINK FAILED"; head -50 $(WORK)/link.err; rm -f $@; exit 1; }
	@file $@
	@lipo -archs $@ 2>/dev/null || true
	@ls -lh $@
	@echo "✓ built $@"

clean:
	@echo "[clean] removing $(WORK) and $(OUT)"
	@rm -rf $(WORK)
	@rm -f $(OUT)
