import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles_backend/heracles_backend.dart'
    show BackendProvider, SubAgentRole;
import 'package:heracles/services/sub_agent_controller.dart';
import 'package:heracles_backend/sub_agent.dart';

Future<void> _pause(SubAgentStore store, String child) =>
    store.transaction((r) => r.transition(child, AgentStatus.paused));

Future<Object?> _message(SubAgentStore store, String child) =>
    store.transaction((r) => r.messages(child).single['content']);

void main() {
  test('local role can use a keyless loopback endpoint', () {
    const settings = AppSettings(
      providers: [
        ModelProviderConfig(
          id: 'local',
          name: 'Local',
          baseUrl: 'http://127.0.0.1:8080/v1',
          model: 'base',
        ),
        ModelProviderConfig(
          id: 'external',
          name: 'External',
          baseUrl: 'https://example.invalid/v1',
          model: 'base',
        ),
      ],
      subAgentModelOverrides: {
        ' Reviewer ': 'local::review',
        'coder': 'external::write',
      },
    );
    final routes = resolveRoleModels(settings);
    expect(routes.keys, [SubAgentRole.reviewer]);
    expect(routes.values.single.config.modelName, 'review');
  });
  test(
    'role overrides use configured provider limits and reject invalid roles',
    () {
      const settings = AppSettings(
        providers: [
          ModelProviderConfig(
            id: 'custom',
            name: 'My provider',
            baseUrl: 'http://localhost/v1',
            model: 'base',
            apiKey: 'test-only',
            protocol: ProviderProtocol.anthropic,
            maxOutputTokens: 4096,
            contextLength: 32000,
            enabled: true,
          ),
        ],
        subAgentModelOverrides: {
          'researcher': 'custom::search',
          'reviewer': 'missing::review',
          'coder': 'custom::',
          'unknown': 'custom::unexpected',
        },
      );
      final models = resolveRoleModels(settings);
      expect(models.keys, [SubAgentRole.researcher]);
      final selected = models.values.single;
      expect(selected.providerKey, 'custom');
      expect(selected.config.modelName, 'search');
      expect(selected.config.provider, BackendProvider.anthropic);
      expect(selected.config.maxOutputTokens, 4096);
      expect(selected.config.modelWindowTokens, 32000);
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('heracles/command');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
    'offline commands are scoped to the exact paused task and workspace',
    () async {
      final dir = await Directory.systemTemp.createTemp('hsr-ui');
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'subAgent.directory') return dir.path;
        expect(call.method, 'subAgent.command');
        return {'ok': false, 'offline': true};
      });
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await dir.delete(recursive: true);
      });
      final ui = await SubAgentController.open('chat', workspace: 'work');
      final (root, child) = await ui.store.transaction((r) {
        final parent = r.createRoot(
          session: 'chat',
          objective: 'goal',
          provider: 'p',
          model: 'm',
          allowedTools: [],
        );
        r.bindRoot(parent, 'work', 'p');
        final id = r.spawnDelegatedTask(
          parentAgentId: parent,
          objective: 'task',
          profile: 'researcher',
          allowedTools: [],
          contextSummary: '',
        );
        return (parent, id);
      });
      await expectLater(ui.command(root, 'cancel', child), throwsStateError);
      await _pause(ui.store, child);
      final budget = ((await ui.details(child))['资源消耗'] as List).single;
      expect(budget['模型调用次数'], 0);
      expect(budget['模型调用上限'], 12);
      for (final other in [
        await SubAgentController.open('chat', workspace: 'other'),
        await SubAgentController.open('other', workspace: 'work'),
      ]) {
        await expectLater(other.details(child), throwsStateError);
        await expectLater(
          other.command(root, 'cancel', child),
          throwsStateError,
        );
      }
      await ui.command(root, 'update', child, 'new objective');
      await ui.command(root, 'message', child, 'note');
      expect((await ui.store.getAgent(child))['objective'], 'new objective');
      expect(await _message(ui.store, child), 'note');
      await ui.command(root, 'cancel', child);
      expect((await ui.store.getAgent(child))['status'], 'CANCELLED');
      expect((await ui.store.getAgent(root))['status'], 'CANCELLED');
    },
  );
}
