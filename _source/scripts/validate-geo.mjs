import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const root = path.resolve(__dirname, '..', '..');
const baseUrl = 'https://theohowie.github.io/Heracles';
const errors = [];

// 1. Validate sitemap.xml locs exist on disk
const sitemap = fs.readFileSync(path.join(root, 'sitemap.xml'), 'utf8');
const locs = [...sitemap.matchAll(/<loc>(.*?)<\/loc>/g)].map((m) => m[1]);
for (const loc of locs) {
  if (!loc.startsWith(baseUrl)) {
    errors.push(`Bad loc prefix: ${loc}`);
    continue;
  }
  const rel = loc.slice(baseUrl.length).replace(/^\//, '');
  const target =
    rel === ''
      ? path.join(root, 'index.html')
      : rel.endsWith('/')
        ? path.join(root, rel, 'index.html')
        : path.join(root, rel);
  if (!fs.existsSync(target)) {
    errors.push(`Missing sitemap target: ${loc} -> ${target}`);
  }
}

// 2. Validate JSON-LD & relative links on all HTML pages
const htmlPages = [
  'index.html',
  'about/index.html',
  'architecture/index.html',
  'features/index.html',
  'docs/index.html',
  'compatibility/index.html',
  'security/index.html',
  'faq/index.html',
  'changelog/index.html',
];
const schemaReport = [];

for (const p of htmlPages) {
  const full = path.join(root, p);
  const html = fs.readFileSync(full, 'utf8');
  const scripts = [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)];
  if (scripts.length === 0) {
    errors.push(`No JSON-LD in ${p}`);
    continue;
  }
  const types = [];
  for (const s of scripts) {
    try {
      const obj = JSON.parse(s[1]);
      if (obj['@context'] !== 'https://schema.org') {
        errors.push(`Bad @context in ${p}`);
      }
      const graph = obj['@graph'] || [obj];
      for (const node of graph) {
        if (node['@type']) types.push(node['@type']);
        if (node.aggregateRating || node.review) {
          errors.push(`Fabricated rating/review in ${p}`);
        }
      }
    } catch (e) {
      errors.push(`Invalid JSON-LD in ${p}: ${e.message}`);
    }
  }
  schemaReport.push(`${p} -> [${types.join(', ')}]`);

  const hrefs = [...html.matchAll(/href="([^"]+)"/g)].map((m) => m[1]);
  const dir = path.dirname(full);
  for (const h of hrefs) {
    if (
      h.startsWith('http://') ||
      h.startsWith('https://') ||
      h.startsWith('#') ||
      h.startsWith('mailto:')
    ) {
      continue;
    }
    const clean = h.split('#')[0].split('?')[0];
    if (!clean) continue;
    let resolved = path.resolve(dir, clean);
    if (clean.endsWith('/')) resolved = path.join(resolved, 'index.html');
    if (!fs.existsSync(resolved)) {
      errors.push(`Broken relative link in ${p}: ${h} -> ${resolved}`);
    }
  }
}

// 3. Validate robots.txt rules
const robots = fs.readFileSync(path.join(root, 'robots.txt'), 'utf8');
for (const bot of [
  'Googlebot',
  'Bingbot',
  'OAI-SearchBot',
  'ChatGPT-User',
  'PerplexityBot',
  'GPTBot',
  'Google-Extended',
  'Bytespider',
  'CCBot',
]) {
  if (!robots.includes(`User-agent: ${bot}`)) {
    errors.push(`Missing bot in robots.txt: ${bot}`);
  }
}
if (!robots.includes('Disallow: /_source/')) {
  errors.push('Missing Disallow: /_source/ in robots.txt');
}

// 4. Validate Markdown docs
for (const md of [
  'llms.txt',
  'llms-full.txt',
  'docs/overview.md',
  'docs/architecture.md',
  'docs/features.md',
  'docs/faq.md',
]) {
  const txt = fs.readFileSync(path.join(root, md), 'utf8');
  if (!txt.includes('v1.3.0') || !txt.includes('2026-12-24')) {
    errors.push(`Missing version/date in ${md}`);
  }
}

console.log(`Sitemap URLs verified: ${locs.length}`);
console.log('Schema Report:\n  ' + schemaReport.join('\n  '));
if (errors.length) {
  console.error('ERRORS:\n  ' + errors.join('\n  '));
  process.exit(1);
} else {
  console.log('ALL VALIDATIONS PASSED!');
}
