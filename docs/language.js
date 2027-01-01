// Both languages are complete static pages. An explicit choice takes priority
// over the saved preference, including links opened in a new tab.
(() => {
  const page = document.documentElement.lang;
  const url = new URL(location.href);
  const preference = url.searchParams.get('lang');
  const key = 'stageleft.site.language';
  const features = url.pathname.endsWith('/features.html');
  if (features) {
    const linkSection = () => {
      for (const link of document.querySelectorAll('.languages a')) link.hash = location.hash;
    };
    document.addEventListener('DOMContentLoaded', linkSection);
    window.addEventListener('hashchange', linkSection);
  }
  let saved;
  try { saved = localStorage.getItem(key); } catch { /* Private browsing may disable storage. */ }
  const choice = ['en', 'ru'].includes(preference) ? preference : page === 'ru' ? 'ru' : saved;
  if (choice !== 'en' && choice !== 'ru') return;
  try { localStorage.setItem(key, choice); } catch { /* Navigation still works. */ }
  if (choice !== page) {
    const file = features ? 'features.html' : 'index.html';
    const target = new URL(choice === 'ru' ? 'ru/' + file : '../' + file + '?lang=en', url);
    target.hash = url.hash;
    location.replace(target);
  }
})();
