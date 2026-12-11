// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一 Toast 轻提示父组件**：[HToast]、[showHToast]。
//
// 毛玻璃悬浮胶囊（BackdropFilter 模糊 14 + 半透明黑 + 细白边 + 投影），
// 语义色仅用于前置图标，文字恒为单行 `kBodySize` 常规字重，不阻塞交互，
// 点击立即关闭。

import 'dart:async' show Timer;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/cupertino_kit.dart';

/// Toast 语义类型。
enum HToastKind { info, success, warning, error }

/// Toast 出现位置。
enum HToastPlacement { top, bottom }

/// **毛玻璃悬浮胶囊 Toast 本体**。
class HToast extends StatelessWidget {
  const HToast({
    super.key,
    required this.message,
    this.kind = HToastKind.info,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.maxWidth = 420,
  });

  final String message;
  final HToastKind kind;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final double maxWidth;

  /// 根据 Toast 语义类型返回前置图标颜色。
  Color _iconTint() => switch (kind) {
        HToastKind.error => HColors.error,
        HToastKind.warning => HColors.warn,
        HToastKind.success => HColors.success,
        HToastKind.info => const Color(0xFFFFFFFF),
      };

  /// 获取当前语义类型对应的默认图标。
  IconData get _defaultIcon => switch (kind) {
        HToastKind.error => AppIcons.error,
        HToastKind.warning => AppIcons.warning,
        HToastKind.success => AppIcons.check,
        HToastKind.info => AppIcons.info,
      };

  /// 构建毛玻璃悬浮胶囊 Toast 视图。
  @override
  Widget build(BuildContext context) {
    const glass = Color(0xB81C1C1E);
    const border = Color(0x1FFFFFFF);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(HRadius.pill),
          boxShadow: const [
            BoxShadow(
              color: Color(0x4D000000),
              blurRadius: 30,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(HRadius.pill),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: Container(
              key: const Key('h-bubble-notice'),
              padding: const EdgeInsets.fromLTRB(18, 9, 18, 9),
              decoration: BoxDecoration(
                color: glass,
                borderRadius: BorderRadius.circular(HRadius.pill),
                border: Border.all(color: border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(icon ?? _defaultIcon, size: 17, color: _iconTint()),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      message,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: kBodySize,
                        height: 1.45,
                        color: Color(0xFFFFFFFF),
                        fontWeight: FontWeight.w400,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  if (actionLabel != null && onAction != null) ...[
                    const SizedBox(width: 10),
                    CupertinoButton(
                      key: const Key('h-bubble-notice-action'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      minimumSize: const Size(0, 28),
                      onPressed: onAction,
                      child: Text(
                        actionLabel!,
                        style: const TextStyle(
                          fontSize: kBodySize,
                          color: Color(0xFFFFFFFF),
                          fontWeight: FontWeight.w500,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 弹出一条统一毛玻璃 Toast。
void showHToast(
  BuildContext context,
  String message, {
  HToastKind kind = HToastKind.info,
  HToastPlacement placement = HToastPlacement.bottom,
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(milliseconds: 2200),
  Widget? customContent,
}) {
  if (message.trim().isEmpty) return;
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return;

  final mq = MediaQuery.of(context);
  final insetTop = mq.viewPadding.top;
  final bottom = mq.viewInsets.bottom > 0
      ? mq.viewInsets.bottom + 16
      : mq.viewPadding.bottom + 170;

  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _HToastHost(
      message: message,
      kind: kind,
      placement: placement,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
      top: insetTop + 10,
      bottom: bottom,
      customContent: customContent,
      onDismiss: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  overlay.insert(entry);
}

class _HToastHost extends StatefulWidget {
  const _HToastHost({
    required this.message,
    required this.kind,
    required this.placement,
    required this.icon,
    required this.actionLabel,
    required this.onAction,
    required this.duration,
    required this.top,
    required this.bottom,
    required this.onDismiss,
    this.customContent,
  });

  final String message;
  final HToastKind kind;
  final HToastPlacement placement;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final double top;
  final double bottom;
  final VoidCallback onDismiss;
  final Widget? customContent;

  /// 创建 Toast 浮层宿主组件的状态实例。
  @override
  State<_HToastHost> createState() => _HToastHostState();
}

class _HToastHostState extends State<_HToastHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    reverseDuration: const Duration(milliseconds: 200),
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _ctrl,
    curve: Curves.easeOut,
    reverseCurve: Curves.easeIn,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: Offset(0, widget.placement == HToastPlacement.top ? -0.25 : 0.25),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
  bool _dismissing = false;
  Timer? _autoDismissTimer;

  /// 播放入场动画并启动自动关闭定时器。
  @override
  void initState() {
    super.initState();
    _ctrl.forward();
    _autoDismissTimer = Timer(widget.duration, _dismiss);
  }

  /// 取消定时器并播放退场动画后移除 Toast 浮层。
  void _dismiss() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    if (_dismissing || !mounted) return;
    _dismissing = true;
    _ctrl.reverse().whenComplete(() {
      if (mounted) widget.onDismiss();
    });
  }

  /// 取消自动关闭定时器并释放动画控制器。
  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  /// 构建可点击关闭、带淡入位移过渡的 Toast 定位容器。
  @override
  Widget build(BuildContext context) {
    final pill = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _dismiss,
      child: widget.customContent ??
          HToast(
            message: widget.message,
            kind: widget.kind,
            icon: widget.icon,
            actionLabel: widget.actionLabel,
            onAction: widget.onAction,
          ),
    );
    final body = FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: pill,
          ),
        ),
      ),
    );

    if (widget.placement == HToastPlacement.top) {
      return Positioned(top: widget.top, left: 0, right: 0, child: body);
    }
    return Positioned(left: 0, right: 0, bottom: widget.bottom, child: body);
  }
}
