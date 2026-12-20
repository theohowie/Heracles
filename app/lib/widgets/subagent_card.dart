// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 多智能体团队协作进度卡（参考 DSH/Antigravity 子代理实时工作流展示）：
// · 主对话实时展示每个子代理的角色、任务标题、当前正在执行的动作/流式进展、工具与交付计数；
// · 点击任意子代理拉起实时刷新的底部抽屉，展示与主智能体一致的工作流：
//   思考过程（折叠）· 工具调用与队友交付时间线 · 正文汇报/流式总结 · 直接与该子智能体对话；
// · 严格遵守两级字号（kTitleSize = 21 / kBodySize = 15）。

import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import 'h_ui/h_ui.dart';
import 'tool_call_card.dart' show MarkdownLite;

/// 从 `spawn_agents` / `delegate_task` 工具结果 JSON 解析历史子代理列表（用于重开历史会话后仍可点进查看）。
List<SubAgentRunItem> parseSubAgentsFromToolResult(
  String? rawResult, {
  Map<String, dynamic>? args,
}) {
  if (rawResult == null || rawResult.trim().isEmpty) {
    return const <SubAgentRunItem>[];
  }
  try {
    final decoded = jsonDecode(rawResult);
    if (decoded is! Map) return const <SubAgentRunItem>[];
    final results = decoded['results'];
    if (results is! List) {
      // 兼容 HSR v1.1 的 `delegate_task` 单条派发结果（`{"ok":true,"agent_id":...,"task_id":...}`）
      final agentId = (decoded['agent_id'] ?? '').toString().trim();
      if (agentId.isEmpty) return const <SubAgentRunItem>[];
      final role =
          (decoded['profile_id'] ?? args?['profile_id'] ?? 'researcher')
              .toString()
              .trim();
      final title = (decoded['objective'] ?? args?['objective'] ?? '子任务')
          .toString()
          .trim();
      final model = (decoded['model_id'] ?? decoded['model'] ?? '').toString();
      final ok = decoded['ok'] != false;
      final summary = (decoded['result_summary'] ?? decoded['summary'] ?? '')
          .toString();
      return <SubAgentRunItem>[
        SubAgentRunItem(
          id: agentId,
          role: role.isEmpty ? 'researcher' : role,
          title: title.isEmpty ? role : title,
          model: model,
          running: false,
          ok: ok,
          currentAction: ok ? tr('点击查看子智能体会话') : tr('执行失败'),
          summary: summary,
        ),
      ];
    }
    final handoffs = decoded['handoffs'] is List
        ? (decoded['handoffs'] as List).whereType<Map>().toList()
        : const <Map>[];
    final out = <SubAgentRunItem>[];
    for (final item in results) {
      if (item is! Map) continue;
      final id = (item['subagent_id'] ?? '').toString().trim();
      final role = (item['role'] ?? 'researcher').toString();
      final title = (item['title'] ?? '').toString().trim();
      final model = (item['model'] ?? '').toString();
      final ok = item['ok'] != false;
      final elapsedMs = item['elapsed_ms'] is num
          ? (item['elapsed_ms'] as num).toInt()
          : 0;
      final toolCalls = item['tool_calls'] is num
          ? (item['tool_calls'] as num).toInt()
          : 0;
      final summary = (item['summary'] ?? '').toString();
      final myHandoffs = handoffs
          .where((h) => h['from_role'] == role && h['from_title'] == title)
          .toList();
      final steps = <SubAgentStepLog>[
        for (final h in myHandoffs)
          SubAgentStepLog(
            status: 'handoff',
            tool: 'team_handoff',
            detail:
                '${h['from_label'] ?? role} → ${h['to_label'] ?? h['to_role'] ?? ''} · ${h['summary'] ?? ''}',
          ),
      ];
      out.add(
        SubAgentRunItem(
          id: id.isNotEmpty ? id : 'hist-$role-$title',
          role: role,
          title: title.isEmpty ? role : title,
          model: model,
          running: false,
          ok: ok,
          elapsedMs: elapsedMs,
          toolCalls: toolCalls,
          handoffCount: myHandoffs.length,
          currentAction: ok ? '已完成 · $toolCalls 次工具' : '执行失败',
          steps: steps,
          summary: summary,
        ),
      );
    }
    return out;
  } catch (_) {
    return const <SubAgentRunItem>[];
  }
}

