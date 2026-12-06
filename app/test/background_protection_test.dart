// **后台保护启动：重试一次 + 失败如实告知**（2026-12-02）
//
// 用户报「退出前台就中断」。旧代码在前台服务启动失败时**静默**继续跑，
// 用户切后台被系统冻结 ⇒ 看起来像任务自己断了。
//
// 这里锁住：失败重试一次；两次都失败才回调告知，且回调文案是给用户看的人话。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/background_protection.dart';

void main() {
  test('第一次失败、重试成功 ⇒ 不打扰用户', () async {
    var calls = 0;
    final notices = <String>[];

    final ok = await startBackgroundProtection(
      start: () async {
        calls++;
        return calls >= 2;
      },
      onUnprotected: notices.add,
      retryDelay: const Duration(milliseconds: 1),
    );

    expect(ok, isTrue);
    expect(calls, 2, reason: '必须真的重试一次');
    expect(notices, isEmpty, reason: '重试成功就不该打扰用户');
  });

  test('两次都失败 ⇒ 回调一次、文案说明切后台可能被暂停', () async {
    var calls = 0;
    final notices = <String>[];

    final ok = await startBackgroundProtection(
      start: () async {
        calls++;
        return false;
      },
      onUnprotected: notices.add,
      retryDelay: const Duration(milliseconds: 1),
    );

    expect(ok, isFalse);
    expect(calls, 2);
    expect(notices, hasLength(1));
    expect(notices.single, contains('后台保护未启动'));
    expect(notices.single, contains('暂停'));
  });

  test('一次就成功 ⇒ 只调用一次', () async {
    var calls = 0;
    final notices = <String>[];
    final ok = await startBackgroundProtection(
      start: () async {
        calls++;
        return true;
      },
      onUnprotected: notices.add,
      retryDelay: const Duration(milliseconds: 1),
    );
    expect(ok, isTrue);
    expect(calls, 1);
    expect(notices, isEmpty);
  });
}
