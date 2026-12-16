import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../agent/subagent_roles.dart';
import 'agent_manager.dart';
import 'events.dart' as events;
import 'meta_tools.dart';
import 'models.dart';
import 'resources.dart';
import 'store.dart';

part 'executor.dart';

enum _LockStop { revised }

/// Host tools supply resource identity and effect classification. Neither is
/// accepted from the model. Unknown names are never executable.
class RegisteredTool {
  RegisteredTool(
    this.definition,
    this.invoke, {
    required this.level,
    required this.sideEffect,
    this.path,
    this.replacesFile = false,
  });
  final Tool definition;
  final Future<String> Function(Data, CancelToken) invoke;
  final LockLevel level;
  final bool sideEffect;
  /// Replaces the entire file using content prepared before taking the lock.
  final bool replacesFile;
  final String Function(Data)? path;
}

class ToolRegistry {
  ToolRegistry(Iterable<RegisteredTool> tools)
    : entries = Map.unmodifiable({
        for (final t in tools) t.definition.name: t,
      }) {
    for (final entry in entries.values) {
      if (entry.replacesFile &&
          (entry.level != LockLevel.pathExclusive || !entry.sideEffect)) {
        throw ArgumentError('File replacement requires a locked side effect');
      }
      if (entry.level == LockLevel.pathExclusive && entry.path == null) {
        throw ArgumentError('Path resolver required');
      }
      if (entry.sideEffect && entry.level == LockLevel.none) {
        throw ArgumentError('Side effects require a lock');
      }
    }
  }
  final Map<String, RegisteredTool> entries;
}

typedef WakeParent =
    Future<void> Function(
      String session,
      String root,
      List<Data> children,
      List<Data> messages,
    );

class SubAgentRuntime {
  SubAgentRuntime({
    required this.store,
    required this.root,
    required this.session,
    required this.client,
    required this.config,
    required this.registry,
    required this.onWake,
    required this.onError,
    this.providerKey,
    this.roleModels = const {},
    this.defaultIdentity,
    this.timeout = const Duration(seconds: 120),
  });
  final SubAgentStore store;
  final String root, session;
  final String? providerKey;
  final Map<String, RoleModel> roleModels;
  final String? defaultIdentity;
  final LLMClient client;
  final ModelConfig config;
  final ToolRegistry registry;
  final WakeParent onWake;
  final void Function(Object, StackTrace) onError;
  final Duration timeout;
  static final locks = ResourceLockManager();
  static final limiter = ProviderRateLimiter();
  final _owner = const Uuid().v4();
  final _loops = <String, Future<void>>{};
  final _approvedActions = <String, Future<void>>{};
  final _models = <String, CancelToken>{};
  final _actions = <String, CancelToken>{};
  // Waiting for exclusive access is interruptible. Once a tool starts, pause
  // waits for the atomic operation and its journal entry to finish together.
  final _waitingForLock = <String, int>{};
  final _pausing = <String>{};
  final _timeouts = <String, Timer>{};
  final _restartAfterWait = <String>{};
  Timer? _heartbeat;
  bool _waiting = false;
  final _staged = <String>{};
  int _dispatching = 0;

  /// Hold a new chat batch until the parent has committed its tool results.
  /// Older siblings may still finish while a new batch is being prepared.
  Future<Data> stageDelegation(Data args) async {
    if (_closed || (_checking && !_waiting)) throw StateError('ROOT_CLOSED');
    _dispatching++;
    try {
      final result = await handle('delegate_task', args);
      _staged.add(result['agent_id'] as String);
      return result;
    } finally {
      _dispatching--;
      if (_dispatching == 0 && _staged.isEmpty && _waiting) await _schedule();
    }
  }

  Future<bool> abortDispatch() async {
    final parent = root, ids = _staged.toSet();
    final closed = await store.transaction((r) {
      final children = r.children(parent);
      for (final a in children) {
        if (ids.contains(a['id']) &&
            !AgentStatus.parse(a['status'] as String).terminal) {
          r.transition(
            a['id'] as String,
            AgentStatus.cancelled,
            summary: '派发轮次取消',
          );
        }
      }
      if (children.any((a) => !ids.contains(a['id']))) return false;
      if (r.agent(parent)['status'] == 'RUNNING') {
        r.transition(parent, AgentStatus.cancelled);
      }
      return true;
    });
    _staged.removeAll(ids);
    if (closed) {
      await close();
    } else {
      await _schedule();
    }
    return closed;
  }

  bool _checking = false;
  bool _dirty = false;
  bool _closed = false;
  final _questions = <String>{};
  late final progress = events.EventBus(store, onError: onError);

