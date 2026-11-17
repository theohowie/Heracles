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
    Tool toolOf(_Ws ws) =>
        buildFileOpsTools(ToolFactory(capsWith(ws)), capsWith(ws)).single;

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
  });
}