#!/system/bin/sh
###############################################################################
# HideSU 公共库 —— 被 hidesu / selfcheck / depfetch / service.sh 引用
###############################################################################
# 允许外部覆盖，便于离线/沙箱验证（真机默认值不变）
: "${HS_BASE:=/data/adb/hidesu}"
: "${HS_LOG:=${HS_BASE}/logs/hidesu.log}"
: "${HS_STATE:=${HS_BASE}/state}"
: "${HS_CFG:=${HS_BASE}/config.conf}"
: "${HS_CACHE:=${HS_BASE}/cache}"
: "${HS_VERSION:=3.0.2}"

hs_ts() { date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo 0; }

hs_log() {
  _lvl="$1"; shift
  _msg="$*"
  printf '%s [%-4s] %s\n' "$(hs_ts)" "$_lvl" "$_msg" >> "$HS_LOG" 2>/dev/null
  printf '%s [%-4s] %s\n' "$(hs_ts)" "$_lvl" "$_msg"
}

hs_json_safe() { printf '%s' "$1" | tr -d '\n\r\t' | tr '"' "'"; }

hs_getprop() { getprop "$1" 2>/dev/null | head -1; }

# hs_cfg KEY DEFAULT
hs_cfg() {
  _k="$1"; _d="$2"
  # D-14：default.conf/targets/*.conf 的值可带行内注释（KEY=1 # 说明），
  # 读取端必须剥注释+去行尾空白，否则严格 ="1"/="0" 与数值比较全部漂移。
  # 用 BRE seds 而非 sed -E：busybox/toybox sed 对 -E 支持不齐，语义等价。
  _v=$(grep -E "^${_k}=" "$HS_CFG" 2>/dev/null | tail -1 | cut -d= -f2- | sed -e 's/[[:space:]]*#.*$//' -e 's/[[:space:]]*$//')
  [ -z "$_v" ] && _v="$_d"
  printf '%s' "$_v"
}

hs_cfg_set() {
  _k="$1"; _v="$2"
  [ -f "$HS_CFG" ] || : > "$HS_CFG"
  grep -vE "^${_k}=" "$HS_CFG" > "${HS_CFG}.tmp" 2>/dev/null
  printf '%s=%s\n' "$_k" "$_v" >> "${HS_CFG}.tmp"
  mv -f "${HS_CFG}.tmp" "$HS_CFG"
  chmod 600 "$HS_CFG" 2>/dev/null
}

# ---------------- 属性写入 ----------------
hs_resetprop_bin() {
  for _b in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop /debug_ramdisk/resetprop; do
    [ -x "$_b" ] && { printf '%s' "$_b"; return 0; }
  done
  if command -v resetprop >/dev/null 2>&1; then command -v resetprop; return 0; fi
  return 1
}

hs_resetprop() {
  _p="$1"; _v="$2"
  _b=$(hs_resetprop_bin)
  if [ -n "$_b" ]; then
    "$_b" -n "$_p" "$_v" >/dev/null 2>&1 && return 0
    "$_b" "$_p" "$_v" >/dev/null 2>&1 && return 0
  fi
  setprop "$_p" "$_v" >/dev/null 2>&1 && return 0
  return 1
}

# ---------------- 模块 / 包状态 ----------------
hs_mod_dir() { [ -n "$1" ] && printf '/data/adb/modules/%s' "$1"; }
hs_mod_installed() {
  _d="/data/adb/modules/$1"
  [ -d "$_d" ] && [ ! -e "/data/adb/modules/$1/remove" ] && return 0
  return 1
}
hs_mod_enabled() {
  hs_mod_installed "$1" || return 1
  [ -e "/data/adb/modules/$1/disable" ] && return 1
  return 0
}
hs_mod_version() {
  _d="/data/adb/modules/$1"
  [ -f "$_d/module.prop" ] && grep -E '^version=' "$_d/module.prop" | head -1 | cut -d= -f2-
}
hs_pkg_installed() {
  pm list packages 2>/dev/null | grep -qx "package:$1" && return 0
  return 1
}
hs_pkg_ver() {
  dumpsys package "$1" 2>/dev/null | grep -m1 versionName= | cut -d= -f2 | tr -d ' '
}

# ---------------- SUSFS ----------------
hs_susfs_bin() {
  _c=$(command -v ksu_susfs 2>/dev/null)
  [ -n "$_c" ] && [ -x "$_c" ] && { printf '%s' "$_c"; return 0; }
  for _b in /data/adb/ksu/bin/ksu_susfs /data/adb/modules/susfs4ksu/ksu_susfs /system/bin/ksu_susfs /data/adb/modules/susfs/ksu_susfs; do
    [ -x "$_b" ] && { printf '%s' "$_b"; return 0; }
  done
  return 1
}
hs_susfs_present() { hs_susfs_bin >/dev/null 2>&1; }
hs_susfs() { _b=$(hs_susfs_bin) || return 127; "$_b" "$@" >/dev/null 2>&1; }
hs_susfs_show() { _b=$(hs_susfs_bin) || return 1; "$_b" "$@" 2>&1; }

# ---------------- 环境探测 ----------------
hs_env_type() {
  if [ -d /data/adb/ksu ] || [ -d /data/adb/modules/ksu* ]; then echo "kernelsu"
  elif [ -d /data/adb/magisk ]; then echo "magisk"; else echo "unknown"; fi
}
hs_ksu_ver() {
  _v=$(/data/adb/ksu/bin/ksud --version 2>/dev/null | head -1)
  [ -n "$_v" ] && { printf '%s' "$_v"; return; }
  _v=$(hs_getprop ro.kernelsu.version)
  [ -n "$_v" ] && { printf '%s' "$_v"; return; }
  echo "unknown"
}
hs_susfs_ver() {
  _v=$(hs_susfs_show show version 2>/dev/null | head -1)
  [ -z "$_v" ] && _v=$(hs_susfs_show version 2>/dev/null | head -1)
  [ -z "$_v" ] && _v=$(grep -io 'susfs[^ ]*' /proc/version 2>/dev/null | head -1)
  [ -z "$_v" ] && _v="unavailable"
  printf '%s' "$(echo "$_v" | tr -d '\n' | cut -c1-42)"
}
hs_zygisk_on() {
  if [ -f /data/adb/modules/zygisksu/disable ] || [ -f /data/adb/modules/zygisk-next/disable ]; then echo 0; return; fi
  grep -qi zygisk /proc/self/maps 2>/dev/null && { echo 1; return; }
  hs_mod_installed zygisksu && { echo 1; return; }
  echo 0
}

