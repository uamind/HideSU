# 05 · 真机检测报告（Pixel 9 / 春秋 Native check 4.6.3）

| 项 | 值 |
|---|---|
| 设备 | Google Pixel 9（tokay） |
| 系统 | Android 17 / CP3A.261005.005 / 内核 6.1.162-android14-11 |
| Root | KernelSU 系（su 域 `u:r:ksu:s0`，管理器 `com.resukisu.resukisu`） |
| 隐藏栈 | SUSFS(Rust) v2.4.0 + Zygisk-Next + LSPosed + TrickyStore（原 TEESim）+ PIF + pathmask + devmask + hybrid_mount |
| 检测 App | 春秋 Native check-Eros 4.6.3（`com.chunqiunativecheck`） |
| 采集窗口 | 10:11 基线 / 10:27 复核 / 11:44–12:12 t2 采集 / 12:16 冷重启 / 12:35–12:44 t4 回归（2026-11-26） |
| 报告版本 | v1.1 · t5 收敛稿（2026-11-26 12:45） |
| **最终结论** | **异常 7 → 3 已达成；本轮目标 3 → 0 未达成。零回归，剩余 3 项分属内核语义面与包可见性面。** |

> 证据链：本报告的每条结论都能在 `docs/07-验证记录.md`（t2 采集、t4 回归的逐项证据与截图）、
> `docs/06-selinux检测面分析.md`（t1 数据源定位）、`docs/08-selharden-实现与边界.md`（t3 能力边界）、
> `docs/09-zygisk探针验证.md`（t8 待验路径）里找到原始命令与输出。

## 〇、结论摘要（先看这里）

| 问题 | 结论 |
|---|---|
| 相比最初基线收敛了多少 | **7 → 3**：4 项证明链类（Boot Hash / Bootloader / 启动状态 / Attestation Key）由 TEESim → TrickyStore 换血解决 |
| 本轮（t4 `hidesu apply` 后）是否收敛到 0 | **否，仍 3 项**，与 t6 冷重启干净基线**逐字一致** |
| 是否引入回归 | **无**：未出现「不一致的挂载」「Found ksu」「异常进程」等实验残留项 |
| 剩余 3 项 | ① 风险应用（包可见性）② 设备取得ROOT权限/异常模块（selinuxfs `context`）③ 检测SELinux Policy（selinuxfs `access`） |
| 能否用户态解决 | ②③ **不能**：`selinux_hide` 内核未编译，两处是内核实时语义查询（t1 定位 + t2「清空 policy 文件后异常不变」双向证伪了 policy 文件路线）；①需自写 Zygisk 包过滤（HMA 在 Android 17 不可用） |
| 模块是否在「假装解决」 | 否：`hidesu check` 56 项 77 分，S01/S06 明确 WARN，`selharden verify` 的 `residual` 固定列出 item2/item3 |
| 回滚 | 持久化配置可 `hidesu selharden revert`；**运行期 sus_path 标记与 open_redirect 注册只能靠重启清除** |

## 一、异常数演变时间线

| 时刻 | 阶段 | 异常数 | 说明 |
|---|---|---|---|
| 10:11 | 原始基线 | **7** | 见 §三 |
| 10:27 | bootconfig 对齐后复核 | 7 | 证明 #4–#7 直接取自密钥证明，不受属性/bootconfig 影响 |
| 第二轮（换血） | TEESim → TrickyStore | **3** | #4–#7 全绿；见 §五-2，原始时刻未记录 |
| 11:44–12:12 | t2 SUSFS 采集（含 open_redirect 手动注册） | 7 | **其中 4 项是实验残留污染**（§三-2） |
| 12:18 / 12:21 | t6 冷重启后两轮 | **3** | 干净基线，两轮内容逐字相同（§二） |
| 12:39 / 12:43 | t4 `hidesu apply` 后两轮 | **3** | 与干净基线逐字一致（§六） |

![原始基线 7 项](assets/pixel9-baseline-7.png)
![7 → 3 后的剩余项](assets/pixel9-3-left.png)
![t6 冷重启干净基线 3 项](assets/pixel9-t6-clean-baseline.png)
![t4 apply 后仍是 3 项](assets/pixel9-t4-after-final.png)

