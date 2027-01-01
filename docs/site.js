const views = [...document.querySelectorAll('.views a')];
const shot = document.querySelector('#shot');
const caption = document.querySelector('#caption');
const zoom = document.querySelector('#zoom');
const viewer = document.querySelector('#viewer');
const full = document.querySelector('#full');
const targets = document.querySelector('#targets');
const reset = document.querySelector('#reset');
const sample = document.querySelector('.demo');
const inRussian = document.documentElement.lang === 'ru';
let dwell;
let current;
let selected;

function showExample(url, alt, label) {
  shot.onload = null;
  shot.src = zoom.href = url;
  shot.alt = alt;
  caption.textContent = label;
}

function cancelPeek() {
  clearTimeout(dwell);
  if (!current) return;
  current = null;
  if (selected) return;
  const strip = views[0];
  showExample(strip.href, strip.dataset.alt, strip.dataset.caption);
}

function backToStrip(focus = false) {
  selected = null;
  cancelPeek();
  reset.hidden = true;
  targets.hidden = false;
  const strip = views[0];
  showExample(strip.href, strip.dataset.alt, strip.dataset.caption);
  if (focus) strip.focus({ preventScroll: true });
}

// Keep the sample completely local. A fast pass across a thumbnail should
// neither raise a window nor leave a delayed image over another layout.
targets.hidden = false;
for (const button of targets.querySelectorAll('button')) {
  const { id, name } = button.dataset;
  const peek = 'assets/peek-' + id + '.jpg';
  const front = 'assets/front-' + id + '.jpg';
  function schedule() {
    if (selected || current === button) return;
    cancelPeek();
    current = button;
    const image = new Image();
    image.src = peek;
    dwell = setTimeout(() => {
      if (current !== button || selected || targets.hidden) return;
      const description = inRussian ? name + ' крупным планом' : 'A closer look at ' + name;
      showExample(peek, description, inRussian ? 'Нажмите, чтобы перейти в окно.' : 'Click to bring this window forward.');
    }, 400);
  }
  button.addEventListener('pointerenter', event => { if (event.pointerType !== 'touch') schedule(); });
  button.addEventListener('pointerleave', () => { if (current === button) cancelPeek(); });
  button.addEventListener('focus', () => { if (button.matches(':focus-visible')) schedule(); });
  button.addEventListener('blur', () => { if (current === button) cancelPeek(); });
  button.addEventListener('click', event => {
    selected = button;
    cancelPeek();
    targets.hidden = true;
    reset.hidden = false;
    const label = inRussian ? 'На первом плане — ' + name + '.png' : name + '.png is now in front.';
    showExample(front, label, label);
    if (!event.detail) reset.focus({ preventScroll: true });
  });
}
reset.addEventListener('click', event => backToStrip(!event.detail));
document.addEventListener('keydown', event => {
  if (event.key !== 'Escape' || document.querySelector('dialog[open]')) return;
  if (!sample.matches(':hover, :focus-within') && !current) return;
  if (selected) backToStrip(sample.contains(document.activeElement));
  else cancelPeek();
});

function plainClick(event) {
  return !event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey;
}

function selectView(link) {
  if (link.hasAttribute('aria-current')) {
    if (link === views[0]) backToStrip();
    return;
  }
  cancelPeek();
  selected = null;
  reset.hidden = true;
  targets.hidden = link !== views[0];
  shot.onload = () => {
    if (shot.animate && matchMedia('(prefers-reduced-motion: no-preference)').matches) {
      shot.animate([{ opacity: .6, transform: 'translateY(4px)' }, { opacity: 1, transform: 'none' }],
        { duration: 250, easing: 'ease-out' });
    }
  };
  for (const item of views) item.removeAttribute('aria-current');
  link.setAttribute('aria-current', 'true');
  shot.src = zoom.href = link.href;
  shot.alt = link.dataset.alt;
  caption.textContent = link.dataset.caption;
}

for (const [index, link] of views.entries()) {
  link.addEventListener('click', event => {
    if (!plainClick(event)) return;
    event.preventDefault();
    selectView(link);
  });
  link.addEventListener('keydown', event => {
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    event.preventDefault();
    const offset = event.key === 'ArrowLeft' ? -1 : 1;
    const next = views[(index + offset + views.length) % views.length];
    next.focus();
    selectView(next);
  });
}

