# HideSU v2.0 收尾计划书

| 项目 | 内容 |
|---|---|
| 项目名称 | HideSU 一键隐身 · 第二阶段（3 → 0 攻坚） |
| 项目代号 | HSU-2 |
| 文档版本 | v1.0 |
| 编制日期 | 2026-11-26 |
| 项目负责人 | YG |
| 当前基线 | 春秋异常 **3 项**（Pixel 9 / Android 17 / GKI 6.1.162） |
| 目标基线 | 春秋异常 **0 项**，最差 1 项（可解释残留） |
| 计划周期 | 2026-11-26 ~ 2026-12-17（3 周） |
| 前置状态 | v1.0 已交付：模块骨架 / WebUI / 56 项自检 / 依赖编排 / 一代 7→3 |

---

## 1. 摘要

v1.0 把「散装模块 + 口口相传」收敛成可一键部署、可量化、可回滚的交付物，并在真机上把春秋异常从 **7 项压到 3 项**。

v2.0 只做一件事：**拿下剩下这 3 项**。

与 v1.0 最大的不同在于——这一阶段不再靠试错。三项的判据已经全部拿到原文，其中两项的病灶已经落到具体的文件名与行号：

| 检测项 | 病灶位置 | 状态 |
|---|---|---|
| 设备取得ROOT权限/异常模块 | `KernelSU-Next/kernel/feature/selinux_hide.c:104-140` | 已定位 |
| 检测SELinux Policy时发现可疑问题 | `同上 :142-190` | 已定位 |
| 风险应用（4 包） | 用户态包可见性，无内核参与 | 已定位 |

**结论：三项皆有解，其中两项一次编译同时拿下。**

---

## 2. 现状快照

### 2.1 设备与软件栈

| 项 | 值 |
|---|---|
| 设备 | Google Pixel 9（tokay） |
| 系统 | Android 17 / 安全补丁 2026-10-05 |
| 内核 | `6.1.162-android14-Wild`（KMI android14-6.1 / gen 11 / 4K 页） |
| 内核来源 | WildKernels GKI 构建，KernelSU-Next 变体 |
| 内核侧 KSU 版本 | **33553**（`ksud debug version` 实测） |
| Root 管理 | KernelSU-Next `v3.4.2-198-g7ccf6147 (33553-6)` |
| 模块数 | 11 |
| 超级用户 | 6 |
| SUSFS | v2.4.0（GKI） |
| Zygisk | Zygisk Next 1.5.3 |
| 元模块 | Hybrid Mount 4.2.0-1815 |
| SELinux | Enforcing，policy load 由内核注入 |

### 2.2 春秋的战绩曲线

| 阶段 | 异常数 | 关键动作 |
|---|---:|---|
| 初始 | 7 | 原厂 + 全套 root 模块 |
| v1.0 第一轮 | 6 | Zygisk Next 1.4.5 → 1.5.3，消除 `magisk_file` 残留类型 |
| v1.0 第二轮 | 5 | 禁用 `zygisk_lsposed`，消除 `lsposed_file` 注入 |
| v1.0 第三轮 | **3** | TEESim → TrickyStore 换血，一次消掉 4 项：Boot Hash / Bootloader 状态 / 启动状态 / Tampered Attestation Key |

**已固化成果**：那 4 项是**结构性消除**，不依赖运行时状态，换内核、重启、重刷都不会回来。

---

## 3. 剩余三项的解剖

### 3.1 春秋的判据（原文摘录）

**卡 1 · 设备取得ROOT权限/异常模块**

```
检测到 SELinux 上下文关键词：u:r:ksu:s0,
u:object_r:ksu_file:s0, u:r:lsposed_file:s0,
u:object_r:lsposed_file:s0
SELinux status: version=1 sequence=0 enforcing=1
policyload=0 deny_unknown=1
```

**卡 2 · 检测SELinux Policy时发现可疑问题**

```
检测到可疑 SELinux 上下文/规则关键词：
system_server execmem、untrusted_app -> ksu_file
read、untrusted_app -> lsposed_file read
```

**卡 3 · 风险应用**

