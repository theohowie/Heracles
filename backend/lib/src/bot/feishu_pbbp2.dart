// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **飞书长连接 `pbbp2.Frame` 纯 Dart Protobuf 编解码器**。
//
// 飞书开放平台 WebSocket 长连接在二进制帧之上使用极简 Protobuf 容器：
//   message Header { string key = 1; string value = 2; }
//   message Frame {
//     uint64 SeqID = 1;
//     uint64 LogID = 2;
//     int32 service = 3;
//     int32 method = 4;               // 0 = CONTROL (ping/pong), 1 = DATA (event)
//     repeated Header headers = 5;
//     string payload_encoding = 6;
//     string payload_type = 7;
//     bytes payload = 8;
//     string LogIDNew = 9;
//   }
// 零外部依赖，直接按 Protobuf Wire Format 编解码。
library;

import 'dart:convert';
import 'dart:typed_data';

/// `pbbp2.Header` 键值头。
class FeishuFrameHeader {
  const FeishuFrameHeader(this.key, this.value);

  final String key;
  final String value;
}

/// `pbbp2.Frame` 二进制帧。
class FeishuPbbp2Frame {
  const FeishuPbbp2Frame({
    this.seqId = 0,
    this.logId = 0,
    this.service = 0,
    this.method = 0,
    this.headers = const <FeishuFrameHeader>[],
    this.payloadEncoding = '',
    this.payloadType = '',
    this.payload = const <int>[],
    this.logIdNew = '',
  });

  static const int methodControl = 0;
  static const int methodData = 1;

  final int seqId;
  final int logId;
  final int service;
  final int method;
  final List<FeishuFrameHeader> headers;
  final String payloadEncoding;
  final String payloadType;
  final List<int> payload;
  final String logIdNew;

  /// 按键名查找首个匹配的帧头值。
  String? header(String key) {
    for (final h in headers) {
      if (h.key == key) return h.value;
    }
    return null;
  }

  /// 复制当前帧并替换指定字段。
  FeishuPbbp2Frame copyWith({
    int? seqId,
    int? logId,
    int? service,
    int? method,
    List<FeishuFrameHeader>? headers,
    String? payloadEncoding,
    String? payloadType,
    List<int>? payload,
    String? logIdNew,
  }) =>
      FeishuPbbp2Frame(
        seqId: seqId ?? this.seqId,
        logId: logId ?? this.logId,
        service: service ?? this.service,
        method: method ?? this.method,
        headers: headers ?? this.headers,
        payloadEncoding: payloadEncoding ?? this.payloadEncoding,
        payloadType: payloadType ?? this.payloadType,
        payload: payload ?? this.payload,
        logIdNew: logIdNew ?? this.logIdNew,
      );

  /// 序列化为 Protobuf 字节数组。
  Uint8List encode() {
    final out = BytesBuilder(copy: false);
    if (seqId != 0) _writeVarintField(out, 1, seqId);
    if (logId != 0) _writeVarintField(out, 2, logId);
    if (service != 0) _writeVarintField(out, 3, service);
    if (method != 0) _writeVarintField(out, 4, method);
    for (final h in headers) {
      final hb = BytesBuilder(copy: false);
      if (h.key.isNotEmpty) _writeBytesField(hb, 1, utf8.encode(h.key));
      if (h.value.isNotEmpty) _writeBytesField(hb, 2, utf8.encode(h.value));
      _writeBytesField(out, 5, hb.toBytes());
    }
    if (payloadEncoding.isNotEmpty) {
      _writeBytesField(out, 6, utf8.encode(payloadEncoding));
    }
    if (payloadType.isNotEmpty) {
      _writeBytesField(out, 7, utf8.encode(payloadType));
    }
    if (payload.isNotEmpty) _writeBytesField(out, 8, payload);
    if (logIdNew.isNotEmpty) _writeBytesField(out, 9, utf8.encode(logIdNew));
    return out.toBytes();
  }

