const { test } = require('node:test');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.resolve(__dirname, '..');
const preferencesPath = path.join(root, 'docs/assets/site-preferences.js');
const preferences = require(preferencesPath);
const localesPath = path.join(root, 'docs/assets/locales');
const pages = Object.fromEntries(['index.html', 'privacy/index.html', 'support/index.html'].map(file => [file,
    fs.readFileSync(path.join(root, 'docs', file), 'utf8')]));
const locales = Object.fromEntries(Object.keys(preferences.languages).map(language => [language,
    JSON.parse(fs.readFileSync(path.join(localesPath, `${language}.json`), 'utf8'))]));

function loadCaptureReport(version) {
    return JSON.parse(fs.readFileSync(path.join(root, 'marketing/screenshots', version, 'capture-report.json'), 'utf8'));
}

const originalGallery = loadCaptureReport('1.13');
const captureReport = loadCaptureReport('1.14.1');

function webpWidth(bytes, file) {
    assert.equal(bytes.toString('ascii', 0, 4), 'RIFF', file);
    assert.equal(bytes.toString('ascii', 8, 12), 'WEBP', file);
    switch (bytes.toString('ascii', 12, 16)) {
    case 'VP8 ':
        assert.equal(bytes.readUIntBE(23, 3), 0x9d012a, file);
        return bytes.readUInt16LE(26) & 0x3fff;
    case 'VP8L':
        assert.equal(bytes[20], 0x2f, file);
        return 1 + (bytes.readUInt16LE(21) & 0x3fff);
    case 'VP8X':
        return 1 + bytes.readUIntLE(24, 3);
    default:
        assert.fail(`Unrecognized WebP header in ${file}`);
    }
}

function assertGalleryAsset(source, width, bytes, optimizerOutputs, nativeImages) {
    const filename = path.basename(source);
    const capture = nativeImages[filename];
    assert.ok(capture || optimizerOutputs.has(filename), `${source} is missing from the optimizer and native capture report`);
    if (capture) {
        assert.equal(createHash('sha256').update(bytes).digest('hex'), capture.sha256,
            `${source} does not match the native capture report`);
    }
    assert.equal(webpWidth(bytes, source), width, source);
}

test('gallery screenshots have real responsive assets and alternative text', () => {
    const optimizerOutputs = new Set(JSON.parse(execFileSync('python3',
        [path.join(root, 'scripts/optimize_images.py'), '--list-output'], { encoding: 'utf8' })));
    // Only Groups and Menu Bar were recaptured for 1.14.1.
    const refreshed = ['group-light', 'group-dark', 'menu-bar', 'menu-bar-dark']
        .flatMap(name => [`${name}.webp`, `${name}-small.webp`]);
    assert.deepEqual(Object.keys(captureReport.web_images).sort(), refreshed.sort());
    const nativeImages = { ...originalGallery.web_images, ...captureReport.web_images };
    const gallery = [...pages['index.html'].matchAll(/<a\b(?=[^>]*\bdata-gallery="screenshots")[^>]*>[\s\S]*?<\/a>/g)];
    assert.equal(gallery.length, 6);
    const assets = new Set();
    for (const [item] of gallery) {
        const image = item.match(/<img\b[^>]*>/)?.[0];
        assert.ok(image, 'missing gallery image');
        assert.match(image, /\balt="[^"]*[^"\s][^"]*"/);
        assert.match(image, /\bsizes="[^"]+"/);
        const sourceSets = [...item.matchAll(/\b(?:srcset|data-(?:light|dark)-srcset)="([^"]+)"/g)];
        assert.equal(sourceSets.length, 3, 'expected default, light and dark image sets');
        const key = item.match(/data-screenshot-key="([^"]+)"/)[1];
        for (const theme of ['light', 'dark']) {
            const title = locales.en[`screenshots.${key}.${theme}`];
            assert.ok(title && item.includes(`data-${theme}-title="${title}"`), key);
            assert.ok(item.includes(`data-${theme}-srcset="`), key);
        }
        for (const [, sourceSet] of sourceSets) {
            const sources = sourceSet.split(',').map(entry => entry.trim().split(/\s+/));
            assert.deepEqual(sources.map(([, size]) => size), ['900w', '1800w']);
            for (const [source, width] of sources) {
                const bytes = fs.readFileSync(path.join(root, 'docs', source));
                assets.add(path.basename(source));
                assertGalleryAsset(source, parseInt(width, 10), bytes, optimizerOutputs, nativeImages);
            }
        }
        for (const [, source] of item.matchAll(/\s(?:src|href|data-(?:light|dark)-(?:src|href))="(assets\/images\/[^"]+)"/g)) {
            assert.ok(fs.statSync(path.join(root, 'docs', source)).isFile(), source);
        }
    }
    assert.equal(assets.size, 24, 'expected six distinct pairs, each in two sizes');
    assert.deepEqual([...assets].sort(), Object.keys(nativeImages).sort());
});

test('the enlarged gallery uses the controls provided by the bundled stylesheet', () => {
    const css = fs.readFileSync(path.join(root, 'docs/assets/vendor/glightbox/glightbox.min.css'), 'utf8');
    const skin = pages['index.html'].match(/skin:\s*['"]([\w-]+)['"]/)[1];
    for (const control of ['gclose', 'gprev', 'gnext']) {
        assert.ok(css.includes(`.glightbox-${skin} .${control}`), control);
    }
});

test('shortcut examples match the groups in the screenshots', () => {
    const { groups } = captureReport;
    assert.deepEqual(groups, originalGallery.groups);
    const list = pages['index.html'].match(/<ul class="shortcut-examples">([\s\S]*?)<\/ul>/)[1];
    const examples = [...list.matchAll(/<kbd[^>]*>(.*?)<\/kbd>\s*<strong[^>]*>(.*?)<\/strong>/g)];
    assert.deepEqual(examples.map(([, shortcut, name]) => [shortcut, name]), Object.entries(groups));
    for (const [language, strings] of Object.entries(locales)) {
        const faq = strings['faq.gettingStarted.createAnswer'];
        assert.ok(faq.includes('⌥1') && faq.includes(groups['⌥1']), language);
    }
});

test('the featured demo and its duration match the captured walkthrough', () => {
    const demo = captureReport.featured_demo;
    const url = `assets/videos/${demo.file}`;
    const media = fs.readFileSync(path.join(root, 'docs', url));
    assert.equal(createHash('sha256').update(media).digest('hex'), demo.sha256);
    const section = pages['index.html'].match(/<section id="demos"[\s\S]*?<\/section>/)[0];
    assert.ok(section.includes(`href="${url}"`));
    const seconds = Math.round(demo.frames / demo.fps);
    const duration = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
    assert.ok(section.includes(duration), `Expected the demo badge to show ${duration}`);
});

test('the homepage presents the examples, gallery, features, demo and help in order', () => {
    const home = pages['index.html'];
    const sections = [...home.matchAll(/<section\b[^>]*>[\s\S]*?<\/section>/g)].map(match => match[0]);
    const headings = sections.map(section => section.match(/<h[12]\b[^>]*data-i18n="([^"]+)"/)[1]);
    assert.deepEqual(headings, ['hero.title', 'examples.heading', 'gallery.label', 'features.heading',
        'videos.title', 'faq.title', 'url.title']);
    const [hero, , , features, demo, faq] = sections;
    assert.match(hero, /macOS 14\+/);
    assert.equal((features.match(/class="feature-card"/g) || []).length, 6);
    assert.doesNotMatch(faq, /data-command-url|faq\.automation/);
    const storeTarget = /<a href="(https:\/\/apps\.apple\.com\/app\/shortcutcycle\/id\d+[^"]*)"\s+class="cta-badge-link/;
    assert.match(hero, storeTarget);
    assert.match(demo, storeTarget);
    assert.equal(hero.match(storeTarget)[1], demo.match(storeTarget)[1]);
    assert.ok(demo.search(storeTarget) > demo.indexOf('</video>'));
});

