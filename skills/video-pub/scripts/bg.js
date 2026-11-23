// bg.js — met une vidéo (ou une image) de fond derrière la scène téléphone, pour que l'accroche continue.
// Paramètres dans l'ancre : #bg=stock/plan.mp4&from=4.9&start=3.5&rate=0.45&scene=sApp
//   la vidéo de fond est à `start` s quand la composition est à `from` s, puis avance à `rate`.
(function () {
  const q = new URLSearchParams(location.hash.slice(1));
  const src = q.get('bg'); if (!src) return;
  const from = +q.get('from') || 0, start = +q.get('start') || 0, rate = +(q.get('rate') || 1);
  const host = document.getElementById(q.get('scene') || 'sApp') || document.getElementById('stage');
  const isImg = /\.(jpe?g|png)$/i.test(src);
  const m = document.createElement(isImg ? 'img' : 'video');
  m.src = src; if (!isImg) { m.muted = true; m.preload = 'auto'; }
  m.style.cssText = 'position:absolute;left:-60px;top:-60px;width:1200px;height:2040px;object-fit:cover;filter:blur(10px) brightness(.5) saturate(1.1);z-index:0;pointer-events:none';
  host.insertBefore(m, host.firstChild);
  [...host.children].forEach(c => { if (c !== m && getComputedStyle(c).position !== 'static') c.style.zIndex = c.style.zIndex || 1; });
  const want = (t) => { const d = m.duration || 99; let x = start + (t - from) * rate; return Math.max(0, Math.min(d - 0.05, x)); };
  const r0 = window.render, a0 = window.renderAsync, ready0 = window.ready;
  window.ready = async () => { if (ready0) await ready0(); if (!isImg && m.readyState < 1) await new Promise(r => m.addEventListener('loadedmetadata', r, { once: true })); };
  window.render = (t) => { r0(t); if (!isImg) m.currentTime = want(t); };
  window.renderAsync = async (t) => { await (a0 || r0)(t);
    if (!isImg) { const x = want(t); if (Math.abs(m.currentTime - x) > 0.001) await new Promise(r => { m.addEventListener('seeked', r, { once: true }); m.currentTime = x; }); }
    await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))); };
})();
