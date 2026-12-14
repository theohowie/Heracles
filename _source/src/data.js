export const I18N = {
  zh: {
    pageTitle: 'Heracles — 手机上的开发智能体 · v1.1.2',
    nav: {
      overview: '概览',
      screens: '精选界面',
      toolkit: '受控工具',
      capabilities: '核心功能',
      guide: '上手指南',
      architecture: '系统架构',
      faq: '常见问题',
      github: 'GitHub',
      download: '下载',
    },
    hero: {
      kicker: '安卓开发智能体 · 开源免费 · GPL-3.0',
      line1: 'HERACLES',
      line2: '手机上的开发智能体',
      subtitle: '做一个移动端的 Agent — 纯 Dart 内核、PRoot 沙箱、离线流式语音与可验证门禁',
      metaLeft: 'ARM64 · 免 Root 本地运行',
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
        'Heracles 将完整的开发智能体工作流装进安卓手机。它采用纯 Dart 编写的独立内核，坚持严格 append-only 会话上下文与工具白名单架构，不靠提示词赌博，而是用工程门禁保证每一次代码修改与命令执行都清晰可控。',
        '通过 BYOK 直连 DeepSeek、Qwen 及任意 OpenAI 兼容大模型，结合端侧 PRoot + Alpine Linux 沙箱、21 个 Kotlin 设备桥模块与内置 14M 离线中文流式语音模型，在手机上即可完成代码审阅、原地改文件与命令执行。',
        'v1.1.2 是 Heracles 的首个正式版：完成上线前全量安全加固与 API Key 防泄露脱敏、开源许可声明核验、多智能体团队协作与自定义像素桌面宠物，并以 899 项纯 Dart 内核单测作为发布门禁，后续版本均从 v1.1.2 起持续维护。',
      ],
      badges: ['v1.1.2+57', '51.7 MiB ARM64', '免 Root 沙箱', '899 项内核单测', 'BYOK 云端大模型'],
    },
    features: {
      title: '精选界面',
      subtitle: '07 组真机界面 · 点击任意卡片查看大图',
      browseAllBtn: '全部 15 张界面总览',
      cardHint: '点击查看大图',
      ctaEyebrow: 'HERACLES v1.1.2 正式版',
      ctaText: '准备好用手机写代码了吗？把自主开发智能体装进口袋。',
      ctaSub: '开源免费 · 支持 DeepSeek / Qwen / 任意 OpenAI 兼容接口 · 免 Root 即装即用',
      downloadBtn: 'GitHub 下载 · 51.6 MB',
      giteeBtn: '码云 Gitee 下载（国内）',
      githubBtn: '访问 GitHub 仓库 ↗',
    },
    guide: {
      title: '上手指南',
      subtitle: '四步开始在手机上用智能体写代码',
      downloadTitle: '选择下载线路 · Heracles v1.1.2 (51.7 MiB · ARM64)',
      giteeDesc: '国内直连高速下载',
      githubDesc: 'GitHub 官方源站',
    },
    toolkit: {
      eyebrow: '33 个受控工具 · 白名单 + 三态门禁',
      title: '受控工具',
      hint: '所有工具均经过架构级参数校验，解析失败绝不猜',
    },
    capabilities: {
      title: '核心功能',
      subtitle: '18 项真实工程机制 · 每一条都有代码与实测依据',
    },
    architecture: {
      title: '系统架构',
      subtitle: '四层工程设计 · 为可靠性而生',
    },
    faq: {
      title: '常见问题',
      subtitle: '08 项高频疑问 · 快速了解 Heracles',
    },
    status: {
      title: '能用的，和还不能用的',
      subtitle: '真实状态台账 · 左边是已经跑通的，右边是还没验证的',
      changelogTitle: 'v1.1.2 这一版改了什么',
      runsTitle: '最近实测',
      worksTitle: '已跑通',
      worksNote: '每条均有实测或单测依据，绝不夸大。',
      limitsTitle: '尚未验证',
      limitsNote: '这一栏不写画饼，只如实列出边界；验证一条，划掉一条。',
    },
    install: {
      eyebrow: 'GET THE APK',
      title: '装到手机上，今天让它改一个文件',
      desc: '首个会话只需要三件事：一个 API Key、一个被授权的目录、一句你想改什么。模型在云端（BYOK），Key 只存本机、只进请求头。',
      giteeBtn: '下载 v1.1.2（51.7 MiB · 码云）',
      githubBtn: '从 GitHub 源站下载',
      routeGitee: 'Gitee 国内线路 · 51.7 MiB · arm64-only',
      routeGithub: 'GitHub 源站 · 51.7 MiB · arm64-only',
      routeNote: '两条都是直链，点一下就开始下载，不经过任何中转页。国内优先选码云，海外或连不上码云选 GitHub。',
      compatTitle: '注意事项：arm64-only 与正式签名迁移',
      compatBody: '已裁掉 armeabi-v7a / x86_64 等老旧架构原生库，安装包更精简（51.7 MiB），32 位老机型不支持。v1.1.2 使用正式签名 CN=Heracles，早期 debug 签名包需先卸载再安装。',
      manifestTitle: 'BUILD MANIFEST',
      copyBtn: '复制',
      copiedBtn: '已复制 ✓',
      allReleasesGitee: '全部版本 (Gitee) ↗',
      allReleasesGithub: 'GitHub Releases ↗',
      sameFileNote: 'Gitee / GitHub 同一份正式签名包',
    },
    footer: {
      desc: '做一个移动端的 Agent。开源、极简黑白设计语言、纯 Dart 内核与真机验证的端侧开发智能体。',
      github: 'GitHub 仓库',
      gitee: '码云 Gitee',
      release: 'v1.1.2 发布页',
      docs: '使用文档',
      qq: 'QQ 交流群 1132092686',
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
      galleryTitle: 'Heracles v1.1.2 全部界面实拍',
      gallerySub: '点击任意截图放大查看高清原图，支持键盘左右方向键切换',
      inspectBtn: '放大查看',
    },
  },
  en: {
    pageTitle: 'Heracles — Android AI Coding Agent · v1.1.2',
    nav: {
      overview: 'Overview',
      screens: 'Screens',
      toolkit: 'Toolkit',
      capabilities: 'Features',
      guide: 'Guide',
      architecture: 'Architecture',
      faq: 'FAQ',
      github: 'GitHub',
      download: 'Download',
    },
    hero: {
      kicker: 'ANDROID AI CODING AGENT · OPEN SOURCE · GPL-3.0',
      line1: 'HERACLES',
      line2: 'ANDROID AGENT',
      subtitle: 'Building a Mobile-First Agent — pure Dart kernel, PRoot sandbox, offline streaming voice & verifiable guardrails.',
      metaLeft: 'ARM64 · NON-ROOT ON-DEVICE',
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
        'Connect directly to DeepSeek, Qwen, or any OpenAI-compatible provider via BYOK. Paired with a non-root PRoot + Alpine Linux sandbox, 21 Kotlin device bridge modules, and a bundled 14M offline streaming speech model, you can review code, patch files, and run commands anywhere.',
        'v1.1.2 is the first stable release of Heracles: full pre-launch security hardening and API-key redaction, verified open-source licenses, multi-agent team collaboration and a custom pixel desktop pet, gated by 891 passing pure Dart kernel tests. Every later version is maintained from v1.1.2 onward.',
      ],
      badges: ['v1.1.2+57', '51.7 MiB ARM64', 'Non-Root Sandbox', '899 Kernel Tests', 'BYOK Cloud API'],
    },
    features: {
      title: 'FEATURED SCREENS',
      subtitle: '07 REAL INTERFACE PAIRS · CLICK ANY CARD TO INSPECT',
      browseAllBtn: 'Browse All 15 Screens',
      cardHint: 'Click to inspect',
      ctaEyebrow: 'HERACLES RELEASE v1.1.2',
      ctaText: 'Ready to code from your phone? Put an autonomous agent in your pocket.',
      ctaSub: 'Free & open source · DeepSeek / Qwen / any OpenAI-compatible endpoint · Non-root ready',
      downloadBtn: 'GitHub APK · 51.6 MB',
      giteeBtn: 'Gitee Mirror (CN)',
      githubBtn: 'View GitHub Repo ↗',
    },
    guide: {
      title: 'HOW TO USE',
      subtitle: 'FOUR STEPS TO START CODING ON ANDROID',
      downloadTitle: 'Choose Download Mirror · Heracles v1.1.2 (51.7 MiB · ARM64)',
      giteeDesc: 'Fast direct mirror for mainland China',
      githubDesc: 'Official GitHub Releases',
    },
    toolkit: {
      eyebrow: '33 CONTROLLED TOOLS · ALLOWLIST + 3-STATE GATE',
      title: 'TOOLKIT',
      hint: 'Every tool call is schema-validated — zero guessing on parse failure',
    },
    capabilities: {
      title: 'CORE FEATURES',
      subtitle: '18 VERIFIED MECHANISMS · BACKED BY CODE & REAL DEVICE TESTS',
    },
    architecture: {
      title: 'ARCHITECTURE',
      subtitle: 'FOUR LAYERS · ENGINEERED FOR RELIABILITY',
    },
    faq: {
      title: 'FAQ',
      subtitle: '08 COMMON QUESTIONS · QUICK ANSWERS',
    },
    status: {
      title: 'WHAT WORKS & LIMITS',
      subtitle: 'TRANSPARENT LEDGER · VERIFIED ON LEFT, UNVERIFIED ON RIGHT',
      changelogTitle: 'What Changed in v1.1.2',
      runsTitle: 'Recent Verification Runs',
      worksTitle: 'Verified',
      worksNote: 'Every item is backed by unit tests or real-device runs.',
      limitsTitle: 'Not Yet Verified',
      limitsNote: 'No vaporware — honest boundaries removed only after verification.',
    },
    install: {
      eyebrow: 'GET THE APK',
      title: 'Install it today. Let it edit a real file.',
      desc: 'Your first session only needs three things: an API key, a granted project folder, and one sentence describing what to change. Models run in the cloud (BYOK); keys never leave your phone.',
      giteeBtn: 'Download v1.1.2 (51.7 MiB · Gitee)',
      githubBtn: 'Download from GitHub',
      routeGitee: 'Gitee Mirror (CN) · 51.7 MiB · arm64-only',
      routeGithub: 'GitHub Direct · 51.7 MiB · arm64-only',
      routeNote: 'Both links download the identical signed APK directly with zero interstitial redirects.',
      compatTitle: 'Notice: arm64-only & Release Signature',
      compatBody: 'Legacy armeabi-v7a and x86_64 binaries are stripped to keep the APK lean (51.7 MiB); 32-bit devices are not supported. v1.1.2 is signed with CN=Heracles — uninstall early debug builds before installing.',
      manifestTitle: 'BUILD MANIFEST',
      copyBtn: 'Copy',
      copiedBtn: 'Copied ✓',
      allReleasesGitee: 'Gitee Releases ↗',
      allReleasesGithub: 'GitHub Releases ↗',
      sameFileNote: 'Identical signed APK on Gitee & GitHub',
    },
    footer: {
      desc: 'Building a Mobile-First Agent. Open source, minimalist monochrome design, pure Dart kernel, and device-verified autonomous workflows.',
      github: 'GitHub',
      gitee: 'Gitee Mirror',
      release: 'Release v1.1.2',
      docs: 'Documentation',
      qq: 'QQ Group 1132092686',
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
      galleryTitle: 'Heracles v1.1.2 — All 15 Real Screens',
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
    subtitle: { zh: '离线流式识别', en: 'Offline Speech' },
    icon: `<svg viewBox="0 0 24 24" class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="9" y="2" width="6" height="12" rx="3"/><path d="M5 10a7 7 0 0 0 14 0"/><path d="M12 17v5"/></svg>`,
  },
  {
    id: 'jev',
    color: '#eab308',
    textColor: '#111111',
    tag: '05',
    title: { zh: 'JEV', en: 'JEV' },
    subtitle: { zh: '决策引擎', en: 'Decision Mode' },
    icon: `<svg viewBox="0 0 24 24" class="w-6 h-6" fill="none" stroke="currentColor" stroke-width="1.8"><circle cx="12" cy="12" r="9"/><polygon points="16.24 7.76 14.12 14.12 7.76 16.24 9.88 9.88 16.24 7.76"/></svg>`,
  },
];

