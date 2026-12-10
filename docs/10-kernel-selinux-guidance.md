# 10 · 内核侧 SELinux 指引（对齐作者方案与 Pixel 9 实测）

> 准绳：作者文档《春秋检测项解决方案》第六节「SELinux 策略、AVC 与审计通道」
> https://mingzun09.github.io/Chunqiu-Detector-Problem-solution/language/answer_zh.md
> 本项目实测：docs/06（数据源定位）、docs/07（SUSFS 行为验证）、docs/08（selharden 实现与边界）、docs/09（Zygisk 探针）。
> 设备：Pixel 9 / tokay，Android 17（API 37），内核 6.1.162-android14-11（GKI 2.0），
> KernelSU（ksud 4.2.0-rc3-91-g7b65bde0，uapi 6）+ SUSFS v2.4.0 + Zygisk Next 1.4.5。

---

## 0. 一句话结论

1. **判据落点是「app_zygote 直接读写 raw selinuxfs + 多路读数互相校验」**，不是读 /sys/fs/selinux/policy 文件。
   这一点我们已独立复现（docs/06），与作者 4.6.2 补充段一致。
2. **本机其实有这条能力，问题是「覆盖不到」**（v1.1 勘误，见 §2.3）：`/proc/config.gz` 里确实没有
   `CONFIG_KSU_SUSFS_SELINUX_HIDE`，但 **kallsyms 里有实现符号**（`selinux_hide_feature_get/set`、`selinux_hide_handler`、
   `selinux_hide_mutex`），`ksud feature get selinux_hide` = 1 / supported —— 说明它由 KernelSU 自身的 feature handler 实现，
   不走 SUSFS 的 Kconfig 符号，**不能只用 config.gz 判定缺能力**。
   真正的缺口是作用对象与覆盖范围：目标 App 未被标记 umount（`/data/adb/ksu/.umount` 为 `{"paths":{}}`），
   且 `app_zygote` 路径实测仍能取到 `u:r:ksu:s0` / `ksu_file`。
3. **官方两条解法都要动内核**：A) 换/重编带 SUSFS selinux_hide 的内核；B) KPatch + KPM（selinux_hook / selinux_MAF_fork）。
   本机两条都不具备（无 selinux_hide；无 KPatch/KPM 运行时）。
4. **HideSU 的边界**：不碰内核，只在 selharden cap / selfcheck 里如实标红，并把「重编内核」写进变更评审为冲突项。
5. **验收判据**：装上带 selinux_hide 的内核后，selharden verify 的 SELinux residual 为空、春秋 #2/#3 消失、
   哨兵与负控仍然按预期返回（不能被「全假」骗过），su / getenforce / attestation 不回退。

---

## 1. 判据复述（作者第六节 × 我们的实测）

| 判据要素 | 作者描述（第六节） | 我们的实测（docs/06 §2、§7） |
|---|---|---|
| 执行载体 | 以 app_zygote 域进程为观测点 | com.chunqiunativecheck_zygote，u:r:app_zygote:s0:c512,c768，PPid=zygote64（1085） |
| 控制组 | 正控 / 负控 / 文件控制三组对照，任一相反即异常 | 抓到哨兵 context 写入：u:r:chunqiu_context_oracle_sentinel:s0、u:object_r:..._sentinel_file:s0 |
| raw selinuxfs | 直接写 /sys/fs/selinux/access，不走 libselinux | 抓到 3 段式写入：scon tcon tclass（无第 4 段 perms），返回 allowed 位图 |
| status 页 | 读 version / enforcing / sequence / policyload 等字段 | /sys/fs/selinux/status 20 字节 selinux_status_t；扫描期被 open 50.9 万次 / 25s |
| access seqno | 校验内核回填的 avdSeqNo / seqno | 我们的写入未带 perms 段，回包为 6 字段（allowed ... seqno），解码见 §2.6 |
| 无效上下文一致性 | 不存在的 scon/tcon/class/perm 应 EINVAL；被当成正常决策即异常 | 不存在的类型（magisk 域、xposed_data、哨兵）写 context 节点全部 EINVAL |
| 交叉比对 | raw 结果 vs libselinux（selinux_check_access / getfilecon），加扰动重测 | 目标 so 未链接 libselinux；libc 侧另有 getfilecon 类调用面，属同一判据族 |
| 判据落点 | 落在 access / status 读数一致性，不是 policy 文件内容 | 整轮扫描 policy 只被 open 1 次；净化副本 + open_redirect 后两项文案一字不变 |

