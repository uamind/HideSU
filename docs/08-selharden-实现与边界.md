# 08 · hidesu selharden 实现与边界（t3 定案）

> 目标：把「用户态真正能做、且能验证」的部分固化成 CLI 子命令，并把做不了的部分**如实写清楚**。
> 依据：t1（数据源定位）、t2（SUSFS 行为验证）、t6（avc_log_spoofing 回执）、t3 本轮真机复核。
> 设备：Pixel 9 / tokay，Android 17，内核 6.1.162，KernelSU + SUSFS v2.4.0（GKI）。
> 代码：`module/bin/selharden`（新）、`module/bin/lib.sh`（能力/回执/oracle 助手）、
> `module/bin/selfcheck.sh`（S01–S07）、`module/bin/hidesu`（子命令 + apply/revert/status 接线）。

---

## 0. 一句话结论

- **#2「设备取得ROOT权限/异常模块」与 #3「检测SELinux Policy时发现可疑问题」的内核判定不可在用户态绕过**：
  它们来自 `/sys/fs/selinux/context`（类型存在性）与 `/sys/fs/selinux/access`（avtab 位图）的**实时查询**，
  规则级判定；「净化 policy 二进制 + open_redirect」已被 t2 的空文件实验证伪（异常数 7→7、文案一字不变）。
- `selharden` 因此只做三件事：**能力矩阵如实上报**、**sus_path 收敛模块痕迹**、**bootconfig 与 ro.boot 对齐**；
  `open_redirect` 仅留作实验开关（默认关闭，且不承诺任何 #2/#3 效果）。
- 剩余面以 `selfcheck` 的 S01/S06 明确标黄，**不允许**用「已加固」掩盖内核面未解决的事实。

---

## 1. 子命令

| 命令 | 作用 |
|---|---|
| `hidesu selharden cap [--json]` | 能力矩阵（特性表 / 内核配置 / dmesg 回执 三方判定） |
| `hidesu selharden apply [--dry-run] [--with-open-redirect] [--quiet]` | 下发 sus_path + 对齐 bootconfig（幂等） |
| `hidesu selharden verify [--json]` | 实测覆盖率 / bootconfig / oracle 暴露面 / app_zygote / LSPosed 面 |
| `hidesu selharden status [--json]` | 上次结果 + 当前实测 + 三类配置的持久化语义 |
| `hidesu selharden revert [--all-open-redirect]` | 回滚持久化配置（bootconfig 恢复原值） |
| `hidesu selharden paths` | 会下发的期望路径（仅存在项） |

输出约定：`apply --quiet` 最后一行仅 `on` / `partial` / `unavailable`（供 `hidesu apply` 汇总 L1）；
`status --json` / `verify --json` / `cap --json` 均为单行合法 JSON。

接线：`hidesu apply` 在 `apply_susfs` 之后跑 `selharden apply --quiet`，两者取较差值作为 L1；
`hidesu revert` 先调 `selharden revert`；`service.sh` / `post-fs-data.sh` 开机各下发一次；
`uninstall.sh` 在删目录前回滚。

---

## 2. 能力判定：三方，而不是只看 `enabled_features`

```
ksu_susfs show enabled_features      # 特性表（编译期 #ifdef 的静态清单）
zcat /proc/config.gz                 # 内核配置（符号级证据）
dmesg | grep CMD_SUSFS_XXX           # 运行回执（真正下发过、内核 ret: 0）
```

判定顺序（`hs_susfs_capability`）：特性表列出 → `supported`；否则有回执 → `cli-confirmed`；
否则内核配置有 SUSFS 段但无该符号 → `not-compiled`；都读不到 → `unknown`。

### 2.1 真机矩阵（2026-11-26 复核，`hidesu selharden cap` 原样）