## 二、干净基线：3 项（t6 冷重启，12:18 / 12:21）

| # | 检测项 | App「说明」原文 |
|---|---|---|
| 1 | 风险应用 | `com.resukisu.resukisu [gpi,intent-profile]` `org.frknkrc44.hma_oss [gpi,intent,pm]` `org.lsposed.manager [gpi,intent,pm]` `xzr.hkf [pm]` |
| 2 | 设备取得ROOT权限/异常模块 | `检测到 SELinux 上下文关键词：u:r:ksu:s0, u:object_r:ksu_file:s0, u:r:magisk_file:s0, u:object_r:magisk_file:s0, u:r:lsposed_file:s0, u:object_r:lsposed_file:s0` + `SELinux status: version=1 sequence=0 enforcing=1 policyload=0 deny_unknown=1` |
| 3 | 检测SELinux Policy时发现可疑问题 | `检测到可疑 SELinux 上下文/规则关键词：system_server execmem、untrusted_app -> ksu_file read、untrusted_app -> lsposed_file read、zygote -> adb_data_file search` |

稳定性：同一启动周期连跑两轮均为 3 项，无中间态漂移。

![干净基线 1/3 风险应用](assets/pixel9-t6-clean-baseline.png)
![干净基线 2/3 ROOT/SELinux](assets/pixel9-t6-clean-c2-root.png)
![干净基线 3/3 SELinux Policy](assets/pixel9-t6-clean-c3.png)

## 三、7 项时代的证据（历史，保留可追溯）

### 3.1 原始 7 项

| # | 检测项 | 证据 |
|---|---|---|
| 1 | 风险应用 | 同 §二-1 |
| 2 | 设备取得ROOT权限/异常模块 | 同 §二-2 |
| 3 | 检测SELinux Policy时发现可疑问题 | 当时记为「读取 `/sys/fs/selinux/policy` 后做关键词匹配」（**此归因已被 t1/t2 证伪，见 §四**） |
| 4 | Boot Hash 不匹配 | `verifiedBootHash=63696163…` 与 `ro.boot.vbmeta.digest=9a96d71a…` 不一致 |
| 5 | Bootloader 解锁 | 证明链 `deviceLocked=false`（密钥信息页「引导加载程序未锁定」） |
| 6 | 启动状态异常 | `verifiedBootState=Unverified`、`verifiedBootKey` 全 0 |
| 7 | Tampered Attestation Key(24) | 证书链 `CN=Android Keystore Key → O=TEE,CN=792df… → O=Google LLC,CN=Droid CA3`，扩展字段与真机锁态矛盾 |

关键读数（App「密钥信息」页）：

```
引导加载程序未锁定   Unverified
verifiedBootKey  0000000000000000000000000000000000000000000000000000000000000000
verifiedBootHash 63696163d17569800ff3be642c8b906649e5580d7542046dd88695c8afe50483
```

### 3.2 四项「异常」其实是实验残留（t6 判定）

| 消失项 | t2 现场证据 | 归因 |
|---|---|---|
| 不一致的挂载(6) | 「文件系统信息存在不一致」 | **我们引入**：手动注册的 `open_redirect` 分配了 spoofed mnt id（46）并在 mountinfo 留条目 |
| 异常进程 | 无「说明」面板 | **我们引入（疑似）**：t2 期间常驻的 `u:r:ksu:s0` adb root shell、`busybox setuidgid`、`runcon` 测试进程 |
| 挂载异常(1) | `pid=…(untProbeService) /adb/modules/zygisk_lsposed/bin/dex2oat64 → /apex/com.android.art/bin/dex2oat64` | **环境固有、条件触发**：LSPosed 进程启动后新建的 dex2oat bind mount，能否被抓到取决于扫描窗口 |
| Found ksu/免解设备 | 无「说明」面板 | **我们引入（疑似）**：长时间运行 + 大量 ksu 域测试产物 |

**方法论（已写入 03）**：任何 sus_path / bootconfig / open_redirect 实验后，**必须冷重启再取基线**；否则基线会被抬到 7 项，误判收敛。

## 四、根因归类（v1.1 修正版）

