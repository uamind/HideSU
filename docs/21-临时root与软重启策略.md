# 临时 root 支持 + 全程软重启策略（v3.0.2）

| 项 | 值 |
|---|---|
| 生效版本 | v3.0.2（versionCode 30200） |
| 前置 | 内核级隐藏已落地（v3.0.1：SUSFS 路径遮蔽 + 挂载/属性/应用可见性/完整性五层） |
| 新增约束 | **整条流水线只允许软重启（ksud soft-reboot），不降级到整机重启** |
| 真机基线 | SM-S9180 / Android 17 用户态 / 内核 `5.15.197-android13-8-34343818-abS9180ZHU8GZIF` / KernelSU ksud 3.3.1（uapi 5） |

---

## 1. 为什么必须软重启

「临时 root」的生存条件只有一个：**本次内核会话还在**。典型形态两种——

1. `fastboot boot ksu_boot.img` 临时引导内核（不刷 boot 分区，重启即回原厂内核）；
2. 管理器里临时提权，root 只活当前 userspace。

两者的共同点：**`svc power reboot` / `reboot -f` / 用户手动重启 = root 直接消失**。
而隐藏流水线 S0→S5 需要多次「重启后续跑」，一旦中途走完整重启：

- 用户被踢回未 root 状态；
- 模块的 `post-fs-data` / `service.sh` 再也不会以 root 身份跑，`PENDING_REBOOT` 永远续不上；
- 模块显示「安装未完成」，且没有自愈路径。

所以 v3.0.2 把「重启」收窄成唯一一条路：`ksud soft-reboot`（只重启 userspace，内核与 KSU 会话保留）。

### 1.1 软重启为什么能推进流水线

`ksud soft-reboot` 走 init 重启，会重新经历 `post-fs-data` → `service` → `boot_completed`，模块脚本因此能重跑并读回 `/data/adb/hidesu/state/stage` 里的待重启标记。

判定「软重启是否发生」看三元组 `sys.boot_completed | zygote pid | boot_id` 任一变化——**`boot_id` 不变恰恰是软重启的证据**（内核没重启），整机重启会让 `boot_id` 换新。

---

## 2. 实现

### 2.1 重启策略 REBOOT_POLICY

| 取值 | 行为 | 适用 |
|---|---|---|
| `soft-only`（默认） | 只发 `ksud soft-reboot`；下发失败或 60s 未生效 → **重发同一档**（默认 2 次），仍失败则写失败节点并保留待重启标记，等人工处理 | 临时 root（推荐所有场景） |
| `ladder` | 旧行为：`soft` → `full`（`svc power reboot`）→ `force`（`reboot -f`） | 确认持久刷入内核、不怕整机重启 |

代码位置 `module/bin/lib.sh`：

- `hs_reboot_policy()`：读 `HS_REBOOT_POLICY` 环境 → `config.conf` → 默认 `soft-only`；
- `hs_reboot_ladder()`：soft-only 下恒返回 `soft`；
- `hs_reboot_plan()`：soft-only 下**永远不会**输出 `full:` / `force:`（`full` 请求也被压回 soft）；
- `hs_reboot()`：独立分支，只循环 `ksud soft-reboot`，绝不调用 `svc power reboot` / `reboot -f`；
- `hidesu reboot`：soft-only 下一律改成软重启。

### 2.2 临时 root 模式 TEMP_ROOT

| 取值 | 含义 |
|---|---|
| `auto`（默认） | 不声明；按 soft-only 安全策略执行（对临时/持久 root 都成立） |
| `on` | 显式声明「本轮 root 重启即失效」：只走软重启；收敛（STAGE=DONE）后若仍残留 `PENDING_REBOOT` 会被强制清除 |
| `off` | 声明持久 root；是否降级仍由 `REBOOT_POLICY` 决定 |