| 特性 | 特性表 | 内核配置 | 回执 | 判定 |
|---|---|---|---|---|
| CONFIG_KSU_SUSFS_SUS_PATH | yes | y | yes | 已编译 |
| CONFIG_KSU_SUSFS_SUS_MOUNT | yes | y | no | 已编译 |
| CONFIG_KSU_SUSFS_SUS_KSTAT | yes | y | no | 已编译 |
| CONFIG_KSU_SUSFS_SPOOF_UNAME | yes | y | no | 已编译 |
| CONFIG_KSU_SUSFS_ENABLE_LOG | yes | y | yes | 已编译 |
| CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS | yes | y | n/a | 已编译 |
| CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG | yes | y | no | 已编译 |
| CONFIG_KSU_SUSFS_OPEN_REDIRECT | yes | y | no | 已编译 |
| CONFIG_KSU_SUSFS_SUS_MAP | yes | y | no | 已编译 |
| **CONFIG_KSU_SUSFS_SELINUX_HIDE** | **no** | **absent** | n/a | **内核不支持** |
| **CONFIG_KSU_SUSFS_ENABLE_AVC_LOG_SPOOFING** | **no** | **absent** | **yes** | **有回执/特性表未列** |

两条要点：

1. **`selinux_hide` 未编译**（t2 结论成立）。这是 #2/#3 唯一可能的内核级解法；
   本机 `ksu_susfs --help` 也没有对应子命令。
2. **`avc_log_spoofing` 不能按特性表判空开关**（修正 t2 的措辞）：
   内核 dmesg 有 `susfs_set_avc_log_spoofing] enabling` 与 `CMD_SUSFS_ENABLE_AVC_LOG_SPOOFING -> ret: 0`，
   说明命令被内核接受；但 `enabled_features` 不列它、`/proc/config.gz` 无该符号。
   → 判定为 `cli-confirmed`（可用，来源不明），不做「已生效/空开关」的二选一断言。
   复现：`hidesu selharden cap` 与 `dmesg | grep -i avc_log`。

---

## 3. sus_path：批量下发 + 幂等

### 3.1 清单来源

1. `config.conf` 的 `SELHARDEN_SUS_PATHS`（逗号分隔；默认见 `config/default.conf`）：
   /data/adb、/data/adb/ksu、/data/adb/modules、/data/adb/modules/zygisk_lsposed、
   /data/adb/lspd、/data/adb/lsposed、/data/adb/hidesu、/system/bin/su、/system/xbin/su、
   /system/bin/ksud、/data/local/tmp/hidesu、/data/local/tmp/policy.bin。
2. `SELHARDEN_TMP_SCAN=1` 时追加 /data/local/tmp 下命中
   `hidesu|ksu|magisk|frida|policy.bin|shamiko|zygisk` 的残留项。
3. 当前模块目录 `$MODDIR`。

不存在的路径**跳过**（SUSFS 两个 add 命令都会报 `Error: Path does not exist`），记 skipped。

### 3.2 每条路径的两个动作

| 动作 | 命令 | 作用 | 幂等判据 |
|---|---|---|---|
| 持久化 | `ksu_susfs config sus_path add <P>` | 写入 /data/adb/ksu/.susfs.json，供开机流程下发 | 先 `config sus_path list` 比对，已存在则记 present |
| 运行期 | `ksu_susfs add_sus_path <P>` | 立刻在内核打 AS_FLAGS_SUS_PATH | 内核侧重复添加返回 0（可重复执行） |

真机证据：

```
$ HS_BASE=/data/local/tmp/hsdev/data sh selharden apply
selharden: sus_path 新增=3 已存在=0 跳过=0 失败=0 覆盖=3/3 bootconfig=ok open_redirect=off verdict=on
$ ... apply   # 第二次
selharden: sus_path 新增=0 已存在=3 跳过=0 失败=0 覆盖=3/3 ... verdict=on
```

### 3.3 生效范围（必须知道，否则会误判「没生效」）

`add_sus_path --help` 原文：`Only effective for umounted process with uid >= 10000.`
→ **只对「被管理器标记 umount 且 uid >= 10000」的进程生效**。
目标的 app_zygote（`u:r:app_zygote:s0`）与主进程都是 app uid，符合条件；
但用 `busybox setuidgid 10361` 临时降权起的进程**不是** umount 进程，看不到遮蔽效果 —— 不能拿它做 A/B 否证。
`setuidgid` 的用途因此只在「验证非 su 进程能读到什么」（如 /proc/bootconfig 的权限面）。