| 根因 | 命中项 | 性质 |
|---|---|---|
| R1 包可见性未隔离 | #1 | PackageManager 向目标进程枚举管理器 / HMA / LSPosed / `xzr.hkf` |
| R2 **selinuxfs 内核实时语义**（不是 policy 文件内容） | #2 #3 | 见下 |
| R3 证明链处于「未锁」态 | #4 #5 #6 #7 | TEESim `patch` 模式只替换证书链、**不改** attestation 扩展字段；换 TrickyStore 后解决 |

### 4.1 R2 的修正（v1.0 的归因是错的）

v1.0 把 #2/#3 归因为「`/sys/fs/selinux/policy` 全局可读 + 字符串扫描」。
t2 的关键实验直接推翻了它：把 `policy.bin`（重定向目标）**清空**后重跑完整扫描，
异常数仍为 7、两项说明文字**一字未变**；整轮扫描中该文件只被 open 1 次。

t1 通过 open 计数 + 参数回放定位到真实数据源（探测由目标 App 的 app_zygote 子进程
`com.chunqiunativecheck_zygote` 执行，域 `u:r:app_zygote:s0`，该域对 selinuxfs 有 read 放行；
普通 `untrusted_app_34` 被 neverallow 拒绝，实测 30+ 条 AVC denial）：

| 项 | 数据源 | 机制 |
|---|---|---|
| #2 | `/sys/fs/selinux/context` | 写入候选 context 串做「类型是否存在」探测（存在的 rc=0，不存在 EINVAL）；上报的 6 条与 root shell 复跑逐条一致 |
| #2 | `/sys/fs/selinux/status` | 20 字节 `selinux_status_t`，读数与 App 打印的 `version=1 sequence=0 enforcing=1 policyload=0 deny_unknown=1` 完全一致（25s 内被 open 50 万次，17 个轮询线程） |
| #3 | `/sys/fs/selinux/access` | 3 段式 AV 查询 `scon tcon tclass`，首字段即 allowed 位图（`ksu_file` 为 `ffffffff`，来自 KSU 注入的 sepolicy） |
| #3 | `/sys/fs/selinux/class/<cls>/index`、`perms/<perm>` | 位图换算（file=6、process=2、file/read=2、process/execheap=28、dir/search=29） |
| 基线 | `/proc/thread-self/attr/current` | 自身域 |

已证伪的其它候选：`/vendor/etc/selinux/*_contexts`、`precompiled_sepolicy`（命中 0）、
文件标签 `lgetfilecon`（上报串是 `u:r:X` 与 `u:object_r:X` 的合成形式，不是真实域）、
`/proc/<pid>/attr/current` 枚举（`hidepid=invisible`）。

### 4.2 反 hook 设计（为什么不能用「恒真/恒假」蒙过去）

t1 设计的反 hook 口径要求布两类金丝雀：静态哨兵 `u:r:chunqiu_context_oracle_sentinel:s0`、
动态 `u:r:chunqiu_oracle_<pid>_<ts>:s0` / `u:r:zygote_<pid>_<ts>:s0`（每次随机），
它们在内核里**必然不存在**（必须 EINVAL）。任何对 `context`/`access` 的伪答都会被识破，
伪装只能是「黑名单选择性拦截 + 其余透传内核」。
t4 的 `selharden verify` 复用了这套口径：`control=exist`（`system_data_file` 存在）、
`sentinel=absent`（chunqiu 哨兵 EINVAL）→ 探针链可信。

## 五、已执行实验与结论（按时间）

