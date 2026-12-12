// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 全局响应式断点与平板分栏基础设施。
//
// 同一 APK 在运行时依据当前窗口逻辑宽度（MediaQuery.sizeOf）切换布局：
// · Compact  (< 600dp)  ：手机单栏（保持原有抽屉与 push 导航，零侵入）；
// · Medium   (600–839dp)：折叠屏展开 / 平板竖屏 / 1/2 分屏（轻量平板态，左右互斥）；
// · Expanded (>= 840dp) ：平板横屏 / 大屏（三栏工作台，左栏常驻可收起，右栏挤压可拖宽可互换）。

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// 窗口宽度三档断点。
enum LayoutTier {
  compact,
  medium,
  expanded,
}

/// 全局响应式断点与尺寸常量。
class AdaptiveLayout {
  const AdaptiveLayout._();

  static const double compactBreakpoint = 600.0;
  static const double expandedBreakpoint = 840.0;
  static const double settingsSplitBreakpoint = 680.0;

  static const double leftSidebarWidth = 280.0;
  static const double settingsMasterWidth = 312.0;
  static const double sheetMaxWidth = 560.0;
  static const double pageContentMaxWidth = 760.0;

  static const double minPrimaryPaneWidth = 300.0;
  static const double minSecondaryPaneWidth = 280.0;
  static const double defaultWorkbenchFraction = 0.38;

  static LayoutTier tierOfWidth(double width) {
    if (width >= expandedBreakpoint) return LayoutTier.expanded;
    if (width >= compactBreakpoint) return LayoutTier.medium;
    return LayoutTier.compact;
  }

  static LayoutTier tierOf(BuildContext context) =>
      tierOfWidth(MediaQuery.sizeOf(context).width);

  static bool isCompact(BuildContext context) =>
      tierOf(context) == LayoutTier.compact;

  static bool isTablet(BuildContext context) =>
      tierOf(context) != LayoutTier.compact;

  static bool isExpanded(BuildContext context) =>
      tierOf(context) == LayoutTier.expanded;

  static bool useSettingsSplitWidth(double width) =>
      width >= settingsSplitBreakpoint;

  static bool useSettingsSplit(BuildContext context) =>
      useSettingsSplitWidth(MediaQuery.sizeOf(context).width);

  /// 统一安全返回：优先弹出当前（含右侧分栏子 Navigator）路由；
  /// 若当前已在子 Navigator 根路由，则回退到根 Navigator 返回上一页，避免把分栏弹空。
  static void adaptivePop(BuildContext context) {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
      return;
    }
    final rootNav = Navigator.of(context, rootNavigator: true);
    if (rootNav.canPop()) {
      rootNav.pop();
    }
  }
}

/// 主槽与副槽之间的极简可拖拽竖向分割条。
///
/// 视觉仅 1px 细线 + 中部短竖胶囊抓手；触控热区 16dp，支持水平拖拽调整两栏宽度。
class AdaptiveSplitDivider extends StatefulWidget {
  const AdaptiveSplitDivider({
    super.key,
    required this.onDragDelta,
    this.onDoubleTap,
  });

  final ValueChanged<double> onDragDelta;
  final VoidCallback? onDoubleTap;

  @override
  State<AdaptiveSplitDivider> createState() => _AdaptiveSplitDividerState();
}

class _AdaptiveSplitDividerState extends State<AdaptiveSplitDivider> {
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        key: const Key('adaptive-split-divider'),
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: (details) =>
            widget.onDragDelta(details.delta.dx),
        onHorizontalDragEnd: (_) => setState(() => _dragging = false),
        onHorizontalDragCancel: () => setState(() => _dragging = false),
        onDoubleTap: widget.onDoubleTap,
        child: SizedBox(
          width: 16,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 1,
                color: _dragging ? h.text : h.border,
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                width: _dragging ? 5 : 4,
                height: _dragging ? 44 : 32,
                decoration: BoxDecoration(
                  color: _dragging ? h.text : h.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 二级页宽屏内容限宽居中容器（窄屏直通）。
class AdaptiveCenteredBody extends StatelessWidget {
  const AdaptiveCenteredBody({
    super.key,
    required this.child,
    this.maxWidth = AdaptiveLayout.pageContentMaxWidth,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    if (AdaptiveLayout.isCompact(context)) return child;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
