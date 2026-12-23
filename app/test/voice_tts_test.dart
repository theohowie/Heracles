import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/media_gen_config_services.dart';
import 'package:heracles/services/voice_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

void main() {
  group('cleanForSpeech', () {
    test('replaces fenced code blocks and strips markdown noise', () {
      const raw = '## 结论\n看这里 **重点**：[文档](https://example.com) '
          '![图示](a.png)\n```dart\nvoid main() {}\n```\n完成！';
      final cleaned = cleanForSpeech(raw);
      expect(cleaned, contains('结论'));
      expect(cleaned, contains('重点'));
      expect(cleaned, contains('文档'));
      expect(cleaned, contains('图示'));
      expect(cleaned, contains('代码已显示在屏幕上'));
      expect(cleaned, isNot(contains('https://')));
      expect(cleaned, isNot(contains('```')));
      expect(cleaned, isNot(contains('**')));
    });
  });

  group('SentenceStreamBuffer', () {
    test('emits complete sentences on punctuation and flushes remainder', () {
      final buf = SentenceStreamBuffer();
      expect(buf.push('你好'), isEmpty);
      expect(buf.push('，世界！接下来'), ['你好，世界！']);
      expect(buf.push('我们开始。好吗？'), ['接下来我们开始。', '好吗？']);
      expect(buf.push('尾句没有句号'), isEmpty);
      expect(buf.flush(), '尾句没有句号');
      expect(buf.flush(), isNull);
    });
  });

  group('Cloud TTS & VoiceVadController', () {
    test('normalizes OpenAI-compatible audio/speech endpoint', () {
      expect(
        normalizeAudioSpeechEndpoint('https://api.example.com'),
        'https://api.example.com/v1/audio/speech',
      );
      expect(
        normalizeAudioSpeechEndpoint('https://api.example.com/v1/'),
        'https://api.example.com/v1/audio/speech',
      );
    });

    test('emits utterance once silence window expires', () async {
      final emitted = <String>[];
      final vad = VoiceVadController(
        silenceWindow: const Duration(milliseconds: 40),
        onUtteranceComplete: emitted.add,
      );
      vad.onPartial('帮我看看');
      await Future<void>.delayed(const Duration(milliseconds: 15));
      vad.onPartial('帮我看看今天的天气');
      expect(emitted, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(emitted, ['帮我看看今天的天气']);
      vad.dispose();
    });

    test('falls back to offline system tts when cloud tts is disabled',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues(<String, Object>{});
      installSecureStorageMock();
      await CloudTtsConfigService.instance.save(const CloudTtsConfig(enabled: false));

      final calls = <String>[];
      const ch = MethodChannel('heracles/device_tts_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, (call) async {
        calls.add(call.method);
        return <String, dynamic>{'ok': true};
      });

      final tts = VoiceTtsService(channel: ch);
      final ok = await tts.speak('你好，**世界**！');
      expect(ok, isTrue);
      expect(calls, ['tts.speak']);
    });
  });
}
