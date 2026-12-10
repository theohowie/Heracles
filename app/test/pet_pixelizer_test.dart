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
}
