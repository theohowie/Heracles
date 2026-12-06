// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **App 执行器级端到端（2026-11-17）** —— 分析→报告，走 LocalAgentExecutor。
//
// 为什么还要这一层：backend 的 `general_workflow_e2e_test` 用的是 `HeraclesAgent` 直连；
// 而生产路径是 `LocalAgentExecutor`（装配能力、落会话、写用量）。本用例证明：
//   ① 新工具在 App 装配出来的工具表里可用；
//   ② 工具调用与结果真的写进会话 JSONL；
//   ③ 报告文件真的由代码生成（数字不经过模型手抄）。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/services/local_agent.dart';
import 'package:heracles/services/session_store.dart';
import 'package:heracles_backend/heracles_backend.dart';

const String _sid = 's1793100000000';
const String _csv = '区域,金额\n华东,100\n华南,250\n';

AppSettings _settings() => AppSettings(
      permission: PermissionMode.fullAccess,
      providers: [
        AppSettings.defaultProviders.first
            .copyWith(apiKey: 'k', enabled: true, isDefault: true),
      ],
    );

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
      model: mc.model,
      stopReason: 'stop',
      textOutput: '完成。',
    );
  }
}

/// 模型侧必败（等价 HTTP 402/网络错误）。
class _FailingClient implements LLMClient {
  @override
  Future<ModelMessage> generate(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    dynamic cancelToken,
  }) async =>
      throw Exception('账户余额不足：模型服务拒绝了这次请求（HTTP 402）');

  @override
  Future<Stream<StreamingMessage>> stream(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    dynamic cancelToken,
  }) async =>
      throw Exception('账户余额不足：模型服务拒绝了这次请求（HTTP 402）');
}

class _Ws extends WorkspaceCapability {
  String? wrotePath;
  String? wroteText;

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async =>
      CapabilitySuccess('', metadata: {'bytes': utf8.encode(_csv)});

  @override
  Future<CapabilityResult> write(String path, String content) async {
    wrotePath = path;
    wroteText = content;
    return const CapabilitySuccess('ok');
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

/// 假「手机 shell」：只认 `uiautomator dump`，回一段固定控件树。
class _Shell implements ShellCapability {
  final List<String> commands = <String>[];

  @override
  Future<CapabilityResult> run(
    String command, {
    Duration timeout = const Duration(minutes: 5),
    void Function(String chunk)? onOutput,
  }) async {
    commands.add(command);
    if (command.contains('uiautomator dump')) return CapabilitySuccess(_uiXml);
    return const CapabilitySuccess('ok');
  }
}

const String _uiXml = '''<hierarchy rotation="0">
  <node index="0" text="" resource-id="" class="android.widget.FrameLayout" package="com.demo"
        content-desc="" clickable="false" enabled="true" scrollable="false" bounds="[0,0][1080,2400]">
    <node index="1" text="登录" resource-id="com.demo:id/btn_login" class="android.widget.Button"
          package="com.demo" content-desc="" clickable="true" enabled="true" scrollable="false"
          bounds="[100,200][500,300]" />
  </node>
</hierarchy>''';

class _Store extends SessionStore {
  _Store() : super(workspaceRoot: '/ws/fake');
  final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];

  @override
  Future<String> createSession(String title) async => _sid;
  @override
  Future<void> touchSession(String sessionId) async {}
  @override
  Future<List<Map<String, dynamic>>> loadMessages(
    String sessionId, {
    int limit = SessionStore.defaultRecentLimit,
    int offset = 0,
  }) async =>
      List<Map<String, dynamic>>.of(rows);
  @override
  Future<bool> appendMessage(
      String sessionId, Map<String, dynamic> message) async {
    rows.add(Map<String, dynamic>.from(message));
    return true;
  }
}

class _BytesWs extends _Ws {
  Uint8List? bytes;
  String? path;