| # | 实验 | 手段 | 结果 | 处置 |
|---|---|---|---|---|
| 1 | bootconfig 对齐 | `ksu_susfs set_cmdline_or_bootconfig` + 持久化 | 异常仍 7（#4–#7 不受影响） | **保留**：消除「属性 vs bootconfig」二级面 |
| 2 | 证明链换血 | 装 `tricky_store`（复用已有 keybox 与 target.txt），把目标 App 移出 TEESim apps 列表，重启 | **7 → 3**，#4–#7 转绿 | **保留** |
| 3 | HMA oss-166 直改配置 | 补 scope + 黑名单模板 | `com.v7878.unsafe` 在 API 37 初始化崩溃 → 无效 | 回滚配置 |
| 4 | HMA oss-177 | 升级（上游声称修 Android 17） | 崩溃消失、包查询被接管，但扫描**卡死 137/175** 且新增「不一致的挂载(6)」，3 → 5 | `touch /data/adb/modules/hma_oss_zygisk/disable` + 软重启；**判定 HMA 在本机不可用** |
| 5 | policy 净化 + open_redirect（t2） | 等长符号替换 `ksu→qzk` 等 + `add_open_redirect` 指向净化副本 | 内核确有命中（uid 10361、dmesg 10 次），但清空 `policy.bin` 后异常 7 → 7、文案一字不变 | **证伪**；policy.bin 已还原、`enable_log` 已关 |
| 6 | 冷重启基线重建（t6） | `adb reboot` | 7 → **3**，四项为残留 | 确立「实验后冷重启」方法论 |
| 7 | `hidesu apply`（t4） | 12 条 `sus_path` + bootconfig + `selharden` 接线 | **3 → 3**（两轮逐字一致），零回归 | **保留**；运行期标记待重启清除 |

补充事实（t2，已修入 08）：`avc_log_spoofing` 内核**有回执**（dmesg `ret: 0 / enabling susfs_avc_log_spoofing`）、
只是没出现在 `/proc/config.gz` 与 `show enabled_features` 里 → 能力判定必须三方（特性表 / 内核配置 / dmesg 回执）；
`selinux_hide` 则确定**未编译**。

## 六、最终验收结论（t4 真机回归，2026-11-26 12:35–12:44）

### 6.1 判定口径

「0 异常」= App 显示「异常检测项 (0)」且 §二的 3 条说明全部消失。
只看「App 没报新的」不算通过；回归判定以 t6 冷重启基线（3 项、逐字文案）为基准。

### 6.2 判定表

| 验收点 | 期望 | 实测 | 判定 |
|---|---|---|---|
| 春秋异常数 | 0 | **3**（12:39 / 12:43 两轮） | ❌ **未达成（0/3 收敛）** |
| 与干净基线一致性 | 不劣化 | 3 项内容与 t6 **逐字一致** | ✅ 零回归 |
| 新增 / 挂载类异常 | 0 | 0 | ✅ |
| 一键接管 | `hidesu apply` 返回 OK 且幂等 | `OK deps=off susfs=partial mount=partial props=on apps=partial integrity=on`；二次 `新增=0 已存在=12 失败=1` | ✅（partial 原因见 6.4） |
| 自检可跑可定位 | 项数/明细完整 | 56 项，评分 77/100（通过 41 / 警告 7 / 异常 8 / 跳过 0），`S02=cli-confirmed`、`S06=WARN` | ✅ 可跑（评分口径见 04 §3.2 K3） |
| residual 归因 | 与 t1 数据源逐条对应 | `item2:/sys/fs/selinux/context`、`item3:/sys/fs/selinux/access` | ✅ |
| 反 hook 哨兵 | 不被伪答骗过 | `control=exist` / `sentinel=absent` | ✅ |
| 回滚 | 持久化可撤销且可复原 | t3 已验证：`revert` 后 `config sus_path list → []`、bootconfig 恢复原路径；本轮按 captain 指示**未执行**（留给 t8） | ✅（t3 证据） |

### 6.3 剩余 3 项：为什么还在、怎么才能解开

| # | 检测项 | 数据源（t1 实证） | 为什么本轮之后仍在 | 解锁条件 |
|---|---|---|---|---|
| 1 | 风险应用 | PackageManager 枚举（`gpi/intent/pm` 标记） | 包可见性面未做任何改动：HMA oss-166 崩溃、oss-177 死锁，本项目尚未实现自己的 Zygisk 包过滤 | 自写 Zygisk 包过滤（或等 HMA 适配 API 37）；与 selharden 无关 |
| 2 | 设备取得ROOT权限/异常模块 | `/sys/fs/selinux/context` 类型存在性探测（执行域 `u:r:app_zygote:s0`） | `CONFIG_KSU_SUSFS_SELINUX_HIDE` **未编译**；`sus_path` 只能作用于真实文件路径，管不到 selinuxfs 语义 | 重编内核开 `selinux_hide` / 内核级 policydb 混淆；或 t8 验证 Zygisk 能否注入 `com.chunqiunativecheck_zygote` 后做进程内 selinuxfs 代理 |
| 3 | 检测SELinux Policy时发现可疑问题 | `/sys/fs/selinux/access` 的 `scon/tcon/tclass` AV 查询 + `class/<cls>/perms` 位图 | 同上；且 `access_ksu_file=ffffffff`（KSU 注入的 sepolicy 全放行）属 avtab 事实 | 同 #2（同一内核面） |

