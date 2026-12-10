# 16 · Xposed 框架选型实测：LSPosed v1.9.2 与 Vector v2.2（C3 / t10）

> 本文先记录 LSPosed v1.9.2（官方线）的失败结论，再补测 Vector v2.2（JingMatrix 线，声明支持 Android 8.1~17）。两套框架都在同一台真机、同一套判据下取证。

| 项目 | 内容 |
|---|---|
| 任务 | t10 — LSPosed 启用与影响评估（决策 C3：装且启用） |
| 执行 | verifier（真机验证） |
| 取证时间 | 2026-11-27 09:34 – 09:45（基线两轮 + 启用后一轮） |
| 设备 | Redmi 2510DRK44C（annibale），Android 16 / SDK 36，内核 6.6.77-android15-Wild |
| Root | KernelSU 3.4.2（uapi 6）+ SUSFS v2.4.0 |
| Zygisk | Zygisk Next 1.5.3（zygisksu） |
| 检测器 | 春秋 Native check-Eros 4.6.3（Build 76，com.chunqiunativecheck） |
| 被测组件 | LSPosed v1.9.2 (7024) zygisk 官方 release，sha256 `0ebc6bcb465d1c4b44b7220ab5f0252e6b4eb7fe43da74650476d2798bb29622` |

---

## 0. 结论摘要（先给数）

| 状态 | 春秋异常项 | 变化 |
|---|---:|---|
| 基线（未装 LSPosed） | **6** | —（两轮复现：09:34 / 09:41） |
| 启用 LSPosed v1.9.2 后 | **7** | **+1，新增「发现Found property(1)」** |

- **② `lsposed_file` 关键词：没有回来。** SELinux policy 里 `strings /sys/fs/selinux/policy | grep -c lsposed_file` = **0**；春秋第 3 项关键词与基线**逐字一致**，仍只有 `u:r:ksu:s0, u:object_r:ksu_file:s0`。
- **③ 最小补偿**：新增项来自 lspd 全局写入的 `persist.logd.size` / `.crash` / `.main` 属性（非 scope、非注入面）。用 service.d 脚本把这四个属性置空即可消除该项，机制已在本机验证（重启后 `getprop` 为空）。
- **C3 判定：v1.9.2 在本机（Android 16）不可行。** 框架能在 zygote 里加载（`lspd` + `zn-zygisk-companion64 zygisk_lsposed` 常驻），但 **LSPosed 管理器 2/2 次启动即 SIGSEGV 崩溃**（栈在 `/data/adb/modules/zygisk_lsposed/zygisk/arm64-v8a.so`），且其 **dex2oat wrapper 链接失败**（`CANNOT LINK EXECUTABLE dex2oat64: library "libartpalette.so" not found`）。模块自述支持上限 Android 8.1 ~ 14，与本机 Android 16 相符地不兼容；无管理器 = 无法启用模块/配置作用域，等于装上也没用。

- **补测结论（Vector v2.2）**：LSPosed 的活跃分支 Vector v2.2 在 Android 16 上**可用**（管理器正常、能启用模块并保存作用域），但代价是春秋 **+2 项**（异常进程 / Found ksu/免解设备）并在 ROOT 项多报 `u:r:xposed_data:s0, u:object_r:xposed_data:s0`；详见 §9、§10。

> 口径提醒：本轮取证时 **TrickyStore 处于禁用状态**（`/data/adb/modules/tricky_store/disable` 存在，证明链不工作），HMA-OSS 尚未初始化。因此「6」是**残缺环境**的基线，绝对值不代表最终状态；本报告只对**同一环境下的 A/B 差值（6 → 7）**负责。config-eng 的 t6（启用 TrickyStore）完成后，绝对项数需在 t11 复测。

---

## 1. 环境与前提（必须连同数字一起引用）

| 事实 | 取证时的状态 | 影响 |
|---|---|---|
| TrickyStore | **禁用**（`disable` 文件存在） | Bootloader / 启动状态 / 证明链类异常会回来，基线不可能为 0 |
| HMA-OSS | 未初始化（09:53 才由 t5 首次拉起） | 基线 6 项里含「风险应用 org.frknkrc4…, xzr.hkf」 |
| USB 调试 | 开启（adb 取证必需） | 固定贡献 1 项「USB 调试已开启」 |
| 取证窗口 | 09:34–09:45 | 09:53 t5 初始化 HMA、09:54 有人跑 stage 引擎，之后数字不再可比 |

