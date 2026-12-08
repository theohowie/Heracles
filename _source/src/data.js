export const I18N = {
  zh: {
    pageTitle: 'Heracles — 手机上的开发智能体 · v1.0.9',
    nav: {
      overview: '概览',
      features: '核心功能',
      interfaces: '界面预览',
      architecture: '系统架构',
      faq: '常见问题',
      download: '下载',
    },
    hero: {
      kicker: '安卓开发智能体 · 开源免费 · GPL-3.0',
      line1: 'HERACLES',
      line2: '手机上的开发智能体',
      subtitle: '把 Codex 做成安卓版 — 纯 Dart 内核、PRoot 沙箱、离线流式语音与可验证门禁',
      metaLeft: 'ARM64 · 16KB 内存页对齐',
      metaCenter: '向下滚动探索 ↓',
      metaRight: 'Android 12+ (API 31)',
    },
    about: {
      eyebrow: '01 / 设计理念',
      headlineParts: [
        { text: '打造', highlight: false },
        { text: '自主可控', highlight: true },
        { text: '、', highlight: false },
        { text: '可验证', highlight: true },
        { text: '、', highlight: false },
        { text: '端侧运行', highlight: true },
        { text: '的安卓开发智能体。', highlight: false },
      ],
      paragraphs: [
        'Heracles 将完整的开发智能体工作流装进安卓手机。它采用纯 Dart 编写的独立内核，坚持严格 Append-Only 会话上下文与工具白名单架构，不靠提示词赌博，而是用工程门禁保证每一次代码修改与命令执行都清晰可控。',
        '通过 BYOK 直连 DeepSeek、Qwen 及任意 OpenAI 兼容大模型，结合端侧 PRoot Linux 沙箱、21 个 Kotlin 设备桥模块与离线 SenseVoice 流式语音，即使在通勤途中也能完成代码审阅、文件编辑、真机构建与定时自动化任务。',
        '最新 v1.0.9 版本已完成 Android 17 16KB 内存页全量对齐（13/13 原生库零异常），重构六步引导与自动化任务表单，并附带 632 项纯 Dart 单元测试持续回归验证。',
      ],
      badges: ['v1.0.9+49', '51.2 MiB ARM64', '16KB 内存页对齐', '632 项内核单测', 'BYOK 云端大模型'],
    },
    features: {
      title: '核心功能',
      subtitle: '07 项核心能力 · 点击任意卡片查看大图',
      cardHint: '点击查看大图',
      ctaEyebrow: 'HERACLES v1.0.9 正式版',
      ctaText: '准备好用手机写代码了吗？把自主开发智能体装进口袋。',
      ctaSub: '开源免费 · 支持 DeepSeek / Qwen / 任意 OpenAI 兼容接口 · 16KB 原生对齐',
      downloadBtn: '下载 APK · 51.2 MB',
      githubBtn: '访问 GitHub 仓库 ↗',
    },
    interfaces: {
      eyebrow: '真机实拍 · 15 个核心界面',
      title: '界面预览',
      hint: '点击任意浮动界面即可放大细看',
      browseAllBtn: '全部 15 张界面总览',
    },
    architecture: {
      title: '系统架构',
      subtitle: '四层工程设计 · 为可靠性而生',
    },
    faq: {
      title: '常见问题',
      subtitle: '08 项高频疑问 · 快速了解 Heracles',
    },
    footer: {
      desc: '把 Codex 做成安卓版。开源、极简黑白设计语言、纯 Dart 内核与真机验证的端侧开发智能体。',
      github: 'GitHub 仓库',
      release: 'v1.0.9 发布页',
      docs: '使用文档',
      backToTop: '返回顶部 ↑',
      shaLabel: 'APK SHA-256 校验值 (ARM64)',
      copied: '已复制到剪贴板 ✓',
      copyright: '© 2026 HERACLES · GPL-3.0 开源协议',
      credit: '动效架构基于 GSAP + Lenis 构建',
    },
    lightbox: {
      close: '关闭',
      prev: '上一张',
      next: '下一张',
      galleryTitle: 'Heracles v1.0.9 全部界面实拍',
      gallerySub: '点击任意截图放大查看高清原图，支持键盘左右方向键切换',
      inspectBtn: '放大查看',
    },
  },
  en: {
    pageTitle: 'Heracles — Android AI Coding Agent · v1.0.9',
    nav: {
      overview: 'Overview',
      features: 'Features',
      interfaces: 'Interfaces',
      architecture: 'Architecture',
      faq: 'FAQ',
      download: 'Download',
    },
    hero: {
      kicker: 'ANDROID AI CODING AGENT · OPEN SOURCE · GPL-3.0',
      line1: 'HERACLES',
      line2: 'ANDROID AGENT',
      subtitle: 'Codex reimagined for Android — pure Dart kernel, PRoot sandbox, offline streaming voice & verifiable guardrails.',
      metaLeft: 'ARM64 · 16KB PAGE ALIGNED',
      metaCenter: 'SCROLL TO EXPLORE ↓',
      metaRight: 'ANDROID 12+ (API 31)',
    },
    about: {
      eyebrow: '01 / PHILOSOPHY',
      headlineParts: [
        { text: 'Building ', highlight: false },
        { text: 'Autonomous', highlight: true },
        { text: ', ', highlight: false },
        { text: 'Verifiable', highlight: true },
        { text: ' & ', highlight: false },
        { text: 'On-Device', highlight: true },
        { text: ' Developer Agents for Android.', highlight: false },
      ],
      paragraphs: [
        'Heracles brings a full AI coding agent workflow directly to Android. Powered by an independent pure Dart kernel, it enforces strict append-only session logs and a tool allowlist — guaranteeing predictable code edits and command execution through architecture rather than prompt luck.',
        'Connect directly to DeepSeek, Qwen, or any OpenAI-compatible provider via BYOK. Paired with a non-root PRoot Linux sandbox, 21 Kotlin device bridge modules, and offline SenseVoice streaming speech recognition, you can review code, edit files, build on-device, and run scheduled automations anywhere.',
        'Release v1.0.9 achieves full Android 17 16KB memory page alignment (13/13 native libraries clean), unifies the 6-step onboarding wizard and automation task composer, and is backed by 632 passing pure Dart unit tests.',
      ],
      badges: ['v1.0.9+49', '51.2 MiB ARM64', '16KB Page Aligned', '632 Kernel Tests', 'BYOK Cloud API'],
    },
    features: {
      title: 'CORE FEATURES',
      subtitle: '07 CAPABILITIES · CLICK ANY CARD TO INSPECT',
      cardHint: 'Click to inspect',
      ctaEyebrow: 'HERACLES RELEASE v1.0.9',
      ctaText: 'Ready to code from your phone? Put an autonomous agent in your pocket.',
      ctaSub: 'Free & open source · DeepSeek / Qwen / any OpenAI-compatible endpoint · 16KB native aligned',
      downloadBtn: 'Download APK · 51.2 MB',
      githubBtn: 'View GitHub Repo ↗',
    },
    interfaces: {
      eyebrow: 'REAL DEVICE CAPTURES · 15 SCREENS',
      title: 'INTERFACES',
      hint: 'Click any floating screen to zoom & inspect',
      browseAllBtn: 'Browse All 15 Screens',
    },
    architecture: {
      title: 'ARCHITECTURE',
      subtitle: 'FOUR LAYERS · ENGINEERED FOR RELIABILITY',
    },
    faq: {
      title: 'FAQ',
      subtitle: '08 COMMON QUESTIONS · QUICK ANSWERS',
    },
    footer: {
      desc: 'Codex reimagined for Android. Open source, minimalist monochrome design, pure Dart kernel, and device-verified autonomous workflows.',
      github: 'GitHub',
      release: 'Release v1.0.9',
      docs: 'Documentation',
      backToTop: 'Back to Top ↑',
      shaLabel: 'APK SHA-256 CHECKSUM (ARM64)',
      copied: 'COPIED TO CLIPBOARD ✓',
      copyright: '© 2026 HERACLES · GPL-3.0 LICENSE',
      credit: 'BUILT WITH GSAP + LENIS MOTION ARCHITECTURE',
    },
    lightbox: {
      close: 'Close',
      prev: 'Prev',
      next: 'Next',
      galleryTitle: 'Heracles v1.0.9 — All 15 Real Screens',
      gallerySub: 'Click any screenshot to inspect full-size, or use ← / → arrow keys to navigate',
      inspectBtn: 'Inspect',
    },
  },
};

