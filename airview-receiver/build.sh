#!/usr/bin/env bash
set -euo pipefail
src="$1"; sdk="$2"; crypto="$3"; plist="$4"; out="$5"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out/objects"
flags=(-target armv7-apple-ios5.1 -isysroot "$sdk" -std=gnu99 -O2 -fno-stack-protector -DPLIST_210 -DPLIST_230 -DNOHOLD -I"$src/lib" -I"$src/lib/llhttp" -I"$src/lib/playfair" -I"$src/lib/fairplay_v2" -I"$crypto/include" -I"$plist/include" -include "$here/legacy_time.h" -Werror=implicit-function-declaration)
failed=0
objects=()
for f in "$src"/lib/*.c "$src"/lib/llhttp/*.c "$src"/lib/playfair/*.c "$src"/lib/fairplay_v2/*.c "$src"/lib/dns_sd/*.c; do
    obj="$out/objects/$(basename "$(dirname "$f")")-$(basename "$f" .c).o"
    echo "Compiling $f"
    if clang "${flags[@]}" -c "$f" -o "$obj"; then
        objects+=("$obj")
    else
        echo "CORE_COMPILE_FAILED: $f"; failed=1
    fi
done
if (( failed )); then echo "CORE_BUILD_FAILED"; exit 1; fi
llvm-ar rcs "$out/libreceiver.a" "${objects[@]}"
llvm-ar t "$out/libreceiver.a" > "$out/members.txt"
clang "${flags[@]}" -c "$here/probe.c" -o "$out/probe.o"
echo "RECEIVER_OBJECTS_OK"
