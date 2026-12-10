#!/system/bin/sh
###############################################################################
# HideSU 自检引擎 —— 62 项「春秋检测」同构探针
#   49 项系统面 + 7 项 SELinux/SUSFS 面（S01-S07）+ 4 项 HMA 面（H01-H04）+ 2 项 fgetpriority 面（F01-F02）
###############################################################################
MODDIR=${0%/*}
MODDIR=${MODDIR%/bin}
. "$MODDIR/bin/lib.sh"
TMP="$HS_STATE/check.tsv"
: > "$TMP"
mkdir -p "$HS_STATE"

c() {
  _d=$(printf '%s' "$6" | tr -d '\n' | tr '|' '/')
  printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "$5" "$_d" "$7" "$8" >> "$TMP"
}
has_path() { [ -e "$1" ]; }

# t5 方案 E：固有项（inherent）分类——root 运行时的事实暴露，不是模块缺陷，也不属于
# 隐藏目标（春秋不看这些）：仍探测、单独标注，但**不计入能力评分**（score 只统计可改善项）。
# 清单依据 M0 取证 §5（R01 su 路径 / R03 R04 R06 R07 数据目录 / M01 system overlay /
# P03 kallsyms / S06 内核仍报 u:r:ksu:s0——需内核 selinux_hide，模块层无解）。
INHERENT_IDS=" R01  R03  R04  R06  R07  M01  P03  S06 "
is_inherent() { case "$INHERENT_IDS" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

### 00 断根 ---------------------------------------------------------------
if has_path /system/bin/su || has_path /system/xbin/su || has_path /sbin/su || has_path /su/bin/su || has_path /data/local/su || has_path /data/local/bin/su || has_path /data/local/xbin/su; then
  c R01 root "su 二进制暴露" 10 bad "命中常见 su 路径" L1 root
else
  c R01 root "su 二进制暴露" 10 pass "7 条常见 su 路径均不可见" L1 root
fi
if has_path /system/xbin/busybox || has_path /system/bin/busybox; then
  c R02 root "busybox 存在" 6 bad "system 分区存在 busybox" L1 root
else
  c R02 root "busybox 存在" 6 pass "未发现 system 内 busybox" L1 root
fi
if [ -r /data/adb ] && [ -n "$(ls -A /data/adb 2>/dev/null | head -1)" ]; then
  c R03 root "/data/adb 可枚举" 10 bad "ls /data/adb: $(ls -A /data/adb 2>/dev/null | tr '\n' ',' | cut -c1-72)" L1 root
else
  c R03 root "/data/adb 可枚举" 10 pass "/data/adb 不可枚举" L1 root
fi
if has_path /data/adb/ksu; then c R04 root "KernelSU 数据目录" 8 bad "/data/adb/ksu 存在" L1 root; else c R04 root "KernelSU 数据目录" 8 pass "未发现 /data/adb/ksu" L1 root; fi
if has_path /data/adb/magisk; then c R05 root "Magisk 数据目录" 8 bad "/data/adb/magisk 存在" L1 root; else c R05 root "Magisk 数据目录" 8 pass "未发现 /data/adb/magisk" L1 root; fi
_nmod=$(ls /data/adb/modules 2>/dev/null | wc -l | tr -d ' ')
if [ "$_nmod" -gt 0 ] 2>/dev/null; then c R06 root "模块目录可见" 8 bad "列出 $_nmod 个模块" L1 root; else c R06 root "模块目录可见" 8 pass "模块目录不可见或为空" L1 root; fi
if has_path /data/adb/hidesu; then c R07 root "自身数据目录" 6 bad "/data/adb/hidesu 可访问" L1 root; else c R07 root "自身数据目录" 6 pass "/data/adb/hidesu 已不可见" L1 root; fi
_tmpn=$(ls /data/local/tmp 2>/dev/null | grep -icE 'magisk|ksu|frida|hidesu|shamiko')
if [ "$_tmpn" -gt 0 ] 2>/dev/null; then c R08 root "临时目录残留" 4 warn "命中 $_tmpn 个可疑文件" L1 root; else c R08 root "临时目录残留" 4 pass "无可疑残留" L1 root; fi
if has_path /sbin/.magisk || has_path /sbin/magisk; then c R09 root "/sbin 遗留" 4 bad "/sbin 存在 magisk 痕迹" L1 root; else c R09 root "/sbin 遗留" 4 pass "/sbin 干净" L1 root; fi
if has_path /debug_ramdisk; then c R10 root "debug_ramdisk" 4 warn "/debug_ramdisk 存在" L1 root; else c R10 root "debug_ramdisk" 4 pass "无 /debug_ramdisk" L1 root; fi

### 01 挂载 ---------------------------------------------------------------
if mount 2>/dev/null | grep -q 'overlay on /system'; then c M01 mount "system 被 overlay" 10 bad "overlay on /system" L2 root; else c M01 mount "system 被 overlay" 10 pass "system 无 overlay" L2 root; fi
if mount 2>/dev/null | grep -qE '/data/adb(/modules)? on /data/adb'; then c M02 mount "模块回环挂载" 8 bad "存在 /data/adb 挂载点" L2 root; else c M02 mount "模块回环挂载" 8 pass "无模块挂载点" L2 root; fi
if [ -r /proc/self/mountinfo ] && grep -q '/data/adb' /proc/self/mountinfo 2>/dev/null; then c M03 mount "mountinfo 泄漏" 6 warn "mountinfo 出现 /data/adb" L2 root; else c M03 mount "mountinfo 泄漏" 6 pass "mountinfo 干净" L2 root; fi
_ns_self=$(readlink /proc/self/ns/mnt 2>/dev/null); _ns_init=$(readlink /proc/1/ns/mnt 2>/dev/null)
if [ -n "$_ns_self" ] && [ "$_ns_self" = "$_ns_init" ]; then c M04 mount "挂载命名空间" 3 pass "与 init 一致" L2 root; else c M04 mount "挂载命名空间" 3 warn "独立命名空间（属正常）" L2 root; fi
if has_path /data/adb/modules/hidesu_oneshot/disable; then c M05 mount "自身模块启用" 4 bad "HideSU 被禁用" L2 root; else c M05 mount "自身模块启用" 4 pass "模块启用中" L2 root; fi

### 02 进程内核 -----------------------------------------------------------
if ps -A 2>/dev/null | grep -qiE 'ksud|magiskd|daemonsu'; then c P01 proc "守护进程可见" 10 bad "ps 命中 root 守护进程" L2 root; else c P01 proc "守护进程可见" 10 pass "无 root 守护进程" L2 root; fi
_kv=$(cat /proc/version 2>/dev/null)
case "$_kv" in
  *ksu*|*KSU*|*susfs*|*KernelSU*) c P02 proc "内核串特征" 10 bad "内核串泄露: $(printf '%s' "$_kv" | cut -c1-64)" L1 root;;
  *) c P02 proc "内核串特征" 10 pass "无 KSU/SUSFS 标记" L1 root;;
esac
if [ -r /proc/kallsyms ] && grep -qiE 'kernelsu|susfs|ksu_' /proc/kallsyms 2>/dev/null; then c P03 proc "内核符号泄漏" 8 bad "kallsyms 命中" L1 root; else c P03 proc "内核符号泄漏" 8 pass "kallsyms 干净" L1 root; fi
if [ -r /proc/modules ] && grep -qiE 'kernelsu|susfs' /proc/modules 2>/dev/null; then c P04 proc "内核模块表" 6 bad "/proc/modules 命中" L1 root; else c P04 proc "内核模块表" 6 pass "/proc/modules 干净" L1 root; fi
_sel=$(hs_selinux)
if [ "$_sel" = "Enforcing" ]; then c P05 proc "SELinux 状态" 8 pass "Enforcing" L2 root; else c P05 proc "SELinux 状态" 8 bad "当前 $_sel" L2 root; fi
_ctx=$(cat /proc/self/attr/current 2>/dev/null)
case "$_ctx" in
  u:r:su:s0*) c P06 proc "进程 SELinux 域" 6 warn "root 上下文" L2 root;;
  *) c P06 proc "进程 SELinux 域" 6 pass "非 su 域" L2 root;;
esac

### 03 属性 ---------------------------------------------------------------
chkprop() {
  _v=$(hs_getprop "$4")
  if [ "$_v" = "$5" ]; then c "$1" prop "$2" "$3" pass "$4=$_v" "$6" root
  elif [ -z "$_v" ]; then c "$1" prop "$2" "$3" skip "$4 未定义" "$6" root
  else c "$1" prop "$2" "$3" bad "$4=$_v （期望 $5）" "$6" root; fi
}
chkprop A01 "ro.debuggable" 10 ro.debuggable 0 L3
chkprop A02 "ro.secure" 8 ro.secure 1 L3
chkprop A03 "ro.build.tags" 8 ro.build.tags release-keys L3
chkprop A04 "ro.build.type" 4 ro.build.type user L3
chkprop A05 "ro.boot.verifiedbootstate" 10 ro.boot.verifiedbootstate green L3
chkprop A06 "ro.boot.flash.locked" 8 ro.boot.flash.locked 1 L3
chkprop A07 "ro.boot.vbmeta.device_state" 8 ro.boot.vbmeta.device_state locked L3
chkprop A08 "ro.adb.secure" 3 ro.adb.secure 1 L3
chkprop A09 "ro.force.debuggable" 3 ro.force.debuggable 0 L3
_ou=$(hs_getprop sys.oem_unlock_allowed)
if [ "$_ou" = "0" ]; then c A10 prop "OEM 解锁开关" 4 pass "sys.oem_unlock_allowed=0" L3 root; else c A10 prop "OEM 解锁开关" 4 warn "sys.oem_unlock_allowed=$_ou" L3 root; fi

### 04 注入框架 -----------------------------------------------------------
if hs_mod_enabled zygisksu || hs_mod_enabled zygisk-next; then c Z01 zygisk "Zygisk 运行时" 8 pass "Zygisk-Next 已启用" L2 root; else c Z01 zygisk "Zygisk 运行时" 8 bad "Zygisk 未启用" L2 root; fi
if hs_mod_enabled zygisk-assistant; then
  c Z02 zygisk "挂载隔离策略" 8 warn "Zygisk-Assistant 已启用——实测引入春秋「挂载间隙」(inconsistent_mount EACCES)，建议停用" L2 root
else
  c Z02 zygisk "挂载隔离策略" 8 pass "未启用 Zygisk-Assistant（规避「挂载间隙」）" L2 root
fi
if has_path /data/adb/lspd; then c Z03 zygisk "LSPosed 目录" 6 bad "/data/adb/lspd 存在" L2 root; else c Z03 zygisk "LSPosed 目录" 6 pass "无 LSPosed 目录" L2 root; fi
if [ -d /data/adb/riru ]; then c Z04 zygisk "Riru 痕迹" 4 bad "/data/adb/riru 存在" L2 root; else c Z04 zygisk "Riru 痕迹" 4 pass "无 Riru 残留" L2 root; fi

### 05 完整性 -------------------------------------------------------------
# t5 方案 E：I01 口径收紧——统一从 tsfeed json 取启用态与 keybox_state（真/软件 keybox 区分，
# 与检测器实测对齐；tsfeed honors TS_DIR/TS_MOD/KB_* env，沙箱可测）
_itsj=$(sh "$MODDIR/bin/tsfeed" json 2>/dev/null)
_itsen=$(printf '%s' "$_itsj" | sed -n 's/.*"enabled":\([01]\).*/\1/p' | head -1)
_ikbst=$(printf '%s' "$_itsj" | sed -n 's/.*"keybox_state":"\([a-z]*\)".*/\1/p' | head -1)
if [ "$_itsen" = "1" ]; then
  case "$_ikbst" in
    ok)    c I01 integrity "KeyStore 证明" 10 pass "TrickyStore + keybox 就位（白名单命中）" L5 root ;;
    soft)  c I01 integrity "KeyStore 证明" 10 warn "软件 keybox——检测器会报 AOSP 密钥（执行 hidesu keybox adopt 回填真机 keybox）" L5 root ;;
    nosha) c I01 integrity "KeyStore 证明" 10 warn "keybox 无法校验（无 sha256 工具）" L5 root ;;
    *)     c I01 integrity "KeyStore 证明" 10 warn "keybox 缺失，需导入（hidesu keybox adopt）" L5 root ;;
  esac
