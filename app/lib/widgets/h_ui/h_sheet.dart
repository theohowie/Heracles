// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一上拉抽屉父组件**：[HSheetHandle]、[HSheet]、[showHSheet]。
//
// 2026-12-07 用户定版规格：
// 1. 顶部圆角：24-24-0-0（底部 0），左右边距统一 24；
// 2. 拖拽手柄：36×4、圆角 2、顶距 8（叠加在抽屉顶边正中，支持按住下滑关闭）；
// 3. 标题行与 32×32 关闭按钮严格同一行，四边间距全为 24：
//    · 标题左距 = 24、顶距 = 24；
//    · 关闭按钮右距 = 24、顶距 = 24；
//    · 全 App 抽屉标题字号统一为 [kTitleSize]（21）；
// 4. 关闭方式统一（三合一）：按住拖拽手柄下滑 / 点击 40% 蒙层（无模糊） / 点关闭按钮；
// 5. 弹窗动效：300ms 缓出并带轻微回弹。

import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../theme/adaptive_layout.dart';
import '../../theme/app_theme.dart';
import '../../theme/cupertino_kit.dart';
import '../h_text_field.dart';

/// 上拉抽屉顶部居中拖拽手柄（全 App 唯一实现）。
///
/// 规格：36×4、圆角 2、顶距 8、`h.border` 色。
class HSheetHandle extends StatelessWidget {
  const HSheetHandle({super.key});

  static const double width = 36;
  static const double height = 4;
  static const double radius = 2;
  static const double topPadding = 8;
  static const double bottomPadding = 8;

  /// 构建顶部居中拖拽手柄视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: topPadding, bottom: bottomPadding),
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 1.0,
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: h.border,
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      ),
    );
  }
}

/// **统一上拉抽屉外壳（全 App 上拉抽屉唯一父组件）**。
class HSheet extends StatefulWidget {
  const HSheet({
    super.key,
    required this.child,
    this.title,
    this.onBack,
    this.trailing,
    this.footer,
    this.pageKey,
    this.fullscreen = false,
    this.showHandle = true,
    this.showCloseButton = true,
    this.dismissible = true,
    this.onDismissRequest,
    this.handleWidget,
    this.maxHeightFactor = defaultMaxHeightFactor,
    this.contentPadding = const EdgeInsets.fromLTRB(
      horizontalPadding,
      0,
      horizontalPadding,
      20,
    ),
    this.useSafeArea = true,
  });

  final Widget child;
  final String? title;

  /// 二级上拉抽屉返回上一级的回调；非空时在标题最左侧渲染 `<-` 返回按钮。
  final VoidCallback? onBack;
  final Widget? trailing;
  final Widget? footer;

  /// 多级抽屉切换标识：值变化时自动执行「先向下收起，再向上弹出（300ms 缓出带轻微回弹）」动效。
  final Object? pageKey;

  /// 全屏展开态：撑满全屏、圆角消失（0）、保留标题栏与全部头部操作按钮。
  final bool fullscreen;
  final bool showHandle;
  final bool showCloseButton;
  final bool dismissible;
  final VoidCallback? onDismissRequest;

  /// 允许旧壳（如 `BwSheetShell`）传入兼容类型的抓手（内部仍委托给 [HSheetHandle]）。
  final Widget? handleWidget;
  final double maxHeightFactor;
  final EdgeInsetsGeometry contentPadding;
  final bool useSafeArea;

  static const double defaultMaxHeightFactor = 0.66;
  static const double topRadius = 24;

  /// 标题左/顶距、关闭按钮右/顶距、内容左右边距统一为 24。
  static const double horizontalPadding = 24;
  static const double headerTopPadding = 24;
  static const double closeButtonSize = 32;
  static const double _dragDismissDistance = 72;
  static const double _dragDismissVelocity = 500;

  /// 统一入场动效：300ms 缓出 + 轻微回弹。
  static const Duration enterDuration = Duration(milliseconds: 300);
  static const Duration exitDuration = Duration(milliseconds: 220);
  static const Curve enterCurve = Cubic(0.18, 0.89, 0.32, 1.08);
  static const Curve exitCurve = Curves.easeInCubic;

  /// 40% 黑色蒙层（无模糊）。
  static final Color defaultBarrierColor = Colors.black.withValues(alpha: 0.40);

  /// 供 `showModalBottomSheet` 使用的统一路由动画样式。
  static const AnimationStyle routeAnimationStyle = AnimationStyle(
    duration: enterDuration,
    reverseDuration: exitDuration,
    curve: enterCurve,
    reverseCurve: exitCurve,
  );

  /// 创建统一上拉抽屉的状态实例。
  @override
  State<HSheet> createState() => _HSheetState();
}

