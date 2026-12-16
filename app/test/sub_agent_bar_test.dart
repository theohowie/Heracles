import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/sub_agent_controller.dart';
import 'package:heracles/widgets/sub_agent_bar.dart';
import 'package:heracles_backend/sub_agent.dart';

class _Controller extends SubAgentController {
  _Controller() : super('s', SubAgentStore('.'));
  final frames = StreamController<Data>();
  final commands = <String>[];
  @override
  Stream<Data> watch() => frames.stream;
  @override
  Future<Data> details(String id) async => {'版本': <Data>[], '工具': <Data>[]};
  @override
  Future<void> command(
    String root,
    String action,
    String id, [
    String? text,
  ]) async {
    commands.add('$root $action $id');
  }
}

void main() {
  testWidgets(
    'interrupted root can resume after every child has finished without duplicating a saved message',
    (tester) async {
      final controller = _Controller();
      final shown = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SubAgentBar(
              session: 's',
              controller: controller,
              onResult: shown.add,
            ),
          ),
        ),
      );
      final root = {
        'id': 'root',
        'root_agent_id': 'root',
        'depth': 0,
        'status': 'INTERRUPTED',
        'objective': 'summary',
      };
      final child = {
        'id': 'a',
        'root_agent_id': 'root',
        'depth': 1,
        'status': 'COMPLETED',
        'objective': 'done',
        'profile_id': 'coder',
      };
      controller.frames.add({
        'agents': [root, child],
        'approvals': <Data>[],
      });
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('子任务'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复汇总'));
      await tester.pumpAndSettle();
      expect(controller.commands, ['root resume root']);
      controller.frames.add({
        'agents': [
          {
            ...root,
            'status': 'COMPLETED',
            'completed_at': DateTime.now()
                .add(const Duration(seconds: 1))
                .toIso8601String(),
            'summary_already_published': 1,
            'result_summary': 'existing',
          },
          child,
        ],
        'approvals': <Data>[],
      });
      await tester.pumpAndSettle();
      expect(shown, isEmpty);
      expect(find.text('恢复汇总'), findsNothing);
      await controller.frames.close();
    },
  );
  testWidgets('nested nodes collapse and failed node remains reachable', (
    tester,
  ) async {
    final controller = _Controller();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SubAgentBar(
            session: 's',
            controller: controller,
            onResult: (_) {},
          ),
        ),
      ),
    );
    controller.frames.add({
      'agents': [
        for (var i = 1; i <= 3; i++)
          {
            'depth': i,
            'root_agent_id': 'node0',
            'parent_agent_id': 'node${i - 1}',
            'id': 'node$i',
            'profile_id': 'coder',
            'objective': 'job$i',
            'status': i == 3 ? 'FAILED' : 'RUNNING',
            'steps': 1,
            'token_used': 2,
          },
      ],
      'approvals': <Data>[],
    });
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('子任务'));
    await tester.pumpAndSettle();
    expect(find.text('coder · job3'), findsOneWidget);
    final lead = find.text('coder · job1');
    await tester.ensureVisible(lead);
    await tester.tap(lead);
    await tester.pumpAndSettle();
    expect(find.text('RUNNING · 第 1 层 · v1'), findsOneWidget);
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    expect(controller.commands, ['node0 pause node1']);
    final toggle = find.textContaining('第 2 层');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('coder · job3'), findsNothing);
    expect(find.text('查看失败节点 · job3'), findsOneWidget);
    await controller.frames.close();
  });
  testWidgets(
    'inline approval queue, real step label and one result per root',
    (tester) async {
      final controller = _Controller();
      final results = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SubAgentBar(
              session: 's',
              controller: controller,
              onResult: results.add,
            ),
          ),
        ),
      );
      final child = {
        'depth': 1,
        'root_agent_id': 'root',
        'id': 'a',
        'task_id': 'task-a',
        'profile_id': 'coder',
        'objective': 'write',
        'status': 'WAITING_APPROVAL',
        'model_id': 'm',
        'steps': 3,
        'token_used': 41,
      };
      final frame = <String, Object?>{
        'agents': [
          {'depth': 0, 'id': 'root', 'status': 'RUNNING'},
          child,
        ],
        'approvals': [
          for (var i = 0; i < 3; i++)
            {
              'id': 'q$i',
              'agent_id': 'a',
              'profile_id': 'coder',
              'reason': 'save',
              'tool_name': 'write_file',
              'arguments_json': 'file$i',
            },
        ],
      };
      controller.frames.add(frame);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.textContaining('子任务'));
      await tester.pumpAndSettle();
      expect(find.textContaining('待审批 · 3'), findsOneWidget);
      expect(find.text('允许一次'), findsOneWidget);
      await tester.ensureVisible(find.text('允许一次'));
      await tester.tap(find.text('允许一次'));
      await tester.pumpAndSettle();
      expect(controller.commands, ['root approve q0']);
      await tester.ensureVisible(find.byType(PopupMenuButton<String>));
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('修改目标'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'updated');
      await tester.tap(find.text('发送'));
      await tester.pumpAndSettle();
      expect(controller.commands.last, 'root update a');
      final finished = {
        'agents': [
          {
            'depth': 0,
            'id': 'root',
            'status': 'COMPLETED',
            'result_summary': 'done',
          },
          {...child, 'status': 'COMPLETED'},
        ],
        'approvals': <Data>[],
      };
      controller.frames.add(finished);
      controller.frames.add(finished);
      await tester.pumpAndSettle();
      expect(find.textContaining('Step 3'), findsOneWidget);
      expect(results, ['done']);
      final instant = {
        'agents': [
          for (final recent in [false, true])
            {
              'depth': 0,
              'id': 'instant-$recent',
              'status': 'COMPLETED',
              'completed_at':
                  (recent
                          ? DateTime.now().add(const Duration(seconds: 1))
                          : DateTime(2000))
                      .toIso8601String(),
              'result_summary': recent ? 'fast' : 'old',
            },
        ],
        'approvals': <Data>[],
      };
      controller.frames.add(instant);
      controller.frames.add(instant);
      await tester.pumpAndSettle();
      expect(results, ['done', 'fast']);
      controller.frames.add({
        'agents': [
          {
            'depth': 0,
            'id': 'root',
            'objective': 'save',
            'status': 'FAILED',
            'result_summary': 'retained summary',
          },
          {...child, 'status': 'COMPLETED'},
        ],
        'approvals': <Data>[],
      });
      await tester.pumpAndSettle();
      await tester.tap(find.text('汇总失败，查看保留的结果'));
      await tester.pumpAndSettle();
      expect(find.text('retained summary'), findsOneWidget);
      expect(results, ['done', 'fast']);
      await controller.frames.close();
    },
  );
}
