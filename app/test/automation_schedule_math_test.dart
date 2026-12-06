// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **自动化触发时间计算（AUTO-01）**
//
// Kotlin 不解析 cron ⇒ 这里算出的 `nextRunAtsMs` 是**唯一真相**。
// 关键要求：cron 正确、非法 cron 不假装能跑、停用不排、未知键不丢、坏 JSON 不吞。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/automation_schedule_math.dart';

void main() {
  final now = DateTime(2026, 11, 17, 8, 0);

  test('① 每天 09:00 的 cron ⇒ 未来 5 次、升序、首项是今天 09:00', () {
    final json = jsonEncode([
      {'id': 'a', 'schedule': 'cron', 'cron': '0 9 * * *', 'enabled': true},
    ]);
    final out = jsonDecode(enrichAutomationTasksJson(json, now: now)) as List;
    final times = (out.single as Map)['nextRunAtsMs'] as List;
    expect(times, hasLength(5));
    final first = DateTime.fromMillisecondsSinceEpoch(times.first as int);
    expect(first, DateTime(2026, 11, 17, 9, 0));
    for (var i = 1; i < times.length; i++) {
      expect((times[i] as int) > (times[i - 1] as int), isTrue, reason: '必须升序');
    }
  });

  test('② 非法 cron ⇒ 不排时间 + cronError（不假装能跑）', () {
    final json = jsonEncode([
      {'id': 'a', 'schedule': 'cron', 'cron': '99 * * * *', 'enabled': true},
    ]);
    final m = (jsonDecode(enrichAutomationTasksJson(json, now: now)) as List)
        .single as Map;
    expect(m['nextRunAtsMs'], isEmpty);
    expect((m['scheduleError'] as String), isNotEmpty,
        reason: '非法 cron 必须给出人话原因（不假装能跑）');
  });

  test('③ 停用任务 ⇒ 不排时间', () {
    final json = jsonEncode([
      {'id': 'a', 'schedule': 'cron', 'cron': '0 9 * * *', 'enabled': false},
    ]);
    final m = (jsonDecode(enrichAutomationTasksJson(json, now: now)) as List)
        .single as Map;
    expect(m['nextRunAtsMs'], isEmpty);
  });

  test('④ interval 30 分钟 ⇒ 5 个等间隔时间戳', () {
    final json = jsonEncode([
      {'id': 'a', 'schedule': 'interval', 'intervalMinutes': 30, 'enabled': true},
    ]);
    final times = ((jsonDecode(enrichAutomationTasksJson(json, now: now)) as List)
            .single as Map)['nextRunAtsMs'] as List;
    expect(times, hasLength(5));
    expect(DateTime.fromMillisecondsSinceEpoch(times.first as int),
        now.add(const Duration(minutes: 30)));
  });

  test('⑤ 未知键原样保留；坏 JSON 原样返回（不吞用户数据）', () {
    final json = jsonEncode([
      {
        'id': 'a',
        'schedule': 'interval',
        'intervalMinutes': 10,
        'enabled': true,
        'customField': 'keep-me',
      },
    ]);
    final m = (jsonDecode(enrichAutomationTasksJson(json, now: now)) as List)
        .single as Map;
    expect(m['customField'], 'keep-me');

    const broken = '{not json';
    expect(enrichAutomationTasksJson(broken, now: now), broken);
  });

  group('2026-12-02 用户定的任务模型（每天/每周/每月/有效期/模型）', () {
    Map<String, dynamic> one(Map<String, dynamic> task) =>
        (jsonDecode(enrichAutomationTasksJson(
                jsonEncode([task]),
                now: now)) as List)
            .single as Map<String, dynamic>;

    List<DateTime> timesOf(Map<String, dynamic> m) => [
          for (final v in (m['nextRunAtsMs'] as List))
            DateTime.fromMillisecondsSinceEpoch(v as int),
        ];

    test('每天 09:30 ⇒ 今天 09:30 起，连续 5 天', () {
      final m = one({
        'id': 'a',
        'schedule': 'daily',
        'timeOfDay': '09:30',
        'enabled': true,
      });
      final times = timesOf(m);
      expect(times, hasLength(5));
      expect(times.first, DateTime(2026, 11, 17, 9, 30));
      expect(times[1], DateTime(2026, 11, 18, 9, 30));
    });

    test('每周（周一时）⇒ 下一个周一 08:00', () {
      // 2026-11-17 是周二；下一个周日 = 11-22
      final m = one({
        'id': 'a',
        'schedule': 'weekly',
        'weekday': 7,
        'timeOfDay': '08:00',
        'enabled': true,
      });
      final times = timesOf(m);
      expect(times, hasLength(5));
      expect(times.first, DateTime(2026, 11, 22, 8, 0));
      expect(times.first.weekday, DateTime.sunday);
    });

    test('每月 1 号 07:00 ⇒ 下个月 1 号（今天已过）', () {
      final m = one({
        'id': 'a',
        'schedule': 'monthly',
        'dayOfMonth': 1,
        'timeOfDay': '07:00',
        'enabled': true,
      });
      final times = timesOf(m);
      expect(times.first, DateTime(2026, 12, 1, 7, 0));
      expect(times[1], DateTime(2027, 1, 1, 7, 0));
    });

    test('每月 31 号 ⇒ 2 月被跳过，不挤到 28 号', () {
      final m = one({
        'id': 'a',
        'schedule': 'monthly',
        'dayOfMonth': 31,
        'timeOfDay': '10:00',
        'enabled': true,
      });
      final times = timesOf(m);
      // 2026-11-17 起：11/31 不存在（11 月 30 天）⇒ 12/31
      expect(times.first, DateTime(2026, 12, 31, 10, 0));
      expect(times.any((t) => t.month == 2), isFalse,
          reason: '2 月没有 31 号，不许静默改成 28 号');
    });

    test('有效期：开始日期在未来 ⇒ 之前不排；结束日期之后不再排', () {
      final start = DateTime(2026, 11, 20, 0, 0);
      final end = DateTime(2026, 11, 23, 23, 59);
      final m = one({
        'id': 'a',
        'schedule': 'daily',
        'timeOfDay': '09:00',
        'enabled': true,
        'startAtMs': start.millisecondsSinceEpoch,
        'endAtMs': end.millisecondsSinceEpoch,
      });
      final times = timesOf(m);
      expect(times, isNotEmpty);
      expect(times.every((t) => !t.isBefore(start)), isTrue);
      expect(times.every((t) => !t.isAfter(end)), isTrue);
      expect(times.first, DateTime(2026, 11, 20, 9, 0));
    });

    test('有效期已过 ⇒ 不排时间 + 明确原因（不假装还会跑）', () {
      final m = one({
        'id': 'a',
        'schedule': 'daily',
        'timeOfDay': '09:00',
        'enabled': true,
        // 结束日期早于「现在」⇒ 已过期
        'endAtMs': DateTime(2026, 11, 16, 0, 0).millisecondsSinceEpoch,
      });
      expect(m['nextRunAtsMs'], isEmpty);
      expect(m['scheduleError'], isNotNull);
    });

    test('工作区 / 模型 / 新会话开关等字段原样保留', () {
      final m = one({
        'id': 'a',
        'title': '每日汇报',
        'prompt': '汇总提交',
        'workspacePath': '/sdcard/ws',
        'providerId': 'deepseek-account',
        'newSessionPerRun': true,
        'schedule': 'interval',
        'intervalMinutes': 30,
        'enabled': true,
      });
      expect(m['workspacePath'], '/sdcard/ws');
      expect(m['providerId'], 'deepseek-account');
      expect(m['newSessionPerRun'], isTrue);
      expect(m['title'], '每日汇报');
    });
  });
}
