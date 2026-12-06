// **用量计算：实时命中率合并 + 单次运行聚合**（2026-12-02）。
//
// 用户报两条：
//  1. 「命中缓存率不实时同步」——旧实现只在**整轮 run 结束**才把 turns 并入累计，
//     跑动中顶栏一直停在上一个数字；
//  2. 「每次任务结束下面的用量统计是错的」——旧实现取 `turns.last`，
//     一条回答往往跑 10~30 轮，显示的就只是最后一轮 ⇒ 数字系统性偏小。
//
// 两件事都是"纯计算"，抽到这里以便毫秒级测试（UI 层只负责调用）。
library;

import '../models/message.dart';
import 'agent_bridge.dart';
import '../models/session_usage.dart';

/// 把"本次运行**已到但未落账**"的每轮缓存指标叠加到历史累计之上。
///
/// · 只用于**展示**（顶栏命中率），落账仍由 run 结束时的正式累计负责；
/// · `cachedTokens == null` 的轮不参与命中率分子分母（契约 §3.4，未上报 ≠ 0）。
SessionUsage mergeLiveTurnCache(
  SessionUsage base,
  Iterable<EventCacheStats> live,
) {
  var merged = base;
  for (final c in live) {
    merged = merged.add(SessionUsage.ofTurn(
      cachedTokens: c.cachedTokens,
      promptTokens: c.promptTokens,
      outputTokens: c.outputTokens,
      wallMs: 0,
      requestedTool: false,
    ));
  }
  return merged;
}

/// 用**整次运行的合计**构造答案末尾的「本次用量」（2026-12-03）。
///
/// ## 为什么不再用 `aggregateRunMetrics(result.turns)`
///
/// 用户报「会话结束下方 Token 用量不对」。实测同一场 run：
/// `turns` 只有 4 条（140 K），但**真实计费**是 258 K（`totalPromptTokens`）——
/// 一条回答中途的重试/收尾调用不一定都会落成 `AgentTurn`。只累加 `turns`
/// 会系统性少算；而且落盘后旧实现只存最后一轮，重开又从 258 K 掉回 40 K。
///
/// 所以：**token 用运行级合计**（`totalPrompt/Output/CachedTokens`），
/// `wallMs` 仍用各轮模型往返之和（`turns` 能覆盖的部分），二者都来自同一次 run。
///
/// · `cachedTokens`：只要有一轮没上报就记 `null`（未上报 ≠ 0，不参与命中率）；
/// · 没有任何 turns 且合计为 0（后台 Engine 只回结论）⇒ 全 0（UI「本次未上报」）。
TurnMetrics runMetricsFromTotals({
  required int totalPromptTokens,
  required int totalOutputTokens,
  required int totalCachedTokens,
  required Iterable<AgentTurn> turns,
}) {
  final turnList = turns.toList(growable: false);
  final anyUnreported = turnList.any((t) => t.cachedTokens == null);
  // 没有任何数据（后台 Engine 只回结论）⇒ cached 必须是 null（UI「本次未上报」），
  // 不能写成 0 —— 0 会被读成"一次都没命中"。
  final noData = turnList.isEmpty && totalPromptTokens <= 0 && totalOutputTokens <= 0;
  final cached = (noData || anyUnreported) ? null : totalCachedTokens;
  final modelMs = turnList.fold<int>(0, (a, t) => a + t.wallMs);
  return TurnMetrics(
    cachedTokens: cached,
    promptTokens: totalPromptTokens,
    outputTokens: totalOutputTokens,
    wallMs: modelMs,
  );
}

/// 把一次运行的所有轮聚合成**一条回答**的用量（旧口径，保留给只拿到 `turns`
/// 的调用方；实时/落盘路径已改用 [runMetricsFromTotals]）。
///
/// · tokens / 模型耗时 = 各轮求和；
/// · `cachedTokens`：只要有一轮没上报就记 `null`（未上报 ≠ 0，不许当 0 加）；
/// · 空 turns ⇒ 全 0（UI 显示「本次未上报」）。
TurnMetrics aggregateRunMetrics(List<AgentTurn> turns) {
  if (turns.isEmpty) {
    return const TurnMetrics(
      cachedTokens: null,
      promptTokens: 0,
      outputTokens: 0,
      wallMs: 0,
    );
  }
  var prompt = 0;
  var output = 0;
  var wall = 0;
  var cached = 0;
  var anyUnreported = false;
  for (final t in turns) {
    prompt += t.promptTokens;
    output += t.outputTokens;
    wall += t.wallMs;
    final c = t.cachedTokens;
    if (c == null) {
      anyUnreported = true;
    } else {
      cached += c;
    }
  }
  return TurnMetrics(
    cachedTokens: anyUnreported ? null : cached,
    promptTokens: prompt,
    outputTokens: output,
    wallMs: wall,
  );
}
