// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 图片 → 像素风桌面宠物高精度转换器（纯 dart:ui，零新增外部依赖）：
// 1) 抗截图黑边智能去底：从四边及内缩 0~6px 环形区域统计最主要背景色，
//    先剔除贴边截图黑条，再从外圈多点 BFS 泛洪去底，确保零白底残留且不误删角色内部白眼/围裙；
// 2) 最大连通域去水印：自动剔除底部水印/孤立噪点（面积 < 主体 3% 的连通块），紧致居中贴底裁切；
// 3) 默认 32x32（28~40）众数聚类 + 轻微饱和度提亮 + 深色描边保留：告别 16x16 糊块与发灰；
// 4) 自动合成 idle / walk1 / walk2 / drag 四帧流畅像素动画。

import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/pet_sprite.dart';

const String _kPaletteChars =
    'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

/// 将 [PetSprite] 无抗锯齿渲染为高清像素 PNG 字节（默认 512×512，供对话预览与点击查看大图）。
Future<Uint8List?> renderPetSpriteToPng(
  PetSprite sprite, {
  int size = 512,
  String frame = 'idle',
}) async {
  ui.Image? image;
  try {
    final dim = size.clamp(128, 1024).toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, dim, dim));
    PetSpritePainter(sprite: sprite, frame: frame).paint(
      canvas,
      Size(dim, dim),
    );
    final picture = recorder.endRecording();
    image = await picture.toImage(dim.toInt(), dim.toInt());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
  }
}

