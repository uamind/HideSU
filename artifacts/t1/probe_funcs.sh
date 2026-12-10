#!/system/bin/sh
. /data/local/tmp/hmafeed_lib.sh
CFG=$(hma_cfg) || { echo no_cfg; exit 1; }
echo "cfg=$CFG size=$(stat -c %s "$CFG")"
echo "-- hma_scope_raw --"; time hma_scope_raw > /dev/null
echo "-- hma_scope_has --"; time hma_scope_has com.spotify.music
echo "-- hma_scope_entry --"; time hma_scope_entry com.spotify.music > /dev/null
echo "-- hma_scope_pkgs --"; time hma_scope_pkgs > /dev/null
echo "-- hma_targets --"; time hma_targets > /dev/null
echo "-- pm list packages --"; time pm list packages > /dev/null