结论：**我们与作者的判据认知一致**，且我们的 t1 证据更细（抓到原始探测串与哨兵名）。

---

## 2. 本机硬证据（能力缺口）

### 2.1 内核配置：10 个 SUSFS 符号，缺 SELINUX_HIDE

    $ adb shell 'su -c "zcat /proc/config.gz | grep -i SUSFS | sort"'
    CONFIG_KSU_SUSFS=y
    CONFIG_KSU_SUSFS_ENABLE_LOG=y
    CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y
    CONFIG_KSU_SUSFS_OPEN_REDIRECT=y
    CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y
    CONFIG_KSU_SUSFS_SPOOF_UNAME=y
    CONFIG_KSU_SUSFS_SUS_KSTAT=y
    CONFIG_KSU_SUSFS_SUS_MAP=y
    CONFIG_KSU_SUSFS_SUS_MOUNT=y
    CONFIG_KSU_SUSFS_SUS_PATH=y

- **没有 CONFIG_KSU_SUSFS_SELINUX_HIDE**（也没有 CONFIG_KSU_SUSFS_ENABLE_AVC_LOG_SPOOFING，但后者有 dmesg 回执，见 docs/08 §2.1）。
- 与 docs/07 §3.3、docs/08 §2.1 的三方判定一致。

### 2.2 CLI 自述：9 项特性，同样没有 selinux_hide

    $ adb shell 'su -c "/data/adb/ksu/bin/ksu_susfs show enabled_features"'
    CONFIG_KSU_SUSFS_SUS_PATH / SUS_MOUNT / SUS_KSTAT / SPOOF_UNAME / ENABLE_LOG
    CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS / SPOOF_CMDLINE_OR_BOOTCONFIG
    CONFIG_KSU_SUSFS_OPEN_REDIRECT / SUS_MAP

ksu_susfs --help 与 ksud susfs --help 的子命令表（17 项）里**没有** selinux_hide 相关项。

### 2.3 关键矛盾：ksud feature 说 enabled + supported，但没有任何实现面

    $ adb shell 'su -c "/data/adb/ksu/bin/ksud feature list"' | grep -i selinux
    [ENABLED (1)] selinux_hide (ID=4)
        SELinux Hide - sanitize /sys/fs/selinux access results for app UIDs

    $ adb shell 'su -c "/data/adb/ksu/bin/ksud feature get selinux_hide"'
    Feature: selinux_hide (4)
    Value: 1
    Status: enabled

    $ adb shell 'su -c "/data/adb/ksu/bin/ksud feature check selinux_hide"'
    supported

**v1.1 勘误（2026-11-26，用户指出后复核）**：本文档 v1.0 曾判定为「记账式 enabled」，该结论**撤回**。
复核 kallsyms 后确认内核**实现了**该 feature：

    $ adb shell su -c 'grep -iE "selinux_hide" /proc/kallsyms'
    selinux_hide_feature_get
    selinux_hide_feature_set
    selinux_hide_handler
    selinux_hide_mutex

| 证据面 | 读数 | 结论 |
|---|---|---|
| ksud feature 表 | selinux_hide = 1 (enabled)，check=supported | 能力位已置 |
| **/proc/kallsyms** | selinux_hide_feature_get/set、selinux_hide_handler、selinux_hide_mutex | **内核确有实现**（v1.0 漏判） |
| /proc/config.gz | 无 CONFIG_KSU_SUSFS_SELINUX_HIDE | 该 feature 由 KernelSU 自身 handler 实现，不走 SUSFS Kconfig，**不能作为缺失证据** |
| **实测效果** | app_zygote 仍拿到 u:r:ksu:s0、u:object_r:ksu_file:s0；access 查询返回 allowed=ffffffff | 能力在、**覆盖不到**，属作用域/作用对象问题 |

