import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// P01 可关闭的性能与正确性基线采集器。
///
/// 设计约束（V3.1 P01 / S01-01 / S01-03）：
/// 1. 正式包默认关闭（仅在显式开启 `--dart-define=HERACLES_PERF_PROBE=true`
///    或调用 [setEnabled(true)] 时采集）。关闭时所有记录方法直接早退，
///    不改变任何业务输出、渲染节奏、模型参数或权限级别。
/// 2. 所有进程内时延在同一单调时钟域（[Stopwatch]）内求差；跨 Engine
///    （主引擎 / 后台引擎）通过 `operationId` + 单调序号 `seq` 关联。
/// 3. 仅记录阶段、耗时、长度、计数、队列峰值、帧统计与迟到事件归属，
///    **严禁**写入 API Key、URL、提示词、网页正文或用户文件内容。
class PerfBaselineTelemetry {
  PerfBaselineTelemetry._();

  /// 全局单例。
  static final PerfBaselineTelemetry instance = PerfBaselineTelemetry._();

  /// 编译期默认开关（正式构建默认 false）。
  static const bool _compileTimeEnabled = bool.fromEnvironment(
    'HERACLES_PERF_PROBE',
    defaultValue: false,
  );

  /// 60 Hz 单帧预算（微秒，16.7 ms）。
  static const int kFrameBudget60HzUs = 16700;

  /// 120 Hz 单帧预算（微秒，8.3 ms）。
  static const int kFrameBudget120HzUs = 8300;

  final Stopwatch _clock = Stopwatch();
  bool _enabled = !kReleaseMode && _compileTimeEnabled;
  bool _frameCallbackAttached = false;
  int _seq = 0;

  String? _activeOperationId;
  final Map<String, PerfRunMetrics> _runs = <String, PerfRunMetrics>{};
  final List<int> _frameBuildUs = <int>[];
  final List<int> _frameRasterUs = <int>[];
  final List<PerfLateEventRecord> _lateEvents = <PerfLateEventRecord>[];

  /// 当前是否开启采样。
  bool get enabled => _enabled;

  /// 当前活跃的操作 ID（主/后台运行的关联键）。
  String? get activeOperationId => _activeOperationId;

  /// 单调递增序号，用于跨线程/跨引擎事件关联。
  int nextSeq() => ++_seq;

  /// 当前单调微秒时间戳（同一时钟域）。
  int nowUs() {
    if (!_clock.isRunning) _clock.start();
    return _clock.elapsedMicroseconds;
  }

  /// 开关采样。关闭时立即解绑帧回调；不会修改业务状态。
  void setEnabled(bool value, {bool attachFrameTimings = true}) {
    if (_enabled == value) {
      if (value && attachFrameTimings && !_frameCallbackAttached) {
        _attachFrameTimings();
      }
      return;
    }
    _enabled = value;
    if (value) {
      if (!_clock.isRunning) _clock.start();
      if (attachFrameTimings) {
        _attachFrameTimings();
      }
    } else {
      _detachFrameTimings();
    }
  }

  /// 重置已收集的基线指标（不改变开关状态）。
  void reset() {
    _runs.clear();
    _frameBuildUs.clear();
    _frameRasterUs.clear();
    _lateEvents.clear();
    _activeOperationId = null;
    _seq = 0;
  }

  void _attachFrameTimings() {
    if (_frameCallbackAttached) return;
    try {
      SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
      _frameCallbackAttached = true;
    } catch (_) {
      // 非 Flutter UI Binding 环境（如纯 VM 测试）静默跳过。
    }
  }

  void _detachFrameTimings() {
    if (!_frameCallbackAttached) return;
    try {
      SchedulerBinding.instance.removeTimingsCallback(_onFrameTimings);
    } catch (_) {
      // 忽略
    } finally {
      _frameCallbackAttached = false;
    }
  }

  void _onFrameTimings(List<FrameTiming> timings) {
    if (!_enabled) return;
    for (final t in timings) {
      _frameBuildUs.add(t.buildDuration.inMicroseconds);
      _frameRasterUs.add(t.rasterDuration.inMicroseconds);
    }
  }

