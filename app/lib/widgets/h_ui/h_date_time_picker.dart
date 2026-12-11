// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一日期 & 时间选择器父组件**：
// · 日期：[HDatePicker] / [showHDatePicker] / [HDateField]
// · 时间：[HTimePicker] / [showHTimePicker] / [HTimeField]
//
// 均封装在统一上拉抽屉 [HSheet] 中，底部配并排等宽「取消 / 确定」[HButtonRow]，
// 严守黑白/主题色板与两级字号（kTitleSize / kBodySize）。

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/cupertino_kit.dart';
import '../h_text_field.dart';
import 'h_button.dart';
import 'h_sheet.dart';

/// 格式化日期为 `YYYY-MM-DD`。
String formatHDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// 格式化时间为 `HH:mm`。
String formatHTime(TimeOfDay time) =>
    '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}';

/// 解析 `YYYY-MM-DD` 字符串，不合法返回 null。
DateTime? tryParseHDate(String raw) {
  final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(raw.trim());
  if (m == null) return null;
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  final dt = DateTime(y, mo, d);
  if (dt.year != y || dt.month != mo || dt.day != d) return null;
  return dt;
}

/// 解析 `HH:mm` 字符串，不合法返回 null。
TimeOfDay? tryParseHTime(String raw) {
  final m = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$').firstMatch(raw.trim());
  if (m == null) return null;
  return TimeOfDay(
    hour: int.parse(m.group(1)!),
    minute: int.parse(m.group(2)!),
  );
}

// ============================================================================
// 日期选择器
// ============================================================================

/// 嵌入式日历日期选择器。
class HDatePicker extends StatefulWidget {
  const HDatePicker({
    super.key,
    required this.selectedDate,
    required this.onChanged,
    this.firstDate,
    this.lastDate,
  });

  final DateTime selectedDate;
  final ValueChanged<DateTime> onChanged;
  final DateTime? firstDate;
  final DateTime? lastDate;

  /// 创建嵌入式日历日期选择器的状态对象。
  @override
  State<HDatePicker> createState() => _HDatePickerState();
}

class _HDatePickerState extends State<HDatePicker> {
  late DateTime _month;

  /// 初始化当前展示的月份为已选日期所在月。
  @override
  void initState() {
    super.initState();
    _month = DateTime(widget.selectedDate.year, widget.selectedDate.month);
  }

  /// 外部选中年月变化时同步更新当前展示月份。
  @override
  void didUpdateWidget(HDatePicker old) {
    super.didUpdateWidget(old);
    if (old.selectedDate.year != widget.selectedDate.year ||
        old.selectedDate.month != widget.selectedDate.month) {
      _month = DateTime(widget.selectedDate.year, widget.selectedDate.month);
    }
  }

  /// 判断指定日期是否落在允许选择的起止日期范围内。
  bool _isAllowed(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    if (widget.firstDate != null) {
      final minDay = DateTime(
          widget.firstDate!.year, widget.firstDate!.month, widget.firstDate!.day);
      if (day.isBefore(minDay)) return false;
    }
    if (widget.lastDate != null) {
      final maxDay = DateTime(
          widget.lastDate!.year, widget.lastDate!.month, widget.lastDate!.day);
      if (day.isAfter(maxDay)) return false;
    }
    return true;
  }

