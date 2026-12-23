/// **任务编排入口** —— 把 `dart_agent_core` 的能力组装成一个可用的 Agent。
///
/// ## 这个类做的事：**组装**，不是**实现**
///
/// 所有"怎么跑"的逻辑都在框架里（`StatefulAgent` 的 think-act-observe 循环、
/// 工具调度、计划、循环检测、状态持久化）。这里只做四件事：
///
/// 1. 按 provider 配置建 `LLMClient`（或直接用注入进来的）
/// 2. 把 [Capabilities] 包成一组 `Tool`
/// 3. 给 `StatefulAgent` 传对参数（含压缩器、控制器、循环检测阈值、预算 hook）
/// 4. 把框架的 `StreamingEvent` 翻译成 [HeraclesEvent] 给 UI
///
/// ## 为什么事件要翻译
///
/// `StreamingEvent.data` 是 `dynamic`，UI 拿到无法安全 switch。
/// 翻译成 sealed class 之后，UI 的 `switch` 是**穷尽检查**的 ——
/// 将来加新事件，编译器会提醒每个 switch 补分支（旧实现靠人记）。
///
/// ## 事件桥为什么必须"产出与消费解耦"
///
/// 旧写法（审计 §3.2）：
///
/// ```dart
/// final bridge = StreamController<HeraclesEvent>();   // 非 broadcast
/// try { … bridge.add(…) … } finally { await bridge.close(); }  // ← 无监听者时永不完成
/// yield* bridge.stream;                               // ← 永远到不了
/// ```
///
/// `await bridge.close()` 在没有监听者时**永不完成**，而监听者是 `yield*`
/// 之后才挂上的 ⇒ 死锁：一个事件都播不出来，UI 一直转圈。
///
/// 现在的形状：**先把 run 跑起来（EventBus 回调往里写），再去 `yield*` 消费**，
/// 并且 **`close()` 绝不被 await**。桥自己缓冲未消费的事件，
/// 生产者与消费者谁先谁后都不影响正确性。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:meta/meta.dart';
import 'package:dio/dio.dart';

import '../capability/capabilities.dart' hide PlanStep;
import '../sub_agent/meta_tools.dart';
import 'subagent_roles.dart';
import '../contract/contract.dart';
import '../context/compaction/compaction_config.dart';
import '../context/compaction/compaction_event.dart';
import '../context/compaction/send_view.dart';
import '../context/compaction/session_memory.dart';
import '../context/memory_context.dart';
import '../context/window_ratio_compressor.dart';
import '../prompt/memory_prompt.dart';
import '../prompt/system_prompt.dart';
import '../prompt/builtin_skills.dart';
import '../tools/tool_factory.dart';
import 'multimodal.dart';
import 'tools/apk_tools.dart';
import 'tools/git_tools.dart';
import 'tools/file_manage_tools.dart';
import 'tools/file_tools.dart';
import 'tools/pet_tools.dart';
import 'tools/image_tools.dart';
import 'tools/settings_tools.dart';
import 'tools/browser_tools.dart';
import 'tools/github_pr_tools.dart';
import 'tools/process_tools.dart';
import 'tools/extended_tools.dart';
import 'tools/info_tools.dart';
import 'tools/interaction_tools.dart';
import 'tools/shell_tools.dart';
import 'v4_extensions.dart';
import 'tools/document_tools.dart';
import 'tools/data_tools.dart';
import 'tools/research_tools.dart';
import 'tools/file_ops_tools.dart';
import 'tools/self_extension_tools.dart';
import 'tools/session_export_tools.dart';
import 'tools/phone_tools.dart';
import 'tools/tool_aliases.dart';
import 'tools/v4_tools.dart';

/// 模型配置（后端视角）。
class BackendConfig {
  const BackendConfig({
    required this.apiKey,
    required this.modelName,
    this.baseUrl = ContractModel.defaultBaseUrl,
    this.provider = BackendProvider.openAiCompatible,
    this.modelWindowTokens = ContractModel.defaultWindowTokens,
    this.maxOutputTokens = ContractModel.maxOutputTokens,
    this.temperature,
    this.summarizerModel,
    this.reasoningEffort,
  });

  final String apiKey;
  final String modelName;
  final String baseUrl;
  final BackendProvider provider;

  /// 模型窗口。决定压缩阈值。
  final int modelWindowTokens;

  /// 单轮输出上限。
  ///
  /// 16384 不是"模型能力上限"，而是**给思考 + 正文留的余量**。
  /// 旧实现用 4096，长补丁会被截断（用户报过"输出无法解析"）。
  final int maxOutputTokens;

  final double? temperature;

  /// **推理档位**（2026-10-24 接线；provider 无关概念，App 的
  /// `ReasoningLevel.reasoningEffort` 传入）。
  ///
  /// 翻译规则：经框架 `ModelConfig.extra['reasoning_effort']` 通道下发，
  /// OpenAI 兼容轨会翻成 wire 的 `reasoning_effort`；Anthropic / Responses
  /// 轨的 client 不读这个键 ⇒ 自然忽略（档位对那两轨暂不生效，如实记录）。
  /// `null` = 不下发（auto / off —— 旧行为）。
  final String? reasoningEffort;

  /// 摘要用的模型（留空 = 用主模型）。
  ///
  /// 建议配一个便宜模型：摘要不需要强推理，但每压缩一次都是一次完整调用。
  final String? summarizerModel;
}

enum BackendProvider {
  /// OpenAI Chat Completions 兼容（DeepSeek / Qwen / Kimi / 中转站…）
  openAiCompatible,

  /// Anthropic Messages
  anthropic,

  /// OpenAI Responses（增量发送，省 token）
  openAiResponses,
}

/// **审批档位**（2026-10-24 接线）—— 对应 App 设置里的三档权限模式。
///
/// 由宿主（App 的 `settings.permission`）显式传入 [RunOptions.approvalMode]；
/// 档位决定**哪些工具在执行前要过用户批准**（见 `_ApprovalHook` 的分类表）。
///
/// ## 三档语义（与 App 侧 `PermissionMode` 的文案逐字对应）
///
/// | 档位 | 语义 | 要批准的 |
/// |---|---|---|
/// | [manual] | 手动审批：每次修改都要确认 | 全部会改状态/有副作用的工具 |
/// | [workspaceAuto] | 工作区内修改自动 | 破坏性三件套 + shell + APK 全家 |
/// | [fullAccess] | 不再询问 | 无（旧行为） |
enum ApprovalMode {
  manual,
  workspaceAuto,
  fullAccess,
}

/// 一次运行的配置。
class RunOptions {
  const RunOptions({
    this.maxTurns = ContractAgent.maxTurns,
    this.maxToolCalls = ContractAgent.maxToolCalls,
    this.enablePlan = true,
    this.systemPrompts = const [],
    this.memory,
    this.memoryNote,
    this.approvalMode = ApprovalMode.fullAccess,
    this.enableSubAgents = false,
    this.delegationHandler,
    this.subAgentConfigs = const <SubAgentRole, BackendConfig>{},
    this.maxSubAgentDepth = ContractAgent.maxSubAgentDepth,
    this.maxParallelSubAgents = ContractAgent.maxParallelSubAgents,
    this.enableSkills = false,

    /// **全链路 trace 目录**（E4，2026-10-24；默认 null = 不记录）。
    ///
    /// 设置后每轮模型调用的**原始请求与响应**（JSON）写入该目录
    /// （turn-N-req.json / turn-N-res.json）—— 这是“逐轮原始输入输出
    /// 可回放”的那一半（工具级 trace 已在会话 .jsonl）。CLI 用 --trace 开；
    /// App 默认关（文件量大，排障时才开）。
    this.traceDir,
    this.autoExtract = false,
    this.verifyCommand,
    this.planMode = PlanMode.auto,
    this.fallbackModelNames = const [],
    this.mcpServers = const [],
    this.requirePlan = false,
    this.reflectOnFailures = 0,
    this.verifyGateCompletion = false,
    this.takeSteerMessage,
    this.takeSubAgentSteer,
    this.continuePolicy = ContinuePolicy.off,
    this.maxRounds = ContractRunContinue.autoMaxRounds,
    this.tokenLimit = ContractRunContinue.runTokenLimit,
    this.resumeFromCheckpoint = const <String, Object?>{},
    this.userSkills = const [],
    this.compaction = const CompactionConfig(),
    this.onPerfStage,
  });

  final int maxTurns;

  /// 一次 run 内最多多少次工具调用（ADR-033 的"真预算"）。
  ///
  /// ⚠️ 这个字段**曾经声明了从不读** ⇒ 预算是一纸空文。
  /// 现在由 [HeraclesAgent] 里的 `_ToolBudgetHook` 真正执行，超限即中止，
  /// 并在 [HeraclesFailed] 里如实回告「已达工具调用上限 N，任务未完成」。
  final int maxToolCalls;

  /// 是否启用计划工具（`write_todos`）。
  ///
  /// `PlanMode.auto` = 注入工具但**让模型自己决定用不用**。
  /// 不用 `PlanMode.must` —— 那是"教练式"提示，强模型不需要，弱模型也学不会。
  final bool enablePlan;

  /// 额外系统提示（追加在默认提示之后）。
  final List<String> systemPrompts;

  /// **结构化三作用域记忆**（2026-10-29 三作用域重设计；**非空时优先**）。
  ///
  /// 由宿主在每次 run 之前读好三处（global / workspace / session）并解析成
  /// [MemoryContext] 传进来（App 侧是 `ScopedMemoryService` + `LocalAgentExecutor`）。
  ///
  /// ## 为什么从 `memoryNote`（一段字符串）改成结构化
  ///
  /// 字符串拼接 = backend 无法做预算、排序与冲突裁决，只能信任宿主；
  /// 而宿主是 Flutter 层，验证强度只有 `flutter test`。结构化之后
  /// 选择/预算/渲染都在 backend 纯 Dart（`memory_prompt.dart`），
  /// 可以被 `dart test` 覆盖 —— 抗幻觉要由架构保证，不靠提示词。
  ///
  /// ## 注入规则（见 `_buildSystemPrompts`）
  ///
  /// · **本字段非空（含全段为空的对象）⇒ 走新渲染器，[memoryNote] 被忽略**；
  /// · 本字段为 `null` ⇒ 回落 `memoryNote`（旧行为，兼容）；
  /// · 两者都不传 ⇒ 行为与加记忆字段之前**完全一致**。
  ///
  /// ## 注入顺序与预算
  ///
  /// global → workspace → session（session 最后 = 最容易变，缓存损失最小），
  /// global+workspace 共享 `ContractMemory.globalWorkspaceInjectMaxChars`、
  /// session 独立 `sessionInjectMaxChars`，两者再按
  /// `min(常量, modelWindowTokens × windowRatioCap)` 自适应。
  /// 详见 `memory_prompt.dart`。
  final MemoryContext? memory;

  /// **长期记忆原文**（跨会话沉淀的项目知识与用户偏好）。
  ///
  /// ⚠️ `@Deprecated`（2026-10-29）：新宿主请用 [memory]（结构化三作用域）。
  /// 本字段**不删**（CLI / 既有测试 / 未升级的宿主仍在用），行为与旧版一致：
  /// `null` 或 trim 后为空 ⇒ 不注入。
  ///
  /// 由宿主（App 的 `GlobalMemory`）在每次 run 之前读好传进来。
  ///
  /// ## 为什么它是 `RunOptions` 的字段，而不是走 `systemPrompts`
  ///
  /// 两个理由：
  /// 1. **语义不同**：`systemPrompts` 是"宿主想追加的固定提示"（通常在一次
  ///    会话里不变）；记忆是**每轮都可能变**的数据。混在一起会让人以为它
  ///    也是静态的。
  /// 2. **注入位置有讲究**：记忆必须拼在默认提示**之后**（见
  ///    `_buildSystemPrompts`）—— 这样默认提示那一段字节不变，缓存前缀
  ///    只在记忆真的变化时才失效。
  ///
  /// ## 缓存代价（必须知道，别以为免费）
  ///
  /// 记忆是**进 system 消息**的 ⇒ 它一变，请求前缀就变。新路径下
  /// 只有 session 段是易变的，global/workspace 稳定段在前，缓存损失更小。
  @Deprecated('用 memory（MemoryContext）替代；本字段仅为兼容保留，不删')
  final String? memoryNote;

  /// **审批档位**（2026-10-24 接线）—— 决定哪些工具执行前要过用户批准。
  ///
  /// ## ⚠️ 库默认值是 [ApprovalMode.fullAccess]（不拦），这是有意的
  ///
  /// 库（backend 包）无法假设宿主有没有 UI：CLI、单测、脚本场景里
  /// 没有"用户"可问，若默认 `manual`，所有会改状态的工具会被
  /// fail-closed 拒掉 —— 既有测试与 CLI 全部变红。所以**库默认 = 旧行为**，
  /// 而把"必须传更严档位"的责任交给**有 UI 的宿主**：
  /// App 的 `LocalAgentExecutor` 恒从 `settings.permission` 显式映射，
  /// 不依赖这里的默认值。
  ///
  /// 实际的拦截由 [_ApprovalHook] 执行；"问谁"由宿主注入的
  /// `AskGate.requestApproval` 决定（白名单也在宿主侧）。
  final ApprovalMode approvalMode;

  /// **子代理**（2026-10-24 接线，H6）—— 开启后模型可以用 `delegate_task`
  /// 把子任务派给一个**干净上下文**的 worker，主上下文只收回最终结论。
  ///
  /// ## 为什么默认关
  ///
  /// 库默认 = 旧行为（21 个工具、无派生），与既有测试/CLI 兼容；
  /// 有 UI 的宿主显式开启（App 传 true）。
  ///
  /// ## 隔离语义（见 [_workerSubAgent]）
  ///
  /// · worker 是**全新 AgentState**（看不到主对话）—— 真隔离，不是 clone；
  /// · worker 的过程事件走**独立事件总线**，就地丢弃 —— 主线程的用量记账
  ///   与 UI 不被污染；
  /// · **hooks 继承**：审批 hook 与预算 hook 是同一个对象 ⇒ worker 的危险
  ///   操作照样弹窗、worker 的调用照样计入任务总预算（防止"派子代理绕过
  ///   预算"）；
  /// · worker 禁止再派生（`disableSubAgents`）—— 深度恒为 1。
  final bool enableSubAgents;
  /// A session-bound runtime replaces both synchronous delegation tools.
  final MetaHandler? delegationHandler;

  /// 可选的专职子代理独立模型配置（`researcher` / `coder` / `reviewer`）。
  /// 未配置的角色默认跟随主控模型。
  final Map<SubAgentRole, BackendConfig> subAgentConfigs;

  /// 多智能体最大递归深度（1 = 仅 Lead 派生子代理，2+ 允许子代理继续派生）。
  final int maxSubAgentDepth;

  /// 单次 `spawn_agents` 允许并行派发的子代理数量上限。
  final int maxParallelSubAgents;

  /// **内置技能**（2026-10-24 接线，S1/S2/S3 的 Skill 层）。
  ///
  /// 开启后系统提示里有技能目录（一行一条），模型按任务用
  /// activate_skills 按需加载全文（渐进披露）—— 平时只花目录的成本。
  /// 库默认关（旧行为）；App 显式开启。清单见 [builtinSkills]。
  final bool enableSkills;

  /// 见 [RunOptions.traceDir] 的 KDoc（E4）。
  final String? traceDir;

  /// **自动提炼记忆**（M5，2026-10-25；默认 false）。
  ///
  /// 开启后任务收尾时用一次**摘要调用**从对话中提炼"值得跨会话保留的
  /// 事实"并写入长期记忆。代价 = 每 run 一次小模型调用 —— opt-in，
  /// 由宿主决定是否承担。失败静默（记忆是锦上添花）。
  final bool autoExtract;

  /// P01 可选性能阶段观测回调（默认 null = 零开销；仅传阶段名/耗时/计数，不含正文）。
  final void Function(String stage, {int? durationMs, int? count})? onPerfStage;

  /// **自验证命令**（H3/K2，2026-10-25；默认 null = 不验证）。
  ///
  /// 设置后：文件写/编辑**成功**时自动经 shell 执行该命令，输出附在
  /// 工具结果里回给模型 —— 模型看到失败立刻修，形成 改→验→修 闭环
  /// （架构级自验证，不靠提示词劝）。无 shell 能力时静默跳过。
  final String? verifyCommand;

  /// **计划模式**（P1，2026-10-25；默认 [PlanMode.auto] = 旧行为）。
  ///
  /// `must` = 架构强制显式分解（框架教练式：模型必须先产出计划才能动工具）
  /// —— 供宿主对"复杂任务不许即兴跑"的场景显式开启；默认 auto 不强制。
  final PlanMode planMode;

  /// **计划前置门禁**（P1，2026-10-25；默认 false）。
  ///
  /// 框架的 `PlanMode.must` 与 auto 行为一致（核查过）—— 这个门禁是我们
  /// 自己的：开启后，模型在产出**第一份计划**（write_todos）之前，
  /// 一切执行类工具调用都被拒绝（读类工具与 ask_user 放行——先看清楚
  /// 再计划）。一旦计划存在，门禁永久放行（模型可自由更新计划）。
  /// "复杂任务不许即兴跑"的架构强制。
  final bool requirePlan;

  /// **连续失败反思**（P3，2026-10-25；默认 0 = 关）。
  ///
  /// 工具连续失败达到这个次数时，注入一条反思指令（"停下来分析根因、
  /// 换方法，不要原样重试"）—— 反思环节由架构触发，不靠模型自觉。
  /// 成功一次即重置计数。
  final int reflectOnFailures;

  /// **MCP 服务器配置**（A1，2026-10-25；默认空 = 不接）。
  ///
  /// 每项 = 一个 MCP 端点（stdio 命令或 HTTP/SSE URL）。非空时
  /// `HeraclesAgent.run` 前先 `McpManager.connectAll`（连不上单个跳过
  /// 并记日志，不炸 run），框架自动注入三层渐进披露：
  /// 目录（系统提示）→ mcp_list_tools 发现 → mcp_call_tool 执行。
  /// run 结束 disconnectAll（MCP 会话不跨 run 存活）。
  final List<Map<String, dynamic>> mcpServers;

  /// **降级模型链**（D3，2026-10-25；默认空 = 不降级）。
  ///
  /// 主模型连续失败（网络/限流/超时）且重试耗尽后，按序切换到
  /// 列表中的备用模型继续当前任务 —— "不把错误直接甩给用户"的落地。
  /// 每个降级发生时播 [HeraclesFallback] 事件（UI 可见"已降级到 X"）。
  ///
  /// ⚠️ 成本说明：备用模型用的是**同一个 provider 配置**（同 baseUrl/Key），
  /// 只是模型名不同 —— 不产生额外费用来源；切换后该 run 内继续用新模型。
  final List<String> fallbackModelNames;

  /// **完成门禁**（P4，2026-10-25；默认 false）。
  ///
  /// 与 [verifyCommand] 配套：本轮发生过文件写/编辑且最后一次自动验证
  /// **失败**时，拒绝任务收尾（onTurnCompletion continueRun），模型必须
  /// 回到修复循环 —— "带病收尾"被架构拦下。默认关（无 verifyCommand 无意义）。
  final bool verifyGateCompletion;

  /// **插队发送的取件回调**（P0，2026-10-30；默认 `null` = 不启用）。
  ///
  /// ## 语义（与"停止"完全不同）
  ///
  /// 用户在一轮**跑着的时候**补一句话（"改用 B 方案"）：不打断在途模型流/
  /// 工具，只在本轮**完整结束之后**、下一轮开始之前把这句话作为一条
  /// `UserMessage` 注入历史 —— 模型下一轮自己比对原任务与插话。
  ///
  /// ## 调用时机与约定
  ///
  /// · 每次**轮结束**（`onTurnCompletion`）调用**一次**；
  /// · 返回 `null` 或纯空白 ⇒ 无插话，正常收尾（`accept`）；
  /// · 返回非空 ⇒ `continueWith([UserMessage.text(text)])`，**本轮不结束**、
  ///   带着插话进入下一轮（注入发生在当前轮完整结束之后，不打断在途流/工具；
  ///   ask/审批挂起时轮不会结束，插话自然排到恢复后的下一轮）；
  /// · 回调应由宿主保证**线程安全**、取一条少一条（同一句不会重复注入）。
  ///
  /// ## 为什么是回调而不是 `List<String>`
  ///
  /// 宿主（App）侧的队列可能在 run 期间被 UI 线程追加；backend 是纯 Dart、
  /// 不该持有可变队列。回调让"谁来取、什么时候取、取完怎么清"都留在宿主层。
  /// 空 `null`（默认）= 不装 hook ⇒ 行为与加这个字段之前**完全一致**。
  /// 轮间插话回调（主代理）：每轮结束取一条用户插话。
  final String? Function()? takeSteerMessage;

  /// 子代理直接对话/插话回调：按 `subagentId` 取一条用户发给该子代理的消息。
  final String? Function(String subagentId)? takeSubAgentSteer;

  /// **用户自定义技能**（V0.4 T1-5，2026-11-02；默认空 = 只有内置三技能）。
  ///
  /// 由宿主从工作区扫描 `SKILL.md` 得到（`SkillRegistry.scan` 的已启用项）。
  /// 注入时与 [builtinSkills] **合并**（内置在前、用户在後；同名时用户覆盖）。
  /// 只增字段 ⇒ 空列表时行为与旧版完全一致。
  final List<SkillEntry> userSkills;

  /// **长任务续跑策略**（V0.4，2026-11-02；默认 [ContinuePolicy.off] = 旧行为）。
  ///
  /// `off` = 跑一轮就停（与今天完全一致）；`ask` = 每轮结束发 `run_stopped`
  /// 等用户确认；`auto` = 自动续跑，最多 [maxRounds] 轮。
  final ContinuePolicy continuePolicy;

  /// 续跑轮数上限（`auto` 默认 [ContractRunContinue.autoMaxRounds] = 3）。
  final int maxRounds;

  /// 本次 run 的 token 上限（默认 [ContractRunContinue.runTokenLimit] = 200 万）。
  /// **轮数与 token 谁先到停谁**。
  final int tokenLimit;

  /// **从 checkpoint 恢复**（V0.4；默认空 Map = 不恢复）。
  ///
  /// 宿主从会话 `.jsonl` 的最后一条 `role:"run_checkpoint"` 行读出来传进来；
  /// backend 据此知道"上次跑到第几轮/花了多少 token/计划是什么"，**不重复消息**、
  /// 不伪造用户消息（续跑用内部 continuation 状态）。
  final Map<String, Object?> resumeFromCheckpoint;

  /// **压缩流水线旋钮**（2026-11-06；默认值全部来自 `ContractCompaction`）。
  ///
  /// 只有需要偏离契约默认值的宿主才传（例如想关掉 Session Memory
  /// 强制每次走模型摘要，或把最近文件从 5 提到 10）。
  /// **窗口与触发线不在这里**：那两项由 `BackendConfig.modelWindowTokens`
  /// 与 `ContractCompression.compressAtRatio` 决定（压缩器会覆盖）。
  final CompactionConfig compaction;
}

/// **续跑策略**（V0.4）：三档，不能混成一个开关。
enum ContinuePolicy {
  /// 跑一轮就停（默认，与旧行为一致）。
  off,

  /// 每轮结束都发 `run_stopped`（`canContinue=true`），等用户确认再跑。
  ask,

  /// 自动续跑，最多 `RunOptions.maxRounds` 轮；到上限仍未完成 ⇒ 停下来问。
  auto,
}

/// **组装好的 Agent**。
class HeraclesAgent {
  /// ## 为什么这里用「显式初始化列表」而不是 initializing formal
  ///
  /// `lints` 的 `prefer_initializing_formals` 建议写成 `this._config`，
  /// 但**命名参数不能以下划线开头**（Dart 直接报
  /// "Named parameters can't start with an underscore"）⇒
  /// 想用 `this._x` 就必须把字段改成公开的，那会把 [HeraclesAgent] 的
  /// 内部状态暴露成可变 API。这里选择保留私有字段 + 公开的命名参数，
  /// 逐条 ignore 这条规则（形状相同的误报，不是"懒得改"）。
  ///
  /// 注意只有 4 处真的会触发：`_caps = capabilities` 与
  /// `_injectedClient = client` 的参数名与字段名不同，本来就不该报。
  HeraclesAgent({
    required BackendConfig config,
    required Capabilities capabilities,
    RunOptions options = const RunOptions(),
    StateStorage? stateStorage,
    AskGate? askGate,
    LLMClient? client,
    bool enableApkTools = true,
  })  : _config = config, // ignore: prefer_initializing_formals
        _caps = capabilities,
        _options = options, // ignore: prefer_initializing_formals
        _stateStorage = stateStorage, // ignore: prefer_initializing_formals
        _askGate = askGate, // ignore: prefer_initializing_formals
        _injectedClient = client,
        _enableApkTools = enableApkTools; // ignore: prefer_initializing_formals

  final BackendConfig _config;
  final Capabilities _caps;
  final bool _enableApkTools;

  /// 本次 `run` 开始时探测到的沙箱就绪状态（2026-10-29）。
  ///
  /// 为什么缓存：事件回调是**同步路径**，不能在里面 `await` 探测。
  /// 每次 `run` 开头探一次就够 —— 一次运行期间沙箱不会突然装好/卸掉。
  /// `null` = 还没探测过（等价于"未就绪"）。
  bool? _sandboxReadyForRun;

  /// 提问门禁（UI 注入）。传 null 表示当前环境不能问用户。
  final AskGate? _askGate;
  final RunOptions _options;
  final StateStorage? _stateStorage;

  /// 注入的 LLM client（测试 / 回放用）。
  ///
  /// `null` = 按 [BackendConfig.provider] 现建一个。**这只是"给一个替身的机会"**，
  /// 不改变任何生产路径的语义：不传就完全走原来的建法。
  final LLMClient? _injectedClient;

