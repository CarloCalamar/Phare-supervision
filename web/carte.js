/* Phare — carte de topologie. Dessine un plan radial des sites autour du cœur
   réseau (datacenters), à partir de l'inventaire. SVG pur, thème et daltonisme
   hérités par les variables CSS. */
'use strict';

const SVGNS = 'http://www.w3.org/2000/svg';
const COULEUR_TYPE = {
  datacenter: '#0072B2', dmz: '#D55E00', serveurs: '#009E73',
  vpn: '#CC79A7', wifi: '#E69F00', site: '#7f8ba0'
};
const NOM_TYPE_CARTE = { datacenter: 'Datacenter', dmz: 'DMZ', serveurs: 'Serveurs', vpn: 'VPN', wifi: 'Wi-Fi', site: 'Site' };

/* Pôles : teintes reprises du schéma réseau de la fondation, pour que la carte
   et le document de référence se lisent ensemble. En mode daltonien on bascule
   sur la palette catégorielle mesurée (Okabe-Ito). Dans tous les cas le nom du
   pôle est écrit sur son secteur : la couleur n'est jamais seule à l'indiquer. */
const COULEUR_POLE = {
  'PAPH': '#61afef', 'Insertion': '#98c379', 'Médico Social': '#c678dd',
  'Protection Enfance': '#d19a66', 'Prévention Spé': '#e06c75',
  'Infrastructure': '#56b6c2', 'Autres': '#8b93a1'
};
const COULEUR_POLE_DALTONIEN = {
  'PAPH': '#0072B2', 'Insertion': '#009E73', 'Médico Social': '#CC79A7',
  'Protection Enfance': '#E69F00', 'Prévention Spé': '#D55E00',
  'Infrastructure': '#56B4E9', 'Autres': '#999999'
};
/* Ordre d'affichage : l'infrastructure en haut, puis les pôles métier. */
const ORDRE_POLES = ['Infrastructure', 'PAPH', 'Médico Social', 'Protection Enfance', 'Insertion', 'Prévention Spé', 'Autres'];
function couleurPole(p) {
  const daltonien = document.documentElement.dataset.couleurs === 'daltonien';
  const t = daltonien ? COULEUR_POLE_DALTONIEN : COULEUR_POLE;
  return t[p] || (daltonien ? COULEUR_POLE_DALTONIEN['Autres'] : COULEUR_POLE['Autres']);
}

function elSvg(nom, attrs) {
  const e = document.createElementNS(SVGNS, nom);
  for (const [k, v] of Object.entries(attrs || {})) e.setAttribute(k, v);
  return e;
}
function varCss(nom) { return getComputedStyle(document.documentElement).getPropertyValue(nom).trim(); }

function etatDuCoeur(etat) {
  const pertinents = (etat.controles || []).filter(c => ['Annuaire', 'DNS', 'Réseau'].includes(c.categorie));
  if (pertinents.some(c => c.etat === 'critique')) return 'critique';
  if (pertinents.some(c => c.etat === 'alerte')) return 'alerte';
  if (pertinents.length) return 'ok';
  return 'inconnu';
}

/* ===== zoom et déplacement ===================================================
   On agit sur le viewBox du SVG, et non sur une transformation CSS : le trait
   reste net à n'importe quel facteur, et les coordonnées des nœuds restent
   justes pour le survol et le clic. La vue choisie SURVIT au redessin — la
   carte est redessinée à chaque changement d'état, et il serait insupportable
   de perdre son zoom toutes les minutes. */
let vueBase = null;     // viewBox naturel, recalculé à chaque dessin
let vueCarte = null;    // viewBox courant, null = vue d'ensemble
const ZOOM_MIN = 0.4, ZOOM_MAX = 12;

function vueCourante() { return vueCarte || vueBase; }
function appliquerVue() {
  const svg = document.getElementById('carteSvg');
  const v = vueCourante();
  if (!svg || !v) return;
  svg.setAttribute('viewBox', `${v.x.toFixed(1)} ${v.y.toFixed(1)} ${v.l.toFixed(1)} ${v.h.toFixed(1)}`);
  const f = vueBase ? vueBase.l / v.l : 1;
  const ind = document.getElementById('carteZoomTaux');
  if (ind) ind.textContent = Math.round(f * 100) + ' %';
  const rz = document.getElementById('carteZoomRaz');
  if (rz) rz.hidden = !vueCarte;
  svg.dataset.zoome = vueCarte ? '1' : '0';
}
/* Conversion écran -> coordonnées du dessin. On passe par getScreenCTM : le SVG
   est centré et peut être bordé de marges (max-height), un calcul à la main sur
   le rectangle englobant se tromperait dès que les proportions diffèrent. */