```bash
su -c hidesu mode            # 查看：策略 / 临时 root / 实际下发命令 / 重试次数
su -c hidesu mode temp       # 临时 root：TEMP_ROOT=on + REBOOT_POLICY=soft-only
su -c hidesu mode persist    # 持久 root：TEMP_ROOT=off + REBOOT_POLICY=ladder
su -c hidesu mode auto       # 回到默认（soft-only 安全策略）
```

### 2.3 临时 root 的收尾面

1. `hs_tidy_tmp()`：只清本模块自己在 `/data/local/tmp` 留下的件（`hidesu-*` / `hs-v*` / `hidsu-*`），在 `hidesu apply` 收尾与 `service.sh` 开机各跑一次；
2. 收敛守卫：`service.sh` 发现 `STAGE=DONE` 但 `PENDING_REBOOT=1`（临时 root 下这是危险状态，用户一点整机重启就丢 root）→ 立即清除并写 warn 日志。

### 2.4 新增状态字段

`hidesu stage --json` 多三个字段：

```json
{"reboot_policy":"soft-only","temp_root":"auto","temp_root_active":1}
```

`hidesu stage`（人读）多两行：`重启策略` / `临时 root`。

---

## 3. 真机缺陷与修复（v3.0.2 收敛实录）

下面五条都是「代码写完、离线通过、真机跑不通」的缺陷，全部已修复并在 SM-S9180 上复验。时间线与原始证据见 `docs/19-回归报告-v302.md` 与 `artifacts/t1…t16/`。

### 3.1 P0：软重启后永不续跑（条件判断取反）

**症状**：软重启后 `PENDING_REBOOT=1` 一直挂着，流水线不再前进。日志停在诊断行之后**再无任何输出**：

```
[info] service: 续跑判定 stage_file=yes resume_cfg=1 should=yes seen=1
```

（`seen=1` = `PENDING_BOOT` 与本次开机戳不同，即「重启确实发生过」——续跑条件本身是成立的。）

**根因**：`module/service.sh` 把熔断函数的返回值取反了。`hs_stage_boot_breaker()` 的语义是 **0 = 未触发 / 1 = 已熔断**，而代码写成：

```bash
if ! hs_stage_boot_breaker; then     # ← 错：正常情况返回 0，被 ! 取反成假
```

于是「未熔断」这条正常路径直接落到 else（本意是「已熔断，本次不续跑」）并 `exit 0`，续跑分支永远进不去；`exit 0` 是成功码，外部也看不到失败。真机 10:11、10:13 两轮软重启均复现同一现象。

**修复**（`module/service.sh:37`，去掉取反）：

```bash
if hs_stage_boot_breaker; then
  hs_log info "service: 检测到待续跑阶段 $_sr_st (重启已完成，boot_id 已变)"
  sh "$MODDIR/bin/hidesu" stage resume --auto --quiet $_sr_cont >> "$HS_BASE/logs/stage.log" 2>&1
  _fg_r=$(sh "$MODDIR/bin/fgprio" load 2>&1 | tail -1)
  hs_log info "service: fgetpriority 重载（resume 分支）-> ${_fg_r:-skip}"
  hs_log info "service: 阶段续跑 $(hs_stage_get LAST_RESUME_FROM -) -> $(hs_stage_get LAST_RESUME_RESULT -) ..."
  exit 0
else
  hs_log warn "service: 开机间隔熔断，本次不续跑 (FAILED_AT=$(hs_stage_get FAILED_AT -))"
  exit 0
fi
```

**真机验证**（boot_id 全程未变）：

```
11:28:17  重启: [1/2] soft -> /data/adb/ksu/bin/ksud soft-reboot → soft 已生效 (steps=soft)
11:28:39  service: 续跑判定 stage_file=yes resume_cfg=1 should=yes seen=1
11:28:40  service: 检测到待续跑阶段 S4 (重启已完成，boot_id 已变)
11:28:40  stage resume: 续跑 S4 (重启已完成, boot_id 已变)
11:28:41  ===== stage S4 结束: done (next=S5) =====
11:28:45  service: 阶段续跑 S4 -> done (现 STAGE=S4)
```