else
  c I01 integrity "KeyStore 证明" 10 bad "未安装或未启用 TrickyStore" L5 root
fi
if hs_mod_enabled playintegrityfix; then c I02 integrity "DroidGuard 修正" 8 pass "PIF 已启用" L5 root; else c I02 integrity "DroidGuard 修正" 8 warn "未安装 PIF" L5 root; fi
_t1=$(hs_targets | awk '{print $1}')
# t5 方案 E：I03 口径收紧——target.txt 有目标 ≠ TEESim 覆盖；必须同时查 teesimfeed 覆盖率
# （TS_TARGET_TXT 可覆盖，沙箱验证用；设备默认值不变）
_ttxt="${TS_TARGET_TXT:-/data/adb/tricky_store/target.txt}"
_teej=$(sh "$MODDIR/bin/teesimfeed" status 2>/dev/null | tail -1)
_tcov=$(printf '%s' "$_teej" | sed -n 's/.*"covered":\([0-9][0-9]*\).*/\1/p' | head -1)
_ttota=$(printf '%s' "$_teej" | sed -n 's/.*"apps_total":\([0-9][0-9]*\).*/\1/p' | head -1)
case "$_tcov" in ''|*[!0-9]*) _tcov=0 ;; esac
case "$_ttota" in ''|*[!0-9]*) _ttota=0 ;; esac
if [ -f "$_ttxt" ] && [ -n "$_t1" ] && grep -q "$_t1" "$_ttxt" 2>/dev/null; then
  if [ "$_tcov" -gt 0 ] 2>/dev/null; then
    c I03 integrity "目标进入证明链" 6 pass "target.txt 含目标包 + TEESim 覆盖 $_tcov/$_ttota" L5 root
  else
    c I03 integrity "目标进入证明链" 6 warn "target.txt 含目标包，但 TEESim 未覆盖检测器（覆盖 0）——TEE 接管不会生效" L5 root
  fi
