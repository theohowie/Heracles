import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'voice_stream.dart';

/// 语音识别服务商类型。
enum VoiceAsrProviderKind {
  local('local', '本地离线'),
  qwen('qwen', '千问流式语音'),
  doubao('doubao', '豆包流式语音');

  const VoiceAsrProviderKind(this.wireName, this.label);

  final String wireName;
  final String label;

  /// 将持久化的协议名称解析为语音识别服务商枚举值。
  static VoiceAsrProviderKind fromWire(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'qwen' => VoiceAsrProviderKind.qwen,
      'doubao' => VoiceAsrProviderKind.doubao,
      _ => VoiceAsrProviderKind.local,
    };
  }
}

/// 默认服务端点与模型常量。
const String kDefaultQwenAsrEndpoint =
    'wss://dashscope.aliyuncs.com/api-ws/v1/inference';
const String kDefaultQwenAsrModel = 'paraformer-realtime-v2';

const String kDefaultDoubaoAsrEndpoint =
    'wss://openspeech.bytedance.com/api/v3/sauc/bigmodel';
const String kDefaultDoubaoAsrResourceId = 'volc.bigasr.sauc.duration';

/// 语音识别服务商配置（含千问 DashScope / 豆包火山引擎流式配置）。
class VoiceAsrProviderConfig {
  const VoiceAsrProviderConfig({
    this.kind = VoiceAsrProviderKind.local,
    this.qwenEndpoint = kDefaultQwenAsrEndpoint,
    this.qwenModel = kDefaultQwenAsrModel,
    this.qwenApiKey = '',
    this.doubaoEndpoint = kDefaultDoubaoAsrEndpoint,
    this.doubaoResourceId = kDefaultDoubaoAsrResourceId,
    this.doubaoAppId = '',
    this.doubaoAccessToken = '',
  });

  final VoiceAsrProviderKind kind;
  final String qwenEndpoint;
  final String qwenModel;
  final String qwenApiKey;
  final String doubaoEndpoint;
  final String doubaoResourceId;
  final String doubaoAppId;
  final String doubaoAccessToken;

  /// 判断当前是否启用了云端流式语音识别服务。
  bool get isCloud => kind != VoiceAsrProviderKind.local;

  /// 判断当前所选服务商的必要凭据是否已配置完整。
  bool get isConfigured => switch (kind) {
        VoiceAsrProviderKind.local => true,
        VoiceAsrProviderKind.qwen => qwenApiKey.trim().isNotEmpty,
        VoiceAsrProviderKind.doubao =>
          doubaoAppId.trim().isNotEmpty && doubaoAccessToken.trim().isNotEmpty,
      };

  /// 返回按需覆盖指定字段后的新配置副本。
  VoiceAsrProviderConfig copyWith({
    VoiceAsrProviderKind? kind,
    String? qwenEndpoint,
    String? qwenModel,
    String? qwenApiKey,
    String? doubaoEndpoint,
    String? doubaoResourceId,
    String? doubaoAppId,
    String? doubaoAccessToken,
  }) =>
      VoiceAsrProviderConfig(
        kind: kind ?? this.kind,
        qwenEndpoint: qwenEndpoint ?? this.qwenEndpoint,
        qwenModel: qwenModel ?? this.qwenModel,
        qwenApiKey: qwenApiKey ?? this.qwenApiKey,
        doubaoEndpoint: doubaoEndpoint ?? this.doubaoEndpoint,
        doubaoResourceId: doubaoResourceId ?? this.doubaoResourceId,
        doubaoAppId: doubaoAppId ?? this.doubaoAppId,
        doubaoAccessToken: doubaoAccessToken ?? this.doubaoAccessToken,
      );
}

/// 语音识别服务商配置持久化（密钥存 SecureStorage，非密钥存 SharedPreferences）。
class VoiceAsrProviderStore {
  static const _kKind = 'heracles.voice_asr_provider';
  static const _kQwenEndpoint = 'heracles.voice_qwen_endpoint';
  static const _kQwenModel = 'heracles.voice_qwen_model';
  static const _kDoubaoEndpoint = 'heracles.voice_doubao_endpoint';
  static const _kDoubaoResourceId = 'heracles.voice_doubao_resource_id';

  static const _kSecQwenKey = 'heracles.voice_qwen_api_key';
  static const _kSecDoubaoAppId = 'heracles.voice_doubao_app_id';
  static const _kSecDoubaoToken = 'heracles.voice_doubao_access_token';

