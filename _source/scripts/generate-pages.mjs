import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  renderSubpage,
  SITE_ORIGIN,
  VERSION,
  RELEASE_DATE,
  UPDATED_DATE,
  GITHUB_REPO,
  GITEE_REPO,
  GITHUB_APK,
} from './subpage-template.mjs';
import { buildAllSubpages } from './subpage-content.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const sourceDir = path.resolve(__dirname, '..');
const outRoot = path.resolve(sourceDir, '..');

function writeEnsure(filePath, content) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, content, 'utf8');
}

// 1. Clean stale hashed bundles in outRoot/assets before Vite build
const assetsDir = path.join(outRoot, 'assets');
if (fs.existsSync(assetsDir)) {
  for (const f of fs.readdirSync(assetsDir)) {
    fs.rmSync(path.join(assetsDir, f), { force: true });
  }
}

// 2. Generate _source/en/index.html from _source/index.html (full interactive English homepage)
function generateEnglishHomeSource() {
  const zhHtml = fs.readFileSync(path.join(sourceDir, 'index.html'), 'utf8');

  const enJsonLd = JSON.stringify(
    {
      '@context': 'https://schema.org',
      '@graph': [
        {
          '@type': 'Organization',
          '@id': `${SITE_ORIGIN}/#organization`,
          name: 'Heracles',
          url: `${SITE_ORIGIN}/`,
          logo: { '@type': 'ImageObject', url: `${SITE_ORIGIN}/logo.png` },
          sameAs: [GITHUB_REPO, GITEE_REPO],
          contactPoint: { '@type': 'ContactPoint', contactType: 'technical support', url: `${GITHUB_REPO}/issues` },
        },
        {
          '@type': 'WebSite',
          '@id': `${SITE_ORIGIN}/#website`,
          name: 'Heracles',
          alternateName: 'Heracles Android AI Agent',
          url: `${SITE_ORIGIN}/en/`,
          inLanguage: ['en', 'zh-CN'],
          publisher: { '@id': `${SITE_ORIGIN}/#organization` },
          description:
            'Heracles is an open-source Android AI Agent and mobile development environment bringing AI coding, automation, and local workflows to Android devices.',
        },
        {
          '@type': 'SoftwareApplication',
          '@id': `${SITE_ORIGIN}/#software`,
          name: 'Heracles',
          alternateName: 'Heracles Android AI Agent',
          applicationCategory: 'DeveloperApplication',
          applicationSubCategory: 'Mobile AI Coding & Execution Agent',
          operatingSystem: 'Android 12+ (API 31, ARM64, Non-Root)',
          softwareVersion: VERSION.replace(/^v/, ''),
          datePublished: RELEASE_DATE,
          dateModified: UPDATED_DATE,
          inLanguage: ['en', 'zh-CN'],
          isAccessibleForFree: true,
          license: 'https://www.gnu.org/licenses/gpl-3.0.html',
          url: `${SITE_ORIGIN}/en/`,
          image: `${SITE_ORIGIN}/og-cover.png`,
          screenshot: `${SITE_ORIGIN}/shots/hero-v3.webp`,
          downloadUrl: GITHUB_APK,
          releaseNotes: `${SITE_ORIGIN}/changelog/`,
          softwareHelp: `${SITE_ORIGIN}/docs/getting-started/`,
          codeRepository: GITHUB_REPO,
          sameAs: [GITHUB_REPO, GITEE_REPO],
          contactPoint: { '@type': 'ContactPoint', contactType: 'technical support', url: `${GITHUB_REPO}/issues` },
          author: { '@id': `${SITE_ORIGIN}/#organization` },
          publisher: { '@id': `${SITE_ORIGIN}/#organization` },
          description:
            'Heracles is an open-source Android AI Agent that brings AI-powered coding, automation, local development, and intelligent mobile workflows to your Android device.',
          offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
          featureList: [
            '98 built-in tools (59 kernel tools) with Pure Dart Agent Kernel, 1,030 unit tests',
            'Non-Root Sandbox 2.0 (PRoot + Alpine Linux + Embedded Termux)',
            'Android Automation via Accessibility Service, Shizuku & Wireless ADB',
            'BYOK Cloud LLM Support (DeepSeek, Qwen, OpenAI-compatible, Anthropic, Responses)',
            'Strict Append-Only JSONL Sessions & Three-State Fail-Closed Approval Gate',
            'Bundled 14M Offline Streaming Speech Recognition',
            'Multi-Agent Team Collaboration & Multi-Model Group Chat Arena',
            'Multi-Channel Bots (Feishu, QQ Official v2, WeChat ClawBot iLink, QQ OneBot 11) & MCP',
          ],
        },
      ],
    },
    null,
    2
  );

  const enHead = `<!doctype html>
<html lang="en" data-page-lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <meta name="heracles-asset-base" content="../" />
    <meta name="google-site-verification" content="ZNJx2TbsBlDR7V_Ih8ZXQYB6pwDOGKmEebBgC4NL55I" />
    <title>Heracles - Open Source Android AI Agent &amp; Mobile Development Environment</title>
    <meta
      name="description"
      content="Heracles is an open-source Android AI Agent that brings AI-powered coding, automation, local development, and intelligent mobile workflows to your Android device. Explore the project, download the APK, and start building."
    />
    <meta name="robots" content="index, follow, max-image-preview:large" />
    <link rel="canonical" href="${SITE_ORIGIN}/en/" />
    <link rel="alternate" type="text/plain" title="LLMs Summary" href="${SITE_ORIGIN}/llms.txt" />
    <link rel="alternate" type="text/plain" title="LLMs Full Documentation" href="${SITE_ORIGIN}/llms-full.txt" />
    <link rel="alternate" hreflang="en" href="${SITE_ORIGIN}/en/" />
    <link rel="alternate" hreflang="zh-CN" href="${SITE_ORIGIN}/" />
    <link rel="alternate" hreflang="x-default" href="${SITE_ORIGIN}/en/" />

    <!-- Open Graph -->
    <meta property="og:type" content="website" />
    <meta property="og:site_name" content="Heracles" />
    <meta property="og:title" content="Heracles - Open Source Android AI Agent &amp; Mobile Development Environment" />
    <meta
      property="og:description"
      content="Heracles is an open-source Android AI Agent that brings AI-powered coding, automation, local development, and intelligent mobile workflows to your Android device."
    />
    <meta property="og:url" content="${SITE_ORIGIN}/en/" />
    <meta property="og:image" content="${SITE_ORIGIN}/og-cover.png" />
    <meta property="og:image:width" content="1200" />
    <meta property="og:image:height" content="630" />
    <meta property="og:image:alt" content="Heracles Open Source Android AI Agent and Mobile Development Environment" />
    <meta property="og:locale" content="en_US" />
    <meta property="og:locale:alternate" content="zh_CN" />

    <!-- Twitter / X Card -->
    <meta name="twitter:card" content="summary_large_image" />
    <meta name="twitter:title" content="Heracles - Open Source Android AI Agent &amp; Mobile Development Environment" />
    <meta
      name="twitter:description"
      content="Open-source non-root Android AI Agent with pure Dart kernel, PRoot + embedded Termux Sandbox 2.0, BYOK cloud LLMs, offline voice &amp; fail-closed guardrails."
    />
    <meta name="twitter:image" content="${SITE_ORIGIN}/og-cover.png" />
    <meta name="twitter:image:alt" content="Heracles Open Source Android AI Agent" />

    <!-- Structured Data (Organization + WebSite + SoftwareApplication) -->
    <script type="application/ld+json">
${enJsonLd}
    </script>

    <link rel="icon" type="image/png" href="../logo-96.png" />
    <link rel="apple-touch-icon" href="../logo-180.png" />
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
    <link
      rel="preload"
      as="style"
      href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500&family=Noto+Sans+SC:wght@400;500;700&family=Space+Grotesk:wght@400;500;600;700&display=swap"
      onload="this.onload=null;this.rel='stylesheet'"
    />
    <noscript>
      <link
        href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500&family=Noto+Sans+SC:wght@400;500;700&family=Space+Grotesk:wght@400;500;600;700&display=swap"
        rel="stylesheet"
      />
    </noscript>
  </head>`;

  const bodyStart = zhHtml.indexOf('<body');
  let body = zhHtml.slice(bodyStart);

  // Rewrite relative asset/page links for /en/ subdirectory
  body = body
    .replaceAll('src="./logo-96.png"', 'src="../logo-96.png"')
    .replaceAll('src="./analytics-config.js"', 'src="../analytics-config.js"')
    .replaceAll('src="./analytics.js"', 'src="../analytics.js"')
    .replaceAll('href="./zh-cn/features/"', 'href="../features/"')
    .replaceAll('href="./zh-cn/architecture/"', 'href="../architecture/"')
    .replaceAll('href="./zh-cn/docs/getting-started/"', 'href="../docs/getting-started/"')
    .replaceAll('href="./zh-cn/faq/"', 'href="../faq/"')
    .replaceAll('href="./zh-cn/changelog/"', 'href="../changelog/"')
    .replaceAll('href="./zh-cn/privacy/"', 'href="../privacy/"')
    .replaceAll('href="./features/"', 'href="../features/"')
    .replaceAll('href="./architecture/"', 'href="../architecture/"')
    .replaceAll('href="./docs/getting-started/"', 'href="../docs/getting-started/"')
    .replaceAll('href="./faq/"', 'href="../faq/"')
    .replaceAll('href="./changelog/"', 'href="../changelog/"')
    .replaceAll('href="./privacy/"', 'href="../privacy/"')
    .replaceAll('href="./llms.txt"', 'href="../llms.txt"')
    .replaceAll('href="./llms-full.txt"', 'href="../llms-full.txt"')
    .replaceAll('href="./en/" class="hover:text-black underline underline-offset-4">English Home</a>', 'href="../" class="hover:text-black underline underline-offset-4">中文首页</a>')
    // Language switcher: active EN, link back to ../ for ZH
    .replace(
      /<a\s+id="lang-zh"[\s\S]*?<\/a>\s*<a\s+id="lang-en"[\s\S]*?<\/a>/,
      `<a
              id="lang-zh"
              href="../"
              hreflang="zh-CN"
              class="lang-btn w-7 sm:w-8 py-1 text-center transition-colors bg-white text-gray-500 hover:text-black"
              data-lang="zh"
            >
              中
            </a>
            <a
              id="lang-en"
              href="./"
              aria-current="page"
              class="lang-btn w-7 sm:w-8 py-1 text-center transition-colors bg-black text-white"
              data-lang="en"
            >
              EN
            </a>`
    )
    // Header nav labels
    .replace('>功能详解</a>', '>Features</a>')
    .replace('>系统架构</a>', '>Architecture</a>')
    .replace('>快速上手</a>', '>Getting Started</a>')
    .replace('>常见问题</a>', '>FAQ</a>')
    .replace('>更新日志</a>', '>Changelog</a>')
    // Footer nav links & labels
    .replace('href="./en/" hreflang="en" class="hover:text-black underline underline-offset-4 font-mono">English</a>', 'href="../" hreflang="zh-CN" class="hover:text-black underline underline-offset-4 font-mono">中文</a>')
    .replace('>安装与上手</a>', '>Getting Started</a>')
    .replace('>隐私政策</a>', '>Privacy</a>')
    .replaceAll('>功能详解</a>', '>Features</a>')
    .replaceAll('>系统架构</a>', '>Architecture</a>')
    .replaceAll('>常见问题</a>', '>FAQ</a>')
    .replaceAll('>更新日志</a>', '>Changelog</a>')
    // Mobile drawer labels
    .replace('<span>功能详解</span>', '<span>Features</span>')
    .replace('<span>系统架构</span>', '<span>Architecture</span>')
    .replace('<span>快速上手</span>', '<span>Getting Started</span>')
    .replace('<span>常见问题</span>', '<span>FAQ</span>')
    .replace('<span>更新日志</span>', '<span>Changelog</span>')
    .replace('href="./en/" hreflang="en" class="py-3.5', 'href="../" hreflang="zh-CN" class="py-3.5')
    .replace('<span>English Site</span>', '<span>中文官网</span>')
    .replace('>EN</span>', '>中</span>')
    // English aria-labels for accessibility parity
    .replace('aria-label="打开导航菜单"', 'aria-label="Open navigation menu"')
    .replace('aria-label="主导航"', 'aria-label="Primary navigation"')
    .replace('aria-label="切换深浅色模式"', 'aria-label="Toggle color theme"')
    .replace('aria-label="站内专题页"', 'aria-label="Documentation topics"')
    .replace('aria-label="关闭导航菜单"', 'aria-label="Close navigation menu"')
    .replace('aria-label="移动端导航"', 'aria-label="Mobile navigation"')
    // English pre-rendered hero & fallback headings for no-JS crawlers
    .replace('<span class="block">手机上的开发智能体</span>', '<span class="block">ANDROID AI AGENT</span>')
    .replace(
      '做一个移动端的 Agent — 纯 Dart 内核、PRoot 沙箱、离线流式语音与可验证门禁',
      'Building a Mobile-First Agent — pure Dart kernel, PRoot + Termux Sandbox 2.0, offline voice & verifiable guardrails.'
    )
    .replace(
      '打造<span class="text-highlight">自主可控</span>、<span class="text-highlight">可验证</span>、<span class="text-highlight">端侧运行</span>的安卓开发智能体。',
      'Building <span class="text-highlight">Autonomous</span>, <span class="text-highlight">Verifiable</span> &amp; <span class="text-highlight">On-Device</span> Developer Agents for Android.'
    );

  writeEnsure(path.join(sourceDir, 'en', 'index.html'), `${enHead}\n  ${body}`);
  console.log('Generated _source/en/index.html');
}

