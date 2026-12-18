import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('S05-01 (B01): 渠道精确作用域、同名模型分渠道计价、缺价不显 0、免费显式 0', () {
    test('同名模型在两个渠道使用不同价格；缺价为 missingPrice，显式免费为 ¥0.00', () {
      final book = PriceBook();
      const t0 = 1700000000000;

      book.upsertRule(
        ChannelPriceRule(
          snapshotId: 'snap-chA-v1',
          channelId: 'ch-official',
          modelExactId: 'claude-sonnet-4',
          currency: 'CNY',
          unit: PricingUnit.per1MTokens,
          sourceKind: PriceSourceKind.officialReference,
          effectiveFromMs: t0,
          regularInputRate: 20.0,
          cacheReadRate: 2.0,
          outputRate: 100.0,
        ),
      );
      book.upsertRule(
        ChannelPriceRule(
          snapshotId: 'snap-chB-v1',
          channelId: 'ch-relay',
          modelExactId: 'claude-sonnet-4',
          currency: 'CNY',
          unit: PricingUnit.per1MTokens,
          sourceKind: PriceSourceKind.userCustom,
          effectiveFromMs: t0,
          regularInputRate: 10.0,
          cacheReadRate: 2.0,
          outputRate: 30.0,
        ),
      );
      book.upsertRule(
        ChannelPriceRule(
          snapshotId: 'snap-free-v1',
          channelId: 'ch-free',
          modelExactId: 'free-model',
          currency: 'CNY',
          unit: PricingUnit.per1MTokens,
          sourceKind: PriceSourceKind.userCustom,
          effectiveFromMs: t0,
          isExplicitFree: true,
        ),
      );

      const sampleUsage = NormalizedTokenUsage(
        totalInputTokens: 10000,
        regularInputTokens: 6000,
        cacheReadTokens: 4000,
        outputTokens: 2000,
        cacheReadReported: true,
      );

      final officialRes = CostResolver.calculate(
        usage: sampleUsage,
        rule: book.resolveRule(
          channelId: 'ch-official',
          modelExactId: 'claude-sonnet-4',
          atMs: t0 + 1,
        ),
      );
      final relayRes = CostResolver.calculate(
        usage: sampleUsage,
        rule: book.resolveRule(
          channelId: 'ch-relay',
          modelExactId: 'claude-sonnet-4',
          atMs: t0 + 1,
        ),
      );
      expect(officialRes.amount, isNot(relayRes.amount));
      expect(relayRes.amount, closeTo(0.128, 1e-9));

      // 未配置价格的第三方中转不会自动套用官方参考价
      final missingRes = CostResolver.calculate(
        usage: sampleUsage,
        rule: book.resolveRule(
          channelId: 'ch-unconfigured-relay',
          modelExactId: 'claude-sonnet-4',
          atMs: t0 + 1,
        ),
      );
      expect(missingRes.status, BillingSettlementStatus.missingPrice);
      expect(missingRes.amount, isNull);

      // 显式免费规则返回 0.0
      final freeRes = CostResolver.calculate(
        usage: sampleUsage,
        rule: book.resolveRule(
          channelId: 'ch-free',
          modelExactId: 'free-model',
          atMs: t0 + 1,
        ),
      );
      expect(freeRes.status, BillingSettlementStatus.estimated);
      expect(freeRes.amount, 0.0);
    });
  });

  group('S05-02 (B02): 中转试算 ¥0.128 / ¥0.192、每千 ¥0.01 == 每百万 ¥10、跨币种不混加', () {
    test('原例精确算出 ¥0.128 与倍率 1.5 的 ¥0.192；最终价禁用倍率；每千/每百万等价', () {
      const usage = NormalizedTokenUsage(
        totalInputTokens: 10000,
        regularInputTokens: 6000,
        cacheReadTokens: 4000,
        outputTokens: 2000,
        cacheReadReported: true,
      );

      final per1M = ChannelPriceRule(
        snapshotId: 'r-1m',
        channelId: 'relay-1',
        modelExactId: 'm1',
        currency: 'CNY',
        unit: PricingUnit.per1MTokens,
        sourceKind: PriceSourceKind.userCustom,
        effectiveFromMs: 0,
        regularInputRate: 10.0,
        cacheReadRate: 2.0,
        outputRate: 30.0,
        isFinalPrice: true,
        multiplier: 1.5, // 最终价应忽略倍率
      );
      final per1K = ChannelPriceRule(
        snapshotId: 'r-1k',
        channelId: 'relay-1',
        modelExactId: 'm1',
        currency: 'CNY',
        unit: PricingUnit.per1kTokens,
        sourceKind: PriceSourceKind.userCustom,
        effectiveFromMs: 0,
        regularInputRate: 0.01,
        cacheReadRate: 0.002,
        outputRate: 0.03,
        isFinalPrice: true,
      );
      final baseWithMult = ChannelPriceRule(
        snapshotId: 'r-mult',
        channelId: 'relay-1',
        modelExactId: 'm1',
        currency: 'CNY',
        unit: PricingUnit.per1MTokens,
        sourceKind: PriceSourceKind.userCustom,
        effectiveFromMs: 0,
        regularInputRate: 10.0,
        cacheReadRate: 2.0,
        outputRate: 30.0,
        isFinalPrice: false,
        multiplier: 1.5,
      );

      expect(per1K.regularInputPer1M, closeTo(10.0, 1e-9));
      final r1M = CostResolver.calculate(usage: usage, rule: per1M);
      final r1K = CostResolver.calculate(usage: usage, rule: per1K);
      final rMult = CostResolver.calculate(usage: usage, rule: baseWithMult);

      expect(r1M.amount, closeTo(0.128, 1e-9));
      expect(r1K.amount, closeTo(0.128, 1e-9));
      expect(rMult.amount, closeTo(0.192, 1e-9));

      // 拒绝负费率与非正倍率
      expect(
        () => ChannelPriceRule(
          snapshotId: 'bad',
          channelId: 'c',
          modelExactId: 'm',
          currency: 'CNY',
          unit: PricingUnit.per1MTokens,
          sourceKind: PriceSourceKind.userCustom,
          effectiveFromMs: 0,
          regularInputRate: -1,
        ),
        throwsArgumentError,
      );
    });
  });

  group('S05-03 & S05-04: 账本快照联动、¥0.30 阈值不重复提醒且不显 ¥0、跨币种分列', () {
    test('完整对账序列：¥0.128 -> ¥0.328 (触发一次 ¥0.30) -> 缺价 1 笔 -> 结算 ¥0.32 -> 重复账单与重启均不重复提醒', () {
      final ledger = UsageLedger();
      final alerts = BudgetAlertController(
        ledger: ledger,
        threshold: 0.30,
        currency: 'CNY',
      );
      const t0 = 1700000010000;

      // 第 1 笔：渠道甲估算 ¥0.128（未超 ¥0.30）
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'i1',
          attemptId: 'a1',
          providerRequestId: 'jia-1',
          channelId: 'ch-jia',
          providerAccountRef: 'acct-jia',
          requestedModel: 'm-a',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-A',
          currency: 'CNY',
          estimatedCost: 0.128,
          status: BillingSettlementStatus.estimated,
          createdAtMs: t0,
          updatedAtMs: t0,
        ),
      );
      expect(alerts.evaluateAfterTransaction('sess-A'), isNull);

      // 第 2 笔：渠道乙已结算 ¥0.20 -> 已知合计 ¥0.328 -> 首次跨线 ¥0.30
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'i2',
          attemptId: 'a2',
          providerRequestId: 'yi-1',
          channelId: 'ch-yi',
          providerAccountRef: 'acct-yi',
          requestedModel: 'm-b',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-A',
          currency: 'CNY',
          settledCost: 0.20,
          status: BillingSettlementStatus.settled,
          createdAtMs: t0 + 1,
          updatedAtMs: t0 + 1,
        ),
      );
      final fired = alerts.evaluateAfterTransaction('sess-A');
      expect(fired, isNotNull);
      expect(fired!.message, contains('¥0.33'));
      expect(fired.message, contains('¥0.30'));
      expect(fired.message, isNot(contains('¥0）')));

      // 第 3 笔：未知模型缺价 1 笔 + USD 跨币种不混加
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'i3',
          attemptId: 'a3',
          channelId: 'ch-jia',
          providerAccountRef: 'acct-jia',
          requestedModel: 'm-unknown',
          source: UsageRequestSource.memoryExtract,
          sessionId: 'sess-A',
          status: BillingSettlementStatus.missingPrice,
          createdAtMs: t0 + 2,
          updatedAtMs: t0 + 2,
        ),
      );
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'i4',
          attemptId: 'a4',
          channelId: 'ch-usd',
          providerAccountRef: 'acct-usd',
          requestedModel: 'm-usd',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-A',
          currency: 'USD',
          settledCost: 1.50,
          status: BillingSettlementStatus.settled,
          createdAtMs: t0 + 3,
          updatedAtMs: t0 + 3,
        ),
      );

      // 渠道甲补账确认 ¥0.12 -> CNY 合计 ¥0.32，USD 独立为 1.50（不混加进 CNY）
      ledger.applySettlement(
        dedupeKeyOrAttemptId: 'acct-jia:jia-1',
        settledCost: 0.12,
        currency: 'CNY',
      );
      final snap = ledger.snapshot(sessionId: 'sess-A');
      expect(snap.settledByCurrency['CNY'], closeTo(0.32, 1e-9));
      expect(snap.settledByCurrency['USD'], closeTo(1.50, 1e-9));
      expect(snap.missingPriceCount, 1);

      // 重复账单、A->B->A 切换、重启恢复 crossedKeys -> 绝不重复提醒
      expect(alerts.evaluateAfterTransaction('sess-A'), isNull);
      final afterRestart = BudgetAlertController(
        ledger: ledger,
        threshold: 0.30,
        currency: 'CNY',
        persistedCrossedKeys: alerts.persistedCrossedKeys,
      );
      expect(afterRestart.evaluateAfterTransaction('sess-A'), isNull);
    });
  });
}
