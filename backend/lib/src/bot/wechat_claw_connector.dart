// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **微信 ClawBot（iLink 官方协议）连接器**。
//
// 协议流程（OpenClaw 微信 ClawBot / iLink Bot API，无需公网服务器）：
// 1. 扫码登录：
//    · `GET <baseUrl>/ilink/bot/get_bot_qrcode?bot_type=3` → `{qrcode, qrcode_img_content}`；
//    · 轮询 `GET <baseUrl>/ilink/bot/get_qrcode_status?qrcode=...`
//      → `wait` → `scaned` → `confirmed`（返回 `bot_token` / `ilink_bot_id` / `ilink_user_id` / `baseurl`）；
// 2. 长轮询收消息：
//    · `POST <baseUrl>/ilink/bot/getupdates`（携带 `get_updates_buf` 与 iLink 标准鉴权头），
//      服务端最长挂起 ~35 秒，收到 `msgs[]` 后提取 `from_user_id` / `context_token` / `text_item.text`；
// 3. 发送回复：
//    · `POST <baseUrl>/ilink/bot/sendmessage`，必须原样回传对应会话的 `context_token`。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../contract/contract.dart';
import 'bot_gateway.dart';
import 'wechat_crypto.dart';

/// 微信 ClawBot（iLink）配置（`bot_token` 经安全存储读取）。
class WechatClawConfig {
  const WechatClawConfig({
    this.baseUrl = ContractBot.wechatClawDefaultBaseUrl,
    this.cdnBaseUrl = ContractBot.wechatClawCdnBaseUrl,
    this.enabled = false,
    this.requireAllowlist = false,
  });

  final String baseUrl;
  final String cdnBaseUrl;
  final bool enabled;
  final bool requireAllowlist;

  /// 返回去除末尾斜杠后的 iLink API 基础地址。
  String get normalizedBaseUrl =>
      baseUrl.trim().isEmpty
          ? ContractBot.wechatClawDefaultBaseUrl
          : baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  /// 返回去除末尾斜杠后的微信 CDN 基础地址。
  String get normalizedCdnBaseUrl =>
      cdnBaseUrl.trim().isEmpty
          ? ContractBot.wechatClawCdnBaseUrl
          : cdnBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
}

/// 扫码登录二维码会话。
class WechatQrSession {
  const WechatQrSession({
    required this.qrcode,
    required this.qrContent,
  });

  final String qrcode;

  /// 二维码内容（通常是 `https://weixin.qq.com/x/...`）。
  final String qrContent;
}

/// 扫码登录轮询结果。
class WechatQrPollResult {
  const WechatQrPollResult({
    required this.status,
    this.botToken,
    this.botId,
    this.userId,
    this.baseUrl,
  });

  /// `wait` | `scaned` | `confirmed` | `expired` | `error`
  final String status;
  final String? botToken;
  final String? botId;
  final String? userId;
  final String? baseUrl;

  /// 是否已确认登录且拿到非空 `botToken`。
  bool get isConfirmed =>
      status == 'confirmed' && (botToken?.trim().isNotEmpty ?? false);
}

/// 微信 ClawBot（iLink）连接器。
class WechatClawConnector {
  WechatClawConnector({
    required WechatClawConfig config,
    required this.botTokenReader,
    required this.adminReader,
    BotHttpClient? httpClient,
    void Function(BotAuditEvent event)? auditSink,
    this.onStatusChanged,
    int Function()? now,
    Future<void> Function(Duration delay)? delayFn,
    Random? random,
  })  : _config = config,
        _http = httpClient ?? IoBotHttpClient(),
        _guard = BotGuard(now: now, auditSink: auditSink),
        _delayFn = delayFn ?? ((d) => Future<void>.delayed(d)),
        _rand = random ?? Random.secure() {
    if (!config.enabled) {
      _sm.transitionTo(ContractBot.statusDisabled);
    }
  }

  final WechatClawConfig _config;
  final Future<String?> Function() botTokenReader;
  final Future<Set<String>> Function() adminReader;
  final BotHttpClient _http;
  final BotGuard _guard;
  final void Function()? onStatusChanged;
  final Future<void> Function(Duration delay) _delayFn;
  final Random _rand;

  final BotStateMachine _sm = BotStateMachine();
  final StreamController<BotInboundMessage> _inbound =
      StreamController<BotInboundMessage>.broadcast();
  final List<BotInboundMessage> _queue = <BotInboundMessage>[];

