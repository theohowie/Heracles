import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/input_bar.dart';
import 'package:heracles/widgets/input_mention_menu.dart';

/// **`/技能名` 斜杠命令**（2026-12-01 用户要求）：
/// 「/调用 skill 不是 /skill，而是 /skill名称」。
///
/// 这里钉住两件事：
/// 1. 上层注入的技能命令会出现在 `/` 菜单里（菜单是"发现入口"）；
/// 2. 选中后插入的文本是 `/技能名 `（不含别的前缀），发送时才能被识别。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrap(Widget child) => MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.forDark(false, 0xFFFF7A45),
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
            body: Align(alignment: Alignment.bottomCenter, child: child)),
      );

  const skillCommands = [
    InputSlashCommand(
      id: 'weekly-report',
      label: 'weekly-report',
      insert: '/weekly-report ',
      detail: '写周报',
    ),
    InputSlashCommand(
      id: 'xlsx',
      label: 'xlsx',
      insert: '/xlsx ',
      detail: '表格',
    ),
  ];

  testWidgets('输入 `/` ⇒ 菜单里列出技能名（不是只有 /skill）', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(wrap(InputBar(
      onSend: (_) {},
      inputController: controller,
      extraSlashCommands: skillCommands,
    )));
    await tester.pump();

    await tester.enterText(find.byType(EditableText), '/');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 内置四条 + 注入的两个技能
    expect(find.textContaining('/weekly-report'), findsOneWidget,
        reason: '技能名必须作为可选项出现在 / 菜单');
    expect(find.textContaining('/xlsx'), findsOneWidget);
    expect(find.textContaining('/plan'), findsOneWidget,
        reason: '内置命令仍在（不是被替换掉）');
  });

  testWidgets('按技能名过滤：输入 `/week` 只剩它', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(wrap(InputBar(
      onSend: (_) {},
      inputController: controller,
      extraSlashCommands: skillCommands,
    )));
    await tester.pump();

    await tester.enterText(find.byType(EditableText), '/week');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('/weekly-report'), findsOneWidget);
    expect(find.textContaining('/xlsx'), findsNothing);
    expect(find.textContaining('/plan'), findsNothing);
  });

  testWidgets('选中技能 ⇒ 输入框变成 `/weekly-report `', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(wrap(InputBar(
      onSend: (_) {},
      inputController: controller,
      extraSlashCommands: skillCommands,
    )));
    await tester.pump();

    await tester.enterText(find.byType(EditableText), '/week');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.textContaining('/weekly-report').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(controller.text, '/weekly-report ',
        reason: '插入的必须是 `/技能名 `，发送时才能被识别为技能调用');
  });

  testWidgets('分割线：内置命令与技能之间有线 + 右上角 skill 标签', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(wrap(InputBar(
      onSend: (_) {},
      inputController: controller,
      extraSlashCommands: skillCommands,
    )));
    await tester.pump();

    await tester.enterText(find.byType(EditableText), '/');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 2026-12-01 用户要求：「skill 要和上面的计划、目标、压缩之间有分割线。
    //   注明下方是技能。分割线下小字右上角写清 skill」
    expect(find.byKey(const Key('input-menu-section')), findsOneWidget,
        reason: '内置命令与技能之间必须有分割线');
    expect(find.byKey(const Key('input-menu-section-label')), findsOneWidget);
    expect(find.text('skill'), findsOneWidget, reason: '分割线下要标 skill');

    // 过滤时不分段（结果本身是子集，再画线是干扰）
    await tester.enterText(find.byType(EditableText), '/week');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('input-menu-section')), findsNothing);
  });

  group('命令气泡识别（用户要求：命令要能一眼分出来）', () {
    test('斜杠命令识别：内置 / 技能名 / 中文技能名都算，路径不算', () {
      for (final cmd in [
        '/goal 写周报',
        '/compact',
        '/plan 做登录页',
        '/weekly-report 出周报',
        '/周报流程 生成',
      ]) {
        expect(isSlashCommandText(cmd), isTrue, reason: cmd);
      }
      for (final plain in [
        '帮我看下这个 bug',
        'services/goal_service.dart',
        '/storage/emulated/0/a.txt', // 路径（首 token 含第二个 /）
        'a /goal b', // 不是以 / 开头
        '',
      ]) {
        expect(isSlashCommandText(plain), isFalse, reason: plain);
      }
    });
  });
}
