// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **自动化调度时间的唯一计算点（2026-11-17，AUTO-01；2026-12-02 扩展）**
//
// Kotlin 只负责"按给定时间注册闹钟"，不会解析 cron / 日历规则。所以**所有**
// 触发时间都在这里算：给每个任务写入 `nextRunAtsMs`（未来 N 次，毫秒时间戳）。
//
// ## 2026-12-02 用户定的任务模型
//
// 一条自动化任务要能表达：
//   · 任务名称 / 让赫拉克勒斯做什么 / **在哪个工作区**
//   · 执行时间：**每天 / 每周 / 每月 / 按间隔**（各自的时刻或间隔）
//   · 可选：**每次运行都开一个新会话**
//
// 所以这里的 `schedule` 支持四种：
//   | schedule  | 需要字段 | 含义 |
//   |---|---|---|
//   | `daily`    | `timeOfDay` = "HH:mm" | 每天该时刻 |
//   | `weekly`   | `weekday`(1=周一…7=周日) + `timeOfDay` | 每周该天该时刻 |
//   | `monthly`  | `dayOfMonth`(1..31) + `timeOfDay` | 每月该日该时刻 |
//   | `interval` | `intervalMinutes` | 从现在起每 N 分钟 |
//
// `cron` 字段仍兼容旧数据（旧版 UI 曾置灰过它，但后端解析一直在），
// 只是新 UI 不再暴露。
//
// ## 为什么是"未来 N 次"而不是"下一次"
//
// Android 的周期闹钟能自续，但日历规则不是等间隔。只写"下一次"时，
// App 不回前台就永远只触发一次。写入未来 N 次（默认 5）后，即使几天不打开
// App，任务也能继续触发；回前台时这里会重新续排。
//
// ## 边界（如实）
//
// · 时刻非法（如 "9:5"）⇒ 不写时间戳 + `cronError` 风格的 `scheduleError`；
// · 已停用任务（`enabled:false`）⇒ 不排时间；
// · 每月 31 号在 2 月 ⇒ 跳到下一个有这一天的月份（不静默挤到 28 号）。
library;

import 'dart:convert';

import 'package:heracles_backend/heracles_backend.dart';

/// 每个任务向后排多少次。
const int kAutomationHorizon = 5;

/// 给任务 JSON 补上 `nextRunAtsMs` / `scheduleError`（其余键原样保留）。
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
    task.remove('scheduleError');

    final enabled = task['enabled'] is bool ? task['enabled'] as bool : true;
    var times = <int>[];

    if (enabled) {
      try {
        times = nextRunTimes(task, now: now, horizon: horizon)
            .map((t) => t.millisecondsSinceEpoch)
            .toList();
      } on FormatException catch (e) {
        task['scheduleError'] = e.message;
      }
      if (times.isEmpty && !task.containsKey('scheduleError')) {
        task['scheduleError'] = '这个时间规则不会触发（请检查时间/间隔）';
      }
    }

    task['nextRunAtsMs'] = times;
    out.add(task);
  }
  return jsonEncode(out);
}

/// 计算一个任务未来 [horizon] 次触发时间（升序）。
///
/// 非法输入抛 [FormatException]（message 是给用户看的人话）。
///
/// ## 有效期（2026-12-02 用户要求）
///
/// 任务可以填**开始日期 / 结束日期**，不填就是长期有效：
/// · `startAtMs`：早于它的触发时间不排（未来才开始）；
/// · `endAtMs`：晚于它的触发时间不排（到期自动停）；
/// · 已过结束时间 ⇒ 返回空列表 + 调用方写 `scheduleError`（"已过有效期"）。
List<DateTime> nextRunTimes(
  Map<String, dynamic> task, {
  required DateTime now,
  int horizon = kAutomationHorizon,
}) {
  final all = _rawNextRunTimes(task, now: now, horizon: horizon * 3);

  final startAt = _msOf(task['startAtMs']);
  final endAt = _msOf(task['endAtMs']);

  final out = <DateTime>[];
  for (final t in all) {
    final ms = t.millisecondsSinceEpoch;
    if (startAt != null && ms < startAt) continue;
    if (endAt != null && ms > endAt) continue;
    out.add(t);
    if (out.length >= horizon) break;
  }
  return out;
}

/// 将动态时间字段解析为正整数毫秒时间戳，非法或非正数返回 null。
int? _msOf(Object? v) {
  final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
  if (n == null || n <= 0) return null;
  return n;
}