zoom.addEventListener('click', event => {
  if (!plainClick(event) || !viewer.showModal) return;
  event.preventDefault();
  full.src = shot.src;
  full.alt = shot.alt;
  viewer.showModal();
});
for (const example of document.querySelectorAll('#key-shot, #dock-shot, #filter-shot, .workspace a')) {
  example.addEventListener('click', event => {
    if (!plainClick(event) || !viewer.showModal) return;
    event.preventDefault();
    full.src = example.href;
    full.alt = example.dataset.alt || example.querySelector('img')?.alt || '';
    viewer.showModal();
  });
}
viewer.addEventListener('click', event => {
  if (event.target === viewer) viewer.close();
});

const watch = document.querySelector('#watch');
const cinema = document.querySelector('#cinema');
const film = document.querySelector('#film');
const playbackError = document.querySelector('#playback-error');

const chapters = [...cinema.querySelectorAll('[data-at]')];
let session;
let localVideo;
let recovering = false;
let requestedTime = 0;

function playFilm() {
  const active = session;
  film.play().catch(error => {
    if (active !== session || !cinema.open || error.name === 'AbortError') return;
    if (film.error) recoverPlayback();
    else playbackError.hidden = false;
  });
}

// Some servers interrupt byte-range requests during an early seek. Retry
// once from a complete, same-origin copy and resume the selected chapter.
async function recoverPlayback() {
  if (!cinema.open || recovering || !session) return;
  if (localVideo || !/^https?:$/.test(location.protocol)) {
    playbackError.hidden = false;
    return;
  }
  const active = session;
  recovering = true;
  requestedTime = film.currentTime || requestedTime;
  try {
    const response = await fetch(watch.href, { signal: active.signal, mode: 'same-origin' });
    if (!response.ok) throw new Error('Film unavailable');
    const data = await response.blob();
    if (active !== session) return;
    localVideo = URL.createObjectURL(data);
    film.src = localVideo;
    film.currentTime = requestedTime;
    playFilm();
  } catch {
    if (active === session) playbackError.hidden = false;
  } finally {
    if (active === session) recovering = false;
  }
}

// Keep the chapter indicator in sync with native scrubbing and replay.
function updateChapter() {
  const time = film.currentTime;
  const active = chapters.find((chapter, i) => {
    const end = chapters[i + 1]?.dataset.at ?? chapter.dataset.until;
    return time >= Number(chapter.dataset.at) && time < Number(end);
  });
  const previous = cinema.querySelector('[aria-current]');
  if (previous === active) return;
  previous?.removeAttribute('aria-current');
  active?.setAttribute('aria-current', 'time');
}

for (const chapter of chapters) {
  chapter.addEventListener('click', () => {
    requestedTime = Number(chapter.dataset.at);
    if (recovering) return;
    film.currentTime = requestedTime;
    playFilm();
  });
}
film.addEventListener('timeupdate', updateChapter);
film.addEventListener('seeked', updateChapter);

watch.addEventListener('click', event => {
  if (!plainClick(event) || !cinema.showModal || !film.canPlayType('video/mp4')) return;
  event.preventDefault();
  playbackError.hidden = true;
  session = new AbortController();
  cinema.showModal();
  // Keep the entire movie off the initial page load, even on a fast connection.
  film.preload = 'auto';
  if (!film.hasAttribute('src')) film.src = watch.href;
  playFilm();
});

film.addEventListener('error', recoverPlayback);
film.addEventListener('playing', () => { playbackError.hidden = true; });
cinema.addEventListener('click', event => {
  if (event.target === cinema) cinema.close();
});
cinema.addEventListener('close', () => {
  session?.abort();
  session = null;
  requestedTime = 0;
  recovering = false;
  film.pause();
  film.removeAttribute('src');
  film.load();
  if (localVideo) URL.revokeObjectURL(localVideo);
  localVideo = null;
  updateChapter();
  watch.focus({ preventScroll: true });
});
