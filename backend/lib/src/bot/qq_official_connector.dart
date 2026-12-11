// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **QQ 官方机器人（OpenAPI v2 WebSocket Gateway）连接器**。
//
// 官方协议流程（无需公网回调服务器）：
// 1. `POST https://bots.qq.com/app/getAppAccessToken`（`{"appId", "clientSecret"}`）
//    获取并缓存 `access_token`（有效期约 7200s，过期前自动刷新）；
// 2. `GET <apiBase>/gateway`（Header `Authorization: QQBot <access_token>`）拿到 WSS 地址；
// 3. WebSocket 网关生命周期：
//    · 收到 `op: 10` Hello → 启动 `heartbeat_interval` 心跳（`op: 1`）并发送 `op: 2` Identify
//      （`intents: 1 << 25` = `GROUP_AND_C2C_EVENT`）；
//    · 收到 `op: 0` Dispatch：
//      - `READY` ⇒ 连接就绪；
//      - `C2C_MESSAGE_CREATE` ⇒ 单聊入站；
//      - `GROUP_AT_MESSAGE_CREATE` ⇒ 群聊 @ 机器人入站；
//    · 收到 `op: 7` Reconnect / `op: 9` Invalid Session ⇒ 安全重连；
// 4. 回复消息：
//    · 单聊：`POST /v2/users/{openid}/messages`；
//    · 群聊：`POST /v2/groups/{group_openid}/messages`。
library;

import 'dart:async';
import 'dart:convert';

import '../contract/contract.dart';
import 'bot_gateway.dart';
import 'onebot11_connector.dart' show BotSocket, IoBotSocket;

/// QQ 官方机器人配置（clientSecret 通过 [QqOfficialConnector.clientSecretReader] 从安全存储读取）。
class QqOfficialConfig {
  const QqOfficialConfig({
    required this.appId,
    this.sandbox = false,
    this.enabled = false,
    this.requireAllowlist = false,
    this.authUrl = ContractBot.qqOfficialAuthUrl,
    this.apiBaseUrl,
  });

  final String appId;
  final bool sandbox;
  final bool enabled;
  final bool requireAllowlist;
  final String authUrl;
  final String? apiBaseUrl;

  /// 返回实际生效的 API 根地址（自定义优先，否则按沙箱开关选择）。
  String get effectiveApiBaseUrl =>
      (apiBaseUrl?.trim().isNotEmpty ?? false)
          ? apiBaseUrl!.trim().replaceAll(RegExp(r'/+$'), '')
          : (sandbox
              ? ContractBot.qqOfficialSandboxApiBaseUrl
              : ContractBot.qqOfficialApiBaseUrl);
}

/// QQ 官方机器人 OpenAPI v2 连接器。
class QqOfficialConnector {
  QqOfficialConnector({
    required QqOfficialConfig config,
    required this.clientSecretReader,
    required this.adminReader,
    BotHttpClient? httpClient,
    Future<BotSocket> Function(Uri uri, Map<String, String> headers)? wsConnect,
    void Function(BotAuditEvent event)? auditSink,
    int Function()? now,
    Future<void> Function(Duration delay)? delayFn,
  })  : _config = config,
        _http = httpClient ?? IoBotHttpClient(),
        _wsConnect = wsConnect ?? IoBotSocket.connect,
        _guard = BotGuard(now: now, auditSink: auditSink),
        _delayFn = delayFn ?? ((d) => Future<void>.delayed(d)) {
    if (!config.enabled) {
      _sm.transitionTo(ContractBot.statusDisabled);
    }
  }

  final QqOfficialConfig _config;
  final Future<String?> Function() clientSecretReader;
  final Future<Set<String>> Function() adminReader;
  final BotHttpClient _http;
  final Future<BotSocket> Function(Uri uri, Map<String, String> headers)
      _wsConnect;
  final BotGuard _guard;
  final Future<void> Function(Duration delay) _delayFn;

  final BotStateMachine _sm = BotStateMachine();
  final StreamController<BotInboundMessage> _inbound =
      StreamController<BotInboundMessage>.broadcast();
  final List<BotInboundMessage> _queue = <BotInboundMessage>[];

  bool _appAvailable = true;
  bool _stopped = false;
  BotSocket? _socket;
  Timer? _heartbeatTimer;
  int? _lastSeq;
  int _reconnectAttempt = 0;
  int _msgSeqCounter = 1;

  String? _accessToken;
  int _accessTokenExpireAtMs = 0;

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

  /// 测试凭证：换取 access_token 并请求 `/gateway`。
  Future<({bool ok, String message})> testConnection() async {
    final appId = _config.appId.trim();
    final secret = (await clientSecretReader())?.trim() ?? '';
    if (appId.isEmpty || secret.isEmpty) {
      return (ok: false, message: '请填写 AppID 和 ClientSecret');
    }
    try {
      final token = await _fetchAccessToken(appId, secret);
      final gw = await _fetchGatewayUrl(token);
      return (ok: true, message: 'QQ 官方机器人鉴权通过（${gw.host}）');
    } catch (e) {
      return (ok: false, message: BotGuard.safeReason(e, [secret]));
    }
  }

