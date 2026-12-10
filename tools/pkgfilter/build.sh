#!/usr/bin/env bash
###############################################################################
# tools/pkgfilter/build.sh —— 构建 HideSU 包过滤模块（LSPosed / Xposed API 82）
#
#   ./build.sh            # javac → d8 → aapt2 → zipalign → apksigner
#
# 依赖：JDK 21、Android SDK platform android-34、build-tools 34.0.0
# 产物：dist/hidesu-pkgfilter.apk
#
# Xposed API：官方 api-82.jar 三个源都 404，本构建使用 vendored 编译期 stub
# （tools/pkgfilter/stubs，二进制名/方法签名与 api-82 一致），运行期由 LSPosed 提供真实类。
###############################################################################
set -euo pipefail
cd "$(dirname "$0")"

# javac 选择：JDK 21 生成的 class 会让 build-tools 34 的 d8(8.2) 抛 NPE，
# 因此优先用 JDK 11（Homebrew openjdk@11），没有则回退 /usr/bin。
if [ -z "${JAVA_HOME_BIN:-}" ]; then
  if [ -x /opt/homebrew/opt/openjdk@11/bin/javac ]; then
    JAVA_HOME_BIN=/opt/homebrew/opt/openjdk@11/bin
  else
    JAVA_HOME_BIN=/usr/bin
  fi
fi
SDK="${ANDROID_SDK:-${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}}"
BT="${BUILD_TOOLS:-$SDK/build-tools/34.0.0}"
ANDROID_JAR="${ANDROID_JAR:-$SDK/platforms/android-34/android.jar}"
JAVAC="${JAVAC:-$JAVA_HOME_BIN/javac}"
JAR="${JAR:-$JAVA_HOME_BIN/jar}"
KEYSTORE="${KEYSTORE:-debug.keystore}"
KS_PASS="android"
OUT_APK="dist/hidesu-pkgfilter.apk"

for f in "$JAVAC" "$JAR" "$ANDROID_JAR" "$BT/aapt2" "$BT/d8" "$BT/zipalign" "$BT/apksigner" "$JAVA_HOME_BIN/keytool"; do
  [ -e "$f" ] || { echo "! 缺少工具: $f" >&2; exit 1; }
done

echo "== 清理"
rm -rf build dist
mkdir -p build/classes build/stub-classes build/dex dist

echo "== 编译 Xposed API stub（仅编译期，不打包进 APK）"
find stubs -name '*.java' > build/stubs.list
"$JAVAC" -source 8 -target 8 -Xlint:-options -nowarn -cp "$ANDROID_JAR" -d build/stub-classes @build/stubs.list
"$JAR" cf build/xposed-stub.jar -C build/stub-classes .

echo "== 编译模块源码"
find src -name '*.java' > build/src.list
"$JAVAC" -source 8 -target 8 -Xlint:-options -nowarn -cp "$ANDROID_JAR:build/xposed-stub.jar" -d build/classes @build/src.list

echo "== d8 → classes.dex"
"$JAR" cf build/module.jar -C build/classes .
"$BT/d8" --release --min-api 27 --lib "$ANDROID_JAR" --output build/dex build/module.jar

echo "== aapt2 link（manifest + assets）"
"$BT/aapt2" link -o build/base.apk \
  --manifest AndroidManifest.xml \
  -A assets \
  -I "$ANDROID_JAR" \
  --min-sdk-version 27 --target-sdk-version 34 \
  --version-code 1 --version-name 1.0

echo "== 组装未签名 APK（加 classes.dex）"
cp build/base.apk build/unsigned.apk
( cd build && zip -q -j unsigned.apk dex/classes.dex )

echo "== zipalign + apksigner"
"$BT/zipalign" -f 4 build/unsigned.apk build/aligned.apk
if [ ! -f "$KEYSTORE" ]; then
  echo "   生成 debug keystore"
  "$JAVA_HOME_BIN/keytool" -genkeypair -keystore "$KEYSTORE" -alias androiddebugkey \
    -storepass "$KS_PASS" -keypass "$KS_PASS" -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
fi
"$BT/apksigner" sign --ks "$KEYSTORE" --ks-key-alias androiddebugkey \
  --ks-pass "pass:$KS_PASS" --key-pass "pass:$KS_PASS" \
  --out "$OUT_APK" build/aligned.apk
"$BT/apksigner" verify --print-certs "$OUT_APK" | head -5

echo "== 产物"
unzip -l "$OUT_APK"
echo "   $OUT_APK  sha256=$(shasum -a 256 "$OUT_APK" | cut -d' ' -f1)"
echo "   装机：adb install -r -g $OUT_APK"