class _HSheetState extends State<HSheet> with TickerProviderStateMixin {
  late final AnimationController _enterCtrl;
  late Animation<double> _enterY;
  late final AnimationController _exitSwitchCtrl;
  late final Animation<double> _exitSwitchProgress;
  late final AnimationController _snapBackCtrl;
  Animation<double>? _snapBackAnim;

  double _dragOffset = 0;
  bool _dismissing = false;
  bool _switchingOut = false;

  // 当前正在渲染的页面内容快照（切换动效收起阶段保持旧内容，收起完毕后替换新内容并弹出）
  late String? _shownTitle = widget.title;
  late VoidCallback? _shownOnBack = widget.onBack;
  late Widget? _shownTrailing = widget.trailing;
  late Widget _shownChild = widget.child;
  late Widget? _shownFooter = widget.footer;

  static const Duration _switchOutDuration = Duration(milliseconds: 160);

  /// 初始化入场、多级切换收起与拖拽回弹动画控制器。
  @override
  void initState() {
    super.initState();
    _enterCtrl = AnimationController(
      vsync: this,
      duration: HSheet.enterDuration,
    );
    _enterY = Tween<double>(begin: 24, end: 0).animate(
      CurvedAnimation(parent: _enterCtrl, curve: HSheet.enterCurve),
    );
    _enterCtrl.forward();

    _exitSwitchCtrl = AnimationController(
      vsync: this,
      duration: _switchOutDuration,
    );
    _exitSwitchProgress = CurvedAnimation(
      parent: _exitSwitchCtrl,
      curve: Curves.easeInCubic,
    );

    _snapBackCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..addListener(() {
        final anim = _snapBackAnim;
        if (anim != null && mounted) {
          setState(() => _dragOffset = anim.value);
        }
      });
  }

