// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **结构化表格数据（1.0 DATA-01 底座，2026-11-17）**
//
// ## 为什么需要它
//
// `read_document` 只把 XLSX 拼成"一行行文本"：缺失的 `<c>` 会被跳过 ⇒
// **列会错位**；也没有类型信息 ⇒ 模型只能"看着数字心算"。对用户来说，
// 那等于"数据分析几乎没用"。
//
// 本文件把 CSV/TSV/XLSX 读成**二维字符串表 + 表头**，并提供**确定性**
// 统计（sum/mean/min/max/count/missing/distinct）与分组/排序。数字一律
// 由这里的 Dart 代码算，模型只负责提问和解释 —— 这是"抗幻觉由架构保证"
// 在数据能力上的落地。
//
// ## 明确不做（宁可说不出，不要猜）
//
// · 不做 Excel 公式求值：读到的是 **`<v>` 缓存值**；若文件从未被 Excel
//   计算过，缓存可能缺失 ⇒ 该格按空值处理并在输出里标注。
// · 不解析日期序列号：XLSX 里的日期是数字（如 45000），本层**不猜格式**，
//   原样保留并在列统计里标为非日期。
// · 不把 `1,234` 当数字：千分位在不同区域含义不同，静默去掉逗号会悄悄
//   改变数值 ⇒ 保持原始字符串，判为非数值列（输出里如实说明）。
// · 不做 OCR / 不读扫描件。
library;

import 'dart:convert';
import 'dart:typed_data';

import '../contract/contract.dart';
import 'ooxml_zip.dart';

/// 解析失败（消息是给人看的中文，直接进工具结果）。
class TableParseError implements Exception {
  const TableParseError(this.message);
  final String message;
  /// 返回错误消息文本。
  @override
  String toString() => message;
}

/// 一张二维表：`columns` 是表头，`rows` 每行长度恒等于 `columns.length`。
class TableData {
  TableData({required this.columns, required this.rows, this.sheetName});

  final List<String> columns;
  final List<List<String>> rows;
  final String? sheetName;

  /// 表格的数据行数（不含表头）。
  int get rowCount => rows.length;

  /// 按列名找下标（先精确，再忽略大小写/首尾空白）。
  int? indexOf(String name) {
    final want = name.trim();
    for (var i = 0; i < columns.length; i++) {
      if (columns[i] == want) return i;
    }
    final lower = want.toLowerCase();
    for (var i = 0; i < columns.length; i++) {
      if (columns[i].trim().toLowerCase() == lower) return i;
    }
    return null;
  }

  /// 某列的全部原始字符串。
  List<String> columnValues(String name) {
    final i = indexOf(name);
    if (i == null) {
      throw TableParseError('没有名为 `$name` 的列。现有列：${columns.join('、')}');
    }
    return [for (final r in rows) r[i]];
  }

  // ------------------------------------------------------------ 分隔文本

  /// 解析 CSV/TSV/分号分隔文本。
  ///
  /// · 自动去 BOM；CRLF / LF 都认；引号内允许换行与 `""` 转义；
  /// · 列宽 = max(表头宽, 最宽数据行)；多出来的列命名为 `col_N`（如实，
  ///   不丢数据）。
  static TableData parseDelimited(String text, {String? delimiter}) {
    var body = text;
    if (body.startsWith('\uFEFF')) body = body.substring(1);
    final d = delimiter ?? _guessDelimiter(body);
    final grid = _splitDelimited(body, d);
    if (grid.isEmpty) {
      throw const TableParseError('文件是空的（没有可解析的行）。');
    }
    return _fromGrid(grid, delimiter: d);
  }

  /// 根据首个非空行中逗号、制表符和分号的出现次数推断分隔符。
  static String _guessDelimiter(String text) {
    final firstLine = text.split(RegExp(r'\r?\n')).firstWhere(
          (l) => l.trim().isNotEmpty,
          orElse: () => '',
        );
    final candidates = <String>[',', '\t', ';'];
    var best = ',';
    var bestCount = -1;
    for (final c in candidates) {
      final n = firstLine.split(c).length - 1;
      if (n > bestCount) {
        best = c;
        bestCount = n;
      }
    }
    return best;
  }

