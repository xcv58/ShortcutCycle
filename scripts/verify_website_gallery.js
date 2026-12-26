// Run in a browser on the loaded homepage, with the gallery closed.
// Hold the real GLightbox image callbacks so cached files also exercise the race.
(async () => {
    const pending = new Map();
    const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
    async function until(condition, message) {
        const deadline = performance.now() + 5000;
        while (!condition()) {
            if (performance.now() > deadline) throw new Error(message);
            await wait(20);
        }
    }
    function hold(event) {
        if (!event.target.matches?.('.gslide img')) return;
        event.stopImmediatePropagation();
        pending.set(event.target.closest('.gslide'), event.target);
    }
    function release(slide) {
        pending.get(slide).dispatchEvent(new Event('load'));
    }
    function visible(element) {
        const style = getComputedStyle(element);
        return style.visibility === 'visible' && style.display !== 'none' && Number(style.opacity) > 0;
    }

    document.addEventListener('load', hold, true);
    let gallery;
    try {
        document.querySelector('a.glightbox').click();
        gallery = document.querySelector('.glightbox-container');
        const [first, second] = gallery.querySelectorAll('.gslide');
        const loader = gallery.querySelector('.gloader');
        await until(() => pending.has(first) && pending.has(second), 'Both images must start loading');
        document.removeEventListener('load', hold, true);
        gallery.querySelector('.gnext').click();
        await until(() => second.classList.contains('current') && !first.classList.contains('prev'),
            'Navigation did not finish');
        release(first);
        // Check the incoming animation as well as its final state.
        const end = performance.now() + 650;
        do {
            if (visible(first) || visible(second)) throw new Error('A slide appeared before the selection loaded');
            if (!visible(loader)) throw new Error('The loading indicator disappeared too early');
            await wait(16);
        } while (performance.now() < end);
        release(second);
        await until(() => visible(second) && !visible(first) && !visible(loader)
            && gallery.querySelectorAll('.gslide.current').length === 1, 'Expected Grid View alone');
        return 'PASS: the first image stayed hidden and the loader remained visible until Grid View loaded';
    } finally {
        document.removeEventListener('load', hold, true);
        gallery?.querySelector('.gclose').click();
        if (gallery) await until(() => !gallery.isConnected, 'The gallery failed to close');
    }
})();
