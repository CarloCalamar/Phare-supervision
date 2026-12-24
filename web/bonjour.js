/* Phare — l'encart « Bonjour » de la vue d'ensemble (lot 281, 22/12/2026).

   Sa demande du 18/12 : « un encart Bonjour Prénom sur l'accueil, avec un petit fond sympa, un petit soleil… ». Sur quatre
   planches de maquettes, il a retenu le 22/12 le 6 et le 10 :
     6 « Littoral » : le texte posé sur le paysage — trois collines en bocage (lot 284 : champs, haies, arbres, le petit
       village et sa ferme, fenêtres allumées le soir) et le moulin (ses ailes tournent au vent réel), la
       baie, la falaise du phare ; le soleil et la lune à leur vraie place, la lune dans sa vraie phase ; le phare ne
       s'allume qu'entre le coucher et le lever ; le temps qu'il fait : ciel couvert, brume, bruine, pluie qui tombe et
       ruisselle sur la vitre, averses, orage, neige ;
     10 « Épuré, ondes tissées » : la carte épurée, l'icône du moment (ou du temps qu'il fait), des ondes tissées de fils
       fins aux couleurs de l'heure.
   (ADRIA, 23/12, « le style avec le soleil fait un peu simplet, on dirait un dessin », puis une image : « encore mieux, celle-ci »)
   et un troisième :
     14 « Panorama » : le paysage de son image (les collines, le moulin, le village, le phare), en une image par moment de la
       journée (le soleil avance, le phare s'allume, la lune a sa vraie phase) et par sorte de ciel. Elles sont faites d'avance
       (outils/panorama) et rangées dans web/panorama : rien à calculer ici, le navigateur n'en charge qu'une à la fois ; la pluie,
       la neige, la brume et le faisceau du phare passent par-dessus.
   (24/12, « enlever le littoral du site, et mettre le panorama par défaut pour tout le monde ») le 6 est retiré, ici, à la télé et
   dans les réglages : le Panorama est le décor d'office, l'Épuré reste au choix ; un « littoral » encore enregistré vaut Panorama.
   Chacun choisit le sien et son prénom dans « Personnaliser l'accueil » (au nom de son compte, comme les ronds) ; le prénom
   vient d'office de l'annuaire (givenName, lu à la connexion).

   L'en-tête (.ac-tete : titre, date, phrase d'état, bouton) DEVIENT l'encart : un décor SVG derrière le texte. La météo vient
   du serveur (etat.meteo : Open-Meteo, tous les quarts d'heure ; les navigateurs n'appellent rien d'extérieur) ; le soleil
   et la lune sont calculés ici. Rien n'est redessiné tant que rien ne change (le quart d'heure, la phase, le phare, le thème,
   le prénom, le temps) ; ce qui bouge vit sur ses propres calques, en transformations et opacités. « Réduire les animations »
   (Windows) arrête tout ; la télé n'emprunte pas l'en-tête.

   Script classique chargé après accueil.js : tout vit dans une fonction anonyme (une « const » de premier niveau qui
   reprendrait un nom d'un autre script empêcherait la page de démarrer). */