  Future<Data> handle(String name, Data args) => _handle(root, name, args);

  Future<Data> replyToQuestion(String id, String waitId, String text) =>
      _handle(root, 'send_agent_message', {
        'target_agent_id': id,
        'message_type': 'reply',
        'content': text,
      }, expectedWait: waitId);

  void _resumeWait(String id) {
    _timeouts.remove(id)?.cancel();
    _questions.remove(id);
    // A UI edit or reply may commit before the requesting loop has unwound.
    if (_loops.containsKey(id)) {
      _restartAfterWait.add(id);
    } else {
      _start(id);
    }
  }

  Future<Data> intervene(String id, String name, Data args) async {
    final a = await store.getAgent(id);
    if (a['root_agent_id'] != root || id == root) {
      throw StateError('INVALID_TASK');
    }
    if (name == 'send_agent_message' && args['target_agent_id'] == id ||
        name == 'update_subtask' && args['task_id'] == a['task_id']) {
      return _handle(a['parent_agent_id'] as String, name, args);
    }
    throw StateError('INVALID_TASK');
  }

  Future<Data> _handle(
    String parent,
    String name,
    Data args, {
    int? version,
    String? expectedWait,
  }) async {
    final policies = {
      for (final entry in registry.entries.entries)
        entry.key: entry.value.sideEffect,
    };
    final targets = await store.transaction((r) => r.children(parent));
    String field(String key) => args[key] as String;
    List<String> strings(String key) =>
        (args[key] as List? ?? []).cast<String>();
    Data target(String key) => targets.singleWhere(
      (a) => a[key == 'agent_id' ? 'id' : key] == field(key),
      orElse: () => throw StateError('INVALID_TASK'),
    );
    switch (name) {
      case 'delegate_task':
        final profile = field('profile_id');
        final tools = strings('allowed_tools');
        if (!SubAgentRole.values.any((role) => role.id == profile) ||
            tools.any(
              (t) =>
                  !policies.containsKey(t) ||
                  (profile != 'coder' && policies[t]!),
            )) {
          throw StateError('DELEGATION_NOT_ALLOWED');
        }
        final objective = field('objective'),
            summary = field('context_summary');
        final selected = roleModels[profile];
        final provider = selected?.config.provider.name,
            model = selected?.config.modelName,
            identity = selected?.identity ?? defaultIdentity;
        final priority = args['priority'] as int? ?? 0,
            policy = args['failure_policy'] as String? ?? 'SKIP_DOWNSTREAM';
        final deps = strings('dependencies'),
            criteria = strings('acceptance_criteria'),
            scope = strings('target_scope');
        return store.transaction((r) {
          if (version != null && r.agent(parent)['version'] != version) {
            throw StateError('STALE_VERSION');
          }
          final siblings = r.children(parent, creationOrder: true);
          final resolved = deps.map((dep) {
            if (!dep.startsWith('@')) return dep;
            final i = int.tryParse(dep.substring(1));
            if (i == null || i < 1 || i > siblings.length) {
              throw StateError('INVALID_TASK');
            }
            return siblings[i - 1]['task_id'] as String;
          }).toList();
          final id = r.spawnDelegatedTask(
            priority: priority,
            failurePolicy: policy,
            parentAgentId: parent,
            objective: objective,
            profile: profile,
            provider: provider,
            model: model,
            modelIdentity: identity,
            allowedTools: tools,
            contextSummary: summary,
            dependencies: resolved,
            acceptanceCriteria: criteria,
            targetScope: scope,
          );
          return <String, Object?>{
            'ok': true,
            'agent_id': id,
            'task_id': r.agent(id)['task_id'],
          };
        });
      case 'query_subtask_status':
        return {'ok': true, ...target('task_id')}..remove('wait_id');
      case 'update_subtask':
        final id = target('task_id')['id'] as String;
        final objective = field('new_objective'), reason = field('reason');
        final deps = args.containsKey('dependencies')
            ? strings('dependencies')
            : null;
        final previous = await store.transaction((r) {
          if (version != null && r.agent(parent)['version'] != version) {
            return null;
          }
          final task = r.agent(id);
          if (deps != null) r.setDependencies(parent, id, deps);
          r.updateTask(parent, id, objective, reason);
          return (task['status'], task['version']);
        });
        if (previous == null) throw StateError('STALE_VERSION');
        // A queued call is still at a safe checkpoint. Leave an atomic call
        // that already acquired its lock alone until its result is journaled.
        if (_waitingForLock[id] == previous.$2) {
          _actions[id]?.cancel(_LockStop.revised);
        }
        if (previous.$1 == 'WAITING_APPROVAL' ||
            previous.$1 == 'WAITING_INPUT') {
          _resumeWait(id);
        } else if (await _isRunning(id)) {
          _start(id);
        }
      case 'send_agent_message':
        final id = field('target_agent_id'),
            type = field('message_type'),
            content = field('content');
        if (!targets.any((a) => a['id'] == id)) {
          if (expectedWait != null) {
            return {'ok': false, 'error': 'STALE_REPLY'};
          }
          throw StateError('UNRELATED_AGENT');
        }
        final resumed = await store.transaction((r) {
          final waiting = r.agent(id)['status'] == 'WAITING_INPUT';
          if (type == 'reply' &&
              (expectedWait != null || version != null) &&
              (waiting
                  ? r.activeWait(id) != expectedWait
                  : expectedWait != null)) {
            return null;
          }
          if (version != null && r.agent(parent)['version'] != version) {
            return false;
          }
          r.sendAgentMessage(
            fromAgentId: parent,
            toAgentId: id,
            type: type,
            content: content,
          );
          return waiting && type == 'reply';
        });
        if (resumed == null) return {'ok': false, 'error': 'STALE_REPLY'};
        if (resumed) _resumeWait(id);
      case 'control_agent':
        final id = target('agent_id')['id'] as String;
        await control(
          id,
          field('action'),
          reason: args['reason'] as String?,
          cascade: args['cascade'] != false,
        );
      default:
        throw StateError('TOOL_DENIED');
    }
    return {'ok': true};
  }