  @override
  Future<CapabilityResult> writeBytes(String path, List<int> data,
      {int maxBytes = 20 * 1024 * 1024}) async {
    this.path = path;
    bytes = Uint8List.fromList(data);
    return CapabilitySuccess('ok', metadata: {'bytes': data.length});
  }
}

class _FilesWs extends _Ws {
  final Set<String> existing = {'a.txt', 'b.txt'};
  final List<String> moves = <String>[];

  @override
  Future<bool> exists(String path) async => existing.contains(path);

  @override
  Future<CapabilityResult> move(String from, String to) async {
    moves.add('$from→$to');
    existing
      ..remove(from)
      ..add(to);
    return const CapabilitySuccess('ok');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('① App 执行器：analyze_table → write_data_report 落会话并产出报告', () async {
    final store = _Store();
    final ws = _Ws();
    final client = _Steps([
      (
        name: 'analyze_table',
        args: '{"path":"a.csv","operation":"aggregate","column":"金额","agg":"sum"}',
      ),
      (
        name: 'write_data_report',
        args: '{"path":"r.md","title":"汇总","table_path":"a.csv",'
            '"sections":[{"kind":"aggregate","column":"金额","agg":"sum"}]}',
      ),
    ]);

    final executor = LocalAgentExecutor(
      workspacePath: '/ws/fake',
      settings: _settings(),
      sessionStore: store,
      clientForTest: client,
      capabilitiesForTest: Capabilities(workspace: ws),
    );

    await executor
        .run(request: '算金额并出报告', sessionId: _sid)
        .then((h) => h.result);

    // ① 报告真的生成了，且数字是代码算的
    expect(ws.wrotePath, 'r.md');
    expect(ws.wroteText, contains('结果：350'));

    // ② 会话里有两组 tool_call + tool 结果（不只是最后一句）
    final calls = store.rows.where((r) => r['role'] == 'tool_call').toList();
    expect(calls.map((r) => r['tool']),
        containsAll(<String>['analyze_table', 'write_data_report']));
    final results = store.rows.where((r) => r['role'] == 'tool').toList();
    expect(results.any((r) => '${r['result']}'.contains('350')), isTrue,
        reason: '分析结果必须落盘（回放/导出要能读到）');

    // ③ 最终回答落盘
    expect(
      store.rows.any((r) => r['role'] == 'assistant' && '${r['text']}'.contains('完成')),
      isTrue,
    );
  });

  test('② App 执行器：analyze_table → write_table 直接产出 xlsx（回读一致）', () async {
    final store = _Store();
    final ws = _BytesWs();
    final client = _Steps([
      (
        name: 'analyze_table',
        args: '{"path":"a.csv","operation":"group_by","group_by":"区域",'
            '"value_column":"金额","agg":"sum"}',
      ),
      (
        name: 'write_table',
        args: '{"path":"out.xlsx","table_path":"a.csv","operation":"group_by",'
            '"group_by":"区域","value_column":"金额","agg":"sum"}',
      ),
    ]);

    final executor = LocalAgentExecutor(
      workspacePath: '/ws/fake',
      settings: _settings(),
      sessionStore: store,
      clientForTest: client,
      capabilitiesForTest: Capabilities(workspace: ws),
    );

    await executor
        .run(request: '按区域汇总并导出 Excel', sessionId: _sid)
        .then((h) => h.result);

    // ① 产出的是真的 xlsx（能被 backend 的 reader 按单元格引用读回）
    expect(ws.path, 'out.xlsx');
    final back = TableData.parseXlsx(ws.bytes!);
    expect(back.columns, ['区域', 'sum(金额)', '非空行数']);
    final byRegion = {for (final r in back.rows) r[0]: r[1]};
    expect(byRegion['华东'], '100');
    expect(byRegion['华南'], '250');

    // ② 两组工具调用都进了会话（回放/导出能看到做了哪一步）
    final calls = store.rows.where((r) => r['role'] == 'tool_call').toList();
    expect(calls.map((r) => r['tool']),
        containsAll(<String>['analyze_table', 'write_table']));
  });

  test('③ App 执行器：write_pptx 产出可回读的演示文稿', () async {
    final store = _Store();
    final ws = _BytesWs();
    final client = _Steps([
      (
        name: 'write_pptx',
        args: '{"path":"deck.pptx","slides":['
            '{"title":"季度分析","bullets":[{"text":"华东 300 万"}]},'
            '{"title":"下一步","bullets":["补华南渠道"]}]}',
      ),
    ]);

    final executor = LocalAgentExecutor(
      workspacePath: '/ws/fake',
      settings: _settings(),
      sessionStore: store,
      clientForTest: client,
      capabilitiesForTest: Capabilities(workspace: ws),
    );

    await executor
        .run(request: '做个汇报 PPT', sessionId: _sid)
        .then((h) => h.result);

    expect(ws.path, 'deck.pptx');
    final doc = readDocument(ws.bytes!, 'deck.pptx');
    expect(doc.ok, isTrue, reason: doc.error ?? '');
    expect(doc.text, contains('季度分析'));
    expect(doc.text, contains('补华南渠道'));

    final calls = store.rows.where((r) => r['role'] == 'tool_call').toList();
    expect(calls.map((r) => r['tool']), contains('write_pptx'));
  });

  test('④ App 执行器：apply_file_ops 批量移动（真执行、可核对）', () async {
    final store = _Store();
    final ws = _FilesWs();
    final client = _Steps([
      (
        name: 'apply_file_ops',
        args: '{"ops":[{"from":"a.txt","to":"a2.txt"},'
            '{"from":"b.txt","to":"b2.txt"}]}',
      ),
    ]);

    final executor = LocalAgentExecutor(
      workspacePath: '/ws/fake',
      settings: _settings(),
      sessionStore: store,
      clientForTest: client,
      capabilitiesForTest: Capabilities(workspace: ws),
    );

    await executor
        .run(request: '把两个文件改名', sessionId: _sid)
        .then((h) => h.result);

    expect(ws.moves, ['a.txt→a2.txt', 'b.txt→b2.txt']);
    expect(ws.existing, containsAll(<String>['a2.txt', 'b2.txt']));
    expect(ws.existing, isNot(contains('a.txt')));
  });

  test('⑥ 失败 run 必须带 failureReason（后台据此报错，不许静默完成）', () async {
    final store = _Store();
    final executor = LocalAgentExecutor(
      workspacePath: '/ws/fake',
      settings: _settings(),
      sessionStore: store,
      clientForTest: _FailingClient(),
      capabilitiesForTest: Capabilities(workspace: _Ws()),
    );

    final result =
        await executor.run(request: '随便发点什么', sessionId: _sid).then((h) => h.result);

    expect(result.stopReason, '运行失败');
    expect(result.failureReason, isNotNull,
        reason: '后台 Engine 的 _runTaskOnce 只认 failureReason；为空会把失败当成功');
    expect(result.failureReason, contains('402'));
  });

  test('⑤ App 执行器：phone_ui 走手机 shell（observe 真解析 dump）', () async {
    final store = _Store();
    final ws = _Ws();
    final sh = _Shell();
    final client = _Steps([
      (name: 'phone_ui', args: '{"action":"observe"}'),
    ]);

    final executor = LocalAgentExecutor(
      workspacePath: '/ws/fake',
      settings: _settings(),
      sessionStore: store,
      clientForTest: client,
      capabilitiesForTest: Capabilities(workspace: ws, shell: sh),
    );

    await executor.run(request: '看看屏幕上有什么', sessionId: _sid).then((h) => h.result);

    expect(sh.commands, isNotEmpty, reason: 'phone_ui 必须真的调用手机 shell');
    expect(sh.commands.first, contains('uiautomator dump'));
    final toolRows = store.rows.where((r) => r['role'] == 'tool').toList();
    expect(toolRows.any((r) => '${r['result']}'.contains('可点')), isTrue,
        reason: '观察结果必须落进会话（回放/审计要能读到）');
  });
}