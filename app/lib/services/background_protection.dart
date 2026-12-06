// **后台保护（前台服务）启动：重试 + 失败如实告知**（2026-12-02）。
//
// 用户报「退出前台就中断」。查下来：聊天前台服务（`AgentChatService`）本来就有，
// 但启动失败时旧代码**静默**继续跑（`backgroundProtectionStarted` 没人看）——
// 用户切到别的 App，系统冻结进程，表现就是"任务自己断了"。
//
// 这里不做玄学保活，只做两件确定的事：
//   1. 失败**重试一次**（FGS 启动偶发被系统瞬时拒绝）；
//   2. 仍失败 ⇒ 通过 `onUnprotected` 如实告诉用户（UI 弹提示），不再静默。
library;

/// 尝试启动后台保护。
///
/// [start] 每次调用尝试启动一次（返回是否成功）。
/// [onUnprotected] 两次都失败时回调（message 给用户看）。
/// 返回最终是否成功。
Future<bool> startBackgroundProtection({
  required Future<bool> Function() start,
  required void Function(String message) onUnprotected,
  Duration retryDelay = const Duration(milliseconds: 300),
}) async {
  var ok = await start();
  if (!ok) {
    await Future<void>.delayed(retryDelay);
    ok = await start();
  }
  if (!ok) {
    onUnprotected(
      '后台保护未启动（系统拒绝了前台服务）；切到别的 App 时本次任务可能被暂停。',
    );
  }
  return ok;
}
