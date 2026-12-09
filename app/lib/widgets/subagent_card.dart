// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 多智能体团队协作进度卡（参考 DSH/Antigravity 子代理实时工作流展示）：
// · 主对话实时展示每个子代理的角色、任务标题、当前正在执行的动作/流式进展、工具与交付计数；
// · 点击任意子代理拉起实时刷新的底部抽屉，展示与主智能体一致的工作流：
//   思考过程（折叠）· 工具调用与队友交付时间线 · 正文汇报/流式总结 · 直接与该子智能体对话；
// · 严格遵守两级字号（kTitleSize = 21 / kBodySize = 15）。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import 'h_ui/h_ui.dart';
import 'tool_call_card.dart' show MarkdownLite;

/// 子代理单条实时工作步骤日志。
class SubAgentStepLog {
  const SubAgentStepLog({
    required this.status,
    required this.tool,
    this.detail = '',
  });

  /// `'tool_start'` / `'tool_done'` / `'tool_error'` / `'handoff'` / `'user_message'`
  final String status;
  final String tool;
  final String detail;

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

  String get roleLabel => switch (role) {
        'researcher' => tr('调研员'),
        'coder' => tr('实现员'),
        'reviewer' => tr('审查员'),
        _ => tr('子代理'),
      };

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
class SubAgentGroupCard extends StatelessWidget {
  const SubAgentGroupCard({
    super.key,
    required this.items,
    this.liveItems,
    this.directChatEnabled = false,
    this.onDirectMessage,
  });

  final List<SubAgentRunItem> items;

  /// 可选实时列表源：打开子代理详情抽屉后，抽屉随流式事件实时刷新。
  final ValueListenable<List<SubAgentRunItem>>? liveItems;

  /// 是否允许直接向子代理发消息。
  final bool directChatEnabled;

  /// 用户在子代理详情抽屉直接发消息时的回调。
  final void Function(SubAgentRunItem item, String message)? onDirectMessage;

  static String fmtDuration(int ms) {
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000).toStringAsFixed(1)}s';
  }

  void _openDetail(BuildContext context, SubAgentRunItem initialItem) {
    showHSheet<void>(
      context,
      title: '${initialItem.roleLabel} · ${initialItem.title}',
      maxHeightFactor: 0.85,
      builder: (sheetCtx) => _SubAgentDetailBody(
        initialItem: initialItem,
        liveItems: liveItems,
        directChatEnabled: directChatEnabled && onDirectMessage != null,
        onSend: (currentItem, text) {
          onDirectMessage?.call(currentItem, text);
          if (!currentItem.running && Navigator.of(sheetCtx).canPop()) {
            Navigator.of(sheetCtx).pop();
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final h = Hue.of(context);
    final doneCount = items.where((e) => !e.running).length;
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
          Row(
            children: [
              Icon(Icons.hub_outlined, size: 18, color: h.text),
              const SizedBox(width: 8),
              Text(
                '${tr('多智能体团队协作')} · $doneCount / ${items.length}',
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.text,
                ),
              ),
            ],
          ),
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
                                ? '✓ ${fmtDuration(item.elapsedMs)}'
                                : '✗ ${fmtDuration(item.elapsedMs)}',
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: item.ok ? h.textDim : h.accent,
                            ),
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

  @override
  State<_SubAgentDetailBody> createState() => _SubAgentDetailBodyState();
}

class _SubAgentDetailBodyState extends State<_SubAgentDetailBody> {
  final TextEditingController _inputCtrl = TextEditingController();
  bool _thoughtExpanded = false;

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  SubAgentRunItem _resolveItem(List<SubAgentRunItem>? list) {
    if (list == null) return widget.initialItem;
    for (final it in list) {
      if (it.id == widget.initialItem.id) return it;
    }
    return widget.initialItem;
  }

  void _submit(SubAgentRunItem current) {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _inputCtrl.clear();
    widget.onSend(current, text);
  }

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
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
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
                icon: Icon(Icons.send_rounded, color: h.text),
              ),
            ],
          ),
        ],
      ],
    );
  }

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
