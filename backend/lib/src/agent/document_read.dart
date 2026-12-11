// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **文档读取（V0.4 T1-4，2026-11-02）** —— docx / xlsx / pptx / pdf 的文本提取。
//
// ## 为什么手写 zip 解析而不是加依赖
//
// `archive` 包能给 backend 用，但要改 `pubspec.yaml` + `pub get`（联网）。
// 而 OOXML 只是 **zip + xml**，zip 读取（中央目录 + store/deflate）与 XML 文本
// 提取都能用 **Dart 内置**（`dart:io` 的 ZLib 编解码）实现 —— 零依赖、可单测。
//
// ⚠️ **关键坑（2026-11-02 实测确认）**：zip 条目是 **raw deflate**，
// `ZLibDecoder()` 默认期待 **zlib 包装**（带 header）⇒ 必须 `ZLibDecoder(raw: true)`，
// 否则每个 deflate 条目都解不出来（docx/xlsx/pptx 全废）。
//
// ## 不假装原则（与其它工具一致）
//
// | 情况 | 行为 |
// |---|---|
// | 扩展名不认识 / 不是 zip | **明确报"格式不支持"**，不猜 |
// | PDF | 只提**文本层**（`(...) Tj` / `[...] TJ`）；扫描件无文本层 ⇒ 明确说"未实现 OCR" |
// | 文件过大 | 拒绝并给上限（不 OOM） |
// | 提取到 0 字符 | 明确说"没提取到文本"，不返回空成功 |
library;

import 'dart:convert';
import 'ooxml_zip.dart';
import 'table_data.dart';

/// **兼容旧导入**：zip/XML 工具已移到 `ooxml_zip.dart`，这里继续导出，
/// 既有调用方（含 `heracles_backend.dart` 的再导出）不需要改。
export 'ooxml_zip.dart' show unzipEntries, stripXml;
import 'dart:typed_data';

/// 单次读取上限（字节）。超过就拒绝 —— 手机上解析 50MB docx 会 OOM。
const int kDocumentMaxBytes = 20 * 1024 * 1024;

/// 提取结果（成功/失败都明确）。
class DocumentText {
  const DocumentText({
    required this.ok,
    this.text = '',
    this.pages,
    this.tables,
    this.error,
  });

  final bool ok;
  final String text;

  /// PDF 页数（其它格式为 null）。
  final int? pages;

  /// xlsx 表数（其它格式为 null）。
  final int? tables;

  final String? error;
}

/// **读文档**（按扩展名分派；失败给明确原因）。
DocumentText readDocument(Uint8List bytes, String fileName) {
  if (bytes.isEmpty) {
    return const DocumentText(ok: false, error: '文件为空');
  }
  if (bytes.length > kDocumentMaxBytes) {
    return DocumentText(
      ok: false,
      error: '文件过大（${bytes.length} 字节，上限 $kDocumentMaxBytes）——请先拆分',
    );
  }
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.pdf')) return _readPdf(bytes);
  if (lower.endsWith('.docx')) return _readDocx(bytes);
  if (lower.endsWith('.xlsx')) return _readXlsx(bytes);
  if (lower.endsWith('.pptx')) return _readPptx(bytes);
  return const DocumentText(
    ok: false,
    error: '格式不支持（只认 .docx / .xlsx / .pptx / .pdf）',
  );
}

// ============================================================================
// OOXML（docx/xlsx/pptx）
// ============================================================================

/// 解析 docx 压缩包中的正文 XML 并提取纯文本。
DocumentText _readDocx(Uint8List bytes) {
  final entries = unzipEntries(bytes);
  if (entries == null) {
    return const DocumentText(ok: false, error: '不是合法的 docx（zip 解析失败）');
  }
  final doc = entries['word/document.xml'];
  if (doc == null) {
    return const DocumentText(ok: false, error: 'docx 缺少 word/document.xml');
  }
  // 段落分隔：`</w:p>` → 换行；`<w:tab/>` → 制表符
  final xml = doc.replaceAll('<w:tab/>', '\t').replaceAll('</w:p>', '\n');
  final text = stripXml(xml).trim();
  if (text.isEmpty) {
    return const DocumentText(ok: false, error: 'docx 里没有提取到文本');
  }
  return DocumentText(ok: true, text: text);
}

