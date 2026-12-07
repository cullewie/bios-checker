// cullewie's BIOS checker: the page. Checker.ps1 sends Read-Bios.ps1's result ({type:'result', data}); this page
// compares each setting with its target and names the values. In a browser without the window (no chrome.webview)
// it shows window.DEMO, if a preview set it.
'use strict';
const $ = (id) => document.getElementById(id);
const esc = (s) => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const wv = window.chrome && window.chrome.webview;
const post = (m) => { if (wv) wv.postMessage(m); };

// ---------- the logo: the FV mark of cullewie's progress, cut into an ice-blue shader tile ----------
const FV = { a: 'M8 16 L78.9 16 L22.4 42.6 Z', b: 'M81.5 28 L48 90 L28.1 53.2 Z', cut: 'M28 28 L68 28 L48 63 Z' };
// the mark's place in the tile (golden ratio), as cullewie's progress measures it for its "mevcut" glyph
const FIT = 'translate(48 52.328) scale(1.0035) translate(-47.00 -49.94)';
const glyph = (ink, cut) => `<g transform="${FIT}"><g transform="translate(48 50) scale(.8) translate(-46 -53)"><path d="${FV.a}" fill="${ink}"/><path d="${FV.b}" fill="${ink}"/><path d="${FV.cut}" fill="${cut}"/></g></g>`;
let uid = 0;
function logoSmall(px) { return `<svg viewBox="0 0 96 96" width="${px}" height="${px}"><rect width="96" height="96" rx="24" fill="#85c1d8"/>${glyph('#141414', '#85c1d8')}</svg>`; }
function logoShader(px) {
  const id = ++uid;
  const shape = (fill, dy = 0) => `<rect width="96" height="96" fill="${fill}" mask="url(#m${id})" transform="translate(0 ${dy})"/>`;
  return `<div class="shlogo" style="width:${px}px;height:${px}px;border-radius:${px * .25}px"><canvas class="shd" data-seed="7" data-cell="10" data-g=".5"></canvas>
    <svg viewBox="0 0 96 96" width="${px}" height="${px}"><defs><mask id="m${id}"><rect width="96" height="96" fill="#000"/>${glyph('#fff', '#000')}</mask>
    <linearGradient id="e${id}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#e8f6fc" stop-opacity=".5"/><stop offset=".45" stop-color="#fff" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".55"/></linearGradient>
    <linearGradient id="i${id}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#020202"/><stop offset="1" stop-color="#2b2318"/></linearGradient></defs>
    ${shape('rgba(219,242,251,.38)', 1.1)}${shape('rgba(0,0,0,.35)', -.8)}${shape(`url(#i${id})`)}
    <rect x=".7" y=".7" width="94.6" height="94.6" rx="23.3" fill="none" stroke="url(#e${id})" stroke-width="1.4"/></svg></div>`;
}
// the shader (WebGL): palette ramp + domain warp + swirl + grain, the same as cullewie's progress
const PAL = ['#0d2025', '#236679', '#52acca', '#b7d6e3'];
const SHP = { dist: .55, swirl: .2, gmix: .35, gover: .18, speed: .6 };
const hex3 = h => [1, 3, 5].map(i => parseInt(h.substr(i, 2), 16) / 255);
const SH_FS = `precision highp float;
uniform vec2 R; uniform float T, D, S, GM, GO, SEED;
uniform vec3 A0, A1, A2, A3;
float h(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float n(vec2 p) { vec2 i = floor(p), f = fract(p), u = f * f * (3. - 2. * f);
  return mix(mix(h(i), h(i + vec2(1, 0)), u.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), u.x), u.y); }
float fbm(vec2 p) { float v = 0., a = .5; for (int i = 0; i < 4; i++) { v += a * n(p); p = p * 2.03 + 7.1; a *= .5; } return v; }
vec3 ramp(float f, vec3 c0, vec3 c1, vec3 c2, vec3 c3) { f = clamp(f, 0., 1.) * 3.;
  return f < 1. ? mix(c0, c1, f) : f < 2. ? mix(c1, c2, f - 1.) : mix(c2, c3, f - 2.); }
void main() {
  vec2 uv = gl_FragCoord.xy / R, p = uv - .5;
  float t = T * .12 + SEED;
  float r = length(p), a = S * 5. * (1. - smoothstep(0., .75, r)) + sin(t * .7) * S * .6;
  p = mat2(cos(a), -sin(a), sin(a), cos(a)) * p;
  vec2 q = vec2(fbm(p * 1.8 + vec2(t, -t * .6)), fbm(p * 1.8 + vec2(3.7 - t * .5, 1.9 + t * .4)));
  vec2 w = p + D * 1.1 * (q - .5);
  float f = .5 + .5 * sin(w.x * 3.2 + w.y * 2.1 + t * 1.3 + 2. * fbm(w * 1.3 - t * .3));
  f = mix(f, fbm(w * 2.2 + t * .2), .35);
  f = smoothstep(.12, .88, f);
  f += (h(gl_FragCoord.xy) - .5) * GM * .55;
  vec3 c = ramp(f, A0, A1, A2, A3);
  c += (h(gl_FragCoord.xy * 1.37 + 11.) - .5) * GO * .22;
  gl_FragColor = vec4(c, 1.);
}`;
const SH = [];
function shMount(cv) {
  const gl = cv.getContext('webgl', { antialias: false });
  if (!gl) return;
  const mk = (ty, src) => { const o = gl.createShader(ty); gl.shaderSource(o, src); gl.compileShader(o); return o; };
  const pr = gl.createProgram();
  gl.attachShader(pr, mk(gl.VERTEX_SHADER, 'attribute vec2 p; void main() { gl_Position = vec4(p, 0., 1.); }'));
  gl.attachShader(pr, mk(gl.FRAGMENT_SHADER, SH_FS)); gl.linkProgram(pr); gl.useProgram(pr);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const loc = gl.getAttribLocation(pr, 'p'); gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
  const U = {}; ['R', 'T', 'D', 'S', 'GM', 'GO', 'SEED', 'A0', 'A1', 'A2', 'A3'].forEach(k => U[k] = gl.getUniformLocation(pr, k));
  SH.push({ cv, gl, U });
}
let shLast = performance.now(), shT = 0;
const pal = PAL.map(hex3);
function shFrame(now) {
  const dt = Math.min(.05, (now - shLast) / 1000); shLast = now; shT += dt * SHP.speed * 2;
  document.querySelectorAll('canvas.shd:not([data-on])').forEach(cv => { cv.dataset.on = 1; shMount(cv); });
  for (let i = SH.length - 1; i >= 0; i--) {
    const s = SH[i];
    if (!s.cv.isConnected) { const x = s.gl.getExtension('WEBGL_lose_context'); if (x) x.loseContext(); SH.splice(i, 1); continue; }
    const dpr = Math.min(2, devicePixelRatio || 1), w = Math.round(s.cv.clientWidth * dpr), h = Math.round(s.cv.clientHeight * dpr);
    if (!w || !h) continue;
    if (s.cv.width !== w || s.cv.height !== h) { s.cv.width = w; s.cv.height = h; }
    const g = s.gl, U = s.U, gk = +(s.cv.dataset.g || 1); g.viewport(0, 0, w, h);
    g.uniform2f(U.R, w, h); g.uniform1f(U.T, shT); g.uniform1f(U.D, SHP.dist); g.uniform1f(U.S, SHP.swirl);
    g.uniform1f(U.GM, SHP.gmix * gk); g.uniform1f(U.GO, SHP.gover * gk); g.uniform1f(U.SEED, +s.cv.dataset.seed);
    pal.forEach((c, k) => g.uniform3fv(U['A' + k], c));
    g.drawArrays(g.TRIANGLES, 0, 3);
  }
  requestAnimationFrame(shFrame);
}
requestAnimationFrame(shFrame);

// ---------- background "Buz tozu" (cullewie's progress): grain, ice dust and a few shards drifting in depth ----------
const BG = { dust: [], grain: null, t0: performance.now() };
(function bgInit() {
  const g = document.createElement('canvas'); g.width = g.height = 128; const gx = g.getContext('2d'), im = gx.createImageData(128, 128);
  for (let i = 0; i < im.data.length; i += 4) { const v = Math.random() * 255; im.data[i] = im.data[i + 1] = im.data[i + 2] = v; im.data[i + 3] = 255; }
  gx.putImageData(im, 0, 0); BG.grain = g;
  const R = Math.random;
  for (let i = 0; i < 170; i++) {
    const z = R() < .62 ? 0 : R() < .7 ? 1 : 2, shard = z > 0 && R() < .28;
    BG.dust.push({ x: R(), y: R(), z, shard, s: [.5, 1.1, 1.9][z] * (.6 + R() * .8), a: [.16, .28, .42][z] * (.6 + R() * .6),
      vx: (R() - .5) * .004 * (z + 1), vy: -(.002 + R() * .004) * (z + 1), tw: R() * 6.28, rot: R() * 6.28, vr: (R() - .5) * .6,
      pts: Array.from({ length: 3 + (R() < .5 ? 1 : 0) }, (_, k) => { const ang = k / 3.4 * 6.28 + R() * .8; return [Math.cos(ang) * (.6 + R() * .6), Math.sin(ang) * (.6 + R() * .6)]; }) });
  }
})();
function bgFrame(now) {
  requestAnimationFrame(bgFrame);
  const cv = $('bgfx'), d = Math.min(2, devicePixelRatio || 1), w = cv.clientWidth, h = cv.clientHeight; if (!w) return;
  if (cv.width !== w * d) { cv.width = w * d; cv.height = h * d; }
  const c = cv.getContext('2d'); c.setTransform(d, 0, 0, d, 0, 0); c.clearRect(0, 0, w, h);
  const lg = c.createRadialGradient(w * .5, -h * .25, 0, w * .5, -h * .25, h * 1.1); lg.addColorStop(0, 'rgba(124,200,240,.055)'); lg.addColorStop(1, 'rgba(124,200,240,0)');
  c.fillStyle = lg; c.fillRect(0, 0, w, h);
  const t = (now - BG.t0) / 1000;
  for (const p of BG.dust) {
    const x = ((p.x + p.vx * t) % 1 + 1) % 1 * w, y = ((p.y + p.vy * t) % 1 + 1) % 1 * h;
    const al = p.a * (.75 + .25 * Math.sin(t * 1.3 + p.tw));
    if (p.shard) {
      const s = p.s * 2.4; c.save(); c.translate(x, y); c.rotate(p.rot + t * p.vr);
      c.beginPath(); p.pts.forEach(([px, py], k) => k ? c.lineTo(px * s, py * s) : c.moveTo(px * s, py * s)); c.closePath();
      c.fillStyle = `rgba(200,225,238,${al * .55})`; c.fill(); c.strokeStyle = `rgba(235,246,252,${al})`; c.lineWidth = .6; c.stroke(); c.restore();
    } else { c.fillStyle = `rgba(214,232,242,${al})`; c.beginPath(); c.arc(x, y, p.s, 0, 6.28); c.fill(); }
  }
  c.globalAlpha = .045; c.globalCompositeOperation = 'overlay';
  const ox = -(Math.random() * 128) | 0, oy = -(Math.random() * 128) | 0;
  for (let gy = oy; gy < h; gy += 128) for (let gx = ox; gx < w; gx += 128) c.drawImage(BG.grain, gx, gy);
  c.globalAlpha = 1; c.globalCompositeOperation = 'source-over';
}
requestAnimationFrame(bgFrame);

// ---------- values ----------
const OKI = '<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="8" fill="#4caf7a"/><path d="M4.6 8.2l2.2 2.2 4.6-4.7" fill="none" stroke="#0e1a12" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>';
const WRI = '<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="8" fill="#f0a64a"/><path d="M8 4.2v4.6M8 11.2v.2" stroke="#1d1305" stroke-width="1.9" stroke-linecap="round"/></svg>';
const INFO = '<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="7.2" fill="none" stroke="#78C6F0" stroke-width="1.4"/><path d="M8 7.2v4M8 4.8v.2" stroke="#78C6F0" stroke-width="1.6" stroke-linecap="round"/></svg>';
function fmtVal(r, raw) {
  const n = r.names && r.names[String(raw)];
  if (n) return n;
  switch (r.fmt) {
    case 'volt': return raw === 0 || raw === 65535 ? 'Auto' : (0.79 + 0.01 * raw).toFixed(3) + ' V';
    case 'mts': return raw === 0 ? 'Auto' : raw + ' MT/s';
    case 'mhz': return raw === 0 || raw === 65535 ? 'Auto' : raw + ' MHz';
    case 'plusmhz': return '+' + raw + ' MHz';
    case 'temp': return raw + ' °C';
    case 'pct': return '%' + raw;
    case 'num': return raw === 0 ? 'Auto' : String(raw);
    default: return 'değer ' + raw;
  }
}
// ok: the target · alt: another value that is fine too (Auto) · opt: optional, a different value is no warning ·
// mine: personal (fan curve) · diff: not the target
function state(r) {
  if (r.raw === r.target) return 'ok';
  if (r.alt && r.alt.includes(r.raw)) return 'alt';
  if (r.check === 'opt') return 'opt';
  if (r.check === 'mine') return 'mine';
  return 'diff';
}
const trDate = (d) => { if (!d) return ''; const x = new Date(d + 'T00:00:00'); return isNaN(x) ? d : x.toLocaleDateString('tr-TR', { day: 'numeric', month: 'long', year: 'numeric' }); };

// ---------- screens ----------
let R = null, view = 'all', fan = false, sendState = { st: '', text: '' }, sent = false;
function btn(id, label, off) { return `<div class="rimbox go${off ? ' off' : ''}" id="${id}"><div class="rimbg edge"></div><div class="inner">${label}</div></div>`; }
function loading() {
  $('screen').innerHTML = `<div class="wait">${logoShader(112)}<p>BIOS okunuyor <span class="dots"><i></i><i></i><i></i></span></p></div>`;
}
function head() {
  const b = R.board || {}, s = R.bios || {};
  const name = [b.maker, b.product].filter(Boolean).join(' ') || 'Anakart okunamadı';
  const sub = [s.version && 'BIOS ' + s.version, trDate(s.date), R.firmware === 'UEFI' ? 'UEFI' : R.firmware,
    R.secureBoot === true ? 'Secure Boot açık' : R.secureBoot === false ? 'Secure Boot kapalı' : ''].filter(Boolean).join(' · ');
  return `<div class="head">${logoShader(58)}<div class="tx"><h1>${esc(name)}</h1><div class="sub">${esc(sub)}</div></div>
    <div class="btns">${btn('again', 'Yenile')}${btn('send', 'Verileri gönder', sendState.st === 'on')}</div></div>`;
}
function footer() {
  return `<div class="foot"><span class="live"></span><span>Yalnız okunur: BIOS'a hiçbir şey yazılmaz.</span></div>`;
}
function render() {
  if (!R) { loading(); return; }
  const t = R.table, rows = (R.rows || []).map(r => ({ ...r, st: state(r) }));
  let body = '';
  if (R.failed) {
    body = `<div class="card empty">${logoShader(72)}<h2>BIOS okunamadı</h2><p>Pencereyi kapatıp yönetici olarak yeniden açın. Yine olmazsa Yenile'ye basın.</p></div>`;
  } else if (!t) {
    body = `<div class="card empty">${logoShader(72)}<h2>Bu kart için ayar tablosu yok</h2>
      <p>${esc([R.board?.maker, R.board?.product].filter(Boolean).join(' '))}${R.bios?.version ? ', BIOS ' + esc(R.bios.version) : ''} henüz desteklenmiyor.
      BIOS verisi geliştiriciye gönderilir; bu kartın tablosu eklenince ayarlar burada görünür.</p></div>`;
  } else if (!rows.length) {
    body = `<div class="card empty"><h2>BIOS ayarları okunamadı</h2><p>Pencereyi yönetici olarak açın. Ayrıntı geliştiriciye gönderilir.</p></div>`;
  } else {
    const main = rows.filter(r => r.check !== 'mine'), fans = rows.filter(r => r.check === 'mine');
    const n = (k) => main.filter(r => r.st === k).length;
    const ok = n('ok') + n('alt'), diff = n('diff'), opt = n('opt');
    let notes = '';
    if (t.match === 'size') notes += `<div class="card note info">${INFO}<div>BIOS ${esc(R.bios.version)} listede yok (${esc(t.versions.join(', '))}). Ayar değişkenlerinin boyutu aynı, bu yüzden aynı yerler okundu. Farklı görünen bir değeri BIOS menüsünden doğrula.</div></div>`;
    if (R.missing) notes += `<div class="card note info">${INFO}<div>${R.missing} ayar okunamadı ve listede yok. Ayrıntı geliştiriciye gönderilir.</div></div>`;
    const show = rows.filter(r => (fan || r.check !== 'mine') && (view === 'all' || r.st === 'diff' || r.st === 'opt' || (fan && r.st === 'mine')));
    const groups = Object.keys(t.groups || {});
    const list = groups.map(g => {
      const rs = show.filter(r => r.group === g); if (!rs.length) return '';
      const gd = rs.filter(r => r.st === 'diff').length;
      return `<div class="grp"><h3>${esc(t.groups[g])} <em>${gd ? gd + ' farklı' : ''}</em></h3>${rs.map(rowHtml).join('')}</div>`;
    }).join('') || `<div class="empty"><p>${view === 'diff' ? 'Farklı ayar yok. Hepsi hedefte.' : 'Gösterilecek ayar yok.'}</p></div>`;
    body = `${notes}<div class="bar">
        <span class="chip ok"><i></i>${ok} ayar hedefte</span>${diff ? `<span class="chip diff"><i></i>${diff} farklı</span>` : ''}${opt ? `<span class="chip opt"><i></i>${opt} isteğe bağlı farklı</span>` : ''}
        <div class="seg"><button data-v="all" class="${view === 'all' ? 'on' : ''}">Tümü</button><button data-v="diff" class="${view === 'diff' ? 'on' : ''}">Farklı olanlar</button></div>${fans.length ? `<div class="seg fan"><button data-f class="${fan ? 'on' : ''}">Fan eğrisi</button></div>` : ''}</div>
      <div class="card list" id="list">${list}</div>`;
  }
  $('screen').innerHTML = head() + body + footer();
  $('again').onclick = () => { R = null; render(); post({ cmd: 'read' }); if (!wv) setTimeout(demo, 600); };
  $('send').onclick = () => send(false);
  document.querySelectorAll('[data-v]').forEach(b => b.onclick = () => { view = b.dataset.v; render(); });
  document.querySelectorAll('[data-f]').forEach(b => b.onclick = () => { fan = !fan; render(); });
  document.querySelectorAll('.row').forEach(e => e.onclick = () => e.classList.toggle('open'));
}
function rowHtml(r) {
  const cur = fmtVal(r, r.raw), tgt = r.fmt === 'opt' ? r.targetText : fmtVal(r, r.target);
  let small = '';
  if (r.st === 'alt') small = 'kabul edilir';
  else if (r.st === 'diff') small = 'hedef ' + tgt;
  else if (r.st === 'opt') small = 'hedef ' + tgt + ' · isteğe bağlı';
  else if (r.st === 'mine') small = 'hedef ' + tgt + ' · kişisel';
  const ic = r.st === 'ok' || r.st === 'alt' ? OKI : r.st === 'diff' ? WRI : '<i></i>';
  return `<div class="row ${r.st}"><div class="nm">${esc(r.name)}</div><div class="val"><b>${esc(cur)}</b>${small ? `<small>${esc(small)}</small>` : ''}</div><div class="st">${ic}</div>
    <div class="more"><b>BIOS menüsü:</b> ${esc(r.menu)}${r.note ? `<br><b>Not:</b> ${esc(r.note)}` : ''}</div></div>`;
}

// ---------- sending ----------
function send(auto) {
  if (sendState.st === 'on') return;
  sendState = { st: 'on', text: 'BIOS verisi geliştiriciye gönderiliyor…' }; render();
  post({ cmd: 'send', auto });
  if (!wv) setTimeout(() => H.sent({ ok: true, id: 'demo' }), 900);
}
const H = {
  result(m) {
    R = m.data || { failed: true, board: {}, bios: {}, rows: [], errors: ['no result'] };
    render();
    // the developer gets the data when something could not be read, or the board or BIOS version is new (once a window)
    const need = !R.table || R.table.match !== 'exact' || R.missing || (R.errors && R.errors.length);
    if (need && !sent) { sent = true; send(true); }
  },
  sent(m) {
    sendState = m.ok ? { st: 'ok', text: 'BIOS verisi geliştiriciye gönderildi.' } : m.off ? { st: '', text: 'Gönderim kapalı (no-upload).' } : { st: 'bad', text: 'Gönderilemedi: ' + (m.error || 'bilinmeyen hata') };
    render();
  },
};
if (wv) wv.addEventListener('message', (e) => { const m = e.data; if (m && H[m.type]) H[m.type](m); });

// ---------- the window ----------
$('tlogo').innerHTML = logoSmall(18);
$('wclose').onclick = () => post({ cmd: 'close' });
$('wmin').onclick = () => post({ cmd: 'min' });
$('title').addEventListener('mousedown', (e) => { if (e.button === 0 && !e.target.closest('.wc')) post({ cmd: 'drag' }); });
function demo() { if (window.DEMO) H.result({ data: window.DEMO }); }
loading();
if (wv) post({ cmd: 'hello' }); else setTimeout(demo, 900);
