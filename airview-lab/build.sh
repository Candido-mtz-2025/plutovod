#!/usr/bin/env bash
set -euo pipefail
src="$1"
sdk="$2"
linker="$3"
out="$4"
mkdir -p "$out/objects"
exec > >(tee "$out/report.txt") 2>&1
dirs=(Classes CocoaAsyncSocket CocoaLumberjack HTTPServer iPad iPhone)
inc=()
for d in "${dirs[@]}"; do inc+=("-I$src/$d"); done
mapfile -t files < <(find "${dirs[@]/#/$src/}" -type f -name '*.m' | sort)
files+=("$src/AirView-main.m")
objs=()
failed=0
for f in "${files[@]}"; do
  o="$out/objects/$(basename "$f" .m).o"
  echo "Compiling $(basename "$f")"
  if clang -target armv7-apple-ios5.1 -isysroot "$sdk" -fblocks -fno-objc-arc -fno-stack-protector -Wno-deprecated-declarations -Wno-error=implicit-function-declaration -include "$src/AirView-Prefix.pch" "${inc[@]}" -c "$f" -o "$o"; then
    objs+=("$o")
  else
    echo "COMPILE_FAILED: $f"
    failed=1
  fi
done
if (( failed )); then exit 1; fi
"$linker" -arch armv7 -ios_version_min 5.1 -syslibroot "$sdk" -L"$sdk/usr/lib" -F"$sdk/System/Library/Frameworks" -framework Foundation -framework UIKit -framework CoreGraphics -framework MediaPlayer -framework CFNetwork -framework Security -framework CoreFoundation -framework CoreMedia -framework CoreVideo -lSystem -lobjc -o "$out/AirView" "$sdk/usr/lib/crt1.3.1.o" "${objs[@]}"
file "$out/AirView"
"${linker%-ld}-otool" -l "$out/AirView" | grep -A4 LC_VERSION_MIN_IPHONEOS
"${linker%-ld}-otool" -L "$out/AirView"
echo "AIRVIEW_LINK_OK (not signed, not installed, not a tested IPA)"
