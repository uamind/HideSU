# t10 · 重跑 S3 → S4（hmafeed 修复后）+ 设备侧性能复核（device-ops / R5CW41PT04M）

## 结论
S3 收敛并在末尾消费证明链补偿重启 → **一次软重启** → service.sh 自动续跑 **S4 done**。
`STAGE=S4 / STAGE_STATUS=done / next=S5`，scope 196 → **676** 条，`FAILED_AT` 空，boot_id 全程未变（无整机重启）。

## 0) 前置（t5 交班的坑，先堵）
从 `dist/HideSU-3.0.2.zip`（sha256 `156fc4b9…`，192,057 B）取 4 个文件推设备，推到模块目录后 md5 与 zip 内一致：

| 文件 | 大小 | md5（本地=设备） |
|---|---|---|
| bin/hmafeed | 49,369 | c5c3a48aa493f67be1f4aec463bff85f |
| bin/depfetch | 51,436 | b6998f1919f5fdb8690dafbb6c910ac9 |
| deps/catalog.tsv | 4,401 | 412aedd45482a1ccc5b671c67ede4cde |
| config/default.conf | 3,625 | 8e9a9dd283cce745fe6d88c45207ad4c |

· catalog 结构核对：15 行 = 4 行注释(NF=1) + 8 行旧 9 列 + 3 行 NF=10（1 行表头格式说明 + 2 行 optional）；第 10 列等于 optional 的数据行恰为 **pathmask、hybrid-mount 两行**。
  （`grep -c optional` = 3 是因为注释行 `# flags: optional=…` 也命中，不是第三条数据行。）
· `depfetch list`：pathmask → optional，hybrid-mount → ok 6.2.6。
· 门禁实测：`depfetch install pathmask` → `[info] 可选依赖，默认不装: pathmask (config OPTIONAL_DEPS=1 才装)`，rc=0，未发起下载（cache 里只有 t5 隔离的 pathmask.zip.bad-kmi-…）⇒ **t5 的移除不会被 S3 撤销**。

## 1) 设备侧性能复核（toybox awk，非宿主 gawk）
方法：把 bin/hmafeed 的函数段抽到 /data/local/tmp/t10/hmafeed_lib.sh（awk 截断到 case 分派前，只读），source lib.sh 后直接 `time hma_scope_raw`。

| 场景 | config 大小 | hma_scope_raw 三次 | 结论 |
|---|---|---|---|
| 真机配置 | 116,755 B | 0.50 / 0.50 / 0.51 s（user 0.22-0.24s） | 旧实现同口径 **19.63 s** ⇒ **≈39×** |
| 合成 700KB（1200 条） | 701,391 B | 2.45 / 2.44 / 2.54 s | 6× 体积对应 ~4.9× 耗时 ⇒ **仍是近线性**，二次项已消除 |

热路径已被 t12 缓存吸收：`hma_scope_has` 首次 0.53 s（含 warm），**第二次 0.00 s**（进程内缓存命中）。
真机本轮实际 config 只长到 400,785 B（676 条 ≈ 600 B/条），对应 raw ≈1.3 s，且每轮只跑常数次。

## 2) S3 实跑（11:24:18 → 11:28:15）
```
11:24:19 [install:hma-oss-zygisk] 已就位 (oss-177)
11:24:20 [reboot]  Zygisk 已生效，无需额外重启
11:24:20 [launch]  配置已就绪：/data/misc/hide_my_applist_ggfraepcwzvmyytx
11:24:22 [blacklist] 完成：本次注入 0 条，黑名单现有 4 条
11:27:59 [scope]   完成：scope 新增 480 条，已在 196 条，失败 0 条   <-- 3m37s 完成 480 条 ≈0.45s/条
11:28:12 [persist] 完成：注入项持久（3s 复查）
11:28:12 [perms]   -rw------- system:system
11:28:14 [reboot]  待重启: 证明链补偿：S2 登记的待重启生效在此真实发生（t4 方案 A）
11:28:15 ===== stage S3 结束: reboot_required (next=S3) =====
11:28:16 重启: 策略 soft-only / 单档等待 60 秒 / 最多重发 2 次（不降级完整重启）
11:28:17 重启: [1/2] soft -> /data/adb/ksu/bin/ksud soft-reboot → soft 已生效 (steps=soft)
```
口径说明：S3 的 stage_last.json 状态字段是 **reboot_required**（设计出口——S3 末尾消费 PENDING_PROOF_REBOOT 并置位补偿重启），
S3 的业务步骤全部 ok（install / reboot-gate / launch / blacklist / scope / persist / perms），流水线随即越过 S3 并在重启后续跑 S4。

对比 t1 的旧实现：480 条用 3m37s（≈0.45 s/条）；旧实现末段 ≈35 s/条 ⇒ **≈70× 提速**（且旧实现越跑越慢）。

## 3) 软重启 + 续跑（boot_id 不变）
```
11:28:17  ksud soft-reboot 下发并生效
11:28:20  post-fs-data: 启动 / 属性层已写入
11:28:39  service: boot_completed (等待 90s)
11:28:39  service: 续跑判定 stage_file=yes resume_cfg=1 should=yes seen=1
11:28:40  service: 检测到待续跑阶段 S4 (重启已完成，boot_id 已变)     <-- 续跑日志
11:28:40  stage resume: 续跑 S4 (重启已完成, boot_id 已变)
11:28:40  ===== stage S4 开始 (dry_run=0) =====
11:28:41    [install:fgetpriority] 已就位 / [load] 官方模块 service.sh 加载成功 / [dmesg] fgetpriority 已加载
11:28:41  ===== stage S4 结束: done (next=S5) =====
11:28:45  service: fgetpriority 重载（resume 分支）-> 加载成功: android13-5.15_arm64_fgetpriority.ko
11:28:45  service: 阶段续跑 S4 -> done (现 STAGE=S4)
```
软重启判定：SERVICE_GEN 1796091178.17431 → 1796095701.29482（变），boot_id 2d8238b4-27ef-455c-a3fd-1690c7387b2f（**未变**）⇒ 只发生 userspace 重启，没有整机重启。