else
  c I03 integrity "目标进入证明链" 6 warn "target.txt 未含目标包" L5 root
fi
_gms=$(pm list packages 2>/dev/null | grep -c 'com.google.android.gms')
if [ "$_gms" -gt 0 ] 2>/dev/null; then c I04 integrity "GMS 存在" 2 pass "含 GMS" L5 root; else c I04 integrity "GMS 存在" 2 skip "无 GMS" L5 root; fi

### 06 应用可见 -----------------------------------------------------------
if pm list packages 2>/dev/null | grep -qE 'com.topjohnwu.magisk|me.weishu.kernelsu|com.rifsxd.ksunext|io.github.vvb2060.magisk'; then c V01 app "管理器包可见" 10 bad "包列表命中 root 管理器" L4 root; else c V01 app "管理器包可见" 10 pass "无 root 管理器包" L4 root; fi
# M0 附加发现 A：实装包为 org.frknkrc44.hma_oss，旧包名 com.tsng.hidemyapplist 仅作兼容
if hs_pkg_installed org.frknkrc44.hma_oss || hs_pkg_installed com.tsng.hidemyapplist; then c V02 app "HMA 已安装" 6 pass "HMA 就位" L4 root; else c V02 app "HMA 已安装" 6 warn "未安装 HMA" L4 root; fi
if [ -n "$(hs_targets)" ]; then c V03 app "目标包配置" 4 pass "目标: $(hs_targets | cut -c1-40)" L4 root; else c V03 app "目标包配置" 4 bad "未配置目标" L4 root; fi
if [ -d /data/adb/modules ]; then c V04 app "模块目录暴露" 3 warn "模块目录可枚举" L4 root; else c V04 app "模块目录暴露" 3 pass "模块目录不可见" L4 root; fi

