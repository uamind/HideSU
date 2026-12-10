#!/usr/bin/env bash
###############################################################################
# HideSU · 春秋检测采集脚本（t14；t8 验收「春秋 <=1 项」的可重复判定工具；不进 dist）
#
# 用法：
#   tools/cq-scan.sh                 无人值守跑一轮：force-stop 冷启动 -> 等 UI -> 等终态 -> 采集
#   tools/cq-scan.sh --dry-run       不启动不点击，只 dump 当前屏并解析
#   DEV=7b9107fd tools/cq-scan.sh    指定设备
#
# 输出：docs/assets/t14-cq-<ts>.xml（主结果页节点树）
#       docs/assets/t14-cq-<ts>.png（主结果页截图）
#       docs/assets/t14-cq-<ts>-keys.{xml,png}（「密钥信息」页，PB-04 密钥证明证据）
#       stdout 最后一行：单行 JSON {"ts":...,"items":[...],"count":N,"usb_only":bool,"state":"..."}
#
# 硬约束：零触碰 adb_enabled；只启动检测器与切 tab，不改任何模块/系统状态。
# 判定口径（计划书 PB-05/§5）：usb_only=true（count==1 且仅 USB 调试项）即达成隐藏目标。
###############################################################################

set -u
DEV="7b9107fd"
PKG="com.chunqiunativecheck"
ACT="com.chunqiunativecheck/.SplashActivity"
UI_READY_S=30
FINAL_S=120
POLL_S=3
DRY=0
TS_N="$(date +%Y%m%d-%H%M%S)"
ASSETS="docs/assets"
TMPX="/data/local/tmp/cq-scan.xml"
for a in "$@"; do case "$a" in --dry-run) DRY=1 ;; esac; done
mkdir -p "$ASSETS"

log() { echo "[cq-scan $TS_N] $*"; }
dev() { adb -s "$DEV" shell "$1"; }
dump_local() { # dump_local <本地文件名>
  dev "uiautomator dump $TMPX" >/dev/null 2>&1 || return 1
  adb -s "$DEV" pull "$TMPX" "$1" >/dev/null 2>&1 || return 1
  return 0
}
screen_now() {
  dev "input keyevent 224"          # 唤醒屏幕（KEYCODE_WAKEUP）
  sleep 1
  dev "input swipe 540 2000 540 600 300"   # 上滑解锁（无密码 keyguard）
  sleep 1
  if [ "$DRY" = "1" ]; then log "[DRY] 跳过启动/点击，仅采集当前屏";
  else
    log "force-stop + 冷启动 $PKG"
    dev "am force-stop $PKG"
    sleep 2
    dev "am start -n $ACT" >/dev/null
  fi
}
wait_text() { # wait_text <本地dump文件> <grep -E 模式> <预算秒> —— 轮询直到命中，返回 0/1
  local f="$1" pat="$2" budget="$3" i=0
  while [ $i -lt $budget ]; do
    if dump_local "$f"; then
      if grep -qE "$pat" "$f" 2>/dev/null; then return 0; fi
    fi
    sleep $POLL_S; i=$((i + POLL_S))
  done
  return 1
}
# ---------- 主流程 ----------
screen_now
MAIN_XML="$ASSETS/t14-cq-$TS_N.xml"
MAIN_PNG="$ASSETS/t14-cq-$TS_N.png"
log "等待结果页出现（<=$UI_READY_S s）"
if ! wait_text "$MAIN_XML" "异常检测项|全部通过|检测中|正在进行" $UI_READY_S; then
  # 4.6.4 起检测器 UI（Compose 系）accessibility 树为空，uiautomator dump 返回 null root——XML 判定失效。
  # 降级路径：截图留证 + 输出 dump_unavailable JSON，由人工/视觉判定异常项。
  log "[WARN] 结果页 XML 未出现（4.6.4 a11y 树为空属已知）；降级为截图判定模式"
  dev "screencap -p $TMPX.png" && adb -s "$DEV" pull "$TMPX.png" "$MAIN_PNG" >/dev/null 2>&1 && log "截图 -> $MAIN_PNG（人工/视觉读取异常项）"
  echo "{\"ts\":\"$TS_N\",\"items\":[],\"count\":null,\"usb_only\":null,\"state\":\"dump_unavailable\",\"note\":\"manual-screenshot:$MAIN_PNG\"}"
  exit 0
