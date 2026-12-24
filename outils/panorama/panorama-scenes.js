/* Phare — l'atelier du panorama, suite : la recomposition des moments (voir panorama.js) */
'use strict';
const hexa = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16) / 255);
let SF, BT;   // la couleur de la terre, sans le ciel qui bave sur ses bords ; les deux voiliers

function finir() {
  SF = S.slice();
  for (let y = 330; y < HZ; y++) for (let x = 0; x < W; x++) {
    const i = y * W + x; if (TE[i] < .02 || TE[i] > .97) continue;
    let r = 0, g = 0, b = 0, p = 0; for (let v = -4; v <= 4; v++) for (let u = -4; u <= 4; u++) { const X = x + u, Y = y + v; if (X < 0 || X >= W || Y >= HZ) continue; const k = Y * W + X; if (TE[k] < .97) continue; const w = 1 / (1 + u * u + v * v); r += S[k * 3] * w; g += S[k * 3 + 1] * w; b += S[k * 3 + 2] * w; p += w; }
    if (p > 0) { SF[i * 3] = r / p; SF[i * 3 + 1] = g / p; SF[i * 3 + 2] = b / p; }
  }
  BT = new Float32Array(W * 90);   // lignes 496 à 585
  for (const [x0, x1, y0, y1] of [[861, 919, 497, 578.4], [1031, 1060, 511, 553.4]]) for (let y = Math.floor(y0); y < y1; y++) for (let x = x0; x <= x1; x++) {
    const j = (y * W + x) * 3, l = .3 * S[j] + .59 * S[j + 1] + .11 * S[j + 2], my = suit(RIVAGE, x);
    let a; if (y < my + 1) a = ss(.5, .66, l); else { let e = 0; const q = (y - HZ) * 3; for (let c = 0; c < 3; c++) e = Math.max(e, Math.abs(S[j + c] - RC[q + c])); a = ss(.1, .24, e); }
    if (Math.abs(x - (x0 < 900 ? 891.5 : 1045.5)) < 1.6 && y > y0 + 3) a = Math.max(a, .8);
    BT[(y - 496) * W + x] = a;
  }
}
// un dégradé vertical, courbe sans cassure par des points (hauteur au-dessus de l'horizon, couleur)
function degrade(pts) {
  const n = pts.length, X = pts.map((p) => p[0]), C = pts.map((p) => hexa(p[1])), o = new Float32Array(HZ * 3);
  for (let c = 0; c < 3; c++) {
    const Y = C.map((v) => v[c]), d = [], m = []; for (let i = 0; i < n - 1; i++) d[i] = (Y[i + 1] - Y[i]) / (X[i + 1] - X[i]);
    for (let i = 0; i < n; i++) m[i] = i === 0 ? d[0] : i === n - 1 ? d[n - 2] : d[i - 1] * d[i] <= 0 ? 0 : 2 / (1 / d[i - 1] + 1 / d[i]);
    for (let y = 0; y < HZ; y++) { const h = HZ - .5 - y; let i = 0; while (i < n - 2 && h > X[i + 1]) i++; const w = X[i + 1] - X[i], t = bo((h - X[i]) / w), t2 = t * t, t3 = t2 * t;
      o[y * 3 + c] = (2 * t3 - 3 * t2 + 1) * Y[i] + (t3 - 2 * t2 + t) * w * m[i] + (-2 * t3 + 3 * t2) * Y[i + 1] + (t3 - t2) * w * m[i + 1]; }
  }
  return o;
}
const lireN = (x, y) => { if (y < 0 || y >= HZ - 1 || x < 0 || x >= W - 1) return 0; const a = Math.floor(x), b = Math.floor(y), u = x - a, v = y - b, i = b * W + a; return (NU[i] * (1 - u) + NU[i + 1] * u) * (1 - v) + (NU[i + W] * (1 - u) + NU[i + W + 1] * u) * v; };
// des nuages de l'image reposés ailleurs, plus grands ou retournés : [boîte d'origine, x, y, échelle, retourné, force]
const BOITES = { A: [0, 380, 160, 292], C: [664, 900, 366, 426], F: [1390, 1622, 446, 503], D: [466, 618, 426, 466], E: [1290, 1846, 120, 304] };
function nuagesEn(poses) {
  const o = new Float32Array(OW * HZ);
  for (const [nom, dx, dy, e, ret, f] of poses) {
    const [a, b, c, d] = BOITES[nom], l = (b - a) * e, h = (d - c) * e;
    for (let y = Math.max(0, Math.floor(dy)); y < Math.min(HZ, dy + h); y++) for (let x = Math.max(0, Math.floor(dx + XO)); x < Math.min(OW, dx + XO + l); x++) {
      const u = (x - XO - dx) / e, v = (y - dy) / e, sx = ret ? b - u : a + u, sy = c + v;
      const bord = ss(0, 14, u) * ss(0, 14, (b - a) - u) * ss(0, 6, v) * ss(0, 6, (d - c) - v), n = lireN(sx, sy) * f * bord, i = y * OW + x; o[i] = 1 - (1 - o[i]) * (1 - bo(n, 0, .97));
    }
  }
  return o;
}
const ETOILES = (() => { const l = []; for (let i = 0; i < 620; i++) { const x = Math.floor(alea(i + 1) * OW), y = Math.floor(Math.pow(alea(i + 900), 1.25) * 470), m = Math.pow(alea(i + 1900), 7); l.push([x, y, .16 + .84 * m, .55 + .65 * m, alea(i + 3000)]); } return l; })();
// les fenêtres : [x, y, demi-largeur, demi-hauteur]
const FENETRES = [[1689.3, 487.6, 2.6, 4.2], [1705.4, 485.4, 2.6, 3.4], [1726.5, 485, 2.1, 3], [1722.8, 496, 2.4, 3.2], [1646, 398.4, 1.3, 3], [1646, 438.6, 1.6, 3.6], [1646.5, 490, 3, 5.4]];
const VILLAGE_F = [[869, 486], [875, 486.4], [890, 485.6], [898, 486], [911, 484.6], [918, 485], [925, 484.4], [936.4, 479], [947, 484.8], [954, 485], [965, 485.4], [972, 485.6], [996, 487.4]];

