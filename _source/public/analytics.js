/**
 * Heracles Lightweight Analytics & Conversion Tracking Module
 *
 * - Supports Umami Cloud (cookieless, privacy-first) and optional GA4 (consented).
 * - Zero network requests when unconfigured or when browser Do Not Track is enabled.
 * - Tracks key conversion button clicks: apk_download, github_click, release_click, documentation_click.
 * - Never conflates APK download clicks with successful device installation.
 */
(function () {
  'use strict';

  var CONSENT_KEY = 'heracles_analytics_consent';
  var cfg = window.HERACLES_ANALYTICS_CONFIG || {};
  var provider = (cfg.provider || 'none').toLowerCase();
  var metaId = document.querySelector('meta[name="heracles-ga4-id"]');
  var measurementId = (
    (metaId && metaId.getAttribute('content')) ||
    cfg.measurementId ||
    ''
  ).trim();

  var isValidGa4 = /^G-[A-Z0-9]+$/i.test(measurementId);
  var umamiCfg = cfg.umami || {};
  var umamiId = (umamiCfg.websiteId || '').trim();
  var umamiSrc = (umamiCfg.scriptUrl || 'https://cloud.umami.is/script.js').trim();
  var isValidUmami = /^[0-9a-f-]{32,40}$/i.test(umamiId);
  var isZh = (document.documentElement.lang || '').toLowerCase().startsWith('zh');
  var gaLoaded = false;
  var umamiLoaded = false;

  function isDntEnabled() {
    return navigator.doNotTrack === '1' || window.doNotTrack === '1';
  }

  function loadUmami() {
    if (!isValidUmami || umamiLoaded) return;
    umamiLoaded = true;
    var script = document.createElement('script');
    script.defer = true;
    script.src = umamiSrc;
    script.setAttribute('data-website-id', umamiId);
    if (umamiCfg.domains) {
      script.setAttribute('data-domains', umamiCfg.domains);
    }
    script.setAttribute('data-do-not-track', 'true');
    document.head.appendChild(script);
  }

  function loadGtag() {
    if (!isValidGa4 || gaLoaded) return;
    gaLoaded = true;

    window.dataLayer = window.dataLayer || [];
    window.gtag = function () {
      window.dataLayer.push(arguments);
    };
    window.gtag('js', new Date());
    window.gtag('config', measurementId, {
      anonymize_ip: true,
      page_path: window.location.pathname,
      page_language: document.documentElement.lang || 'en',
    });

    var script = document.createElement('script');
    script.async = true;
    script.src = 'https://www.googletagmanager.com/gtag/js?id=' + encodeURIComponent(measurementId);
    document.head.appendChild(script);
  }

  function trackEvent(eventName, params) {
    if (!eventName) return;
    var payload = Object.assign(
      {
        page_path: window.location.pathname,
        page_lang: document.documentElement.lang || 'en',
      },
      params || {}
    );

    if (cfg.debug && typeof console !== 'undefined') {
      console.info('[Heracles Analytics]', eventName, payload);
    }

    if (window.umami && typeof window.umami.track === 'function') {
      try {
        window.umami.track(eventName, payload);
      } catch (_) {}
    }

    if (typeof window.gtag === 'function' && gaLoaded) {
      window.gtag('event', eventName, payload);
    }
  }

  function inferEventFromLink(anchor) {
    var explicit = anchor.getAttribute('data-track-event');
    var href = anchor.getAttribute('href') || '';
    if (explicit) {
      return {
        name: explicit,
        params: {
          mirror: anchor.getAttribute('data-track-mirror') || undefined,
          location: anchor.getAttribute('data-track-location') || undefined,
          link_url: href,
        },
      };
    }

    if (/\.apk(\?|$)/i.test(href)) {
      return {
        name: 'apk_download',
        params: {
          mirror: /gitee\.com/i.test(href) ? 'gitee' : /github\.com/i.test(href) ? 'github' : 'direct',
          link_url: href,
        },
      };
    }

    if (/\/releases(\/|$)/i.test(href) && /(github|gitee)\.com/i.test(href)) {
      return {
        name: 'release_click',
        params: {
          platform: /gitee\.com/i.test(href) ? 'gitee' : 'github',
          link_url: href,
        },
      };
    }

    if (/github\.com\/theohowie\/Heracles/i.test(href)) {
      return {
        name: 'github_click',
        params: { link_url: href },
      };
    }

    if (/\/docs\/|\/architecture\/|\/features\/|\/faq\/|\/changelog\/|INTERFACE\.md|README/i.test(href)) {
      return {
        name: 'documentation_click',
        params: { link_url: href },
      };
    }

    return null;
  }

  document.addEventListener(
    'click',
    function (e) {
      var anchor = e.target && e.target.closest ? e.target.closest('a[href], button[data-track-event]') : null;
      if (!anchor) return;
      var evt = inferEventFromLink(anchor);
      if (evt) trackEvent(evt.name, evt.params);
    },
    { passive: true }
  );

  function showConsentBanner() {
    if (document.getElementById('heracles-consent-banner')) return;
    var privacyUrl = isZh ? '/Heracles/zh-cn/privacy/' : '/Heracles/privacy/';
    var banner = document.createElement('aside');
    banner.id = 'heracles-consent-banner';
    banner.setAttribute('role', 'dialog');
    banner.setAttribute('aria-label', isZh ? '隐私与访问统计偏好' : 'Analytics privacy preferences');
    banner.style.cssText =
      'position:fixed;bottom:16px;right:16px;z-index:70;max-width:360px;background:#111111;color:#f3f4f6;' +
      'border:1px solid rgba(255,255,255,0.16);border-radius:14px;padding:16px 18px;' +
      'box-shadow:0 20px 50px rgba(0,0,0,0.35);font-size:13px;line-height:1.5;';

    banner.innerHTML =
      '<p style="margin:0 0 12px 0;color:#d1d5db;">' +
      (isZh
        ? '本站仅在您同意后启用匿名访问统计（GA4），用于了解文档与 APK 下载入口使用情况。'
        : 'This site uses optional anonymous analytics (GA4) only with your consent to understand docs and APK download usage.') +
      ' <a href="' +
      privacyUrl +
      '" style="color:#ffffff;text-decoration:underline;">' +
      (isZh ? '隐私政策' : 'Privacy Policy') +
      '</a></p>' +
      '<div style="display:flex;gap:8px;justify-content:flex-end;">' +
      '<button type="button" id="h-consent-decline" style="background:transparent;color:#d1d5db;border:1px solid rgba(255,255,255,0.24);padding:6px 12px;border-radius:8px;cursor:pointer;font-size:12px;">' +
      (isZh ? '拒绝' : 'Decline') +
      '</button>' +
      '<button type="button" id="h-consent-accept" style="background:#ffffff;color:#111111;border:none;padding:6px 14px;border-radius:8px;cursor:pointer;font-weight:600;font-size:12px;">' +
      (isZh ? '同意' : 'Accept') +
      '</button></div>';

    document.body.appendChild(banner);

    document.getElementById('h-consent-accept').addEventListener('click', function () {
      try {
        localStorage.setItem(CONSENT_KEY, 'granted');
      } catch (_) {}
      banner.remove();
      loadGtag();
    });

    document.getElementById('h-consent-decline').addEventListener('click', function () {
      try {
        localStorage.setItem(CONSENT_KEY, 'denied');
      } catch (_) {}
      banner.remove();
    });
  }

  function initAnalytics() {
    if (isDntEnabled()) return;

    if (provider === 'umami' && isValidUmami) {
      loadUmami();
      return;
    }

    if ((provider === 'ga4' || isValidGa4) && isValidGa4) {
      var stored = null;
      try {
        stored = localStorage.getItem(CONSENT_KEY);
      } catch (_) {}

      if (stored === 'granted' || cfg.requireConsent === false) {
        loadGtag();
      } else if (stored !== 'denied') {
        showConsentBanner();
      }
    }
  }

  window.HeraclesAnalytics = {
    provider: provider,
    track: trackEvent,
    isConfigured: function () {
      return (provider === 'umami' && isValidUmami) || isValidGa4;
    },
    resetConsent: function () {
      try {
        localStorage.removeItem(CONSENT_KEY);
      } catch (_) {}
      if (isValidGa4) showConsentBanner();
    },
  };

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', initAnalytics);
  } else {
    initAnalytics();
  }
})();
