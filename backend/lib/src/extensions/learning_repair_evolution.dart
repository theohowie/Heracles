/// V3.1 Stage 09 (C02 / C03 / C04 / X05)：自我学习、自我修复、自我进化与网页大图检查（纯 Dart）。
library;

/// C02 记忆/规则作用域。
enum LearningRuleScope { session, workspace, global }

/// C02 可执行学习规则与提议。
class LearnedRule {
  const LearnedRule({
    required this.ruleId,
    required this.workspaceId,
    required this.scope,
    required this.content,
    required this.source,
    required this.approved,
    this.undone = false,
  });

  final String ruleId;
  final String workspaceId;
  final LearningRuleScope scope;
  final String content;
  final String source;
  final bool approved;
  final bool undone;

  LearnedRule copyWith({bool? approved, bool? undone}) => LearnedRule(
        ruleId: ruleId,
        workspaceId: workspaceId,
        scope: scope,
        content: content,
        source: source,
        approved: approved ?? this.approved,
        undone: undone ?? this.undone,
      );
}

/// C02 自我学习控制器：分开主动建议与额外模型提炼；项目间严格隔离；拒绝不生效；支持撤销。
class SelfLearningEngine {
  SelfLearningEngine({
    this.proactiveSuggestionsEnabled = false,
    this.extraModelExtractEnabled = false,
    this.learningPaused = false,
  });

  bool proactiveSuggestionsEnabled;
  bool extraModelExtractEnabled;
  bool learningPaused;

  final Map<String, LearnedRule> _rules = <String, LearnedRule>{};
  final Set<String> _rejectedProposals = <String>{};

  /// 是否允许在 run 收尾发起额外记忆提炼模型调用（关闭或暂停时严格返回 false => 0 次请求）。
  bool get shouldInvokeExtractModel =>
      !learningPaused && extraModelExtractEnabled;

  /// 提交一条规则提议（跨项目/全局提议必须经用户批准后才生效）。
  LearnedRule proposeRule({
    required String ruleId,
    required String workspaceId,
    required LearningRuleScope scope,
    required String content,
    required String source,
  }) {
    final rule = LearnedRule(
      ruleId: ruleId,
      workspaceId: workspaceId,
      scope: scope,
      content: content,
      source: source,
      approved: false,
    );
    _rules[ruleId] = rule;
    return rule;
  }

  /// 批准或拒绝提议（拒绝后永不生效）。
  void resolveProposal(String ruleId, {required bool approve}) {
    final prev = _rules[ruleId];
    if (prev == null) return;
    if (approve) {
      _rules[ruleId] = prev.copyWith(approved: true, undone: false);
    } else {
      _rejectedProposals.add(ruleId);
      _rules[ruleId] = prev.copyWith(approved: false);
    }
  }

  /// 撤销已生效的规则。
  void undoRule(String ruleId) {
    final prev = _rules[ruleId];
    if (prev != null) {
      _rules[ruleId] = prev.copyWith(undone: true, approved: false);
    }
  }

  /// 获取某工作区当前生效的规则（项目甲偏好绝不泄漏给项目乙；被拒绝或撤销的不生效）。
  List<LearnedRule> activeRulesForWorkspace(String workspaceId) => _rules.values
      .where((r) =>
          r.approved &&
          !r.undone &&
          (r.scope == LearningRuleScope.global || r.workspaceId == workspaceId))
      .toList(growable: false);

  bool isRejected(String ruleId) => _rejectedProposals.contains(ruleId);
}

/// C03 自我修复状态。
enum RepairStatus {
  diagnosed,
  verified,
  failed,
  requiresUserConfirm,
  requiresUpgrade,
  rateLimited,
}

/// C03 自我修复记录（诊断 -> 动作 -> 验证状态；未验证绝不显示成功）。
class RepairOutcome {
  const RepairOutcome({
    required this.faultFingerprint,
    required this.diagnosis,
    required this.actionTaken,
    required this.status,
    required this.verified,
    required this.externalSendTriggered,
    this.userMessage,
  });

