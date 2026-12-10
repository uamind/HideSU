# 06 · SELinux 检测面分析（春秋 Native check 4.6.3 / Pixel 9）

> 目标：把「设备取得ROOT权限/异常模块」「检测SELinux Policy时发现可疑问题」两项异常的数据源钉死，
> 给出可复现证据、逐条数据源、对应遮蔽手段与置信度。
> 采样时间：2026-11-26 11:43–12:15（真机 Pixel 9 / tokay，Android 17 / CP3A.261005.005，KernelSU 系）
> 全部实验均为只读探测或可回滚，未重启设备、未卸载应用。

---

## 0. 结论（先看这里）

1. **这两项都不读 `/sys/fs/selinux/policy` 文件内容。**
   它们是**内核 selinuxfs 的实时查询结果**：
   - #2 用 `/sys/fs/selinux/context` 做「上下文/类型是否存在」探测 → 命中即报关键词；
   - #3 用 `/sys/fs/selinux/access` 做「(源域, 目标类型, 类别)」访问向量查询 → 放行即报规则。

2. **执行探测的不是 App 主进程，而是 `com.chunqiunativecheck_zygote`，域为 `u:r:app_zygote:s0`。**
   Manifest 里 `android:useAppZygote="true"` + `android:zygotePreloadName="com.chunqiunativecheck.ChunqiuZygotePreload"`，
   借助 Android 的 App Zygote 拿到一个**对 selinuxfs 有读权限**的域；普通 app 域（`untrusted_app_34`）读 selinuxfs 会被 AVC 直接拒绝（本次抓到 30+ 条 denial）。

3. **因此：SUSFS `add_open_redirect` / 净化副本 / bind-mount 之类「改文件内容」的手段对这两项结构性无效**，
   因为内核回答的不是文件内容，而是策略数据库本身。这也解释了 10:53 那轮「policy 等长替换 + open_redirect」为何零效果。

4. 对方还内置了**反 hook 金丝雀**：
   - 静态哨兵：`u:r:chunqiu_context_oracle_sentinel:s0`（必须"不存在"，用于判定 oracle 是否可信）；
   - 动态哨兵：`u:r:chunqiu_oracle_<pid>_<ts>:s0`、`u:r:zygote_<pid>_<ts>:s0`（每次扫描随机生成，必须"不存在"）。
   → 任何"无脑返回成功/失败"的伪造都会被判定为 oracle 异常。可行的伪装必须**选择性拦截 + 其余透传内核**。

---

## 1. 检测架构

### 1.1 进程拓扑（扫描期间实测）

```
$ adb shell 'ps -A -o PID,PPID,USER,NAME | grep -i chunqiu'
20036 28468 u0_a361   com.chunqiunativecheck
20397 28468 u0_a361   com.chunqiunativecheck_zygote        <-- 关键
20410 20397 u0_a361   com.chunqiunativecheck_zygote        (fork 子进程)
20560 28470 u0_i9041  com.chunqiunativecheck:nms:...NativeMountProbeService   (isolated_app)
20564 28468 u0_a361   com.chunqiunativecheck:strict_control
20582 28468 u0_i9042  com.chunqiunativecheck:msi:...MountScanProbeService     (isolated_app)
```

| 进程 | uid | SELinux 域 | 备注 |
|---|---|---|---|
| com.chunqiunativecheck | 10361 | `u:r:untrusted_app_34:s0:c105,c257,c512,c768` | 主 UI / 汇总判定 |
| **com.chunqiunativecheck_zygote** | 10361 | **`u:r:app_zygote:s0:c512,c768`** | **SELinux 探测实际执行者** |
| :strict_control / :rfs / :apd | 10361 | untrusted_app_34（:apd 走 app zygote） | 辅助 |
| :nms / :msi | 9041/9042 | `u:r:isolated_app:s0:c512,c768` | 挂载探针 |

实测命令与输出：

```bash
adb shell 'su -c "for p in $(pidof com.chunqiunativecheck); do cat /proc/$p/attr/current; done"'
# u:r:untrusted_app_34:s0:c105,c257,c512,c768
adb shell 'su -c "cat /proc/$(pidof com.chunqiunativecheck_zygote)/attr/current"'
# u:r:app_zygote:s0:c512,c768
```

### 1.2 Manifest 依据（为什么能拿到 app_zygote 域）

```
$ apkanalyzer manifest print .cache/cq.apk | grep -E 'useAppZygote|zygotePreload|process='
<application android:zygotePreloadName="com.chunqiunativecheck.ChunqiuZygotePreload" ...>
    <service android:process=":apd" android:useAppZygote="true" />
    <service android:process=":rfs" />
    <service android:process=":msi" />
    <service android:process=":strict_control" />
    <service android:process=":nms" />
```

### 1.3 权限对照（关键差异，实测 AVC）

```
avc: denied { read } comm="probe-leaf-3" name="status" dev="selinuxfs"
  scontext=u:r:untrusted_app_34:s0:c105,c257,c512,c768 tcontext=u:object_r:selinuxfs:s0 tclass=file permissive=0
avc: denied { read } comm="probe-leaf-3" name="index"  dev="selinuxfs" ...
avc: denied { read } comm="probe-leaf-3" name="getattr" dev="selinuxfs" ...
```

