// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一滑轨父组件**：[HSlider]。
//
// 全宽圆角轨道（`h.border` 未选 + `h.text` 已选）+ 弹簧缩放圆形滑钮（按下放大 1.14×），
// 支持连续值与离散档位（[divisions]）、可选上方标题与实时读数（统一 `kBodySize`）。

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// 统一滑轨组件。
class HSlider extends StatefulWidget {
  const HSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.label,
    this.valueText,
    this.activeColor,
  }) : assert(max > min, 'HSlider max must be greater than min');

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;

  /// 可选离散分档数（如 4 表示 5 个停靠点）；null = 连续滑轨。
  final int? divisions;

  /// 可选左上角标题。
  final String? label;

  /// 可选右上角当前值读数（配合 [label] 或独立显示）。
  final String? valueText;

  /// 可选自定义激活色（默认 `h.text`）。
  final Color? activeColor;

  /// 创建滑轨组件的状态实例。
  @override
  State<HSlider> createState() => _HSliderState();
}

class _HSliderState extends State<HSlider> {
  bool _dragging = false;
  static const double _thumbR = 13.5;
  static const double _trackH = 5.5;
  static const double _sliderH = 36.0;

  /// 将原始值限幅并在配置了 [divisions] 时吸附到最近离散刻度。
  double _snap(double raw) {
    final clamped = raw.clamp(widget.min, widget.max);
    final div = widget.divisions;
    if (div == null || div <= 0) return clamped;
    final step = (widget.max - widget.min) / div;
    final idx = ((clamped - widget.min) / step).round().clamp(0, div);
    return (widget.min + idx * step).clamp(widget.min, widget.max);
  }

  /// 根据点击或拖拽的局部水平坐标计算新值并触发 `onChanged`。
  void _seek(double dx, double w) {
    final cb = widget.onChanged;
    if (cb == null) return;
    final span = (w - 2 * _thumbR).clamp(1.0, double.infinity);
    final t = ((dx - _thumbR) / span).clamp(0.0, 1.0);
    final next = _snap(widget.min + t * (widget.max - widget.min));
    if (next != widget.value) cb(next);
  }

  /// 构建滑轨、离散刻度点、缩放滑钮及可选标题读数栏。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final enabled = widget.onChanged != null;
    final active = widget.activeColor ?? h.text;
    final t = ((widget.value - widget.min) / (widget.max - widget.min))
        .clamp(0.0, 1.0);

    final track = Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final cx = _thumbR + t * (w - 2 * _thumbR).clamp(0.0, double.infinity);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: enabled
                ? (d) {
                    setState(() => _dragging = true);
                    _seek(d.localPosition.dx, w);
                  }
                : null,
            onHorizontalDragUpdate:
                enabled ? (d) => _seek(d.localPosition.dx, w) : null,
            onHorizontalDragEnd: enabled
                ? (_) {
                    setState(() => _dragging = false);
                    widget.onChangeEnd?.call(widget.value);
                  }
                : null,
            onHorizontalDragCancel:
                enabled ? () => setState(() => _dragging = false) : null,
            onTapDown: enabled
                ? (d) {
                    _seek(d.localPosition.dx, w);
                    widget.onChangeEnd?.call(widget.value);
                  }
                : null,
            child: SizedBox(
              height: _sliderH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // 背景轨
                  Positioned(
                    left: 0,
                    right: 0,
                    top: (_sliderH - _trackH) / 2,
                    child: Container(
                      height: _trackH,
                      decoration: BoxDecoration(
                        color: h.border,
                        borderRadius: BorderRadius.circular(HRadius.pill),
                      ),
                    ),
                  ),
                  // 激活轨
                  Positioned(
                    left: 0,
                    top: (_sliderH - _trackH) / 2,
                    child: Container(
                      width: cx,
                      height: _trackH,
                      decoration: BoxDecoration(
                        color: active,
                        borderRadius: BorderRadius.circular(HRadius.pill),
                      ),
                    ),
                  ),
                  // 离散刻度点（仅 divisions > 0 时显示）
                  if (widget.divisions != null && widget.divisions! > 1)
                    for (var i = 1; i < widget.divisions!; i++)
                      Positioned(
                        left: _thumbR +
                            (i / widget.divisions!) *
                                (w - 2 * _thumbR).clamp(0.0, double.infinity) -
                            2,
                        top: (_sliderH - 4) / 2,
                        child: IgnorePointer(
                          child: Container(
                            width: 4,
                            height: 4,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: (i / widget.divisions!) <= t
                                  ? h.bg.withValues(alpha: 0.65)
                                  : h.textFaint.withValues(alpha: 0.45),
                            ),
                          ),
                        ),
                      ),
                  // 滑钮
                  Positioned(
                    left: cx - _thumbR,
                    top: _sliderH / 2 - _thumbR,
                    child: AnimatedScale(
                      scale: _dragging ? 1.14 : 1.0,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutBack,
                      child: Container(
                        width: _thumbR * 2,
                        height: _thumbR * 2,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: h.dark
                                ? Colors.transparent
                                : h.border,
                            width: 1,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: _dragging ? 0.30 : 0.20),
                              blurRadius: _dragging ? 10 : 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (widget.label == null && widget.valueText == null) return track;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (widget.label != null)
              Expanded(
                child: Text(
                  widget.label!,
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w500,
                    color: h.text,
                  ),
                ),
              )
            else
              const Spacer(),
            if (widget.valueText != null)
              Text(
                widget.valueText!,
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.textDim,
                ),
              ),
          ],
        ),
        const SizedBox(height: HSpace.xs),
        track,
      ],
    );
  }
}
