// **后台执行的结果/事件映射**（2026-12-02，聊天切后台的最后一环）
//
// `AgentBridge.run` 打开开关后把运行交给后台 Engine，但仍要返回与本地执行
// **同形状**的 `AgentRunResult`，否则 chat_screen 会当成"空回答"。
//
// 这里锁住两件事：
//  · 成功 ⇒ finalText 原样、turns 为空（我们不伪造 token 统计）；
//  · 失败 ⇒ failureReason 必须有内容（不许静默失败）。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/background/agent_runtime.dart';
import 'package:heracles/services/agent_bridge.dart';

void main() {
  test('成功结果 → finalText 原样、turns 为空（不伪造 token 统计）', () {
    const out = BackgroundTaskOutcome(ok: true, result: '完成：页面已写好');
    final r = backgroundOutcomeToRunResult(
      outcome: out,
      sessionId: 's1',
      wallMs: 1234,
    );
    expect(r.finalText, '完成：页面已写好');
    expect(r.turns, isEmpty);
    expect(r.totalPromptTokens, 0);
    expect(r.totalOutputTokens, 0);
    expect(r.sessionId, 's1');
    expect(r.cancelled, isFalse);
    expect(r.failureReason, isNull);
    expect(r.taskWallMs, 1234);
  });

  test('失败结果 → failureReason 必须有内容（不许静默失败）', () {
    const out = BackgroundTaskOutcome(ok: false, error: '模型返回 401');
    final r = backgroundOutcomeToRunResult(outcome: out, sessionId: null);
    expect(r.failureReason, '模型返回 401');
    expect(r.finalText, '');
  });

  test('失败但没给原因 → 用兜底人话，不能是空串', () {
    const out = BackgroundTaskOutcome(ok: false);
    final r = backgroundOutcomeToRunResult(outcome: out, sessionId: null);
    expect((r.failureReason ?? '').trim(), isNotEmpty);
  });

  test('取消 → cancelled=true（UI 走"已停止"分支，不渲染空回答）', () {
    const out = BackgroundTaskOutcome(ok: false, cancelled: true);
    final r = backgroundOutcomeToRunResult(outcome: out, sessionId: 's2');
    expect(r.cancelled, isTrue);
    expect(r.sessionId, 's2');
  });
}
