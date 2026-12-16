part of 'store.dart';

/// Decisions are bound to immutable invocation details, never to a role.
extension ApprovalQueueManager on AgentRepository {
  // Called under the path lock, in the same transaction as beginTool.
  // Tree-local sequence numbers cannot order writes from other sessions.
  // Compare journal insertion order instead. Both edges matter when the
  // approval was requested during a write or a write failed after touching disk.
  bool replacementChanged(String id, String approvalId, String key) {
    final requested = _rows(
      """SELECT rowid AS position FROM agent_events
         WHERE root_task_id=? AND agent_id=? AND event_type='APPROVAL_REQUESTED'
         AND json_extract(payload,'\$.approval_id')=? ORDER BY sequence DESC LIMIT 1""",
      [agent(id)['root_task_id'], id, approvalId],
    ).firstOrNull;
    if (requested == null) throw StateError('STALE_APPROVAL');
    return _rows(
      """SELECT 1 FROM agent_events WHERE rowid>?
         AND event_type IN ('TOOL_STARTED','TOOL_FINISHED')
         AND json_extract(payload,'\$.replacement_key')=? LIMIT 1""",
      [requested['position'], key],
    ).isNotEmpty;
  }

  String requestApproval(
    String id,
    String tool,
    Data args,
    String reason, {
    Duration timeout = const Duration(seconds: 120),
  }) {
    final a = agent(id);
    checkScope(id, args);
    if (tool == 'run_shell_command' &&
        (snapshot(id)['scope'] as List).isNotEmpty) {
      throw StateError('OUTSIDE_TARGET_SCOPE');
    }
    if (a['status'] != 'RUNNING' ||
        tool.trim().isEmpty ||
        timeout <= Duration.zero) {
      throw StateError('INVALID_APPROVAL');
    }
    final key = _id();
    _db.execute(
      """INSERT INTO agent_approvals VALUES(?,?,?,?,?,?,'PENDING',?,?)""",
      [
        key,
        id,
        a['version'],
        tool,
        jsonEncode(args),
        reason,
        _now(),
        DateTime.now().toUtc().add(timeout).toIso8601String(),
      ],
    );
    transition(id, AgentStatus.waitingApproval);
    event(id, 'APPROVAL_REQUESTED', {'approval_id': key});
    return key;
  }

  List<Data> pendingApprovals(String session) => _rows(
    """SELECT q.*,a.profile_id FROM agent_approvals q JOIN agent_instances a ON q.agent_id=a.id WHERE a.session_id=? AND q.status='PENDING' AND a.status='WAITING_APPROVAL' ORDER BY q.rowid""",
    [session],
  );

  void resolveApproval(String session, String key, {required bool approved}) {
    final rows = _rows(
      "SELECT * FROM agent_approvals WHERE id=? AND status='PENDING'",
      [key],
    );
    if (rows.isEmpty) throw StateError('STALE_APPROVAL');
    final row = rows.single;
    final id = row['agent_id'] as String;
    final a = agent(id);
    if (a['session_id'] != session ||
        a['status'] != 'WAITING_APPROVAL' ||
        a['version'] != row['task_version']) {
      throw StateError('STALE_APPROVAL');
    }
    if (!DateTime.parse(row['expires_at'] as String).isAfter(DateTime.now())) {
      transition(id, AgentStatus.failed, summary: 'APPROVAL_TIMEOUT');
      return;
    }
    _db.execute('UPDATE agent_approvals SET status=? WHERE id=?', [
      approved ? 'APPROVED' : 'REJECTED',
      key,
    ]);
    transition(id, AgentStatus.running);
    event(id, 'APPROVAL_RESOLVED', {'approval_id': key, 'approved': approved});
  }

  void expireApprovals(String id) {
    _db.execute(
      "UPDATE agent_approvals SET status='EXPIRED' WHERE agent_id=? AND status IN ('PENDING','APPROVED')",
      [id],
    );
  }

  void consumeApproval(
    String id,
    String? key,
    String tool,
    Data args, {
    bool superseded = false,
  }) {
    _db.execute(
      """UPDATE agent_approvals SET status=? WHERE id=? AND agent_id=? AND status='APPROVED' AND task_version=? AND tool_name=? AND arguments_json=? AND expires_at>?""",
      [
        superseded ? 'EXPIRED' : 'CONSUMED',
        key,
        id,
        agent(id)['version'],
        tool,
        jsonEncode(args),
        _now(),
      ],
    );
    if (_db.updatedRows != 1) throw StateError('APPROVAL_REQUIRED');
  }
}
