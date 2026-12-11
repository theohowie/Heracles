// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **气泡通知**（委托给统一父组件 [HToast] / [showHToast]）。

import 'package:flutter/material.dart';

import 'h_ui/h_toast.dart';

/// 气泡语义（决定配色与图标）。
enum HBubbleNoticeKind { info, success, error }

/// 气泡出现在屏幕的位置。
enum HBubblePlacement {
  /// 顶部（状态栏下方）—— **错误/警告**用这里，用户一定看得见。
  top,

  /// 底部（输入区上方 / 键盘上方）—— 轻提示沿用旧位置。
  bottom,
}

/// 将气泡通知语义映射为统一的 [HToastKind]。
HToastKind _mapKind(HBubbleNoticeKind kind) => switch (kind) {
      HBubbleNoticeKind.info => HToastKind.info,
      HBubbleNoticeKind.success => HToastKind.success,
      HBubbleNoticeKind.error => HToastKind.error,
    };

/// 将气泡展示位置映射为统一的 [HToastPlacement]。
HToastPlacement _mapPlacement(HBubblePlacement placement) => switch (placement) {
      HBubblePlacement.top => HToastPlacement.top,
      HBubblePlacement.bottom => HToastPlacement.bottom,
    };

/// **气泡本体**（委托给统一 [HToast]）。
class HBubbleNotice extends StatelessWidget {
  const HBubbleNotice({
    super.key,
    required this.message,
    this.kind = HBubbleNoticeKind.info,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.maxWidth = 420,
  });

  final String message;
  final HBubbleNoticeKind kind;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final double maxWidth;

  /// 构建委托给 [HToast] 的气泡通知视图。
  @override
  Widget build(BuildContext context) {
    return HToast(
      message: message,
      kind: _mapKind(kind),
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
      maxWidth: maxWidth,
    );
  }
}

/// **弹一条气泡通知**（委托给统一 [showHToast]）。
void showHBubbleNotice(
  BuildContext context,
  String message, {
  HBubbleNoticeKind kind = HBubbleNoticeKind.info,
  HBubblePlacement placement = HBubblePlacement.top,
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(milliseconds: 3200),
}) {
  showHToast(
    context,
    message,
    kind: _mapKind(kind),
    placement: _mapPlacement(placement),
    icon: icon,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
    customContent: HBubbleNotice(
      message: message,
      kind: kind,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
    ),
  );
}