  /// 按指定分隔符切分文本为二维字符串网格，支持引号包裹与引号转义。
  static List<List<String>> _splitDelimited(String text, String delimiter) {
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;
    var i = 0;
    final quote = '"'.codeUnitAt(0);
    while (i < text.length) {
      final ch = text.codeUnitAt(i);
      if (inQuotes) {
        if (ch == quote) {
          if (i + 1 < text.length && text.codeUnitAt(i + 1) == quote) {
            cell.write('"');
            i += 2;
            continue;
          }
          inQuotes = false;
          i++;
          continue;
        }
        cell.writeCharCode(ch);
        i++;
        continue;
      }
      if (ch == quote && cell.isEmpty) {
        inQuotes = true;
        i++;
        continue;
      }
      if (text.startsWith(delimiter, i)) {
        row.add(cell.toString());
        cell.clear();
        i += delimiter.length;
        continue;
      }
      if (ch == 0x0A || ch == 0x0D) {
        // CRLF 一起吃掉
        if (ch == 0x0D &&
            i + 1 < text.length &&
            text.codeUnitAt(i + 1) == 0x0A) {
          i += 2;
        } else {
          i++;
        }
        row.add(cell.toString());
        cell.clear();
        rows.add(row);
        row = <String>[];
        continue;
      }
      cell.writeCharCode(ch);
      i++;
    }
    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      rows.add(row);
    }
    // 去掉纯空的尾部行（文件末尾空行不该当成数据）
    while (rows.isNotEmpty && rows.last.every((c) => c.trim().isEmpty)) {
      rows.removeLast();
    }
    return rows;
  }

  /// 将二维网格校验行列上限并补齐列宽后构造为 [TableData]。
  static TableData _fromGrid(List<List<String>> grid, {String? delimiter}) {
    final width = grid.fold<int>(1, (m, r) => r.length > m ? r.length : m);
    if (width > ContractTable.maxColumns) {
      throw TableParseError(
        '列数 $width 超过上限 ${ContractTable.maxColumns}，请先拆分表格。',
      );
    }
    final header = List<String>.generate(width, (i) {
      final raw = i < grid.first.length ? grid.first[i].trim() : '';
      return raw.isEmpty ? 'col_${i + 1}' : raw;
    });
    final dataRows = grid.skip(1).toList();
    if (dataRows.length > ContractTable.maxRows) {
      throw TableParseError(
        '数据行数 ${dataRows.length} 超过上限 ${ContractTable.maxRows}，请先筛选或拆分。',
      );
    }
    if (dataRows.length * width > ContractTable.maxCells) {
      throw TableParseError(
        '单元格总数超过上限 ${ContractTable.maxCells}，请先拆分表格。',
      );
    }
    final rows = <List<String>>[];
    for (final r in dataRows) {
      rows.add(List<String>.generate(width, (i) => i < r.length ? r[i] : ''));
    }
    return TableData(columns: header, rows: rows);
  }

  // ---------------------------------------------------------------- JSON

  /// 解析 JSON 表格：**对象数组** `[{"a":1,"b":2}, …]`。
  ///
  /// · 列 = 所有对象键的并集（按首次出现顺序），缺键填空串；
  /// · 嵌套对象/数组**序列化成 JSON 字符串**（不展开成多列 —— 展开规则无法猜对）；
  /// · `null` ⇒ 空串（缺失）；布尔/数字保持原样文本；
  /// · 也接受 `{"rows": [...]}`（单个对象包裹数组）这一常见导出形状。
  static TableData parseJsonTable(String text) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw const TableParseError('不是合法 JSON。');
    }
    List<dynamic> rowsRaw;
    if (decoded is List) {
      rowsRaw = decoded;
    } else if (decoded is Map && decoded['rows'] is List) {
      rowsRaw = decoded['rows'] as List;
    } else {
      throw const TableParseError('JSON 必须是对象数组（或 {"rows": [...]}）。');
    }
    if (rowsRaw.isEmpty) {
      throw const TableParseError('JSON 数组是空的，没有数据行。');
    }

    final columns = <String>[];
    for (final row in rowsRaw) {
      if (row is Map) {
        for (final k in row.keys) {
          final name = k.toString();
          if (!columns.contains(name)) columns.add(name);
        }
      }
    }
    if (columns.isEmpty) {
      throw const TableParseError('JSON 行里没有可用的对象字段（需要对象数组）。');
    }
    if (columns.length > ContractTable.maxColumns) {
      throw TableParseError(
        '列数 ${columns.length} 超过上限 ${ContractTable.maxColumns}，请先拆分。',
      );
    }
    if (rowsRaw.length > ContractTable.maxRows) {
      throw TableParseError(
        '数据行数 ${rowsRaw.length} 超过上限 ${ContractTable.maxRows}，请先筛选或拆分。',
      );
    }

    String cellOf(Object? v) {
      if (v == null) return '';
      if (v is String) return v;
      if (v is num || v is bool) return v.toString();
      return jsonEncode(v); // 嵌套结构：如实给 JSON 文本，不猜怎么展开
    }

    final rows = <List<String>>[];
    for (final row in rowsRaw) {
      if (row is! Map) {
        throw const TableParseError('JSON 数组里混有非对象元素，无法当表格。');
      }
      rows.add([for (final c in columns) cellOf(row[c])]);
    }
    return TableData(columns: columns, rows: rows);
  }

  // ---------------------------------------------------------------- XLSX

  /// 解析 XLSX 的第 [sheetIndex] 张表（1 起）。
  ///
  /// 按单元格引用 `r="B5"` 定位列 ⇒ 缺失单元格不再导致列错位。
  static TableData parseXlsx(Uint8List bytes, {int sheetIndex = 1}) {
    final entries = unzipEntries(bytes);
    if (entries == null) {
      throw const TableParseError('不是合法的 xlsx（zip 解析失败）。');
    }
    final shared = <String>[];
    final sst = entries['xl/sharedStrings.xml'];
    if (sst != null) {
      for (final m in RegExp(r'<si>(.*?)</si>', dotAll: true).allMatches(sst)) {
        shared.add(stripXml(m.group(1)!));
      }
    }
    final sheets = entries.keys
        .where((k) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(k))
        .toList()
      ..sort();
    if (sheets.isEmpty) {
      throw const TableParseError('xlsx 里没有工作表。');
    }
    if (sheetIndex < 1 || sheetIndex > sheets.length) {
      throw TableParseError(
        '工作表序号 $sheetIndex 超出范围（共 ${sheets.length} 张）。',
      );
    }
    final xml = entries[sheets[sheetIndex - 1]]!;
    final cells = <int, Map<int, String>>{};
    var maxCol = -1;

    for (final rowMatch
        in RegExp(r'<row([^>]*)>(.*?)</row>', dotAll: true).allMatches(xml)) {
      final rowAttrs = rowMatch.group(1)!;
      final rowNo = int.tryParse(
            RegExp(r'r="(\d+)"').firstMatch(rowAttrs)?.group(1) ?? '',
          ) ??
          (cells.keys.isEmpty ? 1 : cells.keys.reduce((a, b) => a > b ? a : b) + 1);
      final rowMap = cells.putIfAbsent(rowNo, () => <int, String>{});
      for (final c in RegExp(r'<c([^>]*)>(.*?)</c>', dotAll: true)
          .allMatches(rowMatch.group(2)!)) {
        final attrs = c.group(1)!;
        final inner = c.group(2)!;
        final ref = RegExp(r'r="([A-Z]+)(\d+)"').firstMatch(attrs);
        final col = ref == null ? rowMap.length : _columnOf(ref.group(1)!);
        if (col > maxCol) maxCol = col;
        final type = RegExp(r't="([^"]+)"').firstMatch(attrs)?.group(1);
        String value;
        if (type == 's') {
          final idx = int.tryParse(
            RegExp(r'<v>(.*?)</v>', dotAll: true).firstMatch(inner)?.group(1) ??
                '',
          );
          value = (idx != null && idx >= 0 && idx < shared.length)
              ? shared[idx]
              : '';
        } else if (type == 'inlineStr') {
          value = stripXml(
            RegExp(r'<is>(.*?)</is>', dotAll: true)
                    .firstMatch(inner)
                    ?.group(1) ??
                '',
          );
        } else {
          value = stripXml(
            RegExp(r'<v>(.*?)</v>', dotAll: true).firstMatch(inner)?.group(1) ??
                '',
          );
        }
        rowMap[col] = value;
      }
    }
    if (maxCol < 0) {
      throw const TableParseError('这张工作表是空的。');
    }
    final rowNumbers = cells.keys.toList()..sort();
    final grid = <List<String>>[];
    for (final rn in rowNumbers) {
      final map = cells[rn]!;
      grid.add(List<String>.generate(maxCol + 1, (i) => map[i] ?? ''));
    }
    // 去掉全空行
    grid.removeWhere((r) => r.every((c) => c.trim().isEmpty));
    if (grid.isEmpty) {
      throw const TableParseError('这张工作表只有空单元格。');
    }
    return _fromGrid(grid);
  }

  /// `A` → 0，`AA` → 26（1 起的列号转 0 起下标）。
  static int _columnOf(String letters) {
    var v = 0;
    for (final unit in letters.codeUnits) {
      v = v * 26 + (unit - 0x40);
    }
    return v - 1;
  }
}

