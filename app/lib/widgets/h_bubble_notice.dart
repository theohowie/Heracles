// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **气泡通知**（2026-11-27 用户要求：
// 「上方的红色的报错信息就不要这个样式了。改成红色的气泡通知。气泡通知有样式复用。」）
//
// ## 为什么单独抽成组件
//
// 之前错误是聊天页顶部一条**全宽红条**（`_ErrorBanner`），与全 App 的
// 「悬浮胶囊提示」是两套视觉。现在统一成一件事：
// **一个气泡（bubble）= 一条瞬时提示**，按语义配色：
//
// | kind | 用途 | 配色 |
// |---|---|---|
// | [HBubbleNoticeKind.info] | 普通提示（复用现有 toast） | 中性表面 |
// | [HBubbleNoticeKind.success] | 完成/成功 | 中性表面 + 勾 |
// | [HBubbleNoticeKind.error] | 失败（模型 402/超时/网络…） | **红色描边 + 红字** |
//
// 「样式复用」的落点：**`HBubbleNotice` 是唯一的视觉实现** ——
// `showHBubbleNotice(...)`（顶部，用于错误）与 `showIosToast(...)`
// （底部，全 App 通用轻提示）都渲染它，只是位置不同。
// 想改气泡长相只改这里，两处同时生效。

import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';

/// 气泡语义（决定配色与图标）。
enum HBubbleNoticeKind { info, success, error }

/// 气泡出现在屏幕的位置。
enum HBubblePlacement {
  /// 顶部（状态栏下方）—— **错误/警告**用这里，用户一定看得见。
  top,

  /// 底部（输入区上方 / 键盘上方）—— 轻提示沿用旧位置。
  bottom,
}

/// **气泡本体（唯一视觉实现）**。
///
/// 圆角 16、中性表面、1px 描边；`error` 用错误红描边 + 红字 + 警告图标。
/// 文本最多 5 行（超出省略）—— 气泡是**提示**，完整原因与会话流里那条
/// 「运行失败：…」不冲突（后者无截断，可滚动可复制）。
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

  /// 语义色：**毛玻璃黑胶囊**（用户定的 toast 样式），语义色只用于图标。
  Color _iconTint() => switch (kind) {
        HBubbleNoticeKind.error => HColors.error,
        HBubbleNoticeKind.success => HColors.success,
        HBubbleNoticeKind.info => const Color(0xFFFFFFFF),
      };

  IconData get _defaultIcon => switch (kind) {
        HBubbleNoticeKind.error => AppIcons.error,
        HBubbleNoticeKind.success => AppIcons.check,
        HBubbleNoticeKind.info => AppIcons.info,
      };

  @override
  Widget build(BuildContext context) {
    // ★ 2026-12-01（用户纠正两次）：
    //   ①「我之前不是定义好了一个 toast 组件样式吗？黑色的？？」⇒ 黑色胶囊；
    //   ②「不是毛玻璃样式呢？」⇒ 要 **BackdropFilter 毛玻璃**，不是实心黑块。
    //   所以恢复旧 toast 的玻璃质感：模糊 14 + 半透明黑 + 细白描边 + 投影 + 药丸。
    //   语义色**只在图标上**（红=错误），正文一律白色；字体用正文字体（不指定
    //   字族，跟随主题），不做等宽/加粗。
    const glass = Color(0xB81C1C1E);
    const border = Color(0x1FFFFFFF);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [
            BoxShadow(
              color: Color(0x4D000000),
              blurRadius: 30,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: Container(
              key: const Key('h-bubble-notice'),
              // 单行胶囊：竖向内边距收薄（不然「胖胖的」）
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
              decoration: BoxDecoration(
                color: glass,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(icon ?? _defaultIcon, size: 16, color: _iconTint()),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      message,
                      // ★ 2026-12-01（用户定稿）：**toast 只许一行**。
                      //   报错全文不在这里 —— 它在会话流里的失败消息中
                      //   （那一条按"超过 10 行才截断"处理，见 run_stop_banner）。
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: kBodySize,
                        height: 1.45,
                        color: Color(0xFFFFFFFF),
                        // ★ 2026-12-01（用户：「toast 里的字可以不要加粗吗？
                        //   好丑啊！」）：显式常规字重，不继承主题的 w600。
                        fontWeight: FontWeight.w400,
                        // 真机上出现过**黄色双下划线**（继承来的 underline +
                        // 默认 decorationColor 黄）⇒ 显式 none 彻底杀掉。
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  if (actionLabel != null && onAction != null) ...[
                    const SizedBox(width: 10),
                    CupertinoButton(
                      key: const Key('h-bubble-notice-action'),
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      minimumSize: const Size(0, 28),
                      onPressed: onAction,
                      child: Text(
                        actionLabel!,
                        style: const TextStyle(
                          fontSize: kBodySize,
                          color: Color(0xFFFFFFFF),
                          fontWeight: FontWeight.w400,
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



/// **弹一条气泡通知**（顶部或底部，自动消失，点一下立即关）。
///
/// - 不阻塞交互（Overlay，不吃手势）；
/// - 进场：淡入 + 轻微位移；出场：淡出（240ms / 200ms）；
/// - [duration] 默认 3.2s；`error` 建议传长一点（调用方决定）。
///
/// 复用说明：这是**错误红气泡**与普通 toast 共用的入口与实现；
/// `showIosToast` 只是用 `placement: bottom` + `kind: info` 调它。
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
  if (message.trim().isEmpty) return;
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return; // 没有 Overlay ⇒ 静默（不引入第二种弹层形态）

  final mq = MediaQuery.of(context);
  final insetTop = mq.viewPadding.top;
  final bottom = mq.viewInsets.bottom > 0
      ? mq.viewInsets.bottom + 16
      : mq.viewPadding.bottom + 170;

  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _BubbleHost(
      message: message,
      kind: kind,
      placement: placement,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
      top: insetTop + 10,
      bottom: bottom,
      onDismiss: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  overlay.insert(entry);
}

/// 动画 / 生命周期外壳（视觉由 [HBubbleNotice] 提供）。
class _BubbleHost extends StatefulWidget {
  const _BubbleHost({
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
  });

  final String message;
  final HBubbleNoticeKind kind;
  final HBubblePlacement placement;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final double top;
  final double bottom;
  final VoidCallback onDismiss;

  @override
  State<_BubbleHost> createState() => _BubbleHostState();
}

class _BubbleHostState extends State<_BubbleHost>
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
    begin: const Offset(0, 0.25),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _ctrl.forward();
    Future<void>.delayed(widget.duration, _dismiss);
  }

  void _dismiss() {
    if (_dismissing || !mounted) return;
    _dismissing = true;
    _ctrl.reverse().whenComplete(() {
      if (mounted) widget.onDismiss();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _dismiss,
      child: FadeTransition(
        opacity: _fade,
        child: SlideTransition(
          position: _slide,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: HBubbleNotice(
                message: widget.message,
                kind: widget.kind,
                icon: widget.icon,
                actionLabel: widget.actionLabel,
                onAction: widget.onAction,
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.placement == HBubblePlacement.top) {
      return Positioned(
        top: widget.top,
        left: 0,
        right: 0,
        child: body,
      );
    }
    return Positioned(
      left: 0,
      right: 0,
      bottom: widget.bottom,
      child: body,
    );
  }
}
