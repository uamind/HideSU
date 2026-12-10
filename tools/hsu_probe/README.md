# tools/hsu_probe —— Zygisk 注入探针（只写日志）

> 目标：验证 Zygisk 载荷能否真正进入 `com.chunqiunativecheck` 的各个进程，
> 特别是 `com.chunqiunativecheck_zygote`（`u:r:app_zygote:s0`，春秋 selinuxfs 探测的实际执行者）。
> 本模块**只写日志**：不 hook 任何符号、不改任何返回值、不触碰 `libchunqiunative.so`。

## 目录

```
tools/hsu_probe/
├── jni/
│   ├── probe.cpp         探针实现（唯一自写源文件）
│   ├── zygisk.hpp        Zygisk API v5 官方头（topjohnwu/zygisk-module-sample），仅改 API 版本宏
│   ├── Android.mk
│   └── Application.mk
├── module.prop           模块元信息（id=hsu_probe, v1.1）
├── build.sh              离线构建 + 打包（不接触设备）
├── collect.sh            上机后从 logcat 采集并生成覆盖矩阵
└── dist/hsu_probe-1.1.zip
```

## 构建

```sh
./build.sh                 # arm64-v8a / Zygisk API v4（默认，匹配 Zygisk Next 1.4.5）
API_VERSION=5 ./build.sh   # 仅当 loader 支持 v5 时才用
```

构建脚本会校验：AArch64、16KB page 对齐、`zygisk_module_entry` 导出。

## 关键设计

| 点 | 做法 | 原因 |
|---|---|---|
| API 版本 | 默认声明 **v4** | Zygisk Next 1.4.5 的 loader `call_app` 只处理 `api_version` 1..4；声明 5 会「加载成功但静默不回调」 |
| 日志 fd | 在 `onLoad`/ctor（root 域）`open(/data/adb/hsu_probe.log)`，靠 fork 继承带进 app 进程 | `postAppSpecialize` 已降权到 app uid，无法再打开 /data/adb |
| 卸载自身 | `pre*` 设 `DLCLOSE_MODULE_LIBRARY` | post 回调后本 .so 被 dlclose，进程里不长期留映射 |
| 安静 | 只记目标 uid/包名、system(root/app)、zygote；`/data/adb/hsu_probe.all` 存在才记全部 | 避免全设备刷屏（2 MiB 上限） |
| 输出 | **logcat tag `HSU_PROBE`（唯一实测可用通道）**；文件 `/data/adb/hsu_probe.log` 只在 root 域可写，实测 zygote 打不开、app 域也写不了 | 见 docs/09 §3 的 AVC 证据 |

日志行的字段见 [docs/09-zygisk探针验证.md](../../docs/09-zygisk探针验证.md)。

## 上机（待 captain 放行；本任务未执行）

```sh
adb push dist/hsu_probe-1.1.zip /data/local/tmp/
adb shell 'ksud module install /data/local/tmp/hsu_probe-1.1.zip'
adb shell 'touch /data/adb/hsu_probe.all'      # 可选：放开全量（抓 isolated 进程）
adb reboot
# 开机后拉起春秋，跑一轮完整扫描，再：
./collect.sh        # 走 adb logcat -s HSU_PROBE（文件通道受 SELinux 限制，不可用）
```

卸载：`adb shell 'rm -rf /data/adb/modules/hsu_probe' && adb reboot`（或先 `touch /data/adb/modules/hsu_probe/disable` 再重启）。