---

## 2. 基线（未装 LSPosed）：6 项

![基线 6 项](assets/t10-baseline-summary-6.png)
![基线 6 项展开](assets/t10-baseline-expanded-6.png)

| # | 检测项 | 说明 |
|---|---|---|
| 1 | USB 调试已开启 | `adb_enabled=1`（取证通道本身） |
| 2 | 风险应用 | `org.frknkrc44.hma_oss [gpi,intent,pm]`、`xzr.hkf [pm]` |
| 3 | 设备取得ROOT权限/异常模块 | `检测到 SELinux 上下文关键词：u:r:ksu:s0, u:object_r:ksu_file:s0`（**无 lsposed_file**） |
| 4 | 检测SELinux Policy时发现可疑问题 | `untrusted_app -> ksu_file read` |
| 5 | Bootloader 解锁 | 真解锁设备 + TrickyStore 禁用 |
| 6 | 启动状态异常 | 同上 |

### 2.1 基线的 SELinux 关键词（逐字）

![基线 SELinux 关键词](assets/t10-baseline-selinux-keywords.png)
![基线 SELinux Policy 规则](assets/t10-baseline-selinux-policy.png)

```
检测到 SELinux 上下文关键词：u:r:ksu:s0, u:object_r:ksu_file:s0
SELinux status: version=1 sequence=0 enforcing=1 policyload=0 deny_unknown=1
```

```
adb shell 'su -c "strings /sys/fs/selinux/policy | grep -c lsposed_file"'   # → 0
adb shell 'su -c "strings /sys/fs/selinux/policy | grep -c ksu_file"'       # → 1
```

---

## 3. 安装与启用（v1.9.2 zygisk）

```sh
curl -L -o LSPosed-v1.9.2-7024-zygisk-release.zip \
  https://github.com/LSPosed/LSPosed/releases/download/v1.9.2/LSPosed-v1.9.2-7024-zygisk-release.zip
shasum -a 256 LSPosed-v1.9.2-7024-zygisk-release.zip   # 0ebc6bcb…9622（与 catalog 一致）
adb push LSPosed-v1.9.2-7024-zygisk-release.zip /data/local/tmp/lsposed.zip
adb shell 'su -c "ksud module install /data/local/tmp/lsposed.zip"'   # Module installed successfully!
adb reboot                                                             # 加载（非 soft-reboot，见 §3.2 说明）
```

### 3.1 加载结果：框架在 Android 16 上「能起来」

```
/data/adb/modules/zygisk_lsposed/  (module.prop + daemon + daemon.apk + manager.apk + framework + zygisk/)
ps -A | grep -E 'lspd|zygisk_lsposed'
  system  1683     1  … S lspd
  root   27394     1  … S zn-zygisk-companion64 zygisk_lsposed
/data/adb/lspd/log/verbose_*.log:
  I/LSPosed  ZygiskCompanion: welcome to LSPosed!
  I/LSPosed  ZygiskCompanion: version v1.9.2 (7024)
  I/LSPosed  skip injecting into com.chunqiunativecheck:msi:…MountScanProbeService because it's isolated
```

- 模块目录**未**出现 `disable`，KernelSU 正常应用了模块。
- 说明：安装用 `ksud module install` + **整机重启**（不是软重启）——本轮还要让 LSPosed 的 zygisk 伴生进程、daemon、以及 dex2oat wrapper 走完整开机路径，软重启不足以判定兼容性。

### 3.2 管理器不可用（v1.9.2 在 Android 16 的硬伤）

安装模块内自带的 `manager.apk`（`org.lsposed.manager`）后，**两次启动均立即崩溃**：

```
F libc  : Fatal signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x0 in tid … (lsposed.manager)
F DEBUG : Cmdline: usap64 … name: lsposed.manager  >>> usap64
F DEBUG : #00 __strlen_aarch64
F DEBUG : #01 /data/adb/modules/zygisk_lsposed/zygisk/arm64-v8a.so
```

同时 dex2oat 拦截链路直接坏掉：

