// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **批量文件操作预检工具（1.0 FILE-01，2026-11-17）** —— `preview_file_ops`。
//
// 模型在批量改名/移动前必须先"把要做什么摆出来给人看"：
// 源是否存在、目标是否已存在（会覆盖）、目标是否重复、是否越界、是否链式冲突。
// 本工具**只读**（不发写操作），执行仍走既有 `move_path`（有审批）。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../contract/contract.dart';
import '../../tools/tool_factory.dart';
import '../file_ops_plan.dart';

List<Tool> buildFileOpsTools(ToolFactory f, Capabilities caps) {
  final ws = caps.workspace;

  return [
    f.build(
      name: 'preview_file_ops',
      description: '批量改名/移动的**预检**（只读，不执行）：给出 from→to 列表，'
          '检查源是否存在、目标是否已存在（会覆盖）、目标重复、路径越界、链式冲突。'
          '通过后再用 `move_path` 逐条执行（那条要审批）。',
      parameters: {
        'type': 'object',
        'properties': {
          'ops': {
            'type': 'array',
            'description': '待执行的重命名/移动列表。',
            'items': {
              'type': 'object',
              'properties': {
                'from': {'type': 'string', 'description': '源相对路径。'},
                'to': {'type': 'string', 'description': '目标相对路径。'},
              },
              'required': ['from', 'to'],
            },
          },
        },
        'required': ['ops'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境没有工作区能力，无法预检文件操作',
      run: (args) async {
        final raw = args['ops'];
        if (raw is! List || raw.isEmpty) {
          return const CapabilityFailure('ops 必须是非空数组。');
        }
        if (raw.length > ContractFileOps.maxOps) {
          return CapabilityFailure(
            '一次最多预检 ${ContractFileOps.maxOps} 条（收到 ${raw.length} 条）——请分批。',
          );
        }
        final ops = <FileOp>[];
        for (var i = 0; i < raw.length; i++) {
          final item = raw[i];
          if (item is! Map) {
            return CapabilityFailure('第 ${i + 1} 条不是对象。');
          }
          final m = item.cast<String, dynamic>();
          final from = (m['from'] as String?)?.trim() ?? '';
          final to = (m['to'] as String?)?.trim() ?? '';
          if (from.isEmpty || to.isEmpty) {
            return CapabilityFailure('第 ${i + 1} 条缺少 from/to。');
          }
          ops.add(FileOp(from: from, to: to));
        }

        // 先把"存在性"整体收集（同一路径只问一次），再交给纯规划器。
        final known = <String, bool>{};
        for (final op in ops) {
          for (final pth in [op.from.trim(), op.to.trim()]) {
            if (pth.isEmpty || known.containsKey(pth)) continue;
            if (validateWorkspaceRelative(pth) != null) continue;
            known[pth] = await ws!.exists(pth);
          }
        }
        final plan = planFileOps(
          ops,
          exists: (p) => known[p] ?? false,
        );

        final buf = StringBuffer();
        buf.writeln('预检结果：${plan.ops.length} 项；'
            '${plan.errorCount} 个阻断、${plan.warnCount} 个警告');
        buf.writeln(plan.canExecute
            ? '✅ 预检通过。执行请逐条调用 `move_path`（该操作需要用户审批）。'
            : '⛔ 存在阻断项，**不要执行**，请先按"说明"修正。');
        buf.writeln('');
        buf.writeln('| # | from | to | 状态 | 说明 |');
        buf.writeln('|---|---|---|---|---|');
        for (var i = 0; i < plan.ops.length; i++) {
          final o = plan.ops[i];
          final statusText = switch (o.status) {
            FileOpStatus.ok => 'OK',
            FileOpStatus.warn => '警告',
            FileOpStatus.error => '阻断',
          };
          buf.writeln('| ${i + 1} | ${o.op.from} | ${o.op.to} | $statusText | '
              '${o.reasons.isEmpty ? '' : o.reasons.join('；')} |');
        }
        return CapabilitySuccess(buf.toString());
      },
    ),
  ];
}