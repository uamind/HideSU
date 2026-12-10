# t16 · 设备侧复验：新 hmafeed 的 status 正确报条数、无 E2BIG（device-ops / R5CW41PT04M）

## 结论
把 t15 最终包里的 `bin/hmafeed`（50,940 B，sha256 `b5d5fef3…`）单独推到设备后：
`hmafeed status` 正确打印 scope 条数（**675**），**无 `Argument list too long`**、**无「scope 为空」**；
`hidesu status` / `hidesu check` 的 HMA 行正常；`hma_scope_count` 单跑 = **675**；中转文件退出后无残留；**全程零重启**（boot_id 未变）。

## 1) 推送（只推一个文件，不装 zip、不动 catalog/depfetch/config）
```console
$ shasum -a 256 dist/HideSU-3.0.2.zip
5b2488b0be73019c1d9908fc13cba6485554095d17bc94b3999b55827c64c1fd  dist/HideSU-3.0.2.zip   (192752 bytes)   <-- 与 t15 最终发布件一致

$ unzip -o -q dist/HideSU-3.0.2.zip bin/hmafeed -d artifacts/t16/payload && stat -c %s artifacts/t16/payload/bin/hmafeed
50940
$ md5 -q …/bin/hmafeed ; shasum -a 256 …/bin/hmafeed
c83716e36152438b28f358d57468ea03
b5d5fef31237e49a687017fdc3975606f6ccabcc3ae0eeba98811477ea74018e   <-- 与 t15 报的定稿值逐字节一致

$ adb -s R5CW41PT04M push artifacts/t16/payload/bin/hmafeed /data/local/tmp/t16-hmafeed
$ adb -s R5CW41PT04M shell 'su -c "cp -f /data/local/tmp/t16-hmafeed /data/adb/modules/hidesu_oneshot/bin/hmafeed && chmod 755 …"'
c83716e36152438b28f358d57468ea03  /data/adb/modules/hidesu_oneshot/bin/hmafeed
-rwxr-xr-x 1 root root 50940 2026-12-01 11:43 /data/adb/modules/hidesu_oneshot/bin/hmafeed
```
（设备上原为 t12 版 49,369 B / md5 c5c3a48a…，已替换为 t14 版 50,940 B / md5 c83716e3…）

## 2) `hmafeed status`（关键片段，可直接贴报告）
```console
$ adb -s R5CW41PT04M shell 'su -c "sh /data/adb/modules/hidesu_oneshot/bin/hmafeed status"'
HMA 目录   : /data/misc/hide_my_applist_ggfraepcwzvmyytx
配置大小   : 400785 字节
黑名单条目 : 4
检测器作用域: 已在 scope（共 675 条；明细: hmafeed scope list）      <-- 条数正确，不再是空/报错
JSON 校验  : ok
---- 目标包 ----
  [已隐藏] me.weishu.kernelsu
  [已隐藏] org.frknkrc44.hma_oss
  [已隐藏] com.tailscale.ipn
  [已隐藏] moe.shizuku.privileged.api
备份       : /data/misc/hide_my_applist_ggfraepcwzvmyytx/config.json.hidesu-bak

$ ... hmafeed status 2>&1 | grep -c "Argument list too long"
0
$ ... hmafeed status 2>&1 | grep -c "scope 为空"
0
```

## 3) `hidesu status` / `hidesu check` 的 HMA 行
```console
$ hidesu status | grep -iE "hma|scope"
HMA黑名单 : on  4 条  管理器已隐藏

$ hidesu check | grep -iE "hma|scope|评分"
HideSU 自检  评分 86/100（可改善项健康度）   通过 42  警告 9  异常 10  跳过 1  共 62（其中固有项 8 不计分）
验收口径：隐藏目标达成 = 春秋 ≤1 项（仅 USB 调试固有项）；本评分仅作健康度参考
[ OK ] V02    HMA 已安装           HMA 就位
[ OK ] H01    HMA 配置就绪        找到 hide_my_applist_ggfraepcwzvmyytx
```

## 4) `hma_scope_count` 等 helper 单跑（同一 shell source lib + 函数段）
```console
$ sh /data/local/tmp/t16_check.sh   # source bin/lib.sh + 函数段后直调
count=675
pkgs_lines=675
detectors=com.chunqiunativecheck com.reveny.nativecheck
（设备只装了 4 个检测器中的这 2 个，故只列 2 个，符合预期）

$ sh /data/adb/modules/hidesu_oneshot/bin/hmafeed scope list | wc -l
675
$ sh /data/adb/modules/hidesu_oneshot/bin/hmafeed json
JSON ok
```

## 5) 中转文件与 boot_id
```console
$ ls /data/adb/hidesu/state/ | grep -c hma_scope.raw        # 进程退出后
0                                                        <-- EXIT trap 生效，无残留

$ date; echo BOOT_ID=$(cat /proc/sys/kernel/random/boot_id); settings get global adb_enabled
Tue Dec  1 11:45:15 CST 2026
BOOT_ID=2d8238b4-27ef-455c-a3fd-1690c7387b2f             <-- 与基线一致，全程零重启
1
```

## 验收核对
| 验收项 | 结果 | 证据 |
|---|---|---|
| status scope 条数 676 量级（≥670） | ✅ **675** | `检测器作用域: 已在 scope（共 675 条；明细: hmafeed scope list）`；`scope list \| wc -l`=675；`hma_scope_count`=675。675 而非 676 的口径：`hma_scope_pkgs` 只统计含点号的包名键，scope 对象里另有一个非包名键（extraSettings 之类）不计入；t10 的 676 是注入器「新增 480 + 已在 196」的自身计数。 |
| 不得出现 Argument list too long | ✅ | 直接 grep 计数 = 0（旧版同一命令必报 E2BIG，见 t10/t14 记录） |
| 不得再打印「scope 为空」 | ✅ | grep 计数 = 0 |
| hidesu status / hidesu check 的 HMA 行正常 | ✅ | status → `HMA黑名单 : on 4 条 管理器已隐藏`；check → `[ OK ] V02 HMA 已安装` / `[ OK ] H01 HMA 配置就绪`，评分 86/100 |
| hma_scope_count 单跑 676 量级 | ✅ | 675（另 pkgs_lines=675、detectors 列出已装 2 个检测器） |
| boot_id 全程记录、必要时才重启（只允许 soft） | ✅ | 11:43:35 与 11:45:15 两次采样均 2d8238b4-27ef-455c-a3fd-1690c7387b2f；**本次未发生任何重启**（连软重启都没有）；adb_enabled=1 |

## 收尾
设备侧临时文件已清理：`/data/local/tmp/{t16-hmafeed,t16_check.sh,t16_hmafeed_lib.sh,t16keys.txt}`；
state 目录无 `hma_scope.raw.*` 残留；无 bin/hidesu|hmafeed 常驻进程；`config.json` 未被本次操作改动（仅读取）。
