// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一输入框**（2026-11-27）。
//
// 设计语言（用户三轮要求叠加后的定稿）：
// 1. **有边框 + 聚焦动效**：圆角描边；聚焦时边框加粗变主色 + 柔和光晕，
//    180ms 过渡（不再是「一条线」）。
// 2. **高度统一**：单行框一律 [kHFieldHeight]；只有内容真的多了（多行 /
//    长文本换行）才往上长 —— 不让一行输入框因为别的原因忽然变高变矮。
// 3. **标题在框上方**：`label` 渲染在输入框**外面**的上一行（固定标题），
//    框内空着时显示的是 `hint` 提示该怎么填。
// 4. 只用两级字号（kBodySize），不写小字、不写说明性文案。

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';

/// 单行输入框的统一高度（dp）。
///
/// 为什么是 48：≥ 44 的最小点击目标（kMinTapTarget），且在 411dp 宽屏上
/// 一屏能放下 5–6 个表单字段 —— 再高就变成"每屏只能填两格"。
const double kHFieldHeight = 48.0;

/// 全 App 通用的「填写类」输入框。
///
/// 用法与 `TextField` 基本一致，但**不要**再传 `InputDecoration`（本组件自己画框）。
class HTextField extends StatefulWidget {
  const HTextField({
    super.key,
    this.controller,
    this.label,
    this.hint,
    this.initialValue,
    this.enabled = true,
    this.obscureText = false,
    this.maxLines = 1,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.suffix,
    this.prefixIcon,
    this.autofocus = false,
    this.readOnly = false,
    this.onTap,
    this.errorText,
    this.showClearButton = false,
    this.radius = HRadius.md,
  });

  final TextEditingController? controller;

  /// 标题（渲染在输入框**上方**，不是框内浮动标签）。
  final String? label;

  /// 框内提示（为空时显示，说明这一格该怎么填）。
  final String? hint;

  final String? initialValue;
  final bool enabled;
  final bool obscureText;

  /// 1 = 单行（固定高度）；>1 或 null = 可换行（随内容长高）。
  final int? maxLines;

  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffix;
  final Widget? prefixIcon;
  final bool autofocus;
  final bool readOnly;
  final VoidCallback? onTap;

  /// 可选校验错误文案（非空时边框变语义红并在下方显示错误）。
  final String? errorText;

  /// 为 true 且内容非空时，自动在右侧展示清空按钮。
  final bool showClearButton;

  /// 圆角半径（搜索框常用 [HRadius.pill]，表单用 [HRadius.md]）。
  final double radius;

  /// 创建统一输入框的状态对象。
  @override
  State<HTextField> createState() => _HTextFieldState();
}

class _HTextFieldState extends State<HTextField> {
  late final FocusNode _focus = FocusNode()
    ..addListener(() {
      if (mounted) setState(() {});
    });
  late final TextEditingController _ownController;

  /// 初始化内部文本控制器及初始值。
  @override
  void initState() {
    super.initState();
    _ownController = TextEditingController(text: widget.initialValue ?? '');
  }

  /// 释放焦点节点与内部文本控制器。
  @override
  void dispose() {
    _focus.dispose();
    _ownController.dispose();
    super.dispose();
  }

  /// 构建带标题、聚焦边框动效、清空按钮与错误提示的输入框。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final focused = _focus.hasFocus;
    final controller = widget.controller ?? _ownController;
    final singleLine = widget.maxLines == 1;
    final label = widget.label;
    final hasError = widget.errorText != null && widget.errorText!.isNotEmpty;
    final errColor = HColors.errorOn(h.dark);

    // ★ 动效：聚焦时边框变主色、宽度 1→1.6、加一层柔和光晕，180ms 过渡；
    //   校验失败时切语义红描边；禁用态降对比度。
    final box = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      constraints: singleLine
          // 单行：**固定高度**（统一外观）。
          ? const BoxConstraints.tightFor(height: kHFieldHeight)
          // 多行：给最小高度，内容多了自然长高。
          : const BoxConstraints(minHeight: kHFieldHeight),
      padding: EdgeInsets.symmetric(
        horizontal: HSpace.md,
        // 单行的高度由 constraints 决定，内部不再加竖向 padding（否则溢出）；
        // 多行需要内边距，否则文字贴边。
        vertical: singleLine ? 0 : 12,
      ),
      decoration: BoxDecoration(
        color: widget.enabled ? h.surface : h.surfaceAlt,
        borderRadius: BorderRadius.circular(widget.radius),
        border: Border.all(
          color: !widget.enabled
              ? h.border
              : (hasError ? errColor : (focused ? h.text : h.border)),
          width: focused || hasError ? 1.6 : 1,
        ),
        boxShadow: focused && widget.enabled
            ? [
                BoxShadow(
                  color: (hasError ? errColor : h.text).withValues(alpha: 0.07),
                  blurRadius: 14,
                  spreadRadius: 1,
                ),
              ]
            : const <BoxShadow>[],
      ),
      child: Row(
        crossAxisAlignment:
            singleLine ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          if (widget.prefixIcon != null) ...[
            widget.prefixIcon!,
            const SizedBox(width: HSpace.sm),
          ],
          Expanded(
            child: TextField(
              focusNode: _focus,
              controller: controller,
              enabled: widget.enabled,
              readOnly: widget.readOnly,
              onTap: widget.onTap,
              obscureText: widget.obscureText,
              maxLines: widget.maxLines,
              keyboardType: widget.keyboardType,
              textInputAction: widget.textInputAction,
              autofocus: widget.autofocus,
              onChanged: (v) {
                if (widget.showClearButton && mounted) setState(() {});
                widget.onChanged?.call(v);
              },
              onSubmitted: widget.onSubmitted,
              style: TextStyle(
                fontSize: kBodySize,
                height: 1.45,
                color: widget.enabled ? h.text : h.textDim,
              ),
              cursorColor: h.text,
              decoration: InputDecoration(
                // 边框由外层 AnimatedContainer 画（否则两条框）。
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                isCollapsed: true,
                // ★ 框内空着时显示 hint（提示该怎么填）；标题在框上方。
                hintText: widget.hint,
                hintStyle: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
            ),
          ),
          if (widget.showClearButton &&
              widget.enabled &&
              controller.text.isNotEmpty) ...[
            const SizedBox(width: HSpace.xs),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                controller.clear();
                setState(() {});
                widget.onChanged?.call('');
              },
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(AppIcons.close, size: 16, color: h.textFaint),
              ),
            ),
          ],
          if (widget.suffix != null) ...[
            const SizedBox(width: HSpace.sm),
            widget.suffix!,
          ],
        ],
      ),
    );

    if ((label == null || label.trim().isEmpty) && !hasError) return box;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null && label.trim().isNotEmpty)
          // ★ 标题在输入框**上方**（固定标题，不随聚焦浮动）。
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(
              label,
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w500,
                color: widget.enabled ? h.textDim : h.textFaint,
              ),
            ),
          ),
        box,
        if (hasError)
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 6),
            child: Text(
              widget.errorText!,
              style: TextStyle(fontSize: kBodySize, color: errColor),
            ),
          ),
      ],
    );
  }
}
