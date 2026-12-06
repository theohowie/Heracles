// **点输入框外收起键盘**（2026-12-03，用户要求）。
//
// 现象：输入框有焦点、键盘已弹出时，点消息区/页面空白处，键盘**不收回**。
// 根因：Flutter 在移动端对触摸的默认 `EditableTextTapOutsideIntent` 是
// **不**失焦的（桌面端才自动失焦）—— 宿主必须显式处理 `onTapOutside`。
//
// 本测试钉住：焦点在输入框时，在别处落一次指针 ⇒ 输入框的 FocusNode
// 必须失去焦点（系统键盘随之收回）。
// 变异验证：删掉 `input_bar.dart` 里的 `onTapOutside` ⇒ 本用例变红。

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/input_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrap(Widget child) => MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.forDark(false, 0xFFFF7A45),
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: Stack(
            children: [
              // 背景是一块**可命中的**空白区（页面空白处）。
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: const ColoredBox(color: Colors.white),
                ),
              ),
              Align(alignment: Alignment.bottomCenter, child: child),
            ],
          ),
        ),
      );

  testWidgets('焦点在输入框时，点输入框外 ⇒ 失焦（键盘收回）', (tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(InputBar(onSend: (_) {})));
    await tester.pump();

    final field = tester.widget<CupertinoTextField>(
        find.byType(CupertinoTextField));
    final node = field.focusNode!;

    // 1. 点输入框 → 获得焦点（真机上会弹键盘）
    await tester.tap(find.byType(CupertinoTextField));
    await tester.pumpAndSettle();
    expect(node.hasFocus, isTrue,
        reason: '点输入框后必须有焦点，否则本用例什么都没测');

    // 2. 点输入框外（页面左上角空白）→ 输入框必须失焦
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(node.hasFocus, isFalse,
        reason: '点输入框外应收起键盘（输入框 FocusNode 失焦）');
  });
}
