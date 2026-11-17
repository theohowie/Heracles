// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **二进制写入通道接线测试（1.0 DOC-01，2026-11-17）**
//
// 为什么需要它：backend 的 `writeBytes` 之前只被"假工作区"测过，那只证明工具
// 调用了能力接口，**不证明 App 能力层真的把字节发给了原生通道**。
// 这里钉住：方法名 `fs.writeBytes`、参数 `path` + `Uint8List` 形状、
// 失败原因透传、空内容/越界不发请求。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/device_capabilities.dart';
import 'package:heracles_backend/heracles_backend.dart';

const _channel = MethodChannel('test/heracles/write-bytes');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  DeviceWorkspaceCapability cap() => DeviceWorkspaceCapability(
        workspaceRoot: '/ws',
        channel: const DeviceChannelClient(channel: _channel),
      );

  test('① 写入成功：方法名/参数形状正确，bytes 是 Uint8List', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      if (call.method == 'fs.stat') return {'ok': true, 'exists': false};
      if (call.method == 'fs.writeBytes') return {'ok': true};
      return {'ok': false, 'error': 'unexpected ${call.method}'};
    });

    final r = await cap().writeBytes('reports/a.docx', [0x50, 0x4B, 0x03, 0x04]);

    expect(r, isA<CapabilitySuccess>());
    expect((r as CapabilitySuccess).data, contains('创建'));
    final write = calls.singleWhere((c) => c.method == 'fs.writeBytes');
    final args = write.arguments as Map;
    expect(args['path'], '/ws/reports/a.docx');
    expect(args['bytes'], isA<Uint8List>(),
        reason: '必须是 Uint8List，否则 Kotlin byteArrayArg 会拒绝');
    expect((args['bytes'] as Uint8List).toList(), [0x50, 0x4B, 0x03, 0x04]);
  });

  test('② 原生失败原因透传（不返回空成功）', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'fs.stat') return {'ok': true, 'exists': false};
      if (call.method == 'fs.writeBytes') {
        return {'ok': false, 'error': '写入过大（磁盘满）'};
      }
      return null;
    });

    final r = await cap().writeBytes('a.docx', [1, 2, 3]);
    expect(r, isA<CapabilityFailure>());
    expect((r as CapabilityFailure).reason, contains('磁盘满'));
  });

  test('③ 空内容 ⇒ 明确失败且不发请求', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return {'ok': true, 'exists': false};
    });

    final r = await cap().writeBytes('a.docx', const []);
    expect(r, isA<CapabilityFailure>());
    expect(calls, isEmpty);
  });

  test('④ 越界路径 ⇒ 明确失败且不发写请求', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return {'ok': true, 'exists': false};
    });

    final r = await cap().writeBytes('../escape.docx', [1]);
    expect(r, isA<CapabilityFailure>());
    expect(calls.where((c) => c.method == 'fs.writeBytes'), isEmpty);
  });
}