平台策略里 `untrusted_app_all` 对 `selinuxfs` 是 **neverallow read/open**（`/system/etc/selinux/plat_sepolicy.cil:16710`），
而 `app_zygote` 有显式放行：

```
/system/etc/selinux/plat_sepolicy.cil:17095: (allow app_zygote selinuxfs (dir  (... search)))
/system/etc/selinux/plat_sepolicy.cil:17100: (allow app_zygote selinuxfs (file (ioctl read getattr lock map open watch watch_reads)))
```

→ 这就是「同样一台设备，普通 App 读不到、春秋读得到」的原因，也是后续伪装的落点必须覆盖 app_zygote 进程的原因。

---

## 2. 数据源逐条定位

### 2.0 总览（25s 全局 ftrace：kprobe on `do_filp_open`）

| selinuxfs 节点 | 25s 内 open 次数 | 打开者（comm） |
|---|---|---|
| `/sys/fs/selinux/status` | **509,439** | `cq-status-work-*`（17 线程，忙轮询） |
| `/sys/fs/selinux/context` | 95 | `chunqiunativecheck_zygote`(87) + ProbeService 若干 |
| `/sys/fs/selinux/access` | 81 | `chunqiunativecheck_zygote`(72) + servicemanager(9，无关) |
| `/sys/fs/selinux/class/*` | ~450 | 同上（process/file/dir/binder/unix_stream_socket…） |
| `/sys/fs/selinux/policy` | **1** | `probe-leaf-2`（疑似旁证/兜底，见 §3.1） |

原始数据：`docs/assets/selinux-01-node-counts.txt`

### 2.1 「设备取得ROOT权限/异常模块」

App 内原文：

```
检测到 SELinux 上下文关键词：u:r:ksu:s0, u:object_r:ksu_file:s0, u:r:magisk_file:s0,
u:object_r:magisk_file:s0, u:r:lsposed_file:s0, u:object_r:lsposed_file:s0
SELinux status: version=1 sequence=0 enforcing=1 policyload=0 deny_unknown=1
```

**数据源 A：`/sys/fs/selinux/context`（写 → 内核解析 context 字符串）**

抓到的原始写入（kprobe on `vfs_write`，`buf ~ "u:*"`，comm=`chunqiunativecheck_zygote`）：

```
buf="u:r:ksu:s0"                                         cnt=0xe
buf="u:object_r:ksu_file:s0"                             cnt=0x17
buf="u:r:magisk:s0"                                      cnt=0xe
buf="u:r:magisk_file:s0"                                 cnt=0x13
buf="u:object_r:magisk_file:s0"                          cnt=0x1a
buf="u:r:lsposed_file:s0"                                cnt=0x14
buf="u:object_r:lsposed_file:s0"                         cnt=0x1b
buf="u:r:xposed_data:s0" / "u:object_r:xposed_data:s0"   （策略里不存在 → 未上报）
buf="u:r:su:s0" / "u:r:shell:s0" / "u:object_r:system_data_file:s0"（存在但不在黑名单 → 未上报）
buf="u:r:chunqiu_context_oracle_sentinel:s0"             （哨兵）
buf="u:object_r:chunqiu_context_oracle_sentinel_file:s0" （哨兵）
buf="u:r:chunqiu_oracle_<pid>_<ts>:s0"                   （动态金丝雀）
```

**验证：内核只用"类型是否存在"回答它**（root shell 复跑，写成功=EINVAL? 见下）：

| 写入串 | 返回 | 说明 |
|---|---|---|
| `u:r:ksu:s0` | rc=0 | 类型 ksu 存在 |
| `u:object_r:ksu_file:s0` | rc=0 | 存在 |
| `u:r:magisk:s0` | **EINVAL** | 不存在 → 所以 App 没报 magisk 域 |
| `u:r:magisk_file:s0` | rc=0 | 类型存在（域形式也照样接受） |
| `u:object_r:magisk_file:s0` | rc=0 | 存在 |
| `u:r:lsposed_file:s0` / `u:object_r:lsposed_file:s0` | rc=0 | 存在 |
| `u:r:xposed_data:s0` | **EINVAL** | 不存在 |
| `u:r:chunqiu_context_oracle_sentinel:s0` | **EINVAL** | 哨兵（必须失败） |
| `u:object_r:zzz_nonexistent:s0` | **EINVAL** | 负样本 |

> 这张表与 App 上报的 6 条**逐条对得上**（存在的才报；magisk 域不存在故不报）。这是 #2 数据源最硬的证据。

**数据源 B：`/sys/fs/selinux/status`（selinux_status_t，20 字节）**

```
$ adb shell 'su -c od -An -tx1 /sys/fs/selinux/status'
 01 00 00 00 | 00 00 00 00 | 01 00 00 00 | 00 00 00 00 | 01 00 00 00
 version=1    sequence=0     enforcing=1    policyload=0   deny_unknown=1
```
与 App 打印的 `SELinux status:` 行**完全一致**。
该节点在 25s 内被打开 **50.9 万次**（17 个 `cq-status-work-*` 线程），属于忙轮询——大概率用于"策略是否被热加载/状态页是否被劫持"的时序侧信道，
目前在这台机器上读数是"正常值"，**不是**当前两项判红的直接原因。