### 07 反调试 -------------------------------------------------------------
_tp=$(grep -i TracerPid /proc/self/status 2>/dev/null | awk '{print $2}')
if [ "$_tp" = "0" ]; then c D01 debug "TracerPid" 6 pass "TracerPid=0" L2 root; else c D01 debug "TracerPid" 6 warn "TracerPid=$_tp" L2 root; fi
if command -v ss >/dev/null 2>&1 && ss -lnt 2>/dev/null | grep -q ':27042'; then c D02 debug "Frida 端口" 8 bad "27042 监听中" L2 root
elif command -v netstat >/dev/null 2>&1 && netstat -lnt 2>/dev/null | grep -q ':27042'; then c D02 debug "Frida 端口" 8 bad "27042 监听中" L2 root
else c D02 debug "Frida 端口" 8 pass "27042 未监听" L2 root; fi
if ps -A 2>/dev/null | grep -qiE 'frida|gdbserver|lldb-server'; then c D03 debug "调试进程" 6 bad "发现调试进程" L2 root; else c D03 debug "调试进程" 6 pass "无调试进程" L2 root; fi

### 08 环境 ---------------------------------------------------------------
_qemu=$(hs_getprop ro.kernel.qemu); _hw=$(hs_getprop ro.hardware)
if [ "$_qemu" = "1" ] || [ "$_hw" = "goldfish" ] || [ "$_hw" = "ranchu" ]; then c E01 env "模拟器特征" 8 bad "qemu/goldfish 命中" L2 root; else c E01 env "模拟器特征" 8 pass "非模拟器" L2 root; fi
_bd=$(hs_getprop ro.build.fingerprint)
case "$_bd" in *test-keys*) c E02 env "指纹签名类型" 6 bad "fingerprint 含 test-keys" L3 root;; *) c E02 env "指纹签名类型" 6 pass "release 签名" L3 root;; esac
_ksu_proc=$(ps -A 2>/dev/null | grep -c 'ksu')
if [ "$_ksu_proc" -gt 1 ] 2>/dev/null; then c E03 env "KSU 进程残留" 4 warn "$_ksu_proc 个 ksu 进程" L2 root; else c E03 env "KSU 进程残留" 4 pass "无 ksu 进程" L2 root; fi

