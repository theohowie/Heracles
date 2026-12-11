// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **研究报告工具（1.0 RESEARCH-01，2026-11-17）** —— `write_research_report`。
//
// 用户在手机上做资料研究时，最需要的是"结论写得出处"。本工具把
// `findings + sources` 渲染成 Markdown 报告并写入工作区：
//
// · 每条结论**必须**带 ≥1 个非空 url 的来源，否则整份拒绝生成；
// · 来源统一编号 `[S#]`，文末列出清单（含标题/访问时间/引用片段）；
// · 明确写"来源未独立验证"——不把"我抓过网页"冒充"我验证了事实"。
//
// 写文件属写操作 ⇒ 已登记 `_workspaceMutating`（manual 要批）。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';
import '../document_read.dart' show kDocumentMaxBytes;
import '../research_report.dart';

/// 构建调研报告工具集（提供 `write_research_report` 工具）。
List<Tool> buildResearchTools(ToolFactory f, Capabilities caps) {
  final ws = caps.workspace;

  return [
    f.build(
      name: 'write_research_report',
      description: '把带来源的调研结论写成 Markdown 报告：每条结论须有 ≥1 个非空 url（否则整份拒绝），'
          '统一编号、列冲突、标置信度并声明来源未独立验证。写操作。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': '相对工作区的 .md 路径。',
          },
          'title': {'type': 'string', 'description': '报告标题。'},
          'question': {'type': 'string', 'description': '本次研究要回答的问题。'},
          'findings': {
            'type': 'array',
            'description': '结论列表（每条要有 statement + 非空 sources）。',
            'items': {
              'type': 'object',
              'properties': {
                'statement': {'type': 'string'},
                'confidence': {
                  'type': 'string',
                  'enum': ['high', 'medium', 'low'],
                },
                'sources': {
                  'type': 'array',
                  'items': {
                    'type': 'object',
                    'properties': {
                      'url': {'type': 'string'},
                      'title': {'type': 'string'},
                      'accessed_at': {'type': 'string'},
                      'quote': {'type': 'string'},
                    },
                    'required': ['url'],
                  },
                },
              },
              'required': ['statement', 'sources'],
            },
          },
          'conflicts': {
            'type': 'array',
            'description': '来源之间互相矛盾的说法（可选）。',
            'items': {
              'type': 'object',
              'properties': {
                'topic': {'type': 'string'},
                'unresolved': {'type': 'boolean'},
                'positions': {
                  'type': 'array',
                  'items': {
                    'type': 'object',
                    'properties': {
                      'claim': {'type': 'string'},
                      'sources': {
                        'type': 'array',
                        'items': {
                          'type': 'object',
                          'properties': {
                            'url': {'type': 'string'},
                            'title': {'type': 'string'},
                            'accessed_at': {'type': 'string'},
                            'quote': {'type': 'string'},
                          },
                          'required': ['url'],
                        },
                      },
                    },
                    'required': ['claim', 'sources'],
                  },
                },
              },
              'required': ['topic', 'positions'],
            },
          },
          'next_steps': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '待确认事项 / 下一步建议。',
          },
        },
        'required': ['path', 'title', 'question', 'findings'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，写不了报告',
      run: (args) async {
        final path = requireString(args, 'path').trim();
        if (!path.toLowerCase().endsWith('.md')) {
          return const CapabilityFailure('只支持生成 .md 报告（其余格式请用 write_file）。');
        }
        try {
          final findings = _parseFindings(args['findings']);
          final conflicts = _parseConflicts(args['conflicts']);
          final nextSteps = <String>[
            for (final e in (args['next_steps'] is List) ? args['next_steps'] as List : const [])
              if (e is String) e,
          ];
          final text = renderResearchReport(
            title: requireString(args, 'title'),
            question: requireString(args, 'question'),
            findings: findings,
            conflicts: conflicts,
            nextSteps: nextSteps,
          );
          if (text.length > kDocumentMaxBytes) {
            return CapabilityFailure(
              '报告过大（${text.length} 字符，上限 $kDocumentMaxBytes）——请精简。',
            );
          }
          final wrote = await ws!.write(path, text);
          if (wrote is CapabilityFailure) return wrote;
          return CapabilitySuccess(
            '已生成调研报告 $path（${text.length} 字符，'
            '${findings.length} 条结论，引用去重后 ${_sourceCount(findings)} 个来源）。',
          );
        } on ResearchReportError catch (e) {
          return CapabilityFailure(e.message);
        }
      },
    ),
  ];
}

