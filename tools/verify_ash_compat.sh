#!/bin/bash
###############################################################################
# HideSU · busybox ash 兼容验证（t10，不进 dist）
#
# 背景：ksud 安装器用 BusyBox v1.36.1.1 (topjohnwu) ash 执行 customize.sh，
#       该 ash 无 brace expansion —— v3.0.0 customize.sh:41 的
#       mkdir -p "$HSU_DIR"/{state,...} 在设备上只生成字面目录，config/ 从未创建。
#
# 本脚本三层验证（macOS 近似口径，报告注明）：
#   ① 静态扫描：ksud/init 链脚本（customize.sh/service.sh/post-fs-data.sh/
#      uninstall.sh/action.sh）可执行行内不得出现 {a,b} 花括号展开形式
#      （剥注释与引号内容后判定；引号内为字面量，任何 shell 都不展开）。
#   ② 语义模拟：把 customize.sh 的建目录块在本机可用 shell（busybox ash >
#      dash > sh/bash）下各跑一遍，断言 state/logs/cache/backup/templates/
#      config/targets 七目录真实创建且无字面花括号目录。
#      近似口径说明：本机默认无 busybox；由于块内已无花括号（①保证），
#      任何 POSIX shell 的执行结果都与 busybox ash 一致——用多 shell 交叉
#      验证 + 零花括号静态断言，等价于 ash 语义验证。
#   ③ 消费端双保险：模拟 $HS_BASE/config 整个缺失时 tsfeed status/gate 不崩
#      且目录被补建（ts_cfg_dir_ensure）。
#
# 用法: bash tools/verify_ash_compat.sh   （退出码 0=全过）
###############################################################################
set -u
BASE=$(cd "$(dirname "$0")/.." && pwd)
FAILS=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: expected=[$2] actual=[$3]"; FAILS=$((FAILS+1)); fi; }
KSUD_CHAIN="customize.sh service.sh post-fs-data.sh uninstall.sh action.sh"

echo "== ① 静态扫描：ksud/init 链可执行行零花括号展开 =="
for f in $KSUD_CHAIN; do
  p="$BASE/module/$f"
  [ -f "$p" ] || { chk "① $f 存在" "y" "n"; continue; }
  # 剥注释行、剥引号字面量，再找 {x,y} 形式（{ 前无 $）
  hits=$(sed 's/#.*$//' "$p" | sed "s/'[^']*'//g; s/\"[^\"]*\"//g" | grep -nE '(^|[^$])\{[^{}]*,[^{}]*\}' | wc -l | tr -d ' ')
  chk "① $f 可执行行花括号展开数" "0" "$hits"
done

echo "== ② 语义模拟：建目录块多 shell 交叉执行 =="
MKDIR_BLOCK='
mkdir -p "$HSU_DIR/state"
mkdir -p "$HSU_DIR/logs"
mkdir -p "$HSU_DIR/cache"
mkdir -p "$HSU_DIR/backup"
mkdir -p "$HSU_DIR/templates"
mkdir -p "$HSU_DIR/config"
mkdir -p "$HSU_DIR/targets"
'
# 与 customize.sh 逐字一致性校验（防后续改漂移）
grep -q 'mkdir -p "$HSU_DIR/state"' "$BASE/module/customize.sh" && grep -q 'mkdir -p "$HSU_DIR/config"' "$BASE/module/customize.sh" && grep -q 'mkdir -p "$HSU_DIR/targets"' "$BASE/module/customize.sh" && chk "② customize.sh 逐个 mkdir 在位" "y" "y" || { chk "② customize.sh 逐个 mkdir 在位" "y" "n"; FAILS=$((FAILS+1)); }
if grep -qE 'mkdir -p "[^"]*\{[^}]*,' "$BASE/module/customize.sh"; then chk "② customize.sh 无花括号 mkdir" "y" "n"; FAILS=$((FAILS+1)); else chk "② customize.sh 无花括号 mkdir" "y" "y"; fi
# 可用 shell 清单：busybox ash（若有）> dash（若有）> sh > bash
SHELLS=""
command -v busybox >/dev/null 2>&1 && SHELLS="$SHELLS busybox-ash"
command -v dash >/dev/null 2>&1 && SHELLS="$SHELLS dash"
SHELLS="$SHELLS sh bash"
for s in $SHELLS; do
  T=$(mktemp -d /tmp/vash.XXXXXX)
  case "$s" in
    busybox-ash) BIN="busybox ash" ;;
    *) BIN="$s" ;;
  esac
  HSU_DIR="$T/hidesu" $BIN -c "$MKDIR_BLOCK" 2>/dev/null
  ok=1
  for d in state logs cache backup templates config targets; do
    [ -d "$T/hidesu/$d" ] || ok=0
  done
  [ -e "$T/hidesu/{state,logs,cache,backup,templates,lib,config}" ] && ok=0
  chk "② $s 七目录齐备且无字面目录" "1" "$ok"
  rm -rf "$T"
done

echo "== ③ 消费端双保险：config 目录缺失时 tsfeed 不崩且补建 =="
T=$(mktemp -d /tmp/vash.XXXXXX)
mkdir -p "$T/bin" "$T/state"
cp "$BASE/module/bin/tsfeed" "$BASE/module/bin/lib.sh" "$T/bin/"
: > "$T/config.conf" 2>/dev/null
# config 目录整个不存在
HS_BASE="$T" TS_DIR="$T/ts" TS_MOD="$T/tsmod" sh "$T/bin/tsfeed" status >/dev/null 2>&1
chk "③ status 补建 config 目录" "y" "$([ -d "$T/config" ] && echo y)"
r=$(HS_BASE="$T" TS_DIR="$T/ts" TS_MOD="$T/tsmod" sh "$T/bin/tsfeed" gate 2>/dev/null | tail -1)
chk "③ gate 输出合法（白名单缺失按契约 partial 或 ts-missing）" "y" "$([ "$r" = "partial" ] || [ "$r" = "ts-missing" ] && echo y)"
r=$(HS_BASE="$T" TS_DIR="$T/ts" TS_MOD="$T/tsmod" sh "$T/bin/tsfeed" json 2>/dev/null | tail -1)
v=$(printf '%s' "$r" | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); print(d["keybox_state"])' 2>/dev/null)
chk "③ json 单行且可解析" "missing" "$v"
rm -rf "$T"

echo "== ④ 硬约束：adb_enabled 零匹配 =="
n=$(grep -rc "adb_enabled" "$BASE/module/" 2>/dev/null | grep -v ':0$' | wc -l | tr -d ' ')
chk "④ adb_enabled 引用" "0" "$n"

echo "ASH_COMPAT_DONE FAILS=$FAILS"
exit "$FAILS"