### 09 SELinux / SUSFS 面（t3 新增：能力矩阵 + sus_path 覆盖率 + 内核面暴露） ----
_susfs_on=0
hs_susfs_present && _susfs_on=1

_cap_sh=$(hs_susfs_capability CONFIG_KSU_SUSFS_SELINUX_HIDE)
case "$_cap_sh" in
  supported)    c S01 susfs "SELinux 类型遮蔽" 0 pass "内核已编译 selinux_hide，可隐藏策略类型" L1 root ;;
  not-compiled) c S01 susfs "SELinux 类型遮蔽" 0 warn "内核未编译 selinux_hide：#2/#3 属内核面，用户态不可遮蔽" L1 root ;;
  *)            c S01 susfs "SELinux 类型遮蔽" 0 warn "能力未知（特性表/内核配置均不可读）" L1 root ;;
esac

_cap_avc=$(hs_susfs_capability CONFIG_KSU_SUSFS_ENABLE_AVC_LOG_SPOOFING CMD_SUSFS_ENABLE_AVC_LOG_SPOOFING)
_cap_uname=$(hs_susfs_capability CONFIG_KSU_SUSFS_SPOOF_UNAME CMD_SUSFS_SET_UNAME)
_cap_bc=$(hs_susfs_capability CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG CMD_SUSFS_SET_CMDLINE_OR_BOOTCONFIG)
case "$_cap_avc" in
  supported|cli-confirmed) c S02 susfs "SUSFS 特性一致性" 0 pass "avc_log_spoofing=$_cap_avc uname=$_cap_uname bootconfig=${_cap_bc}（回执为准）" L1 root ;;
  not-compiled)            c S02 susfs "SUSFS 特性一致性" 0 warn "avc_log_spoofing 内核不支持（配置 true 是空开关）" L1 root ;;
  *)                       c S02 susfs "SUSFS 特性一致性" 0 warn "特性能力未知（avc=${_cap_avc}）" L1 root ;;
esac

_want_n=0; _hit_n=0; _miss=""
if [ "$_susfs_on" = "1" ]; then
  _cur_sp=$(hs_susfs_suspath_paths)
  for _p in $(sh "$MODDIR/bin/selharden" paths 2>/dev/null); do
    _want_n=$((_want_n+1))
    if echo "$_cur_sp" | grep -Fxq "$_p"; then _hit_n=$((_hit_n+1)); else _miss="$_miss $_p"; fi
  done
fi
if [ "$_want_n" -eq 0 ]; then
  c S03 susfs "sus_path 覆盖率" 6 skip "无可下发路径（目标清单为空）" L1 root
elif [ "$_hit_n" -eq "$_want_n" ]; then
  c S03 susfs "sus_path 覆盖率" 6 pass "覆盖 $_hit_n/$_want_n" L1 root
elif [ "$_hit_n" -gt 0 ]; then
  c S03 susfs "sus_path 覆盖率" 6 warn "覆盖 $_hit_n/$_want_n 缺失:$_miss" L1 root
else
  c S03 susfs "sus_path 覆盖率" 6 bad "0/$_want_n 未下发（hidesu selharden apply）" L1 root
fi

