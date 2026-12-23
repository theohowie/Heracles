import './styles.css';
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
import { Flip } from 'gsap/Flip';
import { CustomEase } from 'gsap/CustomEase';
import { ExpoScaleEase } from 'gsap/EasePack';
import { ScrollToPlugin } from 'gsap/ScrollToPlugin';
import Lenis from 'lenis';
import {
  I18N,
  HERO_CARDS,
  FEATURED_WORKS,
  BENTO_FEATURES,
  TOOLKIT_CARDS,
  GUIDE_STEPS,
  STATUS_CHANGELOG,
  STATUS_RUNS,
  STATUS_WORKS,
  STATUS_LIMITS,
  BUILD_MANIFEST,
  SPIRAL_SHOTS,
  ARCHITECTURE_ROWS,
  FAQ_ITEMS,
} from './data.js';

gsap.registerPlugin(ScrollTrigger, Flip, CustomEase, ExpoScaleEase, ScrollToPlugin);
gsap.config({ force3D: true });

const PAGE_LANG_ATTR = document.documentElement.getAttribute('data-page-lang');
const ASSET_BASE =
  document.querySelector('meta[name="heracles-asset-base"]')?.getAttribute('content') || './';
const resolveAsset = (p) => (p.startsWith('./') ? `${ASSET_BASE}${p.slice(2)}` : p);

let currentLang =
  PAGE_LANG_ATTR === 'en' || PAGE_LANG_ATTR === 'zh'
    ? PAGE_LANG_ATTR
    : localStorage.getItem('heracles_lang') === 'en'
      ? 'en'
      : 'zh';
let currentTheme = localStorage.getItem('heracles_theme') === 'dark' ? 'dark' : 'light';
let lenisInstance = null;
let ctaTl = null;
let aboutTl = null;
let aboutHighlightTween = null;
let archTriggers = [];
let lastFeaturedProgress = 0;
let activeLightboxIdx = 0;

/* ==========================================================================
   Translation Lookup
   ========================================================================== */
function t(path) {
  const parts = path.split('.');
  let cur = I18N[currentLang];
  for (const p of parts) {
    if (cur == null) return '';
    cur = cur[p];
  }
  return cur ?? '';
}

function applyStaticI18n() {
  document.documentElement.lang = currentLang === 'zh' ? 'zh-CN' : 'en';
  document.title = t('pageTitle');

  document.querySelectorAll('[data-i18n]').forEach((el) => {
    const key = el.getAttribute('data-i18n');
    const val = t(key);
    if (typeof val === 'string') {
      el.textContent = val;
    }
  });

  document.querySelectorAll('.lang-btn').forEach((btn) => {
    const isActive = btn.getAttribute('data-lang') === currentLang;
    btn.classList.toggle('bg-black', isActive);
    btn.classList.toggle('text-white', isActive);
    btn.classList.toggle('bg-white', !isActive);
    btn.classList.toggle('text-gray-500', !isActive);
  });
}

/* ==========================================================================
   Dynamic Section Renderers
   ========================================================================== */
function renderHeroText() {
  const titleEl = document.getElementById('hero-title');
  const subEl = document.getElementById('hero-subtitle');
  titleEl.innerHTML = `<span class="block">${t('hero.line1')}</span><span class="block">${t('hero.line2')}</span>`;
  subEl.textContent = t('hero.subtitle');
}

function renderHeroCards(initial = false) {
  const container = document.getElementById('hero-cards-container');
  if (initial) {
    container.innerHTML = HERO_CARDS.map(
      (card) => `
        <div class="stacked-card" data-card-id="${card.id}">
          <div
            class="stacked-card-inner"
            style="background-color: ${card.color}; color: ${card.textColor};"
          >
            <div class="w-full flex items-center justify-between opacity-85">
              ${card.icon}
              <span class="text-[9px] sm:text-[10px] font-mono tracking-widest">${card.tag}</span>
            </div>
            <div>
              <div class="card-title text-xs sm:text-sm md:text-base font-bold tracking-wider uppercase leading-tight">${card.title[currentLang]}</div>
              <div class="card-subtitle text-[9px] sm:text-[11px] opacity-80 mt-0.5 truncate">${card.subtitle[currentLang]}</div>
            </div>
          </div>
        </div>
      `
    ).join('');
  } else {
    HERO_CARDS.forEach((card) => {
      const el = document.querySelector(`.stacked-card[data-card-id="${card.id}"]`);
      if (!el) return;
      const titleEl = el.querySelector('.card-title');
      const subEl = el.querySelector('.card-subtitle');
      if (titleEl) titleEl.textContent = card.title[currentLang];
      if (subEl) subEl.textContent = card.subtitle[currentLang];
    });
  }
}

function renderAboutContent() {
  const headlineEl = document.getElementById('about-headline');
  const parts = t('about.headlineParts');
  headlineEl.innerHTML = parts
    .map((p) => (p.highlight ? `<span class="text-highlight">${p.text}</span>` : p.text))
    .join('');

  const paraEl = document.getElementById('about-paragraphs');
  paraEl.innerHTML = t('about.paragraphs')
    .map((text) => `<p class="line-fade">${text}</p>`)
    .join('');

  const badgeEl = document.getElementById('about-badges');
  badgeEl.innerHTML = t('about.badges')
    .map(
      (b) =>
        `<span class="fade-in border border-gray-200 px-3 py-1 text-xs font-mono tracking-wider text-gray-600">${b}</span>`
    )
    .join('');
}

/* Large Image-4-style Featured Screen Cards (2 side-by-side real screens + bold bottom title) */
function renderFeaturedWorks(initial = false) {
  const layer = document.getElementById('featured-orbit-layer');
  const hint = t('features.cardHint');
  if (initial) {
    layer.innerHTML = FEATURED_WORKS.map((item) => {
      const idx1 = Math.max(0, SPIRAL_SHOTS.findIndex((s) => s.src === item.shot));
      const idx2 = Math.max(0, SPIRAL_SHOTS.findIndex((s) => s.src === item.shot2));
      return `
        <article
          class="featured-item ${item.pattern} flex flex-col justify-between p-5 sm:p-7 group"
          data-shot-index="${idx1}"
          role="button"
          tabindex="0"
        >
          <div class="flex-1 flex items-center justify-center gap-4 sm:gap-6 min-h-0 py-1">
            <div
              class="feat-shot-trigger h-full max-h-[380px] sm:max-h-[440px] aspect-[9/19.5] rounded-2xl overflow-hidden border-2 border-black/15 shadow-2xl bg-white transition-transform duration-300 hover:-translate-y-1.5 hover:border-[#990900] cursor-zoom-in"
              data-shot-index="${idx1}"
            >
              <img
                src="${resolveAsset(item.shot)}"
                alt="${item.title[currentLang]}"
                loading="lazy"
                decoding="async"
                class="w-full h-full object-cover object-top"
              />
            </div>
            <div
              class="feat-shot-trigger hidden sm:block h-[90%] max-h-[405px] aspect-[9/19.5] rounded-2xl overflow-hidden border-2 border-black/15 shadow-xl bg-white translate-y-3 transition-transform duration-300 hover:translate-y-1 hover:border-[#990900] cursor-zoom-in"
              data-shot-index="${idx2}"
            >
              <img
                src="${resolveAsset(item.shot2)}"
                alt="${item.title[currentLang]}"
                loading="lazy"
                decoding="async"
                class="w-full h-full object-cover object-top"
              />
            </div>
          </div>

          <div class="pt-4 flex items-end justify-between gap-4 ${item.darkText ? 'text-black' : 'text-white'}">
            <h3 class="feat-title text-xl sm:text-2xl font-bold tracking-tight leading-none">
              ${item.title[currentLang]}
            </h3>
            <span class="feat-hint text-[11px] font-mono shrink-0 border ${item.darkText ? 'border-black/25' : 'border-white/35'} px-2.5 py-0.5 opacity-80 group-hover:opacity-100 transition-opacity">
              ${hint}
            </span>
          </div>
        </article>
      `;
    }).join('');

    layer.querySelectorAll('.feat-shot-trigger').forEach((shotEl) => {
      shotEl.addEventListener('click', (e) => {
        e.stopPropagation();
        const idx = Number(shotEl.getAttribute('data-shot-index') || 0);
        openLightbox(idx);
      });
    });

    layer.querySelectorAll('.featured-item').forEach((card) => {
      card.addEventListener('click', () => {
        const idx = Number(card.getAttribute('data-shot-index') || 0);
        openLightbox(idx);
      });
    });
  } else {
    const cards = layer.querySelectorAll('.featured-item');
    cards.forEach((card, i) => {
      const item = FEATURED_WORKS[i];
      if (!item) return;
      card.querySelector('.feat-title').textContent = item.title[currentLang];
      card.querySelector('.feat-hint').textContent = hint;
      card.querySelectorAll('img').forEach((img) => {
        img.alt = item.title[currentLang];
      });
    });
  }
}