/// 解析并校验报告中的结论列表。
List<ResearchFinding> _parseFindings(Object? raw) {
  if (raw is! List || raw.isEmpty) {
    throw const ResearchReportError('findings 必须是非空数组。');
  }
  final out = <ResearchFinding>[];
  for (var i = 0; i < raw.length; i++) {
    final item = raw[i];
    if (item is! Map) {
      throw ResearchReportError('第 ${i + 1} 条结论不是对象。');
    }
    final m = item.cast<String, dynamic>();
    out.add(ResearchFinding(
      statement: (m['statement'] as String?) ?? '',
      confidence: (m['confidence'] as String?) ?? 'medium',
      sources: _parseSources(m['sources'], where: '第 ${i + 1} 条结论'),
    ));
  }
  return out;
}

/// 解析并校验来源冲突列表，缺省时返回空列表。
List<ResearchConflict> _parseConflicts(Object? raw) {
  if (raw == null) return const [];
  if (raw is! List) {
    throw const ResearchReportError('conflicts 必须是数组。');
  }
  final out = <ResearchConflict>[];
  for (var i = 0; i < raw.length; i++) {
    final item = raw[i];
    if (item is! Map) {
      throw ResearchReportError('第 ${i + 1} 处冲突不是对象。');
    }
    final m = item.cast<String, dynamic>();
    final positionsRaw = m['positions'];
    if (positionsRaw is! List || positionsRaw.isEmpty) {
      throw ResearchReportError('第 ${i + 1} 处冲突缺少 positions。');
    }
    final positions = <ResearchPosition>[];
    for (var j = 0; j < positionsRaw.length; j++) {
      final p = positionsRaw[j];
      if (p is! Map) {
        throw ResearchReportError('冲突 ${i + 1} 的第 ${j + 1} 个立场不是对象。');
      }
      final pm = p.cast<String, dynamic>();
      positions.add(ResearchPosition(
        claim: (pm['claim'] as String?) ?? '',
        sources: _parseSources(
          pm['sources'],
          where: '冲突 ${i + 1} 的第 ${j + 1} 个立场',
        ),
      ));
    }
    out.add(ResearchConflict(
      topic: (m['topic'] as String?) ?? '',
      positions: positions,
      unresolved: m['unresolved'] is bool ? m['unresolved'] as bool : true,
    ));
  }
  return out;
}

/// 解析并校验单条结论或立场的非空来源列表。
List<ResearchSource> _parseSources(Object? raw, {required String where}) {
  if (raw is! List || raw.isEmpty) {
    throw ResearchReportError('$where 缺少 sources（必须是非空数组）。');
  }
  final out = <ResearchSource>[];
  for (final s in raw) {
    if (s is! Map) {
      throw ResearchReportError('$where 的 sources 里有非对象项。');
    }
    final m = s.cast<String, dynamic>();
    out.add(ResearchSource(
      url: (m['url'] as String?) ?? '',
      title: m['title'] as String?,
      accessedAt: m['accessed_at'] as String?,
      quote: m['quote'] as String?,
    ));
  }
  return out;
}

/// 统计结论列表中去重后的有效来源 URL 数量。
int _sourceCount(List<ResearchFinding> findings) {
  final urls = <String>{};
  for (final f in findings) {
    for (final s in f.sources) {
      final u = s.url.trim();
      if (u.isNotEmpty) urls.add(u);
    }
  }
  return urls.length;
}