**数据源 C：`/proc/thread-self/attr/current`**（自身域，作为基线；启动时读 2 次）

### 2.2 「检测SELinux Policy时发现可疑问题」

App 内原文（展开后抓到）：

```
检测到可疑 SELinux 上下文/规则关键词：
system_server execheap、untrusted_app -> ksu_file read、untrusted_app -> lsposed_file read、
zygote -> adb_data_file search
```

**数据源 A：`/sys/fs/selinux/access`（3 段式 AV 查询：`scon tcon tclass`）**

抓到的原始写入（同一 app_zygote 进程）：

```
buf="u:r:untrusted_app:s0 u:object_r:ksu_file:s0 6"        (class 6 = file)
buf="u:r:untrusted_app:s0 u:object_r:lsposed_file:s0 6"
buf="u:r:untrusted_app:s0 u:r:magisk:s0 50"
buf="u:r:system_server:s0 u:r:system_server:s0 2"          (class 2 = process → execheap)
buf="u:r:zygote:s0 u:object_r:adb_data_file:s0 8"
buf="u:r:untrusted_app:s0 u:r:untrusted_app:s0 2"
buf="u:r:magisk:s0 u:r:droidspacesd:s0 2"
```

**验证：内核直接给 AV 决策**（root shell 复跑同样查询）：

```
access [u:r:untrusted_app:s0 u:object_r:ksu_file:s0 6]      rc=0 resp=ffffffff ffffffff 0 ffffffff 1 0
access [u:r:untrusted_app:s0 u:object_r:lsposed_file:s0 6]  rc=0 resp=ffffffff ffffffff 0 ffffffff 1 0
access [u:r:zygote:s0 u:object_r:adb_data_file:s0 8]        rc=0 resp=10000000 ffffffff 0 ffffffff 1 0
access [u:r:system_server:s0 u:r:system_server:s0 2]        rc=0 resp=2257f7d  ffffffff 0 ffffffff 1 0
```

- 首字段是 allowed 位图：`ffffffff` 表示该类别**全放行** → 于是 App 报 `untrusted_app -> ksu_file read`。
- 这条规则来自 **KernelSU 运行期注入的 sepolicy**（原生策略里不存在 `ksu_file` 类型与对应 allow），所以本质上是在报"KSU 的补丁把 ksu_file 全开给 untrusted_app"。

**数据源 B：`/sys/fs/selinux/class/<cls>/index` + `/class/<cls>/perms/<perm>`**

用于把类名/权限名换算成 id 与位号（构造上面查询的 `tclass` 与比较位）：

```
/class/file/index        -> 6
/class/process/index     -> 2
/class/file/perms/read   -> 2
/class/process/perms/execheap -> 28
/class/dir/perms/search  -> 29
```

**数据源 C：`/sys/fs/selinux/policy`（25s 内仅 1 次 open，来自 `probe-leaf-2` 线程）**
经 §3.1 的证伪实验判定：**不是这两项的关键路径**（净化副本重定向后文本零变化；且上报串与 context/access 探测串逐条吻合，含哨兵）。

### 2.3 反检测设计（必须知道，否则伪装必翻车）

1. **静态哨兵**：`u:r:chunqiu_context_oracle_sentinel:s0`、`u:object_r:chunqiu_context_oracle_sentinel_file:s0`
   — 名字刻意不存在；若 oracle 被 hook 成"恒真"，哨兵会"存在"，直接判 oracle 不可信。
2. **动态金丝雀**：`u:r:chunqiu_oracle_<pid>_<uptime>:s0`、`u:r:zygote_<pid>_<uptime>:s0`
   — 每次扫描随机，必须 EINVAL；排除"按固定名字打表"的伪造。
3. **多进程交叉**：主进程（untrusted_app_34）读 selinuxfs 被 AVC 拒（denial 会打点），
   app_zygote 进程读成功——两路结果会被互相比对。
4. **status 忙轮询**（50 万次/25s）：疑似检测"状态页读取耗时/一致性"，对 hook 引入的额外延迟敏感。

---

## 3. 已排除的数据源（含证伪实验）

### 3.1 二进制策略文件 `/sys/fs/selinux/policy`

- 现状：SUSFS 已存在重定向（`.susfs.json`）：
  ```json
  "open_redirect": [{"target_path":"/sys/fs/selinux/policy","redirected_path":"/data/local/tmp/policy.bin","uid_scheme":"NonSu"}]
  ```
  且重定向目标确为净化副本（`strings policy.bin | grep -c ksu_file` = 0，含 `qzk_file/qzgisk_file/qzposed_file`）。
- 12:00 复测：强制重启 App 完整扫描一轮，两项文本**一字不变**，仍报 `u:r:ksu:s0 …`。
- 同时 ftrace 显示：整轮扫描对该文件只有 **1 次 open**，而 context/access 节点被写 95/81 次。
- 结论：**policy 文件不是这两项的数据源**（置信度：高）。

### 3.2 静态 contexts / precompiled 策略