# hs_zygisk_live —— 运行期真实证据（不看模块目录是否存在）
#   依据 docs/plans/16 §3 S1 门禁：Zygisk 未起来就必须中止 zygisk 类安装。
#   hs_zygisk_on 保留旧语义（「装了就算」），供 status/selfcheck 沿用；新逻辑一律走这里。
hs_zygisk_live() {
  if [ -f /data/adb/modules/zygisksu/disable ] || [ -f /data/adb/modules/zygisk-next/disable ]; then echo 0; return; fi
  grep -qi zygisk /proc/self/maps 2>/dev/null && { echo 1; return; }
  for _zlp in $(pidof zygote64 zygote 2>/dev/null); do
    [ -r "/proc/$_zlp/maps" ] || continue
    grep -qi zygisk "/proc/$_zlp/maps" 2>/dev/null && { echo 1; return; }
  done
  # Zygisk Next 1.5.x 把守护进程改名为 zn-*（真机实测：zn-daemon /
  # zn-nsdaemon-zygote{,_secondary} / zn-zygisk-companion64）；只认旧名
  # zygiskd 会把「已注入」误判成 module_only，S1 直接熔断。
  for _zln in zygiskd zygiskd64 zn-daemon zn-nsdaemon-zygote zn-nsdaemon-zygote_secondary; do
    [ -n "$(pidof "$_zln" 2>/dev/null)" ] && { echo 1; return; }
  done
  echo 0
}

# hs_zygisk_state -> live | pending_reboot | module_only | absent
hs_zygisk_state() {
  [ "$(hs_zygisk_live)" = "1" ] && { printf 'live'; return; }
  _zs_i=0
  hs_mod_installed zygisksu && _zs_i=1
  hs_mod_installed zygisk-next && _zs_i=1
  if [ "$_zs_i" = "1" ]; then
    if [ -e /data/adb/modules/zygisksu/update ] || [ -e /data/adb/modules/zygisk-next/update ]; then
      printf 'pending_reboot'
    else
      printf 'module_only'
    fi
    return
  fi
  printf 'absent'
}

hs_selinux() { getenforce 2>/dev/null || echo Unknown; }
hs_android() { hs_getprop ro.build.version.release; }

