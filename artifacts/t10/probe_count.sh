#!/system/bin/sh
MOD=/data/adb/modules/hidesu_oneshot
awk '/^case /{exit} {print}' $MOD/bin/hmafeed > /data/local/tmp/t10/hmafeed_lib.sh
. $MOD/bin/lib.sh
. /data/local/tmp/t10/hmafeed_lib.sh
HMA_DIR=/data/misc/hide_my_applist_ggfraepcwzvmyytx
export HMA_DIR
echo "raw_bytes=$(hma_scope_raw | wc -c)"
echo "pkgs_lines=$(hma_scope_pkgs | wc -l)"
echo "count=$(hma_scope_count)"
echo "det_lines=$(hma_detector_in_scope | wc -l)"
echo "--- status stderr trace (tail) ---"
sh -x $MOD/bin/hidesu hma status 2>&1 | tail -6
