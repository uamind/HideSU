#!/system/bin/sh
F=/data/adb/modules/hidesu_oneshot/deps/catalog.tsv
echo "lines=$(wc -l < $F)"
awk -F"|" 'NF==1{printf "NF1-line: %s\n", $0}' "$F"
awk -F"|" '$10=="optional"{n++; printf "optional-row: %s (NF=%d)\n", $1, NF} END{printf "optional_rows=%d\n", n+0}' "$F"
awk -F"|" '{print NF}' "$F" | sort -n | uniq -c | sed 's/^/NF-count: /'
echo "optional_token_lines=$(grep -c optional $F)"
