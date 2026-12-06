// **后台运行时语义测试**（2026-12-02，双 Engine 架构 Phase 1/2）
//
// 这套抽象的职责不是"重写 Agent"，而是把**生命周期语义**钉死：
//   · 同一时刻只允许一个任务（后台 Engine 是单任务模型）；
//   · 暂停/取消/恢复都必须真的作用到执行器，且**如实**发事件；
//   · 任务状态可持久化（JSON roundtrip 不丢字段、不编状态）。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/background/agent_runtime.dart';

BackgroundTask _task({String id = 't1', String status = 'running'}) =>
    BackgroundTask(
      id: id,
      instruction: '写一个网页',
      workspacePath: '/sdcard/ws',
      sessionId: 's1',
      status: status == 'paused'
          ? BackgroundTaskStatus.paused
          : BackgroundTaskStatus.running,
      step: 2,
      totalSteps: 5,
      checkpointJson: '{"k":1}',
      updatedAtMs: 1764000000000,
    );

void main() {
  group('BackgroundTask 持久化形状', () {
    test('toJson/fromJson 完整往返（不丢字段）', () {
      final t = _task();
      final back = BackgroundTask.fromJson(t.toJson());
      expect(back, isNotNull);
      expect(back!.id, t.id);
      expect(back.instruction, t.instruction);
      expect(back.workspacePath, t.workspacePath);
      expect(back.sessionId, t.sessionId);
      expect(back.status, t.status);
      expect(back.step, 2);
      expect(back.totalSteps, 5);
      expect(back.checkpointJson, t.checkpointJson);
    });

    test('缺 id/instruction ⇒ null（不编造任务）', () {
      expect(BackgroundTask.fromJson({'id': 'x'}), isNull);
      expect(BackgroundTask.fromJson({'instruction': 'x'}), isNull);
      expect(BackgroundTask.fromJson(null), isNull);
    });

    test('未知状态名 ⇒ 回落 running（不丢任务）', () {
      final back = BackgroundTask.fromJson({
        'id': 't',
        'instruction': 'i',
        'status': 'waiting_for_unlock_typo',
      });
      expect(back!.status, BackgroundTaskStatus.running);
    });
  });

  group('ExecutorAgentRuntime：生命周期语义', () {
    late List<BackgroundTaskEvent> events;
    late int runCalls;
    late int cancels;
    late int pauses;
    late int resumes;
    late bool finishOk;

    ExecutorAgentRuntime build() {
      events = [];
      runCalls = 0;
      cancels = 0;
      pauses = 0;
      resumes = 0;
      finishOk = true;
      return ExecutorAgentRuntime(
        runTask: (task) async {
          runCalls++;
          // 模拟"跑一会儿再结束"
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return BackgroundTaskOutcome(
            ok: finishOk,
            result: finishOk ? 'done' : null,
            error: finishOk ? null : 'boom',
          );
        },
        cancelRunning: () async {
          cancels++;
        },
        pauseRunning: () => () async {
          pauses++;
        },
        resumeRunning: () => () async {
          resumes++;
        },
        onEvent: events.add,
        now: () => 1000,
      );
    }

    test('startTask 发 started / finished，并返回结果', () async {
      final rt = build();
      final out = await rt.startTask(_task());
      expect(out.ok, isTrue);
      expect(runCalls, 1);
      expect(events.map((e) => e.kind), containsAllInOrder(['started', 'finished']));
      expect(rt.busy, isFalse, reason: '结束后必须空闲');
    });

    test('待确认任务发 needs_review（不再被当成 failed 覆盖）', () async {
      final events = <BackgroundTaskEvent>[];
      final rt = ExecutorAgentRuntime(
        runTask: (task) async => const BackgroundTaskOutcome(
          ok: false,
          error: '上次执行了有副作用的操作，无法确认是否生效',
          needsReview: true,
        ),
        cancelRunning: () async {},
        pauseRunning: () => () async {},
        resumeRunning: () => () async {},
        onEvent: events.add,
        now: () => 1000,
      );
      final out = await rt.startTask(_task());
      expect(out.needsReview, isTrue);
      final kinds = events.map((e) => e.kind).toList();
      expect(kinds, containsAllInOrder(['started', 'needs_review']));
      expect(kinds, isNot(contains('failed')),
          reason: '待确认不是失败 —— 再发 failed 会把 store 的状态覆盖掉');
    });
    test('失败任务发 failed 事件（不假装成功）', () async {
      final rt = build();
      finishOk = false;
      final out = await rt.startTask(_task());
      expect(out.ok, isFalse);
      expect(events.last.kind, 'failed');
      expect(events.last.message, 'boom');
    });

    test('同一时刻只允许一个任务（单任务模型）', () async {
      final rt = build();
      final first = rt.startTask(_task(id: 'a'));
      // 不 await 第一次：它还在跑
      final second = await rt.startTask(_task(id: 'b'));
      expect(second.ok, isFalse);
      expect(second.error, contains('单任务'));
      await first;
      expect(runCalls, 1);
    });

    test('pause / resume / cancel 真的作用到执行器并发事件', () async {
      final rt = build();
      final f = rt.startTask(_task());
      await rt.pauseTask();
      await rt.resumeTask();
      await rt.cancelTask();
      await f;

      expect(pauses, 1);
      expect(resumes, 1);
      expect(cancels, 1);
      final kinds = events.map((e) => e.kind).toList();
      expect(kinds, containsAllInOrder(['started', 'paused', 'resumed', 'cancelled']));
    });

    test('空闲时 pause/cancel 不发假事件', () async {
      final rt = build();
      await rt.pauseTask();
      await rt.cancelTask();
      expect(events, isEmpty);
    });
  });
}