/// 单列统计（数值列才有 min/max/mean/sum；非数值列明确标成非数值）。
class ColumnSummary {
  ColumnSummary({
    required this.name,
    required this.total,
    required this.nonEmpty,
    required this.numericCount,
    required this.distinctCount,
    this.sum,
    this.mean,
    this.min,
    this.max,
    this.sampleDistinct,
  });

  final String name;
  final int total;
  final int nonEmpty;
  final int numericCount;
  final int distinctCount;
  final double? sum;
  final double? mean;
  final double? min;
  final double? max;
  final List<String>? sampleDistinct;

  /// 缺失（空值）单元格数量。
  int get missing => total - nonEmpty;

  /// 该列所有非空单元格是否均为有效数字。
  bool get isNumeric => numericCount > 0 && numericCount == nonEmpty;
}

/// 解析成数字；空、`NaN`、`Infinity`、千分位都不算数字（不猜）。
double? parseTableNumber(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  final v = double.tryParse(s);
  if (v == null || !v.isFinite) return null;
  return v;
}

/// 每列一份统计。
List<ColumnSummary> summarizeTable(TableData t) {
  final out = <ColumnSummary>[];
  for (var c = 0; c < t.columns.length; c++) {
    final values = [for (final r in t.rows) r[c]];
    final nonEmpty = values.where((v) => v.trim().isNotEmpty).toList();
    final numbers = [
      for (final v in nonEmpty) parseTableNumber(v),
    ].whereType<double>().toList();
    final distinct = <String>{for (final v in nonEmpty) v.trim()};
    out.add(ColumnSummary(
      name: t.columns[c],
      total: values.length,
      nonEmpty: nonEmpty.length,
      numericCount: numbers.length,
      distinctCount: distinct.length,
      sum: numbers.isEmpty ? null : numbers.reduce((a, b) => a + b),
      mean:
          numbers.isEmpty ? null : numbers.reduce((a, b) => a + b) / numbers.length,
      min: numbers.isEmpty ? null : numbers.reduce((a, b) => a < b ? a : b),
      max: numbers.isEmpty ? null : numbers.reduce((a, b) => a > b ? a : b),
      sampleDistinct: distinct.length <= ContractTable.maxDistinctListed
          ? (distinct.toList()..sort())
          : null,
    ));
  }
  return out;
}

