import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:heracles_backend/sub_agent.dart' as hsr;

import 'session_store.dart';
import 'settings_controller.dart';
import 'device_capabilities.dart';
import 'search_config_service.dart';
import '../models/settings.dart';

BackendConfig _modelConfig(ModelProviderConfig provider, String model) {
  final limit = provider.effectiveMaxOutputTokensOf(model);
  final window = provider.effectiveContextWindowOf(model);
  return BackendConfig(
    apiKey: provider.apiKey,
    baseUrl: provider.baseUrl,
    modelName: model,
    maxOutputTokens: limit > 0 ? limit : ContractModel.maxOutputTokens,
    modelWindowTokens: window > 0 ? window : ContractModel.defaultWindowTokens,
    provider: switch (provider.protocol) {
      ProviderProtocol.anthropic => BackendProvider.anthropic,
      ProviderProtocol.openaiResponses => BackendProvider.openAiResponses,
      ProviderProtocol.openaiChat => BackendProvider.openAiCompatible,
    },
  );
}

/// Both chat engines use the same host-selected provider and model overrides.
Map<SubAgentRole, hsr.RoleModel> resolveRoleModels(AppSettings settings) {
  final result = <SubAgentRole, hsr.RoleModel>{};
  for (final entry in settings.subAgentModelOverrides.entries) {
    final key = entry.key.trim().toLowerCase();
    final role = SubAgentRole.values.where((r) => r.id == key).firstOrNull;
    final raw = entry.value.trim();
    final split = raw.indexOf('::');
    if (role == null || split <= 0) continue;
    final providerId = raw.substring(0, split).trim();
    final model = raw.substring(split + 2).trim();
    if (providerId.isEmpty || model.isEmpty) continue;
    final provider = settings.providers
        .where(
          (p) =>
              p.id == providerId &&
              p.baseUrl.trim().isNotEmpty &&
              (p.apiKey.trim().isNotEmpty || AppSettings.isLocalConfig(p)),
        )
        .firstOrNull;
    if (provider == null) continue;
    result[role] = hsr.RoleModel(providerId, _modelConfig(provider, model));
  }
  return result;
}

/// Forward only tool arguments and the session binding. Credentials and the
/// executor stay inside the service engine even when chat runs on the UI engine.
class RemoteDelegation {
  RemoteDelegation(this.sid, this.workspace, this.goal);
  final String sid, workspace, goal;
  bool _attempted = false;
  static const _channel = MethodChannel('heracles/command');
  Future<String?> activeContext() async {
    final directory = await _channel.invokeMethod<String>('subAgent.directory');
    if (directory == null || directory.isEmpty) return null;
    return hsr.SubAgentStore(directory).activeContext(sid, workspace);
  }

  Future<hsr.Data> handle(String name, hsr.Data arguments) async {
    if (name == 'delegate_task') _attempted = true;
    final result = await _channel
        .invokeMapMethod<String, dynamic>('subAgent.command', {
          'action': 'meta',
          'session': sid,
          'workspace': workspace,
          'goal': goal,
          'name': name,
          'arguments': arguments,
        });
    if (result?['ok'] != true) {
      throw StateError(result?['error']?.toString() ?? '子代理服务未就绪');
    }
    return result!;
  }

  Future<void> afterTurn({bool cancelled = false}) async {
    if (!_attempted) return;
    final result = await _channel
        .invokeMapMethod<String, dynamic>('subAgent.command', {
          'action': 'suspend',
          'workspace': workspace,
          'session': sid,
          'cancelled': cancelled,
        });
    if (result?['ok'] != true) {
      throw StateError(result?['error']?.toString() ?? '子任务派发失败');
    }
  }
}

/// Runs on the existing service engine. UI engines send commands rather than
/// instantiating another executor for the same tree.
class SubAgentHost {
  static const _channel = MethodChannel('heracles/agent_runtime');
  static final _sessions = <(String, String), hsr.DelegationSession>{};
  static Timer? _ticker;
  static int _last = 0;
  static Future<void> _notifications = Future.value();
  static final _opening = <(String, String), Future<hsr.DelegationSession>>{};

