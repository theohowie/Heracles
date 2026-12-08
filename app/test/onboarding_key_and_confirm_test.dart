// **引导页新增两步：连接模型 / 操控手机确认方式**（2026-12-02）
//
// 用户要求：
// · 「引导页要设置 key」
// · 「引导页要设置操控手机确认方式」
//
// 锁住四件事：
//   ① 第 3 步是「连接模型」，且**没有 Key 时不许下一步、也不给跳过**；
//   ② 填完 Key 点保存 → 真的落库 → 「下一步」变可用；
//   ③ 第 4 步是「操控手机确认方式」，三个选项都在；
//   ④ 点某个确认方式 → 真的写进设置（ConfirmMode）。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/screens/onboarding_wizard.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/h_ui/h_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void mockChannels() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('heracles/sandbox'),
        (call) async {
      if (call.method == 'status') {
        return <String, Object?>{
          'ok': true,
          'installed': true,
          'rootfsSummary': 'bundled-minimal',
          'prootReady': true,
          'channels': <Object?>[],
        };
      }
      return <String, Object?>{'ok': true};
    });
    m.setMockMethodCallHandler(const MethodChannel('heracles/command'),
        (call) async {
      if (call.method == 'devicePermissions') {
        return <String, Object?>{};
      }
      return <String, Object?>{'ok': true};
    });
    m.setMockMethodCallHandler(const MethodChannel('heracles/device'),
        (call) async {
      return <String, Object?>{'ok': true};
    });
  }

  Future<SettingsController> pumpWizard(
    WidgetTester tester, {
    bool seedKey = false,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
    mockChannels();
    final settings = await SettingsController.load();
    if (seedKey) {
      final p = settings.value.providers.first;
      await settings.updateProvider(p.copyWith(apiKey: 'sk-seed', enabled: true));
      await settings.setActiveProvider(p.id);
    }
    await tester.pumpWidget(MaterialApp(
      builder: (context, inner) => HueScope(
        hue: Hue.lightHue,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: OnboardingWizard(settings: settings, onDone: () {}),
    ));
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return settings;
  }

  Future<void> tapNext(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
  }

  testWidgets('第 3 步「连接模型」：没 Key 时不能下一步、也不给跳过', (tester) async {
    await pumpWizard(tester);

    // 第 1 → 2 步
    await tapNext(tester);
    expect(find.text('第 2 步 · 选择外观'), findsOneWidget);
    await tapNext(tester);

    expect(find.text('第 3 步 · 连接模型'), findsOneWidget,
        reason: '用户要求引导页能设置 Key');
    // 添加第三方入口在
    expect(find.byKey(const Key('onboarding-add-provider')), findsOneWidget);
    // 没有 Key ⇒ 下一步禁用
    final next = tester
        .widget<HButton>(find.byKey(const Key('onboarding-next')));
    expect(next.onPressed, isNull, reason: '没配 Key 不许进下一步');
    // 也不给"跳过"（没 Key 进主界面只会 401）
    expect(find.byKey(const Key('onboarding-skip')), findsNothing);
    // 点编辑弹出配置抽屉，三个输入框都在抽屉里
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('onboarding-base-url')), findsOneWidget);
    expect(find.byKey(const Key('onboarding-model')), findsOneWidget);
    expect(find.byKey(const Key('onboarding-api-key')), findsOneWidget);
  });

  testWidgets('第 3 步：抽屉填 Key 并保存 ⇒ 真的落库、下一步变可用', (tester) async {
    final settings = await pumpWizard(tester);
    await tapNext(tester);
    await tapNext(tester);

    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const Key('onboarding-api-key')), 'sk-real-test');
    await tester.pump();

    final save = find.byKey(const Key('onboarding-save-key'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    // 真的写进设置（不是只改 UI）
    expect(settings.value.hasUsableProvider, isTrue,
        reason: '保存后必须有可用 provider');
    final next = tester
        .widget<HButton>(find.byKey(const Key('onboarding-next')));
    expect(next.onPressed, isNotNull, reason: '配好 Key 后必须能继续');
  });

  testWidgets('第 4 步「操控手机确认方式」：三个选项都在，点选真的落库', (tester) async {
    final settings = await pumpWizard(tester, seedKey: true);
    await tapNext(tester); // 2 外观
    await tapNext(tester); // 3 连接模型（已预置 Key）
    await tapNext(tester); // 4 确认方式

    expect(find.text('第 4 步 · 操控手机确认方式'), findsOneWidget);
    for (final mode in ConfirmMode.values) {
      expect(find.byKey(Key('confirm-mode-${mode.name}')), findsOneWidget,
          reason: '「${mode.label}」必须在');
    }

    // 点「始终免确认」⇒ 真的写进设置
    await tester.tap(find.byKey(const Key('confirm-mode-always')));
    await tester.pumpAndSettle();
    expect(settings.value.confirmMode, ConfirmMode.always,
        reason: '选中的确认方式必须真的落库');
  });
}