---

### 3.4 system 挂载层：记录 unsupported，不拖累 verdict（t11）

**现象**（t4 实测，本轮复现）：`ksu_susfs add_sus_path /system/bin/su` 运行期失败 ——
SUSFS 的 sus_path 只对 `/data` 这类可打标层生效，`/system` 等 system 分区挂载层不受管辖。
旧实现把它记成 `failed`，于是 `SEL_N_FAIL>0` ⇒ `L_SELHARDEN=partial`，属于「结构性不可为」污染了健康度。

**规则**（`sel_path_layer` / `sel_path_supported`）：

| 路径前缀 | 分类 | 处理 |
|---|---|---|
| `/data`、`/data/*`（含 /data/adb、/data/local/tmp） | data | 正常持久化 + 运行期 add，参与覆盖率与 verdict |
| `/system`、`/system_ext`、`/vendor`、`/product`、`/apex`、`/odm` | system | 记 `unsupported`（备注「system 挂载层不受 SUSFS 管辖」），**不下发、不计失败、不计覆盖率、不参与 verdict** |
| 其它（`/cache` 等） | other | 按 supported 处理，失败照常计 `failed` |

**可观测性**：`selharden cap` 末尾新增「路径层支持」表，并列出当前期望清单里命中不支持的路径；
`selharden verify --json` 的 `sus_path` 增加 `unsupported:["/system/bin/su"]`；
`selharden apply` 文本输出多一列「不支持 N（system 层，不影响 verdict）」。

**本机验收（Pixel 9 / v2.4.0）**：

```
$ hidesu selharden apply
sus_path  : 新增 0 / 已存在 11 / 跳过 4 / 失败 0 / 不支持 1（system 层，不影响 verdict）
覆盖率    : 11/11 （仅统计可下发路径）
verdict   : on
$ hidesu selharden apply --quiet | tail -1
on
$ hidesu selharden verify --json
"sus_path":{"want":11,"have":11,"coverage":"11/11","missing":[],"unsupported":["/system/bin/su"],...}
$ hidesu apply   →  L_SELHARDEN=on  L_SUSFS=on
$ hidesu check | grep S03
[ OK ] S03    sus_path 覆盖率     覆盖 11/11
```

`--dry-run` 仍输出 `verdict: dry-run`（不写状态）；`--quiet` 末行仍是单选状态词，供 `hidesu apply` 汇总。

> 说明：`.susfs.json` 里历史遗留的 `/system/bin/su` 条目**不主动删除**（无副作用：SUSFS 本身也不会从
> .susfs.json 自动下发 sus_path），只是此后永不派发；需要清理时手工 `config sus_path remove`。

## 4. bootconfig 对齐：开机自动下发，可回滚

- 生成：读 `/proc/bootconfig`，把 `androidboot.verifiedbootstate`→green、
  `androidboot.flash.locked`→1、`androidboot.vbmeta.device_state`→locked，
  `androidboot.vbmeta.digest` 取 `ro.boot.vbmeta.digest` 真实值，输出到 `/data/adb/hidesu/bootconfig.spoof`。
- 下发：`ksu_susfs set_cmdline_or_bootconfig <file>`（运行期）+ `config cmdline_or_bootconfig add <file>`（持久化）。
- **持久化语义：开机自动下发，重启后仍生效**（与 open_redirect 相反，见 §5）。
- 幂等：文件 sha256 不变则记 present，不重写。
- 校验：`/proc/bootconfig` 三键 + `ro.boot.*` 三个属性必须同时一致（`verify` 的 aligned）。
- 回滚：apply 时把「原持久化路径」记进 `state/selharden.flags` 的 `BOOTCONFIG_PREV`，
  revert 时**恢复原值**而不是一律清空 —— 否则会误清历史配置（本轮开发中真实踩到并修掉，见 §6 真机结果）。

> 权限面事实：`/proc/bootconfig` 是 root-only（app uid 读取 Permission denied），
> 所以它服务于「root 视角自一致性」类检查，不是目标 App 的直接读取面（本轮用 setuidgid 实测确认）。

---

