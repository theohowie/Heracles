// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **App 设置读写能力抽象**（纯 Dart，零 Flutter 依赖）。
//
// 安全红线：
// · 绝不暴露或修改任何 API Key / Token / 密码等密钥；
// · 高风险/安全敏感设置（权限档位、确认方式、开发者模式、自签证书、隐私脱敏）
//   由宿主/审批层要求用户明确确认后才生效。
library;

import 'capabilities.dart';

/// 属于安全/权限敏感类的设置键（变更需经用户审批确认）。
const Set<String> kSensitiveSettingKeys = <String>{
  'permission',
  'confirm_mode',
  'developer_mode',
  'allow_self_signed_certs',
  'privacy_redact_enabled',
};

/// 判断一个键名是否疑似密钥/凭据（一律拒绝，禁止经对话读写）。
bool isSecretSettingKey(String key) {
  final lower = key.trim().toLowerCase();
  return lower.contains('apikey') ||
      lower.contains('api_key') ||
      lower.contains('token') ||
      lower.contains('secret') ||
      lower.contains('password') ||
      lower.contains('credential') ||
      lower == 'key';
}

/// 宿主注入的 App 设置读写能力。
abstract class SettingsCapability {
  /// 读取当前全部可配置设置（白名单，不含任何密钥）。
  Future<CapabilityResult> listSettings();

  /// 修改单个白名单设置项并立即持久化生效。
  Future<CapabilityResult> updateSetting({
    required String key,
    required dynamic value,
  });
}
