import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/tool_call_card.dart';

void main() {
  testWidgets(
      'MarkdownLite renders consecutive images as 1:1 rounded 3x2 grid (max 6) with +N mask and gallery tap',
      (tester) async {
    final md = [
      for (var i = 1; i <= 8; i++) '![img$i](/tmp/nonexistent_$i.png)',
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
    // 最多展示 6 张（2 行 × 3 列），每张 1:1 正方形
    final tiles = tester.widgetList<MarkdownInlineImage>(
      find.byType(MarkdownInlineImage),
    );
    expect(tiles.length, 6);
    expect(
      tester.widgetList<AspectRatio>(find.byType(AspectRatio)).every(
            (a) => a.aspectRatio == 1.0,
          ),
      isTrue,
    );

    // 第 6 张上显示 +2 蒙版
    expect(
      find.byKey(const Key('markdown-image-overflow-mask')),
      findsOneWidget,
    );
    expect(find.text('+2'), findsOneWidget);

    // 点击第 6 张打开多图画廊，定位到 6 / 8
    await tester.tap(find.byKey(const Key('markdown-image-overflow-mask')));
    await tester.pumpAndSettle();
    expect(find.text('6 / 8'), findsOneWidget);
  });
}