  /// 当前状态（agent 循环的持久化载体）。
  ///
  /// 由框架维护：`history` / `plan` / `usages` / `metadata` 都在里面。
  /// **不要自己再存一份** —— 两份状态必然分叉。
  AgentState? _state;

  /// 当前状态（只读视图，给 CLI / 宿主看 turn 数与用量）。
  AgentState? get state => _state;

  /// 本轮 run 用的压缩器（`_drive` 里创建；命令层要读 `lastCompaction`）。
  WindowRatioCompressor? _activeCompressor;

  /// 命令层（`/compact`、`/rewind`）用的压缩器 —— **跨 run 复用**。
  ///
  /// 为什么要跨 run：会话记忆（`SessionMemory`）是**增量**的，
  /// 复用同一个压缩器实例才能"上一轮抽到的目标/约束"延续下来；
  /// 每次新建就等于每次都从零抽（模型刚清掉的老消息里才有那些信息）。
  WindowRatioCompressor? _commandCompressor;

  /// **手动压缩**（`/compact` 命令、UI 的"立即压缩"按钮）。
  ///
  /// ## 与自动压缩的差别（只有两条）
  ///
  /// 1. **不看阈值**：用户说了算，哪怕现在只用了 10%；
  /// 2. [focus] 非空 ⇒ **强制走模型摘要**（"这次只保留 XX 相关"，
  ///    本地规则听不懂这句话）。
  ///
  /// ## 绝不抛
  ///
  /// 任何失败都体现在返回值的 `failureReason` 里（人话，不含 URL/Key），
  /// 命令层可以直接上屏 —— 压缩失败不该让 UI 看到异常栈。
  Future<CompactionEvent> compactNow({String? focus}) async {
    final st = _state;
    final compressor = _commandCompressor ??= _buildCompressor();
    if (st == null) {
      return const CompactionEvent(
        trigger: CompactionTrigger.manual,
        layersRun: <CompactionLayer>[],
        beforeTokens: 0,
        afterTokens: 0,
        elapsedMs: 0,
        usedApi: false,
        keptNotes: 0,
        droppedNotes: 0,
        failureReason: '当前没有会话状态（还没跑过任何一轮），无可压缩的内容',
      );
    }
    return compressor.compactNow(st, focus: focus);
  }

  /// **截断发送视图到最近 [rounds] 轮**（`/rewind` 命令用）。
  ///
  /// ★ **原始会话记录一个字都不动**（用户拍板 Q5）：返回的 [SendView]
  /// 是"下一次请求可以用的历史投影"，会话 `.jsonl` 仍是一条不删的
  /// append-only 记录。命令层拿它去 `run(history:)` 即可。
  SendView sendViewTruncatedTo(int rounds) {
    final st = _state;
    final compressor = _commandCompressor ??= _buildCompressor();
    if (st == null) {
      return const SendView(messages: <LLMMessage>[], estTokens: 0);
    }
    return compressor.sendViewTruncatedTo(st, rounds);
  }

  /// 当前发送视图（不清空、不截断；`clearedRefs` 反映最近一次 micro）。
  SendView buildSendView() {
    final st = _state;
    final compressor = _commandCompressor ??= _buildCompressor();
    if (st == null) {
      return const SendView(messages: <LLMMessage>[], estTokens: 0);
    }
    return compressor.buildSendView(st);
  }

  /// 最近一次压缩事件（本轮 run 优先，其次命令层那次）。
  CompactionEvent? get lastCompactionEvent =>
      _activeCompressor?.lastCompaction ?? _commandCompressor?.lastCompaction;

  /// 压缩事件留档（`CompactionConfig.metricsEnabled` 控制，环形保留）。
  List<CompactionEvent> get compactionEvents =>
      _activeCompressor?.events ?? _commandCompressor?.events ?? const [];

  /// 最近一次用于渲染摘要视图的会话记忆（UI 可展示"当前会话记忆是什么"）。
  SessionMemory? get currentSessionMemory =>
      _activeCompressor?.lastSessionMemory ??
      _commandCompressor?.lastSessionMemory;

  /// **建循环探测器**（2026-11-04 真机修后统一入口）。
  ///
  /// 两处刻意的口径，理由见 [ContractLoop] / [ContractRunContinue.identicalCallThreshold]：
  ///
  /// 1. **阈值 6**（框架默认 5）：判据是"`工具名:参数JSON` 字节完全相同 ×N"，
  ///    长任务里模型偶尔把同一处补丁再打一遍，5 次就中止太紧；
  /// 2. **关掉 LLM 自我诊断分支**（`client/modelConfig` 传 null）：真机上它把
  ///    "在同一个大文件上反复增量编辑"判成打转，**在正常推进时把任务杀了**。
  LoopDetector _buildLoopDetector(LLMClient client, {String? modelName}) =>
      DefaultLoopDetector(
        state: _state!,
        client: ContractLoop.enableSelfDiagnosedLoopCheck ? client : null,
        modelConfig: ContractLoop.enableSelfDiagnosedLoopCheck
            ? _modelConfig(model: modelName)
            : null,
        toolLoopThreshold: ContractRunContinue.identicalCallThreshold,
      );

  /// **建 LLM client**。
  LLMClient _buildClient() {
    final injected = _injectedClient;
    if (injected != null) return injected;
    return buildClientFor(_config);
  }

  /// 按 [BackendConfig] 建 client（静态：/compact 的摘要调用也用它）。
  static LLMClient buildClientFor(BackendConfig config, {int maxRetries = 3}) {
    // ★ 2026-11-04：请求墙钟上限显式给足（框架默认 300 s 对推理模型太紧，
    //   真机上把"首个 chunk 之前的长时间思考"误判成网络故障）。
    final requestTimeout =
        Duration(seconds: ContractModel.requestTimeoutSeconds);
    return switch (config.provider) {
      BackendProvider.openAiCompatible => OpenAIClient(
          maxRetries: maxRetries,
          apiKey: config.apiKey,
          baseUrl: config.baseUrl,
          timeout: requestTimeout,
        ),
      BackendProvider.anthropic => ClaudeClient(
          maxRetries: maxRetries,
          apiKey: config.apiKey,
          baseUrl: config.baseUrl,
          timeout: requestTimeout,
        ),
      BackendProvider.openAiResponses => ResponsesClient(
          maxRetries: maxRetries,
          apiKey: config.apiKey,
          baseUrl: config.baseUrl,
          timeout: requestTimeout,
        ),
    };
  }

  /// 根据当前配置构建传给框架的 [ModelConfig]（含可选模型名与推理档位）。
  ///
  /// #09 真 Key 验证补齐：
  /// · OpenAI 兼容 / Responses 轨：`extra['reasoning_effort']`；
  /// · Anthropic Messages 轨：
  ///   - Claude 3.7 / 4.0 / 4.1 / 4.5 等旧代：`thinking: {'type': 'enabled', 'budget_tokens': ...}`；
  ///   - Claude 4.6+ / 5.x / `claude-fable-*` 等新代：按实测 400 要求走 adaptive thinking
  ///     （`thinking: {'type': 'adaptive'}` + `output_config: {'effort': ...}`）；
  ///   - 开启扩展思考时省略 `temperature`；关闭（`off`/`none`）时省略 `thinking`。
  static final RegExp _legacyAnthropicThinkingModel = RegExp(
    r'claude-(?:3[.-]\d+|(?:sonnet|opus|haiku)-4(?:[.-][015])?(?:-20\d{6}|$))',
  );

  ModelConfig _modelConfig({String? model}) {
    final targetModel = model ?? _config.modelName;
    final effort = _config.reasoningEffort?.trim().toLowerCase();
    if (_config.provider == BackendProvider.anthropic) {
      if (effort == null ||
          effort.isEmpty ||
          effort == 'none' ||
          effort == 'off') {
        return ModelConfig(
          model: targetModel,
          maxTokens: _config.maxOutputTokens,
          temperature: _config.temperature,
        );
      }
      final isLegacy = _legacyAnthropicThinkingModel.hasMatch(
        targetModel.toLowerCase(),
      );
      if (isLegacy) {
        final rawBudget = switch (effort) {
          'low' => 2048,
          'medium' => 6144,
          'xhigh' => 16384,
          _ => 10240, // high / default
        };
        final configuredMax = _config.maxOutputTokens;
        final effectiveMax = configuredMax > rawBudget + 512
            ? configuredMax
            : rawBudget + 2048;
        return ModelConfig(
          model: targetModel,
          maxTokens: effectiveMax,
          // Anthropic 扩展思考要求不传非 1.0 temperature
          temperature: null,
          extra: <String, dynamic>{
            'thinking': <String, dynamic>{
              'type': 'enabled',
              'budget_tokens': rawBudget,
            },
          },
        );
      }
      final adaptiveEffort = switch (effort) {
        'low' => 'low',
        'medium' => 'medium',
        'xhigh' || 'max' => 'max',
        _ => 'high',
      };
      return ModelConfig(
        model: targetModel,
        maxTokens: _config.maxOutputTokens,
        temperature: null,
        extra: <String, dynamic>{
          'thinking': <String, dynamic>{'type': 'adaptive'},
          'output_config': <String, dynamic>{'effort': adaptiveEffort},
        },
      );
    }
    return ModelConfig(
      model: targetModel,
      maxTokens: _config.maxOutputTokens,
      temperature: _config.temperature,
      extra: _config.reasoningEffort == null
          ? null
          : <String, dynamic>{'reasoning_effort': _config.reasoningEffort},
    );
  }

  /// **建压缩器**（2026-11-06：单阈值一次性流水线）。
  ///
  /// ## 三条口径（用户 2026-11-05/06 裁定，别改回去）
  ///
  /// 1. **micro 重新开启**（`enableMicro: true`）：它以前每轮在 40% 线上
  ///    改写历史中段 ⇒ 缓存命中率只有 40%~48%（用户招牌指标要 80%+）。
  ///    现在 micro 只在**压缩事件内**跑一次（流水线阶段 1）；
  /// 2. **单阈值 0.85**：没有 60% 的"提前摘要"，不到线一个字节都不动；
  /// 3. **重载内容由宿主提供**：读 `AGENTS.md` 与"最近改过的文件"是 IO，
  ///    backend 不碰 —— 这里把两个读取器接到工作区能力上（见 [_readWorkspaceFile]）。
  ///
  /// ## 为什么读取器接「工作区能力」而不是 `dart:io`
  ///
  /// backend 是纯 Dart 包（不能 import Flutter，也不知道设备路径）。
  /// `_caps.workspace` 是宿主注入的统一抽象：App 里是 SAF/fs 通道，
  /// CLI 里是本地磁盘。走它两边都不需要特判。
  WindowRatioCompressor _buildCompressor({
    LLMClient? client,
    void Function(int, int, int, int)? onCompressed,
  }) =>
      WindowRatioCompressor(
        client: client ?? _injectedClient ?? buildClientFor(_config),
        modelConfig: _modelConfig(model: _config.summarizerModel),
        modelWindowTokens: _config.modelWindowTokens,
        // ★ 生产开启：只在压缩事件内跑一次，不再每轮改写前缀（见 KDoc）
        enableMicro: true,
        compactionConfig: _options.compaction,
        readProjectFile: _readProjectFile,
        readRecentFile: _readRecentFile,
        onCompressed: onCompressed,
      );

  /// 项目指令读取器（`AGENTS.md`，仓库/工作区根）。
  ///
  /// 读不到返回 null ⇒ 压缩流水线会**跳过并在摘要视图里如实记一条 note**
  /// （绝不假装读过；用户 Q4：复用仓库根 AGENTS.md，不新造格式）。
  Future<String?> _readProjectFile(String fileName) =>
      _readWorkspaceFile(fileName);

  /// "最近修改的文件"读取器（同样走工作区能力；读不到只列路径）。
  Future<String?> _readRecentFile(String path) => _readWorkspaceFile(path);

  /// 经工作区能力读一个文本文件，并**去掉行号前缀**。
  ///
  /// 为什么去行号：能力层 `read` 给回的是 `"   12| 内容"` 这种**给模型定位用**
  /// 的形状（`ContractWorkspace.lineNumberWidth`）。注入摘要视图时行号没有意义，
  /// 还会污染"项目指令"原文（用户会以为 AGENTS.md 里真写着 `   12|`）。
  Future<String?> _readWorkspaceFile(String path) async {
    final ws = _caps.workspace;
    if (ws == null) return null;
    try {
      final result = await ws.read(path);
      if (result is! CapabilitySuccess) return null;
      return _stripLineNumbers(result.data);
    } catch (_) {
      return null;
    }
  }

  /// 去掉 `read` 能力加的行号前缀（`"   12| 内容"` → `"内容"`）。
  static String _stripLineNumbers(String text) {
    if (text.isEmpty) return text;
    final out = StringBuffer();
    for (final line in text.split('\n')) {
      final m = RegExp(r'^\s*\d+\|\s?').firstMatch(line);
      out.writeln(m == null ? line : line.substring(m.end));
    }
    final s = out.toString();
    return s.endsWith('\n') ? s.substring(0, s.length - 1) : s;
  }

  /// **会话摘要**（/compact 用，2026-10-24）—— 一次性 LLM 调用，不进 agent 循环。
  ///
  /// ## 为什么是静态独立方法
  ///
  /// /compact 发生在**两次 run 之间**（用户在输入框敲 /compact）：
  /// 此刻没有 agent 实例、没有 state，只有会话文件里的文本。
  /// 摘要只需要"一段文本进、一段文本出"，走一次裸 `generate` 最省。
  ///
  /// ## 摘要什么（给摘要器的指令要点）
  ///
  /// 保留：用户目标与约束 / 改过的文件与内容 / 关键结论（文件名、行号、
  /// 报错原文、命令返回值）/ 未完成事项。丢弃：寒暄、过程叙述、重复。
  /// 这与压缩摘要的 [summaryEmphasis] 同一立场：**工具的具体结论不能丢**。
  ///
  /// 失败（网络/超时）向上抛，由宿主决定怎么告知 —— **绝不静默返回空**：
  /// 空摘要写进标记行 = 用户以为压了、实际全丢了。
  static Future<String> summarizeTranscript({
    required BackendConfig config,
    required String transcript,
    int maxChars = 4000,
    LLMClient? client,
    /// 用户指定的压缩重点（`/compact focus on …`）。
    ///
    /// 非空时加进**系统提示**（不改写会话正文）：让摘要围绕该主题取舍细节，
    /// 但"目标 / 用户约束 / 涉及文件 / 未决问题"这些骨架仍然必须保留。
    /// 空 = 与原行为完全一致。
    String? focus,
  }) async {
    // `client` 注入点（测试替身用）；生产不传 ⇒ 按配置现建。
    final llm = client ?? buildClientFor(config);
    final system = '你是开发会话的摘要器。把用户给出的会话记录压缩成要点摘要，'
        '供智能体下次继续工作使用。\n'
        '必须保留：\n'
        '1. 用户的目标与约束；\n'
        '2. 已修改/创建的文件，各自改了什么；\n'
        '3. 关键结论（文件名、行号、报错原文、命令返回值）；\n'
        '4. 未完成事项与卡点。\n'
        '丢弃：寒暄、重复、与任务无关的过程叙述。\n'
        '直接输出摘要正文，不要开场白和标题，全文不超过 $maxChars 字符。'
        '${_focusClause(focus)}';
    final msg = await llm.generate(
      [
        SystemMessage(system),
        UserMessage.text(transcript),
      ],
      modelConfig: ModelConfig(
        model: config.modelName,
        maxTokens: 2048,
        temperature: 0.2,
      ),
    );
    return (msg.textOutput ?? '').trim();
  }

  /// **自动提炼记忆**（M5，2026-10-25）—— 任务收尾时从对话中提炼事实。
  ///
  /// 每行一条事实（只收"跨会话有用"的：约定/偏好/踩坑），最多 [max] 条；
  /// 没有值得记的就返回空 —— **绝不硬凑**。解析容错：剥 '- ' 与序号前缀。
  static Future<List<String>> extractMemories({
    required BackendConfig config,
    required String transcript,
    LLMClient? client,
    int max = 3,
  }) async {
    final llm = client ?? buildClientFor(config);
    final msg = await llm.generate(
      [
        SystemMessage('你是记忆提炼器。从开发会话记录里提炼"值得跨会话保留的'
            '事实"（项目约定、用户偏好、踩过的坑），每行一条、以 "- " 开头，'
            '最多 $max 条。只收确定性结论，不收过程叙述；'
            '没有值得记的就输出空。不要输出任何其他内容。'),
        UserMessage.text(transcript),
      ],
      modelConfig: ModelConfig(model: config.modelName, maxTokens: 512),
    );
    final out = <String>[];
    for (var line in (msg.textOutput ?? '').split('\n')) {
      line = line.trim();
      if (line.startsWith('- ')) line = line.substring(2);
      line = line.replaceAll(RegExp(r'^\d+\.\s*'), '');
      if (line.length >= 6) out.add(line);
      if (out.length >= max) break;
    }
    return out;
  }

  /// 结构化笔记落盘（C3/M2）：每次压缩追加一节（时间戳 + 前后规模 +
  /// 保留段的要点摘录）。追加式 —— 笔记本身是任务的"黑匣子记录"。
  static Future<void> _appendNote(
    WorkspaceCapability? ws,
    String sessionId,
    int beforeMessages,
    int beforeTokens,
    int afterTokens,
  ) async {
    if (ws == null) return;
    try {
      const notesDir = '.heracles/notes';
      final path = '$notesDir/$sessionId.md';
      await ws.mkdir(notesDir);
      final existing = await ws.read(path);
      final header = existing is CapabilitySuccess &&
              existing.data.trim().isNotEmpty
          ? '\n\n---\n'
          : '# 任务笔记（自动沉淀：每次上下文压缩时追加）\n';
      final ts = DateTime.now().toIso8601String();
      final note = '$header'
          '## $ts（压缩：$beforeMessages 条 / $beforeTokens→$afterTokens token）\n'
          '--- 以下为压缩时的保留段要点（完整的中间结论在模型记忆里）：\n'
          '（此节为压缩事件记录；详细快照见模型 episodic memory）\n';
      // read+write 全量覆盖式追加（能力层无 append 原语）—— 笔记量小，可接受
      await ws.write(
          path,
          (existing is CapabilitySuccess ? existing.data : '') + note);
    } catch (_) {
      // 静默：笔记失败不影响压缩主链路
    }
  }

  /// 读类工具清单（P1 门禁放行用）：只看不改的都算。
  static bool _isReadTool(String tool) => const {
        'read_file',
        'view_image',
        'list_files',
        'find_files',
        'grep_files',
        'web_fetch',
        'check_device_state',
        'list_settings',
        'ask_user',
        'save_memory',
        'activate_skills',
        'deactivate_skills',
        'create_pet_sprite',
      }.contains(tool);

  /// **上下文构成**（C5，2026-10-24）—— 三块的**估算** token。
  ///
  /// ## 为什么是估算
  ///
  /// 此刻没有 provider 上报值；与压缩器同一套估算规则
  /// （CJK≈1字/token，ASCII≈4字符/token）。UI 必须标"估算"，
  /// 别让用户拿它跟"命中率"（provider 上报口径）对账。
  ///
  /// ## `system` 含什么
  ///
  /// 默认提示 + 宿主追加 + 工作区宪法/快照 + 长期记忆 —— 全部进 system 消息，
  /// 所以合成一块单列（再拆就要跨层穿透，不值得）。
  /// ## 键（INTERFACE.md N2，2026-10-24：固定 7 个，只许新增不许改名）
  ///
  /// · `system`：默认提示 + 宿主追加 + 宪法/快照 + 长期记忆（都进 system 消息）；
  /// · `toolDefs`：工具定义（toolsHistory 最后一次快照）；
  /// · `user` / `assistant` / `toolResults`：按历史消息类型拆分；
  /// · `reasoning`：恒 0 —— thought **不回放**（session_history 取舍②），
  ///   历史里没有推理内容可估；
  /// · `summary`：恒 0 —— 压缩快照在历史里是普通 ModelMessage，结构上
  ///   无法与 assistant 正文区分（框架不给标记），如实给 0 并入 assistant。
  ///
  /// ## 后两块为什么是 0 也要给
  ///
  /// N2：前端环图只认固定键名 —— 0 也是"这一类存在但当前为空"的如实
  /// 表达，比缺席（前端并入"其他"）更诚实。
  Map<String, int> contextBreakdown() {
    final st = _state;
    if (st == null) return const <String, int>{};

    // ★ 2026-11-05（用户要求按"系统提示词 / 工具定义 / 用户消息 / 注入内容 /
    //   技能注入 / 工具结果 / 助手消息"拆）：把原先笼统的 `system` 拆成三段 ——
    //   · 系统提示词 = `defaultSystemPrompt`（人设与环境，字节稳定）
    //   · 注入内容   = 宿主追加提示 + 长期记忆（每轮可能变）
    //   · 技能注入   = 技能系统提示（框架拼进 system 的那一段，单独计量）
    //   三段口径互斥，加起来仍等于原来的 system 总量（不重复计数）。
    final prompts = _buildSystemPrompts();
    final systemPrompt = prompts.isEmpty
        ? 0
        : WindowRatioCompressor.estimateText(prompts.first);
    var injected = 0;
    for (var i = 1; i < prompts.length; i++) {
      injected += WindowRatioCompressor.estimateText(prompts[i]);
    }
    var skills = 0;
    try {
      final part = buildSkillSystemPrompt(
        st,
        _options.enableSkills
            ? <Skill>[
                ...builtinSkills(),
                for (final s in _options.userSkills) s.toFrameworkSkill(),
              ]
            : null,
      );
      if (part != null) skills = WindowRatioCompressor.estimateText(part.content);
    } catch (_) {
      skills = 0; // 计量失败不影响主功能（分项少一块，不编数）
    }
    var user = 0;
    var assistant = 0;
    var toolResults = 0;
    for (final m in st.history.messages) {
      switch (m) {
        case UserMessage():
          user += WindowRatioCompressor.estimateMessageTokens(m);
        case ModelMessage():
          assistant += WindowRatioCompressor.estimateMessageTokens(m);
        case FunctionExecutionResultMessage():
          toolResults += WindowRatioCompressor.estimateMessageTokens(m);
        default:
          break;
      }
    }
    // ★ 2026-11-04：分项按**服务端真值**等比放大后再给 UI。
    //   真机上"分项 20K / 总量 104K"并排出现，用户直接失去信任；
    //   放大后 sum(分项) 精确等于真实总量（见 scaleToRealTotal 的 KDoc）。
    final parts = <String, int>{
      // 新七类（2026-11-05，用户指定的口径与顺序）
      'systemPrompt': systemPrompt,
      'toolDefs': WindowRatioCompressor.estimateToolDefinitions(st),
      'user': user,
      'injected': injected,
      'skills': skills,
      'toolResults': toolResults,
      'assistant': assistant,
      // ⚠️ 2026-11-05：**不再发旧别名 system**。前端会把"不在七类里的键"
      //    合并成「其他」⇒ 屏上出现「系统提示词 2.6K + 其他 2.9K」的**重复计数**
      //    （真机 12:43 抓到）。新前端只认上面七类。
      'reasoning': 0,
      'summary': 0,
    };
    final realPrompt = st.usages.isEmpty ? 0 : st.usages.last.promptTokens;
    return WindowRatioCompressor.scaleToRealTotal(parts, realPrompt);
  }

  /// 构建全部工具（**42 个**）。
  ///
  /// 42 的来源：**各 builder 实际返回数之和**，不是估的：
  /// `buildFileTools` 8 + `buildShellTools` 1 + `buildFileManageTools` 3 +
  /// `buildInfoTools` 2 + `buildApkTools` 5 + `buildInteractionTools` 3 +
  /// `buildGitTools` 11 = 33（core 33，`tools_completeness_test.dart` 的
  /// Schema 门禁覆盖这一组）+ `buildV4Tools` 2（web_search / notify_user）+
  /// `buildDocumentTools` 2（read_document / write_document）+ `buildDataTools` 2
  /// （analyze_table / write_data_report，2026-11-17 1.0 DATA-01）
  /// + `buildResearchTools` 1（write_research_report，1.0 RESEARCH-01）
  /// + `buildFileOpsTools` 1（preview_file_ops，1.0 FILE-01）`n  /// + `buildSessionExportTools` 1（export_session_markdown，1.0 SHARE-01）= 42。
  ///
  /// ⚠️ 2026-11-17 更正：旧注释只写 33，漏了 v4/document 两组（已过时）。
  ///
  /// 历史：旧注释写"18 个"（审计 §3.3 #1）；2026-10-27 加 git 后 21 → 32；
  /// **2026-10-29 记忆三作用域重设计**加 `propose_global_memory` 后 32 → 33
  /// （`save_memory` 新增可选 `scope`，工具数不变）。
  ///
  /// ## git 工具为什么**无条件**列出（不是 caps.git != null 才加）
  ///
  /// 与 APK 五件套同一条纪律（见 `tool_factory.dart` 的 "缺能力也让工具可见"）：
  /// 不列出来 ⇒ 模型从历史里见过这些工具名、会凭记忆乱调 ⇒ 报"未知工具"，
  /// 比"明确说当前环境不支持"更难排查。
  ///
  /// ## 分组顺序即日志阅读顺序：**高频基础 → 危险手段 → 长耗时 → 交互 → 版本控制**
  /// **测试缝**：暴露完整工具清单，防"装配漏接"。
  ///
  /// 历史教训：`Capabilities.git` 加了字段却在装配函数里忘了注入 ⇒
  /// 工具"看得见、一调就不可用"，单测全绿而真机全废。工具清单是模型的手，
  /// 必须有断言证明新工具真的接进了 Agent。
  @visibleForTesting
  List<Tool> toolsForTest({Future<String> Function()? verify}) =>
      _buildTools(verify: verify);