/// DSH 风格多智能体团队抽屉（从右侧工作台点击「多智能体团队」打开）：
/// · 上半部：团队成员列表（主智能体 Lead + 子智能体，每项带明确身份标签、状态圆点、模型/耗时，点击原地切换）；
/// · 下半部：共享任务列表（T1 / T2 … 及进行中/待处理统计）；
/// · 点返回箭头返回 `'back'`（调用方关闭后重开右侧工作台）；下滑或点关闭正常收起。
Future<String?> showSubAgentTeamSheet(
  BuildContext context, {
  required ValueListenable<List<SubAgentRunItem>> liveItems,
  required void Function(SubAgentRunItem item) onOpenSubAgent,
  String leadTitle = '',
  String leadModel = '',
  bool leadRunning = false,
  String? viewingSubAgentId,
  VoidCallback? onSelectLead,
  List<String> sharedTasks = const <String>[],
  int sharedDone = 0,
  int sharedActive = -1,
  Set<int> sharedCancelled = const <int>{},
  bool showBack = false,
}) {
  return showHSheet<String>(
    context,
    title: tr('多智能体团队'),
    maxHeightFactor: 0.85,
    onBack: showBack ? (ctx) => Navigator.of(ctx).pop('back') : null,
    builder: (sheetCtx) => _SubAgentTeamSheetBody(
      liveItems: liveItems,
      leadTitle: leadTitle,
      leadModel: leadModel,
      leadRunning: leadRunning,
      viewingSubAgentId: viewingSubAgentId,
      sharedTasks: sharedTasks,
      sharedDone: sharedDone,
      sharedActive: sharedActive,
      sharedCancelled: sharedCancelled,
      onSelectLead: () {
        Navigator.of(sheetCtx).pop('opened');
        onSelectLead?.call();
      },
      onSelect: (item) {
        Navigator.of(sheetCtx).pop('opened');
        onOpenSubAgent(item);
      },
    ),
  );
}

class _AgentRoleBadge extends StatelessWidget {
  const _AgentRoleBadge({required this.role});

  final String role;

  /// 构建子代理或主智能体的角色徽章组件。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final lower = role.trim().toLowerCase();
    final (String label, Color fg, Color bg) = switch (lower) {
      'lead' => (
          tr('Lead'),
          h.bg,
          h.text,
        ),
      'researcher' => (
          tr('调研员'),
          const Color(0xFF2563EB),
          const Color(0xFF2563EB).withValues(alpha: 0.12),
        ),
      'coder' => (
          tr('实现员'),
          const Color(0xFF16A34A),
          const Color(0xFF16A34A).withValues(alpha: 0.12),
        ),
      'reviewer' => (
          tr('审查员'),
          const Color(0xFFD97706),
          const Color(0xFFD97706).withValues(alpha: 0.12),
        ),
      _ => (
          tr('成员'),
          h.textDim,
          h.bg,
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: kBodySize,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.2,
        ),
      ),
    );
  }
}

/// 平板工作台内嵌多智能体团队面板。
class SubAgentTeamPane extends StatelessWidget {
  const SubAgentTeamPane({
    super.key,
    required this.liveItems,
    required this.leadTitle,
    required this.leadModel,
    required this.leadRunning,
    required this.viewingSubAgentId,
    required this.sharedTasks,
    required this.sharedDone,
    required this.sharedActive,
    required this.sharedCancelled,
    required this.onSelectLead,
    required this.onSelect,
  });

