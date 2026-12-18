# Heracles 前端 ↔ 后端接口约定

> 版本 v1 · 2026-10-24 · 前端（`app/`）提出，后端（`backend/` + Kotlin 薄层）实现
> **后端回复（2026-10-24，kernel-refactor 分支）已逐条附在各条目末尾 —— 状态标记：✅ 已实现（含验收证据）／🔺 已实现但形状有偏差（见回复）／⬜ 未做（带计划）**

---

## 1. 通道总览

| 通道 | 方向 | 说明 |
|---|---|---|
| `AgentBridge.events`（`Stream<AgentEvent>`） | 后端 → 前端 | 运行事件流：轮次、流式增量、工具、计划、提问、缓存统计 |
| `AgentBridge.run / cancelRun / interruptRun` | 前端 → 后端 | 发起/取消/插队一次运行 |
| `AgentBridge.replyAsk / replyApproval` | 前端 → 后端 | 回答提问、答复审批（运行挂起等待） |
| `SessionStore`（会话与用量落盘） | 双向 | 会话列表、消息、每会话用量聚合 |
| Kotlin 薄层（MethodChannel） | 前端 → 设备 | Shizuku、无障碍、悬浮窗、文件授权等设备能力 |

## 2. 已有接口（前端已在用，后端保持兼容，不得改形状）

- `run(...)` → `AgentRunResult{stopReason, finalText, turns, taskWallMs, steadyHitRate}`
- `cancelRun()`、`interruptRun(text)`（插队）
- `replyAsk(Map<String, List<String>>)`、`replyApproval(String decision)`
- `alwaysAllowedTools()` / `clearAlwaysAllowed()` —— 「始终允许」名单（按工具名）
- `fetchModels(...)` / `fetchCapabilitiesOnly(...)` → 模型列表与 `ModelCapabilities`
- `listWorkspaces / listSessions / loadMessages / createSession / renameSession / deleteSession / toggleStar / toggleArchive`
- `contextLimitTokens({isCloud})`、`lastFrozenTokens()`
- `shizukuGrant() / shizukuForceRequest()`
- `AgentEvent` 字段（判别字段 `type`）：`turn_started / model_output / tool_started / tool_finished / blocked / finished / failed / step_started / reasoning_delta / step_delta / step_ended`，以及计划字段 `planSteps / doneCount / activeIndex / reachedGoal / planClosedReason`、提问字段 `questions`、缓存字段 `cache`（`EventCacheStats`）、压缩字段 `beforeTokens / afterTokens`、变更文件 `changeFiles`。

## 3. 设置项如何传给后端（映射表）

| 前端设置（`AppSettings`） | 传给后端的方式 | 备注 |
|---|---|---|
| `PermissionMode`（manual / workspace / full） | 每次 `run` 必须带入并**真实生效**（见 N1） | ~~现状：未映射进后端~~ **✅ 后端回复：已映射**（2026-10-24，`local_agent.dart` 显式传入 `RunOptions.approvalMode`，三档真实生效） |
| `ConfirmMode`（ask / task / always，**2026-11-25 新增**） | 宿主 gate 实现可选接口 `ApprovalWaiver`，后端 `_ApprovalHook` 读 `approvalsWaived`：`true` ⇒ 不请求审批直接放行 | **只决定"要不要问"，不改变能做什么**。`ask`=默认逐次问；`task`=本轮点「本轮允许」后整轮不问；`always`=从不问。**硬红线（凭据/支付/系统权限）不参与豁免**。对齐 dsh-go 的 `SafetyGate.ConfirmMode` |
| `ReasoningLevel`（auto / off / low / high / max） | wire 名 = 枚举名小写，**必须与 Kotlin 侧逐字符一致** | **✅ 后端回复：已接线**（`BackendConfig.reasoningEffort` → 框架 `ModelConfig.extra` → OpenAI 轨 `reasoning_effort`；⚠️ Anthropic/Responses 轨的 client 不读 extra，暂不生效 —— 如实记录） |
| 最大轮次 | 后端常量 `ContractAgent.maxTurns = 40` 为上限来源 | ✅ 一致（`kMaxTurnsOptions` 上限 80 是用户可选档；超出契约值的校验在后端 `RunOptions` 层，超限按契约值截断不报错） |
| `BusySendBehavior`（queue / interrupt） | 纯前端行为：排队 = 前端队列；插队 = 调 `interruptRun` | ✅ **2026-10-30 起 `interruptRun` 真实生效**：在途 run ⇒ 文本入**轮间插话队列**并在 `onTurnCompletion` 时以 `continueWith([UserMessage])` 注入下一轮（**不打断在途模型流/工具**；accepted 语义返回 true）+ 发 `interrupted` 事件（文本走 `text` 字段，UI 渲染为用户消息）；无在途 run ⇒ false（调用方走正常发送）。run 收尾清空队列，未消费项按实现说明处理（不得静默丢）。框架旧限制（"恒 false"）已过时 |
| `StepDetail`（精简 / 标准 / 详细 / 完全展开） | **纯前端渲染密度**，后端无感知 | ✅ 四档以枚举为准 |
| 界面语言 / 外观 / 字号 | 纯前端 | — |
| **流式输出** | **无开关**（产品决策 2026-10-24） | ✅ 后端保持 `step_delta / reasoning_delta` 增量事件 |

## 4. 新界面需要后端补的接口（逐条实现，带验收）

### N1 审批门禁真接线 —— ✅ 已实现（同日按本条形状对齐）

~~现状（审计 H1）：~~ 审计后已于 2026-10-24 接线，并按本条要求升级为契约形状：

- ✅ 框架 `beforeToolCall` 钩子（`_ApprovalHook`）拦截，`run` **挂起**等待答复（`AskGate.requestApproval` 内部 await completer）；
- ✅ 事件 **`approval_required`**（`AgentEvent.kApprovalRequired`），载荷 `callId`（=框架调用 id）/ `tool` / `args`（完整不截断）/ `reason`（=risk 一句话风险说明，另有 `message`=详细说明）/ `workspaceInside`（文件工具 true；shell/APK false —— 静态判不了或在工作区外）；
- ✅ 答复 **`replyApproval({callId, decision})`**，`decision ∈ {deny, once, always}`；`always` 写入 `alwaysAllowedTools`（SharedPreferences，跨启动）+ 本会话免问；callId 不匹配的迟到答复如实返回 false；
- ⚠️ **一处有意偏差**：`workspace` 档的判定不完全按 `workspaceInside` —— **破坏性三件套（delete/move/copy）与 shell/APK 无论 workspaceInside 都拦**（rm 在工作区内也是不可逆操作，删错找不回来）；工作区内放行的只有写/编辑/建目录。前端弹窗按收到的 `approval_required` 渲染即可，无需自行判定。如接受此偏差，本文档 N1 判定行请改；
- ✅ fail-closed：超时（**已采纳 5 分钟**，见 §7.1）或断开 → deny + 发 `blocked` 事件；
- 验收：`backend/test/approval_hook_test.dart`（8 条，含"拒绝后工具不执行、模型收到拒绝结果继续"）+ `app/test/ask_gate_approval_test.dart`（11 条，含 callId 配对/超时 deny+blocked 由实现保证）。

### N2 上下文分项统计 —— ✅ 已实现

- 新事件 **`context_updated`**（`AgentEvent.kContextUpdated`），每轮随 `HeraclesTurnUsage` 发一帧：`breakdown`（key→估算 token）+ `limit` + `limitSource`；
- **后端回复 §7.2：由 compressor 的估算器拆分**（`WindowRatioCompressor.estimateText/estimateMessageTokens` 静态入口，与压缩决策同一套 CJK 系数 —— 口径稳定，同一会话内方法不跳变）；
- 固定 7 键全部给出：`system / toolDefs / toolResults / reasoning / assistant / user / summary`。⚠️ **如实告知**：`reasoning` 与 `summary` 恒为 0（thought 不回放、压缩快照在历史里结构上不可辨识）—— 0 也是"该类存在但当前为空"的如实表达；若前端环图需要非零，得先改框架把两类消息打标记（另行评估）；
- 证据：`backend/test/window_ratio_compressor_test.dart`（7 键齐全 + Σ 对得上总账）；旧的三块侧栏图例已聚合到新键（`usage_sidebar.dart`）。

### N3 缓存命中统计口径 —— ✅ 本就一致

- 命中率 = `cachedTokens / reportedPromptTokens`（分母只含已上报轮次）✅；未上报轮 `cachedTokens == null`（UI 显示"未上报"，不当 0）✅；`steadyHitRate` = 跳过首轮冷启动的轮次平均 ✅。无需改动。

### N4 计划状态 —— ✅ 已实现（同日按本条形状对齐）

- ✅ 计划每次变化发**完整帧 `plan_updated`**（`AgentEvent.kPlanUpdated`）：`planStepsDetailed`（`[{id,title,status}]`，id=`s1/s2/...`）+ 兼容保留 `planSteps/doneCount/activeIndex`；前端只读最后一帧；
- ✅ 计划随会话落盘：每次变化追加 `{role:"plan", steps:[{text,status}]}` 行（append-only，旧行保留可见演化）；
- ✅ 会话恢复时**先发一帧** `plan_updated` 还原（在用户消息落盘之后、一切运行事件之前发出）；无计划时发 `plan_updated{steps:[]}` 表示收起；
- ⚠️ 一处追加：`status` 增加第 4 值 **`cancelled`**（模型可把步骤标记为取消 —— §6.2 允许枚举末尾追加；前端未知值按 pending 渲染即可）；
- 验收：`backend/test/session_history_e2e_test.dart` 3 条（合成消息/多帧取最后/与去重的先后）；杀进程恢复的 UI 验收待真机（灵动岛恢复 = 读同一行）。
- **2026-10-30 新增（B8，只增不改）**：
  - **收尾事件 `plan_closed`**（`AgentEvent.kPlanClosed`，字段 `reachedGoal: bool` / `planClosedReason: String?`）：**只在存在计划时发、只发一次**；成功（`finished` 且步骤全部 `done`/`cancelled`）⇒ `reachedGoal=true, reason=null`；失败/中断/取消/超时/门禁熔断 ⇒ `reachedGoal=false`，`reason` 是**人话**（如"用户停止"/"运行失败：<失败原因>"/"任务被中断"），**不得是空串/堆栈/内部 id**；无计划 ⇒ 不发。前端 `kPlanClosed` 分支与 `restoredPlanFromRow` 已兼容，无需改 UI。
  - **plan 行只增字段** `reachedGoal`/`closedReason`：每次写 plan 行时若已知道收尾信息就带上；**收尾时追加一条最终 plan 行** `{"role":"plan","steps":[…],"reachedGoal":true|false,"closedReason":"…","ts":…}`；旧行缺这两个字段 ⇒ 按 `null`（未知）处理；**不重写旧行、append-only 不变**。
  - 顺序（实测钉死）：**`plan_closed` 事件先于 `finished`/`failed`**；**最终 plan 行在 assistant 行之前**（与既有 plan 行位置一致，重放时计划块在回答上方）。
  - 状态：实现中；真机（5 步任务第 2 步停止 → 重开会话看"已中断"+原因）**未验证**。
- **2026-10-31 新增（自动推进，只增行为）**：计划不再只在模型 `write_todos` 时更新 —— 每个**工作类工具成功执行后**自动推进一格并推一帧 `plan_updated`（当前 `in_progress` → `completed`，下一个 `pending` → `in_progress`；无 `in_progress` 时首个 `pending` 变 `in_progress` 且本步不标 done）。约束：非执行类工具（`write_todos`/`ask_user`/`save_memory`/`activate_skills`）不推进；**失败工具不推进、绝不把失败步骤标 done**；**每步只自动推进一次**；模型随后 `write_todos` 覆盖时**以模型为准**（重置自动记账）；`plan_closed` 语义不变（全部 `done`/`cancelled` 才 `reachedGoal=true`）。提示词与 `write_todos` 描述已强化"每完成一步立刻更新，不要攒到最后"。

### N5 模型与思考等级 —— ✅ 已满足（2026-10-25 补 `reasoningLevelsEffective`）

- `ModelCapabilities.supportsReasoning` 已有；推理档位已接线（§3）；
- ★ **新增 `ModelCapability.reasoningLevelsEffective`**（持久化键 `rLv`，前端 N5 对齐）：**切档位（low/high/max）是否真的生效** —— 只有 OpenAI 兼容轨 true（`extra`→`reasoning_effort`），Anthropic/Responses 轨 false（client 不读）。**false 时前端把档位 chip 显示成仅开/关**（不假装有区别）——按前端要求如实标注；能力创建时按 provider 协议自动填。

### N6 全局累计用量 —— ✅ 无后端工作

- 前端聚合方案同意；`SessionUsage` 落盘字段完整（runs/turns/cached/prompt/output 均在 assistant 行与内存聚合里）。

### N7 记忆结构化 —— ✅ 已落地（2026-10-25 确认形状定稿，前端可开工）

> ⚠️ **2026-10-29 扩展**：N7 已被 **§N12（记忆分层，三作用域）** 扩展 —— 形状只增；
> 旧五方法继续可用但**默认 `global`**，且**全局写入口已关闭**（`memory.append` 永久返回 `E_SCOPE_READONLY`；
> 旧记忆页新增/编辑会收到明确人话错误，这是有意的过渡态）。前端改造按 §N12 + 设计稿 §4.4。

> **给前端的确认**：形状已定稿并入库（`agent_bridge.dart` 的 API 全部可用），
> 全局记忆页可以从整页文本改成结构化卡片了。

- ✅ **实际形状**（与本文 §4.N7 的草案一致 + 两处增补）：
  - API：`AgentBridge.listMemory() / addMemory(text, {kind}) / updateMemory(id, text) / deleteMemory(id) / memoryCapacity()`；
  - 条目：`MemoryEntry { id, kind, text, source, createdAt, expiresAt? }`；
  - `kind` 词表（后端定）：`preference`（长期偏好）/ `background`（项目背景）/ `habit`（使用习惯）/ `other`；
  - 增补① `source`：`'user'`（用户手加）/ `'agent'`（save_memory）/ `'legacy'`（旧纯文本行自动迁移——显示时建议标"旧格式"）；
  - 增补② `expiresAt`（毫秒时间戳，null = 永不过期）—— **过期条目 listMemory 不会返回**（读取即过滤），前端不用自己判；
  - SEC4：`addMemory/updateMemory` 疑似密钥拒收（返回 `MemoryWriteResult.failure`，`error` 字段带原因——前端直接展示）；
  - 存储：`memory.md` 每行一条 JSON（旧格式行读取时迁移为 legacy 条目，不丢内容）；
  - 验收：`listEntries/addEntry/updateEntry/deleteEntry` 单测在 `GlobalMemory`（App 侧），逐条删除不影响其他条目 ✓。

### N8 设备权限状态 —— ✅ 已落地（2026-10-25，前端可接权限页）

- API：`AgentBridge.devicePermissions() -> Map<String, String>`（每项 `granted/denied/unknown`）
- 权限项（新增先登记）：`shizuku`（提权通道：binder 活且已授权；未启动=unknown）/ `files`（文件夹访问：有 ≥1 个 SAF 授权文件夹/工作区 = granted；2026-10-27 起不再恒 granted）/ `allFiles`（Android 11+ 所有文件访问——**我们按设计不申请，denied 是正常态，前端别渲染红色警告**）/ `notifications` / `accessibility` / `overlay` / `media`（图片与视频，2026-10-27 新增）/ `camera`（相机，拍摄接口 `takePhoto` 预留）/ `calendar`（日历读写，后续自动化预留）/ `automation`（屏幕自动化：厂商专属如小米「后台弹出界面」，无平台 API，恒 unknown，接口预留）/ `install`（安装未知应用：状态只读，申请动作在安装 APK 的流程里触发，不在权限页）
- 状态查询只读；拉起授权走命令通道 `requestPermission{kind}`（2026-10-27）：运行时权限（notifications/media/camera/calendar）直接弹系统授权框，无障碍/悬浮窗跳系统设置页，`appSettings` 去本 App 详情页撤销权限，`installPackages` 跳未知来源授权页（**供安装流程调用**），`automation` 如实回未实现；文件夹访问的申请 = 走既有 `pickWorkspace`（SAF 选择器，选中即授权+登记工作区）
- **2026-10-30 修订（B2，只增不改）**：
  - `requestPermission` 返回结构升级为 `{ok, action: "requested" \| "settings_opened" \| "already_granted", granted: bool, error?}`；旧调用方把它当 bool 读时仍按"是否发起/已授权"语义兼容。Dart 新增 `AgentBridge.requestPermissionDetailed(...)` 返回该结构，旧 `requestPermission` 保留。
  - `notifications` 专项：Android 13+ 未授予先弹系统框；若系统已"不再询问"（`shouldShowRequestPermissionRationale==false` 且此前请求过，宿主用 SharedPreferences 记一次性 requested 标记）⇒ **打开 `Settings.ACTION_APP_NOTIFICATION_SETTINGS`（`EXTRA_APP_PACKAGE`）**，返回 `action:"settings_opened"`；`notificationsOff` 继续用同一系统通知设置页。
  - `devicePermissions` 的 `notifications` 判定改为 **`NotificationManagerCompat.areNotificationsEnabled()` + `POST_NOTIFICATIONS` 权限双条件**（总开关关闭时不显示 granted）。
- Kotlin 侧 `MainActivity.handleDevicePermissions`（全本地同步查询，无 binder 阻塞）

### N9 取消真生效 —— ✅ 已实现

