// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **OOXML 共享工具（2026-11-17）** —— zip 解包与 XML 文本剥离。
//
// 原来这两个函数住在 `document_read.dart`；`table_data.dart` 也要用它们，
// 若两边互相 import 就成了环。抽到这里：读文档、读表格、写文档三处共用一份。
//
// ⚠️ 关键坑（2026-11-02 实测）：zip 条目是 **raw deflate**，`ZLibDecoder()`
// 默认期待 zlib 包装（带 header）⇒ 必须 `ZLibDecoder(raw: true)`。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// ============================================================================
// 极简 zip 读取（中央目录 + store/deflate；**deflate 用 raw 解码**）
// ============================================================================

/// **解 zip**：返回 `{条目名: 文本}`（只处理 xml/rels 文本类条目；失败返回 null）。
///
/// 支持 store(0) 与 deflate(8)；不支持 zip64/加密（跳过）。
Map<String, String>? unzipEntries(Uint8List bytes) {
  try {
    var eocd = -1;
    final minPos = bytes.length - 65536 < 0 ? 0 : bytes.length - 65536;
    for (var i = bytes.length - 22; i >= minPos; i--) {
      if (bytes[i] == 0x50 &&
          bytes[i + 1] == 0x4b &&
          bytes[i + 2] == 0x05 &&
          bytes[i + 3] == 0x06) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) return null;
    final count = _u16(bytes, eocd + 10);
    final cdOffset = _u32(bytes, eocd + 16);
    final out = <String, String>{};
    var p = cdOffset;
    for (var n = 0; n < count; n++) {
      if (p + 46 > bytes.length) break;
      if (bytes[p] != 0x50 ||
          bytes[p + 1] != 0x4b ||
          bytes[p + 2] != 0x01 ||
          bytes[p + 3] != 0x02) {
        return out; // 结构不对 ⇒ 返回已解析部分
      }
      final method = _u16(bytes, p + 10);
      final compSize = _u32(bytes, p + 20);
      final nameLen = _u16(bytes, p + 28);
      final extraLen = _u16(bytes, p + 30);
      final commentLen = _u16(bytes, p + 32);
      final localOffset = _u32(bytes, p + 42);
      final name = latin1.decode(
        bytes.sublist(p + 46, p + 46 + nameLen),
        allowInvalid: true,
      );
      p += 46 + nameLen + extraLen + commentLen;

      // 只取文本类条目（避免解出图片占内存）
      final want = name.endsWith('.xml') || name.endsWith('.rels');
      if (!want || compSize == 0) continue;
      final content = _extractLocal(bytes, localOffset, method, compSize);
      if (content != null) out[name] = content;
    }
    return out;
  } catch (_) {
    return null;
  }
}

/// 从指定本地文件头偏移提取并解压单个文本条目，不支持或超限时返回 null。
String? _extractLocal(
  Uint8List bytes,
  int localOffset,
  int method,
  int compSize,
) {
  try {
    if (localOffset + 30 > bytes.length) return null;
    final nameLen = _u16(bytes, localOffset + 26);
    final extraLen = _u16(bytes, localOffset + 28);
    final dataStart = localOffset + 30 + nameLen + extraLen;
    final dataEnd = dataStart + compSize;
    if (dataEnd > bytes.length) return null;
    final data = bytes.sublist(dataStart, dataEnd);
    final Uint8List plain;
    if (method == 0) {
      if (data.length > _maxEntryUncompressedBytes) return null;
      plain = data;
    } else if (method == 8) {
      // ★ zip 条目是 **raw deflate**（无 zlib header）⇒ 必须 raw: true
      //   使用分块解压并施加单条目上限，防止恶意 zip 炸弹耗尽内存。
      final inflated = _inflateBounded(data, _maxEntryUncompressedBytes);
      if (inflated == null) return null;
      plain = inflated;
    } else {
      return null; // 其它压缩方式（bzip2 等）⇒ 跳过
    }
    return utf8.decode(plain, allowMalformed: true);
  } catch (_) {
    return null;
  }
}

/// 单条 OOXML 条目解压上限（20 MB），防止 zip 炸弹 OOM。
const int _maxEntryUncompressedBytes = 20 * 1024 * 1024;

/// 分块执行 raw deflate 解压；若输出超过 [maxBytes] 立即中止并返回 null。
Uint8List? _inflateBounded(Uint8List compressed, int maxBytes) {
  final builder = BytesBuilder(copy: false);
  var exceeded = false;
  final sink = ZLibDecoder(raw: true).startChunkedConversion(
    _BoundedByteSink(
      maxBytes: maxBytes,
      builder: builder,
      onExceeded: () => exceeded = true,
    ),
  );
  // 按 64 KB 分片喂入，避免单次大块解压瞬间爆内存
  const chunkSize = 64 * 1024;
  for (var offset = 0; offset < compressed.length; offset += chunkSize) {
    final end = (offset + chunkSize < compressed.length)
        ? offset + chunkSize
        : compressed.length;
    try {
      sink.add(compressed.sublist(offset, end));
    } on _ZipLimitExceeded {
      return null;
    }
    if (exceeded) return null;
  }
  try {
    sink.close();
  } on _ZipLimitExceeded {
    return null;
  }
  return exceeded ? null : builder.takeBytes();
}

class _ZipLimitExceeded implements Exception {}

class _BoundedByteSink implements Sink<List<int>> {
  _BoundedByteSink({
    required this.maxBytes,
    required this.builder,
    required this.onExceeded,
  });

  final int maxBytes;
  final BytesBuilder builder;
  final void Function() onExceeded;
  int _total = 0;

  /// 累加解压字节并在超出单条目上限时中止解压。
  @override
  void add(List<int> data) {
    _total += data.length;
    if (_total > maxBytes) {
      onExceeded();
      throw _ZipLimitExceeded();
    }
    builder.add(data);
  }

  /// 关闭字节接收器（无额外刷新操作）。
  @override
  void close() {}
}

/// 从字节数组偏移 [i] 处读取小端序 16 位无符号整数。
int _u16(Uint8List b, int i) => b[i] | (b[i + 1] << 8);

/// 从字节数组偏移 [i] 处读取小端序 32 位无符号整数。
int _u32(Uint8List b, int i) =>
    b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24);

/// **剥 XML 标签**：去掉标签、解码常见实体、折叠空白、按行 trim。
String stripXml(String xml) {
  var s = xml.replaceAll(RegExp(r'<[^>]+>'), ' ');
  s = s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#160;', ' ');
  s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
  return s
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .join('\n');
}
