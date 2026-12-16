part of 'runtime.dart';

Future<Data> _decode(String text) =>
    Isolate.run(() => jsonDecode(text) as Data);

extension AgentExecutor on SubAgentRuntime {
  Future<ModelMessage> _generate(
    String id,
    String provider,
    List<LLMMessage> messages,
    List<Tool> tools,
    CancelToken token,
    RoleModel? selected,
    ModelConfig requestConfig,
  ) => SubAgentRuntime.limiter.run(
    selected?.providerKey ?? providerKey ?? provider,
    requestConfig.maxTokens!,
    () async {
      final chunks = await (selected?.client ?? client).stream(
        messages,
        tools: tools,
        modelConfig: requestConfig,
        cancelToken: token,
      );
      final buffer = ModelMessageAccumulator();
      var count = 0;
      await for (final chunk in chunks) {
        if (token.isCancelled) throw token.cancelError!;
        if (chunk.controlMessage?.controlFlag == StreamingControlFlag.retry) {
          buffer.reset();
          count = 0;
        }
        if (chunk.modelMessage != null) {
          buffer.add(chunk.modelMessage!);
          progress.progress(id, {'chunk': ++count});
        }
      }
      if (buffer.isEmptyResponse) throw StateError('EMPTY_RESPONSE');
      return buffer.toModelMessage(requestConfig.model);
    },
    store: store,
    cancel: token,
  );
  Future<void> _execute(String id) async {
    final owner = _owner, tree = root, approvalTimeout = timeout;
    try {
      final info = await store.transaction((r) {
        final a = r.agent(id);
        if (a['root_agent_id'] != tree || id == tree) {
          throw StateError('INVALID_TASK');
        }
        if (a['status'] == 'QUEUED' &&
            r
                .scheduleChildren(a['parent_agent_id'] as String)
                .any(
                  (c) =>
                      c['id'] == id &&
                      (c['waiting_dependencies'] == true ||
                          c['status'] != 'QUEUED'),
                )) {
          return null;
        }
        if (!['QUEUED', 'RUNNING'].contains(a['status'])) return null;
        r.renewLease(id, owner);
        if (a['status'] == 'QUEUED') r.transition(id, AgentStatus.running);
        final prefix = r.snapshot(id);
        return (
          a['model_provider'] as String,
          (prefix['tools'] as List).cast<String>(),
          a['profile_id'] as String,
          prefix['model_identity'] as String?,
          a['parent_agent_id'] as String,
          a['can_delegate'] == 1,
        );
      });
      if (info == null) return;
      final (provider, allowed, profile, identity, parent, canDelegate) = info;
      final selected = identity == null ? null : roleModels[profile];
      if (identity != null &&
          identity != (selected?.identity ?? defaultIdentity)) {
        throw StateError('MODEL_BINDING_CHANGED');
      }
      final tools = [
        for (final t in allowed) registry.entries[t]!.definition,
        ...metaTools(
          root: false,
          canDelegate: canDelegate,
          handle: (_, _) async =>
              throw StateError('Use authenticated dispatcher'),
        ),
      ];
      while (!_closed && !_pausing.contains(id)) {
        final token = _models[id] = CancelToken();
        final input = await store.transaction((r) {
          if (r.agent(id)['status'] != 'RUNNING') return null;
          if (r.uncertainWrites(id).isNotEmpty) {
            r.transition(id, AgentStatus.interrupted);
            return null;
          }
          final sub = r.children(id);
          final failFast = r.needsFailureWake(id);
          if (failFast) r.event(id, 'FAILURE_HANDLED');
          if (sub.any(
                (c) => !AgentStatus.parse(c['status'] as String).terminal,
              ) &&
              !failFast &&
              !sub.any((c) => c['status'] == 'WAITING_INPUT')) {
            r.event(id, 'WAITING_SUBAGENTS');
            return null;
          }
          final remaining = r.reserveModelCall(id);
          return (
            r.agent(id)['version'],
            r.buildContext(id),
            remaining,
            {
              for (final child in sub)
                if (child['wait_id'] != null)
                  child['id'] as String: child['wait_id'] as String,
            },
          );
        });
        if (input == null || token.isCancelled) return;
        final watch = Stopwatch()..start();
        final version = input.$1 as int;
        final ModelMessage response;
        try {
          response = await _generate(
            id,
            provider,
            input.$2,
            tools,
            token,
            selected,
            capOutput(selected?.model ?? config, input.$3),
          );
        } catch (_) {
          if (!token.isCancelled &&
              (await store.getAgent(id))['version'] != version) {
            continue;
          }
          rethrow;
        }
        await progress.flush();
        _models.remove(id);
        if (token.isCancelled || _closed || _pausing.contains(id)) return;
        final calls = response.functionCalls.map((c) => c.toJson()).toList();
        final content = response.textOutput ?? '';
        final inTokens = response.usage?.promptTokens ?? 0,
            outTokens = response.usage?.completionTokens ?? 0;
        final ms = watch.elapsedMilliseconds,
            total = response.usage?.totalTokens ?? 0;
        final step = await store.transaction(
          (r) => r.recordResponse(
            id,
            version,
            content,
            calls,
            inTokens,
            outTokens,
            ms,
            total,
          ),
        );
        if (step == null) continue;
        if (calls.isEmpty) continue;
        for (final call in response.functionCalls) {
          if (_closed || _pausing.contains(id)) return;
          final current = await store.transaction((r) => r.agent(id));
          if (current['status'] != 'RUNNING') return;
          if (current['version'] != version) break;
          final args = await _decode(call.arguments);
          final name = call.name;
          if (!tools.any((t) => t.name == name)) {
            throw StateError('TOOL_DENIED');
          }
          switch (name) {
            case 'delegate_task':
            case 'control_agent':
            case 'update_subtask':
            case 'query_subtask_status':
              try {
                await _handle(id, name, args, version: version);
              } on StateError catch (e) {
                if (e.message == 'STALE_VERSION') break;
                rethrow;
              }
            case 'submit_task_result':
              if (await store.transaction(
                (r) => r
                    .children(id)
                    .any(
                      (c) => !AgentStatus.parse(c['status'] as String).terminal,
                    ),
              )) {
                return;
              }
              if (await store.transaction(
                (r) =>
                    r.applyCurrent(id, version, () => r.submitResult(id, args)),
              )) {
                return;
              }
            case 'request_parent_input':
              final blocking = args['blocking'] != false;
              final asked = await store.transaction((r) {
                final applied = r.applyCurrent(id, version, () {
                  r.sendMessage(
                    id,
                    parent,
                    'question',
                    args['question'] as String,
                  );
                  if (blocking) r.transition(id, AgentStatus.waitingInput);
                });
                return applied && blocking ? r.activeWait(id) : null;
              });
              if (asked != null) {
                _timeout(id, AgentStatus.waitingInput, asked);
                return;
              }
            case 'send_agent_message':
              if (args['target_agent_id'] != parent) {
                if (!canDelegate) {
                  // Preserve the address check. A mistaken target receives
                  // nothing, and the model gets a bounded chance to correct.
                  await store.transaction(
                    (r) => r.applyCurrent(id, version, () {
                      r.event(id, 'MESSAGE_REJECTED', {
                        'reason': 'UNRELATED_AGENT',
                      });
                      r.recordStep(
                        id,
                        'user',
                        '消息未发送：目标不是直接父代理。提交任务结果请调用 submit_task_result，不要猜测代理 ID。',
                      );
                    }),
                  );
                  break;
                }
                await _handle(
                  id,
                  name,
                  args,
                  version: version,
                  expectedWait: input.$4[args['target_agent_id']],
                );
                break;
              }
              await store.transaction(
                (r) => r.applyCurrent(
                  id,
                  version,
                  () => r.sendAgentMessage(
                    fromAgentId: id,
                    toAgentId: parent,
                    type: args['message_type'] as String,
                    content: args['content'] as String,
                  ),
                ),
              );
            default:
              final escalation = name == 'request_permission_escalation';
              final tool = escalation ? args['tool_name'] as String : name;
              final params = escalation ? args['arguments'] as Data : args;
              final entry = registry.entries[tool];
              if (entry == null) throw StateError('TOOL_DENIED');
              if (escalation || entry.sideEffect) {
                final reason = escalation
                    ? '${args['reason']} · ${args['resource_scope']}'
                    : '确认执行 $tool';
                final requested = await store.transaction((r) {
                  final applied = r.applyCurrent(
                    id,
                    version,
                    () => r.requestApproval(
                      id,
                      tool,
                      params,
                      reason,
                      timeout: approvalTimeout,
                    ),
                  );
                  return applied ? r.activeWait(id) : null;
                });
                if (requested == null) break;
                _timeout(id, AgentStatus.waitingApproval, requested);
                return;
              }
              await _invoke(id, step, call.id, tool, params, version);
          }
        }
      }
    } catch (e) {
      if (e is StateError && e.message == 'LEASE_LOST') return;
      if (!_closed && !_pausing.contains(id)) {
        final message = e.toString();
        await store.transaction((r) {
          if (r.agent(id)['status'] == 'RUNNING') {
            r.transition(id, AgentStatus.failed, summary: message);
          }
        });
      }
    } finally {
      _models.remove(id);
    }
  }

