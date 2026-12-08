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
  SPIRAL_SHOTS,
  ARCHITECTURE_ROWS,
  FAQ_ITEMS,
} from './data.js';

gsap.registerPlugin(ScrollTrigger, Flip, CustomEase, ExpoScaleEase, ScrollToPlugin);
gsap.config({ force3D: true });

let currentLang = localStorage.getItem('heracles_lang') === 'en' ? 'en' : 'zh';
let lenisInstance = null;
let ctaTl = null;
let aboutTl = null;
let aboutHighlightTween = null;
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

  // Update switcher button styling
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
        <div
          class="stacked-card"
          data-card-id="${card.id}"
          style="background-color: ${card.color}; color: ${card.textColor};"
        >
          <div class="w-full flex items-center justify-between opacity-85">
            ${card.icon}
            <span class="text-[10px] font-mono tracking-widest">${card.tag}</span>
          </div>
          <div>
            <div class="card-title text-sm md:text-base font-bold tracking-wider uppercase leading-tight">${card.title[currentLang]}</div>
            <div class="card-subtitle text-[11px] opacity-80 mt-0.5">${card.subtitle[currentLang]}</div>
          </div>
        </div>
      `
    ).join('');
  } else {
    // Cards may already have been Flip-reparented to #about-cards-slot; update in place!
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

function renderFeaturedWorks(initial = false) {
  const layer = document.getElementById('featured-orbit-layer');
  const hint = t('features.cardHint');
  if (initial) {
    layer.innerHTML = FEATURED_WORKS.map((item) => {
      const shotIdx = SPIRAL_SHOTS.findIndex((s) => s.src === item.shot);
      const safeIdx = shotIdx >= 0 ? shotIdx : 0;
      return `
        <article
          class="featured-item ${item.pattern} flex flex-col justify-between p-5 md:p-6 group"
          data-shot-index="${safeIdx}"
          role="button"
          tabindex="0"
        >
          <div class="flex items-start justify-between ${item.darkText ? 'text-black' : 'text-white'}">
            <div>
              <p class="feat-tag text-[10px] font-mono tracking-[0.18em] opacity-75">${item.index} · ${item.tag[currentLang]}</p>
              <h3 class="feat-title text-lg md:text-xl font-bold mt-1">${item.title[currentLang]}</h3>
            </div>
            <span class="feat-hint text-[10px] font-mono border ${item.darkText ? 'border-black/25' : 'border-white/35'} px-2 py-0.5 opacity-80 group-hover:opacity-100 transition-opacity">
              ${hint}
            </span>
          </div>

          <div class="my-3 flex-1 flex items-center justify-center overflow-hidden">
            <div class="h-full max-h-[260px] md:max-h-[300px] aspect-[9/19.5] rounded-2xl overflow-hidden border-2 border-black/15 shadow-xl bg-white transition-transform duration-300 group-hover:scale-[1.03]">
              <img
                src="${item.shot}"
                alt="${item.title[currentLang]}"
                loading="eager"
                class="w-full h-full object-cover object-top"
              />
            </div>
          </div>

          <p class="feat-desc text-xs md:text-[13px] leading-snug ${item.darkText ? 'text-gray-800' : 'text-gray-100'} font-medium">
            ${item.desc[currentLang]}
          </p>
        </article>
      `;
    }).join('');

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
      card.querySelector('.feat-tag').textContent = `${item.index} · ${item.tag[currentLang]}`;
      card.querySelector('.feat-title').textContent = item.title[currentLang];
      card.querySelector('.feat-hint').textContent = hint;
      card.querySelector('.feat-desc').textContent = item.desc[currentLang];
      const img = card.querySelector('img');
      if (img) img.alt = item.title[currentLang];
    });
  }
}

function renderSpiralCards() {
  const container = document.getElementById('spiral-content');
  container.innerHTML = SPIRAL_SHOTS.map(
    (shot, idx) => `
      <div class="anim-card group" data-shot-index="${idx}" role="button" tabindex="0">
        <img
          src="${shot.src}"
          alt="${shot.title[currentLang]}"
          loading="eager"
          class="w-full h-full object-cover object-top"
        />
        <div class="absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/80 via-black/35 to-transparent p-3 opacity-0 group-hover:opacity-100 transition-opacity">
          <p class="text-[11px] font-medium text-white">${shot.title[currentLang]}</p>
        </div>
      </div>
    `
  ).join('');

  container.querySelectorAll('.anim-card').forEach((card) => {
    card.addEventListener('click', () => {
      const idx = Number(card.getAttribute('data-shot-index') || 0);
      openLightbox(idx);
    });
  });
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
            src="${shot.src}"
            alt="${shot.title[currentLang]}"
            loading="lazy"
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

function renderArchitecture() {
  const list = document.getElementById('architecture-list');
  list.innerHTML = ARCHITECTURE_ROWS.map(
    (row) => `
      <article class="exp-entry grid grid-cols-1 md:grid-cols-12 gap-8 md:gap-12 border-t border-gray-200 py-14 md:py-20">
        <div class="md:col-span-5 flex flex-col justify-between gap-6">
          <div>
            <div class="exp-index text-7xl md:text-8xl font-bold text-gray-100 leading-none select-none font-display">
              ${row.index}
            </div>
            <div class="mt-4">
              <span class="inline-block border border-gray-300 px-3 py-1 text-[11px] font-mono tracking-[0.18em] text-gray-600">
                ${row.pill[currentLang]}
              </span>
            </div>
            <h3 class="mt-4 text-2xl md:text-3xl font-display font-medium text-black tracking-tight">
              ${row.title[currentLang]}
            </h3>
            <p class="mt-1.5 text-sm text-gray-500">${row.subtitle[currentLang]}</p>
          </div>
        </div>

        <div class="md:col-span-7 flex flex-col justify-between gap-6">
          <p class="text-base md:text-lg text-[#363636] leading-relaxed">
            ${row.summary[currentLang]}
          </p>

          <ul class="space-y-2.5 text-sm md:text-base text-gray-600">
            ${row.bullets[currentLang]
              .map(
                (b) => `
                <li class="flex items-start gap-3">
                  <span class="mt-2 w-1.5 h-1.5 bg-[#990900] shrink-0"></span>
                  <span>${b}</span>
                </li>`
              )
              .join('')}
          </ul>

          <div class="flex flex-wrap gap-2 pt-1">
            ${row.tech
              .map(
                (tech) =>
                  `<span class="border border-gray-200 px-2.5 py-1 text-[11px] font-mono text-gray-500">${tech}</span>`
              )
              .join('')}
          </div>

          <div class="pt-2">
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
  document.getElementById('lightbox-img').src = shot.src;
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
   Text Splitters (Word & Character Splitting, CJK & Latin Safe)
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
      // Wrap Latin words so they never break mid-word across lines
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
      // CJK / mixed tokens can wrap naturally per character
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

