[English](README.md) · [简体中文](README.zh-CN.md)

# HideSU · 一键隐身

![License](https://img.shields.io/badge/License-GPL--3.0-3da639.svg)
![Platform](https://img.shields.io/badge/Platform-Android%2012%2B-3ddc84.svg)
![Root](https://img.shields.io/badge/Root-KernelSU%20%7C%20Magisk-ff6900.svg)
![Version](https://img.shields.io/badge/Version-v3.0.2-blue.svg)
![build](https://github.com/uamind/HideSU/actions/workflows/build.yml/badge.svg)
![Stars](https://img.shields.io/github/stars/uamind/HideSU?style=flat&logo=github)

一键接管 root 隐藏全栈：**SUSFS 路径遮蔽 + 挂载隔离 + 属性清洗 + 应用可见性 + 完整性伪装**，
自带依赖自动投递与 62 项「春秋检测」同构自检（其中 8 项固有项单列不计分），附三主题 WebUI 控制台。

> **当前开发版：v3.0.2** —— 包 `dist/HideSU-3.0.2.zip`：临时 root 支持 + 全程软重启（soft-only），说明见 [临时root与软重启策略](docs/21-临时root与软重启策略.md)。
>
> 真机（Redmi 2510DRK44C / Android 16 / KSU 3.4.2 + SUSFS v2.4.0）实测春秋 4.6.4 异常 4 → 2；
> 临时 root 场景在 SM-S9180（Galaxy S23 Ultra / Android 17 / KSU 3.3.1）完成 S0→S5 全链回归，见 [v3.0.2 回归报告](docs/19-回归报告-v302.md)。

![主题对比](preview/00-themes.png)
![核心流程](preview/00-flow.png)

---

## 下载与安装

1. **下载**：本仓库 [Releases](https://github.com/uamind/HideSU/releases/latest) 里的 `HideSU-<版本>.zip`（附 `SHA256SUMS.txt`，装前请核对）。
2. **刷入**：KernelSU / Magisk 管理器 → 模块 → 从本地安装 → 选择 zip → 重启。
3. **接管**：重启后执行

```sh
su -c hidesu apply
su -c hidesu check          # 看评分与 FAIL 项
```

WebUI：管理器 → 模块 → HideSU → 打开（无需额外装 App）。
三主题随时切换（右上角 A/B/C）：**A 霓虹暗夜（默认）** / B 极简晨雾 / C 终端矩阵，选择会记忆。

### 从源码构建

```bash
./build.sh                       # → dist/HideSU-3.0.2.zip
```

打包脚本只做三件事：清理 `.DS_Store`、按模块规范修正权限（目录 755 / 脚本 755 / 资源 644）、`zip -rX` 打包。
不联网、不下载依赖——依赖在设备侧由 `depfetch` 按 `deps/catalog.tsv` 投递。

### CI（GitHub Actions）

`.github/workflows/build.yml` 每次 push / PR 跑两关，**打 tag 时自动发 Release**：

| 阶段 | 内容 |
|---|---|
| lint | 收集 `build.sh` / `module/` / `tools/` 下所有带 sh shebang 的脚本 → 逐个 `bash -n`；再用 busybox ash 跑 `tools/verify_ash_compat.sh`（花括号展开 / 建目录 / `adb_enabled` 零引用） |
| build | `./build.sh` 打包 → 校验包结构（必备条目齐全、无 `.DS_Store`/`.bak` 混入、脚本与 `update-binary` 带可执行位）→ `sha256sum` → 上传 artifact |
| release | 仅 `v*` tag：先校验 tag 与 `module.prop` 版本一致，再以 `docs/RELEASE-<tag>.md` 作为说明创建 Release 并附 zip + `SHA256SUMS.txt` |

所以发版就是在 `module/module.prop` 改好版本、写好 `docs/RELEASE-v<版本>.md`，然后 `git tag -a v<版本> && git push origin v<版本>`。

## 它做了什么

| 层 | 内容 | 依赖 |
|---|---|---|
| L1 内核遮蔽 | SUSFS `add_sus_path` / `set_umount` 隐藏 /data/adb 与模块目录 | 内核 SUSFS |
| L2 挂载隔离 | Zygisk-Next（Zygisk 运行时）；Zygisk-Assistant 装但默认停用——实测它的强制卸载会让春秋 4.6.4 新增「挂载间隙」 | 自动安装 |
| L3 属性清洗 | 10 条 ro.* 改写（debuggable / secure / tags / verifiedboot / vbmeta…） | resetprop |
| L4 应用可见 | TrickyStore target.txt + HMA 模板 | 自动安装 + 手动授权 |
| L5 完整性 | TrickyStore keybox + PlayIntegrityFork 指纹 | 需自备 keybox |

在此之上还有一层**系统调用过滤**：`fgetpriority` 内核模块（优先复用设备上已有的官方模块，缺失时用内置的 8 个 KMI 变体兜底），
过滤 `getpriority` / `setpriority` / `ioprio_*` 这类旁路探测。
> 如实记录：v3.0.1 用 rmmod 对照实验证明 ko 确实加载且 patch 生效，但「隐藏应用列表已生效」**并不由它决定**（HMA 存在性检测走其他通道），
> 该项至今以「已知项」出现在结果里。

## 依赖自动投递

`depfetch ensure` 会按 `deps/catalog.tsv` 逐个处理，**sha256 固定校验 + 多镜像回退**：

| 模块 | 版本 | 作用 |
|---|---|---|
| Zygisk Next | 1.5.3 | Zygisk 运行时 |
| Zygisk Assistant | v2.1.4 | denylist 强制卸载（默认停用） |
| Tricky Store | v1.4.1 | KeyStore 证明拦截 |
| TEESimulator | canary-76 | TEE 证明模拟 |
| Play Integrity Fork | v19 | DroidGuard / 指纹修正 |
| HMA-OSS | oss-177 | 应用列表隔离（模块 + 管理器 APK 一体包） |

清单里每条都带定点 sha256 与内核变体映射，下载后先校验再安装；镜像不通自动回退下一个。
`OPTIONAL_DEPS=1` 时才会尝试 LSPosed / Zygisk-Assistant 这类可选件。

## 命令

```sh
hidesu apply | revert | status --json | check --json
hidesu deps list | ensure | install <id>
hidesu config export <file> | import <file>   # 整份配置迁移（不含 keybox）
hidesu target add|del|list <pkg>
hidesu selharden cap | apply | verify | status | revert | paths
hidesu mode [status|temp|persist|auto]   # 重启策略 + 临时 root（默认 soft-only）
hidesu softreboot                        # 只发 ksud soft-reboot，不降级整机重启
hidesu bootfix
hidesu log
```

> `selharden` 只做「用户态可做项」：能力如实探测（三方判定：特性表 + `/proc/config.gz` + dmesg 回执）、sus_path 批量下发、bootconfig 对齐、可回退。
> 对 `/sys/fs/selinux/context`、`/access` 这类**内核 avtab 规则级**检测不做承诺，`verify` 的 `residual` 会固定列出未解决项。
> 冷重启基线方法论：任何 SUSFS 行为验证后必须冷重启再取基线，否则实验残留会把 3 项异常抬到 7 项。

## 自检（check）

62 项分层自检，输出机器可读的 JSON（`hidesu check --json`）。评分口径是**「可改善项健康度」**：

- **固有项**（`R01 R03 R04 R06 R07 M01 P03 S06`）单列，照常探测与展示，但**不计入评分**——
  `uname -r` 带 `-ksu`/`-susfs`、KeyStore 硬件证明这类 root 运行时的事实暴露 shell 改不掉，
  算进分数只会让评分变成噪音。
- 其余项按权重计分，输出 `pass / warn / bad / skip` 与每项的 `layer`、`detail`。

真机实测：Redmi（Android 16，持久 root）**96/100**；SM-S9180（Android 17，临时 root + soft-only）**86/100**。
自检只报事实，不做「伪装通过」。

## 目录

```
module/            模块源（打包内容）
  bin/             lib.sh · hidesu · depfetch · selfcheck.sh · hmafeed · tsfeed · piffeed · teesimfeed
  config/          default.conf · targets.d/ · keybox_whitelist
  deps/catalog.tsv 依赖清单（pinned + sha256）
  ko/              fgetpriority 内核模块（8 个 KMI 变体）
  webroot/         WebUI（三主题）
docs/              00 需求 / 01 对抗矩阵 / 02 架构 / 03 验收 / 05–21 实测与专项报告（md）
docs/plans/        各版本计划书与原始取证
docs/assets/       真机截图证据
preview/           UI 预览图与预览页
tools/             hsu_probe（Zygisk 探针）· pkgfilter · regression · md2docx
build.sh           打包脚本
```

## 设计取舍（几处反直觉的地方）

- **Zygisk-Assistant 装了但默认停用**：它的 denylist 强制卸载会让春秋 4.6.4 的 mount 探针拿到 `EACCES`，反而新增「挂载间隙」异常。少即是多。
- **全程 soft-only**：模块自己只发 `ksud soft-reboot`，绝不降级成整机重启；临时 root（整机重启即失效）场景下也能跑完 S0→S5。
- **依赖不预置、只做投递**：上游模块更新快，内置副本必然过期；投递 + sha256 固定校验能既跟上游又保证可复现。
- **keybox 不进仓库**：真机 keybox 属于设备侧真值，只在本地 `adopt` 时写入 `/data/adb/hidesu/config/`，仓库里只有 sha256 白名单占位。
- **busybox ash 是最低公分母**：ksud 安装器用 BusyBox ash 执行 `customize.sh`（无花括号展开），全树脚本都按 ash 兼容写，`tools/verify_ash_compat.sh` 守着这条线。

## 边界（如实说明）

- **内核串**（`uname -r` 带 -ksu/-susfs）shell 改不了，需 SUSFS 或重编内核；自检 P02 会直接标红。
- **KeyStore 硬件证明**必须由 keybox 支撑，模块不内置。
- **HMA 作用域**由 `hmafeed` 自动注入（v3.0.2 实测 676 包全量），无需在 App 内手动勾选。
- **Zygisk-Assistant** 装但默认停用（原因见上）。
- 目标 App 若走内核态扫描（ioctl / eBPF），必须依赖 SUSFS，本模块只负责把配置放到位。
- 只在列出的机型/内核组合上做过真机验证；其他组合请先 `hidesu check` 再 `apply`。

> 「无任何异常」= SUSFS 内核 + 本模块五层 + 有效 keybox。缺项时自检如实标红，不伪装通过。

## 第三方组件与致谢

依赖清单里的模块由各自作者维护，本仓库只做校验与投递，不内置其代码：

- [Zygisk Next](https://github.com/Dr-TSNG/ZygiskNext) · [Tricky Store](https://github.com/5ec1cff/TrickyStore) · [TEESimulator](https://github.com/JingMatrix/TEESimulator)
- [PlayIntegrityFork](https://github.com/osm0sis/PlayIntegrityFork) · [HMA-OSS](https://github.com/frknkrc44/HMA-OSS) · [Zygisk Assistant](https://github.com/snake-4/Zygisk-Assistant)
- [fgetpriority](https://github.com/aerath-stuff/fgetpriority)（`module/ko/` 下的 .ko 由其源码构建）
- KernelSU / Magisk 的模块模板与安装器

## Star 趋势

<a href="https://github.com/uamind/HideSU/stargazers">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/uamind/HideSU/master/assets/star-history-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/uamind/HideSU/master/assets/star-history-light.svg" />
    <img alt="Star history" src="https://raw.githubusercontent.com/uamind/HideSU/master/assets/star-history-light.svg" width="760" />
  </picture>
</a>

图表由 [`tools/star-history/gen_svg.py`](tools/star-history/gen_svg.py) 按本仓库的 stargazers 自绘，GitHub Actions 每天刷新一次；不依赖会限流成裂图的第三方图表服务。

## 免责声明

- 本项目仅用于**自有设备的隐私保护与安全研究**（阻止应用过度采集设备指纹）。
- **禁止**用于欺诈、绕过金融风控与反欺诈、逃避监管或任何违反当地法律法规的用途。
- 刷机与 root 有变砖、数据丢失、保修失效的风险，请在充分备份后自行承担。
- 部分应用（尤其是金融、支付、政务类）明确禁止 root 设备运行；规避此类限制可能违反其服务条款，后果自负。
- 作者不对因使用本模块产生的任何直接或间接损失负责。

## 许可证

[GPL-3.0](LICENSE)。与 KernelSU / Magisk 生态保持一致；`module/ko/` 下的内核模块来自 GPL 上游。