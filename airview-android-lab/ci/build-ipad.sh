#!/usr/bin/env bash
set -euo pipefail
git clone --filter=blob:none --no-checkout https://github.com/EachAndOther/Legacy-iOS-SDKs.git legacy-sdks
git -C legacy-sdks sparse-checkout init --cone
git -C legacy-sdks sparse-checkout set iPhoneOS5.1.sdk
git -C legacy-sdks checkout f188cd4e635c290c8a041ce857981c3d1baebdc9
git clone https://github.com/tpoechtrager/cctools-port.git cctools-src
git -C cctools-src checkout e79d784d667816e4b15a0abd78828f9abb0a0b99
(cd cctools-src/cctools; CC=clang CXX=clang++ ./configure --target=arm-apple-darwin11 --prefix="$RUNNER_TEMP/cctools"; make -j2; make install)
sdk="$PWD/legacy-sdks/iPhoneOS5.1.sdk"
obj=out-ipad/obj
app=out-ipad/AirViewAndroid.app
mkdir -p "$obj" "$app"
flags=(-target armv7-apple-ios5.1 -isysroot "$sdk" -fno-stack-protector -Iairview-port -Iairview-receiver)
clang "${flags[@]}" -std=c99 -c airview-port/avc_bridge.c -o "$obj/avc.o"
clang "${flags[@]}" -fblocks -fno-objc-arc -c airview-receiver/LabLiveVideo.m -o "$obj/live.o"
clang "${flags[@]}" -fblocks -fno-objc-arc -c airview-android-lab/ipad/Receiver.m -o "$obj/app.o"
"$RUNNER_TEMP/cctools/bin/arm-apple-darwin11-ld" -arch armv7 -ios_version_min 5.1 -syslibroot "$sdk" -L"$sdk/usr/lib" -F"$sdk/System/Library/Frameworks" -o "$app/AirViewAndroid" "$sdk/usr/lib/crt1.3.1.o" "$obj/app.o" "$obj/live.o" "$obj/avc.o" -framework Foundation -framework UIKit -framework CoreGraphics -framework CoreMedia -framework CoreVideo -framework QuartzCore -framework OpenGLES -framework AudioToolbox -lSystem -lobjc
cp airview-android-lab/ipad/Info.plist "$app/"
cp airview-receiver/icons/*.png "$app/"
curl --fail --location --retry 2 https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/ldid_linux_x86_64 -o "$RUNNER_TEMP/ldid"
echo "d7d8c8b06ec913b2778e3e2e0306b5383e83fafe994a3f8acf25f4a525e2a9e9  $RUNNER_TEMP/ldid" | sha256sum -c -
chmod 755 "$RUNNER_TEMP/ldid"
"$RUNNER_TEMP/ldid" -S -Hsha1 -Icom.medialite.airviewandroid "$app/AirViewAndroid"
file "$app/AirViewAndroid"
tar -czf out-ipad/AirView-Android-RX01.tar.gz -C out-ipad AirViewAndroid.app