- `CancelToken` 已传入 `agent.run(cancelToken:)`：cancel 时 dio 掐断在途流式请求、框架在轮次/工具边界停，收尾措辞"任务已取消"（`AgentRunResult.cancelled` + `failed` 事件）；
- ⚠️ 历史验收口径已由 N20 更新：在途模型流会被立即掐断；设备 shell 命令现在按 Run 级 `executionId` 请求终止本次由 Heracles 启动的直接进程，禁止按 PID/包名扫描。Shizuku/Stellar 的真实设备终止行为仍需单独验收。

### N10 提问（ask_user） —— ✅ 登记为正式契约

- `questions` 结构不变；补充：提问超时 **300 秒（5 分钟）**（2026-10-30 由 10 分钟改；与审批的 5 分钟**各自独立**）、超时按"未回答"如实回给模型（绝不编答案）。
- **2026-10-30 新增（只增事件）**：`ask_closed` —— `{type:"ask_closed", outcome:"timeout"|"aborted"}`：`timeout` = 300s 未回答；`aborted` = 用户停止/取消导致解挂；用户正常提交/跳过**不发**此事件（前端自己清气泡）。旧读者忽略未知事件即可；若前端尚未接，超时后气泡可能多留一会儿，但后端语义以本契约为准。

### N11 JEV 决策引擎 —— 前端已落地（2026-10-27），本地推理待后端/宿主接入

- **本机画像**：命令通道 `deviceProfile`（`heracles/command`）→ `{ok, model, totalRamMb, freeStorageMb, appFilesDir}`，宿主已实现（`MainActivity.handleDeviceProfile`，只读：ActivityManager 内存 + filesDir 可用空间/路径）；前端 `AgentBridge.deviceProfile()` 据此做本地模型选型推荐（≥6GB 内存推 2B、≥3.5GB 推 0.8B、否则云端）。
- **云端决策（2026-10-29 修订 · 后端服务层已落码）**：POST `https://tokenrhythm.studio/v1/decision`（兼容旧 `/v1/systemone`），`Authorization: Bearer sk_…`，模型**固定 `NeoHorse-Jev-4B`**（任何非精确值——含大小写/空格差异——都被强制纠正并标 `modelCorrected`），**非流式**，1-16 题、请求体 ≤1MiB；**不再发送 `return_thought`**。报文保留一道 `recommend` 题（「推荐用户这样做吗？」）；解析**写死 `answers['recommend']`** —— 若照抄平台文档用别的键名（如 `stop`），200 响应也会被误判「没给 noul」（已踩过的坑）。
  - **端点归一化（五分支，2026-10-29 定稿）**：① 完整 `/decision` → 原样；② `/decisions`、`/systemone` 兼容端点 → 原样（hint 提示平台推荐 `/v1`）；③ 到 `/v1`（含 `/api/v1` 前缀）→ 补 `/decision`（**用户实测可用的填法**，hint 说明）；④ **裸域名 → 请求 `<host>/v1/decision`（不再静默 `/systemone`）** + hint 建议填到 `/v1`；⑤ 其它路径前缀 → 保留前缀补 `/decision` + hint。地址里的 **query/fragment 一律丢弃**（密钥不许进 URL）。`modelsUrlFor` 先归一化再去末段拼 `/models` ⇒ 裸域名 / `/v1` / `/decision` 都得 `<host>/v1/models`。
  - 语义：`422` = 参数/上游限制（**仅首次 422 重试一次**；重试题键**仍是 `recommend`**、只去 `instructions`，**绝不改用文档示例 `stop`**）；`401/403/413/429/5xx/传输错误一律不重试**，按状态码给人话；**无 Key 时三发全 401 ⇒ 鉴权先于参数校验**。
  - 服务层 `decide` 返回 `JevDecisionResult{yesProb, thought, model, diagnostics}`（旧三元组 getter 保留）；失败抛 `JevException(message, diagnostics:)`；`JevController.lastDiagnostics` 供设置页取 hint。`diagnostics` = `{resolvedEndpoint(scheme+host+port+path), httpStatus, serverCode, serverMessage(≤1000 字), traceId, rawBody(≤2048 字节, 脱敏), elapsedMs, modelCorrected, hint, attempts, retriedAfter422, modelsCatalogReadable, transportError, ok, toJson()}`；「取模型目录成功但 decide 422」的 hint = 「鉴权通过、模型目录可读，422 多半是模型权限/参数/上游限制」。
  - 错误体解析：`body.code`/`serverCode`、`body.serverMessage`/`message`、`traceId`（兼容 JSON 字符串 body）；传输错误只用 `DioExceptionType.name`（**不用 `DioException.message`**，防 URL/Key 泄漏）。
  - ⚠️ **真 Key 状态（如实）**：**用户 2026-10-29 在 App 内实测通过（口述证据：模型填 `NeoHorse-Jev-4B`、地址填到 `/v1`）**；**我方无独立真调用证据**（本机未拿 Key 做独立决策），mock 覆盖 5 类错误码 + 归一化 + 422 重试。API Key 只进请求头，日志/异常栈/`rawBody`/`resolvedEndpoint`/`hint` 全部脱敏（有测试锁住）。
- **本地模型文件**：前端负责下载与管理，落在 `<appFilesDir>/jev_models/{0.8b|2b}/`，含 GGUF 权重（StartLux-Decision v1.1，HF 镜像优先）+ BF16 仓库的 tokenizer/config/decision_config.json，完成标记为目录内 `.complete` 文件。
- **本地推理（预留契约）**：`AgentBridge.jevLocalDecide({modelDir, question}) -> Future<double?>`（返回「是」的概率；未接入恒 null，前端如实提示「引擎未接入」）。⚠️ 决策模型不是聊天模型：接入方须用带双向注意力补丁的 llama.cpp + StartLux 读出层（选项字母 logits + decision_config 温度），按普通聊天加载会静默劣化。后端接入后前端零改动即可离线决策。

### N12 记忆分层（三作用域）—— 契约冻结 · 后端落码中（2026-10-29）

> **与 N7 的关系**：本节**扩展** N7，形状只增不改。N7 的五个 API 继续可用，默认作用域 = `global`。
> **状态**：契约已冻结（前端可据此改造记忆页）；**真机验收尚未完成**，验收记录见 `.docs/实测-18-记忆分层.md`
> （未完成前一律标"未验证"，不得宣称已完成）。
> **产品决策依据**：`.docs/记忆系统重设计-2026-10-29.md` §三（设计）与 §六（拍板项）。

#### N12.1 三作用域语义

| 作用域 | 绑定键 | 谁能写 | 注入范围 | 默认开关 |
|---|---|---|---|---|
| `session`（会话私有） | `(workspacePath, sessionId)` | **agent**（`save_memory` 默认）+ 用户 | 只在该会话 | 恒开 |
| `workspace` | `workspacePath` | agent + 用户 | 该工作区所有会话 | 恒开（可关） |
| `global`（全局只读） | 无（App 级） | **仅用户**；agent 只能**提议**，用户确认后晋升 | 所有会话 | 用户开关 `memoryGlobalEnabled`，默认开 |

- 会话私有**不跨会话可见**；全局**只读**：agent 没有直写全局的通道（能力对象层面就没有该方法）。
- 晋升链：agent `propose_global_memory` → `proposals.jsonl` → 用户「晋升/忽略」→ 晋升后 `source='promoted'`。

#### N12.2 存储位置（与旧单文件 `memory.md` 的差异）

```
<工作区>/.heracles/memory/           ← workspace + session 两作用域（Dart 经 fs.*）
  ├── index.json                     ← 派生索引（可重建，绝不当真源）
  ├── workspace.jsonl
  └── session/<sid>.jsonl            ← 每会话一个文件（放工作区，不放 App 私有，防复制工作区串台）

<externalFilesDir>/heracles/memory/  ← global 作用域（只有 Kotlin 能到；走 heracles/device 通道）
  ├── global.jsonl
  ├── proposals.jsonl
  ├── index.json
  ├── migrate.json                   ← 迁移标记（幂等）
  └── legacy/memory.md.<ts>.bak      ← 旧文件备份留档
```

- ★ **会话正文 `.jsonl` 仍严格 append-only，绝不写入任何记忆行**（记忆单独成文件，才能安全 compact）。
- 旧 `<externalFilesDir>/heracles/memory.md` 由 `memory.migrate` 一次性迁入 `global.jsonl`：**先备份、幂等、不丢条目**（JSON 行逐字段保留；legacy 纯文本行原文保留）；迁移失败原文件不动。

#### N12.3 条目行与墓碑（三 scope 同一形状，一行一条 JSON）

```json
{"v":1,"id":"m1791612000000123","scope":"session","sid":"s1791611845161",
 "kind":"preference","text":"…","source":"agent",
 "createdAt":1791612000000,"expiresAt":null}
```

| 字段 | 必填 | 说明 |
|---|---|---|
| `v` | 是 | 格式版本，当前 `1`；未知字段原样保留 |
| `id` | 是 | `m<epochMicros>`；同 id 后写者胜（last-wins） |
| `scope` | 是 | `session` / `workspace` / `global`；读时校验，不符 ⇒ 丢弃并计数 |
| `sid` | session 必填 | 强校验锚点：与寻址 `sessionId` 不符的条目一律丢弃（防文件被复制后串台） |
| `kind` | 是 | `preference` / `background` / `habit` / `other`（N7 词表不变） |
| `text` | 是 | 正文；**单条 ≤ 8000 字符**，超限 `E_ENTRY_TOO_LONG` |
| `source` | 是 | `user` / `agent` / `legacy` / `promoted`（淘汰顺序与优先级依赖它） |
| `createdAt` | 是 | 毫秒时间戳 |
| `expiresAt` | 否 | 毫秒；null/缺省 = 永不过期；过期不返回、不注入 |

墓碑（改写一律追加，绝不"清空文件 + 逐条重写"）：

```json
{"v":1,"tomb":"del","ids":["m179…"],"at":1791612100000}
{"v":1,"tomb":"clear","at":1791612200000}
```

`compact`：墓碑/同 id 旧版本占比 ≥ 50%，或文件超该 scope 软预算 80% 时，整体重写为存活条目（写 `.tmp` → `fs.rename` 覆盖）；失败保留原文件并报错，不丢数据。

#### N12.4 寻址与强校验（fail-closed，绝不回落）

```dart
enum MemoryScope { global, workspace, session }
class MemoryAddress { MemoryScope scope; String? sessionId; String? workspacePath; }
```

8 步校验（第 1 步失败即返回，**任何一步失败都不许回落 global/workspace/默认实例**）：

| 步 | 规则 | 失败码 |
|---|---|---|
| 1 | `scope` 与 `sessionId`/`workspacePath` 的必填关系（session⇒sid 必填；workspace⇒path 必填；global⇒二者必须为 null） | `E_SCOPE_MISMATCH` |
| 2 | `sessionId` 匹配 `^s[0-9]{10,16}$`（同时禁止路径分隔符与 `..`） | `E_SID_FORMAT` |
| 3 | `sessionId` 存在于 `sessions.json` | `E_SID_UNKNOWN` |
| 4 | `workspacePath` 非空绝对路径且在工作区登记表里 | `E_WORKSPACE_UNKNOWN` |
| 5 | 解析出的目标文件路径**逐字等于** `(workspacePath, sessionId)` 拼出的规范路径 | `E_PATH_MISMATCH` |
| 6 | 对 `global` 的 agent 写操作 | `E_SCOPE_READONLY`（只有 UI 用户路径可写） |
| 7 | 单条 `text` > 8000 字符 | `E_ENTRY_TOO_LONG` |
| 8 | 读取时条目 `scope`/`sid` 与寻址不符 ⇒ 丢弃 + 计数（`skippedForeign`） | 不报错 |

统一返回形状：成功但为空 = `{"ok":true,"entries":[],"total":0}`；**"空"与"错"绝不同形**。错误 = `{"ok":false,"code":…,"error":人话,"address":{…}}`。

#### N12.5 通道方法（`heracles/device`，Kotlin 侧只负责 global + 提议 + 迁移）

| 方法 | 入参 | 返回 | 说明 |
|---|---|---|---|
| `memory.read` | `{}` | `{ok,text,bytes}` | 兼容保留：返回 `global.jsonl` 原文（供旧 `parseEntries` 直接吃） |
| `memory.append` | `{note}` | `{ok:false,code:"E_SCOPE_READONLY",error:…}` | **语义永久改为拒绝**（全局只读）；保留方法名，让旧调用方拿到明确错误而不是"未知方法" |
| `memory.clear` | `{}` | `{ok}` | 兼容：等价 `userEdit{action:"clear"}`（UI 用户确认后调用） |
| `memory.list` | `{includeExpired?:false, limit?:0}` | `{ok,entries[],total,bytes}` | global 条目 |
| `memory.search` | `{query, limit?:20}` | `{ok,entries[]}` | global 关键词检索（与注入同一分词/打分口径；不注入） |
| `memory.delete` | `{ids:[…]}` 或 `{all:true}` | `{ok,removed,bytes}` | 用户删除 global 条目（等价 userEdit delete） |
| `memory.userEdit` | `{action:"add"\|"update"\|"delete"\|"clear", id?, text?, kind?}` | `{ok,id?,bytes,evicted?}` | **只有用户路径调用**（能力对象不暴露） |
| `memory.propose` | `{note,kind?}` | `{ok,id}` | agent 提议（写 `proposals.jsonl`） |
| `memory.proposals` | `{status?:"pending"}` | `{ok,entries[]}` | UI 待确认列表 |
| `memory.resolveProposal` | `{id,action:"promote"\|"reject"}` | `{ok,entryId?}` | 晋升/忽略（用户动作，agent 不可触发） |
| `memory.stats` | `{}` | `{ok,entries,bytes,limits{…}}` | 存储/注入两组数字 |
| `memory.migrate` | `{}` | `{ok,migrated,alreadyMigrated?,backup?,entries}` | 幂等迁移（先备份、不丢条目、失败原文件不动） |

错误码全集：`E_SCOPE_MISMATCH / E_SCOPE_READONLY / E_SID_FORMAT / E_SID_UNKNOWN / E_WORKSPACE_UNKNOWN / E_PATH_MISMATCH / E_ENTRY_TOO_LONG / E_STORE_IO / E_MIGRATE_FAILED`。**没有"静默成功"分支。**

**实现面核对（2026-10-29 Kotlin 落地后，按真实返回修正/补充）**：

- 新增 4 个**实现面**错误码（不跨层语义，但调用方会看到）：`E_BAD_ARG`（缺参/未知 action/未知 kind/空正文）/ `E_NOT_FOUND`（条目或提议不存在）/ `E_SECRET`（SEC4 拒收）/ `E_UNKNOWN_METHOD`（DeviceChannel 未知方法）。
- `memory.append` 入参放宽为 `{note?}`：**不强制 note**，恒返回 `{ok:false,code:"E_SCOPE_READONLY"}`（任何调用方都拿到同一 code）。
- 返回形状是表内形状的**超集**（旧读者按表内键读不受影响）：`userEdit` 另带 `entries`（`evicted` 恒为数组，空=没淘汰；delete action 也回 `id`）；`delete` 回 `{ok,removed,bytes,entries}`；`resolveProposal` 回 `{ok,id,promoted,entryId?,bytes,entries,evicted}`。
- `memory.stats.limits` 实际键名：存储组 `storageSoftMaxBytes / entriesSoftMax / entryMaxChars`；注入组 `globalWorkspaceInjectMaxChars(6000) / sessionInjectMaxChars(4000) / injectMaxEntriesPerScope(40) / injectCandidateMaxBytes(65536) / retrievalMaxCandidates(200) / summaryMaxChars(40) / windowRatioCap(0.05)`；另带 `scope / expired / fileBytes / pendingProposals / path`。`bytes` = 存活条目序列化字节（≈compact 后大小），`fileBytes` = 磁盘实际字节。
- `memory.migrate` 有**第三态**（设计稿未定义、实现兜底）：`global.jsonl` 非空但 `migrate.json` 缺失 ⇒ `{ok:true,migrated:false,alreadyMigrated:true,reason:"global-jsonl-exists"}`（**不覆盖**、补标记）；无旧文件时回 `{migrated:false,alreadyMigrated:false,reason:"no-legacy-file"}`；`backup` 为相对 `memory/` 的路径（`legacy/memory.md.<epochMillis>.bak`），另有 `legacyMoved`。
- 淘汰顺序实现已被修正为：过期 → 最旧 `agent` → 最旧 `promoted/legacy` → **最旧 `user` 最后动** → 仍放不下 `E_ENTRY_TOO_LONG`（与 §N12.8 一致，KDoc 已改）。
- 单条 8000 字符口径 = **UTF-16 code unit**（Kotlin `String.length` == Dart `String.length`）；含 emoji 时与 Unicode 码点数不同。
- SEC4：旧 Kotlin `MemoryStore` **原本没有密钥闸**，本轮按 backend/App 同源正则**新增**到全部写路径（`userEdit add/update`、`propose`、`resolveProposal(promote)`）。
- `list(limit=0)` 表示不限；`search(limit<=0)` 回落 20。

#### N12.6 AgentBridge（App 侧，统一三作用域）

```dart
Future<List<MemoryEntry>> listMemory({MemoryScope scope = MemoryScope.global,
    String? sessionId, String? workspacePath, bool includeExpired = false});
Future<MemoryWriteResult> addMemory(String text, {MemoryScope scope = MemoryScope.global,
    String? sessionId, String? workspacePath, String kind = 'other'});