function rebuildCtaChars() {
  const ctaEl = document.getElementById('featured-cta-text');
  ctaEl.textContent = t('features.ctaText');
  const ctaChars = splitChars(ctaEl);
  gsap.set(ctaChars, { opacity: 0.14, color: '#d1d5db' });

  ctaTl?.kill();
  ctaTl = gsap.timeline({ paused: true });
  ctaTl.to(ctaChars, {
    opacity: 1,
    color: '#000000',
    ease: 'power4.out',
    stagger: 0.03,
    duration: 0.5,
  });

  const ctaProgress = gsap.utils.clamp(0, 1, (lastFeaturedProgress - 0.62) / 0.34);
  ctaTl.progress(ctaProgress);
}

/* ==========================================================================
   Exact Arc Fan Math (Kt) & Orbital Arc Math (Ct)
   ========================================================================== */
function computeHeroArcPositions(totalItems) {
  const containerWidth =
    window.innerWidth < 640
      ? Math.min(window.innerWidth - 40, 380)
      : window.innerWidth < 1024
        ? 600
        : 850;
  const spacing = containerWidth / totalItems;
  const arcHeight = window.innerWidth < 640 ? 45 : 75;
  const irregulars = [0, 0, 0, 4, -8, -12];
  const tiltAdjust = window.innerWidth < 640 ? 5 : 7;
  const center = (totalItems - 1) / 2;

  return Array.from({ length: totalItems }, (_, i) => {
    const x = (i - center) * spacing;
    const y = arcHeight * Math.sin((Math.PI / (totalItems - 1)) * i);
    const tilt = (i - center) * tiltAdjust;
    const top = arcHeight - y + (irregulars[i] ?? 0);
    return { x, top, tilt };
  });
}