function renderBentoFeatures() {
  const grid = document.getElementById('bento-grid');
  const spanClass = {
    4: 'md:col-span-4',
    3: 'md:col-span-3',
    2: 'md:col-span-2',
  };

  grid.innerHTML = BENTO_FEATURES.map((f, idx) => {
    const isInk = f.tone === 'ink';
    const isMark = f.tone === 'mark';
    const baseStyle = isInk
      ? 'bg-[#111111] text-white border-[#111111]'
      : isMark
        ? 'bg-[#faf9f7] text-black border-gray-300'
        : 'bg-white text-black border-gray-200 hover:border-gray-400';

    return `
      <article
        class="bento-card ${spanClass[f.span] || 'md:col-span-2'} ${baseStyle} border rounded-2xl p-6 flex flex-col justify-between gap-5"
        data-tone="${f.tone || 'light'}"
      >
        <div>
          <div class="flex items-center justify-between mb-3">
            <span class="text-[11px] font-mono ${isInk ? 'text-gray-400' : 'text-gray-400'}">
              ${String(idx + 1).padStart(2, '0')}
            </span>
            ${isMark ? '<span class="w-2 h-2 rounded-full bg-[#990900]"></span>' : ''}
          </div>
          <h3 class="text-base md:text-lg font-bold leading-snug tracking-tight">
            ${f.title[currentLang]}
          </h3>
          <p class="mt-2.5 text-sm leading-relaxed ${isInk ? 'text-gray-300' : 'text-gray-600'}">
            ${f.desc[currentLang]}
          </p>
          ${
            f.code
              ? `<div class="mt-4 pt-3 border-t border-white/15 font-mono text-xs text-gray-300 space-y-1">
                  ${f.code.map((line) => `<div>${line}</div>`).join('')}
                </div>`
              : ''
          }
        </div>
        <div class="pt-3 border-t ${isInk ? 'border-white/10 text-gray-400' : 'border-gray-100 text-gray-400'} text-[11px] font-mono">
          ${f.spec[currentLang]}
        </div>
      </article>
    `;
  }).join('');

  // Bind cursor-tracking misty lavender glow on every Bento card
  grid.querySelectorAll('.bento-card').forEach((card) => {
    card.addEventListener('pointermove', (e) => {
      const rect = card.getBoundingClientRect();
      card.style.setProperty('--mx', `${e.clientX - rect.left}px`);
      card.style.setProperty('--my', `${e.clientY - rect.top}px`);
    });
  });
}

function renderSpiralCards(initial = false) {
  const container = document.getElementById('spiral-content');
  if (initial) {
    container.innerHTML = TOOLKIT_CARDS.map((tool, idx) => {
      // 5 misty lavender -> 5 misty peach/orange -> 5 misty sage/green
      const mistClass =
        idx < 5 ? 'mist-lavender' : idx < 10 ? 'mist-peach' : 'mist-sage';
      const dotColor =
        idx < 5 ? 'bg-violet-500' : idx < 10 ? 'bg-orange-500' : 'bg-emerald-600';

      return `
        <div class="anim-card ${mistClass} p-5 sm:p-6 flex flex-col justify-between select-none">
          <div class="flex items-center justify-between">
            <span class="text-xs font-mono font-semibold opacity-60">${tool.index}</span>
            <span class="text-[10px] font-mono tracking-[0.2em] bg-white/65 backdrop-blur-sm border border-black/10 px-2.5 py-0.5 rounded-full">
              ${tool.cat}
            </span>
          </div>

          <div class="my-3">
            <div class="text-2xl sm:text-[26px] font-mono font-bold tracking-tight leading-tight break-all">
              ${tool.name}
            </div>
            <div class="tool-title text-sm sm:text-base font-bold mt-1.5 opacity-90">
              ${tool.title[currentLang]}
            </div>
          </div>

          <div class="bg-white/65 backdrop-blur-sm border border-black/10 rounded-xl p-3 font-mono text-[11px] leading-relaxed space-y-1 shadow-sm">
            <div class="opacity-55">$ heracles.${tool.name}()</div>
            <div class="font-medium truncate">→ ${tool.sig}</div>
            <div class="flex items-center gap-1.5 opacity-70 pt-0.5">
              <span class="w-1.5 h-1.5 rounded-full ${dotColor}"></span>
              <span>schema_ok · guarded</span>
            </div>
          </div>

          <div class="pt-3 border-t border-black/10">
            <p class="tool-desc text-xs opacity-75 leading-relaxed">${tool.desc[currentLang]}</p>
          </div>
        </div>
      `;
    }).join('');
  } else {
    container.querySelectorAll('.anim-card').forEach((card, idx) => {
      const tool = TOOLKIT_CARDS[idx];
      if (!tool) return;
      const titleEl = card.querySelector('.tool-title');
      const descEl = card.querySelector('.tool-desc');
      if (titleEl) titleEl.textContent = tool.title[currentLang];
      if (descEl) descEl.textContent = tool.desc[currentLang];
    });
  }
}

function renderGalleryGrid() {
  const grid = document.getElementById('gallery-grid');
  grid.innerHTML = SPIRAL_SHOTS.map(
    (shot, idx) => `
      <button
        type="button"
        class="gallery-card text-left group border border-gray-200 hover:border-black transition-colors p-3 bg-white flex flex-col gap-2.5"
        data-shot-index="${idx}"
      >
        <div class="aspect-[9/19.5] w-full overflow-hidden rounded-xl border border-gray-100 bg-gray-50">
          <img
            src="${resolveAsset(shot.src)}"
            alt="${shot.title[currentLang]}"
            loading="lazy"
            decoding="async"
            class="w-full h-full object-cover object-top transition-transform duration-300 group-hover:scale-[1.03]"
          />
        </div>
        <div>
          <div class="flex items-center justify-between text-[10px] font-mono text-gray-400">
            <span>${String(idx + 1).padStart(2, '0')} / ${SPIRAL_SHOTS.length}</span>
            <span class="group-hover:text-[#990900] transition-colors">${t('lightbox.inspectBtn')} ↗</span>
          </div>
          <div class="text-sm font-medium text-black mt-0.5">${shot.title[currentLang]}</div>
          <div class="text-xs text-gray-500 mt-0.5 line-clamp-2">${shot.desc[currentLang]}</div>
        </div>
      </button>
    `
  ).join('');

  grid.querySelectorAll('.gallery-card').forEach((btn) => {
    btn.addEventListener('click', () => {
      const idx = Number(btn.getAttribute('data-shot-index') || 0);
      closeGallery();
      openLightbox(idx);
    });
  });
}

