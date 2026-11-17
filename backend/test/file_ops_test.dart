// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **批量文件操作预检测试（1.0 FILE-01）**
//
// 预检的价值全在"提前说出会出什么事"：源不存在、目标已存在（覆盖）、
// 目标重复、越界、链式冲突。这些都必须**阻断或明确警告**，不能放行。
import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';
import 'support/tool_result.dart';

class _Ws extends WorkspaceCapability {
  _Ws(this.existing);
  final Set<String> existing;
  bool wrote = false;

  @override
  Future<bool> exists(String path) async => existing.contains(path);

  @override
  Future<CapabilityResult> list(String path,
          {bool recursive = false, int maxEntries = 200}) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> read(String path,
          {int offset = 1, int limit = 0}) async =>
      const CapabilitySuccess('');
  @override
  Future<CapabilityResult> write(String path, String content) async {
    wrote = true;
    return const CapabilitySuccess('');
  }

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

class _AskingGate implements AskGate {
  final List<String> asked = <String>[];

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
    asked.add(toolName);
    return true;
  }
}

/// 只请求一次工具、然后给出最终回答的最小 LLM 客户端。
class _OneCallClient implements LLMClient {
  _OneCallClient({required this.name, required this.args});
  final String name;
  final String args;
  int calls = 0;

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
      Stream<StreamingMessage>.fromIterable([
        StreamingMessage(modelMessage: _reply(modelConfig)),
      ]);

  ModelMessage _reply(ModelConfig mc) {
    calls++;
    if (calls == 1) {
      return ModelMessage(
        model: mc.model,
        stopReason: 'tool_calls',
        functionCalls: [FunctionCall(id: 'c1', name: name, arguments: args)],
      );
    }
    return ModelMessage(model: mc.model, stopReason: 'stop', textOutput: '完成。');
  }
}

class _MoveWs extends _Ws {
  _MoveWs(super.existing);
  final List<String> moves = <String>[];
  String? failOn;
  String? failRollbackTo;

  @override
  Future<CapabilityResult> move(String from, String to) async {
    moves.add('$from→$to');
    if (failOn != null && from == failOn) {
      return const CapabilityFailure('模拟移动失败');
    }
    if (failRollbackTo != null && to == failRollbackTo) {
      return const CapabilityFailure('模拟回滚失败');
    }
    return const CapabilitySuccess('');
  }
}

