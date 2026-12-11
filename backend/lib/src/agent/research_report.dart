// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **研究报告生成（1.0 RESEARCH-01，2026-11-17）** —— 把"结论 + 来源"渲染成
// 可导出的 Markdown 报告。
//
// ## 为什么值得做成工具
//
// 研究报告最容易被编造的两处：
// 1. **无来源的结论**被写成事实；
// 2. 来源链接是模型"记得差不多"的假 URL。
//
// 工具层能做的是**结构强制**：每条结论必须带 ≥1 个来源（url 非空），否则
// 直接拒绝生成；渲染时把来源编号成 [S1]、[S2]……并在文末列出来源清单。
// 这样"结论 → 来源"的对应关系是机器生成的，不靠模型自觉。
//
// ## 明确不做
//
// · **不抓取、不校验 URL 是否可达**（那是网络层的事）；这里只保证"用户/模型
//   给出的来源被如实编号引用"，报告里会写明"来源未独立验证"；
// · 不判断结论真假，只如实标注置信度（high/medium/low）与冲突。
library;

/// 生成失败（中文人话，直接进工具结果）。
class ResearchReportError implements Exception {
  const ResearchReportError(this.message);
  final String message;
  /// 返回报错原因文本。
  @override
  String toString() => message;
}

/// 一条来源。
class ResearchSource {
  const ResearchSource({required this.url, this.title, this.accessedAt, this.quote});
  final String url;
  final String? title;
  final String? accessedAt;
  final String? quote;
}

/// 一条结论：必须带来源。
class ResearchFinding {
  const ResearchFinding({
    required this.statement,
    required this.sources,
    this.confidence = 'medium',
  });
  final String statement;
  final List<ResearchSource> sources;

  /// `high` / `medium` / `low`（其它值按 `medium` 处理并如实标注原值）。
  final String confidence;
}

/// 一处冲突：同一话题下互相矛盾的说法。
class ResearchConflict {
  const ResearchConflict({
    required this.topic,
    required this.positions,
    this.unresolved = true,
  });
  final String topic;
  final List<ResearchPosition> positions;
  final bool unresolved;
}

class ResearchPosition {
  const ResearchPosition({required this.claim, required this.sources});
  final String claim;
  final List<ResearchSource> sources;
}

/// 渲染一份 Markdown 研究报告。
///
/// 校验（抛 [ResearchReportError]）：
/// · 标题/问题不能为空；
/// · 至少一条结论；
/// · **每条结论至少一个来源，且 url 非空**；
/// · 冲突里每个立场同样必须有来源。
String renderResearchReport({
  required String title,
  required String question,
  required List<ResearchFinding> findings,
  List<ResearchConflict> conflicts = const [],
  List<String> nextSteps = const [],
}) {
  if (title.trim().isEmpty) {
    throw const ResearchReportError('标题不能为空。');
  }
  if (question.trim().isEmpty) {
    throw const ResearchReportError('研究问题不能为空。');
  }
  if (findings.isEmpty) {
    throw const ResearchReportError('至少要有一条结论（findings 不能为空）。');
  }

  // 来源去重（按 URL），统一编号；同一 URL 反复引用只占一个编号。
  final index = <String, int>{};
  final ordered = <ResearchSource>[];
  int refOf(ResearchSource s) {
    final url = s.url.trim();
    final existing = index[url];
    if (existing != null) return existing;
    final n = ordered.length + 1;
    index[url] = n;
    ordered.add(s);
    return n;
  }

  final body = StringBuffer();
  body.writeln('# ${title.trim()}');
  body.writeln();
  body.writeln('> 研究问题：${question.trim()}');
  body.writeln('>');
  body.writeln('> ⚠️ 本报告由已收集的来源整理而成；**来源未独立验证**，');
  body.writeln('> 结论前的 `[S#]` 指向文末来源清单。冲突与不确定处已单独标出。');
  body.writeln();

  body.writeln('## 结论');
  body.writeln();
  for (var i = 0; i < findings.length; i++) {
    final f = findings[i];
    final statement = f.statement.trim();
    if (statement.isEmpty) {
      throw ResearchReportError('第 ${i + 1} 条结论内容为空。');
    }
    final valid = [
      for (final s in f.sources)
        if (s.url.trim().isNotEmpty) s,
    ];
    if (valid.isEmpty) {
      throw ResearchReportError(
        '第 ${i + 1} 条结论没有有效来源（url 为空）——拒绝生成无来源的结论。',
      );
    }
    final refs = [for (final s in valid) '[S${refOf(s)}]'].join('');
    final conf = switch (f.confidence.trim().toLowerCase()) {
      'high' => '高',
      'low' => '低',
      'medium' => '中',
      _ => '中（原值：${f.confidence}）',
    };
    body.writeln('${i + 1}. $statement $refs');
    body.writeln('   - 置信度：$conf');
  }
  body.writeln();

  if (conflicts.isNotEmpty) {
    body.writeln('## 冲突与分歧');
    body.writeln();
    for (final c in conflicts) {
      body.writeln('### ${c.topic.trim()}${c.unresolved ? '（未解决）' : ''}');
      for (final p in c.positions) {
        final valid = [
          for (final s in p.sources)
            if (s.url.trim().isNotEmpty) s,
        ];
        if (valid.isEmpty) {
          throw ResearchReportError(
            '冲突「${c.topic}」中的立场「${p.claim.trim()}」没有有效来源。',
          );
        }
        final refs = [for (final s in valid) '[S${refOf(s)}]'].join('');
        body.writeln('- ${p.claim.trim()} $refs');
      }
      body.writeln();
    }
  }

  if (nextSteps.isNotEmpty) {
    body.writeln('## 待确认/下一步');
    body.writeln();
    for (final s in nextSteps) {
      final t = s.trim();
      if (t.isNotEmpty) body.writeln('- $t');
    }
    body.writeln();
  }

  body.writeln('## 来源');
  body.writeln();
  for (var i = 0; i < ordered.length; i++) {
    final s = ordered[i];
    final label = (s.title ?? '').trim();
    final meta = <String>[
      if (label.isNotEmpty) label,
      if ((s.accessedAt ?? '').trim().isNotEmpty) '访问于 ${s.accessedAt!.trim()}',
    ].join(' · ');
    body.writeln('${i + 1}. [S${i + 1}] ${s.url.trim()}'
        '${meta.isEmpty ? '' : '（$meta）'}');
    final q = (s.quote ?? '').trim();
    if (q.isNotEmpty) {
      body.writeln('   > ${q.replaceAll('\n', ' ')}');
    }
  }
  body.writeln();
  return body.toString();
}