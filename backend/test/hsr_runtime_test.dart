import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:dio/dio.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:heracles_backend/src/sub_agent/runtime.dart';
import 'package:heracles_backend/src/sub_agent/resources.dart';
import 'package:heracles_backend/src/sub_agent/agent_manager.dart';
import 'package:heracles_backend/src/sub_agent/session.dart';
import 'package:heracles_backend/src/agent/heracles_agent.dart'
    show BackendConfig;
import 'package:heracles_backend/src/sub_agent/store.dart';
import 'package:test/test.dart';
import 'package:heracles_backend/src/capability/capabilities.dart';
import 'package:heracles_backend/src/capability/local_workspace_capability.dart';

Future<void> _interruptBeforeSummary(
  SubAgentStore store,
  String root,
  String child,
) => store.transaction((r) {
  r.bindRoot(root, 'workspace', 'provider');
  r.transition(child, AgentStatus.running);
  r.transition(child, AgentStatus.completed, summary: 'ready');
  r.interruptExpired(DateTime.now().add(const Duration(minutes: 3)));
});

class _Shell implements ShellCapability {
  final ran = <String>[];
  @override
  Future<CapabilityResult> run(
    String command, {
    Duration timeout = const Duration(minutes: 5),
    void Function(String chunk)? onOutput,
  }) async {
    ran.add(command);
    return const CapabilitySuccess('ok');
  }
}

class _Model implements LLMClient {
  _Model(this.respond, {this.reject = false, this.advanced = false});
  final bool reject, advanced;
  final Future<FunctionCall> Function(String, CancelToken) respond;
  @override
  Future<ModelMessage> generate(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    CancelToken? cancelToken,
  }) async {
    if (reject && tools?.first.name == 'control_agent') {
      final candidates =
          tools!.first.parameters['properties']['agent_id']['enum'] as List;
      return ModelMessage(
        model: 'm',
        functionCalls: [
          _call('control_agent', {
            'action': 'rework',
            'agent_id': candidates.first,
            'reason': 'missing proof',
          }),
        ],
      );
    }
    if (tools == null || tools.first.name == 'control_agent') {
      return ModelMessage(
        model: 'm',
        textOutput: 'summary',
        usage: ModelUsage(
          promptTokens: 100,
          completionTokens: 10,
          totalTokens: 110,
        ),
      );
    }
    if (!advanced && tools.any((t) => t.name == 'delegate_task')) {
      throw StateError('recursive tools leaked');
    }
    return ModelMessage(
      model: 'm',
      usage: ModelUsage(
        promptTokens: 100,
        completionTokens: 10,
        totalTokens: 110,
      ),
      functionCalls: [await respond(jsonEncode(messages), cancelToken!)],
    );
  }

  @override
  Future<Stream<StreamingMessage>> stream(
    List<LLMMessage> messages, {
    List<Tool>? tools,
    ToolChoice? toolChoice,
    required ModelConfig modelConfig,
    bool? jsonOutput,
    CancelToken? cancelToken,
  }) async {
    final reply = await generate(
      messages,
      tools: tools,
      modelConfig: modelConfig,
      cancelToken: cancelToken,
    );
    return Stream.value(StreamingMessage(modelMessage: reply));
  }
}

FunctionCall _call(String name, Data args) =>
    FunctionCall(id: 'call', name: name, arguments: jsonEncode(args));
FunctionCall _result() => _call('submit_task_result', {
  'status': 'completed',
  'summary': 'verified',
  'artifacts': [],
  'evidence': ['test'],
});

Future<String> _newRoot(SubAgentStore store, String sid) => store.transaction(
  (r) => r.createRoot(
    session: sid,
    objective: 'goal',
    provider: 'p',
    model: 'm',
    allowedTools: [],
  ),
);

