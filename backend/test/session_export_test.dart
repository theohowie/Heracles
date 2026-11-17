// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **会话导出测试（1.0 SHARE-01）**
//
// 两个必守点：① 行类型能映射成可读 Markdown，未知/内部行如实计数；
// ② **导出件必须脱敏**（Key/token 不得原文出现在分享件里）。
import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';
import 'support/tool_result.dart';

class _Ws extends WorkspaceCapability {
  _Ws(this.source);
  final String source;
  String? wrotePath;
  String? wroteText;
  int readCalls = 0;

  /// 故意模拟**真实能力层**：read() 返回带行号前缀的文本。
  /// 导出工具必须用 readBytes（否则每行 jsonDecode 都会失败）。
  @override
  Future<CapabilityResult> read(String path,
          {int offset = 1, int limit = 0}) async {
    readCalls++;
    final lines = const LineSplitter().convert(source);
    return CapabilitySuccess(
      [for (var i = 0; i < lines.length; i++) '| '].join('\n'),
    );
  }

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async =>
      CapabilitySuccess('', metadata: {'bytes': utf8.encode(source)});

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

List<String> _rows() => [
      jsonEncode({'role': 'user', 'text': '帮我看看这个项目'}),
      jsonEncode({'role': 'assistant', 'text': '好的，我先列文件。'}),
      jsonEncode({
        'role': 'tool_call',
        'tool': 'list_files',
        'args': {'path': '.'},
      }),
      jsonEncode({'role': 'tool', 'tool': 'list_files', 'result': 'a.txt\nb.txt'}),
      jsonEncode({
        'role': 'plan',
        'steps': [
          {'text': '读文件', 'status': 'done'},
          {'text': '写报告', 'status': 'active'},
        ],
      }),
      jsonEncode({'role': 'run_stopped', 'reason': 'token_budget', 'errorSummary': '到上限'}),
      jsonEncode({
        'role': 'changes',
        'files': [
          {'path': 'a.txt'},
        ],
      }),
      jsonEncode({'role': 'session_usage', 'runs': 1}),
      'not-json-line',
    ];

void main() {
  test('① 行类型映射为 Markdown；内部/坏行如实计数', () {
    final r = renderSessionMarkdown(_rows(), title: '演示');
    expect(r.markdown, contains('# 演示'));
    expect(r.markdown, contains('## 用户\n帮我看看这个项目'));
    expect(r.markdown, contains('### 调用 `list_files`'));
    expect(r.markdown, contains('### 结果 `list_files`'));
    expect(r.markdown, contains('- [x] 读文件'));
    expect(r.markdown, contains('### 运行中断'));
    expect(r.markdown, contains('### 改动文件'));
    expect(r.skippedRows, 2, reason: 'session_usage + 非 JSON 行');
    expect(r.markdown, contains('另有 2 行未导出'));
  });

  test('② 导出件脱敏：sk- 与 Bearer 不原文出现', () {
    final rows = [
      jsonEncode({'role': 'assistant', 'text': '你的 Key 是 sk-abcdefgh12345678 请收好'}),
      jsonEncode({'role': 'user', 'text': 'Authorization: Bearer abcdefgh12345678'}),
    ];
    final r = renderSessionMarkdown(rows);
    expect(r.markdown.contains('sk-abcdefgh12345678'), isFalse);
    expect(r.markdown.contains('abcdefgh12345678'), isFalse);
    expect(r.markdown, contains('***'));
    expect(r.redactions, greaterThanOrEqualTo(2));
  });

  group('export_session_markdown 工具', () {
    Capabilities capsWith(_Ws ws) => Capabilities(workspace: ws);
    Tool toolOf(_Ws ws) => buildSessionExportTools(
          ToolFactory(capsWith(ws)),
          capsWith(ws),
        ).single;

    test('③ 导出并写入 .md，返回计数', () async {
      final ws = _Ws(_rows().join('\n'));
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'source_path': '.heracles/sessions/s1.jsonl',
        'path': 'share/s1.md',
        'title': '分享件',
      });
      final text = textOf(r);
      expect(text, contains('已导出 share/s1.md'));
      expect(text, contains('跳过 2 行'));
      expect(ws.wrotePath, 'share/s1.md');
      expect(ws.wroteText, contains('# 分享件'));
      expect(ws.readCalls, 0, reason: '必须用 readBytes（read() 带行号前缀会毁掉 JSON 解析）');
    });

    test('④ 非 .md 目标 ⇒ 明确拒绝', () async {
      final ws = _Ws(_rows().join('\n'));
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'source_path': 'a.jsonl',
        'path': 's1.docx',
      });
      expect(textOf(r), contains('.md'));
      expect(ws.wrotePath, isNull);
    });

    test('⑤ 空源文件 ⇒ 明确失败', () async {
      final ws = _Ws('   ');
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'source_path': 'a.jsonl',
        'path': 's.md',
      });
      expect(textOf(r), contains('空'));
      expect(ws.wrotePath, isNull);
    });

    test('⑥ 真的接进 Agent 工具清单（防装配漏接）', () {
      final agent = HeraclesAgent(
        config: const BackendConfig(
          apiKey: 'k',
          modelName: 'm',
          baseUrl: 'http://127.0.0.1:1',
        ),
        capabilities: const Capabilities(),
      );
      final names = [for (final t in agent.toolsForTest()) t.name];
      expect(names, contains('export_session_markdown'));
    });
  });
}