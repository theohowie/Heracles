// **后台任务客户端（UI 侧）**（2026-12-02，双 Engine 架构的 UI 接口）。
//
// ## 它解决什么
//
// 任务在**后台 Engine**里执行；UI Engine 既看不到它的内存，也收不到它的通道。
// 所以 UI 只有两个信息来源：
//   1. `heracles/command` 的 `agentBg.*` —— 发命令 / 拉快照（请求-响应）；
//   2. `heracles/agent_bg_events` EventChannel —— 实时进度（可能丢，见下）。
//
// ## 关于"事件会丢"
//
// 事件是**增强**：没有订阅者时原生侧直接丢弃。权威状态在
// `AgentTaskStore`（持久化），所以 [status] 拿到的一定是真相；
// 事件只用来让界面"跑动中"的展示更及时。**不许拿事件当唯一依据**。
//
// ## 为什么 UI 不直接驱动执行器
//
// `LocalAgentExecutor` 在后台 Isolate 里跑（`agent_background_entry.dart`）。
// UI 只负责：发任务、看进度、拉结果（结果最终也落在会话 JSONL 里）。
library;

import 'dart:async';

import 'package:flutter/services.dart';

import 'agent_bridge.dart';

import '../background/agent_runtime.dart';

/// UI 侧的后台任务客户端。
///
/// [channel] 可注入（widget 测试用假通道）；事件流来自
/// `AgentBridge.backgroundTaskEvents`（Kotlin 方法通道推送，非 EventChannel）。
class AgentBackgroundClient {
  AgentBackgroundClient({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('heracles/command');

  final MethodChannel _channel;

  Stream<BackgroundTaskEvent>? _eventStream;

  /// 实时任务事件（可能缺帧；以 [status] 为准）。
  ///
  /// 数据来源是 `AgentBridge.backgroundTaskEvents`（Kotlin 方法通道推送）。
  /// 为什么不用 EventChannel：真机实测 EventChannel 在页面/订阅重建时不可靠
  /// （native 投递成功、Dart 收不到）；方法通道推送是已验证路径。
  Stream<BackgroundTaskEvent> get events => _eventStream ??=
      AgentBridge.backgroundTaskEvents
          .map(parseTaskEvent)
          .where((e) => e != null)
          .cast<BackgroundTaskEvent>();

  /// 服务/引擎状态 + 持久化任务快照。
  Future<BackgroundRunStatus?> status() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('agentBg.status');
    if (raw == null) return null;
    return BackgroundRunStatus(
      serviceRunning: raw['serviceRunning'] == true,
      engineReady: raw['engineReady'] == true,
      tasks: (raw['tasks'] as List?)
              ?.whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList() ??
          const [],
    );
  }

  /// 把任务交给后台 Engine（含"先起服务/等引擎就绪"）。
  Future<BackgroundTaskOutcome> startTask(BackgroundTask task) async {
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'agentBg.startTask',
      {'task': task.toJson()},
    );
    if (raw == null) {
      return const BackgroundTaskOutcome(ok: false, error: '后台执行没有返回结果');
    }
    return BackgroundTaskOutcome(
      ok: raw['ok'] == true,
      result: raw['result'] as String?,
      error: raw['error'] as String?,
      cancelled: raw['cancelled'] == true,
      sessionId: raw['sessionId'] as String?,
    );
  }

  /// 通知后台服务暂停当前正在执行的任务。
  Future<void> pause() => _channel.invokeMethod<void>('agentBg.pause');

  /// 通知后台服务恢复已暂停的任务执行。
  Future<void> resume() => _channel.invokeMethod<void>('agentBg.resume');

  /// 通知后台服务取消当前正在执行的任务。
  Future<void> cancel() => _channel.invokeMethod<void>('agentBg.cancel');

  /// **用户确认后继续**某个待确认任务（2026-12-03）。
  ///
  /// 会带 `resumeFromStep/resumeLastTool` 让模型先核对再继续，但**绕过副作用门**
  /// —— 因为用户已经在任务中心确认过。返回 false = 没交出去，如实失败。
  Future<bool> resumeTaskById(String id) async {
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'agentBg.resumeTask',
      {'id': id},
    );
    return raw?['ok'] == true;
  }

  /// 立即跑一次"恢复补偿检查"（排障/验证用；生产由 AlarmManager 触发）。
  Future<bool> watchdogCheck() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('agentBg.watchdogCheck');
    return raw?['notified'] == true;
  }
}

/// `agentBg.status` 的解析结果。
class BackgroundRunStatus {
  const BackgroundRunStatus({
    required this.serviceRunning,
    required this.engineReady,
    required this.tasks,
  });

  final bool serviceRunning;
  final bool engineReady;

  /// 持久化任务快照（含 `status`/`step`/`message`/`result`/`error`）。
  final List<Map<String, dynamic>> tasks;

  /// 最近更新的一条任务（没有则 null）。
  Map<String, dynamic>? get lastTask {
    if (tasks.isEmpty) return null;
    final sorted = [...tasks]
      ..sort((a, b) => ((b['updatedAt'] as num?) ?? 0)
          .compareTo((a['updatedAt'] as num?) ?? 0));
    return sorted.first;
  }
}

/// Kotlin 事件 → 领域对象（**纯函数**，可单测；不认识/缺字段 ⇒ null）。
BackgroundTaskEvent? parseTaskEvent(Object? raw) {
  if (raw is! Map) return null;
  final taskId = (raw['taskId'] as String?)?.trim() ?? '';
  final kind = (raw['kind'] as String?)?.trim() ?? '';
  if (taskId.isEmpty || kind.isEmpty) return null;
  return BackgroundTaskEvent(
    taskId: taskId,
    kind: kind,
    step: (raw['step'] as num?)?.toInt(),
    message: raw['message'] as String?,
    data: raw['data'] is Map
        ? Map<String, Object?>.from(raw['data'] as Map)
        : null,
    atMs: (raw['atMs'] as num?)?.toInt() ?? 0,
  );
}

/// 进度文案（**如实**：不知道就说不知道，不编步骤）。
///
/// 返回 null = 这个事件不该占据界面（终态由调用方清掉进度条）。
String? backgroundTaskProgressText(BackgroundTaskEvent e) {
  final tool = (e.message ?? '').trim();
  switch (e.kind) {
    case 'started':
      return '后台执行中…';
    case 'step':
      return tool.isEmpty ? '执行第 ${e.step ?? '?'} 步' : '正在：$tool';
    case 'network_wait':
      return tool.isEmpty ? '网络中断，等待重试…' : tool;
    case 'network_retry':
      return '正在重试…';
    case 'paused':
      return '已暂停';
    default:
      return null;
  }
}

/// 把一次 UI 运行的意图组装成后台任务（生产用；`step` 等字段留空）。
///
/// 单独抽出来是为了单测"UI 发的字段与后台读的字段逐字一致" ——
/// 两个 Isolate 之间只有 JSON，拼错字段名的错误在运行时才炸，代价很高。
BackgroundTask buildUiBackgroundTask({
  required String taskId,
  required String instruction,
  required String workspacePath,
  String? sessionId,
}) {
  return BackgroundTask(
    id: taskId,
    instruction: instruction,
    workspacePath: workspacePath,
    sessionId: sessionId,
  );
}

/// 会话里"这条消息是后台任务结果"的标记（UI 用来决定是否刷新消息）。
const String kBackgroundTaskDoneEvent = 'finished';

/// 判断事件是否终态（finished/failed/cancelled）。
bool isTerminalTaskEvent(String kind) =>
    kind == 'finished' || kind == 'failed' || kind == 'cancelled';