  final ValueListenable<List<SubAgentRunItem>> liveItems;
  final String leadTitle;
  final String leadModel;
  final bool leadRunning;
  final String? viewingSubAgentId;
  final List<String> sharedTasks;
  final int sharedDone;
  final int sharedActive;
  final Set<int> sharedCancelled;
  final VoidCallback onSelectLead;
  final void Function(SubAgentRunItem item) onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: _SubAgentTeamSheetBody(
        liveItems: liveItems,
        leadTitle: leadTitle,
        leadModel: leadModel,
        leadRunning: leadRunning,
        viewingSubAgentId: viewingSubAgentId,
        sharedTasks: sharedTasks,
        sharedDone: sharedDone,
        sharedActive: sharedActive,
        sharedCancelled: sharedCancelled,
        onSelectLead: onSelectLead,
        onSelect: onSelect,
      ),
    );
  }
}

class _SubAgentTeamSheetBody extends StatelessWidget {
  const _SubAgentTeamSheetBody({
    required this.liveItems,
    required this.leadTitle,
    required this.leadModel,
    required this.leadRunning,
    required this.viewingSubAgentId,
    required this.sharedTasks,
    required this.sharedDone,
    required this.sharedActive,
    required this.sharedCancelled,
    required this.onSelectLead,
    required this.onSelect,
  });

  final ValueListenable<List<SubAgentRunItem>> liveItems;
  final String leadTitle;
  final String leadModel;
  final bool leadRunning;
  final String? viewingSubAgentId;
  final List<String> sharedTasks;
  final int sharedDone;
  final int sharedActive;
  final Set<int> sharedCancelled;
  final VoidCallback onSelectLead;
  final void Function(SubAgentRunItem item) onSelect;

  /// 将毫秒耗时格式化为中文时长文本。
  String _fmtZhDuration(int ms) {
    if (ms <= 0) return '0秒';
    final totalSec = (ms / 1000).round();
    if (totalSec < 60) return '$totalSec秒';
    final m = totalSec ~/ 60;
    final s = totalSec % 60;
    return '$m分$s秒';
  }

