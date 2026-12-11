// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **BotGateway 抽象 + 连接器状态机 + 会话绑定**（V0.5 第一批，2026-11-03；
// 契约见 `docs/INTERFACE.md` §N19）。
//
// ## 为什么状态机单独一个类
//
// 连接器（WS、重连、解析）都是 IO；状态机是**纯逻辑**。混在一起，"非法迁移
// 抛 StateError"这种断言就得拉起真 socket 才能测。抽出来后五态迁移表可以
// 被单测逐条钉死（§N19.2）。
//
// ## 红线（写进本文件，忘掉的先读这里）
//
// · 鉴权 fail-closed：token 空 ⇒ 拒绝启动，**不发起连接**；
// · 白名单 fail-closed：空白名单 = 拒绝所有人；
// · 群聊触发 fail-closed：botQQ 未知 ⇒ 群聊不响应；
// · **审批红线**：Bot 触发的危险操作走与 App 内完全相同的审批三态；
//   手机未确认 ⇒ 拒绝并写审计（`recordApprovalDenied`）——
//   **不许在无人值守时静默提权**。
library;

import 'dart:convert';
import 'dart:io';

import '../contract/contract.dart';

/// 聊天类型（OneBot 11 的 `message_type`）。
enum BotChatType { private, group }

/// **归一后的入站消息**（已解析段/CQ、已过白名单与触发判定）。
class BotInboundMessage {
  const BotInboundMessage({
    required this.messageId,
    required this.chatType,
    required this.peerId,
    required this.senderId,
    required this.text,
    required this.ts,
    this.channel = 'qq',
    this.isAtBot = false,
    this.isReplyToBot = false,
    this.contextToken,
  });

  /// 来源通道标识（`feishu` / `qq_official` / `wechat_claw` / `qq`）。
  final String channel;

  /// 平台消息 ID（去重键，亦可用于飞书/QQ 被动回复）。
  final String messageId;
  final BotChatType chatType;

  /// 私聊 = 对方 ID；群聊 = 群 ID。
  final String peerId;
  final String senderId;

  /// 归一后的纯文本。
  final String text;

  /// 群聊：是否 @了 bot（触发依据）。
  final bool isAtBot;

  /// 群聊：是否回复 bot 的消息。
  final bool isReplyToBot;

  /// 平台回复上下文令牌（如微信 ClawBot 的 `context_token`）。
  final String? contextToken;

  final int ts;

  /// **会话派生**：Bot 会话 ↔ Heracles 会话（稳定、合法文件名字符、重启可续）。
  String get heraclesSessionId => channel == 'qq'
      ? botSessionIdFor(chatType, peerId)
      : botSessionIdForChannel(channel, chatType, peerId);
}

/// 会话派生规则（§N19.6）：`bot/qq-<chatType>-<peerId>`。
String botSessionIdFor(BotChatType chatType, String peerId) {
  final type = chatType == BotChatType.private ? 'private' : 'group';
  final safePeer = peerId.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '_');
  return '${ContractBot.sessionPrefix}-$type-$safePeer';
}

/// 多通道会话派生规则：`bot/<channel>-<chatType>-<peerId>`。
String botSessionIdForChannel(
  String channel,
  BotChatType chatType,
  String peerId,
) {
  final safeChannel = channel.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '_');
  final type = chatType == BotChatType.private ? 'private' : 'group';
  final safePeer = peerId.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '_');
  return 'bot/$safeChannel-$type-$safePeer';
}

/// **五态状态机**（迁移表钉死，非法迁移抛 [StateError]）。
class BotStateMachine {
  String _status = ContractBot.statusUnconfigured;
  String? _failureReason;

  /// 当前状态机所处的状态标识。
  String get status => _status;

  /// 最近一次失败迁移附带的原因说明。
  String? get failureReason => _failureReason;

  /// 迁移表（§N19.2）。key = 当前态，value = 允许迁往的态。
  static const Map<String, Set<String>> _transitions = {
    ContractBot.statusUnconfigured: {
      ContractBot.statusConnecting,
      ContractBot.statusDisabled,
    },
    ContractBot.statusConnecting: {
      ContractBot.statusConnected,
      ContractBot.statusFailed,
      ContractBot.statusDisabled,
    },
    ContractBot.statusConnected: {
      // stop ⇒ unconfigured；断线重连先回 connecting；
      // ★ 断线 ⇒ failed(原因) → connecting（§N19.2 表里 connected 必须允许 failed，
      //   否则真实断线会触发非法迁移 —— 单测抓过这个洞）
      ContractBot.statusUnconfigured,
      ContractBot.statusConnecting,
      ContractBot.statusFailed,
      ContractBot.statusDisabled,
    },
    ContractBot.statusFailed: {
      // 退避到点 ⇒ 重连
      ContractBot.statusConnecting,
      ContractBot.statusDisabled,
    },
    ContractBot.statusDisabled: {
      // 重新启用：先回 unconfigured，或直接再 connecting
      ContractBot.statusUnconfigured,
      ContractBot.statusConnecting,
    },
  };

