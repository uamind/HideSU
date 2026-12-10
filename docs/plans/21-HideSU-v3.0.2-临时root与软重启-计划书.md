# HideSU v3.0.2 计划书 · 临时 root 支持与全程软重启

| 项 | 值 |
|---|---|
| 文档编号 | 21 |
| 版本 | v3.0.2（versionCode 30200） |
| 起草日期 | 2026-12-01 |
| 收口日期 | 2026-12-01 11:45（文档收口；代码冻结于 11:39:04） |
| 目标设备 | SM-S9180（dm3q / Galaxy S23 Ultra）/ Android 17 / 内核 5.15.197-android13 / 安全补丁 2026-10-05 / bootloader locked=1 |
| Root 形态 | KernelSU ksud 3.3.1 (uapi 5)，SELinux 域 `u:r:ksu:s0`，**临时 root（整机重启即失效）** |
| 前置成果 | v3.0.1 内核级隐藏已验收（Redmi 2510DRK44C / Android 16 / KMI 6.6.77，春秋 4.6.4 异常 4→2） |
| 硬约束 | **① 全程只允许软重启（ksud soft-reboot），不降级整机重启 ② USB 调试永不触碰（模块内 adb_enabled 引用数必须为 0）** |
| 发布件 | `dist/HideSU-3.0.2.zip` · sha256 `5b2488b0be73019c1d9908fc13cba6485554095d17bc94b3999b55827c64c1fd` · 192,752 B · 48 entries（48 项 = 38 文件 + 10 目录） |
| 收口报告 | `docs/19-回归报告-v302.md` |

---

## 1. 目标

把 HideSU 从「持久 root + 可降级重启」改造为「**临时 root 会话内可完成收敛**」，并保证整条阶段流水线 S0→S5 只用软重启推进。

### 1.1 为什么要这么做

临时 root 的生存条件只有一个：**本次内核会话还在**。典型两种形态——

1. `fastboot boot` 临时引导内核（不刷 boot 分区）；
2. 锁定 bootloader 上的运行期注入（本机形态：`flash.locked=1`、`verifiedbootstate=green` 却持有 `u:r:ksu:s0`）。

两者共同点：`svc power reboot` / `reboot -f` / 用户手点重启 = root 直接消失，且模块的 `post-fs-data` 不再以 root 运行，`PENDING_REBOOT` 永远续不上，流水线再无法自愈。

v3.0.1 的重启阶梯是 `ksud soft-reboot → svc power reboot → reboot -f`，对临时 root 是致命设计。v3.0.2 把它收窄为唯一一条路。

### 1.2 不变量（不可协商）

- 任何阶段推进不得触发整机重启；软重启失败只重发，不降级。
- USB 调试全程零触碰（`grep -rn adb_enabled module/ | wc -l` 必须为 0）。
- 收敛后（STAGE=DONE）不得残留 `PENDING_REBOOT`（临时 root 下残留 = 诱导用户误重启）。
- 不删除用户既有模块；对本模块以外的文件只读。

---

## 2. 基线与修复结果（截至 2026-12-01 11:45）

### 2.1 已实现并验证

| 能力 | 证据 |
|---|---|
| `REBOOT_POLICY=soft-only`（默认） | `hidesu mode status` → `soft-only / auto / active=yes / 下发命令 soft:/data/adb/ksu/bin/ksud soft-reboot` |
| 降级链恒为单档 soft | `hs_reboot_ladder` 在 soft-only 下只返回 `soft`；`hs_reboot_plan full` 也被压回 `soft:` |
| 真机软重启不换内核 | 软重启全部为 `ksud soft-reboot`；11-30 两次前后 `boot_id` 均为 `bf72fcd0…`；12-01 自 10:24 基线起恒为 `2d8238b4-27ef-455c-a3fd-1690c7387b2f`，uptime 68511→68695 单调递增 |
| 状态落库 | `REBOOT_MODE=soft` / `REBOOT_STEPS=soft` / `REBOOT_POLICY=soft-only`，无 `full`、无 `>` |
| 流水线靠软重启推进 | S0 → S1 → S2 → S3 → **S4 done → S5 done → DONE**，`REBOOT_COUNT=3/5` |
| 临时 root 收尾 | `service: 临时件清理`（`/data/local/tmp`）、`hs_tidy_tmp` 只清 `hidesu-*`/`hs-v*`/`hidsu-*` |
| 临时 root 模式命令 | `hidesu mode temp|persist|auto`，`temp` 强制把策略写回 `soft-only` |
| 收敛守卫 | `service.sh` 中 `STAGE=DONE && PENDING_REBOOT=1` → 清标记并告警 |
| 全链收敛 | `hidesu stage --json` → current=DONE / progress=100 / pending_reboot=0 / failed_at=""；`deps=on (10/10)` |
| HMA scope 性能 | 116 KB 单次 raw 19.63 s → **0.50 s**；700 KB 合成 2.45 s（近线性）；注入 0.45 s/条 |
| 自检 | `hidesu check` **86/100**（42 通过 / 9 警告 / 10 异常 / 1 跳过，62 项含 8 项固有不计分） |

