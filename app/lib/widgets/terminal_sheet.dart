// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 交互式终端抽屉（从右侧工作台进入，支持手动敲命令安装环境/插件/排查问题）：
// · 默认运行在内置 PRoot Alpine Linux 沙箱（可一键切换为手机宿主 shell）；
// · 实时流式输出 stdout / stderr 与退出码；
// · 严格遵守两级字号（kTitleSize = 21 / kBodySize = 15）。

import 'dart:async';

import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../services/device_capabilities.dart';
import '../services/sandbox_service.dart';
import '../theme/app_theme.dart';
import 'h_ui/h_ui.dart';
import 'in_app_browser_sheet.dart';

/// 弹出交互式终端抽屉。返回 `'back'` 表示用户点返回箭头（调用方可重开右侧工作台）。
Future<String?> showTerminalSheet(
  BuildContext context, {
  bool showBack = false,
  String? workdir,
}) {
  return showHSheet<String>(
    context,
    title: tr('终端'),
    maxHeightFactor: 0.88,
    onBack: showBack ? (ctx) => Navigator.of(ctx).pop('back') : null,
    builder: (_) => _TerminalSheetBody(workdir: workdir),
  );
}

class _TerminalEntry {
  _TerminalEntry({
    required this.command,
    required this.surface,
  });

  final String command;
  final String surface;
  String output = '';
  bool running = true;
  int? exitCode;
}

/// 平板工作台内嵌终端面板。
class TerminalPane extends StatelessWidget {
  const TerminalPane({super.key, this.workdir});

  final String? workdir;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: _TerminalSheetBody(workdir: workdir),
    );
  }
}

class _TerminalSheetBody extends StatefulWidget {
  const _TerminalSheetBody({this.workdir});

  final String? workdir;

  /// 创建并绑定终端抽屉主体状态对象。
  @override
  State<_TerminalSheetBody> createState() => _TerminalSheetBodyState();
}

class _TerminalSheetBodyState extends State<_TerminalSheetBody> {
  final TextEditingController _cmdCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final SandboxService _sandbox = SandboxService();
  final List<_TerminalEntry> _entries = <_TerminalEntry>[];

  StreamSubscription<SandboxOutputChunk>? _outSub;
  StreamSubscription<SandboxExecDone>? _doneSub;
  StreamSubscription<SandboxExecError>? _errSub;

  bool _useSandbox = true;
  bool _running = false;
  String? _activeExecId;
  _TerminalEntry? _activeEntry;

  // #19：持久会话状态（保留 cd 目录、export 环境变量与命令历史）
  String _sandboxCwd = '/opt/ws-real';
  String _hostCwd = '';
  final Map<String, String> _sessionEnv = <String, String>{};
  final List<String> _history = <String>[];
  int _historyCursor = -1;

  static const String _pwdSentinel = '__HERC_PWD__:';

  static const List<String> _quickCommands = <String>[
    'ls -la',
    'pwd',
    'python3 --version',
    'apk update',
  ];

  static const List<({String label, String? insert})> _shortcutKeys = [
    (label: 'Ctrl+C', insert: null),
    (label: '↑', insert: null),
    (label: '↓', insert: null),
    (label: 'Tab', insert: '  '),
    (label: '|', insert: ' | '),
    (label: '~', insert: '~'),
    (label: '-', insert: '-'),
    (label: '/', insert: '/'),
    (label: '&&', insert: ' && '),
    (label: '>', insert: ' > '),
  ];

