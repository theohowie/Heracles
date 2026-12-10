// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 输入框上边框像素宠物浮层：
// · 叠放在 ChatScreen 消息区域 Stack 顶部，bottom = 0 即输入框上边框（活动地面）；
// · 平时自主散步、停顿休息、随机转向；
// · 仅宠物本体响应拖拽（其余区域手势完全穿透，不挡聊天滚动）；
// · 拖拽纵向严格限制 y >= 0（绝不能拖到输入框上边框以下），松手后受重力下落并轻弹落地。

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../models/pet_sprite.dart';
import '../theme/app_theme.dart';

class PixelPetOverlay extends StatefulWidget {
  const PixelPetOverlay({
    super.key,
    required this.sprite,
    this.spriteSize = 54,
  });

  final PetSprite sprite;
  final double spriteSize;

  @override
  State<PixelPetOverlay> createState() => _PixelPetOverlayState();
}

enum _PetMode { walk, idle, drag, fall }

class _PixelPetOverlayState extends State<PixelPetOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final math.Random _rng = math.Random();

  double _x = 28;
  double _y = 0; // 距输入框上边框（地面）的高度，严格 >= 0
  double _vx = 42;
  double _vy = 0;
  bool _facingLeft = false;
  _PetMode _mode = _PetMode.walk;
  double _modeTimer = 2.6;
  double _animTime = 0;
  Duration _lastTick = Duration.zero;
  double _stageW = 360;
  double _stageH = 300;
  bool _initializedX = false;

  static const double _edgePad = 8;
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
    final maxY = math.max(0.0, _stageH - widget.spriteSize - 8);
    setState(() {
      _x = (_x + details.delta.dx).clamp(_edgePad, maxX);
      // 向上拖 delta.dy < 0 ⇒ 高度 _y 增加；严格限制 _y >= 0，不能拖到输入框上边框下面！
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

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        _stageW = constraints.maxWidth.isFinite ? constraints.maxWidth : 360;
        _stageH = constraints.maxHeight.isFinite ? constraints.maxHeight : 300;
        final maxX = math.max(_edgePad, _stageW - widget.spriteSize - _edgePad);
        final maxY = math.max(0.0, _stageH - widget.spriteSize - 8);
        if (!_initializedX) {
          _initializedX = true;
          _x = (_stageW * 0.25).clamp(_edgePad, maxX);
        } else {
          _x = _x.clamp(_edgePad, maxX);
          _y = _y.clamp(0.0, maxY);
        }

        final shadowScale = (1.0 - _y / 220.0).clamp(0.35, 1.0);
        final shadowW = (widget.spriteSize * 0.62 * shadowScale);

        return Stack(
          clipBehavior: Clip.none,
          children: [
            // 地面投影（贴在输入框上边框，不拦截触摸）
            Positioned(
              left: _x + (widget.spriteSize - shadowW) / 2,
              bottom: 1,
              child: IgnorePointer(
                child: Container(
                  width: shadowW,
                  height: 3,
                  color: h.text.withValues(alpha: 0.14 * shadowScale),
                ),
              ),
            ),
            // 仅宠物本体包围盒响应拖拽，其余区域 100% 穿透
            Positioned(
              key: const Key('pixel-pet-actor'),
              left: _x - _hitPad,
              bottom: _y,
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
}
