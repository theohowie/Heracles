import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/services/media_gen_config_services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
  });

  const active = ModelProviderConfig(
    id: 'p1',
    name: 'Test',
    baseUrl: 'https://api.example.com/v1',
    apiKey: 'sk-active-secret-111',
    model: 'deepseek-chat',
    enabled: true,
  );

  test('VideoGenConfigService defaults closed and keeps API keys out of prefs',
      () async {
    final svc = VideoGenConfigService.instance;
    await svc.save(const VideoGenConfig(enabled: false, model: 'kling'));
    expect(svc.buildCapability(activeProvider: active), isNull);

    await svc.save(
      const VideoGenConfig(
        enabled: true,
        reuseActiveProvider: false,
        baseUrl: 'https://vid.example.com/v1',
        apiKey: 'sk-video-secret-222',
        model: 'wan',
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('heracles.video_gen.config') ?? '';
    expect(raw, isNot(contains('sk-video-secret-222')));
    expect(svc.buildCapability(activeProvider: null), isNotNull);
  });

  test('CloudTtsConfigService saves voice metadata and isolates API key',
      () async {
    final svc = CloudTtsConfigService.instance;
    await svc.save(
      const CloudTtsConfig(
        enabled: true,
        reuseActiveProvider: false,
        baseUrl: 'https://tts.example.com/v1',
        apiKey: 'sk-tts-secret-333',
        model: 'tts-1',
        voice: 'nova',
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('heracles.cloud_tts.config') ?? '';
    expect(raw, isNot(contains('sk-tts-secret-333')));
    expect(raw, contains('nova'));
  });
}
