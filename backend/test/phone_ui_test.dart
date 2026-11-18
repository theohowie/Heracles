// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **手机界面操作测试（1.0 DEVICE-01）**
//
// 这一层钉的是「**点得准**」而不是「点了」：
// 解析要容错、定位要给出理由、找不到要列候选、不可点要说清、输入非 ASCII 要**拒绝**。
import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

import 'support/tool_result.dart';

const _xml = '''<?xml version='1.0' encoding='UTF-8'?>
<hierarchy rotation="0">
  <node index="0" text="" resource-id="" class="android.widget.FrameLayout" package="com.demo" content-desc="" checkable="false" checked="false" clickable="false" enabled="true" scrollable="false" bounds="[0,0][1080,2400]">
    <node index="1" text="登录" resource-id="com.demo:id/btn_login" class="android.widget.Button" package="com.demo" content-desc="" checkable="false" checked="false" clickable="true" enabled="true" scrollable="false" bounds="[100,200][500,300]" />
    <node index="2" text="用户名" resource-id="com.demo:id/et_user" class="android.widget.EditText" package="com.demo" content-desc="请输入用户名" checkable="false" checked="false" clickable="true" enabled="true" scrollable="false" bounds="[100,400][900,480]" />
    <node index="3" text="A &amp; B" resource-id="com.demo:id/label" class="android.widget.TextView" package="com.demo" content-desc="" checkable="false" checked="false" clickable="false" enabled="true" scrollable="false" bounds="[100,600][900,660]" />
  </node>
</hierarchy>''';

class _FakeShell implements ShellCapability {
  _FakeShell({this.dumpXml = ''});
  final String dumpXml;
  final List<String> commands = <String>[];

  @override
  Future<CapabilityResult> run(String command,
      {Duration timeout = const Duration(minutes: 5),
      void Function(String chunk)? onOutput}) async {
    commands.add(command);
    if (command.contains('uiautomator dump')) return CapabilitySuccess(dumpXml);
    return const CapabilitySuccess('ok');
  }
}

