import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/pet_pixelizer.dart';

void main() {
  test('pixelizeRgbaToPetSprite removes white border background and keeps interior white eyes', () {
    const w = 32;
    const h = 32;
    final rgba = Uint8List(w * h * 4);

    // Fill entire canvas with opaque white background
    for (var i = 0; i < w * h; i++) {
      rgba[i * 4] = 255;
      rgba[i * 4 + 1] = 255;
      rgba[i * 4 + 2] = 255;
      rgba[i * 4 + 3] = 255;
    }

    // Draw a dark-blue 16x16 character in the center with white eyes inside
    for (var y = 8; y < 24; y++) {
      for (var x = 8; x < 24; x++) {
        final idx = (y * w + x) * 4;
        final isEye = (y == 13 || y == 14) && (x == 12 || x == 19);
        rgba[idx] = isEye ? 255 : 24;
        rgba[idx + 1] = isEye ? 255 : 48;
        rgba[idx + 2] = isEye ? 255 : 96;
        rgba[idx + 3] = 255;
      }
    }

    final sprite = pixelizeRgbaToPetSprite(
      rgba,
      width: w,
      height: h,
      id: 'custom-test',
      name: '测试像素宠',
      gridSize: 24,
    );

    expect(sprite, isNotNull);
    expect(sprite!.idle.length, 24);
    expect(sprite.walk1.length, 24);
    expect(sprite.walk2.length, 24);
    expect(sprite.drag.length, 24);
    // Should contain both dark body color and interior white eye color
    expect(sprite.palette.length, greaterThanOrEqualTo(3));
    // Character should be cropped tight to fill the 24x24 grid
    expect(sprite.idle.first.replaceAll('.', ''), isNotEmpty);
    expect(sprite.idle.last.replaceAll('.', ''), isNotEmpty);
  });

  test('pixelizeRgbaToPetSprite strips small disconnected watermark at bottom', () {
    const w = 40;
    const h = 48;
    final rgba = Uint8List(w * h * 4);
    for (var i = 0; i < w * h; i++) {
      rgba[i * 4] = 255;
      rgba[i * 4 + 1] = 255;
      rgba[i * 4 + 2] = 255;
      rgba[i * 4 + 3] = 255;
    }

    // Main 20x20 character at top/center (y=6..25, x=10..29)
    for (var y = 6; y < 26; y++) {
      for (var x = 10; x < 30; x++) {
        final idx = (y * w + x) * 4;
        rgba[idx] = 40;
        rgba[idx + 1] = 80;
        rgba[idx + 2] = 160;
        rgba[idx + 3] = 255;
      }
    }

    // Disconnected dark-gray watermark pixels at bottom (y=44, 4 tiny dots)
    for (var x = 14; x < 24; x += 3) {
      final idx = (44 * w + x) * 4;
      rgba[idx] = 120;
      rgba[idx + 1] = 120;
      rgba[idx + 2] = 120;
      rgba[idx + 3] = 255;
    }

    final sprite = pixelizeRgbaToPetSprite(
      rgba,
      width: w,
      height: h,
      id: 'custom-wm',
      name: '去水印测试',
      gridSize: 28,
    );

    expect(sprite, isNotNull);
    expect(sprite!.idle.length, 28);
    // Because watermark was stripped, the 20x20 main body fills the 28x28 grid tightly!
    expect(sprite.idle.first.replaceAll('.', '').length, greaterThanOrEqualTo(24));
    expect(sprite.idle.last.replaceAll('.', '').length, greaterThanOrEqualTo(24));
  });

  test('pixelizeRgbaToPetSprite strips white background even with 2px black screenshot top bar', () {
    const w = 48;
    const h = 48;
    final rgba = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final idx = (y * w + x) * 4;
        if (y < 2) {
          // 2px black screenshot frame at top edge
          rgba[idx] = 0;
          rgba[idx + 1] = 0;
          rgba[idx + 2] = 0;
          rgba[idx + 3] = 255;
        } else {
          // Opaque white background
          rgba[idx] = 255;
          rgba[idx + 1] = 255;
          rgba[idx + 2] = 255;
          rgba[idx + 3] = 255;
        }
      }
    }
    // Draw a blue circular/square character in the middle (x=14..33, y=14..33)
    for (var y = 14; y < 34; y++) {
      for (var x = 14; x < 34; x++) {
        final idx = (y * w + x) * 4;
        rgba[idx] = 50;
        rgba[idx + 1] = 90;
        rgba[idx + 2] = 170;
        rgba[idx + 3] = 255;
      }
    }

    final sprite = pixelizeRgbaToPetSprite(
      rgba,
      width: w,
      height: h,
      id: 'custom-shot',
      name: '截图去底测试',
      gridSize: 32,
    );

    expect(sprite, isNotNull);
    // Corners must NOT be white background; the character was tightly cropped and has zero white box
    expect(sprite!.palette.values.where((c) => c != null && c.r > 0.9 && c.g > 0.9 && c.b > 0.9), isEmpty);
  });
}