另一轮（11:37:47）在 `STAGE=DONE` 且残留 pending 时进入同一分支，被 `stage resume` 的 DONE 门禁短路并清标记：这证明「DONE 不会因残留标记回退」，同时暴露了 D-07（见 §5 与计划书「已知限制」）。

### 3.2 B1：Zygisk Next 1.5.x 改名 → S1 误熔断

**症状**：S1 报「重启后仍无 zygisk 注入」→ `ZYGISK_GATE=blocked`、`FAILED_AT=S1`，后续所有 zygisk 类安装直接返回 3，流水线卡死。

**根因**：Zygisk Next 1.5.x 把守护进程改名，而 `hs_zygisk_live()` 只认旧名 `zygiskd` / `zygiskd64`。改名后进程存在但匹配不到，于是把「已注入」误判成 `module_only`。

真机实测到的进程名：`zn-daemon` / `zn-nsdaemon-zygote` / `zn-nsdaemon-zygote_secondary` / `zn-zygisk-companion64`。

**修复**（`module/bin/lib.sh:139-142`）：进程名循环扩到 5 个（`zygiskd` `zygiskd64` `zn-daemon` `zn-nsdaemon-zygote` `zn-nsdaemon-zygote_secondary`），并在注释里登记 `zn-zygisk-companion64`。热补丁后实测 `state=live` → S1 `done` → `gate=open`。

### 3.3 B2：pathmask 变体按内核标签选，不按 ROM 版本

**症状**：`android14-5.15` 的 pathmask 装进了 `android13-5.15` 内核的设备，`.ko` 加载失败。

**根因**：`hs_android_major()` 用 `ro.build.version.release`（本机 `17`）推导 Android 主版本，再按「不高于设备 Android 的最高变体」回退 → 选中 `android14-5.15`。而设备真实内核是 `5.15.197-android13-…`，错包里的 `.ko` vermagic 是 `5.15.202-dirty`，与内核不匹配。

**修复**（`module/bin/depfetch:118-140`）：`hs_android_major()` 改为**优先解析 `uname -r` 里的 `-androidNN`**（内核串才是权威），解析不到才回退 `ro.build.version.release` → `ro.build.version.sdk`。变体解析顺序保持「精确变体 → 同内核 ABI 且不高于设备 Android 的最高变体 → 同内核最低变体」，**解析不出即失败，绝不刷入错内核的 .ko**。

本机正确结果是 `KMI=android13-5.15`。注意 pathmask 自 v3.0.2 起默认不装（见 §3.5），这套变体逻辑只在 `OPTIONAL_DEPS=1` 时才会真正下载。

### 3.4 hmafeed 性能三连

S3 的 scope 注入是整条流水线最重的一步，真机上连续暴露了三个互不相同的缺陷。

### 3.4.1 两处 O(n²) → 线性化

`hma_scope_raw()` 旧实现（真机 700 KB 单次约 10 分钟，S3 跑 38 分钟只注入 196/676 条）：

```awk
{ S = S $0 "\n" }        # ① 每读一行就把「已读全文」重拼一次
C = substr(S, P, 1)      # ② 每字符一次全长拷贝
O = O C                  # ③ 又把已扫出的文本逐字符重拼一次（单行配置也躲不过，是主因）
```

修复：① 第一个 awk 逐行输出「行内容 + `\001` 哨兵」（合法 JSON 不含裸控制字符），整份文件因此变成**一条记录**，第二个 awk 只做一次 `S = $0`；输出前 `gsub` 把哨兵还原成换行 —— 多行 / CRLF / 无尾换行三种形态逐字节等价；② 扫描只维护 `st` / `en` 下标，最后一次 `substr` 出结果，不在循环里累加字符串；③ 逐字符访问用 `split(S, CA, "")` 的字符数组（toybox 不支持时退化到 256 字节分块缓存）。

