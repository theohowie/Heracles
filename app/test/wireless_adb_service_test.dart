// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **无线 ADB Dart 桥**（2026-12-04）：只钉「Kotlin 返回值 → 结构化结果」的翻译，
// 以及失败时**如实带出错误**（不把 MissingPlugin / 通道异常伪装成成功）。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/services/wireless_adb_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('heracles/wireless_adb');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mock(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (call) async => handler(call));
  }

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('status 解析真实字段', () async {
    mock(
      (call) async => <String, Object?>{
        'ok': true,
        'binaryReady': true,
        'paired': true,
        'host': '192.168.1.23',
        'port': 41653,
        'reachable': true,
        'serverPort': '5038',
      },
    );
    final st = await const WirelessAdbService().status();
    expect(st.binaryReady, isTrue);
    expect(st.paired, isTrue);
    expect(st.host, '192.168.1.23');
    expect(st.port, 41653);
    expect(st.reachable, isTrue);
    expect(st.serverPort, '5038');
  });

  test('配对成功带 adb 原始输出', () async {
    mock((call) async {
      expect(call.method, 'pair');
      expect((call.arguments as Map)['pairPort'], 37099);
      expect((call.arguments as Map)['pairingCode'], '123456');
      return <String, Object?>{
        'ok': true,
        'output': 'Successfully paired to 192.168.1.23:37099',
      };
    });
    final r = await const WirelessAdbService().pair(
      host: '192.168.1.23',
      pairPort: 37099,
      pairingCode: '123456',
    );
    expect(r.ok, isTrue);
    expect(r.output, contains('Successfully paired'));
  });

  test('失败原样带 error/output（不吞）', () async {
    mock(
      (call) async => <String, Object?>{
        'ok': false,
        'error': '配对失败（adb 原始输出见 output）',
        'output': 'failed to authenticate',
      },
    );
    final r = await const WirelessAdbService().pair(
      host: 'h',
      pairPort: 1,
      pairingCode: 'c',
    );
    expect(r.ok, isFalse);
    expect(r.error, contains('配对失败'));
    expect(r.output, 'failed to authenticate');
  });

  test('通知配对：发出 / 取消走真实通道方法', () async {
    final methods = <String>[];
    mock((call) async {
      methods.add(call.method);
      return <String, Object?>{'ok': true, 'output': 'ok'};
    });
    final svc = const WirelessAdbService();
    expect((await svc.startPairingNotification()).ok, isTrue);
    expect((await svc.cancelPairingNotification()).ok, isTrue);
    expect(methods, ['startPairingNotification', 'cancelPairingNotification']);
  });

  test('通道缺失 ⇒ 明确不可用（不假装成功）', () async {
    messenger.setMockMethodCallHandler(channel, null);
    final r = await const WirelessAdbService().selfTest();
    expect(r.ok, isFalse);
    expect(r.error, contains('不可用'));
  });
}
