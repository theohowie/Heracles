// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **自动化调度时间的唯一计算点（2026-11-17，AUTO-01）**
//
// Kotlin 只会"按给定时间注册闹钟"，不会解析 cron。所以**所有**触发时间都在这里算：
// 给每个任务写入 `nextRunAtsMs`（未来 N 次，毫秒时间戳数组）。
//
// ## 为什么是"未来 N 次"而不是"下一次"
//
// Android 的周期闹钟（`setInexactRepeating`）能自续，但 cron 不是等间隔。
// 若只写"下一次"，App 不回前台就永远只触发一次。写入未来 N 次（默认 5）后，
// 即使几天不打开 App，任务也能按 cron 继续触发；回前台时这里会重新续排。
//
// ## 边界（如实）
//
// · 非法 cron ⇒ 不写时间戳，写 `cronError`（UI 可显示；Kotlin 跳过注册）；
// · 已停用任务（`enabled:false`）⇒ 不排时间；
// · 每任务最多 [horizon] 个时间戳 —— 用完必须回前台续排（不假装无限）。
library;

import 'dart:convert';

import 'package:heracles_backend/heracles_backend.dart';

/// 每个任务向后排多少次。
const int kAutomationHorizon = 5;

/// 给任务 JSON 补上 `nextRunAtsMs` / `cronError`（其余键原样保留）。
///
/// 输入非法（不是数组）⇒ **原样返回**，绝不吞掉用户数据。
String enrichAutomationTasksJson(
  String tasksJson, {
  required DateTime now,
  int horizon = kAutomationHorizon,
}) {
  dynamic decoded;
  try {
    decoded = jsonDecode(tasksJson);
  } catch (_) {
    return tasksJson;
  }
  if (decoded is! List) return tasksJson;

  final out = <Map<String, dynamic>>[];
  for (final raw in decoded) {
    if (raw is! Map) continue;
    final task = raw.map((k, v) => MapEntry(k.toString(), v));
    task.remove('cronError');

    final enabled = task['enabled'] is bool ? task['enabled'] as bool : true;
    final schedule = (task['schedule'] as String?) ?? 'interval';
    final times = <int>[];

    if (enabled) {
      if (schedule == 'cron') {
        final expr = (task['cron'] as String?)?.trim() ?? '';
        if (expr.isEmpty) {
          task['cronError'] = 'cron 表达式为空';
        } else {
          try {
            var cursor = now;
            for (var i = 0; i < horizon; i++) {
              final next = nextCronTime(expr, cursor);
              if (next == null) break;
              times.add(next.millisecondsSinceEpoch);
              cursor = next;
            }
            if (times.isEmpty) task['cronError'] = 'cron 在可预见范围内不会触发';
          } on FormatException catch (e) {
            task['cronError'] = 'cron 非法：${e.message}';
          }
        }
      } else {
        final minutes = (task['intervalMinutes'] as num?)?.toInt() ?? 0;
        if (minutes > 0) {
          final step = Duration(minutes: minutes);
          for (var i = 1; i <= horizon; i++) {
            times.add(now.add(step * i).millisecondsSinceEpoch);
          }
        }
      }
    }

    task['nextRunAtsMs'] = times;
    out.add(task);
  }
  return jsonEncode(out);
}