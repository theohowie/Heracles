import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

String _text(AgentToolResult r) {
  final parts = r.contents ??
      (r.content == null ? const <UserContentPart>[] : <UserContentPart>[r.content!]);
  return parts.map((p) => p is TextPart ? p.text : p.toString()).join('\n');
}

/// Minimal valid PNG header bytes (passes magic check).
final Uint8List _fakePng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
]);

class _FakeWorkspace extends WorkspaceCapability {
  final Map<String, List<int>> written = <String, List<int>>{};

  @override
  Future<CapabilityResult> writeBytes(
    String path,
    List<int> bytes, {
    int maxBytes = 20 * 1024 * 1024,
  }) async {
    written[path] = bytes;
    return CapabilitySuccess('saved $path');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeImageGen implements ImageGenCapability {
  _FakeImageGen(this.result);
  final CapabilityResult result;

  @override
  Future<CapabilityResult> generateImage({
    required String prompt,
    String? size,
    String? quality,
    Uint8List? referenceImageBytes,
    String? referenceMimeType,
  }) async =>
      result;
}

void main() {
  group('normalizeImageGenEndpoint', () {
    test('normalizes bare origin, /v1, trailing slash, and full path', () {
      expect(
        normalizeImageGenEndpoint('https://api.example.com'),
        'https://api.example.com/v1/images/generations',
      );
      expect(
        normalizeImageGenEndpoint('https://api.example.com/'),
        'https://api.example.com/v1/images/generations',
      );
      expect(
        normalizeImageGenEndpoint('https://api.example.com/v1'),
        'https://api.example.com/v1/images/generations',
      );
      expect(
        normalizeImageGenEndpoint('https://api.example.com/v1/images/generations/'),
        'https://api.example.com/v1/images/generations',
      );
      expect(
        normalizeImageEditEndpoint('https://api.example.com/v1'),
        'https://api.example.com/v1/images/edits',
      );
      expect(
        normalizeVideoGenEndpoint('https://api.example.com'),
        'https://api.example.com/v1/videos/generations',
      );
    });
  });

  group('isBlockedImageDownloadHost', () {
    test('blocks loopback, private IPs, and non-http schemes', () {
      expect(isBlockedImageDownloadHost(Uri.parse('http://127.0.0.1/a.png')), isTrue);
      expect(isBlockedImageDownloadHost(Uri.parse('http://localhost/a.png')), isTrue);
      expect(isBlockedImageDownloadHost(Uri.parse('http://10.0.0.1/a.png')), isTrue);
      expect(isBlockedImageDownloadHost(Uri.parse('http://192.168.1.2/a.png')), isTrue);
      expect(isBlockedImageDownloadHost(Uri.parse('http://172.16.0.5/a.png')), isTrue);
      expect(isBlockedImageDownloadHost(Uri.parse('http://169.254.169.254/latest')), isTrue);
      expect(isBlockedImageDownloadHost(Uri.parse('file:///etc/passwd')), isTrue);
    });

    test('allows public https URLs', () {
      expect(isBlockedImageDownloadHost(Uri.parse('https://cdn.example.com/img.png')), isFalse);
    });
  });

  group('redactImageGenError', () {
    test('redacts exact key, sk-* tokens, and Bearer tokens', () {
      const secret = 'my-super-secret-key-999';
      final cleaned = redactImageGenError(
        'err key=$secret Authorization: Bearer abcdef123456 sk-9876543210xyz',
        secret,
      );
      expect(cleaned, isNot(contains(secret)));
      expect(cleaned, isNot(contains('abcdef123456')));
      expect(cleaned, isNot(contains('sk-9876543210xyz')));
      expect(cleaned, contains('***'));
    });
  });

  group('generate_image tool', () {
    test('fails closed when imageGen capability is not configured', () async {
      final ws = _FakeWorkspace();
      final caps = Capabilities(workspace: ws);
      final tools = buildImageTools(ToolFactory(caps), caps);
      final genTool = tools.firstWhere((t) => t.name == 'generate_image');
      final res = await genTool.executable!(<String, dynamic>{
        'prompt': 'a cat',
        'output_path': 'assets/cat.png',
      });
      expect(_text(res), contains('未配置生图模型'));
      expect(ws.written, isEmpty);
    });

    test('validates magic bytes, writes to workspace, and queues preview', () async {
      final ws = _FakeWorkspace();
      final queued = <PendingViewedImage>[];
      final caps = Capabilities(
        workspace: ws,
        imageGen: _FakeImageGen(
          CapabilitySuccess(
            'ok',
            metadata: <String, dynamic>{
              'bytes': _fakePng,
              'revised_prompt': 'cinematic cat',
            },
          ),
        ),
      );
      final tools = buildImageTools(
        ToolFactory(caps),
        caps,
        onImageLoaded: queued.add,
      );
      final genTool = tools.firstWhere((t) => t.name == 'generate_image');
      final res = await genTool.executable!(<String, dynamic>{
        'prompt': 'a cat',
        'output_path': 'assets/cat.png',
      });
      expect(_text(res), contains('assets/cat.png'));
      expect(_text(res), contains('![assets/cat.png](assets/cat.png)'));
      expect(ws.written['assets/cat.png'], _fakePng);
      expect(queued.length, 1);
      expect(queued.first.path, 'assets/cat.png');
      expect(queued.first.image.mimeType, 'image/png');
    });

    test('rejects invalid non-image bytes without writing', () async {
      final ws = _FakeWorkspace();
      final caps = Capabilities(
        workspace: ws,
        imageGen: _FakeImageGen(
          CapabilitySuccess(
            'ok',
            metadata: <String, dynamic>{
              'bytes': Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
            },
          ),
        ),
      );
      final tools = buildImageTools(ToolFactory(caps), caps);
      final genTool = tools.firstWhere((t) => t.name == 'generate_image');
      final res = await genTool.executable!(<String, dynamic>{
        'prompt': 'a cat',
        'output_path': 'assets/cat.png',
      });
      expect(_text(res), contains('不是有效的'));
      expect(ws.written, isEmpty);
    });
  });
}