> 修正后的判定口径：**符号（有实现）→ 开关（已启用）→ 作用对象（是否覆盖目标）→ 实测效果**。
> 本机前三段成立，第四段为否——所以下一刀应切「覆盖」，而不是「换内核」。

### 2.4 没有 KPM / KernelPatch 运行时

    ls -d /data/adb/kp /data/adb/kpatch /data/adb/kpm            -> 均不存在
    ls -d /sys/kernel/kpatch /sys/module/kpatch /sys/kernel/kpm -> 均不存在
    grep -iE 'kpatch|kpm' /proc/kallsyms                        -> 仅 pcie_set_clkpm / clkpm_show 等无关符号
    ls /data/adb/modules -> devmask hidesu_oneshot hma_oss_zygisk hybrid_mount pathmask
                            playintegrityfix teesim tricky_store zygisk_lsposed zygisksu
    cat /proc/sys/kernel/modules_disabled -> 0

说明：modules_disabled=0 只是「允许 insmod」，**不等于**有 KPatch/KPM 运行时；
KPM 需要 KernelPatch（嵌入内核或由 KPM-Manager / KPatch-Next 提供），本机两者都没有。

### 2.5 版本基线（给重编内核的人）

| 项 | 值 |
|---|---|
| 设备 / Android | Pixel 9 tokay / Android 17（API 37.1） |
| 内核 | 6.1.162-android14-11-gc66421b170aba-ab10022711-4k（**GKI 2.0**） |
| Root | KernelSU 系（ksud 4.2.0-rc3-91-g7b65bde0，uapi 6），su 域 u:r:ksu:s0 |
| SUSFS | v2.4.0（susfs4ksu），特性见 §2.1 |
| Zygisk | Zygisk Next 1.4.5（836-b13d58a） |
| 目标 App | 春秋 Native check-Eros 4.6.3（com.chunqiunativecheck，uid 10361） |

### 2.6 一条解码注记（给实现 selinux_hide 的人）

我们抓到的 access 写入是 **3 段**（scon tcon tclass），内核回包形如
ffffffff ffffffff 0 ffffffff 1 0（allowed / 另一组位图 / ... / seqno）。
作者文档提到校验 avdSeqNo —— 我们的样本末两位 1 0 与序号相关，但未做逐字段标定，
**实现对齐时需用已知 allow/deny 的二元组先标定一次回包字段顺序**（docs/06 §7 已列为未决项 3）。

---

## 3. 官方两条解法 × 本机缺口

### 3.1 路线 A：换 / 重编带 SUSFS SELINUX_HIDE 的内核

作者要求（第六节原文要点）：

- KernelSU 系升级到最新版本并开启「隐藏 SELinux 修改」；**需重新修补镜像或重新免解后重启**；
- 原版 KernelSU 仅支持 **GKI2** 内核（我们正是 GKI 2.0，符合）；APatch 系 4.19+。

本机缺口与落地步骤：

| 步骤 | 现状 | 需要的动作 |
|---|---|---|
| 内核源码打 susfs4ksu 补丁 | 已打（v2.4.0） | 无需变更 |
| 打开 CONFIG_KSU_SUSFS_SELINUX_HIDE | **未开** | 修改 defconfig / 片段配置 |
| 重编内核 + 生成 boot/init_boot | 现有 boot 是已 patch 的 KSU 镜像 | 需按 KSU 的 boot-patch 流程重做一次 |
| 刷入并重启 | — | 一次冷重启（会清掉运行期 SUSFS 标记，正好回到干净基线） |
| 复核 attestation | 我们靠 TrickyStore 维持四项绿 | 重刷 boot 后需重新确认 verifiedBootHash / 密钥链未被破坏 |

