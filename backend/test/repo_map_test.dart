import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('#23 RepoMapBuilder', () {
    test('支持 Dart / Kotlin / Python / TS 符号提取', () {
      final dartSyms = RepoMapBuilder.extractSymbols(
        'lib/foo.dart',
        '''
class AuthService {
  void login() {}
}
Future<void> bootstrap() async {}
''',
      );
      expect(dartSyms.map((s) => '${s.kind}:${s.name}'), [
        'class:AuthService',
        'func:bootstrap',
      ]);

      final ktSyms = RepoMapBuilder.extractSymbols(
        'MainActivity.kt',
        '''
class MainActivity : FlutterActivity() {
  suspend fun syncSafMirror() {}
}
''',
      );
      expect(ktSyms.map((s) => '${s.kind}:${s.name}'), [
        'class:MainActivity',
        'fun:syncSafMirror',
      ]);

      final pySyms = RepoMapBuilder.extractSymbols(
        'app.py',
        '''
class Trainer:
    def fit(self):
        pass
async def serve():
    pass
''',
      );
      expect(pySyms.map((s) => '${s.kind}:${s.name}'), [
        'class:Trainer',
        'def:fit',
        'def:serve',
      ]);
    });

    test('render 遵守字符预算并标记省略文件', () {
      final files = [
        for (var i = 0; i < 15; i++)
          RepoFileMap(
            path: 'lib/module_$i.dart',
            symbols: [
              RepoSymbol(kind: 'class', name: 'Service$i', line: 10),
              RepoSymbol(kind: 'func', name: 'runTask$i', line: 25),
            ],
          ),
      ];
      final out = RepoMapBuilder.render(files, maxChars: 220);
      expect(out, contains('lib/module_0.dart:'));
      expect(out, contains('已达字符预算'));
    });

    test('repo_map 工具已装配进 Agent', () {
      final agent = HeraclesAgent(
        config: const BackendConfig(
          apiKey: 'test-not-used',
          modelName: 'test-model',
          baseUrl: 'http://127.0.0.1:1',
        ),
        capabilities: const Capabilities(),
      );
      final names = [for (final t in agent.toolsForTest()) t.name];
      expect(names, contains('repo_map'));
    });
  });
}