/* 7 LARGE Featured Screen Showcase Cards (matching Image 4 wide showcase style) */
export const FEATURED_WORKS = [
  {
    index: '01',
    title: { zh: '对话、工具卡与行级 Diff', en: 'Chat, Tool Drawer & Diff' },
    shot: './shots/chat-v3.webp',
    shot2: './shots/tool-v3.webp',
    pattern: 'bg-pattern-1',
    darkText: true,
  },
  {
    index: '02',
    title: { zh: '三态审批门禁与提问面板', en: 'Approval Gate & Ask Panel' },
    shot: './shots/approval-v3.webp',
    shot2: './shots/ask-v3.webp',
    pattern: 'bg-pattern-2',
    darkText: false,
  },
  {
    index: '03',
    title: { zh: 'JEV 决策模式与结论卡片', en: 'JEV Decision Mode & Card' },
    shot: './shots/jev-v3.webp',
    shot2: './shots/jevcard-v3.webp',
    pattern: 'bg-pattern-3',
    darkText: true,
  },
  {
    index: '04',
    title: { zh: '本地流式语音与附件入口', en: 'Offline Voice & Attachments' },
    shot: './shots/voice-v3.webp',
    shot2: './shots/attach-v3.webp',
    pattern: 'bg-pattern-4',
    darkText: true,
  },
  {
    index: '05',
    title: { zh: '多模型配置与用量缓存', en: 'Multi-Provider & Cache Usage' },
    shot: './shots/model-v3.webp',
    shot2: './shots/usage-v3.webp',
    pattern: 'bg-pattern-5',
    darkText: true,
  },
  {
    index: '06',
    title: { zh: '上下文监控与任务排队', en: 'Context Ring & Task Queue' },
    shot: './shots/context-v3.webp',
    shot2: './shots/queue-v3.webp',
    pattern: 'bg-pattern-6',
    darkText: true,
  },
  {
    index: '07',
    title: { zh: '工作区抽屉与权限路由', en: 'Workspaces & Permission Route' },
    shot: './shots/workspace-v3.webp',
    shot2: './shots/perms-v3.webp',
    pattern: 'bg-pattern-1',
    darkText: true,
  },
];

