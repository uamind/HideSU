# HideSU v3.0.1 · Release 1

| 项 | 值 |
|---|---|
| 版本 | v3.0.1（versionCode 30100） |
| 发布包 | `dist/HideSU-3.0.1.zip` |
| 大小 / 文件数 | 184830 B / 48 files |
| sha256 | `695ec657ae842a30da8d9b50a1d6a26f29715faa2be6f254268d5916944faeb0` |
| 验证设备 | Redmi 2510DRK44C（annibale）/ Android 16 / KMI android15-6.6 / 内核 6.6.77-android15-Wild |
| 环境 | KernelSU 3.4.2-198 + SUSFS v2.4.0，HyperOS，L1 |
| 对手 | 春秋 Native check-Eros **4.6.4** |
| 日期 | 2026-11-30 |

> 本包即真机验证包：设备上安装的就是这个 sha256 的文件，装完重启后复核通过。

---

## 1. 验收结果（真机，装完重启后复测）

**春秋 4.6.4：异常检测项 = 2**（本轮起点是 4 项，过程中一度出现第 3 项「挂载间隙」，已定位并消除）

| # | 项目 | 判定 | 说明 |
|---|---|---|---|
| 1 | 隐藏应用列表已生效 | 已知项 | HMA 本体的存在性检测，配置层不可消除（doc19 §4.2 已论证：最小/全量配置同报） |
| 2 | Tampered Attestation Key(26) | 厂商误报 | Redmi + 2026-05 补丁的构建时间不一致，按 YG 判据可无视 |

已消除：风险应用（org.frknkrc44.hma_oss / xzr.hkf）、USB 调试、AOSP 密钥、TEE 伪造、TA(24)、**挂载间隙**。

**自检：96/100**（通过 47 / 警告 8 / 固有 7 / 共 62，8 项固有项不计分）

**流水线**：`STAGE=DONE`、`PIPELINE_ON=0`、`MISSING=[]`、`FG_STATE=loaded`、`REBOOT_COUNT=3`（无重启循环）

**配置落地**：HMA configVersion 95、scope **589** 包、黑名单模板 399+47；TEESim patchLevel = 设备真实补丁日期 `2026-05-01`；依赖 10/10。

---

## 2. 本轮修复清单（10 项，全部真机暴露 → 真机复核）

| # | 问题 | 根因 | 修复 |
|---|---|---|---|
| 1 | `config/`、`lib/` 目录从未创建，keybox 预置路径失效 | busybox ash（ksud 安装器）**不做花括号展开**，`mkdir -p a/{b,c}` 建出字面目录 | `customize.sh` 改逐目录 mkdir + 字面花括号目录清理 |
| 2 | HMA 预设组全空 → 风险应用可见 | 种子配置是 `configVersion:1` + 空数组 | `hma_seed.json` 重写为 v93 完整格式 + 六组 applyPresets |
| 3 | HMA 黑名单「写入失败」 | `hmafeed` 硬编码模板名「黑名单」，实际模板是 `HIDE MY CUSTOM APP` | 新增 `hma_blacklist_tmpl` 动态取模板名 |
| 4 | scope 引用空模板 | 模板名与 scope 模板不同步 | `hma_scope.tmpl` / `hma_scope_detector.tmpl` 双档案 + 模板存在性校验 |
| 5 | 计数错乱 | `hma_scope_ok` 复用全局 `_n` 覆盖外层计数器 | 改 `_ok_n`/`_ok_c` |
| 6 | 补偿重启后 fgetpriority 丢失 | `service.sh` resume 分支直接 `exit 0`，跳过 `fgprio load` | resume 分支补幂等加载 |
| 7 | 「未知依赖 ID: fgetpriority」 | `catalog.tsv` 末尾写成字面 `\n`，末行读不到 | 修真换行 + 补 fgetpriority 条目（官方模块优先，内置 ko 兜底） |
| 8 | 春秋报 TA(24)+(26) | `teesimfeed` 把 `patchLevel` 写成占位符 `YYYY-MM-05` → 生成非法证明证书 | 改为设备真实 `ro.build.version.security_patch`（实测 24 消失） |
| 9 | 流水线到 DONE 后 service.sh 不续跑 | `hs_stage_boot_breaker` 在 `STAGE=DONE` 误判熔断（rank 静态） | DONE/无 pending 时早退 + S5 清 reboot 标记 |
| 10 | **春秋新增「挂载间隙」** | **Zygisk-Assistant** 的 denylist 强制卸载让检测器 mount 探针拿到 `EACCES` → `inconsistent_mount_*` 判异常（`mountScanReady=false`） | 装但**默认停用**（`apply` 与 `service.sh` 双守卫写 disable），挂载遮蔽改由 SUSFS 承担 |