function renderGuideSteps() {
  const container = document.getElementById('guide-steps');
  if (!container) return;
  container.innerHTML = GUIDE_STEPS.map((step) => {
    const shotIdx = SPIRAL_SHOTS.findIndex((s) => s.src === step.shot);
    const safeIdx = shotIdx >= 0 ? shotIdx : 0;
    return `
      <article class="guide-card border border-gray-200 rounded-2xl p-6 sm:p-7 bg-white flex flex-col sm:flex-row gap-6 justify-between hover:border-gray-400 transition-colors">
        <div class="flex-1 flex flex-col justify-between gap-4">
          <div>
            <div class="flex items-center gap-3 mb-3">
              <span class="text-2xl font-display font-bold text-gray-200 leading-none">${step.index}</span>
              <span class="border border-gray-300 px-2.5 py-0.5 text-[10px] font-mono tracking-[0.18em] text-gray-600">
                ${step.tag[currentLang]}
              </span>
            </div>
            <h3 class="text-lg md:text-xl font-bold text-black tracking-tight">
              ${step.title[currentLang]}
            </h3>
            <p class="mt-2.5 text-sm text-[#363636] leading-relaxed">
              ${step.desc[currentLang]}
            </p>
          </div>
          <ul class="space-y-1.5 text-xs text-gray-500 pt-2 border-t border-gray-100">
            ${step.tips[currentLang]
              .map(
                (tip) => `
                <li class="flex items-start gap-2">
                  <span class="mt-1.5 w-1 h-1 bg-[#990900] shrink-0"></span>
                  <span>${tip}</span>
                </li>`
              )
              .join('')}
          </ul>
        </div>

        <button
          type="button"
          class="guide-shot-btn shrink-0 self-center sm:self-auto w-[120px] sm:w-[132px] aspect-[9/19.5] rounded-xl overflow-hidden border border-gray-200 shadow-md bg-gray-50 cursor-zoom-in group"
          data-shot-index="${safeIdx}"
        >
          <img
            src="${resolveAsset(step.shot)}"
            alt="${step.title[currentLang]}"
            loading="lazy"
            decoding="async"
            class="w-full h-full object-cover object-top transition-transform duration-300 group-hover:scale-[1.04]"
          />
        </button>
      </article>
    `;
  }).join('');

  container.querySelectorAll('.guide-shot-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
      openLightbox(Number(btn.getAttribute('data-shot-index') || 0));
    });
  });

  // Bind cursor-tracking misty peach/orange glow on every Guide card
  container.querySelectorAll('.guide-card').forEach((card) => {
    card.addEventListener('pointermove', (e) => {
      const rect = card.getBoundingClientRect();
      card.style.setProperty('--mx', `${e.clientX - rect.left}px`);
      card.style.setProperty('--my', `${e.clientY - rect.top}px`);
    });
  });
}

function bindArchitectureAnimations() {
  archTriggers.forEach((st) => st.kill());
  archTriggers = [];

  gsap.utils.toArray('.exp-entry').forEach((entry) => {
    const indexEl = entry.querySelector('.exp-index');
    const leftMeta = entry.querySelectorAll('.exp-left-stagger');
    const rightItems = entry.querySelectorAll('.exp-right-stagger');

    const tl = gsap.timeline({
      scrollTrigger: {
        trigger: entry,
        start: 'top 92%',
        end: 'bottom 8%',
        scrub: 1.0,
      },
    });

    // Phase 1: Staggered fade-in entrance (not all at once!)
    tl.fromTo(
      indexEl,
      { opacity: 0, x: -38, y: 18 },
      { opacity: 1, x: 0, y: 0, duration: 0.24, ease: 'power2.out' },
      0
    )
      .fromTo(
        leftMeta,
        { opacity: 0, y: 34 },
        { opacity: 1, y: 0, duration: 0.24, stagger: 0.04, ease: 'power2.out' },
        0.04
      )
      .fromTo(
        rightItems,
        { opacity: 0, y: 32 },
        { opacity: 1, y: 0, duration: 0.26, stagger: 0.045, ease: 'power2.out' },
        0.08
      )
      // Phase 2: Hold crisp & readable in viewport center
      .to(entry, { duration: 0.34 })
      // Phase 3: Smooth fade-out exit as row leaves the top of viewport
      .to(
        indexEl,
        { opacity: 0, x: -24, y: -24, duration: 0.24, ease: 'power2.in' },
        0.74
      )
      .to(
        [...leftMeta, ...rightItems],
        { opacity: 0, y: -32, duration: 0.24, stagger: 0.02, ease: 'power2.in' },
        0.75
      );

    if (tl.scrollTrigger) archTriggers.push(tl.scrollTrigger);
  });
}

function renderArchitecture() {
  const list = document.getElementById('architecture-list');
  list.innerHTML = ARCHITECTURE_ROWS.map(
    (row) => `
      <article class="exp-entry grid grid-cols-1 md:grid-cols-12 gap-8 md:gap-12 border-t border-gray-200 py-16 md:py-24">
        <div class="md:col-span-5 flex flex-col justify-between gap-6">
          <div>
            <div class="exp-index text-7xl md:text-8xl font-bold text-gray-100 leading-none select-none font-display">
              ${row.index}
            </div>
            <div class="exp-left-stagger mt-4">
              <span class="inline-block border border-gray-300 px-3 py-1 text-[11px] font-mono tracking-[0.18em] text-gray-600">
                ${row.pill[currentLang]}
              </span>
            </div>
            <h3 class="exp-left-stagger mt-4 text-2xl md:text-3xl font-display font-medium text-black tracking-tight">
              ${row.title[currentLang]}
            </h3>
            <p class="exp-left-stagger mt-1.5 text-sm text-gray-500">${row.subtitle[currentLang]}</p>
          </div>
        </div>

        <div class="md:col-span-7 flex flex-col justify-between gap-6">
          <p class="exp-right-stagger text-base md:text-lg text-[#363636] leading-relaxed">
            ${row.summary[currentLang]}
          </p>

          <ul class="space-y-2.5 text-sm md:text-base text-gray-600">
            ${row.bullets[currentLang]
              .map(
                (b) => `
                <li class="exp-right-stagger flex items-start gap-3">
                  <span class="mt-2 w-1.5 h-1.5 bg-[#990900] shrink-0"></span>
                  <span>${b}</span>
                </li>`
              )
              .join('')}
          </ul>

          <div class="exp-right-stagger flex flex-wrap gap-2 pt-1">
            ${row.tech
              .map(
                (tech) =>
                  `<span class="border border-gray-200 px-2.5 py-1 text-[11px] font-mono text-gray-500">${tech}</span>`
              )
              .join('')}
          </div>

          <div class="exp-right-stagger pt-2">
            <a
              href="${row.linkUrl}"
              target="_blank"
              rel="noopener noreferrer"
              class="inline-block text-xs font-mono tracking-[0.16em] text-black underline underline-offset-4 hover:text-[#990900] transition-colors"
            >
              ${row.linkLabel[currentLang]}
            </a>
          </div>
        </div>
      </article>
    `
  ).join('');
}

