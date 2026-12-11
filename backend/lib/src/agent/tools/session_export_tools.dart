// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **会话导出工具（1.0 SHARE-01，2026-11-17）** —— `export_session_markdown`。
//
// 读工作区里的会话 JSONL（`.heracles/sessions/<id>.jsonl`），渲染成可分享的
// Markdown 并写入目标路径。**导出件经过脱敏**（见 `session_export.dart`）。
//
// 写文件属写操作 ⇒ 已登记 `_workspaceMutating`。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';
import 'dart:convert';
import 'dart:typed_data';

import '../session_export.dart';

/// 构建会话导出工具集（将脱敏后的会话 JSONL 导出为 Markdown）。
List<Tool> buildSessionExportTools(ToolFactory f, Capabilities caps) {
  final ws = caps.workspace;

  return [
    f.build(
      name: 'export_session_markdown',
      description: '把一段会话记录（JSONL）导出成**可分享的 Markdown**：'
          '用户/助手/工具调用与结果/计划/中断原因/改动文件。'
          '导出前自动脱敏（Key/token → ***）；工具输出中的私密路径仍需用户自行确认。'
          '这是写操作，会经过审批。',
      parameters: {
        'type': 'object',
        'properties': {
          'source_path': {
            'type': 'string',
            'description': '会话 JSONL 的相对路径（通常 `.heracles/sessions/<id>.jsonl`）。',
          },
          'path': {'type': 'string', 'description': '导出的 .md 路径。'},
          'title': {'type': 'string', 'description': '导出标题（可选）。'},
        },
        'required': ['source_path', 'path'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，导不了会话',
      run: (args) async {
        final src = requireString(args, 'source_path').trim();
        final outPath = requireString(args, 'path').trim();
        if (!outPath.toLowerCase().endsWith('.md')) {
          return const CapabilityFailure('导出目标只支持 .md。');
        }
        // ★ 必须用**原始字节**读：能力层的 `read()` 返回带行号前缀的文本
        //   （`   12| {...}`），直接按行 jsonDecode 会**每一行都失败**。
        final read = await ws!.readBytes(src);
        if (read is CapabilityFailure) return read;
        final bytes = (read as CapabilitySuccess).metadata?['bytes'];
        if (bytes is! List || bytes.isEmpty) {
          return const CapabilityFailure('读取会话文件失败（宿主未返回 bytes）。');
        }
        final String text;
        try {
          text = utf8.decode(
            Uint8List.fromList([for (final b in bytes) if (b is int) b]),
          );
        } on FormatException {
          return const CapabilityFailure('会话文件不是合法 UTF-8 文本。');
        }
        if (text.trim().isEmpty) {
          return const CapabilityFailure('源会话文件是空的，没有可导出的内容。');
        }
        final result = renderSessionMarkdown(
          text.split('\n'),
          title: (args['title'] as String?)?.trim().isNotEmpty == true
              ? (args['title'] as String).trim()
              : '会话导出',
        );
        final wrote = await ws.write(outPath, result.markdown);
        if (wrote is CapabilityFailure) return wrote;
        return CapabilitySuccess(
          '已导出 $outPath（${result.renderedRows} 行，'
          '跳过 ${result.skippedRows} 行，脱敏 ${result.redactions} 处）。',
        );
      },
    ),
  ];
}