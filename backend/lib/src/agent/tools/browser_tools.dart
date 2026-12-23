// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **浏览器操控与控制台报错回喂工具**（单工具多动作，严控 schema 开销）。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';

/// 构建紧凑型 `browser_action` 工具。
List<Tool> buildBrowserTools(ToolFactory f, Capabilities caps) {
  final browser = caps.browser;
  return [
    f.build(
      name: 'browser_action',
      description: '操控内置浏览器及读 JS 报错。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': [
              'navigate',
              'click',
              'type',
              'scroll',
              'read_dom',
              'screenshot',
              'console_logs',
            ],
          },
          'url': {'type': 'string'},
          'selector': {'type': 'string'},
          'text': {'type': 'string'},
          'direction': {'type': 'string'},
        },
        'required': ['action'],
      },
      isAvailable: () => browser != null,
      unavailableReason: '当前环境未挂载内置浏览器操控能力',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        switch (action) {
          case 'navigate':
            final url = (optionalString(args, 'url') ?? '').trim();
            if (!isAllowedBrowserUrl(url)) {
              return CapabilityFailure('不支持的浏览器 URL（仅限 http/https）：$url');
            }
            return browser!.navigate(url);
          case 'click':
            final sel = (optionalString(args, 'selector') ?? '').trim();
            if (sel.isEmpty) return const CapabilityFailure('click 缺少 selector');
            return browser!.click(sel);
          case 'type':
            final sel = (optionalString(args, 'selector') ?? '').trim();
            final text = optionalString(args, 'text') ?? '';
            if (sel.isEmpty) return const CapabilityFailure('type 缺少 selector');
            return browser!.inputText(sel, text);
          case 'scroll':
            final dir = (optionalString(args, 'direction') ?? 'down').trim();
            return browser!.scroll(dir);
          case 'read_dom':
            return browser!.readDom();
          case 'screenshot':
            return browser!.screenshot();
          case 'console_logs':
            return browser!.readConsoleLogs();
          default:
            return CapabilityFailure('未知 browser_action：$action');
        }
      },
    ),
  ];
}
