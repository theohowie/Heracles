// **广播流 + map/where/cast 链路的交付语义**（2026-12-03）
//
// 背景：后台任务事件的回推链路是
//   StreamController<Map>.broadcast()
//     → AgentBackgroundClient.events（.map(parse).where(!=null).cast<T>()）
//     → chat 页 listen
// 真机实测「native 推送成功、Dart 收到原始 map、解析成功」，但 chat 页的
// handler 没被调用。先在这里排除"链本身有问题"这一可能：两个订阅者
// 必须都能收到同一条广播事件。

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/background/agent_runtime.dart';
import 'package:heracles/services/agent_background_client.dart';

void main() {
  test('两个订阅者都能收到广播事件（map/where/cast 不吞事件）', () async {
    final ctl = StreamController<Map<String, dynamic>>.broadcast();
    Stream<BackgroundTaskEvent> chain() => ctl.stream
        .map(parseTaskEvent)
        .where((e) => e != null)
        .cast<BackgroundTaskEvent>();

    final a = <String>[];
    final b = <String>[];
    final s1 = chain().listen((e) => a.add(e.kind));
    final s2 = chain().listen((e) => b.add(e.kind));

    ctl.add({'taskId': 't1', 'kind': 'started', 'atMs': 1});
    ctl.add({'taskId': 't1', 'kind': 'step', 'step': 1, 'atMs': 2});
    await Future<void>.delayed(Duration.zero);

    expect(a, ['started', 'step'], reason: '订阅者 A 必须收到');
    expect(b, ['started', 'step'], reason: '订阅者 B 必须收到');

    await s1.cancel();
    await s2.cancel();
    await ctl.close();
  });

  test('订阅不在时事件丢弃；重新订阅后能继续收到（广播语义）', () async {
    final ctl = StreamController<Map<String, dynamic>>.broadcast();
    Stream<BackgroundTaskEvent> chain() => ctl.stream
        .map(parseTaskEvent)
        .where((e) => e != null)
        .cast<BackgroundTaskEvent>();

    // 无订阅者：事件应被丢弃且不报错
    ctl.add({'taskId': 't1', 'kind': 'started', 'atMs': 1});

    final got = <String>[];
    final sub = chain().listen((e) => got.add(e.kind));
    ctl.add({'taskId': 't1', 'kind': 'step', 'atMs': 2});
    await Future<void>.delayed(Duration.zero);

    expect(got, ['step']);
    await sub.cancel();
    await ctl.close();
  });
}
