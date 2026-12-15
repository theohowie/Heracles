import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, '../..');

const pages = [
  'index.html',
  'en/index.html',
  'features/index.html',
  'zh-cn/features/index.html',
  'architecture/index.html',
  'zh-cn/architecture/index.html',
  'docs/getting-started/index.html',
  'zh-cn/docs/getting-started/index.html',
  'faq/index.html',
  'zh-cn/faq/index.html',
  'changelog/index.html',
  'zh-cn/changelog/index.html',
  'privacy/index.html',
  'zh-cn/privacy/index.html',
];

const titles = new Set();
const descs = new Set();
const canonicals = new Set();
const errors = [];

for (const rel of pages) {
  const full = path.join(root, rel);
  if (!fs.existsSync(full)) {
    errors.push(`MISSING: ${rel}`);
    continue;
  }
  const html = fs.readFileSync(full, 'utf8');
  const title = (html.match(/<title>([^<]+)<\/title>/i) || [])[1];
  const desc = (html.match(/<meta\s+name="description"[\s\S]*?content="([^"]+)"/i) || [])[1];
  const canonical = (html.match(/<link\s+rel="canonical"\s+href="([^"]+)"/i) || [])[1];
  const ogImg = (html.match(/<meta\s+property="og:image"\s+content="([^"]+)"/i) || [])[1];
  const hreflangs = [...html.matchAll(/<link\s+rel="alternate"\s+hreflang="([^"]+)"\s+href="([^"]+)"/gi)];

  if (!title) errors.push(`${rel}: missing title`);
  else if (titles.has(title)) errors.push(`${rel}: duplicate title: ${title}`);
  else titles.add(title);

  if (!desc) errors.push(`${rel}: missing description`);
  else if (descs.has(desc)) errors.push(`${rel}: duplicate desc`);
  else descs.add(desc);

  if (!canonical || !canonical.startsWith('https://theohowie.github.io/Heracles/')) {
    errors.push(`${rel}: bad canonical ${canonical}`);
  } else if (canonicals.has(canonical)) {
    errors.push(`${rel}: duplicate canonical ${canonical}`);
  } else {
    canonicals.add(canonical);
  }

  if (!ogImg || !ogImg.includes('og-cover')) errors.push(`${rel}: bad og:image ${ogImg}`);
  if (hreflangs.length < 3) errors.push(`${rel}: missing hreflang set (found ${hreflangs.length})`);

  const ldMatches = [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/gi)];
  if (!ldMatches.length) errors.push(`${rel}: missing JSON-LD`);
  for (const m of ldMatches) {
    try {
      JSON.parse(m[1]);
    } catch (e) {
      errors.push(`${rel}: invalid JSON-LD: ${e.message}`);
    }
  }

  // Check local href/src paths
  const dir = path.dirname(full);
  const refs = [...html.matchAll(/(?:href|src)="([^"]+)"/gi)].map((m) => m[1]);
  for (const ref of refs) {
    if (
      !ref ||
      ref.startsWith('http') ||
      ref.startsWith('#') ||
      ref.startsWith('mailto:') ||
      ref.startsWith('data:')
    ) {
      continue;
    }
    let target;
    if (ref.startsWith('/Heracles/')) {
      target = path.join(root, ref.slice('/Heracles/'.length));
    } else if (ref.startsWith('./') || ref.startsWith('../')) {
      target = path.resolve(dir, ref);
    } else {
      continue;
    }
    const clean = target.split('#')[0].split('?')[0];
    const exists = fs.existsSync(clean) || fs.existsSync(path.join(clean, 'index.html'));
    if (!exists) errors.push(`${rel}: broken local ref -> ${ref}`);
  }
}

for (const f of [
  'sitemap.xml',
  'robots.txt',
  'google2daefe1288a3909b.html',
  '404.html',
  'zh-cn/index.html',
  'og-cover.png',
  'og-cover-zh.png',
  'analytics.js',
  'analytics-config.js',
]) {
  if (!fs.existsSync(path.join(root, f))) errors.push(`MISSING ROOT FILE: ${f}`);
}

console.log(`Checked pages: ${pages.length}`);
console.log(`Unique titles: ${titles.size} | Unique descriptions: ${descs.size} | Unique canonicals: ${canonicals.size}`);
if (errors.length) {
  console.error('ERRORS:\n' + errors.join('\n'));
  process.exit(1);
}
console.log('ALL SEO, JSON-LD & INTERNAL LINK CHECKS PASSED 100%!');
