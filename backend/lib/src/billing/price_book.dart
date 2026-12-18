/// V3.1 Stage 05 (B01 / B02 / B03)：渠道价格表、中转试算与事务级预算提醒（纯 Dart）。
library;

import 'usage_ledger.dart';

/// 计价单位。
enum PricingUnit {
  per1kTokens(1000),
  per1MTokens(1000000),
  perRequest(1);

  const PricingUnit(this.divisor);
  final int divisor;
}

/// 价格来源可信度分级（B01）。
enum PriceSourceKind {
  /// 用户为当前渠道手填的有效价格。
  userCustom,

  /// 该渠道可验证的官方/渠道价表。
  channelVerified,

  /// 官方直连精确型号参考价。
  officialReference,

  /// 中转站用户显式选择“跟随官方价”（必须标“按官方价估算”）。
  relayFollowOfficial,
}

/// 渠道计费能力矩阵（S05-04）。
class ChannelBillingCapability {
  const ChannelBillingCapability({
    required this.channelId,
    required this.supportsManualRate,
    required this.hasVerifiedPriceTable,
    required this.supportsReconciliation,
    required this.reconciliationScopeNote,
  });

  final String channelId;
  final bool supportsManualRate;
  final bool hasVerifiedPriceTable;
  final bool supportsReconciliation;
  final String reconciliationScopeNote;
}

/// 单条版本化渠道模型价格规则。
class ChannelPriceRule {
  ChannelPriceRule({
    required this.snapshotId,
    required this.channelId,
    required this.modelExactId,
    required this.currency,
    required this.unit,
    required this.sourceKind,
    required this.effectiveFromMs,
    this.effectiveToMs,
    this.billingGroup = 'default',
    this.regularInputRate,
    this.cacheReadRate,
    this.cacheWriteRate,
    this.outputRate,
    this.reasoningRate,
    this.fixedPerRequestFee,
    this.multiplier = 1.0,
    this.isFinalPrice = true,
    this.isExplicitFree = false,
  }) {
    if (multiplier <= 0) {
      throw ArgumentError.value(multiplier, 'multiplier', '倍率必须大于 0');
    }
    for (final entry in <String, double?>{
      'regularInputRate': regularInputRate,
      'cacheReadRate': cacheReadRate,
      'cacheWriteRate': cacheWriteRate,
      'outputRate': outputRate,
      'reasoningRate': reasoningRate,
      'fixedPerRequestFee': fixedPerRequestFee,
    }.entries) {
      if (entry.value != null && entry.value! < 0) {
        throw ArgumentError.value(entry.value, entry.key, '费率不能为负数');
      }
    }
  }

  final String snapshotId;
  final String channelId;
  final String modelExactId;
  final String billingGroup;
  final String currency;
  final PricingUnit unit;
  final PriceSourceKind sourceKind;
  final int effectiveFromMs;
  final int? effectiveToMs;

  final double? regularInputRate;
  final double? cacheReadRate;
  final double? cacheWriteRate;
  final double? outputRate;
  final double? reasoningRate;
  final double? fixedPerRequestFee;
  final double multiplier;

  /// 为 true 时表示填写的已是最终折后价，禁用重复乘倍率。
  final bool isFinalPrice;

  /// 显式免费规则（¥0.00）与缺价严格区分。
  final bool isExplicitFree;

  bool isEffectiveAt(int atMs) =>
      atMs >= effectiveFromMs && (effectiveToMs == null || atMs < effectiveToMs!);

  /// 单位换算：把当前单价等价换算为每百万 Token 单价（用于表单实时核对防千倍误填）。
  double? get regularInputPer1M => regularInputRate == null
      ? null
      : regularInputRate! * (1000000.0 / unit.divisor);
}

/// 费用计算结果（区分完整估算、显式免费、缺价与缺用量）。
class CostCalculationResult {
  const CostCalculationResult({
    required this.status,
    required this.currency,
    this.amount,
    this.rateSnapshotId,
    this.sourceKind,
    this.label,
    this.missingReason,
  });

  final BillingSettlementStatus status;
  final String? currency;
  final double? amount;
  final String? rateSnapshotId;
  final PriceSourceKind? sourceKind;
  final String? label;
  final String? missingReason;
}

/// 版本化渠道价格簿：按精确 `(channelId, modelExactId, billingGroup, effectiveAt)` 匹配，
/// 修改价格产生新快照，绝不追改已结算历史。
class PriceBook {
  final List<ChannelPriceRule> _rules = <ChannelPriceRule>[];
  final Map<String, ChannelBillingCapability> _capabilities =
      <String, ChannelBillingCapability>{};

  void registerCapability(ChannelBillingCapability cap) {
    _capabilities[cap.channelId] = cap;
  }

  ChannelBillingCapability? capabilityOf(String channelId) =>
      _capabilities[channelId];

