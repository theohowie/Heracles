# Heracles 项目备忘（长期）

## 用户偏好 / 协作约定

- **讲解一律给两个版本**：① 专业版（术语、分层、时序、可引用 `文件:行号`）；② 白话版（类比、不用术语、一句话记住）。适用于面试复盘、机制讲解、答案讲解，不只用于问答判定。
- 复盘 / 面试模拟节奏：**一次只问一题** → 用户答 → 先给判定（答到点 / 漏了什么 / 下一追问往哪扎）→ 再出下一题。用户说「不知道」时降一档给提示或直接讲答案，别绕。
- **判定以代码为准，不以 README / AGENTS 为准**（两者有滞后：README 停在 v0.3.2 / 424 单测，AGENTS §4 停在 2026-10-28）；依据要给 `文件:行号`；代码注释与实现冲突时以实现为准。
- 用户是项目所有者，不要拿文档当标准答案去「判卷」；说法与代码不一致时摆代码，不摆文档。

## 项目速记（代码核实过）

- 结构：Flutter `app/` + 纯 Dart 内核 `backend/` + Kotlin 设备桥 `app/android/.../bridge/` + vendored 框架 `core/` + `sandbox/`（PRoot）。
- 2026-10-22 起编排从 Kotlin 侧迁进 Dart 进程内：`runAgent` 通道与 `heracles/events` EventChannel 已删，删掉 5 个 Kotlin 模块（`:core`/`:provider-http`/`:workspace`/`:toolchain`/`:agent`，见 `MainActivity.kt:59-61`）；现由 `LocalAgentExecutor` 同 VM 驱动 `HeraclesAgent`。
- 主干：主循环在 `core/lib/src/agent/stateful_agent.dart:1017`；`.jsonl` 唯一写者在 `app/lib/services/local_agent.dart`；事件走进程内静态广播 `AgentBridge.emitLocalEvent`。
- 口径修正（旧文档已错）：`ContractAgent.maxTurns=1e9`（上限已取消，contract.dart:59）；压缩只剩 `0.85` 单阈值 + `0.90` 硬顶（三级阈值标【已作废】，:240-266）；缺能力工具**照常注册、调用即失败**（`tool_factory.dart:45-56`）；通道实为 5 条（4 MethodChannel + `heracles/voice`）。
- 抗幻觉核心：拦截点在 `AgentHook.beforeToolCall`（`heracles_agent.dart:2675`），deny = 用合成失败结果替代执行、循环继续；`_readOnly` 白名单是 fail-closed 反转后的设计（:2613-2628）。
- 最大风险：真 Key 端到端验证至今零次；`core/test/wire_shape_test.dart:15-21` 自认「不是真 Key 验证」。
