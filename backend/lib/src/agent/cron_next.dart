// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **Cron 下次触发时间（AUTO-01，2026-11-17）**
//
// 5 字段标准 cron：`分 时 日 月 周`。支持 `*`、`n`、`a-b`、`*/n`、`a,b`。
//
// ## 为什么放在 backend 纯 Dart
//
// 宿主要么在 Kotlin 里再写一遍（两份真相、两边都要测），要么把"下次该跑的时间"
// 算好交给它。后者只有一个实现、可在 PC 上毫秒级测试 —— 选后者。
//
// ## 语义（与常见 cron 一致）
//
// · 周：`0` 与 `7` 都表示周日；
// · 日与周**同时受限**时，按标准是"任一匹配即可"（OR）；只有一个受限则看那个；
// · 找不到（表达式非法/永不匹配）⇒ 返回 `null`，**不猜**。
//
// ## 性能
//
// 按"月 → 日 → 时 → 分"逐级跳转；逐分钟暴力扫描 400 天要 ~2 秒，
// 跳转后永不匹配的表达式也能在毫秒级返回 null。
library;

/// 解析后的 cron。
class CronExpression {
  CronExpression._({
    required this.minutes,
    required this.hours,
    required this.daysOfMonth,
    required this.months,
    required this.daysOfWeek,
    required this.domRestricted,
    required this.dowRestricted,
  });

  final Set<int> minutes;
  final Set<int> hours;
  final Set<int> daysOfMonth;
  final Set<int> months;
  final Set<int> daysOfWeek; // 0=周日 … 6=周六
  final bool domRestricted;
  final bool dowRestricted;

  /// 解析失败抛 [FormatException]（调用方负责转成人话）。
  factory CronExpression.parse(String raw) {
    final parts = raw.trim().split(RegExp(r'\s+'));
    if (parts.length != 5) {
      throw FormatException('cron 必须是 5 段（分 时 日 月 周），收到 ${parts.length} 段');
    }
    final minutes = _field(parts[0], 0, 59, name: '分');
    final hours = _field(parts[1], 0, 23, name: '时');
    final dom = _field(parts[2], 1, 31, name: '日');
    final months = _field(parts[3], 1, 12, name: '月');
    final dowRaw = _field(parts[4], 0, 7, name: '周');
    final dow = <int>{for (final d in dowRaw) d == 7 ? 0 : d};

    return CronExpression._(
      minutes: minutes,
      hours: hours,
      daysOfMonth: dom,
      months: months,
      daysOfWeek: dow,
      domRestricted: parts[2].trim() != '*',
      dowRestricted: parts[4].trim() != '*',
    );
  }

  /// 解析单个 cron 字段（支持 `*`、范围、步长与逗号列表）。
  static Set<int> _field(String token, int min, int max, {required String name}) {
    final out = <int>{};
    for (final part in token.split(',')) {
      final t = part.trim();
      if (t.isEmpty) throw FormatException('$name 字段为空');
      if (t == '*') {
        for (var v = min; v <= max; v++) {
          out.add(v);
        }
        continue;
      }
      final stepSplit = t.split('/');
      if (stepSplit.length == 2) {
        final base = stepSplit[0].trim();
        final step = int.tryParse(stepSplit[1]);
        if (step == null || step <= 0) throw FormatException('$name 的步长非法：$t');
        final range = base == '*' ? [min, max] : _range(base, min, max, name);
        for (var v = range[0]; v <= range[1]; v += step) {
          out.add(v);
        }
        continue;
      }
      final range = _range(t, min, max, name);
      for (var v = range[0]; v <= range[1]; v++) {
        out.add(v);
      }
    }
    if (out.isEmpty) throw FormatException('$name 字段没有可用取值：$token');
    return out;
  }

  /// 解析单个取值或 `a-b` 起止范围并校验边界。
  static List<int> _range(String t, int min, int max, String name) {
    final dash = t.split('-');
    if (dash.length == 1) {
      final v = int.tryParse(t);
      if (v == null || v < min || v > max) throw FormatException('$name 取值越界：$t');
      return [v, v];
    }
    if (dash.length == 2) {
      final a = int.tryParse(dash[0]);
      final b = int.tryParse(dash[1]);
      if (a == null || b == null || a < min || b > max || a > b) {
        throw FormatException('$name 范围非法：$t');
      }
      return [a, b];
    }
    throw FormatException('$name 字段写法不支持：$t');
  }

  /// 只判"日期维度"（月 + 日/周），供跳转优化用。
  bool matchesDay(DateTime t) {
    if (!months.contains(t.month)) return false;
    final domOk = daysOfMonth.contains(t.day);
    final dowOk = daysOfWeek.contains(t.weekday % 7);
    if (domRestricted && dowRestricted) return domOk || dowOk;
    if (domRestricted) return domOk;
    if (dowRestricted) return dowOk;
    return true;
  }

  /// 判断给定时间是否完全匹配该 cron 表达式。
  bool matches(DateTime t) =>
      matchesDay(t) && hours.contains(t.hour) && minutes.contains(t.minute);
}

/// 严格**晚于** [after] 的下一次触发时间；找不到返回 `null`。
DateTime? nextCronTime(String expression, DateTime after, {int maxDays = 400}) {
  final cron = CronExpression.parse(expression);
  var t = DateTime(after.year, after.month, after.day, after.hour, after.minute)
      .add(const Duration(minutes: 1));
  final limit = t.add(Duration(days: maxDays));
  while (t.isBefore(limit)) {
    if (!cron.months.contains(t.month)) {
      t = DateTime(t.year, t.month + 1, 1);
      continue;
    }
    if (!cron.matchesDay(t)) {
      t = DateTime(t.year, t.month, t.day + 1);
      continue;
    }
    if (!cron.hours.contains(t.hour)) {
      t = DateTime(t.year, t.month, t.day, t.hour + 1);
      continue;
    }
    if (!cron.minutes.contains(t.minute)) {
      t = DateTime(t.year, t.month, t.day, t.hour, t.minute + 1);
      continue;
    }
    return t;
  }
  return null;
}