  /// 组装 Agent 可用的全部正式工具及别名转发工具。
  List<Tool> _buildTools({
    Future<String> Function()? verify,
    bool outboundAuthorizedByCommand = false,
    void Function(PendingViewedImage item)? onImageLoaded,
  }) {
    final factory = ToolFactory(_caps);
    // ★ H3/K2（2026-10-25）：verifyCommand 配置后，写/编辑成功自动跑
    //   验证命令（经 shell 能力），输出附在工具结果里回给模型。
    // ★ "先读再改"记账（K1，2026-10-24）：与工具列表同生命周期 ——
    //   App 每次 run 新建 agent ⇒ 恰好 run 级；CLI/测试复用实例 ⇒ 会话级
    //   （从宽取向：读过的文件跨 run 仍算读过）。
    final tracker = EditReadTracker();
    final base = [
      ...buildFileTools(factory, _caps, tracker: tracker, verify: verify),        // 8 个：读/写/编辑/补丁/列/建目录/找/搜
      // ★ 2026-11-23 GATE-SEC-02 补洞：shell 的 input 类命令与 phone_ui 同门禁
      ...buildShellTools(
        factory,
        _caps,
        isOutboundSendAuthorized:
            outboundAuthorizedByCommand ? () => true : null,
      ),       // 1 个：run_shell_command
      ...buildFileManageTools(factory, _caps, tracker: tracker),  // 3 个：删除/移动/复制（有破坏性）
      ...buildInfoTools(factory, _caps),        // 2 个：web_fetch / check_device_state
      if (_enableApkTools) ...buildApkTools(factory, _caps), // 5 个：构建/反编译/重打包/签名/安装（未接线时可关闭）
      ...buildInteractionTools(factory,         // 3 个：ask_user / save_memory / propose_global_memory
          askGate: _askGate, caps: _caps),
      ...buildGitTools(factory, _caps),         // 11 个：5 只读 + 4 改本地 + push + init
      // ★ V0.4 T1-4（2026-11-02）：2 个 —— web_search / notify_user
      //   （能力缺失 ⇒ 一调用就失败并明说；不返回假结果）
      ...buildV4Tools(factory, _caps),
      // ★ V0.4 T1-4（2026-11-02）：read_document（docx/xlsx/pptx/pdf 文本提取）
      ...buildDocumentTools(factory, _caps),
      // ★ 2026-12-07：view_image（查看工作区图片/前端截图，注入多模态视觉上下文）
      ...buildImageTools(factory, _caps, onImageLoaded: onImageLoaded),
      // ★ 2026-12-23：list_settings / update_setting（对话直接修改非密钥 App 设置）
      ...buildSettingsTools(factory, _caps),
      // ★ 2026-12-23：browser_action（自主浏览器操控与前端 JS 报错回喂）
      ...buildBrowserTools(factory, _caps),
      // ★ 2026-12-23：github_pr（PR 与 Issue 读写闭环）
      ...buildGitHubPrTools(factory, _caps),
      // ★ 2026-12-23：process_action（后台常驻进程与交互 stdin）
      ...buildProcessTools(factory, _caps),
      // ★ 2026-12-23：全量扩展原生工具域（工作区/LSP/会话记忆/编排定时/生态/Android媒体）
      ...buildExtendedTools(factory, _caps),
      // ★ 1.0 DATA-01（2026-11-17）：analyze_table（CSV/TSV/XLSX 确定性统计）
      ...buildDataTools(factory, _caps),
      // ★ 1.0 RESEARCH-01（2026-11-17）：write_research_report（来源绑定报告）
      ...buildResearchTools(factory, _caps),
      // ★ 1.0 FILE-01（2026-11-17）：preview_file_ops（批量改名/移动预检，只读）
      ...buildFileOpsTools(factory, _caps),
      // ★ 1.0 SHARE-01（2026-11-17）：export_session_markdown（脱敏导出）
      ...buildSessionExportTools(factory, _caps),
      // ★ 2026-12-10：create_pet_sprite（自定义像素风桌面宠物）
      ...buildPetTools(),
      // ★ 2026-11-27（用户要求）：自我扩展 —— 让用户"发一句提示词"就能
      //   让 agent 自己装 skill / 连 MCP（写工作区 .heracles/ 约定目录）。
      ...buildSelfExtensionTools(factory, _caps),  // 2 个：install_skill / connect_mcp
      // ★ 1.0 DEVICE-01（2026-11-17）：phone_ui（看/点/输入真实手机界面）
      //   ★ 2026-11-23「命令即授权」：本轮命令明确要求发送 ⇒ 放行点发送。
      ...buildPhoneTools(
        factory,
        _caps,
        isOutboundSendAuthorized: outboundAuthorizedByCommand ? () => true : null,
      ),
    ];
    // ★ V0.4 T1-4 别名执行层（2026-11-02）：框架按 `Tool.name` 精确匹配，
    //   所以别名必须作为**独立 Tool 注册**（执行体转调正式工具），光有解析函数不够。
    //   只给已存在的正式工具生成；旧正式名一个不动（别名只增）。
    return [...base, ...buildAliasTools(base)];
  }

  /// **组装 system prompts** —— 默认提示 → 宿主追加 → 长期记忆（三段记忆）。
  ///
  /// ## 顺序不能乱
  ///
  /// 1. `defaultSystemPrompt(_caps)` —— 人设与环境（**字节稳定**，除非能力变了）
  /// 2. `_options.systemPrompts` —— 宿主追加的固定提示
  /// 3. 长期记忆（**放在最后**）：
  ///    · [RunOptions.memory] 非空 ⇒ `renderMemoryContext`（global → workspace →
  ///      session，session 最后 = 最易变）；段内已含来源标注与冲突尾注；
  ///    · 否则回落 [RunOptions.memoryNote]（旧单段渲染，行为不变）。
  ///
  /// ## 为什么记忆必须放最后而不是最前
  ///
  /// 框架 `composeSystemMessage()` 会把这些片段 **`join('\n\n')` 成一条**
  /// SystemMessage，它位于整条请求的**最开头** —— 也就是缓存前缀的最前段。
  ///
  /// - 放最前 ⇒ 记忆一变，**后面所有人设与环境文字的前缀位置全部偏移**，
  ///   那一轮的缓存几乎全废；
  /// - 放最后 ⇒ 前面那两段字节**完全不变**，只有尾部这一段变。
  ///
  /// 前缀缓存的匹配是"最长公共前缀"，所以**把易变的部分尽量往后放**是
  /// 唯一能少付代价的做法。这也解释了为什么 `memoryNote` 没被塞进
  /// `defaultSystemPrompt()` 里。
  ///
  /// ## [task] 为什么是参数
  ///
  /// 记忆是**检索式注入**：按当前任务的关键词排序（见 `memory_prompt.dart`）。
  /// 同一份 [RunOptions.memory] 在不同任务下渲染结果可能不同（这是检索式注入
  /// 的固有代价：随任务变化的那一轮前缀缓存会重建）。`contextBreakdown()`
  /// 没有任务上下文 ⇒ 传空串（纯 `createdAt` 排序），只用于估算。
  List<String> _buildSystemPrompts({String task = ''}) {
    final prompts = <String>[
      defaultSystemPrompt(_caps),
      if (_options.enableSubAgents && _options.delegationHandler != null)
        '可在同一轮调用 delegate_task 派发最多三个独立任务。'
        '只传必要背景和工具权限。派发后自动挂起，收到结果后验证证据并汇总。'
        '用户可随时插话。需要时调用 update_subtask、send_agent_message 或 control_agent。'
      else if (_options.enableSubAgents)
        '## 多智能体团队协作（Lead 模式）\n'
            '- 你是团队 **Lead（主控智能体）**，直接与用户对话并协调团队成员（`researcher` 只读调研员、`coder` 实现员、`reviewer` 审查员）。\n'
            '- 遇到多模块调研、实现+审查流水线、或可拆分并行的复杂任务时，优先调用 `spawn_agents` 组建团队协作。\n'
            '- 若下游任务依赖上游产出（如先 `researcher` 调研再 `coder` 实现再 `reviewer` 审查），在任务上填 `depends_on`（如 `["researcher"]` / `["coder"]`），系统会自动分波次执行并把上游 `team_handoff` 交付包传递给下游队友。\n'
            '- 若用户消息以 `@调研员` / `@实现员` / `@审查员`（或 `@researcher` / `@coder` / `@reviewer`）开头，直接通过 `spawn_agents` 派发给对应角色并如实转达其回复。\n'
            '- 团队成员全部完成后，由你作为 Lead 汇总结论并交付给用户。',
      ..._options.systemPrompts,
    ];

    // trim 后再判空：模型/存储可能塞进纯空白，那种情况不该注入一个空段落
    // （空段落会白白改变前缀字节，却不带任何信息）。
    final memory = _options.memory;
    if (memory != null) {
      // ★ 2026-10-29 新路径：结构化三作用域。
      //   注意"非空优先"是**字段非空**优先 —— 即使三段都空也不回落 memoryNote，
      //   否则"宿主已升级、本轮恰好没记忆"会突然冒出旧格式的全局原文。
      final rendered = renderMemoryContext(
        memory,
        task: task,
        windowTokens: _config.modelWindowTokens,
      );
      if (rendered.trim().isNotEmpty) prompts.add(rendered);
    } else {
      // ignore: deprecated_member_use_from_same_package
      final note = _options.memoryNote;
      if (note != null && note.trim().isNotEmpty) {
        prompts.add(renderMemory(note));
      }
    }
    return prompts;
  }

  /// **跑一次完整任务**，边走边播事件。
  ///
  /// 返回的 Stream 在任务结束时关闭。取消用 `cancelToken`。
  ///
  /// ## 顺序（bug #2 的修法）
  ///
  /// 1. 建桥（`StreamController`，**不 await 它的 close**）
  /// 2. **先把 run 驱动起来**（`_drive` 是个不等待的 Future）
  /// 3. 再 `yield* bridge.stream` 消费 —— 此时监听者已挂上
  ///
  /// 第 2 步先于第 3 步是关键：即便 `_drive` 在第一个 await 前就同步写了几个
  /// 事件，`StreamController` 也会缓冲它们，等第 3 步订阅后按序吐出。
  /// ## [history]：**跨轮记忆的唯一入口**
  ///
  /// 不传 ⇒ 行为与以前完全一样（每次 run 都从空 state 开始）。
  /// 传了 ⇒ 这些消息会**原样成为 `state.history` 的开头**，本轮的用户请求
  /// 追加在它们**之后**（append-only，绝不重排 —— 前缀缓存靠它）。
  ///
  /// ### 为什么必须由调用方注入，而不是这里自己去读会话文件
  ///
  /// 后端是**纯 Dart 包，不碰存储**（`heracles_backend.dart` 的硬约束：
  /// 不 import Flutter / 不 import dart:ui，也不该知道 SAF 或 `.jsonl` 在哪）。
  /// 会话存储由宿主（App 的 `SessionStore` / 将来的 CLI）负责，
  /// 这里只接受"已经翻译好的框架消息"。
  ///
  /// ### 传进来的历史**不做校验、不做去重**
  ///
  /// 因为校验必然要猜（"这条 assistant 算不算数"），而猜错会静默改坏上下文。
  /// 责任边界很硬：**调用方保证 history 是干净的、按时间正序、且不含本轮请求**。
  /// 若把本轮请求也塞进来，模型会看到两遍同一条用户消息 —— 见
  /// `LocalAgentExecutor` 里"排除本轮刚写进去的 user 行"那段。
  Stream<HeraclesEvent> run(
    String userRequest, {
    List<LLMMessage>? history,
    /// **图片输入**（2026-10-23 补：此前这里只有 String，
    /// 附件在 App 侧就被丢掉了 —— 模型根本收不到图）。
    ///
    /// 用 [ImageInput]（base64 + mime）而不是框架的 `ImagePart`：
    /// 宿主不该依赖 `dart_agent_core`（见 `multimodal.dart` 的说明）。
    ///
    /// 调用方负责**能力判断**（模型不支持视觉时不要传，否则 provider 会 400
    /// 或静默忽略 —— 后者更糟，用户会以为模型看过图）。
    List<ImageInput>? images,
    List<HeraclesPlanStep>? initialPlan,
    CancelToken? cancelToken,
  }) async* {
    final bridge = StreamController<HeraclesEvent>();

    // ★ 2026-10-29：run 开始时探一次沙箱就绪状态（给工具卡标题用）。
    //   探测失败按"未就绪"处理 —— 事件层的提示宁可保守，也不要骗 UI 说在沙箱里跑。
    _sandboxReadyForRun = null;
    final sandbox = _caps.sandbox;
    if (sandbox != null) {
      try {
        _sandboxReadyForRun = await sandbox.isReady();
      } catch (_) {
        _sandboxReadyForRun = false;
      }
    }

    // 驱动整个 run（它自己负责把事件写进 bridge，并在结束时 close）。
    final runner = _drive(
      userRequest,
      bridge,
      history: history,
      images: images,
      initialPlan: initialPlan,
      cancelToken: cancelToken,
    );

    try {
      yield* bridge.stream;
    } finally {
      // 消费端提前取消时也要等生产者收尾，避免留下悬空的 run。
      await runner;
    }
  }

  /// 构造本轮的首条用户消息：**文本 + 可选图片**。
  ///
  /// ## 为什么单独抽出来
  ///
  /// 旧实现是 `[UserMessage.text(userRequest)]` —— 硬编码成**纯文本**，
  /// 于是无论 App 侧传了什么附件，模型都只看得到文字。
  /// 用户那句质问（"大模型都有识图，为什么给 agent 后就不能了？"）的
  /// 最后一环就在这行。
  ///
  /// ## 顺序
  ///
  /// `[TextPart(用户文字), ...图片]` —— 文字在前，图在后。
  /// 用户问"这张图里是什么"时，先读问题再看图，符合对话直觉；
  /// 反过来（图在前）部分模型会把图当成"历史附件"而忽略。
  ///
  /// ## 没有图片时
  ///
  /// 完全走老路径（`UserMessage.text`），**不改动既有行为**。
  List<LLMMessage> _firstMessage(
    String userRequest,
    List<ImageInput>? images,
  ) {
    if (images == null || images.isEmpty) {
      return [UserMessage.text(userRequest)];
    }
    return [
      UserMessage(<UserContentPart>[
        TextPart(userRequest),
        ...buildImageParts(images),
      ]),
    ];
  }

