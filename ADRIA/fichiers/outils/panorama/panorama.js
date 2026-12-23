/* Phare — l'atelier du panorama (ADRIA, 23/12/2026) : une image du paysage (modele.webp, 1847 × 852) est séparée en calques (ciel,
   nuages, mouettes, terre, mer, reflet du soleil), puis chaque moment de la journée et chaque temps est recomposé. */
'use strict';
const W = 1847, H = 852, OW = 2400, OH = 756, XO = OW - W, HZ = 528, BASM = 667, SX = 1219, SY = 428;
const $ = (i) => document.getElementById(i), dire = (t) => { $('etat').textContent = t; };
const bo = (v, a = 0, b = 1) => v < a ? a : v > b ? b : v, ss = (a, b, v) => { const t = bo((v - a) / (b - a)); return t * t * (3 - 2 * t); }, mel = (a, b, t) => a + (b - a) * t;
let S, M, NU, TE, MO, CL, CR, RC, GL;   // l'image ; le ciel sans rien ; nuages ; terre (1 = opaque) ; mouettes ; texture de la mer ; couleur par ligne ; reflet
const alea = (i) => { const x = Math.sin(i * 12.9898 + 78.233) * 43758.5453; return x - Math.floor(x); };

async function lire(f) {
  const im = await createImageBitmap(await (await fetch(f, { cache: 'no-store' })).blob()), c = new OffscreenCanvas(W, H), g = c.getContext('2d', { willReadFrequently: true });
  g.drawImage(im, 0, 0); const D = g.getImageData(0, 0, W, H).data; S = new Float32Array(W * H * 3);
  for (let i = 0, j = 0; i < D.length; i += 4, j += 3) { S[j] = D[i] / 255; S[j + 1] = D[i + 1] / 255; S[j + 2] = D[i + 2] / 255; }
}
const dansPoly = (P, x, y) => { let d = false; for (let i = 0, j = P.length - 1; i < P.length; j = i++) { const [a, b] = P[i], [c, e] = P[j]; if ((b > y) !== (e > y) && x < (c - a) * (y - b) / (e - b) + a) d = !d; } return d; };
function couvre(P, x, y) { let n = 0; for (let i = 0; i < 4; i++) for (let j = 0; j < 4; j++) if (dansPoly(P, x + (i + .5) / 4, y + (j + .5) / 4)) n++; return n / 16; }
const suit = (L, x) => { if (x <= L[0][0]) return L[0][1]; for (let i = 1; i < L.length; i++) if (x <= L[i][0]) return mel(L[i - 1][1], L[i][1], (x - L[i - 1][0]) / (L[i][0] - L[i - 1][0])); return L[L.length - 1][1]; };

/* ---- les repères, relevés sur l'image ---- */
const TEXTES = [[24, 276, 292, 340], [272, 490, 290, 339], [24, 518, 338, 371], [18, 406, 371, 440]];
const dansTexte = (x, y) => TEXTES.some(([a, b, c, d]) => x >= a && x <= b && y >= c && y <= d);
// la part du ciel refaite sous les textes (1 dedans, 0 dehors, en fondu)
const REFAIT = [[0, 512, 284, 440], [0, 318, 352, 460]], refait = (x, y) => { let w = 0; for (const [a, b, c, d] of REFAIT) w = Math.max(w, 1 - ss(0, 14, Math.max(a - x, x - b, c - y, y - d, 0))); return w; };
// au-dessus de cette ligne, rien que du ciel
const PLAFOND = [[0, 492], [60, 488], [140, 484], [200, 472], [270, 458], [330, 460], [450, 458], [520, 452], [560, 462], [648, 470], [649, 424], [697, 424], [698, 470], [820, 474], [860, 470], [905, 468], [928, 440], [944, 440], [950, 466],
  [1020, 474], [1060, 482], [1110, 490], [1200, 506], [1290, 520], [1291, 528], [1456, 528], [1457, 526], [1466, 525.4], [1479, 526], [1480, 528], [1495, 528], [1500, 521], [1509, 511], [1520, 497], [1570, 478], [1627, 480], [1628, 336], [1668, 336], [1669, 452], [1744, 452], [1745, 440], [1847, 432]];
