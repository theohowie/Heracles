import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/subagent_card.dart';

void main() {
  testWidgets('SubAgentGroupCard displays running & finished subagents and opens detail sheet', (
    tester,
  ) async {
    const items = <SubAgentRunItem>[
      SubAgentRunItem(
        id: 's1',
        role: 'researcher',
        title: '排查认证流程',
        model: 'deepseek-chat',
        running: false,
        ok: true,
        elapsedMs: 1400,
        toolCalls: 3,
        currentAction: '已完成 · 3 次工具',
        steps: [
          SubAgentStepLog(status: 'tool_start', tool: 'read_file', detail: 'lib/auth.dart'),
          SubAgentStepLog(status: 'tool_done', tool: 'read_file', detail: '完成'),
        ],
        summary: '已定位到 token 刷新边界。',
      ),
      SubAgentRunItem(
        id: 's2',
        role: 'coder',
        title: '修复刷新逻辑',
        model: 'gpt-4o',
        running: true,
        toolCalls: 1,
        currentAction: '→ edit_file · lib/auth.dart',
      ),
    ];

    await tester.pumpWidget(
      HueScope(
        hue: Hue.lightHue,
        child: MaterialApp(
          theme: buildHeraclesTheme(dark: false),
          home: const Scaffold(
            body: SubAgentGroupCard(items: items),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('subagent-group-card')), findsOneWidget);
    expect(find.text('多智能体团队协作 · 1 / 2'), findsOneWidget);
    expect(find.text('调研员'), findsOneWidget);
    expect(find.text('排查认证流程'), findsOneWidget);
    expect(find.text('✓ 1.4s'), findsOneWidget);
    expect(find.text('实现员'), findsOneWidget);
    expect(find.text('修复刷新逻辑'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('subagent-row-s1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('调研员 · 排查认证流程'), findsOneWidget);
    expect(find.textContaining('deepseek-chat'), findsOneWidget);
    expect(find.textContaining('已定位到 token 刷新边界'), findsOneWidget);
  });
}
