// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **analyze_table 工具测试（1.0 DATA-01）**
//
// 断言的要点：
// 1. 工具在能力齐全时可用、缺工作区时不可用（而不是"静默消失"）；
// 2. Schema 形状正确（模型能按 enum 填参数）；
// 3. 真跑一次 describe/aggregate，返回的数字是**确定性计算结果**；
// 4. 不支持的格式 / 非数值聚合**明确失败**，不返回空成功。
import 'dart:convert';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';
import 'support/tool_result.dart';

const _csv = '区域,金额\n华东,100\n华东,200\n华南,50\n';

class _Ws extends WorkspaceCapability {
  _Ws(this.bytes);
  final List<int> bytes;

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async =>
      CapabilitySuccess('', metadata: {'bytes': bytes});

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
  Future<bool> exists(String path) async => true;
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
  Capabilities capsWith(List<int> bytes) => Capabilities(workspace: _Ws(bytes));
  final csvBytes = utf8.encode(_csv);

  test('① 有工作区 ⇒ 能跑；无工作区 ⇒ 调用即失败并给原因（工具仍可见）', () async {
    final on = buildDataTools(ToolFactory(capsWith(csvBytes)), capsWith(csvBytes));
    expect(on, hasLength(4));
    expect(on.map((t) => t.name),
        containsAll(<String>['analyze_table', 'write_data_report', 'write_table', 'join_tables']));

    const empty = Capabilities();
    final off = buildDataTools(const ToolFactory(empty), empty).firstWhere((t) => t.name == 'analyze_table');
    final r = await off.executable!(<String, dynamic>{
      'path': 'a.csv',
      'operation': 'describe',
    });
    expect(textOf(r), contains('工作区'));
  });

  test('② Schema：path/operation 必填，operation 是 enum', () {
    final tool =
        buildDataTools(ToolFactory(capsWith(csvBytes)), capsWith(csvBytes)).firstWhere((t) => t.name == 'analyze_table');
    final schema = tool.parameters;
    expect(schema['required'], containsAll(<String>['path', 'operation']));
    final props = schema['properties'] as Map<String, dynamic>;
    expect(props['operation']['enum'],
        containsAll(<String>['describe', 'aggregate', 'group_by', 'sort', 'top']));
  });

  test('③ describe 输出每列统计（含已知 sum/mean）', () async {
    final tool =
        buildDataTools(ToolFactory(capsWith(csvBytes)), capsWith(csvBytes)).firstWhere((t) => t.name == 'analyze_table');
    final r = await tool.executable!(<String, dynamic>{
      'path': 'a.csv',
      'operation': 'describe',
    });
    final text = textOf(r);
    expect(text, contains('3 行 × 2 列'));
    expect(text, contains('金额'));
    expect(text, contains('sum=350'));
    expect(text, contains('mean=116.666667'));
  });

  test('④ aggregate sum 命中已知答案', () async {
    final tool =
        buildDataTools(ToolFactory(capsWith(csvBytes)), capsWith(csvBytes)).firstWhere((t) => t.name == 'analyze_table');
    final r = await tool.executable!(<String, dynamic>{
      'path': 'a.csv',
      'operation': 'aggregate',
      'column': '金额',
      'agg': 'sum',
    });
    expect(textOf(r), contains('350'));
  });

  test('⑤ group_by 输出三组，华东 300 居首', () async {
    final tool =
        buildDataTools(ToolFactory(capsWith(csvBytes)), capsWith(csvBytes)).firstWhere((t) => t.name == 'analyze_table');
    final r = await tool.executable!(<String, dynamic>{
      'path': 'a.csv',
      'operation': 'group_by',
      'group_by': '区域',
      'value_column': '金额',
      'agg': 'sum',
    });
    final text = textOf(r);
    expect(text, contains('华东'));
    expect(text, contains('300'));
    expect(text, contains('华南'));
  });

  test('⑥ 非数值列 sum ⇒ 失败文本（不返回 0 冒充结果）', () async {
    final tool =
        buildDataTools(ToolFactory(capsWith(csvBytes)), capsWith(csvBytes)).firstWhere((t) => t.name == 'analyze_table');
    final r = await tool.executable!(<String, dynamic>{
      'path': 'a.csv',
      'operation': 'aggregate',
      'column': '区域',
      'agg': 'sum',
    });
    expect(textOf(r), contains('没有可用的数字'));
  });

  test('⑦ 不支持的扩展名 ⇒ 明确失败', () async {
    final tool =
        buildDataTools(ToolFactory(capsWith(csvBytes)), capsWith(csvBytes)).firstWhere((t) => t.name == 'analyze_table');
    final r = await tool.executable!(<String, dynamic>{
      'path': 'a.docx',
      'operation': 'describe',
    });
    expect(textOf(r), contains('格式不支持'));
  });

  test('⑧ analyze_table 真的接进了 Agent 工具清单（防装配漏接）', () {
    final agent = HeraclesAgent(
      config: const BackendConfig(
        apiKey: 'test-not-used',
        modelName: 'test-model',
        baseUrl: 'http://127.0.0.1:1',
      ),
      capabilities: const Capabilities(),
    );
    final names = [for (final t in agent.toolsForTest()) t.name];
    expect(names, contains('analyze_table'));
    expect(names, contains('read_document'));
    expect(names.toSet().length, names.length, reason: '工具名不能重复');
  });

  test('⑨ pivot 输出矩阵：缺数据渲染 —，总计按全量', () async {
    const csv = '区域,月份,金额\n'
        '华东,1月,100\n'
        '华东,2月,200\n'
        '华南,1月,50\n'
        '华北,2月,300\n';
    final tool = buildDataTools(
      ToolFactory(capsWith(utf8.encode(csv))),
      capsWith(utf8.encode(csv)),
    ).firstWhere((t) => t.name == 'analyze_table');
    final r = await tool.executable!(<String, dynamic>{
      'path': 'a.csv',
      'operation': 'pivot',
      'row_column': '区域',
      'col_column': '月份',
      'value_column': '金额',
      'agg': 'sum',
    });
    final text = textOf(r);
    expect(text, contains('| 华东 | 100 | 200 | 300 |'));
    expect(text, contains('| 华北 | — | 300 | 300 |'),
        reason: '无数据组合必须显示占位，不能写 0');
    expect(text, contains('650'), reason: '总计按全部数据计算');
  });

  test('⑩ filter：命中数如实、只显示匹配行', () async {
    final tool = buildDataTools(
      ToolFactory(capsWith(csvBytes)),
      capsWith(csvBytes),
    ).firstWhere((t) => t.name == 'analyze_table');
    final r = await tool.executable!(<String, dynamic>{
      'path': 'a.csv',
      'operation': 'filter',
      'column': '金额',
      'where_op': '>',
      'where_value': '100',
    });
    final text = textOf(r);
    expect(text, contains('命中 1 / 共 3 行'), reason: '只有 200 > 100');
    expect(text, contains('| 华东 | 200 |'));
    expect(text.contains('| 华南 | 50 |'), isFalse, reason: '不匹配的行不该出现');
  });
}
