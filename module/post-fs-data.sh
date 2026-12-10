#!/system/bin/sh
###############################################################################
# HideSU post-fs-data —— 最早时机：属性清洗 + 目录准备
# 该阶段位于 zygote 之前，是 ro.* 属性唯一可靠的改写窗口
###############################################################################
MODDIR=${0%/*}
[ -f "$MODDIR/bin/lib.sh" ] || MODDIR=/data/adb/modules/hidesu_oneshot
. "$MODDIR/bin/lib.sh" 2>/dev/null

mkdir -p "$HS_BASE/state" "$HS_BASE/logs" "$HS_BASE/cache" "$HS_BASE/backup" "$HS_BASE/templates" 2>/dev/null
hs_log info "post-fs-data: 启动"

# 仅在用户开启「开机自动接管」时执行属性层
if [ "$(hs_cfg AUTO_APPLY 1)" = "1" ]; then
  hs_resetprop ro.debuggable 0
  hs_resetprop ro.secure 1
  hs_resetprop ro.build.tags release-keys
  hs_resetprop ro.build.type user
  hs_resetprop ro.boot.verifiedbootstate green
  hs_resetprop ro.boot.flash.locked 1
  hs_resetprop ro.boot.vbmeta.device_state locked
  hs_resetprop ro.force.debuggable 0
  hs_resetprop ro.adb.secure 1
  hs_resetprop ro.kernel.qemu 0
  hs_log info "post-fs-data: 属性层已写入"
fi

# 最早时机下发 sus_path / bootconfig（SUSFS 计划不跨重启，且越早越不易被目标进程抢先观测）
if [ "$(hs_cfg AUTO_APPLY 1)" = "1" ] && hs_susfs_present; then
  sh "$MODDIR/bin/selharden" apply --quiet >/dev/null 2>&1
  hs_log info "post-fs-data: selharden 已提前下发"
fi

# 记录启动 ID，供 service 判断是否为同一轮开机
cat /proc/sys/kernel/random/boot_id > "$HS_STATE/boot_id" 2>/dev/null
exit 0