  /// 按指定偏移量切换当前展示的月份。
  void _stepMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
    });
  }

  /// 构建含月份切换、星期头与日期网格的日历视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final now = DateTime.now();
    final firstOfMonth = DateTime(_month.year, _month.month, 1);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    // 周一 = 0 … 周日 = 6
    final leadingBlanks = (firstOfMonth.weekday - 1) % 7;
    final totalCells = leadingBlanks + daysInMonth;
    final rows = (totalCells / 7).ceil();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 月份导航行
        Row(
          children: [
            HIconButton(
              key: const Key('h-date-prev-month'),
              icon: AppIcons.back,
              variant: HIconButtonVariant.tinted,
              size: 36,
              iconSize: 18,
              onPressed: () => _stepMonth(-1),
            ),
            Expanded(
              child: Text(
                '${_month.year} 年 ${_month.month.toString().padLeft(2, '0')} 月',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.text,
                ),
              ),
            ),
            HIconButton(
              key: const Key('h-date-next-month'),
              icon: AppIcons.chevronRight,
              variant: HIconButtonVariant.tinted,
              size: 36,
              iconSize: 18,
              onPressed: () => _stepMonth(1),
            ),
          ],
        ),
        const SizedBox(height: HSpace.md),
        // 星期头
        Row(
          children: [
            for (final w in weekdays)
              Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w500,
                      color: h.textFaint,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: HSpace.sm),
        // 日期网格
        for (var r = 0; r < rows; r++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                for (var c = 0; c < 7; c++)
                  Expanded(
                    child: Builder(
                      builder: (_) {
                        final idx = r * 7 + c;
                        final dayNum = idx - leadingBlanks + 1;
                        if (dayNum < 1 || dayNum > daysInMonth) {
                          return const SizedBox(height: 40);
                        }
                        final date = DateTime(_month.year, _month.month, dayNum);
                        final allowed = _isAllowed(date);
                        final isSelected =
                            date.year == widget.selectedDate.year &&
                                date.month == widget.selectedDate.month &&
                                date.day == widget.selectedDate.day;
                        final isToday = date.year == now.year &&
                            date.month == now.month &&
                            date.day == now.day;
                        return Center(
                          child: HPressable(
                            enabled: allowed,
                            borderRadius: BorderRadius.circular(HRadius.pill),
                            child: GestureDetector(
                              key: Key('h-date-day-$dayNum'),
                              behavior: HitTestBehavior.opaque,
                              onTap:
                                  allowed ? () => widget.onChanged(date) : null,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                width: 38,
                                height: 38,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isSelected ? h.text : Colors.transparent,
                                  shape: BoxShape.circle,
                                  border: isToday && !isSelected
                                      ? Border.all(color: h.text, width: 1.5)
                                      : null,
                                ),
                                child: Text(
                                  '$dayNum',
                                  style: TextStyle(
                                    fontSize: kBodySize,
                                    fontWeight: isSelected || isToday
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: !allowed
                                        ? h.textFaint.withValues(alpha: 0.4)
                                        : (isSelected ? h.bg : h.text),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 弹出统一日期选择抽屉。
Future<DateTime?> showHDatePicker(
  BuildContext context, {
  DateTime? initialDate,
  DateTime? firstDate,
  DateTime? lastDate,
  String title = '选择日期',
  String cancelLabel = '取消',
  String confirmLabel = '确定',
}) {
  final init = initialDate ?? DateTime.now();
  return showModalBottomSheet<DateTime>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _HDatePickerSheet(
      title: title,
      initialDate: init,
      firstDate: firstDate,
      lastDate: lastDate,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
    ),
  );
}

class _HDatePickerSheet extends StatefulWidget {
  const _HDatePickerSheet({
    required this.title,
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
    required this.cancelLabel,
    required this.confirmLabel,
  });

  final String title;
  final DateTime initialDate;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final String cancelLabel;
  final String confirmLabel;

  /// 创建日期选择抽屉内部状态对象。
  @override
  State<_HDatePickerSheet> createState() => _HDatePickerSheetState();
}

class _HDatePickerSheetState extends State<_HDatePickerSheet> {
  late DateTime _picked = widget.initialDate;

  /// 构建包含日历和底部确认操作栏的日期选择抽屉。
  @override
  Widget build(BuildContext context) {
    return HSheet(
      title: widget.title,
      maxHeightFactor: 0.78,
      footer: HButtonRow(
        children: [
          HButton(
            label: widget.cancelLabel,
            variant: HButtonVariant.secondary,
            onPressed: () => Navigator.of(context).pop(),
          ),
          HButton(
            label: widget.confirmLabel,
            variant: HButtonVariant.primary,
            onPressed: () => Navigator.of(context).pop(_picked),
          ),
        ],
      ),
      child: HDatePicker(
        selectedDate: _picked,
        firstDate: widget.firstDate,
        lastDate: widget.lastDate,
        onChanged: (d) => setState(() => _picked = d),
      ),
    );
  }
}

/// 日期选择输入框（外观与 [HTextField] 统一，点按弹出 [showHDatePicker]）。
class HDateField extends StatelessWidget {
  const HDateField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.hint = '选择日期',
    this.firstDate,
    this.lastDate,
    this.clearable = false,
    this.enabled = true,
  });

  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final String? label;
  final String hint;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final bool clearable;
  final bool enabled;

  /// 构建日期选择输入框及其可选标题与清除按钮。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final radius = BorderRadius.circular(HRadius.md);
    final box = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () async {
                final picked = await showHDatePicker(
                  context,
                  initialDate: value ?? DateTime.now(),
                  firstDate: firstDate,
                  lastDate: lastDate,
                  title: label ?? '选择日期',
                );
                if (picked != null) onChanged(picked);
              }
            : null,
        child: Container(
          height: kHFieldHeight,
          padding: const EdgeInsets.symmetric(horizontal: HSpace.md),
          decoration: BoxDecoration(
            color: enabled ? h.surface : h.surfaceAlt,
            borderRadius: radius,
            border: Border.all(color: h.border),
          ),
          child: Row(
            children: [
              Icon(CupertinoIcons.calendar, size: 18, color: h.textDim),
              const SizedBox(width: HSpace.sm),
              Expanded(
                child: Text(
                  value != null ? formatHDate(value!) : hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: value != null ? h.text : h.textFaint,
                  ),
                ),
              ),
              if (clearable && value != null && enabled)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(null),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(AppIcons.close, size: 16, color: h.textFaint),
                  ),
                ),
            ],
          ),
        ),
      );

    if (label == null || label!.trim().isEmpty) return box;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            label!,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w500,
              color: enabled ? h.textDim : h.textFaint,
            ),
          ),
        ),
        box,
      ],
    );
  }
}