fi
log "等待终态（检测完成标志 System compromised/环境安全/全部通过，<=$FINAL_S s）"
FINAL_OK=0
i=0
while [ $i -lt $FINAL_S ]; do
  if dump_local "$MAIN_XML"; then
    if grep -qE "System compromised|环境安全|全部通过|未检测到异常" "$MAIN_XML"; then FINAL_OK=1; break; fi
  fi
  sleep $POLL_S; i=$((i + POLL_S))
done
[ "$FINAL_OK" = "1" ] && log "[ok] 终态达成（${i}s）" || log "[warn] 终态标志未出现（${FINAL_S}s），按最后 dump 解析"
dev "screencap -p $TMPX.png" && adb -s "$DEV" pull "$TMPX.png" "$MAIN_PNG" >/dev/null 2>&1 && log "截图 -> $MAIN_PNG"
# ---------- 密钥信息页（PB-04 证据） ----------
KEYS_XML="$ASSETS/t14-cq-$TS_N-keys.xml"
KEYS_PNG="$ASSETS/t14-cq-$TS_N-keys.png"
KX=$(python3 - "$MAIN_XML" <<'PY'
import re,sys
xml=open(sys.argv[1],encoding="utf-8").read()
m=re.search(r'text="密钥信息"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',xml)
if m:
    x=(int(m.group(1))+int(m.group(3)))//2; y=(int(m.group(2))+int(m.group(4)))//2
    print(f"{x} {y}")
PY
)
if [ -n "$KX" ]; then
  KX_X=$(echo "$KX" | cut -d" " -f1); KX_Y=$(echo "$KX" | cut -d" " -f2)
  if [ "$DRY" = "1" ]; then log "[DRY] 点击「密钥信息」tab ($KX_X,$KX_Y)";
  else
    dev "input tap $KX_X $KX_Y"
    sleep 3
    if dump_local "$KEYS_XML"; then
      dev "screencap -p $TMPX.png" && adb -s "$DEV" pull "$TMPX.png" "$KEYS_PNG" >/dev/null 2>&1
      log "密钥信息页 -> $KEYS_XML / $KEYS_PNG"
    fi
  fi
else
  log "[warn] 未找到「密钥信息」tab（UI 变化），跳过密钥页采集"
fi
# ---------- 解析异常项 -> 单行 JSON ----------
python3 - "$MAIN_XML" "$TS_N" <<'PY'
import re, sys, json, time
xml = open(sys.argv[1], encoding="utf-8").read()
ts = sys.argv[2]
texts = [m.group(1) for m in re.finditer(r'text="([^"]*)"', xml)]
count = None
for t in texts:
    m = re.search(r"异常检测项 \((\d+)\)", t)
    if m: count = int(m.group(1))
KEY = re.compile(r"USB|调试|风险应用|AOSP|TEE|密钥|Root|root|Magisk|Xposed|模块|Hook|模拟器|Rooting|完整性")
SKIP = re.compile(r"^(异常检测项|点击标题展开|System compromised|以下检测项|正在进行|系统信息|设备|安卓版本|内核版本|安全等级|系统安全补丁|更新与求助|春秋|主页|密钥信息$|设置|发现异常|关于|公告|4\.|\d+\.)")
items = []
for t in texts:
    t = t.strip()
    if not t or SKIP.match(t): continue
    if KEY.search(t) and t not in items: items.append(t)
if count is None:
    count = len(items) if items else 0
usb_only = (count == 1 and any("USB" in x for x in items))
state = "compromised" if "System compromised" in xml else ("passed" if ("环境安全" in xml or "全部通过" in xml) else "unknown")
print(json.dumps({"ts": ts, "items": items, "count": count, "usb_only": usb_only, "state": state}, ensure_ascii=False))
PY
log "完成（产物在 $ASSETS/，判定口径：usb_only=true 即达成隐藏目标）"