### 2.2 缺陷与修复台账

| # | 缺陷 | 根因 | 状态 |
|---|---|---|---|
| **P0-1** | 软重启后 `service.sh` 的续跑分支被整块跳过，流水线不自动推进 | `service.sh` 写成 `if ! hs_stage_boot_breaker`：函数语义是 **0=未触发 / 1=已熔断**，取反后正常路径落到 else 并 `exit 0`（静默） | ✅ 已修（`service.sh:37`）。真机 11:28:39「检测到待续跑阶段 S4」→ resume → S4 done；11:37:47 另一轮同样进入续跑分支 |
| B1 | S1 误判「重启后仍无 zygisk 注入」→ 门禁 blocked、流水线卡死 | Zygisk Next 1.5.x 守护进程改名为 `zn-daemon` / `zn-nsdaemon-zygote{,_secondary}` / `zn-zygisk-companion64`，而 `hs_zygisk_live` 只认 `zygiskd`/`zygiskd64` | ✅ 已修（`lib.sh:139-142`，匹配循环 5 个名字）；热补丁实测 `state=live`，S1 `done`、`gate=open` |
| B2 | pathmask 选了错内核变体（`android14-5.15` 装进 `android13-5.15` 内核） | `hs_android_major` 用 `ro.build.version.release=17` 推导，再按「不高于设备 Android 的最高变体」回退 | ✅ 已修（`depfetch:118-140` 优先解析 `uname -r` 的 `-androidNN`） |
| H1 | `hmafeed scope` 每条约 O(n²)/O(n) 全文件重扫，700 KB 单次约 10 分钟 | `S = S $0` 与 `O = O C` 两处平方级拼接 | ✅ 已修（线性化 + 字符数组）：116 KB 19.63 s → 0.50 s，700 KB 2.45 s |
| H2 | t9 的 scope 缓存是死代码，每条包名仍重解析 | `_r=$(hma_scope_raw_cached)` 命令替换必然 fork，子 shell 里的赋值出栈即丢 | ✅ 已修（父 shell 预热 + `has` 用 `case` 内建）：第二次 `has` 0.00 s |
| H3 | scope 涨到 400 KB 后读侧 helper 报 `Argument list too long` | 把整份 raw 当**单个 argv** 传给 `/system/bin/printf`，超 `MAX_ARG_STRLEN` 128 KB | ✅ 已修（中转文件 + `grep` 读文件）：设备侧 675 条、E2BIG 计数 0 |
| **P0-2** | `hybrid-mount`（metamodule）装完后 `ksud module install` 被拒：`Error: Metamodule installation blocked` | `metamodule=1` | ✅ 已收敛：catalog 第 10 列标 `optional`，`OPTIONAL_DEPS=0` 默认不装（阶段 B1/B3） |
| P1-1 | `pathmask` 错 KMI 包已在位（`android14-5.15`） | .ko vermagic 不匹配（`5.15.202-dirty` vs `5.15.197-android13`） | ✅ 已移除（t5）：含运行态目录与缓存隔离，零重启 |
| P1-2 | 11-30 16:33–16:36 设备自行整机重启，root 丢失 | 未归因；metamodule 与错 KMI .ko 叠加是高度可疑项 | ✅ 12-01 10:08 原地恢复（`boot_id` 未变、uptime 63362 s、未重启） |
| P2-1 | 软重启只验证到 S2，S3/S4/S5 未在临时 root 形态下跑过 | 覆盖不足 | ✅ S2→S5 已全程跑通（含 S3 补偿重启），`STAGE=DONE` |

