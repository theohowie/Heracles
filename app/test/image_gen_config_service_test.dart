import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/services/image_gen_config_service.dart';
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
    baseUrl: 'https://chat.example.com/v1',
    apiKey: 'sk-active-secret-123',
    model: 'deepseek-chat',
    enabled: true,
  );

  test('disabled or missing model returns null capability', () async {
    final svc = ImageGenConfigService.instance;
    await svc.save(const ImageGenConfig(enabled: false, model: 'gpt-image-1'));
    expect(svc.buildCapability(activeProvider: active), isNull);

    await svc.save(const ImageGenConfig(enabled: true, model: '   '));
    expect(svc.buildCapability(activeProvider: active), isNull);
  });

  test('reuses active provider key and url when reuseActiveProvider is true',
      () async {
    final svc = ImageGenConfigService.instance;
    await svc.save(
      const ImageGenConfig(
        enabled: true,
        reuseActiveProvider: true,
        model: 'gpt-image-1',
      ),
    );
    expect(svc.buildCapability(activeProvider: active), isNotNull);
    expect(svc.buildCapability(activeProvider: null), isNull);
  });

  test('uses custom url/key and keeps API key out of SharedPreferences',
      () async {
    final svc = ImageGenConfigService.instance;
    await svc.save(
      const ImageGenConfig(
        enabled: true,
        reuseActiveProvider: false,
        baseUrl: 'https://img.example.com/v1',
        apiKey: 'sk-image-secret-999',
        model: 'flux-schnell',
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('heracles.image_gen.config') ?? '';
    expect(raw, isNot(contains('sk-image-secret-999')));
    expect(raw, contains('flux-schnell'));
    expect(svc.buildCapability(activeProvider: null), isNotNull);
  });
}
