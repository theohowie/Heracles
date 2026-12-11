// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **飞书（Feishu / Lark）官方长连接连接器**。
//
// 协议流程（无需公网 IP / Webhook 服务器）：
// 1. `POST <baseUrl>/callback/ws/endpoint`（`{"AppID", "AppSecret"}`）拿动态 WSS 地址与心跳间隔；
// 2. 通过 WebSocket 收发 `pbbp2.Frame` 二进制帧：
//    · `method=0`（CONTROL）：定时发 ping 帧保活；
//    · `method=1`（DATA）：收到 `im.message.receive_v1` 立即回传 `{"code":200}` ACK 帧；
// 3. 文本回复走 `POST /open-apis/auth/v3/tenant_access_token/internal` 换取并缓存
//    `tenant_access_token`，再调 `POST /open-apis/im/v1/messages/{message_id}/reply`
//    （无 replyToMessageId 时回退 `POST /open-apis/im/v1/messages?receive_id_type=chat_id`）。
//
// 安全红线：
// · `AppSecret` 绝不进配置、日志、审计；
// · 白名单支持严格模式（`requireAllowlist: true` 时空白名单拒所有人）；
// · 群聊仅在消息包含 `@` 提及（`mentions` 非空）时触发。
library;

import 'dart:async';
import 'dart:convert';

import '../contract/contract.dart';
import 'bot_gateway.dart';
import 'feishu_pbbp2.dart';

/// 飞书连接器配置（AppSecret 通过 [FeishuConnector.appSecretReader] 从安全存储读取）。
class FeishuConfig {
  const FeishuConfig({
    required this.appId,
    this.baseUrl = ContractBot.feishuDefaultBaseUrl,
    this.enabled = false,
    this.requireAllowlist = false,
  });

  final String appId;

  /// 默认 `https://open.feishu.cn`（Lark 国际版可填 `https://open.larksuite.com`）。
  final String baseUrl;
  final bool enabled;

  /// true = 空白名单拒绝所有人（严格模式）；false = 空白名单允许所有用户。
  final bool requireAllowlist;
}

/// 飞书扫码创建/绑定二维码会话（OAuth Device Registration）。
class FeishuQrSession {
  const FeishuQrSession({
    required this.deviceCode,
    required this.verificationUri,
    this.intervalSec = 3,
  });

  final String deviceCode;

  /// 可直接渲染成二维码或用飞书打开的授权链接。
  final String verificationUri;
  final int intervalSec;
}

/// 飞书扫码注册轮询结果。
class FeishuQrPollResult {
  const FeishuQrPollResult({
    required this.status,
    this.appId,
    this.appSecret,
    this.openId,
    this.error,
  });

  /// `pending` | `confirmed` | `expired` | `denied` | `error`
  final String status;
  final String? appId;
  final String? appSecret;
  final String? openId;
  final String? error;

  /// 是否已确认授权且返回有效的 App ID 与 App Secret。
  bool get isConfirmed =>
      status == 'confirmed' &&
      (appId?.trim().isNotEmpty ?? false) &&
      (appSecret?.trim().isNotEmpty ?? false);
}

/// 飞书官方长连接连接器。
class FeishuConnector {
  FeishuConnector({
    required FeishuConfig config,
    required this.appSecretReader,
    required this.adminReader,
    BotHttpClient? httpClient,
    Future<BotBinarySocket> Function(Uri uri)? wsConnect,
    void Function(BotAuditEvent event)? auditSink,
    int Function()? now,
    Future<void> Function(Duration delay)? delayFn,
  })  : _config = config,
        _http = httpClient ?? IoBotHttpClient(),
        _wsConnect = wsConnect ?? IoBotBinarySocket.connect,
        _guard = BotGuard(now: now, auditSink: auditSink),
        _delayFn = delayFn ?? ((d) => Future<void>.delayed(d)) {
    if (!config.enabled) {
      _sm.transitionTo(ContractBot.statusDisabled);
    }
  }

  final FeishuConfig _config;
  final Future<String?> Function() appSecretReader;
  final Future<Set<String>> Function() adminReader;
  final BotHttpClient _http;
  final Future<BotBinarySocket> Function(Uri uri) _wsConnect;
  final BotGuard _guard;
  final Future<void> Function(Duration delay) _delayFn;