  /// 判断当前状态是否允许迁移到目标状态。
  bool canTransition(String to) =>
      _transitions[_status]?.contains(to) ?? false;

  /// 迁移；非法迁移抛 [StateError]（**不许静默吞** —— 状态错了比崩了更危险）。
  void transitionTo(String to, {String? failureReason}) {
    if (!canTransition(to)) {
      throw StateError('Bot 状态机非法迁移：$_status → $to');
    }
    _status = to;
    _failureReason = failureReason;
  }
}

/// **入站处理的审计事件**（由连接器产出，App 侧落 JSONL）。
///
/// ⚠️ 只有**元数据**：正文只记长度，token 永远不在这里出现。
class BotAuditEvent {
  const BotAuditEvent({
    required this.ts,
    required this.kind,
    this.chatType,
    this.peerId,
    this.senderId,
    this.messageId,
    this.textLen,
    this.code,
  });

  final int ts;
  final String kind;
  final String? chatType;
  final String? peerId;
  final String? senderId;
  final String? messageId;
  final int? textLen;
  final String? code;

  /// 序列化为脱敏后的审计字段映射（长标识符按上限截断）。
  Map<String, Object?> toMap() {
    String? clip(String? v) {
      if (v == null) return null;
      final s = v.length > ContractBot.auditMaxChars
          ? v.substring(0, ContractBot.auditMaxChars)
          : v;
      return s;
    }

    return {
      'ts': ts,
      'kind': kind,
      if (chatType != null) 'chatType': chatType,
      if (peerId != null) 'peerId': clip(peerId),
      if (senderId != null) 'senderId': clip(senderId),
      if (messageId != null) 'messageId': clip(messageId),
      if (textLen != null) 'textLen': textLen,
      if (code != null) 'code': code,
    };
  }
}

// ============================================================================
// 多通道共享传输抽象与防线工具（纯 Dart，可注入测试替身）
// ============================================================================

/// 最小 HTTP 响应模型。
class BotHttpResponse {
  const BotHttpResponse({
    required this.statusCode,
    required this.body,
    this.headers = const {},
  });

  final int statusCode;
  final String body;

  /// 小写响应头键值对（供读取 `x-encrypted-param` 等 CDN 响应头）。
  final Map<String, String> headers;

  /// 按不区分大小写的名称读取响应头值。
  String? header(String name) => headers[name.toLowerCase()];

  /// 将响应体解析为 JSON 对象，非对象或解析失败时返回 null。
  Map<String, Object?>? jsonMap() {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, Object?> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}

/// 可注入的 HTTP 请求客户端（用于飞书 / QQ 官方 / 微信 ClawBot）。
abstract class BotHttpClient {
  /// 发送 HTTP GET 请求。
  Future<BotHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration? timeout,
  });

  /// 发送 JSON 格式的 HTTP POST 请求。
  Future<BotHttpResponse> postJson(
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    Duration? timeout,
  });

  /// 发送表单编码的 HTTP POST 请求。
  Future<BotHttpResponse> postForm(
    Uri uri, {
    Map<String, String> headers = const {},
    Map<String, String> fields = const {},
    Duration? timeout,
  });

  /// 发送原始字节流的 HTTP POST 请求。
  Future<BotHttpResponse> postBytes(
    Uri uri, {
    Map<String, String> headers = const {},
    required List<int> bytes,
    Duration? timeout,
  });
}

/// 基于 `dart:io` [HttpClient] 的默认生产实现。
class IoBotHttpClient implements BotHttpClient {
  IoBotHttpClient({HttpClient? client}) : _client = client ?? HttpClient();

  final HttpClient _client;

