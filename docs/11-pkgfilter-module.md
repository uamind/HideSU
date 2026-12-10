# 11 · pkgfilter 模块（LSPosed）设计与**失败结论**

> 任务：t12。目标：让 `com.chunqiunativecheck` 的 PackageManager 侧看不到 4 个风险包，
> 从而清掉春秋「风险应用」第 1 项。
> 结论：**模块已实现、能构建、能被 LSPosed 加载并成功挂钩，但在真机上被目标的主动防御反制** ——
> 一旦 LSPosed 向目标进程注入（模块启用 + 作用域命中），春秋进程约 1 秒后**自杀**（`Process: Sending signal. PID: <pid> SIG: 9`），
> 起不来。已按任务要求**卸载模块并回滚 LSPosed 配置**，设备回到基线（3 项、App 正常运行）。
> 产物保留在 `tools/pkgfilter/`、`dist/hidesu-pkgfilter.apk` 供后续参考。

---

## 1. 实现（可用，已构建签名）

```
tools/pkgfilter/
├── AndroidManifest.xml          xposedmodule / xposeddescription / xposedminversion=82
├── assets/xposed_init           com.hidesu.pkgfilter.PkgFilterHook
├── src/com/hidesu/pkgfilter/PkgFilterHook.java
├── stubs/de/robv/android/xposed/…  编译期 API 替身（不打包进 APK）
├── build.sh                    javac → d8 → aapt2 link → zipalign → apksigner
└── dist/hidesu-pkgfilter.apk   sha256=246d1254…8c4a2
```

挂钩点（仅在 `packageName == com.chunqiunativecheck` 时安装）：

| 方法 | 处理 |
|---|---|
| `getPackageInfo`（全部重载） | 命中黑名单 → `setThrowable(NameNotFoundException)` |
| `getInstalledPackages` / `getInstalledApplications` / `queryIntentActivities` | after：过滤命中项，其余原样 |
| `resolveActivity` | after：命中 → `setResult(null)` |

黑名单：`com.resukisu.resukisu`、`org.frknkrc44.hma_oss`、`org.lsposed.manager`、`xzr.hkf`
**+ 自身 `com.hidesu.pkgfilter`**（避免模块 APK 本身成为新风险项）。除此之外一律透传。

## 2. Xposed API 的获取方式与踩坑

- 官方 `api-82.jar`：`api.xposed.info` / Maven Central / jitpack **全部 404**（复测一致）。
- 官方源码仍可取：`raw.githubusercontent.com/rovo89/XposedBridge/art/app/src/main/java/de/robv/android/xposed/*`（200）。
- 本次采用**vendored 编译期 stub**（5 个文件，二进制名/方法签名对齐 api-82），运行期由 LSPosed 提供真实类；
  APK 内**不包含**这些 stub（已验证 dex 只有 `com.hidesu.pkgfilter.*` 4 个类）。

**真实踩坑（重要）**：`XposedBridge.hookAllMethods` 的真实签名返回 `java.util.Set<XC_MethodHook.Unhook>`，
最初 stub 写成 `void`，导致运行期 `NoSuchMethodError`（返回类型属于方法描述符）：
```
NoSuchMethodError: No static method hookAllMethods(Class,String,XC_MethodHook)V in class …XposedBridge
```
用 `dexdump framework.dex` 核对真实签名后修正，日志变为 `[hsu-pkgfilter] hooks installed`。
→ 教训：vendored stub 必须逐个核对 `framework.dex` 的方法描述符，不能只对类名。

## 3. 构建

```sh
cd tools/pkgfilter && ./build.sh
# 注意：build-tools 34 的 d8(8.2) 处理 JDK 21 生成的 class 会 NPE，
# 构建脚本已固定优先用 openjdk@11 的 javac（-source/-target 8）。
```

产物复核：`ELF/dex` 只有 4 个类；manifest 三个 xposed 字段齐全；`assets/xposed_init` 正确；
debug keystore 签名（`apksigner verify` 通过）。