  /// 构建团队成员列表与共享任务列表视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return ValueListenableBuilder<List<SubAgentRunItem>>(
      valueListenable: liveItems,
      builder: (context, items, _) {
        final totalMembers = items.length + 1;
        final runningCount =
            items.where((e) => e.running).length + (leadRunning ? 1 : 0);

        final inProgressTasks = sharedActive >= 0 &&
                sharedActive < sharedTasks.length &&
                !sharedCancelled.contains(sharedActive)
            ? 1
            : 0;
        final pendingTasks = (sharedTasks.length -
                sharedDone -
                inProgressTasks)
            .clamp(0, sharedTasks.length);
        final resolvedLeadTitle =
            leadTitle.trim().isEmpty ? tr('主会话') : leadTitle.trim();
        final isViewingLead = viewingSubAgentId == null;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ---- 团队成员分区（主智能体 Lead + 子智能体）----
            Row(
              children: [
                Icon(CupertinoIcons.person_2, size: 18, color: h.textDim),
                const SizedBox(width: 8),
                Text(
                  tr('团队成员'),
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w600,
                    color: h.text,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    runningCount > 0
                        ? '$totalMembers ${tr('成员')} · $runningCount ${tr('运行中')}'
                        : '$totalMembers ${tr('成员')}',
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: HSpace.sm),

            // 主智能体（Lead）
            GestureDetector(
              key: const Key('team-sheet-lead'),
              behavior: HitTestBehavior.opaque,
              onTap: onSelectLead,
              child: Container(
                margin: const EdgeInsets.only(bottom: HSpace.xs + 2),
                padding: const EdgeInsets.symmetric(
                  horizontal: HSpace.md,
                  vertical: HSpace.sm + 2,
                ),
                decoration: BoxDecoration(
                  color: h.surfaceAlt,
                  borderRadius: BorderRadius.circular(HRadius.md),
                  border: isViewingLead
                      ? Border.all(
                          color: h.text.withValues(alpha: 0.35),
                          width: 1.2,
                        )
                      : null,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: leadRunning
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFF22C55E),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const _AgentRoleBadge(role: 'lead'),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  resolvedLeadTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: kBodySize,
                                    fontWeight: FontWeight.w600,
                                    color: h.text,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (leadModel.trim().isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              leadModel.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.textDim,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      leadRunning ? tr('运行中') : tr('主智能体'),
                      style: TextStyle(
                        fontSize: kBodySize,
                        color: h.textDim,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      AppIcons.chevronRight,
                      size: 18,
                      color: h.textFaint,
                    ),
                  ],
                ),
              ),
            ),

            // 子智能体成员
            for (final item in items)
              GestureDetector(
                key: ValueKey<String>('team-sheet-subagent-${item.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(item),
                child: Container(
                  margin: const EdgeInsets.only(bottom: HSpace.xs + 2),
                  padding: const EdgeInsets.symmetric(
                    horizontal: HSpace.md,
                    vertical: HSpace.sm + 2,
                  ),
                  decoration: BoxDecoration(
                    color: h.surfaceAlt,
                    borderRadius: BorderRadius.circular(HRadius.md),
                    border: viewingSubAgentId == item.id
                        ? Border.all(
                            color: h.text.withValues(alpha: 0.35),
                            width: 1.2,
                          )
                        : null,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: item.running
                              ? const Color(0xFFF59E0B)
                              : (item.ok
                                  ? const Color(0xFF22C55E)
                                  : h.accent),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                _AgentRoleBadge(role: item.role),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      fontWeight: FontWeight.w600,
                                      color: h.text,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              item.model.isNotEmpty ? item.model : item.id,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.textDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${item.toolCalls} ${tr('工具')}',
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: h.textDim,
                            ),
                          ),
                          Text(
                            item.running
                                ? tr('运行中')
                                : _fmtZhDuration(item.elapsedMs),
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: h.textDim,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        AppIcons.chevronRight,
                        size: 18,
                        color: h.textFaint,
                      ),
                    ],
                  ),
                ),
              ),

