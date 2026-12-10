#!/usr/bin/env bash
###############################################################################
# tools/hsu_probe/collect.sh —— 采集探针日志并生成覆盖矩阵
#
#   ./collect.sh                    # 从设备 logcat 采集（推荐）
#   LOG_FILE=path ./collect.sh      # 离线用本地日志文件演练矩阵
#
# 探针文件通道 /data/adb/hsu_probe.log 只在 root 域可写；实测 zygote 无法
# traverse /data/local/tmp、app 域也写不了 /data/adb，所以 logcat（tag HSU_PROBE）
# 是唯一稳定通道，本脚本以它为主。
###############################################################################
set -euo pipefail
cd "$(dirname "$0")"
OUT="out"
mkdir -p "$OUT"
LOG="$OUT/hsu_probe.log"

if [ -n "${LOG_FILE:-}" ]; then
  cp "$LOG_FILE" "$LOG"
else
  echo "== 采集 logcat（tag=HSU_PROBE）"
  adb shell 'logcat -d -s HSU_PROBE 2>/dev/null' \
    | sed -n 's/.*HSU_PROBE: //p' > "$LOG" || true
fi

if [ ! -s "$LOG" ]; then
  echo "! 无探针日志：模块未加载 / 日志缓冲已滚动（判读见 docs/09 §8）" >&2
  exit 2
fi

TOTAL=$(wc -l < "$LOG" | tr -d ' ')
echo "== 原始行数: $TOTAL"
echo
echo "== 覆盖矩阵（nice | uid | ctx | child_zygote | 各阶段次数）"

awk -F'\t' '
function kv(s) { return substr(s, index(s, "=") + 1) }
{
  uid="?"; ctx="?"; nice="?"; cz="?"; st="?";
  for (i = 1; i <= NF; i++) {
    if      ($i ~ /^uid=/)          uid  = kv($i);
    else if ($i ~ /^ctx=/)          ctx  = kv($i);
    else if ($i ~ /^nice=/)         nice = kv($i);
    else if ($i ~ /^child_zygote=/) cz   = kv($i);
    else if ($i ~ /^stage=/)        st   = kv($i);
  }
  key = nice "|" uid "|" ctx "|" cz;
  if (!(key in seen)) { seen[key] = 1; order[++n] = key }
  cnt[key SUBSEP st]++;
}
END {
  printf "%-58s %-6s %-30s %-4s %s\n", "nice(进程名)", "uid", "selinux ctx", "cz", "ctor/onLoad/pre/post";
  for (i = 1; i <= n; i++) {
    split(order[i], p, "|");
    printf "%-58s %-6s %-30s %-4s %d/%d/%d/%d\n",
      substr(p[1], 1, 58), p[2], substr(p[3], 1, 30), p[4],
      cnt[order[i] SUBSEP "ctor"], cnt[order[i] SUBSEP "onLoad"],
      cnt[order[i] SUBSEP "preApp"], cnt[order[i] SUBSEP "postApp"];
  }
}
' "$LOG" | sort

echo
echo "== 关键命中"
printf '  _zygote 相关行        : %s\n' "$(grep -c 'chunqiunativecheck_zygote' "$LOG" || true)"
printf '  ctx=app_zygote 行     : %s\n' "$(grep -c 'ctx=u:r:app_zygote' "$LOG" || true)"
printf '  child_zygote=1 行     : %s\n' "$(grep -c 'child_zygote=1' "$LOG" || true)"
printf '  isolated_app 行       : %s\n' "$(grep -c 'ctx=u:r:isolated_app' "$LOG" || true)"
printf '  :apd 行               : %s\n' "$(grep -c ':apd' "$LOG" || true)"
printf '  :nms 行               : %s\n' "$(grep -c ':nms' "$LOG" || true)"
