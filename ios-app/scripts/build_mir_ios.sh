#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
VENDOR_DIR="$IOS_APP_DIR/Vendor"
MIR_SRC="$VENDOR_DIR/mir"
OUT_LIB="$VENDOR_DIR/lib"
OUT_INC="$VENDOR_DIR/include"
OBJ_DIR="$VENDOR_DIR/obj-ios-arm64"

mkdir -p "$OUT_LIB" "$OUT_INC" "$OBJ_DIR"

if [ ! -d "$MIR_SRC/.git" ]; then
  git clone --depth 1 https://github.com/vnmakarov/mir.git "$MIR_SRC"
fi

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
CC="$(xcrun --sdk iphoneos --find clang)"
AR="$(xcrun --sdk iphoneos --find ar)"

SHIM_H="$OBJ_DIR/prism_ios_mir_shim.h"
cat <<'SHIM' > "$SHIM_H"
#ifndef PRISM_IOS_MIR_SHIM_H
#define PRISM_IOS_MIR_SHIM_H
#include <dlfcn.h>
#include <stdio.h>
#include <pthread.h>
/* iOS has no popen. */
#define popen(cmd, mode) ((FILE *)NULL)
#define pclose(f) (0)
/* pthread_jit_write_protect_np is declared but unavailable on iOS.
   Include pthread.h first, then redirect later calls through dlsym. */
static inline int prism_mir_jit_wp_supported(void) {
    typedef int (*fn_t)(void);
    fn_t fn = (fn_t)dlsym(RTLD_DEFAULT, "pthread_jit_write_protect_supported_np");
    return fn ? fn() : 0;
}
static inline void prism_mir_jit_wp_set(int enabled) {
    typedef void (*fn_t)(int);
    fn_t fn = (fn_t)dlsym(RTLD_DEFAULT, "pthread_jit_write_protect_np");
    if (fn) fn(enabled);
}
#define pthread_jit_write_protect_supported_np() prism_mir_jit_wp_supported()
#define pthread_jit_write_protect_np(x) prism_mir_jit_wp_set((x))
#endif
SHIM

CFLAGS=(
  -std=gnu11
  -O2
  -arch arm64
  -isysroot "$SDK_PATH"
  -miphoneos-version-min=17.0
  -DMIR_NO_GEN_DEBUG=1
  -I"$MIR_SRC"
  -I"$MIR_SRC/c2mir"
  -include "$SHIM_H"
)

echo "[build_mir_ios] Compiling upstream MIR AArch64 JIT + c2mir for iphoneos arm64..."
"$CC" "${CFLAGS[@]}" -c "$MIR_SRC/mir.c" -o "$OBJ_DIR/mir.o"
"$CC" "${CFLAGS[@]}" -c "$MIR_SRC/mir-gen.c" -o "$OBJ_DIR/mir-gen.o"
"$CC" "${CFLAGS[@]}" -c "$MIR_SRC/c2mir/c2mir.c" -o "$OBJ_DIR/c2mir.o"

rm -f "$OUT_LIB/libmir.a"
"$AR" rcs "$OUT_LIB/libmir.a" "$OBJ_DIR/mir.o" "$OBJ_DIR/mir-gen.o" "$OBJ_DIR/c2mir.o"

cp "$MIR_SRC/mir.h" "$MIR_SRC/mir-gen.h" "$MIR_SRC/mir-alloc.h" \
   "$MIR_SRC/mir-code-alloc.h" "$MIR_SRC/mir-dlist.h" "$MIR_SRC/mir-htab.h" \
   "$MIR_SRC/mir-varr.h" "$MIR_SRC/mir-bitmap.h" "$MIR_SRC/c2mir/c2mir.h" \
   "$OUT_INC/"

echo "[build_mir_ios] Built $OUT_LIB/libmir.a ($(du -h "$OUT_LIB/libmir.a" | awk '{print $1}'))"
