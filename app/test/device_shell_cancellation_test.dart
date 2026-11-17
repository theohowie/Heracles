// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/device_capabilities.dart';
import 'package:heracles_backend/heracles_backend.dart';

const _channel = MethodChannel('test/heracles/device-shell-cancel');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test(
    'Run cancellation sends exec.cancel for the active execution id',
    () async {
      final runReply = Completer<Object?>();
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            calls.add(call);
            if (call.method == 'exec.run') return runReply.future;
            if (call.method == 'exec.cancel') {
              return {'ok': true, 'cancelled': true};
            }
            return {'ok': false, 'error': 'unexpected method'};
          });

      final canceller = DeviceRunCommandCanceller();
      final shell = DeviceShellCapability(
        workspaceRoot: '/workspace',
        channel: const DeviceChannelClient(channel: _channel),
        commandCanceller: canceller,
      );
      final run = shell.run('gradle assembleDebug');
      await Future<void>.delayed(Duration.zero);

      final start = calls.singleWhere((call) => call.method == 'exec.run');
      final executionId = (start.arguments as Map)['executionId'] as String;
      expect(executionId, isNotEmpty);
      await canceller.cancelAll();

      final cancel = calls.singleWhere((call) => call.method == 'exec.cancel');
      expect(cancel.arguments, {'executionId': executionId});

      runReply.complete({
        'ok': false,
        'code': -1,
        'stdout': '',
        'stderr': 'cancelled',
        'timedOut': false,
        'cancelled': true,
      });
      final result = await run;
      expect(result, isA<CapabilityFailure>());
    expect((result as CapabilityFailure).reason, contains('已随 Agent Run 取消'));
    },
  );

  test('completed command is unregistered before a later Run cancel', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          if (call.method == 'exec.run') {
            return {
              'ok': true,
              'code': 0,
              'stdout': 'ok',
              'stderr': '',
              'timedOut': false,
              'cancelled': false,
            };
          }
          return {'ok': true, 'cancelled': true};
        });

    final canceller = DeviceRunCommandCanceller();
    final shell = DeviceShellCapability(
      workspaceRoot: '/workspace',
      channel: const DeviceChannelClient(channel: _channel),
      commandCanceller: canceller,
    );
    final result = await shell.run('echo ok');
    await canceller.cancelAll();

    expect(result, isA<CapabilitySuccess>());
    expect(calls.map((call) => call.method), ['exec.run']);
  });

  test('cancelled Run refuses to start a new device command', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          return {'ok': true};
        });

    final canceller = DeviceRunCommandCanceller();
    await canceller.cancelAll();
    final result = await DeviceShellCapability(
      workspaceRoot: '/workspace',
      channel: const DeviceChannelClient(channel: _channel),
      commandCanceller: canceller,
    ).run('echo should-not-run');

    expect(result, isA<CapabilityFailure>());
    expect((result as CapabilityFailure).reason, contains('未启动'));
    expect(calls, isEmpty);
  });
}
