import './styles.css';
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
import { Flip } from 'gsap/Flip';
import { CustomEase } from 'gsap/CustomEase';
import { ExpoScaleEase } from 'gsap/EasePack';
import { ScrollToPlugin } from 'gsap/ScrollToPlugin';
import Lenis from 'lenis';
import { HERO_CARDS, FEATURED_WORKS, SPIRAL_SHOTS, ARCHITECTURE_ROWS } from './data.js';

gsap.registerPlugin(ScrollTrigger, Flip, CustomEase, ExpoScaleEase, ScrollToPlugin);
gsap.config({ force3D: true });

/* ==========================================================================
   DOM Rendering Helpers
   ========================================================================== */
function renderHeroCards() {
  const container = document.getElementById('hero-cards-container');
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
          <div class="text-sm md:text-base font-bold tracking-wider uppercase leading-tight">${card.title}</div>
          <div class="text-[11px] opacity-80 mt-0.5">${card.subtitle}</div>
        </div>
      </div>
    `
  ).join('');
}

function renderFeaturedWorks() {
  const layer = document.getElementById('featured-orbit-layer');
  layer.innerHTML = FEATURED_WORKS.map(
    (item) => `
      <article class="featured-item ${item.pattern} flex flex-col justify-between p-5 md:p-6">
        <div class="flex items-start justify-between ${item.darkText ? 'text-black' : 'text-white'}">
          <div>
            <p class="text-[10px] font-mono uppercase tracking-[0.22em] opacity-75">${item.index} · ${item.en}</p>
            <h3 class="text-lg md:text-xl font-bold mt-1">${item.title}</h3>
          </div>
          <span class="text-xs font-mono opacity-60">v1.0.9</span>
        </div>

        <div class="my-3 flex-1 flex items-center justify-center overflow-hidden">
          <div class="h-full max-h-[260px] md:max-h-[300px] aspect-[9/19.5] rounded-2xl overflow-hidden border-2 border-black/15 shadow-xl bg-white">
            <img
              src="${item.shot}"
              alt="${item.title}"
              loading="eager"
              class="w-full h-full object-cover object-top"
            />
          </div>
        </div>

        <p class="text-xs md:text-[13px] leading-snug ${item.darkText ? 'text-gray-800' : 'text-gray-100'} font-medium">
          ${item.desc}
        </p>
      </article>
    `
  ).join('');
}

function renderSpiralCards() {
  const container = document.getElementById('spiral-content');
  container.innerHTML = SPIRAL_SHOTS.map(
    (shot) => `
      <div class="anim-card">
        <img
          src="${shot.src}"
          alt="Heracles ${shot.label}"
          loading="eager"
          class="w-full h-full object-cover object-top"
        />
      </div>
    `
  ).join('');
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
              <span class="inline-block border border-gray-300 px-3 py-1 text-[11px] font-mono uppercase tracking-[0.2em] text-gray-600">
                ${row.pill}
              </span>
            </div>
            <h3 class="mt-4 text-2xl md:text-3xl font-display font-medium text-black tracking-tight">
              ${row.title}
            </h3>
            <p class="mt-1.5 text-sm text-gray-500">${row.subtitle}</p>
          </div>
        </div>

        <div class="md:col-span-7 flex flex-col justify-between gap-6">
          <p class="text-base md:text-lg text-[#363636] leading-relaxed">
            ${row.summary}
          </p>

          <ul class="space-y-2.5 text-sm md:text-base text-gray-600">
            ${row.bullets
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
                (t) =>
                  `<span class="border border-gray-200 px-2.5 py-1 text-[11px] font-mono text-gray-500">${t}</span>`
              )
              .join('')}
          </div>

          <div class="pt-2">
            <a
              href="${row.linkUrl}"
              target="_blank"
              rel="noopener noreferrer"
              class="inline-block text-xs font-mono uppercase tracking-[0.2em] text-black underline underline-offset-4 hover:text-[#990900] transition-colors"
            >
              ${row.linkLabel}
            </a>
          </div>
        </div>
      </article>
    `
  ).join('');
}

