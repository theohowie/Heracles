// **Agent 运行时抽象**（2026-12-02，双 Engine 架构 Phase 1）。
//
// ## 为什么要有这层接口
//
// 现在的执行循环（`LocalAgentExecutor.run`）是**页面直接调**的：chat_screen 里
// `_bridge.run(...)` → 事件进 UI → 结果进 `_messages`。这带来一个结构性问题：
// **任务的生命周期绑着 UI**（离开页面/切后台就可能被系统回收），而 Agent 任务
// 本身应该独立于界面存在。
//
// 计划采用的架构（用户带来的方案）：
//
// ```
// FlutterEngine #1（UI）        FlutterEngine #2（后台执行，由 Kotlin 服务持有）
//        │                                 │
//        └──────── Kotlin Foreground Service（生命周期 + 通知）────────┘
//                          │
//                  任务/检查点持久化（现有会话 JSONL + checkpoint 行）
// ```
//
// 这一层的职责：把"跑一个任务"的所有入口收敛成 [AgentRuntime]，
// 让后台 Engine 与服务只依赖这个接口，**不重写**已有的规划器/工具/循环 ——
// 现有执行器通过 [ExecutorAgentRuntime] 适配即可。
//
// ⚠️ 两个 Engine 各有独立 Dart Isolate，**不能共享普通 Dart 对象**：
// 跨 Engine 只走 MethodChannel（见 `agent_background_entry.dart`）。
library;

import 'dart:async';

/// 任务状态（持久化的权威口径；UI/服务/后台 Engine 都用它对齐）。
enum BackgroundTaskStatus {
  running,
  paused,
  waitingForNetwork,
  waitingForUnlock,

  /// 已完成 —— 恢复逻辑**不再动它**。
  completed,

  /// 已取消 —— 恢复逻辑**不再动它**。
  cancelled,

  /// 失败 —— 是否重试由错误类型决定（见各执行器）。
  failed,
}

/// 一次**已发生的工具执行**（方案 §5.3：工具调用要有自己的 executionId）。
///
/// 进程被杀时，"工具执行完了但结果没落盘"的窗口不可消除；
/// 我们能做的是**记下来**：恢复时把这份账交给模型（"这些步骤执行过，先核对再继续"），
/// 并对**任何**副作用步骤保持怀疑，而不是只盯最后一次。
class CompletedStep {
  const CompletedStep({
    required this.step,
    required this.tool,
    this.executionId = '',
    this.atMs = 0,
  });

  /// 第几步（从 1 开始，与事件里的 step 一致）。
  final int step;
  final String tool;

  /// 幂等键：`任务id:步骤:工具` —— 支持幂等键的服务可直接拿它去重。
  final String executionId;
  final int atMs;

  /// 序列化为可持久化或跨通道传输的 JSON 映射。
  Map<String, Object?> toJson() => {
        'step': step,
        'tool': tool,
        if (executionId.isNotEmpty) 'executionId': executionId,
        'atMs': atMs,
      };

