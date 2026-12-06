// **自动化任务表单：用户定的字段必须都在、且真的落成任务 JSON**（2026-12-02）
//
// 用户原话：任务名称 / 让赫拉克勒斯做什么 / 在哪个工作区 / 执行时间（每天·每周·
// 每月·按间隔 + 具体时间）/ 有效期（开始、结束，留空=长期）/ 每次运行开新会话；
// 还要选模型。
//
// 这里锁住：字段存在、校验真的拦、保存出来的 JSON 带全字段。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/automation_task_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const workspaces = [
    {'path': '/data/app-workspace', 'name': '默认工作区'},
    {'path': '/sdcard/project-a', 'name': 'project-a'},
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

  /// 泵一个宿主按钮，点开后弹出表单；[onResult] 收到保存返回的任务。
  Future<void> pumpHost(
    WidgetTester tester,
    void Function(Map<String, dynamic>?) onResult, {
    String? defaultWorkspacePath,
  }) async {
    // 表单很长：把视口调高，让所有字段都在可视区（否则 tap 打在视口外）。
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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
                final r = await showAutomationTaskSheet(
                  ctx,
                  workspaces: workspaces,
                  providers: providers,
                  defaultWorkspacePath: defaultWorkspacePath,
                );
                onResult(r);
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

  /// 表单比视口高：点之前先滚到可见（否则 tap 会打在视口外）。
  Future<void> tapKey(WidgetTester tester, Key key) async {
    final f = find.byKey(key);
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('表单包含用户要求的全部字段', (tester) async {
    await pumpHost(tester, (_) {});

    expect(find.byKey(const Key('automation-title')), findsOneWidget);
    expect(find.byKey(const Key('automation-prompt')), findsOneWidget);
    expect(find.byKey(const Key('automation-workspace')), findsOneWidget);
    expect(find.byKey(const Key('automation-provider')), findsOneWidget);
    for (final r in AutomationRepeat.values) {
      expect(find.byKey(Key('automation-repeat-${r.name}')), findsOneWidget,
          reason: '执行时间必须有「${r.name}」选项');
    }
    expect(find.byKey(const Key('automation-time')), findsOneWidget);
    expect(find.byKey(const Key('automation-start-date')), findsOneWidget);
    expect(find.byKey(const Key('automation-end-date')), findsOneWidget);
    expect(find.byKey(const Key('automation-new-session')), findsOneWidget);
  });

  testWidgets('空表单点保存 ⇒ 明确报错、不返回任务', (tester) async {
    Map<String, dynamic>? result;
    await pumpHost(tester, (r) => result = r);

    await tapKey(tester, const Key('automation-save'));

    expect(find.byKey(const Key('automation-form-error')), findsOneWidget);
    expect(result, isNull);
  });

  testWidgets('填完（每天 09:30 + 有效期 + 新会话）⇒ JSON 字段齐全', (tester) async {
    Map<String, dynamic>? result;
    await pumpHost(
      tester,
      (r) => result = r,
      defaultWorkspacePath: workspaces.first['path'] as String,
    );

    await tester.enterText(find.byKey(const Key('automation-title')), '每日汇报');
    await tester.enterText(
        find.byKey(const Key('automation-prompt')), '汇总今天的提交');
    await tester.enterText(find.byKey(const Key('automation-time')), '09:30');
    await tester.enterText(
        find.byKey(const Key('automation-start-date')), '2026-12-01');
    await tester.enterText(
        find.byKey(const Key('automation-end-date')), '2027-01-31');
    await tapKey(tester, const Key('automation-new-session'));
    await tapKey(tester, const Key('automation-save'));

    expect(result, isNotNull, reason: '合法表单必须返回任务');
    final t = result!;
    expect(t['title'], '每日汇报');
    expect(t['prompt'], '汇总今天的提交');
    expect(t['schedule'], 'daily');
    expect(t['timeOfDay'], '09:30');
    expect(t['workspacePath'], '/data/app-workspace');
    expect(t['providerId'], 'deepseek-account');
    expect(t['newSessionPerRun'], isTrue);
    expect(t['startAtMs'], isA<int>());
    expect(t['endAtMs'], isA<int>());
  });

  testWidgets('选「每周」⇒ 出现星期选择；选周三保存 ⇒ weekday=3', (tester) async {
    Map<String, dynamic>? result;
    await pumpHost(tester, (r) => result = r);

    await tester.enterText(find.byKey(const Key('automation-title')), '周报');
    await tester.enterText(find.byKey(const Key('automation-prompt')), '写周报');
    await tapKey(tester, const Key('automation-repeat-weekly'));
    expect(find.byKey(const Key('automation-weekday-3')), findsOneWidget);
    await tapKey(tester, const Key('automation-weekday-3'));
    await tester.enterText(find.byKey(const Key('automation-time')), '18:00');
    await tapKey(tester, const Key('automation-save'));

    expect(result?['schedule'], 'weekly');
    expect(result?['weekday'], 3);
    expect(result?['timeOfDay'], '18:00');
  });

  testWidgets('选「按间隔」⇒ 时间字段变间隔分钟', (tester) async {
    Map<String, dynamic>? result;
    await pumpHost(tester, (r) => result = r);

    await tester.enterText(find.byKey(const Key('automation-title')), '巡检');
    await tester.enterText(find.byKey(const Key('automation-prompt')), '检查');
    await tapKey(tester, const Key('automation-repeat-interval'));

    expect(find.byKey(const Key('automation-interval')), findsOneWidget);
    expect(find.byKey(const Key('automation-time')), findsNothing);
    await tester.enterText(find.byKey(const Key('automation-interval')), '45');
    await tapKey(tester, const Key('automation-save'));

    expect(result?['schedule'], 'interval');
    expect(result?['intervalMinutes'], 45);
  });
}
