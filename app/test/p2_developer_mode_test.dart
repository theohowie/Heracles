import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/screens/settings_screen.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/theme/app_theme.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecureStorageMock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(removeSecureStorageMock);

  testWidgets('P2：开发者模式默认关闭隐藏高级入口，打开后立即显示', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = await SettingsController.load();
    expect(settings.value.developerMode, isFalse);

    await tester.pumpWidget(
      HueScope(
        hue: Hue.lightHue,
        child: MaterialApp(
          theme: buildHeraclesTheme(),
          home: SettingsScreen(controller: settings),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 默认关闭：隐藏 Agent 档案 / 沙箱 / 搜索服务
    expect(find.text('Agent 档案'), findsNothing);
    expect(find.text('沙箱'), findsNothing);
    expect(find.text('搜索服务'), findsNothing);

    // 滚动右侧通用设置列表并打开「开发者模式」开关
    final devSwitch = find.byKey(const Key('settings-developer-mode-switch'));
    await tester.scrollUntilVisible(
      devSwitch,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(devSwitch);
    await tester.pumpAndSettle();

    expect(settings.value.developerMode, isTrue);
    expect(find.text('Agent 档案'), findsOneWidget);
    expect(find.text('沙箱'), findsOneWidget);
    expect(find.text('搜索服务'), findsOneWidget);
  });
}
