/// Heracles 后端 —— 基于 `dart_agent_core` 的云端 Agent 编排层。
///
/// ## 设计原则：**能用框架的就用框架**
///
/// 自己实现的只有四样，其余全部复用 `dart_agent_core`：
///
/// | 自己写 | 为什么 | 框架对应物 |
/// |---|---|---|
/// | `capability/` | 框架不知道 Android 存储 / APK 构建 | 无（框架不碰设备） |
/// | `tools/` + `agent/tools/` | 工具的业务语义 | `Tool` 类（框架提供壳） |
/// | `context/deterministic_json.dart` | 框架的 JSON 不保证字节稳定 | 无（框架不管缓存） |
/// | `context/window_ratio_compressor.dart` | 触发阈值要按模型窗口自适应 | `ContextCompressor` 接口 |
/// | `prompt/system_prompt.dart` | 产品特定提示词 | `systemPrompts` 参数 |
/// | `agent/heracles_agent.dart` | 组装 + 事件翻译 | `StatefulAgent` / `AgentController` |
///
/// **框架提供、绝不重复实现的**：
/// - agent 循环（`StatefulAgent`）
/// - 事件总线（`AgentController` + `StreamingEvent`）
/// - 计划（`PlanMode` + `write_todos` + `PlanState`）
/// - 循环检测（`DefaultLoopDetector`）
/// - 摘要执行（`LLMBasedContextCompressor`）
/// - 多 provider（`OpenAIClient` / `ClaudeClient` / `ResponsesClient`）
/// - 状态持久化（`FileStateStorage`）
/// - hooks（10 阶段 `AgentHook`）
/// - 子代理（`SubAgent`）
/// - Skills、MCP、取消（`CancelToken`）
///
/// ## 硬约束
///
/// 1. **不 import `package:flutter/*`** —— 后端不该知道 UI 存在
/// 2. **不 import `dart:ui`** —— 同上
/// 3. **确定性优先**：进 prompt 的字符串必须字节稳定
library;

export 'src/agent/heracles_agent.dart';
// ★ 进展快照（V0.4，2026-11-02）：长任务"连续 N 轮无进展"的判据来源。
export 'src/agent/progress_snapshot.dart';
// ★ 文档读取（V0.4 T1-4）：docx/xlsx/pptx/pdf 文本提取（零依赖 zip 解析）。
export 'src/agent/document_read.dart';
// ★ 项目类型识别（V0.4 T1-6，2026-11-02）："任意代码项目"定位的落地（纯函数）。
export 'src/agent/project_detect.dart';
// ★ 工具别名（V0.4 T1-4）：名字对齐、旧名不破（纯数据 + 解析函数）。
export 'src/agent/tools/tool_aliases.dart';
export 'src/agent/tools/v4_tools.dart';
export 'src/agent/tools/data_tools.dart';
export 'src/agent/tools/document_tools.dart';
export 'src/agent/tools/image_tools.dart';
export 'src/agent/tools/settings_tools.dart';
export 'src/agent/tools/browser_tools.dart';
export 'src/agent/tools/github_pr_tools.dart';
export 'src/agent/tools/process_tools.dart';
export 'src/agent/tools/extended_tools.dart';
export 'src/git/github_pr_client.dart';
export 'src/agent/tools/research_tools.dart';
export 'src/agent/tools/file_ops_tools.dart';
export 'src/agent/tools/pet_tools.dart';
export 'src/agent/tools/session_export_tools.dart';
export 'src/agent/tools/phone_tools.dart';
export 'src/agent/session_export.dart';
export 'src/agent/cron_next.dart';
export 'src/agent/file_ops_plan.dart';
export 'src/agent/research_report.dart';
export 'src/agent/table_data.dart';
export 'src/agent/batch_review.dart';
export 'src/rag/repo_map.dart';
export 'src/agent/document_write.dart';
// ★ V3.1 Stage 04/05 (B01–B03)：统一 Token 计量、请求级事务账本、渠道价格与预算提醒
export 'src/billing/usage_ledger.dart';
export 'src/billing/price_book.dart';
// ★ V3.1 Stage 06–09 (U01–U03 / X01–X05 / C01–C06)：扩展运行时、迁移备份、自定义模式与学习修复进化
export 'src/extensions/extension_runtime.dart';
export 'src/extensions/migration_backup.dart';
export 'src/extensions/custom_mode_engine.dart';
export 'src/extensions/declarative_feature_spec.dart';
export 'src/extensions/learning_repair_evolution.dart';
export 'src/agent/data_report.dart';
export 'src/agent/chart_write.dart';
export 'src/guard/privacy_redactor.dart';
export 'src/agent/table_write.dart';
export 'src/agent/pptx_write.dart';
export 'src/agent/ui_automation.dart';
// ★ V0.4 T1-5：Skills 扫描 / MCP 配置 / Automation 存储（纯逻辑 + 校验）。
export 'src/agent/v4_extensions.dart';
// ★ 2026-11-27：跨平台 agent 技能包解析（SKILL.md / yaml+md / yaml 内嵌 / manifest）。
export 'src/agent/skill_package.dart';
// ★ V0.4 F3（2026-11-02）：MCP 探活 —— 真实 JSON-RPC 握手 + tools/list 发现（纯数据返回）。
//   放 backend 是为了让 App 只依赖 backend 的公共面，不必直接 import dart_agent_core。
export 'src/agent/mcp_probe.dart';
// 会话历史 → 框架消息（2026-10-23）。宿主读会话文件后交给 `run(history:)`。
export 'src/agent/session_history.dart';
export 'src/agent/subagent_roles.dart';
// 多模态输入边界类型（2026-10-23）。宿主演把图片压成 base64，框架类型不出 backend。
export 'src/agent/multimodal.dart';
export 'src/capability/capabilities.dart';
// ★ GitHub Device Flow 协议（2026-10-27，Step 3）。纯协议逻辑，可 dart test。
export 'src/git/github_device_flow.dart';
export 'src/context/deterministic_json.dart';
// ★ 记忆系统的三作用域数据模型（2026-10-29）：MemoryScope / MemoryRecord /
//   MemoryContext / MemoryAddress / MemoryAddressError。纯数据无 IO —— 宿主读好
//   三段传进 RunOptions.memory，backend 负责选择/预算/渲染。
export 'src/context/memory_context.dart';
// ★ **压缩流水线（2026-11-06）**：SendView / CompactionEvent / SessionMemory /
//   CompactionConfig / MicroCompactor / 结构化摘要 / 重载上下文。
//   命令层（/compact、/rewind）与 UI 读这些类型；宿主可注入读取器
//   （AGENTS.md 与最近文件）与 SessionMemory 更新器。
export 'src/context/compaction/compaction_config.dart';
export 'src/context/compaction/compaction_event.dart';
export 'src/context/compaction/compaction_pipeline.dart'
    show CompactionFallback, CompactionPipeline;