  /// 启动 QQ 官方机器人长连接（校验凭证后连接网关）。
  Future<void> start() async {
    if (_stopped) {
      throw StateError('QQ 官方连接器已停用，请重建实例');
    }
    _sm.transitionTo(ContractBot.statusConnecting);
    final appId = _config.appId.trim();
    final secret = (await clientSecretReader())?.trim() ?? '';
    if (appId.isEmpty || secret.isEmpty) {
      _sm.transitionTo(ContractBot.statusFailed,
          failureReason: ContractBot.errTokenRequired);
      return;
    }
    await _connect(appId, secret);
  }

  /// 获取并缓存 QQ 开放平台 `access_token`，过期前自动刷新。
  Future<String> _fetchAccessToken(String appId, String secret) async {
    final now = _guard.nowMs();
    if (_accessToken != null &&
        now < _accessTokenExpireAtMs - ContractBot.tokenRefreshLeadSeconds * 1000) {
      return _accessToken!;
    }
    final res = await _http.postJson(
      Uri.parse(_config.authUrl),
      body: {'appId': appId, 'clientSecret': secret},
      timeout: const Duration(seconds: 15),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('QQ 鉴权失败（HTTP ${res.statusCode}）');
    }
    final map = res.jsonMap();
    final token = map?['access_token']?.toString().trim() ?? '';
    if (token.isEmpty) {
      throw StateError('QQ 鉴权未返回 access_token');
    }
    final expiresIn =
        int.tryParse('${map?['expires_in'] ?? 7200}') ?? 7200;
    _accessToken = token;
    _accessTokenExpireAtMs = now + expiresIn * 1000;
    return token;
  }

  /// 请求 QQ 开放平台 `/gateway` 获取 WebSocket 网关地址。
  Future<Uri> _fetchGatewayUrl(String accessToken) async {
    final res = await _http.get(
      Uri.parse('${_config.effectiveApiBaseUrl}/gateway'),
      headers: {'Authorization': 'QQBot $accessToken'},
      timeout: const Duration(seconds: 15),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('获取 QQ 网关失败（HTTP ${res.statusCode}）');
    }
    final map = res.jsonMap();
    final url = map?['url']?.toString().trim() ?? '';
    if (url.isEmpty) {
      throw StateError('QQ 网关地址为空');
    }
    return Uri.parse(url);
  }