  /// 测试/离线回放注入帧耗时样本（微秒）。
  @visibleForTesting
  void recordFrameTimingSample({
    required int buildUs,
    required int rasterUs,
  }) {
    if (!_enabled) return;
    _frameBuildUs.add(buildUs);
    _frameRasterUs.add(rasterUs);
  }

  PerfRunMetrics _ensureRun(
    String operationId, {
    String engine = 'main',
    bool activate = false,
  }) {
    final op = operationId.isEmpty ? 'op-default' : operationId;
    if (activate) _activeOperationId = op;
    return _runs.putIfAbsent(
      op,
      () => PerfRunMetrics(
        operationId: op,
        engine: engine,
        createdUs: nowUs(),
      ),
    );
  }

  PerfRunMetrics? _resolveRun(String? operationId) {
    final op = (operationId != null && operationId.isNotEmpty)
        ? operationId
        : _activeOperationId;
    if (op == null) return null;
    return _runs[op];
  }

  void _markTimeline(String stage, Map<String, Object?> args) {
    developer.Timeline.instantSync(
      'heracles.p01.$stage',
      arguments: args,
    );
  }

  /// 1. 记录请求开始。
  int recordRequestStart({
    required String operationId,
    String engine = 'main',
    bool autoExtractEnabled = false,
  }) {
    if (!_enabled) return 0;
    final seq = nextSeq();
    final run = _ensureRun(operationId, engine: engine, activate: true);
    run.requestStartUs ??= nowUs();
    run.autoExtractEnabled = autoExtractEnabled;
    _markTimeline('request_start', <String, Object?>{
      'op': run.operationId,
      'engine': run.engine,
      'seq': seq,
      'autoExtract': autoExtractEnabled,
    });
    return seq;
  }

  /// 2. 记录首批数据 / 首字到达（以及持续更新末字时间）。
  int recordTokenDelta({
    String? operationId,
    required String channel,
    required int charLength,
    String? stepId,
    String engine = 'main',
  }) {
    if (!_enabled) return 0;
    final seq = nextSeq();
    final run = operationId != null && operationId.isNotEmpty
        ? _ensureRun(operationId, engine: engine)
        : _resolveRun(null);
    if (run == null) return seq;
    final ts = nowUs();
    run.firstTokenUs ??= ts;
    run.lastOutputUs = ts;
    run.tokenDeltaEvents += 1;
    run.tokenDeltaChars += charLength;
    _markTimeline('token_delta', <String, Object?>{
      'op': run.operationId,
      'engine': run.engine,
      'seq': seq,
      'ch': channel,
      'step': stepId ?? '',
      'len': charLength,
    });
    return seq;
  }

  /// 3. 记录正文平滑器入队。
  void recordSmootherEnqueue({
    String? operationId,
    required int charLength,
    required int queueDepth,
  }) {
    if (!_enabled) return;
    final run = _resolveRun(operationId);
    if (run == null) return;
    run.smootherEnqueueCount += 1;
    run.smootherTotalChars += charLength;
    if (queueDepth > run.smootherQueuePeak) {
      run.smootherQueuePeak = queueDepth;
    }
  }

  /// 4. 记录正文平滑器出队。
  void recordSmootherDequeue({
    String? operationId,
    required int charLength,
    required int queueDepthAfter,
  }) {
    if (!_enabled) return;
    final run = _resolveRun(operationId);
    if (run == null) return;
    run.smootherDequeueCount += 1;
    run.lastOutputUs = nowUs();
    if (queueDepthAfter > run.smootherQueuePeak) {
      run.smootherQueuePeak = queueDepthAfter;
    }
  }