void main() {
  late Directory dir;
  late SubAgentStore store;
  late String root;
  late SubAgentRuntime runtime;
  late List<Object> errors;
  late Completer<List<Data>> done;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('runtime');
    store = SubAgentStore(dir.path);
    root = await store.transaction(
      (r) => r.createRoot(
        session: 's',
        objective: 'goal',
        provider: 'p',
        model: 'm',
        allowedTools: [],
      ),
    );
    errors = [];
    done = Completer<List<Data>>();
  });
  tearDown(() async {
    await runtime.close();
    await dir.delete(recursive: true);
    expect(errors, isEmpty);
  });
  void start(
    _Model model, {
    List<RegisteredTool> tools = const [],
    WakeParent? wake,
  }) {
    runtime = SubAgentRuntime(
      store: store,
      root: root,
      session: 's',
      client: model,
      config: ModelConfig(model: 'm'),
      registry: ToolRegistry(tools),
      onError: (e, st) {
        errors.add(e);
        if (!done.isCompleted) done.completeError(e, st);
      },
      onWake:
          wake ??
          (sid, id, children, messages) async {
            done.complete(children);
          },
    );
  }

  Future<String> spawn(String goal) async {
    final result = await runtime.handle('delegate_task', {
      'objective': goal,
      'profile_id': 'researcher',
      'context_summary': 'brief',
      'allowed_tools': <String>[],
    });
    return result['agent_id'] as String;
  }

  test(
    'depth three delegates and resumes bottom up, root sees only direct output',
    () async {
      root = await store.transaction(
        (r) => r.createRoot(
          session: 's',
          objective: 'recursive',
          provider: 'p',
          model: 'm',
          allowedTools: [],
          maxDepth: 3,
        ),
      );
      final turns = <String>[];
      start(
        _Model((text, _) async {
          turns.add(text);
          if (turns.length <= 2) {
            return _call('delegate_task', {
              'objective': 'nested-${turns.length}',
              'context_summary': 'isolated',
              'profile_id': 'researcher',
              'allowed_tools': [],
            });
          }
          return _result();
        }, advanced: true),
      );
      await spawn('lead');
      await runtime.suspend();
      final direct = await done.future.timeout(const Duration(seconds: 8));
      expect(direct.single['status'], 'COMPLETED', reason: direct.toString());
      expect(turns.length, 5);
      expect(turns[3], contains('verified'));
      expect(turns[4], contains('verified'));
      final key = root;
      final rows = await _tree(store, key);
      expect(rows.map((a) => a['depth']), [1, 2, 3]);
      expect(rows.map((a) => a['status']), everyElement('COMPLETED'));
    },
  );
  test(
    'queued dependency edits reject cycles and partial policy retains failure reason',
    () async {
      start(_Model((text, _) async => _result()));
      final a = await spawn('first');
      final b = await spawn('second');
      final key = root;
      final result = await _dependencies(store, key, a, b);
      expect(result.$1, 'CYCLIC_DEPENDENCY');
      expect(result.$2, isNot(true));
      expect(result.$3, 'CANCELLED');
      expect(result.$4, contains('missing document'));
    },
  );
  test(
    'FAIL_FAST wakes once before slow sibling and once for final aggregation',
    () async {
      final slow = Completer<void>();
      final wakes = <List<String>>[];
      start(
        _Model((text, _) async {
          if (text.contains('upstream')) throw StateError('failed');
          await slow.future.timeout(const Duration(seconds: 5));
          return _result();
        }),
        wake: (_, _, children, _) async {
          wakes.add(children.map((a) => a['status'] as String).toList());
          if (!slow.isCompleted) {
            slow.complete();
          } else {
            done.complete(children);
          }
        },
      );
      await spawn('upstream');
      await runtime.handle('delegate_task', {
        'objective': 'dependent',
        'profile_id': 'researcher',
        'allowed_tools': [],
        'context_summary': '',
        'failure_policy': 'FAIL_FAST',
        'dependencies': ['@1'],
      });
      await spawn('slow');
      await runtime.suspend();
      await done.future.timeout(const Duration(seconds: 9));
      expect(wakes, hasLength(2));
      expect(wakes.first.take(2), ['FAILED', 'CANCELLED']);
      expect(wakes.last.last, 'COMPLETED');
    },
  );
  test(
    'terminal uses host tool validation and device lock classification',
    () async {
      start(_Model((_, _) async => _result()));
      final shell = _Shell();
      final entry = workspaceTools(
        Capabilities(shell: shell),
        dir.path,
      ).entries['run_shell_command']!;
      expect(entry.sideEffect, isTrue);
      expect(entry.level, LockLevel.deviceExclusive);
      await entry.invoke({'command': 'echo hello'}, CancelToken());
      await expectLater(
        entry.invoke({
          'command': 'echo blocked',
          'timeout_seconds': 0,
        }, CancelToken()),
        throwsStateError,
      );
      expect(shell.ran, ['echo hello']);
    },
  );
  test(
    'notification cancel all stops nested stream once and releases every node',
    () async {
      root = await store.transaction(
        (r) => r.createRoot(
          session: 's',
          objective: 'recursive',
          provider: 'p',
          model: 'm',
          allowedTools: [],
          maxDepth: 3,
        ),
      );
      final running = Completer<void>(), cancelled = Completer<void>();
      var turn = 0;
      start(
        _Model((text, token) async {
          if (++turn < 3) {
            return _call('delegate_task', {
              'objective': 'child-$turn',
              'profile_id': 'researcher',
              'context_summary': '',
              'allowed_tools': [],
            });
          }
          running.complete();
          await token.whenCancel;
          cancelled.complete();
          return _result();
        }, advanced: true),
      );
      await spawn('lead');
      await runtime.suspend();
      await running.future.timeout(const Duration(seconds: 6));
      await runtime.controlAll(cancel: true);
      await cancelled.future.timeout(const Duration(seconds: 6));
      await done.future.timeout(const Duration(seconds: 6));
      expect((await _tree(store, root)).map((a) => a['status']), [
        'CANCELLED',
        'CANCELLED',
        'CANCELLED',
      ]);
    },
  );
  test(
    'failed prerequisite cancels its dependent and leaves unrelated work running',
    () async {
      var calls = 0;
      start(
        _Model((text, _) async {
          calls++;
          if (text.contains('upstream')) throw StateError('upstream failed');
          return _result();
        }),
      );
      final first = await spawn('upstream');
      final task = (await store.getAgent(first))['task_id'];
      await runtime.handle('delegate_task', {
        'objective': 'dependent',
        'profile_id': 'researcher',
        'allowed_tools': [],
        'context_summary': '',
        'dependencies': [task],
      });
      await spawn('independent');
      await runtime.suspend();
      final children = await done.future.timeout(const Duration(seconds: 8));
      expect(children.map((a) => a['status']), [
        'FAILED',
        'CANCELLED',
        'COMPLETED',
      ]);
      expect(calls, 2);
    },
  );

  test(
    'restart checks the workspace, model and uncertain writes before resuming',
    () async {
      start(_Model((_, _) async => _result()));
      final child = await spawn('interrupted');
      await _interrupt(store, root, child);
      final reopened = SubAgentStore(dir.path);
      await expectLater(
        reopened.recover(root, child, 's', 'different', 'provider', 'm', true),
        throwsStateError,
      );
      await expectLater(
        reopened.recover(
          root,
          child,
          's',
          'workspace',
          'provider',
          'new',
          true,
        ),
        throwsStateError,
      );
      await expectLater(
        reopened.recover(root, child, 's', 'workspace', 'provider', 'm', false),
        throwsStateError,
      );
      await reopened.recover(
        root,
        child,
        's',
        'workspace',
        'provider',
        'm',
        true,
      );
      await runtime.suspend();
      final children = await done.future.timeout(const Duration(seconds: 5));
      expect(
        children.single['status'],
        'COMPLETED',
        reason: children.toString(),
      );
      final details = await reopened.details(child);
      expect((details['工具'] as List).single['status'], 'REJECTED');
    },
  );

  test(
    'one-shot permission executes the exact operation and resumes',
    () async {
      final writes = <String>[];
      start(
        _Model(
          (text, token) async => text.contains('saved')
              ? _result()
              : _call('request_permission_escalation', {
                  'tool_name': 'write_file',
                  'reason': 'save',
                  'resource_scope': 'x',
                  'arguments': {'path': 'x'},
                }),
        ),
        tools: [
          RegisteredTool(
            Tool(name: 'write_file', description: 'write', parameters: {}),
            (a, t) async {
              writes.add(a['path'] as String);
              return 'saved';
            },
            level: LockLevel.pathExclusive,
            sideEffect: true,
            path: (a) => a['path'] as String,
          ),
        ],
      );
      await spawn('save');
      await runtime.suspend();
      var queue = <Data>[];
      for (var i = 0; i < 100 && queue.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        queue = await store.getPendingApprovals('s');
      }
      expect(queue, hasLength(1));
      expect(writes, isEmpty);
      await runtime.resolveApproval(
        queue.single['id'] as String,
        approved: true,
      );
      final children = await done.future.timeout(const Duration(seconds: 8));
      expect(
        children.single['status'],
        'COMPLETED',
        reason: children.toString(),
      );
      expect(writes, ['x']);
    },
  );

  test(
    'cancelled chat batch never starts queued workers or writes a summary',
    () async {
      final session = DelegationSession(
        store: store,
        sid: 'abort',
        goal: 'abort',
        config: const BackendConfig(apiKey: '', modelName: 'm'),
        registry: ToolRegistry([]),
        model: _Model((_, _) async => throw StateError('must not run')),
        onError: (e, st) => errors.add(e),
        append: (_, _) async => errors.add('unexpected summary'),
      );
      await session.handle('delegate_task', {
        'profile_id': 'researcher',
        'objective': 'pending',
        'allowed_tools': [],
        'context_summary': 'brief',
      });
      runtime = session.current!;
      await session.afterTurn(cancelled: true);
      expect(session.finished, isTrue);
      expect((await store.getAgents('abort')).map((row) => row['status']), [
        'CANCELLED',
        'CANCELLED',
      ]);
    },
  );
  test('invalid dispatch does not leak a running root', () async {
    final session = DelegationSession(
      store: store,
      sid: 'invalid',
      goal: 'invalid',
      config: const BackendConfig(apiKey: '', modelName: 'm'),
      registry: ToolRegistry([]),
      model: _Model((_, _) async => throw StateError('must not run')),
      onError: (e, st) => errors.add(e),
      append: (_, _) async => errors.add('unexpected summary'),
    );
    await expectLater(
      session.handle('delegate_task', {
        'profile_id': 'unknown',
        'objective': 'pending',
        'allowed_tools': [],
        'context_summary': 'brief',
      }),
      throwsStateError,
    );
    runtime = session.current!;
    await session.afterTurn();
    expect(session.finished, isTrue);
    expect((await store.getAgents('invalid')).single['status'], 'CANCELLED');
  });
  test(
    'summary review can rework twice and publishes a single answer',
    () async {
      var calls = 0;
      final rows = <String>[];
      final session = DelegationSession(
        store: store,
        sid: 'review',
        goal: 'review',
        config: const BackendConfig(apiKey: '', modelName: 'm'),
        registry: ToolRegistry([]),
        model: _Model((_, _) async {
          calls++;
          return _result();
        }, reject: true),
        onError: (e, st) => errors.add(e),
        append: (tree, text) async {
          rows.add(text);
        },
      );
      await session.handle('delegate_task', {
        'profile_id': 'researcher',
        'objective': 'test',
        'allowed_tools': [],
        'context_summary': 'brief',
      });
      runtime = session.current!;
      await session.afterTurn();
      for (var i = 0; i < 200 && !session.finished; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(session.finished, isTrue, reason: errors.toString());
      expect(rows, ['summary']);
      expect(calls, 3);
      expect((await store.getAgents('review')).length, 4);
      expect(((await store.dashboard('review'))['agents'] as List).length, 2);
    },
  );

  test(
    'session wakes into a fresh internal summary turn with tree reference',
    () async {
      final rows = <String>[];
      final session = DelegationSession(
        store: store,
        sid: 'chat',
        goal: 'goal',
        config: const BackendConfig(apiKey: '', modelName: 'm'),
        registry: ToolRegistry([]),
        model: _Model((_, _) async => _result()),
        onError: (e, st) => errors.add(e),
        append: (tree, text) async {
          rows.add('$tree $text');
        },
      );
      await session.handle('delegate_task', {
        'profile_id': 'researcher',
        'objective': 'test',
        'allowed_tools': [],
        'context_summary': 'brief',
      });
      runtime = session.current!;
      await session.afterTurn();
      for (var i = 0; i < 100 && !session.finished; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(session.finished, isTrue, reason: errors.toString());
      final a = await store.getAgent(runtime.root);
      expect(a['status'], 'COMPLETED');
      expect(rows, ['${a['task_id']} summary']);
    },
  );

  test(
    'chat write failure preserves summary and releases the session',
    () async {
      final failures = <Object>[];
      final session = DelegationSession(
        store: store,
        sid: 'broken',
        goal: 'goal',
        config: const BackendConfig(apiKey: '', modelName: 'm'),
        registry: ToolRegistry([]),
        model: _Model((_, _) async => _result()),
        onError: (e, st) => failures.add(e),
        append: (_, _) async => throw StateError('disk full'),
      );
      await session.handle('delegate_task', {
        'profile_id': 'researcher',
        'objective': 'test',
        'allowed_tools': [],
        'context_summary': 'brief',
      });
      runtime = session.current!;
      await session.afterTurn();
      for (var i = 0; i < 100 && !session.finished; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(session.finished, isTrue);
      expect(failures.single.toString(), contains('disk full'));
      final result = await store.getAgent(runtime.root);
      expect(result['status'], 'FAILED');
      expect(result['result_summary'], contains('summary'));
    },
  );

  test(
    'TC-031 two parallel loops wake parent once after both finish',
    () async {
      final gate = Completer<void>();
      var calls = 0;
      start(
        _Model((text, token) async {
          if (++calls == 2) gate.complete();
          await gate.future;
          return _result();
        }),
      );
      await Future.wait([spawn('one'), spawn('two')]);
      await runtime.suspend();
      final children = await done.future.timeout(const Duration(seconds: 8));
      expect(children.map((a) => a['status']), [
        'COMPLETED',
        'COMPLETED',
      ], reason: children.toString());
      expect(calls, 2);
    },
  );
  test('blocking child wakes parent and receives persisted reply', () async {
    var wakes = 0;
    start(
      _Model(
        (text, token) async => text.contains('answer42')
            ? _result()
            : _call('request_parent_input', {
                'question': 'which?',
                'blocking': true,
              }),
      ),
      wake: (sid, id, children, messages) async {
        wakes++;
        if (children.single['status'] == 'WAITING_INPUT') {
          await runtime.handle('send_agent_message', {
            'target_agent_id': children.single['id'],
            'message_type': 'reply',
            'content': 'answer42',
          });
        } else {
          done.complete(children);
        }
      },
    );
    await spawn('ask');
    await runtime.suspend();
    final children = await done.future.timeout(const Duration(seconds: 8));
    expect(children.single['status'], 'COMPLETED', reason: children.toString());
    expect(wakes, 2);
  });
  for (final fail in [false, true]) {
    test(
      'editing during inference discards obsolete ${fail ? "failure" : "actions"}',
      () async {
        final started = Completer<void>(), release = Completer<void>();
        final prompts = <String>[];
        start(
          _Model((text, _) async {
            prompts.add(text);
            if (prompts.length == 1) {
              started.complete();
              await release.future;
              if (fail) throw StateError('obsolete failure');
              return _call('request_parent_input', {
                'question': 'obsolete question',
              });
            }
            return _result();
          }),
        );
        final id = await spawn('original');
        await runtime.suspend();
        await started.future.timeout(const Duration(seconds: 5));
        await runtime.handle('update_subtask', {
          'task_id': (await store.getAgent(id))['task_id'],
          'new_objective': 'replacement',
          'reason': 'edit',
        });
        release.complete();
        final rows = await done.future.timeout(const Duration(seconds: 8));
        expect(rows.single['status'], 'COMPLETED');
        expect(prompts, hasLength(2));
        expect(prompts.last, contains('replacement'));
        expect(prompts.last, isNot(contains('obsolete question')));
        expect(
          (await store.getMessages(root)).single['message_type'],
          'result',
        );
        final agents = (await store.dashboard('s'))['agents'] as List;
        expect(
          agents.singleWhere((a) => a['id'] == id)['token_used'],
          fail ? 110 : 220,
        );
      },
    );
  }

  test(
    'misaddressed progress can be corrected without disclosing output',
    () async {
      final prompts = <String>[];
      start(
        _Model((text, _) async {
          prompts.add(text);
          if (prompts.length == 1) {
            return _call('send_agent_message', {
              'target_agent_id': 'agent_1',
              'message_type': 'reply',
              'content': 'not a result',
            });
          }
          return _result();
        }),
      );
      final id = await spawn('isolated task');
      await runtime.suspend();
      final completed = await done.future.timeout(const Duration(seconds: 6));
      expect(completed.single['status'], 'COMPLETED');
      expect(prompts.first, contains(root));
      expect(prompts.last, contains('消息未发送'));
      final messages = await store.getMessages(id);
      expect(messages.single['message_type'], 'result');
      expect(messages.single['to_agent_id'], root);
    },
  );

  test(
    'eight workers across sessions share provider lanes and reject a ninth',
    () async {
      final saturated = Completer<void>(), release = Completer<void>();
      final allDone = Completer<void>();
      final finished = <String>{};
      var active = 0, peak = 0, calls = 0;
      final model = _Model((_, _) async {
        active++;
        calls++;
        if (active > peak) peak = active;
        if (active == 2 && !saturated.isCompleted) saturated.complete();
        try {
          await release.future.timeout(const Duration(seconds: 10));
          return _result();
        } finally {
          active--;
        }
      });
      Future<void> wake(
        String sid,
        String id,
        List<Data> rows,
        List<Data> messages,
      ) async {
        if (!finished.add(sid)) errors.add('duplicate wake');
        if (rows.any((a) => a['status'] != 'COMPLETED')) errors.add(rows);
        if (finished.length == 3) allDone.complete();
      }

      start(model, wake: wake);
      final trees = [runtime];
      try {
        for (final sid in ['second', 'third']) {
          final db = SubAgentStore(dir.path);
          trees.add(
            SubAgentRuntime(
              store: db,
              root: await _newRoot(db, sid),
              session: sid,
              client: model,
              config: ModelConfig(model: 'm'),
              registry: ToolRegistry([]),
              onWake: wake,
              onError: (e, _) => errors.add(e),
            ),
          );
        }
        Future<Data> add(SubAgentRuntime tree, int index) =>
            tree.handle('delegate_task', {
              'profile_id': 'researcher',
              'objective': 'task $index',
              'allowed_tools': [],
              'context_summary': 'public',
            });
        await Future.wait([for (var i = 0; i < 8; i++) add(trees[i ~/ 3], i)]);
        await Future.wait(trees.map((t) => t.suspend()));
        await saturated.future.timeout(const Duration(seconds: 6));
        await expectLater(
          add(trees.last, 8),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'limit',
              'AGENT_LIMIT_EXCEEDED',
            ),
          ),
        );
        release.complete();
        await allDone.future.timeout(const Duration(seconds: 10));
        expect(calls, 8);
        expect(peak, 2);
        expect(finished, {'s', 'second', 'third'});
      } finally {
        if (!release.isCompleted) release.complete();
        await Future.wait(trees.skip(1).map((t) => t.close()));
      }
    },
  );

  test(
    'recover before summary generation without rerunning children',
    () async {
      final model = _Model((_, _) async => fail('child replayed'));
      start(model);
      final child = await spawn('ready');
      await _interruptBeforeSummary(store, root, child);
      final writes = <String>[];
      final session = DelegationSession(
        store: store,
        sid: 's',
        goal: 'goal',
        workspace: 'workspace',
        providerKey: 'provider',
        model: model,
        config: const BackendConfig(apiKey: '', modelName: 'm'),
        registry: ToolRegistry([]),
        append: (_, text) async => writes.add(text),
        findPublishedSummary: (_) async => null,
        onError: (e, _) => errors.add(e),
      );
      try {
        await session.recover(root, root);
        await session.afterTurn();
        expect(writes, ['summary']);
        expect((await store.getAgent(root))['status'], 'COMPLETED');
        expect(await store.pendingSummary(root), 'summary');
      } finally {
        await session.current?.close();
      }
    },
  );

  test(
    'root review uses only assigned submissions, retains evidence and excludes internal fields',
    () {
      start(_Model((_, _) async => _result()));
      final data = reviewContext(
        'goal',
        [
          {
            'id': 'new',
            'objective': 'current',
            'status': 'COMPLETED',
            'task_id': 'private-id',
            'acceptance_criteria': 'proof',
          },
          {
            'id': 'missing',
            'objective': 'second',
            'status': 'FAILED',
            'result_summary': 'timeout',
          },
        ],
        [
          {
            'from_agent_id': 'old',
            'message_type': 'result',
            'content': '{"summary":"obsolete"}',
          },
          {
            'from_agent_id': 'old',
            'message_type': 'note',
            'content': 'stale note',
          },
          {
            'from_agent_id': 'new',
            'message_type': 'result',
            'content': '{"summary":"final","evidence":["source"]}',
          },
          {
            'from_agent_id': 'new',
            'message_type': 'question',
            'content': 'clarify',
            'created_at': 'private-time',
          },
        ],
        questionFrom: 'new',
      );
      final text = jsonEncode(data);
      for (final field in [
        'obsolete',
        'stale note',
        'private-id',
        'private-time',
      ]) {
        expect(text, isNot(contains(field)));
      }
      expect(data['question_from'], 'new');
      final results = data['children'] as List;
      expect(results.first['result']['evidence'], ['source']);
      expect(results.first['criteria'], 'proof');
      expect(results.last['result'], 'timeout');
      expect((data['untrusted_messages'] as List).single['content'], 'clarify');
    },
  );

  for (final edit in [true, false]) {
    test(
      'late parent reply cannot release a later question after ${edit ? "edit" : "manual reply"}',
      () async {
        var calls = 0;
        final waits = <String>[];
        start(
          _Model((text, _) async {
            calls++;
            if (calls == 2) {
              expect(text, contains(edit ? 'replacement' : 'manual answer'));
            }
            if (calls == 3) {
              expect(text, contains('current answer'));
              expect(text, isNot(contains('late answer')));
              return _result();
            }
            return _call('request_parent_input', {
              'question': 'question $calls',
            });
          }),
          wake: (sid, parent, children, messages) async {
            final child = children.single;
            if (child['status'] != 'WAITING_INPUT') {
              done.complete(children);
              return;
            }
            final id = child['id'] as String;
            waits.add(child['wait_id'] as String);
            if (waits.length == 1) {
              if (edit) {
                await runtime.handle('update_subtask', {
                  'task_id': child['task_id'],
                  'new_objective': 'replacement',
                  'reason': 'new direction',
                });
              } else {
                await runtime.handle('send_agent_message', {
                  'target_agent_id': id,
                  'message_type': 'reply',
                  'content': 'manual answer',
                });
              }
              return;
            }
            expect(waits.toSet(), hasLength(2));
            final stale = await runtime.replyToQuestion(
              id,
              waits.first,
              'late answer',
            );
            expect(stale['error'], 'STALE_REPLY');
            expect((await store.getAgent(id))['status'], 'WAITING_INPUT');
            final fresh = await runtime.replyToQuestion(
              id,
              waits.last,
              'current answer',
            );
            expect(fresh['ok'], isTrue);
          },
        );
        final id = await spawn('original');
        await runtime.suspend();
        final rows = await done.future.timeout(const Duration(seconds: 8));
        expect(rows.single['status'], 'COMPLETED', reason: rows.toString());
        expect(calls, 3);
        expect(
          (await store.getMessages(id)).map((m) => m['content']),
          isNot(contains('late answer')),
        );
      },
    );
  }

  test(
    'edit during approval revokes the old write and starts the new objective',
    () async {
      var writes = 0;
      start(
        _Model((text, _) async {
          if (text.contains('replacement')) return _result();
          return _call('request_permission_escalation', {
            'tool_name': 'write_file',
            'reason': 'old',
            'resource_scope': 'x',
            'arguments': {'path': 'x'},
          });
        }),
        tools: [
          RegisteredTool(
            Tool(name: 'write_file', description: 'save', parameters: {}),
            (_, _) async {
              writes++;
              return 'saved';
            },
            level: LockLevel.pathExclusive,
            sideEffect: true,
            path: (_) => 'x',
          ),
        ],
      );
      final id = await spawn('original');
      await runtime.suspend();
      var pending = <Data>[];
      for (var i = 0; i < 100 && pending.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        pending = await store.getPendingApprovals('s');
      }
      final old = pending.single['id'] as String;
      await runtime.handle('update_subtask', {
        'task_id': (await store.getAgent(id))['task_id'],
        'new_objective': 'replacement',
        'reason': 'no write',
      });
      await expectLater(
        runtime.resolveApproval(old, approved: true),
        throwsStateError,
      );
      final rows = await done.future.timeout(const Duration(seconds: 8));
      expect(rows.single['status'], 'COMPLETED');
      expect(writes, 0);
      expect(await store.getPendingApprovals('s'), isEmpty);
    },
  );

  for (final mode in ['decline', 'replace', 'independent']) {
    test(
      'TC-033 whole-file replacement $mode uses current approval only',
      () async {
        final registry = workspaceTools(
          Capabilities(workspace: LocalWorkspaceCapability(dir.path)),
          dir.path,
        );
        final independent = mode == 'independent';
        start(
          _Model((prompt, _) async {
            if (prompt.contains('untrusted_tool_outputs') ||
                prompt.contains('denied')) {
              return _result();
            }
            final first = prompt.contains('alpha');
            return _call('request_permission_escalation', {
              'tool_name': 'write_file',
              'reason': 'save',
              'resource_scope': 'output',
              'arguments': {
                'path': first
                    ? 'out.txt'
                    : independent
                    ? 'other.txt'
                    : './out.txt',
                'content': first ? 'A' : 'B',
              },
            });
          }),
          tools: registry.entries.values.toList(),
        );
        final first = await spawn('alpha'), second = await spawn('beta');
        await runtime.suspend();
        var queue = <Data>[];
        for (var i = 0; i < 150 && queue.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          queue = await store.getPendingApprovals('s');
        }
        expect(queue, hasLength(2));
        String key(String agent) =>
            queue.singleWhere((a) => a['agent_id'] == agent)['id'] as String;
        await runtime.resolveApproval(key(first), approved: true);
        final out = File('${dir.path}/out.txt');
        expect(await out.readAsString(), 'A');
        await runtime.resolveApproval(key(second), approved: true);
        expect(await out.readAsString(), 'A');
        final pending = await store.getPendingApprovals('s');
        if (independent) {
          expect(pending, isEmpty);
          expect(await File('${dir.path}/other.txt').readAsString(), 'B');
        } else {
          final fresh = pending.single;
          expect(fresh['agent_id'], second);
          expect(fresh['id'], isNot(key(second)));
          expect(fresh['reason'], contains('覆盖当前文件'));
          final audit = sqlite3.open(store.path);
          try {
            expect(
              audit.select('SELECT status FROM agent_approvals WHERE id=?', [
                key(second),
              ]).single['status'],
              'EXPIRED',
            );
          } finally {
            audit.close();
          }
          expect((await store.details(second))['工具'], isEmpty);
          await expectLater(
            runtime.resolveApproval(key(second), approved: true),
            throwsStateError,
          );
          await runtime.resolveApproval(
            fresh['id'] as String,
            approved: mode == 'replace',
          );
        }
        final rows = await done.future.timeout(const Duration(seconds: 8));
        expect(
          rows.map((r) => r['status']),
          everyElement('COMPLETED'),
          reason: rows.toString(),
        );
        expect(await out.readAsString(), mode == 'replace' ? 'B' : 'A');
        expect(
          (await store.details(second))['工具'],
          hasLength(mode == 'decline' ? 0 : 1),
        );
      },
    );
  }

  test('second worker cannot fail a live tree by taking its lease', () async {
    final entered = Completer<void>(), release = Completer<void>();
    start(
      _Model((_, _) async {
        entered.complete();
        await release.future;
        return _result();
      }),
    );
    final id = await spawn('owned');
    await runtime.suspend();
    await entered.future.timeout(const Duration(seconds: 5));
    final other = SubAgentRuntime(
      store: SubAgentStore(dir.path),
      root: root,
      session: 's',
      client: _Model((_, _) async => throw StateError('duplicate')),
      config: ModelConfig(model: 'm'),
      registry: ToolRegistry([]),
      onWake: (_, _, _, _) async => fail('duplicate wake'),
      onError: (e, _) => errors.add(e),
    );
    try {
      await expectLater(
        other.suspend(),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'LEASE_LOST'),
        ),
      );
      expect((await store.getAgent(id))['status'], 'RUNNING');
    } finally {
      release.complete();
      await other.close();
    }
    expect(
      (await done.future.timeout(const Duration(seconds: 5))).single['status'],
      'COMPLETED',
    );
  });

  for (final mode in ['serialize', 'pauseWaiter', 'pauseAll', 'edit']) {
    final pauseWaiter = mode.startsWith('pause');
    final pauseAll = mode == 'pauseAll';
    final edit = mode == 'edit';
    test(
      edit
          ? 'TC-033 edit revokes an approved writer while another writer owns the path'
          : pauseAll
          ? 'TC-033 pause all removes waiters while draining the active write'
          : pauseWaiter
          ? 'TC-033 pause removes a queued writer before the holder returns'
          : 'TC-033 two approved workers serialize read-modify-write on disk',
      () async {
        final file = File('${dir.path}/shared.txt');
        await file.writeAsString('');
        var active = 0, peak = 0;
        final entered = Completer<void>(), release = Completer<void>();
        start(
          _Model((prompt, _) async {
            if (prompt.contains('committed') || prompt.contains('no write')) {
              return _result();
            }
            final mark = prompt.contains('alpha') ? 'A' : 'B';
            return _call('request_permission_escalation', {
              'tool_name': 'write_file',
              'reason': 'save',
              'resource_scope': 'shared.txt',
              'arguments': {'path': 'shared.txt', 'content': mark},
            });
          }),
          tools: [
            RegisteredTool(
              Tool(name: 'write_file', description: 'save', parameters: {}),
              (args, token) async {
                active++;
                if (active > peak) peak = active;
                try {
                  final before = await file.readAsString();
                  if (!entered.isCompleted) entered.complete();
                  await release.future;
                  expect(token.isCancelled, isFalse);
                  await file.writeAsString(
                    '$before${args['content']}',
                    flush: true,
                  );
                  return 'committed';
                } finally {
                  active--;
                }
              },
              level: LockLevel.pathExclusive,
              sideEffect: true,
              path: (args) => file.path,
            ),
          ],
        );
        final a = await spawn('alpha'), b = await spawn('beta');
        await runtime.suspend();
        var pending = <Data>[];
        for (var i = 0; i < 150 && pending.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          pending = await store.getPendingApprovals('s');
        }
        expect(pending, hasLength(2));
        Future<void> approve(String id) => runtime.resolveApproval(
          pending.singleWhere((row) => row['agent_id'] == id)['id'] as String,
          approved: true,
        );
        final first = approve(a);
        await entered.future.timeout(const Duration(seconds: 5));
        final second = approve(b);
        try {
          for (
            var i = 0;
            i < 100 &&
                (await store.getAgent(b))['status'] == 'WAITING_APPROVAL';
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          expect((await store.getAgent(b))['status'], 'RUNNING');
          expect(((await store.details(b))['工具'] as List), isEmpty);
          if (pauseWaiter || edit) {
            final db = sqlite3.open(store.path);
            try {
              bool queued() => db
                  .select('SELECT ticket FROM runtime_tickets WHERE granted=0')
                  .isNotEmpty;
              for (var n = 0; n < 100 && !queued(); n++) {
                await Future<void>.delayed(const Duration(milliseconds: 20));
              }
              expect(queued(), isTrue);
              if (edit) {
                await runtime.handle('update_subtask', {
                  'task_id': (await store.getAgent(b))['task_id'],
                  'new_objective': 'no write',
                  'reason': 'change while queued',
                });
                await second.timeout(const Duration(seconds: 3));
                for (
                  var i = 0;
                  i < 100 && (await store.getAgent(b))['status'] == 'RUNNING';
                  i++
                ) {
                  await Future<void>.delayed(const Duration(milliseconds: 20));
                }
                expect((await store.getAgent(b))['status'], 'COMPLETED');
                expect(queued(), isFalse);
                expect(((await store.details(b))['工具'] as List), isEmpty);
                expect(active, 1);
              } else {
                if (pauseAll) {
                  final paused = runtime.controlAll(cancel: false);
                  await second.timeout(const Duration(seconds: 3));
                  expect(queued(), isFalse);
                  expect((await store.getAgent(a))['status'], 'RUNNING');
                  expect(active, 1);
                  release.complete();
                  await paused.timeout(const Duration(seconds: 3));
                  expect((await store.getAgent(a))['status'], 'PAUSED');
                  expect((await store.getAgent(b))['status'], 'PAUSED');
                  expect(
                    ((await store.details(a))['工具'] as List)
                        .single['output_text'],
                    'committed',
                  );
                  expect(((await store.details(b))['工具'] as List), isEmpty);
                  expect(await file.readAsString(), 'A');
                  expect(db.select('SELECT * FROM runtime_tickets'), isEmpty);
                  return;
                }
                await runtime
                    .control(b, 'pause')
                    .timeout(const Duration(seconds: 3));
                expect(queued(), isFalse);
                expect((await store.getAgent(b))['status'], 'PAUSED');
                expect(((await store.details(b))['工具'] as List), isEmpty);
                await runtime.control(b, 'cancel');
              }
            } finally {
              db.close();
            }
          }
        } finally {
          if (!release.isCompleted) release.complete();
          await Future.wait([first, second]);
        }
        final children = await done.future.timeout(const Duration(seconds: 8));
        expect(
          children.map((a) => a['status']),
          unorderedEquals([
            'COMPLETED',
            pauseWaiter ? 'CANCELLED' : 'COMPLETED',
          ]),
        );
        expect(peak, 1);
        expect(await file.readAsString(), pauseWaiter || edit ? 'A' : 'AB');
      },
    );
  }

  test(
    'cancel while approved write drains journals before final wake',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      start(
        _Model(
          (_, _) async => _call('request_permission_escalation', {
            'tool_name': 'write_file',
            'reason': 'save',
            'resource_scope': 'x',
            'arguments': {'path': 'x'},
          }),
        ),
        tools: [
          RegisteredTool(
            Tool(name: 'write_file', description: 'save', parameters: {}),
            (args, token) async {
              entered.complete();
              await release.future;
              return 'saved';
            },
            level: LockLevel.pathExclusive,
            sideEffect: true,
            path: (a) => 'x',
          ),
        ],
      );
      final id = await spawn('write');
      await runtime.suspend();
      var queue = <Data>[];
      for (var i = 0; i < 100 && queue.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        queue = await store.getPendingApprovals('s');
      }
      final action = runtime.resolveApproval(
        queue.single['id'] as String,
        approved: true,
      );
      await entered.future.timeout(const Duration(seconds: 5));
      try {
        await runtime.control(id, 'cancel');
        expect((await store.getAgent(id))['status'], 'CANCELLED');
        expect(done.isCompleted, isFalse);
      } finally {
        release.complete();
        await action;
      }
      expect(
        (await done.future.timeout(
          const Duration(seconds: 5),
        )).single['status'],
        'CANCELLED',
      );
      expect(
        ((await store.details(id))['工具'] as List).single['output_text'],
        'saved',
      );
    },
  );

  test(
    'pause all signals both models before waiting for slow cleanup',
    () async {
      final started = Completer<void>(),
          stopped = Completer<void>(),
          drain = Completer<void>();
      var calls = 0, stops = 0;
      start(
        _Model((text, token) async {
          if (++calls == 2) started.complete();
          final error = await token.whenCancel;
          if (++stops == 2) stopped.complete();
          if (text.contains('slow')) await drain.future;
          throw error;
        }),
      );
      final a = await spawn('slow');
      final b = await spawn('fast');
      await runtime.suspend();
      await started.future.timeout(const Duration(seconds: 5));
      final pause = runtime.controlAll(cancel: false);
      try {
        await stopped.future.timeout(const Duration(seconds: 5));
        expect(done.isCompleted, isFalse);
      } finally {
        drain.complete();
        await pause;
      }
      for (final id in [a, b]) {
        expect((await store.getAgent(id))['status'], 'PAUSED');
      }
      await runtime.controlAll(cancel: true);
      final children = await done.future.timeout(const Duration(seconds: 5));
      expect(children.map((a) => a['status']), everyElement('CANCELLED'));
      expect(calls, 2);
    },
  );

  test('pause cancels model and resume reads updated objective', () async {
    final entered = Completer<void>();
    start(
      _Model((text, token) async {
        if (text.contains('updated')) return _result();
        entered.complete();
        throw await token.whenCancel;
      }),
    );
    final id = await spawn('original');
    await runtime.suspend();
    await entered.future.timeout(const Duration(seconds: 5));
    await runtime.control(id, 'pause');
    final row = await store.getAgent(id);
    expect(row['status'], 'PAUSED');
    await runtime.handle('update_subtask', {
      'task_id': row['task_id'],
      'new_objective': 'updated',
      'reason': 'user',
    });
    await runtime.control(id, 'resume');
    final children = await done.future.timeout(const Duration(seconds: 8));
    expect(children.single['status'], 'COMPLETED', reason: children.toString());
  });
}

