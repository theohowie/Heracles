import 'dart:typed_data';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';
import 'support/tool_result.dart';

class _MemWs implements WorkspaceCapability {
  _MemWs(this.files);
  final Map<String, Uint8List> files;

  @override
  Future<CapabilityResult> readBytes(
    String path, {
    int? maxBytes,
  }) async {
    final data = files[path];
    if (data == null) return CapabilityFailure('文件不存在：$path');
    return CapabilitySuccess('', metadata: <String, dynamic>{'bytes': data});
  }

  String? lastHtmlPath;
  String? lastOutputPath;

  @override
  Future<CapabilityResult> renderHtmlToImage({
    required String htmlPath,
    required String outputPath,
    int width = 1080,
    int height = 1920,
    bool fullPage = true,
    int delayMs = 600,
  }) async {
    lastHtmlPath = htmlPath;
    lastOutputPath = outputPath;
    return CapabilitySuccess('已渲染 $htmlPath -> $outputPath');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  // 最小合法 1×1 PNG
  final tinyPng = Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  ]);

  test('detectImageMime 正确识别 PNG / JPEG 并拒绝非图片', () {
    expect(detectImageMime(tinyPng), 'image/png');
    expect(
      detectImageMime(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])),
      'image/jpeg',
    );
    expect(detectImageMime(Uint8List.fromList([0x48, 0x65, 0x6C, 0x6C])), isNull);
  });

  test('view_image 读取合法图片触发 onImageLoaded，非法文件返回失败', () async {
    final loaded = <PendingViewedImage>[];
    final caps = Capabilities(
      workspace: _MemWs({
        'shots/home.png': tinyPng,
        'notes.txt': Uint8List.fromList([0x68, 0x65, 0x6C, 0x6C, 0x6F]),
      }),
    );
    final factory = ToolFactory(caps);
    final tools = buildImageTools(
      factory,
      caps,
      onImageLoaded: loaded.add,
    );
    final tool = tools.firstWhere((t) => t.name == 'view_image');

    final okRes = await tool.executable!(<String, dynamic>{
      'path': 'shots/home.png',
    });
    expect(textOf(okRes), contains('已加载图像'));
    expect(tool.resultIsError!(okRes), isFalse);
    expect(loaded, hasLength(1));
    expect(loaded.single.path, 'shots/home.png');
    expect(loaded.single.image.mimeType, 'image/png');
    expect(loaded.single.image.base64Data, isNotEmpty);

    final badRes = await tool.executable!(<String, dynamic>{
      'path': 'notes.txt',
    });
    expect(tool.resultIsError!(badRes), isTrue);
    expect(loaded, hasLength(1));
  });

  test('render_html_to_image 校验后缀、默认推导 .png 并调用能力层', () async {
    final ws = _MemWs(const {});
    final caps = Capabilities(workspace: ws);
    final factory = ToolFactory(caps);
    final renderTool = buildImageTools(factory, caps)
        .firstWhere((t) => t.name == 'render_html_to_image');

    final res = await renderTool.executable!(<String, dynamic>{
      'html_path': 'web/demo.html',
    });
    expect(renderTool.resultIsError!(res), isFalse);
    expect(ws.lastHtmlPath, 'web/demo.html');
    expect(ws.lastOutputPath, 'web/demo.png');

    final badHtml = await renderTool.executable!(<String, dynamic>{
      'html_path': 'notes.txt',
    });
    expect(renderTool.resultIsError!(badHtml), isTrue);

    final badOut = await renderTool.executable!(<String, dynamic>{
      'html_path': 'web/demo.html',
      'output_path': 'web/demo.gif',
    });
    expect(renderTool.resultIsError!(badOut), isTrue);
  });
}
