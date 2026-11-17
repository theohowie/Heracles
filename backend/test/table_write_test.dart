// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **表格产出测试（1.0 DATA-01 收尾）**
//
// 关键不是"写了个文件"，而是：
// 1. CSV 引号规则对（含逗号/引号/换行的单元格不会串列）；
// 2. XLSX 能被**自己的 reader** 按单元格引用回读，行列与数字一致；
// 3. 前导零 / 小数尾零这类文本不被"数字化"破坏；
// 4. write_table 工具端到端：源表 → 分组 → 落盘 → 回读，数字来自确定性计算。
import 'dart:convert';
import 'dart:typed_data';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

import 'support/tool_result.dart';

const _csv = '区域,金额\n华东,100\n华东,200\n华南,50\n';

class _Ws extends WorkspaceCapability {
  _Ws(this.bytes);
  final List<int> bytes;
  List<int>? written;
  String? writtenPath;

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async =>
      CapabilitySuccess('', metadata: {'bytes': bytes});

  @override
  Future<CapabilityResult> writeBytes(String path, List<int> bytes,
      {int maxBytes = 20 * 1024 * 1024}) async {
    writtenPath = path;
    written = bytes;
    return CapabilitySuccess('已写入 $path（${bytes.length} 字节）',
        metadata: {'bytes': bytes.length});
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
  group('CSV 序列化', () {
    test('① 分隔符/引号/换行的单元格按 RFC4180 加引号，列数不串', () {
      final csv = buildTableCsv(
        ['a', 'b', 'c'],
        [
          ['x,y', 'say "hi"', 'line1\nline2'],
        ],
      );
      expect(csv.split('\r\n').first, 'a,b,c');
      expect(csv, contains('"x,y"'));
      expect(csv, contains('"say ""hi"""'));
      expect(csv, contains('"line1\nline2"'));
    });

    test('② TSV 用制表符，且逗号不再需要引号', () {
      final tsv = buildTableCsv(
        ['a', 'b'],
        [
          ['x,y', 'z'],
        ],
        delimiter: '\t',
      );
      expect(tsv.split('\r\n')[1], 'x,y\tz');
    });
  });

  group('XLSX 生成 → 回读闭环', () {
    test('③ 表头与数据按引用对齐读回；数字仍是数字、前导零保持文本', () {
      final bytes = buildTableXlsx(
        ['区域', '金额', '编号'],
        [
          ['华东', '100', '007'],
          ['华南', '50.5', ''],
        ],
      );
      expect(bytes.length, greaterThan(400));
      final back = TableData.parseXlsx(bytes);
      expect(back.columns, ['区域', '金额', '编号']);
      expect(back.rowCount, 2);
      expect(back.rows[0], ['华东', '100', '007']);
      expect(back.rows[1][0], '华南');
      expect(back.rows[1][1], '50.5');
      // 空单元格不写成 0，也不写成空字符串以外的假值
      expect(back.rows[1][2], '');
    });

    test('④ 列引用在 Z 之后继续（AA/AB）仍然对得上', () {
      final cols = List<String>.generate(28, (i) => 'c${i + 1}');
      final row = List<String>.generate(28, (i) => '${i + 1}');
      final back = TableData.parseXlsx(buildTableXlsx(cols, [row]));
      expect(back.columns.length, 28);
      expect(back.columns.last, 'c28');
      expect(back.rows.single.last, '28');
    });

    test('⑤ OOXML 部件齐全（zip 结构真实，不是任意字节）', () {
      final entries = unzipEntries(buildTableXlsx(['a'], [['1']]));
      expect(entries, isNotNull);
      expect(entries!.keys, containsAll(<String>[
        '[Content_Types].xml',
        '_rels/.rels',
        'xl/workbook.xml',
        'xl/_rels/workbook.xml.rels',
        'xl/worksheets/sheet1.xml',
      ]));
    });

    test('⑥ 工作表名里的 XML 特殊字符被转义（workbook.xml 原始文本）', () {
      final entries = unzipEntries(buildTableXlsx(['a'], [['1']], sheetName: 'A&B'))!;
      expect(entries['xl/workbook.xml'], contains('name="A&amp;B"'));
      // 转义不能把数据带坏：表本身仍能读回
      expect(TableData.parseXlsx(buildTableXlsx(['a'], [['1']], sheetName: 'A&B'))
          .rows.single, ['1']);
    });
  });

  group('write_table 工具', () {
    Capabilities capsWith(List<int> bytes, _Ws ws) =>
        Capabilities(workspace: ws);

    test('⑦ group_by → .xlsx：落盘数字是确定性分组结果，回读一致', () async {
      final ws = _Ws(utf8.encode(_csv));
      final caps = capsWith(utf8.encode(_csv), ws);
      final tools = buildDataTools(ToolFactory(caps), caps);
      final tool = tools.firstWhere((t) => t.name == 'write_table');
      final r = await tool.executable!(<String, dynamic>{
        'path': 'out/汇总.xlsx',
        'table_path': 'data.csv',
        'operation': 'group_by',
        'group_by': '区域',
        'value_column': '金额',
        'agg': 'sum',
      });
      final text = textOf(r);
      expect(text, contains('已生成表格'));
      expect(ws.writtenPath, 'out/汇总.xlsx');
      final back = TableData.parseXlsx(Uint8List.fromList(ws.written!));
      expect(back.columns, ['区域', 'sum(金额)', '非空行数']);
      expect(back.rowCount, 2);
      // 华东 100+200=300（按值降序 ⇒ 华东在前）
      expect(back.rows[0], ['华东', '300', '2']);
      expect(back.rows[1], ['华南', '50', '1']);
    });

    test('⑧ filter → .csv：只写命中的行，不对缺列乱补', () async {
      final ws = _Ws(utf8.encode(_csv));
      final caps = capsWith(utf8.encode(_csv), ws);
      final tool = buildDataTools(ToolFactory(caps), caps)
          .firstWhere((t) => t.name == 'write_table');
      await tool.executable!(<String, dynamic>{
        'path': 'out/华东.csv',
        'table_path': 'data.csv',
        'operation': 'filter',
        'column': '区域',
        'where_op': '=',
        'where_value': '华东',
      });
      final text = utf8.decode(ws.written!);
      final lines = text.trim().split('\r\n');
      expect(lines.first, '区域,金额');
      expect(lines.length, 3); // 表头 + 2 行命中
      expect(text, isNot(contains('华南')));
    });

    test('⑨ 不支持的输出扩展名 ⇒ 明确失败', () async {
      final ws = _Ws(utf8.encode(_csv));
      final caps = capsWith(utf8.encode(_csv), ws);
      final tool = buildDataTools(ToolFactory(caps), caps)
          .firstWhere((t) => t.name == 'write_table');
      final r = await tool.executable!(<String, dynamic>{
        'path': 'out/x.docx',
        'table_path': 'data.csv',
        'operation': 'sort',
        'column': '金额',
      });
      expect(textOf(r), contains('只支持'));
      expect(ws.written, isNull);
    });

    test('⑩ 没有工作区能力 ⇒ 调用即失败并说原因（工具仍可见）', () async {
      const empty = Capabilities();
      final tool = buildDataTools(const ToolFactory(empty), empty)
          .firstWhere((t) => t.name == 'write_table');
      final r = await tool.executable!(<String, dynamic>{
        'path': 'out/x.csv',
        'table_path': 'data.csv',
        'operation': 'describe',
      });
      expect(textOf(r), contains('工作区'));
    });
  });
}