### 6.4 `L_SELHARDEN=partial` 的唯一原因（不是实现缺陷）

`state.conf` 里 `L_SELHARDEN=partial  SELHARDEN_COVER=12/12`。判定式是
`SEL_N_FAIL > 0 → partial`（`module/bin/selharden:335`）。本轮唯一失败项：

```
sus_path:/system/bin/su   persist added   config sus_path add 成功
sus_path:/system/bin/su   runtime failed  add_sus_path 失败
```

即 system 分区路径的**持久化写入成功、运行期内核打标失败**（SUSFS 不接受该挂载层）。
其余路径全部 `added + runtime on`，覆盖率 12/12（清理临时件后由 14/14 降为 12/12）。

### 6.5 本轮结论

1. **模块接管链路跑通**：目标包自动识别、12 条 sus_path 下发、bootconfig 对齐、selharden 接线、
   自检 56 项、`verify` 的 `residual` 稳定锁在 item2/item3。
2. **零回归**：没有把 3 项干净基线搞坏，也没有引入挂载类/进程类实验残留。
3. **零收敛**：剩余 3 项全部落在「内核语义面」与「包可见性面」，当前模块在正确的边界内**如实上报而不假装解决**。
4. 因此本轮 **Gate 未通过**：不得对外声称「已过春秋」。下一步只有两条真路——**重编内核**（`selinux_hide` /
   policydb 混淆）与 **app_zygote 注入**（t8 待验，见 docs/09）；#1 另需 Zygisk 包过滤。

## 七、回滚

```sh
# 1) SUSFS/SELinux 面持久化（无副作用，可随时执行）
su -c 'hidesu selharden revert'                                  # sus_path 持久化清空 + bootconfig 恢复原值
su -c 'ksu_susfs config sus_path list'                           # 期望 []
su -c 'ksu_susfs config cmdline_or_bootconfig list'              # 期望回到原值
su -c 'ksu_susfs config open_redirect list'                      # 残条可 --all-open-redirect 一并移除

# 2) 软件层还原（五层状态 / 属性 / 挂载）
su -c 'hidesu revert'

# 3) 运行期不可撤销项（SUSFS v2.4.0 无 remove 命令）
adb reboot                                                       # 清除运行期 sus_path 标记与 open_redirect 注册

# 4) 证明链回退（仅在需要回到 7 项基线做对照时）
#    把目标 App 加回 TEESim apps 列表并卸掉 tricky_store（其 keybox/target.txt 为设备原有）

# 5) HMA（本轮已被禁用；如需恢复）
rm -f /data/adb/modules/hma_oss_zygisk/disable

# 6) 极端情况：无法开机
#    recovery 下删除 /data/adb/modules/hidesu_oneshot 与 /data/adb/hidesu
```

## 八、对模块的反哺

| 发现 | 已落地 |
|---|---|
| 设备可能已有等价组件（teesim ↔ tricky-store、hma_oss ↔ hma、pathmask ↔ zygisk-assistant） | `depfetch` 增加 `equiv_for` 等价探测，避免 hook 冲突 |
| 属性与 bootconfig 不一致会被单独打点 | `hidesu bootfix` 子命令 |
| TEESim `patch` 模式无法伪造锁态 | 依赖清单备注 + 本报告结论（改推 TrickyStore） |
| 能力探测不能只看 `enabled_features` | `hs_susfs_capability` 三方判定（特性表 / 内核配置 / dmesg 回执），`avc_log_spoofing` 记为 `cli-confirmed` |
| 「净化 policy 文件」不是 SELinux 检测的解法 | `selharden` 把 `open_redirect` 降级为默认关闭的实验开关，并写明对 #2/#3 无效 |
| 实验会污染基线 | 03 固化「实验后必须冷重启再取基线」方法论 |
| 目标 App 的 SELinux 探测跑在 app_zygote 域 | selfcheck 增 S05 探针；docs/09 规划注入验证 |

