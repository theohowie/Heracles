// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一下拉框父组件**：[HDropdown]。
//
// 外观与 [HTextField] 完全对齐（固定高 48、圆角 HRadius.md、标签在框上方、
// 展开态边框切 h.text 并平滑旋转右侧箭头）；点击弹出统一上拉单选抽屉
// [showHRadioListSheet]（不引入系统 PopupMenu / DropdownButton）。

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/cupertino_kit.dart';
import '../h_text_field.dart';
import 'h_button.dart';
import 'h_option_list.dart';

/// 统一下拉选择框。
class HDropdown<T> extends StatefulWidget {
  const HDropdown({
    super.key,
    required this.options,
    required this.value,
    required this.labelOf,
    required this.onChanged,
    this.subtitleOf,
    this.label,
    this.hint,
    this.sheetTitle,
    this.prefixIcon,
    this.enabled = true,
    this.radius = HRadius.md,
  });

  final List<T> options;
  final T? value;
  final String Function(T) labelOf;
  final String? Function(T)? subtitleOf;
  final ValueChanged<T>? onChanged;

  /// 字段标题（渲染在下拉框上方，与 [HTextField.label] 一致）。
  final String? label;

  /// 未选中时的占位文本。
  final String? hint;

  /// 弹出的单选抽屉标题（默认取 [label]）。
  final String? sheetTitle;

  final Widget? prefixIcon;
  final bool enabled;
  final double radius;

  @override
  State<HDropdown<T>> createState() => _HDropdownState<T>();
}

class _HDropdownState<T> extends State<HDropdown<T>> {
  bool _open = false;

  Future<void> _handleTap() async {
    if (!widget.enabled || widget.onChanged == null || widget.options.isEmpty) {
      return;
    }
    setState(() => _open = true);
    try {
      final picked = await showHRadioListSheet<T>(
        context,
        title: widget.sheetTitle ?? widget.label ?? '',
        options: widget.options,
        current: widget.value,
        labelOf: widget.labelOf,
        subtitleOf: widget.subtitleOf,
      );
      if (picked != null && picked != widget.value) {
        widget.onChanged?.call(picked);
      }
    } finally {
      if (mounted) setState(() => _open = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final active = widget.enabled && widget.onChanged != null;
    final hasValue = widget.value != null;
    final displayText =
        hasValue ? widget.labelOf(widget.value as T) : (widget.hint ?? '');
    final radius = BorderRadius.circular(widget.radius);

    final box = HPressable(
      borderRadius: radius,
      enabled: active,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active ? _handleTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          height: kHFieldHeight,
          padding: const EdgeInsets.symmetric(horizontal: HSpace.md),
          decoration: BoxDecoration(
            color: active ? h.surface : h.surfaceAlt,
            borderRadius: radius,
            border: Border.all(
              color: !active ? h.border : (_open ? h.text : h.border),
              width: _open ? 1.6 : 1,
            ),
            boxShadow: _open && active
                ? [
                    BoxShadow(
                      color: h.text.withValues(alpha: 0.07),
                      blurRadius: 14,
                      spreadRadius: 1,
                    ),
                  ]
                : const <BoxShadow>[],
          ),
          child: Row(
            children: [
              if (widget.prefixIcon != null) ...[
                widget.prefixIcon!,
                const SizedBox(width: HSpace.sm),
              ],
              Expanded(
                child: Text(
                  displayText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: hasValue
                        ? (active ? h.text : h.textDim)
                        : h.textFaint,
                  ),
                ),
              ),
              const SizedBox(width: HSpace.sm),
              AnimatedRotation(
                turns: _open ? 0.5 : 0.0,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: Icon(
                  AppIcons.chevronDown,
                  size: 17,
                  color: active ? h.textDim : h.textFaint,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final label = widget.label;
    if (label == null || label.trim().isEmpty) return box;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            label,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w500,
              color: active ? h.textDim : h.textFaint,
            ),
          ),
        ),
        box,
      ],
    );
  }
}