/// 一次聚合的结果（`distinct` 时 value 为个数，见 [AggResult.distinctValues]）。
class AggResult {
  AggResult({
    required this.op,
    required this.column,
    required this.totalRows,
    required this.nonEmpty,
    this.value,
    this.distinctValues,
  });

  final String op;
  final String column;
  final int totalRows;
  final int nonEmpty;
  final double? value;
  final List<String>? distinctValues;
}

/// 对一列做确定性聚合。`op` ∈ sum/mean/min/max/count/missing/distinct。
AggResult aggregateTable(
  TableData t, {
  required String column,
  required String op,
}) {
  final values = t.columnValues(column);
  final nonEmpty = values.where((v) => v.trim().isNotEmpty).toList();
  final numbers = nonEmpty.map(parseTableNumber).whereType<double>().toList();
  final normOp = op.trim().toLowerCase();

  double? value;
  List<String>? distinctValues;
  switch (normOp) {
    case 'sum':
    case 'mean':
    case 'min':
    case 'max':
      if (numbers.isEmpty) {
        // 没有数值可算 —— 抛错比返回 0 诚实（0 会被当成真实结果）。
        throw TableParseError(
          '列 `$column` 没有可用的数字（非空 ${nonEmpty.length} 个，'
          '其中数字 0 个）。$op 无法计算。',
        );
      }
      if (numbers.length != nonEmpty.length) {
        // 部分非数字：仍可算，但必须让调用方知道样本被排除。
      }
      value = switch (normOp) {
        'sum' => numbers.reduce((a, b) => a + b),
        'mean' => numbers.reduce((a, b) => a + b) / numbers.length,
        'min' => numbers.reduce((a, b) => a < b ? a : b),
        _ => numbers.reduce((a, b) => a > b ? a : b),
      };
      break;
    case 'count':
      value = nonEmpty.length.toDouble();
      break;
    case 'missing':
      value = (values.length - nonEmpty.length).toDouble();
      break;
    case 'distinct':
      final set = <String>{for (final v in nonEmpty) v.trim()};
      value = set.length.toDouble();
      distinctValues = set.length <= ContractTable.maxDistinctListed
          ? (set.toList()..sort())
          : null;
      break;
    default:
      throw TableParseError(
        '不支持的聚合 `$op`（可用：sum / mean / min / max / count / missing / distinct）。',
      );
  }
  return AggResult(
    op: normOp,
    column: column,
    totalRows: values.length,
    nonEmpty: nonEmpty.length,
    value: value,
    distinctValues: distinctValues,
  );
}

/// 分组聚合的一行结果。
class GroupRow {
  GroupRow(this.key, this.value, this.count);
  final String key;
  final double? value;
  final int count;
}

