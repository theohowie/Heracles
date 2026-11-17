// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **数据分析报告（1.0 DATA-01 收口，2026-11-17）**
//
// ## 解决什么
//
// `analyze_table` 把数算对了，但"把数抄进报告"仍由**模型手打** ⇒ 会抄错。
// 本文件让**代码直接从同一份 TableData 生成报告**（Markdown 或 DOCX），
// 数字与中间计算不经过模型 —— 消除转录风险。
//
// ## 组成
//
// 小节（section）四种：describe / aggregate / group_by / pivot，
// 全部复用 `table_data.dart` 的确定性实现；产物统一先变成 `DocBlock` 列表，
// 再分别渲染成 Markdown 或（复用 `document_write.dart`）DOCX。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'document_write.dart';
import 'table_data.dart';

/// 一个小节规格（工具层从 JSON 解析后传入）。
class ReportSection {
  const ReportSection({
    required this.kind,
    this.column,
    this.groupBy,
    this.rowColumn,
    this.colColumn,
    this.valueColumn,
    this.agg = 'sum',
    this.limit = 20,
  });

  /// `describe` / `aggregate` / `group_by` / `pivot`。
  final String kind;
  final String? column;
  final String? groupBy;
  final String? rowColumn;
  final String? colColumn;
  final String? valueColumn;
  final String agg;
  final int limit;
}

/// 生成报告的内容块（可直接喂给 [buildDocx]）。
List<DocBlock> buildDataReportBlocks({
  required String title,
  required String tableName,
  required TableData table,
  required List<ReportSection> sections,
}) {
  final blocks = <DocBlock>[
    HeadingBlock(1, title),
    ParagraphBlock('数据源：$tableName（${table.rowCount} 行 × ${table.columns.length} 列）'),
  ];

  for (var i = 0; i < sections.length; i++) {
    final s = sections[i];
    final kind = s.kind.trim().toLowerCase();
    switch (kind) {
      case 'describe':
        blocks.add(const HeadingBlock(2, '数据概览'));
        final header = ['列', '非空/总数', '缺失', '数值个数', '去重', 'sum', 'mean', 'min', 'max'];
        final rows = <List<String>>[];
        for (final c in summarizeTable(table)) {
          rows.add([
            c.name,
            '${c.nonEmpty}/${c.total}',
            '${c.missing}',
            '${c.numericCount}',
            '${c.distinctCount}',
            formatTableNumber(c.sum),
            formatTableNumber(c.mean),
            formatTableNumber(c.min),
            formatTableNumber(c.max),
          ]);
        }
        blocks.add(TableBlock(header, rows));

      case 'aggregate':
        final col = (s.column ?? '').trim();
        if (col.isEmpty) {
          throw const DocWriteError('aggregate 小节缺少 column。');
        }
        final r = aggregateTable(table, column: col, op: s.agg);
        blocks.add(HeadingBlock(2, '聚合：$col · ${r.op}'));
        blocks.add(ParagraphBlock(
          '结果：${formatTableNumber(r.value)}'
          '（总行 ${r.totalRows}，非空 ${r.nonEmpty}）',
        ));

      case 'group_by':
        final g = (s.groupBy ?? s.column ?? '').trim();
        final v = (s.valueColumn ?? '').trim();
        if (g.isEmpty || v.isEmpty) {
          throw const DocWriteError('group_by 小节需要 group_by 与 value_column。');
        }
        final rows = groupTable(
          table,
          groupColumn: g,
          valueColumn: v,
          op: s.agg,
          topN: s.limit,
        );
        blocks.add(HeadingBlock(2, '分组：$g · ${s.agg}($v)'));
        blocks.add(TableBlock(
          [g, '${s.agg}($v)', '非空行数'],
          [
            for (final r in rows)
              [r.key, formatTableNumber(r.value), '${r.count}'],
          ],
        ));

      case 'pivot':
        final rowCol = (s.rowColumn ?? '').trim();
        final colCol = (s.colColumn ?? '').trim();
        final v = (s.valueColumn ?? '').trim();
        if (rowCol.isEmpty || colCol.isEmpty || v.isEmpty) {
          throw const DocWriteError('pivot 小节需要 row_column / col_column / value_column。');
        }
        final p = pivotTable(
          table,
          rowColumn: rowCol,
          colColumn: colCol,
          valueColumn: v,
          op: s.agg,
          topN: s.limit,
        );
        blocks.add(HeadingBlock(2, '交叉表：$rowCol × $colCol · ${p.op}($v)'));
        blocks.add(TableBlock(
          [rowCol, ...p.colKeys, '合计'],
          [
            for (var r = 0; r < p.rowKeys.length; r++)
              [
                p.rowKeys[r],
                for (final c in p.cells[r]) formatTableNumber(c),
                formatTableNumber(p.rowTotals[r]),
              ],
          ],
        ));
        blocks.add(ParagraphBlock('总计：${formatTableNumber(p.grandTotal)}'));

      default:
        throw DocWriteError(
          '第 ${i + 1} 个小节类型不支持：`${s.kind}`（可用 describe / aggregate / group_by / pivot）。',
        );
    }
  }
  return blocks;
}

/// 把同样的内容块渲染成 Markdown（供 `.md` 产物）。
String renderBlocksAsMarkdown(List<DocBlock> blocks) {
  final out = StringBuffer();
  for (final b in blocks) {
    switch (b) {
      case HeadingBlock(:final level, :final text):
        out.writeln('${'#' * level.clamp(1, 6)} $text');
        out.writeln();
      case ParagraphBlock(:final text):
        out.writeln(text);
        out.writeln();
      case BulletsBlock(:final items):
        for (final i in items) {
          out.writeln('- $i');
        }
        out.writeln();
      case TableBlock(:final header, :final rows):
        if (header.isNotEmpty) {
          out.writeln('| ${header.join(' | ')} |');
          out.writeln('|${List.filled(header.length, '---').join('|')}|');
        }
        for (final r in rows) {
          out.writeln('| ${r.join(' | ')} |');
        }
        out.writeln();
    }
  }
  return out.toString().trimRight();
}

/// 生成报告字节：`.md` 走文本编码，`.docx` 走 [buildDocx]。
Uint8List buildDataReportBytes({
  required String path,
  required List<DocBlock> blocks,
}) {
  if (path.toLowerCase().endsWith('.md')) {
    return Uint8List.fromList(utf8.encode('${renderBlocksAsMarkdown(blocks)}\n'));
  }
  if (path.toLowerCase().endsWith('.docx')) {
    return buildDocx(blocks);
  }
  throw const DocWriteError('只支持 .md 或 .docx 报告。');
}