  /// 发送 HTTP GET 请求并支持可选超时控制。
  @override
  Future<BotHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    final fut = _send('GET', uri, headers: headers);
    return timeout != null ? fut.timeout(timeout) : fut;
  }

  /// 发送 JSON 格式的 HTTP POST 请求并支持可选超时控制。
  @override
  Future<BotHttpResponse> postJson(
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    Duration? timeout,
  }) async {
    final fut = _send('POST', uri, headers: headers, body: body);
    return timeout != null ? fut.timeout(timeout) : fut;
  }

  /// 发送表单编码的 HTTP POST 请求并支持可选超时控制。
  @override
  Future<BotHttpResponse> postForm(
    Uri uri, {
    Map<String, String> headers = const {},
    Map<String, String> fields = const {},
    Duration? timeout,
  }) async {
    final fut = _sendForm(uri, headers: headers, fields: fields);
    return timeout != null ? fut.timeout(timeout) : fut;
  }

  /// 发送原始字节流的 HTTP POST 请求并支持可选超时控制。
  @override
  Future<BotHttpResponse> postBytes(
    Uri uri, {
    Map<String, String> headers = const {},
    required List<int> bytes,
    Duration? timeout,
  }) async {
    final fut = _sendBytes(uri, headers: headers, bytes: bytes);
    return timeout != null ? fut.timeout(timeout) : fut;
  }

  /// 将 HTTP 响应头规范化为小写键名映射。
  static Map<String, String> _collectHeaders(HttpClientResponse res) {
    final map = <String, String>{};
    res.headers.forEach((name, values) {
      if (values.isNotEmpty) {
        map[name.toLowerCase()] = values.join(', ');
      }
    });
    return map;
  }

  /// 执行原始字节流的 POST 请求并读取响应。
  Future<BotHttpResponse> _sendBytes(
    Uri uri, {
    Map<String, String> headers = const {},
    required List<int> bytes,
  }) async {
    final req = await _client.openUrl('POST', uri);
    headers.forEach(
      (k, v) => req.headers.set(k, v, preserveHeaderCase: true),
    );
    req.headers.contentType ??= ContentType.binary;
    req.contentLength = bytes.length;
    req.add(bytes);
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    return BotHttpResponse(
      statusCode: res.statusCode,
      body: text,
      headers: _collectHeaders(res),
    );
  }

  /// 执行带显式长度的表单 POST 请求并读取响应。
  Future<BotHttpResponse> _sendForm(
    Uri uri, {
    Map<String, String> headers = const {},
    Map<String, String> fields = const {},
  }) async {
    final req = await _client.openUrl('POST', uri);
    headers.forEach(
      (k, v) => req.headers.set(k, v, preserveHeaderCase: true),
    );
    req.headers.contentType =
        ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    final bytes = utf8.encode(Uri(queryParameters: fields).query);
    // 显式指定 Content-Length，避免 dart:io 默认发 Transfer-Encoding: chunked
    // 被严格网关（如微信 iLink）以 HTTP 412 拒绝。
    req.contentLength = bytes.length;
    req.add(bytes);
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    return BotHttpResponse(
      statusCode: res.statusCode,
      body: text,
      headers: _collectHeaders(res),
    );
  }

  /// 执行通用 HTTP 请求（带 JSON 请求体时显式设置长度）。
  Future<BotHttpResponse> _send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final req = await _client.openUrl(method, uri);
    headers.forEach(
      (k, v) => req.headers.set(k, v, preserveHeaderCase: true),
    );
    if (body != null) {
      req.headers.contentType ??= ContentType.json;
      final bytes = utf8.encode(jsonEncode(body));
      // 显式指定 Content-Length，避免 dart:io 默认发 Transfer-Encoding: chunked
      // 导致微信 iLink 网关返回 HTTP 412 Precondition Failed。
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    return BotHttpResponse(
      statusCode: res.statusCode,
      body: text,
      headers: _collectHeaders(res),
    );
  }
}

/// 二进制 WebSocket 抽象（飞书 `pbbp2` Protobuf 帧专用）。
abstract class BotBinarySocket {
  /// 接收到的二进制帧数据流。
  Stream<List<int>> get frames;

  /// 发送一帧二进制数据。
  void sendBytes(List<int> data);

  /// 关闭底层 WebSocket 连接。
  Future<void> close();
}

/// `dart:io` 二进制 WebSocket 适配。
class IoBotBinarySocket implements BotBinarySocket {
  IoBotBinarySocket._(this._ws);

  final WebSocket _ws;

  /// 连接到指定地址的二进制 WebSocket 服务。
  static Future<BotBinarySocket> connect(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    final ws = await WebSocket.connect(uri.toString(), headers: headers);
    return IoBotBinarySocket._(ws);
  }

  /// 接收到的二进制帧数据流（文本帧按 UTF-8 转码）。
  @override
  Stream<List<int>> get frames => _ws.map((e) {
        if (e is List<int>) return e;
        if (e is String) return utf8.encode(e);
        return const <int>[];
      });

