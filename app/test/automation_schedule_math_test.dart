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
    expect((m['cronError'] as String), contains('非法'));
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
}