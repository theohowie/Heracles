// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **表格分析工具（1.0 DATA-01，2026-11-17）** —— `analyze_table`。
//
// ## 它解决什么
//
// 用户给一张 CSV/XLSX 时，模型最容易犯的错是"自己心算总数/均值" ——
// 那既慢又不可核验。本工具把计算交给 `table_data.dart` 的确定性代码，
// 返回**可核对**的数字与列结构，模型只负责选操作、解释结果。
//
// ## 不假装
//
// · 文件不存在 / 读不到 / 编码不对 / 超上限 ⇒ 明确失败并说原因；
// · 非数值列做 sum/mean ⇒ 明确失败（不返回 0 冒充结果）；
// · 输出超长 ⇒ 截断并标注（不静默）。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../contract/contract.dart';
import '../../tools/tool_factory.dart';
import '../table_data.dart';
import '../table_write.dart';
import '../chart_write.dart';
import '../data_report.dart';
import '../document_write.dart';

/// 构建表格分析工具。
List<Tool> buildDataTools(ToolFactory f, Capabilities caps) {
  final ws = caps.workspace;

  return [
    f.build(
      name: 'analyze_table',
      description: '对表格做确定性分析（CSV/TSV/XLSX），数值由代码算：describe 概览；'
          'aggregate 聚合；group_by 分组；pivot 交叉表；filter 过滤；sort/top 排序。只读。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': '表格路径（csv/tsv/txt/json/xlsx）。',
          },
          'operation': {
            'type': 'string',
            'enum': [
              'describe',
              'aggregate',
              'group_by',
              'pivot',
              'filter',
              'sort',
              'top',
            ],
            'description': 'describe 列概览；aggregate 单列聚合；group_by 分组；pivot 交叉表；filter 过滤；sort/top 排序。',
          },
          'column': {
            'type': 'string',
            'description': 'aggregate/sort/top 的目标列名（表头原文）。',
          },
          'group_by': {
            'type': 'string',
            'description': 'group_by 的分组列名。',
          },
          'value_column': {'type': 'string', 'description': '被聚合的数值列名。'},
          'row_column': {
            'type': 'string',
            'description': 'pivot 的行维度列名。',
          },
          'where_op': {
            'type': 'string',
            'enum': ['=', '!=', '>', '>=', '<', '<=', 'contains'],
            'description': '比较方式，默认 =。',
          },
          'where_value': {
            'type': 'string',
            'description': '比较值。',
          },
          'col_column': {
            'type': 'string',
            'description': 'pivot 的列维度列名。',
          },
                'chart': {
                  'type': 'string',
                  'enum': ['bar', 'line', 'pie'],
                  'description': '可选：把这一节画成图（只对 group_by / pivot 有效）。',
                },
          'agg': {
            'type': 'string',
            'enum': ['sum', 'mean', 'min', 'max', 'count', 'missing', 'distinct'],
            'description': '聚合方式，默认 sum。',
          },
          'desc': {
            'type': 'boolean',
            'description': '是否降序，默认 true。',
          },
          'limit': {
            'type': 'integer',
            'description': '返回条数，默认 20。',
          },
          'sheet': {
            'type': 'integer',
            'description': '工作表序号，默认 1。',
          },
        },
        'required': ['path', 'operation'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，读不了表格',
      run: (args) async {
        final path = requireString(args, 'path').trim();
        final operation = requireString(args, 'operation').trim().toLowerCase();
        if (path.isEmpty) return const CapabilityFailure('path 不能为空。');

        final raw = await ws!.readBytes(path, maxBytes: ContractTable.maxBytes);
        final bytes = _bytesOf(raw);
        if (bytes == null) {
          return raw is CapabilityFailure
              ? raw
              : const CapabilityFailure('读取表格字节失败（宿主未返回 bytes）。');
        }

        final TableData table;
        try {
          table = parseTableFile(
            Uint8List.fromList(bytes),
            path,
            sheetIndex: optionalInt(args, 'sheet') ?? 1,
          );
        } on TableParseError catch (e) {
          return CapabilityFailure(e.message, isRetryable: true);
        }

        final limit = optionalInt(args, 'limit') ?? ContractTable.defaultTopN;
        try {
          final text = _render(table, operation, args, limit, path);
          return CapabilitySuccess(_cap(text));
        } on TableParseError catch (e) {
          return CapabilityFailure(e.message, isRetryable: true);
        }
      },
    ),

    // ------------------------------------------------------------ 分析→报告
    f.build(
      name: 'write_data_report',
      description: '把分析直接写成报告（.md / .docx），数字由代码算并写入，不用你手抄。'
          'sections: describe/aggregate/group_by/pivot。写操作。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {'type': 'string', 'description': '输出路径（.md 或 .docx）。'},
          'title': {'type': 'string', 'description': '报告标题。'},
          'table_path': {'type': 'string', 'description': '数据源表格路径。'},
          'sheet': {'type': 'integer', 'description': 'XLSX 工作表序号（1 起），默认 1。'},
          'sections': {
            'type': 'array',
            'description': '报告小节（按顺序）。',
            'items': {
              'type': 'object',
              'properties': {
                'kind': {
                  'type': 'string',
                  'enum': ['describe', 'aggregate', 'group_by', 'pivot'],
                },
                'column': {'type': 'string'},
                'group_by': {'type': 'string'},
                'row_column': {'type': 'string'},
                'col_column': {'type': 'string'},
                'value_column': {'type': 'string'},
                'agg': {
                  'type': 'string',
                  'enum': [
                    'sum',
                    'mean',
                    'min',
                    'max',
                    'count',
                    'missing',
                    'distinct',
                  ],
                },
                'limit': {'type': 'integer'},
              },
              'required': ['kind'],
            },
          },
        },
        'required': ['path', 'title', 'table_path', 'sections'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，写不了报告',
      run: (args) async {
        final outPath = requireString(args, 'path').trim();
        final lower = outPath.toLowerCase();
        if (!lower.endsWith('.md') && !lower.endsWith('.docx')) {
          return const CapabilityFailure('只支持 .md 或 .docx 报告。');
        }
        final tablePath = requireString(args, 'table_path').trim();
        final rawSections = args['sections'];
        if (rawSections is! List || rawSections.isEmpty) {
          return const CapabilityFailure('sections 必须是非空数组。');
        }
        final sections = <ReportSection>[];
        for (var i = 0; i < rawSections.length; i++) {
          final raw = rawSections[i];
          if (raw is! Map) {
            return CapabilityFailure('第 ${i + 1} 个 section 不是对象。');
          }
          final m = raw.cast<String, dynamic>();
          sections.add(ReportSection(
            kind: (m['kind'] as String?) ?? '',
            column: m['column'] as String?,
            groupBy: m['group_by'] as String?,
            rowColumn: m['row_column'] as String?,
            colColumn: m['col_column'] as String?,
            valueColumn: m['value_column'] as String?,
            agg: (m['agg'] as String?) ?? 'sum',
            limit: (m['limit'] as num?)?.toInt() ?? ContractTable.defaultTopN,
            chart: ((m['chart'] as String?) ?? '').trim().isEmpty
                ? null
                : (m['chart'] as String).trim(),
          ));
        }

        // ★ chart 取值**先校验**：不认识的取值必须立刻报错，
        //   而不是等某节形状不适合画图时被静默跳过。
        for (var i = 0; i < sections.length; i++) {
          final c = (sections[i].chart ?? '').trim().toLowerCase();
          if (c.isEmpty) continue;
          if (!const {'bar', 'line', 'pie'}.contains(c)) {
            return CapabilityFailure(
              '第 ${i + 1} 个小节的 chart 不支持：$c（可用 bar / line / pie）。',
            );
          }
        }

        final rawTable =
            await ws!.readBytes(tablePath, maxBytes: ContractTable.maxBytes);
        final bytes = _bytesOf(rawTable);
        if (bytes == null) {
          return rawTable is CapabilityFailure
              ? rawTable
              : const CapabilityFailure('读取数据源失败（宿主未返回 bytes）。');
        }
        final TableData table;
        try {
          table = parseTableFile(
            Uint8List.fromList(bytes),
            tablePath,
            sheetIndex: optionalInt(args, 'sheet') ?? 1,
          );
        } on TableParseError catch (e) {
          return CapabilityFailure(e.message, isRetryable: true);
        }

        // ---- 图表：先落 SVG（纯文本、可回读），再把文件名写进报告正文 ----
        final imagePaths = <int, String>{};
        try {
          for (var i = 0; i < sections.length; i++) {
            final d = chartDataFor(table, sections[i]);
            if (d == null) continue;
            final kind = (sections[i].chart ?? '').trim().toLowerCase();
            final svg = buildSectionChartSvg(sections[i], d);
            final name = _chartFileName(outPath, i, kind);
            final chartPath = _siblingPath(outPath, name);
            final wr = await ws.write(chartPath, svg);
            if (wr is CapabilityFailure) return wr;
            imagePaths[i] = name;
          }
        } on ChartError catch (e) {
          return CapabilityFailure(e.message);
        } on TableParseError catch (e) {
          return CapabilityFailure(e.message);
        }

        final Uint8List out;
        try {
          final blocks = buildDataReportBlocks(
            title: requireString(args, 'title'),
            tableName: tablePath,
            table: table,
            sections: sections,
            imagePaths: imagePaths,
          );
          out = buildDataReportBytes(path: outPath, blocks: blocks);
        } on DocWriteError catch (e) {
          return CapabilityFailure(e.message);
        } on TableParseError catch (e) {
          return CapabilityFailure(e.message);
        }

        final CapabilityResult wrote;
        if (lower.endsWith('.md')) {
          wrote = await ws.write(outPath, utf8.decode(out));
        } else {
          wrote = await ws.writeBytes(outPath, out);
        }
        if (wrote is CapabilityFailure) return wrote;
        return CapabilitySuccess(
          '已生成数据报告 $outPath（${sections.length} 个小节'
          '${imagePaths.isEmpty ? '' : '，附图 ${imagePaths.length} 张'}，${out.length} 字节）。',
        );
      },
    ),

    // ------------------------------------------------------------ 分析→成表
    f.build(
      name: 'write_table',
      description: '把表格分析结果直接写成 .csv / .tsv / .xlsx，数字由代码算并写入，'
          '**不用你手抄**。operation 同 analyze_table，另有 join（两表关联，'
          '需 right_table_path / left_key / right_key）。写操作，会审批。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {'type': 'string', 'description': '输出路径。'},
          'table_path': {
            'type': 'string',
            'description': '数据源表格（.csv/.tsv/.txt/.json/.xlsx）。',
          },
          'operation': {
            'type': 'string',
            'enum': [
              'describe',
              'aggregate',
              'group_by',
              'pivot',
              'filter',
              'sort',
              'top',
              'join',
            ],
            'description': '要落盘的分析；结果表就是该分析的输出表（join = 两表关联）。',
          },
          'right_table_path': {'type': 'string', 'description': 'join 的右表路径。'},
          'left_key': {'type': 'string', 'description': 'join 左表关联列。'},
          'right_key': {'type': 'string', 'description': 'join 右表关联列。'},
          'how': {
            'type': 'string',
            'enum': ['inner', 'left', 'right', 'full'],
            'description': 'join 方式，默认 inner。',
          },
          'select': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '保留的输出列。',
          },
          'column': {'type': 'string', 'description': '目标列名（表头原文）。'},
          'group_by': {'type': 'string', 'description': '分组列名。'},
          'row_column': {'type': 'string', 'description': 'pivot 行维度列。'},
          'col_column': {'type': 'string', 'description': 'pivot 列维度列。'},
          'value_column': {
            'type': 'string',
            'description': '被聚合的数值列名。',
          },
          'where_op': {
            'type': 'string',
            'enum': ['=', '!=', '>', '>=', '<', '<=', 'contains'],
            'description': 'filter 的比较方式（默认 =）。',
          },
          'where_value': {'type': 'string', 'description': 'filter 比较值。'},
          'agg': {
            'type': 'string',
            'enum': ['sum', 'mean', 'min', 'max', 'count', 'missing', 'distinct'],
            'description': '聚合方式，默认 sum。',
          },
          'limit': {'type': 'integer', 'description': 'top/group_by 行数，默认 20。'},
        },
        'required': ['path', 'table_path', 'operation'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，写不了表格',
      run: (args) async {
        final outPath = requireString(args, 'path').trim();
        final lowerOut = outPath.toLowerCase();
        if (!lowerOut.endsWith('.csv') &&
            !lowerOut.endsWith('.tsv') &&
            !lowerOut.endsWith('.xlsx')) {
          return const CapabilityFailure('只支持 .csv / .tsv / .xlsx 输出。');
        }
        final tablePath = requireString(args, 'table_path').trim();
        final operation = requireString(args, 'operation').trim().toLowerCase();

        final raw = await ws!.readBytes(
          tablePath,
          maxBytes: ContractTable.maxBytes,
        );
        final bytes = _bytesOf(raw);
        if (bytes == null) {
          return raw is CapabilityFailure
              ? raw
              : const CapabilityFailure('读取数据源失败（宿主未返回 bytes）。');
        }

        final TableData source;
        final TableData result;
        try {
          source = parseTableFile(
            Uint8List.fromList(bytes),
            tablePath,
            sheetIndex: optionalInt(args, 'sheet') ?? 1,
          );
          if (operation == 'join') {
            // join 要读**第二张表**：右表路径是必填的，读不到就明确失败。
            final rightPath =
                (args['right_table_path'] as String?)?.trim() ?? '';
            if (rightPath.isEmpty) {
              return const CapabilityFailure('join 需要 right_table_path。');
            }
            final rawRight = await ws.readBytes(
              rightPath,
              maxBytes: ContractTable.maxBytes,
            );
            final rightBytes = _bytesOf(rawRight);
            if (rightBytes == null) {
              return rawRight is CapabilityFailure
                  ? rawRight
                  : const CapabilityFailure('读取右表失败（宿主未返回 bytes）。');
            }
            final right = parseTableFile(
              Uint8List.fromList(rightBytes),
              rightPath,
              sheetIndex: optionalInt(args, 'right_sheet') ?? 1,
            );
            final sel = (args['select'] as List?)
                ?.whereType<String>()
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList();
            result = joinTables(
              source,
              right,
              leftKey: requireString(args, 'left_key').trim(),
              rightKey: requireString(args, 'right_key').trim(),
              how: (args['how'] as String?)?.trim() ?? 'inner',
              select: sel,
            ).table;
          } else {
            result = computeResultTable(
              source,
              operation,
              args,
              optionalInt(args, 'limit') ?? ContractTable.defaultTopN,
            );
          }
        } on TableParseError catch (e) {
          return CapabilityFailure(e.message, isRetryable: true);
        }

        if (result.rowCount > ContractTable.maxRows) {
          return CapabilityFailure(
            '结果有 ${result.rowCount} 行，超过上限 ${ContractTable.maxRows}；'
            '请先筛选/取前 N 再写。',
          );
        }
        final out = buildTableBytes(
          result,
          outPath,
          sheetName: (args['sheet_name'] as String?)?.trim().isEmpty ?? true
              ? null
              : (args['sheet_name'] as String).trim(),
        );
        final wrote = await ws.writeBytes(outPath, out);
        if (wrote is CapabilityFailure) return wrote;
        return CapabilitySuccess(
          '已生成表格 $outPath（${result.rowCount} 行 × '
          '${result.columns.length} 列，${out.length} 字节）。',
        );
      },
    ),
    // ------------------------------------------------------------ 两表关联（只读预览）
    f.build(
      name: 'join_tables',
      description: '按 key 关联两表并预览（只读）。how=inner/left/right/full；右表列加 right. 前缀；'
          '空 key 不匹配；重复 key 展开报数。落盘用 write_table(join)。',
      parameters: {
        'type': 'object',
        'properties': {
          'left_path': {'type': 'string', 'description': '左表路径。'},
          'right_path': {'type': 'string', 'description': '右表路径。'},
          'left_key': {'type': 'string', 'description': '左表关联列。'},
          'right_key': {'type': 'string', 'description': '右表关联列。'},
          'how': {
            'type': 'string',
            'enum': ['inner', 'left', 'right', 'full'],
            'description': 'join 方式，默认 inner。',
          },
          'select': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '只保留这些输出列（右表列带 right. 前缀）。',
          },
          'limit': {'type': 'integer', 'description': '预览行数，默认 20。'},
        },
        'required': ['left_path', 'right_path', 'left_key', 'right_key'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，读不了表格',
      run: (args) async {
        final leftPath = requireString(args, 'left_path').trim();
        final rightPath = requireString(args, 'right_path').trim();
        if (leftPath.isEmpty || rightPath.isEmpty) {
          return const CapabilityFailure('left_path / right_path 不能为空。');
        }

        Future<TableData?> readTable(String path, int sheet) async {
          final raw = await ws!.readBytes(path, maxBytes: ContractTable.maxBytes);
          final bytes = _bytesOf(raw);
          if (bytes == null) return null;
          return parseTableFile(
            Uint8List.fromList(bytes),
            path,
            sheetIndex: sheet,
          );
        }

        final left = await readTable(
          leftPath,
          optionalInt(args, 'left_sheet') ?? 1,
        );
        if (left == null) {
          return const CapabilityFailure('读取左表失败（宿主未返回 bytes 或文件不存在）。');
        }
        final right = await readTable(
          rightPath,
          optionalInt(args, 'right_sheet') ?? 1,
        );
        if (right == null) {
          return const CapabilityFailure('读取右表失败（宿主未返回 bytes 或文件不存在）。');
        }

        final limit = optionalInt(args, 'limit') ?? ContractTable.defaultTopN;
        final sel = (args['select'] as List?)
            ?.whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();

        try {
          final r = joinTables(
            left,
            right,
            leftKey: requireString(args, 'left_key').trim(),
            rightKey: requireString(args, 'right_key').trim(),
            how: (args['how'] as String?)?.trim() ?? 'inner',
            select: sel,
          );
          final buf = StringBuffer()
            ..writeln('左表 $leftPath（${r.leftRows} 行） ⟕  右表 $rightPath（${r.rightRows} 行）')
            ..writeln('方式：${(args['how'] as String?)?.trim() ?? 'inner'}；输出 ${r.outputRows} 行 × ${r.table.columns.length} 列')
            ..writeln('未匹配：左 ${r.unmatchedLeft} 行 · 右 ${r.unmatchedRight} 行')
            ..writeln('');
          final shown = r.table.rows.take(limit).toList();
          buf.writeln('| ${r.table.columns.join(' | ')} |');
          buf.writeln('|${List.filled(r.table.columns.length, '---').join('|')}|');
          for (final row in shown) {
            buf.writeln('| ${row.join(' | ')} |');
          }
          if (r.table.rows.length > shown.length) {
            buf.writeln('');
            buf.writeln('（只预览前 ${shown.length} 行，另有 ${r.table.rows.length - shown.length} 行未显示；'
                '要落盘请用 write_table(operation=join)）');
          }
          return CapabilitySuccess(_cap(buf.toString()));
        } on TableParseError catch (e) {
          return CapabilityFailure(e.message, isRetryable: true);
        }
      },
    ),
  ];
}