  static const FlutterSecureStorage _secure = FlutterSecureStorage(
    aOptions: AndroidOptions.defaultOptions,
  );

  /// 从本地偏好与安全存储中加载语音识别服务商配置。
  static Future<VoiceAsrProviderConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    final kind = VoiceAsrProviderKind.fromWire(prefs.getString(_kKind));
    final qwenEp = prefs.getString(_kQwenEndpoint)?.trim();
    final qwenModel = prefs.getString(_kQwenModel)?.trim();
    final doubaoEp = prefs.getString(_kDoubaoEndpoint)?.trim();
    final doubaoRes = prefs.getString(_kDoubaoResourceId)?.trim();

    String qwenKey = '';
    String doubaoAppId = '';
    String doubaoToken = '';
    try {
      qwenKey = (await _secure.read(key: _kSecQwenKey)) ?? '';
      doubaoAppId = (await _secure.read(key: _kSecDoubaoAppId)) ?? '';
      doubaoToken = (await _secure.read(key: _kSecDoubaoToken)) ?? '';
    } catch (_) {
      // 安全存储不可用时回落空串，不阻塞设置页打开
    }

    return VoiceAsrProviderConfig(
      kind: kind,
      qwenEndpoint:
          (qwenEp == null || qwenEp.isEmpty) ? kDefaultQwenAsrEndpoint : qwenEp,
      qwenModel:
          (qwenModel == null || qwenModel.isEmpty) ? kDefaultQwenAsrModel : qwenModel,
      qwenApiKey: qwenKey,
      doubaoEndpoint: (doubaoEp == null || doubaoEp.isEmpty)
          ? kDefaultDoubaoAsrEndpoint
          : doubaoEp,
      doubaoResourceId: (doubaoRes == null || doubaoRes.isEmpty)
          ? kDefaultDoubaoAsrResourceId
          : doubaoRes,
      doubaoAppId: doubaoAppId,
      doubaoAccessToken: doubaoToken,
    );
  }

  /// 将语音识别服务商配置分别持久化至本地偏好与安全存储。
  static Future<void> save(VoiceAsrProviderConfig cfg) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKind, cfg.kind.wireName);
    await prefs.setString(
      _kQwenEndpoint,
      cfg.qwenEndpoint.trim().isEmpty
          ? kDefaultQwenAsrEndpoint
          : cfg.qwenEndpoint.trim(),
    );
    await prefs.setString(
      _kQwenModel,
      cfg.qwenModel.trim().isEmpty
          ? kDefaultQwenAsrModel
          : cfg.qwenModel.trim(),
    );
    await prefs.setString(
      _kDoubaoEndpoint,
      cfg.doubaoEndpoint.trim().isEmpty
          ? kDefaultDoubaoAsrEndpoint
          : cfg.doubaoEndpoint.trim(),
    );
    await prefs.setString(
      _kDoubaoResourceId,
      cfg.doubaoResourceId.trim().isEmpty
          ? kDefaultDoubaoAsrResourceId
          : cfg.doubaoResourceId.trim(),
    );

    await _writeOrDelete(_kSecQwenKey, cfg.qwenApiKey.trim());
    await _writeOrDelete(_kSecDoubaoAppId, cfg.doubaoAppId.trim());
    await _writeOrDelete(_kSecDoubaoToken, cfg.doubaoAccessToken.trim());
  }

  /// 向安全存储写入凭据，值为空时删除对应键。
  static Future<void> _writeOrDelete(String key, String value) async {
    try {
      if (value.isEmpty) {
        await _secure.delete(key: key);
      } else {
        await _secure.write(key: key, value: value);
      }
    } catch (_) {}
  }
}

/// 根据配置构造云端流式识别解码器；本地模式返回 null（交由本地 sherpa 处理）。
VoiceStreamDecoder? createCloudStreamDecoder(VoiceAsrProviderConfig cfg) {
  return switch (cfg.kind) {
    VoiceAsrProviderKind.local => null,
    VoiceAsrProviderKind.qwen => QwenStreamDecoder(cfg),
    VoiceAsrProviderKind.doubao => DoubaoStreamDecoder(cfg),
  };
}

/// 生成 32 位十六进制随机 ID（DashScope `task_id` / 火山 `X-Api-Connect-Id`）。
String _randomHexId() {
  final rnd = math.Random();
  final b = StringBuffer();
  for (var i = 0; i < 32; i++) {
    b.write(rnd.nextInt(16).toRadixString(16));
  }
  return b.toString();
}