Future<MemoryWriteResult> updateMemory(String id, String text, {…同上});
Future<MemoryWriteResult> deleteMemory(String id, {…同上});
Future<MemoryWriteResult> clearMemory({…同上});
Future<List<MemoryEntry>> searchMemory(String query, {MemoryScope scope = …, int limit = 20});
Future<MemoryStats> memoryStats({MemoryScope scope = …, …});          // 存储/注入两组数字
Future<MemoryWriteResult> proposeGlobalMemory(String note, {String kind = 'other'}); // agent 用
Future<List<MemoryProposal>> listMemoryProposals();
Future<MemoryWriteResult> resolveMemoryProposal(String id, {required bool promote});
```

- 旧 `listMemory()/addMemory()/updateMemory()/deleteMemory()/memoryCapacity()` **签名保留、默认 `global`** ⇒ 前端零改动可编译。
- `memoryCapacity()` 形状不变（`usedBytes/maxBytes`），**语义改为"存储软预算"**（`maxBytes` = 该 scope 软预算，不再"到顶拒写"）。
- `MemoryEntry` 只增 `scope`/`sid`（可空，读旧数据为 null）。

#### N12.7 backend 契约（`RunOptions` / 能力 / 工具）

- `RunOptions.memory: MemoryContext?`（新增；非空时优先渲染）；`memoryNote` **保留并标 `@Deprecated`**（CLI/测试仍在用；两者都不传 = 旧行为）。
- `_buildSystemPrompts()` 顺序：默认提示 → 宿主追加（宪法/快照/RAG）→ **global 段 → workspace 段 → session 段 → 冲突尾注**；session 最后（最易变，保前缀缓存）；空段不输出。
- `MemoryCapability` 只增默认实现方法：`defaultWriteScope`（默认 `session`）/`appendScoped(scope,note,{kind})`（默认退化 `append`）/`readScope(scope,{sessionId})`（默认退化 `read`）/`proposeGlobal(note,{kind})`（默认返回"不支持"）；老宿主不改也能编译。
- 工具：`save_memory(note, scope?)`，`scope ∈ {session, workspace}`，默认 `session`；传 `global` **明确拒绝并指路 `propose_global_memory`**（不静默纠正）；新增 `propose_global_memory({note,kind?})`；**工具面 32 → 33**。

#### N12.8 预算：存储 ≠ 注入（两个独立常量族，互不推导）

**存储预算**（软预算；超限**淘汰**，不是拒写）：

| scope | 软预算 | 条目软上限 | 单条上限 |
|---|---|---|---|
| global | 8 MB | 5000 | 8000 字符 |
| workspace | 16 MB | 5000 | 8000 字符 |
| session（每会话） | 512 KB | 300 | 8000 字符 |

淘汰顺序（确定性，禁止随机）：① 过期 → ② 最旧 `source=agent` → ③ 最旧 `user/promoted/legacy`（user 最后动）→ ④ 仍放不下才拒写 `E_ENTRY_TOO_LONG`（绝不写半条）。回报 `evicted:[id…]`（**不静默丢条目**）。**不做 LRU**（读变写、抖缓存；KDoc 注明是有意取舍）。

**注入预算**（每轮 token 花销，与存储量无关）：

| 项 | 默认值 |
|---|---|
| global + workspace 注入上限 | 6000 字符合计（global 先占） |
| session 注入上限 | 4000 字符 |
| 每 scope 最多条数 | 40 |
| 检索候选窗 | 64 KB / scope（或 200 条）；超出只存不注，可用 `searchMemory` 显式查 |
| 窗口自适应 | `min(常量, modelWindowTokens × 5%)`（必须真实现） |
| 单条摘要长度 | 40 字符（无关键词命中时压缩；**不再"无命中就全量返回"**） |

注入段渲染规则：按 `source=user/promoted` 优先 → 关键词得分降序 → `createdAt` 降序排序；得分 >0 给全文，=0 压 40 字摘要；**整条取舍、绝不从中间截断**；超预算尾注「（另有 N 条未注入，可在记忆页查看）」；跨层冲突规则**只在最末出现一次**（会话私有 > 工作区 > 全局；与当前对话冲突以对话为准）。

#### N12.9 设置项（新增，需登记到 §3 映射表）

| 键 | 默认 | 说明 |
|---|---|---|
| `memoryGlobalEnabled` | `true` | 关掉后宿主不读 global（也不注入），**数据保留** |
| `memoryPooling` | `false` | 池化解析结果（默认关；开时必须 key=(scope,scopeId) 强校验） |

#### N12.10 兼容与过渡态（如实）

- `memory.append` 永久 `E_SCOPE_READONLY` 是**有意的过渡态**：旧记忆页在改造前新增/编辑会收到明确人话错误，这不是 bug；前端按设计稿 §4.4 改造后自然消失。
- ★ **过渡期数据风险（必须在真机验收前消除）**：旧记忆页的"编辑/删除"仍走 `GlobalMemory.updateEntry/deleteEntry` = `clear` + 逐条 `append`；而 `append` 已永久只读 ⇒ 会**先清空 global 再回写失败 = 丢整份全局记忆**。因此 **App 侧 AgentBridge 必须先切到 `memory.userEdit`（task-8b）再装包做真机记忆验收**；在此之前，真机测试**禁止**在记忆页编辑/删除全局条目（只读展示/提议晋升可以）。
- `memory.read`/`memory.clear` 行为保持（global）。
- ⚠️ **技术原因（为什么旧记忆页在 wiring 落地前不许动）**：迁移后 `memory.read().text` 是 **JSONL + 墓碑行**；旧 `parseEntries`（只认 `- <ISO> — text` 行）会读出 0 条 ⇒ 旧 UI 显示空、而旧"编辑/删除"走 clear+append 会清空文件。Task-8b 在 AgentBridge 切 `memory.userEdit` 后此问题消失。
- 旧数据：`memory.md` 迁移后保备份；读取代码对 JSON 行与 legacy 纯文本行都容忍。
- 验收状态：Kotlin 通道与 backend 渲染落码中；**真机迁移/会话隔离/全局只读/提议晋升四项均未验证**，完成前不得对外宣称"已完成"。

### N13 流式语音（方案 A）—— D2 已拍板 · 实现中（2026-10-29）

> **决策**：用户 2026-10-29 拍板**方案 A**（新增流式识别模型 + 边说边出字），旧整段识别保留兼容与回退。
> **现状（已核实）**：`VoiceRecorder.kt` 只写 PCM 文件、通道仅 `voice.start/stop/cancel`；`voice_asr.dart` 用 sherpa `OfflineRecognizer` + SenseVoiceSmall 整段识别；`sherpa_onnx 2.0.1` 自带 `OnlineRecognizer`（无需加依赖）；`VoiceModelController` 已有「下载 + 字节校验 + `.complete`」的模型管理。
> **状态**：契约冻结；**落码中，真机未验证**（真机验收见 `.docs/实测-19-流式语音.md`，完成前标"未验证"）。

#### N13.1 数据流与边界（谁负责什么）

```
[Kotlin] AudioRecord（16kHz/16bit/mono，~100ms 分片）
   → EventChannel('heracles/voice')  {type:'chunk', sessionId, seq, pcm(Uint8List)}
   → [Dart 主 isolate] 只做转发/节流/取消，不解码
   → [Dart 独立 isolate] OnlineRecognizer：acceptWaveform → isReady → decode → getResult
   → [Dart 主 isolate] 节流 200–300ms 发 VoicePartial{sessionId, text, isFinal}
   → [UI 前端线] 展示累积草稿（本侧不写界面）
```

- **音频绝不上第三方云**；解码只在设备本机 isolate 内。
- **主 isolate 不做解码/IO**；`OnlineRecognizer` 的绑定在 isolate 内初始化（与现有 `voice_asr.dart` 的 isolate 纪律一致）。
- **60 秒上限与 `RECORD_AUDIO` 权限语义不变**（超时/无权限走现有路径）。

#### N13.2 通道增量（只增不改）

| 名称 | 方向 | 形状 | 说明 |
|---|---|---|---|
| `EventChannel('heracles/voice')` | Kotlin → Dart | `{type:"chunk", sessionId, seq:int, pcm:Uint8List, sampleRate:16000}` | 边录边发；`seq` 单调递增（从 0），Dart 据此丢弃乱序/重复片；`type:"end"` 表示录音正常结束 |
| `voice.start/stop/cancel` | Dart → Kotlin | **不变**（旧三方法保留） | 旧包没有 `heracles/voice` 事件流 ⇒ Dart 检测不到流时**回退整段识别** |

错误语义：`voice.start` 在无权限时仍返回既有 `{ok:false,...}`；EventChannel 建立失败/旧包 ⇒ 触发回退，**不报运行失败**。

#### N13.3 `VoicePartial`（进程内事件，AgentBridge）

```dart
class VoicePartial {
  final String sessionId;
  final String text;      // ★ 累积整段草稿（不是增量片段）
  final bool isFinal;     // true = 本轮识别定稿（静音断句/停止/结束时）
  final int seq;          // 该会话内的序号（从 0 递增）
  final int tsMs;
}
```

- **节流**：同一 session 两次 `VoicePartial` 间隔 ≥200ms 且 ≤300ms（尾部必须尽快 flush）；`isFinal=true` 立即发、不节流。
- 语义：`text` 只增不减（定稿后新一句从空白或续接由 VAD 决定）；**绝不每 100ms 重发整段录音**（那不是流式，是把旧结果刷新一遍）。
- 取消：`voice.cancel` 后立即停发 partial；已发出的 partial 保留（UI 决定是否清除）。

#### N13.4 模型与回退（2026-10-30 修订：内置小模型，开箱即用）

| 项 | 规则 |
|---|---|
| **内置流式模型（默认）** | **14M 中文 streaming zipformer int8 随 APK assets 内置**（encoder int8 21,621,684 / decoder int8 1,888,682 / joiner int8 1,795,562 / tokens 48,697，合计 **≈24.2 MiB**；来源 HF `csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23`）。首次启动/首次点麦克风时**幂等解压**到 `<filesDir>/voice_models/streaming-zipformer-zh-14m/`（逐文件字节校验 + `.complete`），**用户无需下载、无网可用**；模型在 filesDir ⇒ **卸载即删** |
| 可选高精度模型 | 旧的 ~200MB 中英双语流式模型降级为**可选**（设置页手动下载），**绝不作使用前提**；API 保留 |
| 回退 | **仅**在内置解压失败 / 模型加载失败 / 旧包无 `heracles/voice` 事件流时回退现有整段识别，并如实提示「流式不可用，用整段识别」 |
| 加载失败 | 回退整段识别（不阻断语音输入） |
| 识别质量 | 流式结果与离线结果可能不一致（内置模型更小，中文优先）；**不承诺逐字一致**，语义 = "边说边出草稿、结束后以最终结果为准" |
| 状态 | ⚠️ 实现中；真机（全新安装/断网）未验证 —— 完成前标"未验证" |

#### N13.5 验收（真机，未完成前标"未验证"）

1) 边说边出字（partial 间隔 200–300ms，文本单调增长）；2) 静音 ~800ms 断句出 `isFinal`；3) 取消后不再收 partial；
4) 60 秒上限仍生效；5) 无权限时降级正确；6) **内置模型解压/加载失败才回退**整段识别且提示如实（正常情况用户无需下载任何模型）；7) `.complete` 幂等不被破坏；8) **全新安装/清除数据 + 断网**下也能流式出字。

> **2026-10-30 真机验收（B1）**：断网首次点麦克风 ⇒ 私有目录幂等解压出 4 文件 + `.complete`（字节与 assets 一致）；`[voice] partial` seq 0→14、chars 0→15、语音期间间隔 **200–300ms**；`isFinal=true` 只在真断句（2 次）与停止收尾（1 次）出现（VAD 静音期重复 final 已修）；停止后文本提交到输入框（截图留档，日志不含正文）。**未验证**：取消（前端无入口，仅单测）、整段 SenseVoice 回退出字（非本轮验收项）、逐字准确度（不承诺）。

### N14 长任务续跑（V0.4 · 契约冻结 2026-11-02 · 后端落码中）

> **前端已并行落 UI**：`widgets/run_stop_banner.dart`（适配层，先读 raw/args）与 `widgets/run_continue_mode_section.dart`（三档设置，prefs `heracles.run.continueMode`）。
> 本节字段与前端适配层**逐字对齐**；后端强类型字段落地后前端可直接读 `e.reason/e.round/...`（适配层可随后删除）。

#### N14.1 `run_stopped` 事件（`AgentEvent.kRunStopped = 'run_stopped'`）

| 字段 | 类型 | 说明 |
|---|---|---|
| `reason` | String | 8 值枚举（见下） |
| `round` | int | 本次停在第几轮（从 1 计） |
| `maxRounds` | int | 当前策略的轮数上限 |
| `tokensSpent` | int | 本次 run 已花 token（估算/上报口径与用量一致） |
| `tokensLimit` | int | token 上限 |
| `nextEstimate` | int? | 再跑一轮的估算 token（无依据则 null，**不编数**） |
| `canContinue` | bool | 是否可续（`false` 时 UI 禁用继续） |
| `changedFiles` | List<String> | 本次 run 改动文件（相对路径，去重；取不到=空列表） |
| `errorSummary` | String? | 人话错误摘要（**不得是堆栈/内部 id**） |
| `resumedFromRound` | int? | 本次是从第几轮 checkpoint 恢复的（非恢复=null） |

`reason` 枚举（只增）：`max_rounds`（轮数到上限）· `token_budget`（token 到上限）· `no_progress`（连续 2 轮无进展）· `provider_timeout`（模型侧超时）· `network`（网络不可恢复）· `process_killed`（进程被杀后恢复发现）· `foreground_service_timeout`（Android 前台服务达到系统时限；任务在最近 checkpoint 中断）· `context_compress_failed`（压缩失败且无法继续）· `user_cancel`（用户取消）。

#### N14.2 续跑策略 `ContinuePolicy`

| 值 | 语义 |
|---|---|
| `off`（前端默认） | 跑一轮就停；停时发 `run_stopped`（`canContinue=false`） |
| `ask` | 每轮结束都发 `run_stopped`（`canContinue=true`），等用户确认再跑下一轮 |
| `auto` | 自动续跑，**默认 `maxRounds=3`**；到第 3 轮仍未完成 ⇒ 不自动续，发 `run_stopped(canContinue=true + nextEstimate)` 等确认 |

- `tokenLimit` 默认 **2_000_000**（`ContractAgent.runTokenLimit`）；**轮数与 token 谁先到停谁**（先触发者决定 `reason`）。
- 策略由宿主传入（前端 prefs `heracles.run.continueMode` 映射到 `RunOptions.continuePolicy`），后端不读 UI。

#### N14.3 `run_checkpoint` 行（append-only）

每轮结束追加一行（**只增行类型**，不改旧行）：

```json
{"role":"run_checkpoint","sessionId":"s…","runId":"r…","round":2,"plan":[…],
 "toolCalls":7,"tokens":123456,"lastMessage":"…","progressSnapshot":{…},"ts":1793…}