  static Future<hsr.DelegationSession> bind(
    String sid,
    String goal,
    BackendConfig config,
    Capabilities caps,
    SessionStore sessions,
    String providerId,
    Map<SubAgentRole, hsr.RoleModel> roleModels,
  ) async {
    final key = (sessions.workspaceRoot, sid);
    final existing = _sessions[key];
    if (existing != null && !existing.finished && existing.current != null) {
      return existing;
    }
    final dir = await _channel.invokeMethod<String>('subAgent.directory');
    if (dir == null || dir.isEmpty) throw StateError('缺少私有存储目录');
    final store = hsr.SubAgentStore(dir);
    final session = hsr.DelegationSession(
      store: store,
      sid: sid,
      goal: goal,
      workspace: sessions.workspaceRoot,
      providerKey: providerId,
      roleModels: roleModels.map(
        (role, selected) => MapEntry(role.id, selected),
      ),
      config: config,
      registry: hsr.workspaceTools(caps, sessions.workspaceRoot),
      findPublishedSummary: (tree) => sessions.findPublishedSummary(sid, tree),
      append: (tree, text) async {
        final saved = await sessions.appendMessage(sid, {
          'role': 'assistant',
          'text': text,
          'root_task_id': tree,
          'ts': DateTime.now().millisecondsSinceEpoch,
        });
        if (!saved) throw StateError(sessions.lastError ?? '保存汇总失败');
      },
      onError: (error, stack) => debugPrint('子任务异常 ${error.runtimeType}'),
    );
    _sessions[key] = session;
    return session;
  }

  static Future<void> afterTurn(
    hsr.DelegationSession session, {
    bool cancelled = false,
  }) async {
    if (session.current == null) {
      _sessions.removeWhere((_, value) => identical(value, session));
      return;
    }
    if (cancelled || !session.dispatched) {
      await session.afterTurn(cancelled: cancelled);
      if (session.finished) {
        _sessions.removeWhere((_, value) => identical(value, session));
      }
      await _notify();
      return;
    }
    await _notify();
    await session.afterTurn();
    _ticker ??= Timer.periodic(
      const Duration(milliseconds: 750),
      (_) => unawaited(
        _notify().catchError((Object e) {
          debugPrint('更新子任务通知失败 ${e.runtimeType}');
        }),
      ),
    );
  }

  static Future<void> _notify() {
    final next = _notifications.then((_) => _pushCount());
    _notifications = next.catchError((Object _) {});
    return next;
  }

