// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **无线 ADB 引导页**（2026-12-04 用户要求重做）。
//
// 用户的规格：
// > 「点击进入引导页面，引导用户打开开发者模式，然后跳转开发者模式，
// >   打开无线调试按钮，然后再通知里输入配对码。和 shizuku 配对一样。
// >   第一步是什么什么，然后左侧的数字向下有一个箭头指向第二步，
// >   第二步是什么什么然后再第三步……下方有断开、自检、执行命令等按钮。」
//
// ⇒ 本页只做一条引导链：
//   ① 打开开发者模式（前往「关于手机」连点版本号）
//   ② 打开无线调试（前往开发者选项 / 无线调试）
//   ③ 输入配对码（配对 + 连接）
// 下方是操作按钮：断开 / 自检 / 执行命令。
//
// 状态与输出**全部来自真实 adb 进程**；失败原样显示，不伪造「已配对/已连接」。
// 样式遵守设计铁律：只用 kTitleSize / kBodySize 两级字号，不写解释性小字。

import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoButton, CupertinoIcons;
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../services/wireless_adb_service.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/h_text_field.dart';
import '../widgets/h_ui/h_skeleton.dart';

class WirelessAdbScreen extends StatefulWidget {
  const WirelessAdbScreen({super.key});

  /// 创建无线 ADB 引导页的状态实例。
  @override
  State<WirelessAdbScreen> createState() => _WirelessAdbScreenState();
}

