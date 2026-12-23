import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

String _text(AgentToolResult r) {
  final parts = r.contents ??
      (r.content == null ? const <UserContentPart>[] : <UserContentPart>[r.content!]);
  return parts.map((p) => p is TextPart ? p.text : p.toString()).join('\n');
}

class _FakeWs extends WorkspaceCapability {
  final Map<String, String> files = <String, String>{};

  @override
  Future<CapabilityResult> read(
    String path, {
    int offset = 1,
    int limit = 200,
  }) async {
    final c = files[path];
    if (c == null) return CapabilityFailure('not found: $path');
    return CapabilitySuccess(c);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('extractFileOutline extracts class and function lines', () {
    const src = '''
class Foo {
  void bar() {}
}
def hello(x):
    return x
function baz() {}
''';
    final outline = extractFileOutline(src);
    expect(outline, hasLength(3));
    expect(outline[0], contains('class Foo'));
    expect(outline[1], contains('def hello'));
    expect(outline[2], contains('function baz'));
  });

  test('workspace_extra runs check_toolchain, file_outline, and read_notebook',
      () async {
    final ws = _FakeWs();
    ws.files['a.dart'] = 'class MyService {}\n';
    ws.files['demo.ipynb'] =
        '{"cells":[{"cell_type":"code","source":["print(1)"]}]}';
    final caps = Capabilities(workspace: ws);
    final tools = buildExtendedTools(ToolFactory(caps), caps);
    final extra = tools.firstWhere((t) => t.name == 'workspace_extra');

    final outline = await extra.executable!(<String, dynamic>{
      'action': 'file_outline',
      'path': 'a.dart',
    });
    expect(_text(outline), contains('class MyService'));

    final nb = await extra.executable!(<String, dynamic>{
      'action': 'read_notebook',
      'path': 'demo.ipynb',
    });
    expect(_text(nb), contains('print(1)'));

    final tc = await extra.executable!(<String, dynamic>{
      'action': 'check_toolchain',
    });
    expect(_text(tc), contains('git:'));
  });

  test('extended capability tools fail closed when host capabilities absent',
      () async {
    const caps = Capabilities();
    final tools = buildExtendedTools(const ToolFactory(caps), caps);
    expect(tools, hasLength(6));
    for (final name in [
      'lsp_action',
      'session_memory_action',
      'orchestration_action',
      'ecosystem_action',
      'android_media_action',
    ]) {
      final t = tools.firstWhere((x) => x.name == name);
      final r = await t.executable!(<String, dynamic>{'action': 'diagnostics'});
      expect(_text(r), contains('未挂载'));
    }
  });
}
