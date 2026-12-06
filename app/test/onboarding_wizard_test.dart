import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/screens/onboarding_wizard.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/theme_reveal.dart';
import 'package:heracles/widgets/settings_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

/// **4 步引导向导**（2026-11-26 用户口述）。
///
/// 用户原话：
/// 1「沙箱激活，此页不可以跳过」；
/// 2「选择外观，有默认选择可以直接下一步」；
/// 3「权限页开启，每开一项权限立马就去获取，不要假获取（文件访问、后台运行、
///    无障碍、悬浮窗、自启动、电池无限制），可以跳过」；
/// 4「语音识别，可以跳过」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 沙箱已激活 / 权限镜像（让页面能渲染出目标状态）。
  void mockChannels({
    required bool sandboxInstalled,
    Map<String, Object?> perms = const <String, Object?>{},
    required List<MethodCall> calls,
    Map<String, Object?>? sandboxStatus,
  }) {
    final sandbox = TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger;
    sandbox.setMockMethodCallHandler(const MethodChannel('heracles/sandbox'), (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'status') {
        return sandboxStatus ??
            <String, Object?>{
              'ok': true,
              'installed': sandboxInstalled,
              'rootfsSummary': 'bundled-minimal',
              'prootReady': sandboxInstalled,
              'channels': <Object?>[],
            };
      }
      if (call.method == 'activate') {
        return <String, Object?>{'ok': true};
      }
      return <String, Object?>{'ok': true};
    });
    sandbox.setMockMethodCallHandler(const MethodChannel('heracles/command'), (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'devicePermissions':
          return perms;
        case 'devicePermission':
          return <String, Object?>{'writeSecureSettings': false};
        case 'keepaliveStatus':
          return <String, Object?>{
            'foregroundServiceRunning': false,
            'batteryIgnored': false,
          };
        case 'requestPermission':
          return <String, Object?>{
            'ok': true,
            'action': 'requested',
            'granted': false,
          };
        case 'autostartGuide':
          return <String, Object?>{'brand': 'Xiaomi', 'path': '设置 › 应用 › 自启动'};
        case 'autostart.open':
          return <String, Object?>{'ok': true, 'opened': 'autostart'};
        case 'battery.request':
          return <String, Object?>{'ok': true, 'opened': 'request'};
        case 'battery.status':
          return <String, Object?>{'ok': true, 'exempt': false};
        default:
          return null;
      }
    });
    sandbox.setMockMethodCallHandler(const MethodChannel('heracles/device'), (
      call,
    ) async {
      calls.add(call);
      return <String, Object?>{'ok': true, 'exempt': false};
    });
    addTearDown(() {
      sandbox.setMockMethodCallHandler(
          const MethodChannel('heracles/sandbox'), null);
      sandbox.setMockMethodCallHandler(
          const MethodChannel('heracles/command'), null);
      sandbox.setMockMethodCallHandler(
          const MethodChannel('heracles/device'), null);
    });
  }

  Future<void> pumpWizard(
    WidgetTester tester, {
    required bool sandboxInstalled,
    required List<MethodCall> calls,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
    mockChannels(
      sandboxInstalled: sandboxInstalled,
      calls: calls,
    );
    final settings = await SettingsController.load();
    // ★ 2026-12-02：引导页新增「第 3 步 · 连接模型」，没配 Key 时「下一步」是禁用的。
    //   测试里预置一条可用 provider，否则走不到后面的页面。
    final seed = settings.value.providers.first;
    await settings.updateProvider(
        seed.copyWith(apiKey: 'sk-test', enabled: true));
    await settings.setActiveProvider(seed.id);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: OnboardingWizard(settings: settings, onDone: () {}),
      ),
    );
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// 前进直到出现某页标题。
  ///
  /// 引导页在 2026-12-02 新增了「连接模型 / 操控手机确认方式」两步，
  /// 旧测试里"点两次下一步"会点到错误的页 —— 按标题定位更稳。
  Future<void> goTo(WidgetTester tester, String title) async {
    for (var i = 0; i < 8; i++) {
      if (find.text(title).evaluate().isNotEmpty) return;
      final next = find.byKey(const Key('onboarding-next'));
      final w = tester.widget<CupertinoButton>(next);
      if (w.onPressed == null) {
        fail('「下一步」在这一页是禁用的，走不到 $title');
      }
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    fail('没能走到 $title');
  }
  testWidgets('第 1 步沙箱：未激活时**不能**下一步，且没有「跳过」', (tester) async {
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: false, calls: calls);

    expect(find.text('沙箱'), findsWidgets);
    // 用户裁定：此页不可以跳过 ⇒ 不出现「跳过」按钮。
    expect(find.text('跳过'), findsNothing,
        reason: '第一步是必做项，不许跳过');
    // 未激活 ⇒ 下一步按钮存在但被禁用（CupertinoButton.onPressed == null）。
    final next = tester.widget<CupertinoButton>(
      find.byKey(const Key('onboarding-next')),
    );
    expect(next.onPressed, isNull, reason: '沙箱没激活就不许进下一步');
  });

  testWidgets('第 1 步沙箱：已激活则点「下一步」进第 2 步外观', (tester) async {
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);

    expect(find.text('已激活'), findsWidgets, reason: '设置页语言：状态行写「已激活」');
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();

    expect(find.text('主题'), findsWidgets, reason: '第 2 步沿用设置页的分组标题「主题」');
// 大标题在（用户要求每页都有）
    expect(find.text('第 2 步 · 选择外观'), findsOneWidget);

    // 结构 = 设置页「外观」原样：深浅 + 主题；「显示」组按用户要求删掉
    expect(find.text('深浅'), findsOneWidget);
    expect(find.text('主题'), findsOneWidget);
    expect(find.text('显示'), findsNothing,
        reason: '「显示」组（字号/图标/玻璃）引导阶段不需要 —— 用户要求删掉');
    expect(find.text('界面字号'), findsNothing);
    expect(find.text('玻璃效果'), findsNothing);

    // 深浅三档各有一张**带图例**的卡（滚到可见再断言）
    for (final v in AppAppearance.values) {
      final card = find.byKey(Key('appearance-${v.name}'));
      await tester.scrollUntilVisible(
        card,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(card, findsOneWidget, reason: '「${v.name}」必须有带图例的卡');
    }
    expect(find.text('跟随系统'), findsWidgets);
  });

  testWidgets('第 3 步：六项权限都在，且点一项会真的发系统申请', (tester) async {
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);

    // 跳到第 3 步
    await goTo(tester, '第 5 步 · 开启权限');

    for (final label in ['文件访问', '后台运行', '无障碍服务', '悬浮窗', '自启动', '电池无限制']) {
      // ListView 惰性构建：不滚到视口内根本找不到，必须滚动查。
      await tester.scrollUntilVisible(
        find.text(label),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(label), findsOneWidget, reason: '用户点名的六项都要在：$label');
    }

    // 点「文件访问」⇒ 必须是**媒体权限**申请，不是选工作区（2026-11-27 用户指正）
    await tester.scrollUntilVisible(
      find.text('文件访问'),
      -120,
      scrollable: find.byType(Scrollable).first,
    );
    calls.clear();
    await tester.tap(find.text('文件访问'));
    await tester.pumpAndSettle();
    final fileReq =
        calls.where((c) => c.method == 'requestPermission').toList();
    expect(fileReq, isNotEmpty, reason: '文件访问必须真的申请权限');
    expect((fileReq.first.arguments as Map)['kind'], 'media',
        reason: '文件访问 = 读取图片/视频/文件的媒体权限，不是工作区选择');
    expect(calls.any((c) => c.method == 'pickWorkspace'), isFalse,
        reason: '不许再用"选工作区"冒充文件访问');

    // 点「无障碍服务」⇒ 必须真的走 requestPermission(accessibility)
    await tester.scrollUntilVisible(
      find.text('无障碍服务'),
      -120,
      scrollable: find.byType(Scrollable).first,
    );
    calls.clear();
    await tester.tap(find.text('无障碍服务'));
    await tester.pumpAndSettle();
    final req = calls.where((c) => c.method == 'requestPermission').toList();
    expect(req, isNotEmpty, reason: '不能假获取：点它必须真的拉起系统授权');
    expect((req.first.arguments as Map)['kind'], 'accessibility');

    // 点「电池无限制」⇒ 必须真的调 battery.request
    await tester.scrollUntilVisible(
      find.text('电池无限制'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    calls.clear();
    await tester.tap(find.text('电池无限制'));
    await tester.pumpAndSettle();
    expect(calls.any((c) => c.method == 'battery.request'), isTrue,
        reason: '不能假获取：电池项必须真的拉起系统白名单申请');
  });

  testWidgets('「上一步」与「下一步」并排（同一行）', (tester) async {
    // 2026-11-26 用户要求：「上一步呢？和下一步并排」。
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);

    final back = find.byKey(const Key('onboarding-back'));
    final next = find.byKey(const Key('onboarding-next'));
    expect(back, findsOneWidget);
    expect(next, findsOneWidget);

    // 同一行：垂直中心几乎相同。
    expect(
      (tester.getCenter(back).dy - tester.getCenter(next).dy).abs(),
      lessThan(2),
      reason: '上一步必须和下一步并排，不能上下堆',
    );
    // 上一步在左、下一步在右。
    expect(tester.getCenter(back).dx, lessThan(tester.getCenter(next).dx));
  });

  testWidgets('第 1 步「上一步」置灰不可点；第 2 步可以真的回退', (tester) async {
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);

    // 第 1 步：上一步禁用
    var back = tester.widget<CupertinoButton>(
      find.byKey(const Key('onboarding-back')),
    );
    expect(back.onPressed, isNull, reason: '第一步没有上一步，按钮必须置灰');

    // 进第 2 步后可回退
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(find.text('主题'), findsWidgets, reason: '第 2 步沿用设置页的分组标题「主题」');

    await tester.tap(find.byKey(const Key('onboarding-back')));
    await tester.pumpAndSettle();
    expect(find.text('沙箱'), findsWidgets,
        reason: '点「上一步」必须真的回到第 1 步');
  });

  testWidgets('「跳过」是主按钮下方的幽灵按钮，不在右上角', (tester) async {
    // 2026-11-26 用户要求：「跳过不要放到右上角，全部放到下一步按钮的下面做一个幽灵按钮」。
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);

    // 进到第 2 步（可跳过）
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();

    final skip = find.byKey(const Key('onboarding-skip'));
    final next = find.byKey(const Key('onboarding-next'));
    expect(skip, findsOneWidget);

    final skipY = tester.getCenter(skip).dy;
    final nextY = tester.getCenter(next).dy;
    expect(skipY, greaterThan(nextY),
        reason: '「跳过」必须在「下一步」按钮**下方**，不能回到右上角');

    // 不在右上角：跳过按钮的水平中心应靠屏幕中间，而不是贴近右缘。
    final screenWidth = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(tester.getCenter(skip).dx, lessThan(screenWidth * 0.75));
  });

  testWidgets('第 1 步（必做）没有跳过按钮，也**没有任何辅助说明文字**', (tester) async {
    // 2026-11-26 用户裁定：「避免不必要的辅助标语和说明。比如引导页第一页的下方
    // 不允许跳过的说明…… 纯粹是画蛇添足，让界面像说明书」。
    // ⇒ 不可跳过这件事只由**按钮态/步骤指示**表达，不写文字。
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: false, calls: calls);

    expect(find.byKey(const Key('onboarding-skip')), findsNothing);
    for (final banned in ['不能跳过', '必做', '没有它', '无法执行', '沙箱是']) {
      expect(find.textContaining(banned), findsNothing,
          reason: '不许出现辅助说明「$banned」');
    }
  });

  testWidgets('权限页每一项都有**真开关**（不是只有文字）', (tester) async {
    // 2026-11-26 用户反馈：「开关呢？我的开关呢？没开关怎么打开去申请？」
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);
    await goTo(tester, '第 5 步 · 开启权限');

    // 六项各有一个开关（ListView 惰性构建 ⇒ 逐项滚过去查）
    // 注意：**自启动故意没有开关** —— 它的状态系统查不到，给开关等于撒谎。
    for (final key in [
      'files',
      'background',
      'accessibility',
      'overlay',
      'battery',
    ]) {
      final sw = find.byKey(Key('perm-switch-$key'));
      await tester.scrollUntilVisible(
        sw,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(sw, findsOneWidget, reason: '$key 这一项必须有开关');
    }
  });

  testWidgets('开关状态跟**真实值**走，且拨开真的发申请', (tester) async {
    final calls = <MethodCall>[];
    // 让无障碍=已授予、电池=未授予，验证开关分别开/关。
    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('heracles/sandbox'), (
      call,
    ) async =>
        <String, Object?>{
          'ok': true,
          'installed': true,
          'rootfsSummary': 'x',
          'prootReady': true,
          'channels': <Object?>[],
        });
    messenger.setMockMethodCallHandler(const MethodChannel('heracles/command'), (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'devicePermissions':
          return <String, Object?>{
            'accessibility': 'granted',
            'overlay': 'denied',
            'notifications': 'granted',
            'files': 'granted',
          };
        case 'devicePermission':
          return <String, Object?>{'writeSecureSettings': false};
        case 'keepaliveStatus':
          return <String, Object?>{'foregroundServiceRunning': false};
        case 'requestPermission':
          return <String, Object?>{
            'ok': true,
            'action': 'requested',
            'granted': false,
          };
        case 'autostartGuide':
          return <String, Object?>{'brand': 'Xiaomi', 'path': '设置 › 自启动'};
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(const MethodChannel('heracles/device'), (
      call,
    ) async {
      calls.add(call);
      return <String, Object?>{'ok': true, 'exempt': false};
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(
          const MethodChannel('heracles/sandbox'), null);
      messenger.setMockMethodCallHandler(
          const MethodChannel('heracles/command'), null);
      messenger.setMockMethodCallHandler(
          const MethodChannel('heracles/device'), null);
    });

    final settings = await SettingsController.load();
    // ★ 2026-12-02：引导页新增「第 3 步 · 连接模型」，没配 Key 时「下一步」是禁用的。
    //   测试里预置一条可用 provider，否则走不到后面的页面。
    final seed = settings.value.providers.first;
    await settings.updateProvider(
        seed.copyWith(apiKey: 'sk-test', enabled: true));
    await settings.setActiveProvider(seed.id);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: OnboardingWizard(settings: settings, onDone: () {}),
      ),
    );
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await goTo(tester, '第 5 步 · 开启权限');

    // 无障碍已授予 ⇒ 开关是开的（不乐观预演，只跟真实值）
    await tester.scrollUntilVisible(
      find.byKey(const Key('perm-switch-accessibility')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    var sw = tester.widget<SettingsPermissionSwitch>(
      find.byKey(const Key('perm-switch-accessibility')),
    );
    expect(sw.value, isTrue, reason: '真实值 granted ⇒ 开关必须显示开');

    // 电池未豁免 ⇒ 开关是关的；拨开 ⇒ 必须真的发 battery.request
    await tester.scrollUntilVisible(
      find.byKey(const Key('perm-switch-battery')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    sw = tester.widget<SettingsPermissionSwitch>(
      find.byKey(const Key('perm-switch-battery')),
    );
    expect(sw.value, isFalse, reason: '真实值未豁免 ⇒ 开关必须显示关');

    calls.clear();
    await tester.tap(find.byKey(const Key('perm-switch-battery')));
    await tester.pumpAndSettle();
    expect(calls.any((c) => c.method == 'battery.request'), isTrue,
        reason: '拨开开关必须真的去申请，不能假动作');
  });

  testWidgets('第 2 步外观：**四套主题**都在（搬自设置页），点击真的生效', (tester) async {
    // 2026-11-26 用户反馈：「怎么我的那些主题呢？就一个浅色和深色？
    // 我设置页的那个可以搬过来吗？」
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();

    // 四套主题各有一张卡（ListView 惰性构建 ⇒ 逐个滚过去）
    for (final style in AppThemeStyle.values) {
      final card = find.widgetWithText(SettingsThemeCard, style.label);
      await tester.scrollUntilVisible(
        card,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(card, findsOneWidget, reason: '主题「${style.label}」必须在引导页可选');
    }

    // 点「极光」⇒ 设置真的被写进去（不是只换个选中框）
    await tester.scrollUntilVisible(
      find.widgetWithText(SettingsThemeCard, '极光'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(SettingsThemeCard, '极光'));
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getString('themeStyle'),
      'aurora',
      reason: '点主题卡必须真的落盘，不能只是视觉选中',
    );
  });

  testWidgets('第 4 步语音可以跳过并结束向导', (tester) async {
    final calls = <MethodCall>[];
    var done = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
    mockChannels(sandboxInstalled: true, calls: calls);
    final settings = await SettingsController.load();
    // ★ 2026-12-02：引导页新增「第 3 步 · 连接模型」，没配 Key 时「下一步」是禁用的。
    //   测试里预置一条可用 provider，否则走不到后面的页面。
    final seed = settings.value.providers.first;
    await settings.updateProvider(
        seed.copyWith(apiKey: 'sk-test', enabled: true));
    await settings.setActiveProvider(seed.id);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: OnboardingWizard(
          settings: settings,
          onDone: () => done = true,
        ),
      ),
    );
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    await goTo(tester, '第 6 步 · 语音识别');
    expect(find.textContaining('语音识别'), findsWidgets);
    // 最后一页可跳过
    expect(find.text('跳过'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(done, isTrue, reason: '最后一页点「进入 Heracles」应结束向导');
    expect(
      (await SharedPreferences.getInstance())
          .getBool('heracles.onboarding_done'),
      isTrue,
      reason: '结束必须写标记，否则下次启动又弹',
    );
  });

  testWidgets('每一页都有**大标题**（第 N 步 · xxx）', (tester) async {
    // 2026-11-26 用户反馈：「第一页、第二页、第三页、第四页的大标题呢？」
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);

    const titles = [
      '第 1 步 · 激活沙箱',
      '第 2 步 · 选择外观',
      '第 3 步 · 连接模型',
      '第 4 步 · 操控手机确认方式',
      '第 5 步 · 开启权限',
      '第 6 步 · 语音识别',
    ];
    for (var i = 0; i < titles.length; i++) {
      expect(find.text(titles[i]), findsOneWidget,
          reason: '第 ${i + 1} 页必须有主题级大标题');
      if (i < titles.length - 1) {
        await tester.tap(find.byKey(const Key('onboarding-next')));
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('已开启的项**可以关**：拨到关会跳系统页（不是只弹话）', (tester) async {
    // 2026-11-27 用户指正：「已经打开的就不可以关闭了？」
    final calls = <MethodCall>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
    installSecureStorageMock();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('heracles/sandbox'), (
      call,
    ) async =>
        <String, Object?>{
          'ok': true,
          'installed': true,
          'rootfsSummary': 'x',
          'prootReady': true,
          'channels': <Object?>[],
        });
    messenger.setMockMethodCallHandler(const MethodChannel('heracles/command'), (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'devicePermissions':
          // 无障碍已开启 ⇒ 开关是开的，拨到关必须去系统页
          return <String, Object?>{
            'accessibility': 'granted',
            'media': 'granted',
          };
        case 'devicePermission':
          return <String, Object?>{'writeSecureSettings': false};
        case 'keepaliveStatus':
          return <String, Object?>{'foregroundServiceRunning': false};
        case 'requestPermission':
          return <String, Object?>{'ok': true, 'action': 'settingsOpened'};
        case 'autostartGuide':
          return <String, Object?>{'brand': 'Xiaomi', 'path': '设置 › 自启动'};
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(const MethodChannel('heracles/device'), (
      call,
    ) async {
      calls.add(call);
      return <String, Object?>{'ok': true, 'exempt': false};
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(
          const MethodChannel('heracles/sandbox'), null);
      messenger.setMockMethodCallHandler(
          const MethodChannel('heracles/command'), null);
      messenger.setMockMethodCallHandler(
          const MethodChannel('heracles/device'), null);
    });

    final settings = await SettingsController.load();
    // ★ 2026-12-02：引导页新增「第 3 步 · 连接模型」，没配 Key 时「下一步」是禁用的。
    //   测试里预置一条可用 provider，否则走不到后面的页面。
    final seed = settings.value.providers.first;
    await settings.updateProvider(
        seed.copyWith(apiKey: 'sk-test', enabled: true));
    await settings.setActiveProvider(seed.id);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: OnboardingWizard(settings: settings, onDone: () {}),
      ),
    );
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await goTo(tester, '第 5 步 · 开启权限');

    // 无障碍已开启 ⇒ 拨到「关」
    await tester.scrollUntilVisible(
      find.byKey(const Key('perm-switch-accessibility')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    calls.clear();
    await tester.tap(find.byKey(const Key('perm-switch-accessibility')));
    await tester.pumpAndSettle();

    final req = calls.where((c) => c.method == 'requestPermission').toList();
    expect(req, isNotEmpty,
        reason: '拨到关必须真的把他送到系统设置页，不能只弹提示');
    expect((req.first.arguments as Map)['kind'], 'accessibility');
  });

  testWidgets('自启动项会调 autostart.open（真跳系统自启动页）', (tester) async {
    // 2026-11-27 用户指正：「自启动打开也不跳转系统设置自启动界面？」
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);
    await goTo(tester, '第 5 步 · 开启权限');

    await tester.scrollUntilVisible(
      find.text('自启动'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    calls.clear();
    await tester.tap(find.text('自启动'));
    await tester.pumpAndSettle();
    // 跑掉可能的 toast 定时器，避免 pending timer 报错
    await tester.pump(const Duration(seconds: 4));
    expect(calls.any((c) => c.method == 'autostart.open'), isTrue,
        reason: '自启动必须真的拉起系统自启动管理页');
  });

  testWidgets('切换深浅会走圆形扩散动画（ThemeReveal.reveal）', (tester) async {
    // 2026-11-27 用户追问：「我第二步的切换深浅的动画呢？」
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();

    // 注册一个假 handler 观察是否被调用（真机上是圆形揭幕）
    var revealCalls = 0;
    var appliedInsideReveal = false;
    ThemeReveal.instance.registerHandler((center, apply, toDark) async {
      revealCalls++;
      appliedInsideReveal = true;
      apply(); // handler 的责任：由宿主在合适时机应用切换
    });
    // 还原成一个"直接应用"的透传 handler，别把假 handler 留给后面的用例。
    addTearDown(() => ThemeReveal.instance
        .registerHandler((center, apply, toDark) async => apply()));

    // 点「深色」卡：当前是浅色 ⇒ 深浅真的变了 ⇒ 必须走揭幕而不是直接切
    await tester.scrollUntilVisible(
      find.byKey(const Key('appearance-dark')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('appearance-dark')));
    await tester.pumpAndSettle();

    expect(revealCalls, greaterThan(0),
        reason: '切换深浅必须走 ThemeReveal 的圆形扩散动画');
    expect(appliedInsideReveal, isTrue);
  });

  testWidgets('自启动是**导航行**：没有开关、没有路径说明，点了真跳', (tester) async {
    // 2026-11-27 用户指出：「自启动授权了，显示没有」+「下面的路径说明去掉！」
    // 根因：自启动状态在系统上查不到 ⇒ 不能给开关（否则永远显示"关"）。
    final calls = <MethodCall>[];
    await pumpWizard(tester, sandboxInstalled: true, calls: calls);
    await goTo(tester, '第 5 步 · 开启权限');

    await tester.scrollUntilVisible(
      find.byKey(const Key('perm-autostart')),
      120,
      scrollable: find.byType(Scrollable).first,
    );

    // 没有开关
    expect(find.byKey(const Key('perm-switch-autostart')), findsNothing,
        reason: '自启动状态查不到 ⇒ 不许给一个永远显示"关"的开关');
    // 没有路径说明小字
    expect(find.textContaining('设置 → 应用设置'), findsNothing);
    expect(find.textContaining('自启动（允许）'), findsNothing);

    calls.clear();
    await tester.tap(find.byKey(const Key('perm-autostart')));
    await tester.pumpAndSettle();
    expect(calls.any((c) => c.method == 'autostart.open'), isTrue);
    await tester.pump(const Duration(seconds: 4)); // 清 toast 定时器
  });
}
