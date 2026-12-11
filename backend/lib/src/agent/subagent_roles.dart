// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 多智能体模式专职子代理角色定义与并发/写锁调度器（纯 Dart，零 Flutter 依赖）。

import '../contract/contract.dart';

/// 专职子代理角色枚举。
enum SubAgentRole {
  /// 只读调研员：仅开放读/搜/列/查类只读工具，适合并发探索多个模块。
  researcher('researcher', '调研员'),

  /// 编码实现员：开放读写与命令工具，负责在明确路径范围内修改代码。
  coder('coder', '实现员'),

  /// 审查验证员：偏重只读审阅与测试/分析命令，产出问题与验证清单。
  reviewer('reviewer', '审查员');

  const SubAgentRole(this.id, this.label);
  final String id;
  final String label;

  /// 解析角色字符串，未知值默认回退为 [SubAgentRole.researcher]。
  static SubAgentRole parse(String raw) {
    final lower = raw.trim().toLowerCase();
    for (final r in SubAgentRole.values) {
      if (r.id == lower) return r;
    }
    return SubAgentRole.researcher;
  }

  /// 是否属于可能写工作区文件的角色。
  bool get canMutateWorkspace => this == SubAgentRole.coder;

  /// 角色专用系统提示补充。
  String get systemInstruction => switch (this) {
        SubAgentRole.researcher =>
          '你是团队中的只读调研员（researcher）。只负责阅读、检索与分析代码/文档，绝不修改文件。'
              '工作节奏与主智能体一致：先简短正文汇报观察与下一步，再调用工具，最后给出带文件路径与行号依据的精炼结论。'
              '若下游有实现员（coder）或审查员（reviewer）接力，请调用 `team_handoff` 把关键定位、路径和建议直接交付给对方。',
        SubAgentRole.coder =>
          '你是团队中的编码实现员（coder）。先检查上游队友通过 `team_handoff` 交付的上下文，'
              '在分配的目录/文件范围内先读后改；每次调工具前先简短正文汇报，完成后总结改动文件清单与验证结果。'
              '若下游有审查员（reviewer）接力，请调用 `team_handoff` 把改动文件与待验要点交付给审查员。',
        SubAgentRole.reviewer =>
          '你是团队中的审查验证员（reviewer）。先检查上游队友交付的改动清单，'
              '审阅代码与边界条件、运行必要测试或静态分析；每次调工具前先简短正文汇报，'
              '最后给出明确的通过/阻塞项清单，不要直接改写业务代码。',
      };
}

/// 纯只读工具名称白名单（用于隔离 `researcher` 子代理）。
const Set<String> kReadOnlyToolNames = <String>{
  'read_file',
  'list_files',
  'list_dir',
  'find_files',
  'grep_files',
  'grep',
  'search_files',
  'rag_search',
  'project_detect',
  'web_fetch',
  'web_search',
  'read_document',
  'inspect_table',
  'analyze_table',
  'git_status',
  'git_diff',
  'git_log',
  'git_branches',
  'git_show_commit',
  'check_device_state',
  'device_health',
  'view_image',
  'team_handoff',
};

/// 判断工具名是否属于只读工具。
bool isReadOnlyToolName(String name) =>
    kReadOnlyToolNames.contains(name.trim().toLowerCase());

/// 单个子代理任务规格。
class SubAgentTaskSpec {
  const SubAgentTaskSpec({
    required this.role,
    required this.title,
    required this.prompt,
    this.scopePaths = const <String>[],
    this.dependsOn = const <String>[],
  });

  final SubAgentRole role;
  final String title;
  final String prompt;

  /// 声明该任务会触碰的相对路径/目录前缀（用于检测多个 `coder` 写冲突）。
  final List<String> scopePaths;

  /// 可选依赖的上游角色 ID（如 `researcher` / `coder`）或任务标题。
  /// 调度器会确保被依赖任务在更早波次完成，并把其交付包注入本任务。
  final List<String> dependsOn;
}

/// 子代理并发防冲突调度器。
abstract final class SubAgentScheduler {
  /// 规范化路径（统一正斜杠、去掉前后斜杠）。
  static String normalizeScope(String raw) {
    var s = raw.trim().replaceAll('\\', '/');
    while (s.startsWith('./')) {
      s = s.substring(2);
    }
    s = s.replaceAll(RegExp(r'/+'), '/');
    s = s.replaceAll(RegExp(r'^/+|/+$'), '');
    return s;
  }

  /// 判断两组 `scopePaths` 是否存在路径重叠（任一为空表示"未声明范围"，保守视为重叠）。
  static bool scopesOverlap(List<String> a, List<String> b) {
    final na = a.map(normalizeScope).where((s) => s.isNotEmpty).toList();
    final nb = b.map(normalizeScope).where((s) => s.isNotEmpty).toList();
    if (na.isEmpty || nb.isEmpty) return true;
    for (final pa in na) {
      for (final pb in nb) {
        if (pa == pb || pa.startsWith('$pb/') || pb.startsWith('$pa/')) {
          return true;
        }
      }
    }
    return false;
  }

  /// 将一批子任务切分为可安全并发执行的波次（waves）：
  /// · 超出 [ContractAgent.maxParallelSubAgents] 的任务截断到上限；
  /// · 声明 `dependsOn` 的任务排在被依赖任务之后的波次（实现上游→下游交接）；
  /// · `researcher` / `reviewer` 无依赖时可自由并发；
  /// · 多个 `coder` 若声明的路径互不重叠则同波次并发，否则自动错开到下一波次串行，防写冲突。
  static List<List<SubAgentTaskSpec>> planWaves(
    List<SubAgentTaskSpec> tasks, {
    int maxParallel = ContractAgent.maxParallelSubAgents,
  }) {
    if (tasks.isEmpty) return const [];
    final cap = maxParallel.clamp(
      ContractAgent.minParallelSubAgents,
      ContractAgent.maxParallelSubAgentsLimit,
    );
    final capped = tasks.length > cap ? tasks.sublist(0, cap) : tasks;

    bool matchesDep(SubAgentTaskSpec candidate, String dep) {
      final d = dep.trim().toLowerCase();
      if (d.isEmpty) return false;
      return candidate.role.id.toLowerCase() == d ||
          candidate.role.label.toLowerCase() == d ||
          candidate.title.trim().toLowerCase() == d;
    }

    final waves = <List<SubAgentTaskSpec>>[];
    final placedWaveOf = <SubAgentTaskSpec, int>{};

    for (final task in capped) {
      var minWaveIdx = 0;
      if (task.dependsOn.isNotEmpty) {
        for (final entry in placedWaveOf.entries) {
          if (task.dependsOn.any((d) => matchesDep(entry.key, d))) {
            final next = entry.value + 1;
            if (next > minWaveIdx) minWaveIdx = next;
          }
        }
      }

      var placedIdx = -1;
      for (var w = minWaveIdx; w < waves.length; w++) {
        final wave = waves[w];
        final conflict = task.role.canMutateWorkspace &&
            wave.any(
              (other) =>
                  other.role.canMutateWorkspace &&
                  scopesOverlap(task.scopePaths, other.scopePaths),
            );
        if (!conflict) {
          wave.add(task);
          placedIdx = w;
          break;
        }
      }
      if (placedIdx < 0) {
        waves.add(<SubAgentTaskSpec>[task]);
        placedIdx = waves.length - 1;
      }
      placedWaveOf[task] = placedIdx;
    }
    return waves;
  }
}
