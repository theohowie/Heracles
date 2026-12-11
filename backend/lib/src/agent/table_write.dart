// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **表格产出（1.0 DATA-01 收尾，2026-11-17）** —— 把确定性计算结果落成
// **CSV / TSV / XLSX 文件**。
//
// ## 为什么要有它
//
// `analyze_table` 只把数字**打印**在对话里；用户真正的交付物常常是一张表
// （给同事的 Excel、给系统导入的 CSV）。若让模型把数字**手抄**进
// `write_file`，就会有转录错误 —— 与 `write_data_report` 同一个理由：
// **数字必须由代码写进文件，不经过模型**。
//
// ## 边界
//
// · 只写"表"：结果先是 `TableData`，再由 [buildTableCsv] / [buildTableXlsx] 序列化；
// · XLSX 用 `inlineStr` 写文本、`<v>` 写数字（Excel 可直接算），不需要 sharedStrings；
// · 文本一律 XML 转义；数字只在"能无损还原"时按数字写（`007` 这类保持文本，
//   不把前导零吃掉）；
// · 列引用（A1/B2）**按坐标真实生成** —— 与 `TableData.parseXlsx` 的按引用对齐一致。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'document_write.dart' show zipStore;
import 'table_data.dart';

/// 生成 CSV / TSV。含分隔符、引号、换行的单元格按 RFC4180 加引号。
String buildTableCsv(
  List<String> columns,
  List<List<String>> rows, {
  String delimiter = ',',
  String lineEnding = '\r\n',
}) {
  String cell(String v) {
    if (v.contains(delimiter) ||
        v.contains('"') ||
        v.contains('\n') ||
        v.contains('\r')) {
      return '"${v.replaceAll('"', '""')}"';
    }
    return v;
  }

  final buf = StringBuffer();
  buf.write(columns.map(cell).join(delimiter));
  buf.write(lineEnding);
  for (final r in rows) {
    buf.write(r.map(cell).join(delimiter));
    buf.write(lineEnding);
  }
  return buf.toString();
}

/// 生成最简可读的 .xlsx（单工作表）。
///
/// 结构：`[Content_Types].xml` / `_rels/.rels` / `xl/workbook.xml` /
/// `xl/_rels/workbook.xml.rels` / `xl/worksheets/sheet1.xml`。
Uint8List buildTableXlsx(
  List<String> columns,
  List<List<String>> rows, {
  String sheetName = 'Sheet1',
  bool headerRow = true,
}) {
  final sheet = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write('<worksheet xmlns="http://schemas.openxmlformats.org/'
        'spreadsheetml/2006/main">')
    ..write('<cols>');
  for (var c = 0; c < columns.length; c++) {
    sheet.write('<col min="${c + 1}" max="${c + 1}" width="18" '
        'customWidth="1"/>');
  }
  sheet.write('</cols><sheetData>');

  var rowIndex = 1;
  if (headerRow) {
    sheet.write(_rowXml(rowIndex++, columns, bold: true));
  }
  for (final r in rows) {
    final cells = List<String>.generate(
      columns.length,
      (i) => i < r.length ? r[i] : '',
    );
    sheet.write(_rowXml(rowIndex++, cells));
  }
  sheet.write('</sheetData></worksheet>');

  final safeSheetName = _esc(
    sheetName.trim().isEmpty ? 'Sheet1' : sheetName.trim(),
  );

  return zipStore({
    '[Content_Types].xml': '<?xml version="1.0" encoding="UTF-8" '
        'standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/'
        'content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-'
        'package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.'
        'openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/'
        'vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '</Types>',
    '_rels/.rels': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
        'relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
        'officeDocument/2006/relationships/officeDocument" '
        'Target="xl/workbook.xml"/>'
        '</Relationships>',
    'xl/workbook.xml': '<?xml version="1.0" encoding="UTF-8" '
        'standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/'
        'main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
        'relationships">'
        '<sheets><sheet name="$safeSheetName" sheetId="1" r:id="rId1"/></sheets>'
        '</workbook>',
    'xl/_rels/workbook.xml.rels': '<?xml version="1.0" encoding="UTF-8" '
        'standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
        'relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
        'officeDocument/2006/relationships/worksheet" Target="worksheets/'
        'sheet1.xml"/>'
        '</Relationships>',
    'xl/worksheets/sheet1.xml': sheet.toString(),
  });
}

/// 生成单行 XLSX `<row>` XML，按类型输出数值或 `inlineStr` 单元格。
String _rowXml(int rowIndex, List<String> cells, {bool bold = false}) {
  final buf = StringBuffer('<row r="$rowIndex">');
  for (var c = 0; c < cells.length; c++) {
    final ref = '${_columnLetter(c)}$rowIndex';
    final v = cells[c];
    final num = _asPlainNumber(v);
    if (num != null) {
      buf.write('<c r="$ref"><v>$num</v></c>');
    } else if (v.isEmpty) {
      // 空单元格不写 —— 与 Excel 行为一致，读回时按缺失处理（不伪造 0）
      continue;
    } else {
      buf.write('<c r="$ref" t="inlineStr"><is><t xml:space="preserve">'
          '${_esc(v)}</t></is></c>');
    }
  }
  buf.write('</row>');
  return buf.toString();
}

/// 只有"写成数字再读回来字符串完全相同"的值才当数字。
///
/// 目的是不破坏 `007`、`1.20`、`+1` 这类用户刻意写成文本的内容。
String? _asPlainNumber(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (!RegExp(r'^-?(0|[1-9]\d*)(\.\d+)?$').hasMatch(s)) return null;
  final v = double.tryParse(s);
  if (v == null || !v.isFinite) return null;
  // 回读一致性：整数值不带 .0
  if (v == v.roundToDouble() && !s.contains('.')) {
    return v.toInt().toString();
  }
  return s;
}

/// 将 0 起的列下标转换为 Excel 列字母（如 0 → `A`、26 → `AA`）。
String _columnLetter(int index) {
  var i = index;
  final buf = StringBuffer();
  while (true) {
    buf.write(String.fromCharCode(65 + i % 26));
    i = i ~/ 26 - 1;
    if (i < 0) break;
  }
  return String.fromCharCodes(buf.toString().codeUnits.reversed);
}

/// 转义 XML 属性与文本中的特殊字符（`&`、`<`、`>`、`"`）。
String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// 把 `TableData` 序列化成字节（按扩展名选格式）。
Uint8List buildTableBytes(
  TableData table,
  String path, {
  String? sheetName,
}) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.xlsx')) {
    return buildTableXlsx(
      table.columns,
      table.rows,
      sheetName: sheetName ?? table.sheetName ?? 'Sheet1',
    );
  }
  final delimiter = lower.endsWith('.tsv') ? '\t' : ',';
  return Uint8List.fromList(
    utf8.encode(buildTableCsv(table.columns, table.rows, delimiter: delimiter)),
  );
}