  /// 监听 `pageKey` 变更以触发切换动效，或在非切换态同步最新内容。
  @override
  void didUpdateWidget(covariant HSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pageKey != null && widget.pageKey != oldWidget.pageKey) {
      _runSwitchTransition();
    } else if (!_switchingOut) {
      _syncShownFromWidget();
    }
  }

  /// 将 widget 当前标题、操作栏与主体快照同步到展示状态。
  void _syncShownFromWidget() {
    _shownTitle = widget.title;
    _shownOnBack = widget.onBack;
    _shownTrailing = widget.trailing;
    _shownChild = widget.child;
    _shownFooter = widget.footer;
  }

  /// 执行多级抽屉「先向下收起旧页，再替换内容并向上弹出新页」的过渡动效。
  Future<void> _runSwitchTransition() async {
    _switchingOut = true;
    _enterCtrl.stop();
    try {
      await _exitSwitchCtrl.forward(from: 0);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _switchingOut = false;
      _exitSwitchCtrl.value = 0;
      _syncShownFromWidget();
      _enterY = Tween<double>(begin: 180, end: 0).animate(
        CurvedAnimation(parent: _enterCtrl, curve: HSheet.enterCurve),
      );
    });
    _enterCtrl.forward(from: 0);
  }

  /// 释放入场、切换与回弹动画控制器。
  @override
  void dispose() {
    _enterCtrl.dispose();
    _exitSwitchCtrl.dispose();
    _snapBackCtrl.dispose();
    super.dispose();
  }

  /// 触发抽屉关闭流程，优先调用外部拦截回调，否则弹出当前路由。
  void _dismiss({bool fromCloseButton = false}) {
    if (_dismissing || (!fromCloseButton && !widget.dismissible)) return;
    final cb = widget.onDismissRequest;
    if (cb != null) {
      if (!fromCloseButton) _dismissing = true;
      cb();
    } else {
      _dismissing = true;
      Navigator.of(context).maybePop();
    }
  }

  /// 响应抓手垂直拖拽开始，停止回弹动画。
  void _onHandleDragStart(DragStartDetails _) {
    if (!widget.dismissible) return;
    _snapBackCtrl.stop();
  }

  /// 随垂直拖拽更新抽屉下滑偏移量。
  void _onHandleDragUpdate(DragUpdateDetails details) {
    if (!widget.dismissible || _dismissing) return;
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dy).clamp(0.0, 600.0);
    });
  }

  /// 结束拖拽并根据位移或速度决定关闭抽屉或弹性回弹。
  void _onHandleDragEnd(DragEndDetails details) {
    if (!widget.dismissible || _dismissing) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_dragOffset >= HSheet._dragDismissDistance ||
        velocity >= HSheet._dragDismissVelocity) {
      _dismiss();
      return;
    }
    _snapBackAnim = Tween<double>(begin: _dragOffset, end: 0).animate(
      CurvedAnimation(parent: _snapBackCtrl, curve: Curves.easeOutCubic),
    );
    _snapBackCtrl
      ..reset()
      ..forward();
  }

  /// 拖拽被取消时将抽屉弹性回弹至原位。
  void _onHandleDragCancel() {
    if (_dragOffset <= 0 || _dismissing) return;
    _snapBackAnim = Tween<double>(begin: _dragOffset, end: 0).animate(
      CurvedAnimation(parent: _snapBackCtrl, curve: Curves.easeOutCubic),
    );
    _snapBackCtrl
      ..reset()
      ..forward();
  }

  /// 构建右上角圆形关闭按钮。
  Widget _buildCloseButton(Hue h) {
    return Semantics(
      label: '关闭',
      button: true,
      child: GestureDetector(
        key: const Key('h-sheet-close'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _dismiss(fromCloseButton: true),
        child: Container(
          width: HSheet.closeButtonSize,
          height: HSheet.closeButtonSize,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: h.surface,
            shape: BoxShape.circle,
            border: Border.all(
              color: h.border,
              width: 0.75,
            ),
          ),
          child: Icon(
            AppIcons.close,
            size: 16,
            color: h.textDim,
          ),
        ),
      ),
    );
  }

  /// 构建带避让状态栏、标题栏、可滚动内容区与拖拽关闭热区的抽屉视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final showClose = widget.showCloseButton;
    final curTitle = _shownTitle;
    final curOnBack = _shownOnBack;
    final curTrailing = _shownTrailing;
    final curChild = _shownChild;
    final curFooter = _shownFooter;
    final hasHeaderRow =
        curTitle != null || curTrailing != null || curOnBack != null;

    final isFull = widget.fullscreen;
    final showHandleNow = widget.showHandle && !isFull;
    // showModalBottomSheet 内部会调用 MediaQuery.removePadding(removeTop: true)，
    // 该方法会同时把 padding.top 和 viewPadding.top 清零（viewPadding.top - padding.top == 0），
    // 导致 SafeArea(top: true) 与 MediaQuery.viewPadding.top 均失效。
    // 直接从 FlutterView 读取物理状态栏/刘海安全区高度，保证全屏标题栏完整落在状态栏下方。
    final mq = MediaQuery.of(context);
    final mqTop = mq.padding.top > 0 ? mq.padding.top : mq.viewPadding.top;
    final view = View.maybeOf(context);
    final viewTop = view != null && view.devicePixelRatio > 0
        ? view.viewPadding.top / view.devicePixelRatio
        : 0.0;
    final statusBarTop = isFull ? math.max(mqTop, viewTop) : 0.0;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxH = isFull
              ? constraints.maxHeight
              : constraints.maxHeight * widget.maxHeightFactor;

          Widget bodyColumn = Column(
            mainAxisSize: isFull ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasHeaderRow)
                // 标题与 32×32 关闭按钮严格同一行，左/顶/右三边距均为 24
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    HSheet.horizontalPadding,
                    isFull ? 16 : HSheet.headerTopPadding,
                    HSheet.horizontalPadding,
                    14,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (curOnBack != null) ...[
                        Semantics(
                          label: '返回',
                          button: true,
                          child: GestureDetector(
                            key: const Key('h-sheet-back'),
                            behavior: HitTestBehavior.opaque,
                            onTap: curOnBack,
                            child: SizedBox(
                              width: HSheet.closeButtonSize,
                              height: HSheet.closeButtonSize,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Icon(
                                  CupertinoIcons.arrow_left,
                                  size: 20,
                                  color: h.text,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      if (curTitle != null)
                        Expanded(
                          child: Text(
                            curTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: kTitleSize,
                              fontWeight: FontWeight.w700,
                              color: h.text,
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (curTrailing != null) ...[
                        const SizedBox(width: 8),
                        curTrailing,
                      ],
                      if (showClose) ...[
                        const SizedBox(width: 8),
                        _buildCloseButton(h),
                      ],
                    ],
                  ),
                )
              else if (showHandleNow)
                // 无标题的旧抽屉：为顶部抓手留出 24px 呼吸空间（抓手占 y=8..12）
                const SizedBox(height: HSheet.headerTopPadding),
              Flexible(
                fit: isFull ? FlexFit.tight : FlexFit.loose,
                child: SingleChildScrollView(
                  padding: widget.contentPadding,
                  child: curChild,
                ),
              ),
              if (curFooter != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    HSheet.horizontalPadding,
                    10,
                    HSheet.horizontalPadding,
                    16,
                  ),
                  child: curFooter,
                ),
            ],
          );

          if (widget.useSafeArea || isFull) {
            bodyColumn = SafeArea(top: false, child: bodyColumn);
          }
          if (statusBarTop > 0) {
            bodyColumn = Padding(
              padding: EdgeInsets.only(top: statusBarTop),
              child: bodyColumn,
            );
          }

          final handleNode = widget.handleWidget ?? const HSheetHandle();

          final sheetContent = Stack(
            children: [
              bodyColumn,
              if (showHandleNow)
                // 抓手条位于 y=8..12，顶部 0..24 区域提供完整水平拖拽热区，
                // 与 y=24..56 的标题/关闭行零重叠。
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: HSheet.headerTopPadding,
                  child: GestureDetector(
                    key: const Key('h-sheet-drag-zone'),
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragStart:
                        widget.dismissible ? _onHandleDragStart : null,
                    onVerticalDragUpdate:
                        widget.dismissible ? _onHandleDragUpdate : null,
                    onVerticalDragEnd:
                        widget.dismissible ? _onHandleDragEnd : null,
                    onVerticalDragCancel:
                        widget.dismissible ? _onHandleDragCancel : null,
                    child: handleNode,
                  ),
                ),
              if (!hasHeaderRow && showClose)
                // 无标题旧抽屉：关闭按钮同样固定在 top=24, right=24（全屏时避让状态栏）
                Positioned(
                  top: statusBarTop + (isFull ? 16 : HSheet.headerTopPadding),
                  right: HSheet.horizontalPadding,
                  child: _buildCloseButton(h),
                ),
            ],
          );

          final exitDrop = maxH.isFinite ? maxH.clamp(220.0, 520.0) : 360.0;
          return AnimatedBuilder(
            animation: Listenable.merge([_enterCtrl, _exitSwitchCtrl]),
            builder: (context, child) {
              final exitY = _exitSwitchProgress.value * exitDrop;
              final dy = _enterY.value + exitY + (isFull ? 0 : _dragOffset);
              return Transform.translate(
                offset: Offset(0, dy),
                child: child,
              );
            },
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1.0,
              child: ConstrainedBox(
                constraints: isFull
                    ? BoxConstraints.tightFor(
                        width: constraints.maxWidth,
                        height: maxH,
                      )
                    : BoxConstraints(
                        maxWidth:
                            constraints.maxWidth > AdaptiveLayout.sheetMaxWidth
                                ? AdaptiveLayout.sheetMaxWidth
                                : constraints.maxWidth,
                        maxHeight: maxH,
                      ),
                child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  color: h.surfaceAlt,
                  borderRadius: isFull
                      ? BorderRadius.zero
                      : const BorderRadius.only(
                          topLeft: Radius.circular(HSheet.topRadius),
                          topRight: Radius.circular(HSheet.topRadius),
                        ),
                ),
                clipBehavior: Clip.antiAlias,
                child: sheetContent,
              ),
            ),
          ),
          );
        },
      ),
    );
  }
}

