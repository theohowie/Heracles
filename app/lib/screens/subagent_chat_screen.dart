// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 子智能体独立工作界面（与主会话同风格的全屏对话页）：
// · 顶栏面包屑标题：「主会话 / 次会话」，点击「主会话」立即返回主会话界面；
// · 正文与主界面一致：思考过程（可折叠）· 工具调用与团队交付步骤 · 正文汇报与流式总结；
// · 底部输入区（若开启“允许直接与子智能体对话”）：与主界面同款圆角输入框，直接向该子智能体发消息；
// · 严格遵守两级字号（kTitleSize = 21 / kBodySize = 15）。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import '../widgets/subagent_card.dart';
import '../widgets/tool_call_card.dart' show MarkdownLite;

class SubAgentChatScreen extends StatefulWidget {
  const SubAgentChatScreen({
    super.key,
    required this.mainSessionTitle,
    required this.initialItem,
    this.liveItems,
    this.directChatEnabled = false,
    this.onDirectMessage,
  });

  final String mainSessionTitle;
  final SubAgentRunItem initialItem;
  final ValueListenable<List<SubAgentRunItem>>? liveItems;
  final bool directChatEnabled;
  final void Function(SubAgentRunItem item, String message)? onDirectMessage;

  @override
  State<SubAgentChatScreen> createState() => _SubAgentChatScreenState();
}

class _SubAgentChatScreenState extends State<SubAgentChatScreen> {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  bool _thoughtExpanded = false;

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  SubAgentRunItem _resolveItem(List<SubAgentRunItem>? list) {
    if (list == null) return widget.initialItem;
    for (final it in list) {
      if (it.id == widget.initialItem.id) return it;
    }
    return widget.initialItem;
  }

