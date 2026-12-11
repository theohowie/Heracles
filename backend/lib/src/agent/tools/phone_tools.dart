// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 手机界面操作的统一工具。无障碍可用时走原生节点/ACTION_SET_TEXT；
// 不可用时回落 shell + uiautomator。所有动作都要求先观察，不靠盲猜成功。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';
import '../ui_automation.dart';

const int kUiObserveMaxChars = 6000;

/// 观察手机当前界面（无障碍优先，回落 `uiautomator dump`）。
///
/// phone_ui 工具与 shell `input` 命令门禁（2026-11-23 GATE-SEC-02 补洞）共用；
/// 失败抛 [UiAutomationError]，消息直接给模型。
Future<({UiDump dump, String surface, Map<String, dynamic>? metadata})>
observePhoneUi(Capabilities caps) async {
  String? accessibilityFailure;
  final auto = caps.phoneAutomation;
  if (auto != null) {
    final r = await auto.observe();
    if (r is CapabilitySuccess) {
      try {
        final parsed = parseUiDump(r.data);
        // Some OEM accessibility trees expose only the application window
        // shell and omit every child. That is not a usable observation.
        if (parsed.nodes.length > 1) {
          return (dump: parsed, surface: 'accessibility', metadata: r.metadata);
        }
        accessibilityFailure = '无障碍只返回 ${parsed.nodes.length} 个节点，缺少可操作内容';
      } on UiAutomationError catch (e) {
        accessibilityFailure = e.message;
      }
    } else if (r is CapabilityFailure) {
      if (r.code == 'E_PHONE_AUTOMATION_EXITED') {
        throw UiAutomationError('${r.reason} 本轮必须停止，不能再回落到手机 shell 继续操作。');
      }
      accessibilityFailure = r.reason;
    }
  }

  final shell = caps.shell;
  if (shell == null) {
    throw UiAutomationError(
      accessibilityFailure == null
          ? '当前环境既没有无障碍服务，也没有手机 shell 能力。'
          : '无障碍观察失败：$accessibilityFailure；当前环境也没有手机 shell 能力。',
    );
  }
  final r = await shell.run(observeCommand(), timeout: const Duration(seconds: 30));
  if (r is CapabilityFailure) {
    final autoPart = accessibilityFailure == null
        ? '无障碍服务不可用'
        : '无障碍观察失败：$accessibilityFailure';
    throw UiAutomationError(
      '读取界面失败：$autoPart\n'
      '手机 shell 也失败：${r.reason}',
    );
  }
  final text = r is CapabilitySuccess ? r.data : '';
  final start = text.indexOf('<hierarchy');
  if (start < 0) {
    throw UiAutomationError(
      '界面 dump 没返回 XML（前 200 字：'
      '${text.length > 200 ? '${text.substring(0, 200)}…' : text}）。'
      '常见原因：屏幕锁屏 / dump 超时 / 无 uiautomator 权限。',
    );
  }
  return (
    dump: parseUiDump(text.substring(start)),
    surface: 'device',
    metadata: const <String, dynamic>{'surface': 'device'},
  );
}

