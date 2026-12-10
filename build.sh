#!/usr/bin/env bash
###############################################################################
# HideSU 打包脚本 —— 生成可直接刷入的模块 zip
# 用法: ./build.sh
###############################################################################
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(grep -E '^version=' module/module.prop | head -1 | cut -d= -f2 | sed 's/^v//')
OUT="dist/HideSU-${VERSION}.zip"
mkdir -p dist

find module -name '.DS_Store' -delete 2>/dev/null || true
rmdir module/webroot/mock module/webroot/assets 2>/dev/null || true

rm -f "$OUT"
find module -type d -exec chmod 755 {} \;
chmod 755 module/bin/* module/*.sh module/META-INF/com/google/android/update-binary
find module/webroot module/config module/deps -type f -exec chmod 644 {} \;
chmod 644 module/module.prop

(
  cd module
  zip -r -X -q "../${OUT}" . -x '*.DS_Store' -x '__MACOSX/*' -x '*.bak'
)

echo "== 打包完成: ${OUT}"
echo "== 文件数: $(unzip -l "$OUT" | tail -1 | awk '{print $2}')  大小: $(du -h "$OUT" | cut -f1)"
unzip -l "$OUT" | tail -6
