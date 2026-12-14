// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// #18：整机配置一键备份 / 导出与迁移服务。
// 默认脱敏不包含明文 API Key；换机迁移时用户可显式勾选 includeApiKeys。

import 'dart:convert';
import 'dart:io';

import '../models/settings.dart';
import 'agent_bridge.dart';
import 'settings_controller.dart';

class ConfigBackupResult {
  const ConfigBackupResult({
    required this.ok,
    required this.message,
    this.restoredProviders = 0,
  });

  final bool ok;
  final String message;
  final int restoredProviders;
}

class ConfigBackupService {
  const ConfigBackupService._();

  static const int currentSchemaVersion = 1;

  /// 将当前整机配置序列化为格式化 JSON 字符串。
  static String exportJson(
    AppSettings s, {
    bool includeApiKeys = false,
  }) {
    final providersJson = <Map<String, Object?>>[
      for (final p in s.providers)
        <String, Object?>{
          'id': p.id,
          'name': p.name,
          'baseUrl': p.baseUrl,
          'model': p.model,
          'apiKey': includeApiKeys ? p.apiKey : '',
          'enabled': p.enabled,
          'protocol': p.protocol.name,
          'contextLength': p.contextLength,
          'maxOutputTokens': p.maxOutputTokens,
          'modelCatalog': p.modelCatalog,
        },
    ];
    final payload = <String, Object?>{
      'schemaVersion': currentSchemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'includesApiKeys': includeApiKeys,
      'settings': <String, Object?>{
        'language': s.language.name,
        'modelOutputLanguage': s.modelOutputLanguage.name,
        'fontSize': s.fontSize,
        'appearance': s.appearance.name,
        'themeStyle': s.themeStyle.name,
        'stepDetail': s.stepDetail.name,
        'busySend': s.busySend.name,
        'maxTurns': s.maxTurns,
        'activeProviderId': s.activeProviderId,
        'multiAgentEnabled': s.multiAgentEnabled,
        'petEnabled': s.petEnabled,
        'petStyleId': s.petStyleId,
        'developerMode': s.developerMode,
        'decisionEntryEnabled': s.decisionEntryEnabled,
        'sessionBudgetAlertCny': s.sessionBudgetAlertCny,
        'allowSelfSignedCerts': s.allowSelfSignedCerts,
        'privacyRedactEnabled': s.privacyRedactEnabled,
      },
      'providers': providersJson,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 将备份 JSON 写入临时 `.json` 文件并调起系统分享。
  static Future<({bool ok, String? error})> exportAndShareFile(
    AppSettings s, {
    bool includeApiKeys = false,
  }) async {
    try {
      final jsonStr = exportJson(s, includeApiKeys: includeApiKeys);
      final dir = Directory('${Directory.systemTemp.path}/heracles_backups');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = File(
        '${dir.path}/heracles-backup-${DateTime.now().millisecondsSinceEpoch}.json',
      );
      await file.writeAsString(jsonStr);
      return await AgentBridge.shareFile(file.path);
    } catch (e) {
      return (ok: false, error: '$e');
    }
  }

  /// 从备份 JSON 字符串解析并恢复配置到 [SettingsController]。
  static Future<ConfigBackupResult> importJson(
    String rawJson,
    SettingsController controller,
  ) async {
    try {
      final decoded = jsonDecode(rawJson.trim());
      if (decoded is! Map<String, dynamic>) {
        return const ConfigBackupResult(ok: false, message: '备份格式不正确（需为 JSON 对象）');
      }
      final ver = decoded['schemaVersion'];
      if (ver is! int || ver < 1 || ver > currentSchemaVersion) {
        return const ConfigBackupResult(ok: false, message: '不支持的备份版本号');
      }

      final cur = controller.value;
      final existingKeyById = <String, String>{
        for (final p in cur.providers) p.id: p.apiKey,
      };

      final rawProviders = decoded['providers'];
      var restoredCount = 0;
      if (rawProviders is List && rawProviders.isNotEmpty) {
        final nextProviders = <ModelProviderConfig>[];
        for (final item in rawProviders) {
          if (item is! Map) continue;
          final id = (item['id'] ?? '').toString().trim();
          final name = (item['name'] ?? '').toString().trim();
          if (id.isEmpty && name.isEmpty) continue;
          final resolvedId =
              id.isNotEmpty ? id : 'p_${DateTime.now().microsecondsSinceEpoch}';
          final incomingKey = (item['apiKey'] ?? '').toString().trim();
          final finalKey = incomingKey.isNotEmpty
              ? incomingKey
              : (existingKeyById[resolvedId] ?? '');
          final protoName = (item['protocol'] ?? '').toString();
          final proto = ProviderProtocol.values.firstWhere(
            (e) => e.name == protoName,
            orElse: () => ProviderProtocol.openaiChat,
          );
          final catalog = <String>[
            if (item['modelCatalog'] is List)
              for (final m in item['modelCatalog'] as List)
                if (m.toString().trim().isNotEmpty) m.toString().trim(),
          ];
          nextProviders.add(
            ModelProviderConfig(
              id: resolvedId,
              name: name.isEmpty ? resolvedId : name,
              baseUrl: (item['baseUrl'] ?? '').toString().trim(),
              model: (item['model'] ?? '').toString().trim(),
              apiKey: finalKey,
              enabled: item['enabled'] != false,
              protocol: proto,
              contextLength: (item['contextLength'] as num?)?.toInt() ?? 0,
              maxOutputTokens: (item['maxOutputTokens'] as num?)?.toInt() ?? 0,
              modelCatalog: catalog,
            ),
          );
        }
        if (nextProviders.isNotEmpty) {
          await controller.replaceProviders(nextProviders);
          restoredCount = nextProviders.length;
        }
      }

      final st = decoded['settings'];
      if (st is Map) {
        if (st['fontSize'] is num) {
          await controller.setFontSize((st['fontSize'] as num).toDouble());
        }
        if (st['maxTurns'] is num) {
          await controller.setMaxTurns((st['maxTurns'] as num).toInt());
        }
        if (st['developerMode'] is bool) {
          await controller.setDeveloperMode(st['developerMode'] as bool);
        }
        if (st['decisionEntryEnabled'] is bool) {
          await controller.setDecisionEntryEnabled(
            st['decisionEntryEnabled'] as bool,
          );
        }
        if (st['sessionBudgetAlertCny'] is num) {
          await controller.setSessionBudgetAlertCny(
            (st['sessionBudgetAlertCny'] as num).toDouble(),
          );
        }
        if (st['allowSelfSignedCerts'] is bool) {
          await controller.setAllowSelfSignedCerts(
            st['allowSelfSignedCerts'] as bool,
          );
        }
        if (st['privacyRedactEnabled'] is bool) {
          await controller.setPrivacyRedactEnabled(
            st['privacyRedactEnabled'] as bool,
          );
        }
        if (st['multiAgentEnabled'] is bool) {
          await controller.setMultiAgentEnabled(st['multiAgentEnabled'] as bool);
        }
        if (st['petEnabled'] is bool) {
          await controller.setPetEnabled(st['petEnabled'] as bool);
        }
        final activeId = st['activeProviderId']?.toString().trim() ?? '';
        if (activeId.isNotEmpty &&
            controller.value.providers.any((p) => p.id == activeId)) {
          await controller.setActiveProvider(activeId);
        }
      }

      return ConfigBackupResult(
        ok: true,
        message: restoredCount > 0
            ? '已恢复 $restoredCount 个模型配置与偏好设置'
            : '已恢复偏好设置',
        restoredProviders: restoredCount,
      );
    } catch (e) {
      return ConfigBackupResult(ok: false, message: '解析备份失败：$e');
    }
  }
}