## 5. 三类 SUSFS 配置的持久化语义（不要一概而论）

| 类别 | .susfs.json 里有没有 | 开机是否自动下发 | 能否移除 |
|---|---|---|---|
| `sus_path` | 有（本例由 selharden 写入） | 会（开机流程处理 sus_path / sus_path_loop） | 持久化可 `config sus_path remove`；运行期内核标记 v2.4.0 无 remove 命令，**只能重启清除** |
| `cmdline_or_bootconfig` | 有 | **会**（t6/t3 复核：重启后仍生效） | `set_cmdline_or_bootconfig ""` + `config cmdline_or_bootconfig remove` |
| `open_redirect` | 有 | **不会**（t2：重启后 dmesg 无 add_open_redirect，功能上无效） | 持久化可 `config open_redirect remove <TARGET>`；运行期注册无 remove，**只能重启清除** |

`open_redirect` 因此在 `selharden` 里是**默认关闭的实验开关**（`--with-open-redirect` 或
`SELHARDEN_OPEN_REDIRECT=1`），帮助文本与 `status`/`verify` 的 JSON 都显式标注
`persist: config_only_not_auto_applied`、`removable: false`、`reboot_required: true`。

---

## 6. 回滚契约

```
hidesu selharden revert [--all-open-redirect]
```

1. 读 `state/selharden.paths`（本次由 selharden 添加过的路径），逐个 `config sus_path remove`；
2. bootconfig：仅当本次确实改过（`BOOTCONFIG_APPLIED=1`）才还原 `BOOTCONFIG_PREV`；
3. `--all-open-redirect`：把 .susfs.json 里所有 open_redirect 条目从持久化配置移除（内核侧要重启才清）；
4. 清 `selharden.paths`/`selharden.flags`，状态置 off；
5. 输出 `OK reverted persisted=N runtime_rm=no|yes reboot_required=1 ...`。

真机结果（本轮）：

```
$ sh selharden revert
selharden revert: 移除持久化 sus_path /data/local/tmp/hsdev/probe_a
selharden revert: 移除持久化 sus_path /data/local/tmp/hsdev/probe_b
selharden revert: bootconfig 恢复为原值 /data/adb/hidesu/bootconfig.spoof
OK reverted persisted=3 runtime_rm=no reboot_required=1
$ ksu_susfs config sus_path list        -> []
$ ksu_susfs config cmdline_or_bootconfig list -> "/data/adb/hidesu/bootconfig.spoof"
$ grep verifiedbootstate /proc/bootconfig -> androidboot.verifiedbootstate = "green"
```

---

## 7. selfcheck 新增探针（S01–S07，49 → 56 项）

| ID | 名称 | 权重 | 判定 |
|---|---|---|---|
| S01 | SELinux 类型遮蔽 | 0 | `selinux_hide` 已编译 → pass；未编译 → warn（#2/#3 属内核面） |
| S02 | SUSFS 特性一致性 | 0 | `avc_log_spoofing` 以回执为准（cli-confirmed 记 pass） |
| S03 | sus_path 覆盖率 | 6 | 期望清单 vs `config sus_path list`；缺失 → warn / bad |
| S04 | LSPosed dex2oat 面 | 4 | /data/adb/modules/zygisk_lsposed 存在且未纳入 sus_path → bad |
| S05 | app_zygote 探测进程 | 0 | 存在则 warn 并打印 pid / 域（#2/#3 的实际执行者） |
| S06 | SELinux oracle 暴露面 | 0 | 先验对照 + 哨兵，再逐条探测 context 与 access 位图；暴露 → warn |
| S07 | bootconfig 对齐 | 4 | spoof 文件 3 键 + /proc/bootconfig + ro.boot.* 三方一致 |

权重 0 的项只上报、不计分 —— 内核能力/策略面不该污染「模块自身健康度」评分。

真机一次完整自检输出（temp HS_BASE，未装 HMA 的噪声环境）：

