// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **可选扩展配置服务**：视频生成模型（`generate_video`）与云端 TTS 音色（`/audio/speech`）。
//
// · 默认全部关闭（零费用；语音默认走免费离线 Android 系统 TTS）；
// · API Key 统一存 Android Keystore（[SecureKeyStore]），绝不明文落盘。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/settings.dart';
import 'settings_controller.dart';

// ---------------------------------------------------------------- Video Gen

const String _kVideoGenPrefsKey = 'heracles.video_gen.config';
const String _kVideoGenKeyId = '__video_gen__';

class VideoGenConfig {
  const VideoGenConfig({
    this.enabled = false,
    this.reuseActiveProvider = true,
    this.baseUrl = '',
    this.apiKey = '',
    this.model = '',
  });

  final bool enabled;
  final bool reuseActiveProvider;
  final String baseUrl;
  final String apiKey;
  final String model;

  Map<String, dynamic> toPrefsJson() => <String, dynamic>{
        'enabled': enabled,
        'reuseActiveProvider': reuseActiveProvider,
        'baseUrl': baseUrl.trim(),
        'model': model.trim(),
      };

  factory VideoGenConfig.fromPrefsJson(
    Map<String, dynamic> json, {
    String apiKey = '',
  }) =>
      VideoGenConfig(
        enabled: json['enabled'] == true,
        reuseActiveProvider: json['reuseActiveProvider'] != false,
        baseUrl: (json['baseUrl'] as String?)?.trim() ?? '',
        apiKey: apiKey,
        model: (json['model'] as String?)?.trim() ?? '',
      );
}

class VideoGenConfigService extends ChangeNotifier {
  VideoGenConfigService._();
  static final VideoGenConfigService instance = VideoGenConfigService._();

  final SecureKeyStore _secureKeys = SecureKeyStore();
  VideoGenConfig _config = const VideoGenConfig();
  bool _loaded = false;

  VideoGenConfig get config => _config;
  bool get loaded => _loaded;

  Future<VideoGenConfig> load({bool force = false}) async {
    if (_loaded && !force) return _config;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kVideoGenPrefsKey);
      final key = await _secureKeys.read(_kVideoGenKeyId);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _config = VideoGenConfig.fromPrefsJson(decoded, apiKey: key);
        }
      } else {
        _config = VideoGenConfig(apiKey: key);
      }
    } catch (_) {
      // 保持默认关闭
    } finally {
      _loaded = true;
      notifyListeners();
    }
    return _config;
  }

  Future<void> save(VideoGenConfig next) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kVideoGenPrefsKey, jsonEncode(next.toPrefsJson()));
    await _secureKeys.write(_kVideoGenKeyId, next.apiKey.trim());
    _config = next;
    _loaded = true;
    notifyListeners();
  }

  VideoGenCapability? buildCapability({ModelProviderConfig? activeProvider}) {
    if (!_config.enabled) return null;
    final model = _config.model.trim();
    if (model.isEmpty) return null;
    final baseUrl = _config.reuseActiveProvider
        ? (activeProvider?.baseUrl ?? '').trim()
        : _config.baseUrl.trim();
    final apiKey = _config.reuseActiveProvider
        ? (activeProvider?.apiKey ?? '').trim()
        : _config.apiKey.trim();
    if (baseUrl.isEmpty || apiKey.isEmpty) return null;
    return OpenAiVideoGenCapability(
      baseUrl: baseUrl,
      apiKey: apiKey,
      model: model,
    );
  }
}

// ---------------------------------------------------------------- Cloud TTS

const String _kCloudTtsPrefsKey = 'heracles.cloud_tts.config';
const String _kCloudTtsKeyId = '__cloud_tts__';

class CloudTtsConfig {
  const CloudTtsConfig({
    this.enabled = false,
    this.reuseActiveProvider = true,
    this.baseUrl = '',
    this.apiKey = '',
    this.model = 'tts-1',
    this.voice = 'alloy',
  });

  final bool enabled;
  final bool reuseActiveProvider;
  final String baseUrl;
  final String apiKey;
  final String model;
  final String voice;

  Map<String, dynamic> toPrefsJson() => <String, dynamic>{
        'enabled': enabled,
        'reuseActiveProvider': reuseActiveProvider,
        'baseUrl': baseUrl.trim(),
        'model': model.trim(),
        'voice': voice.trim(),
      };

  factory CloudTtsConfig.fromPrefsJson(
    Map<String, dynamic> json, {
    String apiKey = '',
  }) =>
      CloudTtsConfig(
        enabled: json['enabled'] == true,
        reuseActiveProvider: json['reuseActiveProvider'] != false,
        baseUrl: (json['baseUrl'] as String?)?.trim() ?? '',
        apiKey: apiKey,
        model: (json['model'] as String?)?.trim() ?? 'tts-1',
        voice: (json['voice'] as String?)?.trim() ?? 'alloy',
      );
}

class CloudTtsConfigService extends ChangeNotifier {
  CloudTtsConfigService._();
  static final CloudTtsConfigService instance = CloudTtsConfigService._();

  final SecureKeyStore _secureKeys = SecureKeyStore();
  CloudTtsConfig _config = const CloudTtsConfig();
  bool _loaded = false;

  CloudTtsConfig get config => _config;
  bool get loaded => _loaded;

  Future<CloudTtsConfig> load({bool force = false}) async {
    if (_loaded && !force) return _config;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kCloudTtsPrefsKey);
      final key = await _secureKeys.read(_kCloudTtsKeyId);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _config = CloudTtsConfig.fromPrefsJson(decoded, apiKey: key);
        }
      } else {
        _config = CloudTtsConfig(apiKey: key);
      }
    } catch (_) {
      // 保持默认关闭（回落免费离线系统 TTS）
    } finally {
      _loaded = true;
      notifyListeners();
    }
    return _config;
  }

  Future<void> save(CloudTtsConfig next) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCloudTtsPrefsKey, jsonEncode(next.toPrefsJson()));
    await _secureKeys.write(_kCloudTtsKeyId, next.apiKey.trim());
    _config = next;
    _loaded = true;
    notifyListeners();
  }
}