  /// 挂载沙箱输出通道并订阅输出、完成与错误事件流。
  @override
  void initState() {
    super.initState();
    _hostCwd = (widget.workdir ?? '').trim();
    _sandbox.attachOutputChannel();
    _outSub = _sandbox.outputStream.listen((c) {
      if (!mounted || c.id != _activeExecId || _activeEntry == null) return;
      if (c.chunk.isEmpty) return;
      final cleaned = _consumePwdSentinel(c.chunk, isSandbox: true);
      if (cleaned.isEmpty) return;
      setState(() {
        _activeEntry!.output += cleaned;
      });
      _scrollToBottom();
    });
    _doneSub = _sandbox.doneStream.listen((d) {
      if (!mounted || d.id != _activeExecId || _activeEntry == null) return;
      setState(() {
        if (_activeEntry!.output.trim().isEmpty) {
          final combined = [
            if (d.result.stdout.trim().isNotEmpty)
              _consumePwdSentinel(d.result.stdout, isSandbox: true).trimRight(),
            if (d.result.stderr.trim().isNotEmpty) d.result.stderr.trimRight(),
          ].where((s) => s.isNotEmpty).join('\n');
          _activeEntry!.output = combined;
        }
        _activeEntry!.exitCode = d.result.exitCode;
        _activeEntry!.running = false;
        _running = false;
        _activeExecId = null;
        _activeEntry = null;
      });
      _scrollToBottom();
    });
    _errSub = _sandbox.errorStream.listen((e) {
      if (!mounted || e.id != _activeExecId || _activeEntry == null) return;
      setState(() {
        _activeEntry!.output = _activeEntry!.output.isEmpty
            ? e.message
            : '${_activeEntry!.output}\n${e.message}';
        _activeEntry!.exitCode = -1;
        _activeEntry!.running = false;
        _running = false;
        _activeExecId = null;
        _activeEntry = null;
      });
      _scrollToBottom();
    });
  }

