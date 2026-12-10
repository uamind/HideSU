# tools/regression — 回归脚本（不进 dist，不打进模块包）

```
bash tools/regression/softonly-test.sh    # soft-only 策略 + 临时 root 判定离线自检，末行应为 ALL_PASS
```

| 脚本 | 覆盖 | 依赖 | 耗时 |
|---|---|---|---|
| `softonly-test.sh` | `hs_reboot_policy` / `hs_reboot_ladder` / `hs_reboot_plan` / `hs_temproot_mode` / `hs_temproot_active` / `hs_tidy_tmp`，以及 soft-only 分支无硬重启的静态断言（15 项） | 只用 `module/bin/lib.sh` + `module/bin/lib.sh` 内的 awk/grep；`mktemp` 隔离 `HS_BASE/HS_LOG/HS_STATE/HS_CFG`，不连网、不碰真机、不发重启 | < 1s |

退出语义：末行 `ALL_PASS` = 全绿；`FAILED=<n>` = 失败项数（脚本自身始终 exit 0，看末行判定）。

说明：本脚本 v3.0.2 起由 `.probe/softonly-test.sh` 迁入，仓库根由 `$(dirname "$0")/../..` 解析；
`.probe/softonly-test.sh` 保留为转发壳（exec 本脚本），供旧文档里那条命令继续可用。
