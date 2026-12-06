// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **只发附件（没有文字）也必须能开跑**（2026-12-04 用户报「没有文字就发不出去」）。
//
// 回归点：`ChatScreen._runAgent` 旧实现是
// `if (parsed.freeText.isEmpty) return;` —— 输入条允许"只发附件"，消息气泡
// 也建好了，但到这里被静默吞掉，用户看到的就是"点了发送没反应"。
//
// 本用例走真实 UI：`+ → 文件`（mock 选择器）→ 点箭头发送 → 假执行器必须收到
// 一次 run（request 为空、attachments 1 个）。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/models/attachment.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/screens/chat_screen.dart';
import 'package:heracles/services/agent_bridge.dart'
    show AgentBridge, AgentEvent, AgentRunResult;
import 'package:heracles/services/local_agent.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/cupertino_kit.dart' show AppIcons;
import 'package:heracles/widgets/input_bar.dart' show InputBar;

import 'support/secure_storage_mock.dart';

class _RecordingExecutor extends LocalAgentExecutor {
  _RecordingExecutor({
    required super.workspacePath,
    required super.settings,
    required super.sessionStore,
    super.askGate,
    required this.onRun,
  });

  final void Function(String request, List<HAttachment> attachments) onRun;

  @override
  Future<LocalRunHandle> run({
    required String request,
    String? sessionId,
    List<HAttachment> attachments = const [],
    String attachmentBlock = '',
  }) async {
    onRun(request, attachments);
    final controller = StreamController<AgentEvent>.broadcast();
    final done = Completer<AgentRunResult>();
    scheduleMicrotask(() {
      if (!controller.isClosed) unawaited(controller.close());
      if (!done.isCompleted) {
        done.complete(const AgentRunResult(
          stopReason: '完成',
          finalText: 'ok',
          sessionId: 'sess-a',
          totalCachedTokens: 0,
          totalPromptTokens: 0,
          totalOutputTokens: 0,
          turns: [],
        ));
      }
    });
    return LocalRunHandle(
      events: controller.stream,
      result: done.future,
      cancel: () async => true,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(installSecureStorageMock);
  tearDown(removeSecureStorageMock);

  const commandChannel = MethodChannel('heracles/command');
  const deviceChannel = MethodChannel('heracles/device');

  const workspaceMap = <String, dynamic>{
    'path': '/storage/emulated/0/proj',
    'name': 'proj',
    'treeUri': '',
    'writable': true,
  };

  Widget wrap(SettingsController c) => MaterialApp(
        theme: buildHeraclesTheme(),
        builder: (context, inner) => HueScope(
          hue: Hue.darkHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: ChatScreen(settings: c),
      );

  testWidgets('只有附件、没有文字 ⇒ 点发送必须真的开跑', (tester) async {
    // 手机尺寸（默认 800×600 会把底部附件菜单排到屏幕外，tap 打不中 ——
    // 那是测试视口的假失败，不是产品行为）。
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var runCalls = 0;
    String? lastRequest;
    List<HAttachment> lastAttachments = const [];

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(commandChannel, (call) async {
      switch (call.method) {
        case 'listWorkspaces':
          return <Map<String, dynamic>>[workspaceMap];
        case 'pickFiles':
          return <Map<String, dynamic>>[
            <String, dynamic>{
              'path': '/storage/emulated/0/proj/a.txt',
              'name': 'a.txt',
              'size': 5,
            },
          ];
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(deviceChannel, (call) async {
      switch (call.method) {
        case 'fs.stat':
          return <String, dynamic>{'ok': true, 'exists': false};
        case 'fs.readText':
          final path = (call.arguments as Map)['path'] as String? ?? '';
          return <String, dynamic>{
            'ok': true,
            'text': path.endsWith('sessions.json') ? '[]' : '',
            'truncated': false,
          };
        case 'fs.readTailLines':
          return <String, dynamic>{'ok': true, 'lines': <String>[]};
        case 'fs.appendText':
        case 'fs.writeText':
        case 'fs.mkdir':
        case 'fs.delete':
          return <String, dynamic>{'ok': true};
        default:
          return <String, dynamic>{
            'ok': false,
            'error': '测试 mock：未知方法 ${call.method}',
          };
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(commandChannel, null);
      messenger.setMockMethodCallHandler(deviceChannel, null);
      AgentBridge.executorFactoryForTest = null;
    });

    AgentBridge.executorFactoryForTest =
        ({required workspacePath, required settings, required sessionStore, askGate}) {
      return _RecordingExecutor(
        workspacePath: workspacePath,
        settings: settings,
        sessionStore: sessionStore,
        askGate: askGate,
        onRun: (request, attachments) {
          runCalls++;
          lastRequest = request;
          lastAttachments = List<HAttachment>.of(attachments);
        },
      );
    };

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final c = await SettingsController.load();
    await c.addProvider(const ModelProviderConfig(
      id: 'p',
      name: 'p',
      baseUrl: 'https://example.test/v1',
      model: 'm',
      apiKey: 'sk-test',
    ));
    await c.setActiveProvider('p');
    expect(c.value.effectiveProvider, isNotNull,
        reason: '夹具必须给 AgentBridge 一个可用 provider，否则进不了执行器');

    await tester.pumpWidget(wrap(c));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('proj'), findsWidgets,
        reason: '工作区必须先加载出来，否则 _runAgent 会停在"请先选择工作区"');

    // 打开附件菜单 → 文件
    await tester.tap(find.byIcon(AppIcons.add).first);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final fileRow = find
        .ancestor(of: find.text('文件'), matching: find.byType(GestureDetector))
        .first;
    await tester.tap(fileRow);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('文件'), findsNothing, reason: '附件菜单必须已经收起');
    expect(find.text('a.txt'), findsWidgets, reason: '附件砖必须出现');
    final bar = tester.widget<InputBar>(find.byType(InputBar));
    expect(bar.enabled, isTrue, reason: '输入条必须已经可用');
    expect(bar.attachments, hasLength(1), reason: '附件必须挂到输入条上');

    // 输入框为空，直接点发送箭头
    expect(find.byIcon(AppIcons.send), findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.send));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(runCalls, 1,
        reason: '只有附件时点发送必须走到执行器，不能被"空文本"吞掉');
    expect(lastRequest, '');
    expect(lastAttachments, hasLength(1));
    expect(lastAttachments.single.name, 'a.txt');

    // 收尾：让 ChatScreen 的滚动/提示计时器跑完再卸载，否则测试框架会报
    // "Timer is still pending"（与产品行为无关，纯测试时钟）。
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
