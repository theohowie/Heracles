import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const publicDir = path.resolve(__dirname, '../public');
const tmpDir = path.resolve(__dirname, '../.og-tmp');
fs.mkdirSync(tmpDir, { recursive: true });

const chromePath = [
  'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
  'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
  'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
].find((p) => fs.existsSync(p));

if (!chromePath) {
  throw new Error('Chrome/Edge executable not found');
}

function buildHtml({ lang, kicker, titleTop, titleBottom, subtitle, pills, footerLeft, footerRight }) {
  return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="UTF-8" />
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  html, body {
    width: 1200px;
    height: 630px;
    overflow: hidden;
    background: #0d0d0e;
    color: #ffffff;
    font-family: "Segoe UI", "PingFang SC", "Microsoft YaHei", system-ui, -apple-system, sans-serif;
  }
  .canvas {
    position: relative;
    width: 1200px;
    height: 630px;
    padding: 58px 68px 50px;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
    background:
      radial-gradient(circle at 86% 24%, rgba(153, 9, 0, 0.24) 0%, rgba(153, 9, 0, 0) 46%),
      radial-gradient(circle at 12% 92%, rgba(255, 255, 255, 0.06) 0%, rgba(255, 255, 255, 0) 45%),
      #0d0d0e;
  }
  .grid-bg {
    position: absolute;
    inset: 0;
    background-image:
      linear-gradient(to right, rgba(255,255,255,0.04) 1px, transparent 1px),
      linear-gradient(to bottom, rgba(255,255,255,0.04) 1px, transparent 1px);
    background-size: 60px 60px;
    pointer-events: none;
  }
  .curves {
    position: absolute;
    inset: 0;
    width: 1200px;
    height: 630px;
    pointer-events: none;
  }
  .top-row {
    position: relative;
    z-index: 2;
    display: flex;
    align-items: center;
    justify-content: space-between;
  }
  .brand {
    display: flex;
    align-items: center;
    gap: 16px;
  }
  .logo-box {
    width: 54px;
    height: 54px;
    border-radius: 14px;
    background: #ffffff;
    display: flex;
    align-items: center;
    justify-content: center;
    box-shadow: 0 10px 30px rgba(0,0,0,0.45);
  }
  .brand-name {
    font-size: 22px;
    font-weight: 700;
    letter-spacing: 0.24em;
    text-transform: uppercase;
  }
  .badge {
    font-family: Consolas, "Cascadia Mono", monospace;
    font-size: 16px;
    letter-spacing: 0.14em;
    color: #f3f4f6;
    border: 1px solid rgba(255,255,255,0.22);
    background: rgba(255,255,255,0.06);
    padding: 9px 18px;
    border-radius: 999px;
  }
  .center {
    position: relative;
    z-index: 2;
    max-width: 960px;
  }
  .kicker {
    font-family: Consolas, "Cascadia Mono", monospace;
    font-size: 17px;
    letter-spacing: 0.22em;
    color: #ef4444;
    text-transform: uppercase;
    margin-bottom: 18px;
    font-weight: 600;
  }
  .title {
    font-size: 62px;
    font-weight: 800;
    line-height: 1.12;
    letter-spacing: -0.02em;
    color: #ffffff;
  }
  .title .accent {
    color: #e5e7eb;
    font-weight: 600;
  }
  .subtitle {
    margin-top: 20px;
    font-size: 24px;
    line-height: 1.45;
    color: #b8bcc4;
    max-width: 860px;
  }
  .pills {
    position: relative;
    z-index: 2;
    display: flex;
    flex-wrap: wrap;
    gap: 12px;
    margin-top: 26px;
  }
  .pill {
    font-family: Consolas, "Cascadia Mono", monospace;
    font-size: 16px;
    color: #e5e7eb;
    background: rgba(255,255,255,0.07);
    border: 1px solid rgba(255,255,255,0.16);
    padding: 8px 16px;
    border-radius: 10px;
  }
  .pill.red {
    background: rgba(153, 9, 0, 0.35);
    border-color: rgba(239, 68, 68, 0.55);
    color: #ffffff;
  }
  .bottom-row {
    position: relative;
    z-index: 2;
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding-top: 22px;
    border-top: 1px solid rgba(255,255,255,0.12);
    font-family: Consolas, "Cascadia Mono", monospace;
    font-size: 16px;
    color: #9ca3af;
    letter-spacing: 0.06em;
  }
  .watermark-h {
    position: absolute;
    right: 36px;
    top: 118px;
    width: 340px;
    height: 340px;
    opacity: 0.14;
    z-index: 1;
  }
</style>
</head>
<body>
  <div class="canvas">
    <div class="grid-bg"></div>
    <svg class="curves" viewBox="0 0 1200 630" fill="none">
      <path d="M -20 510 C 240 580, 420 120, 760 155 C 970 176, 1080 390, 1230 230" stroke="rgba(255,255,255,0.14)" stroke-width="1.6"/>
      <path d="M 80 420 C 360 280, 620 380, 880 265 C 1020 202, 1110 120, 1220 155" stroke="rgba(220,38,38,0.52)" stroke-width="2"/>
      <circle cx="880" cy="265" r="4.5" fill="#ef4444"/>
    </svg>
    <svg class="watermark-h" viewBox="0 0 200 200" fill="none">
      <path d="M 46 44 C 66 26, 82 36, 78 68 C 74 106, 70 144, 54 162 C 38 176, 22 162, 32 134 C 42 106, 68 96, 102 95 C 138 94, 170 72, 168 44 C 166 24, 146 28, 138 56 C 130 86, 128 128, 134 152 C 140 170, 158 170, 170 158" stroke="#ffffff" stroke-width="10" stroke-linecap="round" stroke-linejoin="round"/>
    </svg>

    <div class="top-row">
      <div class="brand">
        <div class="logo-box">
          <svg width="36" height="36" viewBox="0 0 200 200" fill="none">
            <path d="M 46 44 C 66 26, 82 36, 78 68 C 74 106, 70 144, 54 162 C 38 176, 22 162, 32 134 C 42 106, 68 96, 102 95 C 138 94, 170 72, 168 44 C 166 24, 146 28, 138 56 C 130 86, 128 128, 134 152 C 140 170, 158 170, 170 158" stroke="#0d0d0e" stroke-width="16" stroke-linecap="round" stroke-linejoin="round"/>
          </svg>
        </div>
        <span class="brand-name">HERACLES</span>
      </div>
      <div class="badge">v1.1.3 · GPL-3.0 · ARM64</div>
    </div>

    <div class="center">
      <div class="kicker">${kicker}</div>
      <div class="title">
        <div>${titleTop}</div>
        <div class="accent">${titleBottom}</div>
      </div>
      <div class="subtitle">${subtitle}</div>
      <div class="pills">
        ${pills.map((p, i) => `<span class="pill${i === 0 ? ' red' : ''}">${p}</span>`).join('')}
      </div>
    </div>

    <div class="bottom-row">
      <span>${footerLeft}</span>
      <span>${footerRight}</span>
    </div>
  </div>
</body>
</html>`;
}

const variants = [
  {
    file: 'og-cover.png',
    html: buildHtml({
      lang: 'en',
      kicker: 'OPEN SOURCE ANDROID AI AGENT',
      titleTop: 'Mobile AI Development',
      titleBottom: '& Execution Environment',
      subtitle: 'Pure Dart kernel, non-root Sandbox 2.0 (PRoot + Alpine + embedded Termux), BYOK cloud LLMs, and fail-closed guardrails.',
      pills: ['Android AI Agent', '59 Kernel Tools', 'PRoot + Termux', 'BYOK LLMs', 'Android 12+ Non-Root'],
      footerLeft: 'theohowie.github.io/Heracles/',
      footerRight: 'github.com/theohowie/Heracles',
    }),
  },
  {
    file: 'og-cover-zh.png',
    html: buildHtml({
      lang: 'zh-CN',
      kicker: '开源免费 · 免 ROOT · ANDROID AI 智能体',
      titleTop: 'Heracles 移动开发环境',
      titleBottom: '与手机端通用执行智能体',
      subtitle: '纯 Dart 内核、沙箱 2.0（PRoot + Alpine + 内嵌 Termux）、BYOK 云端大模型与三态参数门禁。',
      pills: ['Android AI Agent', '59 个内核工具', 'PRoot + Termux', 'BYOK 直连', '离线流式语音'],
      footerLeft: 'theohowie.github.io/Heracles/',
      footerRight: 'github.com/theohowie/Heracles',
    }),
  },
];

for (const v of variants) {
  const htmlPath = path.join(tmpDir, `${v.file}.html`);
  const outPath = path.join(publicDir, v.file);
  fs.writeFileSync(htmlPath, v.html, 'utf8');
  execFileSync(
    chromePath,
    [
      '--headless=new',
      '--disable-gpu',
      '--hide-scrollbars',
      '--window-size=1200,630',
      '--force-device-scale-factor=1',
      `--screenshot=${outPath}`,
      `file:///${htmlPath.replace(/\\/g, '/')}`,
    ],
    { stdio: 'pipe' }
  );
  const stat = fs.statSync(outPath);
  console.log(`Generated ${v.file} (${stat.size} bytes)`);
}

fs.rmSync(tmpDir, { recursive: true, force: true });