### 2.3 收口时的流水线状态（设备实录）

```
STAGE=DONE        STAGE_STATUS=done      progress=100
PENDING_REBOOT=0  PENDING_STAGE=         FAILED_AT=
REBOOT_COUNT=3/5  REBOOT_POLICY=soft-only  REBOOT_MODE=soft  REBOOT_STEPS=soft
S2_KEYBOX=partial  S2_PARTIAL=1  KMI=android13-5.15  ZYGISK_GATE=open
L_DEPS=on (10/10)  L_SUSFS=unavailable  L_SELHARDEN=unavailable
L_MOUNT=on  L_PROP=on  L_APP=on  L_INTEGRITY=on  L_HMA=完成
MISSING=（空）     score=86
boot_id 2d8238b4-27ef-455c-a3fd-1690c7387b2f（12-01 五次采样均为此值）
```

> 进入本轮时的基线是 `STAGE=S2 / STAGE_STATUS=partial / progress=42`（10:24、10:55 两次快照），收口时为 DONE。

---

## 3. 工作分解（WBS）

### 阶段 A · 定位并修复自动续跑（P0，阻断发布）

| ID | 任务 | 范围 | 验收 | 状态 |
|---|---|---|---|---|
| A1 | 用诊断行复现「续跑被跳过」 | 热推 `service.sh` → `ksud soft-reboot` → 读 `logs/hidesu.log` | 日志出现 `service: 续跑判定 stage_file=yes resume_cfg=1 should=yes seen=1` | ✅ 完成（12-01 10:11） |
| A2 | 按实测值定位根因 | 四种可能：`HS_STAGE` 路径为空 / `STAGE_RESUME≠1` / `should_resume=false` / 熔断早退 | **根因：`if ! hs_stage_boot_breaker` 把「0=未触发」取反 → 正常情况走 else 静默 exit** | ✅ 完成（12-01 10:12） |
| A3 | 修复并回归 | 改 `service.sh`（去掉取反） | 11:28:39 续跑 S4 done；11:37:47 第二轮同样进入分支 | ✅ 完成（12-01 11:28 / 11:37） |

### 阶段 B · 依赖策略收敛（P0，风险闸）

| ID | 任务 | 范围 | 验收 | 状态 |
|---|---|---|---|---|
| B1 | `hybrid-mount` 降为可选 | `deps/catalog.tsv` 第 10 列 `optional`；`depfetch` 默认跳过 | 默认不装；`ksud module install` 不再被拒 | ✅ 完成（t4） |
| B2 | `pathmask` 降为可选 | 同上 | 默认不再安装错 KMI 的 .ko | ✅ 完成（t4） |
| B3 | 显式开关 | `config/default.conf` 增 `OPTIONAL_DEPS=0` | 置 1 时两者仍可装（门禁放行） | ✅ 完成（t4） |
| B4 | 清理在位错包 | 移除设备上的 `pathmask`（`android14-5.15`） | `lsmod` 无 pathmask；缓存隔离；其它 13 模块未动 | ✅ 完成（t5，零重启） |

### 阶段 C · 全链软重启回归（P1）

| ID | 任务 | 范围 | 验收 | 状态 |
|---|---|---|---|---|
| C1 | S2→S5 断点续跑 | `hidesu stage run --from S2` → S3 → 补偿软重启 → S4 → S5 | `STAGE=DONE`、`progress=100`、`MISSING=[]` | ✅ 完成（S3 11:24–11:28、S4 11:28、S5 11:33–11:34）。`S2_KEYBOX` 仍 partial 属密钥面独立工作，不阻断 DONE |
| C2 | boot_id 恒定断言 | 每次软重启前后取值 | 全程 `2d8238b4…` 不变；uptime 单调递增 | ✅ 完成（11:35:33 / 11:35:51 / 11:36:40 / 11:38:20 / 11:38:37 五次采样） |
| C3 | 收敛后无残留 | 读 `state/stage` | `PENDING_REBOOT=0`、`REBOOT_STEPS` 只含 `soft`、`MISSING` 空 | ✅ 完成（证据：artifacts/t2/monitor.log:2、artifacts/t10/_stage.snap:19） |
| C4 | 自检评分 | `hidesu check` | 记录基线（本机无 SUSFS，预期 75–85） | ✅ 完成：**86/100**（略高于预期上限，属健康度口径） |

