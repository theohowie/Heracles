// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **分析→报告 测试（1.0 DATA-01 收口）**
//
// 关键点：报告里的数字**由代码从同一份表格算出**，模型不参与抄写。
// 这里断言 Markdown 与 DOCX 两条产物都带正确数值，且工具在缺约束时明确失败。
import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';
import 'support/tool_result.dart';

const _csv = '区域,月份,金额\n'
    '华东,1月,100\n'
    '华东,2月,200\n'
    '华南,1月,50\n'
    '华北,2月,300\n';

class _Ws extends WorkspaceCapability {
  _Ws(this.bytes);
  final List<int> bytes;
  String? wrotePath;
  String? wroteText;
  List<int>? wroteBytes;

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async =>
      CapabilitySuccess('', metadata: {'bytes': bytes});

  @override
  Future<CapabilityResult> write(String path, String content) async {
    wrotePath = path;
    wroteText = content;
    return const CapabilitySuccess('ok');
  }

  @override
  Future<CapabilityResult> writeBytes(String path, List<int> b,
      {int maxBytes = 20 * 1024 * 1024}) async {
    wrotePath = path;
    wroteBytes = b;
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

void main() {
  final table = TableData.parseDelimited(_csv);

  test('① Markdown 报告：概览/聚合/分组/交叉表都带正确数值', () {
    final blocks = buildDataReportBlocks(
      title: '季度概览',
      tableName: 'a.csv',
      table: table,
      sections: const [
        ReportSection(kind: 'describe'),
        ReportSection(kind: 'aggregate', column: '金额', agg: 'sum'),
        ReportSection(
          kind: 'group_by',
          groupBy: '区域',
          valueColumn: '金额',
          agg: 'sum',
        ),
        ReportSection(
          kind: 'pivot',
          rowColumn: '区域',
          colColumn: '月份',
          valueColumn: '金额',
          agg: 'sum',
        ),
      ],
    );
    final md = renderBlocksAsMarkdown(blocks);
    expect(md, contains('# 季度概览'));
    expect(md, contains('数据源：a.csv（4 行 × 3 列）'));
    expect(md, contains('结果：650'), reason: '聚合 sum 必须是 650');
    expect(md, contains('| 华东 | 300 |'), reason: '分组/交叉表数字来自代码');
    expect(md, contains('总计：650'));
  });

  test('② DOCX 产物可回读，且数字与 Markdown 一致', () {
    final blocks = buildDataReportBlocks(
      title: '季度概览',
      tableName: 'a.csv',
      table: table,
      sections: const [
        ReportSection(kind: 'aggregate', column: '金额', agg: 'sum'),
      ],
    );
    final bytes = buildDataReportBytes(path: 'r.docx', blocks: blocks);
    expect(bytes.sublist(0, 2), [0x50, 0x4B]);
    final doc = readDocument(bytes, 'r.docx');
    expect(doc.ok, isTrue, reason: doc.error ?? '');
    expect(doc.text, contains('季度概览'));
    expect(doc.text, contains('650'));
  });

  group('write_data_report 工具', () {
    Capabilities capsWith(_Ws ws) => Capabilities(workspace: ws);
    Tool toolOf(_Ws ws) => buildDataTools(
          ToolFactory(capsWith(ws)),
          capsWith(ws),
        ).firstWhere((t) => t.name == 'write_data_report');

    test('③ 写 .md：产物含代码计算的数字', () async {
      final ws = _Ws(utf8.encode(_csv));
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'reports/q1.md',
        'title': 'Q1',
        'table_path': 'a.csv',
        'sections': [
          {'kind': 'aggregate', 'column': '金额', 'agg': 'sum'},
        ],
      });
      expect(textOf(r), contains('已生成数据报告'));
      expect(ws.wrotePath, 'reports/q1.md');
      expect(ws.wroteText, contains('结果：650'));
    });

    test('④ 写 .docx：产物是 zip 且可回读', () async {
      final ws = _Ws(utf8.encode(_csv));
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'reports/q1.docx',
        'title': 'Q1',
        'table_path': 'a.csv',
        'sections': [
          {'kind': 'group_by', 'group_by': '区域', 'value_column': '金额', 'agg': 'sum'},
        ],
      });
      expect(textOf(r), contains('已生成数据报告'));
      final bytes = Uint8List.fromList(ws.wroteBytes!);
      final doc = readDocument(bytes, 'q1.docx');
      expect(doc.ok, isTrue);
      expect(doc.text, contains('华东'));
      expect(doc.text, contains('300'));
    });

    test('⑤ 非法小节类型 ⇒ 明确失败且不写文件', () async {
      final ws = _Ws(utf8.encode(_csv));
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'x.md',
        'title': 'T',
        'table_path': 'a.csv',
        'sections': [
          {'kind': 'chart'},
        ],
      });
      expect(textOf(r), contains('不支持'));
      expect(ws.wrotePath, isNull);
    });

    test('⑥ 输出扩展名不支持 ⇒ 明确失败', () async {
      final ws = _Ws(utf8.encode(_csv));
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'x.pdf',
        'title': 'T',
        'table_path': 'a.csv',
        'sections': [
          {'kind': 'describe'},
        ],
      });
      expect(textOf(r), contains('.md'));
      expect(ws.wrotePath, isNull);
    });

    test('⑦ 真的接进 Agent 工具清单（防装配漏接）', () {
      final agent = HeraclesAgent(
        config: const BackendConfig(
          apiKey: 'k',
          modelName: 'm',
          baseUrl: 'http://127.0.0.1:1',
        ),
        capabilities: const Capabilities(),
      );
      final names = [for (final t in agent.toolsForTest()) t.name];
      expect(names, contains('write_data_report'));
    });
  });
}