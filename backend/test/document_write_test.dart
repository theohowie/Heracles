// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **DOCX 生成测试（1.0 DOC-01）**
//
// 核心闭环：生成字节 → 用**自己的 reader** 回读 → 文本一致。
// 这比"字节非空"强：证明产物是可解析的 zip + OOXML，而不是任意二进制。
import 'dart:convert';
import 'dart:typed_data';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';
import 'support/tool_result.dart';

class _Ws extends WorkspaceCapability {
  List<int> lastBytes = const [];
  String? lastPath;

  @override
  Future<CapabilityResult> writeBytes(String path, List<int> bytes,
      {int maxBytes = 20 * 1024 * 1024}) async {
    lastPath = path;
    lastBytes = bytes;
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

const _content = [
  HeadingBlock(1, '季度销售报告'),
  ParagraphBlock('本季度整体增长 12%，主要来自华东区域。'),
  BulletsBlock(['华东 300 万元', '华南 50 万元']),
  TableBlock(
    ['区域', '金额'],
    [
      ['华东', '300'],
      ['华南', '50'],
    ],
  ),
];

void main() {
  group('DOCX 生成 → 回读闭环', () {
    test('① 标题/段落/列表/表格都能被 reader 读回', () {
      final bytes = buildDocx(_content);
      expect(bytes.length, greaterThan(500));
      final doc = readDocument(bytes, 'r.docx');
      expect(doc.ok, isTrue, reason: doc.error ?? '');
      expect(doc.text, contains('季度销售报告'));
      expect(doc.text, contains('本季度整体增长 12%'));
      expect(doc.text, contains('华东 300 万元'));
      expect(doc.text, contains('华南'));
      expect(doc.text, contains('300'));
    });

    test('② 必需 OOXML 部件齐全（zip 结构真实）', () {
      final entries = unzipEntries(buildDocx(_content));
      expect(entries, isNotNull);
      expect(entries!.keys, containsAll(<String>[
        '[Content_Types].xml',
        '_rels/.rels',
        'word/document.xml',
        'word/styles.xml',
        'word/_rels/document.xml.rels',
      ]));
    });

    test('③ XML 特殊字符被转义且回读还原', () {
      final bytes = buildDocx([
        const ParagraphBlock('A & B < C > D "q" \'s\''),
      ]);
      final rawXml = utf8.decode(bytes, allowMalformed: true);
      expect(rawXml, contains('&amp;'));
      expect(rawXml, contains('&lt;'));
      final doc = readDocument(bytes, 'e.docx');
      expect(doc.ok, isTrue);
      expect(doc.text, contains('A & B < C > D "q" \'s\''));
    });

    test('④ 空 blocks / 全空内容 ⇒ 明确失败（不生成空壳）', () {
      expect(() => buildDocx(const []), throwsA(isA<DocWriteError>()));
      expect(
        () => buildDocx(const [ParagraphBlock('   '), BulletsBlock([''])]),
        throwsA(isA<DocWriteError>()),
      );
    });
  });

  group('write_document 工具', () {
    Capabilities capsWith(_Ws ws) => Capabilities(workspace: ws);

    test('⑤ 生成 .docx 并写入工作区（字节可回读）', () async {
      final ws = _Ws();
      final tool = buildDocumentTools(ToolFactory(capsWith(ws)), capsWith(ws))
          .firstWhere((t) => t.name == 'write_document');
      final r = await tool.executable!(<String, dynamic>{
        'path': 'reports/q1.docx',
        'blocks': [
          {'type': 'heading', 'level': 2, 'text': '小结'},
          {'type': 'paragraph', 'text': '共 350 万。'},
          {
            'type': 'table',
            'header': ['区域', '金额'],
            'rows': [
              ['华东', '300'],
              ['华南', '50'],
            ],
          },
        ],
      });

      expect(textOf(r), contains('已生成'));
      expect(ws.lastPath, 'reports/q1.docx');
      final bytes = Uint8List.fromList(ws.lastBytes);
      final doc = readDocument(bytes, 'q1.docx');
      expect(doc.ok, isTrue);
      expect(doc.text, contains('小结'));
      expect(doc.text, contains('350'));
    });

    test('⑥ 非 .docx 路径 ⇒ 明确拒绝并指路 write_file', () async {
      final ws = _Ws();
      final tool = buildDocumentTools(ToolFactory(capsWith(ws)), capsWith(ws))
          .firstWhere((t) => t.name == 'write_document');
      final r = await tool.executable!(<String, dynamic>{
        'path': 'a.md',
        'blocks': [
          {'type': 'paragraph', 'text': 'x'},
        ],
      });
      expect(textOf(r), contains('.docx'));
      expect(textOf(r), contains('write_file'));
      expect(ws.lastPath, isNull);
    });

    test('⑦ 未知 block 类型 ⇒ 明确报错（不静默丢弃）', () async {
      final ws = _Ws();
      final tool = buildDocumentTools(ToolFactory(capsWith(ws)), capsWith(ws))
          .firstWhere((t) => t.name == 'write_document');
      final r = await tool.executable!(<String, dynamic>{
        'path': 'a.docx',
        'blocks': [
          {'type': 'video', 'url': 'x'},
        ],
      });
      expect(textOf(r), contains('不支持'));
      expect(ws.lastPath, isNull);
    });

    test('⑦b #11 ImageBlock 内嵌图片进 word/media/ 并建立关系', () {
      final pngStub = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final bytes = buildDocx([
        const HeadingBlock(1, '实验报告'),
        ImageBlock(pngStub, caption: '图1 实验结果'),
      ]);
      expect(String.fromCharCodes(bytes), contains('word/media/image1.png'));
      final entries = unzipEntries(bytes)!;
      expect(entries['[Content_Types].xml'], contains('Extension="png"'));
      expect(entries['word/_rels/document.xml.rels'], contains('media/image1.png'));
      expect(entries['word/document.xml'], contains('r:embed="rId2"'));
    });
  });

  test('⑧ write_document 真的接进了 Agent 工具清单（防装配漏接）', () {
    final agent = HeraclesAgent(
      config: const BackendConfig(
        apiKey: 'test-not-used',
        modelName: 'test-model',
        baseUrl: 'http://127.0.0.1:1',
      ),
      capabilities: const Capabilities(),
    );
    final names = [for (final t in agent.toolsForTest()) t.name];
    expect(names, contains('write_document'));
    expect(names, contains('read_document'));
  });
}