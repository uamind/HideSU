#!/system/bin/sh
###############################################################################
# HideSU 卸载：撤销 SUSFS 规划与属性改写
###############################################################################
MODDIR=${0%/*}
[ -f "$MODDIR/bin/lib.sh" ] || MODDIR=/data/adb/modules/hidesu_oneshot
. "$MODDIR/bin/lib.sh" 2>/dev/null

hs_log info "uninstall: 撤销 selharden 规划（sus_path / bootconfig）"
if hs_susfs_present; then
  sh "$MODDIR/bin/selharden" revert >/dev/null 2>&1
fi

hs_log info "uninstall: 撤销 SUSFS 规划"
if hs_susfs_present; then
  for p in $(echo "$(hs_hide_paths)" | tr ',' ' '); do
    hs_susfs rm_sus_path "$p"
  done
  for p in /data/adb/hidesu "$MODDIR"; do
    hs_susfs rm_sus_path "$p"
  done
fi

if [ -f "$HS_BASE/backup/props.bak" ]; then
  while IFS='=' read -r k v; do
    case "$k" in ''|'#'*) continue;; esac
    [ -n "$v" ] && hs_resetprop "$k" "$v"
  done < "$HS_BASE/backup/props.bak"
fi

rm -rf /data/adb/hidesu
exit 0
