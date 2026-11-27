/* Phare — historique des incidents et disponibilité (onglet Alertes).

   Ce qui a sonné, combien de temps, qui s'en est occupé, et ce que cela a coûté
   en disponibilité, par machine et par site : les rapports qu'on demandait à
   Centreon. Le calcul est fait par le serveur (moteur\Incidents.ps1, route
   /api/incidents), relu dans le journal ; cette page l'affiche, le filtre et
   l'exporte.

   Script classique chargé APRÈS app.js : tout vit dans une fonction anonyme —
   une « const » de premier niveau qui reprendrait un nom d'app.js ou de
   carte.js empêcherait la page entière de démarrer. */
(function () {
  'use strict';

  const $i = (sel) => document.querySelector(sel);
  const el = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };

  // (12/11) quatre onglets : a = en cours, r = ce qui revient souvent, h = historique, g = réglages
  const onglets = { a: $i('#aOngletActives'), r: $i('#aOngletRecurrents'), h: $i('#aOngletHistorique'), g: $i('#aOngletReglages') };
  const panneaux = { a: $i('#aPanneauActives'), r: $i('#aPanneauRecurrents'), h: $i('#incHistorique'), g: $i('#aPanneauReglages') };
  const ongletA = onglets.a, ongletH = onglets.h, panA = panneaux.a, panH = panneaux.h, vue = $i('#vueAlertes');
  if (!ongletA || !ongletH || !panA || !panH || !vue) return;   // page sans l'onglet : rien à faire

  /* ------------------------------------------------- ce qu'on prend à app.js ----
     Les fonctions d'app.js sont des propriétés de window ; machinesCache est un
     « let » : il se lit par son nom, mais une lecture ratée (app.js interrompu
     avant de le déclarer) lève une erreur qu'il faut contenir ici. */
  const appel = (nom, ...a) => { try { const f = window[nom]; return typeof f === 'function' ? f(...a) : undefined; } catch (e) { return undefined; } };
  function machines() { try { return (typeof machinesCache !== 'undefined' && machinesCache) || []; } catch (e) { return []; } }
  function ouvrirMachine(ip) {
    const m = machines().find(x => x.ip === ip);
    if (m) { appel('ouvrirHote', m); return; }
    const p = appel('chargerMachines');
    if (p && typeof p.then === 'function') p.then(() => { const mm = machines().find(x => x.ip === ip); if (mm) appel('ouvrirHote', mm); });
  }
  const beauType = (t) => (t ? (appel('beau', t) || t) : '');

  /* ---------------------------------------------------------------- formats ---- */
  const nb = (n) => (n ?? 0).toLocaleString('fr-FR');
  function fmtDuree(sec) {
    if (sec == null || isNaN(sec)) return '—';
    sec = Math.max(0, Math.round(sec));
    if (sec < 60) return sec + ' s';
    const m = Math.floor(sec / 60);
    if (m < 60) return m + ' min';
    const h = Math.floor(m / 60), mm = m % 60;
    if (h < 48) return h + ' h' + (mm ? ' ' + String(mm).padStart(2, '0') : '');
    const j = Math.floor(h / 24), hh = h % 24;
    return j + ' j' + (hh ? ' ' + hh + ' h' : '');
  }
  function fmtDate(iso) {
    const d = new Date(iso);
    return isNaN(d) ? '—' : d.toLocaleString('fr-FR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
  }
  const fmtDateLongue = (iso) => { const d = new Date(iso); return isNaN(d) ? '' : d.toLocaleString('fr-FR'); };
  // 99,995 % s'écrirait « 100,00 % » et cacherait une coupure : on n'arrondit à 100 qu'à 100
  const fmtPct = (p) => (p == null || isNaN(p)) ? '—' : (p >= 100 ? '100' : (Math.floor(p * 100) / 100).toLocaleString('fr-FR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })) + ' %';
  const niveauDispo = (p, s) => (p == null || isNaN(p)) ? 'inconnu' : (p >= s.ok ? 'ok' : (p >= s.alerte ? 'alerte' : 'critique'));
  const glypheNiveau = (n) => n === 'critique' ? '✕ ' : (n === 'alerte' ? '⚠ ' : (n === 'ok' ? '✓ ' : ''));
  // la barre de disponibilité ne parle qu'entre 90 et 100 % : à l'échelle
  // 0-100, 99 % et 100 % se ressembleraient et l'œil ne verrait rien
  const largeurDispo = (p) => (p == null || isNaN(p)) ? 0 : Math.max(2, Math.min(100, (p - 90) * 10));
  const courtNom = (n) => /^\d+\.\d+\.\d+\.\d+$/.test(String(n)) ? String(n) : String(n || '').split('.')[0];

  /* --------------------------------------------------------- mémoire locale ----
     Une commodité par poste (la période choisie) : jamais l'état de Phare. */
  const lire = (k, d) => { try { const v = localStorage.getItem('phare.inc.' + k); return v == null ? d : v; } catch (e) { return d; } };
  const ecrire = (k, v) => { try { localStorage.setItem('phare.inc.' + k, v); } catch (e) {} };

  const filtres = { jours: lire('jours', '30'), site: '', type: '', texte: '' };
  let dernier = null, dernierA = 0, enVol = null;
  let plafond = 300, tousSites = false, toutesMachines = false;

  /* ---------------------------------------------------------------- onglets ---- */
  // un onglet absent de la page, ou caché (rien ne revient souvent), ramène à « En cours »
  const dispo = (k) => !!(onglets[k] && panneaux[k] && !onglets[k].hidden);
  function montrer(cle) {
    if (cle === true) cle = 'h'; else if (!cle) cle = 'a';   // (anciens appels : vrai = l'historique)
    if (!dispo(cle)) cle = 'a';
    for (const k of Object.keys(onglets)) {
      if (!onglets[k] || !panneaux[k]) continue;
      onglets[k].setAttribute('aria-selected', String(k === cle)); onglets[k].tabIndex = k === cle ? 0 : -1;
      panneaux[k].hidden = k !== cle;
    }
    try { sessionStorage.setItem('phare.inc.onglet', cle); } catch (e) {}
    if (cle === 'h') rafraichirSiBesoin();
  }
  // flèches gauche / droite d'un onglet au suivant (motif ARIA « tablist »)
  for (const k of Object.keys(onglets)) {
    const o = onglets[k]; if (!o || !panneaux[k]) continue;
    o.onclick = () => montrer(k);
    o.addEventListener('keydown', (e) => {
      if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
      e.preventDefault();
      const vus = Object.keys(onglets).filter(dispo), i = vus.indexOf(k);
      const suiv = vus[(i + (e.key === 'ArrowRight' ? 1 : vus.length - 1)) % vus.length];
      montrer(suiv); onglets[suiv].focus();
    });
  }
  // (app.js y renvoie : la recherche vers les réglages, « Revient souvent » qui se vide)
  window.PhareAlertes = { montrer, onglet: () => Object.keys(onglets).find(k => onglets[k] && onglets[k].getAttribute('aria-selected') === 'true') || 'a' };
  const visible = () => !vue.hidden && !panH.hidden;
  function rafraichirSiBesoin() { if (visible() && !enVol && (!dernier || Date.now() - dernierA > 60000)) charger(); }
  // l'onglet Alertes s'ouvre par un clic, un lien (?vue=alertes) ou la recherche :
  // on surveille son attribut hidden plutôt que chacun de ces chemins
  new MutationObserver(rafraichirSiBesoin).observe(vue, { attributes: true, attributeFilter: ['hidden'] });
  setInterval(() => { if (visible() && !enVol) charger(); }, 60000);

  /* ------------------------------------------------------ barre de filtres ----
     Construite une seule fois : un recalcul ne doit faire perdre ni le focus ni
     la saisie en cours. */
  const barre = el('div', 'releve-barre inc-barre');
  const selJours = el('select'); selJours.setAttribute('aria-label', 'Période');
  for (const [v, t] of [['7', '7 derniers jours'], ['30', '30 derniers jours'], ['90', '90 derniers jours'], ['365', '12 derniers mois']]) {
    const o = el('option', null, t); o.value = v; selJours.append(o);
  }
  selJours.value = filtres.jours;
  if (selJours.value !== filtres.jours) { filtres.jours = '30'; selJours.value = '30'; }
  const selSite = el('select'); selSite.setAttribute('aria-label', 'Site');
  const selType = el('select'); selType.setAttribute('aria-label', 'Type d’incident');
  const champ = el('input'); champ.type = 'search'; champ.placeholder = 'Machine, adresse, raison, qui a acquitté…';
  champ.setAttribute('aria-label', 'Filtrer les incidents');
  const btCsv = el('button', 'bouton-txt', 'Exporter (CSV)'); btCsv.type = 'button'; btCsv.disabled = true;
  btCsv.title = 'Les incidents affichés, filtres compris, dans un fichier pour Excel';
  const info = el('span', 'releve-msg inc-info');
  barre.append(selJours, selSite, selType, champ, btCsv, info);
  const zone = el('div', 'inc-zone');
  zone.setAttribute('aria-live', 'polite');
  panH.append(barre, zone);

  const relancer = () => { plafond = 300; charger(); };
  selJours.onchange = () => { filtres.jours = selJours.value; ecrire('jours', filtres.jours); relancer(); };
  selSite.onchange = () => { filtres.site = selSite.value; relancer(); };
  selType.onchange = () => { filtres.type = selType.value; relancer(); };
  let tempo = null;
  champ.oninput = () => { clearTimeout(tempo); tempo = setTimeout(() => { filtres.texte = champ.value.trim(); relancer(); }, 350); };
  btCsv.onclick = () => { if (dernier) exporterCsv(dernier); };

  function remplirSelect(sel, tous, options, valeur) {
    const cle = options.map(o => o.v + '=' + o.t).join('|');
    if (sel.dataset.cle !== cle) {
      sel.textContent = '';
      const o0 = el('option', null, tous); o0.value = ''; sel.append(o0);
      for (const o of options) { const x = el('option', null, o.t); x.value = o.v; sel.append(x); }
      sel.dataset.cle = cle;
    }
    sel.value = valeur;
    if (sel.value !== valeur) sel.value = '';
  }

  /* ---------------------------------------------------------------- calcul ---- */
  function message(texte) { zone.textContent = ''; zone.append(el('p', 'inc-vide', texte)); }
  function charger() {
    if (enVol) enVol.abort();
    const ac = new AbortController(); enVol = ac;
    const p = new URLSearchParams({ jours: filtres.jours });
    for (const k of ['site', 'type', 'texte']) if (filtres[k]) p.set(k, filtres[k]);
    if (!dernier) message('Calcul de l’historique…');
    panH.setAttribute('aria-busy', 'true');
    fetch('/api/incidents?' + p.toString(), { signal: ac.signal, credentials: 'same-origin', cache: 'no-store' })
      .then(r => { if (r.status === 401) throw new Error('401'); if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); })
      .then(j => {
        if (enVol !== ac) return;
        enVol = null; panH.removeAttribute('aria-busy');
        if (j.erreur && !j.chiffres) { message('Historique indisponible : ' + j.erreur + '.'); return; }
        dernier = j; dernierA = Date.now(); rendre(j);
      })
      .catch(e => {
        if (e.name === 'AbortError') return;
        enVol = null; panH.removeAttribute('aria-busy');
        message(e.message === '401' ? 'Connectez-vous pour consulter l’historique des incidents.' : 'Historique indisponible (' + e.message + ').');
      });
  }

  /* ---------------------------------------------------------------- rendu ---- */
  function rendre(r) {
    const s = r.seuils || { ok: 99.9, alerte: 99 };
    remplirSelect(selSite, 'Tous les sites', (r.sitesListe || []).map(x => ({ v: x.cle, t: x.nom })).sort((a, b) => a.t.localeCompare(b.t, 'fr')), filtres.site);
    // filtré sur un type, le rapport ne compte plus que lui : on garde la liste d'avant
    if (!filtres.type) remplirSelect(selType, 'Tous les types', (r.familles || []).map(f => ({ v: f.cle, t: f.libelle + ' (' + f.nombre + ')' })), '');
    btCsv.disabled = !(r.incidents || []).length;
    const deb = new Date(r.depuis), obs = r.donneesDepuis ? new Date(r.donneesDepuis) : null;
    info.textContent = (obs && !isNaN(obs) && obs > deb)
      ? 'Journal tenu depuis le ' + obs.toLocaleDateString('fr-FR') + ' : la disponibilité est calculée sur ce qui a été observé depuis.'
      : '';

    zone.textContent = '';
    // (lot 152, maquette C « rapport » choisie le 27/11) : la disponibilité en grand et une phrase qui dit l'essentiel,
    // les incidents par jour, trois classements (sites, instables, causes), ce qui a coûté le plus — puis le détail
    zone.append(blocRapport(r, s), blocParJour(r));
    const trois = el('div', 'inc-trois');
    trois.append(blocSites(r, s), blocInstables(r), blocCauses(r));
    zone.append(trois, blocCouteux(r), blocIncidents(r), blocMachines(r, s));
  }
  // le problème seul, sans la consigne « → corriger : … » que portent certaines raisons (lots 148-149)
  const problemeCourt = (t) => String(t || '').split(' · ').map(p => p.split(' → corriger')[0].replace(/\s+—\s+pas par \S+.*$/, '').replace(/\s*;\s*suivies\s*:.*$/, '')).join(' · ');   // (lot 153) plusieurs logiciels
  const pluriel = (n, un, plusieurs) => nb(n) + ' ' + (n > 1 ? plusieurs : un);
  function blocRapport(r, s) {
    const ch = r.chiffres || {}, niv = niveauDispo(ch.disponibilite, s);
    const sec = el('section', 'inc-rapport');
    const g = el('div', 'inc-rapport-gros');
    g.append(el('span', 'inc-l', 'Disponibilité du parc surveillé, ' + (r.jours >= 365 ? '12 derniers mois' : r.jours + ' derniers jours')));
    const v = el('span', 'inc-gros', glypheNiveau(niv) + fmtPct(ch.disponibilite)); v.dataset.niveau = niv; g.append(v);
    g.append(el('span', 'inc-s', pluriel(ch.machinesSurveillees || 0, 'machine surveillée', 'machines surveillées')));
    const d = el('div', 'inc-rapport-texte');
    const pires = (r.sites || []).filter(x => x.disponibilite != null && x.disponibilite < 100).sort((a, b) => a.disponibilite - b.disponibilite).slice(0, 3);
    const phrase = !ch.incidents ? 'Aucun incident sur la période.'
      : pluriel(ch.incidents, 'incident', 'incidents') + (ch.critiques ? ', dont ' + pluriel(ch.critiques, 'critique', 'critiques') : '') + ', ' + (ch.incidents > 1 ? 'ont' : 'a') + ' touché '
        + pluriel(ch.machinesTouchees || 0, 'machine', 'machines') + (ch.enCours ? ' (' + pluriel(ch.enCours, 'encore en cours', 'encore en cours') + ')' : '') + '. '
        + (ch.clos ? 'Il a fallu en moyenne ' + fmtDuree(ch.mttrSec) + ' pour qu’un incident se referme ; ' + fmtDuree(ch.dureeCumuleeSec) + ' d’indisponibilité cumulée. ' : '')
        + (pires.length ? 'Les sites les moins disponibles : ' + pires.map(x => x.nom + ' (' + fmtPct(x.disponibilite) + ')').join(', ') + '.' : 'Tous les sites sont restés à 100 %.');
    d.append(el('p', null, phrase));
    const ac = el('div', 'inc-actions-rapport');
    const bi = el('button', 'bouton-txt', 'Imprimer le rapport'); bi.type = 'button'; bi.onclick = () => window.print();
    ac.append(bi);
    if (info.textContent) ac.append(el('span', 'inc-detail', info.textContent));
    d.append(ac);
    sec.append(g, d);
    return sec;
  }
  // les incidents par jour (par semaine au-delà de 90 jours), critiques et alertes empilés
  function blocParJour(r) {
    const sec = el('section', 'inc-bloc inc-graphe');
    const parSemaine = r.jours > 90, n = parSemaine ? Math.ceil(r.jours / 7) : r.jours, pas = parSemaine ? 7 : 1;
    const h = el('h3', null, parSemaine ? 'Incidents par semaine' : 'Incidents par jour');
    const leg = (cls, t) => { const l = el('span', 'inc-leg'); l.append(el('i', cls), t); return l; };
    h.append(' ', leg('inc-leg-c', 'critiques'), ' ', leg('inc-leg-a', 'alertes'));
    if (r.tronque) h.append(' ', el('span', 'compte', 'sur les ' + nb((r.incidents || []).length) + ' plus récents'));
    sec.append(h);
    const auj = new Date(); auj.setHours(0, 0, 0, 0);
    const crit = new Array(n).fill(0), al = new Array(n).fill(0);
    for (const i of r.incidents || []) {
      const d = new Date(i.debut); if (isNaN(d)) continue; d.setHours(0, 0, 0, 0);
      const k = Math.floor(Math.round((auj - d) / 864e5) / pas); if (k < 0 || k >= n) continue;
      if (i.gravite === 'critique') crit[n - 1 - k]++; else al[n - 1 - k]++;
    }
    const max = Math.max(1, ...crit.map((c, k) => c + al[k]));
    const barres = el('div', 'inc-barres'); barres.setAttribute('role', 'img');
    barres.setAttribute('aria-label', (parSemaine ? 'Incidents par semaine' : 'Incidents par jour') + ' : ' + nb(crit.reduce((a, b) => a + b, 0)) + ' critiques, ' + nb(al.reduce((a, b) => a + b, 0)) + ' alertes');
    const axe = el('div', 'inc-axe');
    for (let k = 0; k < n; k++) {
      const col = el('span', 'inc-col');
      const d0 = new Date(auj - ((n - 1 - k) * pas + (pas - 1)) * 864e5);
      const lib = parSemaine ? 'semaine du ' + d0.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) : d0.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
      col.title = lib + ' : ' + crit[k] + ' critique' + (crit[k] > 1 ? 's' : '') + ', ' + al[k] + ' alerte' + (al[k] > 1 ? 's' : '');
      const c = el('i', 'inc-b-c'); c.style.height = (100 * crit[k] / max) + '%';
      const a = el('i', 'inc-b-a'); a.style.height = (100 * al[k] / max) + '%';
      col.append(c, a); barres.append(col);
      const repere = parSemaine ? (k % 4 === 0) : (n <= 7 || k % Math.ceil(n / 10) === (n - 1) % Math.ceil(n / 10));
      axe.append(el('span', null, repere ? d0.toLocaleDateString('fr-FR', { day: 'numeric', month: parSemaine || n > 31 ? 'short' : undefined }) : ''));
    }
    sec.append(barres, axe);
    return sec;
  }
  // les causes : les familles d'incidents (un clic resserre le rapport sur l'une)
  function blocCauses(r) {
    const sec = el('section', 'inc-bloc');
    sec.append(el('h3', null, 'Les causes'));
    const l = (r.familles || []).filter(f => f.nombre).sort((a, b) => b.nombre - a.nombre);
    if (!l.length) { sec.append(el('p', 'inc-vide', 'Aucun incident sur la période.')); return sec; }
    const max = Math.max(1, ...l.map(f => f.nombre));
    const ul = el('ul', 'inc-classement');
    for (const f of l.slice(0, 8)) {
      const li = el('li');
      const bt = el('button', 'lien-txt inc-nom', f.libelle); bt.type = 'button'; bt.title = 'Ne montrer que « ' + f.libelle + ' »';
      bt.onclick = () => { filtres.type = f.cle; selType.value = f.cle; if (selType.value !== f.cle) { const o = el('option', null, f.libelle); o.value = f.cle; selType.append(o); selType.value = f.cle; } relancer(); };
      const piste = el('span', 'inc-piste'); const b = el('span', 'inc-barre inc-barre-neutre'); b.style.width = (100 * f.nombre / max) + '%'; piste.append(b);
      li.append(bt, el('strong', null, nb(f.nombre)), piste);
      ul.append(li);
    }
    sec.append(ul);
    return sec;
  }
  // ce qui a coûté le plus : les incidents clos les plus longs
  function blocCouteux(r) {
    const l = (r.incidents || []).filter(i => !i.enCours && i.dureeSec).sort((a, b) => b.dureeSec - a.dureeSec).slice(0, 8);
    const sec = el('section', 'inc-bloc');
    sec.append(el('h3', null, 'Ce qui a coûté le plus'));
    if (!l.length) { sec.append(el('p', 'inc-vide', 'Aucun incident clos sur la période.')); return sec; }
    const ul = el('ul', 'inc-couteux');
    for (const i of l) {
      const li = el('li'); const g = el('span', 'inc-grav', i.gravite === 'critique' ? '✕' : '!'); g.dataset.niveau = i.gravite === 'critique' ? 'critique' : 'alerte';
      const bt = el('button', 'lien-txt', courtNom(i.nom || i.ip)); bt.type = 'button'; bt.title = i.ip + ' — ouvrir la fiche'; bt.onclick = () => ouvrirMachine(i.ip);
      const q = el('span', 'inc-raison', problemeCourt(i.raison) || i.familleLibelle || '—'); q.title = i.raison || '';
      li.append(el('span', 'inc-date', fmtDate(i.debut)), g, bt, el('span', 'inc-detail', i.site || ''), q, el('strong', 'inc-num', fmtDuree(i.dureeSec)));
      ul.append(li);
    }
    sec.append(ul);
    return sec;
  }
  function tuile(libelle, valeur, sous, niveau) {
    const d = el('div', 'inc-tuile');
    if (niveau) d.dataset.niveau = niveau;
    d.append(el('span', 'inc-l', libelle), el('span', 'inc-v', (niveau ? glypheNiveau(niveau) : '') + valeur));
    if (sous) d.append(el('span', 'inc-s', sous));
    return d;
  }
  function ligneDispo(nom, pct, s, detail, titreBouton) {
    const niv = niveauDispo(pct, s);
    const li = el('li'); li.dataset.niveau = niv;
    const bt = el('button', 'lien-txt inc-nom', nom); bt.type = 'button'; if (titreBouton) bt.title = titreBouton;
    const v = el('strong', 'inc-pct', glypheNiveau(niv) + fmtPct(pct));
    const piste = el('span', 'inc-piste'); const b = el('span', 'inc-barre');
    b.style.width = largeurDispo(pct) + '%'; piste.append(b);
    li.append(bt, v, piste);
    if (detail) li.append(el('span', 'inc-detail', detail));
    return li;
  }
  function boutonVoir(nombre, ouvert, basculer, quoi) {
    const b = el('button', 'lien-txt inc-plus', ouvert ? 'Ne montrer que les premiers' : 'Voir les ' + nombre + ' ' + quoi);
    b.type = 'button'; b.onclick = () => { basculer(); rendre(dernier); };
    return b;
  }
  function blocSites(r, s) {
    const sec = el('section', 'inc-bloc');
    const h = el('h3', null, 'Disponibilité par site'); h.append(' ', el('span', 'compte', 'les moins disponibles d’abord'));
    sec.append(h);
    const liste = (r.sites || []).filter(x => x.disponibilite != null)
      .sort((a, b) => a.disponibilite - b.disponibilite || String(a.nom).localeCompare(String(b.nom), 'fr'));
    if (!liste.length) { sec.append(el('p', 'inc-vide', 'Aucun site avec des machines surveillées sur la période.')); return sec; }
    const ul = el('ul', 'inc-dispo');
    for (const x of (tousSites ? liste : liste.slice(0, 10))) {
      const lia = x.liaison && x.liaison.disponibilite != null && x.liaison.disponibilite < 100 ? 'liaison du site ' + fmtPct(x.liaison.disponibilite) : '';
      const li = ligneDispo(x.nom, x.disponibilite, s, [
        x.machines ? x.machines + ' machine' + (x.machines > 1 ? 's' : '') + ' surveillée' + (x.machines > 1 ? 's' : '') : '',
        x.coupures ? x.coupures + ' coupure' + (x.coupures > 1 ? 's' : '') : '', lia].filter(Boolean).join(' · '), 'Ne montrer que ce site');
      // un clic sur un site resserre tout le rapport sur lui
      li.querySelector('.inc-nom').onclick = () => { filtres.site = x.cle; selSite.value = x.cle; relancer(); };
      ul.append(li);
    }
    sec.append(ul);
    if (liste.length > 10) sec.append(boutonVoir(liste.length, tousSites, () => { tousSites = !tousSites; }, 'sites'));
    return sec;
  }
  function blocInstables(r) {
    const sec = el('section', 'inc-bloc');
    const h = el('h3', null, 'Les plus instables'); h.append(' ', el('span', 'compte', 'au moins deux incidents'));
    sec.append(h);
    const l = r.instables || [];
    if (!l.length) { sec.append(el('p', 'inc-vide', 'Aucune machine n’a eu plus d’un incident sur la période.')); return sec; }
    const ul = el('ul', 'inc-instables');
    for (const x of l) {
      const li = el('li');
      const bt = el('button', 'lien-txt', courtNom(x.nom || x.ip)); bt.type = 'button'; bt.title = x.ip; bt.onclick = () => ouvrirMachine(x.ip);
      const n = el('strong', null, x.incidents + ' incidents');
      const d = el('span', 'inc-detail', [x.site, fmtDuree(x.dureeSec) + ' au total',
        (x.familles || []).map(f => f.libelle + (f.nombre > 1 ? ' ×' + f.nombre : '')).join(', ')].filter(Boolean).join(' · '));
      li.append(bt, n, d); ul.append(li);
    }
    sec.append(ul);
    return sec;
  }
  function blocIncidents(r) {
    const sec = el('section', 'inc-bloc');
    const l = r.incidents || [];
    const h = el('h3', null, 'Incidents');
    h.append(' ', el('span', 'compte', nb(r.total) + (r.tronque ? ' — liste limitée aux ' + nb(l.length) + ' plus récents' : '') + ', du plus récent au plus ancien'));
    sec.append(h);
    if (!l.length) {
      sec.append(el('p', 'inc-vide', 'Aucun incident sur cette période' + (filtres.site || filtres.type || filtres.texte ? ' avec ces filtres' : '') + '.'));
      return sec;
    }
    const env = el('div', 'tableau-enveloppe');
    const t = el('table', 'tableau inc-table');
    t.append(el('caption', 'inc-sr', 'Incidents, du plus récent au plus ancien'));
    const thead = el('thead'), tr0 = el('tr');
    for (const c of ['Début', 'Fin', 'Durée', 'Machine', 'Site', 'Incident', 'Gravité', 'Acquittée par']) { const x = el('th', null, c); x.scope = 'col'; tr0.append(x); }
    thead.append(tr0); t.append(thead);
    const tb = el('tbody');
    for (const i of l.slice(0, plafond)) {
      const tr = el('tr'); if (i.enCours) tr.dataset.enCours = '1';
      tr.append(
        el('td', 'inc-date', (i.debutEstime ? '≈ ' : '') + fmtDate(i.debut)),
        el('td', 'inc-date', i.enCours ? 'en cours' : (i.finEstimee ? '≈ ' : '') + fmtDate(i.fin)),
        el('td', 'inc-num', fmtDuree(i.dureeSec)));
      const tdM = el('td');
      const bt = el('button', 'lien-txt', courtNom(i.nom || i.ip)); bt.type = 'button'; bt.title = i.ip + ' — ouvrir la fiche'; bt.onclick = () => ouvrirMachine(i.ip);
      tdM.append(bt); tr.append(tdM, el('td', null, i.site || '—'));
      const tdR = el('td', 'inc-raison', problemeCourt(i.raison) || i.familleLibelle || '—'); tdR.title = [i.familleLibelle, i.raison].filter(Boolean).join(' — ');   // (lot 152) le problème court ; la raison entière au survol
      if (i.silence) tdR.append(el('span', 'inc-note', ' · en silence'));
      const tdG = el('td'), g = el('span', 'inc-grav', i.gravite === 'critique' ? '✕ critique' : '! alerte');
      g.dataset.niveau = i.gravite === 'critique' ? 'critique' : 'alerte'; tdG.append(g);
      tr.append(tdR, tdG, el('td', null, i.acquittePar ? i.acquittePar + (i.acquitteLe ? ' · ' + fmtDate(i.acquitteLe) : '') : '—'));
      tb.append(tr);
    }
    t.append(tb); env.append(t); sec.append(env);
    if (l.length > plafond) {
      const reste = l.length - plafond;
      const b = el('button', 'bouton-txt inc-plus', 'Afficher ' + Math.min(300, reste) + ' de plus (' + nb(reste) + ' restants)');
      b.type = 'button'; b.onclick = () => { plafond += 300; rendre(dernier); };
      sec.append(b);
    }
    return sec;
  }
  function blocMachines(r, s) {
    const tous = r.machines || [];
    const l = tous.filter(m => m.disponibilite != null && m.disponibilite < 100).sort((a, b) => a.disponibilite - b.disponibilite);
    const sec = el('section', 'inc-bloc');
    const h = el('h3', null, 'Disponibilité par machine');
    h.append(' ', el('span', 'compte', l.length ? l.length + ' sous 100 % sur ' + tous.length + ' surveillées' : (tous.length ? 'les ' + tous.length + ' machines surveillées à 100 %' : '')));
    sec.append(h);
    if (!l.length) return sec;
    const ul = el('ul', 'inc-dispo');
    for (const x of (toutesMachines ? l : l.slice(0, 12))) {
      const li = ligneDispo(courtNom(x.nom || x.ip), x.disponibilite, s, [x.site, beauType(x.type),
        fmtDuree(x.indispoSec) + ' d’indisponibilité', x.coupures ? x.coupures + ' coupure' + (x.coupures > 1 ? 's' : '') : ''].filter(Boolean).join(' · '),
        x.ip + ' — ouvrir la fiche');
      li.querySelector('.inc-nom').onclick = () => ouvrirMachine(x.ip);
      ul.append(li);
    }
    sec.append(ul);
    if (l.length > 12) sec.append(boutonVoir(l.length, toutesMachines, () => { toutesMachines = !toutesMachines; }, 'machines'));
    return sec;
  }

  /* --------------------------------------------------------------- export ----
     Séparateur « ; » et BOM UTF-8 : Excel français l'ouvre d'un double clic,
     accents compris. Une cellule qui commencerait par = + - @ serait lue comme
     une formule : on la préfixe d'une apostrophe. */
  function exporterCsv(r) {
    const q = (v) => {
      let x = v == null ? '' : String(v);
      if (/^[=+\-@\t\r]/.test(x)) x = "'" + x;
      return /[";\n\r]/.test(x) ? '"' + x.replace(/"/g, '""') + '"' : x;
    };
    const lignes = [['Début', 'Fin', 'Durée (min)', 'Machine', 'Adresse', 'Site', 'Type', 'Incident', 'Gravité', 'Acquittée par', 'Acquittée le'].join(';')];
    for (const i of (r.incidents || [])) {
      lignes.push([fmtDateLongue(i.debut), i.enCours ? 'en cours' : fmtDateLongue(i.fin), Math.round((i.dureeSec || 0) / 60),
        i.nom || i.ip, i.ip, i.site, i.familleLibelle, i.raison, i.gravite, i.acquittePar || '', i.acquitteLe ? fmtDateLongue(i.acquitteLe) : ''].map(q).join(';'));
    }
    const blob = new Blob(['﻿' + lignes.join('\r\n') + '\r\n'], { type: 'text/csv;charset=utf-8' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = 'phare-incidents-' + r.jours + 'j-' + new Date().toISOString().slice(0, 10) + '.csv';
    document.body.append(a); a.click();
    setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1000);
  }

  /* ------------------------------------------------------------- démarrage ----
     ?historique=1 ouvre directement l'historique (liens, captures) ; sinon on
     revient à l'onglet laissé dans cet onglet du navigateur. */
  const qs = new URLSearchParams(location.search);
  let initial = qs.get('historique') === '1' ? 'h' : (['a', 'r', 'h', 'g'].includes(qs.get('onglet')) ? qs.get('onglet') : '');
  if (!initial) { try { const v = sessionStorage.getItem('phare.inc.onglet'); if (['a', 'r', 'h', 'g'].includes(v)) initial = v; } catch (e) {} }
  // (« Revient souvent » n'est connu qu'au premier état reçu : app.js y ramène s'il était choisi)
  if (initial === 'r' && !dispo('r')) window.__alertesOngletVoulu = 'r';
  montrer(initial || 'a');
})();