/// 抽象 WebSocket 传输接口（生产走 `dart:io` `WebSocket`，测试可注入假连接）。
abstract class AsrWebSocket {
  /// WebSocket 接收消息的数据流。
  Stream<dynamic> get stream;

  /// 通过 WebSocket 发送文本或二进制数据帧。
  void add(dynamic data);

  /// 关闭当前 WebSocket 连接。
  Future<void> close();
}

class _IoAsrWebSocket implements AsrWebSocket {
  _IoAsrWebSocket(this._ws);
  final WebSocket _ws;

  /// 返回底层 WebSocket 接收数据流。
  @override
  Stream<dynamic> get stream => _ws;

  /// 向底层 WebSocket 发送数据帧。
  @override
  void add(dynamic data) => _ws.add(data);

  /// 关闭底层 WebSocket 连接。
  @override
  Future<void> close() => _ws.close();
}

typedef AsrWebSocketConnector = Future<AsrWebSocket> Function(
  String url,
  Map<String, dynamic> headers,
);

@visibleForTesting
AsrWebSocketConnector? cloudWebSocketConnectorForTest;

/// 建立 WebSocket 连接（支持测试环境注入假连接器）。
Future<AsrWebSocket> _connectWs(String url, Map<String, dynamic> headers) {
  final testConn = cloudWebSocketConnectorForTest;
  if (testConn != null) return testConn(url, headers);
  return WebSocket.connect(url, headers: headers)
      .then((ws) => _IoAsrWebSocket(ws));
}

// ============================================================================
// 千问流式语音识别（DashScope WebSocket 实时识别）
// ============================================================================

/// 阿里云 DashScope 流式语音识别解码器（支持 `paraformer-realtime-v2` / `fun-asr-realtime`）。
class QwenStreamDecoder implements VoiceStreamDecoder {
  QwenStreamDecoder(this.config);

  final VoiceAsrProviderConfig config;
  final _updates = StreamController<VoiceDecodeUpdate>.broadcast();

  AsrWebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  final String _taskId = _randomHexId();
  final Completer<void> _started = Completer<void>();
  bool _disposed = false;
  bool _finishedSent = false;

  final List<String> _committed = <String>[];
  String _partial = '';

  /// 千问流式语音识别结果的增量更新流。
  @override
  Stream<VoiceDecodeUpdate> get updates => _updates.stream;

  /// 拼接已定稿句子与当前未定稿部分文本。
  String get _fullText {
    final base = _committed.join();
    if (_partial.isEmpty) return base;
    return '$base$_partial';
  }

  /// 建立千问 WebSocket 连接并发送任务启动指令。
  @override
  Future<void> start() async {
    final key = config.qwenApiKey.trim();
    if (key.isEmpty) {
      throw StateError('千问 API Key 未配置');
    }
    final url = config.qwenEndpoint.trim().isEmpty
        ? kDefaultQwenAsrEndpoint
        : config.qwenEndpoint.trim();
    final model = config.qwenModel.trim().isEmpty
        ? kDefaultQwenAsrModel
        : config.qwenModel.trim();

    _ws = await _connectWs(url, <String, dynamic>{
      'Authorization': 'bearer $key',
    });

    _sub = _ws!.stream.listen(
      _onMessage,
      onError: (Object err) {
        if (!_started.isCompleted) _started.completeError(err);
        if (!_updates.isClosed) {
          _updates.add(VoiceDecodeUpdate(_fullText, done: true));
        }
      },
      onDone: () {
        if (!_started.isCompleted) {
          _started.completeError(StateError('千问语音连接提前关闭'));
        }
        if (!_updates.isClosed) {
          _updates.add(VoiceDecodeUpdate(_fullText, done: true));
        }
      },
    );

    _ws!.add(jsonEncode(<String, dynamic>{
      'header': <String, dynamic>{
        'action': 'run-task',
        'task_id': _taskId,
        'streaming': 'duplex',
      },
      'payload': <String, dynamic>{
        'task_group': 'audio',
        'task': 'asr',
        'function': 'recognition',
        'model': model,
        'parameters': <String, dynamic>{
          'format': 'pcm',
          'sample_rate': kVoiceChunkSampleRate,
        },
        'input': <String, dynamic>{},
      },
    }));

    await _started.future.timeout(const Duration(seconds: 8));
  }

