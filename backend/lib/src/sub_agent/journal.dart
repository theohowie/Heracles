part of 'store.dart';

extension AgentJournal on AgentRepository {
  void checkScope(String id, Data args) {
    if (!args.containsKey('path')) return;
    final path = workspacePath(args['path'] as String);
    final scope = (snapshot(id)['scope'] as List).cast<String>();
    if (scope.isNotEmpty &&
        !scope.any(
          (base) => base == '.' || path == base || path.startsWith('$base/'),
        )) {
      throw StateError('OUTSIDE_TARGET_SCOPE');
    }
  }

  void _requireRunning(String id) {
    if (agent(id)['status'] != 'RUNNING') throw StateError('NOT_RUNNING');
  }

  bool _charge(
    String id, {
    int tokens = 0,
    int models = 0,
    int tools = 0,
    int elapsedMs = 0,
    double cost = 0,
    bool incurred = false,
  }) {
    final root = agent(id)['root_task_id'];
    if ([
      tokens,
      models,
      tools,
      elapsedMs,
      cost,
    ].any((v) => !v.isFinite || v < 0)) {
      throw ArgumentError('Invalid usage');
    }
    final rows = _rows(
      'SELECT * FROM agent_budgets WHERE root_task_id=? AND (agent_id=? OR agent_id IS NULL)',
      [root, id],
    );
    if (rows.isEmpty) throw StateError('MISSING_BUDGET');
    var withinBudget = true;
    for (final row in rows) {
      for (final (used, limit, delta) in [
        ('token_used', 'token_limit', tokens),
        ('model_call_used', 'model_call_limit', models),
        ('tool_call_used', 'tool_call_limit', tools),
        ('elapsed_time_ms', 'time_limit_ms', elapsedMs),
        ('cost_used_usd', 'cost_limit_usd', cost),
      ]) {
        final max = row[limit] as num?;
        if (max != null && (row[used] as num) + delta > max) {
          if (!incurred) throw StateError('BUDGET_EXCEEDED');
          withinBudget = false;
        }
      }
    }
    _db.execute(
      '''UPDATE agent_budgets SET token_used=token_used+?,model_call_used=model_call_used+?,tool_call_used=tool_call_used+?,elapsed_time_ms=elapsed_time_ms+?,cost_used_usd=cost_used_usd+?,updated_at=? WHERE root_task_id=? AND (agent_id=? OR agent_id IS NULL)''',
      [tokens, models, tools, elapsedMs, cost, _now(), root, id],
    );
    return withinBudget;
  }

  List<Data> steps(String id) => _rows(
    'SELECT * FROM agent_steps WHERE agent_id=? ORDER BY step_index',
    [id],
  );

  int reserveModelCall(String id) {
    _requireRunning(id);
    final root = agent(id)['root_task_id'];
    final rows = _rows(
      '''SELECT token_limit-token_used AS remaining, elapsed_time_ms>=time_limit_ms AS timed_out,
      cost_used_usd>=cost_limit_usd AS spent FROM agent_budgets
      WHERE root_task_id=? AND (agent_id=? OR agent_id IS NULL)''',
      [root, id],
    );
    var remaining = 0x7fffffff;
    for (final row in rows) {
      final tokens = row['remaining'] as int?;
      if (tokens != null && tokens < remaining) remaining = tokens;
      if (remaining <= 0 || row['timed_out'] == 1 || row['spent'] == 1) {
        throw StateError('BUDGET_EXCEEDED');
      }
    }
    _charge(id, models: 1);
    event(id, 'MODEL_REQUESTED');
    return remaining;
  }

  /// Validate at the point of mutation, after argument decoding and any
  /// earlier calls in the same response may have yielded to a user edit.
  bool applyCurrent(String id, int version, void Function() action) {
    final row = agent(id);
    if (row['status'] != 'RUNNING' || row['version'] != version) return false;
    action();
    return true;
  }

