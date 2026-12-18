// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一全格式文件预览组件**（2026-12-08 升级富格式预览）：
// · 图片（jpg/jpeg/png/gif/webp/bmp）：原生缩放预览；
// · PDF：优先调用 Android 原生 PdfRenderer 逐页渲染高清 PNG（彻底消除中文字体/扫描件乱码），
//   非 Android 或降级时走 backend `readDocument`；
// · 表格（xlsx/xlsm/csv/tsv）：结构化可横向/纵向滚动数据表（多 Sheet 支持标签切换）；
// · 演示文稿（pptx）：16:9 幻灯片卡片逐页预览；
// · Word 文档（docx）：富文本排版预览；
// · HTML（html/htm）：支持「预览 / 代码」胶囊分段切换（WebView 渲染 + 源码）；
// · Markdown（md/markdown）：支持「预览 / 代码」胶囊分段切换（MarkdownLite 渲染 + 源码）；
// · 代码与纯文本（dart/kt/py/js/ts/json/yaml/txt 等）：等宽源码预览。

import 'dart:convert' show utf8;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:heracles_backend/heracles_backend.dart' show readDocument;

import '../i18n/l10n.dart';
import '../services/agent_bridge.dart';
import '../services/device_capabilities.dart';
import '../theme/app_theme.dart';
import 'code_editor_view.dart';
import 'h_ui/h_sheet.dart';
import 'html_preview_view.dart';
import 'pptx_slide_parser.dart';
import 'tool_call_card.dart' show MarkdownLite;

/// 预览文件类型分类。
enum PreviewFileKind {
  image,
  html,
  markdown,
  pdf,
  spreadsheet,
  slides,
  document,
  binary,
  text,
}

const Set<String> _knownBinaryExtensions = <String>{
  '.apk', '.zip', '.tar', '.gz', '.tgz', '.7z', '.rar', '.bz2', '.xz',
  '.so', '.dll', '.exe', '.dex', '.class', '.jar', '.wasm', '.o', '.a',
  '.db', '.sqlite', '.sqlite3', '.onnx', '.gguf', '.pt', '.pth', '.pb',
  '.mp3', '.wav', '.m4a', '.aac', '.ogg', '.flac', '.mp4', '.mov', '.avi', '.mkv',
  '.ttf', '.otf', '.woff', '.woff2', '.ico', '.bin',
};

/// 判断已解码文本是否包含二进制乱码特征（NUL、高比例替换符  或非打印控制字符）。
bool looksLikeBinaryGarbledText(String text) {
  if (text.isEmpty) return false;
  final sampleLen = text.length > 4096 ? 4096 : text.length;
  var bad = 0;
  var replacement = 0;
  for (var i = 0; i < sampleLen; i++) {
    final code = text.codeUnitAt(i);
    if (code == 0) return true;
    if (code == 0xFFFD) {
      replacement++;
      bad++;
    } else if (code < 0x20 && code != 0x09 && code != 0x0A && code != 0x0D) {
      bad++;
    }
  }
  if (replacement >= 4) return true;
  return bad * 50 > sampleLen; // > 2% 非打印/乱码字符
}

/// 尝试将原始字节严格解码为可读 UTF-8 文本；若含 NUL / 非法 UTF-8 / 控制字符乱码则返回 null。
String? tryDecodeCleanUtf8(Uint8List bytes) {
  if (bytes.isEmpty) return '';
  final checkLen = bytes.length > 4096 ? 4096 : bytes.length;
  for (var i = 0; i < checkLen; i++) {
    if (bytes[i] == 0) return null;
  }
  try {
    final text = utf8.decode(bytes, allowMalformed: false);
    if (looksLikeBinaryGarbledText(text)) return null;
    return text;
  } catch (_) {
    return null;
  }
}

/// 根据文件名/路径后缀分类预览模式。
PreviewFileKind classifyPreviewFile(String pathOrName) {
  final lower = pathOrName.trim().toLowerCase();
  if (lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.gif') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.bmp')) {
    return PreviewFileKind.image;
  }
  if (lower.endsWith('.html') || lower.endsWith('.htm')) {
    return PreviewFileKind.html;
  }
  if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
    return PreviewFileKind.markdown;
  }
  if (lower.endsWith('.pdf')) {
    return PreviewFileKind.pdf;
  }
  if (lower.endsWith('.xlsx') ||
      lower.endsWith('.xlsm') ||
      lower.endsWith('.csv') ||
      lower.endsWith('.tsv')) {
    return PreviewFileKind.spreadsheet;
  }
  if (lower.endsWith('.pptx')) {
    return PreviewFileKind.slides;
  }
  if (lower.endsWith('.docx')) {
    return PreviewFileKind.document;
  }
  final dot = lower.lastIndexOf('.');
  if (dot >= 0 && _knownBinaryExtensions.contains(lower.substring(dot))) {
    return PreviewFileKind.binary;
  }
  return PreviewFileKind.text;
}

/// 是否支持「预览 / 代码」双视图切换（仅 HTML 与 Markdown）。
bool supportsPreviewCodeToggle(PreviewFileKind kind) =>
    kind == PreviewFileKind.html || kind == PreviewFileKind.markdown;