```
/vendor/etc/selinux/precompiled_sepolicy      ksu_file=0 magisk_file=0 lsposed_file=0
/vendor/etc/selinux/vendor_sepolicy.cil       ksu_file=0 magisk_file=0 lsposed_file=0
/system/etc/selinux/plat_sepolicy.cil         ksu_file=0 magisk_file=0 lsposed_file=0
```
→ 静态文件里根本没有这些名字，排除（置信度：确定）。

### 3.3 文件 SELinux 标签（`lgetfilecon` / `getxattr("security.selinux")`）

- 设备上确实存在带标签的对象：`/data/adb/ksud` → `u:object_r:ksu_file:s0`；`/data/adb` 是 0700 root，App 连目录都进不去。
- 但上报串是**合成形式**：`u:r:magisk_file:s0`、`u:r:lsposed_file:s0` 在真机里不可能作为进程域出现（它们是 file 类型）。
  只有"按候选类型名同时拼出 `u:r:X` 与 `u:object_r:X` 去问内核"才会产生这种成对输出。
- 结论：不是文件标签读取（置信度：高）。

### 3.4 `/proc/<pid>/attr/current` 进程枚举

`/proc` 挂载参数 `hidepid=invisible`，普通 App 看不到别的 uid 进程；实测 `ps` 也看不到 ksu 进程。
→ 排除（置信度：确定）。

---

## 4. 复现命令集（可直接粘贴）

### 4.1 进程/域核对

```bash
adb shell 'su -c "ps -A -o PID,NAME | grep -i chunqiu"'
# 对每个 pid：
adb shell 'su -c "cat /proc/PID/attr/current; tr -d \\0 < /proc/PID/cmdline; echo"'
```

### 4.2 全局 ftrace：谁在 open selinuxfs

```bash
adb shell 'su -c "
T=/sys/kernel/tracing
echo 0 > $T/tracing_on
echo > $T/kprobe_events            # 清空旧探针（必要时先 echo 0 > events/kprobes/xxx/enable）
echo '"'"'p:cqfilp do_filp_open p=+0(+0(%x1)):string'"'"' >> $T/kprobe_events
echo 1 > $T/events/kprobes/cqfilp/enable
echo 524288 > $T/buffer_size_kb
echo > $T/trace; echo 1 > $T/tracing_on
am force-stop com.chunqiunativecheck; monkey -p com.chunqiunativecheck -c android.intent.category.LAUNCHER 1 >/dev/null
sleep 25; echo 0 > $T/tracing_on
grep -oE '"'"'p="/sys/fs/selinux/[a-z_/]+"'"'"' $T/trace | sort | uniq -c | sort -rn
"'
```

### 4.3 抓 selinuxfs 的写入内容（查询串本体）

```bash
adb shell 'su -c "
T=/sys/kernel/tracing
echo 0 > $T/tracing_on
echo '"'"'p:cqw vfs_write buf=+0(%x1):ustring'"'"' >> $T/kprobe_events
echo 1 > $T/events/kprobes/cqw/enable
echo '"'"'buf ~ "u:*"'"'"' > $T/events/kprobes/cqw/filter
echo 8192 > $T/buffer_size_kb; echo > $T/trace; echo 1 > $T/tracing_on
am force-stop com.chunqiunativecheck; monkey -p com.chunqiunativecheck -c android.intent.category.LAUNCHER 1 >/dev/null
sleep 25; echo 0 > $T/tracing_on
grep -oE '"'"'buf="[^"]*"'"'"' $T/trace | sort | uniq -c | sort -rn | head -40
"'
```

### 4.4 手工验证 context 节点（类型存在性 oracle）

```bash
adb shell 'su -c "
for c in u:r:ksu:s0 u:object_r:ksu_file:s0 u:r:magisk:s0 u:r:magisk_file:s0 u:r:lsposed_file:s0 u:r:chunqiu_context_oracle_sentinel:s0; do
  printf %s \"$c\" > /sys/fs/selinux/context && echo \"$c OK\" || echo \"$c EINVAL\";
done"'
```

### 4.5 手工验证 access 节点（AV 决策 oracle）

```bash
adb shell 'su -c "
exec 3<>/sys/fs/selinux/access
printf %s \"u:r:untrusted_app:s0 u:object_r:ksu_file:s0 6\" >&3
head -c 48 <&3; exec 3>&-"'
# resp: ffffffff ffffffff 0 ffffffff 1 0   ← allowed 位图
```

### 4.6 AVC 取证

```bash
adb shell 'su -c "dmesg | grep -i avc | grep -E "selinuxfs|app_zygote" | tail -30"'
```

---

## 5. 遮蔽手段（逐条给可行性 / 覆盖面 / 风险 / 置信度）

> 原则：**不能改内核答案**（无 deny 规则、不能卸载策略），只能"截住 App 的问句"或"改内核回话"。

### 5.1 方案 A（推荐）：进程内 **selinuxfs 语义代理**

在 `com.chunqiunativecheck_zygote`（及主进程）里 hook libc，对 4 类节点做**选择性伪答 + 其余透传**：

