// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **后台进程管理工具**（单工具多动作，紧凑 schema）。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';

/// 构建 `process_action` 工具。
List<Tool> buildProcessTools(ToolFactory f, Capabilities caps) {
  final mgr = caps.processManager;
  return [
    f.build(
      name: 'process_action',
      description: '管后台进程。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': ['start', 'list', 'read', 'send', 'stop'],
          },
          'command': {'type': 'string'},
          'process_id': {'type': 'string'},
          'input': {'type': 'string'},
        },
        'required': ['action'],
      },
      isAvailable: () => mgr != null,
      unavailableReason: '当前环境不支持后台进程管理',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        switch (action) {
          case 'start':
            return mgr!.startProcess(optionalString(args, 'command') ?? '');
          case 'list':
            return mgr!.listProcesses();
          case 'read':
            return mgr!.readOutput(optionalString(args, 'process_id') ?? '');
          case 'send':
            return mgr!.sendInput(
              optionalString(args, 'process_id') ?? '',
              optionalString(args, 'input') ?? '',
            );
          case 'stop':
            return mgr!.stopProcess(optionalString(args, 'process_id') ?? '');
          default:
            return CapabilityFailure('未知 process_action：$action');
        }
      },
    ),
  ];
}