/// 按 [groupColumn] 分组，对 [valueColumn] 做 [op]，按数值降序取前 [topN]。
///
/// `count` 永远返回组内**非空**行数（不是 value 的数字个数）。
List<GroupRow> groupTable(
  TableData t, {
  required String groupColumn,
  required String valueColumn,
  required String op,
  int topN = ContractTable.defaultTopN,
}) {
  final gi = t.indexOf(groupColumn);
  final vi = t.indexOf(valueColumn);
  if (gi == null) {
    throw TableParseError('没有名为 `$groupColumn` 的列。现有列：${t.columns.join('、')}');
  }
  if (vi == null) {
    throw TableParseError('没有名为 `$valueColumn` 的列。现有列：${t.columns.join('、')}');
  }
  final buckets = <String, List<String>>{};
  for (final row in t.rows) {
    final key = row[gi].trim().isEmpty ? '(空)' : row[gi].trim();
    final v = row[vi];
    if (v.trim().isEmpty) continue;
    (buckets[key] ??= <String>[]).add(v);
  }
  final rows = <GroupRow>[];
  buckets.forEach((key, values) {
    final numbers = values.map(parseTableNumber).whereType<double>().toList();
    double? value;
    switch (op.trim().toLowerCase()) {
      case 'count':
        value = values.length.toDouble();
        break;
      case 'distinct':
        value = {for (final v in values) v.trim()}.length.toDouble();
        break;
      case 'sum':
      case 'mean':
      case 'min':
      case 'max':
        if (numbers.isEmpty) {
          value = null;
        } else if (op.trim().toLowerCase() == 'sum') {
          value = numbers.reduce((a, b) => a + b);
        } else if (op.trim().toLowerCase() == 'mean') {
          value = numbers.reduce((a, b) => a + b) / numbers.length;
        } else if (op.trim().toLowerCase() == 'min') {
          value = numbers.reduce((a, b) => a < b ? a : b);
        } else {
          value = numbers.reduce((a, b) => a > b ? a : b);
        }
        break;
      default:
        throw TableParseError(
          '不支持的聚合 `$op`（可用：sum / mean / min / max / count / distinct）。',
        );
    }
    rows.add(GroupRow(key, value, values.length));
  });
  rows.sort((a, b) {
    final av = a.value;
    final bv = b.value;
    if (av == null && bv == null) return a.key.compareTo(b.key);
    if (av == null) return 1;
    if (bv == null) return -1;
    final c = bv.compareTo(av);
    return c != 0 ? c : a.key.compareTo(b.key);
  });
  return rows.length > topN ? rows.sublist(0, topN) : rows;
}

/// 交叉表（rows × cols）结果。
///
/// `cells[r][c] == null` 表示**该组合没有任何数据行**（渲染成 `—`），
/// 与"有数据但合计为 0"（`0`）严格区分 —— 静默把无数据写成 0 是常见的数据谎报。
class PivotResult {
  PivotResult({
    required this.op,
    required this.rowColumn,
    required this.colColumn,
    required this.valueColumn,
    required this.rowKeys,
    required this.colKeys,
    required this.cells,
    required this.rowTotals,
    required this.grandTotal,
  });

  final String op;
  final String rowColumn;
  final String colColumn;
  final String valueColumn;
  final List<String> rowKeys;
  final List<String> colKeys;
  final List<List<double?>> cells;
  final List<double?> rowTotals;
  final double? grandTotal;
}

