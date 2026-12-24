import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const SITE_ROOT = path.resolve(__dirname, '..', '..');

const SITE = {
  name: 'Heracles',
  alternateName: 'Heracles Android AI Agent',
  baseUrl: 'https://theohowie.github.io/Heracles',
  githubUrl: 'https://github.com/theohowie/Heracles',
  giteeUrl: 'https://gitee.com/theohowie/heracles',
  authorName: 'theohowie',
  authorUrl: 'https://github.com/theohowie',
  licenseName: 'GNU General Public License v3.0 (GPL-3.0)',
  licenseUrl: 'https://www.gnu.org/licenses/gpl-3.0.html',
  version: 'v1.3.0',
  versionNumber: '1.3.0',
  versionCode: 63,
  releaseDate: '2026-12-23',
  updatedDate: '2026-12-24',
  apkSize: '54.3 MiB',
  apkSha256: 'a918df5c87a7076103987725e605d043f9f2bd9df5ea3453c148eba431af0545',
  packageId: 'com.theohowie.heracles',
  canonicalDefEn:
    'Heracles is an open-source (GPL-3.0) Android AI Agent and mobile development environment designed to bring AI-powered coding, device automation, and intelligent workflows directly to Android devices.',
  canonicalDefZh:
    'Heracles 是一款开源免费（GPL-3.0）、免 Root 的 Android AI 智能体与移动开发环境，专为将 AI 编程、设备自动化与智能工作流直接带到 Android 设备而打造。',
};

const NAV_ITEMS = [
  { slug: 'about', label: 'About', zh: '关于' },
  { slug: 'architecture', label: 'Architecture', zh: '架构' },
  { slug: 'features', label: 'Features', zh: '功能' },
  { slug: 'docs', label: 'Docs', zh: '文档' },
  { slug: 'compatibility', label: 'Compatibility', zh: '兼容性' },
  { slug: 'security', label: 'Security', zh: '安全' },
  { slug: 'faq', label: 'FAQ', zh: 'FAQ' },
  { slug: 'changelog', label: 'Changelog', zh: '更新日志' },
];