  /// Called after the parent has committed all tool results in the batch.
  Future<void> suspend() async {
    final parent = root;
    await store.waitForChildren(parent, _owner);
    _staged.clear();
    _waiting = true;
    _heartbeat ??= Timer.periodic(
      const Duration(seconds: 30),
      (_) => _renew().catchError(onError),
    );
    await _schedule();
  }

  Future<void> _renew() async {
    final parent = root, owner = _owner;
    await store.transaction((r) {
      final children = r.descendants(parent);
      if (!r.claimTree(parent, owner, children)) return;
      for (final child in children) {
        if (AgentStatus.parse(child['status'] as String).active) {
          r.renewLease(child['id'] as String, owner);
        }
      }
    });
  }

  Future<void> _schedule() async {
    if (!_waiting || _closed) return;
    if (_checking) {
      _dirty = true;
      return;
    }
    _checking = true;
    try {
      final parent = root, owner = _owner;
      final asked = _questions;
      final (tree, failures) = await store.transaction((r) {
        final rows = r.scheduleTree(parent);
        r.claimTree(parent, owner, rows);
        final failed = <String>{
          for (final id in [
            parent,
            for (final row in rows) row['id'] as String,
          ])
            if (r.needsFailureWake(id)) id,
        };
        if (failed.contains(parent)) r.event(parent, 'FAILURE_HANDLED');
        return (rows, failed);
      });
      if (_dispatching > 0) return;
      final children = tree
          .where((a) => a['parent_agent_id'] == parent)
          .toList();
      if (children.isEmpty) return;
      for (final child in tree) {
        final id = child['id'] as String;
        if (_staged.contains(id)) continue;
        final sub = tree.where((a) => a['parent_agent_id'] == id).toList();
        final ready = sub.every(
          (a) => AgentStatus.parse(a['status'] as String).terminal,
        );
        final asking = sub.any(
          (a) => a['status'] == 'WAITING_INPUT' && !asked.contains(a['id']),
        );
        if (child['waiting_dependencies'] != true &&
            (ready || asking || failures.contains(id)) &&
            (child['status'] == 'QUEUED' ||
                (child['status'] == 'RUNNING' && sub.isNotEmpty))) {
          _start(id);
        }
      }
      final done = children.every(
        (a) => AgentStatus.parse(a['status'] as String).terminal,
      );
      // Cancellation can be immediate while an atomic write is still draining.
      // Its final journal entry must land before publishing a summary.
      if (done && (_actions.isNotEmpty || _staged.isNotEmpty)) return;

      final questions = children
          .where(
            (a) => a['status'] == 'WAITING_INPUT' && !asked.contains(a['id']),
          )
          .toList();
      if (!done && questions.isEmpty && !failures.contains(parent)) return;
      for (final child in questions) {
        _questions.add(child['id'] as String);
      }
      final messages = await store.transaction((r) => r.messages(parent));
      if (done) _waiting = false;
      try {
        await onWake(session, parent, children, messages);
      } finally {
        // Rework calls suspend() again. Keep its lease renewal alive.
        if (!_waiting) {
          _heartbeat?.cancel();
          _heartbeat = null;
        }
      }
    } finally {
      _checking = false;
      if (_dirty) {
        _dirty = false;
        await _schedule();
      }
    }
  }

