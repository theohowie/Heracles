// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 统一骨架加载组件（替代全屏/区块居中转圈）：
// · 自适应当前深浅主题与 Hue 色板；
// · 平滑微光扫过动画（Shimmer），无刺眼闪烁；
// · 提供列表/设置卡片（HSkeletonList）、对话（HSkeletonChat）、文档/代码（HSkeletonDocument）三种形态。

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// 骨架微光扫过容器：驱动子树所有骨架块同步闪烁。
class HSkeletonShimmer extends StatefulWidget {
  const HSkeletonShimmer({super.key, required this.child});

  final Widget child;

  @override
  State<HSkeletonShimmer> createState() => _HSkeletonShimmerState();
}

class _HSkeletonShimmerState extends State<HSkeletonShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1350),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final base = h.dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.06);
    final highlight = h.dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.black.withValues(alpha: 0.13);

    return AnimatedBuilder(
      animation: _ctrl,
      child: widget.child,
      builder: (_, child) {
        final slide = _ctrl.value * 2.4 - 0.7;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(-1.0 + slide, -0.2),
            end: Alignment(0.2 + slide, 0.2),
            colors: [base, highlight, base],
            stops: const [0.0, 0.5, 1.0],
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}

/// 单个圆角骨架占位条。
class HSkeletonBox extends StatelessWidget {
  const HSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: h.dark
            ? Colors.white.withValues(alpha: 0.09)
            : Colors.black.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// 通用设置 / 列表页骨架屏（分组标题 + 圆角卡片行）。
class HSkeletonList extends StatelessWidget {
  const HSkeletonList({
    super.key,
    this.groups = 2,
    this.rowsPerGroup = 3,
    this.padding = const EdgeInsets.fromLTRB(
      HSpace.lg,
      HSpace.md,
      HSpace.lg,
      HSpace.xl,
    ),
  });

  final int groups;
  final int rowsPerGroup;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return HSkeletonShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        children: [
          for (var g = 0; g < groups; g++) ...[
            if (g > 0) const SizedBox(height: HSpace.lg),
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 10),
              child: HSkeletonBox(width: 72, height: 15, radius: 6),
            ),
            Container(
              decoration: BoxDecoration(
                color: h.surfaceAlt,
                borderRadius: BorderRadius.circular(HRadius.xl),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var r = 0; r < rowsPerGroup; r++) ...[
                    if (r > 0) ...[
                      const SizedBox(height: 14),
                      Divider(height: 1, color: h.border),
                      const SizedBox(height: 14),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              HSkeletonBox(
                                width: r.isEven ? 136 : 108,
                                height: 16,
                                radius: 6,
                              ),
                              const SizedBox(height: 8),
                              HSkeletonBox(
                                width: r.isEven ? 210 : 168,
                                height: 13,
                                radius: 5,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        const HSkeletonBox(width: 44, height: 26, radius: 13),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 对话消息流骨架屏（左右错落的对话气泡占位）。
class HSkeletonChat extends StatelessWidget {
  const HSkeletonChat({super.key});

  @override
  Widget build(BuildContext context) {
    return HSkeletonShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(HSpace.lg),
        children: const [
          Align(
            alignment: Alignment.centerRight,
            child: HSkeletonBox(width: 210, height: 42, radius: 16),
          ),
          SizedBox(height: 18),
          HSkeletonBox(width: 140, height: 18, radius: 6),
          SizedBox(height: 10),
          HSkeletonBox(height: 15, radius: 6),
          SizedBox(height: 8),
          HSkeletonBox(width: 260, height: 15, radius: 6),
          SizedBox(height: 24),
          Align(
            alignment: Alignment.centerRight,
            child: HSkeletonBox(width: 170, height: 38, radius: 16),
          ),
          SizedBox(height: 18),
          HSkeletonBox(height: 15, radius: 6),
          SizedBox(height: 8),
          HSkeletonBox(height: 15, radius: 6),
          SizedBox(height: 8),
          HSkeletonBox(width: 220, height: 15, radius: 6),
        ],
      ),
    );
  }
}

/// 文档 / 代码内容骨架屏（多行不同宽度文本占位）。
class HSkeletonDocument extends StatelessWidget {
  const HSkeletonDocument({
    super.key,
    this.padding = const EdgeInsets.all(HSpace.lg),
  });

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return HSkeletonShimmer(
      child: Padding(
        padding: padding,
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HSkeletonBox(width: 160, height: 20, radius: 6),
            SizedBox(height: 16),
            HSkeletonBox(height: 14, radius: 5),
            SizedBox(height: 10),
            HSkeletonBox(width: 280, height: 14, radius: 5),
            SizedBox(height: 10),
            HSkeletonBox(width: 220, height: 14, radius: 5),
            SizedBox(height: 18),
            HSkeletonBox(height: 14, radius: 5),
            SizedBox(height: 10),
            HSkeletonBox(width: 250, height: 14, radius: 5),
            SizedBox(height: 10),
            HSkeletonBox(width: 190, height: 14, radius: 5),
          ],
        ),
      ),
    );
  }
}