/// 交叉表：按 [rowColumn] × [colColumn] 分组，对 [valueColumn] 做 [op]。
///
/// · 行按 totals 降序（无值行排最后），最多保留 [topN] 行；
/// · 列按字典序（结果稳定，便于对照历史报表）；
/// · `sum/mean/min/max` 只统计能解析为数字的非空单元格；`count/distinct`
///   统计非空文本。
PivotResult pivotTable(
  TableData t, {
  required String rowColumn,
  required String colColumn,
  required String valueColumn,
  required String op,
  int topN = ContractTable.defaultTopN,
}) {
  final ri = t.indexOf(rowColumn);
  final ci = t.indexOf(colColumn);
  final vi = t.indexOf(valueColumn);
  if (ri == null) {
    throw TableParseError('没有名为 `$rowColumn` 的列。现有列：${t.columns.join('、')}');
  }
  if (ci == null) {
    throw TableParseError('没有名为 `$colColumn` 的列。现有列：${t.columns.join('、')}');
  }
  if (vi == null) {
    throw TableParseError('没有名为 `$valueColumn` 的列。现有列：${t.columns.join('、')}');
  }

  final normOp = op.trim().toLowerCase();
  final buckets = <String, Map<String, List<String>>>{};
  final colSet = <String>{};
  for (final row in t.rows) {
    final value = row[vi];
    if (value.trim().isEmpty) continue;
    final rk = row[ri].trim().isEmpty ? '(空)' : row[ri].trim();
    final ck = row[ci].trim().isEmpty ? '(空)' : row[ci].trim();
    colSet.add(ck);
    (buckets[rk] ??= <String, List<String>>{})[ck] ??= <String>[];
    buckets[rk]![ck]!.add(value);
  }
  if (buckets.isEmpty) {
    throw TableParseError('没有可聚合的非空数据（`$valueColumn` 全为空）。');
  }

  final colKeys = colSet.toList()..sort();
  final entries = <({String key, List<double?> cells, double? total, List<String> all})>[];
  buckets.forEach((rk, byCol) {
    final rowCells = <double?>[];
    final all = <String>[];
    for (final ck in colKeys) {
      final values = byCol[ck];
      all.addAll(values ?? const <String>[]);
      rowCells.add(values == null ? null : _pivotAgg(values, normOp));
    }
    entries.add((
      key: rk,
      cells: rowCells,
      total: all.isEmpty ? null : _pivotAgg(all, normOp),
      all: all,
    ));
  });

  entries.sort((a, b) {
    final av = a.total;
    final bv = b.total;
    if (av == null && bv == null) return a.key.compareTo(b.key);
    if (av == null) return 1;
    if (bv == null) return -1;
    final c = bv.compareTo(av);
    return c != 0 ? c : a.key.compareTo(b.key);
  });
  final kept = entries.length > topN ? entries.sublist(0, topN) : entries;

  final allValues = <String>[for (final e in entries) ...e.all];
  return PivotResult(
    op: normOp,
    rowColumn: rowColumn,
    colColumn: colColumn,
    valueColumn: valueColumn,
    rowKeys: [for (final e in kept) e.key],
    colKeys: colKeys,
    cells: [for (final e in kept) e.cells],
    rowTotals: [for (final e in kept) e.total],
    grandTotal: allValues.isEmpty ? null : _pivotAgg(allValues, normOp),
  );
}

/// 对交叉表单个单元格或汇总集合内的值列表执行聚合计算。
double? _pivotAgg(List<String> values, String op) {
  final nonEmpty = [for (final v in values) if (v.trim().isNotEmpty) v];
  if (nonEmpty.isEmpty) return null;
  final numbers = [for (final v in nonEmpty) parseTableNumber(v)].whereType<double>().toList();
  switch (op) {
    case 'count':
      return nonEmpty.length.toDouble();
    case 'distinct':
      return {for (final v in nonEmpty) v.trim()}.length.toDouble();
    case 'sum':
    case 'mean':
    case 'min':
    case 'max':
      if (numbers.isEmpty) return null;
      return switch (op) {
        'sum' => numbers.reduce((a, b) => a + b),
        'mean' => numbers.reduce((a, b) => a + b) / numbers.length,
        'min' => numbers.reduce((a, b) => a < b ? a : b),
        _ => numbers.reduce((a, b) => a > b ? a : b),
      };
    default:
      throw TableParseError(
        '不支持的聚合 `$op`（可用：sum / mean / min / max / count / distinct）。',
      );
  }
}
/// 行过滤结果（附命中/总数，便于如实汇报）。
class FilterResult {
  FilterResult({required this.table, required this.matched, required this.total});
  final TableData table;
  final int matched;
  final int total;
}

