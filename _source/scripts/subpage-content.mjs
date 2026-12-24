import {
  VERSION,
  VERSION_CODE,
  RELEASE_DATE,
  APK_SIZE,
  APK_SHA256,
  GITHUB_REPO,
  GITEE_REPO,
  GITHUB_APK,
  GITEE_APK,
  SITE_ORIGIN,
} from './subpage-template.mjs';

export function buildAllSubpages() {
  return [
    // =========================================================================
    // 1. FEATURES (EN + ZH-CN)
    // =========================================================================
    {
      outRel: 'features/index.html',
      lang: 'en',
      path: '/features/',
      altPath: '/zh-cn/features/',
      enPath: '/features/',
      zhPath: '/zh-cn/features/',
      navKey: 'features',
      title: 'Features - Heracles Android AI Automation & Mobile Coding',
      description:
        'Explore Heracles features: Android AI coding, Accessibility & ADB automation, non-root PRoot + embedded Termux Sandbox 2.0, local file patching, BYOK multi-model support, offline 14M voice, and multi-agent teams.',
      eyebrow: 'CAPABILITIES · 59 VERIFIED KERNEL TOOLS',
      h1: 'Android AI Automation & Mobile Coding Features',
      lead: 'Every capability listed below is backed by real code in Heracles v1.3.0 — from repo-wide code indexing and surgical diff patching to rootless PRoot + Termux execution and Android Accessibility / ADB automation.',
      breadcrumbs: [
        { name: 'Home', url: '/en/' },
        { name: 'Features', url: '/features/' },
      ],
      toc: [
        { id: 'ai-coding', label: 'AI Coding' },
        { id: 'automation', label: 'Android Automation' },
        { id: 'sandbox', label: 'PRoot + Termux Sandbox' },
        { id: 'files', label: 'Local Files & Git' },
        { id: 'models', label: 'BYOK Multi-Model' },
        { id: 'voice-workflow', label: 'Voice & Agent Workflows' },
      ],
      bodyHtml: `
        <section id="ai-coding" class="doc-section">
          <h2>AI Coding & Mobile Local Development</h2>
          <p>Heracles turns an Android phone or tablet into a serious mobile AI coding environment without requiring a remote desktop or cloud IDE.</p>
          <div class="grid-3">
            <article class="card">
              <div>
                <span class="pill pill-accent mono">repo_map</span>
                <h3>Codebase Indexing & Search</h3>
                <p>Index large repositories with <code>repo_map</code>, locate symbols with <code>grep_files</code> and <code>find_files</code>, and read targeted line ranges with <code>read_file</code> before editing.</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">Read-before-write policy</span>
            </article>
            <article class="card">
              <div>
                <span class="pill mono">apply_patch</span>
                <h3>Surgical Line-Level Diffs</h3>
                <p>Apply targeted edits via <code>edit</code> and <code>apply_patch</code> with collapsible line-level diffs in a clean bottom sheet, plus an inline syntax-highlighted code editor for quick manual tweaks.</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">Instant /opt/ws-real sync</span>
            </article>
            <article class="card">
              <div>
                <span class="pill mono">11 git tools</span>
                <h3>Native Git Workflow</h3>
                <p>Run <code>git_status</code>, <code>git_diff</code>, <code>git_log</code>, <code>git_branches</code>, <code>git_stage</code>, <code>git_commit</code>, and <code>git_push</code> directly from agent turns or the inline terminal.</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">Native git + OpenSSH</span>
            </article>
          </div>
        </section>

        <section id="automation" class="doc-section">
          <h2>Android Automation, Accessibility & ADB Integration</h2>
          <p>Under <strong>Settings → Agent → Phone Control</strong>, Heracles exposes verifiable Android system interaction primitives without requiring root privileges.</p>
          <div class="grid-2">
            <article class="card">
              <div>
                <span class="pill pill-accent mono">phone_ui</span>
                <h3>Accessibility Service Interaction</h3>
                <p>Uses <code>HeraclesAccessibilityService</code> to inspect on-screen UI hierarchies and perform structured taps, text entry, and navigation actions when explicitly enabled by the user.</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">Opt-in Android Accessibility</span>
            </article>
            <article class="card">
              <div>
                <span class="pill mono">Shizuku · Wireless ADB</span>
                <h3>ADB & Privileged Shell Routing</h3>
                <p>Integrates <code>ShizukuManager</code> and <code>WirelessAdbBridge</code> so system shell commands route cleanly to Android Device Shell when needed, while defaulting everyday dev tasks to Sandbox 2.0.</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">Fail-closed surface routing</span>
            </article>
          </div>
        </section>

        <section id="sandbox" class="doc-section">
          <h2>Sandbox 2.0: PRoot Alpine Linux + Embedded Termux</h2>
          <p>Run real Linux toolchains, package managers, and build scripts on stock Android 12+ with zero root access.</p>
          <div class="grid-2">
            <article class="card card-dark">
              <div>
                <span class="pill mono" style="border-color:rgba(255,255,255,0.2);color:#e4e4e7;">PRoot · Alpine · Termux</span>
                <h3 style="color:#ffffff;">One-Tap Dual Linux Runtime</h3>
                <p>Activating Sandbox 2.0 sets up both a bundled offline Alpine Linux rootfs (~9 MB, with <code>apk</code>, snapshots, rollback, and localhost port preview) and an embedded Termux bootstrap bind-mounted at <code>/data/data/com.termux/files/usr</code> for <code>pkg</code> / <code>apt</code> / <code>bash</code> — no external Termux app needed.</p>
              </div>
              <span class="mono" style="font-size:11px;color:#a1a1aa;">Thermal guard auto-pauses at 44.0 °C</span>
            </article>
            <article class="card">
              <div>
                <span class="pill mono">Inline Terminal</span>
                <h3>Interactive Console Inside the Workbench</h3>
                <p>Type commands directly inside the right-pane terminal without an external input box. Switch between <strong>Sandbox / Termux / Host</strong>, use <code>Ctrl+C</code>, customize background &amp; font colors, and run built-in <code>clear</code> / <code>color</code> / <code>help</code> commands.</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">Persistent CWD &amp; environment</span>
            </article>
          </div>
        </section>

        <section id="files" class="doc-section">
          <h2>Local File Operations, Documents & Data Analysis</h2>
          <ul class="clean-list">
            <li><strong>Default Private Workspace + SAF Folders</strong>: The built-in workspace mounts directly into Sandbox 2.0 at <code>/opt/ws-real</code>. Any folder on <code>/sdcard</code> can be authorized via Android Storage Access Framework (SAF) with bidirectional incremental mirror sync.</li>
            <li><strong>Safe Batch File Ops</strong>: <code>preview_file_ops</code> runs read-only preflight checks and <code>apply_file_ops</code> rolls back in reverse order on failure.</li>
            <li><strong>Deterministic Spreadsheet &amp; Office Tools</strong>: Analyze CSV/TSV/XLSX/JSON with <code>describe</code>, <code>aggregate</code>, <code>group_by</code>, <code>pivot</code>, and <code>join_tables</code>; generate 16:9 themed PPTX with speaker notes, DOCX with embedded images, and printable A4 PDFs.</li>
          </ul>
        </section>

        <section id="models" class="doc-section">
          <h2>BYOK Multi-Model Support & MCP</h2>
          <p>Heracles never proxies your API keys through a developer server. Keys live exclusively in <strong>Android Keystore</strong> and outbound HTTP request headers.</p>
          <div class="grid-3">
            <article class="card">
              <h3>3 Wire Protocols</h3>
              <p>Built-in DeepSeek and Qwen presets plus custom endpoints for <strong>OpenAI-compatible</strong>, <strong>Anthropic</strong> (native thinking effort mapping), and <strong>Responses</strong> APIs — including LAN / Tailscale self-hosted servers.</p>
            </article>
            <article class="card">
              <h3>Real MCP JSON-RPC</h3>
              <p>Connect external Model Context Protocol servers with live JSON-RPC probing and tool discovery, guarded by double-gate environment secret blocking.</p>
            </article>
            <article class="card">
              <h3>Multi-Channel Bot Control</h3>
              <p>Control your phone agent remotely over <strong>Feishu</strong>, <strong>QQ Official v2</strong>, <strong>WeChat ClawBot iLink</strong>, and <strong>QQ OneBot 11</strong> through the same fail-closed approval pipeline.</p>
            </article>
          </div>
        </section>

        <section id="voice-workflow" class="doc-section">
          <h2>Offline Voice, Multi-Agent Teams & Workflows</h2>
          <div class="grid-2">
            <article class="card">
              <h3>Bundled 14M Offline Streaming Voice</h3>
              <p>Dictate prompts offline with zero audio uploaded to external servers. Snap photos or attach documents directly into multimodal turns.</p>
            </article>
            <article class="card">
              <h3>Multi-Agent Team & Group Chat Arena</h3>
              <p>Enable Multi-Agent Team mode so a Lead agent dispatches <code>researcher</code> (read-only), <code>coder</code>, and <code>reviewer</code> in dependency waves with <code>team_handoff</code>, or compare models side-by-side in Group Chat Arena.</p>
            </article>
          </div>
          <p style="margin-top:20px;">Next: explore the <a href="/Heracles/architecture/" style="text-decoration:underline;color:var(--text);">4-layer Heracles Architecture</a> or follow the <a href="/Heracles/docs/getting-started/" style="text-decoration:underline;color:var(--text);">Getting Started installation guide</a>.</p>
        </section>
      `,
    },
    {
      outRel: 'zh-cn/features/index.html',
      lang: 'zh-CN',
      path: '/zh-cn/features/',
      altPath: '/features/',
      enPath: '/features/',
      zhPath: '/zh-cn/features/',
      navKey: 'features',
      title: '功能详解 - Heracles Android AI 自动化与移动端开发能力',
      description:
        '全面了解 Heracles v1.3.0 真实落地功能：移动端 AI 编程、无障碍与无线 ADB 手机操控、免 Root 沙箱 2.0（PRoot + Alpine + 内嵌 Termux）、BYOK 多模型直连、14M 离线语音与多智能体团队协作。',
      eyebrow: '核心能力 · 59 个内核工具实测落地',
      h1: 'Android AI 编程、手机自动化与本地开发环境',
      lead: '本页列出的每一项能力均对应 Heracles v1.3.0 仓库中的真实实现与验证记录，不写尚未落地的规划项。',
      breadcrumbs: [
        { name: '首页', url: '/' },
        { name: '功能详解', url: '/zh-cn/features/' },
      ],
      toc: [
        { id: 'ai-coding', label: 'AI 编程与 Git' },
        { id: 'automation', label: '手机操控与 ADB' },
        { id: 'sandbox', label: '沙箱 2.0 与终端' },
        { id: 'files', label: '本地文件与办公' },
        { id: 'models', label: 'BYOK 多模型与 MCP' },
        { id: 'voice-workflow', label: '离线语音与多智能体' },
      ],
      bodyHtml: `
        <section id="ai-coding" class="doc-section">
          <h2>移动端 AI 编程与代码修改</h2>
          <p>无需远程桌面或云端 IDE，在手机与平板上直接读仓库、出 Diff、跑测试与提交 Git。</p>
          <div class="grid-3">
            <article class="card">
              <div>
                <span class="pill pill-accent mono">repo_map</span>
                <h3>代码索引与全仓检索</h3>
                <p>通过 <code>repo_map</code> 建立大项目结构索引，配合 <code>find_files</code>、<code>grep_files</code> 与按行 <code>read_file</code> 精准定位代码，严格遵守先读后改原则。</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">先读后改 · 零猜测</span>
            </article>
            <article class="card">
              <div>
                <span class="pill mono">apply_patch</span>
                <h3>行级 Diff 与内联代码编辑</h3>
                <p>通过 <code>edit</code> / <code>apply_patch</code> 原地打补丁，点击工具卡在上拉抽屉查看独立滚动的 Diff 与退出码；同时内置语法高亮轻量手改保存器。</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">自动同步 /opt/ws-real</span>
            </article>
            <article class="card">
              <div>
                <span class="pill mono">11 个 Git 工具</span>
                <h3>完整 Git 工具链</h3>
                <p>内置 <code>git_status</code>、<code>git_diff</code>、<code>git_log</code>、<code>git_stage</code>、<code>git_commit</code>、<code>git_push</code> 等 11 个受控工具，并在沙箱内提供原生 git 与 OpenSSH。</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">原生 git + OpenSSH</span>
            </article>
          </div>
        </section>

        <section id="automation" class="doc-section">
          <h2>手机界面自动化、无障碍与无线 ADB</h2>
          <p>在「设置 → 智能体 → 手机操控」中统一管理免 Root 设备交互能力，所有高危动作均受三态门禁约束。</p>
          <div class="grid-2">
            <article class="card">
              <div>
                <span class="pill pill-accent mono">phone_ui</span>
                <h3>无障碍服务 UI 交互</h3>
                <p>由 <code>HeraclesAccessibilityService</code> 提供节点树读取、点击、输入与导航能力，需用户显式授权开启，随时可停用。</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">Android Accessibility</span>
            </article>
            <article class="card">
              <div>
                <span class="pill mono">Shizuku · 无线 ADB</span>
                <h3>Shizuku 与无线 ADB 路由</h3>
                <p>集成 <code>ShizukuManager</code> 与 <code>WirelessAdbBridge</code>，普通开发命令默认走沙箱 2.0，需要系统级设备操作时按策略路由至设备 Shell。</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">明确路由 · 绝不静默降级</span>
            </article>
          </div>
        </section>

        <section id="sandbox" class="doc-section">
          <h2>沙箱 2.0（PRoot + Alpine + 内嵌 Termux）与内联终端</h2>
          <p>在未 Root 的 Android 12+ 设备上提供真正可用的 Linux 与 Termux 工具链。</p>
          <div class="grid-2">
            <article class="card card-dark">
              <div>
                <span class="pill mono" style="border-color:rgba(255,255,255,0.2);color:#e4e4e7;">PRoot · Alpine · Termux</span>
                <h3 style="color:#ffffff;">一键激活双 Linux 运行时</h3>
                <p>激活沙箱 2.0 后，同时就绪离线内置的 Alpine Linux（约 9 MB，支持 <code>apk</code>、快照回滚与 localhost 端口预览）以及从 Termux 官方源下载并绑定挂载的内嵌 Termux 环境，无需另装外部 Termux App 即可使用 <code>pkg</code> / <code>apt</code> / <code>bash</code>。</p>
              </div>
              <span class="mono" style="font-size:11px;color:#a1a1aa;">44.0 °C 温度熔断自动暂停</span>
            </article>
            <article class="card">
              <div>
                <span class="pill mono">内联交互终端</span>
                <h3>大黑箱内直接敲命令</h3>
                <p>在右侧工作台终端内直接输入命令，支持 <strong>沙箱 / Termux / 手机宿主</strong> 环境切换、<code>Ctrl+C</code> 中断、自定义背景与字体配色及 <code>clear</code> / <code>color</code> / <code>help</code> 内置命令。</p>
              </div>
              <span class="mono" style="font-size:11px;color:var(--text-faint);">持久目录与环境变量</span>
            </article>
          </div>
        </section>

        <section id="files" class="doc-section">
          <h2>本地工作区、表格分析与文档生成</h2>
          <ul class="clean-list">
            <li><strong>默认工作区 + SAF 外部目录</strong>：App 私有默认工作区直接挂载至沙箱 <code>/opt/ws-real</code>；通过系统文件选择器授权的 <code>/sdcard</code> 项目支持双向增量镜像同步。</li>
            <li><strong>安全批量文件操作</strong>：<code>preview_file_ops</code> 先做只读预检，<code>apply_file_ops</code> 失败时自动逆序回滚。</li>
            <li><strong>确定性数据与文档产出</strong>：对 CSV/TSV/XLSX/JSON 运行 <code>describe</code> / <code>aggregate</code> / <code>group_by</code> / <code>pivot</code> / <code>join_tables</code>，并生成带演讲者备注的 16:9 主题 PPTX、内嵌图片 DOCX 与可打印 A4 PDF。</li>
          </ul>
        </section>

        <section id="models" class="doc-section">
          <h2>BYOK 多模型协议、MCP 与四通道机器人</h2>
          <div class="grid-3">
            <article class="card">
              <h3>三轨云端协议</h3>
              <p>内置 DeepSeek 与通义千问 Qwen 预设，支持自定义 OpenAI 兼容、Anthropic（含思考档位映射）与 Responses 协议，以及局域网 / Tailscale 自建端点。</p>
            </article>
            <article class="card">
              <h3>MCP 真实 JSON-RPC</h3>
              <p>打通真实 MCP JSON-RPC 探活与工具拉取，环境变量密钥双闸拦截，防止凭据外泄。</p>
            </article>
            <article class="card">
              <h3>四通道远程机器人</h3>
              <p>支持飞书长连接、QQ 官方 v2、微信 ClawBot iLink 与 QQ OneBot 11，凭据独立存 Android Keystore。</p>
            </article>
          </div>
        </section>

        <section id="voice-workflow" class="doc-section">
          <h2>离线语音、多智能体协作与自动化</h2>
          <div class="grid-2">
            <article class="card">
              <h3>随包 14M 离线流式语音</h3>
              <p>断网即可边说边出字，录音全程留在本机不上传；支持拍照、相册与文档附件输入。</p>
            </article>
            <article class="card">
              <h3>多智能体团队与多模型群聊</h3>
              <p>主智能体按依赖波次派发 <code>researcher</code>（只读）/ <code>coder</code> / <code>reviewer</code>，支持 <code>team_handoff</code> 与直接向子智能体发消息；另提供微信风格多模型开放群聊模式与 5 段 Cron 定时任务。</p>
            </article>
          </div>
          <p style="margin-top:20px;">继续阅读：<a href="/Heracles/zh-cn/architecture/" style="text-decoration:underline;color:var(--text);">Heracles 四层系统架构详解</a> 或 <a href="/Heracles/zh-cn/docs/getting-started/" style="text-decoration:underline;color:var(--text);">安装与快速上手指南</a>。</p>
        </section>
      `,
    },

    // =========================================================================
    // 2. ARCHITECTURE (EN + ZH-CN)
    // =========================================================================
    {
      outRel: 'architecture/index.html',
      lang: 'en',
      path: '/architecture/',
      altPath: '/zh-cn/architecture/',
      enPath: '/architecture/',
      zhPath: '/zh-cn/architecture/',
      navKey: 'architecture',
      title: 'Architecture - Heracles Android AI Agent Runtime & Guardrails',
      description:
        'Deep dive into Heracles Android AI Agent architecture: pure Dart agent kernel (1,030 unit tests), 51 Kotlin native bridges, PRoot + Termux Sandbox 2.0, append-only JSONL sessions, and fail-closed security boundaries.',
      eyebrow: 'SYSTEM ARCHITECTURE · 4-LAYER DESIGN',
      h1: 'Android AI Agent Architecture & Runtime',
      lead: 'Heracles separates UI, agent orchestration, and Android OS bridges into four strict layers so safety, prompt-cache stability, and testability are guaranteed by architecture rather than prompt luck.',
      breadcrumbs: [
        { name: 'Home', url: '/en/' },
        { name: 'Architecture', url: '/architecture/' },
      ],
      toc: [
        { id: 'layers', label: '4-Layer Stack' },
        { id: 'routing', label: 'Execution Routing' },
        { id: 'context', label: 'Append-Only Context' },
        { id: 'security', label: 'Security Boundaries' },
      ],
      bodyHtml: `
        <section id="layers" class="doc-section">
          <h2>Four-Layer Engineering Stack</h2>
          <table class="spec-table">
            <thead>
              <tr>
                <th>Layer</th>
                <th>Module Path</th>
                <th>Responsibility & Verified Scale</th>
              </tr>
            </thead>
            <tbody>
              <tr>
                <td><strong>1. Adaptive UI</strong></td>
                <td class="mono">app/lib/screens · widgets · theme</td>
                <td>19 screens, 56 widgets, 5 themes (B&amp;W, Minimal Mode, Mist, Aurora, Vitality), phone drawer (&lt;600dp) and 3-pane tablet workbench.</td>
              </tr>
              <tr>
                <td><strong>2. Host Services</strong></td>
                <td class="mono">app/lib/services</td>
                <td>47 host services including <code>AgentBridge</code>, <code>SessionStore</code>, <code>SandboxService</code>, <code>AgentDocsService</code>, <code>VoiceStream</code>, <code>BotService</code>, and <code>ConfigBackupService</code>.</td>
              </tr>
              <tr>
                <td><strong>3. Pure Dart Kernel</strong></td>
                <td class="mono">backend/ (heracles_backend)</td>
                <td>Zero Flutter or Android imports. Houses <code>HeraclesAgent</code>, <strong>59 kernel tools</strong>, 3-stage compaction, <code>RepoMap</code>, and three-state guardrails. Verified by <strong>1,030 passing pure Dart unit tests</strong>.</td>
              </tr>
              <tr>
                <td><strong>4. Native Android Bridge</strong></td>
                <td class="mono">app/android/.../kotlin</td>
                <td><strong>51 Kotlin files</strong> (33 bridge modules + 6 foreground agent modules + <code>MainActivity</code>) covering <code>SandboxBridge</code>, <code>EmbeddedTermuxRuntime</code>, <code>HeraclesAccessibilityService</code>, <code>DeviceFs</code>, <code>ShizukuManager</code>, and <code>WirelessAdbBridge</code>.</td>
              </tr>
            </tbody>
          </table>
        </section>

        <section id="routing" class="doc-section">
          <h2>Execution Surface Routing (PRoot, Termux, ADB & Accessibility)</h2>
          <p>Every shell or UI action passes through explicit surface routing before execution:</p>
          <pre class="code-block">Command / Action (Agent Tool Call or Inline Terminal)
  │
  ├── Default Dev Route ───▶ Sandbox 2.0 · Alpine Linux (PRoot · apk · /opt/ws-real)
  ├── Termux Route ────────▶ Sandbox 2.0 · Embedded Termux (PRoot · pkg / apt / bash)
  ├── Android System Ops ──▶ Device Shell (Shizuku / Wireless ADB) or Accessibility Service
  └── Sandbox Inactive ────▶ Explicit fail-closed error + activation prompt (never silently falls back)</pre>
          <p>Long-running sessions execute inside dedicated Android foreground services so tasks survive app backgrounding, while a hardware thermal monitor automatically pauses heavy builds at <strong>≥ 44.0 °C</strong>.</p>
        </section>

        <section id="context" class="doc-section">
          <h2>Append-Only Sessions & Three-Stage Compaction</h2>
          <div class="grid-2">
            <article class="card">
              <h3>Immutable Prefix for 90–99% Cache Hit</h3>
              <p>Conversation history is persisted as strict append-only <code>.jsonl</code> logs. Because prior turns are never rewritten mid-session, cloud LLM prompt-cache hit rates stay at 90–95% cumulative and 96–99% steady state on long coding runs.</p>
            </article>
            <article class="card">
              <h3>Single 85% Compaction Pipeline</h3>
              <p>Compaction triggers only at the 85% context threshold (tunable via <code>/autocompact 0.05–0.95</code> or triggered on demand via <code>/compact</code>) in three ordered stages: micro-compaction → local session memory → structured API summary.</p>
            </article>
          </div>
        </section>

        <section id="security" class="doc-section">
          <h2>Fail-Closed Security Boundaries & Honest Caveats</h2>
          <ul class="clean-list">
            <li><strong>Tool Allowlist &amp; Three-State Parameter Gate</strong>: Every tool call is validated against strict schemas and classified as <code>Allow</code>, <code>NeedsApproval</code>, or <code>Deny</code>. Unapproved, timed-out, or malformed calls never execute — zero guessing on parse failure.</li>
            <li><strong>Keystore-Only Credentials</strong>: API keys and bot tokens live in Android Keystore and outbound request headers only, with full-pipeline URL/log redaction and optional local reversible privacy masking.</li>
            <li><strong>Honest Sandbox Boundary</strong>: PRoot Sandbox 2.0 provides <em>filesystem isolation and snapshot rollback</em>, not a kernel-level hostile-code security sandbox. Do not run untrusted adversarial binaries without review.</li>
          </ul>
          <p>Source code &amp; protocol spec: <a href="${GITHUB_REPO}/blob/master/docs/INTERFACE.md" target="_blank" rel="noopener noreferrer" data-track-event="documentation_click" style="text-decoration:underline;color:var(--text);">docs/INTERFACE.md on GitHub ↗</a> · <a href="/Heracles/docs/getting-started/" style="text-decoration:underline;color:var(--text);">Getting Started Guide</a>.</p>
        </section>
      `,
    },
    {
      outRel: 'zh-cn/architecture/index.html',
      lang: 'zh-CN',
      path: '/zh-cn/architecture/',
      altPath: '/architecture/',
      enPath: '/architecture/',
      zhPath: '/zh-cn/architecture/',
      navKey: 'architecture',
      title: '系统架构 - Heracles 纯 Dart 内核、沙箱 2.0 与安全边界',
      description:
        '深入解析 Heracles Android AI 智能体四层架构：纯 Dart 内核（1,030 项单测、59 个内核工具）、51 个 Kotlin 原生桥接文件、PRoot + 内嵌 Termux 沙箱路由与故障闭锁安全边界。',
      eyebrow: '系统架构 · 四层工程设计',
      h1: 'Heracles Android AI 智能体架构与运行时',
      lead: 'Heracles 将界面层、宿主服务层、纯 Dart 智能体内核与 Kotlin 设备桥严格解耦，用架构级门禁而非提示词约束来保障端侧执行可靠性。',
      breadcrumbs: [
        { name: '首页', url: '/' },
        { name: '系统架构', url: '/zh-cn/architecture/' },
      ],
      toc: [
        { id: 'layers', label: '四层模块分工' },
        { id: 'routing', label: '执行表面路由' },
        { id: 'context', label: '只追加上下文' },
        { id: 'security', label: '安全边界' },
      ],
      bodyHtml: `
        <section id="layers" class="doc-section">
          <h2>四层工程架构</h2>
          <table class="spec-table">
            <thead>
              <tr>
                <th>分层</th>
                <th>源码目录</th>
                <th>职责与当前实测规模</th>
              </tr>
            </thead>
            <tbody>
              <tr>
                <td><strong>1. 自适应界面层</strong></td>
                <td class="mono">app/lib/screens · widgets · theme</td>
                <td>19 个页面、56 个组件、5 套主题（黑白 / 简洁模式 / 雾霭 / 极光 / 活力），手机端抽屉布局（&lt;600dp）与平板三栏挤压式工作台。</td>
              </tr>
              <tr>
                <td><strong>2. 宿主服务层</strong></td>
                <td class="mono">app/lib/services</td>
                <td>47 个宿主服务，涵盖 <code>AgentBridge</code>、<code>SessionStore</code>、<code>SandboxService</code>、<code>AgentDocsService</code>、<code>VoiceStream</code>、<code>BotService</code> 等。</td>
              </tr>
              <tr>
                <td><strong>3. 纯 Dart 内核</strong></td>
                <td class="mono">backend/ (heracles_backend)</td>
                <td>零 Flutter / Android 依赖，集中实现 <code>HeraclesAgent</code>、<strong>59 个内核工具</strong>、三步压缩流水线、<code>RepoMap</code> 与三态门禁，由 <strong>1,030 项纯 Dart 单元测试</strong>持续回归。</td>
              </tr>
              <tr>
                <td><strong>4. Kotlin 原生桥</strong></td>
                <td class="mono">app/android/.../kotlin</td>
                <td><strong>51 个 Kotlin 文件</strong>（33 个桥接模块 + 6 个后台前台服务模块 + <code>MainActivity</code>），包含 <code>SandboxBridge</code>、<code>EmbeddedTermuxRuntime</code>、<code>HeraclesAccessibilityService</code>、<code>ShizukuManager</code> 与 <code>WirelessAdbBridge</code>。</td>
              </tr>
            </tbody>
          </table>
        </section>

        <section id="routing" class="doc-section">
          <h2>执行表面路由（PRoot / Termux / 设备 Shell / 无障碍）</h2>
          <pre class="code-block">命令 / 动作（智能体工具调用 或 内联终端输入）
  │
  ├── 默认开发路由 ──▶ 沙箱 2.0 · Alpine Linux（PRoot · apk · /opt/ws-real）
  ├── Termux 路由 ───▶ 沙箱 2.0 · 内嵌 Termux（PRoot · pkg / apt / bash）
  ├── 安卓系统操作 ──▶ 设备 Shell（Shizuku / 无线 ADB）或 无障碍服务
  └── 沙箱未激活 ────▶ 明确失败并提示激活（绝不静默降级到宿主）</pre>
          <p>后台双引擎通过 Android 前台服务保活长任务；设备温度达到 <strong>44.0 °C</strong> 时触发设计态温度熔断自动暂停构建，防止硬件过热降频。</p>
        </section>

        <section id="context" class="doc-section">
          <h2>严格 Append-Only 会话与三步压缩流水线</h2>
          <div class="grid-2">
            <article class="card">
              <h3>90–99% 云端前缀缓存命中</h3>
              <p>会话日志采用严格 append-only 的 <code>.jsonl</code> 格式，永不中途改写历史消息，真机实测长任务累计缓存命中率 90–95%，稳态达 96–99%。</p>
            </article>
            <article class="card">
              <h3>85% 单阈值三步压缩</h3>
              <p>占用未到阈值前不改动历史；到达 85%（可通过 <code>/autocompact</code> 调整或 <code>/compact</code> 手动触发）后依次执行微压缩 → 本地会话记忆 → 结构化 API 摘要。</p>
            </article>
          </div>
        </section>

        <section id="security" class="doc-section">
          <h2>故障闭锁安全模型与边界说明</h2>
          <ul class="clean-list">
            <li><strong>白名单 + 三态参数门禁</strong>：所有工具按 <code>Allow / NeedsApproval / Deny</code> 裁决；超时、取消或参数解析失败均拒绝执行，绝不猜测意图。</li>
            <li><strong>Keystore 托管与脱敏</strong>：API Key 与机器人凭据仅存于 Android Keystore 与请求头，不进日志，并支持本地可逆隐私脱敏开关。</li>
            <li><strong>沙箱边界如实说明</strong>：PRoot 沙箱 2.0 的定位是<em>文件系统隔离与快照回滚</em>，并非内核级恶意代码隔离沙箱；高危外部脚本仍需审阅后放行。</li>
          </ul>
          <p>查看契约文档：<a href="${GITHUB_REPO}/blob/master/docs/INTERFACE.md" target="_blank" rel="noopener noreferrer" data-track-event="documentation_click" style="text-decoration:underline;color:var(--text);">GitHub docs/INTERFACE.md ↗</a> · <a href="/Heracles/zh-cn/docs/getting-started/" style="text-decoration:underline;color:var(--text);">安装与快速上手</a>。</p>
        </section>
      `,
    },

    // =========================================================================
    // 3. GETTING STARTED (EN + ZH-CN)
    // =========================================================================
    {
      outRel: 'docs/getting-started/index.html',
      lang: 'en',
      path: '/docs/getting-started/',
      altPath: '/zh-cn/docs/getting-started/',
      enPath: '/docs/getting-started/',
      zhPath: '/zh-cn/docs/getting-started/',
      navKey: 'getting-started',
      title: 'Installation & Getting Started - Heracles Android AI Agent',
      description:
        'Step-by-step guide to install Heracles v1.3.0 ARM64 APK on Android 12+ (non-root), verify SHA-256 checksum, configure BYOK LLM API keys, activate Sandbox 2.0, and troubleshoot common issues.',
      eyebrow: `DOCUMENTATION · RELEASE ${VERSION} (${RELEASE_DATE})`,
      h1: 'Install & Get Started with Heracles',
      lead: 'Go from APK download to your first verified code edit or Android automation workflow in minutes. No root access or subscription required.',
      breadcrumbs: [
        { name: 'Home', url: '/en/' },
        { name: 'Getting Started', url: '/docs/getting-started/' },
      ],
      toc: [
        { id: 'requirements', label: 'Requirements' },
        { id: 'download', label: 'Download APK' },
        { id: 'configure', label: 'Initial Setup' },
        { id: 'sandbox-setup', label: 'Sandbox 2.0 & Phone Control' },
        { id: 'troubleshooting', label: 'Troubleshooting' },
      ],
      bodyHtml: `
        <section id="requirements" class="doc-section">
          <h2>System Requirements</h2>
          <table class="spec-table">
            <tbody>
              <tr><th>Operating System</th><td>Android 12 (API 31) or higher</td></tr>
              <tr><th>CPU Architecture</th><td>ARM64 (<code>arm64-v8a</code>) only — 32-bit <code>armeabi-v7a</code> and <code>x86_64</code> emulators are not supported</td></tr>
              <tr><th>Root Access</th><td><strong>Not required</strong> (runs via user-space PRoot + SAF)</td></tr>
              <tr><th>LLM API Key (BYOK)</th><td>Your own API key from DeepSeek, Qwen, Anthropic, OpenAI, or any OpenAI-compatible / self-hosted endpoint</td></tr>
            </tbody>
          </table>
        </section>

        <section id="download" class="doc-section">
          <h2>Step 1: Download & Verify Heracles ${VERSION} APK</h2>
          <p>Both mirrors serve the identical release-signed APK (<code>CN=Heracles</code>, ${APK_SIZE}, <code>versionCode ${VERSION_CODE}</code>):</p>
          <div style="display:flex;flex-wrap:wrap;gap:12px;margin:18px 0;">
            <a href="${GITHUB_APK}" class="btn-primary" data-track-event="apk_download" data-track-mirror="github" data-track-location="getting_started">Download from GitHub (${APK_SIZE}) ↓</a>
            <a href="${GITEE_APK}" class="btn-outline" data-track-event="apk_download" data-track-mirror="gitee" data-track-location="getting_started">Download from Gitee Mirror (CN) ↓</a>
            <a href="${GITHUB_REPO}/releases/tag/${VERSION}" target="_blank" rel="noopener noreferrer" class="btn-outline" data-track-event="release_click">GitHub Release Page ↗</a>
          </div>
          <p class="mono" style="font-size:12px;word-break:break-all;">SHA-256: ${APK_SHA256}</p>
        </section>

        <section id="configure" class="doc-section">
          <h2>Step 2: Complete 6-Step Onboarding & Model Setup</h2>
          <ol class="clean-list" style="list-style:decimal;padding-left:22px;">
            <li><strong>Launch &amp; Permissions</strong>: Follow the 6-step onboarding wizard to check storage access, offline 14M voice readiness, and default preferences.</li>
            <li><strong>Add Your Model (BYOK)</strong>: Open <strong>Settings → Models → Add</strong>. Pick a built-in DeepSeek or Qwen preset, or add a custom third-party provider (OpenAI-compatible, Anthropic, or Responses). Keys are stored strictly in Android Keystore.</li>
            <li><strong>Authorize a Workspace</strong>: Start immediately in the default private workspace (auto-mounted to <code>/opt/ws-real</code>) or tap <strong>Add Workspace</strong> to grant any project folder on <code>/sdcard</code> via Android SAF.</li>
          </ol>
        </section>

        <section id="sandbox-setup" class="doc-section">
          <h2>Step 3: Activate Sandbox 2.0 & Phone Control</h2>
          <div class="grid-2">
            <article class="card">
              <h3>Sandbox 2.0 (Alpine + Embedded Termux)</h3>
              <p>Enable <strong>Developer Mode</strong> in General Settings, then go to <strong>Settings → Agent → Sandbox 2.0</strong> and tap Activate. This unpacks offline Alpine Linux and fetches the matching embedded Termux bootstrap automatically.</p>
            </article>
            <article class="card">
              <h3>Phone Control (Accessibility / Shizuku / ADB)</h3>
              <p>Open <strong>Settings → Agent → Phone Control</strong> to grant Accessibility Service, Overlay permission, or pair Shizuku / Wireless ADB for UI automation and device shell commands.</p>
            </article>
          </div>
        </section>

        <section id="troubleshooting" class="doc-section">
          <h2>Common Troubleshooting</h2>
          <div class="callout">
            <strong>Upgrade fails with signature conflict ("App not installed"):</strong><br />
            Heracles ${VERSION} uses the official release key (<code>CN=Heracles</code>). If you previously installed an early debug-signed build, uninstall the old debug APK first (export any needed configs via <em>Settings → App → Backup &amp; Export</em>), then install ${VERSION}.
          </div>
          <ul class="clean-list">
            <li><strong>API returns 400 or 404</strong>: Verify the Base URL format and protocol track (OpenAI Chat Completions vs Anthropic vs Responses). Self-hosted LAN endpoints with self-signed certificates can toggle the self-signed certificate option in provider settings.</li>
            <li><strong>Shell command cannot see edited files</strong>: Use the default private workspace (mounted at <code>/opt/ws-real</code>) or enable SAF ↔ Sandbox bidirectional mirror sync for external <code>/sdcard</code> folders.</li>
            <li><strong>Build paused with temperature notice</strong>: Automatic thermal protection pauses builds at ≥ 44.0 °C; wait briefly for the device to cool and resume.</li>
          </ul>
          <p>More questions? See the <a href="/Heracles/faq/" style="text-decoration:underline;color:var(--text);">Developer FAQ</a> or <a href="/Heracles/changelog/" style="text-decoration:underline;color:var(--text);">Release Changelog</a>.</p>
        </section>
      `,
    },
    {
      outRel: 'zh-cn/docs/getting-started/index.html',
      lang: 'zh-CN',
      path: '/zh-cn/docs/getting-started/',
      altPath: '/docs/getting-started/',
      enPath: '/docs/getting-started/',
      zhPath: '/zh-cn/docs/getting-started/',
      navKey: 'getting-started',
      title: '安装与快速上手 - Heracles Android AI 智能体指南',
      description:
        'Heracles v1.3.0 完整安装与上手教程：Android 12+ ARM64 免 Root 下载、SHA-256 校验、BYOK 模型配置、沙箱 2.0（Alpine + 内嵌 Termux）激活与常见故障排查。',
      eyebrow: `使用文档 · 当前版本 ${VERSION}（${RELEASE_DATE}）`,
      h1: '安装与快速上手指南',
      lead: '几分钟内在 Android 手机或平板上完成 Heracles 安装、模型密钥配置、沙箱 2.0 激活与首次代码修改。',
      breadcrumbs: [
        { name: '首页', url: '/' },
        { name: '快速上手', url: '/zh-cn/docs/getting-started/' },
      ],
      toc: [
        { id: 'requirements', label: '环境要求' },
        { id: 'download', label: '下载与校验' },
        { id: 'configure', label: '初始配置' },
        { id: 'sandbox-setup', label: '沙箱 2.0 与手机操控' },
        { id: 'troubleshooting', label: '故障排查' },
      ],
      bodyHtml: `
        <section id="requirements" class="doc-section">
          <h2>环境要求</h2>
          <table class="spec-table">
            <tbody>
              <tr><th>系统版本</th><td>Android 12（API 31）及以上</td></tr>
              <tr><th>芯片架构</th><td>仅支持 ARM64（<code>arm64-v8a</code>），不支持 32 位老旧机型或 x86_64 模拟器</td></tr>
              <tr><th>Root 权限</th><td><strong>完全不需要 Root</strong>（基于用户态 PRoot 与系统 SAF 授权）</td></tr>
              <tr><th>大模型密钥（BYOK）</th><td>自备 DeepSeek、通义千问 Qwen、Anthropic 或任意 OpenAI 兼容服务商 API Key</td></tr>
            </tbody>
          </table>
        </section>

        <section id="download" class="doc-section">
          <h2>第一步：下载并校验 ${VERSION} 安装包</h2>
          <p>码云与 GitHub 均为同一份正式签名包（<code>CN=Heracles</code>，${APK_SIZE}，<code>versionCode ${VERSION_CODE}</code>），无任何中转页：</p>
          <div style="display:flex;flex-wrap:wrap;gap:12px;margin:18px 0;">
            <a href="${GITEE_APK}" class="btn-primary" data-track-event="apk_download" data-track-mirror="gitee" data-track-location="getting_started_zh">码云 Gitee 直链下载（${APK_SIZE}）↓</a>
            <a href="${GITHUB_APK}" class="btn-outline" data-track-event="apk_download" data-track-mirror="github" data-track-location="getting_started_zh">GitHub 源站下载 ↓</a>
            <a href="${GITEE_REPO}/releases/tag/${VERSION}" target="_blank" rel="noopener noreferrer" class="btn-outline" data-track-event="release_click">查看发布说明 ↗</a>
          </div>
          <p class="mono" style="font-size:12px;word-break:break-all;">SHA-256: ${APK_SHA256}</p>
        </section>

        <section id="configure" class="doc-section">
          <h2>第二步：六步引导与 BYOK 模型配置</h2>
          <ol class="clean-list" style="list-style:decimal;padding-left:22px;">
            <li><strong>完成初始引导</strong>：首次打开按 6 步向导检查权限、确认随包 14M 离线语音模型与主题偏好。</li>
            <li><strong>添加大模型</strong>：进入「设置 → 模型 → 添加」，选择 DeepSeek / Qwen 或添加第三方服务商（支持 OpenAI 兼容 / Anthropic / Responses 三轨协议）。密钥仅保存在 Android Keystore 中。</li>
            <li><strong>授权工作区</strong>：可直接使用默认工作区（自动挂载至沙箱 <code>/opt/ws-real</code>），或通过系统文件选择器授权 <code>/sdcard</code> 上的已有代码项目。</li>
          </ol>
        </section>

        <section id="sandbox-setup" class="doc-section">
          <h2>第三步：激活沙箱 2.0 与手机操控</h2>
          <div class="grid-2">
            <article class="card">
              <h3>激活沙箱 2.0（Alpine + 内嵌 Termux）</h3>
              <p>在「通用设置」中开启开发者模式，随后进入「设置 → 智能体 → 沙箱 2.0」点击激活，即可一键就绪离线 Alpine Linux 与内嵌 Termux 环境。</p>
            </article>
            <article class="card">
              <h3>配置手机操控（无障碍 / Shizuku / 无线 ADB）</h3>
              <p>进入「设置 → 智能体 → 手机操控」，按需开启无障碍服务、悬浮窗或配对 Shizuku / 无线 ADB，用于界面自动化与设备级命令执行。</p>
            </article>
          </div>
        </section>

        <section id="troubleshooting" class="doc-section">
          <h2>常见故障排查</h2>
          <div class="callout">
            <strong>安装提示“签名冲突 / 应用未安装”：</strong><br />
            ${VERSION} 使用正式发布签名（<code>CN=Heracles</code>）。若之前装过早期 debug 签名测试包，请先在「设置 → 应用 → 备份与导出」保存脱敏配置，卸载旧包后再安装新版。
          </div>
          <ul class="clean-list">
            <li><strong>模型请求报 400 / 404</strong>：请核对服务商协议类型（OpenAI / Anthropic / Responses）与 Base URL 是否正确；局域网自签证书端点可在服务商设置中开启自签证书选项。</li>
            <li><strong>命令看不到刚改的文件</strong>：请使用默认工作区（直挂 <code>/opt/ws-real</code>），或为 SAF 目录启用双向增量镜像同步。</li>
            <li><strong>构建触发温度暂停</strong>：当设备温度达到 44.0 °C 时，系统会自动暂停重负载构建以保护硬件，待降温后可继续。</li>
          </ul>
          <p>更多问题请查看 <a href="/Heracles/zh-cn/faq/" style="text-decoration:underline;color:var(--text);">常见问题 FAQ</a> 或 <a href="/Heracles/zh-cn/changelog/" style="text-decoration:underline;color:var(--text);">版本更新日志</a>。</p>
        </section>
      `,
    },

    // =========================================================================
    // 4. FAQ (EN + ZH-CN)
    // =========================================================================
    (() => {
      const enFaqs = [
        {
          q: 'What is Heracles?',
          a: 'Heracles is an open-source (GPL-3.0), rootless Android AI Agent and mobile development environment. It brings a full agent loop (plan → tool call → approval → execute → verify) directly to Android phones and tablets, powered by a 98 built-in tools and a pure Dart kernel (59 kernel tools, 1,030 unit tests), 51 Kotlin native bridge files, and Sandbox 2.0 (PRoot + Alpine + embedded Termux).',
        },
        {
          q: 'Is Heracles open source and free?',
          a: 'Yes. Heracles is 100% free and licensed under GPL-3.0 with full source code on GitHub and Gitee. There are no subscriptions, paywalls, or proxy markups — you connect directly to your chosen LLM provider via BYOK (Bring Your Own Key).',
        },
        {
          q: 'Does Heracles require root?',
          a: 'No. Heracles is designed for stock, non-root Android devices. Linux commands run inside user-space PRoot containers (Alpine Linux and embedded Termux), local projects are accessed via Android SAF or the built-in workspace, and optional system automation uses Android Accessibility, Shizuku, or Wireless ADB.',
        },
        {
          q: 'Which Android versions and devices are supported?',
          a: 'Heracles requires Android 12 (API 31) or higher on 64-bit ARM64 (arm64-v8a) phones, foldables, and tablets. Legacy 32-bit armeabi-v7a and x86_64 devices are not supported.',
        },
        {
          q: 'Does Heracles support local AI models?',
          a: 'Heracles does not run local chat LLMs on-device — conversational and coding intelligence runs in cloud or self-hosted LLMs via BYOK (including LAN or Tailscale endpoints you host yourself). For voice input, Heracles bundles a 14M offline streaming speech recognition (ASR) model that runs 100% locally without internet.',
        },
        {
          q: 'How does Android automation work in Heracles?',
          a: 'Under Settings → Agent → Phone Control, you can enable Android Accessibility Service for structured UI inspection and tap/text automation (phone_ui), alongside Shizuku and Wireless ADB bridges for device shell commands. High-impact actions remain protected by the three-state fail-closed approval gate.',
        },
        {
          q: 'How can I connect my own LLM API?',
          a: 'Open Settings → Models → Add. You can use built-in DeepSeek and Qwen presets or configure any custom provider with your own Base URL, model ID, and API key across OpenAI-compatible, Anthropic, and Responses protocols. API keys are stored only in Android Keystore and sent directly in request headers.',
        },
        {
          q: 'How is Heracles different from Termux?',
          a: 'Termux is a terminal emulator that gives you a Linux shell on Android. Heracles is an AI agent that can use a Linux environment for you: it embeds a Termux toolchain inside Sandbox 2.0 (PRoot + Alpine + embedded Termux), and adds a pure Dart agent kernel with 98 built-in tools, multi-agent collaboration, approval gates, and phone automation on top. If you want to type commands yourself, Termux is enough; if you want an agent to read code, edit files, and run commands on your phone, that is what Heracles adds.',
        },
        {
          q: 'Can I run Claude Code or Codex on my phone? How does Heracles relate to them?',
          a: 'Claude Code and Codex are desktop/server coding agents and do not officially run on Android phones. Heracles is an independent open-source project that brings a similar agent loop (plan, tool call, approval, execute, verify) natively to Android: you bring your own API key (BYOK) for Claude, GPT-compatible, DeepSeek, Qwen, or other models, and the agent runs on-device with a rootless Linux sandbox. It is not affiliated with Anthropic or OpenAI.',
        },
        {
          q: 'Which LLM models does Heracles support? Can I use DeepSeek or Qwen?',
          a: 'Yes. Heracles is BYOK (Bring Your Own Key) with built-in DeepSeek and Qwen presets, and supports OpenAI-compatible, Anthropic (including native thinking effort mapping), and Responses protocols, plus self-hosted endpoints on your LAN or Tailscale. You connect directly to the provider; there is no developer relay server or markup.',
        },
        {
          q: 'How does Heracles run Linux without root? What is PRoot?',
          a: 'PRoot is a user-space implementation of chroot and bind mounts: it intercepts system calls via ptrace and rewrites file paths, so a full Linux distribution (Alpine, plus an embedded Termux toolchain) can run inside the app sandbox without root, unlocking, or kernel changes. The trade-off is some I/O performance overhead and no kernel-level isolation, so Sandbox 2.0 is for development work, not for running hostile code.',
        },
        {
          q: 'Are my API keys safe? Are they uploaded to a server?',
          a: 'API keys are stored only in the Android Keystore on your phone and sent directly in request headers to the model provider you configured. Heracles has no developer relay server, keys are redacted from logs and errors, and public cleartext HTTP is disabled. All tool calls also pass a strict allowlist and a three-state approval gate (Allow / NeedsApproval / Deny).',
        },
        {
          q: 'How can I contribute to Heracles?',
          a: 'Issues, bug reports, documentation improvements, and Pull Requests are welcome on GitHub (https://github.com/theohowie/Heracles). Please read docs/CONTRIBUTING.md and run dart analyze, dart test (in backend/), and flutter analyze (in app/) before opening a PR.',
        },
      ];

      return {
        outRel: 'faq/index.html',
        lang: 'en',
        path: '/faq/',
        altPath: '/zh-cn/faq/',
        enPath: '/faq/',
        zhPath: '/zh-cn/faq/',
        navKey: 'faq',
        title: 'FAQ - Heracles Android AI Agent Frequently Asked Questions',
        description:
          'Answers to common developer questions about Heracles: open-source GPL-3.0 license, non-root Android 12+ support, BYOK LLM APIs, local vs cloud models, Accessibility & ADB automation, and contributing.',
        eyebrow: 'DEVELOPER FAQ · HONEST ANSWERS',
        h1: 'Frequently Asked Questions',
        lead: 'Straightforward technical answers about how Heracles works, what it supports today, and where its boundaries are.',
        breadcrumbs: [
          { name: 'Home', url: '/en/' },
          { name: 'FAQ', url: '/faq/' },
        ],
        toc: [],
        extraJsonLd: [
          {
            '@type': 'FAQPage',
            '@id': `${SITE_ORIGIN}/faq/#faqpage`,
            mainEntity: enFaqs.map((item) => ({
              '@type': 'Question',
              name: item.q,
              acceptedAnswer: { '@type': 'Answer', text: item.a },
            })),
          },
        ],
        bodyHtml: `
          <section class="doc-section">
            ${enFaqs
              .map(
                (item, idx) => `
              <details class="faq-box"${idx < 3 ? ' open' : ''}>
                <summary>${item.q}</summary>
                <p>${item.a}</p>
              </details>`
              )
              .join('')}
            <p style="margin-top:24px;">Ready to try it? Head to <a href="/Heracles/docs/getting-started/" style="text-decoration:underline;color:var(--text);">Installation &amp; Getting Started</a> or inspect the <a href="/Heracles/architecture/" style="text-decoration:underline;color:var(--text);">System Architecture</a>.</p>
          </section>
        `,
      };
    })(),
    (() => {
      const zhFaqs = [
        {
          q: 'Heracles 是什么？和普通手机 AI 聊天软件有什么区别？',
          a: 'Heracles 是一款开源免费（GPL-3.0）、免 Root 的 Android 移动端 AI 编程与通用执行智能体。它不只是问答聊天窗，而是内置 98 个工具与纯 Dart 智能体内核（59 个内核工具、1,030 项单测）、沙箱 2.0（PRoot + Alpine + 内嵌 Termux）、行级 Diff 修改、手机操控与三态审批门禁的完整端侧执行环境。',
        },
        {
          q: 'Heracles 是免费开源的吗？有没有中转抽成或订阅费？',
          a: '客户端完全免费且按 GPL-3.0 协议在 GitHub 与 Gitee 开源，无订阅费、无开发者中转服务器、无任何抽成。采用 BYOK（自带密钥）模式，直接从手机连接你选择的大模型接口。',
        },
        {
          q: '使用 Heracles 需要 Root 手机吗？',
          a: '不需要 Root。Linux 与 Termux 工具链运行在用户态 PRoot 容器（沙箱 2.0）中；本地代码通过默认工作区或系统 SAF 授权访问；手机界面自动化与设备命令通过系统无障碍服务、Shizuku 或无线 ADB 实现。',
        },
        {
          q: '支持哪些 Android 版本和设备？',
          a: '最低要求 Android 12（API 31）及 64 位 ARM64（arm64-v8a）芯片，支持手机、折叠屏与平板自适应工作台。不支持 32 位 armeabi-v7a 老旧机型与 x86_64 模拟器。',
        },
        {
          q: 'Heracles 支持在手机本地运行大模型吗？',
          a: '对话与编程大模型不在手机本地运行，统一通过 BYOK 连接云端或你自己在局域网 / Tailscale 部署的大模型接口。但语音转文字支持 100% 本地离线运行：安装包随附 14M 离线中文流式语音模型，断网可用且录音不上传。',
        },
        {
          q: '手机自动化是如何工作的？安全吗？',
          a: '在「设置 → 智能体 → 手机操控」中按需开启无障碍服务（phone_ui）、悬浮窗、Shizuku 或无线 ADB。所有工具受白名单与三态参数门禁（允许 / 需审批 / 拒绝）约束，敏感操作必须由你点头确认才会执行。',
        },
        {
          q: '如何接入我自己的大模型 API？',
          a: '打开「设置 → 模型 → 添加」，可直接选用 DeepSeek、通义千问 Qwen 预设，或自定义第三方服务商的 Base URL、模型名称与 API Key，兼容 OpenAI、Anthropic 与 Responses 三轨协议。密钥仅存于 Android Keystore 与请求头中，不写入日志。',
        },
        {
          q: 'Heracles 和 Termux 有什么区别？',
          a: 'Termux 是终端模拟器，给你在安卓上一个 Linux 命令行；Heracles 是能替你用这个 Linux 环境的 AI 智能体：沙箱 2.0（PRoot + Alpine + 内嵌 Termux）里就带了 Termux 工具链，上面还有纯 Dart 智能体内核、98 个内置工具、多智能体协作、三态审批门禁和手机自动化。想自己敲命令，Termux 就够；想让 Agent 在手机上读代码、改文件、跑命令，就是 Heracles 多出来的部分。',
        },
        {
          q: '手机上能跑 Claude Code / Codex 吗？Heracles 和它们是什么关系？',
          a: 'Claude Code 和 Codex 是桌面/服务器端的编程 Agent，官方不支持在安卓手机上运行。Heracles 是独立的开源项目，把类似的 Agent 闭环（规划 → 工具调用 → 审批 → 执行 → 验证）原生带到安卓：你自带 API Key（BYOK）接入 Claude、GPT 兼容接口、DeepSeek、通义千问等模型，Agent 在手机本地配合免 Root Linux 沙箱运行。Heracles 与 Anthropic、OpenAI 无隶属关系。',
        },
        {
          q: 'Heracles 支持哪些大模型？DeepSeek、通义千问能用吗？',
          a: '能。Heracles 采用 BYOK（自带密钥），内置 DeepSeek 与通义千问 Qwen 预设，兼容 OpenAI、Anthropic（含原生思考档位映射）与 Responses 三轨协议，也支持局域网 / Tailscale 自建接口。手机直连模型服务商，没有开发者中转服务器，也没有抽成。',
        },
        {
          q: '免 Root 怎么在手机上跑 Linux？PRoot 是什么原理？',
          a: 'PRoot 是用户态实现的 chroot 与 bind mount：它通过 ptrace 拦截系统调用并重写文件路径，让完整的 Linux 发行版（Alpine + 内嵌 Termux 工具链）跑在 App 沙箱里，不需要 Root、不用解锁、不改内核。代价是 I/O 密集场景有一定性能损耗，且没有内核级隔离，所以沙箱 2.0 适合开发作业，不适合运行恶意代码。',
        },
        {
          q: 'API Key 安全吗？会不会上传到服务器？',
          a: 'API Key 只存放在手机的 Android Keystore 中，只在请求头里直连你配置的模型服务商。Heracles 没有开发者中转服务器，密钥会从日志和报错中脱敏，公网明文 HTTP 被禁用。所有工具调用还受白名单与三态审批门禁（允许 / 需审批 / 拒绝）约束。',
        },
        {
          q: '如何参与开源贡献或反馈问题？',
          a: '欢迎在 GitHub 提交 Issue 与 Pull Request（https://github.com/theohowie/Heracles），也可以加入官方 QQ 交流群 1132092686。提交代码前请阅读仓库内的 docs/CONTRIBUTING.md，并确保 backend 的 dart test 与 app 的 flutter analyze 通过。',
        },
      ];

      return {
        outRel: 'zh-cn/faq/index.html',
        lang: 'zh-CN',
        path: '/zh-cn/faq/',
        altPath: '/faq/',
        enPath: '/faq/',
        zhPath: '/zh-cn/faq/',
        navKey: 'faq',
        title: '常见问题 FAQ - Heracles Android AI 智能体解答',
        description:
          '解答关于 Heracles 的高频问题：GPL-3.0 开源免费说明、Android 12+ 免 Root 要求、BYOK 模型接入、本地语音与云端模型边界、无障碍/ADB 自动化及开源贡献方式。',
        eyebrow: '常见问题 · 如实解答',
        h1: 'Heracles 常见问题解答',
        lead: '围绕开源协议、系统要求、安全门禁、模型接入与手机自动化的真实技术说明。',
        breadcrumbs: [
          { name: '首页', url: '/' },
          { name: '常见问题', url: '/zh-cn/faq/' },
        ],
        toc: [],
        extraJsonLd: [
          {
            '@type': 'FAQPage',
            '@id': `${SITE_ORIGIN}/zh-cn/faq/#faqpage`,
            mainEntity: zhFaqs.map((item) => ({
              '@type': 'Question',
              name: item.q,
              acceptedAnswer: { '@type': 'Answer', text: item.a },
            })),
          },
        ],
        bodyHtml: `
          <section class="doc-section">
            ${zhFaqs
              .map(
                (item, idx) => `
              <details class="faq-box"${idx < 3 ? ' open' : ''}>
                <summary>${item.q}</summary>
                <p>${item.a}</p>
              </details>`
              )
              .join('')}
            <p style="margin-top:24px;">准备上手？前往 <a href="/Heracles/zh-cn/docs/getting-started/" style="text-decoration:underline;color:var(--text);">安装与快速上手指南</a> 或了解 <a href="/Heracles/zh-cn/architecture/" style="text-decoration:underline;color:var(--text);">四层系统架构</a>。</p>
          </section>
        `,
      };
    })(),

    // =========================================================================
    // 5. CHANGELOG (EN + ZH-CN) — Synced with real Git tags / Releases
    // =========================================================================
    (() => {
      const releases = [
        {
          ver: 'v1.3.0',
          code: '1.3.0+63',
          date: '2026-12-23',
          enTitle: 'Minimal Mode, Sandbox 2.0 Embedded Termux & Streaming Performance',
          zhTitle: '简洁模式主题、沙箱 2.0 内嵌 Termux 与流式性能优化',
          enAdded: [
            'New Minimal Mode theme with single-line floating input expanding on focus and minimal top bar.',
            'Sandbox 2.0 with embedded Termux bootstrap (one-tap Alpine + Termux pkg/apt/bash with no external Termux app).',
            'Inline interactive terminal inside the console box with custom background/font colors and clear/color/help commands.',
            'Per-round tool grouping in minimal step detail view and real-time self-updating MEMORY.md / AGENTS.md / SOUL.md.',
            'Standalone Phone Control entry under Agent Settings and Backup & Export under App Settings.',
          ],
          zhAdded: [
            '全新「简洁模式」主题：单行悬浮输入框点击平滑展开，顶部保留精简状态栏与左右侧边栏。',
            '沙箱 2.0 内嵌 Termux：一键同时就绪 Alpine Linux 与内嵌 Termux，无需另装外部 Termux 即可使用 pkg / apt。',
            '沉浸式内联终端：大黑箱内直接输入命令，支持自定义背景与字体颜色及 clear / color / help 命令。',
            '精简模式按轮次聚合工具调用展示，以及 AI 实时自主更新 MEMORY.md / AGENTS.md / SOUL.md。',
            '新增「设置 → 智能体 → 手机操控」与「设置 → 应用 → 备份与导出」独立入口。',
          ],
          enFixes: [
            'Optimized long-thinking and high-speed token streaming rendering to reduce scroll and typing jank.',
            'Fixed lingering decision-mode icon after disabling JEV mode and sidebar back-gesture accidental exits.',
            'Verified 1,030 项 backend pure Dart unit tests and live-key Anthropic thinking effort wire mapping.',
          ],
          zhFixes: [
            '优化长思考与高速流式吐字渲染，显著减轻滑动与打字卡顿。',
            '修复关闭决策模式后左上角入口残留及侧滑返回误退应用问题。',
            '通过 1,030 项纯 Dart 内核单测及真 Key Anthropic 思考档位 wire 验证。',
          ],
          compatEn: 'ARM64-only signed release (CN=Heracles, 54.3 MiB). Dedicated APK repack tools hidden by default (manual shell build remains available).',
          compatZh: '仅限 ARM64 正式签名包（CN=Heracles，54.3 MiB）。APK 逆向五件套默认隐藏（沙箱内仍可用命令构建签名）。',
        },
        {
          ver: 'v1.1.2',
          code: '1.1.2+57',
          date: '2026-12-23',
          enTitle: 'Release Maintenance & Documentation Sync',
          zhTitle: '版本维护与文档同步',
          enAdded: ['Synchronized bilingual README and release manifest for v1.1.x line.'],
          zhAdded: ['同步中英文 README 与 v1.1.x 发布元数据。'],
          enFixes: ['Stability refinements ahead of v1.3.0 Sandbox 2.0 rollout.'],
          zhFixes: ['v1.3.0 沙箱 2.0 发布前的稳定性收敛。'],
          compatEn: 'Compatible upgrade from v1.1.0+ release-signed builds.',
          compatZh: '支持从 v1.1.0+ 正式签名包直接覆盖升级。',
        },
        {
          ver: 'v1.1.1',
          code: '1.1.1+56',
          date: '2026-12-12',
          enTitle: 'Tablet Adaptive Workbench Refinements',
          zhTitle: '平板自适应工作台交互完善',
          enAdded: ['Full split Settings layout and right-pane back navigation on tablets and foldables.'],
          zhAdded: ['完善平板与折叠屏分栏设置页及右侧工作台返回导航。'],
          enFixes: ['Restored edge-swipe sidebar gestures across adaptive breakpoints.'],
          zhFixes: ['修复自适应断点下的侧滑边栏手势。'],
          compatEn: 'Android 12+ ARM64.',
          compatZh: 'Android 12+ ARM64。',
        },
        {
          ver: 'v1.1.0',
          code: '1.1.0+55',
          date: '2026-12-12',
          enTitle: 'Formal Release — Security Hardening & Bilingual Docs',
          zhTitle: 'v1.1.0 正式版：安全加固与中英文文档完善',
          enAdded: [
            'Formal release with security hardening, full Chinese/English README, and THIRD_PARTY_NOTICES OSS licenses.',
            'Tablet 3-pane adaptive workbench, Repo-Map code indexing, and batch folder review.',
          ],
          zhAdded: [
            '正式发布版：安全加固、完整中英文 README 与第三方开源许可声明（THIRD_PARTY_NOTICES）。',
            '平板三栏自适应工作台、Repo-Map 代码索引与批量文件夹审阅。',
          ],
          enFixes: ['Tightened fail-closed credential redaction and CI regression checks.'],
          zhFixes: ['强化全链路凭据脱敏与 CI 回归门禁。'],
          compatEn: 'Signed with CN=Heracles release key.',
          compatZh: '采用 CN=Heracles 正式发布签名。',
        },
        {
          ver: 'v1.0.14',
          code: '1.0.14+54',
          date: '2026-12-10',
          enTitle: 'Interactive Pixel Desktop Pet Actions',
          zhTitle: '像素桌宠 6 种交互动作',
          enAdded: ['Added 6 interactive pixel pet actions: celebrate, walk left/right, tap, drag sway, and fall bounce.'],
          zhAdded: ['新增像素桌宠 6 种交互动作（庆祝、左右行走、点按、拖拽摆动、下落弹跳）。'],
          enFixes: ['Smoothed pet overlay animation transitions.'],
          zhFixes: ['优化桌宠悬浮层动画过渡。'],
          compatEn: 'Android 12+ ARM64.',
          compatZh: 'Android 12+ ARM64。',
        },
        {
          ver: 'v1.0.13',
          code: '1.0.13+53',
          date: '2026-12-09',
          enTitle: 'Multi-Model Group Chat Arena & Multi-Agent Foundation',
          zhTitle: '多模型开放群聊模式与多智能体分工底座',
          enAdded: [
            'WeChat-style Multi-Model Group Chat Arena with isolated rooms, concurrent streaming, and @-mentioning personas.',
            'Multi-Agent role foundation (Lead + researcher / coder / reviewer).',
          ],
          zhAdded: [
            '全新微信风格多模型开放群聊模式（多房间隔离、并发流式抢着发言、长按头像 @ 角色）。',
            '多智能体专职分工底座（Lead + researcher / coder / reviewer）。',
          ],
          enFixes: ['Improved streaming state isolation across concurrent model streams.'],
          zhFixes: ['优化多模型并发流式状态隔离。'],
          compatEn: 'Android 12+ ARM64.',
          compatZh: 'Android 12+ ARM64。',
        },
        {
          ver: 'v1.0.12',
          code: '1.0.12+52',
          date: '2026-12-09',
          enTitle: 'In-App APK Updater, Visual PPTX Preview & WeChat ClawBot Care',
          zhTitle: '应用内直更、PPTX 仿 PDF 预览与微信主动关怀',
          enAdded: [
            'In-app APK updater with Markdown changelog dialog and FileProvider install handoff.',
            'High-fidelity visual PPTX slide renderer with pinch-to-zoom.',
            'LLM-driven proactive care heartbeat for WeChat ClawBot.',
          ],
          zhAdded: [
            '应用内直接更新（Markdown 日志渲染 + FileProvider 拉起安装）。',
            'PPTX 高保真视觉逐页预览（三层母版/版式/主题还原 + 双指缩放）。',
            '微信 ClawBot 智能体动态主动关怀。',
          ],
          enFixes: ['Improved Gitee release metadata parsing.'],
          zhFixes: ['优化 Gitee 发布元数据解析。'],
          compatEn: 'Android 12+ ARM64.',
          compatZh: 'Android 12+ ARM64。',
        },
        {
          ver: 'v1.0.9',
          code: '1.0.9+49',
          date: '2026-12-08',
          enTitle: '16KB Page Alignment, 6-Step Onboarding & Automation Sheet',
          zhTitle: '16KB 页面对齐、六步引导与自动化表单重构',
          enAdded: ['Redesigned 6-step onboarding wizard and unified 4-mode recurring automation sheet.'],
          zhAdded: ['重构 6 步初始引导向导与四态周期自动化任务表单。'],
          enFixes: ['Added 16KB native library page alignment compatibility for modern Android devices.'],
          zhFixes: ['适配现代 Android 设备 16KB 原生库页面对齐要求。'],
          compatEn: 'Android 12+ ARM64.',
          compatZh: 'Android 12+ ARM64。',
        },
      ];

      return [
        {
          outRel: 'changelog/index.html',
          lang: 'en',
          path: '/changelog/',
          altPath: '/zh-cn/changelog/',
          enPath: '/changelog/',
          zhPath: '/zh-cn/changelog/',
          navKey: 'changelog',
          title: 'Changelog - Heracles Android AI Agent Release History',
          description:
            'Official release changelog for Heracles Android AI Agent synced with GitHub Releases, from v1.3.0 (Sandbox 2.0 + Minimal Mode) to v1.0.9.',
          eyebrow: 'RELEASE HISTORY · SYNCED WITH GITHUB RELEASES',
          h1: 'Heracles Changelog',
          lead: 'Verified release notes from GitHub Releases covering new features, bug fixes, and compatibility changes for each version.',
          breadcrumbs: [
            { name: 'Home', url: '/en/' },
            { name: 'Changelog', url: '/changelog/' },
          ],
          toc: releases.slice(0, 5).map((r) => ({ id: r.ver.replace(/\./g, '-'), label: r.ver })),
          bodyHtml: releases
            .map(
              (r) => `
            <section id="${r.ver.replace(/\./g, '-')}" class="doc-section">
              <div style="display:flex;flex-wrap:wrap;align-items:baseline;justify-content:space-between;gap:12px;">
                <h2>${r.ver} — ${r.enTitle}</h2>
                <span class="mono" style="font-size:12px;color:var(--text-faint);">${r.date} · ${r.code} · <a href="${GITHUB_REPO}/releases/tag/${r.ver}" target="_blank" rel="noopener noreferrer" data-track-event="release_click" style="text-decoration:underline;">GitHub Release ↗</a></span>
              </div>
              <div class="grid-2">
                <article class="card">
                  <h3>Added</h3>
                  <ul class="clean-list">${r.enAdded.map((x) => `<li>${x}</li>`).join('')}</ul>
                </article>
                <article class="card">
                  <h3>Fixes & Compatibility</h3>
                  <ul class="clean-list">${r.enFixes.map((x) => `<li>${x}</li>`).join('')}</ul>
                  <p style="font-size:12px;margin-top:8px;"><strong>Compatibility:</strong> ${r.compatEn}</p>
                </article>
              </div>
            </section>`
            )
            .join(''),
        },
        {
          outRel: 'zh-cn/changelog/index.html',
          lang: 'zh-CN',
          path: '/zh-cn/changelog/',
          altPath: '/changelog/',
          enPath: '/changelog/',
          zhPath: '/zh-cn/changelog/',
          navKey: 'changelog',
          title: '更新日志 - Heracles 版本发布记录',
          description:
            'Heracles Android AI 智能体官方版本更新日志，与 GitHub / Gitee Releases 同步，完整记录 v1.3.0 至 v1.0.9 的新增功能、修复与兼容性变化。',
          eyebrow: '版本发布记录 · 与 GITHUB RELEASES 同步',
          h1: 'Heracles 版本更新日志',
          lead: '每个版本均基于真实 Git 标签与发布包整理，注明版本号、发布时间、新增能力、问题修复与兼容性说明。',
          breadcrumbs: [
            { name: '首页', url: '/' },
            { name: '更新日志', url: '/zh-cn/changelog/' },
          ],
          toc: releases.slice(0, 5).map((r) => ({ id: r.ver.replace(/\./g, '-'), label: r.ver })),
          bodyHtml: releases
            .map(
              (r) => `
            <section id="${r.ver.replace(/\./g, '-')}" class="doc-section">
              <div style="display:flex;flex-wrap:wrap;align-items:baseline;justify-content:space-between;gap:12px;">
                <h2>${r.ver} — ${r.zhTitle}</h2>
                <span class="mono" style="font-size:12px;color:var(--text-faint);">${r.date} · ${r.code} · <a href="${GITHUB_REPO}/releases/tag/${r.ver}" target="_blank" rel="noopener noreferrer" data-track-event="release_click" style="text-decoration:underline;">GitHub 发布页 ↗</a></span>
              </div>
              <div class="grid-2">
                <article class="card">
                  <h3>新增功能</h3>
                  <ul class="clean-list">${r.zhAdded.map((x) => `<li>${x}</li>`).join('')}</ul>
                </article>
                <article class="card">
                  <h3>问题修复与兼容性</h3>
                  <ul class="clean-list">${r.zhFixes.map((x) => `<li>${x}</li>`).join('')}</ul>
                  <p style="font-size:12px;margin-top:8px;"><strong>兼容性：</strong>${r.compatZh}</p>
                </article>
              </div>
            </section>`
            )
            .join(''),
        },
      ];
    })(),

    // =========================================================================
    // 6. PRIVACY POLICY (EN + ZH-CN)
    // =========================================================================
    {
      outRel: 'privacy/index.html',
      lang: 'en',
      path: '/privacy/',
      altPath: '/zh-cn/privacy/',
      enPath: '/privacy/',
      zhPath: '/zh-cn/privacy/',
      navKey: '',
      title: 'Privacy Policy - Heracles Android AI Agent & Official Website',
      description:
        'Privacy policy for the Heracles Android application (BYOK direct-connect, Android Keystore, zero relay servers) and the Heracles official GitHub Pages website.',
      eyebrow: 'PRIVACY & DATA HANDLING',
      h1: 'Privacy Policy',
      lead: 'Transparency on how both the Heracles Android app and this official website handle data.',
      breadcrumbs: [
        { name: 'Home', url: '/en/' },
        { name: 'Privacy Policy', url: '/privacy/' },
      ],
      toc: [],
      bodyHtml: `
        <section class="doc-section">
          <h2>1. Heracles Android Application</h2>
          <ul class="clean-list">
            <li><strong>Zero Developer Relay Servers</strong>: Heracles connects directly from your Android device to the LLM API endpoints you configure (BYOK).</li>
            <li><strong>Local Storage &amp; Keystore</strong>: Session logs, memory files, and workspace files remain on your device. API keys and bot tokens are stored in Android Keystore and sent only in outbound request headers.</li>
            <li><strong>Offline Voice</strong>: The bundled 14M speech recognition model runs entirely on-device without uploading audio.</li>
          </ul>
        </section>
        <section class="doc-section">
          <h2>2. Official Website (theohowie.github.io/Heracles/)</h2>
          <ul class="clean-list">
            <li><strong>Static Hosting</strong>: Hosted on GitHub Pages. Standard web server logs are governed by GitHub's privacy statement.</li>
            <li><strong>Privacy-First Cookieless Analytics (Umami)</strong>: We use cookieless Umami Cloud analytics to measure aggregate page views, traffic sources, country/device breakdowns, and button clicks (APK download, GitHub, Releases, Documentation). No cookies or personal identifiers are stored, and browser Do Not Track (DNT) is honored automatically.</li>
            <li><strong>Conversion Events</strong>: Only aggregate button click events (such as APK download button clicks, GitHub links, and documentation links) are measured when consented — never personal data or device identifiers.</li>
          </ul>
          <p><button type="button" class="btn-outline" onclick="window.HeraclesAnalytics && window.HeraclesAnalytics.resetConsent()">Manage Analytics Preference</button></p>
        </section>
      `,
    },
    {
      outRel: 'zh-cn/privacy/index.html',
      lang: 'zh-CN',
      path: '/zh-cn/privacy/',
      altPath: '/privacy/',
      enPath: '/privacy/',
      zhPath: '/zh-cn/privacy/',
      navKey: '',
      title: '隐私政策 - Heracles 官方网站与应用隐私说明',
      description:
        'Heracles Android 应用（BYOK 直连、Android Keystore 加密、无中转服务器）与官方网站（可选匿名访问统计与同意机制）的隐私处理说明。',
      eyebrow: '隐私与数据透明说明',
      h1: '隐私政策',
      lead: '说明 Heracles Android 客户端与本官方网站的数据处理原则。',
      breadcrumbs: [
        { name: '首页', url: '/' },
        { name: '隐私政策', url: '/zh-cn/privacy/' },
      ],
      toc: [],
      bodyHtml: `
        <section class="doc-section">
          <h2>一、Heracles Android 客户端</h2>
          <ul class="clean-list">
            <li><strong>无开发者中转服务器</strong>：客户端采用 BYOK 模式，直接从你的手机连接你自行配置的大模型 API 端点。</li>
            <li><strong>本地存储与 Keystore 隔离</strong>：项目代码、会话 JSONL 日志与本地记忆全部保存在本机；API Key 与机器人凭据存于 Android Keystore，仅进请求头、不写入日志。</li>
            <li><strong>本地离线语音</strong>：随包 14M 中文流式语音模型在端侧推理，录音不上传外部服务器。</li>
          </ul>
        </section>
        <section class="doc-section">
          <h2>二、官方网站（theohowie.github.io/Heracles/）</h2>
          <ul class="clean-list">
            <li><strong>静态托管</strong>：官网托管于 GitHub Pages，基础访问日志遵循 GitHub 隐私政策。</li>
            <li><strong>无 Cookie 隐私友好统计（Umami）</strong>：本站采用无 Cookie 的 Umami Cloud 统计聚合层面的页面浏览量、流量来源、国家/设备分布及按钮点击事件（APK 下载、GitHub、Releases、文档链接），不写入追踪 Cookie、不采集个人身份信息，并自动尊重浏览器 Do Not Track 设置。</li>
            <li><strong>转化事件口径</strong>：经同意后仅统计聚合层面的按钮点击事件（如 APK 下载按钮点击、GitHub 跳转、文档访问），不采集个人身份信息，也不将点击下载等同于设备安装成功。</li>
          </ul>
          <p><button type="button" class="btn-outline" onclick="window.HeraclesAnalytics && window.HeraclesAnalytics.resetConsent()">管理统计偏好</button></p>
        </section>
      `,
    },
  ].flat();
}