// ============================================================================
// 滚轮日期选择器（与 HTimePicker 同款滚轮风格）
// ============================================================================

/// 嵌入式年/月/日三列滚轮日期选择器。
class HWheelDatePicker extends StatefulWidget {
  const HWheelDatePicker({
    super.key,
    required this.selectedDate,
    required this.onChanged,
    this.firstYear = 2020,
    this.lastYear = 2035,
  });

  final DateTime selectedDate;
  final ValueChanged<DateTime> onChanged;
  final int firstYear;
  final int lastYear;

  /// 创建滚轮日期选择器的状态对象。
  @override
  State<HWheelDatePicker> createState() => _HWheelDatePickerState();
}

class _HWheelDatePickerState extends State<HWheelDatePicker> {
  late int _year;
  late int _month;
  late int _day;
  late FixedExtentScrollController _yearCtrl;
  late FixedExtentScrollController _monthCtrl;
  late FixedExtentScrollController _dayCtrl;

  /// 计算可滚动选择的年份总数。
  int get _yearCount => (widget.lastYear - widget.firstYear + 1).clamp(1, 100);

  /// 计算指定年月的总天数。
  int _daysIn(int y, int m) => DateTime(y, m + 1, 0).day;

  /// 初始化年月日选中值与三列滚轮控制器。
  @override
  void initState() {
    super.initState();
    _year = widget.selectedDate.year.clamp(widget.firstYear, widget.lastYear);
    _month = widget.selectedDate.month.clamp(1, 12);
    _day = widget.selectedDate.day.clamp(1, _daysIn(_year, _month));
    _yearCtrl = FixedExtentScrollController(initialItem: _year - widget.firstYear);
    _monthCtrl = FixedExtentScrollController(initialItem: _month - 1);
    _dayCtrl = FixedExtentScrollController(initialItem: _day - 1);
  }

  /// 释放年月日三个滚轮控制器资源。
  @override
  void dispose() {
    _yearCtrl.dispose();
    _monthCtrl.dispose();
    _dayCtrl.dispose();
    super.dispose();
  }

