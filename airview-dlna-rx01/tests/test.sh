#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cc -std=c99 -pthread -Isrc src/DLNA.c src/Net.c tests/fixture.c -o "$tmp/fixture"
python3 tests/test.py "$tmp/fixture"