  int? recordResponse(
    String id,
    int version,
    String content,
    List<Data> calls,
    int input,
    int output,
    int elapsedMs, [
    int totalTokens = 0,
  ]) {
    final current = agent(id);
    if (input < 0 || output < 0 || totalTokens < 0) {
      throw ArgumentError('negative usage');
    }
    // A provider may report only total_tokens. A reply already received is
    // billable even when it overshot the limit or the objective has changed.
    final rates = snapshot(id)['rates'] as List?;
    double cost = 0;
    if (rates != null) {
      final prompt = rates[0] as num, completion = rates[1] as num;
      final extra = totalTokens - input - output;
      cost =
          (input * prompt +
              output * completion +
              (extra > 0
                  ? extra * (prompt > completion ? prompt : completion)
                  : 0)) /
          1000000;
      if (input + output + totalTokens == 0) event(id, 'MISSING_USAGE');
    }
    final withinBudget = _charge(
      cost: cost,
      id,
      tokens: totalTokens > input + output ? totalTokens : input + output,
      elapsedMs: elapsedMs,
      incurred: true,
    );
    if (current['status'] != 'RUNNING') return null;
    if (!withinBudget) {
      event(id, 'BUDGET_EXCEEDED');
      if (current['depth'] != 0) {
        transition(id, AgentStatus.failed, summary: 'BUDGET_EXCEEDED');
      }
      return null;
    }
    if (current['version'] != version) {
      // The provider still charged for this reply. Keep its usage, but keep
      // stale instructions and tool arguments out of subsequent prompts.
      event(id, 'STALE_RESPONSE_DISCARDED', {'version': version});
      return null;
    }
    final step = _insertStep(id, 'assistant', content, calls, input, output);
    if (current['depth'] != 0 && calls.isEmpty) {
      // Keep this instruction in the same checkpoint as the plain reply.
      // A restart between turns must not silently drop the correction.
      _insertStep(
        id,
        'user',
        '上一条纯文本尚未提交。请调用 submit_task_result 提交结构化结果，'
            '填写 status、summary、evidence 和 artifacts。没有交付物时 artifacts 用空数组。',
        null,
        0,
        0,
      );
    }
    return step;
  }

  int recordStep(
    String id,
    String role,
    String content, {
    List<Data>? calls,
    int input = 0,
    int output = 0,
    int elapsedMs = 0,
    double cost = 0,
  }) {
    _requireRunning(id);
    if (input < 0 || output < 0) throw ArgumentError('negative usage');
    _charge(
      id,
      tokens: input + output,
      models: role == 'assistant' ? 1 : 0,
      elapsedMs: elapsedMs,
      cost: cost,
    );
    return _insertStep(id, role, content, calls, input, output);
  }

  int _insertStep(
    String id,
    String role,
    String content,
    List<Data>? calls,
    int input,
    int output,
  ) {
    final index =
        _db.select(
              'SELECT COALESCE(MAX(step_index),0)+1 AS n FROM agent_steps WHERE agent_id=?',
              [id],
            ).single['n']
            as int;
    _db.execute('INSERT INTO agent_steps VALUES(?,?,?,?,?,?,?,?,?)', [
      _id(),
      id,
      index,
      role,
      content,
      calls == null ? null : jsonEncode(calls),
      input,
      output,
      _now(),
    ]);
    event(id, 'STEP', {'index': index, 'role': role});
    return index;
  }

  String beginTool(
    String id,
    int index,
    String callId,
    String name,
    Data args, {
    required bool sideEffect,
    String? approvalId,
    String? replacementKey,
  }) {
    _requireRunning(id);
    checkScope(id, args);
    if (sideEffect && uncertainWrites(id).isNotEmpty) {
      throw StateError('CONFIRM_WRITE_REQUIRED');
    }
    if (_rows('SELECT id FROM agent_steps WHERE agent_id=? AND step_index=?', [
      id,
      index,
    ]).isEmpty) {
      throw StateError('INVALID_STEP');
    }
    final key = jsonEncode([id, callId]);
    if (_rows('SELECT id FROM tool_executions WHERE idempotency_key=?', [
      key,
    ]).isNotEmpty) {
      throw StateError('DUPLICATE_CALL');
    }
    if (sideEffect || !(snapshot(id)['tools'] as List).contains(name)) {
      consumeApproval(id, approvalId, name, args);
    }
    _charge(id, tools: 1);
    final execution = _id();
    _db.execute(
      """INSERT INTO tool_executions(id,idempotency_key,agent_id,step_index,tool_name,is_side_effect,arguments_json,status,started_at)
 VALUES(?,?,?,?,?,?,?,'RUNNING',?)""",
      [
        execution,
        key,
        id,
        index,
        name,
        sideEffect ? 1 : 0,
        jsonEncode(args),
        _now(),
      ],
    );
    event(id, 'TOOL_STARTED', {
      'name': name,
      'execution': execution,
      if (replacementKey != null) 'replacement_key': replacementKey,
    });
    return execution;
  }

  void finishTool(
    String id,
    String execution,
    String result, {
    bool failed = false,
    String? replacementKey,
  }) {
    _db.execute(
      "UPDATE tool_executions SET status=?,output_text=?,error_message=?,completed_at=? WHERE agent_id=? AND id=? AND status='RUNNING'",
      [
        failed ? 'FAILED' : 'SUCCEEDED',
        failed ? null : result,
        failed ? result : null,
        _now(),
        id,
        execution,
      ],
    );
    if (_db.updatedRows != 1) throw StateError('UNKNOWN_OR_FINISHED_CALL');
    event(id, 'TOOL_FINISHED', {
      'execution': execution,
      'failed': failed,
      if (replacementKey != null) 'replacement_key': replacementKey,
    });
  }

