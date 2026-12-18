import 'package:flutter/foundation.dart';

/// Stage 03（P02/P03/P04）独立回退开关。
class StreamingOptimizationFlags {
  const StreamingOptimizationFlags._();

  /// P02：按运行/子任务/步骤/通道隔离缓冲并局部订阅活动行。
  static bool p02IsolatedNotifiers = true;

  /// P03：缓存已完成展示行、回答去重集合与 ID 索引。
  static bool p03DisplayRowCache = true;

  /// P04：分块存储完整文本并维护有界末尾预览，结束路径强制提交余量。
  static bool p04ChunkedTextStore = true;
}

/// P04 分块文本通道：O(1) 追加，避免流式期间反复拷贝整串；支持有界末尾预览与 UTF-16 代理对安全截断。
class ChunkedTextChannel {
  ChunkedTextChannel({this.maxPreviewChars = 3200});

  final int maxPreviewChars;
  final List<String> _chunks = <String>[];
  int _totalLength = 0;
  String? _cachedFull;
  String _tailPreview = '';

  int get length => _totalLength;
  int get chunkCount => _chunks.length;
  bool get isEmpty => _totalLength == 0;
  bool get isNotEmpty => _totalLength > 0;

  /// 有界末尾预览（安全避开 UTF-16 高代理切半，防止 emoji 乱码）。
  String get tailPreview => _tailPreview;

  /// 追加一块增量文本（O(1) 写入，不拼接历史全文）。
  void append(String chunk) {
    if (chunk.isEmpty) return;
    _chunks.add(chunk);
    _totalLength += chunk.length;
    _cachedFull = null;

    if (maxPreviewChars <= 0) {
      _tailPreview = '';
      return;
    }
    if (chunk.length >= maxPreviewChars) {
      _tailPreview = _safeTail(chunk, maxPreviewChars);
    } else {
      final combined = _tailPreview.isEmpty ? chunk : '$_tailPreview$chunk';
      _tailPreview = combined.length <= maxPreviewChars
          ? combined
          : _safeTail(combined, maxPreviewChars);
    }
  }

  /// 仅在结束、显式复制或保存快照时合并完整文本。
  String materialize() {
    if (_cachedFull != null) return _cachedFull!;
    if (_chunks.isEmpty) return _cachedFull = '';
    if (_chunks.length == 1) return _cachedFull = _chunks.first;
    final buf = StringBuffer();
    for (final c in _chunks) {
      buf.write(c);
    }
    return _cachedFull = buf.toString();
  }

  /// 用最终完整文本覆写（保留防退步语义由调用方判断）。
  void replaceAll(String fullText) {
    _chunks
      ..clear()
      ..add(fullText);
    _totalLength = fullText.length;
    _cachedFull = fullText;
    _tailPreview = fullText.length <= maxPreviewChars
        ? fullText
        : _safeTail(fullText, maxPreviewChars);
  }

  void clear() {
    _chunks.clear();
    _totalLength = 0;
    _cachedFull = '';
    _tailPreview = '';
  }

  static String _safeTail(String s, int maxChars) {
    if (s.length <= maxChars) return s;
    var start = s.length - maxChars;
    // 若切点恰好落在 UTF-16 低代理（0xDC00..0xDFFF），向后退一位避免切坏 emoji
    final cu = s.codeUnitAt(start);
    if (cu >= 0xDC00 && cu <= 0xDFFF && start + 1 < s.length) {
      start += 1;
    }
    return s.substring(start);
  }
}

/// 单个流式步骤的轻量视图快照（供 `ValueListenableBuilder` 局部刷新，不重建整页）。
class StepLiveSnapshot {
  const StepLiveSnapshot({
    required this.runId,
    required this.stepId,
    required this.title,
    required this.reasoningPreview,
    required this.textPreview,
    required this.reasoningLength,
    required this.textLength,
    required this.revision,
    this.finished = false,
    this.status,
    this.durationMs,
  });

  final String runId;
  final String stepId;
  final String title;
  final String reasoningPreview;
  final String textPreview;
  final int reasoningLength;
  final int textLength;
  final int revision;
  final bool finished;
  final String? status;
  final int? durationMs;
}

