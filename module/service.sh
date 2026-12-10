#!/system/bin/sh
###############################################################################
# HideSU service (late_start) —— 开机后接管全栈
###############################################################################
MODDIR=${0%/*}
[ -f "$MODDIR/bin/lib.sh" ] || MODDIR=/data/adb/modules/hidesu_oneshot
. "$MODDIR/bin/lib.sh" 2>/dev/null

# 开机代次：整机重启与 ksud soft-reboot（仅 userspace）都会刷新，
# 供 T2 的阶段续跑判定「重启是否真的发生过」。
hs_stage_set SERVICE_GEN "$(date +%s).$$"

hs_log info "service: 等待开机完成"
_i=0
while [ "$(hs_getprop sys.boot_completed)" != "1" ] && [ $_i -lt 90 ]; do
  sleep 2
  _i=$((_i+1))
done
hs_log info "service: boot_completed (等待 ${_i}0s)"


# ---------------- 阶段引擎断点续跑（T2 / B1） ----------------
# 有阶段在等重启，且本次开机确实发生过重启（boot_id 变了）→ 从被中断的阶段继续。
# 预算由 hs_stage_reboot_budget() 兜底（默认 5 次），超预算写失败节点，避免开机重启循环。
[ "$(hs_stage_get PENDING_REBOOT 0)" = "1" ] && \
  hs_log info "service: 续跑判定 stage_file=$([ -f "$HS_STAGE" ] && echo yes || echo no) resume_cfg=$(hs_cfg STAGE_RESUME 1) should=$(hs_stage_should_resume && echo yes || echo no) seen=$(hs_stage_reboot_seen)"
if [ -f "$HS_STAGE" ] && [ "$(hs_cfg STAGE_RESUME 1)" = "1" ]; then
  if hs_stage_should_resume; then
    _sr_st=$(hs_stage_get PENDING_STAGE "")
    # t4 方案 B：开机间隔熔断（lib.sh hs_stage_boot_breaker）——连续 2 次开机间隔 <120s
    # 且阶段完成级无推进 → FAILED_AT 清 pending 停机；阶段有推进即重置，不误伤正常流水线
    #（M0 实测 2 次 soft-reboot 间隔 12s 且每次都推进，不会触发）。
    # v3.0.2-P0 修复：hs_stage_boot_breaker 的语义是「0=未触发 / 1=已熔断」，
    #   原写法 `if ! hs_stage_boot_breaker` 把语义倒过来：正常情况（返回 0）反而走
    #   else 分支静默 exit，于是软重启后永远不续跑、PENDING_REBOOT 永远挂着
    #   （真机实证：service 日志停在「续跑判定 … should=yes seen=1」之后再无输出）。
    if hs_stage_boot_breaker; then
      hs_log info "service: 检测到待续跑阶段 $_sr_st (重启已完成，boot_id 已变)"
      mkdir -p "$HS_BASE/logs" 2>/dev/null
      _sr_cont=""
      [ "$(hs_cfg STAGE_AUTO_CONTINUE 1)" = "1" ] && _sr_cont="--continue"
      sh "$MODDIR/bin/hidesu" stage resume --auto --quiet $_sr_cont >> "$HS_BASE/logs/stage.log" 2>&1
      # t4b 修复：fgetpriority 用 patch 式挂载，**不跨重启存活**；resume 分支 exit 后常规链被跳过，
      #   会导致 S4 加载的 ko 在补偿重启后丢失 → 「隐藏应用列表已生效」漏判。
      #   故在 exit 前补一次 ko 加载（幂等：已加载则 fgprio 内部直接跳过）。
      if [ -x "$MODDIR/bin/fgprio" ]; then
        _fg_r=$(sh "$MODDIR/bin/fgprio" load 2>&1 | tail -1)
        hs_log info "service: fgetpriority 重载（resume 分支）-> ${_fg_r:-skip}"
      fi
      hs_log info "service: 阶段续跑 $(hs_stage_get LAST_RESUME_FROM -) -> $(hs_stage_get LAST_RESUME_RESULT -) (现 STAGE=$(hs_stage_current))"
      exit 0   # D-07（doc19 §1.2-②）：续跑完成后「后面全部跳过」，常规链不再执行
    else
      # hs_stage_boot_breaker 返回 1：熔断已写 FAILED_AT 并清 pending，本次停机不续跑
      hs_log warn "service: 开机间隔熔断，本次不续跑 (FAILED_AT=$(hs_stage_get FAILED_AT -))"
      exit 0
    fi
  elif [ "$(hs_stage_get PENDING_REBOOT 0)" = "1" ]; then
    hs_log warn "service: 存在待重启标记但本次开机未发生重启，跳过续跑 (阶段 $(hs_stage_get PENDING_STAGE -))"
  fi
fi

if [ "$(hs_cfg AUTO_APPLY 1)" != "1" ]; then
  hs_log info "service: AUTO_APPLY=0，跳过自动接管"
  exit 0
fi

# 依赖缺失时补齐（D-08：后台化不阻塞开机链，输出落 logs/deps.log；AUTO_DEPS 开关保留）
if [ "$(hs_cfg AUTO_DEPS 1)" = "1" ]; then
  _db=$(sh "$MODDIR/bin/depfetch" ensure-bg 2>&1 | tail -1)
  hs_log info "service: depfetch ensure-bg -> ${_db:-skip}"
fi

# SUSFS 规划不跨重启，必须每轮重新下发
if hs_susfs_present; then
  for p in $(echo "$(hs_hide_paths)" | tr ',' ' '); do
    [ -e "$p" ] && hs_susfs add_sus_path "$p"
  done
  for p in /data/adb/hidesu "$MODDIR"; do
    hs_susfs add_sus_path "$p"
  done
  for p in /data/adb/modules /data/adb/ksu /data/adb/magisk; do
    hs_susfs set_umount "$p" 1
  done
  hs_log info "service: SUSFS 遮蔽已重新下发"
fi

# SELinux/SUSFS 面加固：sus_path 批量下发 + bootconfig 对齐（幂等，失败不阻断）
if hs_susfs_present; then
  sh "$MODDIR/bin/selharden" apply --quiet >/dev/null 2>&1
  hs_log info "service: selharden 已下发（state=$(hs_state_get L_SELHARDEN)）"
fi

# 写入 TrickyStore 目标（D-09：统一走 tsfeed targets，消除内联双实现；失败 skip 不中断）
if hs_mod_enabled tricky_store; then
  if [ -f "$MODDIR/bin/tsfeed" ]; then
    _tt=$(sh "$MODDIR/bin/tsfeed" targets 2>&1 | tail -1)
    case "$_tt" in
      完成*|已是最新*) hs_log info "service: tsfeed targets -> $_tt" ;;
      *)               hs_log warn "service: tsfeed targets -> ${_tt:-skip}" ;;
    esac
  else
    hs_log warn "service: tsfeed 缺失，targets 写入跳过"
  fi
fi

# TEESim apps 注入（常规链 7.5 步，D-03@7.5：TEESim 已装才跑，幂等；未装输出 skip 不中断）
if [ -f "$MODDIR/bin/teesimfeed" ]; then
  _ta=$(sh "$MODDIR/bin/teesimfeed" apps 2>&1 | tail -1)
  case "$_ta" in
    完成*|已是最新*|skip*) hs_log info "service: teesimfeed apps -> ${_ta:-skip}" ;;
    *)                     hs_log warn "service: teesimfeed apps -> ${_ta:-skip}" ;;
  esac
fi

# fgetpriority 内核模块：过滤 getpriority/ioprio，堵住 HMA hook 的旁路痕迹
if [ -x "$MODDIR/bin/fgprio" ]; then
  _fg=$(sh "$MODDIR/bin/fgprio" load 2>&1 | tail -1)
  hs_log info "service: fgetpriority -> ${_fg:-skip}"
fi

# 重启策略与临时 root（v3.0.2）：全程软重启的判定落一次日志，便于事后取证
hs_log info "service: 重启策略=$(hs_reboot_policy) 临时root=$(hs_temproot_mode) active=$(if hs_temproot_active; then echo yes; else echo no; fi) 软重启重试=$(hs_reboot_soft_retry)"

# 临时 root 收尾：只清本模块自己在 /data/local/tmp 留下的临时件
_tidy_n=$(hs_tidy_tmp 2>/dev/null)
[ "$_tidy_n" = "0" ] || hs_log info "service: 临时件清理 $_tidy_n 项（/data/local/tmp）"

# Zygisk-Assistant 守卫：它的 denylist 强制卸载会让春秋 mount 探针拿到 EACCES
# （新增「挂载间隙」inconsistent_mount_*），真机 A/B 已验证停用后该项消失。
# 这里对「已装且被手工启用」的实例做幂等停用，留 disable 标记而非卸载。
for _zam in zygisk-assistant zygisk-assistant-ksu; do
  if [ -d "/data/adb/modules/$_zam" ] && [ ! -e "/data/adb/modules/$_zam/disable" ]; then
    : > "/data/adb/modules/$_zam/disable" 2>/dev/null \
      && hs_log warn "service: 已停用 $_zam（规避春秋「挂载间隙」）"
  fi
done

# HMA 黑名单注入（开机幂等；HMA 未安装就跳过）
if [ -n "$(ls -d /data/misc/hide_my_applist_* 2>/dev/null | head -1)" ]; then
  _hn=$(sh "$MODDIR/bin/hmafeed" apply 2>&1 | tail -1)
  hs_log info "service: HMA 注入 -> ${_hn:-skip}"
fi

# 临时 root 收口：收敛（DONE）后绝不能残留待重启标记。
# 残留 = 用户可能去点一次整机重启 → 临时 root 直接消失，且流水线再也续不上。
if hs_temproot_active && [ "$(hs_stage_get STAGE '')" = "DONE" ] && [ "$(hs_stage_get PENDING_REBOOT 0)" = "1" ]; then
  hs_log warn "service: 临时 root 下 DONE 仍残留待重启标记，已清除（避免误触发整机重启）"
  hs_stage_clear_reboot
fi

# 自检并落库评分
sh "$MODDIR/bin/selfcheck.sh" --json > "$HS_STATE/last_check.json" 2>/dev/null
SC=$(cat "$HS_STATE/score" 2>/dev/null)
hs_log info "service: 自检评分 ${SC}/100"
hs_state_set APPLIED 1
hs_state_set APPLIED_TS "$(date +%s)"
exit 0