/* 18 Authentic Bento Feature Cards (from gh-pages Image 6, full zh/en) */
export const BENTO_FEATURES = [
  {
    span: 4,
    tone: 'ink',
    title: {
      zh: '默认工作区挂进沙箱，改完命令就能读',
      en: 'Default Workspace Mounted into Sandbox',
    },
    desc: {
      zh: 'App 自建的默认工作区有物理路径，会挂到沙箱的 /opt/ws-real：文件工具改的东西，命令立刻读得到。SAF 授权的目录没有物理路径、挂不进去，那时沙箱只看得见它自己那份；清空重装只清 rootfs，工作区里的改动要你自己回滚。',
      en: 'The app-created default workspace has a real physical path mounted to /opt/ws-real inside the sandbox: edits from file tools are immediately visible to shell commands. SAF-granted folders lack a physical path; wiping rootfs only resets the sandbox, leaving workspace files intact.',
    },
    code: [
      '• app-workspace/  → 默认工作区 (App 私有)',
      '• /opt/ws-real    → 沙箱里的挂载点',
      '• cat pubspec.yaml ✓ 两端一致',
    ],
    spec: { zh: '真机已验证 · 写回后两侧一致', en: 'Device Verified · Instant Sync' },
  },
  {
    span: 2,
    tone: 'mark',
    title: { zh: '抗幻觉靠架构', en: 'Anti-Hallucination by Architecture' },
    desc: {
      zh: '工具白名单 + 参数门禁三态（放行 / 需确认 / 拒绝）+ 解析失败绝不猜：不执行，如实回告。',
      en: 'Tool allowlist + three-state parameter gate (Allow / Confirm / Deny) + zero guessing on parse failure: refuses execution and reports honestly.',
    },
    spec: { zh: '白名单 · Fail-Closed', en: 'Allowlist · Fail-Closed' },
  },
  {
    span: 2,
    title: { zh: '内联执行沙箱', en: 'Inline Execution Sandbox' },
    desc: {
      zh: '自带 PRoot + Alpine rootfs：命令在独立文件系统里跑，工作区按需挂进 /opt/ws-real；aapt2 / aidl / zipalign 随包，JDK 与 Gradle 按需下载。',
      en: 'Bundled PRoot + Alpine rootfs runs commands in an isolated filesystem, mounting the workspace at /opt/ws-real with JDK & Gradle fetched on demand.',
    },
    spec: { zh: '独立 rootfs · 可回滚', en: 'Isolated rootfs · Rollback Ready' },
  },
  {
    span: 2,
    title: { zh: '真实工作区', en: 'Real Local Workspaces' },
    desc: {
      zh: '用系统文件选择器授权任意目录（含 /sdcard 上的项目）。列目录、读文件、局部补丁、按文件名与按内容搜索。',
      en: 'Grant any directory via Android file picker (including projects on /sdcard). List, read, patch locally, and search by filename or content.',
    },
    spec: { zh: 'SAF · 原地读写', en: 'SAF · In-Place Read/Write' },
  },
  {
    span: 2,
    title: { zh: '执行过程看得见', en: 'Full Execution Visibility' },
    desc: {
      zh: '长任务收进灵动岛：收起是步骤数字轨道，展开是完整待办。该问就问、该批就批，每一次工具调用都落进 JSONL 可回查。',
      en: 'Long runs collapse into a step-pill island showing numbered progress or the full todo list. Every tool call is persisted to JSONL for audit.',
    },
    spec: { zh: '步骤轨道 · 全量留痕', en: 'Step Track · JSONL Audit' },
  },
  {
    span: 2,
    title: { zh: 'BYOK，Key 不出手机', en: 'BYOK — Keys Never Leave Device' },
    desc: {
      zh: 'API Key 只存本地安全存储、只出现在请求头里，不进日志。任务随时可中断，也可以排队后再发。',
      en: 'API keys live only in local secure storage and request headers — never in logs. Interrupt runs anytime or queue follow-up prompts.',
    },
    spec: { zh: '本地存储 · 不进日志', en: 'Keystore · Zero Log Leak' },
  },
  {
    span: 2,
    title: { zh: '语音识别在本地跑', en: 'On-Device Streaming Voice' },
    desc: {
      zh: '内置 14M 中文流式模型，随包带着、断网可用：点一下边说边出字，录音不上传。拍照直接进附件。',
      en: 'Bundled 14M streaming speech model works completely offline: tap to dictate live without uploading audio. Snap photos straight into attachments.',
    },
    spec: { zh: '本地推理 · 断网可用', en: 'Local Inference · Offline Ready' },
  },
  {
    span: 2,
    title: { zh: 'JEV 决策模式', en: 'JEV Decision Mode' },
    desc: {
      zh: '纠结「该不该」时问一句：云端专用决策模型给「推荐 / 不推荐 + 置信度」。它只给结论、不编理由；答不上就直说。',
      en: 'Torn on a choice? Ask JEV: a dedicated decision engine returns Recommend / Not Recommend + confidence score — no fabricated excuses.',
    },
    spec: { zh: '结论 + 置信度', en: 'Verdict + Confidence' },
  },
  {
    span: 3,
    title: { zh: '会话严格 append-only', en: 'Strict Append-Only Sessions' },
    desc: {
      zh: '从不改写历史消息，只往后追加。长会话的代价随轮次几乎不变，云端前缀缓存更稳，上下文压缩也更可预测。',
      en: 'History is never mutated, only appended. Long-session cost stays flat across turns, keeping cloud prompt-cache hit rates steady and predictable.',
    },
    spec: { zh: '只追加 · 压缩可预测', en: 'Append-Only · Predictable Cache' },
  },
  {
    span: 3,
    title: { zh: '纯 Dart 内核 + Flutter 前端', en: 'Pure Dart Kernel + Flutter UI' },
    desc: {
      zh: 'backend/ 是纯 Dart 包，899 项单测不依赖 Flutter 与 Android；设备能力由 Kotlin 桥提供，界面层是 Flutter。',
      en: 'backend/ is a pure Dart package running 891 unit tests without Flutter or Android; device bridges live in Kotlin and UI in Flutter.',
    },
    spec: { zh: 'backend/ 899 项 dart test', en: '891 Pure Dart Tests' },
  },
  {
    span: 3,
    title: {
      zh: '工具卡点开是上拉抽屉，不再把对话挤长',
      en: 'Tool Cards Open Clean Bottom Sheets',
    },
    desc: {
      zh: '卡片上只留入口，点开才是抽屉：命令、输出、diff 都在里面各滚各的。抽屉标题行常驻退出码（0 绿、非 0 红，拿不到就写「未知」）和复制 —— 滑到哪儿都看得见，不用回卡里找。',
      en: 'Cards stay compact in chat; tapping opens a bottom sheet with independently scrollable command, output, and diff panes — plus pinned exit code and copy button.',
    },
    spec: { zh: '上拉抽屉 · 常驻退出码与复制', en: 'Bottom Sheet · Pinned Exit Code' },
  },
  {
    span: 3,
    title: {
      zh: '压缩改成一条流水线，到线才动历史',
      en: 'Single-Threshold Compaction Pipeline',
    },
    desc: {
      zh: '占用到 85% 才压，压一次走三步：微压缩先把历史中段的工具输出换成占位符 → 本地会话记忆 → API 结构化摘要。不到线一个字节都不动，所以前缀缓存不会被每轮改写打散。',
      en: 'Compaction triggers only at 85% capacity in 3 stages: micro-compaction → local session memory → structured API summary. Untouched below threshold to preserve prompt cache.',
    },
    spec: { zh: '单阈值 85% · 三步流水线', en: '85% Threshold · 3-Stage Pipeline' },
  },
  {
    span: 2,
    title: { zh: '回车是换行，发送走右下按钮', en: 'Enter Inserts Newline by Default' },
    desc: {
      zh: '「使用独立发送按钮」默认开着：键盘回车插入换行，长提示可以慢慢写；想回到「回车即发送」，在通用设置里关掉即可。侧边栏只从左边缘拉出，卡片横滑不再把它误开。',
      en: 'Dedicated send button is enabled by default so Enter inserts newlines for multi-line prompts; toggle back anytime in General Settings.',
    },
    spec: { zh: '默认开 · 通用设置可切回', en: 'Configurable in Settings' },
  },
  {
    span: 2,
    title: { zh: '花费不再被上限掐断', en: 'No Artificial Turn/Token Cutoff' },
    desc: {
      zh: '轮次与 token 预算默认不设上限，任务能一直跑到做完；该停的两件事另有护栏：模型反复发完全相同的调用、连续多轮没有任何进展。上下文环图中心的「已用」= 各分项之和。',
      en: 'No default turn or token cap interrupts deep tasks. Guardrails stop only genuine loops or zero-progress stalls; context ring equals exact sum of parts.',
    },
    spec: { zh: '不设上限 · 环图取分项之和', en: 'Loop Guard · Exact Token Sum' },
  },
  {
    span: 2,
    title: { zh: '技能页接上真数据', en: 'Real Skill Registry State' },
    desc: {
      zh: '内置技能与用户技能一起列，每个都带来源与说明；开关调 setSkillEnabled，再按重读结果回显，不是前端乐观改色。写得不合规的技能文件会如实列进错误里。',
      en: 'Built-in and user skills list together with source metadata. Toggles call setSkillEnabled and re-read true state; malformed skill files report exact errors.',
    },
    spec: { zh: '内置 + 用户 · 启停重读回显', en: 'Verified Read-Back State' },
  },
  {
    span: 2,
    title: { zh: '自动化任务：到点只写「待执行」', en: 'Honest Scheduled Automations' },
    desc: {
      zh: '保存后重新读回来再渲染，不靠乐观的成功提示。支持每日/每周/每月与固定间隔：到点写一条「待执行」标记，下次打开或回到 App 时执行 —— 不假装在后台一直偷跑。',
      en: 'Re-reads persisted state after save. Supports daily, weekly, monthly, and interval schedules — marking tasks pending when due without faking background execution.',
    },
    spec: { zh: '四态周期 · 到点写标记', en: '4 Recurrence Modes · Honest Queue' },
  },
  {
    span: 2,
    title: { zh: '三条斜杠命令直接改上下文', en: 'Slash Commands for Context Control' },
    desc: {
      zh: '/compact 立即压一次；/compact focus on … 带上你关心的重点再压；/autocompact 0.9 直接改触发线（0.05–0.95）。阈值存在本地，重启也还在。',
      en: '/compact compacts immediately; /compact focus on … preserves key focus; /autocompact 0.9 tunes the auto threshold (0.05–0.95) persistently.',
    },
    spec: { zh: '/compact · /autocompact', en: '/compact · /autocompact' },
  },
  {
    span: 2,
    title: {
      zh: 'MCP 真实探活 + 四通道机器人接入',
      en: 'Real MCP JSON-RPC & 4-Channel Bot Control',
    },
    desc: {
      zh: 'MCP 已打通真实 JSON-RPC 探活与工具拉取（密钥禁止进 env 双闸拦截）；多端机器人已支持飞书长连接、QQ 官方 v2、微信 ClawBot iLink 与 QQ OneBot 11，密钥隔离存 Keystore，远程消息走同一条 fail-closed 智能体闭环。',
      en: 'MCP runs real JSON-RPC probing & tool discovery with double-gate secret blocking. Multi-channel bots support Feishu, QQ Official v2, WeChat ClawBot iLink, and QQ OneBot 11 over the same fail-closed agent pipeline.',
    },
    spec: { zh: 'MCP 真实探活 · 飞书 / QQ / 微信 ClawBot', en: 'Live MCP · 4 Bot Channels' },
  },
];

