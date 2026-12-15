import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/message.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/message_row.dart';

void main() {
  testWidgets(
    'scrolling inside edited-files card does not jump or scroll outer chat list',
    (tester) async {
      final outerController = ScrollController();
      addTearDown(outerController.dispose);

      var leakedDepthZero = 0;
      var leakedAny = 0;

      final files = List.generate(
        8,
        (i) => HChangeFile(
          path: 'app/lib/widgets/file_$i.dart',
          added: 10 + i,
          removed: i,
        ),
      );

      final msg = HAssistantMessage(
        id: 'm1',
        text: '已完成所有文件修改。',
        changes: files,
      );

      await tester.pumpWidget(
        HueScope(
          hue: Hue.darkHue,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: NotificationListener<ScrollMetricsNotification>(
                onNotification: (n) {
                  leakedAny++;
                  if (n.depth == 0) {
                    leakedDepthZero++;
                    if (outerController.hasClients) {
                      final maxExt = n.metrics.maxScrollExtent;
                      if (maxExt - n.metrics.pixels > 1.0) {
                        outerController.jumpTo(maxExt);
                      }
                    }
                  }
                  return false;
                },
                child: ListView(
                  controller: outerController,
                  children: [
                    const SizedBox(height: 1200),
                    MessageRow(message: msg),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll outer chat list to bottom (simulating active bottom of conversation).
      outerController.jumpTo(outerController.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final beforeOuterOffset = outerController.offset;
      expect(beforeOuterOffset, greaterThan(500));

      leakedAny = 0;
      leakedDepthZero = 0;

      // Drag upward inside the edited-files card scroll box.
      final scrollBox = find.byKey(const Key('changes-card-scroll-box'));
      expect(scrollBox, findsOneWidget);
      await tester.drag(scrollBox, const Offset(0, -120));
      await tester.pumpAndSettle();

      // Outer chat list must stay at the bottom and NOT jump back to earlier messages.
      expect(outerController.offset, closeTo(beforeOuterOffset, 0.5));
      expect(leakedAny, 0);
      expect(leakedDepthZero, 0);

      // Drag downward inside the edited-files card scroll box back to top.
      await tester.drag(scrollBox, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(outerController.offset, closeTo(beforeOuterOffset, 0.5));
    },
  );
}
