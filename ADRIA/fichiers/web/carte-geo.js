/* Phare — carte du réseau sur le Plan IGN (30/10/2026).

   Une vraie carte, qu'on fait glisser et qu'on zoome jusqu'à la rue, pour
   voir OÙ sont les sites : chacun à son adresse (ou au centre de sa commune
   tant qu'on ne l'a pas donnée), coloré par son état. Les sites proches se
   regroupent quand on dézoome ; un clic sur un groupe zoome dessus, un clic
   sur un site ouvre sa bulle (état, alertes, plan, adresse).

   Le fond vient de l'IGN (Plan IGN v2, Licence Ouverte), mais la page ne va
   jamais sur internet : elle demande /api/tuile/z/x/y au serveur de Phare,
   qui va chercher la tuile une fois et la garde (moteur/Tuiles.ps1).

   L'ancien schéma radial (carte.js) reste à un clic : « Schéma ».
   Script classique chargé en dernier : tout vit dans une fonction anonyme. */
(function () {
  'use strict';
  const $c = (s) => document.querySelector(s);
  const el = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
  const appel = (nom, ...a) => { try { const f = window[nom]; return typeof f === 'function' ? f(...a) : undefined; } catch (e) { return undefined; } };
  const carte = $c('#cgCarte');
  if (!carte) return;

  const TUILE = 256, ZMIN = 7, ZMAX = 18;
  const GLYPHE = { ok: '✓', alerte: '!', critique: '✕' };
  const RANG = { ok: 0, alerte: 1, critique: 2 };

  /* ----------------------------------------------- projection (Web Mercator) */
  const monde = (z) => TUILE * Math.pow(2, z);
  const lon2x = (lon, z) => (lon + 180) / 360 * monde(z);
  const lat2y = (lat, z) => { const r = lat * Math.PI / 180; return (1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2 * monde(z); };
  const x2lon = (x, z) => x / monde(z) * 360 - 180;
  const y2lat = (y, z) => { const n = Math.PI - 2 * Math.PI * y / monde(z); return 180 / Math.PI * Math.atan(0.5 * (Math.exp(n) - Math.exp(-n))); };

  // vue : niveau de zoom entier et centre en longitude/latitude
  let vue = { z: 9, lon: -3.6, lat: 48.25 };
  try { const v = JSON.parse(localStorage.getItem('phare.carte.vue') || 'null'); if (v && v.z >= ZMIN && v.z <= ZMAX) vue = v; } catch (e) { /* navigation privée */ }
  let vueChoisie = !!(function () { try { return localStorage.getItem('phare.carte.vue'); } catch (e) { return null; } })();
  const retenirVue = () => { try { localStorage.setItem('phare.carte.vue', JSON.stringify(vue)); } catch (e) { /* tant pis */ } };

  const coucheTuiles = $c('#cgTuiles'), coucheBalises = $c('#cgBalises'), bulle = $c('#cgBulle');
  const tuiles = new Map();   // « z/x/y » -> <img> ou <canvas>
  let echecs = 0, reussites = 0;

  /* FOND SOBRE (par défaut). Le Plan IGN porte un estompage du relief et des
     teintes de végétation qui, pour situer des sites, ne font que du bruit
     (« je m'en fous de savoir le relief »). Chaque tuile est donc redessinée :
     tout ce qui est pâle et peu saturé — fond, relief, bois, bâti — devient un
     seul aplat de terre, l'eau un seul bleu ; routes, noms, limites et côte
     restent tels quels. Un filtre de couleur global ne convenait pas : il
     effaçait la mer avec le relief, et la côte disparaissait. Mesuré : 2 à 7 ms
     par tuile. De près (z ≥ 13), les petites rues sont blanches sur fond beige :
     on garde le blanc et la terre fonce d'un cran pour qu'elles se voient. */
  const MER = [205, 225, 238], GRIS_TEXTE = [118, 118, 118];
  function recolorer(im, z) {
    const pres = z >= 13, TERRE = pres ? [236, 234, 229] : [244, 243, 239], BLANC = pres ? 0.955 : 0.985;
    // routes en gris (les grands axes un ton plus soutenu) : ce sont les sites
    // qui doivent ressortir, pas le réseau routier en orange
    const ROUTE_MAJ = pres ? [214, 209, 201] : [212, 207, 199], ROUTE_MIN = pres ? [250, 249, 247] : [228, 224, 217];
    const c = document.createElement('canvas'); c.width = c.height = TUILE;
    const x = c.getContext('2d', { willReadFrequently: true });
    x.drawImage(im, 0, 0);
    let d;
    try { d = x.getImageData(0, 0, TUILE, TUILE); } catch (e) { return null; }
    const p = d.data;
    const poser = (i, v) => { p[i] = v[0]; p[i + 1] = v[1]; p[i + 2] = v[2]; };
    for (let i = 0; i < p.length; i += 4) {
      const r = p[i], g = p[i + 1], b = p[i + 2];
      const mx = r > g ? (r > b ? r : b) : (g > b ? g : b), mn = r < g ? (r < b ? r : b) : (g < b ? g : b);
      const l = (mx + mn) / 510;
      if (l > BLANC) continue;                                                    // blanc : rues, halos des noms
      const s = mx === mn ? 0 : (mx - mn) / (l > 0.5 ? 510 - mx - mn : mx + mn);
      if (b - r > 20 && b + 6 >= g && s > 0.3 && l > 0.6) { poser(i, MER); continue; }                     // eau
      if ((s < 0.4 && l > 0.68) || (s < 0.12 && l > 0.58)) { poser(i, TERRE); continue; }                   // terre, relief, bois, bâti
      if (s <= 0.3) continue;                                                     // gris foncé : noms des villes
      let h = 0; const dm = mx - mn;
      if (mx === r) h = 60 * (((g - b) / dm) % 6); else if (mx === g) h = 60 * ((b - r) / dm + 2); else h = 60 * ((r - g) / dm + 4);
      if (h < 0) h += 360;
      if (h >= 15 && h <= 65 && l > 0.38) { poser(i, l < 0.6 ? ROUTE_MAJ : ROUTE_MIN); continue; }          // routes orange et jaunes
      if ((h >= 80 && h <= 170) || (h >= 250 && h <= 330)) { poser(i, TERRE); continue; }                   // limites de parcs (vert, violet)
      if (h >= 180 && h <= 235) { poser(i, l > 0.6 ? MER : TERRE); continue; }                               // pointillés bleus, rivières
      if (l < 0.6) poser(i, GRIS_TEXTE);                                          // noms en brun-rouge : en gris
    }
    x.putImageData(d, 0, 0);
    return c;
  }
  // le fond : « sobre » (Plan IGN redessiné), « detaille » (le Plan IGN tel
  // quel) ou « satellite » (photos aériennes de l'IGN, sa demande du 03/11)
  let fond = 'sobre';
  try { const f = localStorage.getItem('phare.carte.fond'); if (f === 'detaille' || f === 'satellite') fond = f; } catch (e) { /* navigation privée */ }
  const btFond = $c('#cgFond');
  function majBoutonFond() {
    // (les photos ne passent pas en négatif avec le thème sombre : carte-geo.css)
    if (carte) carte.dataset.fond = fond;
    const src = $c('#cgCarte .cg-source');
    if (src) src.textContent = '© IGN — ' + (fond === 'satellite' ? 'photographies aériennes (BD ORTHO)' : 'Plan IGN v2') + ' · Licence Ouverte';
    if (!btFond) return;
    for (const b of btFond.querySelectorAll('button[data-fond]')) b.setAttribute('aria-pressed', String(b.dataset.fond === fond));
  }
  if (btFond) btFond.onclick = (e) => {
    const b = e.target.closest('button[data-fond]');
    if (!b || b.dataset.fond === fond) return;
    fond = b.dataset.fond;
    try { localStorage.setItem('phare.carte.fond', fond); } catch (e2) { /* tant pis */ }
    for (const t of tuiles.values()) t.remove();
    tuiles.clear(); majBoutonFond(); tracerFond();
  };
  majBoutonFond();

  /* ------------------------------------------------------------ fond ---- */
  /* Les tuiles se placent par rapport à une ORIGINE proche de la vue, et non
     en pixels du monde : à z18, la Bretagne est à 33 millions de pixels du
     méridien de Greenwich, là où le navigateur ne pose plus rien au pixel
     près — de fines coutures dès z16, puis des bandes de fond de 40 pixels
     entre les tuiles à z18 (30/10). L'origine suit la vue de loin en loin. */
  let origine = null;   // tuile de référence : { z, x, y }
  const placer = (t, x, y) => { t.style.left = ((x - origine.x) * TUILE) + 'px'; t.style.top = ((y - origine.y) * TUILE) + 'px'; };
  function tracerFond() {
    const W = carte.clientWidth, H = carte.clientHeight;
    if (!W || !H) return;
    const cx = lon2x(vue.lon, vue.z), cy = lat2y(vue.lat, vue.z);
    const g = cx - W / 2, h = cy - H / 2;
    const tx = Math.floor(cx / TUILE), ty = Math.floor(cy / TUILE);
    if (!origine || origine.z !== vue.z || Math.abs(tx - origine.x) > 200 || Math.abs(ty - origine.y) > 200) {
      origine = { z: vue.z, x: tx, y: ty };
      for (const [cle, t] of tuiles) { const p = cle.split('/'); placer(t, +p[1], +p[2]); }
    }
    coucheTuiles.style.transform = 'translate(' + Math.round(origine.x * TUILE - g) + 'px,' + Math.round(origine.y * TUILE - h) + 'px)';
    const n = Math.pow(2, vue.z);
    const x0 = Math.floor(g / TUILE), x1 = Math.floor((g + W) / TUILE), y0 = Math.max(0, Math.floor(h / TUILE)), y1 = Math.min(n - 1, Math.floor((h + H) / TUILE));
    const voulues = new Set();
    for (let x = x0; x <= x1; x++) {
      for (let y = y0; y <= y1; y++) {
        const xm = ((x % n) + n) % n;
        const cle = vue.z + '/' + x + '/' + y;
        voulues.add(cle);
        if (tuiles.has(cle)) continue;
        const im = new Image(TUILE, TUILE);
        im.alt = ''; im.draggable = false; im.decoding = 'async';
        placer(im, x, y);
        const zt = vue.z;
        im.onload = () => {
          reussites++;
          let t = im;
          if (fond === 'sobre' && tuiles.get(cle) === im) {
            const c = recolorer(im, zt);
            if (c) { c.style.left = im.style.left; c.style.top = im.style.top; im.replaceWith(c); tuiles.set(cle, c); t = c; }
          }
          // un cran plus tard : la tuile apparaît en fondu au lieu de surgir
          // (setTimeout et non requestAnimationFrame, muet sous l'horloge virtuelle des captures)
          setTimeout(() => t.classList.add('pret'), 16);
          majHors();
        };
        im.onerror = () => { echecs++; im.classList.add('ko'); majHors(); };
        im.src = (fond === 'satellite' ? '/api/tuile/ortho/' : '/api/tuile/') + vue.z + '/' + xm + '/' + y;
        tuiles.set(cle, im);
        coucheTuiles.append(im);
      }
    }
    // les tuiles hors champ ou d'un autre niveau s'en vont
    for (const [cle, im] of tuiles) if (!voulues.has(cle)) { im.remove(); tuiles.delete(cle); }
  }
  function majHors() {
    // beaucoup d'échecs et aucune réussite : le serveur n'atteint pas l'IGN
    $c('#cgHors').hidden = !(echecs >= 6 && reussites === 0);
  }

  /* --------------------------------------------------------- balises ---- */
  let lieux = [];          // [{ site, etat, alertes, lieu }]
  let groupesAffiches = [];
  // (lot 241) le mode « Placer » : actif, l'épingle qu'on tire, la place proposée en attente d'enregistrement
  let enPlacement = false, tire = null, enAttente = null;
  let vises = new Set();   // sous-réseaux des sites que le mode télé montre
  // règle à mesurer le texte des étiquettes, dans leur police
  const regle = document.createElement('canvas').getContext('2d');
  // ce qui ne va pas, en quelques mots : la raison de la seule alerte, sinon leur nombre
  // (lot 107) sa première proposition, comme sur la carte de l'accueil : « Ne répond plus, alors que 1 s… » → « Ne répond plus »
  const raisonCourte = (al) => {
    if (!al || !al.length) return '';
    if (al.length > 1) return al.length + ' alertes';
    let s = String(al[0].raison || '').replace(/\s*\(.*$/, '').replace(/\s+depuis (le |l’|l')?\d.*$/i, '').split(/,\s|\s:\s|\s[—–]\s|\.\s/)[0].trim();
    if (s.length > 48) s = s.slice(0, 48).replace(/\s+\S*$/, '') + '…';
    return s;
  };
  // (lot 209, « les gros pavés masquent le bouton Plan du bâtiment ») une alerte de la bulle : son problème, pas sa consigne
  // — ce qui précède « → », sans la liste des CVE entre parenthèses ; deux lignes au plus (CSS), le texte entier au survol
  function ligneAlerte(a) {
    const brut = String(a.raison || '');
    let s = brut.split(/\s+→\s*|\n/)[0].replace(/\s*\((?:CVE|KB)[^)]*\)/g, '').trim();
    if (s.length > 140) s = s.slice(0, 140).replace(/\s+\S*$/, '') + '…';
    const p = el('p', 'cg-b-alerte', (a.gravite === 'critique' ? '✕ ' : '! ') + s);
    if (s !== brut.trim()) p.title = brut;
    return p;
  }
  // l'adresse que partagent tous les sites d'un groupe (« 31 Rue de la Providence »), s'il y en a une
  const rue = (a) => String(a || '').replace(/,?\s*\d{5}\b.*$/, '').trim();
  function memeAdresse(ms) {
    if (!ms.every(p => p.e.lieu.exact && p.e.lieu.adresse)) return '';
    const r = rue(ms[0].e.lieu.adresse);
    return r && ms.every(p => rue(p.e.lieu.adresse) === r) ? r : '';
  }
  function tracerBalises() {
    const W = carte.clientWidth, H = carte.clientHeight;
    if (!W || !H) return;
    if (tire && tire.bouge) return;   // (lot 241) une épingle qu'on tire n'est pas redessinée sous la main
    const cx = lon2x(vue.lon, vue.z), cy = lat2y(vue.lat, vue.z);
    const g = cx - W / 2, h = cy - H / 2;
    /* Regroupement des sites à moins de 36 pixels l'un de l'autre — mais un
       site EN DIFFICULTÉ ne se fond jamais dans un groupe de sites en ordre :
       il garde son épingle et son nom, avec ce qui ne va pas (« DIAZ ·
       Déconnecté du contrôleur UniFi »), comme sur la carte de l'accueil.
       « Quimper · 21 sites » en rouge ne disait pas lequel (30/10). Des sites
       en difficulté voisins partagent une épingle, que son étiquette détaille
       ligne à ligne ; un groupe en ordre qui serait caché sous elle s'y
       rattache (« + 15 sites en ordre »). */
    // en mode télé, épingles et noms sont agrandis (tele.css) : les places aussi
    const k = carte.closest('.tele') ? 1.35 : 1, seuil = 36 * k;
    // (lot 241) une place proposée, pas encore enregistrée : l'épingle y reste
    const lieuDe = (e) => (enAttente && enAttente.cidrs.includes(e.site.cidr)) ? Object.assign({}, e.lieu, { lon: enAttente.lon, lat: enAttente.lat }) : e.lieu;
    const pts = lieux.filter(e => e.lieu).map(e => { const l = lieuDe(e); return { e, x: lon2x(l.lon, vue.z) - g, y: lat2y(l.lat, vue.z) - h }; })
      .sort((a, b) => RANG[b.e.etat] - RANG[a.e.etat]);
    const groupes = [];
    for (const p of pts) {
      if (p.x < -40 || p.y < -40 || p.x > W + 40 || p.y > H + 40) continue;
      const peine = p.e.etat !== 'ok';
      const proche = groupes.find(gr => gr.peine === peine && Math.hypot(gr.x - p.x, gr.y - p.y) < seuil);
      if (proche) { proche.membres.push(p); if (RANG[p.e.etat] > RANG[proche.etat]) proche.etat = p.e.etat; }
      else groupes.push({ x: p.x, y: p.y, etat: p.e.etat, peine, membres: [p], voisins: [] });
    }
    for (let i = groupes.length - 1; i >= 0; i--) {
      const gr = groupes[i]; if (gr.peine) continue;
      const hote = groupes.find(x => x.peine && Math.hypot(x.x - gr.x, x.y - gr.y) < seuil);
      if (hote) { hote.voisins.push(...gr.membres); groupes.splice(i, 1); }
    }
    groupesAffiches = groupes;
    coucheBalises.textContent = '';
    /* Des ÉPINGLES, et non plus des points : grandes, cerclées de blanc et
       ombrées, elles se détachent du fond ; la pointe est sur le lieu exact.
       Le nom (ou « commune · N sites ») s'écrit à côté, pourvu qu'il ne
       chevauche ni une épingle ni un autre nom : les sites en difficulté et
       les groupes les plus gros passent en premier. */
    const occupe = groupes.map(gr => ({ x: gr.x - 17 * k, y: gr.y - 40 * k, w: 34 * k, h: 42 * k, vert: !gr.peine }));
    // `garde` : les occupants qui comptent (tous, par défaut)
    const libre = (r, garde) => r.x >= 2 && r.x + r.w <= W - 2 && r.y >= 2 && r.y + r.h <= H - 2 &&
      !occupe.some(q => (!garde || garde(q)) && r.x < q.x + q.w && r.x + r.w > q.x && r.y < q.y + q.h && r.y + r.h > q.y);
    const balises = new Map();
    for (const gr of groupes.slice().sort((a, b) => RANG[a.etat] - RANG[b.etat])) {
      const n = gr.membres.length;
      const b = el('button', 'cg-balise');
      const ic = el('span', null, n > 1 ? String(n) : (gr.etat === 'ok' ? '' : GLYPHE[gr.etat]));
      b.append(ic);
      b.type = 'button'; b.dataset.etat = gr.etat; if (n > 1) b.dataset.groupe = '1';
      b.style.left = gr.x + 'px'; b.style.top = gr.y + 'px';
      const noms = gr.membres.map(p => p.e.site.nom), nv = gr.voisins.length;
      b.setAttribute('aria-label', (n > 1 ? n + ' sites : ' : '') + noms.join(', ') + (gr.etat === 'ok' ? ', en ordre' : (gr.etat === 'critique' ? ', critique' : ', à surveiller'))
        + (nv ? ' ; et ' + nv + ' site' + (nv > 1 ? 's' : '') + ' en ordre à côté' : ''));
      b.title = noms.slice(0, 6).join('\n') + (n > 6 ? '\n…' : '') + (nv ? '\n+ ' + nv + ' en ordre' : '');
      b.onclick = (ev) => { ev.stopPropagation(); if (enPlacement) return; cliquerGroupe(gr, b); };
      b._gr = gr;   // (lot 241) son groupe, pour la tirer (la position écrite dans le style est arrondie)
      // le site que le mode télé montre : son épingle s'entoure d'une onde
      if (vises.size && gr.membres.concat(gr.voisins).some(p => vises.has(p.e.site.cidr))) { b.classList.add('cg-vise'); b.append(el('i', 'cg-onde')); }
      coucheBalises.append(b);
      balises.set(gr, b);
    }
    // Largeur d'une étiquette : son texte MESURÉ dans sa police. L'estimation
    // au nombre de lettres coupait les noms courts en capitales (« RHJ » → « R… »).
    const police = getComputedStyle(coucheBalises).fontFamily || 'sans-serif';
    // (au mur, les noms en 19 px pour se lire de loin — tele.css, 03/11)
    const corps = k > 1 ? 19 : 12, marges = k > 1 ? 31 : 22, interligne = k > 1 ? 34 : 22;
    const mesurer = (txt, graisse) => { regle.font = graisse + ' ' + corps + 'px ' + police; return regle.measureText(txt).width; };
    const wMax = Math.round((k > 1 ? 330 : 300) * k);
    const ordre = groupes.slice().sort((a, b) => RANG[b.etat] - RANG[a.etat] || b.membres.length - a.membres.length);
    for (const gr of ordre) {
      const n = gr.membres.length, premier = gr.membres[0].e;
      const t = el('button', 'cg-nom'); t.type = 'button'; t.tabIndex = -1; t.dataset.etat = gr.etat;
      let large;
      // (ADRIA, modification locale) les réseaux d'un même bâtiment déclaré ne font qu'UNE ligne : le nom du bâtiment et ses alertes
      const batG = (() => { const bs = new Set(gr.membres.concat(gr.voisins || []).map(p => String(((p.e || p).site && (p.e || p).site.batiment) || '').trim())); return bs.size === 1 ? [...bs][0] : ''; })();
      if (gr.peine && batG) {
        t.classList.add('cg-nom-panne');
        const tot = gr.membres.reduce((s, p) => s + ((p.e.alertes || []).length), 0);
        const avec = gr.membres.filter(p => (p.e.alertes || []).length).sort((a, b) => RANG[b.e.etat] - RANG[a.e.etat]);
        const quoi = tot > 1 ? tot + ' alertes' : (avec.length ? raisonCourte(avec[0].e.alertes) : '');
        const l = el('span', 'cg-nl'); l.append(el('strong', null, batG)); if (quoi) l.append(' · ' + quoi);
        l._site = (avec[0] || gr.membres[0]).e;
        t.append(l); large = mesurer(batG, '700') + (quoi ? mesurer(' · ' + quoi, '500') : 0);
      } else if (gr.peine) {
        // « Nom · ce qui ne va pas », une ligne par site (trois au plus, puis le compte)
        t.classList.add('cg-nom-panne');
        const ms = gr.membres.slice().sort((a, b) => RANG[b.e.etat] - RANG[a.e.etat]);
        const montres = ms.length > 4 ? ms.slice(0, 3) : ms;
        large = 0;
        const plusieurs = n > 1 || gr.voisins.length > 0;
        for (const p of montres) {
          const quoi = raisonCourte(p.e.alertes), l = el('span', 'cg-nl');
          let lg = mesurer(p.e.site.nom, '700') + (quoi ? mesurer(' · ' + quoi, '500') : 0);
          if (plusieurs) { const gl = el('span', 'cg-nl-g', GLYPHE[p.e.etat] + ' '); gl.dataset.etat = p.e.etat; l.append(gl); lg += mesurer(GLYPHE[p.e.etat] + ' ', '700'); }
          l.append(el('strong', null, p.e.site.nom));
          if (quoi) l.append(' · ' + quoi);
          l._site = p.e;   // un clic sur la ligne ouvre la bulle de CE site
          t.append(l);
          large = Math.max(large, lg);
        }
        const restes = [];
        if (ms.length > montres.length) restes.push('+ ' + (ms.length - montres.length) + ' autres sites en difficulté');
        if (gr.voisins.length) restes.push('+ ' + gr.voisins.length + ' site' + (gr.voisins.length > 1 ? 's' : '') + ' en ordre');
        for (const r of restes) { t.append(el('span', 'cg-nl cg-nl-reste', r)); large = Math.max(large, mesurer(r, '500')); }
      } else {
        // un groupe : l'adresse si tous sont à la même porte, sinon la commune
        const adr = n > 1 ? memeAdresse(gr.membres) : '';
        const txt = batG ? batG : (n > 1 ? (adr ? n + ' sites · ' + adr : (premier.lieu.commune || 'Ici') + ' · ' + n + ' sites') : premier.site.nom);   // (ADRIA) le bâtiment
        t.textContent = txt;
        large = mesurer(txt, '600');
      }
      const w = Math.min(wMax, Math.ceil(large) + marges);
      const hh = (gr.peine ? t.childNodes.length : 1) * interligne + 2;
      const base = [{ x: gr.x + 17 * k, y: gr.y - 33 * k }, { x: gr.x - 17 * k - w, y: gr.y - 33 * k }, { x: gr.x - w / 2, y: gr.y + 4 * k }, { x: gr.x - w / 2, y: gr.y - 42 * k - hh }];
      let essais = base;
      if (gr.peine) {
        /* Un site en difficulté est TOUJOURS nommé, et au plus près de son
           épingle : de part et d'autre, en glissant l'étiquette d'un demi-cran
           à la fois (tant qu'elle reste à hauteur de l'épingle), puis dessous,
           dessus, et seulement ensuite plus loin. Sans place libre, elle peut
           couvrir une épingle verte ; en dernier recours, elle se pose à côté
           de la sienne, quitte à chevaucher. */
        const pas = 12 * k, J = Math.ceil((hh + 48 * k) / pas), ys = [];
        for (let j = -J; j <= J; j++) ys.push(j * pas);
        ys.sort((a, b) => Math.abs(a) - Math.abs(b));
        const aHauteur = (dy) => dy < 33 * k && dy > -hh - 7 * k;
        const cotes = (liste) => liste.flatMap(dy => [{ x: base[0].x, y: base[0].y + dy }, { x: base[1].x, y: base[1].y + dy }]);
        essais = cotes(ys.filter(aHauteur)).concat(base.slice(2), cotes(ys.filter(dy => !aHauteur(dy))));
      }
      let pos = essais.find(r => libre({ x: r.x, y: r.y, w, h: hh }));
      if (!pos && gr.peine) pos = essais.find(r => libre({ x: r.x, y: r.y, w, h: hh }, q => !q.vert));
      if (!pos && gr.peine) pos = { x: Math.max(2, Math.min(W - w - 2, base[0].x)), y: Math.max(2, Math.min(H - hh - 2, base[0].y)) };
      if (!pos) continue;
      occupe.push({ x: pos.x, y: pos.y, w, h: hh });
      t.style.left = pos.x + 'px'; t.style.top = pos.y + 'px'; t.style.width = w + 'px';
      // posée loin de son épingle (faute de place à côté) : un trait l'y relie
      if (gr.peine) {
        const tx = gr.x, ty = gr.y - 22 * k;
        const px = Math.max(pos.x, Math.min(pos.x + w, tx)), py = Math.max(pos.y, Math.min(pos.y + hh, ty));
        const L = Math.hypot(px - tx, py - ty);
        if (L > 16 * k) {
          const tr = el('span', 'cg-trait'); tr.dataset.etat = gr.etat;
          tr.style.left = tx + 'px'; tr.style.top = ty + 'px'; tr.style.width = L + 'px';
          tr.style.transform = 'rotate(' + Math.atan2(py - ty, px - tx) + 'rad)';
          coucheBalises.prepend(tr);   // sous les épingles et les noms
        }
      }
      const b = balises.get(gr);
      t.onclick = (ev) => {
        ev.stopPropagation();
        const l = ev.target.closest && ev.target.closest('.cg-nl');
        if (l && l._site) { if (!(window.PhareCarteGeo && window.PhareCarteGeo.surClic && window.PhareCarteGeo.surClic([l._site]))) ouvrirBulle([l._site], b); }
        else cliquerGroupe(gr, b);
      };
      coucheBalises.append(t);
    }
  }
  function cliquerGroupe(gr, b) {
    // les sites du groupe, et ceux en ordre rattachés à son épingle
    const ms = gr.membres.concat(gr.voisins || []);
    // le mode télé prend la main : un site cliqué y ouvre son plan, pas la bulle
    if (window.PhareCarteGeo && window.PhareCarteGeo.surClic && window.PhareCarteGeo.surClic(gr.membres.map(p => p.e))) return;
    // un groupe dont les sites ne sont pas au même endroit : on zoome dessus
    const memeLieu = ms.every(p => Math.abs(p.e.lieu.lon - ms[0].e.lieu.lon) < 1e-6 && Math.abs(p.e.lieu.lat - ms[0].e.lieu.lat) < 1e-6);
    if (ms.length > 1 && !memeLieu && vue.z < ZMAX) { cadrer(ms.map(p => p.e.lieu), 2); return; }
    ouvrirBulle(ms.map(p => p.e), b);
  }

  /* ------------------------------------------------------------ bulle ---- */
  function ouvrirBulle(sites, balise) {
    bulle.textContent = '';
    // les réseaux de la DG (même adresse, un routeur, des VLAN) : un bâtiment —
    // un plan pour tout le bâtiment, l'adresse une fois, et un onglet par réseau.
    // Deux sites voisins (Lycée-KBZ et Golf-KBZ) gardent chacun leur plan.
    if (window.PhareSite && window.PhareSite.unBatiment(sites.map(s => s.site))) { ouvrirBulleBatiment(sites, balise); return; }
    const tete = el('div', 'cg-b-tete');
    tete.append(el('strong', null, sites.length === 1 ? sites[0].site.nom : sites.length + ' sites au même endroit'));
    const f = el('button', 'bouton-ic', '✕'); f.type = 'button'; f.setAttribute('aria-label', 'Fermer'); f.onclick = fermerBulle;
    tete.append(f);
    bulle.append(tete);
    const ul = el('ul');
    for (const s of sites.slice().sort((a, b) => RANG[b.etat] - RANG[a.etat])) {
      const li = el('li', 'cg-b-site');
      const l1 = el('p', 'cg-b-l1');
      l1.append(el('span', 'cg-g', GLYPHE[s.etat] || '✓'));
      l1.firstChild.dataset.etat = s.etat;
      if (sites.length > 1) l1.append(el('strong', null, s.site.nom));
      l1.append(el('span', 'cg-b-etat', s.alertes.length ? s.alertes.length + ' alerte' + (s.alertes.length > 1 ? 's' : '') : 'en ordre'));
      li.append(l1);
      for (const a of s.alertes.slice(0, 2)) li.append(ligneAlerte(a));
      if (s.alertes.length > 2) li.append(el('p', 'cg-b-plus', '+ ' + (s.alertes.length - 2) + ' autre' + (s.alertes.length > 3 ? 's' : '') + ' dans le plan'));
      const ou = s.lieu;
      li.append(el('p', 'cg-b-ou', ou && ou.exact ? '⌖ ' + (ou.adresse || 'adresse enregistrée') : (ou ? 'Au centre de ' + ou.commune + (ou.devine ? ', d’après son nom' : '') + ' — adresse à donner' : 'Pas encore placé')));
      const act = el('p', 'cg-b-actions');
      const bp = el('button', 'btn-secondaire', 'Plan du site'); bp.type = 'button';
      bp.onclick = () => { fermerBulle(); appel('ouvrirPlanSite', s.site); };
      const ba = el('button', 'btn-secondaire', ou && ou.exact ? 'Modifier l’adresse' : 'Donner l’adresse'); ba.type = 'button';
      ba.onclick = () => { fermerBulle(); if (window.PhareAccueil) window.PhareAccueil.situer(s.site); };
      act.append(bp, ba);
      li.append(act);
      ul.append(li);
    }
    bulle.append(ul);
    montrerBulle(balise);
  }
  function ouvrirBulleBatiment(sites, balise) {
    const tries = sites.slice().sort((a, b) => RANG[b.etat] - RANG[a.etat] || String(a.site.cidr).localeCompare(String(b.site.cidr), 'fr', { numeric: true }));
    const nom = window.PhareSite ? window.PhareSite.nomBatiment(sites.map(s => s.site)) : sites[0].site.nom;
    const tete = el('div', 'cg-b-tete');
    tete.append(el('strong', null, nom + ' · ' + sites.length + ' réseaux'));
    const f = el('button', 'bouton-ic', '✕'); f.type = 'button'; f.setAttribute('aria-label', 'Fermer'); f.onclick = fermerBulle;
    tete.append(f);
    bulle.append(tete);
    bulle.append(el('p', 'cg-b-ou cg-b-bat', '⌖ ' + (sites[0].lieu.adresse || 'adresse enregistrée') + ' — un bâtiment, ' + sites.length + ' réseaux'));
    const ul = el('ul', 'cg-b-reseaux');
    for (const s of tries) {
      const li = el('li');
      const b = el('button', 'cg-b-r'); b.type = 'button'; b.title = 'Ouvrir le plan de ce réseau';
      const g = el('span', 'cg-g', GLYPHE[s.etat] || '✓'); g.dataset.etat = s.etat;
      b.append(g, el('strong', null, s.site.nom), el('span', 'cg-b-cidr', s.site.cidr),
        el('span', 'cg-b-etat', s.alertes.length ? s.alertes.length + ' alerte' + (s.alertes.length > 1 ? 's' : '') : 'en ordre'));
      b.onclick = () => { fermerBulle(); appel('ouvrirPlanSite', s.site, { reseau: s.site.cidr }); };
      li.append(b);
      for (const a of s.alertes.slice(0, 2)) li.append(ligneAlerte(a));
      if (s.alertes.length > 2) li.append(el('p', 'cg-b-plus', '+ ' + (s.alertes.length - 2) + ' autre' + (s.alertes.length > 3 ? 's' : '') + ' dans le plan'));
      ul.append(li);
    }
    bulle.append(ul);
    const act = el('p', 'cg-b-actions');
    const bp = el('button', 'btn-secondaire', 'Plan du bâtiment'); bp.type = 'button';
    bp.onclick = () => { fermerBulle(); appel('ouvrirPlanSite', tries[0].site); };
    const ba = el('button', 'btn-secondaire', 'Modifier l’adresse'); ba.type = 'button';
    ba.title = 'Pour les ' + sites.length + ' réseaux du bâtiment';
    ba.onclick = () => { fermerBulle(); if (window.PhareAccueil) window.PhareAccueil.situer(tries[0].site, tries.slice(1).map(s => s.site)); };
    act.append(bp, ba);
    bulle.append(act);
    montrerBulle(balise);
  }
  function montrerBulle(balise) {
    bulle.hidden = false;
    // à côté de la balise, du côté où il reste de la place
    const W = carte.clientWidth, H = carte.clientHeight;
    const x = parseFloat(balise.style.left), y = parseFloat(balise.style.top);
    bulle.style.left = bulle.style.right = bulle.style.top = bulle.style.bottom = '';
    if (x > W * 0.55) bulle.style.right = Math.max(8, W - x + 16) + 'px'; else bulle.style.left = Math.max(8, x + 16) + 'px';
    if (y > H * 0.55) bulle.style.bottom = Math.max(8, H - y - 12) + 'px'; else bulle.style.top = Math.max(8, y - 16) + 'px';
    bulle._balise = balise;
    const premier = bulle.querySelector('.cg-b-actions button');
    if (premier) premier.focus({ preventScroll: true });
  }
  function fermerBulle() {
    if (bulle.hidden) return;
    bulle.hidden = true;
    if (bulle._balise && document.body.contains(bulle._balise)) bulle._balise.focus({ preventScroll: true });
  }
  bulle.addEventListener('pointerdown', (e) => e.stopPropagation());
  bulle.addEventListener('wheel', (e) => e.stopPropagation(), { passive: true });
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && !bulle.hidden) { e.stopPropagation(); fermerBulle(); } });

  /* ------------------------------------------------------ déplacements ---- */
  function tracer() { tracerFond(); tracerBalises(); }
  // retenir = false : un cadrage automatique (mode télé) ne remplace pas la vue
  // que l'on avait choisie dans l'onglet Carte
  function allerA(lon, lat, z, retenir = true) {
    vue = { z: Math.max(ZMIN, Math.min(ZMAX, Math.round(z))), lon, lat };
    if (retenir) { vueChoisie = true; retenirVue(); }
    fermerBulle(); tracer();
  }
  // zoom autour d'un point de la carte (le point sous la souris ne bouge pas)
  function zoomer(delta, px, py) {
    const z2 = Math.max(ZMIN, Math.min(ZMAX, vue.z + delta));
    if (z2 === vue.z) return;
    const W = carte.clientWidth, H = carte.clientHeight;
    if (px == null) { px = W / 2; py = H / 2; }
    const cx = lon2x(vue.lon, vue.z), cy = lat2y(vue.lat, vue.z);
    const wx = cx - W / 2 + px, wy = cy - H / 2 + py;              // point visé, en pixels du monde
    const k = Math.pow(2, z2 - vue.z);
    const ncx = wx * k - px + W / 2, ncy = wy * k - py + H / 2;
    allerA(x2lon(ncx, z2), y2lat(ncy, z2), z2);
  }
  function deplacer(dx, dy) {
    const cx = lon2x(vue.lon, vue.z) - dx, cy = lat2y(vue.lat, vue.z) - dy;
    vue = { z: vue.z, lon: x2lon(cx, vue.z), lat: y2lat(cy, vue.z) };
    tracer();
  }
  // cadrer un ensemble de points, avec une marge
  // o : { retenir (défaut oui), zMax (défaut 16 pour un seul point), marge (px) }
  function cadrer(points, zoomMin, o) {
    o = o || {};
    const ps = points.filter(Boolean);
    if (!ps.length) return;
    const W = carte.clientWidth || 800, H = carte.clientHeight || 600, marge = o.marge || 120;
    let z = ZMAX;
    for (; z > ZMIN; z--) {
      const xs = ps.map(p => lon2x(p.lon, z)), ys = ps.map(p => lat2y(p.lat, z));
      if (Math.max(...xs) - Math.min(...xs) <= W - marge && Math.max(...ys) - Math.min(...ys) <= H - marge) break;
    }
    if (ps.length === 1) z = Math.min(z, o.zMax || 16);
    else if (o.zMax) z = Math.min(z, o.zMax);
    if (zoomMin) z = Math.max(z, Math.min(ZMAX, vue.z + 1));
    const lons = ps.map(p => p.lon), lats = ps.map(p => p.lat);
    const cx = (lon2x(Math.min(...lons), z) + lon2x(Math.max(...lons), z)) / 2;
    const cy = (lat2y(Math.max(...lats), z) + lat2y(Math.min(...lats), z)) / 2;
    allerA(x2lon(cx, z), y2lat(cy, z), z, o.retenir !== false);
  }
  const toutVoir = (retenir) => cadrer(lieux.filter(e => e.lieu).map(e => e.lieu), false, { retenir: retenir !== false });

  // glisser (souris, doigt, stylet)
  let glisse = null;
  carte.addEventListener('pointerdown', (e) => {
    if (e.button !== 0 || e.target.closest('.cg-outils, .cg-balise, .cg-nom')) return;
    glisse = { x: e.clientX, y: e.clientY, bouge: false };
    carte.setPointerCapture(e.pointerId);
  });
  carte.addEventListener('pointermove', (e) => {
    if (!glisse) return;
    const dx = e.clientX - glisse.x, dy = e.clientY - glisse.y;
    if (!glisse.bouge && Math.hypot(dx, dy) < 3) return;
    if (!glisse.bouge) { glisse.bouge = true; carte.classList.add('glisse'); fermerBulle(); }
    glisse.x = e.clientX; glisse.y = e.clientY;
    deplacer(dx, dy);
  });
  const finGlisse = (e) => {
    if (!glisse) return;
    const bouge = glisse.bouge; glisse = null; carte.classList.remove('glisse');
    if (bouge) { vueChoisie = true; retenirVue(); }
    else if (e.type === 'pointerup' && !e.target.closest('.cg-bulle')) fermerBulle();
  };
  carte.addEventListener('pointerup', finGlisse);
  carte.addEventListener('pointercancel', finGlisse);
  // molette : un cran = un niveau, autour du pointeur
  // (ADRIA, modification locale) une souris à défilement fluide ou un pavé tactile envoie UN cran en une rafale
  // de petits événements étalée sur près d'une seconde : un cran zoomait de 5 ou 6 niveaux. On cumule le
  // déplacement, on zoome d'un niveau au seuil d'un cran, puis on laisse passer la fin de la rafale.
  let derniereMolette = 0, cumulMolette = 0;
  carte.addEventListener('wheel', (e) => {
    e.preventDefault();
    const t = performance.now();
    if (t - derniereMolette < 350) { cumulMolette = 0; return; }   // fin de la rafale du cran précédent
    cumulMolette += e.deltaY * (e.deltaMode === 1 ? 40 : (e.deltaMode === 2 ? 800 : 1));
    if (Math.abs(cumulMolette) < 50) return;
    derniereMolette = t;
    const sens = cumulMolette < 0 ? 1 : -1;
    cumulMolette = 0;
    const r = carte.getBoundingClientRect();
    zoomer(sens, e.clientX - r.left, e.clientY - r.top);
  }, { passive: false });
  carte.addEventListener('dblclick', (e) => {
    if (e.target.closest('.cg-outils, .cg-balise, .cg-nom, .cg-bulle')) return;
    const r = carte.getBoundingClientRect();
    zoomer(1, e.clientX - r.left, e.clientY - r.top);
  });
  carte.addEventListener('keydown', (e) => {
    if (e.target !== carte) return;
    const pas = 120;
    if (e.key === '+' || e.key === '=') { zoomer(1); e.preventDefault(); }
    else if (e.key === '-' || e.key === '_') { zoomer(-1); e.preventDefault(); }
    else if (e.key === '0') { toutVoir(); e.preventDefault(); }
    else if (e.key === 'ArrowLeft') { deplacer(pas, 0); e.preventDefault(); }
    else if (e.key === 'ArrowRight') { deplacer(-pas, 0); e.preventDefault(); }
    else if (e.key === 'ArrowUp') { deplacer(0, pas); e.preventDefault(); }
    else if (e.key === 'ArrowDown') { deplacer(0, -pas); e.preventDefault(); }
  });
  $c('#cgPlus').onclick = () => zoomer(1);
  $c('#cgMoins').onclick = () => zoomer(-1);
  $c('#cgTout').onclick = toutVoir;
  if (window.ResizeObserver) {
    let attente = 0;
    // visible où qu'elle soit (onglet Carte, ou prêtée au mode télé)
    new ResizeObserver(() => { cancelAnimationFrame(attente); attente = requestAnimationFrame(() => { if (carte.offsetParent !== null) tracer(); }); }).observe(carte);
  }

  /* (lot 241, « sur la carte, j'aimerais déplacer les sites à la souris pour les mettre vraiment sur le bâtiment, et que tu
     m'adaptes l'adresse, ou alors avec la position GPS ») LE MODE « PLACER » : une épingle se tire à la souris ; lâchée, sa
     position exacte (GPS) est proposée avec l'adresse la plus proche (géocodeur de l'IGN, interrogé par le serveur), à
     enregistrer ou à annuler. Les réseaux posés au même endroit (un bâtiment) suivent ensemble ; des sites voisins mais pas au
     même endroit se séparent d'abord en zoomant. Enregistrer demande d'être connecté (commande « localiser-site »). */
  const btPlacer = $c('#cgPlacer');
  const panneau = el('div', 'cg-placer'); panneau.hidden = true; carte.append(panneau);
  for (const t of ['pointerdown', 'dblclick', 'wheel']) panneau.addEventListener(t, (e) => e.stopPropagation(), { passive: true });
  function aidePlacer(txt) {
    panneau.hidden = !enPlacement; panneau.textContent = '';
    panneau.append(el('strong', null, 'Placer un site'), el('span', null, txt || 'Tirez son épingle sur le bâtiment. Zoomez d’abord (le fond « Satellite » montre les toits).'));
  }
  function annulerPlacement() { enAttente = null; if (enPlacement) aidePlacer(); else panneau.hidden = true; tracerBalises(); }
  function modePlacer(on) {
    enPlacement = on; if (btPlacer) btPlacer.setAttribute('aria-pressed', String(on)); carte.classList.toggle('cg-mode-placer', on);
    fermerBulle(); annulerPlacement();
  }
  if (btPlacer) btPlacer.onclick = () => modePlacer(!enPlacement);
  function proposer(sites, lon, lat) {
    enAttente = { cidrs: sites.map(s => s.site.cidr), lon, lat };
    tracerBalises();
    panneau.hidden = false; panneau.textContent = '';
    const noms = [...new Set(sites.map(s => s.site.nom))];
    const adr = el('span', null, 'Adresse la plus proche : recherche…'), msg = el('span', 'cg-placer-msg');
    const ok = el('button', 'btn-primaire', 'Enregistrer'), non = el('button', 'btn-secondaire', 'Annuler'); ok.type = 'button'; non.type = 'button';
    const boutons = el('span', 'cg-placer-boutons'); boutons.append(ok, non);
    panneau.append(el('strong', null, 'Nouvelle place : ' + (noms.length > 2 ? noms[0] + ' et ' + (noms.length - 1) + ' autres' : noms.join(', ')) + (sites.length > 1 ? ' (' + sites.length + ' réseaux)' : '')),
      el('span', 'cg-placer-gps', 'GPS ' + lat.toFixed(6) + ', ' + lon.toFixed(6)), adr, boutons, msg);
    let choisie = { adresse: '', commune: (sites[0].lieu && sites[0].lieu.commune) || '' };
    const lecture = enAttente;
    fetch('/api/geocoder?lon=' + lon.toFixed(6) + '&lat=' + lat.toFixed(6), { credentials: 'same-origin', cache: 'no-store' })
      .then(r => (r.ok ? r.json() : { resultats: [] }))
      .then(j => {
        if (enAttente !== lecture) return;
        const r0 = (j.resultats || [])[0];
        if (r0) { choisie = { adresse: r0.libelle, commune: r0.commune || choisie.commune }; adr.textContent = 'Adresse la plus proche : ' + r0.libelle + (r0.distance != null ? ' (à ' + r0.distance + ' m)' : ''); }
        else adr.textContent = j.erreur || 'Aucune adresse à proximité : la position GPS sera gardée seule.';
      })
      .catch(() => { if (enAttente === lecture) adr.textContent = 'Adresse introuvable : la position GPS sera gardée seule.'; });
    non.onclick = annulerPlacement;
    ok.onclick = () => {
      const f = window.PhareAccueil && window.PhareAccueil.deplacer;
      if (!f) { msg.textContent = 'Enregistrement impossible depuis cette page.'; return; }
      ok.disabled = true; msg.textContent = 'Enregistrement…';
      f(lecture.cidrs, { lon, lat, adresse: choisie.adresse, commune: choisie.commune }).then(fait => {
        if (fait) { enAttente = null; aidePlacer('Enregistré. Tirez une autre épingle, ou quittez le mode « Placer ».'); }
        else { ok.disabled = false; msg.textContent = 'Refusé : il faut être connecté.'; }
      });
    };
  }
  // tirer une épingle (en mode « Placer ») : elle suit le pointeur ; lâchée, sa place est proposée
  coucheBalises.addEventListener('pointerdown', (e) => {
    if (!enPlacement || e.button !== 0) return;
    const b = e.target.closest('.cg-balise'); if (!b) return;
    const gr = b._gr;
    if (!gr) return;
    e.preventDefault(); e.stopPropagation();
    const ms = gr.membres.map(p => p.e);
    const ici = (e2) => (enAttente && enAttente.cidrs.includes(e2.site.cidr)) ? enAttente : e2.lieu;
    const l0 = ici(ms[0]);
    if (!ms.every(x => { const l = ici(x); return Math.abs(l.lon - l0.lon) < 1e-6 && Math.abs(l.lat - l0.lat) < 1e-6; })) {
      panneau.hidden = false; aidePlacer('Ces ' + ms.length + ' sites ne sont pas au même endroit : zoomez pour les séparer, puis tirez chacun.'); return;
    }
    tire = { b, ms, x0: e.clientX, y0: e.clientY, bx: gr.x, by: gr.y, bouge: false };
    try { b.setPointerCapture(e.pointerId); } catch (er) { /* rien */ }
  });
  coucheBalises.addEventListener('pointermove', (e) => {
    if (!tire) return;
    const dx = e.clientX - tire.x0, dy = e.clientY - tire.y0;
    if (!tire.bouge && Math.hypot(dx, dy) < 3) return;
    if (!tire.bouge) { tire.bouge = true; tire.b.classList.add('cg-tiree'); for (const n of coucheBalises.querySelectorAll('.cg-nom, .cg-trait')) n.style.opacity = '.35'; }
    tire.b.style.left = (tire.bx + dx) + 'px'; tire.b.style.top = (tire.by + dy) + 'px';
  });
  const lacherEpingle = (e) => {
    if (!tire) return;
    const t = tire; tire = null;
    if (!t.bouge || e.type === 'pointercancel') { tracerBalises(); return; }
    const W = carte.clientWidth, H = carte.clientHeight, cx = lon2x(vue.lon, vue.z), cy = lat2y(vue.lat, vue.z);
    const x = cx - W / 2 + t.bx + (e.clientX - t.x0), y = cy - H / 2 + t.by + (e.clientY - t.y0);
    proposer(t.ms, x2lon(x, vue.z), y2lat(y, vue.z));
  };
  coucheBalises.addEventListener('pointerup', lacherEpingle);
  coucheBalises.addEventListener('pointercancel', lacherEpingle);
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && enPlacement) { if (enAttente) annulerPlacement(); else modePlacer(false); } });

  /* ---------------------------------------------------- liste latérale ---- */
  const filtre = $c('#cgFiltre');
  const norm = (s) => String(s || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
  function tracerListe() {
    const q = norm(filtre.value.trim());
    const ul = $c('#cgListe'); ul.textContent = '';
    const tri = lieux.slice().sort((a, b) => RANG[b.etat] - RANG[a.etat] || String(a.site.nom).localeCompare(String(b.site.nom), 'fr'));
    let n = 0;
    for (const e of tri) {
      const ou = e.lieu;
      const texte = e.site.nom + ' ' + (ou ? (ou.adresse || ou.commune || '') : '') + ' ' + e.site.cidr;
      if (q && !norm(texte).includes(q)) continue;
      n++;
      const li = el('li'), b = el('button', 'cg-item'); b.type = 'button';
      const g = el('span', 'cg-g', GLYPHE[e.etat] || '✓'); g.dataset.etat = e.etat;
      const t = el('span', 'cg-item-t');
      t.append(el('strong', null, e.site.nom), el('small', null, ou ? (ou.exact ? '⌖ ' + (ou.adresse || '') : ou.commune + ' · adresse à donner') : 'pas encore placé'));
      b.append(g, t);
      if (ou) b.onclick = () => { allerA(ou.lon, ou.lat, ou.exact ? 16 : 13); requestAnimationFrame(() => { const gr = groupesAffiches.find(x => x.membres.concat(x.voisins || []).some(p => p.e === e)); const bal = gr && [...coucheBalises.querySelectorAll('.cg-balise')].find(x => parseFloat(x.style.left) === gr.x && parseFloat(x.style.top) === gr.y); if (bal) cliquerGroupe(gr, bal); }); };
      else b.onclick = () => { if (window.PhareAccueil) window.PhareAccueil.situer(e.site); };
      li.append(b); ul.append(li);
    }
    const places = lieux.filter(e => e.lieu && e.lieu.exact).length, approx = lieux.filter(e => e.lieu && !e.lieu.exact).length, sans = lieux.filter(e => !e.lieu).length;
    $c('#cgCompte').textContent = lieux.length + ' sites : ' + places + ' à leur adresse' + (approx ? ', ' + approx + ' au centre de leur commune' : '') + (sans ? ', ' + sans + ' à placer' : '') + (q ? ' — ' + n + ' trouvé' + (n > 1 ? 's' : '') : '');
  }
  filtre.addEventListener('input', tracerListe);

  /* --------------------------------------------------- carte ou schéma ---- */
  const btCarte = $c('#cgModeCarte'), btSchema = $c('#cgModeSchema');
  let schema = false;
  try { schema = localStorage.getItem('phare.carte.mode') === 'schema'; } catch (e) { /* navigation privée */ }
  function mode(s) {
    schema = s;
    btCarte.setAttribute('aria-pressed', String(!s)); btSchema.setAttribute('aria-pressed', String(s));
    $c('#cgEnv').hidden = s; $c('#carteSchema').hidden = !s;
    try { localStorage.setItem('phare.carte.mode', s ? 'schema' : 'carte'); } catch (e) { /* tant pis */ }
    if (dernier) window.dessinerCarte(dernier);
  }
  btCarte.onclick = () => mode(false);
  btSchema.onclick = () => mode(true);

  /* ------------------------------------------------------------ entrée ---- */
  let dernier = null, cleLieux = '';
  const dessinerSchema = window.dessinerCarte;
  function rendre(etat) {
    dernier = etat;
    if (!window.PhareAccueil || !window.PhareAccueil.lieux) return;
    window.PhareAccueil.lieux(etat).then(ls => {
      if (!ls) return;
      // (lot 287, « identifier le site en défaut direct sans voir tout en orange sur les autres ») au mur, le rouge seul :
      // un site n'y garde que ses alertes critiques — deux pannes, deux sites rouges —, les autres y sont en ordre
      // (le détail « à surveiller » reste dans l'application et dans les tuiles de la télé)
      if (carte.closest('.tele')) {
        ls = ls.map(e => {
          if (e.etat === 'ok') return e;
          const al = e.alertes.filter(a => a.gravite === 'critique');
          return Object.assign({}, e, { etat: al.length ? 'critique' : 'ok', alertes: al });
        });
      }
      const cle = JSON.stringify(ls.map(e => [e.site.cidr, e.etat, e.alertes.length, e.lieu && [e.lieu.lon, e.lieu.lat, e.lieu.exact]]));
      lieux = ls;
      const premiere = !cleLieux;
      if (cle === cleLieux && !premiere) return;
      cleLieux = cle;
      // première ouverture : tous les sites dans le cadre, sauf si l'on avait choisi une vue
      if (premiere && !vueChoisie && ls.some(e => e.lieu)) { toutVoir(); vueChoisie = false; } else tracer();
      tracerListe();
    });
  }
  // l'adresse d'un site vient de changer (dialogue de l'accueil) : on replace
  document.addEventListener('phare:lieux', () => { cleLieux = 'x'; if (dernier && carte.offsetParent !== null && !schema) rendre(dernier); });

  // app.js appelle dessinerCarte(etat) quand l'onglet Carte s'ouvre ou se rafraîchit
  window.dessinerCarte = function (etat) {
    if (schema) { if (dessinerSchema) dessinerSchema(etat); return; }
    rendre(etat);
  };
  // le mode télé emprunte la carte : il la dessine lui-même et la cadre sur tous les sites
  window.PhareCarteGeo = {
    rendre: (etat) => rendre(etat),
    toutVoir: (retenir) => toutVoir(retenir),
    redessiner: () => { cleLieux = 'x'; if (dernier) rendre(dernier); },
    // pour la visite du mode télé (02/11) : les sites placés, un cadrage qui ne
    // touche pas à la vue retenue, les épingles visées, et la main sur le clic
    lieux: () => lieux,
    cadrerSites(cidrs, o) {
      const ls = lieux.filter(e => e.lieu && cidrs.includes(e.site.cidr)).map(e => e.lieu);
      if (!ls.length) return false;
      cadrer(ls, false, Object.assign({ retenir: false }, o || {}));
      return true;
    },
    // (redessiner = false : un cadrage suit, qui redessinera une seule fois)
    viser(cidrs, redessiner = true) { vises = new Set(cidrs || []); if (redessiner) tracerBalises(); },
    vue: () => Object.assign({}, vue),
    surClic: null
  };
  mode(schema);
})();
