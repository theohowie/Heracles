// **复制按钮的就地回执**（2026-12-02）
//
// 用户要求：「点击复制，复制的按钮会变成一个勾，表示复制成功」。
//
// 之前只有一条飘走的 toast（「已复制」）—— 视线在按钮上时看不到回执。
// 现在按钮图标本身临时变成 ✓（1.6s 后复原）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/message.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/cupertino_kit.dart';
import 'package:heracles/widgets/message_row.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrap(Widget child) => MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.forDark(false, 0xFFFF7A45),
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: SingleChildScrollView(child: child),
        ),
      );

  MessageRow assistant() => MessageRow(
        message: HAssistantMessage(id: 'm1', text: '回答正文'),
        timestamp: DateTime(2026, 12, 2, 10, 0),
      );

  testWidgets('点复制 ⇒ 按钮变勾；1.6s 后自动复原', (tester) async {
    await tester.pumpWidget(wrap(assistant()));
    await tester.pump();

    // 初始：复制图标在、勾不在
    expect(find.byIcon(AppIcons.copy), findsOneWidget);
    expect(find.byIcon(AppIcons.check), findsNothing);

    await tester.tap(find.byIcon(AppIcons.copy));
    // 复制是 async（Clipboard.setData → setState），多泵两帧
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.byIcon(AppIcons.check), findsOneWidget,
        reason: '复制成功必须就地变成勾');
    expect(find.byIcon(AppIcons.copy), findsNothing);

    // 1.6s 后复原
    await tester.pump(const Duration(milliseconds: 1700));
    expect(find.byIcon(AppIcons.copy), findsOneWidget);
    expect(find.byIcon(AppIcons.check), findsNothing);

    // 收尾：把 toast 计时器走完，避免 pending timer
    await tester.pump(const Duration(seconds: 4));
  });
}
