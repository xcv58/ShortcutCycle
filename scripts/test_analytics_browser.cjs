// Run with Playwright and Chromium installed. Every request stays local.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { chromium } = require('playwright');

test('count the landing page before images load, then count the destination once', async t => {
  const browser = await chromium.launch();
  t.after(() => browser.close());
  const page = await browser.newPage({ locale: 'en-US', serviceWorkers: 'block' });
  page.setDefaultTimeout(5000);
  const origin = 'https://s.jenny.media';
  const root = path.resolve(__dirname, '../docs');
  const views = [];
  await page.exposeFunction('captureView', url => views.push(url));

  // Model the SDK consuming the queued filter and reporting its initial view.
  const sdk = `
    const [, filter] = window.vaq.find(([command]) => command === 'beforeSend');
    const view = filter({ type: 'pageview', url: location.href });
    if (view) window.captureView(view.url).then(() => { window.viewSent = true; });
  `;
  let release;
  const pending = new Promise(resolve => { release = resolve; });
  let held = false;
  await page.route('**/*', async route => {
    const request = route.request();
    const url = new URL(request.url());
    if (url.origin !== origin) return route.abort();
    if (url.pathname === '/_vercel/insights/script.js') {
      return route.fulfill({ contentType: 'application/javascript', body: sdk });
    }
    if (!held && request.resourceType() === 'image' && url.pathname.includes('hero-loop.webp')) {
      held = true;
      await pending;
      return route.abort();
    }
    const file = url.pathname.endsWith('/') ? url.pathname + 'index.html' : url.pathname;
    return route.fulfill({ path: path.join(root, file) });
  });

  try {
    await page.goto(origin + '/?campaign=sample', { waitUntil: 'domcontentloaded' });
    await page.waitForFunction(() => window.viewSent && document.readyState === 'interactive');
    assert.ok(held, 'the homepage image is pending');
    await page.locator('a[data-i18n="nav.support"]').first().click({ noWaitAfter: true });
    await page.waitForURL(url => url.pathname === '/support/', { waitUntil: 'domcontentloaded' });
  } finally {
    release();
  }
  await page.waitForFunction(() => window.viewSent);
  assert.deepEqual(views, [origin + '/', origin + '/support/']);
});
