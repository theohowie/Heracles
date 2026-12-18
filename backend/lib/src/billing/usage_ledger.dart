/// V3.1 Stage 04 (B03)：统一 Token 计量与请求级事务账本（纯 Dart）。
///
/// 职责边界：
/// - 统一规范化普通输入、缓存读、缓存写、总输入、输出与推理 token；
/// - 彻底杜绝 Claude 缓存二次累加，且缓存写入不计入缓存命中；
/// - 显式区分 Responses 协议的 `0` 与未上报（`null`）；
/// - 按 `invocationId`（逻辑调用）与 `attemptId`（实际尝试）关联重试、后台与恢复；
/// - 凭据只存内部引用（`providerAccountRef`），绝不落盘 API Key 或对话正文。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

/// 规范化后的单次请求 Token 明细（互斥计费项）。
class NormalizedTokenUsage {
  const NormalizedTokenUsage({
    required this.totalInputTokens,
    required this.outputTokens,
    this.regularInputTokens,
    this.cacheReadTokens,
    this.cacheWriteTokens,
    this.reasoningTokens,
    this.cacheReadReported = false,
    this.cacheWriteReported = false,
    this.isAnomalous = false,
  });

  /// 含缓存的总输入 token（用于上下文窗口与总输入口径）。
  final int totalInputTokens;

  /// 可计费输出 token。
  final int outputTokens;

  /// 未命中缓存的普通输入 token（可空：原始报文无法拆分时保持 null，绝不瞎补 0）。
  final int? regularInputTokens;

  /// 缓存读取命中 token（null = 未上报；0 = 显式上报为 0）。
  final int? cacheReadTokens;

  /// 缓存写入创建 token（不作命中；null = 未上报）。
  final int? cacheWriteTokens;

  /// 推理/思考 token（可选）。
  final int? reasoningTokens;

  final bool cacheReadReported;
  final bool cacheWriteReported;

  /// 原始计数互相矛盾或出现负数时置 true，交由上层标“待核对”。
  final bool isAnomalous;