  /// 5. 记录界面批次提交（以及首个可见帧钩子）。
  void recordUiBatchCommit({
    String? operationId,
    required int batchChars,
    required int bufferKeys,
  }) {
    if (!_enabled) return;
    final run = _resolveRun(operationId);
    if (run == null) return;
    final ts = nowUs();
    run.uiBatchCommitCount += 1;
    run.uiBatchTotalChars += batchChars;
    if (batchChars > run.uiBatchMaxChars) {
      run.uiBatchMaxChars = batchChars;
    }
    if (bufferKeys > run.uiDeltaBufferPeak) {
      run.uiDeltaBufferPeak = bufferKeys;
    }
    run.lastOutputUs = ts;
    if (run.firstVisibleFrameUs == null && !run._awaitingFirstFrame) {
      run._awaitingFirstFrame = true;
      try {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (_enabled && run.firstVisibleFrameUs == null) {
            run.firstVisibleFrameUs = nowUs();
            _markTimeline('first_visible_frame', <String, Object?>{
              'op': run.operationId,
              'seq': nextSeq(),
            });
          }
        });
      } catch (_) {
        run.firstVisibleFrameUs = ts;
      }
    }
  }

  /// 6. 记录聊天页 build 重建次数。
  void recordUiRebuild({String? operationId}) {
    if (!_enabled) return;
    final run = _resolveRun(operationId);
    if (run == null) return;
    run.uiRebuildCount += 1;
  }

  /// 7. 记录活跃子任务数。
  void recordActiveSubAgents({
    String? operationId,
    required int activeCount,
  }) {
    if (!_enabled) return;
    final run = _resolveRun(operationId);
    if (run == null) return;
    if (activeCount > run.maxActiveSubAgents) {
      run.maxActiveSubAgents = activeCount;
    }
  }

  /// 8. 记录工具调用完成（对 `web_fetch` 单独归类，**绝不记录 URL 或正文**）。
  void recordToolFinished({
    String? operationId,
    required String toolName,
    required int durationMs,
    required int outputChars,
    required bool isError,
  }) {
    if (!_enabled) return;
    final run = _resolveRun(operationId);
    if (run == null) return;
    run.toolCallCount += 1;
    run.toolTotalMs += durationMs;
    run.lastOutputUs = nowUs();
    if (toolName == 'web_fetch') {
      run.webFetchCount += 1;
      run.webFetchTotalMs += durationMs;
      if (outputChars > run.webFetchMaxOutputChars) {
        run.webFetchMaxOutputChars = outputChars;
      }
    }
    _markTimeline('tool_finished', <String, Object?>{
      'op': run.operationId,
      'seq': nextSeq(),
      'tool': toolName,
      'ms': durationMs,
      'len': outputChars,
      'err': isError,
    });
  }

  /// 9. 记录记忆提炼起止（用于把“末字已显示但任务仍忙”从网络/掉帧中剥离）。
  void recordMemoryExtractStage({
    String? operationId,
    required String stage,
    int? durationMs,
    int? factsCount,
  }) {
    if (!_enabled) return;
    final run = _resolveRun(operationId);
    if (run == null) return;
    final ts = nowUs();
    if (stage == 'memory_extract_start') {
      run.memoryExtractStartUs ??= ts;
    } else if (stage == 'memory_extract_end') {
      run.memoryExtractEndUs = ts;
      if (durationMs != null) {
        run.memoryExtractDurationMs = durationMs;
      } else if (run.memoryExtractStartUs != null) {
        run.memoryExtractDurationMs =
            ((ts - run.memoryExtractStartUs!) / 1000).round();
      }
      if (factsCount != null) {
        run.memoryFactsCount = factsCount;
      }
    }
    _markTimeline(stage, <String, Object?>{
      'op': run.operationId,
      'seq': nextSeq(),
      'ms': ?durationMs,
      'count': ?factsCount,
    });
  }

  /// 10. 记录任务结束。
  void recordRunEnd({
    String? operationId,
    required bool ok,
    required bool cancelled,
  }) {
    if (!_enabled) return;
    final run = _resolveRun(operationId);
    if (run == null) return;
    run.runEndUs = nowUs();
    run.ok = ok;
    run.cancelled = cancelled;
    _markTimeline('run_end', <String, Object?>{
      'op': run.operationId,
      'engine': run.engine,
      'seq': nextSeq(),
      'ok': ok,
      'cancelled': cancelled,
    });
    if (_activeOperationId == run.operationId) {
      _activeOperationId = null;
    }
  }

  /// 11. 记录迟到事件（可判定具体哪次运行受影响）。
  void recordLateEvent({
    required String affectedOperationId,
    String? activeOperationId,
    required String eventType,
    String? stepId,
    required String reason,
  }) {
    if (!_enabled) return;
    final rec = PerfLateEventRecord(
      seq: nextSeq(),
      atUs: nowUs(),
      affectedOperationId: affectedOperationId,
      activeOperationId: activeOperationId ?? _activeOperationId ?? '',
      eventType: eventType,
      stepId: stepId ?? '',
      reason: reason,
    );
    _lateEvents.add(rec);
    _markTimeline('late_event', <String, Object?>{
      'seq': rec.seq,
      'affectedOp': rec.affectedOperationId,
      'activeOp': rec.activeOperationId,
      'type': rec.eventType,
      'step': rec.stepId,
      'reason': rec.reason,
    });
  }

  /// 获取某次运行的只读指标快照。
  PerfRunMetrics? runMetrics(String operationId) => _runs[operationId];

  /// 导出严格脱敏的指标报告（不含密钥、网址、正文和用户文件内容）。
  Map<String, Object?> exportSanitizedReport() {
    return <String, Object?>{
      'schema': 'heracles.p01.baseline.v1',
      'enabled': _enabled,
      'frames': _summarizeFrames(),
      'runs': <String, Object?>{
        for (final entry in _runs.entries) entry.key: entry.value.toJson(),
      },
      'lateEvents': <Map<String, Object?>>[
        for (final e in _lateEvents) e.toJson(),
      ],
    };
  }

  Map<String, Object?> _summarizeFrames() {
    final count = _frameBuildUs.length;
    if (count == 0) {
      return const <String, Object?>{
        'frameCount': 0,
        'buildP95Ms': 0.0,
        'buildP99Ms': 0.0,
        'buildMaxMs': 0.0,
        'rasterP95Ms': 0.0,
        'rasterP99Ms': 0.0,
        'rasterMaxMs': 0.0,
        'slowFrames60Hz': 0,
        'slowFrameRatio60Hz': 0.0,
        'slowFrames120Hz': 0,
        'slowFrameRatio120Hz': 0.0,
      };
    }
    final sortedBuild = List<int>.of(_frameBuildUs)..sort();
    final sortedRaster = List<int>.of(_frameRasterUs)..sort();
    var slow60 = 0;
    var slow120 = 0;
    for (var i = 0; i < count; i++) {
      final b = _frameBuildUs[i];
      final r = _frameRasterUs[i];
      if (b > kFrameBudget60HzUs || r > kFrameBudget60HzUs) slow60++;
      if (b > kFrameBudget120HzUs || r > kFrameBudget120HzUs) slow120++;
    }
    return <String, Object?>{
      'frameCount': count,
      'buildP95Ms': _percentileUs(sortedBuild, 0.95) / 1000.0,
      'buildP99Ms': _percentileUs(sortedBuild, 0.99) / 1000.0,
      'buildMaxMs': sortedBuild.last / 1000.0,
      'rasterP95Ms': _percentileUs(sortedRaster, 0.95) / 1000.0,
      'rasterP99Ms': _percentileUs(sortedRaster, 0.99) / 1000.0,
      'rasterMaxMs': sortedRaster.last / 1000.0,
      'slowFrames60Hz': slow60,
      'slowFrameRatio60Hz': slow60 / count,
      'slowFrames120Hz': slow120,
      'slowFrameRatio120Hz': slow120 / count,
    };
  }

  static int _percentileUs(List<int> sorted, double p) {
    if (sorted.isEmpty) return 0;
    final idx = ((sorted.length - 1) * p).ceil().clamp(0, sorted.length - 1);
    return sorted[idx];
  }
}

