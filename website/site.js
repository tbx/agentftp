{
  // Beispiel: Freigabe mal Auftrag ergibt Rückfragen, Antwort und Dateiliste. Regeln und Fragen wie in der App.
  const needs = { list: 1, upload: 2, delete: 3 };
  const text = {
    en: {
      questions: {
        list: [],
        upload: ['Upload “summer-party” to “My Photos”, into the folder /photos?'],
        delete: [
          'Delete /photos/old-photos on “My Photos”, with everything in it? There is no trash on the server.',
          'Really delete it for good? /photos/old-photos on “My Photos” cannot be restored afterwards.',
        ],
      },
      done: {
        list: 'Two folders, gallery and old-photos, and the file index.html.',
        upload: 'Done. The folder is on your server now.',
        delete: 'Done. The folder old-photos is deleted.',
      },
      no: 'All right, I have not changed anything.',
      missing: 'I am not allowed to do that on this server. You can allow it in AgentFTP.',
      locked: 'This server is locked for me. You can open it up in AgentFTP.',
      files: ['gallery', 'old-photos', 'summer-party'], gone: 'deleted', added: 'new',
    },
    de: {
      questions: {
        list: [],
        upload: ['„Sommerfest“ nach „Meine Fotos“ hochladen, in den Ordner /fotos?'],
        delete: [
          'Auf „Meine Fotos“ /fotos/alte-fotos löschen, mit allem darin? Auf dem Server gibt es keinen Papierkorb.',
          'Wirklich endgültig löschen? /fotos/alte-fotos auf „Meine Fotos“ lässt sich danach nicht wiederherstellen.',
        ],
      },
      done: {
        list: 'Zwei Ordner, galerie und alte-fotos, und die Datei index.html.',
        upload: 'Fertig. Der Ordner liegt jetzt auf deinem Server.',
        delete: 'Erledigt. Der Ordner alte-fotos ist gelöscht.',
      },
      no: 'In Ordnung, ich habe nichts verändert.',
      missing: 'Das darf ich auf diesem Server nicht. Du kannst es in AgentFTP freigeben.',
      locked: 'Dieser Server ist für mich gesperrt. Du kannst ihn in AgentFTP freigeben.',
      files: ['galerie', 'alte-fotos', 'sommerfest'], gone: 'gelöscht', added: 'neu',
    },
  }[document.documentElement.lang];
  const { questions, done, files } = text;
  const form = document.querySelector('.demo form'), reply = document.getElementById('reply');
  let yes = 0, no = false; // Antworten auf die Rückfragen
  const row = (name, cls = '', tag = '') =>
    `<li class="${cls}"><span class="icon ${name.includes('.') ? '' : 'folder'}"></span><b>${name}</b>${tag && `<em>${tag}</em>`}</li>`;
  const show = () => {
    const level = +form.elements.level.value, ask = form.elements.ask.value;
    const allowed = level >= needs[ask];
    const question = allowed && !no ? questions[ask][yes] : undefined;
    const ok = allowed && !no && !question;
    document.getElementById('said').textContent = form.querySelector('[name=ask]:checked + span').textContent;
    document.getElementById('answer').textContent = question ?? (ok ? done[ask]
      : allowed ? text.no
      : level ? text.missing
      : text.locked);
    reply.hidden = !question;
    document.getElementById('files').innerHTML = row(files[0])
      + (ok && ask === 'delete' ? row(files[1], 'gone', text.gone) : row(files[1]))
      + (ok && ask === 'upload' ? row(files[2], 'new', text.added) : '')
      + row('index.html');
  };
  form.addEventListener('change', () => { yes = 0; no = false; show(); });
  form.addEventListener('submit', (e) => e.preventDefault());
  reply.addEventListener('click', (e) => {
    const button = e.target.closest('button');
    if (!button) return;
    if ('yes' in button.dataset) yes++; else no = true;
    show();
  });
  show();
}

