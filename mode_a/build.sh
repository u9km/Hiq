#!/usr/bin/env bash
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK=/var/tmp/modea_build
SRC="$HERE/src"
OUT="$HERE/MeemoApp_vA1.dylib"

# --- 1. zig ---
ZIG=$(command -v zig 2>/dev/null || \
      ls /usr/local/lib/python3.*/site-packages/ziglang/zig 2>/dev/null | head -1)
if [ -z "$ZIG" ]; then
    echo "[1/7] installing zig 0.13.0"
    pip install -q ziglang==0.13.0
    ZIG=$(ls /usr/local/lib/python3.*/site-packages/ziglang/zig 2>/dev/null | head -1)
fi
echo "zig: $ZIG"
"$ZIG" version

# --- 2. SDK ---
SDK=/var/tmp/theos-sdks/iPhoneOS16.5.sdk
if [ ! -d "$SDK" ]; then
    echo "[2/7] downloading SDK"
    rm -rf /tmp/theos-sdks
    git clone --filter=blob:none --sparse --depth 1 \
        https://github.com/theos/sdks /tmp/theos-sdks
    git -C /tmp/theos-sdks sparse-checkout set iPhoneOS16.5.sdk
fi
ls "$SDK" >/dev/null || { echo "SDK not found"; exit 1; }

# --- 3. ld64.lld ---
LD=/var/tmp/lld-ext/usr/lib/llvm-19/bin/ld64.lld
if [ ! -x "$LD" ]; then
    echo "[3/7] installing ld64.lld"
    cd /tmp
    apt-get download lld-19 >/dev/null 2>&1
    rm -rf /tmp/lld-ext && mkdir -p /tmp/lld-ext
    for f in /tmp/lld-19*.deb; do dpkg-deb -x "$f" /tmp/lld-ext; done
    cd "$HERE"
fi

# --- 4. Lua 5.4 ---
LUA=/var/tmp/lua-5.4.6
if [ ! -d "$LUA" ]; then
    echo "[4/7] downloading Lua 5.4.6"
    cd /tmp
    curl -L https://www.lua.org/ftp/lua-5.4.6.tar.gz -o lua.tgz
    tar xzf lua.tgz -C /var/tmp/
fi

# --- 5. payload.h ---
echo "[5/7] generating payload.h"
mkdir -p "$SRC"
xxd -i "$HERE/script.lua" > "$SRC/payload.h"
sed -i -E 's/unsigned char [a-zA-Z0-9_]+\[\]/unsigned char script_lua[]/' "$SRC/payload.h"
sed -i -E 's/unsigned int [a-zA-Z0-9_]+_len/unsigned int script_lua_len/' "$SRC/payload.h"

# --- 6. compile ---
mkdir -p "$WORK"
echo "[6/7] compiling"
CFLAGS="-target aarch64-ios -isysroot $SDK -isystem $SDK/usr/include \
        -F$SDK/System/Library/Frameworks -O2 -fno-objc-arc \
        -fvisibility=hidden -I$SRC -I$LUA/src -x objective-c -c"

# Lua
for f in lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem load \
         lobject lopcodes loslib lparser lstate lstring ltable ltablib \
         ltm lundump lvm lzio lauxlib lbaselib ldblib liolib lmathlib \
         lcorolib lstrlib lutf8lib; do
    "$ZIG" cc $CFLAGS "$LUA/src/$f.c" -o "$WORK/lua_$f.o" >/dev/null 2>&1
done
"$ZIG" cc $CFLAGS "$LUA/src/linit.c" -o "$WORK/lua_linit.o" >/dev/null 2>&1

# Our code
"$ZIG" cc $CFLAGS "$SRC/ue.c"       -o "$WORK/ue.o"       > "$WORK/ue.log" 2>&1
"$ZIG" cc $CFLAGS "$SRC/types.c"    -o "$WORK/types.o"    > "$WORK/types.log" 2>&1
"$ZIG" cc $CFLAGS "$SRC/widgets.c"  -o "$WORK/widgets.o"  > "$WORK/widgets.log" 2>&1
"$ZIG" cc $CFLAGS "$SRC/bindings.c" -o "$WORK/bindings.o" > "$WORK/bindings.log" 2>&1
"$ZIG" cc $CFLAGS "$SRC/main.c"     -o "$WORK/main.o"     > "$WORK/main.log" 2>&1
"$ZIG" cc $CFLAGS "$SRC/overlay.mm" -o "$WORK/overlay.o"  > "$WORK/overlay.log" 2>&1

grep -c "error:" "$WORK"/*.log || true

# --- 7. link ---
echo "[7/7] linking"
rm -f "$OUT"
"$LD" -dylib -arch arm64 -platform_version ios 14.0 16.5 \
      -undefined dynamic_lookup -x -adhoc_codesign \
      -install_name @executable_path/Frameworks/MeemoApp.dylib \
      -o "$OUT" "$WORK"/*.o > "$WORK/link.log" 2>&1
echo "link exit=$? -> $OUT"
ls -la "$OUT"
file "$OUT"
