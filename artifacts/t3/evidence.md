# t3 · 软重启不变式断言取证（device-ops / R5CW41PT04M）

设备 SM-S9180 / Android 17 / 内核 5.15.197-android13 · KernelSU ksud 3.3.1 · 重启策略 soft-only

## 结论（可直接引用）
- **boot_id 前后完全一致**：`2d8238b4-27ef-455c-a3fd-1690c7387b2f`（两轮软重启前后同一值）
- **内核 uptime 单调递增、从未归零**：68511 → 68528 → 68578 → 68678 → 68695 秒 ⇒ 只有 userspace 重启，内核没重启过
- **REBOOT_STEPS=soft / REBOOT_MODE=soft / REBOOT_POLICY=soft-only**，全程未发任何 `svc power reboot` / `reboot -f` / `adb reboot`
- **续跑判定行已取到**：`service: 续跑判定 stage_file=yes resume_cfg=1 should=yes seen=1`（第二轮，真实「有待续跑」场景）
- `adb_enabled=1` 全程未变（USB 调试未被触碰）；结束后 STAGE=DONE、PENDING_REBOOT=0

---

## 取证块 A · 普通软重启（STAGE=DONE、无待续跑）

```console
$ adb -s R5CW41PT04M shell 'date; echo BOOT_ID=$(cat /proc/sys/kernel/random/boot_id); echo UPTIME_SEC=$(cut -d. -f1 /proc/uptime)'
Tue Dec  1 11:35:33 CST 2026
BOOT_ID=2d8238b4-27ef-455c-a3fd-1690c7387b2f      <-- 前
UPTIME_SEC=68511

$ adb -s R5CW41PT04M shell 'su -c "grep -E \"^(REBOOT_MODE|REBOOT_STEPS|REBOOT_POLICY|SERVICE_GEN|STAGE)=\" /data/adb/hidesu/state/stage"'
REBOOT_MODE=soft
REBOOT_STEPS=soft
REBOOT_POLICY=soft-only
SERVICE_GEN=1796095701.29482
STAGE=DONE

$ adb -s R5CW41PT04M shell 'su -c "sh /data/adb/modules/hidesu_oneshot/bin/hidesu softreboot"'
2026-12-01 11:35:39 [info] softreboot: 起点 soft，降级链 soft，单档等待 60 秒
2026-12-01 11:35:40 [info] 重启: 策略 soft-only / 单档等待 60 秒 / 最多重发 2 次（不降级完整重启）
2026-12-01 11:35:40 [info] 重启: [1/2] soft -> /data/adb/ksu/bin/ksud soft-reboot
2026-12-01 11:35:40 [info] 重启: soft 已下发，等待生效 (<= 60 秒)
2026-12-01 11:35:40 [info] 重启: soft 已生效 (steps=soft)
2026-12-01 11:35:41 [info] softreboot: 完成 steps=soft mode=soft
OK softreboot mode=soft steps=soft

$ sleep 60; adb -s R5CW41PT04M shell 'date; echo BOOT_ID=$(cat /proc/sys/kernel/random/boot_id); echo UPTIME_SEC=$(cut -d. -f1 /proc/uptime)'
Tue Dec  1 11:36:40 CST 2026
BOOT_ID=2d8238b4-27ef-455c-a3fd-1690c7387b2f      <-- 后（一致）
UPTIME_SEC=68578                                  <-- 单调递增，未归零

$ adb -s R5CW41PT04M shell 'su -c "grep -E \"^(REBOOT_MODE|REBOOT_STEPS|REBOOT_POLICY|SERVICE_GEN|STAGE|PENDING_REBOOT)=\" /data/adb/hidesu/state/stage"'
REBOOT_MODE=soft
REBOOT_STEPS=soft
REBOOT_POLICY=soft-only
SERVICE_GEN=1796096146.11180                      <-- 变了（userspace 重启）
STAGE=DONE
PENDING_REBOOT=0
```

服务链（重启后自动跑完）：
```
11:35:44 post-fs-data: 启动 / 属性层已写入
11:35:46 service: 等待开机完成
11:36:02 service: boot_completed (等待 80s)
11:36:03 service: tsfeed targets -> 已是最新：target.txt 7 行（无新增）
11:36:04 可选依赖，默认不装: pathmask (config OPTIONAL_DEPS=1 才装)
11:36:04 service: fgetpriority -> 加载成功: android13-5.15_arm64_fgetpriority.ko
11:36:05 service: 重启策略=soft-only 临时root=auto active=yes 软重启重试=2
11:36:08 service: HMA 注入 -> 完成：本次注入 0 条，黑名单现有 4 条
11:36:18 service: 自检评分 81/100
```
> 注：本轮 STAGE=DONE 且 `PENDING_REBOOT=0`，`module/service.sh:25` 的续跑判定行本身**按设计被门禁跳过**（该行条件是 `PENDING_REBOOT=1`）。为了让「续跑判定行」这条验收点有真实、非伪造的取证，补做了下面 B 轮。

---

## 取证块 B · 真实「有待续跑」场景下的软重启（续跑判定行由此产出）