# hs_kmi —— 6.6.77-android15-Wild -> android15-6.6（与 ko/ 目录命名一致）
hs_kmi() {
  _kr=$(uname -r 2>/dev/null)
  _kk=$(printf '%s' "$_kr" | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
  _ka=$(printf '%s' "$_kr" | sed -n 's/.*-android\([0-9][0-9]*\).*/\1/p')
  [ -n "$_kk" ] && [ -n "$_ka" ] && printf 'android%s-%s' "$_ka" "$_kk"
}

# ---------------- 目标应用 ----------------
hs_targets() {
  _t=$(hs_cfg TARGETS "")
  [ -z "$_t" ] && _t=$(grep -hE '^TARGETS=' "$HS_BASE"/targets/*.conf 2>/dev/null | cut -d= -f2- | sed -e 's/[[:space:]]*#.*$//' -e 's/[[:space:]]*$//' | tr '\n' ' ' | sed 's/[[:space:]]*$//')
  printf '%s' "$_t"
}
hs_hide_paths() { hs_cfg HIDE_PATHS "/data/adb /data/adb/modules /data/adb/ksu /data/adb/magisk /system/bin/su /system/xbin/su"; }

# ---------------- 状态文件 ----------------
hs_state_get() {
  _f="${HS_STATE}/state.conf"
  [ -f "$_f" ] || return 1
  grep -E "^$1=" "$_f" | tail -1 | cut -d= -f2-
}
hs_state_set() {
  _f="${HS_STATE}/state.conf"
  touch "$_f"
  grep -vE "^$1=" "$_f" > "${_f}.tmp" 2>/dev/null
  printf '%s=%s\n' "$1" "$2" >> "${_f}.tmp"
  mv -f "${_f}.tmp" "$_f"
}

# ============================================================================
# 阶段状态机（docs/plans/16 §3 / §6）—— depfetch stage 的落库层
#   /data/adb/hidesu/state/stage
#     STAGE           已完成的最大阶段：INIT|S0..S5|DONE
#     PENDING_REBOOT  1 = 有阶段在等重启
#     PENDING_STAGE   等重启才能继续的阶段名（S1/S2/S3）
#     PENDING_BOOT    置位时的 boot_id，用来判定「重启是否真的发生过」
#     FAILED_AT       失败节点（空=正常）；S1 失败时同时关 zygisk 门禁
#     ZYGISK_GATE     open|blocked —— blocked 时禁止一切 zygisk 类安装
#     LAST_TS         最后推进时间
# ============================================================================
: "${HS_STAGE:=${HS_STATE}/stage}"

hs_stage_init() { mkdir -p "$HS_STATE" 2>/dev/null; [ -f "$HS_STAGE" ] || : > "$HS_STAGE" 2>/dev/null; }

hs_stage_get() { # KEY [DEFAULT]
  _sg=$(grep -E "^$1=" "$HS_STAGE" 2>/dev/null | tail -1 | cut -d= -f2-)
  [ -z "$_sg" ] && _sg="${2:-}"
  printf '%s' "$_sg"
}

hs_stage_set() { # KEY VALUE
  hs_stage_init
  grep -vE "^$1=" "$HS_STAGE" > "${HS_STAGE}.tmp" 2>/dev/null
  printf '%s=%s\n' "$1" "$2" >> "${HS_STAGE}.tmp"
  mv -f "${HS_STAGE}.tmp" "$HS_STAGE" 2>/dev/null
  chmod 600 "$HS_STAGE" 2>/dev/null
}

hs_stage_rank() { # INIT|S0..S5|DONE -> 0..7
  case "$1" in
    INIT|'') echo 0 ;;
    S0) echo 1 ;; S1) echo 2 ;; S2) echo 3 ;;
    S3) echo 4 ;; S4) echo 5 ;; S5) echo 6 ;;
    DONE) echo 7 ;;
    *) echo -1 ;;
  esac
}

hs_stage_next() { # 阶段名 -> 下一阶段名
  case "$1" in
    INIT) echo S0 ;; S0) echo S1 ;; S1) echo S2 ;; S2) echo S3 ;;
    S3) echo S4 ;; S4) echo S5 ;; S5) echo DONE ;; *) echo DONE ;;
  esac
}

hs_stage_current() { _sc=$(hs_stage_get STAGE INIT); [ -n "$_sc" ] || _sc=INIT; printf '%s' "$_sc"; }

hs_stage_done() { # STAGE
  hs_stage_set STAGE "$1"
  hs_stage_set LAST_TS "$(date +%s)"
  # t4c 修复：进入终态 S5 时清理待重启标记。否则会留下「STAGE=DONE 但 PENDING_REBOOT=1」
  # 的矛盾状态 → 每次开机都判定需要 resume，且被 boot_breaker 误判为「快速重启无推进」。
  if [ "$1" = "S5" ]; then
    hs_stage_clear_reboot 2>/dev/null
  fi
}

hs_stage_fail() { # STAGE REASON
  hs_stage_set FAILED_AT "$1"
  hs_stage_set FAILED_REASON "$2"
  hs_stage_set LAST_TS "$(date +%s)"
}

hs_stage_clear_fail() { hs_stage_set FAILED_AT ""; hs_stage_set FAILED_REASON ""; }

hs_boot_id() { # 本次开机的 boot_id（/proc 优先，状态目录兜底）
  _bi=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -d '\n')
  [ -n "$_bi" ] || _bi=$(cat "$HS_STATE/boot_id" 2>/dev/null | tr -d '\n')
  printf '%s' "$_bi"
}

hs_stage_reboot_pending() { [ "$(hs_stage_get PENDING_REBOOT 0)" = "1" ] && return 0; return 1; }

hs_stage_mark_reboot() { # STAGE —— 置位待重启并记录开机戳；同阶段重复重启计入独立桶（t4 方案 B）
  # 熔断判定：同阶段第 2 次重启且「阶段完成级（STAGE rank）无推进」→ 判定循环，
  # 写 FAILED_AT 并清 pending（返回 1，调用方应中止 reboot_required 出口，不下发重启）。
  # 正常流水线（S1 一次、S2 一次、S3 补偿一次）每阶段只 mark 一次，不会触发。
  _mr_st="$1"
  hs_stage_set PENDING_REBOOT 1
  hs_stage_set PENDING_STAGE "$_mr_st"
  hs_stage_set PENDING_BOOT "$(hs_boot_stamp)"
  hs_stage_set LAST_TS "$(date +%s)"
  _mr_k="REBOOT_ATTEMPTS_$_mr_st"
  _mr_n=$(hs_stage_get "$_mr_k" 0)
  case "$_mr_n" in ''|*[!0-9]*) _mr_n=0 ;; esac
  _mr_rank=$(hs_stage_rank "$(hs_stage_current)")
  [ "$_mr_rank" -ge 0 ] 2>/dev/null || _mr_rank=0
  _mr_prev=$(hs_stage_get REBOOT_LAST_STAGE "")
  _mr_prev_rank=$(hs_stage_get REBOOT_LAST_RANK "")
  case "$_mr_prev_rank" in ''|*[!0-9]*) _mr_prev_rank=-1 ;; esac
  if [ "$_mr_st" = "$_mr_prev" ] && [ "$_mr_n" -ge 1 ] && [ "$_mr_rank" = "$_mr_prev_rank" ]; then
    hs_stage_set "$_mr_k" "$((_mr_n + 1))"
    hs_stage_fail "$_mr_st" "同阶段重复重启无推进（$_mr_st 第 $((_mr_n + 1)) 次重启），熔断停机（t4 方案 B）"
    hs_stage_clear_reboot
    hs_log warn "重启协调: 同阶段重复重启熔断（$_mr_st 尝试 $((_mr_n + 1))，rank 停滞 $_mr_rank），FAILED_AT 已写、pending 已清"
    return 1
  fi
  hs_stage_set "$_mr_k" "$((_mr_n + 1))"
  hs_stage_set REBOOT_LAST_STAGE "$_mr_st"
  hs_stage_set REBOOT_LAST_RANK "$_mr_rank"
  return 0
}

# hs_boot_stamp —— 一次「开机」的唯一标识
#   boot_id 只覆盖整机重启；ksud soft-reboot 只重启 userspace、boot_id 不变，
#   因此再叠加 SERVICE_GEN（service.sh 每次启动 +1），两种重启都能被识别。
hs_boot_stamp() {
  _bst_id=$(hs_boot_id)
  _bst_gen=$(hs_stage_get SERVICE_GEN "")
  printf '%s|%s' "$_bst_id" "$_bst_gen"
}

hs_stage_reboot_seen() { # 1 = 置位之后确实重启过（开机戳变了）
  _pb=$(hs_stage_get PENDING_BOOT "")
  [ -z "$_pb" ] && { echo 0; return; }
  if [ "$_pb" != "$(hs_boot_stamp)" ]; then echo 1; else echo 0; fi
}

hs_stage_clear_reboot() {
  hs_stage_set PENDING_REBOOT 0
  hs_stage_set PENDING_STAGE ""
  hs_stage_set PENDING_BOOT ""
}

hs_stage_gate() { _gg=$(hs_stage_get ZYGISK_GATE open); [ -n "$_gg" ] || _gg=open; printf '%s' "$_gg"; }

# hs_stage_boot_breaker —— t4 方案 B：开机间隔熔断（仅在「有 pending 的续跑」语境调用，
# service.sh stage_resume 分支使用）。判定口径：本次开机与上次开机的间隔 <120s
# 且「阶段完成级（STAGE rank）」相对上次开机起点无推进 → 计数 +1；连续 2 次 →
# FAILED_AT + 清 pending + 返回 1（调用方应停机，不再续跑）。
# 阶段有推进或间隔 >=120s 都会重置计数——正常流水线（M0 实测 2 次 soft-reboot 间隔
# 12s 且每次都推进）永不触发。返回 0 = 未触发（本次开机戳已记录）。
hs_stage_boot_breaker() {
  # t4c 修复（发布阻断级）：STAGE 已 DONE 时不做熔断判断。
  #   原因：DONE 后阶段 rank 恒定，任何 <120s 的快速重启都会被判「开机偏快且无推进」，
  #   FAST_BOOT 累加到 2 就熔断 → 写 FAILED_AT 并 exit，导致 service.sh 不再续跑（真机实证）。
  #   另外无 pending 时也无需熔断。
  if [ "$(hs_stage_current)" = "DONE" ]; then return 0; fi
  if [ "$(hs_stage_get PENDING_REBOOT 0)" != "1" ]; then return 0; fi
  _bt_now=$(date +%s)
  _bt_last=$(hs_stage_get BOOT_LAST_TS 0)
  case "$_bt_last" in ''|*[!0-9]*) _bt_last=0 ;; esac
  _bt_rank=$(hs_stage_rank "$(hs_stage_current)")
  [ "$_bt_rank" -ge 0 ] 2>/dev/null || _bt_rank=0
  _bt_prev=$(hs_stage_get BOOT_LAST_RANK "")
  case "$_bt_prev" in ''|*[!0-9]*) _bt_prev=-1 ;; esac
  _bt_fast=0
  if [ "$_bt_last" -gt 0 ]; then
    _bt_gap=$((_bt_now - _bt_last))
    [ "$_bt_gap" -lt 120 ] && _bt_fast=1
  fi
  if [ "$_bt_fast" = "1" ] && [ "$_bt_rank" = "$_bt_prev" ]; then
    _bt_n=$(hs_stage_get FAST_BOOT_COUNT 0)
    case "$_bt_n" in ''|*[!0-9]*) _bt_n=0 ;; esac
    _bt_n=$((_bt_n + 1))
    hs_stage_set FAST_BOOT_COUNT "$_bt_n"
    if [ "$_bt_n" -ge 2 ]; then
      hs_stage_fail "$(hs_stage_get PENDING_STAGE resume)" "开机间隔熔断：连续 $_bt_n 次开机间隔 <120s 且阶段无推进（t4 方案 B）"
      hs_stage_clear_reboot
      hs_stage_set FAST_BOOT_COUNT 0
      hs_stage_set BOOT_LAST_TS "$_bt_now"
      hs_stage_set BOOT_LAST_RANK "$_bt_rank"
      hs_log warn "service: 开机间隔熔断触发（FAST_BOOT=$_bt_n，rank 停滞 $_bt_rank），FAILED_AT 已写、pending 已清，本次不续跑"
      return 1
    fi
    hs_log warn "service: 开机间隔偏快且阶段无推进（FAST_BOOT=$_bt_n/2），观察中"
  else
    hs_stage_set FAST_BOOT_COUNT 0
  fi
  hs_stage_set BOOT_LAST_TS "$_bt_now"
  hs_stage_set BOOT_LAST_RANK "$_bt_rank"
  return 0
}

# hs_backup_file SRC -> 0 新建备份 / 1 已有备份（不覆盖）/ 2 源不存在 / 3 失败
hs_backup_file() {
  _bf_src="$1"
  [ -f "$_bf_src" ] || return 2
  [ -f "$_bf_src.hidesu-bak" ] && return 1
  cp -f "$_bf_src" "$_bf_src.hidesu-bak" 2>/dev/null || return 3
  return 0
}

# ============================================================================
# 重启协调（docs/plans/16 §5；决策 B1 = 全自动，不弹确认）
#   软重启 ksud soft-reboot → 失败降级完整重启 svc power reboot → 再失败 reboot -f
#   HS_REBOOT_DRYRUN=1 只打印计划不执行（离线/演练验证）
# ============================================================================
hs_ksud() {
  if [ -n "${HS_KSUD:-}" ]; then
    [ -x "${HS_KSUD:-}" ] && { printf '%s' "${HS_KSUD:-}"; return 0; }
    return 1
  fi
  for _kb in /data/adb/ksu/bin/ksud /data/adb/ksud ksud; do
    case "$_kb" in
      */*) [ -x "$_kb" ] && { printf '%s' "$_kb"; return 0; } ;;
      *)   command -v "$_kb" >/dev/null 2>&1 && { printf '%s' "$_kb"; return 0; } ;;
    esac
  done
  return 1
}

