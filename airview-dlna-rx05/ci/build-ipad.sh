#!/usr/bin/env bash
set -euo pipefail
# Same pinned legacy toolchain as the already-successful RX01 build.
git clone --filter=blob:none --no-checkout https://github.com/EachAndOther/Legacy-iOS-SDKs.git legacy-sdks
git -C legacy-sdks sparse-checkout init --cone
git -C legacy-sdks sparse-checkout set iPhoneOS5.1.sdk
git -C legacy-sdks checkout f188cd4e635c290c8a041ce857981c3d1baebdc9
git clone https://github.com/tpoechtrager/cctools-port.git cctools-src
git -C cctools-src checkout e79d784d667816e4b15a0abd78828f9abb0a0b99
(cd cctools-src/cctools; CC=clang CXX=clang++ ./configure --target=arm-apple-darwin11 --prefix="$RUNNER_TEMP/cctools"; make -j2; make install)
base=airview-dlna-rx05
sdk="$PWD/legacy-sdks/iPhoneOS5.1.sdk"
obj=out-dlna-rx05/obj
app=out-dlna-rx05/AirViewDLNA5.app
mkdir -p "$obj" "$app"
flags=(-target armv7-apple-ios5.1 -isysroot "$sdk" -std=gnu99 -fno-stack-protector -Os -I"$base/src")
objects=()
for name in DLNA Net; do
    clang "${flags[@]}" -c "$base/src/$name.c" -o "$obj/$name.o"
    objects+=("$obj/$name.o")
done
for name in Receiver CacheProxy; do
    clang "${flags[@]}" -fblocks -fno-objc-arc -c "$base/src/$name.m" -o "$obj/$name.o"
    objects+=("$obj/$name.o")
done
"$RUNNER_TEMP/cctools/bin/arm-apple-darwin11-ld" -arch armv7 -ios_version_min 5.1 -syslibroot "$sdk" -L"$sdk/usr/lib" -F"$sdk/System/Library/Frameworks" -o "$app/AirViewDLNA5" "$sdk/usr/lib/crt1.3.1.o" "${objects[@]}" -framework Foundation -framework UIKit -framework CoreGraphics -framework MediaPlayer -framework AVFoundation -framework CoreMedia -framework QuartzCore -framework CoreFoundation -lSystem -lobjc
cp "$base/Info.plist" "$app/"
cp "$base"/icons/*.png "$app/"
curl --fail --location --retry 2 https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/ldid_linux_x86_64 -o "$RUNNER_TEMP/ldid"
echo "d7d8c8b06ec913b2778e3e2e0306b5383e83fafe994a3f8acf25f4a525e2a9e9  $RUNNER_TEMP/ldid" | sha256sum -c -
chmod 755 "$RUNNER_TEMP/ldid"
"$RUNNER_TEMP/ldid" -S -Hsha1 -Icom.medialite.airviewdlna5 "$app/AirViewDLNA5"
file "$app/AirViewDLNA5" | tee out-dlna-rx05/architecture.txt
grep -q 'Mach-O armv7' out-dlna-rx05/architecture.txt
tar -czf out-dlna-rx05/AirView-DLNA-RX05.app.tar.gz -C out-dlna-rx05 AirViewDLNA5.app
tar -tzf out-dlna-rx05/AirView-DLNA-RX05.app.tar.gz
sha256sum out-dlna-rx05/AirView-DLNA-RX05.app.tar.gz
