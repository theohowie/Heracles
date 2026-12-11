// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **单选列表框 & 复选列表框父组件**：
// · [HRadioOptionCard] / [HRadioList] / [showHRadioListSheet]
// · [HCheckOptionCard] / [HCheckList] / [showHCheckListSheet]
//
// 统一边框卡片语言（圆角 18、边框 2、内距 16×14、选中 = h.text 边框 + h.bg 底色、
// 按压走 [HPressable] 弹簧微缩），只用两级字号（kBodySize / kTitleSize）。

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/cupertino_kit.dart';
import 'h_button.dart';
import 'h_sheet.dart';

/// 单选边框选项卡。
class HRadioOptionCard extends StatelessWidget {
  const HRadioOptionCard({
    super.key,
    required this.selected,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.onTap,
    this.enabled = true,
  });

  final bool selected;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  /// 构建带单选圆点与按压反馈的选项卡。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final active = enabled && onTap != null;
    final radius = BorderRadius.circular(18);
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: HPressable(
        borderRadius: radius,
        enabled: active,
        child: GestureDetector(
          onTap: active ? onTap : null,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: selected ? h.bg : Colors.transparent,
              border: Border.all(
                color: selected ? h.text : h.border,
                width: 2,
              ),
              borderRadius: radius,
            ),
            child: Row(
              crossAxisAlignment: subtitle != null && subtitle!.isNotEmpty
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Container(
                  width: 22,
                  height: 22,
                  margin: EdgeInsets.only(
                      top: subtitle != null && subtitle!.isNotEmpty ? 1 : 0),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected ? h.text : h.border,
                      width: 2,
                    ),
                  ),
                  child: Center(
                    child: AnimatedScale(
                      scale: selected ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutBack,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: h.text,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w600,
                          color: h.text,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.textFaint,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 10),
                  trailing!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 单选列表框父组件。
class HRadioList<T> extends StatelessWidget {
  const HRadioList({
    super.key,
    required this.options,
    required this.value,
    required this.labelOf,
    required this.onChanged,
    this.subtitleOf,
    this.trailingOf,
    this.spacing = HSpace.sm,
  });

  final List<T> options;
  final T? value;
  final String Function(T) labelOf;
  final String? Function(T)? subtitleOf;
  final Widget? Function(T)? trailingOf;
  final ValueChanged<T> onChanged;
  final double spacing;

  /// 构建垂直排列的单选选项卡列表。
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) SizedBox(height: spacing),
          HRadioOptionCard(
            selected: options[i] == value,
            title: labelOf(options[i]),
            subtitle: subtitleOf?.call(options[i]),
            trailing: trailingOf?.call(options[i]),
            onTap: () => onChanged(options[i]),
          ),
        ],
      ],
    );
  }
}

/// 弹出统一单选列表抽屉（点选即生效并关闭）。
Future<T?> showHRadioListSheet<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required T? current,
  required String Function(T) labelOf,
  String? Function(T)? subtitleOf,
  Widget? Function(T)? trailingOf,
}) {
  return showHSheet<T>(
    context,
    title: title,
    builder: (sheetCtx) => HRadioList<T>(
      options: options,
      value: current,
      labelOf: labelOf,
      subtitleOf: subtitleOf,
      trailingOf: trailingOf,
      onChanged: (v) => Navigator.of(sheetCtx).pop(v),
    ),
  );
}

/// 复选边框选项卡。
class HCheckOptionCard extends StatelessWidget {
  const HCheckOptionCard({
    super.key,
    required this.checked,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.onChanged,
    this.enabled = true,
  });

