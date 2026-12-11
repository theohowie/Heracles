// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 微信 ClawBot（iLink CDN）所需的最小纯 Dart 加密原语：
// - RFC 1321 MD5（用于 `getuploadurl` 的 `rawfilemd5`）；
// - FIPS 197 AES-128-ECB + PKCS#7（用于微信 CDN 媒体上传加密）。
//
// 零第三方依赖，可在纯 Dart 后端与全平台 Flutter 环境中直接运行与单测。
library;

import 'dart:typed_data';

/// 将字节序列转为小写十六进制字符串。
String bytesToHex(List<int> bytes) {
  const hex = '0123456789abcdef';
  final out = StringBuffer();
  for (final b in bytes) {
    final v = b & 0xff;
    out
      ..write(hex[v >> 4])
      ..write(hex[v & 0x0f]);
  }
  return out.toString();
}

/// 计算字节序列的 MD5（32 字符小写十六进制，RFC 1321）。
String md5Hex(List<int> input) {
  final msgLen = input.length;
  final bitLen = msgLen * 8;
  // 补 0x80，再补 0x00 直到长度 ≡ 56 (mod 64)，最后 8 字节小端 bitLen
  final padLen = ((56 - (msgLen + 1) % 64) + 64) % 64;
  final totalLen = msgLen + 1 + padLen + 8;
  final data = Uint8List(totalLen);
  for (var i = 0; i < msgLen; i++) {
    data[i] = input[i] & 0xff;
  }
  data[msgLen] = 0x80;
  final bd = ByteData.sublistView(data);
  bd.setUint32(totalLen - 8, bitLen & 0xffffffff, Endian.little);
  bd.setUint32(totalLen - 4, (bitLen ~/ 0x100000000) & 0xffffffff, Endian.little);

  const s = <int>[
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
  ];
  const k = <int>[
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee,
    0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be,
    0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa,
    0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed,
    0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c,
    0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05,
    0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039,
    0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1,
    0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
  ];

  var a0 = 0x67452301;
  var b0 = 0xefcdab89;
  var c0 = 0x98badcfe;
  var d0 = 0x10325476;

  final m = Uint32List(16);
  for (var offset = 0; offset < totalLen; offset += 64) {
    for (var j = 0; j < 16; j++) {
      m[j] = bd.getUint32(offset + j * 4, Endian.little);
    }
    var a = a0;
    var b = b0;
    var c = c0;
    var d = d0;

    for (var i = 0; i < 64; i++) {
      int f;
      int g;
      if (i < 16) {
        f = (b & c) | ((~b & 0xffffffff) & d);
        g = i;
      } else if (i < 32) {
        f = (d & b) | ((~d & 0xffffffff) & c);
        g = (5 * i + 1) & 15;
      } else if (i < 48) {
        f = b ^ c ^ d;
        g = (3 * i + 5) & 15;
      } else {
        f = c ^ (b | (~d & 0xffffffff));
        g = (7 * i) & 15;
      }
      final sum = (a + f + k[i] + m[g]) & 0xffffffff;
      final rot = ((sum << s[i]) | (sum >>> (32 - s[i]))) & 0xffffffff;
      a = d;
      d = c;
      c = b;
      b = (b + rot) & 0xffffffff;
    }

    a0 = (a0 + a) & 0xffffffff;
    b0 = (b0 + b) & 0xffffffff;
    c0 = (c0 + c) & 0xffffffff;
    d0 = (d0 + d) & 0xffffffff;
  }

  final digest = Uint8List(16);
  final outBd = ByteData.sublistView(digest);
  outBd.setUint32(0, a0, Endian.little);
  outBd.setUint32(4, b0, Endian.little);
  outBd.setUint32(8, c0, Endian.little);
  outBd.setUint32(12, d0, Endian.little);
  return bytesToHex(digest);
}

