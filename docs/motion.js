// Scenes are short, silent excerpts. Load the movie only when the example is in view.
(() => {
  const ru = document.documentElement.lang === 'ru';
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const playLabel = ru ? 'Воспроизвести' : 'Play';
  const pauseLabel = ru ? 'Пауза' : 'Pause';
  const replayLabel = ru ? 'Повторить' : 'Replay';
  let active;
  const pauseAll = () => active?.pause();
  const contents = document.querySelector('#contents');
  if (contents) {
    const links = [...contents.querySelectorAll('a')];
    const sections = links.map(link => document.getElementById(link.hash.slice(1)));
    let last;
    let pending = false;
    const markSection = () => {
      pending = false;
      const limit = Math.min(innerHeight * .25, 160);
      let index = 0;
      while (index + 1 < sections.length && sections[index + 1].getBoundingClientRect().top <= limit) index++;
      if (last === links[index]) return;
      last?.removeAttribute('aria-current');
      last = links[index];
      last.setAttribute('aria-current', 'location');
      if (contents.scrollHeight > contents.clientHeight) {
        const { top, bottom } = last.getBoundingClientRect();
        const bounds = contents.getBoundingClientRect();
        if (top < bounds.top) contents.scrollTop += top - bounds.top;
        if (bottom > bounds.bottom) contents.scrollTop += bottom - bounds.bottom;
      }
    };
    const refresh = () => {
      if (!pending) requestAnimationFrame(markSection);
      pending = true;
    };
    window.addEventListener('scroll', refresh, { passive: true });
    window.addEventListener('resize', refresh);
    markSection();
  }

  const visibility = new IntersectionObserver(entries => {
    for (const { target, intersectionRatio } of entries) {
      if (intersectionRatio < .05) target.querySelector('video').pause();
      if (intersectionRatio < .48 || !target.hasAttribute('data-autoplay')) continue;
      target.removeAttribute('data-autoplay');
      if (!active && !document.hidden && !reduce.matches && !navigator.connection?.saveData &&
          !document.querySelector('dialog[open]')) target.querySelector('.motion-toggle').click();
    }
  }, { threshold: [0, .05, .48] });

  for (const section of document.querySelectorAll('[data-showcase]')) {
    const screen = section.querySelector('.motion-screen');
    const movie = screen.querySelector('video');
    const supportsVideo = Boolean(movie.canPlayType('video/mp4'));
    if (!supportsVideo && section.hasAttribute('data-manual')) continue;
    const toggle = screen.querySelector('.motion-toggle');
    const choices = section.querySelector('.scene-choices');
    const buttons = [...choices.querySelectorAll('[data-from]')];
    const poster = screen.querySelector('.motion-poster');
    const manual = section.hasAttribute('data-manual');
    const back = choices.querySelector('.still-toggle');
    const still = section.querySelector('.example-frame > a');
    let from = Number(screen.dataset.from);
    let to = Number(screen.dataset.to);
    const caption = section.querySelector('figcaption');
    const description = caption?.textContent;
    let frame;
    let state = 'idle';
    movie.muted = true;
    toggle.hidden = !supportsVideo;
    choices.hidden = false;
    if (!manual && supportsVideo) screen.setAttribute('data-autoplay', '');
    visibility.observe(screen);

    function showState(value) {
      state = value;
      screen.dataset.state = value;
      toggle.setAttribute('aria-label', value === 'playing' ? pauseLabel : value === 'ended' ? replayLabel : playLabel);
    }

    function progress() {
      if (movie.paused || movie.seeking) {
        if (!movie.paused) frame = requestAnimationFrame(progress);
        return;
      }
      const elapsed = movie.currentTime - from;
      if (elapsed >= 0 && movie.readyState >= 2) {
        screen.classList.add('in-motion');
        screen.style.setProperty('--played', Math.min(1, elapsed / (to - from)).toFixed(3));
        screen.classList.toggle('has-result', elapsed > 1.65);
      }
      // End on the final still, before a frame from the next chapter can appear.
      if (movie.currentTime >= to - .055) {
        movie.pause();
        showState('ended');
        screen.style.setProperty('--played', '1');
        return;
      }
      frame = requestAnimationFrame(progress);
    }

    function start(restart = false) {
      if (!supportsVideo) return;
      screen.removeAttribute('data-autoplay');
      screen.querySelector('.motion-error').hidden = true;
      if (active && active !== movie) active.pause();
      active = movie;
      if (!movie.hasAttribute('src')) movie.src = screen.dataset.file;
      if (restart || state === 'ended' || state === 'idle') {
        screen.classList.remove('in-motion', 'has-result');
        screen.style.setProperty('--played', '0');
        movie.currentTime = from;
      }
      showState('playing');
      movie.play().catch(error => {
        if (error.name === 'AbortError') return;
        if (active === movie) active = null;
        showState('idle');
        if (error.name !== 'NotAllowedError') screen.querySelector('.motion-error').hidden = false;
      });
    }

    movie.addEventListener('playing', () => {
      if (active !== movie || document.hidden) { movie.pause(); return; }
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(progress);
    });
    movie.addEventListener('pause', () => {
      if (!movie.paused) return;
      if (active === movie) active = null;
      cancelAnimationFrame(frame);
      if (state === 'playing') showState('paused');
    });
    movie.addEventListener('ended', () => showState('ended'));
    toggle.addEventListener('click', () => movie.paused ? start() : movie.pause());
    for (const [index, button] of buttons.entries()) {
      button.addEventListener('click', () => {
        const previous = choices.querySelector('[aria-pressed="true"]');
        if (previous === button && !movie.paused) { movie.pause(); return; }
        previous?.setAttribute('aria-pressed', 'false');
        button.setAttribute('aria-pressed', 'true');
        from = Number(button.dataset.from);
        to = Number(button.dataset.to);
        if (manual) {
          screen.hidden = back.hidden = false;
          still.hidden = true;
          caption.textContent = button.dataset.summary;
        } else if (button.dataset.poster) {
          poster.src = button.dataset.poster;
          for (const copy of section.querySelectorAll('.scene-copy')) {
            copy.hidden = copy.id !== button.getAttribute('aria-controls');
          }
        }
        start(true);
      });
      button.addEventListener('keydown', event => {
        const offset = { ArrowRight: 1, ArrowLeft: -1 }[event.key];
        if (!offset) return;
        event.preventDefault();
        const next = buttons[(index + offset + buttons.length) % buttons.length];
        next.focus();
        next.click();
      });
    }
    back?.addEventListener('click', () => {
      movie.pause();
      screen.hidden = back.hidden = true;
      still.hidden = false;
      caption.textContent = description;
      const last = choices.querySelector('[aria-pressed="true"]');
      last?.setAttribute('aria-pressed', 'false');
      last?.focus({ preventScroll: true });
    });
  }

  window.addEventListener('pagehide', pauseAll);
  document.addEventListener('visibilitychange', () => { if (document.hidden) pauseAll(); });
  reduce.addEventListener('change', () => { if (reduce.matches) pauseAll(); });
  for (const dialog of document.querySelectorAll('dialog')) {
    new MutationObserver(() => { if (dialog.open) pauseAll(); })
      .observe(dialog, { attributes: true, attributeFilter: ['open'] });
  }
})();
