#!/system/bin/sh
###############################################################################
# HideSU action —— KernelSU/Magisk 管理器「操作」按钮
###############################################################################
MODDIR=${0%/*}
[ -f "$MODDIR/bin/lib.sh" ] || MODDIR=/data/adb/modules/hidesu_oneshot
. "$MODDIR/bin/lib.sh" 2>/dev/null

. "$MODDIR/bin/lib.sh"
echo "=============================================="
echo " HideSU 一键隐身 · 一键接管"
echo "=============================================="
sh "$MODDIR/bin/depfetch" ensure
echo "----------------------------------------------"
sh "$MODDIR/bin/hidesu" apply
echo "----------------------------------------------"
sh "$MODDIR/bin/selharden" verify
echo "----------------------------------------------"
sh "$MODDIR/bin/selfcheck.sh"
echo "----------------------------------------------"
if [ -s "$HS_STATE/reboot_required" ]; then
  echo "！已安装新模块，建议重启后复测"
fi
echo "完成。"
