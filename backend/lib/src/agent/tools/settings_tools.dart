// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **App 设置读写工具**（`list_settings` / `update_setting`）：
// 让用户直接用自然语言修改外观、语言、字号、思考档位、模型、生图开关、
// 记忆、多智能体、桌面宠物、费用提醒等设置并即时生效。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';

/// 构建 `list_settings` 与 `update_setting` 工具。
List<Tool> buildSettingsTools(ToolFactory f, Capabilities caps) {
  final settings = caps.settings;
  return [
    f.build(
      name: 'list_settings',
      description: '列出可改设置。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{},
      },
      isAvailable: () => settings != null,
      unavailableReason: '不支持读取设置',
      run: (_) => settings!.listSettings(),
    ),
    f.build(
      name: 'update_setting',
      description: '改设置（禁密钥）。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'key': {'type': 'string'},
          'value': <String, dynamic>{},
        },
        'required': ['key', 'value'],
      },
      isAvailable: () => settings != null,
      unavailableReason: '当前环境不支持修改 App 设置',
      run: (args) async {
        final key = requireString(args, 'key').trim();
        if (key.isEmpty) {
          return const CapabilityFailure('key 不能为空');
        }
        if (isSecretSettingKey(key)) {
          return const CapabilityFailure(
            '出于安全考虑，不允许通过对话读取或修改 API Key / Token 等密钥，请前往对应设置页操作',
          );
        }
        if (!args.containsKey('value')) {
          return const CapabilityFailure('缺少 value 参数');
        }
        return settings!.updateSetting(key: key, value: args['value']);
      },
    ),
  ];
}