export 'src/context/compaction/message_scan.dart';
export 'src/context/compaction/micro_compactor.dart';
export 'src/context/compaction/reload_context.dart';
export 'src/context/compaction/send_view.dart';
export 'src/context/compaction/session_memory.dart';
export 'src/context/compaction/structured_summarizer.dart';
export 'src/context/compaction/summary_view.dart';
export 'src/context/compaction/token_estimation.dart';
export 'src/context/window_ratio_compressor.dart';
// ★ 记忆注入的渲染与选择（2026-10-29）：renderMemoryContext / selectForInjection /
//   injectBudgetChars 等。这是"记忆怎么进 prompt"的唯一真相（旧 renderMemory 转调它）。
export 'src/prompt/memory_prompt.dart';
export 'src/prompt/system_prompt.dart';
// 内置技能（S1/S2/S3 的 Skill 层，2026-10-24）。宿主开 RunOptions.enableSkills 后进目录。
export 'src/prompt/builtin_skills.dart';
export 'src/agent/tools/apk_tools.dart';
export 'src/agent/tools/file_manage_tools.dart';
export 'src/agent/tools/file_tools.dart';
export 'src/agent/tools/info_tools.dart';
export 'src/agent/tools/git_tools.dart';
export 'src/agent/tools/interaction_tools.dart';
export 'src/agent/tools/shell_tools.dart';
export 'src/tools/tool_factory.dart';

// ★ 契约常量（2026-10-22 补）：宿主（Flutter app）需要引用同一批数字。
//
// 为什么必须导出：`Contract*` 是**魔法数字的唯一来源**。宿主若自己写一份
// 镜像（例如 `read` 的行号宽度 `5`），就产生了第二份真相 —— 一边改了另一边
// 不会跟进，而且不会有任何编译错误提醒。App 侧的 `DeviceWorkspaceCapability`
// 正是需要 `ContractWorkspace.lineNumberWidth` 来对齐行号前缀的。
export 'src/contract/contract.dart';
export 'src/group/group_chat_models.dart';
export 'src/group/group_chat_engine.dart';
export 'src/meeting/meeting.dart';
// 统一 Guardrails 门面（SEC5）：输入侧静态校验聚合入口 + 防线清单。
export 'src/guard/guardrails.dart';
// 词法检索索引（R1-R3，用户拍板词法口径）。
export 'src/rag/workspace_index.dart';
export 'src/bot/bot_gateway.dart';
export 'src/bot/onebot11_connector.dart';
export 'src/bot/feishu_pbbp2.dart';
export 'src/bot/feishu_connector.dart';
export 'src/bot/qq_official_connector.dart';
export 'src/bot/wechat_claw_connector.dart';
export 'src/bot/wechat_crypto.dart';