test('both homepage menus link to the three focusable sections', () => {
    const home = pages['index.html'];
    const menus = [...home.matchAll(/<nav\b[^>]*>([\s\S]*?)<\/nav>/g)];
    assert.equal(menus.length, 2);
    for (const [, menu] of menus) {
        const links = [...menu.matchAll(/<a\b[^>]*href="([^"]+)"/g)].map(match => match[1]);
        assert.deepEqual(links, ['#demos', '#faq', '#url-scheme']);
        for (const link of links) {
            const section = home.match(new RegExp(`<section [^>]*id="${link.slice(1)}"[^>]*>`));
            assert.match(section?.[0] || '', /tabindex="-1"/, link);
        }
    }
});

test('the hero and featured demo have separate posters and load video only on demand', () => {
    const page = pages['index.html'];
    const videos = new Set();
    const posters = new Set();
    const demo = page.match(/<section id="demos"[^>]*>([\s\S]*?)<\/section>/)[1];
    assert.equal((demo.match(/data-video-preview/g) || []).length, 1);
    assert.doesNotMatch(demo.split('</a>')[1], /<(h3|p)\b/);

    const previews = [...page.matchAll(/<div\b[^>]*data-video-preview[^>]*>([\s\S]*?)<\/div>/g)];
    assert.equal(previews.length, 2);
    for (const [index, [, preview]] of previews.entries()) {
        const loop = index === 0;
        const player = preview.match(/<video\b[^>]*>/)[0];
        const video = preview.match(/href="(assets\/videos\/[^"?]+\.mp4)/)[1];
        const poster = preview.match(/src="(assets\/images\/[^"?]+\.webp)/)[1];
        assert.match(player, /preload="none"/);
        assert.doesNotMatch(player, /\bsrc=|\bautoplay\b/);
        assert.equal(/\bloop\b/.test(player), loop);
        if (loop) assert.match(player, /\bmuted\b/);
        for (const file of [video, poster]) {
            assert.ok(fs.statSync(path.join(root, 'docs', file)).size > 0, file);
        }
        videos.add(video);
        posters.add(poster);
    }
    assert.equal(videos.size, 2);
    assert.equal(posters.size, 2);
});

test('a native-only gallery asset must match its capture report', () => {
    const source = 'assets/images/native-fixture.webp';
    // These lossless 1×1 WebPs have different pixel colors.
    const bytes = Buffer.from('UklGRhwAAABXRUJQVlA4TA8AAAAvAAAAAAcQ/Y/+ByKi/wEA', 'base64');
    const differentImage = Buffer.from('UklGRhwAAABXRUJQVlA4TA8AAAAvAAAAAAcQ0f/+ByKi/wEA', 'base64');
    const nativeImages = {
        [path.basename(source)]: { sha256: createHash('sha256').update(bytes).digest('hex') },
    };
    const optimizerOutputs = new Set();
    assert.throws(() => assertGalleryAsset(source, 1, differentImage, new Set([path.basename(source)]), nativeImages),
        /does not match the native capture report/);
    assertGalleryAsset(source, 1, bytes, optimizerOutputs, nativeImages);
    assert.throws(() => assertGalleryAsset(source, 1, bytes, optimizerOutputs, {}),
        /missing from the optimizer and native capture report/);
    assert.throws(() => assertGalleryAsset(source, 1, differentImage, optimizerOutputs, nativeImages),
        /does not match the native capture report/);
});

test('website languages match the app resources exactly', () => {
    const appLanguages = fs.readdirSync(path.join(root, 'ShortcutCycle/ShortcutCycle/Resources'))
        .filter(name => name.endsWith('.lproj')).map(name => name.replace('.lproj', '')).sort();
    assert.deepEqual(Object.keys(locales).sort(), appLanguages);
    assert.deepEqual(fs.readdirSync(localesPath).filter(name => name.endsWith('.json')).sort(),
        appLanguages.map(language => `${language}.json`).sort());
});

test('every language has complete copy and preserves markup, links, and literal shortcuts', () => {
    const keys = Object.keys(locales.en).sort();
    const markup = value => value.match(/<[^>]+>/g) || [];
    const literals = value => [...value.matchAll(/<code>(.*?)<\/code>/g)].map(match => match[1]);
    for (const [language, strings] of Object.entries(locales)) {
        assert.deepEqual(Object.keys(strings).sort(), keys, language);
        for (const key of keys) {
            assert.equal(typeof strings[key], 'string', `${language}: ${key}`);
            assert.ok(strings[key].trim(), `${language}: ${key}`);
            assert.deepEqual(markup(strings[key]), markup(locales.en[key]), `${language}: markup in ${key}`);
            assert.deepEqual(literals(strings[key]), literals(locales.en[key]), `${language}: command in ${key}`);
        }
    }
    for (const [file, page] of Object.entries(pages)) {
        for (const [, key] of page.matchAll(/data-i18n(?:-[\w-]+)?="([^"]+)"/g)) {
            assert.ok(Object.hasOwn(locales.en, key), `${file}: missing translation ${key}`);
        }
    }
});