/// 图表文件名：`报告名.节号.kind.svg`（节号从 1 起，便于人工对照）。
String _chartFileName(String reportPath, int sectionIndex, String kind) {
  final base = reportPath.split('/').last;
  final dot = base.lastIndexOf('.');
  final stem = dot > 0 ? base.substring(0, dot) : base;
  return '$stem.${sectionIndex + 1}.$kind.svg';
}

/// 与报告同目录的路径（相对工作区）。
String _siblingPath(String reportPath, String name) {
  final i = reportPath.lastIndexOf('/');
  return i < 0 ? name : '${reportPath.substring(0, i)}/$name';
}

/// **把一次分析变成可落盘的 TableData**（数字仍是代码算出来的，不经过模型）。
///
/// 与 [_render] 的口径**必须一致**：同一 operation 下，落盘表里的数字与
/// 对话里打印的数字来自同一批确定性函数 —— 否则用户会发现"屏幕一个数、
/// 文件里另一个数"。
TableData computeResultTable(
  TableData t,
  String operation,
  Map<String, dynamic> args,
  int limit,
) {
  switch (operation) {
    case 'describe':
      final rows = <List<String>>[];
      for (final s in summarizeTable(t)) {
        rows.add([
          s.name,
          '${s.nonEmpty}/${s.total}',
          '${s.missing}',
          '${s.numericCount}',
          '${s.distinctCount}',
          formatTableNumber(s.sum),
          formatTableNumber(s.mean),
          formatTableNumber(s.min),
          formatTableNumber(s.max),
        ]);
      }
      return TableData(
        columns: const [
          '列', '非空/总数', '缺失', '数值个数', '去重',
          'sum', 'mean', 'min', 'max',
        ],
        rows: rows,
        sheetName: 'describe',
      );

    case 'aggregate':
      final col = requireString(args, 'column').trim();
      final op = (args['agg'] as String?)?.trim().toLowerCase() ?? 'sum';
      final r = aggregateTable(t, column: col, op: op);
      return TableData(
        columns: const ['列', '聚合', '结果', '非空', '总行'],
        rows: [
          [
            col,
            r.op,
            r.distinctValues != null
                ? r.distinctValues!.join('、')
                : formatTableNumber(r.value),
            '${r.nonEmpty}',
            '${r.totalRows}',
          ],
        ],
        sheetName: 'aggregate',
      );

    case 'group_by':
      final group = requireString(args, 'group_by').trim();
      final value = (args['value_column'] as String?)?.trim() ??
          requireString(args, 'column').trim();
      final op = (args['agg'] as String?)?.trim().toLowerCase() ?? 'count';
      final rows = groupTable(
        t,
        groupColumn: group,
        valueColumn: value,
        op: op,
        topN: limit,
      );
      return TableData(
        columns: [group, '$op($value)', '非空行数'],
        rows: [
          for (final r in rows)
            [r.key, formatTableNumber(r.value), '${r.count}'],
        ],
        sheetName: 'group_by',
      );

    case 'pivot':
      final rowCol = requireString(args, 'row_column').trim();
      final colCol = requireString(args, 'col_column').trim();
      final valueCol = (args['value_column'] as String?)?.trim() ??
          requireString(args, 'column').trim();
      final op = (args['agg'] as String?)?.trim().toLowerCase() ?? 'sum';
      final p = pivotTable(
        t,
        rowColumn: rowCol,
        colColumn: colCol,
        valueColumn: valueCol,
        op: op,
        topN: limit,
      );
      return TableData(
        columns: [rowCol, ...p.colKeys, '合计'],
        rows: [
          for (var r = 0; r < p.rowKeys.length; r++)
            [
              p.rowKeys[r],
              for (final v in p.cells[r]) formatTableNumber(v),
              formatTableNumber(p.rowTotals[r]),
            ],
        ],
        sheetName: 'pivot',
      );

    case 'filter':
      final col = requireString(args, 'column').trim();
      final wop = (args['where_op'] as String?)?.trim() ?? '=';
      final wv = (args['where_value'] as String?) ?? '';
      return filterTable(t, column: col, op: wop, value: wv).table;

    case 'sort':
    case 'top':
      final column = requireString(args, 'column').trim();
      final desc = args['desc'] is bool ? args['desc'] as bool : true;
      return sortTable(
        t,
        column: column,
        desc: desc,
        limit: operation == 'top' ? limit : 0,
      );

    default:
      throw TableParseError(
        '不支持的 operation `$operation`（可用：describe / aggregate / '
        'group_by / pivot / filter / sort / top）。',
      );
  }
}