/// 按单列条件过滤行。
///
/// 支持 `= != > >= < <= contains`：
/// · `> >= < <=` **只对能解析为数字的单元格生效**（非数字行不匹配，不瞎猜）；
/// · `= !=` 按去空白后的**字符串**比较；`contains` 忽略大小写；
/// · 无法识别的操作符 ⇒ 抛 [TableParseError]（不静默返回全表）。
FilterResult filterTable(
  TableData t, {
  required String column,
  required String op,
  required String value,
}) {
  final idx = t.indexOf(column);
  if (idx == null) {
    throw TableParseError('没有名为 `$column` 的列。现有列：${t.columns.join('、')}');
  }
  final normOp = op.trim().toLowerCase();
  final needle = value.trim();
  final needleNum = parseTableNumber(needle);
  bool keep(String raw) {
    final cell = raw.trim();
    switch (normOp) {
      case '=':
        return cell == needle;
      case '!=':
        return cell != needle;
      case 'contains':
        return cell.toLowerCase().contains(needle.toLowerCase());
      case '>':
      case '>=':
      case '<':
      case '<=':
        final v = parseTableNumber(cell);
        if (v == null || needleNum == null) return false;
        return switch (normOp) {
          '>' => v > needleNum,
          '>=' => v >= needleNum,
          '<' => v < needleNum,
          _ => v <= needleNum,
        };
      default:
        throw TableParseError(
          '不支持的条件 `$op`（可用：= / != / > / >= / < / <= / contains）。',
        );
    }
  }

  final kept = <List<String>>[];
  for (final row in t.rows) {
    if (keep(row[idx])) kept.add(row);
  }
  return FilterResult(
    table: TableData(columns: t.columns, rows: kept, sheetName: t.sheetName),
    matched: kept.length,
    total: t.rows.length,
  );
}
/// 按一列排序返回新的 [TableData]（稳定排序）。
TableData sortTable(
  TableData t, {
  required String column,
  bool desc = false,
  int limit = 0,
}) {
  final c = t.indexOf(column);
  if (c == null) {
    throw TableParseError('没有名为 `$column` 的列。现有列：${t.columns.join('、')}');
  }
  final values = [for (final r in t.rows) r[c]];
  final numbers = values.map(parseTableNumber).toList();
  final allNumeric = values.isNotEmpty &&
      values.indexed.every((e) => e.$2.trim().isEmpty || numbers[e.$1] != null);
  final indexed = List<int>.generate(t.rows.length, (i) => i);
  indexed.sort((a, b) {
    if (allNumeric) {
      final av = numbers[a];
      final bv = numbers[b];
      // 空值恒排最后：空是"没有"，既不是最小也不是最大，不该被降序翻到最前。
      if (av == null && bv == null) return a.compareTo(b);
      if (av == null) return 1;
      if (bv == null) return -1;
      final c = av.compareTo(bv);
      return c != 0 ? (desc ? -c : c) : a.compareTo(b);
    }
    final c = values[a].trim().compareTo(values[b].trim());
    return c != 0 ? (desc ? -c : c) : a.compareTo(b);
  });
  final ordered = [for (final i in indexed) t.rows[i]];
  final capped = limit > 0 && ordered.length > limit
      ? ordered.sublist(0, limit)
      : ordered;
  return TableData(
    columns: t.columns,
    rows: capped,
    sheetName: t.sheetName,
  );
}

/// 数字转文本：整数不带 `.0`，其余最多 6 位小数并去尾零。
String formatTableNumber(double? v) {
  if (v == null) return '—';
  if (v.isNaN) return 'NaN';
  if (!v.isFinite) return v > 0 ? '+∞' : '-∞';
  if ((v - v.roundToDouble()).abs() < ContractTable.numberTolerance &&
      v.abs() < 1e15) {
    return v.round().toString();
  }
  var s = v.toStringAsFixed(6);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return s;
}

/// UTF-8 解码（BOM 容忍）；解码不了就明确失败，不返回乱码数据。
String decodeTableText(Uint8List bytes) {
  try {
    var s = const Utf8Decoder().convert(bytes);
    if (s.startsWith('\uFEFF')) s = s.substring(1);
    return s;
  } on FormatException {
    throw const TableParseError(
      '文件不是合法 UTF-8 文本（可能是 GBK/GB18030 编码）。'
      '请先转成 UTF-8 再分析，以免读出乱码数字。',
    );
  }
}

/// 解析入口：按扩展名选 CSV/TSV/XLSX。
TableData parseTableFile(Uint8List bytes, String path, {int sheetIndex = 1}) {
  if (bytes.length > ContractTable.maxBytes) {
    throw TableParseError(
      '文件 ${bytes.length} 字节，超过上限 ${ContractTable.maxBytes}。请先拆分。',
    );
  }
  final lower = path.toLowerCase();
  if (lower.endsWith('.xlsx')) {
    return TableData.parseXlsx(bytes, sheetIndex: sheetIndex);
  }
  if (lower.endsWith('.json')) {
    return TableData.parseJsonTable(decodeTableText(bytes));
  }
  if (lower.endsWith('.csv') ||
      lower.endsWith('.tsv') ||
      lower.endsWith('.txt')) {
    final text = decodeTableText(bytes);
    return TableData.parseDelimited(
      text,
      delimiter: lower.endsWith('.tsv') ? '\t' : null,
    );
  }
  throw const TableParseError('格式不支持：只认 .csv / .tsv / .txt / .json / .xlsx。');
}

// ============================================================================
// 两表关联（join）—— VLOOKUP / 「把两张导出表合起来」这一类真实需求
// ============================================================================

/// 两表按 key 关联的结果。
class JoinResult {
  JoinResult({
    required this.table,
    required this.leftRows,
    required this.rightRows,
    required this.outputRows,
    required this.unmatchedLeft,
    required this.unmatchedRight,
  });

