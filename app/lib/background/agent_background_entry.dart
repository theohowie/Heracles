// **后台 Engine 的 Dart 入口**（2026-12-02，双 Engine 架构 Phase 2）。
//
// ## 它在整个架构里的位置
//
// ```
// FlutterEngine #1（UI）        FlutterEngine #2（本文件，后台执行）
//        │                                 │
//        └──── Kotlin Foreground Service（生命周期 + 通知）────┘
// ```
//
// 关键约束（用户带来的方案里明确点名的）：
// · 后台 Agent **不能复用 UI 的 `main()` 入口** —— 否则会再跑一遍 runApp、
//   建第二套 UI 绑定，既浪费也不可控；
// · 两个 Engine 各有独立 Dart Isolate，**不能共享普通 Dart 对象**，
//   只能走 MethodChannel；
// · 本入口**不能主动返回**（返回后 Engine 可能被回收）——
//   `BackgroundAgentService` 自己持有任务循环的生命周期。
//
// ## 通道（与 Kotlin `AgentBackgroundWorld` 对齐）
//
// | 方向 | 方法 | 说明 |
// |---|---|---|
// | Kotlin → Dart | `ping` | 探活（返回 engine/pid，排障用） |
// | Kotlin → Dart | `startTask` | 参数：BackgroundTask.toJson() |
// | Kotlin → Dart | `pauseTask` / `resumeTask` / `cancelTask` | 生命周期 |
// | Kotlin → Dart | `restoreTasks` | 进程重建后恢复 |
// | Dart → Kotlin | `backgroundEngineReady` | 入口就绪（Kotlin 收到后才发任务） |
// | Dart → Kotlin | `taskEvent` | 任务事件（Kotlin 转通知/数据库/UI） |
//
// ⚠️ 本文件**不 import 任何 UI（screens/widgets/theme）**：后台 Isolate 里
// 没有窗口，误用 UI 会在 release 下直接崩。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'agent_runtime.dart';
import '../models/settings.dart';
import '../services/agent_bridge.dart';
import '../services/local_agent.dart';
import '../services/perf_baseline_telemetry.dart';
import '../services/sub_agent_controller.dart';
import '../services/session_store.dart';
import '../services/settings_controller.dart';

/// 后台执行通道（Kotlin 侧同名）。
const MethodChannel kAgentRuntimeChannel = MethodChannel('heracles/agent_runtime');

/// 后台执行器工厂：生产环境注入"真跑一次"（现有执行器），测试可替换。
///
/// 之所以留成可替换字段而不是直接 new：本文件在**后台 Isolate** 里跑，
/// 而现有执行器依赖宿主通道/设置/会话目录 —— 单测（vm 测试）里这些都不存在，
/// 硬 new 会让这个入口无法被测试覆盖。
typedef TaskRunnerFactory = AgentRuntime Function(BackgroundEventSink sink);

TaskRunnerFactory? _runnerFactory;

/// 仅供测试/宿主注入（生产由 `installBackgroundTaskRunner` 设置一次）。
void installBackgroundTaskRunner(TaskRunnerFactory factory) {
  _runnerFactory = factory;
}

AgentRuntime? _runtime;
bool _readySent = false;

/// 当前运行时（排障/测试用；null = 尚未初始化）。
AgentRuntime? get backgroundRuntime => _runtime;

