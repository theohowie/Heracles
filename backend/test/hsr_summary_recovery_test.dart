import 'dart:io';
import 'dart:convert';
import 'package:path/path.dart' as p;

import 'package:heracles_backend/heracles_backend.dart';
import 'package:heracles_backend/sub_agent.dart';
import 'package:test/test.dart';

Future<String> _seed(SubAgentStore db, {bool complete = true}) =>
    db.transaction((r) {
      final root = r.createRoot(
        session: 'chat',
        objective: 'aggregate',
        provider: 'test',
        model: 'm',
        allowedTools: [],
      );
      r.bindRoot(root, 'workspace', 'provider');
      final child = r.spawnDelegatedTask(
        parentAgentId: root,
        objective: 'one',
        profile: 'researcher',
        allowedTools: [],
        contextSummary: '',
      );
      r.transition(child, AgentStatus.running);
      if (complete) {
        r.transition(child, AgentStatus.completed, summary: 'ready');
      }
      return root;
    });

Future<void> _expire(SubAgentStore db) => db.transaction((r) {
  r.interruptExpired(DateTime.now().add(const Duration(minutes: 3)));
});

void main() {
  late Directory dir;
  late SubAgentStore store;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hsr-publish-');
    store = SubAgentStore(dir.path);
  });
  tearDown(() async => dir.delete(recursive: true));

  for (final published in [false, true]) {
    test(
      'recover prepared summary after restart, chat already saved = $published',
      () async {
        final root = await _seed(store);
        final task = (await store.getAgent(root))['task_id'] as String;
        final file = File(p.join(dir.path, 'chat.jsonl'));
        await file.writeAsString(
          '{"role":"assistant","text":"irrelevant","root_task_id":"other"}\n',
          flush: true,
        );
        final point = published ? 'after' : 'before';
        final worker = await Process.run(Platform.resolvedExecutable, [
          'run',
          'test/fixtures/hsr/summary_worker.dart',
          dir.path,
          root,
          task,
          point,
        ]);
        expect(worker.exitCode, isNot(0));
        expect(
          await File(p.join(dir.path, 'crash-point')).readAsString(),
          point,
          reason: worker.stderr.toString(),
        );
        Future<List<Map>> history() async => (await file.readAsLines())
            .map((line) => jsonDecode(line) as Map)
            .where((e) => e['role'] == 'assistant' && e['root_task_id'] == task)
            .toList();
        expect(await history(), hasLength(published ? 1 : 0));
        await _expire(store);
        final reopened = SubAgentStore(dir.path);
        final writes = <String>[];
        final errors = <Object>[];
        final session = DelegationSession(
          store: reopened,
          sid: 'chat',
          goal: 'aggregate',
          workspace: 'workspace',
          providerKey: 'provider',
          config: const BackendConfig(
            apiKey: '',
            modelName: 'm',
            baseUrl: 'http://127.0.0.1:1/v1',
          ),
          registry: ToolRegistry([]),
          onError: (e, _) => errors.add(e),
          findPublishedSummary: (tree) async {
            expect(tree, task);
            return (await history()).firstOrNull?['text'] as String?;
          },
          append: (tree, text) async {
            expect(tree, task);
            writes.add(text);
            await file.writeAsString(
              '${jsonEncode({'role': 'assistant', 'text': text, 'root_task_id': tree})}\n',
              mode: FileMode.append,
              flush: true,
            );
          },
        );
        try {
          await session.recover(root, root);
          await session.afterTurn();
          expect(session.finished, isTrue);
          expect(writes, published ? isEmpty : ['recorded summary']);
          expect(errors, isEmpty);
          expect((await history()).single['text'], 'recorded summary');
          final agent = await reopened.getAgent(root);
          expect(agent['status'], 'COMPLETED');
          expect(agent['result_summary'], 'recorded summary');
          final rows = (await reopened.dashboard('chat'))['agents'] as List;
          expect(
            rows.singleWhere(
              (a) => a['id'] == root,
            )['summary_already_published'],
            published ? 1 : 0,
          );
          expect(rows.singleWhere((a) => a['depth'] == 1)['steps'], 0);
          await expectLater(session.recover(root, root), throwsStateError);
        } finally {
          await session.current?.close();
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
  test(
    'unfinished children and uncertain chat reads keep the root interrupted',
    () async {
      final root = await _seed(store, complete: false);
      await expectLater(
        store.checkpointSummary(root, 'premature'),
        throwsStateError,
      );
      await _expire(store);
      await expectLater(
        store.recover(
          root,
          root,
          'chat',
          'workspace',
          'provider',
          'm',
          false,
          summaryOnly: true,
        ),
        throwsStateError,
      );
      expect((await store.getAgent(root))['status'], 'INTERRUPTED');
      final session = DelegationSession(
        store: store,
        sid: 'chat',
        goal: 'aggregate',
        workspace: 'workspace',
        providerKey: 'provider',
        config: const BackendConfig(apiKey: '', modelName: 'm'),
        registry: ToolRegistry([]),
        append: (_, _) async => fail('unexpected write'),
        findPublishedSummary: (_) async =>
            throw StateError('unreadable history'),
        onError: (e, _) => fail('$e'),
      );
      await expectLater(session.recover(root, root), throwsStateError);
      expect((await store.getAgent(root))['status'], 'INTERRUPTED');
    },
  );
}