  static Future<void> _pushCount() async {
    var active = 0;
    _sessions.removeWhere((_, s) => s.finished);
    for (final s in _sessions.values.toList()) {
      final runtime = s.current;
      if (runtime == null) continue;
      final agents = await s.store.getAgents(s.sid);
      active += agents
          .where(
            (a) =>
                a['root_agent_id'] == runtime.root &&
                a['id'] != runtime.root &&
                hsr.AgentStatus.parse(a['status'] as String).active,
          )
          .length;
      if (agents.any((a) => a['parent_agent_id'] == runtime.root) &&
          agents
              .where((a) => a['parent_agent_id'] == runtime.root)
              .every(
                (a) => hsr.AgentStatus.parse(a['status'] as String).terminal,
              ) &&
          !s.finished) {
        active++;
      }
    }
    if (active != _last) {
      await _channel.invokeMethod<bool>('subAgent.active', {'count': active});
      _last = active;
    }
    if (_sessions.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  static Future<hsr.DelegationSession> _open(
    String sid,
    String workspace,
    String goal, {
    hsr.Data? info,
  }) async {
    final existing = _sessions[(workspace, sid)];
    if (existing != null && !existing.finished && existing.current != null) {
      return existing;
    }
    final settings = (await SettingsController.load()).value;
    final provider = settings.effectiveProvider;
    if (!settings.multiAgentEnabled ||
        provider == null ||
        !settings.hasUsableProvider ||
        (info != null &&
            (provider.id != info['provider_key'] ||
                provider.model != info['model_id']))) {
      throw StateError('请启用子代理并切换回原模型后恢复');
    }
    final config = _modelConfig(provider, provider.model);
    final caps = buildDeviceCapabilities(
      workspaceRoot: workspace,
      memorySessionId: sid,
      searchEndpoint: (await SearchConfigService().read()).endpoint,
    );
    return bind(
      sid,
      goal,
      config,
      caps,
      SessionStore(workspaceRoot: workspace),
      provider.id,
      resolveRoleModels(settings),
    );
  }

  static Future<void> _recover(Map<String, dynamic> args) async {
    final sid = args['session'] as String, root = args['root'] as String;
    final dir = await _channel.invokeMethod<String>('subAgent.directory');
    final store = hsr.SubAgentStore(dir!);
    final info = await store.recoveryInfo(root, sid);
    final session = await _open(
      sid,
      info['workspace'] as String,
      info['objective'] as String,
      info: info,
    );
    if (session.current != null && session.current!.root != root) {
      throw StateError('当前会话已有活动任务');
    }
    await session.recover(
      root,
      args['id'] as String,
      acknowledge: args['action'] == 'acknowledge',
    );
    await afterTurn(session);
  }

  static Future<Map<String, Object?>> command(Map<String, dynamic> args) async {
    final action = args['action'];
    try {
      if (action == 'meta' || action == 'suspend') {
        final key = (args['workspace'] as String, args['session'] as String);
        if (action == 'suspend') {
          final active = _sessions[key];
          if (active != null) {
            await afterTurn(active, cancelled: args['cancelled'] == true);
          }
          return {'ok': true};
        }
        final session = await (_opening[key] ??=
            _open(key.$2, key.$1, args['goal'] as String).whenComplete(() {
              _opening.remove(key);
            }));
        return await session.handle(
          args['name'] as String,
          Map<String, Object?>.from(args['arguments'] as Map),
        );
      }
      if (action == 'pauseAll' || action == 'cancelAll') {
        final runtimes = _sessions.values
            .where((s) => !s.finished)
            .map((s) => s.current)
            .whereType<hsr.SubAgentRuntime>()
            .toList();
        await Future.wait(
          runtimes.map((r) => r.controlAll(cancel: action == 'cancelAll')),
        );
        await _notify();
        return {'ok': true};
      }
      for (final session in _sessions.values.toList()) {
        final runtime = session.current;
        if (runtime == null) continue;
        if (session.sid != args['session'] || runtime.root != args['root']) {
          continue;
        }
        final id = args['id'] as String;
        if (action == 'acknowledge' ||
            action == 'resume' &&
                (await session.store.getAgent(id))['status'] == 'INTERRUPTED') {
          await session.recover(
            runtime.root,
            id,
            acknowledge: action == 'acknowledge',
          );
          await afterTurn(session);
          return {'ok': true};
        }
        switch (action) {
          case 'approve':
          case 'deny':
            await runtime.resolveApproval(id, approved: action == 'approve');
          case 'message':
            await runtime.intervene(id, 'send_agent_message', {
              'target_agent_id': id,
              'message_type': 'reply',
              'content': args['text'],
            });
          case 'update':
            final agent = await session.store.getAgent(id);
            if (agent['root_agent_id'] != runtime.root) {
              throw StateError('INVALID_TASK');
            }
            await runtime.intervene(id, 'update_subtask', {
              'task_id': agent['task_id'],
              'new_objective': args['text'],
              'reason': args['reason'] ?? '用户修改',
            });
          case 'pause':
          case 'resume':
          case 'cancel':
            await runtime.control(id, action as String);
            // Publish a resumed worker before Android releases the command
            // ticket. Otherwise the service can stop before the next tick.
            await _notify();
          default:
            throw ArgumentError('未知操作');
        }
        return {'ok': true};
      }
      if (action == 'resume' || action == 'acknowledge') {
        await _recover(args);
        return {'ok': true};
      }
      return {'ok': false, 'offline': true, 'error': '请先恢复中断任务'};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }
}

class SubAgentController {
  static const _channel = MethodChannel('heracles/command');
  final String session;
  final hsr.SubAgentStore store;
  final String? workspace;
  SubAgentController(this.session, this.store, {this.workspace});
  static Future<SubAgentController> open(
    String sid, {
    String? workspace,
  }) async {
    final path = await _channel.invokeMethod<String>('subAgent.directory');
    if (path == null || path.isEmpty) throw StateError('无私有存储目录');
    return SubAgentController(
      sid,
      hsr.SubAgentStore(path),
      workspace: workspace,
    );
  }

  Future<void> command(String root, String action, String id, [String? text]) =>
      _send(root, action, id, text);
  Future<void> _send(
    String root,
    String action,
    String id,
    String? text, {
    String reason = '用户修改',
  }) async {
    final response = await _channel
        .invokeMapMethod<String, dynamic>('subAgent.command', {
          'session': session,
          'root': root,
          'action': action,
          'id': id,
          'text': text,
          'reason': reason,
        });
    if (response?['offline'] == true &&
        const {'cancel', 'message', 'update'}.contains(action)) {
      await store.editStoppedTask(
        root,
        id,
        session,
        workspace,
        action,
        text,
        reason: reason,
      );
      return;
    }
    if (response?['ok'] != true) {
      throw StateError(response?['error']?.toString() ?? '操作失败');
    }
  }

  Future<List<hsr.Data>> _rows(String sid, String key) async {
    if (sid != session) throw StateError('INVALID_SESSION');
    return ((await store.dashboard(session, workspace: workspace))[key] as List)
        .cast<hsr.Data>();
  }

  Future<List<hsr.Data>> getAgents(String sid) => _rows(sid, 'agents');
  Future<hsr.Data> getAgent(String id) async =>
      (await getAgents(session)).singleWhere((a) => a['id'] == id);
  Future<List<hsr.Data>> getMessages(String id, {int limit = 50}) async {
    if (limit < 0) throw RangeError.value(limit);
    await getAgent(id);
    final all = await store.getMessages(id);
    return all.length <= limit ? all : all.sublist(all.length - limit);
  }

  Stream<hsr.AgentEvent> watchTaskTree(
    String rootTaskId, {
    int after = 0,
  }) async* {
    await getTaskTree(rootTaskId);
    final bus = hsr.EventBus(
      store,
      onError: (error, stack) => debugPrint('任务事件读取失败 ${error.runtimeType}'),
    );
    try {
      yield* bus.watchTaskTree(rootTaskId, after: after);
    } finally {
      await bus.close();
    }
  }

  Future<List<hsr.Data>> getPendingApprovals(String sid) =>
      _rows(sid, 'approvals');
  Future<List<hsr.Data>> getTaskTreesBySession(String sid) async {
    final all = await getAgents(sid);
    return [
      for (final root in all.where((a) => a['depth'] == 0))
        {
          ...root,
          'children': all
              .where((a) => a['root_agent_id'] == root['id'] && a['depth'] != 0)
              .toList(),
        },
    ];
  }

  Future<hsr.Data> getTaskTree(String rootTaskId) async =>
      (await getTaskTreesBySession(
        session,
      )).singleWhere((a) => a['root_task_id'] == rootTaskId);
  Stream<hsr.AgentEvent> get events async* {
    final cursors = <String, int>{};
    await for (final frame in store.watchDashboard(
      session,
      workspace: workspace,
    )) {
      for (final row in (frame['agents'] as List).cast<hsr.Data>().where(
        (a) => a['depth'] == 0,
      )) {
        final key = row['root_task_id'] as String;
        final after = cursors[key] ?? 0;
        for (final data in await _readEvents(store, key, after)) {
          final event = hsr.AgentEvent.fromRow(data);
          cursors[key] = event.sequence;
          yield event;
        }
      }
    }
  }

  static Future<List<hsr.Data>> _readEvents(
    hsr.SubAgentStore db,
    String key,
    int after,
  ) => db.transaction((r) => r.events(key, after: after));
  Future<String> _root(String id) async =>
      (await getAgents(
            session,
          )).singleWhere((a) => a['id'] == id)['root_agent_id']
          as String;
  Future<void> resolveApproval(String id, {required bool approved}) async {
    final a = (await getPendingApprovals(
      session,
    )).singleWhere((a) => a['id'] == id);
    await command(
      await _root(a['agent_id'] as String),
      approved ? 'approve' : 'deny',
      id,
    );
  }

  Future<void> sendMessage(String id, String content) async =>
      command(await _root(id), 'message', id, content);
  Future<void> updateTask(
    String taskId,
    String objective,
    String reason,
  ) async {
    final agent = (await getAgents(
      session,
    )).singleWhere((a) => a['task_id'] == taskId);
    await _send(
      agent['root_agent_id'] as String,
      'update',
      agent['id'] as String,
      objective,
      reason: reason,
    );
  }

  Future<void> recoverInterruptedTask(String rootTaskId) async {
    final tree = await getTaskTree(rootTaskId);
    final nodes =
        (tree['children'] as List)
            .cast<hsr.Data>()
            .where((a) => a['status'] == 'INTERRUPTED')
            .toList()
          ..sort((a, b) => (a['depth'] as int).compareTo(b['depth'] as int));
    if (nodes.isEmpty &&
        tree['status'] == 'INTERRUPTED' &&
        (tree['children'] as List).every(
          (a) => hsr.AgentStatus.parse(a['status'] as String).terminal,
        )) {
      await resumeAgent(tree['id'] as String);
      return;
    }
    for (final node in nodes) {
      await resumeAgent(node['id'] as String);
    }
  }

  Future<void> pauseAgent(String id) async =>
      command(await _root(id), 'pause', id);
  Future<void> resumeAgent(String id) async =>
      command(await _root(id), 'resume', id);
  Future<void> cancelAgent(String id, {bool cascade = true}) async {
    if (!cascade &&
        (await getAgents(session)).any(
          (a) =>
              a['parent_agent_id'] == id &&
              !hsr.AgentStatus.parse(a['status'] as String).terminal,
        )) {
      throw StateError('CHILDREN_PENDING');
    }
    await command(await _root(id), 'cancel', id);
  }

  Stream<hsr.Data> watch() => store
      .watchDashboard(session, workspace: workspace)
      .asyncMap((data) async {
        final agents = data['agents'] as List;
        if (agents.isNotEmpty) {
          final status = await SubAgentController._channel
              .invokeMapMethod<String, dynamic>('agentBg.status');
          data['foreground'] = status?['serviceRunning'] == true;
        }
        return data;
      });

  Future<hsr.Data> details(String id) =>
      store.details(id, session: session, workspace: workspace);
}
