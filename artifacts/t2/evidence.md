# t2 · S4→S5 收敛到 DONE（device-ops / R5CW41PT04M）

## 结论
`stage run --from S4 --to S5` 一轮跑完：S4 幂等复核 done → S5 apply + selfcheck done → 流水线收口 **STAGE=DONE / STAGE_STATUS=done / progress=100**。
本轮**零重启**（SERVICE_GEN 未变、boot_id 未变），`REBOOT_STEPS=soft`、`PENDING_REBOOT=0`、`MISSING=` 空。

## 1) 执行
```
11:33:26 基线：STAGE=S4 STAGE_STATUS=done next=S5 PENDING_REBOOT=0 REBOOT_COUNT=3/5 S2_KEYBOX=partial MISSING=(空)
11:33:42 启动 su -c "sh /data/adb/modules/hidesu_oneshot/bin/hidesu stage run --from S4 --to S5"（setsid+nohup 脱离 adb，避免断链）
11:33:42 ===== stage S4 开始 → 11:33:43 ===== stage S4 结束: done (next=S5)
11:33:43 ===== stage S5 开始 =====
11:33:43 ===== HideSU apply 开始 =====
11:33:44 [info] 可选依赖，默认不装: pathmask (config OPTIONAL_DEPS=1 才装)     <-- t4 门禁在 S5 apply 里再次生效
11:33:44 [warn] SUSFS 不可用：路径遮蔽降级（需内核支持）
11:33:44 [warn] selharden: SUSFS 不可用，跳过
11:33:44 [info] 挂载层: Zygisk-Next 已就绪（Zygisk-Assistant 未启用，规避挂载间隙）
11:33:45 [info] 属性层: 成功 10 项 / 失败 0 项
11:33:45 [info] 完整性层: TrickyStore target.txt 写入 / PlayIntegrityFork 已安装
11:33:45 [info] 应用层: HMA 模板已生成
11:33:52 [apply] OK deps=on (10/10) susfs=unavailable mount=on props=on apps=on integrity=on policy=soft-only
11:34:09 [check] 评分 86/100（root 视角）
11:34:11 ===== stage S5 结束: done (next=DONE) =====
11:34:11 阶段流水线结束: 当前 DONE / 下一阶段 DONE / 重启已用 3/5
```

## 2) 验收核对
| 验收项 | 结果 | 证据 |
|---|---|---|
| state/stage 里 STAGE=DONE | ✅ | stage 文件 `STAGE=DONE` `STAGE_STATUS=done` `LAST_TS=1796096051`；`hidesu stage --json` → `{"current":"DONE","next":"DONE","progress":100,...}`；`hidesu stage` 文本 → 「当前阶段: DONE 下一阶段: DONE / 待重启: 否 / 失败节点: 无」 |
| MISSING 为空 | ✅ | stage 文件 `MISSING=`（空）；`stage_last.json` `"missing":[]`；state 目录无 missing 登记文件 |
| PENDING_REBOOT 已清空 | ✅ | `PENDING_REBOOT=0`、`PENDING_STAGE=`（空）、`PENDING_BOOT=`（空）、`PENDING_PROOF_REBOOT=0`（PROOF_REBOOT_AT=1796095692 为 t10 已消费记录） |
| REBOOT_STEPS 只含 soft | ✅ | `REBOOT_STEPS=soft`、`REBOOT_MODE=soft`、`REBOOT_POLICY=soft-only`；`REBOOT_COUNT=3/5`（全部为 ksud soft-reboot，本轮没有新增） |
| S2_KEYBOX=ok（或说明为何仍 pending） | ⚠️ 说明 | 仍为 `S2_KEYBOX=partial` / `S2_PARTIAL=1`，`S2_PARTIAL_REASON=软件 keybox（未命中 sha256 白名单）`。这是**密钥面**结论：S2 的 keybox 校验要求 sha256 命中白名单，当前设备上是软件 keybox，未安装 TEESim（S2 步骤已 `skip`），S3/S4/S5 都不触碰 keybox，所以状态不会因流水线推进而变 ok。要转 ok 需 `hidesu keybox adopt`（白名单内的真 keybox）后重跑 S2 门禁——属独立密钥面的工作，不在 S4→S5 范围。S2 已按 F2「partial 不中断」继续，流水线据此跑到 DONE。 |
| 每轮软重启后 boot_id 未变 | ✅ | 本轮 11:33:26 → 11:34:42 采集 boot_id 均 `2d8238b4-27ef-455c-a3fd-1690c7387b2f`；`SERVICE_GEN=1796095701.29482` 未变 ⇒ 本轮连一次软重启都没发生（S4→S5 不需要重启）；`adb_enabled=1`、`adb get-state=device` |
| 全程只用软重启 | ✅ | 策略 soft-only，未发任何 reboot 类命令；历史 3 次重启全部为 `ksud soft-reboot`（REBOOT_STEPS=soft）；boot_id 自 t10 基线以来始终未变 |

## 3) 收口后的设备状态
```
hidesu stage --json : {"current":"DONE","next":"DONE","progress":100,"pending_reboot":0,"pending_stage":"",
                      "failed_at":"","gate":"open","kmi":"android13-5.15","reboot_count":3,"max_reboots":5,
                      "reboot_policy":"soft-only","temp_root":"auto","temp_root_active":1,
                      "last_resume":{"at":"2026-12-01 11:28:42","from":"S4","result":"done","to":"S4"}}
stage_last.json     : stage=S5 status=done next=DONE missing=[]
                      steps: apply ok（deps=on (10/10) susfs=unavailable mount=on props=on apps=on integrity=on policy=soft-only）
                             check ok（评分 86/100，root 视角）
state.conf          : APPLIED=1 / L_DEPS=on (10/10) / L_SUSFS=unavailable / L_SELHARDEN=unavailable /
                      L_MOUNT=on / L_PROP=on / L_APP=on / L_INTEGRITY=on / L_HMA=完成 /
                      REBOOT_POLICY=soft-only / TEMP_ROOT=auto / APPLIED_TS=1796096049
score               : 86
boot_id             : 2d8238b4-27ef-455c-a3fd-1690c7387b2f（全程未变）
进程                 : 无 bin/hidesu|depfetch|hmafeed 残留
```

## 4) 备注（非阻塞）
· `state/reboot_required` 是一个 0 字节遗留标记（mtime 2026-11-30 16:25，早于本任务）；`module/bin` 里没有任何代码读这个**文件**（`reboot_required` 只作为阶段状态值出现）。可留可清，不影响 DONE 判定。
· `susfs=unavailable` / `L_SELHARDEN=unavailable` 属内核能力面（本机内核未带 SUSFS），apply 已按降级路径记录，不是失败；`deps=on (10/10)` 里可选依赖按「默认不装」计入。
· t10 报过的读侧 helper 128KB argv 上限问题（`hmafeed status` / `hma_scope_count` 显示 0）仍在，属代码侧待收口，不影响本任务的 DONE 判定。

## 5) 附件
· artifacts/t2/monitor.log —— 10 s 粒度时间线（boot_id/SERVICE_GEN/stage 字段/进程/日志尾）
· artifacts/t2/monitor.sh —— 复现脚本
