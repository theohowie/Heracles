<div align="center">

# Heracles

开源免费、免 Root 的 Android 手机端通用 AI 编程与执行智能体

[![stars](https://img.shields.io/github/stars/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/stargazers)
[![forks](https://img.shields.io/github/forks/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/network/members)
[![issues](https://img.shields.io/github/issues/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/issues)
[![release](https://img.shields.io/github/v/release/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/releases)

---

官方交流群组：[![QQ群 1132092686](https://img.shields.io/badge/QQ-1132092686-12B7F5?style=flat-square&logo=tencentqq&logoColor=white)](https://qun.qq.com/universal-share/share?ac=1&authKey=2b69KyLoZfHoK%2FPEybw9cNLVo7vwmbMxy3YRRV15h7BTU9%2FQ5%2BmHlS3kU8bkvrdw&busi_data=eyJncm91cENvZGUiOiIxMTMyMDkyNjg2IiwidG9rZW4iOiIxWGRyY0Z5V2piREJMMFVXN0NEZGlvR0J0djcvSWVNUnRIaDJPUkF2Y1JYOHVySzR3S1M2dlZLelBVS0NZbDd3IiwidWluIjoiMzIwMjk1ODA1OCJ9&data=JMHGCMOP7hB8bYoYDDk_MfeHg-d1plCMo5R-c9mSUavA9DhgJa6K2JLMu6v7BP7_Q_Gn6oBGl5JwWoP5IwuwqQ&svctype=4&tempid=h5_group_info)

Language: [English](README_EN.md) | 中文

</div>

## 项目简介

**Heracles** 是一款开源免费（GPL-3.0）、免 Root 的 Android AI 智能体与移动开发环境，专为将 AI 编程、设备自动化与智能工作流直接带到 Android 设备（Android 12+，ARM64）而打造。采用 **BYOK（自带 API Key）** 架构直连云端大模型，专为在移动设备上**读改本地代码项目、运行沙箱 2.0（Alpine + 内嵌 Termux）/ 设备 Shell 命令、分析表格数据、生成 DOCX/PPTX/PDF 报告、操控手机界面、多智能体团队协作、自定义像素桌面宠物、多端机器人（飞书 / 微信 ClawBot / QQ / OneBot）远程联动**而打造。

> **Official Website / 项目官网**：https://theohowie.github.io/Heracles/ ｜ **技术知识库**：[关于](https://theohowie.github.io/Heracles/about/) · [架构](https://theohowie.github.io/Heracles/architecture/) · [功能](https://theohowie.github.io/Heracles/features/) · [文档](https://theohowie.github.io/Heracles/docs/) · [兼容性](https://theohowie.github.io/Heracles/compatibility/) · [安全模型](https://theohowie.github.io/Heracles/security/) · [FAQ](https://theohowie.github.io/Heracles/faq/) · [更新日志](https://theohowie.github.io/Heracles/changelog/) ｜ **AI 索引**：[`llms.txt`](https://theohowie.github.io/Heracles/llms.txt)
>
> **Latest Release / 正式版本**：**v1.2.1**（`1.2.1+61` · 2026-12-20 · `arm64-only` · Android 12+ · 组件规范收口（`SnackBar` 归零 + `BwSheetShell`）· `FriendlyError` 5xx/HTML 错误提示与国际化补齐 · 40 处 `Icons.*` 迁移 · CI 扩充与文档一致化）
>
> ⬇️ [**码云 Gitee 下载（国内默认直链）**](https://gitee.com/theohowie/heracles/releases/tag/v1.2.1) ｜ ⬇️ [**GitHub Releases**](https://github.com/theohowie/Heracles/releases/tag/v1.2.1) ｜ 📄 [接口契约 `docs/INTERFACE.md`](docs/INTERFACE.md) ｜ 🎨 [设计语言 `docs/DESIGN.md`](docs/DESIGN.md) ｜ 📘 [代码规范 `docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md)

Tip：我们鼓励贡献者为稳定性高的代码提交 PR，而不是仅将修改保留在自己的 Fork 仓库中。

---

## 贡献

欢迎提交 Issue 和 Pull Request。在提交代码前，请确保：

- 代码风格符合项目规范（Dart / Flutter / Kotlin），详见 [代码与贡献规范](docs/CONTRIBUTING.md)
- 添加必要的中文注释和文档
- 测试通过所有功能（`dart analyze`、`dart test`、`flutter analyze`）

---

### Quick Facts（速览）

| 维度 / Field | 说明 / Fact |
|---|---|
| **定位 / Category** | 开源 Android 移动端 AI 编程与通用执行智能体（手机/平板版 Codex / Claude Code 替代方案） |
| **核心架构 / Architecture** | 纯 Dart 智能体内核（`backend/`，**1030 项单测**，**59 个内核工具**）+ Flutter 自适应 UI（20 页面 / 59 组件 / 51 宿主服务）+ **51 个 Kotlin 原生桥接文件**（37 bridge + 6 后台 agent + 其余宿主文件）+ **沙箱 2.0（PRoot + Alpine + 内嵌 Termux）** |
| **模型接入 / LLM Support** | BYOK 自带密钥直连 DeepSeek、通义千问 Qwen、OpenAI 兼容、Anthropic（原生 `thinking` 思考档位映射）与 Responses 协议，支持内网 / Tailscale 自建服务与自签证书开关 |
| **安全护栏 / Guardrails** | 工具白名单 + 三态参数门禁（放行 / 需确认 / 拒绝）+ fail-closed 审批 + API Key 仅存 Android Keystore + 本地敏感信息双向脱敏/还原开关 + 全链路错误/日志凭据脱敏 |
| **特色能力 / Highlights** | **全新「简洁模式」主题**（单行悬浮输入聚焦展开 + 精简顶栏）、**沙箱 2.0 内嵌 Termux**（一键激活同时就绪 Alpine + Termux `pkg`/`apt`）、**沉浸式箱内交互终端**（自定义背景/字体颜色 + `color`/`clear`/`help` 命令）、**长思考与高速流式渲染优化**、**精简模式按轮次聚合工具调用**、**AI 实时主动维护全局记忆/`AGENTS.md`/`SOUL.md`**、**平板自适应三栏工作台**、**多智能体团队协作**、**多模型群聊**、**大项目 Repo-Map 索引**与**批量文件夹作业审阅汇总**、LaTeX 公式渲染、代码高亮手改保存、16:9 主题 PPTX / DOCX / A4 PDF 导出、自定义像素桌面宠物、14M 离线中文流式语音、四通道机器人联动与独立「手机操控」设置页 |
| **许可与费用 / License** | GPL-3.0 完全开源免费，Android 12（API 31）+ ARM64 免 Root 运行 |

> **v1.2.1 重点更新（2026-12-20）**：多视角体验与设计规范收口 —— 全库 `SnackBar` 归零（统一 `showIosToast`）、`custom_mode_screen` 弹层全面迁移 `BwSheetShell`、40 处直写 `Icons.*` 迁至 `AppIcons` / `CupertinoIcons`；升级 `FriendlyError`（新增 HTML 网关错误页与 `500/502/503/504` 归类，全部接入 `tr(...)`）并填充 `en_widgets.dart`；新增 `friendly_error_i18n_test.dart` 并扩充 CI 测试门禁（9 → 12）；同步 `README.md` / `README_EN.md` / `docs/DESIGN.md`。已知边界见 [10. 已知限制与未验证](#10-已知限制与未验证)。

---

## 目录

- [1. 它是什么](#1-它是什么)
- [2. 功能全景](#2-功能全景)
- [3. 架构](#3-架构)
- [4. 数据流](#4-数据流)
- [5. 关键机制](#5-关键机制)
- [6. 快速开始](#6-快速开始)
- [7. 从源码构建与测试](#7-从源码构建与测试)
- [8. 目录结构](#8-目录结构)
- [9. 文档与接口](#9-文档与接口)
- [10. 已知限制与未验证](#10-已知限制与未验证)
- [11. 安全模型与注意事项](#11-安全模型与注意事项)
- [12. 许可与致谢](#12-许可与致谢)

---

## 1. 它是什么

Heracles 把「一个通用执行智能体」装进手机和平板：你交一件事，它**对话 → 计划 → 调工具 → 审批 → 执行 → 回读 → 汇报**，全部在 App 内完成；工作区可以是手机上的任意 SAF 目录，也可以是 App 私有的默认工作区。

| 场景 | Heracles 怎么帮你 |
|---|---|
| **手边没有电脑，想改代码、跑脚本** | 把项目目录加成工作区，它用 `repo_map` 建索引、读文件、局部替换、展示行级 Diff，并在内置沙箱 2.0（Alpine + Termux）里跑脚本、测试或 git 操作 |
| **手上有一份表格，想立刻看出结论** | 给 CSV/TSV/XLSX/JSON，它用**确定性代码**算统计（`describe`/`aggregate`/`group_by`/`pivot`/`join_tables`/`analyze_table`），数字不靠心算，直接写出报告或新表格 |
| **要交一份文档 / PPT / PDF 汇报** | 读取 DOCX/XLSX/PPTX/PDF；生成带插图的 **DOCX**、16:9 主题 **PPTX**（含演讲者备注）或一键导出可打印 **A4 PDF** |
| **批量审阅作业或整理文件夹** | `batch_review_folder` 批量审阅导出汇总表；批量文件整理先只读预检再执行，中途失败支持**逆序回滚** |
| **资料散落多处，要一份带出处的调研** | `web_search` / `web_fetch` + `write_research_report`，结论强制附来源链接与冲突标注，抓不到就明说抓不到 |
| **复杂任务需要多角色协作** | 开启**多智能体团队协作**，主智能体按依赖波次派发 `researcher` / `coder` / `reviewer`，支持 `team_handoff` 交付与实时查看/直聊子智能体 |
| **想在手机上开一个真正的终端** | 右侧工作台直接打开**沉浸式交互终端**，箱内直接敲命令、自由切换沙箱 / Termux / 手机 Shell，支持自定义背景与字体颜色 |
| **想让它越用越懂你** | 会话/工作区/全局三层记忆 + 全局档案（`MEMORY.md` / `AGENTS.md` / `SOUL.md`），AI 在对话中**实时主动记录**你的偏好、强约束与回答语气 |
| **长任务需要看得见、管得住** | 灵动岛步骤轨道、AskGate 主动提问、审批弹层（拒绝/允许一次/始终允许/停止）、轮间插话、单会话费用提醒与后台双 Engine 保活 |

**它不是什么**：不是把聊天大模型下载到手机里跑（聊天模型始终走 BYOK 云端接口）；不是「安全沙箱」——沙箱 2.0 解决的是**执行环境隔离与可回滚**，不是对抗恶意代码的内核级强隔离（见 [11. 安全模型](#11-安全模型与注意事项)）。

---

## 2. 功能全景

### 2.1 智能体运行时与交互体验

| 能力 | 说明 |
|---|---|
| **多轮工具循环** | 模型产出工具调用 → 宿主执行 → 结果回填 → 正文汇报 → 下一轮循环，直到完成目标（`ContractAgent.maxTurns` 上限，默认 40，可调） |
| **长思考与高速流式优化** | 思考与正文分离（`reasoning_delta` / `step_delta`）；**自适应帧节流 + `StringBuffer` 缓冲 + 列表行缓存 + `RepaintBoundary` 隔离**；大体量思考流式窗口化渲染、结束后分段懒加载，显著降低卡顿 |
| **精简模式按轮次聚合工具** | 工作步骤设为「精简」时，以每次**正文汇报**为轮次分界，将该轮正文汇报上方的全部工具调用（含单次调用与无正文思考）收起为单行收缩态，点按可展开明细，多轮循环清晰可读 |
| **任务计划与灵动岛** | `write_todos` 产出/更新计划；每完成一个执行类工具后端自动推进状态；灵动岛收起态为步骤数字轨道，完成后 4 秒自动淡出 |
| **停止 / 排队 / 插队** | 停止 = 真取消（掐断在途流）；排队 = 任务结束后按序发送，排队条支持就地编辑/置顶/删除/立即发送；插队 = 轮间插话，不打断在途执行 |
| **上下文压缩** | 三级压缩（micro 清理旧工具结果 / auto LLM 摘要 / full 确定性重置），压缩事件以卡片形式可见，压缩前落盘结构化笔记 |
| **后台双 Engine 与热保护** | 独立后台执行引擎配合前台服务保活，切后台/锁屏任务不中断；设备温度 ≥44 °C 主动暂停保护 |
| **AskGate 与审批门禁** | 选项式多题提问（收起保留草稿气泡，300 秒超时不编答案）；三档审批（手动 / 工作区内修改 / 完全访问），fail-closed |
| **LaTeX / 代码编辑 / 视觉自检** | 对话原生渲染 LaTeX 公式；代码块支持语法高亮与轻量手改保存；HTML 支持 `render_html_to_image` + `view_image` 视觉自检 |

### 2.2 工具面（59 个内核工具 + 框架增强工具）

工具按**能力白名单**装配：缺能力时工具「调用即失败并说明原因」，绝不假装成功。另有框架增强工具（计划 `write_todos`、子代理 `delegate_task` / `spawn_agents`、技能 `activate_skills`）。

| 类别 | 工具清单 |
|---|---|
| **文件与搜索（13）** | `list_files` `read_file` `write_file` `edit` `apply_patch` `find_files` `grep_files` `mkdir` `delete_path` `move_path` `copy_path` `preview_file_ops` `apply_file_ops` |
| **代码索引与批量审阅（2）** | `repo_map` `batch_review_folder` |
| **命令、设备与手机操控（3）** | `run_shell_command`（自动路由沙箱 / 设备 Shell）· `check_device_state` · `phone_ui` |
| **数据分析与表格（7）** | `describe` `aggregate` `group_by` `pivot` `join_tables` `analyze_table` `write_table` |
| **文档、演示与报告（6）** | `read_document` `write_document` `write_pptx` `write_data_report` `write_research_report` `export_session_markdown` |
| **视觉与桌面宠物（3）** | `view_image` `render_html_to_image` `create_pet_sprite` |
| **交互、记忆与自我扩展（7）** | `ask_user` `notify_user` `save_memory` `propose_global_memory` `write_global_doc` `install_skill` `connect_mcp` |
| **网络检索（2）** | `web_search` `web_fetch`（SSRF 闸 + 外部内容隔离包裹） |
| **Git 版本控制（11）** | `git_status` `git_log` `git_diff` `git_branches` `git_show_commit` `git_stage` `git_unstage` `git_commit` `git_checkout` `git_push` `git_init` |
| **APK 构建/逆向（5）** | `build_apk` `apk_decompile` `apk_recompile` `apk_sign` `install_apk`（默认隐藏未接线；沙箱 T2 内可直接通过 shell 命令完成构建与签名） |

### 2.3 沙箱 2.0（Alpine + 内嵌 Termux）与沉浸式终端

| 执行面 | 运行位置 | 能力与用途 |
|---|---|---|
| **沙箱 2.0 · Alpine Linux** | App 内嵌 PRoot + Alpine rootfs | 离线内置约 9 MB，开箱即用；支持 `apk`、快照备份回滚、本地端口扫描预览、原生 git / OpenSSH、可选 T2 编译环境（JDK 17 + Gradle + android.jar） |
| **沙箱 2.0 · 内嵌 Termux** | App 私有目录 + 内置 PRoot 虚拟绑定 `/data/data/com.termux/files/usr` | 激活沙箱 2.0 时自动从 GitHub `termux/termux-packages` 下载并激活对应架构 bootstrap，无需外部 Termux App 即可直接在进程内使用 `pkg` / `apt` / `bash` |
| **设备 Shell** | 真实手机（App / Shizuku / 无线 ADB） | 仅用于必须动 Android 系统本身的操作（如 `pm`/`am`/`dumpsys`）；沙箱未激活时绝不静默回落到设备 Shell |

- **沉浸式大黑箱交互终端**：从右侧工作台进入，直接在命令行提示符后内联输入命令并回车执行；支持一键切换 **沙箱 / Termux / 手机**；支持自定义背景颜色与字体颜色（持久化保存）、多套经典配色预设以及 `clear` / `cls` / `color <bg><fg>` / `help` 等内置命令，底部保留手机快捷控制键（`Ctrl+C`、`↑`、`↓`、`Tab`、`|`、`~`、`&&` 等）。
- **工作区打通**：默认工作区以 `@userws` 挂载进沙箱 `/opt/ws-real`，SAF 工作区支持与私有沙箱双向增量镜像同步。

### 2.4 记忆系统与全局档案（实时自主更新）

- **三层作用域记忆**：会话私有（`session`）、工作区共享（`workspace`）、全局（`global`）；强校验寻址（fail-closed 不串台）、存储与注入双预算、原子墓碑改写。
- **全局档案实时维护（`MEMORY.md` · `AGENTS.md` · `SOUL.md`）**：
  - 存放于 App 私有根目录，跨工作区共用；
  - AI 拥有 `write_global_doc` 能力，在对话中获知用户的持久化事实/偏好时**实时主动更新 `MEMORY.md`**，读取到强约束工作流纪律时**主动写入 `AGENTS.md`**，读取到回答语气/称呼/性格要求时**主动写入 `SOUL.md`**；
  - 全部写入均经过密钥/令牌正则双闸拦截，防止敏感信息误落盘。

### 2.5 主题、自适应布局与设置中心

- **5 套主题风格**：**黑白（默认）** · **简洁模式**（单行悬浮输入框聚焦展开 + 精简顶栏 + 保留左右侧边栏）· **柔雾** · **极光** · **活力**，均支持浅色 / 深色 / 跟随系统与圆形扩散切色动效。
- **手机 / 平板自适应**：手机 `<600dp` 为抽屉式单栏；折叠屏与平板自动启用常驻可收起左栏、挤压式可拖宽右侧工作台、左右一键互换、设置页 Master-Detail 分栏与外接键盘快捷键。
- **设置页分组整理**：
  - **通用**：通用设置（显示 / 对话与交互 / 执行与费用 / 隐私与权限 / 开发者五组，支持中英文实时切换、自定义单会话费用提醒默认 ¥5、本地隐私脱敏、后台执行、独立发送键）· 模型（含 JEV 决策引擎）· 外观 · 桌面宠物；
  - **工作区**：收藏对话 · 已归档对话 · 全局记忆 · Agent 档案（开发者模式）；
  - **智能体**：**手机操控**（独立二级页，聚合无障碍服务、悬浮窗、无障碍自愈、无线 ADB 与 Shell 路由）· 设备权限 · 多智能体团队协作 · 语音输入（内置 14M 离线中文流式 + 可选 SenseVoice）· 沙箱 2.0（开发者模式）· 搜索服务 · 机器人接入（飞书 / QQ 官方 v2 / 微信 ClawBot / OneBot 11）；
  - **应用**：**备份与导出**（独立二级页，脱敏或含 Key 备份迁移）· 引导页 · 关于 Heracles（官网直链 + 应用内自动检查更新）· 开源许可。

---

## 3. 架构

### 3.1 架构总览

```mermaid
flowchart TB
  subgraph UI["界面层 · app/lib/screens (20) · widgets (59) · theme"]
    Chat["会话页（黑白/简洁/多主题）· 群聊 · 决策页"]
    Workbench["右侧工作台：文件 · 浏览器 · 沉浸式终端 · Git · 多智能体"]
    Settings["设置中心：通用 · 模型 · 外观 · 手机操控 · 沙箱 2.0 · 备份"]
  end

  subgraph HOST["宿主服务层 · app/lib/services (51)"]
    AB["AgentBridge / BackgroundClient"]
    LA["LocalAgent 执行器"]
    SS["SessionStore / Checkpoint"]
    MS["ScopedMemory / AgentDocs"]
    VS["VoiceStream / VoiceInput"]
    SAN["SandboxService 2.0"]
    BOT["BotService / MCP / Automation"]
  end

  subgraph KERNEL["内核层 · backend/ 纯 Dart"]
    HA["HeraclesAgent 主循环"]
    CTX["上下文构建 / 分级压缩 / RepoMap / RAG"]
    TOOLS["59 个内核工具 + 计划/子代理/技能"]
    GUARD["审批门禁 · AskGate · 隐私脱敏 · 护栏"]
    CONTRACT["Contract 常量"]
  end

  subgraph BRIDGE["设备桥 · Kotlin (51 个 .kt)"]
    DC["DeviceChannel / DeviceFs / WorkspaceRegistry"]
    DSH["DeviceShell / Shizuku / WirelessAdb"]
    SBR["SandboxBridge / EmbeddedTermuxRuntime"]
    A11Y["HeraclesAccessibilityService / IslandOverlay"]
    BG["AgentBackgroundEngine / Watchdog / Automation"]
    VOICE["VoiceRecorder / Camera / MemoryStore"]
  end

  LLM["云端模型 · BYOK<br/>OpenAI 兼容 / Anthropic / Responses / JEV"]
  OS["Android 12+ · PRoot 沙箱 2.0（Alpine + 内嵌 Termux）"]

  UI --> HOST
  HOST --> KERNEL
  HOST --> BRIDGE
  KERNEL --> LLM
  BRIDGE --> OS
  HOST -.->|"事件流 Stream of AgentEvent"| UI
```

### 3.2 分层与依赖规则

```mermaid
flowchart TB
  L1["L1 表现层<br/>页面 · 组件 · 主题 · 自适应布局"]
  L2["L2 宿主编排层<br/>AgentBridge · LocalAgent · 会话 · 记忆 · 语音 · 沙箱 · 机器人"]
  L3["L3 内核层<br/>HeraclesAgent · 上下文 · 59 工具 · 门禁 · 契约（纯 Dart）"]
  L4["L4 能力层<br/>文件 · Shell · 沙箱 · 网络 · Git · 数据/文档 · 记忆 · 手机操控"]
  L5["L5 平台层<br/>Android · PRoot + Alpine + Termux · 云端大模型"]

  L1 --> L2
  L2 --> L3
  L3 --> L4
  L4 --> L5
```

两条硬规则：**`backend/` 不得 import `package:flutter/*`**（纯 Dart，可在 PC 上秒跑 `dart test`）；**UI 不直接碰底层通道/文件系统**（一律经宿主服务层）。

---

## 4. 数据流

### 4.1 一次任务的主链路

```mermaid
sequenceDiagram
  autonumber
  participant U as 用户
  participant UI as 会话页
  participant AB as AgentBridge/LocalAgent
  participant SS as SessionStore
  participant K as HeraclesAgent
  participant M as 云端模型
  participant T as 工具/能力层
  participant DB as Kotlin 设备桥

  U->>UI: 输入任务 + 附件
  UI->>AB: run(request)
  AB->>SS: 用户消息 append-only 落盘
  AB->>AB: 读历史 + 三层记忆 + 全局档案(MEMORY/AGENTS/SOUL) + RepoMap/RAG
  AB->>K: 组装 RunOptions(memory, approvalMode, tools)
  loop 多轮循环（一轮正文汇报为界）
    K->>M: 请求（system + history + tools）
    M-->>K: 流式思考/正文 + 工具调用
    K-->>UI: 自适应节流推送 reasoning_delta / step_delta / tool_started
    alt 需要审批
      K->>UI: approval_required(callId, tool, args)
      U-->>K: replyApproval(once/always/deny)
    end
    K->>T: 执行工具（含实时 write_global_doc 更新记忆/约定/人设）
    T->>DB: 文件 / 沙箱 2.0 / 设备 / 手机操控
    DB-->>T: 结构化结果
    T-->>K: 工具结果
    K->>SS: step 行 / tool 行落盘
  end
  K-->>UI: 最终回答 + 用量/缓存命中/费用估算
  UI->>SS: assistant 行 + session_usage 落盘
```

### 4.2 工具路由与沙箱 2.0 执行

```mermaid
flowchart TD
  Call["命令执行（Agent 或沉浸式终端）"] --> Route{"执行面路由"}
  Route -->|默认沙箱| Alpine["沙箱 2.0 · Alpine Linux<br/>PRoot + rootfs · apk"]
  Route -->|内嵌 Termux| Termux["沙箱 2.0 · 内嵌 Termux<br/>PRoot 绑定 /data/data/com.termux/files/usr · pkg/apt"]
  Route -->|pm/am/dumpsys<br/>装包/改系统| Device["设备 Shell<br/>Shizuku / 无线 ADB"]
  Route -->|沙箱未激活| Err["拒绝执行并提示激活<br/>绝不静默回落手机"]

  Alpine --> Out["流式 stdout/stderr + 退出码"]
  Termux --> Out
  Device --> Out
```

---

## 5. 关键机制

| 机制 | 做法 | 为什么 |
|---|---|---|
| **会话 append-only** | `.jsonl` 只追加不改写既有字节；工具/计划/step/usage 均按行落盘 | 前缀缓存命中稳定（实测长任务 90–99%），避免分支改写导致缓存失效 |
| **自适应流式渲染** | 50–100ms 节流合并 + `StringBuffer` + 列表单次求值 + 大思考窗口/分段懒加载 | 解决长思考模型高速吐字时的掉帧与滑动卡顿 |
| **精简按轮次收起** | 以每轮正文汇报为边界，合并收起本轮全部工具调用 | 兼顾多轮复杂任务的整洁阅读与随时展开追溯 |
| **审批 fail-closed** | 拿不到「允许」就不执行；超时/断开/无 UI 均按拒绝并如实回传模型 | 抗幻觉与安全边界靠架构兜底，不靠提示词 |
| **实时自主档案** | `write_global_doc` 支持 `MEMORY.md` / `AGENTS.md` / `SOUL.md` + 密钥双闸 | 对话中自动沉淀偏好、纪律与人设，越用越顺手且防凭据泄漏 |
| **沙箱 2.0 双环境** | PRoot 同时支撑 Alpine rootfs 与内嵌 Termux bootstrap，可整块快照/重置 | 既轻量离线可用，又能无缝使用 Termux 生态包 |
| **密钥与隐私保护** | Key 仅存 Android Keystore；请求前支持本地敏感信息双向脱敏/还原 | BYOK 场景下密钥与隐私零裸奔 |

---

## 6. 快速开始

### 6.1 安装

从 [码云 Gitee Releases（国内默认）](https://gitee.com/theohowie/heracles/releases/tag/v1.2.1) 或 [GitHub Releases](https://github.com/theohowie/Heracles/releases/tag/v1.2.1) 下载 APK，当前版本 **v1.2.1**（2026-12-20）：

- 码云直链：[`Heracles-v1.2.1-arm64.apk`](https://gitee.com/theohowie/heracles/releases/download/v1.2.1/Heracles-v1.2.1-arm64.apk) · **54.2 MiB**（56,799,768 字节）· `versionCode 61` · **仅 arm64-v8a**
- GitHub 直链：[`Heracles-v1.2.1-arm64.apk`](https://github.com/theohowie/Heracles/releases/download/v1.2.1/Heracles-v1.2.1-arm64.apk)
- 校验：`sha256 = e72263dba1529ca89cc82483b34cdce54078badee01f4909ec72994de4711345`
- 应用内更新：安装后进入 `设置 → 关于 Heracles` 可一键直达项目官网或手动检查更新，启动时也会默认从 Gitee 自动检测新版本并弹窗展示更新日志。

要求 **Android 12（API 31）及以上**、**arm64（arm64-v8a）** 设备。已使用正式密钥签名（`CN=Heracles`）；从早期 debug 签名旧版升级需先卸载再安装。

### 6.2 配置模型（BYOK）

`设置 → 模型 → 添加`：

| 字段 | 说明 |
|---|---|
| **API 协议** | `OpenAI 兼容`（最常用）/ `Anthropic` / `Responses` |
| **Base URL** | 例如 `https://api.deepseek.com/v1`、`https://dashscope.aliyuncs.com/compatible-mode/v1`，也可自建 vLLM / Tailscale 内网服务 |
| **API Key** | 仅存 Android Keystore，只出现在请求头，不进日志 |
| **模型名** | 点「获取可用模型」自动拉取列表与上下文窗口长度 |

### 6.3 选择工作区与外观

- 侧边栏 `⊕` 支持 **选择文件夹**（SAF 授权任意目录）或 **默认工作区**（App 私有目录，免授权）。
- 前往 `设置 → 外观 → 主题` 可随时切换 **黑白 / 简洁模式 / 柔雾 / 极光 / 活力**。

### 6.4 激活沙箱 2.0（Alpine + 内嵌 Termux）

- 开启 `设置 → 通用设置 → 开发者模式` 后，进入 `设置 → 智能体 → 沙箱 2.0`，一键激活即可同时就绪 Alpine Linux 与内嵌 Termux；
- 打开右侧工作台 → **终端**，即可在黑箱内直接输入命令，随时切换 **沙箱 / Termux / 手机** 环境或自定义配色。

### 6.5 可选：手机操控与离线语音

- **手机操控**：进入 `设置 → 智能体 → 手机操控`，一键开启无障碍服务与悬浮窗，支持配合无线 ADB / Shizuku 解锁无障碍自愈与高级通道。
- **离线语音**：`设置 → 智能体 → 语音输入` 内置 14M 中文流式模型（断网可用），也可按需下载 SenseVoice 整段高精度模型。

---

## 7. 从源码构建与测试

**要求**：Flutter 3.47+（Dart SDK `^3.12.2`）· JDK 17 · Android SDK（`compileSdk 37` / `minSdk 31`）· adb。`backend/` 是**纯 Dart 包**，无需 Flutter / Android 环境即可直接测试。

```bash
# 1) 后端纯 Dart 内核测试
cd backend
dart analyze
dart test                      # 1030 项（v1.2.0 实跑）

# 2) App 静态分析与字号守卫测试
cd ../app
flutter pub get
flutter analyze                # No issues found!
flutter test test/typography_no_small_text_test.dart

# 3) 构建 Release APK（arm64）并安装
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

> ⚠️ **本地开发提示**
> - 同一时刻只运行一个 `flutter` 进程（避免 `build` 与 `test` 争抢 `app/.dart_tool/`）。
> - 修改 Kotlin 原生代码后，需执行 `flutter build apk --debug` 或 `--release` 验证编译（`flutter analyze` 仅检查 Dart）。

**v1.2.1 发布门禁（2026-12-20 实跑）**：`app` `flutter analyze` **No issues found!**；`friendly_error_i18n_test` 4/4、`typography_no_small_text_test`、`custom_mode_appendix_a_test`、`onboarding_key_and_confirm_test` 全绿；`flutter build apk --release --target-platform android-arm64`（`1.2.1+61`）成功产出正式签名包（56,799,768 B / 54.2 MiB，SHA-256 `e72263dba1529ca89cc82483b34cdce54078badee01f4909ec72994de4711345`）。

---

## 8. 目录结构

```
Heracles/
├── backend/                纯 Dart 内核（不依赖 Flutter/Android）
│   ├── lib/src/agent/      主循环、会话历史、59 个工具装配、子代理、文档/表格/报告引擎
│   ├── lib/src/bot/        多通道机器人网关（飞书 / QQ v2 / 微信 ClawBot / OneBot 11）
│   ├── lib/src/capability/ 能力抽象：文件、Shell、沙箱、网络、Git、记忆、手机操控
│   ├── lib/src/context/    上下文构建、三级压缩、记忆上下文
│   ├── lib/src/contract/   统一契约常量（ContractXxx）
│   ├── lib/src/guard/      护栏：Shell 禁令、SSRF、隐私脱敏、密钥拦截
│   ├── lib/src/prompt/     系统提示词、内置技能、记忆渲染
│   ├── lib/src/rag/        Repo-Map 代码索引与工作区词法检索
│   ├── test/               1030 项纯 Dart 单测
│   └── tool/               Headless CLI 与评测脚本
├── app/                    Flutter 应用（手机 + 平板自适应）
│   ├── lib/screens/        20 个业务页面（会话/群聊/设置/自定义模式/沙箱 2.0/语音/自动化/MCP/技能…）
│   ├── lib/widgets/        59 个 UI 组件（输入栏/终端/工作台/工具卡/灵动岛/代码编辑/像素宠物…）
│   ├── lib/services/       51 个宿主服务（AgentBridge/LocalAgent/会话/记忆/沙箱/备份/语音…）
│   ├── lib/theme/          5 套主题与 Cupertino 动效组件库
│   ├── assets/voice/       内置 14M 中文流式语音模型（约 24 MB）
│   └── android/            Android 壳 + 51 个 Kotlin 原生文件（37 bridge + 6 agent + 其余宿主文件）
├── sandbox/                端侧执行沙箱（PRoot + Alpine rootfs，见 THIRD_PARTY_NOTICES）
├── core/                   编排框架源码（MIT，见 core/VENDOR.md）
├── docs/                   对外文档：DESIGN.md · INTERFACE.md · 接口.md · CONTRIBUTING.md
├── THIRD_PARTY_NOTICES.md  第三方代码版权与许可
└── LICENSE                 GPL-3.0
```

**分支约定**：`master` = 唯一开发与发布主分支；官网落地页位于 `gh-pages` 分支（https://theohowie.github.io/Heracles/）。

---

## 9. 文档与接口

| 文档 | 内容 |
|---|---|
| [docs/DESIGN.md](docs/DESIGN.md) | 设计语言：色板、两级字阶、圆角/间距、核心组件与交互规范 |
| [docs/INTERFACE.md](docs/INTERFACE.md) | **前后端接口唯一权威**：事件流、运行 API、审批/提问、计划、上下文统计、记忆、语音、JEV、沙箱 |
| [docs/接口.md](docs/接口.md) | 同一契约的后端实现面清单 |
| [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) | 代码风格、注释与贡献规范 |

---

## 10. 已知限制与未验证

| # | 限制 / 待完善项 | 说明 |
|---|---|---|
| 1 | **旧版 debug 签名包迁移** | v1.0.9 起使用正式密钥签名（`CN=Heracles`）；早期 debug 签名旧版需卸载后安装，正式签名版本可直接覆盖升级 |
| 2 | **JEV 本地推理已下线隐藏** | JEV 决策模式当前默认走云端模型；未接线的本地下载入口已隐藏 |
| 3 | **OpenAI Responses 轨缓存复核** | OpenAI 兼容轨与 Anthropic Messages 轨（含新一代 Claude 4.6+/5.x Adaptive Thinking 多轮思考块与签名回传）均已完成真 Key 实测；OpenAI Responses 轨原生端点缓存命中待原生 Key 复核 |
| 4 | **沙箱 2.0 内嵌 Termux 首次联网激活** | Alpine rootfs 支持离线解包；内嵌 Termux bootstrap 首次激活需联网从 GitHub `termux/termux-packages` 下载，离线状态下 Alpine 仍可独立正常使用 |
| 5 | **流式语音复杂场景评测** | 内置 14M 中文流式模型满足日常断网听写；强噪声、长句或方言场景可按需下载 SenseVoice 整段模型 |
| 6 | **APK 专用构建/逆向工具默认隐藏** | `build_apk`/`apk_*` 专用封装工具默认隐藏；沙箱 T2 提供完整编译环境，可通过 shell 命令执行构建与签名 |
| 7 | **中英文界面覆盖度** | 已支持设置页中/英文实时切换，少量长说明文案仍在持续补齐英文翻译 |
| 8 | **历史 UI 测试收敛中** | GitHub Actions CI 覆盖后端纯 Dart 单测 + `flutter analyze` + 核心 widget 回归 + APK 构建；部分早期依赖旧布局假设的 UI widget 测试仍在陆续适配 |

---

## 11. 安全模型与注意事项

- **BYOK，费用自负**：推理均直连你自己的 API Key，无开发者中转服务器；可在通用设置中自定义单会话费用提醒阈值（默认 ¥5）。
- **权限最小化**：不主动申请「所有文件访问」；文件操作走 SAF 授权目录；不强停用户应用、不停 Shizuku、不擅自修改系统权限。
- **审批是最后一道闸**：高危操作先弹审批；拒绝/超时/断开一律不执行（fail-closed），并如实告知模型。
- **密钥与隐私保护**：API Key 仅存 Android Keystore 与请求头；记忆与全局档案写入具备密钥正则双闸；支持开启「本地隐私脱敏」在发出请求前自动对敏感信息双向脱敏。
- **沙箱边界**：沙箱 2.0 基于 PRoot，解决的是文件系统隔离与整块回滚，**不提供内核级 namespace/cgroup/seccomp 隔离**，请勿用于运行来源不明的恶意代码。
- **网络**：`web_fetch` 内置 SSRF 防护闸；外部网页内容在进入模型前做不可信资料边界包裹。

---

## 常见问题（FAQ）

**Q: Heracles 和普通手机 AI 聊天软件有什么区别？**
A: Heracles 是面向 Android 的**通用执行与编程智能体**，不仅能对话，还能在手机真实工作区读写代码、输出行级 Diff、在免 Root 沙箱 2.0（Alpine + 内嵌 Termux）与交互终端里跑命令、用确定性代码分析表格并导出 DOCX/PPTX/PDF、操控手机界面，并通过审批门禁守住安全边界。

**Q: Heracles 收费吗？需要 Root 吗？**
A: 完全免费且基于 GPL-3.0 开源，**不需要 Root**（支持 Android 12+ ARM64）。采用 BYOK 自带密钥模式，直连 DeepSeek、通义千问 Qwen 或任意 OpenAI 兼容 / Anthropic / Responses 接口。

**Q: 沙箱 2.0 的 Termux 需要另外去装 Termux App 吗？**
A: 不需要。v1.1.3 的沙箱 2.0 已将 Termux bootstrap 直接内嵌集成在 Heracles 内部，一键激活即可连同 Alpine 一起就绪，可直接在右侧终端或智能体任务中使用 `pkg` / `apt`。

**Q: 支持多智能体团队协作、机器人远程控制和 MCP 吗？**
A: 全部支持。可在「设置 → 智能体」中配置**多智能体团队协作**（Lead + `researcher` / `coder` / `reviewer`）、**机器人接入**（飞书 / QQ 官方 v2 / 微信 ClawBot / OneBot 11）与 **MCP 服务器**（真实 JSON-RPC 探活与工具拉取）。

> **Keywords / Topics**: `android-ai-agent`, `mobile-coding-agent`, `claude-code-android`, `codex-android`, `multi-agent`, `agent-team`, `flutter`, `dart`, `proot-sandbox`, `embedded-termux`, `byok`, `deepseek`, `qwen`, `mcp`, `onebot`, `clawbot`, `offline-asr`, `open-source`, `gpl-3.0`

---

## 12. 许可与致谢

**GNU General Public License v3.0**（见 [LICENSE](LICENSE)）。
再发布衍生作品时**必须同样以 GPL-3.0 开源**并提供源码。本项目按「现有状态」提供，**不含任何担保**。

第三方代码（`core/` 上游框架、`sandbox/` 上游沙箱、各 Flutter/Dart/Kotlin 依赖）的版权与许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 App 内「设置 → 应用 → 开源许可」。
特别感谢：Dart / Flutter / Termux / PRoot / Alpine / sherpa-onnx / SenseVoice 以及所有开源社区作者。

---

## Star History

<a href="https://www.star-history.com/#theohowie/heracles&type=date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=theohowie/heracles&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=theohowie/heracles&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=theohowie/heracles&type=date&legend=top-left" />
 </picture>
</a>
