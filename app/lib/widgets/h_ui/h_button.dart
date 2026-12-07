// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **回弹式按钮套件**：[HPressable]、[HButton]、[HIconButton]、[HButtonRow]。
//
// 全 App 交互按钮的唯一父组件族：
// · 统一按压回弹（0.96 微缩 + 顶部微影 + easeOutBack 弹簧回弹）；
// · 统一圆角、高度与两级字号（kBodySize = 15，不出现小字）；
// · [HButtonRow] 强制两个及以上按钮并排等宽，杜绝一上一下或宽窄不一；
// · [HIconButton] 提供统一图标按钮形态（右上角添加/刷新/关闭等）。

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// 按钮语义变体。
enum HButtonVariant {
  /// 实心主按钮（h.text 底 + 反色文字）
  primary,

  /// 次级按钮（h.surfaceAlt 底 + 细描边 + h.text 文字）
  secondary,

  /// 描边按钮（透明底 + h.border 描边 + h.text 文字）
  outlined,

  /// 危险/破坏性按钮（语义红实心底 + 白字）
  danger,

  /// 危险描边按钮（透明底 + 语义红描边与红字）
  dangerOutlined,

  /// 轻量幽灵按钮（无底无边，仅文字与按压反馈）
  ghost,
}

/// 图标按钮视觉风格。
enum HIconButtonVariant {
  /// 透明底（常用于 AppBar 右上角）
  ghost,

  /// 次级填充圆钮（surfaceAlt，深色下自动提亮）
  tinted,

  /// 实心强调圆钮（h.text 底 + 反色图标）
  primary,
}

/// **弹性微缩按压反馈**（全 App 统一父组件）。
///
/// 按压瞬间缩到 0.96 并伴随顶部内阴影微微加深，松手时弹簧回弹
/// （`easeOutBack`）。使用 `Listener` 观察指针，不抢占子级手势。
class HPressable extends StatefulWidget {
  const HPressable({
    super.key,
    required this.child,
    this.borderRadius,
    this.enabled = true,
    this.pressedScale = 0.96,
  });

  final Widget child;

  /// 给内阴影罩层用的圆角（与子级外形一致）；null = 不加罩层。
  final BorderRadius? borderRadius;
  final bool enabled;
  final double pressedScale;

  @override
  State<HPressable> createState() => _HPressableState();
}

class _HPressableState extends State<HPressable> {
  bool _pressed = false;