            // ---- 共享任务分区 ----
            if (sharedTasks.isNotEmpty) ...[
              const SizedBox(height: HSpace.md),
              Row(
                children: [
                  Icon(CupertinoIcons.list_bullet, size: 18, color: h.textDim),
                  const SizedBox(width: 8),
                  Text(
                    tr('共享任务'),
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '$inProgressTasks ${tr('进行中')} · $pendingTasks ${tr('待处理')}',
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: HSpace.sm),
              for (var i = 0; i < sharedTasks.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(
                        sharedCancelled.contains(i)
                            ? CupertinoIcons.minus_circle
                            : (i < sharedDone
                                ? CupertinoIcons.checkmark_circle_fill
                                : (i == sharedActive
                                    ? CupertinoIcons.smallcircle_fill_circle
                                    : CupertinoIcons.circle)),
                        size: 18,
                        color: i < sharedDone
                            ? const Color(0xFF22C55E)
                            : (i == sharedActive
                                ? const Color(0xFFF59E0B)
                                : h.textFaint),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'T${i + 1} ${sharedTasks[i]}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: sharedCancelled.contains(i)
                                ? h.textFaint
                                : h.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// 主会话流内联的子智能体任务交付卡片（样式对齐编辑文件/变更卡片）：
/// · 运行中显示「将任务交给子智能体，等待返回结果」；
/// · 完成后显示「已收到子智能体结果，继续完成」；
/// · 点击任意子智能体行打开与主页一致的全屏子会话界面。
class SubAgentDelegationCard extends StatelessWidget {
  const SubAgentDelegationCard({
    super.key,
    required this.running,
    required this.items,
    required this.onOpenSubAgent,
  });

  final bool running;
  final List<SubAgentRunItem> items;
  final void Function(SubAgentRunItem item) onOpenSubAgent;

  /// 构建主会话内联的子智能体任务交付卡片。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final statusTitle = running
        ? tr('将任务交给子智能体，等待返回结果')
        : tr('已收到子智能体结果，继续完成');

    return Container(
      key: const Key('subagent-delegation-card'),
      margin: const EdgeInsets.symmetric(vertical: HSpace.sm),
      padding: const EdgeInsets.all(HSpace.md),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(HRadius.lg),
        border: Border.all(color: h.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: items.isNotEmpty ? () => onOpenSubAgent(items.first) : null,
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: h.surfaceAlt,
                    borderRadius: BorderRadius.circular(HRadius.sm),
                    border: Border.all(color: h.border),
                  ),
                  child: Icon(CupertinoIcons.square_grid_2x2, size: 16, color: h.text),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    statusTitle,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                  ),
                ),
                if (running)
                  SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: h.textDim,
                    ),
                  )
                else
                  Icon(
                    items.isNotEmpty
                        ? AppIcons.chevronRight
                        : AppIcons.check,
                    size: 18,
                    color: h.textDim,
                  ),
              ],
            ),
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: HSpace.sm),
            for (final item in items)
              GestureDetector(
                key: ValueKey<String>('subagent-inline-row-${item.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onOpenSubAgent(item),
                child: Container(
                  margin: const EdgeInsets.only(top: HSpace.xs + 2),
                  padding: const EdgeInsets.symmetric(
                    horizontal: HSpace.sm + 2,
                    vertical: HSpace.sm,
                  ),
                  decoration: BoxDecoration(
                    color: h.surfaceAlt,
                    borderRadius: BorderRadius.circular(HRadius.md),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: h.surface,
                              borderRadius: BorderRadius.circular(HRadius.pill),
                              border: Border.all(color: h.border),
                            ),
                            child: Text(
                              item.roleLabel,
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.text,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.title,
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (item.handoffCount > 0) ...[
                            Text(
                              '⇄${item.handoffCount}',
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.textDim,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (item.running)
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: h.textDim,
                              ),
                            )
                          else
                            Text(
                              item.ok
                                  ? '✓ ${SubAgentGroupCard.fmtDuration(item.elapsedMs)}'
                                  : '✗ ${SubAgentGroupCard.fmtDuration(item.elapsedMs)}',
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: item.ok ? h.textDim : h.accent,
                              ),
                            ),
                          const SizedBox(width: 4),
                          Icon(
                            AppIcons.chevronRight,
                            size: 18,
                            color: h.textFaint,
                          ),
                        ],
                      ),
                      if (item.currentAction.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          item.currentAction,
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.textDim,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// 子代理单条实时工作步骤日志。
class SubAgentStepLog {
  const SubAgentStepLog({
    required this.status,
    required this.tool,
    this.detail = '',
    this.args = const <String, String>{},
    this.result,
  });

  /// `'tool_start'` / `'tool_done'` / `'tool_error'` / `'handoff'` / `'user_message'`
  final String status;
  final String tool;
  final String detail;
  final Map<String, String> args;
  final String? result;

  /// 返回用于详情时间线展示的单行步骤文本。
  String get displayLine {
    if (status == 'handoff') {
      return detail.isNotEmpty ? '⇄ $detail' : '⇄ ${tr('团队交付')}';
    }
    if (status == 'user_message') {
      return '${tr('你')} · $detail';
    }
    final mark = switch (status) {
      'tool_start' => '→',
      'tool_error' => '✗',
      _ => '✓',
    };
    return detail.isNotEmpty ? '$mark $tool · $detail' : '$mark $tool';
  }
}

/// 单个子代理的实时运行快照。
class SubAgentRunItem {
  const SubAgentRunItem({
    required this.id,
    required this.role,
    required this.title,
    required this.model,
    this.running = true,
    this.ok = true,
    this.elapsedMs = 0,
    this.toolCalls = 0,
    this.handoffCount = 0,
    this.currentAction = '',
    this.thoughtText = '',
    this.streamText = '',
    this.steps = const <SubAgentStepLog>[],
    this.summary = '',
  });

  final String id;
  final String role;
  final String title;
  final String model;
  final bool running;
  final bool ok;
  final int elapsedMs;
  final int toolCalls;
  final int handoffCount;
  final String currentAction;
  final String thoughtText;
  final String streamText;
  final List<SubAgentStepLog> steps;
  final String summary;

  /// 返回当前子代理角色对应的本地化标签。
  String get roleLabel => switch (role) {
        'researcher' => tr('调研员'),
        'coder' => tr('实现员'),
        'reviewer' => tr('审查员'),
        _ => tr('子代理'),
      };

  /// 返回更新指定运行状态字段后的快照副本。
  SubAgentRunItem copyWith({
    bool? running,
    bool? ok,
    int? elapsedMs,
    int? toolCalls,
    int? handoffCount,
    String? currentAction,
    String? thoughtText,
    String? streamText,
    List<SubAgentStepLog>? steps,
    String? summary,
  }) =>
      SubAgentRunItem(
        id: id,
        role: role,
        title: title,
        model: model,
        running: running ?? this.running,
        ok: ok ?? this.ok,
        elapsedMs: elapsedMs ?? this.elapsedMs,
        toolCalls: toolCalls ?? this.toolCalls,
        handoffCount: handoffCount ?? this.handoffCount,
        currentAction: currentAction ?? this.currentAction,
        thoughtText: thoughtText ?? this.thoughtText,
        streamText: streamText ?? this.streamText,
        steps: steps ?? this.steps,
        summary: summary ?? this.summary,
      );
}

/// 实时多智能体团队协作进度卡（支持看到每个子代理当下正在干什么，点击实时看全步骤并直接对话）。
class SubAgentGroupCard extends StatefulWidget {
  const SubAgentGroupCard({
    super.key,
    required this.items,
    this.liveItems,
    this.directChatEnabled = false,
    this.onDirectMessage,
    this.onDismiss,
  });

  final List<SubAgentRunItem> items;

  /// 可选实时列表源：打开子代理详情抽屉后，抽屉随流式事件实时刷新。
  final ValueListenable<List<SubAgentRunItem>>? liveItems;

  /// 是否允许直接向子代理发消息。
  final bool directChatEnabled;

  /// 用户在子代理详情抽屉直接发消息时的回调。
  final void Function(SubAgentRunItem item, String message)? onDirectMessage;

  /// 全部子代理完成后，允许用户手动关闭进度卡。
  final VoidCallback? onDismiss;

  /// 将毫秒耗时格式化为简短的英文时长字符串。
  static String fmtDuration(int ms) {
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000).toStringAsFixed(1)}s';
  }

  /// 创建并绑定进度卡状态对象。
  @override
  State<SubAgentGroupCard> createState() => _SubAgentGroupCardState();
}

class _SubAgentGroupCardState extends State<SubAgentGroupCard> {
  bool _collapsed = false;