function updateOrbitalArc(cards, progress) {
  const total = cards.length;
  const w = window.innerWidth;
  const factor = w < 640 ? 6.2 : w < 1024 ? 4.4 : 3.0;
  const radius = w * factor;
  const arcSpan = Math.PI / 2.2;
  const startAngle = Math.PI / 2 - arcSpan / 2;
  const speedFactor = 1 + total / 5.5;
  const u = (progress * speedFactor - 1) * 0.75;

  cards.forEach((card, c) => {
    const f = (total - 1 - c) / total + u;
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
  renderHeroText();
  renderHeroCards(false);
  renderAboutContent();
  renderFeaturedWorks(false);
  renderArchitecture();
  renderFaq();
  rebuildCtaChars();

  // Keep spiral hover titles & active lightbox synced
  document.querySelectorAll('.anim-card').forEach((card, idx) => {
    const shot = SPIRAL_SHOTS[idx];
    if (!shot) return;
    const img = card.querySelector('img');
    const p = card.querySelector('p');
    if (img) img.alt = shot.title[currentLang];
    if (p) p.textContent = shot.title[currentLang];
  });
  if (!document.getElementById('lightbox-modal').classList.contains('hidden')) {
    updateLightboxView();
  }
  if (!document.getElementById('gallery-modal').classList.contains('hidden')) {
    renderGalleryGrid();
  }

  // Re-bind About red keyword highlight tween to the newly rendered spans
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
  renderHeroText();
  renderHeroCards(true);
  renderAboutContent();
  renderFeaturedWorks(true);
  renderSpiralCards();
  renderArchitecture();
  renderFaq();

  // Language switcher listeners
  document.querySelectorAll('.lang-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
      switchLanguage(btn.getAttribute('data-lang'));
    });
  });

  // Gallery & Lightbox listeners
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
    if (e.target.id === 'lightbox-modal') closeLightbox();
  });

  window.addEventListener('keydown', (e) => {
    const lightboxOpen = !document.getElementById('lightbox-modal').classList.contains('hidden');
    const galleryOpen = !document.getElementById('gallery-modal').classList.contains('hidden');
    if (e.key === 'Escape') {
      if (lightboxOpen) closeLightbox();
      else if (galleryOpen) closeGallery();
    } else if (lightboxOpen && e.key === 'ArrowLeft') {
      activeLightboxIdx = (activeLightboxIdx - 1 + SPIRAL_SHOTS.length) % SPIRAL_SHOTS.length;
      updateLightboxView();
    } else if (lightboxOpen && e.key === 'ArrowRight') {
      activeLightboxIdx = (activeLightboxIdx + 1) % SPIRAL_SHOTS.length;
      updateLightboxView();
    }
  });

  // 1. Lenis Smooth Scroll + GSAP Ticker Sync (Exact 0.09 lerp)
  lenisInstance = new Lenis({
    lerp: 0.09,
    smoothWheel: true,
  });
  lenisInstance.stop();
  document.body.style.overflow = 'hidden';

  lenisInstance.on('scroll', ScrollTrigger.update);
  gsap.ticker.add((time) => {
    lenisInstance.raf(time * 1000);
  });
  gsap.ticker.lagSmoothing(0);

  // Smooth anchor navigation via Lenis
  document.querySelectorAll('[data-scroll-to]').forEach((el) => {
    el.addEventListener('click', (e) => {
      e.preventDefault();
      const target = el.getAttribute('data-scroll-to');
      if (target) lenisInstance.scrollTo(target, { duration: 1.2 });
    });
  });

  document.getElementById('back-to-top')?.addEventListener('click', () => {
    lenisInstance.scrollTo(0, { duration: 1.4 });
  });

  // Copy SHA-256 button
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

  // 2. Split-Curtain Preloader (1:1 anujmagar.com.np)
  const preloader = document.getElementById('preloader');
  const counterEl = preloader.querySelector('.preloader-counter');
  const topCurtain = preloader.querySelector('.preloader-top');
  const bottomCurtain = preloader.querySelector('.preloader-bottom');

  const counterObj = { val: 10 };
  gsap.to(counterObj, {
    val: 100,
    duration: 2.0,
    ease: 'power3.inOut',
    snap: { val: 10 },
    onUpdate: () => {
      counterEl.textContent = String(Math.round(counterObj.val));
    },
  });

  gsap.to([topCurtain, bottomCurtain], {
    height: 0,
    delay: 1.0,
    duration: 0.85,
    ease: 'expoScale(0.5,7,none)',
    onComplete: () => {
      preloader.style.display = 'none';
      document.body.style.overflow = '';
      lenisInstance.start();
      ScrollTrigger.refresh();
    },
  });

  gsap.to(counterEl, {
    opacity: 0,
    delay: 0.95,
    duration: 0.45,
    ease: 'power2.out',
  });

  // 3. Hero Word Reveal
  const h1Words = splitWords(document.querySelector('.hero-title'));
  const subWords = splitWords(document.querySelector('.hero-subtitle'));

  gsap.from('.hero-kicker', {
    opacity: 0,
    y: 16,
    delay: 1.05,
    duration: 0.8,
    ease: 'power3.out',
  });

  gsap.from(h1Words, {
    yPercent: 110,
    delay: 1.0,
    duration: 1.45,
    ease: 'power2.out',
    stagger: 0.22,
    opacity: 0,
  });

  gsap.from(subWords, {
    yPercent: 110,
    delay: 1.4,
    skewY: 7,
    duration: 0.8,
    ease: 'power4.out',
    stagger: 0.06,
    opacity: 0,
  });

  // 4. Hero 5 Capability Cards Elastic Arc Fan -> GSAP Flip to About Section
  const heroCards = gsap.utils.toArray('.stacked-card');
  const arcPositions = computeHeroArcPositions(heroCards.length);

  gsap.set(heroCards, {
    x: 0,
    y: 280,
    rotation: -45,
    scale: 1.1,
    opacity: 0,
  });

  const heroCardsTl = gsap.timeline({
    delay: 1.25,
    onComplete: () => setupAboutFlipAndSpread(heroCards),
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

  // 5. About Masked Paragraphs & Blur-to-Sharp Badges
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

  // 6. Featured Work Pinned Orbital Arc + Char-by-Char CTA Scrub
  const orbitCards = gsap.utils.toArray('.featured-item');
  updateOrbitalArc(orbitCards, 0);
  rebuildCtaChars();

  ScrollTrigger.create({
    trigger: '.featured-section',
    start: 'top top',
    end: () => (window.innerWidth < 768 ? '+=2800' : '+=4800'),
    pin: true,
    pinSpacing: true,
    scrub: true,
    refreshPriority: 5,
    onUpdate: (self) => {
      lastFeaturedProgress = self.progress;
      updateOrbitalArc(orbitCards, self.progress);
      const ctaProgress = gsap.utils.clamp(0, 1, (self.progress - 0.62) / 0.34);
      ctaTl?.progress(ctaProgress);
    },
  });

  // 7. 3D Perspective Z-Axis Spiral Card Stack ([data-stack-1])
  const spiralSection = document.querySelector('[data-stack-1]');
  const spiralCards = gsap.utils.toArray('.anim-card');
  const totalSpiral = spiralCards.length;

  gsap.fromTo(
    spiralCards,
    {
      z: (i) => -1350 - i * 115,
      rotationZ: -200,
      rotationY: 15,
      opacity: 0.9,
    },
    {
      z: (i) => 620 + (totalSpiral - i - 1) * 45,
      rotationZ: 120,
      rotationY: -28,
      opacity: 1,
      stagger: 0.015,
      ease: 'none',
      scrollTrigger: {
        trigger: spiralSection,
        start: 'top top',
        end: 'bottom bottom',
        scrub: 1,
        refreshPriority: 1,
        invalidateOnRefresh: true,
      },
    }
  );

  // 8. 4-Row Editorial Timeline ScrollTrigger (start: "top 82%")
  gsap.utils.toArray('.exp-entry').forEach((entry) => {
    const indexEl = entry.querySelector('.exp-index');

    gsap.fromTo(
      entry,
      { opacity: 0, y: 50 },
      {
        opacity: 1,
        y: 0,
        duration: 0.9,
        ease: 'power3.out',
        scrollTrigger: {
          trigger: entry,
          start: 'top 82%',
          once: true,
        },
      }
    );

    if (indexEl) {
      gsap.fromTo(
        indexEl,
        { opacity: 0, x: -16 },
        {
          opacity: 1,
          x: 0,
          duration: 0.6,
          delay: 0.15,
          ease: 'power2.out',
          scrollTrigger: {
            trigger: entry,
            start: 'top 82%',
            once: true,
          },
        }
      );
    }
  });

  // 9. FAQ Stagger Reveal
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

  // Resize handler
  let resizeTimer;
  window.addEventListener('resize', () => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(() => {
      ScrollTrigger.refresh();
    }, 150);
  });
}

