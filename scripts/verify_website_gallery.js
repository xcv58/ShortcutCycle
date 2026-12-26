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

    let gallery;
    async function verifySelection(earlier, selected, button) {
        const loader = gallery.querySelector('.gloader');
        await until(() => pending.has(earlier) && pending.has(selected), 'Both images must start loading');
        document.removeEventListener('load', hold, true);
        async function expectLoaderOnly(duration) {
            const end = performance.now() + duration;
            do {
                if (visible(earlier) || visible(selected)) throw new Error('A slide appeared before the selection loaded');
                if (!visible(loader)) throw new Error('The loading indicator disappeared too early');
                await wait(16);
            } while (performance.now() < end);
        }
        button.click();
        await expectLoaderOnly(400); // Slide transition
        release(earlier);
        await expectLoaderOnly(650); // Late image's slide or zoom animation
        release(selected);
        await until(() => visible(selected) && !visible(earlier) && !visible(loader)
            && gallery.querySelectorAll('.gslide.current').length === 1, 'Expected the selected image alone');
    }

    document.addEventListener('load', hold, true);
    try {
        document.querySelector('a.glightbox').click();
        gallery = document.querySelector('.glightbox-container');
        const slides = [...gallery.querySelectorAll('.gslide')];
        const previous = gallery.querySelector('.gprev');
        await verifySelection(slides[0], slides[1], gallery.querySelector('.gnext'));

        // Wrap backward to exercise the slide keyframes instead of the opening zoom.
        previous.click();
        await until(() => visible(slides[0]) && !slides[1].classList.contains('prev'), 'Expected the first slide');
        document.addEventListener('load', hold, true);
        previous.click();
        await until(() => !slides[0].classList.contains('prev'), 'Wraparound did not finish');
        await verifySelection(slides.at(-1), slides.at(-2), previous);
        return 'PASS: forward and wraparound navigation kept only the loader visible while waiting';
    } finally {
        document.removeEventListener('load', hold, true);
        gallery?.querySelector('.gclose').click();
        if (gallery) await until(() => !gallery.isConnected, 'The gallery failed to close');
    }
})();