```

- 恢复时从**最后一条** `run_checkpoint` 继续：已落盘的消息不重复追加、不伪造用户消息（续跑用内部 continuation 状态/系统注入说明，UI 只显示"自动续跑第 N 轮"）。
- 旧文件无该行 ⇒ 正常从头跑，不假装有 checkpoint。

#### N14.4 无进展检测 `ProgressSnapshot`

`{filesHash, changedFiles[], testsPassed?, testsTotal?, errorSignature?}`：
- 文件树 hash + 改动文件列表；
- 测试通过数**仅**从可解析输出（pytest / jest / go test / gradle）提取；解析不到 ⇒ **不写数**（只用文件+错误）；
- 错误签名 = 相同错误文本/堆栈 hash；
- **连续 2 轮无进展 ⇒ 停 `no_progress`**，摘要给 UI（`errorSummary`/`changedFiles`）。

#### N14.5 超时与恢复

- 网络/流式超时：**分类重试**（backoff，最多 N 次，`ContractAgent.*Retry*` 常量），可恢复 ⇒ 续跑；不可恢复 ⇒ `run_stopped(provider_timeout|network)`。
- 进程被杀：下次启动从最后 checkpoint 恢复，并如实提示（`process_killed` 语义，`canContinue=true`）。
- 前台服务达到 Android 系统时限：Kotlin 先及时停止 service 并通过 `heracles/command` 回调当前 Dart Run；Dart 复用 `CancelToken` 收尾，落 `run_stopped(foreground_service_timeout)`。`canContinue=true` 需要同时满足：存在完整 `run_checkpoint`、当前无未完成 `tool_call`、取消收尾成功；否则 false，避免重放未知副作用。若 Dart isolate 不可达，冷启动消费原生 pending marker，关联 `sessionId` 后再提示。不得复用 `process_killed` 原因或假报成功。
- 状态：⚠️ 后端落码中；真机（长任务 3 轮续跑/锁屏续跑）**未验证**。

### N15 V0.4 扩展面（2026-11-02 · 只增契约）

> 本节登记 T0-2/3 + T1-4/5/6 的**前端可见契约**；实现进度与"未接"项逐条如实标注。

#### N15.1 后台保活（Android）

- 聊天 run 由 `AgentBridge → LocalAgentExecutor` 接线启动 `AgentChatService`；会话开始时带 `sessionId`，步骤变化更新通知，成功/失败/用户停止时确保 stop。
- 前台 service 超时：聊天和构建 service 均声明 `dataSync`；必须实现 Android `Service.onTimeout(startId, fgsType)`，立即释放 WakeLock/进度资源并 stop；Dart 侧取消对应 run。`heracles/command` 以原生 MethodCall `foregroundServiceTimeout` 回传 `{id, service, sessionId?, startId, fgsType, occurredAt}`，实时回调失败则 `peekForegroundServiceTimeout` 读取 marker。marker 只有在 stop 行及说明行已 append 到会话后才由 `acknowledgeForegroundServiceTimeout` 清除；读取本身不消费。该事件不复用 EventChannel `heracles/events`（已删除）。
- `AgentChatService` 保留 `START_STICKY` / `onTaskRemoved` / `PARTIAL_WAKE_LOCK`（2h 本地安全兜底；正常结束、timeout、`onTaskRemoved` 与 `onDestroy` 都释放）/ Manifest `android:stopWithTask="false"`；通知显示真实步骤 + 点击回跳。Service 被系统重建不代表 Dart run 自动重建；恢复仍以 JSONL checkpoint 为准。
- `heracles/command` 现有 4 个保活查询/引导方法保持原义；新增 `chatRun.start/update/stop`、`peekForegroundServiceTimeout` 和 `acknowledgeForegroundServiceTimeout`：
  - `chatRun.start({sessionId}) -> {ok, error?}`；Dart 收到 `ok:false` 时不得宣称后台保护已启动。
  - `chatRun.update({text}) -> {ok}`；只显示真实步骤，不显示伪百分比。
  - `chatRun.stop({}) -> {ok}`；run 收尾幂等停止服务。
  - `peekForegroundServiceTimeout({sessionId?}) -> {pending, id?, service?, sessionId?, startId?, fgsType?, occurredAt?}`；按会话读取但不删除 marker。
  - `acknowledgeForegroundServiceTimeout({id}) -> {ok}`；仅在对应停止事件已持久化后删除 marker。
- `requestIgnoreBatteryOptimizations`（返回 bool，只引导不改系统设置）/
  `autostartGuide`（`{brand, path}`，**不自动跳转**）/ `processKilled`（`{killed, killedAt}`）/
  `consumeProcessKilled`。Dart 同名封装（通道缺失安全降级）。

#### N15.2 沙箱环境管理（L1 only）

- `SandboxProfile{isolationTier, network, mirrors}`：`isolationTier ∈ process|container|vm`，**只实现 process**；
  container/vm 明确 `tierImplemented=false` + `tierNote`（不假实现）。
- `network`：`whitelistOnly`（默认 true）、`allowAllOutbound`（**显式开关**）、`riskLevel(low|high)`、
  `riskNote`（**必须含"策略级，非硬隔离"**）、`hosts`（默认白名单 + 可追加企业源）、`proxy`。
- Dart：`SandboxService.envProfile()/installEnv()/uninstallEnv()/detectProjectEnv()`；返回
  `SandboxEnvProfile` / `SandboxEnvInstallResult`（失败带人话；`verifiedVersion` 拿不到=null）。
- Android `SandboxBridge` 已接通 `envProfile/installEnv/uninstallEnv/detectProjectEnv`：安装前幂等准备 Alpine `/etc/resolv.conf`；完整保留命令 stdout/stderr，识别 DNS/网络失败并如实返回。安装成功仅在 `--version` 验证后写入按 rootfs 隔离的持久环境登记清单。**`envProfile.envs` 以真实探测为准（2026-12-03 修）**：沙箱里逐个 `command -v node/python3/deno/bun/go`，agent 手工 `apk add` 装的也算；探测不可用（超时/输出不完整）才退回登记表，并带 `envsSource=probe|registry`（只增字段）。网络限制为策略级，当前使用公网 DNS；仅允许内网 DNS 的网络可能失败。

#### N15.3 工具面

- `web_search`（未配置搜索服务 ⇒ **明确报错不编结果**；结果必须带来源 URL）；
  `notify_user`（权限被拒 ⇒ **如实失败**）。
- 别名：`Read/Write/Edit/Glob/Grep/Exec/WebFetch/WebSearch/Memory/Ask/Notify` 等可解析到正式工具名；
  **旧正式名全部仍可用**；未知名字 ⇒ 不猜（报未知工具）。

#### N15.4 Skills / MCP / Automation（后端能力，宿主执行层未接）

- Skills：`SKILL.md`（front-matter：`name`/`description` + 正文）解析；批量扫描逐条报错；启停/卸载。
- MCP：服务器配置 `{name, transport(stdio|http), command, url, args, env, enabled}`；校验拒绝非法配置与
  **密钥进 env**；CRUD。
- Automation：任务 `{id,title,prompt,schedule(interval|cron),intervalMinutes,cron,enabled,runHistory}`；
  校验必填；运行历史最近 20 条、只记真实结果；~~`schedulerImplemented=false`（不假调度）~~
  → **❌ 该行已过期，2026-11-02 更正**：宿主已用 **AlarmManager** 真调度（`AutomationScheduler`），
  但**执行**仍需 App 在前台 ⇒ 真实口径是 `schedulerImplemented=true` +
  `executionRequiresAppForeground=true`；消费闭环见 **N16.3**。cron 仍未实现（只支持 interval，不假装支持）。

#### N15.5 定位（任意代码项目）

- 系统提示：**能完成任意代码项目**（Node/Python/Go/Rust/Java/Flutter/APK；**APK 只是能力之一**）；
  先认项目类型、按生态选构建/测试命令、缺工具链如实说。
- `detectProject(fileNames)` → `{kind, label, manifest, buildCommands, testCommands, notes}`；
  Flutter 优先于 Android；**认不出 ⇒ unknown 且命令为空**（不编造）。
- `defaultSystemPrompt(caps, {project})`：不传 project ⇒ 提示词字节与旧版一致。

#### N15.6 文件夹选择器的结果找回（T0 修复 · 2026-11-02 · 只增不改）

> 背景：SAF 选择器在前台时 Activity 可能被系统回收重建 ⇒ 旧实现把 pending 回调
> 挂在 **Activity 实例**上，重建后结果**没有收件人**被丢弃；Dart 侧 `await` 又没有
> 超时 ⇒ 用户看到"选好文件夹返回就黑屏/卡住"。

`heracles/command` **只增 1 个可选入参 + 1 个方法 + 1 条反向推送**（不新开通道、
不改已有语义、旧客户端照常工作）：

| 项 | 形状 | 说明 |
|---|---|---|
| `pickWorkspace`（**入参只增**） | 入参 `{requestId?: String}` | Dart 每次调用生成；Kotlin 用它在**进程级**登记表里配对，Activity 重建后仍能对上 |
| `consumePickWorkspaceResult`（**新方法**） | 入参 `{requestId: String}` → 出参 `Map?` | 取回该次请求**已产出但没送达**的结果；取过即作废。无结果 / 过期（5 min）/ requestId 不匹配 ⇒ `null`（**不匹配不会吃掉别人已有的结果**） |
| `workspaceAdded`（**新推送**，Kotlin → Dart） | `{path, name}` | 宿主登记成功后推给**当前活着的引擎**。重建后 Dart 是全新 isolate，它启动时读的列表里没有新目录 —— 收到这条就重载 |

- Kotlin 侧状态全部在**进程级单例** `PickRequestRegistry`（不在 `Activity` 上）；
  `takeSink()` 取走即清空 ⇒ 同一请求绝不交付两遍。
- ★ 收尾落库跑在 **进程级协程域**（不是 Activity 的 `scope`）：Activity 在
  `onDestroy` 里 cancel 了自己的 scope，用它等于"结果永远登记不上"。
- Dart 侧超时 `ContractFolderPicker.timeoutSeconds = 45`，**只计 App 在前台的时间**
  （选择器盖住我们时停表 —— 真机实测用户可挑 70 s，按墙钟计会误报"结果已丢失"）；超时后**先回收**再报错
  （避免把"其实选成功了"误报成失败）；回收仍无果才抛
  `ContractFolderPicker.timeoutMessage`，UI 走「可操作失败」抽屉（重试 / 默认工作区）。
- 取消仍回 `null`（**旧契约不变**）；受限/网盘仍回 `{ok:false, error, reasonCode?, suggest?}`。
- ⚠️ 旧宿主没有 `consumePickWorkspaceResult` ⇒ Dart 侧 `MissingPluginException` 降级为超时提示，不抛未捕获异常。
- **真机验证（2026-11-02，Redmi K60 / Android 17 / 1080×2400）**：
  - 正常路径 ✔ 选 `.../tests`、`.../fixtures`、`.../magic-resume-2.0.12` 三个目录，均登记成功并出现在侧边栏；
    logcat `onActivityResult req=18502 res=-1 data=true`（`res=-1` = RESULT_OK，data 非空）。
  - 长时间挑选 ✔ 在选择器里停留 **70 s / 88 s** 后返回，**不再误报**"结果已丢失"（第一次真机跑出的缺陷，已按"只计前台时间"修正）。
  - 取消 ✔ 返回系统上一级到根再退出 ⇒ 回 `null`，界面一行提示 + 重试，不卡死。
  - 进程被杀 ✔ `am force-stop` 后冷启动：无黑屏（debug 包冷启动约 2–3 s 白屏属正常），
    并恢复上次会话（SharedPreferences `last_session_v1`）。
  - 首帧看门狗 ✔ logcat 出现 `watchdog: 首帧正常（返回前台后已渲染），不动作`（未误重建）。
  - ⚠️ **未覆盖**：Activity 被系统回收重建（本机 MIUI 忽略 `settings put global always_finish_activities`，
    设了也不重建 ⇒ 该分支只有单测覆盖，**真机未取证**）。
- 首帧看门狗：`onPostResume` 后 2.5 s 若 `FlutterView.hasRenderedFirstFrame()` 仍为 false
  且**本次进程曾渲染过**、**没有选择请求在飞**、**30 s 内没重建过** ⇒ `recreate()` 一次并打
  `HeraclesAct` 日志说明原因（不用硬编码 sleep 掩盖）。

### N16 V0.4 收口：Skills / MCP / Automation / Search 通道（2026-11-02 · 只增契约）

> 本节是 F1–F4 的**前端可见契约**。所有方法都加在既有 `heracles/command` 上（不新开通道）。
> **只增不改**：旧方法形状不变。
> 统一返回：成功 `{ok: true, ...}`；失败 `{ok: false, error: <人话>, code: <E_...>}`。
> ⚠️ 通道**不抛 PlatformException**（与 `heracles/command` 既有风格一致），Dart 侧一律判 `ok`。

#### N16.1 Skills（F1）

`heracles/command` 只增 4 方法（宿主只做**文件系统**，解析/校验/合并都在 Dart）：

| 方法 | 入参 | 返回 |
|---|---|---|
| `skillsList` | `{workspace: String}` | `{ok, entries: [{path, raw}], enabled: {name: bool}}` |
| `skillsSetEnabled` | `{name: String, enabled: bool}` | `{ok}` |
| `skillsInstall` | `{workspace: String, source: String}` | `{ok, installed: [{path, raw}], errors: [String]}` |
| `skillsRemove` | `{workspace: String, name: String, path?: String}` | `{ok, removed: bool}` |

- 扫描路径：`<workspace>/.heracles/skills/**/SKILL.md`（递归，最多 4 层；超过 512 KB 的单个文件不读，报 `errors`）。
- **启停状态唯一存在宿主**（`SharedPreferences` 的 `name → bool`，缺省 `true`）。`builtin` 与 `user` 共用这一张表。
- `skillsInstall` 来源校验：`https://` URL 或**绝对路径**（`/` 开头）；拒绝 `http://` 明文、拒绝 `..` 穿越、拒绝落到工作区之外；
  目标目录 `<workspace>/.heracles/skills/<slug>/SKILL.md`，同名已存在 ⇒ 覆盖并如实返回。
- **非法 `SKILL.md` 逐条报错**：宿主只搬字节不判语义；Dart 用 backend `parseSkillMd` 逐条解析，
  失败项进 `errors`（形如 `<path>: <原因>`），**不整体失败**。
- `skillsRemove`：优先用 `path` 定位（更准）；只给 `name` 时由 Dart 从已解析清单里取路径再传。

**Dart 服务**（`app/lib/services/skills_service.dart`）：

- `listSkills()` → `SkillsSnapshot{builtin: List<SkillView>, user: List<SkillView>, errors: List<String>}`
- `SkillView{name, description, source('builtin'|'user'), enabled, path}`
- `setSkillEnabled(name, enabled)` / `installSkill(source)` / `removeSkill(name)`
- 内置清单一律来自 backend `builtinSkillEntries()`（**唯一来源**，不在 App 里硬编码）。

#### N16.2 MCP（F3）

`heracles/command` 只增 3 方法：

| 方法 | 入参 | 返回 |
|---|---|---|
| `mcpList` | — | `{ok, servers: [{name, transport, command, url, args, env, enabled}]}` |
| `mcpSave` | `{server: {name, transport, command, url, args, env, enabled}}` | `{ok}` / `{ok:false, error, code}` |
| `mcpDelete` | `{name: String}` | `{ok, deleted: bool}` |

- 持久化：`SharedPreferences("heracles_mcp")` 的单个 JSON 数组键 `servers`。
- **密钥不进 env**：宿主二次拦截（键名含 `KEY`/`TOKEN`/`SECRET`/`PASSWORD` ⇒ `E_MCP_SECRET_IN_ENV`）；
  第一道是 backend `validateMcpServer`（Dart 在保存前调用）。
- 日志脱敏：宿主**不打印** `env` 与 `url` 的 query 段；错误信息里只出现 `name` 与状态码。
- **`testMcpConnection` 不在通道上**：由 Dart 服务层真连，宿主不重复实现一份"假连接"。
  - `status ∈ not_configured | unsupported | failed | connected`；`connected` 必须带 `tools` 工具数。
  - `stdio` 传输在 Android 上**不支持**（没有可执行子进程环境）⇒ `status:'unsupported'` + 人话原因，**不假装连上**。
  - ★ **偏离登记（2026-11-02，用户已确认口径）**：原始任务书写的是"`heracles/command` 只增
    `testMcpConnection`"；实际落码为 **backend `probeMcpConnection(cfg)`（`backend/lib/src/agent/mcp_probe.dart`）**
    —— **连接测试属于后端探活，不是通道方法**。理由：宿主没有 MCP 客户端，在 Kotlin 手搓
    JSON-RPC 握手只能得到一个"看起来连上了"的假结果；backend 可以用真实本地
    `HttpServer` 做测试（`backend/test/mcp_probe_test.dart`，含 SSE / 分页 / 脱敏）。
    通道上**没有** `testMcpConnection` 方法，调用它会得到"未知方法"。

**Dart 服务**（`app/lib/services/mcp_service.dart`）：
`listServers()` / `saveServer(cfg)` / `deleteServer(name)` / `testConnection(name)` → `McpTestResult{status, tools, error, latencyMs}`。

#### N16.3 Automation 消费闭环（F2）

**通道不变**（`automationSave` / `automationLoad` / `automationConsumePending` 既有）；改的是**语义与任务 JSON 的只增字段**：

- 任务 JSON 只增三个键（旧读者忽略即可）：
  `lastRun: {ts, ok, error?, durationMs}` · `nextRunAt: int(ms)` · `lastError: String?`；
  `runHistory: [{ts, ok, error?, durationMs}]`（**最近 20 条**，只记真实结果）。
- **到点 → 真执行**：App 启动 / 回前台消费 pending ⇒ 用真实 run 执行 `task.prompt`
  （走审批门禁 / 预算 / 沙箱，与手动发送**同一条路径**）。
- **幂等**：pending 由宿主原子取走（取即清）；Dart 侧再加两道闸 ——
  内存 `_running` 集合（同进程不并发同任务）+ `lastRun.ts` 距上次 < 间隔一半 ⇒ 判为重复触发跳过。
- ⚠️ **UI 文案必须同步改**：旧文案"到点只发通知，不会自动执行"在 F2 落地后**不再成立**。
  新文案口径：**"到点后在你下次打开/回到 App 时自动执行；App 未打开时只提醒"**。
  （文案在 `screens/`，**移交前端**；后端不越界改。）

#### N16.4 搜索服务 endpoint（F4）

**纯 Dart，无通道方法**（`flutter_secure_storage`）：

- `SearchConfigService`：`read()` → `{endpoint, hasKey}`；`save(endpoint, {key})`；`clear()`；`masked()` → `{endpoint, keyMasked}`。
- 校验：`endpoint` 必须 `http://`/`https://` 且能 `Uri.parse`；否则**拒绝保存**并回人话原因。
- 注入：`buildDeviceCapabilities(searchEndpoint: ...)` → `DeviceWebCapability.searchEndpoint`。
  ⚠️ **未配置** ⇒ `web_search` 明确失败（保持 N15.3 语义），**不编造结果**。

> ★ **2026-11-02 晚 · 免鉴权收敛（用户裁定，覆盖上面第 3 条的旧说法）**
>
> `DeviceWebCapability` **没有自定义请求头的位置** ⇒ 存了 Key 也发不出去。
> 本轮裁定**明确不支持鉴权**，不留半截：
>
> 1. `save(endpoint, {key})`：key 非空 ⇒ **整笔拒绝**（`E_SEARCH_KEY_UNSUPPORTED` +
>    人话「当前版本仅支持免鉴权搜索服务…」），**endpoint 也不写** —— 绝不出现
>    "已保存却不生效"的状态。先校验 endpoint、再谈 Key（地址错了先报地址）。
> 2. 上一版本遗留的 Key：`read()` / `masked()` 读到即**迁移删除**，并如实回
>    `hasKey:false` / `keyMasked:''`。发不出去的凭据不许躺在存储里装样子。
> 3. 工具错误文案统一为「当前版本仅支持免鉴权搜索服务…」（`web_search` 未配置时）。
> 4. 契约常量：`ContractSearch.keyHeaderSupported = false`（下一轮翻这个开关）。
>
> **⬜ 待实现（下一轮任务，不许写成已支持）**：给 `WebCapability` /
> `DeviceWebCapability` 增加**自定义请求头（headers / apiKey）缝** +
> 装配层从 secure storage 注入。在那之前，需要鉴权的搜索服务**不可用**，
> UI 不得提供 Key 输入框（或置灰并说明"当前版本仅支持免鉴权搜索服务"）。

