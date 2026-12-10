#!/system/bin/sh
awk '/^case /{exit} {print}' /data/adb/modules/hidesu_oneshot/bin/hmafeed > /data/local/tmp/hmafeed_lib.sh
wc -l /data/local/tmp/hmafeed_lib.sh
sh /data/local/tmp/probe_funcs.sh 2>&1