const PHARE = [[1636, 357], [1659, 357], [1659, 370], [1665.5, 370], [1665.5, 383], [1661, 386], [1660.6, 389], [1665.4, 502], [1628.4, 502], [1633.4, 389], [1632.5, 385], [1628.8, 382], [1628.8, 370], [1636, 370]];
const MAISON = [[1672.6, 476], [1737.2, 476], [1737.2, 502], [1672.6, 502]], VILLAGE = [[866, 482], [886, 480], [908, 477], [931, 477], [932.4, 467], [940.6, 467], [941, 477], [978, 478], [980, 484], [980, 492], [866, 492]];
const RIVAGE = [[0, 529], [34, 530.4], [60, 533], [100, 535], [700, 535], [1200, 534], [1260, 533.4], [1286, 532.4], [1290, 528]];
const BUISSON = [[1457, 539], [1459, 533.4], [1464, 531], [1468, 527.6], [1474, 526.6], [1479, 530], [1479.6, 536], [1477, 541], [1458, 541.5]];
const POINTE = [[1452, 541], [1470, 541], [1481, 540], [1490, 533], [1499, 527], [1510, 500], [1847, 480], [1847, 598], [1780, 597], [1740, 596], [1700, 594.4], [1680, 593], [1660, 590.6], [1620, 590], [1580, 589.4], [1530, 588.4], [1480, 586.4], [1440, 585], [1400, 583.4], [1360, 581.8], [1330, 580.6], [1324, 578],
  [1336, 573], [1352, 573], [1360, 570], [1370, 560], [1396, 557], [1402, 562], [1408, 553], [1424, 546], [1440, 543]];
const ROCHER = [[1783, 612], [1800, 607], [1822, 598], [1847, 590], [1847, 606], [1826, 610], [1800, 613]];
const DEVANT = [[1548, 672], [1566, 667], [1582, 662], [1592, 653], [1606, 643], [1626, 636], [1650, 633.4], [1668, 638], [1682, 648], [1688, 652], [1702, 646], [1720, 638], [1742, 630.6], [1768, 627], [1790, 629.4], [1806, 638], [1818, 649], [1826, 641], [1847, 634], [1847, 900], [1548, 900]];
const HORS_CIEL = [[0, 375, 165, 292], [0, 300, 352, 465], [465, 620, 424, 468], [660, 1170, 288, 434], [1285, 1847, 118, 302], [1490, 1847, 278, 414], [1040, 1340, 440, 502], [1262, 1465, 408, 446], [1385, 1645, 446, 502], [1650, 1847, 20, 85]];