// 3. Generate all 12 static bilingual content subpages directly into outRoot
function generateSubpages() {
  const pages = buildAllSubpages();
  for (const page of pages) {
    const html = renderSubpage(page);
    writeEnsure(path.join(outRoot, page.outRel), html);
    console.log(`Generated ${page.outRel}`);
  }
  return pages;
}

// 4. Generate /zh-cn/index.html clean canonical redirect to /Heracles/
function generateZhRedirect() {
  const html = `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Heracles - 开源 Android AI 智能体与移动开发环境</title>
  <meta name="robots" content="noindex, follow" />
  <link rel="canonical" href="${SITE_ORIGIN}/" />
  <meta http-equiv="refresh" content="0; url=/Heracles/" />
</head>
<body>
  <p>正在跳转到 Heracles 中文首页：<a href="/Heracles/">https://theohowie.github.io/Heracles/</a></p>
  <script>window.location.replace('/Heracles/');</script>
</body>
</html>`;
  writeEnsure(path.join(outRoot, 'zh-cn', 'index.html'), html);
  console.log('Generated zh-cn/index.html (canonical redirect to /Heracles/)');
}

// 5. Generate 404.html
function generate404() {
  const html = renderSubpage({
    lang: 'en',
    path: '/404.html',
    altPath: '/',
    enPath: '/en/',
    zhPath: '/',
    noindex: true,
    title: '404 - Page Not Found | Heracles',
    description: 'The requested Heracles page could not be found. Browse the homepage, features, architecture, getting started guide, FAQ, or changelog.',
    eyebrow: 'HTTP 404 · PAGE NOT FOUND',
    h1: 'Page Not Found / 页面未找到',
    lead: 'The URL you requested does not exist on the Heracles website. Use the links below to jump back to our English or Chinese documentation.',
    breadcrumbs: [],
    toc: [],
    bodyHtml: `
      <section class="doc-section">
        <div class="grid-2">
          <article class="card">
            <h3>English Pages</h3>
            <ul class="clean-list">
              <li><a href="/Heracles/en/">Home (English)</a></li>
              <li><a href="/Heracles/features/">Features</a></li>
              <li><a href="/Heracles/architecture/">Architecture</a></li>
              <li><a href="/Heracles/docs/getting-started/">Installation &amp; Getting Started</a></li>
              <li><a href="/Heracles/faq/">FAQ</a></li>
              <li><a href="/Heracles/changelog/">Changelog</a></li>
            </ul>
          </article>
          <article class="card">
            <h3>中文页面</h3>
            <ul class="clean-list">
              <li><a href="/Heracles/">中文首页</a></li>
              <li><a href="/Heracles/zh-cn/features/">功能详解</a></li>
              <li><a href="/Heracles/zh-cn/architecture/">系统架构</a></li>
              <li><a href="/Heracles/zh-cn/docs/getting-started/">安装与快速上手</a></li>
              <li><a href="/Heracles/zh-cn/faq/">常见问题</a></li>
              <li><a href="/Heracles/zh-cn/changelog/">版本更新日志</a></li>
            </ul>
          </article>
        </div>
      </section>
    `,
  });
  writeEnsure(path.join(outRoot, '404.html'), html);
  console.log('Generated 404.html');
}

