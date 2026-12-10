#!/usr/bin/env bash
# soft-only 策略 + 临时 root 判定的离线回归（不真机、不发重启、不连网）
# 用法: bash tools/regression/softonly-test.sh    # 期望末行 ALL_PASS
# 迁自 .probe/softonly-test.sh（v3.0.2 / t6 D3 回归脚本入库）
set -u
cd "$(dirname "$0")/../.." || exit 1
SB=$(mktemp -d)
export HS_BASE="$SB" HS_LOG="$SB/log" HS_STATE="$SB/state" HS_CFG="$SB/config.conf"
mkdir -p "$HS_STATE"; : > "$HS_LOG"; : > "$HS_CFG"
. module/bin/lib.sh

fail=0
chk() {
  if [ "$2" = "$3" ]; then printf "PASS %-26s %s\n" "$1" "$3"
  else printf "FAIL %-26s 期望=%s 实际=%s\n" "$1" "$2" "$3"; fail=$((fail+1)); fi
}

chk "默认策略" soft-only "$(hs_reboot_policy)"
chk "默认降级链" soft "$(hs_reboot_ladder soft)"
chk "临时root默认" auto "$(hs_temproot_mode)"
if hs_temproot_active; then chk "临时root生效" yes yes; else chk "临时root生效" yes no; fi

plan=$(hs_reboot_plan soft)
chk "soft 计划前缀" soft "${plan%%:*}"
planf=$(hs_reboot_plan full)
chk "full 被策略拒绝" soft "${planf%%:*}"

d=$(HS_REBOOT_DRYRUN=1 hs_reboot soft)
chk "dryrun 降级链" "DRYRUN ladder=soft wait=60" "$d"

HS_REBOOT_POLICY=ladder
chk "ladder 策略" ladder "$(hs_reboot_policy)"
chk "ladder 降级链" "soft>full>force" "$(hs_reboot_ladder soft)"
chk "ladder full 计划" "full:svc power reboot" "$(hs_reboot_plan full)"
HS_REBOOT_POLICY=soft-only
chk "回切 soft-only" soft "$(hs_reboot_ladder soft)"

printf "TEMP_ROOT=off\n" >> "$HS_CFG"
chk "off 模式" off "$(hs_temproot_mode)"
if hs_temproot_active; then chk "off 不按临时root" no yes; else chk "off 不按临时root" no no; fi

chk "tidy 沙箱无残留" 0 "$(hs_tidy_tmp)"

if awk "/soft-only\]/,/^  fi/" module/bin/lib.sh | grep -qE "power reboot|reboot -f"; then
  chk "soft-only 分支无硬重启" clean "含硬重启"
else chk "soft-only 分支无硬重启" clean clean; fi

echo "----"
if [ "$fail" = 0 ]; then echo ALL_PASS; else echo "FAILED=$fail"; fi
rm -rf "$SB"