```
F linker : CANNOT LINK EXECUTABLE "/apex/com.android.art/bin/dex2oat64":
           library "libartpalette.so" not found: needed by main executable
F LSPosedDex2Oat : Check mount failed for /apex/com.android.art/bin/dex2oat32
```

原始日志摘录见 [t10-lsposed192-runtime-crash.txt](assets/t10-lsposed192-runtime-crash.txt)。

→ **没有可用的管理器，就没有「启用模块/作用域」的入口**；v1.9.2 在 Android 16 上只能算「装上了、进程在」，不能算可用。

---

## 4. 启用后的春秋结果：7 项

![启用后 7 项](assets/t10-lsposed192-summary-7.png)
![启用后 7 项展开](assets/t10-lsposed192-expanded-7.png)

新增的第 7 项：**「发现Found property(1)」**（该卡片在 UI 上无详情面板，需按检测项定义归因，见 §4.1）。

### 4.1 新增项归因：lspd 写入 `persist.logd.size*`

春秋官方检测说明对 **Found property** 的定义：检查 `persist.logd.size` / `persist.logd.size.crash` / `persist.logd.size.system` / `persist.logd.size.main` **是否非空**（非空即命中）。

本机证据链：

1. LSPosed `daemon.apk` 内**含这四个属性名**（`strings daemon.apk | grep logd.size` → `persist.logd.size` / `.crash` / `.main`）；
2. 开机后 `getprop` 出现 `persist.logd.size=-1`、`persist.logd.size.crash=-1`、`persist.logd.size.main=-1`（lspd 启动阶段写入，并触发 `logd-reinit`，kmsg 可见 `init: Processed ctl.start for 'logd-reinit' from pid: 2909 (lspd)`）；
3. 基线（09:34/09:41）同一检测器无此项，装 LSPosed 重启后（09:43）出现。

→ 该项与 **scope / 注入 / `lsposed_file` 都无关**，是框架 daemon 的**全局属性写入**，这也是为什么「scope 排除」对这条无效。

### 4.2 `lsposed_file` 关键词：未回来

![启用后 SELinux 关键词（与基线一致）](assets/t10-lsposed192-selinux-keywords.png)

```
检测到 SELinux 上下文关键词：u:r:ksu:s0, u:object_r:ksu_file:s0      # 与基线逐字一致
adb shell 'su -c "strings /sys/fs/selinux/policy | grep -c lsposed_file"'   # → 0
```

原因：v1.9.2 的 `sepolicy.rule` 只有一行 `allow dex2oat dex2oat_exec file execute_no_trans`，**不声明 `lsposed_file` 类型**。Pixel 9 上出现的 `lsposed_file` 来自当时所用 LSPosed 2.x（JingMatrix 线）的 sepolicy，不是 v1.9.2。

### 4.3 同一项内的说明文字变化（项数不变）

第 4 项由 `untrusted_app -> ksu_file read` 变为：

```
检测到可疑 SELinux 上下文/规则关键词：system_server execmem、untrusted_app -> ksu_file read
```

换句话说：**项数只 +1（Found property）**，SELinux 侧是「同一项说明变长」，没有新增项。

---

## 5. 最小补偿方案（③）

| 方案 | 做法 | 本机验证情况 | 评价 |
|---|---|---|---|
| **A. 不装（C1）** | 移除/禁用模块，回到基线 6 项 | 基线即本状态 | **推荐**：v1.9.2 管理器崩溃，装上没有使用价值 |
| **B. 属性置空脚本** | `/data/adb/service.d/99-lsposed-logd-props.sh`：`setprop persist.logd.size ""`（四个属性） | 机制已验证：重启后 `getprop` 四值均为空 | 只解决 Found property；不解决管理器崩溃 |
| C. scope 排除 | 不把检测器加入任何模块作用域 | 本轮本来就没有任何 LSPosed 模块、scope 为空，仍 +1 | **无效**：该项与 scope 无关 |
| D. 换框架 | 声明支持 Android 8.1~17 的 Xposed 兼容框架（JingMatrix 线已改名 **Vector v2.2**，modid `zygisk_vector`，sha256 `9ee83235…f79cc`） | 未在本次任务验证 | 若必须用 hook 框架，走这条；不要用 v1.9.2 硬上 |

### 5.1 补偿脚本（B 方案的原文）