## 5. 流式与渲染约定 —— ✅ 无异议

后端保持原始粒度不节流；`approval_required`/`context_updated`/`plan_updated` 三类新事件已按 §6.1 登记到本文。

## 6. 兼容与变更规矩 —— ✅ 遵守

- 新事件类型已登记（approval_required / context_updated / plan_updated；approval_request 与 plan_created 保留在 knownTypes 供旧读者，后端不再发送）；
- 事件字段只增（callId/workspaceInside/breakdown/limit/limitSource/planStepsDetailed）；`.jsonl` 只增行类型与字段（tool_call/plan/compact 行 + tool 行的 id 字段；**2026-10-29 新增**：step 行可带 prompt/cached/out（cached 为 null 不写键），新增 `role:"approval"` 与 `role:"ask"` 结果行，字段见 §N12.10 与 `接口.md` §7.2；旧值 `'allow'|'allow_always'` 仍接受但落盘统一 `once/always/deny`；**D6 已拍板**：tool 行只增 `surface`/`exitCode`/`command`（取不到就不写键，回放由前端接））；
- 契约常量以 `contract.dart` 为唯一来源 ✅（同目录另有 `接口.md` 记录后端→前端的实现面，与本文互补：本文是**前端提出的契约**，`接口.md` 是**后端的实现清单**）。
- **2026-10-31 只增项**：① `plan_updated` 由**自动推进**额外触发（见 N4；模型 `write_todos` 覆盖优先）；② 长会话读取：`loadMessages` 返回结构只增 `truncatedAtHead`/`hasEarlier`，默认改读**尾部 N 行**（见 `接口.md` §9.4）；③ 新增 JSONL 行类型 `role:"session_usage"`（见 `接口.md` §9.5，只增不吃旧行）；④ 语音模型状态/卸载 API 只增（`voiceEnabled`/`E_VOICE_UNINSTALLED`/`deleteAllVoiceModels`/`installVoiceModels`，见 `接口.md` §9.6）。

## 7. 待确认 —— 已关账（前端 2026-10-25 全部接受）

> **关账记录**：四个回复（5 分钟超时按 deny / compressor 拆分 / kind 后端定 /
> 白名单 v1 按工具名）前端全部接受；N1 有意偏差（破坏性三件套+shell/APK 无论
> workspaceInside 都拦）接受，弹窗按事件渲染、前端不自行判定。以下原文留档。

1. **审批超时 5 分钟**：✅ 采纳（原 10 分钟已改）；超时按 deny ✅ 且并发 `blocked` 事件（用户要知道弹窗为什么"自己没了"）。
2. **N2 由 compressor 估算器拆分** ✅（同一套系数，口径稳定）；reasoning/summary 恒 0 的原因见 N2 回复。
3. **kind 词表后端定** ✅：`preference / background / habit / other`（随 N7 实现交付）。
4. **「始终允许」粒度**：v1 维持**按工具名**（已实现并持久化）。细化到"工具+参数模式"需要通配匹配设计与审计（白名单变宽即是攻击面），建议作为 N7 之后的独立条目再议；前端弹窗文案可先按"始终允许此工具"表述。

---

## 8. 沙箱（内联执行面）—— 给前端的接口（2026-10-28）

> **一句话**：沙箱是**内联在本 APK 里的执行面**（PRoot + Alpine rootfs），不是第二个 App，
> 也不是「更高权限的 shell」。它解决的是**文件系统污染与崩溃恢复** ——
> 命令在 rootfs 里跑，产物/缓存/半成品都留在 rootfs，随时可整块回滚。
>
> ⚠️ **PRoot 不提供 namespace / cgroup / seccomp，不是敌对代码隔离。**
> 界面上**不要**把它描述成"安全沙箱"。

### 8.1 与设备 shell 的区别（别在 UI 上混为一谈）

| | 在哪跑 | 身份 | 用途 |
|---|---|---|---|
| `AgentBridge`/`DeviceShell` 的 `exec.run` | 真实手机 | App / Shizuku / Root | 操作**真实系统**（装包、读系统文件…） |
| **沙箱 `SandboxService.execute`** | PRoot rootfs 内 | 沙箱内假 root | 跑**项目构建 / 脚本**，不碰真实系统 |

两条路**刻意不合并**。UI 上如果同时暴露，建议分两个入口并标注清楚（"在手机上" vs "在沙箱里"）。

### 8.2 Dart API（已实现，`app/lib/services/sandbox_service.dart`）

```dart
import 'package:heracles/services/sandbox_service.dart';

final sandbox = SandboxService();          // 构造零副作用
```

| 方法 | 返回 | 说明 |
|---|---|---|
| `status()` | `SandboxStatus` | 查状态，**无副作用**。`installed` = 沙箱已激活 |
| `activate({String? ociRef})` | `SandboxStatus` | **激活 = 装 rootfs**。内置优先（离线），OCI 兜底（要网） |
| `execute(command, {workdir, timeoutMs, usePty})` | `SandboxSubmit` | **提交即返回**（带 `id`），输出走下面三条流 |
| `outputStream` / `doneStream` / `errorStream` | `Stream<…>` | 流式 stdout/stderr、完成、错误 |
| `readFile(path)` / `writeFile(path, text)` | `SandboxFileResult` | `path` 支持 `@name/...` |
| `registerMount({...})` | `SandboxFileResult` | 注册命名挂载点（见 8.4） |
| `listMounts()` | `List<SandboxMount>` | 给用户展示挂载点与**只读徽标** |
| `queryChannels()` | `List<SandboxChannelInfo>` | 四条通道的可用性与风险（**不含 allow/deny**） |
| `dispose()` | — | 页面销毁时调 |

**`execute` 是流式的**，典型用法：

```dart
final done = Completer<SandboxExecResult>();
final subOut = sandbox.outputStream.listen((c) => appendToView(c.chunk));
final subSub = sandbox.doneStream.listen((d) { if (!done.isCompleted) done.complete(d.result); });
final subErr = sandbox.errorStream.listen((e) { /* 见 8.3 */ });

final submit = await sandbox.execute('echo hi', workdir: '/');
if (!submit.ok) { /* submit.error 是人话 */ }
final result = await done.future;     // result.exitCode / stdout / stderr / durationMs
```

> `execute` 会**自动挂上流式通道**，前端不用手工接线；但页面销毁时请 `dispose()`。

> **2026-10-30（B5，只增）**：工作区打通的语义 —— **宿主 agent 的 shell 执行路径**在 App 工作区有物理路径时默认 `workdir=/opt/ws-real`（工作区经 `@userws` 挂载到该路径；见 `device_capabilities` 的 `userws.isMounted ? '/opt/ws-real' : '/workspace'`）；⚠️ `SandboxService.execute` 的**默认参数仍是 `/workspace`**（前端直接调 `execute()` 时未变）。SAF 工作区无物理路径 ⇒ 不 bind、保持 `/workspace`，并在结果/提示里**如实说明"沙箱与用户工作区是两套文件系统"**。`@userws` 注册是**应用层幂等**（先 `listMounts` 命中同名+bindTo 则跳过）；底层 `registerMount` 本身是"注册或覆盖"。通道参数只增（`workdir` 已存在）。

### 8.3 错误码（可直接据此给用户明确提示，不要笼统说"失败了"）

| 常量 | 值 | 含义 | UI 建议 |
|---|---|---|---|
| `kSandboxCodeRootfsNotReady` | 2 | rootfs 还没装 | 引导点「激活沙箱」 |
| `kSandboxCodeMountUnknown` | 12 | 引用了未注册的 `@name` | 提示"挂载点不存在"，并列出可用挂载点 |
| `kSandboxCodeMountReadOnly` | 13 | 往**只读挂载点**写入 | 明确说 `@libs 是只读挂载`，不要显示"权限不足" |

`SandboxFileResult` 上有便利判断：`isReadOnly` / `isUnknownMount`；
`SandboxExecError` 上有 `isReadOnlyMount` / `isUnknownMount` / `isRootfsNotReady`。

### 8.4 命名挂载：**模型和 UI 都只出现 `@name`**

模型永远只写 `@workspace/out/app.apk` 这种**逻辑路径**，物理路径由后端解析。

- ✅ 界面上显示：`@workspace`、`@libs（只读）`、`@pc_shared`
- ❌ **绝对不要**在 UI、提示词、few-shot、历史对话里显示物理路径
  （如 `/data/user/0/com.theohowie.heracles/files/sandbox/rootfs/opt/ws/...`）——
  一旦出现，换设备或改共享目录后这些路径全失效

`SandboxMount` 字段：`name` / `prefix`（= `@name`）/ `backend` / `readOnly` / `bindTo` / `description`。

三种 `backend`（`SandboxMountBackend`）：`rootfsRelative`(0) / `hostPrivateDir`(1) / `safTree`(2)。
一般 UI 不需要区分，只要**如实显示 `readOnly`**。

> **2026-10-30（B5）新增 `@userws`**：App 工作区（`.../files/app-workspace`）的读写挂载，guest 侧绑定到 `/opt/ws-real`（`/opt` 在 `ALLOWED_BIND_TARGETS` 白名单内）。**SAF 工作区没有物理路径 ⇒ 不可 bind**：此时不出现 `@userws`，UI/模型提示里如实说"两套文件系统、用文件工具读写工作区"。guest 只能看到工作区与显式挂载（不得看到 sessions/keys/memory）。

### 8.5 建议的 UI（最小可用）

1. **沙箱卡片**：`已激活 / 未激活` + `rootfsSummary` 一行 + `激活` 按钮（调 `activate()`）
   - 激活会解包 ~9 MB、耗时几秒，**要有进度态**（按钮转圈即可）
   - 失败如实显示（内置失败时会尝试 OCI，没网就失败）
2. **挂载点列表**：`@name` + `只读/读写` 徽标 + `description`
3. **执行输出**：流式追加，`stdout`/`stderr` 可用颜色区分；结束显示退出码与耗时

### 8.6 权限决策不在沙箱

`queryChannels()` 只回答「有哪些通道、可用吗、风险几级」，**没有 allow/deny**。
放不放行由门禁（`PermissionMode` / `approval_required`）决定 —— 前端**不要**拿通道可用性当授权依据。

### 8.7 当前边界（如实，别在 UI 上过度承诺）

| 能力 | 状态 |
|---|---|
| 激活（内置 rootfs，离线） | ✅ 真机验证 |
| 沙箱内执行命令 + 流式输出 | ✅ 真机验证 |
| 命名挂载读写（`@workspace`） | ✅ 真机验证 |
| 只读挂载拒绝写入 | ✅ 单测 + 设备验证 |
| SAF 目录（`@pc_shared`） | ⚠️ 代码已实现，**真实授权流程未真机验证** |
| Shizuku / Root / 无线 ADB 通道 | ⚠️ 代码与单测有，**真机未验证**（Shizuku 未运行 / 设备无 root / 需 `adb pair`） |
| 沙箱内跑 `aapt2`/`javac`/`gradle` | ✅ 已验证（含签出 APK）；**AGP 完整构建未验证** |
| 工作区打通（`@userws` → `/opt/ws-real`，默认 workdir） | ✅ 2026-10-30 真机验证：文件工具写工作区 → 沙箱 `pwd=/opt/ws-real`、`ls/cat/wc -l` 正确、写回后文件工具可见；SAF 工作区 `workdir=/workspace` + 如实提示"两套 FS" |
| 边界加固（越权读全失败 / `--kill-on-exit` / 最小 bind / seccomp 评估） | ✅ 2026-10-30 真机验证：读 `/data/data/<pkg>/files`、`shared_prefs`、`sessions`、`memory`、`/proc/self/root`、`..` 穿越**全部 No such file**；正常 `echo/ls/date/tar` 未受影响；单测 83/83。**seccomp 不可行**（PRoot 依赖 ptrace），ADR-041。⚠️ **不得**对外宣称"内核级强隔离"——真实边界 = Android 应用沙箱 + PRoot 文件系统视图；T2 构建套件加固后**未复验** |

### 8.8 验收方式（前端自测）

```powershell
cd app
flutter test test\sandbox_service_test.dart      # 14 条，覆盖通道缺失/解码/流式/错误码
flutter analyze                                   # 期望 No issues found!
```

真机侧由后端负责（`--dart-define=SANDBOX_SELFTEST=true` 的守卫自检，release 不带）。
---

## N17 沙箱优先（2026-11-02 用户裁定 · 只增登记）

> **裁定**：产品目的**不是构建 APK、不是安卓专属功能**。用户拿智能体**改代码、处理工作、改文档**；
> **沙箱是主战场和工作台**；宿主 shell 可以很弱，只负责把沙箱产物交付给用户（力所能及、能用则用）；
> 没有现成工具就自写脚本（python 等）在沙箱跑。构建 APK 只是众多能力之一。
> 来源：2026-11-02 用户裁定（工作记录 `.docs/前端对接清单.md` §14，本机私有文件）。

对**提示词与工具描述**的影响（后端落码，wire 不变）：

1. `defaultSystemPrompt` 新增**主战场段**（`backend/lib/src/prompt/system_prompt.dart`）：
   - 沙箱就绪的宿主：改代码/跑脚本/处理文档**默认在沙箱完成**；没有现成工具 ⇒ 先 `apk add` 装，
     装不了**自己写脚本（python 等）在沙箱跑，不放弃任务**；宿主 shell 只做
     **交付产物**（放可见/可分享位置、导出）与**力所能及的系统查询**，能不用则不用、
     不确定先说清；**构建 APK 仅在用户明确要 APK 时才走那条路**。
   - ⚠️ **按 `hasSandbox` 分叉**：没接沙箱的宿主（CLI/测试替身）给**如实的短版**
     （"本环境没有沙箱执行面…"），**不说"默认在沙箱里完成"** —— 沿用 P1-③ 的
     "说事实不说反话"纪律。
2. `run_shell_command` 的 description 开头加**用途定位**：沙箱优先（工作台执行面）；
   宿主侧仅用于交付与力所能及的查询。**工具名、参数形状、事件流都不变** ⇒ wire 不变，
   **不触发真 Key 门禁**。
3. ⚠️ **基线提示词是本次有意的破坏性变更**：~~"不传 project ⇒ 提示词与旧版逐字节一致"~~
   （N15.5 旧句已过期）。产品口径变更优先于缓存前缀稳定；缓存多失效一次是可接受代价。
   门禁改为：**含沙箱优先关键句、不含 APK 中心表述**（`system_prompt_positioning_test` ⑤–⑧）。

### 验收

- `cd backend && dart analyze`（干净）+ `dart test`（全绿）
- 快照断言：⑤ 主战场关键句（主战场/自己写脚本/把沙箱产物交付给用户/力所能及的系统查询/能不用则不用/apk add）
  ⑥ 仅用户明确要 APK + 不含 APK 中心表述 ⑦ 缺工具链指引两种宿主都在 ⑧ 无沙箱宿主 ⇒ 短版如实
- 变异一组：删掉主战场段（改回旧句）⇒ ⑤⑥⑦ 红；还原后 sha256 一致（提交信息里报）
- **未真机验证**（本机无设备/无真 Key）：新提示词对真实模型行为的实际影响未验证

---

## N18 保活引导后端配套（2026-11-02 · 只增契约）

> `heracles/command` 只增 2 方法：`keepaliveStatus` 与 `oemGuide`（既有
> `requestIgnoreBatteryOptimizations` / `autostartGuide` / `processKilled` 全部不变）。
> 统一口径：**查不到就 false/null + note，不编数据**。

### N18.1 keepaliveStatus（聚合真实状态，只读）

| 入参 | 返回 |
|---|---|
| — | `{ok, foregroundServiceRunning: bool, batteryIgnored: bool, batteryNote: String?, autostart: {brand, path}?}` |

- `foregroundServiceRunning`：**Kotlin 侧真实查**（`AgentChatService.running` 静态位）；
  查不到/异常 ⇒ `false` + `batteryNote` 说明原因，**不编"在跑"**。
- `batteryIgnored`：`PowerManager.isIgnoringBatteryOptimizations(packageName)` **真实值**；
  读取异常 ⇒ `false` + `batteryNote`，不编。
- `batteryNote`：**口径差异必须写明** —— MIUI 的省电策略「无限制」**≠** 系统电池优化白名单
  （真机实测：MIUI 显示"无限制"但 `isIgnoringBatteryOptimizations=false`）。
  小米/Redmi 且已忽略时附这条提醒，防止用户以为"开了无限制就等于白名单"。
- `autostart`：当前品牌的自启动路径（同 `autostartGuide`；认不出的品牌给**通用兜底文案**，
  **不编具体路径**）。
- **Dart 侧**：`AgentBridge.keepaliveStatus()` → `KeepaliveStatus?`；**字段可空** ——
  宿主**没给的字段保持 null**（缺的不编）；`MissingPluginException`/`PlatformException` ⇒ `null`
  （整个状态不可用，UI 显示通用说明，**不编任何一项**）。

