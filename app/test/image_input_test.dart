import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/attachment.dart';
import 'package:heracles/services/image_input.dart';

// 1x1 valid transparent PNG
const _kValidPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('prepareImageParts reads small valid PNG without failing', () async {
    final tmpDir = await Directory.systemTemp.createTemp('heracles_img_test_');
    try {
      final pngFile = File('${tmpDir.path}/sample.png');
      await pngFile.writeAsBytes(base64Decode(_kValidPngBase64));

      final result = await prepareImageParts([
        HAttachment(
          id: 'att-1',
          name: 'sample.png',
          path: pngFile.path,
          kind: AttachmentKind.image,
        ),
      ]);

      expect(result.notes, isEmpty);
      expect(result.hasImages, isTrue);
      expect(result.images.length, 1);
      expect(result.images.first.mimeType, 'image/png');
      expect(result.images.first.base64Data, isNotEmpty);
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });

  test('prepareImageParts reports note on corrupt non-image bytes', () async {
    final tmpDir = await Directory.systemTemp.createTemp('heracles_img_bad_');
    try {
      final badFile = File('${tmpDir.path}/corrupt.png');
      await badFile.writeAsString('definitely not a png');

      final result = await prepareImageParts([
        HAttachment(
          id: 'att-2',
          name: 'corrupt.png',
          path: badFile.path,
          kind: AttachmentKind.image,
        ),
      ]);

      expect(result.hasImages, isFalse);
      expect(result.notes, isNotEmpty);
      expect(result.notes.first, contains('格式不支持'));
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });
}
