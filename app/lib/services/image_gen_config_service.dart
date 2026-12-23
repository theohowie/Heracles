// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **生图模型独立配置服务**（默认关闭，按需启用）。
//
// · 非敏感配置（enabled / reuseActiveProvider / baseUrl / model）存 SharedPreferences；
// · API Key 存 Android Keystore（复用 [SecureKeyStore]，绝不明文落盘、绝不进日志）。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/settings.dart';
import 'settings_controller.dart';

const String _kImageGenPrefsKey = 'heracles.image_gen.config';
const String _kImageGenKeyId = '__image_gen__';

class ImageGenConfig {
  const ImageGenConfig({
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

  ImageGenConfig copyWith({
    bool? enabled,
    bool? reuseActiveProvider,
    String? baseUrl,
    String? apiKey,
    String? model,
  }) =>
      ImageGenConfig(
        enabled: enabled ?? this.enabled,
        reuseActiveProvider: reuseActiveProvider ?? this.reuseActiveProvider,
        baseUrl: baseUrl ?? this.baseUrl,
        apiKey: apiKey ?? this.apiKey,
        model: model ?? this.model,
      );

  Map<String, dynamic> toPrefsJson() => <String, dynamic>{
        'enabled': enabled,
        'reuseActiveProvider': reuseActiveProvider,
        'baseUrl': baseUrl.trim(),
        'model': model.trim(),
      };

  factory ImageGenConfig.fromPrefsJson(
    Map<String, dynamic> json, {
    String apiKey = '',
  }) =>
      ImageGenConfig(
        enabled: json['enabled'] == true,
        reuseActiveProvider: json['reuseActiveProvider'] != false,
        baseUrl: (json['baseUrl'] as String?)?.trim() ?? '',
        apiKey: apiKey,
        model: (json['model'] as String?)?.trim() ?? '',
      );
}

class ImageGenConfigService extends ChangeNotifier {
  ImageGenConfigService._();
  static final ImageGenConfigService instance = ImageGenConfigService._();

  final SecureKeyStore _secureKeys = SecureKeyStore();
  ImageGenConfig _config = const ImageGenConfig();
  bool _loaded = false;

  ImageGenConfig get config => _config;
  bool get loaded => _loaded;

  Future<ImageGenConfig> load({bool force = false}) async {
    if (_loaded && !force) return _config;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kImageGenPrefsKey);
      final key = await _secureKeys.read(_kImageGenKeyId);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _config = ImageGenConfig.fromPrefsJson(decoded, apiKey: key);
        }
      } else {
        _config = ImageGenConfig(apiKey: key);
      }
    } catch (_) {
      // 存储损坏或测试环境未 mock 时维持默认关闭状态，不阻断主流程。
    } finally {
      _loaded = true;
      notifyListeners();
    }
    return _config;
  }

  Future<void> save(ImageGenConfig next) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kImageGenPrefsKey, jsonEncode(next.toPrefsJson()));
    await _secureKeys.write(_kImageGenKeyId, next.apiKey.trim());
    _config = next;
    _loaded = true;
    notifyListeners();
  }

  /// 基于当前配置与活跃对话提供商构造纯 Dart [ImageGenCapability]。
  ///
  /// 未启用、缺模型名、或缺 Base URL / API Key 时返回 `null`（fail-closed）。
  ImageGenCapability? buildCapability({ModelProviderConfig? activeProvider}) {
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
    return OpenAiImageGenCapability(
      baseUrl: baseUrl,
      apiKey: apiKey,
      model: model,
    );
  }
}