### 3.4.2 缓存写在子 shell → 父 shell 预热 + case 内建匹配

`cmd_scope` 里 676 个包 × 每条目两次 `has` 会对同一份配置反复整体解析。t9 加的缓存写成 `_r=$(hma_scope_raw_cached)` —— **命令替换必然 fork 子 shell，赋值出了子 shell 就丢**，于是缓存成了死代码，每条包名仍重解析一遍。

修复：`hma_scope_cache_warm()` 在**父 shell** 里热一次（赋值语句在函数体内执行，只有 RHS 进子 shell），`hma_scope_has()` 用 `case` 内建字符串匹配（紧凑形 `"pkg":{` + 宽松形 `"pkg":  {`），热路径不 fork、不起 grep。实测第二次 `has` 为 `0.00 s`（首次 0.53 s 含 warm）。

### 3.4.3 E2BIG：400 KB raw 不能进 argv

scope 涨到 400 KB 后，读侧 helper 把整份 raw 当成**单个 argv** 传给 `/system/bin/printf`，超过 Android 单参数上限（`MAX_ARG_STRLEN` 128 KB）：

```
/data/adb/modules/hidesu_oneshot/bin/hmafeed[1160]: /system/bin/printf: Argument list too long
完成：注入项持久（黑名单 4 条 / scope 0 条，3s 复查）      <-- 计数被打废
```

修复：warm 时把 raw 直接**重定向**落到中转文件 `HMA_SCOPE_FILE`（`$HS_STATE/hma_scope.raw.<pid>`，不可写时退 `${TMPDIR:-/data/local/tmp}`）；重定向走 fd，不进 argv；helper 一律 `grep … "$HMA_SCOPE_FILE"`（`hma_scope_pkgs` / `hma_scope_count` / `hma_detector_in_scope`）；`hma_scope_wanted` 也从「把整份 pm 列表拼成一个 argv」改成流式管道；进程退出用 `trap … EXIT` 删除中转文件。`hmafeed status` 的「检测器作用域」行改为只打印条数并提示 `hmafeed scope list`（明细仍可单查）。

### 3.4.4 真机数字

| 场景 | 旧实现 | 现在 | 说明 |
|---|---|---|---|
| 真机 config 116,755 B，单次 `hma_scope_raw` | 19.63 s | **0.50 s** | ≈39×，user 0.22–0.24 s |
| 合成 701,391 B（1200 条） | — | **2.45 s** | 6× 体积 ≈ 4.9× 耗时 ⇒ 二次项已消除，近线性 |
| S3 注入 480 条 | 末段 ≈35 s/条 | **3m37s ≈0.45 s/条** | ≈70×，且不再越跑越慢 |
| `hma_scope_has` 第二次调用 | 每条目重解析 | **0.00 s** | 进程内缓存命中 |

E2BIG 复验（t16，设备侧）：`hmafeed status` 正确报 `已在 scope（共 675 条…）`；`Argument list too long` 计数 0；`scope 为空` 计数 0；`scope list` 675 行；`hma_scope_count` 675；退出后 `state` 目录 `hma_scope.raw.*` 残留 0。辅助口径：status 全程 grep 的最大 argv 201 字节，scope list 61 字节（旧版是 400 KB 级）。

> 计数口径：**676** 是注入器自身计数（「新增 480 + 已在 196」）；**675** 是 `hma_scope_pkgs` / `hma_scope_count` / `scope list` 的计数（只统计带点号的包名键，scope 里另有 1 个非包名键不计）。两者不矛盾。
>
> 措辞口径：活代码已无「`printf '%s'` 大变量」（注释除外）——包内 `bin/hmafeed` L746 附近有一条注释仍引用旧形态，它用来解释为何删掉 `raw_cached`，不是可执行代码。

