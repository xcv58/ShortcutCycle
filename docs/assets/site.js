// Shared site controls; gallery and FAQ behavior activate only where those elements exist.
const localeBaseURL = new URL('locales/', document.currentScript.src);
const siteBaseURL = new URL('../', document.currentScript.src);
const internalPagePaths = new Set(['', 'index.html', 'privacy/', 'privacy/index.html', 'support/', 'support/index.html']
    .map(path => new URL(path, siteBaseURL).pathname));

// Enable active state on iOS
document.addEventListener('touchstart', () => { }, { passive: true });

// Remove preload class to enable transitions after first paint
requestAnimationFrame(() => {
    requestAnimationFrame(() => {
        document.body.classList.remove('preload');
    });
});

const html = document.documentElement;
const themeToggle = document.getElementById('theme-toggle');
const themeSystem = document.getElementById('theme-system');
const preferences = window.ShortcutCyclePreferences;
const themeAnnouncement = document.getElementById('theme-announcement');
const prefersDarkMedia = window.matchMedia('(prefers-color-scheme: dark)');
const screenshotThemeBtns = {
    light: document.getElementById('screenshot-btn-light'),
    dark: document.getElementById('screenshot-btn-dark')
};
const screenshotThemeAnnouncement = document.getElementById('screenshot-theme-announcement');
const screenshotVariantFrames = Array.from(document.querySelectorAll('.screenshot-variant'));
const desktopHoverMedia = window.matchMedia('(hover: hover) and (pointer: fine)');
const languageSelects = Array.from(document.querySelectorAll('.language-select'));
const languageSelect = languageSelects[0];
const languageAnnouncement = document.getElementById('language-announcement');
const languageStatus = document.getElementById('language-status');

function showLanguageStatus(message = '', loading = false) {
    document.querySelectorAll('.language-status').forEach(status => {
        status.textContent = message;
        status.hidden = !message;
    });
    languageSelects.forEach(select => {
        select.setAttribute('aria-busy', String(loading));
        select.closest('.language-selector').classList.toggle('is-loading', loading);
    });
}
const languageStorageKey = 'shortcutcycle-language';
let isScreenshotThemeOverridden = false;
let currentLanguage = 'en';
let languageRequest = 0;
let languageChoicePending = false;
const pendingLanguages = new Map();

const translations = {};
const initialLanguagePreference = html.dataset.language || 'en';
languageSelects.forEach(select => {
    select.replaceChildren(...Object.entries(preferences.languages).map(([code, name]) => {
        const option = new Option(name, code);
        option.lang = code;
        option.dir = code === 'ar' ? 'rtl' : 'ltr';
        return option;
    }));
    select.closest('.language-selector').hidden = false;
});

async function loadLanguage(language) {
    if (translations[language]) return translations[language];
    if (!pendingLanguages.has(language)) {
        const controller = new AbortController();
        const timeout = window.setTimeout(() => controller.abort(), 10000);
        const request = fetch(new URL(`${language}.json`, localeBaseURL), { signal: controller.signal }).then(response => {
            if (!response.ok) throw new Error(`Language unavailable: ${language}`);
            return response.json();
        }).then(strings => {
            translations[language] = strings;
            return strings;
        }).finally(() => {
            window.clearTimeout(timeout);
            pendingLanguages.delete(language);
        });
        pendingLanguages.set(language, request);
    }
    return pendingLanguages.get(language);
}

function saveLanguage(language) {
    try {
        localStorage.setItem(languageStorageKey, language);
    } catch (error) {
        // Preference persistence is best-effort when storage is unavailable.
    }
}

function clearSavedLanguage() {
    try {
        localStorage.removeItem(languageStorageKey);
    } catch (error) {
        // Ignore storage failures.
    }
}

const normalizeLanguage = preferences.normalizeLanguage;

function getTranslationValue(key, language = currentLanguage) {
    return translations[language]?.[key] ?? translations.en?.[key];
}

function translateText(key) {
    const value = getTranslationValue(key);
    return typeof value === 'string' ? value : '';
}

function updateFaqToggleLabel() {
    const btn = document.getElementById('faq-toggle-btn');
    if (!btn) return;
    const isExpanded = btn.dataset.expanded === 'true';
    btn.textContent = translateText(isExpanded ? 'faq.collapseAll' : 'faq.expandAll');
}