  /// 从 `dart_agent_core` 的 [ModelUsage] 统一规范化（跨 Claude / OpenAI / Responses / DeepSeek）。
  factory NormalizedTokenUsage.fromModelUsage(ModelUsage u) {
    final raw = u.originalUsage;
    if (raw is Map) {
      int? pickInt(Map m, String k) {
        final v = m[k];
        return v is num ? v.toInt() : null;
      }

      // 1. Anthropic 协议：input_tokens（普通）+ cache_read_input_tokens（读）+ cache_creation_input_tokens（写）
      final hasAnthropicCache =
          raw.containsKey('cache_read_input_tokens') ||
          raw.containsKey('cache_creation_input_tokens');
      if (hasAnthropicCache) {
        final rawRegular = pickInt(raw, 'input_tokens');
        final rawRead = pickInt(raw, 'cache_read_input_tokens');
        final rawWrite = pickInt(raw, 'cache_creation_input_tokens');
        final totalIn = rawRegular != null
            ? rawRegular + (rawRead ?? 0) + (rawWrite ?? 0)
            : u.promptTokens;
        final out = pickInt(raw, 'output_tokens') ?? u.completionTokens;
        final reasoning =
            (raw['output_tokens_details'] is Map
                ? pickInt(raw['output_tokens_details'] as Map, 'reasoning_tokens')
                : null) ??
            (u.thoughtToken > 0 ? u.thoughtToken : null);
        final anomalous =
            totalIn < 0 ||
            out < 0 ||
            (rawRegular != null && rawRegular < 0) ||
            (rawRead != null && rawRead < 0) ||
            (rawWrite != null && rawWrite < 0);
        return NormalizedTokenUsage(
          totalInputTokens: totalIn,
          outputTokens: out,
          regularInputTokens: rawRegular,
          cacheReadTokens: rawRead,
          cacheWriteTokens: rawWrite,
          reasoningTokens: reasoning,
          cacheReadReported: raw.containsKey('cache_read_input_tokens') && rawRead != null,
          cacheWriteReported:
              raw.containsKey('cache_creation_input_tokens') && rawWrite != null,
          isAnomalous: anomalous,
        );
      }

      // 2. OpenAI Chat / Responses / DeepSeek
      final details = raw['prompt_tokens_details'] ?? raw['input_tokens_details'];
      int? cacheRead;
      var cacheReadReported = false;
      if (details is Map && details.containsKey('cached_tokens')) {
        cacheRead = pickInt(details, 'cached_tokens');
        cacheReadReported = cacheRead != null;
      } else if (raw.containsKey('prompt_cache_hit_tokens')) {
        cacheRead = pickInt(raw, 'prompt_cache_hit_tokens');
        cacheReadReported = cacheRead != null;
      }

      final totalIn =
          pickInt(raw, 'prompt_tokens') ??
          pickInt(raw, 'input_tokens') ??
          u.promptTokens;
      final out =
          pickInt(raw, 'completion_tokens') ??
          pickInt(raw, 'output_tokens') ??
          u.completionTokens;
      final outDetails =
          raw['completion_tokens_details'] ?? raw['output_tokens_details'];
      final reasoning = outDetails is Map
          ? pickInt(outDetails, 'reasoning_tokens')
          : (u.thoughtToken > 0 ? u.thoughtToken : null);

      final regular = cacheReadReported
          ? totalIn - (cacheRead ?? 0)
          : totalIn;
      final anomalous =
          totalIn < 0 ||
          out < 0 ||
          (cacheRead != null && (cacheRead < 0 || cacheRead > totalIn));

      return NormalizedTokenUsage(
        totalInputTokens: totalIn,
        outputTokens: out,
        regularInputTokens: anomalous ? null : regular,
        cacheReadTokens: cacheRead,
        cacheWriteTokens: null,
        reasoningTokens: reasoning,
        cacheReadReported: cacheReadReported,
        cacheWriteReported: false,
        isAnomalous: anomalous,
      );
    }

    // 无 originalUsage 时：保守取 promptTokens/completionTokens，不把默认 0 伪装成显式上报
    final cached = u.cachedToken > 0 ? u.cachedToken : null;
    final regular = cached != null ? (u.promptTokens - cached) : u.promptTokens;
    final anomalous =
        u.promptTokens < 0 ||
        u.completionTokens < 0 ||
        (cached != null && cached > u.promptTokens);
    return NormalizedTokenUsage(
      totalInputTokens: u.promptTokens,
      outputTokens: u.completionTokens,
      regularInputTokens: anomalous ? null : regular,
      cacheReadTokens: cached,
      cacheWriteTokens: null,
      reasoningTokens: u.thoughtToken > 0 ? u.thoughtToken : null,
      cacheReadReported: cached != null,
      cacheWriteReported: false,
      isAnomalous: anomalous,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'totalInputTokens': totalInputTokens,
        'outputTokens': outputTokens,
        if (regularInputTokens != null) 'regularInputTokens': regularInputTokens,
        if (cacheReadTokens != null) 'cacheReadTokens': cacheReadTokens,
        if (cacheWriteTokens != null) 'cacheWriteTokens': cacheWriteTokens,
        if (reasoningTokens != null) 'reasoningTokens': reasoningTokens,
        'cacheReadReported': cacheReadReported,
        'cacheWriteReported': cacheWriteReported,
        'isAnomalous': isAnomalous,
      };

  factory NormalizedTokenUsage.fromJson(Map<String, Object?> json) =>
      NormalizedTokenUsage(
        totalInputTokens: (json['totalInputTokens'] as num?)?.toInt() ?? 0,
        outputTokens: (json['outputTokens'] as num?)?.toInt() ?? 0,
        regularInputTokens: (json['regularInputTokens'] as num?)?.toInt(),
        cacheReadTokens: (json['cacheReadTokens'] as num?)?.toInt(),
        cacheWriteTokens: (json['cacheWriteTokens'] as num?)?.toInt(),
        reasoningTokens: (json['reasoningTokens'] as num?)?.toInt(),
        cacheReadReported: json['cacheReadReported'] == true,
        cacheWriteReported: json['cacheWriteReported'] == true,
        isAnomalous: json['isAnomalous'] == true,
      );
}

/// 请求来源分类（B03：主请求、压缩摘要、记忆提炼、子任务、自动化与扩展）。
enum UsageRequestSource {
  mainChat,
  compactionSummary,
  memoryExtract,
  subAgent,
  automation,
  extension;