  final BotStateMachine _sm = BotStateMachine();
  final StreamController<BotInboundMessage> _inbound =
      StreamController<BotInboundMessage>.broadcast();
  final List<BotInboundMessage> _queue = <BotInboundMessage>[];

  bool _appAvailable = true;
  bool _stopped = false;
  BotBinarySocket? _socket;
  Timer? _pingTimer;
  int _serviceId = 0;
  int _pingIntervalSec = ContractBot.feishuDefaultPingIntervalSec;
  int _reconnectAttempt = 0;

  String? _tenantToken;
  int _tenantTokenExpireAtMs = 0;

  // ---- 只读状态 ----
  /// 当前连接状态。
  String get status => _sm.status;

  /// 最近一次连接失败的原因（脱敏后）。
  String? get failureReason => _sm.failureReason;

  /// 待投递入站消息队列的当前长度。
  int get queuedCount => _queue.length;

  /// 已通过门禁的入站消息广播流。
  Stream<BotInboundMessage> get inbound => _inbound.stream;

  /// 脱敏审计事件 JSONL 列表。
  List<String> get auditJsonl => _guard.auditJsonl;

  /// 构造飞书开放平台 API 请求 URI。
  Uri _apiUri(String path, [Map<String, String>? query]) {
    final base = _config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base$path');
    return query == null ? uri : uri.replace(queryParameters: query);
  }

  /// 根据飞书或 Lark 域名返回对应的扫码注册接口地址。
  Uri _accountsRegistrationUri() {
    final isLark = _config.baseUrl.toLowerCase().contains('larksuite.com');
    return Uri.parse(isLark
        ? 'https://accounts.larksuite.com/oauth/v1/app/registration'
        : 'https://accounts.feishu.cn/oauth/v1/app/registration');
  }

  /// 发起飞书扫码一键创建/绑定（返回二维码链接与 device_code）。
  Future<FeishuQrSession> requestQrRegistration() async {
    final res = await _http.postForm(
      _accountsRegistrationUri(),
      fields: const {
        'action': 'begin',
        'archetype': 'PersonalAgent',
        'auth_method': 'client_secret',
        'request_user_info': 'open_id',
      },
      timeout: const Duration(seconds: 15),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('获取飞书绑定二维码失败（HTTP ${res.statusCode}）');
    }
    final map = res.jsonMap();
    final deviceCode = map?['device_code']?.toString().trim() ?? '';
    final uri = (map?['verification_uri_complete'] ?? map?['verification_uri'])
            ?.toString()
            .trim() ??
        '';
    if (deviceCode.isEmpty || uri.isEmpty) {
      final err = map?['error_description'] ?? map?['error'] ?? '未返回二维码';
      throw StateError('获取飞书绑定二维码失败：$err');
    }
    final interval = (map?['interval'] as num?)?.toInt() ?? 3;
    return FeishuQrSession(
      deviceCode: deviceCode,
      verificationUri: uri,
      intervalSec: interval.clamp(2, 10),
    );
  }

  /// 轮询飞书扫码绑定状态，确认后返回自动签发的 App ID 与 App Secret。
  Future<FeishuQrPollResult> pollQrRegistration(String deviceCode) async {
    final res = await _http.postForm(
      _accountsRegistrationUri(),
      fields: {
        'action': 'poll',
        'device_code': deviceCode,
      },
      timeout: const Duration(seconds: 15),
    );
    final map = res.jsonMap();
    if (map == null) {
      return const FeishuQrPollResult(status: 'error', error: '响应格式异常');
    }
    final clientId = map['client_id']?.toString().trim() ?? '';
    final clientSecret = map['client_secret']?.toString().trim() ?? '';
    if (clientId.isNotEmpty && clientSecret.isNotEmpty) {
      final userInfo = map['user_info'];
      final openId = userInfo is Map ? userInfo['open_id']?.toString() : null;
      return FeishuQrPollResult(
        status: 'confirmed',
        appId: clientId,
        appSecret: clientSecret,
        openId: openId,
      );
    }
    final err = map['error']?.toString() ?? '';
    if (err == 'authorization_pending' || err == 'slow_down') {
      return const FeishuQrPollResult(status: 'pending');
    }
    if (err == 'expired_token') {
      return const FeishuQrPollResult(status: 'expired');
    }
    if (err == 'access_denied') {
      return const FeishuQrPollResult(status: 'denied');
    }
    return FeishuQrPollResult(
      status: 'error',
      error: map['error_description']?.toString() ?? err,
    );
  }

