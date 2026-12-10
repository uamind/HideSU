# t1 · S3 推进尝试证据（device-ops / R5CW41PT04M）

## 结论
S3 **无法在合理时间窗内收敛**，是模块侧性能缺陷（`hmafeed scope` 每条目 O(n²)/O(n) 全文件重扫），不是设备故障、不是流水线中断。
已按设备纪律安全停止跑飞的 S3 子流程，设备与 HMA 配置均完好，S2 记录未被改写，未发生任何整机重启。

## 设备不变量（全程成立）
| 项 | 值 |
|---|---|
| boot_id 基线 | `2d8238b4-27ef-455c-a3fd-1690c7387b2f` |
| boot_id 结束时 | `2d8238b4-27ef-455c-a3fd-1690c7387b2f`（**未变** = 未发生整机重启） |
| SERVICE_GEN | `1796091178.17431`（未变 = 期间连一次软重启都没发生；S3 未走到补偿重启） |
| adb_enabled | `1`（USB 调试未被触碰） |
| 设备在线 | `adb get-state` = device，全程未掉线 |
| 重启策略 | `reboot_policy=soft-only`，`reboot_count=2 / max=5` |

## 进入时的流水线状态（10:24 CST）
```
STAGE=S2  STAGE_STATUS=partial  PIPELINE_TO=S4  PIPELINE_ON=1
FAILED_AT=  (空)  PENDING_REBOOT=0  PENDING_STAGE=
PENDING_PROOF_REBOOT=1  (S2 出口登记，按 t4 方案 A 应在 S3 末尾消费 → 补偿软重启 → resume S4)
REBOOT_COUNT=2 / STAGE_MAX_REBOOTS=5
进程: 2011 sh -c hid esu stage run --from S2 --to S4 -> 2015 sh … -> 4326 depfetch stage S3 -> 4916 hmafeed scope
```
S3 的依赖安装/门禁/锚点/黑名单步骤当时已跑完，卡在 `hmafeed scope`（`depfetch` 第 789-809 行的 scope 分支）。

## 实测进度（hmafeed scope 注入）
| 时间 CST | 已注入 scope 条数 | config.json 大小 |
|---|---|---|
| 10:14:18（开始） | 0 | ~52 KB（任务书读数） |
| 10:26:40 | 132 | 106,111 |
| 10:37:14 | 165 | 109,853 |
| 10:51:21 | 195 | 116,160 |
| 10:52:08（停止） | 196 | 116,755 |

- 需注入总数：`pm list packages` = **676** 个包 + TARGETS/检测器 → 约 680 条
- 平均 11.6 s/条，**末段已升至 ~35 s/条**（耗时随 config.json 体积增长）
- 按 1.15 KB/条 外推：680 条时 config ≈ 660-680 KB

## 根因定位（真机实测，非推测）
把 `bin/hmafeed` 的函数部分抽成 `/data/local/tmp/hmafeed_lib.sh`（只读调用，不改设备）后逐函数计时（此时 config=114,970 B）：

```
hma_scope_raw   : 19.63s real / 17.20s user / 2.29s sys   <-- 热点（awk 占满 CPU）
hma_scope_has   : 25.92s real                            <-- raw + grep，每条目调用 2 次
hma_scope_pkgs  : 19.75s real
hma_scope_entry : 0.16s
hma_targets     : 0.15s
pm list packages: 0.05s
```

热点在 `module/bin/hmafeed:651-679 hma_scope_raw()`：
```awk
{ S = S $0 "\n" }                       # 逐行拼接整份文件
C = substr(S, P, 1)                     # 每字符一次全长拷贝
O = O C                                 # 再逐字符拼接输出串
```
toybox awk 的 `substr`/字符串拼接是 O(len)，两层叠加 → 对 scope 区间（≈文件全长）是 **O(bytes²)**。
115 KB 时 17 s CPU；680 KB 时约 (680/115)² ≈ 34 倍 → 单次 raw ~10 分钟，每条目 2 次 ⇒ 末段 >20 分钟/条。
叠加 `hma_scope_insert()` 的 2-3 次全文件 `sed_file` 重写（39 ms/次，可忽略）与 `hma_scope_has()` 二次校验，
整轮 680 条剩余工作量 **数十小时**，且越跑越慢 —— 不能靠“等待自然结束”收敛。

