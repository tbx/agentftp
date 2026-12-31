// Makes images/preview.jpg and images/vorschau.jpg (1200 x 630) from the opening of both start pages.
// Start Chrome with --headless=new --remote-debugging-port=9379, then: node source/preview.mjs <folder for the PNG files>
// Then save them as JPG in images/. A changed picture needs a new file name: X and others remember the old one for days.
import fs from 'fs';
const root = new URL('../dist/agentftp/', import.meta.url).href, out = process.argv[2];
const page = (await (await fetch('http://127.0.0.1:9379/json')).json()).find((t) => t.type === 'page');
const socket = new WebSocket(page.webSocketDebuggerUrl); await new Promise((r) => socket.onopen = r);
let n = 0; const open = {};
socket.onmessage = (e) => { const m = JSON.parse(e.data); open[m.id]?.(m.result); };
const send = (method, params = {}) => new Promise((r) => { open[++n] = r; socket.send(JSON.stringify({ id: n, method, params })); });
const wait = (t) => new Promise((r) => setTimeout(r, t)), run = (expression) => send('Runtime.evaluate', { expression });
const css = `header .wrap{padding:44px 64px 0!important;max-width:none!important}header nav,.lang,.burger,.cta,.free{display:none!important}
  .logo{font-size:40px!important;gap:12px!important}.logo img{width:56px!important;height:56px!important}
  .hero{min-height:630px!important}.hero .wrap{max-width:none!important;padding:0 64px 56px!important}
  .hero h1{font-size:86px!important;line-height:.98!important;max-width:none!important}.hero .lede{font-size:31px!important;line-height:1.3!important;margin-top:24px!important;max-width:none!important}`;
await send('Emulation.setDeviceMetricsOverride', { width: 1200, height: 630, deviceScaleFactor: 1, mobile: false });
await send('Page.navigate', { url: root + 'index.html' }); await wait(500);
for (const [file, lang, name, line] of [['index.html', 'en', 'preview', 'Free and open source for the Mac, with MCP for Claude'], ['de/index.html', 'de', 'vorschau', 'Kostenlos und quelloffen für den Mac, mit MCP für Claude']]) {
  await run(`localStorage.setItem('agentftp-lang','${lang}')`);
  await send('Page.navigate', { url: root + file }); await wait(600);
  await run(`{const s=document.createElement('style');s.textContent=${JSON.stringify(css)};document.head.append(s);document.querySelector('.lede').textContent=${JSON.stringify(line)};dispatchEvent(new Event('resize'))}`);
  await wait(1500);
  fs.writeFileSync(`${out}/${name}.png`, Buffer.from((await send('Page.captureScreenshot', { format: 'png' })).data, 'base64'));
}
socket.close();