/// 单次运行的脱敏分段指标。
class PerfRunMetrics {
  PerfRunMetrics({
    required this.operationId,
    required this.engine,
    required this.createdUs,
  });

  final String operationId;
  final String engine;
  final int createdUs;

  bool autoExtractEnabled = false;
  bool? ok;
  bool? cancelled;

  int? requestStartUs;
  int? firstTokenUs;
  int? firstVisibleFrameUs;
  int? lastOutputUs;
  int? memoryExtractStartUs;
  int? memoryExtractEndUs;
  int? runEndUs;

  bool _awaitingFirstFrame = false;

  int tokenDeltaEvents = 0;
  int tokenDeltaChars = 0;

  int smootherEnqueueCount = 0;
  int smootherDequeueCount = 0;
  int smootherQueuePeak = 0;
  int smootherTotalChars = 0;

  int uiBatchCommitCount = 0;
  int uiBatchTotalChars = 0;
  int uiBatchMaxChars = 0;
  int uiDeltaBufferPeak = 0;
  int uiRebuildCount = 0;

  int maxActiveSubAgents = 0;

  int toolCallCount = 0;
  int toolTotalMs = 0;
  int webFetchCount = 0;
  int webFetchTotalMs = 0;
  int webFetchMaxOutputChars = 0;