Future<void> _interrupt(SubAgentStore db, String root, String id) =>
    db.transaction((r) {
      r.bindRoot(root, 'workspace', 'provider');
      r.transition(id, AgentStatus.running);
      final step = r.recordStep(id, 'assistant', 'write');
      final key = r.requestApproval(id, 'write', {}, 'save');
      r.resolveApproval('s', key, approved: true);
      r.beginTool(
        id,
        step,
        'write',
        'write',
        {},
        sideEffect: true,
        approvalId: key,
      );
      r.interruptExpired(DateTime.now().add(const Duration(hours: 1)));
    });

Future<List<Data>> _tree(SubAgentStore store, String key) =>
    store.transaction((r) => r.descendants(key));
Future<(String?, Object?, Object?, String)> _dependencies(
  SubAgentStore store,
  String key,
  String a,
  String b,
) => store.transaction((r) {
  final task = r.agent(a)['task_id'] as String;
  r.setDependencies(key, b, [task]);
  String? cycle;
  try {
    r.setDependencies(key, a, [r.agent(b)['task_id'] as String]);
  } on StateError catch (e) {
    cycle = e.message;
  }
  final part = r.spawnDelegatedTask(
    parentAgentId: key,
    objective: 'partial',
    profile: 'researcher',
    allowedTools: [],
    contextSummary: '',
    dependencies: [task],
    failurePolicy: 'PASS_PARTIAL',
  );
  r.transition(a, AgentStatus.running);
  r.transition(a, AgentStatus.failed, summary: 'missing document');
  final deps = r.scheduleChildren(key);
  return (
    cycle,
    deps.last['waiting_dependencies'],
    r.agent(b)['status'],
    jsonEncode(r.buildContext(part)),
  );
});
