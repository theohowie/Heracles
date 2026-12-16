part of 'store.dart';

extension RecoveryManager on SubAgentStore {
  /// Commands that need no worker. Recheck ownership and status in the same
  /// transaction so a concurrent resume cannot race an offline edit.
  Future<void> editStoppedTask(
    String root,
    String child,
    String sid,
    String? workspace,
    String action,
    String? text, {
    String reason = '用户修改',
  }) => transaction((r) {
    final parent = r.agent(root), task = r.agent(child);
    if (parent['session_id'] != sid ||
        task['root_agent_id'] != root ||
        child == root ||
        !const {'PAUSED', 'INTERRUPTED'}.contains(task['status']) ||
        r._rows(
          'SELECT 1 FROM root_sessions WHERE root_agent_id=? AND workspace=?',
          [root, workspace],
        ).isEmpty) {
      throw StateError('RECOVERY_CONTEXT_MISMATCH');
    }
    switch (action) {
      case 'cancel':
        r.transition(child, AgentStatus.cancelled);
        if (r
            .children(root)
            .every((a) => AgentStatus.parse(a['status'] as String).terminal)) {
          r.transition(root, AgentStatus.cancelled);
        }
      case 'update':
        r.updateTask(
          task['parent_agent_id'] as String,
          child,
          text ?? '',
          reason,
        );
      case 'message':
        if (text == null || text.trim().isEmpty) throw ArgumentError('消息不能为空');
        r.sendMessage(task['parent_agent_id'] as String, child, 'reply', text);
      default:
        throw ArgumentError('未知操作');
    }
  });

  Future<Data> recoveryInfo(String root, String sid) => transaction((r) {
    r.interruptExpired(DateTime.now());
    return r
        ._rows(
          '''SELECT s.workspace,s.provider_key,a.model_id,t.objective FROM root_sessions s
 JOIN agent_instances a ON a.id=s.root_agent_id JOIN agent_tasks t ON t.id=a.task_id
 WHERE a.id=? AND a.session_id=?''',
          [root, sid],
        )
        .single;
  });

  Future<String?> pendingSummary(String root) => transaction((r) {
    final raw = r._rows(
      "SELECT payload FROM agent_events WHERE agent_id=? AND event_type='SUMMARY_PREPARED' ORDER BY sequence DESC LIMIT 1",
      [root],
    ).firstOrNull;
    return raw == null
        ? null
        : (jsonDecode(raw['payload'] as String) as Data)['text'] as String;
  });

  Future<void> checkpointSummary(String root, String text) => transaction((r) {
    final node = r.agent(root);
    if (node['depth'] != 0 ||
        node['status'] != 'RUNNING' ||
        r
            .children(root)
            .any((c) => !AgentStatus.parse(c['status'] as String).terminal)) {
      throw StateError('SUMMARY_NOT_READY');
    }
    r.event(root, 'SUMMARY_PREPARED', {'text': text});
  });

  Future<void> recover(
    String root,
    String child,
    String sid,
    String workspace,
    String providerKey,
    String model,
    bool acknowledge, {
    String? defaultIdentity,
    Map<String, String> roleIdentities = const {},
    bool summaryOnly = false,
    String? publishedSummary,
  }) => transaction((r) {
    r.interruptExpired(DateTime.now());
    final a = r.agent(root), b = r.agent(child);
    if (a['session_id'] != sid ||
        a['model_id'] != model ||
        b['root_agent_id'] != root ||
        (child == root) != summaryOnly ||
        r._rows(
          'SELECT root_agent_id FROM root_sessions WHERE root_agent_id=? AND workspace=? AND provider_key=?',
          [root, workspace, providerKey],
        ).isEmpty) {
      throw StateError('RECOVERY_CONTEXT_MISMATCH');
    }
    if (!['INTERRUPTED', 'PAUSED'].contains(b['status'])) {
      throw StateError('NOT_INTERRUPTED');
    }
    final rootIdentity = r.snapshot(root)['model_identity'];
    if (summaryOnly) {
      if (rootIdentity != null && rootIdentity != defaultIdentity) {
        throw StateError('MODEL_BINDING_CHANGED');
      }
      final children = r.children(root);
      if (a['status'] != 'INTERRUPTED' ||
          children.isEmpty ||
          children.any(
            (c) => !AgentStatus.parse(c['status'] as String).terminal,
          )) {
        throw StateError('SUMMARY_NOT_READY');
      }
      r.transition(root, AgentStatus.queued);
      r.transition(root, AgentStatus.running);
      if (publishedSummary != null) {
        r.event(root, 'SUMMARY_ALREADY_PUBLISHED');
        r.transition(root, AgentStatus.completed, summary: publishedSummary);
      }
      return;
    }
    final childIdentity = r.snapshot(child)['model_identity'];
    final selected = roleIdentities[b['profile_id']] ?? defaultIdentity;
    if ((rootIdentity != null && rootIdentity != defaultIdentity) ||
        (childIdentity != null && childIdentity != selected)) {
      throw StateError('MODEL_BINDING_CHANGED');
    }
    if (r.uncertainWrites(child).isNotEmpty) {
      if (!acknowledge) throw StateError('CONFIRM_WRITE_REQUIRED');
      r._db.execute(
        """UPDATE tool_executions SET status='REJECTED',error_message='执行状态未知。禁止自动重放，先只读核实。',completed_at=? WHERE agent_id=? AND is_side_effect=1 AND status IN ('PENDING','RUNNING')""",
        [_now(), child],
      );
      r.event(child, 'UNCERTAIN_WRITE_ACKNOWLEDGED');
    }
    if (['INTERRUPTED', 'PAUSED'].contains(a['status'])) {
      r.transition(root, AgentStatus.queued);
      r.transition(root, AgentStatus.running);
    } else if (a['status'] != 'RUNNING') {
      throw StateError('ROOT_CLOSED');
    }
    var ancestor = b['parent_agent_id'] as String;
    while (ancestor != root) {
      final node = r.agent(ancestor);
      if (node['status'] != 'RUNNING' && node['status'] != 'QUEUED') {
        throw StateError('RESUME_PARENT_FIRST');
      }
      ancestor = node['parent_agent_id'] as String;
    }
    r.transition(child, AgentStatus.queued);
  });
}

extension RootBinding on AgentRepository {
  void bindRoot(String id, String workspace, String providerKey) {
    _db.execute('INSERT INTO root_sessions VALUES(?,?,?)', [
      id,
      workspace,
      providerKey,
    ]);
  }
}