/* ==========================================================================
   About Section Pin + GSAP Flip Card Morph & Spread + Red Keyword Scrub
   ========================================================================== */
function setupAboutFlipAndSpread(cards) {
  const aboutSlot = document.getElementById('about-cards-slot');
  if (!aboutSlot || !cards.length) return;

  const state = Flip.getState(cards);

  cards.forEach((card) => {
    aboutSlot.appendChild(card);
    gsap.set(card, { x: 0, y: 0, rotation: 0, scale: 1 });
  });

  const flipAnim = Flip.from(state, {
    duration: 1,
    ease: 'power2.inOut',
    absolute: true,
    paused: true,
  });

  ScrollTrigger.create({
    trigger: '.about-section',
    start: 'top 90%',
    end: 'top 15%',
    scrub: 1,
    onUpdate: (self) => {
      flipAnim.progress(self.progress);
    },
  });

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
      scrub: true,
      refreshPriority: 10,
    },
  });

  aboutHighlightTween = gsap.to('.text-highlight', {
    color: '#990900',
    stagger: 0.6,
    duration: 0.8,
    ease: 'none',
  });

  aboutTl
    .add(aboutHighlightTween, 0)
    .to(
      cards,
      {
        x: (i) => (i - 2) * spreadX,
        y: (i) => (i - 2) * spreadY,
        rotation: (i) => (i - 2) * 5,
        scale: isMobile ? 0.96 : 1.06,
        ease: 'expoScale(0.5,7,none)',
        duration: 1.4,
      },
      0.1
    );

  ScrollTrigger.sort();
  ScrollTrigger.refresh();
}

document.addEventListener('DOMContentLoaded', init);