/// 单个活动步骤的隔离状态（P02 局部订阅 + P04 分块存储）。
class IsolatedStepBuffer {
  IsolatedStepBuffer({
    required this.runId,
    required this.stepId,
    required String title,
    int maxReasoningPreviewChars = 3200,
    int maxTextPreviewChars = 6400,
  })  : _title = title,
        reasoning = ChunkedTextChannel(maxPreviewChars: maxReasoningPreviewChars),
        text = ChunkedTextChannel(maxPreviewChars: maxTextPreviewChars),
        notifier = ValueNotifier<StepLiveSnapshot>(
          StepLiveSnapshot(
            runId: runId,
            stepId: stepId,
            title: title,
            reasoningPreview: '',
            textPreview: '',
            reasoningLength: 0,
            textLength: 0,
            revision: 0,
          ),
        );

  final String runId;
  final String stepId;
  final ChunkedTextChannel reasoning;
  final ChunkedTextChannel text;
  final ValueNotifier<StepLiveSnapshot> notifier;

  final List<String> _pendingReasoning = <String>[];
  final List<String> _pendingText = <String>[];
  String _title;
  bool _finished = false;
  String? _status;
  int? _durationMs;
  int _revision = 0;

  bool get finished => _finished;
  bool get hasPending => _pendingReasoning.isNotEmpty || _pendingText.isNotEmpty;

  void updateTitle(String? title) {
    if (title != null && title.isNotEmpty && title != _title) {
      _title = title;
      _publish();
    }
  }

  void enqueueReasoning(String delta) {
    if (delta.isEmpty || _finished) return;
    _pendingReasoning.add(delta);
  }

  void enqueueText(String delta) {
    if (delta.isEmpty || _finished) return;
    _pendingText.add(delta);
  }

  /// 将待提交增量刷入分块存储并仅通知本行 `ValueNotifier`（不触发父页 setState）。
  ///
  /// [force] 为 true 时跳过任何节流（用于正常结束、停止、异常、断流收尾）。
  bool commitPending({bool force = false}) {
    if (!hasPending) return false;
    if (_pendingReasoning.isNotEmpty) {
      for (final c in _pendingReasoning) {
        reasoning.append(c);
      }
      _pendingReasoning.clear();
    }
    if (_pendingText.isNotEmpty) {
      for (final c in _pendingText) {
        text.append(c);
      }
      _pendingText.clear();
    }
    _publish();
    return true;
  }

  /// 结束收尾：先强制提交全部余量，再按防退步规则与协议剥壳定稿。
  void finish({
    String? status,
    int? durationMs,
    String? summary,
    String Function(String raw)? transformFinalText,
  }) {
    commitPending(force: true);
    final accumulated = text.materialize();
    final raw = (summary != null && summary.length >= accumulated.length)
        ? summary
        : accumulated;
    final finalText = transformFinalText != null ? transformFinalText(raw) : raw;
    if (finalText != accumulated) {
      text.replaceAll(finalText);
    }
    _finished = true;
    _status = status;
    _durationMs = durationMs;
    _publish();
  }

  void _publish() {
    _revision++;
    notifier.value = StepLiveSnapshot(
      runId: runId,
      stepId: stepId,
      title: _title,
      reasoningPreview: reasoning.tailPreview,
      textPreview: text.tailPreview,
      reasoningLength: reasoning.length,
      textLength: text.length,
      revision: _revision,
      finished: _finished,
      status: _status,
      durationMs: _durationMs,
    );
  }

  void dispose() {
    notifier.dispose();
  }
}

/// P02 子任务独立缓冲器（预览只清洗有界尾段，保留 60 条步骤日志上限）。
class SubAgentStreamBuffer {
  SubAgentStreamBuffer({
    required this.runId,
    required this.subagentId,
    this.maxPreviewChars = 600,
    this.maxStepLogs = 60,
  })  : thought = ChunkedTextChannel(maxPreviewChars: maxPreviewChars),
        text = ChunkedTextChannel(maxPreviewChars: maxPreviewChars);

  final String runId;
  final String subagentId;
  final int maxPreviewChars;
  final int maxStepLogs;

  final ChunkedTextChannel thought;
  final ChunkedTextChannel text;
  final List<String> _pendingThought = <String>[];
  final List<String> _pendingText = <String>[];
  final List<String> stepLogs = <String>[];

  String cleanedTailPreview = '';