hs_reboot_soft_ok() { hs_ksud >/dev/null 2>&1; }

# ---------------- 重启策略（v3.0.2：全程软重启）-------------------------------
# soft-only（默认）= 只允许 ksud soft-reboot；下发失败或等待超时都**不降级**到
#   「svc power reboot」/「reboot -f」。理由：临时 root（fastboot boot 的内核会话、
#   管理器临时提权）一旦整机重启就消失，降级等于把用户踢回未 root 状态，且阶段
#   流水线再也收敛不了。持久 root 下 soft-only 同样无害（只是少了兜底）。
# ladder = 旧行为（soft>full>force），仅在确认「持久刷入内核 + 不怕整机重启」时启用。
hs_reboot_policy() {
  _rbp_pol="${HS_REBOOT_POLICY:-}"
  [ -n "$_rbp_pol" ] || _rbp_pol=$(hs_cfg REBOOT_POLICY soft-only 2>/dev/null)
  [ -n "$_rbp_pol" ] || _rbp_pol=soft-only
  case "$_rbp_pol" in
    ladder|legacy|fallback) printf 'ladder' ;;
    *)                      printf 'soft-only' ;;
  esac
}

hs_reboot_soft_only() { [ "$(hs_reboot_policy)" = "soft-only" ]; }

# soft-only 下不降级，改为重发同一档（重试次数）
hs_reboot_soft_retry() {
  _rbsr="${HS_SOFT_RETRY:-}"
  [ -n "$_rbsr" ] || _rbsr=$(hs_cfg REBOOT_SOFT_RETRY 2 2>/dev/null)
  [ -n "$_rbsr" ] || _rbsr=2
  printf '%s' "$_rbsr"
}

# ---------------- 临时 root 模式（v3.0.2）------------------------------------
# temp_root 的语义只有一个：这一轮 root 靠「本次内核会话」活着（临时引导内核 /
# 管理器临时提权），整机重启即失效。据此约束：只走软重启、收敛后不得残留
# PENDING_REBOOT、收尾清 /data/local/tmp 临时件。
# 取值 auto（默认，等价 soft-only 安全策略）/ on / off。
hs_temproot_mode() {
  _trm="${HS_TEMP_ROOT:-}"
  [ -n "$_trm" ] || _trm=$(hs_cfg TEMP_ROOT auto 2>/dev/null)
  [ -n "$_trm" ] || _trm=auto
  case "$_trm" in
    on|1|yes|true)  printf 'on' ;;
    off|0|no|false) printf 'off' ;;
    *)              printf 'auto' ;;
  esac
}