  void _send(SubAgentRunItem current) {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _inputCtrl.clear();
    widget.onDirectMessage?.call(current, text);
    if (!current.running && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Widget _buildScaffold(BuildContext context, SubAgentRunItem item) {
    final h = Hue.of(context);
    final mainTitle = widget.mainSessionTitle.trim().isEmpty
        ? tr('主会话')
        : widget.mainSessionTitle.trim();
    final subTitle = '${item.roleLabel} · ${item.title}';
    final bodyText = item.summary.isNotEmpty
        ? item.summary
        : (item.streamText.isNotEmpty
            ? item.streamText
            : (item.running ? tr('子智能体正在执行…') : tr('（无输出）')));

    final toolSteps = item.steps
        .where((s) => s.status != 'user_message')
        .toList(growable: false);
    final userMsgs = item.steps
        .where((s) => s.status == 'user_message')
        .toList(growable: false);

    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        backgroundColor: h.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: HSpace.md,
        title: Row(
          children: [
            Flexible(
              flex: 2,
              child: GestureDetector(
                key: const Key('subagent-breadcrumb-main'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chevron_left_rounded,
                        size: 20,
                        color: h.textDim,
                      ),
                      Flexible(
                        child: Text(
                          mainTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w500,
                            color: h.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                '/',
                style: TextStyle(
                  fontSize: kBodySize,
                  color: h.textFaint,
                ),
              ),
            ),
            Flexible(
              flex: 3,
              child: Text(
                subTitle,
                key: const Key('subagent-breadcrumb-sub'),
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
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: HSpace.md),
            child: Center(
              child: Text(
                item.running
                    ? '${item.toolCalls} ${tr('次工具')}'
                    : (item.ok
                        ? '✓ ${SubAgentGroupCard.fmtDuration(item.elapsedMs)}'
                        : '✗ ${SubAgentGroupCard.fmtDuration(item.elapsedMs)}'),
                style: TextStyle(
                  fontSize: kBodySize,
                  color: item.ok ? h.textDim : h.accent,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              controller: _scrollCtrl,
              padding: const EdgeInsets.fromLTRB(
                HSpace.lg,
                HSpace.md,
                HSpace.lg,
                HSpace.lg,
              ),
              children: [
                // 模型与角色状态元信息
                if (item.model.isNotEmpty || item.handoffCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: HSpace.md),
                    child: Text(
                      [
                        if (item.model.isNotEmpty) item.model,
                        item.running ? tr('运行中') : tr('已完成'),
                        '${item.toolCalls} ${tr('次工具')}',
                        if (item.handoffCount > 0)
                          '${item.handoffCount} ${tr('次交付')}',
                      ].join(' · '),
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                  ),

                // 思考过程（与主界面一致的可折叠行）
                if (item.thoughtText.trim().isNotEmpty) ...[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () =>
                        setState(() => _thoughtExpanded = !_thoughtExpanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            Icons.lightbulb_outline_rounded,
                            size: 18,
                            color: h.textDim,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.running ? tr('正在思考') : tr('思考完成'),
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.text,
                              ),
                            ),
                          ),
                          Icon(
                            _thoughtExpanded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 20,
                            color: h.textDim,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_thoughtExpanded)
                    Container(
                      margin: const EdgeInsets.only(bottom: HSpace.md),
                      padding: const EdgeInsets.all(HSpace.md),
                      decoration: BoxDecoration(
                        color: h.surfaceAlt,
                        borderRadius: BorderRadius.circular(HRadius.md),
                        border: Border.all(color: h.border),
                      ),
                      child: Text(
                        item.thoughtText.trim(),
                        style: TextStyle(
                          fontSize: kBodySize,
                          color: h.textDim,
                          height: 1.5,
                        ),
                      ),
                    ),
                ],

                // 正文汇报与流式总结（与主界面同款 MarkdownLite）
                Padding(
                  padding: const EdgeInsets.only(bottom: HSpace.md),
                  child: MarkdownLite(
                    text: bodyText,
                    fontSize: kBodySize,
                    color: item.ok ? h.text : h.accent,
                  ),
                ),

                // 工具调用与队友交付时间线卡片
                if (toolSteps.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(bottom: HSpace.md),
                    padding: const EdgeInsets.all(HSpace.md),
                    decoration: BoxDecoration(
                      color: h.surfaceAlt,
                      borderRadius: BorderRadius.circular(HRadius.lg),
                      border: Border.all(color: h.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final step in toolSteps)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Text(
                              step.displayLine,
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: step.status == 'handoff'
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                                color: step.status == 'tool_error'
                                    ? h.accent
                                    : (step.status == 'tool_start' ||
                                            step.status == 'handoff'
                                        ? h.text
                                        : h.textDim),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),

                // 用户直接发给该子智能体的消息气泡
                for (final u in userMsgs)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: HSpace.sm),
                      padding: const EdgeInsets.symmetric(
                        horizontal: HSpace.md,
                        vertical: HSpace.sm,
                      ),
                      decoration: BoxDecoration(
                        color: h.surface,
                        borderRadius: BorderRadius.circular(HRadius.lg),
                        border: Border.all(color: h.border),
                      ),
                      child: Text(
                        u.detail,
                        style: TextStyle(fontSize: kBodySize, color: h.text),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // 底部输入框（与主页风格一致的圆角输入条）
          if (widget.directChatEnabled && widget.onDirectMessage != null)
            SafeArea(
              top: false,
              child: Container(
                margin: const EdgeInsets.fromLTRB(
                  HSpace.md,
                  HSpace.xs,
                  HSpace.md,
                  HSpace.md,
                ),
                padding: const EdgeInsets.fromLTRB(
                  HSpace.md,
                  HSpace.xs,
                  HSpace.xs,
                  HSpace.xs,
                ),
                decoration: BoxDecoration(
                  color: h.surface,
                  borderRadius: BorderRadius.circular(HRadius.lg + 4),
                  border: Border.all(color: h.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('subagent-direct-chat-input'),
                        controller: _inputCtrl,
                        style: TextStyle(fontSize: kBodySize, color: h.text),
                        decoration: InputDecoration(
                          hintText:
                              '${tr('给')} ${item.roleLabel} ${tr('发消息…')}',
                          hintStyle: TextStyle(
                            fontSize: kBodySize,
                            color: h.textFaint,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(item),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      key: const Key('subagent-direct-chat-send'),
                      onTap: () => _send(item),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: h.text,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.arrow_upward_rounded,
                          size: 20,
                          color: h.bg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = widget.liveItems;
    if (listenable == null) {
      return _buildScaffold(context, widget.initialItem);
    }
    return ValueListenableBuilder<List<SubAgentRunItem>>(
      valueListenable: listenable,
      builder: (context, list, _) =>
          _buildScaffold(context, _resolveItem(list)),
    );
  }
}