  /// 取消沙箱事件订阅并释放输入与滚动控制器。
  @override
  void dispose() {
    _outSub?.cancel();
    _doneSub?.cancel();
    _errSub?.cancel();
    _cmdCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// 在当前帧绘制完成后将终端输出列表滚动到底部。
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
    });
  }

  /// #19：从输出中提取并剥离持久目录标记，更新当前会话工作目录。
  String _consumePwdSentinel(String raw, {required bool isSandbox}) {
    if (!raw.contains(_pwdSentinel)) return raw;
    final lines = raw.split('\n');
    final kept = <String>[];
    for (final line in lines) {
      final idx = line.indexOf(_pwdSentinel);
      if (idx >= 0) {
        final newCwd = line.substring(idx + _pwdSentinel.length).trim();
        if (newCwd.isNotEmpty) {
          if (isSandbox) {
            _sandboxCwd = newCwd;
          } else {
            _hostCwd = newCwd;
          }
        }
        final before = line.substring(0, idx);
        if (before.isNotEmpty) kept.add(before);
      } else {
        kept.add(line);
      }
    }
    return kept.join('\n');
  }

  /// #19：将命令包装上会话级 export 环境变量与目录追踪尾标。
  String _wrapPersistentCommand(String cmd) {
    final envPrefix = _sessionEnv.entries
        .map((e) => "export ${e.key}='${e.value.replaceAll("'", "'\\''")}'; ")
        .join();
    return '$envPrefix$cmd; __herc_ec=\$?; printf "\\n$_pwdSentinel%s\\n" "\$(pwd)"; exit \$__herc_ec';
  }

  /// #19：解析简单的 `export KEY=VALUE` 并持久化到当前终端会话。
  void _captureInlineExport(String cmd) {
    final m = RegExp(r'^export\s+([A-Za-z_][A-Za-z0-9_]*)=(.+)$').firstMatch(cmd);
    if (m == null) return;
    final key = m.group(1)!;
    var val = m.group(2)!.trim();
    if ((val.startsWith('"') && val.endsWith('"')) ||
        (val.startsWith("'") && val.endsWith("'"))) {
      if (val.length >= 2) val = val.substring(1, val.length - 1);
    }
    _sessionEnv[key] = val;
  }

  /// #19：Ctrl+C 中断当前运行中的终端命令。
  void _interruptRunning() {
    if (!_running || _activeEntry == null) return;
    setState(() {
      _activeEntry!.output = _activeEntry!.output.isEmpty
          ? '^C'
          : '${_activeEntry!.output}\n^C';
      _activeEntry!.exitCode = 130;
      _activeEntry!.running = false;
      _running = false;
      _activeExecId = null;
      _activeEntry = null;
    });
    _scrollToBottom();
  }

  /// #19：处理底部快捷键栏点击。
  void _onShortcutTap(({String label, String? insert}) item) {
    if (item.label == 'Ctrl+C') {
      if (_running) {
        _interruptRunning();
      } else {
        _cmdCtrl.clear();
      }
      return;
    }
    if (item.label == '↑') {
      if (_history.isEmpty) return;
      setState(() {
        if (_historyCursor < 0) {
          _historyCursor = _history.length - 1;
        } else if (_historyCursor > 0) {
          _historyCursor--;
        }
        _cmdCtrl.text = _history[_historyCursor];
        _cmdCtrl.selection = TextSelection.collapsed(
          offset: _cmdCtrl.text.length,
        );
      });
      return;
    }
    if (item.label == '↓') {
      if (_history.isEmpty || _historyCursor < 0) return;
      setState(() {
        if (_historyCursor < _history.length - 1) {
          _historyCursor++;
          _cmdCtrl.text = _history[_historyCursor];
        } else {
          _historyCursor = -1;
          _cmdCtrl.clear();
        }
        _cmdCtrl.selection = TextSelection.collapsed(
          offset: _cmdCtrl.text.length,
        );
      });
      return;
    }
    final text = item.insert;
    if (text == null) return;
    final sel = _cmdCtrl.selection;
    final cur = _cmdCtrl.text;
    final start = sel.isValid ? sel.start : cur.length;
    final end = sel.isValid ? sel.end : cur.length;
    final updated = cur.replaceRange(start, end, text);
    _cmdCtrl.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  /// 在当前选中的沙箱或手机宿主环境中执行终端命令并更新输出状态。
  Future<void> _runCommand([String? overrideCmd]) async {
    final cmd = (overrideCmd ?? _cmdCtrl.text).trim();
    if (cmd.isEmpty || _running) return;
    if (overrideCmd == null) _cmdCtrl.clear();

    if (_history.isEmpty || _history.last != cmd) {
      _history.add(cmd);
      if (_history.length > 50) _history.removeAt(0);
    }
    _historyCursor = -1;
    _captureInlineExport(cmd);

    final entry = _TerminalEntry(
      command: cmd,
      surface: _useSandbox ? tr('沙箱') : tr('手机'),
    );
    setState(() {
      _entries.add(entry);
      _running = true;
      _activeEntry = entry;
    });
    _scrollToBottom();

    final wrapped = _wrapPersistentCommand(cmd);

    if (_useSandbox) {
      try {
        final sub = await _sandbox.execute(
          wrapped,
          workdir: _sandboxCwd,
          timeoutMs: 120000,
        );
        if (!mounted) return;
        if (!sub.ok) {
          setState(() {
            entry.output = sub.error ?? tr('沙箱执行失败');
            entry.exitCode = -1;
            entry.running = false;
            _running = false;
            _activeEntry = null;
          });
          return;
        }
        _activeExecId = sub.id;
      } catch (e) {
        if (!mounted) return;
        setState(() {
          entry.output = '$e';
          entry.exitCode = -1;
          entry.running = false;
          _running = false;
          _activeEntry = null;
        });
      }
      return;
    }

    // 手机宿主 shell
    try {
      final raw = await const DeviceChannelClient().call(
        'exec.run',
        <String, Object?>{
          'command': wrapped,
          if (_hostCwd.isNotEmpty) 'cwd': _hostCwd,
          'timeoutMs': 60000,
        },
      );
      if (!mounted) return;
      final out = _consumePwdSentinel(
        (raw['stdout'] ?? '').toString(),
        isSandbox: false,
      );
      final err = (raw['stderr'] ?? '').toString();
      final msg = (raw['error'] ?? '').toString();
      final combined = [
        if (out.trim().isNotEmpty) out.trimRight(),
        if (err.trim().isNotEmpty) err.trimRight(),
        if (msg.trim().isNotEmpty) msg.trimRight(),
      ].join('\n');
      setState(() {
        entry.output = combined.isEmpty ? '（无输出）' : combined;
        entry.exitCode = raw['exitCode'] is num
            ? (raw['exitCode'] as num).toInt()
            : (raw['ok'] == true ? 0 : -1);
        entry.running = false;
        _running = false;
        _activeEntry = null;
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        entry.output = '$e';
        entry.exitCode = -1;
        entry.running = false;
        _running = false;
        _activeEntry = null;
      });
    }
  }

  /// 构建环境切换栏、快捷命令条、输出日志区与底部命令输入行。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 执行面切换 + 清屏
        Row(
          children: [
            _SurfaceChip(
              label: tr('沙箱'),
              selected: _useSandbox,
              onTap: () => setState(() => _useSandbox = true),
            ),
            const SizedBox(width: 8),
            _SurfaceChip(
              label: tr('手机'),
              selected: !_useSandbox,
              onTap: () => setState(() => _useSandbox = false),
            ),
            const Spacer(),
            GestureDetector(
              key: const Key('terminal-preview-port'),
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                final open = await SandboxService.probeLocalPorts();
                if (!context.mounted) return;
                final port = open.isNotEmpty ? open.first : 8000;
                unawaited(
                  showInAppBrowserSheet(
                    context,
                    initialUrl: 'http://127.0.0.1:$port',
                    title: 'localhost:$port',
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                child: Text(
                  tr('预览端口'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
            ),
            if (_entries.isNotEmpty)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(_entries.clear),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    tr('清空'),
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: HSpace.sm),

        // 快捷命令
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final q in _quickCommands)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: _running ? null : () => unawaited(_runCommand(q)),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: h.surfaceAlt,
                        borderRadius: BorderRadius.circular(HRadius.pill),
                        border: Border.all(color: h.border),
                      ),
                      child: Text(
                        q,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontFamily: 'monospace',
                          color: h.text,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: HSpace.md),

        // 终端输出区
        Container(
          height: 300,
          padding: const EdgeInsets.all(HSpace.md),
          decoration: BoxDecoration(
            color: h.dark ? h.surfaceAlt : const Color(0xFF141518),
            borderRadius: BorderRadius.circular(HRadius.lg),
            border: Border.all(color: h.border),
          ),
          child: _entries.isEmpty
              ? Align(
                  alignment: Alignment.topLeft,
                  child: Text(
                    '\$ _',
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontFamily: 'monospace',
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scrollCtrl,
                  itemCount: _entries.length,
                  itemBuilder: (_, idx) {
                    final e = _entries[idx];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: HSpace.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '[${e.surface}] \$ ${e.command}',
                                  style: const TextStyle(
                                    fontSize: kBodySize,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              if (e.running)
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white70,
                                  ),
                                )
                              else if (e.exitCode != null)
                                Text(
                                  'exit ${e.exitCode}',
                                  style: TextStyle(
                                    fontSize: kBodySize,
                                    fontFamily: 'monospace',
                                    color: e.exitCode == 0
                                        ? const Color(0xFF4ADE80)
                                        : const Color(0xFFF87171),
                                  ),
                                ),
                            ],
                          ),
                          if (e.output.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            SelectableText(
                              e.output,
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontFamily: 'monospace',
                                color: Colors.white.withValues(alpha: 0.85),
                                height: 1.4,
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
        ),
        const SizedBox(height: HSpace.md),

        // #19：手机端快捷符号与控制键栏（Ctrl+C / 历史上下 / Tab / 管道 / 路径符）
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final item in _shortcutKeys)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GestureDetector(
                    key: Key('terminal-key-${item.label}'),
                    onTap: () => _onShortcutTap(item),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: item.label == 'Ctrl+C' && _running
                            ? const Color(0xFFDC2626)
                            : h.surfaceAlt,
                        borderRadius: BorderRadius.circular(HRadius.sm),
                        border: Border.all(color: h.border),
                      ),
                      child: Text(
                        item.label,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontFamily: 'monospace',
                          color: item.label == 'Ctrl+C' && _running
                              ? Colors.white
                              : h.text,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: HSpace.sm),

        // 底部命令输入行
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('terminal-command-input'),
                controller: _cmdCtrl,
                enabled: !_running,
                style: TextStyle(
                  fontSize: kBodySize,
                  fontFamily: 'monospace',
                  color: h.text,
                ),
                decoration: InputDecoration(
                  hintText: '${_useSandbox ? _sandboxCwd : (_hostCwd.isEmpty ? '~' : _hostCwd)} \$',
                  hintStyle: TextStyle(
                    fontSize: kBodySize,
                    fontFamily: 'monospace',
                    color: h.textFaint,
                  ),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  filled: true,
                  fillColor: h.surfaceAlt,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(HRadius.md),
                    borderSide: BorderSide(color: h.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(HRadius.md),
                    borderSide: BorderSide(color: h.border),
                  ),
                ),
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => unawaited(_runCommand()),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              key: const Key('terminal-command-run'),
              onTap: _running ? null : () => unawaited(_runCommand()),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _running ? h.border : h.text,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 22,
                  color: h.bg,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SurfaceChip extends StatelessWidget {
  const _SurfaceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// 构建沙箱或手机执行面的切换胶囊按钮。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? h.text : h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.pill),
          border: Border.all(color: selected ? h.text : h.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: kBodySize,
            fontWeight: FontWeight.w600,
            color: selected ? h.bg : h.text,
          ),
        ),
      ),
    );
  }
}
