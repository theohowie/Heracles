// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// #10：轻量多语言语法高亮 + 行号 + 一键手改保存写回组件。
// 零外部重型依赖，深浅双主题柔和着色，严格遵守两级字号（kBodySize = 15）。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../i18n/l10n.dart';
import '../services/device_capabilities.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/pressable.dart';

const Set<String> _codeKeywords = <String>{
  // Dart / Java / Kotlin / JS / TS / C-like
  'abstract', 'as', 'assert', 'async', 'await', 'break', 'case', 'catch',
  'class', 'const', 'continue', 'data', 'default', 'do', 'else', 'enum',
  'export', 'extends', 'external', 'factory', 'false', 'final', 'finally',
  'for', 'fun', 'function', 'get', 'if', 'implements', 'import', 'in',
  'interface', 'is', 'late', 'let', 'library', 'mixin', 'new', 'null',
  'object', 'override', 'package', 'part', 'private', 'protected', 'public',
  'required', 'return', 'sealed', 'set', 'show', 'static', 'super', 'switch',
  'this', 'throw', 'true', 'try', 'typedef', 'val', 'var', 'void', 'when',
  'while', 'with', 'yield',
  // Python / Shell
  'def', 'elif', 'except', 'from', 'global', 'lambda', 'None', 'nonlocal',
  'not', 'and', 'or', 'pass', 'raise', 'True', 'False', 'fi', 'then', 'done',
  'esac', 'local', 'echo',
};

final RegExp _tokenPattern = RegExp(
  r'(//[^\n]*|#[^\n]*)|' // 1: 单行注释
  r'''("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|''' // 2: 字符串
  r'(@[A-Za-z_]\w*)|' // 3: 注解
  r'\b(\d+(?:\.\d+)?)\b|' // 4: 数字
  r'\b([A-Za-z_]\w*)\b', // 5: 标识符/关键字
);

/// 将一行代码转为带语法高亮着色的 TextSpan 列表（零外部依赖）。
List<TextSpan> highlightCodeLine(
  String line, {
  required bool dark,
  required Color baseColor,
}) {
  final commentColor = dark ? const Color(0xFF7D8590) : const Color(0xFF6E7781);
  final stringColor = dark ? const Color(0xFFA5D6FF) : const Color(0xFF0A3069);
  final keywordColor = dark ? const Color(0xFFFF7B72) : const Color(0xFFCF222E);
  final typeColor = dark ? const Color(0xFFFFA657) : const Color(0xFF953800);
  final numberColor = dark ? const Color(0xFF79C0FF) : const Color(0xFF0550AE);
  final annoColor = dark ? const Color(0xFFD2A8FF) : const Color(0xFF8250DF);

  final spans = <TextSpan>[];
  var cursor = 0;
  for (final m in _tokenPattern.allMatches(line)) {
    if (m.start > cursor) {
      spans.add(TextSpan(text: line.substring(cursor, m.start)));
    }
    if (m.group(1) != null) {
      spans.add(TextSpan(
        text: m.group(1),
        style: TextStyle(color: commentColor, fontStyle: FontStyle.italic),
      ));
    } else if (m.group(2) != null) {
      spans.add(TextSpan(
        text: m.group(2),
        style: TextStyle(color: stringColor),
      ));
    } else if (m.group(3) != null) {
      spans.add(TextSpan(
        text: m.group(3),
        style: TextStyle(color: annoColor),
      ));
    } else if (m.group(4) != null) {
      spans.add(TextSpan(
        text: m.group(4),
        style: TextStyle(color: numberColor),
      ));
    } else if (m.group(5) != null) {
      final word = m.group(5)!;
      if (_codeKeywords.contains(word)) {
        spans.add(TextSpan(
          text: word,
          style: TextStyle(color: keywordColor, fontWeight: FontWeight.w600),
        ));
      } else if (word.length >= 2 &&
          word[0] == word[0].toUpperCase() &&
          word[0] != word[0].toLowerCase()) {
        spans.add(TextSpan(
          text: word,
          style: TextStyle(color: typeColor),
        ));
      } else {
        spans.add(TextSpan(text: word, style: TextStyle(color: baseColor)));
      }
    }
    cursor = m.end;
  }
  if (cursor < line.length) {
    spans.add(TextSpan(text: line.substring(cursor)));
  }
  return spans;
}

class CodePreviewEditorView extends StatefulWidget {
  const CodePreviewEditorView({
    super.key,
    required this.path,
    required this.fileName,
    required this.initialText,
  });

  final String path;
  final String fileName;
  final String initialText;

  @override
  State<CodePreviewEditorView> createState() => _CodePreviewEditorViewState();
}

