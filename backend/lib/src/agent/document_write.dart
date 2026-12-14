// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **文档生成（1.0 DOC-01，2026-11-17）** —— 最小但**真实**的 DOCX 写出。
//
// ## 为什么手写而不是加依赖
//
// DOCX 就是 zip + 几份 OOXML。zip 写出（store + CRC32）与 XML 拼装都能用
// Dart 内置完成 —— 零依赖、可在纯 Dart 里单测，也能在手机上直接跑。
//
// ## 不假装
//
// · 只生成 DOCX（.docx）；其它格式明确拒绝（Markdown/CSV 用 write_file）；
// · 不支持图片、页眉页脚、脚注、目录、复杂样式 —— 这些要如实告知，别让
//   用户以为"生成的 docx 和 Word 里做的一样"；
// · 空文档（没有任何非空段落）拒绝生成，而不是写一个打不开的空壳。
//
// ## 结构（Word 能打开的最小集）
//
//   [Content_Types].xml          ← 声明 rels/xml 默认类型 + document/styles override
//   _rels/.rels                  ← 指向 word/document.xml
//   word/document.xml            ← 正文（段落/标题/列表/表格）
//   word/styles.xml              ← Heading1..3 + 列表缩进
//   word/_rels/document.xml.rels ← document.xml → styles.xml
library;

import 'dart:convert';
import 'dart:typed_data';

/// 生成失败（中文人话，直接进工具结果）。
class DocWriteError implements Exception {
  const DocWriteError(this.message);
  final String message;
  /// 返回文档生成错误消息。
  @override
  String toString() => message;
}

/// 正文块（工具层从 JSON 解析后传进来）。
sealed class DocBlock {
  const DocBlock();
}

class HeadingBlock extends DocBlock {
  const HeadingBlock(this.level, this.text);
  final int level;
  final String text;
}

class ParagraphBlock extends DocBlock {
  const ParagraphBlock(this.text);
  final String text;
}

class BulletsBlock extends DocBlock {
  const BulletsBlock(this.items);
  final List<String> items;
}

class TableBlock extends DocBlock {
  const TableBlock(this.header, this.rows);
  final List<String> header;
  final List<List<String>> rows;
}

/// 内嵌图片块（#11，支持 PNG / JPEG 字节嵌入 `word/media/`）。
class ImageBlock extends DocBlock {
  const ImageBlock(
    this.bytes, {
    this.extension = 'png',
    this.caption,
    this.widthCm = 14.0,
    this.heightCm = 8.5,
  });

  final Uint8List bytes;
  final String extension;
  final String? caption;
  final double widthCm;
  final double heightCm;
}