  void enqueueThought(String delta) {
    if (delta.isEmpty) return;
    _pendingThought.add(delta);
  }

  void enqueueText(String delta) {
    if (delta.isEmpty) return;
    _pendingText.add(delta);
  }

  void addLog(String line) {
    if (line.isEmpty) return;
    stepLogs.add(line);
    if (stepLogs.length > maxStepLogs) {
      stepLogs.removeRange(0, stepLogs.length - maxStepLogs);
    }
  }

  /// 仅对有界尾段做空白压缩清洗，避免每次 delta 全量正则扫描。
  bool flush({bool force = false}) {
    var changed = false;
    if (_pendingThought.isNotEmpty) {
      for (final c in _pendingThought) {
        thought.append(c);
      }
      _pendingThought.clear();
      changed = true;
    }
    if (_pendingText.isNotEmpty) {
      for (final c in _pendingText) {
        text.append(c);
      }
      _pendingText.clear();
      cleanedTailPreview = text.tailPreview
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      changed = true;
    }
    return changed;
  }
}

/// P02 运行/会话/步骤/子任务隔离注册表：
/// - 以 `(runId, subagentId, stepId)` 隔离缓冲，绝不用空串做全局键；
/// - 两会话复用 `turn-1` 或 3 个并行子任务并发吐字绝不串字；
/// - 切会话仅解除视图绑定，原运行可继续在后台结算余量。
class IsolatedStreamingRegistry {
  final Map<String, String> _runToSession = <String, String>{};
  final Map<String, IsolatedStepBuffer> _steps = <String, IsolatedStepBuffer>{};
  final Map<String, SubAgentStreamBuffer> _subAgents =
      <String, SubAgentStreamBuffer>{};
  final Set<String> _closedRuns = <String>{};

  static String _stepKey(String runId, String stepId, {String subagentId = ''}) =>
      '$runId|$subagentId|$stepId';

  static String _subKey(String runId, String subagentId) => '$runId|$subagentId';

  /// 为新运行登记唯一 `runId`，并在拿到正式 `sessionId` 后绑定。
  void registerRun(String runId, {String? sessionId}) {
    if (runId.isEmpty) return;
    _closedRuns.remove(runId);
    if (sessionId != null && sessionId.isNotEmpty) {
      _runToSession[runId] = sessionId;
    }
  }

  /// 首条消息拿到正式 `sessionId` 后回填绑定。
  void bindSession(String runId, String sessionId) {
    if (runId.isEmpty || sessionId.isEmpty) return;
    _runToSession[runId] = sessionId;
  }

  String? sessionOf(String runId) => _runToSession[runId];

  bool isRunClosed(String runId) => _closedRuns.contains(runId);

  /// 判断事件是否唯一归属某个活跃运行（防止旧运行迟到事件串进新会话）。
  bool acceptsEvent({
    required String runId,
    required String? expectedSessionId,
  }) {
    if (runId.isEmpty || _closedRuns.contains(runId)) return false;
    final bound = _runToSession[runId];
    if (bound != null &&
        expectedSessionId != null &&
        expectedSessionId.isNotEmpty &&
        bound != expectedSessionId) {
      return false;
    }
    return true;
  }

  IsolatedStepBuffer ensureStep({
    required String runId,
    required String stepId,
    String subagentId = '',
    String title = '执行中',
  }) {
    final key = _stepKey(runId, stepId, subagentId: subagentId);
    final existing = _steps[key];
    if (existing != null) {
      existing.updateTitle(title);
      return existing;
    }
    final buf = IsolatedStepBuffer(runId: runId, stepId: stepId, title: title);
    _steps[key] = buf;
    return buf;
  }

  IsolatedStepBuffer? getStep({
    required String runId,
    required String stepId,
    String subagentId = '',
  }) =>
      _steps[_stepKey(runId, stepId, subagentId: subagentId)];

  SubAgentStreamBuffer ensureSubAgent({
    required String runId,
    required String subagentId,
  }) {
    final key = _subKey(runId, subagentId);
    return _subAgents.putIfAbsent(
      key,
      () => SubAgentStreamBuffer(runId: runId, subagentId: subagentId),
    );
  }