function pointSvg(svg, clientX, clientY) {
  const m = svg.getScreenCTM();
  if (!m) return null;
  const p = new DOMPoint(clientX, clientY);
  const q = p.matrixTransform(m.inverse());
  return { x: q.x, y: q.y };
}
function zoomer(facteur, centre) {
  if (!vueBase) return;
  const v = vueCourante();
  let nl = v.l / facteur;
  nl = Math.min(vueBase.l / ZOOM_MIN, Math.max(vueBase.l / ZOOM_MAX, nl));
  const reel = nl / v.l;                       // facteur effectif après bornage
  const c = centre || { x: v.x + v.l / 2, y: v.y + v.h / 2 };
  vueCarte = { x: c.x - (c.x - v.x) * reel, y: c.y - (c.y - v.y) * reel, l: v.l * reel, h: v.h * reel };
  if (Math.abs(vueCarte.l - vueBase.l) < 0.5) vueCarte = null;   // revenu à la vue d'ensemble
  appliquerVue();
}
function recadrerCarte() { vueCarte = null; appliquerVue(); }

function brancherZoomCarte() {
  const svg = document.getElementById('carteSvg');
  if (!svg || svg.dataset.zoomBranche) return;
  svg.dataset.zoomBranche = '1';

  // (ADRIA, modification locale) le zoom suit la quantité de défilement (un cran de 100 px ≈ ×1,18), une fois par image :
  // une souris à défilement fluide envoie un cran en une rafale d'événements, qui zoomaient chacun de 18 %
  let zoomFacteur = 1, zoomC = null, zoomMinuterie = 0;
  svg.addEventListener('wheel', (ev) => {
    ev.preventDefault();
    const d = Math.max(-300, Math.min(300, ev.deltaY * (ev.deltaMode === 1 ? 40 : (ev.deltaMode === 2 ? 800 : 1))));
    zoomFacteur *= Math.exp(-d * 0.001655); zoomC = pointSvg(svg, ev.clientX, ev.clientY);
    if (!zoomMinuterie) zoomMinuterie = setTimeout(() => { zoomMinuterie = 0; const f = zoomFacteur; zoomFacteur = 1; zoomer(f, zoomC); }, 16);
  }, { passive: false });

  // Déplacement à la souris. Un seuil distingue le glissement du clic : sans
  // lui, tout déplacement sur un nœud ouvrirait le plan du site en relâchant.
  let depart = null, vueDepart = null, aGlisse = false;
  svg.addEventListener('pointerdown', (ev) => {
    if (ev.button !== 0) return;
    depart = { x: ev.clientX, y: ev.clientY };
    vueDepart = { ...vueCourante() };
    aGlisse = false;
  });
  svg.addEventListener('pointermove', (ev) => {
    if (!depart || !vueDepart) return;
    const dx = ev.clientX - depart.x, dy = ev.clientY - depart.y;
    if (!aGlisse && Math.hypot(dx, dy) < 4) return;
    if (!aGlisse) { aGlisse = true; svg.setPointerCapture(ev.pointerId); svg.dataset.glisse = '1'; }
    const r = svg.getBoundingClientRect();
    // on raisonne en unités du dessin, pour que le déplacement suive le curseur
    const ux = vueDepart.l / r.width, uy = vueDepart.h / r.height;
    vueCarte = { x: vueDepart.x - dx * ux, y: vueDepart.y - dy * uy, l: vueDepart.l, h: vueDepart.h };
    appliquerVue();
  });
  const relacher = (ev) => {
    if (aGlisse) { try { svg.releasePointerCapture(ev.pointerId); } catch {} }
    // un clic qui a glissé ne doit pas être pris pour une sélection de site
    if (aGlisse) setTimeout(() => { svg.dataset.glisse = '0'; }, 0);
    depart = null; vueDepart = null;
  };
  svg.addEventListener('pointerup', relacher);
  svg.addEventListener('pointercancel', relacher);
  svg.addEventListener('dblclick', (ev) => { ev.preventDefault(); zoomer(1.6, pointSvg(svg, ev.clientX, ev.clientY)); });

  const bPlus = document.getElementById('carteZoomPlus');
  const bMoins = document.getElementById('carteZoomMoins');
  const bRaz = document.getElementById('carteZoomRaz');
  if (bPlus) bPlus.onclick = () => zoomer(1.35, null);
  if (bMoins) bMoins.onclick = () => zoomer(1 / 1.35, null);
  if (bRaz) bRaz.onclick = recadrerCarte;

  // au clavier : + et - pour l'échelle, les flèches pour se déplacer
  svg.setAttribute('tabindex', '0');
  svg.addEventListener('keydown', (ev) => {
    const v = vueCourante(); if (!v) return;
    const pas = v.l / 12;
    if (ev.key === '+' || ev.key === '=') { ev.preventDefault(); zoomer(1.35, null); }
    else if (ev.key === '-') { ev.preventDefault(); zoomer(1 / 1.35, null); }
    else if (ev.key === '0') { ev.preventDefault(); recadrerCarte(); }
    else if (ev.key.startsWith('Arrow')) {
      ev.preventDefault();
      const d = { ArrowLeft: [-pas, 0], ArrowRight: [pas, 0], ArrowUp: [0, -pas], ArrowDown: [0, pas] }[ev.key];
      if (d) { vueCarte = { x: v.x + d[0], y: v.y + d[1], l: v.l, h: v.h }; appliquerVue(); }
    }
  });
}