/// 单个工作表数据（用于 xlsx/xlsm/csv/tsv 结构化表格预览）。
class PreviewSheetTable {
  const PreviewSheetTable({required this.name, required this.rows});

  final String name;
  final List<List<String>> rows;
}

/// 单页幻灯片数据（用于 pptx 卡片式预览）。
class PreviewSlide {
  const PreviewSlide({required this.index, required this.lines});

  final int index;
  final List<String> lines;
}

/// 加载好的文件预览数据。
class FilePreviewData {
  const FilePreviewData({
    required this.path,
    required this.name,
    required this.kind,
    this.text,
    this.imageBytes,
    this.pdfPages,
    this.pdfTotalPages,
    this.sheets,
    this.slides,
    this.pptxDeck,
    this.byteSize,
    this.error,
  });

  final String path;
  final String name;
  final PreviewFileKind kind;
  final String? text;
  final Uint8List? imageBytes;
  final List<Uint8List>? pdfPages;
  final int? pdfTotalPages;
  final List<PreviewSheetTable>? sheets;
  final List<PreviewSlide>? slides;
  final PptxVisualDeck? pptxDeck;
  final int? byteSize;
  final String? error;
}

/// 解析 CSV/TSV 文本为二维单元格表（支持引号包裹与双引号转义）。
List<List<String>> _parseDelimitedText(String text, {required String sep}) {
  final rows = <List<String>>[];
  final row = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;
  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i += 2;
          continue;
        }
        inQuotes = false;
      } else {
        cell.write(ch);
      }
      i++;
      continue;
    }
    if (ch == '"') {
      inQuotes = true;
      i++;
      continue;
    }
    if (ch == sep) {
      row.add(cell.toString().trim());
      cell.clear();
      i++;
      continue;
    }
    if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') {
        i++;
      }
      row.add(cell.toString().trim());
      cell.clear();
      if (row.any((c) => c.isNotEmpty)) {
        rows.add(List<String>.from(row));
      }
      row.clear();
      i++;
      continue;
    }
    cell.write(ch);
    i++;
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString().trim());
    if (row.any((c) => c.isNotEmpty)) {
      rows.add(List<String>.from(row));
    }
  }
  return rows;
}

/// 将 `readDocument` 对 xlsx/xlsm 输出的 `=== Sheet: ... ===` / tab 分隔文本拆成多表。
List<PreviewSheetTable> _parseWorkbookExtractedText(String text, String fallbackName) {
  final lines = text.split('\n');
  final sheets = <PreviewSheetTable>[];
  String currentName = fallbackName;
  var currentRows = <List<String>>[];

  void flush() {
    if (currentRows.isNotEmpty) {
      sheets.add(PreviewSheetTable(name: currentName, rows: currentRows));
      currentRows = <List<String>>[];
    }
  }

  final sheetRe = RegExp(r'^={2,}\s*(?:Sheet[:：]?\s*)?(.+?)\s*={2,}$');
  for (final rawLine in lines) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) continue;
    final m = sheetRe.firstMatch(trimmed);
    if (m != null) {
      flush();
      currentName = (m.group(1) ?? fallbackName).trim();
      continue;
    }
    if (trimmed.startsWith('## ')) {
      flush();
      currentName = trimmed.substring(3).trim();
      continue;
    }
    if (rawLine.contains('\t')) {
      currentRows.add(rawLine.split('\t').map((e) => e.trim()).toList());
    } else if (trimmed.startsWith('|') && trimmed.endsWith('|')) {
      final cells = trimmed
          .substring(1, trimmed.length - 1)
          .split('|')
          .map((e) => e.trim())
          .toList();
      if (cells.every((c) => RegExp(r'^[-:\s]+$').hasMatch(c))) continue;
      currentRows.add(cells);
    } else if (rawLine.contains(',')) {
      currentRows.add(rawLine.split(',').map((e) => e.trim()).toList());
    } else {
      currentRows.add([trimmed]);
    }
  }
  flush();
  return sheets;
}

/// 将 `readDocument` 对 pptx 输出的 `--- Slide N ---` 文本拆成幻灯片列表。
List<PreviewSlide> _parseSlidesExtractedText(String text) {
  final slides = <PreviewSlide>[];
  final headerRe = RegExp(r'^(?:-{2,}|={2,}|#{1,3})\s*(?:Slide|第)\s*(\d+)\s*(?:页)?\s*(?:-{2,}|={2,})?$');
  var currentIndex = 1;
  var currentLines = <String>[];
  var sawHeader = false;

  void flush() {
    if (currentLines.isNotEmpty) {
      slides.add(PreviewSlide(index: currentIndex, lines: List<String>.from(currentLines)));
      currentLines = <String>[];
    }
  }

  for (final raw in text.split('\n')) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final m = headerRe.firstMatch(trimmed);
    if (m != null) {
      flush();
      sawHeader = true;
      currentIndex = int.tryParse(m.group(1) ?? '') ?? (slides.length + 1);
      continue;
    }
    currentLines.add(trimmed);
  }
  flush();
  if (!sawHeader && slides.isEmpty && text.trim().isNotEmpty) {
    slides.add(PreviewSlide(index: 1, lines: text.trim().split('\n')));
  }
  return slides;
}

