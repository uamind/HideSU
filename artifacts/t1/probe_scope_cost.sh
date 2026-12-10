#!/system/bin/sh
# read-only cost probe for hmafeed scope hot path (awkk body copied verbatim from module/bin/hmafeed:653-678)
CFG=/data/misc/hide_my_applist_ggfraepcwzvmyytx/config.json
echo "awk=$(command -v awk) size=$(stat -c %s $CFG)"
PROG='
{ S = S $0 "\n" }
END {
  i = index(S, "\"scope\":")
  if (i == 0) exit 1
  L = length(S)
  P = i + 8
  while (P <= L && substr(S, P, 1) != "{") P++
  if (P > L) exit 1
  D = 0; Q = 0; E = 0; O = ""
  while (P <= L) {
    C = substr(S, P, 1)
    if (Q) { if (E) E = 0; else if (C == "\\") E = 1; else if (C == "\"") Q = 0 }
    else if (C == "\"") Q = 1
    else if (C == "{") D++
    else if (C == "}") D--
    O = O C
    P++
    if (!Q && D == 0 && C == "}") break
  }
  if (D != 0) exit 1
  printf "%s", O
}'
i=0
while [ $i -lt 3 ]; do
  S0=$(date +%s%N)
  awk "$PROG" "$CFG" > /dev/null 2>&1
  rc=$?
  S1=$(date +%s%N)
  echo "run$i raw_awk_rc=$rc elapsed_ms=$(( (S1 - S0) / 1000000 ))"
  i=$((i+1))
done
# whole-file sed rewrite cost (what sed_file does per insert, 2-3x per package)
S0=$(date +%s%N); sed 's/"scope"[[:space:]]*:[[:space:]]*{/"scope":{/' "$CFG" > /data/local/tmp/x.json 2>/dev/null; S1=$(date +%s%N)
echo "sed_fullfile_ms=$(( (S1 - S0) / 1000000 ))"
grep -q "\"scope\":{" "$CFG" && echo "grep_ok"
