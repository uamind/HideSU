#!/system/bin/sh
MOD=/data/adb/modules/hidesu_oneshot
CFG=/data/misc/hide_my_applist_ggfraepcwzvmyytx/config.json
echo "=== hmafeed status (full) ==="
sh $MOD/bin/hmafeed status 2>&1
echo
echo "=== hidesu status | grep hma/scope ==="
sh $MOD/bin/hidesu status 2>&1 | grep -iE "hma|scope"
echo
echo "=== hidesu check | grep hma/scope/score ==="
sh $MOD/bin/hidesu check 2>&1 | grep -iE "hma|scope|评分" 
echo
echo "=== scope key census ==="
grep -o "\"[A-Za-z0-9._]*\":{" "$CFG" | sed "s/\":{//; s/^\"//" | sort > /data/local/tmp/t16keys.txt
echo "keys_all=$(wc -l < /data/local/tmp/t16keys.txt)"
echo "keys_with_dot=$(grep -c \"[.]\" /data/local/tmp/t16keys.txt)"
echo "keys_without_dot: $(grep -v \"[.]\" /data/local/tmp/t16keys.txt | tr "\n" " ")"
echo
echo "=== standalone hma_scope_count / pkgs / detector ==="
awk '/^case /{exit} {print}' $MOD/bin/hmafeed > /data/local/tmp/t16_hmafeed_lib.sh
. $MOD/bin/lib.sh
. /data/local/tmp/t16_hmafeed_lib.sh
echo "count=$(hma_scope_count)"
echo "pkgs_lines=$(hma_scope_pkgs | wc -l)"
echo "detectors=$(hma_detector_in_scope)"
echo "tmp_raw_left=$(ls -1 /data/adb/hidesu/state/ | grep -c hma_scope.raw)"
