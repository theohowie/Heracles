import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/services/device_settings_capability.dart';
import 'package:heracles/services/image_gen_config_service.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('lists and updates preferences + image gen config live', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
    final ctrl = await SettingsController.load();
    final cap = DeviceSettingsCapability(
      controller: ctrl,
      imageGenService: ImageGenConfigService.instance,
    );

    final listed = await cap.listSettings();
    expect(listed, isA<CapabilitySuccess>());
    final jsonText = (listed as CapabilitySuccess).data;
    expect(jsonText, contains('appearance'));
    expect(jsonText, contains('image_gen_enabled'));
    expect(jsonText, isNot(contains('api_key')));

    await cap.updateSetting(key: 'appearance', value: 'dark');
    expect(ctrl.value.appearance, AppAppearance.dark);

    await cap.updateSetting(key: 'font_size', value: 18);
    expect(ctrl.value.fontSize, 18.0);

    await cap.updateSetting(key: 'minimal_mode', value: true);
    expect(ctrl.value.minimalMode, isTrue);

    await cap.updateSetting(key: 'language', value: 'en');
    expect(ctrl.value.language, AppLanguage.en);

    await cap.updateSetting(key: 'image_gen_enabled', value: true);
    await cap.updateSetting(key: 'image_gen_model', value: 'gpt-image-1');
    expect(ImageGenConfigService.instance.config.enabled, isTrue);
    expect(ImageGenConfigService.instance.config.model, 'gpt-image-1');

    final badEnum = await cap.updateSetting(key: 'appearance', value: 'neon');
    expect(badEnum, isA<CapabilityFailure>());

    final denied = await cap.updateSetting(key: 'api_key', value: 'sk-123');
    expect(denied, isA<CapabilityFailure>());
  });
}
