# 09 · Zygisk 探针验证（hsu_probe：只写日志，不改行为）

> 任务：t8（依赖 t7）。设备：Pixel 9 / tokay，Android 17，KernelSU + Zygisk Next 1.4.5，SUSFS v2.4.0。
> 状态：**已完成**——真机装模块 → 重启 → 扫描 → 覆盖矩阵 → 卸载回基线，全部跑通。
> 编号说明：任务书写的是 docs/08，但 08 已被 t3 的 selharden 占用，本文件用 09。
> 证据文件：[assets/t8-probe-evidence.txt](assets/t8-probe-evidence.txt)。

---

## 0. 结论（先看这里）

**阳性（状态 C）**：Zygisk 模块代码**确实运行在** `com.chunqiunativecheck_zygote` 里：

```
stage=postApp pid=11283 uid=10361 child_zygote=1 api=4
  ctx=u:r:app_zygote:s0:c512,c768  nice=com.chunqiunativecheck_zygote
```

同一轮里还覆盖了 `:strict_control`、`:rfs`、`:msi`（isolated_app）与 zygote64 基线。
**但 `:apd` 与 `:nms` 没有探针行** —— 不是探针坏了，是这两个进程的创建路径不经 zygote 的 app 特化回调：

- `:apd`：Manifest `isolatedProcess=true` + **`useAppZygote=true`** ⇒ 它是 app_zygote 的**孙进程**（fork 自我们刚注入的那个 app_zygote 进程），Zygisk 只 hook zygote 的一级 fork；
- `:nms`：`nativeService=true`（`libcq_mount_view.so`）⇒ 原生服务进程，不走 Java app 特化路径。

⇒ **用户态 selinuxfs 代理的真实覆盖面是 4/7**（main/_zygote/:rfs/:strict_control + msi），
`:apd`/`:nms` 需要另找落点（zygotePreload 阶段或内核方案）。这也解释了为什么 t7 建议把内核方案当主方案。

---

## 1. 目的与硬约束

**唯一问题**：Zygisk 模块代码能不能在 `com.chunqiunativecheck_zygote`（`u:r:app_zygote:s0`，
春秋 selinuxfs 探测的实际执行者）里跑起来？

**硬约束（已遵守）**：只调用 `open/write/close/read/getpid/getppid/getuid/geteuid/clock_gettime/access/snprintf/strstr`；
不 hook 任何符号、不改任何返回值、不碰 `libchunqiunative.so`；日志 2 MiB 上限。

---

## 2. 关键坑一：Zygisk API 必须声明 v4（不是 v5）

Zygisk Next 1.4.5 的 loader（`loader/src/injector/module.hpp`）回调分发是 `switch (*mod.api_version)`，
**只有 case 1/2/3/4**。上游 `zygisk.hpp` 现在固定 `ZYGISK_API_VERSION 5` ⇒ 声明 v5 的模块
“注册成功但 pre/postAppSpecialize 静默不回调”，看起来就像“加载了没生效”。

本探针：头文件版本宏加 `#ifndef` 守卫、默认 **4**；`Android.mk` 传 `-DZYGISK_API_VERSION=4`；
编译期 `#warning` 兜底；每行日志带 `api=4`。
二进制级验证（`llvm-objdump`）：`zygisk_module_entry` 内 `mov w10, #0x4` → `stp x10, x11`（module_abi.api_version=4）。

## 3. 关键坑二：日志通道

| 通道 | 实测结果 |
|---|---|
| `/data/adb/hsu_probe.log` | zygote（`u:r:zygote:s0`）**打不开**（/data/adb 0700 root + SELinux），从未创建 |
| `/data/local/tmp/hsu_probe.log` | zygote 连 `search` 都被拒（AVC: `scontext=u:r:zygote:s0 tcontext=u:object_r:shell_data_file:s0`）；只有 uid 2000 shell 进程能写 |
| **logcat（tag `HSU_PROBE`）** | **全部域可用**，是最终采用的唯一稳定通道 |

因此采集统一走 `adb logcat -d -s HSU_PROBE`（`collect.sh` 已改为该通道）。
另外 `/proc/self/attr/current` 要用 **read()** 而不是 readlink()（v1.0 里 `ctx=?` 的根因，v1.1 已修）。

---

## 4. 实现要点

