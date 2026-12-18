#!/usr/bin/env bash
set -euo pipefail
base=airview-android-lab/android
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
test -n "$sdk"
platform="$sdk/platforms/android-35/android.jar"
test -f "$platform" || sdkmanager 'platforms;android-35'
tools="$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)"
mkdir -p out-android/classes out-android/dex
javac -source 8 -target 8 -encoding UTF-8 -cp "$platform" -d out-android/classes $(find "$base/src" -name '*.java')
"$tools/d8" --min-api 29 --lib "$platform" --output out-android/dex $(find out-android/classes -name '*.class')
"$tools/aapt2" link -I "$platform" --manifest "$base/AndroidManifest.xml" -o out-android/unsigned.apk
(cd out-android/dex && zip -q ../unsigned.apk classes.dex)
"$tools/zipalign" -f 4 out-android/unsigned.apk out-android/aligned.apk
keytool -genkeypair -keystore out-android/test.jks -storepass android -keypass android -alias airviewtest -keyalg RSA -keysize 2048 -validity 3650 -dname 'CN=AirView test'
"$tools/apksigner" sign --ks out-android/test.jks --ks-pass pass:android --key-pass pass:android --out out-android/AirView-TX-01.apk out-android/aligned.apk
"$tools/apksigner" verify --verbose out-android/AirView-TX-01.apk
