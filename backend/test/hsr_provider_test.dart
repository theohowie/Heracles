import 'dart:convert';
import 'dart:io';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:heracles_backend/src/sub_agent/resources.dart';
import 'package:heracles_backend/src/sub_agent/store.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  for (final provider in BackendProvider.values) {
    for (final streaming in [true, false]) {
      test(
        'TC-034 ${provider.name} stream=$streaming propagates 429 and 503 headers',
        () async {
          final dir = await Directory.systemTemp.createTemp('hsr-retry-');
          addTearDown(() => dir.delete(recursive: true));
          final store = SubAgentStore(dir.path);
          void checkReleased() {
            final db = sqlite3.open(store.path);
            try {
              expect(db.select('SELECT * FROM runtime_tickets'), isEmpty);
            } finally {
              db.close();
            }
          }

          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          var requests = 0;
          server.listen((request) async {
            await request.drain<void>();
            final response = request.response;
            response.statusCode = ++requests == 1 ? 429 : 503;
            response.headers.contentType = ContentType.json;
            response.headers.set('Retry-After', '${requests + 1}');
            response.write(
              jsonEncode({
                'error': {'message': 'busy'},
              }),
            );
            await response.close();
          });
          final client = HeraclesAgent.buildClientFor(
            BackendConfig(
              provider: provider,
              apiKey: 'local-test',
              baseUrl: 'http://127.0.0.1:${server.port}/v1',
              modelName: 'fixture',
            ),
            maxRetries: 0,
          );
          final delays = <Duration>[];
          final limiter = ProviderRateLimiter(
            sleep: (delay) async {
              checkReleased();
              delays.add(delay);
            },
          );
          final messages = [UserMessage.text('test')];
          final model = ModelConfig(model: 'fixture', maxTokens: 128);
          await expectLater(
            limiter.run(provider.name, 128, () async {
              if (streaming) {
                final stream = await client.stream(
                  messages,
                  modelConfig: model,
                );
                await stream.drain<void>();
              } else {
                await client.generate(messages, modelConfig: model);
              }
            }, store: store),
            throwsA(
              isA<TransientModelError>().having(
                (e) => e.status,
                'HTTP status',
                503,
              ),
            ),
          );
          checkReleased();
          expect(requests, 4);
          expect(delays.map((d) => d.inSeconds), [2, 3, 4]);
        },
      );
    }
  }
}