  void _timeout(String id, AgentStatus status, String waitId) {
    _timeouts.remove(id)?.cancel();
    _timeouts[id] = Timer(timeout, () {
      store
          .failTimeout(id, status, waitId)
          .then((_) => _schedule())
          .catchError(onError);
    });
  }

  Future<void> resolveApproval(String key, {required bool approved}) async {
    final sid = session, parent = root;
    final info = await store.transaction((r) {
      final request = r
          .pendingApprovals(sid)
          .singleWhere((a) => a['id'] == key);
      final id = request['agent_id'] as String;
      if (r.agent(id)['root_agent_id'] != parent || id == parent) {
        throw StateError('UNRELATED_AGENT');
      }
      r.resolveApproval(sid, key, approved: approved);
      if (r.agent(id)['status'] != 'RUNNING') return null;
      if (!approved) {
        r.sendMessage(
          r.agent(id)['parent_agent_id'] as String,
          id,
          'denied',
          '用户已拒绝操作，不得重试该操作。',
        );
      }
      return (id, request, r.steps(id).last['step_index'] as int);
    });
    if (info == null) {
      await _schedule();
      return;
    }
    final (id, request, step) = info;
    _timeouts.remove(id)?.cancel();
    await _loops[id];
    if (approved) {
      final args = await _decode(request['arguments_json'] as String);
      final invocation = _invoke(
        id,
        step,
        key,
        request['tool_name'] as String,
        args,
        request['task_version'] as int,
        approval: key,
      );
      _approvedActions[id] = invocation;
      try {
        await invocation;
      } catch (e) {
        if (await _isRunning(id)) {
          await store.failRunning(id, e.toString());
          await _schedule();
        }
        return;
      } finally {
        _approvedActions.remove(id);
        if (!await _isRunning(id)) await _schedule();
      }
    }
    if (!_pausing.contains(id) && await _isRunning(id)) _start(id);
  }

