# t5 · 移除设备上错 KMI 的 pathmask 包（device-ops / R5CW41PT04M）

## 结论
pathmask（v2.8.3 / versionCode 59，android14-5.15 变体）已从设备彻底移除：模块目录、运行态配置目录均删除，错 KMI 的缓存 zip 已隔离改名。
全程零重启（boot_id 未变），未触碰其它 13 个模块，流水线状态与进入时逐字段一致。

## 1) 取证（移除前）
```
/data/adb/modules/pathmask  (978,781 B)
  module.prop   id=pathmask  name=PathMask 路径遮罩  version=2.8.3  versionCode=59
                updateJson=https://raw.githubusercontent.com/Andrea-lyz/LKM-PathMask/main/update/android14-5.15.json   <-- android14 变体
  pathmask.ko   112,840 B  sha256 e78eaecaa3677265c87166545234dba5d828eb2a38842d95ad2b002eb75704fe  vermagic=5.15.202-dirty
  procguard.ko   21,544 B  sha256 0d717835f97f87d181a11d6c6a1c21a11385ae503ce7a67892b82e4c108659e0  vermagic=5.15.202-dirty
  module.prop   sha256 24b58f735a30c7de3a220789602ff771f3a6152e45c4d0307ba53a8e1b56b2ba
  其它: allow/deny_*.conf, scope_mode.conf, service.sh(44,807B), uninstall.sh, webroot/{index.html,app.js,style.css,PY_QR.png}
  移除前无 remove 标记

本机内核: 5.15.197-android13-8-34343818-abS9180ZHU8GZIF
=> vermagic 5.15.202-dirty ≠ 5.15.197-android13-… 且 android14 变体 vs android13 设备 ⇒ KMI 错配确认（证据充分）。

运行态确认（均为未加载 / 未挂载，故移除无副作用）:
  lsmod | grep -Ei "pathmask|procguard"   -> 空
  /proc/self/mountinfo | grep -i pathmask -> 0 条
  /data/adb/modules_update/               -> 空（无待更新副本）
```

## 2) 安全移除（三步，逐条可回滚）
1. **备份**：`tar -czf /data/local/tmp/pathmask-backup-20261201.tar.gz pathmask` → 685,604 B（含 webroot 全部资源）。
2. **KernelSU 语义标记**：`ksud module uninstall pathmask` → rc=0，生成 `/data/adb/modules/pathmask/remove`（0 B），
   `ksud module list` 中该条目变 `"remove": "true"`（先走官方卸载语义，保留可撤销状态）。
3. **物理删除**（因模块 ko 从未加载、无挂载，且设备禁止整机重启 → 不必等下次开机才生效）：
   `realpath /data/adb/modules/pathmask` → /data/adb/modules/pathmask（绝对路径已确认）→ `rm -rf` → rc=0。
   `rm -rf` 前已记录目录全清单与 ko/module.prop 的 sha256（见上）。

## 3) 顺带清掉的 pathmask 残留（同属该包，非其它模块）
| 残留 | 处理 |
|---|---|
| `/data/adb/pathmask/`（service.sh 外部化运行态：boot_state、deny_packages.conf 等 18 个文件） | 先 `tar -czf /data/local/tmp/pathmask-state-backup-20261201.tar.gz pathmask`（844 B）再 `rm -rf` → 已不存在 |
| `/data/adb/hidesu/cache/pathmask.zip`（686,515 B，sha256 67dd3a62…，内含 module.prop 与 webroot，即错 KMI 的 android14-5.15 包） | **改名隔离**为 `pathmask.zip.bad-kmi-android14-5.15-20261201`（不删，留证据；改名后缓存查找不再命中，未来 `OPTIONAL_DEPS=1` 安装会重新下载正确变体） |

注：`/data/adb/pathmask/boot_state` mtime 10:14 说明该模块 service.sh 在 10:12 那次开机确实跑过并尝试加载 ko（加载失败 → 无挂载），与上述只读确认一致。

## 4) 验收核对
| 验收项 | 结果 | 证据 |
|---|---|---|
| `ls /data/adb/modules` 不再含 pathmask | ✅ | 13 项: fgetpriority hidesu_oneshot hma_oss_zygisk hybrid_mount no_ota oh_my_keymint playintegrityfix s23_ultra_tweaks teesim tricky_store zygisk-assistant zygisk_lsposed zygisksu |
| `ksud module list` 不再有 pathmask | ✅ | `grep -c pathmask` = 0 |
| 无残留加载/挂载 | ✅ | lsmod 干净；mountinfo pathmask = 0 条 |
| 未动其它模块 | ✅ | 其余 13 个模块目录 mtime/内容未变（hybrid_mount 亦保留，t5 明令不动） |
| 流水线状态不受影响（t1/t2） | ✅ | `hidesu stage --json`: current=S2 / next=S3 / progress=42 / pending_reboot=0 / failed_at="" / reboot_count=2 / max=5 / policy=soft-only / temp_root_active=1；stage 文件 STAGE=S2 STAGE_STATUS=partial FAILED_AT= PENDING_PROOF_REBOOT=1 REBOOT_COUNT=2（与移除前逐字段一致） |
| 禁止整机重启 | ✅ | boot_id 移除前=移除后=`2d8238b4-27ef-455c-a3fd-1690c7387b2f`；期间未发任何 reboot 命令；`adb get-state`=device；`adb_enabled`=1（USB 调试未触碰） |

## 5) 交接提示（给包重建/依赖收敛）
设备上 `hidesu_oneshot/deps/catalog.tsv` 仍是 **t4 之前的 9 列版本**（`awk -F"|" NF` 全为 9，且 `config.conf` 里无 `OPTIONAL_DEPS`），
所以设备侧 `depfetch list` 现在把 pathmask 显示为 `missing`（t4 的 `optional` 显示要等新包推上去才生效）。
这意味着：**在推送 t4 的新包之前不要执行 `deps ensure`**，否则 hidesu 侧逻辑仍按必需依赖处理（会把 pathmask 记为缺件）。

## 6) 可回滚资产
```
/data/local/tmp/pathmask-backup-20261201.tar.gz          685,604 B  模块目录原件（含 webroot）
/data/local/tmp/pathmask-state-backup-20261201.tar.gz      844 B    /data/adb/pathmask 运行态配置
/data/adb/hidesu/cache/pathmask.zip.bad-kmi-android14-5.15-20261201   686,515 B  错 KMI 安装包（隔离）
```
恢复方式（如需）：`tar -xzf /data/local/tmp/pathmask-backup-20261201.tar.gz -C /data/adb/modules` 后确认 module.prop 变体与内核匹配再启用。