if [ -e /data/adb/modules/zygisk_lsposed/bin/dex2oat64 ]; then
  if [ "$_susfs_on" = "1" ] && hs_susfs_suspath_paths | grep -Fxq /data/adb/modules/zygisk_lsposed; then
    c S04 susfs "LSPosed dex2oat 面" 4 pass "dex2oat64 源目录已纳入 sus_path" L1 root
  else
    c S04 susfs "LSPosed dex2oat 面" 4 bad "/data/adb/modules/zygisk_lsposed 暴露且未纳入 sus_path" L1 root
  fi
else
  c S04 susfs "LSPosed dex2oat 面" 4 pass "无 LSPosed dex2oat 覆盖层" L1 root
fi

_zp=$(hs_target_zygote)
if [ -n "$_zp" ]; then
  _zctx=$(tr -d '\000' < "/proc/$_zp/attr/current" 2>/dev/null)
  c S05 susfs "app_zygote 探测进程" 0 warn "pid=$_zp 域=$_zctx （selinuxfs 查询发生在此域）" L1 root
else
  c S05 susfs "app_zygote 探测进程" 0 pass "未观察到 app_zygote 子进程" L1 root
fi

_ctrl=$(hs_selinux_ctx_state u:object_r:system_data_file:s0)
_sent=$(hs_selinux_ctx_state u:r:chunqiu_context_oracle_sentinel:s0)
if [ "$(id -u 2>/dev/null)" != "0" ] || [ "$_ctrl" != "exist" ] || [ "$_sent" = "exist" ]; then
  c S06 susfs "SELinux oracle 暴露面" 0 skip "oracle 自检链不可用(control=$_ctrl sentinel=$_sent)" L1 root
else
  _hits=""
  for _cx in u:r:ksu:s0 u:object_r:ksu_file:s0 u:r:lsposed_file:s0 u:object_r:lsposed_file:s0 u:r:magisk_file:s0 u:object_r:magisk_file:s0; do
    [ "$(hs_selinux_ctx_state "$_cx")" = "exist" ] && _hits="$_hits $_cx"
  done
  _bm=$(hs_selinux_access_bitmap u:r:untrusted_app:s0 u:object_r:ksu_file:s0 6)
  if [ -n "$_hits" ] || [ "$_bm" = "ffffffff" ]; then
    c S06 susfs "SELinux oracle 暴露面" 0 warn "内核仍报:$_hits access=$_bm （#2/#3 数据源，需内核 selinux_hide）" L1 root
  else
    c S06 susfs "SELinux oracle 暴露面" 0 pass "内核未报黑名单类型，access=$_bm" L1 root
  fi
fi

_f="$HS_BASE/bootconfig.spoof"
_st=$(hs_bootconfig_state "$_f")
if [ "$(hs_cfg SELHARDEN_BOOTCONFIG 1)" != "1" ]; then
  c S07 susfs "bootconfig 对齐" 4 skip "SELHARDEN_BOOTCONFIG=0 已关闭" L1 root
elif [ "$_st" != "ok" ]; then
  c S07 susfs "bootconfig 对齐" 4 warn "spoof 文件 ${_st}（hidesu bootfix / selharden apply）" L1 root
else
  _al=1
  for _bk in 'verifiedbootstate = "green"' 'flash.locked = "1"' 'vbmeta.device_state = "locked"'; do
    grep -Fq "$_bk" /proc/bootconfig 2>/dev/null || _al=0
  done
  [ "$(hs_getprop ro.boot.verifiedbootstate)" = "green" ] || _al=0
  [ "$(hs_getprop ro.boot.flash.locked)" = "1" ] || _al=0
  [ "$(hs_getprop ro.boot.vbmeta.device_state)" = "locked" ] || _al=0
  if [ "$_al" = "1" ]; then
    c S07 susfs "bootconfig 对齐" 4 pass "3 键 + digest 与 ro.boot.* 一致" L1 root
  else
    c S07 susfs "bootconfig 对齐" 4 warn "bootconfig 与 ro.boot.* 不一致" L1 root
  fi
fi

### 06 HMA 黑名单注入 ------------------------------------------------
_hma_dir=$(ls -d ${HMA_GLOB:-/data/misc/hide_my_applist_*} 2>/dev/null | head -1)   # HMA_GLOB 可覆盖（沙箱验证；与 hmafeed 同口径）
if [ -n "$_hma_dir" ] && [ -f "$_hma_dir/config.json" ]; then
  c H01 hma "HMA 配置就绪" 5 pass "找到 $(basename "$_hma_dir")" L4 hma
