// **后台 Engine 入口的通道协议**（2026-12-02，双 Engine 架构 Phase 2）
//
// 真机在验证"第二 Engine 是否真的把 Dart 入口跑起来"，但入口本身的行为
// （方法分发/参数校验/如实失败）可以先在 vm 里钉死：
//   · `ping` 必须回 ok + engine=background；
//   · `startTask` 缺参数 ⇒ 明确报错，不许假装成功；
//   · `startTask` 带合法任务 ⇒ 交给注入的运行时，结果原样返回；
//   · 未知方法 ⇒ 抛 PlatformException（不是静默成功）。
//
// 这里用 `TestDefaultBinaryMessenger` 直接模拟 Kotlin → Dart 的调用。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/background/agent_background_entry.dart';
import 'package:heracles/background/agent_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const codec = StandardMethodCodec();

  /// 模拟 Kotlin 发一个方法调用到后台入口，返回 Dart 侧的回复。
  Future<Object?> invokeFromKotlin(String method, Object? args) async {
    final data = codec.encodeMethodCall(MethodCall(method, args));
    final reply = await TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .handlePlatformMessage(kAgentRuntimeChannel.name, data, (_) {});
    if (reply == null) return null;
    return codec.decodeEnvelope(reply);
  }

  setUp(() {
    // 每个用例都"重新装一遍入口"（等价于第二 Engine 启动）
    installBackgroundTaskRunner(testRunner);
    // 入口的实现（AOT 薄壳在 main.dart 里，vm 测试直接调实现函数）
    runAgentBackgroundMain();
  });

  tearDown(() {
    installBackgroundTaskRunner(testRunner);
  });

  test('ping ⇒ ok + engine=background（证明入口在监听通道）', () async {
    final res = await invokeFromKotlin('ping', null) as Map?;
    expect(res, isNotNull);
    expect(res!['ok'], isTrue);
    expect(res['engine'], 'background');
  });

  test('startTask 缺参数 ⇒ 明确失败（不假装成功）', () async {
    final res = await invokeFromKotlin('startTask', {'foo': 'bar'}) as Map?;
    expect(res!['ok'], isFalse);
    expect(res['error'], contains('不合法'));
  });

  test('startTask 合法任务 ⇒ 注入的运行时被调用，结果原样返回', () async {
    final res = await invokeFromKotlin('startTask', {
      'id': 't1',
      'instruction': '写网页',
      'workspacePath': '/sdcard/ws',
    }) as Map?;

    expect(testRunCalls, 1, reason: '必须真的交给运行时');
    expect(res!['ok'], isTrue);
    expect(res['result'], 'mock-done');
  });

  test('未知方法 ⇒ PlatformException（静默成功是最糟的）', () async {
    await expectLater(
      invokeFromKotlin('nope', null),
      throwsA(isA<PlatformException>()),
    );
  });
}

int testRunCalls = 0;

AgentRuntime testRunner(BackgroundEventSink sink) => ExecutorAgentRuntime(
      runTask: (task) async {
        testRunCalls++;
        return const BackgroundTaskOutcome(ok: true, result: 'mock-done');
      },
      cancelRunning: () async {},
      pauseRunning: () => () async {},
      resumeRunning: () => () async {},
      onEvent: sink,
    );
