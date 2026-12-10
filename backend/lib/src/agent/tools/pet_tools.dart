// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 桌面像素宠物自定义工具 `create_pet_sprite`（纯 Dart，零 Flutter 依赖）。
// 模型按用户描述生成 8..24 规格的调色板 + 动作帧字符矩阵，校验后返回结构化 JSON，
// 前端监听该工具完成事件即可自动落盘并切换为当前桌面宠物。

import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart';

final RegExp _hexColorRe = RegExp(r'^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');

/// 构建桌面宠物相关工具列表（`create_pet_sprite`）。
List<Tool> buildPetTools() {
  return <Tool>[
    Tool(
      name: 'create_pet_sprite',
      parameterMode: ToolParameterMode.object,
      description:
          '创建并立即应用一只自定义像素风桌面宠物（显示在输入框上边框，支持散步、拖拽和下落）。'
          '请根据用户描述设计 16x16 或 20x20 的像素字符矩阵（`.` 代表透明，其余单字符映射到 palette 中的 `#RRGGBB` 颜色），'
          '并提供 idle（待机）、walk1/walk2（散步两帧）、drag（拖拽悬空）四个动作帧。',
      parameters: const {
        'type': 'object',
        'properties': {
          'name': {
            'type': 'string',
            'description': '宠物名称（2~12字，例如「像素企鹅」「赛博猫头鹰」）',
          },
          'id': {
            'type': 'string',
            'description': '可选唯一标识（仅字母数字短横线；留空自动生成）',
          },
          'palette': {
            'type': 'object',
            'description':
                '单字符到 #RRGGBB 十六进制颜色的映射，例如 {"k":"#111827","w":"#F9FAFB","g":"#22C55E"}（`.` 固定表示透明）',
            'additionalProperties': {'type': 'string'},
          },
          'idle': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '待机帧像素矩阵：16 或 20 行等长字符串（每行 16 或 20 字符）',
          },
          'walk1': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '散步帧 1（与 idle 同尺寸，可选）',
          },
          'walk2': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '散步帧 2（与 idle 同尺寸，可选）',
          },
          'drag': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '被拖拽悬空时的动作帧（与 idle 同尺寸，可选）',
          },
        },
        'required': ['name', 'palette', 'idle'],
      },
      executable: (Map<String, dynamic> args) async {
        final name = (args['name'] ?? '').toString().trim();
        if (name.isEmpty) {
          return jsonEncode({'ok': false, 'error': 'name 不能为空'});
        }

        final rawPalette = args['palette'];
        if (rawPalette is! Map || rawPalette.isEmpty) {
          return jsonEncode({'ok': false, 'error': 'palette 必须是非空颜色映射对象'});
        }
        final palette = <String, String?>{'.': null};
        for (final entry in rawPalette.entries) {
          final key = entry.key.toString();
          if (key.length != 1) continue;
          if (key == '.') {
            palette['.'] = null;
            continue;
          }
          final val = entry.value?.toString().trim() ?? '';
          if (val.isEmpty || val.toLowerCase() == 'transparent') {
            palette[key] = null;
            continue;
          }
          if (!_hexColorRe.hasMatch(val)) {
            return jsonEncode({
              'ok': false,
              'error': 'palette 中字符 "$key" 的颜色 "$val" 不合法，请使用 #RRGGBB 格式',
            });
          }
          palette[key] = val.toUpperCase();
        }
        if (palette.values.where((v) => v != null).isEmpty) {
          return jsonEncode({'ok': false, 'error': 'palette 至少需要一种有效颜色'});
        }

        List<String>? parseFrame(Object? raw, {int? expectedRows, int? expectedCols}) {
          if (raw is! List || raw.isEmpty) return null;
          final lines = raw.map((e) => e.toString()).toList();
          if (lines.length < 8 || lines.length > 24) return null;
          final maxLen = lines.fold<int>(0, (m, s) => s.length > m ? s.length : m);
          if (maxLen < 8 || maxLen > 24) return null;
          final targetCols = expectedCols ?? maxLen;
          final normalized = lines.map((line) {
            if (line.length == targetCols) return line;
            if (line.length > targetCols) return line.substring(0, targetCols);
            return line.padRight(targetCols, '.');
          }).toList();
          if (expectedRows != null && normalized.length != expectedRows) {
            if (normalized.length > expectedRows) {
              return normalized.sublist(0, expectedRows);
            }
            return [
              ...normalized,
              for (var i = normalized.length; i < expectedRows; i++)
                '.' * targetCols,
            ];
          }
          return normalized;
        }

        final idle = parseFrame(args['idle']);
        if (idle == null) {
          return jsonEncode({
            'ok': false,
            'error': 'idle 必须是 8~24 行、每行 8~24 字符的像素矩阵',
          });
        }
        final rows = idle.length;
        final cols = idle.first.length;
        final walk1 = parseFrame(args['walk1'], expectedRows: rows, expectedCols: cols) ?? idle;
        final walk2 = parseFrame(args['walk2'], expectedRows: rows, expectedCols: cols) ?? idle;
        final drag = parseFrame(args['drag'], expectedRows: rows, expectedCols: cols) ?? idle;

        final rawId = (args['id'] ?? '').toString().trim().toLowerCase();
        final safeId = rawId
            .replaceAll(RegExp(r'[^a-z0-9_-]'), '-')
            .replaceAll(RegExp(r'-+'), '-')
            .replaceAll(RegExp(r'^-|-$'), '');
        final id = safeId.isNotEmpty
            ? (safeId.startsWith('custom-') ? safeId : 'custom-$safeId')
            : 'custom-${DateTime.now().millisecondsSinceEpoch}';

        return jsonEncode(<String, Object?>{
          'ok': true,
          'action': 'pet_sprite_created',
          'message': '已生成像素宠物「$name」（${cols}x$rows），并应用到输入框上方地面。',
          'sprite': <String, Object?>{
            'id': id,
            'name': name,
            'palette': palette,
            'idle': idle,
            'walk1': walk1,
            'walk2': walk2,
            'drag': drag,
          },
        });
      },
    ),
  ];
}
