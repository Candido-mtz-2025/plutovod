#!/usr/bin/env bash
# Requires a working cross toolchain with iOS 5.1 SDK and ARMv7-capable linker.
set -euo pipefail
cd "$(dirname "$0")"
: "${IOS_SDK:?Set IOS_SDK to the path of iPhoneOS5.1.sdk}"
CC="${CLANG:-clang}"
command -v "$CC" >/dev/null
[[ -d "$IOS_SDK/System/Library/Frameworks/UIKit.framework" ]]
OUT="${1:-build}"
mkdir -p "$OUT/AirViewAndroidRX.app" "$OUT/obj"
app="$OUT/AirViewAndroidRX.app"
flags=(-target armv7-apple-ios5.1 -isysroot "$IOS_SDK" -miphoneos-version-min=5.1 -std=gnu99 -fblocks -fno-objc-arc -Os -I src -Wall -Wextra)
objects=()
for name in AVXWire AVXServer PCMRing PCMAudio avc_bridge; do
    "$CC" "${flags[@]}" -c "src/$name.c" -o "$OUT/obj/$name.o";objects+=("$OUT/obj/$name.o")
done
for name in AndroidReceiver LabLiveVideo; do
    "$CC" "${flags[@]}" -c "src/$name.m" -o "$OUT/obj/$name.o";objects+=("$OUT/obj/$name.o")
done
"$CC" -target armv7-apple-ios5.1 -isysroot "$IOS_SDK" -miphoneos-version-min=5.1 "${objects[@]}" -o "$app/AirViewAndroidRX" \
    -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework CoreMedia -framework CoreVideo -framework OpenGLES -framework MediaPlayer -framework AudioToolbox -framework CoreFoundation
cp Info.plist "$app/"
cp icons/*.png "$app/"
file "$app/AirViewAndroidRX"
if command -v ldid >/dev/null; then ldid -S "$app/AirViewAndroidRX"; else echo 'Unsigned binary; sign appropriately for your development device.'; fi
tar czf "$OUT/AirView-Android-RX03.app.tar.gz" -C "$OUT" AirViewAndroidRX.app
echo "Build assembled at $app (physical iPad validation still required)."