### 阶段 D · 交付与收口（P1）

| ID | 任务 | 范围 | 验收 | 状态 |
|---|---|---|---|---|
| D1 | 重建发布包 | `./build.sh` | 48 entries，sha256 固定并记录 | ✅ 完成（t15）：`5b2488b0…c1fd` / 192,752 B / 48 entries；源码时间点 `bin/hmafeed` 11:39:04（50,940 B，sha `b5d5fef3…`）；两次构建同哈希 |
| D2 | 文档更新 | doc21 增补 P0/B1/B2/hmafeed/OPTIONAL_DEPS；doc18 §5/§9.3；doc15 §2/§9 | 文档与实现一致 | ✅ 完成（t7） |
| D3 | 回归脚本入库 | `.probe/softonly-test.sh` → `tools/regression/` | 可一条命令复跑（15 项） | ✅ 完成（t6）：`tools/regression/softonly-test.sh` 755；`.probe` 保留 3 行转发壳 |
| D4 | 回归报告 | `docs/19-回归报告-v302.md` | 时间线 / boot_id / 性能 / 发布件 / 遗留齐全 | ✅ 完成（t7） |

---

## 4. 执行顺序

```
A1 → A2 → A3 ─┐
              ├→ C1 → C2 → C3 → C4 → D1 → D3 → D2 → D4
B1 → B2 → B3 ─┘
         ↑
        B4（可与 A 并行）
```

实际路径：A1→A2→A3 与 B1→B2→B3 并行；C1 首跑在 S3 撞上 `hmafeed` 性能缺陷（10:14–10:52 只注入 196/676 条）被安全停止 → 修复 H1/H2/H3 → 11:24 重跑 S3 并完成后自动续跑 S4 → 11:33 跑 S5 → D1→D3→D2/D4 收口。时间盒建议（A 40 min / B 30 min / C 40 min / D 20 min）中，C 段因性能修复超出，属一次性成本。

---

## 5. 验收口径（可直接复制执行）

```bash
# 0. 基线
adb -s R5CW41PT04M shell cat /proc/sys/kernel/random/boot_id

# 1. 自动续跑（A 段验收）
su -c hidesu stage run --from S1 --to S2        # 触发一次软重启
sleep 60
su -c "grep -E \"续跑判定|检测到待续跑阶段\" /data/adb/hidesu/logs/hidesu.log | tail -5"

# 2. 全程软重启（C2）
adb -s R5CW41PT04M shell cat /proc/sys/kernel/random/boot_id   # 必须与第 0 步一致
su -c "grep -E \"^REBOOT_(MODE|STEPS|POLICY)\" /data/adb/hidesu/state/stage"
#   期望：REBOOT_MODE=soft  REBOOT_STEPS=soft  REBOOT_POLICY=soft-only

# 3. 收敛（C1/C3）
su -c hidesu stage
su -c hidesu check

# 4. 不变量（每次提交前）
grep -rn adb_enabled module/ | wc -l            # 必须为 0
```

**通过判据**：`STAGE=DONE` + `PENDING_REBOOT` 清空 + `REBOOT_STEPS` 不含 `>` + `boot_id` 全程不变 + `adb_enabled` 引用为 0。

**收口实测**：五条判据全部成立（`STAGE=DONE / PENDING_REBOOT=0 / REBOOT_STEPS=soft / boot_id 五次采样同值 / adb_enabled 引用 0`），详见 `docs/19-回归报告-v302.md`。

---

## 6. 风险登记册（含收口结果）

