// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 图片 → 像素风桌面宠物高精度转换器（纯 dart:ui，零新增外部依赖）：
// 1) 自动去底：若原图已有透明通道直接保留；若为纯色底（白底/浅色底等），
//    从四边边界 BFS 泛洪去除背景，避免误删角色内部的白色眼睛/高光；
// 2) 紧致裁切：自动定位主体包围盒并保持原宽高比居中对齐到底边（脚踩地面）；
// 3) 像素化与色彩聚类：下采样到 24x24（可配 16~28），按像素风色阶量化聚类为
//    清爽的调色板，避免渐变糊成一团；
// 4) 自动生成 idle / walk1 / walk2 / drag 四帧流畅像素动画。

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
  int gridSize = 24,
}) async {
  final targetGrid = gridSize.clamp(16, 28);
  ui.Codec? codec;
  ui.Image? img;
  try {
    // 先缩到 <= 256px 边长，既保留全部细节又让去底/聚类在毫秒级完成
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

/// 纯同步 RGBA 像素化核心（便于单元测试直接验证去底与裁切逻辑）。
PetSprite? pixelizeRgbaToPetSprite(
  Uint8List rgba, {
  required int width,
  required int height,
  required String id,
  required String name,
  int gridSize = 24,
}) {
  final g = gridSize.clamp(16, 28);
  if (rgba.length < width * height * 4) return null;

  // 1. 构建透明度掩码（1 = 前景，0 = 透明背景）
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

  // 2. 计算主体紧致包围盒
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
  // 水平居中，垂直贴底（让宠物脚刚好踩在底部地面线上）
  final padLeft = (side - cropW) / 2.0;
  final padTop = (side - cropH).toDouble();

  // 3. 分块下采样到 g × g，并把颜色轻度吸附到 24 级像素风色阶
  final cells = List<List<int?>>.generate(
    g,
    (_) => List<int?>.filled(g, null),
  );
  final colorCounts = <int, int>{};

  for (var r = 0; r < g; r++) {
    final y0 = ((r * side) / g - padTop).floor() + minY;
    final y1 = (((r + 1) * side) / g - padTop).ceil() + minY;
    for (var c = 0; c < g; c++) {
      final x0 = ((c * side) / g - padLeft).floor() + minX;
      final x1 = (((c + 1) * side) / g - padLeft).ceil() + minX;

      var fgCount = 0;
      var sampleCount = 0;
      var sumR = 0;
      var sumG = 0;
      var sumB = 0;

      for (var sy = y0; sy < y1; sy++) {
        for (var sx = x0; sx < x1; sx++) {
          sampleCount++;
          if (sx < minX || sx > maxX || sy < minY || sy > maxY) continue;
          final idx = sy * width + sx;
          if (mask[idx] == 0) continue;
          fgCount++;
          final p = idx * 4;
          sumR += rgba[p];
          sumG += rgba[p + 1];
          sumB += rgba[p + 2];
        }
      }

      if (sampleCount == 0 || fgCount == 0) continue;
      if (fgCount / sampleCount < 0.32) continue;

      final avgR = (sumR / fgCount).round();
      final avgG = (sumG / fgCount).round();
      final avgB = (sumB / fgCount).round();
      // 轻度量化到步长 24，保留清晰轮廓与高光同时消除模糊过渡色
      final qr = _quantStep(avgR, 24);
      final qg = _quantStep(avgG, 24);
      final qb = _quantStep(avgB, 24);
      final rgb = (qr << 16) | (qg << 8) | qb;
      cells[r][c] = rgb;
      colorCounts[rgb] = (colorCounts[rgb] ?? 0) + 1;
    }
  }

  if (colorCounts.isEmpty) return null;

  // 4. 选出前 32 个最具代表性的颜色作为调色板，其余稀少色吸附到最近调色板色
  final sortedColors = colorCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  const maxColors = 32;
  final chosen = <int>[];
  for (final e in sortedColors) {
    if (chosen.length >= maxColors) break;
    // 若与已选色非常接近（欧氏距离 < 22）则合并，让像素块更干净
    final tooClose = chosen.any((c) => _rgbDist(c, e.key) < 22);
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

  // 5. 自动合成 4 帧像素动画（walk1 轻弹抬步 / walk2 落步反向 / drag 悬空微抬）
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

  // 找到至少被 2 个角匹配的背景色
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
    if (_rgbDist(rgbAt(x, y), bgRgb!) <= 46) {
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
  // 底部 3 行做轻微左右踏步位移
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