### 3.5 依赖策略收敛：catalog 第 10 列 + OPTIONAL_DEPS

**背景**：hybrid-mount 是 `metamodule=1`，装上后 `ksud module install` 一律被拒（`Error: Metamodule installation blocked`），后续模块无法刷入；pathmask 是 LKM，`.ko` 必须与内核 KMI 精确匹配（§3.3 的错包就是实例）。两者从「必需」降为「可选、默认不装」。

**实现**（三处文件）：

| 文件 | 改动 |
|---|---|
| `module/deps/catalog.tsv` | 第 10 列 `flags`：`pathmask`、`hybrid-mount` 行尾加 `|optional`；其余 8 行保持 9 列（缺列 = 必需） |
| `module/bin/depfetch` | 5 处 catalog 读取点补第 10 个变量；`do_install` 在「已安装跳过」之后、「manual 处理」之前加门禁：`flags` 含 `optional` 且 `OPTIONAL_DEPS`≠1 → 记 info、`return 0`（不下载、不刷入；ensure / install 均视为成功）；`depfetch list` 未装的 optional 行显示 `optional` |
| `module/config/default.conf` | `OPTIONAL_DEPS=0`，注释写清两件的风险 |

**语义要点**：

- **9 / 10 列混用向后兼容**：`read` 取 10 个变量时，9 列老行第 10 个变量为空串 → 按必需依赖处理。把 `|optional` 去掉重跑，pathmask 立即恢复「必需」行为（已回归）。
- **跳过不是失败**：可选依赖被跳过时 `return 0`，`ensure` 汇总仍报 `on (N/N)`，不扣分、不写 `missing`。
- **开关只有 config 一条路**：`OPTIONAL_DEPS=1` 才放行；单装某件也用 `hidesu deps install <id>`，同样受这个门禁约束。
- **日志模板用 ASCII 括号**：`可选依赖，默认不装: $id (config OPTIONAL_DEPS=1 才装)` —— `$id` 后必须紧跟 ASCII 空格 + ASCII 括号。macOS bash 3.2 在 UTF-8 下会把 `"$id（"` 的全角括号前导字节连同变量值一起吞掉（宿主机跑探针时 id 丢失、日志出现非法字节）。

**真机证据**：`depfetch list` → pathmask `optional`、hybrid-mount `ok 6.2.6`（早已安装）；`depfetch install pathmask` → `[info] 可选依赖，默认不装: pathmask (config OPTIONAL_DEPS=1 才装)`、rc=0、未发起下载；S5 的 `deps=on (10/10)` 把跳过的 optional 计入成功；开机服务链同样打印跳过行。设备上错 KMI 的 pathmask 包已移除（含缓存隔离），详见 `artifacts/t5/evidence.md`。

**设备侧注意**：老包（catalog 仍是 9 列）里 pathmask 会被 `depfetch list` 显示成 `missing`，此时不要跑 `deps ensure`（会按必需依赖记缺件）。推新包后即为 `optional`。

---

## 4. 验证

### 4.1 离线（不真机，在 `set -u` 下跑）

```bash
bash tools/regression/softonly-test.sh     # 15 项断言，末行 ALL_PASS
```

正本已入库到 `tools/regression/`（v3.0.2 / D3）；`.probe/softonly-test.sh` 保留为 3 行转发壳，旧文档里的 `bash .probe/softonly-test.sh` 仍然可用。脚本用 `mktemp` 隔离 `HS_BASE/HS_LOG/HS_STATE/HS_CFG`，不连网、不碰真机、不发重启，耗时 < 1 s。

覆盖：默认策略 / 降级链恒为 soft / `full` 请求被压回 soft / DRYRUN 输出 / `ladder` 回切 / `TEMP_ROOT=off` / tidy 只碰自己的文件 / soft-only 分支内无硬重启调用。