/// 通过设备文件通道读取并解析任意支持格式的文件。
Future<FilePreviewData> loadFilePreviewData(
  DeviceChannelClient ch,
  String path,
) async {
  final name = path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? path;
  final kind = classifyPreviewFile(path);
  final lower = path.trim().toLowerCase();

  try {
    // 1. PDF：优先调用 Android 原生 PdfRenderer 逐页渲染 PNG（零乱码）
    if (kind == PreviewFileKind.pdf) {
      try {
        final pdfRaw = await ch.call('fs.renderPdfPages', <String, Object?>{
          'path': path,
          'maxPages': 15,
          'width': 1080,
        });
        if (errorOf(pdfRaw) == null && pdfRaw['pages'] is List) {
          final rawPages = pdfRaw['pages'] as List;
          final pages = <Uint8List>[];
          for (final item in rawPages) {
            if (item is Uint8List) {
              pages.add(item);
            } else if (item is List) {
              pages.add(Uint8List.fromList(item.cast<int>()));
            }
          }
          if (pages.isNotEmpty) {
            return FilePreviewData(
              path: path,
              name: name,
              kind: kind,
              pdfPages: pages,
              pdfTotalPages: (pdfRaw['totalPages'] as num?)?.toInt() ?? pages.length,
            );
          }
        }
      } catch (_) {
        // 非 Android 或测试环境回退到 readDocument
      }
      final raw = await ch.call('fs.readBytes', <String, Object?>{'path': path});
      final err = errorOf(raw);
      if (err != null) {
        return FilePreviewData(path: path, name: name, kind: kind, error: err);
      }
      final bytes = _extractBytes(raw['bytes']);
      if (bytes == null) {
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          error: tr('无法读取文件内容'),
        );
      }
      final doc = readDocument(bytes, path);
      if (!doc.ok) {
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          error: doc.error ?? tr('暂无法解析此文档'),
        );
      }
      final extracted = doc.text.trim();
      return FilePreviewData(
        path: path,
        name: name,
        kind: kind,
        text: extracted.isEmpty ? tr('（文档无可提取文本，可能是扫描件）') : extracted,
      );
    }

    // 2. CSV / TSV：直接按分隔符解析成结构化数据表
    if (kind == PreviewFileKind.spreadsheet &&
        (lower.endsWith('.csv') || lower.endsWith('.tsv'))) {
      final raw = await ch.call('fs.readText', <String, Object?>{
        'path': path,
        'offsetLine': 1,
        'maxLines': 1500,
      });
      final err = errorOf(raw);
      if (err != null) {
        return FilePreviewData(path: path, name: name, kind: kind, error: err);
      }
      final text = (raw['text'] as String?) ?? '';
      final rows = _parseDelimitedText(
        text,
        sep: lower.endsWith('.tsv') ? '\t' : ',',
      );
      return FilePreviewData(
        path: path,
        name: name,
        kind: kind,
        text: text,
        sheets: rows.isEmpty ? const [] : [PreviewSheetTable(name: name, rows: rows)],
      );
    }

    // 3. 图片 / xlsx / xlsm / pptx / docx
    if (kind == PreviewFileKind.image ||
        kind == PreviewFileKind.spreadsheet ||
        kind == PreviewFileKind.slides ||
        kind == PreviewFileKind.document) {
      final raw = await ch.call('fs.readBytes', <String, Object?>{'path': path});
      final err = errorOf(raw);
      if (err != null) {
        return FilePreviewData(path: path, name: name, kind: kind, error: err);
      }
      final bytes = _extractBytes(raw['bytes']);
      if (bytes == null) {
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          error: tr('无法读取文件内容'),
        );
      }
      if (kind == PreviewFileKind.image) {
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          imageBytes: bytes,
        );
      }
      if (kind == PreviewFileKind.slides) {
        final deck = parsePptxVisualDeck(bytes);
        final doc = readDocument(bytes, path);
        final extracted = doc.ok ? doc.text.trim() : '';
        final slides = extracted.isEmpty
            ? const <PreviewSlide>[]
            : _parseSlidesExtractedText(extracted);
        if (deck == null && !doc.ok) {
          return FilePreviewData(
            path: path,
            name: name,
            kind: kind,
            error: doc.error ?? tr('暂无法解析此演示文稿'),
          );
        }
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          text: extracted,
          slides: slides,
          pptxDeck: deck,
        );
      }
      // .xlsm 与 .xlsx 同属 OOXML ZIP 结构，传 .xlsx 扩展名让 readDocument 走表格解析
      final parseHintPath = lower.endsWith('.xlsm')
          ? '${path.substring(0, path.length - 5)}.xlsx'
          : path;
      final doc = readDocument(bytes, parseHintPath);
      if (!doc.ok) {
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          error: doc.error ?? tr('暂无法解析此文档'),
        );
      }
      final extracted = doc.text.trim();
      if (kind == PreviewFileKind.spreadsheet) {
        final sheets = _parseWorkbookExtractedText(extracted, name);
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          text: extracted,
          sheets: sheets,
        );
      }
      return FilePreviewData(
        path: path,
        name: name,
        kind: kind,
        text: extracted.isEmpty ? tr('（文档无可提取文本）') : extracted,
      );
    }

    // 4. 已知二进制文件 或 .dat 文件（按字节严格检测 UTF-8，避免乱码）
    if (kind == PreviewFileKind.binary || lower.endsWith('.dat')) {
      final raw = await ch.call('fs.readBytes', <String, Object?>{'path': path});
      final err = errorOf(raw);
      if (err != null) {
        return FilePreviewData(path: path, name: name, kind: kind, error: err);
      }
      final bytes = _extractBytes(raw['bytes']);
      if (bytes == null) {
        return FilePreviewData(
          path: path,
          name: name,
          kind: PreviewFileKind.binary,
          error: tr('无法读取文件内容'),
        );
      }
      if (lower.endsWith('.dat')) {
        final clean = tryDecodeCleanUtf8(bytes);
        if (clean != null) {
          return FilePreviewData(
            path: path,
            name: name,
            kind: PreviewFileKind.text,
            text: clean,
            byteSize: bytes.length,
          );
        }
      }
      return FilePreviewData(
        path: path,
        name: name,
        kind: PreviewFileKind.binary,
        byteSize: bytes.length,
      );
    }

    // 5. HTML / Markdown / 代码 / 纯文本（附带乱码嗅探，防止任意未知后缀二进制出乱码）
    final raw = await ch.call('fs.readText', <String, Object?>{
      'path': path,
      'offsetLine': 1,
      'maxLines': 1500,
    });
    final err = errorOf(raw);
    if (err != null) {
      return FilePreviewData(path: path, name: name, kind: kind, error: err);
    }
    final text = (raw['text'] as String?) ?? '';
    if (kind == PreviewFileKind.text && looksLikeBinaryGarbledText(text)) {
      return FilePreviewData(
        path: path,
        name: name,
        kind: PreviewFileKind.binary,
        byteSize: text.length,
      );
    }
    return FilePreviewData(
      path: path,
      name: name,
      kind: kind,
      text: text,
    );
  } catch (e) {
    return FilePreviewData(
      path: path,
      name: name,
      kind: kind,
      error: '$e',
    );
  }
}