  Future<void> _invoke(
    String id,
    int step,
    String call,
    String name,
    Data args,
    int version, {
    String? approval,
  }) async {
    final entry = registry.entries[name]!;
    final sideEffect = entry.sideEffect;
    if (_closed || _pausing.contains(id)) return;
    final token = _actions[id] = CancelToken();
    _waitingForLock[id] = version;
    try {
      final current = await store.getAgent(id);
      if (current['status'] != 'RUNNING' || current['version'] != version) {
        return;
      }
      final path = entry.path?.call(args);
      final replacementKey = entry.replacesFile
          ? ResourceLockManager.pathDigest(path!)
          : null;
      await SubAgentRuntime.locks.protect(
        entry.level,
        () async {
          _waitingForLock.remove(id);
          if (_closed || _pausing.contains(id) || token.isCancelled) return;
          final (execution, waitId) = await store.begin(
            id,
            step,
            call,
            name,
            args,
            sideEffect,
            approval,
            version,
            replacementKey,
            timeout,
          );
          if (waitId != null) _timeout(id, AgentStatus.waitingApproval, waitId);
          if (execution == null) return;
          String output;
          try {
            output = await entry.invoke(args, token);
          } catch (e) {
            final message = e.toString();
            await store.finish(id, execution, message, true, replacementKey);
            return;
          }
          await store.finish(id, execution, output, false, replacementKey);
        },
        store: store,
        priority: current['priority'] as int,
        path: path,
        cancel: token,
        onExpiry: () => token.cancel('lease expired'),
      );
    } on DioException catch (error) {
      if (!CancelToken.isCancel(error) ||
          (!_pausing.contains(id) && error.error != _LockStop.revised)) {
        rethrow;
      }
    } finally {
      _waitingForLock.remove(id);
      _actions.remove(id);
    }
  }
}

extension _Commands on SubAgentStore {
  Future<void> failRunning(String id, String message) => transaction((r) {
    if (r.agent(id)['status'] == 'RUNNING') {
      r.transition(id, AgentStatus.failed, summary: message);
    }
  });
  Future<void> waitForChildren(String id, String owner) => transaction((r) {
    r.renewLease(id, owner);
    r.event(id, 'WAITING_SUBAGENTS');
  });
  Future<void> failTimeout(String id, AgentStatus status, String waitId) =>
      transaction((r) => r.expireWait(id, status, waitId));
  Future<(String?, String?)> begin(
    String id,
    int step,
    String call,
    String name,
    Data args,
    bool effect,
    String? approval,
    int version,
    String? replacementKey,
    Duration timeout,
  ) => transaction((r) {
    final agent = r.agent(id);
    if (agent['version'] != version || agent['status'] != 'RUNNING') {
      return (null, null);
    }
    if (replacementKey != null &&
        approval != null &&
        r.replacementChanged(id, approval, replacementKey)) {
      r.consumeApproval(id, approval, name, args, superseded: true);
      r.event(id, 'WRITE_CONFLICT', {'approval_id': approval});
      r.requestApproval(
        id,
        name,
        args,
        '申请后已有子代理尝试写入同一路径。继续会覆盖当前文件，请核对最新内容后再决定。',
        timeout: timeout,
      );
      return (null, r.activeWait(id));
    }
    final execution = r.beginTool(
      id,
      step,
      call,
      name,
      args,
      sideEffect: effect,
      approvalId: approval,
      replacementKey: replacementKey,
    );
    return (execution, null);
  });
  Future<void> finish(
    String id,
    String execution,
    String output,
    bool failed,
    String? replacementKey,
  ) => transaction(
    (r) => r.finishTool(
      id,
      execution,
      output,
      failed: failed,
      replacementKey: replacementKey,
    ),
  );
}