  /// 解析千问服务端下发的 JSON 事件并分发识别结果。
  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    Map<String, dynamic>? msg;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) msg = decoded;
    } catch (_) {
      return;
    }
    if (msg == null) return;
    final header = msg['header'] as Map?;
    final event = header?['event']?.toString() ?? '';
    switch (event) {
      case 'task-started':
        if (!_started.isCompleted) _started.complete();
      case 'result-generated':
        final payload = msg['payload'] as Map?;
        final output = payload?['output'] as Map?;
        final sentence = output?['sentence'] as Map?;
        final text = sentence?['text']?.toString() ?? '';
        final sentenceEnd = sentence?['sentence_end'] == true;
        if (sentenceEnd) {
          if (text.isNotEmpty) _committed.add(text);
          _partial = '';
        } else {
          _partial = text;
        }
        if (!_updates.isClosed) {
          _updates.add(VoiceDecodeUpdate(
            _fullText,
            endpoint: sentenceEnd,
            done: false,
          ));
        }
      case 'task-finished':
        if (!_updates.isClosed) {
          _updates.add(VoiceDecodeUpdate(_fullText, done: true));
        }
      case 'task-failed':
        final errMsg = header?['error_message']?.toString() ?? '千问语音识别失败';
        if (!_started.isCompleted) {
          _started.completeError(StateError(errMsg));
        }
        if (!_updates.isClosed) {
          _updates.add(VoiceDecodeUpdate(_fullText, done: true));
        }
    }
  }

  /// 向千问流式识别连接发送一段 PCM 音频数据。
  @override
  void accept(Uint8List pcm) {
    if (_disposed || _finishedSent || _ws == null || pcm.isEmpty) return;
    _ws!.add(pcm);
  }

  /// 发送结束任务指令以通知千问音频流传输完毕。
  @override
  void finish() {
    if (_disposed || _finishedSent || _ws == null) return;
    _finishedSent = true;
    _ws!.add(jsonEncode(<String, dynamic>{
      'header': <String, dynamic>{
        'action': 'finish-task',
        'task_id': _taskId,
        'streaming': 'duplex',
      },
      'payload': <String, dynamic>{'input': <String, dynamic>{}},
    }));
  }

  /// 释放千问流式识别连接、订阅与结果流资源。
  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _sub?.cancel();
    _sub = null;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    if (!_updates.isClosed) await _updates.close();
  }
}

// ============================================================================
// 豆包流式语音识别（火山引擎 BigModel SAUC v3 WebSocket）
// ============================================================================

/// 火山引擎豆包大模型流式语音识别解码器（SAUC v3 二进制帧协议）。
class DoubaoStreamDecoder implements VoiceStreamDecoder {
  DoubaoStreamDecoder(this.config);

  final VoiceAsrProviderConfig config;
  final _updates = StreamController<VoiceDecodeUpdate>.broadcast();

  AsrWebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  bool _disposed = false;
  bool _finishedSent = false;
  String _lastText = '';

  /// 豆包流式语音识别结果的增量更新流。
  @override
  Stream<VoiceDecodeUpdate> get updates => _updates.stream;

  /// 建立豆包 SAUC WebSocket 连接并发送初始化请求帧。
  @override
  Future<void> start() async {
    final appId = config.doubaoAppId.trim();
    final token = config.doubaoAccessToken.trim();
    if (appId.isEmpty || token.isEmpty) {
      throw StateError('豆包 App ID 或 Access Token 未配置');
    }
    final url = config.doubaoEndpoint.trim().isEmpty
        ? kDefaultDoubaoAsrEndpoint
        : config.doubaoEndpoint.trim();
    final resourceId = config.doubaoResourceId.trim().isEmpty
        ? kDefaultDoubaoAsrResourceId
        : config.doubaoResourceId.trim();

    _ws = await _connectWs(url, <String, dynamic>{
      'X-Api-App-Key': appId,
      'X-Api-Access-Key': token,
      'X-Api-Resource-Id': resourceId,
      'X-Api-Connect-Id': _randomHexId(),
    });

    _sub = _ws!.stream.listen(
      _onMessage,
      onError: (_) {
        if (!_updates.isClosed) {
          _updates.add(VoiceDecodeUpdate(_lastText, done: true));
        }
      },
      onDone: () {
        if (!_updates.isClosed) {
          _updates.add(VoiceDecodeUpdate(_lastText, done: true));
        }
      },
    );

    final initPayload = utf8.encode(jsonEncode(<String, dynamic>{
      'user': <String, dynamic>{'uid': 'heracles'},
      'audio': <String, dynamic>{
        'format': 'pcm',
        'rate': kVoiceChunkSampleRate,
        'bits': 16,
        'channel': 1,
      },
      'request': <String, dynamic>{
        'model_name': 'bigmodel',
        'enable_itn': true,
        'enable_punc': true,
      },
    }));
    _ws!.add(_encodeFrame(
      messageType: 0x01, // full client request
      flags: 0x00,
      serialization: 0x01, // JSON
      compression: 0x01, // gzip
      payload: Uint8List.fromList(gzip.encode(initPayload)),
    ));
  }