/// 从设备通道返回值中提取字节数组。
Uint8List? _extractBytes(dynamic rawBytes) {
  if (rawBytes is Uint8List) return rawBytes;
  if (rawBytes is List) return Uint8List.fromList(rawBytes.cast<int>());
  return null;
}

/// 将字节数格式化为易读的文件大小字符串。
String? _formatFileBytes(int? bytes) {
  if (bytes == null || bytes < 0) return null;
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}

/// 预览抽屉标题栏右侧按钮组（紧贴在父组件 32×32 关闭按钮左侧）：
/// `[胶囊分段：预览 | 代码（仅 HTML/MD）]` + `[32×32 展开/还原全屏按钮]`。
class FilePreviewHeaderActions extends StatelessWidget {
  const FilePreviewHeaderActions({
    super.key,
    required this.showModeToggle,
    required this.showCode,
    required this.onToggleMode,
    required this.fullscreen,
    required this.onToggleFullscreen,
    this.onExportPdf,
    this.onShare,
  });

  final bool showModeToggle;
  final bool showCode;
  final ValueChanged<bool> onToggleMode;
  final bool fullscreen;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onExportPdf;
  final VoidCallback? onShare;

  /// 构建包含模式切换与全屏展开按钮的标题栏操作区。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showModeToggle) ...[
          _ModePillSegmented(
            key: const Key('file-preview-mode-toggle'),
            h: h,
            showCode: showCode,
            onChanged: onToggleMode,
          ),
          const SizedBox(width: 8),
        ],
        if (onExportPdf != null) ...[
          Semantics(
            label: tr('导出 PDF'),
            button: true,
            child: GestureDetector(
              key: const Key('file-preview-export-pdf'),
              behavior: HitTestBehavior.opaque,
              onTap: onExportPdf,
              child: Container(
                width: HSheet.closeButtonSize,
                height: HSheet.closeButtonSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: h.surface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: h.border,
                    width: 0.75,
                  ),
                ),
                child: Icon(
                  Icons.picture_as_pdf_rounded,
                  size: 16,
                  color: h.textDim,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (onShare != null) ...[
          Semantics(
            label: tr('分享'),
            button: true,
            child: GestureDetector(
              key: const Key('file-preview-share'),
              behavior: HitTestBehavior.opaque,
              onTap: onShare,
              child: Container(
                width: HSheet.closeButtonSize,
                height: HSheet.closeButtonSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: h.surface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: h.border,
                    width: 0.75,
                  ),
                ),
                child: Icon(
                  Icons.ios_share_rounded,
                  size: 16,
                  color: h.textDim,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Semantics(
          label: fullscreen ? tr('退出全屏') : tr('展开全屏'),
          button: true,
          child: GestureDetector(
            key: const Key('file-preview-expand'),
            behavior: HitTestBehavior.opaque,
            onTap: onToggleFullscreen,
            child: Container(
              width: HSheet.closeButtonSize,
              height: HSheet.closeButtonSize,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: h.surface,
                shape: BoxShape.circle,
                border: Border.all(
                  color: h.border,
                  width: 0.75,
                ),
              ),
              child: Icon(
                fullscreen
                    ? Icons.close_fullscreen_rounded
                    : Icons.open_in_full_rounded,
                size: 16,
                color: h.textDim,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 胶囊态分段式按钮（预览 / 代码），高度 32 与展开/关闭按钮齐平。
class _ModePillSegmented extends StatelessWidget {
  const _ModePillSegmented({
    super.key,
    required this.h,
    required this.showCode,
    required this.onChanged,
  });

  final Hue h;
  final bool showCode;
  final ValueChanged<bool> onChanged;

  /// 构建「预览 / 代码」胶囊分段切换控件。
  @override
  Widget build(BuildContext context) {
    Widget seg(String label, bool active, VoidCallback onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? h.text : Colors.transparent,
            borderRadius: BorderRadius.circular(HRadius.pill),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active ? h.bg : h.textDim,
            ),
          ),
        ),
      );
    }

    return Container(
      height: HSheet.closeButtonSize,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(HRadius.pill),
        border: Border.all(color: h.border, width: 0.75),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg(tr('预览'), !showCode, () => onChanged(false)),
          seg(tr('代码'), showCode, () => onChanged(true)),
        ],
      ),
    );
  }
}

/// 全格式文件预览内容区。
class FilePreviewBody extends StatelessWidget {
  const FilePreviewBody({
    super.key,
    required this.data,
    required this.showCode,
    required this.fullscreen,
  });

  final FilePreviewData data;
  final bool showCode;
  final bool fullscreen;

  /// 根据文件类型与视图模式渲染对应的预览内容。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    if (data.error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          data.error!,
          style: TextStyle(fontSize: kBodySize, color: h.accent),
        ),
      );
    }

    final screenH = MediaQuery.sizeOf(context).height;

    if (data.kind == PreviewFileKind.image && data.imageBytes != null) {
      return SizedBox(
        height: fullscreen ? screenH - 130 : (screenH * 0.48).clamp(240.0, 420.0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(fullscreen ? 0 : 12),
          child: InteractiveViewer(
            minScale: 0.5,
            maxScale: 4.0,
            child: Center(
              child: Image.memory(
                data.imageBytes!,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Text(
                  tr('图片无法解码'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // PDF 逐页图片渲染
    if (data.kind == PreviewFileKind.pdf &&
        data.pdfPages != null &&
        data.pdfPages!.isNotEmpty) {
      final pages = data.pdfPages!;
      final total = data.pdfTotalPages ?? pages.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < pages.length; i++) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: h.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Image.memory(pages[i], fit: BoxFit.fitWidth),
                  Container(
                    color: h.surface,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                      '${i + 1} / $total',
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (total > pages.length)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                tr('已显示前 ${pages.length} 页（共 $total 页）'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            ),
        ],
      );
    }

    // 表格（XLSX / XLSM / CSV / TSV）
    if (data.kind == PreviewFileKind.spreadsheet &&
        data.sheets != null &&
        data.sheets!.isNotEmpty) {
      return _SpreadsheetPreviewView(sheets: data.sheets!, h: h);
    }

    // 演示文稿（PPTX 真实幻灯片画布逐页预览，样式与 PDF 一致，点击可全屏缩放）
    if (data.kind == PreviewFileKind.slides &&
        data.pptxDeck != null &&
        data.pptxDeck!.slides.isNotEmpty) {
      return _PptxVisualDeckView(deck: data.pptxDeck!, h: h);
    }

    // 演示文稿降级（仅当无法解析视觉画布时回退文本卡片）
    if (data.kind == PreviewFileKind.slides &&
        data.slides != null &&
        data.slides!.isNotEmpty) {
      final slides = data.slides!;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in slides)
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(18),
              constraints: const BoxConstraints(minHeight: 168),
              decoration: BoxDecoration(
                color: h.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: h.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: h.dark ? 0.22 : 0.06),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 2),
                        decoration: BoxDecoration(
                          color: h.surfaceAlt,
                          borderRadius: BorderRadius.circular(HRadius.pill),
                        ),
                        child: Text(
                          '${s.index} / ${slides.length}',
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w600,
                            color: h.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (s.lines.isNotEmpty)
                    Text(
                      s.lines.first,
                      style: TextStyle(
                        fontSize: kTitleSize,
                        fontWeight: FontWeight.w700,
                        color: h.text,
                        height: 1.35,
                      ),
                    ),
                  if (s.lines.length > 1) ...[
                    const SizedBox(height: 10),
                    for (final line in s.lines.skip(1))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          line,
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.textDim,
                            height: 1.55,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
        ],
      );
    }

    final text = data.text ?? '';
    if (data.kind == PreviewFileKind.html && !showCode) {
      return SizedBox(
        height: fullscreen ? screenH - 130 : (screenH * 0.48).clamp(260.0, 420.0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(fullscreen ? 0 : 12),
          child: HtmlPreviewView(html: text, dark: h.dark),
        ),
      );
    }

    if (data.kind == PreviewFileKind.markdown && !showCode) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: MarkdownLite(
          text: text.isEmpty ? tr('（空文件）') : text,
          fontSize: kBodySize,
          color: h.text,
        ),
      );
    }

    // DOCX / PDF 文本降级：富文本排版卡片
    if (data.kind == PreviewFileKind.document ||
        data.kind == PreviewFileKind.pdf) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: h.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: h.border),
        ),
        child: MarkdownLite(
          text: text.isEmpty ? tr('（空文档）') : text,
          fontSize: kBodySize,
          color: h.text,
        ),
      );
    }

    // 二进制文件（含二进制 .dat 等）：绝不显示乱码，给出清晰的文件信息卡片
    if (data.kind == PreviewFileKind.binary) {
      final sizeText = _formatFileBytes(data.byteSize);
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
            horizontal: HSpace.lg, vertical: HSpace.xl),
        decoration: BoxDecoration(
          color: h.surface,
          borderRadius: BorderRadius.circular(HRadius.xl),
          border: Border.all(color: h.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.insert_drive_file_outlined,
                size: 36, color: h.textFaint),
            const SizedBox(height: HSpace.sm),
            Text(
              data.name,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w600,
                color: h.text,
              ),
            ),
            if (sizeText != null) ...[
              const SizedBox(height: 4),
              Text(
                sizeText,
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            ],
            const SizedBox(height: HSpace.sm),
            Text(
              tr('二进制文件，不支持文本预览'),
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          ],
        ),
      );
    }

    // #10：代码 / 源码态 / 纯文本（带行号、轻量多语言语法高亮与一键编辑保存）
    return CodePreviewEditorView(
      path: data.path,
      fileName: data.name,
      initialText: text,
    );
  }
}

