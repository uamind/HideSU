#!/bin/bash
# t1 monitor: watch S3 pipeline through the compensating soft reboot into S4 resume.
# Soft reboot = userspace restart (SERVICE_GEN changes); boot_id MUST stay constant.
set -u
DEV=R5CW41PT04M
OUT=artifacts/t1/monitor.log
STAGE_SNAP=artifacts/t1/stage_snapshot.txt
PS_SNAP=artifacts/t1/ps_snapshot.txt
BASE_BOOT=2d8238b4-27ef-455c-a3fd-1690c7387b2f
: > $OUT
prev_gen=
polls=0
idle=0
max_polls=${MAX_POLLS:-150}
while [ $polls -lt $max_polls ]; do
  polls=$((polls+1))
  ts=$(date "+%F %T")
  boot=$(adb -s $DEV shell cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -d "\r")
  if [ -z "$boot" ]; then
    idle=0
    echo "$ts DEVICE_UNREACHABLE (userspace restart in progress?)" >> $OUT
    sleep 8; continue
  fi
  [ "$boot" = "$BASE_BOOT" ] || echo "$ts !!! BOOT_ID_CHANGED base=$BASE_BOOT now=$boot FULL_REBOOT_POLICY_VIOLATION" >> $OUT
  adb -s $DEV shell "su -c "cat /data/adb/hidesu/state/stage"" > $STAGE_SNAP 2>/dev/null
  adb -s $DEV shell "su -c "ps -A -o PID,ARGS"" > $PS_SNAP 2>/dev/null
  gen=$(sed -n "s/^SERVICE_GEN=//p" $STAGE_SNAP | head -1)
  if [ -n "$prev_gen" ] && [ -n "$gen" ] && [ "$gen" != "$prev_gen" ]; then
    echo "$ts SOFT_REBOOT_OBSERVED SERVICE_GEN $prev_gen -> $gen (boot_id unchanged)" >> $OUT
  fi
  [ -n "$gen" ] && prev_gen=$gen
  procs=$(grep -c "bin/hidesu stage run" $PS_SNAP)
  res=$(grep -c "bin/hidesu stage resume" $PS_SNAP)
  hma=$(grep -c "bin/hmafeed" $PS_SNAP)
  flat=$(grep -E "^(SERVICE_GEN|STAGE|STAGE_STATUS|FAILED_AT|PENDING_PROOF_REBOOT|PENDING_REBOOT|PENDING_STAGE|REBOOT_COUNT|LAST_RESUME_AT|LAST_RESUME_RESULT|LAST_RESUME_TO|PROOF_REBOOT_AT|FG_STATE)=" $STAGE_SNAP | tr "\n" " ")
  hsize=$(adb -s $DEV shell "su -c "stat -c %s /data/adb/hidesu/logs/hmafeed_stage.out"" 2>/dev/null | tr -d "\r")
  hline=$(adb -s $DEV shell "su -c "tail -1 /data/adb/hidesu/logs/hmafeed_stage.out"" 2>/dev/null | tr -d "\r" | tr -s " " | cut -c1-70)
  echo "$ts boot=${boot:0:8} gen=$gen run=$procs resume=$res hma=$hma bytes=$hsize | $flat | last:$hline" >> $OUT
  if [ $procs -eq 0 ] && [ $hma -eq 0 ] && [ $res -eq 0 ]; then
    idle=$((idle+1))
    if [ $idle -ge 4 ]; then
      echo "$ts PIPELINE_IDLE x$idle -- final: $flat" >> $OUT
      break
    fi
  else
    idle=0
  fi
  sleep 20
done
echo "$(date "+%F %T") MONITOR_END polls=$polls last_gen=$prev_gen base_boot=$BASE_BOOT" >> $OUT
