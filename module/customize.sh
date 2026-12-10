#!/system/bin/sh
###############################################################################
# HideSU 一键隐身 —— 安装脚本
###############################################################################
# 约束：USB 调试永不自动关闭 —— 模块零 adb 开关写路径，永不读写 adb 设置（doc19 §0 / §9#5-E 承诺；发布 grep 检查项）
###############################################################################
SKIPUNZIP=0
HSU_DIR=/data/adb/hidesu
MODID=hidesu_oneshot

ui_print " "
ui_print "  ██╗  ██╗██╗██████╗ ███████╗███████╗██╗   ██╗"
ui_print "  ██║  ██║██║██╔══██╗██╔════╝██╔════╝██║   ██║"
ui_print "  ███████║██║██║  ██║█████╗  ███████╗██║   ██║"
ui_print "  ██╔══██║██║██║  ██║██╔══╝  ╚════██║██║   ██║"
ui_print "  ██║  ██║██║██████╔╝███████╗███████║╚██████╔╝"
ui_print "  ╚═╝  ╚═╝╚═╝╚═════╝ ╚══════╝╚══════╝ ╚═════╝"
ui_print "           一键隐身 · 单模块接管全栈"
ui_print " "

[ -z "$MODPATH" ] && abort "! 请在 KernelSU / Magisk 管理器内刷入"

# ---------- 平台判定 ----------
ENVTYPE="unknown"
if [ "$KSU" = "true" ]; then
  ENVTYPE="kernelsu"
  ui_print "- 平台: KernelSU $KSU_VER ($KSU_VER_CODE)"
elif [ -n "$MAGISK_VER" ]; then
  ENVTYPE="magisk"
  ui_print "- 平台: Magisk $MAGISK_VER"
else
  ui_print "- 平台: 未知（按 KernelSU 兼容模式继续）"
fi

if [ "$ARCH" != "arm64" ] && [ "$ARCH" != "arm" ]; then
  ui_print "! 仅针对 ARM 设备优化，当前: $ARCH"
fi

# ---------- 目录准备 ----------
# busybox ash（ksud 安装器执行环境）无 brace expansion：必须逐个 mkdir，禁止 {a,b,c} 写法。
# v3.0.0 的花括号写法在设备上只生成了字面目录 {state,logs,cache,backup,templates,lib,config}，
# config/ 从未创建 -> KB_PRESET/KB_WL 双双落空（PB-02 第一重死路的安装层根因，t10 收口）。
# lib/ 全树零引用（t11 盘点口径），从清单剔除。mkdir -p 天然幂等（已存在跳过）。
ui_print "- 初始化数据目录 $HSU_DIR"
mkdir -p "$HSU_DIR/state"
mkdir -p "$HSU_DIR/logs"
mkdir -p "$HSU_DIR/cache"
mkdir -p "$HSU_DIR/backup"
mkdir -p "$HSU_DIR/templates"
mkdir -p "$HSU_DIR/config"
mkdir -p "$HSU_DIR/targets"

# 幂等清理 v3.0.0 花括号缺陷遗留的字面目录（仅空目录 rmdir；非空保留并告警，不碰用户数据）
_lbrace="$HSU_DIR/{state,logs,cache,backup,templates,lib,config}"
if [ -d "$_lbrace" ]; then
  if rmdir "$_lbrace" 2>/dev/null; then
    ui_print "- 已清理 v3.0.0 遗留字面目录 {state,...}"
  else
    ui_print "! 历史字面目录非空，保留待人工处理: $_lbrace"
  fi
fi

# ---------- 权限 ----------
ui_print "- 设置权限"
set_perm_recursive "$MODPATH/bin" 0 0 0755 0755
set_perm_recursive "$MODPATH/deps" 0 0 0755 0644
set_perm_recursive "$MODPATH/webroot" 0 0 0755 0644
set_perm_recursive "$MODPATH/config" 0 0 0755 0644
set_perm_recursive "$MODPATH/ko" 0 0 0755 0644
set_perm "$MODPATH/customize.sh" 0 0 0755
set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755

# ---------- 默认配置（保留用户已有配置） ----------
if [ ! -f "$HSU_DIR/config.conf" ]; then
  cp -f "$MODPATH/config/default.conf" "$HSU_DIR/config.conf"
  ui_print "- 写入默认配置 config.conf"
fi
for f in "$MODPATH/config/targets.d/"*.conf; do
  [ -f "$f" ] || continue
  b=$(basename "$f")
  [ -f "$HSU_DIR/targets/$b" ] || cp -f "$f" "$HSU_DIR/targets/$b"
done

# K（doc19 §4.3）：keybox sha256 白名单预置（用户资产，存在即跳过；用户 put 真 keybox 后可自行回填）
if [ ! -f "$HSU_DIR/config/keybox_whitelist" ]; then
  if cp -f "$MODPATH/config/keybox_whitelist" "$HSU_DIR/config/keybox_whitelist" 2>/dev/null; then
    ui_print "- 预置 keybox 白名单 config/keybox_whitelist"
  fi
fi

# ---------- 环境探测 ----------
ui_print "- 探测内核能力"
SUSFS="no"
if command -v ksu_susfs >/dev/null 2>&1; then SUSFS="yes"; fi
if grep -qi "susfs" /proc/version 2>/dev/null; then SUSFS="yes"; fi
if [ -d /sys/kernel/susfs ] || [ -d /data/adb/ksu/susfs ]; then SUSFS="yes"; fi
ZYGISK="no"
if grep -qiE "zygisk" /proc/self/maps 2>/dev/null; then ZYGISK="yes"; fi
if [ -d /data/adb/modules/zygisksu ] || [ -d /data/adb/modules/zygisk-next ]; then ZYGISK="yes"; fi

printf 'SUSFS=%s\nZYGISK=%s\nENVTYPE=%s\nINSTALL_TS=%s\n' "$SUSFS" "$ZYGISK" "$ENVTYPE" "$(date +%s)" > "$HSU_DIR/state/env.conf"

ui_print "- SUSFS 内核补丁: $SUSFS"
ui_print "- Zygisk 环境: $ZYGISK"
[ "$SUSFS" = "no" ] && ui_print "! 未检测到 SUSFS：路径遮蔽层将降级为普通挂载隔离"

ui_print " "
ui_print "- 安装完成，重启后自动接管"
ui_print "- 打开模块 WebUI 点「一键隐藏」或执行: su -c hidesu apply"
ui_print " "
