// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 沉浸式交互终端（从右侧工作台进入）：
// · 命令直接在大黑箱当前提示符后内联输入并回车执行（类似 Windows Terminal / xterm）；
// · 支持自定义背景颜色、字体颜色及经典配色预设（也支持 `color <bg><fg>` 命令切换）；
// · 支持内置命令：`clear` / `cls` / `color` / `help`；
// · 支持在 沙箱 (Alpine) / 内嵌 Termux / 手机宿主 Shell 之间一键切换；
// · 严格遵守两级字号（kTitleSize = 21 / kBodySize = 15）。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    maxHeightFactor: 0.92,
    contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
    onBack: showBack ? (ctx) => Navigator.of(ctx).pop('back') : null,
    builder: (_) => _TerminalSheetBody(workdir: workdir),
  );
}

enum _TerminalSurface { sandbox, termux, host }

class _TerminalEntry {
  _TerminalEntry({
    required this.prompt,
    required this.command,
  });

  final String prompt;
  final String command;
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

  @override
  State<_TerminalSheetBody> createState() => _TerminalSheetBodyState();
}

class _TerminalSheetBodyState extends State<_TerminalSheetBody> {
  static const String _kBgColorPref = 'heracles.terminal.bg_color';
  static const String _kFgColorPref = 'heracles.terminal.fg_color';

  final TextEditingController _cmdCtrl = TextEditingController();
  final FocusNode _cmdFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();
  final SandboxService _sandbox = SandboxService();
  final List<_TerminalEntry> _entries = <_TerminalEntry>[];

  StreamSubscription<SandboxOutputChunk>? _outSub;
  StreamSubscription<SandboxExecDone>? _doneSub;
  StreamSubscription<SandboxExecError>? _errSub;

  _TerminalSurface _surface = _TerminalSurface.sandbox;
  bool _running = false;
  String? _activeExecId;
  _TerminalEntry? _activeEntry;
  bool _showColorPicker = false;

  // 默认经典深黑底 + 柔和浅绿字
  Color _bgColor = const Color(0xFF0C0D10);
  Color _fgColor = const Color(0xFFE5E7EB);

  // 持久会话状态（保留 cd 目录、export 环境变量与命令历史）
  String _sandboxCwd = '/opt/ws-real';
  String _termuxCwd = '/data/data/com.termux/files/home';
  String _hostCwd = '';
  final Map<String, String> _sessionEnv = <String, String>{};
  final List<String> _history = <String>[];
  int _historyCursor = -1;

  static const String _pwdSentinel = '__HERC_PWD__:';

  static const List<({String name, Color bg, Color fg})> _colorPresets = [
    (name: '默认', bg: Color(0xFF0C0D10), fg: Color(0xFFE5E7EB)),
    (name: 'Matrix', bg: Color(0xFF050A06), fg: Color(0xFF4ADE80)),
    (name: 'PowerShell', bg: Color(0xFF012456), fg: Color(0xFFEEEDF0)),
    (name: '琥珀', bg: Color(0xFF141008), fg: Color(0xFFFBBF24)),
    (name: '极简白', bg: Color(0xFFF5F5F7), fg: Color(0xFF18181B)),
  ];

  static const List<Color> _bgSwatches = [
    Color(0xFF0C0D10),
    Color(0xFF000000),
    Color(0xFF012456),
    Color(0xFF050A06),
    Color(0xFF1E1B2E),
    Color(0xFF141008),
    Color(0xFFF5F5F7),
  ];

  static const List<Color> _fgSwatches = [
    Color(0xFFE5E7EB),
    Color(0xFF4ADE80),
    Color(0xFF38BDF8),
    Color(0xFFFBBF24),
    Color(0xFFF472B6),
    Color(0xFFF87171),
    Color(0xFF18181B),
  ];

  /// Windows CMD `color <bg><fg>` 16 色映射表（0–F）。
  static const Map<String, Color> _cmdHexColors = {
    '0': Color(0xFF0C0C0C),
    '1': Color(0xFF0037DA),
    '2': Color(0xFF13A10E),
    '3': Color(0xFF3A96DD),
    '4': Color(0xFFC50F1F),
    '5': Color(0xFF881798),
    '6': Color(0xFFC19C00),
    '7': Color(0xFFCCCCCC),
    '8': Color(0xFF767676),
    '9': Color(0xFF3B78FF),
    'a': Color(0xFF16C60C),
    'b': Color(0xFF61D6D6),
    'c': Color(0xFFE74856),
    'd': Color(0xFFB4009E),
    'e': Color(0xFFF9F1A5),
    'f': Color(0xFFF2F2F2),
  };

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

