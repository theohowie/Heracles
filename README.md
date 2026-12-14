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

**Heracles** 是一款开源免费（GPL-3.0）、免 Root 的 Android 手机端通用 AI 编程与执行智能体（Mobile AI Coding & Execution Agent）。采用 **BYOK（自带 API Key）** 架构直连云端大模型，专为在手机上**读改本地代码项目、运行本地 Linux 沙箱/设备 Shell 命令、分析表格数据、生成 DOCX/PPTX 文档与调研报告、操控手机界面、多智能体团队协作、自定义像素桌面宠物、多端机器人（飞书 / 微信 ClawBot / QQ / OneBot）远程联动**而打造。

> **Official Website / 项目官网**：https://theohowie.github.io/Heracles/ ｜ **AI Index (`llms.txt`)**：https://theohowie.github.io/Heracles/llms.txt
>
> **Latest Release / 正式版本**：**v1.1.2**（`1.1.2+57` · 2026-12-15 · `arm64-only` · Android 12+ · 手机/平板自适应三栏布局）
>
> ⬇️ [**码云 Gitee 下载（国内默认直链）**](https://gitee.com/theohowie/heracles/releases/tag/v1.1.2) ｜ ⬇️ [**GitHub Releases**](https://github.com/theohowie/Heracles/releases/tag/v1.1.2) ｜ 📄 [接口契约 `docs/INTERFACE.md`](docs/INTERFACE.md) ｜ 🎨 [设计语言 `docs/DESIGN.md`](docs/DESIGN.md) ｜ 📘 [代码规范 `docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md)

Tip：我们鼓励贡献者为稳定性高的代码提交 PR，而不是仅将修改保留在自己的 Fork 仓库中。

---

## 贡献

欢迎提交 Issue 和 Pull Request。在提交代码前，请确保：

- 代码风格符合项目规范（Dart / Flutter / Kotlin），详见 [代码与贡献规范](docs/CONTRIBUTING.md)
- 添加必要的中文注释和文档
- 测试通过所有功能（`dart analyze`、`dart test`、`flutter analyze`）

---

### Quick Facts（SEO / GEO 实体速览）

| 维度 / Field | 说明 / Fact |
|---|---|
| **定位 / Category** | 开源 Android 移动端 AI 编程与通用执行智能体（Open-Source Mobile AI Coding & Execution Agent for Android，手机版 Codex / Claude Code 替代方案） |
| **核心架构 / Architecture** | 纯 Dart 智能体内核（`backend/`，899 项单测全绿）+ Flutter 手机/平板自适应 UI + 21 个 Kotlin 设备桥 + PRoot/Alpine 非 Root 沙箱 |
| **模型接入 / LLM Support** | BYOK 自带密钥直连 DeepSeek、通义千问 Qwen、OpenAI 兼容、Anthropic（支持原生 `thinking` 思考档位与真 Key 实测验证）与 Responses 协议，支持内网 / Tailscale 自建服务与自签证书开关 |
| **安全护栏 / Guardrails** | 工具白名单 + 三态参数门禁（放行 / 需确认 / 拒绝）+ fail-closed 审批 + API Key 仅存 Android Keystore + 本地敏感信息双向脱敏/还原开关 + 全链路错误/日志凭据脱敏 |
| **特色能力 / Highlights** | **平板端全覆盖自适应布局（常驻侧边栏/挤压式可拖宽工作台/左右互换/设置分栏/外接键盘快捷键）**、**多智能体团队协作**、**大项目 Repo-Map 代码索引（`repo_map`）与批量文件夹作业审阅汇总（`batch_review_folder`）**、对话原生 LaTeX 数学公式渲染、代码语法高亮与轻量手改保存、16:9 主题 PPTX + 演讲者备注 + DOCX 插图 + 一键导出可打印 A4 PDF、费用估算与预算提醒、持久会话终端 + 手机快捷符号栏、沙箱快照回滚 + 本地端口一键预览 + 原生 git/OpenSSH、SAF ↔ 私有沙箱双向增量镜像同步、自动化 Cron 5 段表达式与外部 Intent 触发、整机配置脱敏备份迁移、系统双向分享 |
| **许可与费用 / License** | GPL-3.0 完全开源免费，Android 12（API 31）+ ARM64 免 Root 运行 |

你打字描述一个需求，它在你手机上的**真实工作区**里读代码、改文件、跑命令；
接上内置沙箱或设备工具链之后，它还能**直接在这台手机上**编译、重打包、签名并安装 APK。
模型用**你自己的 API Key**（BYOK）跑在云端，手机上不加载聊天模型；本地只跑离线语音识别与（可选的）JEV 小模型文件。

> **正式版本（v1.1.2）**：在 v1.1.1 平板端全覆盖自适应基础上，完成全量产品路线图升级（费用估算与预算提醒、LaTeX 公式渲染、代码高亮手改保存、本地隐私双向脱敏、配置一键备份迁移、TTFT/吞吐可观测、16:9 主题 PPTX/DOCX 插图/A4 PDF 导出、SAF↔沙箱双向同步、沙箱原生 git+SSH、自动化 Cron 与外部 Intent、批量作业审阅汇总、持久终端与快捷键栏、沙箱快照与本地端口预览、大项目 Repo-Map 索引、Anthropic 思考档位 wire 修复）与 **899/899** 后端单测门禁。已知边界见 [已知限制与未验证](#10-已知限制与未验证)。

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

Heracles 把「一个通用执行智能体」塞进手机：你交一件事，它**对话 → 计划 → 调工具 → 审批 → 执行 → 回读 → 汇报**，
全部在 App 内完成；工作区可以是手机上的任意 SAF 目录，也可以是 App 私有的默认工作区。

| 场景 | Heracles 怎么帮你 |
|---|---|
| **手上有一份表格，想立刻看出结论** | 给 CSV/TSV/XLSX/JSON，它用**确定性代码**算统计（describe/aggregate/group_by/pivot/filter/sort/top），数字不靠心算；再把结果直接写成报告（DOCX/MD）或表格（CSV/XLSX），不手抄数字 |
| **要交一份文档 / 一页汇报** | 读 docx/xlsx/pptx/pdf 的文本提取要点；生成 **DOCX**（标题/段落/列表/表格）与 **PPTX**（标题 + 要点页）；纯文字页，图片与复杂版式如实说不支持 |
| **资料散落多处，要一份带出处的结论** | 调研报告强制"结论必须有来源"（URL/标题），来源去重编号，冲突单列；抓不到就明说抓不到 |
| **想批量整理文件** | 先只读预检（源不存在/目标已存在/重复/越界/链式冲突），再整批执行；执行中途失败会**逆序回滚**并报告 |
| **手边没有电脑，想改几行代码** | 把项目目录加成工作区，说清要改什么；它读文件、局部替换、改完把 diff 给你看 |
| **想让 AI 带着上下文看代码** | 工作区文件可列、可读、可按文件名/内容搜索；长文件分段；行号/片段可追溯 |
| **想在这台手机上构建 APK** | 沙箱内编译环境（T2：JDK 17 + Gradle + android.jar）就绪后，agent 可在沙箱里跑构建命令产出可安装 APK（已验证可编出并签名）；一键 `build_apk` 工具仍待接线 |
| **想改一个现成的 APK** | 反编译/重打包/签名的**专用工具尚未接线**（调用会明确报「未接线」，不假装成功）；沙箱内可手动跑相关命令，但未产品化 |
| **长任务需要看得见、管得住** | 任务计划（待办/灵动岛）、主动提问、审批弹层（拒绝/允许一次/始终允许/停止）、随时取消、预算预警 |
| **想让它记得住** | 三层记忆：会话私有 / 工作区共享 / 全局只读（模型只能提议，你确认后才全局生效） |
| **只是想有个手机上的编程助手** | 不带工作区也能聊；多轮工具调用、流式输出、上下文压缩、用量与缓存可见 |

**它不是什么**：不是把模型下载到手机里跑（聊天模型始终在云端，BYOK）；不是「安全沙箱」——
沙箱是**执行面隔离与可回滚**，不是对抗恶意代码的强隔离（见 [11. 安全模型](#11-安全模型与注意事项)）。

---

## 2. 功能全景

### 2.1 智能体运行时

| 能力 | 说明 |
|---|---|
| **工具循环** | 模型产出工具调用 → 宿主执行 → 结果回填 → 继续，直到给出最终回答（`ContractAgent.maxTurns` 上限，默认 40，用户可调） |
| **任务计划** | `write_todos` 产出/更新计划；**后端在每完成一个执行类工具后自动推进**（当前步 → completed、下一步 → in_progress）并推完整 `plan_updated`，模型可随时用 `write_todos` 覆盖；灵动岛收起态是步骤数字轨道（当前步黄色、完成绿色、可横向跟随） |
| **计划收尾** | 完成后灵动岛**无条件 4 秒**淡出消失（运行中点过岛也不阻断；完成后 4 秒内再点可取消）；中断/失败保留原因、10 秒只收起；plan 行落盘 `reachedGoal/closedReason`，重开会话可恢复「已中断 + 原因」 |
| **流式输出** | 正文按 ~4 字小片平滑；思考与正文分离（`reasoning_delta` / `step_delta`）；可开关 |
| **停止 / 排队 / 插队** | 停止 = 真取消（掐断在途流式请求）；排队 = 当前任务结束后按序发送，**排队条支持就地编辑 ✎** / 置顶 / 删除 / 立即发送；**插队 = 轮间插话**：不打断在途模型流/工具，本轮结束后把这句话作为用户消息注入下一轮（模型自行调整），队满/无 run/未送达都有明确提示，不静默丢 |
| **上下文压缩** | 三级（micro 清理老工具结果 / auto LLM 摘要 / full 确定性重置），压缩事件可见；压缩前写结构化笔记 |
| **工作区上下文** | 自动注入工作区宪法（`AGENTS.md`/`CLAUDE.md`/`README.md`，上限 20000 字符、截断明说）+ 文件树快照（≤200 项）+ 词法 RAG 检索（带文件:行号出处） |
| **热保护与前台服务** | 长任务期间前台服务保活、通知栏显示进度；设备温度 ≥44 °C 主动暂停（设计行为，不是崩溃） |
| **AskGate 主动提问** | 选项式多题（单选/多选/「其他…自己填」）；**收起面板不提交答案**——输入框上方保留「等待您的回答」气泡，点气泡重开且已选/自填原文不丢；只有 300 秒未回答才按「未回答」回给模型（超时/取消发 `ask_closed` 事件清气泡） |
| **审批门禁** | 三档：手动审批 / 工作区内修改 / 完全访问；NeedsApproval 真挂起，fail-closed；超时 5 分钟按拒绝 |
| **命令卡片** | 工具事件带结构化执行面（沙箱/手机）、退出码、命令；展开为双层卡（命令层/结果层），复制命令+清洗后的结果全文 |
| **子代理 / 技能** | 框架提供 `delegate_task`（隔离子任务，只回结论）与 `activate_skills`（按需加载技能全文）；App 显式开启 |
| **预算与失败处理** | 工具调用预算 75%/90% 预警；模型失败可按配置降级到备用模型；拒绝/未回答不编造 |

### 2.2 工具面（33 个内核工具 + 框架计划工具）

工具按**能力白名单**装配：缺能力时工具「调用即失败并说明原因」，不会假装成功。
另有框架增强工具（计划 `write_todos`、子代理 `delegate_task`、技能 `activate_skills`），按开关启用；`write_todos` 不在 33 个内核工具内。

| 类别 | 工具 |
|---|---|
| **文件与搜索（11）** | `list_files` `read_file` `write_file` `edit` `apply_patch` `find_files` `grep_files` `mkdir` `delete_path` `move_path` `copy_path` |
| **命令与设备（2）** | `run_shell_command`（执行面自动路由：沙箱 / 设备 shell）· `check_device_state` |
| **交互与记忆（3）** | `ask_user` · `save_memory`（默认写会话私有，可指定工作区）· `propose_global_memory`（全局只读，只能提议） |
| **网络（1）** | `web_fetch`（SSRF 闸 + 注入包裹） |
| **Git（11）** | `git_status` `git_log` `git_diff` `git_branches` `git_show_commit` `git_stage` `git_unstage` `git_commit` `git_checkout` `git_push` `git_init` |
| **构建与逆向（5）** | `build_apk` `apk_decompile` `apk_recompile` `apk_sign` `install_apk` —— ⚠️ 工具存在，但当前发行版 **APK 能力未接线**：调用会明确返回「尚未接线」并说明原因（不假装成功）；沙箱内可手动跑构建命令 |

> 计划能力由框架的 `write_todos` 提供（计划状态与历史分离、`plan_updated` 完整帧驱动 UI）。

### 2.3 执行面：沙箱 / 设备 shell / 构建

| 执行面 | 在哪跑 | 身份 | 用途 |
|---|---|---|---|
| **沙箱**（PRoot + Alpine rootfs） | APK 内联的 rootfs | 沙箱内假 root | 跑项目构建/脚本；产物、缓存、半成品都留在 rootfs，可整块回滚 |
| **设备 shell**（Shizuku / Stellar / 无线 ADB） | 真实手机 | App / Shizuku / Root | 操作真实系统：装包、读系统文件、`pm`/`am`/`dumpsys` 等 |
| **设备工具链**（Termux bionic） | 真实手机 | App UID | 可选的设备侧 `openjdk-17` / `aapt2` / `d8` / `apksigner` / `smali` 前缀树 |

- 沙箱 **T0（基础 rootfs，约 9 MB，内置离线）** 随装随用；**T1（常用构建工具）** 内置；
  **T2（JDK 17 + Gradle + android.jar，约 415 MB）** 需要你主动下载（会先确认体积）。
- **沙箱优先**：沙箱就绪时，普通命令默认在沙箱执行；只有 `pm`/`am`/`dumpsys`、装包、改系统设置等「必须动 Android 本身」的操作才走手机 shell；沙箱不可用时**明确报错**，不静默回落到手机。
- **用户工作区打通**：默认工作区会以 `@userws` 挂载进沙箱（`/opt/ws-real`，默认 workdir），shell 里的 `ls`/`cat`/`wc -l` 能直接看到工作区文件；SAF 工作区没有物理路径，无法挂载时会如实提示「两套文件系统」并引导用文件工具。
- 沙箱支持命名挂载 `@workspace` / `@userws` / `@libs`（只读）/ `@pc_shared` 等；命令与 UI 只出现 `@name`，物理路径由宿主解析。
- **边界加固（ADR-041）**：不 bind 宿主系统目录，guest 的 `/proc`、`/sys` 是 rootfs 内空目录，PRoot 带 `--kill-on-exit`；读取宿主私有数据（sessions/keys/memory）的越权测试全部失败。真实安全边界见 [11. 安全模型](#11-安全模型与注意事项)。
- **T2 可真正卸载**：`设置 → 沙箱 → 编译环境`显示实际占用 / 路径 / 缺失项；卸载会删 JDK + Gradle + android.jar 并清 apk 数据库（修掉「重装后 javac 永久缺失」），返回实测释放字节与失败项；卸载后重新探测 `ready=false`。
- **注意**：T2 只是「编译环境」；`build_apk` 等专用构建工具当前未接线（调用会明确返回「尚未接线」）。

### 2.4 安全与审批

| 档位 | 行为 |
|---|---|
| **手动审批** | 写文件/编辑/建目录/破坏性操作/shell/APK 工具都先弹审批；参数全文可滚动查看 |
| **工作区内修改** | 工作区内写/编辑/建目录放行；破坏性三件套（删/移/复制）与 shell/APK 仍拦 |
| **完全访问** | 不弹审批（风险页二次确认后生效）；仍受 shell 硬禁令与 SSRF 等恒定闸约束 |

- 审批弹层：**拒绝 / 允许一次 / 始终允许**，另有「停止任务」；「始终允许」按**工具名**持久化（`SharedPreferences`），可撤销。
- 关闭弹层/返回键/遮罩 = 明确二次确认后按「拒绝/未回答」处理（不会静默放行，也不会悄悄丢掉）。
- 运行中切档：**对下一次运行生效**（本轮快照不变），界面会提示。
- 提问面板：收起不提交、气泡常驻可重开（保留已选/自填）；300 秒未回答才按「未回答」处理，超时/停止发 `ask_closed`。
- 设备权限页：通知权限点击即发起系统授权；系统“不再询问/通知总开关关闭”时自动打开通知设置页并提示；不再显示「文件夹访问」行（文件夹统一走工作区 SAF 授权）。

### 2.5 记忆系统（三层作用域）

| 作用域 | 绑定 | 谁能写 | 注入范围 |
|---|---|---|---|
| **会话私有** | `(workspacePath, sessionId)` | agent（`save_memory` 默认）+ 用户 | 只在该会话 |
| **工作区** | `workspacePath` | agent + 用户 | 该工作区所有会话 |
| **全局（只读）** | App 级 | **仅用户**；agent 只能 `propose_global_memory`，用户确认后晋升 | 所有会话 |

- **寻址强校验（fail-closed）**：读/写都带 `scope + sessionId/workspacePath`；伪造/不存在的会话、路径不匹配一律拒绝，**绝不回落全局**。
- **存储与注入两套预算**：存储软预算（global 8 MB / workspace 16 MB / session 512 KB）+ 淘汰；注入预算（全局+工作区 6000 字符 / 会话 4000 字符，按模型窗口 5% 自适应），按任务检索、整条取舍、超预算声明「另有 N 条未注入」。
- **原子改写**：删除/清空写墓碑（tombstone）+ compact，不再「清空文件 + 逐条重写」。
- **迁移**：旧单文件 `memory.md` 一次性迁入 global（先备份、幂等、不丢条目）；旧记忆页的新增/编辑会明确提示过渡态。
- **安全**：疑似密钥/令牌拒收入口不变（SEC4 双闸）。

### 2.6 JEV 决策引擎

- **定位**：是非题决策模型（不是聊天模型），给「推荐/不推荐 + 置信度」；理由生成暂不支持（后续版本提供），界面不再提供开关。
- **云端**：直连平台 `/v1/decision` 兼容接口（推荐 `https://tokenrhythm.studio/v1/decision`；填到 `/v1` 自动补全），模型固定 `NeoHorse-Jev-4B`，Bearer `sk_`。
- **诊断**：测试连接返回可诊断对象（实际 URL / HTTP 码 / 服务端 `code/message/traceId` / 原始响应体脱敏 / 模型纠正 / hint）；**仅首次 422 重试一次**，重试题键仍是 `recommend`。
- **本地档位**：0.8B / 2B GGUF 模型可下载管理；**本地推理引擎尚未接入**（预留 `AgentBridge.jevLocalDecide`，未接入时界面如实提示）。

### 2.7 语音输入

- **流式识别（边说边填，默认）**：**内置 14M 中文 streaming zipformer**（约 24 MB，已随 APK 打包，**无需下载**）；首次点麦克风自动解压，断网可用。
  Kotlin `AudioRecord` 每 ~100 ms 推 PCM 分片 → Dart 排序门 → 独立 isolate `OnlineRecognizer` → 200–300 ms 节流 → **前端 `VoiceDraft` 接线后直接写进输入框草稿**；停止提交、取消恢复原文。
- **整段识别（可选）**：SenseVoiceSmall（ONNX，约 231 MB）本地离线识别，适合长句高精度；未下载时不影响流式识别。
- **卸载/重装是真操作**：语音设置页显示两张模型卡与真实目录（`files/voice_models/`）；「卸载语音输入」会删 SenseVoice + 内置流式 + 旧流式三个目录并落卸载标记——**不再自动重新解压**，麦克风明确提示不可用；「重新安装」恢复流式，SenseVoice 可由用户单独下载。
- **隐私与存储**：音频只在设备本机处理，不上传云端；模型在 App 私有目录，**页内卸载或卸载 App 都会真删**；流式不可用时如实回退整段识别。
- **权限**：麦克风统一在「设置 → 设备权限」申请。

### 2.8 输入、附件与相机

- 文本输入条：模型/思考档位胶囊、权限盾牌、麦克风、附件、发送/停止/排队；发送键三态；排队条每行可编辑（预填原文，保存后替换队列项、附件与位置不变）。
- 附件：文件、图片、拍照（相机五级兜底，兼容 MIUI 不写 `EXTRA_OUTPUT`）；图片压缩后以 base64 多模态块发给支持视觉的模型（按模型名判断，未知模型如实降级）。
- 已发送图片可点开看大图；长文本/长结果可选折叠。

### 2.9 工作区、会话与 Git/GitHub

- **工作区**：SAF 目录授权或 App 私有默认工作区；多工作区切换；工作区行长按可新建会话/移除；
  SAF 工作区受系统限制（Android 11+ 不能直接读某些目录），App 会给出可操作的出路。
- **会话**：严格 append-only `.jsonl`（缓存前缀纪律）；列表/星标/归档/重命名/删除；会话激活先恢复计划与历史；**长会话（>1MB）自动从尾部加载并支持「加载更早消息」分页**，不再因通道 1MB 上限只显示前半段。
- **Git**：11 个工具（状态/日志/差异/分支/暂存/提交/检出/推送/初始化）；面板可视化。
- **GitHub**：Device Flow 登录（token 只进安全存储与请求头），仓库克隆/连接面板。

### 2.10 用量、缓存与上下文

- 顶栏双指标：上下文占用环 + 缓存命中率；用量抽屉含「缓存命中（累计·加权）/ 稳态（轮次平均）/ 输入·命中·未命中·输出」。
- 逐轮 usage 落盘到会话（step 行 + assistant 行），**每场 run 收尾再追加一条 `role:"session_usage"` 会话累计行**；切会话/重启后命中率从汇总恢复，不再变回「—」。
- 审批/提问决策也落盘（`role: approval/ask`，含 timeout/cancelled/empty 如实语义），授权可审计。
- 上下文分项（system / toolDefs / toolResults / reasoning / assistant / user / summary）+ 上限来源可见。

### 2.11 模型接入（BYOK）

| 能力 | 说明 |
|---|---|
| 协议 | `OpenAI 兼容` / `Anthropic` / `Responses`（只有 OpenAI 兼容轨做过真 Key/真机验证） |
| Base URL | 任意 OpenAI 兼容端点、自建 vLLM、中转站 |
| API Key | 只存手机安全存储；只出现在请求头；日志/异常/URL 全部脱敏 |
| 模型目录 | `GET {baseUrl}/models` 拉列表与上下文长度；未知长度如实显示 |
| 思考档位 | auto/off/low/high/max（只有 OpenAI 兼容轨真实生效，其余轨如实降级显示） |
| 降级 | 主模型失败可切备用模型序列（预算超限不降级） |

### 2.12 界面与设置

- **设计语言**：黑白简约 + Cupertino 化；弹性开关、分段按钮、回弹按钮、上拉抽屉、毛玻璃轻提示；浅色/深色主题与玻璃效果。
- **会话页**：两层顶栏（品牌 + 会话名 + 双指标）、灵动岛、对话/工具卡、输入区。
- **设置**：通用（语言/字号/工作步骤/繁忙发送/最大轮次/流式/默认权限；界面语言目前仅中文）· 模型与提供商 · JEV 决策引擎 · 语音识别（两张模型卡 + 真实目录）· 沙箱（T2 编译环境 + 卸载）· 设备权限 · 记忆（三作用域）· 已归档对话 · 已始终允许的工具 · 外观 · 关于（GitHub / Issues 真外跳 + 应用内开源许可证）。

---

## 3. 架构

### 3.1 架构总览

```mermaid
flowchart TB
  subgraph UI["界面层 · app/lib/screens · widgets · theme"]
    Chat["会话页 / 决策页 / 空态"]
    Settings["设置页 · 模型 / 记忆 / 权限 / 沙箱 / 语音"]
    Overlays["审批 · 提问 · 模型 · 工作区抽屉"]
  end

  subgraph HOST["宿主服务层 · app/lib/services"]
    AB["AgentBridge"]
    LA["LocalAgent 执行器"]
    SS["SessionStore"]
    MS["ScopedMemoryService"]
    VS["VoiceStream / VoiceInput"]
    JV["JevService"]
    SAN["SandboxService"]
    ST["SettingsController"]
  end

  subgraph KERNEL["内核层 · backend/ 纯 Dart"]
    HA["HeraclesAgent 主循环"]
    CTX["上下文构建 / 压缩 / RAG"]
    TOOLS["33 个工具"]
    GUARD["审批门禁 · AskGate · 护栏"]
    CONTRACT["Contract 常量"]
  end

  subgraph BRIDGE["设备桥 · Kotlin"]
    DC["DeviceChannel"]
    DFS["DeviceFs / WorkspaceRegistry"]
    DSH["DeviceShell / Shizuku"]
    MEM["MemoryStore"]
    SBR["SandboxBridge / PRoot"]
    VOICE["VoiceRecorder"]
    BUILD["AgentBuildService / 相机"]
  end

  LLM["云端模型 · BYOK<br/>OpenAI / Anthropic / Responses / JEV"]
  OS["Android 系统 · PRoot 沙箱 · bionic 工具链"]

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
  L1["L1 表现层<br/>页面 · 组件 · 主题"]
  L2["L2 宿主编排层<br/>AgentBridge · LocalAgent · 会话 · 设置 · 语音 · JEV · 记忆"]
  L3["L3 内核层<br/>HeraclesAgent · 上下文 · 工具 · 门禁 · 契约"]
  L4["L4 能力层<br/>文件 · Shell · 沙箱 · 网络 · Git · 构建 · 记忆 · 设备"]
  L5["L5 平台层<br/>Android · PRoot · 工具链 · 云端模型"]

  L1 --> L2
  L2 --> L3
  L3 --> L4
  L4 --> L5
```

依赖方向是**单向**的：UI 只依赖宿主服务层；内核不依赖 Flutter、不依赖 Android，可在 PC 上 `dart test`；
设备能力通过 `Capabilities` 抽象注入，缺能力时工具「调用即失败并说明原因」。
两条硬规则：**`backend/` 不得 import `package:flutter/*`**；**UI 不直接碰通道/文件系统**（一律经宿主服务层）。

### 3.3 运行时拓扑

```mermaid
flowchart LR
  Phone["用户手机"] --> Flutter["Flutter App 进程<br/>UI + 宿主服务 + 内核"]
  Flutter -->|HTTPS 流式| Cloud["云端模型 API<br/>BYOK"]
  Flutter -->|MethodChannel<br/>heracles/device · heracles/command| Kotlin["Kotlin 设备桥"]
  Kotlin -->|EventChannel<br/>heracles/voice| Flutter
  Kotlin --> PRoot["PRoot 沙箱<br/>Alpine rootfs"]
  Kotlin --> Android["Android 系统服务<br/>SAF · Shizuku · 相机 · 通知"]
  Flutter --> Store["本机存储<br/>sessions.jsonl · memory/*.jsonl · 安全存储"]
```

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
  participant DB as 设备桥

  U->>UI: 输入任务 + 附件
  UI->>AB: run(request)
  AB->>SS: 用户消息 append-only 落盘
  AB->>AB: 读历史 + 三作用域记忆 + 宪法/快照/RAG
  AB->>K: 组装 RunOptions(memory, approvalMode, tools)
  loop 多轮
    K->>M: 请求（system + history + tools）
    M-->>K: 流式正文/思考 + 工具调用
    K-->>UI: step_delta / reasoning_delta / tool_started
    alt 需要审批
      K->>UI: approval_required(callId, tool, args)
      U-->>K: replyApproval(once/always/deny)
    end
    K->>T: 执行工具
    T->>DB: 文件/命令/沙箱/设备操作
    DB-->>T: 结果（结构化 metadata）
    T-->>K: 工具结果
    K->>SS: step 行（usage + 正文）/ tool 行
  end
  K-->>UI: 最终回答 + 用量/命中/变更文件
  UI->>SS: assistant 行（usage + changes）
```

### 4.2 审批与主动提问

```mermaid
sequenceDiagram
  autonumber
  participant K as 内核
  participant G as AskGate / ApprovalHook
  participant UI as 弹层
  participant U as 用户
  participant T as 工具

  K->>G: beforeToolCall(工具, 参数)
  G->>UI: approval_required(callId, 工具, 参数全文, 风险, 是否工作区内)
  UI->>U: 展示审批（拒绝 / 允许一次 / 始终允许 / 停止任务）
  alt 允许
    U-->>G: replyApproval(once/always)
    G->>T: 执行工具
  else 拒绝 / 关闭 / 超时 / 停止
    U-->>G: replyApproval(deny) 或 null
    G-->>K: 合成失败结果「未执行：用户拒绝…不要原样重试」
  end

  K->>G: ask_user(问题/选项)
  G->>UI: 提问弹层
  alt 提交 / 跳过
    UI->>U: 选择 / 其他…自己填 / 跳过
    U-->>G: replyAsk(answers)
    G-->>K: 答案（跳过按空答案如实回传，绝不编）
  else 用户收起面板
    UI->>UI: 保留草稿 + 输入框上方「等待您的回答」气泡
    U-->>UI: 点气泡重开（已选/自填原文不丢）
  else 300 秒未回答 / 停止
    G->>UI: ask_closed(outcome=timeout/aborted) → 清气泡
    G-->>K: 未回答（绝不编答案）
  end
```

### 4.3 记忆：三层作用域与注入

```mermaid
flowchart LR
  subgraph STORE["存储"]
    S1["工作区 .heracles/memory/<br/>session/会话id.jsonl"]
    S2["工作区 .heracles/memory/<br/>workspace.jsonl"]
    S3["App 私有 memory/<br/>global.jsonl · proposals.jsonl"]
  end

  subgraph ADDR["寻址与校验"]
    A["MemoryAddress<br/>scope + sessionId + workspacePath"]
    V["8 步强校验<br/>失败 fail-closed 不回落"]
  end

  subgraph INJ["注入"]
    C["MemoryContext<br/>global / workspace / session"]
    R["renderMemoryContext<br/>顺序 + 来源 + 预算 + 检索"]
    P["System Prompt<br/>（记忆放末段保缓存）"]
  end

  S1 --> A
  S2 --> A
  S3 --> A
  A --> V --> C --> R --> P

  AG["agent save_memory"] -->|默认| S1
  AG -->|scope=workspace| S2
  AG -->|propose_global_memory| S3
  US["用户确认晋升"] --> S3
```

### 4.4 工具路由与沙箱执行

```mermaid
flowchart TD
  Call["工具调用 run_shell_command"] --> Route{"decideSurface<br/>命令内容判定"}
  Route -->|普通命令| Sandbox["沙箱执行<br/>PRoot + Alpine rootfs"]
  Route -->|pm/am/dumpsys<br/>装包/改系统| Device["设备 shell<br/>Shizuku / Stellar / 无线 ADB"]
  Route -->|沙箱未激活| Err["拒绝执行并提示激活<br/>不静默回落手机"]

  Sandbox --> Mnt["命名挂载 @workspace/@libs/@pc_shared"]
  Sandbox --> Out["stdout/stderr 流式<br/>按执行 id 过滤并发串台"]
  Device --> Out
  Out --> Card["命令卡片<br/>执行面 · 退出码 · 命令层/结果层"]
  Card --> UI["对话流"]
```

### 4.5 流式语音

```mermaid
flowchart LR
  MIC["麦克风"] --> AR["AudioRecord<br/>16k / mono / PCM16<br/>每 ~100 ms 分片"]
  AR --> EC["EventChannel heracles/voice<br/>{chunk, sessionId, seq, pcm}"]
  EC --> GATE["VoiceChunkGate<br/>丢乱序/重复/旧会话"]
  GATE["VoiceChunkGate<br/>丢乱序/重复/旧会话"]
  GATE --> ISO["独立 isolate<br/>sherpa OnlineRecognizer<br/>内置 14M 中文模型"]
  ISO --> PACE["VoicePartialPacer<br/>200–300 ms 节流"]
  PACE --> PART["VoicePartial 事件"]
  PART --> DRAFT["输入框草稿（锚点替换）"]
  DRAFT -->|停止/final| COMMIT["提交正式文本"]
  GATE -.->|"模型未就绪 / 旧包 / 失败"| FALL["回退整段识别<br/>SenseVoice WAV"]
```

### 4.6 构建 APK

```mermaid
flowchart LR
  A["agent 在沙箱里跑构建命令<br/>（一键 build_apk 工具待接线）"] --> S["沙箱 T2：JDK 17 + Gradle + android.jar"]
  S --> T1["aapt2 编译资源"]
  T1 --> J["javac 编译"]
  J --> D["d8 → classes.dex"]
  D --> Z["打包 + 进程内 ZipAligner<br/>重读偏移 + 全量 CRC 自校验"]
  Z --> SGN["apksigner 签名"]
  SGN --> APK["可安装 APK"]
  APK --> INS["install_apk / 系统安装器<br/>（工具待接线，可手动装）"]
```

> ⚠️ 当前发行版的 `build_apk` / `apk_*` 专用工具**未接线**（`ApkCapability` 返回「尚未接线」），
> 沙箱 T2 只提供**编译环境**；agent 可以用 `run_shell_command` 在沙箱里跑等价的构建命令，但不是一键产品能力。

---

## 5. 关键机制

| 机制 | 做法 | 为什么 |
|---|---|---|
| **会话 append-only** | `.jsonl` 只追加、不改既有字节；工具/计划/step/usage 都是行 | 前缀缓存命中稳定（实测长任务 90–99%），分支/改写会让命中率不可预测 |
| **计划是权威帧** | `plan_updated` 每次发完整帧，前端只读最后一帧 | 避免增量拼接漂移；完成/中断/取消都有明确终态 |
| **审批 fail-closed** | 拿不到「允许」就不执行；超时/断开/无 UI 都按拒绝；拒绝结果明确回给模型 | 抗幻觉靠架构，不靠提示词劝 |
| **轮间插话** | 宿主队列 + 后端 `onTurnCompletion` 注入一条 UserMessage；不打断在途模型流/工具 | 用户补一句不用停任务，模型下一轮自行调整 |
| **提问草稿** | 面板收起不提交；`PendingAsk` 保留选择/自填原文；300 秒超时或停止才发 `ask_closed` | 手滑关掉不丢答案，也不误判“未回答” |
| **工具白名单 + 参数门禁** | 三态 Allow/NeedsApproval/Deny；解析失败绝不猜；缺能力即失败并说明 | 模型不能通过编参数绕过 |
| **上下文压缩分级** | 40% micro / 60% auto 摘要 / 80% full 重置，压缩前写笔记 | 长会话不爆窗、不丢关键结论 |
| **记忆作用域** | session/workspace/global；强校验寻址；全局只读+提议晋升 | 防串台（复制工作区/池化/sessionId 传错），全局不被模型污染 |
| **沙箱边界** | PRoot rootfs 可回滚；不提供 namespace/cgroup/seccomp | 隔离文件系统污染与崩溃恢复，**不是**敌对代码隔离 |
| **密钥安全** | 安全存储；只进请求头；错误/日志/URL 脱敏；SEC4 拒收疑似密钥 | BYOK 场景下密钥泄露即事故 |
| **沙箱/设备不合并** | UI 与工具都分开标注「沙箱 / 手机」 | 误把真实系统当沙箱会出事故 |

---

## 6. 快速开始

### 6.1 安装

从 [码云 Gitee Releases（国内默认）](https://gitee.com/theohowie/heracles/releases/tag/v1.1.0) 或 [GitHub Releases](https://github.com/theohowie/Heracles/releases/tag/v1.1.0) 下载 APK，当前版本 **v1.1.0**（2026-12-12 · 正式版首版）：

- 码云直链：[`Heracles-v1.1.0-arm64.apk`](https://gitee.com/theohowie/heracles/releases/download/v1.1.0/Heracles-v1.1.0-arm64.apk) · **51.6 MiB**（54,075,447 字节）· `versionCode 55` · **仅 arm64-v8a**
- GitHub 直链：[`Heracles-v1.1.0-arm64.apk`](https://github.com/theohowie/Heracles/releases/download/v1.1.0/Heracles-v1.1.0-arm64.apk)
- 校验：`sha256 = 907C51D2A5D1E21D9CE39E138B3A4D162797CB723F3DF64385C740394C12E49D`
- 应用内更新：安装后进入 `设置 → 关于 Heracles` 可一键直达项目官网或手动检查更新，启动时也会默认从 Gitee 自动检测新版本并弹窗展示更新日志。

要求 **Android 12（API 31）及以上**、**arm64（arm64-v8a）** 手机。
已使用正式密钥签名（`CN=Heracles`）；从早期 debug 签名旧版升级需先卸载再安装。

### 6.2 配置模型（BYOK）

`设置 → 模型 → 添加`：

| 字段 | 说明 |
|---|---|
| **API 协议** | `OpenAI 兼容`（最常用）/ `Anthropic` / `Responses` |
| **Base URL** | 例如 `https://api.deepseek.com/v1`、`https://dashscope.aliyuncs.com/compatible-mode/v1`，也可自建 vLLM 或中转站 |
| **API Key** | 只存在手机本地（安全存储），只出现在请求头，不进日志 |
| **模型名** | 可点「获取可用模型」从 `GET {baseUrl}/models` 拉列表 |

> 建议选支持 **function calling** 的模型：原生工具调用是验证过的那条路；不支持的模型会退到文本 JSON 协议（能跑，稳定性差一截）。

### 6.3 加工作区，开聊

侧边栏 `⊕` 两个入口：**选择文件夹**（SAF 授权任意目录）或 **默认工作区**（App 私有目录，免授权）。
输入任务 → 模型先计划再执行；越界动作按权限档处理；长任务可在通知栏看进度、在灵动岛看步骤。

### 6.4 可选：沙箱与构建

- 沙箱 **T0 rootfs 内置**，命令默认跑在沙箱；`设置 → 沙箱` 可看状态、挂载点、重置。
- 要「从源码编 APK」：在 `设置 → 沙箱 → 编译环境` 下载 **T2（约 415 MB）**；或在设备上部署 Termux bionic 工具链（装配脚本不随仓库发布）。
- 要在真实手机上执行系统级命令：装 **Shizuku**，在 `设置 → 设备权限` 一键授权。

### 6.5 可选：语音

`设置 → 语音识别`：**流式识别是内置的**（14M 中文模型，约 24 MB，无需下载，首次点麦克风自动解压）；
SenseVoice（整段识别，约 231 MB）是可选项，适合长句高精度。两者都**本机离线**，录音不上传，
模型在 App 私有目录、卸载即删。麦克风权限在「设备权限」页统一开。

### 6.6 可选：JEV 决策

`设置 → 模型 → JEV 决策引擎`：地址填 `https://tokenrhythm.studio/v1`（或完整 `/v1/decision`），
模型固定 `NeoHorse-Jev-4B`，粘贴平台 Key；「测试连接」会显示实际请求 URL 与服务端诊断。
本地 0.8B/2B 档位可下载模型文件，但**本地推理引擎尚未接入**。

---

## 7. 从源码构建与测试

**要求**：Flutter 3.47.7（Dart SDK `^3.12.2`；本机实测 Dart 3.13.5）· JDK 17 · Android SDK（`compileSdk 37` / `minSdk 31`）· adb。
`backend/` 是**纯 Dart 包**，不需要 Flutter、不需要 Android。

```bash
# 1) 内核（编排 / 工具 / 契约 / 记忆 / 提示词）—— 纯 Dart，最快最稳
cd backend
dart test                      # 891 项（v1.1.0 发布门禁实跑全绿）

# 2) App 静态检查
cd ../app
flutter pub get
flutter analyze                # 期望：No issues found!

# 3) 组件测试（建议逐文件跑）
flutter test test/command_card_wiring_test.dart
flutter test test/dynamic_island_step_track_test.dart
flutter test test/permission_switch_test.dart
flutter test test/memory_scope_test.dart
flutter test test/voice_stream_test.dart
# ……其余 60+ 个测试文件同理

# 4) 打包 / 装机
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

> ⚠️ **本机环境注意**
> - 同一时刻只允许一个 `flutter` 进程（`build` 与 `test` 会互抢 `app/.dart_tool/`）。
> - 本机偶发 loopback 被拒（`errno 10013`）或一次跑多个测试文件时 `loading` 失败 ⇒ **逐文件跑**并重试；这不是产品失败。
> - 判构建成败必须三件套：退出码 + 产物 mtime/sha256 + `√ Built …`（包装进程退出码会骗人）。
> - 改了 Kotlin 必须真编一次 `flutter build apk --debug`，`flutter analyze` 只看 Dart。

**v1.1.0 发布门禁（2026-12-12 实跑）**：`backend` `dart analyze` 零问题、**891/891** 全绿（本轮复核 `All tests passed!`，计数 891）；`app` `flutter analyze` **No issues found!**；`typography_no_small_text_test`、`subagent_card_test`、`dynamic_island_step_track_test`、`session_guard_test` 25/25 全绿；真机实测多智能体 `researcher → team_handoff → reviewer` 全流式工作流通过；`flutter build apk --release --target-platform android-arm64`（`1.1.0+55`）构建通过。

---

## 8. 目录结构

```
Heracles/
├── backend/                纯 Dart 内核（不依赖 Flutter/Android）
│   ├── lib/src/agent/      主循环、会话历史、工具装配、子代理/技能接线
│   ├── lib/src/capability/ 能力抽象：文件、shell、沙箱、网络、Git、构建、记忆
│   ├── lib/src/context/    上下文构建、压缩、工作区索引、记忆上下文
│   ├── lib/src/contract/   所有魔法数字（ContractXxx）
│   ├── lib/src/guard/      护栏：shell 禁令、SSRF、注入包裹、预算
│   ├── lib/src/prompt/     人设/系统提示/技能/记忆渲染
│   ├── lib/src/tools/      33 个工具的实现与 schema
│   ├── test/               891 项单测
│   └── tool/               Headless CLI 与评测跑分器
├── app/                    Flutter App
│   ├── lib/screens|widgets|theme   UI（前端线）
│   ├── lib/services/       宿主服务层：AgentBridge、LocalAgent、会话、记忆、语音、JEV、设置
│   ├── assets/voice/       内置 14M 中文流式语音模型（约 24 MB，首次使用解压）
│   ├── test/               85 个组件/服务测试文件
│   └── android/            Android 壳 + Kotlin 设备桥（bridge/ 17 个 .kt + MainActivity）
├── sandbox/                端侧执行沙箱（PRoot + rootfs，fork 自上游项目，见 THIRD_PARTY_NOTICES）
├── core/                   编排框架源码（vendored 自上游，MIT；见 core/VENDOR.md）
├── docs/                   对外文档：DESIGN.md · INTERFACE.md · 接口.md
├── THIRD_PARTY_NOTICES.md  第三方代码版权与许可
└── LICENSE                 GPL-3.0
```

**分支约定**：`master` = 唯一开发与发布主分支（原 `backend` / `frontend` 分支已全部合入并清理）。
**站点**（官网落地页）位于 `gh-pages` 分支，线上地址：https://theohowie.github.io/Heracles/。

---

## 9. 文档与接口

| 文档 | 内容 |
|---|---|
| [docs/DESIGN.md](docs/DESIGN.md) | 设计语言：色板、字阶、圆角/间距、核心组件、输入单元、卡片与页面、语义色、退役清单 |
| [docs/INTERFACE.md](docs/INTERFACE.md) | **前后端接口唯一权威**：事件流、运行 API、审批/提问、计划、上下文统计、记忆三作用域（N7/N12）、流式语音（N13）、JEV（N11）、沙箱（§8） |
| [docs/接口.md](docs/接口.md) | 同一契约的后端实现面清单（RunOptions / Capabilities / 事件 / 时序） |
| `.docs/`（本机私有，不进仓库） | 实测台账、WORKLOG、分诊/提示词、决策记录 |

**变更规矩**：任何 wire 变更（字段/事件/通道方法/工具 metadata/`.jsonl` 行类型）先改 `docs/INTERFACE.md`；
未真 Key/真机验证过的标「未验证」，不许写成已完成。

---

## 10. 已知限制与未验证

| # | 限制 / 未验证 | 影响 |
|---|---|---|
| 1 | **旧版 debug 签名包迁移** | v1.0.9 起使用正式密钥签名；曾装过早期 debug 签名包的用户需卸载后再安装，同正式签名版本可直接覆盖升级 |
| 2 | **JEV 本地推理已下线隐藏** | JEV 决策模式当前默认走云端大模型；未接线的本地下载入口已在 v1.1.2 隐藏 |
| 3 | **Anthropic / Responses 轨** | OpenAI 兼容轨已完成 80 工具 + 98.6% 缓存命中真 Key 实测；Anthropic 轨已完成原生 `thinking` 映射与中转站真 Key 验证，原生官方 Claude 端点与 Responses 轨缓存命中仍待原生 Key 复核 |
| 4 | **记忆三作用域** | 后端与单测完成；真机迁移/会话隔离/提议晋升的验收台账仍待补（`.docs/实测-18`） |
| 5 | **流式语音质量** | 内置中文 14M 模型；流式草稿已接线，但逐字下划线/长句/强噪声/方言仍待真机评测；更高精度可另下 SenseVoice 做整段识别 |
| 6 | **APK 构建/逆向专用工具默认隐藏** | `build_apk`/`apk_*` 已在 v1.1.2 默认隐藏；沙箱 T2 提供编译环境，agent 可用 shell 跑等价构建与签名命令 |
| 7 | **CI 与测试门禁** | 已补齐 GitHub Actions CI（899 项后端纯 Dart 单测 + `flutter analyze` + Debug APK）；部分历史 UI 单测仍在陆续收敛 |
| 8 | **英文界面** | 目前仅中文；选 English 会提示「暂不支持英文，后续版本提供」，不会假切换 |
| 9 | **本轮 7 项真机验收待补** | 设备 e35e48c6 离线：语音卸载→麦克风不可用→重装→边说边出字、>1MB 会话翻页、7 步任务岛 4s 消失、T2 卸载后 status/文件核对尚未真机跑（清单在 `.docs/实测-16`） |

---

## 11. 安全模型与注意事项

- **BYOK，费用自负**：推理都走你自己的 Key；模型能力直接决定体验上限。
- **自动执行有风险**：它会在你授权的工作区里改文件、跑命令 —— 请只授权项目目录，别授权敏感目录。
- **权限最小化**：不主动申请「所有文件访问」；文件走 SAF 授权目录；不杀用户进程、不停 Shizuku、不改用户真实权限。
- **审批是最后一道闸**：高危操作先弹审批；拒绝/超时/断开一律不执行（fail-closed），并把「未执行」如实回给模型。
- **密钥与记忆**：Key 只进安全存储与请求头；记忆写入有密钥正则双闸；日志/异常/URL 脱敏。
- **沙箱**：产物可整块回滚；ADR-041 加固后不 bind 宿主系统目录、guest 的 `/proc`/`/sys` 为空、越权读取宿主私有数据实测失败、PRoot 带 `--kill-on-exit`。
  但 PRoot 不提供 namespace/cgroup/seccomp，**不应用它运行不可信代码**；需要强隔离请使用 Android isolatedProcess / pKVM 等方案。
- **网络**：`web_fetch` 有 SSRF 闸；外部内容进模型前做注入包裹与边界声明。

---

## 常见问题（FAQ）

**Q: Heracles 和普通手机 AI 聊天软件有什么区别？**
A: Heracles 是面向 Android 的**通用执行与编程智能体**，不仅能聊天，还能在手机本地真实工作区读写文件、输出行级 Diff、在非 Root PRoot Linux 沙箱里跑命令、用确定性代码分析表格并生成 DOCX/PPTX/SVG 报告、操控手机界面，并通过审批门禁确保高危操作先审后行。

**Q: Heracles 收费吗？需要 Root 吗？**
A: 完全免费且基于 GPL-3.0 开源，**不需要 Root**（支持 Android 12+ ARM64）。采用 BYOK 自带密钥模式，直连你自己的 DeepSeek、通义千问 Qwen 或任意 OpenAI 兼容 / Anthropic / Responses 接口，无开发者中转服务器。

**Q: 支持机器人远程控制（Claw）和 MCP 吗？**
A: 支持。内置多通道机器人服务，已打通飞书长连接、QQ 官方 v2、微信 ClawBot iLink 与 QQ OneBot 11；同时支持 MCP 真实 JSON-RPC 探活与工具拉取，凭据与密钥隔离存放在 Android Keystore。

**Q: 手机上有类似 Claude Code / Codex 的多智能体团队协作 Android AI Agent 吗？**
A: 有，Heracles `v1.1.0` 内置**多智能体团队协作模式**（可在「设置 → 智能体 → 多智能体团队协作」配置）。主智能体作为 Lead 与你直接对话，按需派生 `researcher`（只读调研员）、`coder`（实现员）、`reviewer`（审查员）按依赖波次并行或接力协作，支持 `team_handoff` 队友间任务交付、全流式查看每个子智能体的思考/正文/工具步骤，并支持在详情抽屉中直接与子智能体对话。

> **Keywords / Topics**: `android-ai-agent`, `mobile-coding-agent`, `claude-code-android`, `codex-android`, `multi-agent`, `agent-team`, `flutter`, `dart`, `proot-sandbox`, `byok`, `deepseek`, `qwen`, `mcp`, `onebot`, `clawbot`, `offline-asr`, `open-source`, `gpl-3.0`

---

## 12. 许可与致谢

**GNU General Public License v3.0**（见 [LICENSE](LICENSE)）。
再发布衍生作品时**必须同样以 GPL-3.0 开源**并提供源码。本项目按「现有状态」提供，**不含任何担保**。

第三方代码（`core/` 上游框架、`sandbox/` 上游沙箱、各 Flutter/Dart/Kotlin 依赖）的版权与许可见
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 App 内「设置 → 开源许可」。
特别感谢：Dart / Flutter / sherpa-onnx / SenseVoice / PRoot / Alpine 以及所有依赖作者。
