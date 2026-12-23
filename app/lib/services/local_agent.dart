/// **App ↔ backend 的接线层**（2026-10-22）。
///
/// ## 这一层解决什么问题
///
/// 重构前：`AgentBridge.run()` 走 MethodChannel `heracles/command` 的
/// `runAgent`，Kotlin 侧跑 `AgentLoop`，事件走 EventChannel `heracles/events`。
///
/// 重构后：**那 5 个 Kotlin 模块被删了**，`MainActivity` 里
/// `runAgent` / `listSessions` / `replyApproval` 这些 handler **全都不存在**
/// （只剩工作区登记、选择器、权限引导、健康读数）。也就是说：
/// 旧 `AgentBridge` 今天调用它们是**必然失败**的 —— 通道会回
/// `{"ok": false, "error": "未知方法：runAgent"}`。
///
/// 所以编排必须搬回来 —— 但这次是搬进 **Dart 进程内**（`backend/`），
/// 不再跨进程。这正好是这个仓库重构的本意：
///
/// ```
/// 旧：Flutter ──MethodChannel──> Kotlin(AgentLoop) ──> Kotlin(工具) ──> 设备
/// 新：Flutter ──直接调用──> Dart(HeraclesAgent) ──┐
///                  └──MethodChannel('heracles/device')──> 设备能力
/// ```
///
/// ## 为什么不重写 UI
///
/// `chat_screen.dart` 195 KB / 19 种事件、19 个 widget 测试文件 —— 那是
/// **已验证资产**。这一层的职责就是"让 backend 的事件长得跟旧 Kotlin 一样"，
/// 从而 UI **一行都不用改**。
///
/// ## 事件形状来自哪里
///
/// 以 `AgentEvent.fromMap`（UI 侧的唯一消费者）为准，逐字段对齐：
///
/// | UI 事件 | 何时发 | 关键字段 |
/// |---|---|---|
/// | `turn_started` | 每轮开始 | `index` |
/// | `step_started` | 每轮开始 | `stepId`=`turn-N`, `title`, `index` |
/// | `step_delta` | 正文增量 | `stepId`, `delta` |
/// | `step_ended` | 每轮结束 | `stepId`, `status`(ok/empty/error), `durationMs`, `summary` |
/// | `tool_started` | 模型请求工具后 | `tool`, `args`, `index` |
/// | `tool_finished` | 工具执行完 | `tool`, `result`, `ok`, `index`, `wallMs` |
/// | `plan_created` | 计划变化 | `planSteps`, `doneCount`, `activeIndex` |
/// | `finished` | 正常收尾 | `finalText`, `turnCount` |
/// | `failed` | 异常收尾 | `message` |
///
/// ## 与 `agent_runner.dart` 的关系
///
/// `agent_runner.dart` 是**纯翻译器**（无 IO、无状态持久化），本文件是
/// **驱动器**（建能力、建 agent、跑、落盘、回填结果）。分开是为了让翻译器
/// 能被单测覆盖，而驱动器只做"胶水"。
library;

import 'dart:async';
import 'dart:io';
import 'dart:collection';
import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:heracles_backend/heracles_backend.dart';

import '../models/attachment.dart';
import '../models/settings.dart';
import 'agent_docs_service.dart';
import 'agent_bridge.dart'
    show AgentBridge, AgentEvent, AgentRunResult, AgentTurn, ToolState;
import 'device_capabilities.dart';
import 'diff_stats.dart';
import 'global_memory.dart' show runMemoryMigrationOnce;
import 'attachment_text.dart';
import 'background_protection.dart';
import 'image_input.dart';
import 'memory_service.dart';
import 'perf_baseline_telemetry.dart';
import 'history_rows_loader.dart';
import 'run_request_compose.dart';
import 'session_store.dart';
import 'sub_agent_controller.dart';
import 'search_config_service.dart';
import 'image_gen_config_service.dart';
import 'device_settings_capability.dart';
import 'device_browser_capability.dart';
import 'github_auth.dart';
import 'media_gen_config_services.dart';
import 'device_extra_capabilities.dart';
import 'skill_gating.dart';
import 'skills_service.dart';

/// **执行面 → 历史命令卡口径**（D6，2026-10-29）。**纯函数**，便于单测。
///
/// backend 的 wire 是 `sandbox` / `device`（`HeraclesToolRequested.surface`、
/// shell 工具 metadata 的 `surface`）；落盘契约（`docs/接口.md` §7.2 D6）用
/// `sandbox` / `mobileShell` / `unknown`。映射规则只此一处：
///
/// · `sandbox` ⇒ `sandbox`（沙箱里跑）
/// · `device` ⇒ `mobileShell`（手机 shell 里跑）
/// · 其它/缺失 ⇒ `unknown`（**不猜** —— 猜错会让用户以为命令没碰手机）
///
/// [finishedWire]（完成时能力层回报的真实执行面）优先于
/// [requestedWire]（请求时 `decideSurface` 的预判）——两者不一致时听真实的。
/// **构造 `SOUL.md` 的注入段**（2026-11-26，用户要做 openclaw 式"自我档案"）。
///
/// 文件存在 ⇒ 注入原文（超 `constitutionMaxChars` 截断并明说）；
/// 不存在 ⇒ 注入一段说明，**告诉模型它有权创建并维护这个文件**
/// （不说的话模型永远不知道有这个机制，等于没做）。
String buildSoulNote(String rawText) {
  final text = rawText.trim();
  final cap = ContractWorkspace.constitutionMaxChars;
  if (text.isEmpty) {
    return '## 你自己（`SOUL.md`）\n\n'
        '工作区根还没有 `SOUL.md`。它是**你自己的**档案：你在项目里的定位、'
        '做事偏好、与用户协作的方式。当你在本任务里认清了自己的角色或用户纠正了'
        '你的做法时，用 `write_file` 写 `SOUL.md`（纯 Markdown，建议 ≤ 2000 字）。'
        '不要写密钥、隐私信息或一次性的任务细节。';
  }
  final body = text.length <= cap
      ? text
      : '${text.substring(0, cap)}\n\n……（原文共 ${text.length} 字符，已截断到前 $cap 字符）';
  return '## 你自己（`SOUL.md`）\n\n$body\n\n'
      '（以上是你在这个工作区里的自我档案。可以继续用 `write_file` 更新它：'
      '只写长期有效的定位/偏好，不写密钥与一次性任务细节。）';
}

/// 工作区里的文件绝对路径（`DeviceFs` 只认绝对 POSIX 路径）。
String _workspaceFilePath(String workspace, String name) {
  var base = workspace.trim().replaceAll('\\', '/');
  while (base.endsWith('/') && base.length > 1) {
    base = base.substring(0, base.length - 1);
  }
  return '$base/$name';
}

/// 将执行面 wire 值映射为历史命令卡落盘口径（`sandbox` / `mobileShell` / `unknown`）。
String toolRowSurfaceOf({String? finishedWire, String? requestedWire}) {
  final wire = finishedWire ?? requestedWire;
  return switch (wire) {
    'sandbox' => 'sandbox',
    'device' => 'mobileShell',
    // 已按落盘口径的情况下原样接住（幂等）
    'mobileShell' => 'mobileShell',
    _ => 'unknown',
  };
}

/// **构造落盘的 `step` 行**（2026-10-29 JSONL 记账）—— **纯函数**。
///
/// ## usage 三字段的规则（`docs/接口.md` §7.2）
///
/// · `prompt` / `out`：仅当**本轮真的见到 usage**（`usageSeen`）时写；
/// · `cached`：**null 不写键** —— 不写假 0。
///
/// 为什么"没上报"必须区别于 0：provider 不上报缓存字段时，UI 的命中率
/// 要显示"不可用"而不是 0%（`cache_accounting` 的口径纪律）。落盘同理：
/// 写成 0 会让历史回放把"没数据"画成"一次都没命中"。
///
/// 其它字段与旧 `step` 行**逐字一致**（只增 usage 三键）。
Map<String, dynamic> buildStepRow({
  required String stepId,
  required String title,
  required int turn,
  required String think,
  required String text,
  required String stage,
  required int ms,
  required int ts,
  required bool usageSeen,
  required int prompt,
  int? cached,
  required int output,
}) => <String, dynamic>{
  'role': 'step',
  'stepId': stepId,
  'title': title,
  'i': turn,
  'think': think,
  'text': text,
  'stage': stage,
  'ms': ms,
  if (usageSeen) 'prompt': prompt,
  if (usageSeen && cached != null) 'cached': cached,
  if (usageSeen) 'out': output,
  'ts': ts,
};

/// **构造落盘的 `tool` 行**（D6，2026-10-29）—— **纯函数**，落盘与单测共用。
///
/// ## 只增三字段（旧形状一个都不改）
///
/// | 字段 | 规则 |
/// |---|---|
/// | `surface` | `sandbox` / `mobileShell` / `unknown`；优先完成时 metadata，回落请求时预判，都取不到 ⇒ `unknown`（不猜） |
/// | `exitCode` | **只有真实拿到退出码才写键**；缺失不写（不写假 0），负数哨兵（-1=未知/超时）不写 |
/// | `command` | 实际执行的命令（请求时 `callArgs['command']`，与实时链路同一字符串）；非 shell 工具没有就省略 |
///
/// ## 为什么 `exitCode` 宁缺勿假
///
/// 历史卡片用退出码判断"成功/失败"。缺失写成 0 会把"没拿到"伪装成"成功"
/// —— 那正是审计里记过的"假信息比失败更糟"。所以取不到就不写键，读方按
/// `containsKey` 区分"未知"与"真实 0"。
Map<String, dynamic> buildToolRow({
  required String tool,
  required Map<String, dynamic> args,
  required String result,
  required bool isError,
  String? id,
  Map<String, dynamic>? metadata,
  String? requestedSurface,
  String? requestedCommand,
  required int ts,
}) {
  final exitCode = metadata?['exitCode'];
  final rawCommand =
      requestedCommand ??
      (args['command'] is String ? args['command'] as String : null);
  return <String, dynamic>{
    'role': 'tool',
    // ★ 调用 id（2026-10-24）：与发起时的 `tool_call` 行配对，
    //   历史回填才能重建工具往返（无 id 时省略，回填跳过该行）。
    if (id != null && id.isNotEmpty) 'id': id,
    'tool': tool,
    'args': args,
    'result': result,
    'state': isError ? 'failed' : 'succeeded',
    'ok': !isError,
    // ★ D6：执行面（真实优先，取不到 unknown，不猜）
    'surface': toolRowSurfaceOf(
      finishedWire: metadata?['surface'] as String?,
      requestedWire: requestedSurface,
    ),
    // ★ D6：退出码只在真实拿到时写（负数 = "未知/超时"哨兵，不写）
    if (exitCode is num && exitCode >= 0) 'exitCode': exitCode.toInt(),
    // ★ D6：实际命令（非 shell 工具没有该字段）
    if (rawCommand != null && rawCommand.trim().isNotEmpty)
      'command': rawCommand,
    'ts': ts,
  };
}

/// **一次 run 的续跑判定结果**（V0.4，纯数据 —— 便于单测）。
///
/// 为什么把判定抽成纯函数：策略矩阵（off/ask/auto × 轮数/token/取消）如果
/// 埋在 `_drive` 的收尾大块里，只能靠端到端假 LLM 覆盖，回归成本高且容易
/// "绿但没测到"。抽出来后矩阵可逐条断言。
class RunStopDecision {
  /// 创建一次运行的续跑判定结果。
  const RunStopDecision({
    required this.reason,
    required this.canContinue,
    this.summary,
  });

  /// wire 名（`RunStopReason.wireName` 的字符串形式；UI 直接读）。
  final String reason;

  /// 是否可以继续。
  final bool canContinue;

  /// 人话摘要（给 UI 显示"为什么停了"；不得是堆栈）。
  final String? summary;
}

/// **续跑判定**（V0.4，纯函数）。
///
/// 优先级：**用户取消 > token 预算 > 轮次/询问策略**。`failed` 不进本函数
/// （失败走 `failed` 事件，不伪装成"可续"）。
///
/// 口径：
/// - `policy == off` 且非取消 ⇒ 不发（返回 null）—— 旧行为完全不变；
/// - `policy == ask` ⇒ 每轮结束都"待确认"（`canContinue=true`）；
/// - `policy == auto` ⇒ 到 [maxRounds] 轮仍未完成 ⇒ 待确认；
/// - `tokensSpent >= tokenLimit` ⇒ `token_budget`（谁先到停谁）。
///
/// [taskDone] = 本次 run 是否正常完成（`finished` 且计划全 done/cancelled）。
/// 已完成的任务**不需要续跑**（返回 null，UI 显示"完成"而不是"中断"）。
RunStopDecision? decideRunStop({
  required ContinuePolicy policy,
  required bool cancelled,
  String cancelReason = 'user_cancel',
  bool hasCheckpoint = false,
  bool hasPendingToolCalls = false,
  required bool failed,
  required bool taskDone,
  required int round,
  required int maxRounds,
  required int tokensSpent,
  required int tokenLimit,
  required int noProgressStreak,
  required int noProgressRounds,
}) {
  // A timeout that races after the model has already completed must not turn a
  // successful task into an interruption banner.
  if (cancelled && cancelReason == 'foreground_service_timeout' && taskDone) {
    return null;
  }
  // 取消：即使 off 也要告诉 UI"是被用户停的"（不是失败）。
  if (cancelled) {
    if (cancelReason == 'foreground_service_timeout') {
      final canContinue = hasCheckpoint && !hasPendingToolCalls;
      return RunStopDecision(
        reason: 'foreground_service_timeout',
        canContinue: canContinue,
        summary: canContinue
            ? 'Android 后台运行时限已到，任务停在最近检查点，可以继续。'
            : hasPendingToolCalls
            ? '后台运行时限到达时存在未完成工具调用，不能安全续跑；请先检查副作用。'
            : 'Android 后台运行时限已到，但本任务还没有可用检查点。',
      );
    }
    return const RunStopDecision(
      reason: 'user_cancel',
      canContinue: false,
      summary: '任务被用户取消',
    );
  }
  // 失败：不伪装可续（由 failed 事件承担）。
  if (failed) return null;
  // 已完成：不需要续跑。
  if (taskDone) return null;
  // token 预算：**硬预算优先**（"谁先到停谁"里 token 是不可协商的那条线）。
  // ★ 2026-11-05：`tokenLimit == 0` = 不限（用户要跑几十亿 token 的会话）
  if (tokenLimit > 0 && tokensSpent >= tokenLimit) {
    return RunStopDecision(
      reason: 'token_budget',
      canContinue: policy != ContinuePolicy.off,
      summary: '已用 $tokensSpent / $tokenLimit token（到上限即停）',
    );
  }
  // 无进展：连续 N 轮文件/错误都没变 ⇒ 停下并如实说明。
  if (noProgressStreak >= noProgressRounds) {
    return RunStopDecision(
      reason: 'no_progress',
      canContinue: policy != ContinuePolicy.off,
      summary: '连续 $noProgressStreak 轮没有进展（文件与错误都没变化）',
    );
  }
  // 轮次策略：off 不续（旧行为）；ask 每轮问；auto 到上限问。
  if (policy == ContinuePolicy.off) return null;
  if (policy == ContinuePolicy.ask) {
    return const RunStopDecision(
      reason: 'max_rounds',
      canContinue: true,
      summary: '本轮结束（继续模式=每轮询问），等待确认后再跑一轮',
    );
  }
  // auto：没到上限就继续（不发事件，由宿主自动续跑）；到上限才停。
  if (round < maxRounds) return null;
  return RunStopDecision(
    reason: 'max_rounds',
    canContinue: true,
    summary: '已到自动续跑上限 $maxRounds 轮，等待确认后再跑一轮',
  );
}

/// Whether replaying after a checkpoint could repeat an unfinished tool side effect.
/// A tool batch is safe only when every persisted `tool_call` after the checkpoint
/// has a matching `tool` result row.
bool hasUnmatchedToolCallsAfterCheckpoint(
  List<Map<String, dynamic>> rows,
  Map<String, Object?> checkpoint,
) {
  final checkpointRunId = checkpoint['runId'];
  final checkpointRound = checkpoint['round'];
  final checkpointTs = checkpoint['ts'];
  var checkpointIndex = -1;
  for (var i = rows.length - 1; i >= 0; i--) {
    final row = rows[i];
    if (row['role'] != ContractRunContinue.checkpointRole) continue;
    if (checkpointRunId != null && row['runId'] != checkpointRunId) continue;
    if (checkpointRound != null && row['round'] != checkpointRound) continue;
    if (checkpointTs != null && row['ts'] != checkpointTs) continue;
    checkpointIndex = i;
    break;
  }
  if (checkpointIndex < 0) return true;

  final pendingIds = <String>{};
  for (final row in rows.skip(checkpointIndex + 1)) {
    final role = row['role'];
    if (role == 'tool_call') {
      final id = (row['id'] as String?)?.trim() ?? '';
      if (id.isEmpty) return true;
      pendingIds.add(id);
    } else if (role == 'tool') {
      final id = (row['id'] as String?)?.trim() ?? '';
      if (id.isNotEmpty) pendingIds.remove(id);
    }
  }
  return pendingIds.isNotEmpty;
}

/// 一次 run 的句柄。
class LocalRunHandle {
  /// 创建一次运行的控制句柄。
  LocalRunHandle({
    required this.events,
    required this.result,
    required this.cancel,
    Future<bool> Function(String reason, {String? markerId})? cancelWithReason,
    this.sessionId,
    this.initialEvents = const <AgentEvent>[],
    this.initialTimeoutMarkerId,
    this.initialTimeoutMarkerPersisted = false,
    this.enqueueSteer = _rejectSteer,
    this.enqueueSubAgentSteer = _rejectSubAgentSteer,
  }) : cancelWithReason = cancelWithReason ?? ((_, {markerId}) => cancel());

  final Stream<AgentEvent> events;
  final Future<AgentRunResult> result;
  final Future<bool> Function() cancel;
  final Future<bool> Function(String reason, {String? markerId})
  cancelWithReason;
  final String? sessionId;
  final List<AgentEvent> initialEvents;
  final String? initialTimeoutMarkerId;
  final bool initialTimeoutMarkerPersisted;

  /// **插队发送入队**（P0，2026-10-30）：`accepted`/`added` 语义见
  /// `LocalAgentExecutor.steerEnqueue`。默认**拒绝** —— 假执行器（测试替身）
  /// 或未接插队的宿主调 `interruptRun` 会如实返回 false，调用方走正常发送。
  final ({bool accepted, bool added}) Function(String text) enqueueSteer;

  /// 向指定运行中的子智能体直接发送指令/插话。
  final bool Function(String subagentId, String text) enqueueSubAgentSteer;

  /// 默认插队拒收回调（未接入插队能力时返回未接受）。
  static ({bool accepted, bool added}) _rejectSteer(String text) =>
      (accepted: false, added: false);

  /// 默认子代理插话拒收回调（未接入子代理插话时返回 `false`）。
  static bool _rejectSubAgentSteer(String subagentId, String text) => false;
}

/// **App 侧的提问门禁**（`AskGate` 实现，2026-10-23 修「提问现在不可用」）。
///
/// ## 这条链路原来断在哪（三处，缺一处 ask_user 就是死工具）
///
/// 1. `AgentBridge.run()` 构造 `LocalAgentExecutor` 时**没传 `askGate`**
///    ⇒ backend 的 `ask_user` 工具 `isAvailable: () => askGate != null` 为 false
///    ⇒ 工具直接告诉模型"当前环境不支持询问用户"。
/// 2. 全仓**没有任何 `AskGate` 实现** ⇒ 就算传了也没东西可传。
/// 3. `AgentBridge.replyAsk()` 还在打**已删除的旧 Kotlin 通道**
///    ⇒ 回答永远回不到挂起的工具。
///
/// 本类补第 2 处；第 1、3 处分别在 `AgentBridge.run()` / `AgentBridge.replyAsk()`。
///
/// ## 职责
///
/// · `askUser(...)`：把 backend 的 `AskQuestion` 翻成 UI 认识的形状、
///   发一个 `ask_user` 事件、**挂起**等用户作答（带超时兜底）
/// · `replyAsk(...)`：UI 提交答案时**完成挂起**（不再跨进程）
/// · `abort()`：用户点「停止」时把挂起解掉 —— 否则工具要白等满 10 分钟
///
/// ## 为什么必须"挂起"而不是发完事件就返回
///
/// `ask_user` 的工具语义是"暂停等回答，拿到回答后继续"（见 backend
/// `interaction_tools.dart` 的 A 方案）。发完事件就返回等于**编造答案**；
/// 返回 null 才是"用户没答"，backend 会如实告诉模型并让它自行决策。
class LocalAskGate implements AskGate, ApprovalWaiver {
  /// [approvalTimeout] / [answerTimeout] 可注入（默认 = 契约值）。
  ///
  /// 为什么做成实例字段：JSONL 记账的"审批超时/提问超时"分支必须被测试覆盖，
  /// 而等 5/10 分钟不是测试该付的代价（生产仍用默认值，行为不变）。
  LocalAskGate({
    this.approvalTimeout = defaultApprovalTimeout,
    this.answerTimeout = defaultAnswerTimeout,
  });

  /// 本 run 的事件出口 —— 由 [LocalAgentExecutor] 在 run 开始时用
  /// `controller.add` 接上（事件流在那边才创建得出）。
  void Function(AgentEvent)? _emit;

  /// 非 null = 此刻有题目在等用户回答。值类型可空：取消/超时用 `null` 完成。
  Completer<Map<String, List<String>>?>? _pending;

  // ==========================================================================
  // 审批（2026-10-24 接线 —— 与 backend `_ApprovalHook` 配对）
  // ==========================================================================

  /// 非 null = 此刻有一个审批在等用户决定。
  Completer<bool>? _pendingApproval;

  /// 挂起审批的 callId（N1：答复按 callId 配对）与工具名（always 记账）。
  String? _pendingApprovalCallId;
  String? _pendingApprovalTool;

  /// 审批等待上限（N1 契约：5 分钟；超时按 deny 处理并发 blocked）。
  /// 提问（ask_user）仍用 [answerTimeout] 10 分钟 —— 两个超时各自独立。
  static const defaultApprovalTimeout = Duration(minutes: 5);
  Duration approvalTimeout = defaultApprovalTimeout;

  /// ==========================================================================
  /// **决策日志缓冲**（2026-10-29，`role:"approval"` / `role:"ask"` 落盘）
  /// ==========================================================================
  ///
  /// ## 纪律：**gate 只 push，不写盘**
  ///
  /// 写盘（`sessionStore.appendMessage`）是异步 IO，而 gate 正处在
  /// "审批/提问挂起"的链路上 —— 在 gate 里 await append 会：
  /// · 把审批决定拖到写盘之后（用户点了允许，工具却迟迟不跑）；
  /// · 与 `_drive` 的写操作并发 ⇒ 撞上 `appendMessage` 的并发闸（被拒绝）；
  /// · 写失败还会污染"决定是否已生效"的语义（决定已生效，只是没记上）。
  ///
  /// ⇒ gate 只把"决策已发生"push 进这里，**`_drive` 是唯一写者**：
  /// 每个事件处理**之前** drain 一次 + `finally` 兜底（见 `_drive`）。
  final List<Map<String, dynamic>> _journal = <Map<String, dynamic>>[];

  /// 取走并清空决策日志（`_drive` 专用）。返回顺序 = 决策发生顺序。
  List<Map<String, dynamic>> takeJournal() {
    if (_journal.isEmpty) return const <Map<String, dynamic>>[];
    final out = List<Map<String, dynamic>>.from(_journal);
    _journal.clear();
    return out;
  }

  /// 只供排障/测试：当前缓冲条数。
  int get journalLength => _journal.length;

