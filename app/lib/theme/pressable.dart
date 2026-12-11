import 'package:flutter/material.dart';

import '../widgets/h_ui/h_button.dart';

/// **弹性微缩按压反馈**（委托给统一父组件 [HPressable]）。
class Pressable extends StatelessWidget {
  const Pressable({
    super.key,
    required this.child,
    this.borderRadius,
    this.enabled = true,
  });

  final Widget child;

  /// 给内阴影罩层用的圆角（与子级外形一致）；null = 不加罩层
  final BorderRadius? borderRadius;
  final bool enabled;

  /// 构建委托给 [HPressable] 的弹性按压反馈组件。
  @override
  Widget build(BuildContext context) {
    return HPressable(
      borderRadius: borderRadius,
      enabled: enabled,
      child: child,
    );
  }
}
