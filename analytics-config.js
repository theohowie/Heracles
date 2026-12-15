/**
 * Heracles Website Analytics Configuration
 *
 * To enable Google Analytics 4 (GA4):
 * 1. Replace the empty string below with your real GA4 Measurement ID (e.g. "G-XXXXXXXXXX"),
 *    OR build with environment variable VITE_GA4_MEASUREMENT_ID=G-XXXXXXXXXX.
 * 2. When measurementId is empty, no third-party analytics script is loaded and no cookie banner is shown.
 * 3. Never commit private secrets or API keys here (GA4 Measurement IDs are public client-side identifiers).
 */
window.HERACLES_ANALYTICS_CONFIG = Object.assign(
  {
    provider: 'ga4',
    measurementId: '',
    requireConsent: true,
    debug: false,
  },
  window.HERACLES_ANALYTICS_CONFIG || {}
);