# 0 = 当前按临时 root 对待（显式 on，或 auto 且重启策略是 soft-only）
hs_temproot_active() {
  case "$(hs_temproot_mode)" in
    on)   return 0 ;;
    off)  return 1 ;;
    *)    hs_reboot_soft_only && return 0; return 1 ;;
  esac
}

# 临时 root 痕迹收尾：只清本模块自己产生的临时件，不碰别人的东西
hs_tidy_tmp() {
  _tt_hit=0
  for _tt_f in /data/local/tmp/hidesu-* /data/local/tmp/hs-v* /data/local/tmp/hidsu-*; do
    [ -e "$_tt_f" ] || continue
    rm -rf "$_tt_f" 2>/dev/null && _tt_hit=$((_tt_hit + 1))
  done
  printf '%s' "$_tt_hit"
}

# hs_reboot_plan [soft|full|force] —— 打印本次将采用的执行方式（可断言、可演练）
# soft-only 策略下永远只输出 soft 一档；full/force 请求被策略拒绝（打印软重启计划）。
hs_reboot_plan() {
  _rpp_mode="$1"
  [ -n "$_rpp_mode" ] || _rpp_mode=soft
  if hs_reboot_soft_only; then
    if hs_reboot_soft_ok; then
      _rpp_k=$(hs_ksud)
      printf 'soft:%s soft-reboot' "$_rpp_k"
    else
      printf 'soft:unavailable(ksud 缺失，soft-only 不降级)'
    fi
    return 0
  fi
  case "$_rpp_mode" in
    soft)
      if hs_reboot_soft_ok; then
        _rpp_k=$(hs_ksud)
        printf 'soft:%s soft-reboot' "$_rpp_k"
      else
        printf 'full:svc power reboot'
      fi ;;
    full)  printf 'full:svc power reboot' ;;
    force) printf 'force:reboot -f' ;;
    *)     printf 'full:svc power reboot' ;;
  esac
}

# ---------------- 软重启封装（T3）：三档降级 + 生效判定 ----------------
# HS_KSUD / HS_SVC / HS_REBOOT_BIN 可指向替身，用于演练三种降级路径
hs_svc_bin() {
  if [ -n "${HS_SVC:-}" ]; then
    [ -x "${HS_SVC:-}" ] && { printf '%s' "${HS_SVC:-}"; return 0; }
    return 1
  fi
  for _rbsv in /system/bin/svc svc; do
    case "$_rbsv" in
      */*) [ -x "$_rbsv" ] && { printf '%s' "$_rbsv"; return 0; } ;;
      *)   command -v "$_rbsv" >/dev/null 2>&1 && { printf '%s' "$_rbsv"; return 0; } ;;
    esac
  done
  return 1
}

hs_reboot_bin() {
  if [ -n "${HS_REBOOT_BIN:-}" ]; then
    [ -x "${HS_REBOOT_BIN:-}" ] && { printf '%s' "${HS_REBOOT_BIN:-}"; return 0; }
    return 1
  fi
  for _rbrb in /system/bin/reboot reboot; do
    case "$_rbrb" in
      */*) [ -x "$_rbrb" ] && { printf '%s' "$_rbrb"; return 0; } ;;
      *)   command -v "$_rbrb" >/dev/null 2>&1 && { printf '%s' "$_rbrb"; return 0; } ;;
    esac
  done
  return 1
}

# 一档重启对应哪条命令（日志用）
hs_reboot_step_cmd() {
  case "$1" in
    soft)  _rstc=$(hs_ksud);       [ -n "$_rstc" ] && printf '%s soft-reboot' "$_rstc" || printf '(ksud 不可用)' ;;
    full)  _rstc=$(hs_svc_bin);    [ -n "$_rstc" ] && printf '%s power reboot' "$_rstc" || printf '(svc 不可用)' ;;
    force) _rstc=$(hs_reboot_bin); [ -n "$_rstc" ] && printf '%s -f' "$_rstc" || printf '(reboot 不可用)' ;;
  esac
}

# 降级顺序（soft 起点 = soft>full>force；full 起点 = full>force；force 起点 = force）
# soft-only 策略下恒为单档 soft：不降级 = 不会把用户从临时 root 里踢出去。
hs_reboot_ladder() {
  if hs_reboot_soft_only; then printf 'soft'; return 0; fi
  case "$1" in
    full)  printf 'full>force' ;;
    force) printf 'force' ;;
    *)     printf 'soft>full>force' ;;
  esac
}

# 生效判定基线：boot_completed + zygote pid + boot_id，任一变化即认为重启已开始
hs_boot_probe() {
  _rbp_bc=$(hs_getprop sys.boot_completed)
  _rbp_zp=$(pidof zygote64 zygote 2>/dev/null | tr '\n' ',')
  _rbp_id=$(hs_boot_id)
  printf '%s|%s|%s' "$_rbp_bc" "$_rbp_zp" "$_rbp_id"
}

hs_reboot_wait() { # 单档生效等待秒数（默认 60；M0 实测 soft-reboot 生效 ~12s，10s 临界不足，t4 定级 60s）
  _rbw="${HS_REBOOT_WAIT:-}"
  [ -n "$_rbw" ] || _rbw=$(hs_cfg STAGE_REBOOT_WAIT 60)
  [ -n "$_rbw" ] || _rbw=60
  printf '%s' "$_rbw"
}

hs_reboot_wait_effect() { # BASELINE SECONDS -> 0 表示已生效
  _rbwe_i=0
  while [ "$_rbwe_i" -lt "$2" ]; do
    if [ "$(hs_boot_probe)" != "$1" ]; then return 0; fi
    sleep 1
    _rbwe_i=$((_rbwe_i + 1))
  done
  return 1
}

