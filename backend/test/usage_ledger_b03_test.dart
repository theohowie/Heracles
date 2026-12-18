import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('S04-01: 统一 Token 计量（Claude 不二次累加，Responses 区分显式 0 与未上报）', () {
    test('Claude 普通 92 + 缓存读 5376 + 缓存写 100 => 输入 5568，命中 5376（绝非 11044）；无写入 => 5468', () {
      // 模拟 ClaudeClient 已将三项合计进 promptTokens=5568
      final withWrite = ModelUsage(
        promptTokens: 5568,
        completionTokens: 200,
        totalTokens: 5768,
        cachedToken: 5376,
        originalUsage: <String, dynamic>{
          'input_tokens': 92,
          'cache_read_input_tokens': 5376,
          'cache_creation_input_tokens': 100,
          'output_tokens': 200,
        },
        model: 'claude-sonnet-4',
      );

      final normWithWrite = NormalizedTokenUsage.fromModelUsage(withWrite);
      expect(normWithWrite.totalInputTokens, 5568);
      expect(normWithWrite.regularInputTokens, 92);
      expect(normWithWrite.cacheReadTokens, 5376);
      expect(normWithWrite.cacheWriteTokens, 100);
      expect(normWithWrite.outputTokens, 200);
      expect(normWithWrite.cacheReadReported, isTrue);
      expect(normWithWrite.cacheWriteReported, isTrue);

      // 无写入样本：92 + 5376 = 5468
      final readOnly = ModelUsage(
        promptTokens: 5468,
        completionTokens: 150,
        totalTokens: 5618,
        cachedToken: 5376,
        originalUsage: <String, dynamic>{
          'input_tokens': 92,
          'cache_read_input_tokens': 5376,
          'output_tokens': 150,
        },
        model: 'claude-sonnet-4',
      );
      final normReadOnly = NormalizedTokenUsage.fromModelUsage(readOnly);
      expect(normReadOnly.totalInputTokens, 5468);
      expect(normReadOnly.cacheReadTokens, 5376);
      expect(normReadOnly.cacheWriteTokens, isNull);
    });

    test('Responses 显式 cached_tokens=0 与缺失字段可明确区分', () {
      final explicitZero = ModelUsage(
        promptTokens: 1200,
        completionTokens: 300,
        totalTokens: 1500,
        cachedToken: 0,
        originalUsage: <String, dynamic>{
          'input_tokens': 1200,
          'output_tokens': 300,
          'input_tokens_details': <String, dynamic>{'cached_tokens': 0},
        },
        model: 'gpt-5',
      );
      final normZero = NormalizedTokenUsage.fromModelUsage(explicitZero);
      expect(normZero.cacheReadReported, isTrue);
      expect(normZero.cacheReadTokens, 0);
      expect(normZero.regularInputTokens, 1200);

      final omitted = ModelUsage(
        promptTokens: 1200,
        completionTokens: 300,
        totalTokens: 1500,
        cachedToken: 0,
        originalUsage: <String, dynamic>{
          'input_tokens': 1200,
          'output_tokens': 300,
        },
        model: 'gpt-5',
      );
      final normOmitted = NormalizedTokenUsage.fromModelUsage(omitted);
      expect(normOmitted.cacheReadReported, isFalse);
      expect(normOmitted.cacheReadTokens, isNull);
    });
  });

  group('S04-02 & S04-03: 逻辑调用/尝试 ID、重试、超时待核对、幂等写入与会话回填', () {
    test('重放同一 SSE 累计用量覆盖而不相加；真实重试独立追踪；超时标待核对不归免费', () {
      final ledger = UsageLedger();
      const t0 = 1700000000000;

      // 同一 attemptId 多次 SSE 累计覆盖 -> 只保留 1 笔
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'inv-1',
          attemptId: 'att-1',
          channelId: 'ch-a',
          providerAccountRef: 'acct-ref-1',
          requestedModel: 'claude-sonnet-4',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-A',
          operationId: 'op-1',
          usage: NormalizedTokenUsage(totalInputTokens: 1000, outputTokens: 50),
          currency: 'CNY',
          estimatedCost: 0.05,
          status: BillingSettlementStatus.estimated,
          createdAtMs: t0,
          updatedAtMs: t0,
        ),
      );
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'inv-1',
          attemptId: 'att-1',
          channelId: 'ch-a',
          providerAccountRef: 'acct-ref-1',
          requestedModel: 'claude-sonnet-4',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-A',
          operationId: 'op-1',
          usage: NormalizedTokenUsage(totalInputTokens: 1000, outputTokens: 200),
          currency: 'CNY',
          estimatedCost: 0.128,
          status: BillingSettlementStatus.estimated,
          createdAtMs: t0,
          updatedAtMs: t0 + 100,
        ),
      );
      expect(ledger.length, 1);
      expect(ledger.snapshot(sessionId: 'sess-A').totalOutputTokens, 200);

      // 真实重试：同一 invocationId，不同 attemptId，且超时扣费未知 -> pendingReconcile
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'inv-1',
          attemptId: 'att-2-timeout',
          channelId: 'ch-a',
          providerAccountRef: 'acct-ref-1',
          requestedModel: 'claude-sonnet-4',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-A',
          operationId: 'op-1',
          status: BillingSettlementStatus.pendingReconcile,
          createdAtMs: t0 + 200,
          updatedAtMs: t0 + 200,
        ),
      );
      expect(ledger.length, 2);
      final snap = ledger.snapshot(sessionId: 'sess-A');
      expect(snap.pendingReconcileCount, 1);
      expect(snap.isComplete, isFalse);
    });

    test('首条消息正式 sessionId 回填、重启恢复与子任务均不重复入账，且账本不含密钥和正文', () {
      final ledger = UsageLedger();
      const t0 = 1700000001000;

      // 首条消息尚未拿到正式 sessionId
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'inv-first',
          attemptId: 'att-first',
          channelId: 'ch-a',
          providerAccountRef: 'acct-ref-safe',
          requestedModel: 'deepseek-chat',
          source: UsageRequestSource.mainChat,
          operationId: 'op-first',
          usage: NormalizedTokenUsage(totalInputTokens: 500, outputTokens: 100),
          currency: 'CNY',
          estimatedCost: 0.02,
          status: BillingSettlementStatus.estimated,
          createdAtMs: t0,
          updatedAtMs: t0,
        ),
      );
      // 子任务记账一次
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'inv-sub',
          attemptId: 'att-sub',
          channelId: 'ch-a',
          providerAccountRef: 'acct-ref-safe',
          requestedModel: 'deepseek-chat',
          source: UsageRequestSource.subAgent,
          sessionId: 'sess-new',
          subagentId: 'sub-1',
          extensionId: 'ext-quote',
          usage: NormalizedTokenUsage(totalInputTokens: 300, outputTokens: 80),
          currency: 'CNY',
          estimatedCost: 0.01,
          status: BillingSettlementStatus.estimated,
          createdAtMs: t0 + 10,
          updatedAtMs: t0 + 10,
        ),
      );

      final bound = ledger.bindSessionByOperationId('op-first', 'sess-new');
      expect(bound, 1);
      expect(ledger.length, 2);

      // 模拟序列化重启并重复恢复两次 -> 笔数不变
      final dumped = ledger.toJson();
      final serialized = jsonEncode(dumped);
      expect(serialized, isNot(contains('sk-')));
      ledger.restoreFromJson(dumped);
      ledger.restoreFromJson(dumped);
      expect(ledger.length, 2);
      expect(ledger.snapshot(sessionId: 'sess-new').entryCount, 2);
      expect(ledger.snapshot(extensionId: 'ext-quote').entryCount, 1);
      expect(ledger.snapshot(source: UsageRequestSource.subAgent).entryCount, 1);
    });
  });

  group('S04-04: 结算替换、幂等重复账单与冲正接口（直接服务 05）', () {
    test('按规格表：¥0.128 估算 -> 渠道乙 ¥0.20 结算 -> 缺价 1 笔 -> 甲到账 ¥0.12 替换 -> 重复账单不变', () {
      final ledger = UsageLedger();
      const t0 = 1700000002000;

      // 1. 渠道甲估算 ¥0.128
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'i1',
          attemptId: 'a1',
          providerRequestId: 'req-jia-1',
          channelId: 'ch-jia',
          providerAccountRef: 'acct-jia',
          requestedModel: 'model-x',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-1',
          currency: 'CNY',
          estimatedCost: 0.128,
          status: BillingSettlementStatus.estimated,
          createdAtMs: t0,
          updatedAtMs: t0,
        ),
      );
      var snap = ledger.snapshot(sessionId: 'sess-1');
      expect(snap.settledByCurrency['CNY'] ?? 0.0, closeTo(0.0, 1e-9));
      expect(snap.estimatedByCurrency['CNY'], closeTo(0.128, 1e-9));
      expect(snap.missingPriceCount, 0);

      // 2. 渠道乙直接已结算 ¥0.20
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'i2',
          attemptId: 'a2',
          providerRequestId: 'req-yi-1',
          channelId: 'ch-yi',
          providerAccountRef: 'acct-yi',
          requestedModel: 'model-y',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-1',
          currency: 'CNY',
          settledCost: 0.20,
          status: BillingSettlementStatus.settled,
          createdAtMs: t0 + 1,
          updatedAtMs: t0 + 1,
        ),
      );
      snap = ledger.snapshot(sessionId: 'sess-1');
      expect(snap.knownTotalForCurrency('CNY'), closeTo(0.328, 1e-9));

      // 3. 未知模型缺价 1 笔
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'i3',
          attemptId: 'a3',
          channelId: 'ch-jia',
          providerAccountRef: 'acct-jia',
          requestedModel: 'unknown-model',
          source: UsageRequestSource.memoryExtract,
          sessionId: 'sess-1',
          status: BillingSettlementStatus.missingPrice,
          createdAtMs: t0 + 2,
          updatedAtMs: t0 + 2,
        ),
      );
      snap = ledger.snapshot(sessionId: 'sess-1');
      expect(snap.knownTotalForCurrency('CNY'), closeTo(0.328, 1e-9));
      expect(snap.missingPriceCount, 1);
      expect(snap.isComplete, isFalse);

      // 4. 甲到账单确认 ¥0.12 -> 原 ¥0.128 估算退出，已结算合计 ¥0.32
      ledger.applySettlement(
        dedupeKeyOrAttemptId: 'acct-jia:req-jia-1',
        settledCost: 0.12,
        currency: 'CNY',
      );
      snap = ledger.snapshot(sessionId: 'sess-1');
      expect(snap.settledByCurrency['CNY'], closeTo(0.32, 1e-9));
      expect(snap.estimatedByCurrency['CNY'] ?? 0.0, closeTo(0.0, 1e-9));
      expect(snap.missingPriceCount, 1);

      // 5. 再次收到同一账单 -> 幂等不变
      ledger.applySettlement(
        dedupeKeyOrAttemptId: 'acct-jia:req-jia-1',
        settledCost: 0.12,
        currency: 'CNY',
      );
      snap = ledger.snapshot(sessionId: 'sess-1');
      expect(snap.settledByCurrency['CNY'], closeTo(0.32, 1e-9));
      expect(ledger.length, 3);

      // 6. 冲正退款 ¥0.02 -> 净已结算 ¥0.30
      ledger.recordReversal(
        originalAttemptId: 'a2',
        reversalAttemptId: 'rev-a2',
        refundAmount: 0.02,
        currency: 'CNY',
      );
      snap = ledger.snapshot(sessionId: 'sess-1');
      expect(snap.settledByCurrency['CNY'], closeTo(0.30, 1e-9));
    });
  });
}
