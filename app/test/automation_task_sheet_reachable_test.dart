import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/automation_task_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const workspaces = [
    {'path': '/data/app-workspace', 'name': '默认工作区'},
  ];
  const providers = [
    ModelProviderConfig(
      id: 'deepseek-account',
      name: 'DeepSeek 账号',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      apiKey: 'sk-x',
      enabled: true,
    ),
  ];

  Future<void> pumpHost(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildHeraclesTheme(dark: false),
      builder: (context, inner) => HueScope(
        hue: Hue.forDark(false, 0xFFFF7A45),
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const Key('open'),
              onPressed: () async {
                await showAutomationTaskSheet(
                  ctx,
                  workspaces: workspaces,
                  providers: providers,
                  defaultWorkspacePath: workspaces.first['path'] as String,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
  }

  testWidgets('phone viewport: save button reachable by dragging only',
      (tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpHost(tester);

    for (var i = 0; i < 8; i++) {
      await tester.dragFrom(const Offset(205, 700), const Offset(0, -300));
      await tester.pumpAndSettle();
      final found =
          find.byKey(const Key('automation-save')).hitTestable().evaluate();
      debugPrint('after drag $i: save hit=${found.isNotEmpty} '
          'rect=${tester.getRect(find.byKey(const Key('automation-save')))}');
      if (found.isNotEmpty) break;
    }

    expect(find.byKey(const Key('automation-save')).hitTestable(),
        findsOneWidget,
        reason: '用户在表单上拖动后应能看到并点到保存按钮');
  });

  testWidgets('keyboard open: save button still reachable by dragging only',
      (tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.reset);

    await pumpHost(tester);

    for (var i = 0; i < 10; i++) {
      await tester.dragFrom(const Offset(205, 500), const Offset(0, -300));
      await tester.pumpAndSettle();
      final found =
          find.byKey(const Key('automation-save')).hitTestable().evaluate();
      debugPrint('kb after drag $i: save hit=${found.isNotEmpty} '
          'rect=${tester.getRect(find.byKey(const Key('automation-save')))}');
      if (found.isNotEmpty) break;
    }

    expect(find.byKey(const Key('automation-save')).hitTestable(),
        findsOneWidget,
        reason: '键盘弹出时保存按钮也必须能拖到');
  });
}