/* ==========================================================================
   Text Splitters (Word & Character Splitting without external CDN)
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
    } else {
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
    }
  });
  return chars;
}

/* ==========================================================================
   Exact Arc Fan Math (Kt from anujmagar.com.np)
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

/* ==========================================================================
   Exact Orbital Arc Math (Ct(progress) from anujmagar.com.np)
   ========================================================================== */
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
   Initialize Everything
   ========================================================================== */
function init() {
  renderHeroCards();
  renderFeaturedWorks();
  renderSpiralCards();
  renderArchitecture();

  // 1. Lenis Smooth Scroll + GSAP Ticker Sync (Exact 0.09 lerp)
  const lenis = new Lenis({
    lerp: 0.09,
    smoothWheel: true,
  });
  lenis.stop();
  document.body.style.overflow = 'hidden';

  lenis.on('scroll', ScrollTrigger.update);
  gsap.ticker.add((time) => {
    lenis.raf(time * 1000);
  });
  gsap.ticker.lagSmoothing(0);

  // Smooth anchor navigation via Lenis
  document.querySelectorAll('[data-scroll-to]').forEach((el) => {
    el.addEventListener('click', (e) => {
      e.preventDefault();
      const target = el.getAttribute('data-scroll-to');
      if (target) lenis.scrollTo(target, { duration: 1.2 });
    });
  });

  document.getElementById('back-to-top')?.addEventListener('click', () => {
    lenis.scrollTo(0, { duration: 1.4 });
  });

  // Copy SHA-256 button
  const shaBtn = document.getElementById('copy-sha');
  if (shaBtn) {
    const original = shaBtn.textContent.trim();
    shaBtn.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(original);
        shaBtn.textContent = 'COPIED TO CLIPBOARD ✓';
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
      lenis.start();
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
  const ctaChars = splitChars(document.getElementById('featured-cta-text'));
  updateOrbitalArc(orbitCards, 0);

  gsap.set(ctaChars, { opacity: 0.14, color: '#d1d5db' });

  const ctaTl = gsap.timeline({ paused: true });
  ctaTl.to(ctaChars, {
    opacity: 1,
    color: '#000000',
    ease: 'power4.out',
    stagger: 0.03,
    duration: 0.5,
  });

  ScrollTrigger.create({
    trigger: '.featured-section',
    start: 'top top',
    end: () => (window.innerWidth < 768 ? '+=2800' : '+=4800'),
    pin: true,
    pinSpacing: true,
    scrub: true,
    refreshPriority: 5,
    onUpdate: (self) => {
      updateOrbitalArc(orbitCards, self.progress);
      // Reveal CTA characters smoothly during the final 35% of the pinned orbit
      const ctaProgress = gsap.utils.clamp(0, 1, (self.progress - 0.62) / 0.34);
      ctaTl.progress(ctaProgress);
    },
  });

  // 7. 3D Perspective Z-Axis Spiral Card Stack ([data-stack-1])
  const spiralSection = document.querySelector('[data-stack-1]');
  const spiralCards = gsap.utils.toArray('.anim-card');
  const totalSpiral = spiralCards.length;

  const setupSpiral = () => {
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
  };
  setupSpiral();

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

  // Capture Flip state while cards are fanned in Hero
  const state = Flip.getState(cards);

  // Reparent into About slot and collapse to clean center stack
  cards.forEach((card) => {
    aboutSlot.appendChild(card);
    gsap.set(card, { x: 0, y: 0, rotation: 0, scale: 1 });
  });

  // Scrubbed Flip transition from Hero arc into About stack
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

  // Pinned About timeline: Spread cards + scrub #990900 highlights
  const isMobile = window.innerWidth < 768;
  const spreadX = isMobile ? 22 : 40;
  const spreadY = isMobile ? 12 : 20;

  const aboutTl = gsap.timeline({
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

  aboutTl
    .to(
      '.text-highlight',
      {
        color: '#990900',
        stagger: 0.6,
        duration: 0.8,
        ease: 'none',
      },
      0
    )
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