## 九、本报告没有覆盖的

1. **t8 app_zygote 注入探针尚未上机**（`docs/09-zygisk探针验证.md` §10）：本报告不对「#2/#3 能否被用户态解掉」下任何结论。
   即便探针能注入，也要先做「只读 hook」确认，再谈黑名单选择性拦截。
2. **多机型矩阵**：结论仅来自 Pixel 9 / Android 17 / KSU+SUSFS v2.4.0 一台设备。
3. **评分口径**：本轮 77/100 与 K3（≥95 且 FAIL=0）的差距由 R 组 root 面环境探针（`/data/adb` 可枚举、
   模块目录 10 个）+ S01/S06 两条按设计的 WARN 构成，详见 04 §3.2 与 03 §2.2。

## 十二、证据面收敛实验（2026-11-26 下午，模块级，可逆）

用户约束：**内核不改**（最多同版本定制）。在此前提下，逐项验证「哪些异常是模块注入的、哪些是内核固有的」。

### 12.1 Zygisk-Next 1.4.5 → 1.5.3

sepolicy.rule diff：

| 规则 | 1.4.5 | 1.5.3 |
|---|---|---|
| type magisk_file file_type + 6 条 allow | 有 | **已删除** |
| allow zygote adb_data_file dir search | 有 | **已删除** |
| allow zygote fs_type filesystem unmount | 有 | **已删除** |
| allow system_server / zygote execmem | 有 | 保留（Zygisk 必需） |

实测效果：春秋 #2 的上下文关键词由 **6 项降为 4 项**（magisk_file 两项消失）。

### 12.2 关闭 zygisk_lsposed

sepolicy.rule 里的 type lsposed_file 随之不再注入。实测 #2 关键词再降：

| 阶段 | 关键词 | 数量 |
|---|---|---|
| 原始 | u:r:ksu:s0, u:object_r:ksu_file:s0, u:r:magisk_file:s0, u:object_r:magisk_file:s0, u:r:lsposed_file:s0, u:object_r:lsposed_file:s0 | 6 |
| Zygisk 1.5.3 | u:r:ksu:s0, u:object_r:ksu_file:s0, u:r:lsposed_file:s0, u:object_r:lsposed_file:s0 | 4 |
| 关 LSPosed | u:r:ksu:s0, u:object_r:ksu_file:s0 | **2** |

### 12.3 结论

- magisk_file 与 lsposed_file 均来自**模块 sepolicy**，可通过升级/停用模块消除；
- 剩下的 u:r:ksu:s0 / u:object_r:ksu_file:s0 来自 **KSU 内核自身**，模块层无法删除；
- 管理器「隐藏 SELinux 修改」开关为 **ON** 且已冷重启，仍无法隐藏上述两项 ⇒ 该内核（2024-12 构建）的 selinux_hide 未覆盖 app_zygote 路径；
- 在「不改内核」约束下，#2/#3 属 known-limitation，模块只如实上报并给出收敛路径。

### 12.4 当前最小证据面

| 项 | 剩余证据 |
|---|---|
| #2 | 仅 u:r:ksu:s0、u:object_r:ksu_file:s0 |
| #3 | system_server execmem、zygote execmem、untrusted_app→ksu_file read |


### 12.5 Zygisk-Assistant 对照（结论：无影响）

- 安装 Zygisk-Assistant v2.1.4 并冷重启后复扫：仍为 **3 项**；
- #2 关键词不变：仍是 u:r:ksu:s0、u:object_r:ksu_file:s0（ZA 不触碰 SELinux 类型存在性）；
- #1 风险应用仍为 4 个包（ZA 不做包过滤）；#3 仍为 execmem / ksu_file 规则（ZA 不删内核 allow 规则）。
- 说明：ZA 的作用面是 Zygisk 痕迹与挂载，与当前三项不重叠；保留它对本机型这三项无收益，但对其它检测器（查 zygisk/maps）仍有价值。

