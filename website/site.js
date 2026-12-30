{
  // Beispiel: Freigabe mal Auftrag ergibt Rückfragen, Antwort und Dateiliste. Regeln und Fragen wie in der App.
  const needs = { list: 1, upload: 2, delete: 3 };
  const questions = {
    list: [],
    upload: ['„Sommerfest“ nach „Meine Fotos“ hochladen, in den Ordner /fotos?'],
    delete: [
      'Auf „Meine Fotos“ /fotos/alte-fotos löschen, mit allem darin? Auf dem Server gibt es keinen Papierkorb.',
      'Wirklich endgültig löschen? /fotos/alte-fotos auf „Meine Fotos“ lässt sich danach nicht wiederherstellen.',
    ],
  };
  const done = {
    list: 'Zwei Ordner, galerie und alte-fotos, und die Datei index.html.',
    upload: 'Fertig. Der Ordner liegt jetzt auf deinem Server.',
    delete: 'Erledigt. Der Ordner alte-fotos ist gelöscht.',
  };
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
      : allowed ? 'In Ordnung, ich habe nichts verändert.'
      : level ? 'Das darf ich auf diesem Server nicht. Du kannst es in AgentFTP freigeben.'
      : 'Dieser Server ist für mich gesperrt. Du kannst ihn in AgentFTP freigeben.');
    reply.hidden = !question;
    document.getElementById('files').innerHTML = row('galerie')
      + (ok && ask === 'delete' ? row('alte-fotos', 'gone', 'gelöscht') : row('alte-fotos'))
      + (ok && ask === 'upload' ? row('sommerfest', 'new', 'neu') : '')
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
  // Einstieg: gezeichnete Fotos fliegen vom Vordergrund in die Ferne.
  const canvas = document.getElementById('stream'), ctx = canvas.getContext('2d');
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  // Himmel oben, Himmel unten, Sonne, hinterer Hügel, vorderer Hügel
  const looks = [
    ['#ff7a59', '#ffd36e', '#fff3c4', '#c2386b', '#5b1f5e'],
    ['#38b6ff', '#c9f0ff', '#ffffff', '#1f9d6b', '#0c5a45'],
    ['#ff5fa2', '#ffc2a1', '#fff0d9', '#8a3ffc', '#3b1a86'],
    ['#ffc931', '#fff0a8', '#ff6b3d', '#f08a24', '#a8431a'],
    ['#12c2b0', '#d4ffe9', '#ffffff', '#0f7fa8', '#0a3d66'],
    ['#2940d3', '#ff9ac1', '#ffe3a3', '#5a2aa8', '#1c1450'],
    ['#7be05a', '#f3ffc4', '#ffffff', '#12923a', '#0a4f22'],
  ];
  const photos = looks.map(([a, b, sun, far, near], i) => {
    const c = document.createElement('canvas'); c.width = 480; c.height = 360;
    const g = c.getContext('2d');
    g.beginPath(); g.roundRect(0, 0, 480, 360, 20); g.clip();
    g.fillStyle = '#fff'; g.fillRect(0, 0, 480, 360);
    g.beginPath(); g.roundRect(14, 14, 452, 332, 10); g.clip();
    const sky = g.createLinearGradient(0, 0, 0, 280); sky.addColorStop(0, a); sky.addColorStop(1, b);
    g.fillStyle = sky; g.fillRect(0, 0, 480, 360);
    g.fillStyle = sun; g.beginPath(); g.arc(110 + (i * 67) % 260, 120 + (i * 31) % 50, 38, 0, 7); g.fill();
    g.fillStyle = far; g.beginPath(); g.moveTo(0, 250);
    g.bezierCurveTo(100, 130 + i * 9, 190, 180, 260, 240); g.bezierCurveTo(330, 170, 420, 170 + i * 6, 480, 230);
    g.lineTo(480, 360); g.lineTo(0, 360); g.fill();
    g.fillStyle = near; g.beginPath(); g.moveTo(0, 310);
    g.bezierCurveTo(150, 230, 270, 330, 480, 250 + (i % 3) * 16); g.lineTo(480, 360); g.lineTo(0, 360); g.fill();
    return c;
  });
  const rand = (n) => { const x = Math.sin(n * 91.7) * 43758.5; return x - Math.floor(x); };
  const count = 46;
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
      ctx.fillStyle = 'rgba(0,0,0,.28)';
      ctx.fillRect(-size / 2 + size * .03, -size * .375 + size * .05, size, size * .75);
      ctx.drawImage(photos[i % photos.length], -size / 2, -size * .375, size, size * .75);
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
