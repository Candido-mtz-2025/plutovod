#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cc -std=c99 -pthread -Isrc src/DLNA.c src/Net.c tests/fixture.c -o "$tmp/fixture"
python3 tests/test.py "$tmp/fixture"
cc -std=c99 -Isrc tests/recovery.c -lm -o "$tmp/recovery"
"$tmp/recovery"
echo "PASS: retry bounds, stopped/legacy exclusion, resume position and buffer gate"
cc -std=c99 -Isrc tests/cache.c -o "$tmp/cache"
"$tmp/cache"
echo "PASS: HTTP range validation, final partial block, 16 MB cache bound and LRU selection"
cc -std=c99 -Isrc tests/controls.c -lm -o "$tmp/controls"
"$tmp/controls"
echo "PASS: local seek clamping, unknown duration rejection and volume bounds"
