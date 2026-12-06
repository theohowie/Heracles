// **前台轮询节拍器**（2026-12-02）。
//
// ## 为什么单独一个类
//
// 用户报「自动化任务逻辑错误」：闹钟到点写了 pending，但**只有重新打开/回到
// App 才会消费** —— 人一直停在 App 里时，任务到点不执行。
//
// 修法是加一个前台轮询。轮询本身要在真机上验证"真的会周期性触发"，
// 而 `Timer.periodic` 直接塞在 `AutomationWiring` 的静态方法里没法测
// （假时钟依赖不在本工程里，引新包要 ADR）。
//
// 所以把"按周期重复调用 onTick"抽成这个 20 行的小类：测试用**真实短周期**
// （20ms）跑 120ms，断言至少触发 3 次、停掉后不再增长。
library;

import 'dart:async';

/// 可启停的固定周期节拍器（幂等：重复 start 不会叠加定时器）。
class ForegroundTicker {
  ForegroundTicker({required this.period, required this.onTick});

  /// 触发周期。
  final Duration period;

  /// 每次触发要做的事（异常不会中断后续触发）。
  final void Function() onTick;

  Timer? _timer;

  /// 是否在跑。
  bool get active => _timer != null;

  /// 开始（已在跑则什么都不做 —— 避免回前台多次注册叠加）。
  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(period, (_) {
      try {
        onTick();
      } catch (_) {
        // 单次失败不能把节拍器打死：自动化消费失败要能下一轮继续重试。
      }
    });
  }

  /// 停止（幂等）。
  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
