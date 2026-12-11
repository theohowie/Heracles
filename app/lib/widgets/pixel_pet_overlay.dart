// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 输入框上边框像素宠物浮层（完整 6 套交互动作）：
// 1. 任务完成时的动作（celebrate）：监听 [celebrateTrigger]，连跳欢呼 + 像素金星粒子；
// 2. 向左走的动作（walkLeft）：朝左两帧踏步巡逻；
// 3. 向右走的动作（walkRight）：朝右两帧踏步巡逻；
// 4. 点击后的动作（tap）：轻点宠物触发俏皮小跳 + 像素爱心冒泡；
// 5. 被移动的动作（drag）：拖拽悬空帧 + 随拖动速度自然左右钟摆摇晃；
// 6. 下落的动作（fall）：独立下落帧 + 重力加速 + 落地瞬间弹性挤压回弹（绝不低于输入框上边框）。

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

  /// 创建用于同步子组件高度的渲染对象。
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPetGroundMeasurer(heightNotifier);

  /// 更新渲染对象持有的高度通知器。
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

  /// 完成布局并在帧后将变更的高度写入 [heightNotifier]。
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
    this.spriteSize = 64,
    this.groundHeightListenable,
    this.groundInset = 16.0,
    this.celebrateTrigger,
  });

  final PetSprite sprite;
  final double spriteSize;

  /// `InputBar` 实测总高度（含顶部外边距）。
  final ValueListenable<double>? groundHeightListenable;

  /// 从 `InputBar` 顶部向下内嵌的像素：10dp 上外边距 + 6dp 脚部微微嵌入上边框线。
  final double groundInset;

  /// 任务完成触发器（值递增时触发宠物「任务完成庆祝动作」）。
  final ValueListenable<int>? celebrateTrigger;

  /// 创建像素宠物浮层的状态对象。
  @override
  State<PixelPetOverlay> createState() => _PixelPetOverlayState();
}

enum _PetMode { walkLeft, walkRight, idle, tap, drag, fall, celebrate }