**风险**：改 boot 链属不可回滚操作（至少需要备份原始镜像）；与用户「不重启/不刷机」约束冲突；
若新内核的 KSU 版本变化，Zygisk Next / LSPosed / TEESim 的兼容性都要重测。

### 3.2 路线 B：KPM（selinux_hook / selinux_MAF_fork）

作者要求（第六节原文要点）：

- 两种模块：原版 selinux_hook（= selinux_magisk_access_filter）与 selinux_MAF_fork；
- magisk_access_filter：KernelSU 系 / APatch 系，理论 4.9+（4.9/4.14 有风险）；
- MAF_fork：专注 Magisk 系（需 Magisk 特定 commit），KSU/APatch 亦可用，4.19+ 与部分 4.14；
- **KernelSU 系与 Magisk 系必须「嵌入」才能生效**（APatch 安装模式可生效）；
- Magisk 系需先装 KPM 支持：KPatch-Next-EXP / KPM-Manager / KPatch-Next；
- **build-in KernelPatch 的内核不能用此类模块**（KPM 嵌入模式实现不同）。

本机缺口：

| 依赖 | 现状 | 结论 |
|---|---|---|
| KPatch / KernelPatch 运行时 | 无（§2.4） | 需先装 KPM 支持层 |
| KPM 管理器 | 无 | 需装并接管模块加载 |
| 内核侧 KPM 嵌入能力 | 未见 | 需先确认该内核是否支持嵌入；build-in KernelPatch 场景明确不可用 |
| 回滚路径 | 无现成方案 | KPM 卸载/重装都要重启，出错时只能重刷 boot |

**结论**：路线 B 在本机同样是「动内核」，且依赖链更长（KPatch → KPM → selinux_hook），失败模式更难回滚。

### 3.3 两条路线成本对照

| 维度 | A：重编内核开 selinux_hide | B：KPatch + KPM |
|---|---|---|
| 需要重编内核 | 是 | 否（但要内核侧嵌入支持 / KPatch） |
| 需要刷 boot | 是 | 否（但需装 KPatch 运行时并重启） |
| 回滚难度 | 高（备份 boot 后可回刷） | 中高（依赖链多） |
| 与现有栈兼容性 | 需重测 Zygisk/LSPosed/TEESim | 需重测 KPM 与 KSU 版本耦合 |
| 是否触及 attestation 方案 | 是（boot 变 → 需重新对齐 bootconfig / TrickyStore） | 否（boot 不变） |

---

## 4. 边界：本模块不碰内核（写进变更评审）

**三条红线**（任一被突破即视为超出本项目非目标）：

1. 不修改内核源码/内核配置，不重编内核；
2. 不刷写 boot / init_boot / vbmeta，不改启动链；
3. 不引入 KPatch / KPM / 任何内核模块运行时依赖。

**HideSU 只做这三件事**：

| 动作 | 落点 | 说明 |
|---|---|---|
| 能力如实上报 | hidesu selharden cap [--json] | 三方判定：特性表 / 内核配置 / 运行回执；缺一即 not-compiled / cli-confirmed / unknown |
| 现状如实标红 | selfcheck S01（SELinux 类型遮蔽，权重 0）、S06（oracle 暴露面，权重 0） | 只上报不计分，不让内核面污染「模块健康度」 |
| 证据留档 | docs/06 §2、docs/07 §3.3、docs/09 §7 | 后续换内核时可直接对照验收 |

**变更评审条款（建议原文入档）**：

> 任何「重编内核 / 刷 boot / 安装 KPatch+KPM」的提议，均与本项目「用户态模块 + 不重启设备 + 不动启动链」的定位冲突，
> 需单独立项评审，并在评审中给出：原始 boot 备份、回滚脚本、attestation 复核计划、以及「若失败如何恢复 3 项基线」的说明。
> 在此之前，**#2 / #3 一律标记为 known-limitation（内核面），不得在文档、CLI 输出或 UI 中宣称已修复**。

**明确不做的两件事**：

