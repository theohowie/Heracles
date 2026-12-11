import 'package:flutter/material.dart';

import 'app_theme.dart';
import '../widgets/h_ui/h_segmented.dart';

/// **弹性分段选择条**（委托给统一父组件 [HSegmentedBar]）。
class StretchSegmented extends StatelessWidget {
  const StretchSegmented({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    required this.trackColor,
    required this.blockColor,
    required this.selectedLabelColor,
    required this.labelColor,
    this.blockShadow,
    this.fontSize = kBodySize,
    this.disabled = const {},
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final Color trackColor;
  final Color blockColor;
  final Color selectedLabelColor;
  final Color labelColor;
  final List<BoxShadow>? blockShadow;
  final double fontSize;
  final Set<int> disabled;

  /// 构建委托给 [HSegmentedBar] 的弹性分段选择条。
  @override
  Widget build(BuildContext context) {
    return HSegmentedBar(
      labels: labels,
      selected: selected,
      onSelected: onSelected,
      trackColor: trackColor,
      blockColor: blockColor,
      selectedLabelColor: selectedLabelColor,
      labelColor: labelColor,
      blockShadow: blockShadow,
      fontSize: fontSize,
      disabled: disabled,
    );
  }
}
