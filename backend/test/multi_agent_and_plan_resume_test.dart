// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 回归测试：
// 1) 中断任务续跑（initialPlan 恢复计划、立即推送 plan_updated、工具推进、终态关闭）
// 2) 多智能体团队协作（depends_on 分波次调度、上游 team_handoff 交付、流式 thought/text/handoff 事件）
// 3) Android HTML 外联 CSS/JS 路径提示词存在性

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  test('system prompt reminds agent of Android HTML external CSS/JS paths', () {
    final prompt = defaultSystemPrompt(const Capabilities());
    expect(prompt, contains('HTML 外联 CSS/JS 路径'));
    expect(prompt, contains('content://'));
    expect(prompt, contains('<style>'));
  });

  test('SubAgentScheduler.planWaves orders dependent tasks into later waves', () {
    const t1 = SubAgentTaskSpec(
      role: SubAgentRole.researcher,
      title: '调研结构',
      prompt: '查结构',
    );
    const t2 = SubAgentTaskSpec(
      role: SubAgentRole.coder,
      title: '编写代码',
      prompt: '改代码',
      scopePaths: ['lib/a.dart'],
      dependsOn: ['researcher'],
    );
    const t3 = SubAgentTaskSpec(
      role: SubAgentRole.reviewer,
      title: '代码审查',
      prompt: '审改动',
      dependsOn: ['coder'],
    );

    final waves = SubAgentScheduler.planWaves([t1, t2, t3]);
    expect(waves, hasLength(3));
    expect(waves[0].single.role, SubAgentRole.researcher);
    expect(waves[1].single.role, SubAgentRole.coder);
    expect(waves[2].single.role, SubAgentRole.reviewer);
  });

  test('initialPlan restores interrupted plan and advances to completion', () async {
    final client = _ResumePlanClient();
    final agent = HeraclesAgent(
      config: const BackendConfig(apiKey: 'k', modelName: 'm'),
      capabilities: Capabilities(shell: _OkShell()),
      client: client,
      options: const RunOptions(enablePlan: true),
    );

    final events = <HeraclesEvent>[];
    await for (final e in agent.run(
      '继续',
      initialPlan: const [
        HeraclesPlanStep('步骤一', HeraclesPlanStatus.done),
        HeraclesPlanStep('步骤二', HeraclesPlanStatus.pending),
      ],
    )) {
      events.add(e);
    }

    final updates = events.whereType<HeraclesPlanUpdated>().toList();
    expect(updates.length, greaterThanOrEqualTo(2));
    // 第一帧恢复时，步骤二自动进入 active
    expect(updates.first.steps[0].status, HeraclesPlanStatus.done);
    expect(updates.first.steps[1].status, HeraclesPlanStatus.active);
    // 工具执行成功后，_PlanProgressHook 自动推进步骤二为 done
    expect(updates.last.steps[1].status, HeraclesPlanStatus.done);

    final closed = events.whereType<HeraclesPlanClosed>().toList();
    expect(closed, hasLength(1));
    expect(closed.single.reachedGoal, isTrue);
  });
}

class _OkShell implements ShellCapability {
  @override
  Future<CapabilityResult> run(
    String command, {
    Duration timeout = const Duration(minutes: 5),
    void Function(String chunk)? onOutput,
  }) async =>
      const CapabilitySuccess('ok', metadata: <String, dynamic>{'exitCode': 0});
}

class _ResumePlanClient implements LLMClient {
  int _calls = 0;

  ModelMessage _reply(ModelConfig mc) {
    final c = _calls++;
    if (c == 0) {
      return ModelMessage(
        model: mc.model,
        stopReason: 'tool_calls',
        textOutput: '继续执行步骤二',
        functionCalls: [
          FunctionCall(
            id: 'c1',
            name: 'run_shell_command',
            arguments: '{"command":"echo hi"}',
          ),
        ],
      );
    }
    return ModelMessage(
      model: mc.model,
      textOutput: '全部步骤已完成',
      stopReason: 'stop',
    );
  }

  @override
  Future<ModelMessage> generate(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    dynamic cancelToken,
  }) async =>
      _reply(modelConfig);

  @override
  Future<Stream<StreamingMessage>> stream(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    dynamic cancelToken,
  }) async =>
      Stream<StreamingMessage>.fromIterable(
        [StreamingMessage(modelMessage: _reply(modelConfig))],
      );
}
