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

class _FakeAuto implements PhoneAutomationCapability {
  _FakeAuto({this.observeResult, this.actResult});

  final CapabilityResult? observeResult;
  final CapabilityResult? actResult;
  final List<String> launches = <String>[];
  final List<({String action, Map<String, dynamic> args})> acts =
      <({String action, Map<String, dynamic> args})>[];
  int observeCount = 0;

  @override
  Future<CapabilityResult> status() async => const CapabilitySuccess('ok');

  @override
  Future<CapabilityResult> observe() async {
    observeCount++;
    return observeResult ??
        CapabilitySuccess(
          _xml,
          metadata: const <String, dynamic>{'surface': 'accessibility'},
        );
  }

  @override
  Future<CapabilityResult> act(String action, Map<String, dynamic> args) async {
    acts.add((action: action, args: Map<String, dynamic>.of(args)));
    return actResult ?? CapabilitySuccess('无障碍已执行 $action');
  }

  @override
  Future<CapabilityResult> launchApp(String target) async {
    launches.add(target);
    return const CapabilitySuccess(
      '已启动 学习通（com.chaoxing.mobile）。',
      metadata: <String, dynamic>{
        'surface': 'accessibility',
        'package': 'com.chaoxing.mobile',
      },
    );
  }
}

class _FakeShell implements ShellCapability {
  _FakeShell({this.dumpXml = ''});
  final String dumpXml;
  final List<String> commands = <String>[];

  @override
  Future<CapabilityResult> run(
    String command, {
    Duration timeout = const Duration(minutes: 5),
    void Function(String chunk)? onOutput,
  }) async {
    commands.add(command);
    if (command.contains('uiautomator dump')) return CapabilitySuccess(dumpXml);
    return const CapabilitySuccess('ok');
  }
}

const _paymentXml = '''<?xml version='1.0' encoding='UTF-8'?>
<hierarchy rotation="0">
  <node index="0" text="确认支付" resource-id="com.demo:id/pay" class="android.widget.Button" package="com.demo" content-desc="" clickable="true" enabled="true" scrollable="false" bounds="[100,200][900,300]" />
  <node index="1" text="订单金额 ¥ 99" resource-id="com.demo:id/amount" class="android.widget.TextView" package="com.demo" content-desc="" clickable="false" enabled="true" scrollable="false" bounds="[100,350][900,410]" />
</hierarchy>''';

const _passwordXml = '''<?xml version='1.0' encoding='UTF-8'?>
<hierarchy rotation="0">
  <node index="0" text="" resource-id="com.demo:id/password" class="android.widget.EditText" package="com.demo" content-desc="登录密码" clickable="true" enabled="true" scrollable="false" editable="true" password="true" focused="true" bounds="[100,300][900,380]" />
  <node index="1" text="登录" resource-id="com.demo:id/login" class="android.widget.Button" package="com.demo" content-desc="" clickable="true" enabled="true" scrollable="false" bounds="[100,450][900,530]" />
</hierarchy>''';

/// 聊天页（仿 QQ）：输入框有草稿时「发送」按钮常驻 —— 2026-11-23 真机死锁现场。
const _chatXml = '''<?xml version='1.0' encoding='UTF-8'?>
<hierarchy rotation="0">
  <node index="0" text="后来_你" resource-id="com.demo:id/title" class="android.widget.TextView" package="com.demo" content-desc="" clickable="false" enabled="true" scrollable="false" bounds="[100,50][400,150]" />
  <node index="1" text="" resource-id="com.demo:id/et_input" class="android.widget.EditText" package="com.demo" content-desc="输入" clickable="true" enabled="true" scrollable="false" editable="true" bounds="[150,2218][700,2331]" />
  <node index="2" text="发送" resource-id="com.demo:id/btn_send" class="android.widget.Button" package="com.demo" content-desc="" clickable="true" enabled="true" scrollable="false" bounds="[843,2218][1037,2331]" />
</hierarchy>''';