// 6. Generate clean XML Sitemap with xhtml:link hreflang pairs (only canonical, indexable HTML pages)
function generateSitemap(pages) {
  const entries = [
    { loc: `${SITE_ORIGIN}/`, en: `${SITE_ORIGIN}/en/`, zh: `${SITE_ORIGIN}/`, priority: '1.0', changefreq: 'weekly' },
    { loc: `${SITE_ORIGIN}/en/`, en: `${SITE_ORIGIN}/en/`, zh: `${SITE_ORIGIN}/`, priority: '1.0', changefreq: 'weekly' },
  ];

  const kbOnly = ['/about/', '/compatibility/', '/docs/', '/security/'];
  for (const kp of kbOnly) {
    entries.push({
      loc: `${SITE_ORIGIN}${kp}`,
      en: `${SITE_ORIGIN}${kp}`,
      zh: null,
      priority: kp === '/docs/' || kp === '/about/' ? '0.8' : '0.7',
      changefreq: 'monthly',
    });
  }

  for (const p of pages) {
    const priority =
      p.path.includes('features') || p.path.includes('getting-started')
        ? '0.9'
        : p.path.includes('architecture') || p.path.includes('faq') || p.path.includes('changelog')
          ? '0.8'
          : '0.5';
    entries.push({
      loc: `${SITE_ORIGIN}${p.path}`,
      en: `${SITE_ORIGIN}${p.enPath}`,
      zh: `${SITE_ORIGIN}${p.zhPath}`,
      priority,
      changefreq: p.path.includes('changelog') ? 'weekly' : 'monthly',
    });
  }

  const xml = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"
        xmlns:xhtml="http://www.w3.org/1999/xhtml">
${entries
  .map(
    (e) => `  <url>
    <loc>${e.loc}</loc>
    <xhtml:link rel="alternate" hreflang="en" href="${e.en}" />
${e.zh ? `    <xhtml:link rel="alternate" hreflang="zh-CN" href="${e.zh}" />
` : ''}    <xhtml:link rel="alternate" hreflang="x-default" href="${e.en}" />
    <lastmod>${UPDATED_DATE}</lastmod>
    <changefreq>${e.changefreq}</changefreq>
    <priority>${e.priority}</priority>
  </url>`
  )
  .join('\n')}
</urlset>
`;
  writeEnsure(path.join(outRoot, 'sitemap.xml'), xml);
  console.log(`Generated sitemap.xml (${entries.length} canonical URLs)`);
}

generateEnglishHomeSource();
const pages = generateSubpages();
generateZhRedirect();
generate404();
generateSitemap(pages);