  Future<bool> _isRunning(String id) async =>
      (await store.getAgent(id))['status'] == 'RUNNING';
  void _start(String id) {
    if (_closed || !_waiting) return;
    if (_loops.containsKey(id) ||
        _approvedActions.containsKey(id) ||
        _pausing.contains(id)) {
      return;
    }
    _loops[id] = _execute(id)
        .catchError(onError)
        .whenComplete(() async {
          _loops.remove(id);
          if (_restartAfterWait.remove(id)) _start(id);
          await _schedule();
        })
        .catchError(onError);
  }

  /// Notify every sibling before waiting on any one checkpoint. One atomic
  /// write may need to drain, but unrelated streams should stop immediately.
  Future<void> controlAll({required bool cancel}) async {
    final parent = root;
    final ids = await store.transaction((r) {
      final ids = <String>[];
      for (final child in r.descendants(parent).reversed) {
        final state = AgentStatus.parse(child['status'] as String);
        if (state.terminal || (!cancel && !state.active)) continue;
        final id = child['id'] as String;
        ids.add(id);
        if (cancel) r.transition(id, AgentStatus.cancelled);
      }
      return ids;
    });
    if (!cancel) _pausing.addAll(ids);
    try {
      for (final id in ids) {
        _timeouts.remove(id)?.cancel();
        _questions.remove(id);
        _models[id]?.cancel(cancel ? 'cancelled' : 'paused');
        if (cancel || _waitingForLock.containsKey(id)) {
          _actions[id]?.cancel(cancel ? 'cancelled' : 'paused');
        }
      }
      if (!cancel) {
        await Future.wait<void>([
          for (final id in ids) ...[?_loops[id], ?_approvedActions[id]],
        ]);
        await store.transaction((r) {
          for (final id in ids) {
            final state = AgentStatus.parse(r.agent(id)['status'] as String);
            if (state.active) r.transition(id, AgentStatus.paused);
          }
        });
      }
    } finally {
      if (!cancel) _pausing.removeAll(ids);
    }
    await _schedule();
  }

  Future<void> control(
    String id,
    String action, {
    String? reason,
    bool cascade = true,
  }) async {
    final a = await store.getAgent(id);
    if (a['root_agent_id'] != root || id == root) {
      throw StateError('INVALID_TASK');
    }
    final parent = a['parent_agent_id'] as String;
    switch (action) {
      case 'pause':
        _pausing.add(id);
        _questions.remove(id);
        _models[id]?.cancel('paused');
        if (_waitingForLock.containsKey(id)) _actions[id]?.cancel('paused');
        try {
          await _loops[id];
          await _approvedActions[id];
          await store.transaction((r) {
            final status = AgentStatus.parse(r.agent(id)['status'] as String);
            if (status.active) r.transition(id, AgentStatus.paused);
          });
        } finally {
          _pausing.remove(id);
        }
      case 'resume':
        await store.transaction((r) => r.transition(id, AgentStatus.queued));
      case 'cancel':
        final ids = await store.transaction((r) {
          if (!cascade &&
              r
                  .children(id)
                  .any(
                    (a) => !AgentStatus.parse(a['status'] as String).terminal,
                  )) {
            throw StateError('CHILDREN_PENDING');
          }
          final ids = r.descendants(id).map((a) => a['id'] as String).toList();
          if (!AgentStatus.parse(r.agent(id)['status'] as String).terminal) {
            r.transition(id, AgentStatus.cancelled);
          }
          return [...ids, id];
        });
        for (final key in ids) {
          _timeouts.remove(key)?.cancel();
          _models[key]?.cancel('cancelled');
          _actions[key]?.cancel('cancelled');
        }
      case 'rework':
        await store.transaction((r) => r.rework(parent, id, reason ?? ''));
        if (parent == root) await suspend();
      default:
        throw StateError('INVALID_ACTION');
    }
    _timeouts.remove(id)?.cancel();
    await _schedule();
  }

  Future<void> close() async {
    _closed = true;
    _heartbeat?.cancel();
    for (final timer in _timeouts.values) {
      timer.cancel();
    }
    for (final token in [..._models.values, ..._actions.values]) {
      token.cancel('closing');
    }
    await Future.wait([..._loops.values, ..._approvedActions.values]);
    await progress.close();
  }
}
