// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **图表产出（1.0 DATA-01 收尾 · 2026-11-18）** —— 把统计结果画成 SVG。
//
// ## 为什么是 SVG 而不是 PNG
//
// 纯 Dart 画 PNG 得自己栅格化文字（CJK 要嵌字体，动辄几 MB）；SVG 的 `<text>` 由**打开它的渲染器**
// 用系统字体排版 —— 中文标签天然正确，文件只有几 KB，而且是纯文本（工具可回读校验）。
// 代价：手机上的内嵌预览支持不一（浏览器 / WPS 能开），所以报告里同时写出文件名。
//
// ## 不猜
//
// · 没有数据点 ⇒ 抛错（不画空图）；点 >200 ⇒ 抛错并要求先聚合；
// · 非有限值（NaN/∞）跳过；全被跳过 ⇒ 抛错；
// · 饼图只吃正值：≤0 的点跳过，并在图上注明跳过了几个；
// · 标签 >12 字 ⇒ 截断加省略号（完整值在 `<title>` 里）。
library;

import 'dart:math' as math;

/// 图上的一个数据点。
class ChartPoint {
  const ChartPoint(this.label, this.value);
  final String label;
  final double value;
}

/// 图表生成错误（消息直接给模型/用户看）。
class ChartError implements Exception {
  const ChartError(this.message);
  final String message;
  /// 返回图表错误消息。
  @override
  String toString() => message;
}

/// 最多画多少点（再多应先聚合）。
const int kChartMaxPoints = 200;

const String _accent = '#2F6FEB';
const String _grid = '#E5E7EB';
const String _ink = '#111827';
const String _muted = '#6B7280';

/// 校验并过滤掉非有限数值的数据点。
List<ChartPoint> _clean(List<ChartPoint> points) {
  if (points.isEmpty) throw const ChartError('没有数据点，画不了图。');
  if (points.length > kChartMaxPoints) {
    throw ChartError(
      '数据点 ${points.length} 个，超过上限 $kChartMaxPoints —— 请先 group_by/limit 聚合再画。',
    );
  }
  final kept = [for (final p in points) if (p.value.isFinite) p];
  if (kept.isEmpty) throw const ChartError('数值全是 NaN/∞，画不了图。');
  return kept;
}

/// 裁剪并截断超过 12 个字符的标签。
String _clipLabel(String s) {
  final t = s.trim();
  return t.length <= 12 ? t : '${t.substring(0, 12)}…';
}

/// 转义 SVG/XML 特殊字符。
String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// 格式化数值为简洁的整数或小数字符串。
String _num(double v) {
  if ((v - v.roundToDouble()).abs() < 1e-9) return v.round().toString();
  var s = v.toStringAsFixed(2);
  while (s.endsWith('0')) {
    s = s.substring(0, s.length - 1);
  }
  return s.endsWith('.') ? s.substring(0, s.length - 1) : s;
}

/// 生成 SVG 根节点、背景及标题元素头部。
String _svgOpen(int width, int height, String title) =>
    '<svg xmlns="http://www.w3.org/2000/svg" width="$width" height="$height" '
    'viewBox="0 0 $width $height" role="img" aria-label="${_esc(title)}">'
    '<rect width="$width" height="$height" fill="#FFFFFF"/>'
    '<text x="${width / 2}" y="28" text-anchor="middle" font-size="15" '
    'font-weight="600" fill="$_ink">${_esc(title)}</text>';

