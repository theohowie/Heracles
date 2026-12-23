// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **系统 TTS 与流式分句朗读服务**（打电话模式方案一：Android 原生 TextToSpeech）。
//
// · 零新依赖、零 API 费用、完全离线；
// · 提供纯函数 [cleanForSpeech]（剥离 Markdown/代码块/链接）和
//   [SentenceStreamBuffer]（按标点流式切句，首句无需等整段回答完成）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'media_gen_config_services.dart';
import 'settings_controller.dart';

/// 把 Markdown 回答清洗成适合口语朗读的纯文本。
String cleanForSpeech(String raw) {
  var s = raw;
  // 1. 围栏代码块 → 简短口语提示（不逐字念代码符号）
  s = s.replaceAll(RegExp(r'```[\s\S]*?```'), ' 代码已显示在屏幕上。 ');
  // 未闭合代码块（流式吐字中）
  s = s.replaceAll(RegExp(r'```[\s\S]*$'), ' 正在生成代码。 ');
  // 2. 图片 ![说明](path) → 只保留说明
  s = s.replaceAllMapped(
    RegExp(r'!\[([^\]]*)\]\([^)]*\)'),
    (m) => (m.group(1) ?? '').trim(),
  );
  // 3. 链接 [文字](url) → 只保留文字
  s = s.replaceAllMapped(
    RegExp(r'\[([^\]]+)\]\([^)]*\)'),
    (m) => (m.group(1) ?? '').trim(),
  );
  // 4. 裸 URL
  s = s.replaceAll(RegExp(r'https?://\S+'), '');
  // 5. 行内代码与常见 Markdown 标记
  s = s.replaceAll('`', '');
  s = s.replaceAll(RegExp(r'(^|\n)\s{0,3}#{1,6}\s+'), r'$1');
  s = s.replaceAll(RegExp(r'\*\*|__|\*|_'), '');
  s = s.replaceAll(RegExp(r'(^|\n)\s*[-*+]\s+'), r'$1');
  // 6. 合并多余空白
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s;
}

/// 流式分句缓冲器：每次收到增量文本后，立即吐出可播报的完整句子。
class SentenceStreamBuffer {
  final StringBuffer _buf = StringBuffer();
  static final RegExp _boundary = RegExp(r'[。！？；!?\n]');

  /// 追加增量文本，返回本批切出的完整句子列表（已做口语化清洗）。
  List<String> push(String delta) {
    if (delta.isEmpty) return const <String>[];
    _buf.write(delta);
    final out = <String>[];
    var current = _buf.toString();
    while (true) {
      final m = _boundary.firstMatch(current);
      if (m == null) break;
      final end = m.end;
      final piece = cleanForSpeech(current.substring(0, end));
      if (piece.isNotEmpty) out.add(piece);
      current = current.substring(end);
    }
    _buf
      ..clear()
      ..write(current);
    return out;
  }

  /// 一轮回答结束时刷出剩余尾句。
  String? flush() {
    final rem = cleanForSpeech(_buf.toString());
    _buf.clear();
    return rem.isEmpty ? null : rem;
  }

  /// 打断时清空缓冲。
  void clear() => _buf.clear();
}

/// 对接 Kotlin [VoiceTtsBridge]（`heracles/device` 通道）的轻量服务。
class VoiceTtsService {
  VoiceTtsService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('heracles/device');

  static final VoiceTtsService shared = VoiceTtsService();
  final MethodChannel _channel;

  /// 优先尝试 B 轨（已启用的云端 `/audio/speech`），失败/未配置/超时自动无缝回落 A 轨（离线系统 TTS）。
  Future<bool> speak(String text, {bool flush = false}) async {
    final cleaned = cleanForSpeech(text);
    if (cleaned.isEmpty) return true;

    final cloudOk = await _tryCloudSpeak(cleaned);
    if (cloudOk) return true;

    return _speakSystem(cleaned, flush: flush);
  }

  Future<bool> _tryCloudSpeak(String cleaned) async {
    try {
      final svc = CloudTtsConfigService.instance;
      if (!svc.loaded) await svc.load();
      final cfg = svc.config;
      if (!cfg.enabled) return false;
      final active = SettingsController.activeInstance?.value.effectiveProvider;
      final baseUrl = cfg.reuseActiveProvider
          ? (active?.baseUrl ?? '').trim()
          : cfg.baseUrl.trim();
      final apiKey = cfg.reuseActiveProvider
          ? (active?.apiKey ?? '').trim()
          : cfg.apiKey.trim();
      final endpoint = normalizeAudioSpeechEndpoint(baseUrl);
      if (endpoint.isEmpty || apiKey.isEmpty || cfg.model.trim().isEmpty) {
        return false;
      }

      final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
      try {
        final req = await client.postUrl(Uri.parse(endpoint));
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
        req.headers.contentType = ContentType.json;
        req.write(
          jsonEncode(<String, dynamic>{
            'model': cfg.model.trim(),
            'input': cleaned,
            'voice': cfg.voice.trim().isEmpty ? 'alloy' : cfg.voice.trim(),
          }),
        );
        final resp = await req.close().timeout(const Duration(seconds: 12));
        if (resp.statusCode != 200) return false;
        final chunks = <int>[];
        await for (final c in resp) {
          chunks.addAll(c);
        }
        if (chunks.isEmpty) return false;
        final playRes = await _channel.invokeMapMethod<String, dynamic>(
          'tts.playBytes',
          <String, dynamic>{'bytes': Uint8List.fromList(chunks)},
        );
        return playRes?['ok'] == true;
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      return false;
    }
  }

  Future<bool> _speakSystem(String cleaned, {bool flush = false}) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'tts.speak',
        <String, dynamic>{'text': cleaned, 'flush': flush},
      );
      return res?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMapMethod<String, dynamic>('tts.stop');
    } catch (_) {
      // 非 Android / 未挂载通道时静默忽略
    }
  }

  Future<void> setRate(double rate) async {
    try {
      await _channel.invokeMapMethod<String, dynamic>(
        'tts.setRate',
        <String, dynamic>{'rate': rate},
      );
    } catch (_) {}
  }

  Future<bool> isSpeaking() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('tts.isSpeaking');
      return res?['speaking'] == true;
    } catch (_) {
      return false;
    }
  }
}

/// 规范化 OpenAI 兼容云端语音合成接口（`/v1/audio/speech`）。
String normalizeAudioSpeechEndpoint(String baseUrl) {
  var u = baseUrl.trim();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  if (u.isEmpty) return '';
  final lower = u.toLowerCase();
  if (lower.endsWith('/audio/speech')) return u;
  if (lower.endsWith('/v1')) return '$u/audio/speech';
  return '$u/v1/audio/speech';
}

/// 通话模式轻量 VAD 控制器：检测到用户停顿超过 [silenceWindow] 后自动触发发送。
class VoiceVadController {
  VoiceVadController({
    this.silenceWindow = const Duration(milliseconds: 1200),
    required this.onUtteranceComplete,
  });

  final Duration silenceWindow;
  final void Function(String text) onUtteranceComplete;
  Timer? _timer;
  String _latest = '';

  void onPartial(String text) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    _latest = cleaned;
    _timer?.cancel();
    _timer = Timer(silenceWindow, () {
      final done = _latest.trim();
      _latest = '';
      if (done.isNotEmpty) onUtteranceComplete(done);
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _latest = '';
  }

  void dispose() => cancel();
}
