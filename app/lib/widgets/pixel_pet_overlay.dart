// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 输入框上边框像素宠物浮层：
// · 叠放在 ChatScreen body 外层 Stack 顶部，绘制在 InputBar 上边框之前；
// · 通过 [PetGroundMeasurer] 实时读取 InputBar 高度，减去 [groundInset]（上外边距 + 脚部微内嵌），
//   使宠物双脚与地面投影自然踩在输入框上边框线上（内嵌 5dp，贴合参考图质感）；
// · 仅宠物本体响应拖拽（其余区域手势完全穿透，不挡聊天滚动与输入）；
// · 拖拽纵向严格限制 y >= 0（绝不能拖到输入框上边框以下），松手后受重力下落并轻弹落地。

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../models/pet_sprite.dart';
import '../theme/app_theme.dart';

/// 零额外重建开销的高度测量器：把子组件（如 `InputBar`）的实际渲染高度同步写入 [heightNotifier]。
class PetGroundMeasurer extends SingleChildRenderObjectWidget {
  const PetGroundMeasurer({
    super.key,
    required this.heightNotifier,
    required super.child,
  });

  final ValueNotifier<double> heightNotifier;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPetGroundMeasurer(heightNotifier);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderObject renderObject,
  ) {
    (renderObject as _RenderPetGroundMeasurer).heightNotifier = heightNotifier;
  }
}

class _RenderPetGroundMeasurer extends RenderProxyBox {
  _RenderPetGroundMeasurer(this.heightNotifier);

  ValueNotifier<double> heightNotifier;
  double _lastReported = -1;

  @override
  void performLayout() {
    super.performLayout();
    final h = size.height;
    if ((h - _lastReported).abs() > 0.5) {
      _lastReported = h;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if ((heightNotifier.value - h).abs() > 0.5) {
          heightNotifier.value = h;
        }
      });
    }
  }
}

class PixelPetOverlay extends StatefulWidget {
  const PixelPetOverlay({
    super.key,
    required this.sprite,
    this.spriteSize = 52,
    this.groundHeightListenable,
    this.groundInset = 16.0,
  });

  final PetSprite sprite;
  final double spriteSize;

  /// `InputBar` 实测总高度（含顶部外边距）。
  final ValueListenable<double>? groundHeightListenable;

  /// 从 `InputBar` 顶部向下内嵌的像素：10dp 上外边距 + 6dp 脚部微微嵌入上边框线。
  final double groundInset;

  @override
  State<PixelPetOverlay> createState() => _PixelPetOverlayState();
}

enum _PetMode { walk, idle, drag, fall }