  void _set(bool v) {
    if (widget.enabled && _pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: Duration(milliseconds: _pressed ? 90 : 280),
        curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
        child: widget.borderRadius == null
            ? widget.child
            : Stack(
                children: [
                  widget.child,
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        decoration: BoxDecoration(
                          borderRadius: widget.borderRadius,
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.center,
                            colors: [
                              Colors.black
                                  .withValues(alpha: _pressed ? 0.10 : 0.0),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// **统一回弹式按钮**。
///
/// 默认高度 48、圆角 `HRadius.md` (14)、字号 `kBodySize` (15) w600；
/// 配合 [HButtonRow] 使用时自动等宽并排。
class HButton extends StatelessWidget {
  const HButton({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = HButtonVariant.primary,
    this.icon,
    this.leading,
    this.busy = false,
    this.compact = false,
    this.expand = false,
    this.pill = false,
    this.color,
  });

  final String label;
  final VoidCallback? onPressed;
  final HButtonVariant variant;
  final IconData? icon;
  final Widget? leading;
  final bool busy;
  final bool compact;
  final bool expand;
  final bool pill;

  /// 可选自定义强调色（默认随 [variant] 与 [Hue] 决定）。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final err = HColors.errorOn(h.dark);
    final enabled = !busy && onPressed != null;
    final height = compact ? 38.0 : 48.0;
    final radius = BorderRadius.circular(
      pill ? HRadius.pill : (compact ? HRadius.md : HRadius.md),
    );

    final Color? bg;
    final Color fg;
    final Border? border;

    switch (variant) {
      case HButtonVariant.primary:
        final fill = color ?? h.text;
        bg = enabled ? fill : fill.withValues(alpha: 0.30);
        fg = fill.computeLuminance() > 0.5
            ? const Color(0xFF0A0A0B)
            : Colors.white;
        border = null;
      case HButtonVariant.secondary:
        final fill = color ?? (h.dark ? const Color(0xFF242426) : h.surface);
        bg = enabled ? fill : fill.withValues(alpha: 0.50);
        fg = enabled ? h.text : h.textFaint;
        border = Border.all(color: h.border, width: 1);
      case HButtonVariant.outlined:
        final stroke = color ?? h.border;
        bg = Colors.transparent;
        fg = enabled ? (color ?? h.text) : h.textFaint;
        border = Border.all(
          color: enabled ? stroke : h.border.withValues(alpha: 0.5),
          width: 1.5,
        );
      case HButtonVariant.danger:
        final fill = color ?? err;
        bg = enabled ? fill : fill.withValues(alpha: 0.30);
        fg = Colors.white;
        border = null;
      case HButtonVariant.dangerOutlined:
        final stroke = color ?? err;
        bg = Colors.transparent;
        fg = enabled ? stroke : stroke.withValues(alpha: 0.45);
        border = Border.all(
          color: enabled ? stroke.withValues(alpha: 0.65) : stroke.withValues(alpha: 0.25),
          width: 1.5,
        );
      case HButtonVariant.ghost:
        bg = Colors.transparent;
        fg = enabled ? (color ?? h.textDim) : h.textFaint;
        border = null;
    }

    final Widget? leadWidget = leading ??
        (icon != null ? Icon(icon, size: 18, color: fg) : null);

    final content = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      height: height,
      padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 18),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: border,
      ),
      child: busy
          ? CupertinoActivityIndicator(radius: 8, color: fg)
          : Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (leadWidget != null) ...[
                  leadWidget,
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
    );

    final wrapped = HPressable(
      borderRadius: radius,
      enabled: enabled,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: radius,
          child: content,
        ),
      ),
    );

    return expand ? SizedBox(width: double.infinity, child: wrapped) : wrapped;
  }
}

/// **统一回弹式图标按钮**。
///
/// 用于顶栏右上角添加（`AppIcons.add`）、刷新、关闭、更多等动作。
/// 保证触控热区 ≥ 40dp，带按压微缩回弹。
class HIconButton extends StatelessWidget {
  const HIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.variant = HIconButtonVariant.ghost,
    this.size = 40,
    this.iconSize = 21,
    this.color,
    this.busy = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final HIconButtonVariant variant;
  final double size;
  final double iconSize;
  final Color? color;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final enabled = !busy && onPressed != null;

    final Color bg;
    final Color fg;
    switch (variant) {
      case HIconButtonVariant.ghost:
        bg = Colors.transparent;
        fg = enabled ? (color ?? h.text) : h.textFaint;
      case HIconButtonVariant.tinted:
        bg = h.dark ? const Color(0xFF2C2C2E) : h.surfaceAlt;
        fg = enabled ? (color ?? h.text) : h.textFaint;
      case HIconButtonVariant.primary:
        final fill = color ?? h.text;
        bg = enabled ? fill : fill.withValues(alpha: 0.30);
        fg = fill.computeLuminance() > 0.5
            ? const Color(0xFF0A0A0B)
            : Colors.white;
    }

    final radius = BorderRadius.circular(HRadius.pill);
    Widget btn = HPressable(
      borderRadius: radius,
      enabled: enabled,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          customBorder: const CircleBorder(),
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              shape: BoxShape.circle,
            ),
            child: busy
                ? CupertinoActivityIndicator(radius: 7, color: fg)
                : Icon(icon, size: iconSize, color: fg),
          ),
        ),
      ),
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      btn = Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}

/// **并排等宽按钮行**（布局铁律：两个按钮可以并排就并排，不要一上一下，宽度一致）。
///
/// 自动用 `Expanded` 等分整行宽度，按钮间距统一为 [spacing]（默认 12dp）。
class HButtonRow extends StatelessWidget {
  const HButtonRow({
    super.key,
    required this.children,
    this.spacing = HSpace.md,
  });

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    if (children.length == 1) {
      return SizedBox(width: double.infinity, child: children.first);
    }
    return Row(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(width: spacing),
          Expanded(child: children[i]),
        ],
      ],
    );
  }
}