class _PixelPetOverlayState extends State<PixelPetOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final math.Random _rng = math.Random();

  double _x = 36;
  double _y = 0; // 距输入框上边框（地面）的高度，严格 >= 0
  double _vy = 0;
  bool _facingLeft = false;
  _PetMode _mode = _PetMode.walkRight;
  double _modeTimer = 2.6;
  double _animTime = 0;
  Duration _lastTick = Duration.zero;
  double _stageW = 360;
  double _stageH = 600;
  bool _initializedX = false;

  // 触感动画辅助状态
  double _dragTilt = 0; // 被移动时的钟摆倾角（弧度）
  double _landSquash = 0; // 落地瞬间的弹性挤压系数 (0..1)
  double _fxTimer = 0; // 顶部像素特效（爱心 / 庆祝金星）剩余时间
  double _fxDuration = 0.85;
  bool _fxIsCelebrate = false;

  static const double _walkSpeed = 44;
  static const double _edgePad = 24;
  static const double _hitPad = 10;

  /// 初始化庆祝事件监听并启动逐帧驱动的 Ticker。
  @override
  void initState() {
    super.initState();
    widget.celebrateTrigger?.addListener(_onCelebrateTriggered);
    _ticker = createTicker(_onTick)..start();
  }

  /// 在组件更新时重新绑定 `celebrateTrigger` 监听。
  @override
  void didUpdateWidget(covariant PixelPetOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.celebrateTrigger != widget.celebrateTrigger) {
      oldWidget.celebrateTrigger?.removeListener(_onCelebrateTriggered);
      widget.celebrateTrigger?.addListener(_onCelebrateTriggered);
    }
  }

  /// 移除事件监听并释放 Ticker 资源。
  @override
  void dispose() {
    widget.celebrateTrigger?.removeListener(_onCelebrateTriggered);
    _ticker.dispose();
    super.dispose();
  }

  /// 响应任务完成触发器，切换为连跳庆祝动作并播放金星特效。
  void _onCelebrateTriggered() {
    if (!mounted || _mode == _PetMode.drag) return;
    setState(() {
      _mode = _PetMode.celebrate;
      _modeTimer = 2.6;
      _vy = 320;
      _fxIsCelebrate = true;
      _fxDuration = 2.6;
      _fxTimer = 2.6;
      _dragTilt = 0;
    });
  }

  /// 计算宠物当前脚底基准线距离底部的安全高度。
  double _currentGroundBottom() {
    final raw = widget.groundHeightListenable?.value ?? 0.0;
    if (raw <= 0) return 0.0;
    final maxGround = math.max(0.0, _stageH - widget.spriteSize - 8);
    return (raw - widget.groundInset).clamp(0.0, maxGround);
  }

  /// 每帧推进宠物物理状态、巡逻计时与粒子特效进度。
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

    if (_landSquash > 0) {
      _landSquash = math.max(0.0, _landSquash - dt * 6.5);
      dirty = true;
    }
    if (_fxTimer > 0) {
      _fxTimer = math.max(0.0, _fxTimer - dt);
      dirty = true;
    }
    if (_mode != _PetMode.drag && _dragTilt.abs() > 0.002) {
      _dragTilt *= math.pow(0.02, dt).toDouble();
      if (_dragTilt.abs() <= 0.002) _dragTilt = 0;
      dirty = true;
    }

    switch (_mode) {
      case _PetMode.drag:
        // 拖拽悬空时倾角缓慢回中
        _dragTilt *= math.pow(0.08, dt).toDouble();
        dirty = true;

      case _PetMode.fall:
        _vy -= 1120 * dt;
        _y += _vy * dt;
        if (_y <= 0) {
          _y = 0;
          if (_vy.abs() > 160) {
            _landSquash = 1.0;
            _vy = -_vy * 0.28;
          } else {
            _vy = 0;
            _landSquash = 0.65;
            _mode = _PetMode.idle;
            _modeTimer = 0.8 + _rng.nextDouble() * 0.7;
          }
        }
        dirty = true;

      case _PetMode.tap:
        _modeTimer -= dt;
        if (_y > 0 || _vy != 0) {
          _vy -= 1120 * dt;
          _y += _vy * dt;
          if (_y <= 0) {
            _y = 0;
            _vy = 0;
            _landSquash = 0.6;
          }
        }
        if (_modeTimer <= 0 && _y <= 0) {
          _mode = _rng.nextBool() ? _PetMode.walkLeft : _PetMode.walkRight;
          _facingLeft = _mode == _PetMode.walkLeft;
          _modeTimer = 2.0 + _rng.nextDouble() * 2.4;
        }
        dirty = true;

      case _PetMode.celebrate:
        _modeTimer -= dt;
        _vy -= 1180 * dt;
        _y += _vy * dt;
        if (_y <= 0) {
          _y = 0;
          if (_modeTimer > 0.35) {
            // 欢呼连跳 + 每次落地轻微弹压
            _landSquash = 0.8;
            _vy = 300;
            _facingLeft = !_facingLeft;
          } else {
            _vy = 0;
            _landSquash = 0.5;
            _mode = _PetMode.idle;
            _modeTimer = 1.0;
          }
        }
        dirty = true;

      case _PetMode.walkLeft:
        _modeTimer -= dt;
        _facingLeft = true;
        _x -= _walkSpeed * dt;
        if (_x <= _edgePad) {
          _x = _edgePad;
          _mode = _PetMode.walkRight;
          _facingLeft = false;
        } else if (_modeTimer <= 0) {
          _mode = _PetMode.idle;
          _modeTimer = 1.3 + _rng.nextDouble() * 1.8;
        }
        dirty = true;

      case _PetMode.walkRight:
        _modeTimer -= dt;
        _facingLeft = false;
        _x += _walkSpeed * dt;
        if (_x >= maxX) {
          _x = maxX;
          _mode = _PetMode.walkLeft;
          _facingLeft = true;
        } else if (_modeTimer <= 0) {
          _mode = _PetMode.idle;
          _modeTimer = 1.3 + _rng.nextDouble() * 1.8;
        }
        dirty = true;

      case _PetMode.idle:
        _modeTimer -= dt;
        if (_modeTimer <= 0) {
          _mode = _rng.nextBool() ? _PetMode.walkLeft : _PetMode.walkRight;
          _facingLeft = _mode == _PetMode.walkLeft;
          _modeTimer = 2.0 + _rng.nextDouble() * 2.8;
          dirty = true;
        }
    }

    if (dirty && mounted) {
      setState(() {});
    }
  }

  /// 处理轻点交互，触发小跳动作与爱心气泡特效。
  void _onTap() {
    if (_mode == _PetMode.drag) return;
    setState(() {
      _mode = _PetMode.tap;
      _modeTimer = 0.85;
      if (_y <= 1) {
        _vy = 260;
      }
      _fxIsCelebrate = false;
      _fxDuration = 0.85;
      _fxTimer = 0.85;
    });
  }

  /// 开始拖拽宠物，进入悬空拖拽状态并清零垂直速度。
  void _onPanStart(DragStartDetails details) {
    setState(() {
      _mode = _PetMode.drag;
      _vy = 0;
      _landSquash = 0;
    });
  }

  /// 更新拖拽坐标、朝向及随横向速度变化的钟摆倾角。
  void _onPanUpdate(DragUpdateDetails details) {
    final maxX = math.max(_edgePad, _stageW - widget.spriteSize - _edgePad);
    final groundBottom = _currentGroundBottom();
    final maxY = math.max(0.0, _stageH - groundBottom - widget.spriteSize - 8);
    setState(() {
      _x = (_x + details.delta.dx).clamp(_edgePad, maxX);
      // 严格限制 _y >= 0，绝不能拖到输入框上边框以下
      _y = (_y - details.delta.dy).clamp(0.0, maxY);
      if (details.delta.dx.abs() > 0.5) {
        _facingLeft = details.delta.dx < 0;
      }
      // 被移动时的自然钟摆倾角
      _dragTilt = (_dragTilt * 0.65 + details.delta.dx * 0.025).clamp(-0.32, 0.32);
    });
  }

  /// 结束拖拽，悬空时切换为下落状态，贴地时恢复巡逻。
  void _onPanEnd(DragEndDetails details) {
    setState(() {
      if (_y > 1) {
        _mode = _PetMode.fall;
        _vy = (-details.velocity.pixelsPerSecond.dy).clamp(-200.0, 260.0);
      } else {
        _y = 0;
        _vy = 0;
        _mode = _facingLeft ? _PetMode.walkLeft : _PetMode.walkRight;
        _modeTimer = 2.2;
      }
    });
  }

  /// 拖拽手势取消时按当前高度恢复下落或待机状态。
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

  /// 返回当前动作模式与动画相位对应的精灵帧名称。
  String get _currentFrame {
    switch (_mode) {
      case _PetMode.drag:
        return 'drag';
      case _PetMode.fall:
        return 'fall';
      case _PetMode.tap:
        return 'tap';
      case _PetMode.celebrate:
        return 'celebrate';
      case _PetMode.walkLeft:
      case _PetMode.walkRight:
        return ((_animTime * 5.5).floor() % 2 == 0) ? 'walk1' : 'walk2';
      case _PetMode.idle:
        return 'idle';
    }
  }

  /// 构建包含地面投影、头顶特效与可交互宠物本体的舞台层。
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
        final sx = 1.0 + _landSquash * 0.14;
        final sy = 1.0 - _landSquash * 0.14;

        final fxProgress =
            _fxDuration > 0 ? (1.0 - (_fxTimer / _fxDuration)).clamp(0.0, 1.0) : 1.0;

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
            // 点击爱心 / 任务完成庆祝金星像素特效（不拦截触摸）
            if (_fxTimer > 0)
              Positioned(
                left: _x,
                bottom: effectiveGround + _y + widget.spriteSize - 4 + fxProgress * 20,
                width: widget.spriteSize,
                height: 22,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: (1.0 - fxProgress * 0.85).clamp(0.0, 1.0),
                    child: CustomPaint(
                      painter: _PetFxPainter(
                        celebrate: _fxIsCelebrate,
                        phase: _animTime,
                      ),
                    ),
                  ),
                ),
              ),
            // 仅宠物本体包围盒响应点击与拖拽，其余区域 100% 穿透
            Positioned(
              key: const Key('pixel-pet-actor'),
              left: _x - _hitPad,
              bottom: effectiveGround + _y,
              width: widget.spriteSize + _hitPad * 2,
              height: widget.spriteSize + _hitPad,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _onTap,
                onPanStart: _onPanStart,
                onPanUpdate: _onPanUpdate,
                onPanEnd: _onPanEnd,
                onPanCancel: _onPanCancel,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Transform.rotate(
                    angle: _dragTilt,
                    alignment: Alignment.topCenter,
                    child: Transform(
                      alignment: Alignment.bottomCenter,
                      transform: Matrix4.diagonal3Values(sx, sy, 1.0),
                      child: PetSpriteView(
                        sprite: widget.sprite,
                        frame: _currentFrame,
                        size: widget.spriteSize,
                        flipX: _facingLeft,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 根据地面高度监听构建像素宠物浮层。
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

/// 像素风头顶小特效：点击时冒像素爱心，任务完成时冒三颗闪烁金星。
class _PetFxPainter extends CustomPainter {
  const _PetFxPainter({required this.celebrate, required this.phase});

  final bool celebrate;
  final double phase;

  static const List<String> _heart = <String>[
    '.rr.rr.',
    'rrrrrrr',
    'rrrrrrr',
    '.rrrrr.',
    '..rrr..',
    '...r...',
  ];

  static const List<String> _star = <String>[
    '..y..',
    '..y..',
    'yyyyy',
    '..y..',
    '..y..',
  ];

  /// 按字符点阵网格在画布上逐像素绘制迷你图案。
  void _drawMini(Canvas canvas, List<String> grid, double ox, double oy, double px, Color color) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = false;
    for (var r = 0; r < grid.length; r++) {
      final row = grid[r];
      for (var c = 0; c < row.length; c++) {
        if (row[c] == '.') continue;
        canvas.drawRect(
          Rect.fromLTWH(ox + c * px, oy + r * px, px, px),
          paint,
        );
      }
    }
  }

  /// 绘制点击爱心或任务完成时的三颗闪烁金星特效。
  @override
  void paint(Canvas canvas, Size size) {
    if (!celebrate) {
      const px = 2.0;
      final ox = (size.width - 7 * px) / 2;
      _drawMini(canvas, _heart, ox, 4, px, const Color(0xFFF43F5E));
      return;
    }
    final blink = ((phase * 8).floor() % 2 == 0);
    final gold = blink ? const Color(0xFFF59E0B) : const Color(0xFFFBBF24);
    final accent = blink ? const Color(0xFF22C55E) : const Color(0xFFF59E0B);
    _drawMini(canvas, _star, size.width * 0.14, 6, 2.0, accent);
    _drawMini(canvas, _star, size.width * 0.44, 1, 2.2, gold);
    _drawMini(canvas, _star, size.width * 0.74, 6, 2.0, accent);
  }

  /// 判断特效类型或闪烁帧是否变化以决定是否重绘。
  @override
  bool shouldRepaint(covariant _PetFxPainter oldDelegate) =>
      oldDelegate.celebrate != celebrate ||
      (oldDelegate.phase * 8).floor() != (phase * 8).floor();
}