/// **后台 Engine 的入口实现**（真正被调用的函数体）。
///
/// ⚠️ 注意：AOT 的 `@pragma('vm:entry-point')` 入口**必须定义在根库
/// （`lib/main.dart`）里** —— 定义在别的库再 import 进来，release 下会报
/// `Could not resolve main entrypoint function`（真机复现过）。
/// 所以 `main.dart` 里有一个同名薄壳，转调本函数。
void runAgentBackgroundMain() {
  // ★ 第二 Engine 的**插件注册**必须先做这一步（Flutter 官方要求）：
  //   没有它，`GeneratedPluginRegistrant` 在 native 侧注册的通道不会连到
  //   本 Isolate 的 Dart 侧，`WidgetsFlutterBinding.ensureInitialized()`
  //   会一直等 ⇒ 表现为"引擎建出来了，但入口永远不就绪"（真机复现过）。
  if (kDebugMode) {
    debugPrint('HERC-BGENGINE dart 入口开始执行');
  }
  DartPluginRegistrant.ensureInitialized();
  // 后台 Isolate 也要初始化 binding —— 通道/插件都依赖它。
  WidgetsFlutterBinding.ensureInitialized();
  _bindChannel();
  if (kDebugMode) {
    debugPrint('HERC-BGENGINE dart 通道已绑定');
  }
  // 注意：这里**不 await** 任何长任务。入口返回后 Engine 仍然存活
  // （由 Kotlin Service 持有），通道回调继续工作。
  unawaited(_announceReady());
}

/// 绑定后台执行通道的方法处理器，响应宿主下发的任务控制指令。
void _bindChannel() {
  kAgentRuntimeChannel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'subAgent.command':
        return SubAgentHost.command(Map<String,dynamic>.from(call.arguments as Map));
      case 'ping':
        return <String, Object?>{
          'ok': true,
          'engine': 'background',
          'ready': _readySent,
          'runtime': _runtime?.runtimeType.toString(),
        };

      case 'startTask':
        final raw = call.arguments;
        final task = BackgroundTask.fromJson(
            raw is Map ? Map<String, Object?>.from(raw) : null);
        if (task == null) {
          return <String, Object?>{
            'ok': false,
            'error': '任务载荷不合法（缺 id/instruction）',
          };
        }
        final runtime = await _ensureRuntime();
        final outcome = await runtime.startTask(task);
        return <String, Object?>{
          'ok': outcome.ok,
          'result': ?outcome.result,
          'error': ?outcome.error,
          'cancelled': outcome.cancelled,
          // UI 需要知道这次用了哪个会话（首条消息自动建会话时尤其重要）
          'sessionId': ?outcome.sessionId,
        };

      case 'pauseTask':
        await (_runtime)?.pauseTask();
        return <String, Object?>{'ok': true};

      case 'resumeTask':
        await (_runtime)?.resumeTask();
        return <String, Object?>{'ok': true};

      case 'cancelTask':
        await (_runtime)?.cancelTask();
        return <String, Object?>{'ok': true};

      case 'restoreTasks':
        await (_runtime)?.restorePendingTasks();
        return <String, Object?>{'ok': true};

      default:
        throw PlatformException(
          code: 'NOT_IMPLEMENTED',
          message: '后台 Engine 不认识的方法：${call.method}',
        );
    }
  });
}

/// 获取或懒初始化后台 [AgentRuntime] 实例。
Future<AgentRuntime> _ensureRuntime() async {
  final existing = _runtime;
  if (existing != null) return existing;
  final factory = _runnerFactory ?? _defaultRunnerFactory;
  final runtime = factory(_forwardEvent);
  _runtime = runtime;
  return runtime;
}

/// 将后台任务事件转发至宿主通道，发送失败时静默忽略。
void _forwardEvent(BackgroundTaskEvent event) {
  // 失败不能抛：事件发不出去不该把任务本身搞崩。
  unawaited(kAgentRuntimeChannel
      .invokeMethod<void>('taskEvent', event.toJson())
      .catchError((Object _) {}));
}