- 不把 ksud feature 的 selinux_hide=enabled 当作「已支持」（§2.3）；
- 不用 selharden 的 sus_path / bootconfig / open_redirect 去「顺带解释」#2/#3（docs/07 §3.2 已证伪）。

---

## 5. 验收判据（装上带 selinux_hide 的内核后，逐条可执行）

### 5.1 能力面

    $ adb shell 'su -c "hidesu selharden cap --json"'
    # 期望：selinux_hide = supported；cap 的 kernel_config 段出现 CONFIG_KSU_SUSFS_SELINUX_HIDE=y
    $ adb shell 'su -c "zcat /proc/config.gz | grep SELINUX_HIDE"'
    CONFIG_KSU_SUSFS_SELINUX_HIDE=y

### 5.2 residual 为空（项目口径）

    $ adb shell 'su -c "hidesu selharden verify --json"'
    # 期望：SELinux 相关 residual 为空数组（不再出现 u:r:ksu:s0 / untrusted_app -> ksu_file read 之类）
    $ adb shell 'su -c "hidesu selharden status --json"'
    # 期望：selinux 段 verdict=on，且不带 known-limitation 标记

### 5.3 oracle 视野（关键，必须在 app_zygote 域观察）

| 探测 | 期望（已遮蔽） | 反例（未遮蔽 / 被伪造成全假） |
|---|---|---|
| context: u:r:ksu:s0、u:object_r:ksu_file:s0、u:r:magisk_file:s0、u:object_r:lsposed_file:s0 | 全部 **EINVAL** | 返回 0 = 未遮蔽 |
| access: untrusted_app × ksu_file（class 6）、untrusted_app × lsposed_file（class 6） | allowed = **0** | allowed=ffffffff = 未遮蔽 |
| 正控：u:object_r:system_data_file:s0 | 仍然 **有效（rc=0）** | 返回 EINVAL = 遮蔽过头，会被判 oracle 不可信 |
| 哨兵：u:r:chunqiu_context_oracle_sentinel:s0 | 仍然 **EINVAL** | 返回 0 = 被反 hook 检测到 |
| 动态金丝雀：u:r:chunqiu_oracle_<pid>_<ts>:s0 | 仍然 **EINVAL** | 返回 0 = 同上 |

复现命令（root 侧近似；最终判定仍以 app_zygote 视野为准）：

    $ adb shell 'su -c "
        for c in u:r:ksu:s0 u:object_r:ksu_file:s0 u:object_r:system_data_file:s0 \
                 u:r:chunqiu_context_oracle_sentinel:s0; do \
          printf %s \"$c\" > /sys/fs/selinux/context && echo \"$c OK\" || echo \"$c EINVAL\"; \
        done"'
    $ adb shell 'su -c "
        exec 3<>/sys/fs/selinux/access; \
        printf %s \"u:r:untrusted_app:s0 u:object_r:ksu_file:s0 6\" >&3; \
        head -c 48 <&3; exec 3>&-"'

### 5.4 春秋侧

- 连续 2 次完整扫描（178/178 结束、出现 System compromised 后读计数）；
- 期望：#2「设备取得ROOT权限/异常模块」与 #3「检测SELinux Policy时发现可疑问题」**消失**，剩余项仅 #1「风险应用」；
- 不允许出现新的 SELinux 相关异常（例如 oracle 不可信 / 状态异常 / 存在模块修改春秋）。

### 5.5 回归（不能为了遮蔽把别的东西弄坏）

| 项 | 期望 |
|---|---|
| getenforce | Enforcing |
| su -c id | uid=0 context=u:r:ksu:s0 |
| attestation 四项（Boot Hash / Bootloader / 启动状态 / Tampered Key） | 仍为绿 |
| 挂载类项 | 不新增（尤其 LSPosed dex2oat 运行期 bind mount 那条） |
| selharden 其它子命令 | apply/verify/revert 幂等与回滚语义不变 |

### 5.6 失败判据（出现任一条即视为未生效）

