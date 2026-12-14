// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **PPTX 生成测试（1.0 DOC-01）**
//
// 闭环：生成字节 → 用**自己的 reader**（readDocument，`_readPptx`）回读 → 文本一致。
// 这比"字节非空"强：证明产物是结构完整、可解析的 OOXML 包，而不是随便拼的 zip。
import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

import 'support/tool_result.dart';

class _Ws extends WorkspaceCapability {
  List<int>? written;
  String? path;

  @override
  Future<CapabilityResult> writeBytes(String path, List<int> bytes,
      {int maxBytes = 20 * 1024 * 1024}) async {
    this.path = path;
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
  const deck = [
    SlideSpec(title: '季度经营分析', bullets: [
      SlideBullet('华东 300 万，同比 +12%'),
      SlideBullet('华南 50 万，同比 -3%'),
    ]),
    SlideSpec(title: '下一步', bullets: [
      SlideBullet('补华南渠道', level: 0),
      SlideBullet('9 月前完成试点', level: 1),
    ]),
  ];

  group('PPTX 生成 → 回读闭环', () {
    test('① 两页的标题与要点都能被 reader 读回，且按页编号', () {
      final bytes = buildPptx(deck);
      expect(bytes.length, greaterThan(1000));
      final doc = readDocument(bytes, 'd.pptx');
      expect(doc.ok, isTrue, reason: doc.error ?? '');
      expect(doc.text, contains('=== 第 1 页 ==='));
      expect(doc.text, contains('=== 第 2 页 ==='));
      expect(doc.text, contains('季度经营分析'));
      expect(doc.text, contains('华东 300 万，同比 +12%'));
      expect(doc.text, contains('下一步'));
      expect(doc.text, contains('9 月前完成试点'));
    });

    test('② 必需 OOXML 部件齐全（presentation / master / layout / slides）', () {
      final entries = unzipEntries(buildPptx(deck));
      expect(entries, isNotNull);
      expect(entries!.keys, containsAll(<String>[
        '[Content_Types].xml',
        '_rels/.rels',
        'ppt/presentation.xml',
        'ppt/_rels/presentation.xml.rels',
        'ppt/slideMasters/slideMaster1.xml',
        'ppt/slideLayouts/slideLayout1.xml',
        'ppt/slides/slide1.xml',
        'ppt/slides/slide2.xml',
        'ppt/slides/_rels/slide1.xml.rels',
      ]));
    });

    test('③ XML 特殊字符被转义且回读还原', () {
      final bytes = buildPptx(const [
        SlideSpec(title: 'A & B < C', bullets: [
          SlideBullet('价差 > 5% 且 "达标"'),
        ]),
      ]);
      final raw = entriesText(bytes);
      expect(raw, contains('&amp;'));
      expect(raw, contains('&lt;'));
      final doc = readDocument(bytes, 'e.pptx');
      expect(doc.ok, isTrue);
      expect(doc.text, contains('A & B < C'));
      expect(doc.text, contains('价差 > 5% 且 "达标"'));
    });

    test('④ 空 slides / 无标题 ⇒ 明确失败，不生成空壳', () {
      expect(() => buildPptx(const []), throwsA(isA<PptxWriteError>()));
      expect(
        () => buildPptx(const [SlideSpec(title: '   ')]),
        throwsA(isA<PptxWriteError>()),
      );
    });

    test('⑤ 空要点页仍能生成（明确写"本页无要点"而不是空白页）', () {
      final doc = readDocument(
        buildPptx(const [SlideSpec(title: '只有标题')]),
        'x.pptx',
      );
      expect(doc.ok, isTrue);
      expect(doc.text, contains('只有标题'));
      expect(doc.text, contains('本页无要点'));
    });

    test('⑤b #11 16:9 画布 + 主题色 + 演讲者备注 notesSlide', () {
      final bytes = buildPptx(
        const [
          SlideSpec(
            title: '课题答辩',
            bullets: [SlideBullet('实验结论')],
            notes: '这里放慢语速解释对照实验。',
          ),
        ],
        theme: PptxTheme.midnightDark,
      );
      final entries = unzipEntries(bytes)!;
      expect(entries['ppt/presentation.xml'], contains('cx="12192000"'));
      expect(entries['ppt/presentation.xml'], contains('cy="6858000"'));
      expect(entries['ppt/slides/slide1.xml'], contains('0F172A'));
      expect(entries['ppt/notesSlides/notesSlide1.xml'], contains('这里放慢语速'));
      expect(entries['ppt/slides/_rels/slide1.xml.rels'], contains('notesSlide1.xml'));
      expect(entries['[Content_Types].xml'], contains('/ppt/notesSlides/notesSlide1.xml'));
    });
  });

  group('write_pptx 工具', () {
    Capabilities capsWith(_Ws ws) => Capabilities(workspace: ws);
    Tool toolOf(_Ws ws) => buildDocumentTools(ToolFactory(capsWith(ws)), capsWith(ws))
        .firstWhere((t) => t.name == 'write_pptx');

    test('⑥ 端到端：落盘 .pptx，回读文本一致', () async {
      final ws = _Ws();
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'out/汇报.pptx',
        'slides': [
          {
            'title': '季度经营分析',
            'bullets': [
              {'text': '华东 300 万'},
            ],
          },
          {
            'title': '下一步',
            'bullets': ['补华南渠道'],
          },
        ],
      });
      expect(textOf(r), contains('已生成'));
      expect(ws.path, 'out/汇报.pptx');
      final doc = readDocument(Uint8List.fromList(ws.written!), 'x.pptx');
      expect(doc.ok, isTrue);
      expect(doc.text, contains('季度经营分析'));
      expect(doc.text, contains('补华南渠道'));
    });

    test('⑦ 扩展名不是 .pptx ⇒ 明确拒绝，不写文件', () async {
      final ws = _Ws();
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'x.docx',
        'slides': [
          {'title': 't'},
        ],
      });
      expect(textOf(r), contains('只支持生成 .pptx'));
      expect(ws.written, isNull);
    });

    test('⑧ 页面没标题 ⇒ 明确失败（不生成打不开的包）', () async {
      final ws = _Ws();
      final r = await toolOf(ws).executable!(<String, dynamic>{
        'path': 'x.pptx',
        'slides': [
          {'title': ''},
        ],
      });
      expect(textOf(r), contains('没有标题'));
      expect(ws.written, isNull);
    });

    test('⑨ 工具已装配进 Agent（防漏接）', () {
      final agent = HeraclesAgent(
        config: const BackendConfig(
          apiKey: 'test-not-used',
          modelName: 'm',
          baseUrl: 'http://127.0.0.1:1',
        ),
        capabilities: const Capabilities(),
      );
      final names = [for (final t in agent.toolsForTest()) t.name];
      expect(names, contains('write_pptx'));
      expect(names, contains('write_document'));
    });
  });
}

/// 把 zip 里所有文本条目拼起来（用来断言转义后的原始 XML）。
String entriesText(Uint8List bytes) {
  final entries = unzipEntries(bytes) ?? const <String, String>{};
  return entries.values.join('\n');
}
