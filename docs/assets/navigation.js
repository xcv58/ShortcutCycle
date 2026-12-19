// Progressive enhancement: native links stay available if this script cannot run.
(() => {
    const header = document.querySelector('.site-header');
    const control = header?.querySelector('.menu-toggle');
    const panel = header?.querySelector('.mobile-panel');
    const desktop = header?.querySelector('.desktop-controls, .desktop-nav');
    if (!control || !panel || !desktop) return;
    const compact = window.matchMedia('(max-width: 900px)');
    const listeners = new AbortController();
    const options = { signal: listeners.signal };
    let lastHeaderFocus = null;
    let compactLayout = false;
    let initialized = false;

    function desktopFits() {
        const brand = header.querySelector('.logo');
        header.setAttribute('data-header-measuring', '');
        const style = getComputedStyle(header);
        const available = header.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
        const needed = brand.getBoundingClientRect().width + desktop.getBoundingClientRect().width + 44 + 48;
        header.removeAttribute('data-header-measuring');
        return needed <= available;
    }

    function close(returnFocus = false) {
        const wasOpen = !panel.hidden;
        panel.hidden = true;
        control.setAttribute('aria-expanded', 'false');
        if (wasOpen && returnFocus) control.focus();
    }

    function sync(reset = false, preserveMenu = false) {
        const nextCompact = compact.matches || !desktopFits();
        const layoutChanged = initialized && nextCompact !== compactLayout;
        if (initialized && !layoutChanged && !reset) return;
        // Chromium can blur a control as CSS hides it before the media event runs.
        const active = document.activeElement === document.body ? lastHeaderFocus : document.activeElement;
        const inPanel = panel.contains(active);
        const inDesktop = desktop.contains(active);
        const href = active?.getAttribute('href');
        const languageFocused = active?.matches('select');
        const menuFocused = active === control;
        compactLayout = nextCompact;
        initialized = true;
        header.toggleAttribute('data-header-compact', compactLayout);
        if (compactLayout && preserveMenu) open();
        else close();
        control.hidden = !compactLayout;
        if (compactLayout && panel.hidden && (inPanel || inDesktop)) control.focus();
        else if (!compactLayout && (inPanel || menuFocused)) {
            const destination = languageFocused ? desktop.querySelector('select') :
                [...desktop.querySelectorAll('a')].find(link => link.getAttribute('href') === href);
            (destination || desktop.querySelector('a'))?.focus();
        }
        if (layoutChanged) document.dispatchEvent(new Event('header-layout-changed'));
    }

    function open() {
        panel.hidden = false;
        control.setAttribute('aria-expanded', 'true');
    }

    control.addEventListener('click', () => {
        if (panel.hidden) open();
        else close();
    }, options);
    document.addEventListener('keydown', event => {
        if (event.key === 'Escape' && !panel.hidden) {
            event.preventDefault();
            close(true);
        }
    }, options);
    document.addEventListener('click', event => {
        if (!header.contains(event.target)) {
            lastHeaderFocus = null;
            close();
        }
    }, options);
    header.addEventListener('focusin', event => { lastHeaderFocus = event.target; }, options);
    document.addEventListener('focusin', event => {
        if (event.target !== document.body && !header.contains(event.target)) lastHeaderFocus = null;
    }, options);
    header.addEventListener('focusout', event => {
        if (event.relatedTarget && !header.contains(event.relatedTarget)) close();
    }, options);
    panel.addEventListener('click', event => {
        if (!(event.target instanceof Element)) return;
        const link = event.target.closest('a');
        if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button) return;
        const target = new URL(link.href);
        close(link.target === '_blank' || target.origin !== location.origin);
        if (target.origin === location.origin && target.pathname === location.pathname &&
            target.search === location.search && target.hash) {
            const destination = document.getElementById(target.hash.slice(1));
            if (destination) {
                destination.tabIndex = -1;
                destination.focus({ preventScroll: true });
            }
        }
    }, options);
    let pendingSync = null;
    const scheduleSync = () => {
        if (pendingSync !== null) return;
        pendingSync = requestAnimationFrame(() => { pendingSync = null; sync(); });
    };
    const observer = typeof ResizeObserver === 'function' ? new ResizeObserver(scheduleSync) : null;
    [header, header.querySelector('.logo'), desktop].forEach(element => observer?.observe(element));
    compact.addEventListener('change', scheduleSync);
    window.addEventListener('resize', scheduleSync);
    document.fonts?.ready.then(scheduleSync);
    // Update the translated menu and the section position in the same frame.
    document.addEventListener('language-updated', () => sync(), options);
    window.addEventListener('popstate', sync, options);
    window.addEventListener('pageshow', event => { if (event.persisted) sync(true); }, options);
    const fallback = header.querySelector('.navigation-fallback');
    const initialFocus = document.activeElement;
    const focusRemainsInHeader = initialFocus === document.body || header.contains(initialFocus);
    const preserveMenu = fallback?.open && focusRemainsInHeader;
    const preserveFocus = preserveMenu && panel.contains(initialFocus);
    const initialBounds = preserveFocus ? initialFocus.getBoundingClientRect() : null;
    sync(false, preserveMenu);
    if (compactLayout && preserveFocus) {
        initialFocus.focus({ preventScroll: true });
        if (initialBounds.bottom > 0 && initialBounds.top < window.innerHeight) {
            initialFocus.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'instant' });
        }
    }
    if (compactLayout && fallback?.contains(initialFocus)) control.focus({ preventScroll: true });

    return () => {
        listeners.abort();
        control.hidden = true;
        panel.hidden = false;
    };
})();
