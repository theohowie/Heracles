// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **多段式滑轨选项父组件**：[HSegmentedBar] 与泛型包装 [HSegmentedControl]。
//
// 流体弹簧滑块 + 运动方向微凸起 + 内层 ClipRRect 硬裁剪（滑块绝不溢出轨道圆角），
// 支持点击与横向拖拽吸附，自动从 [Hue] 取色，字号统一为 [kBodySize]。

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// 泛型多段式滑轨选择器（推荐业务层直接调用）。
class HSegmentedControl<T> extends StatelessWidget {
  const HSegmentedControl({
    super.key,
    required this.value,
    required this.options,
    required this.labelOf,
    required this.onChanged,
    this.itemKeyOf,
    this.disabled = const {},
    this.trackColor,
    this.blockColor,
    this.selectedLabelColor,
    this.labelColor,
    this.blockShadow,
  });

  final T value;
  final List<T> options;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;
  final Key? Function(T)? itemKeyOf;
  final Set<T> disabled;
  final Color? trackColor;
  final Color? blockColor;
  final Color? selectedLabelColor;
  final Color? labelColor;
  final List<BoxShadow>? blockShadow;

  /// 构建将泛型选项映射为 [HSegmentedBar] 的分段选择器视图。
  @override
  Widget build(BuildContext context) {
    final selectedIdx = options.indexOf(value).clamp(0, options.length - 1);
    final disabledIdx = <int>{
      for (var i = 0; i < options.length; i++)
        if (disabled.contains(options[i])) i,
    };
    return HSegmentedBar(
      labels: [for (final o in options) labelOf(o)],
      itemKeys: itemKeyOf == null
          ? null
          : [for (final o in options) itemKeyOf!(o)],
      selected: selectedIdx,
      disabled: disabledIdx,
      onSelected: (i) {
        if (i >= 0 && i < options.length && options[i] != value) {
          onChanged(options[i]);
        }
      },
      trackColor: trackColor,
      blockColor: blockColor,
      selectedLabelColor: selectedLabelColor,
      labelColor: labelColor,
      blockShadow: blockShadow,
    );
  }
}

/// 按下标驱动的弹性多段滑轨选项。
class HSegmentedBar extends StatefulWidget {
  const HSegmentedBar({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.trackColor,
    this.blockColor,
    this.selectedLabelColor,
    this.labelColor,
    this.blockShadow,
    this.fontSize = kBodySize,
    this.disabled = const {},
    this.itemKeys,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final Color? trackColor;
  final Color? blockColor;
  final Color? selectedLabelColor;
  final Color? labelColor;
  final List<BoxShadow>? blockShadow;
  final double fontSize;
  final Set<int> disabled;
  final List<Key?>? itemKeys;

  /// 创建多段滑轨组件的状态实例。
  @override
  State<HSegmentedBar> createState() => _HSegmentedBarState();
}

class _HSegmentedBarState extends State<HSegmentedBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late double _pos;
  double _bulge = 0;
  double _dir = 1;

  double _flyFrom = 0;
  double _flyDest = 0;

  double _segW = 0;
  bool _dragging = false;
  int _dragAnchor = 0;

  /// 初始化滑块初始位置与弹性滑动动画控制器。
  @override
  void initState() {
    super.initState();
    _pos = widget.selected.toDouble();
    _flyFrom = _flyDest = _pos;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    )..addListener(() {
        final t = Curves.easeOutCubic.transform(_ctrl.value);
        setState(() {
          _pos = _flyFrom + (_flyDest - _flyFrom) * t;
          _bulge = (1 - (2 * _ctrl.value - 1).abs()) * 0.35;
        });
      });
  }

  /// 选中下标变化时触发滑块向目标位置平移动画。
  @override
  void didUpdateWidget(HSegmentedBar old) {
    super.didUpdateWidget(old);
    if (widget.selected != old.selected) _flyTo(widget.selected);
  }

  /// 启动滑块从当前位置飞向目标下标的动画。
  void _flyTo(int target) {
    _flyFrom = _pos;
    _flyDest = target.toDouble();
    if (_flyDest != _flyFrom) _dir = _flyDest > _flyFrom ? 1 : -1;
    _ctrl.forward(from: 0);
  }

  /// 释放动画控制器资源。
  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// 根据局部水平坐标计算命中的分段下标。
  int _indexAt(double x) {
    if (_segW <= 0) return widget.selected;
    return (x / _segW).floor().clamp(0, widget.labels.length - 1);
  }

  /// 响应横向拖拽开始，记录拖拽起点并中断当前动画。
  void _dragStart(DragStartDetails d) {
    _dragging = true;
    _ctrl.stop();
    _dragAnchor = widget.selected;
    _dragUpdate(d.localPosition.dx);
  }

  /// 随拖拽水平坐标更新滑块位置与运动方向微凸起幅度。
  void _dragUpdate(double x) {
    if (_segW <= 0) return;
    final n = widget.labels.length;
    final p = (x / _segW - 0.5).clamp(0.0, (n - 1).toDouble());
    setState(() {
      if (p != _pos) _dir = p > _pos ? 1 : -1;
      _pos = p;
      _bulge = ((_pos - _dragAnchor).abs() * 0.18).clamp(0.0, 0.30);
    });
  }

  /// 结束拖拽并吸附到最近可用分段或回弹原位。
  void _dragEnd() {
    if (!_dragging) return;
    _dragging = false;
    final target = _pos.round().clamp(0, widget.labels.length - 1);
    if (target != widget.selected && !widget.disabled.contains(target)) {
      widget.onSelected(target);
    } else {
      _flyTo(widget.selected);
    }
  }

  /// 构建带圆角裁剪轨道、滑动色块与选项文本的分段条视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final trackColor = widget.trackColor ?? h.surface;
    final blockColor = widget.blockColor ?? h.text;
    final selectedLabelColor = widget.selectedLabelColor ?? h.bg;
    final labelColor = widget.labelColor ?? h.textDim;

    var effective = widget.selected;
    if (_dragging) {
      final t = _pos.round().clamp(0, widget.labels.length - 1);
      if (!widget.disabled.contains(t)) effective = t;
    }
    final leftSegs = _dir < 0 ? _pos - _bulge : _pos;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(HRadius.md),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          _segW = c.maxWidth / widget.labels.length;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final i = _indexAt(d.localPosition.dx);
              if (widget.disabled.contains(i)) return;
              if (i != widget.selected) widget.onSelected(i);
            },
            onHorizontalDragStart: _dragStart,
            onHorizontalDragUpdate: (d) => _dragUpdate(d.localPosition.dx),
            onHorizontalDragEnd: (_) => _dragEnd(),
            onHorizontalDragCancel: _dragEnd,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                children: [
                  Positioned(
                    left: leftSegs * _segW,
                    width: (1 + _bulge) * _segW,
                    top: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: blockColor,
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: widget.blockShadow,
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < widget.labels.length; i++)
                        Expanded(
                          child: Container(
                            key: widget.itemKeys != null &&
                                    i < widget.itemKeys!.length
                                ? widget.itemKeys![i]
                                : null,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 120),
                              style: TextStyle(
                                fontSize: widget.fontSize,
                                fontWeight: i == effective
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: widget.disabled.contains(i)
                                    ? labelColor.withValues(alpha: 0.35)
                                    : (i == effective
                                        ? selectedLabelColor
                                        : labelColor),
                              ),
                              child: Text(
                                widget.labels[i],
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