1. §5.3 的正控被误伤（system_data_file 变 EINVAL）→ 遮蔽过头，会引入新异常；
2. §5.3 的哨兵/金丝雀返回 0 → 被判 oracle 不可信；
3. residual 非空，或 status 仍标 known-limitation；
4. 春秋出现新的 SELinux 相关异常，或 #2/#3 仍在。

---

## 6. 在重编内核之前：现状处置

1. **#2/#3 记为 known-limitation（内核面）**：selfcheck S01/S06 保持 warn，权重 0，不扣分、不掩盖；
2. **证据链保留**：docs/06（数据源 + 原始探测串）、docs/07 §3.3（能力空缺）、docs/09（用户态覆盖面 4/7）、本文件（缺口与验收）；
3. **用户态补集只作过渡**：t8 已证 Zygisk 模块能跑进 com.chunqiunativecheck_zygote（stage=postApp，api=4），
   但 :apd（app_zygote 的孙进程）与 :nms（nativeService）无探针行 ⇒ 覆盖面 4/7，
   且要面对哨兵/金丝雀与 raw vs libc 交叉比对，**不作为主方案**（详见 docs/09 §0、§7）；
4. **对外口径**：模块 README / status 输出统一写「SELinux 面需内核支持；本模块只做能力上报与痕迹收敛」。

---

## 7. 复现命令清单

    # 1) 内核配置面
    adb shell 'su -c "zcat /proc/config.gz | grep -i SUSFS | sort"'
    adb shell 'su -c "zcat /proc/config.gz | grep -iE \"SELINUX_HIDE|AVC_LOG\""'

    # 2) CLI 自述面
    adb shell 'su -c "/data/adb/ksu/bin/ksu_susfs show enabled_features"'
    adb shell 'su -c "/data/adb/ksu/bin/ksu_susfs --help"'
    adb shell 'su -c "/data/adb/ksu/bin/ksud susfs --help"'

    # 3) ksud feature 三段对照
    adb shell 'su -c "/data/adb/ksu/bin/ksud feature list" | grep -i selinux'
    adb shell 'su -c "/data/adb/ksu/bin/ksud feature get selinux_hide"'
    adb shell 'su -c "/data/adb/ksu/bin/ksud feature check selinux_hide"'

    # 4) KPM/KPatch 存在性
    adb shell 'su -c "ls -d /data/adb/kp /data/adb/kpatch /data/adb/kpm /sys/kernel/kpatch 2>&1"'
    adb shell 'su -c "grep -iE \"kpatch|kpm\" /proc/kallsyms | head"'

    # 5) 实测 oracle 视野（见 §5.3）
    # 6) 春秋扫描基线（见 §5.4）

---

## 8. 与作者文档的对齐 / 差异

| 条目 | 作者（4.6.2） | 我们（4.6.3 实测） | 处理 |
|---|---|---|---|
| 判据落点 | app_zygote 读写 raw selinuxfs，与 libselinux 交叉 | 一致（额外抓到原始探测串与哨兵名） | 直接对齐 |
| access 查询 | 写 access 并校验 avdSeqNo | 我们的写入为 3 段，回包 6 字段；seqno 字段未逐位标定 | §2.6 标注为待标定项 |
| 解法 A | 升级 KSU / 开「隐藏 SELinux 修改」/ 重编内核 | 本机缺 CONFIG_KSU_SUSFS_SELINUX_HIDE | §3.1 |
| 解法 B | KPM（selinux_hook / MAF_fork，需 KPatch） | 本机无 KPatch/KPM | §3.2 |
| 边界 | 未讨论 | 本模块不碰内核，只标红 | §4 |

---

## 9. 参考

- 作者文档第六节：https://mingzun09.github.io/Chunqiu-Detector-Problem-solution/language/answer_zh.md
- docs/06-selinux检测面分析.md（数据源定位、原始探测串、金丝雀机制）
- docs/07-验证记录.md §3.2/§3.3（open_redirect 无效、selinux_hide 内核不具备）
- docs/08-selharden-实现与边界.md §2（三方能力判定）、§7（S01/S06）
- docs/09-zygisk探针验证.md §0/§7（用户态覆盖面 4/7）