/// 生成 DOCX 字节。空内容抛 [DocWriteError]（不生成打不开的空壳）。
Uint8List buildDocx(List<DocBlock> blocks) {
  if (blocks.isEmpty) {
    throw const DocWriteError('没有任何内容块，拒绝生成空文档。');
  }
  final body = StringBuffer();
  final imageMedia = <String, Uint8List>{};
  final imageRels = StringBuffer();
  final imageExts = <String>{};
  var nextImageIdx = 1;
  var hasContent = false;
  for (final b in blocks) {
    switch (b) {
      case HeadingBlock(:final level, :final text):
        final t = text.trim();
        if (t.isEmpty) continue;
        hasContent = true;
        final lv = level.clamp(1, 3);
        body.write('<w:p><w:pPr><w:pStyle w:val="Heading$lv"/></w:pPr>'
            '<w:r><w:t xml:space="preserve">${_esc(t)}</w:t></w:r></w:p>');
      case ParagraphBlock(:final text):
        final t = text.trim();
        if (t.isEmpty) continue;
        hasContent = true;
        body.write(_para(t));
      case BulletsBlock(:final items):
        final list = items.map((e) => e.trim()).where((e) => e.isNotEmpty);
        if (list.isEmpty) continue;
        hasContent = true;
        for (final item in list) {
          body.write('<w:p><w:pPr><w:pStyle w:val="ListParagraph"/>'
              '<w:ind w:left="420" w:hanging="420"/></w:pPr>'
              '<w:r><w:t xml:space="preserve">• ${_esc(item)}</w:t></w:r></w:p>');
        }
      case TableBlock(:final header, :final rows):
        if (header.isEmpty && rows.isEmpty) continue;
        hasContent = true;
        body.write(_table(header, rows));
      case ImageBlock(
          :final bytes,
          :final extension,
          :final caption,
          :final widthCm,
          :final heightCm,
        ):
        if (bytes.isEmpty) continue;
        hasContent = true;
        final cleanExt = extension.trim().toLowerCase().replaceAll('.', '');
        final ext = (cleanExt == 'jpg' || cleanExt == 'jpeg') ? 'jpeg' : 'png';
        final idx = nextImageIdx++;
        final rId = 'rId${idx + 1}'; // rId1 被 styles.xml 占用
        final mediaName = 'image$idx.$ext';
        imageMedia['word/media/$mediaName'] = bytes;
        imageExts.add(ext);
        imageRels.write(
          '<Relationship Id="$rId" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/'
          'relationships/image" Target="media/$mediaName"/>',
        );
        final cx = (widthCm.clamp(2.0, 17.0) * 360000).round();
        final cy = (heightCm.clamp(1.5, 22.0) * 360000).round();
        body.write(_imageParagraph(rId: rId, docPrId: idx, name: mediaName, cx: cx, cy: cy));
        final cap = caption?.trim();
        if (cap != null && cap.isNotEmpty) {
          body.write(_para(cap));
        }
    }
  }
  if (!hasContent) {
    throw const DocWriteError('所有内容块都是空的，拒绝生成空文档。');
  }

  final documentXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document '
      'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
      '<w:body>$body'
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr>'
      '</w:body></w:document>';

  final imgContentTypes = StringBuffer();
  if (imageExts.contains('png')) {
    imgContentTypes.write('<Default Extension="png" ContentType="image/png"/>');
  }
  if (imageExts.contains('jpeg')) {
    imgContentTypes.write('<Default Extension="jpeg" ContentType="image/jpeg"/>');
  }

  final textFiles = <String, String>{
    '[Content_Types].xml': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '$imgContentTypes'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        '</Types>',
    '_rels/.rels': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
        '</Relationships>',
    'word/document.xml': documentXml,
    'word/_rels/document.xml.rels':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
            '$imageRels'
            '</Relationships>',
    'word/styles.xml': _stylesXml(),
  };

  final allFiles = <String, Uint8List>{
    for (final e in textFiles.entries) e.key: Uint8List.fromList(utf8.encode(e.value)),
    ...imageMedia,
  };
  return zipStoreBytes(allFiles);
}

/// 生成内嵌图片段落的 OOXML DrawingML 片段。
String _imageParagraph({
  required String rId,
  required int docPrId,
  required String name,
  required int cx,
  required int cy,
}) =>
    '<w:p><w:r><w:drawing>'
    '<wp:inline distT="0" distB="0" distL="0" distR="0">'
    '<wp:extent cx="$cx" cy="$cy"/>'
    '<wp:docPr id="$docPrId" name="${_esc(name)}"/>'
    '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
    '<pic:pic>'
    '<pic:nvPicPr><pic:cNvPr id="$docPrId" name="${_esc(name)}"/><pic:cNvPicPr/></pic:nvPicPr>'
    '<pic:blipFill><a:blip r:embed="$rId"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
    '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
    '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>'
    '</pic:pic></a:graphicData></a:graphic>'
    '</wp:inline></w:drawing></w:r></w:p>';

/// 生成单个 Word 正文段落的 XML 片段。
String _para(String text) =>
    '<w:p><w:r><w:t xml:space="preserve">${_esc(text)}</w:t></w:r></w:p>';

/// 生成带表头与网格样式的 Word 表格 XML 片段。
String _table(List<String> header, List<List<String>> rows) {
  final width = [header.length, ...rows.map((r) => r.length)]
      .fold<int>(0, (m, v) => v > m ? v : m);
  if (width == 0) return '';
  String cells(List<String> row, {bool bold = false}) {
    final b = StringBuffer();
    for (var i = 0; i < width; i++) {
      final text = i < row.length ? row[i].trim() : '';
      b.write('<w:tc><w:tcPr><w:tcW w:w="0" w:type="auto"/></w:tcPr>'
          '<w:p><w:r>${bold ? '<w:rPr><w:b/></w:rPr>' : ''}'
          '<w:t xml:space="preserve">${_esc(text)}</w:t></w:r></w:p></w:tc>');
    }
    return b.toString();
  }

  final b = StringBuffer('<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/>'
      '<w:tblW w:w="0" w:type="auto"/></w:tblPr>');
  if (header.isNotEmpty) {
    b.write('<w:tr>${cells(header, bold: true)}</w:tr>');
  }
  for (final r in rows) {
    b.write('<w:tr>${cells(r)}</w:tr>');
  }
  b.write('</w:tbl>');
  // Word 要求表格后有空段落，否则紧跟的正文可能并入表格
  b.write('<w:p/>');
  return b.toString();
}