  /// peerId → 最近一条入站消息带来的 `context_token`（发送回复必填）。
  final Map<String, String> _contextTokens = <String, String>{};

  bool _appAvailable = true;
  bool _stopped = false;
  bool _loopRunning = false;
  String _updatesBuf = '';
  int _reconnectAttempt = 0;

  /// 当前连接状态。
  String get status => _sm.status;

  /// 最近一次连接失败的原因（未失败时为 `null`）。
  String? get failureReason => _sm.failureReason;

  /// App 不可用时已入队待取的消息数量。
  int get queuedCount => _queue.length;

  /// 当前长轮询游标（`get_updates_buf`）。
  String get updatesBuf => _updatesBuf;

  /// 实时入站消息广播流。
  Stream<BotInboundMessage> get inbound => _inbound.stream;

  /// 已记录的 JSONL 格式审计日志列表。
  List<String> get auditJsonl => _guard.auditJsonl;

  /// 生成随机 Base64 编码的 `X-WECHAT-UIN` 请求头值。
  String _wechatUinHeader() {
    final uin = _rand.nextInt(0x7fffffff) + 1;
    return base64Encode(utf8.encode('$uin'));
  }

  /// 切换连接器状态并触发状态变更回调。
  void _transitionTo(String to, {String? failureReason}) {
    _sm.transitionTo(to, failureReason: failureReason);
    onStatusChanged?.call();
  }

  /// 从 iLink 接口响应体中提取非零错误码与错误信息。
  static ({int code, String? message})? _extractApiError(
    Map<String, Object?>? map,
  ) {
    if (map == null) return null;
    final errcode = (map['errcode'] as num?)?.toInt() ?? 0;
    final ret = (map['ret'] as num?)?.toInt() ?? 0;
    final code = errcode != 0 ? errcode : ret;
    if (code == 0) return null;
    final msg = map['errmsg']?.toString().trim();
    return (code: code, message: (msg?.isNotEmpty ?? false) ? msg : null);
  }

  /// 构造携带 `ilink_bot_token` 鉴权信息的 HTTP 请求头。
  Map<String, String> _authHeaders(String token) => {
        'Content-Type': 'application/json',
        'AuthorizationType': 'ilink_bot_token',
        'Authorization': 'Bearer $token',
        'X-WECHAT-UIN': _wechatUinHeader(),
        'iLink-App-Id': 'bot',
        'iLink-App-ClientVersion': ContractBot.wechatClawClientVersion,
      };

  /// 1. 申请微信 ClawBot 登录二维码。
  Future<WechatQrSession> requestQrCode() async {
    final uri = Uri.parse(
      '${_config.normalizedBaseUrl}/ilink/bot/get_bot_qrcode?bot_type=${ContractBot.wechatClawBotType}',
    );
    final res = await _http.get(
      uri,
      headers: {
        'X-WECHAT-UIN': _wechatUinHeader(),
        'iLink-App-Id': 'bot',
      },
      timeout: const Duration(seconds: 15),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('获取微信 ClawBot 二维码失败（HTTP ${res.statusCode}）');
    }
    final map = res.jsonMap();
    final qrcode = map?['qrcode']?.toString().trim() ?? '';
    final content = map?['qrcode_img_content']?.toString().trim() ?? '';
    if (qrcode.isEmpty || content.isEmpty) {
      throw StateError('微信 iLink 未返回有效二维码');
    }
    return WechatQrSession(qrcode: qrcode, qrContent: content);
  }

  /// 2. 轮询扫码确认状态。
  Future<WechatQrPollResult> pollQrStatus(String qrcode) async {
    final uri = Uri.parse(
      '${_config.normalizedBaseUrl}/ilink/bot/get_qrcode_status',
    ).replace(queryParameters: {'qrcode': qrcode});
    final res = await _http.get(
      uri,
      headers: {
        'X-WECHAT-UIN': _wechatUinHeader(),
        'iLink-App-Id': 'bot',
      },
      timeout: const Duration(seconds: 20),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return const WechatQrPollResult(status: 'error');
    }
    final map = res.jsonMap();
    return WechatQrPollResult(
      status: map?['status']?.toString() ?? 'wait',
      botToken: map?['bot_token']?.toString(),
      botId: map?['ilink_bot_id']?.toString(),
      userId: map?['ilink_user_id']?.toString(),
      baseUrl: map?['baseurl']?.toString(),
    );
  }

