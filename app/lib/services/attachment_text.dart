/// **非图片附件 → 模型可读文本块**（2026-12-02 新增）。
///
/// ## 为什么必须有这个文件
///
/// 用户报：「发送的 PDF 没有收到」。查链路发现：附件只接上了**图片**这条线
/// （`image_input.dart` → `ImageInput`），**文本/PDF/二进制附件全部被静默丢弃**：
///
/// ```
/// chat_screen   ✅ 收集 HAttachment（image / text / binary）
/// LocalAgent    ❌ 只 `attachments.where((a) => a.isImage)` —— 其余从未进入请求
/// ```
///
/// 于是用户发一份 PDF，模型那边**什么都没有**，表现得像"没收到"。
///
/// ## 修法
///
/// 复用它已存在的零依赖文档解析：[readDocument]（`backend/src/agent/document_read.dart`，
/// 已支持 docx / xlsx / pptx / pdf 的文本层提取），在 **App 侧**先把附件变成文本，
/// 再以明确分隔块拼进本轮请求：
///
/// ```
/// 【附件：报价单.pdf（1.2 MB，共 8 页）】
/// <提取出来的正文>
/// 【附件结束】
/// ```
///
/// 三条纪律（与图片那条线一致）：
/// 1. **绝不静默丢**：读不出/不支持 ⇒ 记一条 note，模型会被要求如实告知用户；
/// 2. **体积硬闸**：单文件与总量都有上限，超了明确截断并写明"已截断"；
/// 3. **扫描件不编造**：PDF 没有文本层时如实说"这是扫描件，需要 OCR"。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:heracles_backend/heracles_backend.dart' show readDocument;

import '../models/attachment.dart';

/// 单个附件最多内联这么多字符（约 60k，≈1.5 万汉字）。
const int kMaxInlineAttachmentChars = 60000;

/// 全部附件合计最多内联这么多字符（避免把上下文挤爆）。
const int kMaxTotalAttachmentChars = 180000;

/// 一次附件解析的结果。
class AttachmentContext {
  const AttachmentContext({this.block = '', this.notes = const []});

  /// 拼进请求的文本块（空 = 没有可内联的附件）。
  final String block;

  /// 给用户的说明（读不出 / 被截断 / 扫描件…）。空 = 一切正常。
  final List<String> notes;

  /// 是否存在可拼入请求的正文文本块。
  bool get hasBlock => block.trim().isNotEmpty;
}

/// 把非图片附件读成文本块（PDF / Office 走文档解析，纯文本直接内联）。
///
/// 图片附件**不在这里**处理 —— 它们走多模态 `ImageInput`（见 `image_input.dart`）。
Future<AttachmentContext> prepareAttachmentContext(
  List<HAttachment> attachments,
) async {
  final blocks = <String>[];
  final notes = <String>[];
  var totalChars = 0;

  for (final a in attachments) {
    if (a.isImage) continue; // 图片另走多模态
    if (totalChars >= kMaxTotalAttachmentChars) {
      notes.add('附件「${a.name}」没有发送：本轮附件总量已达上限，请分批发。');
      continue;
    }

    try {
      final bytes = await File(a.path).readAsBytes();
      if (bytes.isEmpty) {
        notes.add('附件「${a.name}」是空文件，没有发送。');
        continue;
      }

      final parsed = _extract(a, bytes);
      if (parsed == null) {
        notes.add(
          '附件「${a.name}」是二进制格式，无法直接读取内容'
          '（当前支持：图片、纯文本、PDF、Word/Excel/PPT 文档）。',
        );
        continue;
      }

      var text = parsed.text.trim();
      if (text.isEmpty) {
        notes.add(parsed.note ?? '附件「${a.name}」里没有可提取的文字（可能是扫描件，需要 OCR）。');
        continue;
      }

      var truncated = false;
      final room = kMaxTotalAttachmentChars - totalChars;
      final cap = room < kMaxInlineAttachmentChars ? room : kMaxInlineAttachmentChars;
      if (text.length > cap) {
        text = '${text.substring(0, cap)}\n…（附件「${a.name}」内容较长，已截断）';
        truncated = true;
      }
      totalChars += text.length;

      final head = StringBuffer('【附件：${a.name}')
        ..write('（${a.sizeLabel}');
      if (parsed.pages != null) head.write('，共 ${parsed.pages} 页');
      head.write('）】');
      blocks.add('$head\n$text\n【附件结束：${a.name}】');
      if (truncated) notes.add('附件「${a.name}」内容较长，只发送了前一部分。');
    } catch (e) {
      notes.add('附件「${a.name}」读取失败：${e.runtimeType}。');
    }
  }

  return AttachmentContext(block: blocks.join('\n\n'), notes: notes);
}

/// 单个附件的解析结果（null = 无法按文本处理）。
class _ParsedAttachment {
  const _ParsedAttachment({this.text = '', this.pages, this.note});
  final String text;
  final int? pages;
  final String? note;
}

/// 已知明确属于二进制、绝不按纯文本兜底解码的扩展名。
const Set<String> _knownBinaryExts = {
  'zip', 'apk', 'aab', 'jar', 'war', 'ear', 'tar', 'gz', 'tgz', 'bz2', 'xz',
  '7z', 'rar', 'so', 'dll', 'dylib', 'exe', 'bin', 'o', 'a', 'class', 'dex',
  'db', 'sqlite', 'sqlite3', 'doc', 'xls', 'ppt', 'odt', 'ods', 'odp',
  'mp3', 'mp4', 'm4a', 'wav', 'flac', 'ogg', 'avi', 'mov', 'mkv', 'webm',
  'woff', 'woff2', 'ttf', 'otf', 'eot', 'ico', 'icns', 'psd', 'ai', 'wasm',
  'pyc', 'pyo',
};

/// 判断未知扩展名的字节流是否为可安全内联的 UTF-8 纯文本（无 NUL 字节且严格 UTF-8 合法）。
bool _looksLikeUtf8Text(Uint8List bytes) {
  if (bytes.contains(0)) return false;
  try {
    utf8.decode(bytes, allowMalformed: false);
    return true;
  } on FormatException {
    return false;
  }
}

/// 按扩展名分派：文档类走 [readDocument]，其余先认已知文本，再对未知扩展名做 UTF-8 安全兜底。
_ParsedAttachment? _extract(HAttachment a, Uint8List bytes) {
  final name = a.name.toLowerCase();
  final isDoc = name.endsWith('.pdf') ||
      name.endsWith('.docx') ||
      name.endsWith('.xlsx') ||
      name.endsWith('.pptx');

  if (isDoc) {
    final r = readDocument(bytes, a.name);
    if (!r.ok) {
      return _ParsedAttachment(
        note: '附件「${a.name}」解析失败：${r.error ?? '未知原因'}。',
      );
    }
    return _ParsedAttachment(text: r.text, pages: r.pages);
  }

  // 纯文本 / 代码（已识别扩展名或未知扩展名但内容为合法 UTF-8 且无 NUL 字节）
  if (a.kind == AttachmentKind.text) {
    return _ParsedAttachment(text: utf8.decode(bytes, allowMalformed: true));
  }

  final dot = name.lastIndexOf('.');
  final ext = (dot >= 0 && dot < name.length - 1) ? name.substring(dot + 1) : '';
  if (_knownBinaryExts.contains(ext) || !_looksLikeUtf8Text(bytes)) {
    return null;
  }

  return _ParsedAttachment(text: utf8.decode(bytes, allowMalformed: false));
}
