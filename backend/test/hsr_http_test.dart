import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:heracles_backend/sub_agent.dart';
import 'package:test/test.dart';

void main() {
  test(
    'role binding survives restart and key rotation but rejects an endpoint switch',
    () async {
      final dir = await Directory.systemTemp.createTemp('hsr-route');
      final store = SubAgentStore(dir.path);
      DelegationSession create(String address, String key) => DelegationSession(
        store: store,
        sid: 'chat',
        goal: 'goal',
        workspace: 'work',
        providerKey: 'root',
        config: const BackendConfig(apiKey: 'main-secret', modelName: 'main'),
        registry: ToolRegistry([]),
        roleModels: {
          'reviewer': RoleModel(
            'custom',
            BackendConfig(apiKey: key, modelName: 'review', baseUrl: address),
          ),
        },
        append: (_, _) async => fail('unexpected wake'),
        onError: (e, _) => fail(e.toString()),
      );
      final first = create('http://localhost:1234/v1', 'secret-a');
      final changed = create('http://localhost:1235/v1', 'secret-a');
      final rotated = create('http://localhost:1234/v1', 'secret-b');
      addTearDown(() async {
        for (final session in [first, changed, rotated]) {
          await session.current?.close();
        }
        await dir.delete(recursive: true);
      });
      final result = await first.handle('delegate_task', {
        'objective': 'review code',
        'profile_id': 'reviewer',
        'allowed_tools': [],
        'context_summary': 'brief',
        'model_id': 'untrusted-override',
      });
      final id = result['agent_id'] as String, root = first.current!.root;
      await first.current!.control(id, 'pause');
      expect((await store.getAgent(id))['model_id'], 'review');
      await expectLater(
        changed.recover(root, id),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'MODEL_BINDING_CHANGED',
          ),
        ),
      );
      expect((await store.getAgent(id))['status'], 'PAUSED');
      await rotated.recover(root, id);
      expect((await store.getAgent(id))['status'], 'QUEUED');
      final bytes = latin1.decode(await File(store.path).readAsBytes());
      for (final secret in [
        'main-secret',
        'secret-a',
        'secret-b',
        'localhost:1234',
      ]) {
        expect(bytes, isNot(contains(secret)));
      }
    },
  );

  test(
    'TC-031/034 HTTP 429 then split SSE tool results wake one summary',
    () async {
      final dir = await Directory.systemTemp.createTemp('hsr-http');
      final store = SubAgentStore(dir.path);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <String, int>{};
      final publications = <String>[];
      final errors = <Object>[];
      final parents = <String>[];
      server.listen((req) async {
        final payload = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
        final prompt = jsonEncode(payload['messages']);
        final response = req.response;
        final override =
            payload['stream'] == true && prompt.contains('task-alpha');
        expect(payload['model'], override ? 'role-model' : 'fixture');
        expect(
          req.headers.value('authorization'),
          override ? 'Bearer role-secret' : 'Bearer local-test',
        );
        if (payload['stream'] != true) {
          parents.add(prompt);
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'model': 'fixture',
              'choices': [
                {
                  'index': 0,
                  'message': {'role': 'assistant', 'content': 'both ready'},
                  'finish_reason': 'stop',
                },
              ],
            }),
          );
        } else {
          final name = prompt.contains('task-alpha') ? 'alpha' : 'beta';
          expect(
            prompt,
            isNot(contains(name == 'alpha' ? 'task-beta' : 'task-alpha')),
          );
          expect(
            jsonEncode(payload['tools']),
            isNot(contains('delegate_task')),
          );
          final count = requests.update(name, (n) => n + 1, ifAbsent: () => 1);
          if (name == 'alpha' && count == 1) {
            response.statusCode = 429;
            response.headers.contentType = ContentType.json;
            response.headers.set('Retry-After', '0');
            response.write('{"error":{"message":"busy"}}');
          } else {
            response.headers.contentType = ContentType(
              'text',
              'event-stream',
              charset: 'utf-8',
            );
            final args = jsonEncode({
              'status': 'completed',
              'summary': 'verified-$name',
              'evidence': ['report'],
              'artifacts': [],
            });
            for (var i = 0; i < 2; i++) {
              final frame = {
                'id': name,
                'model': 'fixture',
                'choices': [
                  {
                    'index': 0,
                    'delta': {
                      'tool_calls': [
                        {
                          'index': 0,
                          if (i == 0) 'id': 'call-$name',
                          'type': 'function',
                          'function': {
                            if (i == 0) 'name': 'submit_task_result',
                            'arguments': i == 0
                                ? args.substring(0, 12)
                                : args.substring(12),
                          },
                        },
                      ],
                    },
                    'finish_reason': i == 1 ? 'tool_calls' : null,
                  },
                ],
              };
              response.write('data: ${jsonEncode(frame)}\n\n');
              await response.flush();
            }
            response.write('data: [DONE]\n\n');
          }
        }
        await response.close();
      });
      final session = DelegationSession(
        store: store,
        sid: 'chat',
        goal: 'review',
        registry: ToolRegistry([]),
        roleModels: {
          'researcher': RoleModel(
            'search-provider',
            BackendConfig(
              apiKey: 'role-secret',
              modelName: 'role-model',
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
            ),
          ),
        },
        config: BackendConfig(
          apiKey: 'local-test',
          modelName: 'fixture',
          provider: BackendProvider.openAiCompatible,
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
        ),
        append: (tree, text) async {
          publications.add(text);
        },
        onError: (e, _) => errors.add(e),
      );
      addTearDown(() async {
        await session.current?.close();
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      for (final task in ['task-alpha', 'task-beta']) {
        await session.handle('delegate_task', {
          'objective': task,
          'profile_id': task == 'task-alpha' ? 'researcher' : 'reviewer',
          'context_summary': 'brief',
          'allowed_tools': [],
        });
      }
      await session.afterTurn();
      for (var i = 0; i < 250 && !session.finished && errors.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      expect(errors, isEmpty);
      expect(session.finished, isTrue);
      expect(requests, {'alpha': 2, 'beta': 1});
      expect(parents.single, contains('verified-alpha'));
      expect(parents.single, contains('verified-beta'));
      expect(publications, ['both ready']);
      final rows = await store.getAgents('chat');
      expect(rows, hasLength(3));
      expect(
        rows.singleWhere((a) => a['profile_id'] == 'researcher')['model_id'],
        'role-model',
      );
      expect(rows.map((a) => a['status']), everyElement('COMPLETED'));
    },
  );
}