| 点 | 做法 |
|---|---|
| 回调 | `onLoad` 存 api/env；`preAppSpecialize`/`postAppSpecialize` 各记一行；`preServer`/`postServer` 记 system_server |
| 进程名 | JNI `args->nice_name`（全名）+ `comm`（15 字符截断）双写 |
| 域 | `read(/proc/self/attr/current)` |
| 过滤 | uid∈{0,1000,2000,10361,9000–9999} ∨ nice/comm 含 chunqiu ∨ `ppid==1`；`/data/adb/hsu_probe.all` 存在则全记 |
| 免留痕 | `pre*` 设 `DLCLOSE_MODULE_LIBRARY`，post 后 .so 被 dlclose；Zygisk Next 本身用 memfd 加载，maps 无路径 |
| 资源 | 无异常/RTTI/动态内存；2 MiB 上限；单进程最多 4 行 |

日志行示例（字段：epoch_ms, seq, stage, pid, ppid, uid, euid, uid_arg, child_zygote, api, ctx, nice, comm, cmdline）：

```
1795668743832	seq=4	stage=postApp	pid=11283	ppid=1098	uid=10361	euid=10361	uid_arg=10361
  child_zygote=1	api=4	ctx=u:r:app_zygote:s0:c512,c768
  nice=com.chunqiunativecheck_zygote	comm=ivecheck_zygote	cmdline=zygote64
```

（`cmdline` 恒为 `zygote64` —— fork 不改 argv，所以**不能**用它做进程识别；`comm` 只有 15 字符。）

---

## 5. 构建与校验

```sh
cd tools/hsu_probe && ./build.sh          # v1.1，arm64-v8a / API v4
```

```
ELF64 AArch64 DYN；16KB page 对齐 yes；导出符号仅 zygisk_module_entry
NEEDED: liblog/libc/libm/libdl；导入仅 libc 常规调用；hook/dlopen/ptrace 命中 0
sha256 dist/hsu_probe-1.1.zip          2b9f1fdfadb4562e3e28d3d366aacd741f64e848727027d6e3c9ba5d48a4f5fd
sha256 libs/arm64-v8a/libhsu_probe.so   0de72bfedeff0b5066fd5fdb64dcd54e3b69a09c0665acad6a56a37ac3643735
```

> v1.0→v1.1：修 `ctx` 读取（read 代替 readlink）、加 `nice_name`、过滤放行 isolated uid(9xxx)、版本号 1.1。

---

## 6. 上机流程（已执行，2026-11-26 12:44–12:58）

```sh
adb push tools/hsu_probe/dist/hsu_probe-1.1.zip /data/local/tmp/
adb shell 'ksud module install /data/local/tmp/hsu_probe-1.1.zip'
adb reboot && adb wait-for-device      # boot_completed ~16s
adb shell 'touch /data/adb/hsu_probe.all'          # 放开全量（抓 isolated）
adb shell 'am force-stop com.chunqiunativecheck; am start -W -n com.chunqiunativecheck/.MainActivity'
adb logcat -d -s HSU_PROBE > /tmp/hsu.log          # 或 cd tools/hsu_probe && ./collect.sh
```

loader 侧确认（dmesg）：`zn-daemon64: loaded 64bit zygisk module hsu_probe` /
`loaded 4 64bit zygisk module(s)`。

---

## 7. 实测覆盖矩阵（真机，scan 期间）

| # | 进程（nice） | uid | SELinux 域（post） | child_zygote | 探针行 | 判定 |
|---|---|---|---|---|---|---|
| 1 | zygote64（基线） | 0 | u:r:zygote:s0 | -1 | ctor/onLoad | ✅ 模块已载入 zygote |
| 2 | com.chunqiunativecheck（main） | 10361 | u:r:untrusted_app_34:s0:c… | 0 | pre+post | ✅ |
| 3 | **com.chunqiunativecheck_zygote** | 10361 | **u:r:app_zygote:s0:c512,c768** | **1** | pre+post | **✅ 阳性（关键）** |
| 4 | :apd（ZygoteProbeService） | 10361 | u:r:app_zygote:s0（app_zygote 孙进程） | — | **无** | ❌ 未覆盖 |
| 5 | :rfs | 10361 | u:r:untrusted_app_34:s0:c… | 0 | pre+post | ✅ |
| 6 | :strict_control | 10361 | u:r:untrusted_app_34:s0:c… | 0 | pre+post | ✅ |
| 7 | :nms（NativeMountProbeService） | 99xxx | u:r:isolated_app（nativeService） | — | **无** | ❌ 未覆盖 |
| 8 | :msi（MountScanProbeService） | 99003 | u:r:isolated_app:s0:c512,c768 | 0 | pre+post | ✅ |
| 9 | 对照：com.google.android.apps.pixel.dcservice | 10279 | u:r:dcservice_app:s0 | 0 | pre+post | ✅（证明对所有 app 生效） |

