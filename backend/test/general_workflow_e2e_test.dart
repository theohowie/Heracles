// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **通用工作流端到端（2026-11-17）** —— 一次 run 里"先算数、再出文档"。
//
// 单工具测试证明各自能跑；这条证明**它们能在同一次运行里串起来**：
// 模型调 analyze_table（只读、不弹审批）→ 拿到 350 → 调 write_document
// （写操作、必须审批）→ 产物可回读为单位文档。
import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

const _csv = '区域,金额\n华东,100\n华南,250\n';

class _Steps implements LLMClient {
  _Steps(this.steps);
  final List<({String name, String args})> steps;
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
    if (calls <= steps.length) {
      final s = steps[calls - 1];
      return ModelMessage(
        model: mc.model,
        stopReason: 'tool_calls',
        functionCalls: [
          FunctionCall(id: 'c$calls', name: s.name, arguments: s.args),
        ],
      );
    }
    return ModelMessage(
      textOutput: '已完成：合计 350，报告已生成。',
      model: mc.model,
      stopReason: 'stop',
    );
  }
}

class _Ws extends WorkspaceCapability {
  List<int>? writtenBytes;
  String? writtenPath;

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async =>
      CapabilitySuccess('', metadata: {'bytes': utf8.encode(_csv)});

  @override
  Future<CapabilityResult> writeBytes(String path, List<int> bytes,
      {int maxBytes = 20 * 1024 * 1024}) async {
    writtenPath = path;
    writtenBytes = bytes;
    return CapabilitySuccess('已写入 $path');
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
  Future<CapabilityResult> write(String path, String content) async =>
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
    return true;
  }
}

void main() {
  test('① 一次 run：analyze_table → write_document，审批只在写，产物可回读', () async {
    final ws = _Ws();
    final gate = _Gate();
    final client = _Steps([
      (
        name: 'analyze_table',
        args: '{"path":"a.csv","operation":"aggregate","column":"金额","agg":"sum"}',
      ),
      (
        name: 'write_document',
        args: '{"path":"reports/summary.docx","blocks":['
            '{"type":"heading","level":1,"text":"金额汇总"},'
            '{"type":"paragraph","text":"合计 350"}]}',
      ),
    ]);

    final agent = HeraclesAgent(
      config: const BackendConfig(
        apiKey: 'test-not-used',
        modelName: 'test-model',
        baseUrl: 'http://127.0.0.1:1',
      ),
      capabilities: Capabilities(workspace: ws),
      options: const RunOptions(maxTurns: 6, maxToolCalls: 20, approvalMode: ApprovalMode.manual),
      askGate: gate,
      client: client,
    );

    final events = <HeraclesEvent>[];
    await for (final e in agent.run('算一下金额合计并生成报告').timeout(const Duration(seconds: 20))) {
      events.add(e);
    }

    // 只有写操作弹审批
    expect(gate.asks, ['write_document']);

    final finished = events.whereType<HeraclesToolFinished>().toList();
    expect(finished.map((e) => e.toolName), ['analyze_table', 'write_document']);
    expect(finished.every((e) => e.isError == false), isTrue,
        reason: '两个工具都应成功：${finished.map((e) => e.output).join(' / ')}');
    expect(finished.first.output, contains('350'));

    // 产物是真 DOCX，且能读回
    expect(ws.writtenPath, 'reports/summary.docx');
    final doc = readDocument(Uint8List.fromList(ws.writtenBytes!), 'summary.docx');
    expect(doc.ok, isTrue, reason: doc.error ?? '');
    expect(doc.text, contains('金额汇总'));
    expect(doc.text, contains('合计 350'));
  });
}