function composer(o) {
  const G = degrade(o.ciel), G2 = o.loin ? degrade(o.loin) : G, P = new Float32Array(OW * OH * 3), so = o.soleil, lu = o.lune, nu = o.nuages, te = o.terre, me = o.mer, re = o.reflet;
  const plus = o.plus ? nuagesEn(o.plus) : null, sombres = o.sombres ? nuagesEn(o.sombres) : null, cs = o.cSombre ? hexa(o.cSombre) : null;
  const n1 = hexa(nu.pres), n2 = hexa(nu.loin || nu.pres), dc = so && so.disque ? hexa(so.disque) : null, hc = so ? hexa(so.halo) : null, lc = [.80, .87, 1], ax = so ? so.x : lu ? lu.x : 1219;
  const mf = hexa(me.loin), mp = hexa(me.pres), rc = re ? hexa(re.c) : null, br = o.brume ? hexa(o.brume.c) : null;
  const ecran = (P, k, r, g, b) => { P[k] = 1 - (1 - P[k]) * (1 - bo(r)); P[k + 1] = 1 - (1 - P[k + 1]) * (1 - bo(g)); P[k + 2] = 1 - (1 - P[k + 2]) * (1 - bo(b)); };
  /* le ciel */
  for (let y = 0; y < HZ; y++) for (let X = 0; X < OW; X++) {
    const x = X - XO, k = (y * OW + X) * 3, sx = x < 0 ? -x : x, i = y * W + sx, j = i * 3, q = y * 3;
    let a = NU[i] * (x < 0 ? (y > 330 ? 1 - ss(40, 260, -x) : 1 - ss(0, 70, -x)) : 1);
    if (o.photo) {   // l'image telle quelle, sans les textes
      const w = x < 0 ? 1 : Math.max(refait(x, y), 1 - ss(0, 150, x)); for (let c = 0; c < 3; c++) P[k + c] = w <= 0 ? S[j + c] : mel(S[j + c], mel(M[j + c], BLANC[c], a), w);
      continue;
    }
    const pr = o.loin ? Math.exp(-(((x - ax) / (so.etale || 640)) ** 2)) : 1;
    let r = mel(G2[q], G[q], pr), g = mel(G2[q + 1], G[q + 1], pr), b = mel(G2[q + 2], G[q + 2], pr);
    if (so) {
      const dx = x - so.x, dy = y - so.y, d = Math.hypot(dx, dy), h1 = so.a1 * Math.exp(-d / so.r1), h2 = so.a2 * Math.exp(-((d / so.r2) ** 2)), h3 = (so.a3 || 0) * Math.exp(-((dx / 480) ** 2)) * Math.exp(-(HZ - y) / 52), h = bo(h1 + h2 + h3);
      r = 1 - (1 - r) * (1 - h * hc[0]); g = 1 - (1 - g) * (1 - h * hc[1]); b = 1 - (1 - b) * (1 - h * hc[2]);
      if (h2 + h1 > .02 && o.chaud) { const t = bo((h1 + h2) * o.chaud); r = mel(r, hc[0], t * .5); g = mel(g, hc[1], t * .5); b = mel(b, hc[2], t * .5); }
      if (dc) { const t = 1 - ss(so.r - 1, so.r + 1.2, d); r = mel(r, dc[0], t); g = mel(g, dc[1], t); b = mel(b, dc[2], t); }
    }
    P[k] = r; P[k + 1] = g; P[k + 2] = b;
  }
  if (o.etoiles) for (const [x, y, f, ray, t] of ETOILES) for (let v = -2; v <= 2; v++) for (let u = -2; u <= 2; u++) { const X = x + u, Y = y + v; if (X < 0 || X >= OW || Y < 0 || Y >= HZ) continue;
    const a = f * o.etoiles * Math.exp(-(u * u + v * v) / (ray * ray)) * bo((HZ - 40 - Y) / 200, 0, 1) * (lu ? 1 - .85 * Math.exp(-((Math.hypot(X - XO - lu.x, Y - lu.y) / 130) ** 2)) : 1); if (a > .004) ecran(P, (Y * OW + X) * 3, a * mel(.86, 1, t), a * mel(.9, .95, t), a); }
  if (lu) {   // la lune, son halo, sa phase
    const R = lu.r || 19, f = lu.f, an = lu.angle * Math.PI / 180, ca = Math.cos(an), sa = Math.sin(an), fo = .25 + .75 * f;
    for (let y = 0; y < HZ; y++) for (let X = 0; X < OW; X++) {
      const dx = X - XO - lu.x, dy = y - lu.y, d = Math.hypot(dx, dy); if (d > 560) continue; const k = (y * OW + X) * 3;
      const h = fo * (.34 * Math.exp(-Math.max(0, d - R) / 26) + .2 * Math.exp(-((d / 210) ** 2))); ecran(P, k, h * lc[0], h * lc[1], h * lc[2]);
      if (d < R + 1.5) {
        const u = (dx * ca + dy * sa) / R, v = (-dx * sa + dy * ca) / R, bord = Math.sqrt(Math.max(0, 1 - v * v)), cl = ss(-.07, .07, u - bord * (1 - 2 * f)), di = 1 - ss(R - 1, R + 1, d);
        const mers = .13 * Math.exp(-((u + .25) ** 2 + (v + .3) ** 2) / .09) + .1 * Math.exp(-((u - .2) ** 2 + (v + .05) ** 2) / .06) + .09 * Math.exp(-((u + .1) ** 2 + (v - .4) ** 2) / .05);
        for (let c = 0; c < 3; c++) P[k + c] = mel(P[k + c], mel(P[k + c] + .035, [1, .985, .93][c] * (1 - mers), cl), di);
      }
    }
  }
  if (!o.photo) for (let y = 0; y < HZ; y++) for (let X = 0; X < OW; X++) {   // les nuages et les mouettes, par-dessus
    const x = X - XO, sx = x < 0 ? -x : x, i = y * W + sx, k = (y * OW + X) * 3;
    let a = NU[i] * nu.a * (x < 0 ? (y > 330 ? 1 - ss(40, 260, -x) : 1 - ss(0, 70, -x)) : 1); const w = Math.exp(-(((x - ax) / 520) ** 2));
    if (sombres) { const s = sombres[y * OW + X]; if (s > .003) for (let c = 0; c < 3; c++) P[k + c] = mel(P[k + c], cs[c], bo(s)); }
    if (plus) a = 1 - (1 - bo(a)) * (1 - bo(plus[y * OW + X]));
    if (a > .003) { a = bo(a, 0, .985); P[k] = mel(P[k], mel(n2[0], n1[0], w), a); P[k + 1] = mel(P[k + 1], mel(n2[1], n1[1], w), a); P[k + 2] = mel(P[k + 2], mel(n2[2], n1[2], w), a); }
    if (o.mouettes && x > 1044 && x < 1182 && MO[i] > .01) { const m = MO[i] * o.mouettes; P[k] = mel(P[k], .13, m); P[k + 1] = mel(P[k + 1], .17, m); P[k + 2] = mel(P[k + 2], .27, m); }
  }
  /* la mer */
  const nl = BASM - HZ + 1, qe = (HZ - 34) * 3, ec = o.photo ? [.94, .94, .92] : [0, 1, 2].map((c) => mel((o.loin ? G2 : G)[qe + c], 1, me.eclat === undefined ? .12 : me.eclat));   // la couleur du ciel bas, que l'eau renvoie
  const tri = (u) => { const r = u % 640; return r <= 320 ? r : 640 - r; };   // à gauche de l'image, ses 320 premières colonnes de mer en miroir : mêmes vagues, aucun raccord
  for (let y = HZ; y < OH; y++) { let l = y - HZ; const lp = (l - nl + 1) % 92, ls = l < nl ? l : nl - 1 - (lp <= 46 ? lp : 92 - lp), f = Math.pow(bo(l / (nl - 1)), .62), bas = l > nl ? 1 - .0016 * (l - nl) : 1;
    for (let X = 0; X < OW; X++) {
      const x = X - XO, k = (y * OW + X) * 3; let cl, cr;
      const sx = x >= 0 ? x : tri(-x), i = ls * W + sx;
      if (o.photo) { const j = ((HZ + (x < 0 ? Math.max(9, ls) : ls)) * W + sx) * 3; P[k] = S[j] * bas; P[k + 1] = S[j + 1] * bas; P[k + 2] = S[j + 2] * bas; continue; }
      cl = CL[i]; cr = CR[i];
      const c0 = mel(mf[0], mp[0], f), c1 = mel(mf[1], mp[1], f), c2 = mel(mf[2], mp[2], f);
      cr *= bas; P[k] = mel(c0 * cr, ec[0], cl); P[k + 1] = mel(c1 * cr, ec[1], cl); P[k + 2] = mel(c2 * cr, ec[2], cl);
      if (re) { const gx = Math.round(1235 + (x - re.x) / (re.l || 1)); if (gx > 1060 && gx < 1420) { const g = GL[ls * W + gx] * re.a * (l > nl ? bo(1 - (l - nl) / 70) : 1); if (g > .004) { P[k] = mel(P[k], rc[0], g); P[k + 1] = mel(P[k + 1], rc[1], g); P[k + 2] = mel(P[k + 2], rc[2], g); } } }
      if (me.lueur) { const h = me.lueur[1] * Math.exp(-(((x - ax) / 460) ** 2)) * Math.exp(-l / 60), z = hexa(me.lueur[0]); ecran(P, k, h * z[0], h * z[1], h * z[2]); }
    } }
  /* la terre, puis les voiliers */
  const cote = [.27, .40, .545], gh = [G[(HZ - 14) * 3], G[(HZ - 14) * 3 + 1], G[(HZ - 14) * 3 + 2]];
  for (let y = 330; y < OH; y++) for (let X = 0; X < OW; X++) {
    const x = X - XO, k = (y * OW + X) * 3; let a, r, g, b, bat = 0;
    if (x < 0) {   // au-delà de l'image : la côte lointaine, qui descend vers l'horizon
      if (y > HZ + 1) continue; const h = 507 + 21 * ss(20, 470, -x) + 1.5 * Math.sin(x * .021) + 1.1 * Math.sin(x * .067 + 1.3) + .6 * Math.sin(x * .19); a = bo(y - h + .5) * bo(HZ + 1.4 - y); if (a <= 0) continue;
      const q = (Math.min(HZ - 1, Math.max(509, Math.round(mel(509, HZ - 1, bo((y - h) / Math.max(1, HZ - h)))))) * W + 6) * 3; r = SF[q]; g = SF[q + 1]; b = SF[q + 2];
    } else if (y < H - 184) { a = TE[y * W + x]; const q = (y * W + x) * 3; if (y >= 496 && y < 586) bat = BT[(y - 496) * W + x]; if (a <= .003 && bat <= .003) continue; r = SF[q]; g = SF[q + 1]; b = SF[q + 2]; if (o.photo && a > .97 && !bat) { P[k] = r; P[k + 1] = g; P[k + 2] = b; continue; } }
    else { a = 0; if (x > 1440) { let n = 0; for (let u = -4; u <= 4; u += 4) for (let v = -4; v <= 4; v += 4) if (dansPoly(BAS, x + u + .5, y + v + .5)) n++; a = n / 9; } if (a <= 0) continue; const q = (Math.round(664 - (y - 664) * .1) * W + Math.round(bo(x + (y - 664) * .62, 1592, 1842))) * 3, om = 1 - .62 * ss(0, 58, y - 660 + (1592 - Math.min(1592, x)) * .2); r = S[q] * om; g = S[q + 1] * om; b = S[q + 2] * mel(om, 1, .12); }
    if (o.photo) { if (a > 0) { P[k] = mel(P[k], r, a); P[k + 1] = mel(P[k + 1], g, a); P[k + 2] = mel(P[k + 2], b, a); } continue; }
    const l = .3 * r + .59 * g + .11 * b, R0 = r, G0 = g, B0 = b; r = mel(l, r, te.sat); g = mel(l, g, te.sat); b = mel(l, b, te.sat);
    if (te.gam) { r = Math.pow(bo(r), te.gam); g = Math.pow(bo(g), te.gam); b = Math.pow(bo(b), te.gam); }
    r *= te.m[0]; g *= te.m[1]; b *= te.m[2];
    const loin = x < 1292 ? 1 : 0, hz = loin ? te.brume || 0 : 0; if (hz) { r = mel(r, gh[0], hz); g = mel(g, gh[1], hz); b = mel(b, gh[2], hz); }
    if (te.bord && so && loin) { const w = te.bord * Math.exp(-(((x - so.x) / 200) ** 2)) * ss(HZ, 470, y); r = 1 - (1 - r) * (1 - w * hc[0]); g = 1 - (1 - g) * (1 - w * hc[1] * .8); b = 1 - (1 - b) * (1 - w * hc[2] * .6); }
    if (a > 0) { P[k] = mel(P[k], bo(r), a); P[k + 1] = mel(P[k + 1], bo(g), a); P[k + 2] = mel(P[k + 2], bo(b), a); }
    if (bat > .003) { const v = te.voile || te.m; P[k] = mel(P[k], bo(R0 * v[0]), bat); P[k + 1] = mel(P[k + 1], bo(G0 * v[1]), bat); P[k + 2] = mel(P[k + 2], bo(B0 * v[2]), bat); }
  }
  if (br) for (let y = 300; y < OH; y++) for (let X = 0; X < OW; X++) {   // le brouillard : ce qui est loin s'efface
    const x = X - XO, k = (y * OW + X) * 3; let d;
    if (y < HZ) d = x < 1300 ? o.brume.loin : x > 1450 ? o.brume.pres : mel(o.brume.loin, o.brume.pres, (x - 1300) / 150); else { const p = bo((y - HZ) / 130); d = mel(o.brume.loin, o.brume.bas, Math.pow(p, .55)); if (x > 1330 && y < 600) d = Math.min(d, mel(d, o.brume.pres, ss(1330, 1480, x))); }
    d *= y < 440 ? mel(.6, 1, ss(300, 440, y)) : 1; for (let c = 0; c < 3; c++) P[k + c] = mel(P[k + c], br[c], d);
  }
  /* les lumières : fenêtres, village, lanterne du phare et son halo, feu de mât */
  if (o.feux) {
    const f = o.feux, tache = (x, y, sx, sy, c, a, R) => { for (let Y = Math.max(0, Math.floor(y - R)); Y <= Math.min(OH - 1, y + R); Y++) for (let X = Math.max(0, Math.floor(x + XO - R)); X <= Math.min(OW - 1, x + XO + R); X++) { const u = (X - XO - x) / sx, v = (Y - y) / sy, w = a * Math.exp(-(u * u + v * v)); if (w > .003) ecran(P, (Y * OW + X) * 3, w * c[0], w * c[1], w * c[2]); } };
    const pan = (x, y, l, h, c, a) => { for (let Y = Math.floor(y - h - 1); Y <= y + h + 1; Y++) for (let X = Math.floor(x - l - 1); X <= x + l + 1; X++) { const t = bo(l + .5 - Math.abs(X - x)) * bo(h + .5 - Math.abs(Y - y)) * a, k = (Y * OW + X + XO) * 3; if (t > 0) for (let c0 = 0; c0 < 3; c0++) P[k + c0] = mel(P[k + c0], c[c0], t); } };
    for (const [x, y, l, h] of FENETRES) { pan(x, y, l, h, [1, .83, .48], .92 * f); tache(x, y, 11, 11, [1, .68, .3], .22 * f, 26); }
    for (const [x, y] of VILLAGE_F) { pan(x, y, .9, 1.1, [1, .84, .5], .95 * f); tache(x, y, 6, 5, [1, .7, .34], .24 * f, 14); }
    tache(935, 486, 70, 12, [1, .72, .4], .13 * f, 160); tache(891, 500.5, 1.5, 1.5, [1, .97, .9], .95 * f, 6); tache(891, 500.5, 7, 7, [1, .95, .85], .25 * f, 18); tache(1045.4, 514, 1.2, 1.2, [1, .96, .88], .8 * f, 5);
    pan(1647.4, 363.6, 8.6, 5.2, [1, .95, .78], .85 * f); tache(1647.2, 363.6, 7, 7, [1, .97, .86], 1 * f, 22); tache(1647.2, 363.6, 26, 26, [1, .88, .58], .62 * f, 80); tache(1647.2, 363.6, 92, 92, [1, .82, .5], .2 * f, 260);
    for (let l = 0; l < 90; l++) for (let X = 0; X < 40; X++) { const y = 596 + l, x = 1627 + X, j = y < 627 ? .16 * f * GL[Math.min(nl - 1, 20 + l) * W + 1215 + X] * Math.exp(-(((X - 20) / 11) ** 2)) : 0; if (j > .003) ecran(P, (y * OW + x + XO) * 3, j, j * .85, j * .55); }
  }
  /* vers l'écran, avec un grain infime (pas de paliers dans les dégradés) */
  const c = new OffscreenCanvas(OW, OH), g = c.getContext('2d'), I = g.createImageData(OW, OH), D = I.data;
  for (let i = 0, k = 0; k < D.length; i += 3, k += 4) { const n = (Math.random() + Math.random() - 1) * .9; D[k] = P[i] * 255 + n + .5; D[k + 1] = P[i + 1] * 255 + n + .5; D[k + 2] = P[i + 2] * 255 + n + .5; D[k + 3] = 255; }
  g.putImageData(I, 0, 0); return c;
}
const BAS = [[1452, 757], [1486, 722], [1520, 694], [1548, 676], [1566, 667], [1582, 660], [1847, 640], [1900, 640], [1900, 800], [1452, 800]];