  /// 构造火山 SAUC 二进制帧（4 字节头 + 4 字节大端长度 + payload）。
  static Uint8List _encodeFrame({
    required int messageType,
    required int flags,
    required int serialization,
    required int compression,
    required Uint8List payload,
  }) {
    final out = ByteData(8 + payload.length);
    out.setUint8(0, (0x01 << 4) | 0x01); // version=1, header_size=1 (4 bytes)
    out.setUint8(1, ((messageType & 0x0F) << 4) | (flags & 0x0F));
    out.setUint8(2, ((serialization & 0x0F) << 4) | (compression & 0x0F));
    out.setUint8(3, 0x00);
    out.setUint32(4, payload.length, Endian.big);
    final bytes = out.buffer.asUint8List();
    bytes.setRange(8, 8 + payload.length, payload);
    return bytes;
  }

  /// 解析豆包二进制响应帧并提取识别文本更新。
  void _onMessage(dynamic raw) {
    if (raw is! List<int> || raw.length < 8) return;
    final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
    final headerBytes = (bytes[0] & 0x0F) * 4;
    if (headerBytes < 4 || bytes.length < headerBytes + 4) return;
    final msgType = (bytes[1] >> 4) & 0x0F;
    final flags = bytes[1] & 0x0F;
    final compression = bytes[2] & 0x0F;

    var offset = headerBytes;
    // 带序列号的响应帧在 payload 前多 4 字节 sequence
    if ((flags & 0x01) != 0 || (flags & 0x03) == 0x03) {
      offset += 4;
    }
    if (msgType == 0x0F) {
      // error frame: 4 字节 error_code + 4 字节 msg_size + msg
      if (!_updates.isClosed) {
        _updates.add(VoiceDecodeUpdate(_lastText, done: true));
      }
      return;
    }
    if (bytes.length < offset + 4) return;
    final bd = ByteData.sublistView(bytes);
    final payloadSize = bd.getUint32(offset, Endian.big);
    offset += 4;
    if (bytes.length < offset + payloadSize) return;
    var payload = bytes.sublist(offset, offset + payloadSize);
    if (compression == 0x01) {
      try {
        payload = Uint8List.fromList(gzip.decode(payload));
      } catch (_) {
        return;
      }
    }
    try {
      final map = jsonDecode(utf8.decode(payload));
      if (map is Map) {
        final result = map['result'];
        String text = _lastText;
        if (result is Map && result['text'] is String) {
          text = result['text'] as String;
        }
        _lastText = text;
        final isLast = (flags & 0x02) != 0;
        if (!_updates.isClosed) {
          _updates.add(VoiceDecodeUpdate(_lastText, done: isLast));
        }
      }
    } catch (_) {}
  }

  /// 将 PCM 音频分片打包为压缩二进制帧并发送至豆包服务端。
  @override
  void accept(Uint8List pcm) {
    if (_disposed || _finishedSent || _ws == null || pcm.isEmpty) return;
    _ws!.add(_encodeFrame(
      messageType: 0x02, // audio only request
      flags: 0x00,
      serialization: 0x00, // none
      compression: 0x01, // gzip
      payload: Uint8List.fromList(gzip.encode(pcm)),
    ));
  }

  /// 发送带结束标记的末帧以通知豆包音频输入结束。
  @override
  void finish() {
    if (_disposed || _finishedSent || _ws == null) return;
    _finishedSent = true;
    _ws!.add(_encodeFrame(
      messageType: 0x02,
      flags: 0x02, // last audio packet
      serialization: 0x00,
      compression: 0x01,
      payload: Uint8List.fromList(gzip.encode(const <int>[])),
    ));
  }

  /// 释放豆包流式识别连接、订阅与结果流资源。
  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _sub?.cancel();
    _sub = null;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    if (!_updates.isClosed) await _updates.close();
  }
}