void main() {
  group('parseUiDump', () {
    test('① 解析属性/边界/转义；clickable 与 scrollable 分开记', () {
      final d = parseUiDump(_xml);
      expect(d.nodes, hasLength(4));
      final btn = d.nodes.firstWhere((n) => n.id.endsWith('btn_login'));
      expect(btn.text, '登录');
      expect(btn.clickable, isTrue);
      expect(btn.centerX, 300);
      expect(btn.centerY, 250);
      expect(btn.visible, isTrue);

      final label = d.nodes.firstWhere((n) => n.id.endsWith('label'));
      expect(label.text, 'A & B', reason: 'XML 实体必须还原成字符');
      expect(label.clickable, isFalse);
      expect(d.clickable.length, 2, reason: '只有按钮与输入框可点');
    });

    test('② 没有节点 ⇒ 明确报错（不是返回空表）', () {
      expect(() => parseUiDump('<hierarchy></hierarchy>'),
          throwsA(isA<UiAutomationError>()));
    });
  });

  group('resolveUiTarget', () {
    final d = parseUiDump(_xml);

    test('③ 精确文字 / 包含 / id 后半段 / index 都能命中', () {
      expect(resolveUiTarget(d, const UiSelector(text: '登录')).id,
          endsWith('btn_login'));
      expect(resolveUiTarget(d, const UiSelector(contains: '用户')).id,
          endsWith('et_user'));
      expect(resolveUiTarget(d, const UiSelector(id: 'btn_login')).text, '登录');
      expect(resolveUiTarget(d, const UiSelector(index: 2)).id,
          endsWith('et_user'));
    });

    test('④ 找不到 ⇒ 报错并列出可见文字（让模型换目标，而不是瞎点）', () {
      try {
        resolveUiTarget(d, const UiSelector(text: '不存在的按钮'));
        fail('应当抛错');
      } on UiAutomationError catch (e) {
        expect(e.message, contains('找不到'));
        expect(e.message, contains('登录'), reason: '候选里要有界面上真实存在的文字');
        expect(e.message, contains('observe'));
      }
    });

    test('⑤ 命中但不可点 ⇒ 说清原因与区域（不硬点）', () {
      try {
        resolveUiTarget(d, const UiSelector(text: 'A & B'));
        fail('应当抛错');
      } on UiAutomationError catch (e) {
        expect(e.message, contains('不可点击'));
        expect(e.message, contains('600'));
      }
    });
  });

  group('命令生成', () {
    test('⑥ tap / swipe / key 的形态', () {
      expect(tapCommand(300, 250), 'input tap 300 250');
      expect(swipeCommand(1, 2, 3, 4), 'input swipe 1 2 3 4 300');
      expect(swipeCommand(1, 2, 3, 4, durationMs: 800),
          'input swipe 1 2 3 4 800');
      expect(keyCommand('back'), 'input keyevent 4');
      expect(keyCommand('HOME'), 'input keyevent 3');
      expect(keyCommand('66'), 'input keyevent 66');
    });

    test('⑦ 未知按键 ⇒ 报错并列出可用名', () {
      try {
        keyCommand('teleport');
        fail('应当抛错');
      } on UiAutomationError catch (e) {
        expect(e.message, contains('back'));
        expect(e.message, contains('keycode'));
      }
    });

    test('⑧ type：ASCII 能生成（单引号按 POSIX 转义）；非 ASCII 明确拒绝', () {
      expect(typeCommand('hello world'), "input text 'hello world'");
      expect(typeCommand("it's"), "input text 'it'\\''s'");
      expect(() => typeCommand('中文'), throwsA(isA<UiAutomationError>()));
      expect(() => typeCommand('😀'), throwsA(isA<UiAutomationError>()));
    });
  });

  group('phone_ui 工具', () {
    Capabilities capsWith(ShellCapability sh) => Capabilities(shell: sh);
    Tool toolOf(ShellCapability sh) => buildPhoneTools(
          ToolFactory(capsWith(sh)),
          capsWith(sh),
        ).single;

    test('⑨ observe：给出可点控件与坐标', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final r = await toolOf(sh).executable!(<String, dynamic>{'action': 'observe'});
      final text = textOf(r);
      // ★ 2026-11-18（真机反馈）：phone_ui 不是 shell 工具，但执行面确实是**手机**；
      //   不写 metadata ⇒ 历史工具卡显示 surface=unknown。这里钉死 'device'。
      expect((r as AgentToolResult).metadata?['surface'], 'device',
          reason: 'phone_ui 必须把执行面标成 device（否则 UI 卡片显示未知）');
      expect(text, contains('可点 2 个'));
      expect(text, contains('登录'));
      expect(text, contains('@(300,250)'));
    });

    test('⑩ tap 按文字：先 dump 再点中心点（不是瞎点坐标）', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final r = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'tap',
        'text': '登录',
      });
      expect(textOf(r), contains('已点击'));
      expect(sh.commands, hasLength(2));
      expect(sh.commands.first, contains('uiautomator dump'));
      expect(sh.commands.last, 'input tap 300 250');
    });

    test('⑪ tap 给坐标：只跑一条命令（不再 dump）', () async {
      final sh = _FakeShell(dumpXml: _xml);
      await toolOf(sh).executable!(<String, dynamic>{
        'action': 'tap',
        'x': 10,
        'y': 20,
      });
      expect(sh.commands, ['input tap 10 20']);
    });

    test('⑫ tap 缺条件 ⇒ 明确失败，且一条命令都不跑', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final r = await toolOf(sh).executable!(<String, dynamic>{'action': 'tap'});
      expect(textOf(r), contains('需要'));
      expect(sh.commands, isEmpty);
    });

    test('⑬ type 中文 ⇒ 明确失败，一条命令都不跑（不静默丢字）', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final r = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'type',
        'text': '你好',
      });
      expect(textOf(r), contains('ASCII'));
      expect(sh.commands, isEmpty);
    });

    test('⑭ dump 返回空/非 XML ⇒ 明确报错并带原始片段', () async {
      final sh = _FakeShell(dumpXml: 'ERROR: could not get idle state.');
      final r = await toolOf(sh).executable!(<String, dynamic>{'action': 'observe'});
      expect(textOf(r), contains('没返回 XML'));
      expect(textOf(r), contains('could not get idle state'));
    });

    test('⑮ 没有手机 shell ⇒ 工具在清单里但一调就失败并说清原因', () async {
      final caps = const Capabilities();
      final tool = buildPhoneTools(ToolFactory(caps), caps).single;
      final r = await tool.executable!(<String, dynamic>{'action': 'observe'});
      expect(textOf(r), contains('手机 shell'));
    });

    test('⑯ 已装配进 Agent（防漏接）', () {
      final agent = HeraclesAgent(
        config: const BackendConfig(
          apiKey: 'k',
          modelName: 'm',
          baseUrl: 'http://127.0.0.1:1',
        ),
        capabilities: const Capabilities(),
      );
      expect([for (final t in agent.toolsForTest()) t.name], contains('phone_ui'));
    });
  });
}