  /// 鉴权并建立 QQ Gateway WebSocket 连接及消息监听。
  Future<void> _connect(String appId, String secret) async {
    try {
      final token = await _fetchAccessToken(appId, secret);
      final wsUri = await _fetchGatewayUrl(token);
      final socket = await _wsConnect(wsUri, const {});
      _socket = socket;
      _reconnectAttempt = 0;
      socket.messages.listen(
        (raw) => unawaited(handleGatewayFrame(raw, token: token)),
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

  /// 按网关下发的心跳周期定时发送 `op: 1` 心跳包保活。
  void _startHeartbeat(int intervalMs) {
    _heartbeatTimer?.cancel();
    final ms = intervalMs > 1000 ? intervalMs : 30000;
    _heartbeatTimer = Timer.periodic(Duration(milliseconds: ms), (_) {
      final sock = _socket;
      if (sock == null || _stopped) return;
      try {
        sock.send(jsonEncode({'op': 1, 'd': _lastSeq}));
      } catch (_) {
        _onSocketDown();
      }
    });
  }

  /// 处理网关连接断开，清理心跳并触发自动重连。
  void _onSocketDown() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _socket = null;
    if (_stopped) return;
    if (_sm.status == ContractBot.statusConnected) {
      _sm.transitionTo(ContractBot.statusFailed, failureReason: 'QQ 网关连接已断开');
    }
    unawaited(_scheduleReconnect());
  }

  /// 按指数退避延迟后重新读取凭据并重连 QQ 网关。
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
    final secret = (await clientSecretReader())?.trim() ?? '';
    if (appId.isEmpty || secret.isEmpty) {
      _sm.transitionTo(ContractBot.statusFailed,
          failureReason: ContractBot.errTokenRequired);
      return;
    }
    await _connect(appId, secret);
  }

  /// 停用连接器并关闭网关连接，不再触发重连。
  Future<void> disable() async {
    _stopped = true;
    _heartbeatTimer?.cancel();
    _sm.transitionTo(ContractBot.statusDisabled);
    await _socket?.close();
    _socket = null;
  }

  /// 停止连接器并回退至未配置状态，不再触发重连。
  Future<void> stop() async {
    _stopped = true;
    _heartbeatTimer?.cancel();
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

  /// 处理 QQ WebSocket Gateway 帧（可单测直调）。
  Future<BotInboundMessage?> handleGatewayFrame(
    String raw, {
    String? token,
  }) async {
    Map<String, Object?> m;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return null;
      m = decoded;
    } catch (_) {
      return null;
    }

    if (m['s'] is num) {
      _lastSeq = (m['s'] as num).toInt();
    }
    final op = (m['op'] as num?)?.toInt() ?? -1;
    switch (op) {
      case 10: // Hello
        final d = (m['d'] as Map?) ?? const {};
        final hb = (d['heartbeat_interval'] as num?)?.toInt() ?? 45000;
        _startHeartbeat(hb);
        final tok = token ?? _accessToken ?? '';
        _socket?.send(jsonEncode({
          'op': 2,
          'd': {
            'token': 'QQBot $tok',
            'intents': ContractBot.qqOfficialIntentsGroupAndC2c,
            'shard': [0, 1],
            'properties': {
              r'$os': 'android',
              r'$browser': 'heracles',
              r'$device': 'heracles',
            },
          },
        }));
        return null;
      case 11: // Heartbeat ACK
        return null;
      case 7: // Reconnect
      case 9: // Invalid Session
        unawaited(_socket?.close());
        _onSocketDown();
        return null;
      case 0: // Dispatch
        final t = m['t']?.toString() ?? '';
        if (t == 'READY') {
          if (_sm.status == ContractBot.statusConnecting) {
            _sm.transitionTo(ContractBot.statusConnected);
          }
          return null;
        }
        if (t == 'C2C_MESSAGE_CREATE' || t == 'GROUP_AT_MESSAGE_CREATE') {
          final d = m['d'];
          if (d is Map<String, Object?>) {
            return _handleMessageDispatch(t, d);
          }
        }
        return null;
      default:
        return null;
    }
  }

  /// 处理单聊或群 `@` 消息分发事件，执行去重、白名单校验与入站投递。
  Future<BotInboundMessage?> _handleMessageDispatch(
    String eventType,
    Map<String, Object?> d,
  ) async {
    final ts = _guard.nowMs();
    final messageId = d['id']?.toString().trim() ?? '';
    if (messageId.isEmpty) return null;
    if (!_guard.registerSeen(messageId, ts)) return null;

    final isGroup = eventType == 'GROUP_AT_MESSAGE_CREATE';
    final chatType = isGroup ? BotChatType.group : BotChatType.private;
    final author = (d['author'] as Map?) ?? const {};
    final senderId = (author['member_openid'] ??
            author['user_openid'] ??
            author['id'] ??
            '')
        .toString()
        .trim();
    if (senderId.isEmpty) return null;

    final peerId = isGroup
        ? (d['group_openid']?.toString().trim() ?? '')
        : senderId;
    if (peerId.isEmpty) return null;

    final text = (d['content']?.toString() ?? '').trim();
    if (text.isEmpty) return null;

    final msg = BotInboundMessage(
      channel: ContractBot.channelQqOfficial,
      messageId: messageId,
      chatType: chatType,
      peerId: peerId,
      senderId: senderId,
      text: text,
      ts: ts,
      isAtBot: isGroup,
      contextToken: messageId,
    );

    final admins = await adminReader();
    if ((_config.requireAllowlist || admins.isNotEmpty) &&
        !admins.contains(senderId)) {
      _guard.audit('dropped',
          chatType: chatType,
          peerId: peerId,
          senderId: senderId,
          messageId: messageId,
          textLen: text.length,
          code: ContractBot.errNotAllowed);
      return null;
    }

    _guard.audit('inbound',
        chatType: chatType,
        peerId: peerId,
        senderId: senderId,
        messageId: messageId,
        textLen: text.length);

    if (_appAvailable) {
      _inbound.add(msg);
      return msg;
    }
    if (_queue.length >= ContractBot.queueMax) {
      _guard.audit('dropped',
          chatType: chatType,
          peerId: peerId,
          senderId: senderId,
          messageId: messageId,
          textLen: text.length,
          code: ContractBot.errQueueFull);
      return null;
    }
    _queue.add(msg);
    _guard.audit('queued',
        chatType: chatType,
        peerId: peerId,
        senderId: senderId,
        messageId: messageId,
        textLen: text.length);
    return msg;
  }

  /// 发送文本回复（C2C 单聊 / 群聊）。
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
    final secret = (await clientSecretReader())?.trim() ?? '';
    if (appId.isEmpty || secret.isEmpty) {
      _guard.audit('error',
          chatType: chatType,
          peerId: peerId,
          textLen: clean.length,
          code: ContractBot.errTokenRequired);
      return false;
    }

    try {
      final token = await _fetchAccessToken(appId, secret);
      final path = chatType == BotChatType.group
          ? '/v2/groups/$peerId/messages'
          : '/v2/users/$peerId/messages';
      final body = <String, Object?>{
        'content': clean,
        'msg_type': 0,
        if (replyToMessageId != null && replyToMessageId.isNotEmpty) ...{
          'msg_id': replyToMessageId,
          'msg_seq': _msgSeqCounter++,
        },
      };
      final res = await _http.postJson(
        Uri.parse('${_config.effectiveApiBaseUrl}$path'),
        headers: {'Authorization': 'QQBot $token'},
        body: body,
        timeout: const Duration(seconds: 15),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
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

  /// 审批未通过或未确认时记录审计并向 QQ 侧回复拒绝提示。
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
