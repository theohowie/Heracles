// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 机器人默认工作区绑定测试：
// 1. 即使存在其他用户工作区，BotService.resolveDefaultWorkspace 仍固定返回默认工作区；
// 2. 机器人会话 ID 映射为单层合法文件名（无 `/`），可直接在默认工作区 `.heracles/sessions/` 落盘；
// 3. SessionStore.ensureSession 把机器人任务窗口写入默认工作区 `sessions.json`，重启可续、不重复。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles_backend/heracles_backend.dart';

import 'package:heracles/services/agent_bridge.dart';
import 'package:heracles/services/bot_service.dart';
import 'package:heracles/services/device_capabilities.dart';
import 'package:heracles/services/session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const cmdChannel = MethodChannel('heracles/command');
  const devChannel = MethodChannel('heracles/device');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(cmdChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(devChannel, null);
  });

  test('存在其他工作区时，机器人仍固定使用默认工作区（ensureAppWorkspace）', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(cmdChannel, (call) async {
      if (call.method == 'listWorkspaces') {
        return <Map<String, Object?>>[
          {'id': 'w-other', 'name': '外部项目', 'path': '/sdcard/Projects/other'},
          {
            'id': 'app',
            'name': '默认工作区',
            'path': '/data/user/0/com.theohowie.heracles/files/app-workspace',
          },
        ];
      }
      if (call.method == 'ensureAppWorkspace') {
        return <String, Object?>{
          'id': 'app',
          'name': '默认工作区',
          'path': '/data/user/0/com.theohowie.heracles/files/app-workspace',
        };
      }
      return null;
    });

    final ws = await BotService.resolveDefaultWorkspace(AgentBridge());
    expect(
      ws,
      '/data/user/0/com.theohowie.heracles/files/app-workspace',
      reason: '机器人任务必须默认落在默认工作区，不能落进其他工作区',
    );
  });

  test('机器人会话 ID 为单层安全文件名（不含斜杠）且标题可读', () {
    const msg = BotInboundMessage(
      channel: ContractBot.channelWechatClaw,
      messageId: 'm1',
      chatType: BotChatType.private,
      peerId: 'wx_user_1@im.wechat',
      senderId: 'wx_user_1@im.wechat',
      text: '写一个 hello.txt',
      ts: 1765000000000,
    );

    final sid = BotService.storageSessionIdFor(msg);
    expect(sid, isNot(contains('/')));
    expect(sid, startsWith('bot-wechat_claw-private-'));
    expect(BotService.sessionTitleFor(msg), '微信 ClawBot · 私聊');
  });

  test('SessionStore.ensureSession 在默认工作区登记机器人会话且幂等', () async {
    final files = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(devChannel, (call) async {
      final args = (call.arguments as Map?)?.cast<String, Object?>() ??
          const <String, Object?>{};
      final path = (args['path'] as String?) ?? '';
      switch (call.method) {
        case 'fs.mkdir':
          return <String, Object?>{'ok': true};
        case 'fs.readText':
          if (!files.containsKey(path)) {
            return <String, Object?>{'ok': false, 'error': '文件不存在'};
          }
          return <String, Object?>{
            'ok': true,
            'text': files[path]!,
            'truncated': false,
          };
        case 'fs.writeText':
          files[path] = (args['text'] as String?) ?? '';
          return <String, Object?>{'ok': true};
        default:
          return <String, Object?>{'ok': true};
      }
    });

    final store = SessionStore(
      workspaceRoot: '/app-workspace',
      channel: DeviceChannelClient(),
    );

    await store.ensureSession('bot-wechat_claw-private-u1', '微信 ClawBot · 私聊');
    await store.ensureSession('bot-wechat_claw-private-u1', '微信 ClawBot · 私聊');

    final sessions = await store.listSessions();
    expect(sessions, hasLength(1));
    expect(sessions.first.id, 'bot-wechat_claw-private-u1');
    expect(sessions.first.title, '微信 ClawBot · 私聊');
  });

  test('BotService.extractMediaDirectives 提取文件与图片发送指令并剥离正文', () {
    final parsed = BotService.extractMediaDirectives(
      '好的，已为你准备好文件：\n[SEND_FILE: `login.html`]\n[SEND_IMAGE：shots/demo.png]\n请查收。',
    );
    expect(parsed.text, '好的，已为你准备好文件：\n请查收。');
    expect(parsed.directives, hasLength(2));
    expect(parsed.directives[0].isImage, isFalse);
    expect(parsed.directives[0].path, 'login.html');
    expect(parsed.directives[1].isImage, isTrue);
    expect(parsed.directives[1].path, 'shots/demo.png');
  });

  test('BotService.resolveWorkspaceFilePath 限制在工作区内并拦截目录穿越', () {
    expect(
      BotService.resolveWorkspaceFilePath('/ws/app', 'login.html'),
      '/ws/app/login.html',
    );
    expect(
      BotService.resolveWorkspaceFilePath('/ws/app', '/ws/app/sub/a.png'),
      '/ws/app/sub/a.png',
    );
    expect(
      BotService.resolveWorkspaceFilePath('/ws/app', '../secret.txt'),
      isNull,
    );
    expect(
      BotService.resolveWorkspaceFilePath('/ws/app', '/etc/passwd'),
      isNull,
    );
  });
}
