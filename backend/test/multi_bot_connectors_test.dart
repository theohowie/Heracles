// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 多通道 BotGateway 单测：飞书 pbbp2 + 长连接 / QQ 官方 v2 / 微信 ClawBot (iLink)。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

class _FakeHttpCall {
  _FakeHttpCall(this.method, this.uri, this.headers, this.body);
  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Object? body;
}

class _FakeHttpClient implements BotHttpClient {
  _FakeHttpClient(this.handler);

  final Future<BotHttpResponse> Function(_FakeHttpCall call) handler;
  final List<_FakeHttpCall> calls = <_FakeHttpCall>[];

  @override
  Future<BotHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration? timeout,
  }) {
    final c = _FakeHttpCall('GET', uri, headers, null);
    calls.add(c);
    return handler(c);
  }

  @override
  Future<BotHttpResponse> postJson(
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    Duration? timeout,
  }) {
    final c = _FakeHttpCall('POST', uri, headers, body);
    calls.add(c);
    return handler(c);
  }

  @override
  Future<BotHttpResponse> postForm(
    Uri uri, {
    Map<String, String> headers = const {},
    Map<String, String> fields = const {},
    Duration? timeout,
  }) {
    final c = _FakeHttpCall('POST_FORM', uri, headers, fields);
    calls.add(c);
    return handler(c);
  }

  @override
  Future<BotHttpResponse> postBytes(
    Uri uri, {
    Map<String, String> headers = const {},
    required List<int> bytes,
    Duration? timeout,
  }) {
    final c = _FakeHttpCall('POST_BYTES', uri, headers, bytes);
    calls.add(c);
    return handler(c);
  }
}

class _FakeBinarySocket implements BotBinarySocket {
  final StreamController<List<int>> _ctrl = StreamController<List<int>>();
  final List<List<int>> sent = <List<int>>[];
  bool closed = false;

  @override
  Stream<List<int>> get frames => _ctrl.stream;

  void push(List<int> data) => _ctrl.add(data);

  @override
  void sendBytes(List<int> data) => sent.add(data);

  @override
  Future<void> close() async {
    closed = true;
    await _ctrl.close();
  }
}

class _FakeTextSocket implements BotSocket {
  final StreamController<String> _ctrl = StreamController<String>();
  final List<String> sent = <String>[];
  bool closed = false;

  @override
  Stream<String> get messages => _ctrl.stream;

  void push(String data) => _ctrl.add(data);

  @override
  void send(String data) => sent.add(data);

  @override
  Future<void> close() async {
    closed = true;
    await _ctrl.close();
  }
}