  /// 真正的执行体：框架循环 → 事件桥。
  Future<void> _drive(
    String userRequest,
    StreamController<HeraclesEvent> bridge, {
    List<LLMMessage>? history,
    List<ImageInput>? images,
    List<HeraclesPlanStep>? initialPlan,
    CancelToken? cancelToken,
  }) async {
    final emit = _Emitter(bridge);
    final wallClock = Stopwatch()..start();
    var totalToolCalls = 0;
    var totalTokens = 0;
    var runStoppedEmitted = false;
    var budgetReached = false;

    /// **V0.4 重试记账**：框架 `LLMRetryingEvent` 次数 + 最后一次重试原因。
    ///
    /// 用来判断"**重试耗尽**"：框架只有 5 个异常码（无 timeout/network），
    /// 所以超时/网络只能靠"重试发生过且最终仍失败"来归类 —— 否则
    /// `provider_timeout`/`network` 这两个 reason 永远没有来源。
    var retryCount = 0;
    String? lastRetryReason;

    /// **V0.4 checkpoint 恢复**：上次跑到第几轮（null = 不是恢复）。
    ///
    /// 宿主从会话最后一条 `role:"run_checkpoint"` 行读出 `round` 传进来；
    /// 这里用它算 `resumedFromRound` 并作为轮次基准（不重复已完成的轮）。
    final resumedFromRound =
        _options.resumeFromCheckpoint['round'] is num
            ? (_options.resumeFromCheckpoint['round'] as num).toInt()
            : null;
    final roundBase = resumedFromRound ?? 0;

    /// **最新计划步骤**（B8 P0，2026-10-30）：`PlanChangedEvent` 处缓存。
    ///
    /// 终态收尾时据此判断"计划是否真的做完了"（全部 `done`/`cancelled`）。
    /// 空 = 本轮从来没有计划 ⇒ 终态**不发** `plan_closed`。
    var lastPlanSteps = const <HeraclesPlanStep>[];

    /// `plan_closed` 是否已经发过（三处收尾共用 **一个** helper ⇒ 只发一次）。
    ///
    /// 为什么要有这个闩：成功分支在 `try` 里发、失败分支在 `catch` 里发，
    /// 而框架"先抛异常再走 catch"的路径可能让收尾被走到多次（降级重跑也会
    /// 重新进 `try`）。没有闩就会重复播同一个终态，UI 会收到两条 plan_closed。
    var planClosedEmitted = false;

    /// **统一发计划终态**（B8 P0）：无计划不发，已有过不发。
    ///
    /// [reachedGoal] = 计划里每一步都 `done`/`cancelled`；
    /// [reason] 只在 `false` 时给人话（取消/失败/中断），**不带堆栈/内部 id**。
    void emitPlanClosed({required bool reachedGoal, String? reason}) {
      if (lastPlanSteps.isEmpty) return;
      if (planClosedEmitted) return;
      planClosedEmitted = true;
      emit(HeraclesPlanClosed(reachedGoal: reachedGoal, reason: reason));
    }

    /// **V0.4：失败/超限收尾时发一次 `run_stopped`**（只增事件，不改旧 failed 语义）。
    ///
    /// 只对“不是普通错误”的停止发：轮次上限、token/工具预算、超时/网络、用户取消。
    /// 普通异常仍只发 `failed`，避免 UI 同时显示“失败”和“可继续”两种终态。
    void emitRunStoppedForFailure(String reason, {required bool cancelled}) {
      if (runStoppedEmitted) return;
      final classified = classifyFailureStop(
        reason: reason,
        cancelled: cancelled,
        budgetReached: budgetReached,
        retryCount: retryCount,
        lastRetryReason: lastRetryReason,
        policyOff: _options.continuePolicy == ContinuePolicy.off,
      );
      final stop = classified.reason;
      final canContinue = classified.canContinue;      if (stop == null) return;
      runStoppedEmitted = true;
      emit(HeraclesRunStopped(
        reason: stop,
        round: roundBase + 1,
        maxRounds: _options.maxRounds,
        tokensSpent: totalTokens,
        tokensLimit: _options.tokenLimit,
        canContinue: canContinue,
        errorSummary: reason,
        resumedFromRound: resumedFromRound,
      ));
    }

    /// **本轮模型最后一次给出的正文**（`AfterCallLLMEvent` 捕获）。
    ///
    /// `null` = 本轮模型一次正文都没出（纯工具调用轮 / 异常 / 预算耗尽）。
    ///
    /// ## 为什么这个值比"倒扫 history"可靠
    ///
    /// 它是**事件流里的真实输出**，不受历史被压缩改写的影响：
    /// - 压缩把 `state.history.messages` 截短 ⇒ 倒扫会越界变空；
    /// - 压缩往头部插 ack ⇒ 倒扫会把英文客套话当答案。
    ///
    /// 这两个坑都只在"压缩真的发生过"的 run 里现形，所以以前没被测出来。
    String? lastTurnText;

    /// 框架自己播报过的失败原因（`OnAgentExceptionEvent` / `OnAgentErrorEvent`）。
    ///
    /// 只用来**排障**与**兜底措辞**，不再直接播成 `HeraclesFailed` ——
    /// 否则同一条失败会播两遍（见下面两个 `controller.on<…>` 的注释）。
    String? frameworkError;
    final pendingToolStart = <String, Stopwatch>{};

    final client = _buildClient();
    final controller = AgentController();

    // ---- 计划自动推进（P0，2026-10-31）----
    //
    // 只在启用计划时装。**同一个实例**贯穿初始 run 与两次降级重跑 ——
    // 自动推进记账（"哪些步已经自动推过"）必须跟计划走，不能因换模型重置；
    // 模型主动 `write_todos` 覆盖时由 [noteExternalPlan] 重置记账。
    // 注意：必须声明在 `controller.on<PlanChangedEvent>` 注册**之前**。
    final planProgressHook = _options.enablePlan ? _PlanProgressHook() : null;

    // ---- 把框架的 Controller 事件转成我们的 HeraclesEvent ----
    controller.on<LLMChunkEvent>((e) {
      // ⚠️ 字段是 `response`（ModelMessage），不是 `chunk`
      //
      // ★ 2026-10-22：思考（`thought`）现在**单独成一条事件** ★
      //
      // ## 为什么以前一个字都不取、现在取
      //
      // 以前的注释写着"旧实现有过'思考被当答案'的事故"。但那个事故的**真原因
      // 不是"取了 thought"，而是"把 thought 和正文混成一路"**。
      // ⇒ 正确做法是**分开取、分开播**，而不是干脆不取：
      //
      // · `HeraclesThoughtDelta` ⇒ UI 的「思考」行（默认折叠，想看点开）
      // · `HeraclesTextDelta`    ⇒ 正文（最终回答**只认它**）
      //
      // ⚠️ 纪律：这两条在 App 侧也必须保持分离，**永远不许合并**。
      final thought = e.response.thought;
      if (thought != null && thought.isNotEmpty) {
        emit(HeraclesThoughtDelta(thought));
      }
      final text = e.response.textOutput;
      if (text != null && text.isNotEmpty) {
        emit(HeraclesTextDelta(text));
      }
    });
    controller.on<LLMRetryingEvent>((e) {
      // ⚠️ 字段是 `reason`（String），不是 `error`
      emit(HeraclesRetrying(e.reason));
      // ★ V0.4（2026-11-02）：累计重试次数 + 记最后一次重试原因 ——
      //   用于判断"是否重试耗尽"（耗尽后 provider_timeout/network 才有来源）。
      retryCount++;
      lastRetryReason = e.reason;
    });
    controller.on<AfterToolCallEvent>((e) {
      totalToolCalls++;
      // ⚠️ 耗时按 **call id** 配对，不按工具名 ——
      //    框架是 `Future.wait` 并行执行，同名调用的耗时按名字取必然错乱。
      final sw = pendingToolStart.remove(e.result.id);
      emit(HeraclesToolFinished(
        toolName: e.result.name,
        isError: e.result.isError,
        output: _flattenContent(e.result.content),
        durationMs: sw?.elapsedMilliseconds ?? 0,
        metadata: e.result.metadata,
        id: e.result.id,
      ));
    });
    controller.on<PlanChangedEvent>((e) {
      final plan = e.plan;
      // ★ P0（2026-10-31）：区分"模型主动更新"与"自动推进"。
      //   自动推进帧（本 hook 自己发的）不影响记账；模型帧重置记账。
      planProgressHook?.noteExternalPlan(plan);
      final steps = [
        for (final s in plan.steps)
          HeraclesPlanStep(s.description, _mapStatus(s.status)),
      ];
      // B8 P0：缓存最新计划 —— 收尾时据此判定 reachedGoal。
      lastPlanSteps = steps;
      emit(HeraclesPlanUpdated(steps: steps));
    });
    controller.on<AfterCallLLMEvent>((e) {
      // ★★ 2026-10-23：**在这里捕获本轮正文**（比"结束时倒扫历史"可靠得多）★★
      //
      // ## 为什么必须改成捕获，而不是倒扫 `state.history`
      //
      // 旧实现是 run 结束时"从历史末尾倒着找第一条有正文的 ModelMessage"。
      // 上下文压缩一旦发生，这条就同时踩两个坑：
      //
      // 1. **历史被截短** ⇒ 越界守卫 `startIndex >= msgs.length` 直接返回空串
      //    ⇒ 压缩过的那一轮**最终回答变成空**（UI 上"模型答完了但没有回答"）。
      // 2. **框架会往保留段头部插一条 ack**：
      //    `ModelMessage(textOutput: "Got it. Thanks for the additional context!")`
      //    （`context_compressor.dart:175-178`）。倒扫会把这句**英文客套话
      //    当成最终回答显示给用户** —— 这正是本项目反复警告的"假信息"。
      //
      // ## 为什么 AfterCallLLMEvent 天然排除这两件事
      //
      // 它由框架的**主循环**在每次模型调用后 publish（`stateful_agent.dart:1173`）。
      // 而压缩器的摘要调用是 `LLMBasedContextCompressor` 内部直接
      // `client.generate(...)`，**不经过主循环、不 publish 这个事件** ⇒
      // 摘要调用与那条 ack 都不会被捕获。这是结构上的保证，不是靠字符串匹配。
      //
      // ## 为什么只保留"最后一条有正文的"
      //
      // 一轮里可能有多条 ModelMessage（先出工具调用、再出正文）。用户看到的
      // "最终回答"是**最后一条有正文的**那条。空正文的（纯工具调用轮）跳过。
      final text = e.response.textOutput;
      if (text != null && text.trim().isNotEmpty) {
        lastTurnText = text;
      }

      // ★ 2026-10-22：**逐轮用量记账**（此前完全缺失 —— 旧 Kotlin 的
      // `TurnRecord.cachedTokens/promptTokens/outputTokens` 在迁移中丢了，
      // 导致 App 的用量面板/顶栏命中率/右侧边栏全部"不可用"）。
      //
      // 数据源是框架 `ModelMessage.usage`（provider 上报的原值）。
      // ⚠️ 缓存字段必须区分**"上报了 0"与"没上报"**（`02-契约规范` §3.4：
      // 未上报时 UI 必须显示"不可用"，**不得用 0 代替** —— 0 会被读成"缓存坏了"）。
      final u = e.response.usage;
      if (u == null) return;
      // ★ 原始用量**只在 debug 构建**打一行（assert 在 release 被剥掉）。
      //
      // ## 为什么必须有这一行
      //
      // "命中缓存率"这个数的**唯一权威来源是服务端返回的 usage**。各家字段名
      // 不同（OpenAI 在 `prompt_tokens_details` 里、Anthropic 是
      // `cache_read_input_tokens`、**DeepSeek 是顶层的 `prompt_cache_hit_tokens`**），
      // 中转站还可能改字段。字段名猜错 ⇒ UI 永远显示一个假的低值，
      // 而**看代码是看不出来的**（代码只是"没匹配上"）。
      //
      // 所以：把原样 usage 打出来，按**实测字段**对齐，而不是按文档猜。
      // 用量里没有 API Key，打印是安全的。
      assert(() {
        // ignore: avoid_print
        print('[heracles][usage] ${u.originalUsage}');
        return true;
      }());
      emit(HeraclesTurnUsage(
        // ★ 口径统一（2026-10-23）：`promptTokens` 一律表示**整段 prompt**
        //   （**含**已命中的部分），命中率由消费方算 `cached / promptTokens`。
        //
        // ## 为什么必须在这里规范化（真机数据）
        //
        // 实测（设备 e35e48c6，中转站返回的原始 usage）：
        // ```
        // prompt_tokens: 5468, prompt_tokens_details: {cached_tokens: 5376}
        // ```
        // 即**真实命中率 98.3%**。但旧算法是 `cached / (cached + prompt)`，
        // 把"整段"和"其中的命中部分"**又加了一遍** ⇒ 5376/(5376+5468) = **49.6%**，
        // 顶栏长期显示 ~50%；用户因此报"命中缓存率太低了"。
        //
        // 这不是算错一个数：`prompt_tokens` 在 OpenAI/DeepSeek 系里是**整段**，
        // 而在 Anthropic 系里 `input_tokens` **只是未命中部分**（命中数在
        // `cache_read_input_tokens`）。两种语义混在一起用同一个公式，
        // 必然有一家是错的 ⇒ 规范化只能发生在**知道 wire 的地方**（这里）。
        promptTokens: _fullPromptTokens(u),
        outputTokens: u.completionTokens,
        cachedTokens: _cachedFrom(u),
      ));
      totalTokens += _fullPromptTokens(u) + u.completionTokens;
    });
    controller.on<OnAgentExceptionEvent>((e) {
      // ⚠️ 字段是 `error`（Exception），不是 `exception`
      //
      // ★ **只在没有别的出口会说这件事时才发**（2026-10-22 修重复事件）★
      //
      // ## 踩到的 bug
      //
      // 框架在抛 `AgentException` 时**先发这个 controller 事件、再让
      // `runStream()` 抛出**。于是失败原因被播了两遍：
      //   ① 这里 → `HeraclesFailed("检测到循环…")`
      //   ② `_drive` 的 `on AgentException catch` → `HeraclesFailed(...)` 又一遍
      //
      // 后果不只是"日志多一行"：UI 侧 `kFailed` 会走 `_reportRunFailure`，
      // 那条路会**往会话里追加一条失败消息并弹红条** ⇒ 用户看到两个红条、
      // 会话里两条重复的失败记录。而 `HeraclesFailed` 是终态事件，
      // 出现在终态之后的第二条没有任何合法语义。
      //
      // ⇒ 这个事件退化成"**兜底通道**"：只在 `_drive` 的 catch **不会**覆盖
      //    的路径上没有意义（catch 一定会覆盖），所以它自己不再发事件。
      //    保留订阅是为了留下 `lastFrameworkError` 供排障，而不是为了播报。
      frameworkError ??= _describeException(e.error);
    });
    controller.on<OnAgentErrorEvent>((e) {
      // ⚠️ `error` 是 String（非 nullable）
      //
      // 同上：`runStream()` 会因为错误结束并把原因抛给我们，这里不重复播。
      frameworkError ??= e.error;
    });

    // ---- 压缩器（2026-11-06：单阈值一次性流水线）----
    //
    // 详细理由见 [_buildCompressor] 的 KDoc。
    //
    // ## 压缩时机（框架控制，不是我们）
    //
    // 框架在**每一轮循环的最开头、请求发出之前**调 `compress(state)`
    // （`stateful_agent.dart` 的 `while (true)` 里）⇒ "任务跑到一半也能压缩后继续"
    // 天生成立。但**压不压**由压缩器自己判：不到 0.85 线一个字节都不动。
    //
    // ## onCompressed：把"压缩真的发生了"播给 UI
    //
    // 回调只在**历史真的变了**时触发（见 `WindowRatioCompressor._afterRun`），
    // 所以这里不用再判断一次 —— 别在两处判同一件事，将来会分叉。
    final summarizerClient = _config.summarizerModel == null ? null : _buildClient();
    final compressor = _buildCompressor(
      client: summarizerClient ?? client,
      onCompressed: (beforeMessages, afterMessages, beforeTokens, afterTokens) {
        emit(HeraclesContextCompressed(
          beforeMessages: beforeMessages,
          afterMessages: afterMessages,
          beforeTokens: beforeTokens,
          afterTokens: afterTokens,
        ));
        // ★ C3/M2（2026-10-25）：压缩发生 ⇒ 结构化快照同时沉淀为**可读笔记**。
        //   框架的 XML 快照只在 episodic memory 里（进程内）；这份笔记
        //   落到工作区 .heracles/notes/<会话>.md —— 长任务的中间结论
        //   （当前目标/已知事实/最近动作）与对话历史分离、跨重启可见。
        //   失败静默（笔记是增强）。
        _appendNote(_caps.workspace, _state!.sessionId, beforeMessages,
            beforeTokens, afterTokens);
      },
    );
    _activeCompressor = compressor;

    // ---- 工具调用预算（ADR-033 的"真预算"）----
    //
    // 数在 `beforeToolCall` 上：**模型每发起一次工具调用就算一次**，
    // 不论那一次最终成功还是失败 —— 预算是"模型挥霍了多少次机会"，
    // 不是"成功了几次"。超限时 `abort` 让框架抛 `AgentException`，
    // 由下面的 catch 统一翻译成一句人话。
    final budgetHook = _ToolBudgetHook(
      maxToolCalls: _options.maxToolCalls,
      onExceeded: () => budgetReached = true,
      // ★ 预警（E5，2026-10-24）：75%/90% 各播一次，让用户在熔断**前**
      //   就知道"快烧完了"，而不是等硬熔断才第一次听说。
      onWarning: (used, limit) =>
          emit(HeraclesBudgetWarning(used: used, limit: limit)),
    );

    // ---- 审批门禁（2026-10-24 接线）----
    //
    // 挂在同一个 `beforeToolCall` 上，排在预算之后：先算预算再谈批准 ——
    // 预算烧完直接终止，不为一个注定要被拦下的调用弹窗。
    // 注意被拒绝的调用**也计入预算**：它是模型的一次"挥霍"，
    // 否则"拒绝→模型换着花样重试"可以无限循环。
    final approvalHook = _ApprovalHook(
      mode: _options.approvalMode,
      gate: _askGate,
    );

    // ---- 计划自动推进（P0，2026-10-31）----
    //
    // （实例在上方 `controller` 之后创建；此处保留说明）

    // ---- 组装 StatefulAgent ----
    //
    // ## 跨轮记忆（2026-10-23 修）
    //
    // ### 修之前为什么"模型记不住上一轮"
    //
    // `_state ??= AgentState(...)` 意味着：**只要这个 `HeraclesAgent` 实例是
    // 新建的，`_state` 就是 null ⇒ 从空历史开始**。而 App 侧每次 run 都
    // `new HeraclesAgent(...)`（`local_agent.dart`），于是每一轮都是全新会话 ——
    // 模型看不到上一轮的 user/assistant，表现就是"它忘了我们刚才在聊什么"。
    // 这同时也是缓存命中率只有 1% 的主因：**每条请求的前缀几乎全变**。
    //
    // ### 现在的规则（三条，别改）
    //
    // 1. **有 history 就以它为准**重建 state —— 即使 `_state` 已存在。
    //    理由：调用方（App）从会话文件读到的才是**唯一真相**；同一个
    //    `HeraclesAgent` 实例被复用时若沿用旧 `_state`，会与文件分叉
    //    （两边各自 append，越用越乱）。
    // 2. **没有 history 才退回 `_state ??=`** —— 保住"同一实例连续跑两轮"
    //    这个老行为（测试与 CLI 依赖它），**向后兼容**。
    // 3. history 是**原样**放进去的（`AgentMessageHistory(messages: history)`），
    //    不重排、不去重、不裁剪 —— 裁剪是调用方的事（它才知道哪些能丢）。
    //
    // ⚠️ `AgentMessageHistory` 的 `messages` 是**可变的 List**，且框架会继续
    //    往里 `add`（`state.history.messages.add(...)`）。所以这里传
    //    `List.of(history)` 而不是直接把调用方的 list 递进去 —— 否则框架
    //    会**往调用方那个列表里塞消息**，调用方复用它就会看到被污染的数据。
    if (history != null && history.isNotEmpty) {
      _state = AgentState(
        sessionId: _state?.sessionId ?? _newSessionId(),
        history: AgentMessageHistory(messages: List<LLMMessage>.of(history)),
      );
    } else {
      _state ??= AgentState(sessionId: _newSessionId());
    }

    // ★ 2026-12-10（中断续跑计划恢复）：
    //   上一轮任务分步中断、用户说“继续”时，宿主把未完成计划经 initialPlan 传入。
    //   这里把 PlanState 填回 _state.plan，确保：
    //   1) 立即推送 HeraclesPlanUpdated，让灵动岛立刻退出“已中断”恢复推进态；
    //   2) _PlanProgressHook 在执行类工具完成后能继续自动推进剩余步骤；
    //   3) 在当轮用户消息尾部附注未完成步骤清单（不破坏静态系统前缀缓存），
    //      引导模型按步骤续跑并用 write_todos 标完（若用户开启全新任务则替换/清空）。
    String? restoredPlanNote;
    if (_options.enablePlan && initialPlan != null && initialPlan.isNotEmpty) {
      final hasUnfinished = initialPlan.any(
        (s) =>
            s.status != HeraclesPlanStatus.done &&
            s.status != HeraclesPlanStatus.cancelled,
      );
      if (hasUnfinished) {
        final planSteps = <PlanStep>[
          for (final s in initialPlan)
            PlanStep(
              description: s.text,
              status: switch (s.status) {
                HeraclesPlanStatus.done => StepStatus.completed,
                HeraclesPlanStatus.active => StepStatus.inProgress,
                HeraclesPlanStatus.cancelled => StepStatus.cancelled,
                HeraclesPlanStatus.pending => StepStatus.pending,
              },
            ),
        ];
        if (!planSteps.any((s) => s.status == StepStatus.inProgress)) {
          final firstPending =
              planSteps.indexWhere((s) => s.status == StepStatus.pending);
          if (firstPending >= 0) {
            planSteps[firstPending].status = StepStatus.inProgress;
          }
        }
        _state!.plan = PlanState(steps: planSteps);
        lastPlanSteps = [
          for (final s in planSteps)
            HeraclesPlanStep(s.description, _mapStatus(s.status)),
        ];
        emit(HeraclesPlanUpdated(steps: lastPlanSteps));

        final lines = <String>[
          for (var i = 0; i < planSteps.length; i++)
            '${i + 1}. [${planSteps[i].status.name}] ${planSteps[i].description}',
        ];
        restoredPlanNote =
            '\n\n[未完成计划恢复] 上一轮任务中断前还有未完成步骤：\n${lines.join('\n')}\n'
            '如果用户是在让你继续该任务，请从未完成步骤继续推进，并在完成各步骤时用 `write_todos` 更新状态（全部完成时把全部步骤标为 completed）；'
            '如果用户发起了全新的无关任务，请用 `write_todos` 替换为新计划或传空列表清空旧计划。';
      }
    }
    // ★ H3/K2/P4（2026-10-25）：verifyCommand 配置后，写/编辑成功自动跑
    //   验证命令（经 shell 能力），输出附在工具结果里回给模型；
    //   lastVerifyFailed 与 P4 完成门禁 hook 共享。
    final shellForVerify = _caps.shell;
    final lastVerifyFailed = <bool>[];
    final Future<String> Function()? verify =
        (_options.verifyCommand != null && shellForVerify != null)
            ? () async {
                final r = await shellForVerify.run(
                  _options.verifyCommand!,
                  timeout: const Duration(minutes: 10),
                );
                final passed = r is CapabilitySuccess;
                lastVerifyFailed
                  ..clear()
                  ..add(!passed);
                return switch (r) {
                  CapabilitySuccess(:final data) =>
                    '通过。输出尾部：${data.length > 800 ? data.substring(data.length - 800) : data}',
                  CapabilityFailure(:final reason) => '失败：$reason',
                  _ => '通过（无输出）',
                };
              }
            : null;
    // ★ A1（2026-10-25）：MCP 服务器接线 —— 连接→框架三层渐进披露→
    //   run 结束断开（会话不跨 run）。单个服务器连不上只记日志（跳过），
    //   绝不炸 run —— MCP 是增强，不是主链路。
    final mcpManager = McpManager();
    var mcpConnected = false;
    if (_options.mcpServers.isNotEmpty) {
      try {
        final configs = <McpConnectionConfig>[
          for (final m in _options.mcpServers)
            McpConnectionConfig(
              serverName: (m['name'] as String?) ?? 'mcp',
              type: (m['url'] as String?) != null
                  ? McpTransportType.http
                  : McpTransportType.stdio,
              command: m['command'] as String?,
              args: (m['args'] as List?)?.cast<String>(),
              url: m['url'] as String?,
              headers: (m['headers'] as Map?)?.cast<String, String>(),
            ),
        ];
        await mcpManager.connectAll(configs);
        mcpConnected = mcpManager.hasServers;
      } catch (_) {
        // MCP 连接整体失败：当没配置继续跑
      }
    }
    var usedFallbackIdx = -1;
    // ★ 2026-11-23「命令即授权」：本轮用户指令明确要求向外发送 ⇒
    //   outboundMessage 门禁放行"点发送"（详见 _outboundCommandIntent 注释）。
    //
    // ★ 2026-11-26（用户反馈「开了始终免确认，发评论还是问我确定发送」）：
    //   **确认方式=始终免确认 / 本轮已点「本轮允许」** 同样视为发送授权 ——
    //   用户已经明确表态"别再问我"，此时还把"是否发送"抛回去等于没生效。
    //   判定仍然只在宿主 gate（唯一事实来源），这里只读一个布尔量。
    final approvalsWaived = _askGate is ApprovalWaiver &&
        (_askGate as ApprovalWaiver).approvalsWaived;
    final outboundAuthorizedByCommand = outboundSendAuthorized(
      userRequest: userRequest,
      approvalsWaived: approvalsWaived,
    );
    final pendingViewedImages = <PendingViewedImage>[];
    final viewImageHook = _ViewImageInjectionHook(pendingViewedImages);
    final activeSubControllers = <AgentController>[];
    final parentModelConfig = _modelConfig(
      model: usedFallbackIdx < 0
          ? null
          : _options.fallbackModelNames[usedFallbackIdx],
    );
    final parentSystemPrompts = _buildSystemPrompts();
    final baseTools = _buildTools(
      verify: verify,
      outboundAuthorizedByCommand: outboundAuthorizedByCommand,
      onImageLoaded: pendingViewedImages.add,
    );
    final delegation = _options.enableSubAgents ? _options.delegationHandler : null;
    var waitingForChildren = false;
    final agentTools = <Tool>[
      ...baseTools,
      if (delegation != null)
        ...metaTools(root: true, handle: (name, args) async {
          final result = await delegation(name, args);
          if (name == 'delegate_task' && result['ok'] == true) {
            waitingForChildren = true;
          }
          return result;
        })
      else if (_options.enableSubAgents)
        _buildSpawnAgentsTool(
          parentTools: baseTools,
          parentClient: client,
          parentModelConfig: parentModelConfig,
          parentSystemPrompts: parentSystemPrompts,
          compressor: compressor,
          sharedHooks: <AgentHook>[budgetHook, approvalHook],
          emit: emit,
          parentSessionId: _state!.sessionId,
          activeSubControllers: activeSubControllers,
        ),
    ];

    var agent = StatefulAgent(
      name: 'heracles',
      client: client,
      modelConfig: parentModelConfig,
      state: _state!,
      systemPrompts: parentSystemPrompts,
      tools: agentTools,
      controller: controller,
      compressor: compressor,
      planMode: _options.enablePlan ? PlanMode.auto : PlanMode.none,
      maxTurns: _options.maxTurns,
      hooks: [
        // ★ P0 插队发送（2026-10-30）：轮结束取一条插话 ⇒ continueWith。
        //   放最前：用户显式插话优先于"完成门禁/反思"这类自动注入。
        if (_options.takeSteerMessage != null)
          _SteerHook(_options.takeSteerMessage!),
        budgetHook,
        approvalHook,
        viewImageHook,
        // ★ 2026-11-04：只思考不动手 ⇒ 不许沉默收尾（真机"反复说继续"事故）
        _ThoughtOnlyGateHook(),

        // ★ P0（2026-10-31）：计划自动推进 —— 执行类工具成功后推进一格并播帧。
        if (planProgressHook != null) planProgressHook,

        // ★ P4（2026-10-25）：完成门禁 —— 写过文件且最后一次验证失败时
        //   拒绝收尾，模型必须回到修复循环（"带病收尾"被架构拦下）。
        if (_options.verifyGateCompletion && verify != null)
          _VerifyGateHook(lastVerifyFailed: lastVerifyFailed),
        // ★ P1：计划前置门禁（自研——框架 must 与 auto 行为一致）
        if (_options.requirePlan)
          _PlanGateHook(isReadAllowed: _isReadTool),
        // ★ P3：连续失败反思注入
        if (_options.reflectOnFailures > 0)
          _ReflectionHook(threshold: _options.reflectOnFailures),
      ],
      // ★ 子代理（H6，2026-10-24）：开启后框架自动追加 `delegate_task`
      //   工具与系统提示（列出来源见 buildSubAgentSystemPrompt）。
      // ★ disableSubAgents 才是真正的开关（框架在 !disableSubAgents 时
      //   无条件追加 delegate_task，不看 subAgents 是否为空）。
      subAgents: _options.enableSubAgents && delegation == null
          ? [
              _roleSubAgent(SubAgentRole.researcher, emit),
              _roleSubAgent(SubAgentRole.coder, emit),
              _roleSubAgent(SubAgentRole.reviewer, emit),
              _workerSubAgent(),
            ]
          : null,
      // ★ 技能目录（S1/S2，2026-10-24）：非空时框架追加 activate/deactivate
      //   工具 + 目录系统提示（渐进披露）。
      skills: _options.enableSkills
          ? [...builtinSkills(), for (final s in _options.userSkills) s.toFrameworkSkill()]
          : null,
      disableSubAgents: !_options.enableSubAgents || delegation != null,
      // 框架自带循环检测（相同调用重复 + 周期性 LLM 诊断）。
      // 旧实现只有"相同调用重复"且阈值 2；这里用 [ContractRunContinue.identicalCallThreshold]，
      // 因为云端模型有自愈能力，2 太激进。
      loopDetector: _buildLoopDetector(client),
      autoSaveStateFunc: _stateStorage == null
          ? null
          : (state) async => _stateStorage.save(state),
      mcpManager: mcpConnected ? mcpManager : null,
    );

    /// **本轮追加的起点** —— 之后 `_lastText` 只在这里之后找本轮的正文。
    ///
    /// 必须在 `runStream` **之前**取：它会往 `state.history` 里 append
    /// 本轮的用户消息与模型回答，取晚了下标就错。
    final turnStartIndex = _state!.history.messages.length;

    // ---- 跑（含 D3 降级重试：失败且还有备用模型 ⇒ 换模型重跑）----
    // ⚠️ 简化实现：降级发生在 run 级 —— agent 在 while 内重建
    //   （modelConfig 随降级变化），state 在外层存活（历史保留）。
    var finished = false;
    while (true) {
    try {
      await for (final ev in agent.runStream(
        _firstMessage(
          restoredPlanNote == null
              ? userRequest
              : '$userRequest$restoredPlanNote',
          images,
        ),
        cancelToken: cancelToken,
      )) {
        // 框架的 Stream 事件只用来补我们 Controller 覆盖不到的（如工具请求）
        if (ev.eventType == StreamingEventType.functionCallRequest) {
          final calls = ev.data as List<FunctionCall>;
          for (final c in calls) {
            pendingToolStart[c.id] = Stopwatch()..start();
            final callArgs = _safeParseArgs(c.arguments);
            emit(HeraclesToolRequested(
              toolName: c.name,
              arguments: callArgs,
              id: c.id,
              // ★ 2026-10-29：执行面在**请求这一刻**就告诉 UI。
              //   前端要在卡片标题上写「在沙箱 / 在手机执行了命令」，
              //   等执行完再标就晚了。用的是与真正执行**同一张规则表**
              //   （decideSurface），不会前后打架。
              surface: _surfaceHintFor(c.name, callArgs),
              command:
                  callArgs['command'] is String ? callArgs['command'] as String : null,
            ));
          }
        }
      }
      wallClock.stop();
      // ★ E4（2026-10-24）：traceDir 非空 ⇒ 全对话原始内容落盘
      //   （messages 逐条 toJson 可回放；工具级 trace 已在会话 .jsonl）。
      //   失败静默 —— 排障辅助绝不搞崩任务。App 恒传
      //   `<工作区>/.heracles/traces`；SAF 工作区写不进去也如实静默。
      if (_options.traceDir != null) {
        try {
          final d = Directory(_options.traceDir!);
          await d.create(recursive: true);
          await File(
                  '${d.path}${Platform.pathSeparator}'
                  'conversation-${DateTime.now().millisecondsSinceEpoch}.json')
              .writeAsString(jsonEncode({
            'sessionId': _state!.sessionId,
            'turns': _state!.totalLoopCount,
            'messages': [
              for (final m in _state!.history.messages) m.toJson(),
            ],
          }));
        } catch (_) {
          // 静默
        }
      }
      // ★ M5（2026-10-25）：autoExtract 开启 ⇒ 收尾提炼事实入长期记忆。
      //   失败静默（锦上添花不搞崩主链路）；无记忆能力跳过。
      if (!waitingForChildren && _options.autoExtract && _caps.memory != null) {
        try {
          final transcript = StringBuffer();
          for (final m in _state!.history.messages) {
            final ut = switch (m) {
              UserMessage() => m.contents
                  .whereType<TextPart>()
                  .map((p) => p.text)
                  .join(),
              ModelMessage() => m.textOutput ?? '',
              FunctionExecutionResultMessage() => m.results
                  .expand((r) => r.content.whereType<TextPart>())
                  .map((p) => p.text)
                  .join('；'),
              _ => '',
            };
            if (ut.trim().isEmpty) continue;
            final who = switch (m) {
              UserMessage() => '用户',
              ModelMessage() => '助手',
              FunctionExecutionResultMessage() => '工具',
              _ => '',
            };
            transcript.writeln('$who：${ut.trim()}');
          }
          if (transcript.toString().trim().isNotEmpty) {
            final extractWatch = _options.onPerfStage != null
                ? (Stopwatch()..start())
                : null;
            _options.onPerfStage?.call('memory_extract_start');
            var extractedCount = 0;
            try {
              final facts = await extractMemories(
                config: _config,
                transcript: transcript.toString(),
                client: _injectedClient,
              );
              extractedCount = facts.length;
              for (final f in facts) {
                // 2026-10-29：走作用域化写入 —— 默认作用域由宿主能力决定
                // （新宿主 = session；老宿主 appendScoped 退化成 append，行为不变）。
                // **不再直写全局**：agent 自动写全局会污染所有会话。
                await _caps.memory!.appendScoped(
                  _caps.memory!.defaultWriteScope,
                  '[auto] $f',
                );
              }
            } finally {
              extractWatch?.stop();
              _options.onPerfStage?.call(
                'memory_extract_end',
                durationMs: extractWatch?.elapsedMilliseconds,
                count: extractedCount,
              );
            }
          }
        } catch (_) {
          // 静默
        }
      }
      // ★ B8 P0（2026-10-30）：计划终态先于 run 终态播报。
      //   成功 = 计划里每一步都 done/cancelled；有计划的 run 才发（无计划
      //   由 helper 直接 return）。
      final allPlanStepsClosed = lastPlanSteps.every(
        (s) =>
            s.status == HeraclesPlanStatus.done ||
            s.status == HeraclesPlanStatus.cancelled,
      );
      if (!waitingForChildren) {
        emitPlanClosed(
          reachedGoal: allPlanStepsClosed,
          reason: allPlanStepsClosed ? null : '任务已结束，但计划里还有未完成的步骤',
        );
      }
      emit(HeraclesFinished(
        finalText: waitingForChildren
            ? '已开始并行处理，完成后会在本会话汇总。'
            : _lastText(agent, turnStartIndex, captured: lastTurnText),
        turns: _state!.totalLoopCount,
        totalToolCalls: totalToolCalls,
        wallClockMs: wallClock.elapsedMilliseconds,
      ));
      finished = true;
    } on AgentException catch (e) {
      wallClock.stop();
      final reason =
          budgetReached ? _budgetMessage(_options.maxToolCalls, totalToolCalls)
                        : (frameworkError ?? _describeException(e));
      // ★ D3：预算超限/取消不降级（非模型问题）；其余失败且备用未耗尽 ⇒ 降级重跑
      final canFallback = !budgetReached &&
          usedFallbackIdx + 1 < _options.fallbackModelNames.length &&
          e.code != AgentExceptionCode.cancelled;
      if (canFallback) {
        final from = usedFallbackIdx < 0
            ? _config.modelName
            : _options.fallbackModelNames[usedFallbackIdx];
        usedFallbackIdx++;
        emit(HeraclesFallback(
            from: from, to: _options.fallbackModelNames[usedFallbackIdx], reason: reason));
        totalToolCalls = 0;
        budgetReached = false;
        frameworkError = null;
        lastTurnText = null;
        // 重建 agent（新 modelConfig）；state/Controller/事件桥不变
        agent = StatefulAgent(
          name: 'heracles',
          client: client,
          modelConfig: _modelConfig(
              model: _options.fallbackModelNames[usedFallbackIdx]),
          state: _state!,
          // 与首轮保持同口径（task 留空，避免按请求重排记忆破坏前缀缓存）
          systemPrompts: _buildSystemPrompts(),
          tools: _buildTools(
            verify: verify,
            outboundAuthorizedByCommand: outboundAuthorizedByCommand,
          ),
          controller: controller,
          compressor: compressor,
          planMode: _options.enablePlan ? _options.planMode : PlanMode.none,
          maxTurns: _options.maxTurns,
          hooks: [
            // ★ P0 插队发送：降级重跑后仍然生效（用户插话不因换模型丢失）。
            if (_options.takeSteerMessage != null)
              _SteerHook(_options.takeSteerMessage!),
            budgetHook,
            approvalHook,
            // ★ 2026-11-04：只思考不动手 ⇒ 不许沉默收尾（降级重跑同样要拦）
            _ThoughtOnlyGateHook(),
            // ★ P0（2026-10-31）：计划自动推进（同一实例 ⇒ 记账不因换模型重置）
            if (planProgressHook != null) planProgressHook,
          ],
          loopDetector: DefaultLoopDetector(
            state: _state!,
            client: ContractLoop.enableSelfDiagnosedLoopCheck ? client : null,
            modelConfig: ContractLoop.enableSelfDiagnosedLoopCheck
                ? _modelConfig(
                    model: _options.fallbackModelNames[usedFallbackIdx])
                : null,
            toolLoopThreshold: ContractRunContinue.identicalCallThreshold,
          ),
          autoSaveStateFunc: _stateStorage == null
              ? null
              : (state) async => _stateStorage.save(state),
          mcpManager: mcpConnected ? mcpManager : null,
        );
        continue;
      }
      // ★ B8 P0：计划终态先于失败终态播报（人话原因，不带堆栈/内部 id）。
      emitPlanClosed(
        reachedGoal: false,
        reason: e.code == AgentExceptionCode.cancelled
            ? '用户停止'
            : (budgetReached ? '任务被中断：$reason' : '运行失败：$reason'),
      );
      emitRunStoppedForFailure(
        reason,
        cancelled: e.code == AgentExceptionCode.cancelled,
      );
      emit(HeraclesFailed(reason));
    } catch (e) {
      wallClock.stop();
      final reason = budgetReached
          ? _budgetMessage(_options.maxToolCalls, totalToolCalls)
          : (frameworkError ?? '运行出错：$e');
      final wasCancelled = cancelToken?.isCancelled ?? false;
      if (!budgetReached &&
          !wasCancelled &&
          usedFallbackIdx + 1 < _options.fallbackModelNames.length) {
        wallClock.start();
        final from = usedFallbackIdx < 0
            ? _config.modelName
            : _options.fallbackModelNames[usedFallbackIdx];
        usedFallbackIdx++;
        emit(HeraclesFallback(
            from: from, to: _options.fallbackModelNames[usedFallbackIdx], reason: reason));
        totalToolCalls = 0;
        budgetReached = false;
        frameworkError = null;
        lastTurnText = null;
        agent = StatefulAgent(
          name: 'heracles',
          client: client,
          modelConfig: _modelConfig(
              model: _options.fallbackModelNames[usedFallbackIdx]),
          state: _state!,
          // 与首轮保持同口径（task 留空，避免按请求重排记忆破坏前缀缓存）
          systemPrompts: _buildSystemPrompts(),
          tools: _buildTools(
            verify: verify,
            outboundAuthorizedByCommand: outboundAuthorizedByCommand,
          ),
          controller: controller,
          compressor: compressor,
          planMode: _options.enablePlan ? _options.planMode : PlanMode.none,
          maxTurns: _options.maxTurns,
          hooks: [
            // ★ P0 插队发送：通用异常降级重跑后同样生效。
            if (_options.takeSteerMessage != null)
              _SteerHook(_options.takeSteerMessage!),
            budgetHook,
            approvalHook,
            // ★ 2026-11-04：只思考不动手 ⇒ 不许沉默收尾（降级重跑同样要拦）
            _ThoughtOnlyGateHook(),
            // ★ P0（2026-10-31）：计划自动推进（同一实例）
            if (planProgressHook != null) planProgressHook,
          ],
          loopDetector: _buildLoopDetector(client, modelName: _options.fallbackModelNames[usedFallbackIdx]),
          autoSaveStateFunc: _stateStorage == null
              ? null
              : (state) async => _stateStorage.save(state),
          mcpManager: mcpConnected ? mcpManager : null,
        );
        continue;
      }
      // ★ B8 P0：通用异常收尾同样先播计划终态（同一个 helper 保证只发一次）。
      emitPlanClosed(
        reachedGoal: false,
        reason: budgetReached ? '任务被中断：$reason' : '运行失败：$reason',
      );
      emitRunStoppedForFailure(reason, cancelled: false);
      emit(HeraclesFailed(reason));
    } finally {
      if (!finished) wallClock.stop();
    }
    // 生产者收尾（成功/失败终局）。**绝不 await close()** —— 消费端可能
    // 已提前走（`yield*` 被取消），不 await 就不会挂住任何人。
    unawaited(bridge.close());
    // A1：MCP 会话不跨 run 存活 —— 终局断开（降级重跑期间保持连接）
    if (mcpConnected) {
      try {
        await mcpManager.disconnectAll();
      } catch (_) {
        // 断开失败不影响已收尾的任务
      }
    }
    break; // while(true)：终局出口（continue = 降级重跑）
    }
  }