## 4) 验收核对
| 验收项 | 结果 | 证据 |
|---|---|---|
| S3 完成、STAGE ≥ S3（最好 S4 done） | ✅ | hidesu stage --json：current=S4 next=S5 progress=71；stage_last.json：stage=S4 status=done next=S5 steps=[install:fgetpriority ok, load ok, dmesg ok]；S3 记录为 reboot_required（补偿重启设计出口，步骤全 ok） |
| scope ≈676 | ✅ | hmafeed 自报「新增 480 + 已在 196 = 676，失败 0」；独立键计数 675（1 个无点号 key 被过滤式排除）；config 400,785 B |
| 设备侧 hma_scope_raw 计时 | ✅ | 116,755 B → 0.50 s（旧 19.63 s）；700 KB 合成 → 2.45 s；has 二次调用 0.00 s |
| 续跑日志 | ✅ | service: 检测到待续跑阶段 S4 (重启已完成，boot_id 已变) + stage resume: 续跑 S4 + 阶段续跑 S4 -> done |
| boot_id 全程不变 | ✅ | 11:24 起 → 11:32 止均 2d8238b4-27ef-455c-a3fd-1690c7387b2f；adb_enabled=1；adb get-state=device |
| 设备 catalog 10 列含 2 个 optional | ✅ | 第 10 列 optional 恰 2 行（pathmask / hybrid-mount，均 NF=10）；depfetch list 显示 optional；门禁实测拦下 pathmask 重装 |
| 清理 /data/local/tmp 探针 | ✅ | 已删 probe_funcs.sh probe_cpu.sh probe_scope_cost.sh mk_lib.sh hmafeed_lib.sh x.json 与 /data/local/tmp/t10/；**保留** pathmask-backup-20261201.tar.gz、pathmask-state-backup-20261201.tar.gz（该目录本就没有 hidesu-*.zip） |

## 5) 新发现（非阻塞，建议 fix-eng 收口）
**A. scope 变大后，读侧 helper 撞 128KB 单参数上限**
```
/data/adb/modules/hidesu_oneshot/bin/hmafeed[1160]: /system/bin/printf: Argument list too long
完成：注入项持久（黑名单 4 条 / scope 0 条，3s 复查）      <-- 计数被这条打废
```
· 触发点：hma_scope_pkgs / hma_scope_count / hma_detector_in_scope 里把 400KB 的 raw 当成**单个 argv** 传给 /system/bin/printf（printf 格式串加变量），超 MAX_ARG_STRLEN(128KB) 直接失败。
· 影响面：hmafeed status、hma status、hidesu status 的 scope 明细打印（截断/报错）；S3 摘要行与 persist 摘要行的「当前共 N 条」显示为 0。**功能路径不受影响**（注入与 persist 判定走 has() + 进程内缓存，S3/S4 均 done）。
· 建议改法：不要过 argv——直接管道 `hma_scope_raw | grep -o …`，或先落临时文件中转；cmd_status 只打印条数而非全量包名。
（与 t9 备注里对 sed 的 ARG_MAX 担忧同类，只是这次出现在读侧 helper；真机 676 条才显形。）

**B. 700KB 时 raw 2.45 s**：已满足「>3s 才停手」的门槛；实际配置 400KB 只 ~1.3 s。若要追 t9 的 <0.5 s 仍有空间（两 awk 进程 + 全量读），不阻塞。

## 6) 现场参数
```
hidesu stage --json : current=S4 next=S5 progress=71 pending_reboot=0 failed_at= gate=open
                      reboot_count=3 max=5 policy=soft-only temp_root=auto temp_root_active=1
                      last_resume={at:2026-12-01 11:28:42, from:S4, result:done, to:S4}
stage 文件          : STAGE=S4 STAGE_STATUS=done PENDING_PROOF_REBOOT=0 PROOF_REBOOT_AT=1796095692
                      REBOOT_COUNT=3 SERVICE_GEN=1796095701.29482 FG_STATE=loaded
                      PIPELINE_TO=S4 PIPELINE_ON=0（本轮只跑到 S4，S5 未启动）
内核模块            : lsmod fgetpriority 16384 0（S4 已真实加载）
HMA config          : /data/misc/hide_my_applist_ggfraepcwzvmyytx/config.json 400,785 B, JSON ok
boot_id             : 2d8238b4-27ef-455c-a3fd-1690c7387b2f（全程未变）
adb_enabled         : 1
```

## 7) 附件
· artifacts/t10/monitor.log —— 15 s 粒度时间线（boot_id/SERVICE_GEN/stage 字段/进程/scope 行数）
· artifacts/t10/stage-s3-s4.log —— 设备侧本轮 stage run 的 stdout
· artifacts/t10/hidesu-log-s3s4.txt —— hidesu.log 关键片段（11:24-11:28）
· artifacts/t10/probe_timing.sh / probe_count.sh / check_catalog.sh / gen_synthetic.py —— 复现用探针与校验脚本
· artifacts/t10/real-config.json（116,755 B 真机配置快照）/ synthetic-700k.json（701,391 B 压测样本）
