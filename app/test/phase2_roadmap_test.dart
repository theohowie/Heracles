import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/services/config_backup_service.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/services/usage_math.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/code_editor_view.dart';
import 'package:heracles/widgets/math_tex_view.dart';
import 'package:heracles/widgets/tool_call_card.dart' show MarkdownLite;

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecureStorageMock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(removeSecureStorageMock);

  testWidgets('#07：MarkdownLite 渲染块级与行内 LaTeX 数学公式', (tester) async {
    expect(containsInlineMath(r'圆面积为 $S = \pi r^2$'), isTrue);
    expect(containsInlineMath(r'价格是 100 元'), isFalse);

    await tester.pumpWidget(
      HueScope(
        hue: Hue.lightHue,
        child: MaterialApp(
          theme: buildHeraclesTheme(),
          home: const Scaffold(
            body: MarkdownLite(
              text: '求根公式：\n\$\$\nx = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}\n\$\$\n以及 \$\\alpha + \\beta = \\pi\$',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('math-tex-block')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('#10：highlightCodeLine 正确切分关键字、字符串与注释', () {
    final spans = highlightCodeLine(
      'final msg = "hello"; // note',
      dark: false,
      baseColor: Colors.black,
    );
    expect(spans.length, greaterThan(3));
    expect(spans.map((s) => s.text).join(), 'final msg = "hello"; // note');
  });

  test('#13：PrivacyRedactor 双向脱敏与无损还原', () {
    final redactor = PrivacyRedactor();
    const raw =
        '姓名：张三，学号：2023008899，手机 13812345678，邮箱 test@school.edu.cn，身份证 110101199901011234';
    final masked = redactor.redact(raw);
    expect(masked, isNot(contains('张三')));
    expect(masked, isNot(contains('2023008899')));
    expect(masked, isNot(contains('13812345678')));
    expect(masked, isNot(contains('test@school.edu.cn')));
    expect(masked, isNot(contains('110101199901011234')));
    expect(masked, contains('[NAME_1]'));
    expect(masked, contains('[PHONE_1]'));

    final restored = redactor.restore('请通知 $masked 同学');
    expect(restored, '请通知 $raw 同学');
  });

  test('#18：ConfigBackupService 默认脱敏不包含 API Key，且可完整恢复偏好', () async {
    final ctrl = await SettingsController.load();
    await ctrl.setDeveloperMode(true);
    await ctrl.setPrivacyRedactEnabled(true);
    await ctrl.setSessionBudgetAlertCny(5.0);

    final jsonWithoutKeys = ConfigBackupService.exportJson(
      ctrl.value,
      includeApiKeys: false,
    );
    expect(jsonWithoutKeys, contains('"includesApiKeys": false'));

    // 模拟换机清空后恢复
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final fresh = await SettingsController.load();
    expect(fresh.value.developerMode, isFalse);
    final res = await ConfigBackupService.importJson(jsonWithoutKeys, fresh);
    expect(res.ok, isTrue);
    expect(fresh.value.developerMode, isTrue);
    expect(fresh.value.privacyRedactEnabled, isTrue);
    expect(fresh.value.sessionBudgetAlertCny, 5.0);
  });

  test('#20：吞吐速度与脱敏 URL 计算准确且绝不保留 query key', () {
    expect(formatThroughputTokPerSec(150, 3000), '50.0 tok/s');
    expect(formatThroughputTokPerSec(0, 3000), '—');
    expect(
      sanitizeEndpointUrl('https://api.example.com:8443/v1/chat?api_key=sk-secret'),
      'https://api.example.com:8443/v1/chat',
    );
  });
}
