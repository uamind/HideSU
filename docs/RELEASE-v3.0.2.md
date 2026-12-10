# HideSU v3.0.2 · 临时 root 与全程软重启

一键接管 root 隐藏全栈的 KernelSU 模块。本版把「临时 root（整机重启即失效）」纳入支持范围，并把整个流水线的重启动作收敛成 `ksud soft-reboot`。

> 本页附件（`HideSU-3.0.2.zip` / `SHA256SUMS.txt`）由 GitHub Actions 从本 tag 的源码执行 `./build.sh` 产出，不再是本地手工上传的包。

## 本版变化

- **临时 root 支持**：`TEMP_ROOT=auto`，临时 root 形态下 S0→S5 全链可跑通。
- **全程 soft-only**：模块只发 `ksud soft-reboot`，不降级整机重启；回归中 boot_id 恒不变、内核 uptime 单调递增。
- **P0 修复**：`if ! hs_stage_boot_breaker` 把 `0=未触发` 取反，软重启后「续跑分支」被跳过，流水线停在「续跑判定」行后无输出。
- **hmafeed 性能**：作用域注入由 O(n²) 改 O(n)，注入条数 196 → **676**，末段耗时 ≈35 s/条 → **≈0.45 s/条**。
- **E2BIG 修复**：单次 exec 参数超限导致部分写入丢失。

## 安装

1. 下载下方 `HideSU-3.0.2.zip`（建议先核对 `SHA256SUMS.txt`）。
2. KernelSU / Magisk 管理器 → 模块 → 从本地安装 → 选 zip → 重启。
3. 重启后：

```sh
su -c hidesu apply
su -c hidesu check          # 看评分与 FAIL 项
```

WebUI 在管理器内直接打开（模块 → HideSU），三主题 A/B/C 随时切换。

## 前置条件

- KernelSU（推荐，SUSFS 内核更佳）或 Magisk；Android 12+。
- 完整消除证明类异常需要**自备有效 keybox**（TrickyStore），模块不内置。
- 依赖模块由 `depfetch` 自动投递并按 sha256 定点校验，需联网。

## 已验证环境

| 项 | 值 |
|---|---|
| 设备 / 系统 | SM-S9180（Galaxy S23 Ultra）/ Android 17 / 内核 5.15.197 |
| Root | KernelSU ksud 3.3.1（uapi 5），**临时 root** |
| 重启策略 | soft-only / TEMP_ROOT=auto |
| 全链 | S0 → S5 → DONE，`progress=100`、`MISSING=[]`、无重启循环 |
| 自检 | 86/100（可改善项健康度口径，固有项不计分） |

持久 root 侧的对照数据见 v3.0.1：Redmi 2510DRK44C / Android 16 / KSU 3.4.2 + SUSFS v2.4.0，春秋 Native check-Eros 4.6.4 异常 **4 → 2**。

## 产物校验

```
sha256  5b2488b0be73019c1d9908fc13cba6485554095d17bc94b3999b55827c64c1fd
size    192,752 B / 38 文件 + 10 目录
```

> 该 sha256 是本地（macOS / Info-ZIP）构建的结果，可由仓库内 `./build.sh` 复现；
> CI 用 runner 的 zip 重新打包，字节级时间戳不同，附件旁的 `SHA256SUMS.txt` 才是该附件的权威校验值。

## 文档

- [变更记录](https://github.com/uamind/HideSU/blob/master/CHANGELOG.md)
- [v3.0.2 回归报告](https://github.com/uamind/HideSU/blob/master/docs/19-回归报告-v302.md)
- [临时 root 与软重启策略](https://github.com/uamind/HideSU/blob/master/docs/21-临时root与软重启策略.md)

> 仅用于自有设备的隐私保护与安全研究；禁止用于欺诈、绕过金融风控或任何违法用途。详见 [免责声明](https://github.com/uamind/HideSU#免责声明)。