export const TOOLKIT_CARDS = [
  {
    index: '01',
    cat: 'FS',
    tone: 'dark',
    name: 'read_file',
    sig: 'path, startLine, endLine',
    title: { zh: '按行读取文件', en: 'Line-Range File Reader' },
    desc: { zh: '先读后改，精准定位代码上下文', en: 'Read-before-write with exact line ranges' },
  },
  {
    index: '02',
    cat: 'FS',
    tone: 'light',
    name: 'apply_patch',
    sig: 'diff, targetPath',
    title: { zh: '局部补丁写入', en: 'Surgical Patch Apply' },
    desc: { zh: '行级 Diff 预览，写回即与沙箱同步', en: 'Line-level diff with instant sandbox sync' },
  },
  {
    index: '03',
    cat: 'SHELL',
    tone: 'accent',
    name: 'run_shell',
    sig: 'cmd, route: proot | host',
    title: { zh: '受控命令执行', en: 'Routed Shell Runner' },
    desc: { zh: '沙箱未就绪即拒绝，绝不偷跑宿主', en: 'Refuses if sandbox is not ready' },
  },
  {
    index: '04',
    cat: 'GATE',
    tone: 'dark',
    name: 'approval_gate',
    sig: 'Allow | Confirm | Deny',
    title: { zh: '三态参数门禁', en: 'Three-State Guardrail' },
    desc: { zh: '高危写操作与命令必须人工确认', en: 'Mandatory confirmation for risky actions' },
  },
  {
    index: '05',
    cat: 'SANDBOX',
    tone: 'light',
    name: 'proot_alpine',
    sig: '/opt/ws-real -> mount',
    title: { zh: 'PRoot 容器沙箱', en: 'PRoot Alpine Sandbox' },
    desc: { zh: '非 Root 独立文件系统，随时可回滚', en: 'Non-root isolated rootfs with easy reset' },
  },
  {
    index: '06',
    cat: 'SEARCH',
    tone: 'light',
    name: 'grep_search',
    sig: 'pattern, scope, glob',
    title: { zh: '全仓代码检索', en: 'Codebase Search' },
    desc: { zh: '按文件名与正文内容毫秒级定位', en: 'Fast filename and content lookup' },
  },
  {
    index: '07',
    cat: 'DECISION',
    tone: 'accent',
    name: 'jev_decide',
    sig: 'verdict + confidence',
    title: { zh: 'JEV 决策引擎', en: 'JEV Decision Mode' },
    desc: { zh: '只给推荐/不推荐与置信度，不编理由', en: 'Direct verdict + confidence, no fluff' },
  },
  {
    index: '08',
    cat: 'VOICE',
    tone: 'dark',
    name: 'local_asr',
    sig: '14M streaming · offline',
    title: { zh: '端侧流式语音', en: 'Offline Streaming ASR' },
    desc: { zh: '随包 14M 模型，边说边出字不上传', en: 'Bundled 14M model, zero audio upload' },
  },
  {
    index: '09',
    cat: 'CONTEXT',
    tone: 'light',
    name: 'append_only',
    sig: 'prefix_hash == invariant',
    title: { zh: '只追加会话日志', en: 'Append-Only History' },
    desc: { zh: '永不改写历史，云端缓存命中 90–99%', en: 'Immutable prefix for 90–99% cache hit' },
  },
  {
    index: '10',
    cat: 'CONTEXT',
    tone: 'light',
    name: 'compact_85%',
    sig: 'micro -> memory -> summary',
    title: { zh: '三步压缩流水线', en: '3-Stage Compaction' },
    desc: { zh: '到 85% 阈值才动历史，支持 /compact', en: 'Triggers only at 85% via 3 stages' },
  },
  {
    index: '11',
    cat: 'SAFETY',
    tone: 'dark',
    name: 'thermal_44c',
    sig: 'temp >= 44.0°C -> Pause',
    title: { zh: '温度熔断保护', en: 'Thermal Circuit Breaker' },
    desc: { zh: '真机构建过热自动暂停，保护硬件', en: 'Auto-pauses builds at 44.0 °C' },
  },
  {
    index: '12',
    cat: 'SECURITY',
    tone: 'accent',
    name: 'keystore_byok',
    sig: 'header-only · redacted',
    title: { zh: '密钥安全托管', en: 'Keystore BYOK Vault' },
    desc: { zh: 'API Key 只进请求头，绝不落盘日志', en: 'Keys stay in Keystore & headers only' },
  },
  {
    index: '13',
    cat: 'AUTO',
    tone: 'light',
    name: 'auto_tasks',
    sig: 'daily | weekly | interval',
    title: { zh: '定时自动化任务', en: 'Scheduled Automations' },
    desc: { zh: '支持四态周期调度，到点落盘待执行标记', en: '4 recurrence modes with honest pending queue' },
  },
  {
    index: '14',
    cat: 'FLOW',
    tone: 'light',
    name: 'ask_panel',
    sig: 'options[] + custom_other',
    title: { zh: '主动反问面板', en: 'Interactive Ask Gate' },
    desc: { zh: '需求拿不准时主动反问，绝不臆测', en: 'Clarifies ambiguity instead of guessing' },
  },
  {
    index: '15',
    cat: 'KERNEL',
    tone: 'dark',
    name: 'dart_tests',
    sig: '891 passed · 0 warnings',
    title: { zh: '纯 Dart 内核回归', en: 'Pure Dart Test Suite' },
    desc: { zh: '无 Flutter 依赖，桌面端毫秒级验证', en: '891 unit tests decoupled from UI' },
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
    desc: { zh: '手动审批 / 工作区内修改 / 完全访问三档切换', en: 'Manual, workspace-only, or full-access approval tiers.' },
  },
  {
    src: './shots/tool-v3.webp',
    title: { zh: '工具执行与 Diff', en: 'Tool Execution & Diff' },
    desc: { zh: '清晰呈现文件变更、命令输出与步骤详情', en: 'Clear file diffs, command output, and step-by-step execution trace.' },
  },
  {
    src: './shots/voice-v3.webp',
    title: { zh: '本地流式语音', en: 'On-Device Streaming Voice' },
    desc: { zh: '内置 14M 模型，边说边出字，录音不上传', en: 'Bundled 14M local model dictates live with zero audio upload.' },
  },
  {
    src: './shots/attach-v3.webp',
    title: { zh: '多模态附件入口', en: 'Attachment Picker' },
    desc: { zh: '相机拍照、相册选图、选文件三种入口一列排开', en: 'Camera photo, gallery image, and file picker in one clean sheet.' },
  },
  {
    src: './shots/jev-v3.webp',
    title: { zh: 'JEV 决策结论', en: 'JEV Decision Verdict' },
    desc: { zh: '直接给出「推荐 / 不推荐 + 置信度」，不编理由', en: 'Returns Recommend / Not Recommend + confidence without fluff.' },
  },
  {
    src: './shots/jevcard-v3.webp',
    title: { zh: 'JEV 决策入口卡片', en: 'JEV Decision Entry Card' },
    desc: { zh: '对话内一键唤醒决策引擎，快速拍板', en: 'One-tap entry into the structured decision engine inside chat.' },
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
    desc: { zh: '通用 / 记忆 / 权限 / 模型 / 外观一屏看全', en: 'Clean grouped preferences for general, memory, permissions, models, and look.' },
  },
  {
    src: './shots/perms-v3.webp',
    title: { zh: '设备权限与路由', en: 'Permissions & Execution Route' },
    desc: { zh: '六项关键权限状态实时检测与执行路由总览', en: 'Live status checks for 6 core Android permissions and execution routing.' },
  },
  {
    src: './shots/context-v3.webp',
    title: { zh: '上下文窗口监控', en: 'Context Window Monitor' },
    desc: { zh: '按系统提示 / 工具定义 / 消息拆开看 Token 占用', en: 'Token breakdown across system prompt, tools, and messages.' },
  },
  {
    src: './shots/usage-v3.webp',
    title: { zh: '用量与缓存命中', en: 'Token Usage & Cache Hit' },
    desc: { zh: '命中 / 未命中 / 输出逐项可见，透明可复算', en: 'Transparent cache hit, miss, and output token telemetry.' },
  },
  {
    src: './shots/ask-v3.webp',
    title: { zh: '主动反问面板', en: 'Interactive Ask Panel' },
    desc: { zh: '拿不准就反问：给选项、给「其他」，不猜意图', en: 'Clarifies ambiguity with structured choices instead of guessing.' },
  },
  {
    src: './shots/queue-v3.webp',
    title: { zh: '消息排队与插队', en: 'Message Queue & Interrupt' },
    desc: { zh: '多条需求排队逐个处理，也能中途插队先发', en: 'Queue multiple follow-ups or jump the line mid-run.' },
  },
];

