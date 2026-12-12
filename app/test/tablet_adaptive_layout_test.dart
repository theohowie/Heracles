import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/screens/chat_screen.dart';
import 'package:heracles/screens/settings_screen.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/theme/adaptive_layout.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/cupertino_kit.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const commandChannel = MethodChannel('heracles/command');
  const deviceChannel = MethodChannel('heracles/device');

  setUp(() {
    installSecureStorageMock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(commandChannel, (call) async {
      switch (call.method) {
        case 'listWorkspaces':
          return <Map<String, Object?>>[
            <String, Object?>{
              'id': 'ws-1',
              'name': 'demo',
              'path': '/tmp/demo',
            },
          ];
        case 'consumePendingOpen':
          return null;
        default:
          return null;
      }
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(deviceChannel, (call) async {
      switch (call.method) {
        case 'fs.exists':
          return false;
        case 'fs.list':
          return <Object?>[];
        default:
          return null;
      }
    });
  });

  tearDown(() {
    removeSecureStorageMock();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(commandChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(deviceChannel, null);
  });

  Future<SettingsController> loadSettings() async {
    return SettingsController.load();
  }

  Widget wrap(Widget child) {
    return HueScope(
      hue: Hue.lightHue,
      child: MaterialApp(
        theme: buildHeraclesTheme(),
        home: child,
      ),
    );
  }

  testWidgets('手机窄屏(390x844)：不显示平板侧栏收起按钮与三栏布局', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = await loadSettings();
    await tester.pumpWidget(wrap(ChatScreen(settings: settings)));
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const Key('tablet-toggle-left')), findsNothing);
    expect(find.byKey(const Key('tablet-toggle-workbench')), findsNothing);
    expect(find.byKey(const Key('tablet-left-sidebar-shell')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('平板横屏(1200x800)：左栏默认常驻可收起、右栏挤压可拖宽可互换、空态居左',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = await loadSettings();
    await tester.pumpWidget(wrap(ChatScreen(settings: settings)));
    await tester.pump(const Duration(milliseconds: 350));

    // 1. 左栏默认常驻（宽 280dp），且有收起按钮
    expect(find.byKey(const Key('tablet-toggle-left')), findsOneWidget);
    final leftShell = find.byKey(const Key('tablet-left-sidebar-shell'));
    expect(leftShell, findsOneWidget);
    expect(
      tester.getSize(leftShell).width,
      AdaptiveLayout.leftSidebarWidth,
    );

    // 空态「今天想做什么」居左（位于主工作区左半边，而非居中）
    final greeting = find.text('今天想做什么');
    if (greeting.evaluate().isNotEmpty) {
      final greetingLeft = tester.getTopLeft(greeting).dx;
      // 左栏宽 280 + padding 22 ≈ 302，明显靠左（远小于屏幕中线 600）
      expect(greetingLeft, lessThan(400));
    }

    // 点击收起左栏按钮 -> 宽度收敛到 0
    await tester.tap(find.byKey(const Key('tablet-toggle-left')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.getSize(leftShell).width, 0.0);

    // 保留平板左边缘右滑呼出侧边栏
    expect(find.byKey(const Key('tablet-left-edge-swipe')), findsOneWidget);
    await tester.drag(
      find.byKey(const Key('tablet-left-edge-swipe')),
      const Offset(80, 0),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.getSize(leftShell).width, AdaptiveLayout.leftSidebarWidth);

    // 再次收起左栏，测试右边缘左滑呼出工作台
    await tester.tap(find.byKey(const Key('tablet-toggle-left')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.getSize(leftShell).width, 0.0);

    // 2. 右边缘左滑 -> 挤压中间区域展开工作台 + 分割条
    expect(find.byKey(const Key('tablet-right-edge-swipe')), findsOneWidget);
    await tester.drag(
      find.byKey(const Key('tablet-right-edge-swipe')),
      const Offset(-80, 0),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const Key('workbench-embedded-pane')), findsOneWidget);
    expect(find.byKey(const Key('adaptive-split-divider')), findsOneWidget);

    final primaryBefore =
        tester.getSize(find.byKey(const Key('tablet-primary-slot'))).width;
    final secondaryBefore =
        tester.getSize(find.byKey(const Key('tablet-secondary-slot'))).width;

    // 拖拽分割条向左 100dp -> 副槽变宽、主槽变窄
    await tester.drag(
      find.byKey(const Key('adaptive-split-divider')),
      const Offset(-100, 0),
    );
    await tester.pump(const Duration(milliseconds: 350));
    final primaryAfterDrag =
        tester.getSize(find.byKey(const Key('tablet-primary-slot'))).width;
    final secondaryAfterDrag =
        tester.getSize(find.byKey(const Key('tablet-secondary-slot'))).width;
    expect(secondaryAfterDrag, greaterThan(secondaryBefore));
    expect(primaryAfterDrag, lessThan(primaryBefore));

    // 3. 切换到浏览器并点击互换位置 -> 工作台进入左侧主槽
    await tester.tap(find.byKey(const Key('workbench-tab-browser')));
    await tester.pump(const Duration(milliseconds: 350));
    final workbenchBeforeSwapX = tester
        .getTopLeft(find.byKey(const Key('workbench-embedded-pane')))
        .dx;

    await tester.tap(find.byKey(const Key('workbench-swap-button')));
    await tester.pump(const Duration(milliseconds: 350));
    final workbenchAfterSwapX = tester
        .getTopLeft(find.byKey(const Key('workbench-embedded-pane')))
        .dx;
    expect(workbenchAfterSwapX, lessThan(workbenchBeforeSwapX));
    expect(tester.takeException(), isNull);
  });

  testWidgets('中等宽度(720x900)：默认收起左栏，左右两栏互斥', (tester) async {
    tester.view.physicalSize = const Size(720, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = await loadSettings();
    await tester.pumpWidget(wrap(ChatScreen(settings: settings)));
    await tester.pump(const Duration(milliseconds: 350));

    final leftShell = find.byKey(const Key('tablet-left-sidebar-shell'));
    expect(tester.getSize(leftShell).width, 0.0);

    // 展开左栏
    await tester.tap(find.byKey(const Key('tablet-toggle-left')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      tester.getSize(leftShell).width,
      AdaptiveLayout.leftSidebarWidth,
    );

    // 打开右栏 -> 自动收起左栏（互斥）
    await tester.tap(find.byKey(const Key('tablet-toggle-workbench')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.getSize(leftShell).width, 0.0);
    expect(find.byKey(const Key('workbench-embedded-pane')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页：手机单栏，平板(1000x760)左右分栏并可切换右侧内容',
      (tester) async {
    final settings = await loadSettings();

    // 窄屏：单栏
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(wrap(SettingsScreen(controller: settings)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-split-layout')), findsNothing);

    // 宽屏：左右分栏
    tester.view.physicalSize = const Size(1000, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(wrap(SettingsScreen(controller: settings)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-split-layout')), findsOneWidget);
    // 右侧设置二级页必须带返回按钮（左栏页顶栏 1 个 + 右侧二级页 1 个 = 至少 2 个）
    expect(find.byIcon(AppIcons.back), findsNWidgets(2));
    // 点左侧「外观」，右侧切到外观页且仍有返回按钮
    await tester.tap(find.text('外观').first);
    await tester.pumpAndSettle();
    expect(find.byIcon(AppIcons.back), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