## 现场处置（无破坏）
1. 记录基线 boot_id / stage 字段 / 进程树；后台 20 s 轮询监控（日志 `artifacts/t1/monitor.log`，含全量时间线）。
2. 确认 `FAILED_AT` 为空、无熔断、无静默中断 → 未触发 `stage abort`（无标记可清，且不应为性能问题伪造失败节点）。
3. 按 PID 精确停止跑飞的链（2011 → 2015 → 4326 → 4916 → 子 shell / 残留 awk）：`kill -TERM` 后 `kill -KILL` 收尾，无 `svc power reboot` / `reboot -f` / `adb reboot`。
   （注：第一次用 `pkill -f` 时模式自匹配把执行用 shell 打断，退出码 143，对设备无影响；随后改用 PID 精确 kill。）
4. 完整性校验：`hmafeed json` → `JSON ok`；`hmafeed status` → 黑名单 4 条 / scope 196 条；`config.json.hidesu-pre`、`.hidesu-bak` 均在。
5. 权限复原（stage_s3 的 perms 步骤因中断未执行）：`chown system:system` + `chmod 600` config.json。
6. 状态文件保持原样：`STAGE=S2 partial`、`PENDING_PROOF_REBOOT=1`（留给下一次 S3 消费）、`FAILED_AT` 空、`REBOOT_COUNT=2`。

## 处置后设备状态（10:53）
```
boot_id          2d8238b4-27ef-455c-a3fd-1690c7387b2f   (与基线一致)
hidesu stage --json → {"current":"S2","next":"S3","progress":42,"pending_reboot":0,"pending_stage":"",
                        "failed_at":"","gate":"open","kmi":"android13-5.15","reboot_count":2,"max_reboots":5,
                        "reboot_policy":"soft-only","temp_root":"auto","temp_root_active":1}
stage 文件        STAGE=S2 STAGE_STATUS=partial FAILED_AT= PENDING_REBOOT=0 PENDING_PROOF_REBOOT=1 REBOOT_COUNT=2
HMA config        /data/misc/hide_my_applist_ggfraepcwzvmyytx/config.json 116,755 B, system:system 600, JSON ok
                  scope 196 条 / 黑名单 4 条
进程              bin/hidesu|depfetch|hmafeed 全部退出（无残留）
adb_enabled       1（USB 调试未被触碰）
```

## 解除阻塞的最小修复建议（模块侧，非本次执行范围）
1. **`hma_scope_raw()` 线性化**（核心）：不要对整份文件逐字符 `substr` + 逐字符拼接。可行写法：
   - 有 jq 时直接 `jq -cS '.scope' "$cfg"`（设备当前**无 jq**，`command -v jq` 为空，需先补依赖）；
   - 无 jq 时：`awk` 用 `split(line, a, "")` 按行分块扫描 + 行内 `index()` 定位，输出用 `printf` 直接写，不累加字符串；
   - 或直接用 `sed -n '/"scope"[[:space:]]*:/,$p'` 截取尾部 + 花括号配平只扫该片段（仍是 O(n)，但常数极小）。
   目标：700 KB 时单次 raw < 0.5 s。
2. **批量插入**：把「缺失条目」一次性拼成大块，单次 `sed` 注入（`hma_scope_insert_many`），每条目不再重写整份文件；
   循环内 `hma_scope_has` 改为对一次 `hma_scope_raw` 结果做本地匹配（每条目 1 次而非 2 次）。
3. **修复后可复现路径**：`su -c 'sh /data/adb/modules/hidesu_oneshot/bin/hidesu stage run --from S3 --to S4'`
   —— 状态干净（196/680 已在 config.json 中，重复条目会走 `= 已在 scope` 分支），
   `PENDING_PROOF_REBOOT=1` 会在 S3 末尾被消费 → 唯一一次补偿软重启 → `service.sh` resume 到 S4。
   软重启判定看 `SERVICE_GEN` 变化 + boot_id 不变；boot_id 若变 = 整机重启（应视作违规）。

## 附件
- `artifacts/t1/monitor.log`：10:26 → 10:52 每 20 s 的 boot_id / SERVICE_GEN / stage 字段 / 进程 / config 字节数时间线
- `artifacts/t1/stage_snapshot.txt`、`artifacts/t1/ps_snapshot.txt`：最后一次轮询原始快照
- `artifacts/t1/probe_scope_cost.sh`、`artifacts/t1/probe_funcs.sh`、`artifacts/t1/mk_lib.sh`：只读性能探针（已推 /data/local/tmp 执行）
- `artifacts/t1/verify.sh`：复用的状态采集脚本