/// 将任意 PNG/JPEG/WebP 字节精准像素化为可直接运行的 [PetSprite]。
Future<PetSprite?> pixelizeImageToPetSprite(
  Uint8List rawBytes, {
  required String id,
  required String name,
  int gridSize = 32,
}) async {
  final targetGrid = gridSize.clamp(24, 40);
  ui.Codec? codec;
  ui.Image? img;
  try {
    codec = await ui.instantiateImageCodec(rawBytes);
    final probe = await codec.getNextFrame();
    final pw = probe.image.width;
    final ph = probe.image.height;
    final longEdge = math.max(pw, ph);
    if (longEdge > 320) {
      probe.image.dispose();
      codec.dispose();
      final tw = pw >= ph ? 320 : math.max(1, (pw * 320 / ph).round());
      final th = ph > pw ? 320 : math.max(1, (ph * 320 / pw).round());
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

/// 纯同步 RGBA 像素化核心（便于单元测试与离线画质验收）。
PetSprite? pixelizeRgbaToPetSprite(
  Uint8List rgba, {
  required int width,
  required int height,
  required String id,
  required String name,
  int gridSize = 32,
}) {
  final g = gridSize.clamp(24, 40);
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

  // 若原图几乎没有透明像素（< 5%），执行抗截图黑边的边界环 BFS 去底
  if (transparentCount < total * 0.05) {
    _removeBorderBackgroundRobust(rgba, mask, width, height);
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

  // 4. 分块众数（Mode）采样到 g × g，带轻度饱和度提亮与深色描边保护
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
      var darkLineCount = 0;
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
          final luma = (cr * 299 + cg * 587 + cb * 114) ~/ 1000;
          if (luma < 68) darkLineCount++;

          final qr = _quantStep(cr, 20);
          final qg = _quantStep(cg, 20);
          final qb = _quantStep(cb, 20);
          final key = (qr << 16) | (qg << 8) | qb;
          bucketCounts[key] = (bucketCounts[key] ?? 0) + 1;
          bucketSumR[key] = (bucketSumR[key] ?? 0) + cr;
          bucketSumG[key] = (bucketSumG[key] ?? 0) + cg;
          bucketSumB[key] = (bucketSumB[key] ?? 0) + cb;
        }
      }

      if (sampleCount == 0 || fgCount == 0) continue;
      if (fgCount / sampleCount < 0.36) continue;

      // 选出块内占比最高的主色桶（众数），保留边缘锐度与对比度
      var bestKey = bucketCounts.keys.first;
      var bestCnt = -1;
      for (final e in bucketCounts.entries) {
        if (e.value > bestCnt) {
          bestCnt = e.value;
          bestKey = e.key;
        }
      }

      int rgb;
      // 若块内有足够比例的深色线稿像素（>= 38%）且位于边缘/眼睛，保留锐利深墨色
      if (darkLineCount / fgCount >= 0.38) {
        rgb = 0x1E293B;
      } else {
        final avgR = (bucketSumR[bestKey]! / bestCnt).round();
        final avgG = (bucketSumG[bestKey]! / bestCnt).round();
        final avgB = (bucketSumB[bestKey]! / bestCnt).round();
        rgb = _boostSaturationAndQuantize(avgR, avgG, avgB);
      }
      cells[r][c] = rgb;
      globalCounts[rgb] = (globalCounts[rgb] ?? 0) + 1;
    }
  }

  if (globalCounts.isEmpty) return null;

  // 5. 选出最多 48 个高辨识度颜色（保留高光白、深墨线与主色）
  final sortedColors = globalCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  const maxColors = 48;
  final chosen = <int>[];
  for (final e in sortedColors) {
    if (chosen.length >= maxColors) break;
    final tooClose = chosen.any((c) => _rgbDist(c, e.key) < 16);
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

  // 6. 自动合成 6 套动作帧（idle / walk1 / walk2 / tap / drag / fall / celebrate）
  final walk1 = _synthesizeWalkFrame(idle, liftBody: true, footShift: 1);
  final walk2 = _synthesizeWalkFrame(idle, liftBody: false, footShift: -1);
  final tap = _shiftUp(idle, 1);
  final drag = _shiftUp(idle, 1);
  final fall = _shiftUp(idle, 2);
  final celebrate = _synthesizeWalkFrame(idle, liftBody: true, footShift: 0);

  return PetSprite(
    id: id,
    name: name,
    palette: palette,
    idle: idle,
    walk1: walk1,
    walk2: walk2,
    drag: drag,
    tap: tap,
    fall: fall,
    celebrate: celebrate,
    isCustom: true,
  );
}

/// 适度提升饱和度并按步长 12 量化 RGB 颜色。
int _boostSaturationAndQuantize(int r, int g, int b) {
  final maxC = math.max(r, math.max(g, b));
  final minC = math.min(r, math.min(g, b));
  // 接近纯白或纯灰直接轻度量化，不强行偏色
  if (maxC - minC < 14) {
    return (_quantStep(r, 12) << 16) |
        (_quantStep(g, 12) << 8) |
        _quantStep(b, 12);
  }
  final mid = (maxC + minC) / 2.0;
  const boost = 1.12;
  final br = (mid + (r - mid) * boost).round().clamp(0, 255);
  final bg = (mid + (g - mid) * boost).round().clamp(0, 255);
  final bb = (mid + (b - mid) * boost).round().clamp(0, 255);
  return (_quantStep(br, 12) << 16) |
      (_quantStep(bg, 12) << 8) |
      _quantStep(bb, 12);
}

/// 抗截图黑边/杂边去底：
/// 1) 在距四边 0~6px 的外框环采样所有像素，找出占比最高的背景色（不会因为截图顶部有 2px 黑条就误判黑底）；
/// 2) 把外圈 0~4px 内贴边的极细黑/杂色截图边条先剥掉；
/// 3) 从四边以及内缩环上所有命中背景色的种子出发做 BFS 泛洪去底（保留角色内部封闭区域的白色眼睛/围裙）。
void _removeBorderBackgroundRobust(
  Uint8List rgba,
  Uint8List mask,
  int width,
  int height,
) {
  int rgbAt(int x, int y) {
    final p = (y * width + x) * 4;
    return (rgba[p] << 16) | (rgba[p + 1] << 8) | rgba[p + 2];
  }

  // 在距四边 0..6px 的外环统计主背景色（按步长 16 分桶）
  final ringBuckets = <int, int>{};
  final ringSumR = <int, int>{};
  final ringSumG = <int, int>{};
  final ringSumB = <int, int>{};

  void sampleRingPixel(int x, int y) {
    if (x < 0 || x >= width || y < 0 || y >= height) return;
    final p = (y * width + x) * 4;
    final r = rgba[p];
    final g = rgba[p + 1];
    final b = rgba[p + 2];
    final key = (_quantStep(r, 16) << 16) |
        (_quantStep(g, 16) << 8) |
        _quantStep(b, 16);
    ringBuckets[key] = (ringBuckets[key] ?? 0) + 1;
    ringSumR[key] = (ringSumR[key] ?? 0) + r;
    ringSumG[key] = (ringSumG[key] ?? 0) + g;
    ringSumB[key] = (ringSumB[key] ?? 0) + b;
  }

  final maxInset = math.min(6, math.min(width, height) ~/ 8);
  for (var inset = 0; inset <= maxInset; inset++) {
    for (var x = inset; x < width - inset; x += 2) {
      sampleRingPixel(x, inset);
      sampleRingPixel(x, height - 1 - inset);
    }
    for (var y = inset; y < height - inset; y += 2) {
      sampleRingPixel(inset, y);
      sampleRingPixel(width - 1 - inset, y);
    }
  }

  if (ringBuckets.isEmpty) return;
  var bestKey = ringBuckets.keys.first;
  var bestCnt = -1;
  var totalRing = 0;
  for (final e in ringBuckets.entries) {
    totalRing += e.value;
    if (e.value > bestCnt) {
      bestCnt = e.value;
      bestKey = e.key;
    }
  }
  // 只有当外环里主色占到 >= 25% 才认为是纯色/近色背景
  if (bestCnt < totalRing * 0.25) return;

  final bgR = (ringSumR[bestKey]! / bestCnt).round();
  final bgG = (ringSumG[bestKey]! / bestCnt).round();
  final bgB = (ringSumB[bestKey]! / bestCnt).round();
  final bgRgb = (bgR << 16) | (bgG << 8) | bgB;

  // 若外圈 0..3 行/列存在整条截图黑边/杂边（与背景色不同且贴紧图像外缘），清掉该边条
  final edgeTrim = math.min(3, math.min(width, height) ~/ 20);
  for (var y = 0; y < edgeTrim; y++) {
    var nonBg = 0;
    for (var x = 0; x < width; x++) {
      if (_rgbDist(rgbAt(x, y), bgRgb) > 48) nonBg++;
    }
    if (nonBg > width * 0.7) {
      for (var x = 0; x < width; x++) {
        mask[y * width + x] = 0;
      }
    }
  }
  for (var y = height - edgeTrim; y < height; y++) {
    var nonBg = 0;
    for (var x = 0; x < width; x++) {
      if (_rgbDist(rgbAt(x, y), bgRgb) > 48) nonBg++;
    }
    if (nonBg > width * 0.7) {
      for (var x = 0; x < width; x++) {
        mask[y * width + x] = 0;
      }
    }
  }

  final visited = Uint8List(width * height);
  final queue = Queue<int>();

  void tryEnqueue(int x, int y) {
    if (x < 0 || x >= width || y < 0 || y >= height) return;
    final idx = y * width + x;
    if (visited[idx] == 1) return;
    visited[idx] = 1;
    if (_rgbDist(rgbAt(x, y), bgRgb) <= 52) {
      mask[idx] = 0;
      queue.add(idx);
    }
  }

  // 从外圈 0..maxInset 全部背景种子启动 BFS（即使外缘有 1~3px 黑条也能穿透进真正的白底！）
  for (var inset = 0; inset <= maxInset; inset++) {
    for (var x = inset; x < width - inset; x++) {
      tryEnqueue(x, inset);
      tryEnqueue(x, height - 1 - inset);
    }
    for (var y = inset; y < height - inset; y++) {
      tryEnqueue(inset, y);
      tryEnqueue(width - 1 - inset, y);
    }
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

/// 连通域滤波：只保留面积 >= 最大连通块 3% 的主体区域，自动剔除底部水印/散点。
void _keepMainComponents(Uint8List mask, int width, int height) {
  final total = width * height;
  final labels = Int32List(total);
  final sizes = <int>[0];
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

/// 将颜色通道值按指定步长量化并限制在 0..255 范围内。
int _quantStep(int v, int step) {
  final q = ((v + step ~/ 2) ~/ step) * step;
  return q.clamp(0, 255);
}

/// 计算两个 RGB 整数颜色之间的欧氏距离。
double _rgbDist(int a, int b) {
  final dr = ((a >> 16) & 0xFF) - ((b >> 16) & 0xFF);
  final dg = ((a >> 8) & 0xFF) - ((b >> 8) & 0xFF);
  final db = (a & 0xFF) - (b & 0xFF);
  return math.sqrt(dr * dr + dg * dg + db * db);
}

/// 将像素字符网格整体向上平移 [dy] 行，底部以透明字符补齐。
List<String> _shiftUp(List<String> grid, int dy) {
  final g = grid.length;
  final emptyRow = '.' * grid.first.length;
  return <String>[
    for (var r = 0; r < g; r++) (r + dy < g) ? grid[r + dy] : emptyRow,
  ];
}

/// 基于静止帧合成行走或庆祝动作帧，支持身体抬升与足部像素水平错位。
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