  int? memoryExtractDurationMs;
  int memoryFactsCount = 0;

  /// 请求开始到首字（网络等待 + 首 token 延迟）。
  double? get requestToFirstTokenMs =>
      _diffMs(requestStartUs, firstTokenUs);

  /// 首字到首个可见帧。
  double? get firstTokenToFirstVisibleFrameMs =>
      _diffMs(firstTokenUs, firstVisibleFrameUs);

  /// 末字到记忆提炼结束。
  double? get lastOutputToMemoryExtractEndMs =>
      _diffMs(lastOutputUs, memoryExtractEndUs);

  /// 末字到任务结束（收尾等待，含记忆提炼与落盘）。
  double? get lastOutputToRunEndMs => _diffMs(lastOutputUs, runEndUs);

  /// 记忆提炼耗时。
  double? get memoryExtractMs {
    if (memoryExtractDurationMs != null) {
      return memoryExtractDurationMs!.toDouble();
    }
    return _diffMs(memoryExtractStartUs, memoryExtractEndUs);
  }

  /// 总耗时。
  double? get totalWallMs => _diffMs(requestStartUs, runEndUs);

  /// 每秒界面重建次数。
  double get rebuildsPerSecond {
    final total = totalWallMs;
    if (total == null || total <= 0) return 0.0;
    return uiRebuildCount / (total / 1000.0);
  }

  static double? _diffMs(int? startUs, int? endUs) {
    if (startUs == null || endUs == null) return null;
    final delta = endUs - startUs;
    return delta < 0 ? 0.0 : delta / 1000.0;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'engine': engine,
        'autoExtractEnabled': autoExtractEnabled,
        'ok': ?ok,
        'cancelled': ?cancelled,
        'requestToFirstTokenMs': requestToFirstTokenMs,
        'firstTokenToFirstVisibleFrameMs': firstTokenToFirstVisibleFrameMs,
        'lastOutputToMemoryExtractEndMs': lastOutputToMemoryExtractEndMs,
        'memoryExtractMs': memoryExtractMs,
        'memoryFactsCount': memoryFactsCount,
        'lastOutputToRunEndMs': lastOutputToRunEndMs,
        'totalWallMs': totalWallMs,
        'tokenDeltaEvents': tokenDeltaEvents,
        'tokenDeltaChars': tokenDeltaChars,
        'smootherEnqueueCount': smootherEnqueueCount,
        'smootherDequeueCount': smootherDequeueCount,
        'smootherQueuePeak': smootherQueuePeak,
        'smootherTotalChars': smootherTotalChars,
        'uiBatchCommitCount': uiBatchCommitCount,
        'uiBatchTotalChars': uiBatchTotalChars,
        'uiBatchMaxChars': uiBatchMaxChars,
        'uiDeltaBufferPeak': uiDeltaBufferPeak,
        'uiRebuildCount': uiRebuildCount,
        'rebuildsPerSecond': rebuildsPerSecond,
        'maxActiveSubAgents': maxActiveSubAgents,
        'toolCallCount': toolCallCount,
        'toolTotalMs': toolTotalMs,
        'webFetchCount': webFetchCount,
        'webFetchTotalMs': webFetchTotalMs,
        'webFetchMaxOutputChars': webFetchMaxOutputChars,
      };
}

/// 迟到事件归属记录（不含正文内容）。
class PerfLateEventRecord {
  const PerfLateEventRecord({
    required this.seq,
    required this.atUs,
    required this.affectedOperationId,
    required this.activeOperationId,
    required this.eventType,
    required this.stepId,
    required this.reason,
  });

  final int seq;
  final int atUs;
  final String affectedOperationId;
  final String activeOperationId;
  final String eventType;
  final String stepId;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'seq': seq,
        'atUs': atUs,
        'affectedOperationId': affectedOperationId,
        'activeOperationId': activeOperationId,
        'eventType': eventType,
        'stepId': stepId,
        'reason': reason,
      };
}