| 节点 | 拦截点 | 伪答规则 |
|---|---|---|
| `/sys/fs/selinux/context` | `openat` 返回代理 fd；`write` 拦截 | 把写入串与黑名单（`ksu`/`ksu_file`/`magisk`/`magisk_file`/`lsposed_file`/`xposed_data` 等类型名）比对：命中 → 返回 -1/EINVAL；**其余（含 sentinel、动态金丝雀）转发真 fd** ⇒ 内核照常回 EINVAL，oracle 自检通过 |
| `/sys/fs/selinux/access` | 同上 | 解析 `scon tcon tclass`：若 tcon 命中黑名单 → 返回全 0 位图（表示不允许）；否则透传 |
| `/sys/fs/selinux/class/*` | 只读拦截 | 一般无需处理；若伪造了 tclass 语义需同步伪造 index/perms 一致 |
| `/sys/fs/selinux/status` | `open`/`read`/`mmap` | 返回 20 字节合成页（version=1,sequence=0,enforcing=1,policyload=0,deny_unknown=1）；注意 mmap 路径要一并处理 |

- **落点**：Zygisk 模块（本仓库已有 pathmask/devmask 的 Zygisk 骨架）+ 原生 inline/PLT hook；
  hook 必须装在 **app_zygote fork 之前**（即在 `zygotePreloadName` 类加载前生效），否则 preload 类里缓存的 fd 会绕过。
- **必须覆盖的进程**：`com.chunqiunativecheck`、`com.chunqiunativecheck_zygote`（+其 fork 子进程）、`:apd`、`:rfs`、`:strict_control`、`:nms`、`:msi`（isolated uid 9041/9042）。
- **风险**：Zygisk-Next 是否向 `app_zygote` 派生进程注入**未验证**（这是本方案唯一的大不确定性）；
  若注入不到，退化方案：① 用 ptrace 注入 app_zygote 进程；② 改走方案 B。
- **置信度**：机制可行 **高**；"Zygisk 能覆盖 app_zygote" **中**；综合 **中高**。

### 5.2 方案 B（最稳，但要内核）：selinuxfs 过滤补丁

在 `security/selinux/selinuxfs.c` 的 `sel_write_context` / `sel_write_access` / `sel_read_status` 入口加：

```c
if (current_uid().val == TARGET_UID) {          // 10361
    if (is_blacklisted_type(buf)) return -EINVAL;
}
```

- 优点：对 hook 免疫（金丝雀天然通过——非黑名单一律走原逻辑），不依赖 Zygisk 覆盖能力。
- 代价：需要重编内核 / 维护 KSU 的 SUSFS 扩展补丁（与现有 susfs4ksu 同层）。
- 置信度：**高**。

### 5.3 方案 C：policy 文件重定向 / 净化副本 —— 对本两项**无效**

- 已验证：净化副本 + `open_redirect(uid_scheme=NonSu)` 在册，整轮扫描后文本零变化，且 ftrace 显示该文件整轮只被 open 1 次。
- 仍然值得保留（能挡住其它读 policy 的检查项，如 AVC 审计类），但**不能指望它消掉这两项**。
- 另注：本轮实测中，su 域读取未被重定向（符合 `NonSu` 语义），而"非 su 进程是否真的被重定向"本次未能构造独立探针，**未取得直接证据**——建议后续用一个受控非 su 进程做 AB 测试（见 §7）。

### 5.4 方案 D：SELinux 策略层 —— 不可行

- SELinux 没有 deny 规则；`neverallow` 是编译期断言，运行期无法"收回" `app_zygote` 对 selinuxfs 的 read。
- `magiskpolicy --live` 类工具只能 add allow，不能 revoke；改 `seapp_contexts` 又要写 /system 分区。
- 置信度：**高（不可行）**。

### 5.5 方案 E（治本，代价最高）：收窄 KSU 注入的宽规则

#3 报的 `untrusted_app -> ksu_file read`，根因是 KSU 注入的 sepolicy 把 `untrusted_app` 对 `ksu_file` 放成了 `ffffffff`（全权限）。
若修改 KSU 的 sepolicy patch（内核侧 `ksu_sepolicy` 规则表）把该 allow 收窄/删除，这一条会自然消失，且不需要任何 hook。
- 代价：改内核模块，影响面大；需要回归"su 是否还能用"。
- 置信度：根因判断 **高**；落地成本 **高**。

### 5.6 方案优先级建议

1. 先做 **方案 B 的轻量版**（只在 selinuxfs 三个 handler 前置过滤，uid 白名单）——最确定、最省事，且不依赖 Zygisk 覆盖面。
2. 并行验证 **方案 A** 的 Zygisk 覆盖能力（能否注入 `com.chunqiunativecheck_zygote`），作为不碰内核的备选。
3. 方案 E 作为长期治本（配合 KSU 版本升级）。

---

## 6. 验收与回归

判定"该项已遮蔽"的充要条件：

1. App 再次完整扫描，两项**不再出现在异常列表**；
2. 同时 **不能** 出现新的 SELinux 相关异常（例如"oracle 不可信/状态异常"）——说明哨兵与金丝雀仍然工作正常；
3. `adb shell 'su -c "dmesg | grep -c avc"' ` 不因伪装新增大量 denial（避免打点）；
4. 回归项：`getenforce` 仍 Enforcing；`su -c id` 仍 `u:r:ksu:s0`；目标 App 其它项（挂载/风险应用）不回退。

