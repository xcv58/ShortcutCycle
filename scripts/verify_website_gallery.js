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
    function fail(slide) {
        const image = pending.get(slide);
        pending.delete(slide);
        image.dispatchEvent(new Event('error'));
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
        if (selected.querySelector('.gslide-description').style.maxWidth) {
            throw new Error('Caption sized before the selected screenshot loaded');
        }
        release(earlier);
        await expectLoaderOnly(650); // Late image's slide or zoom animation
        release(selected);
        await until(() => visible(selected) && !visible(earlier) && !visible(loader)
            && gallery.querySelectorAll('.gslide.current').length === 1, 'Expected the selected image alone');
    }

    function openGallery() {
        pending.clear();
        document.addEventListener('load', hold, true);
        document.querySelector('a.glightbox').click();
        gallery = document.querySelector('.glightbox-container');
        return [...gallery.querySelectorAll('.gslide')];
    }
    async function closeGallery() {
        document.removeEventListener('load', hold, true);
        gallery?.querySelector('.gclose').click();
        if (gallery) await until(() => !gallery.isConnected, 'The gallery failed to close');
    }

    try {
        const slides = openGallery();
        const previous = gallery.querySelector('.gprev');
        await verifySelection(slides[0], slides[1], gallery.querySelector('.gnext'));

        // Wrap backward to exercise the slide keyframes instead of the opening zoom.
        previous.click();
        await until(() => visible(slides[0]) && !slides[1].classList.contains('prev'), 'Expected the first slide');
        document.addEventListener('load', hold, true);
        previous.click();
        await until(() => !slides[0].classList.contains('prev'), 'Wraparound did not finish');
        await verifySelection(slides.at(-1), slides.at(-2), previous);
        await closeGallery();

        // A late 900px preview must not resize the selected full-size caption.
        const [slow, current] = openGallery();
        await until(() => pending.has(slow) && pending.has(current), 'Missing delayed requests');
        fail(slow);
        await until(() => pending.has(slow), 'Missing smaller preview');
        document.removeEventListener('load', hold, true);
        release(current);
        gallery.querySelector('.gnext').click();
        const caption = current.querySelector('.gslide-description');
        // With reduced motion both widths can match the viewport before GLightbox
        // applies its first desktop caption measurement.
        await until(() => visible(current) && !slow.classList.contains('prev')
            && (window.innerWidth <= 768 || (caption.style.maxWidth !== ''
                && caption.offsetWidth === current.querySelector('img').offsetWidth)),
            'Grid View did not settle');
        const width = caption.offsetWidth;
        release(slow);
        await wait(550); // Include the delayed resize and entrance animation.
        if (!visible(current) || caption.offsetWidth !== width) throw new Error('Late preview changed the selection');
        await closeGallery();

        // Fail the first full-size image and both sizes of the preloaded neighbor.
        const [first, second] = openGallery();
        await until(() => pending.has(first) && pending.has(second), 'Missing image requests');
        fail(first);
        fail(second);
        await until(() => pending.has(first) && pending.has(second), 'Missing smaller image fallbacks');
        document.removeEventListener('load', hold, true);
        fail(second);
        release(first);
        await until(() => visible(first), 'The smaller image did not appear');
        const error = () => gallery.querySelector('.screenshot-error');
        if (error() || pending.get(first).naturalWidth !== 900) throw new Error('Preload interrupted the preview');
        gallery.querySelector('.gnext').click();
        await until(() => error() && !visible(gallery.querySelector('.gloader')), 'Failed slide kept loading');
        error().querySelector('button').click();
        await until(() => !error() && visible(second) && second.querySelector('img').naturalWidth === 1800,
            'Retry failed to restore the full screenshot');
        return 'PASS: forward navigation, wraparound, smaller preview, failed preload and retry';
    } finally {
        await closeGallery();
    }
})();