```sh
#!/system/bin/sh
# t10: LSPosed lspd 会写 persist.logd.size* → 春秋 "Found property"
sleep 8
setprop persist.logd.size ""
setprop persist.logd.size.crash ""
setprop persist.logd.size.system ""
setprop persist.logd.size.main ""
```

⚠️ **不要用 `resetprop -p --delete` 强删**：本机实测会留下属性区空洞，春秋反而多报一项 **「Property Modified(3)」**（项数仍是 7，但换成了更难看的一类）。必须用 `setprop` 置空，并放在 service.d 里早于检测器启动执行（社区 `Found property.sh` 同法）。

### 5.2 补偿后项数为什么没有定论

09:51 重启加载补偿脚本后，t5 在 **09:53 首次拉起 HMA-OSS**（生成 `/data/misc/hide_my_applist_xqsvrtsefwguucuw`），09:54 又有 stage 引擎在跑（`/data/adb/hidesu/state/stage` 显示 `STAGE=S3 / STAGE_STATUS=aborted`）。环境在补偿复扫前被并发改动，09:55 的扫描为 **8 项**（含 HMA 初始化带来的新项），**不能**当作「补偿后 = 6」的证据。补偿机制成立，项数结论留给 t6 完成后的 t11 受控复测。

---

## 6. 判定（C3）

| 判定项 | 结果 |
|---|---|
| v1.9.2 是否能在 Android 16 加载 | **能**（lspd + zygisk companion 常驻） |
| v1.9.2 是否可用（能配置/启用模块） | **不能**（管理器 2/2 崩溃；dex2oat wrapper 链接失败） |
| 启用后春秋几项 | **7 项**（基线 6，+1「Found property」） |
| `lsposed_file` 是否回来 | **否**（policy 0 命中，关键词与基线逐字一致） |
| C3（v1.9.2 装且启用）是否成立 | **不成立 / 不可行**：能装能加载，但管理器不可用，属「装了也没法用」 |

**给决策的一句话**：C3 在 v1.9.2 上不成立，不要为了「装上」而牺牲可用性；若确需 Xposed 能力，改用声明支持 Android 16/17 的框架（Vector v2.2）单独评估；否则按 C1（不装）收口。

---

## 7. 证据索引

| 文件 | 内容 |
|---|---|
| [t10-baseline-summary-6.png](assets/t10-baseline-summary-6.png) | 基线 6 项（09:41） |
| [t10-baseline-expanded-6.png](assets/t10-baseline-expanded-6.png) | 基线 6 项展开（六项名称） |
| [t10-baseline-selinux-keywords.png](assets/t10-baseline-selinux-keywords.png) | 基线第 3 项关键词（无 lsposed_file） |
| [t10-baseline-selinux-policy.png](assets/t10-baseline-selinux-policy.png) | 基线第 4 项规则 |
| [t10-lsposed192-summary-7.png](assets/t10-lsposed192-summary-7.png) | 启用后 7 项（09:44） |
| [t10-lsposed192-expanded-7.png](assets/t10-lsposed192-expanded-7.png) | 启用后 7 项展开（含 Found property） |
| [t10-lsposed192-found-property.png](assets/t10-lsposed192-found-property.png) | 「发现Found property(1)」卡片 |
| [t10-lsposed192-selinux-keywords.png](assets/t10-lsposed192-selinux-keywords.png) | 启用后第 3 项关键词（与基线一致） |
| [t10-lsposed192-runtime-crash.txt](assets/t10-lsposed192-runtime-crash.txt) | manager SIGSEGV / dex2oat 链接失败 logcat 摘录 |
| [t10-lsposed192-props.txt](assets/t10-lsposed192-props.txt) | 启用后全量 getprop（3176 行） |
| [t10-vector-manager-active.png](assets/t10-vector-manager-active.png) | Vector 管理器「已激活 / 2.2 (3080) · API 102」 |
| [t10-vector-module-enabled.png](assets/t10-vector-module-enabled.png) | Vector 模块已启用（1/1） |
| [t10-vector-scope-saved.png](assets/t10-vector-scope-saved.png) | 作用域保存（com.xiaomi.scanner） |
| [t10-vector-disabled-expanded-5.png](assets/t10-vector-disabled-expanded-5.png) | Vector 停用：5 项（t6 后基线） |
| [t10-vector-on-7.png](assets/t10-vector-on-7.png) | Vector 启用：7 项 |
| [t10-vector-enabled-expanded-8.png](assets/t10-vector-enabled-expanded-8.png) | Vector 启用：明细（含异常进程 / Found ksu） |
| [t10-vector-xposed-keywords.png](assets/t10-vector-xposed-keywords.png) | Vector 启用后 ROOT 项关键词（含 xposed_data） |