### 4.2 真机（关键：boot_id 不变）

```bash
adb shell cat /proc/sys/kernel/random/boot_id    # 1. 记录（软重启前后必须一致）
su -c hidesu softreboot                          # 2. 只发软重启
adb shell cat /proc/sys/kernel/random/boot_id    # 3. 相同 = 全程软重启成立
su -c hidesu mode status                         # 策略 soft-only / 下发命令 soft:... soft-reboot
su -c hidesu stage                               # 重启策略、临时 root 两行；REBOOT_STEPS 只含 soft
su -c hidesu stage --json                        # "reboot_policy":"soft-only"
```

验收口径：`REBOOT_STEPS` 只出现 `soft`（不含 `>` 与 `full`）；`boot_id` 全程不变；最终 `STAGE=DONE` 且 `PENDING_REBOOT` 清空。

v3.0.2 收口实测（完整时间线见 `docs/19-回归报告-v302.md`）：

- 软重启全部为 `ksud soft-reboot`：11-30 两次 + 12-01 的 P0 复现两轮（10:11 / 10:13）、S3 补偿（11:28:17）、A 轮（11:35:39）、B 轮（11:37:16）；`boot_id` 自 12-01 10:24 基线起恒为 `2d8238b4-27ef-455c-a3fd-1690c7387b2f`，内核 uptime 68511 → 68695 s 单调递增（内核从未重启）；
- `REBOOT_MODE=soft` / `REBOOT_STEPS=soft` / `REBOOT_POLICY=soft-only`，`REBOOT_COUNT=3/5`；
- 全链 `S0→S5` 收敛 `STAGE=DONE`、`PENDING_REBOOT=0`、`progress=100`、自检 86/100；
- 续跑链实证（11:28:39 检测到待续跑阶段 S4 → resume → S4 done）见 §3.1。

---

## 5. 边界

- **soft-only 不等于「一定能推进」**：`ksud` 被卸载/不可用时不会兜底硬重启，流水线停在当前阶段并保留待重启标记（刻意选择：宁可停住，也不把用户从临时 root 里踢出去）。
- **临时 root 失效后**：模块的 `post-fs-data` 不再以 root 运行，隐藏层随挂载状态残留在 data 分区；恢复 root 后 `hidesu apply` 一次即可复原。
- **不要同时开 `TEMP_ROOT=on` 和 `REBOOT_POLICY=ladder`**：`hidesu mode temp` 会强制写回 `soft-only`，但手工改 `config.conf` 可以绕过——绕过等于放弃本约束。
- **D-07（已知设计债，非阻断）**：续跑分支完成后固定 `exit 0`，本次开机的常规链（`depfetch ensure-bg` / tsfeed / HMA 注入 / 自检）会被一并跳过。当 `should_resume=yes` 但 resume 被 DONE 门禁短路（什么都没跑）时也一样跳过；`fgetpriority` 已在 exit 前单独重载兜底，功能面无感。
- **hmafeed 中转文件**：`hma_scope.raw.<pid>` 正常靠 `trap EXIT` 清理；进程被 `SIGKILL` 时 trap 不执行，会留下 ~400 KB 文件；若走 tmp 回退分支又恰好被杀，还会撞上自检 R08「临时目录残留」。排查时确认无同名活进程后直接删。
- **可选依赖默认不装 = 能力面缺口**：pathmask（LKM 路径遮罩）与 hybrid-mount（metamount 挂载）不装时，对应层不可用；需要时显式 `OPTIONAL_DEPS=1` 并确认 KMI/元模块兼容。
- **密钥面不因流水线收敛而变 ok**：`S2_KEYBOX=partial`（软件 keybox 未命中 sha256 白名单）属独立工作，见计划书「密钥面结论」。
- USB 调试全程零触碰（模块内 `adb_enabled` 引用数为 0，可 `grep -rn adb_enabled module/ | wc -l` 复核）。
