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
          '创建并立即应用一只自定义像素风桌面宠物（显示在输入框上边框，支持散步、拖拽和下落）。\n'
          '【有参考图时（强烈优先）】直接传 `name` 和 `use_latest_image: true`（可配 `grid_size`: 24~40，默认 32），'
          '系统会自动抗黑边去底、剔除水印并众数采样像素化为 32x32 高还原精灵与 4 帧动画，绝不要看图手敲 ASCII，也不要把 grid_size 设太小（默认 32 最清晰）。\n'
          '【无图纯文字创作时】手写 `palette` 与 20x20 或 24x24 的 `idle`/`walk1`/`walk2`/`drag`，必须遵循像素画法：\n'
          '1. 统一 1px 深墨色外描边（如 k:#1E293B），禁止无描边糊块；\n'
          '2. Q版二头身（上半 55% 为大头+发型/耳朵/帽子+对称大眼+白色高光点+腮红，下半 45% 为服饰+小手+尾巴/道具，双脚紧贴最底行）；\n'
          '3. 控制 8~12 个协调色（主色+阴影+高光+皮肤+眼瞳+点缀色），保证脸部与躯干左右严格对称。',
      parameters: const {
        'type': 'object',
        'properties': {
          'name': {
            'type': 'string',
            'description': '宠物名称（2~12字，例如「鲸鱼女仆」「像素企鹅」）',
          },
          'use_latest_image': {
            'type': 'boolean',
            'description': '用户发了参考图时必须设为 true，直接基于用户刚发的图片去底去水印高精度像素化',
          },
          'grid_size': {
            'type': 'integer',
            'description': '图片像素化分辨率（24~40，默认 32；仅 use_latest_image=true 时有效）',
          },
          'id': {
            'type': 'string',
            'description': '可选唯一标识（仅字母数字短横线；留空自动生成）',
          },
          'palette': {
            'type': 'object',
            'description':
                '纯文字绘制时使用：单字符到 #RRGGBB 十六进制颜色的映射（`.` 固定表示透明）',
            'properties': <String, Object?>{},
            'additionalProperties': {'type': 'string'},
          },
          'idle': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '纯文字绘制时使用：16~24 行等长像素矩阵',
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
          'tap': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '被点击时的反应动作帧（与 idle 同尺寸，可选）',
          },
          'fall': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '自由下落时的动作帧（与 idle 同尺寸，可选）',
          },
          'celebrate': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '任务完成时的庆祝动作帧（与 idle 同尺寸，可选）',
          },
        },
        'required': ['name'],
      },
      executable: (Map<String, dynamic> args) async {
        final name = (args['name'] ?? '').toString().trim();
        if (name.isEmpty) {
          return jsonEncode({'ok': false, 'error': 'name 不能为空'});
        }

        final rawId = (args['id'] ?? '').toString().trim().toLowerCase();
        final safeId = rawId
            .replaceAll(RegExp(r'[^a-z0-9_-]'), '-')
            .replaceAll(RegExp(r'-+'), '-')
            .replaceAll(RegExp(r'^-|-$'), '');
        final id = safeId.isNotEmpty
            ? (safeId.startsWith('custom-') ? safeId : 'custom-$safeId')
            : 'custom-${DateTime.now().millisecondsSinceEpoch}';

        if (args['use_latest_image'] == true) {
          final rawGrid = args['grid_size'];
          final gridSize = (rawGrid is num ? rawGrid.toInt() : 32).clamp(24, 40);
          return jsonEncode(<String, Object?>{
            'ok': true,
            'action': 'pet_sprite_from_image',
            'id': id,
            'name': name,
            'grid_size': gridSize,
            'message':
                '已基于用户图片抗黑边去底、剔除水印并高精度像素化生成宠物「$name」（${gridSize}x$gridSize），'
                '已应用到输入框上方地面，且前端已在工具卡片中自动渲染 512x512 清晰像素预览大图（点击可全屏放大查看，无需再引用工作区旧预览图）。',
          });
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
          if (lines.length < 8 || lines.length > 32) return null;
          final maxLen = lines.fold<int>(0, (m, s) => s.length > m ? s.length : m);
          if (maxLen < 8 || maxLen > 32) return null;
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
        final tap = parseFrame(args['tap'], expectedRows: rows, expectedCols: cols) ?? idle;
        final fall = parseFrame(args['fall'], expectedRows: rows, expectedCols: cols) ?? drag;
        final celebrate = parseFrame(args['celebrate'], expectedRows: rows, expectedCols: cols) ?? tap;

        return jsonEncode(<String, Object?>{
          'ok': true,
          'action': 'pet_sprite_created',
          'message':
              '已生成像素宠物「$name」（${cols}x$rows），已应用到输入框上方地面，且前端已在工具卡片中自动渲染 512x512 清晰像素预览大图（点击可全屏放大查看）。',
          'sprite': <String, Object?>{
            'id': id,
            'name': name,
            'palette': palette,
            'idle': idle,
            'walk1': walk1,
            'walk2': walk2,
            'drag': drag,
            'tap': tap,
            'fall': fall,
            'celebrate': celebrate,
          },
        });
      },
    ),
  ];
}
