// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **批量文件操作预检（1.0 FILE-01，2026-11-17）**
//
// 批量改名/移动最容易出的事故是"目标已存在被覆盖"和"两条规则互相踩"。
// 本文件是**纯逻辑**：给一组 from→to，配合一个"存在性"回调，产出可核对
// 的计划（ok / warn / error + 原因）。工具层只负责把工作区能力接进来，
// 执行仍走既有的 `move_path`（有审批）。
//
// 明确不做：不执行、不猜大小写敏感、不跨设备解析 SAF 细节。
library;

/// 一条待办操作。
class FileOp {
  const FileOp({required this.from, required this.to});
  final String from;
  final String to;
}

/// 单条检查结果。
enum FileOpStatus { ok, warn, error }

class PlannedOp {
  PlannedOp({
    required this.op,
    required this.status,
    required this.reasons,
  });
  final FileOp op;
  final FileOpStatus status;
  final List<String> reasons;

  /// 当前操作是否因错误而被阻塞。
  bool get blocked => status == FileOpStatus.error;
}

/// 整批计划。
class FileOpsPlan {
  FileOpsPlan({required this.ops});
  final List<PlannedOp> ops;

  /// 计划中状态为错误的操作数量。
  int get errorCount => ops.where((o) => o.status == FileOpStatus.error).length;

  /// 计划中状态为警告的操作数量。
  int get warnCount => ops.where((o) => o.status == FileOpStatus.warn).length;

  /// 计划是否非空且无阻塞错误可执行。
  bool get canExecute => errorCount == 0 && ops.isNotEmpty;
}

/// 校验相对路径（工作区内）：非空、不是绝对路径、没有 `..` 逃逸。
String? validateWorkspaceRelative(String raw) {
  final p = raw.trim().replaceAll('\\', '/');
  if (p.isEmpty) return '路径为空';
  if (p.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(p)) {
    return '必须是相对工作区的路径（收到绝对路径 `$raw`）';
  }
  final parts = p.split('/');
  if (parts.any((s) => s == '..')) return '路径不能包含 `..`（越出工作区）';
  return null;
}

/// 规划一批操作（**同步纯逻辑**）。
///
/// 工具层先异步收集"哪些路径存在"，再把结果交进来 —— 这样规划逻辑
/// 可以在纯 Dart 单测里用任意夹具跑，不需要工作区能力。
///
/// [exists] 判断工作区内路径是否存在；[samePath] 判断两个路径是否同一目标
/// （默认按字符串；大小写不敏感的文件系统可传自定义比较）。
FileOpsPlan planFileOps(
  List<FileOp> ops, {
  required bool Function(String path) exists,
  bool Function(String a, String b)? samePath,
}) {
  final same = samePath ?? ((a, b) => a == b);
  final planned = <PlannedOp>[];
  final targets = <String>[];
  for (var i = 0; i < ops.length; i++) {
    final op = ops[i];
    final reasons = <String>[];
    var status = FileOpStatus.ok;

    void error(String r) {
      status = FileOpStatus.error;
      reasons.add(r);
    }

    void warn(String r) {
      if (status == FileOpStatus.ok) status = FileOpStatus.warn;
      reasons.add(r);
    }

    final fromErr = validateWorkspaceRelative(op.from);
    final toErr = validateWorkspaceRelative(op.to);
    if (fromErr != null) error('源路径非法：$fromErr');
    if (toErr != null) error('目标路径非法：$toErr');

    if (fromErr == null && toErr == null) {
      final from = op.from.trim();
      final to = op.to.trim();
      if (same(from, to)) {
        error('源与目标相同（无意义操作）');
      }
      if (!exists(from)) {
        error('源文件不存在：$from');
      }
      if (exists(to)) {
        error('目标已存在，执行会覆盖：$to');
      }
      for (var j = 0; j < i; j++) {
        final prev = ops[j].to.trim();
        if (same(prev, from)) {
          warn('上一项目标与本项源相同（`$prev`）——顺序执行会冲突，请拆开或调整顺序');
        }
      }
    }

    final key = op.to.trim();
    if (targets.any((t) => same(t, key))) {
      error('目标重复：多个操作写到同一路径 `$key`');
    }
    targets.add(key);

    planned.add(PlannedOp(op: op, status: status, reasons: reasons));
  }
  return FileOpsPlan(ops: planned);
}
