import 'package:flutter/material.dart';

import '../widgets/h_ui/h_switch.dart';

/// 弹性开关（委托给统一父组件 [HSwitch]）。
class ElasticSwitch extends StatelessWidget {
  const ElasticSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.optimistic = true,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool optimistic;

  /// 构建委托给 [HSwitch] 的弹性开关组件。
  @override
  Widget build(BuildContext context) {
    return HSwitch(
      value: value,
      onChanged: onChanged,
      optimistic: optimistic,
    );
  }
}