  List<ChannelBillingCapability> get channelMatrix =>
      List<ChannelBillingCapability>.unmodifiable(_capabilities.values);

  void upsertRule(ChannelPriceRule rule) {
    _rules.removeWhere((r) => r.snapshotId == rule.snapshotId);
    _rules.add(rule);
  }

  /// 按 B01 优先级查找有效价格：userCustom > channelVerified > officialReference > relayFollowOfficial。
  /// 严格按 `(channelId, modelExactId)` 匹配，同名模型跨渠道独立计价；
  /// 中转渠道绝不自动套用官方参考价（除非显式配置 `relayFollowOfficial`）。
  ChannelPriceRule? resolveRule({
    required String channelId,
    required String modelExactId,
    String billingGroup = 'default',
    int? atMs,
  }) {
    final ts = atMs ?? DateTime.now().millisecondsSinceEpoch;
    final candidates = _rules.where((r) =>
        r.channelId == channelId &&
        r.modelExactId == modelExactId &&
        r.billingGroup == billingGroup &&
        r.isEffectiveAt(ts)).toList();
    if (candidates.isEmpty) return null;

    int priority(PriceSourceKind k) => switch (k) {
      PriceSourceKind.userCustom => 0,
      PriceSourceKind.channelVerified => 1,
      PriceSourceKind.officialReference => 2,
      PriceSourceKind.relayFollowOfficial => 3,
    };

    candidates.sort((a, b) {
      final p = priority(a.sourceKind).compareTo(priority(b.sourceKind));
      if (p != 0) return p;
      return b.effectiveFromMs.compareTo(a.effectiveFromMs);
    });
    return candidates.first;
  }
}

/// 定点金额计算器（B02：互斥计费项、防浮点漂移、区分最终价与基础价×倍率）。
class CostResolver {
  const CostResolver._();

  /// 十进制定点缩放因子（1e9 保证千/百万单位换算精确无二进制浮点尾差）。
  static const int _scale = 1000000000;

  static CostCalculationResult calculate({
    required NormalizedTokenUsage? usage,
    required ChannelPriceRule? rule,
    bool reasoningIncludedInOutput = true,
  }) {
    if (usage == null) {
      return const CostCalculationResult(
        status: BillingSettlementStatus.missingUsage,
        currency: null,
        label: '缺用量',
        missingReason: '请求未返回有效 Token 用量',
      );
    }
    if (usage.isAnomalous) {
      return const CostCalculationResult(
        status: BillingSettlementStatus.pendingReconcile,
        currency: null,
        label: '待核对',
        missingReason: '原始用量计数存在矛盾',
      );
    }
    if (rule == null) {
      return const CostCalculationResult(
        status: BillingSettlementStatus.missingPrice,
        currency: null,
        label: '待定价',
        missingReason: '当前渠道与模型未配置有效单价',
      );
    }
    if (rule.isExplicitFree) {
      return CostCalculationResult(
        status: BillingSettlementStatus.estimated,
        currency: rule.currency,
        amount: 0.0,
        rateSnapshotId: rule.snapshotId,
        sourceKind: rule.sourceKind,
        label: '免费',
      );
    }

    // 1. 互斥计费项归一化
    final regularIn = usage.regularInputTokens;
    if (regularIn == null) {
      return CostCalculationResult(
        status: BillingSettlementStatus.pendingReconcile,
        currency: rule.currency,
        rateSnapshotId: rule.snapshotId,
        sourceKind: rule.sourceKind,
        label: '待核对',
        missingReason: '无法拆分普通输入与缓存用量',
      );
    }
    final cacheRead = usage.cacheReadTokens ?? 0;
    final cacheWrite = usage.cacheWriteTokens ?? 0;
    final output = usage.outputTokens;
    final extraReasoning =
        (!reasoningIncludedInOutput && rule.reasoningRate != null)
            ? (usage.reasoningTokens ?? 0)
            : 0;

    if (rule.unit != PricingUnit.perRequest &&
        (rule.regularInputRate == null || rule.outputRate == null)) {
      return CostCalculationResult(
        status: BillingSettlementStatus.missingPrice,
        currency: rule.currency,
        rateSnapshotId: rule.snapshotId,
        sourceKind: rule.sourceKind,
        label: '待定价',
        missingReason: '缺少普通输入或输出单价',
      );
    }
    if (cacheRead > 0 && rule.cacheReadRate == null && rule.unit != PricingUnit.perRequest) {
      return CostCalculationResult(
        status: BillingSettlementStatus.missingPrice,
        currency: rule.currency,
        rateSnapshotId: rule.snapshotId,
        sourceKind: rule.sourceKind,
        label: '待定价',
        missingReason: '存在缓存读取用量但未配置缓存读取单价',
      );
    }
    if (cacheWrite > 0 && rule.cacheWriteRate == null && rule.unit != PricingUnit.perRequest) {
      return CostCalculationResult(
        status: BillingSettlementStatus.missingPrice,
        currency: rule.currency,
        rateSnapshotId: rule.snapshotId,
        sourceKind: rule.sourceKind,
        label: '待定价',
        missingReason: '存在缓存写入用量但未配置缓存写入单价',
      );
    }

    var scaledTotal = 0;
    int termScaled(int count, double? rate) {
      if (count <= 0 || rate == null) return 0;
      return ((count * rate / rule.unit.divisor) * _scale).round();
    }

    if (rule.unit != PricingUnit.perRequest) {
      scaledTotal += termScaled(regularIn, rule.regularInputRate);
      scaledTotal += termScaled(cacheRead, rule.cacheReadRate);
      scaledTotal += termScaled(cacheWrite, rule.cacheWriteRate);
      scaledTotal += termScaled(output, rule.outputRate);
      scaledTotal += termScaled(extraReasoning, rule.reasoningRate);
    }
    if (!rule.isFinalPrice && rule.multiplier != 1.0) {
      scaledTotal = (scaledTotal * rule.multiplier).round();
    }
    if (rule.fixedPerRequestFee != null && rule.fixedPerRequestFee! > 0) {
      scaledTotal += (rule.fixedPerRequestFee! * _scale).round();
    }

    final amount = scaledTotal / _scale;
    final label = rule.sourceKind == PriceSourceKind.relayFollowOfficial
        ? '按官方价估算'
        : '估算';
    return CostCalculationResult(
      status: BillingSettlementStatus.estimated,
      currency: rule.currency,
      amount: amount,
      rateSnapshotId: rule.snapshotId,
      sourceKind: rule.sourceKind,
      label: label,
    );
  }
}