/// 构建手机界面操作工具集（优先无障碍服务，不可用时回落手机 shell）。
List<Tool> buildPhoneTools(
  ToolFactory f,
  Capabilities caps, {
  bool Function()? isOutboundSendAuthorized,
}) {
  final shell = caps.shell;
  final auto = caps.phoneAutomation;

  Future<CapabilityResult> runShell(
    String command, {
    int timeoutSec = 30,
  }) async {
    if (shell == null) {
      return const CapabilityFailure('当前环境没有手机 shell 能力，也不能使用无障碍服务。');
    }
    return shell.run(command, timeout: Duration(seconds: timeoutSec));
  }

  Future<({UiDump dump, String surface, Map<String, dynamic>? metadata})>
  observeWithSurface() => observePhoneUi(caps);

  /// **高风险门禁（2026-11-23 用户裁定「命令即授权」后的新语义）**。
  ///
  /// 返回 null = 放行；返回字符串 = 拒绝理由（直接回给模型）。
  /// · credentials / payment / systemPermission：维持**整屏硬暂停**（fail-closed，
  ///   密码/支付/系统权限与命令无关，永远要人）；
  /// · outboundMessage（聊天页的「发送」按钮等）：只有**提交动作**（[isSubmit]，
  ///   即点在发送入口本身、或可能触发提交的按键）才拦 —— 清残留、输入、
  ///   点别处、滑动不再连坐。真机实测（2026-11-23）：QQ 一有草稿「发送」
  ///   按钮就常驻，旧逻辑连"清掉残留重打"都被拒，任务死锁；
  /// · 提交动作被拦时，若本轮用户命令已明确要求发送（[isOutboundSendAuthorized]）
  ///   ⇒ 放行 —— 用户的命令本身就是授权，不再反复问。
  String? highRiskGate(UiRiskFinding? risk, {required bool isSubmit}) {
    if (risk == null) return null;
    if (risk.kind != UiRiskKind.outboundMessage) {
      return highRiskPauseMessage(risk);
    }
    if (!isSubmit) return null;
    if (isOutboundSendAuthorized?.call() ?? false) return null;
    return highRiskPauseMessage(risk);
  }

  Future<CapabilityResult> runAutoThenShell({
    required String action,
    required Map<String, dynamic> args,
    required String Function() shellCommand,
    required String successText,
    String? shellForbiddenReason,
  }) async {
    if (auto != null) {
      final r = await auto.act(action, args);
      if (r is CapabilitySuccess) {
        return CapabilitySuccess(
          r.data.isEmpty ? successText : r.data,
          metadata: const <String, dynamic>{'surface': 'accessibility'},
        );
      }
      if (r is CapabilityFailure && r.code == 'E_PHONE_AUTOMATION_EXITED') {
        return r;
      }
      if (shellForbiddenReason != null) return r;
    } else if (shellForbiddenReason != null) {
      return CapabilityFailure(
        '无障碍服务不可用：$shellForbiddenReason。',
        isRetryable: true,
      );
    }
    if (shell == null) {
      return const CapabilityFailure(
        '无障碍操作失败，且手机 shell 不可用。',
        isRetryable: true,
      );
    }
    final command = shellCommand();
    final r = await runShell(command);
    if (r is CapabilityFailure) return r;
    return CapabilitySuccess(
      successText,
      metadata: const <String, dynamic>{'surface': 'device'},
    );
  }

  return [
    f.build(
      name: 'phone_ui',
      description:
          '操作手机真实界面。优先使用无障碍服务，失败时回落手机 shell。'
          '先 observe 再动作；tap 可按文字/contains/id/index/坐标，type 支持中文。'
          'launch_app 可按应用名或包名打开任意 App。看不到目标先 observe。'
          '遇到密码/验证码、支付、系统权限或代发消息界面会暂停；'
          '此时必须用 ask_user 请用户确认，不得绕过。',
      parameters: {
        'type': 'object',
        'properties': {
          'action': {
            'type': 'string',
            'enum': [
              'observe',
              'tap',
              'type',
              'swipe',
              'key',
              'back',
              'launch_app',
              'wait',
            ],
            'description':
                'observe 看；tap 点；type 输入；swipe 滑；key/back 按键；launch_app 启动应用；wait 等待。',
          },
          'text': {'type': 'string', 'description': 'tap 目标文字或 type 内容。'},
          'contains': {'type': 'string', 'description': 'tap 目标文字包含即可。'},
          'id': {'type': 'string', 'description': 'resource-id（可只给后半段）。'},
          'index': {'type': 'integer', 'description': 'observe 返回的节点序号。'},
          'target': {'type': 'string', 'description': 'launch_app 的应用名或包名。'},
          'x': {'type': 'integer', 'description': '起点 x。'},
          'y': {'type': 'integer', 'description': '起点 y。'},
          'x2': {'type': 'integer', 'description': '终点 x。'},
          'y2': {'type': 'integer', 'description': '终点 y。'},
          'ms': {'type': 'integer', 'description': '滑动或等待时长 ms。'},
          'key': {
            'type': 'string',
            'description': 'back/home/recents 或数字 keycode。',
          },
        },
        'required': ['action'],
      },
      isAvailable: () => shell != null || auto != null,
      unavailableReason: '当前环境既没有无障碍服务，也没有手机 shell。',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        try {
          switch (action) {
            case 'observe':
              final seen = await observeWithSurface();
              final body = renderUiDump(seen.dump);
              final capped = body.length <= kUiObserveMaxChars
                  ? body
                  : '${body.substring(0, kUiObserveMaxChars)}\n…（节点过多，已截断）';
              final risk = detectHighRiskUi(seen.dump);
              final warning = risk == null
                  ? ''
                  : (risk.kind == UiRiskKind.outboundMessage
                        ? '\n⚠️ ${risk.detail}。点击该入口的提交动作会被暂停'
                              '（本轮用户命令已明确要求发送时放行）；'
                              '清除残留、输入文本等其它动作不受影响。'
                        : '\n⚠️ ${risk.detail}。后续有副作用动作会暂停，需先询问用户。');
              return CapabilitySuccess(
                '执行面：${seen.surface}\n$capped$warning',
                metadata: <String, dynamic>{
                  ...?seen.metadata,
                  'surface': seen.surface,
                  'nodeCount': seen.dump.nodes.length,
                  if (risk != null) 'risk': risk.kind.name,
                },
              );

            case 'launch_app':
              final target = (args['target'] as String?)?.trim() ?? '';
              if (target.isEmpty) {
                return const CapabilityFailure('launch_app 需要 target。');
              }
              if (auto == null) {
                return const CapabilityFailure(
                  '当前环境没有无障碍服务，不能按应用名启动 App。',
                  isRetryable: true,
                );
              }
              final r = await auto.launchApp(target);
              if (r is CapabilitySuccess) {
                return CapabilitySuccess(
                  '${r.data}\n建议随后 action=observe 确认已进入目标 App。',
                  metadata: r.metadata,
                );
              }
              return r;

            case 'wait':
              final ms = (optionalInt(args, 'ms') ?? 500).clamp(50, 10000);
              await Future<void>.delayed(Duration(milliseconds: ms));
              return CapabilitySuccess('已等待 ${ms}ms。');

            case 'tap':
              final x = optionalInt(args, 'x');
              final y = optionalInt(args, 'y');
              final sel = UiSelector(
                text: args['text'] as String?,
                contains: args['contains'] as String?,
                id: args['id'] as String?,
                index: optionalInt(args, 'index'),
              );
              if ((x == null || y == null) && sel.isEmpty) {
                return const CapabilityFailure(
                  'tap 需要 text / contains / id / index 之一，或 x+y 坐标。',
                );
              }
              final seen = await observeWithSurface();
              final risk = detectHighRiskUi(seen.dump);
              final target = (x != null && y != null)
                  ? null
                  : resolveUiTarget(seen.dump, sel);
              final tapX = x ?? target!.centerX;
              final tapY = y ?? target!.centerY;
              // ★ 2026-11-23：只有点在发送入口**本身**才算提交动作；
              //   点输入框/别处不再被「发送可见」连坐。
              final deny = highRiskGate(
                risk,
                isSubmit: targetsRiskNode(
                  risk,
                  tapX: tapX,
                  tapY: tapY,
                  target: target,
                ),
              );
              if (deny != null) return CapabilityFailure(deny);
              return await runAutoThenShell(
                action: 'tap',
                args: <String, dynamic>{'x': tapX, 'y': tapY},
                shellCommand: () => tapCommand(tapX, tapY),
                successText: '已点击。建议随后 action=observe 复核界面。',
              );

            case 'type':
              final text = (args['text'] as String?) ?? '';
              if (text.isEmpty) {
                return const CapabilityFailure('type 需要 text。');
              }
              final seen = await observeWithSurface();
              // 输入文本不是提交：发送入口可见时也放行（否则残留清不掉、
              // 「你好」打不进 —— 2026-11-23 真机死锁）。
              final deny = highRiskGate(detectHighRiskUi(seen.dump),
                  isSubmit: false);
              if (deny != null) return CapabilityFailure(deny);
              final asciiOnly = _isAsciiVisible(text);
              return await runAutoThenShell(
                action: 'type',
                args: <String, dynamic>{'text': text},
                shellCommand: () => typeCommand(text),
                successText: '已输入文本。建议随后 action=observe 复核界面。',
                shellForbiddenReason: asciiOnly ? null : '中文输入必须使用无障碍服务',
              );

            case 'swipe':
              final x1 = optionalInt(args, 'x');
              final y1 = optionalInt(args, 'y');
              final x2 = optionalInt(args, 'x2');
              final y2 = optionalInt(args, 'y2');
              if (x1 == null || y1 == null || x2 == null || y2 == null) {
                return const CapabilityFailure('swipe 需要 x / y / x2 / y2。');
              }
              final seen = await observeWithSurface();
              final deny = highRiskGate(detectHighRiskUi(seen.dump),
                  isSubmit: false);
              if (deny != null) return CapabilityFailure(deny);
              final ms = optionalInt(args, 'ms') ?? 300;
              return await runAutoThenShell(
                action: 'swipe',
                args: <String, dynamic>{
                  'x': x1,
                  'y': y1,
                  'x2': x2,
                  'y2': y2,
                  'ms': ms,
                },
                shellCommand: () =>
                    swipeCommand(x1, y1, x2, y2, durationMs: ms),
                successText: '已滑动。建议随后 action=observe 复核界面。',
              );

            case 'key':
            case 'back':
              final key = action == 'back'
                  ? 'back'
                  : ((args['key'] as String?) ?? '');
              final navigationKey = isNavigationKey(key);
              if (!navigationKey) {
                final seen = await observeWithSurface();
                // 非导航按键（如 ENTER）在某些 App 里等于提交 ⇒ 按提交动作拦；
                // 用户命令已明确要求发送时放行。
                final deny = highRiskGate(detectHighRiskUi(seen.dump),
                    isSubmit: true);
                if (deny != null) return CapabilityFailure(deny);
              }
              return await runAutoThenShell(
                action: action == 'back' ? 'back' : 'key',
                args: <String, dynamic>{'key': key},
                shellCommand: () => keyCommand(key),
                successText: '已执行按键：$key。建议随后 action=observe 复核界面。',
              );

            default:
              return CapabilityFailure(
                '不支持的 action `$action`（可用：observe / tap / type / swipe / key / back / launch_app / wait）。',
              );
          }
        } on UiAutomationError catch (e) {
          return CapabilityFailure(e.message, isRetryable: true);
        }
      },
    ),
  ];
}

/// 判断文本是否仅包含可见 ASCII 字符（决定能否走 shell 输入）。
bool _isAsciiVisible(String text) {
  for (final r in text.runes) {
    if (r < 0x20 || r > 0x7e) return false;
  }
  return true;
}