function updateScreenshotLabels() {
    screenshotVariantFrames.forEach((frame) => {
        const key = frame.dataset.screenshotKey;
        for (const theme of ['light', 'dark']) {
            const label = translateText(`screenshots.${key}.${theme}`);
            frame.dataset[`${theme}Title`] = label;
            frame.dataset[`${theme}Alt`] = label;
        }
    });
}

function getActiveScreenshotTheme() {
    const activeButton = document.querySelector('.screenshot-theme-btn.active');
    return activeButton?.dataset.screenshotTheme || getResolvedTheme();
}

function applyTranslations() {
    document.title = translateText(document.querySelector('title').dataset.i18n || 'meta.title');

    document.querySelectorAll('[data-i18n]').forEach((element) => {
        element.textContent = translateText(element.dataset.i18n);
    });

    document.querySelectorAll('[data-i18n-html]').forEach((element) => {
        element.innerHTML = translateText(element.dataset.i18nHtml);
    });

    document.querySelectorAll('[data-i18n-content]').forEach((element) => {
        element.setAttribute('content', translateText(element.dataset.i18nContent));
    });

    document.querySelectorAll('[data-i18n-aria-label]').forEach((element) => {
        element.setAttribute('aria-label', translateText(element.dataset.i18nAriaLabel));
    });

    document.querySelectorAll('[data-i18n-title]').forEach((element) => {
        element.setAttribute('title', translateText(element.dataset.i18nTitle));
    });

    document.querySelectorAll('[data-i18n-alt]').forEach((element) => {
        element.setAttribute('alt', translateText(element.dataset.i18nAlt));
    });

    updateFaqToggleLabel();
    updateControls(html.dataset.theme || 'system');
    updateScreenshotLabels();
    if (isScreenshotThemeOverridden) {
        applyScreenshotTheme(getActiveScreenshotTheme());
    } else {
        syncScreenshotThemeWithPage();
    }
}

