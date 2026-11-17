// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/agent_bridge.dart';

const _channel = MethodChannel('heracles/command');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('chat run lifecycle methods preserve request payload and host status', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'chatRun.start' => {'ok': true},
        'chatRun.update' => {'ok': true},
        'chatRun.stop' => {'ok': true},
        _ => null,
      };
    });

    final bridge = AgentBridge();
    final start = await bridge.chatRunStart('session-7');
    final update = await bridge.chatRunUpdate('正在分析表格');
    final stop = await bridge.chatRunStop();

    expect(start.ok, isTrue);
    expect(update, isTrue);
    expect(stop, isTrue);
    expect(calls.map((c) => c.method), [
      'chatRun.start',
      'chatRun.update',
      'chatRun.stop',
    ]);
    expect(calls.first.arguments, {'sessionId': 'session-7'});
    expect(calls[1].arguments, {'text': '正在分析表格'});
  });

  test('chat run start reports a host refusal instead of claiming protection', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'chatRun.start') {
        return {'ok': false, 'error': '系统拒绝启动服务'};
      }
      return null;
    });

    final result = await AgentBridge().chatRunStart('session-8');

    expect(result.ok, isFalse);
    expect(result.error, '系统拒绝启动服务');
  });

  test('timeout marker is peeked by session and acknowledged by id', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      if (call.method == 'peekForegroundServiceTimeout') {
        return {
          'pending': true,
          'id': 'chat:12:1000',
          'service': 'chat',
          'sessionId': 'session-9',
          'startId': 12,
          'fgsType': 1,
          'occurredAt': 1000,
        };
      }
      if (call.method == 'acknowledgeForegroundServiceTimeout') {
        return {'ok': true};
      }
      return null;
    });

    final bridge = AgentBridge();
    final marker = await bridge.peekForegroundServiceTimeoutForSession('session-9');
    final ack = await bridge.acknowledgeForegroundServiceTimeout('chat:12:1000');

    expect(marker?['sessionId'], 'session-9');
    expect(ack, isTrue);
    expect(calls.map((c) => c.method), [
      'peekForegroundServiceTimeout',
      'acknowledgeForegroundServiceTimeout',
    ]);
    expect(calls.first.arguments, {'sessionId': 'session-9'});
    expect(calls.last.arguments, {'id': 'chat:12:1000'});
  });
}