# hs_reboot [soft|full|force] —— 按档位逐级降级；返回 0 表示已下发并生效
hs_reboot() {
  _rbm="$1"
  [ -n "$_rbm" ] || _rbm=soft
  _rbw=$(hs_reboot_wait)
  if [ "${HS_REBOOT_DRYRUN:-}" = "1" ]; then
    printf 'DRYRUN ladder=%s wait=%s\n' "$(hs_reboot_ladder "$_rbm")" "$_rbw"
    return 0
  fi
  _rbpol=$(hs_reboot_policy)
  hs_stage_set REBOOT_POLICY "$_rbpol"
  if [ "$_rbpol" = "soft-only" ]; then
    # 全程软重启：只发 ksud soft-reboot，不发也不降级 full/force
    _rbsr_max=$(hs_reboot_soft_retry)
    [ "$_rbsr_max" -ge 1 ] 2>/dev/null || _rbsr_max=1
    _rbk=$(hs_ksud)
    hs_log info "重启: 策略 soft-only / 单档等待 $_rbw 秒 / 最多重发 $_rbsr_max 次（不降级完整重启）"
    _rbtrace="soft"
    _rbsi=0
    while [ "$_rbsi" -lt "$_rbsr_max" ]; do
      _rbsi=$((_rbsi + 1))
      if [ -z "$_rbk" ]; then
        hs_log warn "重启: ksud 不可用，soft-only 策略下不下发硬重启 (attempt=$_rbsi)"
        break
      fi
      _rbbase=$(hs_boot_probe)
      hs_log info "重启: [$_rbsi/$_rbsr_max] soft -> $_rbk soft-reboot"
      _rbrc=1
      "$_rbk" soft-reboot >/dev/null 2>&1 && _rbrc=0
      if [ "$_rbrc" != "0" ]; then
        hs_log warn "重启: soft 下发失败（第 $_rbsi 次），soft-only 不降级，重发"
        sleep 2
        continue
      fi
      hs_stage_set REBOOT_MODE soft
      hs_stage_set REBOOT_STEPS "$_rbtrace"
      hs_log info "重启: soft 已下发，等待生效 (<= $_rbw 秒)"
      if hs_reboot_wait_effect "$_rbbase" "$_rbw"; then
        hs_log info "重启: soft 已生效 (steps=$_rbtrace)"
        return 0
      fi
      hs_log warn "重启: soft 在 $_rbw 秒内未生效（第 $_rbsi 次），soft-only 不降级，重发"
    done
    hs_stage_set REBOOT_STEPS "$_rbtrace"
    hs_log warn "重启: soft-only 策略下软重启未生效（重发 $_rbsi 次），保留待重启标记等人工处理"
    return 1
  fi
  hs_log info "重启: 起点 $_rbm / 降级链 $(hs_reboot_ladder "$_rbm") / 单档等待 $_rbw 秒"
  _rbtrace=""
  _rbstep=0
  for _rbs in $(hs_reboot_ladder "$_rbm" | tr '>' ' '); do
    _rbstep=$((_rbstep + 1))
    if [ -z "$_rbtrace" ]; then _rbtrace="$_rbs"; else _rbtrace="$_rbtrace>$_rbs"; fi
    _rbbase=$(hs_boot_probe)
    hs_log info "重启: [$_rbstep] $_rbs -> $(hs_reboot_step_cmd "$_rbs")"
    _rbrc=1
    case "$_rbs" in
      soft)
        _rbk=$(hs_ksud)
        [ -n "$_rbk" ] && { "$_rbk" soft-reboot >/dev/null 2>&1 && _rbrc=0; } ;;
      full)
        _rbsv=$(hs_svc_bin)
        [ -n "$_rbsv" ] && { "$_rbsv" power reboot >/dev/null 2>&1 && _rbrc=0; } ;;
      force)
        _rbf=$(hs_reboot_bin)
        [ -n "$_rbf" ] && { "$_rbf" -f >/dev/null 2>&1 && _rbrc=0; } ;;
    esac
    if [ "$_rbrc" != "0" ]; then
      hs_log warn "重启: $_rbs 下发失败，降级下一档"
      continue
    fi
    hs_stage_set REBOOT_MODE "$_rbs"
    hs_stage_set REBOOT_STEPS "$_rbtrace"
    if [ "$_rbs" = "force" ]; then
      hs_log info "重启: force 已下发（最后兜底，不再等待）"
      sleep 1
      return 0
    fi
    hs_log info "重启: $_rbs 已下发，等待生效 (<= $_rbw 秒)"
    if hs_reboot_wait_effect "$_rbbase" "$_rbw"; then
      hs_log info "重启: $_rbs 已生效 (steps=$_rbtrace)"
      return 0
    fi
    hs_log warn "重启: $_rbs 在 $_rbw 秒内未生效，降级下一档"
    hs_stage_set REBOOT_FALLBACK 1
  done
  hs_stage_set REBOOT_STEPS "$_rbtrace"
  hs_log warn "重启: soft/full/force 三档均未生效或下发失败 (steps=$_rbtrace)"
  return 1
}

# ---------------- 重启预算与续跑记录（B1 全自动的防死循环闸门） ----------------
hs_stage_reboot_count() {
  _rbc=$(hs_stage_get REBOOT_COUNT 0)
  [ -n "$_rbc" ] || _rbc=0
  printf '%s' "$_rbc"
}

hs_stage_reboot_budget() {
  _rbb=$(hs_cfg STAGE_MAX_REBOOTS 5)
  [ -n "$_rbb" ] || _rbb=5
  printf '%s' "$_rbb"
}

hs_stage_inc_reboot() {
  _rbi=$(hs_stage_reboot_count)
  _rbi=$((_rbi + 1))
  hs_stage_set REBOOT_COUNT "$_rbi"
  printf '%s' "$_rbi"
}

hs_stage_resume_mark() { # FROM RESULT TO
  hs_stage_set LAST_RESUME_FROM "$1"
  hs_stage_set LAST_RESUME_RESULT "$2"
  hs_stage_set LAST_RESUME_TO "$3"
  hs_stage_set LAST_RESUME_TS "$(date +%s)"
  hs_stage_set LAST_RESUME_AT "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
}

# hs_stage_should_resume -> 0 表示本次开机应当续跑（有待重启标记且重启已发生）
hs_stage_should_resume() {
  [ "$(hs_stage_get PENDING_REBOOT 0)" = "1" ] || return 1
  [ -n "$(hs_stage_get PENDING_STAGE '')" ] || return 1
  [ "$(hs_stage_reboot_seen)" = "1" ] || return 1
  return 0
}

