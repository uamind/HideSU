# 变更记录

版本号即 `module/module.prop` 的 `version`；每个版本的完整验收证据见 `docs/` 下对应报告与计划书。

## v3.0.2 · 2026-12-01

临时 root 支持 + 全程软重启（soft-only）。

- **临时 root**：整机重启即失效的 root 形态下端到端可用（`TEMP_ROOT=auto`）。
- **全程 soft-only**：模块自己只发 `ksud soft-reboot`，不降级整机重启；回归中 boot_id 恒不变、内核 uptime 单调递增。
- **P0 修复**：`if ! hs_stage_boot_breaker` 把 `0=未触发` 取反，软重启后「续跑分支」被跳过，流水线停在 `续跑判定` 行。
- **hmafeed 性能**：作用域注入由 O(n²) 改为 O(n)，196 → **676** 条，末段耗时 ≈35 s/条 → **≈0.45 s/条**。
- **E2BIG 修复**：单次 exec 参数超限导致部分写入丢失。
- 回归：SM-S9180（Android 17 / KSU 3.3.1）S0→S5→DONE，自检 **86/100**。详见 [回归报告](docs/19-回归报告-v302.md)、[计划书](docs/21-临时root与软重启策略.md)。

## v3.0.1 · 2026-11-30（Release 1）

首个真机验证包。

- Redmi 2510DRK44C / Android 16 / KSU 3.4.2 + SUSFS v2.4.0 / KMI android15-6.6：春秋 Native check-Eros **4.6.4 异常 4 → 2**。
- HMA 全量作用域注入（589 包）、黑名单模板落地；TEESimulator patchLevel 对齐设备真实补丁日期。
- 消除：风险应用、USB 调试、AOSP 密钥、TEE 伪造、TA(24)、**挂载间隙**（Zygisk-Assistant 强制卸载所致，改为装但默认停用）。
- 自检 **96/100**。详见 [发布说明](docs/RELEASE-v3.0.1.md)、[回归报告](docs/19-回归报告-v301.md)。

## v3.0.0 · 2026-11-27

- **依赖编排重写**：`deps/catalog.tsv`（pinned + sha256 + 内核变体映射）+ `depfetch` 拓扑投递，多镜像回退。
- **阶段引擎**：S0→S5 可断点续跑的流水线，重启协调统一走 `hidesu stage`。
- **配置初始化**：HMA 作用域注入、TrickyStore target.txt、TEESimulator、PIF 指纹，各自的 feed 脚本（`hmafeed` / `tsfeed` / `teesimfeed` / `piffeed`）。
- **selharden**：SELinux 用户态可做项（能力三方探测、sus_path 批量下发、bootconfig 对齐、可回退）。
- **62 项分层自检**：固有项（`R01 R03 R04 R06 R07 M01 P03 S06`）单列不计分，评分口径改为「可改善项健康度」。
- **三主题 WebUI**：霓虹暗夜 / 极简晨雾 / 终端矩阵。

## v2.0.0 · 2026-11-27

- 第二阶段攻坚（Pixel 9 / Android 17 / GKI 6.1.162）。
- 真机验收为 **3 → 3（零回归，"3 → 0" 目标未达成）**，遗留 3 项定位到内核语义面与包可见性面；如实记录在 [验收清单](docs/03-验收与回归清单.md) 与 [真机报告](docs/05-真机检测报告-pixel9.md)。

## v1.0.0 · 2026-11-26

- 首个交付：模块骨架、WebUI、56 项自检、依赖编排。
- 真机把春秋异常从 **7 项压到 3 项**。
