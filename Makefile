SHELL       := /bin/bash
.SHELLFLAGS := -e -o pipefail -c
.ONESHELL:
MAKEFLAGS   += --no-print-directory

# ── Target platform ────────────────────────────────────────────────
ARCH         := arm64
TARGET       := aarch64-ios
MIN_IOS      := 14.0
IOS_VER      := 16.5

# ── Paths ──────────────────────────────────────────────────────────
HERE         := $(CURDIR)
SRC          := $(HERE)/src
WORK         := $(HERE)/.build
STAMPS       := $(WORK)/.stamps
OUT          := $(HERE)/MeemoApp_vA1.dylib
INSTALL_NAME := @rpath/$(notdir $(OUT))
LD64_ENV     := $(WORK)/ld64.env
SDK_DIR      := $(HERE)/vendor/sdk
ENTS         := $(HERE)/entitlements.plist

# ── External tools ─────────────────────────────────────────────────
SDK          ?= /tmp/theos-sdks/iPhoneOS$(IOS_VER).sdk
LUA          ?= /tmp/lua-5.4.6
ZIG          ?= $(shell command -v zig 2>/dev/null)

# ── Sources & Objects ──────────────────────────────────────────────
LUA_SRCS     := $(filter-out lua luac onelua,$(basename $(notdir $(wildcard $(LUA)/src/*.c))))
LUA_OBJS     := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_SRCS)))

PROJ_C       := types widgets bindings main stubs
PROJ_C_OBJS  := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C)))

PROJ_MM      := overlay menu nyxlog
PROJ_MM_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_MM)))

SDK_OBJ      := $(WORK)/sdk_impl.o
ALL_OBJS     := $(LUA_OBJS) $(SDK_OBJ) $(PROJ_C_OBJS) $(PROJ_MM_OBJS)
ALL_DEPS     := $(ALL_OBJS:.o=.d)

# ── Compiler Flags ─────────────────────────────────────────────────
COMMON_CFLAGS := -target $(TARGET).$(MIN_IOS)
COMMON_CFLAGS += -isysroot $(SDK)
COMMON_CFLAGS += -isystem $(SDK)/usr/include
COMMON_CFLAGS += -F$(SDK)/System/Library/Frameworks
COMMON_CFLAGS += -O2 -fvisibility=hidden
COMMON_CFLAGS += -MMD -MP
COMMON_CFLAGS += -I$(SRC) -I$(LUA)/src -I$(SDK_DIR)

CFLAGS_LUA    := $(COMMON_CFLAGS) -x c -DLUA_USE_IOS -c
CFLAGS_C      := $(COMMON_CFLAGS) -x objective-c -fno-objc-arc -c
CFLAGS_MM     := $(COMMON_CFLAGS) -x objective-c++ -std=c++17 -fno-objc-arc -c
CFLAGS_SDK    := $(COMMON_CFLAGS) -x c++ -std=c++17 -fno-exceptions -fno-rtti -include cstdint -c

# ── Linker Flags (iOS Mach-O dylib) ────────────────────────────────
LDFLAGS := -dylib
LDFLAGS += -arch $(ARCH)
LDFLAGS += -platform_version ios $(MIN_IOS) $(IOS_VER)
LDFLAGS += -syslibroot $(SDK)
LDFLAGS += -lSystem -lc++ -lobjc
LDFLAGS += -framework Foundation
LDFLAGS += -framework UIKit
LDFLAGS += -framework QuartzCore
LDFLAGS += -framework CoreGraphics
LDFLAGS += -undefined dynamic_lookup
LDFLAGS += -install_name $(INSTALL_NAME)
LDFLAGS += -x -S

# ══════════════════════════════════════════════════════════════════
.PHONY: all build rebuild clean distclean setup check check-sdk info sign
.PHONY: setup-zig setup-sdk setup-lld setup-lua

all: setup check-sdk
	@$(MAKE) build

build: $(OUT) sign

rebuild:
	@$(MAKE) clean
	@$(MAKE) all

# ══════════════════════════════════════════════════════════════════
# Directories & Stamps
# ══════════════════════════════════════════════════════════════════
$(WORK) $(STAMPS):
	@mkdir -p "$@"

STAMP_ZIG   := $(STAMPS)/zig.ok
STAMP_SDK   := $(STAMPS)/ios-sdk.ok
STAMP_LUA   := $(STAMPS)/lua.ok
STAMP_LLD   := $(STAMPS)/lld.ok
STAMP_UESDK := $(STAMPS)/uesdk.ok

# ══════════════════════════════════════════════════════════════════
# Toolchain Setup
# ══════════════════════════════════════════════════════════════════
setup: $(STAMP_ZIG) $(STAMP_SDK) $(STAMP_LLD) $(STAMP_LUA)
	@echo "[setup] all tools verified"

setup-zig: $(STAMP_ZIG)
$(STAMP_ZIG): | $(STAMPS)
	@test -x "$(ZIG)" || { echo "ERROR: zig not found"; exit 1; }
	echo "[check] zig: $(ZIG) (v$$($(ZIG) version))"
	touch "$@"

setup-sdk: $(STAMP_SDK)
$(STAMP_SDK): | $(STAMPS)
	@if [ ! -d "$(SDK)" ]; then
	  echo "[setup] downloading iPhoneOS$(IOS_VER).sdk"
	  rm -rf /tmp/theos-sdks
	  git clone --filter=blob:none --sparse --depth 1 https://github.com/theos/sdks /tmp/theos-sdks
	  git -C /tmp/theos-sdks sparse-checkout set "iPhoneOS$(IOS_VER).sdk"
	fi
	test -d "$(SDK)" || { echo "ERROR: iOS SDK missing at $(SDK)"; exit 1; }
	echo "[check] iOS SDK: $(SDK)"
	touch "$@"

setup-lua: $(STAMP_LUA)
$(STAMP_LUA): | $(STAMPS)
	@if [ ! -d "$(LUA)/src" ]; then
	  echo "[setup] downloading Lua 5.4.6"
	  cd /tmp
	  curl -fsSL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz
	  tar xzf lua.tgz -C /tmp/
	fi
	test -d "$(LUA)/src" || { echo "ERROR: Lua src missing at $(LUA)/src"; exit 1; }
	LUA_CNT=$$(find "$(LUA)/src" -maxdepth 1 -name '*.c' | wc -l)
	echo "[check] Lua: $(LUA) ($$LUA_CNT files)"
	touch "$@"

setup-lld: $(STAMP_LLD)
$(STAMP_LLD): | $(STAMPS)
	@rm -f "$(LD64_ENV)" "$(WORK)/ld64.lld"
	FOUND=""
	for c in /usr/lib/llvm-*/bin/ld64.lld /usr/bin/ld64.lld /usr/bin/ld64.lld-*; do
	  if [ -x "$$c" ] && "$$c" --version >/dev/null 2>&1; then
	    FOUND="$$c"
	    break
	  fi
	done
	if [ -z "$$FOUND" ]; then
	  for d in /usr/lib/llvm-*/bin/lld /usr/bin/lld /usr/bin/lld-[0-9]*; do
	    [ -x "$$d" ] || continue
	    ln -sf "$$d" "$(WORK)/ld64.lld"
	    if "$(WORK)/ld64.lld" --version >/dev/null 2>&1; then
	      FOUND="$(WORK)/ld64.lld"
	      break
	    fi
	  done
	fi
	if [ -z "$$FOUND" ]; then
	  echo "[setup] extracting lld from apt"
	  rm -rf /tmp/lld-ext /tmp/lld-*.deb /tmp/libllvm*.deb
	  mkdir -p /tmp/lld-ext
	  for v in 20 19 18 17 16; do
	    if (cd /tmp && apt-get download "lld-$$v" "libllvm$$v" >/dev/null 2>&1); then
	      break
	    fi
	  done
	  for f in /tmp/lld-*.deb /tmp/libllvm*.deb; do
	    if [ -f "$$f" ]; then
	      dpkg-deb -x "$$f" /tmp/lld-ext
	    fi
	  done
	  BIN=$$(find /tmp/lld-ext -name lld -type f | sed -n '1p')
	  LIB=$$(find /tmp/lld-ext -name 'libLLVM*.so*' | sed -n '1p')
	  if [ -n "$$BIN" ]; then
	    ln -sf "$$BIN" "$(WORK)/ld64.lld"
	    FOUND="$(WORK)/ld64.lld"
	    if [ -n "$$LIB" ]; then
	      echo "export LD_LIBRARY_PATH=\"$${LIB%/*}:\$$LD_LIBRARY_PATH\"" >> "$(LD64_ENV)"
	    fi
	  fi
	fi
	if [ -z "$$FOUND" ]; then
	  echo "ERROR: ld64.lld not found"
	  exit 1
	fi
	echo "export LLD_BIN=\"$$FOUND\"" >> "$(LD64_ENV)"
	. "$(LD64_ENV)"
	echo "[check] lld: $$("$$LLD_BIN" --version | sed -n '1p')"
	touch "$@"

# ══════════════════════════════════════════════════════════════════
# Game SDK Extraction & Validation
# ══════════════════════════════════════════════════════════════════
check-sdk: $(STAMP_UESDK)
$(STAMP_UESDK): | $(STAMPS)
	@SDK_ZIP=""
	for cand in sdk.zip SDK.zip Sdk.zip SDK.ZIP; do
	  if [ -f "$(HERE)/$$cand" ]; then
	    SDK_ZIP="$(HERE)/$$cand"
	    break
	  fi
	done
	if [ -z "$$SDK_ZIP" ]; then
	  echo "ERROR: no sdk zip found (expected sdk.zip / SDK.zip)"
	  ls -la "$(HERE)" | sed -n '1,20p'
	  exit 1
	fi
	echo "[check] SDK zip: $$SDK_ZIP ($$(ls -lh "$$SDK_ZIP" | awk '{print $$5}'))"
	if [ ! -f "$(SDK_DIR)/LUCFER-XO_Basic.hpp" ]; then
	  echo "[setup] extracting to $(SDK_DIR)"
	  rm -rf "$(SDK_DIR)"
	  mkdir -p "$(SDK_DIR)"
	  unzip -qo "$$SDK_ZIP" -d "$(SDK_DIR)"
	  if [ -d "$(SDK_DIR)/SDK" ]; then
	    echo "  flattening SDK/ prefix"
	    cp -a "$(SDK_DIR)/SDK/." "$(SDK_DIR)/"
	    rm -rf "$(SDK_DIR)/SDK"
	  fi
	  rm -f "$(SDK_DIR)/.DS_Store"
	fi
	for req in LUCFER-XO_Basic.hpp LUCFER-XO_CoreUObject_classes.hpp LUCFER-XO_Engine_classes.hpp; do
	  if [ ! -f "$(SDK_DIR)/$$req" ]; then
	    echo "ERROR: $$req missing in $(SDK_DIR)"
	    exit 1
	  fi
	done
	HPP_COUNT=$$(find "$(SDK_DIR)" -maxdepth 1 -name '*.hpp' | wc -l)
	echo "[check] UESDK ready: $$HPP_COUNT hpp files"
	touch "$@"

# ══════════════════════════════════════════════════════════════════
# Diagnostics
# ══════════════════════════════════════════════════════════════════
check: setup check-sdk
	@echo ""
	echo "═══════════════════════════════════════════════════════════"
	echo " Toolchain status"
	echo "═══════════════════════════════════════════════════════════"
	printf "  Target    : %s (%s)\n" "$(TARGET).$(MIN_IOS)" "$(ARCH)"
	printf "  Install   : %s\n" "$(INSTALL_NAME)"
	printf "  zig       : %s\n" "$$($(ZIG) version)"
	printf "  iOS SDK   : %s\n" "$(SDK)"
	. "$(LD64_ENV)"
	printf "  lld       : %s\n" "$$LLD_BIN"
	printf "  Lua       : %s files\n" "$$(find "$(LUA)/src" -maxdepth 1 -name '*.c' | wc -l)"
	printf "  UESDK     : %s files\n" "$$(find "$(SDK_DIR)" -maxdepth 1 -name '*.hpp' | wc -l)"
	if [ -f "$(HERE)/script.lua" ]; then
	  printf "  script.lua: %s bytes\n" "$$(wc -c < "$(HERE)/script.lua")"
	else
	  printf "  script.lua: MISSING\n"
	fi
	echo ""

info:
	@echo "Target:         $(TARGET).$(MIN_IOS)  (arch=$(ARCH))"
	echo "Output:         $(OUT)"
	echo "Install Name:   $(INSTALL_NAME)"
	echo "Lua sources:    $(words $(LUA_SRCS)) files"
	echo "Project C:      $(PROJ_C)"
	echo "Project MM:     $(PROJ_MM)"
	echo "SDK impl:       sdk_impl.c (C++17)"
	echo "Total objects:  $(words $(ALL_OBJS))"

# ══════════════════════════════════════════════════════════════════
# Payload Generation
# ══════════════════════════════════════════════════════════════════
$(SRC)/payload.h: $(HERE)/script.lua
	@mkdir -p "$(SRC)"
	echo "[gen] payload.h"
	if command -v xxd >/dev/null 2>&1; then
	  xxd -i "$<" > "$@.tmp"
	else
	  python3 -c 'import sys; d=open(sys.argv[1],"rb").read(); print("unsigned char script_lua[] = {" + ",".join(f"0x{b:02x}" for b in d) + "};\nunsigned int script_lua_len = " + str(len(d)) + ";")' "$<" > "$@.tmp"
	fi
	sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' "$@.tmp"
	sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' "$@.tmp"
	mv "$@.tmp" "$@"
	echo "  payload.h size: $$(wc -c < "$@") bytes"

# ══════════════════════════════════════════════════════════════════
# Compilation Rules
# ══════════════════════════════════════════════════════════════════
$(WORK)/lua_%.o: $(LUA)/src/%.c | $(STAMP_ZIG) $(STAMP_SDK) $(STAMP_LUA) $(WORK)
	@printf "[cc]  lua_%-14s " "$*.c"
	if ! $(ZIG) cc $(CFLAGS_LUA) -MF "$(@:.o=.d)" "$<" -o "$@" 2>"$(WORK)/lua_$*.err"; then
	  printf "FAILED\n"
	  sed -n '1,30p' "$(WORK)/lua_$*.err"
	  exit 1
	fi
	printf "ok\n"

$(SDK_OBJ): $(SRC)/sdk_impl.c | $(STAMP_UESDK) $(STAMP_ZIG) $(STAMP_SDK) $(WORK)
	@printf "[c++] %-18s " "sdk_impl.c"
	if ! $(ZIG) c++ $(CFLAGS_SDK) -MF "$(@:.o=.d)" "$<" -o "$@" 2>"$(WORK)/sdk_impl.err"; then
	  printf "FAILED\n"
	  sed -n '1,60p' "$(WORK)/sdk_impl.err"
	  exit 1
	fi
	printf "ok\n"

$(PROJ_C_OBJS): $(WORK)/%.o: $(SRC)/%.c $(SRC)/payload.h | $(STAMP_ZIG) $(STAMP_SDK) $(STAMP_LUA) $(WORK)
	@printf "[cc]  %-18s " "$*.c"
	if ! $(ZIG) cc $(CFLAGS_C) -MF "$(@:.o=.d)" "$<" -o "$@" 2>"$(WORK)/$*.err"; then
	  printf "FAILED\n"
	  sed -n '1,40p' "$(WORK)/$*.err"
	  exit 1
	fi
	printf "ok\n"

$(PROJ_MM_OBJS): $(WORK)/%.o: $(SRC)/%.mm $(SRC)/payload.h | $(STAMP_ZIG) $(STAMP_SDK) $(STAMP_LUA) $(WORK)
	@printf "[mm]  %-18s " "$*.mm"
	if ! $(ZIG) c++ $(CFLAGS_MM) -MF "$(@:.o=.d)" "$<" -o "$@" 2>"$(WORK)/$*.err"; then
	  printf "FAILED\n"
	  sed -n '1,40p' "$(WORK)/$*.err"
	  exit 1
	fi
	printf "ok\n"

# ══════════════════════════════════════════════════════════════════
# Linking
# ══════════════════════════════════════════════════════════════════
$(OUT): $(ALL_OBJS) | $(STAMP_LLD) $(STAMP_SDK)
	@echo ""
	echo "═══════════════════════════════════════════════════════════"
	echo " LINK   $(notdir $@)  [$(ARCH) / iOS $(MIN_IOS)+]"
	echo "        $(words $(ALL_OBJS)) objects"
	echo "═══════════════════════════════════════════════════════════"
	test "$(words $(LUA_SRCS))" -ge 30 || { echo "ERROR: Lua object list incomplete"; exit 1; }
	test -f "$(LD64_ENV)" || { echo "ERROR: $(LD64_ENV) missing"; exit 1; }
	rm -f "$@"
	. "$(LD64_ENV)"
	if ! "$$LLD_BIN" $(LDFLAGS) -o "$@" $(ALL_OBJS) 2>"$(WORK)/link.err"; then
	  echo "LINK FAILED"
	  sed -n '1,60p' "$(WORK)/link.err"
	  rm -f "$@"
	  exit 1
	fi
	echo "[verify] file: $$(file "$@" | sed 's/.*: //')"
	echo "[verify] size: $$(ls -lh "$@" | awk '{print $$5}')"
	if command -v llvm-objdump >/dev/null 2>&1; then
	  echo "[verify] linked dylibs:"
	  llvm-objdump --macho --dylibs-used "$@" | sed 's/^/  /'
	fi
	echo "✓ built $@"

# ══════════════════════════════════════════════════════════════════
# Signing (ldid)
# ══════════════════════════════════════════════════════════════════
sign: $(OUT)
	@echo "[sign] ldid $(notdir $(OUT))"
	if [ -f "$(ENTS)" ]; then
	  ldid -S"$(ENTS)" "$(OUT)"
	  echo "  signed with entitlements: $(ENTS)"
	else
	  ldid -S "$(OUT)"
	  echo "  signed ad-hoc"
	fi
	echo "[verify] signature: $$(ldid -h "$(OUT)" 2>&1 | sed -n '1p' || echo n/a)"

# ══════════════════════════════════════════════════════════════════
# Cleanup
# ══════════════════════════════════════════════════════════════════
clean:
	@echo "[clean] removing $(WORK) and $(OUT)"
	rm -rf "$(WORK)"
	rm -f "$(OUT)"

distclean: clean
	@echo "[distclean] removing $(SDK_DIR) and $(SRC)/payload.h"
	rm -rf "$(SDK_DIR)"
	rm -f "$(SRC)/payload.h"

-include $(ALL_DEPS)