---

## 8. 设备遗留状态与回滚

| 项 | 现状（09:58 已清理） | 说明 |
|---|---|---|
| LSPosed 模块 | **已删除** `/data/adb/modules/zygisk_lsposed` 与 `modules_update` 副本 | 按判定不保留；下次重启后 lspd 彻底消失（当前进程仍在内存） |
| LSPosed 管理器 | **已卸载** `org.lsposed.manager` | — |
| 补偿脚本 | **已删除**（`/data/adb/service.d/99-lsposed-logd-props.sh`） | 脚本原文保留在 §5.1 |
| `persist.logd.size*` | 当前为空（脚本最后一次执行结果） | 模块已删，不会再被写回 |
| TrickyStore | 仍禁用（t6 的事） | config-eng t6 |

> 如需复现：LSPosed zip 缓存在 `.cache/dl/lsposed/LSPosed-v1.9.2-7024-zygisk-release.zip`（sha256 `0ebc6bcb…9622`，与 catalog 一致），`ksud module install` + 重启即可回到本文的「7 项」状态。

> 并发记录：09:53 起 t5 在设备上初始化 HMA-OSS，09:54 有 stage 引擎运行（`STAGE=S3`）；本报告的项数结论只覆盖 09:34–09:45 的受控窗口。

---

## 9. 补测：Vector v2.2（JingMatrix 线）——LSPosed 的活跃分支

> 背景：v1.9.2 判定不可行后，按 captain 指示补测「声明支持 Android 8.1~17」的 Vector v2.2，作为 C3 唯一还站得住的路径。

| 项目 | 内容 |
|---|---|
| 包 | `Vector-v2.2-3080-Release.zip`，modid `zygisk_vector`，version v2.2 (3080-88f8e1fa-JingMatrix-Vector) |
| sha256 | `9ee8323575d615f7b3f1076ff60b2a63a49390ef11881b52632311a37f6f79cc` |
| 来源 | `https://github.com/JingMatrix/Vector/releases/download/v2.2/Vector-v2.2-3080-Release.zip`（JingMatrix/LSPosed 仓库已改名为 Vector） |
| 管理器 | `org.matrix.vector.manager`（模块自带 manager.apk，`pm install` 后可启动） |
| sepolicy.rule | 声明 `xposed_file` / `xposed_data` 两个类型（**不是** lsposed_file） |

### 9.1 加载：通过

```sh
adb push Vector-v2.2-3080-Release.zip /data/local/tmp/vector.zip
adb shell 'su -c "ksud module install /data/local/tmp/vector.zip"'   # Welcome to Vector! / Module installed successfully!
adb reboot
```

- `/data/adb/modules/zygisk_vector` 生效，无 `disable`；`vectord` 常驻（pid 2863）。
- SELinux policy：`xposed_file`=1、`xposed_data`=1、`lsposed_file`=0、`ksu_file`=1（Vector 换了一套类型名）。
- **管理器能正常启动**：主页显示 `Vector / 已激活 / 2.2 (3080) · API 102`——v1.9.2 死的正是这一步。

![Vector 管理器已激活](assets/t10-vector-manager-active.png)

### 9.2 启用（能配置 + 能保存）：通过

「启用」按 captain 定义做实测：进入模块页 → 启用模块 → 设作用域 → 保存，并用 CLI 复核落盘结果。

1. 安装现成测试模块 `tools/pkgfilter/dist/hidesu-pkgfilter.apk`（`com.hidesu.pkgfilter`，Xposed API 82，仅作测试载荷）；
2. 管理器「模块」页显示 `1 个模块中有 0 个已启用` → 点模块进入详情 → 打开启用开关 →「未运行」变「运行中」；
3. 作用域只勾 `com.xiaomi.scanner`（**故意不勾春秋**，避免重演 [docs/11](11-pkgfilter-module.md) 的注入自毁），点「应用」；
4. 返回列表：`1 个模块中有 1 个已启用`。

