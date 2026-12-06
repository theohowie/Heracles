// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 通用手机接管能力的 Dart 通道适配层：方法名、参数、成功/失败映射必须与
// `docs/INTERFACE.md` §N20 逐字一致，禁止在 Dart 侧猜成功。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/device_capabilities.dart';
import 'package:heracles_backend/heracles_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('heracles/device');
  late List<({String method, Map<Object?, Object?> args})> calls;
  late Future<Object?> Function(MethodCall call) handler;

  DevicePhoneAutomationCapability capability() =>
      DevicePhoneAutomationCapability(
        channel: DeviceChannelClient(channel: channel),
      );

  void mock(Future<Object?> Function(MethodCall call) fn) {
    handler = fn;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add((
            method: call.method,
            args:
                (call.arguments as Map?)?.cast<Object?, Object?>() ??
                const <Object?, Object?>{},
          ));
          return handler(call);
        });
  }

  setUp(() {
    calls = <({String method, Map<Object?, Object?> args})>[];
    mock((call) async => <String, dynamic>{'ok': true});
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('status 调用 phone.status，并把真实字段带进 metadata', () async {
    mock(
      (call) async => <String, dynamic>{
        'ok': true,
        'serviceEnabled': true,
        'connected': true,
        'foregroundPackage': 'com.demo',
        'windowTitle': 'Demo',
        'islandVisible': false,
      },
    );

    final r = await capability().status();
    expect(r, isA<CapabilitySuccess>());
    final ok = r as CapabilitySuccess;
    expect(ok.data, contains('"connected":true'));
    expect(ok.metadata?['foregroundPackage'], 'com.demo');
    expect(calls.single.method, 'phone.status');
  });

  test('observe 返回 XML + accessibility metadata，不猜空 XML 成功', () async {
    mock(
      (call) async => <String, dynamic>{
        'ok': true,
        'xml':
            '<hierarchy rotation="0"><node bounds="[0,0][1,1]"/></hierarchy>',
        'package': 'com.demo',
        'windowTitle': 'Demo',
        'nodeCount': 1,
        'capturedAt': 123,
      },
    );

    final r = await capability().observe();
    final ok = r as CapabilitySuccess;
    expect(ok.data, contains('<hierarchy'));
    expect(ok.metadata, containsPair('surface', 'accessibility'));
    expect(ok.metadata, containsPair('package', 'com.demo'));
    expect(calls.single.method, 'phone.observe');

    mock(
      (call) async => <String, dynamic>{'ok': true, 'xml': '', 'nodeCount': 0},
    );
    final empty = await capability().observe();
    expect(empty, isA<CapabilityFailure>());
    expect((empty as CapabilityFailure).reason, contains('没有返回'));
  });

  test('act 把中文与坐标原样透传，失败映射为人话且可重试', () async {
    mock(
      (call) async => <String, dynamic>{
        'ok': true,
        'action': 'type',
        'message': '已通过无障碍服务输入文本。',
      },
    );

    final ok = await capability().act('type', <String, dynamic>{
      'text': '你好',
      'x': 12,
      'y': 34,
    });
    expect(ok, isA<CapabilitySuccess>());
    expect((ok as CapabilitySuccess).data, contains('无障碍'));
    expect(calls.single.method, 'phone.act');
    expect(calls.single.args['action'], 'type');
    expect(calls.single.args['text'], '你好');
    expect(calls.single.args['x'], 12);
    expect(calls.single.args['y'], 34);

    mock(
      (call) async => <String, dynamic>{
        'ok': false,
        'code': 'E_PHONE_ACTION_FAILED',
        'error': '系统拒绝滑动手势。',
      },
    );
    final bad = await capability().act('swipe', <String, dynamic>{});
    expect(bad, isA<CapabilityFailure>());
    expect((bad as CapabilityFailure).reason, '系统拒绝滑动手势。');
    expect(bad.isRetryable, isTrue);

    mock(
      (call) async => <String, dynamic>{
        'ok': false,
        'code': 'E_PHONE_AUTOMATION_EXITED',
        'error': '用户已退出自动操控，当前动作没有执行。',
      },
    );
    final exited = await capability().act('tap', <String, dynamic>{});
    expect(exited, isA<CapabilityFailure>());
    expect((exited as CapabilityFailure).code, 'E_PHONE_AUTOMATION_EXITED');
  });

  test('launchApp 透传 target，返回可核对的包名', () async {
    mock(
      (call) async => <String, dynamic>{
        'ok': true,
        'package': 'com.chaoxing.mobile',
        'label': '学习通',
        'activity': 'com.chaoxing.mobile.MainActivity',
      },
    );

    final r = await capability().launchApp('学习通');
    final ok = r as CapabilitySuccess;
    expect(ok.data, contains('学习通'));
    expect(ok.data, contains('com.chaoxing.mobile'));
    expect(ok.metadata?['activity'], 'com.chaoxing.mobile.MainActivity');
    expect(calls.single.method, 'phone.launchApp');
    expect(calls.single.args['target'], '学习通');

    mock(
      (call) async => <String, dynamic>{
        'ok': false,
        'code': 'E_PHONE_APP_NOT_FOUND',
        'error': '找不到可启动的 App：不存在',
      },
    );
    final bad = await capability().launchApp('不存在');
    expect(bad, isA<CapabilityFailure>());
    expect(bad, isA<CapabilityFailure>());
    expect((bad as CapabilityFailure).isRetryable, isFalse);
  });

  test('小岛 show/update/hide 的方法名与返回语义固定', () async {
    final cap = capability();
    mock((call) async => <String, dynamic>{'ok': true, 'visible': true});
    expect(
      await cap.showIsland(
        sessionId: 's1',
        workspacePath: '/tmp/ws',
        text: 'Heracles · 正在执行',
      ),
      isTrue,
    );
    expect(calls.last.method, 'phone.island.show');
    expect(calls.last.args['sessionId'], 's1');
    expect(calls.last.args['workspacePath'], '/tmp/ws');

    mock((call) async => <String, dynamic>{'ok': true, 'visible': true});
    expect(await cap.updateIsland('步骤 2'), isTrue);
    expect(calls.last.method, 'phone.island.update');
    expect(calls.last.args['text'], '步骤 2');

    mock((call) async => <String, dynamic>{'ok': true, 'visible': false});
    await cap.hideIsland();
    expect(calls.last.method, 'phone.island.hide');
  });
}