/// 上拉抽屉统一胶囊搜索框（全 App 抽屉唯一搜索框样式：两侧半圆、无上方标签、自带清空）。
class HSheetSearchField extends StatelessWidget {
  const HSheetSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;

  /// 构建抽屉专用胶囊搜索输入框。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return HTextField(
      controller: controller,
      hint: hint,
      radius: HRadius.pill,
      prefixIcon: Icon(AppIcons.search, size: 18, color: h.textDim),
      showClearButton: true,
      onChanged: onChanged,
    );
  }
}

/// 弹出统一上拉抽屉（全 App 唯一推荐入口）。
Future<T?> showHSheet<T>(
  BuildContext context, {
  required Widget Function(BuildContext sheetCtx) builder,
  String? title,
  Widget? trailing,
  void Function(BuildContext sheetCtx)? onBack,
  Widget Function(BuildContext sheetCtx)? footerBuilder,
  bool isDismissible = true,
  bool showHandle = true,
  bool showCloseButton = true,
  double maxHeightFactor = HSheet.defaultMaxHeightFactor,
  EdgeInsetsGeometry contentPadding = const EdgeInsets.fromLTRB(
    HSheet.horizontalPadding,
    0,
    HSheet.horizontalPadding,
    20,
  ),
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    isDismissible: isDismissible,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => HSheet(
      title: title,
      trailing: trailing,
      onBack: onBack == null ? null : () => onBack(sheetCtx),
      showHandle: showHandle,
      showCloseButton: showCloseButton,
      dismissible: isDismissible,
      onDismissRequest: () => Navigator.of(sheetCtx).maybePop(),
      maxHeightFactor: maxHeightFactor,
      contentPadding: contentPadding,
      footer: footerBuilder?.call(sheetCtx),
      child: builder(sheetCtx),
    ),
  );
}