void main() {
  FileOpsPlan plan(List<FileOp> ops, Set<String> existing) =>
      planFileOps(ops, exists: existing.contains);

  group('规划器', () {
    test('① 源存在、目标不存在 ⇒ 可执行', () {
      final p = plan(const [FileOp(from: 'a.txt', to: 'b.txt')], {'a.txt'});
      expect(p.errorCount, 0);
      expect(p.canExecute, isTrue);
    });

    test('② 源不存在 ⇒ 阻断', () {
      final p = plan(const [FileOp(from: 'missing.txt', to: 'b.txt')], {});
      expect(p.canExecute, isFalse);
      expect(p.ops.first.reasons.join(), contains('源文件不存在'));
    });

    test('③ 目标已存在 ⇒ 阻断（防覆盖）', () {
      final p = plan(const [FileOp(from: 'a.txt', to: 'b.txt')], {'a.txt', 'b.txt'});
      expect(p.canExecute, isFalse);
      expect(p.ops.first.reasons.join(), contains('目标已存在'));
    });

    test('④ 两个操作写同一目标 ⇒ 后者阻断', () {
      final p = plan(const [
        FileOp(from: 'a.txt', to: 'x.txt'),
        FileOp(from: 'b.txt', to: 'x.txt'),
      ], {'a.txt', 'b.txt'});
      expect(p.ops[0].status, FileOpStatus.ok);
      expect(p.ops[1].status, FileOpStatus.error);
      expect(p.ops[1].reasons.join(), contains('目标重复'));
    });

    test('⑤ 越界路径 ⇒ 阻断', () {
      final p = plan(const [FileOp(from: '../a.txt', to: 'b.txt')], {'../a.txt'});
      expect(p.ops.first.status, FileOpStatus.error);
      expect(p.ops.first.reasons.join(), contains('不能包含'));
    });

    test('⑥ 源与目标相同 ⇒ 阻断（无意义）', () {
      final p = plan(const [FileOp(from: 'a.txt', to: 'a.txt')], {'a.txt'});
      expect(p.ops.first.status, FileOpStatus.error);
      expect(p.ops.first.reasons.join(), contains('无意义'));
    });

    test('⑦ 链式 a→b、b→c ⇒ 警告（顺序执行会冲突）', () {
      final p = plan(const [
        FileOp(from: 'a.txt', to: 'b.txt'),
        FileOp(from: 'b.txt', to: 'c.txt'),
      ], {'a.txt', 'b.txt'});
      expect(p.ops[1].status, FileOpStatus.warn);
      expect(p.ops[1].reasons.join(), contains('顺序执行会冲突'));
    });
  });

  group('preview_file_ops 工具', () {
    Capabilities capsWith(_Ws ws) => Capabilities(workspace: ws);
    Tool toolOf(_Ws ws) => buildFileOpsTools(
          ToolFactory(capsWith(ws)),
          capsWith(ws),
        ).firstWhere((t) => t.name == 'preview_file_ops');

    test('⑧ 输出表格与结论；不写任何文件', () async {
      final ws = _Ws({'a.txt'});
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'ops': [
          {'from': 'a.txt', 'to': 'b.txt'},
        ],
      });
      final text = textOf(r);
      expect(text, contains('预检通过'));
      expect(text, contains('| 1 | a.txt | b.txt | OK |'));
      expect(ws.wrote, isFalse, reason: '预检是只读，绝不能写文件');
    });

    test('⑨ 有阻断项时明确"不要执行"', () async {
      final ws = _Ws({});
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'ops': [
          {'from': 'missing.txt', 'to': 'b.txt'},
        ],
      });
      expect(textOf(r), contains('不要执行'));
    });

    test('⑩ 超过上限 ⇒ 明确拒绝', () async {
      final ws = _Ws({});
      final ops = [
        for (var i = 0; i < ContractFileOps.maxOps + 1; i++)
          {'from': 'a$i.txt', 'to': 'b$i.txt'},
      ];
      final r = await toolOf(ws).executable!(<String, dynamic>{'ops': ops});
      expect(textOf(r), contains('分批'));
    });
  });

  test('⑪ preview_file_ops 真的接进了 Agent 工具清单（防装配漏接）', () {
    final agent = HeraclesAgent(
      config: const BackendConfig(
        apiKey: 'test-not-used',
        modelName: 'test-model',
        baseUrl: 'http://127.0.0.1:1',
      ),
      capabilities: const Capabilities(),
    );
    final names = [for (final t in agent.toolsForTest()) t.name];
    expect(names, contains('preview_file_ops'));
    expect(names, contains('apply_file_ops'), reason: '批量执行工具必须装配进 Agent');
  });

  group('apply_file_ops 工具', () {
    Capabilities capsWith(_Ws ws) => Capabilities(workspace: ws);
    Tool toolOf(_Ws ws) => buildFileOpsTools(
          ToolFactory(capsWith(ws)),
          capsWith(ws),
        ).firstWhere((t) => t.name == 'apply_file_ops');

    test('⑫ 全合法 ⇒ 逐条执行并如实报告条数', () async {
      final ws = _MoveWs({'a.txt', 'b.txt'});
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'ops': [
          {'from': 'a.txt', 'to': 'a2.txt'},
          {'from': 'b.txt', 'to': 'b2.txt'},
        ],
      });
      expect(textOf(r), contains('已执行 2 条'));
      expect(ws.moves, ['a.txt→a2.txt', 'b.txt→b2.txt']);
    });

    test('⑬ 有一条不合法 ⇒ 一条都不执行（不半套）', () async {
      final ws = _MoveWs({'a.txt'}); // b.txt 不存在
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'ops': [
          {'from': 'a.txt', 'to': 'a2.txt'},
          {'from': 'b.txt', 'to': 'b2.txt'},
        ],
      });
      expect(textOf(r), contains('一条都没有执行'));
      expect(textOf(r), contains('源文件不存在'));
      expect(ws.moves, isEmpty);
    });

    test('⑭ 中途失败 ⇒ 逆序回滚已完成的项', () async {
      final ws = _MoveWs({'a.txt', 'b.txt'})..failOn = 'b.txt';
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'ops': [
          {'from': 'a.txt', 'to': 'a2.txt'},
          {'from': 'b.txt', 'to': 'b2.txt'},
        ],
      });
      final text = textOf(r);
      expect(text, contains('第 2 条失败'));
      expect(text, contains('已回滚 1 / 1'));
      // 第一项被搬回去了
      expect(ws.moves, ['a.txt→a2.txt', 'b.txt→b2.txt', 'a2.txt→a.txt']);
    });

    test('⑮ 回滚也失败 ⇒ 明确要求人工核对（不假装干净）', () async {
      final ws = _MoveWs({'a.txt', 'b.txt'})
        ..failOn = 'b.txt'
        ..failRollbackTo = 'a.txt';
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'ops': [
          {'from': 'a.txt', 'to': 'a2.txt'},
          {'from': 'b.txt', 'to': 'b2.txt'},
        ],
      });
      final text = textOf(r);
      expect(text, contains('回滚也失败'));
      expect(text, contains('需要人工核对'));
    });

    test('⑯ manual 与 workspaceAuto 两档都要审批（批量移动不可逆）', () async {
      for (final mode in [ApprovalMode.manual, ApprovalMode.workspaceAuto]) {
        final gate = _AskingGate();
        final ws = _MoveWs({'a.txt'});
        final agent = HeraclesAgent(
          config: const BackendConfig(
            apiKey: 'k',
            modelName: 'm',
            baseUrl: 'http://127.0.0.1:1',
          ),
          capabilities: Capabilities(workspace: ws),
          client: _OneCallClient(
            name: 'apply_file_ops',
            args: '{"ops":[{"from":"a.txt","to":"b.txt"}]}',
          ),
          options: RunOptions(maxTurns: 3, maxToolCalls: 5, approvalMode: mode),
          askGate: gate,
        );
        await for (final _ in agent.run('改名')) {}
        expect(gate.asked, contains('apply_file_ops'),
            reason: '$mode 档下批量移动必须过审批');
      }
    });
  });
}