/* ---- 1. le ciel nu : une surface douce ajustée aux pixels de ciel, sans les nuages (moindres carrés robustes) ---- */
const NX = 5, NY = 8, NB = NX * NY + 9;
function base(x, y, o) {
  const u = x / W * 2 - 1, v = y / HZ * 2 - 1, tx = [1, u], ty = [1, v]; for (let i = 2; i < NX; i++) tx[i] = 2 * u * tx[i - 1] - tx[i - 2]; for (let i = 2; i < NY; i++) ty[i] = 2 * v * ty[i - 1] - ty[i - 2];
  let k = 0; for (let i = 0; i < NX; i++) for (let j = 0; j < NY; j++) o[k++] = tx[i] * ty[j];
  const dx = x - SX, r = Math.hypot(dx, y - SY), b = HZ - y;
  o[k++] = Math.exp(-r / 22); o[k++] = Math.exp(-r / 50); o[k++] = Math.exp(-r / 110); o[k++] = Math.exp(-r / 240);
  o[k++] = Math.exp(-((dx / 420) ** 2)) * Math.exp(-b / 70); o[k++] = Math.exp(-((dx / 250) ** 2)) * Math.exp(-b / 35);
  const hz = Math.exp(-b / 24); o[k++] = hz; o[k++] = hz * u; o[k++] = hz * u * u;
}
function resoudre(A, B, n) {   // Cholesky, trois seconds membres
  const L = new Float64Array(n * n);
  for (let i = 0; i < n; i++) for (let j = 0; j <= i; j++) { let s = A[i * n + j]; for (let k = 0; k < j; k++) s -= L[i * n + k] * L[j * n + k]; L[i * n + j] = i === j ? Math.sqrt(Math.max(s, 1e-12)) : s / L[j * n + j]; }
  return B.map((b) => { const y = new Float64Array(n), x = new Float64Array(n); for (let i = 0; i < n; i++) { let s = b[i]; for (let k = 0; k < i; k++) s -= L[i * n + k] * y[k]; y[i] = s / L[i * n + i]; }
    for (let i = n - 1; i >= 0; i--) { let s = y[i]; for (let k = i + 1; k < n; k++) s -= L[k * n + i] * x[k]; x[i] = s / L[i * n + i]; } return x; });
}
function cielNu() {
  const E = []; const o = new Float64Array(NB);
  for (let y = 1; y < HZ - 1; y += 3) for (let x = 2; x < W; x += 5) {
    if (dansTexte(x, y) || y > suit(PLAFOND, x) - 3 || Math.hypot(x - SX, y - SY) < 31) continue;
    base(x, y, o); const j = (y * W + x) * 3; E.push({ b: Float64Array.from(o), y, v: [S[j], S[j + 1], S[j + 2]], n: HORS_CIEL.some(([a, b, c, e]) => x > a && x < b && y > c && y < e), p: 1 });
  }
  // sous les collines et la pointe, personne ne voit le ciel : on y prolonge doucement sa couleur jusqu'a l'horizon
  for (let x = 4; x < W; x += 9) { const p = Math.floor(suit(PLAFOND, x)) - 6; if (p > HZ - 12) continue; const j = (p * W + x) * 3, g = [.945, .872, .785];
    for (let y = p + 6; y < HZ; y += 5) { base(x, y, o); const f = .75 * (y - p) / (HZ - p); E.push({ b: Float64Array.from(o), v: [0, 1, 2].map((c) => mel(S[j + c], g[c], f)), n: false, p: 1, f: .35 }); } }
  let co = null;
  for (let it = 0; it < 14; it++) {
    const sg = [9, 9, .05, .035, .025, .018, .014, .012, .01, .009, .008, .007, .007, .007][it];
    const A = new Float64Array(NB * NB), B = [0, 1, 2].map(() => new Float64Array(NB));
    for (const e of E) {
      if (co) { let q = 0, haut = 0; for (let c = 0; c < 3; c++) { let m = 0; for (let k = 0; k < NB; k++) m += co[c][k] * e.b[k]; const d = e.v[c] - m; q += d * d; haut += d; } const r = Math.sqrt(q / 3) * (haut > 0 ? 1.4 : 1); e.p = 1 / (1 + (r / sg) ** 2) ** 2; }
      if (it < 3 && e.n) e.p = 0; if (e.f) e.p = e.f; else if (e.y > 488) e.p *= 3; if (e.p < 1e-3) continue;
      for (let i = 0; i < NB; i++) { const w = e.p * e.b[i]; for (let j = 0; j <= i; j++) A[i * NB + j] += w * e.b[j]; for (let c = 0; c < 3; c++) B[c][i] += w * e.v[c]; }
    }
    for (let i = 0; i < NB; i++) { A[i * NB + i] += 1e-4 * E.length / 1000; for (let j = 0; j < i; j++) A[j * NB + i] = A[i * NB + j]; }
    co = resoudre(A, B, NB);
  }
  M = new Float32Array(W * HZ * 3);
  for (let y = 0; y < HZ; y++) for (let x = 0; x < W; x++) { base(x, y, o); for (let c = 0; c < 3; c++) { let m = 0; for (let k = 0; k < NB; k++) m += co[c][k] * o[k]; M[(y * W + x) * 3 + c] = bo(m); } }
  return E.length;
}