function updateLanguageLinks() {
    const resourceFolder = { 'zh-Hans': 'zh', 'zh-Hant': 'tw' }[currentLanguage] || 'en';
    document.querySelectorAll('a[href]').forEach(link => {
        const href = link.getAttribute('href');
        if (!href || href.startsWith('#')) return;
        const target = new URL(href, window.location.href);
        if (target.origin === 'https://jenny.media' &&
            ['examples.guide', 'examples.planner'].includes(link.dataset.i18n)) {
            // Reuse the authored path and support section across language switches.
            target.pathname = target.pathname.replace(/^\/(en|zh|tw)\/apps\//, `/${resourceFolder}/apps/`);
            link.href = target.href;
            link.hreflang = resourceFolder === 'en' ? 'en' : currentLanguage;
            return;
        }
        if (target.origin !== siteBaseURL.origin || !internalPagePaths.has(target.pathname)) return;
        link.href = preferences.languageURL(target.href, currentLanguage);
    });
}

async function setLanguage(language, options = {}) {
    let normalizedLanguage = normalizeLanguage(language) || 'en';
    const { persist = false, announce = false } = options;
    const request = ++languageRequest;
    languageChoicePending = persist;
    const needsLoading = !translations.en || !translations[normalizedLanguage];
    let failureMessage = '';
    showLanguageStatus(needsLoading ? translateText('language.loading') || 'Loading translation…' : '', needsLoading);
    if (needsLoading) languageAnnouncement.textContent = languageStatus.textContent;
    try {
        try {
            await Promise.all([loadLanguage('en'), loadLanguage(normalizedLanguage)]);
        } catch (error) {
            if (request !== languageRequest) return false;
            failureMessage = translateText('language.loadFailed') || 'This language could not be loaded. Please try again.';
            if (persist) {
                languageSelects.forEach(select => { select.value = currentLanguage; });
                languageAnnouncement.textContent = failureMessage;
                return false;
            }
            // Keep the readable English HTML if a first-visit language cannot load.
            normalizedLanguage = 'en';
            try { await loadLanguage('en'); } catch { /* Static English content remains usable. */ }
        }
        if (request !== languageRequest) return false;
        currentLanguage = normalizedLanguage;
        html.lang = normalizedLanguage;
        html.dir = normalizedLanguage === 'ar' ? 'rtl' : 'ltr';
        html.setAttribute('data-language', normalizedLanguage);
        languageSelects.forEach(select => { select.value = normalizedLanguage; });
        if (persist) {
            saveLanguage(normalizedLanguage);
            // A direct picker choice also survives reloads when storage is blocked.
            try {
                window.history.replaceState(window.history.state, '', preferences.languageURL(window.location.href, normalizedLanguage));
            } catch { /* Internal links still keep the chosen language. */ }
        }
        if (translations.en) applyTranslations();
        updateLanguageLinks();
        if (announce || needsLoading) languageAnnouncement.textContent = failureMessage || translateText('language.changed');
        document.dispatchEvent(new CustomEvent('language-updated', { detail: normalizedLanguage }));
        return true;
    } finally {
        // An older request must not clear the latest choice's loading feedback.
        if (request === languageRequest) {
            languageChoicePending = false;
            showLanguageStatus(failureMessage);
        }
    }
}

function getStoredTheme() {
    try {
        return preferences.normalizeTheme(localStorage.getItem('theme'));
    } catch (error) {
        return 'system';
    }
}

function getResolvedTheme(theme = html.getAttribute('data-theme') || 'system') {
    return preferences.resolveTheme(theme, prefersDarkMedia.matches);
}

function announceTheme(theme) {
    if (!themeAnnouncement) return;
    themeAnnouncement.textContent = translateText(`theme.${theme}Selected`);
}

function announceScreenshotTheme(theme) {
    if (!screenshotThemeAnnouncement) return;
    screenshotThemeAnnouncement.textContent = translateText(`gallery.${theme}Selected`);
}

function updateScreenshotControls(activeTheme) {
    Object.entries(screenshotThemeBtns).forEach(([theme, btn]) => {
        if (!btn) return;
        const isActive = theme === activeTheme;
        btn.classList.toggle('active', isActive);
        btn.setAttribute('aria-pressed', isActive ? 'true' : 'false');
    });
}

function applyScreenshotTheme(theme, options = {}) {
    if (theme !== 'light' && theme !== 'dark') return;

    const { lock = false, announce = false } = options;

    screenshotVariantFrames.forEach((frame) => {
        const image = frame.querySelector('img');
        const href = frame.dataset[`${theme}Href`];
        const src = frame.dataset[`${theme}Src`];
        const srcset = frame.dataset[`${theme}Srcset`];
        const title = frame.dataset[`${theme}Title`];
        const alt = frame.dataset[`${theme}Alt`];

        if (href) frame.setAttribute('href', href);
        if (title) frame.setAttribute('data-title', title);

        if (!image) return;
        if (src) image.setAttribute('src', src);
        if (srcset) image.setAttribute('srcset', srcset);
        if (alt) image.setAttribute('alt', alt);
    });

    updateScreenshotControls(theme);

    if (lock) isScreenshotThemeOverridden = true;
    if (announce) announceScreenshotTheme(theme);
}

function syncScreenshotThemeWithPage() {
    if (isScreenshotThemeOverridden) return;
    applyScreenshotTheme(getResolvedTheme());
}

function setTheme(theme, shouldAnnounce = true) {
    theme = preferences.normalizeTheme(theme);
    html.setAttribute('data-theme', theme);
    try {
        localStorage.setItem('theme', theme);
    } catch (error) {
        // Theme persistence is best-effort when storage is unavailable.
    }
    updateControls(theme);
    syncScreenshotThemeWithPage();
    if (shouldAnnounce) announceTheme(theme);
}

function updateControls(activeTheme) {
    themeToggle.hidden = false;
    const dark = getResolvedTheme(activeTheme) === 'dark';
    const label = translateText(dark ? 'theme.switchToLight' : 'theme.switchToDark') ||
        (dark ? 'Switch to light mode' : 'Switch to dark mode');
    themeToggle.setAttribute('aria-label', label);
    themeToggle.title = label;
    themeToggle.dataset.resolvedTheme = dark ? 'dark' : 'light';
    themeSystem.disabled = activeTheme === 'system';
    themeSystem.textContent = translateText(activeTheme === 'system' ? 'theme.usingSystem' : 'theme.useSystem') ||
        (activeTheme === 'system' ? 'Following device appearance' : 'Use device appearance');
}

themeToggle.addEventListener('click', () => setTheme(getResolvedTheme() === 'dark' ? 'light' : 'dark'));
themeSystem.addEventListener('click', () => setTheme('system'));

function toggleAllFAQ() {
    const btn = document.getElementById('faq-toggle-btn');
    const details = document.querySelectorAll('details.faq-item');

    const isExpanding = btn.dataset.expanded !== 'true';

    details.forEach(detail => {
        if (isExpanding) {
            detail.setAttribute('open', '');
        } else {
            detail.removeAttribute('open');
        }
    });

    btn.dataset.expanded = isExpanding ? 'true' : 'false';
    updateFaqToggleLabel();
}

async function copyTextToClipboard(text) {
    if (!text) return false;

    if (navigator.clipboard && window.isSecureContext) {
        try {
            await navigator.clipboard.writeText(text);
            return true;
        } catch (error) {
            // Fall through to legacy copy method.
        }
    }

    const textArea = document.createElement('textarea');
    textArea.value = text;
    textArea.setAttribute('readonly', '');
    textArea.style.position = 'fixed';
    textArea.style.top = '-9999px';
    textArea.style.opacity = '0';
    document.body.appendChild(textArea);
    textArea.select();
    textArea.setSelectionRange(0, textArea.value.length);

    let copied = false;
    try {
        copied = document.execCommand('copy');
    } catch (error) {
        copied = false;
    }

    document.body.removeChild(textArea);
    return copied;
}

function enableCommandLinks() {
    document.querySelector('[data-i18n="url.copyOnly"]').hidden = true;
    document.querySelector('[data-i18n="url.intro"]').hidden = false;

    let activeLink;
    let activeTip;
    let hideTimer;

    function hideTip() {
        window.clearTimeout(hideTimer);
        if (activeTip) activeTip.hidden = true;
        activeLink = null;
        activeTip = null;
    }

    function positionTip() {
        if (!activeLink) return;
        const rect = activeLink.getBoundingClientRect();
        if (!rect.height) return hideTip();
        if (rect.bottom < 0 || rect.top > window.innerHeight) {
            // WebKit can focus a link before scrolling it into view. Keep it for the scroll event.
            if (document.activeElement !== activeLink) return hideTip();
            activeTip.hidden = true;
            return;
        }
        activeTip.hidden = false;
        // Keep the whole example usable, including Copy when it stacks below the URL.
        const row = activeLink.closest('.command-example').getBoundingClientRect();
        const above = row.top - 16;
        const below = window.innerHeight - row.bottom - 16;
        activeTip.style.maxHeight = `${Math.max(48, above, below)}px`;
        const { width, height } = activeTip.getBoundingClientRect();
        const center = rect.left + (rect.width - width) / 2;
        const top = above >= height || above >= below ? row.top - height - 8 : row.bottom + 8;
        activeTip.style.left = `${Math.max(8, Math.min(center, window.innerWidth - width - 8))}px`;
        activeTip.style.top = `${top}px`;
    }

    function scheduleHide() {
        // Allow the pointer to move from the link onto the tooltip.
        window.clearTimeout(hideTimer);
        hideTimer = window.setTimeout(() => {
            if (!activeLink?.matches(':hover, :focus-visible') && !activeTip?.matches(':hover')) hideTip();
        }, 120);
    }

    function showTip(link) {
        hideTip();
        activeLink = link;
        activeTip = document.getElementById(link.getAttribute('aria-describedby'));
        activeTip.scrollTop = 0;
        positionTip();
    }

    // Tab can scroll another link under a stationary pointer. WebKit even sends
    // mousemove in this case, so only switch tooltips when the coordinates change.
    let pointerX;
    let pointerY;
    let hoveredLink;
    document.addEventListener('mousemove', event => {
        if (pointerX === event.clientX && pointerY === event.clientY) return;
        pointerX = event.clientX;
        pointerY = event.clientY;
        const link = event.target.closest?.('.command-example a[aria-describedby]');
        if (link && link !== hoveredLink) showTip(link);
        hoveredLink = link;
    });

    document.querySelectorAll('[data-command-url]').forEach(example => {
        const url = new URL(example.textContent);
        const link = document.createElement('a');
        link.href = url.href;
        link.textContent = example.textContent;
        const exportWithPath = url.hostname === 'export-settings' &&
            (url.searchParams.has('path') || url.searchParams.has('file'));
        const tipId = exportWithPath ? 'tip-export-settings-path' : `tip-${url.hostname}`;
        const tip = document.getElementById(tipId) || document.getElementById('tip-open');
        link.setAttribute('aria-describedby', tip.id);
        example.replaceWith(link);

        link.addEventListener('focus', () => {
            hoveredLink = null;
            showTip(link);
        });
        link.addEventListener('mouseleave', () => {
            hoveredLink = null;
            scheduleHide();
        });
        link.addEventListener('blur', scheduleHide);
        link.addEventListener('click', hideTip);
    });
    document.querySelectorAll('.command-tip').forEach(tip => tip.addEventListener('mouseleave', scheduleHide));
    document.addEventListener('keydown', event => {
        if (event.key === 'Escape') hideTip();
    });
    document.addEventListener('language-updated', positionTip);
    window.addEventListener('resize', positionTip);
    window.addEventListener('scroll', positionTip, { passive: true });
}

// Default to readable, copyable text until the browser identifies a Mac.
const urlReference = document.getElementById('url-scheme');
if (urlReference && preferences.isMac(navigator)) enableCommandLinks();

// Copy the exact text shown, including the Terminal wrapper.
document.querySelectorAll('.command-example > code').forEach((code, index) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'copy-command-btn';
    button.dataset.i18n = 'actions.copy';
    button.textContent = 'Copy';
    code.id = `command-${index}`;
    button.setAttribute('aria-describedby', code.id);
    code.after(button);

    let resetTimer;
    button.addEventListener('click', async () => {
        const copied = await copyTextToClipboard(code.textContent);
        button.textContent = copied
            ? translateText('actions.copied') || 'Copied'
            : translateText('actions.copyFailed') || 'Copy failed';
        window.clearTimeout(resetTimer);
        resetTimer = window.setTimeout(() => {
            button.textContent = translateText('actions.copy') || 'Copy';
        }, 1400);
    });
});