# ---------------- 下载器 ----------------
hs_dl() { # url outfile
  _u="$1"; _o="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --connect-timeout 12 --max-time 600 -o "$_o" "$_u" >/dev/null 2>&1 && return 0
    return 1
  fi
  if command -v wget >/dev/null 2>&1; then
    wget -q -O "$_o" --timeout=60 "$_u" >/dev/null 2>&1 && return 0
    return 1
  fi
  if command -v busybox >/dev/null 2>&1; then
    busybox wget -q -O "$_o" "$_u" >/dev/null 2>&1 && return 0
    return 1
  fi
  if command -v toybox >/dev/null 2>&1; then
    toybox wget -q -O "$_o" "$_u" >/dev/null 2>&1 && return 0
  fi
  return 127
}

hs_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  elif command -v busybox >/dev/null 2>&1; then busybox sha256sum "$1" | cut -d' ' -f1
  elif command -v toybox >/dev/null 2>&1; then toybox sha256sum "$1" | cut -d' ' -f1
  else echo "nosha"; fi
}

hs_install_module() { # zip
  _z="$1"
  if command -v ksud >/dev/null 2>&1; then
    ksud module install "$_z" >/dev/null 2>&1 && return 0
  fi
  [ -x /data/adb/ksu/bin/ksud ] && { /data/adb/ksu/bin/ksud module install "$_z" >/dev/null 2>&1 && return 0; }
  if command -v magisk >/dev/null 2>&1; then
    magisk --install-module "$_z" >/dev/null 2>&1 && return 0
  fi
  [ -x /data/adb/magisk/magisk ] && { /data/adb/magisk/magisk --install-module "$_z" >/dev/null 2>&1; return 0; }
  return 1
}

# ============================================================================
# 能力探测 / 非 root 视角 / SELinux oracle —— selharden 与 selfcheck 共用
# 依据：docs/06-selinux检测面分析.md、docs/07-验证记录.md（Pixel 9 真机实测）
# ============================================================================

hs_busybox() {
  for _bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox /system/bin/busybox /system/xbin/busybox; do
    [ -x "$_bb" ] && { printf '%s' "$_bb"; return 0; }
  done
  _bc=$(command -v busybox 2>/dev/null)
  [ -n "$_bc" ] && [ -x "$_bc" ] && { printf '%s' "$_bc"; return 0; }
  return 1
}

# hs_as_uid UID CMD... —— 以目标 uid 视角执行（验证「非 su 进程」看到什么）
hs_as_uid() {
  _u="$1"; shift
  [ -n "$_u" ] || return 2
  _bb=$(hs_busybox) || return 127
  "$_bb" setuidgid "$_u" "$@" 2>/dev/null
}

hs_pkg_uid() {
  _pu=$(cmd package list packages -U 2>/dev/null | awk -v p="package:$1" '$1 == p { print $2 }' | tr -dc '0-9')
  if [ -n "$_pu" ]; then printf '%s' "$_pu"; return 0; fi
  _pu=$(dumpsys package "$1" 2>/dev/null | grep -m1 'userId=' | tr -dc '0-9')
  [ -n "$_pu" ] && printf '%s' "$_pu"
}

hs_target_uid() {
  if [ -n "${HS_TARGET_UID:-}" ]; then printf '%s' "$HS_TARGET_UID"; return 0; fi
  for _tp in $(hs_targets); do
    _tu=$(hs_pkg_uid "$_tp")
    [ -n "$_tu" ] && { printf '%s' "$_tu"; return 0; }
  done
  return 1
}

# hs_target_zygote —— 目标的 app_zygote 进程（selinuxfs 探测的实际执行者）
hs_target_zygote() {
  for _zp in $(hs_targets); do
    _pid=$(pidof "${_zp}_zygote" 2>/dev/null | head -1)
    [ -n "$_pid" ] && { printf '%s' "$_pid"; return 0; }
  done
  return 1
}

# ---------------- SUSFS 能力：特性表 / 内核配置 / 运行回执（三方） ----------------
hs_susfs_help() { _sb=$(hs_susfs_bin) || return 1; "$_sb" --help 2>&1; }
hs_susfs_cmd() { hs_susfs_help | grep -q "$1"; }
hs_susfs_features() { _sb=$(hs_susfs_bin) || return 1; "$_sb" show enabled_features 2>&1; }
hs_susfs_feature() { [ -n "$1" ] && hs_susfs_features | grep -qx "$1"; }

hs_kernel_config_src() {
  for _kc in "${HS_KCONFIG:-/proc/config.gz}" "/boot/config-$(uname -r)"; do
    [ -r "$_kc" ] && { printf '%s' "$_kc"; return 0; }
  done
  return 1
}

# hs_kernel_config_state NAME -> y|m|n|absent|unknown
hs_kernel_config_state() {
  _kn="$1"
  _ks=$(hs_kernel_config_src) || { printf 'unknown'; return; }
  case "$_ks" in
    *.gz) _kv=$(zcat "$_ks" 2>/dev/null | grep -m1 "^${_kn}=" | cut -d= -f2) ;;
    *)    _kv=$(grep -m1 "^${_kn}=" "$_ks" 2>/dev/null | cut -d= -f2) ;;
  esac
  if [ -n "$_kv" ]; then printf '%s' "$_kv"; return; fi
  case "$_ks" in
    *.gz) zcat "$_ks" 2>/dev/null | grep -q '^CONFIG_KSU_SUSFS' && printf 'absent' || printf 'unknown' ;;
    *)    grep -q '^CONFIG_KSU_SUSFS' "$_ks" 2>/dev/null && printf 'absent' || printf 'unknown' ;;
  esac
}

# hs_dmesg —— 允许 HS_DMESG_FILE 覆盖，便于离线复现回执判定
hs_dmesg() {
  if [ -n "${HS_DMESG_FILE:-}" ] && [ -r "$HS_DMESG_FILE" ]; then cat "$HS_DMESG_FILE"; return; fi
  dmesg 2>/dev/null
}

# hs_susfs_receipt CMD_SUSFS_XXX -> yes|no（内核 dmesg 是否留有该命令 ret: 0 回执）
hs_susfs_receipt() {
  [ -n "$1" ] || { printf 'unknown'; return; }
  _dr=$(hs_dmesg | grep "$1" | grep -c 'ret: 0')
  [ "${_dr:-0}" -gt 0 ] 2>/dev/null && printf 'yes' || printf 'no'
}