| 风险 | 概率 | 影响 | 对策 | 收口结果 |
|---|---|---|---|---|
| metamodule 在位导致无法安装新包 | 高 | 高 | B1 降为可选；临时绕过：`rm -rf /data/adb/metamodule` 或重启清 pending | ✅ 已缓解：`OPTIONAL_DEPS=0` 默认不装；设备上 hybrid_mount 保留但策略默认跳过 |
| 错 KMI 的 .ko 触发内核异常 | 中 | 高（可致整机重启 → 丢 root） | B2/B4：默认不装 + 清在位包；装载前用 `modinfo`/vermagic 断言 | ✅ 已处置：错包移除并隔离缓存；removal 前确认从未加载（`lsmod` / mountinfo 均空） |
| 临时 root 再次丢失 | 中 | 高 | 每次软重启前记录 boot_id；丢 root 后走原地恢复 | ✅ 12-01 10:08 原地恢复验证可行；本轮后续 boot_id 未变 |
| 自动续跑修复引入新分支 | 中 | 中 | 改完先 `sh -n` + 离线 `softonly-test.sh` + 真机一次软重启 | ✅ 15 项离线全绿 + 真机两轮续跑实证 |
| 无 SUSFS 设备评分偏低被误判为失败 | 高 | 低 | 文档写明：本机预期 75–85，SUSFS 相关项为 warn/固有 | ✅ 86/100，按健康度参考、非验收门槛 |
| 续跑分支 exit 0 跳过常规链 | 中 | 低 | D-07 记为设计债；`fgetpriority` 在 exit 前单独重载兜底 | ⚠️ 保留（非阻断），见 §9 ① |

---

## 7. 交付物

| 类型 | 路径 |
|---|---|
| 发布包 | `dist/HideSU-3.0.2.zip`（sha256 `5b2488b0be73019c1d9908fc13cba6485554095d17bc94b3999b55827c64c1fd`，192,752 B，48 entries） |
| 设计说明 | `docs/21-临时root与软重启策略.md` |
| 计划书 | 本文档 |
| 依赖说明 | `docs/18-模块完整工作流程.md` §5 / §9.3、`docs/15-新机一键部署手册.md` §2 |
| 回归报告 | `docs/19-回归报告-v302.md` |
| 回归脚本 | `tools/regression/softonly-test.sh`（`.probe/softonly-test.sh` 为转发壳） |
| 证据 | `/data/adb/hidesu/logs/{hidesu.log,deps.log}`、`state/stage`、`artifacts/t1…t16/` |

---

## 8. 决策记录（原「待决策」）

1. **`hybrid-mount` / `pathmask` 是否默认不装** → 已定：**默认不装**（`OPTIONAL_DEPS=0`），catalog 第 10 列 `optional` 实现，B1–B4 全部落地。
2. **P0-1 若 30 分钟内无法定位是否接受降级方案** → 10:12 即定位（条件取反），未启用「人工 `stage run`」降级方案。
3. **临时 root 形态下是否仍要求 62 项自检 90+** → 已定：**不要求**。评分改为「可改善项健康度」，8 项固有项（su 路径 / 数据目录 / system overlay / kallsyms / `u:r:ksu:s0` 等）单独标注、不计分；本轮 86/100 作为参考值记录。

---

## 9. 已知限制（非阻断）

### 9.1 D-07：续跑分支 `exit 0` 会跳过本次开机的常规链

`service.sh` 在 `should_resume=yes` 且续跑完成后固定 `exit 0`，本次开机的 `depfetch ensure-bg` / tsfeed / HMA 注入 / 自检 被一并跳过。当 pending 只是 DONE 残留、resume 被 `stage resume` 的 DONE 门禁短路（**什么都没跑**）时，同样会跳过（11:37:47 真机实例）。

- 影响面：功能面无感 —— `fgetpriority` 在 exit 前已单独重载兜底（`service: fgetpriority 重载（resume 分支）-> 加载成功`），隐藏层不依赖本次常规链；
- 若要修：让 `stage_resume` 对被门禁短路的路径返回可区分退出码，或在 DONE guard 分支后不 exit；
- 归为**可接受设计债**，不阻断发布。

### 9.2 `hma_json_ok` 的 awk 仍是行级累加

`hma_json_ok` 里的 `S = S $0` 仍是「每行重拼已读全文」，对**多行** JSON 是二次风险。HMA 真机落盘是单行紧凑格式，不触发；`hma_scope_raw` 已线性化，两者不要混为一谈。

### 9.3 hmafeed 中转文件在 `SIGKILL` 下会残留