![模块已启用](assets/t10-vector-module-enabled.png)
![作用域保存](assets/t10-vector-scope-saved.png)

```sh
adb shell 'su -c "/data/adb/modules/zygisk_vector/cli status --json"'
# {"data":{"Framework Version":"2.2","Version Code":3080,"API Version":102,"Enabled Modules":1},"success":true}

adb shell 'su -c "/data/adb/modules/zygisk_vector/cli modules ls --json"'
# {"data":[{"PACKAGE":"com.hidesu.pkgfilter","UID":10355,"STATUS":"enabled"}],"success":true}

adb shell 'su -c "/data/adb/modules/zygisk_vector/cli scope ls com.hidesu.pkgfilter --json"'
# {"data":[{"APP_PACKAGE":"com.xiaomi.scanner","USER_ID":0}],"success":true}
```

→ 管理器的「启用 + 作用域 + 保存」全链路可用，且配置真实落到 daemon。

### 9.3 一次需要澄清的「假崩溃」

10:00:40 观察到 `Can't find service: activity/window`、system_server 重启、vectord 出现 crash dump，10:01:31 还有 `init SIGABRT` 导致整机重启，一度看起来像 Vector 把系统搞崩。复核后：

- `ro.boot.bootreason = reboot,0,27609`（**正常重启**，不是 panic/abort 类重启）；
- 同一时间 stage-eng 正在真机验收 t3「软重启封装」（t3 于 10:01 completed），`ksud soft-reboot` 会重启 system_server/zygote，正好对上「activity/window 服务消失」；
- 之后 Vector 在多次重启 + 管理器操作 + APK 安装（触发 dex2oat）下持续稳定 30 分钟以上，没有再出现 system_server 崩溃。

→ **这次重启不计入 Vector 的问题**。判定按「Vector 自身能否加载/启用」算，它过了。

### 9.4 春秋增量（t6 完成后实测）：5 → 7，+2 项

TrickyStore 已启用（`disable` 已删）、HMA 已初始化后的同一环境 A/B。切换方式用 `ksud soft-reboot`（只重启 system_server/zygote，约 20s），两次扫描间隔约 2 分钟——「<1 分钟」做不到，因为换框架必须重载 zygote，已在此注明。

| 轮次 | Vector | 春秋异常项 | 明细 |
|---|---|---:|---|
| A | **停用**（`zygisk_vector/disable` + 整机重启） | **5** | USB 调试已开启 / 设备取得ROOT权限 / 检测SELinux Policy / AOSP 密钥 / TEE伪造(2-c) |
| B | **启用**（删 disable + `ksud soft-reboot`） | **7** | A 的全部 + **异常进程** + **Found ksu/免解设备** |

![Vector 停用：5 项](assets/t10-vector-disabled-expanded-5.png)
![Vector 启用：7 项](assets/t10-vector-on-7.png)
![Vector 启用：明细（该轮环境仍含「风险应用」项，故是 8 项；新增项与 7 项轮一致）](assets/t10-vector-enabled-expanded-8.png)

**新增两项的归因**：

| 新项 | 归因 |
|---|---|
| 异常进程 | `vectord` 常驻进程落在 `u:r:ksu:s0` 域（实测 `ps -AZ`：`u:r:ksu:s0 system 21999 … vectord`），被检测器按「ksu 域里的可疑守护进程」计入 |
| Found ksu/免解设备 | 同上，进程/挂载面的 ksu 痕迹 |

**SELinux 关键词变化（同一项内，项数不变）**：

```
停用：检测到 SELinux 上下文关键词：u:r:ksu:s0, u:object_r:ksu_file:s0
启用：检测到 SELinux 上下文关键词：u:r:ksu:s0, u:object_r:ksu_file:s0, u:r:xposed_data:s0, u:object_r:xposed_data:s0
```

![Vector 启用后的 SELinux 关键词](assets/t10-vector-xposed-keywords.png)

→ Vector 的 `sepolicy.rule` 声明 `type xposed_data file_type` + `allow * xposed_data {file dir} *`，检测器把 **xposed_data** 列入黑名单（等价于旧 LSPosed 的 `lsposed_file`；注意报的是 xposed_data，不是 xposed_file）。

**排除项**：