建议脚本化：`module/bin/selfcheck.sh` 增补一节 `selinux-oracle`，用上面的 `context`/`access` 探测自检"黑名单类型仍存在但 App 视角看不到"。

---

## 7. 未决问题（交给后续任务）

| # | 问题 | 影响 | 建议验证方式 |
|---|---|---|---|
| 1 | Zygisk-Next 是否向 `app_zygote` 派生进程注入？ | 决定方案 A 是否成立 | 给 `com.chunqiunativecheck` 配 scope 后，扫描期间 `grep -l <module>.so /proc/<zygote_pid>/maps` |
| 2 | `/sys/fs/selinux/policy` 那 1 次 open 是谁/干什么 | 判断要不要额外遮 policy | 给 `probe-leaf-*` 线程打 kprobe 栈回溯，或 hook 其 read 长度 |
| 3 | `access` 响应字段（`allowed auditallow auditdeny seqno`）精确解码 | 影响伪答位图构造 | 用已知 allow/deny 的二元组做标定 |
| 4 | `status` 50 万次/25s 轮询在测什么 | 若为时序侧信道，hook 引入延迟会被打点 | 对比"读 status 的耗时分布"与判定结果；尝试注入延迟看是否变红 |
| 5 | SUSFS `open_redirect` 对非 su 进程是否真的生效 | 决定 policy 层遮蔽的可用性 | 造 A/B 两个文件 + 一个受控非 su 进程（如自写 test apk）做 AB 测试 |

---

## 8. 补充 · 用户态可行性验证（t7）

> 问题：纯用户态（Zygisk 模块）能不能干预 `com.chunqiunativecheck_zygote`（`u:r:app_zygote:s0`）里的 selinuxfs 查询？
> 采样：2026-11-26 12:17–12:26，设备未重启、未安装/卸载任何应用。
> 原始证据：[t7-injection-evidence.txt](assets/t7-injection-evidence.txt)

### 8.1 结论

**有条件可行（是）。** 三条判断：

1. **注入管线覆盖 app_zygote 进程**（置信度：中高）。
   `com.chunqiunativecheck_zygote` 的 `PPid=1085`（`zygote64`，`u:r:zygote:s0`），它就是 **zygote 的普通一次 fork**，
   只是被 `seapp_contexts` 因 `android:useAppZygote` 指到了 `app_zygote` 域——不是独立二进制、也不是二次 zygote。
   实测 Zygisk Next 的载荷在 zygote64 里占 4 段匿名可执行映射（`2c1047b000/2c105a4000/2c105cf000/2c1109b000`）；
   这些段会被 fork 继承，**作用域内的进程保留它们，无作用域的进程被清掉**（Settings/GMS/目标主进程/目标 helper 均为 0 段）。
   既然 helper 里这 4 段也被清掉，说明 **loader 在该进程地址空间里执行过**，而不是被跳过。

2. **但当前设备上没有任何模块对该包生效**，所以实测看不到任何模块代码（`znctl dump-zn` 显示 LSPosed 作用域只有 `fusefixer → com.google.android.providers.media.module`）。
   即："没派活"，不是"不支持"。要拿到阳性证据必须给该包配作用域，这需要装模块并重启一次——本轮明确不做。

3. **hook 落点可行**：`libchunqiunative.so` 的探测全部走 libc 符号（`open` / `__open_2` / `__openat_2` / `write` / `__write_chk` / `read` / `pread`），
   没有直接内联 `svc`。in-process PLT/inline hook 能覆盖，**但必须同时挂 `_FORTIFY` 变体**。

### 8.2 证据链（摘要）

| # | 观测 | 数据 | 含义 |
|---|---|---|---|
| E1 | helper 的父进程 | `PPid=1085`（`zygote64`，`u:r:zygote:s0`），`ctx=u:r:app_zygote:s0:c512,c768` | app_zygote 不是特殊 fork 路径，就是 zygote 的一次 fork |
| E2 | zygote 内 Zygisk 载荷 | 4 段匿名可执行映射 `2c1047b000/2c105a4000/2c105cf000/2c1109b000` | zygisk 已驻留 zygote，子进程会继承 |
| E3 | 作用域内进程 | media provider(3545)=3 段、lsposed manager(19459)=3 段 | 有模块可加载时载荷保留 |
| E4 | 无作用域进程 | Settings(2980)=0、GMS(3196)=0、目标主进程=0、目标 helper=0 | 载荷被清理 ⇒ loader 在实际执行（含 helper） |
| E5 | 模块作用域现状 | 只有 fusefixer → com.google.android.providers.media.module | 目标包当前属于「没派活」，不是「不支持」 |
| E6 | Zygisk Next 状态 | zygote_states=1 / inject_state=1 / hook_mode=255；modules64=zygisk_lsposed,playintegrityfix,devmask | 注入框架本身健康 |
| E7 | libc 导入 | open / __open_2 / __openat_2 / write / __write_chk / read / pread / mmap | hook 落点存在，需覆盖 fortify 变体 |
| E8 | ptrace 可达性 | /proc/<pid>/mem 对自家 shell、init、目标 App 全部 EIO | ptrace 路线不可用 |
### 8.3 能力边界与失败模式（重要）

