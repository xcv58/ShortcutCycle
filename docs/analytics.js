// Record one public page per document. Never report query strings or hash changes.
(() => {
  const canonical = document.querySelector('link[rel="canonical"]')?.href;
  const path = location.pathname.replace(/\/index\.html$/, '/');
  if (location.origin !== 'https://s.jenny.media' || canonical !== location.origin + path) return;

  // The SDK copies external referrers separately from the canonical page URL.
  if (document.referrer) {
    if (/[?#]/.test(document.referrer)) return;
    const source = new URL(document.referrer);
    if (source.origin !== location.origin && source.pathname !== '/') return;
  }

  // Start asynchronously without waiting for images or video posters.
  window.va = window.va || function () { (window.vaq = window.vaq || []).push(arguments); };
  let sent = false;
  window.va('beforeSend', event => {
    if (sent || event.type !== 'pageview') return null;
    sent = true;
    return { ...event, url: canonical };
  });
  const script = document.createElement('script');
  script.src = '/_vercel/insights/script.js';
  script.async = true;
  document.head.appendChild(script);
})();
