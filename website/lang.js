// English is the main version. German browsers get the German page, a choice made with EN / DE wins.
{
  const key = 'agentftp-lang', german = document.currentScript.dataset.de;
  let chosen = null;
  try { chosen = localStorage.getItem(key); } catch {}
  const browser = (navigator.languages?.[0] ?? navigator.language ?? 'en').toLowerCase();
  if (german && (chosen ?? (browser.startsWith('de') ? 'de' : 'en')) === 'de') location.replace(german + location.hash);
  addEventListener('click', (e) => {
    const link = e.target.closest?.('a[data-lang]');
    if (link) try { localStorage.setItem(key, link.dataset.lang); } catch {}
  });
}