/// AES-128-ECB + PKCS#7 加密（FIPS 197）。[key16] 必须恰好为 16 字节。
Uint8List aes128EcbEncryptPkcs7(List<int> plaintext, List<int> key16) {
  if (key16.length != 16) {
    throw ArgumentError('AES-128 key must be 16 bytes, got ${key16.length}');
  }
  final pad = 16 - (plaintext.length % 16);
  final paddedLen = plaintext.length + pad;
  final out = Uint8List(paddedLen);
  for (var i = 0; i < plaintext.length; i++) {
    out[i] = plaintext[i] & 0xff;
  }
  for (var i = plaintext.length; i < paddedLen; i++) {
    out[i] = pad;
  }

  final roundKeys = _expandKey128(key16);
  final block = Uint8List(16);
  for (var offset = 0; offset < paddedLen; offset += 16) {
    for (var i = 0; i < 16; i++) {
      block[i] = out[offset + i];
    }
    _encryptBlock128(block, roundKeys);
    for (var i = 0; i < 16; i++) {
      out[offset + i] = block[i];
    }
  }
  return out;
}

const List<int> _sbox = <int>[
  0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
  0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
  0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
  0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
  0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
  0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
  0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
  0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
  0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
  0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
  0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
  0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
  0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
  0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
  0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
  0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
];

const List<int> _rcon = <int>[
  0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36,
];

/// 将 16 字节 AES-128 主密钥扩展为 176 字节（11 轮）轮密钥。
Uint8List _expandKey128(List<int> key) {
  final rk = Uint8List(176); // 11 * 16 bytes
  for (var i = 0; i < 16; i++) {
    rk[i] = key[i] & 0xff;
  }
  var rconIdx = 1;
  var bytesGenerated = 16;
  final temp = Uint8List(4);
  while (bytesGenerated < 176) {
    for (var i = 0; i < 4; i++) {
      temp[i] = rk[bytesGenerated - 4 + i];
    }
    if (bytesGenerated % 16 == 0) {
      final t = temp[0];
      temp[0] = _sbox[temp[1]] ^ _rcon[rconIdx++];
      temp[1] = _sbox[temp[2]];
      temp[2] = _sbox[temp[3]];
      temp[3] = _sbox[t];
    }
    for (var i = 0; i < 4; i++) {
      rk[bytesGenerated] = rk[bytesGenerated - 16] ^ temp[i];
      bytesGenerated++;
    }
  }
  return rk;
}

/// 在 GF(2^8) 有限域中执行乘 2（xtime）运算。
int _xtime(int x) => ((x << 1) ^ ((x & 0x80) != 0 ? 0x1b : 0x00)) & 0xff;

/// 使用扩展轮密钥 [rk] 对单个 16 字节状态块 [s] 原地执行 AES-128 加密。
void _encryptBlock128(Uint8List s, Uint8List rk) {
  // Initial AddRoundKey
  for (var i = 0; i < 16; i++) {
    s[i] ^= rk[i];
  }
  for (var round = 1; round <= 10; round++) {
    // SubBytes
    for (var i = 0; i < 16; i++) {
      s[i] = _sbox[s[i]];
    }
    // ShiftRows (column-major state)
    var t = s[1];
    s[1] = s[5];
    s[5] = s[9];
    s[9] = s[13];
    s[13] = t;

    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;

    t = s[15];
    s[15] = s[11];
    s[11] = s[7];
    s[7] = s[3];
    s[3] = t;

    // MixColumns (skip on final round)
    if (round < 10) {
      for (var c = 0; c < 4; c++) {
        final i = c * 4;
        final a0 = s[i];
        final a1 = s[i + 1];
        final a2 = s[i + 2];
        final a3 = s[i + 3];
        final xr = a0 ^ a1 ^ a2 ^ a3;
        s[i] = a0 ^ xr ^ _xtime(a0 ^ a1);
        s[i + 1] = a1 ^ xr ^ _xtime(a1 ^ a2);
        s[i + 2] = a2 ^ xr ^ _xtime(a2 ^ a3);
        s[i + 3] = a3 ^ xr ^ _xtime(a3 ^ a0);
      }
    }

    // AddRoundKey
    final base = round * 16;
    for (var i = 0; i < 16; i++) {
      s[i] ^= rk[base + i];
    }
  }
}