  /// 预算超限时回给用户/UI 的那句话。
  ///
  /// 三个要素缺一不可：**已到上限**（数字）/ **任务未完成** / **下一步怎么办**。
  /// 旧实现这里什么都不说（预算没接线），用户只看到"任务停下来了"。
  String _budgetMessage(int limit, int actual) =>
      '已达工具调用上限 $limit，任务未完成。'
      '（本次实际发起 $actual 次工具调用；上限是防止一次任务无限挥霍调用次数的硬预算，'
      'ADR-033。）请把需求拆成更小的步骤重试，或明确指出你希望我继续做哪一部分。';

  /// 从 `ModelUsage.originalUsage`（provider 原始 map）里取**真实上报**的缓存命中数。
  ///
  /// 把 provider 的 prompt token 数**规范化成"整段"**（含已命中的部分）。
  ///
  /// ## 两家的语义不同（这是必须规范化的原因）
  ///
  /// | wire | 字段 | 语义 |
  /// |---|---|---|
  /// | OpenAI / DeepSeek | `prompt_tokens` | **整段**（已含命中） |
  /// | Anthropic | `input_tokens` | **仅未命中部分**；命中在 `cache_read_input_tokens`，写入在 `cache_creation_input_tokens` |
  ///
  /// 若把两者当同一个数用，Anthropic 那条轨会把 prompt 少算一大截
  /// （命中率被高估、上下文占用被低估）。
  ///
  /// ⚠️ **Anthropic 分支未真机验证**（本机只有 OpenAI 兼容中转站的实测数据）。
  /// 规范化逻辑按 Anthropic 官方字段语义写，并留了 `creation` 那一项 ——
  /// 但**在拿到 Anthropic 真 Key 证据前，不要宣称这条轨正确**。
  static int _fullPromptTokens(ModelUsage u) {
    final o = u.originalUsage;
    if (o is! Map) return u.promptTokens;
    int pick(String k) => (o[k] as num?)?.toInt() ?? 0;
    // Anthropic 标志：出现 cache_read / cache_creation 时，若有原始 input_tokens 则从三项原始字段重建一次，
    // 彻底避免对 ClaudeClient 已合计的 promptTokens 再次累加（V3.1 S04-01）。
    final hasAnthropicCache =
        o.containsKey('cache_read_input_tokens') ||
            o.containsKey('cache_creation_input_tokens');
    if (!hasAnthropicCache) return u.promptTokens;
    if (o.containsKey('input_tokens')) {
      return pick('input_tokens') +
          pick('cache_read_input_tokens') +
          pick('cache_creation_input_tokens');
    }
    return u.promptTokens;
  }

  /// 返回 `null` = 这个 provider 压根没上报缓存字段 ⇒ UI 必须显示"不可用"，
  /// **不许显示 0%**（0% 会被读成"缓存坏了"，那是两种完全不同的事）。
  ///
  /// 兼容四家 wire 的字段名：
  /// · OpenAI Chat：`prompt_tokens_details.cached_tokens`
  /// · Anthropic：`cache_read_input_tokens`
  /// · Responses：`input_tokens_details.cached_tokens`
  /// · **DeepSeek：`prompt_cache_hit_tokens`（顶层，不在 details 里）**
  ///   —— 2026-10-23 补。此前漏了这一家，而用户的模型正是 DeepSeek 系
  ///   （经中转站），于是"命中缓存率"永远读不出真值（顶栏一直 1%）。
  static int? _cachedFrom(ModelUsage u) {
    final o = u.originalUsage;
    if (o is! Map) return u.cachedToken > 0 ? u.cachedToken : null;
    int? pick(Map m, String key) => (m[key] as num?)?.toInt();
    final details = o['prompt_tokens_details'] ?? o['input_tokens_details'];
    if (details is Map) {
      final v = pick(details, 'cached_tokens');
      if (v != null) return v;
    }
    final anth = pick(o, 'cache_read_input_tokens');
    if (anth != null) return anth;
    // DeepSeek 原生字段（顶层）：命中 / 未命中是一对，取命中那半
    final dsHit = pick(o, 'prompt_cache_hit_tokens');
    if (dsHit != null) return dsHit;
    // 框架已把值归一到 cachedToken —— 非 0 时信它；为 0 且上面都没命中字段 ⇒ 未上报
    return u.cachedToken > 0 ? u.cachedToken : null;
  }

  /// 生成基于当前微秒时间戳的新会话 ID。
  String _newSessionId() =>
      's${DateTime.now().microsecondsSinceEpoch}';

  /// 取**本轮**的正文当最终回答。
  ///
  /// ⚠️ **只取 `textOutput`**，不碰 `thought` ——
  /// 旧实现有过"思考被当答案"的事故（用户看到一堆英文推理）。
  ///
  /// ## 主路径：[captured]（`AfterCallLLMEvent` 捕获的本轮正文）
  ///
  /// 见 `_drive` 里 `lastTurnText` 的 KDoc。**这是唯一可靠的来源**，
  /// 因为它不依赖 `state.history` 的形状 —— 而上下文压缩会把历史**原地改写**。
  ///
  /// ## 兜底路径：倒扫历史（只在 captured 为空时）
  ///
  /// captured 为空 = 本轮模型一次正文都没出。这种情况下仍然尝试倒扫，
  /// 是为了兼容"正文进了历史但事件没被捕获"的理论可能（例如将来框架改了
  /// 事件时序）。但这条路**两个风险都在**，所以：
  ///
  /// 1. 用 [startIndex] 排除历史（否则会把**上一轮的回答**当本轮答案 ——
  ///    那条 bug 有测试锁着，不能弄红）；
  /// 2. **显式跳过框架的压缩 ack 文案**（否则会把一句英文客套话当答案）。
  ///
  /// ### 为什么第 1 条会被压缩击穿（这就是本轮要修的）
  ///
  /// `startIndex` 是"本轮开始前历史的长度"。压缩后
  /// `state.history.messages = messagesToKeep` ⇒ **长度可能比 `startIndex` 还短**
  /// ⇒ 旧守卫 `startIndex >= msgs.length` 直接返回空串
  /// ⇒ 压缩过的那一轮"答完了却没有回答"。主路径修掉了它，兜底路径至少
  /// 不再假装能读到东西（返回空串是**如实**的：确实没捕获到）。
  String _lastText(
    StatefulAgent agent,
    int startIndex, {
    String? captured,
  }) {
    // ---- 主路径 ----
    if (captured != null && captured.trim().isNotEmpty) {
      return captured;
    }

    // ---- 兜底路径 ----
    final msgs = _state?.history.messages ?? const [];
    // startIndex 可能大于实际长度（压缩截短之后就会）⇒ 什么都不取，
    // 绝不用越界下标去 sublist。
    if (startIndex >= msgs.length) return '';
    for (final m in msgs.skip(startIndex).toList().reversed) {
      if (m is ModelMessage) {
        final t = m.textOutput;
        if (t == null || t.trim().isEmpty) continue;
        // ★ 跳过框架的压缩 ack。它是 `LLMBasedContextCompressor` 为"接上"
        //   摘要快照而插入的一句模型口吻确认，**不是模型对本轮用户的回答**。
        //   把它当答案显示 = 用户看到一句莫名其妙的英文。
        if (_isCompressionAck(t)) continue;
        return t;
      }
    }
    return '';
  }

  /// 是不是框架压缩时插入的那句 ack 文案。
  ///
  /// 判据来自框架源码（`context_compressor.dart:175-178`）：
  /// `ModelMessage(textOutput: "Got it. Thanks for the additional context!")`。
  ///
  /// 用**包含**而不是全等：将来框架可能给这句话加个前缀/后缀，全等会漏。
  /// 判错的风险很低 —— 这不是模型会主动说的话，而且只有兜底路径会走到这里。
  static bool _isCompressionAck(String text) {
    const marker = 'Thanks for the additional context';
    return text.contains(marker);
  }

  /// 安全解析工具调用的原始 JSON 参数为 Map，失败时回退为包含 `_raw` 的映射。
  Map<String, dynamic> _safeParseArgs(String raw) {
    // 框架已经解析过一遍；这里只在需要给 UI 看时再解析。
    // 解析失败不抛错 —— UI 显示原文即可，不影响执行。
    try {
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? v : {'_raw': raw};
    } catch (_) {
      return {'_raw': raw};
    }
  }

  /// **执行面预判**：给 UI 的工具卡标题用（`'sandbox'` / `'device'`）。
  ///
  /// ==========================================================================
  /// 为什么在这里算，而不是等执行完
  /// ==========================================================================
  /// 前端要求 `tool_started` 就带执行面 —— 用户看着卡片时就要知道
  /// 「这条命令是在沙箱里跑，还是要动我的手机」。等 `tool_finished` 才标，
  /// 那几秒里用户是瞎的。
  ///
  /// ## 规则来源是同一张表
  /// 用 [decideSurface]（`sandbox_capability.dart`），**不是**另写一套 if ——
  /// 两处规则一旦分叉，卡片会显示 A 而实际跑在 B，比不显示更糟。
  ///
  /// ## 沙箱是否就绪
  /// 只有 `run_shell_command` 需要这个提示。就绪状态在每次 `run` 开始时探测一次
  /// 并缓存（`_sandboxReadyForRun`）—— **不在事件回调里 await**（那是同步路径）。
  String? _surfaceHintFor(String toolName, Map<String, dynamic> args) {
    if (toolName != 'run_shell_command') return null;
    final command = args['command'];
    if (command is! String || command.trim().isEmpty) return null;

    final sandbox = _caps.sandbox;
    if (sandbox == null) {
      // 宿主没接沙箱 ⇒ 一定在手机上跑（与执行时一致）
      return ExecutionSurface.device.wire;
    }
    final ready = _sandboxReadyForRun ?? false;
    return decideSurface(command, sandboxReady: ready).surface.wire;
  }

  /// 提取并拼接工具返回内容中的所有文本片段。
  String _flattenContent(List<UserContentPart> parts) {
    final buf = StringBuffer();
    for (final p in parts) {
      if (p is TextPart) buf.write(p.text);
    }
    return buf.toString();
  }

  /// 将框架层的计划步骤状态 [StepStatus] 映射为对外事件枚举 [HeraclesPlanStatus]。
  HeraclesPlanStatus _mapStatus(StepStatus s) => switch (s) {
        StepStatus.pending => HeraclesPlanStatus.pending,
        StepStatus.inProgress => HeraclesPlanStatus.active,
        StepStatus.completed => HeraclesPlanStatus.done,
        StepStatus.cancelled => HeraclesPlanStatus.cancelled,
      };

  /// 将框架或运行期异常翻译为用户可读的中文失败描述。
  String _describeException(Exception e) {
    if (e is AgentException) {
      return switch (e.code) {
        // ★ 2026-11-05 修：**轮次用尽 ≠ 死循环**。两者都复用 `loopDetection` 这个
        //   异常码（框架只有 5 个码），但话术必须分开 —— 真机上用户看到
        //   「检测到循环：完全相同的调用连续重复」而实际是 `Maximum turns reached (40)`，
        //   完全误导（他没在循环，只是任务太大/每轮固定开销太高）。
        AgentExceptionCode.loopDetection => describeLoopFailure(e.message),
        AgentExceptionCode.cancelled => '任务已取消。',
        AgentExceptionCode.stopByController => '任务被停止规则拦截。',
        AgentExceptionCode.resumeFailed => '无法恢复上次中断的任务：${e.message}',
        AgentExceptionCode.unknown =>
          '任务异常：${describeFailureMessage(e.message)}',
      };
    }
    return '任务异常：${describeFailureMessage(e.toString())}';
  }
  /// **worker 子代理工厂**（H6，2026-10-24）—— 干净上下文的执行者。
  ///
  /// ## 为什么是"干净 state"而不是框架的 clone
  ///
  /// 框架的 assignee='clone' 会把主对话历史拷进 worker 的情景记忆 ——
  /// 那是"带着记忆的分身"。H6 要的是**隔离**：探索/核对类子任务的全部
  /// 中间过程不进主上下文，主线程只收结论。所以注册一个命名 worker，
  /// 工厂里给**全新 AgentState** —— worker 看不到主对话，
  /// task_description 必须自包含（框架追加的 worker 协议提示已写明）。
  ///
  /// ## 三个刻意的决定
  ///
  /// 1. **独立事件总线**：worker 的思考/工具/用量事件进一个新
  ///    AgentController，没人订阅 ⇒ 就地丢弃。否则它们会混进主 run 的
  ///    事件流 —— 用量记账翻倍、UI 出现"来历不明"的工具卡片。
  /// 2. **hooks 照常继承**：审批与预算是任务级约束，不因派生而失效
  ///    （worker 的危险操作照样弹窗、调用照样计入总预算）。
  /// 3. **disableSubAgents: true + 收紧的 maxTurns(12)**：深度恒为 1，
  ///    worker 自身不失控。
  /// 按专职角色构建子代理（`researcher` 只读工具隔离、`coder` 读写实现、`reviewer` 审查验证）。
  SubAgent _roleSubAgent(SubAgentRole role, _Emitter emit) => SubAgent(
        name: role.id,
        description: '${role.label}（${role.id}）：${role.systemInstruction}',
        agentFactory: (parent) {
          final subId = 'sub-${role.id}-${DateTime.now().microsecondsSinceEpoch}';
          final workerState = AgentState(
            sessionId: '${parent.state.sessionId}_$subId',
          );
          final filteredTools = role == SubAgentRole.researcher
              ? (parent.tools ?? const <Tool>[])
                  .where((t) => isReadOnlyToolName(t.name))
                  .toList(growable: false)
              : (parent.tools ?? const <Tool>[])
                  .where((t) => t.name != 'spawn_agents')
                  .toList(growable: false);
          final overrideCfg = _options.subAgentConfigs[role];
          final roleClient = overrideCfg != null
              ? buildClientFor(overrideCfg)
              : parent.client;
          final roleModelCfg = overrideCfg != null
              ? ModelConfig(
                  model: overrideCfg.modelName,
                  maxTokens: overrideCfg.maxOutputTokens,
                  temperature: overrideCfg.temperature,
                )
              : parent.modelConfig;
          final subCtrl = AgentController();
          final startedAt = Stopwatch()..start();
          var toolCount = 0;
          var startedEmitted = false;
          var finishedEmitted = false;
          void ensureStarted() {
            if (startedEmitted) return;
            startedEmitted = true;
            emit(
              HeraclesSubAgentStarted(
                subagentId: subId,
                role: role.id,
                title: role.label,
                model: roleModelCfg.model,
              ),
            );
          }

          void emitFinished({required bool ok, required String summary}) {
            if (finishedEmitted) return;
            finishedEmitted = true;
            ensureStarted();
            startedAt.stop();
            emit(
              HeraclesSubAgentFinished(
                subagentId: subId,
                role: role.id,
                title: role.label,
                model: roleModelCfg.model,
                ok: ok,
                elapsedMs: startedAt.elapsedMilliseconds,
                toolCalls: toolCount,
                summary: summary,
              ),
            );
          }

          subCtrl.on<LLMChunkEvent>((e) {
            ensureStarted();
            final thought = e.response.thought;
            if (thought != null && thought.isNotEmpty) {
              emit(
                HeraclesSubAgentProgress(
                  subagentId: subId,
                  role: role.id,
                  title: role.label,
                  status: 'thought_delta',
                  tool: '',
                  detail: thought,
                  toolCalls: toolCount,
                ),
              );
            }
            final text = e.response.textOutput;
            if (text != null && text.isNotEmpty) {
              emit(
                HeraclesSubAgentProgress(
                  subagentId: subId,
                  role: role.id,
                  title: role.label,
                  status: 'text_delta',
                  tool: '',
                  detail: text,
                  toolCalls: toolCount,
                ),
              );
            }
          });
          subCtrl.on<AfterToolCallEvent>((e) {
            ensureStarted();
            toolCount++;
            emit(
              HeraclesSubAgentProgress(
                subagentId: subId,
                role: role.id,
                title: role.label,
                status: e.result.isError ? 'tool_error' : 'tool_done',
                tool: e.result.name,
                detail: e.result.isError ? '执行出错' : '完成',
                toolCalls: toolCount,
              ),
            );
          });
          subCtrl.on<AfterCallLLMEvent>((e) {
            ensureStarted();
            if (e.response.functionCalls.isEmpty) {
              final text = (e.response.textOutput ?? '').trim();
              final summary = text.length > 240 ? text.substring(0, 240) : text;
              emitFinished(
                ok: true,
                summary: summary.isEmpty ? '执行完成' : summary,
              );
            }
          });
          subCtrl.on<OnAgentErrorEvent>((e) {
            emitFinished(ok: false, summary: e.error.toString());
          });
          subCtrl.on<OnAgentExceptionEvent>((e) {
            emitFinished(ok: false, summary: e.error.toString());
          });

          return StatefulAgent(
            name: '${parent.name}_${role.id}',
            client: roleClient,
            modelConfig: roleModelCfg,
            state: workerState,
            tools: filteredTools,
            systemPrompts: [
              ...parent.systemPrompts,
              role.systemInstruction,
            ],
            compressor: parent.compressor,
            loopDetector: DefaultLoopDetector(
              state: workerState,
              client: ContractLoop.enableSelfDiagnosedLoopCheck
                  ? roleClient
                  : null,
              modelConfig: ContractLoop.enableSelfDiagnosedLoopCheck
                  ? roleModelCfg
                  : null,
              toolLoopThreshold: ContractRunContinue.identicalCallThreshold,
            ),
            hooks: parent.hooks,
            controller: subCtrl,
            isSubAgent: true,
            disableSubAgents: true,
            maxTurns: ContractAgent.subAgentMaxTurns,
          );
        },
      );