```
com.resukisu.resukisu, org.frknkrc44.hma_oss,
org.lsposed.manager, xzr.hkf
标签：gpi, intent, pm
```

### 3.2 为什么这些躲不掉

春秋的探针写的是 **selinuxfs 的两个可写节点**，不是查文件、不是扫进程：

| 节点 | 语义 | 春秋怎么用 |
|---|---|---|
| `/sys/fs/selinux/context` | 写入 context 字符串，返回规范化结果 | 写 `u:r:ksu:s0`，成功即判定该 type 存在 |
| `/sys/fs/selinux/access` | 写入 source/target/class，返回权限位图 | 查 `untrusted_app -> ksu_file:file read`，allowed 非零即判定规则存在 |

这两个节点读的是**内核 policydb 的内存副本**，与「有没有 su 进程在跑」「有没有模块挂载」完全无关。

> **实测佐证**：撤销 su 授权、杀掉全部 su 进程、sus_path 挂 12 条路径，命中数一字不变。
> 临时 root 之所以无效，根因就在这里——它改的是「谁在用 root」，春秋查的是「内核里有没有 root 的印记」。

### 3.3 病灶：KernelSU 已经有防护，但漏了一步

KernelSU-Next 内核里有一个完整模块 `kernel/feature/selinux_hide.c`（1563 行），它**已经接管了这两个节点**：

```c
// selinux_hide.c:529-560
selinux_write_op = find_kernel_symbol_exact("write_op");
context_write = &selinux_write_op[SEL_CONTEXT];   // → /sys/fs/selinux/context
access_write  = &selinux_write_op[SEL_ACCESS];    // → /sys/fs/selinux/access
*context_write = my_write_context;                // 整个替换
*access_write  = my_write_access;
```

也就是说春秋写入的那一刻，进的是 KernelSU 自己的函数，不是原生 `sel_write_context()`。

**但这两个函数只做了「换个地方查」，没做「结果过滤」：**

```c
// selinux_hide.c:104-130（简化）
static ssize_t my_write_context(struct file *file, char *buf, size_t size)
{
    if (likely(current_uid().val < 10000))      // 春秋 uid=10361，过闸
        return orig_context_write(file, buf, size);

    length = security_context_to_sid_with_policy(backup_sepolicy, buf, size, &sid, ...);
    if (length) goto out;                        // 查不到 → -EINVAL（canary 通过）
    length = security_sid_to_context_with_policy(backup_sepolicy, sid, &canon, &len);
    memcpy(buf, canon, len);                     // 查得到 → 原样回吐
}
```

```c
// selinux_hide.c:142-190（简化）
static ssize_t my_write_access(struct file *file, char *buf, size_t size)
{
    if (likely(current_uid().val < 10000)) return orig_access_write(file, buf, size);
    ...
    security_compute_av_user_with_policy(backup_sepolicy, ssid, tsid, tclass, &avd);
    // 直接格式化回吐 avd.allowed，不做任何过滤
}
```

**关键**：`backup_sepolicy` 是含 KernelSU 自己注入的 `ksu` / `ksu_file` 的完整策略备份。
于是「隐藏」变成了「换个地方如实回答」——春秋查什么，它就如实答什么。

---

## 4. 技术方案

### 4.1 核心补丁（约 25 行，纯内核侧）

**设计原则**：只改这两个 write handler 的**返回值**，不碰权限判定的真实路径。

| 不动的东西 | 原因 |
|---|---|
| AVC 缓存与 `avc_has_perm()` | 真实鉴权走这条，改了会全线崩 |
| policydb 本身 | `ksu` type 必须真实存在，su 才能工作 |
| 用户态 ksud / 管理器 | 零改动，无需重编 APK |

**改动点一：新增判定函数**

```c
static bool ksu_ctx_is_hidden(const char *ctx)
{
    static const char *const hidden[] = {
        "u:r:" KERNEL_SU_DOMAIN ":s0",
        "u:object_r:" KERNEL_SU_FILE ":s0",
        "lsposed_file",
        "magisk_file",
    };
    if (!ctx) return false;
    for (int i = 0; i < ARRAY_SIZE(hidden); i++)
        if (strstr(ctx, hidden[i])) return true;
    return false;
}
```

