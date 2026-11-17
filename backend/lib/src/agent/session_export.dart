// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **会话导出（1.0 SHARE-01 后端半环，2026-11-17）**
//
// 把 append-only 的会话 JSONL 渲染成**可分享的 Markdown**：
// 用户消息 / 助手回答 / 工具调用与结果 / 计划 / 中断原因 / 改动文件。
//
// ## 安全红线
//
// 导出前必须**脱敏**：API Key（sk-…）、Bearer token、`api_key=…` 一类一律替换成
// `***`。会话里不该有 Key，但"不该"不是"不会"（模型有可能把用户贴的 Key 复述
// 进回答）—— 导出件是要发给别人的，必须由代码兜住。
//
// ## 明确不做
//
// 不导出完整 JSON（那是内部格式）；不伪造缺失内容 —— 结构不认识的行**跳过并计数**，
// 在文末如实写"另有 N 行未导出"。
library;

import 'dart:convert';

/// 脱敏结果。
class RedactResult {
  const RedactResult(this.text, this.hits);
  final String text;
  final int hits;
}

final _secretPatterns = <RegExp>[
  RegExp(r'sk-[A-Za-z0-9_\-]{8,}'),
  RegExp(r'Bearer\s+[A-Za-z0-9_\-\.=]{8,}', caseSensitive: false),
  RegExp(r'(?:api[_-]?key|token|secret)\s*[:=]\s*[A-Za-z0-9_\-\.=]{8,}',
      caseSensitive: false),
];

/// 抹掉疑似密钥，返回替换后的文本与命中次数。
RedactResult redactSecrets(String input) {
  var out = input;
  var hits = 0;
  for (final p in _secretPatterns) {
    out = out.replaceAllMapped(p, (m) {
      hits++;
      final s = m.group(0)!;
      // 保留前缀（如 sk- / Bearer）便于人看出"这里原本有密钥"
      final keep = s.length > 6 ? s.substring(0, 3) : '';
      return '$keep***';
    });
  }
  return RedactResult(out, hits);
}

/// 一次导出的结果。
class SessionExport {
  const SessionExport({
    required this.markdown,
    required this.renderedRows,
    required this.skippedRows,
    required this.redactions,
  });
  final String markdown;
  final int renderedRows;
  final int skippedRows;
  final int redactions;
}

/// 渲染会话行（每行是 JSON 字符串）为 Markdown。
SessionExport renderSessionMarkdown(
  List<String> lines, {
  String title = '会话导出',
  int maxChars = 400000,
}) {
  final out = StringBuffer();
  out.writeln('# $title');
  out.writeln();
  out.writeln('> 本文件由 Heracles 导出。已自动**脱敏**（Key/token 替换为 `***`）；');
  out.writeln('> 工具参数与结果可能包含私密路径或数据，分享前请自行确认。');
  out.writeln();

  var rendered = 0;
  var skipped = 0;
  var redactions = 0;

  void emit(String chunk) {
    final r = redactSecrets(chunk);
    redactions += r.hits;
    out.writeln(r.text);
  }

  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    Map<String, dynamic>? row;
    try {
      final v = jsonDecode(line);
      if (v is Map) row = v.cast<String, dynamic>();
    } catch (_) {
      skipped++;
      continue;
    }
    if (row == null) {
      skipped++;
      continue;
    }
    final role = (row['role'] as String?) ?? '';
    switch (role) {
      case 'user':
        emit('## 用户\n${(row['text'] as String?) ?? ''}\n');
      case 'assistant':
        emit('## 助手\n${(row['text'] as String?) ?? ''}\n');
      case 'tool_call':
        final args = row['args'];
        emit('### 调用 `${row['tool'] ?? '未知工具'}`\n'
            '```json\n${const JsonEncoder.withIndent('  ').convert(args ?? const {})}\n```\n');
      case 'tool':
        emit('### 结果 `${row['tool'] ?? ''}`${row['ok'] == false ? '（失败）' : ''}\n'
            '```\n${(row['result'] ?? '').toString()}\n```\n');
      case 'plan':
        final steps = row['steps'];
        if (steps is List && steps.isNotEmpty) {
          out.writeln('### 计划\n');
          for (final s in steps) {
            if (s is Map) {
              final st = (s['status'] ?? '').toString();
              final mark = st == 'done' ? 'x' : ' ';
              emit('- [$mark] ${s['text'] ?? ''}');
            }
          }
          out.writeln();
        } else {
          skipped++;
        }
      case 'run_stopped':
        emit('### 运行中断\n原因：${row['reason'] ?? ''}\n'
            '${(row['errorSummary'] ?? '').toString()}\n');
      case 'changes':
        final files = row['files'];
        if (files is List && files.isNotEmpty) {
          emit('### 改动文件\n${files.map((f) => '- ${f is Map ? (f['path'] ?? '') : f}').join('\n')}\n');
        } else {
          skipped++;
        }
      case 'system':
        final text = (row['text'] ?? '').toString();
        if (text.isEmpty) {
          skipped++;
        } else {
          emit('> 系统：$text\n');
        }
      case 'session_usage':
        skipped++; // 内部用量记账，不进分享件
      default:
        skipped++;
    }
    rendered++;
    if (out.length >= maxChars) {
      out.writeln('……（导出内容超过上限，已截断）');
      break;
    }
  }

  out.writeln();
  out.writeln('---');
  out.writeln('共导出 $rendered 行；另有 $skipped 行未导出（内部记账/未知结构）。');
  return SessionExport(
    markdown: out.toString(),
    renderedRows: rendered,
    skippedRows: skipped,
    redactions: redactions,
  );
}