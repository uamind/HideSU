#!/system/bin/sh
i=0
while [ $i -lt 25 ]; do
  out=""
  for d in /proc/[0-9]*; do
    c=$(cat $d/comm 2>/dev/null) || continue
    case "$c" in awk|sed) ;; *) continue ;; esac
    s=$(cat $d/stat 2>/dev/null) || continue
    set -- $s
    out="$out ${c}(${1}:u${14},s${15},st${3})"
  done
  echo "t=$i$out"
  sleep 1
  i=$((i+1))
done