/// 构建包含正文、标题与列表样式的 styles.xml 内容。
String _stylesXml() => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
    '<w:style w:type="paragraph" w:default="1" w:styleId="Normal">'
    '<w:name w:val="Normal"/></w:style>'
    '${_headingStyle(1, 32)}${_headingStyle(2, 28)}${_headingStyle(3, 24)}'
    '<w:style w:type="paragraph" w:styleId="ListParagraph">'
    '<w:name w:val="List Paragraph"/></w:style>'
    '</w:styles>';

/// 生成指定级别与字号的 Word 标题样式定义。
String _headingStyle(int level, int halfPoints) =>
    '<w:style w:type="paragraph" w:styleId="Heading$level">'
    '<w:name w:val="heading $level"/>'
    '<w:basedOn w:val="Normal"/>'
    '<w:pPr><w:outlineLvl w:val="${level - 1}"/></w:pPr>'
    '<w:rPr><w:b/><w:sz w:val="$halfPoints"/></w:rPr></w:style>';

/// 转义 XML 文本中的特殊字符。
String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

// ============================================================================
// ZIP（store，不压缩）+ CRC32
// ============================================================================

/// 打一个 store 模式的 zip（文本版）。store 不需要 deflate，任何解压器都认。
Uint8List zipStore(Map<String, String> files) => zipStoreBytes({
      for (final e in files.entries)
        e.key: Uint8List.fromList(utf8.encode(e.value)),
    });

/// 打一个 store 模式的 zip（支持二进制字节，如内嵌图片）。
Uint8List zipStoreBytes(Map<String, Uint8List> files) {
  final locals = BytesBuilder();
  final centrals = BytesBuilder();
  final utf8Mode = 0x0800; // bit 11: 文件名 UTF-8
  for (final e in files.entries) {
    final name = utf8.encode(e.key);
    final data = e.value;
    final crc = _crc32(data);
    final offset = locals.length;

    locals
      ..add(_le32(0x04034b50))
      ..add(_le16(10)) // version needed
      ..add(_le16(utf8Mode))
      ..add(_le16(0)) // store
      ..add(_le16(0)) // time
      ..add(_le16(0x21)) // date (1996-01-01, 固定值 ⇒ 输出稳定)
      ..add(_le32(crc))
      ..add(_le32(data.length))
      ..add(_le32(data.length))
      ..add(_le16(name.length))
      ..add(_le16(0))
      ..add(name)
      ..add(data);

    centrals
      ..add(_le32(0x02014b50))
      ..add(_le16(20)) // version made by
      ..add(_le16(10)) // version needed
      ..add(_le16(utf8Mode))
      ..add(_le16(0))
      ..add(_le16(0))
      ..add(_le16(0x21))
      ..add(_le32(crc))
      ..add(_le32(data.length))
      ..add(_le32(data.length))
      ..add(_le16(name.length))
      ..add(_le16(0)) // extra
      ..add(_le16(0)) // comment
      ..add(_le16(0)) // disk
      ..add(_le16(0)) // internal attrs
      ..add(_le32(0)) // external attrs
      ..add(_le32(offset))
      ..add(name);
  }
  final centralBytes = centrals.toBytes();
  final out = BytesBuilder()
    ..add(locals.toBytes())
    ..add(centralBytes)
    ..add(_le32(0x06054b50))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(files.length))
    ..add(_le16(files.length))
    ..add(_le32(centralBytes.length))
    ..add(_le32(locals.length))
    ..add(_le16(0));
  return out.toBytes();
}

/// 将整数编码为 2 字节小端序列表。
List<int> _le16(int v) => [v & 0xff, (v >> 8) & 0xff];

/// 将整数编码为 4 字节小端序列表。
List<int> _le32(int v) =>
    [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff];

final List<int> _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) == 1 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
  }
  return c;
});

/// 计算字节序列的标准 CRC-32 校验值。
int _crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}