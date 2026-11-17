// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **研究报告生成测试（1.0 RESEARCH-01）**
//
// 钉住"结论必须有来源"这条硬约束：无 url 的结论必须**整份拒绝**，
// 而不是生成一份看起来专业、实际没出处的报告。
import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';
import 'support/tool_result.dart';

class _Ws extends WorkspaceCapability {
  String? lastPath;
  String? lastText;

  @override
  Future<CapabilityResult> write(String path, String content) async {
    lastPath = path;
    lastText = content;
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

const _srcA = ResearchSource(url: 'https://a.example/1', title: '来源 A');
const _srcB = ResearchSource(url: 'https://b.example/2', title: '来源 B', quote: '原文片段');

void main() {
  group('渲染与强制来源', () {
    test('① 结论带 [S#] 引用；同一 URL 去重编号', () {
      final md = renderResearchReport(
        title: '测试报告',
        question: '结论是否可信？',
        findings: const [
          ResearchFinding(statement: '结论一', sources: [_srcA], confidence: 'high'),
          ResearchFinding(statement: '结论二', sources: [_srcA, _srcB]),
        ],
      );
      expect(md, contains('# 测试报告'));
      expect(md, contains('结论一 [S1]'));
      expect(md, contains('结论二 [S1][S2]'));
      expect(md, contains('来源未独立验证'));
      // 来源清单：A 只出现一次
      expect('来源 A'.allMatches(md).length, 1);
      expect(md, contains('[S2] https://b.example/2'));
    });

    test('② 无 url 的结论 ⇒ 拒绝生成（不是"悄悄省略"）', () {
      expect(
        () => renderResearchReport(
          title: 't',
          question: 'q',
          findings: const [
            ResearchFinding(statement: '无出处', sources: [ResearchSource(url: '  ')]),
          ],
        ),
        throwsA(isA<ResearchReportError>()
            .having((e) => e.message, 'message', contains('没有有效来源'))),
      );
    });

    test('③ 空 findings / 空标题 ⇒ 明确报错', () {
      expect(
        () => renderResearchReport(title: 't', question: 'q', findings: const []),
        throwsA(isA<ResearchReportError>()),
      );
      expect(
        () => renderResearchReport(
          title: ' ',
          question: 'q',
          findings: const [ResearchFinding(statement: 's', sources: [_srcA])],
        ),
        throwsA(isA<ResearchReportError>()),
      );
    });

    test('④ 冲突立场也必须带来源，并标注未解决', () {
      final md = renderResearchReport(
        title: 't',
        question: 'q',
        findings: const [ResearchFinding(statement: 's', sources: [_srcA])],
        conflicts: const [
          ResearchConflict(
            topic: '发布时间',
            positions: [
              ResearchPosition(claim: '2024 年', sources: [_srcA]),
              ResearchPosition(claim: '2025 年', sources: [_srcB]),
            ],
          ),
        ],
      );
      expect(md, contains('## 冲突与分歧'));
      expect(md, contains('发布时间（未解决）'));
      expect(md, contains('- 2024 年 [S1]'));
      expect(md, contains('- 2025 年 [S2]'));
    });
  });

  group('write_research_report 工具', () {
    Capabilities capsWith(_Ws ws) => Capabilities(workspace: ws);
    Tool toolOf(_Ws ws) =>
        buildResearchTools(ToolFactory(capsWith(ws)), capsWith(ws)).single;

    test('⑤ 生成 .md 并写入；返回结论/来源计数', () async {
      final ws = _Ws();
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'reports/r.md',
        'title': '调研',
        'question': '行业规模？',
        'findings': [
          {
            'statement': '规模约 100 亿',
            'confidence': 'high',
            'sources': [
              {'url': 'https://x.example/a', 'title': 'X 报告'},
            ],
          },
        ],
      });
      final text = textOf(r);
      expect(text, contains('已生成调研报告'));
      expect(text, contains('1 条结论'));
      expect(ws.lastPath, 'reports/r.md');
      expect(ws.lastText, contains('[S1] https://x.example/a'));
    });

    test('⑥ 结论缺 sources ⇒ 失败文本（不生成文件）', () async {
      final ws = _Ws();
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'r.md',
        'title': 't',
        'question': 'q',
        'findings': [
          {'statement': '无出处'},
        ],
      });
      expect(textOf(r), contains('sources'));
      expect(ws.lastPath, isNull);
    });

    test('⑦ 非 .md 路径 ⇒ 明确拒绝', () async {
      final ws = _Ws();
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'r.docx',
        'title': 't',
        'question': 'q',
        'findings': [
          {
            'statement': 's',
            'sources': [
              {'url': 'https://a'},
            ],
          },
        ],
      });
      expect(textOf(r), contains('.md'));
      expect(ws.lastPath, isNull);
    });
  });

  test('⑧ write_research_report 真的接进了 Agent 工具清单（防装配漏接）', () {
    final agent = HeraclesAgent(
      config: const BackendConfig(
        apiKey: 'test-not-used',
        modelName: 'test-model',
        baseUrl: 'http://127.0.0.1:1',
      ),
      capabilities: const Capabilities(),
    );
    final names = [for (final t in agent.toolsForTest()) t.name];
    expect(names, contains('write_research_report'));
  });
}