**改动点二：`my_write_context()` 的 `memcpy` 前**

```c
if (ksu_ctx_is_hidden(canon)) { length = -EINVAL; goto out; }   // 让探测方认为 type 不存在
memcpy(buf, canon, len);
```

**改动点三：`my_write_access()` 的格式化前**

```c
if (ksu_ctx_is_hidden(scon) || ksu_ctx_is_hidden(tcon)) avd.allowed = 0;   // 规则「不存在」
```

`avd.allowed = 0` 会让节点输出 `0 ffffffff ...`，春秋读到权限位图全零，判定该 allow 规则不存在。

### 4.2 预期效果

| 春秋判据 | 补丁前 | 补丁后 |
|---|---|---|
| `u:r:ksu:s0` | 存在 | **-EINVAL** |
| `u:object_r:ksu_file:s0` | 存在 | **-EINVAL** |
| `untrusted_app -> ksu_file read` | allowed 非零 | **allowed = 0** |
| 卡 1 | 异常 | **通过** |
| 卡 2 | 异常 | 视 `execmem` 而定 |

### 4.3 卡 2 的残留变量

`system_server execmem` 这条**不在 KernelSU 代码里**（整仓 grep 无 `execmem`）。它来自：

- AOSP 原生策略：`system_server` 本来就有 execmem（ART JIT 需要）；
- 或 Zygisk Next 注入的 sepolicy 补丁。

处置策略：先不预设。补丁上线后重扫，若卡 2 仍报且只剩这一条，再单独做**归因实验**（关 Zygisk Next → 重扫 → 对比）。

### 4.4 卡 3 的方案

| 包 | 用途 | 处置 |
|---|---|---|
| `org.frknkrc44.hma_oss` | HMA 应用隔离 | 卸（已由内核侧 sus_path 覆盖需求） |
| `org.lsposed.manager` | LSPosed 管理界面 | 卸（LSPosed 已禁用） |
| `xzr.hkf` | 工具类 | 卸 |
| `com.resukisu.resukisu` | 旧管理器（已由 KernelSU-Next 33553 替代） | 卸 |

四个都是非必需项，卸完卡 3 自然消失。**保留真正在用的管理器**（当前是 `com.rifsxd.ksunext`）。

---

## 5. 里程碑计划

### M5 · 基线重建（D1–D2，11/26–11/27）

| 项 | 内容 |
|---|---|
| 目标 | 在**当前这颗 Wild 内核**上重建春秋基线，确认靶子没变 |
| 动作 | 全量扫描 ×2（间隔 ≥5 分钟）、抓 3 张卡原文、记录 keyword 与项数 |
| 验收 | 异常项数与 keyword 清单落档；与 v1.0 基线差异有书面说明 |
| 风险 | 换内核后 sepolicy 注入方式不同，靶子可能位移 |

### M6 · 内核补丁（D3–D8，11/28–12/3）

| 项 | 内容 |
|---|---|
| 目标 | 卡 1 + 卡 2 归零 |
| 动作 1 | fork 的 `kernel-a14-6-1.yml` 放开 `#- Next` 选项 |
| 动作 2 | `build.yml` 在「添加 KernelSU」之后插入补丁步骤（sed 定点插入，不依赖 commit hash） |
| 动作 3 | 触发构建 → 下载 `6.1.162-android14-Next` 产物 |
| 动作 4 | `dd` 备份 boot → 刷入 → 重启验证 |
| 动作 5 | 春秋全扫 + 节点直测（app uid 下） |
| 验收 | 卡 1 通过；卡 2 通过或仅剩 `execmem` 一条；自检评分 ≥ 90 |
| 风险 | 起不来（低，同 KMI）→ `fastboot flash boot` 回滚 |

**节点直测命令**（必须在 app uid 下跑，root shell 测不出效果）：

```bash
echo u:r:ksu:s0 > /sys/fs/selinux/context      # 期望 -EINVAL
echo "u:r:untrusted_app_34:s0 u:object_r:ksu_file:s0 file" > /sys/fs/selinux/access   # 期望 allowed=0
```

### M7 · 包可见性（D9–D12，12/4–12/7）

