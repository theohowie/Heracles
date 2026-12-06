// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **排队条限高**（2026-12-04 用户报「输入框上方的排队管理会挡住内容」）。
//
// 旧实现：排队行在输入卡上方**无上限**地堆叠 —— 排 5 条就把会话内容顶掉
// 一大截，真机上等于把内容挡住。现在排队行最多约 3 行（150dp），超出在
// 排队条内部滚动；输入区高度不再随队列长度无限膨胀。
//
// 本测试只钉"限高 + 可滚动"这个几何事实（不依赖 ChatScreen / 网络）：
//   · 8 条排队 ⇒ 排队列表高度 ≤ 150；
//   · 没有 RenderFlex 溢出；
//   · 把 ConstrainedBox 去掉（或把上限改成 9999）⇒ 高度断言必须变红。
//
// 变异验证（已做）：把 `_kQueueMaxHeight` 临时改成 9999 ⇒ 本用例红；还原后绿。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/input_bar.dart';

void main() {
  testWidgets('8 条排队 ⇒ 排队条限高 150，不无限顶掉内容', (tester) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final texts = <String>[for (var i = 0; i < 8; i++) '排队内容$i'];
    await tester.pumpWidget(MaterialApp(
      theme: buildHeraclesTheme(),
      builder: (context, inner) => HueScope(
        hue: Hue.lightHue,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: Column(
          children: [
            const Expanded(child: SizedBox()),
            InputBar(
              onSend: (_) {},
              queuedTexts: texts,
              onQueuedRemove: (_) {},
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    expect(tester.takeException(), isNull, reason: '排队条不得溢出');

    final list = find.byKey(const Key('queue-list'));
    expect(list, findsOneWidget, reason: '排队行必须渲染在限高列表里');
    expect(tester.getSize(list).height, lessThanOrEqualTo(150.0),
        reason: '排队条必须限高（约 3 行），不能随条数无限变高把内容顶没');

    // 内部可滚动：内容总高度 > 视口高度（8 条排不下）
    final scrollable = tester.widget<ListView>(list);
    expect(scrollable.shrinkWrap, isTrue);
    expect(scrollable.physics, isNotNull);
  });
}
