#!/usr/bin/env bash
###############################################################################
# HideSU v3.0.1 清机全量回归脚本（t12 准备 / t8 执行；不进 dist）
#
# 用法：
#   tools/regression-v301.sh --dry-run         只打印动作序列（设备只读探测允许执行）
#   tools/regression-v301.sh                   实际执行五阶段：备份→清机→刷入→收敛→验收
#   tools/regression-v301.sh --from wipe       从指定阶段起跑（backup|wipe|flash|converge|verify）
#   DEV=7b9107fd ZIP=dist/HideSU-3.0.1-rc.zip tools/regression-v301.sh --dry-run
#
# 硬约束：全程零触碰 adb_enabled（§0/doc19）——本脚本内置 adb_enabled 写路径正则自检，
#         任何 settings put/delete、resetprop/setprop 携带 adb_enabled 的行都会中止脚本。
#         每步幂等；失败即停并打印设备现场；春秋「<=1 项」为人工目视项（脚本标 MANUAL）。
###############################################################################

set -eu

DEV="7b9107fd"
ZIP="dist/HideSU-3.0.1-rc.zip"
HMA_PKG="org.frknkrc44.hma_oss"
BK_ROOT=".backup/regression"
TS_N="$(date +%Y%m%d-%H%M%S)"
BK="$BK_ROOT/$TS_N"
PRE_SNAP="/data/local/tmp/hs-v301/pre-snap"
LITERAL_DIR='/data/adb/hidesu/{state,logs,cache,backup,templates,lib,config}'
HS_BIN="/data/adb/modules/hidesu_oneshot/bin"
KMOD="/data/adb/ksu/bin/ksud"
WAIT_BOOT_S=180
CONVERGE_TIMEOUT_S=1200
POLL_INTERVAL_S=15
DRY=0
FROM="backup"
TO="verify"
BOOT_OBSERVED=""
ADB_ZIPNAME=""
VERIFY_PASS=0
VERIFY_FAIL=0
VERIFY_MANUAL=0

log()  { echo "[$(date +%H:%M:%S)] $*"; }
note() { echo "    $*"; }
die()  { log "[ABORT] $*"; dump_scene; exit 1; }

# ---------- adb_enabled 正则自检：本脚本自身不得含 adb 开关写路径 ----------
adb_selfcheck() {
  local hits
  hits=$(grep -n 'adb_enabled' "$0" \
    | grep -v '^[0-9]*:#' \
    | grep -v 'adb_selfcheck\|零触碰\|只读探针\|ADB 只读\|settings get global adb_enabled' \
    | grep -E 'settings put\|settings delete\|resetprop\|setprop' || true)
  if [ -n "$hits" ]; then
    echo "[ABORT] 脚本自身检测到疑似 adb_enabled 写路径（硬约束违规）："
    echo "$hits"
    exit 90
  fi
  log "[ok] adb_enabled 写路径自检零匹配（settings get 只读探针除外）"
}

