import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/input_mention_menu.dart';

/// **输入框 @ / 菜单**（2026-11-27 用户要求）：
/// 「输入框输入 @ 可以添加文件，只要在输入框输入 @，输入框上面有一个菜单栏
///   可以选择添加什么文件，都是工作区里的东西。输入框输入 / 可以调用工具，
///   比如：计划、目标、压缩、skill。」
void main() {
  group('触发词识别（detectInputTrigger）', () {
    test('@ 在词首 ⇒ 文件模式；query 是 @ 后面已输入的部分', () {
      final t = detectInputTrigger('看看 @src/ma', 10);
      expect(t, isNotNull);
      expect(t!.kind, InputTriggerKind.file);
      expect(t.query, 'src/ma');
      expect(t.start, 3); // '看看 ' 之后
      expect(t.end, 10);
    });

    test('@ 不在词首（邮箱/单词里）⇒ 不触发', () {
      expect(detectInputTrigger('a@b.com', 7), isNull);
      expect(detectInputTrigger('user@', 5), isNull);
    });

    test('@ 后面已经有空格 ⇒ 触发结束（菜单收起）', () {
      expect(detectInputTrigger('@src/a b', 8), isNull);
    });

    test('/ 在行首 ⇒ 命令模式；URL 里的 / 不触发', () {
      final c = detectInputTrigger('/co', 3);
      expect(c, isNotNull);
      expect(c!.kind, InputTriggerKind.command);
      expect(c.query, 'co');
      expect(c.start, 0);

      // 已经打了空格 ⇒ 不再是命令（后面是参数）
      expect(detectInputTrigger('/compact focus', 14), isNull);
      // 不是行首
      expect(detectInputTrigger('看 https://a/b', 13), isNull);
    });

    test("/ 在词首（前面是空白）也触发 —— 支持一条消息里插多条命令", () {
      final t = detectInputTrigger('/goal 写周报 /co', 14);
      expect(t, isNotNull);
      expect(t!.kind, InputTriggerKind.command);
      expect(t.query, 'co');
      expect(t.start, 10); // '/goal 写周报 ' 之后
    });
    test('光标在中间时只看到光标前的文本', () {
      final t = detectInputTrigger('@src/a 后面还有字', 6);
      expect(t, isNotNull);
      expect(t!.query, 'src/a');
      expect(t.end, 6);
    });

    test('光标越界不崩（clamp）', () {
      expect(() => detectInputTrigger('@a', 99), returnsNormally);
      expect(() => detectInputTrigger('@a', -5), returnsNormally);
    });
  });

  group("多命令解析（用户反馈：只有第一个 / 生效）", () {
    test("一条消息里的多条命令都要解析出来（按顺序）", () {
      final r = parseCommandLines("/goal 写周报\n/skill\n/compact");
      expect(r.commands, ["/goal 写周报", "/skill", "/compact"]);
      expect(r.sawPlan, isFalse);
      expect(r.freeText, isEmpty);
    });

    test("命令 + 正文：命令与正文分开，正文完整保留", () {
      final r = parseCommandLines("/goal 写周报\n先列出这周的提交");
      expect(r.commands, ["/goal 写周报"]);
      expect(r.freeText, "先列出这周的提交");
    });

    test("/plan 单独收集（参数与正文合并成同一轮）", () {
      final r = parseCommandLines("/plan 做个登录页\n顺便写测试");
      expect(r.sawPlan, isTrue);
      expect(r.planArg, "做个登录页");
      expect(r.freeText, "顺便写测试");
      expect(r.commands, isEmpty, reason: "/plan 不该落进普通命令列表");
    });

    test("多条 /plan 的参数会拼起来", () {
      final r = parseCommandLines("/plan 第一步\n/plan 第二步");
      expect(r.sawPlan, isTrue);
      expect(r.planArg, "第一步 第二步");
    });

    test("不认识的 /xxx 也当命令行交出去（由调用方决定当文本）", () {
      final r = parseCommandLines("/unknown abc");
      expect(r.commands, ["/unknown abc"]);
    });

    test("普通消息（没有命令）原样作为正文", () {
      final r = parseCommandLines("帮我看下这个 bug");
      expect(r.commands, isEmpty);
      expect(r.sawPlan, isFalse);
      expect(r.freeText, "帮我看下这个 bug");
    });

    test("空输入 ⇒ isEmpty", () {
      expect(parseCommandLines("").isEmpty, isTrue);
      expect(parseCommandLines("   \n  ").isEmpty, isTrue);
    });
  });
  group('命令清单（用户点名的四条）', () {
    test('计划 / 目标 / 压缩 / skill 都在', () {
      final ids = kInputSlashCommands.map((c) => c.id).toList();
      // 2026-12-01：/skill（列技能）已删除 —— 技能用 /技能名 直接调用。
      expect(ids, containsAll(<String>['plan', 'goal', 'compact']));
      expect(ids, isNot(contains('skill')),
          reason: '技能不是内置命令：菜单里应直接列出技能名');
      for (final c in kInputSlashCommands) {
        expect(c.label.trim(), isNotEmpty);
        expect(c.detail.trim(), isNotEmpty, reason: '${c.id} 要有一句说明');
        expect(c.insert.startsWith('/'), isTrue,
            reason: '${c.id} 插入文本必须以 / 开头');
      }
    });
  });

  group('菜单渲染', () {
    Widget wrap(Widget child) => MaterialApp(
          theme: buildHeraclesTheme(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => HueScope(hue: Hue.lightHue, child: child),
            ),
          ),
        );

    testWidgets('列候选项；点一项回调对应的 entry', (tester) async {
      InputMenuEntry? picked;
      await tester.pumpWidget(wrap(Column(children: [
        InputMentionMenu(
          entries: const [
            InputMenuEntry(id: 'a.txt', label: 'a.txt', detail: '1 KB'),
            InputMenuEntry(id: 'src', label: 'src', isDir: true),
          ],
          onPick: (e) => picked = e,
        ),
      ])));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('input-mention-menu')), findsOneWidget);
      expect(find.text('a.txt'), findsOneWidget);
      expect(find.text('src'), findsOneWidget);
      expect(find.text('1 KB'), findsOneWidget);

      await tester.tap(find.text('a.txt'));
      await tester.pumpAndSettle();
      expect(picked?.id, 'a.txt');
    });

    testWidgets('没有候选项 ⇒ 显示空提示（不是空白面板）', (tester) async {
      await tester.pumpWidget(wrap(Column(children: [
        InputMentionMenu(
          entries: const [],
          onPick: (_) {},
          emptyHint: '工作区里没有匹配的文件',
        ),
      ])));
      await tester.pumpAndSettle();
      expect(find.text('工作区里没有匹配的文件'), findsOneWidget);
    });
  });
}