  /// 是否有提问/审批正挂着（测试轮询用；生产不需要）。
  bool get hasPendingAsk => _pending != null && !_pending!.isCompleted;

  /// 当前是否有工具审批请求正挂起等待用户决定。
  bool get hasPendingApproval =>
      _pendingApproval != null && !_pendingApproval!.isCompleted;

  /// 当前挂起审批请求对应的工具调用 ID。
  String? get pendingApprovalCallId => _pendingApprovalCallId;

  /// push 一条 approval 决策（**每条决定只 push 一次**；调用点各自唯一）。
  void _pushApproval({
    required String callId,
    required String tool,
    required String decision,
    required String outcome,
  }) {
    _journal.add(<String, dynamic>{
      'role': 'approval',
      'callId': callId,
      'tool': tool,
      // 落盘口径统一为 once/always/deny（旧值 allow/allow_always 已在
      // [replyApproval] 归一化）。
      'decision': decision,
      'outcome': outcome,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// **「始终允许」名单** —— 本 run 内生效的累计集合。
  ///
  /// 种子来自持久化存储（`AgentBridge` 在 run 开始时 `seedAllowed` 注入，
  /// 数据源是 `SharedPreferences`，跨启动有效）；用户点「本会话始终允许」
  /// 后通过 [onAlwaysAllow] 回调交给桥接层持久化，同时立刻加进本集合
  /// —— 同一 run 里的后续调用不再问。
  final Set<String> _allowed = {};

  /// **确认方式**（2026-11-25，对齐 dsh-go 的 `ConfirmMode`）。
  ///
  /// 用户原话（截图对照 dsh-go）：「为什么他的手机操控可以选择：每次都询问、
  /// 本任务免确认、始终免确认？」——那三档在这里落地：
  ///
  /// | 档位 | 走审批吗 |
  /// |---|---|
  /// | [ConfirmMode.ask]（默认）| **照旧逐次问**（白名单命中除外）|
  /// | [ConfirmMode.task] | 本轮第一次确认点「本轮允许」之后，**剩下整轮都不再问** |
  /// | [ConfirmMode.always] | 从不问（持久化设置项）|
  ///
  /// ⚠️ 它只决定"要不要问"。**凭据/支付/系统权限**这类硬红线在工具层直接拒，
  /// 与档位无关 —— 与 dsh-go「硬规则独立于确认档位」是同一条设计。
  ConfirmMode confirmMode = ConfirmMode.ask;

  /// 本轮是否已被「本轮允许」豁免（只在 [ConfirmMode.task] 下有意义）。
  bool _taskWaived = false;

  /// 本轮豁免是否已生效（测试与 UI 可读）。
  bool get taskWaived => _taskWaived;

  /// **给后端门禁读的豁免位**（[AskGate.approvalsWaived]）。
  ///
  /// 后端 `_ApprovalHook` 在问之前读它：`true` ⇒ 直接放行、不弹窗。
  /// 唯一事实来源留在这里（点按钮的那一侧），避免两端各存一份档位。
  @override
  bool get approvalsWaived =>
      confirmMode == ConfirmMode.always ||
      (confirmMode == ConfirmMode.task && _taskWaived);

  /// 用户点了「本会话始终允许」时的持久化回调（桥接层注入）。
  void Function(String toolName)? onAlwaysAllow;

  /// 用户**点停止**后置位：之后到达的提问/审批一律按"没答案/拒绝"处理。
  bool _aborted = false;

  /// 等用户回答的**上限**（默认 **5 分钟 / 300s**；测试可注入更短值）。
  ///
  /// 为什么是 5 分钟（2026-10-30 从 10 分钟收窄到 300s，P0）：
  /// · 提问挂起时**整个 run 都在等**（工具不返回、轮次不推进）—— 10 分钟太长，
  ///   用户离开一下就以为"卡死"；
  /// · 与**审批**超时对齐（审批也是 5 分钟，N1 契约）—— 两个交互超时同口径，
  ///   UI 说明不用分两套。
  ///
  /// 超时后仍按"未回答"返回 null（backend 如实告诉模型，**绝不编答案**），
  /// 并发一条 `ask_closed{outcome:"timeout"}` 让 UI 把气泡收掉（只增事件）。
  static const defaultAnswerTimeout = Duration(minutes: 5);
  Duration answerTimeout;

  /// **提问已关闭**事件（P0，2026-10-30；只增）。
  ///
  /// `outcome` ∈ `timeout`（300s 未回答）/ `aborted`（用户停止/取消解挂）。
  /// 用户**正常提交/跳过**走 [replyAsk]，**不发**这个事件（UI 自己已经收掉）。
  /// 为什么需要：没有它，超时/停止后 UI 的提问气泡只能靠"下一轮事件"顺带
  /// 清掉 —— 任务恰好在那时结束的话，气泡会**永远留在界面上**。
  void _pushAskClosed(String outcome) {
    final emit = _emit;
    if (emit == null) return;
    emit(
      AgentEvent(
        type: AgentEvent.kAskClosed,
        ts: DateTime.now().millisecondsSinceEpoch,
        outcome: outcome,
      ),
    );
  }

  /// 把本 run 的事件出口接上（每个 run 一个 gate 实例，只接一次）。
  void attach(void Function(AgentEvent) emit) => _emit = emit;

  /// 注入持久化的「始终允许」名单（run 开始时由桥接层调用）。
  void seedAllowed(Iterable<String> tools) => _allowed.addAll(tools);

  /// 用户**点停止**时调用：让挂起的提问/审批立刻收场。
  void abort() {
    _aborted = true;
    final c = _pending;
    if (c != null && !c.isCompleted) {
      _pending = null;
      c.complete(null);
      // ★ P0（2026-10-30）：用户停止解挂的提问 ⇒ 发一次 ask_closed{aborted}。
      //   （正常提交走 replyAsk，不发；超时走 onTimeout，不发这条。）
      _pushAskClosed('aborted');
    }
    final a = _pendingApproval;
    if (a != null && !a.isCompleted) {
      // 取消也是一次"审批决定"（deny / cancelled）—— 记账一次，供历史回放
      // 解释"为什么这次工具没跑"。
      _pushApproval(
        callId: _pendingApprovalCallId ?? '',
        tool: _pendingApprovalTool ?? '',
        decision: 'deny',
        outcome: 'cancelled',
      );
      _pendingApproval = null;
      a.complete(false);
    }
  }

  /// 问用户（挂起直到回答 / 超时 / 取消）。
  ///
  /// 返回渲染好的人话文本（喂回模型）；`null` = 没有答案（超时/取消），
  /// backend 会如实告诉模型"用户没有回答"，**绝不编造**。
  @override
  Future<String?> askUser(List<AskQuestion> questions) async {
    // 已有提问挂着：backend 是串行的，正常不会发生。不覆盖，如实返回"没答案"。
    if (_pending != null) return null;
    // 没有 UI 出口（直接跑 executor 的测试/CLI 场景）：如实返回 null（问不了），
    // 而不是挂 10 分钟。
    if (_emit == null) return null;
    // 用户已点停止：不能再弹窗问问题。
    if (_aborted) return null;

    final c = Completer<Map<String, List<String>>?>();
    _pending = c;

    _emit!(
      AgentEvent(
        type: AgentEvent.kAskUser,
        ts: DateTime.now().millisecondsSinceEpoch,
        // 降级文案（UI 只在 questions 解析失败时用）；这里给题干，便于排障。
        message: questions.map((q) => q.question).join('\n'),
        // ★ 字段名必须与 `chat_screen._showAskDialog` 实际读取的一致：
        //   `id` / `question` / `multi` / `options[] {label, description}`
        questions: [
          for (final q in questions)
            <String, dynamic>{
              'id': q.id,
              'question': q.question,
              'multi': q.multi,
              'options': [
                for (final o in q.options)
                  <String, dynamic>{
                    'label': o.label,
                    'description': o.description ?? '',
                  },
              ],
            },
        ],
      ),
    );

    Map<String, List<String>>? answers;
    try {
      answers = await c.future.timeout(
        answerTimeout,
        // 超时 = 未回答（返回 null），不是异常 —— backend 的 null 分支就是
        // "用户没答，请自行合理决定并说明假设"。
        onTimeout: () {
          _pending = null;
          // ★ P0（2026-10-30）：超时仍返回 null（不编答案），并发一次
          //   ask_closed{timeout} 让 UI 收掉气泡（只增事件；正常提交不发）。
          _pushAskClosed('timeout');
          if (kDebugMode) {
            debugPrint('[heracles][ask] 提问超时（${answerTimeout.inMinutes} 分钟）未回答');
          }
          return null;
        },
      );
    } finally {
      if (identical(_pending, c)) _pending = null;
    }
    // ★ 2026-10-29（JSONL 记账）：提问结果也落一行（answered / timeout /
    //   cancelled 三态）。gate 只 push，`_drive` 是唯一写者。
    _journal.add(<String, dynamic>{
      'role': 'ask',
      'questions': [
        for (final q in questions)
          <String, dynamic>{
            'id': q.id,
            'question': q.question,
            'multi': q.multi,
            'options': [for (final o in q.options) o.label],
          },
      ],
      // 未答时写空对象（不写 null：`_normalizeEntry` 会去掉 null 键，
      // 读方还得再判断"键缺了"和"没答案"两种状态）。
      'answers': answers ?? const <String, List<String>>{},
      'outcome': answers != null
          ? 'answered'
          : (_aborted ? 'cancelled' : 'timeout'),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    if (answers == null) return null;
    return _formatAnswers(questions, answers);
  }

  /// UI 提交答案（题目 id → 选中的 label / 自填原文）。
  ///
  /// 返回 `true` = 确实交到了一个正在等待的提问；
  /// `false` = 没有活动提问（run 已结束 / 已超时 / 已取消）——
  /// **如实告知，不静默成功**。
  Future<bool> replyAsk(Map<String, List<String>> answers) async {
    final c = _pending;
    if (c == null || c.isCompleted) return false;
    _pending = null;
    c.complete(Map<String, List<String>>.from(answers));
    return true;
  }

  /// 把答案渲染成给模型看的**人话**：每题一行 `问题 → 回答`。
  ///
  /// · 未回答的题写「未回答」——**绝不编答案**
  /// · 空串/重复项过滤（UI 可能回传空自填框）
  String _formatAnswers(
    List<AskQuestion> questions,
    Map<String, List<String>> answers,
  ) {
    final buf = StringBuffer();
    for (final q in questions) {
      final picked = <String>[];
      for (final raw in answers[q.id] ?? const <String>[]) {
        final t = raw.trim();
        if (t.isNotEmpty && !picked.contains(t)) picked.add(t);
      }
      buf.writeln(
        '${q.question} → ${picked.isEmpty ? '未回答' : picked.join('、')}',
      );
    }
    return buf.toString().trimRight();
  }

  // ==========================================================================
  // 审批实现（2026-10-24 接线）
  //
  // 链路：backend `_ApprovalHook`（工具执行前）→ 本方法 → `kApprovalRequest`
  // 事件 → `chat_screen._showApprovalDialog`（已存在的 UI，字段 tool/args/reason）
  // → `AgentBridge.replyApproval(decision)` → [replyApproval] → 完成挂起。
  // ========================================================================

  /// 请求用户批准一次工具调用。
  ///
  /// ## 三个提前返回（都不弹窗）
  ///
  /// · **白名单命中** ⇒ 直接放行（`true`）—— 持久名单 + 本 run 内的
  ///   「始终允许」都在 [_allowed] 里，后端不感知白名单，只管"要批谁"。
  /// · **没有 UI 出口** ⇒ 拒绝（`false`，fail-closed）—— 测试/无头场景问不了人。
  /// · **已 abort**（用户点过停止）⇒ 拒绝 —— 不能在用户叫停之后还弹窗。
  ///
  /// ## 并发排队
  ///
  /// 框架可能 `Future.wait` **并行**执行一批工具调用，其中多个都需要审批。
  /// 同一时刻只能有一个弹窗 ⇒ 后到者**排队**等前一个决定完成再问
  /// （不能直接拒绝 —— 那是替用户做决定）。用户点停止时 [abort] 会
  /// 解掉挂起者，排队者看到 [_aborted] 后也按拒绝收场。
  ///
  /// ## 事件形状（N1）
  ///
  /// 发 `approval_required`：callId/tool/args/risk(=reason)/workspaceInside。
  /// **超时（5 分钟）= deny + 发 blocked 事件**（契约明确要求超时可见）。
  @override
  Future<bool> requestApproval({
    required String callId,
    required String toolName,
    required Map<String, String> args,
    required String risk,
    required String detail,
    required bool workspaceInside,
  }) async {
    // 白名单命中 ⇒ 自动放行（不是用户这次点的，但确实是一次决策）：
    // 落盘记 `always` / `auto_allowed`，历史回放能解释"为什么没弹窗"。
    if (_allowed.contains(toolName)) {
      _pushApproval(
        callId: callId,
        tool: toolName,
        decision: 'always',
        outcome: 'auto_allowed',
      );
      return true;
    }
    // ★ 2026-11-25（复刻 dsh-go ConfirmMode）：已豁免（始终免确认 / 本轮已点
    //   「本轮允许」）⇒ 不弹窗直接放行。也记一次账（`waived`），否则历史回放
    //   会看到"工具跑了但没有任何决策记录"，无法解释。
    if (approvalsWaived) {
      _pushApproval(
        callId: callId,
        tool: toolName,
        decision: confirmMode == ConfirmMode.always ? 'always' : 'task',
        outcome: 'waived',
      );
      return true;
    }
    if (_emit == null) {
      // 没有 UI 出口 ⇒ fail-closed 拒绝；这也是一次决策，记账。
      _pushApproval(
        callId: callId,
        tool: toolName,
        decision: 'deny',
        outcome: 'denied',
      );
      return false;
    }
    if (_aborted) {
      _pushApproval(
        callId: callId,
        tool: toolName,
        decision: 'deny',
        outcome: 'cancelled',
      );
      return false;
    }

    // 等待已在挂起的审批结束（并行批次串行化）。
    while (_pendingApproval != null) {
      await _pendingApproval!.future;
      if (_aborted) {
        _pushApproval(
          callId: callId,
          tool: toolName,
          decision: 'deny',
          outcome: 'cancelled',
        );
        return false;
      }
      // 前一条审批可能选了「始终允许」或全局豁免，唤醒后立即复查避免重复弹窗。
      if (approvalsWaived || _allowed.contains(toolName)) {
        return true;
      }
    }

    final c = Completer<bool>();
    _pendingApproval = c;
    _pendingApprovalCallId = callId;
    _pendingApprovalTool = toolName;

    _emit!(
      AgentEvent(
        type: AgentEvent.kApprovalRequired,
        ts: DateTime.now().millisecondsSinceEpoch,
        callId: callId,
        tool: toolName,
        // UI 弹窗展示完整参数（审批的意义就是"看清楚再点允许"，不截断）
        args: args,
        reason: risk,
        message: detail,
        workspaceInside: workspaceInside,
      ),
    );

    try {
      return await c.future.timeout(
        approvalTimeout,
        onTimeout: () {
          // N1：超时按 deny 处理，**并发 blocked 事件**（用户要知道
          // 弹窗为什么"自己没了"）—— fail-closed，绝不默认放行。
          _pushApproval(
            callId: callId,
            tool: toolName,
            decision: 'deny',
            outcome: 'timeout',
          );
          _emit!(
            AgentEvent(
              type: AgentEvent.kBlocked,
              ts: DateTime.now().millisecondsSinceEpoch,
              tool: toolName,
              reason:
                  '审批超时（${approvalTimeout.inMinutes} 分钟）未决定，'
                  '按拒绝处理（fail-closed）。',
            ),
          );
          if (!c.isCompleted) c.complete(false);
          if (kDebugMode) {
            debugPrint('[heracles][approval] 审批超时未决定，按拒绝处理');
          }
          return false;
        },
      );
    } finally {
      if (identical(_pendingApproval, c)) {
        _pendingApproval = null;
        _pendingApprovalCallId = null;
        _pendingApprovalTool = null;
      }
    }
  }

  /// UI 提交审批决定（N1 结构化：callId + decision）。
  ///
  /// · `decision` ∈ `deny` / `once`（允许一次）/ `always`（本会话始终允许，
  ///   回调持久化）；其它值/点外面 = 拒绝（安全默认）。
  /// · **callId 配对**：与挂起请求的 callId 不一致 ⇒ 如实返回 false
  ///   （迟到的旧答复不打进新请求）。
  /// · 返回 `true` = 确实交到了一个正在等待的审批；`false` = 没有挂起的
  ///   审批或 callId 不匹配 —— **如实告知，不静默成功**。
  Future<bool> replyApproval({
    required String callId,
    required String decision,
  }) async {
    final c = _pendingApproval;
    if (c == null || c.isCompleted) return false;
    if (callId != _pendingApprovalCallId) return false;
    _pendingApproval = null;
    final tool = _pendingApprovalTool;
    _pendingApprovalTool = null;
    _pendingApprovalCallId = null;
    // 兼容旧口径：`allow`/`allow_always` 仍接受，**落盘统一 once/always/deny**
    // （INTERFACE §6：旧值接受但落盘归一）。
    final normalized = (decision == 'allow' || decision == 'once')
        ? 'once'
        : (decision == 'allow_always' || decision == 'always')
        ? 'always'
        : (decision == 'task' || decision == 'allow_task')
        ? 'task'
        : 'deny';
    // 每条决定**只 push 一次**（本方法在 completer 完成前就清空了挂起字段，
    // 重复调用会在上面 `c == null` 处提前返回）。
    _pushApproval(
      callId: callId,
      tool: tool ?? '',
      decision: normalized,
      outcome: normalized == 'deny' ? 'denied' : 'allowed',
    );
    switch (normalized) {
      case 'once':
        c.complete(true);
      case 'task':
        // ★ 2026-11-25「本轮允许」（对齐 dsh-go ALLOW_APP_FOR_TASK）：
        //   置位本轮豁免 ⇒ 后端 `_ApprovalHook` 读到 `approvalsWaived` 后
        //   整轮不再询问。**不写持久化**（换一轮就恢复询问），这正是
        //   「本任务免确认」与「始终免确认」的区别。
        _taskWaived = true;
        c.complete(true);
      case 'always':
        // 先记账再放行：同一 run 里后续同工具调用直接放行（[requestApproval]
        // 的白名单检查），持久化通过回调交给桥接层（SharedPreferences）。
        if (tool != null) {
          _allowed.add(tool);
          onAlwaysAllow?.call(tool);
        }
        c.complete(true);
      default:
        // 'deny' / 点外面 / 未知值 —— 一律拒绝（安全默认）。
        c.complete(false);
    }
    return true;
  }
}

/// **进程内 agent 执行器**。
///
/// 生命周期：一次 run 一个实例（内部持有 `HeraclesAgent` 与取消状态）。
class LocalAgentExecutor {
  /// V3.1 Stage 09 (C02)：额外记忆提炼模型调用显式开关（默认关闭，关闭时发起 0 次提炼请求）。
  static bool autoExtractEnabled = false;

  /// 创建进程内 agent 执行器实例。
  LocalAgentExecutor({
    this.useSubAgentRuntime = false,
    required this.workspacePath,
    required this.settings,
    required this.sessionStore,
    this.askGate,
    this.extraContextBlock = '',
    this.clientForTest,
    this.capabilitiesForTest,
    this.processKilledProbe,
    this.processKilledConsume,
  });

  final String workspacePath;
  final bool useSubAgentRuntime;
  final AppSettings settings;
  final SessionStore sessionStore;

  /// 附加给模型的只读上下文提示（不落盘进用户消息；供微信等机器人通道注入能力说明）。
  final String extraContextBlock;

  /// **上次 run 是否被系统停止**（V0.4 T0-2；宿主注入，`null` = 不检查）。
  ///
  /// 由 `agent_bridge` 注入（避免 local_agent 反向依赖 bridge 造成循环 import）：
  /// `() => AgentBridge.processKilled()`。读不到 ⇒ 无行为。
  /// **非 final**：工厂类型（executorFactoryForTest）只有 4 个参数，宿主在构造后注入。
  Future<({bool killed, int killedAt})> Function()? processKilledProbe;

  /// 提示消费后清标记（`null` = 不清）。
  Future<void> Function()? processKilledConsume;

  /// 提问/审批门禁（UI 注入）。`null` = 当前环境不能问用户。
  final AskGate? askGate;

  /// **测试缝：假 LLM client**（类型 `dynamic` ⇒ app 不直接依赖
  /// `dart_agent_core`；生产为 `null`，走真实 provider 配置）。
  ///
  /// 存在的理由：JSONL 记账（step usage / approval / ask / 单写者 drain）
  /// 是 `_drive` 内部行为，只有真跑一次 run 才能端到端断言顺序与数值。
  final dynamic clientForTest;

  /// **测试缝：整套能力**（`null` ⇒ 按 `buildDeviceCapabilities` 组装）。
  /// 让 `_drive` 的端到端测试不必 mock MethodChannel。
  final Capabilities? capabilitiesForTest;

  // ==========================================================================
  // 插队发送队列（P0，2026-10-30）
  // ==========================================================================

  /// 队列上限（超过就**拒绝**第 5 条，不丢最旧 —— 见 [steerEnqueue]）。
  static const int steerQueueMax = 4;

  /// 待注入的插话（**只在本 run 内有效**；run 收尾清空）。
  ///
  /// ## 为什么是同步 `ListQueue` 而不是 Stream/锁
  ///
  /// Dart 是单 isolate 事件循环：`enqueueSteer`（UI 线程调）与 `takeSteer`
  /// （`_drive` 的 hook 回调）都跑在同一 isolate，同步读改写之间**没有
  /// await 缝隙** ⇒ 天然原子。真正要防的是"跨 run 串台"，靠"每 run 一个
  /// executor 实例"隔离（run 收尾清空）。
  final ListQueue<String> _steerQueue = ListQueue<String>();
  final Map<String, ListQueue<String>> _subAgentSteerQueues =
      <String, ListQueue<String>>{};

  /// 向指定子代理入队一条直接对话消息。
  bool enqueueSubAgentSteerMessage(String subagentId, String text) {
    final id = subagentId.trim();
    final t = text.trim();
    if (id.isEmpty || t.isEmpty) return false;
    final q = _subAgentSteerQueues.putIfAbsent(id, () => ListQueue<String>());
    if (q.length >= 8) return false;
    q.addLast(t);
    return true;
  }

  /// 子代理 `_SteerHook` 取件回调。
  String? takeSubAgentSteer(String subagentId) {
    final q = _subAgentSteerQueues[subagentId];
    if (q == null || q.isEmpty) return null;
    final next = q.removeFirst();
    if (q.isEmpty) _subAgentSteerQueues.remove(subagentId);
    return next;
  }

  /// 插话入队的完整结果（内部/桥接用）。
  ///
  /// · `accepted`：本次调用被接受（新增 **或** 重复 —— 重复视为已接受，不再
  ///   多渲染一条用户消息）；
  /// · `added`：真的新增了一条（只有新增才该发 `interrupted` 事件给 UI）。
  ({bool accepted, bool added}) steerEnqueue(String text) {
    final t = text.trim();
    if (t.isEmpty) return (accepted: false, added: false);
    // 去重：同一句重复插话只保留一条，避免模型看到两遍。
    if (_steerQueue.contains(t)) return (accepted: true, added: false);
    if (_steerQueue.length >= steerQueueMax) {
      // 满了 ⇒ **拒绝**（返回 false，调用方走正常发送，消息不会丢）。
      return (accepted: false, added: false);
    }
    _steerQueue.add(t);
    return (accepted: true, added: true);
  }

  /// 插话入队（对外布尔口径）：`true` = 已接受。
  bool enqueueSteer(String text) => steerEnqueue(text).accepted;

  /// backend `_SteerHook` 的取件回调：每次轮结束取一条，空 ⇒ `null`。
  String? takeSteer() => _steerQueue.isEmpty ? null : _steerQueue.removeFirst();

  /// 清空队列（run 收尾/取消/失败）。
  void clearSteer() => _steerQueue.clear();

  /// 取走**全部**剩余插话（run 收尾时用于"未消费项不得静默丢"的提示）。
  List<String> takeAllSteer() {
    if (_steerQueue.isEmpty) return const <String>[];
    final list = _steerQueue.toList(growable: false);
    _steerQueue.clear();
    return list;
  }

  /// 当前队列长度（测试/排障用）。
  int get steerQueueLength => _steerQueue.length;

  /// 当前在跑的取消令牌（`null` = 没有 run 在跑）。
  ///
  /// ## 为什么取消要「令牌 + 标志」两件
  ///
  /// `CancelToken.cancel()` 只让**框架**停下来；我们的 `_drive` 还需要知道
  /// "这是用户主动取消的"（而不是框架判定循环），才能给出正确措辞
  /// （"任务已取消"而不是"检测到循环"）。
  ///
  /// ## 2026-10-24：令牌**真的接上了**
  ///
  /// 之前这里只有一个从未被任何代码 await 的 `_interruptSignal` ——
  /// `agent.run(...)` 不传 `cancelToken` ⇒ 点"停止"只是置标志位，
  /// LLM 流与工具执行**照常跑完**（假取消）。现在令牌传进
  /// `HeraclesAgent.run(cancelToken:)`：框架在轮次边界检查它、
  /// dio 收到 cancel 会**立刻掐断**在途的流式请求 —— 真中断。
  /// App host starts its foreground service after the session id is known.
  /// Pure Dart tests/CLI leave this unset.
  Future<bool> Function(
    String sessionId,
    Future<bool> Function(String reason, {String? markerId}) cancelRun,
  )?
  foregroundRunStart;
  Future<Map<String, dynamic>?> Function(String sessionId)?
  foregroundTimeoutProbe;
  bool _cancelled = false;
  String? _cancelReason;
  String? _cancelMarkerId;

  /// 跑一轮。
  ///
  /// 返回的 `events` 是**广播流**（UI 与调试面板可同时听）。
  ///
  /// ## `attachments`（2026-10-23 补）
  ///
  /// 图片附件在这里被真正接上：先按**模型是否支持视觉**判断，再压缩编码成
  /// `ImagePart`，最后作为 `UserMessage` 的额外内容块传给后端。
  /// 之前这条链路在 `AgentBridge → executor → agent` 三处逐段断掉，
  /// 导致"模型明明能识图，App 里却完全看不到图"。
  Future<LocalRunHandle> run({
    required String request,
    String? sessionId,
    List<HAttachment> attachments = const [],
    String attachmentBlock = '',
  }) async {
    _cancelled = false;
    _cancelReason = null;
    _cancelMarkerId = null;
    final controller = StreamController<AgentEvent>.broadcast();

    // ★ 真取消的令牌（2026-10-24）：创建于 run 开始、传进 agent.run，
    //   cancel() 时框架在轮次边界停下 + dio 掐断在途流式请求。
    final cancelToken = CancelToken();

    // ★★ 2026-10-23（修「提问不可用」）：把本 run 的事件出口接到提问门禁上。
    //
    // 为什么必须在这里接：`AskGate` 由桥接层创建（它要持有它才能把用户的
    // 回答交回来），但**事件流是执行器在 run 里才建出来的** —— 门禁没有
    // `controller.add` 就发不出 `ask_user` 事件 ⇒ 弹窗永远不会出现。
    //
    // `attach` 不是必须的（测试/CLI 直接跑 executor 时没有 UI）：那种情况
    // `askUser` 会如实返回 null（"问不了"），不会挂 10 分钟。
    final gate = askGate;
    if (gate is LocalAskGate) gate.attach(controller.add);
    final deviceCommandCanceller = DeviceRunCommandCanceller();
    final phoneAutomation = DevicePhoneAutomationCapability();

    Future<bool> cancelForReason(String reason, {String? markerId}) async {
      if (_cancelled) return false;
      _cancelled = true;
      _cancelReason = reason;
      _cancelMarkerId = markerId;
      if (gate is LocalAskGate) gate.abort();
      await deviceCommandCanceller.cancelAll();
      cancelToken.cancel(
        reason == 'foreground_service_timeout' ? '后台服务达到系统运行时限' : '用户取消',
      );
      return true;
    }

    // ---- 会话 id **先解析**（2026-10-29：三作用域记忆的前置条件）----
    //
    // 设计稿 §3.5.3 第 1 步：sid 必须在 `HeraclesAgent` 构造**之前**拿到。
    // 会话私有记忆按 `(workspacePath, sid)` 寻址；旧顺序是反的（agent 构造在前、
    // sid 在 `_drive` 里才解析）⇒ 构造时根本拿不到会话作用域。
    //
    // 语义与旧 `_drive` 内联逻辑一致：没有 sid ⇒ 新建；有 sid ⇒ touch。
    final sid = await _resolveSessionId(sessionId, request);
    final timeoutMarker = await foregroundTimeoutProbe?.call(sid);
    final startForegroundRun = foregroundRunStart;
    // ★ 2026-12-02（用户报「退出前台就中断」）：
    // ★ 2026-12-02（用户报「退出前台就中断」）：前台服务启动失败时旧代码
    //   **静默**继续跑，用户切后台被系统冻结 ⇒ 看起来像任务自己断了。
    //   现在：重试一次；仍失败 ⇒ 如实告知（notice 事件 → UI toast）。
    var backgroundProtectionStarted = true;
    if (startForegroundRun != null) {
      backgroundProtectionStarted = await startBackgroundProtection(
        start: () => startForegroundRun(sid, cancelForReason),
        onUnprotected: (message) {
          if (kDebugMode) {
            debugPrint('HERC-FGS 后台保护未启动（系统拒绝前台服务）session=$sid');
          }
          controller.add(AgentEvent(
            type: AgentEvent.kAgentNotice,
            ts: DateTime.now().millisecondsSinceEpoch,
            message: message,
          ));
        },
      );
      if (backgroundProtectionStarted) {
        if (kDebugMode) {
          debugPrint('HERC-FGS 前台服务已启动 session=$sid');
        }
      }
    }

    // ---- 三作用域记忆服务（唯一的寻址/墓碑/淘汰/写队列实现）----
    //
    // 只注入「会话是否存在」这一个回调（第 3 步强校验用）：服务层不 import
    // SessionStore（避免与 App 服务层互相依赖），而这里本来就持有 sessionStore。
    final memoryService = ScopedMemoryService(
      hasSession: (ws, sid) {
        final sameWorkspace =
            ScopedMemoryService.normalizeWorkspacePath(ws) ==
            ScopedMemoryService.normalizeWorkspacePath(workspacePath);
        final store = sameWorkspace
            ? sessionStore
            : SessionStore(workspaceRoot: ws);
        return store.hasSession(sid);
      },
    );

    // ---- 能力组装（设备侧）----
    // ★ 沙箱执行面（2026-10-29）：**只有 App 内才注入**。
    //
    // 两个语义必须分清（backend 的路由靠它决定命令去哪跑）：
    //   · sandbox == null        ⇒ 「这个部署没有沙箱」⇒ 命令走手机 shell
    //   · sandbox 非 null 未就绪  ⇒ 「接了但没激活」  ⇒ **拒绝执行**
    //
    // App 内 Kotlin 桥已注册，所以注入；纯 Dart 测试 / CLI 走默认的 `false`。
    // 基础 rootfs 是内置的（离线、首次约 0.3 秒解包），不需要用户操作。
    //
    // ★ 记忆能力带**寻址**（2026-10-29）：workspace + 已解析的 sid。
    //   没有这个上下文，save_memory 就不知道写哪个作用域（旧实现写全局）。
    // ★ 搜索服务 endpoint（V0.4 F4，2026-11-02）：从安全存储读出来注入能力。
    //
    // 为什么在这里读而不是在 `buildDeviceCapabilities` 里读：那是**装配函数**
    // （纯同步、无 IO），在里面 await secure storage 会让它在测试里无法构造。
    //
    // 读不到（首次 / 存储异常）⇒ 传空串 ⇒ `web_search` 保持"未配置搜索服务"
    // 的**明确失败**（不是编个结果，也不是静默成功）。
    var searchEndpoint = '';
    ImageGenCapability? imageGen;
    VideoGenCapability? videoGen;
    GitHubPrClient? githubPr;
    if (capabilitiesForTest == null) {
      try {
        searchEndpoint = (await SearchConfigService().read()).endpoint;
      } catch (_) {
        // 存储损坏/被清 ⇒ 当没配置（run 不该因为搜索配置读不出来而失败）
        searchEndpoint = '';
      }
      try {
        final svc = ImageGenConfigService.instance;
        await svc.load();
        imageGen = svc.buildCapability(
          activeProvider: settings.effectiveProvider,
        );
      } catch (_) {
        imageGen = null;
      }
      try {
        final vsvc = VideoGenConfigService.instance;
        await vsvc.load();
        videoGen = vsvc.buildCapability(
          activeProvider: settings.effectiveProvider,
        );
      } catch (_) {
        videoGen = null;
      }
      try {
        final ghToken = (await GitHubAuth(clientId: '').readToken())?.trim() ?? '';
        if (ghToken.isNotEmpty) {
          githubPr = GitHubPrClient(token: ghToken);
        }
      } catch (_) {
        githubPr = null;
      }
    }
    final caps =
        capabilitiesForTest ??
        buildDeviceCapabilities(
          workspaceRoot: workspacePath,
          includeSandbox: true,
          memorySessionId: sid,
          memoryService: memoryService,
          searchEndpoint: searchEndpoint,
          imageGen: imageGen,
          settings: DeviceSettingsCapability(),
          browser: DeviceBrowserCapability(),
          githubPr: githubPr,
          videoGen: videoGen,
          processManager: LocalProcessManager(
            defaultWorkingDirectory: workspacePath,
          ),
          androidMedia: DeviceAndroidMediaCapability(),
          ecosystem: DeviceEcosystemCapability(workspaceRoot: workspacePath),
          sessionMemory:
              DeviceSessionMemoryCapability(workspaceRoot: workspacePath),
          commandCanceller: deviceCommandCanceller,
          phoneAutomation: phoneAutomation,
        );
    // ★ 2026-11-26（用户反馈「我不是操控手机的任务，小岛也会出现」）：
    //   **不再在 run 开始就无条件显示小岛**。
    //
    //   旧行为：每次 run 一启动就 showIsland ⇒ 纯聊天 / 写代码的任务也会在桌面上
    //   挂一个"等待中… 正在准备任务"的岛，没有任何信息量（那些任务用户就盯着 App）。
    //
    //   现在改为**懒激活**：由 `AgentBridge` 在事件流里看到第一次 `phone_ui`
    //   调用时才把小岛拉起来（见 `_ensureIslandForPhoneWork`）。这样：
    //   · 操控手机的任务：第一次点/滑/输入时岛出现，之后全程跟随；
    //   · 不碰手机的任务：全程没有岛；
    //   · 审批/提问卡片也只在"已经在操控手机"时才镜像上岛。

    // ---- 模型配置 ----
    final provider = settings.effectiveProvider!; // 调用方已校验非 null
    final config = BackendConfig(
      apiKey: provider.apiKey,
      modelName: provider.model,
      baseUrl: provider.baseUrl,
      // ★ 推理档位（2026-10-24 接线）：设置的 Off/Low/High/Max →
      //   provider 无关概念 → 框架 extra → OpenAI 轨的 reasoning_effort。
      //   auto 不下发（旧行为）；Anthropic/Responses 轨暂不生效（框架不读）。
      reasoningEffort: settings.reasoningLevel.reasoningEffort,
      // ★ 2026-11-05：单轮输出上限可配（上游对同一模型的限额不同；填 0 = 用契约默认）
      // ★ 2026-11-27：逐模型优先（用户在模型目录里给单个模型设过就用它）
      // ★ 2026-11-27：逐模型优先（用户在模型目录里给单个模型设过就用它）
      maxOutputTokens: provider.effectiveMaxOutputTokens > 0
          ? provider.effectiveMaxOutputTokens
          : ContractModel.maxOutputTokens,
      provider: switch (provider.protocol) {
        ProviderProtocol.anthropic => BackendProvider.anthropic,
        ProviderProtocol.openaiResponses => BackendProvider.openAiResponses,
        ProviderProtocol.openaiChat => BackendProvider.openAiCompatible,
      },
      // ★ 单窗口上限走全 App 单一口径 [effectiveContextWindow]
      //   （逐模型能力优先 —— 2026-10-29 修总数跳变：此前这里
      //   只读单值 contextLength，常为 0 → 掉 128K 契约默认，
      //   而用量抽屉读逐模型能力 1M，两处互相覆盖来回跳）。
      //   未知 ⇒ 契约默认值（压缩需要一个数，别拿 4K 压 1M）。
      modelWindowTokens: provider.effectiveContextWindow > 0
          ? provider.effectiveContextWindow
          : ContractModel.defaultWindowTokens,
    );
    // N2：上限与来源（context_updated 帧载荷；与 ContextUsage 口径一致）。
    // 存实例字段 —— _drive 里发帧要用（executor 每次 run 新建，无跨 run 串扰）。
    effectiveWindow = provider.effectiveContextWindow > 0
        ? provider.effectiveContextWindow
        : ContractModel.defaultWindowTokens;
    effectiveWindowSource = provider.effectiveContextWindow > 0
        ? '服务端上报'
        : '按契约默认值';

    // ---- 轮次上限 ----
    // `settings.maxTurns == 0` 的语义是"按后端自动"（UI 的 `kMaxTurnsOptions`）。
    final maxTurns = settings.maxTurns > 0
        ? settings.maxTurns
        : ContractAgent.maxTurns;

    // ---- 长期记忆（三作用域，2026-10-29 重写）----
    //
    // ## 旧实现的两个问题
    //
    // 1. 只读一份 App 全局 `memory.md`（没有作用域概念 ⇒ 别的项目的记忆会串进来）；
    // 2. 读失败只能当"没有记忆"（`read() → ''`，"空"与"错"同形）。
    //
    // ## 现在的读取（设计稿 §3.5.3 第 2 步）
    //
    // **并发读三处**（global / workspace / session），各自 900 ms 超时：
    // 失败 ⇒ 该段为空，**不阻断运行**（记忆是锦上添花，不是主链路）；
    // 但 global 段受设置开关 `memoryGlobalEnabled` 控制（关掉不读也不注入，
    // 数据保留）。
    //
    // 读到的三段原样交给 backend（`RunOptions.memory`）—— 排序/预算/渲染
    // 全在 backend 纯 Dart（`memory_prompt.dart`，有 `dart test` 覆盖），
    // 宿主只负责"读好数据"，不拼字符串（那会让预算与冲突裁决无从实现）。
    //
    // ## 为什么必须在 `HeraclesAgent` 构造之前
    //
    // `RunOptions.memory` 是构造参数；构造完再读就来不及了（要重建 agent）。
    // ---- 迁移触发点（设计稿 §3.7.2 步骤 0，2026-10-29）----
    //
    // App 启动后、**首轮记忆读取之前** best-effort 调一次 `memory.migrate`：
    // 旧单文件 `<externalFilesDir>/heracles/memory.md` → `memory/global.jsonl`
    // （备份 + 幂等 + 不丢条目，全在 Kotlin 侧）。
    //
    // 三条纪律：
    // 1. **一次性**（`runMemoryMigrationOnce` 内有进程内 bool）—— 不该每轮打通道；
    // 2. **不阻断**：超时 3 秒即放弃（失败只 debugPrint，绝不让迁移冻住首轮）；
    // 3. 失败 ⇒ 旧文件原样保留，读取仍走旧格式兼容解析（`memory.read` 兼容）。
    try {
      await runMemoryMigrationOnce().timeout(const Duration(seconds: 3));
    } catch (_) {
      // 迁移是增强：失败/超时都不该影响本轮对话。
    }

    final memoryContext = await _readMemoryContext(
      service: memoryService,
      sessionId: sid,
    );

    // ---- 工作区宪法（H4，2026-10-24 接通）----
    //
    // ## 修之前为什么模型对工作区"零感知"
    //
    // system prompt 只有静态默认提示 + 长期记忆。工作区里有没有说明文件
    // （构建命令、目录结构、项目约定）模型完全不知道，只能自己 list_files
    // 摸索 —— system_prompt.dart 的 KDoc 记录的"列文件跑 22 轮"事故，
    // 根因就是开场没有工作区上下文，当时只用提示词（停止条件）压住了症状。
    //
    // ## 现在的规则
    //
    // 按 AGENTS.md → CLAUDE.md → README.md 的顺序找**第一个存在的**，
    // 整段注入 system prompt（`RunOptions.systemPrompts`，位于默认提示之后、
    // 长期记忆之前 —— 两段都是"字节稳定"的，缓存前缀不受影响）。
    // 三个都不存在 ⇒ 不注入任何东西（行为与以前完全一致）。
    //
    // ## 失败不阻断（与记忆同一条纪律）
    //
    // 宪法是增强，不是主链路：读不到（文件不存在 / SAF 失败 / 通道超时）
    // 就当"没有宪法"继续跑。900ms 超时与记忆读取同款 —— 这条通道在
    // 真机上挂过（local_agent.dart 顶部的记忆读取注释）。
    //
    // ## 大小上限（ContractWorkspace.constitutionMaxChars = 20000）
    //
    // 超限**截断并明说** —— 用户要知道模型看到的是节选，不能静默。
    // ★ 2026-12-04（用户要求「AGENTS.md / SOUL.md 自动生成在根目录，
    //   不受工作区限制，任意工作区都能用」）：
    //
    // 两处历史问题一起修：
    // 1. 以前这里读的是**相对路径** `'AGENTS.md'` / `'SOUL.md'`，而
    //    `DeviceFs` 的契约是绝对 POSIX 路径 ⇒ 文件其实**从来没读到过**
    //    （只是失败被 catch 吞了）；现在一律拼绝对路径。
    // 2. 全局档案放在 App 私有根（`agent.root` 自动建模板），**每个工作区
    //    都注入**；工作区里另有 AGENTS.md / SOUL.md 时作为项目级补充。
    String? globalAgentsNote;
    String? constitutionNote;
    String? globalSoulNote;
    String? globalMemoryMdNote;
    String? soulNote;

    AgentDocsPaths? globalDocs;
    final docsService = const AgentDocsService();
    try {
      globalDocs =
          await docsService.ensure().timeout(const Duration(seconds: 2));
    } catch (_) {
      // 老原生 / 通道超时 ⇒ 退回「只有工作区档案」，不阻断运行。
      globalDocs = null;
    }

    if (globalDocs != null) {
      try {
        final text = await docsService
            .readText(globalDocs.agentsPath)
            .timeout(const Duration(milliseconds: 900));
        if (text != null && text.trim().isNotEmpty) {
          globalAgentsNote = buildGlobalAgentsNote(text);
        }
      } catch (_) {
        // 增强项：读不到就当没有全局约定。
      }
    }

    try {
      final ch = const DeviceChannelClient();
      for (final name in const ['AGENTS.md', 'CLAUDE.md', 'README.md']) {
        final raw = await ch
            .call('fs.readText', <String, Object?>{
              'path': _workspaceFilePath(workspacePath, name),
              'offsetLine': 1,
              'maxLines': 0,
            })
            .timeout(const Duration(milliseconds: 900));
        if (errorOf(raw) != null) continue; // 不存在/读不了 ⇒ 试下一个
        final text = ((raw['text'] as String?) ?? '').trim();
        if (text.isEmpty) continue;
        final cap = ContractWorkspace.constitutionMaxChars;
        final body = text.length <= cap
            ? text
            : '${text.substring(0, cap)}\n\n……（原文共 ${text.length} 字符，'
                  '已截断到前 $cap 字符）';
        constitutionNote =
            '## 工作区说明（来自 `$name`，项目自己的约定）\n\n'
            '$body\n\n'
            '（以上是项目在工作区里写的说明：构建命令、目录结构、约束等。'
            '若与用户当前指令冲突，以用户当前指令为准。）';
        break;
      }
    } catch (_) {
      // 保持 null（当作没有宪法）。
    }

    if (globalDocs != null) {
      try {
        final text = await docsService
            .readText(globalDocs.soulPath)
            .timeout(const Duration(milliseconds: 900));
        if (text != null && text.trim().isNotEmpty) {
          globalSoulNote = buildGlobalSoulNote(text);
        }
      } catch (_) {
        // 增强项：读不到就当没有全局自我档案。
      }
      try {
        final memText = await docsService
            .readText(globalDocs.memoryPath)
            .timeout(const Duration(milliseconds: 900));
        if (memText != null && memText.trim().isNotEmpty) {
          final clipped = memText.length > ContractWorkspace.constitutionMaxChars
              ? '${memText.substring(0, ContractWorkspace.constitutionMaxChars)}\n…（已截断）'
              : memText.trim();
          globalMemoryMdNote = '## 全局长期记忆（MEMORY.md）\n\n$clipped';
        }
      } catch (_) {
        // 增强项：读不到就当没有全局 MEMORY.md。
      }
    }

    // ★ 2026-11-26（用户要做 openclaw 式"agent 维护自己的人格/记忆文件"）：
    //   **工作区 SOUL.md** —— 由 agent 自己用 write_file 维护的那份。
    //   全局 SOUL.md 存在时，工作区这份是**项目级补充**；全局不存在时
    //   沿用旧行为（文件缺失就注入"你可以创建它"的说明）。
    String? workspaceSoul;
    try {
      final ch = const DeviceChannelClient();
      final raw = await ch
          .call('fs.readText', <String, Object?>{
            'path': _workspaceFilePath(workspacePath, 'SOUL.md'),
            'offsetLine': 1,
            'maxLines': 0,
          })
          .timeout(const Duration(milliseconds: 900));
      workspaceSoul = errorOf(raw) == null
          ? ((raw['text'] as String?) ?? '').trim()
          : '';
    } catch (_) {
      // 读不到 ⇒ 当作没有。
    }

    if (globalSoulNote == null) {
      // 没有全局档案：保留旧语义 —— 文件不存在也要告诉模型它可以创建。
      soulNote = buildSoulNote(workspaceSoul ?? '');
    } else if (workspaceSoul != null && workspaceSoul.isNotEmpty) {
      soulNote = buildSoulNote(workspaceSoul);
    } else {
      soulNote = null;
    }

    // ---- 工作区快照（F8 等价物，2026-10-24 接通）----
    //
    // ## 修的是什么
    //
    // 模型开场对工作区结构零感知（宪法是"人写的说明"，不是"目录长什么样"）
    // ⇒ 只能自己 list_files 摸索 —— system_prompt.dart 记录的"列文件跑 22 轮"
    // 事故的另一半根因。快照 = 一次 fs.list（递归、上限见契约）摊平成相对路径
    // 清单，随 system prompt 进场。
    //
    // ## 取舍
    //
    // · 跳过 .heracles/（会话存储目录，纯噪音）；
    // · 超限（截断）**如实标注**，模型要精查用 find_files；
    // · 内容随工作区变化 ⇒ 那一轮前缀重建（与宪法/记忆同一性质的税，记账不掩盖）。
    String? snapshotNote;
    // R2：词法检索注入（相关片段 + 出处）—— 建在快照之后
    String? ragNote;
    try {
      final raw = await const DeviceChannelClient()
          .call('fs.list', <String, Object?>{
            'path': workspacePath,
            'recursive': true,
            'maxEntries': ContractWorkspace.snapshotMaxEntries,
          })
          .timeout(const Duration(milliseconds: 1200));
      if (errorOf(raw) == null && (raw['entries'] is List)) {
        final lines = <String>[];
        for (final item in raw['entries'] as List) {
          if (item is! Map) continue;
          var p = (item['path'] ?? '').toString().replaceAll('\\', '/');
          final prefix = workspacePath.replaceAll('\\', '/');
          if (p.startsWith('$prefix/')) p = p.substring(prefix.length + 1);
          if (p.startsWith('./')) p = p.substring(2);
          if (p.isEmpty || p == '.') continue;
          if (p == '.heracles' || p.startsWith('.heracles/')) continue;
          final isDir = item['isDir'] == true;
          lines.add(isDir ? '$p/' : p);
        }
        if (lines.isNotEmpty) {
          final truncated = raw['truncated'] == true;
          snapshotNote =
              '## 工作区文件树（相对路径，共 ${lines.length} 项'
              '${truncated ? '，已截断' : ''})'
              '\n${lines.join('\n')}\n'
              '${truncated ? '（条目超过上限，未全部列出）' : ''}';

          // ★ R1-R3（2026-10-25，词法口径）：用快照清单建索引 + 按任务检索
          //   相关片段（正文命中 + 文件名加权）。预算硬上限，失败静默。
          try {
            final wsCaps = buildDeviceCapabilities(
              workspaceRoot: workspacePath,
            );
            final idx = WorkspaceIndex();
            await idx
                .build(wsCaps.workspace!, lines)
                .timeout(const Duration(seconds: 3));
            final hits = idx.search(request, maxResults: 3);
            if (hits.isNotEmpty) {
              final buf = StringBuffer('## 工作区相关片段（词法检索，带出处）\n');
              for (final h in hits) {
                buf.writeln('- ${h.render()}');
              }
              ragNote = buf.toString().trimRight();
            }
          } catch (_) {
            // 静默：检索是增强
          }
        }
      }
    } catch (_) {
      // 保持 null（当作没有快照）。
    }

    // ---- 图片附件 → 多模态输入（2026-10-23 接通）----
    //
    // ## 修之前发生了什么
    //
    // 用户上传图片后，模型完全看不到 —— 因为附件在**三处**逐段被丢掉：
    //   `AgentBridge.run(attachments:)` ❌ 收了没用
    //   `LocalAgentExecutor.run()`        ❌ 参数表里根本没有附件
    //   `HeraclesAgent.run()`             ❌ 只收 String，首轮硬编码纯文本
    //
    // ## 两个必须做对的地方
    //
    // 1. **能力判断**（[modelSupportsVision]）：纯文本模型收到图片块会 400
    //    或**静默忽略**。后者更糟 —— 用户以为模型看过图。所以不支持时
    //    **不塞图**，并把这个事实明说给用户。
    // 2. **压缩**（[prepareImageParts]）：手机照片 base64 后 4–7 MB，
    //    不压缩基本等于把这一轮发废。
    List<ImageInput>? images;
    final imageNotes = <String>[];
    if (attachments.isNotEmpty) {
      final imageCount = attachments.where((a) => a.isImage).length;
      final support = visionSupportOf(provider.model);
      if (imageCount > 0 && support == VisionSupport.no) {
        // 只有**明确知道**是纯文本模型才拦；"未知"照发（见 VisionSupport 注释）
        imageNotes.add(
          '当前模型「${provider.model}」是纯文本模型，$imageCount 张图片没有发送。'
          '（可切换到支持视觉的模型后再发一次）',
        );
      } else if (imageCount > 0) {
        try {
          final prepared = await prepareImageParts(attachments);
          if (prepared.images.isNotEmpty) images = prepared.images;
          imageNotes.addAll(prepared.notes);
        } catch (e) {
          // 图片是**增强**，不是主链路：处理不了就明说，别拖垮整轮
          imageNotes.add('图片处理失败：${e.runtimeType}。本轮按纯文本发送。');
        }
      }
    }

    // ---- ★ 2026-12-02（用户报「发送的 PDF 没有收到」）：非图片附件 → 文本块 ----
    //
    // 修之前：只有 `isImage` 的附件被接了线，PDF / 文本 / 二进制附件**被静默丢弃**，
    // 模型那边什么都收不到 —— 表现就是"发送了但没收到"。
    // 现在：文本直接内联；PDF/docx/xlsx/pptx 走 backend 的零依赖解析
    // （`readDocument`）提文本；实在读不出的记 note ⇒ `_requestForModel` 会
    // 提示模型"如实告知用户"，绝不静默。
    String attachmentBlock = '';
    if (attachments.isNotEmpty) {
      try {
        final ctx = await prepareAttachmentContext(attachments);
        attachmentBlock = ctx.block;
        imageNotes.addAll(ctx.notes);
      } catch (e) {
        imageNotes.add('附件处理失败：${e.runtimeType}。本轮附件内容没有发送。');
      }
    }

    // ---- ★ V0.4 T1-5（2026-11-02）：扫描用户技能（工作区 SKILL.md）----
    //
    // 扫描失败/没有技能 ⇒ 空列表（只有内置三技能，行为与旧版一致）。
    // 放在 buildAgent 之前：技能是构造期参数（与 systemPrompts 同理）。
    final userSkills = await _scanUserSkills(caps);
    final roleModels = resolveRoleModels(settings);
    final delegation = useSubAgentRuntime && settings.multiAgentEnabled
        ? await SubAgentHost.bind(sid, request, config, caps, sessionStore, provider.id, roleModels)
        : null;
    final remote = !useSubAgentRuntime && foregroundRunStart != null &&
            settings.multiAgentEnabled && Platform.isAndroid
        ? RemoteDelegation(sid, workspacePath, request)
        : null;

    final perfOpId = PerfBaselineTelemetry.instance.enabled
        ? 'main-${DateTime.now().microsecondsSinceEpoch}-${PerfBaselineTelemetry.instance.nextSeq()}'
        : '';

    // ---- ★ V0.4 自动续跑：agent 按轮构造（续跑轮追加"继续"内部说明）----
    //
    // 首轮 systemPrompts 与旧版**逐字节一致**（续跑说明为 null 不注入），
    // 因此前缀缓存不受影响；续跑轮才多一段。
    HeraclesAgent buildAgent({bool continuation = false, int round = 1}) =>
        HeraclesAgent(
          config: config,
          capabilities: caps,
          enableApkTools: false, // #01：APK 构建/逆向工具链未接线前不暴露给模型
          options: RunOptions(
            maxTurns: maxTurns,
            maxToolCalls: ContractAgent.maxToolCalls,
            // ★ 2026-11-06：压缩阈值可由 `/autocompact <0.05-0.95>` 覆盖（存 prefs）。
            // ★ 2026-11-06：阈值来自 /autocompact（桥里缓存的静态值，同步读）。
            compaction: CompactionConfig(
              autoCompactThreshold:
                  AgentBridge.autoCompactOverride ??
                  ContractCompaction.autoCompactThreshold,
              // ★ 上一次真实输入 token：新一轮开始时 backend 拿不到 usage，
              //   没有它压缩会被字符估算骗过去（真机 122% 却不压）。
              // 只认当前会话的值：别的会话的体积绝不许顶进来
              knownPromptTokens: AgentBridge.knownPromptTokensForActiveSession,
            ),
            // ★ 三作用域记忆（2026-10-29）：结构化传入，排序/预算/渲染在 backend。
            //   非空即优先（即使三段都空也不回落旧 memoryNote —— 旧字段已 @Deprecated）。
            memory: memoryContext,
            // ★ 插队发送（P0，2026-10-30）：轮结束取一条插话 ⇒ backend `_SteerHook`
            //   注入成 UserMessage；不打断在途流/工具。队列在本实例（每 run 一个）。
            takeSteerMessage: takeSteer,
            takeSubAgentSteer: takeSubAgentSteer,
            // ★ 静态前缀（2026-12-05 前缀缓存对齐，参考 Codex / DSH）：
            //   systemPrompts 只放跨轮字节稳定的静态段（AGENTS.md / SOUL.md）。
            //   易变的动态上下文（工作区文件树 snapshotNote、按任务检索片段 ragNote、
            //   自动续跑提示 continuationNote）改由当轮 UserMessage 尾部注入，
            //   避免每轮/每步改动 SystemMessage 导致整段历史前缀缓存失效。
            systemPrompts: [
              ?globalAgentsNote,
              ?constitutionNote,
              ?globalSoulNote,
              ?globalMemoryMdNote,
              ?soulNote,
              settings.modelOutputLanguage == AppLanguage.en
                  ? '## Output Language Preference\n\nPlease reply in English by default unless the user explicitly asks for another language in their message.'
                  : '## 输出语言偏好\n\n请默认使用简体中文回复用户，除非用户在具体消息中明确要求使用其他语言。',
            ],
            // ★ 审批档位（2026-10-24 接线）：从设置显式映射。
            //   backend 库默认 fullAccess（不拦，库没有 UI 可问）；
            //   App 是有 UI 的宿主，**必须**把用户选的档位传下去 ——
            //   拦截在 backend 的 `_ApprovalHook`，"问谁"在 [LocalAskGate]。
            // ★ 多智能体协作模式（2026-12-09）：由设置项控制，开启时挂载
            //   researcher（只读）/ coder / reviewer / worker 专职子代理与真并行 spawn_agents。
            enableSubAgents: settings.multiAgentEnabled,
            delegationHandler: delegation?.handle ?? remote?.handle,
            subAgentConfigs: roleModels.map((role, selected) => MapEntry(role, selected.config)),
            maxSubAgentDepth: settings.effectiveSubAgentMaxDepth,
            maxParallelSubAgents: settings.effectiveSubAgentMaxParallel,
            // ★ 内置技能（S1/S2，2026-10-24）：目录常驻（每条一行），
            //   模型按任务用 activate_skills 按需加载全文。
            enableSkills: true,
            // ★ V0.4 T1-5（2026-11-02）：用户技能（扫描工作区 SKILL.md 得到；
            //   空 = 只有内置三技能，行为与旧版一致）。
            userSkills: userSkills,
            approvalMode: switch (settings.permission) {
              PermissionMode.manual => ApprovalMode.manual,
              PermissionMode.workspaceAuto => ApprovalMode.workspaceAuto,
              PermissionMode.fullAccess => ApprovalMode.fullAccess,
            },
            // ★ V3.1 Stage 09 (C02)：移除无条件开启 —— 额外记忆提炼必须由显式开关控制，
            //   关闭时发起 0 次提炼模型请求，避免隐性扣费与尾段等待；开启后仍走 workspace 作用域。
            autoExtract: LocalAgentExecutor.autoExtractEnabled,
            onPerfStage: PerfBaselineTelemetry.instance.enabled
                ? (stage, {durationMs, count}) {
                    PerfBaselineTelemetry.instance.recordMemoryExtractStage(
                      operationId: perfOpId,
                      stage: stage,
                      durationMs: durationMs,
                      factsCount: count,
                    );
                  }
                : null,
          ),
          askGate: gate,
          client: clientForTest, // 测试缝（生产 null ⇒ 用 config 建真实 client）
        );

    final tr = _Translator(controller.add);
    tr.sessionId = sid;
    final initialEvents = <AgentEvent>[];
    String? initialTimeoutMarkerId;
    var initialTimeoutMarkerPersisted = false;
    if (timeoutMarker != null) {
      initialTimeoutMarkerId = timeoutMarker['id'] as String?;
      final checkpoint = await _lastCheckpointOf(sid);
      final rows = await sessionStore.loadMessages(sid, limit: 0);
      final hasCheckpoint = checkpoint.isNotEmpty;
      final pendingTool =
          hasCheckpoint &&
          hasUnmatchedToolCallsAfterCheckpoint(rows, checkpoint);
      final canContinue = hasCheckpoint && !pendingTool;
      final errorSummary = !hasCheckpoint
          ? 'Android 后台运行时限已到；上次任务没有可用检查点，无法自动继续。'
          : pendingTool
          ? '后台服务超时前存在未完成工具调用；请检查副作用后再决定是否继续。'
          : 'Android 前台服务达到系统时限，上次任务已暂停。';
      if (initialTimeoutMarkerId != null && initialTimeoutMarkerId.isNotEmpty) {
        initialTimeoutMarkerPersisted = await _appendForegroundTimeoutRow(
          sid: sid,
          markerId: initialTimeoutMarkerId,
          summary: errorSummary,
          existingRows: rows,
        );
      }
      final payload = <String, Object?>{
        'reason': 'foreground_service_timeout',
        'round': (checkpoint['round'] as num?)?.toInt() ?? 0,
        'maxRounds': ContractRunContinue.autoMaxRounds,
        'tokensSpent': (checkpoint['tokens'] as num?)?.toInt() ?? 0,
        'tokensLimit': ContractRunContinue.runTokenLimit,
        'canContinue': canContinue,
        'changedFiles': const <String>[],
        'errorSummary': errorSummary,
      };
      initialEvents.add(
        AgentEvent(
          type: AgentEvent.kRunStopped,
          ts: DateTime.now().millisecondsSinceEpoch,
          raw: jsonEncode(payload),
          runStopReason: 'foreground_service_timeout',
          runStopRound: payload['round'] as int,
          runStopMaxRounds: ContractRunContinue.autoMaxRounds,
          runStopTokensSpent: payload['tokensSpent'] as int,
          runStopTokensLimit: ContractRunContinue.runTokenLimit,
          runStopCanContinue: canContinue,
          runStopErrorSummary: errorSummary,
        ),
      );
    }
    if (!backgroundProtectionStarted) {
      initialEvents.add(
        AgentEvent(
          type: AgentEvent.kBlocked,
          ts: DateTime.now().millisecondsSinceEpoch,
          tool: 'foreground_service',
          reason: '聊天任务仍会在前台继续；Android 后台保护未能启动，切到后台可能中断。',
        ),
      );
    }

    // ---- ★ V0.4 T0-2（2026-11-02）：上次 run 被系统停止 ⇒ 如实提示 ----
    //
    // 前台服务被系统杀掉时写了 `process_killed` 标记；这里在**新 run 开始时**
    // 读一次并：
    //   ① 发 `run_stopped(process_killed)`（canContinue=true）让 UI 显示
    //      "上次任务被系统停止，可从进度继续"——**不假装它还在跑**；
    //   ② 清标记（避免每次打开都提示）。
    // 读不到（旧 APK/通道缺失）⇒ 完全无行为（不影响主链路）。
    unawaited(_reportProcessKilledIfAny(tr));

    final turnContextBlock = [
      if (delegation != null)
        ?await delegation.store.activeContext(sid, sessionStore.workspaceRoot),
      if (remote != null) ?await remote.activeContext(),
      ?snapshotNote,
      ?ragNote,
      if (extraContextBlock.trim().isNotEmpty) extraContextBlock.trim(),
    ].join('\n\n');

    if (perfOpId.isNotEmpty) {
      PerfBaselineTelemetry.instance.recordRequestStart(
        operationId: perfOpId,
        engine: 'main',
        autoExtractEnabled: LocalAgentExecutor.autoExtractEnabled,
      );
    }

    // ---- 真正驱动（不 await，让 events 先被订阅）----
    final done = _driveWithAutoContinue(
      buildAgent: buildAgent,
      tr: tr,
      request: request,
      sid: sid, // 2026-10-29：sid 已在构造前解析（记忆寻址的前置条件）
      controller: controller,
      images: images,
      imageNotes: imageNotes,
      attachments: attachments,
      attachmentBlock: attachmentBlock,
      contextBlock: turnContextBlock,
      cancelToken: cancelToken,
    ).then((result) async {
      if (perfOpId.isNotEmpty) {
        PerfBaselineTelemetry.instance.recordRunEnd(
          operationId: perfOpId,
          ok: result.failureReason == null && !result.cancelled,
          cancelled: result.cancelled,
        );
      }
      if (delegation != null) {
        await SubAgentHost.afterTurn(delegation, cancelled: result.cancelled);
      }
      if (remote != null) await remote.afterTurn(cancelled: result.cancelled);
      return result;
    });

    return LocalRunHandle(
      events: controller.stream,
      result: done,
      sessionId: sid,
      initialEvents: initialEvents,
      initialTimeoutMarkerId: initialTimeoutMarkerId,
      initialTimeoutMarkerPersisted: initialTimeoutMarkerPersisted,
      // 插队发送：桥接层 `interruptRun` 用它把用户插话放进本轮队列。
      enqueueSteer: steerEnqueue,
      enqueueSubAgentSteer: enqueueSubAgentSteerMessage,
      cancel: () => cancelForReason('user_cancel'),
      cancelWithReason: cancelForReason,
    );
  }

  /// 本轮**送给模型**的请求文本：用户原话 + 附件提示（如果有）。
  ///
  /// ## 为什么提示只加在这里，不加进 `request` 本身
  ///
  /// `request` 同时是**落盘的用户消息**（会话 `.jsonl` 的 `role:"user"` 行，
  /// 也是界面上那个气泡）。把"图片被跳过"这类系统提示写进去，用户会看到
  /// 自己的话被改写了 —— 那是绝对不能做的。
  ///
  /// 所以：**模型看到的是"原话 + 提示"，会话里存的是原话**。
  /// 提示用方括号独立成段，并明确写出"不要复述这段元信息"，
  /// 避免模型把它当成用户问题的一部分来回答。
  /// 解析/创建本轮会话 id（2026-10-29：**必须在 agent 构造之前**调用）。
  ///
  /// 以前这段逻辑在 `_drive` 里（agent 构造之后）—— 会话私有记忆按
  /// `(workspacePath, sid)` 寻址，构造后再解析就来不及了。
  ///
  /// 语义与旧内联逻辑一致：无 sid ⇒ 新建（标题取本轮请求）；有 sid ⇒ touch
  /// （刷新 `updatedAt`，让会话列表按"最后活动时间"排序）。
  Future<String> _resolveSessionId(String? sessionId, String request) async {
    final existing = sessionId?.trim() ?? '';
    if (existing.isEmpty) {
      return sessionStore.createSession(_titleOf(request));
    }
    await sessionStore.touchSession(existing);
    return existing;
  }

  /// **并发读三作用域记忆**（设计稿 §3.5.3 第 2 步）。
  ///
  /// ## 三条纪律
  ///
  /// 1. **并发**：三段互不依赖，串行会让首字延迟翻三倍；
  /// 2. **各自 900 ms 超时**：真机实测过通道调用"永不返回"会导致整个 run
  ///    一个事件都发不出来（旧 `memoryNote` 注释记的冻死事故）—— 记忆是
  ///    锦上添花，**绝不能冻住主链路**；超时/失败 ⇒ 该段为空；
  /// 3. **global 受设置开关控制**：`memoryGlobalEnabled == false` ⇒ 不读也不
  ///    注入（数据保留；存储与注入解耦）。
  ///
  /// 读到的是结构化三段（[ScopedMemoryEntry] → backend [MemoryRecord]）：
  /// 排序/预算/冲突裁决全在 backend，宿主编排层**不拼字符串**。
  ///
  /// ⚠️ `settings.memoryPooling` 当前只持久化、**未接线**（默认 false，
  /// 开启不改变行为；池化需要按 `(scope,scopeId)` 的强校验缓存，留给后续）。
  Future<MemoryContext> _readMemoryContext({
    required ScopedMemoryService service,
    required String sessionId,
    int timeoutMs = 900,
  }) {
    final ws =
        ScopedMemoryService.normalizeWorkspacePath(workspacePath) ??
        workspacePath;
    return _buildMemoryContext(
      (scope, sid) async {
        final r = await service.read(
          MemoryAddress(
            scope: scope,
            sessionId: scope == MemoryScope.session ? sid : null,
            workspacePath: scope == MemoryScope.global ? null : ws,
          ),
        );
        return r.entries;
      },
      sessionId: sessionId,
      timeoutMs: timeoutMs,
    );
  }

  /// **测试缝**：不碰通道地构造三作用域记忆上下文（端到端探针用）。
  ///
  /// 生产路径 [run] 用 [_readMemoryContext]（读真的 service）；探针用这个
  /// 注入假读取函数，验证的正是本类的编排逻辑：三 scope 并发、各自超时、
  /// global 开关、`ScopedMemoryEntry → MemoryRecord` 转换。**不复制任何
  /// 业务规则**（排序/预算/渲染仍在 backend）。
  Future<MemoryContext> memoryContextForTest({
    required Future<List<ScopedMemoryEntry>> Function(
      MemoryScope scope,
      String? sid,
    )
    read,
    required String sessionId,
    int timeoutMs = 900,
  }) => _buildMemoryContext(read, sessionId: sessionId, timeoutMs: timeoutMs);

  /// 并发读取各作用域记忆并组装为 `MemoryContext`。
  Future<MemoryContext> _buildMemoryContext(
    Future<List<ScopedMemoryEntry>> Function(MemoryScope scope, String? sid)
    read, {
    required String sessionId,
    int timeoutMs = 900,
  }) async {
    final globalEnabled = settings.memoryGlobalEnabled;

    Future<List<ScopedMemoryEntry>> readOne(
      MemoryScope scope, {
      String? sid,
    }) async {
      try {
        return await read(
          scope,
          sid,
        ).timeout(Duration(milliseconds: timeoutMs));
      } catch (_) {
        // 该段为空，不阻断（错误排障靠 service 自己的日志；不打印正文）。
        return const <ScopedMemoryEntry>[];
      }
    }

    final results = await Future.wait(<Future<List<ScopedMemoryEntry>>>[
      if (globalEnabled)
        readOne(MemoryScope.global)
      else
        Future<List<ScopedMemoryEntry>>.value(const <ScopedMemoryEntry>[]),
      readOne(MemoryScope.workspace),
      readOne(MemoryScope.session, sid: sessionId),
    ]);

    List<MemoryRecord> recordsOf(List<ScopedMemoryEntry> list) =>
        list.map((e) => e.toRecord()).toList(growable: false);

    return MemoryContext(
      global: recordsOf(results[0]),
      workspace: recordsOf(results[1]),
      session: recordsOf(results[2]),
      globalEnabled: globalEnabled,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// **把 gate 缓冲的决策日志落盘**（2026-10-29；`_drive` 是唯一写者）。
  ///
  /// 只在 [gate] 是 [LocalAskGate] 时生效（其它 `AskGate` 实现没有缓冲协议）。
  /// 每条单独 try/catch：一条写失败不能拖垮后面的决策记账，更不能让 run 失败
  /// —— 决定已经生效（工具已放行/已拒绝），记账是**事后事实**，不是前置条件。
  Future<void> _drainDecisionJournal(AskGate? gate, String sid) async {
    if (gate is! LocalAskGate) return;
    final rows = gate.takeJournal();
    for (final row in rows) {
      try {
        await sessionStore.appendMessage(sid, row);
      } catch (_) {
        // 静默：见方法注释。
      }
    }
  }

  /// 组装本轮发送给模型的请求文本（含附件正文、动态上下文与运行提示）。
  String _requestForModel(
    String request,
    List<String> imageNotes,
    String attachmentBlock, {
    String contextBlock = '',
  }) =>
      // 组装规则提到 [composeModelRequest]（纯函数、有单测）：
      // 附件正文紧跟请求、动态上下文放其后、运行提示放尾部、没有附加内容时逐字节原样返回。
      composeModelRequest(
        request,
        attachmentBlock: attachmentBlock,
        contextBlock: contextBlock,
        notes: imageNotes,
      );

  /// 执行体：把 `HeraclesAgent.run()` 的事件逐条翻译并落盘。
  /// **带自动续跑的驱动**（V0.4）：`auto` 模式在未完成任务时自动再跑一轮。
  ///
  /// ## 循环条件（只有 `auto` 会循环）
  ///
  /// 每轮 `_drive` 返回 `AgentRunResult`；这里只看**还要不要下一轮**：
  /// 取消/失败/完成/非 auto/到上限 ⇒ 停。
  ///
  /// `ask` 不循环（每轮发 `run_stopped` 等用户点"继续"，由 UI 再发一次 run）。
  /// 续跑轮：`continuation=true`（**不写 user 行**）+ 内部说明注入 system 提示。
  Future<AgentRunResult> _driveWithAutoContinue({
    required HeraclesAgent Function({bool continuation, int round}) buildAgent,
    required _Translator tr,
    required String request,
    required String sid,
    required StreamController<AgentEvent> controller,
    List<ImageInput>? images,
    List<String> imageNotes = const [],
    List<HAttachment> attachments = const [],
    String attachmentBlock = '',
    String contextBlock = '',
    CancelToken? cancelToken,
  }) async {
    final mode = await _readContinueMode();
    final maxRounds = mode == 'auto' ? ContractRunContinue.autoMaxRounds : 1;
    AgentRunResult? last;
    for (var round = 1; round <= maxRounds; round++) {
      final agent = buildAgent(continuation: round > 1, round: round);
      final roundContext = round == 1
          ? contextBlock
          : continuationNoteStatic(round);
      last = await _drive(
        agent,
        tr,
        request,
        sid,
        controller,
        images: images,
        imageNotes: imageNotes,
        attachments: attachments,
        attachmentBlock: attachmentBlock,
        contextBlock: roundContext,
        cancelToken: cancelToken,
        continuation: round > 1,
        continuationRound: round,
      );
      if (_cancelled || last.cancelled) break;
      if (last.stopReason == '运行失败') break;
      if (mode != 'auto') break;
      if (round >= maxRounds) break;
      if (last.stopReason == '已给出最终回答') break;
    }
    return last ??
        const AgentRunResult(
          stopReason: '未执行',
          finalText: '',
          turns: <AgentTurn>[],
          totalCachedTokens: 0,
          totalPromptTokens: 0,
          totalOutputTokens: 0,
          steadyHitRate: null,
          changeFiles: null,
          taskWallMs: 0,
          sessionId: null,
          cancelled: false,
        );
  }

  /// 执行单轮 agent 运行：回填历史、翻译事件流、落盘消息并生成运行结果。
  Future<AgentRunResult> _drive(
    HeraclesAgent agent,
    _Translator tr,
    String request,
    String sid,
    StreamController<AgentEvent> controller, {
    List<ImageInput>? images,
    List<String> imageNotes = const [],
    List<HAttachment> attachments = const [],
    String attachmentBlock = '',
    String contextBlock = '',
    CancelToken? cancelToken,

    /// **V0.4 自动续跑的第 N 轮**（`true` ⇒ 不落盘用户消息）。
    ///
    /// 续跑是宿主自动发起的，不是用户说的；写一条 user 行等于**伪造历史**
    /// （回放时用户会看到自己没说过的话）。改为把"继续上次未完成的任务"
    /// 作为内部说明注入 system 提示。
    bool continuation = false,

    /// 续跑轮次（1 = 首轮；>1 = 自动续跑第 N 轮）。
    int continuationRound = 1,
  }) async {
    final sw = Stopwatch()..start();

    // 会话 id 已在 `run()` 里解析（2026-10-29：记忆寻址的前置条件）——
    // 这里不再创建/touch，避免"构造前解析一次、这里又建一次"的双写。

    // ---- 跨轮记忆：读会话历史（2026-10-23 修）----
    //
    // ★★ **必须在下面"用户消息落盘"之前读** ★★
    //
    // 落盘之后读，就会读到本轮刚写进去的那条 user 行 ⇒ 模型看到
    // **同一条用户消息出现两遍**（历史里一遍 + 本轮 request 一遍）。
    // 顺序就是正确性，所以这两步紧邻、且读在前。
    //
    // ## 修之前为什么"模型记不住上一轮"
    //
    // 每次 run 都 `new HeraclesAgent(...)`，而它的 `_state` 是 `??=`
    // 初始化 ⇒ 每个实例都从**空历史**开始。加上这里从来没读过会话文件，
    // 模型看不到上一轮的 user/assistant —— 表现是"它忘了刚才在聊什么"，
    // 顺带让前缀缓存几乎全不命中（真机 1%）。
    //
    // ## 读失败怎么办
    //
    // **不阻断运行**：历史读不到只意味着"这轮没有记忆"，任务本身还能做。
    // 所以当空历史处理 —— 最差退化回旧行为（不会崩、不会假装有记忆）。
    // （`SessionStore.loadMessages` 自身把人话原因放进返回值、不抛；
    //   这里兜的是意料之外的异常。）
    //
    // ## 为什么用 `var` 不写显式类型
    //
    // `LLMMessage` 属于 `dart_agent_core`，而那个包在 `app/pubspec.yaml` 里
    // 只是**传递依赖**（app 只依赖 `heracles_backend`）。写显式类型就得
    // `import 'package:dart_agent_core/...'` ⇒ 触发
    // `depend_on_referenced_packages`，并把"谁的依赖谁负责"这条边界糊掉。
    // 让编译器从 `sessionRowsToHistory` 的返回值推导即可。
    var history = sessionRowsToHistory(const <Map<String, dynamic>>[]);
    var unfinishedPlan = const <HeraclesPlanStep>[];
    var historyLoadFailed = false;
    try {
      // ★ 2026-12-02（用户报「上一轮对话直接忘记，说继续却先去翻记忆文件」）：
      //   这条路径原来有两个脆弱点，任一命中都会让**历史静默变成空**：
      //   ① `loadMessages(sid)` 不传 limit ⇒ 走"读全文"，长会话（>1MB）要走
      //      文件尾部回退，真机上经常超过 1.8s；
      //   ② 超时后 `catch (_)` 直接留空历史 —— 模型醒来等于失忆。
      //   现在：**只读尾部固定条数**（回填上限本来就只有 40 条，读 300 行足够），
      //   超时放宽到 4s，并**重试一次**；仍失败则记一条 note 让模型如实告知。
      final rows = await _loadHistoryRows(sid);
      history = sessionRowsToHistory(rows, dropLastUserIfMatches: request);
      unfinishedPlan = _unfinishedPlanFromRows(rows);
    } catch (_) {
      // 保持空历史，但**不再沉默**：下面的 note 会随请求一起发给模型。
      historyLoadFailed = true;
    }
    if (historyLoadFailed) {
      imageNotes.add(
        '本轮没能读到上一轮对话（会话历史读取失败/超时）。'
        '如果用户说"继续"，请先问一句上一轮做到哪了，不要凭空重做。',
      );
    }

    // 用户消息先落盘（与旧 Kotlin 的顺序一致：用户消息先于一切）
    // ★ V0.4：**续跑不落用户消息**（continuation=true 跳过）—— 续跑不是用户说的。
    // ★ 附件结构化落盘（2026-10-29）：path/name/kind —— 读回时
    //   气泡能把图片渲染成图。只增字段，老版本读到会原样保留
    //   （_normalizeEntry 未知键透传），不破坏兼容。
    if (!continuation) {
      await sessionStore.appendMessage(sid, {
        'role': 'user',
        'text': request,
        if (attachments.isNotEmpty)
          'attachments': attachments
              .map(
                (a) => <String, dynamic>{
                  'path': a.path,
                  'name': a.name,
                  'kind': a.kind.name,
                },
              )
              .toList(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
    }

    tr.sessionId = sid;

    /// 待配对的工具调用：`工具名 → [(参数, 发起时轮次), …]`（桶内 FIFO）。
    ///
    /// ## 为什么必须带上"发起时轮次"
    ///
    /// UI 用 `_toolKey(index, tool, args)` 配对 start/finish。框架是
    /// **发起工具 → 进下一轮 → 工具才回结果**，等结果回来时翻译器的
    /// `_turn` 已经变了 ⇒ 若不记住发起时的轮次，卡片会永远停在"执行中"
    /// （真机复现：`正在查看目录文件 执行中`，而落盘日志是 `succeeded`）。
    ///
    /// ## 为什么按"工具名分桶 + 桶内 FIFO"
    ///
    /// 框架可能 `Future.wait` **并行**跑同名工具（例如同时读两个文件），
    /// 按名字存单个值会互相覆盖（旧实现"耗时按名字配对"就是这个形状的 bug）。
    /// 2026-10-29（D6）：桶里额外记 `surface`/`command`（工具**请求时**的
    /// 执行面预判与实际命令）—— 完成事件只带 metadata，命令要从发起时留存，
    /// 否则历史命令卡只能拿到 args（回放时还得再猜一次）。
    final pendingArgs =
        <
          String,
          List<
            ({
              Map<String, dynamic> args,
              String id,
              int turn,
              String? surface,
              String? command,
            })
          >
        >{};

    var failed = false;
    var cancelled = false;
    var runStoppedEventSeen = false;
    String? failureMessage;
    var finalText = '';

    /// 本轮**总轮数**（`HeraclesFinished.turns`）—— 会话用量汇总用。
    ///
    /// `null` = run 没有正常收尾（取消/异常），此时退化为 `tr.currentTurn`。
    int? finishedTurns;

    // ---- 计划终态（B8 P0，2026-10-30）----
    //
    // `HeraclesPlanClosed` 只在**本轮有过计划**时才会来（backend 保证）。
    // 到达时：①翻译成 `AgentEvent.kPlanClosed` 给 UI；②把终态先存下来，
    // 收尾时在 assistant 行**之前**追加一条**最终 plan 行**（带 reachedGoal/
    // closedReason），让"重开会话"也能看出计划是达成还是被打断。
    //
    // 单写者：这里只在 `_drive` 的事件循环/收尾区写，`appendMessage` 逐条 await
    // —— 并发闸语义不变（与既有 plan 行/step 行同一串行链）。
    List<Map<String, dynamic>> lastPlanSteps = const <Map<String, dynamic>>[];
    bool? planClosedReachedGoal;
    String? planClosedReason;

    /// plan 行 JSON 形状（与既有 role:"plan" 行一致；只增两个终态字段）。
    ///
    /// 旧行没有 `reachedGoal`/`closedReason` ⇒ 读方按 null（未知）处理，
    /// 不需要重写历史文件（append-only 纪律）。
    Map<String, dynamic> planRow({
      required List<Map<String, dynamic>> steps,
      bool? reachedGoal,
      String? closedReason,
    }) => <String, dynamic>{
      'role': 'plan',
      'steps': steps,
      'ts': DateTime.now().millisecondsSinceEpoch,
      // ★ 只增字段：已知终态才写键（旧行/未收尾行没有 = null）。
      'reachedGoal': ?reachedGoal,
      if (closedReason != null && closedReason.isNotEmpty)
        'closedReason': closedReason,
    };

    // ★ 变更聚合（2026-10-22，用户要求对齐参考界面的"已编辑 N 个文件"卡片）
    //
    // 数字来源是**工具结果里的 diff**（`diffStatOf`），不是模型自报 ——
    // 自报会撒谎，diff 不会。写类工具按**相对路径**聚合（同一文件改两次
    // 合并成一行，增删相加）。
    final changes = <String, ({int added, int removed})>{};
    const writeTools = {
      'write_file',
      'edit',
      'apply_patch',
      'mkdir',
      'delete_path',
      'move_path',
      'copy_path',
    };

    // ---- ★ V0.4 进展快照（2026-11-02）----
    //
    // 每个工具完成时采样（改动文件签名 + 最近失败输出的错误签名 + 输出里的测试数），
    // 与上一帧比：没变化就累加 streak；连续 2 轮 ⇒ 收尾判 `no_progress`。
    // **拿不到的信号留 null，绝不编数**（见 backend `progress_snapshot.dart`）。
    ProgressSnapshot? lastProgress;
    int noProgressStreak = 0;
    String? lastErrorOutput;

    try {
      // ★ 跨轮记忆在这里生效：`history` 成为 state 的开头，
      //   本轮 `request` 由框架追加在其**之后**（append-only，前缀缓存靠它）。
      //
      // ★ 图片与附件提示：`images` 进 `UserMessage` 的多模态内容块；
      //   `imageNotes` **只加给模型这一轮**（提示它"有图没发出去/被跳过"），
      //   不写进会话文件 —— 用户气泡必须保持他自己打的原话。
      await for (final ev in agent.run(
        _requestForModel(
          request,
          imageNotes,
          attachmentBlock,
          contextBlock: contextBlock,
        ),
        history: history,
        images: images,
        initialPlan: unfinishedPlan.isEmpty ? null : unfinishedPlan,
        cancelToken: cancelToken,
      )) {
        // ★ 2026-10-29（JSONL 记账）：**每个事件处理之前** drain 一次。
        //
        // `LocalAskGate` 只把审批/提问决策 push 进缓冲（gate 内绝不 await
        // append —— 那会拖慢决定生效、还会撞 appendMessage 的并发闸）；
        // `_drive` 是**唯一写者**：在这里落盘，能保证
        // · approval 行排在它对应的 tool 行**之前**（决策先于执行结果）；
        // · ask 行与工具行/步骤行保持事件到达顺序。
        await _drainDecisionJournal(askGate, sid);
        switch (ev) {
          case HeraclesThoughtDelta(:final delta):
            PerfBaselineTelemetry.instance.recordTokenDelta(
              channel: 'reasoning',
              charLength: delta.length,
              stepId: 'turn-${tr.currentTurn}',
            );
            tr.thought(delta);
          case HeraclesTextDelta(:final delta):
            PerfBaselineTelemetry.instance.recordTokenDelta(
              channel: 'text',
              charLength: delta.length,
              stepId: 'turn-${tr.currentTurn}',
            );
            tr.text(delta);
          case HeraclesRetrying(:final reason):
            tr.retrying(reason);
          case HeraclesTurnUsage(
            :final promptTokens,
            :final outputTokens,
            :final cachedTokens,
          ):
            // 逐轮用量（provider 真实上报）—— 顶栏命中率 / 侧栏 / 本次用量的数据源
            tr.usage(
              prompt: promptTokens,
              output: outputTokens,
              cached: cachedTokens,
            );
            // ★ N2（2026-10-24）：每轮随用量发一帧分项统计（环图数据源）。
            //   估算与压缩器同源（口径稳定）；limit = 用户配置的窗口。
            try {
              tr.contextUpdated(
                agent.contextBreakdown(),
                limit: effectiveWindow,
                limitSource: effectiveWindowSource,
              );
            } catch (_) {
              // 构不成统计（还没跑过/异常）就不发 —— 前端沿用上一帧。
            }
          case HeraclesToolRequested(
            :final toolName,
            :final arguments,
            :final id,
            :final surface,
            :final command,
          ):
            tr.toolRequested(
              toolName,
              arguments,
              surface: surface,
              command: command,
            );
            (pendingArgs[toolName] ??=
                    <
                      ({
                        Map<String, dynamic> args,
                        String id,
                        int turn,
                        String? surface,
                        String? command,
                      })
                    >[])
                .add((
                  args: arguments,
                  turn: tr.currentTurn,
                  id: id,
                  surface: surface,
                  command: command,
                ));
            // ★ 工具调用行落盘（2026-10-24）：发起时写 `tool_call` 行、
            //   带框架调用 id —— 历史回填靠它与结果行配对，重建
            //   ModelMessage(functionCalls) + FunctionExecutionResultMessage
            //   （session_history.dart 取舍①）。id 为空（provider 没给）
            //   就不写：回填对它退回旧行为（跳过），不会产生半批。
            if (id.isNotEmpty) {
              await sessionStore.appendMessage(sid, {
                'role': 'tool_call',
                'id': id,
                'tool': toolName,
                'args': arguments,
                'ts': DateTime.now().millisecondsSinceEpoch,
              });
            }
          case HeraclesToolFinished(
            :final toolName,
            :final isError,
            :final output,
            :final durationMs,
            :final metadata,
            :final id,
          ):
            final bucket = pendingArgs[toolName];
            final pending = (bucket != null && bucket.isNotEmpty)
                ? bucket.removeAt(0)
                : null;
            final args = pending?.args ?? const <String, dynamic>{};
            tr.toolFinished(
              toolName,
              args,
              isError,
              output,
              durationMs,
              turn: pending?.turn,
              metadata: metadata,
            );
            PerfBaselineTelemetry.instance.recordToolFinished(
              toolName: toolName,
              durationMs: durationMs,
              outputChars: output.length,
              isError: isError,
            );
            // 本轮用量 + 工具信息齐了 ⇒ 结清成一条 AgentTurn
            tr.settleTurn();
            // 写类工具且成功 ⇒ 计入变更报告（失败不计：什么都没改）
            if (!isError && writeTools.contains(toolName)) {
              // ★ 与工具卡片同一套取数逻辑（`_stat`）：
              //   结果里有 diff 就用 diff（权威），没有才退回按参数估算
              //   （`content` 的行数 / `new_string`-`old_string`）。
              //   真机教训：只用 `diffStatOf(output)` 时 write_file 的
              //   结果没有 diff 正文 ⇒ 卡片算出 +0 −0（假数字）。
              final strArgs = args.map((k, v) => MapEntry(k, v.toString()));
              final fromResult = diffStatOf(output);
              final stat = fromResult.isDiff
                  ? fromResult
                  : estimatedDiffStatOf(strArgs);
              for (final f in changedFilesOf(strArgs)) {
                final prev = changes[f];
                changes[f] = (
                  added: (prev?.added ?? 0) + stat.added,
                  removed: (prev?.removed ?? 0) + stat.removed,
                );
              }
            }
            // ★ D6（2026-10-29，用户拍板）：历史命令卡要**真实**执行面/退出码/
            //   命令。只增字段、不写假数据 —— 具体规则见 [buildToolRow]。
            await sessionStore.appendMessage(
              sid,
              buildToolRow(
                tool: toolName,
                args: args,
                result: output,
                isError: isError,
                id: id,
                metadata: metadata,
                requestedSurface: pending?.surface,
                requestedCommand: pending?.command,
                ts: DateTime.now().millisecondsSinceEpoch,
              ),
            );
            // ★ V0.4 进展快照采样（每个工具完成时）：
            //   改动文件签名 + 失败错误签名 + 输出里的测试数；与上一帧比 ⇒ 累加 streak。
            if (isError) lastErrorOutput = output;
            final counts = parseTestCounts(output);
            final snap = ProgressSnapshot(
              filesSignature: filesSignatureOf(changes.keys.toList()),
              changedFiles: changes.keys.toList(),
              testsPassed: counts?.passed,
              testsTotal: counts?.total,
              errorSignature: errorSignatureOf(lastErrorOutput),
            );
            noProgressStreak = snap.progressedFrom(lastProgress)
                ? 0
                : noProgressStreak + 1;
            lastProgress = snap;
          case HeraclesFallback(:final from, :final to, :final reason):
            tr.fallbackNotice(from, to, reason);
          case HeraclesBudgetWarning(:final used, :final limit):
            tr.budgetWarning(used, limit);
          case HeraclesPlanUpdated(:final steps):
            tr.planUpdated(steps);
            // ★ 计划落盘（M2，2026-10-24）：每次变化追加一行 plan ——
            //   回填取最后一行恢复（模型侧），UI 重载也读它（清单恢复）。
            //   append-only：旧计划行保留（历史里能看到计划怎么演化的）。
            //
            // ★ B8 P0（2026-10-30）：缓存最新 steps；若终态已经先到（正常不会，
            //   防御性处理）就把终态字段一起带上。
            final stepJson = [
              for (final s in steps) {'text': s.text, 'status': s.status.name},
            ];
            lastPlanSteps = stepJson;
            await sessionStore.appendMessage(
              sid,
              planRow(
                steps: stepJson,
                reachedGoal: planClosedReachedGoal,
                closedReason: planClosedReason,
              ),
            );
          case HeraclesPlanClosed(:final reachedGoal, :final reason):
            // ★ B8 P0：计划终态（只在有计划时收到；先于 finished/failed）。
            //   ① 给 UI 发 kPlanClosed；② 存下来，收尾时写最终 plan 行。
            planClosedReachedGoal = reachedGoal;
            planClosedReason = reason;
            tr.planClosed(reachedGoal: reachedGoal, reason: reason);
          case HeraclesRunStopped(
            :final reason,
            :final round,
            :final maxRounds,
            :final tokensSpent,
            :final tokensLimit,
            :final nextEstimate,
            :final canContinue,
            :final changedFiles,
            :final errorSummary,
            :final resumedFromRound,
          ):
            // ★ V0.4（N14）：任务被策略停下 —— **强类型字段直填**给 UI
            //   （前端 `RunStopInfo` 适配层仍兼容 raw，但强类型落地后可直接读）。
            runStoppedEventSeen = true;
            tr.runStopped(
              reason.wireName,
              round: round,
              maxRounds: maxRounds,
              tokensSpent: tokensSpent,
              tokensLimit: tokensLimit,
              nextEstimate: nextEstimate,
              canContinue: canContinue,
              changedFiles: changedFiles,
              errorSummary: errorSummary,
              resumedFromRound: resumedFromRound,
            );
          case HeraclesContextCompressed(
            :final beforeMessages,
            :final afterMessages,
            :final beforeTokens,
            :final afterTokens,
          ):
            // ★ 上下文自动压缩（2026-10-23）——
            //   可能出现在 run **中间**（框架每轮循环开头检查），
            //   所以按到达顺序插进对话流，不是等结束再报。
            tr.contextCompressed(
              beforeMessages: beforeMessages,
              afterMessages: afterMessages,
              beforeTokens: beforeTokens,
              afterTokens: afterTokens,
            );
          case HeraclesFinished(finalText: final ft, turns: final turnCount):
            finalText = ft;
            finishedTurns = turnCount;
            tr.endStep(status: ft.trim().isEmpty ? 'empty' : 'ok');
            tr.settleTurn(); // 最终回答轮（无工具）也要记账
            tr.finished(ft, turnCount, sw.elapsedMilliseconds);
          case HeraclesFailed(:final reason):
            failed = true;
            failureMessage = reason;
            tr.endStep(status: 'error');
            tr.settleTurn();
            tr.failed(reason);
          case HeraclesSubAgentStarted(
              :final subagentId,
              :final role,
              :final title,
              :final model,
            ):
            tr.rawEvent(
              AgentEvent(
                type: AgentEvent.kSubAgentStarted,
                ts: DateTime.now().millisecondsSinceEpoch,
                subagentId: subagentId,
                subagentRole: role,
                subagentTitle: title,
                subagentModel: model,
              ),
            );
          case HeraclesSubAgentProgress(
              :final subagentId,
              :final role,
              :final title,
              :final status,
              :final tool,
              :final detail,
              :final toolCalls,
              :final arguments,
              :final result,
            ):
            tr.rawEvent(
              AgentEvent(
                type: AgentEvent.kSubAgentProgress,
                ts: DateTime.now().millisecondsSinceEpoch,
                subagentId: subagentId,
                subagentRole: role,
                subagentTitle: title,
                status: status,
                tool: tool,
                message: detail,
                args: arguments,
                result: result,
                subagentToolCalls: toolCalls,
              ),
            );
          case HeraclesSubAgentFinished(
              :final subagentId,
              :final role,
              :final title,
              :final model,
              :final ok,
              :final summary,
              :final elapsedMs,
              :final toolCalls,
            ):
            tr.rawEvent(
              AgentEvent(
                type: AgentEvent.kSubAgentFinished,
                ts: DateTime.now().millisecondsSinceEpoch,
                subagentId: subagentId,
                subagentRole: role,
                subagentTitle: title,
                subagentModel: model,
                ok: ok,
                summary: summary,
                durationMs: elapsedMs,
                subagentToolCalls: toolCalls,
              ),
            );
        }

        // ★ 步骤落盘（2026-10-22）：`endStep` 会把这一轮的步骤暂存起来，
        // 这里按**事件发生的顺序**取走并追加到 `.jsonl`。
        //
        // 为什么放在 switch 之后而不是 endStep 里直接写：
        // 翻译器不做 IO；而且这样能保证**同一顺序**（步骤 → 之后的工具行），
        // 重开会话时回放顺序与实时一致。
        final stepRec = tr.takeStepRecord();
        if (stepRec != null) {
          await sessionStore.appendMessage(sid, stepRec);
        }
      }
    } catch (e) {
      failed = true;
      failureMessage = _humanize(e);
      tr.endStep(status: 'error');
      tr.failed(failureMessage);
      final stepRec = tr.takeStepRecord();
      if (stepRec != null) {
        await sessionStore.appendMessage(sid, stepRec);
      }
      // finally 兜底之前先记一次：异常路径也可能有排队未写的决策
      await _drainDecisionJournal(askGate, sid);
    } finally {
      sw.stop();
      // ★ 2026-10-29（JSONL 记账）：**finally 兜底 drain** ——
      //   正常路径每个事件前已经写过；这里保证"最后一条决策"不会因为
      //   run 提前结束（异常/取消/最后一个事件就是决策）而丢。
      try {
        await _drainDecisionJournal(askGate, sid);
      } catch (_) {
        // 收尾记账失败不该把一次已经成功的 run 变成失败。
      }
      // ★ P0 插队发送（2026-10-30）：**run 收尾清队列，但未消费项不静默丢**。
      //
      // 取舍（二选一，选了"② 失败提示"）：executor 是**每 run 一个实例**，
      // "留到同一会话下一次 run 继续注入"需要把队列提升到桥接层并跨 run
      // 存活（还要处理删会话/切工作区的清理）——本轮不做。改为：收尾前把
      // 剩余插话**汇总成一条 `interrupted` 提示**（文案带"未送达/请重新发送"
      // 前缀，与用户原话不同 ⇒ 不会被误认成"已送达那条"而重复渲染）。
      try {
        final leftovers = takeAllSteer();
        if (leftovers.isNotEmpty) tr.steerDropped(leftovers);
      } catch (_) {
        // 提示事件发不出去也不能让 run 失败（丢失事实已在文案层尽力）。
      }
      if (_cancelled) {
        cancelled = true;
        if (!failed) {
          tr.failed(
            _cancelReason == 'foreground_service_timeout'
                ? 'Android 后台运行时限已到，任务已暂停。'
                : '任务已取消。',
          );
        }
      }
      // ★ 2026-10-22 真机修复：**这里不能关流** ——
      //   变更报告（`kChanges`）要在流关闭**之前**发，
      //   否则 `controller.add` 抛 `Bad state: Cannot add new events
      //   after calling close`，整次 run 被标成"运行失败"（真机复现过）。
      //   关流挪到下面收尾动作全部做完之后。
    }

    // ---- 变更报告（2026-10-22 用户指正位置：总结**下面**、操作行**上面**）----
    //
    // 之前发独立的 `kChanges` 事件 + 独立 `role:"changes"` 行 ⇒ 卡片渲染在
    // 助手消息**上面**（事件比 run 返回的 finalText 早到）。
    // 现在**挂到助手消息上**：
    // · 实时：`AgentRunResult.changeFiles`，chat_screen 插最终回答时带上；
    // · 落盘：写进 assistant 行的 `changes` 字段（重开顺序天然正确）。
    final changeFiles = [
      for (final e in changes.entries)
        {'path': e.key, 'added': e.value.added, 'removed': e.value.removed},
    ];

    // ---- 计划最终行（B8 P0，2026-10-30）----
    //
    // **位置钉死**（与既有收尾顺序对齐，别挪）：在 try/finally 全部收尾之后、
    // assistant 行**之前**。历史回放顺序 = `plan 演化行 → … → 最终计划行 →
    // assistant 回答`，与旧版"plan 行都在 assistant 之前"一致；
    // 只**追加**一行，绝不重写历史文件（append-only 纪律不变）。
    //
    // 只在收到 `plan_closed`（= 本轮确实有计划）时才写 —— 无计划不产生空行。
    if (planClosedReachedGoal != null && lastPlanSteps.isNotEmpty) {
      await sessionStore.appendMessage(
        sid,
        planRow(
          steps: lastPlanSteps,
          reachedGoal: planClosedReachedGoal,
          closedReason: planClosedReason,
        ),
      );
    }

    // 失败记录紧邻收尾阶段追加；append failure 是 best-effort，不得覆盖原 run 结果。
    if (failed && !cancelled) {
      await _appendRunFailureRow(sid: sid, message: failureMessage ?? '运行失败');
    }

    // ---- 会话用量汇总行（T1-5，2026-10-31）----
    //
    // **只在有 turn 的 run 写**（空 run 不留空壳）；位置钉死在 assistant 行
    // **之前** —— 保持"会话文件最后一行是 assistant 回答"这个既有不变量
    // （`jsonl_accounting_test` 钉过它），汇总行放在回答前一步。
    // 口径 = **本会话累计**（读上一条汇总再累加，跨 run/重启不丢；旧文件
    // 没有该行 ⇒ 从 0 起，不假装有）。单写者：`_drive` 收尾串行调用。
    await _appendSessionUsage(
      sid: sid,
      tr: tr,
      runTurns: finishedTurns ?? tr.currentTurn,
    );

    // ---- 组装 AgentRunResult（UI 的权威结果）----
    //
    // 2026-10-22：`turns` 与三个 token 总数、稳态命中率**全部换成真实记账**
    // （此前 turns 恒空、token 恒 0 —— 顶栏与侧栏"不可用"的根因）。
    lastFrozenTokens = tr.firstTurnPrompt;
    // ★ C5（2026-10-24）：上下文构成 —— 侧栏"构成"三行的数据源（估算）。
    try {
      lastBreakdown = agent.contextBreakdown();
    } catch (_) {
      lastBreakdown = const <String, int>{};
    }
    // ---- ★ V0.4 长任务续跑：checkpoint + run_stopped（2026-11-02）----
    //
    // ## 为什么放在这里（assistant 行之前、所有收尾之后）
    // checkpoint 行是"这一轮跑到哪了"的快照；run_stopped 是"任务被策略停下"的
    // 信号。两者都必须**先于** assistant 行落盘（重放顺序：checkpoint → 回答）。
    //
    // ## 口径（如实）
    // · round = 本次 run 实际跑了几轮（`finishedTurns` 或 `tr.currentTurn`）；
    // · tokensSpent = prompt + output 累计（**与顶栏同一口径**）；
    // · 策略 = 前端 prefs `heracles.run.continueMode`（off/ask/auto），读不到 = off；
    // · 只在策略非 off（或用户取消）时发 `run_stopped`；`failed` 仍走 failed 事件，
    //   不混成"可续"（错误不是预算问题）。
    // round 口径：本次 run 内部轮次；**续跑轮按"累计轮"记**（continuationRound）
    // —— 恢复时看到的是"这个任务总共跑到第几轮"，而不是"这一轮内部跑了几圈"。
    final round = continuationRound > 1
        ? continuationRound + (finishedTurns ?? tr.currentTurn) - 1
        : (finishedTurns ?? tr.currentTurn);
    final tokensSpent = tr.totalPrompt + tr.totalOutput;
    final continueMode = await _readContinueMode();
    final policy = switch (continueMode) {
      'auto' => ContinuePolicy.auto,
      'ask' => ContinuePolicy.ask,
      _ => ContinuePolicy.off,
    };
    final tokenLimit = ContractRunContinue.runTokenLimit;
    final maxRounds = ContractRunContinue.autoMaxRounds;

    // checkpoint：每轮结束都写（append-only；宿主据此恢复，不重复消息）。
    if (round > 0 && !failed) {
      await sessionStore.appendMessage(sid, {
        ContractRunContinue.checkpointRole: true,
        'role': ContractRunContinue.checkpointRole,
        'sessionId': sid,
        'runId': '$sid-$round-${sw.elapsedMilliseconds}',
        'round': round,
        'plan': lastPlanSteps,
        'toolCalls': tr.turnRecords.where((t) => t.tool != null).length,
        'tokens': tokensSpent,
        'lastMessage': finalText.length > 200
            ? finalText.substring(finalText.length - 200)
            : finalText,
        'progressSnapshot':
            lastProgress?.toJson() ??
            {'changedFiles': changeFiles.map((c) => c['path']).toList()},
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
    }

    // run_stopped 判定：抽成纯函数（矩阵可单测，见 decideRunStop）。
    //
    // taskDone：正常收尾（`finishedTurns != null`）且计划全 done/cancelled。
    final taskDone =
        finishedTurns != null &&
        lastPlanSteps.every(
          (s) => s['status'] == 'done' || s['status'] == 'cancelled',
        );
    final isForegroundTimeout =
        cancelled && _cancelReason == 'foreground_service_timeout';
    final hasDurableCheckpoint =
        round > 0 && !failed ||
        (isForegroundTimeout && (await _lastCheckpointOf(sid)).isNotEmpty);
    final hasPendingToolCalls = pendingArgs.values.any(
      (bucket) => bucket.isNotEmpty,
    );
    final decision = decideRunStop(
      policy: policy,
      cancelled: cancelled,
      cancelReason: _cancelReason ?? 'user_cancel',
      hasCheckpoint: hasDurableCheckpoint,
      hasPendingToolCalls: hasPendingToolCalls,
      failed: failed,
      taskDone: taskDone,
      round: round,
      maxRounds: maxRounds,
      tokensSpent: tokensSpent,
      tokenLimit: tokenLimit,
      // 真实 streak：由工具完成时的 ProgressSnapshot 比较累加（见采样处）。
      noProgressStreak: noProgressStreak,
      noProgressRounds: ContractRunContinue.noProgressRounds,
    );
    if (decision != null && !runStoppedEventSeen) {
      tr.runStopped(
        decision.reason,
        round: round,
        maxRounds: maxRounds,
        tokensSpent: tokensSpent,
        tokensLimit: tokenLimit,
        canContinue: decision.canContinue,
        changedFiles: [for (final c in changeFiles) '${c['path']}'],
        errorSummary: decision.summary,
      );
    }
    if (decision?.reason == 'foreground_service_timeout' &&
        _cancelMarkerId != null) {
      await _appendForegroundTimeoutRow(
        sid: sid,
        markerId: _cancelMarkerId!,
        summary: decision!.summary ?? 'Android 前台服务达到系统时限，任务已暂停。',
      );
    }

    // ---- 最终结果落盘（助手回答）----
    //
    // ★ 2026-10-22：`prompt/out/cached` 从**恒 0** 改为真实上报值。
    // ★ 2026-12-03（用户报「会话结束下方 Token 用量不对」）：
    //   以前这里存的是**最后一轮**的用量 + 整场 run 的墙钟 `ms`。
    //   重开/切会话后操作行读的正是这行 ⇒ 「本次用量」缩水成最后一轮
    //   （实测 258 K 显示成 40 K），「模型耗时」还把含工具的墙钟当成模型时间。
    //   现在存**整次运行的合计**（与 session_usage 同源）：
    //   · `prompt/out` = Σ 各轮（真实计费口径）；
    //   · `cached` = 只在至少上报过一次缓存时才写（未上报 ≠ 0）；
    //   · `modelMs` = Σ 各轮模型往返（不含工具）；`ms` 保持整场墙钟不变。
    if (finalText.isNotEmpty) {
      final modelMs = tr.turnRecords.fold<int>(0, (a, t) => a + t.wallMs);
      await sessionStore.appendMessage(sid, {
        'role': 'assistant',
        'text': finalText,
        'prompt': tr.totalPrompt,
        'out': tr.totalOutput,
        if (tr.anyCachedReported) 'cached': tr.totalCached,
        'modelMs': modelMs,
        'ms': sw.elapsedMilliseconds,
        if (changeFiles.isNotEmpty) 'changes': changeFiles,
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
    } else if (changeFiles.isNotEmpty) {
      // 没有最终回答（失败/取消）但确实动了文件 ⇒ 单独落一条，账不能丢。
      await sessionStore.appendMessage(sid, {
        'role': 'changes',
        'files': changeFiles,
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
    }

    // 所有收尾事件（包括 run_stopped）已经发出，此处再关闭 stream，保证订阅端收到终帧。
    await controller.close();

    final userCancelled =
        cancelled && _cancelReason != 'foreground_service_timeout';
    return AgentRunResult(
      stopReason: cancelled
          ? (_cancelReason == 'foreground_service_timeout'
                ? '后台服务运行时限到达'
                : '已取消')
          : failed
          ? '运行失败'
          : '已给出最终回答',
      finalText: finalText,
      turns: tr.turnRecords,
      totalCachedTokens: tr.totalCached,
      totalPromptTokens: tr.totalPrompt,
      totalOutputTokens: tr.totalOutput,
      steadyHitRate: tr.steadyHitRate,
      changeFiles: changeFiles.isNotEmpty ? changeFiles : null,
      taskWallMs: sw.elapsedMilliseconds,
      sessionId: sid,
      cancelled: userCancelled,
      // ★ 2026-12-05（用户报「发送什么直接停止，连报错都没了」）：
      //   失败原因必须随结果返回 —— 后台 Engine 的 `_runTaskOnce` 只认
      //   `failureReason`，以前它恒为 null ⇒ 402/网络错误被当成"成功"，
      //   UI 只看到 run 结束、没有回答也没有报错。
      failureReason: failed ? (failureMessage ?? '运行失败') : null,
    );
  }

  /// 从历史行中提取最后一条**未完成**的 `role:"plan"` 步骤（用于中断后用户说“继续”恢复推进）。
  /// 若没有计划、或最后一条计划已达成（`reachedGoal == true` 或全为 done/cancelled），返回空列表。
  static List<HeraclesPlanStep> _unfinishedPlanFromRows(
    List<Map<String, dynamic>> rows,
  ) {
    Map<String, dynamic>? lastPlan;
    for (final row in rows) {
      if (row['role'] == 'plan') lastPlan = row;
    }
    if (lastPlan == null) return const <HeraclesPlanStep>[];
    if (lastPlan['reachedGoal'] == true) return const <HeraclesPlanStep>[];
    final rawSteps = lastPlan['steps'];
    if (rawSteps is! List || rawSteps.isEmpty) return const <HeraclesPlanStep>[];
    final steps = <HeraclesPlanStep>[];
    var hasUnfinished = false;
    for (final item in rawSteps) {
      if (item is! Map) continue;
      final text = (item['text'] ?? item['title'] ?? '').toString().trim();
      if (text.isEmpty) continue;
      final rawStatus = (item['status'] ?? 'pending').toString();
      final status = switch (rawStatus) {
        'done' || 'completed' => HeraclesPlanStatus.done,
        'active' || 'in_progress' => HeraclesPlanStatus.active,
        'cancelled' => HeraclesPlanStatus.cancelled,
        _ => HeraclesPlanStatus.pending,
      };
      if (status != HeraclesPlanStatus.done &&
          status != HeraclesPlanStatus.cancelled) {
        hasUnfinished = true;
      }
      steps.add(HeraclesPlanStep(text, status));
    }
    return hasUnfinished ? steps : const <HeraclesPlanStep>[];
  }

  /// **读会话最后一条 checkpoint**（V0.4 进程被杀恢复）。
  ///
  /// 只读最后一条 `role:"run_checkpoint"` 行（倒扫），拿 `round`/`tokens`/`plan`。
  /// 读不到/旧文件没有 ⇒ 空 Map（行为与没有恢复功能时完全一致）。
  Future<Map<String, Object?>> _lastCheckpointOf(String sid) async {
    try {
      final rows = await sessionStore.loadMessages(sid, limit: 0);
      for (final row in rows.reversed) {
        if (row['role'] == ContractRunContinue.checkpointRole) return row;
      }
    } catch (_) {
      // 读失败 ⇒ 不恢复（恢复是增强，不该拖垮主链路）
    }
    return const <String, Object?>{};
  }

  /// **测试缝**：暴露"读最后一条 checkpoint"（V0.4 恢复逻辑）。
  Future<Map<String, Object?>> lastCheckpointForTest(String sid) =>
      _lastCheckpointOf(sid);

  /// **测试缝**：续跑内部说明（验证它进 system 提示而不是 user 文本）。
  static String continuationNoteForTest(int round) =>
      continuationNoteStatic(round);

  /// 续跑内部说明的**唯一定义**（实例方法也调它）。
  static String continuationNoteStatic(int round) =>
      '【自动续跑第 $round 轮】上一轮的输出还没完成任务。请接着上一轮的历史继续，'
      '不要重复已完成的工作；先确认当前进展（看计划/文件/测试），再继续下一步。'
      '如果你判断任务已经完成，请直接给出最终回答。';

  /// 续跑模式（V0.4，2026-11-02 用户裁定）：**固定自动 3 轮，不开放设置**。
  ///
  /// 之前读 `SharedPreferences['heracles.run.continueMode']`（off/ask/auto），
  /// 用户明确「默认自动 3 轮，不能调」⇒ 不再读 prefs，始终 auto。
  Future<String> _readContinueMode() async => 'auto';

  /// **扫描用户技能**（V0.4 T1-5，2026-11-02）。
  ///
  /// 在工作区里找 `**/SKILL.md`（约定目录 `.heracles/skills/`），逐个解析成
  /// `SkillEntry` 交给 backend 注入（`RunOptions.userSkills`）。
  ///
  /// ## 不假装
  ///
  /// - 没有 `SKILL.md` ⇒ 空列表（只有内置三技能，行为与旧版一致）；
  /// - 解析失败 ⇒ **跳过该文件**（不整体失败、也不假装它生效）；
  /// - 扫描本身失败（能力缺失/通道异常）⇒ 空列表 + 不阻断 run。
  ///
  /// 为什么不在这里做"安装"：安装 = 下载/解压技能包，属宿主另一条链路；
  /// 本方法只负责"已经躺在工作区里的技能"被真正加载。
  Future<List<SkillEntry>> _scanUserSkills(Capabilities caps) async {
    // ★ 2026-11-27（用户裁定：技能是全局的）：
    //   先扫**全局技能目录**（`<filesDir>/skills`，所有工作区共用），
    //   再并上旧版工作区目录（`.heracles/skills`，兼容老用户）。
    final contents = <String, String>{};

    // ---- 1) 全局 ----
    try {
      final home = await SkillsService.globalHome();
      if (home != null && home.isNotEmpty) {
        final dir = Directory(home);
        if (dir.existsSync()) {
          for (final f in dir.listSync(recursive: true)) {
            if (f is! File) continue;
            if (!f.path.toLowerCase().endsWith('skill.md')) continue;
            try {
              // listSync 给的就是绝对路径；用 path 避免与别处同名 File 类型混淆。
              contents[f.path] = await f.readAsString();
            } catch (_) {
              // 单个文件读不出来 ⇒ 跳过（不假装它生效）
            }
          }
        }
      }
    } catch (_) {
      // 全局目录不可用 ⇒ 继续用工作区里的（不阻断 run）
    }

    final ws = caps.workspace;
    if (ws != null) {
      try {
        final found = await ws.findFiles(
          '.heracles/skills/**/SKILL.md',
          maxResults: 50,
        );
        if (found is CapabilitySuccess) {
          final paths = found.data
              .split('\n')
              .map((l) => l.trim())
              .where((l) => l.toLowerCase().endsWith('skill.md'))
              .toList(growable: false);
          for (final p in paths) {
            try {
              final read = await ws.read(p);
              if (read is CapabilitySuccess) contents[p] = read.data;
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    if (contents.isEmpty) return const <SkillEntry>[];
    try {
      final registry = SkillRegistry();
      // 逐个解析（失败项跳过，不整体失败、也不假装生效）。
      final parsed = <String, String>{};
      for (final e in contents.entries) {
        final r = parseSkillMd(e.value, source: 'user');
        if (r.ok) parsed[e.key] = e.value;
      }
      registry.scan(parsed, source: 'user');

      // ★ V0.4 F1（2026-11-02）：启停开关**必须在这里生效**。
      //
      // 在此之前，用户在 Skills 页关掉的技能照样被注入 —— 开关看着生效、
      // 实际无效。闸门的判断见 `skill_gating.dart`（纯函数，带边界测试）：
      // 读不到启停表（旧宿主/通道缺失/读失败）⇒ 传 null ⇒ **不筛**，
      // 保持旧行为；读到才按名字过滤。
      return filterEnabledSkills(
        registry.enabled,
        await _enabledSkillNamesOrNull(),
      );
    } catch (_) {
      return const <SkillEntry>[];
    }
  }

  /// 读"已启用技能名"集合；**任何异常/通道缺失都返回 null**（= 不筛）。
  ///
  /// 为什么用 `SkillsService.listSkills()` 而不是自己调通道：解析、降级、
  /// 错误码那一套逻辑已经在那边了，这里再写一份就会漂。代价是每次 run 多
  /// 一次通道往返（毫秒级，且只在有 `SKILL.md` 时才发生）。
  /// 读**本轮要回填的历史行**（2026-12-02）。
  ///
  /// 只读尾部固定行数：回填上限是 40 条消息（`kHistoryMaxMessages`），
  /// 读 300 行足够覆盖"工具行 + 对话行"的混合结构，而且**不会**触发
  /// "长会话读全文 / 1MB 上限回退"那条慢路径。
  ///
  /// 超时 4s + 重试一次：真机上 `fs.readTailLines` 偶发慢（通道排队），
  /// 一次超时就把历史清零会让模型彻底失忆（用户报过「说继续却去翻记忆文件」）。
  /// 重试语义在 [loadHistoryRowsWithRetry]（有单测）。
  Future<List<Map<String, dynamic>>> _loadHistoryRows(String sid) =>
      loadHistoryRowsWithRetry(
        () => sessionStore.loadMessages(sid, limit: 300),
      );

  /// 读取已启用的技能名称集合；通道缺失或读取失败时返回 `null` 表示不过滤。
  Future<Set<String>?> _enabledSkillNamesOrNull() async {
    try {
      final snap = await SkillsService(workspace: workspacePath).listSkills();
      // 通道缺失 ⇒ 这份快照里根本没有用户技能（user 为空、builtin 恒 true），
      // 拿它去筛会把所有用户技能误杀 ⇒ 明确当作"读不到"。
      if (snap.code == SkillsService.errChannelMissing) return null;
      return <String>{
        for (final s in [...snap.builtin, ...snap.user])
          if (s.enabled) s.name,
      };
    } catch (_) {
      return null;
    }
  }

  /// **上次 run 被系统停止 ⇒ 如实提示**（V0.4 T0-2，2026-11-02）。
  ///
  /// 前台服务 `onTaskRemoved` 写 `process_killed` 标记；这里读一次、发
  /// `run_stopped(process_killed)`（canContinue=true）并清标记。
  ///
  /// 为什么要发 run_stopped 而不是 failed：任务**不是出错**，是被系统杀掉；
  /// 语义上是"可继续的停止"（配合 checkpoint 恢复）。**不假装它还在跑**。
  Future<void> _reportProcessKilledIfAny(_Translator tr) async {
    try {
      final probe = processKilledProbe;
      if (probe == null) return; // 宿主未注入 ⇒ 无行为
      final r = await probe();
      if (!r.killed) return;
      tr.runStopped(
        'process_killed',
        round: 0,
        maxRounds: ContractRunContinue.autoMaxRounds,
        tokensSpent: 0,
        tokensLimit: ContractRunContinue.runTokenLimit,
        canContinue: true,
        errorSummary: '上次任务被系统停止（不是出错），可从上次进度继续',
      );
      await processKilledConsume?.call();
    } catch (_) {
      // 通道缺失/旧 APK ⇒ 无行为（不影响主链路）
    }
  }

  /// 上一次 run 的**冻结区** token（= 首轮 promptTokens，provider 真实上报）。
  /// `-1` = 还没跑过 / 没有用量。`AgentBridge` 在 run 结束后读走它，
  /// 供顶栏"上下文占用"与侧栏"系统提示与工具定义"使用。
  int lastFrozenTokens = -1;

  /// 上一次 run 的**上下文构成**（C5，2026-10-24）：system / tools / history
  /// 三块的估算 token。空 map = 还没跑过或拿不到 —— UI 显示两行旧图例。
  Map<String, int> lastBreakdown = const <String, int>{};

  /// N2：窗口上限与来源（context_updated 帧载荷；run 开始时由 run() 填）。
  int effectiveWindow = 0;
  String effectiveWindowSource = '';

  /// 从用户请求里取一个会话标题（取首行、截断）。
  String _titleOf(String request) {
    final firstLine = request.split('\n').first.trim();
    if (firstLine.isEmpty) return '新会话';
    return firstLine.length <= 24
        ? firstLine
        : '${firstLine.substring(0, 24)}…';
  }

  /// 将异常对象转换为脱敏后的人类可读错误文本。
  String _humanize(Object e) {
    return _sanitizeRunFailureMessage(e.toString());
  }

  /// **追加 run 失败记录**（只在非取消失败时调用；best-effort，不阻断收尾）。
  ///
  /// `_drive` 是每个 run 的唯一写者，因此同一 run 最多尝试追加一行。
  /// 异常不写日志，避免把通道/异常内容泄露到 log。
  /// 对失败信息中的 URL、Bearer Token 与 API Key 进行脱敏并截断。
  String _sanitizeRunFailureMessage(String raw) {
    var text = sanitizeMcpError(raw, maxChars: 300);
    // `sanitizeMcpError` redacts URLs and Bearer tokens, but its current
    // replacement leaves `$1***` for Authorization headers and it does not
    // know provider-specific or `sk_` keys. Cover both before persistence.
    text = text.replaceAll(r'$1***', 'Authorization: ***');
    text = text.replaceAll(RegExp(r'\bsk_[A-Za-z0-9_-]+\b'), '***');
    final apiKey = settings.effectiveProvider?.apiKey.trim() ?? '';
    if (apiKey.isNotEmpty) text = text.replaceAll(apiKey, '***');
    return text;
  }

  /// 向会话追加一条系统级运行失败记录（best-effort，失败不抛异常）。
  Future<bool> _appendRunFailureRow({
    required String sid,
    required String message,
  }) async {
    try {
      return await sessionStore.appendMessage(sid, <String, dynamic>{
        'role': 'system',
        'text': '运行失败：${_sanitizeRunFailureMessage(message)}',
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {
      // 历史记录是增强；持久化故障不能改变 run 的终态或向日志泄露异常。
      return false;
    }
  }

  /// 向会话幂等追加前台服务超时系统记录（按 `markerId` 去重）。
  Future<bool> _appendForegroundTimeoutRow({
    required String sid,
    required String markerId,
    required String summary,
    List<Map<String, dynamic>>? existingRows,
  }) async {
    try {
      final rows =
          existingRows ?? await sessionStore.loadMessages(sid, limit: 0);
      if (rows.any((row) => row['foregroundTimeoutId'] == markerId)) {
        return true;
      }
      return await sessionStore.appendMessage(sid, <String, dynamic>{
        'role': 'system',
        'reason': 'foreground_service_timeout',
        'foregroundTimeoutId': markerId,
        'text': summary,
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {
      return false;
    }
  }

  /// **追加会话用量汇总行**（T1-5，2026-10-31；只增行类型）。
  ///
  /// ## 口径：**本会话累计**
  ///
  /// 每次 run 收尾读会话文件里**最后一条** `role:"session_usage"` 行（上一次
  /// 累计），把本场 run 的数加上去再写一行 —— 跨 run、跨重启都不丢；
  /// 旧文件没有该行 ⇒ 从 0 起（不假装有历史、也不重写旧行）。
  ///
  /// ## 字段语义
  ///
  /// · `runs`：累计 run 场数（含失败的——失败 run 也消耗了模型调用）；
  /// · `turns`：累计**总轮数**（`HeraclesFinished.turns`；取消/异常退化为
  ///   本轮实际开始的轮数）；
  /// · `reportedTurns` / `unreportedTurns`：**逐次 usage 上报**的真实二分
  ///   （2026-12-03 修：旧实现把"所有轮次"都记成 reported，未上报轮次被
  ///   当成分母 ⇒ 命中率被稀释）；
  /// · `prompt`：总输入（= `reportedPrompt + unreportedPrompt`，展示口径不变）；
  /// · **`reportedPrompt` / `unreportedPrompt`（只增）**：命中率分母 / 仅展示量；
  /// · `prompt` / `out` / `cached`：累计 token。`cached` 只在**至少上报过
  ///   一次**缓存字段时才写 —— 从没上报过就**不写键**（不写假 0，
  ///   前端显示"不可用"）。
  /// · `steadyHitRate`：**最近一场能算出的**稳态命中率（跨 run 不重算 token
  ///   加权——那会变成另一个口径）；没有 ⇒ 不写键（null）。
  /// · `ts`：写入时间。
  ///
  /// ## 为什么只在 `runTurns > 0` 时写
  ///
  /// 空 run（还没开始就失败/被取消）没有用量可记 —— 写一行全 0 的汇总会
  /// 让"会话用量"看起来比实际更差，且让 runs 虚高。
  Future<void> _appendSessionUsage({
    required String sid,
    required _Translator tr,
    required int runTurns,
  }) async {
    if (runTurns <= 0) return;

    // 读上一次累计（读不到 ⇒ 从 0 起，不阻断收尾）。
    var prev = _UsageAccum.zero;
    try {
      final rows = await sessionStore.loadMessages(sid, limit: 0);
      for (var i = rows.length - 1; i >= 0; i--) {
        if (rows[i]['role'] == 'session_usage') {
          prev = _UsageAccum.fromRow(rows[i]);
          break;
        }
      }
    } catch (_) {
      // 读失败（通道异常/超大文件）⇒ 按首次累计；宁可少累计也不阻断 run。
    }

    // ★ 2026-12-03（用户报「命中缓存率不对」）：
    //   `reportedTurns` 以前取 `tr.turnRecords.length`（= **所有**轮次），
    //   `prompt` 也把未上报轮次的 prompt 一起计入分母 ⇒ 恢复会话后命中率
    //   被"没有缓存数据的输入"稀释（本轮 115 轮里 23 轮实际没上报，仍记成 115）。
    //   现在按**逐轮是否真的上报了缓存**分桶记账；`prompt` 仍为总输入（展示口径不变），
    //   命中率分母只认 `reportedPrompt`（只增字段，旧文件/旧读取方零影响）。
    final reportedPrompt = tr.totalReportedPrompt;
    final unreportedPrompt = tr.totalUnreportedPrompt;
    final reported = tr.reportedUsageTurns;
    final unreported = tr.unreportedUsageTurns;
    final cachedReported = prev.cachedReported || tr.anyCachedReported;
    final rate = tr.steadyHitRate ?? prev.steadyHitRate;

    await sessionStore.appendMessage(sid, <String, dynamic>{
      'role': 'session_usage',
      'runs': prev.runs + 1,
      'turns': prev.turns + runTurns,
      'reportedTurns': prev.reportedTurns + reported,
      'unreportedTurns': prev.unreportedTurns + unreported,
      'prompt': prev.prompt + tr.totalPrompt,
      // 只增字段：命中率分母（已上报轮次的整段输入）与未上报输入分开记。
      'reportedPrompt': prev.reportedPrompt + reportedPrompt,
      'unreportedPrompt': prev.unreportedPrompt + unreportedPrompt,
      'out': prev.out + tr.totalOutput,
      // 只增字段：从没上报过缓存 ⇒ 不写键（不写假 0）。
      if (cachedReported) 'cached': prev.cached + tr.totalCached,
      // null 不写键（前端显示"不可用"，不是 0%）
      'steadyHitRate': ?rate,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }
}

/// **会话用量累计**（读 `role:"session_usage"` 行用）—— 纯数据。
///
/// 只包含汇总行里的已知键；缺键/坏值一律按 0（旧文件/手工改过的行不该让
/// 收尾崩掉）。`cachedReported` 记"这一行有没有 cached 键"。
class _UsageAccum {
  /// 创建会话用量累计值对象。
  const _UsageAccum({
    required this.runs,
    required this.turns,
    required this.reportedTurns,
    required this.unreportedTurns,
    required this.prompt,
    required this.reportedPrompt,
    required this.unreportedPrompt,
    required this.out,
    required this.cached,
    required this.cachedReported,
    required this.steadyHitRate,
  });

  static const zero = _UsageAccum(
    runs: 0,
    turns: 0,
    reportedTurns: 0,
    unreportedTurns: 0,
    prompt: 0,
    reportedPrompt: 0,
    unreportedPrompt: 0,
    out: 0,
    cached: 0,
    cachedReported: false,
    steadyHitRate: null,
  );

  final int runs;
  final int turns;
  final int reportedTurns;
  final int unreportedTurns;
  final int prompt;

  /// 已上报轮次的整段输入（命中率分母）；旧行没有该键 ⇒ 见 [fromRow] 的兼容推导。
  final int reportedPrompt;

  /// 未上报轮次的整段输入（只进展示总量，不进命中率）。
  final int unreportedPrompt;

  final int out;
  final int cached;
  final bool cachedReported;
  final double? steadyHitRate;

  /// 将动态字段安全转换为整数（非数字回落为 0）。
  static int _intOf(Object? v) => v is num ? v.toInt() : 0;

  /// 从已落盘的 `session_usage` 行反序列化累计用量并兼容旧字段口径。
  factory _UsageAccum.fromRow(Map<String, dynamic> row) {
    final prompt = _intOf(row['prompt']);
    final hasSplit = row.containsKey('reportedPrompt') ||
        row.containsKey('unreportedPrompt');
    // 旧行（2026-12-03 之前）：没有拆分字段 ⇒ 沿用旧口径 ——
    // 有 cached 键就当作"全部轮次都已上报"（当时就是这么算的，不追溯改写）；
    // 没有 cached 键 ⇒ 全部算未上报（命中率不可用）。
    final cachedReported = row.containsKey('cached');
    final reportedPrompt =
        hasSplit ? _intOf(row['reportedPrompt']) : (cachedReported ? prompt : 0);
    final unreportedPrompt = hasSplit
        ? _intOf(row['unreportedPrompt'])
        : (cachedReported ? 0 : prompt);
    return _UsageAccum(
      runs: _intOf(row['runs']),
      turns: _intOf(row['turns']),
      reportedTurns: _intOf(row['reportedTurns']),
      unreportedTurns: _intOf(row['unreportedTurns']),
      prompt: prompt,
      reportedPrompt: reportedPrompt,
      unreportedPrompt: unreportedPrompt,
      out: _intOf(row['out']),
      cached: _intOf(row['cached']),
      cachedReported: cachedReported,
      steadyHitRate: row['steadyHitRate'] is num
          ? (row['steadyHitRate'] as num).toDouble()
          : null,
    );
  }
}

/// `HeraclesEvent` → UI `AgentEvent` 的翻译器（带轮次/步骤状态）。
class _Translator {
  /// 创建连接事件输出回调的翻译器实例。
  _Translator(this._sink);

  final void Function(AgentEvent) _sink;

  /// 直接向事件流转发已构造好的 `AgentEvent`。
  void rawEvent(AgentEvent ev) => _sink(ev);

  String? sessionId;

  int _turn = 0;
  final StringBuffer _text = StringBuffer();

  /// 本轮**思考**累积（与 [_text] 严格分离）。
  ///
  /// 分开存的两条理由：
  /// 1. 最终回答只认正文 —— 思考混进去就是"把推理当答案"的历史事故；
  /// 2. `step_ended` 的摘要要在"只有思考、没有正文"时退到思考，
  ///    否则「思考」行展开是空的。
  final StringBuffer _reasoning = StringBuffer();
  final Stopwatch _clock = Stopwatch();
  final List<_ToolRecord> _toolLog = [];

  // ==========================================================================
  // 逐轮用量记账（2026-10-22 补 —— 迁移时旧 Kotlin `TurnRecord` 的账没搬过来，
  // 导致顶栏命中率 `— 0%`、右侧边栏"不可用"、本次用量全 0）
  // ==========================================================================

  /// 本轮 provider 上报的用量（`HeraclesTurnUsage` 到达时填，`endStep`/工具结束时结清）。
  int _curPrompt = 0;
  int _curOutput = 0;
  int? _curCached; // null = 未上报（不得当 0，契约 §3.4）
  bool _curUsageSeen = false;

  /// 本轮的工具（旧 `TurnRecord` 一轮记一个工具；并行批次里记第一个完成的）。
  String? _curTool;
  Map<String, String>? _curToolArgs;
  String? _curToolResult;
  bool? _curToolOk;

  /// 逐轮记录 —— `AgentRunResult.turns` 的数据源（用量面板/步骤回放都读它）。
  final List<AgentTurn> turnRecords = [];

  /// **正文平滑器** —— 把大块 delta 切成 ≤4 字小片、按固定节拍发出。
  ///
  /// 与 [_sink] 绑在一起构造（见构造函数）：它是这条链路上唯一的出口，
  /// 平滑器只是"改变节奏"，不改变内容。
  late final _TextSmoother _smoother = _TextSmoother(_emitTextDelta);

  int totalPrompt = 0;
  int totalOutput = 0;
  int totalCached = 0;

  /// **已上报缓存**的轮次之和 / **未上报**的轮次之和（2026-12-03）。
  ///
  /// 命中率分母必须**只含已上报轮次的 prompt** —— 旧实现把两类混在 `prompt`
  /// 里一起当分母，未上报的轮次会稀释命中率（用户报「命中缓存率不对」）。
  /// 两者相加恒等于 [totalPrompt]，所以「输入（含缓存）」的展示口径不变。
  int totalReportedPrompt = 0;
  int totalUnreportedPrompt = 0;
  int reportedUsageTurns = 0;
  int unreportedUsageTurns = 0;

  /// provider 是否**至少上报过一次**缓存字段 —— 一次都没有 ⇒ 命中率显示"不可用"。
  bool anyCachedReported = false;

  /// 每轮命中率（只收上报了缓存的轮）。
  final List<double> _hitRates = [];

  /// 冻结区估算 = **首轮** promptTokens（provider 真实上报，非估算器）。
  int firstTurnPrompt = -1;

  /// 收一帧逐轮用量。
  void usage({required int prompt, required int output, int? cached}) {
    _curPrompt = prompt;
    _curOutput = output;
    _curCached = cached;
    _curUsageSeen = true;
    totalPrompt += prompt;
    totalOutput += output;
    if (_hitRates.isEmpty && firstTurnPrompt < 0) firstTurnPrompt = prompt;
    if (cached != null) {
      anyCachedReported = true;
      totalCached += cached;
      totalReportedPrompt += prompt;
      reportedUsageTurns += 1;
      if (prompt > 0) _hitRates.add(cached / prompt);
    } else {
      // 未上报 ≠ 命中 0；只进"未上报"桶，**绝不参与命中率分母**。
      totalUnreportedPrompt += prompt;
      unreportedUsageTurns += 1;
    }
  }

  /// 结清本轮，产出一条 `AgentTurn`。
  ///
  /// 时机有两处：**工具结束时**（本轮带工具）与 **run 收尾时**（最终回答轮）。
  /// 谁先看到 `_curUsageSeen` 谁结清，结完置 false ⇒ 一轮只记一条。
  void settleTurn({int? wallMs}) {
    if (!_curUsageSeen) return;
    _curUsageSeen = false;
    turnRecords.add(
      AgentTurn(
        index: _turn,
        verdict: _curTool == null
            ? (_curText.isEmpty ? '本轮无输出' : '给出回答')
            : (_curToolOk == true ? '工具成功' : '工具失败'),
        tool: _curTool,
        args: _curToolArgs,
        result: _curToolResult,
        wallMs: wallMs ?? _clock.elapsedMilliseconds,
        cachedTokens: _curCached,
        promptTokens: _curPrompt,
        outputTokens: _curOutput,
        toolState: _curTool == null
            ? ToolState.none
            : (_curToolOk == true ? ToolState.succeeded : ToolState.failed),
      ),
    );
    _curTool = null;
    _curToolArgs = null;
    _curToolResult = null;
    _curToolOk = null;
  }

  /// **稳态命中率** = 跳过首轮冷启动后、各轮命中率的**轮次平均**。
  ///
  /// ⚠️ 口径纪律（`实测-L1缓存复测` 记过）：这与"累计·token 加权"是两个数，
  /// 不能混称"命中率"。未上报缓存 ⇒ null（UI 显示"不可用"，不是 0%）。
  double? get steadyHitRate {
    if (!anyCachedReported || _hitRates.length < 2) return null;
    final steady = _hitRates.sublist(1);
    return steady.reduce((a, b) => a + b) / steady.length;
  }

  /// 本轮正文快照（settleTurn 判"本轮无输出"用）。
  String get _curText => _text.toString();

  /// 本轮步骤的标题（`分析需求` / `本轮输出`）—— 落盘时一起写上。
  String _title = '';

  /// 本轮是否已经"说过话"（有正文/思考，或已补过一句摘要）。
  ///
  /// 用来保证**一轮最多一行摘要**：框架会把并行工具调用一次性发来，
  /// 若每个都补一句，界面上一轮冒出好几行重复。
  bool _turnSealed = false;

  /// 当前轮次对应的步骤 ID（`turn-N`）。
  String get _stepId => 'turn-$_turn';

  /// 当前轮次（1 起）。给驱动器记录"工具是在哪一轮发起的"用 ——
  /// 框架发起工具后会进入下一轮，工具结果回来时轮次已经变了（见 `toolFinished`）。
  int get currentTurn => _turn;

  /// 当前毫秒级时间戳。
  int get _now => DateTime.now().millisecondsSinceEpoch;

  /// 若当前轮尚未启动计时，则刷新上轮文本并开启新步骤与 `step_started` 事件。
  void _beginIfNeeded({bool reasoning = false}) {
    if (_clock.isRunning) return;
    // ★ 开新一轮之前，先把上一轮还在队列里的正文片发完。
    //
    // 下面是 `_text.clear()` —— 累积缓冲要清空。若队列里还留着上一轮的片，
    // 它们会带**新一轮的 stepId** 发出去（因为 `_emitTextDelta` 读 `_stepId`）
    // ⇒ UI 把上一轮的文字挂到新一行上，且旧行永远缺结尾。
    _flushText();
    _turn++;
    _turnSealed = false; // 新一轮：还没说过话
    _text.clear();
    _reasoning.clear();
    _clock
      ..reset()
      ..start();

    // ★ 2026-10-22 用户要求：**去掉「正在生成…（第 N 轮）」那一行**。
    //
    // 原来这里会先发 `kTurnStarted`，UI 把它画成一条「正在生成…」进度行 ——
    // 用户原话：「这个正在生成...怎么...改一下行吗？不要这个，你直接思考，
    // 跟工具调用一样」。
    //
    // 所以：
    // · **不再发 `kTurnStarted`**（那条进度行彻底消失）
    // · 只发 `kStepStarted`，标题按**先到的那条通道**定：
    //   先来思考 ⇒ 「分析需求」（用户原话：**思考也是一个工具，
    //   只不过叫"分析需求"** —— 所以它和工具行同一形状、同一层级）；
    //   直接出正文 ⇒ 「本轮输出」
    // 本轮步骤的标题（落盘用 —— UI 靠它区分「分析需求」与「本轮输出」）
    _title = reasoning ? '分析需求' : '本轮输出';
    _sink(
      AgentEvent(
        type: AgentEvent.kStepStarted,
        ts: _now,
        stepId: _stepId,
        title: _title,
        index: _turn,
      ),
    );
  }

  /// 思考增量（与正文**严格分离**，见 backend `HeraclesThoughtDelta` 的 KDoc）。
  void thought(String delta) {
    if (delta.isEmpty) return;
    _beginIfNeeded(reasoning: true);
    _reasoning.write(delta);
    _sink(
      AgentEvent(
        type: AgentEvent.kReasoningDelta,
        ts: _now,
        stepId: _stepId,
        delta: delta,
        index: _turn,
      ),
    );
  }

  /// 正文增量 —— **先落平滑器，再由它按小片 `_sink` 出去**。
  ///
  /// ## 为什么要平滑（2026-10-23 用户报的现象）
  ///
  /// 用户原话：「流式输出不丝滑，总是一段一段出来」「吓死个人」。
  ///
  /// 根因不在 UI，也不在我们这条链路：`dart_agent_core` 的
  /// `OpenAIResponseTransformer` 每收到一个 SSE `delta.content` 就 yield 一条
  /// `ModelMessage`，而**上游 provider 本身会攒包**（中转站尤其明显）——
  /// 实测一次能给到几十上百个字符。我们只是原样转发 ⇒ UI 一次 append 一大块，
  /// 看起来就是"啪一下冒出一整段"。
  ///
  /// 下游再想让它"丝滑"只有一条路：**在这里把大块切成小片、按固定节拍发**。
  ///
  /// ## 落在翻译器层而不是 UI 层
  ///
  /// UI 是已验证资产（19 个 widget 测试），且它只认 `delta` 这个字段 ——
  /// 切成几片对它是透明的。放在翻译器还能保证**同一套节拍**对所有消费方一致
  /// （实时流、调试面板）。
  ///
  /// ## 为什么 [_text]（累积缓冲）仍然**同步**写
  ///
  /// 它喂的是 `step_ended.summary` 与 `settleTurn` 的"本轮无输出"判定。
  /// 若也异步化，收尾时可能读到半句 —— 摘要就会缺尾。
  /// ⇒ 累积同步、只把"播出去"这一步切片。
  void text(String delta) {
    if (delta.isEmpty) return;
    _beginIfNeeded();
    _text.write(delta);
    _smoother.add(delta);
  }

  /// 把待发的正文片立刻全部发出（收尾/换轮/切通道前必调）。
  void _flushText() => _smoother.flush();

  /// 将平滑器切分出的单个正文片段包装为 `step_delta` 事件发出。
  void _emitTextDelta(String piece) {
    _sink(
      AgentEvent(
        type: AgentEvent.kStepDelta,
        ts: _now,
        stepId: _stepId,
        delta: piece,
        index: _turn,
      ),
    );
  }

  /// 处理工具调用请求：必要时补齐本轮摘要并结束当前步骤，再发出 `tool_started` 事件。
  void toolRequested(
    String toolName,
    Map<String, dynamic> args, {
    String? surface,
    String? command,
  }) {
    // ★ 2026-10-22 用户要求：**模型一句话不说的纯工具轮次也要有一行摘要**
    //
    // 用户原话：「肯定要啊，可以多说两句，但不要太多，**以第一人称说**，
    // 显得自己在思考」。
    //
    // 提示词已经要求"动手前先说一句"，但模型（尤其快模型）经常直接调工具。
    // ⇒ 这里做**本地兜底**：这一轮没有任何正文/思考时，用第一人称补一句短的，
    //   让界面永远不会出现"闷头连续调工具、一句话没有"的观感。
    //
    // ## 一轮只补一次
    //
    // 框架会把并行的多个工具调用**一次性**发过来。若每个都补一句，
    // 一轮里会冒出好几行重复摘要 ⇒ 用 `_turnSealed` 保证"一轮最多一行"。
    if (_clock.isRunning) {
      endStep(status: 'ok');
    } else if (!_turnSealed) {
      _beginIfNeeded();
      text(_narrateFor(toolName, args));
      endStep(status: 'ok');
    }

    _sink(
      AgentEvent(
        type: AgentEvent.kToolStarted,
        ts: _now,
        index: _turn,
        tool: toolName,
        args: args.map((k, v) => MapEntry(k.toString(), v.toString())),
        // ★ 2026-10-29：执行面 + 命令全文（不截断）。
        //   前端据此把卡片标题写成「在沙箱 / 在手机执行了命令」，
        //   并在命令层完整显示命令（长行横向滑，不换行）。
        surface: surface,
        command: command,
      ),
    );
  }

  /// 为"一句话没说的工具轮次"生成一句**第一人称**短摘要。
  ///
  /// 原则：
  /// · **第一人称**（"我先看看…"）—— 让用户感觉是模型在思考，而不是系统日志
  /// · **短**（一句，最多带一个短路径）—— 用户明确说"不要太多"
  /// · **不编造**：只根据工具名与参数说话，不猜它为什么这么做
  /// · 参数里的路径只保留**末尾一段**，避免长路径把一行撑爆
  String _narrateFor(String toolName, Map<String, dynamic> args) {
    final rawPath = (args['path'] ?? args['file'] ?? args['projectDir'] ?? '')
        .toString()
        .trim();
    final name = rawPath.isEmpty
        ? ''
        : ' `${rawPath.split('/').where((s) => s.isNotEmpty).lastOrNull ?? rawPath}`';
    return switch (toolName) {
      'list_files' => '我先看看工作区里有什么$name。',
      'find_files' => '我先找一下符合条件的文件$name。',
      'grep_files' => '我先搜一下关键词，定位到具体位置。',
      'read_file' => '我读一下$name 的内容，确认清楚再动手。',
      'write_file' => '我把内容写进$name。',
      'edit' => '我把$name 里对应的那几行改掉。',
      'apply_patch' => '我按补丁把$name 改好。',
      'mkdir' => '我先把目录建出来$name。',
      'delete_path' => '我把$name 删掉。',
      'move_path' => '我把$name 挪到新位置。',
      'copy_path' => '我把$name 复制一份。',
      'run_shell_command' => '我跑一条命令确认一下。',
      'web_fetch' => '我抓一下这个网页看内容。',
      'check_device_state' => '我先看下设备电量与温度。',
      'phone_ui' => switch ((args['action'] ?? '').toString()) {
        'launch_app' => '我先打开目标 App。',
        'observe' => '我看一下当前手机界面。',
        'tap' => '我点一下屏幕上的目标。',
        'type' => '我把内容填进当前输入框。',
        'swipe' => '我滑动界面找下一步。',
        'wait' => '我等界面稳定后继续。',
        _ => '我继续操作手机界面。',
      },
      'write_todos' => '我先把待办列出来，理一下步骤。',
      'ask_user' => '我需要先跟你确认一件事。',
      'save_memory' => '我把这条记到长期记忆里。',
      'build_apk' => '我试着把 APK 构建出来。',
      'apk_decompile' => '我先把 APK 解开来看看。',
      _ => '我调用 `$toolName` 处理这一步。',
    };
  }

  /// 处理工具调用完成：记录日志与本轮工具状态，必要时发激活引导并发出 `tool_finished` 事件。
  void toolFinished(
    String toolName,
    Map<String, dynamic> args,
    bool isError,
    String output,
    int durationMs, {
    int? turn,
    Map<String, dynamic>? metadata,
  }) {
    _toolLog.add(_ToolRecord(toolName, output, isError, durationMs));
    // 本轮的工具信息（settleTurn 写进 AgentTurn —— 用量面板的步骤回放读它）
    _curTool = toolName;
    _curToolArgs = args.map((k, v) => MapEntry(k.toString(), v.toString()));
    _curToolResult = output;
    _curToolOk = !isError;

    // ★ 2026-10-29：工具说"需要先激活能力"（T2 编译环境）⇒ 额外发一帧
    //   `activation_required`，让界面能弹一张引导卡。
    //
    //   为什么单独发一帧、而不是让 UI 从结果文本里猜：
    //   ① 文本是给模型看的（可能被压缩/改写）；事件才是给 UI 的稳定契约；
    //   ② UI 要结构化字段（体积、能力 id）才能画「约 415 MB」和按钮。
    if (metadata?['needsActivation'] == true) {
      _sink(
        AgentEvent(
          type: AgentEvent.kActivationRequired,
          ts: _now,
          index: turn ?? _turn,
          tool: toolName,
          activationCapability: metadata!['capability'] as String?,
          activationBytes: (metadata['downloadBytes'] as num?)?.toInt() ?? 0,
          activationSummary: metadata['summary'] as String?,
          activationBenefit: metadata['benefit'] as String?,
        ),
      );
    }

    _sink(
      AgentEvent(
        type: AgentEvent.kToolFinished,
        ts: _now,
        // ★ 用**工具发起时那一轮**的序号，不是"现在"那一轮。
        //
        // ## 踩到的 bug（真机：工具行永远「执行中」）
        //
        // UI 用 `_toolKey(index, tool, args)` 把 `tool_started` 与
        // `tool_finished` 配对。而框架是**先发起工具、再进入下一轮**，
        // 等 `tool_finished` 回来时翻译器的 `_turn` 可能已经 +1 ⇒
        // 两次的 index 不同 ⇒ key 对不上 ⇒ 卡片永远停在"执行中"
        // （真机截图：`正在查看目录文件 执行中`，而后端 `.jsonl` 里
        //   那条工具明明是 `state=succeeded`）。
        //
        // ⇒ 由调用方（`_drive`）把发起时的轮次带回来。
        index: turn ?? _turn,
        tool: toolName,
        // `args` 必须带上：UI 的 key **包含参数**（细节见下面 KDoc）
        args: args.map((k, v) => MapEntry(k.toString(), v.toString())),
        result: output,
        ok: !isError,
        wallMs: durationMs,
        // ★ 2026-10-29：结构化结果字段（前端命令卡右上角要显示退出码，
        //   截断时必须如实标注）。手机 shell 与沙箱走**同一套字段**。
        surface: metadata?['surface'] as String?,
        exitCode: (metadata?['exitCode'] as num?)?.toInt(),
        truncated: (metadata?['truncated'] as bool?) ?? false,
        command: metadata?['command'] as String?,
      ),
    );
  }

  /// **模型降级通知**（D3，2026-10-25）—— 复用 kBlocked 卡片。
  void fallbackNotice(String from, String to, String reason) {
    _sink(
      AgentEvent(
        type: AgentEvent.kBlocked,
        ts: _now,
        tool: 'model_fallback',
        reason:
            '模型 $from 失败，已自动切换到 $to 继续任务。'
            '（原因：$reason）',
      ),
    );
  }

  /// **预算预警**（E5，2026-10-24）—— 复用 `kBlocked` 卡片形状。
  ///
  /// 为什么复用它：这是"系统级提示"的既有展示位（带 reason 的醒目卡片），
  /// 预算预警在语义上就是"系统要拦在你前面说话"。每档只播一次
  /// （75% / 90%），`_drawnBlockedKeys` 的 per-run 去重天然兜底。
  void budgetWarning(int used, int limit) {
    _sink(
      AgentEvent(
        type: AgentEvent.kBlocked,
        ts: _now,
        tool: 'budget_warning',
        reason:
            '⚠️ 工具调用预算已用 $used/$limit 次 —— 接近熔断线，'
            '任务可能做不完。可以点停止把需求拆小，或让它先收尾汇报。',
      ),
    );
  }

  /// 发送包含完整步骤状态的 `plan_updated` 事件。
  void planUpdated(List<HeraclesPlanStep> steps) {
    // ★ N4（2026-10-24）：改发 plan_updated **完整帧**（前端只读最后一帧，
    //   不做增量拼接）。planSteps/doneCount/activeIndex 兼容保留。
    final done = steps.where((s) => s.status == HeraclesPlanStatus.done).length;
    final active = steps.indexWhere(
      (s) => s.status == HeraclesPlanStatus.active,
    );
    _sink(
      AgentEvent(
        type: AgentEvent.kPlanUpdated,
        ts: _now,
        planSteps: steps.map((s) => s.text).toList(),
        doneCount: done,
        activeIndex: active,
        planStepsDetailed: [
          for (var i = 0; i < steps.length; i++)
            {
              'id': 's${i + 1}',
              'title': steps[i].text,
              'status': steps[i].status.name,
            },
        ],
      ),
    );
  }

  /// **计划终态帧**（B8 P0，2026-10-30）—— 与 backend `HeraclesPlanClosed` 一一对应。
  ///
  /// `AgentEvent.fromMap` 读的是 map 键 `reachedGoal` / `reason`；本类字段是
  /// `reachedGoal` / `planClosedReason`（字段名与 fromMap 对齐，见 agent_bridge）。
  void planClosed({required bool reachedGoal, String? reason}) {
    _sink(
      AgentEvent(
        type: AgentEvent.kPlanClosed,
        ts: _now,
        reachedGoal: reachedGoal,
        planClosedReason: reason,
      ),
    );
  }

  /// **插话未送达的失败提示**（P0，2026-10-30）—— 未消费项**不得静默丢**。
  ///
  /// ## 为什么用 `kInterrupted` + 前缀文案
  ///
  /// UI 对 `kInterrupted` 的既有渲染是"用户在跑动中补的一条消息"（`e.message`
  /// 进用户气泡）。run 已经收尾时队列里还剩的插话，不能悄悄清掉 —— 用同一
  /// 事件类型发一条**带前缀的系统提示**，用户看得见"哪句没送到"，且文本与
  /// 他原话**不同**（前缀 + "请重新发送"），不会被误认为已送达的那条
  /// （避免重复渲染同一句话）。
  void steerDropped(List<String> texts) {
    if (texts.isEmpty) return;
    _sink(
      AgentEvent(
        type: AgentEvent.kInterrupted,
        ts: _now,
        message:
            '（插话未送达：本轮已结束，未发送 —— 请重新发送：'
            '${texts.join("；")}）',
      ),
    );
  }

  /// **context_updated 帧**（N2）—— 分项统计 + 上限（环图数据源）。
  void contextUpdated(
    Map<String, int> breakdown, {
    required int limit,
    required String limitSource,
  }) {
    _sink(
      AgentEvent(
        type: AgentEvent.kContextUpdated,
        ts: _now,
        breakdown: breakdown,
        limit: limit,
        limitSource: limitSource,
      ),
    );
  }

  /// **上下文已自动压缩** —— 翻成 UI 的 `context_compressed` 事件。
  ///
  /// ## 为什么要播（而不是只记日志）
  ///
  /// 压缩是**有损**的：老消息被摘要成一段 XML，细节丢了。用户看不到它发生过，
  /// 就只会觉得"模型突然忘了前面说的事"。播出来他才知道是压缩导致的，
  /// 而不是模型变笨了。
  ///
  /// ## 为什么**不**跟步骤/轮次绑定
  ///
  /// 它不是一个"轮"，而是发生在两轮**之间**的一次维护动作（框架在每轮循环
  /// 开头检查）。所以：
  /// · 不调 `_beginIfNeeded`（那会凭空开一轮、还会把 `_text` 清掉）
  /// · 不带 `stepId` / `index`（不属于任何一轮，带了反而误导）
  /// · 直接 `_sink`，按到达顺序插进事件流
  ///
  /// ⚠️ **不要在这里 `endStep`**：压缩发生在模型调用**之前**，
  /// 此刻本轮还没有任何正文，强制收尾会把"本轮输出"封成一个空步骤。
  void contextCompressed({
    required int beforeMessages,
    required int afterMessages,
    required int beforeTokens,
    required int afterTokens,
  }) {
    _sink(
      AgentEvent(
        type: AgentEvent.kContextCompressed,
        ts: _now,
        beforeMessages: beforeMessages,
        afterMessages: afterMessages,
        beforeTokens: beforeTokens,
        afterTokens: afterTokens,
      ),
    );
  }

  /// 记录最近一次重试原因供排障（不向 UI 广播事件）。
  void retrying(String reason) {
    // UI 没有"重试"事件种类。不发 —— 重试是瞬态，成功则无需告知，
    // 失败会由 `failed` 兜底。留个探针供排障（不播到 UI）。
    lastRetryReason = reason;
  }

  String? lastRetryReason;

  /// 刷新剩余正文、停止本轮计时、发出 `step_ended` 事件并暂存待落盘的 `step` 记录。
  void endStep({required String status}) {
    // ★ 先把还在队列里的正文片**立刻发完**，再发「本轮结束」。
    //
    // 顺序反了会怎样：UI 先收到 `step_ended`（把这一行封口），再收到
    // 最后几个 `step_delta` —— 那几片要么被挂到下一轮、要么直接丢掉。
    // 也就是说**末尾几个字会消失**，这是用户报告"回答少了结尾"那类现象之一。
    _flushText();
    if (!_clock.isRunning) return;
    _clock.stop();
    // 本轮"说过话了" ⇒ 后续同一批的并行工具调用不再补摘要
    _turnSealed = true;
    // 摘要优先用正文；只有思考没有正文时退到思考 ——
    // 否则「思考」行展开后是空的，用户以为没内容。
    final summary = _text.isNotEmpty
        ? _text.toString()
        : (_reasoning.isEmpty ? null : _reasoning.toString());
    _sink(
      AgentEvent(
        type: AgentEvent.kStepEnded,
        ts: _now,
        stepId: _stepId,
        status: status,
        durationMs: _clock.elapsedMilliseconds,
        summary: summary,
        index: _turn,
      ),
    );

    // ★ 2026-10-22：**步骤必须落盘**，否则"正文汇报"只在实时流里活着。
    //
    // ## 用户报的现象
    //
    // > 「我现在看你测试的那个会话，还是没有正文汇报」
    //
    // 他看的是**从磁盘重开的会话**。而我一直没写 `role:"step"` 行 ⇒
    // 重开后只剩用户消息 + 工具行 + 最终回答，中间那些
    // 「我先看看工作区…」「我看到根目录是空的…」全没了。
    //
    // UI 侧 `chat_screen._toMessages` **早就支持**这种行
    // （字段：`stepId/title/i/think/text/stage/ms/truncated`），
    // 缺的只是生产端把它们写出来。
    //
    // 交给驱动器 `takeStepRecord()` 取走并按顺序 append
    // —— 不在这里直接写，是因为翻译器不做 IO。
    //
    // ★ 2026-10-29（JSONL 记账）：补本轮 usage（`prompt/cached/out`）。
    //   规则见 [buildStepRow]：仅本轮真的见到 usage 才写；`cached` 为 null
    //   **不写键**（不写假 0 —— "没上报"与"命中 0"是两件事）。
    _stepRecord = buildStepRow(
      stepId: _stepId,
      title: _title,
      turn: _turn,
      think: _reasoning.toString(),
      text: _text.toString(),
      stage: status,
      ms: _clock.elapsedMilliseconds,
      ts: _now,
      usageSeen: _curUsageSeen,
      prompt: _curPrompt,
      cached: _curCached,
      output: _curOutput,
    );
  }

  /// 待落盘的步骤记录（由驱动器取走后 append）。取走即清空。
  Map<String, dynamic>? _stepRecord;

  /// 取出并清空暂存的待落盘步骤记录。
  Map<String, dynamic>? takeStepRecord() {
    final r = _stepRecord;
    _stepRecord = null;
    return r;
  }

  /// 刷新剩余正文并发出 `finished` 正常收尾事件。
  void finished(String finalText, int turns, int wallMs) {
    // 同上：收尾事件之前必须把正文发完，否则最后几片会跟在 `finished` 后面。
    _flushText();
    _sink(
      AgentEvent(
        type: AgentEvent.kFinished,
        ts: _now,
        index: _turn,
        finalText: finalText,
        turnCount: turns,
        wallMs: wallMs,
      ),
    );
  }

  /// **任务被策略停下**（V0.4 `run_stopped`，只增事件）。
  ///
  /// 与 [failed] 的区别：failed = 出错；这里是"没做完但可继续"（轮数/token 预算/
  /// 无进展/超时/进程被杀/用户取消）。UI 用它渲染"任务被中断 + 继续"卡。
  /// 刷新剩余正文并发出 `failed` 错误收尾事件。
  void failed(String message) {
    // 失败也要先把正文发完：`_reportRunFailure` 之后这条 run 就结束了，
    // 留在队列里的片永远没有出口（且其中可能有**已经生成好的正文**）。
    _flushText();
    _sink(
      AgentEvent(
        type: AgentEvent.kFailed,
        ts: _now,
        index: _turn,
        message: message,
      ),
    );
  }

  /// **V0.4 `run_stopped`**（N14）：强类型字段 + 兼容 raw JSON。
  ///
  /// raw JSON 是为了兼容前端已有的 `RunStopInfo.fromEvent` 适配层；
  /// 强类型字段落地后前端可直接读 `AgentEvent.runStop*`。
  void runStopped(
    String reason, {
    required int round,
    required int maxRounds,
    required int tokensSpent,
    required int tokensLimit,
    int? nextEstimate,
    required bool canContinue,
    List<String> changedFiles = const <String>[],
    String? errorSummary,
    int? resumedFromRound,
  }) {
    final payload = <String, Object?>{
      'reason': reason,
      'round': round,
      'maxRounds': maxRounds,
      'tokensSpent': tokensSpent,
      'tokensLimit': tokensLimit,
      'nextEstimate': ?nextEstimate,
      'canContinue': canContinue,
      'changedFiles': changedFiles,
      'errorSummary': ?errorSummary,
      'resumedFromRound': ?resumedFromRound,
    };
    _sink(
      AgentEvent(
        type: AgentEvent.kRunStopped,
        ts: _now,
        raw: jsonEncode(payload),
        runStopReason: reason,
        runStopRound: round,
        runStopMaxRounds: maxRounds,
        runStopTokensSpent: tokensSpent,
        runStopTokensLimit: tokensLimit,
        runStopNextEstimate: nextEstimate,
        runStopCanContinue: canContinue,
        runStopChangedFiles: changedFiles,
        runStopErrorSummary: errorSummary,
        runStopResumedFromRound: resumedFromRound,
      ),
    );
  }
}

class _ToolRecord {
  /// 创建单次工具调用的结果记录。
  _ToolRecord(this.tool, this.result, this.isError, this.durationMs);
  final String tool;
  final String result;
  final bool isError;
  final int durationMs;
}

/// **正文平滑器** —— 把"一大块正文"摊成"一小片一小片到"。
///
/// ## 它解决的问题
///
/// 上游 provider（尤其 OpenAI 兼容中转站）会把多个 SSE `delta.content`
/// 攒成一个包再发。框架 `OpenAIResponseTransformer` 原样 yield ⇒ 我们
/// 一把 `_sink` 出去几十上百字 ⇒ UI 看起来"啪一下冒出一整段"。
///
/// 这里做的是**只改节奏、不改内容**：切成 ≤ [_chunkSize] 字的小片，
/// 片间 [_intervalMs] 毫秒。
///
/// ## 三条硬保证（都有对应测试）
///
/// 1. **逐字节一致**：所有片按序拼起来必须与原 delta 完全相同。
///    切分按 **rune**（不是 code unit）—— 否则中文/emoji 会被从代理对
///    中间切开，拼回来是乱码。这是本类最容易写错的一处。
/// 2. **单泵顺序**：只有一个异步泵在跑，队列 FIFO。
///    ❌ 绝不为每片起一个 `Future.delayed` —— 它们会并发、乱序、还会让
///    "_text 累积" 与实际显示顺序不一致。
/// 3. **收尾不卡**：[flush] 立刻把剩余片同步发完并停泵。
///    run 结束时**不许**还有 pending 的定时器拖着收尾（用户会看到
///    "任务已完成，但字还在往外蹦"）。
///
/// ## 为什么最后一帧就 flush 而不是等节拍
///
/// 稳态下让节拍器跑是对的（看起来丝滑）；但**一旦没有新数据要来了**，
/// 再按 15ms 一片地磨，就是把"已完成的回答"人为拖慢。所以：
/// 队列只剩最后一片时立即发；显式 [flush] 时全发。
class _TextSmoother {
  /// 创建绑定片段输出回调的正文平滑器。
  _TextSmoother(this._emit);

  /// 真正往 `_sink` 写事件的回调。
  final void Function(String piece) _emit;

  /// 每片最多几个 **rune**（不是 code unit）。
  ///
  /// 4 的取舍：中文一秒 60 帧、15ms 一拍 ⇒ 约每秒 66 片 × 4 字 ≈ 265 字/秒，
  /// 比模型出字快，肉眼是"连续出字"而不是"跳段"。再大就又能看出块感。
  static const int _chunkSize = 4;

  /// 片间隔（毫秒）。15ms ≈ 每秒 66 片，接近 60fps 的观感。
  static const int _intervalMs = 15;

  /// 待发小片（FIFO，使用读取游标 `_head` 避免 `removeAt(0)` 的 O(N) 搬移）。
  final List<String> _queue = [];
  int _head = 0;
  bool _pumping = false;
  bool _disposed = false;

  int get _remaining => _queue.length - _head;

  void _compactIfNeeded() {
    if (_head >= _queue.length) {
      _queue.clear();
      _head = 0;
    } else if (_head >= 64 && _head * 2 >= _queue.length) {
      _queue.removeRange(0, _head);
      _head = 0;
    }
  }

  /// 收一段正文。空串忽略；短于一片的直接进队（不做无意义切分）。
  void add(String delta) {
    if (delta.isEmpty || _disposed) return;
    _enqueueRunes(delta);
    PerfBaselineTelemetry.instance.recordSmootherEnqueue(
      charLength: delta.length,
      queueDepth: _remaining,
    );
    if (!_pumping) {
      _pumping = true;
      // 不 await：调用方（框架的事件回调）是同步上下文，
      // 我们只负责把"泵"踢起来，节奏由它自己走。
      unawaited(_pump());
    }
  }

  /// 按 rune 切分入队。
  ///
  /// ⚠️ **必须用 rune**：`String.substring` 按 code unit 切会把
  /// emoji（代理对）与部分生僻汉字切成两半，拼回来就是乱码 U+FFFD。
  void _enqueueRunes(String s) {
    final runes = s.runes.toList(growable: false);
    for (var i = 0; i < runes.length; i += _chunkSize) {
      final end = (i + _chunkSize < runes.length)
          ? i + _chunkSize
          : runes.length;
      _queue.add(String.fromCharCodes(runes, i, end));
    }
  }

  /// 单泵：按节拍把队列里的片一片片发出去。
  Future<void> _pump() async {
    try {
      while (_remaining > 0 && !_disposed) {
        // 已经是最后一片 ⇒ 立刻发，不为它再等一个节拍
        // （否则收尾会平白多拖 15ms，且 flush 前的最后一片会"卡一下"）。
        if (_remaining > 1) {
          await Future<void>.delayed(const Duration(milliseconds: _intervalMs));
          if (_disposed) return;
        }
        if (_remaining <= 0) return;
        final piece = _queue[_head++];
        _compactIfNeeded();
        _emitPiece(piece);
      }
    } finally {
      _pumping = false;
    }
  }

  /// 安全发送单个文本片段，忽略流关闭等出口异常以避免发送泵挂起。
  void _emitPiece(String piece) {
    try {
      PerfBaselineTelemetry.instance.recordSmootherDequeue(
        charLength: piece.length,
        queueDepthAfter: _remaining,
      );
      _emit(piece);
    } catch (_) {
      // 出口抛异常（如事件流已关）⇒ 丢掉这一片，**不让泵挂死**。
      // 绝不能因为一片发不出去就让后续所有片都堵在队列里。
    }
  }

  /// **立刻发完剩余片**并停泵。收尾（`endStep` / `finished` / 失败）必调。
  ///
  /// P04 优化：收尾或积压时合并连续剩余片段一次发出，避免循环逐片触发事件与 O(N) 搬移，
  /// 保持顺序且不跨工具/审批/结束边界。
  void flush() {
    if (_remaining <= 0) return;
    if (_remaining == 1) {
      final piece = _queue[_head++];
      _compactIfNeeded();
      _emitPiece(piece);
      return;
    }
    final merged = StringBuffer();
    while (_head < _queue.length) {
      merged.write(_queue[_head++]);
    }
    _queue.clear();
    _head = 0;
    final out = merged.toString();
    if (out.isNotEmpty) {
      _emitPiece(out);
    }
  }

  /// 永久停用（run 结束后不再接受新内容）。
  void dispose() {
    flush();
    _disposed = true;
  }

  /// 队列里还有多少片（测试用）。
  int get pendingPieces => _remaining;
}
