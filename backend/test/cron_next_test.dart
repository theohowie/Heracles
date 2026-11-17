// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **Cron 下次触发测试（AUTO-01）** —— 已知答案 + 非法输入不猜。
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  test('① */15：10:07 之后是 10:15', () {
    final next = nextCronTime('*/15 * * * *', DateTime(2026, 11, 17, 10, 7));
    expect(next, DateTime(2026, 11, 17, 10, 15));
  });

  test('② 工作日 09:00：周五 10:00 之后是下周一 09:00', () {
    final fri = DateTime(2026, 11, 20, 10, 0); // 2026-11-20 = 周五
    final next = nextCronTime('0 9 * * 1-5', fri)!;
    expect(next, DateTime(2026, 11, 23, 9, 0));
    expect(next.weekday, DateTime.monday);
  });

  test('③ 每月 1 日 02:30：11-15 之后是 12-01 02:30', () {
    final next = nextCronTime('30 2 1 * *', DateTime(2026, 11, 15, 0, 0));
    expect(next, DateTime(2026, 12, 1, 2, 30));
  });

  test('④ 周 7 = 周日；周六之后应落到周日 08:00', () {
    final sat = DateTime(2026, 11, 21, 12, 0); // 周六
    final next = nextCronTime('0 8 * * 7', sat)!;
    expect(next, DateTime(2026, 11, 22, 8, 0));
    expect(next.weekday, DateTime.sunday);
  });

  test('⑤ 日与周同时受限 ⇒ OR（下一个周五 11-20 优先于下一个 13 号）', () {
    final start = DateTime(2026, 11, 17, 0, 0); // 周二
    final next = nextCronTime('0 0 13 * 5', start)!;
    expect(next, DateTime(2026, 11, 20, 0, 0),
        reason: '标准 cron：dom 与 dow 同时受限时按 OR；AND 会跳到“13 号且周五”');
  });

  test('⑥ 非法表达式 ⇒ FormatException（不猜）', () {
    expect(() => CronExpression.parse('61 * * * *'), throwsFormatException);
    expect(() => CronExpression.parse('* * *'), throwsFormatException);
    expect(() => CronExpression.parse('*/0 * * * *'), throwsFormatException);
  });

  test('⑦ 永不匹配（2 月 31 日）⇒ null（不死循环，且毫秒级）', () {
    final sw = Stopwatch()..start();
    expect(nextCronTime('0 0 31 2 *', DateTime(2026, 1, 1), maxDays: 400), isNull);
    sw.stop();
    expect(sw.elapsedMilliseconds, lessThan(200),
        reason: '逐分钟暴力扫描要 ~2 秒；跳转优化后必须远低于 200ms');
  });
}