export const HERO_CARDS = [
  {
    id: 'dart',
    color: '#353c45',
    textColor: '#ffffff',
    tag: '01',
    title: { zh: 'DART', en: 'DART' },
    subtitle: { zh: '纯 Dart 内核', en: 'Pure Dart Kernel' },
    icon: `<svg viewBox="0 0 24 24" class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M12 2L2 7l10 5 10-5-10-5z"/><path d="M2 17l10 5 10-5"/><path d="M2 12l10 5 10-5"/></svg>`,
  },
  {
    id: 'proot',
    color: '#5a5a5a',
    textColor: '#ffffff',
    tag: '02',
    title: { zh: 'PROOT', en: 'PROOT' },
    subtitle: { zh: 'Linux 沙箱', en: 'Linux Sandbox' },
    icon: `<svg viewBox="0 0 24 24" class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="3" y="4" width="18" height="16" rx="2"/><path d="M7 9l3 3-3 3"/><path d="M13 15h4"/></svg>`,
  },
  {
    id: 'byok',
    color: '#FFBA49',
    textColor: '#111111',
    tag: '03',
    title: { zh: 'BYOK', en: 'BYOK' },
    subtitle: { zh: '云端大模型', en: 'Cloud Models' },
    icon: `<svg viewBox="0 0 24 24" class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="1.8"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M4.93 19.07l1.41-1.41M17.66 6.34l1.41-1.41"/></svg>`,
  },
  {
    id: 'voice',
    color: '#c92a2a',
    textColor: '#ffffff',
    tag: '04',
    title: { zh: '语音', en: 'VOICE' },
    subtitle: { zh: '离线 SenseVoice', en: 'Offline Speech' },
    icon: `<svg viewBox="0 0 24 24" class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="9" y="2" width="6" height="12" rx="3"/><path d="M5 10a7 7 0 0 0 14 0"/><path d="M12 17v5"/></svg>`,
  },
  {
    id: 'native',
    color: '#eab308',
    textColor: '#111111',
    tag: '05',
    title: { zh: '16KB', en: '16KB' },
    subtitle: { zh: '原生页对齐', en: 'Page Aligned' },
    icon: `<svg viewBox="0 0 24 24" class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="4" y="4" width="16" height="16" rx="2"/><rect x="9" y="9" width="6" height="6"/><path d="M9 1v3M15 1v3M9 20v3M15 20v3M20 9h3M20 14h3M1 9h3M1 14h3"/></svg>`,
  },
];