### N18.2 oemGuide(kind)（MIUI 保活三件套 + 各品牌路径，只给数据不跳转）

| 入参 | 返回 |
|---|---|
| `{kind: "autostart" \| "backgroundPopup" \| "lockScreenShow"}` | `{ok, brand, path}` / `{ok:false, error}` |

- 三类：**自启动 / 后台弹出界面 / 锁屏显示**（MIUI 保活三件套）。
- 每类给**品牌路径文案**；查不到的品牌给**通用兜底文案**（明说"本品牌没有公开统一入口"），
  **不编路径**。
- 未知 `kind`：宿主返回 `{ok:false, error}`；**Dart 侧先行拒绝**（`ArgumentError`，
  且**不调通道**）。
- 既有 `autostartGuide` **保留**（`oemGuide('autostart')` 的薄封装），旧调用方不变。
- **契约红线不变**：只引导，**不自动跳转**。

### N18.3 requestIgnoreBatteryOptimizations 三态（已在 `3cfe0af` 落码，此处补登记）

- `null` = 当前版本不支持（`MissingPluginException`，**不引导重试**）；
  `false` = 没生效（`PlatformException`/用户取消，可再试）；`true` = 已确认。
- 旧宿主上不许把"通道不存在"吞成 false —— 那会让用户反复重试一个不存在的方法。

### 验收

- `cd backend && dart analyze` 干净 + `dart test` 全绿
- Dart 契约测试：keepaliveStatus 三态（全有/部分缺/全缺，**缺的不编**）+
  MissingPlugin 区分；oemGuide 三类 + 未知 kind 拒绝（且通道零调用）
- 改 Kotlin ⇒ `flutter build apk --debug --target-platform android-arm64` 真编过
  （三件套判成功：`√ Built` + 产物 mtime + sha256）
- **未真机验证**：`AgentChatService.running` 实际值、MIUI 口径 note 的真机表现（无设备）

---

## N19 BotGateway · 第一批：QQ（OneBot 11）（V0.5，2026-11-03 · 只增契约）

> **手机侧现实约束（v1 范围）**：Bot 跑在 App 进程里，手机拨出到**局域网** NapCat（正向 WS）；
> reverse 监听进配置但**默认关**。不做：个人微信自动化；QQ/微信官方 Webhook（需公网回调 ⇒ 云中继，后置批次）。
> 参考实现：mario841859784/dsh-onebot（OneBot 11/NapCat、token fail-closed、去重、限流、审计）、
> xmanrui/dsh-im（渠道插件/凭据绑定/白名单 fail-closed）。

### N19.1 配置形状（token 不进配置文件）

```json
{
  "enabled": false,
  "transport": "forward",            // v1 仅 forward；reverse 进配置但默认关
  "reverseEnabled": false,
  "host": "192.168.x.x",             // 局域网 NapCat
  "port": 3001
}
```

**凭据（fail-closed，全部走 secure storage，不进配置/不进日志）**：
- `heracles.bot.qq.access_token` —— OneBot accessToken，**必填**；空 ⇒ 拒绝启动（`E_BOT_TOKEN_REQUIRED`）；
- `heracles.bot.qq.self_id` —— botQQ；**群聊触发 fail-closed 的依据**（未知 ⇒ 群聊不响应）；
- `heracles.bot.qq.admins` —— 管理员白名单（QQ 号列表），**空白名单 = 拒绝所有人**。

WS 握手：`ws://host:port`，token 走 **`Authorization: Bearer` 头**（不进 URL —— URL 会进日志）。

### N19.2 连接器状态机（五态，迁移表钉死）

```
unconfigured ──(配置齐全+enabled+token 非空)──▶ connecting
connecting ──(ws open + echo 0 回包)──▶ connected
connecting ──(token 空)──▶ failed(E_BOT_TOKEN_REQUIRED)   // 不发起连接
connecting ──(连接失败/超时)──▶ failed(原因) ──(退避到点)──▶ connecting
connected ──(断线)──▶ failed(原因) ──(退避到点)──▶ connecting   // 2026-11-03 补：真实断线路径
any ──(enabled=false / 用户停用)──▶ disabled
disabled / connected ──(stop)──▶ unconfigured
```

- 迁移只许沿表走；非法迁移抛 `StateError`（状态机单测钉死）。
- 重连退避：`base(2s) * 2^n`，封顶 `max(60s)`；**连接成功即重置**。

### N19.3 入站（OneBot 11 `message` 事件）

- 解析优先级：**段数组**（`message` 为 List）优先；字符串回退 **CQ 码**解析
  （`[CQ:at,qq=..]` / `[CQ:reply,id=..]` / 文本）。
- 归一为 `{messageId, chatType: private|group, peerId, senderId, text, isAtBot, isReplyToBot, ts}`。
- **触发 fail-closed**：私聊 ⇒ 响应；群聊 ⇒ 仅当（@bot 或 回复 bot 消息）**且 botQQ 已知**；
  botQQ 未知 ⇒ 丢弃 + 审计 `E_BOT_GROUP_TRIGGER_UNKNOWN`。
- **去重**：`message_id` 窗口 5 分钟 / 上限 2000 条（超限清最老）；窗口内重复 ⇒ 丢弃（不审计，防刷）。
- **白名单 fail-closed**：`senderId ∉ admins`（或名单为空）⇒ 丢弃 + 审计 `E_BOT_NOT_ALLOWED`。
- **排队**：App 离线/灭屏 ⇒ 入站排队（≤50，FIFO）；满 ⇒ 丢弃 + 审计 `E_BOT_QUEUE_FULL`；
  回前台 `drainQueued()` **按序**处理。

### N19.4 出站（文本回复）

- **Markdown 剥离为纯文本**（QQ 不渲染 MD）：去 `**`/`__`/`~~`/`` ` ``/行首 `#{1,6} `/
  行首 `- `（保留文字与链接 URL 文本）。
- **限流**（滑动窗口 60s，超限 ⇒ 丢弃 + 审计 `E_BOT_RATE_LIMITED`，不排队）：
  每会话回复 ≤10 条/分钟；主动写 ≤3 条/分钟（全局）。
- 发送失败（连接已断）⇒ 审计 `E_BOT_SEND_FAILED`。

### N19.5 审计 JSONL（脱敏）

行形状（一行一事件，追加写）：

```json
{"ts":1762000000000,"kind":"inbound|queued|dropped|sent|approval_denied|error",
 "chatType":"group","peerId":"123","senderId":"456","messageId":"789",
 "textLen":42,"code":"E_BOT_NOT_ALLOWED"}
```

- **正文原文与 token 永不入审计**（只记 `textLen`）；字段超长截断到 `ContractBot.auditMaxChars`。

### N19.6 会话绑定（QQ 会话 ↔ Heracles 会话）

- 派生规则：`bot/qq-<chatType>-<peerId>`（如 `bot/qq-private-12345`）。
- **稳定 + 合法文件名字符** ⇒ 重启可续同一 Heracles 会话；不做 hash（审计可读）。

### N19.7 ★ 审批红线

- Bot 触发的一切危险操作**走与 App 内完全相同的审批三态**（Allow/NeedsApproval/Deny）——
  同一个 `AskGate`/审批管道，**不因为消息来自 QQ 就降低门槛**。
- **手机未确认 ⇒ 拒绝并写历史**：审批未通过/未确认 ⇒ 回给 QQ 一条"该操作需要手机上确认，
  已拒绝"并写审计 `approval_denied`（含 reason code）。
- **手机离线/灭屏** ⇒ 消息排队（见 N19.3），回前台按序处理；**不许在无人值守时静默提权**。

### N19.8 错误码汇总

`E_BOT_TOKEN_REQUIRED` · `E_BOT_NOT_ALLOWED` · `E_BOT_GROUP_TRIGGER_UNKNOWN` ·
`E_BOT_RATE_LIMITED` · `E_BOT_QUEUE_FULL` · `E_BOT_SEND_FAILED`

### N19.9 验收

- `cd backend && dart analyze` 干净 + `dart test` 全绿
- 单测：状态机迁移（含非法迁移抛错）/ token 缺失拒启（且**不发起连接**）/ 去重窗口 /
  白名单 fail-closed（空名单拒所有人）/ 群聊触发 fail-closed / 段数组与 CQ 双解析 /
  限流（会话 + 主动写）/ 重连退避（指数封顶、成功重置）/ 排队与 drain / 审计脱敏
  （正文与 token 不出现）
- **真实 NapCat 无凭据 ⇒ 标"未验证"**（无局域网 NapCat 与 token）
## N20 Device shell command cancellation（2026-11-17）

`heracles/device` 的设备命令是一次性 RPC，但必须能随 Agent Run 取消：

- `exec.run({cmd,cwd?,timeoutMs,executionId})`：`executionId` 由 App 为每次调用生成，在原有 `{ok,code,stdout,stderr,timedOut,...}` 上只增 `cancelled`（bool）。正常/超时结果 `cancelled=false`；被取消时 `cancelled=true`、`timedOut=false`，不能把取消伪装成超时或命令退出码。
- `exec.cancel({executionId}) -> {ok,cancelled}`：只请求终止该 ID 对应的 `DeviceShell` 本次启动进程；未知/已完成 ID 返回 `cancelled=false`。重复取消幂等。禁止按 PID、进程名或包名扫描/终止其它设备进程。
- Kotlin 在收到 `exec.run` 时同步登记 ID，再启动异步执行；这样紧随其后的 cancel 不会落在“命令尚未登记”的窗口里。进程创建后绑定到该登记项；若登记项已收到取消，立即销毁新进程。
- Run 级 Dart 登记器记录本次 Run 的活跃 executionId。Run 取消/前台服务超时时逐个调用 `exec.cancel`，然后再取消模型请求；命令结束时注销 ID。每次 `exec.run` Future 无论成功、失败或 Dart 协程取消，都必须在 Kotlin `finally` 清理登记并销毁仍存活的直接进程。
- Activity 生命周期取消也要触发上述清理。进程死亡后已失去原生 RemoteProc 句柄，不承诺恢复时追杀脱离句柄的进程；该 Run 留在 interrupted，存在未完成 `tool_call` 时禁止续跑。
- `RemoteProc.destroy()` 的语义限于该 `exec.run` 启动并持有的直接远程进程；不声称能终止命令自行 daemonize/detach 的后代。支持的构建命令必须在其工具时限内响应，结果不确定时不得自动重放。

验收覆盖：Dart Run 取消逐个发送活跃 ID、完成后不再发送；Kotlin 未知 ID / 重复取消 / cancel 与 launch 竞态 / 正常完成与 timeout 区分 / Activity scope 取消后销毁直接进程；真实 Shizuku 与 Stellar 路由验证各自 `destroy()` 行为。当前实现状态以验收记录为准，契约先行不代表已验收。

## N21 表格确定性分析工具 `analyze_table`（2026-11-17 · 1.0 DATA-01）

> ⚠️ **wire 变更**：本工具会进入模型可见的 `tools` schema 数组 ⇒ 按仓库纪律，
> **未经真 Key 请求验证前不得宣称"模型侧已可用"**。当前只有本地假模型/
> 纯 Dart 单测证据（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `analyze_table` |
| 是否只读 | 是（不写文件；写报告仍走 `write_file` 的审批链） |
| 支持格式 | `.csv` / `.tsv` / `.txt`（UTF-8）/ `.xlsx`（按单元格引用对齐） |
| 必填参数 | `path`、`operation` ∈ `describe/aggregate/group_by/pivot/sort/top` |
| 可选参数 | `column`、`group_by`、`row_column`、`col_column`、`value_column`、`agg` ∈ `sum/mean/min/max/count/missing/distinct`、`desc`、`limit`、`sheet`（XLSX 1 起） |

**语义要点（都是"不猜"）**

- 数字由 `backend/lib/src/agent/table_data.dart` 的确定性代码计算，模型只解释结果；
- 空值计为缺失，**不参与** sum/mean/min/max；非数值单元格也排除并在输出里说明个数；
- 千分位 `1,234`、`NaN`、`Infinity` 一律不判为数字（避免悄悄改数值）；
- 非数值列做 sum/mean ⇒ **明确失败**，不返回 0 冒充结果；
- XLSX 只读 `<v>` 缓存值，不求值公式、不解析日期序列号；
- 超上限（`ContractTable.maxBytes/maxRows/maxColumns/maxCells`）**明确拒绝**，不静默截断；
- 输出超 `ContractTable.maxOutputChars` 截断并标注。
- `pivot`（交叉表，2026-11-17）：`row_column × col_column` 对 `value_column` 聚合；**无数据组合渲染 `—`（不是 0）**；行按合计降序、最多 `limit` 行；`合计`/`总计` 按**全部数据**计算，截断时明确标注。

**审批分类（2026-11-17 修正）**

`analyze_table` 与 `read_document` 都是**纯读**，已登记进 `_ApprovalHook._readOnly`：
`manual` / `workspaceAuto` 档**不触发审批**（与"读取/分析可自动执行"的产品裁定一致）。
fail-closed 的默认是"未登记 ⇒ 要审批"，所以曾漏登记导致读表格/读文档弹审批；
现由 `approval_hook_test.dart` 的两条 e2e 钉住（变异：移出白名单 ⇒ 两例变红）。

**验收现状**

- E1 已过：`backend/test/table_data_test.dart`（14）+ `backend/test/data_tools_test.dart`（7）；
- 未验证：真 Key 下模型能否正确选择该工具/填参数（E4）；真实用户表格（E3）。

## N22 文档生成工具 `write_document`（2026-11-17 · 1.0 DOC-01）

> ⚠️ **两处 wire 变更**：① 模型可见 `tools` 新增 `write_document`；② 宿主能力
> 新增 `WorkspaceCapability.writeBytes`（带默认实现，老宿主不改也能编译，
> 但**只有实现了才能真正生成 DOCX**）。真 Key 与真机验证前只算本地验证（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `write_document` |
| 写操作 | **是** —— 已登记 `_workspaceMutating`：`manual` 档必须审批，`workspaceAuto` 档作为工作区内写自动执行，`fullAccess` 放行 |
| 支持输出 | 仅 `.docx`（Markdown/CSV 等文本走 `write_file`） |
| 参数 | `path`（.docx）、`blocks`（`heading/paragraph/bullets/table` 数组） |
| 生成器 | `backend/lib/src/agent/document_write.dart`（zip store + CRC32 + OOXML：document/styles/rels/content-types） |

**明确不支持（如实告知，不假装）**：图片、页眉页脚、脚注、目录、复杂版式/主题、
公式与批注；这类需求必须说明限制，不能承诺"和 Word 里做的一样"。

**验收现状（E1）**

- `backend/test/document_write_test.dart` 7 条：生成→用 `read_document` **回读**文本一致、
  必需 OOXML 部件齐全、XML 特殊字符转义/还原、空内容拒绝、工具写入路径与回读、
  非 .docx 拒绝、未知 block 类型报错。
- `approval_hook_test.dart` 两条：`manual` 拒绝 ⇒ 不写文件；`workspaceAuto` ⇒ 自动执行。
- **未验证**：真实 Word/WPS 打开与版式效果、真机 SAF 工作区写入、真 Key 下的模型选择（E3/E4）。
- **App 接线（E2）**：`app/test/device_write_bytes_test.dart` 4 条钉住 `fs.writeBytes` 方法名、`Uint8List` 参数、失败透传与空/越界拦截（变异：改错方法名 ⇒ 红）。

## N23 `read_document` 的 XLSX 读取改为按单元格引用对齐（2026-11-17）

**背景（真实缺陷）**：旧实现只把存在的 `<c>` 依次塞进一行 —— 中间缺一个单元格，
**后面所有列都左移**，用户看到的数据与表头对不上（"数据分析几乎没用"的一个根因）。

**改动（只影响 xlsx 输出文本，工具名/参数不变）**

- 每张表输出 `=== 表 N（R 行 × C 列）===`，随后是**表头行**与对齐的数据行（TAB 分隔）。
- 空单元格保留占位（TAB 之间为空），不再压缩列。
- 表头空缺列命名 `col_K`（与 `analyze_table` 同规则）。
- 空表跳过；全部为空 ⇒ 明确失败（不返回空成功）。
- 实现改为复用 `TableData.parseXlsx`；共享 zip/XML 工具抽到 `ooxml_zip.dart`
  （`document_read.dart` 继续 `export` 旧名字，调用方无需改）。

**验收**：`backend/test/document_read_test.dart` ⑧ 稀疏单元格用例（表头必须占满 3 列、
金额仍在第 3 列）。变异：把行渲染改成"过滤空单元格" ⇒ ⑧ 变红，还原后 9/9 绿。

**边界**：仍只读 `<v>` 缓存值，不求值公式、不解析日期序列号；pptx/docx/pdf 未变。

## N24 研究报告工具 `write_research_report`（2026-11-17 · 1.0 RESEARCH-01）

> ⚠️ wire 变更：新增模型可见工具；真 Key 与真机验证前只算本地验证（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `write_research_report` |
| 写操作 | **是** —— 登记 `_workspaceMutating`：manual 必须审批，workspaceAuto 自动，fullAccess 放行 |
| 输出 | 仅 `.md`（其余格式走 `write_file`） |
| 参数 | `path/title/question/findings[]`（必填）、`conflicts[]`、`next_steps[]` |

**架构级约束（不是提示词建议）**

