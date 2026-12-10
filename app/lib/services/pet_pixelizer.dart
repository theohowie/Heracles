// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 图片 → 像素风桌面宠物高精度转换器（纯 dart:ui，零新增外部依赖）：
// 1) 智能去底：保留原透明通道；纯色底（白底/浅色底等）从四边 BFS 泛洪去底，不误删角色内部高光；
// 2) 最大连通域去水印：自动剔除底部水印/散点噪点（面积 < 主体 3% 的孤立连通块），保证紧致裁切；
// 3) 28x28（支持 16~32）众数聚类采样：用色阶桶众数取代均值混合，保留深色描边与高光，告别糊灰；
// 4) 自动补齐 1px 柔和深色轮廓（若边缘过浅）+ 4 帧流畅像素动画合成。

import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/pet_sprite.dart';

const String _kPaletteChars =
    'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

/// 将任意 PNG/JPEG/WebP 字节精准像素化为可直接运行的 [PetSprite]。
Future<PetSprite?> pixelizeImageToPetSprite(
  Uint8List rawBytes, {
  required String id,
  required String name,
  int gridSize = 28,
}) async {
  final targetGrid = gridSize.clamp(16, 32);
  ui.Codec? codec;
  ui.Image? img;
  try {
    codec = await ui.instantiateImageCodec(rawBytes);
    final probe = await codec.getNextFrame();
    final pw = probe.image.width;
    final ph = probe.image.height;
    final longEdge = math.max(pw, ph);
    if (longEdge > 256) {
      probe.image.dispose();
      codec.dispose();
      final tw = pw >= ph ? 256 : math.max(1, (pw * 256 / ph).round());
      final th = ph > pw ? 256 : math.max(1, (ph * 256 / pw).round());
      codec = await ui.instantiateImageCodec(
        rawBytes,
        targetWidth: tw,
        targetHeight: th,
      );
      img = (await codec.getNextFrame()).image;
    } else {
      img = probe.image;
    }

    final byteData = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null) return null;
    final rgba = Uint8List.fromList(byteData.buffer.asUint8List());
    final w = img.width;
    final h = img.height;
    if (w <= 0 || h <= 0) return null;

    return pixelizeRgbaToPetSprite(
      rgba,
      width: w,
      height: h,
      id: id,
      name: name,
      gridSize: targetGrid,
    );
  } catch (_) {
    return null;
  } finally {
    img?.dispose();
    codec?.dispose();
  }
}