class _CodePreviewEditorViewState extends State<CodePreviewEditorView> {
  final DeviceChannelClient _ch = const DeviceChannelClient();
  late String _content = widget.initialText;
  late final TextEditingController _editCtrl =
      TextEditingController(text: widget.initialText);
  bool _editing = false;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant CodePreviewEditorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.initialText != widget.initialText) {
      _content = widget.initialText;
      _editCtrl.text = widget.initialText;
      _editing = false;
    }
  }

  @override
  void dispose() {
    _editCtrl.dispose();
    super.dispose();
  }

  String get _langBadge {
    final dot = widget.fileName.lastIndexOf('.');
    if (dot < 0 || dot == widget.fileName.length - 1) return 'TEXT';
    return widget.fileName.substring(dot + 1).toUpperCase();
  }

  Future<void> _saveEdit() async {
    if (_saving) return;
    final nextText = _editCtrl.text;
    setState(() => _saving = true);
    try {
      String? err;
      try {
        final raw = await _ch.call('fs.writeText', <String, Object?>{
          'path': widget.path,
          'text': nextText,
        });
        if (raw['ok'] == false) {
          err = raw['error']?.toString() ?? '保存失败';
        }
      } catch (_) {
        // 桌面测试或直接可读写的路径兜底
        final f = File(widget.path);
        if (f.parent.existsSync()) {
          await f.writeAsString(nextText);
        } else {
          err = '写入通道不可用';
        }
      }
      if (!mounted) return;
      if (err != null) {
        showIosToast(context, err);
        return;
      }
      setState(() {
        _content = nextText;
        _editing = false;
      });
      showIosToast(context, tr('已保存'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final lines = _content.isEmpty ? const <String>[''] : _content.split('\n');

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: h.border, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部极简工具条：语言标签 + 复制 / 编辑 / 保存
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
            child: Row(
              children: [
                Text(
                  _langBadge,
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w600,
                    color: h.textDim,
                    fontFamily: 'monospace',
                  ),
                ),
                const Spacer(),
                if (_editing) ...[
                  _MiniActionPill(
                    key: const Key('code-edit-cancel'),
                    h: h,
                    label: tr('取消'),
                    primary: false,
                    onTap: _saving
                        ? null
                        : () {
                            _editCtrl.text = _content;
                            setState(() => _editing = false);
                          },
                  ),
                  const SizedBox(width: 8),
                  _MiniActionPill(
                    key: const Key('code-edit-save'),
                    h: h,
                    label: _saving ? tr('保存中') : tr('保存'),
                    primary: true,
                    onTap: _saving ? null : () => unawaited(_saveEdit()),
                  ),
                ] else ...[
                  _MiniActionPill(
                    key: const Key('code-copy-btn'),
                    h: h,
                    label: tr('复制'),
                    primary: false,
                    onTap: () {
                      unawaited(Clipboard.setData(ClipboardData(text: _content)));
                      showIosToast(context, tr('已复制'));
                    },
                  ),
                  if (widget.path.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    _MiniActionPill(
                      key: const Key('code-edit-btn'),
                      h: h,
                      label: tr('编辑'),
                      primary: false,
                      onTap: () {
                        _editCtrl.text = _content;
                        setState(() => _editing = true);
                      },
                    ),
                  ],
                ],
              ],
            ),
          ),
          Divider(height: 1, thickness: 0.5, color: h.border),
          if (_editing)
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                key: const Key('code-editor-textfield'),
                controller: _editCtrl,
                maxLines: null,
                minLines: 8,
                keyboardType: TextInputType.multiline,
                style: TextStyle(
                  fontSize: kBodySize,
                  height: 1.5,
                  color: h.text,
                  fontFamily: 'monospace',
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            )
          else if (_content.isEmpty)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                tr('（空文件）'),
                style: TextStyle(
                  fontSize: kBodySize,
                  color: h.textFaint,
                  fontFamily: 'monospace',
                ),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 行号列
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < lines.length; i++)
                        Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: kBodySize,
                            height: 1.5,
                            color: h.textFaint,
                            fontFamily: 'monospace',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  // 语法高亮代码列
                  SelectableText.rich(
                    TextSpan(
                      style: TextStyle(
                        fontSize: kBodySize,
                        height: 1.5,
                        color: h.text,
                        fontFamily: 'monospace',
                      ),
                      children: [
                        for (var i = 0; i < lines.length; i++) ...[
                          ...highlightCodeLine(
                            lines[i],
                            dark: h.dark,
                            baseColor: h.text,
                          ),
                          if (i < lines.length - 1) const TextSpan(text: '\n'),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _MiniActionPill extends StatelessWidget {
  const _MiniActionPill({
    super.key,
    required this.h,
    required this.label,
    required this.primary,
    required this.onTap,
  });

  final Hue h;
  final String label;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      borderRadius: BorderRadius.circular(HRadius.pill),
      enabled: onTap != null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(HRadius.pill),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: primary ? h.text : h.surfaceAlt,
              borderRadius: BorderRadius.circular(HRadius.pill),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w500,
                color: primary ? h.bg : h.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