/* ---- 2. les nuages, la terre, les mouettes ---- */
const BLANC = [1, .975, .955];
function calques() {
  NU = new Float32Array(W * HZ); TE = new Float32Array(W * H); MO = new Float32Array(W * HZ);
  for (let y = 0; y < HZ; y++) for (let x = 0; x < W; x++) {
    const i = y * W + x, j = i * 3, pl = suit(PLAFOND, x); let p = 0, n = 0, ec = 0, som = -9;
    for (let c = 0; c < 3; c++) { const d = S[j + c] - M[j + c], w = BLANC[c] - M[j + c]; p += d * w; n += w * w; ec = Math.max(ec, Math.abs(d)); som = Math.max(som, -d); }
    let a = bo(p / (n + .006)); a = Math.max(0, a - .02) / .98;
    if (Math.hypot(x - SX, y - SY) < 32) a = 0;
    let t = 0;
    if (y > pl - 1) {
      t = ss(.05, .2, som);
      if (x >= 648 && x <= 698 && y < 481) t = Math.max(t, ss(.035, .11, ec));
      if (x > 1624 && x < 1742) t = Math.max(t, couvre(PHARE, x, y), couvre(MAISON, x, y));
      if (y > 496 && x > 862 && x < 918 || y > 509 && x > 1030 && x < 1060) t = 1;
      if (x > 862 && x < 984 && y > 464) t = Math.max(t, couvre(VILLAGE, x, y));
    } else if (x > 1044 && x < 1182 && y > 370 && y < 438) MO[i] = ss(.05, .34, som);
    TE[i] = t; NU[i] = t > .02 || MO[i] > .02 ? 0 : a;
  }
  { const R = 260, T = Array.from({ length: R }, () => []); for (let y = SY - R; y < HZ - 6; y++) for (let x = SX - R; x < SX + R; x++) { const r = Math.floor(Math.hypot(x - SX, y - SY)); if (r < R && r > 31 && !TE[y * W + x] && MO[y * W + x] < .02) T[r].push(NU[y * W + x]); }
    const B = T.map((l) => l.length ? l.sort((a, b) => a - b)[Math.floor(l.length * .55)] : 0); for (let r = 0; r < 34; r++) B[r] = 1; const Bl = B.map((v, r) => r < 34 ? 1 : (B[Math.max(34, r - 2)] + B[Math.max(34, r - 1)] + v + B[Math.min(R - 1, r + 1)] + B[Math.min(R - 1, r + 2)]) / 5);
    for (let y = 0; y < HZ; y++) for (let x = 0; x < W; x++) { const i = y * W + x, r = Math.hypot(x - SX, y - SY); let a = NU[i]; if (r < R - 1) { const q = Math.floor(r), b = mel(Bl[q], Bl[Math.min(R - 1, q + 1)], r - q) * (1 - ss(180, R - 2, r)) + (r > 180 ? .0 : .012); a = b >= .99 ? 0 : bo((a - b) / (1 - b)); } NU[i] = a * ss(.012, .075, a) * (1 - (1 - ss(112, 142, r)) * (1 - ss(-4, 16, y - SY))); } }
  // les contours clairs que la terre laisse dans le calque des nuages : effacés (la valeur du dessus descend)
  for (let x = 0; x < W; x++) for (let y = 6; y < HZ; y++) { let pres = 0; for (let v = -1; v <= 5 && !pres; v++) for (let u = -4; u <= 4; u += 2) { const X = x + u, Y = y + v; if (X >= 0 && X < W && Y < HZ && TE[Y * W + X] > .02) { pres = 1; break; } } if (pres) NU[y * W + x] = NU[(y - 1) * W + x] * .94; }
  // sous les textes et la phrase d'état, le ciel est refait : un gros nuage au bord, un petit à côté, pris plus haut dans l'image
  const N0 = NU.slice(), lit = (x, y) => { const a = Math.floor(x), b = Math.floor(y), u = x - a, v = y - b, i = b * W + a; return (N0[i] * (1 - u) + N0[i + 1] * u) * (1 - v) + (N0[i + W] * (1 - u) + N0[i + W + 1] * u) * v; };
  for (let y = 270; y < 470; y++) for (let x = 0; x < 560; x++) {
    const w = refait(x, y); if (w <= 0) continue; let a = 0;
    for (const [x0, x1, y0, y1, dx, dy, e, f] of [[0, 380, 162, 292, -104, 355, .64, 1.7], [466, 618, 426, 464, 128, 411, 1.12, 1.05]]) { const u = (x - dx) / e, v = (y - dy) / e; if (u > 1 && v > 1 && u < x1 - x0 - 2 && v < y1 - y0 - 2) a = Math.max(a, bo(lit(x0 + u, y0 + v) * f * ss(0, 10, v) * ss(0, 8, y1 - y0 - v) * ss(0, 12, x1 - x0 - u))); }
    NU[y * W + x] = mel(NU[y * W + x], a, w);
  }
  // sous l'horizon : le rivage, la pointe du phare, les rochers flous du premier plan, les deux voiliers
  for (let y = HZ; y < H; y++) for (let x = 0; x < W; x++) {
    const i = y * W + x, j = i * 3, br = S[j + 2] - S[j]; let t = 0;
    if (x < 1292) t = bo(suit(RIVAGE, x) - y + .5);
    if (x > 1320 && y < 600) { const k = couvre(POINTE, x, y); if (k > 0) t = Math.max(t, k * (y > 560 && x > 1470 || x > 1520 ? 1 : 1 - ss(.13, .3, br))); }
    if (x > 1455 && x < 1481 && y < 543) t = Math.max(t, couvre(BUISSON, x, y));
    if (x > 1780 && y > 588 && y < 616) t = Math.max(t, couvre(ROCHER, x, y));
    if (x > 1540 && y > 620) { let n = 0; for (let a = -4; a <= 4; a += 2) for (let b = -4; b <= 4; b += 2) if (dansPoly(DEVANT, x + a + .5, y + b + .5)) n++; t = Math.max(t, n / 25); }
    TE[i] = t;
  }
  return 'ok';
}

