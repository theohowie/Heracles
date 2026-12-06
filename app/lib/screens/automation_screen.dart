// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **V0.4 自动化任务页**（2026-11-02，对应 #4/T1）。
//
// 真实通道（`AgentBridge.saveAutomationTasks / loadAutomationTasks`）：
//   · 保存成功后**重新读回**再渲染（不许乐观假成功）；
//   · 失败显示原因；
//   · **语义红线（后端 §12）**：到点写"待执行"标记；App 没打开时只提醒，
//     下次打开/回到 App 时再执行 ⇒ 页面文案照这条写，不许写"到点自动执行"。
//   · **调度只支持固定间隔**：后端本轮只注册 interval 闹钟 ⇒ cron 入口**置灰**
//     且写明未实现（允许填 cron 会得到一条永远不跑的任务，静默忽略更糟）。
//
// load/save 可注入（测试用），默认走 AgentBridge。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../services/agent_bridge.dart';
import '../widgets/automation_task_sheet.dart';
import '../services/settings_controller.dart';
import '../services/automation_schedule_math.dart';
import '../models/settings.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/elastic_switch.dart';

import 'package:heracles/i18n/l10n.dart';

class AutomationScreen extends StatefulWidget {
  const AutomationScreen({super.key, this.load, this.save});

  final Future<String> Function()? load;
  final Future<bool> Function(String tasksJson)? save;

  @override
  State<AutomationScreen> createState() => _AutomationScreenState();
}

class _AutomationScreenState extends State<AutomationScreen> {
  late final AgentBridge _bridge = AgentBridge();
  late final Future<String> Function() _load =
      widget.load ?? () => _bridge.loadAutomationTasks();
  late final Future<bool> Function(String) _save =
      widget.save ?? (j) => _bridge.saveAutomationTasks(j);

