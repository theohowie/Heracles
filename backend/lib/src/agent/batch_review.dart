// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **批量文件夹作业 / 文档审阅汇总引擎（#17）** —— 纯 Dart 确定性抽取、
// Rubric 关键词核对与 CSV/XLSX 汇总表生成，避免几十份作业塞爆上下文。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'table_write.dart';

/// 单条评分维度（Rubric）。
class RubricCriterion {
  const RubricCriterion({
    required this.name,
    this.keywords = const [],
    this.maxScore = 10,
  });

  final String name;
  final List<String> keywords;
  final int maxScore;
}

/// 单份文档的确定性审阅摘要。
class BatchReviewRecord {
  const BatchReviewRecord({
    required this.fileName,
    required this.relativePath,
    required this.charCount,
    required this.lineCount,
    required this.matchedCriteria,
    required this.missingCriteria,
    required this.autoScore,
    required this.maxScore,
    required this.excerpt,
    this.status = 'ok',
  });

  final String fileName;
  final String relativePath;
  final int charCount;
  final int lineCount;
  final List<String> matchedCriteria;
  final List<String> missingCriteria;
  final int autoScore;
  final int maxScore;
  final String excerpt;
  final String status;
}

/// 批量审阅确定性计算与汇总表导出器。
class BatchReviewEngine {
  const BatchReviewEngine._();

  /// 对单份文档执行确定性字数/行数统计、Rubric 命中检查与安全摘要截断。
  static BatchReviewRecord evaluateDocument({
    required String fileName,
    required String relativePath,
    required String text,
    List<RubricCriterion> rubric = const [],
    int excerptLimit = 220,
  }) {
    final normalized = text.replaceAll('\r\n', '\n').trim();
    final charCount = normalized.length;
    final lineCount = normalized.isEmpty ? 0 : normalized.split('\n').length;
    final lower = normalized.toLowerCase();

    final matched = <String>[];
    final missing = <String>[];
    var autoScore = 0;
    var maxScore = 0;

    for (final c in rubric) {
      maxScore += c.maxScore;
      if (c.keywords.isEmpty) {
        if (charCount > 0) {
          matched.add(c.name);
          autoScore += c.maxScore;
        } else {
          missing.add(c.name);
        }
        continue;
      }
      final hit = c.keywords.any(
        (kw) => kw.trim().isNotEmpty && lower.contains(kw.trim().toLowerCase()),
      );
      if (hit) {
        matched.add(c.name);
        autoScore += c.maxScore;
      } else {
        missing.add(c.name);
      }
    }

    final singleLine = normalized.replaceAll(RegExp(r'\s+'), ' ');
    final excerpt = singleLine.length > excerptLimit
        ? '${singleLine.substring(0, excerptLimit)}…'
        : singleLine;

    return BatchReviewRecord(
      fileName: fileName,
      relativePath: relativePath,
      charCount: charCount,
      lineCount: lineCount,
      matchedCriteria: matched,
      missingCriteria: missing,
      autoScore: autoScore,
      maxScore: maxScore,
      excerpt: excerpt,
      status: charCount == 0 ? 'empty' : 'ok',
    );
  }

  /// 将批量审阅记录转为统一列与行数据。
  static ({List<String> columns, List<List<String>> rows}) toTable(
    List<BatchReviewRecord> records,
  ) {
    const columns = <String>[
      '文件名',
      '相对路径',
      '状态',
      '字数',
      '行数',
      '自动得分',
      '满分',
      '已命中维度',
      '缺失维度',
      '摘要',
    ];
    final rows = <List<String>>[
      for (final r in records)
        <String>[
          r.fileName,
          r.relativePath,
          r.status,
          '${r.charCount}',
          '${r.lineCount}',
          '${r.autoScore}',
          '${r.maxScore}',
          r.matchedCriteria.join('、'),
          r.missingCriteria.join('、'),
          r.excerpt,
        ],
    ];
    return (columns: columns, rows: rows);
  }

  /// 导出汇总表字节（`.xlsx` 走 [buildTableXlsx]，其余走 UTF-8 CSV）。
  static Uint8List exportSummaryBytes(
    List<BatchReviewRecord> records, {
    required String outputPath,
    String sheetName = '审阅汇总',
  }) {
    final table = toTable(records);
    if (outputPath.trim().toLowerCase().endsWith('.xlsx')) {
      return buildTableXlsx(
        table.columns,
        table.rows,
        sheetName: sheetName,
      );
    }
    final csv = buildTableCsv(table.columns, table.rows);
    return Uint8List.fromList(utf8.encode(csv));
  }

  /// 生成适合喂回对话上下文的紧凑 Markdown 汇总表。
  static String renderCompactMarkdown(List<BatchReviewRecord> records) {
    if (records.isEmpty) return '未找到可审阅文件。';
    final buf = StringBuffer()
      ..writeln('| 文件 | 状态 | 字数 | 得分 | 缺失维度 |')
      ..writeln('|---|---|---:|---:|---|');
    for (final r in records) {
      final scoreText = r.maxScore > 0 ? '${r.autoScore}/${r.maxScore}' : '-';
      final miss = r.missingCriteria.isEmpty ? '无' : r.missingCriteria.join('、');
      buf.writeln(
        '| ${r.fileName} | ${r.status} | ${r.charCount} | $scoreText | $miss |',
      );
    }
    return buf.toString().trimRight();
  }
}
