import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/tool_call_card.dart';

void main() {
  testWidgets(
      'MarkdownLite renders consecutive images as 1:1 rounded 2x2 grid with +N mask and gallery tap',
      (tester) async {
    final md = [
      '![img1](/tmp/nonexistent_1.png)',
      '![img2](/tmp/nonexistent_2.png)',
      '![img3](/tmp/nonexistent_3.png)',
      '![img4](/tmp/nonexistent_4.png)',
      '![img5](/tmp/nonexistent_5.png)',
      '![img6](/tmp/nonexistent_6.png)',
    ].join('\n');

    await tester.pumpWidget(
      HueScope(
        hue: Hue.lightHue,
        child: MaterialApp(
          theme: buildHeraclesTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 360,
                child: MarkdownLite(text: md),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('markdown-image-grid')), findsOneWidget);
    // 最多展示 4 张（2 行 × 2 列），每张 1:1 正方形
    final tiles = tester.widgetList<MarkdownInlineImage>(
      find.byType(MarkdownInlineImage),
    );
    expect(tiles.length, 4);
    expect(
      tester.widgetList<AspectRatio>(find.byType(AspectRatio)).every(
            (a) => a.aspectRatio == 1.0,
          ),
      isTrue,
    );

    // 第 4 张上显示 +2 蒙版
    expect(
      find.byKey(const Key('markdown-image-overflow-mask')),
      findsOneWidget,
    );
    expect(find.text('+2'), findsOneWidget);

    // 点击第 4 张打开多图画廊，定位到 4 / 6
    await tester.tap(find.byKey(const Key('markdown-image-overflow-mask')));
    await tester.pumpAndSettle();
    expect(find.text('4 / 6'), findsOneWidget);
  });
}