  List<Map<String, dynamic>> _tasks = const <Map<String, dynamic>>[];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final raw = await _load();
      final decoded = raw.trim().isEmpty ? const <dynamic>[] : jsonDecode(raw);
      final list = <Map<String, dynamic>>[];
      if (decoded is List) {
        for (final e in decoded) {
          if (e is Map) list.add(e.cast<String, dynamic>());
        }
      }
      if (!mounted) return;
      setState(() {
        _tasks = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取自动化任务失败：$e';
      });
    }
  }

  // ===== 新建 / 编辑任务（2026-12-02 用户定的新模型）=====
  //
  // 表单本体在 `widgets/automation_task_sheet.dart`（可单测）：名称、让它做什么、
  // 工作区、模型、执行时间（每天/每周/每月/按间隔）、有效期（留空＝长期）、
  // 每次运行开新会话（可选）。
  Future<void> _openTaskForm({Map<String, dynamic>? initial}) async {
    if (_busy) return;
    final workspaces = await _workspaces();
    final providers = await _providers();
    if (!mounted) return;
    final task = await showAutomationTaskSheet(
      context,
      workspaces: workspaces,
      providers: providers,
      defaultWorkspacePath: _defaultWorkspacePath(workspaces),
      initial: initial,
    );
    if (!mounted || task == null) return;
    final id = task['id'];
    final next = <Map<String, dynamic>>[
      for (final m in _tasks)
        if (m['id'] != id) m,
      task,
    ];
    await _persist(next);
  }

  /// 已登记工作区 → `[{path,name}]`（供表单选择；读取失败返回空表）。
  Future<List<Map<String, dynamic>>> _workspaces() async {
    try {
      final raw = await _bridge.listWorkspaces();
      return [
        for (final m in raw)
          if (((m['path'] as String?) ?? '').isNotEmpty)
            {
              'path': m['path'],
              'name': (m['name'] as String?) ?? (m['path'] as String),
            },
      ];
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// 可选模型：已配置（有 Key）的 provider。
  Future<List<ModelProviderConfig>> _providers() async {
    try {
      final settings = await SettingsController.load();
      return [
        for (final p in settings.value.providers)
          if (p.apiKey.trim().isNotEmpty || p.isOfficialAccount) p,
      ];
    } catch (_) {
      return const <ModelProviderConfig>[];
    }
  }

  /// 默认工作区（内置 app-workspace）优先；没有就第一个。
  String? _defaultWorkspacePath(List<Map<String, dynamic>> ws) {
    for (final w in ws) {
      final p = (w['path'] as String?) ?? '';
      if (p.endsWith('/app-workspace')) return p;
    }
    return ws.isEmpty ? null : (ws.first['path'] as String?);
  }

  Future<void> _persist(List<Map<String, dynamic>> next) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await _save(jsonEncode(next));
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _busy = false;
          _error = '保存失败：后端拒绝或通道不可用（未写入）';
        });
        return;
      }
      // 保存成功后**重新读回**再渲染（不乐观假成功）
      await _reload();
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '保存失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('自动化任务')),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            key: const Key('automation-add'),
            icon: const Icon(Icons.add),
            onPressed: _busy ? null : () => unawaited(_openTaskForm()),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.md, HSpace.lg, HSpace.xl),
        children: [
          if (_loading)
            const Center(
                child: Padding(
                    padding: EdgeInsets.all(16),
                    child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)))),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!,
                  key: const Key('automation-error'),
                  style: TextStyle(fontSize: kBodySize, color: h.accent)),
            ),
          if (!_loading && _tasks.isEmpty && _error == null)
            Container(
              key: const Key('automation-empty'),
              padding: const EdgeInsets.symmetric(
                  horizontal: HSpace.lg, vertical: HSpace.xl),
              decoration: BoxDecoration(
                color: h.surfaceAlt,
                borderRadius: BorderRadius.circular(HRadius.xl),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.schedule_outlined, size: 36, color: h.textFaint),
                  const SizedBox(height: HSpace.sm),
                  Text(tr('还没有自动化任务'),
                      style: TextStyle(fontSize: kBodySize, color: h.textDim)),
                  const SizedBox(height: HSpace.md),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 10),
                    color: h.text,
                    borderRadius: BorderRadius.circular(HRadius.md),
                    onPressed: _busy ? null : () => unawaited(_openTaskForm()),
                    child: Text(
                      tr('新建任务'),
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w600,
                        color: h.bg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          for (final t in _tasks)
            // ★ 2026-12-02（用户报「自动化任务逻辑错误」）：
            //   原来列表行是**只读的 ListTile** —— 建完就再也改不了：想停一条
            //   任务没有开关、想删一条没有入口（`enabled` 恒为 true）。
            //   现在每行 = 标题 + 周期/上次结果 + **启用开关** + 删除。
            //   ★ 2026-12-02：点行体打开**编辑**（同一张表单，initial 预填）。
            IosTap(
              key: Key('automation-${t['id']}'),
              onTap: () => unawaited(_openTaskForm(initial: t)),
              child: Container(
              margin: const EdgeInsets.only(bottom: HSpace.sm),
              padding: const EdgeInsets.fromLTRB(
                  HSpace.md, HSpace.sm, HSpace.sm, HSpace.sm),
              decoration: BoxDecoration(
                color: h.surface,
                borderRadius: BorderRadius.circular(HRadius.md + 2),
                border: Border.all(color: h.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          (t['title'] as String?) ?? tr('未命名'),
                          key: Key('automation-title-${t['id']}'),
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _subtitleOf(t),
                          key: Key('automation-sub-${t['id']}'),
                          style: TextStyle(
                              fontSize: kBodySize, color: h.textDim),
                        ),
                      ],
                    ),
                  ),
                  ElasticSwitch(
                    key: Key('automation-switch-${t['id']}'),
                    value: (t['enabled'] as bool?) ?? true,
                    onChanged: _busy
                        ? null
                        : (v) => unawaited(_toggleTask(t, v)),
                  ),
                  IconButton(
                    key: Key('automation-delete-${t['id']}'),
                    icon: Icon(AppIcons.trash,
                        size: 18, color: h.textFaint),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_deleteTask(t)),
                  ),
                ],
              ),
            ),
            ),
        ],
      ),
    );
  }

  /// 行副标题：周期 + 上次运行结果（失败给原因，不假装成功）。
  String _subtitleOf(Map<String, dynamic> t) {
    // 2026-12-02：任务模型变了（每天/每周/每月/按间隔 + 有效期），
    // 人话由 `automationScheduleLabel` 统一产出；这里再拼「工作区 + 上次结果」。
    final parts = <String>[automationScheduleLabel(t)];
    final ws = (t['workspacePath'] as String?) ?? '';
    if (ws.isNotEmpty) {
      parts.add(ws.split('/').where((s) => s.isNotEmpty).lastOrNull ?? ws);
    }
    final last = t['lastRun'];
    if (last is Map) {
      final ok = last['ok'] == true;
      final ts = (last['ts'] as num?)?.toInt() ?? 0;
      final when = ts > 0 ? DateTime.fromMillisecondsSinceEpoch(ts) : null;
      final hhmm = when == null
          ? ''
          : '${when.hour.toString().padLeft(2, '0')}:'
              '${when.minute.toString().padLeft(2, '0')}';
      if (ok) {
        parts.add('上次 $hhmm 成功');
      } else {
        final err = (t['lastError'] as String?)?.trim() ?? '';
        parts.add(err.isEmpty ? '上次 $hhmm 失败' : '失败：$err');
      }
    }
    return parts.join(' · ');
  }

  /// 启用 / 停用一条任务（真的落库；停用后不会再排闹钟）。
  Future<void> _toggleTask(Map<String, dynamic> t, bool enabled) async {
    final id = t['id'];
    final next = [
      for (final m in _tasks)
        if (m['id'] == id) {...m, 'enabled': enabled} else m,
    ];
    await _persist(next);
  }

  /// 删除一条任务。
  Future<void> _deleteTask(Map<String, dynamic> t) async {
    final id = t['id'];
    final next = [
      for (final m in _tasks)
        if (m['id'] != id) m,
    ];
    await _persist(next);
  }
}
