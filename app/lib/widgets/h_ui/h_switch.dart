// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一弹性开关父组件**：[HSwitch]。
//
// 50×30 圆角轨道 + 26 圆钮，切换时滑块沿运动方向拉长成果冻再落位；
// 支持点击与横向拖拽；支持 `optimistic`（默认 true；权限页传 false 等真值对齐）。
// 关态轨道用 `h.border`（深浅主题与 surfaceAlt 卡面均有清晰对比），开态用 `h.text`。

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// 统一弹性开关。
class HSwitch extends StatefulWidget {
  const HSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.optimistic = true,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool optimistic;

  /// 创建弹性开关组件的状态实例。
  @override
  State<HSwitch> createState() => _HSwitchState();
}

class _HSwitchState extends State<HSwitch> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );

  double _from = 0;
  double _to = 0;
  double? _dragPos;

  /// 根据初始开关状态设置滑块起始位置。
  @override
  void initState() {
    super.initState();
    _from = _to = widget.value ? 1 : 0;
    _c.value = 1;
  }

  /// 外部状态变更时触发滑块向新目标位平滑过渡，避免手势落位后重复播放动画。
  @override
  void didUpdateWidget(HSwitch old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      final target = widget.value ? 1.0 : 0.0;
      // 如果用户刚刚手势拖到位（或乐观动画已经朝同一目标走/已落位），
      // 不要再重播一遍动画（修复松手后重复播放动效的 bug）。
      if ((_to - target).abs() < 0.01 &&
          (_c.isAnimating || (_c.value >= 1.0 && (_from - target).abs() < 0.01 || _c.value >= 1.0))) {
        return;
      }
      _animateTo(target);
    }
  }

  /// 释放开关动画控制器。
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// 获取当前滑块在 `[0, 1]` 区间的归一化位置。
  double get _pos {
    if (_dragPos != null) return _dragPos!;
    final t = Curves.easeOutCubic.transform(_c.value);
    return _from + (_to - _from) * t;
  }

  /// 计算切换动画过程中的果冻横向拉伸比例。
  double get _stretch {
    if (_dragPos != null || !_c.isAnimating) return 0;
    return 0.38 *
        (1 - (2 * _c.value - 1).abs()).clamp(0.0, 1.0) *
        (1 - _c.value * 0.15);
  }

  /// 启动滑块从当前或指定起点向目标状态的切换动画。
  void _animateTo(double target, {double? from}) {
    final start = from ?? _pos;
    _from = start;
    _to = target;
    if ((target - start).abs() < 0.01) {
      _from = target;
      _c.value = 1.0;
      setState(() {});
      return;
    }
    _c.forward(from: 0);
  }

  /// 点击切换开关状态并按需执行乐观动画。
  void _toggle() {
    final target = widget.value ? 0.0 : 1.0;
    if (widget.optimistic) _animateTo(target);
    widget.onChanged?.call(target == 1);
  }

  /// 构建带点击与横向拖拽手势的 50×30 弹性开关视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final enabled = widget.onChanged != null;
    return Semantics(
      toggled: widget.value,
      button: true,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? _toggle : null,
        onHorizontalDragStart: enabled
            ? (_) {
                _c.stop();
                _dragPos = _pos;
              }
            : null,
        onHorizontalDragUpdate: enabled
            ? (d) {
                setState(() {
                  _dragPos =
                      ((_dragPos ?? _pos) + d.delta.dx / 20).clamp(0.0, 1.0);
                });
              }
            : null,
        onHorizontalDragEnd: enabled
            ? (_) {
                final pos = _dragPos ?? _pos;
                _dragPos = null;
                final target = pos > 0.5 ? 1.0 : 0.0;
                if (widget.optimistic) {
                  // 从用户实际松手的位置继续落位；已拖到底就直接定格，不重播动画
                  _animateTo(target, from: pos);
                } else {
                  setState(() {});
                }
                if ((target == 1) != widget.value) {
                  widget.onChanged?.call(target == 1);
                }
              }
            : null,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final pos = _pos;
            final track = Color.lerp(h.border, h.text, pos)!;
            final knobColor = Color.lerp(h.surface, h.bg, pos)!;
            final knobW = 26 * (1 + _stretch);
            final cx = 15 + 20 * pos;
            return Opacity(
              opacity: enabled ? 1 : 0.45,
              child: SizedBox(
                width: 50,
                height: 30,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: track,
                          borderRadius: BorderRadius.circular(HRadius.pill),
                        ),
                      ),
                    ),
                    Positioned(
                      left: cx - knobW / 2,
                      top: 2,
                      child: Container(
                        width: knobW,
                        height: 26,
                        decoration: BoxDecoration(
                          color: knobColor,
                          borderRadius: BorderRadius.circular(HRadius.pill),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22),
                              blurRadius: 5,
                              offset: const Offset(0, 1.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
