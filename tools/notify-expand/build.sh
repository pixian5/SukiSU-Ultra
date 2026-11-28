#!/bin/bash
set -e
SDK="$HOME/Library/Android/sdk"
BT="$SDK/build-tools/36.0.0"
AJ="$SDK/platforms/android-36/android.jar"
cd "$(dirname "$0")"
rm -rf build && mkdir -p build/stub-classes build/classes build/dex

javac --release 11 -d build/stub-classes $(find stub -name '*.java')
jar cf build/api-stub.jar -C build/stub-classes .

javac --release 11 -cp build/api-stub.jar -d build/classes $(find src -name '*.java')

"$BT/d8" --release --min-api 33 --lib "$AJ" --output build/dex $(find build/classes -name '*.class')

"$BT/aapt2" link -o build/base.apk --manifest AndroidManifest.xml -I "$AJ" --min-sdk-version 33 --target-sdk-version 33

cd build
zip -j base.apk dex/classes.dex
mkdir -p assets && cp ../assets/xposed_init assets/
zip -r base.apk assets/
cd ..

"$BT/zipalign" -f 4 build/base.apk build/aligned.apk
KS="$HOME/.android/debug.keystore"
if [ ! -f "$KS" ]; then
  keytool -genkeypair -v -keystore "$KS" -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US" 2>/dev/null
fi
"$BT/apksigner" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android --out NotifyExpand.apk build/aligned.apk
echo "BUILD OK"
ls -lh NotifyExpand.apk