function renderStatusSection() {
  const container = document.getElementById('status-content');
  if (!container) return;

  container.innerHTML = `
    <!-- Card 1: v1.0.9 Changelog -->
    <article class="status-card status-card-neutral border border-gray-200 rounded-2xl p-6 sm:p-8 bg-white">
      <div class="flex items-center justify-between mb-6 pb-4 border-b border-gray-100">
        <div class="flex items-center gap-2.5">
          <span class="w-2 h-2 rounded-full bg-[#990900]"></span>
          <h3 class="text-sm sm:text-base font-bold text-black">${t('status.changelogTitle')}</h3>
        </div>
        <span class="text-xs font-mono text-gray-400">0${STATUS_CHANGELOG.length}</span>
      </div>
      <div class="grid grid-cols-1 md:grid-cols-2 gap-x-10 gap-y-4">
        ${STATUS_CHANGELOG.map(
          (item, i) => `
          <div class="flex items-start gap-3 text-sm text-[#363636] leading-relaxed">
            <span class="text-xs font-mono text-gray-400 shrink-0 mt-0.5">0${i + 1}</span>
            <span>${item[currentLang]}</span>
          </div>`
        ).join('')}
      </div>
    </article>

    <!-- Card 2: Recent Verification Runs -->
    <article class="status-card status-card-neutral border border-gray-200 rounded-2xl p-6 sm:p-8 bg-white">
      <div class="flex items-center justify-between mb-5 pb-3 border-b border-gray-100">
        <h3 class="text-sm sm:text-base font-bold text-black">${t('status.runsTitle')}</h3>
        <span class="text-xs font-mono text-gray-400">LOG</span>
      </div>
      <div class="divide-y divide-gray-100">
        ${STATUS_RUNS.map(
          (r) => `
          <div class="py-3 flex flex-col sm:flex-row sm:items-center justify-between gap-2 text-xs sm:text-sm">
            <div class="flex items-start sm:items-center gap-4">
              <span class="font-mono text-gray-400 shrink-0">${r.date}</span>
              <span class="text-[#363636]">${r.text[currentLang]}</span>
            </div>
            <span class="self-start sm:self-auto shrink-0 font-mono text-[11px] px-2.5 py-0.5 rounded-full border border-emerald-200 bg-emerald-50 text-emerald-700">
              ${r.tag[currentLang]}
            </span>
          </div>`
        ).join('')}
      </div>
    </article>

    <!-- Row 3: Verified vs Not Yet Verified -->
    <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
      <article class="status-card status-card-works border border-gray-200 rounded-2xl p-6 sm:p-8 bg-white flex flex-col justify-between gap-6">
        <div>
          <div class="flex items-center justify-between mb-5 pb-3 border-b border-gray-100">
            <h3 class="text-sm sm:text-base font-bold text-emerald-700">✓ ${t('status.worksTitle')}</h3>
            <span class="text-xs font-mono text-gray-400">${STATUS_WORKS.length}</span>
          </div>
          <ul class="space-y-2.5 text-xs sm:text-sm text-[#363636] leading-relaxed">
            ${STATUS_WORKS.map(
              (item) => `
              <li class="flex items-start gap-2.5">
                <span class="text-emerald-600 font-bold shrink-0">✓</span>
                <span>${item[currentLang]}</span>
              </li>`
            ).join('')}
          </ul>
        </div>
        <p class="text-xs text-gray-400 pt-3 border-t border-gray-100">${t('status.worksNote')}</p>
      </article>

      <article class="status-card status-card-limits border border-gray-200 rounded-2xl p-6 sm:p-8 bg-white flex flex-col justify-between gap-6">
        <div>
          <div class="flex items-center justify-between mb-5 pb-3 border-b border-gray-100">
            <h3 class="text-sm sm:text-base font-bold text-amber-700">△ ${t('status.limitsTitle')}</h3>
            <span class="text-xs font-mono text-gray-400">${STATUS_LIMITS.length}</span>
          </div>
          <ul class="space-y-2.5 text-xs sm:text-sm text-[#363636] leading-relaxed">
            ${STATUS_LIMITS.map(
              (item) => `
              <li class="flex items-start gap-2.5">
                <span class="text-amber-600 font-bold shrink-0">△</span>
                <span>${item[currentLang]}</span>
              </li>`
            ).join('')}
          </ul>
        </div>
        <p class="text-xs text-gray-400 pt-3 border-t border-gray-100">${t('status.limitsNote')}</p>
      </article>
    </div>
  `;

  container.querySelectorAll('.status-card').forEach((card) => {
    card.addEventListener('pointermove', (e) => {
      const rect = card.getBoundingClientRect();
      card.style.setProperty('--mx', `${e.clientX - rect.left}px`);
      card.style.setProperty('--my', `${e.clientY - rect.top}px`);
    });
  });
}

function renderManifestRows() {
  const container = document.getElementById('manifest-rows');
  if (!container) return;
  container.innerHTML = BUILD_MANIFEST.map(
    (row) => `
      <div class="manifest-row py-3 flex items-center justify-between gap-4">
        <span class="text-gray-400">${row.key[currentLang]}</span>
        <span class="font-mono text-white text-right">${row.val}</span>
      </div>
    `
  ).join('');
}

function renderFaq() {
  const list = document.getElementById('faq-list');
  list.innerHTML = FAQ_ITEMS.map(
    (item, idx) => `
      <div class="faq-item border-t border-gray-200" data-open="${idx === 0 ? 'true' : 'false'}">
        <button
          type="button"
          class="faq-trigger w-full py-7 md:py-9 flex items-start md:items-center justify-between gap-6 text-left group"
          aria-expanded="${idx === 0 ? 'true' : 'false'}"
        >
          <div class="flex items-baseline gap-5 md:gap-8">
            <span class="text-xs font-mono text-gray-400 shrink-0">${item.index}</span>
            <span class="text-lg md:text-xl font-medium text-black group-hover:text-[#990900] transition-colors">
              ${item.q[currentLang]}
            </span>
          </div>
          <span class="faq-icon text-2xl font-light text-gray-400 leading-none shrink-0 select-none">+</span>
        </button>

        <div class="faq-panel">
          <div class="faq-panel-inner">
            <p class="pb-8 pl-9 md:pl-14 pr-4 md:pr-16 text-sm md:text-base text-[#363636] leading-relaxed max-w-4xl">
              ${item.a[currentLang]}
            </p>
          </div>
        </div>
      </div>
    `
  ).join('');

  list.querySelectorAll('.faq-trigger').forEach((btn) => {
    btn.addEventListener('click', () => {
      const item = btn.closest('.faq-item');
      const isOpen = item.getAttribute('data-open') === 'true';
      item.setAttribute('data-open', isOpen ? 'false' : 'true');
      btn.setAttribute('aria-expanded', isOpen ? 'false' : 'true');
      setTimeout(() => ScrollTrigger.refresh(), 360);
    });
  });
}

/* ==========================================================================
   Lightbox & Static Gallery Controls
   ========================================================================== */
function updateLightboxView() {
  const shot = SPIRAL_SHOTS[activeLightboxIdx];
  if (!shot) return;
  document.getElementById('lightbox-img').src = resolveAsset(shot.src);
  document.getElementById('lightbox-img').alt = shot.title[currentLang];
  document.getElementById('lightbox-counter').textContent = `${String(activeLightboxIdx + 1).padStart(2, '0')} / ${SPIRAL_SHOTS.length}`;
  document.getElementById('lightbox-title').textContent = shot.title[currentLang];
  document.getElementById('lightbox-desc').textContent = shot.desc[currentLang];
}

function openLightbox(index) {
  activeLightboxIdx = ((index % SPIRAL_SHOTS.length) + SPIRAL_SHOTS.length) % SPIRAL_SHOTS.length;
  updateLightboxView();
  const modal = document.getElementById('lightbox-modal');
  modal.classList.remove('hidden');
  document.body.style.overflow = 'hidden';
  lenisInstance?.stop();
}

function closeLightbox() {
  const modal = document.getElementById('lightbox-modal');
  modal.classList.add('hidden');
  const galleryOpen = !document.getElementById('gallery-modal').classList.contains('hidden');
  if (!galleryOpen) {
    document.body.style.overflow = '';
    lenisInstance?.start();
  }
}

function openGallery() {
  renderGalleryGrid();
  const modal = document.getElementById('gallery-modal');
  modal.classList.remove('hidden');
  document.body.style.overflow = 'hidden';
  lenisInstance?.stop();
}

function closeGallery() {
  const modal = document.getElementById('gallery-modal');
  modal.classList.add('hidden');
  document.body.style.overflow = '';
  lenisInstance?.start();
}

/* ==========================================================================
   Text Splitters
   ========================================================================== */
function splitWords(element) {
  const words = [];
  const walk = (node) => {
    if (node.nodeType === Node.TEXT_NODE) {
      const text = node.textContent;
      if (!text.trim()) return;
      const frag = document.createDocumentFragment();
      const tokens = text.split(/(\s+)/);
      tokens.forEach((tok) => {
        if (!tok) return;
        if (/^\s+$/.test(tok)) {
          frag.appendChild(document.createTextNode(tok));
        } else {
          const mask = document.createElement('span');
          mask.className = 'word-mask';
          const inner = document.createElement('span');
          inner.className = 'word-inner';
          inner.textContent = tok;
          mask.appendChild(inner);
          frag.appendChild(mask);
          words.push(inner);
        }
      });
      node.parentNode.replaceChild(frag, node);
    } else if (node.nodeType === Node.ELEMENT_NODE) {
      Array.from(node.childNodes).forEach(walk);
    }
  };
  walk(element);
  return words;
}

