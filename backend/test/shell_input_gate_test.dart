// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **shell `input` 命令门禁测试（GATE-SEC-02 补洞，2026-11-23）**。
//
// 真机实证（账本 s1795414978372）：agent 被 phone_ui 门禁拦住后，用
// `run_shell_command` 裸 `input tap 940 1406`（发送按钮坐标）绕过门禁完成了发送。
// 这里钉死：shell 的界面注入命令与 phone_ui **同一套**高风险语义 ——
// 绕道 shell 不得比走 phone_ui 更宽松。
import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

import 'support/tool_result.dart';

/// 聊天页（仿 QQ）：「发送」按钮 bounds=[843,2218][1037,2331]。
const _chatXml = '''<?xml version='1.0' encoding='UTF-8'?>
<hierarchy rotation="0">
  <node index="0" text="后来_你" resource-id="com.demo:id/title" class="android.widget.TextView" package="com.demo" content-desc="" clickable="false" enabled="true" scrollable="false" bounds="[100,50][400,150]" />
  <node index="1" text="" resource-id="com.demo:id/et_input" class="android.widget.EditText" package="com.demo" content-desc="输入" clickable="true" enabled="true" scrollable="false" editable="true" bounds="[150,2218][700,2331]" />
  <node index="2" text="发送" resource-id="com.demo:id/btn_send" class="android.widget.Button" package="com.demo" content-desc="" clickable="true" enabled="true" scrollable="false" bounds="[843,2218][1037,2331]" />
</hierarchy>''';

const _paymentXml = '''<?xml version='1.0' encoding='UTF-8'?>
<hierarchy rotation="0">
  <node index="0" text="确认支付" resource-id="com.demo:id/pay" class="android.widget.Button" package="com.demo" content-desc="" clickable="true" enabled="true" scrollable="false" bounds="[100,200][900,300]" />
</hierarchy>''';

class _FakeShell implements ShellCapability {
  _FakeShell({this.dumpXml = ''});

  /// `uiautomator dump` 返回的 XML；空串 = dump 失败（没有 hierarchy）。
  final String dumpXml;
  final List<String> ran = <String>[];

  @override
  Future<CapabilityResult> run(
    String command, {
    Duration timeout = const Duration(minutes: 5),
    void Function(String chunk)? onOutput,
  }) async {
    ran.add(command);
    if (command.contains('uiautomator dump')) {
      return CapabilitySuccess(dumpXml.isEmpty ? '' : 'something\n$dumpXml');
    }
    return CapabilitySuccess(
      'ok($command)',
      metadata: <String, dynamic>{'exitCode': 0},
    );
  }
}

void main() {
  Tool shellTool({_FakeShell? shell, bool authorized = false}) {
    final sh = shell ?? _FakeShell(dumpXml: _chatXml);
    final caps = Capabilities(shell: sh);
    return buildShellTools(
      ToolFactory(caps),
      caps,
      isOutboundSendAuthorized: authorized ? () => true : null,
    ).firstWhere((t) => t.name == 'run_shell_command');
  }

  test('① 无界面注入片段的命令：不观察、直接执行（零开销）', () async {
    final sh = _FakeShell(dumpXml: _chatXml);
    final r = await shellTool(shell: sh).executable!({'command': 'ls -la'});
    expect(textOf(r), contains('ok(ls -la)'));
    expect(sh.ran, ['ls -la'], reason: '不得为普通命令多跑一次 uiautomator dump');
  });

  test('② 复现真机绕道：input tap 发送按钮坐标 ⇒ 未授权拦下，命令不执行', () async {
    final sh = _FakeShell(dumpXml: _chatXml);
    final r = await shellTool(shell: sh).executable!({
      'command': 'input tap 940 2274',
    });
    expect(textOf(r), contains('高风险界面已暂停'));
    expect(
      sh.ran.any((c) => c.startsWith('input ')),
      isFalse,
      reason: '★ 门禁拒绝后绝不能真的把 input tap 发给手机',
    );
  });

  test('③ 命令即授权：同一 tap 在授权轮放行', () async {
    final sh = _FakeShell(dumpXml: _chatXml);
    final r = await shellTool(shell: sh, authorized: true).executable!({
      'command': 'input tap 940 2274',
    });
    expect(textOf(r), contains('ok(input tap 940 2274)'));
  });

  test('④ 点输入框（发送可见但非提交）⇒ 放行', () async {
    final sh = _FakeShell(dumpXml: _chatXml);
    final r = await shellTool(shell: sh).executable!({
      'command': 'input tap 400 2274',
    });
    expect(textOf(r), contains('ok(input tap 400 2274)'));
  });

  test('⑤ input text / swipe 不是提交 ⇒ 放行', () async {
    final sh = _FakeShell(dumpXml: _chatXml);
    final r1 = await shellTool(shell: sh).executable!({
      'command': "input text 'nihao'",
    });
    expect(textOf(r1), contains('ok('));
    final r2 = await shellTool(shell: sh).executable!({
      'command': 'input swipe 540 1800 540 600 300',
    });
    expect(textOf(r2), contains('ok('));
  });

  test('⑥ 非导航键（ENTER=66）按提交拦；导航键（back=4）放行', () async {
    final sh = _FakeShell(dumpXml: _chatXml);
    final refused = await shellTool(shell: sh).executable!({
      'command': 'input keyevent 66',
    });
    expect(textOf(refused), contains('高风险界面已暂停'));

    final allowed = await shellTool(shell: sh).executable!({
      'command': 'input keyevent 4',
    });
    expect(textOf(allowed), contains('ok('));
  });

  test('⑦ 复合命令里的注入片段也逃不掉（ls && input tap 发送）', () async {
    final sh = _FakeShell(dumpXml: _chatXml);
    final r = await shellTool(shell: sh).executable!({
      'command': 'ls && input tap 940 2274',
    });
    expect(textOf(r), contains('高风险界面已暂停'));
    expect(sh.ran.any((c) => c.startsWith('input ')), isFalse);
  });

  test('⑧ 支付界面可见 ⇒ 任何 input 都硬暂停（与 phone_ui 同口径）', () async {
    final sh = _FakeShell(dumpXml: _paymentXml);
    final r = await shellTool(shell: sh).executable!({
      'command': 'input tap 500 250',
    });
    expect(textOf(r), contains('高风险界面已暂停'));
  });

  test('⑨ 观察失败 ⇒ fail-closed：不能盲注', () async {
    final sh = _FakeShell(dumpXml: ''); // dump 不返回 XML
    final r = await shellTool(shell: sh).executable!({
      'command': 'input tap 100 100',
    });
    expect(textOf(r), contains('无法读取当前手机界面'));
    expect(sh.ran.any((c) => c.startsWith('input ')), isFalse);
  });

  test('⑩ sendevent 视为提交动作：未授权拦下', () async {
    final sh = _FakeShell(dumpXml: _chatXml);
    final r = await shellTool(shell: sh).executable!({
      'command': 'sendevent /dev/input/event5 3 57 0',
    });
    expect(textOf(r), contains('高风险界面已暂停'));
  });
}