  /// 弹出展示指定子代理详情与实时步骤的底部抽屉。
  void _openDetail(BuildContext context, SubAgentRunItem initialItem) {
    showHSheet<void>(
      context,
      title: '${initialItem.roleLabel} · ${initialItem.title}',
      maxHeightFactor: 0.85,
      builder: (sheetCtx) => _SubAgentDetailBody(
        initialItem: initialItem,
        liveItems: widget.liveItems,
        directChatEnabled:
            widget.directChatEnabled && widget.onDirectMessage != null,
        onSend: (currentItem, text) {
          widget.onDirectMessage?.call(currentItem, text);
          if (!currentItem.running && Navigator.of(sheetCtx).canPop()) {
            Navigator.of(sheetCtx).pop();
          }
        },
      ),
    );
  }

  /// 构建可折叠的多智能体团队协作进度卡片。
  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();
    final h = Hue.of(context);
    final doneCount = items.where((e) => !e.running).length;
    final allDone = doneCount == items.length;
    return Container(
      key: const Key('subagent-group-card'),
      margin: const EdgeInsets.fromLTRB(
        HSpace.md,
        HSpace.xs,
        HSpace.md,
        HSpace.sm,
      ),
      padding: const EdgeInsets.all(HSpace.md),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(HRadius.lg),
        border: Border.all(color: h.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _collapsed = !_collapsed),
            child: Row(
              children: [
                Icon(CupertinoIcons.square_grid_2x2, size: 18, color: h.text),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${tr('多智能体团队协作')} · $doneCount / ${items.length}',
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(
                  _collapsed
                      ? AppIcons.chevronUp
                      : AppIcons.chevronDown,
                  size: 20,
                  color: h.textDim,
                ),
                if (allDone && widget.onDismiss != null) ...[
                  const SizedBox(width: 4),
                  GestureDetector(
                    key: const Key('subagent-group-dismiss'),
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onDismiss,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        AppIcons.close,
                        size: 18,
                        color: h.textDim,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!_collapsed) ...[
            const SizedBox(height: HSpace.sm),
            for (final item in items)
              GestureDetector(
                key: ValueKey<String>('subagent-row-${item.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _openDetail(context, item),
                child: Container(
                  margin: const EdgeInsets.only(bottom: HSpace.xs + 2),
                  padding: const EdgeInsets.symmetric(
                    horizontal: HSpace.sm + 2,
                    vertical: HSpace.sm,
                  ),
                  decoration: BoxDecoration(
                    color: h.surfaceAlt,
                    borderRadius: BorderRadius.circular(HRadius.md),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: h.surface,
                              borderRadius: BorderRadius.circular(HRadius.pill),
                              border: Border.all(color: h.border),
                            ),
                            child: Text(
                              item.roleLabel,
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.text,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.title,
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (item.handoffCount > 0) ...[
                            Text(
                              '⇄${item.handoffCount}',
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.textDim,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (item.running) ...[
                            if (item.toolCalls > 0) ...[
                              Text(
                                '${item.toolCalls}',
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  color: h.textDim,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: h.textDim,
                              ),
                            ),
                          ] else
                            Text(
                              item.ok
                                  ? '✓ ${SubAgentGroupCard.fmtDuration(item.elapsedMs)}'
                                  : '✗ ${SubAgentGroupCard.fmtDuration(item.elapsedMs)}',
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: item.ok ? h.textDim : h.accent,
                              ),
                            ),
                          const SizedBox(width: 4),
                          Icon(
                            AppIcons.chevronRight,
                            size: 18,
                            color: h.textFaint,
                          ),
                        ],
                      ),
                      if (item.currentAction.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          item.currentAction,
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.textDim,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SubAgentDetailBody extends StatefulWidget {
  const _SubAgentDetailBody({
    required this.initialItem,
    required this.liveItems,
    required this.directChatEnabled,
    required this.onSend,
  });

  final SubAgentRunItem initialItem;
  final ValueListenable<List<SubAgentRunItem>>? liveItems;
  final bool directChatEnabled;
  final void Function(SubAgentRunItem item, String message) onSend;

  /// 创建并绑定子代理详情抽屉的状态对象。
  @override
  State<_SubAgentDetailBody> createState() => _SubAgentDetailBodyState();
}

class _SubAgentDetailBodyState extends State<_SubAgentDetailBody> {
  final TextEditingController _inputCtrl = TextEditingController();
  bool _thoughtExpanded = false;

  /// 释放文本输入控制器资源。
  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  /// 从实时列表中查找当前子代理的最新快照，未命中则回退初始项。
  SubAgentRunItem _resolveItem(List<SubAgentRunItem>? list) {
    if (list == null) return widget.initialItem;
    for (final it in list) {
      if (it.id == widget.initialItem.id) return it;
    }
    return widget.initialItem;
  }

  /// 校验并提交用户直接发送给子代理的消息。
  void _submit(SubAgentRunItem current) {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _inputCtrl.clear();
    widget.onSend(current, text);
  }

  /// 构建子代理运行概览、折叠思考区、输出正文、步骤列表与直聊输入栏。
  Widget _buildContent(BuildContext context, SubAgentRunItem item) {
    final h = Hue.of(context);
    final bodyText = item.summary.isNotEmpty
        ? item.summary
        : (item.streamText.isNotEmpty
            ? item.streamText
            : (item.running ? tr('子代理正在执行…') : tr('（无输出）')));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${item.model} · ${item.running ? tr('运行中') : SubAgentGroupCard.fmtDuration(item.elapsedMs)} · ${item.toolCalls} ${tr('次工具')}'
          '${item.handoffCount > 0 ? ' · ${item.handoffCount} ${tr('次交付')}' : ''}',
          style: TextStyle(fontSize: kBodySize, color: h.textDim),
        ),
        if (item.thoughtText.trim().isNotEmpty) ...[
          const SizedBox(height: HSpace.md),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _thoughtExpanded = !_thoughtExpanded),
            child: Container(
              padding: const EdgeInsets.all(HSpace.md),
              decoration: BoxDecoration(
                color: h.surfaceAlt,
                borderRadius: BorderRadius.circular(HRadius.md),
                border: Border.all(color: h.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('思考过程'),
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w600,
                            color: h.textDim,
                          ),
                        ),
                      ),
                      Icon(
                        _thoughtExpanded
                            ? AppIcons.chevronUp
                            : AppIcons.chevronDown,
                        size: 18,
                        color: h.textDim,
                      ),
                    ],
                  ),
                  if (_thoughtExpanded) ...[
                    const SizedBox(height: HSpace.xs),
                    Text(
                      item.thoughtText.trim(),
                      style: TextStyle(
                        fontSize: kBodySize,
                        color: h.textDim,
                        height: 1.45,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: HSpace.md),
        MarkdownLite(
          text: bodyText,
          fontSize: kBodySize,
          color: item.ok ? h.text : h.accent,
        ),
        if (item.steps.isNotEmpty) ...[
          const SizedBox(height: HSpace.md),
          Container(
            padding: const EdgeInsets.all(HSpace.md),
            decoration: BoxDecoration(
              color: h.surfaceAlt,
              borderRadius: BorderRadius.circular(HRadius.md),
              border: Border.all(color: h.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final step in item.steps)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      step.displayLine,
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: step.status == 'handoff' ||
                                step.status == 'user_message'
                            ? FontWeight.w600
                            : FontWeight.normal,
                        color: step.status == 'tool_error'
                            ? h.accent
                            : (step.status == 'tool_start' ||
                                    step.status == 'handoff' ||
                                    step.status == 'user_message'
                                ? h.text
                                : h.textDim),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (widget.directChatEnabled) ...[
          const SizedBox(height: HSpace.lg),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('subagent-direct-chat-input'),
                  controller: _inputCtrl,
                  style: TextStyle(fontSize: kBodySize, color: h.text),
                  decoration: InputDecoration(
                    hintText: '${tr('直接向')}${item.roleLabel}${tr('发消息')}',
                    hintStyle: TextStyle(fontSize: kBodySize, color: h.textFaint),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    filled: true,
                    fillColor: h.surfaceAlt,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(HRadius.md),
                      borderSide: BorderSide(color: h.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(HRadius.md),
                      borderSide: BorderSide(color: h.border),
                    ),
                  ),
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submit(item),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                key: const Key('subagent-direct-chat-send'),
                onPressed: () => _submit(item),
                icon: Icon(AppIcons.send, color: h.text),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// 构建子代理详情主体，并在存在实时源时随流式快照刷新。
  @override
  Widget build(BuildContext context) {
    final listenable = widget.liveItems;
    if (listenable == null) {
      return _buildContent(context, widget.initialItem);
    }
    return ValueListenableBuilder<List<SubAgentRunItem>>(
      valueListenable: listenable,
      builder: (context, list, _) => _buildContent(context, _resolveItem(list)),
    );
  }
}
