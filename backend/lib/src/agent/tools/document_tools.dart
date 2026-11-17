// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **文档读取工具（V0.4 T1-4，2026-11-02）** —— `read_document`。
//
// 读 docx/xlsx/pptx/pdf 的文本；解析在 `document_read.dart`（零依赖）。
//
// ## 不假装
//
// 能力缺失（宿主没实现 `readBytes`）⇒ 一调用就失败并明说；
// 格式不支持 / 解析失败 / 无文本层 ⇒ 明确原因（不返回空成功）。
library;

import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';
import '../document_read.dart';
import '../pptx_write.dart';
import '../document_write.dart';

/// 构建文档读取工具。
List<Tool> buildDocumentTools(ToolFactory f, Capabilities caps) {
  final ws = caps.workspace;

  return [
    f.build(
      name: 'read_document',
      description: '读取工作区里的**文档**并提取文本（支持 .docx / .xlsx / .pptx / .pdf）。'
          'PDF 只提文本层（扫描件没有文本层时会明确说明，不做 OCR）。'
          '二进制/普通文本文件请用 `read_file`。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': '相对工作区的文档路径（.docx/.xlsx/.pptx/.pdf）。',
          },
        },
        'required': ['path'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，读不了文档',
      run: (args) async {
        final path = requireString(args, 'path').trim();
        if (path.isEmpty) {
          return const CapabilityFailure('path 不能为空。');
        }
        final lower = path.toLowerCase();
        if (!(lower.endsWith('.docx') ||
            lower.endsWith('.xlsx') ||
            lower.endsWith('.pptx') ||
            lower.endsWith('.pdf'))) {
          return const CapabilityFailure(
            '格式不支持（只认 .docx / .xlsx / .pptx / .pdf）；'
            '普通文本/代码请用 read_file。',
          );
        }
        // 字节读取：能力层负责"不支持 ⇒ 明确失败"
        final raw = await ws!.readBytes(path, maxBytes: kDocumentMaxBytes);
        final bytes = _bytesOf(raw);
        if (bytes == null) {
          return raw is CapabilityFailure
              ? raw
              : const CapabilityFailure('读取文档字节失败（宿主未返回 bytes）');
        }
        final doc = readDocument(Uint8List.fromList(bytes), path);
        if (!doc.ok) {
          return CapabilityFailure(doc.error ?? '文档解析失败');
        }
        final buf = StringBuffer();
        buf.writeln('文档：$path');
        if (doc.pages != null) buf.writeln('页数：${doc.pages}');
        if (doc.tables != null) buf.writeln('表数：${doc.tables}');
        buf.writeln('---');
        buf.write(doc.text);
        return CapabilitySuccess(buf.toString());
      },
    ),
    // ---------------------------------------------------------------- 写文档
    f.build(
      name: 'write_document',
      description: '生成 **.docx** 文档并写入工作区（标题/段落/列表/表格）。'
          '内容是结构化 blocks，不是 HTML/Markdown。只支持 DOCX：'
          '不支持图片、页眉页脚、目录与复杂版式；Markdown/CSV 请用 write_file。'
          '这是写操作，会经过审批。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': '相对工作区的 .docx 路径（父目录会自动创建）。',
          },
          'blocks': {
            'type': 'array',
            'description': '按顺序排列的内容块。',
            'items': {
              'type': 'object',
              'properties': {
                'type': {
                  'type': 'string',
                  'enum': ['heading', 'paragraph', 'bullets', 'table'],
                },
                'text': {'type': 'string', 'description': 'heading/paragraph 的文本。'},
                'level': {'type': 'integer', 'description': 'heading 级别 1-3。'},
                'items': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description': 'bullets 的条目。',
                },
                'header': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description': 'table 的表头。',
                },
                'rows': {
                  'type': 'array',
                  'items': {
                    'type': 'array',
                    'items': {'type': 'string'},
                  },
                  'description': 'table 的数据行。',
                },
              },
              'required': ['type'],
            },
          },
        },
        'required': ['path', 'blocks'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，写不了文档',
      run: (args) async {
        final path = requireString(args, 'path').trim();
        if (!path.toLowerCase().endsWith('.docx')) {
          return const CapabilityFailure(
            '只支持生成 .docx；Markdown/CSV 等文本请用 write_file。',
          );
        }
        final rawBlocks = args['blocks'];
        if (rawBlocks is! List || rawBlocks.isEmpty) {
          return const CapabilityFailure('blocks 必须是非空数组。');
        }
        final blocks = <DocBlock>[];
        for (var i = 0; i < rawBlocks.length; i++) {
          final raw = rawBlocks[i];
          if (raw is! Map) {
            return CapabilityFailure('第 ${i + 1} 个 block 不是对象。');
          }
          final m = raw.cast<String, dynamic>();
          final type = (m['type'] as String?)?.trim().toLowerCase() ?? '';
          switch (type) {
            case 'heading':
              blocks.add(HeadingBlock(
                (m['level'] as num?)?.toInt() ?? 1,
                (m['text'] as String?) ?? '',
              ));
            case 'paragraph':
              blocks.add(ParagraphBlock((m['text'] as String?) ?? ''));
            case 'bullets':
              final items = m['items'];
              if (items is! List) {
                return CapabilityFailure(
                  '第 ${i + 1} 个 block（bullets）缺少 items 数组。',
                );
              }
              blocks.add(BulletsBlock([
                for (final e in items)
                  if (e is String) e,
              ]));
            case 'table':
              final header = m['header'];
              final rows = m['rows'];
              blocks.add(TableBlock(
                header is List
                    ? [for (final e in header) if (e is String) e]
                    : const [],
                rows is List
                    ? [
                        for (final r in rows)
                          if (r is List)
                            [for (final e in r) if (e is String) e],
                      ]
                    : const [],
              ));
            default:
              return CapabilityFailure(
                '第 ${i + 1} 个 block 的 type 不支持：`$type`'
                '（可用 heading / paragraph / bullets / table）。',
              );
          }
        }

        final List<int> bytes;
        try {
          bytes = buildDocx(blocks);
        } on DocWriteError catch (e) {
          return CapabilityFailure(e.message);
        }
        if (bytes.length > kDocumentMaxBytes) {
          return CapabilityFailure(
            '生成内容过大（${bytes.length} 字节，上限 $kDocumentMaxBytes）——请拆分。',
          );
        }
        final wrote =
            await ws!.writeBytes(path, bytes, maxBytes: kDocumentMaxBytes);
        if (wrote is CapabilityFailure) return wrote;
        return CapabilitySuccess('已生成 $path（${bytes.length} 字节，DOCX）。');
      },
    ),

    // ---------------------------------------------------------------- 写演示
    f.build(
      name: 'write_pptx',
      description: '生成 **.pptx** 演示文稿（每页 = 标题 + 要点列表），写入工作区。'
          '只支持纯文字页（标题/项目符号）：不做图片、图表、主题模板、动画与备注页；'
          '需要图文混排请如实告诉用户当前不支持。这是写操作，会经过审批。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': '相对工作区的 .pptx 路径（父目录会自动创建）。',
          },
          'slides': {
            'type': 'array',
            'description': '按顺序排列的幻灯片（至少 1 页，每页必须有标题）。',
            'items': {
              'type': 'object',
              'properties': {
                'title': {'type': 'string', 'description': '本页标题。'},
                'bullets': {
                  'type': 'array',
                  'description': '本页要点；字符串即一级要点。',
                  'items': {
                    'type': 'object',
                    'properties': {
                      'text': {'type': 'string', 'description': '要点文字。'},
                      'level': {
                        'type': 'integer',
                        'description': '缩进层级 0-4（0 = 一级要点）。',
                      },
                    },
                    'required': ['text'],
                  },
                },
              },
              'required': ['title'],
            },
          },
        },
        'required': ['path', 'slides'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，写不了演示文稿',
      run: (args) async {
        final path = requireString(args, 'path').trim();
        if (!path.toLowerCase().endsWith('.pptx')) {
          return const CapabilityFailure('只支持生成 .pptx。');
        }
        final rawSlides = args['slides'];
        if (rawSlides is! List || rawSlides.isEmpty) {
          return const CapabilityFailure('slides 必须是非空数组（至少 1 页）。');
        }
        final slides = <SlideSpec>[];
        for (var i = 0; i < rawSlides.length; i++) {
          final raw = rawSlides[i];
          if (raw is! Map) {
            return CapabilityFailure('第 ${i + 1} 页不是对象。');
          }
          final m = raw.cast<String, dynamic>();
          final bullets = <SlideBullet>[];
          final rawBullets = m['bullets'];
          if (rawBullets is List) {
            for (final b in rawBullets) {
              if (b is String) {
                if (b.trim().isEmpty) continue;
                bullets.add(SlideBullet(b));
              } else if (b is Map) {
                final bm = b.cast<String, dynamic>();
                final text = (bm['text'] as String?) ?? '';
                if (text.trim().isEmpty) continue;
                bullets.add(SlideBullet(
                  text,
                  level: (bm['level'] as num?)?.toInt() ?? 0,
                ));
              }
            }
          }
          slides.add(SlideSpec(
            title: (m['title'] as String?) ?? '',
            bullets: bullets,
          ));
        }

        final List<int> bytes;
        try {
          bytes = buildPptx(slides);
        } on PptxWriteError catch (e) {
          return CapabilityFailure(e.message);
        }
        if (bytes.length > kDocumentMaxBytes) {
          return CapabilityFailure(
            '生成内容过大（${bytes.length} 字节，上限 $kDocumentMaxBytes）——请拆分。',
          );
        }
        final wrote =
            await ws!.writeBytes(path, bytes, maxBytes: kDocumentMaxBytes);
        if (wrote is CapabilityFailure) return wrote;
        return CapabilitySuccess(
          '已生成 $path（${slides.length} 页，${bytes.length} 字节，PPTX）。',
        );
      },
    ),
  ];
}

/// 从能力结果里取 bytes（约定放在 metadata['bytes']）。
List<int>? _bytesOf(CapabilityResult r) {
  if (r is! CapabilitySuccess) return null;
  final meta = r.metadata;
  final raw = meta?['bytes'];
  if (raw is List) {
    return [for (final b in raw) if (b is int) b];
  }
  return null;
}
