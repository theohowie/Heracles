import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:heracles_backend/sub_agent.dart' as hsr;

import '../i18n/l10n.dart';
import '../services/sub_agent_controller.dart';
import '../theme/cupertino_kit.dart';

class SubAgentBar extends StatefulWidget {
  const SubAgentBar({
    super.key,
    required this.session,
    required this.onResult,
    this.workspace,
    this.controller,
    this.showBar = true,
    this.onAgentsChanged,
  });
  final String session;
  final String? workspace;
  final ValueChanged<String> onResult;
  final SubAgentController? controller;
  final bool showBar;
  final ValueChanged<List<hsr.Data>>? onAgentsChanged;
  @override
  State<SubAgentBar> createState() => _SubAgentBarState();
}

class _SubAgentBarState extends State<SubAgentBar> {
  late SubAgentController controller;
  StreamSubscription<hsr.Data>? subscription;
  hsr.Data? snapshot;
  bool expanded = false, busy = false;
  final pending = <String>{};
  final openedAt = DateTime.now();
  final delivered = <String>{};
  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      controller =
          widget.controller ??
          await SubAgentController.open(
            widget.session,
            workspace: widget.workspace,
          );
      if (!mounted) return;
      subscription = controller.watch().listen(
        (data) {
          if (!mounted) return;
          final agents = (data['agents'] as List).cast<hsr.Data>();
          for (final root in agents.where((a) => a['depth'] == 0)) {
            final id = root['id'] as String;
            if (root['status'] == 'RUNNING') pending.add(id);
            final completed = DateTime.tryParse(
              root['completed_at'] as String? ?? '',
            );
            if (root['status'] == 'COMPLETED' &&
                root['summary_already_published'] != 1 &&
                (pending.remove(id) || completed?.isAfter(openedAt) == true) &&
                root['result_summary'] != null &&
                delivered.add(id)) {
              widget.onResult(root['result_summary'] as String);
            }
          }
          final children = agents
              .where((a) => (a['depth'] as int) > 0)
              .toList();
          if (children.isNotEmpty) {
            widget.onAgentsChanged?.call(children);
          }
          if (widget.showBar && (agents.isNotEmpty || snapshot != null)) {
            setState(() => snapshot = data);
          }
        },
        onError: (Object e) {
          debugPrint('无法订阅子任务 ${e.runtimeType}');
        },
      );
    } catch (e) {
      debugPrint('子任务通道不可用 ${e.runtimeType}');
    }
  }

  @override
  void dispose() {
    subscription?.cancel();
    super.dispose();
  }

  Future<void> act(hsr.Data a, String action, {String? approval}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (action == 'resume' && a['status'] == 'INTERRUPTED') {
        final records = await controller.details(a['id'] as String);
        final unknown = (records['工具'] as List).where(
          (t) =>
              t['is_side_effect'] == 1 &&
              (t['status'] == 'RUNNING' || t['status'] == 'PENDING'),
        );
        if (unknown.isNotEmpty) {
          if (!mounted) return;
          final consent = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('上次操作结果未知'),
              content: SingleChildScrollView(
                child: SelectableText(
                  '请先核对执行现场。恢复后将跳过这些操作，不会自动重放。\n${unknown.join('\n')}',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('暂不恢复'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('已核对，跳过并恢复'),
                ),
              ],
            ),
          );
          if (consent != true) return;
          action = 'acknowledge';
        }
      }
      String? text;
      if (action == 'message' || action == 'update') {
        if (!mounted) return;
        final edit = action == 'update';
        String value = edit ? a['objective'] as String : '';
        text = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(edit ? '修改目标' : '发送指令'),
            content: TextFormField(
              initialValue: value,
              autofocus: true,
              maxLines: 4,
              onChanged: (v) => value = v,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, value.trim()),
                child: const Text('发送'),
              ),
            ],
          ),
        );
        if (text == null || text.isEmpty) return;
      }
      final id = approval ?? a['id'] as String;
      await controller.command(a['root_agent_id'] as String, action, id, text);
    } catch (e) {
      if (mounted) {
        showIosToast(
          context,
          tr('操作失败 {err}', args: {'err': '$e'}),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> details(hsr.Data a) async {
    late final hsr.Data data;
    try {
      data = await controller.details(a['id'] as String);
    } catch (_) {
      if (mounted) {
        showIosToast(context, tr('无法读取任务详情，请重新打开会话。'));
      }
      return;
    }
    if (!mounted) return;
    final status = hsr.AgentStatus.parse(a['status'] as String);
    final command = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .85,
      ),
      builder: (context) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${a['profile_id']} · ${a['model_id']}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text("${a['status']} · 第 ${a['depth']} 层 · v${a['version'] ?? 1}"),
            SelectableText('${a['objective']}\n${a['result_summary'] ?? ''}'),
            if (!status.terminal)
              Wrap(
                spacing: 8,
                children: [
                  for (final item in [
                    ('message', '发送指令'),
                    ('update', '修改目标'),
                    if (status.active) ('pause', '暂停') else ('resume', '恢复'),
                    ('cancel', '取消任务'),
                  ])
                    OutlinedButton(
                      onPressed: () => Navigator.pop(context, item.$1),
                      child: Text(item.$2),
                    ),
                ],
              ),
            for (final group in data.entries)
              ExpansionTile(
                title: Text(group.key),
                children: [
                  for (final row in group.value as List)
                    ListTile(
                      title: SelectableText(
                        (row as Map).entries
                            .where((e) => e.value != null)
                            .map((e) => '${e.key}  ${e.value}')
                            .join('\n'),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
    if (mounted && command != null) await act(a, command);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.showBar) return const SizedBox.shrink();
    final data = snapshot;
    if (data == null) return const SizedBox.shrink();
    final agents = (data['agents'] as List).cast<hsr.Data>();
    final failedRoots = agents.where(
      (a) => a['depth'] == 0 && a['status'] == 'FAILED',
    );
    final rows = agents.where((a) => (a['depth'] as int) > 0).toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final interruptedRoots = agents.where((a) {
      if (a['depth'] != 0 || a['status'] != 'INTERRUPTED') return false;
      final children = rows.where((c) => c['root_agent_id'] == a['id']);
      return children.isNotEmpty &&
          children.every(
            (c) => hsr.AgentStatus.parse(c['status'] as String).terminal,
          );
    }).toList();
    final queue = (data['approvals'] as List).cast<hsr.Data>();
    final count = rows
        .where((a) => hsr.AgentStatus.parse(a['status'] as String).active)
        .length;
    final done = rows.where((a) => a['status'] == 'COMPLETED').length;
    final failed = rows.where((a) => a['status'] == 'FAILED').length;
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => expanded = !expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    expanded ? AppIcons.chevronUp : AppIcons.chevronDown,
                    size: 18,
                  ),
                  Expanded(
                    child: Text(
                      '子任务 $count 运行 · $done 完成 · $failed 失败',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  if (queue.isNotEmpty)
                    Badge(
                      label: Text('${queue.length}'),
                      child: const Icon(AppIcons.shield),
                    ),
                  if (failedRoots.isNotEmpty || interruptedRoots.isNotEmpty)
                    Icon(
                      AppIcons.error,
                      color: colors.error,
                      semanticLabel: '汇总失败',
                    ),
                  const SizedBox(width: 12),
                  Icon(
                    CupertinoIcons.bell,
                    size: 17,
                    color: data['foreground'] == true
                        ? colors.primary
                        : colors.outline,
                    semanticLabel: data['foreground'] == true
                        ? '前台服务运行中'
                        : '前台服务已停止',
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .34,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  if (queue.isNotEmpty) ...[
                    Text(
                      '待审批 · ${queue.length}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final q in queue.take(1))
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SelectableText(
                                '${q['profile_id']} · ${q['agent_id']}\n${q['reason']}\n${q['tool_name']}\n${q['arguments_json']}',
                              ),
                              Wrap(
                                children: [
                                  for (final a in rows.where(
                                    (a) => a['id'] == q['agent_id'],
                                  )) ...[
                                    TextButton(
                                      onPressed: busy
                                          ? null
                                          : () => act(
                                              a,
                                              'deny',
                                              approval: q['id'] as String,
                                            ),
                                      child: const Text('拒绝'),
                                    ),
                                    FilledButton(
                                      onPressed: busy
                                          ? null
                                          : () => act(
                                              a,
                                              'approve',
                                              approval: q['id'] as String,
                                            ),
                                      child: const Text('允许一次'),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  for (final root in interruptedRoots)
                    ListTile(
                      title: const Text('汇总中断'),
                      subtitle: Text(
                        root['objective'] as String,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: FilledButton(
                        onPressed: busy ? null : () => act(root, 'resume'),
                        child: const Text('恢复汇总'),
                      ),
                    ),
                  for (final root in failedRoots)
                    ExpansionTile(
                      title: const Text('汇总失败，查看保留的结果'),
                      subtitle: Text(root['objective'] as String),
                      children: [
                        SelectableText(
                          root['result_summary']?.toString() ?? '暂无汇总',
                        ),
                      ],
                    ),
                  for (final root
                      in rows.map((a) => a['root_agent_id']).toSet())
                    _tree(
                      rows.where((a) => a['root_agent_id'] == root).toList(),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _tree(List<hsr.Data> agents) {
    final done = agents.where((a) => a['status'] == 'COMPLETED').length;
    return Column(
      children: [
        LinearProgressIndicator(
          value: done / agents.length,
          semanticsLabel: '已完成 $done / ${agents.length}',
        ),
        for (final failed in agents.where((a) => a['status'] == 'FAILED'))
          TextButton.icon(
            onPressed: () => details(failed),
            icon: const Icon(AppIcons.error),
            label: Text(
              "查看失败节点 · ${failed['objective']}",
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        for (final a in agents.where(
          (a) =>
              a['depth'] == 1 ||
              !agents.any((b) => b['id'] == a['parent_agent_id']),
        ))
          _node(a, agents),
      ],
    );
  }

  Widget _node(hsr.Data a, List<hsr.Data> agents) {
    final children = agents
        .where((b) => b['parent_agent_id'] == a['id'])
        .toList();
    if (children.isEmpty) return _card(a);
    return Column(
      children: [
        _card(a),
        ExpansionTile(
          key: PageStorageKey(a['id']),
          initiallyExpanded: true,
          title: Text(
            "第 ${(a['depth'] as int) + 1} 层 · ${children.length} 个子任务",
          ),
          childrenPadding: const EdgeInsets.only(left: 16),
          children: [for (final c in children) _node(c, agents)],
        ),
      ],
    );
  }

  Widget _card(hsr.Data a) {
    final state = hsr.AgentStatus.parse(a['status'] as String);
    final color = Theme.of(context).colorScheme;
    final start = DateTime.tryParse(a['started_at']?.toString() ?? '');
    final end =
        DateTime.tryParse(a['completed_at']?.toString() ?? '') ??
        DateTime.now();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () => details(a),
      title: Text(
        '${a['profile_id']} · ${a['objective']}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${a['status']} · ${a['model_id']}\nStep ${a['steps']} · ${a['action'] ?? a['status']} · ${a['token_used']} tokens · ${start == null ? 0 : end.difference(start).inSeconds}s',
        style: TextStyle(
          color: state == hsr.AgentStatus.failed
              ? color.error
              : state == hsr.AgentStatus.waitingApproval
              ? color.primary
              : null,
        ),
      ),
      trailing: state.terminal
          ? const Icon(AppIcons.chevronRight)
          : PopupMenuButton<String>(
              enabled: !busy,
              onSelected: (v) => act(a, v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'message', child: Text('发送指令')),
                const PopupMenuItem(value: 'update', child: Text('修改目标')),
                if (state.active)
                  const PopupMenuItem(value: 'pause', child: Text('暂停'))
                else
                  const PopupMenuItem(value: 'resume', child: Text('恢复')),
                const PopupMenuItem(value: 'cancel', child: Text('取消任务')),
              ],
            ),
    );
  }
}