覆盖 **6/9 行 = 目标 7 进程中的 4 个**（main/_zygote/:rfs/:strict_control）+ msi。
`:apd`/`:nms` 的原因见 §0（Manifest `useAppZygote` / `nativeService`）。

---

## 8. 判读规则（A/B/C/D）

| 现象 | 判定 |
|---|---|
| 只有 zygote64 的 ctor/onLoad，无 pre/post | A. 已加载未回调 → 查 API 版本 / disable / loader 日志 |
| 有无关 app 的 postApp，目标包 0 行 | B. 回调正常但目标未覆盖 → 查 umount/denylist 标记 |
| 目标 main 与 `_zygote` 都有 postApp，后者 ctx=app_zygote | **C. 阳性**（本次结果） |
| main 有、`_zygote` 无 / 子进程缺失 | D. 部分覆盖（本次 :apd/:nms 属此类） |

⚠️ 探针能进 ≠ #2/#3 能被绕过：真 hook 还必须只拦黑名单、放行哨兵/动态金丝雀（docs/06 §2.3）。

---

## 9. 对检测结果的影响（必须为 0）

| 时点 | 异常检测项 | 文案 |
|---|---|---|
| 装探针前（baseline） | **3** | 风险应用 / 设备取得ROOT权限 / 检测SELinux Policy |
| 装探针并扫描（v1.0 + v1.1 两轮） | **3** | 同上，标题与风险应用清单逐字一致 |
| 卸载探针重启后再扫描 | **3** | 同上；#2 说明文字与 baseline **逐字一致**（含 status 行） |

→ 探针只写日志，不改变春秋判定；可作为 t8b 真实 hook 的安全基线。

## 10. 顺带验证（t4 遗留，2026-11-26 12:45 重启后）

| 项 | 结果 |
|---|---|
| `.susfs.json` 里的 open_redirect | 持久化 1 条（`/sys/fs/selinux/policy → /data/local/tmp/policy.bin`），但 **dmesg `susfs_add_open_redirect` = 0** ⇒ 开机确实不下发（与 t2/t6 一致） |
| 持久化 sus_path（12 条） | 重启后 `config sus_path list` 仍 12 条，但 **`susfs_stats.txt: sus_path=0`、dmesg add_sus_path=0** ⇒ 内核侧未生效；本轮 `AUTO_APPLY=0`，hidesu 的开机补发也被跳过（`service: AUTO_APPLY=0，跳过自动接管`） |
| `cmdline_or_bootconfig` | 仍生效（`/proc/bootconfig` = green/locked），说明只有它会被 SUSFS 开机自动下发 |
| 春秋异常数 | 3（与 t4 基线一致） |

> 结论：**持久化 ≠ 生效**。sus_path 依赖“开机时有人显式 add_sus_path”（本模块的 post-fs-data/service），
> SUSFS 自身不会从 .susfs.json 恢复 sus_path；open_redirect 更彻底地不下发。
> 这条直接支持 t3 的 selharden 设计（每轮开机显式下发 + 幂等），也解释了 `stats sus_path=0` 不是 bug 而是没派发。

## 11. 收尾

```sh
adb shell 'rm -rf /data/adb/modules/hsu_probe /data/adb/modules_update/hsu_probe
            rm -f /data/adb/hsu_probe.all /data/adb/hsu_probe.log /data/local/tmp/hsu_probe.log'
adb reboot     # 回基线
```

已核对：模块列表回到 10 个（无 hsu_probe）、无探针日志/临时文件残留、open_redirect 与 sus_path 配置未被改动、
春秋 3 项且 #2 说明文字与 baseline 逐字一致。

## 12. 下一步（t8b 的 gate）

- ✅ 进 `_zygote` 已证实 ⇒ 可以做「只读 hook 探针」：只记录 libc 调用与 selinuxfs 参数，不改返回值。
- ⚠️ 真 hook 前必须解决 `:apd` / `:nms` 的覆盖缺口（zygotePreload 阶段或内核方案），否则 4/7 的覆盖面不足以支撑 #2/#3。
- 内核方案（`CONFIG_KSU_SUSFS_SELINUX_HIDE`）仍是唯一“全覆盖 + 金丝雀免疫”的路径，建议与用户态并行推进。