  /// 凭证自检：验证 `tenant_access_token` 与长连接 `/callback/ws/endpoint` 均能拿到。
  Future<({bool ok, String message})> testConnection() async {
    final appId = _config.appId.trim();
    final secret = (await appSecretReader())?.trim() ?? '';
    if (appId.isEmpty || secret.isEmpty) {
      return (ok: false, message: '请填写 App ID 和 App Secret');
    }
    try {
      await _fetchTenantToken(appId, secret);
      final ep = await _fetchWsEndpoint(appId, secret);
      return (ok: true, message: '飞书长连接凭证有效（心跳 ${ep.pingIntervalSec}s）');
    } catch (e) {
      return (ok: false, message: BotGuard.safeReason(e, [secret]));
    }
  }

  /// 启动飞书长连接（校验凭证后建立 WebSocket 连接）。
  Future<void> start() async {
    if (_stopped) {
      throw StateError('飞书连接器已停用，请重建实例');
    }
    _sm.transitionTo(ContractBot.statusConnecting);
    final appId = _config.appId.trim();
    final secret = (await appSecretReader())?.trim() ?? '';
    if (appId.isEmpty || secret.isEmpty) {
      _sm.transitionTo(ContractBot.statusFailed,
          failureReason: ContractBot.errTokenRequired);
      return;
    }
    await _connect(appId, secret);
  }

  /// 向飞书换取长连接 WSS 地址、serviceId 与心跳间隔。
  Future<({Uri url, int serviceId, int pingIntervalSec})> _fetchWsEndpoint(
    String appId,
    String secret,
  ) async {
    final res = await _http.postJson(
      _apiUri('/callback/ws/endpoint'),
      body: {'AppID': appId, 'AppSecret': secret},
      timeout: const Duration(seconds: 15),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('飞书获取长连接地址失败（HTTP ${res.statusCode}）');
    }
    final map = res.jsonMap();
    final code = (map?['code'] as num?)?.toInt() ?? -1;
    if (code != 0) {
      throw StateError('飞书获取长连接地址失败（code=$code: ${map?['msg'] ?? ''}）');
    }
    final data = (map?['data'] as Map?) ?? const {};
    final rawUrl = (data['URL'] as String?)?.trim() ?? '';
    if (rawUrl.isEmpty) {
      throw StateError('飞书未返回长连接 URL');
    }
    final uri = Uri.parse(rawUrl);
    final serviceId = int.tryParse(uri.queryParameters['service_id'] ?? '') ?? 0;
    final cfg = (data['ClientConfig'] as Map?) ?? const {};
    final ping = (cfg['PingInterval'] as num?)?.toInt() ??
        ContractBot.feishuDefaultPingIntervalSec;
    return (
      url: uri,
      serviceId: serviceId,
      pingIntervalSec: ping > 0 ? ping : ContractBot.feishuDefaultPingIntervalSec,
    );
  }

  /// 建立飞书 WebSocket 长连接并启动心跳与帧监听。
  Future<void> _connect(String appId, String secret) async {
    try {
      final ep = await _fetchWsEndpoint(appId, secret);
      _serviceId = ep.serviceId;
      _pingIntervalSec = ep.pingIntervalSec;
      final socket = await _wsConnect(ep.url);
      _socket = socket;
      _reconnectAttempt = 0;
      if (_sm.status == ContractBot.statusConnecting) {
        _sm.transitionTo(ContractBot.statusConnected);
      }
      _startPingLoop();
      socket.frames.listen(
        (bytes) => unawaited(handleBinaryFrame(bytes)),
        onDone: _onSocketDown,
        onError: (_) => _onSocketDown(),
      );
    } catch (e) {
      final reason = BotGuard.safeReason(e, [secret]);
      if (_sm.status != ContractBot.statusFailed) {
        _sm.transitionTo(ContractBot.statusFailed, failureReason: reason);
      }
      unawaited(_scheduleReconnect());
    }
  }

