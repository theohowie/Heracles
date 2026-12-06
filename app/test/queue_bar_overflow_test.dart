import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/input_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget host({
    required double height,
    required double bottomInset,
    required List<String> queued,
  }) {
    return HueScope(
      hue: Hue.forDark(false, 0xFFFF7A45),
      child: MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(360, height),
            viewInsets: EdgeInsets.only(bottom: bottomInset),
          ),
          child: Scaffold(
            body: Column(
              children: [
                const Expanded(
                  child: ColoredBox(
                    key: Key('message-area'),
                    color: Colors.transparent,
                    child: SizedBox.expand(),
                  ),
                ),
                InputBar(
                  busy: true,
                  enabled: true,
                  providerLabel: 'test-model',
                  onSend: (_) {},
                  onStop: () {},
                  reasoningLevel: ReasoningLevel.max,
                  permission: PermissionMode.fullAccess,
                  queuedTexts: queued,
                  onQueuedSendNow: (_) {},
                  onQueuedRemove: (_) {},
                  onQueuedPin: (_) {},
                  onQueuedEdit: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('排队 6 条时排队区限高并内部滚动，不侵占消息阅读区', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final queued = [for (var i = 1; i <= 6; i++) '第 $i 条排队消息'];
    await tester.pumpWidget(host(
      height: 640,
      bottomInset: 0,
      queued: queued,
    ));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final queueBox = tester.getRect(find.byKey(const Key('queue-list')));
    final msgBox = tester.getRect(find.byKey(const Key('message-area')));

    // 640 * 0.22 = 140.8 <= 150
    expect(queueBox.height, lessThanOrEqualTo(150));
    expect(msgBox.height, greaterThan(300));
  });

  testWidgets('软键盘弹出时进一步压低排队区高度上限', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.reset);

    final queued = [for (var i = 1; i <= 6; i++) '第 $i 条排队消息'];
    await tester.pumpWidget(host(
      height: 640,
      bottomInset: 280,
      queued: queued,
    ));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final queueBox = tester.getRect(find.byKey(const Key('queue-list')));
    // (640 - 280) * 0.22 = 79.2
    expect(queueBox.height, lessThanOrEqualTo(85));
  });
}