{
  // Einstieg: gezeichnete Fotos und HTML-Dateien fliegen vom Vordergrund in die Ferne. Alles in Grüntönen.
  const canvas = document.getElementById('stream'), ctx = canvas.getContext('2d');
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const paper = '#f1f8f2';
  const card = (width, height, paint) => {
    const c = document.createElement('canvas'); c.width = width; c.height = height;
    paint(c.getContext('2d')); return c;
  };
  // Himmel oben, Himmel unten, Sonne, hinterer Hügel, vorderer Hügel
  const photos = [
    ['#5cc77c', '#d9f5df', '#ffffff', '#12923a', '#0a4f22'],
    ['#0f7a31', '#8fdca5', '#eafbee', '#0b5a26', '#06331a'],
    ['#b5e8c1', '#f1fbf3', '#5cc77c', '#3fae62', '#0f7a31'],
    ['#0a4f22', '#2fa556', '#c9f2d3', '#0f7a31', '#04260f'],
    ['#8ad65f', '#e6f8d2', '#ffffff', '#3d9b35', '#1a5a22'],
    ['#2fae7d', '#cdf3e2', '#ffffff', '#0f7f5a', '#07452f'],
    ['#d97757', '#fbe3d6', '#fffaf5', '#b85a3c', '#6e2f1c'], // Orange von Claude
    ['#f3c3ab', '#fff3ea', '#d97757', '#d97757', '#a04a2f'],
  ].map(([a, b, sun, far, near], i) => card(480, 360, (g) => {
    g.beginPath(); g.roundRect(0, 0, 480, 360, 20); g.clip();
    g.fillStyle = paper; g.fillRect(0, 0, 480, 360);
    g.beginPath(); g.roundRect(14, 14, 452, 332, 10); g.clip();
    const sky = g.createLinearGradient(0, 0, 0, 280); sky.addColorStop(0, a); sky.addColorStop(1, b);
    g.fillStyle = sky; g.fillRect(0, 0, 480, 360);
    g.fillStyle = sun; g.beginPath(); g.arc(110 + (i * 67) % 260, 120 + (i * 31) % 50, 38, 0, 7); g.fill();
    g.fillStyle = far; g.beginPath(); g.moveTo(0, 250);
    g.bezierCurveTo(100, 130 + i * 9, 190, 180, 260, 240); g.bezierCurveTo(330, 170, 420, 170 + i * 6, 480, 230);
    g.lineTo(480, 360); g.lineTo(0, 360); g.fill();
    g.fillStyle = near; g.beginPath(); g.moveTo(0, 310);
    g.bezierCurveTo(150, 230, 270, 330, 480, 250 + (i % 3) * 16); g.lineTo(480, 360); g.lineTo(0, 360); g.fill();
  }));
  // Blatt, Schrift und Zeichen, Codezeilen, umgeknickte Ecke
  const pages = [
    [paper, '#0f7a31', '#a9dcb7', '#c3e8cd'],
    ['#12923a', '#ffffff', '#6cc98a', '#0a5c25'],
    ['#c5ebce', '#0a4f22', '#7cc793', '#93d3a6'],
    ['#0a4f22', '#c9f2d3', '#2f8a4e', '#2fa556'],
    ['#d97757', '#fffaf5', '#f0b59e', '#b85a3c'],
  ].map(([sheet, ink, line, fold]) => card(330, 430, (g) => {
    g.fillStyle = sheet; g.beginPath(); g.moveTo(20, 0); g.lineTo(240, 0); g.lineTo(330, 90);
    g.lineTo(330, 410); g.arcTo(330, 430, 310, 430, 20); g.lineTo(20, 430); g.arcTo(0, 430, 0, 410, 20);
    g.lineTo(0, 20); g.arcTo(0, 0, 20, 0, 20); g.fill();
    g.fillStyle = fold; g.beginPath(); g.moveTo(240, 0); g.lineTo(240, 74); g.arcTo(240, 90, 256, 90, 16); g.lineTo(330, 90); g.fill();
    g.strokeStyle = ink; g.lineWidth = 22; g.lineCap = g.lineJoin = 'round'; g.beginPath(); // </>
    g.moveTo(104, 140); g.lineTo(52, 190); g.lineTo(104, 240);
    g.moveTo(186, 126); g.lineTo(144, 254);
    g.moveTo(226, 140); g.lineTo(278, 190); g.lineTo(226, 240); g.stroke();
    g.fillStyle = line;
    for (const [x, y, width] of [[44, 300, 150], [76, 334, 190], [76, 368, 120]]) { g.beginPath(); g.roundRect(x, y, width, 16, 8); g.fill(); }
    g.fillStyle = ink; g.font = '800 58px -apple-system, "Helvetica Neue", Arial, sans-serif'; g.fillText('HTML', 40, 82);
  }));
  const cards = [photos[0], pages[0], photos[6], photos[2], pages[1], photos[3], pages[4], photos[4], photos[7], pages[3]];
  const rand = (n) => { const x = Math.sin(n * 91.7) * 43758.5; return x - Math.floor(x); };
  const count = 50; // Vielfaches der Karten, damit die Mischung stimmt
  let w, h, frame = 0, visible = true;

  const draw = (time) => {
    ctx.clearRect(0, 0, w, h);
    const items = [];
    for (let i = 0; i < count; i++) items.push({ i, t: (i / count + time / 42000) % 1 });
    items.sort((a, b) => b.t - a.t); // Fernes zuerst
    for (const { i, t } of items) {
      const u = 1 - t, near = u ** 2.4;
      const x = u * u * (w < 700 ? 1.42 : 1.22) * w + 2 * u * t * .86 * w + t * t * .1 * w;
      const y = u * u * .8 * h + 2 * u * t * .12 * h + t * t * .2 * h;
      const spread = Math.min(w, h) * (.05 + .42 * near);
      const size = Math.min(w * .5, h * .46) * (.05 + .95 * near);
      ctx.save();
      ctx.globalAlpha = Math.min(1, u * 8);
      ctx.translate(x + (rand(i) - .5) * spread, y + (rand(i + 50) - .5) * spread);
      ctx.rotate((rand(i + 99) - .5) * .9 + t * .5);
      const art = cards[i % cards.length], width = size * art.width / 480, height = size * art.height / 480;
      ctx.shadowColor = 'rgba(0,0,0,.3)'; ctx.shadowBlur = size * .05; ctx.shadowOffsetY = size * .03;
      ctx.drawImage(art, -width / 2, -height / 2, width, height);
      ctx.restore();
    }
  };
  const loop = (time) => { draw(time); frame = requestAnimationFrame(loop); };
  const start = () => {
    cancelAnimationFrame(frame);
    if (still.matches) draw(9000); else if (visible) frame = requestAnimationFrame(loop);
  };
  const size = () => {
    const ratio = Math.min(devicePixelRatio, 2);
    w = canvas.clientWidth; h = canvas.clientHeight;
    canvas.width = w * ratio; canvas.height = h * ratio;
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
    draw(still.matches ? 9000 : performance.now());
  };
  new ResizeObserver(size).observe(canvas);
  new IntersectionObserver(([e]) => { visible = e.isIntersecting; start(); }).observe(canvas);
  still.addEventListener('change', start);
}

// Nach dem Klick auf den Download zu den Schritten für macOS.
{
  const started = document.getElementById('started');
  for (const link of document.querySelectorAll('[data-download]')) link.addEventListener('click', () => {
    started.textContent = started.dataset.text;
    setTimeout(() => started.scrollIntoView({ block: 'start' }), 300);
  });
}