| 边界 | 说明 | 影响 |
|---|---|---|
| 必须 fork 时加载 | helper 生命周期很短（启动后出现、扫描结束即退；pidof 采样 184 次才命中），**不能事后 attach**；只能靠 zygote fork 时随进程加载 | 决定了只能用 Zygisk，不能用"检测到再注入" |
| fortify 变体 | `__open_2` / `__openat_2` / `__write_chk` 与 `open` / `openat` / `write` 并存 | 只挂常用符号会漏 |
| 反 hook 金丝雀 | `u:r:chunqiu_context_oracle_sentinel:s0`、`u:r:chunqiu_oracle_<pid>_<ts>:s0`、`u:r:zygote_<pid>_<ts>:s0` 必须 EINVAL | 伪答必须"黑名单选择性拦截 + 其余透传内核"；恒真/恒假会被判 oracle 不可信 |
| fork 子进程 | helper 会再 fork（观测到 helper 的子进程）；hook 在 fork 后仍生效（内存继承），但若子进程 `exec` 别的程序则丢失 | 目前 ftrace 显示 selinuxfs 写入的 comm 都是 `...ivecheck_zygote`，未见 exec 路径，风险低 |
| 进程覆盖面 | 主进程 / `_zygote` / `:apd` / `:rfs` / `:strict_control` / `:nms` / `:msi`（isolated uid）都要覆盖 | 只覆盖主进程会漏掉真正的 oracle 调用者 |
| ptrace 路线不可用 | 本机 `/proc/<pid>/mem` 对自家 shell(ksu)、init、目标 App 均返回 EIO | 不要指望 ptrace/frida 类注入，必须走 Zygisk |

### 8.4 若走这条路线的落地要求

1. 模块必须**作用域覆盖** `com.chunqiunativecheck`（Zygisk 的 scope / denylist 取反），且 companion 要在 `app_zygote` fork 时完成加载；
2. hook 集合：`open`/`openat`/`openat2` + `__open_2`/`__openat_2`（返回代理 fd），`write`/`__write_chk`（context/access 的查询串判定），`read`/`pread`（伪造 AV 应答、status 页）；
3. 判定逻辑：类型名黑名单（`ksu`/`ksu_file`/`magisk`/`magisk_file`/`lsposed_file`/`xposed_data`）命中才失败/返回拒绝，其余一律转发真 fd；
4. 必须做**一次重启后的端到端验证**：装上探针模块 → 重启 → 复扫 → 三项中 #2/#3 是否消失，且不出现新的 SELinux 相关异常。

### 8.5 与内核方案（§5.2）的取舍

| | 用户态（Zygisk） | 内核（selinuxfs 过滤） |
|---|---|---|
| 验证成本 | 需一次重启 | 需重编/重刷内核（成本更高） |
| 覆盖面 | 依赖 scope 配全 7 个进程；isolated/`_zygote` 有漏配风险 | 按 uid 过滤，天然全覆盖 |
| 反 hook 风险 | 高（金丝雀/多进程交叉/时序） | 低（只改内核回话，hook 检测不到） |
| 与现有组件契合 | 与 pathmask/devmask 同栈 | 与 pathmask 的内核 hook 同栈（已有 `pathmask.ko`/`procguard.ko` 先例） |

**建议**：把 Zygisk 路线作为"不碰内核的候选"，但仍以 §5.2 的内核 selinuxfs 过滤为主方案；
若坚持用户态，先用一个**只写日志、不改行为**的探针模块确认"模块确实加载进 `_zygote` 进程"，再上真实 hook。


## 9. 模块定案（t3）：selharden 只做能验证的事

本节把 §5 的手段收窄成可交付的实现边界，代码见 `module/bin/selharden`，细节见
[08-selharden-实现与边界.md](08-selharden-实现与边界.md)。

### 8.1 采纳 / 否决

| §5 方案 | 定案 | 理由 |
|---|---|---|
| A 进程内 selinuxfs 语义代理（Zygisk + hook） | **保留为下游 t8** | t7：Zygisk 载荷确实在 zygote64 内，app_zygote 只是普通 fork；但目标包尚无阳性注入证据 → 先做只打日志的探针，再谈真 hook |
| B 内核 selinuxfs 过滤补丁 | **唯一治本路径** | 需重编内核；本机 `CONFIG_KSU_SUSFS_SELINUX_HIDE` 未编译，CLI 也无对应子命令 |
| C policy 净化 + open_redirect | **否决（不实现）** | t2 空文件实验：异常数 7→7、#2/#3 文案一字不变；ftrace 显示整轮只 open 1 次 → 不是数据源 |
| D 运行期改策略 | 不可行 | SELinux 无 deny 规则，`neverallow` 是编译期断言 |
| E 收窄 KSU 注入的宽规则 | 长期治本（改内核） | #3 的 `ksu_file → ffffffff` 来自 KSU 注入 sepolicy |

### 8.2 模块实际做的三件事