else
  c H01 hma "HMA 配置就绪" 5 warn "未找到 hide_my_applist 目录（未装 HMA 或未打开过）" L4 hma
fi
if [ -n "$_hma_dir" ]; then
  _bl=$(grep -o '"appList":\[[^]]*\]' "$_hma_dir/config.json" 2>/dev/null | head -1)
  _bln=$(printf '%s' "$_bl" | tr ',' '\n' | grep -c '"')
  _mgr=$(/data/adb/ksud debug package 2>/dev/null | tr -d '\r' | head -1)
  case "$_mgr" in *[!A-Za-z0-9._]*|'') _mgr="" ;; esac
  [ -n "$_mgr" ] || _mgr=$(pm list packages 2>/dev/null | sed 's/^package://' | grep -iE 'ksu|kernelsu|bakasu|resukisu' | head -1)
  _mgr_how=""
  if [ -z "$_mgr" ]; then
    # pm 可能已把管理器藏起来（这正是隐藏目标）——回退：黑名单里已知的 root 管理器包名
    for _km in me.weishu.kernelsu com.rifsxd.ksunext com.topjohnwu.magisk io.github.vvb2060.magisk io.github.huskydg.magisk bmod.apatch org.frknkrc44.hma_oss; do
      if printf '%s' "$_bl" | grep -qF "\"$_km\""; then _mgr="$_km"; _mgr_how="（黑名单已知管理器）"; break; fi
    done
  fi
  if [ -n "$_mgr" ] && printf '%s' "$_bl" | grep -qF "\"$_mgr\""; then
    c H02 hma "管理器已隐藏" 10 pass "$_mgr 在黑名单内${_mgr_how}（$_bln 条）" L4 hma
  else
    c H02 hma "管理器已隐藏" 10 bad "管理器 ${_mgr:-未知} 不在黑名单" L4 hma
  fi
  if [ "$_bln" -ge 600 ] 2>/dev/null; then
    c H03 hma "黑名单覆盖率" 6 pass "$_bln 条" L4 hma
  else
    c H03 hma "黑名单覆盖率" 6 warn "仅 $_bln 条，偏少" L4 hma
  fi
  _det=""
  for p in com.chunqiunativecheck com.zhenxi.hunter; do
    grep -qF "\"$p\":{" "$_hma_dir/config.json" && _det="$_det $p"
  done
  if [ -n "$_det" ]; then
    c H04 hma "检测器在作用域" 8 pass "已纳入:$_det" L4 hma
  else
    c H04 hma "检测器在作用域" 8 warn "未发现已知检测器在 scope，需在 HMA 内手动勾选" L4 hma
  fi
else
  c H02 hma "管理器已隐藏" 10 skip "HMA 未就绪" L4 hma
  c H03 hma "黑名单覆盖率" 6 skip "HMA 未就绪" L4 hma
  c H04 hma "检测器在作用域" 8 skip "HMA 未就绪" L4 hma
fi