(function () {
  'use strict';
  const d = document, racine = d.documentElement;
  const vue = d.getElementById('vueEnsemble'), tete = vue && vue.querySelector('.ac-tete');
  const titre = tete && tete.querySelector('.ac-titre'), h1 = titre && titre.querySelector('h1');
  if (!h1) return;   // page ancienne : rien à faire
  const TITRE = h1.textContent;   // « Vue d'ensemble » : rendu quand l'encart s'efface (télé)
  const appel = (nom, ...a) => { try { const f = window[nom]; return typeof f === 'function' ? f(...a) : undefined; } catch (e) { return undefined; } };
  const borne = (v, a, b) => Math.min(b, Math.max(a, v));
  const n2 = (v) => +v.toFixed(2);
  const alea = (i) => { const x = Math.sin(i * 12.9898 + 78.233) * 43758.5453; return x - Math.floor(x); };   // fixe : le décor ne bouge pas d'un rendu à l'autre

  /* ---------------------------------------------------------------- le ciel réel : soleil, lune, temps -- */
  // le lieu du soleil et de la lune : celui de la météo (config.json, section « meteo »), sinon Quimper
  let LAT = 47.996, LON = -4.102;
  // lever et coucher du soleil, en heures locales (formule de la NOAA, juste à la minute près)
  function soleilJour(date, lat, lon) {
    const rad = Math.PI / 180, an = date.getFullYear(), mo = date.getMonth(), jo = date.getDate();
    const g = 2 * Math.PI / 365 * Math.round((Date.UTC(an, mo, jo) - Date.UTC(an, 0, 1)) / 864e5);
    const eqt = 229.18 * (.000075 + .001868 * Math.cos(g) - .032077 * Math.sin(g) - .014615 * Math.cos(2 * g) - .040849 * Math.sin(2 * g));
    const decl = .006918 - .399912 * Math.cos(g) + .070257 * Math.sin(g) - .006758 * Math.cos(2 * g) + .000907 * Math.sin(2 * g)
      - .002697 * Math.cos(3 * g) + .00148 * Math.sin(3 * g);
    const cosH = (Math.cos(90.833 * rad) - Math.sin(lat * rad) * Math.sin(decl)) / (Math.cos(lat * rad) * Math.cos(decl));
    const demi = Math.acos(borne(cosH, -1, 1)) / rad * 4;                          // la demi-journée, en minutes
    const midi = 720 - 4 * lon - eqt - new Date(an, mo, jo, 12).getTimezoneOffset();   // le midi solaire, en minutes locales
    return { lever: (midi - demi) / 60, coucher: (midi + demi) / 60 };
  }
  // la lune : hauteur, azimut (depuis le sud, positif vers l'ouest), part éclairée (0 à 1), phase (0 nouvelle, .5 pleine) et
  // sens du limbe éclairé (depuis le zénith, compté vers l'est). Formules de SunCalc (V. Agafonkin, licence BSD), justes au
  // degré près : bien assez pour placer la lune dans l'encart.
  function luneEn(date, lat, lon) {
    const rad = Math.PI / 180, e = rad * 23.4397, dj = date.valueOf() / 864e5 - .5 + 2440588 - 2451545;
    const ascD = (l, b) => Math.atan2(Math.sin(l) * Math.cos(e) - Math.tan(b) * Math.sin(e), Math.cos(l));
    const decl = (l, b) => Math.asin(Math.sin(b) * Math.cos(e) + Math.cos(b) * Math.sin(e) * Math.sin(l));
    const Lm = rad * (218.316 + 13.176396 * dj), Mm = rad * (134.963 + 13.064993 * dj), F = rad * (93.272 + 13.22935 * dj);
    const l = Lm + rad * 6.289 * Math.sin(Mm), b = rad * 5.128 * Math.sin(F), dist = 385001 - 20905 * Math.cos(Mm);
    const ra = ascD(l, b), dec = decl(l, b), phi = rad * lat, H = rad * (280.16 + 360.9856235 * dj) + rad * lon - ra;
    let alt = Math.asin(Math.sin(phi) * Math.sin(dec) + Math.cos(phi) * Math.cos(dec) * Math.cos(H));
    if (alt >= 0) alt += .0002967 / Math.tan(alt + .00312536 / (alt + .08901179));          // la réfraction près de l'horizon
    const az = Math.atan2(Math.sin(H), Math.cos(H) * Math.sin(phi) - Math.tan(dec) * Math.cos(phi));
    const pa = Math.atan2(Math.sin(H), Math.tan(phi) * Math.cos(dec) - Math.sin(dec) * Math.cos(H));
    const Ms = rad * (357.5291 + .98560028 * dj), Ls = Ms + rad * (1.9148 * Math.sin(Ms) + .02 * Math.sin(2 * Ms) + .0003 * Math.sin(3 * Ms)) + rad * 102.9372 + Math.PI;
    const sd = decl(Ls, 0), sra = ascD(Ls, 0), dS = 149598000;
    const ph = Math.acos(Math.sin(sd) * Math.sin(dec) + Math.cos(sd) * Math.cos(dec) * Math.cos(sra - ra));
    const inc = Math.atan2(dS * Math.sin(ph), dist - dS * Math.cos(ph));
    const ang = Math.atan2(Math.cos(sd) * Math.sin(sra - ra), Math.sin(sd) * Math.cos(dec) - Math.cos(sd) * Math.sin(dec) * Math.cos(sra - ra));
    return { alt: alt / rad, az: az / rad, frac: (1 + Math.cos(inc)) / 2, phase: .5 + .5 * inc * (ang < 0 ? -1 : 1) / Math.PI, limbe: (ang - pa) / rad };
  }
  // le temps qu'il fait (codes de l'OMM, ceux d'Open-Meteo) : un type de ciel, une force (0 à 1), le vent, le mot qui le dit
  const MOTS_CIEL = { 0: 'ciel dégagé', 1: 'peu nuageux', 2: 'éclaircies', 3: 'couvert', 45: 'brouillard', 48: 'brouillard givrant',
    51: 'bruine légère', 53: 'bruine', 55: 'bruine dense', 56: 'bruine verglaçante', 57: 'bruine verglaçante', 61: 'pluie faible', 63: 'pluie',
    65: 'forte pluie', 66: 'pluie verglaçante', 67: 'pluie verglaçante', 71: 'neige faible', 73: 'neige', 75: 'forte neige', 77: 'grésil',
    80: 'averses', 81: 'averses', 82: 'fortes averses', 85: 'averses de neige', 86: 'averses de neige', 95: 'orage', 96: 'orage et grêle', 99: 'orage et grêle' };
  function cielDe(m) {
    if (!m || m.code === null || m.code === undefined || m.code === '' || isNaN(m.code)) return null;
    const c = Number(m.code);
    if (c < 0 || c > 99) return null;
    const [type, force] = c <= 1 ? ['clair', 0] : c === 2 ? ['eclaircies', 0] : c === 3 ? ['couvert', 0] : c <= 48 ? ['brouillard', 0]
      : c <= 57 ? ['bruine', c === 51 ? .4 : c === 53 ? .6 : .8] : c <= 67 ? ['pluie', c === 61 || c === 66 ? .5 : c === 63 ? .75 : 1]
        : c <= 77 ? ['neige', c === 73 ? .75 : c === 75 ? 1 : .5] : c <= 82 ? ['averse', c === 80 ? .6 : c === 81 ? .8 : 1]
          : c <= 86 ? ['neige', c === 85 ? .6 : .9] : ['orage', 1];
    const vent = Math.max(0, Number(m.vent) || 0), dir = Number(m.ventDir), t = m.temp;
    return { type, force, code: c, vent, dir: isNaN(dir) ? 270 : dir, temp: t === null || t === undefined || t === '' || isNaN(t) ? null : Number(t),
      mot: MOTS_CIEL[c] || '', couvert: !['clair', 'eclaircies', 'averse'].includes(type) };
  }

  /* ---------------------------------------------------------------- l'heure, le jour, le thème -- */
  let essai = null;   // (bancs d'essai) une heure, un jour, un temps, un décor, un prénom imposés : PhareBonjour.essai({…})
  const heure = () => {
    if (essai && essai.heure !== undefined && essai.heure !== null && !isNaN(essai.heure)) return Number(essai.heure);
    const n = new Date(); return n.getHours() + n.getMinutes() / 60;
  };
  const jourDe = () => {
    const m = essai && /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(essai.date || ''));
    return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : new Date();
  };
  const instant = (h) => { const n = jourDe(); return new Date(n.getFullYear(), n.getMonth(), n.getDate(), 0, Math.round(h * 60)); };
  let SOLEIL = soleilJour(jourDe(), LAT, LON);
  const phaseDe = (h, S = SOLEIL) => (h >= S.lever - .8 && h < S.lever + .9) ? 'aube' : (h >= S.lever + .9 && h < S.coucher - .7) ? 'jour'
    : (h >= S.coucher - .7 && h < S.coucher + .9) ? 'soir' : 'nuit';
  const lampe = (h, S = SOLEIL) => h < S.lever + .1 || h > S.coucher - .3;   // le phare : allumé peu avant le coucher, éteint peu après le lever
  const sombre = () => racine.getAttribute('data-theme') === 'dark'
    || (!racine.hasAttribute('data-theme') && !!window.matchMedia && matchMedia('(prefers-color-scheme: dark)').matches);
  // le temps publié par le serveur ; trop vieux (le serveur n'en garde pas plus de deux heures), il ne compte plus
  function meteoDe(etat) {
    if (essai && essai.meteo !== undefined) return essai.meteo;
    const m = etat && etat.meteo;
    if (!m || typeof m !== 'object') return null;
    const lu = Date.parse(m.lu);
    if (!isNaN(lu) && Date.now() - lu > 3 * 3600e3) return null;
    return m;
  }
  // au bout de la date de l'en-tête (accueil.js, majDate) : « · Quimper 8 °C, bruine légère »
  function texteTemps(etat) {
    const m = meteoDe(etat), K = cielDe(m);
    if (!K) return '';
    return ' · ' + String((m && m.lieu) || 'Quimper') + ' ' + (K.temp === null ? '' : Math.round(K.temp) + ' °C, ') + K.mot;
  }

  /* ---------------------------------------------------------------- le prénom et le décor choisis -- */
  // le compte connecté (le « let compte » d'app.js, lu sur /api/moi) ; sans connexion, rien
  const lireCompte = () => { try { return compte; } catch (e) { return null; } };   // eslint-disable-line no-undef
  const PRENOM_OK = /^[\p{L}\p{M}][\p{L}\p{M} '’.-]*$/u;   // la même règle que le serveur (Auth.ps1, Get-PrenomPropre)
  // (22/12, « mon collègue y a marqué Bonjour Admin, alors que c'est admin.ar ») des mots qui ne sont pas des prénoms : un
  // compte d'administration, de service ou partagé en porte souvent un dans le champ « Prénom » de l'annuaire ou dans son nom
  // affiché (« Admin AR ») — on ne dit alors que « Bonjour », et chacun tape le sien dans « Personnaliser l'accueil »
  const PAS_PRENOM = new Set(['admin', 'admins', 'administrateur', 'administratrice', 'administrator', 'adm', 'adm1', 'compte', 'service',
    'support', 'test', 'tests', 'essai', 'utilisateur', 'user', 'informatique', 'info', 'dsi', 'si', 'technicien', 'technicienne', 'tech',
    'invite', 'guest', 'root', 'system', 'systeme', 'helpdesk', 'hotline', 'assistance', 'prestataire', 'stagiaire', 'accueil', 'secretariat',
    'direction', 'sauvegarde', 'backup', 'scan', 'scanner', 'imprimante', 'generique', 'partage', 'commun', 'reseau', 'exploitation', 'local']);
  const mot = (s) => String(s).normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
  // un prénom venu de l'annuaire, s'il en a l'air : des lettres (règle PRENOM_OK), pas de point, aucun mot de la liste
  const prenomPlausible = (p) => {
    const v = String(p || '').trim();
    if (!v || !PRENOM_OK.test(v) || v.includes('.')) return '';
    return mot(v).split(/[\s-]+/).some(m => PAS_PRENOM.has(m)) ? '' : v;
  };
  // un prénom tiré du nom affiché : « Dylan MALHOMME » ou « MALHOMME Dylan » → Dylan ; « Dylan Malhomme » → Dylan ;
  // « Admin Arnaud ROBERT » → Arnaud (les mots de la liste sont écartés) ; un nom de compte (« admin.dm ») n'en donne pas
  function prenomDuNom(nom) {
    const brut = String(nom || '').replace(/[()[\]{},;:/|]/g, ' ').trim();
    if (!brut || /[@\\_\d]/.test(brut)) return '';
    const mots = brut.split(/\s+/).filter(m => m && /\p{L}/u.test(m));
    if (mots.length < 2 || mots.length > 5 || mots.some(m => !PRENOM_OK.test(m) || m.includes('.'))) return '';
    const vrais = mots.filter(m => !PAS_PRENOM.has(mot(m)));
    if (vrais.length < 2) return '';                     // il ne reste qu'un mot (« Admin AR » → AR) : rien de sûr
    const capitales = (m) => m.length > 1 && m === m.toLocaleUpperCase('fr-FR') && m !== m.toLocaleLowerCase('fr-FR');
    const autres = vrais.filter(m => !capitales(m));
    if (!autres.length) return '';                       // tout en capitales : impossible de dire lequel est le prénom
    return autres.length < vrais.length ? autres[0] : vrais[0];
  }
  function prenomAnnuaire() {
    const c = lireCompte();
    if (!c || !c.connecte) return '';
    return prenomPlausible(c.prenom) || prenomPlausible(prenomDuNom(c.nom));
  }
  // le prénom de l'encart : celui choisi (« Personnaliser l'accueil »), sinon celui de l'annuaire ; sinon « Bonjour » tout court
  function prenom() {
    if (essai && essai.prenom !== undefined) return String(essai.prenom || '');
    return String(appel('prenomPrefs') || '').trim() || prenomAnnuaire();
  }
  const DECORS = { epure: 10, panorama: 14 };
  const styleChoisi = () => {
    const s = essai && essai.style ? Number(essai.style) : DECORS[appel('vuePrefs', 'accueil')];
    return s === 10 ? 10 : 14;   // (24/12) sans choix, ou l'ancien « littoral » : le panorama
  };

  /* ---------------------------------------------------------------- pièces du décor (repère 1600 × 150) -- */
  const eclat = (x, y, r) => { const a = n2(r * .28); return `M${x} ${n2(y - r)}L${n2(x + a)} ${n2(y - a)}L${n2(x + r)} ${y}L${n2(x + a)} ${n2(y + a)}L${x} ${n2(y + r)}L${n2(x - a)} ${n2(y + a)}L${n2(x - r)} ${y}L${n2(x - a)} ${n2(y - a)}Z`; };
  const eclats = (liste) => `<g class="bj-scint">${liste.map(([x, y, r], i) => `<path style="animation-delay:${n2(-((i * 1.7) % 5))}s" d="${eclat(x, y, r)}"/>`).join('')}</g>`;

  /* ---------------------------------------------------------------- ce qui tombe du ciel (le panorama, la télé) -- */
  // la pluie, la neige : un motif en tuiles, sur un calque HTML qui glisse d'une tuile, sans fin (rien n'est redessiné) ;
  // le rideau est penché par le vent, la neige se balance en plus
  const rideau = (id, cls, l, h, motif, duree, angle, balance = 0) => `<div class="bj-rideau ${cls}" style="transform:rotate(${angle}deg)">`
    + (balance ? `<div class="bj-balance" style="animation-duration:${balance}s">` : '')
    + `<div class="bj-chute bj-chute-${h}" style="animation-duration:${duree}s;--bj-chute-duree:${duree}s"><svg width="100%" height="100%" focusable="false">`
    + `<defs><pattern id="${id}" width="${l}" height="${h}" patternUnits="userSpaceOnUse">${motif}</pattern></defs>`
    + `<rect width="100%" height="100%" fill="url(#${id})"/></svg></div>` + (balance ? '</div>' : '') + '</div>';
  // des traits de pluie (n traits dans une tuile l × h : longueurs, épaisseur, opacités) ; un trait coupé au bas reprend en haut
  function traits(n, l, h, L0, L1, w, o0, o1, gr) {
    let s = '';
    for (let i = 0; i < n; i++) {
      const x = n2(alea(gr + i) * l), y = n2(alea(gr + 60 + i) * h), L = n2(L0 + alea(gr + 120 + i) * (L1 - L0)), o = n2(o0 + alea(gr + 180 + i) * (o1 - o0));
      s += `<path d="M${x} ${y}v${L}" stroke-opacity="${o}"/>` + (y + L > h ? `<path d="M${x} ${n2(y - h)}v${L}" stroke-opacity="${o}"/>` : '');
    }
    return `<g fill="none" stroke-width="${w}" stroke-linecap="round" style="stroke:var(--bj-pluie)">${s}</g>`;
  }
  // des flocons : des ronds nets, plus ou moins gros ; ceux qui débordent de la tuile reprennent de l'autre côté
  function flocons(n, l, h, r0, r1, o0, o1, gr) {
    let s = '';
    for (let i = 0; i < n; i++) {
      const x = alea(gr + i) * l, y = alea(gr + 60 + i) * h, r = n2(r0 + alea(gr + 120 + i) * (r1 - r0)), o = n2(o0 + alea(gr + 180 + i) * (o1 - o0));
      const xs = [x], ys = [y];
      if (x - r < 0) xs.push(x + l); if (x + r > l) xs.push(x - l); if (y - r < 0) ys.push(y + h); if (y + r > h) ys.push(y - h);
      for (const a of xs) for (const b of ys) s += `<circle cx="${n2(a)}" cy="${n2(b)}" r="${r}" fill-opacity="${o}"/>`;
    }
    return `<g style="fill:var(--bj-neige)">${s}</g>`;
  }
  // la météo qui tombe : des rideaux de pluie (loin, fins et lents ; près, longs et vifs) ou de neige, la brume, l'éclair
  function meteoQuiTombe(K, id) {
    const typ = K ? K.type : 'clair', force = K ? K.force : 0;
    const penche = K ? n2(borne(-Math.sin(K.dir * Math.PI / 180) * K.vent / 45, -1, 1) * 9) : 0;   // vent d'ouest : la pluie part vers la gauche
    let html = '';
    if (typ === 'bruine') html += rideau(`${id}-pb`, 'bj-pluie-fine', 180, 120, traits(Math.round(46 + 30 * force), 180, 120, 3, 5.5, .7, .2, .42, 11), 1.15, penche);
    if (typ === 'pluie' || typ === 'averse' || typ === 'orage') {
      const k = typ === 'orage' ? 1.25 : 1;
      html += rideau(`${id}-pl`, 'bj-pluie-loin', 200, 120, traits(Math.round((18 + 22 * force) * k), 200, 120, 6, 10, .8, .18, .38, 21), typ === 'orage' ? .62 : .78, penche)
        + rideau(`${id}-pp`, 'bj-pluie-pres', 260, 120, traits(Math.round((6 + 10 * force) * k), 260, 120, 13, 22, 1.25, .26, .5, 41), typ === 'orage' ? .38 : .48, penche);
    }
    if (typ === 'neige') html += rideau(`${id}-nl`, 'bj-neige-loin', 200, 160, flocons(Math.round(22 + 18 * force), 200, 160, .7, 1.5, .45, .8, 61), 14, penche, 6)
      + rideau(`${id}-np`, 'bj-neige-pres', 260, 160, flocons(Math.round(8 + 8 * force), 260, 160, 1.6, 2.8, .7, .95, 81), 8.5, penche, 4.4);
    if (typ === 'brouillard') html += [[46, 24, 70], [62, 20, 88], [77, 22, 60]]
      .map(([haut, epais, duree], i) => `<div class="bj-brume6" style="top:${haut}%;height:${epais}%;animation-duration:${duree}s;animation-delay:${-i * 19}s"></div>`).join('');
    if (typ === 'orage') html += '<div class="bj-eclair6"></div>';
    return html;
  }
  /* ---------------------------------------------------------------- 10 · l'épuré, ondes tissées -- */
  /* la composition de l'épuré : l'icône pleine, des ondes calmes qui ne se croisent pas ; chaque onde tissée de fils fins, aux
     couleurs de l'heure ; la plus haute garde le trait plein. Chaque onde est son propre calque, qui ondule lentement. */
  const ONDES_T = [
    [[480, 104, 720, 40, 940, 132, 1180, 66, 1420, 0, 1500, 20, 1640, 52], [480, 112, 720, 60, 940, 142, 1180, 84, 1420, 24, 1500, 38, 1640, 62], 11, 1, 1.5],
    [[540, 120, 780, 64, 1000, 152, 1240, 88, 1480, 24, 1530, 44, 1660, 74], [540, 128, 780, 84, 1000, 160, 1240, 104, 1480, 46, 1530, 58, 1660, 84], 8, .8, 0],
    [[620, 136, 840, 92, 1060, 166, 1290, 112, 1520, 58, 1560, 72, 1680, 98], [620, 142, 840, 104, 1060, 172, 1290, 124, 1520, 74, 1560, 84, 1680, 106], 6, .6, 0]];
  const courbe2 = (k) => `M${k[0]} ${k[1]}C${k[2]} ${k[3]} ${k[4]} ${k[5]} ${k[6]} ${k[7]}C${k[8]} ${k[9]} ${k[10]} ${k[11]} ${k[12]} ${k[13]}`;
  function sceneOndesTissees(p, id) {
    const couches = ONDES_T.map(([A, B, n, force, trait], j) => {
      const g = `${id}-o${j}`;
      let s = `<defs><linearGradient id="${g}" gradientUnits="userSpaceOnUse" x1="${A[0]}" y1="0" x2="1640" y2="0"><stop offset="0" style="stop-color:var(--bj-o1);stop-opacity:0"/>`
        + `<stop offset=".3" style="stop-color:var(--bj-o1)"/><stop offset=".65" style="stop-color:var(--bj-o2)"/><stop offset="1" style="stop-color:var(--bj-o3)"/></linearGradient></defs>`
        + `<g fill="none" stroke="url(#${g})" stroke-linecap="round">`;
      for (let i = 0; i < n; i++) {
        const f = i / (n - 1);
        s += `<path d="${courbe2(A.map((v, q) => n2(v + (B[q] - v) * f)))}" stroke-width=".85" opacity="${n2((.18 + .5 * Math.sin(Math.PI * f)) * force)}"/>`;
      }
      if (trait) s += `<path d="${courbe2(A)}" stroke-width="${trait}" opacity="${n2(.85 * force)}"/>`;
      return [`bj-onde-t bj-ot${j + 1}`, s + '</g>'];
    });
    const brille = p === 'nuit' ? [[1312, 30, 6], [1478, 58, 4.4], [1556, 22, 3.6], [1150, 22, 3.2]] : [[1312, 34, 7], [1478, 58, 5], [1556, 24, 4]];
    return [...couches, ['', eclats(brille)]];
  }
  // l'icône du moment : le soleil, l'aube, la lune ; avec la météo, le temps qu'il fait (éclaircies, nuages, brume, bruine,
  // pluie, averse, orage, neige)
  const NUAGE = 'M7 18.6h10a3.6 3.6 0 0 0 .4-7.2 5.2 5.2 0 0 0-10.1-1.3A3.4 3.4 0 0 0 7 18.6z';
  function badge(p, K) {
    const ouvre = '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">', plein = 'class="bj-b-plein"';
    const t = K ? K.type : 'clair', nuage = (tr) => `<path ${plein} transform="${tr}" d="${NUAGE}"/>`, haut = 'translate(0 -2.6)';
    if (t === 'eclaircies' || t === 'averse' || (t === 'clair' && K && K.code === 1)) {
      const astre = p === 'nuit' ? '<path d="M9.4 3.2a4.4 4.4 0 1 0 4.2 6.2 3.5 3.5 0 0 1-4.2-6.2z"/>'
        : '<circle cx="8.6" cy="8.4" r="3.1"/><g class="bj-b-rayons"><path d="M8.6 2.4v1.3M2.6 8.4h1.3M4.4 4.2l.9.9M12.8 4.2l-.9.9M4.4 12.6l.9-.9"/></g>';
      return ouvre + astre + nuage(t === 'averse' ? 'translate(3.4 .6) scale(.84)' : 'translate(3.6 3.2) scale(.84)')
        + (t === 'averse' ? '<g class="bj-b-pluie"><path d="M11.4 19.4l-.9 2.4M15.6 19.4l-.9 2.4"/></g>' : '') + '</svg>';
    }
    if (t === 'couvert') return ouvre + `<path transform="translate(6.4 -1.6) scale(.62)" d="${NUAGE}"/>` + nuage('translate(-1 1.4)') + '</svg>';
    if (t === 'brouillard') return ouvre + nuage(haut) + '<path d="M4.2 18.6h12.4M7.4 21.6h12.4"/></svg>';
    if (t === 'bruine') return ouvre + nuage(haut) + `<g class="bj-b-pluie"><circle ${plein} cx="8.6" cy="19.6" r=".95"/><circle ${plein} cx="12.6" cy="21" r=".95"/><circle ${plein} cx="16.6" cy="19.6" r=".95"/></g></svg>`;
    if (t === 'pluie') return ouvre + nuage(haut) + '<g class="bj-b-pluie"><path d="M8.8 18.4l-1.2 3.2M12.9 18.4l-1.2 3.2M17 18.4l-1.2 3.2"/></g></svg>';
    if (t === 'orage') return ouvre + nuage(haut) + `<path ${plein} d="M12.9 16l-3 4.8h2.7l-1.5 3.4 4.2-5.4h-2.7l1.7-2.8z"/></svg>`;
    if (t === 'neige') return ouvre + nuage(haut) + '<g class="bj-b-pluie"><path d="M8.6 18.6v2.6M7.3 19.9h2.6M16.4 18.6v2.6M15.1 19.9h2.6M12.5 20.6v2.6M11.2 21.9h2.6"/></g></svg>';
    if (p === 'nuit') return ouvre + `<path ${plein} d="M15.6 4.2a7.6 7.6 0 1 0 4.4 12.9 6.1 6.1 0 0 1-4.4-12.9z"/><path ${plein} d="M18.6 3.2l.55 1.45 1.45.55-1.45.55-.55 1.45-.55-1.45-1.45-.55 1.45-.55z"/></svg>`;
    if (p === 'aube' || p === 'soir') return ouvre + '<path d="M6.2 16.5a5.8 5.8 0 0 1 11.6 0"/><path d="M2.5 16.5h19M5.5 20h13"/>'
      + '<g class="bj-b-rayons"><path d="M12 5.2v2.3M5.4 8.4l1.6 1.6M18.6 8.4l-1.6 1.6"/></g></svg>';
    let r = ''; for (let i = 0; i < 8; i++) { const a = i * Math.PI / 4; r += `M${(12 + Math.cos(a) * 7.2).toFixed(2)} ${(12 + Math.sin(a) * 7.2).toFixed(2)}L${(12 + Math.cos(a) * 9.6).toFixed(2)} ${(12 + Math.sin(a) * 9.6).toFixed(2)}`; }
    return ouvre + `<circle ${plein} cx="12" cy="12" r="4.6"/><g class="bj-b-rayons"><path d="${r}"/></g></svg>`;
  }

  /* ---------------------------------------------------------------- 14 · le panorama -- */
  // l'image du moment (web/panorama/<nom>.webp) : la sorte de ciel, puis l'instant — sous un ciel gris : le jour, la pénombre, la nuit ;
  // sinon l'aube (a), neuf places du soleil du lever au coucher (j0 à j8), le crépuscule (c), et la nuit : sans lune (n0) ou avec elle, dans
  // sa vraie phase (n1 à n5), si elle est levée
  function photoDe(h, K) {
    const S = SOLEIL, t = K ? K.type : 'clair', nuit = h < S.lever - .8 || h >= S.coucher + .8;
    const gris = { couvert: 'couvert', neige: 'couvert', bruine: 'pluie', pluie: 'pluie', orage: 'pluie', brouillard: 'brouillard' }[t];
    if (gris) return gris + (nuit ? '-nuit' : h < S.lever + .2 || h > S.coucher - .2 ? '-penombre' : '-jour');
    const ciel = t === 'clair' ? 'clair' : 'eclaircies';
    if (nuit) {
      const L = luneEn(instant(h), LAT, LON), f = L.frac;
      if (L.alt < 3 || f < .05) return ciel + '-n0';
      return ciel + (f > .75 ? '-n3' : L.phase < .5 ? (f < .33 ? '-n1' : '-n2') : (f < .33 ? '-n5' : '-n4'));
    }
    if (h < S.lever - .05) return ciel + '-a';
    if (h > S.coucher + .12) return ciel + '-c';
    const tt = borne((h - S.lever) / (S.coucher - S.lever), 0, 1);
    return ciel + '-j' + [.055, .14, .26, .42, .58, .73, .88, .955, 2].findIndex((x) => tt < x);
  }
  // l'image reste la même d'un rendu à l'autre (rien à relire) ; une nouvelle se charge d'abord, puis apparaît en fondu sur l'ancienne.
  // Introuvable, l'ancienne reste, ou les couleurs de l'heure (bonjour.css). Chaque image a son calque de ce qui bouge (animerPhoto),
  // posé juste au-dessus d'elle : il arrive avec elle, en fondu, et s'en va avec elle
  let photo = null;
  function poserPhoto(scene, nom, K) {
    const avant = photo;
    if (avant) { scene.prepend(avant.img); if (avant.anime) { avant.img.after(avant.anime); ventPhoto(avant.anime, K); } }
    if (avant && avant.nom === nom) return;
    const img = d.createElement('img'); img.className = 'bj-photo'; img.alt = ''; img.decoding = 'async';
    const ici = photo = { nom, img, anime: null };
    const la = () => {
      try { ici.anime = animerPhoto(img, nom, K, false); } catch (e) { ici.anime = null; }   // (un calque raté : l'image seule, immobile)
      if (ici.anime) img.after(ici.anime);
      requestAnimationFrame(() => { img.classList.add('bj-la'); if (ici.anime) ici.anime.classList.add('bj-la'); });
      if (avant) setTimeout(() => { if (photo && photo.img !== avant.img) { avant.img.remove(); if (avant.anime) avant.anime.remove(); } }, 1800);
    };
    img.onload = () => { if (img.decode) img.decode().then(la, la); else la(); };   // (décodée d'abord : le fondu part de l'image entière)
    img.onerror = () => { img.remove(); if (photo === ici) photo = avant; };
    img.src = 'panorama/' + nom + '.webp';
    if (avant) (avant.anime || avant.img).after(img); else scene.prepend(img);
  }
  // le phare est allumé, et le texte passe en clair, sur les images de l'aube, du couchant, de la nuit et de la pénombre
  const PHARE_ALLUME = /-(a|c|j8|n\d|nuit|penombre)$/;
  const encreDe = (nom, K) => (PHARE_ALLUME.test(nom) || sombre() || (K && K.type === 'orage') ? 'claire' : 'sombre');

  /* ---------------------------------------------------------------- 14 · ce qui bouge sur le panorama -- */
  // (24/12, « anime le nouveau fond panorama comme avant ») ce qui bougeait au littoral, sur l'image du moment : les ailes du moulin au
  // vent réel, les mouettes qui planent, les éclats du soleil ou de la lune sur la mer, les étoiles qui scintillent, l'étoile filante des
  // nuits claires. L'image est peinte d'un bloc : les ailes et les mouettes y sont effacées (le ciel d'autour reporté dessus), puis
  // reposées en calques qui bougent ; les éclats et les étoiles se posent où l'image montre un reflet ou une étoile. Lu une fois par image.
  // (24/12, « l'animation de lumière des villages et du phare la nuit », « l'eau qui bouge ») les fenêtres allumées vacillent, une fenêtre
  // du gardien s'éteint de temps en temps ; l'eau ondule ; le reflet du phare clignote avec sa lanterne (dans « construire »)
  const PXP = (x, y, l, h) => `left:${n2(x / 24)}%;top:${n2(y / 7.56)}%;width:${n2(l / 24)}%;height:${n2(h / 7.56)}%`;   // (pixels de l'image, 2400 × 756)
  const MOULIN_P = { x: 1228, y: 452, r: 27, sol: 472, tour: [[1222, 447], [1233, 447], [1234.5, 452], [1237.5, 478], [1216.5, 478], [1220.5, 452]] };
  const MOUETTES = [[1658, 380, 1708, 396], [1604, 408, 1634, 419], [1621, 422, 1650, 434], [1701, 404, 1731, 415]];
  const BATEAUX = [[1418, 498, 1492, 600], [1590, 512, 1624, 566]];   // (leurs voiles blanches ne sont pas des reflets)
  const dansPoly = (P, x, y) => { let r = false; for (let i = 0, j = P.length - 1; i < P.length; j = i++) { const [a, b] = P[i], [c, e] = P[j]; if ((b > y) !== (e > y) && x < (c - a) * (y - b) / (e - b) + a) r = !r; } return r; };
  const lum = (P, i) => .3 * P[i * 4] + .59 * P[i * 4 + 1] + .11 * P[i * 4 + 2];
  const hexa = (c) => '#' + c.map((v) => Math.round(borne(v, 0, 255)).toString(16).padStart(2, '0')).join('');
  function lirePixels(img, x, y, l, h) {
    const c = d.createElement('canvas'); c.width = l; c.height = h;
    const g = c.getContext('2d', { willReadFrequently: true }); g.drawImage(img, x, y, l, h, 0, 0, l, h);
    return { c, g, D: g.getImageData(0, 0, l, h) };
  }
  // ce qu'on efface (M = 1) prend la moyenne de ses voisins, jusqu'à l'équilibre : le ciel d'autour, sans couture ; M = 2 : ni refait ni
  // pris pour modèle (la tour du moulin, la colline). Départ : par ligne, entre les points gardés les plus proches. V : trois valeurs par
  // point (celles des points gardés lues, celles des points refaits rendues)
  function comblerV(V, l, h, M) {
    const n = l * h;
    for (let i = 0; i < n; i++) {
      if (M[i] !== 1) continue;
      const x = i % l, y0 = i - x; let a = x - 1, b = x + 1;
      while (a >= 0 && M[y0 + a] !== 0) a--;
      while (b < l && M[y0 + b] !== 0) b++;
      const t = a < 0 ? 1 : b >= l ? 0 : (x - a) / (b - a), ia = (y0 + Math.max(a, 0)) * 3, ib = (y0 + Math.min(b, l - 1)) * 3;
      for (let k = 0; k < 3; k++) V[i * 3 + k] = a < 0 && b >= l ? 0 : V[ia + k] * (1 - t) + V[ib + k] * t;
    }
    for (let it = 0; it < 180; it++) for (let i = 0; i < n; i++) {
      if (M[i] !== 1) continue;
      const x = i % l; let s0 = 0, s1 = 0, s2 = 0, c = 0;
      for (let v = 0; v < 4; v++) {
        const j = v === 0 ? (x > 0 ? i - 1 : -1) : v === 1 ? (x < l - 1 ? i + 1 : -1) : v === 2 ? i - l : i + l;
        if (j < 0 || j >= n || M[j] === 2) continue;
        s0 += V[j * 3]; s1 += V[j * 3 + 1]; s2 += V[j * 3 + 2]; c++;
      }
      if (c) { V[i * 3] += 1.7 * (s0 / c - V[i * 3]); V[i * 3 + 1] += 1.7 * (s1 / c - V[i * 3 + 1]); V[i * 3 + 2] += 1.7 * (s2 / c - V[i * 3 + 2]); }
    }
    return V;
  }
  function combler(D, l, h, M) {
    const P = D.data, V = new Float32Array(l * h * 3);
    for (let i = 0; i < l * h; i++) { V[i * 3] = P[i * 4]; V[i * 3 + 1] = P[i * 4 + 1]; V[i * 3 + 2] = P[i * 4 + 2]; }
    return comblerV(V, l, h, M);
  }
  // la pièce qui efface : le ciel refait là où M = 1, transparente ailleurs
  function piece(c, g, D, M, F, x, y) {
    const P = D.data;
    for (let i = 0; i < M.length; i++) if (M[i] === 1) { P[i * 4] = F[i * 3]; P[i * 4 + 1] = F[i * 3 + 1]; P[i * 4 + 2] = F[i * 3 + 2]; P[i * 4 + 3] = 255; } else P[i * 4 + 3] = 0;
    g.putImageData(D, 0, 0); c.className = 'bj-retouche'; c.style.cssText = PXP(x, y, c.width, c.height);
    return c;
  }
  const dureeAiles = (K) => (K ? n2(borne(160 / (K.vent + 4), 4.5, 40)) : 16);   // (comme au littoral : un tour en 4,5 à 40 s selon le vent)
  // le moulin : ses ailes effacées, puis redessinées aux couleurs relevées sur l'image (la toile, le bois, le chapeau), un peu de biais
  function moulinPhoto(img, K) {
    const x0 = MOULIN_P.x - 32, y0 = MOULIN_P.y - 32, l = 64, h = 60, { c, g, D } = lirePixels(img, x0, y0, l, h), P = D.data, M = new Uint8Array(l * h);
    for (let i = 0; i < l * h; i++) {
      const X = x0 + i % l + .5, Y = y0 + Math.floor(i / l) + .5;
      M[i] = Y >= MOULIN_P.sol || dansPoly(MOULIN_P.tour, X, Y) ? 2 : Math.hypot(X - MOULIN_P.x, Y - MOULIN_P.y) <= MOULIN_P.r ? 1 : 0;
    }
    const F = combler(D, l, h, M), pts = [], ih = (MOULIN_P.y - y0) * l + MOULIN_P.x - x0;
    const chapeau = hexa([0, 1, 2].map((k) => (P[ih * 4 + k] + P[(ih - 1) * 4 + k] + P[(ih + 1) * 4 + k] + P[(ih - l) * 4 + k]) / 4));
    for (let i = 0; i < l * h; i++) if (M[i] === 1) {
      const e0 = P[i * 4] - F[i * 3], e1 = P[i * 4 + 1] - F[i * 3 + 1], e2 = P[i * 4 + 2] - F[i * 3 + 2];
      if (e0 * e0 + e1 * e1 + e2 * e2 > 900) pts.push([lum(P, i), P[i * 4], P[i * 4 + 1], P[i * 4 + 2]]);
    }
    if (pts.length < 40) return null;   // (pas d'ailes là où on les attend : une autre image)
    pts.sort((a, b) => a[0] - b[0]);
    const q = Math.max(1, Math.floor(pts.length / 4)), moy = (a, b) => hexa([1, 2, 3].map((k) => pts.slice(a, b).reduce((s, p) => s + p[k], 0) / (b - a)));
    const toile = moy(pts.length - q, pts.length), bois = moy(0, q), duree = dureeAiles(K);
    // (une toile claire posée sur sa vergue, un treillis à peine marqué : au plus près du pinceau de l'image)
    const bras = [0, 90, 180, 270].map((a) => `<g transform="rotate(${a + 22})"><path d="M0 0V-21.8" stroke="${bois}" stroke-width="1.15"/>`
      + `<path d="M.8 -4.4h4.3v-17H.8Z" fill="${toile}" fill-opacity=".9"/><path d="M.8 -8.6h4.3M.8 -12.9h4.3M.8 -17.2h4.3M5.1 -4.4v-17" fill="none" stroke="${bois}" stroke-width=".45" stroke-opacity=".32"/></g>`).join('');
    const s = d.createElementNS('http://www.w3.org/2000/svg', 'svg');
    s.setAttribute('viewBox', '0 0 56 56'); s.setAttribute('class', 'bj-retouche'); s.setAttribute('style', PXP(MOULIN_P.x - 28, MOULIN_P.y - 28, 56, 56));
    s.innerHTML = `<g transform="translate(28 28) scale(.9 1) translate(-28 -28)"><g class="bj-ailes" style="transform-origin:28px 28px;animation-duration:${duree}s;--bj-ailes-duree:${duree}s">`
      + `<g transform="translate(28 28)">${bras}<circle r="2.1" fill="${chapeau}"/></g></g></g>`;
    return [piece(c, g, D, M, F, x0, y0), s];
  }
  // les mouettes : chacune effacée puis reposée telle quelle (sa couleur, sa transparence relevées sur le ciel refait), qui plane
  function mouettesPhoto(img) {
    const out = [], vol = [];
    MOUETTES.forEach(([a, b, c2, e], n) => {
      const x0 = a - 3, y0 = b - 3, l = c2 - a + 6, h = e - b + 6, { c, g, D } = lirePixels(img, x0, y0, l, h), P = D.data, M = new Uint8Array(l * h), bord = [];
      for (let i = 0; i < l * h; i++) { const x = i % l, y = Math.floor(i / l); if (x === 0 || y === 0 || x === l - 1 || y === h - 1) bord.push(lum(P, i)); }
      bord.sort((u, v) => u - v);
      const fond = bord[bord.length >> 1], A = new Uint8Array(l * h); let nb = 0;
      for (let i = 0; i < l * h; i++) if (lum(P, i) < fond - 22) { A[i] = 1; nb++; }
      if (nb < 12) return;
      for (let i = 0; i < l * h; i++) {   // (et leur liseré, d'un pixel)
        const x = i % l, y = Math.floor(i / l); if (x === 0 || y === 0 || x === l - 1 || y === h - 1) continue;
        for (let v = -1; v <= 1 && !M[i]; v++) for (let u = -1; u <= 1; u++) if (A[i + v * l + u]) { M[i] = 1; break; }
      }
      const F = combler(D, l, h, M);
      let G = null, gl = 1e9;
      for (let i = 0; i < l * h; i++) if (A[i] && lum(P, i) < gl) { gl = lum(P, i); G = [P[i * 4], P[i * 4 + 1], P[i * 4 + 2]]; }
      const sc = d.createElement('canvas'); sc.width = l; sc.height = h;
      const sg = sc.getContext('2d'), S = sg.createImageData(l, h);
      for (let i = 0; i < l * h; i++) {
        if (!M[i]) continue;
        let num = 0, den = 0; for (let k = 0; k < 3; k++) { const f = F[i * 3 + k], gk = G[k] - f; num += (P[i * 4 + k] - f) * gk; den += gk * gk; }
        const t = den > 1 ? borne(num / den, 0, 1) : 0;
        S.data[i * 4] = G[0]; S.data[i * 4 + 1] = G[1]; S.data[i * 4 + 2] = G[2]; S.data[i * 4 + 3] = t < .05 ? 0 : Math.round(t * 255);
      }
      sg.putImageData(S, 0, 0);
      out.push(piece(c, g, D, M, F, x0, y0));
      vol.push(`<g class="bj-p-mouette" style="animation-duration:${[7, 5.6, 6.4, 8.2][n]}s;animation-delay:-${[0, 2.1, 3.7, 1.2][n]}s">`
        + `<image href="${sc.toDataURL()}" x="${x0 - 1590}" y="${y0 - 366}" width="${l}" height="${h}"/></g>`);
    });
    if (!vol.length) return out;
    const s = d.createElementNS('http://www.w3.org/2000/svg', 'svg');
    s.setAttribute('viewBox', '0 0 160 84'); s.setAttribute('class', 'bj-retouche'); s.setAttribute('style', PXP(1590, 366, 160, 84)); s.innerHTML = vol.join('');
    out.push(s);
    return out;
  }
  // les voiliers : chacun effacé (ce qui le borde, en miroir de chaque côté, recousu sans couture sur ce qui l'entoure : l'île comme l'eau),
  // puis reposé tel quel avec son reflet ; il avance vers la gauche (le foc devant) et reprend où l'heure le met. Leur silhouette (voiles,
  // mât, coque, reflet, feu de mât) est relevée sur l'image ; l'écart à la texture recousue l'affine sur ses bords
  const VOILIERS = [
    { b: [1402, 486, 84, 128], duree: 260, de: 300, a: -520, feu: [1445, 503, 13],
      formes: [[[1444, 502], [1448, 502], [1470, 567], [1420, 567]], [[1416, 566], [1473, 566], [1469, 583], [1421, 583]], [[1408, 575], [1418, 575], [1418, 580], [1408, 580]], [[1417, 583], [1473, 583], [1471, 610], [1419, 610]]] },
    { b: [1578, 504, 46, 82], duree: 320, de: 200, a: -420, feu: [1600, 519, 10],
      formes: [[[1599, 518], [1602, 518], [1613, 548], [1587, 548]], [[1586, 547], [1614, 547], [1612, 555], [1588, 555]], [[1589, 555], [1612, 555], [1611, 581], [1590, 581]]] },
  ];
  function elargir(B, l, h) {
    const R = new Uint8Array(B.length);
    for (let i = 0; i < B.length; i++) {
      if (B[i]) { R[i] = 1; continue; }
      const x = i % l, y = (i - x) / l;
      for (let v = -1; v <= 1 && !R[i]; v++) for (let u = -1; u <= 1; u++) { const X = x + u, Y = y + v; if (X >= 0 && Y >= 0 && X < l && Y < h && B[Y * l + X]) { R[i] = 1; break; } }
    }
    return R;
  }
  function voiliersPhoto(img, nuit) {
    const pieces = [], voiles = [];
    VOILIERS.forEach(({ b: [x0, y0, l, h], duree, de, a, feu, formes }, n) => {
      const dx = l, L = 3 * l, N = l * h, { D } = lirePixels(img, x0 - l, y0, L, h), P = D.data;
      const pix = (x, y, k) => P[(y * L + x) * 4 + k];   // (x de la lecture : la boîte va de l à 2l)
      // S : ce qui borde la boîte, en miroir de chaque côté, fondu de gauche à droite ; V = image − S sur le bord de la boîte, recousu
      // dedans : F = S + V, le décor sans le voilier
      const S = new Float32Array(N * 3), V = new Float32Array(N * 3), M = new Uint8Array(N), G = new Uint8Array(N);
      for (let i = 0; i < N; i++) {
        const x = i % l, y = (i - x) / l, X = x0 + x + .5, Y = y0 + y + .5, t = (x + .5) / l;
        M[i] = y < 2 ? 2 : x < 2 || x >= l - 2 || y >= h - 2 ? 0 : 1;   // (le haut, dans le village éclairé, ne sert pas de modèle)
        for (let k = 0; k < 3; k++) { S[i * 3 + k] = (1 - t) * pix(l - 1 - x, y, k) + t * pix(3 * l - 1 - x, y, k); V[i * 3 + k] = pix(x + dx, y, k) - S[i * 3 + k]; }
        if (formes.some((f) => dansPoly(f, X, Y)) || Math.hypot(X - feu[0], Y - feu[1]) < (nuit ? feu[2] : 3)) G[i] = 1;   // (la nuit, le feu de mât et son halo)
      }
      // (l'écart du bord, lissé le long du bord : une fenêtre éclairée du village ne doit pas éclaircir tout le dedans)
      const W = V.slice(), med = (a) => a.sort((u, v) => u - v)[a.length >> 1];
      for (let i = 0; i < N; i++) {
        if (M[i]) continue;
        const x = i % l, y = (i - x) / l, horiz = y < 2 || y >= h - 2;
        for (let k = 0; k < 3; k++) {
          const vals = [];
          for (let s = -5; s <= 5; s++) { const u = horiz ? x + s : x, v = horiz ? y : y + s; if (u >= 0 && v >= 0 && u < l && v < h && !M[v * l + u]) vals.push(W[(v * l + u) * 3 + k]); }
          V[i * 3 + k] = med(vals);
        }
      }
      comblerV(V, l, h, M);
      const F = new Float32Array(N * 3), E = new Float32Array(N), large = elargir(elargir(elargir(elargir(G, l, h), l, h), l, h), l, h), B = new Uint8Array(N);
      for (let i = 0; i < N; i++) {
        const x = i % l, y = (i - x) / l; let e = 0;
        for (let k = 0; k < 3; k++) { F[i * 3 + k] = S[i * 3 + k] + V[i * 3 + k]; e = Math.max(e, Math.abs(pix(x + dx, y, k) - F[i * 3 + k])); }
        E[i] = e;
        if (M[i] === 1 && (G[i] || (large[i] && e > 26))) B[i] = 1;
      }
      const c1 = elargir(B, l, h), c2 = elargir(c1, l, h), c3 = elargir(c2, l, h);
      // la pièce (le décor recousu, fondu sur trois pixels) et le voilier seul (sa couleur, sa transparence : l'écart au décor recousu)
      const pc = d.createElement('canvas'), vc = d.createElement('canvas'); pc.width = vc.width = l; pc.height = vc.height = h;
      const pg = pc.getContext('2d'), vg = vc.getContext('2d'), PD = pg.createImageData(l, h), VD = vg.createImageData(l, h);
      for (let i = 0; i < N; i++) {
        const x = i % l, y = (i - x) / l, o = i * 4;
        PD.data[o] = F[i * 3]; PD.data[o + 1] = F[i * 3 + 1]; PD.data[o + 2] = F[i * 3 + 2]; PD.data[o + 3] = c1[i] ? 255 : c2[i] ? 170 : c3[i] ? 85 : 0;
        if (!c1[i]) continue;
        // (lot 299) les voiles et la coque plus pleines : le foc, peint translucide, laissait voir l'autre voilier au travers
        const plein = formes.slice(0, 2).some((fo) => dansPoly(fo, x0 + x + .5, y0 + y + .5));
        const t = borne(plein ? (E[i] - 4) / 14 : (E[i] - 10) / 34, 0, 1); if (t < .06) continue;
        for (let k = 0; k < 3; k++) VD.data[o + k] = F[i * 3 + k] + (pix(x + dx, y, k) - F[i * 3 + k]) / t;
        VD.data[o + 3] = Math.round(t * 255);
      }
      pg.putImageData(PD, 0, 0); vg.putImageData(VD, 0, 0);
      pc.className = 'bj-retouche'; pc.style.cssText = PXP(x0, y0, l, h);
      vc.className = 'bj-retouche bj-p-voilier';
      vc.style.cssText = PXP(x0, y0, l, h) + `;--bj-de:${n2(de / l * 100)}%;--bj-a:${n2(a / l * 100)}%;animation-duration:${duree}s;animation-delay:${n2(-((Date.now() / 1000 + n * 97) % duree))}s`;
      pieces.push(pc); voiles.push(vc);
    });
    // (lot 299, « les 2 bateaux se transpercent ») les pièces d'abord (celle du petit recouvrait le grand quand il passait sur sa place),
    // puis le voilier du large, puis le proche par-dessus : le grand passe DEVANT le petit
    return [...pieces, ...voiles.reverse()];
  }
  // les fenêtres allumées (relevées dans l'atelier de l'image : le village de l'île, la maison du gardien ; [x, y, demi-largeur, demi-
  // hauteur]) : leur lueur vacille, chacune à son rythme ; chez le gardien, une fenêtre s'éteint de temps en temps, puis se rallume
  const FENETRES_P = [[1422.5, 486.5, .9, 1.1], [1428.5, 487, .9, 1.1], [1443.5, 486, .9, 1.1], [1451.5, 486.5, .9, 1.1], [1465, 485.5, .9, 1.1],
    [1471.5, 485.5, .9, 1.1], [1478.5, 484.8, .9, 1.1], [1489.8, 479, .9, 1.1], [1501, 485.5, .9, 1.1], [1507.5, 485.5, .9, 1.1], [1518.5, 486, .9, 1.1],
    [1525.5, 486.5, .9, 1.1], [1549.5, 487.8, .9, 1.1], [2243.1, 488.3, 3, 4.4], [2259.4, 486.2, 3.1, 3.8], [2280.6, 485.6, 2.2, 3.2], [2277, 497, 2.7, 3.5]];
  let numLueur = 0;
  function lumieresPhoto(img) {
    const x0 = 1400, y0 = 462, l = 900, h = 50, { D } = lirePixels(img, x0, y0, l, h), P = D.data;
    const px = (x, y) => { const i = (Math.floor(y) - y0) * l + Math.floor(x) - x0; return [P[i * 4], P[i * 4 + 1], P[i * 4 + 2]]; };
    const allumees = FENETRES_P.filter(([x, y]) => { const [r, , b] = px(x, y); return r > 140 && r - b > 45; });   // (chaudes et claires : allumées)
    if (allumees.length < 3) return [];
    const id = 'bjpl' + (++numLueur), s = d.createElementNS('http://www.w3.org/2000/svg', 'svg');
    s.setAttribute('viewBox', `0 0 ${l} ${h}`); s.setAttribute('class', 'bj-retouche'); s.setAttribute('style', PXP(x0, y0, l, h));
    s.innerHTML = `<defs><radialGradient id="${id}"><stop offset="0" stop-color="#ffe4a6"/><stop offset=".4" stop-color="#ffc66e" stop-opacity=".55"/><stop offset="1" stop-color="#ffb050" stop-opacity="0"/></radialGradient></defs>`
      + allumees.map(([x, y, dl, dh], n) => {
        const lueur = `<ellipse class="bj-p-lueur" cx="${n2(x - x0)}" cy="${n2(y - y0)}" rx="${n2(dl * 1.7 + 1.8)}" ry="${n2(dh * 1.4 + 1.8)}" fill="url(#${id})" style="animation-duration:${n2(2.6 + (n * 7 % 9) * .55)}s;animation-delay:-${n2(n * 1.9 % 7)}s"/>`;
        if (dl < 2 || n % 2) return lueur;
        // (la fenêtre éteinte : la vitre prend la couleur du mur sous elle, assombrie ; sa lueur s'éteint avec elle)
        const mur = px(x, y + dh + 2.5).map((c) => c * .7), t = `animation-duration:${53 + n * 6}s;animation-delay:-${(n * 17) % 50}s`;
        return `<g class="bj-p-eteint" style="${t}">${lueur}</g><rect class="bj-p-volet" x="${n2(x - x0 - dl - .6)}" y="${n2(y - y0 - dh - .6)}" width="${n2(2 * dl + 1.2)}" height="${n2(2 * dh + 1.2)}" fill="${hexa(mur)}" style="${t}"/>`;
      }).join('');
    return [s];
  }
  // l'eau ondule : deux copies de la mer, chaque ligne décalée de côté (en vague, plus au premier plan qu'au large) et un peu en hauteur,
  // l'une dans un sens, l'autre dans l'autre ; elles prennent le relais l'une de l'autre : les rides peintes de l'eau se balancent.
  // La mer copiée est celle de l'image SANS les voiliers (leurs pièces posées dessus, « pieces ») : elle ondule aussi là où ils
  // étaient ; sans les pièces (un voilier raté), leur place est laissée hors du calque. Pas les rochers de droite.
  function ondePhoto(img, pieces) {
    const A = 1.4;   // (lot 299, « il n'y a pas d'animation sur la mer ? » : le premier réglage, une copie à 1, ne se voyait pas à la taille de l'accueil)
    const x0 = 0, y0 = 546, l = 1880, h = 210, m = 8, src = d.createElement('canvas'); src.width = l; src.height = h + 2 * m;
    const sg = src.getContext('2d');
    sg.drawImage(img, x0, y0 - m, l, h + 2 * m, 0, 0, l, h + 2 * m);
    const ok = pieces && pieces.length === VOILIERS.length;
    if (ok) VOILIERS.forEach(({ b: [a, b] }, n) => sg.drawImage(pieces[n], a - x0, b - y0 + m));
    return [1, -1].map((sens, k) => {
      const c = d.createElement('canvas'); c.width = l; c.height = h;
      const g = c.getContext('2d');
      for (let y = 0; y < h; y++) {
        const t = y / h, dy = sens * (.4 + 1.8 * t) * A, dx = sens * Math.sin(y / 4.2) * (1.4 + 5.2 * t) * A;
        g.drawImage(src, dx, y + m - dy, l, 1, 0, y, l, 1);
      }
      g.globalCompositeOperation = 'destination-out'; g.filter = 'blur(6px)';
      if (!ok) for (const { b: [a, b, e, f] } of VOILIERS) g.fillRect(a - x0 - 10, b - y0, e + 20, f + 8);
      g.fillRect(-20, -20, l + 40, 24);   // (le haut fondu : la ligne d'horizon ne bouge pas)
      c.className = 'bj-retouche bj-p-onde' + (k ? ' bj-p-onde2' : ''); c.style.cssText = PXP(x0, y0, l, h);
      return c;
    });
  }
  // les éclats : là où la mer est bien plus claire que sa ligne (le reflet du soleil ou de la lune), des paillettes qui s'allument tour à tour
  function eclatsPhoto(img) {
    const x0 = 560, y0 = 546, l = 1400, h = 150, { D } = lirePixels(img, x0, y0, l, h), P = D.data, L = new Float32Array(l * h), cand = [];
    for (let i = 0; i < l * h; i++) L[i] = lum(P, i);
    for (let y = 1; y < h - 1; y++) {
      let m = 0; for (let x = 0; x < l; x++) m += L[y * l + x]; m /= l;
      for (let x = 1; x < l - 1; x++) {
        const i = y * l + x, v = L[i], X = x0 + x, Y = y0 + y;
        if (v - m < 40 || v < L[i - 1] || v < L[i + 1] || v < L[i - l] || v < L[i + l]) continue;
        if (BATEAUX.some(([a, b, c, e]) => X >= a && X <= c && Y >= b && Y <= e)) continue;
        cand.push([X, Y, v - m, i]);
      }
    }
    cand.sort((a, b) => b[2] - a[2]);
    const pris = [];
    for (const p of cand) { if (pris.length >= 20) break; if (pris.every((q) => Math.abs(q[0] - p[0]) > 14 || Math.abs(q[1] - p[1]) > 6)) pris.push(p); }
    if (pris.length < 5) return [];
    const xs = pris.map((p) => p[0]), ys = pris.map((p) => p[1]), a = Math.min(...xs) - 10, b = Math.min(...ys) - 4, l2 = Math.max(...xs) + 10 - a, h2 = Math.max(...ys) + 4 - b;
    const s = d.createElementNS('http://www.w3.org/2000/svg', 'svg');
    s.setAttribute('viewBox', `0 0 ${l2} ${h2}`); s.setAttribute('class', 'bj-retouche'); s.setAttribute('style', PXP(a, b, l2, h2));
    s.innerHTML = pris.map(([X, Y, e, i], n) => {
      const col = hexa([0, 1, 2].map((k) => P[i * 4 + k] + (255 - P[i * 4 + k]) * .6));
      return `<ellipse class="bj-p-eclat" cx="${X - a}" cy="${Y - b}" rx="${n2(2.2 + Math.min(e, 140) / 40)}" ry=".95" fill="${col}" style="animation-duration:${n2(2.4 + (n * 7 % 5) * .45)}s;animation-delay:-${n2(n * .83 % 4)}s"/>`;
    }).join('');
    return [s];
  }
  // les étoiles : celles que l'image montre (un point bien plus clair que ce qui l'entoure, rien de clair autour : pas le bord de la lune)
  function etoilesPhoto(img, filante) {
    const l = 2400, h = 420, { D } = lirePixels(img, 0, 0, l, h), P = D.data, L = new Float32Array(l * h), cand = [];
    for (let i = 0; i < l * h; i++) L[i] = lum(P, i);
    for (let y = 5; y < h - 5; y++) for (let x = 5; x < l - 5; x++) {
      const i = y * l + x, v = L[i];
      if (v < L[i - 1] || v < L[i + 1] || v < L[i - l] || v < L[i + l] || v - L[i - 4] < 24 || v - L[i + 4] < 24) continue;
      if (x > 2120 && y > 320) continue;   // (la lanterne du phare)
      let s = 0, mx = 0, c = 0;
      for (let u = -4; u <= 4; u++) for (const [p, q] of [[u, -4], [u, 4], [-4, u], [4, u]]) { const w = L[i + q * l + p]; s += w; c++; if (w > mx) mx = w; }
      if (v - s / c < 26 || v - mx < 14) continue;
      cand.push([x, y, v - s / c]);
    }
    cand.sort((a, b) => b[2] - a[2]);
    const pris = [];
    for (const p of cand) { if (pris.length >= 44) break; if (pris.every((q) => Math.abs(q[0] - p[0]) > 6 || Math.abs(q[1] - p[1]) > 6)) pris.push(p); }
    const out = [];
    if (pris.length) {
      const s = d.createElementNS('http://www.w3.org/2000/svg', 'svg');
      s.setAttribute('viewBox', `0 0 ${l} ${h}`); s.setAttribute('class', 'bj-p-ciel'); s.setAttribute('style', PXP(0, 0, l, h));
      s.innerHTML = pris.map(([x, y, e], n) => `<circle class="bj-p-etoile" cx="${x + .5}" cy="${y + .5}" r="${n2(.8 + Math.min(e, 110) / 120)}" style="animation-duration:${n2(3 + (n * 5 % 7) * .5)}s;animation-delay:-${n2(n * 1.37 % 6)}s"/>`).join('');
      out.push(s);
    }
    if (filante) {
      const s = d.createElementNS('http://www.w3.org/2000/svg', 'svg'), id = 'bjpf' + (++numFilante);
      s.setAttribute('viewBox', '0 0 800 260'); s.setAttribute('class', 'bj-p-ciel'); s.setAttribute('style', PXP(1240, 30, 800, 260));
      s.innerHTML = `<defs><linearGradient id="${id}" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="-70" y2="-19"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient></defs>`
        + `<g class="bj-p-filante"><path d="M0 0L-70 -19" stroke="url(#${id})" stroke-width="1.8" stroke-linecap="round"/></g>`;
      out.push(s);
    }
    return out;
  }
  let numFilante = 0;
  // le calque de l'image : le moulin tout de suite, le reste juste après, une pièce à la fois (la page ne se fige pas) ; à la télé, les
  // ailes seules (le reste y serait figé). null si l'image n'est pas celle qu'on attend
  function animerPhoto(img, nom, K, tele) {
    if (!img || img.naturalWidth !== 2400 || img.naturalHeight !== 756) return null;
    const cal = d.createElement('div'); cal.className = 'bj-anime'; cal.setAttribute('aria-hidden', 'true');
    const nuit = /-(n\d|nuit)$/.test(nom), gris = /^(couvert|pluie|brouillard)/.test(nom), suite = [];
    const m = moulinPhoto(img, K); if (m) cal.append(...m);
    if (tele) return m ? cal : null;
    if (!nuit) suite.push(() => mouettesPhoto(img));
    // les voiliers : d'abord les pièces qui les effacent, puis l'eau qui ondule (copiée de la mer sans eux), les éclats, et enfin les
    // voiliers qui avancent, par-dessus tout ; le feu de mât s'allume avec le phare
    let pieces = [], voiles = [];
    suite.push(() => { const v = voiliersPhoto(img, PHARE_ALLUME.test(nom)); voiles = v.filter((c) => c.classList.contains('bj-p-voilier')); pieces = v.filter((c) => !voiles.includes(c)); return pieces; });
    suite.push(() => ondePhoto(img, pieces));
    if (!gris) suite.push(() => eclatsPhoto(img));
    suite.push(() => voiles);
    if (PHARE_ALLUME.test(nom)) suite.push(() => lumieresPhoto(img));
    if (nuit && !gris) suite.push(() => etoilesPhoto(img, nom.startsWith('clair-')));
    const pas = () => { try { cal.append(...suite.shift()()); } catch (e) { /* une pièce ratée : les autres bougent quand même */ } if (suite.length) setTimeout(pas, 40); };
    if (suite.length) setTimeout(pas, 40);
    return cal;
  }
  // le vent tourne : les ailes suivent, sans tout relire
  function ventPhoto(cal, K) {
    const a = cal && cal.querySelector('.bj-ailes'), t = dureeAiles(K);
    if (a && a.style.animationDuration !== t + 's') { a.style.animationDuration = t + 's'; a.style.setProperty('--bj-ailes-duree', t + 's'); }
  }

  /* ---------------------------------------------------------------- le rendu -- */
  let dernier = null, cleRendu = '', num = 0;
  function defaire() {
    const g = tete.querySelector(':scope > .bj-gauche'); if (g) g.replaceWith(...g.childNodes);
    tete.querySelectorAll(':scope > .bj-badge, :scope > .bj-decor').forEach((x) => x.remove());
    tete.classList.remove('bj', 'bj-s10', 'bj-s14');
    for (const k of ['phase', 'sombre', 'ciel', 'encre']) delete tete.dataset[k];
    h1.textContent = TITRE;
  }
  function construire(style, p, h, K, nom, id) {
    tete.classList.add('bj', 'bj-s' + style);
    tete.dataset.phase = p;
    if (sombre()) tete.dataset.sombre = '1';
    if (K) tete.dataset.ciel = K.type;
    // le salut, le prénom (en texte : jamais dans du HTML), et pour un lecteur d'écran, le nom de la vue
    h1.textContent = '';
    const sal = d.createElement('span'); sal.className = 'bj-salut'; sal.textContent = (h >= 18 || h < 5) ? 'Bonsoir' : 'Bonjour'; h1.append(sal);
    if (nom) { const n = d.createElement('span'); n.className = 'bj-nom'; n.textContent = nom; h1.append(' ', n); }
    const lec = d.createElement('span'); lec.className = 'bj-pour-lecteur'; lec.textContent = ' — vue d’ensemble'; h1.append(lec);
    // le décor : le panorama (l'image, ses calques qui bougent, ce qui tombe du ciel) ou les ondes de l'épuré
    const decor = d.createElement('div'); decor.className = 'bj-decor'; decor.setAttribute('aria-hidden', 'true');
    if (style === 14) {   // l'image, le phare s'il est allumé (son faisceau, son éclat), puis ce qui tombe du ciel
      const nomP = photoDe(h, K), allume = PHARE_ALLUME.test(nomP), scene = d.createElement('div'); scene.className = 'bj-scene';
      if (allume) scene.innerHTML = '<i class="bj-faisceau"></i><i class="bj-feu"></i><i class="bj-feu-reflet"></i>';
      tete.dataset.encre = encreDe(nomP, K);
      decor.innerHTML = meteoQuiTombe(K, id); decor.prepend(scene); poserPhoto(scene, nomP, K);
      tete.prepend(decor);
      return;
    }
    // l'épuré : ses ondes, et l'icône à gauche du titre
    decor.innerHTML = sceneOndesTissees(p, id).map(([cls, c]) => `<svg${cls ? ` class="${cls}"` : ''} viewBox="0 0 1600 150" preserveAspectRatio="xMaxYMid slice" focusable="false">${c}</svg>`).join('');
    tete.prepend(decor);
    const b = d.createElement('span'); b.className = 'bj-badge'; b.setAttribute('aria-hidden', 'true'); b.innerHTML = badge(p, K);
    const g = d.createElement('div'); g.className = 'bj-gauche'; titre.before(g); g.append(b, titre);
  }
  function rendre(etat, force) {
    if (etat) dernier = etat;
    if (racine.classList.contains('mode-tele')) { if (tete.classList.contains('bj')) defaire(); cleRendu = ''; return; }
    const m = meteoDe(dernier), K = cielDe(m);
    if (m && isFinite(+m.lat) && isFinite(+m.lon) && m.lat !== null && m.lon !== null) { LAT = +m.lat; LON = +m.lon; }
    SOLEIL = soleilJour(jourDe(), LAT, LON);
    const h = heure(), p = phaseDe(h), style = styleChoisi(), nom = prenom(), sb = sombre();
    // (panorama : l'image du moment suffit, avec « Bonjour » ou « Bonsoir » ; rien à refaire tous les quarts d'heure)
    const cle = style === 14 ? [style, p, photoDe(h, K), h >= 18 || h < 5, sb ? 'sombre' : '', nom, K ? [K.type, K.force, Math.round(K.vent / 5), Math.round(K.dir / 30)].join(',') : ''].join('|')
      : [style, p, Math.round(h * 4), lampe(h) ? 'phare' : '', sb ? 'sombre' : '', nom, jourDe().toDateString(), LAT, LON,
        K ? [K.code, Math.round(K.vent / 5), Math.round(K.dir / 30), K.temp === null ? '' : Math.round(K.temp)].join(',') : ''].join('|');
    if (!force && cle === cleRendu) return;
    cleRendu = cle;
    defaire();
    construire(style, p, h, K, nom, 'bj' + (++num));
    if (reglages && !reglages.hidden) majReglages();
  }

  /* ---------------------------------------------------------------- « Personnaliser l'accueil » : le décor, le prénom -- */
  // (accueil.js, basculerEdition) en édition, une petite barre juste SOUS l'encart (dedans, elle l'agrandissait : le décor se
  // recadrait et des nuages passaient sous le texte) : le décor (Panorama / Épuré) et le prénom ; chaque choix s'applique et
  // s'enregistre aussitôt, au nom du compte (vuePrefs, prenomPrefs d'app.js), sinon dans ce navigateur
  let reglages = null;
  function construireReglages() {
    if (reglages) return;
    reglages = d.createElement('div'); reglages.className = 'bj-reglages'; reglages.hidden = true;
    reglages.setAttribute('role', 'group'); reglages.setAttribute('aria-label', 'L’encart de l’accueil');
    reglages.innerHTML = '<span class="bj-r-groupe"><span class="bj-r-lib" id="bjRegDecor">Encart</span>'
      + '<span class="bj-r-choix" role="group" aria-labelledby="bjRegDecor"><button type="button" data-bj-decor="panorama">Panorama</button>'
      + '<button type="button" data-bj-decor="epure">Épuré</button></span></span>'
      + '<span class="bj-r-groupe"><label class="bj-r-lib" for="bjRegPrenom">Prénom</label>'
      + '<input class="bj-r-prenom" id="bjRegPrenom" type="text" maxlength="30" autocomplete="off" spellcheck="false"></span>'
      + '<span class="bj-r-note"></span>';
    for (const b of reglages.querySelectorAll('[data-bj-decor]')) {
      b.addEventListener('click', () => { appel('vuePrefs', 'accueil', b.dataset.bjDecor); rendre(null, true); majReglages(); });
    }
    const champ = reglages.querySelector('.bj-r-prenom');
    const valider = () => {
      const v = champ.value.replace(/\s+/g, ' ').trim();
      if (v && !PRENOM_OK.test(v)) { champ.setAttribute('aria-invalid', 'true'); champ.title = 'Des lettres, des espaces, des tirets et des apostrophes seulement'; return; }
      champ.removeAttribute('aria-invalid'); champ.title = '';
      if (v === String(appel('prenomPrefs') || '')) return;
      appel('prenomPrefs', v); rendre(null, true); majReglages();
    };
    champ.addEventListener('change', valider);
    champ.addEventListener('keydown', (ev) => { if (ev.key === 'Enter') { ev.preventDefault(); valider(); } });
    tete.after(reglages);
  }
  function majReglages() {
    if (!reglages) return;
    const s = styleChoisi(), choisi = Object.keys(DECORS).find((k) => DECORS[k] === s);
    for (const b of reglages.querySelectorAll('[data-bj-decor]')) b.setAttribute('aria-pressed', String(b.dataset.bjDecor === choisi));
    const champ = reglages.querySelector('.bj-r-prenom'), ad = prenomAnnuaire();
    if (d.activeElement !== champ) champ.value = String(appel('prenomPrefs') || '');
    champ.placeholder = ad || 'votre prénom';
    reglages.querySelector('.bj-r-note').textContent = ad ? 'laissé vide : « ' + ad + ' », d’après l’annuaire' : '';
  }
  function edition(oui) {
    if (oui && racine.classList.contains('mode-tele')) return;
    construireReglages();
    reglages.hidden = !oui;
    if (oui) majReglages();
  }

  /* ---------------------------------------------------------------- le thème -- */
  // le thème (clair, sombre, celui du système) et la télé : l'encart suit
  new MutationObserver(() => rendre(null)).observe(racine, { attributes: true, attributeFilter: ['data-theme', 'class'] });
  if (window.matchMedia) matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => rendre(null));
  setInterval(() => rendre(null), 60000);   // le soleil avance, même si l'état tarde

  window.PhareBonjour = {
    rendre(etat) { try { rendre(etat, false); } catch (e) { /* un décor raté ne gêne pas l'accueil */ } },
    texteTemps(etat) { try { return texteTemps(etat || dernier); } catch (e) { return ''; } },
    edition(oui) { try { edition(oui); } catch (e) { /* idem */ } },
    // (24/12) la télé en panorama : le calque de l'image (les ailes seules, tele = true), et les ailes au vent qui tourne
    animer(img, nom, K, tele) { try { return animerPhoto(img, nom, K, tele); } catch (e) { return null; } },
    vent(racine, K) { try { ventPhoto(racine, K); } catch (e) { /* idem */ } },
    /* (lot 284) l'écran calme de la télé (tele.js) prend le décor de l'accueil, à l'heure et au temps qu'il fait (rendu par la
       télé seulement quand « cle » change, au plus tous les quarts d'heure), l'icône du temps, le soleil ; (ADRIA, 23/12) le
       panorama : l'image du moment, l'encre, ce qui tombe du ciel ; (24/12) lui seul, le littoral est retiré */
    decor(etat, id) {
      try {
        const m = meteoDe(etat || dernier), K = cielDe(m);
        if (m && isFinite(+m.lat) && isFinite(+m.lon) && m.lat !== null && m.lon !== null) { LAT = +m.lat; LON = +m.lon; }
        SOLEIL = soleilJour(jourDe(), LAT, LON);
        const h = heure(), p = phaseDe(h), sb = sombre(), photo = photoDe(h, K);
        const cle = [photo, p, Math.round(h * 4), lampe(h) ? 'phare' : '', sb ? 'sombre' : '', jourDe().toDateString(), LAT, LON,
          K ? [K.code, Math.round(K.vent / 5), Math.round(K.dir / 30), K.temp === null ? '' : Math.round(K.temp)].join(',') : ''].join('|');
        return { cle, p, h, K, sombre: sb, lieu: String((m && m.lieu) || 'Quimper'), soleil: { lever: SOLEIL.lever, coucher: SOLEIL.coucher },
          photo, encre: encreDe(photo, K), chute: () => meteoQuiTombe(K, id || 'tlbj'), icone: badge(p, K) };
      } catch (e) { return null; }
    },
    // (bancs d'essai) une heure, un jour (aaaa-mm-jj), un temps ({ code, temp, vent, ventDir } ; null = beau temps), un
    // décor (10, 14), un prénom imposés — fusionnés avec les précédents ; null efface tout. Rend le cadre de l'encart.
    essai(r) {
      essai = r ? Object.assign({}, essai, r) : null;
      rendre(null, true);
      const dt = d.getElementById('acDate');
      if (dt && dt.dataset.base !== undefined) dt.textContent = dt.dataset.base + texteTemps(dernier);
      const b = tete.getBoundingClientRect();
      return [b.left, b.top, b.width, b.height].map(Math.round).join(' ');
    }
  };
})();