`HMA_SCOPE_FILE` = `$HS_STATE/hma_scope.raw.<pid>`（不可写时退 `${TMPDIR:-/data/local/tmp}`），正常靠 `trap EXIT` 清理。若进程被 `SIGKILL`（例如人工 kill 跑飞链），trap 不执行，会留下 ~400 KB 文件；若走 tmp 回退分支又恰好被杀，还会撞上自检 R08「临时目录残留」。排查时确认无同名活进程后直接删即可。

---

## 10. 密钥面结论（S2_KEYBOX）

- 设备现状：`S2_KEYBOX=partial` / `S2_PARTIAL=1`，`S2_PARTIAL_REASON=软件 keybox（未命中 sha256 白名单）`；TEESimulator 在 S2 按设计 `skip`。
- 为什么不阻断：S3/S4/S5 都不触碰 keybox，S2 按 F2「partial 不中断」继续，流水线据此跑到 DONE。
- 转 `ok` 的路径（**独立工作**）：`hidesu keybox adopt` 装入白名单内的真 keybox → 重跑 `hidesu stage run --from S2` 的 keybox 门禁。不影响隐藏 root 主体。
- `susfs=unavailable` / `L_SELHARDEN=unavailable`：本机内核未带 SUSFS，apply 按降级路径记录（`[warn] SUSFS 不可用：路径遮蔽降级` / `selharden: 跳过`），**不是失败**；评分中相关项按固有 / 降级口径。
- 隐藏面证据边界：本轮以 `hidesu check 86/100`、HMA scope 675 条（注入计数 676）、`V02/H01 OK` 为证；**未做春秋 4.6.4 面板复测**（不在本轮任务范围）。

---

## 11. 附录 · 证据索引

| 时间（CST） | 事件 |
|---|---|
| 11-30 16:19:53 | v3.0.2 首次安装完成（KernelSU 3.3.1） |
| 11-30 16:20:44 | 常规链跑通：`depfetch ensure-bg` / fgetpriority 加载 / 自检 77 分 |
| 11-30 16:21:39 | 软重启 #1（`REBOOT_STEPS=soft`），boot_id `bf72fcd0…` 不变 |
| 11-30 16:29:08 | S1 因 zygisk 误判失败 → gate blocked（B1 缺陷首次暴露） |
| 11-30 16:31:24 | 修复后 S1 `done`、gate `open` |
| 11-30 16:31:37 | 软重启 #2（S2 需要 keybox 复核） |
| 11-30 16:33–16:36 | 设备自行整机重启，root 丢失（boot_id → `2d8238b4…`） |
| 12-01 10:08 | root 原地恢复（未重启，uptime 63362 s，boot_id 未变） |
| 12-01 10:11 / 10:13 | 两轮软重启复现 P0-1：日志停在「续跑判定 … should=yes seen=1」之后无输出 |
| 12-01 10:12 | 定位 P0-1 根因（`if ! hs_stage_boot_breaker` 取反）并修复 |
| 12-01 10:14–10:52 | S3 首跑撞 `hmafeed` 性能缺陷：只注入 196/676 条，按 PID 安全停止（t1） |
| 12-01 10:55 | 错 KMI 的 pathmask 移除（t5），零重启 |
| 12-01 11:24–11:28 | S3 重跑完成：scope 新增 480 + 已在 196 = **676**；`[persist]` / `[perms]` / 补偿重启下发 |
| 12-01 11:28:17 | 软重启生效（`steps=soft`），`SERVICE_GEN` 变、boot_id 不变 |
| 12-01 11:28:39–11:28:45 | resume S4 → done（P0-1 修复真机生效） |
| 12-01 11:33:42–11:34:11 | S4 幂等复核 → S5 apply + check：`deps=on (10/10)`、`评分 86/100`、`STAGE=DONE` |
| 12-01 11:35:33–11:36:40 | 普通软重启（A 轮）：boot_id 同值、uptime 68578（t3） |
| 12-01 11:37:15–11:38:20 | 真实「有待续跑」软重启（B 轮）：续跑分支进入、DONE 门禁短路、S4 done |
| 12-01 11:39:04 | `module/bin/hmafeed` 定稿（50,940 B，sha256 `b5d5fef3…`） |
| 12-01 11:41:30 | 最终发布件打包：`5b2488b0…c1fd` / 192,752 B / 48 entries |
| 12-01 11:43–11:45 | 设备侧 `bin/hmafeed` 替换复验（t16）：675 条、无 E2BIG、零重启 |
