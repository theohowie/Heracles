// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **表格数据与确定性统计测试（1.0 DATA-01）**
//
// 覆盖：CSV 引号/CRLF/BOM、列宽补齐、XLSX 稀疏单元格按引用对齐、
// 类型推断、已知答案的 sum/mean/min/max/count/missing/distinct、
// 分组与排序、以及"非数值列不许假装算出 0"的失败路径。
import 'dart:convert';
import 'dart:typed_data';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

/// 写一个 **store（不压缩）** zip；`unzipEntries` 支持 store 条目。
Uint8List buildZipStore(Map<String, String> entries) {
  final locals = <List<int>>[];
  final centrals = <List<int>>[];
  var offset = 0;
  for (final e in entries.entries) {
    final name = utf8.encode(e.key);
    final data = utf8.encode(e.value);
    final local = BytesBuilder()
      ..add([0x50, 0x4b, 0x03, 0x04])
      ..add([10, 0]) // version
      ..add([0, 0]) // flags
      ..add([0, 0]) // store
      ..add([0, 0, 0, 0]) // time/date
      ..add([0, 0, 0, 0]) // crc（读取端不校验）
      ..add(_le32(data.length))
      ..add(_le32(data.length))
      ..add(_le16(name.length))
      ..add([0, 0])
      ..add(name)
      ..add(data);
    final l = local.toBytes();
    final central = BytesBuilder()
      ..add([0x50, 0x4b, 0x01, 0x02])
      ..add([10, 0])
      ..add([10, 0])
      ..add([0, 0])
      ..add([0, 0])
      ..add([0, 0, 0, 0])
      ..add([0, 0, 0, 0])
      ..add(_le32(data.length))
      ..add(_le32(data.length))
      ..add(_le16(name.length))
      ..add([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
      ..add(_le32(offset))
      ..add(name);
    locals.add(l);
    centrals.add(central.toBytes());
    offset += l.length;
  }
  final cd = BytesBuilder();
  for (final c in centrals) {
    cd.add(c);
  }
  final cdBytes = cd.toBytes();
  final out = BytesBuilder();
  for (final l in locals) {
    out.add(l);
  }
  out.add(cdBytes);
  out
    ..add([0x50, 0x4b, 0x05, 0x06])
    ..add([0, 0, 0, 0])
    ..add(_le16(entries.length))
    ..add(_le16(entries.length))
    ..add(_le32(cdBytes.length))
    ..add(_le32(offset))
    ..add([0, 0]);
  return out.toBytes();
}

List<int> _le16(int v) => [v & 0xff, (v >> 8) & 0xff];
List<int> _le32(int v) =>
    [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff];

const csvFixture = '\uFEFF日期,区域,金额,数量\r\n'
    '2026-01-01,华东,100.5,2\r\n'
    '2026-01-02,华东,200,3\r\n'
    '2026-01-03,华南,,1\r\n'
    '2026-01-04,华南,50.5,4\r\n'
    '"2026-01-05","华北, 北京",300,5\r\n';

void main() {
  group('CSV 解析', () {
    test('① 去 BOM、认 CRLF、引号内逗号不拆列', () {
      final t = TableData.parseDelimited(csvFixture);
      expect(t.columns, ['日期', '区域', '金额', '数量']);
      expect(t.rowCount, 5);
      expect(t.rows[4][0], '2026-01-05');
      expect(t.rows[4][1], '华北, 北京', reason: '引号内的逗号不能被当成列分隔');
      expect(t.rows[2][2], '', reason: '空单元格要保留成空串，不能塌列');
    });

    test('② 数据行比表头宽 ⇒ 补出 col_N，不丢数据', () {
      final t = TableData.parseDelimited('a,b\n1,2,3\n');
      expect(t.columns, ['a', 'b', 'col_3']);
      expect(t.rows.single, ['1', '2', '3']);
    });

    test('③ 末行空行不算数据行', () {
      final t = TableData.parseDelimited('a,b\n1,2\n\n');
      expect(t.rowCount, 1);
    });

    test('④ 非法 UTF-8 明确失败（不产出乱码数字）', () {
      final bad = Uint8List.fromList([0x61, 0x2c, 0x62, 0x0a, 0xff, 0xfe, 0x0a]);
      expect(
        () => parseTableFile(bad, 'x.csv'),
        throwsA(isA<TableParseError>().having(
            (e) => e.message, 'message', contains('UTF-8'))),
      );
    });
  });

  group('数字识别（不猜）', () {
    test('⑤ 千分位、NaN、Infinity 都不当数字', () {
      expect(parseTableNumber('1,234'), isNull);
      expect(parseTableNumber('NaN'), isNull);
      expect(parseTableNumber('Infinity'), isNull);
      expect(parseTableNumber(' 12.5 '), 12.5);
      expect(parseTableNumber('1e3'), 1000);
    });
  });

  group('确定性统计（已知答案）', () {
    final t = TableData.parseDelimited(csvFixture);

    test('⑥ describe：金额列 4 个数字、缺失 1、sum/mean 可核对', () {
      final s = summarizeTable(t).firstWhere((c) => c.name == '金额');
      expect(s.total, 5);
      expect(s.nonEmpty, 4);
      expect(s.missing, 1);
      expect(s.numericCount, 4);
      expect(s.isNumeric, isTrue);
      expect(s.sum, closeTo(651.0, 1e-9));
      expect(s.mean, closeTo(162.75, 1e-9));
      expect(s.min, 50.5);
      expect(s.max, 300);
      expect(s.distinctCount, 4);
    });

    test('⑦ 日期列判为非数值（不把 2026-01-01 当数字）', () {
      final s = summarizeTable(t).firstWhere((c) => c.name == '日期');
      expect(s.isNumeric, isFalse);
      expect(s.numericCount, 0);
    });

    test('⑧ aggregate：sum/count/missing/distinct 与已知答案一致', () {
      expect(aggregateTable(t, column: '金额', op: 'sum').value, closeTo(651, 1e-9));
      expect(aggregateTable(t, column: '金额', op: 'count').value, 4);
      expect(aggregateTable(t, column: '金额', op: 'missing').value, 1);
      expect(aggregateTable(t, column: '金额', op: 'distinct').value, 4);
      expect(
        aggregateTable(t, column: '金额', op: 'distinct').distinctValues,
        containsAll(<String>['100.5', '200', '50.5', '300']),
      );
    });

    test('⑨ 非数值列求 sum ⇒ 明确失败，不返回 0', () {
      expect(
        () => aggregateTable(t, column: '区域', op: 'sum'),
        throwsA(isA<TableParseError>().having(
            (e) => e.message, 'message', contains('没有可用的数字'))),
      );
    });

    test('⑩ group_by：华东 300.5 / 华北 300 / 华南 50.5，降序', () {
      final rows = groupTable(
        t,
        groupColumn: '区域',
        valueColumn: '金额',
        op: 'sum',
      );
      expect(rows.map((r) => r.key).toList(), ['华东', '华北, 北京', '华南']);
      expect(rows[0].value, closeTo(300.5, 1e-9));
      expect(rows[1].value, closeTo(300, 1e-9));
      expect(rows[2].value, closeTo(50.5, 1e-9));
    });

    test('⑪ sort 数值降序：空值排最后', () {
      final sorted = sortTable(t, column: '金额', desc: true);
      expect(sorted.rows.map((r) => r[2]).toList(),
          ['300', '200', '100.5', '50.5', '']);
    });

    test('⑫ top 取前 2 行且不改原表', () {
      final top = sortTable(t, column: '金额', desc: true, limit: 2);
      expect(top.rowCount, 2);
      expect(t.rowCount, 5);
    });

    test('⑬ 列名不存在 ⇒ 明确报错并列出已有列', () {
      expect(
        () => aggregateTable(t, column: '不存在的列', op: 'sum'),
        throwsA(isA<TableParseError>().having(
            (e) => e.message, 'message', contains('现有列'))),
      );
    });
  });

  group('XLSX 稀疏单元格按引用对齐', () {
    test('⑭ B 列缺失也不会让金额错位到第 2 列', () {
      final sheet = '<worksheet><sheetData>'
          '<row r="1">'
          '<c r="A1" t="inlineStr"><is><t>区域</t></is></c>'
          '<c r="C1" t="inlineStr"><is><t>金额</t></is></c>'
          '</row>'
          '<row r="2">'
          '<c r="A2" t="inlineStr"><is><t>华东</t></is></c>'
          '<c r="C2"><v>100</v></c>'
          '</row>'
          '<row r="3">'
          '<c r="A3" t="inlineStr"><is><t>华南</t></is></c>'
          '<c r="C3"><v>50</v></c>'
          '</row>'
          '</sheetData></worksheet>';
      final bytes = buildZipStore({'xl/worksheets/sheet1.xml': sheet});
      final t = TableData.parseXlsx(bytes);
      expect(t.columns, ['区域', 'col_2', '金额']);
      expect(t.rows[0][2], '100');
      expect(t.rows[1][2], '50');
      expect(aggregateTable(t, column: '金额', op: 'sum').value, 150);
    });
  });

  group('交叉表 pivot（2026-11-17）', () {
    const csv = '区域,月份,金额\n'
        '华东,1月,100\n'
        '华东,2月,200\n'
        '华南,1月,50\n'
        '华北,2月,300\n';
    final t = TableData.parseDelimited(csv);

    test('⑮ 行×列聚合 + 行合计 + 总计（已知答案）', () {
      final p = pivotTable(
        t,
        rowColumn: '区域',
        colColumn: '月份',
        valueColumn: '金额',
        op: 'sum',
      );
      expect(p.colKeys, ['1月', '2月']);
      expect(p.rowKeys, ['华东', '华北', '华南']);
      expect(p.cells[0], [100, 200]);
      expect(p.rowTotals[0], 300);
      expect(p.cells[2], [50, null], reason: '华南没有 2 月数据 ⇒ null（不是 0）');
      expect(p.grandTotal, 650);
    });

    test('⑯ 无数据组合渲染为 null，不与真实 0 混淆', () {
      final p = pivotTable(
        t,
        rowColumn: '区域',
        colColumn: '月份',
        valueColumn: '金额',
        op: 'sum',
      );
      expect(p.cells[1][0], isNull);
      expect(p.cells[1][1], 300);
    });

    test('⑰ count 聚合按非空行数；topN 截断按合计降序', () {
      final p = pivotTable(
        t,
        rowColumn: '区域',
        colColumn: '月份',
        valueColumn: '金额',
        op: 'count',
        topN: 2,
      );
      expect(p.rowKeys, hasLength(2));
      expect(p.rowKeys.first, '华东');
      expect(p.rowTotals.first, 2);
      expect(p.grandTotal, 4, reason: '总计按全部数据算，不受 topN 影响');
    });

    test('⑱ 列名不存在 ⇒ 明确报错', () {
      expect(
        () => pivotTable(
          t,
          rowColumn: '不存在的列',
          colColumn: '月份',
          valueColumn: '金额',
          op: 'sum',
        ),
        throwsA(isA<TableParseError>().having(
            (e) => e.message, 'message', contains('现有列'))),
      );
    });
  });

  group('JSON 表格（2026-11-17）', () {
    test('⑲ 对象数组 ⇒ 列取并集、缺键为空、数字原样', () {
      final t = TableData.parseJsonTable(
        '[{"区域":"华东","金额":100},{"金额":200,"区域":"华南","备注":null}]',
      );
      expect(t.columns, ['区域', '金额', '备注']);
      expect(t.rows[0], ['华东', '100', '']);
      expect(t.rows[1], ['华南', '200', '']);
      final s = summarizeTable(t).firstWhere((c) => c.name == '金额');
      expect(s.sum, 300);
    });

    test('⑳ 嵌套对象/数组 ⇒ 序列化为 JSON 文本（不猜展开）', () {
      final t = TableData.parseJsonTable('[{"meta":{"a":1},"tags":["x","y"]}]');
      expect(t.columns, ['meta', 'tags']);
      expect(t.rows.single[0], '{"a":1}');
      expect(t.rows.single[1], '["x","y"]');
    });

    test('㉑ 支持 {"rows": [...]} 包裹形状', () {
      final t = TableData.parseJsonTable('{"rows":[{"a":1},{"a":2}]}');
      expect(t.columns, ['a']);
      expect(t.rowCount, 2);
    });

    test('㉒ 非数组/空数组/混入非对象 ⇒ 明确报错', () {
      expect(() => TableData.parseJsonTable('{"a":1}'),
          throwsA(isA<TableParseError>()));
      expect(() => TableData.parseJsonTable('[]'),
          throwsA(isA<TableParseError>()));
      expect(() => TableData.parseJsonTable('[{"a":1}, 2]'),
          throwsA(isA<TableParseError>()));
      expect(() => TableData.parseJsonTable('not json'),
          throwsA(isA<TableParseError>()));
    });

    test('㉓ parseTableFile 认 .json 扩展名', () {
      final bytes = Uint8List.fromList(utf8.encode('[{"a":1},{"a":2}]'));
      final t = parseTableFile(bytes, 'data.json');
      expect(t.rowCount, 2);
      expect(aggregateTable(t, column: 'a', op: 'sum').value, 3);
    });
  });

  group('行过滤 filter（2026-11-17）', () {
    final t = TableData.parseDelimited(csvFixture);

    test('㉔ 数值比较只认数字行：金额 > 100 ⇒ 3 行', () {
      final f = filterTable(t, column: '金额', op: '>', value: '100');
      expect(f.matched, 3);
      expect(f.total, 5);
      expect(f.table.rows.map((r) => r[2]), ['100.5', '200', '300']);
    });

    test('㉕ 字符串相等 / contains', () {
      expect(filterTable(t, column: '区域', op: '=', value: '华东').matched, 2);
      expect(
        filterTable(t, column: '区域', op: 'contains', value: '华').matched,
        5,
        reason: '五个区域名都含华', 
      );
    });

    test('㉖ 非数字列做数值比较 ⇒ 0 行（不瞎猜）', () {
      final f = filterTable(t, column: '日期', op: '>', value: '2026');
      expect(f.matched, 0);
      expect(f.total, 5);
    });

    test('㉗ 非法操作符 / 列不存在 ⇒ 明确报错', () {
      expect(
        () => filterTable(t, column: '金额', op: 'regex', value: '1'),
        throwsA(isA<TableParseError>()),
      );
      expect(
        () => filterTable(t, column: '不存在', op: '=', value: 'x'),
        throwsA(isA<TableParseError>().having(
            (e) => e.message, 'message', contains('现有列'))),
      );
    });
  });
}