  /// 测试现有 `bot_token` 是否可用（发一次短超时 `getupdates`）。
  Future<({bool ok, String message})> testConnection() async {
    final token = (await botTokenReader())?.trim() ?? '';
    if (token.isEmpty) {
      return (ok: false, message: '请先扫码登录或填写 Bot Token');
    }
    try {
      final res = await _http.postJson(
        Uri.parse('${_config.normalizedBaseUrl}/ilink/bot/getupdates'),
        headers: _authHeaders(token),
        body: {
          'get_updates_buf': _updatesBuf,
          'base_info': {'channel_version': ContractBot.wechatClawChannelVersion},
        },
        timeout: const Duration(seconds: 10),
      );
      if (res.statusCode == 401 || res.statusCode == 403) {
        return (ok: false, message: '微信 Bot Token 无效或已过期，请重新扫码');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (ok: false, message: '微信 iLink 请求失败（HTTP ${res.statusCode}）');
      }
      final map = res.jsonMap();
      final apiErr = _extractApiError(map);
      if (apiErr != null) {
        if (apiErr.code == ContractBot.wechatClawErrSessionTimeout) {
          return (ok: false, message: '微信登录会话已失效（errcode=-14），请重新扫码');
        }
        final detail =
            apiErr.message != null ? ' ${apiErr.message}' : '';
        return (ok: false, message: '微信 iLink 返回错误（code=${apiErr.code}$detail）');
      }
      return (ok: true, message: '微信 ClawBot 连接正常');
    } on TimeoutException {
      // 长轮询挂起超过 10s 说明鉴权已经通过、正在等待新消息
      return (ok: true, message: '微信 ClawBot 长轮询已连通');
    } catch (e) {
      return (ok: false, message: BotGuard.safeReason(e, [token]));
    }
  }

  /// 启动连接器并开启 `/ilink/bot/getupdates` 长轮询循环。
  Future<void> start() async {
    if (_stopped) {
      throw StateError('微信 ClawBot 连接器已停用，请重建实例');
    }
    _transitionTo(ContractBot.statusConnecting);
    final token = (await botTokenReader())?.trim() ?? '';
    if (token.isEmpty) {
      _transitionTo(ContractBot.statusFailed,
          failureReason: ContractBot.errTokenRequired);
      return;
    }
    if (!_loopRunning) {
      _loopRunning = true;
      unawaited(_pollLoop());
    }
  }

  /// 持续长轮询获取微信入站消息，并在异常或超时后按退避策略重连。
  Future<void> _pollLoop() async {
    while (!_stopped) {
      final token = (await botTokenReader())?.trim() ?? '';
      if (token.isEmpty) {
        if (_sm.status != ContractBot.statusFailed) {
          _transitionTo(ContractBot.statusFailed,
              failureReason: ContractBot.errTokenRequired);
        }
        _loopRunning = false;
        return;
      }
      try {
        final res = await _http.postJson(
          Uri.parse('${_config.normalizedBaseUrl}/ilink/bot/getupdates'),
          headers: _authHeaders(token),
          body: {
            'get_updates_buf': _updatesBuf,
            'base_info': {
              'channel_version': ContractBot.wechatClawChannelVersion,
            },
          },
          timeout: const Duration(milliseconds: ContractBot.wechatClawPollTimeoutMs),
        );
        if (_stopped) break;
        if (res.statusCode == 401 || res.statusCode == 403) {
          _transitionTo(ContractBot.statusFailed,
              failureReason: '微信 Bot Token 已失效，请重新扫码');
          _loopRunning = false;
          return;
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw StateError('HTTP ${res.statusCode}');
        }
        final apiErr = _extractApiError(res.jsonMap());
        if (apiErr != null) {
          if (apiErr.code == ContractBot.wechatClawErrSessionTimeout) {
            _transitionTo(ContractBot.statusFailed,
                failureReason: '微信登录会话已失效（errcode=-14），请重新扫码');
            _loopRunning = false;
            return;
          }
          throw StateError(
            'iLink code=${apiErr.code}'
            '${apiErr.message != null ? ' (${apiErr.message})' : ''}',
          );
        }
        _reconnectAttempt = 0;
        if (_sm.status == ContractBot.statusConnecting) {
          _transitionTo(ContractBot.statusConnected);
        }
        final delivered = await handleUpdatesResponseJson(res.body);
        if (delivered.isEmpty && !_stopped) {
          await _delayFn(const Duration(milliseconds: 500));
        }
      } on TimeoutException {
        // 长轮询正常超时：立即发起下一轮
        if (_sm.status == ContractBot.statusConnecting) {
          _transitionTo(ContractBot.statusConnected);
        }
      } catch (e) {
        if (_stopped) break;
        final reason = BotGuard.safeReason(e, [token]);
        if (_sm.status == ContractBot.statusConnecting ||
            _sm.status == ContractBot.statusConnected) {
          _transitionTo(ContractBot.statusFailed, failureReason: reason);
        }
        final delay = Duration(
          milliseconds: BotGuard.reconnectDelayMs(_reconnectAttempt),
        );
        _reconnectAttempt += 1;
        await _delayFn(delay);
        if (!_stopped && _sm.status == ContractBot.statusFailed) {
          _transitionTo(ContractBot.statusConnecting);
        }
      }
    }
    _loopRunning = false;
  }