- 不是测试载荷导致：用 `cli modules disable com.hidesu.pkgfilter` 停用后复扫**仍是 8 项**（10:16 实测，载荷停用状态），增量来自框架本体；
- 不是 HMA 导致：A/B 同一会话内 HMA 配置未变（「风险应用」在两轮都不再出现）。

**补偿空间**：

| 项 | 手段 | 结论 |
|---|---|---|
| `xposed_data` 关键词 | 从 `sepolicy.rule` 删掉 `type xposed_data` 与相关 allow | 理论可行，但会破坏 Vector 自己的 `xposed_file` 标签链路（其 bin 目录按 `u:object_r:xposed_file:s0` 打标），风险高，**未采用** |
| 异常进程 / Found ksu | 改进程名/域、sus_path 遮蔽 | `vectord` 由模块 service.sh 拉起、名字写死在 daemon 里，无配置开关；SUSFS `sus_path` 只遮文件路径，**遮不住进程** |
| scope 排除 | 不把检测器放进作用域 | **无效**：本轮作用域本来就不含春秋，增量来自框架自身进程与 sepolicy |

→ Vector 的 **+2 属环境级痕迹，无法用配置消除**；要么接受 7 项，要么不用框架。

### 9.4.1 与 v1.9.2 的对照

| 维度 | LSPosed v1.9.2（官方） | Vector v2.2（JingMatrix） |
|---|---|---|
| 加载 | ✅ lspd + companion | ✅ vectord |
| 管理器 | ❌ 2/2 SIGSEGV | ✅ 正常，显示「已激活」 |
| 启用/作用域保存 | ❌ 无法操作 | ✅ 实测可保存（CLI 复核） |
| dex2oat 拦截 | ❌ 链接失败（libartpalette.so） | ✅ 安装 APK 无 linker 报错 |
| 春秋增量 | +1（Found property，可用脚本补偿） | **+2（异常进程 / Found ksu）+ xposed_data 关键词** |
| 可用性判定 | **不可用** | **可用，但有检测代价** |

### 9.5 收尾状态（10:24）

| 项 | 现状 |
|---|---|
| Vector 模块 | **已停用**：`/data/adb/modules/zygisk_vector/disable` 存在，整机重启后 `vectord` 不启动（已实测 `ps` 计数 0） |
| 测试模块 | **已卸载** `com.hidesu.pkgfilter` |
| Vector 管理器 | **已卸载** `org.matrix.vector.manager` |
| TrickyStore | **已启用**（t6 完成，`disable` 已删） |
| 复现方式 | 删 `zygisk_vector/disable` + `ksud soft-reboot`（约 20s）即可回到本文的「7 项」状态；zip 与 sha256 已缓存于 `.cache/dl/lsposed/` |

---

## 10. C3 总判定（两套框架合起来看）

| 方案 | 加载 | 管理器/启用 | 春秋增量（t6 后同环境） | 结论 |
|---|---|---|---|---|
| LSPosed v1.9.2（官方，2023-10） | ✅ | ❌（SIGSEGV） | +1（Found property，可补偿） | **不可用** |
| Vector v2.2（JingMatrix，Android 8.1~17） | ✅ | ✅ | **+2（异常进程 / Found ksu）+ xposed_data 关键词** | **可用，但有检测代价** |
| 不装（C1） | — | — | 0（= 当前基线 5 项） | **推荐**（若目标是春秋零/低异常） |

**结论**：

1. C3 若定义成「装 LSPosed v1.9.2 并启用」→ **不成立**（管理器不可用，属版本不兼容，不是配置问题）。
2. C3 若放宽成「装一个能用的 Xposed 框架」→ **Vector v2.2 成立**：能用、能配置、能保存作用域，且在 Android 16 上稳定。
3. 但 Vector **不是免费的**：春秋从 5 项涨到 7 项（异常进程、Found ksu/免解设备），并在 ROOT/SELinux 项里多报 `u:r:xposed_data:s0, u:object_r:xposed_data:s0`；这三处都属框架级痕迹，scope/属性脚本都消不掉。
4. 因此：**如果 HideSU 的目标是「春秋尽量少项」，按 C1（不装）收口**；如果业务确实需要 Xposed 能力，用 Vector v2.2 而不是 v1.9.2，并接受 +2 项的代价。