function splitChars(element) {
  const text = element.textContent.trim();
  element.textContent = '';
  const chars = [];
  const tokens = text.split(/(\s+)/);
  tokens.forEach((tok) => {
    if (!tok) return;
    if (/^\s+$/.test(tok)) {
      element.appendChild(document.createTextNode(' '));
    } else if (/^[A-Za-z0-9.,!?;:'"()\-]+$/.test(tok)) {
      const wordWrap = document.createElement('span');
      wordWrap.className = 'inline-block whitespace-nowrap';
      for (const ch of tok) {
        const span = document.createElement('span');
        span.className = 'cta-char';
        span.textContent = ch;
        wordWrap.appendChild(span);
        chars.push(span);
      }
      element.appendChild(wordWrap);
    } else {
      for (const ch of tok) {
        const span = document.createElement('span');
        span.className = 'cta-char';
        span.textContent = ch;
        element.appendChild(span);
        chars.push(span);
      }
    }
  });
  return chars;
}

function syncFeaturedCta(progress) {
  const ctaBox = document.getElementById('featured-content');
  const extras = document.querySelectorAll('#featured-content .cta-extra');

  // Keep top-left "精选界面" heading permanently visible!
  // Stage 1 (0.73 -> 0.88): Reveal container & scrub ONLY the headline characters from gray to pure black
  if (ctaBox) {
    const boxOpacity = gsap.utils.clamp(0, 1, (progress - 0.73) / 0.04);
    gsap.set(ctaBox, {
      opacity: boxOpacity,
      pointerEvents: progress >= 0.9 ? 'auto' : 'none',
    });
  }

  const charProgress = gsap.utils.clamp(0, 1, (progress - 0.74) / 0.14);
  ctaTl?.progress(charProgress);

  // Stage 2 (0.89 -> 0.98): ONLY AFTER all headline characters have turned black, pop in eyebrow, subtitle & buttons
  const extraProgress = gsap.utils.clamp(0, 1, (progress - 0.89) / 0.09);
  const eased = gsap.parseEase('back.out(1.4)')(extraProgress);
  extras.forEach((el, idx) => {
    const localP = gsap.utils.clamp(0, 1, (extraProgress - idx * 0.12) / 0.76);
    const localEase = gsap.parseEase('power3.out')(localP);
    gsap.set(el, {
      opacity: localEase,
      y: (1 - eased) * 26,
      scale: 0.96 + localEase * 0.04,
    });
  });
}

function applyTheme(theme) {
  currentTheme = theme;
  const isDark = theme === 'dark';
  document.documentElement.classList.toggle('dark', isDark);
  localStorage.setItem('heracles_theme', theme);
  document.getElementById('icon-sun')?.classList.toggle('hidden', isDark);
  document.getElementById('icon-moon')?.classList.toggle('hidden', !isDark);

  // Sync CTA scrubbed character target color (white in dark mode, black in light mode)
  if (document.getElementById('featured-cta-text')) {
    rebuildCtaChars();
  }
}

function toggleThemeWithRipple(e) {
  const nextTheme = currentTheme === 'dark' ? 'light' : 'dark';
  const btn = document.getElementById('theme-toggle');
  const rect = btn?.getBoundingClientRect();
  const x = rect ? rect.left + rect.width / 2 : e.clientX;
  const y = rect ? rect.top + rect.height / 2 : e.clientY;
  const endRadius = Math.hypot(
    Math.max(x, window.innerWidth - x),
    Math.max(y, window.innerHeight - y)
  );

  if (!document.startViewTransition) {
    applyTheme(nextTheme);
    return;
  }

  const transition = document.startViewTransition(() => {
    applyTheme(nextTheme);
  });

  transition.ready.then(() => {
    document.documentElement.animate(
      {
        clipPath: [
          `circle(0px at ${x}px ${y}px)`,
          `circle(${endRadius}px at ${x}px ${y}px)`,
        ],
      },
      {
        duration: 560,
        easing: 'cubic-bezier(0.22, 1, 0.36, 1)',
        pseudoElement: '::view-transition-new(root)',
      }
    );
  });
}

function rebuildCtaChars() {
  const ctaEl = document.getElementById('featured-cta-text');
  ctaEl.textContent = t('features.ctaText');
  const ctaChars = splitChars(ctaEl);
  const startColor = currentTheme === 'dark' ? '#3f3f46' : '#d1d5db';
  const endColor = currentTheme === 'dark' ? '#f4f4f6' : '#000000';
  gsap.set(ctaChars, { opacity: 0.14, color: startColor });

  ctaTl?.kill();
  ctaTl = gsap.timeline({ paused: true });
  ctaTl.to(ctaChars, {
    opacity: 1,
    color: endColor,
    ease: 'power4.out',
    stagger: 0.03,
    duration: 0.5,
  });

  syncFeaturedCta(lastFeaturedProgress);
}

/* ==========================================================================
   Exact Arc Fan Math (Kt) & Tight Large-Card Orbital Arc Math (Ct)
   ========================================================================== */
function computeHeroArcPositions(totalItems) {
  const containerWidth =
    window.innerWidth < 640
      ? Math.min(window.innerWidth - 68, 310)
      : window.innerWidth < 1024
        ? 580
        : 800;
  const spacing = containerWidth / totalItems;
  const arcHeight = window.innerWidth < 640 ? 28 : 62;
  const irregulars = window.innerWidth < 640 ? [0, 0, 0, 2, -4, -6] : [0, 0, 0, 4, -8, -12];
  const tiltAdjust = window.innerWidth < 640 ? 4.5 : 7;
  const center = (totalItems - 1) / 2;

  return Array.from({ length: totalItems }, (_, i) => {
    const x = (i - center) * spacing;
    const y = arcHeight * Math.sin((Math.PI / (totalItems - 1)) * i);
    const tilt = (i - center) * tiltAdjust;
    const top = arcHeight - y + (irregulars[i] ?? 0);
    return { x, top, tilt };
  });
}

/* Tight spacing matching Image 4 (~95-110px gap); all 7 cards exit cleanly off-left by progress = 0.72 */
function updateOrbitalArc(cards, progress) {
  const total = cards.length;
  const w = window.innerWidth;
  const factor = w < 640 ? 3.5 : w < 1024 ? 3.1 : 2.35;
  const radius = w * factor;
  const arcSpan = Math.PI / 1.45;
  const startAngle = Math.PI / 2 - arcSpan / 2;
  const step = w < 640 ? 0.112 : w < 1024 ? 0.125 : 0.108;

  // Sweep from entry to complete off-left exit of Card 07 strictly over progress [0, 0.72]
  const u = gsap.utils.mapRange(0, 0.72, -0.36, 0.98, progress);

  cards.forEach((card, c) => {
    const f = (total - 1 - c) * step + u;
    const angle = startAngle + arcSpan * f;
    const x = Math.cos(angle) * radius;
    const y = -Math.sin(angle) * radius + radius;
    const rotation = -((angle - Math.PI / 2) * 180) / Math.PI;
    gsap.set(card, { x, y, rotation, force3D: true });
  });
}

/* ==========================================================================
   Language Switcher (Live Seamless Update)
   ========================================================================== */
function switchLanguage(lang) {
  if (lang === currentLang) return;
  currentLang = lang;
  localStorage.setItem('heracles_lang', lang);

  applyStaticI18n();
  applyTheme(currentTheme);
  renderHeroText();
  renderHeroCards(false);
  renderAboutContent();
  renderFeaturedWorks(false);
  renderSpiralCards(false);
  renderBentoFeatures();
  renderGuideSteps();
  renderArchitecture();
  bindArchitectureAnimations();
  renderFaq();
  renderStatusSection();
  renderManifestRows();
  rebuildCtaChars();

  if (!document.getElementById('lightbox-modal').classList.contains('hidden')) {
    updateLightboxView();
  }
  if (!document.getElementById('gallery-modal').classList.contains('hidden')) {
    renderGalleryGrid();
  }

  if (aboutTl) {
    aboutHighlightTween?.kill();
    const prog = aboutTl.progress();
    aboutHighlightTween = gsap.to('.text-highlight', {
      color: '#990900',
      stagger: 0.6,
      duration: 0.8,
      ease: 'none',
    });
    aboutTl.add(aboutHighlightTween, 0);
    aboutTl.progress(prog);
  }

  ScrollTrigger.refresh();
}

/* ==========================================================================
   Initialize Everything
   ========================================================================== */
function init() {
  applyStaticI18n();
  applyTheme(currentTheme);
  renderHeroText();
  renderHeroCards(true);
  renderAboutContent();
  renderFeaturedWorks(true);
  renderSpiralCards(true);
  renderBentoFeatures();
  renderGuideSteps();
  renderArchitecture();
  bindArchitectureAnimations();
  renderFaq();
  renderStatusSection();
  renderManifestRows();

  document.getElementById('theme-toggle')?.addEventListener('click', toggleThemeWithRipple);

  // Mobile slide-out navigation drawer
  const mobileDrawer = document.getElementById('mobile-drawer');
  const mobileBackdrop = document.getElementById('mobile-drawer-backdrop');
  const mobilePanel = document.getElementById('mobile-drawer-panel');
  const mobileMenuBtn = document.getElementById('mobile-menu-btn');

  const openMobileDrawer = () => {
    if (!mobileDrawer) return;
    mobileDrawer.classList.remove('hidden');
    mobileMenuBtn?.setAttribute('aria-expanded', 'true');
    document.body.style.overflow = 'hidden';
    lenisInstance?.stop();
    requestAnimationFrame(() => {
      mobileBackdrop?.classList.remove('opacity-0');
      mobileBackdrop?.classList.add('opacity-100');
      mobilePanel?.classList.remove('-translate-x-full');
      mobilePanel?.classList.add('translate-x-0');
    });
  };

  const closeMobileDrawer = () => {
    if (!mobileDrawer || mobileDrawer.classList.contains('hidden')) return;
    mobileMenuBtn?.setAttribute('aria-expanded', 'false');
    mobileBackdrop?.classList.add('opacity-0');
    mobileBackdrop?.classList.remove('opacity-100');
    mobilePanel?.classList.add('-translate-x-full');
    mobilePanel?.classList.remove('translate-x-0');
    setTimeout(() => {
      mobileDrawer.classList.add('hidden');
      document.body.style.overflow = '';
      lenisInstance?.start();
    }, 280);
  };

  mobileMenuBtn?.addEventListener('click', openMobileDrawer);
  document.getElementById('mobile-drawer-close')?.addEventListener('click', closeMobileDrawer);
  mobileBackdrop?.addEventListener('click', closeMobileDrawer);

  document.querySelectorAll('.lang-btn').forEach((btn) => {
    if (btn.tagName === 'A') {
      btn.addEventListener('click', () => {
        const targetLang = btn.getAttribute('data-lang');
        if (targetLang) localStorage.setItem('heracles_lang', targetLang);
      });
      return;
    }
    btn.addEventListener('click', () => {
      switchLanguage(btn.getAttribute('data-lang'));
    });
  });

  document.getElementById('open-gallery-btn')?.addEventListener('click', openGallery);
  document.getElementById('close-gallery-btn')?.addEventListener('click', closeGallery);
  document.getElementById('lightbox-close')?.addEventListener('click', closeLightbox);
  document.getElementById('lightbox-prev')?.addEventListener('click', () => {
    activeLightboxIdx = (activeLightboxIdx - 1 + SPIRAL_SHOTS.length) % SPIRAL_SHOTS.length;
    updateLightboxView();
  });
  document.getElementById('lightbox-next')?.addEventListener('click', () => {
    activeLightboxIdx = (activeLightboxIdx + 1) % SPIRAL_SHOTS.length;
    updateLightboxView();
  });
  document.getElementById('lightbox-modal')?.addEventListener('click', (e) => {
    if (!e.target.closest('#lightbox-prev, #lightbox-next')) {
      closeLightbox();
    }
  });

  window.addEventListener('keydown', (e) => {
    const lightboxOpen = !document.getElementById('lightbox-modal').classList.contains('hidden');
    const galleryOpen = !document.getElementById('gallery-modal').classList.contains('hidden');
    const drawerOpen = mobileDrawer && !mobileDrawer.classList.contains('hidden');
    if (e.key === 'Escape') {
      if (lightboxOpen) closeLightbox();
      else if (drawerOpen) closeMobileDrawer();
      else if (galleryOpen) closeGallery();
    } else if (lightboxOpen && e.key === 'ArrowLeft') {
      activeLightboxIdx = (activeLightboxIdx - 1 + SPIRAL_SHOTS.length) % SPIRAL_SHOTS.length;
      updateLightboxView();
    } else if (lightboxOpen && e.key === 'ArrowRight') {
      activeLightboxIdx = (activeLightboxIdx + 1) % SPIRAL_SHOTS.length;
      updateLightboxView();
    }
  });

  // 1. Lenis Smooth Scroll — Silky high-inertia glide (continues coasting smoothly after wheel stops)
  lenisInstance = new Lenis({
    lerp: 0.065,
    wheelMultiplier: 1.0,
    smoothWheel: true,
  });
  lenisInstance.stop();
  document.body.style.overflow = 'hidden';

  lenisInstance.on('scroll', ScrollTrigger.update);
  gsap.ticker.add((time) => {
    lenisInstance.raf(time * 1000);
  });
  gsap.ticker.lagSmoothing(0);

  const replayHeroCardsFan = () => {
    animateHeroCurves(0.05);
    const innerCards = gsap.utils.toArray('.stacked-card-inner');
    if (!innerCards.length) return;
    gsap.killTweensOf(innerCards);
    gsap.fromTo(
      innerCards,
      { y: 180, rotation: -32, scale: 0.88, opacity: 0 },
      {
        y: 0,
        rotation: 0,
        scale: 1,
        opacity: 1,
        duration: 1.05,
        ease: 'elastic.out(1, 0.7)',
        stagger: 0.06,
      }
    );
  };

  document.querySelectorAll('[data-scroll-to]').forEach((el) => {
    el.addEventListener('click', (e) => {
      e.preventDefault();
      const target = el.getAttribute('data-scroll-to');
      if (!target) return;
      const wasDrawerOpen = mobileDrawer && !mobileDrawer.classList.contains('hidden');
      if (wasDrawerOpen) closeMobileDrawer();
      const doScroll = () => {
        if (target === '#top') {
          lenisInstance.scrollTo(0, {
            duration: 1.1,
            onComplete: replayHeroCardsFan,
          });
        } else if (target === '#download-mirrors') {
          lenisInstance.scrollTo(target, { duration: 1.2, offset: -96 });
        } else {
          lenisInstance.scrollTo(target, { duration: 1.2 });
        }
      };
      if (wasDrawerOpen) setTimeout(doScroll, 300);
      else doScroll();
    });
  });

  document.getElementById('back-to-top')?.addEventListener('click', () => {
    lenisInstance.scrollTo(0, {
      duration: 1.25,
      onComplete: replayHeroCardsFan,
    });
  });

  const shaBtn = document.getElementById('copy-sha');
  if (shaBtn) {
    const original = shaBtn.textContent.trim();
    shaBtn.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(original);
        shaBtn.textContent = t('footer.copied');
        setTimeout(() => {
          shaBtn.textContent = original;
        }, 1600);
      } catch {
        // ignore clipboard error on insecure origins
      }
    });
  }

  // 2. Split-Curtain Preloader — Snappy first-visit intro; skipped for reduced motion, bots, or repeat visits (protects LCP)
  const preloader = document.getElementById('preloader');
  const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const isAutomatedOrBot =
    navigator.webdriver === true ||
    /bot|crawler|spider|lighthouse|chrome-lighthouse|pagespeed|headless/i.test(navigator.userAgent);
  let introSeen = false;
  try {
    introSeen = sessionStorage.getItem('heracles_intro_seen') === '1';
  } catch {
    // ignore storage restrictions
  }
  const skipPreloader = !preloader || prefersReducedMotion || isAutomatedOrBot || introSeen;
  const introOffset = skipPreloader ? 0 : 1.05;

  if (skipPreloader) {
    if (preloader) preloader.style.display = 'none';
    document.body.style.overflow = '';
    lenisInstance.start();
  } else {
    try {
      sessionStorage.setItem('heracles_intro_seen', '1');
    } catch {
      // ignore
    }
    const wordmarkWrap = preloader.querySelector('.preloader-wordmark');
    const rainbowText = preloader.querySelector('.preloader-rainbow-text');
    const logoWrap = preloader.querySelector('.preloader-logo-wrap');
    const counterEl = preloader.querySelector('.preloader-counter');
    const logoPath = document.getElementById('preloader-logo-path');
    const topCurtain = preloader.querySelector('.preloader-top');
    const bottomCurtain = preloader.querySelector('.preloader-bottom');

    if (rainbowText) {
      gsap.fromTo(
        rainbowText,
        { opacity: 0, scale: 0.94, backgroundPosition: '0% 50%' },
        {
          opacity: 0.62,
          scale: 1.03,
          backgroundPosition: '100% 50%',
          duration: 0.9,
          ease: 'power2.inOut',
        }
      );
    }

    if (logoPath) {
      const logoLen = logoPath.getTotalLength();
      gsap.set(logoPath, {
        strokeDasharray: logoLen,
        strokeDashoffset: logoLen,
      });
      gsap.to(logoPath, {
        strokeDashoffset: 0,
        duration: 0.9,
        ease: 'power2.inOut',
      });
    }

    const counterObj = { val: 10 };
    gsap.to(counterObj, {
      val: 100,
      duration: 0.9,
      ease: 'power2.inOut',
      snap: { val: 10 },
      onUpdate: () => {
        counterEl.textContent = String(Math.round(counterObj.val));
      },
    });

    gsap.to([wordmarkWrap, logoWrap, counterEl], {
      opacity: 0,
      scale: 0.95,
      delay: 0.95,
      duration: 0.25,
      ease: 'power2.in',
    });

    gsap.to([topCurtain, bottomCurtain], {
      height: 0,
      delay: 1.02,
      duration: 0.55,
      ease: 'expoScale(0.5,7,none)',
      onComplete: () => {
        preloader.style.display = 'none';
        document.body.style.overflow = '';
        lenisInstance.start();
        ScrollTrigger.refresh();
      },
    });
  }

  // 3. Hero Word Reveal (synced right as curtains split, or immediate when preloader is skipped)
  if (!skipPreloader) {
    const h1Words = splitWords(document.querySelector('.hero-title'));
    const subWords = splitWords(document.querySelector('.hero-subtitle'));

    gsap.from('.hero-kicker', {
      opacity: 0,
      y: 16,
      delay: introOffset + 0.08,
      duration: 0.7,
      ease: 'power3.out',
    });

    gsap.from(h1Words, {
      yPercent: 110,
      delay: introOffset + 0.05,
      duration: 1.1,
      ease: 'power2.out',
      stagger: 0.16,
      opacity: 0,
    });

    gsap.from(subWords, {
      yPercent: 110,
      delay: introOffset + 0.28,
      skewY: 7,
      duration: 0.7,
      ease: 'power4.out',
      stagger: 0.05,
      opacity: 0,
    });
  }

  const animateHeroCurves = (delaySec = 1.15) => {
    const curves = gsap.utils.toArray('.hero-curve');
    const nodes = gsap.utils.toArray('.curve-node');
    if (!curves.length) return;

    curves.forEach((path) => {
      const len = path.getTotalLength();
      gsap.killTweensOf(path);
      gsap.set(path, {
        strokeDasharray: len,
        strokeDashoffset: len,
        opacity: 1,
      });
    });
    gsap.killTweensOf(nodes);
    gsap.set(nodes, { opacity: 0, scale: 0, transformOrigin: 'center center' });

    gsap.to(curves, {
      strokeDashoffset: 0,
      duration: 1.55,
      delay: delaySec,
      stagger: 0.14,
      ease: 'power3.inOut',
    });

    gsap.to(nodes, {
      opacity: 0.9,
      scale: 1,
      duration: 0.5,
      delay: delaySec + 1.15,
      stagger: 0.08,
      ease: 'back.out(2)',
    });
  };

  animateHeroCurves(skipPreloader ? 0.1 : introOffset + 0.15);

  // Subtle organic breathing motion on the entwining line layers
  gsap.to('.hero-ribbon-back', {
    y: -5,
    duration: 4.8,
    repeat: -1,
    yoyo: true,
    ease: 'sine.inOut',
  });
  gsap.to('.hero-ribbon-front', {
    y: 4,
    duration: 5.6,
    repeat: -1,
    yoyo: true,
    ease: 'sine.inOut',
  });

  // 4. Create About Pin FIRST so its .pin-spacer exists BEFORE Flip.getState()!
  //    This guarantees scrolling back UP to Hero returns cards to the EXACT pixel of Image 2.
  const heroCards = gsap.utils.toArray('.stacked-card');
  const isMobile = window.innerWidth < 768;
  const spreadX = isMobile ? 22 : 40;
  const spreadY = isMobile ? 12 : 20;

  aboutTl = gsap.timeline({
    scrollTrigger: {
      trigger: '.about-section',
      start: 'top top',
      end: isMobile ? '+=450' : '+=1000',
      pin: true,
      pinSpacing: true,
      scrub: 1.1,
      refreshPriority: 10,
    },
  });

  aboutHighlightTween = gsap.to('.text-highlight', {
    color: '#990900',
    stagger: 0.6,
    duration: 0.8,
    ease: 'none',
  });
  aboutTl.add(aboutHighlightTween, 0);

  // 5. Hero 5 Capability Cards Elastic Arc Fan -> GSAP Flip to About Slot
  const arcPositions = computeHeroArcPositions(heroCards.length);

  gsap.set(heroCards, {
    x: 0,
    y: 260,
    rotation: -45,
    scale: 1.1,
    opacity: 0,
  });

  const heroCardsTl = gsap.timeline({
    delay: skipPreloader ? 0.05 : introOffset + 0.22,
    onComplete: () => attachHeroToAboutFlip(heroCards, spreadX, spreadY, isMobile),
  });

  heroCardsTl
    .to(heroCards, {
      y: 0,
      opacity: 1,
      duration: 0.95,
      ease: 'elastic.out(1, 0.7)',
      stagger: 0.07,
    })
    .to(
      heroCards,
      {
        rotation: 3,
        scale: 1,
        duration: 0.45,
        ease: 'expo.out',
      },
      '-=0.55'
    )
    .to(
      heroCards,
      {
        x: (i) => arcPositions[i].x,
        y: (i) => arcPositions[i].top,
        rotation: (i) => arcPositions[i].tilt,
        duration: 1.15,
        ease: 'elastic.out(1, 0.7)',
        stagger: 0.05,
      },
      '-=0.2'
    );

  // 6. About Paragraphs & Badges
  gsap.utils.toArray('.line-fade').forEach((p, idx) => {
    gsap.from(p, {
      y: 42,
      opacity: 0,
      duration: 1.4,
      delay: idx * 0.06,
      ease: 'expo.out',
      scrollTrigger: {
        trigger: p,
        start: 'top 88%',
        once: true,
      },
    });
  });

  gsap.fromTo(
    '.fade-in',
    { opacity: 0, filter: 'blur(10px)', y: 12 },
    {
      opacity: 1,
      filter: 'blur(0px)',
      y: 0,
      duration: 0.55,
      stagger: 0.05,
      ease: 'power2.out',
      scrollTrigger: {
        trigger: '.fade-in',
        start: 'top 90%',
        once: true,
      },
    }
  );

  // 7. Defer heavy below-the-fold ScrollTrigger layout setup to idle/next frame so Hero paints first
  const initBelowFoldScrollTriggers = () => {
  const orbitCards = gsap.utils.toArray('.featured-item');
  updateOrbitalArc(orbitCards, 0);
  rebuildCtaChars();

  const featuredProxy = { p: 0 };
  gsap.to(featuredProxy, {
    p: 1,
    ease: 'none',
    onUpdate: () => {
      lastFeaturedProgress = featuredProxy.p;
      updateOrbitalArc(orbitCards, featuredProxy.p);
      syncFeaturedCta(featuredProxy.p);
    },
    scrollTrigger: {
      trigger: '.featured-section',
      start: 'top top',
      end: () => (window.innerWidth < 768 ? '+=2400' : '+=5200'),
      pin: true,
      pinSpacing: true,
      scrub: 1.2,
      refreshPriority: 5,
    },
  });

  // 8. 3D Perspective Z-Axis Spiral Card Stack ([data-stack-1])
  const spiralSection = document.querySelector('[data-stack-1]');
  const spiralCards = gsap.utils.toArray('.anim-card');
  const totalSpiral = spiralCards.length;

  // Explicitly initialize ALL 15 cards invisible until #toolkit takes over the viewport
  gsap.set(spiralCards, {
    z: (i) => -1350 - i * 115,
    rotationZ: -200,
    rotationY: 15,
    opacity: 0,
  });

  const spiralTl = gsap.timeline({
    scrollTrigger: {
      trigger: spiralSection,
      start: 'top 10%',
      end: 'bottom bottom',
      scrub: 1.25,
      refreshPriority: 1,
    },
  });

  spiralTl
    .to(
      spiralCards,
      {
        opacity: 1,
        duration: 0.12,
        stagger: 0.012,
        ease: 'power2.out',
      },
      0
    )
    .to(
      spiralCards,
      {
        z: (i) => 620 + (totalSpiral - i - 1) * 45,
        rotationZ: 120,
        rotationY: -28,
        duration: 1,
        stagger: 0.015,
        ease: 'none',
      },
      0
    );

  // 9. Bento Grid Row-by-Row Spring Pop-In (ScrollTrigger.batch)
  gsap.set('.bento-card', { opacity: 0, y: 54, scale: 0.94 });
  ScrollTrigger.batch('.bento-card', {
    start: 'top 88%',
    once: true,
    onEnter: (batch) => {
      gsap.to(batch, {
        opacity: 1,
        y: 0,
        scale: 1,
        duration: 0.72,
        ease: 'back.out(1.45)',
        stagger: 0.08,
        overwrite: true,
      });
    },
  });

  // 9.5 Guide Grid Row-by-Row Spring Pop-In (matching Core Capabilities)
  gsap.set('.guide-card', { opacity: 0, y: 54, scale: 0.94 });
  ScrollTrigger.batch('.guide-card', {
    start: 'top 88%',
    once: true,
    onEnter: (batch) => {
      gsap.to(batch, {
        opacity: 1,
        y: 0,
        scale: 1,
        duration: 0.72,
        ease: 'back.out(1.45)',
        stagger: 0.1,
        overwrite: true,
      });
    },
  });

  // 10. 4-Row Editorial Timeline — Bidirectional Staggered Fade-In & Fade-Out Exit
  bindArchitectureAnimations();

  // Install card cursor glow + SHA copy button
  const installCard = document.getElementById('install-card');
  installCard?.addEventListener('pointermove', (e) => {
    const rect = installCard.getBoundingClientRect();
    installCard.style.setProperty('--mx', `${e.clientX - rect.left}px`);
    installCard.style.setProperty('--my', `${e.clientY - rect.top}px`);
  });

  const manifestCopyBtn = document.getElementById('manifest-copy-sha');
  manifestCopyBtn?.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(
        '77363a239bdda18b08710f903f6777e97e6a5f269b47f88ac16cf93dc59b90d0'
      );
      manifestCopyBtn.textContent = t('install.copiedBtn');
      setTimeout(() => {
        manifestCopyBtn.textContent = t('install.copyBtn');
      }, 1600);
    } catch {
      // ignore
    }
  });

  // 11. FAQ Stagger Reveal
  gsap.fromTo(
    '.faq-item',
    { opacity: 0, y: 28 },
    {
      opacity: 1,
      y: 0,
      duration: 0.7,
      stagger: 0.06,
      ease: 'power3.out',
      scrollTrigger: {
        trigger: '#faq-list',
        start: 'top 84%',
        once: true,
      },
    }
  );

  // 12. Status Ledger Row-by-Row Spring Pop-In
  gsap.set('.status-card', { opacity: 0, y: 48, scale: 0.96 });
  ScrollTrigger.batch('.status-card', {
    start: 'top 88%',
    once: true,
    onEnter: (batch) => {
      gsap.to(batch, {
        opacity: 1,
        y: 0,
        scale: 1,
        duration: 0.72,
        ease: 'back.out(1.35)',
        stagger: 0.1,
        overwrite: true,
      });
    },
  });

  // 13. Closing Dark Install Card Lift + Staggered Manifest Rows
  gsap.fromTo(
    '#install-card',
    { opacity: 0, y: 60, scale: 0.96 },
    {
      opacity: 1,
      y: 0,
      scale: 1,
      duration: 0.85,
      ease: 'power3.out',
      scrollTrigger: {
        trigger: '#install-card',
        start: 'top 86%',
        once: true,
      },
    }
  );

  gsap.fromTo(
    '.manifest-row',
    { opacity: 0, x: 18 },
    {
      opacity: 1,
      x: 0,
      duration: 0.5,
      stagger: 0.05,
      ease: 'power2.out',
      scrollTrigger: {
        trigger: '#install-card',
        start: 'top 82%',
        once: true,
      },
    }
  );

  let resizeTimer;
  window.addEventListener('resize', () => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(() => {
      ScrollTrigger.refresh();
    }, 150);
  });
  };
  if (typeof requestIdleCallback === 'function') {
    requestIdleCallback(initBelowFoldScrollTriggers, { timeout: 300 });
  } else {
    requestAnimationFrame(() => setTimeout(initBelowFoldScrollTriggers, 0));
  }
}

