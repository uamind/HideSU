#!/bin/bash
# t10 monitor: S3 scope re-run -> proof soft reboot -> S4 resume.
# boot_id MUST stay constant (change = full reboot = violation); soft reboot shows as SERVICE_GEN change.
set -u
DEV=R5CW41PT04M
OUT=artifacts/t10/monitor.log
SNAP=artifacts/t10/_stage.snap
PS=artifacts/t10/_ps.snap
BASE=2d8238b4-27ef-455c-a3fd-1690c7387b2f
: > $OUT
prev_gen=
polls=0
idle=0
max=${MAX_POLLS:-200}
while [ $polls -lt $max ]; do
  polls=$((polls+1))
  ts=$(date "+%F %T")
  boot=$(adb -s $DEV shell cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -d "\r")
  if [ -z "$boot" ]; then
    idle=0
    echo "$ts DEVICE_UNREACHABLE (userspace restart in progress?)" >> $OUT
    sleep 8; continue
  fi
  [ "$boot" = "$BASE" ] || echo "$ts !!! BOOT_ID_CHANGED base=$BASE now=$boot FULL_REBOOT_VIOLATION" >> $OUT
  adb -s $DEV shell "su -c \"cat /data/adb/hidesu/state/stage\"" > $SNAP 2>/dev/null
  adb -s $DEV shell "su -c \"ps -A -o PID,PPID,ARGS\"" > $PS 2>/dev/null
  gen=$(sed -n "s/^SERVICE_GEN=//p" $SNAP | head -1)
  if [ -n "$prev_gen" ] && [ -n "$gen" ] && [ "$gen" != "$prev_gen" ]; then
    echo "$ts SOFT_REBOOT_OBSERVED SERVICE_GEN $prev_gen -> $gen (boot_id unchanged)" >> $OUT
  fi
  [ -n "$gen" ] && prev_gen=$gen
  run=$(grep -c "bin/hidesu stage run" $PS)
  res=$(grep -c "bin/hidesu stage resume" $PS)
  hma=$(grep -c "bin/hmafeed" $PS)
  flat=$(grep -E "^(SERVICE_GEN|STAGE|STAGE_STATUS|FAILED_AT|PENDING_REBOOT|PENDING_STAGE|PENDING_PROOF_REBOOT|REBOOT_COUNT|LAST_RESUME_RESULT|LAST_RESUME_TO|PROOF_REBOOT_AT)=" $SNAP | tr "\n" " ")
  cnt=$(adb -s $DEV shell "su -c \"grep -c \"scope: \" /data/adb/hidesu/logs/hmafeed_stage.out\"" 2>/dev/null | tr -d "\r")
  ltail=$(adb -s $DEV shell "su -c \"tail -2 /data/local/tmp/t10/stage-s3-s4.log\"" 2>/dev/null | tr -d "\r" | tr "\n" "|" | tr -s " " | cut -c1-110)
  echo "$ts boot=${boot:0:8} gen=$gen run=$run resume=$res hma=$hma scopeLines=$cnt | $flat | $ltail" >> $OUT
  if [ "$run" -eq 0 ] && [ "$hma" -eq 0 ] && [ "$res" -eq 0 ]; then
    idle=$((idle+1))
    if [ "$idle" -ge 8 ]; then
      echo "$ts PIPELINE_IDLE x$idle -- final: $flat" >> $OUT
      break
    fi
  else
    idle=0
  fi
  sleep 15
done
echo "$(date "+%F %T") MONITOR_END polls=$polls last_gen=$prev_gen base=$BASE" >> $OUT