export const FEATURED_WORKS = [
  {
    index: '01',
    tag: { zh: '流式对话与计划', en: 'STREAMING AGENT & PLAN' },
    title: { zh: '对话与计划', en: 'Chat & Task Planning' },
    desc: {
      zh: '流式思考链、Todo 任务拆解与长会话自动压缩',
      en: 'Streaming reasoning chains, structured task lists, and automatic long-context compaction.',
    },
    shot: './shots/chat-v3.webp',
    pattern: 'bg-pattern-1',
    darkText: true,
  },
  {
    index: '02',
    tag: { zh: '三态安全门禁', en: 'FAIL-CLOSED APPROVAL' },
    title: { zh: '审批门禁', en: 'Approval Guardrails' },
    desc: {
      zh: '三态权限判定，高危命令与写操作先审后行',
      en: 'Three-state parameter gate — risky commands and file writes pause for explicit confirmation.',
    },
    shot: './shots/approval-v3.webp',
    pattern: 'bg-pattern-2',
    darkText: false,
  },
  {
    index: '03',
    tag: { zh: '代码工具与 Diff', en: 'TOOLS & LIVE DIFF' },
    title: { zh: '工具与差异追踪', en: 'Tools & Diff Viewer' },
    desc: {
      zh: '文件读写、代码搜索与可视化逐行 Diff 审阅',
      en: 'File read/write, codebase search, and inline line-by-line diff inspection.',
    },
    shot: './shots/tool-v3.webp',
    pattern: 'bg-pattern-3',
    darkText: true,
  },
  {
    index: '04',
    tag: { zh: '端侧 SenseVoice', en: 'ON-DEVICE SENSEVOICE' },
    title: { zh: '离线流式语音', en: 'Offline Streaming Voice' },
    desc: {
      zh: '本地模型实时转写，无网环境照常下达开发指令',
      en: 'Local on-device speech recognition — dictate coding tasks even completely offline.',
    },
    shot: './shots/voice-v3.webp',
    pattern: 'bg-pattern-4',
    darkText: true,
  },
  {
    index: '05',
    tag: { zh: '决策引擎与自动化', en: 'AUTOMATION & JEV' },
    title: { zh: '决策与自动化', en: 'Automation & Decision' },
    desc: {
      zh: '定时循环任务、起止日期调度与结构化决策卡片',
      en: 'Scheduled recurring tasks, start/end date ranges, and structured decision cards.',
    },
    shot: './shots/jev-v3.webp',
    pattern: 'bg-pattern-5',
    darkText: true,
  },
  {
    index: '06',
    tag: { zh: 'BYOK 多模型接入', en: 'MULTI-PROVIDER BYOK' },
    title: { zh: '多模型自由切换', en: 'Multi-Provider BYOK' },
    desc: {
      zh: 'DeepSeek、Qwen 与任意 OpenAI 兼容服务商随切随用',
      en: 'Bring your own API key for DeepSeek, Qwen, or any custom OpenAI-compatible endpoint.',
    },
    shot: './shots/model-v3.webp',
    pattern: 'bg-pattern-6',
    darkText: true,
  },
  {
    index: '07',
    tag: { zh: '多工作区隔离', en: 'WORKSPACE ISOLATION' },
    title: { zh: '工作区管理', en: 'Workspace Isolation' },
    desc: {
      zh: '独立工程目录、持久化历史会话与安全存储隔离',
      en: 'Isolated project directories with persistent session history and sandboxed file scopes.',
    },
    shot: './shots/workspace-v3.webp',
    pattern: 'bg-pattern-1',
    darkText: true,
  },
];