  static UsageRequestSource parse(String? raw) =>
      UsageRequestSource.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => UsageRequestSource.mainChat,
      );
}

/// 账本记录结算状态。
enum BillingSettlementStatus {
  /// 已按费率快照估算，尚未收到渠道真实账单。
  estimated,

  /// 已由真实账单结算确认。
  settled,

  /// 缺少有效价格（禁止显示为 0 元免费）。
  missingPrice,

  /// 缺少有效用量（禁止归为免费）。
  missingUsage,

  /// 超时/中断/矛盾计数，扣费未知，待核对。
  pendingReconcile,

  /// 已冲正/退款。
  refunded;

  static BillingSettlementStatus parse(String? raw) =>
      BillingSettlementStatus.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => BillingSettlementStatus.pendingReconcile,
      );
}

/// 请求级账本单笔记录（不含 API Key、不含请求正文）。
class UsageLedgerEntry {
  const UsageLedgerEntry({
    required this.invocationId,
    required this.attemptId,
    required this.channelId,
    required this.providerAccountRef,
    required this.requestedModel,
    required this.source,
    required this.status,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.providerRequestId,
    this.sessionId,
    this.operationId,
    this.subagentId,
    this.extensionId,
    this.routedModel,
    this.rateSnapshotId,
    this.usage,
    this.currency,
    this.estimatedCost,
    this.settledCost,
    this.reversalOfAttemptId,
  });

  final String invocationId;
  final String attemptId;
  final String? providerRequestId;
  final String channelId;

  /// 凭据内部引用 ID（严禁存原始 API Key）。
  final String providerAccountRef;
  final String requestedModel;
  final String? routedModel;
  final String? rateSnapshotId;
  final UsageRequestSource source;
  final String? sessionId;
  final String? operationId;
  final String? subagentId;
  final String? extensionId;
  final NormalizedTokenUsage? usage;
  final String? currency;
  final double? estimatedCost;
  final double? settledCost;
  final BillingSettlementStatus status;
  final String? reversalOfAttemptId;
  final int createdAtMs;
  final int updatedAtMs;

  /// 唯一去重键：优先 `(providerAccountRef, providerRequestId)`，缺省退回 `attempt:$attemptId`。
  String get dedupeKey {
    final reqId = providerRequestId?.trim() ?? '';
    if (reqId.isNotEmpty) {
      return '$providerAccountRef:$reqId';
    }
    return 'attempt:$attemptId';
  }

  /// 当前生效模型（路由后型号可确认时优先）。
  String get effectiveModel =>
      (routedModel != null && routedModel!.trim().isNotEmpty)
          ? routedModel!.trim()
          : requestedModel;

  UsageLedgerEntry copyWith({
    String? providerRequestId,
    String? sessionId,
    String? routedModel,
    String? rateSnapshotId,
    NormalizedTokenUsage? usage,
    String? currency,
    double? estimatedCost,
    double? settledCost,
    BillingSettlementStatus? status,
    int? updatedAtMs,
  }) =>
      UsageLedgerEntry(
        invocationId: invocationId,
        attemptId: attemptId,
        providerRequestId: providerRequestId ?? this.providerRequestId,
        channelId: channelId,
        providerAccountRef: providerAccountRef,
        requestedModel: requestedModel,
        routedModel: routedModel ?? this.routedModel,
        rateSnapshotId: rateSnapshotId ?? this.rateSnapshotId,
        source: source,
        sessionId: sessionId ?? this.sessionId,
        operationId: operationId,
        subagentId: subagentId,
        extensionId: extensionId,
        usage: usage ?? this.usage,
        currency: currency ?? this.currency,
        estimatedCost: estimatedCost ?? this.estimatedCost,
        settledCost: settledCost ?? this.settledCost,
        status: status ?? this.status,
        reversalOfAttemptId: reversalOfAttemptId,
        createdAtMs: createdAtMs,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'invocationId': invocationId,
        'attemptId': attemptId,
        if (providerRequestId != null) 'providerRequestId': providerRequestId,
        'channelId': channelId,
        'providerAccountRef': providerAccountRef,
        'requestedModel': requestedModel,
        if (routedModel != null) 'routedModel': routedModel,
        if (rateSnapshotId != null) 'rateSnapshotId': rateSnapshotId,
        'source': source.name,
        if (sessionId != null) 'sessionId': sessionId,
        if (operationId != null) 'operationId': operationId,
        if (subagentId != null) 'subagentId': subagentId,
        if (extensionId != null) 'extensionId': extensionId,
        if (usage != null) 'usage': usage!.toJson(),
        if (currency != null) 'currency': currency,
        if (estimatedCost != null) 'estimatedCost': estimatedCost,
        if (settledCost != null) 'settledCost': settledCost,
        'status': status.name,
        if (reversalOfAttemptId != null) 'reversalOfAttemptId': reversalOfAttemptId,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
      };

