import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

String _text(AgentToolResult r) {
  final parts = r.contents ??
      (r.content == null ? const <UserContentPart>[] : <UserContentPart>[r.content!]);
  return parts.map((p) => p is TextPart ? p.text : p.toString()).join('\n');
}

class _FakeSettings implements SettingsCapability {
  final Map<String, dynamic> store = <String, dynamic>{'appearance': 'dark'};

  @override
  Future<CapabilityResult> listSettings() async =>
      CapabilitySuccess('appearance=${store['appearance']}');

  @override
  Future<CapabilityResult> updateSetting({
    required String key,
    required dynamic value,
  }) async {
    store[key] = value;
    return CapabilitySuccess('updated $key=$value');
  }
}

void main() {
  test('isSecretSettingKey blocks credential-like keys', () {
    expect(isSecretSettingKey('apiKey'), isTrue);
    expect(isSecretSettingKey('api_key'), isTrue);
    expect(isSecretSettingKey('bot_token'), isTrue);
    expect(isSecretSettingKey('appearance'), isFalse);
    expect(isSecretSettingKey('image_gen_enabled'), isFalse);
  });

  test('fails closed when SettingsCapability is absent', () async {
    const caps = Capabilities();
    final tools = buildSettingsTools(const ToolFactory(caps), caps);
    final res = await tools
        .firstWhere((t) => t.name == 'update_setting')
        .executable!(<String, dynamic>{'key': 'appearance', 'value': 'dark'});
    expect(_text(res), contains('不支持修改'));
  });

  test('list_settings and update_setting work and reject secrets', () async {
    final fake = _FakeSettings();
    final caps = Capabilities(settings: fake);
    final tools = buildSettingsTools(ToolFactory(caps), caps);
    final listTool = tools.firstWhere((t) => t.name == 'list_settings');
    final updTool = tools.firstWhere((t) => t.name == 'update_setting');

    expect(_text(await listTool.executable!(const <String, dynamic>{})),
        contains('appearance=dark'));

    final ok = await updTool
        .executable!(<String, dynamic>{'key': 'appearance', 'value': 'light'});
    expect(_text(ok), contains('updated appearance=light'));
    expect(fake.store['appearance'], 'light');

    final blocked = await updTool
        .executable!(<String, dynamic>{'key': 'api_key', 'value': 'sk-123'});
    expect(_text(blocked), contains('不允许'));
    expect(fake.store.containsKey('api_key'), isFalse);
  });
}
