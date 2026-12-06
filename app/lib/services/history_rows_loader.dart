// **会话历史读取：带超时与重试**（2026-12-02）。
//
// ## 为什么需要它
//
// 用户报「上一轮对话的消息直接忘记，我说了继续，结果自己先去查一遍记忆文件」。
// 原因之一：`loadMessages(sid)` 不传 limit ⇒ 走"读全文"（长会话 >1MB 要回退读尾部），
// 而 App 侧只等 **1.8s**；超时后 `catch` 静默留空历史 ⇒ 模型醒来等于失忆。
//
// 修法：尾部固定行数 + 4s 超时 + **重试一次**。本文件测的就是"重试真的会发生、
// 两次都失败才抛"。
//
// 生产调用见 `LocalAgentExecutor._loadHistoryRows`（同一函数）。
library;

import 'dart:async';

/// 读取历史行：最多 [attempts] 次，每次最多等 [timeout]。
///
/// · 第一次超时 ⇒ 等 [retryDelay] 再试一次；
/// · 最后一次仍超时 ⇒ 把异常抛给调用方（由它记 note 告知模型/用户）。
Future<List<Map<String, dynamic>>> loadHistoryRowsWithRetry(
  Future<List<Map<String, dynamic>>> Function() load, {
  int attempts = 2,
  Duration timeout = const Duration(seconds: 4),
  Duration retryDelay = const Duration(milliseconds: 120),
}) async {
  Object? lastError;
  for (var attempt = 0; attempt < attempts; attempt++) {
    try {
      return await load().timeout(timeout);
    } catch (e) {
      lastError = e;
      if (attempt == attempts - 1) rethrow;
      await Future<void>.delayed(retryDelay);
    }
  }
  // 理论不可达；保留以便静态检查
  throw lastError ?? StateError('loadHistoryRowsWithRetry 无结果');
}