  /// **真并行多智能体派发工具 `spawn_agents`**：
  /// 一轮最多派发 [ContractAgent.maxParallelSubAgents] 个专职子代理，
  /// 由 [SubAgentScheduler.planWaves] 决定并发波次（只读与无路径冲突 `coder` 并发，
  /// 路径冲突 `coder` 自动串行排队防冲突），并通过 `HeraclesSubAgentStarted` /
  /// `HeraclesSubAgentFinished` 向 UI 播报实时进度。
  Tool _buildSpawnAgentsTool({
    required List<Tool> parentTools,
    required LLMClient parentClient,
    required ModelConfig parentModelConfig,
    required List<String> parentSystemPrompts,
    required ContextCompressor compressor,
    required List<AgentHook> sharedHooks,
    required _Emitter emit,
    required String parentSessionId,
    required List<AgentController> activeSubControllers,
    int currentDepth = 0,
  }) {
    final effectiveMaxParallel = _options.maxParallelSubAgents.clamp(
      ContractAgent.minParallelSubAgents,
      ContractAgent.maxParallelSubAgentsLimit,
    );
    final effectiveMaxDepth = _options.maxSubAgentDepth.clamp(
      ContractAgent.minSubAgentDepth,
      ContractAgent.maxSubAgentDepthLimit,
    );
    return Tool(
      name: 'spawn_agents',
      parameterMode: ToolParameterMode.object,
      description:
          '并行派发 1~$effectiveMaxParallel 个专职子代理协同执行子任务。'
          '支持三种角色：researcher（纯只读调研）、coder（编码实现，建议声明 scope_paths 以便无冲突并行）、'
          'reviewer（只读审查与运行测试）。每个子代理拥有独立干净上下文（看不到主对话），'
          '请把任务背景和预期产出写清楚。',
      parameters: {
        'type': 'object',
        'properties': {
          'tasks': {
            'type': 'array',
            'description': '要派发的 1~$effectiveMaxParallel 个子任务数组',
            'items': {
              'type': 'object',
              'properties': {
                'role': {
                  'type': 'string',
                  'enum': ['researcher', 'coder', 'reviewer'],
                  'description': '子代理角色',
                },
                'title': {
                  'type': 'string',
                  'description': '简短任务标题（4~16字，展示在进度卡片上）',
                },
                'prompt': {
                  'type': 'string',
                  'description': '自包含的完整任务说明与交付要求',
                },
                'scope_paths': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description': 'coder 声明要改的相对路径或目录（无重叠可并行）',
                },
                'depends_on': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description':
                      '依赖的上游角色 ID（如 researcher / coder）或上游任务标题；系统会分波次并自动把上游交付包传递给本任务',
                },
              },
              'required': ['role', 'title', 'prompt'],
            },
          },
        },
        'required': ['tasks'],
      },
      executable: (Map<String, dynamic> args) async {
        final rawTasks = args['tasks'];
        if (rawTasks is! List || rawTasks.isEmpty) {
          return jsonEncode({'ok': false, 'error': 'tasks 不能为空'});
        }

        final specs = <SubAgentTaskSpec>[];
        for (final item in rawTasks) {
          if (item is! Map) continue;
          final role = SubAgentRole.parse((item['role'] ?? 'researcher').toString());
          final title = (item['title'] ?? '').toString().trim();
          final prompt = (item['prompt'] ?? '').toString().trim();
          if (prompt.isEmpty) continue;
          final rawScopes = item['scope_paths'];
          final scopes = rawScopes is List
              ? rawScopes.map((e) => e.toString()).where((s) => s.trim().isNotEmpty).toList()
              : const <String>[];
          final rawDeps = item['depends_on'];
          final deps = rawDeps is List
              ? rawDeps.map((e) => e.toString()).where((s) => s.trim().isNotEmpty).toList()
              : const <String>[];
          specs.add(
            SubAgentTaskSpec(
              role: role,
              title: title.isEmpty ? role.label : title,
              prompt: prompt,
              scopePaths: scopes,
              dependsOn: deps,
            ),
          );
        }
        if (specs.isEmpty) {
          return jsonEncode({'ok': false, 'error': '没有有效的子任务'});
        }

        final waves = SubAgentScheduler.planWaves(
          specs,
          maxParallel: effectiveMaxParallel,
        );
        final results = <Map<String, Object?>>[];
        final teamHandoffs = <Map<String, Object?>>[];
        final completedOutputs = <({SubAgentRole role, String title, String summary})>[];
        var seq = 0;

        for (final wave in waves) {
          final waveFutures = <Future<Map<String, Object?>>>[];
          for (final spec in wave) {
            seq++;
            final subId = 'sub-${DateTime.now().microsecondsSinceEpoch}-$seq';
            waveFutures.add(() async {
              final overrideCfg = _options.subAgentConfigs[spec.role];
              final roleClient = overrideCfg != null
                  ? buildClientFor(overrideCfg)
                  : parentClient;
              final roleModelCfg = overrideCfg != null
                  ? ModelConfig(
                      model: overrideCfg.modelName,
                      maxTokens: overrideCfg.maxOutputTokens,
                      temperature: overrideCfg.temperature,
                    )
                  : parentModelConfig;
              var toolCount = 0;
              final handoffTool = Tool(
                name: 'team_handoff',
                parameterMode: ToolParameterMode.object,
                description:
                    '向团队内另一位成员（researcher / coder / reviewer / lead）交付你的调研结论、改动清单或待验证产物。',
                parameters: const {
                  'type': 'object',
                  'properties': {
                    'to_role': {
                      'type': 'string',
                      'enum': ['researcher', 'coder', 'reviewer', 'lead'],
                      'description': '接收交付的目标角色',
                    },
                    'summary': {
                      'type': 'string',
                      'description': '交付摘要（关键结论、路径、注意事项）',
                    },
                    'artifacts': {
                      'type': 'array',
                      'items': {'type': 'string'},
                      'description': '相关文件路径或符号列表（可选）',
                    },
                  },
                  'required': ['to_role', 'summary'],
                },
                executable: (Map<String, dynamic> hArgs) async {
                  final toRole = (hArgs['to_role'] ?? 'lead').toString().trim().toLowerCase();
                  final hSummary = (hArgs['summary'] ?? '').toString().trim();
                  final rawArtifacts = hArgs['artifacts'];
                  final artifacts = rawArtifacts is List
                      ? rawArtifacts.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
                      : const <String>[];
                  final targetLabel = switch (toRole) {
                    'researcher' => '调研员',
                    'coder' => '实现员',
                    'reviewer' => '审查员',
                    _ => '主控 Lead',
                  };
                  teamHandoffs.add(<String, Object?>{
                    'from_role': spec.role.id,
                    'from_label': spec.role.label,
                    'from_title': spec.title,
                    'to_role': toRole,
                    'to_label': targetLabel,
                    'summary': hSummary,
                    'artifacts': artifacts,
                  });
                  final short = hSummary.length > 80
                      ? '${hSummary.substring(0, 79)}…'
                      : hSummary;
                  emit(
                    HeraclesSubAgentProgress(
                      subagentId: subId,
                      role: spec.role.id,
                      title: spec.title,
                      status: 'handoff',
                      tool: 'team_handoff',
                      detail: '${spec.role.label} → $targetLabel · $short',
                      toolCalls: toolCount,
                    ),
                  );
                  return jsonEncode(<String, Object?>{
                    'ok': true,
                    'delivered_to': toRole,
                    'target_label': targetLabel,
                  });
                },
              );

              final canSpawnNested = currentDepth + 1 < effectiveMaxDepth;
              final filteredTools = <Tool>[
                ...(spec.role == SubAgentRole.researcher
                    ? parentTools.where((t) => isReadOnlyToolName(t.name))
                    : parentTools.where((t) => t.name != 'spawn_agents')),
                if (canSpawnNested)
                  _buildSpawnAgentsTool(
                    parentTools: parentTools,
                    parentClient: roleClient,
                    parentModelConfig: roleModelCfg,
                    parentSystemPrompts: parentSystemPrompts,
                    compressor: compressor,
                    sharedHooks: sharedHooks,
                    emit: emit,
                    parentSessionId: '${parentSessionId}_$subId',
                    activeSubControllers: activeSubControllers,
                    currentDepth: currentDepth + 1,
                  ),
                handoffTool,
              ];

              emit(
                HeraclesSubAgentStarted(
                  subagentId: subId,
                  role: spec.role.id,
                  title: spec.title,
                  model: roleModelCfg.model,
                ),
              );

              final subState = AgentState(sessionId: '${parentSessionId}_$subId');
              final subController = AgentController();
              activeSubControllers.add(subController);
              subController.on<LLMChunkEvent>((e) {
                final thought = e.response.thought;
                if (thought != null && thought.isNotEmpty) {
                  emit(
                    HeraclesSubAgentProgress(
                      subagentId: subId,
                      role: spec.role.id,
                      title: spec.title,
                      status: 'thought_delta',
                      tool: '',
                      detail: thought,
                      toolCalls: toolCount,
                    ),
                  );
                }
                final text = e.response.textOutput;
                if (text != null && text.isNotEmpty) {
                  emit(
                    HeraclesSubAgentProgress(
                      subagentId: subId,
                      role: spec.role.id,
                      title: spec.title,
                      status: 'text_delta',
                      tool: '',
                      detail: text,
                      toolCalls: toolCount,
                    ),
                  );
                }
              });
              subController.on<AfterToolCallEvent>((e) {
                toolCount++;
                final fullOut = _flattenContent(e.result.content).trim();
                final rawOut = fullOut.replaceAll(RegExp(r'\s+'), ' ');
                final preview = rawOut.isEmpty
                    ? (e.result.isError ? '执行出错' : '完成')
                    : (rawOut.length > 72
                        ? '${rawOut.substring(0, 71)}…'
                        : rawOut);
                final clippedResult = fullOut.length > 4000
                    ? '${fullOut.substring(0, 4000)}\n…(已截断)'
                    : fullOut;
                emit(
                  HeraclesSubAgentProgress(
                    subagentId: subId,
                    role: spec.role.id,
                    title: spec.title,
                    status: e.result.isError ? 'tool_error' : 'tool_done',
                    tool: e.result.name,
                    detail: preview,
                    toolCalls: toolCount,
                    result: clippedResult,
                  ),
                );
              });

              // 组装上游队友交付包（显式 team_handoff + depends_on 上游总结）
              final inboxParts = <String>[];
              for (final h in teamHandoffs) {
                if (h['to_role'] == spec.role.id) {
                  final arts = (h['artifacts'] as List<dynamic>? ?? const [])
                      .join(', ');
                  inboxParts.add(
                    '- 来自 ${h['from_label']}（${h['from_title']}）：${h['summary']}'
                    '${arts.isNotEmpty ? '\n  产物：$arts' : ''}',
                  );
                }
              }
              if (spec.dependsOn.isNotEmpty) {
                for (final prev in completedOutputs) {
                  final matched = spec.dependsOn.any((d) {
                    final dl = d.trim().toLowerCase();
                    return prev.role.id == dl ||
                        prev.role.label.toLowerCase() == dl ||
                        prev.title.trim().toLowerCase() == dl;
                  });
                  if (matched) {
                    inboxParts.add(
                      '- 上游队友 ${prev.role.label}（${prev.title}）产出：\n${prev.summary}',
                    );
                  }
                }
              }
              final effectivePrompt = inboxParts.isEmpty
                  ? spec.prompt
                  : '${spec.prompt}\n\n[团队上游交付上下文]\n${inboxParts.join('\n')}';

              final subHooks = <AgentHook>[
                ...sharedHooks,
                if (_options.takeSubAgentSteer != null)
                  _SteerHook(() {
                    final msg = _options.takeSubAgentSteer!.call(subId);
                    final trimmed = msg?.trim() ?? '';
                    if (trimmed.isNotEmpty) {
                      emit(
                        HeraclesSubAgentProgress(
                          subagentId: subId,
                          role: spec.role.id,
                          title: spec.title,
                          status: 'user_message',
                          tool: '',
                          detail: trimmed,
                          toolCalls: toolCount,
                        ),
                      );
                    }
                    return trimmed.isEmpty ? null : trimmed;
                  }),
              ];

              final sw = Stopwatch()..start();
              var ok = true;
              String summary = '';
              try {
                final subAgent = StatefulAgent(
                  name: 'heracles_${spec.role.id}',
                  client: roleClient,
                  modelConfig: roleModelCfg,
                  state: subState,
                  tools: filteredTools,
                  systemPrompts: [
                    ...parentSystemPrompts,
                    spec.role.systemInstruction,
                  ],
                  compressor: compressor,
                  loopDetector: DefaultLoopDetector(
                    state: subState,
                    client: ContractLoop.enableSelfDiagnosedLoopCheck
                        ? roleClient
                        : null,
                    modelConfig: ContractLoop.enableSelfDiagnosedLoopCheck
                        ? roleModelCfg
                        : null,
                    toolLoopThreshold: ContractRunContinue.identicalCallThreshold,
                  ),
                  hooks: subHooks,
                  controller: subController,
                  isSubAgent: true,
                  disableSubAgents: true,
                  maxTurns: ContractAgent.subAgentMaxTurns,
                );
                await for (final ev
                    in subAgent.runStream([UserMessage.text(effectivePrompt)])) {
                  if (ev.eventType == StreamingEventType.functionCallRequest) {
                    final calls = ev.data as List<FunctionCall>;
                    for (final c in calls) {
                      final parsed = _safeParseArgs(c.arguments);
                      final hint = (parsed['path'] ??
                              parsed['command'] ??
                              parsed['query'] ??
                              parsed['pattern'] ??
                              parsed['url'] ??
                              '')
                          .toString()
                          .trim();
                      final strArgs = <String, String>{
                        for (final entry in parsed.entries)
                          entry.key: '${entry.value ?? ''}',
                      };
                      emit(
                        HeraclesSubAgentProgress(
                          subagentId: subId,
                          role: spec.role.id,
                          title: spec.title,
                          status: 'tool_start',
                          tool: c.name,
                          detail: hint.length > 60
                              ? '${hint.substring(0, 59)}…'
                              : hint,
                          toolCalls: toolCount,
                          arguments: strArgs,
                        ),
                      );
                    }
                  }
                }
                final resMsgs = subState.history.messages;
                for (var i = resMsgs.length - 1; i >= 0; i--) {
                  final m = resMsgs[i];
                  if (m is ModelMessage &&
                      (m.textOutput ?? '').trim().isNotEmpty) {
                    summary = m.textOutput!.trim();
                    break;
                  }
                }
                if (summary.isEmpty) summary = '（子代理未返回正文）';
              } catch (e) {
                ok = false;
                summary = '子代理执行失败：$e';
              } finally {
                sw.stop();
                activeSubControllers.remove(subController);
              }

              emit(
                HeraclesSubAgentFinished(
                  subagentId: subId,
                  role: spec.role.id,
                  title: spec.title,
                  model: roleModelCfg.model,
                  ok: ok,
                  summary: summary,
                  elapsedMs: sw.elapsedMilliseconds,
                  toolCalls: toolCount,
                ),
              );

              return <String, Object?>{
                'subagent_id': subId,
                'role': spec.role.id,
                'title': spec.title,
                'model': roleModelCfg.model,
                'ok': ok,
                'elapsed_ms': sw.elapsedMilliseconds,
                'tool_calls': toolCount,
                'summary': summary,
              };
            }());
          }
          final waveOut = await Future.wait(waveFutures);
          for (final r in waveOut) {
            completedOutputs.add((
              role: SubAgentRole.parse((r['role'] ?? 'researcher').toString()),
              title: (r['title'] ?? '').toString(),
              summary: (r['summary'] ?? '').toString(),
            ));
          }
          results.addAll(waveOut);
        }

        return jsonEncode(<String, Object?>{
          'ok': true,
          'wave_count': waves.length,
          'handoffs': teamHandoffs,
          'results': results,
        });
      },
    );
  }

  /// 构建隔离上下文的通用 `worker` 子代理，只向主上下文返回最终结论。
  SubAgent _workerSubAgent() => SubAgent(
        name: 'worker',
        description: '通用工作者：在干净上下文里执行研究、探索、批量核对类子任务，'
            '只把最终结论带回来。task_description 必须自包含（worker 看不到主对话）。',
        agentFactory: (parent) {
          final workerState = AgentState(
            sessionId:
                '${parent.state.sessionId}_w${DateTime.now().microsecondsSinceEpoch}',
          );
          return StatefulAgent(
            name: '${parent.name}_worker',
            client: parent.client,
            modelConfig: parent.modelConfig,
            state: workerState,
            tools: parent.tools,
            systemPrompts: List.of(parent.systemPrompts),
            compressor: parent.compressor,
            loopDetector: DefaultLoopDetector(
              state: workerState,
              // ★ worker 同样关掉"自我诊断"分支（理由见 ContractLoop）
              client: ContractLoop.enableSelfDiagnosedLoopCheck
                  ? parent.client
                  : null,
              modelConfig: ContractLoop.enableSelfDiagnosedLoopCheck
                  ? parent.modelConfig
                  : null,
              toolLoopThreshold: ContractRunContinue.identicalCallThreshold,
            ),
            hooks: parent.hooks,
            // 独立事件总线：worker 的过程事件无人订阅 ⇒ 隔离（见上方注释 1）
            controller: AgentController(),
            isSubAgent: true,
            disableSubAgents: true,
            maxTurns: 12,
          );
        },
      );
}

/// 事件出口 —— 桥已关就丢弃，绝不往已关闭的 controller 里写。
///
/// `StreamController.add` 在已关闭时会抛 `StateError`；生产者在
/// "消费端提前取消"之后还会继续跑一小段，必须在这里挡住。
class _Emitter {
  _Emitter(this._bridge);
  final StreamController<HeraclesEvent> _bridge;

  /// 向事件流发送事件，若控制器已关闭则静默丢弃。
  void call(HeraclesEvent event) {
    if (_bridge.isClosed) return;
    _bridge.add(event);
  }
}

/// **工具调用预算 hook** —— 挂在框架的 `beforeToolCall` 上。
///
/// ## 为什么必须是 hook 而不是"在事件回调里数"
///
/// `AfterToolCallEvent` 是**工具执行完**才发的。在那里数意味着"第 201 次调用
/// 已经跑完了才知道超限"—— 预算要能**拦住**第 201 次，就得在执行前数。
///
/// `AgentHook.beforeToolCall` 是 `FutureOr` 且被 await ⇒ 返回 `abort` 会
/// 立刻抛 `AgentException(stopByController)`，框架不会执行那个工具。
class _ToolBudgetHook extends AgentHook {
  _ToolBudgetHook({
    required this.maxToolCalls,
    required this.onExceeded,
    this.onWarning,
  });

  final int maxToolCalls;
  final void Function() onExceeded;

  /// 预警回调（2026-10-24，E5）：75% / 90% 各播一次 —— 止损不该是
  /// 用户第一次听说预算的地方。`null` = 不预警（旧行为）。
  final void Function(int used, int limit)? onWarning;
  bool _warned75 = false;
  bool _warned90 = false;

  int _count = 0;

  /// 工具调用前计数并在达到 75%/90% 阈值时触发预警，超限时中止调用。
  @override
  FutureOr<ToolCallHookResult> beforeToolCall(ToolCallHookContext context) {
    _count++;
    final warn = onWarning;
    if (warn != null) {
      if (!_warned90 && _count >= maxToolCalls * 0.90) {
        _warned90 = true;
        warn(_count, maxToolCalls);
      } else if (!_warned75 && _count >= maxToolCalls * 0.75) {
        _warned75 = true;
        warn(_count, maxToolCalls);
      }
    }
    if (_count > maxToolCalls) {
      onExceeded();
      return ToolCallHookResult.abort(
        reason: '工具调用已达上限 $maxToolCalls',
      );
    }
    return ToolCallHookResult.proceed(context.call);
  }
}

/// **计划前置门禁**（P1，2026-10-25）—— 框架 must 与 auto 行为一致，
/// 这个是我们自己的强制层。
///
/// 产出第一份计划（write_todos）之前：执行类工具全拒（拒绝信息指路
/// "先用 write_todos 列计划"）；读类工具（read/list/find/grep/web_fetch/
/// check_device_state）与 ask_user/save_memory 放行 —— 先看清楚再计划。
/// 计划存在后永久放行。
class _PlanGateHook extends AgentHook {
  _PlanGateHook({required this.isReadAllowed});

  /// 判定"读类工具"的回调（宿主注入，保持 hook 与工具清单解耦）。
  final bool Function(String tool) isReadAllowed;

  /// 工具调用前检查是否已制定计划，未列计划前仅放行 `write_todos` 与只读工具。
  @override
  FutureOr<ToolCallHookResult> beforeToolCall(ToolCallHookContext context) {
    final st = context.agent.state;
    final hasPlan = st.plan != null && st.plan!.steps.isNotEmpty;
    if (hasPlan) return ToolCallHookResult.proceed(context.call);

    final tool = context.call.name;
    if (tool == 'write_todos' || isReadAllowed(tool)) {
      return ToolCallHookResult.proceed(context.call);
    }
    return ToolCallHookResult.deny(content: [
      TextPart(
        '未执行：当前开启了"计划前置"模式 —— 动手之前必须先用 '
        '`write_todos` 把任务拆成清单（当前目标/步骤/顺序），'
        '然后按清单执行。你可以先用读取类工具了解情况，'
        '但改任何东西之前先列计划。',
      ),
    ]);
  }
}

/// **连续失败反思**（P3，2026-10-25）—— 反思环节由架构触发。
///
/// 连续失败达到阈值 ⇒ afterToolCall 注入反思指令（injectedMessages）：
/// "停下来分析根因、换方法，不要原样重试"。成功一次即重置。
/// 只在下一轮的上下文里出现一条 —— 轻量，不加额外 LLM 调用。
class _ReflectionHook extends AgentHook {
  _ReflectionHook({required this.threshold});
  final int threshold;
  int _consecutiveFailures = 0;

  /// 工具调用后统计连续失败次数，达到阈值时注入反思指令并重置计数。
  @override
  Future<ToolResultHookResult> afterToolCall(ToolResultHookContext context) {
    if (context.result.isError) {
      _consecutiveFailures++;
      if (_consecutiveFailures >= threshold) {
        _consecutiveFailures = 0; // 触发一次即重置（不连环轰炸）
        return Future.value(ToolResultHookResult.proceed(
          injectedMessages: [
            UserMessage.text(
              '[反思指令] 你已连续 $threshold 次工具失败。停下来想清楚：'
              '(1) 逐条核对上面的失败原因，找出共同的根因；'
              '(2) 换一种不同的方法（不是原样重试）；'
              '(3) 如果这条路确实走不通，如实告诉用户卡在哪。',
            ),
          ],
        ));
      }
    } else {
      _consecutiveFailures = 0;
    }
    return Future.value(ToolResultHookResult.proceed());
  }
}

/// **计划自动推进 hook**（P0，2026-10-31）—— 清单要跟着真实执行走。
///
/// ## 为什么需要（真因）
///
/// 框架的计划帧只在模型主动 `write_todos` 时发。模型经常"闷头做五六步、
/// 最后才 update 一次" ⇒ 灵动岛在整段任务里**一动不动**，用户以为它没进展。
/// 本 hook 在执行类工具**成功后**推进一格并播 `PlanChangedEvent`，
/// 让清单跟着真实执行走（模型主动更新仍然优先，见 [noteExternalPlan]）。
///
/// ## 规则（钉死，测试覆盖）
///
/// · 只在本轮**已有计划**时生效；工具**成功**（`isError == false`）才推进；
/// · **不推进**的工具（[skipTools]）：计划/问答/记忆/技能等元数据工具 +
///   纯读工具 —— 它们成功**不代表完成了一个 todo**；
/// · 动作：有 `inProgress` ⇒ 标 `completed`，再把下一个 `pending` 标
///   `inProgress`；没有 `inProgress` ⇒ 只把第一个 `pending` 标 `inProgress`
///   （**本步不标 done** —— 还没真开始做）；
/// · **每步只自动推进一次**（[_autoAdvanced] 记账 + 状态本身）；
///   模型随后 `write_todos` **以模型为准**：收到外部计划帧时清空记账；
/// · 失败步骤**绝不**标 done（`isError` 直接 return，不改任何状态）；
/// · `plan_closed` 语义不变：全部 done/cancelled 才算 `reachedGoal=true`。
class _PlanProgressHook extends AgentHook {
  /// 不推进计划的工具（与 `_ApprovalPolicy._readOnly` 同族）。
  ///
  /// 为什么这些不算"完成一步"：它们要么是**元数据操作**（改计划/问人/
  /// 存记忆/切技能 —— 不产生工作成果），要么是**纯读**（看文件/查状态
  /// 不等于做完了某步）。把它们算进去会让清单连续跳格、甚至跳过头。
  static const skipTools = {
    // 计划 / 问答 / 记忆 / 技能（元数据）
    'write_todos', 'ask_user', 'save_memory', 'propose_global_memory',
    'activate_skills', 'deactivate_skills', 'list_skills',
    // 纯读
    'read_file', 'list_files', 'find_files', 'grep_files',
    'web_fetch', 'check_device_state',
    // MCP 只读
    'mcp_list_tools', 'mcp_list_resources', 'mcp_list_prompts',
    'mcp_read_resource', 'mcp_get_prompt',
    // git 只读
    'git_status', 'git_log', 'git_diff', 'git_branches', 'git_show_commit',
  };

  /// 已自动推进过的步骤 key（`序号\t描述`）。
  ///
  /// 为什么需要：状态本身（completed）只能挡住"再标一次 done"，
  /// 挡不住"模型把同一步改回 inProgress 后又被自动完成"的抖动；
  /// 也用它在模型覆盖时整体重置。
  final Set<String> _autoAdvanced = <String>{};

  /// 本 hook 最近一次播出去的 `PlanState` 对象（identify 自己的帧）。
  ///
  /// `controller.publish` 是**同步**的：监听回调会在本行内执行，
  /// 靠对象同一性区分"自动帧"与"模型帧"，避免自己把自己的记账清掉
  /// （那会导致同一步被反复推进）。
  Object? _lastPublishedPlan;

  /// 生成计划步骤的唯一标识键（索引与描述拼接），用于防重复自动推进。
  static String _keyOf(int index, String description) =>
      '$index\t$description';

  /// 监听器回调：区分模型帧与自动帧。
  ///
  /// · `identical(plan, _lastPublishedPlan)` ⇒ 自己刚播的，**不动记账**；
  /// · 其它帧（模型 `write_todos`）⇒ **重置记账**（模型覆盖优先）。
  void noteExternalPlan(PlanState? plan) {
    if (plan == null) return;
    if (identical(plan, _lastPublishedPlan)) return;
    _autoAdvanced.clear();
    _lastPublishedPlan = null;
  }

  /// 执行类工具成功后自动推进当前计划步骤状态并发布 `PlanChangedEvent`。
  @override
  FutureOr<ToolResultHookResult> afterToolCall(ToolResultHookContext context) {
    final result = context.result;
    // ★ 失败/被拒绝的调用绝不推进，更不得标 done。
    if (result.isError) return ToolResultHookResult.proceed(result: result);
    if (skipTools.contains(result.name)) {
      return ToolResultHookResult.proceed(result: result);
    }
    final plan = context.agent.state.plan;
    if (plan == null || plan.steps.isEmpty) {
      return ToolResultHookResult.proceed(result: result);
    }

    final steps = plan.steps;
    var changed = false;

    final ip = steps.indexWhere((s) => s.status == StepStatus.inProgress);
    if (ip >= 0) {
      // 1) 当前步做完了（每步只自动推进一次）。
      final key = _keyOf(ip, steps[ip].description);
      if (!_autoAdvanced.contains(key)) {
        steps[ip].status = StepStatus.completed;
        _autoAdvanced.add(key);
        changed = true;
        // 2) 再开下一个 pending；没有 pending（最后一步）⇒ 全完成，停。
        final next = steps.indexWhere((s) => s.status == StepStatus.pending);
        if (next >= 0) {
          steps[next].status = StepStatus.inProgress;
        }
      }
    } else {
      // 没有 inProgress ⇒ 只"开始"第一个 pending，**本步不标 done**。
      final next = steps.indexWhere((s) => s.status == StepStatus.pending);
      if (next >= 0) {
        steps[next].status = StepStatus.inProgress;
        changed = true;
      }
    }

    if (!changed) return ToolResultHookResult.proceed(result: result);
    _lastPublishedPlan = plan;
    // 用框架既有事件通道播一帧 ⇒ 宿主 `HeraclesPlanUpdated` 照常转发。
    context.agent.controller?.publish(PlanChangedEvent(context.agent, plan));
    return ToolResultHookResult.proceed(result: result);
  }
}

/// **插队发送 hook**（P0，2026-10-30）—— 轮间注入用户插话。
///
/// ## 为什么挂在 `onTurnCompletion`
///
/// 这是框架唯一"当前轮完整结束、下一轮尚未开始"的挂载点：
/// · 不打断在途的模型流 / 工具执行（用户要的是"补一句"，不是"停下来"）；
/// · `continueWith([UserMessage.text(...)])` 会把这句话作为**用户消息**
///   追加进历史，模型下一轮自然看到；
/// · ask/审批挂起时轮不会结束 ⇒ 插话自动排到恢复后的下一轮（不会插到
///   一个"还没结束"的轮中间）。
///
/// ## 与"停止"的边界（不许混淆）
///
/// 停止 = `CancelToken`（立刻掐断在途请求）；插话 = 本 hook（只等轮结束）。
/// 两者代码路径完全独立 —— 拿插话去 cancel 是产品事故。
class _SteerHook extends AgentHook {
  _SteerHook(this._take);

