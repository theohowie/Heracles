// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **灵动岛展开动画父组件**：[HIslandShell]。
//
// 封装水滴式流体形变（收起胶囊 999 圆角 ↔ 展开面板 24 圆角），
// 尺寸动画走钳制曲线 [kIslandFluidSizeCurve]（防止过冲插值出负 minWidth 崩溃），
// 圆角/内边距走 [kIslandFluidCurve]（约 5% 过冲，高阻尼、不弹跳）。

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// 灵动岛水滴式流体形变曲线（约 5% 过冲，高阻尼、不弹跳）。
const Curve kIslandFluidCurve = Cubic(0.22, 1.18, 0.36, 1.0);

class _ClampedIslandFluidCurve extends Curve {
  const _ClampedIslandFluidCurve();

  @override
  double transformInternal(double t) =>
      kIslandFluidCurve.transform(t).clamp(0.0, 1.0);
}

/// 钳制版流体曲线：用于 `AnimatedSize` 等不可过冲到负值的尺寸动画。
const Curve kIslandFluidSizeCurve = _ClampedIslandFluidCurve();

/// **可复用灵动岛展开动画外壳**。
///
/// 收起态呈现长扁高对比胶囊（`minWidth: collapsedMinWidth`），
/// 展开态平滑形变为圆角面板（`maxWidth: expandedMaxWidth`），
/// 可直接包裹任意折叠/展开内容（如任务计划灵动岛、后台任务状态岛等）。
class HIslandShell extends StatelessWidget {
  const HIslandShell({
    super.key,
    required this.collapsed,
    required this.child,
    this.onTap,
    this.collapsedMinWidth = 168,
    this.expandedMaxWidth = 280,
    this.duration = const Duration(milliseconds: 520),
    this.backgroundColor,
  });

  final bool collapsed;
  final Widget child;
  final VoidCallback? onTap;
  final double collapsedMinWidth;
  final double expandedMaxWidth;
  final Duration duration;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final bg = backgroundColor ?? h.text;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedSize(
        duration: duration,
        curve: kIslandFluidSizeCurve,
        alignment: Alignment.topCenter,
        child: AnimatedContainer(
          duration: duration,
          curve: kIslandFluidCurve,
          // minWidth 放在内层 ConstrainedBox，避免 BoxConstraints.lerp 过冲出负值。
          constraints: BoxConstraints(maxWidth: expandedMaxWidth),
          padding: EdgeInsets.symmetric(
            horizontal: 13,
            vertical: collapsed ? 6 : 9,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius:
                BorderRadius.circular(collapsed ? HRadius.pill : HRadius.xl),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 22,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: collapsed ? collapsedMinWidth : 0,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
