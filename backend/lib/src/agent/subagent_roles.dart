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
          '你是只读调研子代理（researcher）。只负责阅读、检索与分析代码/文档，'
              '绝不修改文件。请返回精炼、带文件路径与行号依据的调研结论。',
        SubAgentRole.coder =>
          '你是编码实现子代理（coder）。请严格在分配的目录/文件范围内先读后改，'
              '完成后总结改动文件清单与验证结果。',
        SubAgentRole.reviewer =>
          '你是审查与验证子代理（reviewer）。请审阅改动与边界条件、运行必要测试或静态分析，'
              '给出明确的通过/阻塞项清单，不要直接改写业务代码。',
      };
}

/// 纯只读工具名称白名单（用于隔离 `researcher` 子代理）。
const Set<String> kReadOnlyToolNames = <String>{
  'read_file',
  'list_dir',
  'find_files',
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
  'device_health',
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
  });

  final SubAgentRole role;
  final String title;
  final String prompt;

  /// 声明该任务会触碰的相对路径/目录前缀（用于检测多个 `coder` 写冲突）。
  final List<String> scopePaths;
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
  /// · `researcher` / `reviewer` 可自由并发；
  /// · 多个 `coder` 若声明的路径互不重叠则同波次并发，否则自动错开到下一波次串行，防写冲突。
  static List<List<SubAgentTaskSpec>> planWaves(List<SubAgentTaskSpec> tasks) {
    if (tasks.isEmpty) return const [];
    final capped = tasks.length > ContractAgent.maxParallelSubAgents
        ? tasks.sublist(0, ContractAgent.maxParallelSubAgents)
        : tasks;

    final waves = <List<SubAgentTaskSpec>>[];
    for (final task in capped) {
      var placed = false;
      for (final wave in waves) {
        final conflict = task.role.canMutateWorkspace &&
            wave.any(
              (other) =>
                  other.role.canMutateWorkspace &&
                  scopesOverlap(task.scopePaths, other.scopePaths),
            );
        if (!conflict) {
          wave.add(task);
          placed = true;
          break;
        }
      }
      if (!placed) {
        waves.add(<SubAgentTaskSpec>[task]);
      }
    }
    return waves;
  }
}