  /// 解析 `/ilink/bot/getupdates` 响应（可单测直调）。
  Future<List<BotInboundMessage>> handleUpdatesResponseJson(String raw) async {
    Map<String, Object?> map;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return const [];
      map = decoded;
    } catch (_) {
      return const [];
    }

    final nextBuf = map['get_updates_buf']?.toString();
    if (nextBuf != null && nextBuf.isNotEmpty) {
      _updatesBuf = nextBuf;
    }

    final msgs = map['msgs'];
    if (msgs is! List) return const [];

    final delivered = <BotInboundMessage>[];
    final admins = await adminReader();
    for (final rawMsg in msgs) {
      if (rawMsg is! Map) continue;
      final messageType = (rawMsg['message_type'] as num?)?.toInt() ?? 1;
      if (messageType != 1) continue; // 只处理用户入站消息（2 = bot 发出）

      final fromUser = rawMsg['from_user_id']?.toString().trim() ?? '';
      if (fromUser.isEmpty) continue;

      final contextToken = rawMsg['context_token']?.toString().trim() ?? '';
      if (contextToken.isNotEmpty) {
        _contextTokens[fromUser] = contextToken;
      }

      final text = _extractText(rawMsg['item_list']);
      if (text.isEmpty) continue;

      final ts = _guard.nowMs();
      final msgId = (rawMsg['message_id'] ??
              rawMsg['msg_id'] ??
              rawMsg['client_id'] ??
              '$fromUser:$contextToken:${text.hashCode}')
          .toString();
      if (!_guard.registerSeen(msgId, ts)) continue;

      final inboundMsg = BotInboundMessage(
        channel: ContractBot.channelWechatClaw,
        messageId: msgId,
        chatType: BotChatType.private,
        peerId: fromUser,
        senderId: fromUser,
        text: text,
        ts: ts,
        contextToken: contextToken.isEmpty ? null : contextToken,
      );

      if ((_config.requireAllowlist || admins.isNotEmpty) &&
          !admins.contains(fromUser)) {
        _guard.audit('dropped',
            chatType: BotChatType.private,
            peerId: fromUser,
            senderId: fromUser,
            messageId: msgId,
            textLen: text.length,
            code: ContractBot.errNotAllowed);
        continue;
      }

      _guard.audit('inbound',
          chatType: BotChatType.private,
          peerId: fromUser,
          senderId: fromUser,
          messageId: msgId,
          textLen: text.length);

      if (_appAvailable) {
        _inbound.add(inboundMsg);
        delivered.add(inboundMsg);
      } else if (_queue.length < ContractBot.queueMax) {
        _queue.add(inboundMsg);
        delivered.add(inboundMsg);
        _guard.audit('queued',
            chatType: BotChatType.private,
            peerId: fromUser,
            senderId: fromUser,
            messageId: msgId,
            textLen: text.length);
      } else {
        _guard.audit('dropped',
            chatType: BotChatType.private,
            peerId: fromUser,
            senderId: fromUser,
            messageId: msgId,
            textLen: text.length,
            code: ContractBot.errQueueFull);
      }
    }
    return delivered;
  }

  /// 从 iLink 消息的 `item_list` 中提取纯文本与语音转写内容。
  static String _extractText(Object? itemList) {
    if (itemList is! List) return '';
    final parts = <String>[];
    for (final item in itemList) {
      if (item is! Map) continue;
      final type = (item['type'] as num?)?.toInt();
      if (type == 1) {
        final textItem = item['text_item'];
        if (textItem is Map && textItem['text'] is String) {
          final t = (textItem['text'] as String).trim();
          if (t.isNotEmpty) parts.add(t);
        }
      } else if (type == 3) {
        // 微信 iLink 语音消息（type=3）：服务端自带 ASR 语音转写字段 `voice_item.text`。
        final voiceItem = item['voice_item'];
        final transcribed = voiceItem is Map && voiceItem['text'] is String
            ? (voiceItem['text'] as String).trim()
            : '';
        if (transcribed.isNotEmpty) {
          parts.add(transcribed);
        } else {
          parts.add('[用户发来一条语音消息，微信未返回语音转写文字，请简短提示用户重说一遍或改发文字]');
        }
      }
    }
    return parts.join('\n').trim();
  }

  /// 停用连接器并将状态置为已禁用。
  Future<void> disable() async {
    _stopped = true;
    _transitionTo(ContractBot.statusDisabled);
  }

  /// 停止长轮询并将状态重置为未配置（若状态机允许）。
  Future<void> stop() async {
    _stopped = true;
    if (_sm.canTransition(ContractBot.statusUnconfigured)) {
      _transitionTo(ContractBot.statusUnconfigured);
    }
  }

  /// 设置当前 App 是否处于可即时接收消息的状态。
  void setAppAvailable(bool available) => _appAvailable = available;

  /// 取出并清空离线期间暂存的入站消息队列。
  List<BotInboundMessage> drainQueued() {
    final out = List<BotInboundMessage>.of(_queue);
    _queue.clear();
    return out;
  }

  /// 回复微信消息（必须携带 `context_token`）。
  Future<bool> sendText({
    required String peerId,
    required String text,
    String? contextToken,
    bool proactive = false,
  }) async {
    if (!_guard.allowSend(
        chatType: BotChatType.private, peerId: peerId, proactive: proactive)) {
      _guard.audit('dropped',
          chatType: BotChatType.private,
          peerId: peerId,
          textLen: text.length,
          code: ContractBot.errRateLimited);
      return false;
    }

    final clean = BotGuard.stripMarkdown(text);
    final token = (await botTokenReader())?.trim() ?? '';
    if (token.isEmpty) {
      _guard.audit('error',
          chatType: BotChatType.private,
          peerId: peerId,
          textLen: clean.length,
          code: ContractBot.errTokenRequired);
      return false;
    }

    final ctxTok =
        (contextToken?.trim().isNotEmpty ?? false)
            ? contextToken!.trim()
            : (_contextTokens[peerId] ?? '');
    if (ctxTok.isEmpty) {
      _guard.audit('error',
          chatType: BotChatType.private,
          peerId: peerId,
          textLen: clean.length,
          code: ContractBot.errSendFailed);
      return false;
    }

    try {
      final res = await _http.postJson(
        Uri.parse('${_config.normalizedBaseUrl}/ilink/bot/sendmessage'),
        headers: _authHeaders(token),
        body: {
          'msg': {
            'from_user_id': '',
            'to_user_id': peerId,
            'client_id': 'heracles-${_guard.nowMs()}-${_rand.nextInt(99999)}',
            'message_type': 2,
            'message_state': 2,
            'context_token': ctxTok,
            'item_list': [
              {
                'type': 1,
                'text_item': {'text': clean},
              },
            ],
          },
          'base_info': {
            'channel_version': ContractBot.wechatClawChannelVersion,
          },
        },
        timeout: const Duration(seconds: 15),
      );
      if (res.statusCode < 200 ||
          res.statusCode >= 300 ||
          _extractApiError(res.jsonMap()) != null) {
        _guard.audit('error',
            chatType: BotChatType.private,
            peerId: peerId,
            textLen: clean.length,
            code: ContractBot.errSendFailed);
        return false;
      }
      _guard.audit('sent',
          chatType: BotChatType.private, peerId: peerId, textLen: clean.length);
      return true;
    } catch (_) {
      _guard.audit('error',
          chatType: BotChatType.private,
          peerId: peerId,
          textLen: clean.length,
          code: ContractBot.errSendFailed);
      return false;
    }
  }

  /// 生成指定长度的安全随机字节列表。
  List<int> _randomBytes(int length) =>
      List<int>.generate(length, (_) => _rand.nextInt(256), growable: false);

  /// 通过微信 iLink CDN 发送文件（`media_type=3`, `item.type=4` `file_item`）。
  Future<({bool ok, String? error})> sendFile({
    required String peerId,
    required String fileName,
    required List<int> bytes,
    String? contextToken,
    bool proactive = false,
  }) =>
      _uploadAndSendMedia(
        peerId: peerId,
        bytes: bytes,
        mediaType: 3,
        fileName: fileName,
        contextToken: contextToken,
        proactive: proactive,
      );

  /// 通过微信 iLink CDN 发送图片（`media_type=1`, `item.type=2` `image_item`）。
  Future<({bool ok, String? error})> sendImage({
    required String peerId,
    required List<int> bytes,
    String? contextToken,
    bool proactive = false,
  }) =>
      _uploadAndSendMedia(
        peerId: peerId,
        bytes: bytes,
        mediaType: 1,
        contextToken: contextToken,
        proactive: proactive,
      );

  /// 加密媒体字节并上传至微信 CDN，随后通过 `sendmessage` 发送给指定用户。
  Future<({bool ok, String? error})> _uploadAndSendMedia({
    required String peerId,
    required List<int> bytes,
    required int mediaType,
    String? fileName,
    String? contextToken,
    bool proactive = false,
  }) async {
    if (bytes.isEmpty) {
      return (ok: false, error: '文件内容为空，无法发送');
    }
    if (bytes.length > ContractBot.wechatClawMediaMaxBytes) {
      return (ok: false, error: '文件超过 20 MB 发送上限');
    }
    if (!_guard.allowSend(
        chatType: BotChatType.private, peerId: peerId, proactive: proactive)) {
      _guard.audit('dropped',
          chatType: BotChatType.private,
          peerId: peerId,
          textLen: bytes.length,
          code: ContractBot.errRateLimited);
      return (ok: false, error: '触发发送限流，请稍后再试');
    }

    final token = (await botTokenReader())?.trim() ?? '';
    if (token.isEmpty) {
      _guard.audit('error',
          chatType: BotChatType.private,
          peerId: peerId,
          textLen: bytes.length,
          code: ContractBot.errTokenRequired);
      return (ok: false, error: '未配置微信 Bot Token');
    }

    final ctxTok = (contextToken?.trim().isNotEmpty ?? false)
        ? contextToken!.trim()
        : (_contextTokens[peerId] ?? '');
    if (ctxTok.isEmpty) {
      _guard.audit('error',
          chatType: BotChatType.private,
          peerId: peerId,
          textLen: bytes.length,
          code: ContractBot.errSendFailed);
      return (ok: false, error: '缺少微信会话 context_token');
    }

    try {
      final aesKeyBytes = _randomBytes(16);
      final aesKeyHex = bytesToHex(aesKeyBytes);
      final fileKey = bytesToHex(_randomBytes(16));
      final rawMd5 = md5Hex(bytes);
      final cipherBytes = aes128EcbEncryptPkcs7(bytes, aesKeyBytes);

      // 1. 申请 CDN 上传参数
      final urlRes = await _http.postJson(
        Uri.parse('${_config.normalizedBaseUrl}/ilink/bot/getuploadurl'),
        headers: _authHeaders(token),
        body: {
          'filekey': fileKey,
          'media_type': mediaType,
          'to_user_id': peerId,
          'rawsize': bytes.length,
          'rawfilemd5': rawMd5,
          'filesize': cipherBytes.length,
          'no_need_thumb': true,
          'aeskey': aesKeyHex,
          'base_info': {
            'channel_version': ContractBot.wechatClawChannelVersion,
          },
        },
        timeout: const Duration(seconds: 15),
      );
      if (urlRes.statusCode < 200 || urlRes.statusCode >= 300) {
        return (ok: false, error: '获取上传地址失败（HTTP ${urlRes.statusCode}）');
      }
      final urlMap = urlRes.jsonMap();
      final urlErr = _extractApiError(urlMap);
      if (urlErr != null) {
        return (ok: false, error: '获取上传地址失败（code=${urlErr.code}）');
      }
      final uploadFullUrl = urlMap?['upload_full_url']?.toString().trim() ?? '';
      final uploadParam = urlMap?['upload_param']?.toString().trim() ?? '';
      if (uploadFullUrl.isEmpty && uploadParam.isEmpty) {
        return (ok: false, error: '微信未返回上传参数');
      }
      final cdnUri = uploadFullUrl.isNotEmpty
          ? Uri.parse(uploadFullUrl)
          : Uri.parse(
              '${_config.normalizedCdnBaseUrl}/upload'
              '?encrypted_query_param=${Uri.encodeQueryComponent(uploadParam)}'
              '&filekey=${Uri.encodeQueryComponent(fileKey)}',
            );

      // 2. 上传 AES-128-ECB 密文到微信 CDN
      final cdnRes = await _http.postBytes(
        cdnUri,
        headers: const {'Content-Type': 'application/octet-stream'},
        bytes: cipherBytes,
        timeout: const Duration(seconds: 45),
      );
      if (cdnRes.statusCode < 200 || cdnRes.statusCode >= 300) {
        return (ok: false, error: 'CDN 上传失败（HTTP ${cdnRes.statusCode}）');
      }
      final encryptedParam =
          cdnRes.header('x-encrypted-param')?.trim() ?? '';
      if (encryptedParam.isEmpty) {
        return (ok: false, error: 'CDN 未返回 x-encrypted-param');
      }

      // 3. 通过 sendmessage 发送文件/图片消息
      //    iLink 协议要求 media.aes_key 为 base64(utf8(32位hex密钥))
      final aesKeyB64 = base64Encode(utf8.encode(aesKeyHex));
      final Map<String, Object?> mediaItem;
      if (mediaType == 1) {
        mediaItem = {
          'type': 2,
          'image_item': {
            'media': {
              'encrypt_query_param': encryptedParam,
              'aes_key': aesKeyB64,
              'encrypt_type': 1,
            },
            'mid_size': cipherBytes.length,
          },
        };
      } else {
        final safeName = (fileName?.trim().isNotEmpty ?? false)
            ? fileName!.trim()
            : 'file.bin';
        mediaItem = {
          'type': 4,
          'file_item': {
            'media': {
              'encrypt_query_param': encryptedParam,
              'aes_key': aesKeyB64,
              'encrypt_type': 1,
            },
            'file_name': safeName,
            'len': '${bytes.length}',
          },
        };
      }

      final sendRes = await _http.postJson(
        Uri.parse('${_config.normalizedBaseUrl}/ilink/bot/sendmessage'),
        headers: _authHeaders(token),
        body: {
          'msg': {
            'from_user_id': '',
            'to_user_id': peerId,
            'client_id': 'heracles-${_guard.nowMs()}-${_rand.nextInt(99999)}',
            'message_type': 2,
            'message_state': 2,
            'context_token': ctxTok,
            'item_list': [mediaItem],
          },
          'base_info': {
            'channel_version': ContractBot.wechatClawChannelVersion,
          },
        },
        timeout: const Duration(seconds: 15),
      );
      if (sendRes.statusCode < 200 || sendRes.statusCode >= 300) {
        _guard.audit('error',
            chatType: BotChatType.private,
            peerId: peerId,
            textLen: bytes.length,
            code: ContractBot.errSendFailed);
        return (ok: false, error: '发送媒体消息失败（HTTP ${sendRes.statusCode}）');
      }
      final sendErr = _extractApiError(sendRes.jsonMap());
      if (sendErr != null) {
        _guard.audit('error',
            chatType: BotChatType.private,
            peerId: peerId,
            textLen: bytes.length,
            code: ContractBot.errSendFailed);
        return (ok: false, error: '发送媒体消息失败（code=${sendErr.code}）');
      }
      _guard.audit('sent',
          chatType: BotChatType.private, peerId: peerId, textLen: bytes.length);
      return (ok: true, error: null);
    } catch (e) {
      _guard.audit('error',
          chatType: BotChatType.private,
          peerId: peerId,
          textLen: bytes.length,
          code: ContractBot.errSendFailed);
      return (ok: false, error: BotGuard.safeReason(e, [token]));
    }
  }

  /// 记录审批拒绝审计事件并向对应微信会话发送拒绝提示。
  Future<void> recordApprovalDenied({
    required String peerId,
    String? contextToken,
    required String reasonCode,
  }) async {
    _guard.audit('approval_denied',
        chatType: BotChatType.private, peerId: peerId, code: reasonCode);
    await sendText(
      peerId: peerId,
      contextToken: contextToken,
      text: '该操作需要手机上确认，已拒绝（$reasonCode）',
    );
  }
}