function dessinerCarte(etat) {
  const svg = document.getElementById('carteSvg');
  if (!svg) return;
  // Plus haut qu'avant : les libellés radiaux des sites rayonnent loin, et les
  // arcs de pôle se posent au-delà. Trop juste, le bas de la carte se coupait.
  const L = 1700, H = 1250, cx = L / 2, cy = H / 2;
  vueBase = { x: 0, y: 0, l: L, h: H };
  svg.textContent = '';

  const sites = (etat.inventaire?.sites) || [];

  /* Regroupement par pôle : chaque pôle occupe un secteur angulaire
     proportionnel à son nombre de sites, dans l'ordre convenu. On lit ainsi
     d'un coup d'œil quel pôle est touché, au lieu d'une ronde indifférenciée. */
  const parPole = new Map();
  for (const s of sites) {
    const p = s.pole || 'Autres';
    if (!parPole.has(p)) parPole.set(p, []);
    parPole.get(p).push(s);
  }
  const polesTries = [...parPole.keys()].sort((a, b) => {
    const ia = ORDRE_POLES.indexOf(a), ib = ORDRE_POLES.indexOf(b);
    return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib) || a.localeCompare(b, 'fr');
  });
  // à l'intérieur d'un pôle : les sites spéciaux d'abord, puis par code
  const numCode = (s) => { const n = parseInt(s.code, 10); return isNaN(n) ? 9999 : n; };
  for (const p of polesTries) {
    parPole.get(p).sort((a, b) => (a.type === 'site') - (b.type === 'site') || numCode(a) - numCode(b));
  }
  const ordonnes = polesTries.flatMap(p => parPole.get(p));

  const coucheSecteurs = elSvg('g', { class: 'c-secteurs' });
  const coucheLiens = elSvg('g', { class: 'c-liens' });
  const coucheNoeuds = elSvg('g', { class: 'c-noeuds' });
  svg.append(coucheSecteurs, coucheLiens, coucheNoeuds);

  // angle alloué à chaque site, puis bornes de chaque secteur de pôle
  const total = Math.max(1, ordonnes.length);
  const pas = 2 * Math.PI / total;
  const depart = -Math.PI / 2;
  const bornes = [];
  let curseur = 0;
  for (const p of polesTries) {
    const n = parPole.get(p).length;
    bornes.push({ pole: p, debut: depart + curseur * pas, fin: depart + (curseur + n) * pas, n });
    curseur += n;
  }

  const placer = (liste, rayonBase, nodeR, doubler, indexDepart) => {
    liste.forEach((s, k) => {
      const i = indexDepart + k;
      const ang = depart + i * pas;
      const deg = ang * 180 / Math.PI;
      const rayon = doubler ? rayonBase + (k % 2 ? 48 : -48) : rayonBase;
      const x = cx + rayon * Math.cos(ang), y = cy + rayon * Math.sin(ang);

      const lien = elSvg('line', { x1: cx, y1: cy, x2: x, y2: y, class: 'c-lien' });
      coucheLiens.append(lien);

      const g = elSvg('g', { class: 'c-noeud', tabindex: 0, role: 'button' });
      g.style.cursor = 'pointer';
      const ouvrir = () => {
        // un glissement de la carte ne doit pas ouvrir le site sous le curseur
        if (svg.dataset.glisse === '1') return;
        if (window.ouvrirPlanSite) window.ouvrirPlanSite(s); else if (window.ouvrirSite) window.ouvrirSite(s);
      };
      g.addEventListener('click', ouvrir);
      g.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); ouvrir(); } });
      const scanne = (s.hotesReleves !== undefined && s.hotesReleves !== null);
      const ko = scanne && (s.injoignables > 0);
      const titre = elSvg('title', {});
      titre.textContent = `${s.nom} — ${s.cidr} (${NOM_TYPE_CARTE[s.type] || s.type})`
        + (s.pole ? ` · pôle ${s.pole}` : '')
        + (s.documente && s.documente.lien ? ` · liaison ${s.documente.lien}` : '')
        + (scanne ? ` — ${s.hotesReleves} hôte(s)` + (ko ? `, ${s.injoignables} injoignable(s)` : '') : ' — cliquer pour relever');
      // la teinte dit le pôle ; l'état reste porté par l'anneau et le compteur
      const c = elSvg('circle', { cx: x, cy: y, r: nodeR, fill: couleurPole(s.pole) });
      const ring = scanne ? elSvg('circle', { cx: x, cy: y, r: nodeR + 4, class: 'c-scanne' + (ko ? ' c-scanne-ko' : ''), fill: 'none' }) : null;
      let badge = null;
      if (scanne) {
        // le libellé part vers l'extérieur : on pose le compteur du côté opposé
        const decal = (Math.cos(ang) >= 0) ? -(nodeR + 2) : (nodeR + 2);
        badge = elSvg('text', { x: x + decal, y: y - nodeR - 1, class: 'c-badge' + (ko ? ' c-badge-ko' : ''), 'text-anchor': 'middle' });
        badge.textContent = ko ? s.injoignables : s.hotesReleves;
      }
      const code = elSvg('text', { x: x, y: y, class: 'c-code', 'text-anchor': 'middle', 'dominant-baseline': 'central' });
      code.textContent = s.code || '';

      // libellé radial, lisible des deux côtés
      const gauche = Math.cos(ang) < 0;
      const lx = cx + (rayon + nodeR + 7) * Math.cos(ang);
      const ly = cy + (rayon + nodeR + 7) * Math.sin(ang);
      const lab = elSvg('text', {
        x: lx, y: ly, class: 'c-label',
        'text-anchor': gauche ? 'end' : 'start', 'dominant-baseline': 'central',
        transform: gauche ? `rotate(${deg + 180} ${lx} ${ly})` : `rotate(${deg} ${lx} ${ly})`
      });
      // nom borné : certains libellés font plus de quarante caractères et
      // sortaient du cadre. Le nom complet reste dans l'infobulle.
      const nomCourt = (s.nom || '').length > 26 ? (s.nom.slice(0, 25).trimEnd() + '…') : (s.nom || '');
      lab.textContent = nomCourt;

      g.append(titre, c);
      if (ring) g.append(ring);
      g.append(code, lab);
      if (badge) g.append(badge);
      coucheNoeuds.append(g);
    });
  };

  /* Un arc et un libellé par pôle, posés au-delà des sites. C'est ce qui rend
     le regroupement lisible — et qui fait que la couleur n'est pas seule à
     porter l'information. */
  const rArc = 545;
  const pt = (r, a) => [cx + r * Math.cos(a), cy + r * Math.sin(a)];
  bornes.forEach((b, idx) => {
    if (b.n === 0) return;
    const marge = pas * 0.42;
    const a0 = b.debut - marge, a1 = b.fin - pas + marge;
    const grand = (a1 - a0) > Math.PI ? 1 : 0;
    const [x0, y0] = pt(rArc, a0), [x1, y1] = pt(rArc, a1);
    coucheSecteurs.append(elSvg('path', {
      d: `M ${x0.toFixed(1)} ${y0.toFixed(1)} A ${rArc} ${rArc} 0 ${grand} 1 ${x1.toFixed(1)} ${y1.toFixed(1)}`,
      class: 'c-arc', fill: 'none', stroke: couleurPole(b.pole)
    }));

    /* Le nom du pôle suit son arc. Dans la moitié basse, un texte posé sur un
       arc tracé dans le sens horaire s'affiche à l'envers : on y trace donc le
       chemin porteur à l'envers, et il se lit à l'endroit. */
    const am = (a0 + a1) / 2;
    const bas = Math.sin(am) > 0;
    const rT = bas ? rArc - 16 : rArc + 20;
    const id = 'c-arc-pole-' + idx;
    const [ax, ay] = pt(rT, bas ? a1 : a0);
    const [bx, by] = pt(rT, bas ? a0 : a1);
    coucheSecteurs.append(elSvg('path', {
      id: id, fill: 'none', stroke: 'none',
      d: `M ${ax.toFixed(1)} ${ay.toFixed(1)} A ${rT} ${rT} 0 ${grand} ${bas ? 0 : 1} ${bx.toFixed(1)} ${by.toFixed(1)}`
    }));
    const txt = elSvg('text', { class: 'c-pole', fill: couleurPole(b.pole) });
    const tp = elSvg('textPath', { startOffset: '50%', 'text-anchor': 'middle' });
    tp.setAttributeNS('http://www.w3.org/1999/xlink', 'xlink:href', '#' + id);
    tp.setAttribute('href', '#' + id);
    tp.textContent = b.pole + ' · ' + b.n;
    txt.append(tp);
    coucheSecteurs.append(txt);
  });

  // placement des sites, pôle par pôle, dans l'ordre des secteurs
  let depuis = 0;
  for (const p of polesTries) {
    const liste = parPole.get(p);
    placer(liste, 352, 15, ordonnes.length > 22, depuis);
    depuis += liste.length;
  }

  // cœur réseau
  const ce = etatDuCoeur(etat);
  const coeur = elSvg('g', { class: 'c-coeur', 'data-etat': ce });
  const bw = 230, bh = 92;
  const rect = elSvg('rect', { x: cx - bw / 2, y: cy - bh / 2, width: bw, height: bh, rx: 14, class: 'c-coeur-boite' });
  const t1 = elSvg('text', { x: cx, y: cy - 12, class: 'c-coeur-titre', 'text-anchor': 'middle' });
  t1.textContent = 'Cœur réseau';
  const nbDc = sites.filter(s => s.type === 'datacenter').length;
  const t2 = elSvg('text', { x: cx, y: cy + 14, class: 'c-coeur-sous', 'text-anchor': 'middle' });
  t2.textContent = (etat.inventaire?.domaine || '') + (nbDc ? ` · ${nbDc} datacenter${nbDc > 1 ? 's' : ''}` : '');
  coeur.append(rect, t1, t2);
  svg.append(coeur);

  // légende
  const leg = document.getElementById('carteLegende');
  if (leg) {
    leg.textContent = '';
    for (const b of bornes) {
      if (b.n === 0) continue;
      const sp = document.createElement('span'); sp.className = 'leg';
      const pu = document.createElement('i'); pu.style.background = couleurPole(b.pole);
      sp.append(pu, document.createTextNode(`${b.pole} (${b.n})`));
      leg.append(sp);
    }
    const etatTxt = { ok: 'opérationnel', alerte: 'vigilance', critique: 'incident', inconnu: 'inconnu' }[ce];
    const sp = document.createElement('span'); sp.className = 'leg leg-coeur';
    const pu = document.createElement('i'); pu.style.background = varCss('--etat-' + ce) || varCss('--etat-inconnu');
    sp.append(pu, document.createTextNode('Cœur : ' + etatTxt));
    leg.append(sp);
  }

  // on branche les commandes une seule fois, puis on réapplique la vue : le
  // redessin ne doit jamais faire perdre le zoom en cours
  brancherZoomCarte();
  appliquerVue();
}

window.dessinerCarte = dessinerCarte;
window.recadrerCarte = recadrerCarte;