  /// 取一条插话（宿主保证线程安全、取一条少一条）。返回 null/空白 = 没有。
  final String? Function() _take;

  /// 轮次结束时拉取用户插队消息，非空时注入历史并指示继续下一轮。
  @override
  Future<TurnCompletionHookResult> onTurnCompletion(
    TurnCompletionHookContext context,
  ) async {
    final raw = _take();
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return const TurnCompletionHookResult.accept();
    return TurnCompletionHookResult.continueWith([
      UserMessage.text(text),
      UserMessage.text(
        '[系统提醒：防串台] 如果用户刚发的这条是一个新的独立任务（而非对当前任务的补充或纠偏），'
        '请只完成这个新任务并告诉用户结果；不要在完成后擅自继续做上一个未完成的任务，'
        '而是在回答末尾提醒用户上一个任务还没做完、目前做到哪一步，并询问「需要继续做吗？」。',
      ),
    ]);
  }
}

/// **只思考不动手门禁**（2026-11-04）—— 拦"假装在干活"的沉默收尾。
///
/// ## 真机现场（用户 2026-11-03 22:29 截图）
///
/// 下发完整任务后，每一轮只有 `分析完成` / `思考完成`，**没有正文、没有写文件**，
/// 然后这一轮就结束了 —— 用户必须反复手打「继续」，任务永远推进不了。
///
/// ## 为什么框架不会拦（必须在装配层堵）
///
/// `stateful_agent.dart` 的 `_ModelMessageAccumulator.isEmptyResponse` 把
/// 「只有 thought」判成**真实一轮**（有意为之：思考也是模型产出），于是
/// 「空响应重试」不触发；主循环再看到 `functionCalls.isEmpty` ⇒ `break`
/// ⇒ 整轮 run **正常结束**。用户那边既没有正文也没有错误 —— 最坏的失败形态。
///
/// ## 本 hook 的两级处置
///
/// 1. **还有续跑预算**（框架 `maxTurnContinuations`）：注入一条明确的行动指令，
///    把"继续分析"顶成"立刻动手"，并把 `stop_reason`/输出 token 数说清楚；
/// 2. **预算用尽仍只思考**：抛一个**可见的**失败（不是沉默结束），
///    理由含诊断数字（stop_reason、输出 tokens），用户能据此判断是该换模型、
///    调小思考强度，还是把任务拆小。
///
/// ## 边界（刻意不做的事）
///
/// · 有正文 ⇒ 放行（正常收尾）；
/// · 有工具调用 ⇒ 放行（在干活）；
/// · thought 也是空（真正零产出）⇒ 交给框架既有的「空响应重试」路径，不抢。
class _ThoughtOnlyGateHook extends AgentHook {
  /// 轮次结束时拦截仅有思考而无正文或工具调用的沉默收尾，催促执行或报错。
  @override
  Future<TurnCompletionHookResult> onTurnCompletion(
    TurnCompletionHookContext context,
  ) async {
    final m = context.finalMessage;
    // 有正文 / 有工具调用 ⇒ 不是本 hook 的事
    if ((m.textOutput ?? '').trim().isNotEmpty) {
      return const TurnCompletionHookResult.accept();
    }
    if (m.functionCalls.isNotEmpty) {
      return const TurnCompletionHookResult.accept();
    }
    final thought = (m.thought ?? '').trim();
    // 连思考都没有 ⇒ 框架的空响应重试 + 循环检测负责，这里不插手
    if (thought.isEmpty) return const TurnCompletionHookResult.accept();

    final stop = m.stopReason ?? 'unknown';
    final completionTokens = m.usage?.completionTokens;
    final truncated = stop == 'length' ||
        stop == 'max_tokens' ||
        stop == 'max_completion_tokens';
    final tokenNote =
        completionTokens == null ? '' : '，本轮输出 $completionTokens tokens';

    // ---- 还有预算：推它一把（说清"只分析不行，必须动手"）----
    final remaining =
        context.maxContinuations - context.continuationCount - 1;
    if (remaining > 0) {
      return TurnCompletionHookResult.continueWith([
        UserMessage.text(
          '[系统提醒] 你上一轮**只输出了思考**：没有任何正文，也没有调用任何工具'
          '（stop_reason=$stop$tokenNote）。'
          '用户看到的只有「思考完成」，任务一点没推进。\n'
          '现在请立刻动手，二选一：\n'
          '1) 调用工具推进任务（例如 write_file / run_shell_command / read_file）；\n'
          '2) 如果确实做完了或做不了，用**正文**明确告诉用户结论与原因。\n'
          '${truncated ? '⚠️ 上一轮被输出上限截断：这次只做**最小的一步**，'
              '不要在思考里长篇铺陈。' : ''}',
        ),
      ]);
    }

    // ---- 预算用尽：可见失败（绝不沉默收尾）----
    throw AgentException(
      AgentExceptionCode.unknown,
      '模型连续 ${context.continuationCount + 1} 轮**只输出思考**，'
          '既没有正文也没有工具调用，任务没有推进'
          '（stop_reason=$stop$tokenNote）。'
          '${truncated ? '疑似输出上限被思考吃光：建议把任务拆小、调低思考强度，或换模型重试。' : '建议换个更明确的下发方式，或换模型重试。'}',
    );
  }
}

/// **完成门禁 hook**（P4，2026-10-25）—— "带病收尾"被架构拦下。
///
/// 本轮发生过文件写/编辑（= verify 跑过）且最后一次验证**失败**时，
/// onTurnCompletion 返回 continueRun：注入一条继续消息让模型回到
/// 修复循环。验证通过（或没写过文件）⇒ 正常收尾。
///
/// ## 为什么只拦"最后一次失败"
///
/// 模型可能修几次才过 —— 中间态失败不拦收尾，只有**最终态**/// 失败才说明任务带着问题结束。验证通过后标志被覆盖，正常放行。
class _VerifyGateHook extends AgentHook {
  _VerifyGateHook({required List<bool> lastVerifyFailed})
      : _lastVerifyFailed = lastVerifyFailed; // ignore: prefer_initializing_formals — 命名参数不能以下划线开头

  /// 共享的可变标志（与 verify 回调同源）：空 = 没验证过；[true] = 失败。
  final List<bool> _lastVerifyFailed;

  /// 轮次结束时检查最近一次自动验证是否失败，未通过则要求修复后继续。
  @override
  Future<TurnCompletionHookResult> onTurnCompletion(
    TurnCompletionHookContext context,
  ) async {
    if (_lastVerifyFailed.isNotEmpty && _lastVerifyFailed.first) {
      return TurnCompletionHookResult.continueWith([
        UserMessage.text(
          '[自动验证未通过] 刚才的验证命令失败了（见上方工具结果）。'
          '请修复问题后重新验证；确认通过后再给出最终回答。',
        ),
      ]);
    }
    return const TurnCompletionHookResult.accept();
  }
}

/// **「命令即授权」检测（2026-11-23 用户裁定）**。
///
/// 本轮用户指令明确要求向外发送（发送 / 发消息 / 发给 / send）⇒
/// `phone_ui` 的 outboundMessage 门禁放行"点发送"动作 —— 用户的命令
/// 本身就是授权，不再对最后一步反复要确认（真机实测：门禁把
/// 「打开QQ给X发送消息：你好」这种任务卡死在最后一步）。
///
/// 局限（如实记录）：正则近似，不是语义理解；漏判时动作仍会被拦，
/// 用户可自行接管完成。密码 / 支付 / 系统权限三类**不受此裁定影响**，
/// 依旧永远要人（fail-closed 不变）。
final RegExp _outboundCommandIntent = RegExp(
  r'发送|发消息|发给|send',
  caseSensitive: false,
);

/// **本轮是否允许"点发送"**（outboundMessage 门禁的授权来源）。
///
/// 两个来源，任一成立即授权：
/// 1. 用户指令里明确要求向外发送（「命令即授权」，2026-11-23）；
/// 2. 宿主报告已豁免询问（「确认方式 = 始终免确认」或本轮点过「本轮允许」，
///    2026-11-26 用户反馈「开了始终不询问，发评论还问我确定发送」）。
///
/// 抽出成顶层函数是为了**可单测**：这条判定直接决定"要不要多问一次"，
/// 而它依赖的 gate 状态在真机上很难复现（改一次设置 + 跑一次真实发送）。
bool outboundSendAuthorized({
  required String userRequest,
  required bool approvalsWaived,
}) =>
    approvalsWaived || _outboundCommandIntent.hasMatch(userRequest);

/// **审批门禁 hook**（2026-10-24 接线）—— 把 AGENTS.md 的
/// 「工具白名单 + 参数门禁三态（Allow/NeedsApproval/Deny）」重新变成架构保证。
///
/// ## 为什么必须是 hook 而不是"工具返回 NeedsApproval 再处理"
///
/// 旧思路是能力层返回 `CapabilityNeedsApproval`，翻译层把它变成一句文本提示
/// —— 那**不拦截任何东西**：模型收到"需要用户批准"这句提醒后照跑不误。
/// 拦截必须发生在**执行之前**，而框架唯一的执行前挂载点就是
/// `AgentHook.beforeToolCall`（被 await，返回 `deny` 可以用合成结果替代执行）。
///
/// ## 三个出口
///
/// · 不需要批准（档位放行 / 完全访问）⇒ `proceed`，工具正常执行；
/// · 需要批准且用户同意 ⇒ `proceed`；
/// · 需要批准但**拒绝 / 超时 / 无审批通道** ⇒ `deny` —— 模型收到的是
///   一条**合成失败结果**（"用户拒绝了…"），这一轮的循环照常继续，
///   模型可以换路，但**那个操作没有发生**。fail-closed：拿不到"允许"就当拒绝。
///
/// ## 为什么拒绝文案要劝"不要原样重试"
///
/// 不劝的话，模型的自然反应是再调一次（它会以为刚才是环境抖动）⇒
/// 用户被同一个弹窗连着轰炸。把"换路或询问"写进结果里，是在模型
/// 唯一必读的通道（工具结果）上给出路。
class _ApprovalHook extends AgentHook {
  _ApprovalHook({required this.mode, required this.gate});

  final ApprovalMode mode;
  final AskGate? gate;

  /// **会改工作区状态**的文件工具 —— `manual` 档要批；
  /// `workspaceAuto` 档放行（这正是该档位文案"工作区内修改自动执行"的含义）。
  static const _workspaceMutating = {
    'write_file', 'edit', 'apply_patch', 'mkdir',
    // 1.0 DOC-01（2026-11-17）：生成 DOCX 是写操作 ⇒ 与 write_file 同级审批。
    'write_document',
    // 2026-12-07：HTML 离屏渲染为 PNG/JPG，属于工作区内写文件。
    'render_html_to_image',
    // 2026-12-22：按需调用云端生图并落盘工作区，同样属于写文件。
    'generate_image',
    // 1.0 RESEARCH-01（2026-11-17）：写调研报告同样是写操作。
    'write_research_report',
    // 1.0 DOC-01（2026-11-17）：生成 PPT 同样是写操作。
    'write_pptx',
    // 1.0 DATA-01（2026-11-17）：分析→报告直达，同样是写操作。
    'write_data_report',
    // 1.0 DATA-01：把分析结果直接落成 CSV/XLSX 也是写操作。
    'write_table',
    // 1.0 SHARE-01（2026-11-17）：导出分享件同样是写操作。
    'export_session_markdown',
  };

  /// **破坏性三件套** —— 删/移/复制都是不可逆或难逆的，任何非完全访问档都批。
  static const _destructive = {
    'delete_path',
    'move_path',
    'copy_path',
    // 1.0 FILE-01（2026-11-17）：批量改名/移动是"多条破坏性操作的组合"，
    // 不可逆（虽然实现了回滚，但回滚本身也可能失败）⇒ 与三件套同级。
    'apply_file_ops',
    // 2026-11-30：自我扩展的 `connect_mcp` 写的是**工作区内**
    // `.heracles/mcp.json`（合并 MCP 服务器）⇒ 属于工作区内写操作。
    // （`install_skill` / `write_global_doc` 不在这里：它们写 App 自己的全局目录，
    //  会话页显示"超出工作区范围"是正确的安全提示。）
    'connect_mcp',
  };

  /// shell —— 能执行任意命令，是最大的权力面；硬禁令（kill 等）在工具层，
  /// 这里管的是"剩下的所有命令"要不要用户点头。
  static const _shell = {'run_shell_command'};

  /// 手机界面操作 —— 点下去就是**在用户手机上真的点了一下**（可能下单、发消息、付款）。
  static const _deviceUi = {'phone_ui'};

  /// APK 五件套 —— 构建写 staging、安装直接动设备，全部按高危算。
  static const _apk = {
    'build_apk', 'apk_decompile', 'apk_recompile', 'apk_sign', 'install_apk',
  };

  /// **只读工具白名单** —— 任何档位都不需要审批（它们不改任何状态）。
  ///
  /// ## ★ 这张表的存在方式，与上面四张表是反的（fail-closed 的关键）
  ///
  /// 改动之前这里没有白名单，判定是"**工具在不在危险表里**"：
  ///
  /// ```dart
  /// // ❌ 旧实现（fail-open）
  /// workspaceAuto => _destructive.contains(tool) || _shell.contains(tool) || ...
  /// ```
  ///
  /// 那意味着：**任何没有登记的新工具都默认"不用审批"**。
  /// 加 git 工具、MCP 工具、将来任何第三方工具时，它会**静默放行** ——
  /// 而 H1/SEC3 的立身之本是 **fail-closed**。
  ///
  /// 现在反过来：默认"要审批"，只有本白名单里的才放行。
  /// 新增工具时**忘了登记 ⇒ 变成"要审批"**（安全侧的默认），
  /// 而不是"静默放行"（危险侧的默认）。
  ///
  /// ## 三层安全：为什么这些可以免审批
  ///
  /// 1. **纯读**（read/list/find/grep/web_fetch/check_device_state）——
  ///    不写任何东西；`web_fetch` 有 SSRF 闸、结果的 SEC1 包裹在工具层。
  /// 2. **不改工作区**（ask_user / save_memory / write_todos / skills）——
  ///    `save_memory` 只往记忆文件追加（且有 SEC4 密钥闸），
  ///    `write_todos` 只改计划元数据，skills 的 activate/deactivate
  ///    只改"当前激活列表"。
  /// 3. **MCP 的只读子集**（list/read）—— `mcp_call_tool` **故意不放进来**：
  ///    它能调任意外部工具，是本表里最危险的一个，必须逐次审批。
  static const _readOnly = {
    // 文件读
    'read_file', 'view_image', 'list_files', 'find_files', 'grep_files',
    'list_settings',
    // 文档 / 表格的**纯读**（2026-11-17）：只读字节并解析，不写任何状态。
    // ⚠️ 曾经漏登记 ⇒ manual/workspaceAuto 下读文档/分析表格会弹审批，
    //    与"读取/分析可自动执行"的产品裁定冲突（fail-closed 默认把未知工具
    //    当成要审批）。新增只读工具务必同时登记这里。
    'read_document', 'analyze_table',
    // 1.0 DATA-01：两表关联的**只读预览**（要落盘走 write_table）。
    'join_tables',
    // 批量文件操作**预检**是纯读（只查存在性、不执行）⇒ 免审批；
    // 真正执行走 move_path（破坏性，逐条审批）。
    'preview_file_ops',
    // 网络 / 设备读
    'web_fetch', 'check_device_state',
    // 交互 / 记忆 / 计划（不改工作区）
    'ask_user', 'save_memory', 'write_todos',
    'activate_skills', 'deactivate_skills',
    // MCP 只读
    'mcp_list_tools', 'mcp_list_resources', 'mcp_list_prompts',
    'mcp_read_resource', 'mcp_get_prompt',
    // git 只读（2026-10-27，Step 2）
    'git_status', 'git_log', 'git_diff', 'git_branches', 'git_show_commit',
  };

  /// 这个工具在当前档位下要不要批准。
  ///
  /// ## 三档语义（与 App 设置页文案逐字对应）
  ///
  /// | 档位 | 判定 |
  /// |---|---|
  /// | [fullAccess] | 全放行（用户的明确选择，含"我知道风险"）|
  /// | [workspaceAuto] | 白名单里的 + **工作区内修改**（`write_file` 等）放行；其余一律要批 |
  /// | [manual] | 只有白名单放行；**任何**会改状态的都要批 |
  ///
  /// ## 关键：未知工具 ⇒ 要审批（fail-closed）
  ///
  /// 见 [_readOnly] 的注释。这条是加 git/第三方工具时的安全网。
  bool needsApproval(String tool) => switch (mode) {
        ApprovalMode.fullAccess => false,
        ApprovalMode.workspaceAuto =>
          !_readOnly.contains(tool) && !_workspaceMutating.contains(tool),
        ApprovalMode.manual => !_readOnly.contains(tool),
      };

  /// 工具调用前按当前审批档位校验权限，必要时请求用户批准或拒绝执行。
  @override
  Future<ToolCallHookResult> beforeToolCall(ToolCallHookContext context) async {
    final tool = context.call.name;
    // 对 `update_setting` 做按键分级门禁：密钥一律拒绝；非敏感偏好在自动档直接生效；
    // 权限/安全敏感键在非完全访问档始终需要用户审批。
    if (tool == 'update_setting') {
      final rawKey =
          _argsMapOf(context.call.arguments)['key']?.toString().trim() ?? '';
      if (rawKey.isNotEmpty && isSecretSettingKey(rawKey)) {
        return ToolCallHookResult.deny(content: [
          TextPart('禁止通过对话读取或修改 API Key / Token 等密钥设置。'),
        ]);
      }
      final isSensitive = kSensitiveSettingKeys.contains(rawKey);
      if (!isSensitive && mode != ApprovalMode.manual) {
        return ToolCallHookResult.proceed(context.call);
      }
    }
    if (!needsApproval(tool)) {
      return ToolCallHookResult.proceed(context.call);
    }

    final g = gate;
    // ★ 2026-11-25（对齐 dsh-go 的 ConfirmMode）：宿主已给出"本任务 / 始终免确认"
    //   豁免 ⇒ 不再问。豁免判定**只在宿主**（点按钮的那一侧），后端只读一个布尔量，
    //   避免双份档位状态漂移。硬红线（凭据/支付/系统权限）在工具层直接拒，
    //   根本不走到这里，所以豁免不会把红线也一起放开。
    //   用可选接口 [ApprovalWaiver]：不实现的宿主/测试替身 = 永不豁免（旧行为）。
    final waiver = g is ApprovalWaiver ? g as ApprovalWaiver : null;
    if (waiver != null && waiver.approvalsWaived) {
      return ToolCallHookResult.proceed(context.call);
    }

    // fail-closed：有审批要求但没有审批通道（无 UI 的环境）⇒ 拒绝，并明说原因。
    if (g == null) {
      return ToolCallHookResult.deny(content: [
        TextPart(
          '未执行：`$tool` 在当前档位下需要用户批准，'
          '但这个环境没有可用的审批通道（无 UI）。按 fail-closed 原则拒绝执行；'
          '请改用不需要该操作的方式，或告诉用户无法继续的原因。',
        ),
      ]);
    }

    final args = _argsMapOf(context.call.arguments);
    final allowed = await g.requestApproval(
      callId: context.call.id,
      toolName: tool,
      args: args,
      risk: _riskOf(tool),
      detail: _summaryOf(tool, args),
      workspaceInside: _workspaceInside(tool),
    );
    if (allowed) {
      return ToolCallHookResult.proceed(context.call);
    }
    return ToolCallHookResult.deny(content: [
      TextPart(
        '未执行：用户拒绝了这次 `$tool` 调用（超时或关闭弹窗也按拒绝计）。'
        '**不要原样重试同一调用** —— 那只会再次弹窗打扰用户；'
        '请换一种不需要该操作的方式完成任务，或在最终回答里说明被拒后无法继续的部分。',
      ),
    ]);
  }

  /// 把模型给的原始参数 JSON 解析成字符串 map（弹窗展示用）。
  ///
  /// 解析失败不抛 —— 审批弹窗不能因为参数坏了而炸；给个 `_raw` 兜底，
  /// 用户至少能看到原始串。
  Map<String, String> _argsMapOf(String raw) {
    try {
      final v = jsonDecode(raw);
      if (v is Map) {
        return {
          for (final e in v.entries)
            e.key.toString(): e.value?.toString() ?? '',
        };
      }
    } catch (_) {
      // 落到下面的兜底
    }
    return {'_raw': raw};
  }

  /// 弹窗顶部的原因行（一句人话 + 参数短预览；完整参数由宿主弹窗展示）。
  String _summaryOf(String tool, Map<String, String> args) {
    if (args.isEmpty) return '模型请求执行 `$tool`。';
    final preview = args.entries
        .take(3)
        .map((e) => '${e.key}=${_clip(e.value, 120)}')
        .join('；');
    final more = args.length > 3 ? ' 等 ${args.length} 项参数' : '';
    return '模型请求执行 `$tool`（$preview$more）。';
  }

  /// 将字符串截断至指定最大长度，超出部分以省略号替代。
  String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';

  /// 一句话风险说明（INTERFACE.md N1 的 risk 字段；弹窗直接展示）。
  ///
  /// ## 为什么 git 要单独分组（2026-10-27，Step 2）
  ///
  /// git 的风险分布极不均匀：
  /// · `git_commit` 只是往本仓库写对象（可 reset 回来）；
  /// · `git_push` 是**把手机上的代码推到公网**，一次误推可能泄露密钥；
  /// · `git_checkout` 会**覆盖用户的文件**。
  ///
  /// 三者的危险程度差一个数量级，弹窗上必须让人一眼看出来是哪种。
  String _riskOf(String tool) {
    if (_shell.contains(tool)) {
      // 2026-10-29 事实句修正（Lead 反馈，与 system_prompt 的「两个执行面」对齐）：
      // 旧文案「在工作区里执行任意 shell 命令 —— 可能碰到工作区外的文件」是
      // **用户可见的错误事实**：agent 的命令默认在**沙箱**里跑（需要动 Android
      // 本身时才落手机 shell），沙箱与用户工作区是两套文件系统。
      return '在沙箱中执行任意 shell 命令 —— 沙箱与用户工作区是两套文件系统，'
          '命令读写的是沙箱内文件（需要动 Android 本身的命令会落到手机 shell）；'
          'kill/force-stop 类已被硬禁令拦截。';
    }
    if (_destructive.contains(tool)) {
      return '删除/移动/复制操作，不可逆或难逆 —— 删错数据找不回来。';
    }
    if (_deviceUi.contains(tool)) {
      return '操作你手机的真实界面（点击/输入/滑动）—— 可能触发真实副作用（下单、发消息、付款）。';
    }
    if (_apk.contains(tool)) {
      return '构建/签名/安装 APK —— 写入沙箱外 staging、安装直接动设备。';
    }
    // ---- git（Step 2）----
    if (tool == 'git_push') {
      return '★ 把本地提交**推送到远程仓库** —— 代码会离开这台设备。'
          '推到公开仓库等于对外发布，推之前确认里面没有密钥。';
    }
    if (tool == 'git_clone') {
      return '从远程仓库克隆到本地 —— 会写入大量文件，占用存储。';
    }
    if (tool == 'git_pull' || tool == 'git_fetch') {
      return '从远程拉取更新 —— `pull` 会覆盖本地文件（只做快进，不自动合并）。';
    }
    if (tool == 'git_checkout') {
      return '切换分支 —— 会**覆盖工作区文件**。有未提交改动时会被拒绝。';
    }
    if (tool == 'git_commit' || tool == 'git_stage' || tool == 'git_unstage') {
      return '修改本地 git 仓库状态（暂存区 / 提交历史）—— 不碰工作区文件。';
    }
    if (tool == 'git_init') {
      return '在工作区里初始化一个 git 仓库（创建 `.git/` 目录）。';
    }
    return '会修改工作区内的文件（写/编辑/建目录）。';
  }

  /// 操作对象是否在工作区内（INTERFACE.md N1 的 workspaceInside 字段）。
  ///
  /// · 文件工具：路径按契约就是工作区相对路径 ⇒ 恒 true；
  /// · shell：静态判不了命令会碰哪里 ⇒ false（保守，让用户看到命令原文再批）；
  /// · APK：staging 在工作区外 ⇒ false；
  /// · git：`.git/` 在工作区内、`clone` 目标也在工作区内 ⇒ true；
  ///   **但推送是外发** ⇒ false（保守）。
  bool _workspaceInside(String tool) {
    if (tool == 'git_push') return false; // 外发代码，不在"工作区内"语义
    if (tool.startsWith('git_')) return true;
    return _workspaceMutating.contains(tool) || _destructive.contains(tool);
  }
}

/// 宽松 JSON 解析 —— 占位（实际用 dart:convert 的 jsonDecode）。
///
/// 保留这个函数名是为了明确：**解析失败不要抛给模型**，
/// 工具参数解析问题应该由 `dart_agent_core` 的 Tool 层统一处理。
Map<String, dynamic>? jsonDecodeLoose(String raw) => null;

// ============================================================================
// 对 UI 播报的事件（sealed，switch 是穷尽的）
// ============================================================================

sealed class HeraclesEvent {
  const HeraclesEvent();
}

/// **一次 run 被停下**（V0.4，2026-11-02）—— 长任务续跑的"收尾+可续"信号。
///
/// ## 与 [HeraclesFailed] / [HeraclesFinished] 的区别
///
/// - `Finished` = 任务真的做完了（正常收尾）；
/// - `Failed` = 出错了（模型/工具/框架错误）；
/// - **`RunStopped` = 任务没做完，但**不是因为错误**，而是被策略停下**
///   （轮数/token 预算/无进展/超时/被系统杀/用户取消），并且**可能可以继续**。
///
/// UI 拿到它应该显示"任务被中断：<人话原因>"+ 继续按钮（`canContinue` 决定可用），
/// 而不是画成"完成"或"失败"。字段口径见 `docs/INTERFACE.md` §N14.1。
final class HeraclesRunStopped extends HeraclesEvent {
  const HeraclesRunStopped({
    required this.reason,
    required this.round,
    required this.maxRounds,
    required this.tokensSpent,
    required this.tokensLimit,
    this.nextEstimate,
    required this.canContinue,
    this.changedFiles = const <String>[],
    this.errorSummary,
    this.resumedFromRound,
  });

