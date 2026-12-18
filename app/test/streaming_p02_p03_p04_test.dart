import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/background/agent_background_entry.dart';
import 'package:heracles/services/agent_bridge.dart';
import 'package:heracles/services/streaming_buffer_store.dart';

void main() {
  group('S03-01 (P02): 隔离缓冲、局部订阅 0 根重建、多子任务与跨会话 turn-1 不串字', () {
    testWidgets('100 批纯增量仅刷新局部 ValueListenableBuilder，根页面重建次数为 0', (tester) async {
      final registry = IsolatedStreamingRegistry();
      registry.registerRun('run-1', sessionId: 'sess-A');
      final step = registry.ensureStep(runId: 'run-1', stepId: 'turn-1', title: '生成中');

      var rootBuilds = 0;
      var rowBuilds = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              rootBuilds++;
              return Scaffold(
                body: ValueListenableBuilder<StepLiveSnapshot>(
                  valueListenable: step.notifier,
                  builder: (_, snap, _) {
                    rowBuilds++;
                    return Text(snap.textPreview);
                  },
                ),
              );
            },
          ),
        ),
      );

      expect(rootBuilds, 1);
      final initialRowBuilds = rowBuilds;

      for (var i = 0; i < 100; i++) {
        step.enqueueText('批次$i ');
        step.commitPending();
        await tester.pump();
      }

      // 100 批纯增量造成的页面根重建为 0
      expect(rootBuilds, 1);
      expect(rowBuilds, initialRowBuilds + 100);
      expect(step.text.materialize(), contains('批次0 '));
      expect(step.text.materialize(), contains('批次99 '));
      registry.disposeAll();
    });

    test('三并行子任务与两会话复用 turn-1 绝不串字，后台编解码同步透传 runId 与 seq', () {
      final registry = IsolatedStreamingRegistry();
      registry.registerRun('run-A', sessionId: 'sess-A');
      registry.registerRun('run-B', sessionId: 'sess-B');

      final stepA = registry.ensureStep(runId: 'run-A', stepId: 'turn-1');
      final stepB = registry.ensureStep(runId: 'run-B', stepId: 'turn-1');
      stepA.enqueueText('AAA');
      stepB.enqueueText('BBB');
      stepA.commitPending();
      stepB.commitPending();

      expect(stepA.text.materialize(), 'AAA');
      expect(stepB.text.materialize(), 'BBB');
      expect(registry.acceptsEvent(runId: 'run-A', expectedSessionId: 'sess-B'), isFalse);
      expect(registry.acceptsEvent(runId: 'run-B', expectedSessionId: 'sess-B'), isTrue);

      // 3 个并行子任务各自隔离且保留 60 条日志上限
      for (final sid in const ['sub-1', 'sub-2', 'sub-3']) {
        final sub = registry.ensureSubAgent(runId: 'run-A', subagentId: sid);
        sub.enqueueThought('思考-$sid');
        sub.enqueueText('正文-$sid  多空格\n换行');
        for (var i = 0; i < 75; i++) {
          sub.addLog('$sid-log-$i');
        }
        sub.flush();
        expect(sub.stepLogs.length, 60);
        expect(sub.cleanedTailPreview, '正文-$sid 多空格 换行');
      }

      // 成对编解码验证 runId 与 seq 透传
      const ev = AgentEvent(
        type: AgentEvent.kStepDelta,
        ts: 100,
        stepId: 'turn-1',
        delta: 'hello',
        runId: 'run-bg-42',
        seq: 7,
      );
      final encoded = encodeUiAgentEvent(ev);
      final decoded = AgentBridge.decodeUiAgentEvent(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.runId, 'run-bg-42');
      expect(decoded.seq, 7);
      registry.disposeAll();
    });
  });

  group('S03-02 (P03): 展示行缓存与 ID 索引，纯增量 0 次全量重算', () {
    test('20 / 500 / 1000 条消息下，纯增量阶段全量计算次数为 0；结构变化后逐行一致', () {
      for (final count in const [20, 500, 1000]) {
        final cache = DisplayRowCache<String, String>();
        final msgs = List<String>.generate(count, (i) => 'msg-$i');
        var structVer = 1;

        List<String> computeRows() => msgs.map((m) => 'row:$m').toList();

        // 首次构建：计算 1 次
        final first = cache.getOrCompute(
          key: DisplayRowCacheKey(
            sessionId: 'sess-$count',
            subagentId: '',
            stepDetailName: 'standard',
            structureVersion: structVer,
            messageCount: msgs.length,
            compressedNoteCount: 0,
          ),
          messages: msgs,
          idOf: (m) => m,
          compute: computeRows,
        );
        expect(first.length, count);
        expect(cache.fullRecomputeCount, 1);

        // 模拟 100 次纯增量刷新（结构版本不变）-> 全量计算增量应为 0
        for (var tick = 0; tick < 100; tick++) {
          final hit = cache.getOrCompute(
            key: DisplayRowCacheKey(
              sessionId: 'sess-$count',
              subagentId: '',
              stepDetailName: 'standard',
              structureVersion: structVer,
              messageCount: msgs.length,
              compressedNoteCount: 0,
            ),
            messages: msgs,
            idOf: (m) => m,
            compute: computeRows,
          );
          expect(identical(hit, first), isTrue);
        }
        expect(cache.fullRecomputeCount, 1);
        expect(cache.cacheHitCount, 100);
        expect(cache.indexOfMessage('msg-${count - 1}', msgs, (m) => m), count - 1);

        // 历史前插触发结构版本递增 -> 逐行与全新计算一致
        msgs.insert(0, 'older-0');
        structVer++;
        final afterPrepend = cache.getOrCompute(
          key: DisplayRowCacheKey(
            sessionId: 'sess-$count',
            subagentId: '',
            stepDetailName: 'standard',
            structureVersion: structVer,
            messageCount: msgs.length,
            compressedNoteCount: 0,
          ),
          messages: msgs,
          idOf: (m) => m,
          compute: computeRows,
        );
        expect(cache.fullRecomputeCount, 2);
        expect(afterPrepend, computeRows());
        expect(cache.indexOfMessage('older-0', msgs, (m) => m), 0);
      }
    });
  });

  group('S03-03 (P04): 5 万字符含 emoji/代码、4000 字符隔拍停止与强制收尾', () {
    test('回放 5 万字符含 emoji 与代码，在超过 4000 字符后强制提交收尾不漏不重且不切坏 emoji', () {
      final registry = IsolatedStreamingRegistry();
      registry.registerRun('run-50k', sessionId: 'sess-50k');
      final step = registry.ensureStep(runId: 'run-50k', stepId: 'turn-1');

      const unit = '代码片段 `const x = 1;` 🚀 中文测试\n';
      final expectedBuf = StringBuffer();
      var totalChars = 0;
      while (totalChars < 50000) {
        step.enqueueText(unit);
        step.enqueueReasoning(unit);
        expectedBuf.write(unit);
        totalChars += unit.length;
        // 超过 4000 字符后模拟隔拍期间未提交就突然停止
        if (totalChars < 4200 || totalChars % 1000 < unit.length) {
          step.commitPending();
        }
      }

      // 强制提交余量并关闭（模拟用户停止 / 异常结束 / 断流）
      registry.forceFlushAndCloseRun('run-50k', status: 'stopped');

      final expected = expectedBuf.toString();
      expect(step.text.materialize(), expected);
      expect(step.reasoning.materialize(), expected);
      expect(step.text.tailPreview.length, lessThanOrEqualTo(6400));
      expect(step.reasoning.tailPreview.length, lessThanOrEqualTo(3200));
      // 验证 tailPreview 末尾没有孤立低代理导致乱码
      expect(step.text.tailPreview.contains('\uFFFD'), isFalse);
      expect(step.reasoning.tailPreview.contains('\uFFFD'), isFalse);
      // 关闭后的迟到事件被拒收
      expect(registry.isRunClosed('run-50k'), isTrue);
      expect(registry.acceptsEvent(runId: 'run-50k', expectedSessionId: 'sess-50k'), isFalse);
      registry.disposeAll();
    });
  });
}
