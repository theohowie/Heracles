import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

String _text(AgentToolResult r) {
  final parts = r.contents ??
      (r.content == null ? const <UserContentPart>[] : <UserContentPart>[r.content!]);
  return parts.map((p) => p is TextPart ? p.text : p.toString()).join('\n');
}

class _FakeBrowser implements BrowserCapability {
  final List<String> calls = <String>[];

  @override
  Future<CapabilityResult> navigate(String url) async {
    calls.add('navigate:$url');
    return CapabilitySuccess('opened $url');
  }

  @override
  Future<CapabilityResult> click(String selector) async {
    calls.add('click:$selector');
    return CapabilitySuccess('clicked $selector');
  }

  @override
  Future<CapabilityResult> inputText(String selector, String text) async {
    calls.add('type:$selector=$text');
    return CapabilitySuccess('typed into $selector');
  }

  @override
  Future<CapabilityResult> scroll(String direction) async {
    calls.add('scroll:$direction');
    return CapabilitySuccess('scrolled $direction');
  }

  @override
  Future<CapabilityResult> readDom() async => const CapabilitySuccess('<html>ok</html>');

  @override
  Future<CapabilityResult> screenshot() async => const CapabilitySuccess('shot.png');

  @override
  Future<CapabilityResult> readConsoleLogs() async =>
      const CapabilitySuccess('[error] ReferenceError: foo is not defined');
}

void main() {
  test('isAllowedBrowserUrl allows http/https only', () {
    expect(isAllowedBrowserUrl('https://example.com'), isTrue);
    expect(isAllowedBrowserUrl('http://localhost:3000'), isTrue);
    expect(isAllowedBrowserUrl('file:///etc/passwd'), isFalse);
    expect(isAllowedBrowserUrl('javascript:alert(1)'), isFalse);
  });

  test('fails closed when browser capability is absent', () async {
    const caps = Capabilities();
    final tools = buildBrowserTools(const ToolFactory(caps), caps);
    final res = await tools.first.executable!(<String, dynamic>{
      'action': 'console_logs',
    });
    expect(_text(res), contains('未挂载'));
  });

  test('executes navigate, click, type, and console_logs', () async {
    final fake = _FakeBrowser();
    final caps = Capabilities(browser: fake);
    final tool = buildBrowserTools(ToolFactory(caps), caps).first;

    final badUrl = await tool.executable!(<String, dynamic>{
      'action': 'navigate',
      'url': 'javascript:alert(1)',
    });
    expect(_text(badUrl), contains('不支持'));

    await tool.executable!(<String, dynamic>{
      'action': 'navigate',
      'url': 'https://example.com',
    });
    await tool.executable!(<String, dynamic>{
      'action': 'click',
      'selector': '#submit',
    });
    await tool.executable!(<String, dynamic>{
      'action': 'type',
      'selector': '#q',
      'text': 'heracles',
    });
    final logs = await tool.executable!(<String, dynamic>{
      'action': 'console_logs',
    });

    expect(fake.calls, [
      'navigate:https://example.com',
      'click:#submit',
      'type:#q=heracles',
    ]);
    expect(_text(logs), contains('ReferenceError'));
  });
}