/* ==========================================================================
   Exact Hero -> About Card Morph (Zero Scroll-Up Drift!)
   ========================================================================== */
function attachHeroToAboutFlip(cards, spreadX, spreadY, isMobile) {
  const aboutSlot = document.getElementById('about-cards-slot');
  if (!aboutSlot || !cards.length) return;

  // Capture Flip state AFTER .about-section pin-spacer is already in the DOM
  const state = Flip.getState(cards);

  cards.forEach((card) => {
    aboutSlot.appendChild(card);
    gsap.set(card, { x: 0, y: 0, rotation: 0, scale: 1 });
  });

  // Reparent into About slot; top:50%/left:50% + xPercent:-50/yPercent:-50 stays constant in CSS/GSAP
  // so Flip NEVER touches or clears top/left on progress(1) => guaranteed 0.0px scroll-up drift!
  const flipAnim = Flip.from(state, {
    duration: 1,
    ease: 'power2.inOut',
    paused: true,
  });
  flipAnim.progress(0);

  // Scrub Flip smoothly with 1.1s inertia glide from Hero down to About top
  ScrollTrigger.create({
    trigger: '.about-section',
    start: 'top bottom',
    end: 'top top',
    animation: flipAnim,
    scrub: 1.1,
  });

  // Spread inner card wrappers into the exact Image-2 upright diagonal staircase cascade!
  // (outer .stacked-card Flip transforms remain untouched => 0px scroll-up drift preserved!)
  const innerCards = cards.map((c) => c.querySelector('.stacked-card-inner'));
  const stepX = isMobile ? 28 : 62;
  const stepY = isMobile ? 18 : 34;

  aboutTl.to(
    innerCards,
    {
      x: (i) => (i - 2) * stepX,
      y: (i) => (i - 2) * stepY,
      rotation: 0,
      scale: isMobile ? 0.9 : 1.08,
      ease: 'expoScale(0.5,7,none)',
      duration: 1.4,
    },
    0.05
  );

  ScrollTrigger.refresh();
}

document.addEventListener('DOMContentLoaded', init);
