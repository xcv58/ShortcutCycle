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
    if (!optimizerOutputs.has(filename)) {
        const capture = nativeImages[filename];
        assert.ok(capture, `${source} is missing from the optimizer and native capture report`);
        assert.equal(createHash('sha256').update(bytes).digest('hex'), capture.sha256,
            `${source} does not match the native capture report`);
    }
    assert.equal(webpWidth(bytes, source), width, source);
}

test('gallery screenshots have real responsive assets and alternative text', () => {
    const optimizerOutputs = new Set(JSON.parse(execFileSync('python3',
        [path.join(root, 'scripts/optimize_images.py'), '--list-output'], { encoding: 'utf8' })));
    const captureReport = path.join(root, 'marketing/screenshots/1.11/capture-report.json');
    const nativeImages = JSON.parse(fs.readFileSync(captureReport, 'utf8')).web_images;
    const gallery = [...pages['index.html'].matchAll(/<a\b(?=[^>]*\bdata-gallery="screenshots")[^>]*>[\s\S]*?<\/a>/g)];
    assert.ok(gallery.length > 0, 'no gallery items found');
    for (const [item] of gallery) {
        const image = item.match(/<img\b[^>]*>/)?.[0];
        assert.ok(image, 'missing gallery image');
        assert.match(image, /\balt="[^"]*[^"\s][^"]*"/);
        assert.match(image, /\bsizes="[^"]+"/);
        const sourceSets = [...item.matchAll(/\b(?:srcset|data-(?:light|dark)-srcset)="([^"]+)"/g)];
        assert.ok(sourceSets.length > 0, 'missing responsive images');
        for (const [, sourceSet] of sourceSets) {
            const sources = sourceSet.split(',').map(entry => entry.trim().split(/\s+/));
            assert.deepEqual(sources.map(([, size]) => size), ['900w', '1800w']);
            for (const [source, width] of sources) {
                const bytes = fs.readFileSync(path.join(root, 'docs', source));
                assertGalleryAsset(source, parseInt(width, 10), bytes, optimizerOutputs, nativeImages);
            }
        }
        for (const [, source] of item.matchAll(/\s(?:src|href|data-(?:light|dark)-(?:src|href))="(assets\/images\/[^"]+)"/g)) {
            assert.ok(fs.statSync(path.join(root, 'docs', source)).isFile(), source);
        }
    }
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

test('Privacy and Support navigation stays on the site from every page', () => {
    for (const [file, page] of Object.entries(pages)) {
        const links = [...page.matchAll(/<a\b([^>]+)>/g)].map(match => match[1]);
        for (const [key, destination] of Object.entries({
            'nav.privacy': 'privacy', 'footer.privacyPolicy': 'privacy', 'nav.support': 'support'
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
