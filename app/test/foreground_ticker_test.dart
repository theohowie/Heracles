// **前台节拍器：到点必须真的周期触发**（2026-12-02）
//
// 用户报「自动化任务逻辑错误」：闹钟到点写了 pending，但只有"回前台/重开 App"
// 才消费 ⇒ 人一直停在 App 里时任务到点不执行。
//
// 修法是前台轮询。这里用**真实短周期**验证节拍器本身（不用假时钟 / 不引新依赖）：
//   · 120ms 内至少触发 3 次（周期 20ms）；
//   · 重复 start 不叠加；
//   · stop 之后不再增长；
//   · 单次 onTick 抛异常不会把节拍器打死。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/foreground_ticker.dart';

void main() {
  test('周期触发：120ms / 周期 20ms ⇒ 至少 3 次', () async {
    var ticks = 0;
    final t = ForegroundTicker(
      period: const Duration(milliseconds: 20),
      onTick: () => ticks++,
    )..start();

    await Future<void>.delayed(const Duration(milliseconds: 120));
    t.stop();

    expect(ticks, greaterThanOrEqualTo(3),
        reason: '前台轮询必须真的周期性触发（否则到点不执行的老 bug 会回来）');
  });

  test('重复 start 不叠加；stop 后不再触发', () async {
    var ticks = 0;
    final t = ForegroundTicker(
      period: const Duration(milliseconds: 20),
      onTick: () => ticks++,
    );
    t.start();
    t.start();
    t.start();
    expect(t.active, isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 100));
    t.stop();
    expect(t.active, isFalse);
    final afterStop = ticks;

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(ticks, afterStop, reason: 'stop 之后必须真的停（否则后台还在烧电）');
    // 叠加的话 100ms 会跑出 ~15 次；单定时器应在 3~6 次量级
    expect(afterStop, lessThan(9), reason: '重复 start 不能注册多个定时器');
  });

  test('onTick 抛异常 ⇒ 节拍器继续跑（自动化消费失败要能下轮重试）', () async {
    var calls = 0;
    final t = ForegroundTicker(
      period: const Duration(milliseconds: 20),
      onTick: () {
        calls++;
        throw StateError('boom');
      },
    )..start();

    await Future<void>.delayed(const Duration(milliseconds: 120));
    t.stop();

    expect(calls, greaterThanOrEqualTo(3), reason: '一次异常不能打死轮询');
  });
}