- **每条结论必须带 ≥1 个非空 `url` 来源**，否则整份拒绝生成——不允许"无出处的事实"；
- 冲突（`conflicts`）中的每个立场同样必须带来源；
- 来源按 URL 去重统一编号 `[S#]`，文末列出清单（标题/访问时间/引用片段）；
- 报告开头固定声明"**来源未独立验证**"，不把"抓过网页"说成"验证了事实"；
- 置信度只接受 `high/medium/low`，其它值按 `medium` 并在文中标注原值。

**明确不做**：不抓取、不校验 URL 可达性、不判断结论真假（这些属网络层/用户判断）。

**验收（E1）**：`backend/test/research_report_test.dart` 8 条（去重编号、无 url 拒绝、空标题/空结论报错、
冲突带来源与"未解决"、工具写盘、缺 sources 不落文件、非 .md 拒绝、Agent 工具清单含该工具）；
`approval_hook_test.dart` 两条（manual 必须问、workspaceAuto 不问）。

## N25 批量文件操作预检 `preview_file_ops`（2026-11-17 · 1.0 FILE-01）

> wire 变更：新增模型可见工具（只读）。真 Key/真机验证前只算本地证据（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `preview_file_ops` |
| 是否只读 | **是** —— 已登记 `_readOnly`（manual/workspaceAuto 均免审批）；**不执行任何写操作** |
| 参数 | `ops: [{from, to}]`（工作区相对路径），上限 `ContractFileOps.maxOps = 500` |
| 执行路径 | 仍走既有 `move_path`（破坏性，逐条审批） |

**预检项（阻断 = 不允许执行）**

- 源不存在；
- 目标已存在（会覆盖）；
- 源与目标相同（无意义）；
- 多个操作写同一目标（目标重复）；
- 路径越界（绝对路径 / 包含 `..`）。
- **警告**：链式改名（前一项目标 = 后一项源）——顺序执行会冲突，需拆开或调整顺序。

**输出**：`数量 + 阻断/警告统计 + 结论（通过 ⇒ 提示用 move_path；有阻断 ⇒ 明确"不要执行"）+ 逐条 markdown 表`。

**验收（E1）**：`backend/test/file_ops_test.dart` 11 条（规划器 7 + 工具 3 + 装配防漏 1）；
`approval_hook_test.dart` 一条（manual 档免审批）。变异：把该工具移出 `_readOnly` ⇒ 免审批用例变红。

## N26 分析→报告 `write_data_report`（2026-11-17 · 1.0 DATA-01 收口）

> wire 变更：新增模型可见工具。真 Key/真机验证前只算本地证据（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `write_data_report` |
| 写操作 | **是** —— 登记 `_workspaceMutating`（manual 要批 / workspaceAuto 自动 / fullAccess 放行） |
| 输出 | `.md` 或 `.docx` |
| 参数 | `path`、`title`、`table_path`（csv/tsv/txt/xlsx）、`sheet?`、`sections[]`（`describe/aggregate/group_by/pivot`） |
| 计算 | 全在 `table_data.dart`（与 `analyze_table` 同一实现）；报告由 `data_report.dart` 渲染 |
| 文档渲染 | DOCX 复用 `document_write.dart`；Markdown 由同一份 `DocBlock` 列表渲染 |

**为什么需要它**：`analyze_table` 只把数字回给模型，模型再手抄进报告就会抄错。
本工具让**代码直接把数字写进产物**，模型只负责选择小节与标题 —— 消除转录风险。

**语义**：缺 column/value_column 等必要参数 ⇒ 明确失败；非法小节类型 ⇒ 失败且不落盘；
输出扩展名非 `.md/.docx` ⇒ 拒绝。

**验收（E1）**：`backend/test/data_report_test.dart` 7 条（Markdown 数值、DOCX 回读、md/docx 写盘、
非法小节、非法扩展名、Agent 装配）；`approval_hook_test.dart` 2 条（manual 必须问、workspaceAuto 不问）。
变异：把工具名从 `_workspaceMutating` 移除 ⇒ workspaceAuto 用例变红。

## N27 会话导出 `export_session_markdown`（2026-11-17 · 1.0 SHARE-01）

> wire 变更：新增模型可见工具。真 Key/真机验证前只算本地证据（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `export_session_markdown` |
| 写操作 | **是** —— 登记 `_workspaceMutating`（manual 要批 / workspaceAuto 自动 / fullAccess 放行） |
| 参数 | `source_path`（会话 JSONL 相对路径）、`path`（导出 `.md`）、`title?` |
| 渲染 | `user/assistant/tool_call/tool/plan/run_stopped/changes/system` → Markdown；`session_usage` 等内部行**跳过并计数** |
| **脱敏** | `sk-…`、`Bearer …`、`api_key=…`/`token=…` 一律替换为 `前缀+***`；导出件首行声明“已自动脱敏” |
| 失败 | 源为空 / 目标非 `.md` ⇒ 明确失败且不写文件 |

**边界（如实）**：只导出会话正文与工具痕迹；工具结果里的私密路径/业务数据不会自动打码 ——
导出件首行已提示“分享前自行确认”。不提供 JSON 原始格式导出。

**验收（E1）**：`backend/test/session_export_test.dart` 6 条（行映射与计数、脱敏、
md 写盘、非 md 拒绝、空源失败、Agent 装配）+ `approval_hook_test.dart` 2 条（manual 必问、workspaceAuto 不问）。
变异：把工具名改掉（脱离 `_workspaceMutating`）⇒ workspaceAuto 用例变红。

## N28 工具表上下文预算 + 别名描述精简（2026-11-17）

**实测（2026-11-17，`toolsForTest()` 全量）**：72 个工具（含别名），
描述合计 11,227 → **5,812** 字符，Schema 20,688 字符，总计 **31,915 → 26,500** 字符（−17%）。

**改动**：别名（`Read/Write/Exec/Bash/Shell/…` 27 个）**不再复制**正式工具的长描述，
改为一句 `别名 \`X\` → \`正式名\`（参数与正式工具完全相同）`；**schema 仍完整复制**
（模型要靠它填参数）。别名名与执行体不变，旧写法照常可用。

**门禁**：`backend/test/tools_budget_test.dart`
- 描述+Schema 总量 ≤ 30,000 字符；
- 工具数（含别名）≤ 80；
- 单工具描述 ≤ 900 字符；
- **别名描述 ≤ 60 字符**（防止再把长文案复制回来）。

变异：把别名描述改回 `canonical.description` ⇒ 两条用例同时变红（总量超限 + 别名过长）。

## N29 表格数据源支持 JSON（2026-11-17 · DATA-01）

`analyze_table` 与 `write_data_report` 的 `table_path` 新增 **`.json`**：

- 接受**对象数组** `[{"a":1,"b":2}, …]`，列 = 所有对象键的并集（按首次出现顺序），缺键为空串；
- 也接受 `{"rows": [...]}` 包裹形状（常见导出）；
- 嵌套对象/数组**序列化为 JSON 文本**（不猜怎么展开成多列）；`null` ⇒ 空串；数字/布尔保持原样；
- 非数组、空数组、混入非对象 ⇒ 明确报错（不静默跳过）。

验收：`backend/test/table_data_test.dart` ⑲–㉓（并集/缺键、嵌套序列化、rows 包裹、四种错误、`parseTableFile` 认扩展名）。
变异：列只取第一行 ⇒ ⑲ 变红。工具层无需新参数 —— 仍是 `table_path`。

**实现要点（2026-11-17 修正）**：会话必须用 `readBytes` 读**原始字节**再 UTF-8 解码 ——
能力层的 `read()` 返回的是**带行号前缀**的文本（`   12| {...}`），按行 `jsonDecode` 会全部失败。
`session_export_test` 的假工作区特意让 `read()` 返回行号文本，并断言 `readCalls == 0`，防止再退回。

## N30 自动化触发时间协议（2026-11-17 · AUTO-01）

`automationSave` 的 `tasks` JSON 现在由 Dart **补齐 `nextRunAtsMs`（未来 5 次）**：

- cron 走 backend `nextCronTime`（唯一实现）；非法 ⇒ `cronError` + 空数组；
- interval 同样写 5 次，Kotlin 仍保留旧周期闹钟回落；
- Kotlin 按时间戳注册一次性闹钟（`setAndAllowWhileIdle`），**过期只补一次**；
- `cancelAll` 覆盖基础 id 与 8 个槽位。

离线最多 5 次触发，回前台续排。真机行为未验（E3）。

## N31 表格行过滤 `analyze_table` · `operation=filter`（2026-11-17）

| 项 | 内容 |
|---|---|
| 新增操作 | `filter`（同一工具，无新增工具名） |
| 参数 | `column`、`where_op` ∈ `= != > >= < <= contains`（默认 `=`）、`where_value` |
| 数量语义 | 输出固定写 `命中 M / 共 N 行`，只列匹配行（超过 `limit` 时明说还有多少未显示） |

**语义（不猜）**：`> >= < <=` **只对能解析为数字的单元格生效**——非数字行一律不匹配（不把"日期"当数字比）；
`= !=` 按去空白字符串比较；`contains` 忽略大小写；非法操作符/列不存在 ⇒ 明确报错。

验收：`table_data_test` ㉔–㉗（数值只认数字行、字符串相等/contains、非数字列比较 0 行、非法 op/列报错）+
`data_tools_test` ⑩（命中数与只显示匹配行）。变异：把 `>` 改成恒真 ⇒ 两处用例同时变红。

## N32 分析→成表 `write_table`（2026-11-17 · DATA-01 收尾）

> wire 变更：新增模型可见工具（现共 **73 个**含 27 别名）。真 Key/真机验证前只算本地证据（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `write_table` |
| 写操作 | **是** —— 登记 `_workspaceMutating`（manual 要批 / workspaceAuto 自动 / fullAccess 放行） |
| 输出 | `.csv` / `.tsv` / `.xlsx`（其它扩展名明确拒绝） |
| 参数 | `path`、`table_path`（csv/tsv/txt/json/xlsx）、`operation`（describe/aggregate/group_by/pivot/filter/sort/top）、`column`、`group_by`、`row_column`、`col_column`、`value_column`、`where_op`、`where_value`、`agg`、`desc`、`limit`、`sheet`、`sheet_name` |
| 计算 | 与 `analyze_table` **同一实现**（`table_data.dart`）；结果表由 `computeResultTable` 产出 |
| 序列化 | `table_write.dart`：CSV 按 RFC4180 加引号；XLSX 写 `inlineStr` 文本 + `<v>` 数字，列引用按坐标生成 |
| 不猜 | 只有"写成数字再读回字符串完全相同"的单元格才写成数字（`007`、`1.20` 保持文本）；空单元格不写也不写 0 |
| 上限 | 结果行数 > `ContractTable.maxRows`（200000）⇒ 明确失败并提示先筛选 |

验收（E1）：`backend/test/table_write_test.dart` 10 条（CSV 引号规则、TSV、XLSX 回读对齐、AA 以后的列引用、
OOXML 部件、工作表名转义、group_by→xlsx 回读、filter→csv 只写命中行、扩展名拒绝、无工作区失败）。

## N33 批量文件操作执行 `apply_file_ops`（2026-11-17 · FILE-01）

> wire 变更：新增模型可见工具（现共 **74 个**含 27 别名）。真 Key/真机验证前只算本地证据（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `apply_file_ops` |
| 写操作 | **是**，且登记 `_destructive`（manual / workspaceAuto 两档都要审批；fullAccess 放行） |
| 参数 | `ops`：`[{from, to}]`（相对工作区）；单次上限 `ContractFileOps.maxOps` |
| 前置校验 | 复用 `planFileOps`：源存在、目标不存在、目标不重复、不越界、链式冲突；**任一条不合法 ⇒ 一条都不执行** |
| 执行 | 逐条 `WorkspaceCapability.move` |
| 失败语义 | 中途失败 ⇒ **逆序回滚已完成项**，如实报告 `已回滚 N/M`；回滚也失败 ⇒ 明写"需要人工核对"，不假装干净 |
| 与预检的关系 | `preview_file_ops`（只读）→ `apply_file_ops`（执行）；两者共用同一份规划逻辑 |

**为什么单独做一个工具而不是让模型连调 `move_path`**：一次模型轮次里逐条调 `move_path` 无法保证
"全批次要么都成立、要么都不动"，也无法在失败时回滚已完成的项 —— 中途停下会留下半套改名，用户很难收拾。

验收（E1）：`backend/test/file_ops_test.dart` ⑫–⑯（全合法逐条执行、一条不合法全不执行、中途失败逆序回滚、
回滚失败要求人工核对、两档都要审批）。变异：把回滚循环改成空集合 ⇒ ⑭⑮ 同时变红。

## N34 生成演示文稿 `write_pptx`（2026-11-17 · DOC-01）

> wire 变更：新增模型可见工具（现共 **75 个**含 27 别名）。真 Key/真机验证前只算本地证据（E1）。

| 项 | 内容 |
|---|---|
| 工具名 | `write_pptx` |
| 写操作 | **是** —— 登记 `_workspaceMutating`（manual 要批 / workspaceAuto 自动 / fullAccess 放行） |
| 输出 | `.pptx`（其它扩展名明确拒绝） |
| 参数 | `path`、`slides[]` = `{title, bullets[]}`；`bullets` 项为 `{text, level?}`（也接受纯字符串） |
| 结构 | `[Content_Types].xml` + `ppt/presentation.xml` + `slideMasters/slideMaster1` + `slideLayouts/slideLayout1` + `slides/slideN`（各自带 rels） |
| 文本 | 全部走 `<a:t>`；XML 特殊字符转义 ⇒ 与 `document_read._readPptx` 同一口径，**生成后可回读** |
| 边界 | **只做纯文字页**（标题 + 项目符号，最多 4 级缩进）；图片/图表/主题模板/动画/备注页**不做**；空要点页写「（本页无要点）」而不是空白 |
| 拒绝 | 空 `slides`、某页标题为空 ⇒ 明确失败（不生成打不开的空壳包） |

**已知未验**：真实 PowerPoint / WPS 打开与版式（E3）。本工具保证的是"结构完整 + 自读回一致"。

验收（E1）：`backend/test/pptx_write_test.dart` 9 条（两页回读与页号、OOXML 部件齐全、XML 转义、空 slides/无标题拒绝、
空要点页占位、工具端到端落盘回读、扩展名拒绝、装配防漏）。变异：把要点循环改成空集合 ⇒ ①③⑥ 变红。

## N35 两表关联 `join_tables` / `write_table(operation=join)`（2026-11-17 · DATA-01）

> wire 变更：新增模型可见工具 `join_tables`（现共 **76 个**含 27 别名），并给 `write_table` 增加 `join` 动作。
> 真 Key/真机验证前只算本地证据（E1）。