/// 柱状图（y 轴自适应 0..max；有负值时也覆盖到 min）。
String buildBarChartSvg({
  required String title,
  required List<ChartPoint> points,
  int width = 640,
  int height = 360,
}) {
  final data = _clean(points);
  const l = 64.0, r = 16.0, t = 48.0, b = 56.0;
  final plotW = width - l - r;
  final plotH = height - t - b;
  final maxV = data.map((p) => p.value).reduce((a, c) => c > a ? c : a);
  final minV = data.map((p) => p.value).reduce((a, c) => c < a ? c : a);
  final top = maxV > 0 ? maxV : 0.0;
  final bottom = minV < 0 ? minV : 0.0;
  final span = (top - bottom) == 0 ? 1.0 : (top - bottom);
  double yOf(double v) => t + plotH * (1 - (v - bottom) / span);

  final buf = StringBuffer();
  buf.writeln(_svgOpen(width, height, title));
  for (var i = 0; i <= 4; i++) {
    final v = bottom + span * i / 4;
    final y = yOf(v);
    buf.writeln('<line x1="$l" y1="${_num(y)}" x2="${width - r}" y2="${_num(y)}" '
        'stroke="$_grid" stroke-width="1"/>');
    buf.writeln('<text x="${_num(l - 8)}" y="${_num(y + 4)}" text-anchor="end" '
        'font-size="11" fill="$_muted">${_num(v)}</text>');
  }
  final slot = plotW / data.length;
  final barW = slot * 0.62;
  final y0 = yOf(0);
  for (var i = 0; i < data.length; i++) {
    final p = data[i];
    final cx = l + slot * (i + 0.5);
    final y = yOf(p.value);
    final yTop = y < y0 ? y : y0;
    final h = (y - y0).abs();
    buf.writeln('<rect x="${_num(cx - barW / 2)}" y="${_num(yTop)}" width="${_num(barW)}" '
        'height="${_num(h < 1 ? 1 : h)}" rx="2" fill="$_accent">'
        '<title>${_esc(p.label)}: ${_num(p.value)}</title></rect>');
    buf.writeln('<text x="${_num(cx)}" y="${_num(yTop - 6)}" text-anchor="middle" '
        'font-size="11" fill="$_ink">${_num(p.value)}</text>');
    final dense = data.length > 8;
    final rot = dense ? ' transform="rotate(-30 ${_num(cx)} ${_num(height - b + 16)})"' : '';
    final anchor = dense ? 'end' : 'middle';
    buf.writeln('<text x="${_num(cx)}" y="${_num(height - b + 16)}" text-anchor="$anchor" '
        'font-size="11" fill="$_muted"$rot>${_esc(_clipLabel(p.label))}</text>');
  }
  buf.writeln('<line x1="$l" y1="${_num(y0)}" x2="${width - r}" y2="${_num(y0)}" '
      'stroke="$_ink" stroke-width="1"/>');
  buf.writeln('</svg>');
  return buf.toString();
}

/// 折线图（点少时更直观，例如时间序列）。
String buildLineChartSvg({
  required String title,
  required List<ChartPoint> points,
  int width = 640,
  int height = 360,
}) {
  final data = _clean(points);
  const l = 64.0, r = 16.0, t = 48.0, b = 56.0;
  final plotW = width - l - r;
  final plotH = height - t - b;
  final maxV = data.map((p) => p.value).reduce((a, c) => c > a ? c : a);
  final minV = data.map((p) => p.value).reduce((a, c) => c < a ? c : a);
  final top = maxV > 0 ? maxV : 0.0;
  final bottom = minV < 0 ? minV : 0.0;
  final span = (top - bottom) == 0 ? 1.0 : (top - bottom);
  double yOf(double v) => t + plotH * (1 - (v - bottom) / span);
  final step = data.length == 1 ? 0.0 : plotW / (data.length - 1);

  final buf = StringBuffer();
  buf.writeln(_svgOpen(width, height, title));
  for (var i = 0; i <= 4; i++) {
    final v = bottom + span * i / 4;
    final y = yOf(v);
    buf.writeln('<line x1="$l" y1="${_num(y)}" x2="${width - r}" y2="${_num(y)}" '
        'stroke="$_grid" stroke-width="1"/>');
    buf.writeln('<text x="${_num(l - 8)}" y="${_num(y + 4)}" text-anchor="end" '
        'font-size="11" fill="$_muted">${_num(v)}</text>');
  }
  final pts = [
    for (var i = 0; i < data.length; i++)
      '${_num(l + step * i)},${_num(yOf(data[i].value))}',
  ];
  buf.writeln('<polyline fill="none" stroke="$_accent" stroke-width="2" '
      'points="${pts.join(' ')}"/>');
  for (var i = 0; i < data.length; i++) {
    final x = l + step * i;
    buf.writeln('<circle cx="${_num(x)}" cy="${_num(yOf(data[i].value))}" r="3" '
        'fill="$_accent"><title>${_esc(data[i].label)}: ${_num(data[i].value)}</title></circle>');
  }
  final dense = data.length > 8;
  for (var i = 0; i < data.length; i++) {
    if (data.length > 14 && i.isOdd) continue; // 太密时隔一个画标签
    final x = l + step * i;
    final rot = dense ? ' transform="rotate(-30 ${_num(x)} ${_num(height - b + 16)})"' : '';
    final anchor = dense ? 'end' : 'middle';
    buf.writeln('<text x="${_num(x)}" y="${_num(height - b + 16)}" text-anchor="$anchor" '
        'font-size="11" fill="$_muted"$rot>${_esc(_clipLabel(data[i].label))}</text>');
  }
  buf.writeln('</svg>');
  return buf.toString();
}