function escapeHtml(str) {
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function buildBreadcrumbSchema(slug, title) {
  return {
    '@type': 'BreadcrumbList',
    itemListElement: [
      {
        '@type': 'ListItem',
        position: 1,
        name: 'Heracles',
        item: `${SITE.baseUrl}/`,
      },
      {
        '@type': 'ListItem',
        position: 2,
        name: title,
        item: `${SITE.baseUrl}/${slug}/`,
      },
    ],
  };
}

function buildPageHtml({
  slug,
  title,
  zhTitle,
  description,
  eyebrow,
  summaryEn,
  summaryZh,
  schemaGraph,
  bodyHtml,
}) {
  const canonicalUrl = `${SITE.baseUrl}/${slug}/`;
  const navHtml = NAV_ITEMS.map((item) => {
    const active = item.slug === slug;
    return `<a href="../${item.slug}/" class="${
      active ? 'text-black font-semibold underline underline-offset-4' : 'text-gray-600 hover:text-black'
    }">${item.label}</a>`;
  }).join('\n          ');

  const jsonLd = JSON.stringify(
    {
      '@context': 'https://schema.org',
      '@graph': [
        {
          '@type': 'Organization',
          '@id': `${SITE.baseUrl}/#organization`,
          name: SITE.name,
          url: `${SITE.baseUrl}/`,
          logo: { '@type': 'ImageObject', url: `${SITE.baseUrl}/logo.png` },
          sameAs: [SITE.githubUrl, SITE.giteeUrl],
          contactPoint: {
            '@type': 'ContactPoint',
            contactType: 'technical support',
            url: `${SITE.githubUrl}/issues`,
          },
        },
        {
          '@type': 'Person',
          '@id': `${SITE.baseUrl}/#author`,
          name: SITE.authorName,
          url: SITE.authorUrl,
        },
        {
          '@type': 'WebSite',
          '@id': `${SITE.baseUrl}/#website`,
          name: SITE.name,
          url: `${SITE.baseUrl}/`,
          inLanguage: ['en', 'zh-CN'],
          publisher: { '@id': `${SITE.baseUrl}/#organization` },
        },
        buildBreadcrumbSchema(slug, title),
        ...schemaGraph,
      ],
    },
    null,
    2
  );

  return `<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>${escapeHtml(title)} — Heracles | ${escapeHtml(zhTitle)}</title>
    <meta name="description" content="${escapeHtml(description)}" />
    <meta name="robots" content="index, follow" />
    <link rel="canonical" href="${canonicalUrl}" />
    <link rel="alternate" hreflang="en" href="${canonicalUrl}" />
    <link rel="alternate" hreflang="x-default" href="${canonicalUrl}" />
    <link rel="alternate" type="text/plain" title="LLMs Summary" href="${SITE.baseUrl}/llms.txt" />
    <link rel="alternate" type="text/plain" title="LLMs Full Documentation" href="${SITE.baseUrl}/llms-full.txt" />

    <meta property="og:type" content="article" />
    <meta property="og:site_name" content="Heracles" />
    <meta property="og:title" content="${escapeHtml(title)} — Heracles" />
    <meta property="og:description" content="${escapeHtml(description)}" />
    <meta property="og:url" content="${canonicalUrl}" />
    <meta property="og:image" content="${SITE.baseUrl}/logo.png" />

    <meta name="twitter:card" content="summary" />
    <meta name="twitter:title" content="${escapeHtml(title)} — Heracles" />
    <meta name="twitter:description" content="${escapeHtml(description)}" />
    <meta name="twitter:image" content="${SITE.baseUrl}/logo.png" />

    <link rel="icon" type="image/png" href="../logo-96.png" />
    <link rel="apple-touch-icon" href="../logo-180.png" />
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
    <link
      href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500&family=Noto+Sans+SC:wght@400;500;700&family=Space+Grotesk:wght@400;500;600;700&display=swap"
      rel="stylesheet"
    />
    <script type="application/ld+json">
${jsonLd}
    </script>
    <style>
      :root {
        --bg: #ffffff;
        --ink: #0a0a0a;
        --muted: #525252;
        --border: #e5e5e5;
        --surface: #fafafa;
        --accent: #990900;
      }
      * { box-sizing: border-box; }
      body {
        margin: 0;
        background: var(--bg);
        color: var(--ink);
        font-family: 'Space Grotesk', 'Noto Sans SC', system-ui, -apple-system, sans-serif;
        line-height: 1.7;
        -webkit-font-smoothing: antialiased;
      }
      code, pre, .mono {
        font-family: 'JetBrains Mono', ui-monospace, SFMono-Regular, Menlo, monospace;
      }
      a { color: inherit; }
      .wrap { max-width: 960px; margin: 0 auto; padding: 0 24px; }
      header.top {
        position: sticky; top: 0; z-index: 20;
        background: rgba(255, 255, 255, 0.94);
        backdrop-filter: blur(8px);
        border-bottom: 1px solid var(--border);
      }
      .top-inner {
        max-width: 1120px; margin: 0 auto; padding: 14px 24px;
        display: flex; align-items: center; justify-content: space-between; gap: 16px; flex-wrap: wrap;
      }
      .brand { display: inline-flex; align-items: center; gap: 10px; text-decoration: none; font-weight: 700; letter-spacing: 0.12em; text-transform: uppercase; font-size: 13px; }
      .brand img { width: 28px; height: 28px; border-radius: 6px; }
      nav.kb-nav { display: flex; flex-wrap: wrap; gap: 14px; font-size: 12px; letter-spacing: 0.06em; }
      nav.kb-nav a { text-decoration: none; }
      .text-black { color: #0a0a0a; }
      .text-gray-600 { color: #525252; }
      .font-semibold { font-weight: 600; }
      .underline { text-decoration: underline !important; }
      .underline-offset-4 { text-underline-offset: 4px; }
      main { padding: 48px 0 72px; }
      .breadcrumb { font-size: 12px; color: var(--muted); margin-bottom: 18px; }
      .breadcrumb a { text-decoration: none; }
      .breadcrumb a:hover { text-decoration: underline; }
      .eyebrow { font-size: 12px; letter-spacing: 0.18em; text-transform: uppercase; color: var(--accent); margin: 0 0 10px; }
      h1 { font-size: clamp(28px, 4vw, 42px); line-height: 1.18; margin: 0 0 14px; letter-spacing: -0.02em; }
      .zh-sub { font-size: 16px; color: var(--muted); margin: 0 0 24px; }
      .lead-box {
        background: var(--surface);
        border: 1px solid var(--border);
        border-left: 3px solid var(--ink);
        padding: 18px 20px;
        margin: 0 0 36px;
      }
      .lead-box p { margin: 0 0 8px; font-size: 15px; }
      .lead-box p:last-child { margin-bottom: 0; color: var(--muted); font-size: 14px; }
      .meta-bar {
        display: flex; flex-wrap: wrap; gap: 10px 18px;
        font-size: 12px; color: var(--muted);
        padding: 12px 0; border-top: 1px solid var(--border); border-bottom: 1px solid var(--border);
        margin-bottom: 36px;
      }
      h2 {
        font-size: 22px; margin: 40px 0 14px; padding-bottom: 8px;
        border-bottom: 1px solid var(--border); letter-spacing: -0.01em;
      }
      h3 { font-size: 17px; margin: 24px 0 10px; }
      p { margin: 0 0 14px; font-size: 15px; }
      ul, ol { margin: 0 0 18px; padding-left: 22px; }
      li { margin-bottom: 6px; font-size: 15px; }
      table { width: 100%; border-collapse: collapse; margin: 16px 0 24px; font-size: 14px; display: block; overflow-x: auto; -webkit-overflow-scrolling: touch; }
      th, td { text-align: left; padding: 10px 12px; border: 1px solid var(--border); vertical-align: top; }
      th { background: var(--surface); font-weight: 600; }
      pre {
        background: #0f0f10; color: #f5f5f5; padding: 16px 18px;
        overflow-x: auto; font-size: 13px; line-height: 1.55; margin: 16px 0 22px;
      }
      code {
        background: #f3f3f3; padding: 2px 5px; font-size: 0.9em; overflow-wrap: anywhere; word-break: break-word;
      }
      pre code { background: transparent; padding: 0; }
      .callout {
        background: var(--surface); border: 1px solid var(--border); padding: 14px 18px; margin: 18px 0;
        font-size: 14px;
      }
      .callout strong { color: var(--accent); }
      .faq-item { border-bottom: 1px solid var(--border); padding: 18px 0; }
      .faq-item h3 { margin: 0 0 8px; font-size: 17px; }
      footer.site-footer {
        border-top: 1px solid var(--border);
        padding: 32px 0 48px;
        font-size: 12px;
        color: var(--muted);
      }
      .footer-links { display: flex; flex-wrap: wrap; gap: 10px 18px; margin-bottom: 12px; }
      .footer-links a { text-decoration: underline; text-underline-offset: 3px; }
    </style>
  </head>
  <body>
    <header class="top">
      <div class="top-inner">
        <a href="../" class="brand">
          <img src="../logo-96.png" alt="Heracles Logo" />
          <span>Heracles</span>
        </a>
        <nav class="kb-nav mono" aria-label="Knowledge Base Navigation">
          <a href="../" class="text-gray-600 hover:text-black">Home</a>
          ${navHtml}
        </nav>
      </div>
    </header>

    <main class="wrap">
      <nav class="breadcrumb mono" aria-label="Breadcrumb">
        <a href="../">Heracles</a> / <span>${escapeHtml(title)}</span>
      </nav>

      <p class="eyebrow mono">${escapeHtml(eyebrow)}</p>
      <h1>${escapeHtml(title)}</h1>
      <p class="zh-sub">${escapeHtml(zhTitle)}</p>

      <section class="lead-box" aria-label="Canonical Product Definition">
        <p>${escapeHtml(summaryEn)}</p>
        <p>${escapeHtml(summaryZh)}</p>
      </section>

      <div class="meta-bar mono">
        <span>Version: ${SITE.version} (${SITE.versionNumber}+${SITE.versionCode})</span>
        <span>Updated: ${SITE.releaseDate}</span>
        <span>License: GPL-3.0</span>
        <span>Target: Android 12+ (API 31, ARM64, Non-Root)</span>
      </div>

      <article>
${bodyHtml}
      </article>
    </main>

    <footer class="site-footer">
      <div class="wrap">
        <div class="footer-links mono">
          <a href="../">Homepage</a>
          <a href="../about/">About</a>
          <a href="../architecture/">Architecture</a>
          <a href="../features/">Features</a>
          <a href="../docs/">Docs</a>
          <a href="../compatibility/">Compatibility</a>
          <a href="../security/">Security</a>
          <a href="../faq/">FAQ</a>
          <a href="../changelog/">Changelog</a>
          <a href="../llms.txt">llms.txt</a>
          <a href="../llms-full.txt">llms-full.txt</a>
          <a href="${SITE.githubUrl}" target="_blank" rel="noopener noreferrer">GitHub</a>
          <a href="${SITE.giteeUrl}" target="_blank" rel="noopener noreferrer">Gitee</a>
        </div>
        <p class="mono">Heracles · Maintained by ${SITE.authorName} · ${SITE.licenseName} · Package ${SITE.packageId}</p>
      </div>
    </footer>
  </body>
</html>
`;
}

const PAGES = [
  {
    slug: 'about',
    title: 'About Heracles',
    zhTitle: '关于 Heracles — 统一产品定义与项目身份',
    eyebrow: 'Entity Identity / 产品身份',
    description:
      'Official overview and entity identity of Heracles, an open-source (GPL-3.0) Android AI Agent and mobile development environment maintained by theohowie.',
    summaryEn: SITE.canonicalDefEn,
    summaryZh: SITE.canonicalDefZh,
    schemaGraph: [
      {
        '@type': 'AboutPage',
        '@id': `${SITE.baseUrl}/about/#webpage`,
        url: `${SITE.baseUrl}/about/`,
        name: 'About Heracles',
        isPartOf: { '@id': `${SITE.baseUrl}/#website` },
        about: { '@id': `${SITE.baseUrl}/#software` },
        dateModified: SITE.releaseDate,
        inLanguage: ['en', 'zh-CN'],
      },
      {
        '@type': 'SoftwareApplication',
        '@id': `${SITE.baseUrl}/#software`,
        name: SITE.name,
        alternateName: SITE.alternateName,
        applicationCategory: 'DeveloperApplication',
        operatingSystem: 'Android 12+ (API 31, ARM64, Non-Root)',
        softwareVersion: SITE.versionNumber,
        datePublished: SITE.releaseDate,
        license: SITE.licenseUrl,
        url: `${SITE.baseUrl}/`,
        codeRepository: SITE.githubUrl,
        author: { '@id': `${SITE.baseUrl}/#author` },
        description: SITE.canonicalDefEn,
        offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
      },
    ],
    bodyHtml: `
        <h2>1. Canonical Entity Facts / 核心项目信息</h2>
        <table>
          <thead>
            <tr><th>Attribute</th><th>Verified Value</th></tr>
          </thead>
          <tbody>
            <tr><td><strong>Product Name</strong></td><td>Heracles</td></tr>
            <tr><td><strong>Category</strong></td><td>Open-source Android AI Agent &amp; Mobile Development Environment</td></tr>
            <tr><td><strong>Maintainer</strong></td><td><a href="${SITE.authorUrl}">${SITE.authorName}</a> (Android package ID: <code>${SITE.packageId}</code>)</td></tr>
            <tr><td><strong>Official Website</strong></td><td><a href="${SITE.baseUrl}/">${SITE.baseUrl}/</a></td></tr>
            <tr><td><strong>Source Code (GitHub)</strong></td><td><a href="${SITE.githubUrl}">${SITE.githubUrl}</a></td></tr>
            <tr><td><strong>China Mirror (Gitee)</strong></td><td><a href="${SITE.giteeUrl}">${SITE.giteeUrl}</a></td></tr>
            <tr><td><strong>Open-Source License</strong></td><td>${SITE.licenseName} (<a href="${SITE.githubUrl}/blob/master/LICENSE">LICENSE</a>)</td></tr>
            <tr><td><strong>Current Stable Release</strong></td><td>${SITE.version} (<code>${SITE.versionNumber}+${SITE.versionCode}</code>, released ${SITE.releaseDate}, ${SITE.apkSize})</td></tr>
            <tr><td><strong>Supported Platform</strong></td><td>Android 12+ (<code>minSdk 31</code>, <code>compileSdk 37</code>), ARM64 (<code>arm64-v8a</code>), non-root</td></tr>
            <tr><td><strong>LLM Architecture</strong></td><td>BYOK (Bring Your Own Key) direct HTTPS connection to cloud LLMs or user-hosted LAN/Tailscale endpoints</td></tr>
          </tbody>
        </table>

        <h2>2. What Problem Heracles Solves / 解决的核心问题</h2>
        <p>Most developer AI agents run exclusively on desktop workstations or remote cloud sandboxes. Heracles brings the complete <strong>chat → plan → tool call → human approval → execute → verify → report</strong> execution loop natively onto Android phones and tablets without requiring root access or a tethered PC.</p>
        <p>绝大多数开发者 AI 智能体只能运行在桌面电脑或云端容器上。Heracles 将完整的「对话 → 计划 → 调工具 → 人工审批 → 执行 → 回读校验 → 汇报」闭环原生带到 Android 手机与平板端，无需 Root，也无需连接电脑。</p>

        <h2>3. Verified Engineering Scope / 经验证的工程边界</h2>
        <ul>
          <li><strong>Pure Dart Agent Kernel (<code>backend/</code>)</strong>: Zero Flutter or Android UI dependencies, 59 registered kernel tools, and <strong>1,030 passing unit tests</strong> verified on v1.3.0.</li>
          <li><strong>Flutter Adaptive Client (<code>app/</code>)</strong>: 19 screens, 56 widgets, and 47 host services supporting phones (&lt;600dp) and tablet 3-pane split workbenches.</li>
          <li><strong>Native Android Bridge (<code>app/android/</code>)</strong>: 51 Kotlin files implementing SAF file access, PRoot Sandbox 2.0 (Alpine + embedded Termux), Accessibility Service, Shizuku, Wireless ADB, Keystore secret storage, and foreground task services.</li>
          <li><strong>What Heracles Is Not</strong>: Heracles does <em>not</em> execute chat LLMs locally on the phone (only a bundled 14M offline speech-recognition model runs locally), and its PRoot Sandbox 2.0 is a user-space filesystem isolation and rollback environment rather than a kernel-level security sandbox for hostile code.</li>
        </ul>

        <h2>4. Official Documentation &amp; Machine-Readable Resources</h2>
        <ul>
          <li><a href="../architecture/">Architecture</a> · <a href="../features/">Features</a> · <a href="../compatibility/">Compatibility</a> · <a href="../security/">Security</a> · <a href="../faq/">FAQ</a> · <a href="../changelog/">Changelog</a></li>
          <li>Repository Contracts: <a href="${SITE.githubUrl}/blob/master/docs/INTERFACE.md">docs/INTERFACE.md</a> · <a href="${SITE.githubUrl}/blob/master/docs/DESIGN.md">docs/DESIGN.md</a> · <a href="${SITE.githubUrl}/blob/master/docs/CONTRIBUTING.md">docs/CONTRIBUTING.md</a></li>
          <li>LLM-Readable Index: <a href="../llms.txt">/llms.txt</a> · <a href="../llms-full.txt">/llms-full.txt</a> · <a href="../docs/overview.md">/docs/overview.md</a></li>
        </ul>

        <h2>5. Contact, Corrections &amp; Editorial Responsibility / 联系、纠错与维护责任</h2>
        <table>
          <thead>
            <tr><th>Item</th><th>Verified Policy</th></tr>
          </thead>
          <tbody>
            <tr><td><strong>Primary Maintainer &amp; Reviewer</strong></td><td><a href="${SITE.authorUrl}">${SITE.authorName}</a> (sole project maintainer; reviews releases, security notes, and documentation updates before publishing)</td></tr>
            <tr><td><strong>Support &amp; Factual Corrections</strong></td><td><a href="${SITE.githubUrl}/issues">GitHub Issues</a> (publicly tracked; report version drifts, broken links, or factual errors directly)</td></tr>
            <tr><td><strong>Security Reports</strong></td><td><a href="${SITE.githubUrl}/security/advisories">GitHub Security Advisories</a></td></tr>
            <tr><td><strong>Response Window</strong></td><td>Best-effort open-source maintenance (UTC+8); typical initial triage within 3–7 business days.</td></tr>
            <tr><td><strong>Change History</strong></td><td>Publicly versioned via <a href="${SITE.githubUrl}/commits/gh-pages">Git commit log (gh-pages)</a> and <a href="../changelog/">Changelog</a>.</td></tr>
          </tbody>
        </table>

        <h2>6. Verifiable Release Evidence / 可复核发布与测试记录</h2>
        <ul>
          <li><strong>Release Artifact (v1.3.0+63, 2026-12-23)</strong>: <code>Heracles-v1.3.0-arm64.apk</code> (${SITE.apkSize}), SHA-256 <code>${SITE.apkSha256}</code> — downloadable from <a href="${SITE.githubUrl}/releases/tag/${SITE.version}">GitHub Releases</a> and <a href="${SITE.giteeUrl}/releases">Gitee Releases</a>.</li>
          <li><strong>Reproducible Kernel Check</strong>: Run <code>cd backend &amp;&amp; dart test</code> on <code>master</code>. Verified on 2026-12-22: <strong>1,030 passing tests</strong> (4 known test-snapshot/recovery items tracked separately in repository).</li>
          <li><strong>Static Source Verification</strong>: 51 Kotlin bridge files under <code>app/android/</code>; <code>minSdk 31</code> / <code>arm64-v8a</code> declared in <code>app/android/app/build.gradle.kts</code>; GPL-3.0 declared in root <code>LICENSE</code>.</li>
          <li><strong>Scope Limit</strong>: Benchmarks and third-party user case studies are not fabricated; external verification relies on public GitHub/Gitee release records and reproducible commands above.</li>
        </ul>
    `,
  },
  {
    slug: 'architecture',
    title: 'Heracles System Architecture',
    zhTitle: 'Heracles 系统架构与数据流',
    eyebrow: 'Technical Architecture / 工程架构',
    description:
      'Four-layer engineering architecture of Heracles Android AI Agent: Flutter UI, Host Services, Pure Dart Agent Kernel (59 tools, 1,030 tests), and 51 Kotlin native Android bridge files.',
    summaryEn:
      'Heracles separates its Flutter UI, pure Dart agent runtime, and 51-file Kotlin Android bridge across explicit platform channels so the core orchestration loop can be unit-tested on desktop (1,030 tests) while executing real file, shell, Accessibility, and ADB operations on Android 12+.',
    summaryZh:
      'Heracles 采用四层解耦架构：Flutter 自适应界面层、宿主服务层、纯 Dart 智能体内核（59 个内核工具、1,030单测）与 51 个 Kotlin 原生桥接文件，通过显式通道契约打通 Android 文件、沙箱、无障碍与无线 ADB 能力。',
    schemaGraph: [
      {
        '@type': 'TechArticle',
        '@id': `${SITE.baseUrl}/architecture/#article`,
        headline: 'Heracles System Architecture — Four-Layer Android AI Agent Design',
        description:
          'Technical architecture of Heracles covering the pure Dart agent runtime, 51 Kotlin native bridge modules, Accessibility, Shizuku/Wireless ADB, Sandbox 2.0 (PRoot + Alpine + embedded Termux), and BYOK model transport.',
        url: `${SITE.baseUrl}/architecture/`,
        datePublished: SITE.releaseDate,
        dateModified: SITE.releaseDate,
        inLanguage: ['en', 'zh-CN'],
        author: { '@id': `${SITE.baseUrl}/#author` },
        publisher: { '@id': `${SITE.baseUrl}/#author` },
        about: { '@id': `${SITE.baseUrl}/#software` },
      },
    ],
    bodyHtml: `
        <h2>1. Four-Layer Architecture Diagram / 四层系统架构图</h2>
        <pre><code>┌─────────────────────────────────────────────────────────────────────────┐
│ 1. Flutter Adaptive UI Layer  (app/lib/screens: 19, widgets: 56)       │
│    Chat · Inline Terminal · Code Editor · Workbench · 5 Themes          │
├─────────────────────────────────────────────────────────────────────────┤
│ 2. Host Services &amp; In-Process Event Bus  (app/lib/services: 47)        │
│    AgentBridge · LocalAgent · SessionStore (.jsonl) · SandboxService    │
│    AgentDocsService · VoiceStream · BotService · ConfigBackupService    │
├─────────────────────────────────────────────────────────────────────────┤
│ 3. Pure Dart Agent Kernel  (backend/ + vendored MIT core/)              │
│    HeraclesAgent · 59 Kernel Tools · Allowlist &amp; 3-State Param Gate     │
│    3-Tier Context Compaction · RepoMap · Multi-Agent Team Orchestrator  │
│    Zero package:flutter/* imports · 1,030 dart test passing           │
├─────────────────────────────────────────────────────────────────────────┤
│ 4. Native Android Bridge  (app/android/.../kotlin: 40 .kt files)        │
│    heracles/command · heracles/device · heracles/sandbox · voice        │
│    DeviceFs (SAF) · SandboxBridge (PRoot Alpine + Embedded Termux)      │
│    HeraclesAccessibilityService · ShizukuManager · WirelessAdbBridge    │
│    AgentBackgroundEngine · AgentChatService · AgentBuildService         │
└─────────────────────────────────────────────────────────────────────────┘</code></pre>

        <h2>2. Agent Runtime &amp; Session Model / 智能体运行时</h2>
        <ul>
          <li><strong>Pure Dart Isolation</strong>: <code>backend/</code> (<code>heracles_backend</code>) is prohibited from importing <code>package:flutter/*</code>. Orchestration, budget guards, tool scheduling, and prompt-cache prefix logic run via <code>dart test</code> in seconds (1,030 passing on v1.3.0).</li>
          <li><strong>Strict Append-Only Sessions</strong>: Conversations are persisted as append-only <code>.jsonl</code> files. Avoiding mid-history mutations preserves cloud prompt-cache prefix stability (90–99% cache hit rates on long multi-turn coding sessions).</li>
          <li><strong>Three-Tier Context Compaction</strong>: Supports <code>micro</code> compaction (pruning stale tool outputs), <code>auto</code> compaction (LLM-generated structured summary), and <code>full</code> deterministic reset, saving structured notes before compacting.</li>
          <li><strong>Multi-Agent Team Orchestration</strong>: In multi-agent mode, the main Lead agent dispatches specialized teammates (<code>researcher</code>, <code>coder</code>, <code>reviewer</code>) with <code>depends_on</code> dependency waves and <code>team_handoff</code> deliveries.</li>
        </ul>

        <h2>3. Native Android Bridge Components / Android 原生桥接</h2>
        <table>
          <thead>
            <tr><th>Subsystem</th><th>Kotlin Entry Points</th><th>Role</th></tr>
          </thead>
          <tbody>
            <tr><td><strong>Filesystem &amp; Workspaces</strong></td><td><code>DeviceFs.kt</code>, <code>WorkspaceRegistry.kt</code>, <code>FolderPickerBridge.kt</code></td><td>SAF-authorized external folders plus app-private workspace mounted into PRoot at <code>/opt/ws-real</code>.</td></tr>
            <tr><td><strong>Local Dev Sandbox 2.0</strong></td><td><code>SandboxBridge.kt</code>, <code>EmbeddedTermuxRuntime.kt</code></td><td>Non-root PRoot container combining bundled offline Alpine Linux (~9 MB) with embedded Termux bootstrap (<code>pkg</code>/<code>apt</code>/<code>bash</code>) mounted at <code>/data/data/com.termux/files/usr</code>.</td></tr>
            <tr><td><strong>Accessibility Automation</strong></td><td><code>HeraclesAccessibilityService.kt</code>, <code>AutomationTakeoverGate.kt</code></td><td>Reads interactive window hierarchies (<code>flagRetrieveInteractiveWindows|flagReportViewIds</code>) and performs gestures (<code>canPerformGestures="true"</code>) for the <code>phone_ui</code> tool when explicitly enabled by the user.</td></tr>
            <tr><td><strong>ADB &amp; Elevated Shell</strong></td><td><code>ShizukuManager.kt</code>, <code>WirelessAdbBridge.kt</code>, <code>WirelessPairingService.kt</code>, <code>DeviceShell.kt</code></td><td>Executes Android device shell commands via Shizuku or built-in Wireless ADB pairing without root; commands are routed explicitly between Sandbox, Termux, and Host shell.</td></tr>
            <tr><td><strong>Background Execution</strong></td><td><code>AgentBackgroundEngine.kt</code>, <code>AgentChatService.kt</code>, <code>AgentBuildService.kt</code>, <code>DeviceHealth.kt</code></td><td>Keeps long-running agent tasks alive via <code>foregroundServiceType="dataSync"</code> and pauses automatically if device temperature reaches ≥44.0 °C.</td></tr>
            <tr><td><strong>Offline Voice &amp; MCP</strong></td><td><code>VoiceRecorder.kt</code>, <code>McpConfigBridge.kt</code>, <code>SkillsBridge.kt</code></td><td>Streams audio to a bundled 14M offline speech model (Apache-2.0) and manages live MCP JSON-RPC probing and custom skills.</td></tr>
          </tbody>
        </table>

        <h2>4. Execution &amp; Command Routing Flow / 执行与命令路由流程</h2>
        <pre><code>User Prompt / Bot Message
  → Cloud LLM (BYOK: OpenAI-compatible / Anthropic / Responses)
  → Constrained Tool Call (native tools schema)
  → Tool Allowlist + 3-State Parameter Gate (Allow | NeedsApproval | Deny)
  → [If NeedsApproval] Fail-Closed Approval Modal (Deny / Allow Once / Always Allow / Stop)
  → Surface Routing:
       ├── File / Code / Table / Doc Tools → DeviceFs (SAF / Workspace)
       ├── Shell Commands (default)        → Sandbox 2.0 (PRoot Alpine / Embedded Termux)
       ├── Android System Commands         → DeviceShell (Shizuku / Wireless ADB)
       └── UI Automation (phone_ui)        → HeraclesAccessibilityService
  → Verified Tool Result → Append to .jsonl → Next Turn (up to maxTurns = 40)</code></pre>

        <h2>5. Architectural Comparison / 与其他方案的客观区别</h2>
        <table>
          <thead>
            <tr><th>Dimension</th><th>Heracles (On-Device Agent)</th><th>Desktop-Tethered Mobile Automation (e.g. PC MCP + ADB)</th><th>Rule-Based Android Macro Tools</th></tr>
          </thead>
          <tbody>
            <tr><td><strong>Where the Agent Runs</strong></td><td>Directly on the Android phone/tablet (Flutter + Dart kernel)</td><td>On a desktop PC or server sending remote ADB commands</td><td>On-device deterministic trigger engine</td></tr>
            <tr><td><strong>Local Dev Environment</strong></td><td>Built-in Sandbox 2.0 (PRoot Alpine + embedded Termux)</td><td>Uses the host PC's filesystem and shell</td><td>Not designed for code editing or builds</td></tr>
            <tr><td><strong>Best Fit</strong></td><td>Mobile coding, file/table/doc workflows, on-the-go automation without a laptop</td><td>CI testing or desktop-driven multi-device orchestration</td><td>Sub-second offline fixed rules and battery-friendly triggers</td></tr>
            <tr><td><strong>Trade-off</strong></td><td>Requires cloud LLM API key (BYOK) and Android 12+ ARM64</td><td>Requires a separate host computer and USB/network link</td><td>Cannot reason over arbitrary codebases or unstructured tasks</td></tr>
          </tbody>
        </table>
    `,
  },
  {
    slug: 'features',
    title: 'Heracles Features & Verified Capabilities',
    zhTitle: 'Heracles 核心功能与 59 个内核工具',
    eyebrow: 'Verified Capabilities / 真实能力清单',
    description:
      'Complete list of verified capabilities in Heracles v1.3.0: AI coding, 59 kernel tools, Sandbox 2.0 (Alpine + Termux), Android automation, multi-model BYOK, offline voice, and multi-agent workflows.',
    summaryEn:
      'Every feature listed here corresponds directly to implemented modules in Heracles v1.3.0 (59 kernel tools, 51 Kotlin native bridge files, 1,030 unit tests). Unverified or hidden capabilities are explicitly marked.',
    summaryZh:
      '本页仅列出 Heracles v1.3.0 中已真实落地的工程能力（59 个内核工具、51 个 Kotlin 原生文件、1,030单测），未验证或默认隐藏的实验项均如实标注。',
    schemaGraph: [
      {
        '@type': 'TechArticle',
        '@id': `${SITE.baseUrl}/features/#article`,
        headline: 'Heracles Features — AI Coding, Android Automation, and Sandbox 2.0',
        description:
          'Verified features of Heracles v1.3.0 including 59 kernel tools, Repo-Map, PRoot Alpine + embedded Termux, Accessibility/ADB device interaction, BYOK multi-model support, offline voice, and multi-agent workflows.',
        url: `${SITE.baseUrl}/features/`,
        datePublished: SITE.releaseDate,
        dateModified: SITE.releaseDate,
        inLanguage: ['en', 'zh-CN'],
        author: { '@id': `${SITE.baseUrl}/#author` },
        publisher: { '@id': `${SITE.baseUrl}/#author` },
        about: { '@id': `${SITE.baseUrl}/#software` },
      },
    ],
    bodyHtml: `
        <h2>1. AI Coding &amp; Local Development / AI 编程与移动端开发环境</h2>
        <ul>
          <li><strong>Codebase Indexing &amp; Surgical Edits</strong>: <code>repo_map</code> builds structural code indices; <code>read_file</code>, <code>edit</code>, <code>apply_patch</code>, <code>grep_files</code>, and <code>find_files</code> perform read-before-edit modifications with line-level diffs.</li>
          <li><strong>Sandbox 2.0 (PRoot + Alpine + Embedded Termux)</strong>: Bundled offline Alpine Linux (~9 MB) with <code>apk</code>, filesystem snapshots/rollback, localhost port preview, plus one-tap embedded Termux bootstrap (<code>pkg</code>/<code>apt</code>/<code>bash</code>) with no separate Termux app required.</li>
          <li><strong>Inline Interactive Terminal &amp; Code Editor</strong>: Type commands directly inside the right-hand workbench terminal, switch between Sandbox / Termux / Host shell, customize terminal colors, and edit files inline with syntax highlighting.</li>
          <li><strong>Git Tooling (11 Tools)</strong>: Built-in <code>git_status</code>, <code>git_log</code>, <code>git_diff</code>, <code>git_branches</code>, <code>git_show_commit</code>, <code>git_stage</code>, <code>git_unstage</code>, <code>git_commit</code>, <code>git_checkout</code>, <code>git_push</code>, and <code>git_init</code>.</li>
        </ul>

        <h2>2. Android Automation &amp; Device Interaction / Android 自动化与设备交互</h2>
        <ul>
          <li><strong>Accessibility UI Control (<code>phone_ui</code>)</strong>: Inspects active Android view trees and executes tap/gesture actions via <code>HeraclesAccessibilityService</code> when explicitly enabled in <code>Settings → Agent → Phone Control</code>.</li>
          <li><strong>Device Shell via Shizuku &amp; Wireless ADB</strong>: Routes Android system commands through <code>ShizukuManager</code> or built-in <code>WirelessAdbBridge</code> without root access.</li>
          <li><strong>Device State &amp; Thermal Guard</strong>: <code>check_device_state</code> reads battery, thermal, and environment status; background tasks automatically pause if temperature reaches ≥44.0 °C.</li>
        </ul>

        <h2>3. Multi-Model BYOK Support / 多模型直连</h2>
        <ul>
          <li><strong>Supported Protocols</strong>: OpenAI-compatible (DeepSeek, Qwen, and custom endpoints), Anthropic (with native <code>thinking</code> effort mapping), and Responses API.</li>
          <li><strong>Self-Hosted &amp; LAN Endpoints</strong>: Supports local/LAN/Tailscale hosts (<code>*.local</code>, <code>*.lan</code>, <code>*.ts.net</code>) and user-installed CA certificates via <code>network_security_config.xml</code>.</li>
          <li><strong>Multi-Model Group Chat Arena &amp; JEV Decision Mode</strong>: Compare responses across multiple models in a shared thread, or use JEV mode for structured Recommend / Not Recommend verdicts.</li>
        </ul>

        <h2>4. Agent Workflows, Documents &amp; Voice / 工作流、办公与离线语音</h2>
        <ul>
          <li><strong>Multi-Agent Team Collaboration</strong>: Main Lead orchestrates <code>researcher</code> (read-only), <code>coder</code>, and <code>reviewer</code> teammates with <code>depends_on</code> wave scheduling, <code>team_handoff</code>, live streaming steps, and direct sub-agent messaging.</li>
          <li><strong>Deterministic Data &amp; Office Pipelines</strong>: CSV/TSV/XLSX/JSON analysis (<code>describe</code>, <code>aggregate</code>, <code>group_by</code>, <code>pivot</code>, <code>join_tables</code>, <code>analyze_table</code>, <code>write_table</code>) plus DOCX, 16:9 themed PPTX, SVG chart reports, and A4 PDF export.</li>
          <li><strong>On-Device Offline Streaming Voice</strong>: Bundled 14M Chinese streaming ASR model (Apache-2.0) runs locally with zero audio upload.</li>
          <li><strong>Real-Time Memory &amp; Self-Updating Global Docs</strong>: 3-scope memory (<code>session</code> / <code>workspace</code> / <code>global</code>) and live updates to <code>MEMORY.md</code>, <code>AGENTS.md</code>, and <code>SOUL.md</code>.</li>
          <li><strong>Multi-Channel Bots &amp; MCP</strong>: Remote control via Feishu, QQ Official v2, WeChat ClawBot iLink, and QQ OneBot 11, plus live MCP JSON-RPC probing (<code>connect_mcp</code>) and skill installation (<code>install_skill</code>).</li>
        </ul>

        <h2>5. Complete 59-Tool Kernel Inventory / 59 个内核工具清单</h2>
        <table>
          <thead>
            <tr><th>Category</th><th>Count</th><th>Tool Names</th></tr>
          </thead>
          <tbody>
            <tr><td>Files &amp; Search</td><td>13</td><td><code>list_files</code>, <code>read_file</code>, <code>write_file</code>, <code>edit</code>, <code>apply_patch</code>, <code>find_files</code>, <code>grep_files</code>, <code>mkdir</code>, <code>delete_path</code>, <code>move_path</code>, <code>copy_path</code>, <code>preview_file_ops</code>, <code>apply_file_ops</code></td></tr>
            <tr><td>Code Index &amp; Batch Review</td><td>2</td><td><code>repo_map</code>, <code>batch_review_folder</code></td></tr>
            <tr><td>Shell, Device &amp; Phone Control</td><td>3</td><td><code>run_shell_command</code>, <code>check_device_state</code>, <code>phone_ui</code></td></tr>
            <tr><td>Data &amp; Tables</td><td>7</td><td><code>describe</code>, <code>aggregate</code>, <code>group_by</code>, <code>pivot</code>, <code>join_tables</code>, <code>analyze_table</code>, <code>write_table</code></td></tr>
            <tr><td>Documents &amp; Reports</td><td>6</td><td><code>read_document</code>, <code>write_document</code>, <code>write_pptx</code>, <code>write_data_report</code>, <code>write_research_report</code>, <code>export_session_markdown</code></td></tr>
            <tr><td>Vision &amp; Pet</td><td>3</td><td><code>view_image</code>, <code>render_html_to_image</code>, <code>create_pet_sprite</code></td></tr>
            <tr><td>Interaction, Memory &amp; Extension</td><td>7</td><td><code>ask_user</code>, <code>notify_user</code>, <code>save_memory</code>, <code>propose_global_memory</code>, <code>write_global_doc</code>, <code>install_skill</code>, <code>connect_mcp</code></td></tr>
            <tr><td>Web</td><td>2</td><td><code>web_search</code>, <code>web_fetch</code></td></tr>
            <tr><td>Git</td><td>11</td><td><code>git_status</code>, <code>git_log</code>, <code>git_diff</code>, <code>git_branches</code>, <code>git_show_commit</code>, <code>git_stage</code>, <code>git_unstage</code>, <code>git_commit</code>, <code>git_checkout</code>, <code>git_push</code>, <code>git_init</code></td></tr>
            <tr><td>APK Tools (Hidden by Default)</td><td>5</td><td><code>build_apk</code>, <code>apk_decompile</code>, <code>apk_recompile</code>, <code>apk_sign</code>, <code>install_apk</code></td></tr>
          </tbody>
        </table>
    `,
  },
  {
    slug: 'docs',
    title: 'Heracles Documentation & Quick Start',
    zhTitle: 'Heracles 快速开始、源码构建与官方文档索引',
    eyebrow: 'Documentation Hub / 文档中心',
    description:
      'Installation guide, APK SHA-256 verification, BYOK setup, Sandbox 2.0 activation, source build commands, and links to Heracles official Markdown specifications.',
    summaryEn:
      'Install Heracles v1.3.0 on Android 12+ (ARM64), verify the APK checksum, configure your own LLM API key (BYOK), activate Sandbox 2.0, or build and test the Dart kernel and Flutter app from source.',
    summaryZh:
      '本页提供 Heracles v1.3.0 的安装与校验步骤、BYOK 模型与沙箱 2.0 配置流程、从源码构建与单测命令，以及全部官方规范与 Markdown 知识库索引。',
    schemaGraph: [
      {
        '@type': 'TechArticle',
        '@id': `${SITE.baseUrl}/docs/#article`,
        headline: 'Heracles Documentation — Installation, Configuration & Building from Source',
        description:
          'Official quick start, build instructions, and documentation directory for Heracles Android AI Agent v1.3.0.',
        url: `${SITE.baseUrl}/docs/`,
        datePublished: SITE.releaseDate,
        dateModified: SITE.releaseDate,
        inLanguage: ['en', 'zh-CN'],
        author: { '@id': `${SITE.baseUrl}/#author` },
        publisher: { '@id': `${SITE.baseUrl}/#author` },
        about: { '@id': `${SITE.baseUrl}/#software` },
      },
    ],
    bodyHtml: `
        <h2>1. Install Signed Release APK / 安装正式版 APK</h2>
        <ul>
          <li><strong>GitHub Releases</strong>: <a href="${SITE.githubUrl}/releases/download/${SITE.version}/Heracles-${SITE.version}-arm64.apk">Heracles-${SITE.version}-arm64.apk</a> (${SITE.apkSize})</li>
          <li><strong>Gitee Mirror (China)</strong>: <a href="${SITE.giteeUrl}/releases/download/${SITE.version}/Heracles-${SITE.version}-arm64.apk">Heracles-${SITE.version}-arm64.apk</a></li>
          <li><strong>SHA-256 Checksum</strong>: <code>${SITE.apkSha256}</code></li>
          <li><strong>Signing Notice</strong>: Official release signing (<code>CN=Heracles</code>) began in v1.0.9. Uninstall earlier debug-signed builds before installing.</li>
        </ul>

        <h2>2. First-Run Setup (4 Steps) / 首次配置</h2>
        <ol>
          <li><strong>Configure Cloud Model (BYOK)</strong>: Open <code>Settings → Models → Add</code>, choose OpenAI-compatible (e.g. DeepSeek, Qwen), Anthropic, or Responses, and enter your API key (stored in Android Keystore).</li>
          <li><strong>Authorize a Workspace</strong>: Use the built-in private workspace or grant a folder on <code>/sdcard</code> via Android Storage Access Framework (SAF).</li>
          <li><strong>Activate Sandbox 2.0 (Optional)</strong>: Enable Developer Mode in General Settings, then activate Sandbox 2.0 under <code>Settings → Agent</code> to unpack Alpine Linux (~9 MB offline) and fetch the embedded Termux bootstrap.</li>
          <li><strong>Enable Phone Control (Optional)</strong>: Under <code>Settings → Agent → Phone Control</code>, configure Accessibility Service, Overlay, Wireless ADB, or Shizuku if you want UI automation or host shell routing.</li>
        </ol>

        <h2>3. Building &amp; Testing from Source / 从源码构建与测试</h2>
        <p><strong>Prerequisites</strong>: Flutter 3.47+ (Dart SDK <code>^3.12.2</code>), JDK 17, Android SDK (<code>compileSdk 37</code>, <code>minSdk 31</code>), and <code>adb</code>.</p>
        <pre><code># 1. Pure Dart backend kernel (no Flutter or Android SDK needed)
cd backend
dart analyze
dart test                      # 1,030 passing (verified 2026-12-22 on v1.3.0)

# 2. Flutter app static analysis &amp; typography guard
cd ../app
flutter pub get
flutter analyze                # Expected: No issues found!
flutter test test/typography_no_small_text_test.dart

# 3. Build arm64-v8a release APK
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk</code></pre>

        <h2>4. Official Specifications &amp; Markdown Mirrors / 官方规范与 Markdown 资源</h2>
        <table>
          <thead>
            <tr><th>Document</th><th>Purpose</th><th>Link</th></tr>
          </thead>
          <tbody>
            <tr><td><strong>Interface Contract</strong></td><td>Authoritative frontend-backend API, events, AskGate, capabilities, and approval sequence</td><td><a href="${SITE.githubUrl}/blob/master/docs/INTERFACE.md">docs/INTERFACE.md</a></td></tr>
            <tr><td><strong>Design System</strong></td><td>Two-tier typography, monochrome UI specification, and components</td><td><a href="${SITE.githubUrl}/blob/master/docs/DESIGN.md">docs/DESIGN.md</a></td></tr>
            <tr><td><strong>Contributing Guide</strong></td><td>Dart, Flutter, and Kotlin style and PR requirements</td><td><a href="${SITE.githubUrl}/blob/master/docs/CONTRIBUTING.md">docs/CONTRIBUTING.md</a></td></tr>
            <tr><td><strong>LLM Summary &amp; Full Index</strong></td><td>Machine-readable plain-text summaries for AI tools and developers</td><td><a href="../llms.txt">llms.txt</a> · <a href="../llms-full.txt">llms-full.txt</a></td></tr>
            <tr><td><strong>Markdown Knowledge Files</strong></td><td>Standalone Markdown exports synchronized with this site</td><td><a href="./overview.md">overview.md</a> · <a href="./architecture.md">architecture.md</a> · <a href="./features.md">features.md</a> · <a href="./faq.md">faq.md</a></td></tr>
          </tbody>
        </table>
    `,
  },
  {
    slug: 'compatibility',
    title: 'Heracles Compatibility & Verification Matrix',
    zhTitle: 'Heracles 兼容性要求、权限清单与已知限制',
    eyebrow: 'Compatibility & Limits / 兼容性与实测边界',
    description:
      'Verified Android version, CPU architecture, root requirements, Android permissions, test evidence, and known technical limitations of Heracles v1.3.0.',
    summaryEn:
      'Heracles v1.3.0 requires Android 12 (API 31) or higher and an ARM64 (arm64-v8a) processor. Root is not required. All compatibility specifications below are verified directly against build.gradle.kts, AndroidManifest.xml, and release gate checks.',
    summaryZh:
      'Heracles v1.3.0 要求 Android 12（API 31）及以上与 ARM64（arm64-v8a）架构，全程免 Root。下表所有要求与限制均以 build.gradle.kts、AndroidManifest.xml 与实测门禁为依据。',
    schemaGraph: [
      {
        '@type': 'TechArticle',
        '@id': `${SITE.baseUrl}/compatibility/#article`,
        headline: 'Heracles Android Compatibility, Requirements & Known Limits',
        description:
          'Hardware, Android OS, CPU ABI, permission requirements, verification evidence, and known limits for Heracles v1.3.0.',
        url: `${SITE.baseUrl}/compatibility/`,
        datePublished: SITE.releaseDate,
        dateModified: SITE.releaseDate,
        inLanguage: ['en', 'zh-CN'],
        author: { '@id': `${SITE.baseUrl}/#author` },
        publisher: { '@id': `${SITE.baseUrl}/#author` },
        about: { '@id': `${SITE.baseUrl}/#software` },
      },
    ],
    bodyHtml: `
        <h2>1. System &amp; Hardware Requirements / 系统与硬件要求</h2>
        <table>
          <thead>
            <tr><th>Requirement</th><th>Specification (Verified in Code)</th><th>Source</th></tr>
          </thead>
          <tbody>
            <tr><td><strong>Minimum Android OS</strong></td><td>Android 12 (<code>minSdk = 31</code>)</td><td><code>app/android/app/build.gradle.kts</code></td></tr>
            <tr><td><strong>Compile SDK</strong></td><td>Android API 37 (<code>compileSdk = 37</code>)</td><td><code>app/android/app/build.gradle.kts</code></td></tr>
            <tr><td><strong>CPU Architecture (ABI)</strong></td><td>ARM64 only (<code>abiFilters += listOf("arm64-v8a")</code>) — 32-bit ARM and x86/x86_64 APKs are not shipped</td><td><code>app/android/app/build.gradle.kts</code></td></tr>
            <tr><td><strong>Root Access</strong></td><td>Not required (user-space PRoot + SAF + optional Shizuku / Wireless ADB)</td><td><code>SandboxBridge.kt</code>, <code>DeviceFs.kt</code></td></tr>
            <tr><td><strong>Form Factors</strong></td><td>Phones (&lt;600dp drawer layout) and Tablets / Foldables (3-pane adaptive workbench)</td><td><code>app/lib/screens/</code></td></tr>
            <tr><td><strong>Network</strong></td><td>Required for BYOK cloud LLMs and first-time embedded Termux bootstrap; bundled Alpine (~9 MB) and 14M ASR work offline</td><td><code>AndroidManifest.xml</code>, <code>EmbeddedTermuxRuntime.kt</code></td></tr>
          </tbody>
        </table>

        <h2>2. Android Permission Matrix / 权限分级说明</h2>
        <table>
          <thead>
            <tr><th>Permission</th><th>Required?</th><th>Purpose</th></tr>
          </thead>
          <tbody>
            <tr><td><code>INTERNET</code></td><td>Core</td><td>Direct BYOK cloud LLM requests, web tools, update checks, and Termux bootstrap download.</td></tr>
            <tr><td><code>FOREGROUND_SERVICE</code> / <code>FOREGROUND_SERVICE_DATA_SYNC</code> / <code>POST_NOTIFICATIONS</code></td><td>Recommended</td><td>Keeps long-running agent and build tasks alive in background and delivers approval notifications.</td></tr>
            <tr><td>SAF Folder Grant</td><td>Optional (Per-Workspace)</td><td>Grants scoped read/write access to user-selected project directories without broad storage permissions.</td></tr>
            <tr><td><code>BIND_ACCESSIBILITY_SERVICE</code></td><td>Optional</td><td>Required only if you enable <code>phone_ui</code> screen reading and gesture automation.</td></tr>
            <tr><td><code>moe.shizuku.manager.permission.API_V23</code> / Wireless ADB</td><td>Optional</td><td>Required only for host Android shell commands outside Sandbox 2.0.</td></tr>
            <tr><td><code>RECORD_AUDIO</code> / <code>CAMERA</code> / <code>READ_MEDIA_*</code> / <code>CALENDAR</code></td><td>Optional (On-Demand)</td><td>Used only when invoking offline voice input, camera/image vision, or calendar actions.</td></tr>
            <tr><td><code>SYSTEM_ALERT_WINDOW</code> / <code>REQUEST_INSTALL_PACKAGES</code></td><td>Optional</td><td>Used for floating Dynamic Island / pet overlay and in-app APK updates.</td></tr>
          </tbody>
        </table>

        <h2>3. Verification Evidence &amp; Known Limitations / 实测记录与技术限制</h2>
        <div class="callout">
          <strong>Release Gate Evidence (2026-12-23, Heracles v1.3.0+63):</strong>
          Automated desktop checks: <code>backend/</code> <code>dart analyze</code> clean, <code>dart test</code> <strong>1,030 passing</strong>; <code>app/</code> <code>flutter analyze</code> clean; <code>flutter build apk --release --target-platform android-arm64</code> produced 54,202,933 bytes (54.3 MiB). On-device functional checks were executed on a USB-connected ARM64 Android test device (1080×2400 @420dpi, ~411dp logical width) covering approval gates, live cancellation, 3-tier context compaction, read-before-edit, and permission flows.
        </div>
        <ul>
          <li><strong>OpenAI Responses Cache Audit</strong>: OpenAI-compatible and Anthropic Messages tracks (including Claude 4.6+/5.x Adaptive Thinking multi-turn thought + signature roundtrip) are live-key verified; native OpenAI Responses prompt-cache audit remains pending a native key.</li>
          <li><strong>Embedded Termux First Activation</strong>: Alpine Linux unpacks completely offline, while embedded Termux requires network access to GitHub <code>termux/termux-packages</code> on first activation.</li>
          <li><strong>No 32-Bit or x86 Emulators</strong>: Release builds target <code>arm64-v8a</code> exclusively.</li>
          <li><strong>English UI Coverage</strong>: Live Chinese/English switching is supported, with a small number of long secondary descriptions still being translated.</li>
          <li><strong>APK Wrapper Tools Hidden by Default</strong>: <code>build_apk</code> and <code>apk_*</code> wrappers are hidden by default; manual shell build/signing is available inside Sandbox T2.</li>
        </ul>
    `,
  },
  {
    slug: 'security',
    title: 'Heracles Security Model & Permission Boundaries',
    zhTitle: 'Heracles 安全模型、密钥管理与权限边界',
    eyebrow: 'Security & Trust / 安全架构与边界',
    description:
      'Transparent documentation of Heracles security architecture: Android Keystore API key isolation, network_security_config, three-state fail-closed approvals, ADB/Accessibility boundaries, and PRoot sandbox limits.',
    summaryEn:
      'Heracles enforces fail-closed tool approvals, stores API keys exclusively in Android Keystore, blocks public cleartext HTTP, and documents both its real protections and the exact limitations of user-space PRoot isolation.',
    summaryZh:
      'Heracles 采用默认拒绝（fail-closed）审批门禁、Android Keystore 密钥隔离、公网禁明文 HTTP 与全链路脱敏机制，并如实披露用户态 PRoot 沙箱的隔离边界，不夸大未实现的安全承诺。',
    schemaGraph: [
      {
        '@type': 'TechArticle',
        '@id': `${SITE.baseUrl}/security/#article`,
        headline: 'Heracles Security Model — Keystore, Fail-Closed Approvals & Sandbox Boundaries',
        description:
          'Security model of Heracles Android AI Agent covering BYOK API key management, network security, SAF local file access, Accessibility/ADB boundaries, and PRoot limitations.',
        url: `${SITE.baseUrl}/security/`,
        datePublished: SITE.releaseDate,
        dateModified: SITE.releaseDate,
        inLanguage: ['en', 'zh-CN'],
        author: { '@id': `${SITE.baseUrl}/#author` },
        publisher: { '@id': `${SITE.baseUrl}/#author` },
        about: { '@id': `${SITE.baseUrl}/#software` },
      },
    ],
    bodyHtml: `
        <h2>1. API Key &amp; Credential Management / API Key 与凭据隔离</h2>
        <ul>
          <li><strong>Android Keystore Only</strong>: LLM API keys and bot channel tokens are stored exclusively via Android Keystore (<code>flutter_secure_storage</code>) and are never written to plain-text workspace files or session logs.</li>
          <li><strong>Headers-Only Transmission</strong>: API keys are attached only to outbound LLM HTTP request headers. Exception traces, error messages, and debug logs strip credentials and redact sensitive URLs.</li>
          <li><strong>Direct BYOK Transport</strong>: Requests go directly from your Android device to your configured model provider — there is no Heracles cloud relay server.</li>
          <li><strong>Secret-Detection Gate on Memory</strong>: Self-updating global docs (<code>MEMORY.md</code>, <code>AGENTS.md</code>, <code>SOUL.md</code>) pass through a secret-pattern gate that rejects credential writes.</li>
        </ul>

        <h2>2. Network Security Policy / 网络传输策略</h2>
        <p>Verified in <code>app/android/app/src/main/res/xml/network_security_config.xml</code>:</p>
        <ul>
          <li><strong>Public Internet</strong>: <code>cleartextTrafficPermitted="false"</code> globally — plain HTTP is blocked on public endpoints to prevent API key leakage.</li>
          <li><strong>Local / LAN / Tailscale Self-Hosting</strong>: Cleartext HTTP is permitted <em>only</em> for <code>127.0.0.1</code>, <code>localhost</code>, <code>10.0.2.2</code>, <code>*.local</code>, <code>*.lan</code>, <code>*.home.arpa</code>, and <code>*.ts.net</code>. Both system and user-installed CA certificates are trusted to support self-hosted Ollama, vLLM, or NAS instances.</li>
          <li><strong>Web Fetch SSRF Guard</strong>: <code>web_fetch</code> includes SSRF protection and wraps fetched external content as untrusted data.</li>
        </ul>

        <h2>3. Tool Allowlist &amp; Fail-Closed Authorization / 审批门禁与授权机制</h2>
        <ul>
          <li><strong>No Prompt-Only Guardrails</strong>: Anti-hallucination and safety controls are enforced in Dart code, not prompts alone. Every tool call is validated against a strict tool allowlist and a three-state parameter gate: <code>Allow</code>, <code>NeedsApproval</code>, or <code>Deny</code>.</li>
          <li><strong>Fail-Closed Execution</strong>: Malformed arguments, missing capabilities, unapproved actions, or AskGate timeouts (300 seconds) fail explicitly and never execute or guess parameters.</li>
          <li><strong>Three User Approval Tiers</strong>: Users choose between <em>Manual</em>, <em>Workspace Edits</em>, and <em>Full Access</em>; individual approval modals offer <em>Deny</em>, <em>Allow Once</em>, <em>Always Allow</em>, or <em>Stop</em>.</li>
          <li><strong>Local Reversible Privacy Redaction</strong>: Optional client-side redaction masks sensitive strings before requests leave the device and restores them locally.</li>
        </ul>

        <h2>4. Local Files, Accessibility &amp; ADB Boundaries / 文件、无障碍与 ADB 边界</h2>
        <ul>
          <li><strong>Scoped File Access (SAF)</strong>: External project folders are accessed only after explicit Android Storage Access Framework grants. Batch file operations run read-only preflight checks and roll back in reverse order on failure.</li>
          <li><strong>Accessibility &amp; ADB Opt-In</strong>: Neither <code>HeraclesAccessibilityService</code> nor Shizuku/Wireless ADB is active by default. Each requires explicit OS-level user enablement. Heracles does not kill or force-stop other user apps or tamper with system permissions.</li>
          <li><strong>Per-Session Cost Alert</strong>: Configurable per-session spend alert (default ¥5) helps prevent runaway cloud API bills.</li>
        </ul>

        <h2>5. Explicit Security Limitations / 明确的安全边界（不夸大）</h2>
        <div class="callout">
          <strong>Important Boundary — Sandbox 2.0 Is Not a Kernel Security Sandbox:</strong>
          Sandbox 2.0 runs via user-space PRoot (<code>ptrace</code>-based path translation). It provides <strong>environment isolation, package management, and filesystem snapshot rollback</strong>, but it does <em>not</em> provide Linux kernel namespaces, cgroups, or seccomp confinement against intentionally malicious binaries. Treat shell commands you approve with the same caution as running code inside your app's user space.
        </div>
    `,
  },
  {
    slug: 'faq',
    title: 'Heracles Frequently Asked Questions',
    zhTitle: 'Heracles 常见问题解答 (FAQ)',
    eyebrow: 'Verified Answers / 常见问题',
    description:
      'Concise, verifiable answers to common questions about Heracles: pricing, GPL-3.0 license, BYOK API keys, root requirements, Android automation, Sandbox 2.0, and privacy.',
    summaryEn:
      'Direct, verifiable answers to the most common technical and usage questions about Heracles Android AI Agent (v1.3.0).',
    summaryZh:
      '针对 Heracles（v1.3.0）最常见的使用、架构、兼容性与隐私问题，给出明确、可验证的简明回答。',
    schemaGraph: [
      {
        '@type': 'FAQPage',
        '@id': `${SITE.baseUrl}/faq/#faq`,
        url: `${SITE.baseUrl}/faq/`,
        inLanguage: ['en', 'zh-CN'],
        mainEntity: [
          {
            '@type': 'Question',
            name: 'What is Heracles?',
            acceptedAnswer: {
              '@type': 'Answer',
              text: 'Heracles is an open-source (GPL-3.0) Android AI Agent and mobile development environment for Android 12+ (ARM64, no root required). It combines a pure Dart agent kernel (98 tools incl. 59 kernel tools, 1,030 unit tests), 51 Kotlin native bridge files, Sandbox 2.0 (PRoot + Alpine + embedded Termux), and BYOK cloud LLM integration.',
            },
          },
          {
            '@type': 'Question',
            name: 'Is Heracles free and open source? Do I need my own API key?',
            acceptedAnswer: {
              '@type': 'Answer',
              text: 'Yes. Heracles is 100% free and licensed under GNU GPL-3.0 with no subscription fees or relay markup. It uses a BYOK (Bring Your Own Key) model: you connect directly to DeepSeek, Qwen, Anthropic, OpenAI-compatible APIs, or your own LAN/Tailscale LLM endpoint using your own API key.',
            },
          },
          {
            '@type': 'Question',
            name: 'Does Heracles require root access on Android?',
            acceptedAnswer: {
              '@type': 'Answer',
              text: 'No. Heracles runs completely rootless on Android 12+ (API 31, ARM64). Code workspaces use Android SAF grants, Linux toolchains run in user-space PRoot (Sandbox 2.0: Alpine + embedded Termux), and optional host shell commands use Shizuku or Wireless ADB.',
            },
          },
          {
            '@type': 'Question',
            name: 'Does Heracles run chat LLMs locally on the phone?',
            acceptedAnswer: {
              '@type': 'Answer',
              text: 'No. Chat and coding LLMs run via cloud or self-hosted HTTP/HTTPS endpoints (BYOK). Only the bundled 14M Chinese streaming speech-recognition model (Apache-2.0) runs locally offline on the device.',
            },
          },
          {
            '@type': 'Question',
            name: 'How does Heracles automate Android apps and device actions?',
            acceptedAnswer: {
              '@type': 'Answer',
              text: 'Heracles provides an opt-in Accessibility Service (HeraclesAccessibilityService) for the phone_ui tool to inspect window hierarchies and perform gestures, plus Shizuku and Wireless ADB bridges for Android shell commands. All sensitive calls pass through a fail-closed approval gate.',
            },
          },
          {
            '@type': 'Question',
            name: 'How are my API keys and local files protected?',
            acceptedAnswer: {
              '@type': 'Answer',
              text: 'API keys are stored only in Android Keystore, transmitted only in request headers over HTTPS (public cleartext HTTP is disabled), and redacted from logs. External files require explicit SAF folder grants, and every tool call passes through an allowlist and three-state parameter gate (Allow / NeedsApproval / Deny).',
            },
          },
          {
            '@type': 'Question',
            name: 'Where can I download Heracles safely?',
            acceptedAnswer: {
              '@type': 'Answer',
              text: 'Download the signed ARM64 release APK (v1.3.0) from GitHub Releases (https://github.com/theohowie/Heracles/releases) or the Gitee mirror (https://gitee.com/theohowie/heracles/releases) and verify its SHA-256 checksum.',
            },
          },
        ],
      },
    ],
    bodyHtml: `
        <div class="faq-item">
          <h3>Q1. What is Heracles? / Heracles 是什么？</h3>
          <p>Heracles is an open-source (GPL-3.0) Android AI Agent and mobile development environment for Android 12+ (ARM64, no root required). It brings AI coding, Sandbox 2.0 (PRoot Alpine + embedded Termux), deterministic data/document workflows, and opt-in Android UI/ADB automation directly to Android phones and tablets.</p>
          <p>Heracles 是一款开源免费（GPL-3.0）、免 Root 的 Android AI 智能体与移动开发环境，将 AI 编程、沙箱 2.0（Alpine + 内嵌 Termux）、确定性表格/文档生成与可控的手机自动化直接带到 Android 12+ 设备上。</p>
        </div>

        <div class="faq-item">
          <h3>Q2. Is Heracles free? Do I need my own API key? / 免费吗？需要自带 API Key 吗？</h3>
          <p>Yes. The app is completely free and open source under GNU GPL-3.0, with zero subscription fees or proxy markups. You supply your own API key (BYOK) for DeepSeek, Qwen, Anthropic, any OpenAI-compatible provider, or a self-hosted LAN/Tailscale endpoint.</p>
        </div>

        <div class="faq-item">
          <h3>Q3. Does Heracles require root access? / 需要 Root 吗？</h3>
          <p>No. Heracles is designed to run completely rootless on Android 12 (API 31)+ ARM64 devices using SAF folder grants, user-space PRoot containers (Alpine + embedded Termux), and optional Shizuku or Wireless ADB.</p>
        </div>

        <div class="faq-item">
          <h3>Q4. Does Heracles run chat LLMs offline on the phone? / 聊天大模型是在手机本地跑吗？</h3>
          <p>No. Chat and coding LLMs always run on your configured cloud or self-hosted endpoint (BYOK). The only model bundled to run locally offline is a 14M streaming speech-recognition (ASR) model (Apache-2.0).</p>
        </div>

        <div class="faq-item">
          <h3>Q5. How does Android automation work in Heracles? / Android 自动化是如何实现的？</h3>
          <p>When explicitly enabled under <code>Settings → Agent → Phone Control</code>, <code>HeraclesAccessibilityService</code> exposes view trees and gesture execution to the <code>phone_ui</code> tool, while <code>ShizukuManager</code> and <code>WirelessAdbBridge</code> handle host shell routing. Every action is gated by the allowlist and fail-closed approval flow.</p>
        </div>

        <div class="faq-item">
          <h3>Q6. Does Heracles support multi-agent workflows, MCP, or chat bots? / 支持多智能体、MCP 和机器人联动吗？</h3>
          <p>Yes. Multi-agent team mode dispatches <code>researcher</code>, <code>coder</code>, and <code>reviewer</code> teammates with <code>depends_on</code> waves and <code>team_handoff</code>. Heracles also supports live MCP JSON-RPC probing (<code>connect_mcp</code>) and four remote bot channels: Feishu, QQ Official v2, WeChat ClawBot iLink, and QQ OneBot 11.</p>
        </div>

        <div class="faq-item">
          <h3>Q7. Where can I download Heracles and verify the APK? / 在哪里下载并校验安装包？</h3>
          <p>Download <code>Heracles-v1.3.0-arm64.apk</code> (54.3 MiB) from <a href="${SITE.githubUrl}/releases/tag/${SITE.version}">GitHub Releases</a> or <a href="${SITE.giteeUrl}/releases/tag/${SITE.version}">Gitee Releases</a> and verify SHA-256: <code>${SITE.apkSha256}</code>.</p>
        </div>
    `,
  },
  {
    slug: 'changelog',
    title: 'Heracles Changelog & Release History',
    zhTitle: 'Heracles 版本更新记录',
    eyebrow: 'Release History / 版本演进',
    description:
      'Verified release history of Heracles Android AI Agent from v0.5.0 through v1.3.0+63, based on Git tags and repository commits.',
    summaryEn:
      'Verified version history of Heracles drawn directly from repository Git release tags on master.',
    summaryZh:
      '基于仓库真实 Git 标签与发布提交整理的 Heracles 版本演进记录。',
    schemaGraph: [
      {
        '@type': 'TechArticle',
        '@id': `${SITE.baseUrl}/changelog/#article`,
        headline: 'Heracles Changelog — Verified Release History',
        description:
          'Release notes and milestones for Heracles Android AI Agent up to v1.3.0+63 (2026-12-23).',
        url: `${SITE.baseUrl}/changelog/`,
        datePublished: SITE.releaseDate,
        dateModified: SITE.releaseDate,
        inLanguage: ['en', 'zh-CN'],
        author: { '@id': `${SITE.baseUrl}/#author` },
        publisher: { '@id': `${SITE.baseUrl}/#author` },
        about: { '@id': `${SITE.baseUrl}/#software` },
      },
    ],
    bodyHtml: `
        <h2>v1.3.0 (1.3.0+63) — 2026-12-23</h2>
        <ul>
          <li>Added <strong>Minimal Mode</strong> theme (single-line floating input expanding on focus + clean top bar).</li>
          <li>Upgraded to <strong>Sandbox 2.0 with embedded Termux</strong> (Alpine + built-in Termux <code>pkg</code>/<code>apt</code> via PRoot, no external Termux app required).</li>
          <li>Added <strong>inline interactive terminal</strong> with Sandbox / Termux / Host switching and persistent color themes.</li>
          <li>Optimized long-thinking and high-speed streaming rendering (adaptive 50–100ms batch throttling, <code>StringBuffer</code> accumulation, <code>RepaintBoundary</code> isolation) and per-round tool grouping in minimal view.</li>
          <li>Added real-time self-updating global docs (<code>MEMORY.md</code>, <code>AGENTS.md</code>, <code>SOUL.md</code>), grouped Settings overhaul, standalone Phone Control and Backup &amp; Export pages, and customizable per-session budget alert (default ¥5).</li>
          <li>Release gate verified: <strong>1,030</strong> pure Dart kernel unit tests passing, <code>flutter analyze</code> clean, ARM64 APK 54.3 MiB (SHA-256: <code>${SITE.apkSha256}</code>).</li>
        </ul>

        <h2>v1.1.2 (1.1.2+57) — 2026-12-22</h2>
        <ul>
          <li>Mapped <code>reasoningEffort</code> to native Anthropic <code>thinking</code> configuration.</li>
          <li>Added native LaTeX math rendering, syntax-highlighted inline code editor, local reversible privacy redactor, config backup/export, LAN/Tailscale self-signed certificate support, and per-session cost/budget controls.</li>
        </ul>

        <h2>v1.1.1 — 2026-12-12</h2>
        <ul>
          <li>Introduced tablet and foldable 3-pane adaptive workbench, split Settings, and edge-swipe sidebar navigation.</li>
        </ul>

        <h2>v1.1.0 (1.1.0+55) — 2026-12-12</h2>
        <ul>
          <li>Formal v1.1.0 release consolidating multi-agent team collaboration (Lead + <code>researcher</code>/<code>coder</code>/<code>reviewer</code> with <code>depends_on</code> waves and <code>team_handoff</code>) and multi-model Group Chat Arena.</li>
        </ul>

        <h2>v1.0.9 – v1.0.14 — 2026-12-08 to 2026-12-10</h2>
        <ul>
          <li>Started official release signing (<code>CN=Heracles</code>) and 16 KB page-size alignment (v1.0.9).</li>
          <li>Added in-app website link and Gitee auto-update dialog (v1.0.10), plus customizable 6-action pixel desktop pet (v1.0.14).</li>
        </ul>

        <h2>v0.2.0 – v0.5.1 — 2026-10-26 to 2026-11-10</h2>
        <ul>
          <li>Completed pure Dart kernel refactor, strict append-only sessions, fail-closed approval gates, PRoot Alpine sandbox, and multi-channel bot integration foundations.</li>
        </ul>
    `,
  },
];

function writeMarkdownDocs() {
  const docsDir = path.join(SITE_ROOT, 'docs');
  fs.mkdirSync(docsDir, { recursive: true });

  const header = `> Updated: ${SITE.updatedDate} | Version: ${SITE.version} (${SITE.versionNumber}+${SITE.versionCode}) | License: GPL-3.0\n> Canonical Website: ${SITE.baseUrl}/ | GitHub: ${SITE.githubUrl}\n`;

  const overviewMd = `# Heracles — Overview

${header}
## Canonical Definition

${SITE.canonicalDefEn}

${SITE.canonicalDefZh}

## Key Verified Facts

- **Product Name**: Heracles
- **Maintainer**: ${SITE.authorName} (${SITE.authorUrl})
- **Package ID**: \`${SITE.packageId}\`
- **License**: ${SITE.licenseName}
- **Current Stable Release**: ${SITE.version} (\`${SITE.versionNumber}+${SITE.versionCode}\`, ${SITE.releaseDate}, ${SITE.apkSize})
- **APK SHA-256**: \`${SITE.apkSha256}\`
- **Platform**: Android 12+ (\`minSdk 31\`, \`compileSdk 37\`), ARM64 (\`arm64-v8a\`), non-root
- **Kernel & Tests**: Pure Dart kernel (\`backend/\`, zero Flutter imports), 98 tools in total (59 kernel tools), 1,030 unit tests passing
- **Native Android Bridge**: 51 Kotlin files (\`app/android/\`)
- **Model Connection**: BYOK (DeepSeek, Qwen, OpenAI-compatible, Anthropic, Responses, or user-hosted LAN/Tailscale endpoints)

## Knowledge Base Links

- HTML Overview: ${SITE.baseUrl}/about/
- Architecture: ${SITE.baseUrl}/architecture/
- Features: ${SITE.baseUrl}/features/
- Docs & Quick Start: ${SITE.baseUrl}/docs/
- Compatibility: ${SITE.baseUrl}/compatibility/
- Security Model: ${SITE.baseUrl}/security/
- FAQ: ${SITE.baseUrl}/faq/
- Changelog: ${SITE.baseUrl}/changelog/
`;

  const architectureMd = `# Heracles — Architecture

${header}
## Four-Layer Design

1. **Flutter Adaptive UI (\`app/lib/screens\`: 19, \`widgets\`: 56)**: Mobile drawer layout (<600dp) and tablet 3-pane adaptive workbench, 5 themes (B&W, Minimal Mode, Mist, Aurora, Vitality), inline interactive terminal, and syntax-highlighted code editor.
2. **Host Services (\`app/lib/services\`: 47)**: \`AgentBridge\`, \`LocalAgent\`, \`SessionStore\` (append-only \`.jsonl\`), \`SandboxService\`, \`AgentDocsService\`, \`VoiceStream\`, \`BotService\`, \`ConfigBackupService\`.
3. **Pure Dart Kernel (\`backend/\` + vendored MIT \`core/\`)**: \`HeraclesAgent\`, 59 kernel tools, tool allowlist + 3-state parameter gate (\`Allow\` / \`NeedsApproval\` / \`Deny\`), 3-tier context compaction (\`micro\` / \`auto\` / \`full\`), \`RepoMap\`, and multi-agent team orchestration. Zero \`package:flutter/*\` imports; 1,030 \`dart test\` passing.
4. **Native Android Bridge (\`app/android/.../kotlin\`: 40 \`.kt\` files)**:
   - Files & Workspaces: \`DeviceFs.kt\`, \`WorkspaceRegistry.kt\`, \`FolderPickerBridge.kt\` (SAF grants + app-private workspace mounted at \`/opt/ws-real\`)
   - Local Dev Sandbox 2.0: \`SandboxBridge.kt\`, \`EmbeddedTermuxRuntime.kt\` (PRoot Alpine Linux ~9 MB offline + embedded Termux bootstrap at \`/data/data/com.termux/files/usr\`)
   - Accessibility: \`HeraclesAccessibilityService.kt\` (\`flagRetrieveInteractiveWindows|flagReportViewIds\`, \`canPerformGestures="true"\`)
   - Device Shell: \`ShizukuManager.kt\`, \`WirelessAdbBridge.kt\`, \`WirelessPairingService.kt\`, \`DeviceShell.kt\`
   - Background & Thermal: \`AgentBackgroundEngine.kt\`, \`AgentChatService.kt\`, \`AgentBuildService.kt\`, \`DeviceHealth.kt\` (auto-pauses at >=44.0 C)

## Platform Channels

- \`heracles/command\`: workspace registry, permission guidance, notification return
- \`heracles/device\`: \`fs.*\`, \`exec.run\`, \`health.read\`, \`memory.*\`, \`picker.*\`, \`buildNotify.*\`
- \`heracles/sandbox\` & \`heracles/sandbox/output\`: PRoot Alpine & embedded Termux execution
- \`heracles/voice\`: EventChannel for bundled 14M offline streaming ASR
- Agent event stream runs in-process via \`AgentBridge.events\`

## HTML Reference

- ${SITE.baseUrl}/architecture/
- ${SITE.githubUrl}/blob/master/docs/INTERFACE.md
`;

  const featuresMd = `# Heracles — Verified Features

${header}
## Core Capabilities (v1.3.0)

- **AI Coding & Repo-Map**: Structural code indexing (\`repo_map\`), read-before-edit diffs (\`edit\`, \`apply_patch\`), grep/find, and 11 built-in Git tools.
- **Sandbox 2.0 (PRoot + Alpine + Embedded Termux)**: Rootless Linux container with \`apk\` and embedded Termux \`pkg\`/\`apt\`/\`bash\`, snapshots/rollback, localhost preview, and inline interactive terminal.
- **Android Automation**: Opt-in Accessibility Service (\`phone_ui\`), Shizuku, and Wireless ADB shell routing under fail-closed approvals.
- **Multi-Model BYOK**: OpenAI-compatible (DeepSeek, Qwen, custom), Anthropic (native \`thinking\` effort mapping), Responses API, and LAN/Tailscale self-hosted endpoints.
- **Multi-Agent Team Collaboration**: Lead agent dispatches \`researcher\`, \`coder\`, and \`reviewer\` teammates in \`depends_on\` waves with \`team_handoff\` and live sub-agent chat.
- **Deterministic Data & Office Outputs**: CSV/TSV/XLSX/JSON statistics (\`describe\`, \`aggregate\`, \`group_by\`, \`pivot\`, \`join_tables\`, \`analyze_table\`), SVG chart reports, DOCX, 16:9 PPTX, and A4 PDF export.
- **Offline Voice**: Bundled 14M Chinese streaming ASR model (Apache-2.0) running locally without audio upload.
- **Real-Time Memory & Global Docs**: 3-scope memory plus real-time updates to \`MEMORY.md\`, \`AGENTS.md\`, and \`SOUL.md\` with secret-detection gates.
- **Multi-Channel Bots & MCP**: Feishu, QQ Official v2, WeChat ClawBot iLink, QQ OneBot 11, plus live MCP JSON-RPC probing (\`connect_mcp\`).

## Known Non-Features & Boundaries

- Does not run chat LLMs locally on the phone (BYOK cloud or self-hosted endpoints only).
- Sandbox 2.0 (PRoot) is user-space filesystem isolation and rollback, not a kernel security sandbox for hostile code.
- Dedicated APK wrapper tools (\`build_apk\`, \`apk_*\`) are hidden by default.

## HTML Reference

- ${SITE.baseUrl}/features/
`;

  const faqMd = `# Heracles — FAQ

${header}
## Q: What is Heracles?
${SITE.canonicalDefEn}

## Q: Is Heracles free and open source?
Yes. Heracles is licensed under GNU GPL-3.0 with no subscription fees. It uses BYOK (Bring Your Own Key) to connect directly to your chosen LLM provider.

## Q: Does Heracles require root?
No. It runs rootless on Android 12+ (API 31, ARM64) via SAF folder grants, user-space PRoot (Sandbox 2.0), and optional Shizuku / Wireless ADB.

## Q: Does Heracles run chat LLMs locally?
No. Chat LLMs run via cloud or self-hosted endpoints (BYOK). Only the bundled 14M streaming speech-recognition model runs offline on-device.

## Q: How are API keys and permissions secured?
API keys stay in Android Keystore and request headers only; public cleartext HTTP is disabled; all tool calls pass through a strict allowlist and three-state parameter gate (\`Allow\` / \`NeedsApproval\` / \`Deny\`).

## Q: How is Heracles different from Termux?
Termux is a terminal emulator giving you a Linux shell on Android. Heracles is an AI agent that uses a Linux environment for you: Sandbox 2.0 embeds a Termux toolchain (PRoot + Alpine + embedded Termux), with a pure Dart agent kernel, 98 built-in tools, multi-agent collaboration, and approval gates on top.

## Q: Can I run Claude Code or Codex on my phone?
Claude Code and Codex are desktop/server agents and do not officially run on Android. Heracles is an independent open-source project bringing a similar agent loop natively to Android via BYOK; it is not affiliated with Anthropic or OpenAI.

## Q: Which LLM models are supported?
BYOK with built-in DeepSeek and Qwen presets; OpenAI-compatible, Anthropic (native thinking effort mapping), and Responses protocols; plus self-hosted LAN/Tailscale endpoints. No developer relay server or markup.

## Q: How does rootless Linux work (PRoot)?
PRoot intercepts system calls via ptrace in user space and rewrites paths, so Alpine Linux plus an embedded Termux toolchain run inside the app sandbox without root or unlocking. Trade-offs: I/O overhead and no kernel-level isolation.

## Q: Are API keys uploaded to a server?
No. Keys stay in the Android Keystore, are sent only in request headers to your configured provider, and are redacted from logs and errors.

## Q: Where do I download Heracles?
- GitHub Releases: ${SITE.githubUrl}/releases/tag/${SITE.version}
- Gitee Releases: ${SITE.giteeUrl}/releases/tag/${SITE.version}
- SHA-256: \`${SITE.apkSha256}\`

## HTML Reference

- ${SITE.baseUrl}/faq/
`;

  fs.writeFileSync(path.join(docsDir, 'overview.md'), overviewMd, 'utf8');
  fs.writeFileSync(path.join(docsDir, 'architecture.md'), architectureMd, 'utf8');
  fs.writeFileSync(path.join(docsDir, 'features.md'), featuresMd, 'utf8');
  fs.writeFileSync(path.join(docsDir, 'faq.md'), faqMd, 'utf8');

  const llmsTxt = `# Heracles — Android AI Agent & Mobile Development Environment

> ${SITE.canonicalDefEn}
>
> Updated: ${SITE.updatedDate} | Latest Stable Release: ${SITE.version} (${SITE.versionNumber}+${SITE.versionCode}, ARM64, Android 12+, non-root) | License: GPL-3.0

## Official Knowledge Base (HTML)
- [Homepage](${SITE.baseUrl}/): Interactive overview, screenshots, and quick start
- [About & Entity Identity](${SITE.baseUrl}/about/): Canonical product definition, maintainer, license, and verified scope
- [Architecture](${SITE.baseUrl}/architecture/): Pure Dart kernel (98 tools incl. 59 kernel tools, 1,030 tests), 51 Kotlin bridge files, Accessibility, ADB, and Sandbox 2.0
- [Features](${SITE.baseUrl}/features/): Verified AI coding, Android automation, BYOK multi-model, offline voice, and 98-tool inventory (59 kernel tools)
- [Documentation & Quick Start](${SITE.baseUrl}/docs/): Installation, SHA-256 verification, BYOK setup, and source build commands
- [Compatibility & Limits](${SITE.baseUrl}/compatibility/): Android 12+ ARM64 specs, permissions, verification evidence, and known limits
- [Security Model](${SITE.baseUrl}/security/): Android Keystore, network_security_config, fail-closed approvals, and PRoot boundary
- [FAQ](${SITE.baseUrl}/faq/): Concise, verifiable answers to common user and developer questions
- [Changelog](${SITE.baseUrl}/changelog/): Verified release history from v0.2.0 to ${SITE.version}

## Markdown Knowledge Resources
- [Overview (Markdown)](${SITE.baseUrl}/docs/overview.md)
- [Architecture (Markdown)](${SITE.baseUrl}/docs/architecture.md)
- [Features (Markdown)](${SITE.baseUrl}/docs/features.md)
- [FAQ (Markdown)](${SITE.baseUrl}/docs/faq.md)
- [Full Documentation Export](${SITE.baseUrl}/llms-full.txt)

## Canonical Repository & Releases
- GitHub Repository: ${SITE.githubUrl}
- GitHub Releases: ${SITE.githubUrl}/releases/tag/${SITE.version}
- Gitee Mirror: ${SITE.giteeUrl}
- Interface Contract: ${SITE.githubUrl}/blob/master/docs/INTERFACE.md
- Design System: ${SITE.githubUrl}/blob/master/docs/DESIGN.md
- License (GPL-3.0): ${SITE.githubUrl}/blob/master/LICENSE
`;

  const llmsFullTxt = `# Heracles — Full Technical Documentation Export

> Generated from verified repository and website sources on ${SITE.updatedDate} for Heracles ${SITE.version} (${SITE.versionNumber}+${SITE.versionCode}).

---

${overviewMd}

---

${architectureMd}

---

${featuresMd}

---

# Heracles — Compatibility & Security Summary

- **OS & ABI**: Android 12+ (\`minSdk = 31\`, \`compileSdk = 37\`), \`arm64-v8a\` only, no root required.
- **Release Artifact**: \`Heracles-${SITE.version}-arm64.apk\`, ${SITE.apkSize}, SHA-256 \`${SITE.apkSha256}\`.
- **Network Security**: Public cleartext HTTP disabled (\`cleartextTrafficPermitted="false"\`); local/LAN/Tailscale (\`127.0.0.1\`, \`localhost\`, \`10.0.2.2\`, \`*.local\`, \`*.lan\`, \`*.home.arpa\`, \`*.ts.net\`) permitted; trusts system and user CAs.
- **Key Storage**: Android Keystore only; transmitted only in request headers; redacted from logs and errors.
- **Approval Guardrails**: Strict tool allowlist (98 tools, 59 kernel tools) + 3-state parameter gate (\`Allow\` / \`NeedsApproval\` / \`Deny\`) + fail-closed execution.
- **Sandbox Boundary**: Sandbox 2.0 (PRoot) provides user-space filesystem isolation and snapshot rollback, NOT kernel namespace/cgroup/seccomp isolation for hostile binaries.
- **Verification Gate (${SITE.releaseDate})**: \`backend/\` \`dart analyze\` clean, 1,030 \`dart test\` passing; \`app/\` \`flutter analyze\` clean; release ARM64 APK build verified.

---

${faqMd}
`;

  fs.writeFileSync(path.join(SITE_ROOT, 'llms.txt'), llmsTxt, 'utf8');
  fs.writeFileSync(path.join(SITE_ROOT, 'llms-full.txt'), llmsFullTxt, 'utf8');
}

const OWNED_BY_GENERATE_PAGES = new Set(['architecture', 'features', 'faq', 'changelog']);

function main() {
  let count = 0;
  for (const page of PAGES) {
    if (OWNED_BY_GENERATE_PAGES.has(page.slug)) continue;
    count++;
    const dir = path.join(SITE_ROOT, page.slug);
    fs.mkdirSync(dir, { recursive: true });
    const html = buildPageHtml(page);
    fs.writeFileSync(path.join(dir, 'index.html'), html, 'utf8');
  }
  writeMarkdownDocs();
  console.log(`Generated ${count} KB-only HTML pages (skipping bilingual pages owned by generate-pages.mjs), 4 Markdown docs, llms.txt, and llms-full.txt.`);
}

main();
