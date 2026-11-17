// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **子代理审批继承（2026-11-17，H6 安全半边）**
//
// 教材 H6 说"子任务有独立上下文"；但还有一个**安全半边**：
// 子代理的危险操作**不能绕过用户审批**。实现上靠 `_workerSubAgent` 把
// `parent.hooks` 原样传下去（同一审批 hook 对象）——本测试钉住它：
// worker 调 `write_file` 时，审批门必须收到 `write_file`，拒绝后不得写盘。
import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

class _Action {
  const _Action.tool(this.name, this.args) : text = null;
  const _Action.text(this.text) : name = null, args = null;
  final String? name;
  final String? args;
  final String? text;
}

class _Client implements LLMClient {
  _Client(this.actions);
  final List<_Action> actions;
  int calls = 0;

  static final _usage = ModelUsage(
    promptTokens: 100,
    completionTokens: 10,
    totalTokens: 110,
  );

  @override
  Future<ModelMessage> generate(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    dynamic cancelToken,
  }) async {
    if (calls >= actions.length) {
      return ModelMessage(model: modelConfig.model, textOutput: '结束', stopReason: 'stop', usage: _usage);
    }
    final a = actions[calls++];
    if (a.text != null) {
      return ModelMessage(
        model: modelConfig.model,
        textOutput: a.text,
        stopReason: 'stop',
        usage: _usage,
      );
    }
    return ModelMessage(
      model: modelConfig.model,
      stopReason: 'tool_calls',
      usage: _usage,
      functionCalls: [
        FunctionCall(id: 'c$calls', name: a.name!, arguments: a.args!),
      ],
    );
  }

  @override
  Future<Stream<StreamingMessage>> stream(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    dynamic cancelToken,
  }) async =>
      Stream<StreamingMessage>.fromIterable([
        StreamingMessage(modelMessage: await generate(
          messages,
          tools: tools,
          toolChoice: toolChoice,
          modelConfig: modelConfig,
          jsonOutput: jsonOutput,
          cancelToken: cancelToken,
        )),
      ]);
}

class _Ws extends WorkspaceCapability {
  final List<String> writes = [];
  @override
  Future<CapabilityResult> write(String path, String content) async {
    writes.add(path);
    return const CapabilitySuccess('已写入');
  }

  @override
  Future<CapabilityResult> list(String path,
          {bool recursive = false, int maxEntries = 200}) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> read(String path,
          {int offset = 1, int limit = 0}) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> edit(String path, String o, String n) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> applyPatch(String path, String patch) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> mkdir(String path) async => const CapabilitySuccess('');
  @override
  Future<CapabilityResult> delete(String path, {bool recursive = false}) async =>
      const CapabilitySuccess('');
  @override
  Future<bool> exists(String path) async => false;
  @override
  Future<CapabilityResult> findFiles(String pattern, {int maxResults = 200}) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> grepFiles(String pattern,
          {String pathFilter = '', int maxResults = 200}) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> move(String from, String to) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> copy(String from, String to) async =>
      const CapabilitySuccess('');
}

class _Gate implements AskGate {
  _Gate({required this.approve});
  final bool approve;
  final List<String> asks = [];
  @override
  Future<String?> askUser(List<AskQuestion> questions) async => null;
  @override
  Future<bool> requestApproval({
    required String callId,
    required String toolName,
    required Map<String, String> args,
    required String risk,
    required String detail,
    required bool workspaceInside,
  }) async {
    asks.add(toolName);
    return approve;
  }
}

void main() {
  test('★★ 子代理的 write_file 同样要审批；批准后由 worker 写盘', () async {
    final ws = _Ws();
    final gate = _Gate(approve: true);
    final client = _Client([
      const _Action.tool(
        'delegate_task',
        '{"assignee":"worker","task_description":"在 a.txt 写点东西"}',
      ),
      const _Action.tool('write_file', '{"path":"a.txt","content":"x"}'),
      const _Action.text('子任务完成'),
      const _Action.text('完成'),
    ]);

    final agent = HeraclesAgent(
      config: const BackendConfig(apiKey: 'k', modelName: 'm'),
      capabilities: Capabilities(workspace: ws),
      options: const RunOptions(
        maxTurns: 8,
        maxToolCalls: 30,
        approvalMode: ApprovalMode.manual,
        enableSubAgents: true,
      ),
      askGate: gate,
      client: client,
    );

    await for (final _ in agent.run('派个子代理写文件').timeout(const Duration(seconds: 20))) {}

    expect(gate.asks, contains('write_file'),
        reason: '子代理必须继承主线程的审批 hook —— 否则"派子代理"就是审批绕过通道');
    expect(ws.writes, contains('a.txt'),
        reason: '审批通过后应由 worker 真的写盘（证明不是被跳过）');
  });
}