# ---------- 设备命令封装：dry-run 只打印写动作，只读探测仍执行 ----------
devsh() {  # devsh <su命令串> <日志文件可为空串>
  local c="$1"
  local l=""
  if [ $# -ge 2 ]; then l="$2"; fi
  if [ "$DRY" = "1" ]; then
    echo "    [DRY] adb -s $DEV shell su -c '$c'"
  else
    if [ -n "$l" ]; then adb -s "$DEV" shell su -c "$c" > "$l" 2>&1; else adb -s "$DEV" shell su -c "$c"; fi
  fi
}
devpull() { # devpull <设备路径> <本地路径>
  local d="$1" p="$2"
  if [ "$DRY" = "1" ]; then
    echo "    [DRY] adb -s $DEV pull '$d' '$p'"
  else
    mkdir -p "$(dirname "$p")"
    if adb -s "$DEV" pull "$d" "$p" >/dev/null 2>&1; then note "pull $d -> $p"; else note "pull $d 失败/不存在（留待人工确认）"; fi
  fi
}
devpush() { # devpush <本地路径> <设备路径>
  local p="$1" d="$2"
  if [ "$DRY" = "1" ]; then
    echo "    [DRY] adb -s $DEV push '$p' '$d'"
  else
    adb -s "$DEV" push "$p" "$d" >/dev/null && note "push $p -> $d"
  fi
}
ro() { adb -s "$DEV" shell su -c "$1" 2>/dev/null || true; }   # 只读探测（dry-run 也执行）

# ---------- 失败现场 ----------
dump_scene() {
  echo "--------- 设备现场快照 ---------"
  mkdir -p "$BK" 2>/dev/null || true
  {
    echo "== $(date +%F-%T) =="
    echo "== modules =="
    adb -s "$DEV" shell su -c "ls /data/adb/modules/" 2>&1 || true
    echo "== stage =="
    adb -s "$DEV" shell su -c "cat /data/adb/hidesu/state/stage 2>/dev/null" 2>&1 || true
    echo "== stage_last =="
    adb -s "$DEV" shell su -c "cat /data/adb/hidesu/state/stage_last.json 2>/dev/null" 2>&1 || true
    echo "== uptime/boot_id =="
    adb -s "$DEV" shell su -c "uptime; cat /proc/sys/kernel/random/boot_id" 2>&1 || true
    echo "== hidesu.log tail =="
    adb -s "$DEV" shell su -c "tail -30 /data/adb/hidesu/logs/hidesu.log 2>/dev/null" 2>&1 || true
    echo "== stage.log tail =="
    adb -s "$DEV" shell su -c "tail -30 /data/adb/hidesu/logs/stage.log 2>/dev/null" 2>&1 || true
  } | tee "$BK/scene-on-abort.txt" 2>/dev/null || true
}

preflight() {
  log "=== 前置检查 ==="
  adb get-state -s "$DEV" >/dev/null 2>&1 || { log "[ABORT] 设备 $DEV 不在线"; exit 1; }
  ro "getprop sys.boot_completed" | grep -q "^1$" || die "设备未完成开机（sys.boot_completed != 1）"
  log "[ok] 设备在线且已开机"
  if ro "settings get global adb_enabled" | grep -q "^1$"; then
    log "[ok] ADB 只读探针：adb_enabled=1（取证通道固有前提，全程只读）"
  else
    log "[warn] adb_enabled 只读探针返回非 1——USB 调试状态异常，人工确认（脚本绝不修改）"
  fi
  if [ "$DRY" != "1" ] && [ ! -f "$ZIP" ]; then
    die "刷入包不存在：${ZIP}（t8 执行前确认 rc 包已产出）"
  fi
  if [ "$DRY" = "1" ]; then
    if [ -f "$ZIP" ]; then log "[ok] 刷入包在位：$ZIP"; else log "[warn] 刷入包尚不存在：${ZIP}（dry-run 继续打印）"; fi
  fi
  mkdir -p "$BK"
}

# ---------- 阶段 1：备份 ----------
stage_backup() {
  log "=== 阶段 1/5 备份 -> $BK ==="
  log "[动作] 拉取真 keybox / 白名单生效文件 / target.txt / HMA config / pif 自定义（若有）/ t11 回滚物"
  devpull /data/adb/hidesu/config/keybox.xml "$BK/hidesu-config-keybox.xml"
  devpull /data/adb/hidesu/config/keybox_whitelist "$BK/keybox_whitelist"
  devpull /data/adb/tricky_store/target.txt "$BK/target.txt"
  devpull /data/adb/tricky_store/keybox.xml "$BK/tricky-keybox.xml"
  devpull "$PRE_SNAP/tricky_keybox.xml.pre" "$BK/pre-snap-tricky_keybox.xml.pre"
  local hma_dirs hmad htag
  hma_dirs=$(ro "ls -d /data/misc/hide_my_applist_* 2>/dev/null" | grep -v "{" || true)
  for hmad in $hma_dirs; do
    htag=$(basename "$hmad")
    devpull "$hmad/config.json" "$BK/hma-config-$htag.json"
  done
  if [ -z "$hma_dirs" ]; then log "[warn] 设备上无 hide_my_applist_* 目录（清机后属预期）"; fi
  if ro "[ -f /data/adb/pif.json ] && echo has-pif-root" | grep -q has-pif-root; then
    devpull /data/adb/pif.json "$BK/pif.json"
  else
    note "无 /data/adb/pif.json 自定义（走默认指纹）"
  fi
  if ro "[ -f /data/adb/modules/playintegrityfix/pif.json ] && echo has-pif-mod" | grep -q has-pif-mod; then
    devpull /data/adb/modules/playintegrityfix/pif.json "$BK/pif-mod.json"
  else
    note "无模块内 pif.json"
  fi
  log "[动作] 设备状态快照（modules/state/tee_status）"
  devsh "ls /data/adb/modules/; echo ---; cat /data/adb/hidesu/state/stage 2>/dev/null; echo ---; cat /data/adb/tricky_store/tee_status 2>/dev/null" "$BK/device-state.txt"
  log "[ok] 备份完成：$BK"
}

# ---------- 阶段 2：清机 ----------
stage_wipe() {
  log "=== 阶段 2/5 清机 ==="
  # KSU su -c 会拆坏多词 for 循环串（unexpected 'do'）——改设备侧脚本文件方式执行
  local wipe_sh="/data/local/tmp/rv-wipe.sh"
  cat > /tmp/rv-wipe.sh <<'WIPE_EOF'
#!/system/bin/sh
for m in /data/adb/modules/*/; do touch "$m/remove"; done
ls /data/adb/modules/ | wc -l
rm -rf /data/adb/hidesu /data/adb/tricky_store /data/adb/teesim
ls /data/adb/
for d in $(ls -d /data/misc/hide_my_applist_* 2>/dev/null); do rm -rf "$d"; done
ls /data/misc/ | grep -c applist
rm -rf '/data/adb/hidesu/{state,logs,cache,backup,templates,lib,config}'
pm uninstall org.frknkrc44.hma_oss || echo [idem] not-installed
rm -rf /data/local/tmp/hs-v301
echo WIPE_DONE
WIPE_EOF
  if [ "$DRY" = "1" ]; then
    echo "    [DRY] push /tmp/rv-wipe.sh -> $wipe_sh && su -c 'sh $wipe_sh'"
  else
    adb -s "$DEV" push /tmp/rv-wipe.sh "$wipe_sh" >/dev/null && note "push wipe script"
    adb -s "$DEV" shell su -c "sh $wipe_sh" 2>&1 | tee "$BK/wipe-exec.log"
    grep -q WIPE_DONE "$BK/wipe-exec.log" || die "清机脚本未完成（无 WIPE_DONE 标记），见 wipe-exec.log"
  fi
  log "[ok] 清机完成"
}

# ---------- 阶段 3：刷入 ----------
stage_flash() {
  log "=== 阶段 3/5 刷入 $ZIP ==="
  if [ "$DRY" != "1" ]; then shasum -a 256 "$ZIP" | tee "$BK/zip-sha256.txt"; fi
  ADB_ZIPNAME="/data/local/tmp/$(basename "$ZIP")"
  devpush "$ZIP" "$ADB_ZIPNAME"
  log "[动作] ksud module install"
  devsh "$KMOD module install $ADB_ZIPNAME" "$BK/ksud-install.log"
  log "[动作] 重启（full reboot；USB 调试设置不受影响，重启后 adbd 自动拉起）"
  devsh "/system/bin/reboot"
  log "[等待] 设备重启并重枚举 USB（wait-boot <= $WAIT_BOOT_S s）"
  wait_boot
}

wait_boot() {
  local i=0 state bc
  while [ $i -lt 36 ]; do
    state=$(adb get-state -s "$DEV" 2>/dev/null || echo offline)
    if [ "$state" = "device" ]; then
      bc=$(ro "getprop sys.boot_completed" | tr -d "\r" || true)
      if [ "$bc" = "1" ]; then log "[ok] boot_completed（等待 $((i * 5))s）"; return 0; fi
    fi
    sleep 5
    i=$((i + 1))
  done
  die "等待开机超时 $WAIT_BOOT_S s"
}

# ---------- 阶段 4：收敛 ----------
stage_converge() {
  log "=== 阶段 4/5 收敛 ==="
  if [ "$DRY" = "1" ]; then
    echo "    [DRY] sleep 60（常规链窗口）"
    echo "    [DRY] adb shell su -c '$HS_BIN/hidesu stage run'"
    echo "    [DRY] 轮询 stage_last.json/stage 至 DONE 或 FAILED_AT（<= $CONVERGE_TIMEOUT_S s，采样 boot_id 计重启）"
    return 0
  fi
  log "[动作] 等常规链窗口 60s 后触发 stage run S0->S5"
  sleep 60
  adb -s "$DEV" shell su -c "$HS_BIN/hidesu stage run" > "$BK/stage-run-output.txt" 2>&1 || \
    log "[warn] stage run 返回非 0（soft-reboot 掉线属预期，交由轮询收敛）"
  local elapsed=0 boots=0 prev_bid bid line failed_at reason
  prev_bid=$(ro "cat /proc/sys/kernel/random/boot_id" | tr -d "\r")
  : > "$BK/converge-timeline.txt"
  while [ $elapsed -lt $CONVERGE_TIMEOUT_S ]; do
    sleep $POLL_INTERVAL_S
    elapsed=$((elapsed + POLL_INTERVAL_S))
    bid=$(ro "cat /proc/sys/kernel/random/boot_id" | tr -d "\r")
    if [ -n "$prev_bid" ] && [ "$bid" != "$prev_bid" ] && [ "$bid" != "" ]; then
      boots=$((boots + 1))
      log "[观测] boot_id 变化（第 $boots 次重启）@ ${elapsed}s"
      echo "$(date +%T) REBOOT#$boots" >> "$BK/converge-timeline.txt"
    fi
    if [ "$bid" != "" ]; then prev_bid="$bid"; fi
    line=$(ro "cat /data/adb/hidesu/state/stage_last.json 2>/dev/null" | tr -d "\r")
    echo "$(date +%T) $line" >> "$BK/converge-timeline.txt"
    if echo "$line" | grep -q "\"next\":\"DONE\""; then
      BOOT_OBSERVED="$boots"
      log "[ok] stage_last.json 终态 DONE（$elapsed s，观测重启 $boots 次）"
      return 0
    fi
    failed_at=$(ro "grep -E '^FAILED_AT=' /data/adb/hidesu/state/stage 2>/dev/null" | cut -d= -f2)
    if [ -n "$failed_at" ]; then
      reason=$(ro "grep -E '^FAILED_REASON=' /data/adb/hidesu/state/stage 2>/dev/null" | cut -d= -f2)
      die "流水线 FAILED_AT=$failed_at FAILED_REASON=$reason"
    fi
  done
  die "收敛超时 $CONVERGE_TIMEOUT_S s（终态未到 DONE）"
}

# ---------- 阶段 5：验收（计划书 §5 + PB-03/PB-04 验收条款） ----------
v() { # v <编号> <条款> <期望> <ok:1|0|MANUAL> <证据>
  local id="$1" term="$2" exp="$3" ok="$4" ev="$5"
  if [ "$ok" = "1" ]; then
    VERIFY_PASS=$((VERIFY_PASS + 1)); echo "PASS   $id  $term  期望=$exp  证据=$ev"
  elif [ "$ok" = "MANUAL" ]; then
    VERIFY_MANUAL=$((VERIFY_MANUAL + 1)); echo "MANUAL $id  $term  （人工目视：春秋复扫后回填）"
  else
    VERIFY_FAIL=$((VERIFY_FAIL + 1)); echo "FAIL   $id  $term  期望=$exp  证据=$ev"
  fi
}
stage_verify() {
  log "=== 阶段 5/5 验收（计划书 §5） ==="
  local stage_line reboot_count gate ts_status hma_cfg bl_ev scope_ev hma_perm check_score adb_st
  stage_line=$(ro "cat /data/adb/hidesu/state/stage 2>/dev/null")
  echo "$stage_line" > "$BK/verify-stage.txt"
  if echo "$stage_line" | grep -q "^STAGE=DONE$"; then
    v V1 "流水线终态" "STAGE=DONE" 1 "verify-stage.txt"
  else
    v V1 "流水线终态" "STAGE=DONE" 0 "STAGE 行缺失或非 DONE"
  fi
  reboot_count=$(echo "$stage_line" | grep "^REBOOT_COUNT=" | cut -d= -f2)
  if [ -n "$BOOT_OBSERVED" ]; then
    log "    观测重启（boot_id 计数）=$BOOT_OBSERVED / state REBOOT_COUNT=$reboot_count"
  fi
  # t4 口径：S1/S2 soft-reboot + 悬空补偿重启 #3 = 预期 3 次以内且无同阶段重复；V2 判定 <=3（无循环为准）
  if [ -n "$reboot_count" ] && [ "$reboot_count" -le 3 ] 2>/dev/null; then
    v V2 "重启次数（全自动，含补偿重启#3）" "<=3 且无循环" 1 "state REBOOT_COUNT=$reboot_count"
  else
    v V2 "重启次数（全自动，含补偿重启#3）" "<=3 且无循环" 0 "state REBOOT_COUNT=$reboot_count"
  fi
  gate=$(ro "$HS_BIN/hidesu ts gate 2>/dev/null" | tail -1 | tr -d "\r")
  if [ "$gate" = "keybox-ok" ]; then
    v V3 "K 门禁（PB-02）" "keybox-ok" 1 "ts gate=$gate"
  else
    v V3 "K 门禁（PB-02）" "keybox-ok" 0 "ts gate=$gate"
  fi
  ts_status=$(ro "$HS_BIN/hidesu ts status 2>/dev/null")
  echo "$ts_status" > "$BK/verify-ts-status.txt"
  if echo "$ts_status" | grep -q "白名单命中"; then
    v V4 "ts keybox（PB-02/PB-04）" "真 keybox 白名单命中" 1 "verify-ts-status.txt"
  else
    v V4 "ts keybox（PB-02/PB-04）" "真 keybox 白名单命中" 0 "未见「白名单命中」"
  fi
  ro "$HS_BIN/teesimfeed status 2>/dev/null" > "$BK/verify-teesimfeed.txt"
  if grep -q "com.chunqiunativecheck" "$BK/verify-teesimfeed.txt" && ! grep -q "missing\|缺失\|覆盖 0" "$BK/verify-teesimfeed.txt"; then
    v V5 "teesimfeed 覆盖检测器（PB-04）" "春秋不在 missing" 1 "verify-teesimfeed.txt"
  else
    v V5 "teesimfeed 覆盖检测器（PB-04）" "春秋不在 missing" 0 "春秋在 missing 列表或覆盖 0"
  fi
  hma_cfg=$(ro "cat /data/misc/hide_my_applist_*/config.json 2>/dev/null" | tail -1)
  echo "$hma_cfg" > "$BK/verify-hma-config.json"
  if echo "$hma_cfg" | grep -q "\"configVersion\":1" && echo "$hma_cfg" | grep -q "\"templates\"" && echo "$hma_cfg" | grep -q "\"scope\""; then
    v V6a "HMA config 骨架键集（PB-03）" "configVersion/templates/scope 在位" 1 "verify-hma-config.json"
  else
    v V6a "HMA config 骨架键集（PB-03）" "configVersion/templates/scope 在位" 0 "键集缺失"
  fi
  if echo "$hma_cfg" | grep -q "org.frknkrc44.hma_oss"; then
    v V6b "HMA 黑名单含管理器（PB-03）" "org.frknkrc44.hma_oss 入黑名单" 1 "verify-hma-config.json"
  else
    bl_ev=$(echo "$hma_cfg" | grep -o "\"appList\":\[[^]]*\]" | head -1)
    v V6b "HMA 黑名单含管理器（PB-03）" "org.frknkrc44.hma_oss 入黑名单" 0 "黑名单=$bl_ev"
  fi
  scope_ev=$(echo "$hma_cfg" | grep -o "\"scope\":{[^}]*}" | head -1)
  if [ -n "$scope_ev" ] && [ "$scope_ev" != "\"scope\":{}" ]; then
    v V6c "HMA scope 含检测器（PB-03）" "scope 非空" 1 "verify-hma-config.json"
  else
    v V6c "HMA scope 含检测器（PB-03）" "scope 非空" 0 "scope 为空对象"
  fi
  hma_perm=$(ro "ls -la /data/misc/hide_my_applist_*/config.json 2>/dev/null" | tail -1 | awk "{print \$1, \$3\":\"\$4}")
  if echo "$hma_perm" | grep -q "^-rw-------" && echo "$hma_perm" | grep -q "system:system"; then
    v V7 "HMA config 权限（PB-03）" "system:system 0600" 1 "$hma_perm"
  else
    v V7 "HMA config 权限（PB-03）" "system:system 0600" 0 "实际=$hma_perm"
  fi
  check_score=$(ro "$HS_BIN/hidesu check --json 2>/dev/null" | grep -o "\"score\":[0-9]*" | cut -d: -f2 | tail -1)
  if [ -n "$check_score" ] && [ "$check_score" -ge 90 ] 2>/dev/null; then
    v V8 "selfcheck 评分（USB 项剔除口径）" ">=90" 1 "score=$check_score"
  else
    v V8 "selfcheck 评分（USB 项剔除口径）" ">=90" 0 "score=$check_score"
  fi
  adb_st=$(ro "settings get global adb_enabled" | tr -d "\r")
  if [ "$adb_st" = "1" ]; then
    v V9 "USB 调试未被关闭（只读探针）" "adb_enabled=1" 1 "settings get 探针"
  else
    v V9 "USB 调试未被关闭（只读探针）" "adb_enabled=1" 0 "adb_enabled=${adb_st}（脚本不修改，人工介入）"
  fi
  v V10 "春秋异常项（t8 新口径 11-30）：①无风险应用类异常 ②无 AOSP/TEE/USB 项 ③允许「隐藏应用列表已生效」1 项（已知项）" "新口径四条" MANUAL "由 tools/cq-scan.sh（截图降级模式）采集后人工判定回填；4.6.4 dump 不可用属已知"
  {
    echo "HideSU v3.0.1 清机回归验收表（$(date +%F-%T)）"
    echo "PASS=$VERIFY_PASS FAIL=$VERIFY_FAIL MANUAL=$VERIFY_MANUAL"
  } | tee "$BK/verify-report.txt"
  if [ "$VERIFY_FAIL" != "0" ]; then
    if [ "$DRY" = "1" ]; then
      log "[dry-run] 验收预演含 FAIL 项——当前设备为部署后状态而非 t8 清机后状态，属预期；实际执行以清机后断言为准"
    else
      die "验收存在 FAIL 项，按纪律停止并回报"
    fi
  fi
  log "[ok] 验收完成（春秋项待人工回填）"
}

# ---------- 主流程 ----------
main() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) DRY=1 ;;
      --from) FROM="$2"; shift ;;
      --to) TO="$2"; shift ;;
      *) echo "未知参数 $1"; exit 2 ;;
    esac
    shift
  done
  echo "=============================================================="
  echo " HideSU v3.0.1 清机回归  DEV=$DEV  ZIP=$ZIP  DRY=$DRY  FROM=$FROM"
  echo " 备份/证据根目录：$BK"
  echo "=============================================================="
  adb_selfcheck
  preflight
  local run=0 s
  for s in backup wipe flash converge verify; do
    if [ "$run" = "1" ] || [ "$s" = "$FROM" ]; then run=1; fi
    if [ "$run" != "1" ]; then continue; fi
    case "$s" in
      backup)  stage_backup ;;
      wipe)    stage_wipe ;;
      flash)   stage_flash ;;
      converge) stage_converge ;;
      verify)  stage_verify ;;
    esac
    if [ "$s" = "$TO" ]; then break; fi
  done
  log "=== 全部阶段完成（DRY=${DRY}）==="
}
main "$@"
