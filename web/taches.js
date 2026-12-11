/* (lot 178, 30/11) Réglages › TÂCHES PLANIFIÉES — « voir les scripts que tu fais tourner et la crontab, avec la dernière fois
   exécutée et tout ». Trois groupes (moteur/Taches.ps1, /api/taches) : l'hôte Docker (sa crontab et ses services, lus par le
   lecteur root), les serveurs DHCP, les travaux de fond de Phare. Deux présentations au choix (« les 2 avec un bouton pour
   changer la vue qu'on préfère ») : A « par machine », B « tableau » ; le choix est gardé au nom du compte (vuePrefs).
   Le menu des Réglages dit l'état d'un coup d'œil (état.tachesCompte) ; la page se relit toutes les 10 s tant qu'elle est
   ouverte. Tout texte venu du serveur passe par textContent. */
(() => {
  'use strict';
  const corps = document.getElementById('tachesCorps');
  if (!corps) return;
  const el = (t, c, txt) => { const e = document.createElement(t); if (c) e.className = c; if (txt != null) e.textContent = txt; return e; };
  const RES = { ok: 'réussi', erreur: 'en erreur', retard: 'en retard', attente: 'en attente', inactif: 'inactif', inconnu: 'inconnu', encours: 'en cours' };
  const RANG = { erreur: 0, retard: 1, inconnu: 2, attente: 3, encours: 4, ok: 5, inactif: 6 };
  let donnees = null, minuteur = 0, enCours = false, filtre = 'toutes';
  const ouverts = new Set();

  const vue = () => { const v = typeof vuePrefs === 'function' ? vuePrefs('taches') : null; return v === 'tableau' ? 'tableau' : 'machine'; };   // eslint-disable-line no-undef
  const visible = () => { const p = document.getElementById('rgPage-taches'); return !!(p && !p.hidden && p.offsetParent !== null); };
  const resultat = (t) => (t.enCours ? 'encours' : (t.resultat || 'inconnu'));

  // « il y a 9 s », « à 10:31 », « hier à 22:10 », « le 28/11 à 10:31 »
  const date = (iso) => { const d = new Date(iso); return isNaN(d) ? null : d; };
  const hm = (d) => d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
  const jour = (d, ref) => { const a = new Date(ref); a.setHours(0, 0, 0, 0); const b = new Date(d); b.setHours(0, 0, 0, 0); return Math.round((b - a) / 86400000); };
  function quandPasse(iso) {
    const d = date(iso); if (!d) return '—';
    const s = Math.round((Date.now() - d) / 1000);
    if (s < 60 && s >= -5) return 'il y a ' + Math.max(0, s) + ' s';
    if (s < 3600 && s > 0) return 'il y a ' + Math.round(s / 60) + ' min';
    const j = jour(d, Date.now());
    if (j === 0) return 'à ' + hm(d);
    if (j === -1) return 'hier à ' + hm(d);
    return 'le ' + d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' à ' + hm(d);
  }
  function quandVient(iso) {
    const d = date(iso); if (!d) return '—';
    const s = Math.round((d - Date.now()) / 1000);
    if (s <= 0) return 'imminente';
    if (s < 60) return 'dans ' + s + ' s';
    if (s < 3600) return 'dans ' + Math.round(s / 60) + ' min';
    const j = jour(d, Date.now());
    if (j === 0) return 'à ' + hm(d);
    if (j === 1) return 'demain à ' + hm(d);
    return 'le ' + d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' à ' + hm(d);
  }
  function duree(ms) {
    if (ms == null || isNaN(ms)) return '—';
    if (ms < 100) return '< 0,1 s';
    if (ms < 1000) return (ms / 1000).toLocaleString('fr-FR', { maximumFractionDigits: 1 }) + ' s';
    const s = Math.round(ms / 1000);
    if (s < 60) return s + ' s';
    if (s < 3600) return Math.floor(s / 60) + ' min ' + String(s % 60).padStart(2, '0') + ' s';
    return Math.floor(s / 3600) + ' h ' + String(Math.floor((s % 3600) / 60)).padStart(2, '0');
  }
  const pastille = (r) => { const p = el('span', 'tc-pastille'); p.dataset.r = r; p.setAttribute('aria-hidden', 'true'); return p; };

  // ---------------------------------------------------------------------------------- le menu des Réglages ---
  function etatMenu(c) {
    if (typeof rgEtat !== 'function' || !c) return;   // eslint-disable-line no-undef
    const pb = (c.erreur || 0) + (c.retard || 0);
    if (pb) rgEtat('taches', (c.erreur ? c.erreur + ' en erreur' : '') + (c.erreur && c.retard ? ', ' : '') + (c.retard ? c.retard + ' en retard' : ''), c.erreur ? 'alerte' : 'info');   // eslint-disable-line no-undef
    else rgEtat('taches', (c.total || 0) + ' tâches, tout va bien', '');   // eslint-disable-line no-undef
  }

  // ------------------------------------------------------------------------------------------- l'en-tête ---
  function entete() {
    const h = el('div', 'tc-tete');
    const c = donnees.compte || {};
    const chiffres = el('div', 'tc-chiffres');
    for (const r of ['ok', 'erreur', 'retard', 'attente', 'inconnu', 'inactif']) {
      if (!c[r]) continue;
      const b = el('span', 'tc-chiffre'); b.dataset.r = r; b.append(pastille(r), document.createTextNode(c[r] + ' ' + RES[r]));
      chiffres.append(b);
    }
    h.append(chiffres);
    const bascule = el('div', 'tc-bascule'); bascule.setAttribute('role', 'group'); bascule.setAttribute('aria-label', 'Présentation');
    for (const [v, lib] of [['machine', 'Par machine'], ['tableau', 'Tableau']]) {
      const b = el('button', null, lib); b.type = 'button'; b.setAttribute('aria-pressed', String(vue() === v));
      b.onclick = () => { if (vue() === v) return; if (typeof vuePrefs === 'function') vuePrefs('taches', v); dessiner(); };   // eslint-disable-line no-undef
      bascule.append(b);
    }
    h.append(bascule);
    const lu = date(donnees.lu);
    h.append(el('span', 'tc-lu', lu ? 'lu à ' + lu.toLocaleTimeString('fr-FR') : ''));
    return h;
  }

  // le détail d'une tâche (dépliée) : ce qu'elle fait, sa ligne de crontab, sa commande, d'où elle vient
  function detail(t) {
    const d = el('dl', 'tc-detail');
    const ligne = (k, v, mono) => { if (!v) return; d.append(el('dt', null, k)); const dd = el('dd', mono ? 'tc-mono' : null, v); d.append(dd); };
    ligne('Ce qu’elle fait', t.quoi);
    if (t.planif && t.planif !== 'systemd' && t.groupe === 'hote') ligne('Ligne de crontab', t.planif + (t.utilisateur ? '  ' + t.utilisateur : '') + '  ' + (t.commande || ''), true);
    else if (t.commande) ligne('Commande', t.commande, true);
    ligne('Où', t.source + (t.utilisateur && t.groupe !== 'hote' ? ' (' + t.utilisateur + ')' : ''));
    if (t.debut) { const dd = date(t.debut); if (dd) ligne('Dernier départ', dd.toLocaleString('fr-FR')); }
    if (t.derniere) { const df = date(t.derniere); if (df) ligne(t.planif === 'systemd' ? 'Actif depuis' : 'Dernière fin', df.toLocaleString('fr-FR')); }
    if (t.prochaine) { const dp = date(t.prochaine); if (dp) ligne('Prochaine', dp.toLocaleString('fr-FR')); }
    for (const x of (t.details || [])) ligne('Note', x);
    return d;
  }

  // (lot 277) les boutons qu'une tâche propose (le certificat du contrôleur UniFi à accepter) : une commande, et sa note
  function actions(t) {
    const l = [].concat(t.actions || []).filter(a => a && a.libelle && a.commande);
    if (!l.length) return null;
    const box = el('div', 'tc-actions');
    for (const a of l) {
      if (a.note) box.append(el('p', 'tc-note', a.note));
      const b = el('button', 'btn-secondaire', a.libelle); b.type = 'button';
      b.onclick = () => {
        b.disabled = true;
        Promise.resolve(envoyerCommande(a.commande)).then(() => { b.textContent = 'Fait — relecture en cours'; }).catch(() => { b.disabled = false; });   // eslint-disable-line no-undef
      };
      box.append(b);
    }
    return box;
  }

  // ------------------------------------------------------------------------------ A — groupées par machine ---
  function vueMachine() {
    const f = document.createDocumentFragment();
    for (const g of (donnees.groupes || [])) {
      const sec = el('section', 'tc-groupe'); sec.dataset.g = g.id;
      sec.append(el('h4', null, g.nom));
      if (g.note) sec.append(el('p', 'tc-note', g.note));
      const ul = el('ul', 'tc-liste');
      for (const t of [].concat(g.taches || [])) {   // (lot 277) une liste, même si le serveur n'en donnait qu'une
        const r = resultat(t);
        const li = el('li', 'tc-tache'); li.dataset.r = r;
        const det = el('details'); det.dataset.cle = t.id; if (ouverts.has(t.id)) det.open = true;
        det.ontoggle = () => { if (det.open) ouverts.add(t.id); else ouverts.delete(t.id); };
        const sm = el('summary');
        const l1 = el('span', 'tc-l1'); l1.append(pastille(r), el('strong', null, t.nom), el('span', 'tc-quand', t.quand || ''));
        const l2 = el('span', 'tc-l2');
        if (t.enCours) l2.append(el('span', 'tc-res', 'en cours depuis ' + quandPasse(t.debut).replace(/^il y a /, '')));
        else {
          l2.append(el('span', 'tc-der', t.derniere ? (t.planif === 'systemd' ? 'actif ' : 'dernière ') + quandPasse(t.derniere) : 'jamais vue'));
          if (t.dureeMs != null) l2.append(el('span', 'tc-dur', duree(t.dureeMs)));
          l2.append(el('span', 'tc-res', RES[r] + (t.message ? ' — ' + t.message : '')));
        }
        if (t.prochaine && r !== 'inactif') l2.append(el('span', 'tc-pro', 'prochaine ' + quandVient(t.prochaine)));
        sm.append(l1, l2);
        det.append(sm, detail(t));
        const act = actions(t); if (act) det.append(act);   // (lot 277)
        if (act && !ouverts.has(t.id)) det.open = true;   // un bouton à cliquer : la tâche s'ouvre d'elle-même
        li.append(det); ul.append(li);
      }
      if (![].concat(g.taches || []).length) ul.append(el('li', 'tc-vide', 'Aucune tâche.'));
      sec.append(ul);
      if ([].concat(g.scripts || []).length) {
        const sc = el('p', 'tc-scripts');
        sc.append(el('strong', null, 'Scripts : '), document.createTextNode([].concat(g.scripts).map(s => s.chemin + ' (' + Math.max(1, Math.round(s.taille / 1024)) + ' Ko, modifié ' + quandPasse(s.modifie) + ')').join(' · ')));
        sec.append(sc);
      }
      f.append(sec);
    }
    return f;
  }

  // ---------------------------------------------------------------------------------------- B — tableau ---
  function vueTableau() {
    const f = document.createDocumentFragment();
    const barre = el('div', 'tc-filtres'); barre.setAttribute('role', 'group'); barre.setAttribute('aria-label', 'Filtre');
    const pb = (t) => ['erreur', 'retard', 'inconnu'].includes(resultat(t));
    const toutes = [].concat(...(donnees.groupes || []).map(g => [].concat(g.taches || []).map(t => Object.assign({ ou: g.id === 'hote' ? 'Hôte Docker' : (g.id === 'dhcp' ? 'DHCP' : 'Phare') }, t))));
    for (const [v, lib, n] of [['toutes', 'Toutes', toutes.length], ['probleme', 'À regarder', toutes.filter(pb).length]]) {
      const b = el('button', null, lib + ' (' + n + ')'); b.type = 'button'; b.setAttribute('aria-pressed', String(filtre === v)); b.disabled = !n && v !== 'toutes';
      b.onclick = () => { filtre = v; dessiner(); };
      barre.append(b);
    }
    f.append(barre);
    const cadre = el('div', 'tc-cadre');
    const tb = el('table', 'tc-table');
    const th = el('thead'); const trh = el('tr');
    for (const c of ['Où', 'Tâche', 'Quand', 'Dernière', 'Durée', 'Résultat', 'Prochaine']) trh.append(el('th', null, c));
    th.append(trh); tb.append(th);
    const tbody = el('tbody');
    const liste = toutes.filter(t => filtre === 'toutes' || pb(t));
    if (filtre === 'probleme') liste.sort((a, b) => (RANG[resultat(a)] - RANG[resultat(b)]));
    for (const t of liste) {
      const r = resultat(t);
      const tr = el('tr', 'tc-ligne'); tr.dataset.r = r; tr.tabIndex = 0; tr.setAttribute('aria-expanded', String(ouverts.has(t.id)));
      const tdN = el('td', 'tc-nom'); tdN.append(pastille(r), el('span', null, t.nom));
      tr.append(el('td', 'tc-ou', t.ou), tdN, el('td', null, t.quand || ''), el('td', null, t.enCours ? 'en cours' : (t.derniere ? quandPasse(t.derniere) : 'jamais')), el('td', 'tc-num', t.dureeMs != null ? duree(t.dureeMs) : '—'));
      const tdR = el('td', 'tc-res', RES[r]); if (t.message) tdR.title = t.message; tr.append(tdR);
      tr.append(el('td', null, t.prochaine && r !== 'inactif' ? quandVient(t.prochaine) : '—'));
      const basculer = () => { if (ouverts.has(t.id)) ouverts.delete(t.id); else ouverts.add(t.id); dessiner(); };
      tr.onclick = basculer; tr.onkeydown = (e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); basculer(); } };
      tbody.append(tr);
      const act = actions(t);   // (lot 277) un bouton à cliquer reste visible, ligne ouverte ou non
      if (ouverts.has(t.id) || act) {
        const trd = el('tr', 'tc-sous'); const td = el('td'); td.colSpan = 7;
        if (t.message) td.append(el('p', 'tc-msg', t.message));
        if (ouverts.has(t.id)) td.append(detail(t));
        if (act) td.append(act);
        trd.append(td); tbody.append(trd);
      }
    }
    if (!liste.length) { const tr = el('tr'); const td = el('td', 'tc-vide', 'Rien à regarder : tout va bien.'); td.colSpan = 7; tr.append(td); tbody.append(tr); }
    tb.append(tbody); cadre.append(tb); f.append(cadre);
    return f;
  }

  function dessiner() {
    if (!donnees) return;
    const defile = corps.querySelector('.tc-cadre') ? corps.querySelector('.tc-cadre').scrollTop : 0;
    const focus = document.activeElement && corps.contains(document.activeElement) ? (document.activeElement.closest('[data-cle]') || {}).dataset : null;
    corps.textContent = '';
    corps.append(entete());
    corps.append(vue() === 'tableau' ? vueTableau() : vueMachine());
    const c = corps.querySelector('.tc-cadre'); if (c && defile) c.scrollTop = defile;
    if (focus && focus.cle) { const x = corps.querySelector('[data-cle="' + CSS.escape(focus.cle) + '"] summary'); if (x) x.focus({ preventScroll: true }); }
    etatMenu(donnees.compte);
  }

  function lire() {
    if (enCours) return;
    enCours = true;
    fetch('/api/taches', { cache: 'no-store', credentials: 'same-origin' })
      .then(r => (r.ok ? r.json() : null))
      .then(d => { enCours = false; if (d && Array.isArray(d.groupes)) { donnees = d; if (visible()) dessiner(); else etatMenu(d.compte); } })
      .catch(() => { enCours = false; });
  }
  // la page ouverte : relue toutes les 10 s (les « il y a » restent justes), arrêtée quand on la quitte
  function suivre() {
    clearInterval(minuteur); minuteur = 0;
    if (!visible()) return;
    lire();
    minuteur = setInterval(() => { if (!visible()) { clearInterval(minuteur); minuteur = 0; return; } lire(); }, 10000);
  }
  document.addEventListener('click', (e) => {
    if (e.target.closest && (e.target.closest('.rg-item[data-rg="taches"]') || e.target.closest('#aOngletReglages'))) setTimeout(suivre, 0);
  });
  window.PhareTaches = {
    rendre: (etat) => { if (etat && etat.tachesCompte) etatMenu(etat.tachesCompte); if (visible() && !minuteur) suivre(); }
  };
})();
