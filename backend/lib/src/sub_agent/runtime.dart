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

/// Host tools supply resource identity and effect classification. Neither is
/// accepted from the model. Unknown names are never executable.
class RegisteredTool {
  RegisteredTool(
    this.definition,
    this.invoke, {
    required this.level,
    required this.sideEffect,
    this.path,
  });
  final Tool definition;
  final Future<String> Function(Data, CancelToken) invoke;
  final LockLevel level;
  final bool sideEffect;
  final String Function(Data)? path;
}

class ToolRegistry {
  ToolRegistry(Iterable<RegisteredTool> tools)
    : entries = Map.unmodifiable({
        for (final t in tools) t.definition.name: t,
      }) {
    for (final entry in entries.values) {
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
  final _pausing = <String>{};
  final _timeouts = <String, Timer>{};
  Timer? _heartbeat;
  bool _waiting = false;
  bool _checking = false;
  bool _dirty = false;
  bool _closed = false;
  final _questions = <String>{};
  late final progress = events.EventBus(store, onError: onError);

  Future<Data> handle(String name, Data args) async {
    final parent = root;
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
        final deps = strings('dependencies'),
            criteria = strings('acceptance_criteria'),
            scope = strings('target_scope');
        return store.transaction((r) {
          final id = r.spawnDelegatedTask(
            parentAgentId: parent,
            objective: objective,
            profile: profile,
            provider: provider,
            model: model,
            modelIdentity: identity,
            allowedTools: tools,
            contextSummary: summary,
            dependencies: deps,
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
        return {'ok': true, ...target('task_id')};
      case 'update_subtask':
        final id = target('task_id')['id'] as String;
        final objective = field('new_objective'), reason = field('reason');
        await store.transaction(
          (r) => r.updateTask(parent, id, objective, reason),
        );
        if (await _isRunning(id)) _start(id);
      case 'send_agent_message':
        final id = field('target_agent_id'),
            type = field('message_type'),
            content = field('content');
        final resumed = await store.transaction((r) {
          final waiting = r.agent(id)['status'] == 'WAITING_INPUT';
          r.sendMessage(parent, id, type, content);
          return waiting && type == 'reply';
        });
        if (resumed) {
          _timeouts.remove(id)?.cancel();
          _questions.remove(id);
          if (await _isRunning(id)) _start(id);
        }
      case 'control_agent':
        final id = target('agent_id')['id'] as String;
        await control(id, field('action'), reason: args['reason'] as String?);
      default:
        throw StateError('TOOL_DENIED');
    }
    return {'ok': true};
  }

  /// Called after the parent has committed all tool results in the batch.
  Future<void> suspend() async {
    final parent = root;
    await store.waitForChildren(parent, _owner);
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
      final children = r.children(parent);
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
      final children = await store.transaction((r) {
        final rows = r.scheduleChildren(parent);
        r.claimTree(parent, owner, rows);
        return rows;
      });
      if (children.isEmpty) return;
      for (final child in children) {
        if (child['status'] == 'QUEUED' &&
            child['waiting_dependencies'] != true) {
          _start(child['id'] as String);
        }
      }
      final done = children.every(
        (a) => AgentStatus.parse(a['status'] as String).terminal,
      );
      // Cancellation can be immediate while an atomic write is still draining.
      // Its final journal entry must land before publishing a summary.
      if (done && _actions.isNotEmpty) return;
      final asked = _questions;
      final questions = children
          .where(
            (a) => a['status'] == 'WAITING_INPUT' && !asked.contains(a['id']),
          )
          .toList();
      if (!done && questions.isEmpty) return;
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
      for (final child in r.children(parent)) {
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
        if (cancel) _actions[id]?.cancel('cancelled');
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

  Future<void> control(String id, String action, {String? reason}) async {
    final parent = root;
    final a = await store.transaction((r) => r.agent(id));
    if (a['parent_agent_id'] != parent) throw StateError('INVALID_TASK');
    switch (action) {
      case 'pause':
        _pausing.add(id);
        _models[id]?.cancel('paused');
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
        await store.transaction((r) {
          if (!AgentStatus.parse(r.agent(id)['status'] as String).terminal) {
            r.transition(id, AgentStatus.cancelled);
          }
        });
        _models[id]?.cancel('cancelled');
        _actions[id]?.cancel('cancelled');
      case 'rework':
        await store.transaction((r) => r.rework(parent, id, reason ?? ''));
        await suspend();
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