```
HideSU 自检  评分 75/100   通过 39  警告 7  异常 10  跳过 0  共 56
[WARN] S01 SELinux 类型遮蔽   内核未编译 selinux_hide：#2/#3 属内核面，用户态不可遮蔽
[ OK ] S02 SUSFS 特性一致性  avc_log_spoofing=cli-confirmed uname=supported bootconfig=supported（回执为准）
[FAIL] S03 sus_path 覆盖率     0/3 未下发（hidesu selharden apply）
[FAIL] S04 LSPosed dex2oat 面  /data/adb/modules/zygisk_lsposed 暴露且未纳入 sus_path
[ OK ] S05 app_zygote 探测进程 未观察到 app_zygote 子进程
[WARN] S06 SELinux oracle 暴露面 内核仍报: u:r:ksu:s0 u:object_r:ksu_file:s0 u:r:lsposed_file:s0 ...
[ OK ] S07 bootconfig 对齐      3 键 + digest 与 ro.boot.* 一致
```

S06 的探针链必须保留「对照 + 哨兵」：对照 `u:object_r:system_data_file:s0` 必须 exist、
哨兵 `u:r:chunqiu_context_oracle_sentinel:s0` 必须 absent。任一不满足就记为 skip，
以免把「读不到 selinuxfs」误报成「已遮蔽」。

---

## 8. 方法论：任何 SUSFS 行为验证都要冷重启后再取基线

本轮与 t2/t6 共同踩到的坑：实验残渣（未清的内核 sus_path 标记、手动 add_open_redirect、
改过的 bootconfig 指向）会让春秋的异常数从基线抬到 7 项，
从而把「环境被自己搞乱」误读成「修复无效」或「修复更糟」。

固定流程：

1. **改配置 → 冷重启 → 等 boot_completed + 目标 App 首轮扫描结束**，再记异常数与逐项文案；
2. 每次只改一个变量（sus_path / bootconfig / open_redirect），并在 `state/selharden.tsv` 留档；
3. 对照实验同轮进行：改前/改后各一次完整扫描（网络核验 178/178 结束、出现 System compromised 后再读计数）；
4. 收尾 `hidesu selharden revert`，并核对 `config sus_path list` / `config cmdline_or_bootconfig list` 回到基线；
5. 内核侧无法撤销的项（open_redirect、运行期 sus_path 标记）必须写进当轮结论，并靠重启清零。

---

## 9. 复现命令

```sh
su -c 'hidesu selharden cap'
su -c 'hidesu selharden paths'
su -c 'hidesu selharden apply --dry-run'
su -c 'hidesu selharden apply'
su -c 'hidesu selharden apply'          # 再跑一次应为「新增=0 已存在=N」
su -c 'hidesu selharden verify --json'
su -c 'hidesu selharden status --json'
su -c 'hidesu selharden revert'

su -c '/data/adb/ksu/bin/ksu_susfs config sus_path list'
su -c '/data/adb/ksu/bin/ksu_susfs config cmdline_or_bootconfig list'
su -c '/data/adb/ksu/bin/ksu_susfs config open_redirect list'
su -c 'dmesg | grep -E "susfs.*(sus_path|cmdline_or_bootconfig|avc_log)" | tail'
su -c 'hidesu check | tail -12'
```

---

## 10. 未解决 / 交给下游

| # | 事项 | 现状 | 建议 |
|---|---|---|---|
| 1 | #2 / #3 内核面 | selinux_hide 未编译；context / access 实时查询 | 重编内核打开 CONFIG_KSU_SUSFS_SELINUX_HIDE，或内核级 policydb 混淆 |
| 2 | app_zygote 注入 | t7：Zygisk 载荷在 zygote64 内存在，app_zygote 只是 fork；目标包尚无阳性证据 | t8 先做只打日志的 Zygisk 探针，确认能注入 com.chunqiunativecheck_zygote |
| 3 | LSPosed dex2oat 运行期 bind mount | sus_path 只能覆盖源目录，运行期新挂载仍可能被看到 | 让 LSPosed 侧改 private 传播，或对 /apex/com.android.art/bin/dex2oat64 单独处理 |
| 4 | .susfs.json 的 open_redirect 残条 | 本机仍有一条 /sys/fs/selinux/policy → /data/local/tmp/policy.bin | `hidesu selharden revert --all-open-redirect` + 重启 |