/* ---- 3. la mer : sa couleur par ligne, sa texture, le reflet du soleil à part ---- */
function mer() {
  const n = BASM - HZ + 1; RC = new Float32Array((OH - HZ) * 3); CL = new Float32Array(W * n); CR = new Float32Array(W * n); GL = new Float32Array(W * n);
  for (let l = 0; l < n; l++) { const y = HZ + l, s = [0, 0, 0]; let k = 0; for (let x = 612; x < 846; x++) { const Y = Math.max(y, 537); const j = (Y * W + x) * 3; for (let c = 0; c < 3; c++) s[c] += S[j + c]; k++; } for (let c = 0; c < 3; c++) RC[l * 3 + c] = s[c] / k; }
  const lis = RC.slice(); for (let l = 0; l < n; l++) for (let c = 0; c < 3; c++) { let s = 0, k = 0; for (let d = -9; d <= 9; d++) { const q = bo(l + d, 0, n - 1); s += lis[q * 3 + c]; k++; } RC[l * 3 + c] = s / k; }
  for (let l = n; l < OH - HZ; l++) for (let c = 0; c < 3; c++) RC[l * 3 + c] = RC[(n - 1) * 3 + c] * (1 - .0012 * (l - n));
  const vrai = (x, y, c) => S[(Math.max(y, 537) * W + x) * 3 + c];
  for (let l = 0; l < n; l++) for (let x = 0; x < W; x++) {
    const y = HZ + l, i = l * W + x, o = 26 * l / n, m = ss(1056 - o, 1128 - o, x) * (1 - ss(1330 + o, 1436, x)), dr = ss(1190, 1270, x);
    let p = 0, q = 0; const net = [0, 0, 0];
    for (let c = 0; c < 3; c++) { const r = RC[l * 3 + c], v = x > 1290 ? S[(y * W + x) * 3 + c] : vrai(x, y, c), cl = m > 0 ? mel(vrai(bo(x - 484, 0, W - 1), y, c), vrai(bo(x - 622, 0, W - 1), y, c), dr) : v; net[c] = mel(v, cl, m); const w = [1, .945, .74][c] - net[c]; p += (v - net[c]) * w; q += w * w; }
    { const r = [RC[l * 3], RC[l * 3 + 1], RC[l * 3 + 2]], lu = (v) => .3 * v[0] + .59 * v[1] + .11 * v[2], dl = lu(net) - lu(r); let a = 0, b2 = 0; for (let c = 0; c < 3; c++) { const w = [.95, .94, .92][c] - r[c]; a += (net[c] - r[c]) * w; b2 += w * w; } CL[i] = dl > 0 ? bo(a / b2) : 0; CR[i] = dl < 0 ? lu(net) / lu(r) : 1; }
    const fen = ss(1088 - o, 1190 - o * .6, x) * (1 - ss(1262 + o * .5, 1330 + o * .3, x));   // sans bord : le reflet s'efface de chaque cote
    GL[i] = TE[y * W + x] > 0 ? 0 : bo((p / q - .06) / .94) * fen;
  }
  return 'ok';
}

/* ---- pour regarder un calque ---- */
function montrer(f, w = W, h = H) { const c = $('c'); c.width = w; c.height = h; const g = c.getContext('2d'), I = g.createImageData(w, h), D = I.data; for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const v = f(x, y), k = (y * w + x) * 4; D[k] = v[0] * 255; D[k + 1] = v[1] * 255; D[k + 2] = v[2] * 255; D[k + 3] = 255; } g.putImageData(I, 0, 0); return w + 'x' + h; }
const VUES = {
  nu: () => montrer((x, y) => { const j = (y * W + x) * 3; return [M[j], M[j + 1], M[j + 2]]; }, W, HZ),
  nuages: () => montrer((x, y) => { const v = NU[y * W + x]; return [v, v, v]; }, W, HZ),
  terre: () => montrer((x, y) => { const v = TE[y * W + x]; return [v, v, v]; }, W, 700),
  ecart: () => montrer((x, y) => { const j = (y * W + x) * 3; return [0, 1, 2].map((c) => bo(.5 + 4 * (S[j + c] - M[j + c]))); }, W, HZ),
  reflet: () => montrer((x, y) => { const v = GL[y * W + x]; return [v, v, v]; }, W, BASM - HZ + 1),
  mer: () => montrer((x, y) => { const i = y * W + x; return [0, 1, 2].map((c) => mel(RC[y * 3 + c] * CR[i], .94, CL[i])); }, W, BASM - HZ + 1),
};
const pret = (async () => { const t0 = performance.now(); await lire('modele2.webp'); const n = cielNu(); dire('ciel ajusté sur ' + n + ' points, ' + Math.round(performance.now() - t0) + ' ms'); calques(); mer(); dire('calques prêts, ' + Math.round(performance.now() - t0) + ' ms'); return 'pret'; })();
pret.catch((e) => { window.erreur = String(e && e.stack || e); dire(window.erreur); });