/// 事务后预算提醒事件（从 `build()` 移出，持久化首次跨线去重，保留两位小数不出现 ¥0）。
class BudgetAlertEvent {
  const BudgetAlertEvent({
    required this.sessionId,
    required this.currency,
    required this.knownTotal,
    required this.threshold,
    required this.thresholdVersion,
    required this.missingPriceCount,
    required this.message,
  });

  final String sessionId;
  final String currency;
  final double knownTotal;
  final double threshold;
  final int thresholdVersion;
  final int missingPriceCount;
  final String message;
}

/// 持久化预算提醒控制器（按 `(sessionId, thresholdVersion, currency)` 首次跨线去重）。
class BudgetAlertController {
  BudgetAlertController({
    required this.ledger,
    required this.threshold,
    this.currency = 'CNY',
    this.thresholdVersion = 1,
    Set<String>? persistedCrossedKeys,
  }) : _crossedKeys = Set<String>.of(persistedCrossedKeys ?? const <String>{});

  final UsageLedger ledger;
  double threshold;
  String currency;
  int thresholdVersion;
  final Set<String> _crossedKeys;

  Set<String> get persistedCrossedKeys => Set<String>.unmodifiable(_crossedKeys);

  /// 手动调整阈值时递增 `thresholdVersion`，允许在新阈值下重新评估首次跨线。
  void updateThreshold(double newThreshold) {
    if (newThreshold == threshold) return;
    threshold = newThreshold;
    thresholdVersion++;
  }

  String _alertKey(String sessionId) =>
      '$sessionId|v$thresholdVersion|$currency';

  /// 在账本事务提交后调用（禁止在 Widget.build 中调用）。
  /// 阈值 `<= 0` 关闭提醒；跨线后仅首次返回 [BudgetAlertEvent]，不自动停止任务。
  BudgetAlertEvent? evaluateAfterTransaction(String sessionId) {
    if (threshold <= 0 || sessionId.isEmpty) return null;
    final key = _alertKey(sessionId);
    if (_crossedKeys.contains(key)) return null;

    final snap = ledger.snapshot(sessionId: sessionId);
    final known = snap.knownTotalForCurrency(currency);
    if (known + 1e-9 < threshold) return null;

    _crossedKeys.add(key);
    final symbol = currency == 'CNY' ? '¥' : '$currency ';
    final totalStr = '$symbol${known.toStringAsFixed(2)}';
    final threshStr = '$symbol${threshold.toStringAsFixed(2)}';
    final suffix = snap.missingPriceCount > 0
        ? '，另有 ${snap.missingPriceCount} 笔未定价请求'
        : '';
    return BudgetAlertEvent(
      sessionId: sessionId,
      currency: currency,
      knownTotal: known,
      threshold: threshold,
      thresholdVersion: thresholdVersion,
      missingPriceCount: snap.missingPriceCount,
      message: '已知费用达到 $totalStr（已超阈值 $threshStr$suffix）',
    );
  }
}
