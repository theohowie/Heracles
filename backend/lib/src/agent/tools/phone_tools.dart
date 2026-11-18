// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **手机界面操作工具（1.0 DEVICE-01 第二片，2026-11-17）** —— `phone_ui`。
//
// 上层是「观察 → 定位 → 动作」的闭环，底层只做两件事：`uiautomator dump`（看）与
// `input ...`（点/滑/打字/按键）。解析与命令生成全在 `ui_automation.dart`（纯逻辑、可单测）。
//
// ## 为什么要单独一个工具，而不是让模型自己拼 shell
//
// · 让模型手写 dump 解析 = 每次都要在上下文里塞几千字 XML，且容易数错坐标；
// · 直接 `input tap 500 800` 是**盲点**：分辨率/密度/窗口一变就全错；
// · 这不是只读操作，必须走审批（手机上的点击可能真的花钱/发消息）。
//
// ## 边界（不猜）
//
// · `input text` 只吃 ASCII ⇒ 中文/emoji 明确报错（见 ui_automation.typeCommand）；
// · 找不到目标 ⇒ 报错并列出当前可见文字；
// · 不实现「自动滚动找元素」这类猜测逻辑：找不到就让模型先 observe / 先 swipe。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';
import '../ui_automation.dart';

/// 观察用的 dump 文本上限（字符）—— 界面再复杂也不能把窗口吃光。
const int kUiObserveMaxChars = 6000;

List<Tool> buildPhoneTools(ToolFactory f, Capabilities caps) {
  final shell = caps.shell;

  Future<CapabilityResult> runOnDevice(String command, {int timeoutSec = 30}) async {
    final r = await shell!.run(
      command,
      timeout: Duration(seconds: timeoutSec),
    );
    return r;
  }

  Future<UiDump> observeDump() async {
    final r = await runOnDevice(observeCommand());
    if (r is CapabilityFailure) {
      throw UiAutomationError(
        '读取界面失败：${r.reason}\n'
        '（phone_ui 需要手机 shell + uiautomator；若提示找不到命令，说明当前执行面不是手机）',
      );
    }
    final text = r is CapabilitySuccess ? r.data : '';
    final start = text.indexOf('<hierarchy');
    if (start < 0) {
      throw UiAutomationError(
        '界面 dump 没返回 XML（前 200 字：${text.length > 200 ? '${text.substring(0, 200)}…' : text}）。'
        '常见原因：屏幕锁屏 / dump 超时 / 无 uiautomator 权限。',
      );
    }
    return parseUiDump(text.substring(start));
  }

  return [
    f.build(
      name: 'phone_ui',
      description: '看/操作手机真实界面：observe 给可点控件与坐标；tap 按文字/id/坐标；type 仅 ASCII；'
          'swipe/key/back。都走审批；看不到目标先 observe。',
      parameters: {
        'type': 'object',
        'properties': {
          'action': {
            'type': 'string',
            'enum': ['observe', 'tap', 'type', 'swipe', 'key', 'back'],
            'description': 'observe 看；tap 点；type 输入；swipe 滑；key/back 按键。',
          },
          'text': {'type': 'string', 'description': 'tap 目标文字（精确）或 type 内容。'},
          'contains': {'type': 'string', 'description': 'tap 目标文字（包含即可）。'},
          'id': {'type': 'string', 'description': 'resource-id（可只给后半段）。'},
          'index': {'type': 'integer', 'description': '节点序号（observe 的 #N）。'},
          'x': {'type': 'integer', 'description': '起点 x。'},
          'y': {'type': 'integer', 'description': '起点 y。'},
          'x2': {'type': 'integer', 'description': '终点 x。'},
          'y2': {'type': 'integer', 'description': '终点 y。'},
          'ms': {'type': 'integer', 'description': '时长 ms，默认 300。'},
          'key': {'type': 'string', 'description': '按键名（back/home/…）或数字 keycode。'},
        },
        'required': ['action'],
      },
      isAvailable: () => shell != null,
      unavailableReason: '当前环境没有手机 shell 能力，操作不了界面',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        try {
          switch (action) {
            case 'observe':
              final dump = await observeDump();
              final body = renderUiDump(dump);
              final capped = body.length <= kUiObserveMaxChars
                  ? body
                  : '${body.substring(0, kUiObserveMaxChars)}\n…（节点过多，已截断）';
              return CapabilitySuccess(capped, metadata: const {'surface': 'device'});

            case 'tap':
              final x = optionalInt(args, 'x');
              final y = optionalInt(args, 'y');
              late final String cmd;
              if (x != null && y != null) {
                cmd = tapCommand(x, y);
              } else {
                final sel = UiSelector(
                  text: args['text'] as String?,
                  contains: args['contains'] as String?,
                  id: args['id'] as String?,
                  index: optionalInt(args, 'index'),
                );
                if (sel.isEmpty) {
                  return const CapabilityFailure(
                    'tap 需要 text / contains / id / index 之一，或 x+y 坐标。',
                  );
                }
                final dump = await observeDump();
                final target = resolveUiTarget(dump, sel);
                cmd = tapCommand(target.centerX, target.centerY);
              }
              final r = await runOnDevice(cmd);
              if (r is CapabilityFailure) return r;
              return CapabilitySuccess('已点击（`$cmd`）。建议随后 action=observe 复核界面。', metadata: const {'surface': 'device'});

            case 'type':
              final t = (args['text'] as String?) ?? '';
              final cmd = typeCommand(t);
              final r = await runOnDevice(cmd);
              if (r is CapabilityFailure) return r;
              return CapabilitySuccess('已输入（`$cmd`）。', metadata: const {'surface': 'device'});

            case 'swipe':
              final x1 = optionalInt(args, 'x');
              final y1 = optionalInt(args, 'y');
              final x2 = optionalInt(args, 'x2');
              final y2 = optionalInt(args, 'y2');
              if (x1 == null || y1 == null || x2 == null || y2 == null) {
                return const CapabilityFailure('swipe 需要 x / y / x2 / y2。');
              }
              final cmd = swipeCommand(x1, y1, x2, y2,
                  durationMs: optionalInt(args, 'ms') ?? 300);
              final r = await runOnDevice(cmd);
              if (r is CapabilityFailure) return r;
              return CapabilitySuccess('已滑动（`$cmd`）。', metadata: const {'surface': 'device'});

            case 'key':
            case 'back':
              final cmd = keyCommand(
                action == 'back' ? 'back' : ((args['key'] as String?) ?? ''),
              );
              final r = await runOnDevice(cmd);
              if (r is CapabilityFailure) return r;
              return CapabilitySuccess('已按键（`$cmd`）。', metadata: const {'surface': 'device'});

            default:
              return CapabilityFailure(
                '不支持的 action `$action`（可用：observe / tap / type / swipe / key / back）。',
              );
          }
        } on UiAutomationError catch (e) {
          return CapabilityFailure(e.message, isRetryable: true);
        }
      },
    ),
  ];
}