export const SPIRAL_SHOTS = [
  {
    src: './shots/hero-v3.webp',
    title: { zh: '主界面概览', en: 'Home Overview' },
    desc: { zh: '极简黑白主屏与快捷指令入口', en: 'Minimalist monochrome home screen and quick-start prompt bar.' },
  },
  {
    src: './shots/chat-v3.webp',
    title: { zh: '流式对话与计划', en: 'Streaming Chat & Plan' },
    desc: { zh: '实时流式输出与结构化任务进度条', en: 'Real-time streaming output with structured task progress.' },
  },
  {
    src: './shots/approval-v3.webp',
    title: { zh: '操作审批门禁', en: 'Approval Gate' },
    desc: { zh: '高危工具调用前强制弹出的人工确认卡片', en: 'Explicit human-in-the-loop confirmation before sensitive actions.' },
  },
  {
    src: './shots/tool-v3.webp',
    title: { zh: '工具执行与 Diff', en: 'Tool Execution & Diff' },
    desc: { zh: '清晰呈现文件变更、命令输出与步骤详情', en: 'Clear file diffs, command output, and step-by-step execution trace.' },
  },
  {
    src: './shots/voice-v3.webp',
    title: { zh: '离线流式语音', en: 'Offline Streaming Voice' },
    desc: { zh: '端侧 SenseVoice 模型实时转写输入', en: 'Real-time on-device transcription powered by SenseVoice.' },
  },
  {
    src: './shots/jev-v3.webp',
    title: { zh: '决策引擎视图', en: 'Decision Engine View' },
    desc: { zh: '结构化多维评估与可执行方案对比', en: 'Structured multi-criteria evaluation and actionable comparisons.' },
  },
  {
    src: './shots/jevcard-v3.webp',
    title: { zh: '结构化决策卡片', en: 'Structured Decision Card' },
    desc: { zh: '对话内嵌高可读性卡片，一眼看清利弊', en: 'Inline decision cards designed for rapid mobile comprehension.' },
  },
  {
    src: './shots/model-v3.webp',
    title: { zh: '模型与服务商配置', en: 'Model & Provider Settings' },
    desc: { zh: '支持 DeepSeek、Qwen 与自定义第三方 OpenAI 接口', en: 'Configure DeepSeek, Qwen, or any custom OpenAI-compatible API.' },
  },
  {
    src: './shots/workspace-v3.webp',
    title: { zh: '工作区抽屉', en: 'Workspace Drawer' },
    desc: { zh: '多项目目录切换与会话历史检索', en: 'Switch between project workspaces and browse session history.' },
  },
  {
    src: './shots/settings-v3.webp',
    title: { zh: '卡片化设置中心', en: 'Settings Center' },
    desc: { zh: 'Cupertino 风格统一分组与二级导航', en: 'Clean Cupertino-inspired grouped preferences and controls.' },
  },
  {
    src: './shots/perms-v3.webp',
    title: { zh: '设备权限体检', en: 'Device Permissions Check' },
    desc: { zh: '六项关键权限状态实时检测与一键引导', en: 'Live status checks for 6 core Android permissions and setup guides.' },
  },
  {
    src: './shots/context-v3.webp',
    title: { zh: '上下文窗口监控', en: 'Context Window Monitor' },
    desc: { zh: '实时可视化 Token 占用与一键压缩触发', en: 'Live token budget ring and one-tap context compaction.' },
  },
  {
    src: './shots/usage-v3.webp',
    title: { zh: '用量与费用统计', en: 'Token Usage Analytics' },
    desc: { zh: '按会话与模型维度透明统计 Token 消耗', en: 'Transparent token usage breakdown across sessions and models.' },
  },
  {
    src: './shots/appearance-v3.webp',
    title: { zh: '外观与排版规范', en: 'Appearance & Typography' },
    desc: { zh: '严格双字号体系与深浅色主题切换', en: 'Strict two-tier typography hierarchy with theme customization.' },
  },
  {
    src: './shots/about-v3.webp',
    title: { zh: '关于与版本校验', en: 'About & Version Info' },
    desc: { zh: '版本号、开源协议与设备运行时信息', en: 'Build metadata, GPL-3.0 license, and runtime diagnostics.' },
  },
];

