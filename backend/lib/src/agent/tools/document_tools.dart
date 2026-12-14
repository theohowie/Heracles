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
import '../../rag/repo_map.dart';
import '../../tools/tool_factory.dart';
import '../batch_review.dart';
import '../document_read.dart';
import '../pptx_write.dart';
import '../document_write.dart';

/// 构建文档读取工具。
List<Tool> buildDocumentTools(ToolFactory f, Capabilities caps) {
  final ws = caps.workspace;

  return [
    f.build(
      name: 'read_document',
      description: '读工作区文档并提文本（docx/xlsx/pptx/pdf）。PDF 只提文本层、扫描件明确说明（无 OCR）；'
          '普通文本用 read_file。',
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
      description: '生成 .docx（标题/段落/列表/表格）。blocks 是结构化内容，不是 HTML/Markdown。'
          '只支持 DOCX：图片/页眉页脚/目录/复杂版式不支持（Markdown/CSV 用 write_file）。写操作。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': '相对工作区的 .docx 路径。',
          },
          'blocks': {
            'type': 'array',
            'description': '按顺序的内容块。',
            'items': {
              'type': 'object',
              'properties': {
                'type': {
                  'type': 'string',
                  'enum': ['heading', 'paragraph', 'bullets', 'table', 'image'],
                },
                'text': {'type': 'string', 'description': '文本。'},
                'level': {'type': 'integer', 'description': 'heading 级别 1-3。'},
                'path': {
                  'type': 'string',
                  'description': 'image 块的相对工作区图片路径（PNG/JPG）。',
                },
                'caption': {'type': 'string', 'description': 'image 块的可选图注。'},
                'width_cm': {'type': 'number', 'description': '图片宽度（厘米，默认 14）。'},
                'height_cm': {'type': 'number', 'description': '图片高度（厘米，默认 8.5）。'},
                'items': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description': '条目。',
                },
                'header': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description': '表头。',
                },
                'rows': {
                  'type': 'array',
                  'items': {
                    'type': 'array',
                    'items': {'type': 'string'},
                  },
                  'description': '数据行。',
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
            case 'image':
              final imgPath = (m['path'] as String?)?.trim() ?? '';
              if (imgPath.isEmpty) {
                return CapabilityFailure('第 ${i + 1} 个 block（image）缺少 path。');
              }
              final imgRes = await ws!.readBytes(
                imgPath,
                maxBytes: kDocumentMaxBytes,
              );
              if (imgRes is CapabilityFailure) return imgRes;
              final imgBytes = _bytesOf(imgRes);
              if (imgBytes == null || imgBytes.isEmpty) {
                return CapabilityFailure('图片读取为空：$imgPath');
              }
              final lower = imgPath.toLowerCase();
              final ext = (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
                  ? 'jpeg'
                  : 'png';
              blocks.add(ImageBlock(
                Uint8List.fromList(imgBytes),
                extension: ext,
                caption: m['caption'] as String?,
                widthCm: (m['width_cm'] as num?)?.toDouble() ?? 14.0,
                heightCm: (m['height_cm'] as num?)?.toDouble() ?? 8.5,
              ));
            default:
              return CapabilityFailure(
                '第 ${i + 1} 个 block 的 type 不支持：`$type`'
                '（可用 heading / paragraph / bullets / table / image）。',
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
      description: '生成 16:9 宽屏 .pptx（每页 = 标题 + 要点 + 可选演讲者备注，支持主题配色）。写操作。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': '相对工作区的 .pptx 路径（父目录会自动创建）。',
          },
          'theme': {
            'type': 'string',
            'enum': ['minimalLight', 'midnightDark', 'academicBlue'],
            'description': '配色主题（默认 minimalLight）。',
          },
          'slides': {
            'type': 'array',
            'description': '幻灯片（≥1 页，每页要有标题）。',
            'items': {
              'type': 'object',
              'properties': {
                'title': {'type': 'string', 'description': '本页标题。'},
                'notes': {'type': 'string', 'description': '本页演讲者备注（可选）。'},
                'bullets': {
                  'type': 'array',
                  'description': '本页要点。',
                  'items': {
                    'type': 'object',
                    'properties': {
                      'text': {'type': 'string', 'description': '要点文字。'},
                      'level': {
                        'type': 'integer',
                        'description': '缩进层级 0-4。',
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
            notes: m['notes'] as String?,
          ));
        }

        final rawTheme = (args['theme'] as String?)?.trim() ?? '';
        final theme = switch (rawTheme) {
          'midnightDark' => PptxTheme.midnightDark,
          'academicBlue' => PptxTheme.academicBlue,
          _ => PptxTheme.minimalLight,
        };

        final List<int> bytes;
        try {
          bytes = buildPptx(slides, theme: theme);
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

    // ---------------------------------------------------------------- #17 批量审阅
    f.build(
      name: 'batch_review_folder',
      description: '批量扫描工作区某目录下的作业/文档（md/txt/docx/pdf/代码），按评分标准 Rubric 逐份抽取统计并可选导出 .xlsx/.csv 汇总表，避免上下文爆炸。',
      parameters: {
        'type': 'object',
        'properties': {
          'folder': {
            'type': 'string',
            'description': '相对工作区的目录路径（空字符串表示工作区根目录）。',
          },
          'rubric': {
            'type': 'array',
            'description': '可选评分标准维度数组。',
            'items': {
              'type': 'object',
              'properties': {
                'name': {'type': 'string', 'description': '维度名称。'},
                'keywords': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description': '命中关键词列表（任一命中即得分）。',
                },
                'max_score': {
                  'type': 'integer',
                  'description': '该维度满分（默认 10）。',
                },
              },
              'required': ['name'],
            },
          },
          'output_path': {
            'type': 'string',
            'description': '可选汇总表输出路径（.xlsx 或 .csv）。',
          },
          'max_files': {
            'type': 'integer',
            'description': '最多处理文件数（默认 50，上限 100）。',
          },
        },
        'required': ['folder'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，无法批量审阅',
      run: (args) async {
        final folder = ((args['folder'] as String?) ?? '').trim();
        final maxFiles = ((args['max_files'] as num?)?.toInt() ?? 50).clamp(1, 100);
        final outputPath = ((args['output_path'] as String?) ?? '').trim();

        final rubric = <RubricCriterion>[];
        final rawRubric = args['rubric'];
        if (rawRubric is List) {
          for (final item in rawRubric) {
            if (item is! Map) continue;
            final m = item.cast<String, dynamic>();
            final name = ((m['name'] as String?) ?? '').trim();
            if (name.isEmpty) continue;
            final kws = m['keywords'] is List
                ? [
                    for (final k in m['keywords'] as List)
                      if (k is String && k.trim().isNotEmpty) k.trim(),
                  ]
                : const <String>[];
            rubric.add(RubricCriterion(
              name: name,
              keywords: kws,
              maxScore: ((m['max_score'] as num?)?.toInt() ?? 10).clamp(1, 100),
            ));
          }
        }

        final listed = await ws!.list(folder, recursive: true, maxEntries: 500);
        if (listed is CapabilityFailure) return listed;
        final listedText = (listed as CapabilitySuccess).data;
        final candidates = <String>[];
        const allowedExts = <String>{
          '.md', '.txt', '.docx', '.pdf', '.pptx',
          '.py', '.dart', '.java', '.kt', '.c', '.cpp', '.js', '.ts', '.json',
        };
        for (final rawLine in listedText.split('\n')) {
          var line = rawLine.trim();
          if (line.isEmpty || line.endsWith('/')) continue;
          // 兼容 "F path" / "- path" / 纯路径输出
          line = line.replaceFirst(RegExp(r'^(?:[FD\-*]\s+)'), '').trim();
          if (line.isEmpty) continue;
          final lower = line.toLowerCase();
          if (!allowedExts.any(lower.endsWith)) continue;
          final rel = (folder.isEmpty || line.startsWith('$folder/'))
              ? line
              : '$folder/$line';
          candidates.add(rel);
          if (candidates.length >= maxFiles) break;
        }

        if (candidates.isEmpty) {
          return CapabilitySuccess('目录 `$folder` 下未找到可审阅的文档或代码文件。');
        }

        final records = <BatchReviewRecord>[];
        for (final rel in candidates) {
          final fileName = rel.split('/').last;
          final lower = fileName.toLowerCase();
          String text = '';
          String status = 'ok';
          if (lower.endsWith('.docx') || lower.endsWith('.pdf') || lower.endsWith('.pptx')) {
            final res = await ws.readBytes(rel, maxBytes: kDocumentMaxBytes);
            final bytes = _bytesOf(res);
            if (bytes != null && bytes.isNotEmpty) {
              final doc = readDocument(Uint8List.fromList(bytes), fileName);
              if (doc.ok) {
                text = doc.text;
              } else {
                status = 'parse_failed';
              }
            } else {
              status = 'read_failed';
            }
          } else {
            final res = await ws.read(rel, offset: 1, limit: 600);
            if (res is CapabilitySuccess) {
              text = res.data;
            } else {
              status = 'read_failed';
            }
          }
          final rec = BatchReviewEngine.evaluateDocument(
            fileName: fileName,
            relativePath: rel,
            text: text,
            rubric: rubric,
          );
          records.add(
            status == 'ok'
                ? rec
                : BatchReviewRecord(
                    fileName: rec.fileName,
                    relativePath: rec.relativePath,
                    charCount: rec.charCount,
                    lineCount: rec.lineCount,
                    matchedCriteria: rec.matchedCriteria,
                    missingCriteria: rec.missingCriteria,
                    autoScore: rec.autoScore,
                    maxScore: rec.maxScore,
                    excerpt: rec.excerpt,
                    status: status,
                  ),
          );
        }

        var exportNote = '';
        if (outputPath.isNotEmpty) {
          final bytes = BatchReviewEngine.exportSummaryBytes(
            records,
            outputPath: outputPath,
          );
          final wrote = await ws.writeBytes(
            outputPath,
            bytes,
            maxBytes: kDocumentMaxBytes,
          );
          if (wrote is CapabilityFailure) return wrote;
          exportNote = '\n\n已导出汇总表：$outputPath（${bytes.length} 字节）。';
        }

        final md = BatchReviewEngine.renderCompactMarkdown(records);
        return CapabilitySuccess(
          '共审阅 ${records.length} 份文件：\n\n$md$exportNote',
        );
      },
    ),

    // ---------------------------------------------------------------- #23 Repo-Map 代码索引
    f.build(
      name: 'repo_map',
      description: '为中大型项目生成紧凑的全局代码符号地图（类/接口/函数/方法及行号），快速定位代码而无需盲目 grep。',
      parameters: {
        'type': 'object',
        'properties': {
          'folder': {
            'type': 'string',
            'description': '相对工作区的目录路径（留空则扫描整个工作区）。',
          },
          'max_files': {
            'type': 'integer',
            'description': '最多索引文件数（默认 80，上限 200）。',
          },
          'max_chars': {
            'type': 'integer',
            'description': '输出字符预算上限（默认 6000，上限 16000）。',
          },
        },
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，无法生成代码地图',
      run: (args) async {
        final folder = ((args['folder'] as String?) ?? '').trim();
        final maxFiles = ((args['max_files'] as num?)?.toInt() ?? 80).clamp(1, 200);
        final maxChars = ((args['max_chars'] as num?)?.toInt() ?? 6000).clamp(500, 16000);

        final listed = await ws!.list(folder, recursive: true, maxEntries: 1000);
        if (listed is CapabilityFailure) return listed;
        final listedText = (listed as CapabilitySuccess).data;

        const ignoredSegments = <String>[
          '.git/', 'node_modules/', '.dart_tool/', 'build/', '.gradle/', '__pycache__/', '.venv/',
        ];
        final codeFiles = <String>[];
        for (final rawLine in listedText.split('\n')) {
          var line = rawLine.trim();
          if (line.isEmpty || line.endsWith('/')) continue;
          line = line.replaceFirst(RegExp(r'^(?:[FD\-*]\s+)'), '').trim();
          if (line.isEmpty) continue;
          final rel = (folder.isEmpty || line.startsWith('$folder/'))
              ? line
              : '$folder/$line';
          if (ignoredSegments.any((seg) => rel.contains(seg))) continue;
          if (!RepoMapBuilder.isSupportedCodeFile(rel)) continue;
          codeFiles.add(rel);
          if (codeFiles.length >= maxFiles) break;
        }

        if (codeFiles.isEmpty) {
          return CapabilitySuccess('目录 `$folder` 下未找到支持的源码文件。');
        }

        final maps = <RepoFileMap>[];
        for (final rel in codeFiles) {
          final res = await ws.read(rel, offset: 1, limit: 400);
          if (res is! CapabilitySuccess) continue;
          final syms = RepoMapBuilder.extractSymbols(rel, res.data);
          if (syms.isNotEmpty) {
            maps.add(RepoFileMap(path: rel, symbols: syms));
          }
        }
        final rendered = RepoMapBuilder.render(maps, maxChars: maxChars);
        return CapabilitySuccess(
          'Repo-Map（已扫描 ${codeFiles.length} 个源码文件，命中 ${maps.length} 个）：\n\n$rendered',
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
