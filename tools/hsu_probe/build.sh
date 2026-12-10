#!/usr/bin/env bash
###############################################################################
# tools/hsu_probe/build.sh —— 构建 HSU Zygisk 探针并打包成标准模块 zip
#
#   ./build.sh                 # 默认 arm64-v8a / Zygisk API v4
#   API_VERSION=5 ./build.sh   # 对齐上游 API v5（仅当 loader 支持时）
#   ABI=arm64-v8a NDK_BUILD=/path/to/ndk-build ./build.sh
#
# 产物：dist/hsu_probe-<version>.zip（module.prop + zygisk/<abi>.so）
# 本脚本只做离线构建，不接触设备。
###############################################################################
set -euo pipefail
cd "$(dirname "$0")"

NDK_BUILD="${NDK_BUILD:-/opt/homebrew/bin/ndk-build}"
NDK_ROOT="${NDK_ROOT:-/opt/homebrew/share/android-ndk}"
ABI="${ABI:-arm64-v8a}"
API_VERSION="${API_VERSION:-4}"
VERSION="$(grep -E '^version=' module.prop | head -1 | cut -d= -f2 | sed 's/^v//')"
OUT="dist/hsu_probe-${VERSION}.zip"
TOOLCHAIN="$NDK_ROOT/toolchains/llvm/prebuilt/darwin-x86_64/bin"
READELF="${READELF:-$TOOLCHAIN/llvm-readelf}"
NM="${NM:-$TOOLCHAIN/llvm-nm}"

[ -x "$NDK_BUILD" ] || { echo "! 缺 ndk-build: $NDK_BUILD" >&2; exit 1; }

echo "== 构建 hsu_probe (abi=$ABI api=$API_VERSION version=$VERSION)"
rm -rf obj libs staging dist
"$NDK_BUILD" NDK_PROJECT_PATH=. \
  APP_BUILD_SCRIPT=jni/Android.mk NDK_APPLICATION_MK=jni/Application.mk \
  APP_ABI="$ABI" API_VERSION="$API_VERSION" \
  NDK_OUT=obj NDK_LIBS_OUT=libs -j4

SO="libs/$ABI/libhsu_probe.so"
[ -f "$SO" ] || { echo "! 构建产物缺失: $SO" >&2; exit 1; }

echo "== 校验 ELF"
"$READELF" -h "$SO" | grep -E 'Class:|Machine:|Type:' || true
if "$READELF" -l "$SO" | grep -q 'LOAD.*0x4000'; then
  echo "   16KB page 对齐: yes"
else
  echo "   ! 16KB page 对齐: no（Android 15+ 可能拒载）" >&2
fi
if "$NM" -D --defined-only "$SO" | grep -q ' zygisk_module_entry$'; then
  echo "   zygisk_module_entry: 已导出"
else
  echo "! 未导出 zygisk_module_entry" >&2
  exit 1
fi

echo "== 打包模块 zip"
mkdir -p "staging/zygisk" dist
cp module.prop "staging/module.prop"
cp "$SO" "staging/zygisk/$ABI.so"
( cd staging && zip -r -X -q "../$OUT" . -x '*.DS_Store' )
unzip -l "$OUT"

echo "== 完成: $OUT ($(du -h "$OUT" | cut -f1))"
echo "   装机（待 captain 放行后）：adb push $OUT /data/local/tmp/ && adb shell 'ksud module install /data/local/tmp/$(basename "$OUT")'"
