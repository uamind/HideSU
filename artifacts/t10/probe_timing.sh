#!/system/bin/sh
MOD=/data/adb/modules/hidesu_oneshot
awk '/^case /{exit} {print}' $MOD/bin/hmafeed > /data/local/tmp/t10/hmafeed_lib.sh
. $MOD/bin/lib.sh
. /data/local/tmp/t10/hmafeed_lib.sh
echo "lib_lines=$(wc -l < /data/local/tmp/t10/hmafeed_lib.sh)"

echo "== A: real HMA config =="
HMA_DIR=/data/misc/hide_my_applist_ggfraepcwzvmyytx
export HMA_DIR
echo "size=$(stat -c %s $HMA_DIR/config.json)"
i=0; while [ $i -lt 3 ]; do time hma_scope_raw > /dev/null; i=$((i+1)); done

echo "== B: synthetic 700KB =="
HMA_DIR=/data/local/tmp/t10/fakehma
export HMA_DIR
echo "size=$(stat -c %s $HMA_DIR/config.json)"
i=0; while [ $i -lt 3 ]; do time hma_scope_raw > /dev/null; i=$((i+1)); done

echo "== C: has() warm+cached (real config) =="
HMA_DIR=/data/misc/hide_my_applist_ggfraepcwzvmyytx
export HMA_DIR
time hma_scope_has com.spotify.music && echo has_rc_ok || echo has_rc_fail
time hma_scope_has com.spotify.music && echo has2_rc_ok || echo has2_rc_fail
