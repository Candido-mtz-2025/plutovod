#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
CC="${CC:-cc}"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
flags=(-std=c99 -Wall -Wextra -Werror -O2 -I src)
for t in auto-crop catchup frame-pace video-fit; do
    "$CC" "${flags[@]}" "tests/test-$t.c" -o "$dir/$t"
    "$dir/$t"
    echo "$t: PASS"
done
"$CC" "${flags[@]}" tests/test_avc_bridge.c src/avc_bridge.c -o "$dir/avc"
"$dir/avc"
"$CC" "${flags[@]}" -pthread tests/test-avx.c src/AVXWire.c src/PCMRing.c -o "$dir/wire"
"$dir/wire"
"$CC" "${flags[@]}" -pthread tests/test-server.c src/AVXServer.c src/AVXWire.c -Wl,--wrap=avx_private_ipv4 -o "$dir/server"
"$dir/server"
