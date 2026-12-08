# ==================================================================
# Full Lua 5.4.6 build — 34 .c files (onelua.c excluded).
# ==================================================================

SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
MAKEFLAGS   += --no-print-directory
.DELETE_ON_ERROR:

HERE  := $(shell pwd)
SRC   := $(HERE)/src
WORK  := $(HERE)/.build
OUT   := $(HERE)/MeemoApp_vA1.dylib

SDK   ?= /tmp/theos-sdks/iPhoneOS16.5.sdk
LUA   ?= /tmp/lua-5.4.6

# LD64 resolved at runtime by setup-lld, stored in env file
LD64_ENV := $(HERE)/.build/ld64.env

ZIG ?= $(shell command -v zig 2>/dev/null)

# ══════════════════════════════════════════════════════════════════
LUA_ALL_SRCS   := $(basename $(notdir $(wildcard $(LUA)/src/*.c)))
LUA_REAL_SRCS  := $(filter-out onelua,$(LUA_ALL_SRCS))
LUA_OBJS       := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_REAL_SRCS)))

LUA_MAIN_FILES := lua luac
LUA_MAIN_OBJS  := $(addprefix $(WORK)/lua_,$(addsuffix .o,$(LUA_MAIN_FILES)))

PROJ_C    := ue types widgets bindings main
PROJ_MM   := overlay
PROJ_OBJS := $(addprefix $(WORK)/,$(addsuffix .o,$(PROJ_C) $(PROJ_MM)))

ALL_OBJS  := $(LUA_OBJS) $(PROJ_OBJS)

COMMON_CFLAGS := -target aarch64-ios \
                 -isysroot $(SDK) \
                 -isystem $(SDK)/usr/include \
                 -F$(SDK)/System/Library/Frameworks \
                 -O2 -fvisibility=hidden \
                 -I$(SRC) -I$(LUA)/src

CFLAGS_LUA := $(COMMON_CFLAGS) -x c -std=c99 -D'system(cmd)=((void)(cmd),-1)' -c
CFLAGS_C   := $(COMMON_CFLAGS) -x objective-c -fno-objc-arc -c
CFLAGS_MM  := $(COMMON_CFLAGS) -x objective-c++ -fno-objc-arc -c

.PHONY: all clean setup check info \
        setup-zig setup-sdk setup-lld setup-lua

all: $(OUT)

# ==================================================================
info:
	@echo "Lua sources ($(words $(LUA_REAL_SRCS)) files, onelua excluded):"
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

# ══════════════════════════════════════════════════════════════════
# setup-lld — 3-tier resolution with explicit priority
# ══════════════════════════════════════════════════════════════════
setup-lld:
	@mkdir -p $(WORK)
	@rm -f $(LD64_ENV) "$(WORK)/ld64.lld"
	@echo "[setup-lld] resolving ld64.lld" ; \
	FOUND=""; \
	\
	# TIER 1: system ld64.lld \
	for candidate in /usr/lib/llvm-*/bin/ld64.lld /usr/bin/ld64.lld /usr/bin/ld64.lld-*; do \
	    if [ -x "$$candidate" ] && "$$candidate" --version >/dev/null 2>&1; then \
	        FOUND="$$candidate"; \
	        echo "  tier 1 (system): $$candidate"; \
	        break; \
	    fi; \
	done; \
	\
	# TIER 2: lld dispatcher from system (symlinked as ld64.lld) \
	if [ -z "$$FOUND" ]; then \
	    for dispatcher in /usr/lib/llvm-*/bin/lld /usr/bin/lld /usr/bin/lld-*; do \
	        if [ -x "$$dispatcher" ]; then \
	            FOUND="$$dispatcher"; \
	            echo "  tier 2 (dispatcher): $$dispatcher"; \
	            break; \
	        fi; \
	    done; \
	fi; \
	\
	# TIER 3: manual extract from .deb \
	if [ -z "$$FOUND" ]; then \
	    echo "  tier 3: manual extraction"; \
	    rm -rf /tmp/lld-ext /tmp/lld-*.deb /tmp/libllvm*.deb; \
	    mkdir -p /tmp/lld-ext; \
	    ( cd /tmp && \
	      VER=""; \
	      for v in "" -19 -18 -17 -16; do \
	          if apt-get download "lld$$v" >/dev/null 2>&1; then \
	              echo "  pkg: lld$$v"; \
	              VER="$$v"; \
	              break; \
	          fi; \
	      done; \
	      for pkg in "libllvm$${VER#-}" libllvm19 libllvm18 libllvm17 libllvm16 libllvm; do \
	          [ -n "$$pkg" ] && apt-get download "$$pkg" >/dev/null 2>&1 && { echo "  pkg: $$pkg"; break; }; \
	      done; \
	    ); \
	    for f in /tmp/lld-*.deb /tmp/libllvm*.deb; do \
	        [ -f "$$f" ] && dpkg-deb -x "$$f" /tmp/lld-ext; \
	    done; \
	    EXTRACTED=$$(find /tmp/lld-ext -name "lld" -type f 2>/dev/null | head -1); \
	    if [ -n "$$EXTRACTED" ]; then \
	        FOUND="$$EXTRACTED"; \
	        LLVM_LIB=$$(find /tmp/lld-ext -name "libLLVM*.so*" -type f 2>/dev/null | head -1); \
	        if [ -n "$$LLVM_LIB" ]; then \
	            echo "  extracted libLLVM: $$LLVM_LIB"; \
	            echo "export LD_LIBRARY_PATH=\"$${LLVM_LIB%/*}:\$$LD_LIBRARY_PATH\"" >> $(LD64_ENV); \
	        fi; \
	    fi; \
	fi; \
	\
	if [ -z "$$FOUND" ]; then \
	    echo "ERROR: could not find any lld binary"; \
	    echo "  tried: /usr/lib/llvm-*/bin/ld64.lld, /usr/bin/ld64.lld*, /usr/lib/llvm-*/bin/lld, apt extract"; \
	    exit 1; \
	fi; \
	\
	# Ensure argv[0] starts with ld64.lld so lld activates the Mach-O driver \
	case "$$(basename "$$FOUND")" in \
	    ld64.lld*) ;; \
	    *) ln -sf "$$FOUND" "$(WORK)/ld64.lld"; FOUND="$(WORK)/ld64.lld" ;; \
	esac; \
	\
	echo "export LLD_BIN=\"$$FOUND\"" >> $(LD64_ENV); \
	echo "[setup-lld] LLD_BIN=$$FOUND" ; \
	\
	. $(LD64_ENV) && "$$LLD_BIN" --version >/dev/null 2>&1 || \
	    { echo "ERROR: lld binary at $$FOUND does not run"; \
	      . $(LD64_ENV) && "$$LLD_BIN" --version 2>&1 | head -5; exit 1; }; \
	echo "[check] ld64.lld: $$FOUND" ; \
	. $(LD64_ENV) && "$$LLD_BIN" --version 2>&1 | head -1

setup-lua:
	@if [ ! -d "$(LUA)" ]; then \
	    echo "[setup] downloading Lua 5.4.6"; \
	    ( cd /tmp && \
	      curl -fsSL https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz && \
	      tar xzf lua.tgz -C /tmp/ ) || \
	        { echo "ERROR: Lua download failed"; exit 1; }; \
	fi
	@test -d "$(LUA)/src" || { echo "ERROR: Lua src missing"; exit 1; }
	@echo "[check] Lua: $(LUA) ($$(ls $(LUA)/src/*.c | wc -l) .c files)"

setup: setup-zig setup-sdk setup-lld setup-lua
	@echo "[setup] all tools verified"

check: setup
	@$(MAKE) _check_status

_check_status:
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " Toolchain status"
	@echo "═══════════════════════════════════════════════════════════"
	@printf "  zig       : "; $(ZIG) version
	@printf "  SDK       : "; [ -d "$(SDK)" ] && echo "$(SDK)" || echo "MISSING"
	@printf "  ld64.lld  : "; . $(LD64_ENV) 2>/dev/null && echo "$$LLD_BIN" || echo "MISSING"
	@printf "  Lua       : "; [ -d "$(LUA)" ] && echo "$(LUA)" || echo "MISSING"
	@printf "  Lua objs  : "; echo "$(words $(LUA_REAL_SRCS)) files (onelua excluded)"
	@printf "  Lua main  : "; echo "$(LUA_MAIN_FILES) (renamed per file)"
	@printf "  script.lua: "; [ -f "$(HERE)/script.lua" ] && echo "$$(wc -c < $(HERE)/script.lua) bytes" || echo "MISSING"
	@echo ""

# ==================================================================
$(SRC)/payload.h: $(HERE)/script.lua
	@mkdir -p $(SRC)
	@echo "[gen] payload.h from script.lua"
	@if command -v xxd >/dev/null 2>&1; then \
	    xxd -i $< > $@; \
	else \
	    python3 -c 'import sys; d=open(sys.argv[1],"rb").read(); print("unsigned char script_lua[] = {" + ",".join(f"0x{b:02x}" for b in d) + "};\nunsigned int script_lua_len = " + str(len(d)) + ";")' $< > $@; \
	fi
	@sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' $@
	@sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' $@
	@printf "  size: "; wc -c < $@

$(WORK):
	@mkdir -p $(WORK)

# ==================================================================
$(LUA_MAIN_OBJS): $(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-14s " "$*.c (main->lua_standalone_$*_main)"
	@$(ZIG) cc $(CFLAGS_LUA) -Dmain=lua_standalone_$*_main $< -o $@ 2>$(WORK)/lua_$*.err \
	    || { printf "FAILED\n"; head -25 $(WORK)/lua_$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/lua_%.o: $(LUA)/src/%.c | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] lua_%-14s " "$*.c"
	@$(ZIG) cc $(CFLAGS_LUA) $< -o $@ 2>$(WORK)/lua_$*.err \
	    || { printf "FAILED\n"; head -25 $(WORK)/lua_$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.c $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.c"
	@$(ZIG) cc $(CFLAGS_C) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

$(WORK)/%.o: $(SRC)/%.mm $(SRC)/payload.h | setup-zig setup-sdk setup-lua $(WORK)
	@printf "[cc] %-16s " "$*.mm"
	@$(ZIG) cc $(CFLAGS_MM) $< -o $@ 2>$(WORK)/$*.err \
	    || { printf "FAILED\n"; head -40 $(WORK)/$*.err; exit 1; }
	@printf "ok\n"

# ==================================================================
# Re-invoke make after setup-lua if Lua sources were not yet present at parse time
ifeq ($(strip $(LUA_REAL_SRCS)),)
$(OUT): setup-lua
	@$(MAKE) $@
else
$(OUT): $(ALL_OBJS) | setup-lld
	@echo ""
	@echo "═══════════════════════════════════════════════════════════"
	@echo " LINK   $(notdir $@)  [$(words $(ALL_OBJS)) objects]"
	@echo "═══════════════════════════════════════════════════════════"
	@if [ "$(words $(LUA_REAL_SRCS))" -lt 30 ]; then \
	    echo "ERROR: only $(words $(LUA_REAL_SRCS)) Lua sources — expected 34"; \
	    exit 1; \
	fi
	@test -f $(LD64_ENV) || { echo "ERROR: $(LD64_ENV) missing — run 'make setup-lld'"; exit 1; }
	@rm -f $@
	@. $(LD64_ENV) && "$$LLD_BIN" -dylib -arch arm64 -platform_version ios 14.0 16.5 \
	       -syslibroot $(SDK) -lSystem -lobjc -lc++ \
	       -undefined dynamic_lookup -x -adhoc_codesign \
	       -install_name @executable_path/Frameworks/MeemoApp.dylib \
	       -o $@ $(ALL_OBJS) 2>$(WORK)/link.err \
	    || { echo "LINK FAILED"; head -40 $(WORK)/link.err; rm -f $@; exit 1; }
	@file $@
	@ls -la $@
	@echo "✓ built $@"
endif

clean:
	@echo "[clean] removing $(WORK) and $(OUT)"
	@rm -rf $(WORK)
	@rm -f $(OUT)
