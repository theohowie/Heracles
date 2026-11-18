// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **图表产出测试（1.0 DATA-01 · 2026-11-18）**
//
// 断言分两层：
// 1. 纯逻辑（SVG 文本）：标题/标签/数值在、柱数对、不含 NaN、转义正确、边界拒绝；
// 2. 工具层：报告里插了图片引用、SVG 文件真写了、未知 chart 取值**明确报错且不写报告**。
import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

import 'support/tool_result.dart';

const _csv = '区域,金额\n华东,100\n华东,200\n华南,50\n';

class _Ws extends WorkspaceCapability {
  _Ws(this.bytes);
  final List<int> bytes;
  final Map<String, String> texts = <String, String>{};

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async =>
      CapabilitySuccess('', metadata: {'bytes': bytes});

  @override
  Future<CapabilityResult> write(String path, String content) async {
    texts[path] = content;
    return CapabilitySuccess('ok');
  }

  @override
  Future<CapabilityResult> writeBytes(String path, List<int> bytes,
      {int maxBytes = 20 * 1024 * 1024}) async {
    texts[path] = '<bytes:${bytes.length}>';
    return CapabilitySuccess('ok');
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
  group('SVG 生成', () {
    test('① 柱状图：标题/标签/数值都在，柱数与点数一致，不含 NaN', () {
      final svg = buildBarChartSvg(
        title: '区域合计',
        points: const [ChartPoint('华东', 300), ChartPoint('华南', 50)],
      );
      expect(svg, startsWith('<svg'));
      expect(svg, contains('区域合计'));
      expect(svg, contains('华东'));
      expect(svg, contains('300'));
      expect(RegExp(r'<rect ').allMatches(svg).length, greaterThanOrEqualTo(2));
      expect(svg.contains('NaN'), isFalse);
    });

    test('② 折线图：每个点一个圆 + 一条 polyline', () {
      final svg = buildLineChartSvg(
        title: '趋势',
        points: const [
          ChartPoint('1月', 10),
          ChartPoint('2月', 30),
          ChartPoint('3月', 20),
        ],
      );
      expect(RegExp(r'<circle ').allMatches(svg).length, 3);
      expect(svg, contains('<polyline'));
      expect(svg, contains('2月'));
    });

    test('③ 饼图：图例带百分比，且跳过 ≤0 的点会注明', () {
      final svg = buildPieChartSvg(
        title: '占比',
        points: const [ChartPoint('A', 75), ChartPoint('B', 25), ChartPoint('C', 0)],
      );
      expect(svg, contains('75.0%'));
      expect(svg, contains('25.0%'));
      expect(svg, contains('已跳过 1 个'));
    });

    test('④ 空点 / 点太多 / 全是 NaN ⇒ 明确报错', () {
      expect(() => buildBarChartSvg(title: 't', points: const []),
          throwsA(isA<ChartError>()));
      final many = [
        for (var i = 0; i < kChartMaxPoints + 1; i++) ChartPoint('p$i', 1),
      ];
      expect(() => buildBarChartSvg(title: 't', points: many),
          throwsA(isA<ChartError>()));
      expect(
        () => buildBarChartSvg(
            title: 't', points: const [ChartPoint('x', double.nan)]),
        throwsA(isA<ChartError>()),
      );
    });

    test('⑤ XML 特殊字符被转义（标签/标题）', () {
      final svg = buildBarChartSvg(
        title: 'A & B < C',
        points: const [ChartPoint('x & y', 1)],
      );
      expect(svg, contains('A &amp; B &lt; C'));
      expect(svg, contains('x &amp; y'));
    });
  });

  group('write_data_report + chart', () {
    Capabilities capsWith(_Ws ws) => Capabilities(workspace: ws);
    Tool toolOf(_Ws ws) =>
        buildDataTools(ToolFactory(capsWith(ws)), capsWith(ws))
            .firstWhere((t) => t.name == 'write_data_report');

    test('⑥ group_by + chart=bar ⇒ 出 SVG 文件，报告里插图片引用', () async {
      final ws = _Ws(utf8.encode(_csv));
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'out/report.md',
        'title': '区域分析',
        'table_path': 'data.csv',
        'sections': [
          {
            'kind': 'group_by',
            'group_by': '区域',
            'value_column': '金额',
            'agg': 'sum',
            'chart': 'bar',
          },
        ],
      });
      expect(textOf(r), contains('附图 1 张'));
      expect(ws.texts.keys, contains('out/report.1.bar.svg'));
      final md = ws.texts['out/report.md']!;
      expect(md, contains('![图表](report.1.bar.svg)'));
      final svg = ws.texts['out/report.1.bar.svg']!;
      expect(svg, contains('华东'));
      expect(svg, contains('300'));
    });

    test('⑦ 不认识的 chart 取值 ⇒ 明确报错，且不写报告', () async {
      final ws = _Ws(utf8.encode(_csv));
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'out/report.md',
        'title': 't',
        'table_path': 'data.csv',
        'sections': [
          {
            'kind': 'group_by',
            'group_by': '区域',
            'value_column': '金额',
            'chart': 'radar',
          },
        ],
      });
      expect(textOf(r), contains('bar / line / pie'));
      expect(ws.texts.containsKey('out/report.md'), isFalse);
    });

    test('⑧ 不要求图表时不多写任何文件', () async {
      final ws = _Ws(utf8.encode(_csv));
      await toolOf(ws).executable!(<String, dynamic>{
        'path': 'out/report.md',
        'title': 't',
        'table_path': 'data.csv',
        'sections': [
          {
            'kind': 'group_by',
            'group_by': '区域',
            'value_column': '金额',
          },
        ],
      });
      expect(ws.texts.keys.toList(), ['out/report.md']);
    });
  });
}
