// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 机器人接入页（飞书扫码/长连接 · QQ 官方 v2 · 微信 ClawBot 扫码 · QQ OneBot 11）回归测试。

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/screens/robot_access_screen.dart';
import 'package:heracles/services/bot_service.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/h_ui/h_ui.dart';

import 'support/secure_storage_mock.dart';

class _StubHttp implements BotHttpClient {
  @override
  Future<BotHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    if (uri.path == '/gateway') {
      return BotHttpResponse(
        statusCode: 200,
        body: jsonEncode({'url': 'wss://api.sgroup.qq.com/websocket'}),
      );
    }
    if (uri.path == '/ilink/bot/get_bot_qrcode') {
      return BotHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'qrcode': 'qrc_test_1',
          'qrcode_img_content': 'https://weixin.qq.com/x/test_qr',
        }),
      );
    }
    if (uri.path == '/ilink/bot/get_qrcode_status') {
      return BotHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'status': 'confirmed',
          'bot_token': 'ilink_tok_from_qr',
          'ilink_bot_id': 'bot_test',
          'ilink_user_id': 'wx_user_test',
          'baseurl': 'https://ilinkai.weixin.qq.com',
        }),
      );
    }
    return const BotHttpResponse(statusCode: 200, body: '{}');
  }

  @override
  Future<BotHttpResponse> postJson(
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    Duration? timeout,
  }) async {
    if (uri.path == '/open-apis/auth/v3/tenant_access_token/internal') {
      return BotHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'code': 0,
          'tenant_access_token': 't-ok',
          'expire': 7200,
        }),
      );
    }
    if (uri.path == '/callback/ws/endpoint') {
      return BotHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'code': 0,
          'data': {
            'URL': 'wss://msg-frontier.feishu.cn/ws/v2?service_id=100',
            'ClientConfig': {'PingInterval': 120},
          },
        }),
      );
    }
    if (uri.toString() == ContractBot.qqOfficialAuthUrl) {
      return BotHttpResponse(
        statusCode: 200,
        body: jsonEncode({'access_token': 'qq_tok_ok', 'expires_in': 7200}),
      );
    }
    return const BotHttpResponse(statusCode: 200, body: '{"ret":0}');
  }

  @override
  Future<BotHttpResponse> postForm(
    Uri uri, {
    Map<String, String> headers = const {},
    Map<String, String> fields = const {},
    Duration? timeout,
  }) async {
    if (fields['action'] == 'begin') {
      return BotHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'device_code': 'dev_feishu_test',
          'verification_uri_complete':
              'https://accounts.feishu.cn/oauth/v1/verify?user_code=TEST',
          'interval': 2,
        }),
      );
    }
    if (fields['action'] == 'poll') {
      return BotHttpResponse(
        statusCode: 200,
        body: jsonEncode({'error': 'authorization_pending'}),
      );
    }
    return const BotHttpResponse(statusCode: 200, body: '{}');
  }

  @override
  Future<BotHttpResponse> postBytes(
    Uri uri, {
    Map<String, String> headers = const {},
    required List<int> bytes,
    Duration? timeout,
  }) async =>
      const BotHttpResponse(
        statusCode: 200,
        body: '',
        headers: {'x-encrypted-param': 'stub_param'},
      );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    installSecureStorageMock();
  });

  tearDown(removeSecureStorageMock);

  Widget wrap(Widget child) => MaterialApp(
        theme: buildHeraclesTheme(),
        builder: (context, inner) => HueScope(
          hue: Hue.darkHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      );

  testWidgets('展示全部 4 条真实通道，主列表保持极简无内联表单', (tester) async {
    final svc = BotService(httpClient: _StubHttp());
    addTearDown(svc.dispose);
    await svc.load();

    await tester.pumpWidget(wrap(RobotAccessScreen(service: svc)));
    await tester.pumpAndSettle();

    expect(find.text('飞书'), findsOneWidget);
    expect(find.text('QQ 官方'), findsOneWidget);
    expect(find.text('微信 ClawBot'), findsOneWidget);
    expect(find.text('QQ（OneBot）'), findsOneWidget);
    expect(find.byKey(const Key('robot-onbot-status')), findsOneWidget);
    expect(find.byKey(const Key('robot-caveats')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('飞书配置抽屉：默认展示可扫描二维码，也可切手动配置测试并保存',
      (tester) async {
    final svc = BotService(httpClient: _StubHttp());
    addTearDown(svc.dispose);
    await svc.load();

    await tester.pumpWidget(wrap(RobotAccessScreen(service: svc)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('robot-channel-feishu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(HSheetHandle), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget,
        reason: '未配置时默认直接展示飞书可扫描二维码');

    // 切到手动配置
    await tester.tap(find.text('手动配置'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('feishu-app-id')), 'cli_demo');
    await tester.enterText(
        find.byKey(const Key('feishu-app-secret')), 'sec_super_secret');
    await tester.ensureVisible(find.byKey(const Key('feishu-test')));
    await tester.tap(find.byKey(const Key('feishu-test')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('飞书长连接凭证有效'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('feishu-save')));
    await tester.tap(find.byKey(const Key('feishu-save')));
    await tester.pumpAndSettle();

    expect(svc.feishuConfig.appId, 'cli_demo');
    expect(await svc.readFeishuSecret(), 'sec_super_secret');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('heracles.bot.channels.v1'),
        isNot(contains('sec_super_secret')));

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('微信 ClawBot 抽屉：打开即展示二维码，扫码确认后自动保存并关闭', (tester) async {
    final svc = BotService(httpClient: _StubHttp());
    addTearDown(svc.dispose);
    await svc.load();

    await tester.pumpWidget(wrap(RobotAccessScreen(service: svc)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('robot-channel-wechat-claw')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QrImageView), findsOneWidget,
        reason: '打开微信 ClawBot 抽屉即直接展示可扫描二维码');

    // 推进 2s 轮询定时器，模拟微信扫码确认 → 自动保存并关闭抽屉
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(await svc.readWechatClawToken(), 'ilink_tok_from_qr');

    await svc.stopAll();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
  });
}
