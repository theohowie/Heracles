// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **全局 Agent 档案**（2026-12-04 用户要求）：
// > 「AGENTS.md 和 soul.md 应该自动生成在根目录，不受工作区限制，
// >   为任意工作区可以用」。
//
// 这里钉：
// 1. 原生 `agent.root` 被调用（自动生成的入口）；
// 2. 页面/注入用的是**绝对路径**（相对路径在 `DeviceFs` 会被拒绝）；
// 3. 没有选工作区时，AGENTS.md / SOUL.md 仍然可读、可编辑。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/screens/agent_files_screen.dart';
import 'package:heracles/services/agent_docs_service.dart';
import 'package:heracles/services/device_capabilities.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles_backend/heracles_backend.dart' show CapabilitySuccess;

const String kRoot = '/data/user/0/com.theohowie.heracles/files';
const String kAgentsPath = '$kRoot/AGENTS.md';
const String kSoulPath = '$kRoot/SOUL.md';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> readPaths;
  late List<(String, String)> writtenFiles;
  late int agentRootCalls;
  late String currentAgentsText;
  late String currentSoulText;

  Future<Map<String, Object?>> handler(MethodCall call) async {
    switch (call.method) {
      case 'agent.root':
        agentRootCalls++;
        return <String, Object?>{
          'ok': true,
          'root': kRoot,
          'agentsPath': kAgentsPath,
          'soulPath': kSoulPath,
        };
      case 'fs.readText':
        final path = (call.arguments as Map)['path'] as String;
        readPaths.add(path);
        if (path == kAgentsPath) {
          return <String, Object?>{
            'ok': true,
            'text': currentAgentsText,
            'truncated': false,
          };
        }
        if (path == kSoulPath) {
          return <String, Object?>{
            'ok': true,
            'text': currentSoulText,
            'truncated': false,
          };
        }
        return <String, Object?>{'ok': false, 'error': '文件不存在：$path'};
      case 'fs.writeText':
        final args = call.arguments as Map;
        final path = args['path'] as String;
        final content = args['content'] as String;
        writtenFiles.add((path, content));
        if (path == kAgentsPath) {
          currentAgentsText = content;
          return <String, Object?>{'ok': true};
        }
        if (path == kSoulPath) {
          currentSoulText = content;
          return <String, Object?>{'ok': true};
        }
        return <String, Object?>{'ok': false, 'error': '禁止写入：$path'};
      default:
        return <String, Object?>{'ok': false, 'error': '意外方法 ${call.method}'};
    }
  }

  setUp(() {
    readPaths = <String>[];
    writtenFiles = <(String, String)>[];
    agentRootCalls = 0;
    currentAgentsText = '# 全局约定\n\n- flutter test';
    currentSoulText = '# SOUL\n\n回复简短';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('heracles/device'), handler);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('heracles/device'), null);
  });

  test('AgentDocsService：调用 agent.root 并读绝对路径', () async {
    final svc = AgentDocsService(
      client: const DeviceChannelClient(
        channel: MethodChannel('heracles/device'),
      ),
    );
    final paths = await svc.ensure();
    expect(paths, isNotNull);
    expect(paths!.agentsPath, kAgentsPath);
    expect(paths.soulPath, kSoulPath);
    expect(agentRootCalls, 1);

    expect(await svc.readText(paths.agentsPath), contains('flutter test'));
    expect(readPaths, [kAgentsPath]);
  });

  test('接线（源码断言）：全局两段真的进了 systemPrompts，且用绝对路径读工作区', () {
    final src = File('lib/services/local_agent.dart').readAsStringSync();
    expect(src.contains('?globalAgentsNote'), isTrue,
        reason: '全局 AGENTS.md 段没接进 systemPrompts ⇒ 等于没生成');
    expect(src.contains('?globalSoulNote'), isTrue,
        reason: '全局 SOUL.md 段没接进 systemPrompts ⇒ 等于没生成');
    expect(src.contains('_workspaceFilePath(workspacePath'), isTrue,
        reason: '工作区档案必须用绝对路径读（DeviceFs 不接受相对路径）');
  });

  test('全局注入段：内容 + 截断 + 空文件不注入', () {
    final note = buildGlobalAgentsNote('# 全局约定\n- flutter test');
    expect(note, contains('全局约定'));
    expect(note, contains('所有工作区共用'));
    expect(note, contains('flutter test'));
    expect(buildGlobalAgentsNote('   '), isEmpty);

    final soul = buildGlobalSoulNote('# SOUL\n回复简短');
    expect(soul, contains('全局自我档案'));
    expect(soul, contains('所有工作区共用'));
    expect(soul, contains('回复简短'));
    expect(buildGlobalSoulNote(''), isEmpty);

    final long = 'x' * 30000;
    expect(buildGlobalAgentsNote(long), contains('已截断'));
    expect(buildGlobalAgentsNote(long).length, lessThan(long.length));
  });

  testWidgets('Agent 档案页：无工作区也能看到全局 AGENTS.md / SOUL.md', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    await tester.pumpWidget(MaterialApp(
      builder: (context, inner) => HueScope(
        hue: Hue.lightHue,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: const AgentFilesScreen(),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(agentRootCalls, greaterThanOrEqualTo(1),
        reason: '页面必须触发原生 agent.root（首次自动生成模板）');
    expect(find.textContaining('全局档案：$kRoot'), findsOneWidget);
    expect(find.text('全局'), findsNWidgets(2),
        reason: 'AGENTS.md / SOUL.md 都要标「全局」');

    // 全局两份读到的是绝对路径 + 真实内容；MEMORY.md 仍需工作区。
    expect(readPaths, contains(kAgentsPath));
    expect(readPaths, contains(kSoulPath));
    expect(
      find.textContaining('全局约定（所有工作区共用，自动创建） · 当前'),
      findsOneWidget,
    );
    expect(
      find.textContaining('全局自我档案（所有工作区共用，自动创建'),
      findsOneWidget,
    );
    expect(find.textContaining('先选一个工作区'), findsOneWidget,
        reason: '只有工作区级的 MEMORY.md 需要工作区');
  });

  test('DeviceAgentDocsCapability：追加与覆盖写全局 AGENTS.md / SOUL.md',
      () async {
    const svc = AgentDocsService(
      client: DeviceChannelClient(channel: MethodChannel('heracles/device')),
    );
    const cap = DeviceAgentDocsCapability(service: svc);

    // 默认追加到全局 AGENTS.md（不覆盖已有内容）
    final r1 = await cap.writeGlobalDoc(
      name: 'AGENTS.md',
      content: '- 新增全局规则',
    );
    expect(r1, isA<CapabilitySuccess>());
    expect(writtenFiles.single.$1, kAgentsPath);
    expect(currentAgentsText, contains('- flutter test'));
    expect(currentAgentsText, contains('- 新增全局规则'));

    // replace=true 覆盖全局 SOUL.md
    final r2 = await cap.writeGlobalDoc(
      name: 'SOUL.md',
      content: '# SOUL\n\n保持简洁',
      replace: true,
    );
    expect(r2, isA<CapabilitySuccess>());
    expect(writtenFiles.last.$1, kSoulPath);
    expect(currentSoulText, '# SOUL\n\n保持简洁\n');
  });

  test('buildDeviceCapabilities 默认注入 agentDocs，且全局提示引导使用 write_global_doc',
      () {
    final caps = buildDeviceCapabilities(workspaceRoot: '/tmp/ws');
    expect(caps.agentDocs, isNotNull);
    expect(buildGlobalAgentsNote('rule'), contains('write_global_doc'));
    expect(buildGlobalSoulNote('soul'), contains('write_global_doc'));
  });
}