| 项 | 内容 |
|---|---|
| 目标 | 卡 3 归零 |
| 动作 | 卸载 4 个非必需包 → 重扫 → 确认无新增 |
| 验收 | 异常项 ≤ 1 |
| 风险 | 卸载后某些隐藏能力下降（HMA 的应用隔离）→ 由内核 sus_path 补偿 |

### M8 · 收尾交付（D13–D18，12/8–12/17）

| 项 | 内容 |
|---|---|
| 目标 | 把成果固化进模块，形成可复现交付 |
| 动作 1 | 内核补丁纳入 `module/patch/`，模块安装时校验内核是否带补丁 |
| 动作 2 | `hidesu check` 增加「内核补丁存在性」探针（读 `ksud debug info` + 节点直测） |
| 动作 3 | WebUI 增加「内核层」状态卡（带补丁 / 未带补丁 / 未知） |
| 动作 4 | 回滚演练：`hidesu revert` → 确认异常回到 7 → 重新 apply |
| 验收 | 新机照做能在 30 分钟内复现 0 异常；回滚可逆性有实测记录 |

---

## 6. 风险矩阵

| 编号 | 风险 | 概率 | 影响 | 缓解 |
|---|---|---|---|---|
| R1 | 刷入后无法开机 | 低 | 高 | 事前 `dd` 备份 boot；`fastboot flash boot` 一条命令回滚；已知同 KMI 兼容 |
| R2 | 补丁导致 SELinux 行为异常 | 低 | 高 | 只改两个 write handler 返回值，不动 AVC；先在节点直测验证再刷 |
| R3 | `execmem` 残留无法消除 | 中 | 中 | 归因实验定位来源；最差接受 1 项并书面说明 |
| R4 | 春秋更新词库或换探针 | 中 | 中 | 已建立「抓原文 → 定位病灶」的方法论，可快速复现流程 |
| R5 | 内核源码分支漂移导致补丁打不上 | 中 | 低 | 用 sed 定点插入而非 git patch，容忍上下文偏移 |
| R6 | 卸载包导致功能缺失 | 低 | 低 | 逐个卸、逐个验；HMA 能力由 sus_path 补偿 |

---

## 7. 资源与前置条件

| 项 | 状态 |
|---|---|
| GitHub 账号 | ✅ `uamind`，`gh` 已登录，有 `repo` scope |
| 需要补的 scope | `workflow`（触发 Actions 用），`gh auth refresh -s workflow` |
| 内核编译 | ✅ GitHub Actions 云端，无需本地环境 |
| 设备连接 | ✅ adb 正常，root 通道通 |
| 模块工程 | ✅ `module/` 全套 + `build.sh` |
| 文档 | ✅ docs/00–12 已齐，本计划书为 14 |

---

## 8. 交付物清单

| 类别 | 交付物 | 状态 |
|---|---|---|
| 模块 | `dist/HideSU-1.0.0.zip`（28 文件） | ✅ 已交付 |
| 内核 | `6.1.162-android14-Next` + HideSU 补丁 | ⬜ M6 |
| 模块 v2 | `dist/HideSU-2.0.0.zip`（含内核补丁校验） | ⬜ M8 |
| 文档 | docs/13 病灶与补丁 · docs/14 本计划书 | 🔄 本轮 |
| 证据 | 春秋 0 项截图 + 节点直测输出 + 回滚演练记录 | ⬜ M7/M8 |

---

## 9. 决策点

需要负责人拍板的三件事：

| 编号 | 决策 | 选项 |
|---|---|---|
| D1 | 是否接受「刷定制内核」这条路径 | A. 接受（唯一到 0 的路）／B. 只做到 1 项 |
| D2 | 管理器统一到哪套 | A. KernelSU-Next 33553（当前内核配套）／B. 刷回 ReSukiSU 35262 |
| D3 | R3 若成立（execmem 消不掉）是否接受 | A. 接受 1 项并归档说明／B. 继续投入归因 |

---

## 10. 一句话总结

v1.0 证明「能压到 3」，v2.0 要证明「能压到 0」。

两者的区别不在于投入多少，而在于 v2.0 的每一步都有文件名和行号兜底——不再有猜测。