## 4. 作用域配置（可脚本化，已验证）

LSPosed 2.2.1 的配置在 `/data/adb/lspd/config/modules_config.db`（SQLite）。脚本化流程：

1. `lspctl stop` 停 daemon；
2. 改库：`modules_state(module,0,enabled=1)` + `scope(module,'com.chunqiunativecheck',0)`；
3. `PRAGMA wal_checkpoint(TRUNCATE)`，删除 `-wal/-shm`，推回，`chmod 600`；
4. 重启设备（daemon 在启动时读库）。

手动替代：LSPosed 管理器 → 模块 → HSU PkgFilter → 启用 → 作用域勾选「春秋 Native check」→ 保存。

## 5. 真机结果：**失败（目标主动防御）**

| 步骤 | 结果 |
|---|---|
| 安装 APK + 作用域写入 | ✅ 成功；重启后库内有 `modules_state(enabled=1)` 与 `scope(…,com.chunqiunativecheck,0)` |
| LSPosed 加载模块 | ✅ `LSPosedLogDaemon: (com.chunqiunativecheck)[com.hidesu.pkgfilter,XposedBridge,…] [hsu-pkgfilter] hooks installed` |
| 启动春秋 | ❌ 进程 ~1s 后**自我 SIGKILL**：`I Process : Sending signal. PID: 15562 SIG: 9`，随后 `Process com.chunqiunativecheck (pid 15562) has died: fg TOP`；无 Java 异常、无 tombstone |
| 对照：模块 `enabled=0`（不注入） | ✅ App 正常运行（pid 存活、扫描正常） |
| 对照：换另一个 LSPosed 模块（fusefixer）加入作用域 | ❌ 同样 ~3s 内死亡（日志无 hsu-pkgfilter 行），说明**目标检测的是 LSPosed 注入本身**，与本模块的过滤逻辑无关 |
| 卸载 + 还原配置 + 重启 | ✅ App 正常，异常仍为 3 项（基线未被破坏） |

判读：目标在进程内检测 Xposed/LSPosed 注入（t7/t8 已预警其反 hook 设计，含 raw syscall 与 libc 结果交叉比对），
一旦命中即 `sendSignal(self, SIGKILL)`。因此**任何 LSPosed 侧过滤都过不了这道自毁**；
要实现包过滤，只能走不触发该检测的路径（内核/原生层伪造 PackageManager binder 结果），或先绕过其反 hook 判据（超出本任务范围、风险高）。

## 6. 回滚（已执行）

```sh
/data/adb/modules/zygisk_lsposed/lspctl stop
cp /data/local/tmp/modules_config.db.bak-t12 /data/adb/lspd/config/modules_config.db
rm -f /data/adb/lspd/config/modules_config.db{-wal,-shm}
chmod 600 /data/adb/lspd/config/modules_config.db
pm uninstall com.hidesu.pkgfilter
reboot
```

复核：`pm list packages | grep pkgfilter` → 空；LSPosed 日志无 `hsu-pkgfilter`；
春秋正常启动，`异常检测项 (3)` 与 task 前基线一致（无新增异常）。
设备 `/data/local/tmp` 快照文件已清理。

## 7. 结论与后续

- `tools/pkgfilter/` 的代码与构建链本身是可用的（含 LSPosed 作用域脚本化方法），可作为后续「不触发反 hook」方案的起点。
- **不要**在生产设备上启用本模块：会让春秋无法启动。
- 若还要继续清第 1 项，建议方向：
  1. 内核/原生层拦截 `ApplicationPackageManager` 的 binder 返回（需要更深的内核或 Zygisk 原生 hook，且要过 raw-syscall 交叉比对）；
  2. 先解决目标的 Xposed 检测（风险高，且与 t7/t8 的结论冲突）；
  3. 或在服务端/包可见性层（HMA 类方案）入手，但本机 HMA 不可用（t4 结论）。