  /// 按服务端下发的间隔周期性发送控制 ping 帧保活。
  void _startPingLoop() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(Duration(seconds: _pingIntervalSec), (_) {
      final sock = _socket;
      if (sock == null || _stopped) return;
      final ping = FeishuPbbp2Frame(
        service: _serviceId,
        method: FeishuPbbp2Frame.methodControl,
        headers: const [FeishuFrameHeader('type', 'ping')],
      );
      try {
        sock.sendBytes(ping.encode());
      } catch (_) {
        _onSocketDown();
      }
    });
  }

  /// 处理长连接断开，清理心跳并触发自动重连。
  void _onSocketDown() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _socket = null;
    if (_stopped) return;
    if (_sm.status == ContractBot.statusConnected) {
      _sm.transitionTo(ContractBot.statusFailed, failureReason: '飞书长连接已断开');
    }
    unawaited(_scheduleReconnect());
  }

  /// 按指数退避延迟后重新读取凭据并重连飞书长连接。
  Future<void> _scheduleReconnect() async {
    if (_stopped) return;
    final delay = Duration(
      milliseconds: BotGuard.reconnectDelayMs(_reconnectAttempt),
    );
    _reconnectAttempt += 1;
    await _delayFn(delay);
    if (_stopped) return;
    if (_sm.status == ContractBot.statusFailed) {
      _sm.transitionTo(ContractBot.statusConnecting);
    }
    final appId = _config.appId.trim();
    final secret = (await appSecretReader())?.trim() ?? '';
    if (appId.isEmpty || secret.isEmpty) {
      _sm.transitionTo(ContractBot.statusFailed,
          failureReason: ContractBot.errTokenRequired);
      return;
    }
    await _connect(appId, secret);
  }

  /// 停用连接器并关闭长连接，不再触发重连。
  Future<void> disable() async {
    _stopped = true;
    _pingTimer?.cancel();
    _sm.transitionTo(ContractBot.statusDisabled);
    await _socket?.close();
    _socket = null;
  }

  /// 停止连接器并回退至未配置状态，不再触发重连。
  Future<void> stop() async {
    _stopped = true;
    _pingTimer?.cancel();
    if (_sm.canTransition(ContractBot.statusUnconfigured)) {
      _sm.transitionTo(ContractBot.statusUnconfigured);
    }
    await _socket?.close();
    _socket = null;
  }

  /// 设置 App 当前是否可用，决定入站消息直投还是暂存队列。
  void setAppAvailable(bool available) => _appAvailable = available;

  /// 按先进先出顺序取出并清空待处理队列中的入站消息。
  List<BotInboundMessage> drainQueued() {
    final out = List<BotInboundMessage>.of(_queue);
    _queue.clear();
    return out;
  }

  /// 处理收到的二进制 `pbbp2.Frame`（可单测直调）。
  Future<BotInboundMessage?> handleBinaryFrame(List<int> bytes) async {
    if (bytes.isEmpty) return null;
    late final FeishuPbbp2Frame frame;
    try {
      frame = FeishuPbbp2Frame.decode(bytes);
    } catch (_) {
      return null;
    }

    if (frame.method == FeishuPbbp2Frame.methodControl) {
      // pong 或服务端更新 ClientConfig
      if (frame.header('type') == 'pong' && frame.payload.isNotEmpty) {
        try {
          final m = jsonDecode(utf8.decode(frame.payload));
          if (m is Map && m['PingInterval'] is num) {
            final next = (m['PingInterval'] as num).toInt();
            if (next > 0 && next != _pingIntervalSec) {
              _pingIntervalSec = next;
              _startPingLoop();
            }
          }
        } catch (_) {}
      }
      return null;
    }

    if (frame.method != FeishuPbbp2Frame.methodData) return null;

    // 飞书要求 3 秒内回 ACK，否则重推
    final startMs = _guard.nowMs();
    final payloadText = utf8.decode(frame.payload, allowMalformed: true);
    final msg = await handleEventJson(payloadText);
    final rt = (_guard.nowMs() - startMs).clamp(0, 100000);
    final ack = frame.copyWith(
      headers: [
        ...frame.headers,
        FeishuFrameHeader('biz_rt', '$rt'),
      ],
      payload: utf8.encode(jsonEncode({'code': 200})),
    );
    try {
      _socket?.sendBytes(ack.encode());
    } catch (_) {}
    return msg;
  }

  /// 解析飞书事件 JSON（`im.message.receive_v1`）并执行去重/白名单/群触发门禁。
  Future<BotInboundMessage?> handleEventJson(String raw) async {
    final ts = _guard.nowMs();
    Map<String, Object?> m;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return null;
      m = decoded;
    } catch (_) {
      return null;
    }

    final header = (m['header'] as Map?) ?? const {};
    final eventType = header['event_type']?.toString() ?? '';
    if (eventType != 'im.message.receive_v1') return null;

    final event = (m['event'] as Map?) ?? const {};
    final sender = (event['sender'] as Map?) ?? const {};
    final senderType = sender['sender_type']?.toString() ?? '';
    if (senderType == 'app') return null; // 忽略机器人自身消息

    final senderIdMap = (sender['sender_id'] as Map?) ?? const {};
    final senderId = (senderIdMap['open_id'] ??
            senderIdMap['user_id'] ??
            senderIdMap['union_id'] ??
            '')
        .toString()
        .trim();
    if (senderId.isEmpty) return null;

    final message = (event['message'] as Map?) ?? const {};
    final messageId = message['message_id']?.toString().trim() ?? '';
    final chatId = message['chat_id']?.toString().trim() ?? '';
    if (messageId.isEmpty || chatId.isEmpty) return null;

    if (!_guard.registerSeen(messageId, ts)) return null;

    final chatTypeRaw = message['chat_type']?.toString() ?? 'p2p';
    final chatType =
        chatTypeRaw == 'group' ? BotChatType.group : BotChatType.private;
    final mentions = (message['mentions'] as List?) ?? const [];
    final isAtBot = mentions.isNotEmpty;

    final text = _extractText(message['message_type']?.toString() ?? 'text',
        message['content']?.toString() ?? '');
    if (text.isEmpty) return null;

    final peerId = chatType == BotChatType.group ? chatId : chatId;
    final inboundMsg = BotInboundMessage(
      channel: ContractBot.channelFeishu,
      messageId: messageId,
      chatType: chatType,
      peerId: peerId,
      senderId: senderId,
      text: text,
      ts: ts,
      isAtBot: isAtBot,
      contextToken: messageId,
    );

    // 白名单检查
    final admins = await adminReader();
    if ((_config.requireAllowlist || admins.isNotEmpty) &&
        !admins.contains(senderId)) {
      _guard.audit(
        'dropped',
        chatType: chatType,
        peerId: peerId,
        senderId: senderId,
        messageId: messageId,
        textLen: text.length,
        code: ContractBot.errNotAllowed,
      );
      return null;
    }

    // 群聊仅在 @ 提及时响应
    if (chatType == BotChatType.group && !isAtBot) {
      return null;
    }

    _guard.audit(
      'inbound',
      chatType: chatType,
      peerId: peerId,
      senderId: senderId,
      messageId: messageId,
      textLen: text.length,
    );

    if (_appAvailable) {
      _inbound.add(inboundMsg);
      return inboundMsg;
    }
    if (_queue.length >= ContractBot.queueMax) {
      _guard.audit(
        'dropped',
        chatType: chatType,
        peerId: peerId,
        senderId: senderId,
        messageId: messageId,
        textLen: text.length,
        code: ContractBot.errQueueFull,
      );
      return null;
    }
    _queue.add(inboundMsg);
    _guard.audit(
      'queued',
      chatType: chatType,
      peerId: peerId,
      senderId: senderId,
      messageId: messageId,
      textLen: text.length,
    );
    return inboundMsg;
  }

  /// 从文本消息 JSON 中提取纯文本并移除飞书 `@_user_N` 占位符。
  static String _extractText(String messageType, String rawContent) {
    if (messageType != 'text') return '';
    try {
      final map = jsonDecode(rawContent);
      if (map is Map && map['text'] is String) {
        // 去掉飞书群聊里的 `@_user_1` 占位符
        return (map['text'] as String)
            .replaceAll(RegExp(r'@_user_\d+\s*'), '')
            .trim();
      }
    } catch (_) {}
    return '';
  }

  /// 获取并缓存飞书 `tenant_access_token`，过期前自动刷新。
  Future<String> _fetchTenantToken(String appId, String secret) async {
    final now = _guard.nowMs();
    if (_tenantToken != null &&
        now < _tenantTokenExpireAtMs - ContractBot.tokenRefreshLeadSeconds * 1000) {
      return _tenantToken!;
    }
    final res = await _http.postJson(
      _apiUri('/open-apis/auth/v3/tenant_access_token/internal'),
      body: {'app_id': appId, 'app_secret': secret},
      timeout: const Duration(seconds: 15),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('飞书获取 tenant_access_token 失败（HTTP ${res.statusCode}）');
    }
    final map = res.jsonMap();
    final code = (map?['code'] as num?)?.toInt() ?? -1;
    final token = map?['tenant_access_token']?.toString().trim() ?? '';
    if (code != 0 || token.isEmpty) {
      throw StateError('飞书鉴权失败（code=$code: ${map?['msg'] ?? ''}）');
    }
    final expireSec = (map?['expire'] as num?)?.toInt() ?? 7200;
    _tenantToken = token;
    _tenantTokenExpireAtMs = now + expireSec * 1000;
    return token;
  }

  /// 回复文本消息（优先 reply 接口；无 `replyToMessageId` 时按 `chat_id` 发送）。
  Future<bool> sendText({
    required BotChatType chatType,
    required String peerId,
    required String text,
    String? replyToMessageId,
    bool proactive = false,
  }) async {
    if (!_guard.allowSend(
        chatType: chatType, peerId: peerId, proactive: proactive)) {
      _guard.audit('dropped',
          chatType: chatType,
          peerId: peerId,
          textLen: text.length,
          code: ContractBot.errRateLimited);
      return false;
    }

    final clean = BotGuard.stripMarkdown(text);
    final appId = _config.appId.trim();
    final secret = (await appSecretReader())?.trim() ?? '';
    if (appId.isEmpty || secret.isEmpty) {
      _guard.audit('error',
          chatType: chatType,
          peerId: peerId,
          textLen: clean.length,
          code: ContractBot.errTokenRequired);
      return false;
    }

    try {
      final token = await _fetchTenantToken(appId, secret);
      final headers = {'Authorization': 'Bearer $token'};
      final BotHttpResponse res;
      if (replyToMessageId != null && replyToMessageId.isNotEmpty) {
        res = await _http.postJson(
          _apiUri('/open-apis/im/v1/messages/$replyToMessageId/reply'),
          headers: headers,
          body: {
            'msg_type': 'text',
            'content': jsonEncode({'text': clean}),
          },
          timeout: const Duration(seconds: 15),
        );
      } else {
        res = await _http.postJson(
          _apiUri('/open-apis/im/v1/messages', {'receive_id_type': 'chat_id'}),
          headers: headers,
          body: {
            'receive_id': peerId,
            'msg_type': 'text',
            'content': jsonEncode({'text': clean}),
          },
          timeout: const Duration(seconds: 15),
        );
      }
      final map = res.jsonMap();
      final ok = res.statusCode >= 200 &&
          res.statusCode < 300 &&
          ((map?['code'] as num?)?.toInt() ?? 0) == 0;
      if (!ok) {
        _guard.audit('error',
            chatType: chatType,
            peerId: peerId,
            textLen: clean.length,
            code: ContractBot.errSendFailed);
        return false;
      }
      _guard.audit('sent',
          chatType: chatType, peerId: peerId, textLen: clean.length);
      return true;
    } catch (_) {
      _guard.audit('error',
          chatType: chatType,
          peerId: peerId,
          textLen: clean.length,
          code: ContractBot.errSendFailed);
      return false;
    }
  }

  /// 审批未通过/未确认时回给飞书并记审计（§N19.7 红线）。
  Future<void> recordApprovalDenied({
    required BotChatType chatType,
    required String peerId,
    String? replyToMessageId,
    required String reasonCode,
  }) async {
    _guard.audit('approval_denied',
        chatType: chatType, peerId: peerId, code: reasonCode);
    await sendText(
      chatType: chatType,
      peerId: peerId,
      replyToMessageId: replyToMessageId,
      text: '该操作需要手机上确认，已拒绝（$reasonCode）',
    );
  }
}