  final bool checked;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  /// 构建带勾选框与按压反馈的复选选项卡。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final active = enabled && onChanged != null;
    final radius = BorderRadius.circular(18);
    final checkFg = h.dark ? const Color(0xFF0A0A0B) : Colors.white;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: HPressable(
        borderRadius: radius,
        enabled: active,
        child: GestureDetector(
          onTap: active ? () => onChanged!(!checked) : null,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: checked ? h.bg : Colors.transparent,
              border: Border.all(
                color: checked ? h.text : h.border,
                width: 2,
              ),
              borderRadius: radius,
            ),
            child: Row(
              crossAxisAlignment: subtitle != null && subtitle!.isNotEmpty
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 22,
                  height: 22,
                  margin: EdgeInsets.only(
                      top: subtitle != null && subtitle!.isNotEmpty ? 1 : 0),
                  decoration: BoxDecoration(
                    color: checked ? h.text : Colors.transparent,
                    border: Border.all(
                      color: checked ? h.text : h.border,
                      width: 2,
                    ),
                    borderRadius: BorderRadius.circular(HRadius.sm),
                  ),
                  child: Center(
                    child: AnimatedScale(
                      scale: checked ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutBack,
                      child: Icon(AppIcons.check, size: 14, color: checkFg),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w600,
                          color: h.text,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.textFaint,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 10),
                  trailing!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 复选列表框父组件。
class HCheckList<T> extends StatelessWidget {
  const HCheckList({
    super.key,
    required this.options,
    required this.selectedValues,
    required this.labelOf,
    required this.onChanged,
    this.subtitleOf,
    this.trailingOf,
    this.spacing = HSpace.sm,
  });

  final List<T> options;
  final Set<T> selectedValues;
  final String Function(T) labelOf;
  final String? Function(T)? subtitleOf;
  final Widget? Function(T)? trailingOf;
  final ValueChanged<Set<T>> onChanged;
  final double spacing;

  /// 构建垂直排列的复选选项卡列表。
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) SizedBox(height: spacing),
          HCheckOptionCard(
            checked: selectedValues.contains(options[i]),
            title: labelOf(options[i]),
            subtitle: subtitleOf?.call(options[i]),
            trailing: trailingOf?.call(options[i]),
            onChanged: (next) {
              final updated = Set<T>.from(selectedValues);
              if (next) {
                updated.add(options[i]);
              } else {
                updated.remove(options[i]);
              }
              onChanged(updated);
            },
          ),
        ],
      ],
    );
  }
}

/// 弹出统一复选列表抽屉（底部配并排等宽「取消 / 确定」按钮）。
Future<Set<T>?> showHCheckListSheet<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required Set<T> initialValues,
  required String Function(T) labelOf,
  String? Function(T)? subtitleOf,
  String cancelLabel = '取消',
  String confirmLabel = '确定',
}) {
  return showModalBottomSheet<Set<T>>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _HCheckListSheetBody<T>(
      title: title,
      options: options,
      initialValues: initialValues,
      labelOf: labelOf,
      subtitleOf: subtitleOf,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
    ),
  );
}

class _HCheckListSheetBody<T> extends StatefulWidget {
  const _HCheckListSheetBody({
    required this.title,
    required this.options,
    required this.initialValues,
    required this.labelOf,
    required this.subtitleOf,
    required this.cancelLabel,
    required this.confirmLabel,
  });

  final String title;
  final List<T> options;
  final Set<T> initialValues;
  final String Function(T) labelOf;
  final String? Function(T)? subtitleOf;
  final String cancelLabel;
  final String confirmLabel;

  /// 创建复选列表抽屉内容区的状态对象。
  @override
  State<_HCheckListSheetBody<T>> createState() => _HCheckListSheetBodyState<T>();
}

class _HCheckListSheetBodyState<T> extends State<_HCheckListSheetBody<T>> {
  late Set<T> _selected = Set<T>.from(widget.initialValues);

  /// 构建包含复选列表与底部取消/确定按钮的抽屉内容。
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
            onPressed: () => Navigator.of(context).pop(_selected),
          ),
        ],
      ),
      child: HCheckList<T>(
        options: widget.options,
        selectedValues: _selected,
        labelOf: widget.labelOf,
        subtitleOf: widget.subtitleOf,
        onChanged: (next) => setState(() => _selected = next),
      ),
    );
  }
}