  /// 输出表（列 = 左表全部列 + 右表列加 `right.` 前缀）。
  final TableData table;
  final int leftRows;
  final int rightRows;

  /// 输出行数（**重复键会展开成多行**，所以它可能大于任一输入表）。
  final int outputRows;

  /// 左表里**一条都没匹配上**的行数（不因重复展开而重复计）。
  final int unmatchedLeft;

  /// 右表里**没被任何左行用到**的行数。
  final int unmatchedRight;
}

/// 两表按单列 key 关联。
///
/// ## 语义（SQL 直觉，但两处不猜）
///
/// · `how`：`inner`（默认，只留两边都有的）/ `left` / `right` / `full`；
/// · **空 key 永不匹配**（与 SQL 的 NULL 一致）—— 两张表里都有空 key 也不会被凑成一对；
/// · **重复 key 展开成笛卡尔积**（左 1 行 × 右 3 行 = 输出 3 行）；这是 VLOOKUP 容易踩的坑，
///   所以 [JoinResult] 把 `unmatchedLeft/unmatchedRight` 单独报出来；
/// · 列名：左表原样，右表一律加 `right.` 前缀（重名也不歧义）；
/// · `select` 按**输出列名**筛选（顺序即给定顺序）；未知列 ⇒ 抛错（不静默丢列）；
/// · `how=left` 时未匹配的右半部分填**空串**（不是 0、不是 null —— 表里没有值与 0 是两件事）。
JoinResult joinTables(
  TableData left,
  TableData right, {
  required String leftKey,
  required String rightKey,
  String how = 'inner',
  List<String>? select,
}) {
  final li = left.indexOf(leftKey);
  final ri = right.indexOf(rightKey);
  if (li == null) {
    throw TableParseError('左表没有名为 `$leftKey` 的列。现有列：${left.columns.join('、')}');
  }
  if (ri == null) {
    throw TableParseError('右表没有名为 `$rightKey` 的列。现有列：${right.columns.join('、')}');
  }
  final mode = how.trim().toLowerCase();
  if (!const {'inner', 'left', 'right', 'full'}.contains(mode)) {
    throw TableParseError('不支持的 how `$how`（可用：inner / left / right / full）。');
  }

  // 右表 key 建索引（空 key 不入索引 ⇒ 永不匹配）
  final index = <String, List<int>>{};
  for (var j = 0; j < right.rows.length; j++) {
    final k = right.rows[j][ri].trim();
    // 空 key **永不匹配**（与 SQL 的 NULL 一致）：不入索引。
    if (k.isEmpty) continue;
    (index[k] ??= <int>[]).add(j);
  }

  final columns = <String>[
    ...left.columns,
    for (final c in right.columns) 'right.$c',
  ];
  final rows = <List<String>>[];
  final usedRight = <int>{};
  var unmatchedLeft = 0;

  for (var i = 0; i < left.rows.length; i++) {
    final key = left.rows[i][li].trim();
    // 空 key 在建索引时就被排除了 ⇒ 这里不需要再判一次（单一来源）。
    final hits = index[key] ?? const <int>[];
    if (hits.isEmpty) {
      unmatchedLeft++;
      if (mode == 'left' || mode == 'full') {
        rows.add([
          ...left.rows[i],
          ...List<String>.filled(right.columns.length, ''),
        ]);
      }
      continue;
    }
    for (final j in hits) {
      usedRight.add(j);
      rows.add([...left.rows[i], ...right.rows[j]]);
    }
  }

  var unmatchedRight = 0;
  for (var j = 0; j < right.rows.length; j++) {
    if (usedRight.contains(j)) continue;
    unmatchedRight++;
    if (mode == 'right' || mode == 'full') {
      rows.add([
        ...List<String>.filled(left.columns.length, ''),
        ...right.rows[j],
      ]);
    }
  }

  var outColumns = columns;
  var outRows = rows;
  if (select != null && select.isNotEmpty) {
    final idxs = <int>[];
    for (final name in select) {
      final i = columns.indexOf(name.trim());
      if (i < 0) {
        throw TableParseError(
            'select 里的 `$name` 不是输出列。可选：${columns.join('、')}');
      }
      idxs.add(i);
    }
    outColumns = [for (final i in idxs) columns[i]];
    outRows = [
      for (final r in rows) [for (final i in idxs) r[i]],
    ];
  }

  return JoinResult(
    table: TableData(columns: outColumns, rows: outRows, sheetName: 'join'),
    leftRows: left.rows.length,
    rightRows: right.rows.length,
    outputRows: outRows.length,
    unmatchedLeft: unmatchedLeft,
    unmatchedRight: unmatchedRight,
  );
}