void main() {
  // ★ 2026-11-26（用户反馈「开了始终不询问，发评论还是问我确定发送」）：
  //   `outboundSendAuthorized` 是"要不要多问一次"的唯一判定，必须两个来源都成立：
  //   · 命令里明确要发送（2026-11-23「命令即授权」）；
  //   · 宿主已豁免询问（始终免确认 / 本轮允许）。
  group('发送授权（outboundSendAuthorized）', () {
    test('命令含"发送" ⇒ 授权', () {
      expect(
        outboundSendAuthorized(userRequest: '给后来_你发消息说你好', approvalsWaived: false),
        isTrue,
      );
    });

    test('命令没提发送，但已豁免询问 ⇒ 授权（否则「始终免确认」等于没生效）', () {
      expect(
        outboundSendAuthorized(userRequest: '去抖音这个视频下面评论一下', approvalsWaived: true),
        isTrue,
      );
    });

    test('既没命令意图也没豁免 ⇒ 不授权（仍按硬规则拦提交）', () {
      expect(
        outboundSendAuthorized(userRequest: '看看这个页面', approvalsWaived: false),
        isFalse,
      );
    });
  });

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
      expect(
        () => parseUiDump('<hierarchy></hierarchy>'),
        throwsA(isA<UiAutomationError>()),
      );
    });

    test('②b 密码/支付识别为高风险，普通提交不误报', () {
      final password = detectHighRiskUi(parseUiDump(_passwordXml));
      expect(password?.kind, UiRiskKind.credentials);
      expect(
        password?.detail,
        isNot(contains('登录密码')),
        reason: '风险摘要不得复述屏幕上的敏感原文',
      );

      final payment = detectHighRiskUi(parseUiDump(_paymentXml));
      expect(payment?.kind, UiRiskKind.payment);

      final normal = parseUiDump(_xml.replaceAll('登录', '提交'));
      expect(
        detectHighRiskUi(normal),
        isNull,
        reason: '用户明确允许普通作业的最终提交，不能把“提交”一律拦下',
      );
    });
  });

  group('resolveUiTarget', () {
    final d = parseUiDump(_xml);

    test('③ 精确文字 / 包含 / id 后半段 / index 都能命中', () {
      expect(
        resolveUiTarget(d, const UiSelector(text: '登录')).id,
        endsWith('btn_login'),
      );
      expect(
        resolveUiTarget(d, const UiSelector(contains: '用户')).id,
        endsWith('et_user'),
      );
      expect(resolveUiTarget(d, const UiSelector(id: 'btn_login')).text, '登录');
      expect(
        resolveUiTarget(d, const UiSelector(index: 2)).id,
        endsWith('et_user'),
      );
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
      expect(
        swipeCommand(1, 2, 3, 4, durationMs: 800),
        'input swipe 1 2 3 4 800',
      );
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
    Capabilities capsWith(
      ShellCapability sh, {
      PhoneAutomationCapability? auto,
    }) => Capabilities(shell: sh, phoneAutomation: auto);
    Tool toolOf(
      ShellCapability sh, {
      PhoneAutomationCapability? auto,
      bool authorized = false,
    }) {
      final caps = capsWith(sh, auto: auto);
      return buildPhoneTools(
        ToolFactory(caps),
        caps,
        isOutboundSendAuthorized: authorized ? () => true : null,
      ).single;
    }

    test('⑨ observe：给出可点控件与坐标', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final r = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'observe',
      });
      final text = textOf(r);
      // ★ 2026-11-18（真机反馈）：phone_ui 不是 shell 工具，但执行面确实是**手机**；
      //   不写 metadata ⇒ 历史工具卡显示 surface=unknown。这里钉死 'device'。
      expect(
        (r as AgentToolResult).metadata?['surface'],
        'device',
        reason: 'phone_ui 必须把执行面标成 device（否则 UI 卡片显示未知）',
      );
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

    test('⑪ tap 给坐标：先观察再点，避免盲点高风险界面', () async {
      final sh = _FakeShell(dumpXml: _xml);
      await toolOf(sh).executable!(<String, dynamic>{
        'action': 'tap',
        'x': 10,
        'y': 20,
      });
      expect(sh.commands, [observeCommand(), 'input tap 10 20']);
    });

    test('⑫ tap 缺条件 ⇒ 明确失败，且一条命令都不跑', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final r = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'tap',
      });
      expect(textOf(r), contains('需要'));
      expect(sh.commands, isEmpty);
    });

    test('⑬ type 中文无无障碍 ⇒ 先观察，再明确拒绝 shell 丢字', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final r = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'type',
        'text': '你好',
      });
      expect(textOf(r), contains('中文输入必须使用无障碍服务'));
      expect(sh.commands, [
        observeCommand(),
      ], reason: '只允许观察，绝不能执行 input text 把中文静默丢掉');
    });

    test('⑭ dump 返回空/非 XML ⇒ 明确报错并带原始片段', () async {
      final sh = _FakeShell(dumpXml: 'ERROR: could not get idle state.');
      final r = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'observe',
      });
      expect(textOf(r), contains('没返回 XML'));
      expect(textOf(r), contains('could not get idle state'));
    });

    test('⑮ 没有手机 shell ⇒ 工具在清单里但一调就失败并说清原因', () async {
      final caps = const Capabilities();
      final tool = buildPhoneTools(ToolFactory(caps), caps).single;
      final r = await tool.executable!(<String, dynamic>{'action': 'observe'});
      expect(textOf(r), contains('手机 shell'));
    });

    test('⑰ 无障碍 observe 优先，且不清空 metadata', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto();
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'observe',
      });
      expect(textOf(r), contains('执行面：accessibility'));
      expect((r as AgentToolResult).metadata?['surface'], 'accessibility');
      expect(auto.observeCount, 1);
      expect(sh.commands, isEmpty, reason: '无障碍成功时不该再跑 uiautomator shell');
    });

    test('⑰b 无障碍只露空壳节点 ⇒ 回落到完整 shell dump', () async {
      const shellOnlyXml = '''<?xml version='1.0' encoding='UTF-8'?>
<hierarchy rotation="0">
  <node index="0" text="" resource-id="" class="android.widget.FrameLayout" package="com.demo" content-desc="" clickable="false" enabled="true" scrollable="false" bounds="[0,0][1080,2400]" />
</hierarchy>''';
      const shellNodeXml = '''<?xml version='1.0' encoding='UTF-8'?>
<hierarchy rotation="0">
  <node index="0" text="登录" resource-id="com.demo:id/login" class="android.widget.Button" package="com.demo" content-desc="" clickable="true" enabled="true" scrollable="false" bounds="[200,200][400,300]" />
</hierarchy>''';
      final sh = _FakeShell(dumpXml: shellNodeXml);
      final auto = _FakeAuto(
        observeResult: const CapabilitySuccess(
          shellOnlyXml,
          metadata: <String, dynamic>{'surface': 'accessibility'},
        ),
      );
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'observe',
      });
      expect(textOf(r), contains('执行面：device'));
      expect(textOf(r), contains('登录'));
      expect((r as AgentToolResult).metadata?['surface'], 'device');
      expect(auto.observeCount, 1);
      expect(sh.commands, [observeCommand()]);
    });

    test('⑱ tap 语义定位：无障碍按真实中心点只点一次', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto();
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'tap',
        'text': '登录',
      });
      expect(textOf(r), contains('无障碍已执行 tap'));
      expect(auto.acts, hasLength(1));
      expect(auto.acts.single.args, {'x': 300, 'y': 250});
      expect(sh.commands, isEmpty);
    });

    test('⑲ 无障碍 tap 失败：shell 只点解析出的坐标，绝不误点 (0,0)', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto(actResult: const CapabilityFailure('无障碍手势被系统拒绝'));
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'tap',
        'text': '登录',
      });
      expect(textOf(r), contains('已点击'));
      expect(auto.acts, hasLength(1));
      expect(auto.acts.single.args, {'x': 300, 'y': 250});
      expect(sh.commands, ['input tap 300 250']);
      expect(sh.commands, isNot(contains('input tap 0 0')));
    });

    test('⑳ 中文 type 走 ACTION_SET_TEXT，不提前生成 shell 命令', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto();
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'type',
        'text': '你好，Heracles',
      });
      expect(textOf(r), contains('无障碍已执行 type'));
      expect(auto.acts.single.action, 'type');
      expect(auto.acts.single.args['text'], '你好，Heracles');
      expect(sh.commands, isEmpty);
    });

    test('㉑ launch_app 按名称交给无障碍，不回落 shell', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto();
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'launch_app',
        'target': '学习通',
      });
      expect(auto.launches, ['学习通']);
      expect(textOf(r), contains('com.chaoxing.mobile'));
      expect(textOf(r), contains('observe'));
      expect(sh.commands, isEmpty);
    });

    test('㉒ 支付界面在点击前暂停：不调用无障碍动作，也不回落 shell', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto(
        observeResult: CapabilitySuccess(
          _paymentXml,
          metadata: const <String, dynamic>{'surface': 'accessibility'},
        ),
      );
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'tap',
        'text': '确认支付',
      });
      expect(textOf(r), contains('高风险界面已暂停'));
      expect(textOf(r), contains('ask_user'));
      expect(auto.acts, isEmpty);
      expect(sh.commands, isEmpty);
    });

    test('㉓ 密码框在输入前暂停，工具结果不复述敏感文字', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto(
        observeResult: CapabilitySuccess(
          _passwordXml,
          metadata: const <String, dynamic>{'surface': 'accessibility'},
        ),
      );
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'type',
        'text': 'secret-value',
      });
      final out = textOf(r);
      expect(out, contains('高风险界面已暂停'));
      expect(out, contains('密码'));
      expect(out, isNot(contains('secret-value')));
      expect(out, isNot(contains('登录密码')));
      expect(auto.acts, isEmpty);
      expect(sh.commands, isEmpty);
    });

    // ★ 2026-11-23「命令即授权」+ 门禁收窄（真机死锁修复）：
    //   QQ 一有草稿「发送」按钮常驻，旧逻辑连"清残留重打"都拒绝。
    test('㉓b 聊天页识别 outboundMessage 并带命中节点 bounds', () {
      final risk = detectHighRiskUi(parseUiDump(_chatXml));
      expect(risk?.kind, UiRiskKind.outboundMessage);
      expect(risk?.node, isNotNull);
      expect(risk?.node?.label, '发送');
      expect(risk?.node?.left, 843);
      expect(risk?.node?.top, 2218);
    });

    test('㉓c 发送可见：tap「发送」未授权 ⇒ 拦；授权（命令即授权）⇒ 执行', () async {
      final sh = _FakeShell(dumpXml: _chatXml);
      final refused = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'tap',
        'text': '发送',
      });
      expect(textOf(refused), contains('高风险界面已暂停'));

      final allowed = await toolOf(sh, authorized: true).executable!(
        <String, dynamic>{'action': 'tap', 'text': '发送'},
      );
      expect(textOf(allowed), contains('已点击'));
    });

    test('㉓d 发送可见：坐标点进发送按钮 bounds 同样算提交（拦/放行同口径）', () async {
      final sh = _FakeShell(dumpXml: _chatXml);
      final refused = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'tap',
        'x': 940,
        'y': 2274,
      });
      expect(textOf(refused), contains('高风险界面已暂停'));

      final allowed = await toolOf(sh, authorized: true).executable!(
        <String, dynamic>{'action': 'tap', 'x': 940, 'y': 2274},
      );
      expect(textOf(allowed), contains('已点击'));
    });

    test('㉓e 死锁修复：发送可见时 清残留/输入/点输入框 一律放行', () async {
      final sh = _FakeShell(dumpXml: _chatXml);
      final auto = _FakeAuto(
        observeResult: CapabilitySuccess(
          _chatXml,
          metadata: const <String, dynamic>{'surface': 'accessibility'},
        ),
      );
      final type = await toolOf(sh, auto: auto).executable!(
        <String, dynamic>{'action': 'type', 'text': '你好'},
      );
      expect(textOf(type), contains('无障碍已执行 type'));
      expect(auto.acts.single.args['text'], '你好');

      final tapInput = await toolOf(sh, auto: auto).executable!(
        <String, dynamic>{'action': 'tap', 'text': '输入'},
      );
      // 无障碍路径的成功文案来自能力层（"无障碍已执行 tap"），不是 shell 的"已点击"。
      expect(textOf(tapInput), contains('无障碍已执行 tap'));
      expect(auto.acts, hasLength(2));
    });

    test('㉓f 非导航按键（ENTER）在发送可见时仍按提交拦；授权后放行', () async {
      final sh = _FakeShell(dumpXml: _chatXml);
      final refused = await toolOf(sh).executable!(<String, dynamic>{
        'action': 'key',
        'key': '66',
      });
      expect(textOf(refused), contains('高风险界面已暂停'));

      final allowed = await toolOf(sh, authorized: true).executable!(
        <String, dynamic>{'action': 'key', 'key': '66'},
      );
      expect(textOf(allowed), contains('已执行按键'));
    });

    test('㉔ 用户退出自动操控后绝不回落 shell 继续点击', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto(
        actResult: const CapabilityFailure(
          '用户已退出自动操控，当前动作没有执行。',
          code: 'E_PHONE_AUTOMATION_EXITED',
        ),
      );
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'tap',
        'text': '登录',
      });
      expect(textOf(r), contains('已退出自动操控'));
      expect(auto.acts, hasLength(1));
      expect(
        sh.commands,
        isEmpty,
        reason: '无障碍观察已成功；退出后既不能回落 shell 观察，也不能 input tap',
      );
      expect(sh.commands.any((c) => c.startsWith('input ')), isFalse);
    });

    test('㉕ 退出状态下的观察也绝不回落 shell', () async {
      final sh = _FakeShell(dumpXml: _xml);
      final auto = _FakeAuto(
        observeResult: const CapabilityFailure(
          '用户已退出自动操控，当前动作没有执行。',
          code: 'E_PHONE_AUTOMATION_EXITED',
        ),
      );
      final r = await toolOf(sh, auto: auto).executable!(<String, dynamic>{
        'action': 'observe',
      });
      expect(textOf(r), contains('本轮必须停止'));
      expect(sh.commands, isEmpty);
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
      expect([
        for (final t in agent.toolsForTest()) t.name,
      ], contains('phone_ui'));
    });
  });
}