  factory UsageLedgerEntry.fromJson(Map<String, Object?> json) =>
      UsageLedgerEntry(
        invocationId: json['invocationId']?.toString() ?? '',
        attemptId: json['attemptId']?.toString() ?? '',
        providerRequestId: json['providerRequestId']?.toString(),
        channelId: json['channelId']?.toString() ?? '',
        providerAccountRef: json['providerAccountRef']?.toString() ?? '',
        requestedModel: json['requestedModel']?.toString() ?? '',
        routedModel: json['routedModel']?.toString(),
        rateSnapshotId: json['rateSnapshotId']?.toString(),
        source: UsageRequestSource.parse(json['source']?.toString()),
        sessionId: json['sessionId']?.toString(),
        operationId: json['operationId']?.toString(),
        subagentId: json['subagentId']?.toString(),
        extensionId: json['extensionId']?.toString(),
        usage: json['usage'] is Map
            ? NormalizedTokenUsage.fromJson(
                Map<String, Object?>.from(json['usage'] as Map),
              )
            : null,
        currency: json['currency']?.toString(),
        estimatedCost: (json['estimatedCost'] as num?)?.toDouble(),
        settledCost: (json['settledCost'] as num?)?.toDouble(),
        status: BillingSettlementStatus.parse(json['status']?.toString()),
        reversalOfAttemptId: json['reversalOfAttemptId']?.toString(),
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// 供 05 计价展示与预算提醒消费的统一快照（不同币种不混合相加）。
class UsageLedgerSnapshot {
  const UsageLedgerSnapshot({
    required this.entryCount,
    required this.settledByCurrency,
    required this.estimatedByCurrency,
    required this.missingPriceCount,
    required this.missingUsageCount,
    required this.pendingReconcileCount,
    required this.totalInputTokens,
    required this.totalOutputTokens,
    required this.totalCacheReadTokens,
    required this.legacyEstimatedOnly,
  });

  final int entryCount;
  final Map<String, double> settledByCurrency;
  final Map<String, double> estimatedByCurrency;
  final int missingPriceCount;
  final int missingUsageCount;
  final int pendingReconcileCount;
  final int totalInputTokens;
  final int totalOutputTokens;
  final int totalCacheReadTokens;
  final bool legacyEstimatedOnly;

  /// 指定币种的已知合计（已结算 + 未结算估算，绝不跨币种混加）。
  double knownTotalForCurrency(String currency) =>
      (settledByCurrency[currency] ?? 0.0) +
      (estimatedByCurrency[currency] ?? 0.0);

  /// 已知金额是否完整（无缺价、无缺用量、无待核对）。
  bool get isComplete =>
      missingPriceCount == 0 &&
      missingUsageCount == 0 &&
      pendingReconcileCount == 0;
}

/// 请求级事务账本（唯一键幂等写入 + 结算替换 + 冲正 + 会话/扩展/来源筛选）。
class UsageLedger {
  static const int currentSchemaVersion = 1;

  final Map<String, UsageLedgerEntry> _byAttemptId = <String, UsageLedgerEntry>{};
  final Map<String, String> _dedupeKeyToAttemptId = <String, String>{};
  final List<void Function(UsageLedgerEntry entry)> _listeners =
      <void Function(UsageLedgerEntry entry)>[];

  int get length => _byAttemptId.length;
  List<UsageLedgerEntry> get entries =>
      List<UsageLedgerEntry>.unmodifiable(_byAttemptId.values);

  void addListener(void Function(UsageLedgerEntry entry) listener) {
    _listeners.add(listener);
  }

  void removeListener(void Function(UsageLedgerEntry entry) listener) {
    _listeners.remove(listener);
  }

  /// 幂等写入或覆盖同一 `attemptId` / `dedupeKey`（SSE 累计用量覆盖，不重复相加）。
  UsageLedgerEntry upsert(UsageLedgerEntry entry) {
    final existingAttemptId =
        _dedupeKeyToAttemptId[entry.dedupeKey] ??
        (_byAttemptId.containsKey(entry.attemptId) ? entry.attemptId : null);

    if (existingAttemptId != null) {
      final prev = _byAttemptId[existingAttemptId]!;
      // 已结算记录不得被后来的估算覆盖
      if (prev.status == BillingSettlementStatus.settled &&
          entry.status == BillingSettlementStatus.estimated) {
        return prev;
      }
      final merged = entry.copyWith(
        sessionId: entry.sessionId ?? prev.sessionId,
      );
      _byAttemptId[existingAttemptId] = merged;
      _dedupeKeyToAttemptId[merged.dedupeKey] = existingAttemptId;
      _notify(merged);
      return merged;
    }

    _byAttemptId[entry.attemptId] = entry;
    _dedupeKeyToAttemptId[entry.dedupeKey] = entry.attemptId;
    _notify(entry);
    return entry;
  }

  /// 首条消息拿到正式 `sessionId` 后按 `operationId` 回填关联，绝不产生第二笔记录。
  int bindSessionByOperationId(String operationId, String sessionId) {
    if (operationId.isEmpty || sessionId.isEmpty) return 0;
    var updated = 0;
    for (final key in _byAttemptId.keys.toList()) {
      final e = _byAttemptId[key]!;
      if (e.operationId == operationId &&
          (e.sessionId == null || e.sessionId!.isEmpty)) {
        final next = e.copyWith(
          sessionId: sessionId,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        _byAttemptId[key] = next;
        updated++;
      }
    }
    return updated;
  }

  /// 真实账单到达：用已结算金额替换原估算（重复收到同一账单幂等不变）。
  UsageLedgerEntry? applySettlement({
    required String dedupeKeyOrAttemptId,
    required double settledCost,
    required String currency,
    String? providerRequestId,
    int? settledAtMs,
  }) {
    final attemptId =
        _dedupeKeyToAttemptId[dedupeKeyOrAttemptId] ??
        (_byAttemptId.containsKey(dedupeKeyOrAttemptId)
            ? dedupeKeyOrAttemptId
            : null);
    if (attemptId == null) return null;
    final prev = _byAttemptId[attemptId]!;
    if (prev.status == BillingSettlementStatus.settled &&
        prev.settledCost == settledCost &&
        prev.currency == currency) {
      return prev;
    }
    final next = UsageLedgerEntry(
      invocationId: prev.invocationId,
      attemptId: prev.attemptId,
      providerRequestId: providerRequestId ?? prev.providerRequestId,
      channelId: prev.channelId,
      providerAccountRef: prev.providerAccountRef,
      requestedModel: prev.requestedModel,
      routedModel: prev.routedModel,
      rateSnapshotId: prev.rateSnapshotId,
      source: prev.source,
      sessionId: prev.sessionId,
      operationId: prev.operationId,
      subagentId: prev.subagentId,
      extensionId: prev.extensionId,
      usage: prev.usage,
      currency: currency,
      estimatedCost: null, // 原估算退出合计
      settledCost: settledCost,
      status: BillingSettlementStatus.settled,
      reversalOfAttemptId: prev.reversalOfAttemptId,
      createdAtMs: prev.createdAtMs,
      updatedAtMs: settledAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    _byAttemptId[attemptId] = next;
    _dedupeKeyToAttemptId[next.dedupeKey] = attemptId;
    _notify(next);
    return next;
  }

  /// 冲正/退款：新增一条负向结算冲正记录，保留原账目可审计。
  UsageLedgerEntry recordReversal({
    required String originalAttemptId,
    required String reversalAttemptId,
    required double refundAmount,
    required String currency,
    int? atMs,
  }) {
    final orig = _byAttemptId[originalAttemptId];
    final ts = atMs ?? DateTime.now().millisecondsSinceEpoch;
    final entry = UsageLedgerEntry(
      invocationId: orig?.invocationId ?? 'rev-$originalAttemptId',
      attemptId: reversalAttemptId,
      channelId: orig?.channelId ?? 'unknown',
      providerAccountRef: orig?.providerAccountRef ?? 'unknown',
      requestedModel: orig?.requestedModel ?? 'unknown',
      routedModel: orig?.routedModel,
      rateSnapshotId: orig?.rateSnapshotId,
      source: orig?.source ?? UsageRequestSource.mainChat,
      sessionId: orig?.sessionId,
      operationId: orig?.operationId,
      subagentId: orig?.subagentId,
      extensionId: orig?.extensionId,
      currency: currency,
      settledCost: -refundAmount.abs(),
      status: BillingSettlementStatus.refunded,
      reversalOfAttemptId: originalAttemptId,
      createdAtMs: ts,
      updatedAtMs: ts,
    );
    return upsert(entry);
  }

  /// 按条件筛选并生成统一聚合快照（供弹窗、会话、扩展与预算提醒共享）。
  UsageLedgerSnapshot snapshot({
    String? sessionId,
    String? extensionId,
    UsageRequestSource? source,
    bool legacyEstimatedOnly = false,
  }) {
    final settled = <String, double>{};
    final estimated = <String, double>{};
    var missingPrice = 0;
    var missingUsage = 0;
    var pending = 0;
    var count = 0;
    var totalIn = 0;
    var totalOut = 0;
    var totalCacheRead = 0;

    for (final e in _byAttemptId.values) {
      if (sessionId != null && e.sessionId != sessionId) continue;
      if (extensionId != null && e.extensionId != extensionId) continue;
      if (source != null && e.source != source) continue;

      count++;
      final u = e.usage;
      if (u != null) {
        totalIn += u.totalInputTokens;
        totalOut += u.outputTokens;
        totalCacheRead += u.cacheReadTokens ?? 0;
      }

      switch (e.status) {
        case BillingSettlementStatus.settled:
        case BillingSettlementStatus.refunded:
          if (e.currency != null && e.settledCost != null) {
            settled[e.currency!] = (settled[e.currency!] ?? 0.0) + e.settledCost!;
          }
        case BillingSettlementStatus.estimated:
          if (e.currency != null && e.estimatedCost != null) {
            estimated[e.currency!] =
                (estimated[e.currency!] ?? 0.0) + e.estimatedCost!;
          }
        case BillingSettlementStatus.missingPrice:
          missingPrice++;
        case BillingSettlementStatus.missingUsage:
          missingUsage++;
        case BillingSettlementStatus.pendingReconcile:
          pending++;
      }
    }

    return UsageLedgerSnapshot(
      entryCount: count,
      settledByCurrency: Map<String, double>.unmodifiable(settled),
      estimatedByCurrency: Map<String, double>.unmodifiable(estimated),
      missingPriceCount: missingPrice,
      missingUsageCount: missingUsage,
      pendingReconcileCount: pending,
      totalInputTokens: totalIn,
      totalOutputTokens: totalOut,
      totalCacheReadTokens: totalCacheRead,
      legacyEstimatedOnly: legacyEstimatedOnly && count == 0,
    );
  }

  /// 持久化序列化（含 schemaVersion，不含凭据与正文）。
  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': currentSchemaVersion,
        'entries': <Map<String, Object?>>[
          for (final e in _byAttemptId.values) e.toJson(),
        ],
      };

  /// 从持久化快照恢复（幂等，重复恢复不会产生双倍记录）。
  void restoreFromJson(Map<String, Object?> json) {
    final rawEntries = json['entries'];
    if (rawEntries is! List) return;
    for (final item in rawEntries) {
      if (item is Map) {
        upsert(UsageLedgerEntry.fromJson(Map<String, Object?>.from(item)));
      }
    }
  }

  void _notify(UsageLedgerEntry entry) {
    for (final listener in List<void Function(UsageLedgerEntry)>.of(_listeners)) {
      listener(entry);
    }
  }
}