# hs_susfs_capability NAME [CMD] -> supported | cli-confirmed | kconfig-only | not-compiled | unknown
hs_susfs_capability() {
  _cn="$1"; _ccmd="$2"
  hs_susfs_feature "$_cn" && { printf 'supported'; return; }
  [ -n "$_ccmd" ] && [ "$(hs_susfs_receipt "$_ccmd")" = "yes" ] && { printf 'cli-confirmed'; return; }
  case "$(hs_kernel_config_state "$_cn")" in
    y|m) printf 'kconfig-only' ;;
    n|absent) printf 'not-compiled' ;;
    *) printf 'unknown' ;;
  esac
}

# ---------------- SUSFS 持久化配置：sus_path / open_redirect / logging ----------------
hs_susfs_suspath_list() { _sb=$(hs_susfs_bin) || return 1; "$_sb" config sus_path list 2>&1; }
hs_susfs_suspath_paths() {
  hs_susfs_suspath_list | sed -n 's/.*"path": *"\([^"]*\)".*/\1/p'
}
hs_susfs_suspath_add() { # PATH [loop]
  _sb=$(hs_susfs_bin) || return 127
  if [ "$2" = "loop" ]; then "$_sb" config sus_path add --loop "$1" >/dev/null 2>&1
  else "$_sb" config sus_path add "$1" >/dev/null 2>&1; fi
}
hs_susfs_suspath_remove() { _sb=$(hs_susfs_bin) || return 127; "$_sb" config sus_path remove "$1" >/dev/null 2>&1; }
# 运行期内核标记：SUSFS 没有 remove 命令，只能靠重启清除（见 docs/07 §九）
hs_susfs_suspath_runtime_add() { _sb=$(hs_susfs_bin) || return 127; "$_sb" add_sus_path "$1" >/dev/null 2>&1; }

hs_susfs_or_list() { _sb=$(hs_susfs_bin) || return 1; "$_sb" config open_redirect list 2>&1; }
hs_susfs_bootconfig_list() { _sb=$(hs_susfs_bin) || return 1; "$_sb" config cmdline_or_bootconfig list 2>&1; }

hs_susfs_logging_on() { hs_susfs_show config list_all 2>/dev/null | grep -q '"logging": *true'; }

# ---------------- bootconfig（/proc/bootconfig 自一致性） ----------------
# hs_bootconfig_gen OUT —— 从 /proc/bootconfig 复制并按期望值对齐
hs_bootconfig_gen() {
  _bo="$1"
  _bsrc="${HS_BOOTCONFIG_SRC:-/proc/bootconfig}"
  _bdg=$(hs_getprop ro.boot.vbmeta.digest)
  mkdir -p "${_bo%/*}" 2>/dev/null
  : > "${_bo}.tmp" || return 1
  if [ -r "$_bsrc" ]; then
    while IFS= read -r _bline; do
      [ -z "$_bline" ] && continue
      _bk=$(printf '%s' "$_bline" | cut -d= -f1 | tr -d ' ')
      case "$_bk" in
        androidboot.vbmeta.device_state) _bline='androidboot.vbmeta.device_state = "locked"' ;;
        androidboot.verifiedbootstate)   _bline='androidboot.verifiedbootstate = "green"' ;;
        androidboot.flash.locked)        _bline='androidboot.flash.locked = "1"' ;;
        androidboot.vbmeta.digest)       [ -n "$_bdg" ] && _bline="androidboot.vbmeta.digest = \"$_bdg\"" ;;
      esac
      printf '%s\n' "$_bline" >> "${_bo}.tmp"
    done < "$_bsrc"
  fi
  grep -q 'androidboot.verifiedbootstate' "${_bo}.tmp" 2>/dev/null || printf '%s\n' 'androidboot.verifiedbootstate = "green"' >> "${_bo}.tmp"
  grep -q 'androidboot.flash.locked' "${_bo}.tmp" 2>/dev/null || printf '%s\n' 'androidboot.flash.locked = "1"' >> "${_bo}.tmp"
  grep -q 'androidboot.vbmeta.device_state' "${_bo}.tmp" 2>/dev/null || printf '%s\n' 'androidboot.vbmeta.device_state = "locked"' >> "${_bo}.tmp"
  [ -n "$_bdg" ] && { grep -q 'androidboot.vbmeta.digest' "${_bo}.tmp" 2>/dev/null || printf 'androidboot.vbmeta.digest = "%s"\n' "$_bdg" >> "${_bo}.tmp"; }
  mv -f "${_bo}.tmp" "$_bo" && chmod 0644 "$_bo" 2>/dev/null
}

# hs_bootconfig_state FILE -> ok|partial|missing
hs_bootconfig_state() {
  _bf="$1"
  [ -s "$_bf" ] || { printf 'missing'; return; }
  _bn=0
  for _bk in verifiedbootstate flash.locked vbmeta.device_state; do
    grep -q "androidboot.$_bk" "$_bf" 2>/dev/null && _bn=$((_bn+1))
  done
  [ "$_bn" -eq 3 ] && printf 'ok' || printf 'partial'
}

# ---------------- SELinux oracle（t1 结论的两条真实数据源） ----------------
hs_selfs() { printf '%s' "${HS_SELFS:-/sys/fs/selinux}"; }

# hs_selinux_ctx_state CONTEXT -> exist|absent|skip（写 /sys/fs/selinux/context：0=类型存在）
hs_selinux_ctx_state() {
  _cf="$(hs_selfs)/context"
  [ -w "$_cf" ] || { printf 'skip'; return 0; }
  if printf '%s' "$1" > "$_cf" 2>/dev/null; then printf 'exist'; else printf 'absent'; fi
}

# hs_selinux_access_bitmap SCON TCON TCLASS -> allowed 位图（首字段）| unknown
hs_selinux_access_bitmap() {
  _af="$(hs_selfs)/access"
  [ -w "$_af" ] || { printf 'unknown'; return 0; }
  _aout=$( ( exec 3<>"$_af" 2>/dev/null || exit 1
              printf '%s %s %s' "$1" "$2" "$3" >&3 2>/dev/null || exit 1
              head -c 64 <&3 2>/dev/null ) 2>/dev/null | tr -d '\000' )
  _abm=$(printf '%s' "$_aout" | awk '{print $1}')
  [ -n "$_abm" ] && printf '%s' "$_abm" || printf 'unknown'
}

# hs_selinux_status_hex —— 20 字节 selinux_status_t 的十六进制
hs_selinux_status_hex() {
  _sf="$(hs_selfs)/status"
  [ -r "$_sf" ] || { printf 'unknown'; return 0; }
  od -An -tx1 "$_sf" 2>/dev/null | tr -d ' \n'
}

