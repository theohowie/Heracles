// **引导页第三步：模型能「选」，不再只能手打**（2026-12-03 用户报）。
//
// 用户原话：「引导页的第三步不能选模型，修复一下」。
// 修法：模型输入框右侧加「选择」→ 弹层列出 provider 模型目录；
// 目录空/不全时可在弹层里「获取可用模型」（GET /v1/models）。
// 本测试钉住：选项真的来自模型目录、点选后模型框真的变成那个 id。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart' show ProviderProtocol;
import 'package:heracles/screens/onboarding_wizard.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/theme/app_theme.dart';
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

  Future<SettingsController> pumpWizard(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
    addTearDown(removeSecureStorageMock);
    mockChannels();
    final settings = await SettingsController.load();
    // 预置一条「已连接 + 有模型目录」的 provider（真实设备上的形状）。
    final p = settings.value.providers.first;
    await settings.updateProvider(p.copyWith(
      apiKey: 'sk-seed',
      enabled: true,
      model: 'deepseek-chat',
      modelCatalog: const <String>['deepseek-chat', 'deepseek-reasoner'],
    ));
    await settings.setActiveProvider(p.id);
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
    final next = find.byKey(const Key('onboarding-next'));
    await tester.ensureVisible(next);
    await tester.pumpAndSettle();
    await tester.tap(next);
    await tester.pumpAndSettle();
  }

  String modelText(WidgetTester tester) {
    final field = find.descendant(
      of: find.byKey(const Key('onboarding-model')),
      matching: find.byType(TextField),
    );
    return tester.widget<TextField>(field).controller!.text;
  }

  testWidgets('第三步：点「选择」→ 列目录模型 → 点选后模型框变成该 id',
      (tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpWizard(tester);
    await tapNext(tester); // 2 外观
    await tapNext(tester); // 3 连接模型
    expect(find.text('第 3 步 · 连接模型'), findsOneWidget);

    // 点开第一条提供商的配置抽屉
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();

    // 前置：模型框里有值（否则下面的"变化"无法证明是"选"出来的）
    expect(modelText(tester), 'deepseek-chat');

    // 打开模型选择弹层
    final pick = find.byKey(const Key('onboarding-model-pick'));
    await tester.ensureVisible(pick);
    await tester.pumpAndSettle();
    await tester.tap(pick);
    await tester.pumpAndSettle();

    // 选项来自 provider 的模型目录（不是写死的固定清单）
    expect(find.byKey(const Key('onboarding-model-option-deepseek-chat')),
        findsOneWidget);
    final other =
        find.byKey(const Key('onboarding-model-option-deepseek-reasoner'));
    expect(other, findsOneWidget,
        reason: '模型目录里的其它模型必须可选（用户报的就是"不能选模型"）');

    // 点选另一个模型 ⇒ 弹层收起、模型框更新
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(modelText(tester), 'deepseek-reasoner');

    // 仍然可以手打（目录外 ID 直发是既有能力，不能被选模型覆盖掉）
    await tester.enterText(
        find.byKey(const Key('onboarding-model')), 'my-private-model');
    await tester.pump();
    expect(modelText(tester), 'my-private-model');
  });

  testWidgets('第三步：没有模型目录时也不假装有（空态 + 仍可手打）', (tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
    addTearDown(removeSecureStorageMock);
    mockChannels();
    final settings = await SettingsController.load();
    final p = settings.value.providers.first;
    await settings.updateProvider(p.copyWith(
      apiKey: 'sk-seed',
      enabled: true,
      model: '',
      modelCatalog: const <String>[],
    ));
    await settings.setActiveProvider(p.id);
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
    await tapNext(tester);
    await tapNext(tester);
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();

    final pick = find.byKey(const Key('onboarding-model-pick'));
    await tester.ensureVisible(pick);
    await tester.pumpAndSettle();
    await tester.tap(pick);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('onboarding-model-empty')), findsOneWidget,
        reason: '目录为空时不许编造模型清单');
    expect(find.byKey(const Key('onboarding-model-fetch')), findsOneWidget,
        reason: '目录为空时给真实拉取入口（GET /v1/models），不猜');
    // 关掉弹层，仍可手打
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('onboarding-model')), 'manual-model');
    await tester.pump();
    expect(modelText(tester), 'manual-model');
  });

  testWidgets('第三步：能选 API 协议，且保存后真的落库（Anthropic）', (tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final settings = await pumpWizard(tester);
    await tapNext(tester); // 2 外观
    await tapNext(tester); // 3 连接模型
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();

    // 默认协议 = OpenAI Chat（与设置页同默认）
    expect(find.text('API 协议'), findsOneWidget);

    final row = find.byKey(const Key('onboarding-protocol'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    // 三个协议都在
    for (final p in ProviderProtocol.values) {
      expect(find.byKey(Key('onboarding-protocol-${p.name}')), findsOneWidget,
          reason: '协议「${p.label}」必须可选');
    }

    await tester
        .tap(find.byKey(const Key('onboarding-protocol-anthropic')));
    await tester.pumpAndSettle();
    expect(find.text(ProviderProtocol.anthropic.label), findsWidgets,
        reason: '选完协议要立刻显示在行里');

    // 非 OpenAI 轨不显示「测试连接」（那按钮只发 OpenAI wire，测其它协议=假结论）
    expect(find.text('测试连接'), findsNothing);

    // 保存后真的写进 provider（不是只改 UI）
    final save = find.byKey(const Key('onboarding-save-key'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    final saved = settings.value.providers
        .firstWhere((p) => p.id == settings.value.providers.first.id);
    expect(saved.protocol, ProviderProtocol.anthropic,
        reason: '用户选的协议必须真的落库');
  });
}