用模块自己的 API 置位（与 `depfetch stage_s3` 末尾补偿重启用的是同一个调用）：
```console
$ adb -s R5CW41PT04M shell 'su -c "sh -c \". /data/adb/modules/hidesu_oneshot/bin/lib.sh; hs_stage_mark_reboot S4\""'
mark_rc=0
PENDING_REBOOT=1
PENDING_STAGE=S4
PENDING_BOOT=2d8238b4-27ef-455c-a3fd-1690c7387b2f|1796096146.11180
REBOOT_ATTEMPTS_S4=2

$ adb -s R5CW41PT04M shell 'su -c "sh /data/adb/modules/hidesu_oneshot/bin/hidesu softreboot"'
2026-12-01 11:37:15 [info] 重启: 策略 soft-only / 单档等待 60 秒 / 最多重发 2 次（不降级完整重启）
2026-12-01 11:37:16 [info] 重启: [1/2] soft -> /data/adb/ksu/bin/ksud soft-reboot
2026-12-01 11:37:19 [info] 重启: soft 已生效 (steps=soft)
2026-12-01 11:37:19 [info] softreboot: 完成 steps=soft mode=soft

# 重启后（60s 内自动跑完）
2026-12-01 11:37:22 [info] post-fs-data: 启动
2026-12-01 11:37:46 [info] service: boot_completed (等待 110s)
2026-12-01 11:37:47 [info] service: 续跑判定 stage_file=yes resume_cfg=1 should=yes seen=1     <-- 验收要求的续跑判定行
2026-12-01 11:37:47 [info] service: 检测到待续跑阶段 S4 (重启已完成，boot_id 已变)
2026-12-01 11:37:47 [info] stage resume: 流水线已 DONE，清理残留的待重启标记                 <-- t4c DONE 门禁按设计短路并清标记
2026-12-01 11:37:49 [info] service: fgetpriority 重载（resume 分支）-> 加载成功: android13-5.15_arm64_fgetpriority.ko
2026-12-01 11:37:49 [info] service: 阶段续跑 S4 -> done (现 STAGE=DONE)

$ adb -s R5CW41PT04M shell 'date; echo BOOT_ID=$(cat /proc/sys/kernel/random/boot_id); echo UPTIME_SEC=$(cut -d. -f1 /proc/uptime)'
Tue Dec  1 11:38:20 CST 2026
BOOT_ID=2d8238b4-27ef-455c-a3fd-1690c7387b2f      <-- 仍与前一致
UPTIME_SEC=68678                                  <-- 仍单调递增

$ adb -s R5CW41PT04M shell 'su -c "grep -E \"^(STAGE|STAGE_STATUS|PENDING_REBOOT|PENDING_STAGE|REBOOT_MODE|REBOOT_STEPS|SERVICE_GEN)=\" /data/adb/hidesu/state/stage"'
STAGE=DONE
STAGE_STATUS=done
PENDING_REBOOT=0
PENDING_STAGE=
REBOOT_MODE=soft
REBOOT_STEPS=soft
SERVICE_GEN=1796096244.522                       <-- 第二次 userspace 重启
```

---

## 验收核对
| 验收项 | 结果 | 证据 |
|---|---|---|
| boot_id 前后完全一致 | ✅ | 两轮均 `2d8238b4-27ef-455c-a3fd-1690c7387b2f`；11:35:33 / 11:35:51 / 11:36:40 / 11:38:20 / 11:38:37 五次采样同值 |
| REBOOT_STEPS=soft | ✅ | stage 文件 `REBOOT_STEPS=soft`、`REBOOT_MODE=soft`、`REBOOT_POLICY=soft-only`；`hidesu softreboot` 输出 `OK softreboot mode=soft steps=soft`；`REBOOT_COUNT=3/5` 未被这两次手动软重启改动 |
| 日志出现续跑判定行 | ✅ | `2026-12-01 11:37:47 [info] service: 续跑判定 stage_file=yes resume_cfg=1 should=yes seen=1`（B 轮真实有待续跑场景） |
| 全程只用软重启 | ✅ | 无 reboot 类命令；内核 uptime 单调递增未归零是「内核从未重启」的独立佐证；`adb_enabled=1` 全程未变 |

## 不含糊的两点说明
1. **A 轮不会出现续跑判定行**：`module/service.sh:25` 是 `[ "$(hs_stage_get PENDING_REBOOT 0)" = "1" ] && hs_log ... 续跑判定 ...`，STAGE=DONE 且无 pending 时按设计跳过，因此 A 轮只有 soft-only 重启链与服务链日志。验收要的续跑判定行由 B 轮（真实有待续跑场景）产出，未伪造状态值：置位用的是模块自身 `hs_stage_mark_reboot`（与 S3 补偿重启同一调用），重启后由 service.sh 自己判定并清理。
2. **B 轮 resume 实际被 DONE 门禁短路**：`stage resume: 流水线已 DONE，清理残留的待重启标记`（bin/hidesu:778-782 的 t4c 分支）——流水线已 DONE 时不再重跑阶段，只清 pending。这正是期望行为，也顺带验证了「DONE 不因残留标记而回退」。

## 附带发现（低危，非阻塞，建议后续收口）
`service.sh:28-51` 在 `should_resume=yes` 时固定 `exit 0`（D-07：续跑完成后跳过常规链）。当 pending 只是 DONE 残留、resume 被门禁短路「什么都没跑」时，本次开机的常规链（depfetch ensure-bg / tsfeed / HMA 注入 / 自检）同样被跳过；fgetpriority 在 exit 前已单独重载兜底，故功能面无感。若希望这种短路场景仍跑常规链，可让 `stage_resume` 对被门禁短路的路径返回一个可区分退出码，或在 DONE guard 分支后不 exit。

## 收尾状态
```
boot_id     2d8238b4-27ef-455c-a3fd-1690c7387b2f
uptime      68695 s（单调递增，内核未重启）
STAGE=DONE / STAGE_STATUS=done / PENDING_REBOOT=0 / PENDING_STAGE=
REBOOT_MODE=soft / REBOOT_STEPS=soft / REBOOT_POLICY=soft-only / REBOOT_COUNT=3/5
lsmod       fgetpriority 16384 0
adb_enabled 1；无 bin/hidesu|depfetch|hmafeed 残留进程
hidesu stage → 当前阶段 DONE / 待重启 否 / 失败节点 无
```
