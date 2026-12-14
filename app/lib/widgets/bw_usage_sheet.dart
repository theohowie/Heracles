import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/session_usage.dart';
import '../services/usage_math.dart';
import '../theme/app_theme.dart';
import 'bw_approval.dart';

/// 用量半抽屉（2026-10-24 黑白改版，替代右侧抽屉）。
///
/// 左右滑动两页：
/// - 第 1 页「上下文」：环图 + 冻结/对话/剩余三项（真实数据；
///   系统/工具定义等六项细分等后端 N2 落地后再补，**不造假数据**）
/// - 第 2 页「缓存」：累计加权命中率 + 稳态命中率 + 输入/命中/未命中/输出
///
/// 上限未知时环图只画灰环、中心显示「—」；缓存未上报时显示「未上报」，不写 0%。
Future<void> showUsageSheet(
  BuildContext context,
  SessionUsage usage,
  ContextUsage contextUsage, {
  String? modelName,
  bool developerMode = false,
}) {
  return showModalBottomSheet<void>(
    enableDrag: false,
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _UsageSheet(
      usage: usage,
      contextUsage: contextUsage,
      modelName: modelName,
      developerMode: developerMode,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class _UsageSheet extends StatefulWidget {
  const _UsageSheet({
    required this.usage,
    required this.contextUsage,
    required this.onClose,
    this.modelName,
    this.developerMode = false,
  });

  final SessionUsage usage;
  final ContextUsage contextUsage;
  final String? modelName;
  final bool developerMode;
  final VoidCallback onClose;

  /// 创建用量抽屉的状态对象。
  @override
  State<_UsageSheet> createState() => _UsageSheetState();
}

class _UsageSheetState extends State<_UsageSheet> {
  final _page = PageController();
  int _index = 0;

  /// 释放分页控制器资源。
  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  /// 构建含分页指示器及上下文/缓存两页的用量半抽屉。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final dots = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 2; i++)
          GestureDetector(
            onTap: () => _page.animateToPage(
              i,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            ),
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Container(
                width: _index == i ? 7 : 5,
                height: _index == i ? 7 : 5,
                decoration: BoxDecoration(
                  color: _index == i ? h.text : h.textFaint,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
      ],
    );

    return BwSheetShell(
      title: _index == 0 ? '上下文占用' : '缓存命中',
      trailing: dots,
      onDismissRequest: widget.onClose,
      child: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (ctx, cons) {
          final hAvail = cons.maxHeight.isFinite && cons.maxHeight > 240
              ? cons.maxHeight
              : MediaQuery.sizeOf(ctx).height * 0.54;
          return SizedBox(
            height: hAvail,
            child: PageView(
              controller: _page,
              onPageChanged: (i) => setState(() => _index = i),
              children: [
                _ContextPage(contextUsage: widget.contextUsage),
                _CachePage(
                  usage: widget.usage,
                  modelName: widget.modelName,
                  developerMode: widget.developerMode,
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

/// 第 1 页：上下文环图。
///
/// 数据优先吃后端 `context_updated` 的分项（N2，7 固定键）：
/// 有分项就按分项画多段环图；没有（老后端/还没跑过）退回
/// 冻结/对话两分的老口径，不画假数。
class _ContextPage extends StatelessWidget {
  const _ContextPage({required this.contextUsage});

  final ContextUsage contextUsage;

  /// 分项的**展示顺序与名称**（2026-11-05 用户指定：按这张图来）。
  ///
  /// 顺序依据"越稳定越靠前"：系统提示词/工具定义是每轮字节不变的常驻开销，
  /// 中间是注入类（注入内容/技能注入），最后才是随对话增长的（消息/工具结果）。
  /// 这样一眼能看出"是常驻开销吃掉窗口，还是对话本身太长"。
  static const _keyOrder = [
    'systemPrompt',
    'toolDefs',
    'user',
    'injected',
    'skills',
    'toolResults',
    'assistant',
  ];
  static const _keyLabels = {
    'systemPrompt': '系统提示词',
    'toolDefs': '工具定义',
    'user': '用户消息',
    'injected': '注入内容',
    'skills': '技能注入',
    'toolResults': '工具结果',
    'assistant': '助手消息',
    // 旧键（老后端仍可能只发这些）—— 留着，避免显示错位
    'system': '系统提示',
    'reasoning': '思考',
    'summary': '历史摘要',
  };

  /// 构建展示上下文分项环形图与各分项占用的页面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final ratio = contextUsage.ratio;
    final over = contextUsage.overLimit;
    final limit = contextUsage.limit;
    final remaining = limit > 0
        ? (limit - contextUsage.used).clamp(0, limit)
        : 0;

    // 分项段：固定键按序取非零值，未知键合并为「其他」。
    final breakdown = contextUsage.breakdown;
    final segments = <({String label, double value, Color color})>[];
    if (breakdown != null && breakdown.values.any((v) => v > 0)) {
      final ramp = <Color>[
        h.text,
        h.textDim,
        h.textFaint,
        h.accent,
        Color.lerp(h.text, h.surface, 0.55)!,
        Color.lerp(h.text, h.surface, 0.75)!,
        h.border,
      ];
      var ci = 0;
      for (final key in _keyOrder) {
        final v = breakdown[key] ?? 0;
        if (v <= 0) continue;
        segments.add((
          label: _keyLabels[key] ?? key,
          value: v.toDouble(),
          color: ramp[ci++ % ramp.length],
        ));
      }
      var other = 0;
      for (final e in breakdown.entries) {
        if (!_keyOrder.contains(e.key) && e.value > 0) other += e.value;
      }
      if (other > 0) {
        segments.add((
          label: '其他',
          value: other.toDouble(),
          color: ramp[ci % ramp.length],
        ));
      }
    }
    final hasBreakdown = segments.isNotEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        children: [
          const SizedBox(height: 8),
          SizedBox(
            width: 168,
            height: 168,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size(168, 168),
                  painter: _DonutPainter(
                    segments: hasBreakdown
                        ? [
                            for (final s in segments)
                              (value: s.value, color: s.color),
                          ]
                        : [
                            (
                              value: contextUsage.frozenTokens.toDouble(),
                              color: h.text,
                            ),
                            (
                              value: contextUsage.conversationTokens.toDouble(),
                              color: h.textDim,
                            ),
                          ],
                    total: limit > 0 ? limit.toDouble() : null,
                    trackColor: h.border,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ratio == null ? '—' : '${(ratio * 100).round()}%',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        color: over ? HColors.errorOn(h.dark) : h.text,
                      ),
                    ),
                    Text(
                      '已用',
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (hasBreakdown) ...[
            for (final s in segments)
              // 2026-11-05 用户要求"占比"一眼可见 ⇒ 行尾补百分比（分母 = 窗口上限）
              _kv(
                h,
                s.label,
                limit > 0
                    ? '~${formatTokensCompact(s.value.round())}  '
                        '${(s.value / limit * 100).toStringAsFixed(0)}%'
                    : '~${formatTokensCompact(s.value.round())}',
                swatch: s.color,
              ),
          ] else ...[
            _kv(h, '冻结内容', '~${formatTokensCompact(contextUsage.frozenTokens)}',
                swatch: h.text),
            _kv(h, '对话内容',
                '~${formatTokensCompact(contextUsage.conversationTokens)}',
                swatch: h.textDim),
          ],
          _kv(h, '剩余',
              limit > 0 ? '~${formatTokensCompact(remaining)}' : '未知',
              swatch: h.border),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '~${formatTokensCompact(contextUsage.used)}',
                style: HTxt.mono(13),
              ),
              Text(' / ', style: TextStyle(color: h.textDim)),
              Text(
                limit > 0 ? formatTokensCompact(limit) : '未知',
                style: HTxt.mono(13).copyWith(color: h.textDim),
              ),
            ],
          ),
          if (over)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '已超出上下文上限 —— 下一轮可能被截断',
                style: TextStyle(fontSize: kBodySize, color: HColors.errorOn(h.dark)),
              ),
            ),
        ],
      ),
    );
  }
}

/// 第 2 页：缓存命中（口径与旧侧栏一致：累计加权为主，稳态单独一行）。
class _CachePage extends StatelessWidget {
  const _CachePage({
    required this.usage,
    this.modelName,
    this.developerMode = false,
  });

  final SessionUsage usage;
  final String? modelName;
  final bool developerMode;

  /// 构建展示累计与稳态缓存命中率及 Token 明细的页面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final rate = usage.hitRate;
    final steady = usage.steadyHitRate;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                rate == null ? '未上报' : '${(rate * 100).round()}%',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: rate == null ? h.textFaint : h.text,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '缓存命中（累计·加权）',
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
            ],
          ),
          if (rate == null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '当前后端未上报缓存字段 —— 不是 0%',
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
            ),
          const SizedBox(height: 16),
          _kv(h, '稳态命中率（轮次平均）',
              steady == null ? '—' : '${(steady * 100).round()}%'),
          _kv(h, '输入（含缓存）', formatTokensFull(usage.totalInputTokens)),
          _kv(h, '· 命中缓存', formatTokensFull(usage.cachedTokens)),
          _kv(h, '· 未命中', formatTokensFull(usage.uncachedInputTokens)),
          _kv(h, '输出', formatTokensFull(usage.outputTokens)),
          _kv(h, 'Token 用量',
              formatTokensFull(usage.totalInputTokens + usage.outputTokens)),
          _kv(
            h,
            '估算费用',
            formatEstimatedCostCny(
              estimateSessionCostCny(
                modelName: modelName,
                usage: usage,
              ),
            ),
          ),
          _kv(
            h,
            '平均速度',
            formatThroughputTokPerSec(usage.outputTokens, usage.wallMs),
          ),
          if (developerMode && LastRequestTraceStore.latest != null) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: h.border),
            const SizedBox(height: 10),
            Text(
              '最近请求观测（已脱敏）',
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w600,
                color: h.text,
              ),
            ),
            const SizedBox(height: 6),
            _kv(h, '模型', LastRequestTraceStore.latest!.model),
            _kv(h, '协议', LastRequestTraceStore.latest!.protocol),
            _kv(h, '接口', LastRequestTraceStore.latest!.endpoint),
            _kv(h, '首字延迟 (TTFT)', LastRequestTraceStore.latest!.ttftLabel),
            _kv(h, '本次速度', LastRequestTraceStore.latest!.throughputLabel),
          ],
          if (usage.hasUnreported)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '共 ${usage.turns} 轮，其中 ${usage.unreportedTurns} 轮未上报缓存。'
                '命中率只统计已上报的 ${usage.reportedTurns} 轮 —— 未上报不等于 0。',
                style: TextStyle(
                  fontSize: kBodySize,
                  height: 1.6,
                  color: h.textDim,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 构建可选色点标记的左右对齐键值对信息行。
Widget _kv(Hue h, String k, String v, {Color? swatch}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        if (swatch != null) ...[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: swatch, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
        ],
        Text(k, style: TextStyle(fontSize: kBodySize, color: h.textDim)),
        const Spacer(),
        Text(
          v,
          style: HTxt.mono(13),
        ),
      ],
    ),
  );
}

/// 环图：冻结（实色）+ 对话（灰色）两段，剩余为空轨道。
///
/// total 为 null（上限未知）时只画灰环，不画假进度。
class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.segments,
    required this.total,
    required this.trackColor,
  });

  final List<({double value, Color color})> segments;
  final double? total;
  final Color trackColor;

  /// 绘制环形底轨及按各分项占比分隔的弧段。
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 8;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14;
    canvas.drawCircle(center, radius, track);
    final t = total;
    if (t == null || t <= 0) return;
    const gap = 0.04; // 段与段之间的空隙（弧度）
    var start = -math.pi / 2;
    for (final seg in segments) {
      final sweep = (seg.value / t).clamp(0.0, 1.0) * 2 * math.pi;
      if (sweep <= gap) {
        start += sweep;
        continue;
      }
      canvas.drawArc(
        rect,
        start + gap / 2,
        sweep - gap,
        false,
        Paint()
          ..color = seg.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14
          ..strokeCap = StrokeCap.round,
      );
      start += sweep;
    }
  }

  /// 当总量或分段数据变化时触发重绘。
  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.total != total ||
      old.segments.length != segments.length ||
      old.segments.toString() != segments.toString();
}
