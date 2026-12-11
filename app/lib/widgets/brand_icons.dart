import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// **品牌 / 专用图标**（Cupertino 字库里没有、又不能将就的两个）。
///
/// ## GitHub 猫（2026-10-27 用户指定）
/// 输入条「连接 Github」原来用的是通用链接图标，用户点名要
/// GitHub 的猫猫（Octocat）官方标记 —— simple-icons 的标准路径，
/// 单色填充，颜色由调用方给（跟随文字色）。
class GitHubIcon extends StatelessWidget {
  const GitHubIcon({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  static const _svg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"/></svg>''';

  /// 渲染单色 GitHub Octocat SVG 图标。
  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      _svg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

/// **git 分支图标**（2026-10-27 用户报：原来的 arrow_branch 与
/// 分享/分支箭头长得一模一样，分不清）。
///
/// 画的是 git-branch 的标准象形：左列上下两个节点 + 右上一个节点，
/// 竖线连左列、弧线从右上节点弯到左下节点（Lucide git-branch 几何，
/// 24 网格描边风）。与任何箭头形图标都不会混。
class GitBranchIcon extends StatelessWidget {
  const GitBranchIcon({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  /// 使用自定义画笔渲染 git 分支图标。
  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _GitBranchPainter(color),
    );
  }
}

class _GitBranchPainter extends CustomPainter {
  const _GitBranchPainter(this.color);

  final Color color;

  /// 绘制由三个圆环节点与连接弧线构成的分支图形。
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    Offset p(double x, double y) => Offset(x * k, y * k);

    // 竖线：左列两节点之间
    canvas.drawLine(p(6, 9), p(6, 15), paint);
    // 弧线：右上节点 (18,6) 底部弯到左下节点 (6,18) 右侧
    // —— 圆心 (9,9)、半径 9 的四分之一圆弧
    canvas.drawArc(
      Rect.fromCircle(center: p(9, 9), radius: 9 * k),
      0,
      3.141592653589793 / 2,
      false,
      paint,
    );
    // 三个节点（描边圆）
    for (final c in [p(6, 6), p(6, 18), p(18, 6)]) {
      canvas.drawCircle(c, 3 * k, paint);
    }
  }

  /// 判断图标颜色变化时是否需要重绘。
  @override
  bool shouldRepaint(_GitBranchPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// **微信线性品牌图标**（经典双对话气泡描边，无大面积实心黑块）。
class WeChatIcon extends StatelessWidget {
  const WeChatIcon({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  static const _svg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">
  <path d="M9.5 4C5.36 4 2 6.8 2 10.25c0 1.95 1.08 3.7 2.77 4.85L4 17.8l2.9-1.2c.82.22 1.69.34 2.6.34"/>
  <circle cx="7" cy="9.4" r="0.7" fill="currentColor" stroke="none"/>
  <circle cx="11.6" cy="9.4" r="0.7" fill="currentColor" stroke="none"/>
  <path d="M15.2 9.8c3.76 0 6.8 2.48 6.8 5.55 0 1.72-.95 3.26-2.44 4.28l.68 2.37-2.58-1.06a8.1 8.1 0 0 1-2.46.38c-3.76 0-6.8-2.48-6.8-5.55 0-3.3 3.04-5.97 6.8-5.97z"/>
  <circle cx="13" cy="14.6" r="0.7" fill="currentColor" stroke="none"/>
  <circle cx="17.3" cy="14.6" r="0.7" fill="currentColor" stroke="none"/>
</svg>''';

  /// 渲染线性双气泡微信 SVG 图标。
  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      _svg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

/// **飞书线性品牌图标**（经典折纸飞翼描边，无大面积实心黑块）。
class FeishuIcon extends StatelessWidget {
  const FeishuIcon({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  static const _svg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">
  <path d="M4.5 5.2L15.8 9.4L20 5.5L13.6 19.2C12.7 20.8 10.6 21.1 9.3 19.9L4.5 15.2V5.2Z"/>
  <path d="M4.5 10.2L12.6 13.4L20 5.5"/>
  <path d="M12.6 13.4L10.8 19.8"/>
</svg>''';

  /// 渲染线性折纸飞翼飞书 SVG 图标。
  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      _svg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

/// **QQ 线性品牌图标**（经典小企鹅轮廓描边，无大面积实心黑块）。
class QqIcon extends StatelessWidget {
  const QqIcon({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  static const _svg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">
  <path d="M12 3c-3.1 0-5.4 2.4-5.4 5.7v1.1c-1.4 1.3-2.4 3.3-2.2 5.2.1.7.7.9 1.2.4l1.1-1.2c.4 1.8 1.4 3.2 2.9 3.9-.8.4-1.4 1-1.3 1.6.1.7 1.3 1.1 2.7.9.4-.1.7-.3 1-.5.3.2.6.4 1 .5 1.4.2 2.6-.2 2.7-.9.1-.6-.5-1.2-1.3-1.6 1.5-.7 2.5-2.1 2.9-3.9l1.1 1.2c.5.5 1.1.3 1.2-.4.2-1.9-.8-3.9-2.2-5.2V8.7C17.4 5.4 15.1 3 12 3Z"/>
  <path d="M7.6 11.4c1.3.9 3 1.3 4.4 1.3s3.1-.4 4.4-1.3"/>
  <circle cx="10.2" cy="8.2" r="0.65" fill="currentColor" stroke="none"/>
  <circle cx="13.8" cy="8.2" r="0.65" fill="currentColor" stroke="none"/>
</svg>''';

  /// 渲染线性企鹅轮廓 QQ SVG 图标。
  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      _svg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}
