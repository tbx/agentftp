// English is the main version. German browsers get the German page, a choice made with EN / DE wins.
{
  const key = 'agentftp-lang', german = document.currentScript.dataset.de;
  // Links end with a folder, so the address shows no index.html. Opened as a file or in the preview, a folder needs it.
  const live = location.hostname.endsWith('leingruber.com');
  const full = (url) => live ? url : url.replace(/\/(?=#|$)/, '/index.html');
  if (live && location.pathname.endsWith('/index.html')) history.replaceState(null, '', location.pathname.slice(0, -10) + location.search + location.hash);
  let chosen = null;
  try { chosen = localStorage.getItem(key); } catch {}
  const browser = (navigator.languages?.[0] ?? navigator.language ?? 'en').toLowerCase();
  if (german && (chosen ?? (browser.startsWith('de') ? 'de' : 'en')) === 'de') location.replace(full(german) + location.hash);
  if (!live) addEventListener('DOMContentLoaded', () => {
    for (const link of document.querySelectorAll('a[href]')) {
      const url = link.getAttribute('href');
      if (!/^([a-z]+:|#)/.test(url)) link.setAttribute('href', full(url));
    }
  });
  addEventListener('click', (e) => {
    // A link in the burger menu closes it, also when it leads to a section of the same page.
    e.target.closest?.('nav:popover-open a')?.closest('nav').hidePopover();
    const link = e.target.closest?.('a[data-lang]');
    if (link) try { localStorage.setItem(key, link.dataset.lang); } catch {}
  });
}