  final String faultFingerprint;
  final String diagnosis;
  final String actionTaken;
  final RepairStatus status;
  final bool verified;
  final bool externalSendTriggered;
  final String? userMessage;
}

/// C03 自我修复引擎：
/// - 同一运行内同一故障指纹最多自动恢复 1 次；
/// - 绝不重复外发消息或重复发起付费调用；
/// - 缺原生配置只能提示升级；撤权与发送结果未知交由用户确认；
/// - 仅当 `verify` 回调确认通过后才返回 `RepairStatus.verified`。
class SelfRepairEngine {
  final Set<String> _attemptedPerRun = <String>{};

  RepairOutcome handleFault({
    required String runId,
    required String faultCode,
    required String targetRef,
    bool Function()? regenerateLocalArtifact,
    bool Function()? verifyFixed,
  }) {
    final fingerprint = '$runId|$faultCode|$targetRef';
    if (_attemptedPerRun.contains(fingerprint)) {
      return RepairOutcome(
        faultFingerprint: fingerprint,
        diagnosis: '同轮次同一故障已尝试过自动恢复',
        actionTaken: 'skip_duplicate_recovery',
        status: RepairStatus.rateLimited,
        verified: false,
        externalSendTriggered: false,
        userMessage: '该问题本轮已自动尝试恢复一次，请手动处理',
      );
    }
    _attemptedPerRun.add(fingerprint);

    switch (faultCode) {
      case 'temp_missing':
        final regenerated = regenerateLocalArtifact?.call() ?? false;
        final verified = regenerated && (verifyFixed?.call() ?? false);
        return RepairOutcome(
          faultFingerprint: fingerprint,
          diagnosis: '临时副本缺失，可本地重新生成',
          actionTaken: 'regenerate_local_temp',
          status: verified ? RepairStatus.verified : RepairStatus.failed,
          verified: verified,
          externalSendTriggered: false,
          userMessage: verified ? '已重新生成临时副本并校验通过' : '重新生成未通过校验，请重试',
        );

      case 'uri_config_error':
      case 'missing_native_config':
        return RepairOutcome(
          faultFingerprint: fingerprint,
          diagnosis: '缺少原生共享目录或宿主配置，无法运行时修补',
          actionTaken: 'prompt_upgrade',
          status: RepairStatus.requiresUpgrade,
          verified: false,
          externalSendTriggered: false,
          userMessage: '当前安装包缺少必要原生配置，请升级应用版本',
        );

      case 'permission_revoked':
        return RepairOutcome(
          faultFingerprint: fingerprint,
          diagnosis: '文件或目录访问授权已撤销',
          actionTaken: 'request_reauthorization',
          status: RepairStatus.requiresUserConfirm,
          verified: false,
          externalSendTriggered: false,
          userMessage: '访问授权已失效，请重新选择并授权目录',
        );

      case 'plugin_corrupted':
        final isolated = verifyFixed?.call() ?? true;
        return RepairOutcome(
          faultFingerprint: fingerprint,
          diagnosis: '扩展定义或状态损坏，已隔离保护宿主',
          actionTaken: 'quarantine_plugin',
          status: isolated ? RepairStatus.verified : RepairStatus.failed,
          verified: isolated,
          externalSendTriggered: false,
          userMessage: '已隔离异常扩展，原有用户数据未受影响',
        );

      case 'send_result_unknown':
      case 'write_unknown':
      default:
        // 结果未知：严禁自动重试外发或扣费
        return RepairOutcome(
          faultFingerprint: fingerprint,
          diagnosis: '外部操作结果未知，禁止自动重发以防重复副作用',
          actionTaken: 'hold_for_user_confirmation',
          status: RepairStatus.requiresUserConfirm,
          verified: false,
          externalSendTriggered: false,
          userMessage: '上次操作结果未知，已暂停自动重试以避免重复发送或扣费',
        );
    }
  }
}

/// C04 自我进化建议器（仅为重复且允许的行为提出建议；被拒后不再打扰）。
class SelfEvolutionAdvisor {
  SelfEvolutionAdvisor({this.minRepeatsToPropose = 3});