/// 只按"重复规则"算时间（不含有效期过滤）。
List<DateTime> _rawNextRunTimes(
  Map<String, dynamic> task, {
  required DateTime now,
  required int horizon,
}) {
  final schedule = (task['schedule'] as String?) ?? 'interval';

  switch (schedule) {
    case 'cron':
      final expr = (task['cron'] as String?)?.trim() ?? '';
      if (expr.isEmpty) {
        throw const FormatException('cron 表达式为空');
      }
      final out = <DateTime>[];
      var cursor = now;
      for (var i = 0; i < horizon; i++) {
        final next = nextCronTime(expr, cursor);
        if (next == null) break;
        out.add(next);
        cursor = next;
      }
      return out;

    case 'daily':
      final at = _parseTimeOfDay(task['timeOfDay']);
      final out = <DateTime>[];
      var day = DateTime(now.year, now.month, now.day);
      // 最多找 horizon * 2 天，防止时区/边界死循环
      var guard = 0;
      while (out.length < horizon && guard++ < horizon * 3 + 7) {
        final cand = DateTime(day.year, day.month, day.day, at.$1, at.$2);
        if (cand.isAfter(now)) out.add(cand);
        day = DateTime(day.year, day.month, day.day + 1);
      }
      return out;

    case 'weekly':
      final at = _parseTimeOfDay(task['timeOfDay']);
      final weekday = (task['weekday'] as num?)?.toInt() ?? 1;
      if (weekday < 1 || weekday > 7) {
        throw const FormatException('星期几必须是 1（周一）到 7（周日）');
      }
      final out = <DateTime>[];
      var day = DateTime(now.year, now.month, now.day);
      var guard = 0;
      while (out.length < horizon && guard++ < horizon * 7 + 14) {
        if (day.weekday == weekday) {
          final cand = DateTime(day.year, day.month, day.day, at.$1, at.$2);
          if (cand.isAfter(now)) out.add(cand);
        }
        day = DateTime(day.year, day.month, day.day + 1);
      }
      return out;

    case 'monthly':
      final at = _parseTimeOfDay(task['timeOfDay']);
      final dom = (task['dayOfMonth'] as num?)?.toInt() ?? 1;
      if (dom < 1 || dom > 31) {
        throw const FormatException('每月几号必须是 1 到 31');
      }
      final out = <DateTime>[];
      var year = now.year;
      var month = now.month;
      var guard = 0;
      while (out.length < horizon && guard++ < horizon * 14 + 30) {
        // 该月没有这一天 ⇒ 跳到下个月（不许静默挤到 28 号）
        final lastDay = DateTime(year, month + 1, 0).day;
        if (dom <= lastDay) {
          final cand = DateTime(year, month, dom, at.$1, at.$2);
          if (cand.isAfter(now)) out.add(cand);
        }
        month++;
        if (month > 12) {
          month = 1;
          year++;
        }
      }
      return out;

    default: // interval
      final minutes = (task['intervalMinutes'] as num?)?.toInt() ?? 0;
      if (minutes <= 0) {
        throw const FormatException('间隔必须是正整数分钟');
      }
      final step = Duration(minutes: minutes);
      return [for (var i = 1; i <= horizon; i++) now.add(step * i)];
  }
}

/// `"HH:mm"` → (hour, minute)。非法抛 [FormatException]。
(int, int) _parseTimeOfDay(Object? raw) {
  final s = (raw as String?)?.trim() ?? '';
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s);
  if (m == null) {
    throw const FormatException('时间格式应为 HH:mm（例如 09:30）');
  }
  final hour = int.parse(m.group(1)!);
  final minute = int.parse(m.group(2)!);
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    throw const FormatException('时间超出范围（小时 0-23，分钟 0-59）');
  }
  return (hour, minute);
}
/// 列表里显示的人话（2026-12-02 用户定的任务模型）。
///
/// 例：`每天 09:30` / `每周日 08:00` / `每月 1 号 07:00` / `每 30 分钟`；
/// 有有效期时追加 `· 至 YYYY-MM-DD`。
String automationScheduleLabel(Map<String, dynamic> task) {
  final schedule = (task['schedule'] as String?) ?? 'interval';
  const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
  String base;
  switch (schedule) {
    case 'daily':
      base = '每天 ${task['timeOfDay'] ?? '?'}';
    case 'weekly':
      final w = (task['weekday'] as num?)?.toInt() ?? 1;
      final label = (w >= 1 && w <= 7) ? weekdays[w - 1] : '?';
      base = '每周$label ${task['timeOfDay'] ?? '?'}';
    case 'monthly':
      base = '每月 ${task['dayOfMonth'] ?? '?'} 号 ${task['timeOfDay'] ?? '?'}';
    case 'cron':
      base = 'cron ${task['cron'] ?? ''}'.trim();
    default:
      base = '每 ${task['intervalMinutes'] ?? '?'} 分钟';
  }
  final endMs = (task['endAtMs'] as num?)?.toInt() ?? 0;
  if (endMs > 0) {
    final d = DateTime.fromMillisecondsSinceEpoch(endMs);
    base =
        '$base · 至 ${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
  return base;
}