附带修正：`selfcheck` F02「模块已加载」原用 dmesg 回执判定，长 uptime 下环形缓冲被冲掉会误报未加载（真机上就翻过车）→ 改为 `/proc/modules` → `lsmod` → dmesg 三级判定。

### 10 号的定位证据

```
# 检测器自报（/sdcard/Android/data/com.chunqiunativecheck/files/error.txt）
check: inconsistent_mount_1  state: UNAVAILABLE
reason: access denied (EACCES/EPERM); observed=5, unavailable=2
check: inconsistent_mount_2  state: UNAVAILABLE
reason: access denied (EACCES/EPERM); mount-table correspondence incomplete; observed=4, unavailable=4
...
reason: Service observations incomplete: ... mountScanReady=false

# A/B：仅停用 zygisk-assistant + 重启 → 异常项 3 → 2，「挂载间隙」消失
```

已排除的干扰项：`/proc/self/mountinfo` 与 `/proc/mounts` 条目数一致（196=196，无 mountinfo 过滤间隙）、检测器命名空间内无悬空挂载点（gaps=0）、`/product/*` 的 24 个 overlay 在 root 与 app 命名空间一致（属 HyperOS 原生，非本模块引入）。

---

## 3. 安装

```bash
# 管理器内选择 dist/HideSU-3.0.1.zip 刷入，重启
# 首次接管（S0→S5 会自动跑，也可手动触发）
su -c hidesu apply
su -c hidesu check          # 期望 96/100，异常 7 项全部为 [固有]
su -c hidesu stage --json   # 期望 status=done / stage=DONE / missing=[]
```

**验收口径**：春秋冷启动 → 等「本地检测完成 + 178/178 + System compromised」→ 读「异常检测项 (N)」。扫描过程的中间计数不作数。

**硬约束**：全流程零触碰 USB 调试（`adb_enabled` 在模块内含引用数为 0，CI 可 `grep -rn adb_enabled module/ | wc -l` 复核）。

---

## 4. 已知项与边界

1. **隐藏应用列表已生效**：HMA 本体存在性检测。要消它就得去掉 HMA，而 HMA 是「风险应用」项的唯一解，权衡后保留。
2. **Tampered Attestation Key(26)**：Redmi + 2026-05 补丁的厂商构建误报（YG 判据：可无视）。
3. **固有 7 项**：`su` 二进制、`/data/adb` 可枚举、KernelSU 目录、模块目录、自身数据目录、system overlay、kallsyms —— 内核/shell 层无解，自检如实标红不伪装。
4. **Zygisk-Assistant 停用后**，如果某些检测器专盯 denylist 卸载痕迹，可手工 `rm /data/adb/modules/zygisk-assistant/disable` 再重启恢复；届时春秋会重新出现「挂载间隙」，二选一。

---

## 5. 回滚

```bash
su -c hidesu revert      # 撤销 SUSFS 路径遮蔽/属性改写等运行期改动
# 或在管理器内卸载模块；Zygisk-Assistant 的 disable 标记不会自动清除
```
