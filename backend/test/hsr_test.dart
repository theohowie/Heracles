import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:heracles_backend/src/sub_agent/agent_manager.dart';
import 'package:heracles_backend/src/sub_agent/events.dart';
import 'package:heracles_backend/src/sub_agent/resources.dart';
import 'package:heracles_backend/src/sub_agent/store.dart';
import 'package:test/test.dart';

String spawn(
  AgentRepository repo,
  String parent,
  String objective, {
  List<String> tools = const ['read'],
}) => repo.spawnDelegatedTask(
  parentAgentId: parent,
  objective: objective,
  profile: 'researcher',
  allowedTools: tools,
  contextSummary: 'public',
);

String _treeRoot(AgentRepository r) => r.createRoot(
  session: 's',
  objective: 'tree',
  provider: 'p',
  model: 'm',
  allowedTools: ['read'],
  maxDepth: 3,
);

void main() {
  test('state matrix and activity counts', () {
    const matrix = [
      [1, 9],
      [2, 5, 9, 6],
      [3, 4, 5, 7, 8, 9, 6],
      [2, 5, 8, 9, 6],
      [2, 5, 8, 9, 6],
      [1, 9],
      [1, 9, 8],
      <int>[],
      <int>[],
      <int>[],
    ];
    for (final s in AgentStatus.values) {
      expect(AgentStatus.parse(s.sql), s);
      expect(s.active, [1, 2, 3, 4].contains(s.index));
      for (final t in AgentStatus.values) {
        expect(
          AgentManager.allows(s, t),
          matrix[s.index].contains(t.index),
          reason: '$s -> $t',
        );
      }
    }
    expect(
      AgentManager.allows(
        AgentStatus.failed,
        AgentStatus.queued,
        explicitRetry: true,
      ),
      isTrue,
    );
  });

  test(
    'TC-033 same path serialized by priority, independent paths proceed',
    () async {
      final manager = ResourceLockManager();
      final gate = Completer<void>();
      final order = <int>[];
      Future<void> write(int i, String path, {int priority = 0}) =>
          manager.protect(
            LockLevel.pathExclusive,
            () async {
              order.add(i);
              if (i == 1) await gate.future;
            },
            path: path,
            priority: priority,
          );
      final writes = [
        write(1, 'a'),
        write(2, './a'),
        write(3, 'a', priority: 2),
        write(4, 'a', priority: 2),
      ];
      await write(5, 'b');
      expect(order, [1, 5]);
      gate.complete();
      await Future.wait(writes);
      expect(order, [1, 5, 3, 4, 2]);
    },
  );

  test('cancel queued device invocation and release after error', () async {
    final manager = ResourceLockManager();
    final gate = Completer<void>();
    final token = CancelToken();
    final first = manager.protect(LockLevel.deviceExclusive, () => gate.future);
    final second = manager.protect(
      LockLevel.deviceExclusive,
      () async => fail('cancelled'),
      cancel: token,
    );
    token.cancel();
    await expectLater(second, throwsA(isA<DioException>()));
    gate.complete();
    await first;
    await expectLater(
      manager.protect(
        LockLevel.deviceExclusive,
        () async => throw StateError('error'),
      ),
      throwsStateError,
    );
    expect(
      await manager.protect(LockLevel.deviceExclusive, () async => 42),
      42,
    );
  });

  test('TC-034 retry-after, 5xx jitter and retry ceiling', () async {
    final delays = <Duration>[];
    final limiter = ProviderRateLimiter(
      sleep: (d) async {
        delays.add(d);
      },
    );
    var calls = 0;
    Future<int> request() async {
      calls++;
      final options = RequestOptions(path: '/chat');
      if (calls == 3) return 42;
      throw DioException(
        requestOptions: options,
        response: Response(
          requestOptions: options,
          statusCode: calls == 1 ? 429 : 503,
          headers: Headers.fromMap({
            if (calls == 1) 'retry-after': ['7'],
          }),
        ),
      );
    }

    expect(await limiter.run('p', 10, request), 42);
    expect(delays.first.inSeconds, 7);
    expect(delays.last.inMilliseconds, inInclusiveRange(2000, 2250));
    await expectLater(
      limiter.run('p', 10, request),
      throwsA(isA<DioException>()),
    );
    expect(calls, 7);
  });

  group('SQLite', () {
    late Directory dir;
    late SubAgentStore db;
    late String root;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('hsr');
      db = SubAgentStore(dir.path);
      root = await db.transaction(
        (r) => r.createRoot(
          session: 'chat',
          objective: 'goal',
          provider: 'p',
          model: 'm',
          allowedTools: ['read'],
        ),
      );
    });
    test(
      'depth and path restrictions survive nesting and cancellation preserves terminal work',
      () async {
        final keys = await db.transaction((r) {
          final tree = _treeRoot(r);
          final a = r.spawnDelegatedTask(
            parentAgentId: tree,
            objective: 'a',
            profile: 'coder',
            allowedTools: ['read'],
            contextSummary: '',
            targetScope: ['safe'],
          );
          r.transition(a, AgentStatus.running);
          final b = spawn(r, a, 'b');
          r.transition(b, AgentStatus.running);
          final c = spawn(r, b, 'c');
          r.transition(c, AgentStatus.running);
          final other = spawn(r, b, 'done');
          r.transition(other, AgentStatus.running);
          r.transition(other, AgentStatus.completed);
          return [a, b, c, other];
        });
        await expectLater(
          db.transaction((r) => spawn(r, keys[2], 'overflow')),
          throwsStateError,
        );
        await expectLater(
          db.transaction(
            (r) => r.spawnDelegatedTask(
              parentAgentId: keys[1],
              objective: 'outside',
              profile: 'researcher',
              allowedTools: [],
              contextSummary: '',
              targetScope: ['elsewhere'],
            ),
          ),
          throwsStateError,
        );
        await expectLater(
          db.transaction(
            (r) => r.requestApproval(keys[2], 'run_shell_command', {
              'command': 'echo hello',
            }, 'test'),
          ),
          throwsStateError,
        );
        expect(await db.transaction((r) => r.snapshot(keys[2])['scope']), [
          'safe',
        ]);
        await db.transaction(
          (r) => r.transition(keys.first, AgentStatus.cancelled),
        );
        expect(
          await db.transaction(
            (r) => keys.map((id) => r.agent(id)['status']).toList(),
          ),
          ['CANCELLED', 'CANCELLED', 'CANCELLED', 'COMPLETED'],
        );
      },
    );
    test(
      'tree limits count paused workers only against lifetime cap',
      () async {
        final ids = await db.transaction((r) {
          final tree = _treeRoot(r);
          final nodes = [for (var i = 0; i < 3; i++) spawn(r, tree, 'lead$i')];
          for (final id in nodes) {
            r.transition(id, AgentStatus.running);
          }
          for (var i = 0; i < 5; i++) {
            spawn(r, nodes[i ~/ 3], 'worker$i');
          }
          return nodes;
        });
        await expectLater(
          db.transaction((r) => spawn(r, ids.last, 'ninth')),
          throwsStateError,
        );
        final worker = await db.transaction((r) {
          for (final id in ids) {
            for (final c in r.children(id)) {
              r.transition(c['id'] as String, AgentStatus.paused);
            }
          }
          final worker = spawn(r, ids[1], 'sixth');
          r.transition(worker, AgentStatus.running);
          for (var i = 0; i < 3; i++) {
            spawn(r, ids.last, 'extra$i');
          }
          return worker;
        });
        await expectLater(
          db.transaction((r) => spawn(r, worker, 'thirteenth')),
          throwsStateError,
        );
      },
    );
    test(
      'host pricing debits both ledgers and stops over-budget output',
      () async {
        final ids = await db.transaction((r) {
          final tree = r.createRoot(
            session: 'charged',
            objective: 'bill',
            provider: 'p',
            model: 'm',
            allowedTools: ['read'],
            pricingJson: '{"root_usd":0.05,"worker_usd":0.02,"p/m":[1,2]}',
          );
          final id = spawn(r, tree, 'a');
          r.transition(id, AgentStatus.running);
          r.reserveModelCall(id);
          r.recordResponse(id, 1, 'unused', [], 10000, 10000, 1);
          return [tree, id];
        });
        expect((await db.getAgent(ids.last))['status'], 'FAILED');
        for (final key in ids) {
          final ledger = (await db.details(key))['资源消耗'] as List;
          expect(ledger.single['估算费用 USD'], closeTo(.03, .00001));
        }
      },
    );
    tearDown(() async {
      await dir.delete(recursive: true);
    });
    test(
      'plain worker response includes a durable correction only for its own next turn',
      () async {
        final ids = await db.transaction((r) {
          final a = spawn(r, root, 'first'), b = spawn(r, root, 'second');
          r.transition(a, AgentStatus.running);
          r.reserveModelCall(a);
          r.recordResponse(
            a,
            r.agent(a)['version'] as int,
            'plain reply',
            [],
            5,
            2,
            10,
          );
          r.reserveModelCall(root);
          r.recordResponse(
            root,
            r.agent(root)['version'] as int,
            'parent summary',
            [],
            5,
            2,
            10,
          );
          return [a, b];
        });
        final reopened = SubAgentStore(dir.path);
        final frames = await reopened.transaction(
          (r) => [for (final id in ids) jsonEncode(r.buildContext(id))],
        );
        expect(frames.first, contains('上一条纯文本尚未提交'));
        expect(
          frames.first.indexOf('plain reply'),
          lessThan(frames.first.indexOf('上一条纯文本尚未提交')),
        );
        expect(frames.last, isNot(contains('上一条纯文本尚未提交')));
        expect((await reopened.details(root))['步骤'], hasLength(1));
      },
    );

    test(
      'total-only usage overrun is persisted before blocking side effects',
      () async {
        final id = await db.transaction((r) {
          final child = spawn(r, root, 'collect');
          r.transition(child, AgentStatus.running);
          r.reserveModelCall(child);
          r.recordResponse(
            child,
            r.agent(child)['version'] as int,
            'untrusted',
            [],
            0,
            0,
            1000,
            100001,
          );
          return child;
        });
        final row = await db.getAgent(id);
        expect(row['status'], 'FAILED');
        expect(row['result_summary'], 'BUDGET_EXCEEDED');
        for (final agent in [root, id]) {
          final usage = ((await db.details(agent))['资源消耗'] as List).single;
          expect(usage['已用 Token'], 100001);
          expect(usage['模型调用次数'], 1);
        }
        await expectLater(
          db.transaction((r) => r.requestApproval(id, 'write', {}, 'save')),
          throwsStateError,
        );
        expect(await db.getPendingApprovals('chat'), isEmpty);
      },
    );

    test(
      'root budget restricts each remaining child and stops new delegations',
      () async {
        final child = await db.transaction((r) {
          final id = spawn(r, root, 'one');
          r.transition(id, AgentStatus.running);
          r.recordStep(root, 'assistant', 'spent', input: 299991);
          return id;
        });
        expect(await db.transaction((r) => r.reserveModelCall(child)), 9);
        await db.transaction((r) {
          r.recordResponse(
            child,
            r.agent(child)['version'] as int,
            'paid',
            [],
            4,
            5,
            1,
            9,
          );
        });
        final rows = ((await db.dashboard('chat'))['agents'] as List)
            .cast<Data>();
        expect(rows.singleWhere((a) => a['id'] == root)['token_used'], 300000);
        expect(rows.singleWhere((a) => a['id'] == child)['token_used'], 9);
        final exceeded = throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'BUDGET_EXCEEDED',
          ),
        );
        await expectLater(
          db.transaction((r) => r.reserveModelCall(child)),
          exceeded,
        );
        await expectLater(
          db.transaction((r) => r.reserveModelCall(root)),
          exceeded,
        );
        await expectLater(
          db.transaction((r) => spawn(r, root, 'two')),
          exceeded,
        );
      },
    );

    test(
      'workspace, task scope and private paths are checked on reads and approvals',
      () async {
        final id = await db.transaction((r) {
          r.bindRoot(root, 'work', 'p');
          final child = r.spawnDelegatedTask(
            parentAgentId: root,
            objective: 'scoped',
            profile: 'researcher',
            allowedTools: ['read'],
            contextSummary: '',
            targetScope: ['src/./safe'],
          );
          r.transition(child, AgentStatus.running);
          r.recordStep(child, 'assistant', 'inspect');
          return child;
        });
        expect(await db.activeContext('chat', 'elsewhere'), isNull);
        expect(await db.activeContext('chat', 'work'), contains(id));
        expect(
          (await db.dashboard('chat', workspace: 'elsewhere'))['agents'],
          isEmpty,
        );
        for (final path in [
          'src/safe2/file',
          'src/safe/../../secret',
          '../outside',
          'src/safe/.heracles/sessions.json',
          r'src\safe\..\private',
        ]) {
          await expectLater(
            db.transaction(
              (r) => r.beginTool(id, 1, 'bad', 'read', {
                'path': path,
              }, sideEffect: false),
            ),
            throwsStateError,
          );
          await expectLater(
            db.transaction(
              (r) => r.requestApproval(id, 'write', {'path': path}, 'test'),
            ),
            throwsStateError,
          );
        }
        expect(
          await db.transaction(
            (r) => r.beginTool(id, 1, 'ok', 'read', {
              'path': 'src/safe/a',
            }, sideEffect: false),
          ),
          isNotEmpty,
        );
        expect(await db.getPendingApprovals('chat'), isEmpty);
      },
    );
    test(
      'watch sees commits from another connection and closes its reader',
      () async {
        final frames = StreamIterator(db.watchDashboard('chat'));
        try {
          expect(await frames.moveNext(), isTrue);
          expect(frames.current['agents'], hasLength(1));
          final other = SubAgentStore(dir.path);
          await other.transaction((r) => spawn(r, root, 'listen'));
          expect(
            await frames.moveNext().timeout(const Duration(seconds: 5)),
            isTrue,
          );
          expect(frames.current['agents'], hasLength(2));
        } finally {
          await frames.cancel();
        }
      },
    );
    test('atomic spawn, scope, duplicate and depth checks', () async {
      final id = await db.transaction((r) => spawn(r, root, 'Do  work'));
      await expectLater(
        db.transaction((r) => spawn(r, root, ' do work ')),
        throwsStateError,
      );
      await expectLater(
        db.transaction((r) => spawn(r, id, 'nested')),
        throwsStateError,
      );
      await expectLater(
        db.transaction((r) => spawn(r, root, 'new', tools: ['write'])),
        throwsStateError,
      );
      await expectLater(
        db.transaction<void>((r) {
          spawn(r, root, 'rollback');
          throw StateError('abort');
        }),
        throwsStateError,
      );
      expect(await db.transaction((r) => r.agents('chat').length), 2);
    });
    test(
      'parallel writers serialize tree event sequences and enforce capacity',
      () async {
        await Future.wait([
          for (var i = 0; i < 3; i++)
            db.transaction((r) => spawn(r, root, 'task$i')),
        ]);
        await expectLater(
          db.transaction((r) => spawn(r, root, 'extra')),
          throwsStateError,
        );
        final events = await db.transaction(
          (r) => r.events(r.agent(root)['task_id'] as String),
        );
        expect(
          events.map((e) => e['sequence']),
          List.generate(9, (i) => i + 1),
        );
      },
    );
    for (final failed in [false, true]) {
      test(
        'TC-033 other session requests replacement during a write, failure=$failed',
        () async {
          final resource = ResourceLockManager.pathDigest('ws/result.txt');
          final (writer, execution, waiting, request) = await db.transaction((
            r,
          ) {
            final a = spawn(r, root, 'first');
            r.transition(a, AgentStatus.running);
            final step = r.recordStep(a, 'assistant', 'save');
            final args = {'path': 'result.txt', 'content': 'a'};
            final approval = r.requestApproval(
              a,
              'write_file',
              args,
              'replace',
            );
            r.resolveApproval('chat', approval, approved: true);
            final started = r.beginTool(
              a,
              step,
              'save',
              'write_file',
              args,
              sideEffect: true,
              approvalId: approval,
              replacementKey: resource,
            );
            final b = spawn(r, _treeRoot(r), 'second');
            r.transition(b, AgentStatus.running);
            final pending = r.requestApproval(b, 'write_file', {
              'path': 'result.txt',
              'content': 'b',
            }, 'replace');
            return (a, started, b, pending);
          });
          final reopened = SubAgentStore(dir.path);
          await reopened.transaction(
            (r) => r.finishTool(
              writer,
              execution,
              failed ? 'partial write' : 'saved',
              failed: failed,
              replacementKey: resource,
            ),
          );
          final changed = await reopened.transaction(
            (r) => (
              r.replacementChanged(
                waiting,
                request,
                ResourceLockManager.pathDigest('ws/./result.txt'),
              ),
              r.replacementChanged(
                waiting,
                request,
                ResourceLockManager.pathDigest('other/result.txt'),
              ),
            ),
          );
          expect(changed, (true, false));
        },
      );
    }
    test(
      'TC-035/036 ordered approvals are session scoped, exact and single use',
      () async {
        final queue = await db.transaction((r) {
          for (var i = 0; i < 3; i++) {
            final child = spawn(r, root, 'child $i');
            r.transition(child, AgentStatus.running);
            r.recordStep(child, 'assistant', 'request');
            r.requestApproval(child, 'write', {'path': 'file$i'}, 'save');
          }
          return r.pendingApprovals('chat');
        });
        expect(queue.map((q) => q['arguments_json']), [
          '{"path":"file0"}',
          '{"path":"file1"}',
          '{"path":"file2"}',
        ]);
        final key = queue.first['id'] as String;
        final id = queue.first['agent_id'] as String;
        await expectLater(
          db.transaction(
            (r) => r.resolveApproval('other', key, approved: true),
          ),
          throwsStateError,
        );
        await db.transaction(
          (r) => r.resolveApproval('chat', key, approved: true),
        );
        Future<String> invoke(String call, String path) => db.transaction(
          (r) => r.beginTool(
            id,
            1,
            call,
            'write',
            {'path': path},
            sideEffect: true,
            approvalId: key,
          ),
        );
        await expectLater(invoke('a', 'different'), throwsStateError);
        final execution = await invoke('b', 'file0');
        await db.transaction((r) => r.finishTool(id, execution, 'saved'));
        await expectLater(invoke('c', 'file0'), throwsStateError);
        expect(await db.transaction((r) => r.snapshot(id)['tools']), ['read']);
        expect(
          await db.transaction((r) => r.pendingApprovals('chat').length),
          2,
        );
      },
    );
    test(
      'concurrent event batches preserve all 800 sequence numbers',
      () async {
        await Future.wait([
          for (var i = 0; i < 8; i++)
            db.transaction((r) {
              for (var j = 0; j < 100; j++) {
                r.event(root, 'PROGRESS', {'writer': i, 'n': j});
              }
            }),
        ]);
        final events = await db.transaction(
          (r) => r.events(r.agent(root)['task_id'] as String, after: 3),
        );
        expect(
          events.map((e) => e['sequence']),
          List.generate(800, (i) => i + 4),
        );
      },
    );
    test(
      'TC-038 interrupted writes require reconciliation even with a new call ID',
      () async {
        final id = await db.transaction((r) {
          final child = spawn(r, root, 'inspect');
          r.transition(child, AgentStatus.running);
          final step = r.recordStep(child, 'assistant', 'tool call');
          final approval = r.requestApproval(child, 'write', {}, 'test');
          r.resolveApproval('chat', approval, approved: true);
          r.beginTool(
            child,
            step,
            'call1',
            'write',
            {},
            sideEffect: true,
            approvalId: approval,
          );
          return child;
        });
        final reopened = SubAgentStore(dir.path);
        await reopened.transaction((r) {
          r.interruptExpired(DateTime.now().add(const Duration(hours: 1)));
          r.transition(id, AgentStatus.queued);
          r.transition(id, AgentStatus.running);
        });
        expect(
          await reopened.transaction((r) => r.uncertainWrites(id).length),
          1,
        );
        await expectLater(
          reopened.transaction(
            (r) => r.beginTool(id, 1, 'call2', 'write', {}, sideEffect: true),
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'CONFIRM_WRITE_REQUIRED',
            ),
          ),
        );
      },
    );
    for (final status in [
      AgentStatus.waitingInput,
      AgentStatus.waitingApproval,
    ]) {
      test(
        'timeout only applies to its own ${status.sql} generation',
        () async {
          final (id, first, second) = await db.transaction((r) {
            final child = spawn(r, root, 'edit wait');
            r.transition(child, AgentStatus.running);
            void wait() {
              if (status == AgentStatus.waitingInput) {
                r.sendMessage(child, root, 'question', 'which?');
                r.transition(child, status);
              } else {
                r.requestApproval(child, 'write', {}, 'check');
              }
            }

            wait();
            final old = r.activeWait(child)!;
            r.updateTask(root, child, 'new', 'new instructions');
            wait();
            return (child, old, r.activeWait(child)!);
          });
          expect(first, isNot(second));
          await db.transaction((r) => r.expireWait(id, status, first));
          expect((await db.getAgent(id))['status'], status.sql);
          await db.transaction((r) => r.expireWait(id, status, second));
          final row = await db.getAgent(id);
          expect(row['status'], 'FAILED');
          expect(row['result_summary'], '${status.sql}_TIMEOUT');
          expect(await db.getPendingApprovals('chat'), isEmpty);
        },
      );
    }
    test(
      'deduplicate messages, wake on reply and version objectives',
      () async {
        final id = await db.transaction((r) {
          final child = spawn(r, root, 'old');
          r.transition(child, AgentStatus.running);
          r.transition(child, AgentStatus.waitingInput);
          r.sendMessage(child, root, 'question', 'which?');
          for (var i = 0; i < 2; i++) {
            r.sendMessage(root, child, 'reply', 'B', messageId: 'reply');
          }
          r.updateTask(root, child, 'new', 'focus B');
          return child;
        });
        final row = await db.transaction((r) => r.agent(id));
        expect(row['status'], 'RUNNING');
        expect(row['version'], 2);
        expect(row['objective'], 'new');
        expect(
          await db.transaction(
            (r) => r.messages(id).map((m) => m['sequence']).toList(),
          ),
          [1, 2],
        );
      },
    );
    test(
      'updated objective keeps the original and delivers the latest reason after reopen',
      () async {
        final id = await db.transaction((r) {
          final id = spawn(r, root, 'initial objective');
          r.updateTask(root, id, 'replacement', 'superseded reason');
          r.updateTask(root, id, 'final target', 'focus on section B');
          return id;
        });
        final reopened = SubAgentStore(dir.path);
        final rows = (await reopened.details(id))['版本'] as List;
        expect(rows.map((v) => v['objective']), [
          'initial objective',
          'replacement',
          'final target',
        ]);
        expect(rows.map((v) => v['version']), [1, 2, 3]);
        final prompt = await reopened.transaction(
          (r) => jsonEncode(r.buildContext(id)),
        );
        expect(prompt, contains('focus on section B'));
        expect(prompt, isNot(contains('superseded reason')));
      },
    );

    test(
      'child messages cannot synthesize results or resume their own parent',
      () async {
        final ids = await db.transaction((r) {
          final tree = _treeRoot(r);
          final lead = spawn(r, tree, 'lead');
          r.transition(lead, AgentStatus.running);
          final child = spawn(r, lead, 'child');
          r.transition(child, AgentStatus.running);
          r.transition(lead, AgentStatus.waitingInput);
          r.sendAgentMessage(
            fromAgentId: child,
            toAgentId: lead,
            type: 'reply',
            content: 'progress',
          );
          return [lead, child];
        });
        expect((await db.getAgent(ids.first))['status'], 'WAITING_INPUT');
        for (final reserved in [
          'result',
          'previous_result',
          'rework',
          'denied',
        ]) {
          await expectLater(
            db.transaction(
              (r) => r.sendAgentMessage(
                fromAgentId: ids.last,
                toAgentId: ids.first,
                type: reserved,
                content: 'invalid',
              ),
            ),
            throwsStateError,
          );
        }
        expect(await db.getMessages(ids.first), hasLength(1));
      },
    );
    test('TC-037 preserve original completion and cap rework at two', () async {
      final ids = await db.transaction((r) {
        var child = spawn(r, root, 'verify');
        final ids = <String>[];
        for (var i = 0; i < 3; i++) {
          if (i > 0) child = r.rework(root, child, 'try again');
          ids.add(child);
          r.transition(child, AgentStatus.running);
          r.recordStep(child, 'assistant', 'internal-$i');
          r.submitResult(child, {
            'summary': 'done-$i',
            'status': 'completed',
            'artifacts': [],
            'evidence': ['test'],
          });
        }
        return ids;
      });
      for (var i = 0; i < ids.length; i++) {
        final instance = await db.getAgent(ids[i]);
        expect(instance['version'], i + 1);
        expect(instance['result_summary'], 'done-$i');
      }
      final last = ids.last;
      final prompt = await db.transaction(
        (r) => jsonEncode(r.buildContext(last)),
      );
      expect(prompt, contains('done-1'));
      expect(prompt, isNot(contains('internal-1')));
      final history = (await db.details(last))['历史执行'] as List;
      expect(history, hasLength(3));
      expect(history.first['submitted_result'], contains('done-0'));
      await expectLater(
        db.transaction((r) => r.rework(root, ids.last, 'again')),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'REWORK_LIMIT'),
        ),
      );
      expect(
        await db.transaction(
          (r) => ids.map((id) => r.agent(id)['status']).toList(),
        ),
        everyElement('COMPLETED'),
      );
    });
    test(
      'context isolates sibling content and retains static prefix after update',
      () async {
        final result = await db.transaction((r) {
          final a = spawn(r, root, 'review A'), b = spawn(r, root, 'secret B');
          r.transition(b, AgentStatus.running);
          r.recordStep(b, 'assistant', 'private thought');
          final before = r.buildContext(a);
          r.updateTask(root, a, 'review changes', 'new goal');
          final after = r.buildContext(a);
          return [
            jsonEncode(before.take(3).toList()),
            jsonEncode(after.take(3).toList()),
            jsonEncode(after),
          ];
        });
        expect(result.first, result[1]);
        expect(result.first, contains('调研员'));
        expect(result.first, contains('user_approval_per_call'));
        expect(result.first, contains('budget_policy'));
        expect(result.last, contains('review changes'));
        expect(result.last, isNot(contains('secret B')));
        expect(result.last, isNot(contains('private thought')));
      },
    );
    test(
      'progress batches flush at 20, on timer and at close, resume by cursor',
      () async {
        final tree = await db.transaction(
          (r) => r.agent(root)['task_id'] as String,
        );
        final errors = <Object>[];
        final bus = EventBus(db, onError: (e, st) => errors.add(e));
        for (var i = 0; i < 20; i++) {
          bus.progress(root, {'step': i});
        }
        final first = await bus
            .watchTaskTree(tree, after: 3)
            .take(20)
            .toList()
            .timeout(const Duration(seconds: 5));
        expect(first.map((e) => e.id).toSet(), hasLength(20));
        bus.progress(root, {'step': 20});
        final next = await bus
            .watchTaskTree(tree, after: first.last.sequence)
            .first
            .timeout(const Duration(seconds: 5));
        expect(next.payload['step'], 20);
        bus.progress(root, {'step': 21});
        await bus.close();
        expect(errors, isEmpty);
        expect(
          await db.transaction(
            (r) => r.events(tree, after: next.sequence).length,
          ),
          1,
        );
      },
    );
    test('expired lease leaves paused and terminal states intact', () async {
      final ids = await db.transaction((r) {
        final a = spawn(r, root, 'a'),
            b = spawn(r, root, 'b'),
            c = spawn(r, root, 'c');
        r.transition(a, AgentStatus.paused);
        r.transition(b, AgentStatus.cancelled);
        return [a, b, c];
      });
      final expired = await db.transaction(
        (r) => r.interruptExpired(DateTime.now().add(const Duration(hours: 1))),
      );
      expect(expired, unorderedEquals([root, ids.last]));
    });
  });
}
