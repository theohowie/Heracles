// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **测试辅助：提交输入条文本**（2026-11-17）
//
// 产品 2026-11-08 起默认「使用独立发送按钮」：回车=换行，**发送只走右下按钮**。
// 旧测试里的 `receiveAction(TextInputAction.done)` 因此不再触发发送（消息发不出去，
// 用例看起来像"结果没渲染"）。这里统一按按钮，避免每个文件各写一遍。
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/cupertino_kit.dart' show AppIcons;

Future<void> submitMessage(WidgetTester tester) async {
  final btn = find.byIcon(AppIcons.send);
  expect(btn, findsWidgets, reason: '输入条必须有发送按钮（AppIcons.send）');
  await tester.tap(btn.last);
}