| 项 | 内容 |
|---|---|
| 只读预览 | `join_tables`：`left_path`/`right_path`/`left_key`/`right_key`/`how`/`select?limit?left_sheet?right_sheet?；**不改文件**（登记 `_readOnly`） |
| 落盘 | `write_table(operation='join')`：额外 `right_table_path`/`left_key`/`right_key`/`how`/`select`；复用 `table_write.dart` 写 csv/tsv/xlsx |
| 语义 | `how` ∈ inner（默认）/left/right/full；**空 key 永不匹配**（与 SQL NULL 一致，建索引时就排除）；**重复 key 展开成笛卡尔积**，并单独报 `unmatchedLeft/unmatchedRight` |
| 列名 | 左表原样；右表一律 `right.` 前缀（重名也不歧义）；`select` 按**输出列名**筛选，未知列⇒报错 |
| 未匹配填充 | `left/right/full` 下缺失的一侧填**空串**（不是 0、不是 null） |
| 守卫 | 结果行数 > `ContractTable.maxRows` ⇒ 明确失败；缺 `right_table_path` ⇒ 明确失败且不写文件 |

验收（E1）：`backend/test/join_tables_test.dart` 11 条（inner 前缀与未匹配计数、空 key 不匹配、重复 key 展开、
left/right/full 填空串、select 顺序与未知列报错、关联列不存在/how 非法报错、预览只读、write_table(join) 落盘回读、
缺右表失败、装配防漏）。变异：**建索引时不排除空 key** ⇒ 第②条立刻变红（已实测）。

**工具预算**：加完新工具后总字符一度到 30,691（超 30,000 上限）⇒ 压缩了 `analyze_table`/`write_data_report`/
`write_research_report`/`write_pptx`/`write_document`/`write_table` 的描述，并去掉 `write_table` 里两个有默认值的
参数广告（代码仍支持），现为 **30,046**（门禁 ≤30,000 通过）。

## N36 手机界面观察与操作 `phone_ui`（2026-11-17 · DEVICE-01 第一片）

> wire 变更：新增模型可见工具（现共 **77 个**含 27 别名）。**真机行为未验（E3）**，本地只算 E1。

| 项 | 内容 |
|---|---|
| 工具名 | `phone_ui` |
| 动作 | `observe`（看界面）/ `tap`（文字/`contains`/`id`/`index`/坐标）/ `type`（仅 ASCII）/ `swipe` / `key` / `back` |
| 底座 | `uiautomator dump` + `input ...`（**手机 shell**）；解析与命令生成在 `ui_automation.dart`（纯逻辑） |
| 审批 | 登记 `_deviceUi`：manual 与 workspaceAuto 两档都要批；fullAccess 放行；风险文案点明真实副作用（下单/发消息/付款） |
| 定位 | 精确文字 / 包含 / `resource-id`（可只给后半段）/ 节点序号；多命中取**面积最小**（最内层），同尺寸多命中 ⇒ 报错要 id/index |
| 不猜 | 找不到 ⇒ 报错并列出当前可见文字；命中但 `clickable=false` ⇒ 报错并给区域；`input text` 只吃 ASCII ⇒ 非 ASCII **明确拒绝** |
| 观察上限 | dump 渲染文本上限 `kUiObserveMaxChars`=6000 字符（超出截断并标注） |

### 路由（同批修复）

`decideSurface` 的命令白名单补入 **`uiautomator`** 与 **`ime`**：此前 `uiautomator dump` 会被送进沙箱
（沙箱里既没这个二进制、也没有真实窗口）⇒ 模型永远「看不见界面」。现在读屏/点屏/输入法命令一律落**手机 shell**。

验收（E1）：`backend/test/phone_ui_test.dart` 16 条 + `sandbox_surface_matrix_test` ④b（uiautomator/input/ime/screencap 路由）。
变异：把 `resolveUiTarget` 的可点过滤去掉 ⇒ 第⑤条（命中但不可点要报错）立刻变红。

**未验（E3）**：真机上的 dump 耗时/锁屏/系统弹窗干扰、`input tap` 的坐标精度（刘海/手势区）、Shizuku 与 Stellar 两种通道。

## N37 报告配图 `write_data_report` · `sections[].chart`（2026-11-18 · DATA-01）

> wire 变更：`write_data_report` 的 `sections[]` 新增可选 `chart`（无新工具名）。真机/真 Key 未验（E1）。

| 项 | 内容 |
|---|---|
| 取值 | `bar` / `line` / `pie`（其它取值 ⇒ **立刻报错**，不会静默跳过） |
| 适用范围 | 只有 `group_by` / `pivot` 有「标签 → 数值」形状；`describe`/`aggregate` 即使给了 chart 也**不画**（不硬凑） |
| 产物 | 每节一张 `<报告名>.<节号>.<kind>.svg`，与报告同目录；报告正文里插一行 `![图表](<文件名>)` |
| 格式 | SVG（纯文本）。理由：`<text>` 由渲染器用系统字体排版 ⇒ **中文标签天然正确**，文件几 KB，可被工具回读校验；PNG 要自栅格化文字/CJK 嵌字体 |
| 不猜 | 空点 / 点超 200 / 全 NaN ⇒ 抛错；PDF 无关；饼图只画正值，≤0 的点跳过并在图上注明跳过数量 |
| DOCX | 图片行在 `.docx` 里会变成一行纯文本（**内嵌图片未实现，不假装**）；`.md` 里就是标准的 Markdown 图片语法 |

验收（E1）：`backend/test/chart_test.dart` 8 条（柱/线/饼的内容与数量、边界拒绝、XML 转义、工具层落盘+引用、未知 chart 报错且不写报告、不要求图时不多写文件）。
变异：把报告里的图片段落改成永不添加 ⇒ 第⑥条（md 必须含图片引用）立刻变红。

### N20 手机接管与悬浮小岛（2026-11-19 · 契约冻结）

> 目标：Heracles 在用户明确发起任务后，通过无障碍服务观察并操作任意 App；
> 切到后台时仍保持当前 Run，并以顶部悬浮小岛提供回跳和状态查看。
> 首次使用需用户手动开启无障碍服务；此后任务执行不再逐步要求点击批准。

#### N20.1 通道方法

| 方法 | 参数 | 返回 |
|---|---|---|
| `phone.status` | 无 | `{ok, serviceEnabled, connected, foregroundPackage, windowTitle, islandVisible, takeoverPaused}` |
| `phone.observe` | 无 | `{ok, xml, package, windowTitle, nodeCount, capturedAt}`；`xml` 形状与 `uiautomator dump` 兼容 |
| `phone.act` | `action`, `x/y/x2/y2`, `text`, `ms` | `{ok, action, message}` |
| `phone.launchApp` | `target` | `{ok, package, label, activity}` |
| `phone.island.show` | `sessionId`, `workspacePath`, `text` | `{ok, visible}` |
| `phone.island.update` | `text` | `{ok, visible}` |
| `phone.island.hide` | 无 | `{ok, visible:false}` |
| `phone.island.gate` | `gateId`, `kind`(`approval`\|`ask`), `title`, `options:[{value,label}]` | `{ok, shown}` |
| `phone.island.gate.clear` | 无 | `{ok, cleared}` |

> **`phone.island.gate`（2026-11-23 用户裁定：确认/提问在小岛上直接完成）**
> 把小岛的展开面板切换成「待决策卡」：一行标题 + 一排选项按钮。用户点选后
> 原生经 `heracles/command` 的 `islandAction` 回传
> `{action:"gateDecision", gateId, value, sessionId, workspacePath}`，
> Dart 侧路由到 `replyApproval`（`value` ∈ `once`/`always`/`deny`）或
> `replyAsk`（`gateId`=题目 id，`value`=选项 label）。`gateId` 为空 ⇒ 拒绝。
> 文案纪律同岛屿状态：**不复述密码/验证码/聊天正文**。多题或需要自由文本的提问
> 不上岛（小岛没有键盘），仍回 App 作答。

`phone.act.action` 的首版枚举：`tap / long_press / type / swipe / back / home / recents / wait`。
坐标均为当前物理屏幕坐标；`type` 通过 `ACTION_SET_TEXT` 支持 Unicode，不再受
`adb input text` 的 ASCII 限制。找不到活动窗口、无障碍服务未启用、目标 App 不存在时
必须返回结构化失败，不得假装成功。

#### N20.2 执行与审批语义

- `phone_ui` 在手机无障碍能力可用时优先走 `phone.*`；否则回落现有
  `uiautomator + input` shell 路径。
- 用户在初始请求中明确要求执行某任务，即为本轮操作授权；`fullAccess`
  档位下不逐点击批准。支付、系统权限修改、验证码/密码输入等高风险界面必须暂停并向用户说明。
- 每次动作必须重新观察后才可继续；动作结果不能作为界面状态真相。
- `phone.observe` 的 XML 必须限制节点数和文本长度，防止大页面撑爆模型上下文。

#### N20.3 悬浮小岛

- 由无障碍服务创建 `TYPE_ACCESSIBILITY_OVERLAY`，不额外申请 `SYSTEM_ALERT_WINDOW`。
- 仅在存在活动 Run 且 Heracles 不在前台时显示；Run 结束、取消、失败时先在后台
  展示终态约 1.2 秒再隐藏；用户退出自动操控时立即隐藏。
- 点击小岛通过 `heracles_notify_session` / `heracles_notify_workspace` 回到当前会话。
- 小岛不持有会话正文，不记录密码、验证码或输入内容。
- 点击收起态后，同一个悬浮表面平滑展开为圆角控制卡；卡内提供
  `自行接管` / `归还控制权`、`退出自动操控`、`返回 Heracles` 三个明确入口。
- `自行接管` 会暂停后续 `phone.observe`、`phone.act`、`phone.launchApp`，
  用户可手动操作当前 App；`归还控制权` 从暂停点继续。
- `退出自动操控` 同时隐藏小岛并取消当前 Run；Native → Dart 通过
  `heracles/command` 的 `islandAction` 方法发送
  `{action: takeover|resume|exit, sessionId, workspacePath}`。
- 小岛状态文案使用 `等待中…` / `处理中…` / `已完成…` / `执行失败…` /
  `已停止…`，不得包含用户输入正文、密码或验证码。

#### N20.4 错误码

| code | 含义 |
|---|---|
| `E_PHONE_NO_SERVICE` | 无障碍服务未启用或未连接 |
| `E_PHONE_NO_WINDOW` | 当前没有可读活动窗口 |
| `E_PHONE_BAD_ARG` | 动作或参数不合法 |
| `E_PHONE_APP_NOT_FOUND` | 按名称/包名找不到可启动 App |
| `E_PHONE_ACTION_FAILED` | 原生无障碍动作返回失败 |
| `E_PHONE_AUTOMATION_EXITED` | 用户已从小岛退出自动操控 |

---

## `heracles/wireless_adb` — 无线 ADB（开发者选项 → 无线调试）

> 2026-12-04 新增（用户：「无线调试 adb 没有做适配……通过配对码配对直接对手机调试」）。
> Kotlin 实现：`app/android/app/src/main/kotlin/com/theohowie/heracles/bridge/WirelessAdbBridge.kt`；
> Dart 封装：`app/lib/services/wireless_adb_service.dart`；页面：`app/lib/screens/wireless_adb_screen.dart`。

**原理**：APK 打包静态 aarch64 `adb`（`jniLibs/arm64-v8a/libadb.so`，Apache-2.0），
运行时从 `nativeLibraryDir` 执行；`HOME` 指向 App 私有目录（adbkey），
`ADB_MDNS=0`，adb server 用独立端口 `5038`。

| 方法 | 参数 | 返回 |
|---|---|---|
| `status` | — | `{ok, binaryReady, binaryPath, paired, host, port, reachable, serverPort}` |
| `selfTest` | — | `{ok, output}`（跑 `adb version`，证明二进制可执行） |
| `pair` | `{host, pairPort, pairingCode}` | `{ok, output, error}`；成功 = adb 输出含 `Successfully paired` |
| `connect` | `{host, port}` | `{ok, output, host, port, error}`；成功 = 输出含 `connected to` |
| `disconnect` | — | `{ok, output}` |
| `run` | `{command, timeoutMs?}` | `{ok, output, exitCode, timedOut}`（先 connect 再 `-s host:port shell`） |
| `openAboutPhone` | — | `{ok, error?}`：打开系统「关于手机」（开发者模式入口） |
| `openDeveloperOptions` | — | `{ok, error?}`：打开系统「开发者选项」 |
| `openWirelessDebugging` | — | `{ok, error?}`：优先直达「无线调试」页；ROM 不支持该 Activity 时退到开发者选项 |
| `startPairingNotification` | — | `{ok, error?}`：启动前台服务，发现配对端口后发带 RemoteInput 的通知，让用户**在通知里只填配对码**；配对/连接端口由 mDNS（`_adb-tls-pairing._tcp` / `_adb-tls-connect._tcp`）自动发现，host 固定 `127.0.0.1` |
| `cancelPairingNotification` | — | `{ok}`：收掉配对通知并停止 mDNS 发现 |

**通知内配对**（2026-12-04，用户要求「像 Shizuku 一样直接弹通知输入配对码」）：
`startPairingNotification` 启动 `WirelessPairingService`（前台服务）：先用
`NsdManager` 发现配对/连接端口；**发现配对端口后**才把通知换成带 RemoteInput
的「输入配对码」（与 Shizuku 的交互一致），用户提交后由服务调同一个
`pair` / `connect` 链路，结果写回通知。通知不可用（未授权
`POST_NOTIFICATIONS` / 总开关关闭）时返回失败，不假装发出。

**与设备 shell 的关系**：`DeviceShellManager.requestPermissionAndRun` 在
Stellar / Shizuku 都不可用时，若无线 ADB 已配置 host+port，则兜底走这条通道
（`DeviceShell` 的 `exec.run` 因此可用）。状态全部来自真实 adb 进程输出/持久化标记，
不伪造已配对/已连接。

### `heracles/device` 新增：执行路由与自检（2026-12-04）

用于回答「连上 Shizuku / Stellar 有什么用」——只报真实状态，并真跑一条只读命令：

| 方法 | 参数 | 返回 |
|---|---|---|
| `shell.route` | — | `{ok, route: STELLAR\|SHIZUKU\|WIRELESS_ADB\|NONE, label, available, stellarAvailable, stellarGranted, stellarUid, shizukuPing, shizukuGranted, shizukuPreV11, wirelessConfigured}` |
| `shell.selfTest` | — | 同 `exec.run` 的 `{ok, code, stdout, stderr, timedOut}`，另加 `routeLabel` / `available`；命令固定为 `id; getprop ro.product.model` |

实现：`DeviceShellManager.routeSnapshot()` + `DeviceChannel` 的 `shell.*` 分支。
真机实测路由 `Stellar · ADB` 时输出 `uid=2000(shell) … exit=0`。

### `heracles/device` 新增：全局 Agent 档案（2026-12-04）

用户要求「AGENTS.md 和 SOUL.md 自动生成在根目录，不受工作区限制，
为任意工作区可以用」：

| 方法 | 参数 | 返回 |
|---|---|---|
| `agent.root` | — | `{ok, root, agentsPath, soulPath}`：`root` = App 私有 `filesDir`；首次调用时若 `AGENTS.md` / `SOUL.md` 不存在则写入模板（已存在不动） |

- 路径一律是**绝对 POSIX 路径**，Dart 侧继续用 `fs.readText` / `fs.writeText` 读写；
  传相对路径会被 `DeviceFs.normalize` 拒绝（历史坑）。
- 注入：`local_agent` 每次 run 先调 `agent.root`，把全局 `AGENTS.md` / `SOUL.md`
  注入 `systemPrompts`；工作区里另有的 `AGENTS.md` / `SOUL.md` 作为项目级补充
  再注入一段。两段都有长度上限（`ContractWorkspace.constitutionMaxChars`），
  超限截断并在提示里说明。
- 设置页「Agent 档案」直接展示/编辑这两份全局文件 + 当前工作区的 `MEMORY.md`；
  没有选工作区时全局两份仍可读可改。
- App 启动时（`main()`）best-effort 调一次 `agent.root`，失败静默（老原生 /
  通道未挂上时下一轮 run 还会再试）。

### `heracles/device` 与内核工具新增：视觉验收与离屏 HTML 渲染（2026-12-08，v1.0.8-beta）

| 项 | 类型 | 参数 / 说明 |
|---|---|---|
| `view_image` | 内核工具 | `{path}`：读取工作区图片（PNG/JPEG/WebP/GIF，≤8 MB，按魔数校验），通过 `_ViewImageInjectionHook` 将真实 `ImagePart` 注入多模态上下文 |
| `render_html_to_image` | 内核工具 | `{html_path, output_path?, width?, full_page?}`：调用宿主离屏渲染后自动读取成图并注入视觉上下文，不经手机截屏 |
| `html.renderImage` | `heracles/device` 方法 | `{workspace, treeUri, htmlPath, outputPath, width, height, fullPage, delayMs}` → `{ok, path, width, height, bytes}`（Android `HtmlToImageRenderer` 软件层离屏 Chromium WebView 渲染） |
| `heracles/in_app_browser` | Android PlatformView | 内置 Chromium 浏览器视图（支持导航、进度、缩放、Cookie/DOM Storage；已禁用 `file://`/`content://` 与混合内容），供聊天链接与 `+` 菜单统一抽屉调用 |

---

## v1.1.0 契约补充（2026-12-12 正式版）

- **新增工具 `create_pet_sprite`（工具总数 83，含 27 个别名）**：纯 Dart 桌面像素宠物生成工具，支持基于用户最新参考图（`use_latest_image: true` + `grid_size: 24..40`）自动抗黑边去底像素化，或纯文字调色板 + 动作帧矩阵（`idle`/`walk1`/`walk2`/`drag`/`tap`/`fall`/`celebrate`）生成并应用到输入框上方，前端自动渲染 512×512 像素预览卡。
- **通道清理**：正式移除已废弃的 `EventChannel("heracles/agent_bg_events")`，后台任务事件统一由 `MethodChannel("heracles/command")` 的 `agentBgEvent` 推送。
- **网络安全基线**：`AndroidManifest.xml` 关闭全局明文 HTTP（`usesCleartextTraffic="false"`），改由 `res/xml/network_security_config.xml` 仅放行 `127.0.0.1` / `localhost`。
- **代码与贡献规范**：详见 [docs/CONTRIBUTING.md](CONTRIBUTING.md)。

---

## v3.1 Phase 02 契约补充：文件分享与完整 PDF 导出（F01 / F02）

`heracles/command` 通道保留旧 `shareFile(path)` 与 `exportPdf(title, text)` 兼容入口，并新增结构化状态与分离式 PDF 导出/另存接口：

| 方法 | 参数 | 返回 |
|---|---|---|
| `shareFile` | `{path?, sourceRef?, displayName?, operationId?}` | `{ok, status: chooserOpened\|cancelled\|busy\|failed, code?, stage?, opId, fileName?, mime?, bytes?, sha256?, error?}`。来源统一经 `DeviceFs.resolveReadSource`（`content://` → 已登记 SAF 树 → 允许本地根目录，SAF 失败不回退普通文件）；写入 `cacheDir/shared_out/op_<opId>/`。 |
| `preparePdfExport` | `{title, sourceRef?, text?, operationId?, maxPages?, expectedLastModifiedMs?, expectedSizeBytes?}` | `{ok, status: prepared\|cancelled\|failed, mode: raw_pdf_copy\|text_rendered, opId, tempPath?, fileName?, pageCount?, lineCount?, bytes?, sha256?, code?, pageLimit?, error?}`。已有 PDF 原字节复制；文本流式逐行分页（默认上限 500 页，超限报错不静默截断）。 |
| `cancelPdfExport` | `{operationId}` | `{ok, status: cancelling, opId}` |
| `savePreparedFile` | `{operationId}` | `{ok, status: saved\|cancelled\|write_unknown\|busy\|failed, opId, savedUri?, savedName?, bytes?, sha256?, code?, error?}`。走 `ACTION_CREATE_DOCUMENT`（单选择器锁），结果持久化供 Activity 重建恢复。 |
| `sharePreparedFile` | `{operationId}` | `{ok, status: chooserOpened\|failed, opId, fileName?, mime?, path?, error?}` |
| `queryExportState` | `{operationId?}` | 返回指定操作或最近一次持久化的导出/保存状态 Map。 |
