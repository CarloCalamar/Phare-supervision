/* Phare — accueil (refonte du 30/10/2026).

   L'anneau d'état des sites, les chiffres clés et leurs courbes, la carte des
   sites sur un vrai fond de carte (contours IGN, centres officiels des
   communes) et le résumé « Réseau et sécurité ». app.js remplit le reste de
   l'accueil et appelle PhareAccueil.rendre(etat) à chaque état reçu.

   Script classique chargé APRÈS app.js : tout vit dans une fonction anonyme —
   une « const » de premier niveau qui reprendrait un nom d'app.js ou de
   carte.js empêcherait la page entière de démarrer. */
(function () {
  'use strict';

  const $a = (s) => document.querySelector(s);
  const el = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
  const SVG = 'http://www.w3.org/2000/svg';
  const svgEl = (tag, attrs) => { const e = document.createElementNS(SVG, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); return e; };
  /* Les fonctions d'app.js sont des propriétés de window ; ses « let »
     (periodeParc, machinesCache…) se lisent par leur nom, mais une lecture
     ratée lèverait une erreur : chaque accès passe par un garde. */
  const appel = (nom, ...a) => { try { const f = window[nom]; return typeof f === 'function' ? f(...a) : undefined; } catch (e) { return undefined; } };
  const garde = (f, d) => { try { return f(); } catch (e) { return d; } };
  if (!$a('#vueEnsemble') || !$a('#bilanSites')) return;   // ancienne page : rien à faire

  /* ---------------------------------------------------------------- formats -- */
  const nb = (n) => (n ?? 0).toLocaleString('fr-FR');
  // 99,995 % s'écrirait « 100,00 % » et cacherait une coupure : on tronque
  const fmtPct = (p) => (p == null || isNaN(p)) ? '—' : (p >= 100 ? '100' : (Math.floor(p * 100) / 100).toLocaleString('fr-FR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })) + '\u00a0%';   // « 83,44 % » ne se coupe pas avant le signe
  function duree(sec) {
    if (sec == null || isNaN(sec)) return '—';
    const m = Math.round(sec / 60);
    if (m < 60) return m + ' min';
    const h = Math.floor(m / 60);
    if (h < 48) return h + ' h' + (m % 60 ? ' ' + String(m % 60).padStart(2, '0') : '');
    return Math.floor(h / 24) + ' j' + (h % 24 ? ' ' + (h % 24) + ' h' : '');
  }
  const depuis = (iso) => { const s = (Date.now() - new Date(iso)) / 1000; return isNaN(s) ? '' : (s < 60 ? 'à l’instant' : 'depuis ' + duree(s)); };
  const GLYPHE = { ok: '✓', alerte: '!', critique: '✕' };
  const RANG = { ok: 0, alerte: 1, critique: 2 };
  // alertes en attente : ni prises en charge, ni en silence
  const vives = (etat) => (etat.alertes || []).filter(a => !a.acquitte && !a.silence);

  /* ------------------------------------------------- en-tête et bandeau ---- */
  function majDate(etat) {
    const d = etat.genere ? new Date(etat.genere) : new Date();
    const jour = d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
    const org = etat.organisation && etat.organisation.nom;
    const base = jour.charAt(0).toUpperCase() + jour.slice(1) + ' · ' +
      d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) + (org ? ' · ' + org : '');
    // (lot 281) au bout, le temps qu'il fait (« · Quimper 8 °C, bruine légère ») : bonjour.js, d'après etat.meteo ; la date
    // seule reste dans data-base, pour qu'un essai de l'encart puisse la récrire
    const el = $a('#acDate');
    el.dataset.base = base;
    el.textContent = base + (window.PhareBonjour ? window.PhareBonjour.texteTemps(etat) : '');
  }

  /* (lot 289, « que le nombre de sites sur l'accueil et la télé soit le vrai nombre de sites physiques ») les sites de
     l'inventaire, sans les réseaux qui n'en sont pas (routeurs 4G de secours, VPN mobile, stockage, téléphonie… :
     nonPhysique, posé par le serveur) — ils restent surveillés, mais hors de l'anneau, de la carte et des liaisons */
  const sitesPhysiques = (etat) => ((etat && etat.inventaire && etat.inventaire.sites) || []).filter(s => s && !s.nonPhysique);
  // (ADRIA, 23/12, « renomme aussi la tuile de l'accueil en VLAN ») des réseaux qui s'appellent tous « VLAN … » sont ceux d'un même
  // bâtiment : on dit VLAN, pas sites (la même règle que la télé, tele.js)
  const tousVlan = (l) => l.length > 0 && l.every(x => /^vlan\b/i.test(String((x && (x.nom || x.site)) || '')));
  /* (lot 290) le nom de site sous lequel compter une alerte : celui du site physique dont le réseau fait partie
     (partieDe : la téléphonie de la DG compte sur la DG), sinon le sien ; '' pour un réseau à part, hors des sites */
  const versSitePhysique = (etat) => {
    const tous = (etat && etat.inventaire && etat.inventaire.sites) || [], m = new Map();
    for (const s of tous) {
      if (!s || !s.nonPhysique) continue;
      const c = s.partieDe && tous.find(x => x && x.cidr === s.partieDe && !x.nonPhysique);
      m.set(s.nom, c ? c.nom : '');
    }
    return (nom) => (m.has(nom) ? m.get(nom) : nom);
  };

  /* L'état de chaque site : le pire de ses alertes en attente. */
  function etatsSites(etat) {
    const parNom = new Map(), vers = versSitePhysique(etat);
    for (const a of vives(etat)) {
      const nomS = vers(a.cibleSite);
      if (!nomS) continue;
      const g = a.gravite === 'critique' ? 'critique' : 'alerte';
      const p = parNom.get(nomS) || { etat: 'ok', alertes: [] };
      if (RANG[g] > RANG[p.etat]) p.etat = g;
      p.alertes.push(a);
      parNom.set(nomS, p);
    }
    return sitesPhysiques(etat).map(s => {
      const p = parNom.get(s.nom);
      return { site: s, etat: p ? p.etat : 'ok', alertes: p ? p.alertes : [] };
    });
  }

  /* L'anneau d'un bilan : un segment par état, un fin interstice entre eux,
     le total au centre. n = { ok, alerte, critique }. */
  function anneau(boite, n, unite, pluriel) {
    const total = n.ok + n.alerte + n.critique, cle = [n.ok, n.alerte, n.critique, unite].join('/');
    if (boite._cle === cle) return;
    boite._cle = cle;
    boite.textContent = '';
    const C = 2 * Math.PI * 52;
    const svg = svgEl('svg', { viewBox: '0 0 132 132', role: 'img', 'aria-label': total + ' ' + (total > 1 ? pluriel : unite) + ' : ' + n.ok + ' en ordre, ' + n.alerte + ' à surveiller, ' + n.critique + ' critiques' });
    svg.append(svgEl('circle', { class: 'ba-fond', cx: 66, cy: 66, r: 52 }));
    const parts = ['ok', 'alerte', 'critique'].filter(k => n[k]);
    const ecart = parts.length > 1 ? 3 : 0;
    let deja = 0;
    for (const k of parts) {
      const lg = n[k] / (total || 1) * C;
      svg.append(svgEl('circle', { class: 'ba-' + k, cx: 66, cy: 66, r: 52, 'stroke-dasharray': Math.max(0.6, lg - ecart).toFixed(1) + ' ' + C.toFixed(1), 'stroke-dashoffset': (-deja).toFixed(1), transform: 'rotate(-90 66 66)' }));
      deja += lg;
    }
    const c = el('div', 'ba-centre');
    // (lot 130, « dans le rond 290 en gros / 300 total, et pour tous ») ce qui est en ordre, en gros, sur le total : la vue
    // d'ensemble montre .ba-bon et .ba-sur ; la télé, qui emprunte les mêmes anneaux, garde le total seul (.ba-n).
    // (PAS « ba-ok » : c'est déjà la classe de l'arc vert, dans le SVG)
    c.append(el('span', 'ba-n', nb(total)), el('span', 'ba-bon', nb(n.ok)), el('span', 'ba-sur', '/ ' + nb(total)), el('span', 'ba-l', total > 1 ? pluriel : unite));
    boite.append(svg, c);
  }
  // titre d'un bilan : son état, son glyphe, et une taille qui le tient sur une ligne
  // (largeur estimée à 0,49 cadratin par signe en Inter gras, mesurée le 30/10)
  /* (lot 107) Le titre d'une tuile de l'accueil, en court : la tuile dit déjà de quoi elle parle (« SERVEURS ») —
     « 5 serveurs à surveiller » y tenait sur deux lignes et « 1 en erreur d'adoption » s'y coupait en « 1 en » /
     « erreur d'adoption ». Le titre long reste pour la télé (mêmes cartes, déplacées) et la phrase du haut. */
  const COURT_TUILE = [
    [/^Tous les (?:sites|VLAN) sont reliés$/, () => 'Tous reliés'],
    [/^(\d+) (?:sites|VLAN) coupés$/, (m) => m[1] + ' coupés'], [/^(?:Site|VLAN) coupé$/, () => '1 coupé'],
    [/^(\d+) switchs importants injoignables$/, (m) => m[1] + ' switchs injoignables'], [/^Switch important injoignable$/, () => '1 switch injoignable'],
    [/^(\d+) serveurs (à surveiller|en difficulté)$/, (m) => m[1] + ' ' + m[2]], [/^Serveur (à surveiller|en difficulté)$/, (m) => '1 ' + m[1]],
    [/^(Serveurs|Conteneurs) en ordre$/, () => 'En ordre'],
    [/^(\d+) en erreur d’adoption$/, (m) => m[1] + ' erreur' + (+m[1] > 1 ? 's' : '') + ' d’adoption'],
    [/^(\d+) conteneurs (tombés|à surveiller)$/, (m) => m[1] + ' ' + m[2]], [/^Conteneur (tombé|à surveiller)$/, (m) => '1 ' + m[1]],
  ];
  function titreBilan(carte, etatB, texte) {
    carte.dataset.etat = etatB;
    carte.style.setProperty('--titre-em', (texte.length * 0.49).toFixed(2));
    carte.querySelector('.bi-glyphe').textContent = etatB === 'ok' ? '✓' : (etatB === 'critique' ? '✕' : '!');
    const regle = COURT_TUILE.find(([re]) => re.test(texte));
    const court = (regle ? regle[1](texte.match(regle[0])) : texte).replace(/^(\d+) /, '$1\u00a0');
    const e = carte.querySelector('.bi-etat');
    if (e.dataset.long === texte && e.dataset.court === court) return;
    e.dataset.long = texte; e.dataset.court = court;
    e.textContent = '';
    e.append(el('span', 'be-long', texte), el('span', 'be-court', court));
  }
  const plur = (n, s, p) => n + ' ' + (n > 1 ? (p || s + 's') : s);
  // (lot 107) la raison d'une alerte en quelques mots, pour une étiquette de la carte : sa première proposition
  const raisonCourteCarte = (r) => {
    let s = String(r || '').replace(/\s*\(.*$/, '').replace(/\s+depuis (le |l’|l')?\d.*$/i, '').split(/,\s|\s:\s|\s[—–]\s|\.\s/)[0].trim();
    if (s.length > 40) s = s.slice(0, 40).replace(/\s+\S*$/, '') + '…';
    return s;
  };
  const recentDe = (alertes) => alertes.slice().sort((a, b) => new Date(b.depuis) - new Date(a.depuis))[0];
  function ligneRecent(carte, a) {
    const p = carte.querySelector('.bi-recent');
    if (!a) { p.hidden = true; return; }
    p.hidden = false;
    if (document.documentElement.classList.contains('mode-tele')) {
      // au mur, moins de mots (03/11) : le site, le nom court (pas l'adresse),
      // la cause sans sa parenthèse ni son détail
      const n0 = String(a.cibleNom || '').split(' · ')[0];
      const qui = [a.cibleSite || a.site, /^\d+\.\d+\.\d+\.\d+$/.test(n0) ? '' : n0.split('.')[0]].filter(Boolean).join(', ');
      const quoi = String(a.raison || '').replace(/\s*\((?:[^()]|\([^()]*\))*\)/g, '').replace(/\s+—.*$/, '');
      p.textContent = 'Le plus récent : ' + qui + ' — ' + quoi + ', ' + depuis(a.depuis);
      return;
    }
    p.textContent = 'Le plus récent : ' + [a.cibleSite || a.site, a.cibleNom || a.cible].filter(Boolean).join(', ') + ' — ' + a.raison + ', ' + depuis(a.depuis);
  }
  function lignePrises(carte, n) {
    const s = carte.querySelector('.bi-acq');
    s.hidden = !n; s.textContent = n ? plur(n, 'prise') + ' en charge' : '';
  }

  /* ----------------------------------------------- bilan des SITES ------
     Un site est COUPÉ quand son routeur ne répond plus (ou que Phare a
     conclu « Site … coupé ») ; sa liaison est DÉGRADÉE quand elle perd des
     paquets, que sa latence ou sa gigue dérive, ou qu'elle bascule. Les
     coupures prises en charge restent comptées — un site coupé l'est encore —
     mais le titre ne crie plus. Un switch important qui ne répond plus (le
     principal du site, ou un qui dessert des bornes : 05/11) compte aussi : le
     site répond, mais une partie ne passe plus. */
  function rendreBilanSites(etat) {
    const carte = $a('#bilanSites'); if (!carte) return;
    const sites = sitesPhysiques(etat), vers = versSitePhysique(etat);
    const vl = tousVlan(sites), nomT = vl ? 'VLAN' : 'Sites et liaisons', lib = carte.querySelector('.bi-lib');
    if (lib && lib.lastChild && lib.lastChild.nodeType === 3 && lib.lastChild.textContent !== nomT) { lib.lastChild.textContent = nomT; RONDS_ORIGINE[0][2] = nomT; }
    const parSite = new Map();
    for (const a of (etat.alertes || [])) {
      if (a.silence) continue;
      // (lots 289-290) un routeur 4G de secours n'est pas un site coupé ; la téléphonie de la DG compte sur la DG
      const nomV = a.site || a.cibleSite;
      if (nomV && !vers(nomV)) continue;
      const routeur = a.cibleType === 'Routeur';
      const coupe = (a.type === 'injoignable' && routeur) || /^Site .+ coupé/.test(String(a.raison || ''));
      const muet = !coupe && a.important && a.type === 'injoignable';
      const degrade = routeur && /^(lien-|instable)/.test(String(a.type || ''));
      if (!coupe && !muet && !degrade) continue;
      const nom = (nomV && vers(nomV)) || a.cibleNom || a.cible;
      const e = parSite.get(nom) || { coupe: false, muets: 0, degrade: false, prise: true, alertes: [] };
      if (coupe) e.coupe = true; else if (muet) e.muets++; else e.degrade = true;
      if (!a.acquitte) e.prise = false;
      e.alertes.push(a);
      parSite.set(nom, e);
    }
    const coupes = [...parSite].filter(([, e]) => e.coupe);
    const muets = [...parSite].filter(([, e]) => !e.coupe && e.muets);
    const degrades = [...parSite].filter(([, e]) => !e.coupe && !e.muets && e.degrade);
    const nonPris = coupes.filter(([, e]) => !e.prise), muetsNonPris = muets.filter(([, e]) => !e.prise);
    const nSw = (l) => l.reduce((t, [, e]) => t + e.muets, 0);
    const total = Math.max(sites.length, parSite.size);
    anneau($a('#biAnneauSites'), { ok: Math.max(0, total - coupes.length - muets.length - degrades.length), alerte: degrades.length, critique: coupes.length + muets.length }, vl ? 'VLAN' : 'site', vl ? 'VLAN' : 'sites');

    let etatB = 'ok', titre = vl ? 'Tous les VLAN sont reliés' : 'Tous les sites sont reliés';
    if (nonPris.length) { etatB = 'critique'; titre = nonPris.length > 1 ? nonPris.length + (vl ? ' VLAN coupés' : ' sites coupés') : (vl ? 'VLAN coupé' : 'Site coupé'); }
    else if (muetsNonPris.length) { etatB = 'critique'; titre = nSw(muetsNonPris) > 1 ? nSw(muetsNonPris) + ' switchs importants injoignables' : 'Switch important injoignable'; }
    else if (coupes.length) { etatB = 'alerte'; titre = coupes.length > 1 ? coupes.length + ' coupures prises en charge' : 'Coupure prise en charge'; }
    else if (muets.length) { etatB = 'alerte'; titre = nSw(muets) > 1 ? nSw(muets) + ' pannes de switch prises en charge' : 'Panne de switch prise en charge'; }
    else if (degrades.length) { etatB = 'alerte'; titre = degrades.length > 1 ? degrades.length + ' liaisons dégradées' : 'Liaison dégradée'; }
    titreBilan(carte, etatB, titre);

    const bouts = [plur(total - coupes.length - muets.length - degrades.length, vl ? 'VLAN relié' : 'site relié', vl ? 'VLAN reliés' : 'sites reliés')];
    const noms = (l) => l.map(([n]) => n).slice(0, 3).join(', ') + (l.length > 3 ? '…' : '');
    if (coupes.length) bouts.push(plur(coupes.length, 'coupé') + ' : ' + noms(coupes));
    if (muets.length) bouts.push(plur(nSw(muets), 'switch important injoignable', 'switchs importants injoignables') + ' : ' + noms(muets));
    if (degrades.length) bouts.push(plur(degrades.length, 'liaison dégradée', 'liaisons dégradées') + ' : ' + noms(degrades));
    const phrase = bouts.join(' · ');
    carte.querySelector('.bi-resume').textContent = /[….]$/.test(phrase) ? phrase : phrase + '.';
    carte.title = phrase;

    // disponibilité des liaisons sur 30 jours, et la plus basse
    const pd = carte.querySelector('.bi-dispo');
    const li = dispo && dispo.liaisons;
    // seulement les sites encore dans l'inventaire : un site fermé garde son
    // historique trente jours, il ne doit plus peser sur la moyenne
    const cidrs = new Set(sites.map(x => x.cidr));
    const lsi = ((li && li.sites) || []).filter(x => cidrs.has(x.cle));
    if (lsi.length) {
      const moy = lsi.reduce((t, x) => t + x.disponibilite, 0) / lsi.length;
      pd.hidden = false; pd.textContent = '';
      const s = dispo.seuils || { ok: 99.9, alerte: 99 };
      const v = el('strong', null, fmtPct(moy)); v.dataset.niveau = niveauDispo(moy, s);
      // espaces insécables devant les deux-points : un « : » ne commence jamais une ligne
      // (au mur, quand il y a des alertes à montrer, la forme courte : tele.css)
      pd.append(el('span', 'bi-dispo-lib', 'Disponibilité des liaisons sur 30 jours\u00a0: '), el('span', 'bi-dispo-court', 'Liaisons sur 30 j\u00a0: '), v);
      const pire = lsi.slice().sort((a, b) => a.disponibilite - b.disponibilite)[0];
      if (pire && pire.disponibilite < s.ok) pd.append(el('span', 'bi-pire', ' · la plus basse\u00a0: ' + pire.nom + ' ' + fmtPct(pire.disponibilite)));
    } else pd.hidden = true;

    const criant = nonPris.length ? nonPris : muetsNonPris;
    ligneRecent(carte, recentDe(criant.length ? criant.flatMap(([, e]) => e.alertes) : [...parSite.values()].flatMap(e => e.alertes)));
    lignePrises(carte, coupes.length - nonPris.length + muets.length - muetsNonPris.length);
    // pour la phrase d'état de la vue d'ensemble : l'état, le titre, et qui est concerné
    const concernes = nonPris.length ? nonPris : (muetsNonPris.length ? muetsNonPris : (coupes.length ? coupes : (muets.length ? muets : degrades)));
    bilans.sites = { etat: etatB, titre, qui: noms(concernes).replace(/…$/, '') + (concernes.length > 3 ? '…' : '') };
  }
  const bilans = { sites: null, serveurs: null, conteneurs: null };

  /* --------------------------------------------- bilan des SERVEURS -----
     Disque, mémoire, processeur, compteurs, services arrêtés, certificats,
     système hors support, et les contrôles d'infrastructure (DNS, annuaire,
     hyperviseurs, sauvegarde) : tout ce qui touche un serveur, sauf les
     liaisons des sites, qui ont leur bilan. */
  // (ADRIA, 09/12) sans « NAS / stockage » : un NAS n'est pas un serveur, il a son rond (famille NAS)
  const TYPES_SERVEUR = new Set(['Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur', 'Serveur web', 'Hote Linux / SSH']);
  const FAMILLES_SERVEUR = [
    [/^injoignable$|^instable$/, 'injoignable', 'injoignables'],
    [/^disque/, 'disque presque plein', 'disques presque pleins'],
    [/^ram$/, 'mémoire saturée', 'mémoires saturées'],
    [/^cpu$/, 'processeur chargé', 'processeurs chargés'],
    [/^service-/, 'service arrêté', 'services arrêtés'],
    [/^page-web$/, 'page web injoignable', 'pages web injoignables'],   // (lot 280)
    [/^compteur-/, 'compteur au seuil', 'compteurs au seuil'],
    [/certificat|CERT/i, 'certificat à renouveler', 'certificats à renouveler'],
    [/^hors-support$/, 'système hors support', 'systèmes hors support'],
    [/^metriques$/, 'mesure perdue', 'mesures perdues'],
  ];
  // une adresse dans un sous-réseau (CIDR) : les serveurs de production sont en 254 et 253
  const ipNum = (ip) => String(ip).split('.').reduce((n, o) => n * 256 + (+o), 0);
  function dansCidr(ip, cidr) {
    const [base, l] = String(cidr).split('/'); const lg = +l;
    if (!/^\d+\.\d+\.\d+\.\d+$/.test(String(ip)) || isNaN(lg)) return false;
    const masque = lg === 0 ? 0 : Math.pow(2, 32) - Math.pow(2, 32 - lg);
    return Math.floor(ipNum(ip) / Math.pow(2, 32 - lg)) === Math.floor(ipNum(base) / Math.pow(2, 32 - lg)) && masque >= 0;
  }
  function rendreBilanServeurs(etat) {
    const carte = $a('#bilanServeurs'); if (!carte) return;
    const zones = etat.zonesServeurs || [], ailleurs = new Set(etat.serveursHorsZones || []);
    // dans les sous-réseaux de production, ou serveur du référentiel situé ailleurs
    const enZone = (ip) => !zones.length || zones.some(z => dansCidr(ip, z)) || ailleurs.has(String(ip));
    // les serveurs, ce sont ceux des sous-réseaux de production ; plus les contrôles
    // d'infrastructure (DNS, annuaire, hyperviseurs, sauvegarde), sauf les liaisons
    // (les datacenters et les autocoms ont leur tuile et leur ligne à eux, 12/11)
    // (16/11) les conteneurs Docker ont leur tuile : un conteneur tombé n'est pas « un serveur en difficulté »
    const al = (etat.alertes || []).filter(a => !a.silence && !/^infra-(DOCKER|VERSION)/.test(String(a.type || ''))   /* (ADRIA) les versions des conteneurs ont aussi leur place dans le rond Docker */ && ((TYPES_SERVEUR.has(a.cibleType) && enZone(a.cible)) || (/^infra-/.test(String(a.type || '')) && !/^infra-(LIAISONS-SITES$|DC-|TEL-|SVC-)/.test(String(a.type)))));
    const vivesS = al.filter(a => !a.acquitte);
    // l'état de chaque serveur : sa pire alerte en attente
    // (ADRIA, 09/12) une alerte d'une autre adresse du même serveur compte pour lui (etat.serveursAlias : adresse -> principale)
    const aliasS = etat.serveursAlias || {};
    const parCible = new Map();
    for (const a of vivesS) {
      const g = a.gravite === 'critique' ? 'critique' : 'alerte';
      const cle = aliasS[a.cible] || a.cible;
      if (!parCible.has(cle) || g === 'critique') parCible.set(cle, g);
    }
    const nCrit = [...parCible.values()].filter(g => g === 'critique').length, nAl = parCible.size - nCrit;
    const total = Math.max((etat.machines && etat.machines.serveursSurveilles) || 0, parCible.size);
    anneau($a('#biAnneauServeurs'), { ok: Math.max(0, total - parCible.size), alerte: nAl, critique: nCrit }, 'serveur', 'serveurs');

    let etatB = 'ok', titre = 'Serveurs en ordre';
    if (nCrit) { etatB = 'critique'; titre = nCrit > 1 ? nCrit + ' serveurs en difficulté' : 'Serveur en difficulté'; }
    else if (nAl) { etatB = 'alerte'; titre = nAl > 1 ? nAl + ' serveurs à surveiller' : 'Serveur à surveiller'; }
    titreBilan(carte, etatB, titre);

    // ce qui ne va pas, par nature
    // (lot 209, « 1 autre alerte, 40 fois… ») UNE famille « autres alertes » : le tableau de secours était refait à chaque
    // alerte, si bien que chacune comptait à part
    const compte = new Map(), AUTRE = [null, 'autre alerte', 'autres alertes'];
    for (const a of vivesS) {
      const f = FAMILLES_SERVEUR.find(([re]) => re.test(String(a.type || ''))) || AUTRE;
      compte.set(f, (compte.get(f) || 0) + 1);
    }
    const bouts = [...compte].sort((a, b) => b[1] - a[1]).map(([f, n]) => n + ' ' + (n > 1 ? f[2] : f[1]));
    carte.querySelector('.bi-resume').textContent = total
      ? (bouts.length ? bouts.join(' · ') + '.' : plur(total, 'serveur surveillé', 'serveurs surveillés') + ', aucun en alerte.')
      : 'Aucun serveur sous surveillance.';
    carte.title = carte.querySelector('.bi-resume').textContent;
    ligneRecent(carte, recentDe(vivesS));
    lignePrises(carte, al.length - vivesS.length);
    bilans.serveurs = { etat: etatB, titre, qui: '' };
  }
  const btSitesVoir = $a('#bilanSitesVoir'), btServVoir = $a('#bilanServeursVoir');
  if (btSitesVoir) btSitesVoir.onclick = () => appel('basculerVue', 'carte');
  if (btServVoir) btServVoir.onclick = () => appel('basculerVue', 'alertes');

  /* Le nombre d'alertes en attente, dans le menu, depuis n'importe quelle vue. */
  /* (lot 107) le MÊME compte que « À traiter » sur l'accueil et que la phrase du haut : les alertes de fond (un
     système hors support, de longue date) n'y entrent plus — le menu disait 8, l'accueil 5 ; la bulle dit le reste */
  function rendreBadge(etat) {
    const tout = vives(etat), v = tout.filter(a => !a.fond), fond = tout.length - v.length, cr = v.filter(a => a.gravite === 'critique').length;
    const b = $a('#badgeAlertes');
    if (b) {
      b.hidden = !v.length; b.textContent = v.length; b.dataset.niveau = cr ? 'critique' : 'alerte';
      b.title = plur(v.length, 'alerte', 'alertes') + ' à traiter' + (fond ? ' · ' + plur(fond, 'alerte', 'alertes') + ' de fond, dans la liste' : '');
    }
  }

  /* ------------------------------------------- les tuiles du moment (12/11) --
     À côté des bilans des sites et des serveurs : les bornes Wi-Fi, les switchs
     UniFi et les conteneurs Docker, chacun son anneau. Une tuile dit un fait en
     gros, le détail en petit, et mène à la liste qu'elle résume. */

  /* Les bornes et les switchs UniFi ADOPTÉS qui répondent au contrôleur, lu
     toutes les deux minutes : un bilan chacun, avec le MÊME anneau que les sites
     et les serveurs (12/11 — il les voulait séparés, puis « un seul rond, comme
     sur les sites ») : vert ce qui est en ligne, rouge ce qui est hors ligne,
     orange l'appareil adopté que le contrôleur ne gère plus (erreur d'adoption).
     Les hors ligne sont nommés AVEC leur site — un switch jamais renommé
     s'appelle comme son modèle — et s'ils fonctionnent encore.
     (lot 266, « toutes les bornes et tous les switchs que j'ai, plutôt que les UniFi ») et avec eux ceux des autres
     marques (HP, Aruba, Aerohive…), que Phare suit lui-même : etat.parcAutres. */
  function rendreTuilesUnifi(etat) {
    const u = etat.unifi || {}, horsLigne = u.horsLigne || [], parc = etat.parcAutres || {};
    const aRegler = [].concat(u.aRegler || []).filter(Boolean);
    const bilan = (idCarte, idAnneau, enU, totU, typeU, unite, pluriel, fem, libre, cleParc) => {
      const au = parc[cleParc] || {}, en = enU + (+au.enLigne || 0), tot = totU + (+au.total || 0);
      const carte = $a(idCarte); if (!carte) return;
      const resume = carte.querySelector('.bi-resume');
      if ((!u.actif || !u.lu) && !(+au.total)) {
        titreBilan(carte, 'inconnu', '—'); carte.querySelector('.bi-glyphe').textContent = '';
        resume.textContent = !u.actif ? 'Contrôleur UniFi non relié.' : 'Lecture du contrôleur…';
        return;
      }
      const hs = tot - en, regler = aRegler.filter(x => x.typeUnifi === typeU);
      anneau($a(idAnneau), { ok: Math.max(0, en - regler.length), alerte: regler.length, critique: hs }, unite, pluriel);
      let etatB = 'ok', titre = (fem ? 'Toutes' : 'Tous') + ' en ligne';
      if (hs) { etatB = hs / tot > 0.1 ? 'critique' : 'alerte'; titre = hs + ' hors ligne'; }
      else if (regler.length) { etatB = 'alerte'; titre = regler.length + ' en erreur d’adoption'; }
      else if (!tot) titre = 'Aucun' + (fem ? 'e' : '') + ' ' + unite;
      if (u.actif && u.lu && !u.ok && etatB === 'ok') etatB = 'alerte';
      titreBilan(carte, etatB, titre);
      const nomme = (x) => (x.nom || x.mac || x.ip) + (x.site ? ' (' + x.site + ')' : '');
      const hl = horsLigne.filter(h => h.typeUnifi === typeU).concat(Array.isArray(au.horsLigne) ? au.horsLigne : []);
      // (lot 107) des hors ligne, d'abord leurs noms, groupés par site (« AP1901, AP1903 (Siege Administrateur) ») : le
      // titre dit déjà combien, l'anneau sur combien — la tuile coupait la phrase avant les noms
      const bouts = hl.length ? [] : [en + ' sur ' + tot + ' en ligne'];
      if (hl.length) {
        const parSite = new Map();
        for (const h of hl.slice(0, 4)) {
          const k = h.site || ''; if (!parSite.has(k)) parSite.set(k, []);
          parSite.get(k).push((h.nom || h.mac || h.ip) + (h.derriere || h.repond ? ', qui fonctionne encore' : ''));
        }
        bouts.push('Hors ligne\u00a0: ' + [...parSite].map(([s, ns]) => ns.join(', ') + (s ? ' (' + s + ')' : '')).join(' ; ') + (hl.length > 4 ? '…' : ''));
      }
      if (libre) bouts.push(libre);
      if (regler.length && hs) bouts.push(regler.length + ' en erreur d’adoption');
      if (regler.length) bouts.push((hs ? '' : 'à régler\u00a0: ') + regler.slice(0, 2).map(nomme).join(' ; '));
      if (u.actif && u.lu && !u.ok) bouts.unshift('contrôleur UniFi injoignable, chiffres de la dernière lecture');
      const phrase = bouts.join(' · ') + '.';
      if (resume.textContent !== phrase) resume.textContent = phrase;
      const anc = +au.anciens || 0;
      carte.title = phrase + (+au.total ? '\n' + totU + ' UniFi, ' + au.total + ' d’une autre marque.' : '') + (anc ? '\n' + anc + ' ancien' + (fem ? 'ne' : '') + (anc > 1 ? 's' : '') + ', muet' + (fem ? 'te' : '') + (anc > 1 ? 's' : '') + ' depuis plus d’une semaine : sans doute retiré' + (fem ? 'e' : '') + (anc > 1 ? 's' : '') + ', pas compté' + (fem ? 'e' : '') + (anc > 1 ? 's' : '') + '.' : '');
    };
    const cl = +u.clientsWifi || 0;
    bilan('#bilanBornes', '#biAnneauBornes', +u.bornesEnLigne || 0, +u.bornesTotal || 0, 'uap', 'borne', 'bornes', true, nb(cl) + ' appareil' + (cl > 1 ? 's' : '') + ' connecté' + (cl > 1 ? 's' : ''), 'bornes');
    bilan('#bilanSwitchs', '#biAnneauSwitchs', +u.switchsEnLigne || 0, +u.switchsTotal || 0, 'usw', 'switch', 'switchs', false, '', 'switchs');
  }
  /* Les datacenters n'ont plus de tuile en haut (12/11, sa demande) : ils se
     lisent dans la santé de l'infrastructure et sur la carte. La phrase d'état,
     elle, dit toujours une bascule ou un nœud muet : leur état, d'après leurs
     deux contrôles (DC-…). */
  const courtDc = (nom, tous) => {
    const mots = tous.map(n => String(n).split(/\s+/)); let k = 0;
    while (mots.length > 1 && mots[0][k] && mots.every(m => m.length > k + 1 && m[k] === mots[0][k])) k++;
    return String(nom).split(/\s+/).slice(k).join(' ');
  };
  function etatDatacenters(etat) {
    const dcs = etat.datacenters || [];
    if (!dcs.length) { bilans.dc = null; return; }
    const noms = dcs.map(d => d.nom), court = (d) => courtDc(d.nom, noms);
    const cs = (etat.controles || []).filter(c => /^DC-/.test(String(c.id || '')));
    const pire = cs.some(c => c.etat === 'critique') ? 'critique' : (cs.some(c => c.etat === 'alerte') ? 'alerte' : 'ok');
    if (pire === 'ok') { bilans.dc = { etat: 'ok', titre: '', qui: '' }; return; }
    const c = cs.find(x => x.etat === pire) || {}, dc = dcs.find(d => 'DC-' + d.cle === c.id) || dcs[0], porteur = dcs.find(d => d.porteTrafic);
    bilans.dc = { etat: pire, qui: '', titre: /^Bascule/.test(String(c.raison || '')) ? 'Bascule sur ' + (porteur ? court(porteur) : 'le secours')
      : (pire === 'critique' ? 'Les deux datacenters muets' : 'Datacenter ' + court(dc) + ' : nœud muet') };
  }
  /* Les CONTENEURS Docker du serveur qui héberge Phare (lot 75, Conteneurs.ps1), à la place de « Depuis
     24 heures » (16/11, sa demande) : le MÊME anneau que les bornes et les switchs — vert en marche,
     orange à surveiller (défaillant, en boucle, en pause, disparu), rouge tombé (vu en marche puis arrêté).
     Un conteneur arrêté que Phare n'a jamais vu en marche n'est pas compté dans l'anneau : il est dit à
     part (« arrêté : intranet-api-old »). Le niveau de chacun vient d'app.js (niveauConteneur), le même
     que sur la fiche. Un clic ouvre la fiche du serveur. */
  const TEXTE_CONTENEUR = { exited: 'arrêté', dead: 'mort', created: 'jamais démarré', restarting: 'redémarre en boucle', paused: 'en pause' };
  function rendreBilanConteneurs(etat) {
    const carte = $a('#bilanConteneurs'); if (!carte) return;
    const resume = carte.querySelector('.bi-resume');
    const dk = etat.conteneurs, ip = dk ? String(dk.ip || '') : '';
    const dec = (etat.alertes || []).filter(a => /^infra-DOCKER/.test(String(a.type || '')) && !a.silence);
    const alListe = dec.find(a => a.type === 'infra-DOCKERliste');
    const ecrire = (phrase) => { if (resume.textContent !== phrase) resume.textContent = phrase; carte.title = phrase; };
    // sans liste, pas de rond (comme un contrôleur UniFi non relié) : un « 0 » laisserait croire à zéro conteneur
    const vide = (etatB, titre, phrase) => { const r = $a('#biAnneauConteneurs'); r.textContent = ''; r._cle = ''; titreBilan(carte, etatB, titre); if (etatB === 'inconnu') carte.querySelector('.bi-glyphe').textContent = ''; ecrire(phrase); bilans.conteneurs = etatB === 'inconnu' ? null : { etat: etatB, titre, qui: '' }; };
    if (!dk || !Array.isArray(dk.liste)) {
      if (alListe) vide('alerte', 'Liste illisible', String(alListe.raison || 'La liste des conteneurs est illisible.'));
      else vide('inconnu', '—', 'Aucune liste de conteneurs reçue du serveur.');
      return;
    }
    const alParType = {};
    for (const a of dec) if (String(a.cible) === ip) alParType[a.type] = a.gravite;
    const n = { ok: 0, alerte: 0, critique: 0 }, problemes = [], arretes = [], noms = new Set();
    for (const c of dk.liste) {
      noms.add(String(c.nom));
      const niv = appel('niveauConteneur', c, alParType) || 'ok';
      if (niv === 'neutre') { arretes.push(c.nom); continue; }
      n[niv]++;
      if (niv !== 'ok') problemes.push({ niv, texte: c.nom + ' ' + (c.etat === 'running' ? 'défaillant' : (TEXTE_CONTENEUR[c.etat] || c.etat)) });
    }
    // ceux que Phare a vus en marche et que la liste ne contient plus : une alerte, plus de ligne
    for (const a of dec) {
      if (String(a.cible) !== ip || a.type === 'infra-DOCKERliste') continue;
      const nom = String(a.cibleNom || '').replace(/^Conteneur\s+/, '');
      if (!nom || noms.has(nom)) continue;
      const niv = a.gravite === 'critique' ? 'critique' : 'alerte';
      n[niv]++; problemes.push({ niv, texte: nom + ' a disparu', disparu: true, nom });
    }
    anneau($a('#biAnneauConteneurs'), n, 'conteneur', 'conteneurs');
    problemes.sort((a, b) => RANG[b.niv] - RANG[a.niv]);
    let etatB = 'ok', titre = 'Conteneurs en ordre';
    if (n.critique) { etatB = 'critique'; titre = n.critique > 1 ? n.critique + ' conteneurs tombés' : 'Conteneur tombé'; }
    else if (n.alerte) { etatB = 'alerte'; titre = n.alerte > 1 ? n.alerte + ' conteneurs à surveiller' : 'Conteneur à surveiller'; }
    else if (alListe) { etatB = 'alerte'; titre = 'Liste non à jour'; }
    titreBilan(carte, etatB, titre);
    bilans.conteneurs = { etat: etatB, titre, qui: '' };   // la phrase d'état du haut le dit aussi, comme les sites et les serveurs
    const bouts = [];
    if (problemes.length) bouts.push(problemes.slice(0, 3).map(p => p.texte).join(' · ') + (problemes.length > 3 ? '…' : ''));
    else bouts.push(n.ok + ' en marche');
    if (alListe) bouts.push(String(alListe.raison || 'liste non à jour').replace(/\s*:.*$/, ''));
    if (arretes.length) bouts.push('arrêté' + (arretes.length > 1 ? 's' : '') + ' : ' + arretes.slice(0, 2).join(', ') + (arretes.length > 2 ? '…' : ''));
    // (lot 118) une version plus suivie, ou visée par un avis, dans un conteneur : dite, sans changer l'anneau (c'est l'état)
    if (dk.versions && dk.versions.nRisque) bouts.push(dk.versions.nRisque + (dk.versions.nRisque > 1 ? ' versions à risque' : ' version à risque'));
    ecrire(bouts.join(' · ') + '.');
    // (ADRIA, modification locale, « où je peux oublier ces conteneurs ? ») un conteneur supprimé exprès : un bouton par
    // conteneur disparu pour l'oublier — Phare ne le signale plus
    const disparusN = problemes.filter(p => p.disparu).map(p => p.nom);
    let zoneO = carte.querySelector('.bi-oublier');
    if (!disparusN.length) { if (zoneO) zoneO.remove(); return; }
    // (ADRIA, 16/12, « ça n'a pas l'air de fonctionner ») au-dessus du bouton invisible « Voir les conteneurs », étiré sur toute la
    // tuile (.bi-bouton, inset: 0) : sans z-index, le clic sur « Oublier » ouvrait la liste des conteneurs
    if (!zoneO) { zoneO = document.createElement('div'); zoneO.className = 'bi-oublier'; zoneO.style.cssText = 'margin-top:6px;display:flex;flex-wrap:wrap;gap:6px;position:relative;z-index:2'; resume.after(zoneO); }
    const cleO = disparusN.join('|'); if (zoneO._cle === cleO) return;
    zoneO._cle = cleO; zoneO.textContent = '';
    for (const nom of disparusN) {
      const b = document.createElement('button'); b.type = 'button'; b.textContent = 'Oublier ' + nom;
      b.title = 'Ce conteneur a été supprimé exprès : Phare ne le signalera plus';
      b.style.cssText = 'font:inherit;font-size:12px;padding:2px 8px;border-radius:6px;border:1px solid currentColor;background:transparent;color:inherit;cursor:pointer;opacity:.85';
      b.addEventListener('click', (e) => {
        e.stopPropagation(); e.preventDefault(); b.disabled = true; b.textContent = 'Oubli de ' + nom + '…';
        Promise.resolve(appel('envoyerCommande', { type: 'oublier-conteneur', nom })).then((ok) => { if (ok === false) { b.disabled = false; b.textContent = 'Oublier ' + nom; } });
      });
      zoneO.append(b);
    }
  }

  /* La situation en une phrase : ce qui ne va pas, le plus grave d'abord ; à
     défaut, que tout est en ordre et ce qui reste suivi sans urgence. */
  function rendrePhrase(etat) {
    const p = $a('#vePhrase'); if (!p) return;
    const urgentes = vives(etat).filter(a => !a.fond);
    const crit = urgentes.filter(a => a.gravite === 'critique').length;
    const parts = [];
    for (const b of [bilans.sites, bilans.dc, bilans.serveurs, bilans.conteneurs]) {
      if (b && b.etat !== 'ok') parts.push({ etat: b.etat, texte: b.titre + (b.qui ? ' (' + b.qui + ')' : '') });
    }
    if (urgentes.length) parts.push({ etat: crit ? 'critique' : 'alerte', texte: urgentes.length + (urgentes.length > 1 ? ' alertes à traiter' : ' alerte à traiter') });
    parts.sort((a, b) => RANG[b.etat] - RANG[a.etat]);
    const etatP = parts.length ? parts[0].etat : 'ok';
    let texte;
    if (parts.length) texte = parts.map(x => x.texte).join(' · ');
    else {
      const fond = vives(etat).filter(a => a.fond).length, pris = (etat.alertes || []).filter(a => a.acquitte).length;
      texte = 'Tout est en ordre' + (fond || pris ? ' — ' + [fond ? plur(fond, 'alerte') + ' de fond' : '', pris ? plur(pris, 'prise') + ' en charge' : ''].filter(Boolean).join(', ') : '');
    }
    const cle = etatP + '|' + texte;
    if (p._cle === cle) return;
    p._cle = cle;
    p.dataset.etat = etatP;
    p.querySelector('.ve-ph-g').textContent = GLYPHE[etatP];
    p.querySelector('.ve-ph-t').textContent = texte;
  }

  /* ---------------------------------------------------- échéances (12/11) ---
     Ce qui arrive, daté, sur une frise de douze mois : le disque qui sera plein
     (prévision d'après son historique), les postes dont le système perd ses
     correctifs, les certificats qui expirent. Ce qui est déjà dépassé — les
     certificats expirés, les systèmes hors support — est dit en tête, une fois.
     Chaque repère de la frise porte le numéro de sa ligne : la couleur ne dit
     que l'urgence. */
  const HORIZON_J = 365;
  const MOIS_COURTS = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
  const dansCombien = (j) => j < 1 ? 'aujourd’hui' : (j < 60 ? 'dans ' + Math.round(j) + ' j' : 'dans ' + Math.round(j / 30.44) + ' mois');
  function rendreEcheances(etat) {
    const box = $a('#veEchCorps'); if (!box) return;
    const now = Date.now(), jour = 86400000;
    const items = [], retard = [];
    for (const p of (etat.previsions || [])) {
      if (!p || p.jours == null) continue;
      const lt = String(p.lettre || ''), lettre = lt ? (lt.endsWith(':') ? lt : lt + ':') : '';
      items.push({ j: Math.max(0, +p.jours), niveau: p.jours <= 7 ? 'critique' : (p.jours <= 30 ? 'alerte' : ''),
        titre: String(p.nom || p.ip).split('.')[0] + ' ' + lettre + ' — disque plein',
        detail: Math.round(+p.actuel || 0) + ' % aujourd’hui, +' + String(p.pente).replace('.', ',') + ' % par jour',
        clic: () => appel('ouvrirMachineIp', p.ip) });
    }
    const conf = etat.conformite || {};
    for (const x of [].concat(conf.bientot || [])) {
      const t = Date.parse(x.fin + 'T12:00:00'); if (isNaN(t)) continue;
      const j = (t - now) / jour;
      items.push({ j, niveau: j <= 30 ? 'critique' : (j <= 90 ? 'alerte' : ''), titre: x.n + ' poste' + (x.n > 1 ? 's' : '') + ' sans correctifs de sécurité',
        detail: x.libelle, clic: () => appel('allerMachines', 'conf-bientot') });
    }
    const nHs = [].concat(conf.horsSupport || []).reduce((t, x) => t + (+x.n || 0), 0);
    if (nHs) retard.push({ texte: nHs + ' poste' + (nHs > 1 ? 's' : '') + ' ou serveur' + (nHs > 1 ? 's' : '') + ' hors support', clic: () => appel('allerMachines', 'conf-support') });
    const certs = (etat.certificats || []).filter(c => c.etat !== 'inconnu' && c.jours != null);
    const expires = certs.filter(c => c.jours < 0);
    if (expires.length) retard.push({ texte: expires.length + ' certificat' + (expires.length > 1 ? 's' : '') + ' expiré' + (expires.length > 1 ? 's' : ''), clic: () => voirCarte('certificats') });
    for (const c of certs.filter(x => x.jours >= 0)) {
      // sa vraie date d'expiration quand on l'a (le nombre de jours est arrondi)
      const tx = c.expire ? Date.parse(c.expire) : NaN, j = isNaN(tx) ? +c.jours : Math.max(0, (tx - now) / jour);
      items.push({ j, niveau: c.jours <= 7 ? 'critique' : (c.jours <= 30 ? 'alerte' : ''), titre: 'Certificat ' + c.libelle + ' — expire', detail: c.sujet ? String(c.sujet).replace(/^CN=/, '') : '', clic: () => voirCarte('certificats') });
    }
    items.sort((a, b) => a.j - b.j);
    const proches = items.filter(x => x.j <= HORIZON_J), loin = items.length - proches.length;
    const cle = JSON.stringify([proches.map(x => [Math.floor(x.j), x.titre, x.niveau]), retard.map(x => x.texte), loin, new Date(now).getMonth()]);
    if (rendreEcheances.cle === cle) return;
    rendreEcheances.cle = cle;
    box.textContent = '';
    $a('#veEchCompte').textContent = proches.length ? '(' + proches.length + ' d’ici un an)' : '';
    if (retard.length) {
      const r = el('p', 'ech-retard');
      r.append(el('span', 'ech-r-lib', 'Déjà dépassé :'));
      for (const x of retard) { const b = el('button', 'ech-r-b', '✕ ' + x.texte); b.type = 'button'; b.onclick = x.clic; r.append(b); }
      box.append(r);
    }
    if (!proches.length) { box.append(el('p', 'sd-attente', 'Aucune échéance datée d’ici un an.')); }
    else {
      // la frise : un repère numéroté par échéance, les mois en dessous
      const frise = el('div', 'ech-frise'); frise.setAttribute('aria-hidden', 'true');
      const piste = el('div', 'ech-piste');
      const d0 = new Date(now), m0 = new Date(d0.getFullYear(), d0.getMonth() + 1, 1);
      for (let k = 0; k < 12; k++) {
        const dm = new Date(m0.getFullYear(), m0.getMonth() + k, 1), pos = (dm - now) / jour / HORIZON_J * 100;
        if (pos > 99) break;
        // (un mois qui commence dans les jours qui viennent : son trait, sans son nom — « aujourd'hui » est là)
        const tk = el('span', 'ech-mois', pos < 9 ? '' : MOIS_COURTS[dm.getMonth()] + (dm.getMonth() === 0 ? ' ' + dm.getFullYear() : '')); tk.style.left = pos + '%';
        piste.append(tk);
      }
      // deux échéances voisines ne se recouvrent pas : la seconde monte d'un rang
      const rangs = [];   // la dernière position (en %) posée sur chaque rang
      proches.forEach((x, i) => {
        const r = el('span', 'ech-repere', String(i + 1)); r.dataset.niveau = x.niveau;
        const pos = Math.max(0, Math.min(100, x.j / HORIZON_J * 100));
        let rang = rangs.findIndex(p => pos - p >= 3.2);
        if (rang < 0) { rang = rangs.length; rangs.push(pos); } else rangs[rang] = pos;
        r.style.left = pos + '%'; r.style.bottom = (3 + rang * 23) + 'px';
        piste.append(r);
      });
      piste.style.height = (26 + (rangs.length - 1) * 23) + 'px';
      frise.append(el('span', 'ech-auj', 'aujourd’hui'), piste);
      box.append(frise);
      const ol = el('ol', 'ech-liste');
      proches.forEach((x, i) => {
        const li = el('li'); li.dataset.niveau = x.niveau;
        const b = el('button', 'ech-ligne'); b.type = 'button'; b.onclick = x.clic;
        const quand = new Date(now + x.j * jour);
        b.append(el('span', 'ech-n', String(i + 1)),
          el('span', 'ech-quand', dansCombien(x.j)),
          el('span', 'ech-date', quand.toLocaleDateString('fr-FR', { day: 'numeric', month: 'short', year: quand.getFullYear() !== d0.getFullYear() ? 'numeric' : undefined })),
          el('span', 'ech-quoi', x.titre));
        if (x.detail) b.append(el('span', 'ech-detail', x.detail));
        li.append(b); ol.append(li);
      });
      box.append(ol);
    }
    if (loin) box.append(el('p', 'ech-loin', loin + ' autre' + (loin > 1 ? 's' : '') + ' échéance' + (loin > 1 ? 's' : '') + ' au-delà d’un an (certificats valides).'));
  }

  /* ----------------------------------------------------- tendance (12/11) ---
     Sur 30 jours : les alertes ouvertes chaque jour (une barre par jour, la
     dernière est aujourd'hui), et les deux disponibilités — celle du parc
     surveillé et celle des liaisons des sites —, chacune sous son vrai nom :
     ce ne sont pas les mêmes chiffres. */
  function rendreTendance() {
    const box = $a('#veTendCorps'); if (!box || !dispo) return;
    const pj = [].concat(dispo.parJour || []), c = dispo.chiffres || {}, s = dispo.seuils || { ok: 99.9, alerte: 99 };
    const li = dispo.liaisons || {};
    const cle = JSON.stringify([pj.map(x => [x.ouverts, x.critiques]), c.disponibilite, li.disponibilite]);
    if (rendreTendance.cle === cle) return;
    rendreTendance.cle = cle;
    box.textContent = '';
    if (pj.length) {
      // en gros, HIER (une journée entière) ; puis la moyenne des 7 derniers jours
      // et celle de la semaine d'avant, dites telles quelles : une flèche en %
      // sur deux fenêtres glissantes retarde de plusieurs jours sur ce qu'on voit
      const som = (l) => l.reduce((t, x) => t + (+x.ouverts || 0), 0);
      const sept = pj.slice(-7), avant = pj.slice(-14, -7), hier = pj.length > 1 ? (+pj[pj.length - 2].ouverts || 0) : null;
      const tete = el('div', 'tb-tete');
      const fmt1 = (x) => (Math.round(x * 10) / 10).toLocaleString('fr-FR');
      tete.append(el('span', 'tb-lib', 'Alertes ouvertes par jour'));
      if (hier != null) tete.append(el('strong', 'tb-val', hier + ' hier'));
      tete.append(el('span', 'tb-sous', 'en moyenne ' + fmt1(som(sept) / 7) + ' par jour sur 7 jours' + (avant.length === 7 ? ', ' + fmt1(som(avant) / 7) + ' la semaine d’avant' : '')));
      box.append(tete);
      const max = Math.max(1, ...pj.map(x => +x.ouverts || 0));
      const barres = el('div', 'tb-barres'); barres.setAttribute('role', 'img');
      barres.setAttribute('aria-label', 'Alertes ouvertes chaque jour depuis 30 jours : ' + som(pj) + ' au total, ' + max + ' au plus en un jour');
      pj.forEach((x, i) => {
        const n = +x.ouverts || 0, cr = +x.critiques || 0, d = new Date(x.jour + 'T12:00:00');
        const b = el('span', 'tb-barre'); if (i === pj.length - 1) b.dataset.auj = '1';
        const f = el('i'); f.style.height = (n ? Math.max(3, n / max * 100) : 0) + '%'; b.append(f);
        b.dataset.bulle = d.toLocaleDateString('fr-FR', { weekday: 'short', day: 'numeric', month: 'short' }) + ' : ' + (n ? n + ' alerte' + (n > 1 ? 's' : '') + (cr ? ', dont ' + cr + ' critique' + (cr > 1 ? 's' : '') : '') : 'aucune alerte');
        if (i > pj.length / 2) b.dataset.cote = 'droite';
        barres.append(b);
      });
      box.append(barres);
      const axe = el('div', 'tb-axe');
      const jourCourt = (iso) => new Date(iso + 'T12:00:00').toLocaleDateString('fr-FR', { day: 'numeric', month: 'short' });
      axe.append(el('span', null, jourCourt(pj[0].jour)), el('span', null, jourCourt(pj[Math.floor(pj.length / 2)].jour)), el('span', null, 'aujourd’hui'));
      box.append(axe);
    }
    // les deux disponibilités, sous leur vrai nom
    const dl = el('div', 'tb-dispos');
    // Le chiffre reste à l'encre du texte : une moyenne sur 30 jours sous son
    // objectif le resterait des semaines — du rouge permanent n'alerte plus. La
    // phrase dit où l'on en est de l'objectif.
    const objectif = (p) => (p == null || isNaN(p)) ? '' : (p >= s.ok ? 'objectif de ' + fmtPct(s.ok) + ' tenu' : 'sous l’objectif de ' + fmtPct(s.ok));
    const ligne = (nom, p, sous) => {
      const b = el('button', 'tb-dispo'); b.type = 'button'; b.onclick = ouvrirHistorique; b.title = 'Ouvrir l’historique des incidents';
      b.append(el('span', 'tb-d-nom', nom), el('strong', 'tb-d-val', fmtPct(p)), el('span', 'tb-d-sous', sous));
      dl.append(b);
    };
    ligne('Disponibilité du parc surveillé', c.disponibilite, [plur(+c.machinesSurveillees || 0, 'machine'), objectif(c.disponibilite), c.mttrSec ? 'rétablissement moyen ' + duree(c.mttrSec) : ''].filter(Boolean).join(' · '));
    const sitesInv = new Set(sitesPhysiques(dernier).map(x => x.cidr));
    const lsi = [].concat(li.sites || []).filter(x => sitesInv.has(x.cle));
    if (lsi.length) {
      const moy = lsi.reduce((t, x) => t + x.disponibilite, 0) / lsi.length;
      const pire = lsi.slice().sort((a, b) => a.disponibilite - b.disponibilite)[0];
      ligne('Disponibilité des liaisons des sites', moy, [plur(lsi.length, 'liaison'), objectif(moy), pire && pire.disponibilite < s.ok ? 'la plus basse : ' + pire.nom + ' ' + fmtPct(pire.disponibilite) : ''].filter(Boolean).join(' · '));
    }
    box.append(dl);
  }

  /* Disponibilité et tendance : le résumé de l'historique des incidents, relu
     toutes les cinq minutes (le calcul est en cache côté serveur). */
  let dispo = null, dispoA = 0, dispoEnCours = false;
  function chargerDispo() {
    if (dispoEnCours || Date.now() - dispoA < 300000) return;
    dispoEnCours = true;
    fetch('/api/incidents?jours=30&resume=1', { cache: 'no-store', credentials: 'same-origin' })
      .then(r => (r.ok ? r.json() : null))
      .then(j => { if (j && j.chiffres) { dispo = j; dispoA = Date.now(); if (dernier) { rendreReseau(dernier); rendreBilanSites(dernier); rendreTendance(); } } })
      .catch(() => {})
      .finally(() => { dispoEnCours = false; });
  }
  function niveauDispo(p, s) { return (p == null || isNaN(p)) ? '' : (p >= s.ok ? 'ok' : (p >= s.alerte ? 'alerte' : 'critique')); }

  /* ------------------------------------------------ réseau et sécurité ---- */
  // une carte du parc : son onglet s'ouvre, puis elle vient à l'écran
  function voirCarte(cle) {
    const c = $a('[data-carte="' + cle + '"]');
    if (!c || c.hidden) return;
    const pan = c.closest('.ve-panneau');
    if (pan) choisirOnglet(pan.dataset.onglet, false);
    ($a('#veParc') || c).scrollIntoView({ behavior: 'smooth', block: 'start' });
  }

  /* --------------------------------------------- le parc, en onglets (12/11) --
     Ce qui se consulte sans urgence — conformité des postes, consommables,
     logiciel des switchs, certificats, réseau, répartition du parc — tient dans
     une seule carte, un onglet chacun : chaque information une seule fois sur la
     page. Un onglet sans rien à montrer ne paraît pas ; le dernier choisi est
     retenu sur ce poste. La pastille d'un onglet compte ce qui demande un geste. */
  const ONGLETS = [
    ['postes', 'Postes'], ['consommables', 'Consommables'], ['switchs', 'Logiciel des switchs'],
    ['certificats', 'Certificats'], ['reseau', 'Réseau'], ['parc', 'Parc']
  ];
  let ongletChoisi = garde(() => localStorage.getItem('phare.accueil.onglet'), '') || '';
  const panneauDe = (cle) => $a('.ve-panneau[data-onglet="' + cle + '"]');
  const ongletDispo = (cle) => { const p = panneauDe(cle); return !!p && [...p.querySelectorAll(':scope > .carte')].some(c => !c.hidden); };
  function choisirOnglet(cle, retenir) {
    ongletChoisi = cle;
    if (retenir !== false) { try { localStorage.setItem('phare.accueil.onglet', cle); } catch (e) { /* navigation privée */ } }
    majOnglets(dernier);
  }
  function comptesOnglets(etat) {
    const e = etat || {}, conf = e.conformite || {};
    const vs = e.versionsSwitchs || [], ce = (e.certificats || []).filter(c => c.etat !== 'inconnu' && c.etat !== 'ok');
    const co = e.consommables || {};
    return {
      postes: [].concat(conf.horsSupport || []).reduce((t, x) => t + (+x.n || 0), 0),
      consommables: +co.total || 0,
      switchs: vs.reduce((a, g) => a + (g.enRetard || 0), 0),
      certificats: ce.length,
      reseau: (e.reseauxInconnus || []).length + (e.prisesPostes || []).length,
      parc: 0
    };
  }
  function majOnglets(etat) {
    const barre = $a('#veOnglets'); if (!barre) return;
    if (!barre.firstChild) {
      for (const [cle, nom] of ONGLETS) {
        const b = el('button', 've-onglet'); b.type = 'button'; b.id = 'veOnglet-' + cle; b.dataset.onglet = cle;
        b.setAttribute('role', 'tab'); b.setAttribute('aria-controls', (panneauDe(cle) || {}).id || '');
        b.append(el('span', 've-o-nom', nom), el('span', 've-o-n'));
        b.onclick = () => choisirOnglet(cle);
        barre.append(b);
        const p = panneauDe(cle); if (p) p.setAttribute('aria-labelledby', b.id);
      }
      // flèches gauche et droite : d'un onglet au suivant
      barre.addEventListener('keydown', (ev) => {
        if (ev.key !== 'ArrowRight' && ev.key !== 'ArrowLeft') return;
        const vus = [...barre.querySelectorAll('.ve-onglet')].filter(b => !b.hidden), i = vus.indexOf(document.activeElement);
        if (i < 0) return;
        ev.preventDefault();
        const suiv = vus[(i + (ev.key === 'ArrowRight' ? 1 : vus.length - 1)) % vus.length];
        choisirOnglet(suiv.dataset.onglet); suiv.focus();
      });
    }
    const dispos = ONGLETS.map(([cle]) => cle).filter(ongletDispo);
    const actif = dispos.includes(ongletChoisi) ? ongletChoisi : dispos[0];
    const n = comptesOnglets(etat);
    for (const [cle] of ONGLETS) {
      const b = $a('#veOnglet-' + cle), p = panneauDe(cle), ok = dispos.includes(cle);
      b.hidden = !ok;
      b.setAttribute('aria-selected', String(cle === actif)); b.tabIndex = cle === actif ? 0 : -1;
      const pn = b.querySelector('.ve-o-n'), v = n[cle] || 0;
      pn.textContent = v ? String(v) : ''; pn.hidden = !v;
      // les consommables sont une liste d'achats : leur nombre n'est pas une alerte
      pn.dataset.niveau = v && cle !== 'consommables' ? 'alerte' : '';
      if (p) p.hidden = cle !== actif;
    }
    const carte = $a('#veParc'); if (carte) carte.hidden = !dispos.length;
  }
  function filtrerMachines(etatMachine, surveillees, info, texte, famille) {
    const e = $a('#mEtat'), s = $a('#mServeurs'), q = $a('#mFiltre');
    if (e) e.value = etatMachine || '';
    if (s) s.checked = !!surveillees;
    if (q) q.value = texte || '';
    garde(() => { familleActive = famille || 'tous'; typesConnus = ''; });   // eslint-disable-line no-undef
    appel('basculerVue', 'machines');
    if ($a('#mInfo')) $a('#mInfo').textContent = info || '';
  }
  const ouvrirHistorique = () => { appel('basculerVue', 'alertes'); const o = $a('#aOngletHistorique'); if (o && o.getAttribute('aria-selected') !== 'true') o.click(); };
  /* Bornes ou switchs UniFi : leur liste, réduite aux hors ligne s'il y en a
     qui ont encore leur adresse ; ceux dont l'adresse a été redonnée à une
     autre machine ne sont plus dans l'inventaire : la ligne d'information les
     nomme, avec la date où le contrôleur les a vus pour la dernière fois. */
  /* (10/11, « il ne me dit pas qui c'est ») Chaque appareil hors ligne est
     DÉCRIT : son site, son adresse, son adresse MAC (pour le retrouver dans la
     console UniFi), sur quelle prise il est branché, depuis quand le contrôleur
     ne l'entend plus, et s'il fonctionne encore. Plus de « redonnée par le
     DHCP » affirmé sans preuve : on dit qui tient l'adresse quand on le sait. */
  const decrireHorsLigne = (h) => {
    const t = h.depuis ? new Date(h.depuis) : null;
    const depuis = t && !isNaN(t) ? 'sans contact depuis le ' + t.toLocaleDateString('fr-FR', t.getFullYear() === new Date().getFullYear() ? { day: '2-digit', month: '2-digit' } : undefined)
      + ' à ' + t.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : '';
    const n = +h.derriere || 0;
    const vivant = n ? 'il fonctionne encore (' + n + ' appareil' + (n > 1 ? 's' : '') + ' derrière lui répond' + (n > 1 ? 'ent' : '') + ')' : (h.repond ? 'son adresse répond encore' : '');
    const adr = !h.derniereIp ? '' : (h.adresse ? h.derniereIp : 'dernière adresse ' + h.derniereIp + (h.repriseePar ? ', aujourd’hui tenue par ' + h.repriseePar : ''));
    const ou = h.branche ? 'branché sur ' + h.branche : (h.amont ? 'derrière ' + h.amont + (h.amontPort ? ', port ' + h.amontPort : '') : '');
    return (h.nom || h.mac) + ' — ' + [h.modele && h.modele !== h.nom ? h.modele : '', h.site ? 'site ' + h.site : '', adr, h.mac ? 'MAC ' + h.mac : '', ou, depuis, vivant].filter(Boolean).join(', ');
  };
  const voirUnifi = (typeU, famille) => () => {
    const hl = (((dernier && dernier.unifi) || {}).horsLigne || []).filter(h => h.typeUnifi === typeU);
    // (lot 266) ceux des autres marques aussi : la liste entière, ou les injoignables s'il y en a
    const autresHl = [].concat((((dernier && dernier.parcAutres) || {})[typeU === 'uap' ? 'bornes' : 'switchs'] || {}).horsLigne || []);
    const lies = hl.filter(h => h.adresse).concat(autresHl);
    const info = [hl.length ? 'Hors ligne pour le contrôleur UniFi : ' + hl.map(decrireHorsLigne).join(' · ') : '',
      autresHl.length ? 'Ne répond' + (autresHl.length > 1 ? 'ent' : '') + ' plus : ' + autresHl.map(h => h.nom + (h.site ? ' (' + h.site + ')' : '')).join(', ') : ''].filter(Boolean).join(' · ');
    filtrerMachines(lies.length ? 'injoignable' : '', false, info, '', famille);
  };
  // les deux tuiles UniFi : leur liste ; rien hors ligne mais un appareil en erreur d'adoption : sa fiche
  const clicUnifi = (typeU, famille, total, enLigne) => () => {
    const u = (dernier && dernier.unifi) || {};
    const aR = [].concat(u.aRegler || []).filter(x => x && x.ip && x.typeUnifi === typeU);
    if (!((+u[total] || 0) - (+u[enLigne] || 0)) && aR.length) { appel('ouvrirMachineIp', aR[0].ip); return; }
    voirUnifi(typeU, famille)();
  };
  if ($a('#bilanBornesVoir')) $a('#bilanBornesVoir').onclick = clicUnifi('uap', 'bornes', 'bornesTotal', 'bornesEnLigne');
  if ($a('#bilanSwitchsVoir')) $a('#bilanSwitchsVoir').onclick = clicUnifi('usw', 'reseau', 'switchsTotal', 'switchsEnLigne');
  if ($a('#acVoirHistorique')) $a('#acVoirHistorique').onclick = ouvrirHistorique;
  // la tuile des conteneurs : la fiche du serveur qui les héberge (sa carte « Conteneurs Docker »)
  if ($a('#bilanConteneursVoir')) $a('#bilanConteneursVoir').onclick = () => { const ip = dernier && dernier.conteneurs && dernier.conteneurs.ip; if (ip) appel('ouvrirMachineIp', ip); else appel('basculerVue', 'machines'); };

  function rendreReseau(etat) {
    rendreReseau.dernier = etat;
    const lignes = [];
    // (12/11) Une seule fois chacun : le logiciel des switchs et les certificats ont
    // leur onglet, le contrôleur UniFi sa tuile, les liaisons leur bilan, les
    // disponibilités la carte « Tendance ». Restent ici ce qu'on ne lit nulle part ailleurs.
    // (le contrôleur UniFi injoignable se dit aussi ici : sa tuile n'a que ses derniers chiffres)
    const un = etat.unifi;
    if (un && un.actif && un.lu && !un.ok) lignes.push(['Contrôleur UniFi', '✕ ' + String(un.erreur || 'injoignable').replace(/^Contrôleur UniFi : /, ''), 'critique', () => appel('basculerVue', 'machines')]);
    const sm = (etat.machines || {}).sansMetriques || 0;
    lignes.push(['Surveillées sans métriques', sm ? nb(sm) + ' machine' + (sm > 1 ? 's' : '') : '✓ aucune', sm ? '' : 'ok',
      () => filtrerMachines('', true, 'Les machines sans jauge n’autorisent pas encore Phare dans leur agent.')]);
    // Services ouverts que le schéma réseau ne prévoit pas : un écart de
    // documentation, plus une alerte. La ligne se déplie sur la liste.
    const hs = ((etat.ecarts || {}).servicesHorsSchema) || [];
    const nbHs = ((etat.ecarts || {}).nbServicesHorsSchema) || hs.length;
    if (etat.ecarts) lignes.push(['Services hors schéma réseau', nbHs ? nbHs + ' machine' + (nbHs > 1 ? 's' : '') + (rendreReseau.hsOuvert ? ' ▴' : ' ▾') : '✓ aucun', nbHs ? '' : 'ok',
      nbHs ? () => { rendreReseau.hsOuvert = !rendreReseau.hsOuvert; rendreReseau.cle = null; rendreReseau(etat); } : null, 'hs']);
    // Prises de postes instables (05/11) : la prise d'un PC qui bagotte, se
    // coupe ou fait des erreurs n'est plus une alerte — un poste, pas
    // l'infrastructure —, mais la liste reste là, dépliable.
    const pp = etat.prisesPostes || [];
    if (Array.isArray(etat.prisesPostes)) lignes.push(['Prises de postes instables', pp.length ? pp.length + ' prise' + (pp.length > 1 ? 's' : '') + (rendreReseau.ppOuvert ? ' ▴' : ' ▾') : '✓ aucune', pp.length ? 'alerte' : 'ok',
      pp.length ? () => { rendreReseau.ppOuvert = !rendreReseau.ppOuvert; rendreReseau.cle = null; rendreReseau(etat); } : null, 'pp']);
    // Les réseaux hors des sites (05/11) : vus par l'UniFi, GLPI ou les voisins
    // LLDP ces 7 derniers jours, couverts par aucun site — à ajouter comme site,
    // à rattacher au Wi-Fi d'un site, ou à ignorer.
    // (12/11) ceux dont Phare sait ce qu'ils sont — usagers, téléphonie, VPN,
    // extérieurs — ne sont plus « à ranger » : ils se lisent, repliés, sous la liste
    let ri = etat.reseauxInconnus || [], sa = etat.sitesAjoutes || [], ign = etat.reseauxIgnores || [], rr = etat.reseauxReconnus || [];
    // (12/11) un geste « demandé » s'efface quand l'état le montre fait, ou après une minute
    // (lot 267, « pas mal de décalage entre le clic et la prise en compte ») … et d'ici là la liste le montre DÉJÀ fait
    // (d.local) : la ligne change de place au clic, l'état qui arrive ensuite ne fait que le confirmer
    const envoyesR = rendreReseau.envoyes;
    if (envoyesR && envoyesR.size) {
      for (const [c, d] of [...envoyesR]) {
        if ((d.fini && garde(() => d.fini(etat), false)) || Date.now() - d.t > 60000) { envoyesR.delete(c); continue; }
        if (d.local) ({ ri, sa, ign, rr } = Object.assign({ ri, sa, ign, rr }, garde(() => d.local({ ri, sa, ign, rr }), null) || {}));
      }
    }
    const aDeplier = ri.length || sa.length || ign.length || rr.length;
    if (Array.isArray(etat.reseauxInconnus)) lignes.push(['Réseaux hors des sites', (ri.length ? ri.length + ' réseau' + (ri.length > 1 ? 'x' : '') : '✓ aucun') + (aDeplier ? (rendreReseau.riOuvert ? ' ▴' : ' ▾') : ''),
      ri.length ? 'alerte' : 'ok', aDeplier ? () => { rendreReseau.riOuvert = !rendreReseau.riOuvert; rendreReseau.cle = null; rendreReseau(etat); } : null, 'ri']);
    // … et un formulaire ouvert n'est pas redessiné sous les doigts (la liste se recalcule
    // toutes les 10 minutes) : seul un geste de l'exploitant (cle remise à zéro) le referme
    if (rendreReseau.formRi && rendreReseau.cle != null && $a('#acReseauCorps .ri-form')) return;
    const cle = JSON.stringify([lignes.map(l => l.slice(0, 3)), rendreReseau.hsOuvert ? hs : 0, rendreReseau.ppOuvert ? pp.map(p => [p.id, p.fois, p.raison]) : 0,
      rendreReseau.riOuvert ? [ri.map(r => [r.cidr, r.adresses, r.indice && r.indice.site, r.siteUnifi, r.vlan && r.vlan.id, r.ssid]), sa.map(s => [s.cidr, s.type, s.site, s.nom]), ign, rendreReseau.formRi || '', [...(envoyesR || new Map()).keys()],
        rr.map(r => [r.cidr, r.genre, r.adresses, r.declare, r.nomSiteDeclare]), [...(rendreReseau.rrOuverts || [])]] : 0]);
    if (rendreReseau.cle === cle) return;
    rendreReseau.cle = cle;
    const box = $a('#acReseauCorps'); box.textContent = '';
    for (const [nom, val, niv, action, sorte] of lignes) {
      const b = el('button', 'ar-ligne'); b.type = 'button'; if (action) b.onclick = action;
      if (sorte === 'hs') b.setAttribute('aria-expanded', String(!!rendreReseau.hsOuvert));
      if (sorte === 'pp') b.setAttribute('aria-expanded', String(!!rendreReseau.ppOuvert));
      if (sorte === 'ri') b.setAttribute('aria-expanded', String(!!rendreReseau.riOuvert));
      const v = el('span', 'ar-val', val); if (niv) v.dataset.niveau = niv;
      b.append(el('span', 'ar-nom', nom), v);
      box.append(b);
      if (sorte === 'ri' && rendreReseau.riOuvert) box.append(listeReseauxInconnus(ri, sa, ign, rr, etat));
      if (sorte === 'pp' && rendreReseau.ppOuvert && pp.length) {
        const ul = el('ul', 'ar-sous');
        for (const p of pp) {
          const li = el('li'), bm = el('button'); bm.type = 'button';
          const qui = (p.machines || []).map(x => x.nom).join(', ') || 'appareil inconnu';
          const quoi = String(p.raison || '').replace(/^Port \S+( \([^)]*\))? ?:? ?/, '').replace(/ — câble.*$/, '').replace(/ : appareil débranché.*$/, '');
          bm.append(el('strong', null, qui), el('span', null, p.switch + ' · port ' + p.port + ' : ' + quoi + (p.fois > 1 ? ' (' + p.fois + ' fois en 7 jours)' : '')));
          const ipF = (p.machines || [])[0] ? p.machines[0].ip : p.switchIp;
          bm.title = (p.site ? p.site + ' — ' : '') + 'ouvrir la fiche de ' + ((p.machines || [])[0] ? p.machines[0].nom : p.switch);
          bm.onclick = () => appel('ouvrirMachineIp', ipF);
          li.append(bm); ul.append(li);
        }
        box.append(ul);
      }
      if (sorte === 'hs' && rendreReseau.hsOuvert && hs.length) {
        const ul = el('ul', 'ar-sous');
        for (const m of hs) {
          const li = el('li'), bm = el('button'); bm.type = 'button';
          bm.append(el('strong', null, m.nom || m.ip), el('span', null, (m.services || []).join(', ')));
          bm.title = m.ip + (m.site ? ' · ' + m.site : '') + ' — ouvrir la fiche';
          bm.onclick = () => appel('ouvrirMachineIp', m.ip);
          li.append(bm); ul.append(li);
        }
        box.append(ul);
      }
    }
  }

  /* Les réseaux hors des sites (05/11) : chacun avec ce qui l'a vu, l'indice du
     site voisin (bornes ou switchs où ses appareils sont branchés), le nom de
     site du contrôleur UniFi ; et trois gestes. Un ajout lance le relevé du réseau. */
  const SOURCES_RI = { 'unifi-wifi': 'Wi-Fi UniFi', 'unifi-filaire': 'switchs UniFi', 'unifi-appareil': 'appareils UniFi', glpi: 'GLPI', lldp: 'voisins LLDP' };
  function redessinerReseau() { rendreReseau.cle = null; if (rendreReseau.dernier) rendreReseau(rendreReseau.dernier); }
  /* Un geste envoyé reste marqué « demandé » jusqu'à ce que l'état le montre fait
     (ou une minute, au plus) : -fini(etat) dit quand. */
  function commandeReseau(obj, cidr, texte, fini, local) {
    rendreReseau.envoyes = rendreReseau.envoyes || new Map();
    rendreReseau.envoyes.set(cidr, { texte: texte || 'enregistrement…', fini: fini || null, local: local || null, t: Date.now() });
    rendreReseau.formRi = null; redessinerReseau();
    Promise.resolve(appel('envoyerCommande', obj)).then(ok => { if (ok === false) { rendreReseau.envoyes.delete(cidr); redessinerReseau(); } });
  }
  function boutonRi(txt, quand, cls) { const b = el('button', cls || 'btn-secondaire', txt); b.type = 'button'; b.onclick = (e) => { e.stopPropagation(); quand(); }; return b; }
  /* (12/11) La NATURE d'un réseau, dite par l'exploitant quand il le range : « faudrait
     pouvoir dire en amont, quand on ajoute, si c'est de la téléphonie FMT pro, un réseau
     usager sur le VLAN 29, un nouveau sous-réseau car on a ouvert un nouveau site… ».
     [clé, le choix, ce que Phare en fait, son nom court dans la liste des réseaux rangés] */
  const NATURES = [
    ['usager', 'un réseau usagers (VLAN 29, box à part)', 'Ni relevé ni surveillé : il paraît sur le plan du site, avec sa box quand elle est vue sur une prise.', 'réseau usagers'],
    ['telephonie', 'la téléphonie (VLAN 100)', 'Relevée avec son site si elle répond depuis le datacenter : ses téléphones s’y rangent, et son autocom (.1) est suivi.', 'téléphonie'],
    ['wifi', 'le Wi-Fi professionnel d’un site', 'Relevé tout de suite ; ses machines se rangent sous le site, en Wi-Fi.', 'Wi-Fi du site'],
    ['reseau', 'un autre réseau d’un site (caméras, scolaire…)', 'Relevé tout de suite ; ses machines se rangent sous le site.', 'réseau du site'],
    ['site', 'un nouveau site (un établissement qui ouvre)', 'Un site de plus sur la carte, relevé tout de suite.', 'site']
  ];
  const natureDe = (cle) => NATURES.find(n => n[0] === cle);
  const DECLARES = ['usager', 'telephonie'];   // déclarés (la téléphonie est relevée si elle répond, lot 264)
  // Ce que Phare propose, sans décider : le VLAN lu d'abord, puis les usages du parc
  // (192.168.x : les box des usagers ; 172.16.x : la téléphonie ; 10.x : un site ou son réseau).
  function natureProbable(r) {
    const v = r.vlan && r.vlan.id;
    if (v === 29) return 'usager';
    if (v === 100) return 'telephonie';
    if (/^192\.168\./.test(r.cidr)) return 'usager';
    if (/^172\.16\./.test(r.cidr)) return 'telephonie';
    const s = r.sources || [];
    if (s.length && s.every(x => x === 'unifi-wifi')) return 'wifi';
    return (r.indice && r.indice.siteCidr) ? 'reseau' : 'site';
  }
  /* Le formulaire qui range un réseau — ou corrige un réseau déjà rangé (actuel) :
     sa nature d'abord, puis le site (ou le nom d'un nouveau site), et ce que Phare en fera. */
  function formRangement(r, etat, actuel) {
    const f = el('form', 'ri-form'); f.noValidate = true;
    const sites = sitesPhysiques(etat).filter(s => s.cidr && s.type !== 'datacenter')
      .slice().sort((a, b) => String(a.nom).localeCompare(String(b.nom), 'fr'));
    const nat = el('select', 'ri-nature'); nat.setAttribute('aria-label', 'Ce réseau est');
    // (un site ajouté se retire et se rajoute : on ne change pas un réseau en site d'ici)
    for (const [cle, lib] of NATURES) { if (actuel && cle === 'site') continue; const o = el('option', null, 'C’est ' + lib); o.value = cle; nat.append(o); }
    nat.value = actuel ? actuel.type : (DECLARES.includes(r.genre) ? r.genre : natureProbable(r));
    const site = el('select', 'ri-site'); site.setAttribute('aria-label', 'Site du réseau');
    const o0 = el('option'); o0.value = ''; site.append(o0);
    for (const s of sites) { const o = el('option', null, s.nom + ' — ' + s.cidr); o.value = s.cidr; site.append(o); }
    site.value = actuel ? (actuel.site || '') : ((r.indice && r.indice.siteCidr) || r.siteDeclare || '');
    if (site.selectedIndex < 0) site.value = '';
    const nom = el('input'); nom.type = 'text'; nom.maxLength = 80; nom.placeholder = 'Nom du site'; nom.value = r.siteUnifi || ''; nom.setAttribute('aria-label', 'Nom du site');
    const code = el('input', 'ri-code'); code.type = 'text'; code.maxLength = 8; code.placeholder = 'n°'; code.value = r.code || ''; code.setAttribute('aria-label', 'Numéro du site');
    const quoi = el('small', 'ri-quoi');
    const ok = el('button', 'btn-primaire'); ok.type = 'submit';
    const err = el('span', 'ri-err'); err.setAttribute('role', 'alert');
    const majChamps = () => {
      const n = nat.value, neuf = n === 'site';
      nom.hidden = !neuf; code.hidden = !neuf; site.hidden = neuf;
      // un réseau usagers peut n'être d'aucun site en particulier (les box sont réglées pareil partout)
      o0.textContent = n === 'usager' ? '— plusieurs sites, ou je ne sais pas —' : '— de quel site ? —';
      quoi.textContent = (natureDe(n) || [])[2] || '';
      ok.textContent = actuel ? 'Enregistrer' : (DECLARES.includes(n) ? 'Ranger' : 'Ajouter et relever');
      err.textContent = '';
    };
    nat.onchange = majChamps; majChamps();
    f.onsubmit = (e) => {
      e.preventDefault();
      const n = nat.value;
      if (n === 'site' && !nom.value.trim()) { err.textContent = 'Donnez un nom au site.'; nom.focus(); return; }
      if (n !== 'site' && n !== 'usager' && !site.value) { err.textContent = 'Choisissez le site.'; site.focus(); return; }
      const fait = DECLARES.includes(n) ? 'enregistrement…' : 'enregistrement… (relevé lancé)';
      const nomSite = n === 'site' ? nom.value.trim() : ((sites.find(s => s.cidr === site.value) || {}).nom || '');
      const siteV = n === 'site' ? '' : site.value;
      const ligne = { cidr: r.cidr, type: n, site: siteV, nom: nomSite };
      if (actuel) {
        if (n === actuel.type && site.value === (actuel.site || '')) { rendreReseau.formRi = null; redessinerReseau(); return; }
        commandeReseau({ type: 'nature-ajout', cidr: r.cidr, genre: n, site: site.value }, r.cidr, fait,
          (et) => (et.sitesAjoutes || []).some(s => s.cidr === r.cidr && s.type === n && (s.site || '') === siteV),
          (l) => ({ sa: l.sa.map(s => s.cidr === r.cidr ? Object.assign({}, s, ligne) : s) }));
      } else {
        commandeReseau(n === 'site' ? { type: 'ajouter-site', cidr: r.cidr, genre: 'site', nom: nom.value.trim(), code: code.value.trim() } : { type: 'ajouter-site', cidr: r.cidr, genre: n, site: site.value },
          // (fini : rangé ET sorti de la liste « à ranger », recalculée un peu après — sinon la ligne y reviendrait un instant)
          r.cidr, fait, (et) => (et.sitesAjoutes || []).some(s => s.cidr === r.cidr) && !(et.reseauxInconnus || []).some(x => x.cidr === r.cidr) && !(et.reseauxReconnus || []).some(x => x.cidr === r.cidr && !x.declare),
          (l) => ({ ri: l.ri.filter(x => x.cidr !== r.cidr), rr: l.rr.filter(x => x.cidr !== r.cidr || x.declare), sa: l.sa.some(s => s.cidr === r.cidr) ? l.sa : l.sa.concat([ligne]) }));
      }
    };
    f.onclick = (e) => e.stopPropagation();
    f.append(nat, site, nom, code, quoi, ok, boutonRi('Annuler', () => { rendreReseau.formRi = null; redessinerReseau(); }), err);
    setTimeout(() => { if (nat.isConnected) nat.focus(); }, 0);
    return f;
  }
  function listeReseauxInconnus(ri, sa, ign, rr, etat) {
    const ul = el('ul', 'ar-sous ar-ri');
    const envoyes = rendreReseau.envoyes || new Map();
    const ouvrir = (cle) => () => { rendreReseau.formRi = cle; redessinerReseau(); };
    for (const r of ri) {
      const li = el('li', 'ri-l');
      const t = el('div', 'ri-t');
      t.append(el('strong', null, r.cidr), el('span', null, ' · ' + r.adresses + ' adresse' + (r.adresses > 1 ? 's' : '') + ' (' + (r.sources || []).map(x => SOURCES_RI[x] || x).join(', ') + ')'));
      const sous = [];
      if (r.indice && r.indice.site) sous.push('branchés sur les bornes ou switchs de « ' + r.indice.site + ' »');
      if (r.siteUnifi) sous.push('site UniFi « ' + r.siteUnifi + ' »');
      if (r.vlan) sous.push('VLAN ' + r.vlan.id + (r.vlan.nom ? ' « ' + r.vlan.nom + ' »' : ''));
      if (r.ssid) sous.push('Wi-Fi « ' + r.ssid + ' »');
      if ((r.exemples || []).length) sous.push('ex. ' + r.exemples.slice(0, 3).join(', '));
      if (sous.length) t.append(el('small', null, sous.join(' · ')));
      li.append(t);
      const act = el('div', 'ri-act');
      if (envoyes.has(r.cidr)) act.append(el('span', 'ri-fait', envoyes.get(r.cidr).texte));
      else if (rendreReseau.formRi === r.cidr) act.append(formRangement(r, etat, null));
      else {
        // (12/11) plus de rattachement d'un clic sur une supposition (192.168.180.0/24, « Wi-Fi de
        // Penanros », était un réseau usagers) : la nature se choisit, celle que Phare suppose proposée
        act.append(boutonRi('Ranger ce réseau…', ouvrir(r.cidr), 'btn-primaire'));
        act.append(boutonRi('Ignorer', () => commandeReseau({ type: 'ignorer-reseau', cidr: r.cidr }, r.cidr, 'enregistrement…', (et) => (et.reseauxIgnores || []).includes(r.cidr) && !(et.reseauxInconnus || []).some(x => x.cidr === r.cidr),
          (l) => ({ ri: l.ri.filter(x => x.cidr !== r.cidr), ign: l.ign.includes(r.cidr) ? l.ign : l.ign.concat([r.cidr]) })), 'lien-txt'));
        act.append(el('span', 'ri-suppose', 'sans doute ' + (natureDe(natureProbable(r)) || [])[1]));
      }
      li.append(act); ul.append(li);
    }
    if (!ri.length) ul.append(el('li', 'ri-vide', rr.length ? 'Aucun réseau à ranger : Phare sait ce que sont ceux qu’il a vus ces 7 derniers jours.' : 'Aucun réseau hors des sites ces 7 derniers jours.'));
    // Les réseaux rangés depuis Phare, chacun avec sa nature — qui se corrige sans le retirer
    if (sa.length) {
      const li = el('li', 'ri-autres ri-ranges'); li.append(el('strong', null, 'Rangés depuis Phare'));
      const ul3 = el('ul');
      for (const s of sa) {
        const l3 = el('li'), n = natureDe(s.type) || NATURES[4];
        l3.append(el('span', 'ri-r-nom', s.type === 'site' ? '« ' + s.nom + ' » ' + s.cidr : s.cidr), el('span', 'ri-nat', n[3]));
        if (s.type !== 'site') l3.append(el('span', 'ri-r-site', s.nom ? '« ' + s.nom + ' »' : 'plusieurs sites'));
        if (envoyes.has(s.cidr)) l3.append(el('span', 'ri-fait', envoyes.get(s.cidr).texte));
        else if (rendreReseau.formRi === 'mod:' + s.cidr) l3.append(formRangement({ cidr: s.cidr }, etat, s));
        else {
          if (s.type !== 'site') l3.append(boutonRi('Modifier…', ouvrir('mod:' + s.cidr), 'lien-txt'));
          l3.append(boutonRi('Retirer', () => commandeReseau({ type: 'retirer-ajout', cidr: s.cidr }, s.cidr, 'enregistrement…', (et) => !(et.sitesAjoutes || []).some(x => x.cidr === s.cidr) && !(et.reseauxReconnus || []).some(x => x.cidr === s.cidr && x.declare),
            (l) => ({ sa: l.sa.filter(x => x.cidr !== s.cidr), rr: l.rr.filter(x => x.cidr !== s.cidr || !x.declare) })), 'lien-txt'));
        }
        ul3.append(l3);
      }
      li.append(ul3); ul.append(li);
    }
    if (ign.length) {
      const li = el('li', 'ri-autres'); li.append(el('strong', null, 'Ignorés : '), document.createTextNode(ign.join(', ') + ' '));
      li.append(boutonRi('Les reprendre', () => { for (const c of ign) commandeReseau({ type: 'reprendre-reseau', cidr: c }, c, 'enregistrement…', (et) => !(et.reseauxIgnores || []).includes(c), (l) => ({ ign: l.ign.filter(x => x !== c) })); }, 'lien-txt'));
      ul.append(li);
    }
    // (12/11) les réseaux reconnus, un groupe replié par nature
    rendreReseau.rrOuverts = rendreReseau.rrOuverts || new Set();
    for (const [g, titre, aide] of GENRES_RR) {
      const l = rr.filter(x => x.genre === g);
      if (!l.length) continue;
      const li = el('li', 'ri-autres ri-reconnus'), det = el('details'), som = el('summary');
      det.open = rendreReseau.rrOuverts.has(g);
      det.addEventListener('toggle', () => { if (det.open) rendreReseau.rrOuverts.add(g); else rendreReseau.rrOuverts.delete(g); });
      som.append(el('strong', null, titre + ' : '), l.length + ' réseau' + (l.length > 1 ? 'x' : ''), el('span', 'acc-aide', ' — ' + aide));
      det.append(som);
      const ul2 = el('ul');
      for (const r of l) {
        const bouts = [r.adresses + ' adresse' + (r.adresses > 1 ? 's' : '')];
        // un réseau usager peut se répéter d'un site à l'autre (des box réglées pareil)
        const ps = [].concat(r.parSite || []).filter(p => p && p.site);
        if (ps.length > 1) bouts.push(ps.slice(0, 4).map(p => p.site + ' (' + p.adresses + ')').join(', ') + (ps.length > 4 ? '…' : ''));
        else if (r.indice && r.indice.site) bouts.push(r.indice.site);
        if (r.vlan) bouts.push('VLAN ' + r.vlan.id + (r.vlan.nom ? ' « ' + r.vlan.nom + ' »' : ''));
        // (12/11) la même plage sert aussi à un autre réseau, sur un autre VLAN (le déploiement de la DG) : compté à part
        for (const v of [].concat(r.autresVlans || []).filter(Boolean)) bouts.push('à part, sur la même plage : VLAN ' + v.id + (v.nom ? ' « ' + v.nom + ' »' : '') + ' (' + v.adresses + ' adresse' + (v.adresses > 1 ? 's' : '') + ')');
        if (r.nomConnu) bouts.push(r.nomConnu);
        const postes = [].concat(r.postes || []).filter(Boolean);
        if (postes.length) bouts.push(postes.length + ' poste' + (postes.length > 1 ? 's' : '') + ' (' + postes.slice(0, 4).join(', ') + (postes.length > 4 ? '…' : '') + ')');
        // (12/11) déclaré par l'exploitant : il se gère plus haut (« Rangés depuis Phare ») ;
        // reconnu par Phare seul : sa nature se corrige d'ici (le VPN, lui, est connu d'avance)
        if (r.declare) { if (r.nomSiteDeclare && !ps.some(p => p.site === r.nomSiteDeclare)) bouts.push(r.nomSiteDeclare); bouts.push('déclaré depuis Phare'); }
        const l2 = el('li', null, r.cidr + ' · ' + bouts.join(' · ') + ' ');
        if (!r.declare && g !== 'vpn') {
          if (envoyes.has(r.cidr)) l2.append(el('span', 'ri-fait', envoyes.get(r.cidr).texte));
          else if (rendreReseau.formRi === 'cor:' + r.cidr) l2.append(formRangement(r, etat, null));
          else l2.append(boutonRi('Corriger…', ouvrir('cor:' + r.cidr), 'lien-txt'));
        }
        ul2.append(l2);
      }
      det.append(ul2); li.append(det); ul.append(li);
    }
    return ul;
  }
  // nature d'un réseau reconnu : son titre, et ce qu'il est
  const GENRES_RR = [
    ['usager', 'Réseaux usagers', 'VLAN 29 : résidents, enfants, usagers non professionnels, sur une box Orange à part ; ni relevés ni surveillés'],
    ['telephonie', 'Téléphonie', 'VLAN 100 : les téléphones IP des sites'],
    ['vpn', 'VPN', 'les postes connectés à distance'],
    ['exterieur', 'Réseaux extérieurs', 'vus par GLPI seul : la maison ou l’hôtel où un portable s’est connecté']
  ];

  /* ===================================================== carte des sites ===
     Fond : contours IGN des trois départements, projetés et simplifiés une
     fois pour toutes (geo-bretagne.json, 96 Ko, chargé au premier affichage).
     Chaque site est placé au centre officiel de sa commune : celle que
     l'exploitant a choisie, sinon celle que son nom contient. */
  const norm = (s) => String(s || '').normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
  // lieux-dits, quartiers et anciennes communes rattachés à leur commune
  const ALIAS = {
    carhaix: 'Carhaix-Plouguer', ploujean: 'Morlaix', kerfeunteun: 'Quimper', penhars: 'Quimper', ergue: 'Ergué-Gabéric',
    recouvrance: 'Brest', lambezellec: 'Brest', dournenez: 'Douarnenez', 'pont l abbe': 'Pont-l\'Abbé', 'saint pol': 'Saint-Pol-de-Léon',
    ploneour: 'Plonéour-Lanvern'
  };
  let geo = null, geoEnCours = false, geoEchec = false, geoPromesse = null;
  // rend une promesse : la carte du réseau et la liste des sites en ont besoin aussi
  function chargerGeo() {
    if (geo || geoEnCours || geoEchec) return geoPromesse || Promise.resolve(geo);
    geoEnCours = true;
    geoPromesse = fetch('geo-bretagne.json', { credentials: 'same-origin' })
      .then(r => (r.ok ? r.json() : null))
      .then(j => {
        if (!j || !j.departements) { geoEchec = true; return; }
        const index = new Map();
        for (const dep of Object.keys(j.communes || {})) {
          for (const c of j.communes[dep]) {
            const k = norm(c[0]), prec = index.get(k);
            // homonymes : la commune la plus peuplée l'emporte
            if (!prec || (c[3] || 0) > prec.pop) index.set(k, { nom: c[0], x: c[1] / j.largeur * 100, y: c[2] / j.hauteur * 100, pop: c[3] || 0 });
          }
        }
        // la projection qui a servi à dessiner le fond (geo-bretagne.json) :
        // une adresse géocodée tombe ainsi exactement sur le trait de côte
        const [lon0, lon1, lat0, lat1] = j.cadre || [-5.2, -2.75, 47.6, 48.92];
        const k = Math.cos((lat0 + lat1) / 2 * Math.PI / 180), ech = j.largeur / ((lon1 - lon0) * k);
        const proj = (lon, lat) => ({ x: (lon - lon0) * k * ech / j.largeur * 100, y: (lat1 - lat) * ech / j.hauteur * 100 });
        // et son inverse : la carte du réseau place les communes en longitude et latitude
        const inv = (xPct, yPct) => ({ lon: lon0 + (xPct / 100 * j.largeur) / (k * ech), lat: lat1 - (yPct / 100 * j.hauteur) / ech });
        geo = { j, index, proj, inv, noms: [...index.values()].map(v => v.nom).sort((a, b) => a.localeCompare(b, 'fr')) };
        dessinerFond();
        majCarte(true);
      })
      .catch(() => { geoEchec = true; })
      .finally(() => { geoEnCours = false; })
      .then(() => geo);
    return geoPromesse;
  }
  function communeDuNom(nomSite) {
    const mots = norm(nomSite).split(' ').filter(Boolean);
    let mieux = null, lg = 0;
    // la plus longue suite de mots qui soit une commune (ou un lieu connu)
    for (let i = 0; i < mots.length; i++) {
      for (let k = Math.min(4, mots.length - i); k >= 1; k--) {
        const bout = mots.slice(i, i + k).join(' ');
        const alias = ALIAS[bout];
        const c = alias ? geo.index.get(norm(alias)) : geo.index.get(bout);
        // Un seul mot ne suffit que pour une vraie ville : « Prat Maria » est un
        // site, pas la commune de Prat (1 200 habitants, Côtes-d'Armor).
        if (c && k > lg && (k > 1 || alias || (bout.length >= 4 && c.pop >= 2000))) { mieux = c; lg = k; }
      }
    }
    return mieux;
  }
  const choisies = {};   // emplacements choisis ici, en attendant que l'état publié les reprenne
  /* Où placer un site : à son adresse (coordonnées exactes, une balise à lui),
     sinon au centre de la commune choisie, sinon de celle que son nom contient. */
  function emplacement(site, etat) {
    const e = choisies[site.cidr] || (etat.communesSites || {})[site.cidr];
    if (e && typeof e === 'object' && e.lon != null && e.lat != null) {
      const p = geo.proj(+e.lon, +e.lat);
      return { cle: 'pt:' + (+e.lon).toFixed(4) + ',' + (+e.lat).toFixed(4), nom: e.commune || 'Adresse', adresse: e.adresse || '', x: p.x, y: p.y, exact: true };
    }
    if (typeof e === 'string' && e) { const c = geo.index.get(norm(e)); if (c) return { cle: 'c:' + c.nom, nom: c.nom, x: c.x, y: c.y }; }
    const c = communeDuNom(site.nom);
    return c ? { cle: 'c:' + c.nom, nom: c.nom, x: c.x, y: c.y, devine: true } : null;
  }

  const carte = $a('#acCarteCorps');
  let calqueBalises = null, bulle = null, svgFond = null;
  /* (13/11, sa demande : « que la mini-carte prenne un peu plus d'espace dans le rectangle, il y a
     pas mal de vide autour ») La carte remplit tout son cadre, et se CADRE sur ce qui compte : le
     Finistère et les sites placés, avec une marge — au lieu de toute la Bretagne ouest dans une
     boîte aux proportions fixes, centrée avec du vide de chaque côté. La fenêtre montrée (vue) suit
     la taille du cadre ; les balises et les repères y sont posés par versVue(). */
  let vue = null;   // { vx, vy, vw, vh } en unités du fond ; k l'échelle ; ox, oy le décalage ; W, H le cadre
  function cadrer(pts) {
    const W = carte.clientWidth, H = carte.clientHeight;
    if (!geo || !W || !H) return;
    const L = geo.j.largeur, Hs = geo.j.hauteur;
    // le Finistère, repère familier, et chaque site placé
    const a = geo.proj(-5.16, 48.78), b = geo.proj(-3.37, 47.70);
    let x0 = Math.min(a.x, b.x), x1 = Math.max(a.x, b.x), y0 = Math.min(a.y, b.y), y1 = Math.max(a.y, b.y);
    for (const p of pts || []) if (p.x >= 0 && p.x <= 100 && p.y >= 0 && p.y <= 100) { x0 = Math.min(x0, p.x); x1 = Math.max(x1, p.x); y0 = Math.min(y0, p.y); y1 = Math.max(y1, p.y); }
    x0 -= 3; x1 += 3; y0 -= 4; y1 += 4;
    let bx = x0 / 100 * L, by = y0 / 100 * Hs, bw = (x1 - x0) / 100 * L, bh = (y1 - y0) / 100 * Hs;
    // aux proportions du cadre : on élargit (ou on allonge) autour du centre, sans sortir du fond
    const r = W / H;
    if (bw / bh < r) { const n = bh * r; bx -= (n - bw) / 2; bw = n; } else { const n = bw / r; by -= (n - bh) / 2; bh = n; }
    bw = Math.min(bw, L); bh = Math.min(bh, Hs);
    bx = Math.max(0, Math.min(L - bw, bx)); by = Math.max(0, Math.min(Hs - bh, by));
    const k = Math.min(W / bw, H / bh);
    vue = { vx: bx, vy: by, vw: bw, vh: bh, k, ox: (W - bw * k) / 2, oy: (H - bh * k) / 2, W, H };
    if (svgFond) svgFond.setAttribute('viewBox', bx.toFixed(1) + ' ' + by.toFixed(1) + ' ' + bw.toFixed(1) + ' ' + bh.toFixed(1));
    for (const rp of carte.querySelectorAll('.cs-repere')) {
      const p = versVue(+rp.dataset.x, +rp.dataset.y);
      rp.hidden = p.x < 6 || p.x > 94 || p.y < 4 || p.y > 96;
      rp.style.left = p.x + '%'; rp.style.top = p.y + '%';
    }
  }
  // un point du fond (en % du cadre complet) -> sa place dans le cadre affiché (en %)
  function versVue(x, y) {
    if (!vue || !geo) return { x, y };
    const xs = x / 100 * geo.j.largeur, ys = y / 100 * geo.j.hauteur;
    return { x: (vue.ox + (xs - vue.vx) * vue.k) / vue.W * 100, y: (vue.oy + (ys - vue.vy) * vue.k) / vue.H * 100 };
  }
  // le cadre change de taille (fenêtre, colonne) : la carte se recadre (une fois par image)
  if (window.ResizeObserver) {
    let attente = 0, taille = '';
    new ResizeObserver(() => {
      const t = carte.clientWidth + 'x' + carte.clientHeight;
      if (t === taille || attente) return;
      attente = requestAnimationFrame(() => { attente = 0; taille = carte.clientWidth + 'x' + carte.clientHeight; if (geo && dernier) majCarte(true); });
    }).observe(carte);
  }
  function dessinerFond() {
    carte.textContent = '';
    const j = geo.j, d = j.departements;
    const svg = svgEl('svg', { viewBox: '0 0 ' + j.largeur + ' ' + j.hauteur, preserveAspectRatio: 'xMidYMid meet', 'aria-hidden': 'true' });
    svg.append(svgEl('path', { class: 'cs-halo', d: (d['29'] || '') + (d['22'] || '') + (d['56'] || '') }));
    for (const k of ['22', '56']) if (d[k]) svg.append(svgEl('path', { class: 'cs-dep', d: d[k] }));
    if (d['29']) svg.append(svgEl('path', { class: 'cs-dep cs-29', d: d['29'] }));
    carte.append(svg); svgFond = svg;
    for (const [t, x, y, dpt] of [['Manche', 45, 5], ['Mer d’Iroise', 9, 52], ['Océan Atlantique', 22, 93], ['Finistère', 55, 61, 1], ['Côtes-d’Armor', 83, 22, 1], ['Morbihan', 86, 68, 1]]) {
      const r = el('span', 'cs-repere' + (dpt ? ' cs-dpt' : ''), t);
      r.dataset.x = x; r.dataset.y = y;
      r.style.left = x + '%'; r.style.top = y + '%';
      carte.append(r);
    }
    calqueBalises = el('div'); calqueBalises.setAttribute('role', 'group'); calqueBalises.setAttribute('aria-label', 'Sites sur la carte');
    carte.append(calqueBalises);
    carte.append(el('span', 'cs-source', 'Contours IGN Admin Express · communes geo.api.gouv.fr · Licence Ouverte'));
    bulle = el('div', 'cs-bulle'); bulle.hidden = true; bulle.setAttribute('role', 'dialog'); bulle.setAttribute('aria-modal', 'false');
    carte.append(bulle);
  }

  let dernier = null;
  function majCarte(force) {
    if (!dernier) return;
    if (!geo) { if (!carte.firstChild) carte.append(el('p', 'cs-attente', geoEchec ? 'Fond de carte indisponible.' : 'Chargement du fond de carte…')); chargerGeo(); return; }
    const parCommune = new Map(), sans = [], horsCadre = [];
    for (const e of etatsSites(dernier)) {
      const r = emplacement(e.site, dernier);
      if (!r) { sans.push(e); continue; }
      // une adresse hors du cadre de la carte (autre département) : on le dit plutôt que de la perdre
      if (r.x < 0 || r.x > 100 || r.y < 0 || r.y > 100) { horsCadre.push(e); continue; }
      const g = parCommune.get(r.cle) || { c: r, sites: [], etat: 'ok' };
      g.sites.push(e);
      if (RANG[e.etat] > RANG[g.etat]) g.etat = e.etat;
      parCommune.set(r.cle, g);
    }
    const cle = JSON.stringify([[...parCommune.values()].map(g => [g.c.cle, g.etat, g.sites.map(s => s.site.cidr + s.etat + s.alertes.length)]), sans.map(s => s.site.cidr), horsCadre.length]);
    if (!force && majCarte.cle === cle) return;
    majCarte.cle = cle;
    calqueBalises.textContent = '';
    // (13/11) la carte se cadre sur le Finistère et les sites placés, aux proportions de son cadre
    cadrer([...parCommune.values()].map(g => g.c));
    // les balises en ordre d'abord : celles qui alertent passent au-dessus
    const groupes = [...parCommune.values()].sort((a, b) => RANG[a.etat] - RANG[b.etat]);
    for (const g of groupes) {
      const n = g.sites.length, pv = versVue(g.c.x, g.c.y);
      const b = el('button', 'cs-balise', g.etat === 'ok' ? '' : GLYPHE[g.etat]);
      b.type = 'button'; b.dataset.etat = g.etat; b.dataset.n = n;
      b.style.left = pv.x + '%'; b.style.top = pv.y + '%';
      const nAl = g.sites.filter(s => s.etat !== 'ok').length;
      // à son adresse, une balise porte le nom de son site ; au centre d'une commune, celui de la commune
      const titreB = g.c.exact && n === 1 ? g.sites[0].site.nom : g.c.nom;
      b.setAttribute('aria-label', titreB + ' : ' + n + ' site' + (n > 1 ? 's' : '') + (nAl ? ', ' + nAl + ' en difficulté' : ', tous en ordre'));
      b.title = (g.c.exact ? g.c.adresse : g.c.nom) + ' — ' + g.sites.map(s => s.site.nom).join(', ');
      b.onclick = (ev) => { ev.stopPropagation(); ouvrirBulle(g, b); };
      calqueBalises.append(b);
      if (g.etat !== 'ok') {
        const al = g.sites.flatMap(s => s.alertes);
        // (lot 107) la raison en quelques mots : sa première proposition (« Ne répond plus », « système hors support ») —
        // couper à 42 lettres laissait « Ne répond plus, alor… » ; le détail est dans la bulle et dans « À traiter »
        const quoi = al.length === 1 ? raisonCourteCarte(al[0].raison) : al.length + ' alertes';
        // l'étiquette se clique comme sa balise : c'est souvent elle qu'on vise
        const t = el('button', 'cs-etiquette'); t.type = 'button'; t.dataset.etat = g.etat; t.tabIndex = -1;
        t.onclick = (ev) => { ev.stopPropagation(); ouvrirBulle(g, b); };
        const s = el('strong', null, titreB); t.append(s, ' · ' + quoi);
        // l'étiquette part vers l'intérieur de la carte
        if (pv.x > 55) t.style.right = 'calc(' + (100 - pv.x) + '% + 14px)'; else t.style.left = 'calc(' + pv.x + '% + 14px)';
        // (12/11) elle ne sort plus de la carte : sur une carte étroite, un long libellé se termine par « … »
        t.style.maxWidth = 'calc(' + (pv.x > 55 ? pv.x : 100 - pv.x) + '% - 20px)';
        t.title = titreB + ' · ' + (al.length === 1 ? String(al[0].raison) : quoi);
        t.style.top = pv.y + '%'; t.dataset.x = pv.x;
        calqueBalises.append(t);
      }
    }
    // (lot 107) une étiquette qui ne tient pas du côté de l'intérieur part du côté qui a le plus de place (Plomelin, à
    // 54 % de la largeur, n'avait que 46 % pour « système hors support ») ; sinon elle passe sur deux lignes (accueil.css)
    const largeurCalque = calqueBalises.clientWidth;
    for (const t of calqueBalises.querySelectorAll('.cs-etiquette')) {
      const x = parseFloat(t.dataset.x); if (!largeurCalque || isNaN(x)) continue;
      const aGauche = !!t.style.right, place = (cote) => largeurCalque * (cote ? x : 100 - x) / 100 - 20;
      t.style.whiteSpace = 'nowrap'; t.style.maxWidth = 'none';
      const naturelle = t.offsetWidth;
      t.style.whiteSpace = '';
      const cote = naturelle > place(aGauche) && place(!aGauche) > place(aGauche) ? !aGauche : aGauche;
      if (cote) { t.style.left = ''; t.style.right = 'calc(' + (100 - x) + '% + 14px)'; }
      else { t.style.right = ''; t.style.left = 'calc(' + x + '% + 14px)'; }
      t.style.maxWidth = 'calc(' + (cote ? x : 100 - x) + '% - 20px)';
    }
    /* (lot 133, « sur la carte, c'est un peu le bordel quand y'a plein d'alertes, le Missilien se retrouve dans l'eau »)
       Deux étiquettes voisines ne se chevauchent plus, et AUCUNE ne sort de la carte. Avant, une étiquette gênée glissait
       sous la précédente, jusqu'à six fois : autour de Quimper, la cinquième finissait sous le cadre, sur la mention des
       sources. Maintenant, les étiquettes qui se recouvrent en largeur forment une pile ; la pile s'écarte de part et
       d'autre de ses sites (vers le haut ET vers le bas), reste entre le haut de la carte et la mention des sources, et
       une étiquette éloignée de sa balise y est reliée par un trait fin de sa couleur. */
    // (les balises et les étiquettes se placent en % de la CARTE : le calque, sans hauteur propre, ne sert pas de repère)
    const cadreC = carte.getBoundingClientRect(), HC = cadreC.height, LC = cadreC.width;
    const HAUT = 6, BAS = HC - 24, ECART = 4;
    const etiqs = [...calqueBalises.querySelectorAll('.cs-etiquette')].map(t => {
      const r = t.getBoundingClientRect();
      return { t, h: r.height, g: r.left - cadreC.left, d: r.right - cadreC.left, y: parseFloat(t.style.top) / 100 * HC, x: parseFloat(t.dataset.x) / 100 * LC };
    }).filter(o => o.h && HC);
    // les piles : des étiquettes qui se recouvrent en largeur (de proche en proche)
    const piles = [];
    for (const o of etiqs.sort((a, b) => a.g - b.g)) {
      const p = piles.find(q => q.some(e => o.g < e.d + ECART && o.d > e.g - ECART));
      if (p) p.push(o); else piles.push([o]);
    }
    for (const p of piles) {
      p.sort((a, b) => a.y - b.y);
      for (const o of p) o.c = o.y;
      // on écarte deux à deux, chacune de la moitié du recouvrement, puis on garde la pile dans le cadre
      for (let tour = 0; tour < 80; tour++) {
        let bouge = false;
        for (let i = 1; i < p.length; i++) {
          const a = p[i - 1], b = p[i], mini = (a.h + b.h) / 2 + ECART, manque = mini - (b.c - a.c);
          if (manque > 0.5) { a.c -= manque / 2; b.c += manque / 2; bouge = true; }
        }
        for (const o of p) o.c = Math.min(Math.max(o.c, HAUT + o.h / 2), BAS - o.h / 2);
        if (!bouge) break;
      }
    }
    let liens = null;
    for (const o of etiqs) {
      o.t.style.top = o.c.toFixed(1) + 'px';
      if (Math.abs(o.c - o.y) < 9) continue;
      // le trait part de la balise et rejoint le bord de l'étiquette qui lui fait face
      if (!liens) { liens = svgEl('svg', { class: 'cs-liens', viewBox: '0 0 ' + LC.toFixed(1) + ' ' + HC.toFixed(1), preserveAspectRatio: 'none', 'aria-hidden': 'true' }); calqueBalises.prepend(liens); }
      const bordX = o.t.style.right ? o.d : o.g;
      liens.append(svgEl('line', { x1: o.x.toFixed(1), y1: o.y.toFixed(1), x2: bordX.toFixed(1), y2: o.c.toFixed(1), 'data-etat': o.t.dataset.etat }));
    }
    // les sites qu'on ne sait pas placer : on le dit, et on propose de les situer
    const zs = $a('#acSansCommune');
    zs.textContent = '';
    zs.hidden = !sans.length && !horsCadre.length;
    if (horsCadre.length) zs.append(el('p', 'acc-aide', horsCadre.length + ' site' + (horsCadre.length > 1 ? 's' : '') + ' placé' + (horsCadre.length > 1 ? 's' : '') + ' hors du cadre de la carte : ' + horsCadre.map(e => e.site.nom).join(', ') + '.'));
    if (sans.length) {
      // réglage à faire une fois pour toutes : replié, pour ne pas encombrer l'accueil
      const det = el('details'), som = el('summary');
      const enAlerte = sans.filter(e => e.etat !== 'ok').length;
      som.append(sans.length + ' site' + (sans.length > 1 ? 's' : '') + ' à placer sur la carte' + (enAlerte ? ', dont ' + enAlerte + ' en difficulté' : ''),
        el('span', 'acc-aide', ' — donnez leur adresse, Phare les placera à leur porte'));
      det.append(som);
      if (majCarte.ouvert) det.open = true;
      det.addEventListener('toggle', () => { majCarte.ouvert = det.open; });
      const ul = el('ul');
      for (const e of sans) {
        const li = el('li'), b = el('button', null, (e.etat !== 'ok' ? GLYPHE[e.etat] + ' ' : '') + 'Placer « ' + e.site.nom + ' »…');
        b.type = 'button'; b.onclick = () => situer(e.site);
        li.append(b); ul.append(li);
      }
      det.append(ul);
      zs.append(det);
    }
    const info = $a('#acCarteInfo');
    if (info) info.textContent = parCommune.size + ' communes';
  }

  /* Ce qu'on sait de l'emplacement d'un site, en toutes lettres : son adresse,
     la commune choisie, ou la commune devinée d'après son nom. */
  function ouEst(site) {
    const e = choisies[site.cidr] || ((dernier && dernier.communesSites) || {})[site.cidr];
    if (e && typeof e === 'object' && e.adresse) return { texte: e.adresse, exact: true };
    if (typeof e === 'string' && e) return { texte: 'Au centre de ' + e + ' (commune choisie, sans adresse)', exact: false };
    const c = geo && communeDuNom(site.nom);
    if (c) return { texte: 'Au centre de ' + c.nom + ', d’après son nom', exact: false };
    return { texte: 'Pas encore placé sur la carte', exact: false };
  }
  /* La bulle d'une balise : chaque site, son état, où il est, et deux gestes
     écrits en toutes lettres — ouvrir son plan, donner ou corriger son adresse.
     Un « ⋯ » de 30 pixels ne disait pas qu'il menait à l'adresse. */
  function ouvrirBulle(g, balise) {
    bulle.textContent = '';
    const tries = g.sites.slice().sort((a, b) => RANG[b.etat] - RANG[a.etat] || String(a.site.nom).localeCompare(String(b.site.nom), 'fr'));
    // les réseaux de la DG (même adresse, un routeur, des VLAN) : un bâtiment —
    // un plan pour tout le bâtiment, l'adresse une fois, et un onglet par réseau.
    // Deux sites voisins (Lycée-KBZ et Golf-KBZ) gardent chacun leur plan.
    const batiment = !!(window.PhareSite && window.PhareSite.unBatiment(g.sites.map(s => s.site)));
    const h = el('h3');
    h.append(el('span', null, batiment ? (window.PhareSite ? window.PhareSite.nomBatiment(g.sites.map(s => s.site)) : g.c.nom) + ' · ' + g.sites.length + ' réseaux'
      : (g.c.exact && g.sites.length === 1 ? g.sites[0].site.nom : g.c.nom)));
    const f = el('button', 'bouton-ic', '✕'); f.type = 'button'; f.setAttribute('aria-label', 'Fermer'); f.onclick = fermerBulle;
    h.append(f);
    bulle.append(h);
    if (batiment) {
      const ou = ouEst(g.sites[0].site), ligne = el('p', 'cs-ou cs-ou-bat');
      ligne.append(el('span', 'cs-ou-exact', '⌖ ' + ou.texte + ' — un bâtiment'));
      const adr = el('button', 'cs-adr', 'Modifier l’adresse'); adr.type = 'button';
      adr.setAttribute('aria-label', 'Modifier l’adresse du bâtiment, pour ses ' + g.sites.length + ' réseaux');
      adr.onclick = () => { fermerBulle(); situer(tries[0].site, tries.slice(1).map(s => s.site)); };
      ligne.append(adr);
      const pb = el('button', 'cs-plan-bat', 'Plan du bâtiment'); pb.type = 'button';
      pb.onclick = () => { fermerBulle(); appel('ouvrirPlanSite', tries[0].site); };
      bulle.append(ligne, pb);
    }
    const ul = el('ul');
    for (const s of tries) {
      const li = el('li', 'cs-site'), b = el('button', 'cs-site-nom');
      b.type = 'button';
      b.append(el('span', 'cs-g', GLYPHE[s.etat] || '✓'), el('span', 'cs-n', s.site.nom + (batiment ? ' · ' + s.site.cidr : '')), el('span', 'cs-quoi', s.alertes.length ? s.alertes.length + ' alerte' + (s.alertes.length > 1 ? 's' : '') : 'en ordre'));
      b.title = batiment ? 'Ouvrir le plan de ce réseau' : 'Ouvrir le plan du site';
      b.onclick = () => { fermerBulle(); appel('ouvrirPlanSite', s.site, batiment ? { reseau: s.site.cidr } : undefined); };
      li.append(b);
      if (!batiment) {
        const ou = ouEst(s.site);
        const ligne = el('p', 'cs-ou');
        ligne.append(el('span', ou.exact ? 'cs-ou-exact' : 'cs-ou-approx', (ou.exact ? '⌖ ' : '') + ou.texte));
        const adr = el('button', 'cs-adr', ou.exact ? 'Modifier l’adresse' : 'Donner l’adresse');
        adr.type = 'button'; adr.setAttribute('aria-label', (ou.exact ? 'Modifier l’adresse de ' : 'Donner l’adresse de ') + s.site.nom);
        adr.onclick = () => { fermerBulle(); situer(s.site); };
        ligne.append(adr);
        li.append(ligne);
      }
      ul.append(li);
    }
    bulle.append(ul);
    bulle.hidden = false;
    // à côté de la balise, du côté où il reste de la place
    const cr = carte.getBoundingClientRect(), br = balise.getBoundingClientRect();
    const x = br.left - cr.left + br.width / 2, y = br.top - cr.top + br.height / 2;
    bulle.style.left = bulle.style.right = bulle.style.top = bulle.style.bottom = '';
    if (x > cr.width * 0.55) bulle.style.right = (cr.width - x + 14) + 'px'; else bulle.style.left = (x + 14) + 'px';
    if (y > cr.height * 0.6) bulle.style.bottom = (cr.height - y - 10) + 'px'; else bulle.style.top = Math.max(6, y - 16) + 'px';
    const premier = bulle.querySelector('li button');
    if (premier) premier.focus({ preventScroll: true });
    bulle._balise = balise;
  }
  function fermerBulle() {
    if (!bulle || bulle.hidden) return;
    bulle.hidden = true;
    if (bulle._balise && document.body.contains(bulle._balise)) bulle._balise.focus();
  }
  document.addEventListener('click', (e) => { if (bulle && !bulle.hidden && !bulle.contains(e.target)) fermerBulle(); });
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && bulle && !bulle.hidden) { e.stopPropagation(); fermerBulle(); } });

  /* Placer un site : son adresse, cherchée par le serveur dans la Base Adresse
     Nationale (géocodeur de l'IGN), le pose exactement à sa porte. Sans
     internet, on se contente de la commune, choisie dans la liste de la carte.
     Le choix part au serveur comme tout réglage d'exploitation. */
  const PRECISION = { housenumber: 'numéro', street: 'rue', locality: 'lieu-dit', municipality: 'commune' };
  let dlg = null, choix = null, tempoAdr = null, rechercheN = 0, fermer = () => {}, focusAvant = null, siteSitue = null;
  // autres : les autres réseaux du même bâtiment, qui prennent la même adresse
  function situer(site, autres) {
    if (!geo) { chargerGeo().then(() => { if (geo) situer(site, autres); }); return; }
    if (!dlg) {
      dlg = el('div', 'dialogue'); dlg.id = 'dlgCommune'; dlg.hidden = true;
      dlg.setAttribute('role', 'dialog'); dlg.setAttribute('aria-modal', 'true'); dlg.setAttribute('aria-labelledby', 'dlgCommuneTitre');
      const f = el('form'); f.autocomplete = 'off';
      const tete = el('header', 'dl-tete'); const t = el('h2', null, 'Placer ce site sur la carte'); t.id = 'dlgCommuneTitre';
      const x = el('button', 'bouton-ic', '✕'); x.type = 'button'; x.setAttribute('aria-label', 'Fermer');
      tete.append(t, x);
      const corps = el('div', 'dl-corps');
      const nom = el('p', 'dl-note'); nom.id = 'dlgCommuneSite';
      const labA = el('label', 'dl-champ', 'Adresse du site'); labA.htmlFor = 'dlgAdresseChamp';
      const adr = el('input'); adr.type = 'text'; adr.id = 'dlgAdresseChamp'; adr.maxLength = 200;
      adr.placeholder = 'numéro, rue et commune — ex. 12 rue de Brest, Quimper';
      adr.setAttribute('aria-describedby', 'dlgAdresseAide');
      const aide = el('p', 'dl-fac', 'Les adresses proposées viennent de la Base Adresse Nationale (IGN), interrogée par le serveur de Phare.'); aide.id = 'dlgAdresseAide';
      const sug = el('ul', 'dl-suggestions'); sug.id = 'dlgAdresseRes'; sug.setAttribute('aria-label', 'Adresses proposées');
      const choisie = el('p', 'dl-choix'); choisie.id = 'dlgAdresseChoix'; choisie.hidden = true;
      const det = el('details', 'dl-repli'); det.id = 'dlgCommuneDet';
      const som = el('summary', null, 'ou seulement la commune (au centre de la commune, sans internet)');
      const lab = el('label', 'dl-champ', 'Commune'); lab.htmlFor = 'dlgCommuneChamp';
      const champ = el('input'); champ.type = 'text'; champ.id = 'dlgCommuneChamp'; champ.maxLength = 80; champ.setAttribute('list', 'dlgCommuneListe');
      champ.placeholder = 'Quimper, Brest, Carhaix-Plouguer…';
      const liste = el('datalist'); liste.id = 'dlgCommuneListe';
      for (const n of geo.noms) { const o = el('option'); o.value = n; liste.append(o); }
      det.append(som, lab, champ, liste);
      const err = el('p', 'dl-erreur'); err.id = 'dlgCommuneErreur'; err.hidden = true; err.setAttribute('role', 'alert');
      // (lot 290, « je peux rien faire sur les sites ») un site sans adresse n'ouvrait que ce dialogue : de quoi gagner sa
      // page, où il se renomme, se rattache à un autre site, ne compte plus comme site ou s'oublie
      const versPage = el('p', 'dl-note dl-vers-page');
      const bPage = el('button', 'bouton-lien', 'Ouvrir la page du site'); bPage.type = 'button'; bPage.id = 'dlgCommunePage';
      versPage.append(bPage, ' — pour le renommer, le rattacher à un autre site, ne plus le compter comme site ou l’oublier.');
      bPage.onclick = () => { const s = siteSitue; fermer(); if (s && window.ouvrirPlanSite) window.ouvrirPlanSite(s); };
      corps.append(nom, versPage, labA, adr, aide, sug, choisie, det, err);
      const pied = el('footer', 'dl-pied');
      const retirer = el('button', 'btn-secondaire', 'Retirer de la carte'); retirer.type = 'button'; retirer.id = 'dlgCommuneRetirer';
      const ann = el('button', 'btn-secondaire', 'Annuler'); ann.type = 'button';
      const ok = el('button', 'btn-primaire', 'Placer sur la carte'); ok.type = 'submit'; ok.id = 'dlgCommuneOk';
      pied.append(retirer, ann, ok);
      f.append(tete, corps, pied); dlg.append(f);
      document.body.append(dlg);
      /* Les dialogues de Phare ne deviennent visibles qu'avec la classe « ouvert »
         (fondu d'app.css). Sans elle, ce dialogue s'ouvrait TRANSPARENT, sur un
         voile tout aussi invisible qui avalait ensuite chaque clic de la page :
         « il ne se passe rien quand je clique ». */
      fermer = () => {
        const v = $a('#voile');
        dlg.classList.remove('ouvert'); if (v) v.classList.remove('ouvert');
        dlg.hidden = true; if (v) v.hidden = true;
        if (focusAvant && document.body.contains(focusAvant)) focusAvant.focus({ preventScroll: true });
      };
      x.onclick = fermer; ann.onclick = fermer;
      // le voile est partagé : un clic dessus ferme ce dialogue s'il est ouvert, sinon il fait ce qu'il faisait
      const voile = $a('#voile');
      if (voile) { const avant = voile.onclick; voile.onclick = (ev) => { if (!dlg.hidden) { fermer(); return; } if (avant) avant(ev); }; }
      dlg.addEventListener('keydown', (e) => {
        if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); fermer(); return; }
        // Tab reste dans le dialogue tant qu'il est ouvert
        if (e.key === 'Tab') {
          const f = [...dlg.querySelectorAll('button, input, summary, [tabindex]:not([tabindex="-1"])')].filter(n => !n.hidden && n.offsetParent !== null);
          if (!f.length) return;
          const i = f.indexOf(document.activeElement);
          if (e.shiftKey && i <= 0) { e.preventDefault(); f[f.length - 1].focus(); }
          else if (!e.shiftKey && i === f.length - 1) { e.preventDefault(); f[0].focus(); }
        }
      });

      // propositions au fil de la frappe ; une réponse en retard ne remplace pas une plus récente
      const montrer = (resultats, msg) => {
        sug.textContent = '';
        if (msg) { sug.append(el('li', 'dl-fac', msg)); return; }
        for (const r of resultats) {
          const li = el('li'), b = el('button'); b.type = 'button';
          b.append(el('span', null, r.libelle), el('span', 'dl-prec', PRECISION[r.precision] || r.precision || ''));
          b.onclick = () => {
            choix = { adresse: r.libelle, commune: r.commune, lon: r.lon, lat: r.lat };
            sug.textContent = ''; choisie.hidden = false; choisie.textContent = '✓ ' + r.libelle;
            adr.value = r.libelle; ok.focus();
          };
          li.append(b); sug.append(li);
        }
      };
      adr.addEventListener('input', () => {
        choix = null; choisie.hidden = true; err.hidden = true;
        clearTimeout(tempoAdr);
        const q = adr.value.trim();
        if (q.length < 4) { sug.textContent = ''; return; }
        tempoAdr = setTimeout(() => {
          const n = ++rechercheN;
          fetch('/api/geocoder?q=' + encodeURIComponent(q), { credentials: 'same-origin', cache: 'no-store' })
            .then(r => (r.ok ? r.json() : { resultats: [], erreur: 'HTTP ' + r.status }))
            .then(j => { if (n !== rechercheN) return; if (j.erreur) montrer([], j.erreur); else if (!(j.resultats || []).length) montrer([], 'Aucune adresse trouvée : précisez la commune.'); else montrer(j.resultats); })
            .catch(() => { if (n === rechercheN) montrer([], 'Recherche impossible : choisissez la commune ci-dessous.'); });
        }, 350);
      });
      // flèche basse : du champ aux propositions, puis de l'une à l'autre
      adr.addEventListener('keydown', (e) => { if (e.key === 'ArrowDown') { const b = sug.querySelector('button'); if (b) { e.preventDefault(); b.focus(); } } });
      sug.addEventListener('keydown', (e) => {
        const bs = [...sug.querySelectorAll('button')], i = bs.indexOf(document.activeElement);
        if (e.key === 'ArrowDown' && i < bs.length - 1) { e.preventDefault(); bs[i + 1].focus(); }
        if (e.key === 'ArrowUp') { e.preventDefault(); if (i > 0) bs[i - 1].focus(); else adr.focus(); }
      });

      const envoyer = (corpsCmd, local) => {
        // le site, et les autres réseaux du même bâtiment s'il y en a
        const cidrs = [dlg.dataset.cidr].concat(dlg.dataset.autres ? dlg.dataset.autres.split(',') : []);
        Promise.all(cidrs.map(cidr => Promise.resolve(appel('envoyerCommande', Object.assign({ type: 'localiser-site', cidr }, corpsCmd)))))
          .then(() => {
            for (const cidr of cidrs) { if (local) choisies[cidr] = local; else delete choisies[cidr]; }
            fermer(); majCarte(true);
            // la carte du réseau replace le site aussitôt
            document.dispatchEvent(new CustomEvent('phare:lieux'));
          })
          .catch(e => { err.hidden = false; err.textContent = 'Réglage refusé : ' + (e && e.message ? e.message : 'connexion requise ?'); });
      };
      f.onsubmit = (e) => {
        e.preventDefault();
        if (choix) { envoyer(choix, Object.assign({}, choix)); return; }
        if (champ.value.trim()) {
          const c = geo.index.get(norm(champ.value));
          if (!c) { err.hidden = false; err.textContent = 'Commune inconnue : choisissez-la dans la liste proposée.'; champ.focus(); return; }
          envoyer({ commune: c.nom }, c.nom); return;
        }
        err.hidden = false; err.textContent = 'Choisissez une adresse parmi les propositions, ou une commune.';
        adr.focus();
      };
      retirer.onclick = () => envoyer({}, null);
    }
    dlg.dataset.cidr = site.cidr; siteSitue = site;
    dlg.dataset.autres = (autres || []).map(s => s.cidr).join(',');
    choix = null; clearTimeout(tempoAdr); rechercheN++;
    $a('#dlgCommuneSite').textContent = '« ' + site.nom + ' » (' + site.cidr + ')' + ((autres || []).length
      ? ' et ' + (autres.length > 1 ? 'les ' + autres.length + ' autres réseaux' : 'l’autre réseau') + ' du bâtiment (' + autres.map(s => s.cidr).join(', ') + ')' : '');
    const actuel = choisies[site.cidr] || ((dernier && dernier.communesSites) || {})[site.cidr] || '';
    const estAdresse = actuel && typeof actuel === 'object';
    $a('#dlgAdresseChamp').value = estAdresse ? (actuel.adresse || '') : '';
    $a('#dlgAdresseRes').textContent = '';
    const ch = $a('#dlgAdresseChoix'); ch.hidden = !estAdresse; ch.textContent = estAdresse ? '✓ actuellement : ' + (actuel.adresse || '') : '';
    $a('#dlgCommuneChamp').value = estAdresse ? '' : actuel;
    $a('#dlgCommuneDet').open = !!actuel && !estAdresse;
    $a('#dlgCommuneRetirer').hidden = !actuel;
    $a('#dlgCommuneErreur').hidden = true;
    focusAvant = document.activeElement;
    const v = $a('#voile'); if (v) v.hidden = false;
    dlg.hidden = false;
    setTimeout(() => { dlg.classList.add('ouvert'); if (v) v.classList.add('ouvert'); $a('#dlgAdresseChamp').focus(); }, 10);
  }

  /* Carte ou liste : le tableau des sites et sous-réseaux reste à un clic */
  const btCarte = $a('#acModeCarte'), btListe = $a('#acModeListe');
  function mode(liste) {
    btCarte.setAttribute('aria-pressed', String(!liste)); btListe.setAttribute('aria-pressed', String(liste));
    carte.hidden = liste; $a('#acListe').hidden = !liste;
    try { localStorage.setItem('phare.accueil.sites', liste ? 'liste' : 'carte'); } catch (e) { /* navigation privée */ }
  }
  if (btCarte && btListe) {
    btCarte.onclick = () => mode(false);
    btListe.onclick = () => mode(true);
    mode(garde(() => localStorage.getItem('phare.accueil.sites'), '') === 'liste');
  }

  /* ------------------------------------------------------------- entrée --- */
  /* ---------------------------------------------- (lot 143) les ronds au choix --
     « ça serait pas mal qu'on puisse mettre ce qu'on veut à la place des bornes, ou switch ou autre » → « libre :
     choisir, ajouter, retirer ». Les cinq d'origine gardent leur carte et leur logique ; s'y ajoutent, sur le même
     modèle, une catégorie de la santé de l'infrastructure (Certificats, Sauvegarde, Téléphonie… : ses contrôles) ou une
     famille de machines (imprimantes, onduleurs, NAS… : sans alerte / en tout, comme les serveurs). 8 au plus, dans
     l'ordre choisi, retenus pour le compte (app.js, rondsPrefs). Au mur (mode télé), rien ne bouge : la télé emprunte
     trois de ces cartes et les remet à leur place ; l'ordre est réappliqué à l'état suivant. */
  // (ADRIA, fusion du 16/12) les ronds par défaut d'ADRIA (famille:bornes, famille:reseau) ne servaient qu'à montrer tout le
  // matériel au lieu du seul UniFi : depuis le lot 266, les ronds d'origine le font — on revient à eux
  const RONDS_ORIGINE = [['sites', '#bilanSites', 'Sites et liaisons'], ['serveurs', '#bilanServeurs', 'Serveurs'], ['bornes', '#bilanBornes', 'Bornes Wi-Fi'], ['switchs', '#bilanSwitchs', 'Switchs'], ['docker', '#bilanConteneurs', 'Docker']];
  const RONDS_DEFAUT = RONDS_ORIGINE.map(r => r[0]);
  const RONDS_MAX = 8;
  // (« Serveurs » a sa tuile ; « Toutes » et « Disparus » ne disent rien en rond)
  const FAMILLES_EXCLUES = new Set(['tous', 'disparus', 'serveurs']);
  const famillesRonds = () => garde(() => FAMILLES, []).filter(f => f && Array.isArray(f.types) && !FAMILLES_EXCLUES.has(f.cle));   // eslint-disable-line no-undef
  const ICONE_SANTE = 'M3 12h4l2-6 4 12 2-6h6';
  const ICONES_RONDS = {
    impr: 'M7 8V3h10v5M6 17H4v-6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v6h-2M7 14h10v7H7z',
    onduleurs: 'M13 2L5 13h6l-1 9 8-11h-6z',
    nas: 'M4 4h16v6H4zM4 14h16v6H4zM8 7h.01M8 17h.01',
    postes: 'M3 4h18v12H3zM8 20h8M12 16v4',
    appel: 'M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9M10 21h4',
    bornes: 'M2.5 9a14 14 0 0 1 19 0M6 12.5a9 9 0 0 1 12 0M9.5 16a4 4 0 0 1 5 0M12 19.5h.01',
    reseau: 'M3 7h18v10H3zM7 11h.01M11 11h.01M15 11h.01M7 14h10',
    routeurs: 'M12 3l8 4v6c0 4-3.5 7-8 8-4.5-1-8-4-8-8V7z',
    tel: 'M5 3h4l2 5-2.5 1.5a11 11 0 0 0 6 6L16 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 5a2 2 0 0 1 2-2',
    mobiles: 'M8 2h8a1 1 0 0 1 1 1v18a1 1 0 0 1-1 1H8a1 1 0 0 1-1-1V3a1 1 0 0 1 1-1zM12 18h.01',
    video: 'M3 7h12v10H3zM15 10l6-3v10l-6-3',
    paiement: 'M3 6h18v12H3zM3 10h18M7 15h4',
    metier: 'M14.7 6.3a4 4 0 0 0-5.4 5.4L3 18l3 3 6.3-6.3a4 4 0 0 0 5.4-5.4l-2.5 2.5-2.5-2.5z',
    gestion: 'M4 5h16v14H4zM8 9l3 3-3 3M13 15h3',
    batiment: 'M4 21V8l8-5 8 5v13M9 21v-6h6v6',
    autres: 'M12 3l9 5-9 5-9-5zM3 13l9 5 9-5',
  };
  /* (lot 146, « Machines surveillées, Disques des serveurs, Postes conformes, et tout autre info utile à voir en un seul
     coup d'œil ») des INDICATEURS faits des chiffres que Phare publie déjà : [clé, nom, pictogramme, ce que fait le clic] */
  // (des noms courts : un titre sur deux lignes descendait son anneau sous ceux des voisins ; le menu dit ce qu'ils comptent)
  const RONDS_INDICATEURS = [
    ['machines', 'Surveillance', 'M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z', 'Voir les machines surveillées qui ne répondent plus', 'machines surveillées qui répondent'],
    ['disques', 'Disques serveurs', 'M4 5h16v14H4zM4 13h16M8 16.5h.01M12 16.5h4', 'Voir les alertes de disque', 'serveurs sans disque presque plein'],
    ['postes', 'Postes à jour', 'M3 4h18v12H3zM8 20h8M12 16v4M8.5 10l2.5 2.5 4.5-4.5', 'Voir la conformité des postes', 'système encore suivi (GLPI)'],
    ['imprimantes', 'Consommables', 'M7 8V3h10v5M6 17H4v-6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v6h-2M7 14h10v7H7z', 'Voir les consommables à commander', 'imprimantes sans rien à commander'],
    ['dispo', 'Liaisons 30 jours', 'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1', 'Voir l’historique des incidents', 'sites à 99,9 % ou plus'],
  ];
  const indicateur = (cle) => RONDS_INDICATEURS.find(r => r[0] === cle);
  // (lot 146) « Conteneurs » de la santé ne compte que les versions à risque (0 sur 3, toujours) : la tuile Docker le dit
  const SANTE_EXCLUES = new Set(['Conteneurs']);
  const cartesRonds = new Map();   // clé → carte faite ici (santé, famille, indicateur)
  const rondOrigine = (cle) => RONDS_ORIGINE.find(r => r[0] === cle);
  const famDe = (cle) => famillesRonds().find(f => 'famille:' + f.cle === cle);
  const nomRond = (cle) => { const o = rondOrigine(cle); if (o) return o[2]; const ind = indicateur(cle); if (ind) return ind[1]; if (cle.startsWith('sante:')) return cle.slice(6); const f = famDe(cle); return f ? f.nom : cle; };
  const rondValide = (cle) => typeof cle === 'string' && (!!rondOrigine(cle) || !!indicateur(cle) || (/^sante:./.test(cle) && !SANTE_EXCLUES.has(cle.slice(6))) || !!famDe(cle));
  const egalDefaut = (l) => l.length === RONDS_DEFAUT.length && l.every((k, i) => k === RONDS_DEFAUT[i]);
  const listeRonds = () => { const l = [].concat(appel('rondsPrefs') || []).filter(rondValide).slice(0, RONDS_MAX); return l.length ? l : RONDS_DEFAUT.slice(); };
  const ecrireResume = (carte, phrase) => { const r = carte.querySelector('.bi-resume'); if (r.textContent !== phrase) r.textContent = phrase; carte.title = phrase; };
  const viderAnneau = (carte) => { const b = carte.querySelector('.bi-anneau'); b.textContent = ''; b._cle = ''; };
  function totalFamille(f, etat) {
    const types = new Set(f.types);
    const parType = Array.isArray(etat.parType) ? etat.parType : (etat.parCategorie || []).map(x => ({ type: x.systeme, total: x.nombre }));
    let total = 0, surv = 0;
    for (const x of parType) if (types.has(x.type)) { total += +x.total || 0; surv += +x.surveilles || 0; }
    return { total, surv, types };
  }
  function clicRond(cle) {
    if (cle.startsWith('sante:')) { const s = $a('#sante'); if (s) s.scrollIntoView({ block: 'start', behavior: 'smooth' }); return; }
    if (cle === 'machines') { filtrerMachines('injoignable', true, 'Les machines surveillées qui ne répondent plus.'); return; }
    if (cle === 'disques') {
      appel('basculerVue', 'alertes');
      const t = $a('#aTexte'); if (t) { t.value = 'disque'; t.dispatchEvent(new Event('input', { bubbles: true })); }
      return;
    }
    if (cle === 'postes') { appel('basculerVue', 'securite'); return; }
    if (cle === 'imprimantes') { const c = $a('[data-carte="consommables"]'); if (c && !c.hidden) c.scrollIntoView({ block: 'start', behavior: 'smooth' }); else filtrerMachines('', false, '', '', 'impr'); return; }
    if (cle === 'dispo') { ouvrirHistorique(); return; }
    const f = famDe(cle); if (f) filtrerMachines('', false, '', '', f.cle);
  }
  // (lot 146) les indicateurs : un nom court de machine, et l'anneau, le titre, le détail d'un coup
  const nomCourtM = (s) => { const n = String(s || '').split(' · ')[0]; return /^\d+\.\d+\.\d+\.\d+$/.test(n) ? n : n.split('.')[0]; };
  const pctCourt = (v) => String(Math.round(v * 100) / 100).replace('.', ',') + ' %';
  function rendreIndicateur(carte, cle, etat) {
    const poser = (n, unite, pluriel, etatB, titre, phrase) => { anneau(carte.querySelector('.bi-anneau'), n, unite, pluriel); titreBilan(carte, etatB, titre); ecrireResume(carte, phrase); };
    const vide = (phrase) => { viderAnneau(carte); titreBilan(carte, 'inconnu', '—'); carte.querySelector('.bi-glyphe').textContent = ''; ecrireResume(carte, phrase); };
    const pireParCible = (filtre) => { const m = new Map(); for (const a of (etat.alertes || [])) { if (!filtre(a)) continue; const p = m.get(a.cible); if (!p || (a.gravite === 'critique' && p.gravite !== 'critique')) m.set(a.cible, a); } return m; };
    if (cle === 'machines') {
      // celles qu'on a choisi de surveiller, qui répondent (hors de leurs heures de service, une machine éteinte ne compte pas)
      const mm = etat.machines || {}, tot = +mm.surveilles || 0, hs = Math.min(tot, +mm.surveillesInjoignables || 0);
      if (!tot) return vide('Aucune machine sous surveillance.');
      const muettes = [...pireParCible(a => /^injoignable/.test(String(a.type || ''))).values()];
      poser({ ok: tot - hs, alerte: 0, critique: hs }, 'machine', 'machines', hs ? 'critique' : 'ok', hs ? hs + (hs > 1 ? ' ne répondent plus' : ' ne répond plus') : 'Toutes répondent',
        hs ? (muettes.length ? muettes.slice(0, 3).map(a => nomCourtM(a.cibleNom || a.cible) + (a.cibleSite ? ' (' + a.cibleSite + ')' : '')).join(' · ') + (muettes.length > 3 ? '…' : '.') : plur(hs, 'machine') + ' sans réponse.')
          : plur(tot, 'machine surveillée', 'machines surveillées') + ', toutes répondent.');
      return;
    }
    if (cle === 'disques') {
      // un disque presque plein reste plein, pris en charge ou non : toutes ses alertes comptent
      const tot = +((etat.machines || {}).serveursSurveilles) || 0, pire = pireParCible(a => /^disque/.test(String(a.type || '')));
      const n = pire.size, nC = [...pire.values()].filter(a => a.gravite === 'critique').length, total = Math.max(tot, n);
      if (!total) return vide('Aucun serveur mesuré.');
      const bouts = [...pire.values()].sort((a, b) => (b.gravite === 'critique') - (a.gravite === 'critique')).slice(0, 3).map(a => {
        const mm = String(a.raison || '').match(/([A-Z]:)\s*(\d+)\s*%\s*libre/); return nomCourtM(a.cibleNom || a.cible) + (mm ? ' ' + mm[1] + ' ' + mm[2] + ' % libre' : '');
      });
      const prev = (etat.previsions || []).filter(p => p && p.jours != null && p.jours <= 60).sort((a, b) => a.jours - b.jours)[0];
      if (prev) bouts.push(nomCourtM(prev.nom) + ' ' + prev.lettre + ': plein dans ' + prev.jours + ' j');
      poser({ ok: total - n, alerte: n - nC, critique: nC }, 'serveur', 'serveurs', nC ? 'critique' : (n ? 'alerte' : 'ok'), n ? n + (n > 1 ? ' presque pleins' : ' presque plein') : 'En ordre',
        bouts.length ? bouts.join(' · ') + '.' : plur(total, 'serveur mesuré', 'serveurs mesurés') + ', aucun disque presque plein.');
      return;
    }
    if (cle === 'postes') {
      // le système suivi (Windows encore corrigé) ; le reste de la conformité dit dans le détail
      const c = etat.conformite; if (!c || !+c.postes) return vide('Conformité des postes pas encore calculée (GLPI).');
      const somme = (l) => (Array.isArray(l) ? l : []).reduce((s, x) => s + (+(x && x.n) || 0), 0);
      const tot = +c.postes, hs = Math.min(tot, somme(c.horsSupport)), bt = Math.min(tot - hs, somme(c.bientot));
      const bouts = (c.horsSupport || []).slice(0, 2).map(x => x.libelle + ' (' + x.n + ')');
      if (bt) bouts.push(bt + ' bientôt hors support');
      if (c.bitlocker && +c.bitlocker.non) bouts.push(c.bitlocker.non + ' sans BitLocker');
      if (+c.inventaireAncien) bouts.push(plur(+c.inventaireAncien, 'inventaire ancien', 'inventaires anciens'));
      if (+c.vnc) bouts.push(c.vnc + ' avec VNC');
      poser({ ok: tot - hs - bt, alerte: bt, critique: hs }, 'poste', 'postes', hs ? 'critique' : (bt ? 'alerte' : 'ok'), hs ? hs + ' hors support' : (bt ? bt + ' bientôt hors support' : 'Systèmes à jour'),
        bouts.length ? bouts.join(' · ') + '.' : plur(tot, 'poste') + ', tous à jour.');
      return;
    }
    if (cle === 'imprimantes') {
      const co = etat.consommables; if (!co || !+co.imprimantes) return vide('Aucune imprimante lue.');
      const liste = co.liste || [], tot = +co.imprimantes;
      const bas = co.imprimantesBas != null ? +co.imprimantesBas : new Set(liste.map(x => x.ip)).size;
      const vides = co.imprimantesVides != null ? +co.imprimantesVides : new Set(liste.filter(x => x.etat === 'vide').map(x => x.ip)).size;
      const total = Math.max(tot, bas), quoi = (x) => x.couleur || x.type || 'consommable';
      poser({ ok: total - bas, alerte: Math.max(0, bas - vides), critique: vides }, 'imprimante', 'imprimantes', vides ? 'critique' : (bas ? 'alerte' : 'ok'), bas ? bas + ' à commander' : 'En ordre',
        liste.length ? liste.slice(0, 3).map(x => x.nom + ' : ' + quoi(x) + (x.etat === 'vide' ? ' vide' : ' ' + x.pct + ' %')).join(' · ') + (+co.total > 3 ? ' · ' + plur(+co.total, 'consommable') + ' en tout' : '') + '.'
          : plur(tot, 'imprimante lue', 'imprimantes lues') + ', rien à commander.');
      return;
    }
    if (cle === 'dispo') {
      // la liaison de chaque site sur 30 jours (le même résumé que la carte « Tendance ») : au seuil « en ordre » ou dessous
      const l = dispo && dispo.liaisons, s = (dispo && dispo.seuils) || { ok: 99.9, alerte: 99 };
      if (!l || !Array.isArray(l.sites) || !l.sites.length) { chargerDispo(); return vide('Lecture des 30 derniers jours…'); }
      let ok = 0, al = 0, cr = 0;
      for (const x of l.sites) { const v = +x.disponibilite; if (v >= s.ok) ok++; else if (v >= s.alerte) al++; else cr++; }
      const pires = l.sites.filter(x => +x.disponibilite < s.ok).sort((a, b) => a.disponibilite - b.disponibilite).slice(0, 3);
      poser({ ok, alerte: al, critique: cr }, 'site', 'sites', cr ? 'critique' : (al ? 'alerte' : 'ok'), cr ? cr + ' sous ' + pctCourt(s.alerte) : (al ? al + ' sous ' + pctCourt(s.ok) : 'Toutes au-dessus de ' + pctCourt(s.ok)),
        (pires.length ? pires.map(x => x.nom + ' ' + pctCourt(x.disponibilite)).join(' · ') + ' · ' : '') + 'moyenne ' + pctCourt(l.disponibilite) + ' sur 30 j.');
    }
  }
  function carteRondNeuve(cle) {
    const art = el('article', 'bilan bilan-perso'); art.dataset.etat = 'inconnu'; art.dataset.rond = cle;
    const lib = el('span', 'bi-lib');
    const ic = svgEl('svg', { class: 'bi-ic', viewBox: '0 0 24 24', 'aria-hidden': 'true', focusable: 'false' });
    const ind = indicateur(cle);
    ic.append(svgEl('path', { d: ind ? ind[2] : (cle.startsWith('sante:') ? ICONE_SANTE : (ICONES_RONDS[cle.slice(8)] || ICONES_RONDS.autres)) }));
    lib.append(ic, document.createTextNode(nomRond(cle)));
    const hautB = el('div', 'bi-haut'), gl = el('span', 'bi-glyphe'); gl.setAttribute('aria-hidden', 'true'); hautB.append(gl, el('strong', 'bi-etat', '—'));
    const act = el('div', 'bi-actions'), bt = el('button', 'bi-bouton', ind ? ind[3] : (cle.startsWith('sante:') ? 'Voir la santé de l’infrastructure' : 'Voir les machines : ' + nomRond(cle))); bt.type = 'button';
    bt.onclick = () => clicRond(cle);
    act.append(bt);
    const tx = el('div', 'bi-textes'); tx.append(lib, hautB, el('p', 'bi-resume', 'Lecture en cours…'), act);
    art.append(el('div', 'bi-anneau'), tx);
    return art;
  }
  // une famille de machines : sans alerte en attente / en tout ; le détail nomme les premières en alerte
  function rendreRondFamille(carte, f, etat) {
    const { total: tot, surv, types } = totalFamille(f, etat);
    const pire = new Map();
    for (const a of (etat.alertes || [])) {
      if (a.silence || a.acquitte || !types.has(a.cibleType)) continue;
      const p = pire.get(a.cible); if (!p || (a.gravite === 'critique' && p.gravite !== 'critique')) pire.set(a.cible, a);
    }
    const nCrit = [...pire.values()].filter(a => a.gravite === 'critique').length, nAl = pire.size - nCrit, total = Math.max(tot, pire.size);
    if (!total) { viderAnneau(carte); titreBilan(carte, 'inconnu', 'Aucune'); carte.querySelector('.bi-glyphe').textContent = ''; ecrireResume(carte, 'Aucune machine de cette famille dans l’inventaire.'); return; }
    anneau(carte.querySelector('.bi-anneau'), { ok: total - pire.size, alerte: nAl, critique: nCrit }, 'machine', 'machines');
    let etatB = 'ok', titre = 'En ordre';
    if (nCrit) { etatB = 'critique'; titre = nCrit + ' en difficulté'; } else if (nAl) { etatB = 'alerte'; titre = nAl + ' à surveiller'; }
    titreBilan(carte, etatB, titre);
    const nomC = (a) => { const n = String(a.cibleNom || a.cible || '').split(' · ')[0]; return /^\d+\.\d+\.\d+\.\d+$/.test(n) ? n : n.split('.')[0]; };
    const tri = [...pire.values()].sort((a, b) => (b.gravite === 'critique') - (a.gravite === 'critique'));
    ecrireResume(carte, tri.length ? tri.slice(0, 3).map(a => nomC(a) + ' : ' + raisonCourteCarte(a.raison)).join(' · ') + (tri.length > 3 ? '…' : '.')
      : plur(total, 'machine') + (surv ? ', dont ' + plur(surv, 'surveillée', 'surveillées') : '') + ', aucune en alerte.');
  }
  // une catégorie de la santé de l'infrastructure : ses contrôles ; le détail nomme ceux en défaut
  function rendreRondSante(carte, nom, etat) {
    const c = (etat.categories || []).find(x => x.nom === nom);
    if (!c) { viderAnneau(carte); titreBilan(carte, 'inconnu', '—'); carte.querySelector('.bi-glyphe').textContent = ''; ecrireResume(carte, 'Aucun contrôle « ' + nom + ' » en ce moment.'); return; }
    const n = { ok: +c.ok || 0, alerte: +c.alerte || 0, critique: +c.critique || 0 };
    anneau(carte.querySelector('.bi-anneau'), n, 'contrôle', 'contrôles');
    let etatB = 'ok', titre = 'En ordre';
    if (n.critique) { etatB = 'critique'; titre = n.critique + ' en défaut'; } else if (n.alerte) { etatB = 'alerte'; titre = n.alerte + ' à surveiller'; }
    titreBilan(carte, etatB, titre);
    const def = (etat.controles || []).filter(x => x.categorie === nom && x.etat && x.etat !== 'ok').sort((a, b) => (RANG[b.etat] || 0) - (RANG[a.etat] || 0));
    ecrireResume(carte, def.length ? def.slice(0, 3).map(x => String(x.libelle || x.id) + (x.raison ? ' — ' + raisonCourteCarte(x.raison) : '')).join(' · ') + (def.length > 3 ? '…' : '.')
      : plur(n.ok, 'contrôle') + ' en ordre.');
  }
  // les cartes dans l'ordre choisi ; les cartes d'origine non choisies, cachées, en fin de panneau (le filet entre deux
  // ronds se pose sur le suivant : une carte cachée devant le premier en ferait naître un au bord)
  function appliquerRonds() {
    const boite = $a('#vueEnsemble .ve-tuiles'), liste = listeRonds();
    if (!boite || document.documentElement.classList.contains('mode-tele')) return liste;
    const voulues = [];
    for (const cle of liste) {
      const o = rondOrigine(cle);
      let c = o ? $a(o[1]) : cartesRonds.get(cle);
      if (!c && !o) { c = carteRondNeuve(cle); cartesRonds.set(cle, c); }
      if (c && !voulues.includes(c)) voulues.push(c);
    }
    for (const [k, c] of [...cartesRonds]) if (!voulues.includes(c)) { c.remove(); cartesRonds.delete(k); }
    const restes = RONDS_ORIGINE.map(r => $a(r[1])).filter(c => c && !voulues.includes(c));
    const ordre = voulues.concat(restes), ici = [...boite.children].filter(x => x.classList.contains('bilan'));
    if (ici.length !== ordre.length || ici.some((c, i) => c !== ordre[i])) for (const c of ordre) boite.append(c);
    for (const c of voulues) c.hidden = false;
    for (const c of restes) c.hidden = true;
    boite.dataset.ronds = String(voulues.length);
    return liste;
  }
  function remplirRond(carte, cle, etat) {
    try { if (indicateur(cle)) rendreIndicateur(carte, cle, etat); else if (cle.startsWith('sante:')) rendreRondSante(carte, cle.slice(6), etat); else { const f = famDe(cle); if (f) rendreRondFamille(carte, f, etat); } }
    catch (e) { /* un rond illisible n'empêche pas les autres */ }
  }
  /* (ADRIA, 23/12, « choisir les petits ronds qu'on souhaite voir apparaître » sur la télé) la carte d'un rond, pour qui veut son anneau
     et ses mots : la télé (tele.js) et son réglage (assistant.js). Celles d'origine sont dans la page, à jour même cachées ; les
     autres sont tenues ici, hors de la page, sans toucher aux ronds de l'accueil. */
  const cartesTele = new Map();
  function carteTele(cle, etat) {
    const o = rondOrigine(cle); if (o) return $a(o[1]);
    if (!rondValide(cle)) return null;
    let c = cartesTele.get(cle); if (!c) { c = carteRondNeuve(cle); cartesTele.set(cle, c); }
    if (etat) remplirRond(c, cle, etat);
    return c;
  }
  let signatureRonds = '';
  function rendreRondsPerso(etat, focus) {
    construireRondsUi();
    const liste = appliquerRonds();
    if (etat) for (const [cle, carte] of cartesRonds) remplirRond(carte, cle, etat);
    // en édition, les commandes ne sont refaites que si la rangée a changé (ou après un geste) : refaites à chaque état
    // (toutes les 5 s), elles feraient perdre le clavier
    const sig = liste.join('|');
    if (enEdition && (focus || sig !== signatureRonds)) majEdition(focus);
    signatureRonds = sig;
  }
  /* (lot 144, « j'aurais plus vu la sélection directement sur les ronds eux-mêmes, et pour en ajouter plus aussi » — sur
     maquettes, il a pris « B — remplacer sur place ») « Personnaliser les ronds » passe la rangée EN ÉDITION : le titre de
     chaque rond devient un menu (le remplacer par un autre), ✕ le retire, la poignée ⠿ le déplace (à la souris, ou aux
     flèches gauche/droite), la tuile « + Ajouter un rond » en bout de rangée ouvre le même menu ; « Terminé » en sort.
     Chaque geste s'applique et s'enregistre aussitôt. Les commandes n'existent que dans la rangée de la vue d'ensemble :
     la télé, qui emprunte trois cartes, n'en voit rien (règles CSS sous .ve-tuiles.en-edition). Remplace le réglage en
     liste du lot 143. */
  let btRonds = null, aideRonds = null, razRonds = null, enEdition = false, tuilePlus = null, menuRonds = null;
  function construireRondsUi() {
    const titre = $a('#vueEnsemble .ac-titre');
    if (btRonds || !titre) return;
    btRonds = el('button', 've-perso-bt'); btRonds.type = 'button'; btRonds.id = 'btRonds';
    aideRonds = el('span', 've-perso-aide'); aideRonds.hidden = true;
    razRonds = el('button', 'lien-txt ve-perso-raz', 'Revenir aux ronds par défaut'); razRonds.type = 'button'; razRonds.hidden = true;
    razRonds.onclick = () => reglerRonds(RONDS_DEFAUT.slice(), { plus: true });
    titre.append(btRonds, aideRonds, razRonds);
    libelleBtRonds();
    btRonds.onclick = () => basculerEdition(!enEdition);
  }
  function libelleBtRonds() {
    btRonds.textContent = '';
    const ic = svgEl('svg', { viewBox: '0 0 24 24', 'aria-hidden': 'true', focusable: 'false' });
    ic.append(svgEl('path', { d: enEdition ? 'M5 12.5l4.5 4.5L19 7.5' : 'M4 7h9M17 7h3M4 17h3M11 17h9M15 5v4M9 15v4' }));
    // (lot 281) « Personnaliser l'accueil » : les ronds, et dans l'en-tête l'encart « Bonjour » (son décor, le prénom)
    btRonds.append(ic, document.createTextNode(enEdition ? 'Terminé' : 'Personnaliser l’accueil'));
    btRonds.setAttribute('aria-pressed', String(enEdition));
  }
  function basculerEdition(oui) {
    if (oui && document.documentElement.classList.contains('mode-tele')) return;
    enEdition = !!oui; fermerMenuRonds();
    const boite = $a('#vueEnsemble .ve-tuiles'); if (boite) boite.classList.toggle('en-edition', enEdition);
    libelleBtRonds();
    aideRonds.hidden = !enEdition;
    aideRonds.textContent = appel('prefsDuCompte') ? 'retenu pour votre compte' : 'retenu dans ce navigateur';
    btRonds.title = enEdition ? 'Cliquez le titre d’un rond pour le remplacer, ✕ pour le retirer, ⠿ pour le déplacer ; l’encart et le prénom se règlent sous la date' : '';
    if (window.PhareBonjour) window.PhareBonjour.edition(enEdition);   // (lot 281) la rangée « Encart · Prénom » de l'en-tête
    majEdition();
  }
  /* (lot 145, « une animation où on voit vraiment la carte avec le petit rond se déplacer pour changer l'ordre ») chaque
     changement GLISSE : on note où était chaque carte, on range, puis chacune part de son ancienne place vers la nouvelle
     (des transformations seules : sans carte graphique, rien d'autre ne bouge) ; un rond ajouté apparaît en grandissant.
     Rien de tout cela pour qui a demandé moins d'animations à son système. */
  const moinsDAnimations = () => !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
  const ANIM_RONDS = 'transform .32s cubic-bezier(.2,.8,.2,1)';
  function positionsRonds() {
    const m = new Map(), boite = $a('#vueEnsemble .ve-tuiles'); if (!boite) return m;
    for (const c of boite.querySelectorAll(':scope > .bilan')) if (!c.hidden) m.set(c, c.getBoundingClientRect());
    const p = boite.querySelector(':scope > .re-plus'); if (p) m.set('plus', p.getBoundingClientRect());
    return m;
  }
  function animerRonds(avant) {
    const boite = $a('#vueEnsemble .ve-tuiles'); if (!boite || moinsDAnimations()) return;
    for (const c of boite.querySelectorAll(':scope > .bilan, :scope > .re-plus')) {
      if (c.hidden) continue;
      const r = c.getBoundingClientRect(), a = avant.get(c.classList.contains('re-plus') ? 'plus' : c);
      c.style.transition = 'none';
      if (a) {
        const dx = a.left - r.left, dy = a.top - r.top;
        if (Math.abs(dx) < 1 && Math.abs(dy) < 1) { c.style.transition = ''; continue; }
        c.style.transform = 'translate(' + dx + 'px, ' + dy + 'px)';
      } else { c.style.transform = 'scale(.9)'; c.style.opacity = '0'; }
      void c.offsetWidth;
      c.style.transition = ANIM_RONDS + ', opacity .25s ease';
      c.style.transform = ''; c.style.opacity = '';
      let fait = false; const fin = () => { if (fait) return; fait = true; c.style.transition = ''; };
      c.addEventListener('transitionend', fin, { once: true }); setTimeout(fin, 450);
    }
  }
  function reglerRonds(l, focus) {
    const boite = $a('#vueEnsemble .ve-tuiles'); if (boite) boite.classList.add('ronds-poses');
    const avant = positionsRonds();
    appel('rondsPrefs', egalDefaut(l) ? [] : l);
    rendreRondsPerso(dernier, focus || {});
    animerRonds(avant);
  }
  // les commandes de chaque rond affiché, refaites après chaque geste ; le clavier revient où il était
  function majEdition(focus) {
    const boite = $a('#vueEnsemble .ve-tuiles'); if (!boite) return;
    fermerMenuRonds();
    for (const x of boite.querySelectorAll('.re-cmd')) x.remove();
    tuilePlus = null;
    const liste = listeRonds();
    if (razRonds) razRonds.hidden = !enEdition || egalDefaut(liste);
    if (!enEdition) return;
    const cartes = [...boite.querySelectorAll(':scope > .bilan')].filter(c => !c.hidden);
    cartes.forEach((carte, i) => {
      const cle = liste[i]; if (!cle) return;
      const nom = nomRond(cle);
      // le titre, en menu : le même pictogramme et le même nom, et ▾
      const menu = el('button', 're-cmd re-menu'); menu.type = 'button'; menu.dataset.rond = cle;
      const lib = carte.querySelector('.bi-lib'); if (lib) for (const n of lib.childNodes) menu.append(n.cloneNode(true));
      menu.setAttribute('aria-haspopup', 'dialog'); menu.setAttribute('aria-expanded', 'false');
      menu.setAttribute('aria-label', '« ' + nom + ' » : le remplacer par un autre rond');
      menu.onclick = () => { if (menuRonds && menuRonds.ancre === menu) { fermerMenuRonds(); return; } ouvrirMenuRonds(menu, 'remplacer', cle); };
      (carte.querySelector('.bi-textes') || carte).prepend(menu);
      // retirer
      const x = el('button', 're-cmd re-x', '✕'); x.type = 'button'; x.dataset.rond = cle;
      x.setAttribute('aria-label', 'Retirer « ' + nom + ' »'); x.title = 'Retirer ce rond'; x.disabled = liste.length <= 1;
      x.onclick = () => { const voisin = liste[i + 1] || liste[i - 1]; reglerRonds(liste.filter(k => k !== cle), { cle: voisin, quoi: 're-x' }); };
      // déplacer : glisser la poignée, ou flèches gauche / droite
      const p = el('button', 're-cmd re-poignee', '⠿'); p.type = 'button'; p.dataset.rond = cle;
      p.setAttribute('aria-label', 'Déplacer « ' + nom + ' » : flèches gauche et droite, ou glisser'); p.title = 'Glisser pour déplacer';
      p.onkeydown = (ev) => {
        const j = ev.key === 'ArrowLeft' ? i - 1 : (ev.key === 'ArrowRight' ? i + 1 : null);
        if (j == null) return;
        ev.preventDefault();
        if (j < 0 || j >= liste.length) return;
        const l = liste.slice(); l.splice(j, 0, l.splice(i, 1)[0]); reglerRonds(l, { cle, quoi: 're-poignee' });
      };
      p.onpointerdown = (ev) => glisserRond(ev, carte, i, liste, cartes);
      carte.append(x, p);
    });
    if (liste.length < RONDS_MAX) {
      tuilePlus = el('button', 're-cmd re-plus'); tuilePlus.type = 'button';
      tuilePlus.setAttribute('aria-haspopup', 'dialog'); tuilePlus.setAttribute('aria-expanded', 'false');
      const rond = el('span', 're-plus-rond', '+'); rond.setAttribute('aria-hidden', 'true');
      tuilePlus.append(rond, el('span', null, 'Ajouter un rond'), el('small', null, liste.length + ' sur ' + RONDS_MAX));
      tuilePlus.onclick = () => { if (menuRonds && menuRonds.ancre === tuilePlus) { fermerMenuRonds(); return; } ouvrirMenuRonds(tuilePlus, 'ajout', null); };
      boite.append(tuilePlus);
    }
    if (!focus) return;
    let c = null;
    if (focus.plus) c = tuilePlus;
    else if (focus.cle) { c = boite.querySelector('.' + focus.quoi + '[data-rond="' + CSS.escape(focus.cle) + '"]'); if (c && c.disabled) c = boite.querySelector('.re-menu[data-rond="' + CSS.escape(focus.cle) + '"]'); }
    if (!c) c = tuilePlus || btRonds;
    c.focus();
  }
  /* glisser un rond par sa poignée (lot 145) : la carte suit la souris, ses voisines S'ÉCARTENT en glissant pour lui
     faire place à mesure qu'elle avance ; lâchée, elle rejoint sa place en glissant, puis la rangée se range sans bouger */
  function glisserRond(ev, carte, i, liste, cartes, fini) {   // (fini : à qui rendre le nouvel ordre ; sans lui, ce sont les ronds de l'accueil)
    if (ev.button !== 0) return;
    ev.preventDefault();
    const poignee = ev.currentTarget, doux = !moinsDAnimations();
    try { poignee.setPointerCapture(ev.pointerId); } catch (e) { /* tant pis */ }
    if (carte.parentElement) carte.parentElement.classList.add('ronds-poses');   // (pas d'apparition rejouée au rangement)
    for (const c of cartes) { c.style.transition = 'none'; c.style.transform = ''; c.style.opacity = ''; }   // (une glissade en cours : posée)
    const places = cartes.map(c => c.getBoundingClientRect());   // les places, dans l'ordre d'avant
    const x0 = ev.clientX; let cible = i, aBouge = false;
    carte.classList.add('re-glisse'); carte.style.transition = 'none';
    for (const c of cartes) if (c !== carte) c.style.transition = doux ? ANIM_RONDS : 'none';
    const decaler = () => {
      cartes.forEach((c, k) => {
        if (c === carte) return;
        let n = k;
        if (i < cible && k > i && k <= cible) n = k - 1;
        else if (cible < i && k >= cible && k < i) n = k + 1;
        c.style.transform = n === k ? '' : 'translateX(' + (places[n].left - places[k].left) + 'px)';
      });
    };
    const bouge = (e) => {
      aBouge = true;
      carte.style.transform = 'translateX(' + (e.clientX - x0) + 'px)';
      // la place visée : celle dont le milieu est le plus près du milieu de la carte tenue
      const milieu = places[i].left + places[i].width / 2 + (e.clientX - x0);
      let k = i, best = Infinity;
      places.forEach((p, j) => { const dd = Math.abs(p.left + p.width / 2 - milieu); if (dd < best) { best = dd; k = j; } });
      if (k !== cible) { cible = k; decaler(); }
    };
    const fin = () => {
      poignee.removeEventListener('pointermove', bouge); poignee.removeEventListener('pointerup', fin); poignee.removeEventListener('pointercancel', fin);
      const ranger = () => {
        for (const c of cartes) { c.style.transition = 'none'; c.style.transform = ''; }
        carte.classList.remove('re-glisse');
        if (cible !== i) { const l = liste.slice(); l.splice(cible, 0, l.splice(i, 1)[0]); if (fini) fini(l, liste[i]); else { appel('rondsPrefs', egalDefaut(l) ? [] : l); rendreRondsPerso(dernier, { cle: liste[i], quoi: 're-poignee' }); } }
        requestAnimationFrame(() => { for (const c of cartes) c.style.transition = ''; });
      };
      if (doux && aBouge) {
        carte.style.transition = ANIM_RONDS;
        carte.style.transform = 'translateX(' + (places[cible].left - places[i].left) + 'px)';
        let fait = false; const une = () => { if (fait) return; fait = true; ranger(); };
        carte.addEventListener('transitionend', une, { once: true }); setTimeout(une, 400);
      } else ranger();
    };
    poignee.addEventListener('pointermove', bouge); poignee.addEventListener('pointerup', fin); poignee.addEventListener('pointercancel', fin);
  }
  // tout ce qui peut être un rond : les tuiles d'origine, la santé de l'infrastructure, les familles de machines
  function catalogueRonds(etat) {
    const items = RONDS_ORIGINE.map(r => ({ groupe: 'Tuiles de Phare', cle: r[0], nom: r[2], detail: '' }));
    // (lot 146) les indicateurs, juste après
    for (const r of RONDS_INDICATEURS) items.push({ groupe: 'Indicateurs', cle: r[0], nom: r[1], detail: r[4] });
    for (const c of (etat.categories || [])) if (c && c.nom && !SANTE_EXCLUES.has(c.nom)) items.push({ groupe: 'Santé de l’infrastructure', cle: 'sante:' + c.nom, nom: c.nom, detail: plur((+c.ok || 0) + (+c.alerte || 0) + (+c.critique || 0), 'contrôle') });
    for (const f of famillesRonds()) { const n = totalFamille(f, etat).total; if (n > 0) items.push({ groupe: 'Familles de machines', cle: 'famille:' + f.cle, nom: f.nom, detail: nb(n) + (n > 1 ? ' machines' : ' machine') }); }
    return items;
  }
  const sansAccent = (s) => String(s).normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
  // le menu : une recherche, puis les ronds par groupe (ceux déjà affichés n'y sont pas, sauf celui qu'on remplace, ✓)
  function ouvrirMenuRonds(ancre, mode, cle) {
    fermerMenuRonds();
    const vue = $a('#vueEnsemble'), liste = listeRonds(), etat = dernier || {};
    const pop = el('div', 're-pop'); pop.setAttribute('role', 'dialog');
    const titreM = mode === 'ajout' ? 'Ajouter un rond' : 'Remplacer « ' + nomRond(cle) + ' »';
    pop.setAttribute('aria-label', titreM);
    const champ = document.createElement('input'); champ.className = 're-cherche'; champ.type = 'search'; champ.autocomplete = 'off';
    champ.placeholder = mode === 'ajout' ? 'Chercher un rond (imprimantes, certificats…)' : 'Remplacer « ' + nomRond(cle) + ' » par…';
    champ.setAttribute('aria-label', champ.placeholder);
    const corps = el('div', 're-liste');
    const tous = catalogueRonds(etat).filter(it => it.cle === cle || !liste.includes(it.cle));
    const choisir = (k) => {
      fermerMenuRonds();
      if (k === cle) { ancre.focus(); return; }
      reglerRonds(mode === 'ajout' ? liste.concat(k) : liste.map(x => x === cle ? k : x), { cle: k, quoi: 're-menu' });
    };
    const remplir = () => {
      corps.textContent = '';
      const q = sansAccent(champ.value.trim());
      let groupe = null, n = 0;
      for (const it of tous) {
        if (q && !sansAccent(it.nom + ' ' + it.groupe).includes(q)) continue;
        if (it.groupe !== groupe) { groupe = it.groupe; corps.append(el('h4', 're-g', groupe)); }
        const b = el('button', 're-o'); b.type = 'button'; b.dataset.rond = it.cle;
        if (it.cle === cle) { b.classList.add('re-actuel'); b.setAttribute('aria-current', 'true'); }
        const pt = el('i'); pt.setAttribute('aria-hidden', 'true');
        b.append(pt, el('span', null, it.nom), el('small', null, it.detail));
        b.onclick = () => choisir(it.cle);
        corps.append(b); n++;
      }
      if (!n) corps.append(el('p', 're-rien', 'Aucun rond ne correspond.'));
    };
    champ.oninput = remplir;
    pop.onkeydown = (ev) => {
      if (ev.key === 'Escape') { ev.preventDefault(); fermerMenuRonds(); ancre.focus(); return; }
      if (ev.key === 'ArrowDown' || ev.key === 'ArrowUp') {
        const bs = [...corps.querySelectorAll('.re-o')]; if (!bs.length) return;
        ev.preventDefault();
        const k = bs.indexOf(document.activeElement);
        const j = ev.key === 'ArrowDown' ? (k < 0 ? 0 : Math.min(bs.length - 1, k + 1)) : k - 1;
        (j < 0 ? champ : bs[j]).focus();
        return;
      }
      if (ev.key === 'Enter' && document.activeElement === champ) { const b0 = corps.querySelector('.re-o'); if (b0) { ev.preventDefault(); b0.click(); } }
    };
    pop.append(champ, corps); remplir();
    vue.append(pop);
    const rv = vue.getBoundingClientRect(), ra = ancre.getBoundingClientRect();
    pop.style.left = Math.max(0, Math.min(ra.left - rv.left + ra.width / 2 - pop.offsetWidth / 2, rv.width - pop.offsetWidth)) + 'px';
    pop.style.top = (ra.bottom - rv.top + 8) + 'px';
    ancre.setAttribute('aria-expanded', 'true');
    menuRonds = { pop, ancre };
    setTimeout(() => document.addEventListener('pointerdown', dehorsMenuRonds, true), 0);
    champ.focus();
  }
  function dehorsMenuRonds(ev) { if (menuRonds && !menuRonds.pop.contains(ev.target) && !menuRonds.ancre.contains(ev.target)) fermerMenuRonds(); }
  function fermerMenuRonds() {
    document.removeEventListener('pointerdown', dehorsMenuRonds, true);
    if (!menuRonds) return;
    menuRonds.pop.remove();
    if (menuRonds.ancre.isConnected) menuRonds.ancre.setAttribute('aria-expanded', 'false');
    menuRonds = null;
  }

  window.PhareAccueil = {
    // (ADRIA, 23/12) les ronds de la télé : ce qui peut en être un, son nom, sa carte, et la même façon de les déplacer
    rondsTele: { max: RONDS_MAX, catalogue: (etat) => catalogueRonds(etat || dernier || {}), nom: nomRond, valide: rondValide, carte: carteTele, glisser: glisserRond },
    // donner l'adresse d'un site, depuis la liste des sites, son plan ou la carte du réseau
    situer(site, autres) { chargerGeo().then(() => { if (geo) situer(site, autres); }); },
    /* (lot 241, « déplacer les sites à la souris sur la carte pour les mettre vraiment sur le bâtiment, et que tu m'adaptes
       l'adresse ») un site posé à la main sur la carte : sa position exacte et l'adresse la plus proche ; tous les réseaux posés
       au même endroit (les réseaux d'un même bâtiment) suivent. Rend vrai si le serveur l'a pris (connexion demandée au besoin). */
    deplacer(cidrs, lieu) {
      const corps = { adresse: String(lieu.adresse || ''), commune: String(lieu.commune || ''), lon: +lieu.lon, lat: +lieu.lat };
      return Promise.all(cidrs.map(cidr => Promise.resolve(appel('envoyerCommande', Object.assign({ type: 'localiser-site', cidr }, corps)))))
        .then(r => {
          const ok = r.length > 0 && r.every(Boolean);
          if (ok) { for (const cidr of cidrs) choisies[cidr] = Object.assign({}, corps); majCarte(true); document.dispatchEvent(new CustomEvent('phare:lieux')); }
          return ok;
        });
    },
    ouEst: (site) => ouEst(site),
    // le résumé des incidents (disponibilité des liaisons par site) : pour le plan d'un site
    dispo: () => dispo,
    /* Pour la carte du réseau : où se trouve chaque site, en longitude et
       latitude — son adresse si on l'a, sinon le centre de sa commune. */
    lieux(etat) {
      return chargerGeo().then(() => {
        if (!geo) return null;
        return etatsSites(etat).map(e => {
          const r = emplacement(e.site, etat);
          if (!r) return Object.assign({}, e, { lieu: null });
          const ll = r.exact ? (() => { const v = choisies[e.site.cidr] || (etat.communesSites || {})[e.site.cidr]; return { lon: +v.lon, lat: +v.lat }; })() : geo.inv(r.x, r.y);
          return Object.assign({}, e, { lieu: { lon: ll.lon, lat: ll.lat, exact: !!r.exact, devine: !!r.devine, commune: r.nom, adresse: r.adresse || '' } });
        });
      });
    },
    rendre(etat) {
      dernier = etat;
      majDate(etat);
      rendreBilanSites(etat);
      rendreBilanServeurs(etat);
      rendreBadge(etat);
      etatDatacenters(etat);
      rendreTuilesUnifi(etat);
      rendreBilanConteneurs(etat);
      rendreRondsPerso(etat);   // (lot 143) les ronds choisis, dans leur ordre
      rendrePhrase(etat);
      if (window.PhareBonjour) window.PhareBonjour.rendre(etat);   // (lot 281) l'encart « Bonjour » (rien n'est redessiné si rien ne change)
      rendreEcheances(etat);
      rendreTendance();
      rendreReseau(etat);
      majOnglets(etat);
      chargerDispo();
      if (!$a('#vueEnsemble').hidden) majCarte(false);
    },
    // (lot 143) le compte a changé, ou ses choix sont arrivés : les ronds réappliqués (lot 281 : et l'encart, son prénom, son décor)
    ronds() { rendreRondsPerso(dernier); if (window.PhareBonjour) window.PhareBonjour.rendre(dernier); }
  };
  // (lot 143) les choix du compte, lus dès l'ouverture : les ronds se rangent dès qu'ils arrivent (lot 281 : l'encart aussi)
  Promise.resolve(appel('chargerPrefsCompte')).then(() => { rendreRondsPerso(dernier); if (window.PhareBonjour) window.PhareBonjour.rendre(dernier); }, () => {});
})();