test('automation links lead to the on-page reference in every language', () => {
    const home = pages['index.html'];
    assert.match(home, /<section id="url-scheme"/);
    assert.doesNotMatch(home, /URL_SCHEME\.md/i);
    const links = [...home.matchAll(/<a\b[^>]*href="#url-scheme"[^>]*>/g)];
    assert.equal(links.length, 3); // Desktop and compact navigation, plus the automation feature.
    for (const [link] of links) assert.doesNotMatch(link, /target=/);
    for (const [language, strings] of Object.entries(locales)) {
        assert.match(strings['features.automation.body'], /<a href="#url-scheme">/, language);
        assert.doesNotMatch(JSON.stringify(strings), /URL_SCHEME\.md/i, language);
    }
});

test('command links require a Mac, including when an iPad requests desktop pages', () => {
    assert.equal(preferences.isMac({ userAgentData: { platform: 'macOS' } }), true);
    assert.equal(preferences.isMac({ platform: 'MacIntel', maxTouchPoints: 0 }), true);
    assert.equal(preferences.isMac({ userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)' }), true);
    assert.equal(preferences.isMac({ platform: 'MacIntel', maxTouchPoints: 5,
        userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)' }), false);
    assert.equal(preferences.isMac({ platform: 'MacIntel', userAgent: 'iPad Mobile' }), false);
    assert.equal(preferences.isMac({ platform: 'MacIntel', userAgentData: { platform: 'Android' } }), false);
    for (const platform of ['iPhone', 'iPad', 'Android', 'Win32', 'Linux x86_64', '']) {
        assert.equal(preferences.isMac({ platform }), false, platform);
    }
});

test('reference commands default to plain text and mark only app URLs for linking', () => {
    const home = pages['index.html'];
    assert.doesNotMatch(home, /href="shortcutcycle:/);
    assert.ok(home.includes(`<p data-i18n="url.copyOnly">${locales.en['url.copyOnly']}</p>`));
    assert.ok(home.includes(`<p data-i18n="url.intro" hidden>${locales.en['url.intro']}</p>`));
    const examples = home.matchAll(/<div class="command-example">\s*<code>(.*?)<\/code>/g);
    for (const [, example] of examples) {
        if (example.startsWith('sleep ')) {
            assert.doesNotMatch(example, /data-command-url/);
            continue;
        }
        assert.match(example, /^open "<span data-command-url>shortcutcycle:\/\/[^<"\s]+<\/span>"$/);
        assert.doesNotMatch(example, /\$HOME/);
    }
});

test('command tooltips include permission guidance and describe destructive actions', () => {
    for (const [name, key] of Object.entries({
        open: 'url.open', 'delete-group': 'url.delete',
        'export-settings': 'url.exportDefault', 'export-settings-path': 'url.exportPath',
        'restore-backup': 'url.restoreTip', 'import-settings': 'url.importTip'
    })) {
        const tip = pages['index.html'].split(`id="tip-${name}" role="tooltip" hidden>`)[1]?.split('</div>')[0];
        assert.ok(tip?.includes(locales.en[key]), name);
        assert.ok(tip.includes(locales.en['url.permission']), name);
    }
});

test('each export example explains its overwrite behavior before the command', () => {
    const home = pages['index.html'];
    for (const [key, suffix] of [['url.exportDefault', ''], ['url.exportPath', '?path=~/tmp/ShortcutCycle-Settings.json']]) {
        const before = home.split(`<span data-command-url>shortcutcycle://export-settings${suffix}</span>`);
        assert.equal(before.length, 2, key);
        assert.ok(before[0].replace(/\s+/g, ' ').endsWith(
            `data-i18n="${key}">${locales.en[key]}</p> <div class="command-example"><code>open "`), key);
    }
    assert.match(locales.en['url.exportDefault'], /overwrites .* without asking/);
    assert.match(locales.en['url.exportPath'], /asks before replacing/);
});

// Exercise the real startup and language request handling with a delayed locale response.
async function loadReference({ initialHash = '', navigate, platform = 'iPhone', screenshots = [], resources = [] } = {}) {
    const location = new URL('https://s.jenny.media/?lang=ru' + initialHash);
    const storage = new Map();
    const localStorage = { getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value) };
    const window = Object.assign(new EventTarget(), {
        location, ShortcutCyclePreferences: { ...preferences, readStorage: localStorage.getItem },
        history: { replaceState(state, title, href) { location.href = href; } },
        innerWidth: 1280, innerHeight: 700,
        matchMedia: () => ({ matches: false }),
        setTimeout, clearTimeout
    });
    const scrolled = [];
    const links = new Map();
    const tips = new Map();
    const home = pages['index.html'];
    const examples = [...home.matchAll(/<span data-command-url>([^<]+)<\/span>/g)].map(([, url]) => ({
        textContent: url.replaceAll('&amp;', '&'),
        replaceWith(link) { links.set(link.href, link); }
    }));
    const control = Object.assign(new EventTarget(), {
        dataset: {}, classList: { add() {}, remove() {} }, setAttribute() {}, getAttribute() {}
    });
    const document = Object.assign(new EventTarget(), {
        currentScript: { src: new URL('assets/site.js', location).href },
        documentElement: { ...control, dataset: { language: 'ru' } },
        createElement: () => Object.assign(new EventTarget(), {
            getAttribute(key) { return this[key]; },
            closest(selector) {
                if (selector === '.command-example') return this.row || this;
                if (selector.startsWith('.command-example a')) return this;
                return selector === '.homepage main > section[id]' ? this.section : null;
            },
            setAttribute(key, value) { this[key] = value; }
        }),
        getElementById(id) {
            if (id.startsWith('tip-') && home.includes(`id="${id}"`)) {
                if (!tips.has(id)) tips.set(id, {
                    id, hidden: true, style: {}, getBoundingClientRect: () => ({ width: 320, height: 96 })
                });
                return tips.get(id);
            }
            if (['main-content', 'demos', 'faq', 'url-scheme'].includes(id)) {
                return {
                    id, focus() { document.activeElement = this; },
                    matches: () => true, getBoundingClientRect: () => ({ top: 420 }),
                    scrollIntoView: () => scrolled.push(id)
                };
            }
            return ['language-announcement', 'language-status', 'backToTop', 'theme-toggle', 'theme-system'].includes(id)
                ? control : null;
        },
        querySelectorAll(selector) {
            if (selector === 'a[href]' || selector === '[data-i18n]') return resources;
            if (selector === '.screenshot-variant' || selector === '.glightbox') return screenshots;
            return selector === '[data-command-url]' ? examples : [];
        },
        querySelector: selector => selector === 'title' || selector.startsWith('[data-i18n=') ? control : null
    });
    let release;
    const response = new Promise(resolve => { release = resolve; });
    vm.runInNewContext(fs.readFileSync(path.join(root, 'docs/assets/site.js'), 'utf8'), {
        window, document, location, localStorage, URL, AbortController, CustomEvent, navigator: { platform, languages: ['ru'] },
        requestAnimationFrame() {}, fetch: async url => {
            const language = path.basename(url.pathname, '.json');
            if (language !== 'en') await response;
            return { ok: true, json: () => locales[language] };
        }
    });
    const loaded = new Promise(resolve => document.addEventListener('language-updated', resolve, { once: true }));
    navigate?.(window, hash => {
        window.dispatchEvent(new Event('pointerdown'));
        changeFragment(window, hash);
    }, document);
    release();
    await loaded;
    return { scrolled, links, tips, document, window, storage };
}

function setupGallery(window, document) {
    const setup = [...pages['index.html'].matchAll(/<script>([\s\S]*?)<\/script>/g)]
        .find(([, script]) => script.includes('window.GLightbox'))[1];
    vm.runInNewContext(setup, { window, document, URL });
}

function screenshotLink(key) {
    const image = { setAttribute(name, value) { this[name] = value; } };
    return Object.assign(new EventTarget(), {
        dataset: {
            screenshotKey: key, lightHref: key + '-light.webp', darkHref: key + '-dark.webp',
            lightTitle: locales.en[`screenshots.${key}.light`]
        },
        setAttribute(name, value) {
            if (name === 'data-title') this.dataset.title = value;
            else this[name] = value;
        },
        querySelector: selector => selector === 'img' ? image : null,
        click() { return this.dispatchEvent(new Event('click', { cancelable: true })); }
    });
}

test('translations leave the open gallery intact and late images cannot resize a reopened gallery', async () => {
    const screenshots = [screenshotLink('hud'), screenshotLink('general')];
    const sessions = [];
    await loadReference({
        screenshots,
        navigate(window, _, document) {
            window.GLightbox = ({ elements }) => ({
                on(event, handler) { if (event === 'close') this.close = handler; },
                openAt(index) {
                    this.slide = elements[index];
                    this.captionWidth = 900;
                    // GLightbox's delayed resize writes to the instance's current caption.
                    sessions.push({ viewer: this, finishDetachedImage: () => { this.captionWidth = 0; } });
                }
            });
            setupGallery(window, document);
            assert.equal(screenshots[0].click(), false);
        }
    });
    const first = sessions[0];
    assert.equal(screenshots[0].dataset.title, locales.ru['screenshots.hud.light']);
    assert.equal(first.viewer.slide.title, locales.en['screenshots.hud.light']);
    screenshots[1].click();
    assert.equal(sessions.length, 1, 'only one viewer can be open');
    first.viewer.close();
    screenshots[1].click();
    const second = sessions[1];
    assert.equal(second.viewer.slide.href, 'general-light.webp');
    assert.equal(second.viewer.slide.title, locales.ru['screenshots.general.light']);
    first.finishDetachedImage();
    assert.equal(second.viewer.captionWidth, 900);
    second.viewer.close();
    screenshots[0].click();
    second.finishDetachedImage();
    assert.equal(sessions[2].viewer.captionWidth, 900, 'isolate even without a translation between opens');
});

test('navigating past a slow screenshot keeps only the selected slide visible', () => {
    const links = [screenshotLink('hud'), screenshotLink('grid')];
    const handlers = {};
    let selected;
    let resized;
    const viewer = {
        on(event, handler) { handlers[event] = handler; },
        openAt(index) { selected = index; },
        getActiveSlideIndex() { return selected; },
        getActiveSlide() { return slides[selected]; },
        resize(slide) { resized = slide ?? slides[selected]; }
    };
    setupGallery({ GLightbox: () => viewer }, { querySelectorAll: () => links });
    links[0].click();
    selected = 1;
    // GLightbox applies 'current' before emitting slide_after_load, even when
    // the user has already moved on. Complete the requests in reverse order.
    const slides = links.map(() => {
        const classList = new Set();
        classList.contains = name => classList.has(name);
        classList.remove = (...names) => names.forEach(name => classList.delete(name));
        return { classList };
    });
    function finish(slideIndex) {
        const slideNode = slides[slideIndex];
        slideNode.classList.add('current');
        handlers.slide_after_load({ slideNode, slideIndex });
    }
    slides[0].classList.add('prev');
    viewer.resize(slides[1]);
    viewer.resize();
    assert.equal(resized, undefined, 'do not constrain the caption to the loading placeholder');
    finish(1);
    assert.equal(resized, slides[1]);
    finish(0);
    viewer.resize(slides[0]);
    assert.equal(resized, slides[1], 'a smaller fallback cannot set the active caption width');
    selected = 0;
    viewer.resize(slides[0]);
    assert.equal(resized, slides[0], 'allow resizing the same slide when selected again');
    assert.deepEqual([...slides[0].classList], ['screenshot-ready']);
    assert.deepEqual([...slides[1].classList], ['current', 'screenshot-ready']);
});

test('a failed preload tries its original theme preview once and offers retry only when selected', () => {
    const links = [screenshotLink('hud'), screenshotLink('grid')];
    const thumbnail = links[1].querySelector('img');
    thumbnail.srcset = 'grid-small.webp 900w, grid.webp 1800w';
    links[1].href = 'grid.webp?v=2';
    links[1].dataset.title = 'Grid View Light';
    let errorHandler, selected = 0, notice;
    const events = {};
    const viewer = {
        on(event, handler) { events[event] = handler; },
        openAt(index) { selected = index; },
        getActiveSlideIndex() { return selected; },
        getActiveSlide: () => ({ closest: () => ({ append(panel) { notice = panel; } }) })
    };
    const makeNotice = () => {
        const title = {};
        const button = Object.assign(new EventTarget(), { dataset: {} });
        return Object.assign(new EventTarget(), {
            querySelector: selector => selector === 'strong' ? title : button,
            remove() { notice = null; }
        });
    };
    setupGallery({ GLightbox: () => viewer }, {
        baseURI: 'https://example.com/gallery/',
        querySelectorAll: () => links,
        getElementById: () => ({ firstElementChild: { cloneNode: makeNotice } })
    });
    links[0].click();
    thumbnail.srcset = 'grid-dark-small.webp 900w, grid-dark.webp 1800w';
    const slideNode = {
        isConnected: true, closest: () => null,
        addEventListener(event, handler, capture) {
            assert.equal(event, 'error');
            assert.equal(capture, true);
            errorHandler = handler;
        }
    };
    events.slide_before_load({ slideNode, slideIndex: 1 });
    const requests = [];
    const target = { matches: () => true, set src(url) { requests.push(url); } };
    errorHandler({ target });
    errorHandler({ target });
    assert.deepEqual(requests, ['grid-small.webp']);
    assert.equal(notice, undefined);
    selected = 1;
    events.slide_before_change();
    assert.equal(notice.querySelector('strong').textContent, 'Grid View Light');
    selected = 0;
    events.slide_before_change();
    assert.equal(notice, null);
    selected = 1;
    events.slide_before_change();
    notice.querySelector('button').dispatchEvent(new Event('click'));
    assert.equal(notice, null);
    assert.equal(requests.length, 2);
    const full = new URL(requests[1]);
    assert.equal(full.pathname, '/gallery/grid.webp');
    assert.equal(full.searchParams.get('v'), '2');
    assert.ok(full.searchParams.get('retry'));
    errorHandler({ target });
    const preview = new URL(requests[2]);
    assert.equal(preview.pathname, '/gallery/grid-small.webp');
    assert.equal(preview.searchParams.get('retry'), full.searchParams.get('retry'));
    slideNode.isConnected = false;
    errorHandler({ target });
    assert.equal(notice, null);
});

test('screenshot links still work when the gallery library is unavailable', async () => {
    const link = screenshotLink('hud');
    await loadReference({
        screenshots: [link],
        navigate(window, _, document) { setupGallery(window, document); }
    });
    assert.equal(link.click(), true);
    assert.equal(link.href, 'hud-light.webp');
});

function changeFragment(window, hash) {
    const oldURL = window.location.href;
    window.location.hash = hash;
    window.dispatchEvent(new Event('popstate'));
    window.dispatchEvent(Object.assign(new Event('hashchange'), { oldURL, newURL: window.location.href }));
}

// The test DOM uses EventTarget, which does not bubble events from individual links.
function dispatchFrom(document, target, type, values) {
    const event = Object.assign(new Event(type), values);
    Object.defineProperty(event, 'target', { value: target });
    document.dispatchEvent(event);
}

test('Mac export links use the correct tooltip for each destination and iPhone stays copy-only', async () => {
    const { links } = await loadReference({ platform: 'MacIntel' });
    assert.equal(links.get('shortcutcycle://export-settings')['aria-describedby'], 'tip-export-settings');
    const explicit = links.get('shortcutcycle://export-settings?path=~/tmp/ShortcutCycle-Settings.json');
    assert.equal(explicit['aria-describedby'], 'tip-export-settings-path');
    assert.equal((await loadReference()).links.size, 0);
});

test('keyboard tooltips survive focus before scrolling and stay dismissed after Escape', async () => {
    const { document, window, links, tips } = await loadReference({ platform: 'MacIntel' });
    const link = links.get('shortcutcycle://export-settings');
    const tip = tips.get('tip-export-settings');
    let top = window.innerHeight + 50;
    link.getBoundingClientRect = () => ({ top, bottom: top + 20, height: 20, left: 10, width: 280 });
    document.activeElement = link;
    link.dispatchEvent(new Event('focus'));
    assert.ok(tip.hidden);
    top = 300;
    window.dispatchEvent(new Event('scroll'));
    assert.equal(tip.hidden, false);
    document.dispatchEvent(Object.assign(new Event('keydown'), { key: 'Escape' }));
    window.dispatchEvent(new Event('scroll'));
    assert.ok(tip.hidden);
});

test('scrolling a different export under a stationary pointer preserves the keyboard warning', async () => {
    const { document, window, links, tips } = await loadReference({ platform: 'MacIntel' });
    const focused = links.get('shortcutcycle://export-settings');
    const nearby = links.get('shortcutcycle://export-settings?path=~/tmp/ShortcutCycle-Settings.json');
    const pointer = { clientX: 250, clientY: 481 };
    dispatchFrom(document, { closest: () => null }, 'mousemove', pointer);
    focused.getBoundingClientRect = () => ({ top: 360, bottom: 380, height: 20, left: 80, width: 280 });
    nearby.getBoundingClientRect = () => ({ top: 470, bottom: 490, height: 20, left: 80, width: 420 });
    document.activeElement = focused;
    focused.dispatchEvent(new Event('focus'));
    window.dispatchEvent(new Event('scroll'));
    nearby.dispatchEvent(new Event('mouseenter'));
    dispatchFrom(document, nearby, 'mousemove', pointer);
    assert.equal(tips.get('tip-export-settings').hidden, false);
    assert.ok(tips.get('tip-export-settings-path').hidden);
    dispatchFrom(document, nearby, 'mousemove', { ...pointer, clientX: 252 });
    assert.ok(tips.get('tip-export-settings').hidden);
    assert.equal(tips.get('tip-export-settings-path').hidden, false);
});

test('a tooltip below a URL clears the stacked Copy button', async () => {
    const { document, window, links, tips } = await loadReference({ platform: 'MacIntel' });
    window.innerWidth = 480;
    const link = links.get('shortcutcycle://open-settings');
    link.getBoundingClientRect = () => ({ top: 22, bottom: 40, height: 18, left: 90, width: 260 });
    link.row = { getBoundingClientRect: () => ({ top: 8, bottom: 95 }) };
    link.dispatchEvent(new Event('mouseenter'));
    dispatchFrom(document, link, 'mousemove', { clientX: 150, clientY: 30 });
    const tip = tips.get('tip-open');
    assert.equal(tip.hidden, false);
    assert.ok(parseFloat(tip.style.top) > link.row.getBoundingClientRect().bottom);
});

test('Back and Forward follow the original navigation link even after tabbing into Automation', async () => {
    for (const compact of [false, true]) {
        const { document, window, links } = await loadReference({ platform: 'MacIntel' });
        function focus(options) {
            assert.ok(options.preventScroll);
            document.activeElement = this;
        }
        const menu = { focus, closest: () => null };
        const header = {
            querySelector(selector) {
                if (selector === '.menu-toggle:not([hidden])') return compact ? menu : null;
                return sources.find(link => selector === `a[href="${link.hash}"]`);
            }
        };
        const sources = ['#faq', '#demos', '#url-scheme'].map(hash => ({
            hash, focus,
            closest(selector) {
                if (selector === 'a[href^="#"]') return this;
                return selector.includes('.site-header') ? header : null;
            }
        }));
        for (const source of sources) {
            document.activeElement = source;
            dispatchFrom(document, source, 'click', { button: 0 });
            changeFragment(window, source.hash);
            window.dispatchEvent(new Event('wheel'));
            document.activeElement = links.get('shortcutcycle://export-settings');
            document.activeElement.section = document.getElementById('url-scheme');
            changeFragment(window, '');
            assert.equal(document.activeElement, compact ? menu : source, source.hash);
            changeFragment(window, source.hash);
            assert.equal(document.activeElement.id, source.hash.slice(1));
        }
    }
});

test('Back clears command focus when the fragment has no recorded source', async () => {
    const { document, window, links } = await loadReference({ platform: 'MacIntel', initialHash: '#faq' });
    document.activeElement = links.get('shortcutcycle://export-settings');
    document.activeElement.section = document.getElementById('url-scheme');
    changeFragment(window, '');
    assert.equal(document.activeElement.id, 'main-content');
    assert.match(pages['index.html'], /<main [^>]*id="main-content"[^>]*tabindex="-1"/);
});

test('following a section link during startup preserves a pending language choice', async () => {
    const { window, storage, scrolled } = await loadReference({ navigate(window, go) {
        window.ShortcutCycleI18n.setLanguage('de');
        go('#url-scheme');
    } });
    assert.equal(window.ShortcutCycleI18n.getLanguage(), 'de');
    assert.equal(storage.get('shortcutcycle-language'), 'de');
    assert.equal(window.location.search, '?lang=de');
    assert.equal(window.location.hash, '#url-scheme');
    assert.deepEqual(scrolled, ['url-scheme']);
});

test('a delayed translation preserves bookmarks and the latest section selected during loading', async () => {
    const bookmark = await loadReference({ initialHash: '#url-scheme' });
    assert.deepEqual(bookmark.scrolled, ['url-scheme']);
    const menu = await loadReference({ navigate: (_, go) => go('#url-scheme') });
    assert.deepEqual(menu.scrolled, ['url-scheme']);
    const latest = await loadReference({ navigate(_, go) {
        go('#url-scheme');
        go('#faq');
    } });
    assert.deepEqual(latest.scrolled, ['faq']);
    const manual = await loadReference({ navigate(window, go) {
        go('#url-scheme');
        window.dispatchEvent(new Event('wheel'));
    } });
    assert.deepEqual(manual.scrolled, []);
});

test('menu layout changes keep the section aligned until the user moves on', async () => {
    const { window, document, scrolled } = await loadReference({ navigate: (_, go) => go('#faq') });
    document.dispatchEvent(new Event('header-layout-changed'));
    assert.deepEqual(scrolled, ['faq', 'faq']);
    window.dispatchEvent(new Event('wheel'));
    document.dispatchEvent(new Event('header-layout-changed'));
    assert.deepEqual(scrolled, ['faq', 'faq']);
});

test('a resize within desktop layout follows the selected section until manual scrolling', async () => {
    const { window, scrolled } = await loadReference({ initialHash: '#url-scheme' });
    window.innerWidth = 1512;
    window.dispatchEvent(new Event('resize'));
    assert.deepEqual(scrolled, ['url-scheme', 'url-scheme']);
    window.dispatchEvent(new Event('wheel'));
    window.innerWidth = 920;
    window.dispatchEvent(new Event('resize'));
    assert.equal(scrolled.length, 2);
});

test('group selection guidance covers accent-insensitive matches in the English fallback and reference', () => {
    const guidance = locales.en['url.priority'];
    assert.ok(pages['index.html'].includes(`data-i18n-html="url.priority">${guidance}</p>`));
    assert.match(guidance, /first matching name.*case and accents/);
    assert.match(guidance, /UUID or index from <code>list-groups<\/code>/);
    const reference = fs.readFileSync(path.join(root, 'URL_SCHEME.md'), 'utf8');
    assert.ok(reference.includes('`group=Cafe` selects `Café`'));
});

test('the static URL reference covers every documented command with parser-tested examples', () => {
    const markdown = fs.readFileSync(path.join(root, 'URL_SCHEME.md'), 'utf8');
    const section = pages['index.html'].match(/<section id="url-scheme"[\s\S]*?<\/section>/)[0];
    // URLDocumentationTests runs the Markdown examples through ShortcutCycleURLParser.
    const documented = new Set(markdown.match(/^open "shortcutcycle:\/\/[^"<]+"/gm));
    const examples = [...section.matchAll(/<span data-command-url>(shortcutcycle:\/\/[^<]+)<\/span>/g)]
        .map(([, url]) => `open "${url.replaceAll('&amp;', '&')}"`);
    const action = command => command.match(/shortcutcycle:\/\/([^?"]+)/)[1];
    for (const command of examples) assert.ok(documented.has(command), command);
    assert.deepEqual(new Set(examples.map(action)), new Set([...documented].map(action)));
    assert.ok(section.includes('shortcutcycle-result.json'));
    assert.ok(section.includes('shortcutcycle-dev://'));
});

test('every footer keeps the store, source, privacy and support links together', () => {
    for (const [file, page] of Object.entries(pages)) {
        const footer = page.match(/<footer\b[^>]*>([\s\S]*?)<\/footer>/)[1];
        const links = [...footer.matchAll(/<a\b[^>]*href="([^"]+)"/g)].map(match => match[1]);
        const base = file === 'index.html' ? '' : '../';
        assert.deepEqual(links, [
            'https://apps.apple.com/app/shortcutcycle/id6758281578?mt=12',
            'https://github.com/xcv58/ShortcutCycle',
            base + 'privacy/', base + 'support/'
        ], file);
    }
});

test('Privacy and Support navigation stays on the site from every page', () => {
    for (const [file, page] of Object.entries(pages)) {
        const links = [...page.matchAll(/<a\b([^>]+)>/g)].map(match => match[1]);
        for (const [key, destination] of Object.entries({
            'footer.privacyPolicy': 'privacy', 'nav.support': 'support',
            ...(file === 'index.html' ? {} : { 'nav.privacy': 'privacy' })
        })) {
            const matching = links.filter(attributes => attributes.includes(`data-i18n="${key}"`));
            assert.ok(matching.length, `${file}: missing ${key} link`);
            for (const attributes of matching) {
                const href = attributes.match(/href="([^"]+)"/)[1];
                assert.equal(path.resolve(root, 'docs', path.dirname(file), href),
                    path.join(root, 'docs', destination), `${file}: ${key} destination`);
                assert.ok(!attributes.includes('target='), `${file}: internal navigation opens a new tab`);
            }
        }
    }
});

test('nested pages have valid assets, page metadata, and readable English without JavaScript', () => {
    for (const name of ['privacy', 'support']) {
        const page = pages[`${name}/index.html`];
        assert.match(page, new RegExp(`<title data-i18n="${name}\\.meta\\.title">`));
        assert.ok(page.includes(`href="https://s.jenny.media/${name}/"`));
        assert.ok(page.includes(`data-i18n="${name}.title">${locales.en[`${name}.title`]}</h1>`));
        assert.ok(page.includes('aria-current="page"'));
        for (const [, asset] of page.matchAll(/(?:src|href)="(\.\.\/assets\/[^"]+)"/g)) {
            assert.ok(fs.existsSync(path.resolve(root, 'docs', name, asset)), `${name}: missing ${asset}`);
        }
    }
    assert.ok(pages['privacy/index.html'].includes(locales.en['privacy.collection.summary']));
    assert.ok(pages['privacy/index.html'].includes(locales.en['privacy.updated']));
    assert.match(pages['support/index.html'], /aria-describedby="report-destination"/);
});

test('language detection handles regional variants and explicit script tags', () => {
    for (const [input, output] of Object.entries({
        'de-AT': 'de', 'fr-CA': 'fr', 'es-MX': 'es', 'pt-PT': 'pt-BR',
        'pt_BR': 'pt-BR', 'zh-TW': 'zh-Hant', 'zh-HK': 'zh-Hant',
        'zh-MO': 'zh-Hant', 'zh-CN': 'zh-Hans', 'zh-Hans-TW': 'zh-Hans',
        'zh-Hant-CN': 'zh-Hant', 'ar-EG': 'ar', 'EN-us': 'en'
    })) assert.equal(preferences.normalizeLanguage(input), output, input);
    assert.equal(preferences.normalizeLanguage('english'), null);
    assert.equal(preferences.detectLanguage('ja', ['de-DE']), 'ja');
    assert.equal(preferences.detectLanguage('invalid', ['sv-SE', 'nl-BE', 'fr']), 'nl');
    assert.equal(preferences.detectLanguage(null, ['sv-SE']), 'en');
    assert.equal(preferences.detectLanguage(null, []), 'en');
});

test('appearance follows the device unless a valid explicit theme is chosen', () => {
    for (const theme of [null, undefined, '', 'invalid', 'system']) {
        assert.equal(preferences.normalizeTheme(theme), 'system');
        assert.equal(preferences.resolveTheme(theme, true), 'dark');
        assert.equal(preferences.resolveTheme(theme, false), 'light');
    }
    assert.equal(preferences.resolveTheme('light', true), 'light');
    assert.equal(preferences.resolveTheme('dark', false), 'dark');
});

test('first paint survives blocked storage and sets Arabic direction before rendering', () => {
    const htmlElement = { dataset: {} };
    const context = {
        document: { documentElement: htmlElement }, navigator: { languages: ['ar-SA'] },
        localStorage: { getItem() { throw new Error('Storage blocked'); } }
    };
    vm.runInNewContext(fs.readFileSync(preferencesPath, 'utf8'), context);
    assert.equal(htmlElement.lang, 'ar');
    assert.equal(htmlElement.dir, 'rtl');
    assert.equal(htmlElement.dataset.theme, 'system');
    context.localStorage.getItem = key => key === 'theme' ? 'dark' : 'zh-Hant';
    vm.runInNewContext(fs.readFileSync(preferencesPath, 'utf8'), context);
    assert.equal(htmlElement.lang, 'zh-Hant');
    assert.equal(htmlElement.dir, 'ltr');
    assert.equal(htmlElement.dataset.theme, 'dark');
});


test('directory language hints accept canonical catalogs and preserve saved choices', () => {
    for (const language of Object.keys(preferences.languages)) {
        assert.equal(preferences.languageHint(`?ref=apps&lang=${language}`), language);
        assert.equal(preferences.detectLanguage(null, ['en-US'], language), language);
        assert.equal(preferences.detectLanguage('de', ['en-US'], language), 'de');
    }
    for (const invalid of ['zh-TW', 'ZH-Hant', 'en-US', 'english', '', 'missing']) {
        assert.equal(preferences.languageHint(`?lang=${invalid}`), null, invalid);
    }
    assert.equal(preferences.detectLanguage(null, ['fr-CA'], preferences.languageHint('?lang=zh-TW')), 'fr');
    assert.equal(preferences.detectLanguage('invalid', ['en-US'], 'zh-Hant'), 'zh-Hant');
});

test('first paint persists a valid directory hint without changing the URL', () => {
    const stored = {};
    const location = {search:'?ref=apps&lang=zh-Hant', href:'https://s.jenny.media/?ref=apps&lang=zh-Hant#faq'};
    const context = {
        URLSearchParams, location, document:{documentElement:{dataset:{}}}, navigator:{languages:['en-US']},
        localStorage:{getItem:key=>stored[key] || null,setItem:(key,value)=>{stored[key]=value;}}
    };
    vm.runInNewContext(fs.readFileSync(preferencesPath, 'utf8'), context);
    assert.equal(context.document.documentElement.lang, 'zh-Hant');
    assert.equal(stored['shortcutcycle-language'], 'zh-Hant');
    assert.equal(location.href, 'https://s.jenny.media/?ref=apps&lang=zh-Hant#faq');
    stored['shortcutcycle-language']='en';
    vm.runInNewContext(fs.readFileSync(preferencesPath, 'utf8'), context);
    assert.equal(context.document.documentElement.lang, 'en');
    assert.equal(stored['shortcutcycle-language'], 'en');
    context.localStorage={getItem(){throw Error('Blocked');},setItem(){throw Error('Blocked');}};
    vm.runInNewContext(fs.readFileSync(preferencesPath, 'utf8'), context);
    assert.equal(context.document.documentElement.lang, 'zh-Hant');
});

test('public App Store destinations leave storefront selection to Apple', () => {
    for (const [file,page] of Object.entries(pages)) assert.doesNotMatch(page, /https:\/\/apps\.apple\.com\/us\/app\//, file);
});


test('language links retain unrelated parameters and fragments with canonical choices only', () => {
    assert.equal(preferences.languageURL('https://s.jenny.media/privacy/?ref=apps&lang=zh-Hant#permissions', 'en'),
        'https://s.jenny.media/privacy/?ref=apps&lang=en#permissions');
    assert.equal(preferences.languageURL('https://s.jenny.media/support/?message=a%26b#contact', 'zh-Hans'),
        'https://s.jenny.media/support/?message=a%26b&lang=zh-Hans#contact');
    assert.equal(preferences.languageURL('https://s.jenny.media/?ref=apps#faq', 'zh-TW'),
        'https://s.jenny.media/?ref=apps#faq');
});

const origin = 'https://s.jenny.media';
const docs = path.join(root, 'docs');
const read = file => fs.readFileSync(path.join(docs, file), 'utf8');
const loader = read('analytics.js');

function visit(url, canonical, referrer = '') {
  const scripts = [];
  // An image is still pending. The browser has not fired window.load.
  const window = new EventTarget();
  const document = {
    referrer,
    querySelector: selector => selector === 'link[rel="canonical"]' && canonical ? { href: canonical } : null,
    createElement: tag => ({ tag }),
    head: { appendChild: script => scripts.push(script) }
  };
  vm.runInNewContext(loader, { URL, location: new URL(url), document, window });
  return { scripts, queue: window.vaq };
}

test('the production SDK counts only the canonical page, even with late loading and hash navigation', () => {
  const canonical = origin + '/support/';
  const url = canonical + '?private=value#anchor';
  const { scripts, queue } = visit(url, canonical, 'https://jenny.media/');
  assert.deepEqual(scripts, [{ tag: 'script', src: '/_vercel/insights/script.js', async: true }]);
  assert.equal(queue.length, 1);
  const [command, filter] = queue[0];
  assert.equal(command, 'beforeSend');
  assert.equal(filter({ type: 'event', url }), null);
  assert.equal(filter({ type: 'pageview', url }).url, canonical);
  assert.equal(filter({ type: 'pageview', url: canonical + '#other' }), null);
});

test('start before window.load and accept direct, origin-only and internal referrals', () => {
  for (const referrer of ['', 'https://search.example/', origin + '/support/']) {
    const { scripts, queue } = visit(origin + '/', origin + '/', referrer);
    assert.equal(scripts.length, 1, referrer);
    assert.equal(queue[0][0], 'beforeSend');
  }
});

test('skip previews, unknown routes and referrals containing private details', () => {
  for (const args of [
    ['http://localhost:3000/', origin + '/'],
    ['https://preview.vercel.app/', 'https://preview.vercel.app/'],
    [origin + '/unknown/', origin + '/'],
    [origin + '/', null],
    [origin + '/', origin + '/', origin + '/?email=private'],
    [origin + '/', origin + '/', origin + '/#private'],
    [origin + '/', origin + '/', 'https://search.example/inbox/123'],
    [origin + '/', origin + '/', 'https://search.example/?private=yes'],
    [origin + '/', origin + '/', origin + '.example/private'],
    [origin + '/', origin + '/', origin + ':8443/private'],
  ]) {
    assert.deepEqual(visit(...args).scripts, []);
  }
});

function checkPage(file, canonical) {
  const html = read(file);
  assert.equal((html.match(/<script[^>]+src="(?:\.\.\/|\/)?analytics\.js"/g) || []).length, 1, file);
  assert.ok(html.includes('name="referrer" content="strict-origin"'), file);
  assert.ok(html.includes('rel="canonical" href="' + canonical + '"'), file);
  assert.equal(visit(canonical, canonical).scripts.length, 1, file);
  return html;
}

test('all product pages are covered, with no collection on the trial form or verification page', () => {
  const home = checkPage('index.html', origin + '/');
  for (const dir of ['support/', 'privacy/']) checkPage(dir + 'index.html', origin + '/' + dir);
  for (const file of ['v2ex/index.html', 'googlef6abc303c59d9f23.html']) {
    assert.doesNotMatch(read(file), /analytics\.js|_vercel\/insights/);
  }
  const examples = home.split('id="comparison"')[1].split('</section>')[0];
  for (const [key, resource] of [['guide', 'guides/switch-between-selected-mac-apps'], ['planner', 'tools/mac-shortcut-planner']]) {
    assert.ok(examples.includes('href="https://jenny.media/en/apps/' + resource + '/" hreflang="en" data-i18n="examples.' + key + '"'));
  }
  for (const name of fs.readdirSync(path.join(docs, 'assets/locales')).filter(file => file.endsWith('.json'))) {
    const copy = JSON.parse(read('assets/locales/' + name));
    assert.ok(copy['examples.guide'] && copy['examples.planner'], name);
    assert.match(copy['privacy.analytics'], /Vercel Web Analytics/, name);
  }
});

test('support includes working English fallback links outside the translated answers', () => {
    const support = pages['support/index.html'];
    for (const [key, resource, label] of [
        ['faq.gettingStarted.createAnswer', 'guides/switch-between-selected-mac-apps/#create-a-group', 'examples.guide'],
        ['support.shortcuts.answer', 'tools/mac-shortcut-planner/', 'examples.planner'],
    ]) {
        const answer = support.split('data-i18n-html="' + key + '"')[1].split('</details>')[0];
        // Translation replaces the answer's HTML. The link must survive as its sibling.
        assert.ok(answer.includes('</p><p><a href="https://jenny.media/en/apps/' + resource + '" hreflang="en" data-i18n="' + label + '">'));
        for (const [lang, strings] of Object.entries(locales)) assert.ok(strings[label], lang);
    }
});

test('homepage and support links follow each language change and retain the guide section', async () => {
    const resources = Object.values(pages).flatMap(html => Array.from(
        html.matchAll(/<a href="(https:\/\/jenny\.media\/en\/apps\/[^"]+)" hreflang="en" data-i18n="(examples\.(?:guide|planner))"/g),
        ([, href, i18n]) => ({ href, hreflang: 'en', dataset: { i18n }, getAttribute(key) { return this[key]; } })
    ));
    assert.equal(resources.length, 4);
    const originals = resources.map(link => link.href);
    const { window } = await loadReference({ resources });
    for (const lang of ['zh-Hans', 'zh-Hant', 'de', 'zh-CN', 'en']) {
        await window.ShortcutCycleI18n.setLanguage(lang);
        const locale = preferences.normalizeLanguage(lang);
        const [folder, hreflang] = {
            'zh-Hans': ['zh', 'zh-Hans'], 'zh-Hant': ['tw', 'zh-Hant']
        }[locale] || ['en', 'en'];
        resources.forEach((link, i) => {
            assert.equal(link.href, originals[i].replace('/en/', '/' + folder + '/'));
            assert.equal(link.hreflang, hreflang);
            assert.equal(link.textContent, locales[locale][link.dataset.i18n]);
            if (folder !== 'en') assert.doesNotMatch(link.textContent, /英文/);
        });
    }
});