  /// 停止原因（8 值，见 [RunStopReason]）。
  final RunStopReason reason;

  /// 停在第几轮（从 1 计）。
  final int round;

  /// 当前策略的轮数上限。
  final int maxRounds;

  /// 本次 run 已花 token（与用量同一口径）。
  final int tokensSpent;

  /// token 上限。
  final int tokensLimit;

  /// 再跑一轮的估算 token；**无依据则 null（不编数）**。
  final int? nextEstimate;

  /// 是否可以继续（`false` 时 UI 禁用"继续"）。
  final bool canContinue;

  /// 本次 run 改动过的文件（相对路径，去重；取不到 = 空列表）。
  final List<String> changedFiles;

  /// 人话错误摘要（**不得是堆栈/内部 id**）。
  final String? errorSummary;

  /// 本次是从第几轮 checkpoint 恢复的（非恢复 = null）。
  final int? resumedFromRound;
}

/// **run 停止原因**（V0.4）：8 值枚举（只增）。
///
/// 为什么不用字符串：UI/测试/统计都要按它分支，字符串会拼错且无法穷尽 switch。
/// wire 名 = 枚举名（`max_rounds` 等下划线形式），见 [wireName]。
enum RunStopReason {
  /// 轮数到上限。
  maxRounds,

  /// token 到上限。
  tokenBudget,

  /// 连续 2 轮无进展（模型在打转）。
  noProgress,

  /// 模型侧超时（provider 超时）。
  providerTimeout,

  /// 网络不可恢复（重试耗尽）。
  network,

  /// 进程被杀（恢复后发现上次未收尾）。
  processKilled,

  /// 上下文压缩失败且无法继续。
  contextCompressFailed,

  /// 用户主动取消。
  userCancel;

  /// wire 名（`max_rounds` / `token_budget` / `no_progress` / `provider_timeout` /
  /// `network` / `process_killed` / `context_compress_failed` / `user_cancel`）。
  String get wireName => switch (this) {
        RunStopReason.maxRounds => 'max_rounds',
        RunStopReason.tokenBudget => 'token_budget',
        RunStopReason.noProgress => 'no_progress',
        RunStopReason.providerTimeout => 'provider_timeout',
        RunStopReason.network => 'network',
        RunStopReason.processKilled => 'process_killed',
        RunStopReason.contextCompressFailed => 'context_compress_failed',
        RunStopReason.userCancel => 'user_cancel',
      };

  /// 从 wire 名解析（不认识 ⇒ null，不猜）。
  static RunStopReason? tryParse(String? raw) {
    for (final r in RunStopReason.values) {
      if (r.wireName == raw) return r;
    }
    return null;
  }
}

/// **失败收尾的分类结果**（V0.4，纯数据 —— 便于单测）。
class FailureStopClassification {
  const FailureStopClassification(
      {required this.reason, required this.canContinue});

  /// null = 普通失败（不归为"可继续的停止"，仍走 `failed` 事件）。
  final RunStopReason? reason;
  final bool canContinue;
}

/// **把底层异常文本翻成人话，而且不许把超时说成"网络不好"**（2026-11-04）。
///
/// ## 为什么必须做这一层（真机事故）
///
/// 真机 2026-11-04 09:29：用户在网络完全正常的情况下看到
/// **「网络连接失败：请检查网络后重试。」**。真相是 Dio 的 `receiveTimeout`
/// 到点（原始文本 `The request connection took longer than 0:05:00…`）——
/// 里面带 `connection` 这个词，而 UI 的关键词表把 `connection` 一律当网络故障。
/// 于是用户被指向一个**根本不存在的问题**。
///
/// 所以这里在**后端**就把错误种类认清楚并写成中文：
///
/// | 原始特征 | 翻成 | 为什么 |
/// |---|---|---|
/// | `took longer than 0:05:00` / `timeout` | **超时**（带时限） | 它是本地等了太久，不是断网 |
/// | `closed before full header` / `reset` / `broken pipe` | 对端**提前中断** | 对端拒绝/代理截断，改网络没用 |
/// | `failed host lookup` | **DNS 解析失败** | 这个才是网络问题 |
/// | `certificate` / `handshake` | **TLS/证书** | 自签或中间人代理 |
/// | `HTTP 4xx/5xx` | **服务端状态码** | 有码就先把码给出来 |
///
/// ⚠️ 纪律：**不吞原始信息**（兜底分支原样给出，截断到 200 字），
/// 但也不把英文原串塞进"已归类"的分支里 —— 那会让 UI 的关键词表再次误判。
/// 这条 `loopDetection` 异常是不是「轮次用尽」（而不是真的死循环）？
///
/// 框架把两种完全不同的终止都塞进 `AgentExceptionCode.loopDetection`：
/// · `Maximum turns reached (40)` —— 轮次用尽（任务太大 / 每轮固定开销太高）；
/// · `Tool call loop detected…` —— 真的在重复同一个调用。
/// 话术必须分开：真机 2026-11-05 用户看到「检测到循环：完全相同的调用连续重复」，
/// 而实际是轮次用尽 —— 完全误导（他没在循环，只是任务太大）。
/// **`loopDetection` 两种终止的人话**（纯函数，可测）。
///
/// 拆出来是为了能单测：话术必须区分"轮次用尽"和"真的死循环"。
String describeLoopFailure(String message) {
  if (_isTurnsExhausted(message)) {
    return '轮次用尽：这一轮跑满了设定的最大轮次（原始信息：'
        '${_clipForFailure(message, 80)}）。'
        '常见原因是任务太大、或每轮固定开销（系统提示 + 工具定义）吃掉了额度 —— '
        '可以：把任务拆成更小的步骤、在设置里提高「最大轮次」，或换更省 token 的做法。';
  }
  return '检测到循环：模型把**完全相同的调用**连续重复了多次'
      '（${_clipForFailure(message, 120)}）。'
      '任务已停止以避免空转；如果任务还没做完，请把需求拆成更小的步骤再试。'
      '注意：在同一个文件上连续做**不同**的编辑属于正常推进，不会触发这条。';
}
/// focus 条款：空串（行为与旧版一致）或一段明确的「本次重点」说明。
///
/// 只加进**系统提示**，不改写会话正文 —— 摘要围绕重点取舍细节，
/// 但「目标 / 用户约束 / 涉及文件 / 未决问题」仍然必须保留。
String _focusClause(String? focus) {
  final t = (focus ?? '').trim();
  if (t.isEmpty) return '';
  return '\n\n## 本次压缩的重点（用户指定）\n$t\n'
      '围绕这个重点取舍细节，但**目标、用户约束、涉及文件、未决问题**仍然必须保留。';
}

/// 判断 `loopDetection` 异常消息是否属于最大轮次耗尽。
bool _isTurnsExhausted(String message) {
  final m = message.toLowerCase();
  return m.contains('maximum turns') || message.contains('轮次');
}

/// 将底层错误或网络异常原始消息分类翻译为用户可读的中文失败说明。
String describeFailureMessage(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return '后端没有给出失败原因（空消息）';
  final lower = s.toLowerCase();

  // ---- 0) 余额不足（402）—— 必须说人话并给出充值入口、且**绝不重试** ----
  //
  // 真机 2026-11-05：上游回 402 `INSUFFICIENT_BALANCE`（"账户余额不足"），
  // 我们把原始 JSON 糊在界面上，用户完全不知道"这是没充钱"；更糟的是客户端
  // 还把它当普通网络错误重试 3 次 ⇒ 发出去了却什么都不发生。
  // 这类错误在 client 层已被拦住不再重试，文案在这里指向充值地址。
  if (lower.contains('insufficient_balance') ||
      lower.contains('insufficient balance') ||
      lower.contains('payment required') ||
      s.contains('余额不足')) {
    final url = RegExp(r'https?://[^"\s)]+').firstMatch(s)?.group(0);
    return '账户余额不足：模型服务拒绝了这次请求（HTTP 402）。'
        '${url == null ? '' : '充值地址：$url ；'}'
        // ⚠️ 文案里刻意**不出现「网络」二字**：前端 humanize 会据此把原因改写成
        //    「网络连接失败」（真踩过：402 被说成没网）。
        '充值后重发即可 —— 与断网无关，充值到账后重发这条消息就行。';
  }

  // ---- 1) 超时（最常见：推理模型在大上下文上想太久）----
  if (lower.contains('longer than') ||
      lower.contains('timeout') ||
      lower.contains('timed out') ||
      lower.contains('timedout') ||
      s.contains('超时')) {
    final m = RegExp(r'longer than (\d+:\d+:\d+(?:\.\d+)?)').firstMatch(lower);
    final limit = m == null ? '请求时限' : '${m.group(1)} 上限';
    return '模型响应超时：$limit 内没有收到任何数据（本地已按配置自动重试）。'
        '常见原因是上下文太大、模型思考太久，或中转站排队；'
        '可精简上下文或把任务拆小后重试。';
  }

  // ---- 2) 对端提前中断（不是"你没网"，而是这次请求被对面掐了）----
  if (lower.contains('closed before full header') ||
      lower.contains('connection closed') ||
      lower.contains('connection reset') ||
      lower.contains('broken pipe') ||
      lower.contains('stream was reset') ||
      lower.contains('unexpected end of stream') ||
      lower.contains('premature')) {
    return '连接被对端提前中断：服务端或代理在这次请求返回完整响应前就关闭了连接'
        '（常见于请求体过大、被网关拦截或长连接被中间设备剪断）。'
        '可减少一次塞入的上下文后重试。';
  }

  // ---- 3) DNS：这才是真正的网络问题 ----
  if (lower.contains('failed host lookup') ||
      lower.contains('no address associated') ||
      lower.contains('nodename nor servname') ||
      lower.contains('name or service not known') ||
      lower.contains('dns')) {
    return '网络域名解析失败（DNS）：请检查网络、代理或 Base URL 是否拼写正确。';
  }

  // ---- 4) TLS / 证书 ----
  if (lower.contains('certificate') ||
      lower.contains('handshake') ||
      lower.contains('tls') ||
      lower.contains('ssl')) {
    return 'TLS 握手/证书校验失败：常见于自签证书、企业代理或系统时间不正确。';
  }

  // ---- 5) HTTP 状态码（有码就先给码）----
  //
  // ★ 2026-12-01（用户）：报错要**全部输出**，只有**超过 10 行**才截断。
  //   以前这里按 160 字符截 ⇒ 真机上是 `"type":"ne…` 这样的半截 JSON。
  final codeMatch = RegExp(r'\b(4\d{2}|5\d{2})\b').firstMatch(s);
  if (codeMatch != null && lower.contains('openai')) {
    return '模型服务返回 HTTP ${codeMatch.group(1)}：'
        '${_clipForFailureLines(s)}';
  }

  // ---- 6) 兜底：按 10 行封顶，绝不编造 ----
  return _clipForFailureLines(s);

}

/// **失败原文按行封顶**（用户定的口径：超过 10 行才截断）。
///
/// 与 [_clipForFailure] 的区别：
/// · 不再按字符截（那是 `"type":"ne…` 半截 JSON 的来源）；
/// · **保留换行**（多行报文原样可读）；
/// · 10 行以内原样返回，超出保留前 10 行并标注总行数。
String _clipForFailureLines(String s, {int maxLines = 10}) {
  final text = s.trimRight();
  if (text.isEmpty) return text;
  final lines = text.split('\n');
  if (lines.length <= maxLines) return text;
  return '${lines.take(maxLines).join('\n')}\n'
      '…（共 ${lines.length} 行，已截断）';
}
/// 失败文案里的原文截断（不引入省略号歧义：有截断才加 `…`）。
String _clipForFailure(String s, int max) {
  final one = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length <= max ? one : '${one.substring(0, max)}…';
}

/// **把一次失败收尾归类成 `RunStopReason`**（V0.4 纯函数）。
///
/// ## 为什么要"重试耗尽"这个判据
///
/// 框架的 `AgentExceptionCode` 只有 5 个（unknown/loopDetection/resumeFailed/
/// stopByController/cancelled）—— **没有 timeout / network**。所以超时与网络
/// 只能靠"**框架确实重试过、且最终仍失败**"来认定，否则 `provider_timeout` /
/// `network` 这两个 reason 永远不会有来源（等于死枚举）。
///
/// 优先级：取消 > 工具预算 > **重试耗尽(超时/网络)** > 文本匹配(轮次/超时/网络) > 普通失败。
FailureStopClassification classifyFailureStop({
  required String reason,
  required bool cancelled,
  required bool budgetReached,
  required int retryCount,
  String? lastRetryReason,
  required bool policyOff,
}) {
  final canContinueWhenOn = !policyOff;
  if (cancelled) {
    return const FailureStopClassification(
      reason: RunStopReason.userCancel,
      canContinue: false,
    );
  }
  if (budgetReached) {
    // 工具调用预算：wire 复用 token_budget（契约 8 值），摘要写清是工具预算。
    return const FailureStopClassification(
      reason: RunStopReason.tokenBudget,
      canContinue: false,
    );
  }
  final retriesExhausted = retryCount >= ContractRunContinue.maxNetworkRetries;
  final retryText = lastRetryReason ?? '';
  if (retriesExhausted &&
      (retryText.contains('timeout') ||
          retryText.contains('Timeout') ||
          retryText.contains('超时'))) {
    return FailureStopClassification(
      reason: RunStopReason.providerTimeout,
      canContinue: canContinueWhenOn,
    );
  }
  if (retriesExhausted &&
      (retryText.contains('network') ||
          retryText.contains('Network') ||
          retryText.contains('connection') ||
          retryText.contains('连接'))) {
    return FailureStopClassification(
      reason: RunStopReason.network,
      canContinue: canContinueWhenOn,
    );
  }
  if (reason.contains('Maximum turns') || reason.contains('最大轮次')) {
    return FailureStopClassification(
      reason: RunStopReason.maxRounds,
      canContinue: canContinueWhenOn,
    );
  }
  if (reason.contains('timeout') || reason.contains('超时')) {
    return FailureStopClassification(
      reason: RunStopReason.providerTimeout,
      canContinue: canContinueWhenOn,
    );
  }
  if (reason.contains('network') ||
      reason.contains('Network') ||
      reason.contains('连接')) {
    return FailureStopClassification(
      reason: RunStopReason.network,
      canContinue: canContinueWhenOn,
    );
  }
  // 普通错误 ⇒ 不归为"可继续的停止"（仍走 failed）。
  return const FailureStopClassification(reason: null, canContinue: false);
}
/// **正文增量** —— 最终回答只认它。
final class HeraclesTextDelta extends HeraclesEvent {
  const HeraclesTextDelta(this.delta);
  final String delta;
}

/// **思考增量**（2026-10-22 新增）—— 与正文**严格分离**。
///
/// UI 把它渲染成一行可折叠的「思考」（与工具调用同一形状），
/// **绝不**混进最终回答。历史事故的根因是混在一起，不是"有思考"。
final class HeraclesThoughtDelta extends HeraclesEvent {
  const HeraclesThoughtDelta(this.delta);
  final String delta;
}

final class HeraclesRetrying extends HeraclesEvent {
  const HeraclesRetrying(this.reason);
  final String reason;
}

final class HeraclesToolRequested extends HeraclesEvent {
  const HeraclesToolRequested({
    required this.toolName,
    required this.arguments,
    this.id = '',
    this.surface,
    this.command,
  });
  final String toolName;
  final Map<String, dynamic> arguments;

  /// 这条命令会在哪个执行面跑：`'sandbox'` / `'device'`（2026-10-29）。
  ///
  /// UI 据此在卡片标题上写「在沙箱 / 在手机执行了命令」。
  /// `null` = 该工具不涉及执行面（读文件、git、web 等）。
  ///
  /// ⚠️ 这是**预判**：与真正执行时用同一张规则表（`decideSurface`）。
  /// 若执行时状态已变，以 `HeraclesToolFinished.metadata` 里的 `surface` 为准。
  final String? surface;

  /// 命令全文（**不截断**）—— 前端要完整显示，这里不做任何裁剪。
  final String? command;

  /// **框架的调用 id**（2026-10-24 新增）。
  ///
  /// 宿主落盘"tool_call 行"时带上它，历史回填才能把
  /// `ModelMessage(functionCalls)` 与 `FunctionExecutionResultMessage`
  /// **配对**重建 —— 没有它，工具历史永远回不了上下文（取舍①的根因）。
  /// 空串 = 该 provider 没给 id（此时宿主跳过落盘，回填退回旧行为）。
  final String id;
}

final class HeraclesToolFinished extends HeraclesEvent {
  const HeraclesToolFinished({
    required this.toolName,
    required this.isError,
    required this.output,
    required this.durationMs,
    this.metadata,
    this.id = '',
  });
  final String toolName;
  final bool isError;
  final String output;
  final int durationMs;
  final Map<String, dynamic>? metadata;

  /// **框架的调用 id**（2026-10-24 新增）—— 与 [HeraclesToolRequested.id]
  /// 配对，宿主据此把"结果行"落盘成可回填的形状（见 `session_history.dart`
  /// 取舍①）。空串 = provider 没给 id（旧行为）。
  final String id;
}

final class HeraclesPlanUpdated extends HeraclesEvent {
  const HeraclesPlanUpdated({required this.steps});
  final List<HeraclesPlanStep> steps;
}

/// **计划已收尾**（B8 P0，2026-10-30）—— 只在**本轮有过计划**时发。
///
/// ## 为什么需要独立事件（而不是塞进 finished/failed）
///
/// 用户重开会话时，历史里只有一串 `role:"plan"` 行（计划演化），不知道
/// "这份计划最后是达成还是被打断"。旧实现的结果是：中断的计划在灵动岛/
/// 计划卡上看起来像"还在进行中"，或者被误画成全绿勾。
///
/// ## 口径
///
/// · [reachedGoal] = `true`：run 正常结束 **且** 计划里每一步都
///   `done`/`cancelled`（取消的步骤算"有结论"）；此时 [reason] 为 `null`；
/// · [reachedGoal] = `false`：失败 / 用户取消 / 超时 / 预算或门禁熔断；
///   [reason] 是**人话**（"用户停止" / "运行失败：…" / "任务被中断：…"），
///   **不得**放堆栈或内部 id；
/// · 本轮从未出现计划 ⇒ **不发**这个事件（宿主据此区分"无计划"与"计划收尾"）。
///
/// ## 顺序
///
/// 与 run 终态（[HeraclesFinished]/[HeraclesFailed]）**同批、先于它们**发出，
/// 保证宿主先把计划封口、再发最终回答/失败原因（`local_agent` 有顺序测试）。
final class HeraclesPlanClosed extends HeraclesEvent {
  const HeraclesPlanClosed({required this.reachedGoal, this.reason});

  /// `true` = 计划达成；`false` = 中断（失败/取消/超时/熔断）。
  final bool reachedGoal;

  /// 未达成时的人话原因（达成时为 `null`）。
  final String? reason;
}

class HeraclesPlanStep {
  const HeraclesPlanStep(this.text, this.status);
  final String text;
  final HeraclesPlanStatus status;
}

enum HeraclesPlanStatus { pending, active, done, cancelled }

/// **上下文已压缩**（2026-10-23 新增）—— 让用户看得见"压缩真的发生了"。
///
/// ## 为什么必须播这个事件
///
/// 压缩是**有损**的：老消息被摘要成一段 XML 快照，细节丢了。在这之前，
/// 用户完全看不到它发生过 —— 表现只有两种，都很糟：
///
/// - 模型"突然忘了前面说过的事"（他以为模型变笨了）；
/// - 或者什么都没察觉，直到某天发现上下文被悄悄改写过。
///
/// 「上下文到 80% 自动压缩，然后继续任务」这个行为本身就是**要给用户看的**：
/// 他会看到"哦，它压缩了，所以刚才那段细节它可能不记得了"，而不是困惑。
///
/// ## 字段口径
///
/// - `beforeMessages` / `afterMessages`：**消息条数**。压缩后一般会**变小**，
///   但注意框架会往保留段头部**插入**一条摘要消息 + 一条确认（共 2 条），
///   所以条数不是"删掉多少"，而是**前后各自的真实值**。
/// - `beforeTokens` / `afterTokens`：按本压缩器的估算规则算出的 token 数
///   （**估算，不是 provider 上报值** —— 此刻还没有发请求）。
///   UI 上要说明这是估算，别让用户拿它跟顶栏的"命中率"比。
///
/// ⚠️ `afterTokens` **可能比 `beforeTokens` 大**（极少见但可能）：摘要文本
/// 本身也占 token，若被压掉的老消息很短、而摘要写得长，就会反弹。
/// 这不是 bug，如实报即可 —— 别在 UI 层假设"一定变少"。 
final class HeraclesContextCompressed extends HeraclesEvent {
  const HeraclesContextCompressed({
    required this.beforeMessages,
    required this.afterMessages,
    required this.beforeTokens,
    required this.afterTokens,
  });

  final int beforeMessages;
  final int afterMessages;
  final int beforeTokens;
  final int afterTokens;
}

/// **逐轮用量**（2026-10-22 补）—— provider 每完成一次真实请求上报一帧。
///
/// 这是"缓存命中率/上下文占用/本次用量"三个面板的**唯一数据源**。
/// 迁移时旧 Kotlin `TurnRecord` 的逐轮记账没有对应物，导致这些面板全部空转
/// （顶栏 `— 0%`、侧栏"不可用"）—— 不是 UI 坏了，是**没有数据**。
final class HeraclesTurnUsage extends HeraclesEvent {
  const HeraclesTurnUsage({
    required this.promptTokens,
    required this.outputTokens,
    this.cachedTokens,
  });

  final int promptTokens;
  final int outputTokens;

  /// `null` = provider **未上报**缓存字段 —— UI 显示"不可用"，不得当 0。
  final int? cachedTokens;
}

/// **模型降级发生**（D3，2026-10-25）—— 主模型失败后切到备用模型。
final class HeraclesFallback extends HeraclesEvent {
  const HeraclesFallback({required this.from, required this.to, required this.reason});
  final String from;
  final String to;
  final String reason;
}

/// **预算预警**（2026-10-24，E5）—— 工具调用预算用到 75% / 90% 时各播一次。
///
/// 为什么必须有：硬熔断是**止损**，不是**提醒**——用户在 200 次烧完之前
/// 对"快没了"一无所知。预警让"拆小任务 / 点停止"成为可做的决定。
final class HeraclesBudgetWarning extends HeraclesEvent {
  const HeraclesBudgetWarning({required this.used, required this.limit});
  final int used;
  final int limit;
}

final class HeraclesFinished extends HeraclesEvent {
  const HeraclesFinished({
    required this.finalText,
    required this.turns,
    required this.totalToolCalls,
    required this.wallClockMs,
  });
  final String finalText;
  final int turns;
  final int totalToolCalls;

  /// **真实墙钟**（含工具执行、审批等待），不是"模型往返累计"。
  final int wallClockMs;
}

final class HeraclesFailed extends HeraclesEvent {
  const HeraclesFailed(this.reason);
  final String reason;
}

/// 多智能体子代理启动事件（供 UI 展示实时子代理协作进度卡）。
final class HeraclesSubAgentStarted extends HeraclesEvent {
  const HeraclesSubAgentStarted({
    required this.subagentId,
    required this.role,
    required this.title,
    required this.model,
  });

  final String subagentId;
  final String role;
  final String title;
  final String model;
}

/// 多智能体子代理实时进展事件（工具调用开始/完成/思考/正文/交付，供 UI 展示子代理工作流）。
final class HeraclesSubAgentProgress extends HeraclesEvent {
  const HeraclesSubAgentProgress({
    required this.subagentId,
    required this.role,
    required this.title,
    required this.status,
    required this.tool,
    required this.detail,
    required this.toolCalls,
    this.arguments,
    this.result,
  });

  final String subagentId;
  final String role;
  final String title;

  /// `'tool_start'` / `'tool_done'` / `'tool_error'` / `'thought_delta'` / `'text_delta'` / `'handoff'` / `'user_message'`
  final String status;
  final String tool;
  final String detail;
  final int toolCalls;
  final Map<String, String>? arguments;
  final String? result;
}

/// 多智能体子代理结束事件。
final class HeraclesSubAgentFinished extends HeraclesEvent {
  const HeraclesSubAgentFinished({
    required this.subagentId,
    required this.role,
    required this.title,
    required this.model,
    required this.ok,
    required this.summary,
    required this.elapsedMs,
    required this.toolCalls,
  });

  final String subagentId;
  final String role;
  final String title;
  final String model;
  final bool ok;
  final String summary;
  final int elapsedMs;
  final int toolCalls;
}

/// `view_image` 视觉注入钩子：把工具加载的图像以 `UserMessage(ImagePart)` 注入后续上下文。
class _ViewImageInjectionHook extends AgentHook {
  _ViewImageInjectionHook(this._queue);

  final List<PendingViewedImage> _queue;

  /// 图像查看或渲染工具成功后，将暂存图像作为多模态用户消息注入上下文。
  @override
  ToolResultHookResult afterToolCall(ToolResultHookContext context) {
    final name = context.result.name;
    if ((name != 'view_image' &&
            name != 'render_html_to_image' &&
            name != 'generate_image') ||
        context.result.isError ||
        _queue.isEmpty) {
      return ToolResultHookResult.proceed(result: context.result);
    }
    final item = _queue.removeAt(0);
    return ToolResultHookResult.proceed(
      result: context.result,
      injectedMessages: [
        UserMessage([
          TextPart('[$name] 以下是工作区图像 `${item.path}` 的画面内容，请结合画面细节进行检查：'),
          ImagePart(item.image.base64Data, item.image.mimeType),
        ]),
      ],
    );
  }
}
