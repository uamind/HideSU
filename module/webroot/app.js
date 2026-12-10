/* ============================================================
   HideSU WebUI · 控制器
   运行环境: KernelSU / MMRL WebView (window.ksu.exec)
   预览环境: 浏览器 (内置 mock 数据, 无需 root)
   ============================================================ */
(function () {
  'use strict';

  var BASE = '/data/adb/modules/hidesu_oneshot/bin';
  var qs = new URLSearchParams(location.search);
  var REAL = !!(window.ksu && typeof window.ksu.exec === 'function');
  var THEMES = ['aurora', 'frost', 'matrix'];
  var THEME_NAME = { aurora: '霓虹暗夜', frost: '极简晨雾', matrix: '终端矩阵' };

  /* ------------------------- 内置 mock ------------------------- */
  var MOCK_STATUS = {
    ok: true, version: '1.0.0',
    env: { type: 'kernelsu', ksu: '3.3.1', susfs: true, susfs_ver: 'v2.0.0', zygisk: true,
           android: '15', kernel: '6.6.30-android15-8-g8f2c1a', arch: 'aarch64', selinux: 'Enforcing' },
    applied: true, applied_ts: 1764116400, score: 92,
    layers: [
      { id: 'L1', name: '内核遮蔽', state: 'on' },
      { id: 'L2', name: '挂载隔离', state: 'on' },
      { id: 'L3', name: '属性清洗', state: 'on' },
      { id: 'L4', name: '应用可见', state: 'partial' },
      { id: 'L5', name: '完整性', state: 'on' }
    ],
    deps: [
      { id: 'zygisk-next', name: 'Zygisk Next', kind: 'module', installed: true, version: '1.5.3' },
      { id: 'zygisk-assistant', name: 'Zygisk Assistant', kind: 'module', installed: true, version: 'v2.1.4' },
      { id: 'tricky-store', name: 'Tricky Store', kind: 'module', installed: true, version: 'v1.4.1' },
      { id: 'pif', name: 'Play Integrity Fork', kind: 'module', installed: true, version: 'v19' },
      { id: 'hma', name: 'Hide My Applist', kind: 'apk', installed: true, version: '3.8.3' }
    ],
    targets: ['com.chunqiunativecheck'],
    /* 无 ksu 预览用：与真机 hidesu status --json 的 stage 对象同形（t8 契约） */
    stage: {
      current: 'S3', next: 'S4', done: false, progress: 57,
      pending_reboot: false, pending_reboot_flag: false, pending_stage: '', reboot_seen: false,
      failed_at: '', failed_reason: '', zygisk_gate: 'open', gate: 'open', kmi: 'android15-6.6',
      last_status: 'partial', last_ts: 1764200000, reboot_count: 0, max_reboots: 5,
      resume: 'S4', last_run: { ok: true, stage: 'S3', status: 'partial' }
    }
  };

  var CK = [
    ['R01','root','su 二进制暴露','pass','7 条常见 su 路径均不可见','L1',10],
    ['R02','root','busybox 存在','pass','未发现 system 内 busybox','L1',6],
    ['R03','root','/data/adb 可枚举','pass','/data/adb 不可枚举','L1',10],
    ['R04','root','KernelSU 数据目录','pass','未发现 /data/adb/ksu','L1',8],
    ['R05','root','Magisk 数据目录','pass','未发现 /data/adb/magisk','L1',8],
    ['R06','root','模块目录可见','pass','模块目录不可见','L1',8],
    ['R07','root','自身数据目录','bad','/data/adb/hidesu 对目标仍可访问','L1',6],
    ['R08','root','临时目录残留','pass','无可疑残留','L1',4],
    ['R09','root','/sbin 遗留','pass','/sbin 干净','L1',4],
    ['R10','root','debug_ramdisk','pass','无 /debug_ramdisk','L1',4],
    ['M01','mount','system 被 overlay','pass','system 无 overlay','L2',10],
    ['M02','mount','模块回环挂载','pass','无模块挂载点','L2',8],
    ['M03','mount','mountinfo 泄漏','pass','mountinfo 干净','L2',6],
    ['M04','mount','挂载命名空间','warn','独立命名空间（属正常）','L2',3],
    ['M05','mount','自身模块启用','pass','模块启用中','L2',4],
    ['P01','proc','守护进程可见','pass','无 root 守护进程','L2',10],
    ['P02','proc','内核串特征','pass','无 KSU/SUSFS 标记','L1',10],
    ['P03','proc','内核符号泄漏','pass','kallsyms 干净','L1',8],
    ['P04','proc','内核模块表','pass','/proc/modules 干净','L1',6],
    ['P05','proc','SELinux 状态','pass','Enforcing','L2',8],
    ['P06','proc','进程 SELinux 域','warn','root 上下文（非目标进程）','L2',6],
    ['A01','prop','ro.debuggable','pass','ro.debuggable=0','L3',10],
    ['A02','prop','ro.secure','pass','ro.secure=1','L3',8],
    ['A03','prop','ro.build.tags','pass','ro.build.tags=release-keys','L3',8],
    ['A04','prop','ro.build.type','pass','ro.build.type=user','L3',4],
    ['A05','prop','ro.boot.verifiedbootstate','pass','ro.boot.verifiedbootstate=green','L3',10],
    ['A06','prop','ro.boot.flash.locked','pass','ro.boot.flash.locked=1','L3',8],
    ['A07','prop','ro.boot.vbmeta.device_state','pass','=locked','L3',8],
    ['A08','prop','ro.adb.secure','pass','ro.adb.secure=1','L3',3],
    ['A09','prop','ro.force.debuggable','pass','=0','L3',3],
    ['A10','prop','OEM 解锁开关','pass','sys.oem_unlock_allowed=0','L3',4],
    ['Z01','zygisk','Zygisk 运行时','pass','Zygisk-Next 已启用','L2',8],
    ['Z02','zygisk','denylist 强制卸载','pass','Zygisk-Assistant 已启用','L2',8],
    ['Z03','zygisk','LSPosed 目录','pass','无 LSPosed 目录','L2',6],
    ['Z04','zygisk','Riru 痕迹','pass','无 Riru 残留','L2',4],
    ['I01','integrity','KeyStore 证明','pass','TrickyStore + keybox 就位','L5',10],
    ['I02','integrity','DroidGuard 修正','pass','PIF 已启用','L5',8],
    ['I03','integrity','目标进入证明链','warn','target.txt 未含目标包','L5',6],
    ['I04','integrity','GMS 存在','pass','含 GMS','L5',2],
    ['V01','app','管理器包可见','pass','无 root 管理器包','L4',10],
    ['V02','app','HMA 已安装','pass','HMA 就位','L4',6],
    ['V03','app','目标包配置','pass','目标: com.chunqiunativecheck','L4',4],
    ['V04','app','模块目录暴露','warn','模块目录可枚举','L4',3],
    ['D01','debug','TracerPid','pass','TracerPid=0','L2',6],
    ['D02','debug','Frida 端口','pass','27042 未监听','L2',8],
    ['D03','debug','调试进程','pass','无调试进程','L2',6],
    ['E01','env','模拟器特征','pass','非模拟器','L2',8],
    ['E02','env','指纹签名类型','pass','release 签名','L3',6],
    ['E03','env','KSU 进程残留','skip','无 ksu 进程','L2',4],
    ['S01','susfs','SELinux 类型遮蔽','warn','内核未编译 selinux_hide：#2/#3 属内核面','L1',0],
    ['S02','susfs','SUSFS 特性一致性','pass','avc_log_spoofing=cli-confirmed（回执为准）','L1',0],
    ['S03','susfs','sus_path 覆盖率','pass','覆盖 12/12','L1',6],
    ['S04','susfs','LSPosed dex2oat 面','pass','dex2oat64 源目录已纳入 sus_path','L1',4],
    ['S05','susfs','app_zygote 探测进程','warn','pid=13837 域=u:r:app_zygote:s0','L1',0],
    ['S06','susfs','SELinux oracle 暴露面','warn','内核仍报 6 个黑名单类型','L1',0],
    ['S07','susfs','bootconfig 对齐','pass','3 键 + digest 与 ro.boot.* 一致','L1',4]
  ];

  /* t5 方案 E：固有项（inherent）口径——root 运行时事实暴露，仍探测展示但不计入能力评分；
     验收口径 = 春秋 ≤1 项（USB 调试为取证通道固有项），selfcheck 分数仅作健康度参考 */
  var INHERENT = { R01: 1, R03: 1, R04: 1, R06: 1, R07: 1, M01: 1, P03: 1, S06: 1 };
  var MOCK_CHECK = { ok: true, score: 92, ts: 1764116400,
    caveat: 'score=可改善项健康度（固有项不计入）；验收口径=春秋 ≤1 项（USB 调试为取证通道固有项）；root 视角扫描，最终裁决以目标 App 实测为准',
    items: CK.map(function (r) {
      return { id: r[0], group: r[1], name: r[2], status: r[3], detail: r[4], layer: r[5], weight: r[6], inherent: !!INHERENT[r[0]] };
    }) };
  MOCK_CHECK.total = MOCK_CHECK.items.length;
  MOCK_CHECK.pass = MOCK_CHECK.items.filter(function (i) { return i.status === 'pass'; }).length;
  MOCK_CHECK.warn = MOCK_CHECK.items.filter(function (i) { return i.status === 'warn'; }).length;
  MOCK_CHECK.bad = MOCK_CHECK.items.filter(function (i) { return i.status === 'bad'; }).length;
  MOCK_CHECK.skip = MOCK_CHECK.items.filter(function (i) { return i.status === 'skip'; }).length;

  var MOCK_LOG = [
    '09:41:02 [INFO] ===== HideSU apply 开始 =====',
    '09:41:02 [INFO] 平台: KernelSU 3.3.1 / Android 15 / aarch64',
    '09:41:03 [INFO] 依赖: zygisk-next 1.5.3 已安装，跳过',
    '09:41:03 [INFO] 依赖: tricky-store v1.4.1 已安装，跳过',
    '09:41:03 [INFO] 依赖: hma 3.8.3 已安装，跳过',
    '09:41:04 [INFO] SUSFS: 下发 8 条 sus_path / 3 条 set_umount',
    '09:41:04 [INFO] 挂载: zygisk-assistant denylist 强制卸载 on',
    '09:41:05 [INFO] 属性: 10/10 写入成功 (resetprop)',
    '09:41:05 [INFO] 应用: target.txt += com.chunqiunativecheck',
    '09:41:06 [INFO] 完整性: keybox 就位，Play Integrity 链路可用',
    '09:41:07 [WARN] 自检: L4 模块目录仍可枚举，建议开启 SUSFS',
    '09:41:07 [INFO] ===== apply 完成，评分 92/100 ====='
  ].join('\n');

  /* ------------------------- 桥接 ------------------------- */
  function exec(cmd) {
    if (REAL) {
      try { return Promise.resolve(window.ksu.exec(cmd)); } catch (e) { return Promise.resolve(''); }
    }
    return Promise.resolve('');
  }
  function toast(msg) {
    if (REAL && window.ksu && window.ksu.toast) { try { window.ksu.toast(msg); } catch (e) {} }
    var t = document.getElementById('toast');
    t.textContent = msg; t.classList.add('show');
    clearTimeout(t._tm); t._tm = setTimeout(function () { t.classList.remove('show'); }, 1800);
  }

  /* ------------------------- 渲染 ------------------------- */
  var state = { status: MOCK_STATUS, check: MOCK_CHECK, log: MOCK_LOG };

  function el(id) { return document.getElementById(id); }
  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"]/g, function (c) {
      return ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c];
    });
  }

  var LAYER_ICON = { L1: 'i-shield', L2: 'i-box', L3: 'i-cog', L4: 'i-scan', L5: 'i-check' };
  var LAYER_DESC = {
    L1: 'SUSFS 路径遮蔽 / 内核符号隐藏',
    L2: 'Zygisk 注入隔离 + denylist 卸载',
    L3: 'ro.* 属性清洗 / 启动状态伪装',
    L4: '应用列表隔离 / 包可见性',
    L5: 'KeyStore 证明 + DroidGuard 修正'
  };

  /* ------------------------- 安装阶段进度（T9） ------------------------- */
  /* 与 bin/hidesu status --json 的 stage 对象对齐（t8 契约）：current 取 INIT/S0..S5/DONE，
     未知取值一律按 INIT 处理；pending_reboot 是「有效值」，DONE 时恒假，进度只看 progress。 */
  var STAGE_DEF = [
    ['S0', '探测与备份', '探测'],
    ['S1', 'Zygisk 基座', '基座'],
    ['S2', '证明链', '证明'],
    ['S3', '应用列表隔离', '隔离'],
    ['S4', '内核补丁', '内核'],
    ['S5', '应用与自检', '自检']
  ];
  var STAGE_RANK = { INIT: -1, S0: 0, S1: 1, S2: 2, S3: 3, S4: 4, S5: 5, DONE: 6 };

  function stageTitle(code) {
    for (var i = 0; i < STAGE_DEF.length; i++) { if (STAGE_DEF[i][0] === code) return STAGE_DEF[i][1]; }
    return '';
  }

  function stageFlagList(st, doneAll, failed) {
    var out = [];
    if (doneAll) out.push(['on', '流水线完成']);
    /* 重启相关只在未完成时展示：DONE 后 pending_stage 可能仍留痕，但那只是「谁在等」 */
    if (!doneAll && st.pending_reboot) {
      out.push(['partial', '待重启 ' + (st.pending_stage || '—')]);
    } else if (!doneAll && st.reboot_seen && st.pending_stage) {
      out.push(['partial', '重启已完成 · 待续跑 ' + st.pending_stage]);
    }
    if (failed) out.push(['bad', '失败 ' + failed]);
    if (st.zygisk_gate === 'blocked' || st.gate === 'blocked') out.push(['bad', 'Zygisk 门禁关闭']);
    var lr = st.last_run;
    if (lr && lr.stage) out.push(['off', '上次 ' + lr.stage + ' ' + (lr.status || '')]);
    return out;
  }

  function renderStage(s) {
    var hint = el('stageHint'), track = el('stageTrack'), flags = el('stageFlags'), meta = el('stageMeta');
    if (!hint || !track) return;
    if (!s || typeof s !== 'object') {
      hint.textContent = '—';
      track.innerHTML = '<div class="stage-empty">未读到阶段状态（hidesu 版本过旧）</div>';
      if (flags) flags.innerHTML = '';
      if (meta) meta.innerHTML = '';
      return;
    }

    var doneAll = !!s.done || s.current === 'DONE';
    var rank = STAGE_RANK[s.current];
    if (typeof rank !== 'number') rank = -1;   /* INIT 与未知取值都按「还没开始」 */
    var pct = Number(s.progress);
    if (!isFinite(pct)) pct = doneAll ? 100 : 0;
    pct = Math.max(0, Math.min(100, pct));
    var failed = s.failed_at || '';
    var doneCount = doneAll ? STAGE_DEF.length : Math.max(0, Math.min(STAGE_DEF.length, rank + 1));

    hint.textContent = doneAll ? 'DONE · 全部完成' : s.current + ' · 已完成 ' + doneCount + '/' + STAGE_DEF.length;

    var nodes = STAGE_DEF.map(function (d, i) {
      var cls = 'snode';
      if (doneAll || i <= rank) cls += ' done';
      else if (i === rank + 1) cls += ' next';
      if (failed === d[0]) cls += ' fail';
      return '<div class="' + cls + '" title="' + esc(d[0] + ' · ' + d[1]) + '"' +
        (s.current === d[0] ? ' aria-current="step"' : '') + '>' +
        '<i class="dot"></i><b>' + d[0] + '</b><span>' + esc(d[2]) + '</span></div>';
    }).join('');

    track.innerHTML =
      '<div class="stage-rail" role="progressbar" aria-label="安装阶段进度"' +
        ' aria-valuemin="0" aria-valuemax="100" aria-valuenow="' + Math.round(pct) + '">' +
        '<i style="width:' + pct.toFixed(1) + '%"></i></div>' +
      '<div class="stage-nodes">' + nodes + '</div>';

    if (flags) {
      flags.innerHTML = stageFlagList(s, doneAll, failed).map(function (p) {
        return '<span class="pill ' + p[0] + '">' + esc(p[1]) + '</span>';
      }).join('');
    }

    if (meta) {
      var bits = [];
      if (!doneAll && s.next) {
        bits.push('下一阶段 <b>' + esc(s.next) + (stageTitle(s.next) ? ' · ' + esc(stageTitle(s.next)) : '') + '</b>');
      }
      if (s.kmi) bits.push('KMI <span class="k">' + esc(s.kmi) + '</span>');
      if (isFinite(Number(s.max_reboots)) && Number(s.max_reboots) > 0) {
        bits.push('重启 <span class="k">' + (Number(s.reboot_count) || 0) + '/' + Number(s.max_reboots) + '</span>');
      }
      var tip = '';
      if (doneAll) tip = '全流程已完成';
      else if (s.pending_reboot) tip = '下一步：重启设备，开机后自动续跑 ' + (s.pending_stage || '');
      else if (s.reboot_seen && s.pending_stage) tip = '下一步：hidesu stage resume 续跑 ' + s.pending_stage;
      else if (failed) tip = '下一步：处理 ' + failed + ' 失败项后重跑';
      else if (s.resume) tip = '下一步：hidesu deps stage ' + s.resume;
      meta.innerHTML = (bits.length ? '<div>' + bits.join(' · ') + '</div>' : '') +
        (tip ? '<div class="stage-tip">' + esc(tip) + '</div>' : '');
    }
  }

  function renderStatus(s) {
    state.status = s;
    var sc = parseInt(s.score || 0, 10);
    setRing(sc);
    var applied = !!s.applied;
    el('heroTitle').textContent = applied ? '全栈隐形已就绪' : '尚未接管';
    el('heroSub').textContent = applied
      ? '5 层隐身栈 + ' + (state.check.total || 56) + ' 项检测探针（含 SELinux/SUSFS 面），目标进程不可见'
      : '点击「一键隐藏」开始接管，模块会自动补齐依赖';
    el('topState').textContent = applied ? '已接管' : '待接管';

    var env = s.env || {};
    var chips = [
      { t: 'KernelSU ' + (env.ksu || '—'), c: 'ok' },
      { t: env.susfs ? 'SUSFS ' + (env.susfs_ver || '') : 'SUSFS 缺失', c: env.susfs ? 'ok' : 'warn' },
      { t: env.zygisk ? 'Zygisk on' : 'Zygisk off', c: env.zygisk ? 'ok' : 'warn' },
      { t: 'Android ' + (env.android || '—'), c: '' },
      { t: (env.arch || '') + ' / ' + (env.selinux || ''), c: '' }
    ];
    el('chips').innerHTML = chips.map(function (c) {
      return '<span class="chip ' + c.c + '">' + esc(c.t) + '</span>';
    }).join('');

    var layers = s.layers || [];
    var online = layers.filter(function (l) { return l.state === 'on'; }).length;
    el('layerHint').textContent = online + ' / ' + layers.length + ' 在线';
    el('layerList').innerHTML = layers.map(function (l) {
      var st = l.state === 'on' ? 'on' : (l.state === 'partial' ? 'partial' : 'off');
      var txt = l.state === 'on' ? '在线' : (l.state === 'partial' ? '降级' : '关闭');
      return '<div class="row">' +
        '<span class="ico ' + (st === 'on' ? '' : 'gray') + '"><svg><use href="#' + (LAYER_ICON[l.id] || 'i-shield') + '"/></svg></span>' +
        '<div class="body"><div class="name">' + esc(l.id) + ' · ' + esc(l.name) +
          '<span class="pill ' + st + '">' + txt + '</span></div>' +
          '<div class="sub">' + esc(LAYER_DESC[l.id] || '') + '</div></div>' +
        '<div class="switch ' + (st === 'on' ? 'on' : '') + '" data-layer="' + esc(l.id) + '"></div>' +
        '</div>';
    }).join('');

    renderDeps(s.deps || [], 'depList');
    renderDeps(s.deps || [], 'depList2');
    renderStage(s.stage);

    var installed = (s.deps || []).filter(function (d) { return d.installed; }).length;
    var stats = [
      { k: installed + '/' + (s.deps || []).length, v: '依赖就绪', c: 'ok' },
      { k: (s.deps || []).length - installed, v: '待补齐', c: 'warn' },
      { k: (s.targets || []).length, v: '遮蔽目标', c: '' }
    ];
    var box = el('depStats');
    if (box) {
      box.innerHTML = stats.map(function (x) {
        return '<div class="stat ' + x.c + '"><b>' + esc(x.k) + '</b><span>' + esc(x.v) + '</span></div>';
      }).join('');
    }
  }

  function renderDeps(deps, target) {
    var box = el(target);
    if (!box) return;
    box.innerHTML = deps.map(function (d) {
      var kind = d.kind === 'apk' ? 'APK' : '模块';
      var pill = d.installed ? '<span class="pill on">已就位</span>' : '<span class="pill off">缺失</span>';
      var btn = d.installed
        ? '<button class="install done" disabled>已安装</button>'
        : '<button class="install" data-dep="' + esc(d.id) + '">安装</button>';
      return '<div class="row">' +
        '<span class="ico ' + (d.installed ? 'blue' : 'gray') + '"><svg><use href="#i-box"/></svg></span>' +
        '<div class="body"><div class="name">' + esc(d.name) + ' ' + pill + '</div>' +
          '<div class="sub">' + kind + ' · ' + esc(d.version || '—') + '</div></div>' +
        '<div class="dep-actions">' + btn + '</div></div>';
    }).join('');
  }

  function renderChecks(filter) {
    var items = (state.check.items || []).filter(function (i) {
      return filter === 'all' ? true : i.status === filter;
    });
    var map = { pass: '通过', warn: '警告', bad: '异常', skip: '跳过' };
    el('checkList').innerHTML = items.map(function (i) {
      return '<div class="check">' +
        '<span class="dot ' + i.status + '"></span>' +
        '<div class="body"><div class="t"><span>' + esc(i.name) + '</span><code>' + esc(i.id) + '</code></div>' +
        '<div class="d">' + (map[i.status] || '') + ' · ' + esc(i.detail) + '</div></div></div>';
    }).join('') || '<div class="check"><span class="dot skip"></span><div class="body"><div class="t">无匹配项</div></div></div>';
  }

  function renderCheckHead() {
    var c = state.check;
    el('scoreMini').textContent = c.score;
    el('score').textContent = c.score;
    /* t5 方案 E：状态卡片两栏口径——可改善项 x/y 与固有项 n（不计入评分） */
    var its = c.items || [];
    var inh = its.filter(function (i) { return i.inherent; });
    var imp = its.filter(function (i) { return !i.inherent; });
    var impPass = imp.filter(function (i) { return i.status === 'pass'; }).length;
    var scopeLine = '可改善项 ' + impPass + '/' + imp.length + ' · 固有项 ' + inh.length + '（root 视角，非隐藏目标，不计入评分）';
    el('checkCaveat').textContent = (c.caveat || '') + (c.caveat ? ' · ' : '') + scopeLine;
    var box = el('filters');
    box.querySelectorAll('.f').forEach(function (b) {
      var f = b.dataset.f;
      var n = f === 'all' ? (c.items || []).length : (c.items || []).filter(function (i) { return i.status === f; }).length;
      b.textContent = ({ all: '全部', bad: '异常', warn: '警告', pass: '通过' })[f] + ' ' + n;
    });
  }

  function setRing(score) {
    var C = 2 * Math.PI * 86;
    var ring = el('ringFg');
    ring.style.strokeDasharray = C.toFixed(1);
    ring.style.strokeDashoffset = (C * (1 - Math.max(0, Math.min(100, score)) / 100)).toFixed(1);
    var num = el('score');
    if (!REAL) { num.textContent = score; return; }
    var from = parseInt(num.textContent || '0', 10), t0 = performance.now();
    function tick(t) {
      var k = Math.min(1, (t - t0) / 700);
      num.textContent = Math.round(from + (score - from) * (1 - Math.pow(1 - k, 3)));
      if (k < 1) requestAnimationFrame(tick);
    }
    requestAnimationFrame(tick);
  }

  function colorize(line) {
    var s = esc(line);
    s = s.replace(/^(\d{2}:\d{2}:\d{2})/, '<span class="t">$1</span>');
    s = s.replace(/\[(INFO|OK)\]/g, '<span class="ok">[INFO]</span>');
    s = s.replace(/\[WARN\]/g, '<span class="warn">[WARN]</span>');
    s = s.replace(/\[(FAIL|ERR)\]/g, '<span class="bad">[FAIL]</span>');
    return s;
  }

  function renderLog(txt) {
    state.log = txt || '';
    var lines = state.log.split('\n').slice(-40).map(colorize).join('\n');
    var html = lines + '\n<span class="cursor"></span>';
    if (el('term')) el('term').innerHTML = html;
    if (el('term2')) el('term2').innerHTML = html;
  }

  /* ------------------------- 数据加载 ------------------------- */
  function parse(txt, fallback) {
    try { var o = JSON.parse(txt); return o && o.ok !== false ? o : fallback; } catch (e) { return fallback; }
  }

  function refresh() {
    if (!REAL) {
      renderStatus(MOCK_STATUS); renderStatus2(); renderCheckHead(); renderChecks('all'); renderLog(MOCK_LOG);
      return Promise.resolve();
    }
    return Promise.all([
      exec('sh ' + BASE + '/hidesu status --json'),
      exec('sh ' + BASE + '/selfcheck.sh --json'),
      exec('cat /data/adb/hidesu/logs/hidesu.log 2>/dev/null | tail -n 40')
    ]).then(function (r) {
      var st = parse(r[0], state.status);
      var ck = parse(r[1], state.check);
      state.check = ck;
      renderStatus(st); renderStatus2(); renderCheckHead(); renderChecks(currentFilter);
      renderLog(r[2] || '');
    });
  }
  function renderStatus2() { /* 兼容占位：第二屏共享首屏状态 */ }

  /* 轻量刷新：只跑 status --json + 读日志，不跑 62 项自检。
     自检只在用户点「立即自检」时才执行，避免把 WebView 主线程堵住。 */
  function refreshLight() {
    if (!REAL) {
      renderStatus(MOCK_STATUS); renderCheckHead(); renderChecks('all'); renderLog(MOCK_LOG);
      return Promise.resolve();
    }
    return Promise.all([
      exec('sh ' + BASE + '/hidesu status --json'),
      exec('cat /data/adb/hidesu/logs/hidesu.log 2>/dev/null | tail -n 30')
    ]).then(function (r) {
      var st = parse(r[0], state.status);
      renderStatus(st); renderStatus2();
      renderLog(r[1] || '');
    });
  }

  /* ------------------------- 依赖安装进度（doc19 §7.3 方案 C / 契约①） -------------------------
     后端 depfetch 原子写 /data/adb/hidesu/state/progress.json：
       {phase:"download|install|done|failed", current, done, total, failed:[], started_ts, updated_ts}
     前端只在安装期间每 1.5s 读这一个文件（单条 cat，不执行任何 shell 逻辑），渲染进度条；
     phase=done/failed 为终态：停止轮询并轻量刷新一次。
     文件缺失=暂无任务（ensure-bg 子进程未起时静默等待，连续缺失约 30s 降级停止）；
     writer 被 kill -9 后 updated_ts 停更，超过 120s 视为残留，停止跟踪。
     依旧不做整页/15s 定时轮询——旧轮询会堵死 WebView 主线程，保持移除状态。 */
  var PROG_FILE = '/data/adb/hidesu/state/progress.json';
  var PROG_INTERVAL = 1500, PROG_MAX_MISS = 20, PROG_STALE_SEC = 120;
  var progTimer = null, progMisses = 0;

  function progNodes() {
    return Array.prototype.slice.call(document.querySelectorAll('[data-dep-prog]'));
  }
  function hideDepProg() {
    progNodes().forEach(function (box) { box.hidden = true; });
  }
  function renderDepProg(p) {
    var total = Math.max(0, Number(p.total) || 0);
    var done = Math.max(0, Number(p.done) || 0);
    if (total > 0 && done > total) done = total;
    var pct = total > 0 ? Math.round(done * 100 / total) : 0;
    var failed = Array.isArray(p.failed) ? p.failed : [];
    var phaseTxt = { download: '下载中', install: '安装中', done: '完成', failed: '有失败' }[p.phase] || p.phase;
    var txt = phaseTxt + (p.current ? ' · ' + p.current : '') + ' ' + done + '/' + total +
      (failed.length ? ' · 失败: ' + failed.join(', ') : '');
    progNodes().forEach(function (box) {
      box.hidden = false;
      box.classList.toggle('fail', p.phase === 'failed');
      box.classList.toggle('done', p.phase === 'done');
      var t = box.querySelector('.dep-prog-txt'), b = box.querySelector('.dep-prog-bar'), q = box.querySelector('.dep-prog-pct');
      if (t) t.textContent = txt;
      if (b) b.style.width = pct + '%';
      if (q) q.textContent = pct + '%';
    });
  }
  function pollProgress() {
    exec('cat ' + PROG_FILE + ' 2>/dev/null').then(function (t) {
      var p = null;
      try { p = JSON.parse(String(t || '').trim()); } catch (e) { p = null; }
      if (!p || !p.phase) {
        progMisses += 1;                       /* 文件缺失/坏 JSON：视为暂无任务 */
        if (progMisses > PROG_MAX_MISS) {      /* 静默降级为现有刷新（无任务） */
          progTimer = null; refreshLight(); hideDepProg(); return;
        }
        progTimer = setTimeout(pollProgress, PROG_INTERVAL);
        return;
      }
      progMisses = 0;
      renderDepProg(p);
      var ts = Number(p.updated_ts) || 0;
      var stale = ts > 0 && (Math.floor(Date.now() / 1000) - ts) > PROG_STALE_SEC;
      if (p.phase === 'done' || p.phase === 'failed' || stale) {
        progTimer = null;
        refreshLight().then(function () {
          if (p.phase === 'done') toast('依赖安装完成');
          else if (p.phase === 'failed') toast('部分依赖安装失败，详见日志');
          else toast('进度已过期，停止跟踪');
        });
        setTimeout(hideDepProg, 6000);         /* 终态停留 6s 后收起 */
        return;
      }
      progTimer = setTimeout(pollProgress, PROG_INTERVAL);
    });
  }
  function startProgressPoll() {
    if (!REAL) return;                         /* 预览无桥：不轮询，不报错 */
    if (progTimer) { clearTimeout(progTimer); progTimer = null; }
    progMisses = 0;
    progTimer = setTimeout(pollProgress, 400);
  }

  /* ------------------------- 交互 ------------------------- */
  var currentFilter = 'all';

  document.querySelectorAll('.tab').forEach(function (b) {
    b.addEventListener('click', function () {
      document.querySelectorAll('.tab').forEach(function (x) { x.classList.remove('on'); });
      b.classList.add('on');
      document.querySelectorAll('.view').forEach(function (v) {
        v.hidden = v.dataset.view !== b.dataset.tab;
      });
      window.scrollTo({ top: 0, behavior: 'smooth' });
    });
  });

  document.addEventListener('click', function (e) {
    var hf = e.target.closest ? e.target.closest('[data-hma-fix]') : null;
    if (hf) {
      /* HMA 补配：hidesu hma apply --force（= hmafeed apply --force 全链：apply+scope+持久校验，
         注入被 app 迁移覆写丢失时自动受控重放一次；M0 发现 B 的 WebUI 收口入口） */
      toast('正在补配 HMA（黑名单 + 作用域 + 持久校验）…');
      exec('sh ' + BASE + '/hidesu hma apply --force').then(function (out) {
        var s = String(out || '');
        if (/^完成/m.test(s)) toast('HMA 补配完成');
        else if (/^失败/m.test(s)) toast('HMA 补配未完全成功：' + (s.match(/^失败.*$/m) || [''])[0].slice(0, 60));
        else toast('HMA 补配已执行，详见日志');
      });
      return;
    }
    var t = e.target.closest ? e.target.closest('[data-dep]') : null;
    if (t) {
      /* 单模块安装：前台短任务 depfetch install <id>（<30s），进度条由 progress.json 轮询驱动；
         去掉旧 ensure-bg 全量反馈黑洞（6s/20s/45s 三次 setTimeout 重读 status）。 */
      var id = String(t.dataset.dep || '').replace(/[^A-Za-z0-9._-]/g, '');
      if (!id) return;
      toast('开始安装 ' + id);
      startProgressPoll();
      exec('sh ' + BASE + '/depfetch install ' + id).then(function (out) {
        var s = String(out || '');
        if (/busy/.test(s)) toast('已有依赖任务执行中，进度条跟踪该任务');
        /* 成败与刷新由轮询终态处理；此处不再 setTimeout 轰炸 refresh */
      });
      return;
    }
    var sw = e.target.closest ? e.target.closest('.switch') : null;
    if (sw) {
      sw.classList.toggle('on');
      toast('层 ' + sw.dataset.layer + (sw.classList.contains('on') ? ' 已开启' : ' 已关闭'));
      return;
    }
    var f = e.target.closest ? e.target.closest('.f') : null;
    if (f) {
      document.querySelectorAll('.f').forEach(function (x) { x.classList.remove('on'); });
      f.classList.add('on');
      currentFilter = f.dataset.f;
      renderChecks(currentFilter);
    }
  });

  el('btnApply').addEventListener('click', function () {
    toast('正在接管全栈…');
    exec('sh ' + BASE + '/hidesu apply').then(refresh).then(function () { toast('已完成，评分已刷新'); });
  });
  el('btnRevert').addEventListener('click', function () {
    toast('正在还原…');
    exec('sh ' + BASE + '/hidesu revert').then(refresh).then(function () { toast('已还原并回滚属性'); });
  });
  el('btnCheck').addEventListener('click', function () {
    toast('正在运行 56 项探针…');
    exec('sh ' + BASE + '/selfcheck.sh --json').then(function (t) {
      state.check = parse(t, state.check); renderCheckHead(); renderChecks(currentFilter);
      toast('自检完成: ' + state.check.score + '/100');
    });
  });
  var da = el('btnDepsAll');
  if (da) da.addEventListener('click', function () {
    /* 全部安装仍走 ensure-bg 后台补齐（D-02）：进度由 progress.json 1.5s 轮询驱动，
       终态 done/failed 停止轮询并轻量刷新；去掉旧 6s/20s/45s/50s 盲目 setTimeout。 */
    toast('已转后台补齐依赖，进度条实时显示');
    startProgressPoll();
    exec('sh ' + BASE + '/depfetch ensure-bg');
  });

  /* 主题 */
  var cur = qs.get('theme') || localStorage.getItem('hs_theme') || 'aurora';
  if (THEMES.indexOf(cur) < 0) cur = 'aurora';

  function applyTheme(t) {
    cur = t;
    document.documentElement.dataset.theme = t;
    try { localStorage.setItem('hs_theme', t); } catch (e) {}
    var seg = el('seg');
    if (seg) {
      seg.querySelectorAll('.s').forEach(function (b) {
        b.classList.toggle('on', b.dataset.th === t);
      });
    }
  }
  applyTheme(cur);
  var segEl = el('seg');
  if (segEl) {
    segEl.addEventListener('click', function (e) {
      var b = e.target.closest ? e.target.closest('.s') : null;
      if (!b || b.dataset.th === cur) return;
      applyTheme(b.dataset.th);
      toast('主题: ' + THEME_NAME[b.dataset.th]);
    });
  }

  /* 镜像源 chips */
  var mBox = el('mirrorChips');
  if (mBox) {
    ['ghfast.top', 'gh-proxy.com', 'ghproxy.net', 'GitHub 直连'].forEach(function (m, i) {
      mBox.insertAdjacentHTML('beforeend', '<span class="chip' + (i === 0 ? ' ok' : '') + '">' + esc(m) + '</span>');
    });
  }

  /* 视图初始化 */
  var v = qs.get('view');
  if (v) {
    document.querySelectorAll('.tab').forEach(function (x) { x.classList.toggle('on', x.dataset.tab === v); });
    document.querySelectorAll('.view').forEach(function (x) { x.hidden = x.dataset.view !== v; });
  }

  renderStatus(MOCK_STATUS); renderCheckHead(); renderChecks('all'); renderLog(MOCK_LOG);
  /* 首屏只跑一次轻量刷新；不做定时轮询——
     每次 refresh 都会执行 hidesu status --json + selfcheck.sh（62 项探针），
     在 ksu.exec 的同步桥上会把 WebView 主线程堵住好几秒，表现就是「UI 卡死」。 */
  refreshLight();
  window.__hsRefresh = refresh;
})();