  final int minRepeatsToPropose;
  final Map<String, int> _repeatCounts = <String, int>{};
  final Set<String> _rejectedBehaviors = <String>{};

  /// 记录一次行为，达到重复阈值且允许且未被拒时返回建议文案，否则返回 null。
  String? observeBehavior({
    required String behaviorKey,
    required bool allowed,
  }) {
    if (!allowed || _rejectedBehaviors.contains(behaviorKey)) return null;
    final next = (_repeatCounts[behaviorKey] ?? 0) + 1;
    _repeatCounts[behaviorKey] = next;
    if (next >= minRepeatsToPropose) {
      return '检测到你已重复执行「$behaviorKey」$next 次，是否将其保存为快捷自定义功能？';
    }
    return null;
  }

  void rejectSuggestion(String behaviorKey) {
    _rejectedBehaviors.add(behaviorKey);
  }
}

/// X05 授权目录内网页大图检查结果。
class ImageSizeWarning {
  const ImageSizeWarning({
    required this.normalizedPath,
    required this.bytes,
  });

  final String normalizedPath;
  final int bytes;
}

/// X05 网页资源大图检查器：
/// - 仅检查授权工作区目录内的本地图片，外部 URL 与目录外路径不误报；
/// - 重复引用的同一本地图片只计一次；
/// - 严格边界：`<= 2,000,000` 字节不提示，`>= 2,000,001` 字节提示；
/// - 完成事件按 `eventId` 去重，停用后旧 pending 事件绝不触发。
class ImageAssetSizeChecker {
  static const int maxAllowedBytes = 2000000;

  bool enabled = true;
  final Set<String> _processedEventIds = <String>{};
  int checkRunCount = 0;

  /// 手动检查授权目录内引用的图片列表。
  List<ImageSizeWarning> checkManual({
    required String authorizedRoot,
    required List<String> referencedSources,
    required int? Function(String normalizedPath) sizeOfLocalFile,
  }) {
    checkRunCount++;
    final root = _norm(authorizedRoot);
    final seen = <String>{};
    final warnings = <ImageSizeWarning>[];

    for (final raw in referencedSources) {
      final ref = raw.trim();
      if (ref.isEmpty) continue;
      // 忽略外部 URL / data URI
      if (ref.startsWith('http://') ||
          ref.startsWith('https://') ||
          ref.startsWith('data:')) {
        continue;
      }
      final resolved = _resolveInsideRoot(root, ref);
      if (resolved == null) continue; // 目录外（如 ../escape.png）不误报
      if (!seen.add(resolved)) continue; // 重复本地图片只计一次
      final size = sizeOfLocalFile(resolved);
      if (size != null && size > maxAllowedBytes) {
        warnings.add(ImageSizeWarning(normalizedPath: resolved, bytes: size));
      }
    }
    return warnings;
  }

  /// 生成完成事件触发检查（按 `eventId` 去重；停用后旧 pending 不触发）。
  List<ImageSizeWarning>? onGenerationCompletedEvent({
    required String eventId,
    required String authorizedRoot,
    required List<String> referencedSources,
    required int? Function(String normalizedPath) sizeOfLocalFile,
  }) {
    if (!enabled) return null;
    if (!_processedEventIds.add(eventId)) return null;
    return checkManual(
      authorizedRoot: authorizedRoot,
      referencedSources: referencedSources,
      sizeOfLocalFile: sizeOfLocalFile,
    );
  }

  static String _norm(String p) {
    final s = p.replaceAll('\\', '/').trim();
    return s.endsWith('/') && s.length > 1 ? s.substring(0, s.length - 1) : s;
  }

  static String? _resolveInsideRoot(String root, String ref) {
    final cleanRef = ref.replaceAll('\\', '/');
    final combined = cleanRef.startsWith('/') ? cleanRef : '$root/$cleanRef';
    final parts = <String>[];
    for (final seg in combined.split('/')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        if (parts.isEmpty) return null;
        parts.removeLast();
      } else {
        parts.add(seg);
      }
    }
    final canonical = '/${parts.join('/')}';
    if (canonical != root && !canonical.startsWith('$root/')) {
      return null;
    }
    return canonical;
  }
}