1. **能力矩阵**：`selinux_hide` / `avc_log_spoofing` / `uname` / `cmdline_or_bootconfig` 三方判定
   （特性表 + `/proc/config.gz` + dmesg 回执）；未编译的显式标「内核不支持」。
   本机实测：`selinux_hide=not-compiled`；`avc_log_spoofing=cli-confirmed`（有回执但特性表未列）。
2. **sus_path 批量下发**：`/data/adb`、`/data/adb/ksu`、`/data/adb/modules`、
   `/data/adb/modules/zygisk_lsposed`、`/data/adb/lspd`、`/data/adb/hidesu`、tmp 残留等；
   幂等（持久化列表比对）+ 运行期补发；只对 umount 标记且 uid≥10000 的进程生效。
3. **bootconfig 对齐**：`verifiedbootstate/flash.locked/vbmeta.device_state/digest` 与 `ro.boot.*` 一致；
   开机自动下发、可回滚（记录原值并恢复）。

### 8.3 与 §6 验收口径的关系

§6 的「充要条件」不变：两项从异常列表消失才算遮蔽。本模块**不声称**达成该条件，
而是把 S01/S06 探针做成常态化监控：

- `/sys/fs/selinux/context`：逐条探测 `ksu/ksu_file/lsposed_file/magisk_file` 等类型是否存在；
- `/sys/fs/selinux/access`：查询 `u:r:untrusted_app:s0 u:object_r:ksu_file:s0 6` 的 allowed 位图；
- 探针自带**对照 + 哨兵**（`u:object_r:system_data_file:s0` 必须 exist；
  `u:r:chunqiu_context_oracle_sentinel:s0` 必须 absent），避免把「读不到 selinuxfs」误报成「已遮蔽」。

真机一次输出（本轮）：

```
SELinux 探针  : 对照=exist 哨兵=absent 暴露=1
内核仍报类型  : u:r:ksu:s0 u:object_r:ksu_file:s0 u:r:lsposed_file:s0 u:object_r:lsposed_file:s0 u:r:magisk_file:s0 u:object_r:magisk_file:s0
access(ksu_file) : ffffffff
```

### 8.4 持久化语义（本轮复核）

- `cmdline_or_bootconfig`：**开机自动下发**，重启后仍生效；
- `open_redirect`：**开机不会自动下发**（重启后 dmesg 无 `add_open_redirect`，功能上无效），
  且运行期注册无 remove 命令，只能重启清除；
- `sus_path`：持久化可 `config sus_path remove`，运行期内核标记 v2.4.0 无 remove，重启清零。

> 结论一句话：**#2/#3 是内核面，模块的贡献是把「不可绕过」变成可观测、可验收、可回滚的常态项。**
| [t7-injection-evidence.txt](assets/t7-injection-evidence.txt) | t7 用户态注入面证据（进程域 / zygisk 载荷映射 / libc 导入） |

## 附录 A · 证据文件

| 文件 | 内容 |
|---|---|
| [selinux-01-node-counts.txt](assets/selinux-01-node-counts.txt) | 25s 全局 ftrace 的 selinuxfs 节点 open 计数 + 打开者 |
| [selinux-02-queries.txt](assets/selinux-02-queries.txt) | 抓到的 selinuxfs 写入串全表（context 探测 + access 查询 + 金丝雀） |
| [selinux-03-avc.txt](assets/selinux-03-avc.txt) | AVC denial 样本（untrusted_app 读 selinuxfs 被拒 / app_zygote dyntransition 被拒）+ 按节点统计 |
| [pixel9-item2-selinux-keywords.png](assets/pixel9-item2-selinux-keywords.png) | #2 展开原文 |
| [pixel9-item3-selinux-policy-rules.png](assets/pixel9-item3-selinux-policy-rules.png) | #3 展开原文 |

---

## 附录 B · 关键原始串（摘自 02-queries）

```
# context 存在性探测（app_zygote 进程）
u:r:ksu:s0 / u:object_r:ksu_file:s0
u:r:magisk:s0 / u:r:magisk_file:s0 / u:object_r:magisk_file:s0
u:r:lsposed_file:s0 / u:object_r:lsposed_file:s0
u:r:xposed_data:s0 / u:object_r:xposed_data:s0
u:r:su:s0 / u:r:shell:s0 / u:object_r:system_data_file:s0
u:r:chunqiu_context_oracle_sentinel:s0
u:object_r:chunqiu_context_oracle_sentinel_file:s0
u:r:chunqiu_oracle_<pid>_<ts>:s0            ← 动态金丝雀
u:r:zygote_<pid>_<ts>:s0                    ← 动态金丝雀

# access 查询（scon tcon tclass）
u:r:untrusted_app:s0 u:object_r:ksu_file:s0 6
u:r:untrusted_app:s0 u:object_r:lsposed_file:s0 6
u:r:untrusted_app:s0 u:r:magisk:s0 50
u:r:system_server:s0 u:r:system_server:s0 2
u:r:zygote:s0 u:object_r:adb_data_file:s0 8
u:r:untrusted_app:s0 u:r:untrusted_app:s0 2 / 0
u:r:magisk:s0 u:r:droidspacesd:s0 2
u:r:shell:s0 u:r:su:s0 2
u:r:system_server:s0 u:object_r:apk_data_file:s0 6
```