class _SpreadsheetPreviewView extends StatefulWidget {
  const _SpreadsheetPreviewView({required this.sheets, required this.h});

  final List<PreviewSheetTable> sheets;
  final Hue h;

  /// 创建表格预览组件的状态对象。
  @override
  State<_SpreadsheetPreviewView> createState() => _SpreadsheetPreviewViewState();
}

class _SpreadsheetPreviewViewState extends State<_SpreadsheetPreviewView> {
  int _sheetIdx = 0;

  /// 构建支持多工作表切换与横向滚动的表格预览视图。
  @override
  Widget build(BuildContext context) {
    final h = widget.h;
    final idx = _sheetIdx.clamp(0, widget.sheets.length - 1);
    final sheet = widget.sheets[idx];
    final maxCols = sheet.rows.fold<int>(
      0,
      (m, r) => r.length > m ? r.length : m,
    );
    final visibleRows = sheet.rows.take(200).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.sheets.length > 1) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < widget.sheets.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: GestureDetector(
                      onTap: () => setState(() => _sheetIdx = i),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: i == idx ? h.text : h.surface,
                          borderRadius: BorderRadius.circular(HRadius.pill),
                          border: Border.all(color: h.border),
                        ),
                        child: Text(
                          widget.sheets[i].name,
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: i == idx ? FontWeight.w600 : FontWeight.w400,
                            color: i == idx ? h.bg : h.textDim,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        Container(
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: h.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              border: TableBorder.symmetric(
                inside: BorderSide(color: h.border, width: 0.6),
              ),
              children: [
                for (var r = 0; r < visibleRows.length; r++)
                  TableRow(
                    decoration: BoxDecoration(
                      color: r == 0
                          ? h.surfaceAlt
                          : (r.isOdd ? h.surface : h.bg.withValues(alpha: 0.4)),
                    ),
                    children: [
                      for (var c = 0; c < maxCols; c++)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 9),
                          child: Text(
                            c < visibleRows[r].length ? visibleRows[r][c] : '',
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: r == 0 ? FontWeight.w600 : FontWeight.w400,
                              color: h.text,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 仿 PDF 逐页画布的 PPTX 视觉渲染视图（支持点击任意页全屏双指缩放）。
class _PptxVisualDeckView extends StatelessWidget {
  const _PptxVisualDeckView({required this.deck, required this.h});

  final PptxVisualDeck deck;
  final Hue h;

  /// 构建逐页展示的 PPTX 幻灯片视觉预览列表。
  @override
  Widget build(BuildContext context) {
    final slides = deck.slides;
    final total = slides.length;
    final ratio = deck.aspectRatio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < total; i++)
          Container(
            key: ValueKey<String>('pptx-visual-slide-${i + 1}'),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: h.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _openSlideZoom(context, slides[i], ratio, i + 1, total),
                  child: AspectRatio(
                    aspectRatio: ratio,
                    child: _PptxSlideCanvas(
                      slide: slides[i],
                      aspectRatio: ratio,
                    ),
                  ),
                ),
                Container(
                  color: h.surface,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    '${i + 1} / $total',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// 打开指定幻灯片的全屏双指缩放查看弹窗。
  void _openSlideZoom(
    BuildContext context,
    PptxVisualSlide slide,
    double aspectRatio,
    int pageNum,
    int total,
  ) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.88),
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: SafeArea(
          child: Stack(
            children: [
              Center(
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: AspectRatio(
                      aspectRatio: aspectRatio,
                      child: _PptxSlideCanvas(
                        slide: slide,
                        aspectRatio: aspectRatio,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                left: 16,
                right: 16,
                child: Row(
                  children: [
                    Text(
                      '$pageNum / $total',
                      style: const TextStyle(
                        fontSize: kBodySize,
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单页幻灯片的等比逻辑画布（960 × 960/aspectRatio），通过 FittedBox 精确缩放到屏幕宽。
class _PptxSlideCanvas extends StatelessWidget {
  const _PptxSlideCanvas({
    required this.slide,
    required this.aspectRatio,
  });

  final PptxVisualSlide slide;
  final double aspectRatio;

  static const double _logicalW = 960.0;

  /// 构建按比例缩放的单页幻灯片逻辑画布。
  @override
  Widget build(BuildContext context) {
    final logicalH = _logicalW / aspectRatio;
    return FittedBox(
      fit: BoxFit.contain,
      child: SizedBox(
        width: _logicalW,
        height: logicalH,
        child: ClipRect(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: slide.backgroundColor,
              gradient: slide.backgroundGradient,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (slide.backgroundImage != null)
                  Image.memory(
                    slide.backgroundImage!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                for (final el in slide.elements)
                  _buildElement(el, _logicalW, logicalH),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 根据元素位置、尺寸与旋转角度构建单个幻灯片视觉元素。
  Widget _buildElement(PptxVisualElement el, double cw, double ch) {
    final left = el.left * cw;
    final top = el.top * ch;
    final width = (el.width * cw).clamp(1.0, cw * 2);
    final height = (el.height * ch).clamp(1.0, ch * 2);

    Widget child;
    if (el is PptxImageElement) {
      child = Image.memory(
        el.bytes,
        fit: BoxFit.fill,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else if (el is PptxTableElement) {
      child = _buildTable(el);
    } else if (el is PptxShapeElement) {
      child = _buildShape(el);
    } else {
      child = const SizedBox.shrink();
    }

    if (el.rotationDeg.abs() > 0.1) {
      child = Transform.rotate(
        angle: el.rotationDeg * math.pi / 180.0,
        child: child,
      );
    }

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: child,
    );
  }

  /// 构建幻灯片中的形状、线条及富文本段落组件。
  Widget _buildShape(PptxShapeElement el) {
    if (el.isLine && el.strokeColor != null) {
      return Center(
        child: Container(
          color: el.strokeColor,
          height: el.height <= el.width
              ? (el.strokeWidthPt * 1.333).clamp(1.0, 10.0)
              : double.infinity,
          width: el.width < el.height
              ? (el.strokeWidthPt * 1.333).clamp(1.0, 10.0)
              : double.infinity,
        ),
      );
    }

    final isEllipse = el.presetGeometry == 'ellipse' || el.presetGeometry == 'oval';
    final isRoundRect = el.presetGeometry.contains('round') ||
        el.presetGeometry == 'snip1Rect' ||
        el.presetGeometry == 'plaque';

    final radius = isEllipse ? null : BorderRadius.circular(isRoundRect ? 14 : 0);
    final decoration = BoxDecoration(
      color: (el.fillGradient == null && el.fillImage == null) ? el.fillColor : null,
      gradient: el.fillGradient,
      shape: isEllipse ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: radius,
      border: el.strokeColor != null && el.strokeWidthPt > 0
          ? Border.all(
              color: el.strokeColor!,
              width: (el.strokeWidthPt * 1.333).clamp(1.0, 10.0),
            )
          : null,
    );

    Widget? bgImg;
    if (el.fillImage != null) {
      final img = Image.memory(
        el.fillImage!,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
      bgImg = isEllipse
          ? ClipOval(child: img)
          : ClipRRect(
              borderRadius: radius ?? BorderRadius.zero,
              child: img,
            );
    }

    if (el.paragraphs.isEmpty) {
      if (bgImg != null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            bgImg,
            DecoratedBox(decoration: decoration),
          ],
        );
      }
      return DecoratedBox(decoration: decoration);
    }

    final textBox = Container(
      decoration: decoration,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      alignment: el.verticalAlign,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in el.paragraphs)
            Padding(
              padding: EdgeInsets.only(bottom: p.spaceAfterPt),
              child: Text.rich(
                TextSpan(
                  children: [
                    if (p.bullet != null && p.runs.isNotEmpty)
                      TextSpan(
                        text: '${p.bullet} ',
                        style: TextStyle(
                          fontSize: (p.runs.first.fontSizePt * 1.333)
                              .clamp(kBodySize, 96.0),
                          color: p.runs.first.color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    for (final r in p.runs)
                      TextSpan(
                        text: r.text,
                        style: TextStyle(
                          fontSize:
                              (r.fontSizePt * 1.333).clamp(kBodySize, 96.0),
                          color: r.color,
                          fontWeight:
                              r.bold ? FontWeight.w700 : FontWeight.w400,
                          fontStyle:
                              r.italic ? FontStyle.italic : FontStyle.normal,
                          decoration: r.underline
                              ? TextDecoration.underline
                              : TextDecoration.none,
                          height: 1.25,
                        ),
                      ),
                  ],
                ),
                textAlign: p.textAlign,
                softWrap: true,
              ),
            ),
        ],
      ),
    );

    if (bgImg != null) {
      return Stack(
        fit: StackFit.expand,
        children: [bgImg, textBox],
      );
    }
    return textBox;
  }

  /// 构建幻灯片中的表格元素组件。
  Widget _buildTable(PptxTableElement el) {
    final maxCols = el.rows.fold<int>(
      0,
      (prev, r) => r.length > prev ? r.length : prev,
    );
    if (maxCols == 0) return const SizedBox.shrink();
    return Table(
      border: TableBorder.all(color: const Color(0xFFCBD5E1), width: 1),
      children: [
        for (var r = 0; r < el.rows.length; r++)
          TableRow(
            children: [
              for (var c = 0; c < maxCols; c++)
                Container(
                  color: c < el.rows[r].length
                      ? (el.rows[r][c].fillColor ??
                          (r == 0 ? const Color(0xFFF1F5F9) : Colors.white))
                      : Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Text(
                    c < el.rows[r].length ? el.rows[r][c].text : '',
                    style: TextStyle(
                      fontSize: c < el.rows[r].length
                          ? (el.rows[r][c].fontSizePt * 1.333)
                              .clamp(kBodySize, 40.0)
                          : kBodySize,
                      color: c < el.rows[r].length
                          ? el.rows[r][c].textColor
                          : const Color(0xFF1F2329),
                      fontWeight: (c < el.rows[r].length && el.rows[r][c].bold)
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// F02 PDF 导出模式判定。
enum PdfExportMode {
  /// 来源本身已是 PDF：按原字节流式另存副本。
  rawPdfCopy,

  /// 纯文本 / 代码 / Markdown 源文：由原生流式完整分页生成 PDF（禁用 1500 行预览文本）。
  sourceTextRender,

  /// 复杂版式（Office / 表格 / 网页 / 图片 / 二进制）：不支持原排版转换。
  unsupported,
}

/// F02 统一按钮资格判定结果（聊天附件预览与工作区文件预览共用）。
class FilePdfExportEligibility {
  const FilePdfExportEligibility({
    required this.eligible,
    required this.mode,
    this.reason,
  });

  final bool eligible;
  final PdfExportMode mode;
  final String? reason;
}

/// 统一判定文件是否支持 PDF 导出（F02：禁止仅因预览有 text 就启用导出）。
FilePdfExportEligibility evaluatePdfExportEligibility(
  FilePreviewData? data,
  String path,
) {
  final target = (data?.path ?? path).trim();
  if (target.isEmpty) {
    return const FilePdfExportEligibility(
      eligible: false,
      mode: PdfExportMode.unsupported,
      reason: '文件路径为空',
    );
  }
  final kind = data?.kind ?? classifyPreviewFile(target);
  return switch (kind) {
    PreviewFileKind.pdf => const FilePdfExportEligibility(
        eligible: true,
        mode: PdfExportMode.rawPdfCopy,
      ),
    PreviewFileKind.markdown || PreviewFileKind.text =>
      const FilePdfExportEligibility(
        eligible: true,
        mode: PdfExportMode.sourceTextRender,
      ),
    PreviewFileKind.document ||
    PreviewFileKind.spreadsheet ||
    PreviewFileKind.slides ||
    PreviewFileKind.html =>
      const FilePdfExportEligibility(
        eligible: false,
        mode: PdfExportMode.unsupported,
        reason: '复杂版式文件暂不支持原排版导出 PDF，可直接分享原文件',
      ),
    PreviewFileKind.image || PreviewFileKind.binary =>
      const FilePdfExportEligibility(
        eligible: false,
        mode: PdfExportMode.unsupported,
        reason: '当前文件类型不支持按文本导出 PDF，可直接分享原文件',
      ),
  };
}

/// F01 统一原文件分享入口（面板打开返回 `chooserOpened`，不误报“已发送”）。
Future<ShareFileResult> runPreviewShareAction({
  required String sourceRef,
  required String displayName,
  void Function(String msg)? onToast,
}) async {
  final res = await AgentBridge.shareFileWithResult(
    sourceRef: sourceRef,
    displayName: displayName,
  );
  if (!res.ok && !res.isCancelled) {
    onToast?.call(res.error ?? '分享失败');
  }
  return res;
}

/// F02 统一完整 PDF 生成与另存流程（生成与另存分离；取消保存绝不触发分享）。
Future<SaveFileResult?> runPreviewPdfExportAction({
  required FilePreviewData? data,
  required String path,
  required String name,
  void Function(String msg)? onToast,
}) async {
  final eligibility = evaluatePdfExportEligibility(data, path);
  if (!eligibility.eligible) {
    onToast?.call(eligibility.reason ?? '当前文件不支持导出 PDF');
    return null;
  }
  final sourceRef = (data?.path ?? path).trim();
  final prep = await AgentBridge.preparePdfExport(
    title: name,
    sourceRef: sourceRef,
  );
  if (!prep.ok || prep.opId == null || prep.opId!.isEmpty) {
    if (!prep.isCancelled) {
      onToast?.call(prep.error ?? '生成 PDF 失败');
    }
    return null;
  }
  final saved = await AgentBridge.savePreparedFile(prep.opId!);
  if (saved.isCancelled) {
    return saved;
  }
  if (saved.isSaved) {
    final savedName = (saved.savedName ?? prep.fileName ?? name).trim();
    onToast?.call('已保存：$savedName');
  } else {
    onToast?.call(saved.error ?? '保存 PDF 失败');
  }
  return saved;
}
