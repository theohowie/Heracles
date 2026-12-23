import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/device_browser_capability.dart';
import 'package:heracles_backend/heracles_backend.dart';

void main() {
  tearDown(() {
    DeviceBrowserCapability.activeDelegate = null;
    WebConsoleLogBuffer.instance.clear();
  });

  test('WebConsoleLogBuffer keeps latest 50 JS errors', () {
    final buf = WebConsoleLogBuffer.instance;
    buf.clear();
    for (var i = 0; i < 65; i++) {
      buf.add('error', 'msg-$i');
    }
    final snap = buf.snapshot();
    expect(snap.length, WebConsoleLogBuffer.maxEntries);
    expect(snap.first, '[error] msg-15');
    expect(snap.last, '[error] msg-64');
  });

  test('DeviceBrowserCapability fails closed when WebView not open and exposes console logs',
      () async {
    final cap = DeviceBrowserCapability();
    final nav = await cap.navigate('https://example.com');
    expect(nav, isA<CapabilityFailure>());

    WebConsoleLogBuffer.instance.add('error', 'TypeError: x is null');
    final logs = await cap.readConsoleLogs();
    expect(logs, isA<CapabilitySuccess>());
    expect((logs as CapabilitySuccess).data, contains('TypeError: x is null'));
  });
}