  @override
  void initState() {
    super.initState();
    _hostCwd = (widget.workdir ?? '').trim();
    unawaited(_loadSavedColors());
    _sandbox.attachOutputChannel();
    _outSub = _sandbox.outputStream.listen((c) {
      if (!mounted || c.id != _activeExecId || _activeEntry == null) return;
      if (c.chunk.isEmpty) return;
      final cleaned = _consumePwdSentinel(c.chunk, surface: _surface);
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
              _consumePwdSentinel(d.result.stdout, surface: _surface)
                  .trimRight(),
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
      _refocusInput();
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
      _refocusInput();
    });
  }

  Future<void> _loadSavedColors() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final bg = prefs.getInt(_kBgColorPref);
      final fg = prefs.getInt(_kFgColorPref);
      if (!mounted) return;
      setState(() {
        if (bg != null) _bgColor = Color(bg);
        if (fg != null) _fgColor = Color(fg);
      });
    } catch (_) {}
  }

  Future<void> _saveColors(Color bg, Color fg) async {
    setState(() {
      _bgColor = bg;
      _fgColor = fg;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kBgColorPref, bg.toARGB32());
      await prefs.setInt(_kFgColorPref, fg.toARGB32());
    } catch (_) {}
  }

  @override
  void dispose() {
    _outSub?.cancel();
    _doneSub?.cancel();
    _errSub?.cancel();
    _cmdCtrl.dispose();
    _cmdFocus.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  String get _currentPrompt {
    final prefix = switch (_surface) {
      _TerminalSurface.sandbox => 'alpine',
      _TerminalSurface.termux => 'termux',
      _TerminalSurface.host => 'host',
    };
    final cwd = switch (_surface) {
      _TerminalSurface.sandbox => _sandboxCwd,
      _TerminalSurface.termux => _termuxCwd,
      _TerminalSurface.host => _hostCwd.isEmpty ? '~' : _hostCwd,
    };
    return '$prefix:$cwd \$ ';
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
    });
  }

  void _refocusInput() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_running) {
        _cmdFocus.requestFocus();
      }
    });
  }

  String _consumePwdSentinel(String raw, {required _TerminalSurface surface}) {
    if (!raw.contains(_pwdSentinel)) return raw;
    final lines = raw.split('\n');
    final kept = <String>[];
    for (final line in lines) {
      final idx = line.indexOf(_pwdSentinel);
      if (idx >= 0) {
        final newCwd = line.substring(idx + _pwdSentinel.length).trim();
        if (newCwd.isNotEmpty) {
          switch (surface) {
            case _TerminalSurface.sandbox:
              _sandboxCwd = newCwd;
            case _TerminalSurface.termux:
              _termuxCwd = newCwd;
            case _TerminalSurface.host:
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

  String _wrapPersistentCommand(String cmd) {
    final envPrefix = _sessionEnv.entries
        .map((e) => "export ${e.key}='${e.value.replaceAll("'", "'\\''")}'; ")
        .join();
    return '$envPrefix$cmd; __herc_ec=\$?; printf "\\n$_pwdSentinel%s\\n" "\$(pwd)"; exit \$__herc_ec';
  }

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
    _refocusInput();
  }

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
    _cmdFocus.requestFocus();
  }

  /// 处理内置终端命令（clear / cls / color / help），返回 true 表示已处理。
  bool _tryHandleBuiltinCommand(String cmd, String prompt) {
    final lower = cmd.toLowerCase();
    if (lower == 'clear' || lower == 'cls') {
      setState(_entries.clear);
      _refocusInput();
      return true;
    }
    if (lower == 'help') {
      final entry = _TerminalEntry(prompt: prompt, command: cmd)
        ..running = false
        ..exitCode = 0
        ..output = '内置终端命令：\n'
            '  clear / cls         清屏\n'
            '  color <bg><fg>      设置背景/字体颜色（0-F，如 color 0a / color 1f）\n'
            '  color reset         恢复默认配色\n'
            '  export K=V          设置会话环境变量\n'
            '  cd <dir>            切换当前工作目录';
      setState(() => _entries.add(entry));
      _scrollToBottom();
      _refocusInput();
      return true;
    }
    if (lower == 'color' || lower.startsWith('color ')) {
      final arg = cmd.length > 5 ? cmd.substring(5).trim().toLowerCase() : '';
      final entry = _TerminalEntry(prompt: prompt, command: cmd)
        ..running = false
        ..exitCode = 0;
      if (arg.isEmpty) {
        entry.output = '用法：color <背景><字体>（十六进制 0-F，如 color 0a 黑底亮绿，color 1f 蓝底白字，color reset 恢复默认）\n'
            '0=黑 1=蓝 2=绿 3=青 4=红 5=紫 6=黄 7=白 8=灰 9=亮蓝 A=亮绿 B=亮青 C=亮红 D=亮紫 E=亮黄 F=亮白';
      } else if (arg == 'reset') {
        unawaited(_saveColors(const Color(0xFF0C0D10), const Color(0xFFE5E7EB)));
        entry.output = '已恢复默认配色';
      } else if (arg.length == 2 &&
          _cmdHexColors.containsKey(arg[0]) &&
          _cmdHexColors.containsKey(arg[1]) &&
          arg[0] != arg[1]) {
        unawaited(_saveColors(_cmdHexColors[arg[0]]!, _cmdHexColors[arg[1]]!));
        entry.output = '已切换配色：$arg';
      } else {
        entry.exitCode = 1;
        entry.output = '无效色号：$arg（请给两位不同十六进制 0-F，例如 color 0a）';
      }
      setState(() => _entries.add(entry));
      _scrollToBottom();
      _refocusInput();
      return true;
    }
    return false;
  }

  Future<void> _runCommand([String? overrideCmd]) async {
    final cmd = (overrideCmd ?? _cmdCtrl.text).trim();
    if (cmd.isEmpty || _running) return;
    if (overrideCmd == null) _cmdCtrl.clear();

    if (_history.isEmpty || _history.last != cmd) {
      _history.add(cmd);
      if (_history.length > 50) _history.removeAt(0);
    }
    _historyCursor = -1;

    final prompt = _currentPrompt;
    if (_tryHandleBuiltinCommand(cmd, prompt)) return;

    _captureInlineExport(cmd);

    final entry = _TerminalEntry(prompt: prompt, command: cmd);
    setState(() {
      _entries.add(entry);
      _running = true;
      _activeEntry = entry;
    });
    _scrollToBottom();

    final wrapped = _wrapPersistentCommand(cmd);

    if (_surface == _TerminalSurface.sandbox ||
        _surface == _TerminalSurface.termux) {
      try {
        final useTermux = _surface == _TerminalSurface.termux;
        final sub = await _sandbox.execute(
          wrapped,
          workdir: useTermux ? _termuxCwd : _sandboxCwd,
          timeoutMs: 120000,
          useTermux: useTermux,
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
          _refocusInput();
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
        _refocusInput();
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
        surface: _TerminalSurface.host,
      );
      final err = (raw['stderr'] ?? '').toString();
      final msg = (raw['error'] ?? '').toString();
      final combined = [
        if (out.trim().isNotEmpty) out.trimRight(),
        if (err.trim().isNotEmpty) err.trimRight(),
        if (msg.trim().isNotEmpty) msg.trimRight(),
      ].join('\n');
      setState(() {
        entry.output = combined.isEmpty ? '' : combined;
        entry.exitCode = raw['exitCode'] is num
            ? (raw['exitCode'] as num).toInt()
            : (raw['ok'] == true ? 0 : -1);
        entry.running = false;
        _running = false;
        _activeEntry = null;
      });
      _scrollToBottom();
      _refocusInput();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        entry.output = '$e';
        entry.exitCode = -1;
        entry.running = false;
        _running = false;
        _activeEntry = null;
      });
      _refocusInput();
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final dimFg = _fgColor.withValues(alpha: 0.65);
    final kbHeight = MediaQuery.viewInsetsOf(context).bottom;
    final screenH = MediaQuery.sizeOf(context).height;
    // 键盘弹出时动态压缩终端黑箱高度，确保底部快捷键条始终紧贴浮在键盘最上方
    final consoleHeight = kbHeight > 0
        ? (screenH - kbHeight - (_showColorPicker ? 310 : 210))
            .clamp(140.0, 320.0)
        : 360.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部栏：执行面切换 + 配色面板 + 预览端口
        Row(
          children: [
            _SurfaceChip(
              label: tr('沙箱'),
              selected: _surface == _TerminalSurface.sandbox,
              onTap: () => setState(() => _surface = _TerminalSurface.sandbox),
            ),
            const SizedBox(width: 6),
            _SurfaceChip(
              label: 'Termux',
              selected: _surface == _TerminalSurface.termux,
              onTap: () => setState(() => _surface = _TerminalSurface.termux),
            ),
            const SizedBox(width: 6),
            _SurfaceChip(
              label: tr('手机'),
              selected: _surface == _TerminalSurface.host,
              onTap: () => setState(() => _surface = _TerminalSurface.host),
            ),
            const Spacer(),
            GestureDetector(
              key: const Key('terminal-color-toggle'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _showColorPicker = !_showColorPicker),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Icon(
                  Icons.palette_outlined,
                  size: 20,
                  color: _showColorPicker ? h.text : h.textDim,
                ),
              ),
            ),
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
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  tr('预览'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
            ),
          ],
        ),

        // 自定义背景颜色 & 字体颜色面板（折叠展示）
        if (_showColorPicker) ...[
          const SizedBox(height: HSpace.sm),
          Container(
            key: const Key('terminal-color-panel'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: h.surfaceAlt,
              borderRadius: BorderRadius.circular(HRadius.md),
              border: Border.all(color: h.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final p in _colorPresets)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: GestureDetector(
                            onTap: () => unawaited(_saveColors(p.bg, p.fg)),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: p.bg,
                                borderRadius: BorderRadius.circular(HRadius.pill),
                                border: Border.all(color: h.border),
                              ),
                              child: Text(
                                p.name,
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  color: p.fg,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      tr('背景'),
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                    const SizedBox(width: 10),
                    for (final c in _bgSwatches)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _ColorDot(
                          color: c,
                          selected: _bgColor.toARGB32() == c.toARGB32(),
                          ringColor: h.text,
                          onTap: () => unawaited(_saveColors(c, _fgColor)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      tr('字体'),
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                    const SizedBox(width: 10),
                    for (final c in _fgSwatches)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _ColorDot(
                          color: c,
                          selected: _fgColor.toARGB32() == c.toARGB32(),
                          ringColor: h.text,
                          onTap: () => unawaited(_saveColors(_bgColor, c)),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: HSpace.sm),

        // 沉浸式大黑箱交互终端（直接点击内部输入，无需外部输入框）
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!_running) _cmdFocus.requestFocus();
          },
          child: AnimatedContainer(
            key: const Key('terminal-console-box'),
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            height: consoleHeight,
            padding: const EdgeInsets.all(HSpace.md),
            decoration: BoxDecoration(
              color: _bgColor,
              borderRadius: BorderRadius.circular(HRadius.lg),
              border: Border.all(color: h.border),
            ),
            child: ListView(
              controller: _scrollCtrl,
              children: [
                for (final e in _entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: SelectableText(
                                '${e.prompt}${e.command}',
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w600,
                                  color: _fgColor,
                                ),
                              ),
                            ),
                            if (e.running)
                              Padding(
                                padding: const EdgeInsets.only(top: 3, left: 6),
                                child: SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: dimFg,
                                  ),
                                ),
                              )
                            else if (e.exitCode != null && e.exitCode != 0)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Text(
                                  '[${e.exitCode}]',
                                  style: const TextStyle(
                                    fontSize: kBodySize,
                                    fontFamily: 'monospace',
                                    color: Color(0xFFF87171),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        if (e.output.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          SelectableText(
                            e.output,
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontFamily: 'monospace',
                              color: _fgColor.withValues(alpha: 0.90),
                              height: 1.4,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                // 当前命令行输入行（直接内联在大黑箱里）
                if (!_running)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        _currentPrompt,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          color: dimFg,
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          key: const Key('terminal-command-input'),
                          controller: _cmdCtrl,
                          focusNode: _cmdFocus,
                          autofocus: true,
                          cursorColor: _fgColor,
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontFamily: 'monospace',
                            color: _fgColor,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                            border: InputBorder.none,
                          ),
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => unawaited(_runCommand()),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: HSpace.xs),

        // 浮在键盘最上方的常用快捷键栏（Ctrl+C / 历史上下 / Tab / 管道 / 路径符）
        Container(
          key: const Key('terminal-keyboard-accessory'),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: SingleChildScrollView(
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
                          horizontal: 11,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: item.label == 'Ctrl+C' && _running
                              ? const Color(0xFFDC2626)
                              : h.surfaceAlt,
                          borderRadius: BorderRadius.circular(HRadius.md),
                          border: Border.all(color: h.border),
                        ),
                        child: Text(
                          item.label,
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w500,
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
        ),
      ],
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.selected,
    required this.ringColor,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final Color ringColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? ringColor : ringColor.withValues(alpha: 0.28),
            width: selected ? 2.2 : 1,
          ),
        ),
      ),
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