class _WirelessAdbScreenState extends State<WirelessAdbScreen>
    with WidgetsBindingObserver {
  final _svc = const WirelessAdbService();
  final _host = TextEditingController();
  final _pairPort = TextEditingController();
  final _code = TextEditingController();
  final _connectPort = TextEditingController();

  WirelessAdbStatus _status = WirelessAdbStatus.empty;
  bool _loading = true;

  /// 正在执行的动作（null = 空闲）。只让当前动作的按钮转圈。
  String? _busyAction;
  String? _output;

  /// 通知里输入配对码的会话是否已发起（用于显示「取消通知」）。
  bool _notificationActive = false;

  /// 通知配对期间轮询真实状态（配对结果不一定立刻回到页面）。
  Timer? _pairPoll;

  /// 手动配对表单默认收起：主路径是通知输入配对码（用户要求像 Shizuku）。
  bool _manualPairing = false;

  /// 初始化生命周期监听并加载初始无线 ADB 状态。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  /// 释放生命周期监听、轮询定时器及各文本控制器。
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pairPoll?.cancel();
    _host.dispose();
    _pairPort.dispose();
    _code.dispose();
    _connectPort.dispose();
    super.dispose();
  }

  /// 从系统「关于手机 / 开发者选项 / 无线调试」回来 ⇒ 重查真实状态
  /// （用户可能刚打开了无线调试，页面上的状态要跟着变）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _refresh();
    }
  }

  /// 查询当前真实无线 ADB 状态并同步填充默认主机与连接端口。
  Future<void> _refresh() async {
    final st = await _svc.status();
    if (!mounted) return;
    setState(() {
      _status = st;
      _loading = false;
      if (_host.text.isEmpty && st.host.isNotEmpty) _host.text = st.host;
      if (_connectPort.text.isEmpty && st.port > 0) {
        _connectPort.text = '${st.port}';
      }
    });
  }

  /// 串行执行无线 ADB 操作，更新输出面板并刷新状态。
  Future<void> _run(
    String action,
    Future<WirelessAdbResult> Function() run,
  ) async {
    if (_busyAction != null) return;
    setState(() {
      _busyAction = action;
      _output = null;
    });
    final r = await run();
    if (!mounted) return;
    setState(() {
      _busyAction = null;
      _output = r.ok
          ? (r.output.isEmpty ? tr('成功') : r.output)
          : (r.error.isEmpty
                ? tr('失败')
                : '${r.error}${r.output.isEmpty ? '' : '\n${r.output}'}');
    });
    await _refresh();
  }

  /// 跳转指定系统设置页，失败时通过提示条展示错误。
  Future<void> _openSystem(Future<WirelessAdbResult> Function() open) async {
    final r = await open();
    if (!mounted) return;
    if (!r.ok) {
      showIosToast(context, r.error.isEmpty ? tr('打不开系统设置页') : r.error);
    }
  }

  /// 像 Shizuku 一样：弹通知 → 用户在通知里只填配对码。
  Future<void> _startNotificationPairing() async {
    final r = await _svc.startPairingNotification();
    if (!mounted) return;
    if (!r.ok) {
      showIosToast(context, r.error.isEmpty ? tr('没能发出配对通知') : r.error);
      return;
    }
    setState(() => _notificationActive = true);
    _startPairPoll();
  }

  /// 取消通知栏配对并停止状态轮询。
  Future<void> _cancelNotificationPairing() async {
    _stopPairPoll();
    await _svc.cancelPairingNotification();
    if (!mounted) return;
    setState(() => _notificationActive = false);
  }

  /// 通知里的配对在原生侧完成，页面这边轮询真实状态（不伪造结果）。
  void _startPairPoll() {
    _pairPoll?.cancel();
    _pairPoll = Timer.periodic(const Duration(seconds: 2), (_) async {
      final st = await _svc.status();
      if (!mounted) return;
      setState(() => _status = st);
      if (st.paired) {
        _stopPairPoll();
        setState(() => _notificationActive = false);
      }
    });
  }

  /// 停止并清理配对状态轮询定时器。
  void _stopPairPoll() {
    _pairPoll?.cancel();
    _pairPoll = null;
  }

  /// 解析输入框中的正整数端口号，无效则返回 null。
  int? _num(TextEditingController c) {
    final v = int.tryParse(c.text.trim());
    return (v != null && v > 0) ? v : null;
  }

  /// 判断指定名称的操作当前是否正在执行中。
  bool _busy(String action) => _busyAction == action;

  /// 拼装顶部状态摘要文本（adb 就绪态、连接/配对态与端点地址）。
  String get _statusLine {
    final st = _status;
    final binary = st.binaryReady ? tr('adb 就绪') : tr('adb 缺失');
    // 已连接优先展示（TCP adb 已连上但没走配对码时，显示「已配对」会是假信息）
    final conn = st.reachable ? tr('已连接') : (st.paired ? tr('已配对') : tr('未配对'));
    final ep = (st.host.isNotEmpty && st.port > 0)
        ? '${st.host}:${st.port}'
        : '';
    return ep.isEmpty ? '$binary · $conn' : '$binary · $conn · $ep';
  }

  /// 构建包含三步引导流程、手动配对表单与操作按钮的页面视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('无线 ADB')),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: _loading
          ? const HSkeletonList(groups: 2, rowsPerGroup: 2)
          // 引导页内容不长，用 SingleChildScrollView 一次建完：
          // 步骤里的输入框与底部按钮都在（也便于测试定位）。
          : SingleChildScrollView(
              padding: const EdgeInsets.all(HSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _statusLine,
                    key: const Key('wireless-adb-status'),
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                  const SizedBox(height: HSpace.md),
                  Container(
                    decoration: BoxDecoration(
                      color: h.surfaceAlt,
                      borderRadius: BorderRadius.circular(HRadius.xl),
                    ),
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      children: [
                        _GuideStep(
                          index: 1,
                          title: tr('打开开发者模式'),
                          body: tr('设置 → 关于手机 → 连点「版本号」7 次。'),
                          action: Align(
                            alignment: Alignment.centerLeft,
                            child: IosButton(
                              key: const Key('wireless-adb-open-about'),
                              label: tr('打开关于手机'),
                              filled: false,
                              color: h.accent,
                              onPressed: () => _openSystem(_svc.openAboutPhone),
                            ),
                          ),
                        ),
                        _GuideStep(
                          index: 2,
                          title: tr('打开无线调试'),
                          body: tr('开发者选项 → 无线调试 → 打开开关。'),
                          action: Align(
                            alignment: Alignment.centerLeft,
                            child: IosButton(
                              key: const Key('wireless-adb-open-debugging'),
                              label: tr('前往无线调试'),
                              filled: false,
                              color: h.accent,
                              onPressed: () =>
                                  _openSystem(_svc.openWirelessDebugging),
                            ),
                          ),
                        ),
                        _GuideStep(
                          index: 3,
                          title: tr('输入配对码'),
                          isLast: true,
                          body: tr(
                            '点下方按钮，再打开通知栏「无线调试」→'
                            '「使用配对码配对设备」；发现配对端口后，'
                            '在通知里输入 6 位配对码。',
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              IosButton(
                                key: const Key(
                                  'wireless-adb-pair-notification',
                                ),
                                label: tr('在通知里输入配对码'),
                                color: h.accent,
                                onPressed: _busyAction != null
                                    ? null
                                    : _startNotificationPairing,
                              ),
                              if (_notificationActive)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: CupertinoButton(
                                    key: const Key(
                                      'wireless-adb-cancel-notification',
                                    ),
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(0, kMinTapTarget),
                                    onPressed: _cancelNotificationPairing,
                                    child: Text(
                                      tr('取消配对通知'),
                                      style: TextStyle(
                                        fontSize: kBodySize,
                                        color: h.textDim,
                                      ),
                                    ),
                                  ),
                                ),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: CupertinoButton(
                                  key: const Key('wireless-adb-toggle-manual'),
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, kMinTapTarget),
                                  onPressed: () => setState(
                                    () => _manualPairing = !_manualPairing,
                                  ),
                                  child: Text(
                                    _manualPairing ? tr('收起手动配对') : tr('手动配对'),
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      color: h.textDim,
                                    ),
                                  ),
                                ),
                              ),
                              if (_manualPairing) ...[
                                HTextField(
                                  key: const Key('wireless-adb-host'),
                                  controller: _host,
                                  label: tr('主机 IP'),
                                  hint: '192.168.1.23',
                                  keyboardType: TextInputType.url,
                                ),
                                const SizedBox(height: HSpace.md),
                                HTextField(
                                  key: const Key('wireless-adb-pair-port'),
                                  controller: _pairPort,
                                  label: tr('配对端口'),
                                  hint: '37099',
                                  keyboardType: TextInputType.number,
                                ),
                                const SizedBox(height: HSpace.md),
                                HTextField(
                                  key: const Key('wireless-adb-code'),
                                  controller: _code,
                                  label: tr('配对码'),
                                  hint: '123456',
                                  keyboardType: TextInputType.number,
                                ),
                                const SizedBox(height: HSpace.md),
                                HTextField(
                                  key: const Key('wireless-adb-connect-port'),
                                  controller: _connectPort,
                                  label: tr('连接端口'),
                                  hint: '41653',
                                  keyboardType: TextInputType.number,
                                ),
                                const SizedBox(height: HSpace.md),
                                Row(
                                  children: [
                                    Expanded(
                                      child: IosButton(
                                        key: const Key('wireless-adb-pair'),
                                        label: tr('配对'),
                                        color: h.accent,
                                        busy: _busy('pair'),
                                        onPressed: _busyAction != null
                                            ? null
                                            : () {
                                                final host = _host.text.trim();
                                                final pp = _num(_pairPort);
                                                final code = _code.text.trim();
                                                if (host.isEmpty ||
                                                    pp == null ||
                                                    code.isEmpty) {
                                                  setState(
                                                    () => _output = tr(
                                                      '配对需要主机 IP、配对端口与配对码',
                                                    ),
                                                  );
                                                  return;
                                                }
                                                _run(
                                                  'pair',
                                                  () => _svc.pair(
                                                    host: host,
                                                    pairPort: pp,
                                                    pairingCode: code,
                                                  ),
                                                );
                                              },
                                      ),
                                    ),
                                    const SizedBox(width: HSpace.sm),
                                    Expanded(
                                      child: IosButton(
                                        key: const Key('wireless-adb-connect'),
                                        label: tr('连接'),
                                        filled: false,
                                        color: h.accent,
                                        busy: _busy('connect'),
                                        onPressed: _busyAction != null
                                            ? null
                                            : () {
                                                final host = _host.text.trim();
                                                final port = _num(_connectPort);
                                                if (host.isEmpty ||
                                                    port == null) {
                                                  setState(
                                                    () => _output = tr(
                                                      '连接需要主机 IP 与连接端口',
                                                    ),
                                                  );
                                                  return;
                                                }
                                                _run(
                                                  'connect',
                                                  () => _svc.connect(
                                                    host: host,
                                                    port: port,
                                                  ),
                                                );
                                              },
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: HSpace.md),
                  Row(
                    children: [
                      Expanded(
                        child: IosButton(
                          key: const Key('wireless-adb-disconnect'),
                          label: tr('断开'),
                          filled: false,
                          color: h.textDim,
                          busy: _busy('disconnect'),
                          onPressed: _busyAction != null
                              ? null
                              : () => _run('disconnect', _svc.disconnect),
                        ),
                      ),
                      const SizedBox(width: HSpace.sm),
                      Expanded(
                        child: IosButton(
                          key: const Key('wireless-adb-selftest'),
                          label: tr('自检'),
                          filled: false,
                          color: h.textDim,
                          busy: _busy('selfTest'),
                          onPressed: _busyAction != null
                              ? null
                              : () => _run('selfTest', _svc.selfTest),
                        ),
                      ),
                      const SizedBox(width: HSpace.sm),
                      Expanded(
                        flex: 2,
                        child: IosButton(
                          key: const Key('wireless-adb-run'),
                          label: tr('执行命令'),
                          filled: false,
                          color: h.textDim,
                          busy: _busy('run'),
                          onPressed: _busyAction != null
                              ? null
                              : () => _run(
                                  'run',
                                  () => _svc.run('id', timeoutMs: 30000),
                                ),
                        ),
                      ),
                    ],
                  ),
                  if (_output != null) ...[
                    const SizedBox(height: HSpace.lg),
                    SelectableText(
                      _output!,
                      key: const Key('wireless-adb-output'),
                      style: TextStyle(
                        fontSize: kBodySize,
                        height: 1.45,
                        fontFamily: kMonoFontFamily,
                        fontFamilyFallback: kMonoFallback,
                        color: h.text,
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

/// 引导页的一步：左侧数字 +（非末步）向下的箭头，右侧标题 / 说明 / 内容。
///
/// 箭头是**连到下一步**的视觉线索，不是装饰：用户按顺序从上往下读。
class _GuideStep extends StatelessWidget {
  const _GuideStep({
    required this.index,
    required this.title,
    required this.body,
    this.isLast = false,
    this.action,
    this.child,
  });

  final int index;
  final String title;
  final String body;
  final bool isLast;
  final Widget? action;
  final Widget? child;

  /// 构建单步引导条目及其左侧序号连线与右侧交互内容。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final row = Row(
      // 非末步要靠 IntrinsicHeight 把左侧竖线拉到本步内容的高度；
      // 末步没有连接线，用 start 即可（也避免把输入框量进固有高度）。
      crossAxisAlignment: isLast
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 34,
          child: Column(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: h.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: h.border),
                ),
                child: Text(
                  '$index',
                  style: TextStyle(
                    fontSize: kTitleSize,
                    fontWeight: FontWeight.w600,
                    color: h.text,
                  ),
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Column(
                    children: [
                      Expanded(child: Container(width: 1.5, color: h.border)),
                      Icon(
                        CupertinoIcons.arrow_down,
                        size: 16,
                        color: h.textFaint,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: HSpace.md),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: isLast ? 0 : HSpace.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: h.text,
                  ),
                ),
                const SizedBox(height: HSpace.xs),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: kBodySize,
                    height: 1.45,
                    color: h.textDim,
                  ),
                ),
                if (action != null) ...[
                  const SizedBox(height: HSpace.md),
                  action!,
                ],
                if (child != null) ...[
                  const SizedBox(height: HSpace.md),
                  child!,
                ],
              ],
            ),
          ),
        ),
      ],
    );
    return isLast ? row : IntrinsicHeight(child: row);
  }
}