  void updateTask(String parent, String id, String objective, String reason) {
    final a = agent(id);
    if (a['parent_agent_id'] != parent ||
        objective.trim().isEmpty ||
        AgentStatus.parse(a['status'] as String).terminal) {
      throw StateError('INVALID_TASK');
    }
    final parentTask = agent(parent)['task_id'] as String;
    final hash = objectiveHash(
      parentTask,
      objective,
      (snapshot(id)['scope'] as List).cast<String>(),
    );
    if (_rows(
      "SELECT id FROM agent_tasks WHERE parent_task_id=? AND objective_hash=? AND id<>? AND status NOT IN ('FAILED','CANCELLED')",
      [parentTask, hash, a['task_id']],
    ).isNotEmpty) {
      throw StateError('DUPLICATE_TASK');
    }
    final version = (a['version'] as int) + 1;
    final now = _now();
    _db.execute(
      'UPDATE agent_tasks SET version=?,objective=?,objective_hash=?,updated_at=? WHERE id=?',
      [version, objective, hash, now, a['task_id']],
    );
    _db.execute('INSERT INTO task_versions VALUES(?,?,?,?,?,?,?)', [
      _id(),
      a['task_id'],
      version,
      objective,
      reason,
      parent,
      now,
    ]);
    expireApprovals(id);
    if (a['status'] == 'WAITING_APPROVAL' || a['status'] == 'WAITING_INPUT') {
      transition(id, AgentStatus.running);
    }
    event(id, 'TASK_UPDATED', {'version': version, 'reason': reason});
  }

  // Task version alone cannot distinguish consecutive questions or approvals
  // within one version. Use the persistent transition event as the wait token.
  String? activeWait(String id) =>
      _rows(
            """SELECT e.id FROM agent_instances a JOIN agent_events e
    ON e.agent_id=a.id AND e.event_type=a.status
    WHERE a.id=? AND a.status IN ('WAITING_INPUT','WAITING_APPROVAL')
    ORDER BY e.sequence DESC LIMIT 1""",
            [id],
          ).firstOrNull?['id']
          as String?;

  void expireWait(String id, AgentStatus status, String waitId) {
    if (agent(id)['status'] == status.sql && activeWait(id) == waitId) {
      transition(id, AgentStatus.failed, summary: '${status.sql}_TIMEOUT');
    }
  }

  List<Data> messages(String id) => _rows(
    'SELECT * FROM agent_messages WHERE to_agent_id=? OR from_agent_id=? ORDER BY sequence',
    [id, id],
  );

  void sendAgentMessage({
    required String fromAgentId,
    required String toAgentId,
    required String type,
    required String content,
    String? messageId,
  }) {
    // Reserved records can only originate in their corresponding state transitions.
    if (const {
          'result',
          'denied',
          'rework',
          'previous_result',
        }.contains(type.trim().toLowerCase()) ||
        content.trim().isEmpty ||
        type.trim().isEmpty) {
      throw StateError('INVALID_MESSAGE');
    }
    sendMessage(fromAgentId, toAgentId, type, content, messageId: messageId);
  }

  void sendMessage(
    String from,
    String to,
    String type,
    String content, {
    String? messageId,
  }) {
    final sender = agent(from), receiver = agent(to);
    if (sender['parent_agent_id'] != to &&
        receiver['parent_agent_id'] != from) {
      throw StateError('UNRELATED_AGENT');
    }
    final root = sender['root_task_id'];
    final key = messageId == null ? _id() : jsonEncode([from, to, messageId]);
    if (_rows('SELECT id FROM agent_messages WHERE id=?', [key]).isNotEmpty) {
      return;
    }
    final now = _now();
    _db.execute(
      """INSERT INTO agent_messages(id,root_task_id,from_agent_id,to_agent_id,sequence,message_type,content,status,created_at,delivered_at)
 SELECT ?,?,?,?,COALESCE(MAX(sequence),0)+1,?,?,'DELIVERED',?,? FROM agent_messages WHERE root_task_id=?""",
      [key, root, from, to, type, content, now, now, root],
    );
    event(to, 'MESSAGE', {'message_id': key});
    if (type == 'reply' &&
        receiver['parent_agent_id'] == from &&
        receiver['status'] == 'WAITING_INPUT') {
      transition(to, AgentStatus.running);
    }
  }
}