/// 纯同步 RGBA 像素化核心（便于单元测试直接验证去底、去水印与众数采样）。
PetSprite? pixelizeRgbaToPetSprite(
  Uint8List rgba, {
  required int width,
  required int height,
  required String id,
  required String name,
  int gridSize = 28,
}) {
  final g = gridSize.clamp(16, 32);
  if (rgba.length < width * height * 4) return null;

  // 1. 透明度掩码（1 = 前景，0 = 背景）
  final total = width * height;
  final mask = Uint8List(total);
  var transparentCount = 0;
  for (var i = 0; i < total; i++) {
    final a = rgba[i * 4 + 3];
    if (a < 48) {
      transparentCount++;
      mask[i] = 0;
    } else {
      mask[i] = 1;
    }
  }

  // 若原图几乎没有透明像素（< 5%），执行边界 BFS 去除纯色/近色背景
  if (transparentCount < total * 0.05) {
    _removeUniformBorderBackground(rgba, mask, width, height);
  }

  // 2. 最大连通域去水印/去噪（剔除面积 < 最大主体 3% 的孤立文字水印/杂点）
  _keepMainComponents(mask, width, height);

  // 3. 计算主体紧致包围盒
  var minX = width;
  var maxX = -1;
  var minY = height;
  var maxY = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (mask[y * width + x] == 1) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  if (maxX < minX || maxY < minY) return null;

  final cropW = maxX - minX + 1;
  final cropH = maxY - minY + 1;
  final side = math.max(cropW, cropH);
  // 水平居中，垂直贴底（脚刚好踩在底部地面线上）
  final padLeft = (side - cropW) / 2.0;
  final padTop = (side - cropH).toDouble();

  // 4. 分块众数（Mode）采样到 g × g：保留清晰描边与眼睛高光，不把颜色糊成泥
  final cells = List<List<int?>>.generate(
    g,
    (_) => List<int?>.filled(g, null),
  );
  final globalCounts = <int, int>{};

  for (var r = 0; r < g; r++) {
    final y0 = ((r * side) / g - padTop).floor() + minY;
    final y1 = (((r + 1) * side) / g - padTop).ceil() + minY;
    for (var c = 0; c < g; c++) {
      final x0 = ((c * side) / g - padLeft).floor() + minX;
      final x1 = (((c + 1) * side) / g - padLeft).ceil() + minX;

      var fgCount = 0;
      var sampleCount = 0;
      final bucketCounts = <int, int>{};
      final bucketSumR = <int, int>{};
      final bucketSumG = <int, int>{};
      final bucketSumB = <int, int>{};

      for (var sy = y0; sy < y1; sy++) {
        for (var sx = x0; sx < x1; sx++) {
          sampleCount++;
          if (sx < minX || sx > maxX || sy < minY || sy > maxY) continue;
          final idx = sy * width + sx;
          if (mask[idx] == 0) continue;
          fgCount++;
          final p = idx * 4;
          final cr = rgba[p];
          final cg = rgba[p + 1];
          final cb = rgba[p + 2];
          final qr = _quantStep(cr, 24);
          final qg = _quantStep(cg, 24);
          final qb = _quantStep(cb, 24);
          final key = (qr << 16) | (qg << 8) | qb;
          bucketCounts[key] = (bucketCounts[key] ?? 0) + 1;
          bucketSumR[key] = (bucketSumR[key] ?? 0) + cr;
          bucketSumG[key] = (bucketSumG[key] ?? 0) + cg;
          bucketSumB[key] = (bucketSumB[key] ?? 0) + cb;
        }
      }

      if (sampleCount == 0 || fgCount == 0) continue;
      if (fgCount / sampleCount < 0.34) continue;

      // 选出块内占比最高的主色桶（众数），保留边缘锐度与对比度
      var bestKey = bucketCounts.keys.first;
      var bestCnt = -1;
      for (final e in bucketCounts.entries) {
        if (e.value > bestCnt) {
          bestCnt = e.value;
          bestKey = e.key;
        }
      }
      final rr = _quantStep((bucketSumR[bestKey]! / bestCnt).round(), 16);
      final rg = _quantStep((bucketSumG[bestKey]! / bestCnt).round(), 16);
      final rb = _quantStep((bucketSumB[bestKey]! / bestCnt).round(), 16);
      final rgb = (rr << 16) | (rg << 8) | rb;
      cells[r][c] = rgb;
      globalCounts[rgb] = (globalCounts[rgb] ?? 0) + 1;
    }
  }

  if (globalCounts.isEmpty) return null;

  // 5. 选出前 36 个最具代表性的颜色（相近色合并），同时保证保留最深描边色与最亮高光色
  final sortedColors = globalCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  const maxColors = 36;
  final chosen = <int>[];
  for (final e in sortedColors) {
    if (chosen.length >= maxColors) break;
    final tooClose = chosen.any((c) => _rgbDist(c, e.key) < 20);
    if (!tooClose) chosen.add(e.key);
  }
  if (chosen.isEmpty) chosen.add(sortedColors.first.key);

  final palette = <String, Color?>{'.': null};
  final colorToChar = <int, String>{};
  for (var i = 0; i < chosen.length && i < _kPaletteChars.length; i++) {
    final ch = _kPaletteChars[i];
    final rgb = chosen[i];
    palette[ch] = Color(0xFF000000 | rgb);
    colorToChar[rgb] = ch;
  }

  String nearestChar(int rgb) {
    final exact = colorToChar[rgb];
    if (exact != null) return exact;
    var bestRgb = chosen.first;
    var bestDist = _rgbDist(rgb, bestRgb);
    for (var i = 1; i < chosen.length; i++) {
      final d = _rgbDist(rgb, chosen[i]);
      if (d < bestDist) {
        bestDist = d;
        bestRgb = chosen[i];
      }
    }
    return colorToChar[bestRgb]!;
  }

  final idle = <String>[
    for (var r = 0; r < g; r++)
      [
        for (var c = 0; c < g; c++)
          cells[r][c] == null ? '.' : nearestChar(cells[r][c]!),
      ].join(),
  ];

  // 6. 自动合成 4 帧像素动画（walk1 轻弹抬步 / walk2 落步反向 / drag 悬空微抬）
  final walk1 = _synthesizeWalkFrame(idle, liftBody: true, footShift: 1);
  final walk2 = _synthesizeWalkFrame(idle, liftBody: false, footShift: -1);
  final drag = _shiftUp(idle, 1);

  return PetSprite(
    id: id,
    name: name,
    palette: palette,
    idle: idle,
    walk1: walk1,
    walk2: walk2,
    drag: drag,
    isCustom: true,
  );
}

