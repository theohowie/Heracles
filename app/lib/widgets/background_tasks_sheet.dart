// **后台任务中心**（2026-12-03，方案 §一 的"任务中心"格）。
//
// ## 它解决什么
//
// 任务在后台 Engine 里跑；用户可能已经离开聊天页、甚至没打开 App。
// 现在只有通知栏能看到"某个任务" —— 这里给一个**列表**：任务是什么、
// 进行到第几步、什么状态，以及能不能停/继续。
//
// ## 数据来源（权威）
//
// 全部来自 `agentBg.status` → `AgentTaskStore`（持久化）。**不读内存猜测**；
// `events` 流只用于实时增强（本 sheet 一次性拉快照即可，不必订阅）。
//
// ## 设计纪律
//
// · 只用两级字号（kTitleSize / kBodySize）；
// · 状态用**颜色 + 文案**表达，不写解释性长句；
// · 没有任务就明确说「没有后台任务」，不画假占位。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'bw_approval.dart';

import '../services/agent_background_client.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';

/// 状态 → 人话（纯函数，可单测）。未知状态**原样显示**，不编。
String backgroundTaskStatusLabel(String status) {
  switch (status) {
    case 'running':
      return '执行中';
    case 'paused':
      return '已暂停';
    case 'completed':
      return '已完成';
    case 'failed':
      return '失败';
    case 'cancelled':
      return '已取消';
    case 'waiting_for_network':
      return '等待网络';
    case 'waiting_for_unlock':
      return '等待解锁';
    case 'needs_review':
      return '待确认';
    default:
      return status.isEmpty ? '状态未知' : status;
  }
}

/// 是否还"活着"（可以停/继续）。
bool backgroundTaskIsActive(String status) => const {
      'running',
      'paused',
      'waiting_for_network',
      'waiting_for_unlock',
      'needs_review',
    }.contains(status);

/// 打开后台任务中心。
Future<void> showBackgroundTasksSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    enableDrag: false,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _BackgroundTasksSheet(
      client: AgentBackgroundClient(),
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class _BackgroundTasksSheet extends StatefulWidget {
  const _BackgroundTasksSheet({required this.client, required this.onClose});

  final AgentBackgroundClient client;
  final VoidCallback onClose;

  @override
  State<_BackgroundTasksSheet> createState() => _BackgroundTasksSheetState();
}

class _BackgroundTasksSheetState extends State<_BackgroundTasksSheet> {
  BackgroundRunStatus? _status;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final st = await widget.client.status();
      if (!mounted) return;
      setState(() {
        _status = st;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      // 读不到就如实说，不画"空列表"骗人
      setState(() {
        _error = '读取后台任务失败：$e';
        _loading = false;
      });
    }
  }

  Future<void> _cancel() async {
    try {
      await widget.client.cancel();
    } catch (_) {
      // 取消失败下轮 _load 会反映真实状态
    }
    await _load();
  }

  Future<void> _resume() async {
    try {
      await widget.client.resume();
    } catch (_) {
      // 同上
    }
    await _load();
  }
  /// 用户确认后继续（needs_review）：带上中断点再跑一次。
  Future<void> _resumeById(String id) async {
    try {
      await widget.client.resumeTaskById(id);
    } catch (_) {
      // 同上
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final tasks = _status?.tasks ?? const <Map<String, dynamic>>[];
    // 只展示最近更新的在前（store 已按 updatedAt 存，这里再稳一次）
    final sorted = [...tasks]
      ..sort((a, b) => ((b['updatedAt'] as num?) ?? 0)
          .compareTo((a['updatedAt'] as num?) ?? 0));
    // 界面只列最近 12 条：更早的归档在会话里，面板不该变成无限列表
    final visible = sorted.take(12).toList();

    return BwSheetShell(
      onDismissRequest: widget.onClose,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              HSpace.xl, HSpace.md, HSpace.xl, HSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('后台任务',
                        style: TextStyle(
                            fontSize: kTitleSize,
                            fontWeight: FontWeight.w600,
                            color: h.text)),
                  ),
                  IosTap(
                    onTap: widget.onClose,
                    child: Icon(AppIcons.close, size: 20, color: h.textDim),
                  ),
                ],
              ),
              const SizedBox(height: HSpace.md),
              if (_loading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.lg),
                  child: Text('读取中…',
                      style: TextStyle(fontSize: kBodySize, color: h.textDim)),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.md),
                  child: Text(_error!,
                      style: TextStyle(fontSize: kBodySize, color: h.accent)),
                )
              else if (sorted.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.lg),
                  child: Text('没有后台任务',
                      style: TextStyle(fontSize: kBodySize, color: h.textDim)),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.55,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => Divider(height: 1, color: h.border),
                    itemBuilder: (context, i) => _taskRow(h, visible[i]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _taskRow(Hue h, Map<String, dynamic> t) {
    final status = (t['status'] as String?) ?? '';
    final active = backgroundTaskIsActive(status);
    final instruction = (t['instruction'] as String?)?.trim() ?? '';
    final step = (t['step'] as num?)?.toInt() ?? 0;
    final message = (t['message'] as String?)?.trim() ?? '';
    final result = (t['result'] as String?)?.trim() ?? '';
    final error = (t['error'] as String?)?.trim() ?? '';

    // 标题：任务前 24 个字符（单行，超出省略）
    final title = instruction.isEmpty ? '（无描述）' : instruction;
    // 副行：状态 · 第 N 步；有结果/错误时优先显示它们（**一句话**，不加解释）
    final detail = (result.isNotEmpty
            ? result
            : error.isNotEmpty
                ? error
                : message)
        .replaceAll('\n', ' ');
    final statusColor = switch (status) {
      'failed' => h.accent,
      'needs_review' => h.accent,
      'running' => h.text,
      _ => h.textDim,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: kBodySize, color: h.text),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    backgroundTaskStatusLabel(status),
                    if (step > 0) '第 $step 步',
                    if (detail.isNotEmpty) detail,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: kBodySize, color: statusColor),
                ),
              ],
            ),
          ),
          if (active) ...[
            const SizedBox(width: HSpace.sm),
            if (status == 'needs_review')
              // 用户点一下 = 确认「上次操作我认了，继续」
              _action(h, '继续', () => _resumeById((t['id'] as String?) ?? ''),
                  key: const Key('bg-task-confirm'))
            else if (status == 'paused')
              _action(h, '继续', _resume, key: const Key('bg-task-resume'))
            else
              _action(h, '停止', _cancel, key: const Key('bg-task-stop')),
          ],
        ],
      ),
    );
  }

  Widget _action(Hue h, String label, VoidCallback onTap, {Key? key}) {
    return CupertinoButton(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: HSpace.md, vertical: 4),
      color: h.surface,
      borderRadius: BorderRadius.circular(HRadius.sm),
      onPressed: onTap,
      child: Text(label,
          style: TextStyle(fontSize: kBodySize, color: h.text)),
    );
  }
}