export const ARCHITECTURE_ROWS = [
  {
    index: '01',
    pill: { zh: '后端 · 纯 DART 内核', en: 'BACKEND · PURE DART' },
    title: { zh: '纯 Dart 智能体内核', en: 'Pure Dart Agent Kernel' },
    subtitle: {
      zh: '独立无 Flutter 依赖的智能体编排内核',
      en: 'Standalone agent orchestration engine with zero Flutter UI dependency',
    },
    summary: {
      zh: '所有会话管理、工具分发、上下文裁剪与权限裁决均沉淀在纯 Dart 包 heracles_backend 中，可在 PC 上毫秒级运行完整单元测试，彻底隔离界面与核心状态机。',
      en: 'All session state, tool routing, context compaction, and permission checks live inside the pure Dart package heracles_backend — enabling millisecond unit tests on desktop and strict UI/core decoupling.',
    },
    bullets: {
      zh: [
        '严格 Append-Only 会话日志，最大化云端 Prompt Cache 命中率',
        '结构化工具调用协议与解析失败零猜测原则',
        '632 项纯 Dart 单元测试持续回归，dart analyze 零告警',
      ],
      en: [
        'Strict append-only session logs maximize cloud prompt cache hit rates.',
        'Constrained tool schemas with zero-guessing parse failure handling.',
        '632 pure Dart unit tests passing continuously with zero static analysis warnings.',
      ],
    },
    tech: ['Dart 3.12', 'dart_agent_core', 'Dio', 'Append-Only Context', 'Contract Constants'],
    linkLabel: { zh: '在 GitHub 查看 backend/ 源码 ↗', en: 'Inspect backend/ on GitHub ↗' },
    linkUrl: 'https://github.com/theohowie/Heracles/tree/master/backend',
  },
  {
    index: '02',
    pill: { zh: '安卓 · KOTLIN 设备桥', en: 'ANDROID · KOTLIN BRIDGE' },
    title: { zh: 'PRoot 沙箱与设备桥', en: 'PRoot Sandbox & Device Bridge' },
    subtitle: {
      zh: '21 个 Kotlin 设备桥模块 · 16KB 内存页全量对齐',
      en: '21 Kotlin bridge modules · Full 16KB memory page alignment',
    },
    summary: {
      zh: '通过 MethodChannel 与前台服务将安卓设备能力安全桥接给智能体：文件系统、Shell 执行、工作区注册、Shizuku 探测、健康度与温控保护一应俱全。',
      en: 'Safely exposes Android capabilities to the agent over MethodChannel and foreground services: file I/O, shell execution, workspace registry, Shizuku detection, health checks, and thermal protection.',
    },
    bullets: {
      zh: [
        '全部 13 个原生 .so 动态库通过 Android 17 16KB ELF 对齐校验',
        '44.0 °C 温度熔断自动暂停保护，防止真机构建过热降频',
        '进程内 ZipAligner 与自校验机制，不依赖外部 glibc 二进制',
      ],
      en: [
        'All 13 native .so libraries pass Android 17 16KB ELF alignment verification.',
        '44.0 °C thermal circuit breaker automatically pauses builds to protect the device.',
        'In-process ZipAligner with self-verification — zero external glibc binary dependencies.',
      ],
    },
    tech: ['Kotlin', 'Flutter', 'PRoot', 'Shizuku', '16KB ELF Aligned', 'Android 12+'],
    linkLabel: { zh: '在 GitHub 查看安卓桥接源码 ↗', en: 'Inspect Android Bridge ↗' },
    linkUrl: 'https://github.com/theohowie/Heracles/tree/master/app/android',
  },
  {
    index: '03',
    pill: { zh: '端侧 AI · 自动化任务', en: 'EDGE AI · AUTOMATION' },
    title: { zh: '离线语音与定时自动化', en: 'Offline Voice & Scheduled Tasks' },
    subtitle: {
      zh: '端侧离线语音输入与可视化定时自动化',
      en: 'On-device offline speech input and visual recurring automations',
    },
    summary: {
      zh: '内置轻量化离线语音模型，在地铁、弱网或纯内网场景下也能秒级语音转文字；配合全新的自动化任务卡片与四态重复周期，让智能体按计划静默值守。',
      en: 'Built-in lightweight offline speech recognition works reliably in subways or air-gapped networks. Paired with the redesigned automation composer and 4-mode recurrence rules, your agent runs on schedule.',
    },
    bullets: {
      zh: [
        'SenseVoice 端侧推理，免上传隐私音频，即说即转',
        '支持每日、每周、每月与自定义间隔的灵活定时调度',
        '六步设置同源引导向导，首次打开即可完成模型、语音与权限配置',
      ],
      en: [
        'On-device SenseVoice inference keeps voice audio 100% private.',
        'Flexible daily, weekly, monthly, and custom-interval task scheduling.',
        'Unified 6-step onboarding wizard mirrors settings pages for instant setup.',
      ],
    },
    tech: ['SenseVoice ONNX', 'Stream Events', 'Cron Scheduler', 'Cupertino Minimal UI'],
    linkLabel: { zh: '查看 v1.0.9 发布说明 ↗', en: 'View Release Notes v1.0.9 ↗' },
    linkUrl: 'https://github.com/theohowie/Heracles/releases/tag/v1.0.9',
  },
  {
    index: '04',
    pill: { zh: '安全 · 故障闭锁门禁', en: 'SECURITY · GUARDRAILS' },
    title: { zh: '架构级门禁与 BYOK 隐私', en: 'Fail-Closed Guardrails & BYOK' },
    subtitle: {
      zh: '架构级抗幻觉与零密钥泄漏设计',
      en: 'Architectural anti-hallucination and zero-leak credential handling',
    },
    summary: {
      zh: '所有敏感操作均由工具白名单与三态参数门禁（允许 / 需审批 / 拒绝）把关；API Key 仅驻留安全存储与请求头，绝不进入日志、异常栈或历史快照。',
      en: 'Every sensitive action is governed by a strict tool allowlist and three-state parameter gate (Allow / NeedsApproval / Deny). API keys stay strictly in encrypted storage and request headers — never in logs.',
    },
    bullets: {
      zh: [
        'API Key 走 Android Keystore 加密托管，出错日志自动脱敏',
        '写操作先读后改，高危 Shell 命令强制弹出审批卡片等待人工确认',
        '完全开源（GPL-3.0），自带模型密钥即可掌控全部数据主权',
      ],
      en: [
        'API keys are stored in Android Keystore with automatic URL/log redaction.',
        'Read-before-write policy and mandatory confirmation cards for risky shell commands.',
        'Fully open source under GPL-3.0 — bring your own keys and keep full data ownership.',
      ],
    },
    tech: ['Three-State Gate', 'Android Keystore', 'BYOK', 'GPL-3.0 Open Source'],
    linkLabel: { zh: '阅读接口契约文档 ↗', en: 'Read INTERFACE.md ↗' },
    linkUrl: 'https://github.com/theohowie/Heracles/blob/master/docs/INTERFACE.md',
  },
];