  /// 发送一帧二进制数据。
  @override
  void sendBytes(List<int> data) => _ws.add(data);

  /// 关闭底层 WebSocket 连接。
  @override
  Future<void> close() => _ws.close();
}

/// 多通道共享工具：Markdown 剥离、指数退避、去重窗口、限流器、错误脱敏。
class BotGuard {
  BotGuard({
    int Function()? now,
    this.auditSink,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _now;
  final void Function(BotAuditEvent event)? auditSink;

  final Map<String, int> _seen = <String, int>{};
  final Map<String, List<int>> _sessionSends = <String, List<int>>{};
  final List<int> _proactiveSends = <int>[];
  final List<String> auditJsonl = <String>[];

  /// 返回当前毫秒时间戳（来自注入时钟或系统时间）。
  int nowMs() => _now();

  /// 指数退避：`base * 2^attempt` 封顶 max。
  static int reconnectDelayMs(int attempt) {
    final shift = attempt.clamp(0, 16);
    final d = ContractBot.reconnectBaseMs * (1 << shift);
    return d > ContractBot.reconnectMaxMs ? ContractBot.reconnectMaxMs : d;
  }

  /// 去重登记：true = 首见；false = 窗口内重复。
  bool registerSeen(String messageId, [int? ts]) {
    final t = ts ?? _now();
    final first = _seen[messageId];
    if (first != null && t - first < ContractBot.dedupeWindowMs) {
      return false;
    }
    if (_seen.length > 64) {
      _seen.removeWhere((_, seenTs) => t - seenTs >= ContractBot.dedupeWindowMs);
    }
    while (_seen.length >= ContractBot.dedupeMaxEntries) {
      _seen.remove(_seen.keys.first);
    }
    _seen[messageId] = t;
    return true;
  }

  /// 出站限流检查（滑动窗口 60s）；通过则记账返回 true，超限返回 false。
  bool allowSend({
    required BotChatType chatType,
    required String peerId,
    bool proactive = false,
  }) {
    final ts = _now();
    final window = ts - 60000;
    final key = '${chatType == BotChatType.private ? 'p' : 'g'}:$peerId';
    final sessionTimes = _sessionSends.putIfAbsent(key, () => <int>[])
      ..removeWhere((t) => t < window);
    if (sessionTimes.length >= ContractBot.ratePerSessionPerMinute) {
      return false;
    }
    if (proactive) {
      _proactiveSends.removeWhere((t) => t < window);
      if (_proactiveSends.length >= ContractBot.proactivePerMinute) {
        return false;
      }
      _proactiveSends.add(ts);
    }
    sessionTimes.add(ts);
    return true;
  }

  /// 写脱敏审计日志（绝不落正文或凭据）。
  void audit(
    String kind, {
    BotChatType? chatType,
    String? peerId,
    String? senderId,
    String? messageId,
    int? textLen,
    String? code,
  }) {
    final ev = BotAuditEvent(
      ts: _now(),
      kind: kind,
      chatType: chatType == null
          ? null
          : (chatType == BotChatType.private ? 'private' : 'group'),
      peerId: peerId,
      senderId: senderId,
      messageId: messageId,
      textLen: textLen,
      code: code,
    );
    auditJsonl.add(jsonEncode(ev.toMap()));
    auditSink?.call(ev);
  }

  /// Markdown 剥离为纯文本（保留链接 URL 与核心文字）。
  static String stripMarkdown(String input) {
    var s = input;
    s = s.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\(([^)]+)\)'),
      (m) => '${m.group(1)} (${m.group(2)})',
    );
    s = s.replaceAll(RegExp(r'```[a-zA-Z0-9_-]*\n?'), '');
    s = s.replaceAll('```', '');
    s = s.replaceAllMapped(
      RegExp(r'^#{1,6}\s+', multiLine: true),
      (_) => '',
    );
    s = s.replaceAllMapped(
      RegExp(r'^[-*]\s+', multiLine: true),
      (_) => '',
    );
    s = s.replaceAll('**', '');
    s = s.replaceAll('__', '');
    s = s.replaceAll('~~', '');
    s = s.replaceAll('`', '');
    return s.trim();
  }

  /// 错误原因脱敏：绝不把 secret / token 原文带出。
  static String safeReason(Object error, [List<String> secrets = const []]) {
    var msg = error.toString();
    for (final s in secrets) {
      if (s.isNotEmpty) msg = msg.replaceAll(s, '***');
    }
    if (msg.length > ContractBot.auditMaxChars) {
      msg = msg.substring(0, ContractBot.auditMaxChars);
    }
    return msg;
  }
}