void main() {
  group('Feishu pbbp2.Frame 编解码', () {
    test('全字段 encode/decode 字节级往返一致', () {
      final original = FeishuPbbp2Frame(
        seqId: 42,
        logId: 9876543210,
        service: 1001,
        method: FeishuPbbp2Frame.methodData,
        headers: const [
          FeishuFrameHeader('type', 'event'),
          FeishuFrameHeader('message_id', 'om_abc123'),
        ],
        payloadEncoding: 'utf8',
        payloadType: 'json',
        payload: utf8.encode('{"hello":"feishu"}'),
        logIdNew: 'log-new-99',
      );

      final bytes = original.encode();
      final decoded = FeishuPbbp2Frame.decode(bytes);
      expect(decoded.seqId, 42);
      expect(decoded.logId, 9876543210);
      expect(decoded.service, 1001);
      expect(decoded.method, FeishuPbbp2Frame.methodData);
      expect(decoded.header('type'), 'event');
      expect(decoded.header('message_id'), 'om_abc123');
      expect(decoded.payloadEncoding, 'utf8');
      expect(decoded.payloadType, 'json');
      expect(utf8.decode(decoded.payload), '{"hello":"feishu"}');
      expect(decoded.logIdNew, 'log-new-99');
    });
  });

  group('FeishuConnector 飞书长连接', () {
    test('缺 AppSecret 时 fail-closed 且不发起网络请求', () async {
      final http = _FakeHttpClient((_) async =>
          const BotHttpResponse(statusCode: 200, body: '{}'));
      final conn = FeishuConnector(
        config: const FeishuConfig(appId: 'cli_123', enabled: true),
        appSecretReader: () async => '',
        adminReader: () async => const {},
        httpClient: http,
      );

      await conn.start();
      expect(conn.status, ContractBot.statusFailed);
      expect(conn.failureReason, ContractBot.errTokenRequired);
      expect(http.calls, isEmpty);
    });

    test('长连接握手 + 收消息回 ACK + 回复缓存 tenant_access_token', () async {
      var tokenFetches = 0;
      final http = _FakeHttpClient((call) async {
        if (call.uri.path == '/callback/ws/endpoint') {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'code': 0,
              'data': {
                'URL': 'wss://msg-frontier.feishu.cn/ws/v2?service_id=335',
                'ClientConfig': {'PingInterval': 120},
              },
            }),
          );
        }
        if (call.uri.path == '/open-apis/auth/v3/tenant_access_token/internal') {
          tokenFetches++;
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'code': 0,
              'tenant_access_token': 't-secret-token',
              'expire': 7200,
            }),
          );
        }
        if (call.uri.path == '/open-apis/im/v1/messages/om_1/reply') {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({'code': 0, 'data': {'message_id': 'om_reply_1'}}),
          );
        }
        return const BotHttpResponse(statusCode: 404, body: '{}');
      });

      final sock = _FakeBinarySocket();
      final conn = FeishuConnector(
        config: const FeishuConfig(appId: 'cli_app', enabled: true),
        appSecretReader: () async => 'sec_xyz',
        adminReader: () async => const {'ou_admin'},
        httpClient: http,
        wsConnect: (_) async => sock,
      );

      final received = <BotInboundMessage>[];
      final sub = conn.inbound.listen(received.add);

      await conn.start();
      expect(conn.status, ContractBot.statusConnected);

      // 推送一条飞书群聊 @ 消息
      final eventPayload = jsonEncode({
        'header': {'event_type': 'im.message.receive_v1'},
        'event': {
          'sender': {
            'sender_type': 'user',
            'sender_id': {'open_id': 'ou_admin'},
          },
          'message': {
            'message_id': 'om_1',
            'chat_id': 'oc_group_1',
            'chat_type': 'group',
            'message_type': 'text',
            'content': jsonEncode({'text': '@_user_1 帮我跑下测试'}),
            'mentions': [
              {'key': '@_user_1', 'name': 'Heracles'},
            ],
          },
        },
      });
      final frame = FeishuPbbp2Frame(
        seqId: 7,
        service: 335,
        method: FeishuPbbp2Frame.methodData,
        headers: const [FeishuFrameHeader('type', 'event')],
        payload: utf8.encode(eventPayload),
      );
      await conn.handleBinaryFrame(frame.encode());
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(1));
      expect(received.first.text, '帮我跑下测试');
      expect(received.first.chatType, BotChatType.group);
      expect(received.first.heraclesSessionId, 'bot/feishu-group-oc_group_1');

      // 必须立即回 ACK 帧（payload = {"code":200}）
      expect(sock.sent, hasLength(1));
      final ack = FeishuPbbp2Frame.decode(sock.sent.first);
      expect(ack.seqId, 7);
      expect(jsonDecode(utf8.decode(ack.payload)), {'code': 200});

      // 发送两次回复，tenant_access_token 应只取一次（缓存命中）
      final ok1 = await conn.sendText(
        chatType: BotChatType.group,
        peerId: 'oc_group_1',
        replyToMessageId: 'om_1',
        text: '**测试全部通过**',
      );
      final ok2 = await conn.sendText(
        chatType: BotChatType.group,
        peerId: 'oc_group_1',
        replyToMessageId: 'om_1',
        text: '第二条消息',
      );
      expect(ok1, isTrue);
      expect(ok2, isTrue);
      expect(tokenFetches, 1);

      // 审计日志里不含 secret 与正文
      expect(conn.auditJsonl.join('\n'), isNot(contains('sec_xyz')));
      expect(conn.auditJsonl.join('\n'), isNot(contains('帮我跑下测试')));

      await sub.cancel();
      await conn.stop();
    });

    test('扫码注册绑定：begin 拿二维码链接 + poll 拿自动签发 AppID/AppSecret', () async {
      final http = _FakeHttpClient((call) async {
        final fields = call.body as Map<String, String>? ?? const {};
        if (fields['action'] == 'begin') {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'device_code': 'dev_feishu_1',
              'verification_uri_complete':
                  'https://accounts.feishu.cn/oauth/v1/verify?user_code=ABCD',
              'interval': 3,
            }),
          );
        }
        if (fields['action'] == 'poll') {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'client_id': 'cli_auto_999',
              'client_secret': 'sec_auto_888',
              'user_info': {'open_id': 'ou_owner_1'},
            }),
          );
        }
        return const BotHttpResponse(statusCode: 404, body: '{}');
      });

      final conn = FeishuConnector(
        config: const FeishuConfig(appId: '', enabled: true),
        appSecretReader: () async => '',
        adminReader: () async => const {},
        httpClient: http,
      );

      final qr = await conn.requestQrRegistration();
      expect(qr.deviceCode, 'dev_feishu_1');
      expect(qr.verificationUri, contains('accounts.feishu.cn'));

      final poll = await conn.pollQrRegistration(qr.deviceCode);
      expect(poll.isConfirmed, isTrue);
      expect(poll.appId, 'cli_auto_999');
      expect(poll.appSecret, 'sec_auto_888');
      expect(poll.openId, 'ou_owner_1');
    });
  });

  group('QqOfficialConnector QQ 官方机器人 v2', () {
    test('鉴权 + Gateway Identify + 收发 C2C 与群聊消息', () async {
      final http = _FakeHttpClient((call) async {
        if (call.uri.toString() == ContractBot.qqOfficialAuthUrl) {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({'access_token': 'qq_tok_1', 'expires_in': 7200}),
          );
        }
        if (call.uri.path == '/gateway') {
          expect(call.headers['Authorization'], 'QQBot qq_tok_1');
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({'url': 'wss://api.sgroup.qq.com/websocket'}),
          );
        }
        if (call.uri.path == '/v2/users/u_openid_1/messages' ||
            call.uri.path == '/v2/groups/g_openid_9/messages') {
          expect(call.headers['Authorization'], 'QQBot qq_tok_1');
          return const BotHttpResponse(statusCode: 200, body: '{"id":"m_out"}');
        }
        return const BotHttpResponse(statusCode: 404, body: '{}');
      });

      final sock = _FakeTextSocket();
      final conn = QqOfficialConnector(
        config: const QqOfficialConfig(appId: '1020001', enabled: true),
        clientSecretReader: () async => 'qq_sec_99',
        adminReader: () async => const {},
        httpClient: http,
        wsConnect: (_, _) async => sock,
      );

      final received = <BotInboundMessage>[];
      final sub = conn.inbound.listen(received.add);

      await conn.start();
      // 模拟网关下发 Hello (op=10)
      await conn.handleGatewayFrame(
        jsonEncode({'op': 10, 'd': {'heartbeat_interval': 45000}}),
      );
      expect(sock.sent, hasLength(1));
      final identify = jsonDecode(sock.sent.first) as Map<String, Object?>;
      expect(identify['op'], 2);
      final d = identify['d'] as Map<String, Object?>;
      expect(d['intents'], ContractBot.qqOfficialIntentsGroupAndC2c);

      // 模拟网关下发 READY
      await conn.handleGatewayFrame(
        jsonEncode({'op': 0, 's': 1, 't': 'READY', 'd': {}}),
      );
      expect(conn.status, ContractBot.statusConnected);

      // 模拟单聊消息 C2C_MESSAGE_CREATE
      await conn.handleGatewayFrame(jsonEncode({
        'op': 0,
        's': 2,
        't': 'C2C_MESSAGE_CREATE',
        'd': {
          'id': 'qq_msg_1',
          'content': '查看仓库状态',
          'author': {'user_openid': 'u_openid_1'},
        },
      }));
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(1));
      expect(received.first.chatType, BotChatType.private);
      expect(received.first.heraclesSessionId,
          'bot/qq_official-private-u_openid_1');

      // 模拟群聊 @ 消息 GROUP_AT_MESSAGE_CREATE
      await conn.handleGatewayFrame(jsonEncode({
        'op': 0,
        's': 3,
        't': 'GROUP_AT_MESSAGE_CREATE',
        'd': {
          'id': 'qq_msg_2',
          'group_openid': 'g_openid_9',
          'content': ' 汇总今天的提交 ',
          'author': {'member_openid': 'm_openid_2'},
        },
      }));
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(2));
      expect(received[1].chatType, BotChatType.group);
      expect(received[1].text, '汇总今天的提交');

      // 回复 C2C 与群聊
      expect(
        await conn.sendText(
          chatType: BotChatType.private,
          peerId: 'u_openid_1',
          replyToMessageId: 'qq_msg_1',
          text: '一切正常',
        ),
        isTrue,
      );
      expect(
        await conn.sendText(
          chatType: BotChatType.group,
          peerId: 'g_openid_9',
          replyToMessageId: 'qq_msg_2',
          text: '今日共 3 条提交',
        ),
        isTrue,
      );

      await sub.cancel();
      await conn.stop();
    });

    test('扫码注册绑定：begin 拿二维码链接 + poll 拿自动签发 AppID/AppSecret', () async {
      final http = _FakeHttpClient((call) async {
        final fields = call.body as Map<String, String>? ?? const {};
        if (fields['action'] == 'begin') {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'device_code': 'dev_feishu_1',
              'verification_uri_complete':
                  'https://accounts.feishu.cn/oauth/v1/verify?user_code=ABCD',
              'interval': 3,
            }),
          );
        }
        if (fields['action'] == 'poll') {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'client_id': 'cli_auto_999',
              'client_secret': 'sec_auto_888',
              'user_info': {'open_id': 'ou_owner_1'},
            }),
          );
        }
        return const BotHttpResponse(statusCode: 404, body: '{}');
      });

      final conn = FeishuConnector(
        config: const FeishuConfig(appId: '', enabled: true),
        appSecretReader: () async => '',
        adminReader: () async => const {},
        httpClient: http,
      );

      final qr = await conn.requestQrRegistration();
      expect(qr.deviceCode, 'dev_feishu_1');
      expect(qr.verificationUri, contains('accounts.feishu.cn'));

      final poll = await conn.pollQrRegistration(qr.deviceCode);
      expect(poll.isConfirmed, isTrue);
      expect(poll.appId, 'cli_auto_999');
      expect(poll.appSecret, 'sec_auto_888');
      expect(poll.openId, 'ou_owner_1');
    });
  });

  group('WechatClawConnector 微信 ClawBot (iLink)', () {
    test('扫码登录 + getupdates 解析 + sendmessage 回传 context_token', () async {
      Map<String, Object?>? lastSendBody;
      Map<String, String>? lastSendHeaders;

      final http = _FakeHttpClient((call) async {
        if (call.uri.path == '/ilink/bot/get_bot_qrcode') {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'qrcode': 'qrc_abc',
              'qrcode_img_content': 'https://weixin.qq.com/x/demo',
            }),
          );
        }
        if (call.uri.path == '/ilink/bot/get_qrcode_status') {
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'status': 'confirmed',
              'bot_token': 'ilink_tok_999',
              'ilink_bot_id': 'bot_1',
              'ilink_user_id': 'wx_user_1',
              'baseurl': 'https://ilinkai.weixin.qq.com',
            }),
          );
        }
        if (call.uri.path == '/ilink/bot/sendmessage') {
          lastSendBody = call.body as Map<String, Object?>?;
          lastSendHeaders = call.headers;
          return const BotHttpResponse(statusCode: 200, body: '{"ret":0}');
        }
        return const BotHttpResponse(statusCode: 200, body: '{"ret":0}');
      });

      final conn = WechatClawConnector(
        config: const WechatClawConfig(enabled: true),
        botTokenReader: () async => 'ilink_tok_999',
        adminReader: () async => const {},
        httpClient: http,
      );

      // 1. 扫码登录流程
      final qr = await conn.requestQrCode();
      expect(qr.qrcode, 'qrc_abc');
      expect(qr.qrContent, 'https://weixin.qq.com/x/demo');

      final poll = await conn.pollQrStatus(qr.qrcode);
      expect(poll.isConfirmed, isTrue);
      expect(poll.botToken, 'ilink_tok_999');

      // 2. 长轮询入站解析
      final msgs = await conn.handleUpdatesResponseJson(jsonEncode({
        'ret': 0,
        'get_updates_buf': 'buf_cursor_2',
        'msgs': [
          {
            'from_user_id': 'wx_u1@im.wechat',
            'to_user_id': 'bot_1@im.bot',
            'message_type': 1,
            'context_token': 'ctx_tok_777',
            'item_list': [
              {
                'type': 1,
                'text_item': {'text': '你好 ClawBot'},
              },
            ],
          },
          // Bot 自身消息（message_type=2）必须忽略
          {
            'from_user_id': 'bot_1@im.bot',
            'message_type': 2,
            'item_list': [
              {
                'type': 1,
                'text_item': {'text': '回声'},
              },
            ],
          },
        ],
      }));

      expect(conn.updatesBuf, 'buf_cursor_2');
      expect(msgs, hasLength(1));
      expect(msgs.first.text, '你好 ClawBot');
      expect(msgs.first.contextToken, 'ctx_tok_777');
      expect(msgs.first.heraclesSessionId,
          'bot/wechat_claw-private-wx_u1_im_wechat');

      // 3. 发送回复必须带回缓存的 context_token 与标准 iLink 头
      final sent = await conn.sendText(
        peerId: 'wx_u1@im.wechat',
        text: '收到！正在处理',
      );
      expect(sent, isTrue);
      expect(lastSendHeaders?['AuthorizationType'], 'ilink_bot_token');
      expect(lastSendHeaders?['Authorization'], 'Bearer ilink_tok_999');
      expect(lastSendHeaders?['X-WECHAT-UIN'], isNotEmpty);
      expect(
        lastSendHeaders?['iLink-App-ClientVersion'],
        ContractBot.wechatClawClientVersion,
      );

      final msgMap = (lastSendBody?['msg'] as Map?) ?? const {};
      expect(msgMap['from_user_id'], '');
      expect(msgMap['to_user_id'], 'wx_u1@im.wechat');
      expect(msgMap['context_token'], 'ctx_tok_777');
      expect(msgMap['message_type'], 2);
      expect(msgMap['message_state'], 2);

      await conn.stop();
    });

    test('errcode=-14 时 testConnection 与轮询必须判失败并通知状态变化', () async {
      final http = _FakeHttpClient((call) async {
        if (call.uri.path == '/ilink/bot/getupdates') {
          return const BotHttpResponse(
            statusCode: 200,
            body: '{"errcode":-14,"errmsg":"session timeout"}',
          );
        }
        if (call.uri.path == '/ilink/bot/sendmessage') {
          return const BotHttpResponse(
            statusCode: 200,
            body: '{"ret":-2,"errmsg":"prepare failed"}',
          );
        }
        return const BotHttpResponse(statusCode: 200, body: '{}');
      });

      final statusChanges = <String>[];
      late final WechatClawConnector conn;
      conn = WechatClawConnector(
        config: const WechatClawConfig(enabled: true),
        botTokenReader: () async => 'expired_tok',
        adminReader: () async => const {},
        httpClient: http,
        onStatusChanged: () => statusChanges.add(conn.status),
      );

      final probe = await conn.testConnection();
      expect(probe.ok, isFalse);
      expect(probe.message, contains('-14'));

      final sendOk = await conn.sendText(
        peerId: 'wx_u1',
        contextToken: 'ctx_1',
        text: 'hello',
      );
      expect(sendOk, isFalse);

      await conn.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(conn.status, ContractBot.statusFailed);
      expect(conn.failureReason, contains('-14'));
      expect(
        statusChanges,
        containsAllInOrder([
          ContractBot.statusConnecting,
          ContractBot.statusFailed,
        ]),
      );

      await conn.stop();
    });

    test('IoBotHttpClient POST 必须发送 Content-Length 而非 chunked（防 iLink 412）',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final receivedMeta = <({
        String path,
        int contentLength,
        String? transferEncoding,
        String body,
      })>[];

      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        final te = req.headers.value(HttpHeaders.transferEncodingHeader);
        receivedMeta.add((
          path: req.uri.path,
          contentLength: req.contentLength,
          transferEncoding: te,
          body: body,
        ));
        // 模拟微信 iLink 网关：缺 Content-Length 或 chunked 直接返回 412
        if (req.contentLength < 0 || (te?.contains('chunked') ?? false)) {
          req.response.statusCode = 412;
          await req.response.close();
          return;
        }
        req.response.statusCode = 200;
        req.response.write('{"ret":0}');
        await req.response.close();
      });

      final client = IoBotHttpClient();
      final base = 'http://${server.address.address}:${server.port}';

      final jsonRes = await client.postJson(
        Uri.parse('$base/ilink/bot/getupdates'),
        headers: const {'Content-Type': 'application/json'},
        body: {'get_updates_buf': ''},
      );
      expect(jsonRes.statusCode, 200);

      final formRes = await client.postForm(
        Uri.parse('$base/form'),
        fields: const {'action': 'begin'},
      );
      expect(formRes.statusCode, 200);

      expect(receivedMeta, hasLength(2));
      for (final m in receivedMeta) {
        expect(m.contentLength, utf8.encode(m.body).length);
        expect(m.transferEncoding, isNull);
      }
    });

    test('wechat_crypto: RFC 1321 MD5 与 FIPS 197 AES-128-ECB 标准测试向量', () {
      // RFC 1321 官方向量
      expect(md5Hex(const []), 'd41d8cd98f00b204e9800998ecf8427e');
      expect(md5Hex(utf8.encode('abc')), '900150983cd24fb0d6963f7d28e17f72');
      expect(
        md5Hex(utf8.encode('message digest')),
        'f96b697d7cb7938d525a2f31aaf161d0',
      );

      // FIPS 197 Appendix B 官方 AES-128 单块向量：
      // key = 2b7e151628aed2a6abf7158809cf4f3c
      // pt  = 3243f6a8885a308d313198a2e0370734
      // ct0 = 3925841d02dc09fbdc118597196a0b32 (后接 16 字节 PKCS#7 填充块)
      final key = <int>[
        0x2b, 0x7e, 0x15, 0x16, 0x28, 0xae, 0xd2, 0xa6,
        0xab, 0xf7, 0x15, 0x88, 0x09, 0xcf, 0x4f, 0x3c,
      ];
      final pt = <int>[
        0x32, 0x43, 0xf6, 0xa8, 0x88, 0x5a, 0x30, 0x8d,
        0x31, 0x31, 0x98, 0xa2, 0xe0, 0x37, 0x07, 0x34,
      ];
      final ct = aes128EcbEncryptPkcs7(pt, key);
      expect(ct.length, 32);
      expect(
        bytesToHex(ct.sublist(0, 16)),
        '3925841d02dc09fbdc118597196a0b32',
      );
    });

    test('sendFile / sendImage 完整三步流（getuploadurl → CDN 加密上传 → sendmessage）',
        () async {
      String? capturedAesKeyHex;
      int? uploadedCipherLen;
      final sentBodies = <Map<String, Object?>>[];

      final http = _FakeHttpClient((call) async {
        if (call.uri.path == '/ilink/bot/getuploadurl') {
          final body = call.body as Map<String, Object?>;
          capturedAesKeyHex = body['aeskey'] as String?;
          expect(capturedAesKeyHex?.length, 32);
          return BotHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'ret': 0,
              'upload_param': 'enc_up_param_123',
            }),
          );
        }
        if (call.uri.path.endsWith('/upload')) {
          final bytes = call.body as List<int>;
          uploadedCipherLen = bytes.length;
          expect(call.uri.queryParameters['encrypted_query_param'],
              'enc_up_param_123');
          return const BotHttpResponse(
            statusCode: 200,
            body: '',
            headers: {'x-encrypted-param': 'cdn_dl_param_999'},
          );
        }
        if (call.uri.path == '/ilink/bot/sendmessage') {
          sentBodies.add(call.body as Map<String, Object?>);
          return const BotHttpResponse(statusCode: 200, body: '{"ret":0}');
        }
        return const BotHttpResponse(statusCode: 404, body: '{}');
      });

      final conn = WechatClawConnector(
        config: const WechatClawConfig(enabled: true),
        botTokenReader: () async => 'ilink_tok_file',
        adminReader: () async => const {},
        httpClient: http,
      );

      final htmlBytes = utf8.encode('<html><body>Hello</body></html>');
      final fileRes = await conn.sendFile(
        peerId: 'wx_u1@im.wechat',
        fileName: 'login.html',
        bytes: htmlBytes,
        contextToken: 'ctx_file_1',
      );
      expect(fileRes.ok, isTrue);
      expect(uploadedCipherLen, 32); // 31 字节明文 + 1 字节 PKCS#7

      final fileMsg = (sentBodies.last['msg'] as Map);
      final fileItem = ((fileMsg['item_list'] as List).first as Map);
      expect(fileItem['type'], 4);
      final fi = fileItem['file_item'] as Map;
      expect(fi['file_name'], 'login.html');
      expect(fi['len'], '${htmlBytes.length}');
      final fMedia = fi['media'] as Map;
      expect(fMedia['encrypt_query_param'], 'cdn_dl_param_999');
      expect(fMedia['aes_key'], base64Encode(utf8.encode(capturedAesKeyHex!)));
      expect(fMedia['encrypt_type'], 1);

      final imgRes = await conn.sendImage(
        peerId: 'wx_u1@im.wechat',
        bytes: const [0x89, 0x50, 0x4E, 0x47],
        contextToken: 'ctx_file_1',
      );
      expect(imgRes.ok, isTrue);
      final imgMsg = (sentBodies.last['msg'] as Map);
      final imgItem = ((imgMsg['item_list'] as List).first as Map);
      expect(imgItem['type'], 2);
      final ii = imgItem['image_item'] as Map;
      expect(ii['mid_size'], 16);
      expect((ii['media'] as Map)['encrypt_query_param'], 'cdn_dl_param_999');
    });

    test('语音消息 type=3 支持提取服务端转写 text，缺失转写时也兜底触发回复', () async {
      final conn = WechatClawConnector(
        config: const WechatClawConfig(enabled: true),
        botTokenReader: () async => 'ilink_tok_voice',
        adminReader: () async => const {},
        httpClient: _FakeHttpClient((_) async => const BotHttpResponse(statusCode: 200, body: '{}')),
      );

      final received = <BotInboundMessage>[];
      final sub = conn.inbound.listen(received.add);

      final msgs = await conn.handleUpdatesResponseJson(jsonEncode({
        'ret': 0,
        'get_updates_buf': 'buf_voice_1',
        'msgs': [
          {
            'from_user_id': 'wx_u1@im.wechat',
            'message_type': 1,
            'message_id': 'voice_msg_1',
            'context_token': 'ctx_v1',
            'item_list': [
              {
                'type': 3,
                'voice_item': {
                  'text': '帮我查一下今天的日程',
                  'playtime': 3,
                },
              },
            ],
          },
          {
            'from_user_id': 'wx_u1@im.wechat',
            'message_type': 1,
            'message_id': 'voice_msg_2',
            'context_token': 'ctx_v2',
            'item_list': [
              {
                'type': 3,
                'voice_item': {
                  'playtime': 2,
                },
              },
            ],
          },
        ],
      }));
      await Future<void>.delayed(Duration.zero);

      expect(msgs, hasLength(2));
      expect(received, hasLength(2));
      expect(received[0].text, '帮我查一下今天的日程');
      expect(received[0].contextToken, 'ctx_v1');
      expect(received[1].text, contains('语音消息'));
      expect(received[1].contextToken, 'ctx_v2');

      await sub.cancel();
    });
  });
}
