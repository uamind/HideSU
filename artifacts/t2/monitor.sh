#!/bin/bash
# t2 monitor: S4->S5 to DONE. boot_id must remain constant; REBOOT_STEPS must stay soft.
set -u
DEV=R5CW41PT04M
OUT=artifacts/t2/monitor.log
SNAP=artifacts/t2/_stage.snap
PS=artifacts/t2/_ps.snap
BASE=2d8238b4-27ef-455c-a3fd-1690c7387b2f
mkdir -p artifacts/t2; : > $OUT
polls=0; idle=0; max=${MAX_POLLS:-120}
while [ $polls -lt $max ]; do
  polls=$((polls+1))
  ts=$(date "+%F %T")
  boot=$(adb -s $DEV shell cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -d "\r")
  if [ -z "$boot" ]; then echo "$ts DEVICE_UNREACHABLE" >> $OUT; idle=0; sleep 8; continue; fi
  [ "$boot" = "$BASE" ] || echo "$ts !!! BOOT_ID_CHANGED base=$BASE now=$boot FULL_REBOOT_VIOLATION" >> $OUT
  adb -s $DEV shell "su -c \"cat /data/adb/hidesu/state/stage\"" > $SNAP 2>/dev/null
  adb -s $DEV shell "su -c \"ps -A -o PID,ARGS\"" > $PS 2>/dev/null
  run=$(grep -c "bin/hidesu stage run" $PS); hma=$(grep -c "bin/hmafeed" $PS); dep=$(grep -c "bin/depfetch" $PS); app=$(grep -c "bin/hidesu apply" $PS)
  flat=$(grep -E "^(STAGE|STAGE_STATUS|MISSING|PENDING_REBOOT|PENDING_STAGE|PENDING_PROOF_REBOOT|REBOOT_COUNT|REBOOT_STEPS|REBOOT_MODE|S2_KEYBOX|S2_PARTIAL|FAILED_AT|SERVICE_GEN)=" $SNAP | tr "\n" " ")
  sc=$(grep -E "^(SCORE)=" $SNAP | tr -d "\r")
  ltail=$(adb -s $DEV shell "su -c \"tail -2 /data/local/tmp/t2-s4s5.log\"" 2>/dev/null | tr -d "\r" | tr "\n" "|" | tr -s " " | cut -c1-120)
  echo "$ts boot=${boot:0:8} run=$run dep=$dep hma=$hma apply=$app $sc | $flat | $ltail" >> $OUT
  if [ "$run" -eq 0 ] && [ "$hma" -eq 0 ] && [ "$dep" -eq 0 ]; then
    idle=$((idle+1)); [ $idle -ge 3 ] && { echo "$ts PIPELINE_IDLE x$idle -- final: $flat $sc" >> $OUT; break; }
  else idle=0; fi
  sleep 10
done
echo "$(date "+%F %T") MONITOR_END polls=$polls base=$BASE" >> $OUT
