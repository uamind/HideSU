#!/bin/bash
# t1 post-action verifier: dump stage JSON + boot_id + process snapshot.
set -u
DEV=R5CW41PT04M
echo "=== host $(date "+%F %T") ==="
echo "-- boot_id (must stay 2d8238b4-27ef-455c-a3fd-1690c7387b2f) --"
adb -s $DEV shell cat /proc/sys/kernel/random/boot_id | tr -d "\r"
echo "-- hidesu stage --json --"
adb -s $DEV shell "su -c "sh /data/adb/modules/hidesu_oneshot/bin/hidesu stage --json""
echo
echo "-- stage_last.json --"
adb -s $DEV shell "su -c "cat /data/adb/hidesu/state/stage_last.json""
echo
echo "-- stage state file --"
adb -s $DEV shell "su -c "cat /data/adb/hidesu/state/stage""
echo "-- processes --"
adb -s $DEV shell "su -c \"ps -A -o PID,ARGS\"" | grep -E "bin/(hidesu|hmafeed|depfetch)" | grep -v grep
echo "-- adb state --"
adb -s $DEV get-state
