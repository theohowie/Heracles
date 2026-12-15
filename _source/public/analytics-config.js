/**
 * Heracles Website Analytics Configuration
 *
 * Supports Umami Cloud (cookieless, privacy-first, default) and Google Analytics 4 (optional).
 * - Public client-side identifiers only; never commit private API keys or credentials here.
 * - Honors browser Do Not Track (DNT) across all providers.
 */
window.HERACLES_ANALYTICS_CONFIG = Object.assign(
  {
    provider: 'umami', // 'umami' | 'ga4' | 'none'
    umami: {
      scriptUrl: 'https://cloud.umami.is/script.js',
      websiteId: '7f9b26c2-eb91-4e3f-a950-74363621850f',
      domains: 'theohowie.github.io',
    },
    measurementId: '', // Optional GA4 Measurement ID (e.g. "G-XXXXXXXXXX")
    requireConsent: true, // Applies to cookie-based GA4
    debug: false,
  },
  window.HERACLES_ANALYTICS_CONFIG || {}
);