/// 通知宿主后台 Engine 已就绪并附带诊断信息。
Future<void> _announceReady() async {
  _readySent = true;
  try {
    await kAgentRuntimeChannel.invokeMethod<void>('backgroundEngineReady', {
      'engine': 'background',
      'pid': pidForDiagnostics(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  } catch (_) {
    // Kotlin 侧还没准备好 handler 时忽略 —— ping 仍能证明入口活着。
  }
}

/// 排障用：不依赖 `dart:io`（后台 Isolate 里没必要引入平台依赖）。
int pidForDiagnostics() => 0;

/// 生产默认执行器：**Phase 2 的下一棒**。
///
/// 现在这里只做"如实失败"——现有执行循环仍由 UI Engine 驱动（见
/// `LocalAgentExecutor`），把它搬进后台 Engine 需要把设备通道（`heracles/device`
/// 等）注册到第二引擎（它们目前只在 MainActivity 的引擎里注册）。
///
/// 在那一棒完成之前，**绝不假装跑成功**：这个运行时把所有任务如实标为失败，
/// 并说明原因，这样 Kotlin 侧/用户看到的是"后台执行尚未接入"，
/// 而不是一个静默失败的假成功。
/// 后台单次任务的取消令牌：既能立即中断正在跑的 [LocalRunHandle]，
/// 也能立刻打断 `network_wait` 的 15s / 45s 退避等待。
class BackgroundCancelToken {
  bool _cancelled = false;
  final Completer<void> _signal = Completer<void>();
  LocalRunHandle? activeHandle;

  /// 任务是否已被请求取消。
  bool get isCancelled => _cancelled;

  /// 当取消触发时完成的 Future，用于中断退避等待。
  Future<void> get onCancelled => _signal.future;

  /// 标记取消状态并尝试中断当前活跃的 [LocalRunHandle]。
  Future<void> cancel() async {
    _cancelled = true;
    if (!_signal.isCompleted) _signal.complete();
    final h = activeHandle;
    if (h != null) {
      try {
        await h.cancel();
      } catch (_) {}
    }
  }
}

/// 构造生产环境默认的后台 [AgentRuntime] 执行器。
AgentRuntime _defaultRunnerFactory(BackgroundEventSink sink) {
  BackgroundCancelToken? activeToken;
  return ExecutorAgentRuntime(
    runTask: (task) async {
      final token = BackgroundCancelToken();
      activeToken = token;
      try {
        return await runTaskInBackground(task, sink, cancelToken: token);
      } finally {
        if (identical(activeToken, token)) activeToken = null;
      }
    },
    cancelRunning: () async {
      await activeToken?.cancel();
    },
    pauseRunning: () => () async {},
    resumeRunning: () => () async {},
    onEvent: sink,
  );
}

/// **恢复执行的说明**（2026-12-02）。
///
/// 方案 §五的硬要求：「不要把所有 RUNNING 任务一律重新执行 —— 必须先核对
/// 当前步骤是否已经产生实际效果」。恢复时我们拿不到"工具是否已生效"的
/// 结构化证据（工具执行与落盘之间仍有窗口），所以**不假装知道**，
/// 而是把中断点如实交给模型，要求它先核对再继续：
/// · 已完成的效果不重复做（幂等/核对）；
/// · 无法核对时停下来问用户，而不是硬跑第二遍。
///
/// 返回 null = 不是恢复执行（正常首跑不加任何东西，前缀缓存不受影响）。
String? buildResumeNote({
  int? step,
  String? lastTool,
  List<CompletedStep> completedSteps = const <CompletedStep>[],
}) {
  final s = step ?? 0;
  final tool = (lastTool ?? '').trim();
  // 没有恢复信息就什么都不加（首跑不加，前缀缓存不受影响）
  if (s <= 0 && tool.isEmpty && completedSteps.isEmpty) return null;
  final where = s > 0 ? '第 $s 步' : '中断前';
  final what = tool.isEmpty
      ? ''
      : '（最后一个工具：$tool${_executionIdOf(completedSteps, tool)}）';
  // 已执行步骤里若有副作用工具，点名让模型去核对 —— 这比"只盯最后一个"安全。
  final sideEffects = completedSteps
      .where((e) => isSideEffectfulTool(e.tool))
      .map((e) => e.executionId.isEmpty
          ? '${e.step}.${e.tool}'
          : '${e.step}.${e.tool}(${e.executionId})')
      .toSet()
      .take(8)
      .join('、');
  final audit = sideEffects.isEmpty
      ? ''
      : '\n已经执行过、可能有副作用：$sideEffects。';
  return '【恢复执行】这个任务上次在$where$what被系统中断，不是重新开始。\n'
      '继续之前先核对上次已经产生的效果：已完成的步骤不要重复执行；'
      '有副作用的操作（发消息、提交表单、删除文件等）必须先确认是否已经生效；'
      '无法确认时停下来问用户，不要硬跑第二遍。核对完成后继续完成剩余工作。$audit';
}

/// 取某个工具在账本里的幂等键（没有则空串）。
String _executionIdOf(List<CompletedStep> steps, String tool) {
  for (var i = steps.length - 1; i >= 0; i--) {
    if (steps[i].tool == tool && steps[i].executionId.isNotEmpty) {
      return '，执行号 ${steps[i].executionId}';
    }
  }
  return '';
}

///
/// 这里**复用**现有执行器（`LocalAgentExecutor`），不重写规划器/工具/循环：
/// · 设置从宿主读（`SettingsController.load()`，插件已在后台 Engine 注册）；
/// · 会话按任务给的工作区 + 会话 id 落盘（append-only JSONL，检查点也在里面）；
/// · 审批门禁 **null**：后台没有界面可弹，需要审批的操作用户回来再处理
///   （与"锁屏时 Accessibility 操作暂停"同一原则，不硬来）。
/// **网络类失败**是否可以自动重试（2026-12-02，方案 §四.3）。
///
/// 真机实测过：长请求被网关/代理掐断（`连接被对端提前中断`），任务直接废掉。
/// 方案要求：网络不可用 ⇒ 进入 `WAITING_FOR_NETWORK`，恢复后重试 ——
/// 而不是当成"任务失败"结束。
///
/// ⚠️ 只认**连接层**错误：401/400 这类配置错误重试一万次也没用，
/// 必须原样失败给用户看（不许假成功）。
bool backgroundErrorIsRetryable(String? error) {
  final e = (error ?? '').toLowerCase();
  if (e.isEmpty) return false;
  const markers = <String>[
    '连接被对端提前中断',
    '连接被',
    '网络',
    'network',
    'connection',
    'socket',
    '握手',
    'ssl',
    'tls',
    'econnreset',
    'timeout',
    '超时',
    'timed out',
    'temporarily unavailable',
    '服务暂时不可用',
  ];
  return markers.any(e.contains);
}

/// 第 [attempt] 次重试前的等待（0 起）：5s 后重试 1 次。null = 不再重试。
///
/// 内核 `OpenAIClient` 自身已经做过退避重试与非流式降级，这里只再补 1 次短等待，
/// 避免单次网络/网关故障把用户卡死 60+ 秒。
Duration? backgroundRetryDelay(int attempt) {
  if (attempt == 0) return const Duration(seconds: 5);
  return null;
}

/// **有副作用的工具**（2026-12-02，方案 §5.3「无法核验时要求用户确认」）。
///
/// 恢复执行时我们**无法确定**上一次工具调用是否已经生效：
/// 工具执行成功、还没来得及落盘进程就没了 —— 这是方案明确点名的窗口。
/// 对这种工具，自动重跑可能造成真实副作用（重复发消息/重复提交/重复删除），
/// 所以在**不知道结果**的情况下不自动恢复，改为停下来让用户确认。
///
/// 只读工具（read_file / list / search / health 等）重跑没有副作用，可以自动恢复。
const Set<String> kSideEffectfulTools = {
  'write_file',
  'edit_file',
  'append_file',
  'delete_file',
  'move_file',
  'copy_file',
  'run_python',
  // 2026-12-03: real tool name is run_shell_command (backend/lib/src/tools/shell_tools.dart).
  // Before this line the set only had exec/run_command aliases, so a crash-recovery
  // re-ran shell commands as if they were read-only (found by device needs_review test).
  'run_shell_command',
  'exec',
  'run_command',
  'send_message',
  'phone.tap',
  'phone.swipe',
  'phone.type',
  'phone.open_app',
  'phone.launch',
  'memory.save',
  'memory.delete',
};

/// 这个工具名是否可能产生**不可回滚**的效果。
///
/// 大小写/前缀宽容（模型可能写 `phone.click` / `Shell` 这类变体）。
bool isSideEffectfulTool(String? tool) {
  final t = (tool ?? '').trim().toLowerCase();
  if (t.isEmpty) return false;
  if (kSideEffectfulTools.contains(t)) return true;
  return kSideEffectfulTools.any((k) => t == k || t.startsWith('$k.') || t.startsWith('${k}_'));
}

/// 恢复执行的**安全门**：返回 null = 可以自动恢复；返回字符串 = 必须停下等确认。
///
/// 规则：
/// · 上次最后一步是**只读**工具 ⇒ 自动恢复（重跑无副作用）；
/// · 上次最后一步是**副作用**工具、且我们不知道其结果 ⇒ 停下、如实说明；
/// · 没有任何恢复信息（正常首跑）⇒ 放行。
String? resumeNeedsUserReview({
  int? step,
  String? lastTool,
  List<CompletedStep> completedSteps = const <CompletedStep>[],
}) {
  final hasResumeInfo = (step ?? 0) > 0 ||
      (lastTool ?? '').trim().isNotEmpty ||
      completedSteps.isNotEmpty;
  if (!hasResumeInfo) return null;
  // 账本里最后一条副作用步骤才是"结果未知"的窗口；比只看 lastTool 稳
  // （事件丢帧时 lastTool 可能为空）。
  var tool = (lastTool ?? '').trim();
  var s = step ?? 0;
  if (!isSideEffectfulTool(tool)) {
    for (var i = completedSteps.length - 1; i >= 0; i--) {
      if (isSideEffectfulTool(completedSteps[i].tool)) {
        tool = completedSteps[i].tool;
        s = completedSteps[i].step;
        break;
      }
    }
  }
  if (!isSideEffectfulTool(tool)) return null;
  final where = s > 0 ? '第 $s 步' : '中断前';
  return '上次在$where执行了有副作用的操作（$tool），无法确认它是否已经生效。'
      '为避免重复执行，已停下等你确认；确认后可以从这里继续。';
}
/// 把后台 Engine 里的 [AgentEvent] 压成"UI 能直接渲染"的最小载荷。
///
/// ## 为什么需要它（2026-12-03 用户报的回归）
///
/// 后台执行时 UI 不跑执行器，只靠事件总线拿进度。原先这里**只转发
/// `tool_started`** ⇒ 界面只剩一行「正在生成…（第 N 轮）」，
/// **每一轮的内容输出和工具卡片全丢**。那不是"降级显示"，是功能缺失。
///
/// 这里只挑 `chat_screen._onEvent` 真正会读的字段；其余（token 明细、
/// 待办计划、变更报告…）仍在会话 JSONL 里，由 run 结束后重放，
/// 不重复搬运、也不假装 UI 收到了它没有的东西。
Map<String, Object?>? encodeUiAgentEvent(AgentEvent e) {
  switch (e.type) {
    case AgentEvent.kTurnStarted:
      return <String, Object?>{'type': e.type, 'index': ?e.index};
    // ★ 2026-12-03（用户要求「不要正在生成（第 N 轮），要工具调用和思考，
    //   把每一轮做的事全部展示出来」）：把**逐轮步骤/思考/正文**也透传给 UI。
    //   不转发这些，后台跑的任务在界面上就只剩一句占位 + 工具卡片，
    //   每轮的思考与正文都看不到（只有结束后重放才补出来）。
    case AgentEvent.kStepStarted:
      return <String, Object?>{
        'type': e.type,
        'stepId': ?e.stepId,
        'title': ?e.title,
        'index': ?e.index,
        'runId': ?e.runId,
        'seq': ?e.seq,
      };
    case AgentEvent.kReasoningDelta:
    case AgentEvent.kStepDelta:
      final delta = e.delta ?? '';
      if (delta.isEmpty) return null;
      return <String, Object?>{
        'type': e.type,
        'stepId': ?e.stepId,
        'delta': delta,
        'index': ?e.index,
        'runId': ?e.runId,
        'seq': ?e.seq,
      };
    case AgentEvent.kStepEnded:
      return <String, Object?>{
        'type': e.type,
        'stepId': ?e.stepId,
        'status': ?e.status,
        'durationMs': ?e.durationMs,
        'summary': ?e.summary,
        'index': ?e.index,
        'runId': ?e.runId,
        'seq': ?e.seq,
      };
    case AgentEvent.kModelOutput:
      final raw = e.raw ?? '';
      if (raw.isEmpty) return null;
      return <String, Object?>{'type': e.type, 'index': ?e.index, 'raw': raw};
    case AgentEvent.kToolStarted:
      final tool = (e.tool ?? '').trim();
      if (tool.isEmpty) return null;
      return <String, Object?>{
        'type': e.type,
        'index': ?e.index,
        'tool': tool,
        'args': ?_safeArgs(e.args),
        'surface': ?e.surface,
        'exitCode': ?e.exitCode,
        'command': ?e.command,
      };
    case AgentEvent.kToolFinished:
      final tool = (e.tool ?? '').trim();
      if (tool.isEmpty) return null;
      return <String, Object?>{
        'type': e.type,
        'index': ?e.index,
        'tool': tool,
        'args': ?_safeArgs(e.args),
        'result': ?e.result,
        'ok': e.ok,
        'surface': ?e.surface,
        'exitCode': ?e.exitCode,
        'command': ?e.command,
      };
    case AgentEvent.kSubAgentStarted:
    case AgentEvent.kSubAgentProgress:
    case AgentEvent.kSubAgentFinished:
      final subId = (e.subagentId ?? '').trim();
      if (subId.isEmpty) return null;
      return <String, Object?>{
        'type': e.type,
        'subagentId': subId,
        'subagentRole': ?e.subagentRole,
        'subagentTitle': ?e.subagentTitle,
        'subagentModel': ?e.subagentModel,
        'subagentToolCalls': ?e.subagentToolCalls,
        'status': ?e.status,
        'tool': ?e.tool,
        'args': ?_safeArgs(e.args),
        'result': ?e.result,
        'message': ?e.message,
        'summary': ?e.summary,
        'raw': ?e.raw,
        'durationMs': ?e.durationMs,
        'ok': ?e.ok,
      };
    default:
      // 其余事件不进这条透传通道：它们要么已在会话里，要么 UI 不渲染。
      return null;
  }
}

/// 工具参数过一遍 JSON —— 保证只带**可过通道**的值（不会因奇怪类型炸掉）。
Map<String, Object?>? _safeArgs(Map<String, dynamic>? args) {
  if (args == null || args.isEmpty) return null;
  try {
    final decoded = jsonDecode(jsonEncode(args));
    return decoded is Map ? Map<String, Object?>.from(decoded) : null;
  } catch (_) {
    return null;
  }
}

///
/// 这里**复用**现有执行器（`LocalAgentExecutor`），不重写规划器/工具/循环：
/// · 设置从宿主读（`SettingsController.load()`，插件已在后台 Engine 注册）；
/// · 会话按任务给的工作区 + 会话 id 落盘（append-only JSONL，检查点也在里面）；
/// · 审批门禁 **null**：后台没有界面可弹，需要审批的操作用户回来再处理
///   （与"锁屏时 Accessibility 操作暂停"同一原则，不硬来）。
/// · 网络类失败 ⇒ 发 `network_wait` 事件（Kotlin 记 waiting_for_network）后
///   带退避重试；重试带**恢复说明**（先核对再继续），不盲跑。
Future<BackgroundTaskOutcome> runTaskInBackground(
  BackgroundTask task,
  BackgroundEventSink sink, {
  BackgroundCancelToken? cancelToken,
}) async {
  // ★ 2026-12-02（方案 §5.3）：副作用工具 + 未知结果 ⇒ **不自动恢复**，
  //   发 needs_review 事件让 Kotlin 记状态并提醒用户，而不是硬跑第二遍。
  final review = task.userConfirmedResume
      ? null // 用户在任务中心确认过 ⇒ 不再拦（模型仍会先核对再继续）
      : resumeNeedsUserReview(
          step: task.resumeFromStep,
          lastTool: task.resumeLastTool,
          completedSteps: task.completedSteps,
        );
  if (review != null) {
    if (kDebugMode) {
      debugPrint('HERC-BGENGINE 拒绝自动恢复（副作用未知）：${task.id} ${task.resumeLastTool}');
    }
    sink(BackgroundTaskEvent(
      taskId: task.id,
      kind: 'needs_review',
      step: task.resumeFromStep,
      message: review,
      atMs: DateTime.now().millisecondsSinceEpoch,
    ));
    // needsReview=true：包装层据此发 needs_review（不是 failed），
    // 否则 store 里刚写好的 needs_review 会被 failed 覆盖（2026-12-03 真机发现）。
    return BackgroundTaskOutcome(ok: false, error: review, needsReview: true);
  }

  var lastStep = task.resumeFromStep ?? 0;
  var lastTool = task.resumeLastTool;

  for (var attempt = 0; ; attempt++) {
    if (cancelToken?.isCancelled == true) {
      return const BackgroundTaskOutcome(
        ok: false,
        cancelled: true,
        error: '任务被取消',
      );
    }
    final resumeNote = buildResumeNote(
      step: attempt == 0 ? task.resumeFromStep : lastStep,
      lastTool: attempt == 0 ? task.resumeLastTool : lastTool,
      completedSteps: task.completedSteps,
    );
    final outcome = await _runTaskOnce(
      task,
      sink,
      resumeNote: resumeNote,
      cancelToken: cancelToken,
      onStep: (step, tool) {
        lastStep = step;
        lastTool = tool;
      },
    );
    if (outcome.ok || outcome.cancelled || cancelToken?.isCancelled == true) {
      return cancelToken?.isCancelled == true && !outcome.ok
          ? const BackgroundTaskOutcome(
              ok: false,
              cancelled: true,
              error: '任务被取消',
            )
          : outcome;
    }
    if (!backgroundErrorIsRetryable(outcome.error)) return outcome;

    final delay = backgroundRetryDelay(attempt);
    if (delay == null) return outcome;

    // 如实告诉用户"在等网络重试"，而不是悄悄重跑
    sink(BackgroundTaskEvent(
      taskId: task.id,
      kind: 'network_wait',
      step: lastStep,
      message: '网络中断，${delay.inSeconds} 秒后自动重试',
      atMs: DateTime.now().millisecondsSinceEpoch,
    ));
    if (kDebugMode) {
      debugPrint('HERC-BGENGINE 网络中断，准备第 ${attempt + 1} 次重试（等待 ${delay.inSeconds}s）');
    }
    if (cancelToken != null) {
      await Future.any<void>([
        Future<void>.delayed(delay),
        cancelToken.onCancelled,
      ]);
      if (cancelToken.isCancelled) {
        return const BackgroundTaskOutcome(
          ok: false,
          cancelled: true,
          error: '任务被取消',
        );
      }
    } else {
      await Future<void>.delayed(delay);
    }
    sink(BackgroundTaskEvent(
      taskId: task.id,
      kind: 'network_retry',
      step: lastStep,
      message: '正在重试（第 ${attempt + 1} 次）',
      atMs: DateTime.now().millisecondsSinceEpoch,
    ));
  }
}

/// 使用 [LocalAgentExecutor] 在后台单次执行任务并透传进度事件。
Future<BackgroundTaskOutcome> _runTaskOnce(
  BackgroundTask task,
  BackgroundEventSink sink, {
  required String? resumeNote,
  required void Function(int step, String? tool) onStep,
  BackgroundCancelToken? cancelToken,
}) async {
  final workspace = task.workspacePath.trim();
  if (workspace.isEmpty) {
    return const BackgroundTaskOutcome(
      ok: false,
      error: '任务缺少工作区：后台执行必须显式指定 workspacePath',
    );
  }

  final AppSettings settings;
  try {
    settings = (await SettingsController.load()).value;
  } catch (e) {
    return BackgroundTaskOutcome(
      ok: false,
      error: '读取模型配置失败（${e.runtimeType}）：后台执行需要设置可读',
    );
  }
  if (!settings.hasUsableProvider) {
    return const BackgroundTaskOutcome(
      ok: false,
      error: '没有可用的模型配置（请先设置 API Key 与模型）',
    );
  }

  final executor = LocalAgentExecutor(
    useSubAgentRuntime: true,
    workspacePath: workspace,
    settings: settings,
    sessionStore: SessionStore(workspaceRoot: workspace),
    // 后台没有界面 ⇒ 不能弹审批（需要审批的操作会被拒，如实记失败）
    askGate: null,
  );

  var steps = 0;
  StreamSubscription<AgentEvent>? sub;
  try {
    final request = resumeNote == null
        ? task.instruction
        : '$resumeNote\n\n---\n\n${task.instruction}';
    if (resumeNote != null) {
      if (kDebugMode) {
        debugPrint('HERC-BGENGINE 恢复执行：${task.id}（不是重新开始）');
      }
    }
    final handle = await executor.run(
      request: request,
      sessionId: task.sessionId,
    );
    PerfBaselineTelemetry.instance.recordRequestStart(
      operationId: task.id,
      engine: 'background',
      autoExtractEnabled: true,
    );
    if (cancelToken != null) {
      cancelToken.activeHandle = handle;
      if (cancelToken.isCancelled) {
        unawaited(handle.cancel());
      }
    }
    sub = handle.events.listen((e) {
      if (e.type == AgentEvent.kStepDelta ||
          e.type == AgentEvent.kReasoningDelta) {
        PerfBaselineTelemetry.instance.recordTokenDelta(
          operationId: task.id,
          engine: 'background',
          channel: e.type == AgentEvent.kReasoningDelta ? 'reasoning' : 'text',
          charLength: e.delta?.length ?? 0,
          stepId: e.stepId,
        );
      } else if (e.type == AgentEvent.kToolFinished) {
        PerfBaselineTelemetry.instance.recordToolFinished(
          operationId: task.id,
          toolName: e.tool ?? '',
          durationMs: e.durationMs ?? 0,
          outputChars: e.result?.length ?? 0,
          isError: e.ok == false,
        );
      }
      // 只把"有信息量"的事件转出去（Kotlin 据此更新通知/数据库）。
      if (e.type == AgentEvent.kToolStarted) {
        steps++;
        onStep(steps, e.tool);
        sink(BackgroundTaskEvent(
          taskId: task.id,
          kind: 'step',
          step: steps,
          message: e.tool ?? '',
          atMs: DateTime.now().millisecondsSinceEpoch,
        ));
      }
      // ★ 2026-12-03（用户报「后台跑完回前台看不到逐轮输出」）：
      //   把**真正的执行事件**也透传给 UI（逐轮输出 / 工具卡片）。
      //   之前只发 `step`，UI 只能画一行"正在生成…（第 N 轮）"，
      //   每轮内容与工具行全丢 —— 那不是"降级"，是**功能缺失**。
      final ui = encodeUiAgentEvent(e);
      if (ui != null) {
        sink(BackgroundTaskEvent(
          taskId: task.id,
          kind: 'agent_event',
          step: steps,
          data: ui,
          atMs: DateTime.now().millisecondsSinceEpoch,
        ));
      }
    });

    final r = await handle.result;
    final reason = (r.failureReason ?? '').trim();
    PerfBaselineTelemetry.instance.recordRunEnd(
      operationId: task.id,
      ok: reason.isEmpty && !r.cancelled,
      cancelled: r.cancelled,
    );
    if (reason.isNotEmpty) {
      return BackgroundTaskOutcome(ok: false, error: reason, sessionId: r.sessionId);
    }
    if (r.cancelled) {
      return const BackgroundTaskOutcome(
        ok: false,
        cancelled: true,
        error: '任务被取消',
      );
    }
    return BackgroundTaskOutcome(ok: true, result: r.finalText, sessionId: r.sessionId);
  } catch (e) {
    return BackgroundTaskOutcome(ok: false, error: '后台执行异常：$e');
  } finally {
    if (cancelToken != null) cancelToken.activeHandle = null;
    await sub?.cancel();
  }
}
