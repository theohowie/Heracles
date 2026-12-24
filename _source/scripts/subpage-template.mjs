export const SITE_ORIGIN = 'https://theohowie.github.io/Heracles';
export const VERSION = 'v1.3.0';
export const VERSION_CODE = '61';
export const RELEASE_DATE = '2026-12-23';
export const UPDATED_DATE = '2026-12-24';
export const APK_SIZE = '54.3 MiB';
export const APK_SHA256 = 'a918df5c87a7076103987725e605d043f9f2bd9df5ea3453c148eba431af0545';
export const GITHUB_REPO = 'https://github.com/theohowie/Heracles';
export const GITEE_REPO = 'https://gitee.com/theohowie/heracles';
export const GITHUB_APK = `https://github.com/theohowie/Heracles/releases/download/${VERSION}/Heracles-${VERSION}-arm64.apk`;
export const GITEE_APK = `https://gitee.com/theohowie/heracles/releases/download/${VERSION}/Heracles-${VERSION}-arm64.apk`;

export function escapeHtml(str) {
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

export function renderSubpage({
  lang, // 'en' | 'zh-CN'
  path, // e.g. '/features/' or '/zh-cn/features/'
  altPath, // counterpart path e.g. '/zh-cn/features/' or '/features/'
  enPath, // canonical EN path for x-default
  zhPath, // canonical ZH path
  title,
  description,
  eyebrow,
  h1,
  lead,
  breadcrumbs, // [{ name, url }]
  toc, // [{ id, label }]
  bodyHtml,
  extraJsonLd = [],
  noindex = false,
  navKey = '',
}) {
  const isZh = lang === 'zh-CN';
  const canonicalUrl = `${SITE_ORIGIN}${path}`;
  const enUrl = `${SITE_ORIGIN}${enPath}`;
  const zhUrl = `${SITE_ORIGIN}${zhPath}`;
  const ogImage = `${SITE_ORIGIN}/${isZh ? 'og-cover-zh.png' : 'og-cover.png'}`;
  const homePath = isZh ? '/Heracles/' : '/Heracles/en/';
  const prefix = isZh ? '/Heracles/zh-cn' : '/Heracles';
  const apkUrl = isZh ? GITEE_APK : GITHUB_APK;
  const apkMirror = isZh ? 'gitee' : 'github';

  const navItems = isZh
    ? [
        { key: 'features', label: '功能详解', href: '/Heracles/zh-cn/features/' },
        { key: 'architecture', label: '系统架构', href: '/Heracles/zh-cn/architecture/' },
        { key: 'getting-started', label: '快速上手', href: '/Heracles/zh-cn/docs/getting-started/' },
        { key: 'faq', label: '常见问题', href: '/Heracles/zh-cn/faq/' },
        { key: 'changelog', label: '更新日志', href: '/Heracles/zh-cn/changelog/' },
      ]
    : [
        { key: 'features', label: 'Features', href: '/Heracles/features/' },
        { key: 'architecture', label: 'Architecture', href: '/Heracles/architecture/' },
        { key: 'getting-started', label: 'Getting Started', href: '/Heracles/docs/getting-started/' },
        { key: 'faq', label: 'FAQ', href: '/Heracles/faq/' },
        { key: 'changelog', label: 'Changelog', href: '/Heracles/changelog/' },
      ];

  const jsonLdGraph = [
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
      url: `${SITE_ORIGIN}/`,
      inLanguage: ['en', 'zh-CN'],
      publisher: { '@id': `${SITE_ORIGIN}/#organization` },
    },
    {
      '@type': 'WebPage',
      '@id': `${canonicalUrl}#webpage`,
      url: canonicalUrl,
      name: title,
      description,
      inLanguage: lang,
      isPartOf: { '@id': `${SITE_ORIGIN}/#website` },
      dateModified: UPDATED_DATE,
    },
  ];

  if (breadcrumbs && breadcrumbs.length > 0) {
    jsonLdGraph.push({
      '@type': 'BreadcrumbList',
      itemListElement: breadcrumbs.map((b, i) => ({
        '@type': 'ListItem',
        position: i + 1,
        name: b.name,
        item: b.url.startsWith('http') ? b.url : `${SITE_ORIGIN}${b.url}`,
      })),
    });
  }

  for (const node of extraJsonLd) {
    jsonLdGraph.push(node);
  }

  const ga4Meta = process.env.VITE_GA4_MEASUREMENT_ID
    ? `<meta name="heracles-ga4-id" content="${escapeHtml(process.env.VITE_GA4_MEASUREMENT_ID)}" />`
    : '';

  return `<!doctype html>
<html lang="${lang}">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  ${ga4Meta}
  <title>${escapeHtml(title)}</title>
  <meta name="description" content="${escapeHtml(description)}" />
  <meta name="robots" content="${noindex ? 'noindex, follow' : 'index, follow, max-image-preview:large'}" />
  ${noindex ? '' : `<link rel="canonical" href="${canonicalUrl}" />`}
  ${
    noindex
      ? ''
      : `<link rel="alternate" hreflang="en" href="${enUrl}" />
  <link rel="alternate" hreflang="zh-CN" href="${zhUrl}" />
  <link rel="alternate" hreflang="x-default" href="${enUrl}" />`
  }

  <meta property="og:type" content="website" />
  <meta property="og:site_name" content="Heracles" />
  <meta property="og:title" content="${escapeHtml(title)}" />
  <meta property="og:description" content="${escapeHtml(description)}" />
  <meta property="og:url" content="${canonicalUrl}" />
  <meta property="og:image" content="${ogImage}" />
  <meta property="og:image:width" content="1200" />
  <meta property="og:image:height" content="630" />
  <meta property="og:locale" content="${isZh ? 'zh_CN' : 'en_US'}" />
  <meta property="og:locale:alternate" content="${isZh ? 'en_US' : 'zh_CN'}" />

  <meta name="twitter:card" content="summary_large_image" />
  <meta name="twitter:title" content="${escapeHtml(title)}" />
  <meta name="twitter:description" content="${escapeHtml(description)}" />
  <meta name="twitter:image" content="${ogImage}" />

  <script type="application/ld+json">${JSON.stringify({ '@context': 'https://schema.org', '@graph': jsonLdGraph })}</script>

  <link rel="icon" type="image/png" href="/Heracles/logo-96.png" />
  <link rel="apple-touch-icon" href="/Heracles/logo-180.png" />
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link rel="preload" as="style" href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500&family=Noto+Sans+SC:wght@400;500;700&family=Space+Grotesk:wght@400;500;600;700&display=swap" onload="this.onload=null;this.rel='stylesheet'" />
  <noscript><link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500&family=Noto+Sans+SC:wght@400;500;700&family=Space+Grotesk:wght@400;500;600;700&display=swap" rel="stylesheet" /></noscript>

  <style>
    :root {
      --bg: #ffffff;
      --bg-soft: #f8f8f9;
      --bg-card: #ffffff;
      --text: #111111;
      --text-muted: #52525b;
      --text-faint: #71717a;
      --border: #e4e4e7;
      --accent: #990900;
      --accent-soft: rgba(153, 9, 0, 0.08);
      --code-bg: #111111;
      --code-text: #f4f4f5;
    }
    html.dark {
      --bg: #0c0c0e;
      --bg-soft: #141418;
      --bg-card: #141418;
      --text: #f4f4f6;
      --text-muted: #a1a1aa;
      --text-faint: #71717a;
      --border: #27272a;
      --accent: #ef4444;
      --accent-soft: rgba(239, 68, 68, 0.12);
      --code-bg: #050507;
      --code-text: #e4e4e7;
    }
    * { box-sizing: border-box; }
    html { scroll-behavior: smooth; background: var(--bg); color: var(--text); }
    body {
      margin: 0;
      font-family: 'Space Grotesk', 'Noto Sans SC', system-ui, -apple-system, sans-serif;
      background: var(--bg);
      color: var(--text);
      line-height: 1.7;
      -webkit-font-smoothing: antialiased;
    }
    code, pre, .mono { font-family: 'JetBrains Mono', ui-monospace, SFMono-Regular, monospace; }
    a { color: inherit; }
    .container { max-width: 1120px; margin: 0 auto; padding: 0 20px; }
    header.site-header {
      position: sticky; top: 0; z-index: 40;
      background: color-mix(in srgb, var(--bg) 90%, transparent);
      backdrop-filter: blur(12px);
      border-bottom: 1px solid var(--border);
    }
    .header-inner {
      max-width: 1200px; margin: 0 auto; padding: 0 20px; height: 64px;
      display: flex; align-items: center; justify-content: space-between; gap: 16px;
    }
    .brand { display: inline-flex; align-items: center; gap: 10px; text-decoration: none; font-weight: 700; letter-spacing: 0.12em; font-size: 14px; text-transform: uppercase; }
    .brand img { width: 28px; height: 28px; border-radius: 7px; display: block; }
    nav.desktop-nav { display: none; align-items: center; gap: 22px; font-size: 13px; color: var(--text-muted); }
    nav.desktop-nav a { text-decoration: none; transition: color 0.15s; }
    nav.desktop-nav a:hover, nav.desktop-nav a.active { color: var(--text); font-weight: 600; }
    @media (min-width: 960px) { nav.desktop-nav { display: flex; } }
    .header-actions { display: flex; align-items: center; gap: 10px; }
    .lang-switch { display: inline-flex; border: 1px solid var(--border); font-size: 11px; }
    .lang-switch a { padding: 4px 9px; text-decoration: none; color: var(--text-muted); }
    .lang-switch a.active { background: var(--text); color: var(--bg); font-weight: 600; }
    .icon-btn {
      width: 32px; height: 32px; border: 1px solid var(--border); background: transparent;
      color: var(--text); border-radius: 6px; cursor: pointer; display: inline-flex; align-items: center; justify-content: center;
    }
    .btn-primary {
      display: inline-flex; align-items: center; gap: 8px;
      background: var(--text); color: var(--bg); text-decoration: none;
      padding: 8px 16px; font-size: 12px; font-weight: 600; letter-spacing: 0.06em;
      border: 1px solid var(--text); transition: opacity 0.15s, background 0.15s;
    }
    .btn-primary:hover { background: var(--accent); border-color: var(--accent); color: #ffffff; }
    .btn-outline {
      display: inline-flex; align-items: center; gap: 8px;
      background: transparent; color: var(--text); text-decoration: none;
      padding: 8px 16px; font-size: 12px; font-weight: 600; letter-spacing: 0.06em;
      border: 1px solid var(--border); transition: border-color 0.15s;
    }
    .btn-outline:hover { border-color: var(--text); }
    .hero-band { padding: 52px 0 36px; border-bottom: 1px solid var(--border); }
    .breadcrumbs { display: flex; flex-wrap: wrap; gap: 8px; font-size: 12px; color: var(--text-faint); margin-bottom: 18px; }
    .breadcrumbs a { text-decoration: none; }
    .breadcrumbs a:hover { color: var(--text); text-decoration: underline; }
    .eyebrow { font-size: 12px; letter-spacing: 0.2em; text-transform: uppercase; color: var(--accent); font-weight: 600; margin: 0 0 12px; }
    h1 { font-size: clamp(2rem, 4.5vw, 3.25rem); line-height: 1.12; letter-spacing: -0.025em; margin: 0 0 18px; font-weight: 700; }
    .lead { font-size: clamp(1rem, 1.8vw, 1.18rem); color: var(--text-muted); max-width: 780px; margin: 0; }
    .toc-bar {
      display: flex; flex-wrap: wrap; gap: 10px; margin-top: 26px; padding-top: 20px; border-top: 1px solid var(--border);
    }
    .toc-bar a {
      font-size: 12px; text-decoration: none; padding: 5px 12px; border: 1px solid var(--border);
      border-radius: 999px; color: var(--text-muted); transition: all 0.15s;
    }
    .toc-bar a:hover { border-color: var(--text); color: var(--text); }
    main.doc-main { padding: 48px 0 80px; }
    section.doc-section { padding: 36px 0; border-bottom: 1px solid var(--border); }
    section.doc-section:last-of-type { border-bottom: none; }
    h2 { font-size: clamp(1.45rem, 2.6vw, 2rem); line-height: 1.2; letter-spacing: -0.02em; margin: 0 0 14px; }
    h3 { font-size: 1.12rem; line-height: 1.35; margin: 0 0 8px; }
    p { margin: 0 0 14px; color: var(--text-muted); }
    .grid-2 { display: grid; grid-template-columns: 1fr; gap: 20px; margin-top: 20px; }
    .grid-3 { display: grid; grid-template-columns: 1fr; gap: 18px; margin-top: 20px; }
    @media (min-width: 720px) { .grid-2 { grid-template-columns: repeat(2, 1fr); } }
    @media (min-width: 960px) { .grid-3 { grid-template-columns: repeat(3, 1fr); } }
    .card {
      background: var(--bg-card); border: 1px solid var(--border); border-radius: 14px; padding: 22px;
      display: flex; flex-direction: column; justify-content: space-between; gap: 12px;
    }
    .card-dark { background: #111111; color: #f4f4f5; border-color: #27272a; }
    .card-dark p { color: #d4d4d8; }
    .pill {
      display: inline-block; font-size: 11px; padding: 3px 10px; border-radius: 999px;
      border: 1px solid var(--border); color: var(--text-muted); margin-right: 6px; margin-bottom: 6px;
    }
    .pill-accent { border-color: var(--accent); color: var(--accent); background: var(--accent-soft); }
    pre.code-block {
      background: var(--code-bg); color: var(--code-text); padding: 18px 20px; border-radius: 12px;
      overflow-x: auto; font-size: 13px; line-height: 1.65; border: 1px solid var(--border);
    }
    .callout {
      border-left: 3px solid var(--accent); background: var(--bg-soft); padding: 16px 20px; border-radius: 0 10px 10px 0; margin: 18px 0;
    }
    ul.clean-list { margin: 8px 0 14px; padding-left: 20px; color: var(--text-muted); }
    ul.clean-list li { margin-bottom: 8px; }
    table.spec-table { width: 100%; border-collapse: collapse; margin: 18px 0; font-size: 14px; }
    table.spec-table th, table.spec-table td { text-align: left; padding: 12px 14px; border-bottom: 1px solid var(--border); vertical-align: top; }
    table.spec-table th { font-size: 12px; text-transform: uppercase; letter-spacing: 0.08em; color: var(--text-faint); }
    details.faq-box { border: 1px solid var(--border); border-radius: 12px; padding: 18px 20px; margin-bottom: 12px; background: var(--bg-card); }
    details.faq-box summary { cursor: pointer; font-weight: 600; font-size: 1.02rem; list-style: none; display: flex; justify-content: space-between; align-items: center; gap: 12px; }
    details.faq-box summary::-webkit-details-marker { display: none; }
    details.faq-box summary::after { content: '+'; font-family: 'JetBrains Mono', monospace; color: var(--accent); font-size: 1.2rem; }
    details.faq-box[open] summary::after { content: '−'; }
    details.faq-box p { margin-top: 12px; margin-bottom: 0; }
    .cta-panel {
      margin-top: 40px; background: #111111; color: #ffffff; border-radius: 20px; padding: 34px 28px;
      display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 24px;
    }
    .cta-panel p { color: #d4d4d8; max-width: 560px; margin: 8px 0 0; }
    .cta-panel .cta-actions { display: flex; flex-wrap: wrap; gap: 12px; }
    .cta-panel .btn-white { background: #ffffff; color: #111111; text-decoration: none; padding: 11px 20px; border-radius: 999px; font-size: 13px; font-weight: 700; }
    .cta-panel .btn-ghost { border: 1px solid rgba(255,255,255,0.28); color: #ffffff; text-decoration: none; padding: 11px 20px; border-radius: 999px; font-size: 13px; font-weight: 600; }
    footer.site-footer { border-top: 1px solid var(--border); padding: 40px 0; font-size: 13px; color: var(--text-faint); }
    .footer-grid { display: flex; flex-wrap: wrap; justify-content: space-between; gap: 24px; align-items: flex-start; }
    .footer-links { display: flex; flex-wrap: wrap; gap: 16px; }
    .footer-links a { text-decoration: none; color: var(--text-muted); }
    .footer-links a:hover { color: var(--text); text-decoration: underline; }
    .mobile-nav-bar { display: flex; overflow-x: auto; gap: 14px; padding: 10px 20px; border-top: 1px solid var(--border); font-size: 12px; color: var(--text-muted); }
    .mobile-nav-bar a { white-space: nowrap; text-decoration: none; }
    .mobile-nav-bar a.active { color: var(--text); font-weight: 600; }
    @media (min-width: 960px) { .mobile-nav-bar { display: none; } }
  </style>
  <script>
    (function () {
      try {
        if (localStorage.getItem('heracles_theme') === 'dark') {
          document.documentElement.classList.add('dark');
        }
      } catch (_) {}
    })();
  </script>
</head>
<body>
  <header class="site-header">
    <div class="header-inner">
      <a href="${homePath}" class="brand">
        <img src="/Heracles/logo-96.png" alt="Heracles Logo" width="28" height="28" />
        <span>Heracles</span>
      </a>

      <nav class="desktop-nav" aria-label="${isZh ? '主导航' : 'Primary Navigation'}">
        <a href="${homePath}">${isZh ? '首页' : 'Home'}</a>
        ${navItems
          .map(
            (n) =>
              `<a href="${n.href}" class="${n.key === navKey ? 'active' : ''}" data-track-event="documentation_click">${n.label}</a>`
          )
          .join('\n        ')}
      </nav>

      <div class="header-actions">
        <button id="sub-theme-toggle" type="button" class="icon-btn" aria-label="${isZh ? '切换深浅色主题' : 'Toggle color theme'}" title="${isZh ? '切换主题' : 'Toggle theme'}">◐</button>
        <div class="lang-switch mono" role="group" aria-label="Language switcher">
          <a href="/Heracles${zhPath === '/' ? '/' : zhPath}" hreflang="zh-CN" class="${isZh ? 'active' : ''}">中</a>
          <a href="/Heracles${enPath}" hreflang="en" class="${!isZh ? 'active' : ''}">EN</a>
        </div>
        <a href="${apkUrl}" class="btn-primary" data-track-event="apk_download" data-track-mirror="${apkMirror}" data-track-location="subpage_header">${isZh ? '下载 APK' : 'Download APK'}</a>
      </div>
    </div>
    <nav class="mobile-nav-bar" aria-label="${isZh ? '快捷导航' : 'Quick Navigation'}">
      <a href="${homePath}">${isZh ? '首页' : 'Home'}</a>
      ${navItems
        .map(
          (n) =>
            `<a href="${n.href}" class="${n.key === navKey ? 'active' : ''}">${n.label}</a>`
        )
        .join('')}
    </nav>
  </header>

  <div class="hero-band">
    <div class="container">
      ${
        breadcrumbs && breadcrumbs.length
          ? `<nav class="breadcrumbs mono" aria-label="Breadcrumb">${breadcrumbs
              .map((b, i) =>
                i === breadcrumbs.length - 1
                  ? `<span aria-current="page">${escapeHtml(b.name)}</span>`
                  : `<a href="/Heracles${b.url}">${escapeHtml(b.name)}</a><span>/</span>`
              )
              .join('')}</nav>`
          : ''
      }
      <p class="eyebrow mono">${escapeHtml(eyebrow)}</p>
      <h1>${escapeHtml(h1)}</h1>
      <p class="lead">${escapeHtml(lead)}</p>
      ${
        toc && toc.length
          ? `<div class="toc-bar mono">${toc.map((item) => `<a href="#${item.id}">${escapeHtml(item.label)}</a>`).join('')}</div>`
          : ''
      }
    </div>
  </div>

  <main class="doc-main">
    <div class="container">
      ${bodyHtml}

      <section class="cta-panel" aria-label="${isZh ? '下载与开源仓库' : 'Download and Repository'}">
        <div>
          <p class="mono" style="font-size:11px;letter-spacing:0.2em;color:#ef4444;margin:0 0 6px;">HERACLES ${VERSION} · GPL-3.0 · ARM64</p>
          <h2 style="color:#ffffff;margin:0;font-size:1.55rem;">${isZh ? '在 Android 设备上体验开源 AI 智能体' : 'Run an Open-Source AI Agent on Your Android Device'}</h2>
          <p>${
            isZh
              ? `免 Root、Android 12+（API 31）、${APK_SIZE} 正式签名包，自带 API Key（BYOK）即可直连云端大模型。`
              : `Rootless, Android 12+ (API 31), ${APK_SIZE} signed ARM64 APK. Connect directly with your own LLM API key (BYOK).`
          }</p>
        </div>
        <div class="cta-actions">
          <a href="${isZh ? GITEE_APK : GITHUB_APK}" class="btn-white" data-track-event="apk_download" data-track-mirror="${apkMirror}" data-track-location="subpage_cta">${
            isZh ? `下载 ${VERSION} APK（码云）` : `Download ${VERSION} APK`
          }</a>
          <a href="${GITHUB_REPO}" target="_blank" rel="noopener noreferrer" class="btn-ghost" data-track-event="github_click" data-track-location="subpage_cta">GitHub ↗</a>
        </div>
      </section>
    </div>
  </main>

  <footer class="site-footer">
    <div class="container footer-grid">
      <div>
        <strong style="color:var(--text);">Heracles ${VERSION}</strong>
        <span class="mono"> · GPL-3.0</span>
        <p style="margin:6px 0 0;font-size:12px;">${
          isZh
            ? '开源 Android AI 智能体与移动开发环境 · 纯 Dart 内核 + 沙箱 2.0 + BYOK'
            : 'Open-Source Android AI Agent & Mobile Development Environment · Pure Dart Kernel + Sandbox 2.0 + BYOK'
        }</p>
      </div>
      <div class="footer-links">
        <a href="${homePath}">${isZh ? '首页' : 'Home'}</a>
        <a href="${prefix}/features/">${isZh ? '功能详解' : 'Features'}</a>
        <a href="${prefix}/architecture/">${isZh ? '系统架构' : 'Architecture'}</a>
        <a href="${prefix}/docs/getting-started/">${isZh ? '快速上手' : 'Getting Started'}</a>
        <a href="${prefix}/faq/">${isZh ? '常见问题' : 'FAQ'}</a>
        <a href="${prefix}/changelog/">${isZh ? '更新日志' : 'Changelog'}</a>
        <a href="${prefix}/privacy/">${isZh ? '隐私政策' : 'Privacy'}</a>
        <a href="${GITHUB_REPO}" target="_blank" rel="noopener noreferrer" data-track-event="github_click">GitHub</a>
        <a href="${GITHUB_REPO}/releases" target="_blank" rel="noopener noreferrer" data-track-event="release_click">Releases</a>
      </div>
    </div>
  </footer>

  <script>
    document.getElementById('sub-theme-toggle')?.addEventListener('click', function () {
      var dark = document.documentElement.classList.toggle('dark');
      try { localStorage.setItem('heracles_theme', dark ? 'dark' : 'light'); } catch (_) {}
    });
  </script>
  <script defer src="/Heracles/analytics-config.js"></script>
  <script defer src="/Heracles/analytics.js"></script>
</body>
</html>`;
}