/// 饼图（只画正值；≤0 的点跳过并在图上注明）。
String buildPieChartSvg({
  required String title,
  required List<ChartPoint> points,
  int width = 640,
  int height = 360,
}) {
  final data = _clean(points);
  final positive = [for (final p in data) if (p.value > 0) p];
  if (positive.isEmpty) {
    throw const ChartError('饼图需要至少一个正值（现在全是 0 或负数）。');
  }
  final total = positive.fold<double>(0, (a, p) => a + p.value);
  final cx = width / 2 - 60;
  final cy = height / 2 + 8;
  const rad = 110.0;
  const palette = [
    '#2F6FEB', '#16A34A', '#F59E0B', '#DC2626',
    '#7C3AED', '#0891B2', '#DB2777', '#65A30D',
  ];

  final buf = StringBuffer();
  buf.writeln(_svgOpen(width, height, title));
  var angle = -math.pi / 2;
  for (var i = 0; i < positive.length; i++) {
    final p = positive[i];
    final color = palette[i % palette.length];
    if (positive.length == 1) {
      buf.writeln('<circle cx="${_num(cx)}" cy="${_num(cy)}" r="$rad" fill="$color">'
          '<title>${_esc(p.label)}: ${_num(p.value)}</title></circle>');
      break;
    }
    final sweep = 2 * math.pi * (p.value / total);
    final end = angle + sweep;
    final x1 = cx + rad * math.cos(angle);
    final y1 = cy + rad * math.sin(angle);
    final x2 = cx + rad * math.cos(end);
    final y2 = cy + rad * math.sin(end);
    final large = sweep > math.pi ? 1 : 0;
    buf.writeln('<path d="M ${_num(cx)} ${_num(cy)} L ${_num(x1)} ${_num(y1)} '
        'A $rad $rad 0 $large 1 ${_num(x2)} ${_num(y2)} Z" fill="$color">'
        '<title>${_esc(p.label)}: ${_num(p.value)}</title></path>');
    angle = end;
  }
  var ly = 80.0;
  final shown = positive.length > 12 ? 12 : positive.length;
  for (var i = 0; i < shown; i++) {
    final p = positive[i];
    final pct = p.value / total * 100;
    final color = palette[i % palette.length];
    buf.writeln('<rect x="${_num(width - 230)}" y="${_num(ly - 9)}" width="12" height="12" '
        'rx="2" fill="$color"/>');
    buf.writeln('<text x="${_num(width - 210)}" y="${_num(ly)}" font-size="12" fill="$_ink">'
        '${_esc(_clipLabel(p.label))} · ${_num(p.value)}（${pct.toStringAsFixed(1)}%）</text>');
    ly += 22;
  }
  if (positive.length > 12) {
    buf.writeln('<text x="${_num(width - 230)}" y="${_num(ly)}" font-size="11" fill="$_muted">'
        '（其余 ${positive.length - 12} 项未列出）</text>');
  }
  if (positive.length < data.length) {
    buf.writeln('<text x="20" y="${height - 10}" font-size="11" fill="$_muted">'
        '（已跳过 ${data.length - positive.length} 个 ≤0 的值）</text>');
  }
  buf.writeln('</svg>');
  return buf.toString();
}
