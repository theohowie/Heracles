import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles_backend/heracles_backend.dart' show BackendConfig;
import 'package:heracles_backend/sub_agent.dart';

// Enter via DelegationSession so the build's default is exercised, not an
// explicitly configured test repository. No model or platform service is used.
Future<String> _delegate(SubAgentStore store, String parent, int depth) =>
    store.transaction((r) {
      r.transition(parent, AgentStatus.running);
      return r.spawnDelegatedTask(
        parentAgentId: parent,
        objective: 'child $depth',
        profile: 'researcher',
        allowedTools: [],
        contextSummary: 'fixture',
      );
    });

Future<int> _savedLimit(SubAgentStore store, String id) =>
    store.transaction((r) => r.snapshot(id)['max_depth'] as int);

void main() {
  const expected = int.fromEnvironment(
    'HSR_TEST_DEPTH',
    defaultValue: bool.fromEnvironment('HERACLES_HSR_ADVANCED') ? 3 : 1,
  );
  test(
    'compiled HSR mode enforces depth $expected through the persisted tree',
    () async {
      final dir = await Directory.systemTemp.createTemp('hsr-mode-');
      addTearDown(() => dir.delete(recursive: true));
      final store = SubAgentStore(dir.path);
      final session = DelegationSession(
        store: store,
        sid: 'mode-check',
        goal: 'root',
        config: const BackendConfig(apiKey: '', modelName: 'test'),
        registry: ToolRegistry([]),
        append: (_, _) async => fail('unexpected publish'),
        onError: (e, _) => fail(e.toString()),
      );
      expect(session.maxDepth, expected);
      final first = await session.handle('delegate_task', {
        'objective': 'child 1',
        'profile_id': 'researcher',
        'allowed_tools': <String>[],
        'context_summary': 'fixture',
      });
      addTearDown(() => session.afterTurn(cancelled: true));
      final reopened = SubAgentStore(dir.path);
      expect(await _savedLimit(reopened, session.current!.root), expected);
      var id = first['agent_id'] as String;
      for (var depth = 1; depth <= expected; depth++) {
        final node = await reopened.getAgent(id);
        expect(node['depth'], depth);
        expect(node['can_delegate'], depth < expected ? 1 : 0);
        expect(await _savedLimit(reopened, id), expected);
        if (depth < expected) id = await _delegate(reopened, id, depth + 1);
      }
      await expectLater(
        _delegate(reopened, id, expected + 1),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'limit',
            'MAX_DEPTH_EXCEEDED',
          ),
        ),
      );
      expect(await reopened.getAgents('mode-check'), hasLength(expected + 1));
    },
  );
}