  /// 从 Protobuf 字节数组反序列化。
  static FeishuPbbp2Frame decode(List<int> bytes) {
    final r = _PbReader(bytes);
    var seqId = 0;
    var logId = 0;
    var service = 0;
    var method = 0;
    final headers = <FeishuFrameHeader>[];
    var payloadEncoding = '';
    var payloadType = '';
    var payload = const <int>[];
    var logIdNew = '';

    while (!r.eof) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 7;
      switch (field) {
        case 1 when wire == 0:
          seqId = r.readVarint();
        case 2 when wire == 0:
          logId = r.readVarint();
        case 3 when wire == 0:
          service = r.readVarint();
        case 4 when wire == 0:
          method = r.readVarint();
        case 5 when wire == 2:
          headers.add(_decodeHeader(r.readBytes()));
        case 6 when wire == 2:
          payloadEncoding = utf8.decode(r.readBytes(), allowMalformed: true);
        case 7 when wire == 2:
          payloadType = utf8.decode(r.readBytes(), allowMalformed: true);
        case 8 when wire == 2:
          payload = r.readBytes();
        case 9 when wire == 2:
          logIdNew = utf8.decode(r.readBytes(), allowMalformed: true);
        default:
          r.skip(wire);
      }
    }

    return FeishuPbbp2Frame(
      seqId: seqId,
      logId: logId,
      service: service,
      method: method,
      headers: headers,
      payloadEncoding: payloadEncoding,
      payloadType: payloadType,
      payload: payload,
      logIdNew: logIdNew,
    );
  }

  /// 从字节切片反序列化单个 `pbbp2.Header` 键值头。
  static FeishuFrameHeader _decodeHeader(List<int> bytes) {
    final r = _PbReader(bytes);
    var k = '';
    var v = '';
    while (!r.eof) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 7;
      if (field == 1 && wire == 2) {
        k = utf8.decode(r.readBytes(), allowMalformed: true);
      } else if (field == 2 && wire == 2) {
        v = utf8.decode(r.readBytes(), allowMalformed: true);
      } else {
        r.skip(wire);
      }
    }
    return FeishuFrameHeader(k, v);
  }

  /// 按 Protobuf Varint 规则将无符号整数写入输出流。
  static void _writeVarint(BytesBuilder out, int value) {
    var v = value;
    while (true) {
      if ((v & ~0x7f) == 0) {
        out.addByte(v & 0x7f);
        return;
      }
      out.addByte((v & 0x7f) | 0x80);
      v = v >>> 7;
    }
  }

  /// 写入一个 Varint 类型的 Protobuf 字段（tag + 值）。
  static void _writeVarintField(BytesBuilder out, int field, int value) {
    _writeVarint(out, (field << 3) | 0);
    _writeVarint(out, value);
  }

  /// 写入一个长度分隔类型的 Protobuf 字段（tag + 长度 + 字节）。
  static void _writeBytesField(BytesBuilder out, int field, List<int> data) {
    _writeVarint(out, (field << 3) | 2);
    _writeVarint(out, data.length);
    out.add(data);
  }
}

class _PbReader {
  _PbReader(this._data);

  final List<int> _data;
  int _pos = 0;

  /// 是否已读取到字节缓冲末尾。
  bool get eof => _pos >= _data.length;

  /// 读取一个 Varint 编码整数。
  int readVarint() {
    var result = 0;
    var shift = 0;
    while (_pos < _data.length) {
      final b = _data[_pos++];
      result |= (b & 0x7f) << shift;
      if ((b & 0x80) == 0) return result;
      shift += 7;
      if (shift >= 64) {
        throw const FormatException('pbbp2 varint overflow');
      }
    }
    throw const FormatException('pbbp2 unexpected EOF in varint');
  }

  /// 读取一个长度分隔的字节切片。
  List<int> readBytes() {
    final len = readVarint();
    if (len < 0 || _pos + len > _data.length) {
      throw const FormatException('pbbp2 length-delimited out of bounds');
    }
    final slice = _data.sublist(_pos, _pos + len);
    _pos += len;
    return slice;
  }

  /// 按指定 Wire Type 跳过当前未知字段。
  void skip(int wireType) {
    switch (wireType) {
      case 0:
        readVarint();
      case 1:
        _pos = (_pos + 8).clamp(0, _data.length);
      case 2:
        readBytes();
      case 5:
        _pos = (_pos + 4).clamp(0, _data.length);
      default:
        throw FormatException('pbbp2 unsupported wire type: $wireType');
    }
  }
}