class _PixelPetOverlayState extends State<PixelPetOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final math.Random _rng = math.Random();

  double _x = 36;
  double _y = 0; // 距输入框上边框（地面）的高度，严格 >= 0
  double _vx = 42;
  double _vy = 0;
  bool _facingLeft = false;
  _PetMode _mode = _PetMode.walk;
  double _modeTimer = 2.6;
  double _animTime = 0;
  Duration _lastTick = Duration.zero;
  double _stageW = 360;
  double _stageH = 600;
  bool _initializedX = false;

  /// 避开输入卡左右圆角，让宠物稳稳踩在平坦的上边框线上。
  static const double _edgePad = 24;
  static const double _hitPad = 10;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  double _currentGroundBottom() {
    final raw = widget.groundHeightListenable?.value ?? 0.0;
    if (raw <= 0) return 0.0;
    final maxGround = math.max(0.0, _stageH - widget.spriteSize - 8);
    return (raw - widget.groundInset).clamp(0.0, maxGround);
  }

  void _onTick(Duration elapsed) {
    if (_lastTick == Duration.zero) {
      _lastTick = elapsed;
      return;
    }
    final dt = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastTick = elapsed;
    if (dt <= 0) return;

    _animTime += dt;
    final maxX = math.max(_edgePad, _stageW - widget.spriteSize - _edgePad);

    var dirty = false;

    switch (_mode) {
      case _PetMode.drag:
        dirty = true;
      case _PetMode.fall:
        _vy -= 1080 * dt;
        _y += _vy * dt;
        if (_y <= 0) {
          _y = 0;
          if (_vy.abs() > 150) {
            _vy = -_vy * 0.28;
          } else {
            _vy = 0;
            _mode = _PetMode.idle;
            _modeTimer = 0.9 + _rng.nextDouble() * 0.8;
          }
        }
        dirty = true;
      case _PetMode.walk:
        _modeTimer -= dt;
        _x += _vx * dt;
        if (_x <= _edgePad) {
          _x = _edgePad;
          _vx = _vx.abs();
        } else if (_x >= maxX) {
          _x = maxX;
          _vx = -_vx.abs();
        }
        _facingLeft = _vx < 0;
        if (_modeTimer <= 0) {
          _mode = _PetMode.idle;
          _modeTimer = 1.4 + _rng.nextDouble() * 2.0;
        }
        dirty = true;
      case _PetMode.idle:
        _modeTimer -= dt;
        if (_modeTimer <= 0) {
          _mode = _PetMode.walk;
          _modeTimer = 2.0 + _rng.nextDouble() * 3.0;
          if (_rng.nextBool()) {
            _vx = -_vx;
            _facingLeft = _vx < 0;
          }
          dirty = true;
        }
    }

    if (dirty && mounted) {
      setState(() {});
    }
  }

  void _onPanStart(DragStartDetails details) {
    setState(() {
      _mode = _PetMode.drag;
      _vy = 0;
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final maxX = math.max(_edgePad, _stageW - widget.spriteSize - _edgePad);
    final groundBottom = _currentGroundBottom();
    final maxY = math.max(0.0, _stageH - groundBottom - widget.spriteSize - 8);
    setState(() {
      _x = (_x + details.delta.dx).clamp(_edgePad, maxX);
      // 向上拖 delta.dy < 0 ⇒ 高度 _y 增加；严格限制 _y >= 0，不能拖到输入框上边框以下！
      _y = (_y - details.delta.dy).clamp(0.0, maxY);
      if (details.delta.dx.abs() > 0.5) {
        _facingLeft = details.delta.dx < 0;
      }
    });
  }

  void _onPanEnd(DragEndDetails details) {
    setState(() {
      if (_y > 1) {
        _mode = _PetMode.fall;
        _vy = (-details.velocity.pixelsPerSecond.dy).clamp(-200.0, 260.0);
      } else {
        _y = 0;
        _vy = 0;
        _mode = _PetMode.walk;
        _modeTimer = 2.2;
      }
    });
  }

  void _onPanCancel() {
    setState(() {
      if (_y > 1) {
        _mode = _PetMode.fall;
        _vy = 0;
      } else {
        _y = 0;
        _mode = _PetMode.idle;
      }
    });
  }

  String get _currentFrame {
    switch (_mode) {
      case _PetMode.drag:
      case _PetMode.fall:
        return 'drag';
      case _PetMode.walk:
        return ((_animTime * 5).floor() % 2 == 0) ? 'walk1' : 'walk2';
      case _PetMode.idle:
        return 'idle';
    }
  }

  Widget _buildStage(BuildContext context, double groundBottom) {
    final h = Hue.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        _stageW = constraints.maxWidth.isFinite ? constraints.maxWidth : 360;
        _stageH = constraints.maxHeight.isFinite ? constraints.maxHeight : 600;
        final maxX = math.max(_edgePad, _stageW - widget.spriteSize - _edgePad);
        final effectiveGround = groundBottom.clamp(
          0.0,
          math.max(0.0, _stageH - widget.spriteSize - 8),
        );
        final maxY =
            math.max(0.0, _stageH - effectiveGround - widget.spriteSize - 8);
        if (!_initializedX) {
          _initializedX = true;
          _x = (_stageW * 0.25).clamp(_edgePad, maxX);
        } else {
          _x = _x.clamp(_edgePad, maxX);
          _y = _y.clamp(0.0, maxY);
        }

        final shadowScale = (1.0 - _y / 220.0).clamp(0.35, 1.0);
        final shadowW = widget.spriteSize * 0.56 * shadowScale;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            // 脚底地面投影（贴合内嵌在输入框上边框内侧，不拦截触摸）
            Positioned(
              left: _x + (widget.spriteSize - shadowW) / 2,
              bottom: (effectiveGround - 2).clamp(0.0, _stageH).toDouble(),
              child: IgnorePointer(
                child: Container(
                  width: shadowW,
                  height: 3,
                  color: h.text.withValues(alpha: 0.20 * shadowScale),
                ),
              ),
            ),
            // 仅宠物本体包围盒响应拖拽，其余区域 100% 穿透
            Positioned(
              key: const Key('pixel-pet-actor'),
              left: _x - _hitPad,
              bottom: effectiveGround + _y,
              width: widget.spriteSize + _hitPad * 2,
              height: widget.spriteSize + _hitPad,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: _onPanStart,
                onPanUpdate: _onPanUpdate,
                onPanEnd: _onPanEnd,
                onPanCancel: _onPanCancel,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: PetSpriteView(
                    sprite: widget.sprite,
                    frame: _currentFrame,
                    size: widget.spriteSize,
                    flipX: _facingLeft,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = widget.groundHeightListenable;
    if (listenable == null) {
      return _buildStage(context, 0);
    }
    return ValueListenableBuilder<double>(
      valueListenable: listenable,
      builder: (context, rawHeight, _) {
        if (rawHeight <= 0) return const SizedBox.shrink();
        final groundBottom = math.max(0.0, rawHeight - widget.groundInset);
        return _buildStage(context, groundBottom);
      },
    );
  }
}
