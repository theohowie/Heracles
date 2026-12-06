// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **无线 ADB 页面**（2026-12-04）：确认表单字段可聚焦、可输入，按钮把真实参数
// 交给 service（用 fake MethodChannel 记录调用）。真机 adb 注入在部分机型上
// 对 Flutter 输入框不生效，但页面本身必须能被真实手指点焦点 —— 本测试钉住
// 「点字段 → 输入 → 值进 controller → 按钮带该值调通道」这条链路。

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/screens/wireless_adb_screen.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/h_text_field.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('heracles/wireless_adb');

  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'status') {
        return <String, Object?>{
          'ok': true,
          'binaryReady': true,
          'paired': false,
          'host': '',
          'port': 0,
          'reachable': false,
          'serverPort': '5038',
        };
      }
      if (call.method == 'pair') {
        return <String, Object?>{
          'ok': true,
          'output': 'Successfully paired to 127.0.0.1:37099',
        };
      }
      return <String, Object?>{'ok': true, 'output': 'ok'};
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildHeraclesTheme(),
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: const WirelessAdbScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('点字段可聚焦输入，配对按钮带真实参数调通道', (tester) async {
    await pumpScreen(tester);

    // 主路径是通知输入配对码；手动表单默认收起，先展开。
    await tester.tap(find.byKey(const Key('wireless-adb-toggle-manual')));
    await tester.pump();
    // 引导步骤在表单上方，表单可能在首屏外 —— 先滚到可见。
    await tester.ensureVisible(find.byKey(const Key('wireless-adb-host')));

    // 主机：点**输入框本体**（HTextField 的可见输入区），标签区不算输入区
    final hostInput = find.descendant(
      of: find.byKey(const Key('wireless-adb-host')),
      matching: find.byType(TextField),
    );
    await tester.tap(hostInput);
    await tester.pump();
    // ★ 点输入区必须真的聚焦（真机手指点的是输入框本体）
    final tappedField = tester.widget<TextField>(hostInput);
    expect(
      tappedField.focusNode!.hasFocus,
      isTrue,
      reason: '点击输入框后必须获得焦点（否则键盘/输入都进不来）',
    );
    await tester.enterText(
      find.byKey(const Key('wireless-adb-host')),
      '127.0.0.1',
    );
    await tester.pump();
    // 配对端口
    await tester.enterText(
      find.byKey(const Key('wireless-adb-pair-port')),
      '37099',
    );
    // 配对码
    await tester.enterText(
      find.byKey(const Key('wireless-adb-code')),
      '123456',
    );
    await tester.pump();

    final hostField = find.descendant(
      of: find.byKey(const Key('wireless-adb-host')),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(hostField).controller!.text, '127.0.0.1');

    // 点「配对」→ 通道收到 host/pairPort/pairingCode
    await tester.ensureVisible(find.byKey(const Key('wireless-adb-pair')));
    await tester.tap(find.byKey(const Key('wireless-adb-pair')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final pairCall = calls.where((c) => c.method == 'pair').toList();
    expect(pairCall, isNotEmpty, reason: '配对按钮必须真的调通道');
    final args = pairCall.first.arguments as Map;
    expect(args['host'], '127.0.0.1');
    expect(args['pairPort'], 37099);
    expect(args['pairingCode'], '123456');

    // 输出区显示 adb 原始成功输出（不是伪造的"已配对"）
    expect(find.byKey(const Key('wireless-adb-output')), findsOneWidget);
    expect(find.textContaining('Successfully paired'), findsOneWidget);
  });

  testWidgets('手动配对表单展开后可点（HTextField 渲染）', (tester) async {
    await pumpScreen(tester);
    // 默认收起：主路径是通知输入配对码。
    expect(find.byType(HTextField), findsNothing);
    await tester.tap(find.byKey(const Key('wireless-adb-toggle-manual')));
    await tester.pump();
    for (final key in const [
      'wireless-adb-host',
      'wireless-adb-pair-port',
      'wireless-adb-code',
      'wireless-adb-connect-port',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: '$key 必须存在');
    }
    expect(find.byType(HTextField), findsNWidgets(4));
    expect(find.byKey(const Key('wireless-adb-run')), findsOneWidget);
  });

  testWidgets('引导页按三步展示，底部有断开/自检/执行命令', (tester) async {
    await pumpScreen(tester);

    expect(find.text('打开开发者模式'), findsOneWidget);
    expect(find.text('打开无线调试'), findsOneWidget);
    expect(find.text('输入配对码'), findsOneWidget);

    // 三步之间的左侧连接箭头（末步没有）。
    expect(
      find.byIcon(CupertinoIcons.arrow_down),
      findsNWidgets(2),
      reason: '数字向下用箭头指向下一步',
    );

    for (final key in const [
      'wireless-adb-open-about',
      'wireless-adb-open-debugging',
      'wireless-adb-pair-notification',
      'wireless-adb-toggle-manual',
      'wireless-adb-disconnect',
      'wireless-adb-selftest',
      'wireless-adb-run',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: '$key 必须存在');
    }
  });

  testWidgets('通知输入配对码：按钮调通道并出现取消入口', (tester) async {
    await pumpScreen(tester);
    await tester.ensureVisible(
      find.byKey(const Key('wireless-adb-pair-notification')),
    );
    await tester.tap(find.byKey(const Key('wireless-adb-pair-notification')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      calls.any((c) => c.method == 'startPairingNotification'),
      isTrue,
      reason: '主路径必须是 Shizuku 式的通知输入配对码',
    );
    expect(
      find.byKey(const Key('wireless-adb-cancel-notification')),
      findsOneWidget,
      reason: '通知已发出时要给用户取消入口',
    );

    // 收尾：取消配对通知（也停掉轮询计时器，避免测试结束挂 pending timer）。
    await tester.tap(find.byKey(const Key('wireless-adb-cancel-notification')));
    await tester.pump();
  });

  testWidgets('第 1 步按钮打开「关于手机」系统页', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('wireless-adb-open-about')));
    await tester.pump();
    expect(
      calls.any((c) => c.method == 'openAboutPhone'),
      isTrue,
      reason: '引导页必须真的拉起系统页，不能只是画个按钮',
    );
  });
}