/* ---- les moments ---- */
const JOUR = [[0, '#dcebf3'], [30, '#cfe4f1'], [90, '#abd2ee'], [150, '#88c1ea'], [230, '#63aae1'], [310, '#4795d7'], [390, '#3582cb'], [470, '#2771be'], [528, '#1e65b3']];
const NUIT = [[0, '#3d5f95'], [40, '#315289'], [110, '#254379'], [190, '#1b3566'], [280, '#132854'], [390, '#0c1c41'], [528, '#081330']];
const sol = (x, y, o) => Object.assign({ x, y, r: 27, disque: '#fff8dd', halo: '#fff0cf', a1: .75, r1: 40, a2: .42, r2: 190, a3: 0 }, o);
const MOMENTS = {
  a: { ciel: [[0, '#f4a67a'], [22, '#e09689'], [70, '#ac82a0'], [130, '#7f77a8'], [210, '#54639c'], [300, '#394f8b'], [400, '#283c74'], [528, '#1a2a5a']], loin: [[0, '#8f82a6'], [22, '#7f79a4'], [70, '#666ba0'], [130, '#505e98'], [210, '#3d508b'], [300, '#30447c'], [400, '#24366a'], [528, '#182755']],
    soleil: sol(610, 545, { disque: '', halo: '#ffb07a', a1: 0, a2: .42, r2: 260, a3: .2, etale: 620 }), nuages: { pres: '#f0a08e', loin: '#6f6b98', a: .85 }, terre: { m: [.36, .35, .50], sat: .55, brume: .1, voile: [.62, .56, .70] }, mer: { loin: '#8f7f9f', pres: '#33477a', lueur: ['#ff9f70', .22] }, etoiles: .35, feux: .95 },
  j0: { ciel: [[0, '#ffc27d'], [24, '#fab98a'], [80, '#dcb0a5'], [140, '#b3aabd'], [220, '#8a9fca'], [310, '#658ec8'], [400, '#4a7abd'], [528, '#3363aa']], loin: [[0, '#e3bfae'], [24, '#d7bbb5'], [80, '#bab4c2'], [140, '#9aabcb'], [220, '#7a9dcd'], [310, '#5c8bc8'], [400, '#4577ba'], [528, '#3161a8']],
    soleil: sol(642, 470, { disque: '#ffe9a8', halo: '#ffbf66', a1: .75, r1: 42, a2: .6, r2: 200, a3: .25 }), chaud: .5, nuages: { pres: '#ffd2a0', loin: '#e2b9b4', a: 1.05 }, terre: { m: [.70, .60, .60], sat: .85, brume: .08, bord: .28, voile: [.95, .84, .78] }, mer: { loin: '#cfa79a', pres: '#567aa8', lueur: ['#ffb870', .26] }, reflet: { x: 642, c: '#ffd9a0', a: .4, l: .8 }, mouettes: .9 },
  j1: { ciel: [[0, '#fbdca8'], [26, '#f3d7b4'], [80, '#d8d0c6'], [140, '#b2c7d7'], [220, '#84b3dc'], [310, '#5d9dd6'], [400, '#4287ca'], [528, '#2a6cb8']],
    soleil: sol(676, 440, { disque: '#fff1bc', halo: '#ffd688', a1: .75, r1: 42, a2: .55, r2: 195, a3: .12 }), chaud: .35, nuages: { pres: '#ffe6bd', loin: '#f3e2d6', a: 1.05 }, terre: { m: [.90, .84, .78], sat: .97, brume: .05, bord: .16, voile: [1, .97, .9] }, mer: { loin: '#b4b9ba', pres: '#4a84b0', lueur: ['#ffd48c', .12] }, reflet: { x: 676, c: '#ffe4a8', a: .72 }, mouettes: .95 },
  j2: { ciel: [[0, '#f0e6d6'], [28, '#e2e3e0'], [90, '#bdd6e8'], [150, '#97c5e9'], [230, '#6dafe3'], [310, '#4d99d9'], [400, '#3784cd'], [528, '#2169b7']],
    soleil: sol(742, 396, { disque: '#fff6d2', halo: '#ffe7ac', a1: .78, r1: 42, a2: .48, r2: 195 }), chaud: .18, nuages: { pres: '#fff5e2', loin: '#faf2ec', a: 1.08 }, terre: { m: [1, .97, .93], sat: 1, voile: [1, 1, .98] }, mer: { loin: '#8db6d0', pres: '#4387ba' }, reflet: { x: 742, c: '#fff0c4', a: .82 }, mouettes: 1 },
  j3: { ciel: JOUR, soleil: sol(846, 344), nuages: { pres: '#fffdf6', loin: '#fbfafa', a: 1.12 }, terre: { m: [1.05, 1.04, 1.03], sat: 1.04 }, mer: { loin: '#74afd8', pres: '#3f88c1' }, reflet: { x: 846, c: '#fff9e2', a: .72, l: .94 }, mouettes: 1 },
  j4: { ciel: JOUR, soleil: sol(965, 320, { halo: '#fff4dc' }), nuages: { pres: '#ffffff', loin: '#fcfcfc', a: 1.14 }, terre: { m: [1.07, 1.06, 1.05], sat: 1.05 }, mer: { loin: '#74b0da', pres: '#3e89c3' }, reflet: { x: 965, c: '#fffbea', a: .68, l: .92 }, mouettes: 1 },
  j5: { ciel: [[0, '#eae6dc'], [30, '#dbe4e6'], [90, '#b5d4ea'], [150, '#90c2e9'], [230, '#69ace1'], [310, '#4b96d7'], [390, '#3883cb'], [470, '#2972be'], [528, '#1f66b4']],
    soleil: sol(1064, 338, { disque: '#fff7d6', halo: '#ffecbe' }), chaud: .1, nuages: { pres: '#fff8ea', loin: '#fbf6f2', a: 1.1 }, terre: { m: [1.03, 1.01, .98], sat: 1.02 }, mer: { loin: '#80b2d2', pres: '#4187bd' }, reflet: { x: 1064, c: '#fff3cc', a: .8, l: .97 }, mouettes: 1 },
  j6: { photo: 1, ciel: JOUR, nuages: { pres: '#ffffff', a: 1 }, terre: { m: [1, 1, 1], sat: 1 }, mer: { loin: '#5590bb', pres: '#4383b4' } },
  j7: { ciel: [[0, '#ffc981'], [26, '#fbc690'], [80, '#e6c3ab'], [140, '#c0bcc2'], [220, '#92acce'], [310, '#6a98cc'], [400, '#4c82c1'], [528, '#3268ae']], loin: [[0, '#f0d3b8'], [26, '#e4d0be'], [80, '#c9c9cb'], [140, '#a8bfd3'], [220, '#83add5'], [310, '#6098d0'], [400, '#4682c3'], [528, '#2f68b0']],
    soleil: sol(1286, 476, { disque: '#ffefb0', halo: '#ffc868', a1: .78, r1: 46, a2: .6, r2: 205, a3: .22 }), chaud: .5, nuages: { pres: '#ffe0ac', loin: '#f0d8cc', a: 1.05 }, terre: { m: [.92, .82, .70], sat: .95, brume: .05, bord: .14, voile: [1, .94, .84] }, mer: { loin: '#c3ada0', pres: '#4d7fa9', lueur: ['#ffc070', .16] }, reflet: { x: 1290, c: '#ffe09a', a: 1 }, mouettes: 1 },
  j8: { ciel: [[0, '#ff9d4e'], [22, '#fb9a5e'], [70, '#e49383'], [130, '#bd8fa1'], [210, '#9088b4'], [300, '#697cb6'], [400, '#4c6aa9'], [528, '#345294']], loin: [[0, '#dba395'], [22, '#cc9f9e'], [70, '#b097ad'], [130, '#928fb6'], [210, '#7685b9'], [300, '#5b78b6'], [400, '#4567a8'], [528, '#305092']],
    soleil: sol(1346, 512, { disque: '#ffdf8e', halo: '#ff9d48', a1: .8, r1: 44, a2: .62, r2: 215, a3: .3 }), chaud: .6, nuages: { pres: '#ffb679', loin: '#cb9aa6', a: 1.05 }, terre: { m: [.64, .50, .49], sat: .82, brume: .08, bord: .1, voile: [.95, .75, .68] }, mer: { loin: '#d29384', pres: '#53689a', lueur: ['#ff9d58', .3] }, reflet: { x: 1350, c: '#ffc070', a: .95 }, mouettes: .95, feux: .55 },
  c: { ciel: [[0, '#f28d5e'], [20, '#df8274'], [66, '#ab7293'], [124, '#7a67a0'], [200, '#4f5696'], [290, '#364684'], [390, '#25346c'], [528, '#172350']], loin: [[0, '#76709b'], [20, '#6a699a'], [66, '#565e95'], [124, '#45538b'], [200, '#36477e'], [290, '#2a3b70'], [390, '#1f2f60'], [528, '#15214c']],
    soleil: sol(1346, 548, { disque: '', halo: '#ff935c', a1: 0, a2: .42, r2: 270, a3: .24, etale: 620 }), nuages: { pres: '#e98c7e', loin: '#5d5c8b', a: .85 }, terre: { m: [.31, .29, .43], sat: .5, brume: .08, voile: [.55, .48, .62] }, mer: { loin: '#8b708f', pres: '#2c3c6e', lueur: ['#ff8a58', .26] }, reflet: { x: 1346, c: '#ff9f74', a: .22, l: 1.2 }, etoiles: .4, feux: 1 },
  n0: { ciel: [[0, '#33507f'], [40, '#294573'], [110, '#1f3864'], [190, '#172b54'], [280, '#102144'], [390, '#0a1735'], [528, '#060f26']], nuages: { pres: '#33476f', a: .6 }, terre: { m: [.17, .215, .345], sat: .35, voile: [.26, .32, .46] }, mer: { loin: '#2f4b79', pres: '#12254a' }, etoiles: 1, feux: 1 },
};
const nuitLune = (f, angle, k) => ({ ciel: NUIT, lune: { x: 1120, y: 352, f, angle }, nuages: { pres: '#6d86b8', loin: '#3c5180', a: .62 }, terre: { m: [.2 + .05 * k, .25 + .06 * k, .39 + .08 * k], sat: .36, voile: [.34 + .16 * k, .41 + .17 * k, .56 + .18 * k] }, mer: { loin: '#385889', pres: '#162c56' }, reflet: { x: 1120, c: '#cfdcff', a: .22 + .5 * k, l: .8 }, etoiles: .95 - .4 * k, feux: 1 });
Object.assign(MOMENTS, { n1: nuitLune(.17, 38, .25), n2: nuitLune(.5, 26, .55), n3: nuitLune(.985, 0, 1), n4: nuitLune(.5, 154, .55), n5: nuitLune(.17, 142, .25) });
// les éclaircies : les mêmes moments, avec bien plus de nuages (ceux de l'image, reposés ailleurs)
const ECLAIRCIES = [['C', 700, 256, 1.95, false, 1.25], ['A', 1236, 268, .92, true, 1.7], ['A', 505, 352, .55, false, 1.5], ['F', 968, 430, 1.1, true, 1.25], ['C', 1010, 372, 1.05, true, 1.2], ['A', -330, 300, 1, true, 1.5], ['C', 560, 60, 2.6, true, .9], ['A', 1380, 20, 1.5, false, 1.2], ['A', 420, 150, 1.3, true, 1.1]];
const GRIS = [['A', -560, 120, 2.4, false, .95], ['A', 60, 40, 2.7, true, .95], ['A', 760, 110, 2.5, false, .95], ['A', 1180, 10, 2.8, true, .95], ['C', -200, 300, 3, false, .6], ['C', 420, 270, 3.1, true, .6], ['C', 1080, 290, 3, false, .6], ['F', 660, 388, 1.9, false, .7], ['F', 1240, 392, 1.7, true, .7], ['F', 60, 392, 2, true, .7]];
const GRIS_B = [['A', -300, 200, 1.8, true, .8], ['A', 420, 180, 1.9, false, .8], ['A', 1020, 210, 1.7, true, .8], ['C', 760, 380, 2, true, .7], ['C', 120, 370, 2.2, false, .7], ['C', 1330, 360, 2, false, .7]];
const gris = (ciel, cs, nc, terre, mer, plus) => Object.assign({ ciel: [0, 45, 115, 200, 300, 400, 528].map((h, i) => [h, ciel[i]]), sombres: GRIS, cSombre: cs, plus: GRIS_B, nuages: { pres: nc, a: .35 }, terre, mer }, plus);
const TEMPS = {
  'couvert-jour': gris(['#d5dde1', '#c8d2d9', '#b6c3cd', '#a3b2bf', '#90a1b1', '#8092a4', '#708398'], '#8596a7', '#d9e0e5', { m: [.80, .83, .86], sat: .74, brume: .1 }, { loin: '#a4b8c5', pres: '#5f8199' }, { mouettes: .8 }),
  'couvert-penombre': gris(['#a0a5b4', '#8b92a6', '#757f97', '#606c86', '#4f5b75', '#424d67', '#353f58'], '#4c5670', '#a3a8b8', { m: [.44, .47, .57], sat: .55, brume: .1, voile: [.62, .65, .74] }, { loin: '#757f96', pres: '#3c506b' }, { feux: .9 }),
  'couvert-nuit': gris(['#323f56', '#2b374d', '#242f43', '#1d2738', '#17202f', '#121a27', '#0e141f'], '#1a2333', '#3a475f', { m: [.17, .205, .30], sat: .3, voile: [.28, .33, .44] }, { loin: '#2a374c', pres: '#141e2f' }, { feux: 1 }),
  'pluie-jour': gris(['#b4bec5', '#a5b1ba', '#92a0ac', '#7f8f9d', '#6e7f8f', '#5f7082', '#516274'], '#63758a', '#b7c1c8', { m: [.60, .65, .70], sat: .6, brume: .3 }, { loin: '#8b9ca9', pres: '#4d6a7f' }, {}),
  'pluie-penombre': gris(['#7b8494', '#6b7587', '#5b6578', '#4c566a', '#40495d', '#353e51', '#2b3344'], '#3b4458', '#7d8696', { m: [.34, .38, .47], sat: .45, brume: .22, voile: [.5, .54, .62] }, { loin: '#5d687b', pres: '#304054' }, { feux: .95 }),
  'pluie-nuit': gris(['#28334540', '#232d3e', '#1d2635', '#18202d', '#131a25', '#0f151e', '#0b1018'].map((h) => h.slice(0, 7)), '#151c28', '#2d384a', { m: [.14, .17, .25], sat: .28, brume: .12, voile: [.23, .27, .36] }, { loin: '#222d3e', pres: '#101826' }, { feux: 1 }),
  'brouillard-jour': gris(['#d8dee0', '#d2d9dc', '#c8d1d6', '#bcc8d0', '#afbdc8', '#a2b2bf', '#95a6b5'], '#b4c0c9', '#dfe5e8', { m: [.82, .85, .88], sat: .6 }, { loin: '#c6cfd4', pres: '#7e98a8' }, { brume: { c: '#d3dadd', loin: .8, pres: .42, bas: .2 } }),
  'brouillard-penombre': gris(['#9ba1ae', '#9299a7', '#868e9e', '#788192', '#6a7386', '#5d667a', '#515a6e'], '#767e90', '#a3a9b5', { m: [.46, .49, .58], sat: .45, voile: [.62, .65, .72] }, { loin: '#868d9c', pres: '#4a5b70' }, { brume: { c: '#9299a7', loin: .78, pres: .4, bas: .2 }, feux: .85 }),
  'brouillard-nuit': gris(['#3b4659', '#374154', '#303a4c', '#293243', '#222a39', '#1b2230', '#151b27'], '#29313f', '#434e61', { m: [.17, .20, .29], sat: .3, voile: [.28, .32, .42] }, { loin: '#323d4f', pres: '#182232' }, { brume: { c: '#364153', loin: .76, pres: .36, bas: .2 }, feux: .9 }),
};
function sceneDe(nom) {
  if (TEMPS[nom]) return TEMPS[nom];
  const [t, m] = nom.split('-'), o = MOMENTS[m]; if (t === 'clair') return o;
  const base = o.photo ? Object.assign({}, MOMENTS.j6b) : Object.assign({}, o); base.plus = ECLAIRCIES; base.nuages = Object.assign({}, base.nuages, { a: base.nuages.a * 1.15 }); return base;
}
// l'heure de l'image de départ, recomposée (pour les éclaircies)
MOMENTS.j6b = { ciel: [[0, '#f6dcb8'], [28, '#ecd9c2'], [84, '#cdd3d6'], [145, '#a8c6de'], [225, '#7cb1de'], [310, '#589bd8'], [400, '#4088cd'], [528, '#266cb8']], soleil: sol(1219, 428, { disque: '#fff3c0', halo: '#ffd98c', a1: .78, r1: 44, a2: .55, r2: 200, a3: .1 }), chaud: .35, nuages: { pres: '#ffeccb', loin: '#f6ece4', a: 1.05 }, terre: { m: [1, .97, .92], sat: 1 }, mer: { loin: '#9fb4be', pres: '#4584b2' }, reflet: { x: 1235, c: '#ffeab4', a: .95 }, mouettes: 1 };
const NOMS = [...['clair', 'eclaircies'].flatMap((t) => ['a', 'j0', 'j1', 'j2', 'j3', 'j4', 'j5', 'j6', 'j7', 'j8', 'c', 'n0', 'n1', 'n2', 'n3', 'n4', 'n5'].map((m) => t + '-' + m)), ...Object.keys(TEMPS)];
const pret2 = pret.then(() => { finir(); return 'pret'; });
async function voir1(nom) { await pret2; const t0 = performance.now(), c = composer(sceneDe(nom)), v = $('c'); v.width = OW; v.height = OH; v.getContext('2d').drawImage(c, 0, 0); return nom + ' ' + Math.round(performance.now() - t0) + ' ms'; }
async function planche(noms, col = 2, x0 = XO, y0 = 262, w = W, h = 440) {   // plusieurs moments, le cadre de l'accueil
  await pret2; const v = $('c'), e = 1880 / col / w, l = Math.ceil(noms.length / col); v.width = 1880; v.height = Math.ceil(l * (h * e + 4)); const g = v.getContext('2d'); g.fillStyle = '#222'; g.fillRect(0, 0, v.width, v.height); g.font = '600 13px system-ui'; g.imageSmoothingQuality = 'high';
  noms.forEach((n, i) => { const c = composer(sceneDe(n)), X = (i % col) * w * e, Y = Math.floor(i / col) * (h * e + 4); g.drawImage(c, x0, y0, w, h, X, Y, w * e - 4, h * e); g.fillStyle = 'rgba(0,0,0,.6)'; g.fillRect(X + 4, Y + 4, 120, 18); g.fillStyle = '#fff'; g.fillText(n, X + 9, Y + 17); }); return noms.length + ' moments';
}
async function deposer(nom, q = .91) { await pret2; const b = await composer(sceneDe(nom)).convertToBlob({ type: 'image/webp', quality: q }), r = await fetch('/rendu/' + nom + '.webp', { method: 'PUT', body: b }); return nom + ' ' + r.status + ' ' + Math.round(b.size / 1024) + ' Ko'; }
async function serie(noms = NOMS, q) { window.fait = []; for (const n of noms) { try { fait.push(await deposer(n, q)); } catch (e) { fait.push(n + ' ERREUR ' + e.message); } dire(fait.length + ' / ' + noms.length); await new Promise((o) => setTimeout(o, 0)); } fait.push('fini'); }
pret2.catch((e) => { window.erreur = String(e && e.stack || e); dire(window.erreur); });