  /// 从原始 JSON 对象反序列化 [CompletedStep]，非法数据时返回 null。
  static CompletedStep? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final step = (raw['step'] as num?)?.toInt() ?? 0;
    final tool = (raw['tool'] as String?)?.trim() ?? '';
    if (step <= 0 || tool.isEmpty) return null;
    return CompletedStep(
      step: step,
      tool: tool,
      executionId: (raw['executionId'] as String?)?.trim() ?? '',
      atMs: (raw['atMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 后台任务的持久化形状（不依赖 Flutter/UI 类型）。
class BackgroundTask {
  const BackgroundTask({
    required this.id,
    required this.instruction,
    this.workspacePath = '',
    this.sessionId,
    this.status = BackgroundTaskStatus.running,
    this.step = 0,
    this.totalSteps = 0,
    this.checkpointJson,
    this.resumeFromStep,
    this.resumeLastTool,
    this.userConfirmedResume = false,
    this.completedSteps = const <CompletedStep>[],
    this.result,
    this.error,
    this.updatedAtMs = 0,
  });

  final String id;
  final String instruction;
  final String workspacePath;
  final String? sessionId;
  final BackgroundTaskStatus status;
  final int step;
  final int totalSteps;
  final String? checkpointJson;

  /// 恢复执行时：上次中断在第几步 / 最后一个工具（2026-12-02）。
  ///
  /// 有值时后台运行器会在请求前加一段"先核对再继续"的说明 ——
  /// 方案要求的"不要把所有 RUNNING 任务一律重新执行"。
  final int? resumeFromStep;
  final String? resumeLastTool;

  /// 用户已在任务中心确认过「继续」（2026-12-03）。
  /// 为 true 时**绕过**副作用安全门 —— 但仍会提示模型先核对再继续。
  final bool userConfirmedResume;

  /// 已经执行过的工具（含幂等键）；恢复时作为"先核对再继续"的依据。
  final List<CompletedStep> completedSteps;

  final String? result;
  final String? error;
  final int updatedAtMs;

  /// 序列化为可持久化或跨通道传输的 JSON 映射。
  Map<String, Object?> toJson() => {
        'id': id,
        'instruction': instruction,
        'workspacePath': workspacePath,
        'sessionId': ?sessionId,
        'status': status.name,
        'step': step,
        'totalSteps': totalSteps,
        'checkpointJson': ?checkpointJson,
        'resumeFromStep': ?resumeFromStep,
        'resumeLastTool': ?resumeLastTool,
        'userConfirmedResume': userConfirmedResume ? true : null,
        'completedSteps': completedSteps.map((s) => s.toJson()).toList(),
        'result': ?result,
        'error': ?error,
        'updatedAtMs': updatedAtMs,
      };

  /// 从原始 JSON 对象反序列化 [BackgroundTask]，缺少必填字段时返回 null。
  static BackgroundTask? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String?)?.trim() ?? '';
    final instruction = (raw['instruction'] as String?)?.trim() ?? '';
    if (id.isEmpty || instruction.isEmpty) return null;
    final statusName = (raw['status'] as String?) ?? 'running';
    return BackgroundTask(
      id: id,
      instruction: instruction,
      workspacePath: (raw['workspacePath'] as String?) ?? '',
      sessionId: (raw['sessionId'] as String?)?.trim().isEmpty ?? true
          ? null
          : raw['sessionId'] as String,
      status: BackgroundTaskStatus.values
              .where((s) => s.name == statusName)
              .firstOrNull ??
          BackgroundTaskStatus.running,
      step: (raw['step'] as num?)?.toInt() ?? 0,
      totalSteps: (raw['totalSteps'] as num?)?.toInt() ?? 0,
      checkpointJson: raw['checkpointJson'] as String?,
      resumeFromStep: (raw['resumeFromStep'] as num?)?.toInt(),
      resumeLastTool: (raw['resumeLastTool'] as String?)?.trim(),
      userConfirmedResume: raw['userConfirmedResume'] == true,
      completedSteps: (raw['completedSteps'] is List)
          ? (raw['completedSteps'] as List)
              .map(CompletedStep.fromJson)
              .whereType<CompletedStep>()
              .toList()
          : const <CompletedStep>[],
      result: raw['result'] as String?,
      error: raw['error'] as String?,
      updatedAtMs: (raw['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 后台任务的一次执行结果（**如实**：失败要有原因）。
class BackgroundTaskOutcome {
  const BackgroundTaskOutcome({
    required this.ok,
    this.result,
    this.error,
    this.cancelled = false,
    this.needsReview = false,
    this.sessionId,
  });

  final bool ok;
  final String? result;

  /// 后台执行实际使用的会话 id（null = 首条消息自动建会话时没拿到）
  final String? sessionId;
  final String? error;
  final bool cancelled;

  /// 是否需要用户确认后才能继续（副作用未知）——**不是失败**。
  ///
  /// 2026-12-03 真机发现：包装层把这种结果当 `failed` 发事件，把 store 里的
  /// `needs_review` 覆盖成失败，任务中心因此没有「继续」入口。
  final bool needsReview;
}

/// 任务事件（后台 Engine → Kotlin → UI 的最小载荷）。
class BackgroundTaskEvent {
  const BackgroundTaskEvent({
    required this.taskId,
    required this.kind,
    this.step,
    this.message,
    this.data,
    this.atMs = 0,
  });

  /// `started` / `step` / `paused` / `resumed` / `finished` / `failed` /
  /// `needs_review` / `network_wait` / **`agent_event`**。
  ///
  /// `agent_event` = 把后台 Engine 里**真正的执行事件**（逐轮输出、工具卡片）
  /// 透传给 UI —— 否则后台跑的任务在界面上只有一行"正在生成…（第 N 轮）"，
  /// 看不到每轮内容（2026-12-03 用户报的回归）。
  final String kind;
  final String taskId;
  final int? step;
  final String? message;

  /// `agent_event` 的载荷（已压成可过 MethodChannel 的 map）。
  final Map<String, Object?>? data;
  final int atMs;

  /// 序列化为可通过 MethodChannel 传输的 JSON 映射。
  Map<String, Object?> toJson() => {
        'taskId': taskId,
        'kind': kind,
        'step': ?step,
        'message': ?message,
        'data': ?data,
        'atMs': atMs,
      };
}

/// **Agent 运行时**：后台 Engine 与服务只认这个接口。
///
/// 实现方（现有执行器）不需要重写规划器 —— 见 [ExecutorAgentRuntime]。
abstract class AgentRuntime {
  /// 启动一个任务（任务已持久化，这里负责真正执行）。
  Future<BackgroundTaskOutcome> startTask(BackgroundTask task);

  /// 暂停当前任务（在安全点停下，状态持久化）。
  Future<void> pauseTask();

  /// 恢复最近暂停/中断的任务。
  Future<void> resumeTask();

  /// 取消当前任务。
  Future<void> cancelTask();

  /// 进程重建后：把持久化里"还该跑"的任务重新拉起。
  Future<void> restorePendingTasks();

  /// 释放资源（Engine 销毁前调用）。
  Future<void> dispose();
}

/// 事件通道抽象 —— 让 Runtime 不直接依赖 MethodChannel（可单测）。
typedef BackgroundEventSink = void Function(BackgroundTaskEvent event);

/// 把**现有执行器**适配成 [AgentRuntime]。
///
/// 设计要点（避免重写）：真正的执行仍由调用方注入的 [runTask] 完成
/// （生产环境里它就是 `LocalAgentExecutor.run(...)` + 会话落盘），
/// 本类只负责**生命周期语义**：
/// · 同一时刻只允许一个任务（后台 Engine 是单任务模型）；
/// · 暂停/取消用 Completer 协调，不会假装成功；
/// · 每个阶段都发事件（Kotlin 侧据此更新通知与数据库）。
class ExecutorAgentRuntime implements AgentRuntime {
  ExecutorAgentRuntime({
    required this._runTask,
    required this._cancelRunning,
    required this._pauseRunning,
    required this._resumeRunning,
    this._onEvent,
    int Function()? now,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final Future<BackgroundTaskOutcome> Function(BackgroundTask task) _runTask;
  final Future<void> Function() _cancelRunning;
  final Future<void> Function() Function() _pauseRunning;
  final Future<void> Function() Function() _resumeRunning;
  final BackgroundEventSink? _onEvent;
  final int Function() _now;

  BackgroundTask? _current;
  Future<BackgroundTaskOutcome>? _inFlight;

  /// 当前任务（null = 空闲）。
  BackgroundTask? get current => _current;

  /// 当前是否有任务正在执行中。
  bool get busy => _inFlight != null;

  /// 构造并向事件接收端发送一条当前任务的生命周期事件。
  void _emit(String kind, {int? step, String? message}) {
    final id = _current?.id ?? '';
    if (id.isEmpty) return;
    _onEvent?.call(BackgroundTaskEvent(
      taskId: id,
      kind: kind,
      step: step ?? _current?.step,
      message: message,
      atMs: _now(),
    ));
  }

  /// 启动并执行给定后台任务，同时发出相应生命周期事件。
  @override
  Future<BackgroundTaskOutcome> startTask(BackgroundTask task) {
    if (_inFlight != null) {
      return Future.value(const BackgroundTaskOutcome(
        ok: false,
        error: '后台已经在跑另一个任务（单任务模型）',
      ));
    }
    _current = task;
    _emit('started');
    final future = _runTask(task).then((outcome) {
      _emit(outcome.cancelled
          ? 'paused'
          : outcome.ok
              ? 'finished'
              : outcome.needsReview
                  ? 'needs_review'
                  : 'failed',
          message: outcome.error ?? outcome.result);
      return outcome;
    }).whenComplete(() {
      _inFlight = null;
    });
    _inFlight = future;
    return future;
  }

  /// 请求暂停当前运行中的任务并发送暂停事件。
  @override
  Future<void> pauseTask() async {
    if (_inFlight == null) return;
    await _pauseRunning()();
    _emit('paused');
  }

  /// 请求恢复当前任务并发送恢复事件。
  @override
  Future<void> resumeTask() async {
    if (_inFlight == null) return;
    await _resumeRunning()();
    _emit('resumed');
  }

  /// 请求取消当前运行中的任务并发送取消事件。
  @override
  Future<void> cancelTask() async {
    if (_inFlight == null) return;
    await _cancelRunning();
    _emit('cancelled');
  }

  /// 若当前持有已恢复的任务，发送已恢复事件通知宿主。
  @override
  Future<void> restorePendingTasks() async {
    // 恢复由调用方（后台入口）从持久化读任务后逐个 startTask；
    // 这里只发一个"恢复已完成"的事实，避免 UI 以为还在等。
    final t = _current;
    if (t != null) _emit('restored');
  }

  /// 取消当前任务并清空任务引用以释放资源。
  @override
  Future<void> dispose() async {
    await cancelTask();
    _current = null;
  }
}