### 07 fgetpriority ------------------------------------------------------
_fg_a=$(uname -r 2>/dev/null | sed -n 's/.*-android\([0-9][0-9]*\).*/\1/p')
_fg_k=$(uname -r 2>/dev/null | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
_fg_kmi="android${_fg_a}-${_fg_k}"
_fg_dir=${MODDIR%/bin}/ko
if [ -n "$_fg_a" ] && [ -f "${_fg_dir}/${_fg_kmi}_arm64_fgetpriority.ko" ]; then
  c F01 fgprio "KMI 模块就绪" 5 pass "内置 ${_fg_kmi} 模块" L4 fgprio
else
  c F01 fgprio "KMI 模块就绪" 5 warn "无 ${_fg_kmi} 对应模块" L4 fgprio
fi
# 判定口径与 bin/fgprio 对齐：以模块表现状为准（/proc/modules → lsmod），
# 不再依赖 dmesg 回执——环形缓冲会冲掉 init 行，长 uptime 下必然误报「未加载」。
if grep -q '^fgetpriority ' /proc/modules 2>/dev/null \
   || lsmod 2>/dev/null | grep -q '^fgetpriority' \
   || dmesg 2>/dev/null | grep -q 'fgetpriority: init: ok'; then
  c F02 fgprio "模块已加载" 10 pass "getpriority hook 已生效" L4 fgprio
else
  c F02 fgprio "模块已加载" 10 bad "未加载（隐藏应用列表可能被判异常）" L4 fgprio
fi

### 汇总 -----------------------------------------------------------------
# t5 方案 E：评分口径修正——固有项（inherent）仍探测并展示，但不计入能力评分；
# score 只统计可改善项（隐藏目标达成与否的验收口径 = 春秋 ≤1 项，见 doc15/doc19）。
NOW=$(date +%s)
TOTAL=0; OK=0; WARN=0; BAD=0; SKIP=0; WSUM=0; WOK=0
INH=0; IMP_TOTAL=0; IMP_OK=0
while IFS='|' read -r id grp name wt st det lay ctx; do
  [ -z "$id" ] && continue
  TOTAL=$((TOTAL+1))
  case "$st" in
    pass) OK=$((OK+1));;
    warn) WARN=$((WARN+1));;
    bad)  BAD=$((BAD+1));;
    *)    SKIP=$((SKIP+1));;
  esac
  if is_inherent "$id"; then
    INH=$((INH+1))     # 固有项：仍计数展示，但不计入能力评分权重
    continue
  fi
  IMP_TOTAL=$((IMP_TOTAL+1))
  case "$st" in
    pass) IMP_OK=$((IMP_OK+1)); WSUM=$((WSUM+wt)); WOK=$((WOK+wt));;
    warn) WSUM=$((WSUM+wt)); WOK=$((WOK+wt/2));;
    bad)  WSUM=$((WSUM+wt));;
  esac
done < "$TMP"
if [ "$WSUM" -gt 0 ]; then SCORE=$((WOK*100/WSUM)); else SCORE=0; fi
echo "$SCORE" > "$HS_STATE/score"
date +%s > "$HS_STATE/last_check_ts"

if [ "$1" = "--json" ]; then
  printf '{"ok":true,"score":%s,"ts":%s,"total":%s,"pass":%s,"warn":%s,"bad":%s,"skip":%s,' \
    "$SCORE" "$NOW" "$TOTAL" "$OK" "$WARN" "$BAD" "$SKIP"
  printf '"inherent":[%s],"inherent_n":%s,"improvable_total":%s,"improvable_pass":%s,' \
    "$(printf '%s\n' $INHERENT_IDS | sed '/^$/d; s/.*/"&"/' | tr '\n' ',' | sed 's/,$//')" "$INH" "$IMP_TOTAL" "$IMP_OK"
  printf '"caveat":"score=可改善项健康度（固有项不计入）；验收口径=春秋 ≤1 项（USB 调试为取证通道固有项）；root 视角扫描，最终裁决以目标 App 实测为准","items":['
  _f=1
  while IFS='|' read -r id grp name wt st det lay ctx; do
    [ -z "$id" ] && continue
    [ $_f -eq 0 ] && printf ','
    _f=0
    _ih=false; is_inherent "$id" && _ih=true
    printf '{"id":"%s","group":"%s","name":"%s","weight":%s,"status":"%s","detail":"%s","layer":"%s","inherent":%s}' \
      "$id" "$grp" "$(hs_json_safe "$name")" "$wt" "$st" "$(hs_json_safe "$det")" "$lay" "$_ih"
  done < "$TMP"
  printf ']}\n'
else
  echo "HideSU 自检  评分 ${SCORE}/100（可改善项健康度）   通过 $OK  警告 $WARN  异常 $BAD  跳过 $SKIP  共 $TOTAL（其中固有项 $INH 不计分）"
  echo "验收口径：隐藏目标达成 = 春秋 ≤1 项（仅 USB 调试固有项）；本评分仅作健康度参考"
  echo "--------------------------------------------------------------"
  while IFS='|' read -r id grp name wt st det lay ctx; do
    [ -z "$id" ] && continue
    case "$st" in pass) _s="[ OK ]";; warn) _s="[WARN]";; bad) _s="[FAIL]";; *) _s="[SKIP]";; esac
    _t=""; is_inherent "$id" && _t="[固有]"
    printf '%s %-6s %-22s %s %s\n' "$_s" "$id" "$name" "$_t" "$det"
  done < "$TMP"
  echo "--------------------------------------------------------------"
fi