  /// 强制提交某次运行下的全部未刷余量（跳过一切隔拍节流），再标记运行关闭。
  int forceFlushAndCloseRun(String runId, {String status = 'ok'}) {
    var flushedCount = 0;
    for (final entry in _steps.entries) {
      if (entry.value.runId != runId) continue;
      if (entry.value.commitPending(force: true)) flushedCount++;
      if (!entry.value.finished) {
        entry.value.finish(status: status);
      }
    }
    for (final entry in _subAgents.entries) {
      if (entry.value.runId != runId) continue;
      if (entry.value.flush(force: true)) flushedCount++;
    }
    _closedRuns.add(runId);
    return flushedCount;
  }

  void disposeRun(String runId) {
    final keysToRemove = <String>[];
    for (final entry in _steps.entries) {
      if (entry.value.runId == runId) {
        entry.value.dispose();
        keysToRemove.add(entry.key);
      }
    }
    for (final k in keysToRemove) {
      _steps.remove(k);
    }
    _subAgents.removeWhere((_, v) => v.runId == runId);
    _runToSession.remove(runId);
    _closedRuns.remove(runId);
  }

  void disposeAll() {
    for (final buf in _steps.values) {
      buf.dispose();
    }
    _steps.clear();
    _subAgents.clear();
    _runToSession.clear();
    _closedRuns.clear();
  }
}

/// P03 展示行缓存键：以会话、子任务、展示档位、结构版本号与压缩提示位置隔离缓存（绝不拿 List 引用做键）。
class DisplayRowCacheKey {
  const DisplayRowCacheKey({
    required this.sessionId,
    required this.subagentId,
    required this.stepDetailName,
    required this.structureVersion,
    required this.messageCount,
    required this.compressedNoteCount,
  });

  final String sessionId;
  final String subagentId;
  final String stepDetailName;
  final int structureVersion;
  final int messageCount;
  final int compressedNoteCount;

  @override
  bool operator ==(Object other) =>
      other is DisplayRowCacheKey &&
      other.sessionId == sessionId &&
      other.subagentId == subagentId &&
      other.stepDetailName == stepDetailName &&
      other.structureVersion == structureVersion &&
      other.messageCount == messageCount &&
      other.compressedNoteCount == compressedNoteCount;

  @override
  int get hashCode => Object.hash(
        sessionId,
        subagentId,
        stepDetailName,
        structureVersion,
        messageCount,
        compressedNoteCount,
      );
}

/// P03 历史展示行与消息 ID 索引缓存器。
///
/// - 纯增量阶段不递增 `structureVersion`，全量计算次数保持为 0；
/// - 历史前插、回答到达、压缩提示变动、切换档位、工具完成或子任务结构变动时递增 `structureVersion` 触发重算；
/// - 索引不匹配时自动回退全量计算。
class DisplayRowCache<TMessage, TRow> {
  DisplayRowCacheKey? _lastKey;
  List<TRow>? _cachedRows;
  final Map<String, int> _idToIndex = <String, int>{};

  int fullRecomputeCount = 0;
  int cacheHitCount = 0;

  List<TRow> getOrCompute({
    required DisplayRowCacheKey key,
    required List<TMessage> messages,
    required String Function(TMessage msg) idOf,
    required List<TRow> Function() compute,
  }) {
    if (StreamingOptimizationFlags.p03DisplayRowCache &&
        _cachedRows != null &&
        _lastKey == key &&
        _idToIndex.length == messages.length) {
      cacheHitCount++;
      return _cachedRows!;
    }
    fullRecomputeCount++;
    _idToIndex.clear();
    for (var i = 0; i < messages.length; i++) {
      _idToIndex[idOf(messages[i])] = i;
    }
    final rows = compute();
    _lastKey = key;
    _cachedRows = rows;
    return rows;
  }

  /// O(1) 查找消息下标；若索引失配自动线性兜底。
  int indexOfMessage(
    String id,
    List<TMessage> messages,
    String Function(TMessage msg) idOf,
  ) {
    final idx = _idToIndex[id];
    if (idx != null && idx >= 0 && idx < messages.length && idOf(messages[idx]) == id) {
      return idx;
    }
    for (var i = 0; i < messages.length; i++) {
      if (idOf(messages[i]) == id) {
        _idToIndex[id] = i;
        return i;
      }
    }
    return -1;
  }

  void invalidate() {
    _lastKey = null;
    _cachedRows = null;
    _idToIndex.clear();
  }
}