/// 逐表解析 xlsx 工作簿内容并拼接为制表符分隔文本。
DocumentText _readXlsx(Uint8List bytes) {
  final entries = unzipEntries(bytes);
  if (entries == null) {
    return const DocumentText(ok: false, error: '不是合法的 xlsx（zip 解析失败）');
  }
  final sheetCount = entries.keys
      .where((k) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(k))
      .length;
  if (sheetCount == 0) {
    return const DocumentText(ok: false, error: 'xlsx 里没有工作表');
  }

  // ★ 2026-11-17：改用 TableData 的**按引用对齐**解析。
  //   旧实现只把"存在的 <c>"依次塞进一行 ⇒ 中间缺一个单元格，后面所有
  //   列都会左移（用户看到的"数据对不上"就是这么来的）。
  final out = StringBuffer();
  var rendered = 0;
  for (var i = 1; i <= sheetCount; i++) {
    TableData t;
    try {
      t = TableData.parseXlsx(bytes, sheetIndex: i);
    } on TableParseError {
      continue; // 空表跳过：不因一张空表丢掉整本
    }
    rendered++;
    out.writeln('=== 表 $i（${t.rowCount} 行 × ${t.columns.length} 列）===');
    out.writeln(t.columns.join('\t'));
    for (final row in t.rows) {
      out.writeln(row.join('\t'));
    }
  }
  if (rendered == 0) {
    return const DocumentText(ok: false, error: 'xlsx 里没有可读的表格数据');
  }
  final text = out.toString().trim();
  if (text.isEmpty) {
    return const DocumentText(ok: false, error: 'xlsx 里没有提取到文本');
  }
  return DocumentText(ok: true, text: text, tables: rendered);
}

/// 按幻灯片页码顺序提取 pptx 中的段落文本。
DocumentText _readPptx(Uint8List bytes) {
  final entries = unzipEntries(bytes);
  if (entries == null) {
    return const DocumentText(ok: false, error: '不是合法的 pptx（zip 解析失败）');
  }
  int slideNo(String s) =>
      int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(s)?.group(1) ?? '') ?? 0;
  final slides = entries.keys
      .where((k) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(k))
      .toList()
    ..sort((a, b) => slideNo(a).compareTo(slideNo(b)));
  if (slides.isEmpty) {
    return const DocumentText(ok: false, error: 'pptx 里没有幻灯片');
  }
  final out = StringBuffer();
  for (var i = 0; i < slides.length; i++) {
    out.writeln('=== 第 ${i + 1} 页 ===');
    final xml = entries[slides[i]]!;
    for (final p in RegExp(r'<a:p>(.*?)</a:p>', dotAll: true).allMatches(xml)) {
      final line = stripXml(p.group(1)!).trim();
      if (line.isNotEmpty) out.writeln(line);
    }
  }
  final text = out.toString().trim();
  if (text.isEmpty) {
    return const DocumentText(ok: false, error: 'pptx 里没有提取到文本');
  }
  return DocumentText(ok: true, text: text);
}

// ============================================================================
// PDF：只提文本层
// ============================================================================

/// 提取 PDF 文本层字面字符串并统计页数。
DocumentText _readPdf(Uint8List bytes) {
  final raw = latin1.decode(bytes, allowInvalid: true);
  if (!raw.startsWith('%PDF')) {
    return const DocumentText(ok: false, error: '不是合法的 PDF（缺少 %PDF 头）');
  }
  // 页数：`/Type /Page`（排除 /Pages）
  final pages = RegExp(r'/Type\s*/Page(?![s])').allMatches(raw).length;
  final out = StringBuffer();
  for (final m in RegExp(r'\((?:[^()\\]|\\.)*\)').allMatches(raw)) {
    final s = m.group(0)!;
    final inner = s.substring(1, s.length - 1);
    if (inner.isEmpty) continue;
    out.write(_unescapePdf(inner));
  }
  final text = out.toString().trim();
  if (text.isEmpty) {
    return DocumentText(
      ok: false,
      pages: pages,
      error: 'PDF 没有文本层（可能是扫描件；本工具未实现 OCR）',
    );
  }
  return DocumentText(ok: true, text: text, pages: pages);
}

/// 还原 PDF 字符串字面量中的常见转义字符。
String _unescapePdf(String s) => s
    .replaceAll(r'\(', '(')
    .replaceAll(r'\)', ')')
    .replaceAll(r'\\', r'\')
    .replaceAll(r'\n', '\n')
    .replaceAll(r'\r', '\r')
    .replaceAll(r'\t', '\t');
