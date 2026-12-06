// **后台 Engine 逐轮事件透传**（2026-12-03 用户要求）。
//
// 用户原话：「我不想要这个正在生成（第xx轮）这个。我要的是工具调用信息，
// 思考信息。不要这个什么第几轮的。要把每一轮做的事全部展示出来」。
//
// 后台执行时 UI 不跑执行器，只能靠事件总线。修之前只透传
// `tool_started/tool_finished`（外加一条合成的"正在生成（第 N 轮）"占位），
// 每轮的**思考、正文、步骤起止**全丢 —— 用户看到的就是一行轮次占位 +
// 几张工具卡。这里钉住 step 级事件 encode → decode 的字段完整性。

import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/background/agent_background_entry.dart';
import 'package:heracles/services/agent_bridge.dart';

AgentEvent? _roundTrip(AgentEvent e) {
  final encoded = encodeUiAgentEvent(e);
  if (encoded == null) return null;
  return AgentBridge.decodeUiAgentEvent(encoded);
}

void main() {
  test('step_started：stepId / title / index 必须过通道', () {
    final out = _roundTrip(const AgentEvent(
      type: AgentEvent.kStepStarted,
      ts: 1,
      stepId: 'turn-2',
      title: '分析需求',
      index: 2,
    ));
    expect(out, isNotNull);
    expect(out!.type, AgentEvent.kStepStarted);
    expect(out.stepId, 'turn-2');
    expect(out.title, '分析需求', reason: '标题丢了 UI 只能画占位，用户不要占位');
    expect(out.index, 2);
  });

  test('reasoning_delta：思考增量必须过通道（这就是"思考信息"）', () {
    final out = _roundTrip(const AgentEvent(
      type: AgentEvent.kReasoningDelta,
      ts: 2,
      stepId: 'turn-2',
      delta: '先看目录',
      index: 2,
    ));
    expect(out, isNotNull);
    expect(out!.type, AgentEvent.kReasoningDelta);
    expect(out.stepId, 'turn-2');
    expect(out.delta, '先看目录');
  });

  test('step_delta：正文逐字必须过通道', () {
    final out = _roundTrip(const AgentEvent(
      type: AgentEvent.kStepDelta,
      ts: 3,
      stepId: 'turn-3',
      delta: '写好了',
    ));
    expect(out, isNotNull);
    expect(out!.type, AgentEvent.kStepDelta);
    expect(out.delta, '写好了');
  });

  test('step_ended：最终文本/状态/耗时必须过通道（每轮收口可见）', () {
    final out = _roundTrip(const AgentEvent(
      type: AgentEvent.kStepEnded,
      ts: 4,
      stepId: 'turn-3',
      status: 'ok',
      durationMs: 1234,
      summary: '已写入 note.txt',
    ));
    expect(out, isNotNull);
    expect(out!.type, AgentEvent.kStepEnded);
    expect(out.stepId, 'turn-3');
    expect(out.status, 'ok');
    expect(out.durationMs, 1234);
    expect(out.summary, '已写入 note.txt');
  });

  test('空 delta 不制造空帧（不刷屏、不做假动画）', () {
    expect(
      encodeUiAgentEvent(const AgentEvent(
        type: AgentEvent.kStepDelta,
        ts: 5,
        stepId: 'turn-1',
        delta: '',
      )),
      isNull,
    );
  });

  test('工具事件照旧（原有链路不回归）', () {
    final out = _roundTrip(const AgentEvent(
      type: AgentEvent.kToolStarted,
      ts: 6,
      tool: 'write_file',
      args: {'path': 'a.txt'},
      surface: 'sandbox',
    ));
    expect(out, isNotNull);
    expect(out!.tool, 'write_file');
    expect(out.args?['path'], 'a.txt');
    expect(out.surface, 'sandbox');
  });
}