  /// 修正越界日期并向外部回调最新选中的日期。
  void _emit() {
    final maxD = _daysIn(_year, _month);
    if (_day > maxD) {
      _day = maxD;
      if (_dayCtrl.hasClients) _dayCtrl.jumpToItem(_day - 1);
    }
    widget.onChanged(DateTime(_year, _month, _day));
  }

  /// 构建带高亮指示框的年月日三列滚轮选择器。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    const itemExtent = 44.0;
    final dayCount = _daysIn(_year, _month);

    Widget wheel({
      required Key key,
      required FixedExtentScrollController controller,
      required int count,
      required int selectedIndex,
      required String Function(int idx) labelOf,
      required ValueChanged<int> onSelected,
    }) {
      return Expanded(
        child: ListWheelScrollView.useDelegate(
          key: key,
          controller: controller,
          itemExtent: itemExtent,
          perspective: 0.003,
          diameterRatio: 1.6,
          physics: const FixedExtentScrollPhysics(),
          onSelectedItemChanged: onSelected,
          childDelegate: ListWheelChildBuilderDelegate(
            childCount: count,
            builder: (context, index) {
              final active = index == selectedIndex;
              return Center(
                child: Text(
                  labelOf(index),
                  style: TextStyle(
                    fontSize: active ? kTitleSize : kBodySize,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active ? h.text : h.textFaint,
                  ),
                ),
              );
            },
          ),
        ),
      );
    }

