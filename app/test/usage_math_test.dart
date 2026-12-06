// **用量计算：实时命中率 + 单次运行聚合**（2026-12-02）
//
// 用户报两条：
//  1「命中缓存率不实时同步」；2「每次任务结束下面的用量统计是错的」。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/agent_bridge.dart';
import 'package:heracles/models/session_usage.dart';
import 'package:heracles/services/usage_math.dart';

EventCacheStats _c({int? cached, required int prompt, int out = 10}) =>
    EventCacheStats(
      cachedTokens: cached,
      promptTokens: prompt,
      outputTokens: out,
    );

AgentTurn _turn({
  int? cached,
  int prompt = 100,
  int out = 10,
  int wall = 5,
  String? tool,
}) =>
    AgentTurn(
      index: 0,
      verdict: 'ok',
      wallMs: wall,
      cachedTokens: cached,
      promptTokens: prompt,
      outputTokens: out,
      tool: tool,
    );

void main() {
  group('① 实时命中率：进行中的轮立刻计入', () {
    test('已有历史（50% 命中）＋ 新到一轮（全命中）⇒ 命中率被拉高', () {
      var base = SessionUsage.empty.add(
          SessionUsage.ofTurn(cachedTokens: 100, promptTokens: 200, outputTokens: 0, wallMs: 0));
      expect(base.hitRate, closeTo(0.5, 0.001));

      final live = [_c(cached: 300, prompt: 300)];
      final merged = mergeLiveTurnCache(base, live);

      expect(merged.hitRate, closeTo(400 / 500, 0.001),
          reason: '进行中的轮必须立刻影响命中率（旧实现要等 run 结束）');
    });

    test('未上报的轮（cached=null）不进分子分母 —— 不许当 0 稀释', () {
      final base = SessionUsage.empty.add(
          SessionUsage.ofTurn(cachedTokens: 100, promptTokens: 200, outputTokens: 0, wallMs: 0));
      final merged = mergeLiveTurnCache(base, [_c(cached: null, prompt: 999)]);

      expect(merged.hitRate, closeTo(0.5, 0.001),
          reason: 'null 表示没上报，不能当 0 命中算');
    });

    test('没有进行中轮 ⇒ 与历史完全一致', () {
      final base = SessionUsage.empty.add(
          SessionUsage.ofTurn(cachedTokens: 10, promptTokens: 40, outputTokens: 0, wallMs: 0));
      final merged = mergeLiveTurnCache(base, const []);
      expect(merged.hitRate, base.hitRate);
      expect(merged.turns, base.turns);
    });
  });

  group('② 单次运行聚合：不许只算最后一轮', () {
    test('三轮 ⇒ tokens/耗时求和（旧实现只看最后一轮）', () {
      final m = aggregateRunMetrics([
        _turn(cached: 100, prompt: 200, out: 10, wall: 7),
        _turn(cached: 150, prompt: 200, out: 20, wall: 8),
        _turn(cached: 200, prompt: 300, out: 30, wall: 9),
      ]);
      expect(m.promptTokens, 700);
      expect(m.outputTokens, 60);
      expect(m.wallMs, 24);
      expect(m.cachedTokens, 450);
    });

    test('有一轮未上报缓存 ⇒ 聚合的 cached 为 null（不假报）', () {
      final m = aggregateRunMetrics([
        _turn(cached: 100, prompt: 200),
        _turn(cached: null, prompt: 200),
      ]);
      expect(m.cachedTokens, isNull);
      expect(m.promptTokens, 400);
    });

    test('空 turns ⇒ 全 0（UI 显示「本次未上报」）', () {
      final m = aggregateRunMetrics(const []);
      expect(m.promptTokens, 0);
      expect(m.outputTokens, 0);
      expect(m.wallMs, 0);
      expect(m.cachedTokens, isNull);
    });
  });

  group('③ 运行级合计（2026-12-03：Token 用量/命中率口径修复）', () {
    test('token 用运行级合计（turns 漏掉的调用也计入），耗时用各轮模型往返之和', () {
      // 真机形状：4 条 turns 合计 140K，但真实计费 258K（run 内还有未落成
      // AgentTurn 的调用）。旧实现只加 turns ⇒ 少算近一半。
      final m = runMetricsFromTotals(
        totalPromptTokens: 255835,
        totalOutputTokens: 2950,
        totalCachedTokens: 106790,
        turns: [
          _turn(cached: 17585, prompt: 40096, out: 185, wall: 7074),
          _turn(cached: 17109, prompt: 38461, out: 548, wall: 4702),
        ],
      );
      expect(m.promptTokens, 255835, reason: '必须是运行级合计，不是 turns 之和');
      expect(m.outputTokens, 2950);
      expect(m.wallMs, 7074 + 4702, reason: '模型用时 = 各轮往返之和（不含工具）');
      expect(m.hitRate, closeTo(106790 / 255835, 1e-9));
    });

    test('有一轮未上报缓存 ⇒ cached 为 null（不假报命中率）', () {
      final m = runMetricsFromTotals(
        totalPromptTokens: 500,
        totalOutputTokens: 10,
        totalCachedTokens: 300,
        turns: [
          _turn(cached: 100, prompt: 200),
          _turn(cached: null, prompt: 300),
        ],
      );
      expect(m.cachedTokens, isNull);
      expect(m.promptTokens, 500, reason: '用量本身仍要如实显示');
    });

    test('后台 Engine 只回结论（无 turns、合计 0）⇒ 全 0，不编数字', () {
      final m = runMetricsFromTotals(
        totalPromptTokens: 0,
        totalOutputTokens: 0,
        totalCachedTokens: 0,
        turns: const [],
      );
      expect(m.promptTokens, 0);
      expect(m.outputTokens, 0);
      expect(m.cachedTokens, isNull);
      expect(m.hitRate, isNull);
      expect(m.wallMs, 0);
    });
  });
}