// Keep a newer explicit choice when a cached page is restored with Back or Forward.
function refreshLanguagePreference() {
    const language = preferences.detectLanguage(preferences.readStorage(languageStorageKey),
        navigator.languages || [navigator.language || 'en'], preferences.languageHint(window.location.search));
    if (language !== currentLanguage) setLanguage(language, { persist: false, announce: false });
    else updateLanguageLinks();
}
window.addEventListener('pageshow', event => { if (event.persisted) refreshLanguagePreference(); });
window.addEventListener('popstate', () => {
    // Fragment navigation can fire before the language picker has saved its new value.
    if (!languageChoicePending) refreshLanguagePreference();
});
window.addEventListener('storage', event => {
    if (event.key === languageStorageKey || event.key === null) refreshLanguagePreference();
});

// Translation and window resizing can move a section after fragment navigation.
// Stop realigning as soon as the reader interacts with the page again.
function trackSectionNavigation() {
    let hash = location.hash;
    const sources = new Map();

    // The header can collapse and translations can replace a feature card's link.
    function sourceControl(fragment) {
        const container = sources.get(fragment);
        return container?.querySelector('.menu-toggle:not([hidden])') ||
            container?.querySelector(`a[href="${fragment}"]`);
    }

    for (const event of ['wheel', 'touchstart', 'pointerdown', 'keydown']) {
        window.addEventListener(event, () => { hash = ''; }, { passive: true });
    }
    window.addEventListener('hashchange', event => {
        hash = location.hash;
        const active = document.activeElement;
        const destination = document.getElementById(hash.slice(1));
        if (active?.closest('.homepage main > section[id]') && active !== destination) {
            // A reader can tab from FAQ into Automation without changing the URL.
            // Use the departing fragment so Back never leaves a hidden command active.
            const source = sourceControl(new URL(event.oldURL).hash) || document.getElementById('main-content');
            source.focus({ preventScroll: true });
        } else if (active && active === sourceControl(hash)) {
            // Forward can likewise leave focus on the now offscreen header.
            destination?.focus({ preventScroll: true });
        }
    });
    // Repeated clicks on the current fragment do not fire hashchange.
    document.addEventListener('click', event => {
        if (event.defaultPrevented || event.button || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
        const link = event.target.closest?.('a[href^="#"]');
        if (!link) return;
        hash = link.hash;
        const source = link.closest('.site-header, .feature-card');
        if (source && hash !== location.hash) sources.set(hash, source);
    });

    function alignSection() {
        if (!hash || location.hash !== hash) return;
        const section = document.getElementById(hash.slice(1));
        if (!section?.matches('.homepage main > section') || Math.abs(section.getBoundingClientRect().top) < 1) return;
        section.scrollIntoView({ behavior: 'instant' });
    }
    document.addEventListener('language-updated', alignSection);
    document.addEventListener('header-layout-changed', alignSection);
    window.addEventListener('resize', alignSection);
}

if (urlReference) trackSectionNavigation();
setLanguage(initialLanguagePreference, { persist: false, announce: false });

languageSelects.forEach(select => {
    select.addEventListener('change', () => {
        setLanguage(select.value, { persist: true, announce: true });
    });
});

window.ShortcutCycleI18n = {
    setLanguage: (language) => setLanguage(language, { persist: true, announce: false }),
    getLanguage: () => currentLanguage,
    clearSavedLanguage,
    normalizeLanguage
};

// Initialize Theme
const initialTheme = getStoredTheme();
setTheme(initialTheme, false);

Object.entries(screenshotThemeBtns).forEach(([theme, btn]) => {
    if (!btn) return;

    btn.addEventListener('click', () => {
        applyScreenshotTheme(theme, { lock: true, announce: true });
    });

    btn.addEventListener('mouseenter', () => {
        if (!desktopHoverMedia.matches) return;
        applyScreenshotTheme(theme, { lock: true, announce: false });
    });
});

function handleSystemThemeChange() {
    updateControls(html.dataset.theme || 'system');
    syncScreenshotThemeWithPage();
}

if (typeof prefersDarkMedia.addEventListener === 'function') {
    prefersDarkMedia.addEventListener('change', handleSystemThemeChange);
} else if (typeof prefersDarkMedia.addListener === 'function') {
    prefersDarkMedia.addListener(handleSystemThemeChange);
}

// --- Gallery Buttons Interaction ---
const galleryScroller = document.querySelector('.gallery-scroller');
const prevBtn = document.getElementById('gallery-prev');
const nextBtn = document.getElementById('gallery-next');

if (galleryScroller && prevBtn && nextBtn) {
    const screenshots = Array.from(galleryScroller.querySelectorAll('.screenshot-frame'));

    function getCurrentIndex() {
        const scrollLeft = galleryScroller.scrollLeft;
        const scrollerRect = galleryScroller.getBoundingClientRect();
        const scrollerCenter = scrollerRect.left + scrollerRect.width / 2;

        let closestIndex = 0;
        let minDistance = Infinity;

        screenshots.forEach((screenshot, index) => {
            const rect = screenshot.getBoundingClientRect();
            const center = rect.left + rect.width / 2;
            const distance = Math.abs(center - scrollerCenter);

            if (distance < minDistance) {
                minDistance = distance;
                closestIndex = index;
            }
        });

        return closestIndex;
    }

    prevBtn.addEventListener('click', () => {
        const currentIndex = getCurrentIndex();
        const prevIndex = currentIndex === 0 ? screenshots.length - 1 : currentIndex - 1;

        screenshots[prevIndex].scrollIntoView({
            behavior: 'smooth',
            block: 'nearest',
            inline: 'center'
        });
    });

    nextBtn.addEventListener('click', () => {
        const currentIndex = getCurrentIndex();
        const nextIndex = currentIndex === screenshots.length - 1 ? 0 : currentIndex + 1;

        screenshots[nextIndex].scrollIntoView({
            behavior: 'smooth',
            block: 'nearest',
            inline: 'center'
        });
    });
}

// --- Back to Top Button ---
const backToTopBtn = document.getElementById('backToTop');

window.addEventListener('scroll', () => {
    if (window.scrollY > 300) {
        backToTopBtn.classList.add('visible');
    } else {
        backToTopBtn.classList.remove('visible');
    }
});

backToTopBtn.addEventListener('click', () => {
    window.scrollTo({ top: 0 });
});

// Direct media links also work before the player is initialized.
const videoPreviews = document.querySelectorAll('[data-video-preview]');
videoPreviews.forEach((preview) => {
    const video = preview.querySelector('video');
    const link = preview.querySelector('a');
    const poster = preview.querySelector('.video-preview-poster');
    let pendingPlay;
    // Stop the looping hero when the viewer starts another clip.
    video.addEventListener('play', () => {
        videoPreviews.forEach(other => {
            if (other !== preview) other.querySelector('video').pause();
        });
    });
    video.addEventListener('playing', () => {
        if (document.activeElement === link) video.focus({ preventScroll: true });
        if (poster) poster.hidden = true;
        link.hidden = true;
    }, { once: true });
    async function playInline(event) {
        if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button) return;
        event.preventDefault();
        if (!video.hasAttribute('src')) {
            if (poster) video.poster = poster.currentSrc || poster.src;
            video.src = link.href;
        }
        video.controls = true;
        const attempt = video.play();
        pendingPlay = attempt;
        try {
            await attempt;
        } catch (error) {
            if (pendingPlay !== attempt || error.name === 'AbortError') return;
            // Leave the real video link available for the next explicit activation.
            link.removeEventListener('click', playInline);
            if (document.activeElement === video) link.focus({ preventScroll: true });
            video.controls = false;
            video.removeAttribute('src');
            video.load();
        }
    }
    link.addEventListener('click', playInline);
});
