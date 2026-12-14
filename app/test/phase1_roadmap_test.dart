import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/models/session_usage.dart';
import 'package:heracles/services/self_signed_http_overrides.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/services/usage_math.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecureStorageMock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(removeSecureStorageMock);

  test('#04：主流模型估算费用准确，未知模型诚实返回 null / —', () {
    final usage = SessionUsage.ofTurn(
      promptTokens: 500000,
      cachedTokens: 250000,
      outputTokens: 100000,
      wallMs: 1000,
      requestedTool: false,
    );
    // DeepSeek Chat: 250k uncached * 2/1M + 250k cached * 0.5/1M + 100k out * 8/1M
    // = 0.5 + 0.125 + 0.8 = 1.425 CNY
    final cost = estimateSessionCostCny(
      modelName: 'deepseek-chat',
      usage: usage,
    );
    expect(cost, isNotNull);
    expect(cost!, closeTo(1.425, 0.001));
    expect(formatEstimatedCostCny(cost), '约 ¥1.43');

    final unknown = estimateSessionCostCny(
      modelName: 'my-custom-unknown-llm',
      usage: usage,
    );
    expect(unknown, isNull);
    expect(formatEstimatedCostCny(unknown), '—');
  });

  test('#08：私网与 Tailscale 主机识别准确，公网域名不放行自签证书', () {
    expect(isPrivateOrTailscaleHost('localhost'), isTrue);
    expect(isPrivateOrTailscaleHost('127.0.0.1'), isTrue);
    expect(isPrivateOrTailscaleHost('192.168.1.88'), isTrue);
    expect(isPrivateOrTailscaleHost('10.0.0.5'), isTrue);
    expect(isPrivateOrTailscaleHost('172.16.8.1'), isTrue);
    expect(isPrivateOrTailscaleHost('100.88.12.34'), isTrue); // Tailscale CGNAT
    expect(isPrivateOrTailscaleHost('ollama.mybox.ts.net'), isTrue);
    expect(isPrivateOrTailscaleHost('nas.local'), isTrue);

    expect(isPrivateOrTailscaleHost('api.openai.com'), isFalse);
    expect(isPrivateOrTailscaleHost('api.deepseek.com'), isFalse);
    expect(isPrivateOrTailscaleHost('8.8.8.8'), isFalse);
  });

  test('#04 & #08：预算阈值与自签证书开关正确持久化', () async {
    final ctrl = await SettingsController.load();
    expect(ctrl.value.sessionBudgetAlertCny, 0.0);
    expect(ctrl.value.allowSelfSignedCerts, isFalse);

    await ctrl.setSessionBudgetAlertCny(5.0);
    await ctrl.setAllowSelfSignedCerts(true);

    final reloaded = await SettingsController.load();
    expect(reloaded.value.sessionBudgetAlertCny, 5.0);
    expect(reloaded.value.allowSelfSignedCerts, isTrue);
  });
}