export const FAQ_ITEMS = [
  {
    index: '01',
    q: {
      zh: 'Heracles 是免费的吗？需要自己准备 API Key 吗？',
      en: 'Is Heracles free to use? Do I need my own API key?',
    },
    a: {
      zh: 'Heracles 客户端本身完全免费且基于 GPL-3.0 协议开源，无订阅费、无中转抽成。应用采用 BYOK（自带密钥）模式，你只需填入自己的 DeepSeek、Qwen 或任意 OpenAI 兼容服务商的 API Key 即可直连使用。',
      en: 'Yes, Heracles is 100% free and open source under GPL-3.0 with no subscriptions or proxy markups. It uses a BYOK (Bring Your Own Key) model — simply enter your DeepSeek, Qwen, or any OpenAI-compatible API key to connect directly.',
    },
  },
  {
    index: '02',
    q: {
      zh: '对安卓手机系统和芯片有什么要求？需要 Root 吗？',
      en: 'What Android version and hardware are required? Is Root needed?',
    },
    a: {
      zh: '最低要求 Android 12（API 31）及 ARM64（arm64-v8a）芯片，完全不需要 Root。从 v1.0.9 起，安装包内全部 13 个原生动态库已完成 Android 17 16KB 内存页对齐，新机型安装运行零兼容警告。',
      en: 'Heracles requires Android 12 (API 31) or higher on ARM64 (arm64-v8a) devices and does NOT require root access. Starting in v1.0.9, all 13 native libraries are fully 16KB page-aligned for Android 15–17 compatibility.',
    },
  },
  {
    index: '03',
    q: {
      zh: '让智能体在手机上执行命令和改代码，安全如何保障？',
      en: 'How does Heracles keep shell execution and file edits safe?',
    },
    a: {
      zh: 'Heracles 不依赖提示词约束安全，而是由架构层强制执行「工具白名单 + 三态参数门禁（允许 / 需审批 / 拒绝）」。所有写文件必须先读后改，高危 Shell 命令会立即挂起并弹出审批卡片，只有你点击同意后才会执行。',
      en: 'Safety is enforced at the architecture layer via a strict tool allowlist and a three-state parameter gate (Allow / NeedsApproval / Deny). File edits require read-before-write, and risky shell commands pause for your explicit tap approval.',
    },
  },
  {
    index: '04',
    q: {
      zh: '离线语音识别需要联网吗？音频会上传到服务器吗？',
      en: 'Does offline voice recognition require internet or upload audio?',
    },
    a: {
      zh: '不需要联网，也不会上传任何音频。引导页或设置页下载轻量化 SenseVoice 模型（约 100 MB）后，全部语音转文字推理均在手机端侧完成，地铁、飞行模式或纯内网环境下均可秒级识别。',
      en: 'No internet is required and no audio ever leaves your phone. Once you download the compact on-device SenseVoice model (~100 MB) in onboarding or settings, all speech-to-text inference runs locally.',
    },
  },
  {
    index: '05',
    q: {
      zh: '支持哪些大模型？可以接我自己部署的本地或第三方接口吗？',
      en: 'Which AI models are supported? Can I use custom or self-hosted endpoints?',
    },
    a: {
      zh: '内置 DeepSeek 与通义千问 Qwen 快捷模板，同时也支持在引导页或设置页一键添加「第三方服务商」，自定义 Base URL、模型名称与 API Key，兼容绝大多数 OpenAI 格式的云端中转与局域网自建服务。',
      en: 'DeepSeek and Qwen presets are built in, and you can add any number of custom third-party providers with your own Base URL, model ID, and API key — supporting standard OpenAI-compatible cloud relays and self-hosted servers.',
    },
  },
  {
    index: '06',
    q: {
      zh: '没有 Root 权限，手机上是怎么跑 Linux 命令和开发工具链的？',
      en: 'How do Linux commands and developer toolchains run without Root?',
    },
    a: {
      zh: '应用通过 PRoot 用户态容器结合 bionic 工具链，在应用私有沙箱目录内模拟完整 Linux 文件系统挂载，再配合 21 个 Kotlin 设备桥模块管理工作区与前台保活服务，无需 Root 即可稳定运行开发命令。',
      en: 'Heracles uses a user-space PRoot Linux sandbox paired with bionic toolchains inside the app directory, coordinated by 21 Kotlin device bridge modules and foreground services — no root privileges required.',
    },
  },
  {
    index: '07',
    q: {
      zh: '在手机上跑长任务或编译构建，发烫了怎么办？',
      en: 'What happens if my phone heats up during long builds or agent runs?',
    },
    a: {
      zh: '设备健康模块会实时监控电池与机身温度，当温度触及 44.0 °C 阈值时会触发温度熔断，自动暂停当前构建任务并提示降温，这是主动保护硬件的设计机制而非程序崩溃。',
      en: 'The device health bridge monitors thermal telemetry continuously. If device temperature reaches 44.0 °C, a built-in thermal circuit breaker automatically pauses the build to protect your battery and hardware.',
    },
  },
  {
    index: '08',
    q: {
      zh: '我的 API Key 和项目代码隐私会泄漏吗？源码在哪里看？',
      en: 'Are my API keys and code private? Where can I audit the source code?',
    },
    a: {
      zh: 'API Key 仅保存在 Android Keystore 加密存储中，只出现在发往你所选模型服务商的请求头里，绝不写入日志或崩溃堆栈。完整前后端源码均公开在 GitHub（theohowie/Heracles），欢迎随时审计与提交 Issue。',
      en: 'API keys are stored exclusively in Android Keystore and sent only in request headers to your chosen model provider — never written to logs or crash traces. The complete source code is public at github.com/theohowie/Heracles for full auditability.',
    },
  },
];
