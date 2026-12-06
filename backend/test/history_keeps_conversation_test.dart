// **回填历史：工具密集的一轮不许把对话正文挤掉**（2026-12-02）
//
// 用户报：「上一轮对话的消息直接忘记，我说了继续，结果自己先去查一遍记忆文件」。
//
// 根因之一：历史只按"最近 40 条"裁剪，而一轮手机操作任务常有 10~30 次工具调用，
// 每个批次占 2 条 ⇒ **一轮就能把 40 条吃光**，用户上一轮说的话、
// 助手做过什么全被裁掉，模型醒来等于失忆，只能去翻记忆文件。
//
// 修法：先淘汰旧的工具批次（保留最近 kHistoryMaxToolBatches 批），再按条数裁剪。

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

List<Map<String, dynamic>> _rowsWithToolHeavyRound({
  required int batches,
  required String firstUser,
  required String lastUser,
}) {
  final rows = <Map<String, dynamic>>[
    {'role': 'user', 'text': firstUser},
    {'role': 'assistant', 'text': '收到，我这就开始。'},
  ];
  for (var i = 0; i < batches; i++) {
    final id = 'c$i';
    rows.add({
      'role': 'tool_call',
      'id': id,
      'tool': 'run_shell',
      'args': {'cmd': 'echo $i'},
    });
    rows.add({
      'role': 'tool',
      'id': id,
      'tool': 'run_shell',
      'result': 'out $i',
      'ok': true,
    });
  }
  rows
    ..add({'role': 'user', 'text': lastUser})
    ..add({'role': 'assistant', 'text': '已完成上一轮。'});
  return rows;
}

String _textOf(Object m) {
  if (m is UserMessage) {
    return m.contents
        .whereType<TextPart>()
        .map((p) => p.text)
        .join();
  }
  if (m is ModelMessage) return m.textOutput ?? '';
  return '';
}

void main() {
  test('25 个工具批次之后：用户的原话仍在历史里（旧实现会被裁掉）', () {
    final rows = _rowsWithToolHeavyRound(
      batches: 25,
      firstUser: '帮我把系统提示词写成 TXT',
      lastUser: '继续',
    );

    final h = sessionRowsToHistory(rows);

    final texts = h.map(_textOf).toList();
    expect(
      texts,
      contains('帮我把系统提示词写成 TXT'),
      reason: '用户上一轮说的话必须还在 —— 否则模型只能去翻记忆文件',
    );
    expect(texts, contains('收到，我这就开始。'));
    expect(texts, contains('继续'));
    expect(texts, contains('已完成上一轮。'));
  });

  test('工具批次只保留最近 kHistoryMaxToolBatches 批', () {
    final rows = _rowsWithToolHeavyRound(
      batches: 10,
      firstUser: 'u-first',
      lastUser: 'u-last',
    );

    final h = sessionRowsToHistory(rows);

    final results = h.whereType<FunctionExecutionResultMessage>().toList();
    expect(results, hasLength(kHistoryMaxToolBatches));
    // 留下的必须是最新的几批（c7/c8/c9），不是最早的
    final kept = results
        .expand((r) => r.results)
        .map((r) => r.id)
        .toList();
    expect(kept, containsAll(<String>['c7', 'c8', 'c9']));
    expect(kept, isNot(contains('c0')));
  });

  test('删除按成对进行：不许出现"有调用无结果"的残批', () {
    final rows = _rowsWithToolHeavyRound(
      batches: 6,
      firstUser: 'u',
      lastUser: 'u2',
    );

    final h = sessionRowsToHistory(rows);

    for (var i = 0; i < h.length; i++) {
      final m = h[i];
      if (m is ModelMessage && m.functionCalls.isNotEmpty) {
        expect(
          i + 1 < h.length && h[i + 1] is FunctionExecutionResultMessage,
          isTrue,
          reason: '第 $i 条的调用后面必须紧跟结果（否则 provider 400）',
        );
      }
      if (m is FunctionExecutionResultMessage) {
        expect(i > 0, isTrue);
      }
    }
  });

  test('纯对话（没有工具）行为不变：仍按 40 条裁剪', () {
    final rows = <Map<String, dynamic>>[];
    for (var i = 0; i < 60; i++) {
      rows.add({'role': 'user', 'text': 'm$i'});
    }
    final h = sessionRowsToHistory(rows);
    expect(h, hasLength(kHistoryMaxMessages));
  });
}