export const GUIDE_STEPS = [
  {
    index: '01',
    tag: { zh: '安装与六步引导', en: 'INSTALL & ONBOARDING' },
    title: { zh: '下载安装包，完成初始引导', en: 'Install APK & Finish 6-Step Setup' },
    desc: {
      zh: '通过码云 Gitee（国内直连）或 GitHub 下载 Heracles v1.1.2 安装包（ARM64，免 Root）。首次打开按 6 步向导依次完成存储权限体检、离线语音与基础偏好配置。',
      en: 'Download Heracles v1.1.2 (ARM64, non-root) from GitHub or Gitee. On first launch, follow the 6-step onboarding wizard to check permissions, offline voice, and defaults.',
    },
    tips: {
      zh: ['Android 12+ (API 31) 免 Root 直接安装', '内置 14M 离线语音模型随包可用'],
      en: ['Android 12+ (API 31), zero root required', 'Bundled 14M offline speech ready out of the box'],
    },
    shot: './shots/perms-v3.webp',
  },
  {
    index: '02',
    tag: { zh: 'BYOK 模型配置', en: 'BYOK MODEL CONFIG' },
    title: { zh: '填入你自己的模型 API Key', en: 'Add Your Model API Key (BYOK)' },
    desc: {
      zh: '在引导页或「模型设置」中勾选 DeepSeek、通义千问 Qwen，或点击「添加第三方服务商」填入任意 OpenAI 兼容接口地址与密钥。支持随时切换思考档位，切换仅对新消息生效。',
      en: 'Pick DeepSeek or Qwen, or tap Add Third-Party Provider to connect any OpenAI-compatible endpoint. API keys stay strictly inside Android Keystore and request headers.',
    },
    tips: {
      zh: ['支持 OpenAI / Anthropic / Responses 三轨协议', 'API Key 仅存 Android Keystore，绝不进日志'],
      en: ['OpenAI-compatible, Anthropic & Responses support', 'Keys stored in Keystore, never logged'],
    },
    shot: './shots/model-v3.webp',
  },
  {
    index: '03',
    tag: { zh: '工作区与指令', en: 'WORKSPACE & PROMPT' },
    title: { zh: '授权真实项目，直接说需求', en: 'Open Workspace & Describe Task' },
    desc: {
      zh: '使用 App 默认工作区（自动挂载至 PRoot 沙箱 /opt/ws-real，改完命令立刻能读），或用系统文件选择器授权 /sdcard 上的既有代码目录。支持打字、离线语音转写或拍照附带报错截图。',
      en: 'Use the default workspace (auto-mounted at /opt/ws-real in PRoot) or grant any /sdcard project via SAF. Type prompts, dictate offline, or attach photos/files directly.',
    },
    tips: {
      zh: ['默认工作区自动同步进沙箱 /opt/ws-real', '支持语音边说边出字、拍照直接进附件'],
      en: ['Default workspace syncs live with /opt/ws-real', 'Live offline voice dictation & photo attachments'],
    },
    shot: './shots/workspace-v3.webp',
  },
  {
    index: '04',
    tag: { zh: '审阅与可控执行', en: 'REVIEW & GUARDED RUN' },
    title: { zh: '看 Diff、点审批、随时压缩上下文', en: 'Inspect Diffs, Approve & Compact' },
    desc: {
      zh: '点开对话里的工具卡上拉抽屉，独立滚动查看命令输出、退出码与行级 Diff；敏感写操作与高危命令由你点头放行。长会话可用 /compact 压缩，拿不准的选择还能切入 JEV 决策模式。',
      en: 'Tap any tool card to open a bottom sheet with command output, pinned exit code, and line-level diffs. Approve risky commands, run /compact on long chats, or use JEV mode for quick decisions.',
    },
    tips: {
      zh: ['手动审批 / 工作区内修改 / 完全访问三档可切', '支持 /compact 与 /autocompact 0.85 控制上下文'],
      en: ['Switchable Manual / Workspace / Full approval tiers', 'Control context with /compact & /autocompact'],
    },
    shot: './shots/chat-v3.webp',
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
        '严格 append-only 会话日志，最大化云端 Prompt Cache 命中率',
        '结构化工具调用协议与解析失败零猜测原则',
        '899 项纯 Dart 单元测试持续回归，dart analyze 零告警',
      ],
      en: [
        'Strict append-only session logs maximize cloud prompt cache hit rates.',
        'Constrained tool schemas with zero-guessing parse failure handling.',
        '891 pure Dart unit tests passing continuously with zero static analysis warnings.',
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
      zh: '21 个 Kotlin 设备桥模块 · 非 Root 容器运行',
      en: '21 Kotlin bridge modules · Non-root sandbox execution',
    },
    summary: {
      zh: '通过 MethodChannel 与前台服务将安卓设备能力安全桥接给智能体：文件系统、Shell 执行、工作区注册、Shizuku 探测、健康度与温控保护一应俱全。',
      en: 'Safely exposes Android capabilities to the agent over MethodChannel and foreground services: file I/O, shell execution, workspace registry, Shizuku detection, health checks, and thermal protection.',
    },
    bullets: {
      zh: [
        'PRoot + Alpine rootfs 独立文件系统，默认工作区直挂 /opt/ws-real',
        '44.0 °C 温度熔断自动暂停保护，防止真机构建过热降频',
        '进程内 ZipAligner 与自校验机制，不依赖外部 glibc 二进制',
      ],
      en: [
        'Isolated PRoot + Alpine rootfs with default workspace mounted at /opt/ws-real.',
        '44.0 °C thermal circuit breaker automatically pauses builds to protect the device.',
        'In-process ZipAligner with self-verification — zero external glibc binary dependencies.',
      ],
    },
    tech: ['Kotlin', 'Flutter', 'PRoot', 'Shizuku', 'Alpine rootfs', 'Android 12+'],
    linkLabel: { zh: '在 GitHub 查看安卓桥接源码 ↗', en: 'Inspect Android Bridge ↗' },
    linkUrl: 'https://github.com/theohowie/Heracles/tree/master/app/android',
  },
  {
    index: '03',
    pill: { zh: '端侧 AI · 决策与自动化', en: 'EDGE AI · JEV & AUTOMATION' },
    title: { zh: '离线语音、JEV 决策与自动化', en: 'Offline Voice, JEV & Automation' },
    subtitle: {
      zh: '内置 14M 本地流式语音 · 决策引擎 · 四态周期任务',
      en: 'Bundled 14M local streaming voice · JEV engine · 4-mode schedules',
    },
    summary: {
      zh: '内置轻量化离线语音模型，断网也能秒级语音转文字；遇到纠结问题可切入 JEV 决策模式获取「推荐 / 不推荐 + 置信度」；配合全新自动化任务表单，让日常检查按计划井然有序。',
      en: 'Bundled offline speech recognition works without internet. Switch to JEV decision mode for clear verdicts with confidence scores, and schedule recurring tasks with the unified automation sheet.',
    },
    bullets: {
      zh: [
        '14M 端侧流式语音推理，免上传隐私音频，即说即转',
        '支持每日、每周、每月与自定义间隔的灵活定时调度',
        '六步设置同源引导向导，首次打开即可完成模型、语音与权限配置',
      ],
      en: [
        '14M on-device streaming speech keeps voice audio 100% private.',
        'Flexible daily, weekly, monthly, and custom-interval task scheduling.',
        'Unified 6-step onboarding wizard mirrors settings pages for instant setup.',
      ],
    },
    tech: ['Local 14M Voice', 'JEV Decision', 'Stream Events', 'Cupertino Minimal UI'],
    linkLabel: { zh: '查看 v1.1.2 发布说明 ↗', en: 'View Release Notes v1.1.2 ↗' },
    linkUrl: 'https://github.com/theohowie/Heracles/releases/tag/v1.1.2',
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

export const STATUS_CHANGELOG = [
  {
    zh: '平板与大屏自适应三栏工作台（同一 APK 自动适配）：手机 <600dp 保持原样，折叠屏/平板竖屏左右互斥，平板横屏左栏常驻可收起且保留滑动呼出；右侧工作台直接承载文件 / 浏览器 / 终端 / Git / 多智能体团队，支持挤压分屏、拖拽拉宽与中右一键互换；设置页全量左右分栏且右侧子页统一带返回按钮',
    en: 'Adaptive tablet 3-pane workbench (same APK): phones (<600dp) stay unchanged, medium widths auto-toggle mutually exclusive panes, and landscape tablets get a persistent collapsible left sidebar with swipe gestures, a resizable/swappable right workbench (Files, Browser, Terminal, Git, Subagents), and full Master-Detail split Settings with back navigation.',
  },
  {
    zh: '全新「群聊模式（Group Chat Arena）」：侧边栏独立入口、多房间完全隔离、角色直绑已配置服务商真实模型；微信风格圆角头像与尖角气泡、长按头像 @ 角色、支持「抢着发言（并发流式）/ 顺序 / 随机」与 1–10 轮 God 自动主持，右上角 ··· 进入微信风格群聊信息页',
    en: 'New Group Chat Arena: isolated multi-room multi-model arena with WeChat-style avatars & bubbles, long-press avatar @mention, concurrent race/sequential/random speaking, 1–10 God-directed rounds, and Group Info page.',
  },
  {
    zh: '多智能体专职分工底座：内核新增 researcher（只读隔离）/ coder / reviewer 专职子代理与写冲突防撞调度器，设置页新增「多智能体模式」开关',
    en: 'Multi-Agent role foundation: added specialized researcher (read-only), coder, and reviewer subagents with write-conflict wave scheduling and a Settings toggle.',
  },
  {
    zh: '应用内直接更新 + Markdown 日志渲染：发现新版本弹窗支持 Markdown 排版与回弹「现在更新」按钮，点击后在 App 内实时进度下载 APK 并经 FileProvider 直接拉起系统安装器',
    en: 'In-app APK updater & Markdown changelog: update dialog renders Markdown notes with a springy Update Now button, live download progress, and direct Android FileProvider installation.',
  },
  {
    zh: 'PPTX 高保真原始版式还原：完整叠合 slideMaster / slideLayout / slide 三层背景与装饰元素，支持深浅主题 clrMap、style fillRef/fontRef、占位符坐标继承与图片填充形状',
    en: 'High-fidelity PPTX slide preview: composites slideMaster, slideLayout, and slide layers with dark/light clrMap themes, style fillRef/fontRef, placeholder inheritance, and image-filled shapes.',
  },
  {
    zh: '微信 ClawBot 智能体动态主动关怀：心跳触发时结合时段、定时任务、历史上下文与三作用域记忆，由 Agent 生成 1–3 句简短自然的天气/生活/工作关怀语推送给用户',
    en: 'Agent-generated WeChat ClawBot proactive care: heartbeat combines time-of-day, scheduled tasks, chat context, and 3-scope memory to craft concise natural care messages.',
  },
  {
    zh: '「关于 Heracles」新增项目官网直链与检查更新功能：启动自动静默检测（默认走 Gitee，失败回退 GitHub），发现新版本自动弹窗展示本次更新内容',
    en: 'Added Official Website link and automatic Update Checker in About Heracles (Gitee default with GitHub fallback, showing release notes in-app).',
  },
  {
    zh: '六步引导与设置页完全对齐：第 3 步支持 DeepSeek / Qwen 与自定义第三方服务商，点击直接弹出底部抽屉填写配置',
    en: 'Unified 6-step onboarding with Settings pages: Step 3 supports DeepSeek, Qwen, and custom third-party providers via bottom sheet.',
  },
  {
    zh: '重构新建自动化任务表单：收紧卡片间距、开始与结束日期同行并排、支持每日 / 每周 / 每月 / 自定义间隔四态重复',
    en: 'Redesigned automation composer: tighter card spacing, side-by-side start/end dates, and 4 recurrence modes.',
  },
  {
    zh: '正式签名发布包（CN=Heracles，v1.1.2+57，51.7 MiB arm64-only），与旧 debug 签名不兼容，旧 debug 版需先卸载重装',
    en: 'Signed release build (CN=Heracles, v1.1.2+57, 51.7 MiB arm64-only); uninstall old debug builds before installing.',
  },
  {
    zh: 'Anthropic / Responses / Chat Completions 三条轨共用 URL 拼接器：baseUrl 已带 /v1 不再重复拼接',
    en: 'Shared URL joiner across Anthropic, Responses, and Chat Completions prevents duplicate /v1 path segments.',
  },
  {
    zh: '设置页上下文窗口与输出上限按 128K / 32K / 1M 直观显示，界面支持中文 / English 实时切换',
    en: 'Context & output limits display cleanly as 128K / 32K / 1M with live Chinese / English language switching.',
  },
  {
    zh: '超时判定与断网文案彻底分离，编码层已下线能力如实提示「不可用」不再永久转圈',
    en: 'Timeout errors are cleanly separated from offline errors; retired self-check controls report unavailable honestly.',
  },
];

export const STATUS_RUNS = [
  {
    date: '2026-12-15',
    tag: { zh: '构建', en: 'Build' },
    text: {
      zh: 'v1.1.2 正式签包出包：54,193,448 B = 51.7 MiB，versionCode 57，CN=Heracles',
      en: 'v1.1.2 signed release built: 54,193,448 B (51.7 MiB), versionCode 57, CN=Heracles',
    },
  },
  {
    date: '2026-12-15',
    tag: { zh: '真Key', en: 'Live Key' },
    text: {
      zh: '真 Key 端到端实测：OpenAI 兼容 80 工具全链路 + 98.6% 缓存命中；Anthropic 思考档位 wire 修复复验通过',
      en: 'Live-key E2E verified: OpenAI-compatible 80 tools + 98.6% cache hit; Anthropic thinking wire fix verified',
    },
  },
  {
    date: '2026-12-15',
    tag: { zh: '单测', en: 'Tests' },
    text: {
      zh: 'backend dart test 899/899 · dart analyze / flutter analyze 零告警 · 字号铁律与平板回归 14/14 全绿',
      en: 'backend dart test 899/899 · dart/flutter analyze clean · typography & tablet regression 14/14 passed',
    },
  },
  {
    date: '2026-10-30',
    tag: { zh: '真机', en: 'Device' },
    text: {
      zh: '文件工具写工作区 → 沙箱 /opt/ws-real 读写一致；三作用域记忆五项全过',
      en: 'Workspace file tools synced with sandbox /opt/ws-real; 3-scope memory 5/5 passed',
    },
  },
  {
    date: '2026-10-29',
    tag: { zh: '真机', en: 'Device' },
    text: {
      zh: '长任务前缀缓存实测：累计 90–95%、稳态 96–99%',
      en: 'Long-session prompt cache hit rate: 90–95% cumulative, 96–99% steady state',
    },
  },
];

export const STATUS_WORKS = [
  { zh: '平板/大屏全覆盖自适应布局：常驻可收起侧边栏、挤压式可拖宽工作台与左右互换、设置分栏', en: 'Full tablet adaptive layout: collapsible sidebar, resizable/swappable workbench & split Settings' },
  { zh: '文件工具写工作区 → 沙箱 /opt/ws-real + SAF ↔ 私有沙箱双向增量镜像同步', en: 'Workspace file tools → sandbox /opt/ws-real + bidirectional SAF ↔ private sandbox mirror sync' },
  { zh: '沙箱执行链路：T0/T1/T2 + 快照备份回滚 + 本地端口扫描一键预览 + 原生 git / OpenSSH', en: 'PRoot sandbox: T0/T1/T2 + snapshot rollback + localhost port preview + native git & OpenSSH' },
  { zh: '大项目 Repo-Map 代码索引（repo_map）与批量文件夹作业审阅汇总（batch_review_folder → XLSX/CSV）', en: 'Repo-Map code index (repo_map) & batch folder homework review (batch_review_folder → XLSX/CSV)' },
  { zh: '对话原生 LaTeX 数学公式渲染、代码语法高亮与轻量手改保存、一键导出可打印 A4 PDF', en: 'Native LaTeX math rendering, syntax-highlighted inline code editor & one-tap A4 PDF export' },
  { zh: '16:9 主题 PPTX + 演讲者备注（notesSlides）、DOCX 内嵌图片与确定性表格分析报告', en: '16:9 themed PPTX with speaker notes, DOCX embedded images & deterministic data reports' },
  { zh: '费用估算与会话预算提醒、TTFT/tok/s 可观测性、本地隐私双向脱敏开关与整机配置脱敏备份', en: 'Cost estimator & budget alerts, TTFT/tok/s observability, local privacy redaction & sanitized config backup' },
  { zh: '持久目录/环境变量终端 + Ctrl+C 中断 + 手机快捷符号栏；自动化 5 段 Cron 与外部 Intent 触发', en: 'Persistent CWD/env terminal with Ctrl+C & mobile keybar; 5-field Cron & external Intent automation' },
  { zh: '多通道机器人（飞书 / QQ 官方 v2 / 微信 ClawBot / OneBot 11）与 MCP 真实 JSON-RPC 探活', en: 'Multi-channel bots (Feishu / QQ v2 / WeChat ClawBot / OneBot 11) & real MCP JSON-RPC probing' },
  { zh: '内置 14M 离线中文流式语音（断网可用）、待办/提问/审批/切档四面板与多智能体团队协作', en: 'Bundled 14M offline streaming ASR, Todo/Ask/Approval/Mode panels & multi-agent team collaboration' },
  { zh: '内核 899 项 backend 纯 Dart 单测全绿，dart analyze / flutter analyze 零问题', en: '899 backend pure Dart unit tests passing; dart analyze / flutter analyze clean' },
];

export const STATUS_LIMITS = [
  { zh: 'Anthropic 协议已完成 thinking 思考档位映射与中转站真 Key 验证；原生官方 Claude 端点与 OpenAI Responses 轨端到端缓存命中仍待原生 Key 复核', en: 'Anthropic thinking wire mapping verified via live relay key; native Claude endpoint & OpenAI Responses cache-hit audit pending native keys' },
  { zh: 'JEV 决策模式当前走云端大模型，未接线的本地模型下载入口已在 v1.1.2 下线隐藏', en: 'JEV decision mode runs on cloud models; unwired local model download entry has been hidden in v1.1.2' },
  { zh: 'APK 专用构建/逆向五件套（build_apk / apk_*）已在 v1.1.2 默认隐藏，沙箱内仍可直接通过 shell 命令完成构建与签名', en: 'Dedicated APK build/repack toolset is hidden by default in v1.1.2 (manual shell build/sign remains available in sandbox)' },
  { zh: '记忆三作用域（私有 / 工作区 / 全局）：后端与单测完成，注入顺序端到端真机台账待补', en: '3-scope memory backend & tests complete; live-device injection-order audit pending' },
  { zh: '流式语音质量未做长句 / 强噪声 / 方言系统评测（更高精度可另下 SenseVoice）', en: 'Streaming ASR not yet benchmarked on noisy/dialect long speech' },
  { zh: '测试门禁：已补齐 GitHub Actions CI（后端 899 单测 + flutter analyze + Debug APK）；部分历史 UI 测试文件仍在陆续收敛', en: 'CI gate active via GitHub Actions (899 backend tests + flutter analyze + Debug APK); legacy UI tests undergoing cleanup' },
];

export const BUILD_MANIFEST = [
  { key: { zh: '版本', en: 'Version' }, val: 'v1.1.2' },
  { key: { zh: '版本码', en: 'Version Code' }, val: '57' },
  { key: { zh: '体积', en: 'Size' }, val: '51.7 MiB · arm64-only' },
  { key: { zh: '包名', en: 'Package' }, val: 'com.theohowie.heracles' },
  { key: { zh: '系统', en: 'Platform' }, val: 'Android 12+ · arm64' },
  { key: { zh: '许可', en: 'License' }, val: 'GPL-3.0' },
  { key: { zh: '签名', en: 'Signature' }, val: 'CN=Heracles (Release)' },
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
      zh: '最低要求 Android 12（API 31）及 ARM64（arm64-v8a）芯片，完全不需要 Root。通过 PRoot 用户态容器与系统文件选择器授权即可在普通安卓手机上稳定运行。',
      en: 'Heracles requires Android 12 (API 31) or higher on ARM64 (arm64-v8a) devices and does NOT require root access. It runs cleanly on stock Android via a user-space PRoot sandbox and SAF workspace grants.',
    },
  },
  {
    index: '03',
    q: {
      zh: '让智能体在手机上执行命令和改代码，安全如何保障？',
      en: 'How does Heracles keep shell execution and file edits safe?',
    },
    a: {
      zh: 'Heracles 不依赖提示词约束安全，而是由架构层强制执行「工具白名单 + 三态参数门禁（放行 / 需确认 / 拒绝）」。所有写文件必须先读后改，高危 Shell 命令会立即挂起并弹出审批卡片，只有你点击同意后才会执行。',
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
      zh: '不需要联网，也不会上传任何音频。安装包内置 14M 中文流式语音模型，随包带着、断网可用：点一下边说边出字，全部推理在手机端侧完成，保护隐私的同时在地铁、飞行模式下也能照常使用。',
      en: 'No internet is required and no audio ever leaves your phone. A compact 14M streaming speech model is bundled directly in the app for instant, private, offline dictation anywhere.',
    },
  },
  {
    index: '05',
    q: {
      zh: '支持哪些大模型？可以接我自己部署的第三方或本地接口吗？',
      en: 'Which AI models are supported? Can I use custom or self-hosted endpoints?',
    },
    a: {
      zh: '内置 DeepSeek 与通义千问 Qwen 快捷配置，同时也支持在引导页或模型设置页一键添加「第三方服务商」，自定义 Base URL、模型名称与 API Key，兼容主流 OpenAI / Anthropic / Responses 协议接口。',
      en: 'DeepSeek and Qwen presets are built in, and you can add any custom third-party provider with your own Base URL, model ID, and API key — supporting OpenAI-compatible, Anthropic, and Responses protocols.',
    },
  },
  {
    index: '06',
    q: {
      zh: '我的项目代码、聊天记录和 API Key 安全吗？会上传到开发者服务器吗？',
      en: 'Are my project code, chat history, and API keys private? Is there any relay server?',
    },
    a: {
      zh: '完全不经过开发者服务器。Heracles 是纯客户端直连架构：你的项目代码、JSONL 会话日志与本地记忆全部保存在手机本地；API Key 加密存放在 Android Keystore 中，只出现在直连你所选模型服务商的请求头里，绝不写入日志或崩溃堆栈，全部源码在 GitHub 公开可审计。',
      en: 'Nothing passes through any developer server. Heracles connects directly from your phone to your chosen model API: project files, JSONL session logs, and memory stay strictly on-device, and API keys live in Android Keystore (request headers only, never logged). Full source code is auditable on GitHub.',
    },
  },
  {
    index: '07',
    q: {
      zh: 'JEV 决策模式是什么？它和普通对话有什么区别？',
      en: 'What is JEV Decision Mode, and how does it differ from normal chat?',
    },
    a: {
      zh: '普通对话倾向于「两头讨好、各打五十大板」；当你纠结「该不该做」「选 A 还是选 B」时，可以切入 JEV 决策模式。它会调用专用决策模型，直接输出结构化的「推荐 / 不推荐 + 量化置信度」决策卡片——只给明确结论、不编造牵强理由，信息不足答不上时也会如实直说。',
      en: 'Standard chat often hedges with vague pros and cons. When you need a clear go/no-go call, JEV Decision Mode invokes a dedicated decision engine that returns a structured Recommend / Not Recommend card with a confidence score — no fabricated justifications, and honest refusal when evidence is insufficient.',
    },
  },
  {
    index: '08',
    q: {
      zh: '支持像 Claw 一样用聊天机器人（飞书 / QQ / 微信 ClawBot / OneBot）远程控制，或接入 MCP 吗？',
      en: 'Does it support Claw-style bot control (Feishu / QQ / WeChat ClawBot / OneBot) or MCP servers?',
    },
    a: {
      zh: '均已接入落地！多端机器人服务（bot_service）支持飞书长连接、QQ 官方 v2、微信 ClawBot iLink 与 QQ OneBot 11 四大通道，凭据与白名单隔离存放在 Android Keystore，支持离线排队并在同一条 fail-closed 智能体闭环中自动执行回复；MCP 服务（mcp_service）已打通真实 JSON-RPC 探活与工具拉取，且双闸禁止将密钥写入明文 env。',
      en: 'Yes — both are implemented! The multi-channel bot service supports Feishu long-connection, QQ Official v2, WeChat ClawBot iLink, and QQ OneBot 11 with Keystore-isolated credentials, offline queueing, and the same fail-closed agent pipeline. MCP supports real JSON-RPC probing and tool discovery with double-gate secret blocking.',
    },
  },
];
