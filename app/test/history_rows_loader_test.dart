// **历史读取的超时与重试**（2026-12-02）
//
// 用户报「上一轮对话直接忘记，我说了继续，结果自己先去查一遍记忆文件」。
// 原因之一：历史读取只等 1.8s，超时后静默留空 ⇒ 模型失忆。
// 修法：尾部固定行数 + 4s + 重试一次。这里锁住重试语义。

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/history_rows_loader.dart';

void main() {
  const ms = Duration(milliseconds: 20);

  test('第一次超时 ⇒ 自动重试并成功（不许一次超时就清零历史）', () async {
    var calls = 0;
    final hang = Completer<List<Map<String, dynamic>>>(); // 永不完成

    final rows = await loadHistoryRowsWithRetry(
      () {
        calls++;
        if (calls == 1) return hang.future;
        return Future.value([
          {'role': 'user', 'text': '上一轮的原话'},
        ]);
      },
      attempts: 2,
      timeout: ms,
      retryDelay: const Duration(milliseconds: 5),
    );

    expect(calls, 2, reason: '必须真的重试一次');
    expect(rows.single['text'], '上一轮的原话');
  });

  test('两次都超时 ⇒ 抛给调用方（由它记 note，而不是静默空历史）', () async {
    var calls = 0;
    final hang = Completer<List<Map<String, dynamic>>>();

    await expectLater(
      loadHistoryRowsWithRetry(
        () {
          calls++;
          return hang.future;
        },
        attempts: 2,
        timeout: ms,
        retryDelay: const Duration(milliseconds: 5),
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(calls, 2);
  });

  test('正常一次就成功 ⇒ 不重试', () async {
    var calls = 0;
    final rows = await loadHistoryRowsWithRetry(
      () {
        calls++;
        return Future.value(<Map<String, dynamic>>[]);
      },
      attempts: 2,
      timeout: ms,
    );
    expect(calls, 1);
    expect(rows, isEmpty);
  });
}