    return SizedBox(
      height: itemExtent * 5,
      child: Stack(
        alignment: Alignment.center,
        children: [
          IgnorePointer(
            child: Container(
              height: itemExtent,
              decoration: BoxDecoration(
                color: h.bg,
                borderRadius: BorderRadius.circular(HRadius.md),
                border: Border.all(color: h.border),
              ),
            ),
          ),
          Row(
            children: [
              wheel(
                key: const Key('h-date-year-wheel'),
                controller: _yearCtrl,
                count: _yearCount,
                selectedIndex: _year - widget.firstYear,
                labelOf: (i) => '${widget.firstYear + i}年',
                onSelected: (i) {
                  setState(() => _year = widget.firstYear + i);
                  _emit();
                },
              ),
              wheel(
                key: const Key('h-date-month-wheel'),
                controller: _monthCtrl,
                count: 12,
                selectedIndex: _month - 1,
                labelOf: (i) => '${(i + 1).toString().padLeft(2, '0')}月',
                onSelected: (i) {
                  setState(() => _month = i + 1);
                  _emit();
                },
              ),
              wheel(
                key: const Key('h-date-day-wheel'),
                controller: _dayCtrl,
                count: dayCount,
                selectedIndex: (_day - 1).clamp(0, dayCount - 1),
                labelOf: (i) => '${(i + 1).toString().padLeft(2, '0')}日',
                onSelected: (i) {
                  setState(() => _day = i + 1);
                  _emit();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 弹出滚轮式日期选择抽屉（与 [showHTimePicker] 保持完全一致的滚轮体验）。
Future<DateTime?> showHWheelDatePicker(
  BuildContext context, {
  DateTime? initialDate,
  String title = '选择日期',
  String cancelLabel = '取消',
  String confirmLabel = '确定',
}) {
  final init = initialDate ?? DateTime.now();
  return showModalBottomSheet<DateTime>(
    context: context,
    enableDrag: false,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) {
      var picked = init;
      return StatefulBuilder(
        builder: (ctx, setSheetState) => HSheet(
          title: title,
          maxHeightFactor: 0.65,
          footer: HButtonRow(
            children: [
              HButton(
                label: cancelLabel,
                variant: HButtonVariant.secondary,
                onPressed: () => Navigator.of(sheetCtx).pop(),
              ),
              HButton(
                label: confirmLabel,
                variant: HButtonVariant.primary,
                onPressed: () => Navigator.of(sheetCtx).pop(picked),
              ),
            ],
          ),
          child: HWheelDatePicker(
            selectedDate: picked,
            onChanged: (d) => setSheetState(() => picked = d),
          ),
        ),
      );
    },
  );
}

// ============================================================================
// 时间选择器
// ============================================================================

/// 嵌入式 24 小时滚轮时间选择器。
class HTimePicker extends StatefulWidget {
  const HTimePicker({
    super.key,
    required this.selectedTime,
    required this.onChanged,
    this.minuteInterval = 1,
  }) : assert(minuteInterval >= 1 && 60 % minuteInterval == 0);

  final TimeOfDay selectedTime;
  final ValueChanged<TimeOfDay> onChanged;
  final int minuteInterval;

  /// 创建滚轮时间选择器的状态对象。
  @override
  State<HTimePicker> createState() => _HTimePickerState();
}

class _HTimePickerState extends State<HTimePicker> {
  late FixedExtentScrollController _hourCtrl;
  late FixedExtentScrollController _minCtrl;
  late int _hour;
  late int _minIdx;

  /// 根据分钟步长计算分钟滚轮的选项总数。
  int get _minCount => 60 ~/ widget.minuteInterval;

  /// 初始化小时和分钟索引及其滚轮控制器。
  @override
  void initState() {
    super.initState();
    _hour = widget.selectedTime.hour.clamp(0, 23);
    _minIdx = (widget.selectedTime.minute ~/ widget.minuteInterval)
        .clamp(0, _minCount - 1);
    _hourCtrl = FixedExtentScrollController(initialItem: _hour);
    _minCtrl = FixedExtentScrollController(initialItem: _minIdx);
  }

  /// 释放小时和分钟滚轮控制器资源。
  @override
  void dispose() {
    _hourCtrl.dispose();
    _minCtrl.dispose();
    super.dispose();
  }

  /// 将当前滚轮选中的时分组合后回调给外部。
  void _emit() {
    widget.onChanged(
      TimeOfDay(hour: _hour, minute: _minIdx * widget.minuteInterval),
    );
  }

  /// 构建 24 小时制时分双列滚轮选择器视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    const itemExtent = 44.0;
    return SizedBox(
      height: itemExtent * 5,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 中央选中高亮带
          IgnorePointer(
            child: Container(
              height: itemExtent,
              decoration: BoxDecoration(
                color: h.bg,
                borderRadius: BorderRadius.circular(HRadius.md),
                border: Border.all(color: h.border),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: ListWheelScrollView.useDelegate(
                  key: const Key('h-time-hour-wheel'),
                  controller: _hourCtrl,
                  itemExtent: itemExtent,
                  perspective: 0.003,
                  diameterRatio: 1.5,
                  physics: const FixedExtentScrollPhysics(),
                  onSelectedItemChanged: (idx) {
                    setState(() => _hour = idx);
                    _emit();
                  },
                  childDelegate: ListWheelChildBuilderDelegate(
                    childCount: 24,
                    builder: (_, idx) {
                      final active = idx == _hour;
                      return Center(
                        child: Text(
                          idx.toString().padLeft(2, '0'),
                          style: TextStyle(
                            fontSize: active ? kTitleSize : kBodySize,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w400,
                            color: active ? h.text : h.textFaint,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              Text(
                ':',
                style: TextStyle(
                  fontSize: kTitleSize,
                  fontWeight: FontWeight.w700,
                  color: h.text,
                ),
              ),
              Expanded(
                child: ListWheelScrollView.useDelegate(
                  key: const Key('h-time-minute-wheel'),
                  controller: _minCtrl,
                  itemExtent: itemExtent,
                  perspective: 0.003,
                  diameterRatio: 1.5,
                  physics: const FixedExtentScrollPhysics(),
                  onSelectedItemChanged: (idx) {
                    setState(() => _minIdx = idx);
                    _emit();
                  },
                  childDelegate: ListWheelChildBuilderDelegate(
                    childCount: _minCount,
                    builder: (_, idx) {
                      final active = idx == _minIdx;
                      final minute = idx * widget.minuteInterval;
                      return Center(
                        child: Text(
                          minute.toString().padLeft(2, '0'),
                          style: TextStyle(
                            fontSize: active ? kTitleSize : kBodySize,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w400,
                            color: active ? h.text : h.textFaint,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 弹出统一时间选择抽屉。
Future<TimeOfDay?> showHTimePicker(
  BuildContext context, {
  TimeOfDay? initialTime,
  int minuteInterval = 1,
  String title = '选择时间',
  String cancelLabel = '取消',
  String confirmLabel = '确定',
}) {
  final init = initialTime ?? TimeOfDay.now();
  return showModalBottomSheet<TimeOfDay>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _HTimePickerSheet(
      title: title,
      initialTime: init,
      minuteInterval: minuteInterval,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
    ),
  );
}

class _HTimePickerSheet extends StatefulWidget {
  const _HTimePickerSheet({
    required this.title,
    required this.initialTime,
    required this.minuteInterval,
    required this.cancelLabel,
    required this.confirmLabel,
  });

  final String title;
  final TimeOfDay initialTime;
  final int minuteInterval;
  final String cancelLabel;
  final String confirmLabel;

  /// 创建时间选择抽屉内部状态对象。
  @override
  State<_HTimePickerSheet> createState() => _HTimePickerSheetState();
}

class _HTimePickerSheetState extends State<_HTimePickerSheet> {
  late TimeOfDay _picked = widget.initialTime;

  /// 构建包含时间滚轮和底部操作栏的时间选择抽屉。
  @override
  Widget build(BuildContext context) {
    return HSheet(
      title: widget.title,
      footer: HButtonRow(
        children: [
          HButton(
            label: widget.cancelLabel,
            variant: HButtonVariant.secondary,
            onPressed: () => Navigator.of(context).pop(),
          ),
          HButton(
            label: widget.confirmLabel,
            variant: HButtonVariant.primary,
            onPressed: () => Navigator.of(context).pop(_picked),
          ),
        ],
      ),
      child: HTimePicker(
        selectedTime: _picked,
        minuteInterval: widget.minuteInterval,
        onChanged: (t) => setState(() => _picked = t),
      ),
    );
  }
}

/// 时间选择输入框（外观与 [HTextField] 统一，点按弹出 [showHTimePicker]）。
class HTimeField extends StatelessWidget {
  const HTimeField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.hint = '选择时间',
    this.minuteInterval = 1,
    this.enabled = true,
  });

  final TimeOfDay? value;
  final ValueChanged<TimeOfDay> onChanged;
  final String? label;
  final String hint;
  final int minuteInterval;
  final bool enabled;

  /// 构建时间选择输入框及其可选标题。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final radius = BorderRadius.circular(HRadius.md);
    final box = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () async {
                final picked = await showHTimePicker(
                  context,
                  initialTime: value ?? const TimeOfDay(hour: 9, minute: 0),
                  minuteInterval: minuteInterval,
                  title: label ?? '选择时间',
                );
                if (picked != null) onChanged(picked);
              }
            : null,
        child: Container(
          height: kHFieldHeight,
          padding: const EdgeInsets.symmetric(horizontal: HSpace.md),
          decoration: BoxDecoration(
            color: enabled ? h.surface : h.surfaceAlt,
            borderRadius: radius,
            border: Border.all(color: h.border),
          ),
          child: Row(
            children: [
              Icon(AppIcons.clock, size: 18, color: h.textDim),
              const SizedBox(width: HSpace.sm),
              Expanded(
                child: Text(
                  value != null ? formatHTime(value!) : hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: value != null ? h.text : h.textFaint,
                  ),
                ),
              ),
              Icon(AppIcons.chevronDown, size: 17, color: h.textDim),
            ],
          ),
        ),
      );

    if (label == null || label!.trim().isEmpty) return box;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            label!,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w500,
              color: enabled ? h.textDim : h.textFaint,
            ),
          ),
        ),
        box,
      ],
    );
  }
}