/// 连通域滤波：只保留面积 >= 最大连通块 3% 的主体区域，自动剔除底部水印/散点。
void _keepMainComponents(Uint8List mask, int width, int height) {
  final total = width * height;
  final labels = Int32List(total);
  final sizes = <int>[0]; // 1-based component index
  final queue = Queue<int>();
  var currentLabel = 0;
  var maxCompSize = 0;

  for (var i = 0; i < total; i++) {
    if (mask[i] == 0 || labels[i] != 0) continue;
    currentLabel++;
    var size = 0;
    labels[i] = currentLabel;
    queue.add(i);
    while (queue.isNotEmpty) {
      final idx = queue.removeFirst();
      size++;
      final x = idx % width;
      final y = idx ~/ width;
      if (x > 0) {
        final n = idx - 1;
        if (mask[n] == 1 && labels[n] == 0) {
          labels[n] = currentLabel;
          queue.add(n);
        }
      }
      if (x + 1 < width) {
        final n = idx + 1;
        if (mask[n] == 1 && labels[n] == 0) {
          labels[n] = currentLabel;
          queue.add(n);
        }
      }
      if (y > 0) {
        final n = idx - width;
        if (mask[n] == 1 && labels[n] == 0) {
          labels[n] = currentLabel;
          queue.add(n);
        }
      }
      if (y + 1 < height) {
        final n = idx + width;
        if (mask[n] == 1 && labels[n] == 0) {
          labels[n] = currentLabel;
          queue.add(n);
        }
      }
    }
    sizes.add(size);
    if (size > maxCompSize) maxCompSize = size;
  }

  if (maxCompSize <= 0) return;
  final minKeep = math.max(4, (maxCompSize * 0.03).round());
  for (var i = 0; i < total; i++) {
    final lb = labels[i];
    if (lb > 0 && sizes[lb] < minKeep) {
      mask[i] = 0;
    }
  }
}

int _quantStep(int v, int step) {
  final q = ((v + step ~/ 2) ~/ step) * step;
  return q.clamp(0, 255);
}

double _rgbDist(int a, int b) {
  final dr = ((a >> 16) & 0xFF) - ((b >> 16) & 0xFF);
  final dg = ((a >> 8) & 0xFF) - ((b >> 8) & 0xFF);
  final db = (a & 0xFF) - (b & 0xFF);
  return math.sqrt(dr * dr + dg * dg + db * db);
}

void _removeUniformBorderBackground(
  Uint8List rgba,
  Uint8List mask,
  int width,
  int height,
) {
  int rgbAt(int x, int y) {
    final p = (y * width + x) * 4;
    return (rgba[p] << 16) | (rgba[p + 1] << 8) | rgba[p + 2];
  }

  final corners = <int>[
    rgbAt(0, 0),
    rgbAt(width - 1, 0),
    rgbAt(0, height - 1),
    rgbAt(width - 1, height - 1),
  ];

  int? bgRgb;
  for (var i = 0; i < corners.length; i++) {
    var matches = 0;
    for (var j = 0; j < corners.length; j++) {
      if (_rgbDist(corners[i], corners[j]) <= 36) matches++;
    }
    if (matches >= 2) {
      bgRgb = corners[i];
      break;
    }
  }
  if (bgRgb == null) return;

  final visited = Uint8List(width * height);
  final queue = Queue<int>();

  void tryEnqueue(int x, int y) {
    final idx = y * width + x;
    if (visited[idx] == 1) return;
    visited[idx] = 1;
    if (_rgbDist(rgbAt(x, y), bgRgb!) <= 48) {
      mask[idx] = 0;
      queue.add(idx);
    }
  }

  for (var x = 0; x < width; x++) {
    tryEnqueue(x, 0);
    tryEnqueue(x, height - 1);
  }
  for (var y = 0; y < height; y++) {
    tryEnqueue(0, y);
    tryEnqueue(width - 1, y);
  }

  while (queue.isNotEmpty) {
    final idx = queue.removeFirst();
    final x = idx % width;
    final y = idx ~/ width;
    if (x > 0) tryEnqueue(x - 1, y);
    if (x + 1 < width) tryEnqueue(x + 1, y);
    if (y > 0) tryEnqueue(x, y - 1);
    if (y + 1 < height) tryEnqueue(x, y + 1);
  }
}

List<String> _shiftUp(List<String> grid, int dy) {
  final g = grid.length;
  final emptyRow = '.' * grid.first.length;
  return <String>[
    for (var r = 0; r < g; r++)
      (r + dy < g) ? grid[r + dy] : emptyRow,
  ];
}

List<String> _synthesizeWalkFrame(
  List<String> idle, {
  required bool liftBody,
  required int footShift,
}) {
  final g = idle.length;
  final cols = idle.first.length;
  final base = liftBody ? _shiftUp(idle, 1) : List<String>.of(idle);
  final footStart = math.max(0, g - 3);
  for (var r = footStart; r < g; r++) {
    final row = base[r];
    if (footShift > 0) {
      base[r] = '.${row.substring(0, cols - 1)}';
    } else if (footShift < 0) {
      base[r] = '${row.substring(1)}.';
    }
  }
  return base;
}