/// 按指定分析操作将表格数据渲染为可读的 Markdown 文本报告。
String _render(
  TableData t,
  String operation,
  Map<String, dynamic> args,
  int limit,
  String path,
) {
  final buf = StringBuffer();
  final sheet = t.sheetName == null ? '' : '（工作表：${t.sheetName}）';
  buf.writeln('文件：$path$sheet');
  buf.writeln('尺寸：${t.rowCount} 行 × ${t.columns.length} 列');
  buf.writeln('列：${t.columns.join(' | ')}');

  switch (operation) {
    case 'describe':
      buf.writeln('');
      buf.writeln('| 列 | 非空/总数 | 缺失 | 数值个数 | 去重 | 数值统计 |');
      buf.writeln('|---|---|---|---|---|---|');
      for (final s in summarizeTable(t)) {
        final stats = s.isNumeric
            ? 'sum=${formatTableNumber(s.sum)} mean=${formatTableNumber(s.mean)} '
                'min=${formatTableNumber(s.min)} max=${formatTableNumber(s.max)}'
            : '非数值列';
        buf.writeln('| ${s.name} | ${s.nonEmpty}/${s.total} | ${s.missing} | '
            '${s.numericCount} | ${s.distinctCount} | $stats |');
      }
      final mixed = summarizeTable(t).where((s) => s.numericCount > 0 && !s.isNumeric);
      if (mixed.isNotEmpty) {
        buf.writeln('');
        buf.writeln('注意：${mixed.map((s) => s.name).join('、')} 只有部分单元格是数字'
            '（其余按缺失/非数值处理，未参与统计）。');
      }

    case 'aggregate':
      final column = requireString(args, 'column').trim();
      final op = (args['agg'] as String?)?.trim().toLowerCase() ?? 'sum';
      final r = aggregateTable(t, column: column, op: op);
      buf.writeln('');
      buf.writeln('聚合：$column · ${r.op}（总行 ${r.totalRows}，非空 ${r.nonEmpty}）');
      buf.writeln('结果：${formatTableNumber(r.value)}');
      if (r.op != 'count' && r.op != 'missing' && r.nonEmpty > 0) {
        final nums = t.columnValues(column).map(parseTableNumber).whereType<double>();
        if (nums.length != r.nonEmpty) {
          buf.writeln('注意：该列有 ${r.nonEmpty - nums.length} 个非空单元格不是数字，'
              '未参与 ${r.op} 计算。');
        }
      }
      if (r.distinctValues != null) {
        buf.writeln('取值：${r.distinctValues!.join('、')}');
      }

    case 'group_by':
      final group = requireString(args, 'group_by').trim();
      final value = (args['value_column'] as String?)?.trim() ??
          requireString(args, 'column').trim();
      final op = (args['agg'] as String?)?.trim().toLowerCase() ?? 'count';
      final rows = groupTable(
        t,
        groupColumn: group,
        valueColumn: value,
        op: op,
        topN: limit,
      );
      buf.writeln('');
      buf.writeln('按 `$group` 分组，对 `$value` 求 $op，共 ${rows.length} 组（前 $limit）');
      buf.writeln('| $group | $op($value) | 非空行数 |');
      buf.writeln('|---|---|---|');
      for (final r in rows) {
        buf.writeln('| ${r.key} | ${formatTableNumber(r.value)} | ${r.count} |');
      }

    case 'pivot':
      final rowCol = requireString(args, 'row_column').trim();
      final colCol = requireString(args, 'col_column').trim();
      final valueCol = (args['value_column'] as String?)?.trim() ??
          requireString(args, 'column').trim();
      final op = (args['agg'] as String?)?.trim().toLowerCase() ?? 'sum';
      final p = pivotTable(
        t,
        rowColumn: rowCol,
        colColumn: colCol,
        valueColumn: valueCol,
        op: op,
        topN: limit,
      );
      buf.writeln('');
      buf.writeln('交叉表：`$rowCol` × `$colCol`，对 `$valueCol` 求 ${p.op}'
          '（${p.rowKeys.length} 行 × ${p.colKeys.length} 列）');
      buf.writeln('');
      buf.writeln('| $rowCol | ${p.colKeys.join(' | ')} | 合计 |');
      buf.writeln('|${List.filled(p.colKeys.length + 2, '---').join('|')}|');
      for (var r = 0; r < p.rowKeys.length; r++) {
        final cells = [
          for (final v in p.cells[r]) formatTableNumber(v),
        ].join(' | ');
        buf.writeln('| ${p.rowKeys[r]} | $cells | '
            '${formatTableNumber(p.rowTotals[r])} |');
      }
      // 列合计：仅当所有行都被保留时有意义（截断时明确标注，不假装全量）
      final truncated = p.rowKeys.length > limit;
      buf.writeln('| **总计** | '
          '${List.filled(p.colKeys.length, '—').join(' | ')} | '
          '${formatTableNumber(p.grandTotal)} |');
      if (truncated) {
        buf.writeln('');
        buf.writeln('注意：只展示了前 $limit 行（按合计降序），总计列仍按**全部数据**计算。');
      }
    case 'filter':
      final col = requireString(args, 'column').trim();
      final wop = (args['where_op'] as String?)?.trim() ?? '=';
      final wv = (args['where_value'] as String?) ?? '';
      final f = filterTable(t, column: col, op: wop, value: wv);
      buf.writeln('');
      buf.writeln('过滤：`$col $wop $wv` ⇒ 命中 ${f.matched} / 共 ${f.total} 行');
      buf.writeln('');
      buf.writeln('| ${f.table.columns.join(' | ')} |');
      buf.writeln('|${List.filled(f.table.columns.length, '---').join('|')}|');
      final shown = f.table.rows.take(limit).toList();
      for (final r in shown) {
        buf.writeln('| ${r.join(' | ')} |');
      }
      if (f.matched > shown.length) {
        buf.writeln('');
        buf.writeln('（只显示前 ${shown.length} 行，另有 ${f.matched - shown.length} 行未显示）');
      }
    case 'sort':
    case 'top':
      final column = requireString(args, 'column').trim();
      final desc = args['desc'] is bool ? args['desc'] as bool : true;
      final n = operation == 'top' ? limit : 0;
      final sorted = sortTable(t, column: column, desc: desc, limit: n);
      buf.writeln('');
      buf.writeln('按 `$column` ${desc ? '降序' : '升序'}'
          '${n > 0 ? '，前 $n 行' : ''}：');
      buf.writeln('');
      buf.writeln('| ${sorted.columns.join(' | ')} |');
      buf.writeln('|${List.filled(sorted.columns.length, '---').join('|')}|');
      for (final r in sorted.rows) {
        buf.writeln('| ${r.join(' | ')} |');
      }

    default:
      throw TableParseError(
        '不支持的 operation `$operation`（可用：describe / aggregate / group_by / sort / top）。',
      );
  }
  return buf.toString();
}

/// 按契约上限截断过长的输出文本并附加截断提示。
String _cap(String text) => text.length <= ContractTable.maxOutputChars
    ? text
    : '${text.substring(0, ContractTable.maxOutputChars)}\n'
        '……（输出超过 ${ContractTable.maxOutputChars} 字符，已截断）';

/// 从能力执行结果元数据中提取字节数组。
List<int>? _bytesOf(CapabilityResult r) {
  if (r is! CapabilitySuccess) return null;
  final raw = r.metadata?['bytes'];
  if (raw is List) return [for (final b in raw) if (b is int) b];
  return null;
}
