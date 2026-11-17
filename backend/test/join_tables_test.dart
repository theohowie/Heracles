// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **两表关联测试（1.0 DATA-01：join）**
//
// 重点是「不猜」的几条：空 key 不匹配（不是「空串等于空串」）、重复 key 展开成多行并单独报数、
// 未匹配的右半部分填空串（不是 0）、select 里的未知列**报错**而不是悄悄丢掉。
import 'dart:convert';
import 'dart:typed_data';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

import 'support/tool_result.dart';

const _leftCsv = '区域,金额\n华东,100\n华南,50\n';
const _rightCsv = '区域,负责人\n华东,张三\n华北,李四\n';

TableData tbl(List<String> cols, List<List<String>> rows) =>
    TableData(columns: cols, rows: rows);

class _Ws extends WorkspaceCapability {
  _Ws(this.files);
  final Map<String, List<int>> files;
  final Map<String, List<int>> written = <String, List<int>>{};

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async {
    final b = files[path];
    if (b == null) return const CapabilityFailure('文件不存在');
    return CapabilitySuccess('', metadata: {'bytes': b});
  }

  @override
  Future<CapabilityResult> writeBytes(String path, List<int> bytes,
      {int maxBytes = 20 * 1024 * 1024}) async {
    written[path] = bytes;
    return CapabilitySuccess('ok', metadata: {'bytes': bytes.length});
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
  Future<bool> exists(String path) async => files.containsKey(path);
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
  group('joinTables（纯逻辑）', () {
    test('① inner：只留两边都有的 key，右表列加 right. 前缀', () {
      final r = joinTables(
        tbl(['区域', '金额'], [['华东', '100'], ['华南', '50']]),
        tbl(['区域', '负责人'], [['华东', '张三'], ['华北', '李四']]),
        leftKey: '区域',
        rightKey: '区域',
      );
      expect(r.table.columns, ['区域', '金额', 'right.区域', 'right.负责人']);
      expect(r.outputRows, 1);
      expect(r.table.rows.single, ['华东', '100', '华东', '张三']);
      expect(r.unmatchedLeft, 1, reason: '华南 在右表没有 ⇒ 未匹配');
      expect(r.unmatchedRight, 1, reason: '华北 在左表没有 ⇒ 未匹配');
    });

    test('② 空 key 永不匹配（两张表都有空 key 也不会被凑成一对）', () {
      final r = joinTables(
        tbl(['k', 'v'], [['', 'a'], ['x', 'b']]),
        tbl(['k', 'w'], [['', 'c'], ['x', 'd']]),
        leftKey: 'k',
        rightKey: 'k',
      );
      expect(r.outputRows, 1, reason: '只有 x 匹配；两个空 key 必须被忽略');
      expect(r.table.rows.single.first, 'x');
      expect(r.unmatchedLeft, 1);
      expect(r.unmatchedRight, 1);
    });

    test('③ 重复 key 展开成多行（并如实报 unmatched）', () {
      final r = joinTables(
        tbl(['k', 'v'], [['a', '1']]),
        tbl(['k', 'w'], [['a', 'x'], ['a', 'y']]),
        leftKey: 'k',
        rightKey: 'k',
      );
      expect(r.outputRows, 2);
      expect(r.table.rows.map((e) => e.last), ['x', 'y']);
      expect(r.unmatchedLeft, 0);
      expect(r.unmatchedRight, 0);
    });

    test('④ left：未匹配的左行保留，右半部分填空串（不是 0）', () {
      final r = joinTables(
        tbl(['k', 'v'], [['a', '1'], ['b', '2']]),
        tbl(['k', 'w'], [['a', 'x']]),
        leftKey: 'k',
        rightKey: 'k',
        how: 'left',
      );
      expect(r.outputRows, 2);
      expect(r.table.rows[1], ['b', '2', '', '']);
    });

    test('⑤ right / full：右表独有行也出现，左半部分填空串', () {
      final right = joinTables(
        tbl(['k', 'v'], [['a', '1']]),
        tbl(['k', 'w'], [['a', 'x'], ['b', 'y']]),
        leftKey: 'k',
        rightKey: 'k',
        how: 'right',
      );
      expect(right.outputRows, 2);
      expect(right.table.rows.last.skip(2), ['b', 'y']);
      expect(right.table.rows.last.take(2), ['', '']);

      final full = joinTables(
        tbl(['k', 'v'], [['a', '1'], ['c', '3']]),
        tbl(['k', 'w'], [['a', 'x'], ['b', 'y']]),
        leftKey: 'k',
        rightKey: 'k',
        how: 'full',
      );
      expect(full.outputRows, 3);
    });

    test('⑥ select 按给定顺序取列；未知列 ⇒ 报错（不静默丢）', () {
      final r = joinTables(
        tbl(['k', 'v'], [['a', '1']]),
        tbl(['k', 'w'], [['a', 'x']]),
        leftKey: 'k',
        rightKey: 'k',
        select: ['right.w', 'v'],
      );
      expect(r.table.columns, ['right.w', 'v']);
      expect(r.table.rows.single, ['x', '1']);

      expect(
        () => joinTables(
          tbl(['k'], [['a']]),
          tbl(['k'], [['a']]),
          leftKey: 'k',
          rightKey: 'k',
          select: ['没有这列'],
        ),
        throwsA(isA<TableParseError>()),
      );
    });

    test('⑦ 关联列不存在 / how 非法 ⇒ 明确报错', () {
      expect(
        () => joinTables(tbl(['k'], [['a']]), tbl(['k'], [['a']]),
            leftKey: 'nope', rightKey: 'k'),
        throwsA(isA<TableParseError>()),
      );
      expect(
        () => joinTables(tbl(['k'], [['a']]), tbl(['k'], [['a']]),
            leftKey: 'k', rightKey: 'k', how: 'outer2'),
        throwsA(isA<TableParseError>()),
      );
    });
  });

  group('工具层', () {
    _Ws ws() => _Ws({
          'left.csv': utf8.encode(_leftCsv),
          'right.csv': utf8.encode(_rightCsv),
        });

    test('⑧ join_tables 预览：报出未匹配数，且只读不写', () async {
      final w = ws();
      final caps = Capabilities(workspace: w);
      final tool = buildDataTools(ToolFactory(caps), caps)
          .firstWhere((t) => t.name == 'join_tables');
      final r = await tool.executable!(<String, dynamic>{
        'left_path': 'left.csv',
        'right_path': 'right.csv',
        'left_key': '区域',
        'right_key': '区域',
      });
      final text = textOf(r);
      expect(text, contains('未匹配：左 1 行'));
      expect(text, contains('右 1 行'));
      expect(text, contains('right.负责人'));
      expect(w.written, isEmpty, reason: '预览工具不许写文件');
    });

    test('⑨ write_table(operation=join) 落盘 xlsx，回读一致', () async {
      final w = ws();
      final caps = Capabilities(workspace: w);
      final tool = buildDataTools(ToolFactory(caps), caps)
          .firstWhere((t) => t.name == 'write_table');
      final r = await tool.executable!(<String, dynamic>{
        'path': 'out/加入负责人.xlsx',
        'table_path': 'left.csv',
        'operation': 'join',
        'right_table_path': 'right.csv',
        'left_key': '区域',
        'right_key': '区域',
        'how': 'left',
        'select': ['区域', '金额', 'right.负责人'],
      });
      expect(textOf(r), contains('已生成表格'));
      final bytes = w.written['out/加入负责人.xlsx']!;
      final back = TableData.parseXlsx(Uint8List.fromList(bytes));
      expect(back.columns, ['区域', '金额', 'right.负责人']);
      expect(back.rowCount, 2);
      expect(back.rows[0], ['华东', '100', '张三']);
      expect(back.rows[1], ['华南', '50', '']);
    });

    test('⑩ join 缺 right_table_path ⇒ 明确失败，不写任何文件', () async {
      final w = ws();
      final caps = Capabilities(workspace: w);
      final tool = buildDataTools(ToolFactory(caps), caps)
          .firstWhere((t) => t.name == 'write_table');
      final r = await tool.executable!(<String, dynamic>{
        'path': 'out/x.xlsx',
        'table_path': 'left.csv',
        'operation': 'join',
        'left_key': '区域',
        'right_key': '区域',
      });
      expect(textOf(r), contains('right_table_path'));
      expect(w.written, isEmpty);
    });

    test('⑪ 两个工具都装配进 Agent（防漏接）', () {
      final agent = HeraclesAgent(
        config: const BackendConfig(
          apiKey: 'k',
          modelName: 'm',
          baseUrl: 'http://127.0.0.1:1',
        ),
        capabilities: const Capabilities(),
      );
      final names = [for (final t in agent.toolsForTest()) t.name];
      expect(names, contains('join_tables'));
      expect(names, contains('write_table'));
    });
  });
}
