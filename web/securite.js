/* Phare — onglet « Sécurité » (03/11/2026).

   Ce que le serveur sait des failles du parc (moteur/Securite.ps1) :
   - les avis et alertes du CERT-FR qui le CONCERNENT, rapprochés de ce que
     Phare connaît (logiciels de GLPI et leurs versions, systèmes, matériel),
     les failles exploitées d'abord (catalogue KEV de la CISA) ;
   - les logiciels à risque des postes (Office hors support, WinRAR, TeamViewer…) ;
   - les versions de l'infrastructure lues sans compte (iLO, ESXi, vCenter,
     FortiGate, contrôleur UniFi, GLPI) ;
   - l'hygiène et l'exposition (BitLocker, systèmes hors support, SMBv1, Telnet,
     FTP, certificats, services hors schéma) et les sites les plus exposés.
   Chaque ligne mène à la liste des machines concernées (exportable en CSV). */
(function () {
  'use strict';
  const $s = (q) => document.querySelector(q);
  const vue = $s('#vueSecurite');
  if (!vue) return;
  const el = (t, c, txt) => { const e = document.createElement(t); if (c) e.className = c; if (txt != null) e.textContent = txt; return e; };
  const nb = (n) => Number(n || 0).toLocaleString('fr-FR');
  const plur = (n, s, p) => nb(n) + ' ' + (n > 1 ? (p || s + 's') : s);
  const jourMois = (iso) => { const d = new Date(iso); return isNaN(d) ? '' : d.toLocaleDateString('fr-FR', { day: 'numeric', month: 'short' }); };
  const aller = (filtre) => { if (typeof allerMachines === 'function') allerMachines(filtre); };   // eslint-disable-line no-undef
  const NIV = { critique: 'critique', alerte: 'alerte', info: 'ok', ok: 'ok' };
  // « Integrated Lights-Out 4 (iLO 4) » -> « iLO 4 » ; « VMware VirtualCenter Server » -> « vCenter »
  const produitCourt = (p) => { const t = String(p || ''); const m = t.match(/(?:Lights-Out|iLO)\s*(\d)/i); if (m) return 'iLO ' + m[1];
    if (/VirtualCenter|vCenter/i.test(t)) return 'vCenter'; if (/ESXi/i.test(t)) return 'ESXi'; return t; };
  // un nom court, ou l'adresse entière (« 10.10.1.235 », pas « 10 »)
  const nomCourt = (n, ip) => { const t = String(n || ''); return !t ? (ip || '') : (/^\d+\.\d+\.\d+\.\d+$/.test(t) ? t : t.split('.')[0]); };
  let empreinte = '';

  /* (30/11, « quand on passe la souris sur 7 agents, de quel agent il s'agit ? ») une bulle au survol d'un compte : les
     machines qu'il recouvre. L'élément porte ._bulleQui = { titre, lignes: [{ nom, detail }], pied } ; une seule bulle,
     à l'allure de celle des pastilles (.bulle-etat), placée sous le compte, au-dessus si la fenêtre manque de hauteur. */
  let bqEl = null, bqCible = null, bqMin = 0;
  const BQ_MAX = 12;
  function cacherBulleQui() { clearTimeout(bqMin); bqMin = 0; bqCible = null; if (bqEl) bqEl.hidden = true; }
  function montrerBulleQui(c) {
    const d = c._bulleQui; if (!c.isConnected || !d) return;
    if (!bqEl) { bqEl = el('div', 'bulle-etat sec-bulle'); bqEl.setAttribute('role', 'tooltip'); bqEl.hidden = true; document.body.append(bqEl); }
    const b = bqEl; b.textContent = '';
    const tete = el('div', 'be-tete'); tete.append(el('strong', null, d.titre)); b.append(tete);
    const ul = el('ul', 'be-liste');
    for (const l of d.lignes.slice(0, BQ_MAX)) { const li = el('li'); li.append(el('b', null, l.nom)); if (l.detail) li.append(document.createTextNode(' — ' + l.detail)); ul.append(li); }
    b.append(ul);
    const pied = [];
    if (d.lignes.length > BQ_MAX) pied.push('et ' + nb(d.lignes.length - BQ_MAX) + ' autres');
    if (d.pied) pied.push(d.pied);
    if (pied.length) b.append(el('div', 'be-pied', pied.join(' · ')));
    b.classList.remove('en-haut'); b.style.left = '0px'; b.style.top = '0px'; b.hidden = false;
    const p = c.getBoundingClientRect(), lw = b.offsetWidth, lh = b.offsetHeight;
    const gauche = Math.max(8, Math.min(p.left - 12, window.innerWidth - lw - 8));
    let haut = p.bottom + 9;
    if (haut + lh > window.innerHeight - 8 && p.top - lh - 9 > 8) { haut = p.top - lh - 9; b.classList.add('en-haut'); }
    b.style.left = Math.round(gauche) + 'px'; b.style.top = Math.round(haut) + 'px';
    b.style.setProperty('--pointe', Math.round(p.left + Math.min(p.width, 60) / 2 - gauche) + 'px');
  }
  document.addEventListener('mouseover', (e) => {
    const c = e.target && e.target.closest ? e.target.closest('.sec-bulle-qui') : null;
    if (c === bqCible) return;
    cacherBulleQui();
    if (!c || !c._bulleQui) return;
    bqCible = c; bqMin = setTimeout(() => montrerBulleQui(c), 150);
  });
  document.addEventListener('scroll', cacherBulleQui, true);
  document.addEventListener('mousedown', cacherBulleQui, true);
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') cacherBulleQui(); });
  window.addEventListener('blur', cacherBulleQui);

  /* ---- les onglets (13/11) : une page chacun — les avis du CERT-FR, les postes et leurs
     logiciels, l'infrastructure et les sites, le BPDU Guard. Tout s'empilait sur une seule
     page (12,7 écrans à 1920 × 1000). Le dernier onglet ouvert est retenu dans cet onglet
     du navigateur ; « ?sec=bpdu » ouvre directement celui-là. ---- */
  const ONGLETS = ['veille', 'postes', 'infra', 'conteneurs', 'bpdu', 'wifi'];
  const boutonOnglet = (k) => vue.querySelector('.sec-onglets [data-onglet="' + k + '"]');
  const panneauOnglet = (k) => vue.querySelector('.sec-panneau[data-onglet="' + k + '"]');
  function montrerOnglet(cle, retenir) {
    if (!ONGLETS.includes(cle) || !boutonOnglet(cle) || !panneauOnglet(cle)) cle = 'veille';
    for (const k of ONGLETS) {
      const b = boutonOnglet(k), p = panneauOnglet(k); if (!b || !p) continue;
      b.setAttribute('aria-selected', String(k === cle)); b.tabIndex = k === cle ? 0 : -1; p.hidden = k !== cle;
    }
    if (retenir !== false) { try { sessionStorage.setItem('phare.sec.onglet', cle); } catch (e) { /* navigation privée */ } }
  }
  for (const k of ONGLETS) {
    const b = boutonOnglet(k); if (!b) continue;
    b.onclick = () => montrerOnglet(k);
    // flèches gauche et droite : d'un onglet au suivant (motif ARIA « tablist »)
    b.addEventListener('keydown', (ev) => {
      if (ev.key !== 'ArrowLeft' && ev.key !== 'ArrowRight') return;
      ev.preventDefault();
      const suiv = ONGLETS[(ONGLETS.indexOf(k) + (ev.key === 'ArrowRight' ? 1 : ONGLETS.length - 1)) % ONGLETS.length];
      montrerOnglet(suiv); const bs = boutonOnglet(suiv); if (bs) bs.focus();
    });
  }
  {
    let initial = new URLSearchParams(location.search).get('sec') || '';
    if (!ONGLETS.includes(initial)) { try { initial = sessionStorage.getItem('phare.sec.onglet') || ''; } catch (e) { initial = ''; } }
    montrerOnglet(initial, false);
  }

  /* Le menu d'état de l'onglet Machines : un filtre par logiciel à risque
     (« Logiciel : Office 2016 (412) »), en plus des filtres fixes du groupe. */
  let optionsVues = '';
  // « [Màj] Multiples vulnérabilités dans Microsoft Edge » -> « Microsoft Edge »
  const titreCourt = (t) => String(t || '').replace(/^\[M[aà]j\]\s*/i, '').replace(/^(Multiples\s+)?vuln[ée]rabilit[ée]s?\s+dans\s+(les\s+produits\s+|le\s+|la\s+|l[’']\s*)?/i, '');
  function majOptions(s) {
    const g = $s('#mOptSecu'); if (!g) return;
    const ls = s.logiciels || [];
    // (et, depuis le 03/11, les équipements d'un avis et les machines exposées d'un site)
    const avis = ((s.veille && s.veille.concernes) || []).filter(a => a.machines > 0);
    const sites = (s.exposition && s.exposition.sites) || [];
    const cle = ls.map(l => l.id + l.postes).join('|') + '#' + avis.map(a => a.ref + a.machines).join('|') + '#' + sites.map(x => x.site).join('|');
    if (cle === optionsVues) return;
    optionsVues = cle;
    const sel = $s('#mEtat'), garde = sel ? sel.value : '';
    for (const o of [...g.querySelectorAll('option[data-dyn]')]) o.remove();
    const ajout = (valeur, texte) => { const o = el('option', null, texte); o.value = valeur; o.dataset.dyn = '1'; g.append(o); };
    for (const l of ls) ajout('sec-l-' + l.id, 'Logiciel : ' + l.libelle + ' (' + nb(l.postes) + ')');
    for (const a of avis) ajout('sec-a-' + a.ref, 'Avis : ' + titreCourt(a.titre) + ' du ' + jourMois(a.date) + ' (' + nb(a.machines) + ')');
    for (const x of sites) ajout('sec-site:' + x.site, 'Site exposé : ' + x.site);
    if (sel && garde && sel.value !== garde) sel.value = garde;
  }

  // une ligne cliquable, à l'allure de celles de la conformité
  function ligne(ul, niveau, nombre, texte, detail, action, titre) {
    const li = el('li'); li.dataset.niveau = niveau;
    const b = el('button', 'conf-ligne'); b.type = 'button';
    if (titre) b.title = titre;
    b.append(el('strong', null, nombre), el('span', 'conf-texte', texte));
    if (detail) b.append(el('span', 'conf-detail', detail));
    if (action) b.onclick = action; else b.disabled = true;
    li.append(b); ul.append(li);
  }

  /* ---- la synthèse : quatre chiffres ---- */
  /* (lot 188, « rajouter les catégories qu'on souhaite en haut, comme pour la vue d'ensemble ») LES CHIFFRES AU CHOIX : un
     catalogue ; les cinq d'avant par défaut. « Personnaliser les chiffres » passe la bande EN ÉDITION, le geste des ronds de
     l'accueil (lot 144) : le titre d'un chiffre devient un menu (le remplacer), ✕ le retire, ⠿ le déplace (à la souris, ou
     aux flèches), « + » en ajoute (8 au plus) ; chaque geste s'applique et s'enregistre aussitôt (chiffresPrefs, app.js :
     au nom du compte, sinon dans ce navigateur). Un chiffre sans donnée (pas de contrôleur, pas de lecteur de conteneurs)
     ne paraît pas — sauf en édition, pour pouvoir le retirer. */
  const CHIFFRES_DEFAUT = ['kev', 'avis', 'logiciels', 'smb1', 'conteneurs'];
  const CHIFFRES_MAX = 8;
  const aSnmp = () => { montrerOnglet('postes'); setTimeout(() => { const d = $s('#secExposition details.sec-snmp'); if (d) { d.open = true; d.scrollIntoView({ block: 'start', behavior: 'smooth' }); } }, 60); };
  const CHIFFRES = {
    kev: { nom: 'Failles exploitées (KEV)', calc: (s) => { const cs = (s.veille && s.veille.concernes) || [], n = cs.filter(exploiteeIci).length, v = cs.filter(a => (a.exploitees || []).length).length - n;
      return { n, niveau: n ? 'critique' : 'ok', lib: n > 1 ? 'failles exploitées vous concernent' : 'faille exploitée vous concerne', sous: v > 0 ? 'et ' + v + ' à vérifier' : 'catalogue KEV de la CISA', action: () => montrerOnglet('veille') }; } },
    avis: { nom: 'Avis du CERT-FR', calc: (s) => { const n = ((s.veille && s.veille.concernes) || []).filter(a => a.statut === 'concerne').length;
      return { n, niveau: n ? 'alerte' : 'ok', lib: n > 1 ? 'avis du CERT-FR concernent le parc' : 'avis du CERT-FR concerne le parc', sous: s.veille && s.veille.avis ? s.veille.avis + ' avis lus en 90 jours' : '', action: () => montrerOnglet('veille') }; } },
    logiciels: { nom: 'Postes à logiciel à risque', calc: (s) => { const n = s.postesLogiciels || 0, crit = (s.logiciels || []).filter(l => l.gravite === 'critique').reduce((t, l) => t + l.postes, 0);
      return { n, niveau: n ? 'alerte' : 'ok', lib: n > 1 ? 'postes ont un logiciel à risque' : 'poste a un logiciel à risque', sous: crit ? 'dont ' + nb(crit) + ' avec une faille exploitée' : 'd’après GLPI', action: () => aller('sec-logiciels') }; } },
    smb1: { nom: 'SMBv1 accepté', calc: (s) => { const x = s.exposition || {}, n = x.smb1 || 0;
      return { n, niveau: n ? 'critique' : 'ok', lib: 'SMBv1 encore accepté', sous: x.smb1Testes ? 'sur ' + plur(x.smb1Testes, 'machine testée', 'machines testées') : 'test une fois par jour', action: n ? () => aller('sec-smb1') : null }; } },
    conteneurs: { nom: 'Conteneurs à risque', calc: (s, etat) => { const cv = etat.conteneurs && etat.conteneurs.versions; if (!cv || !(cv.conteneurs || []).length) return null;
      const n = cv.nRisque || 0, cr = cv.conteneurs.some(c => c.niveau === 'critique');
      return { n, niveau: n ? (cr ? 'critique' : 'alerte') : 'ok', lib: n > 1 ? 'conteneurs ont une version à risque' : 'conteneur a une version à risque', sous: cv.nRetard ? nb(cv.nRetard) + ' en retard de correctifs' : 'sur ' + plur(cv.conteneurs.length, 'conteneur'), action: () => montrerOnglet('conteneurs') }; } },
    snmp: { nom: 'SNMP par défaut', calc: (s) => { const x = s.exposition || {}; if (typeof x.snmpDefaut !== 'number') return null; const a = x.snmpDefaut || 0, i = x.snmpDefautImprimantes || 0;
      return { n: a + i, niveau: a ? 'alerte' : 'ok', lib: (a + i) > 1 ? 'appareils en SNMP par défaut' : 'appareil en SNMP par défaut', sous: a ? 'dont ' + nb(a) + ' à corriger d’abord' : (i ? nb(i) + ' imprimantes en « public » seul' : 'test une fois par jour'), action: (a + i) ? aSnmp : null }; } },
    bitlocker: { nom: 'Postes sans BitLocker', calc: (s, etat) => { const bl = (etat.conformite || {}).bitlocker; if (!bl) return null; const n = (bl.non || 0) + (bl.partiel || 0);
      return { n, niveau: n ? 'critique' : 'ok', lib: n > 1 ? 'postes sans BitLocker' : 'poste sans BitLocker', sous: 'un portable perdu, ses données lisibles', action: n ? () => aller('conf-bitlocker') : null }; } },
    horssupport: { nom: 'Systèmes sans correctifs', calc: (s, etat) => { const h = (etat.conformite || {}).horsSupport; if (!h) return null; const n = h.reduce((t, x) => t + (x.n || 0), 0);
      return { n, niveau: n ? 'critique' : 'ok', lib: n > 1 ? 'systèmes sans correctifs de sécurité' : 'système sans correctifs de sécurité', sous: h.slice(0, 2).map(x => x.n + ' × ' + x.libelle).join(' · ') || 'hors support', action: n ? () => aller('conf-support') : null }; } },
    clair: { nom: 'Administrations en clair', calc: (s) => { const x = s.exposition || {}, n = (x.telnet || 0) + (x.vnc || 0);
      return { n, niveau: n ? 'alerte' : 'ok', lib: n > 1 ? 'administrations en clair' : 'administration en clair', sous: 'Telnet : ' + nb(x.telnet || 0) + ' · VNC : ' + nb(x.vnc || 0), action: n ? () => aller('conf-clair') : null }; } },
    ftp: { nom: 'Serveurs FTP en clair', calc: (s) => { const n = (s.exposition || {}).ftp || 0;
      return { n, niveau: n ? 'alerte' : 'ok', lib: n > 1 ? 'serveurs FTP en clair' : 'serveur FTP en clair', sous: 'surtout des imprimantes (numérisation)', action: n ? () => aller('sec-ftp') : null }; } },
    agents: { nom: 'Agents NSClient++ à risque', calc: (s) => { const x = s.exposition || {}, n = x.agentsAnciens || 0;
      return { n, niveau: n ? 'alerte' : 'ok', lib: n > 1 ? 'agents NSClient++ à risque' : 'agent NSClient++ à risque', sous: x.agentDerniere ? 'dernière publiée : ' + x.agentDerniere : 'branche 0.5 ou version de sécurité parue', action: n ? () => aller('sec-agent05') : null }; } },
    bibliotheques: { nom: 'Bibliothèques avec faille', calc: (s, etat) => { const b = etat.conteneurs && etat.conteneurs.bibliotheques; if (!b || !b.installe) return null; const n = b.nf || 0;
      return { n, niveau: b.kev ? 'critique' : (n ? 'alerte' : 'ok'), lib: n > 1 ? 'bibliothèques avec une faille connue' : 'bibliothèque avec une faille connue', sous: 'sur ' + nb(b.n || 0) + ' dans les conteneurs' + (b.kev ? ' · ' + nb(b.kev) + ' exploitée(s)' : ''), action: () => montrerOnglet('conteneurs') }; } },
    wifi: { nom: 'Sites Wi-Fi en écart', calc: (s, etat) => { const w = etat.wifi; if (!w || !w.lu) return null; const n = w.sitesEcarts || 0;
      return { n, niveau: n ? 'alerte' : 'ok', lib: n > 1 ? 'sites Wi-Fi s’écartent du modèle' : 'site Wi-Fi s’écarte du modèle', sous: 'sur ' + plur(w.sitesAvecBornes || 0, 'site avec bornes', 'sites avec bornes'), action: () => montrerOnglet('wifi') }; } },
    certificats: { nom: 'Certificats expirés ou bientôt', calc: (s, etat) => { const l = (etat.certificats || []).filter(c => c.etat === 'alerte' || c.etat === 'critique'); const n = l.length;
      return { n, niveau: l.some(c => c.etat === 'critique') ? 'critique' : (n ? 'alerte' : 'ok'), lib: n > 1 ? 'certificats expirés ou bientôt' : 'certificat expiré ou bientôt', sous: l.slice(0, 2).map(c => String(c.libelle || '').split(' · ')[0]).join(', ') || 'sur ' + plur((etat.certificats || []).length, 'certificat suivi', 'certificats suivis'), action: n ? () => montrerOnglet('postes') : null }; } },
    infra: { nom: 'Infrastructure vulnérable', calc: (s) => { const l = (s.infra || []).filter(x => x.gravite); const n = l.length;
      return { n, niveau: l.some(x => x.gravite === 'critique') ? 'critique' : (n ? 'alerte' : 'ok'), lib: n > 1 ? 'équipements d’infrastructure vulnérables' : 'équipement d’infrastructure vulnérable', sous: 'iLO, ESXi, vCenter, FortiGate, switchs', action: () => montrerOnglet('infra') }; } }
  };
  const listeChiffres = () => { let l = []; try { l = (typeof chiffresPrefs === 'function' ? chiffresPrefs() : []); } catch (e) { l = []; } l = l.filter(k => CHIFFRES[k]).slice(0, CHIFFRES_MAX); return l.length ? l : CHIFFRES_DEFAUT.slice(); };   // eslint-disable-line no-undef
  const egalDefautC = (l) => l.join('|') === CHIFFRES_DEFAUT.join('|');
  let chiffresDernier = null, enEditionC = false, btChiffres = null, aideChiffres = null, razChiffres = null, menuC = null;
  function construireChiffresUi() {
    const tete = $s('#vueSecurite .sec-tete');
    if (btChiffres || !tete) return;
    btChiffres = el('button', 've-perso-bt sc-perso'); btChiffres.type = 'button';
    aideChiffres = el('span', 've-perso-aide'); aideChiffres.hidden = true;
    razChiffres = el('button', 'lien-txt ve-perso-raz', 'Revenir aux chiffres par défaut'); razChiffres.type = 'button'; razChiffres.hidden = true;
    razChiffres.onclick = () => reglerChiffres(CHIFFRES_DEFAUT.slice());
    const ligneP = el('div', 'sc-perso-ligne'); ligneP.append(btChiffres, aideChiffres, razChiffres);
    tete.append(ligneP);
    btChiffres.onclick = () => basculerEditionC(!enEditionC);
    libelleBtC();
  }
  function libelleBtC() {
    btChiffres.textContent = '';
    const ns = 'http://www.w3.org/2000/svg', ic = document.createElementNS(ns, 'svg'), p = document.createElementNS(ns, 'path');
    ic.setAttribute('viewBox', '0 0 24 24'); ic.setAttribute('aria-hidden', 'true'); ic.setAttribute('focusable', 'false');
    p.setAttribute('d', enEditionC ? 'M5 12.5l4.5 4.5L19 7.5' : 'M4 7h9M17 7h3M4 17h3M11 17h9M15 5v4M9 15v4'); ic.append(p);
    btChiffres.append(ic, document.createTextNode(enEditionC ? 'Terminé' : 'Personnaliser les chiffres'));
    btChiffres.setAttribute('aria-pressed', String(enEditionC));
  }
  function basculerEditionC(oui) {
    enEditionC = !!oui; fermerMenuC();
    libelleBtC();
    aideChiffres.hidden = !enEditionC;
    let duCompte = false; try { duCompte = typeof prefsDuCompte === 'function' && prefsDuCompte(); } catch (e) { duCompte = false; }   // eslint-disable-line no-undef
    aideChiffres.textContent = duCompte ? 'retenu pour votre compte' : 'retenu dans ce navigateur';
    btChiffres.title = enEditionC ? 'Cliquez le titre d’un chiffre pour le remplacer, ✕ pour le retirer, ⠿ pour le déplacer' : '';
    if (chiffresDernier) rendreChiffres(chiffresDernier.s, chiffresDernier.etat);
  }
  const moinsDAnimC = () => !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
  function positionsC() { const m = new Map(); for (const c of document.querySelectorAll('#secChiffres > [data-cle]')) m.set(c.dataset.cle, c.getBoundingClientRect()); return m; }
  function animerC(avant) {
    if (moinsDAnimC()) return;
    for (const c of document.querySelectorAll('#secChiffres > [data-cle]')) {
      const r = c.getBoundingClientRect(), a = avant.get(c.dataset.cle);
      c.style.transition = 'none';
      if (a) { const dx = a.left - r.left, dy = a.top - r.top; if (Math.abs(dx) < 1 && Math.abs(dy) < 1) { c.style.transition = ''; continue; } c.style.transform = 'translate(' + dx + 'px, ' + dy + 'px)'; }
      else { c.style.transform = 'scale(.92)'; c.style.opacity = '0'; }
      void c.offsetWidth;
      c.style.transition = 'transform .32s cubic-bezier(.2,.8,.2,1), opacity .25s ease'; c.style.transform = ''; c.style.opacity = '';
      let fait = false; const fin = () => { if (fait) return; fait = true; c.style.transition = ''; };
      c.addEventListener('transitionend', fin, { once: true }); setTimeout(fin, 450);
    }
  }
  function reglerChiffres(l, focus) {
    const avant = positionsC();
    try { if (typeof chiffresPrefs === 'function') chiffresPrefs(egalDefautC(l) ? [] : l); } catch (e) { /* le choix vaut pour cette page */ }   // eslint-disable-line no-undef
    if (chiffresDernier) rendreChiffres(chiffresDernier.s, chiffresDernier.etat, focus || {});
    animerC(avant);
  }
  function fermerMenuC() { if (menuC) { if (menuC.ancre) menuC.ancre.setAttribute('aria-expanded', 'false'); menuC.pop.remove(); document.removeEventListener('pointerdown', menuC.dehors, true); menuC = null; } }
  // le menu : remplacer un chiffre (quoi = 'remplacer', cle) ou en ajouter un (quoi = 'ajouter')
  function ouvrirMenuC(ancre, quoi, cle) {
    fermerMenuC();
    const liste = listeChiffres(), s = chiffresDernier && chiffresDernier.s, etat = chiffresDernier && chiffresDernier.etat;
    const pop = el('div', 're-pop sc-pop'); pop.setAttribute('role', 'dialog'); pop.setAttribute('aria-label', quoi === 'ajouter' ? 'Ajouter un chiffre' : 'Remplacer ce chiffre');
    pop.append(el('p', 're-g', quoi === 'ajouter' ? 'Ajouter un chiffre' : 'Remplacer par'));
    const choix = Object.keys(CHIFFRES).filter(k => k === cle || !liste.includes(k));
    if (!choix.length) pop.append(el('p', 're-rien', 'Tous les chiffres sont déjà là.'));
    for (const k of choix) {
      const o = el('button', 're-o' + (k === cle ? ' re-actuel' : '')); o.type = 'button';
      let r = null; try { r = s ? CHIFFRES[k].calc(s, etat) : null; } catch (e) { r = null; }
      o.append(el('i'), document.createTextNode(CHIFFRES[k].nom), el('small', null, r ? nb(r.n) : '—'));
      o.onclick = () => {
        fermerMenuC();
        if (k === cle) return;
        const l = liste.slice();
        if (quoi === 'ajouter') l.push(k); else l.splice(l.indexOf(cle), 1, k);
        reglerChiffres(l, { cle: k, quoi: 'sc-menu' });
      };
      pop.append(o);
    }
    const vue = $s('#vueSecurite'); vue.append(pop);
    const rv = vue.getBoundingClientRect(), ra = ancre.getBoundingClientRect();
    pop.style.left = Math.max(4, Math.min(ra.left - rv.left, rv.width - pop.offsetWidth - 4)) + 'px';
    pop.style.top = (ra.bottom - rv.top + 6) + 'px';
    ancre.setAttribute('aria-expanded', 'true');
    const dehors = (ev) => { if (!pop.contains(ev.target) && ev.target !== ancre && !ancre.contains(ev.target)) fermerMenuC(); };
    document.addEventListener('pointerdown', dehors, true);
    pop.addEventListener('keydown', (ev) => { if (ev.key === 'Escape') { ev.preventDefault(); fermerMenuC(); ancre.focus(); } });
    menuC = { pop, ancre, dehors };
    const premier = pop.querySelector('.re-o:not(.re-actuel)') || pop.querySelector('.re-o'); if (premier) premier.focus();
  }
  // glisser la poignée : la carte suit, et prend la place du chiffre le plus proche au lâcher
  function glisserC(ev, carte, i, liste) {
    if (ev.button !== 0) return;
    ev.preventDefault();
    const x0 = ev.clientX, y0 = ev.clientY; let bouge = false;
    carte.classList.add('sc-glisse');
    const autres = [...document.querySelectorAll('#secChiffres > [data-cle]')];
    const mv = (e) => { const dx = e.clientX - x0, dy = e.clientY - y0; if (Math.abs(dx) + Math.abs(dy) > 3) bouge = true; carte.style.transform = 'translate(' + dx + 'px, ' + dy + 'px)'; };
    const fin = (e) => {
      document.removeEventListener('pointermove', mv); document.removeEventListener('pointerup', fin); document.removeEventListener('pointercancel', fin);
      carte.classList.remove('sc-glisse');
      if (!bouge) { carte.style.transform = ''; return; }
      let j = i, d0 = Infinity;
      autres.forEach((c, k) => { const r = c.getBoundingClientRect(); const cx = r.left + r.width / 2, cy = r.top + r.height / 2; const d = Math.hypot(cx - e.clientX, cy - e.clientY); if (d < d0) { d0 = d; j = k; } });
      carte.style.transform = '';
      if (j === i) return;
      const l = liste.slice(); l.splice(j, 0, l.splice(i, 1)[0]); reglerChiffres(l, { cle: liste[i], quoi: 'sc-poignee' });
    };
    document.addEventListener('pointermove', mv); document.addEventListener('pointerup', fin); document.addEventListener('pointercancel', fin);
  }
  let sigChiffres = '';
  function rendreChiffres(s, etat, focus) {
    chiffresDernier = { s, etat };
    construireChiffresUi();
    const liste = listeChiffres();
    // en édition, la bande n'est refaite qu'après un geste ou si la liste a changé : refaite à chaque état (5 s), elle
    // refermerait le menu et ferait perdre le clavier
    const sigL = liste.join('|') + '|' + enEditionC;
    if (enEditionC && focus === undefined && sigL === sigChiffres) return;
    sigChiffres = sigL;
    const box = $s('#secChiffres'); box.textContent = '';
    box.classList.toggle('en-edition', enEditionC);
    if (razChiffres) razChiffres.hidden = !enEditionC || egalDefautC(liste);
    liste.forEach((cle, i) => {
      let r = null; try { r = CHIFFRES[cle].calc(s, etat); } catch (e) { r = null; }
      if (!r && !enEditionC) return;
      const t = el(enEditionC ? 'div' : 'button', 'sec-chiffre'); t.dataset.cle = cle;
      if (!enEditionC) t.type = 'button';
      t.dataset.niveau = r ? r.niveau : 'ok';
      t.append(el('strong', null, r ? nb(r.n) : '—'));
      if (enEditionC) {
        const m = el('button', 'sc-menu', CHIFFRES[cle].nom); m.type = 'button'; m.dataset.cle = cle;
        m.setAttribute('aria-haspopup', 'dialog'); m.setAttribute('aria-expanded', 'false'); m.setAttribute('aria-label', '« ' + CHIFFRES[cle].nom + ' » : le remplacer par un autre chiffre');
        m.onclick = () => { if (menuC && menuC.ancre === m) { fermerMenuC(); return; } ouvrirMenuC(m, 'remplacer', cle); };
        t.append(m);
        const x = el('button', 'sc-x', '✕'); x.type = 'button'; x.dataset.cle = cle; x.title = 'Retirer ce chiffre'; x.setAttribute('aria-label', 'Retirer « ' + CHIFFRES[cle].nom + ' »'); x.disabled = liste.length <= 1;
        x.onclick = () => { const voisin = liste[i + 1] || liste[i - 1]; reglerChiffres(liste.filter(k => k !== cle), { cle: voisin, quoi: 'sc-x' }); };
        const p = el('button', 'sc-poignee', '⠿'); p.type = 'button'; p.dataset.cle = cle; p.title = 'Glisser pour déplacer'; p.setAttribute('aria-label', 'Déplacer « ' + CHIFFRES[cle].nom + ' » : flèches gauche et droite, ou glisser');
        p.onkeydown = (ev) => {
          const j = ev.key === 'ArrowLeft' ? i - 1 : (ev.key === 'ArrowRight' ? i + 1 : null);
          if (j == null) return;
          ev.preventDefault(); if (j < 0 || j >= liste.length) return;
          const l = liste.slice(); l.splice(j, 0, l.splice(i, 1)[0]); reglerChiffres(l, { cle, quoi: 'sc-poignee' });
        };
        p.onpointerdown = (ev) => glisserC(ev, t, i, liste);
        t.append(x, p);
        if (!r) t.append(el('span', 'sec-c-sous', 'pas de donnée ici'));
      } else {
        t.append(el('span', 'sec-c-lib', r.lib));
        if (r.sous) t.append(el('span', 'sec-c-sous', r.sous));
        if (r.action) t.onclick = r.action; else t.disabled = true;
      }
      box.append(t);
    });
    if (enEditionC && liste.length < CHIFFRES_MAX) {
      const plus = el('button', 'sc-plus'); plus.type = 'button'; plus.dataset.cle = '+';
      plus.setAttribute('aria-haspopup', 'dialog'); plus.setAttribute('aria-expanded', 'false');
      plus.append(el('span', 're-plus-rond', '+'), document.createTextNode('Ajouter un chiffre'), el('small', null, nb(liste.length) + ' sur ' + CHIFFRES_MAX));
      plus.onclick = () => { if (menuC && menuC.ancre === plus) { fermerMenuC(); return; } ouvrirMenuC(plus, 'ajouter', null); };
      box.append(plus);
    }
    // le clavier revient où il était (après un geste)
    if (focus && focus.cle) { const f = box.querySelector('.' + focus.quoi + '[data-cle="' + focus.cle + '"]') || box.querySelector('[data-cle="' + focus.cle + '"] .sc-menu'); if (f) f.focus(); }
  }
  // le badge de l'onglet : les failles exploitées qui concernent le parc (même onglet fermé)
  // (ADRIA, 23/12, « il ne faut plus de fausse alerte ») celles qu'un équipement porte vraiment ; « à vérifier » reste dans la liste
  function exploiteeIci(a) { return (a.produits || []).some(p => p.statut === 'concerne' && (p.exploitees || a.exploitees || []).length); }
  function majBadge(s) {
    const bd = $s('#badgeSecurite'); if (!bd) return;
    const n = ((s.veille && s.veille.concernes) || []).filter(exploiteeIci).length;
    const t = n ? String(n) : '';
    if (bd.textContent === t && bd.hidden === !n) return;
    bd.hidden = !n; bd.textContent = t; bd.title = n ? n + (n > 1 ? ' failles exploitées vous concernent' : ' faille exploitée vous concerne') : '';
  }

  /* ---- la veille du CERT-FR ---- */
  function rendreVeille(v) {
    const box = $s('#secVeille'); box.textContent = '';
    v = v || {};
    const liste = v.concernes || [];
    $s('#secVeilleCompte').textContent = liste.length ? String(liste.length) : '';   // (sur l'onglet, depuis le 13/11)
    if (!v.lu) { box.append(el('p', 'sd-attente', 'Première lecture du CERT-FR en cours (quelques minutes après le démarrage de Phare).')); return; }
    if (!liste.length) box.append(el('p', 'au-ok', 'Aucun avis des 60 derniers jours ne concerne un logiciel, un système ou un matériel connu du parc.'));
    const ul = el('ul', 'sec-avis');
    for (const a of liste) {
      const li = el('li', 'sec-a'); li.dataset.niveau = exploiteeIci(a) ? 'critique' : (a.statut === 'concerne' || (a.exploitees || []).length ? 'alerte' : 'ok');
      const tete = el('div', 'sec-a-tete');
      tete.append(el('span', 'sec-a-type', a.type === 'alerte' ? 'Alerte CERT-FR' : 'Avis'));
      const t = el('a', 'sec-a-titre', a.titre); t.href = a.lien; t.target = '_blank'; t.rel = 'noopener noreferrer'; t.title = a.ref + ' — ouvrir sur le site du CERT-FR';
      tete.append(t, el('span', 'sec-a-date', jourMois(a.date)));
      li.append(tete);
      const marques = el('div', 'sec-a-marques');
      if ((a.exploitees || []).length) { const m = el('span', 'svc-resume', '⚠ exploitée (' + a.exploitees.join(', ') + ')'); m.dataset.niveau = exploiteeIci(a) ? 'critique' : 'alerte'; marques.append(m); }
      if (a.rancon) { const m = el('span', 'svc-resume', 'utilisée par des rançongiciels'); m.dataset.niveau = 'critique'; marques.append(m); }
      if ((a.risques || []).length) marques.append(el('span', 'sec-a-risque', a.risques.join(' · ')));
      if (marques.childNodes.length) li.append(marques);
      for (const p of a.produits || []) {
        const d = el('div', 'sec-a-prod'); d.dataset.statut = p.statut;
        const nom = el('strong', null, p.produit);
        let quoi;
        if (p.statut === 'concerne') quoi = plur(p.touches, 'installation concernée', 'installations concernées') + ((p.versions || []).length ? ' : ' + p.versions.map(x => x.v + ' × ' + x.n).join(', ') : '');
        else quoi = 'à vérifier : version inconnue de Phare, ou inventaire de plus de deux mois' + (p.exemple ? ' (présent : ' + p.exemple + (p.autres ? ' et ' + p.autres + ' autre' + (p.autres > 1 ? 's' : '') : '') + ')' : '');
        d.append(nom, el('span', null, ' — ' + quoi));
        if (p.description) d.title = p.description;
        li.append(d);
        // à vérifier : ce que l'avis vise, en clair, pour le comparer à ce qu'on a (06/11)
        if (p.statut !== 'concerne' && p.description) {
          const vise = p.description.length > 220 ? p.description.slice(0, 220).replace(/\s+\S*$/, '') + '…' : p.description;
          li.append(el('div', 'sec-a-vise', 'L’avis vise : ' + vise));
        }
      }
      // les équipements touchés — ou à vérifier, version inconnue — dans l'onglet Machines (exportables en CSV)
      if (a.machines) {
        const tous = a.aVerifier && a.aVerifier === a.machines;
        const b = el('button', 'sec-a-voir', 'Voir ' + (a.machines > 1 ? 'les ' + nb(a.machines) + (tous ? ' équipements à vérifier' : ' équipements concernés') : (tous ? 'l’équipement à vérifier' : 'l’équipement concerné')) + ' →');
        b.type = 'button'; b.onclick = () => aller('sec-a-' + a.ref);
        li.append(b);
      }
      ul.append(li);
    }
    box.append(ul);
    const pied = el('p', 'conf-source');
    pied.textContent = 'D’après le CERT-FR (ANSSI) et le catalogue KEV de la CISA (' + nb(v.kev) + ' failles exploitées) · lu' +
      (typeof horodateCourt === 'function' ? horodateCourt(v.lu) : '') + (v.erreur ? ' · dernière lecture en échec : ' + v.erreur : '');   // eslint-disable-line no-undef
    box.append(pied);
  }

  /* ---- les logiciels à risque (GLPI) ---- */
  function rendreLogiciels(s) {
    const box = $s('#secLogiciels'); box.textContent = '';
    const ls = s.logiciels || [];
    $s('#secLogCompte').textContent = s.postesLogiciels ? '(' + plur(s.postesLogiciels, 'poste') + ')' : '';
    // (lot 168, sa demande : « une petite pastille comme quoi il y a des MAJ de dispo, et renommer l'onglet » → « Mises à jour
    // et hygiène », la pastille = les logiciels à mettre à jour, rouge tant qu'un critique reste ; au survol, le détail et
    // les mises à jour disponibles des agents)
    const aMaj = ls.filter(l => l.gravite === 'critique' || l.gravite === 'alerte');
    const crit = aMaj.filter(l => l.gravite === 'critique');
    const pa = $s('#secPostesCompte'), onglet = $s('#secOngletPostes');
    if (pa) {
      pa.textContent = aMaj.length ? String(aMaj.length) : '';
      pa.dataset.niveau = crit.length ? 'critique' : 'alerte';
      const mj = s.exposition && s.exposition.agentsMaj;
      const titre = [aMaj.length ? plur(aMaj.length, 'logiciel', 'logiciels') + ' à mettre à jour sur les postes' + (crit.length ? ', dont ' + crit.map(l => l.libelle + ' (' + plur(l.postes, 'poste') + ', critique)').join(', ') : '') : '',
        mj && mj.n ? 'NSClient++ ' + mj.derniere + ' disponible (' + plur(mj.n, 'agent') + ')' : ''].filter(Boolean).join(' · ');
      if (onglet) { if (titre) onglet.title = titre; else onglet.removeAttribute('title'); }
      pa.setAttribute('aria-label', aMaj.length ? plur(aMaj.length, 'logiciel', 'logiciels') + ' à mettre à jour' : '');
    }
    if (!s.logicielsLus && !ls.length) { box.append(el('p', 'sd-attente', 'Les logiciels se lisent dans GLPI avec l’inventaire des postes (toutes les trois heures).')); return; }
    if (!ls.length) { box.append(el('p', 'au-ok', 'Aucun logiciel à risque parmi ceux que Phare surveille.')); return; }
    const ul = el('ul', 'cv-liste conf-liste');
    for (const l of ls) {
      const ver = (l.versions || []).map(x => String(x.v).replace(/^ad /, '') + ' × ' + x.n).join(', ');
      ligne(ul, NIV[l.gravite] || 'alerte', nb(l.postes), l.libelle + (l.gravite === 'critique' ? ' — failles exploitées' : ''),
        l.raison + (ver ? ' · ' + ver : '') + (l.cves ? ' · ' + l.cves : ''), () => aller('sec-l-' + l.id), 'Voir les postes (exportable en CSV)');
    }
    box.append(ul);
    box.append(el('p', 'conf-source', 'D’après GLPI' + (s.logicielsLus && typeof horodateCourt === 'function' ? ' · lu' + horodateCourt(s.logicielsLus) : '') + '.'));   // eslint-disable-line no-undef
  }

  /* ---- les versions dans les conteneurs (lot 118, Versions.ps1) ----
     Ce que chacun contient, la fin de support de chaque logiciel, les avis du CERT-FR qui le visent. Un risque
     (plus suivi, faille connue) est une alerte ; un simple retard de correctifs est montré, sans alarme. Tout est
     posé en texte : les noms et versions viennent du serveur. ---- */
  const CT_NIV = { critique: 'critique', alerte: 'alerte', info: 'info', ok: 'ok', inconnu: 'inconnu' };
  const CT_LIB = { critique: 'faille exploitée', alerte: 'à risque', info: 'à mettre à jour', ok: 'à jour', inconnu: 'version inconnue' };
  const CT_RANG = { critique: 0, alerte: 1, info: 2, inconnu: 3, ok: 4 };
  const CT_FILTRES = [['tous', 'Tous'], ['risque', 'À risque'], ['maj', 'À mettre à jour'], ['inconnu', 'Version inconnue']];
  let ctFiltre = 'tous';
  const jourFr = (t) => { const m = /^(\d{4})-(\d\d)-(\d\d)$/.exec(String(t || '')); return m ? m[3] + '/' + m[2] + '/' + m[1] : ''; };
  // ce qu'on dit d'un logiciel : [texte, niveau]
  function verdictComposant(c) {
    const exp = (c.avis || []).find(a => a.x);
    if (exp) return ['faille exploitée par des attaquants (' + exp.ref + ')', 'critique'];
    if (c.statut === 'fin') return ['plus suivi' + (c.fin ? ' depuis le ' + jourFr(c.fin) : ''), 'alerte'];
    if ((c.avis || []).length) return ['faille connue : ' + c.avis.map(a => a.ref).join(', ') + (c.corriger && c.corriger.vers ? ' — corrigée en ' + c.corriger.vers : ''), 'alerte'];
    if (c.statut === 'bientot') return ['fin de support le ' + jourFr(c.fin), 'info'];
    if (c.statut === 'retard') return ['en retard : ' + c.dernier + ' est sortie', 'info'];
    if (c.statut === 'distro') return ['suivi par ' + ({ alpine: 'Alpine', debian: 'Debian', ubuntu: 'Ubuntu' }[c.distro] || 'la distribution'), 'ok'];
    if (c.statut === 'ok') return [c.fin ? 'suivi jusqu’au ' + jourFr(c.fin) : 'suivi', 'ok'];
    return [c.v ? 'non jugé (pas de table de support)' : 'version inconnue', 'inconnu'];
  }
  /* (lot 148) COMMENT CORRIGER — « savoir comment faire pour corriger la faille ». Le serveur dit quoi (Versions.ps1,
     Get-ConseilCorrection) : la version qui corrige (d'après l'avis) et la manière, selon l'image. Tout en texte. */
  const BASES_DONNEES = ['mariadb', 'mysql', 'postgresql', 'mongodb', 'elasticsearch', 'redis', 'valkey'];
  function conseilCorrection(cp) {
    const k = cp.corriger; if (!k) return null;
    const cible = k.vers ? cp.lib + ' ' + k.vers + ' ou plus' : (k.gamme ? 'la gamme ' + k.gamme : 'une version suivie');
    const bloc = el('div', 'sec-ct-corr');
    bloc.append(el('strong', null, 'Pour corriger'));
    const ol = el('ol', 'sec-ct-etapes');
    const etape = (...morceaux) => { const li = el('li'); for (const m of morceaux) li.append(typeof m === 'string' ? document.createTextNode(m) : m); ol.append(li); };
    const cmd = (t) => el('code', null, t);
    // (lot 149) l'interface web de mise à jour des conteneurs (Castor) : quand elle suffit, c'est la première étape
    if (k.interface) {
      etape('Depuis ' + k.interface + ' : bouton « mise à jour » (⤓) de ce conteneur, s’il l’annonce' + (k.vers || k.gamme ? ' — l’image publiée doit apporter ' + cible : '') + '.');
      // (ADRIA, 23/12, « il ne me propose pas de mettre à jour »)
      etape('S’il n’annonce rien : bouton « Vérifier les mises à jour » (il ne regarde que toutes les six heures). Toujours rien : l’éditeur n’a pas encore publié d’image corrigée, réessayer plus tard.');
      etape('Ou, en ligne de commande, dans le dossier du projet : ', cmd('sudo docker compose pull'), ' puis ', cmd('sudo docker compose up -d'), '.');
      etape('Le risque s’efface quelques minutes après : un conteneur recréé est relu dans les deux minutes, puis la veille repasse.');
      bloc.append(ol);
      return bloc;
    }
    if (k.interfaceVue) etape(k.interfaceVue + ' ne suffit pas ici : ' + (k.quoi === 'phare' || k.quoi === 'construire' || k.quoi === 'script' ? 'l’image est construite sur le serveur, il ne sait pas la reconstruire.' : 'l’étiquette « ' + (k.tag || '?') + ' » fige la version, il retirerait la même.'));
    if (k.quoi === 'phare') {
      // (lot 253, « lancer ce script sur le serveur ») outils/mettre-a-jour-phare.sh fait tout ; une gamme à changer lui est donnée
      // (ADRIA, 16/12) le chemin vient du serveur (k.script : PHARE_DOSSIER_HOTE du conteneur) — /home/docker/phare à l'ADRIA
      etape('Sur SRV-Docker, lancer ce script (un clic sélectionne la commande) : ', cmd('sudo bash ' + (k.script || '/mnt/docker-data/docker-shared/phare/outils/mettre-a-jour-phare.sh') + (!k.vers && k.gamme ? ' ' + k.gamme : '')));
      etape('Il prend la dernière version corrigée, vérifie son empreinte, reconstruit l’image et remplace Phare, coupé une minute environ. Si Phare ne repart pas, il remet l’ancienne version.');
    } else if (k.quoi === 'script') {
      // (ADRIA, 23/12, « dire comment faire dans l'interface web comme pour mettre à jour le conteneur Phare ») config.json, scriptsConteneurs
      etape('Sur SRV-Docker, lancer ce script (un clic sélectionne la commande) : ', cmd('sudo bash ' + k.script));
      etape('Il reprend l’image de l’éditeur, vérifie qu’elle apporte une version plus récente de ' + cp.lib + ', reconstruit la nôtre et remplace le conteneur, coupé une minute environ. S’il ne repart pas, l’ancien est remis.');
      etape('S’il répond « déjà à jour », l’éditeur n’a pas encore publié l’image corrigée' + (k.vers ? ' (' + cible + ')' : '') + ' : le relancer plus tard.');
    } else if (k.quoi === 'construire') {
      // (ADRIA, 16/12) une base qui suit les correctifs (« FROM node:22-alpine ») : reconstruire sur une base à jour suffit
      etape('Image construite sur le serveur : la reconstruire sur une base à jour, qui apporte ' + cible + '.');
      etape('Dans le dossier où elle se construit : ', cmd('sudo docker compose build --pull'), ' puis ', cmd('sudo docker compose up -d'), ' — ou ', cmd('docker build --pull'), ', puis recréer le conteneur.');
      etape('Seulement si son Dockerfile fige une version touchée (un numéro précis après FROM) : l’y changer d’abord.');
    } else if (k.quoi === 'base') {
      etape('Le système (' + cp.lib + ' ' + (cp.v || '') + ') vient de l’image : une version plus récente de l’image en apporte un encore suivi' + (k.gamme ? ' (' + k.gamme + ' ou plus)' : '') + '.');
      etape('Dans le dossier du projet : ', cmd('sudo docker compose pull'), (/\d/.test(k.tag || '') ? ' — ou, si l’étiquette « ' + k.tag + ' » fige une vieille version, la changer dans docker-compose.yml' : ''), ' — puis ', cmd('sudo docker compose up -d'), '.');
    } else if (k.quoi === 'etiquette') {
      if (BASES_DONNEES.includes(cp.k)) etape('Une base de données : la sauvegarder d’abord, et lire les notes de passage de version de l’éditeur (un changement de gamme peut demander une migration des données).');
      etape('L’étiquette « ' + (k.tag || '?') + ' » de l’image fige une version touchée : la remplacer par ' + cible + ' dans docker-compose.yml.');
      etape('Dans le dossier du projet : ', cmd('sudo docker compose up -d'), '.');
    } else {
      etape('Tirer l’image à jour (' + cible + ') : dans le dossier du projet, ', cmd('sudo docker compose pull'), '.');
      etape('Puis ', cmd('sudo docker compose up -d'), '.');
    }
    etape('Le risque s’efface quelques minutes après : un conteneur recréé est relu dans les deux minutes, puis la veille repasse.');
    bloc.append(ol);
    return bloc;
  }
  /* (lot 175, 30/11) LES BIBLIOTHÈQUES de chaque conteneur — « lesquelles, et pour le reste aussi ». L'état n'en porte que le
     compte (etat.conteneurs.bibliotheques) ; le détail (/api/bibliotheques, quelques centaines de Ko) n'est demandé que
     lorsque l'onglet est ouvert et que son empreinte change. Une information : aucune alerte. */
  let bibDetail = null, bibSig = '', bibEnCours = false, bibEtat = null;
  const BIB_G_LIB = { critique: 'critique', elevee: 'élevée', moyenne: 'moyenne', faible: 'faible', inconnue: 'non notée' };
  const BIB_G_NIV = { critique: 'critique', elevee: 'alerte', moyenne: 'info', faible: 'info', inconnue: 'info' };
  const BIB_SRC = { installe: 'installée (node_modules)', verrou: 'fichier de verrouillage npm', composer: 'paquet PHP (composer)', licence: 'licence d’un fichier groupé', code: 'lue dans le code', empreinte: 'reconnue à son empreinte' };
  const BIB_SRC_COURT = { installe: 'installée', verrou: 'verrou', composer: 'composer', licence: 'licence', code: 'code', empreinte: 'empreinte' };
  function chargerBib(sig) {
    if (bibEnCours || !sig || sig === bibSig) return;
    bibEnCours = true;
    fetch('/api/bibliotheques', { cache: 'no-store', credentials: 'same-origin' })
      .then(r => (r.ok ? r.json() : null))
      .then(d => {
        bibEnCours = false;
        if (!d || !Array.isArray(d.conteneurs)) return;
        bibDetail = {}; for (const c of d.conteneurs) if (c && c.nom) bibDetail[c.nom] = c;
        bibSig = sig;
        if (bibEtat && !vue.hidden) rendreConteneurs(bibEtat);
      })
      .catch(() => { bibEnCours = false; });
  }
  const pluriel = (n, s, p) => nb(n) + ' ' + (n > 1 ? p : s);
  function texteCompteBib(r) {
    if (!r) return '';
    if (!r.nf) return 'aucune faille connue';
    const parts = [];
    for (const [k, s, p] of [['critique', 'critique', 'critiques'], ['elevee', 'élevée', 'élevées'], ['moyenne', 'moyenne', 'moyennes'], ['faible', 'faible', 'faibles'], ['inconnue', 'non notée', 'non notées']]) if (r.compte && r.compte[k]) parts.push(nb(r.compte[k]) + ' ' + (r.compte[k] > 1 ? p : s));
    return nb(r.nf) + ' avec une faille connue : ' + parts.join(', ') + (r.kev ? ' — dont ' + pluriel(r.kev, 'exploitée', 'exploitées') + ' par des attaquants' : '');
  }
  function blocBibliotheques(nomC, r, det, ouverts) {
    const d = el('details', 'sec-ct-bib'); d.dataset.cle = 'bib:' + nomC;
    d.dataset.niveau = r.kev ? 'critique' : (r.g ? BIB_G_NIV[r.g] || 'info' : 'ok');
    if (ouverts.has(d.dataset.cle)) d.open = true;
    const sm = el('summary');
    const nJs = det ? det.nNpm : null, nPhp = det ? det.nPhp : null;
    // (30/11, « on a du mal à voir qu'on puisse dérouler ») le texte à gauche, un vrai bouton à droite qui ne passe plus à la ligne
    const txt = el('span', 'sec-ct-bib-txt');
    txt.append(el('strong', null, 'Bibliothèques'),
      el('span', 'sec-ct-bib-n', nb(r.n) + (det && nJs && nPhp ? ' (' + nb(nJs) + ' JavaScript, ' + nb(nPhp) + ' PHP)' : (det && nPhp && !nJs ? ' PHP' : ''))),
      el('span', 'sec-ct-bib-f', texteCompteBib(r) + (r.partiel ? ' · lecture partielle' : '')));
    const plus = el('span', 'sec-ct-bib-plus');
    plus.append(el('span', 'sec-ct-bib-voir', 'Voir le détail'), el('span', 'sec-ct-bib-replier', 'Replier'), el('span', 'sec-ct-bib-chev', '▾'));
    sm.append(txt, plus);
    d.append(sm);
    if (!det) { d.append(el('p', 'sec-ct-rien', 'Lecture du détail…')); return d; }
    if ((det.failles || []).length) {
      const ul = el('ul', 'sec-bib-failles');
      for (const f of det.failles) {
        const li = el('li'); li.dataset.niveau = f.kev ? 'critique' : (BIB_G_NIV[f.g] || 'info');
        const t = el('div', 'sec-bib-t');
        const vs = (f.vs && f.vs.length > 1) ? f.vs : [f.v];
        t.append(el('strong', null, f.n), el('span', 'sec-ct-v', vs.length > 3 ? vs.slice(0, 3).join(', ') + ' … (' + vs.length + ' versions)' : vs.join(', ')));
        const g = el('span', 'sec-bib-g', BIB_G_LIB[f.g] || f.g); g.dataset.g = f.g; t.append(g);
        if (f.kev) t.append(el('span', 'sec-bib-kev', 'exploitée'));
        t.append(el('span', 'sec-bib-corr', f.corr ? 'corrigée en ' + f.corr + (f.sansCorr ? ' (une faille sans correctif)' : '') : 'pas de version corrigée connue'));
        li.append(t);
        const fs = f.f || [];
        if (fs[0] && fs[0].r) li.append(el('p', 'sec-bib-r', fs[0].r + (fs.length > 1 ? ' — et ' + pluriel(fs.length - 1, 'autre faille', 'autres failles') : '')));
        const ou = el('p', 'sec-bib-ou', (BIB_SRC[f.src] || f.src) + ' · ' + (f.ch || '') + (f.nb > 1 ? ' (et ' + (f.nb - 1) + ' autre' + (f.nb > 2 ? 's' : '') + ')' : ''));
        li.append(ou);
        const av = el('p', 'sec-bib-avis');
        for (const x of fs.slice(0, 6)) {
          if (!/^[A-Za-z0-9][\w.:-]{2,60}$/.test(String(x.id || ''))) continue;
          const a = el('a', null, x.id); a.href = 'https://osv.dev/vulnerability/' + encodeURIComponent(x.id); a.target = '_blank'; a.rel = 'noopener noreferrer';
          a.title = (BIB_G_LIB[x.g] || '') + (x.cve && x.cve.length ? ' · ' + x.cve.join(', ') : '') + (x.r ? ' — ' + x.r : '') + (x.corr ? ' (corrigée en ' + x.corr + ')' : '');
          av.append(a);
        }
        if (fs.length > 6) av.append(el('span', null, '+ ' + (fs.length - 6)));
        li.append(av);
        ul.append(li);
      }
      d.append(ul);
      d.append(el('p', 'sec-bib-conseil', 'Elles viennent avec l’application : la version publiée de l’image (Castor, ou « docker compose pull » puis « up -d ») apporte leurs correctifs quand l’éditeur les a intégrés. Une bibliothèque ajoutée à la main (un dossier lib/) se remplace par sa version corrigée. Toutes ne sont pas exploitables dans l’application : c’est une information, pas une alerte.'));
    } else if (det.osvEnAttente) {
      d.append(el('p', 'sec-ct-rien', 'Failles en cours de lecture (OSV.dev) pour ' + pluriel(det.osvEnAttente, 'bibliothèque', 'bibliothèques') + '.'));
    }
    if (det.enAttente) d.append(el('p', 'sec-bib-ou', pluriel(det.enAttente, 'fichier JavaScript', 'fichiers JavaScript') + ' en cours d’identification (jsDelivr, d’après leur empreinte).'));
    // toutes, dans un cadre qui défile
    const tout = el('details', 'sec-bib-tout'); tout.dataset.cle = 'bibtout:' + nomC; if (ouverts.has(tout.dataset.cle)) tout.open = true;
    tout.append(el('summary', null, 'Toutes les bibliothèques (' + nb((det.libs || []).length) + ')'));
    const cadre = el('div', 'sec-bib-liste');
    const tb = el('table'); const tbody = el('tbody');
    for (const l of (det.libs || [])) {
      const tr = el('tr');
      tr.append(el('td', 'sec-bib-nom', l[1]), el('td', 'sec-bib-v', l[2]), el('td', 'sec-bib-eco', l[0] === 'Packagist' ? 'PHP' : 'JS'));
      const ts = el('td', 'sec-bib-src', BIB_SRC_COURT[l[3]] || l[3]); ts.title = BIB_SRC[l[3]] || ''; tr.append(ts);
      // le chemin : sa fin d'abord (c'est elle qui dit l'application), le chemin entier au survol
      const ch = String(l[4] || ''); const td = el('td', 'sec-bib-ch', ch.length > 48 ? '…' + ch.slice(-47) : ch); td.title = ch; tr.append(td); tr.title = l[1] + ' ' + l[2] + ' — ' + ch;
      tbody.append(tr);
    }
    tb.append(tbody); cadre.append(tb); tout.append(cadre);
    d.append(tout);
    return d;
  }
  function rendreConteneurs(etat) {
    const box = $s('#secConteneurs'); if (!box) return;
    bibEtat = etat;
    const ouvertsBib = new Set([...box.querySelectorAll('details[data-cle][open]')].map(x => x.dataset.cle));
    const defile = new Map([...box.querySelectorAll('.sec-bib-liste')].map(x => [x.closest('details[data-cle]') && x.closest('details[data-cle]').dataset.cle, x.scrollTop]));
    box.textContent = '';
    const dk = etat.conteneurs, v = dk && dk.versions, sous = $s('#secContSous'), barre = $s('#secContFiltres');
    const liste = (v && v.conteneurs) || [];
    $s('#secContCompte').textContent = v && v.nRisque ? String(v.nRisque) : '';
    if (!liste.length) {
      barre.textContent = ''; sous.textContent = '';
      box.append(el('p', 'sd-attente', 'Aucune liste de conteneurs reçue du serveur.'));
      return;
    }
    const lu = v.lu && typeof horodateCourt === 'function' ? horodateCourt(v.lu) : '';   // eslint-disable-line no-undef
    // (lot 175) les bibliothèques : leur compte, d'où viennent les failles, ce qui reste à lire
    const bib = dk.bibliotheques;
    let txtBib = '';
    if (bib && bib.installe) {
      const nC = Object.keys(bib.parConteneur || {}).length;
      txtBib = ' Bibliothèques : ' + pluriel(bib.n, 'lue', 'lues') + ' dans ' + pluriel(nC, 'conteneur', 'conteneurs') + (bib.lu && typeof horodateCourt === 'function' ? horodateCourt(bib.lu) : '') +   // eslint-disable-line no-undef
        (bib.nf ? ', ' + pluriel(bib.nf, 'avec une faille connue', 'avec une faille connue') : '') + ' (failles : OSV.dev' + (bib.osvLu && typeof horodateCourt === 'function' ? ', lu' + horodateCourt(bib.osvLu) : '') + ')' +   // eslint-disable-line no-undef
        (bib.enAttente ? ' ; ' + pluriel(bib.enAttente, 'fichier', 'fichiers') + ' en cours d’identification' : '') + (bib.osvErreur ? ' ; ' + bib.osvErreur : '') + '.';
      chargerBib(bib.sig);
    } else if (bib) txtBib = ' Bibliothèques : pas encore lues (le lecteur du serveur doit être réinstallé : outils/conteneurs, lot 175).';
    sous.textContent = (v.exactes ? 'Versions lues dans chaque conteneur' + lu + '.' :
      (v.perime ? 'Versions exactes trop anciennes (la tâche du serveur s’est arrêtée) : d’après les images seulement.' : 'Versions exactes pas encore lues dans les conteneurs : d’après les images seulement (installer phare-versions-conteneurs sur SRV-Docker).')) +
      (v.finsLu ? ' Fins de support : endoflife.date' + (typeof horodateCourt === 'function' ? ', lu' + horodateCourt(v.finsLu) : '') + '.' : '') + txtBib;   // eslint-disable-line no-undef
    // les filtres : un bouton par famille, avec son compte
    const compte = { tous: liste.length, risque: 0, maj: 0, inconnu: 0 };
    for (const c of liste) { if (c.niveau === 'alerte' || c.niveau === 'critique') compte.risque++; else if (c.niveau === 'info') compte.maj++; else if (c.niveau === 'inconnu') compte.inconnu++; }
    if (!compte[ctFiltre]) ctFiltre = 'tous';
    barre.textContent = '';
    for (const [k, lib] of CT_FILTRES) {
      const b = el('button', 'pastille-filtre sec-ct-f', lib + ' ' + nb(compte[k])); b.type = 'button'; b.setAttribute('aria-pressed', String(k === ctFiltre));
      b.disabled = !compte[k]; b.onclick = () => { ctFiltre = k; rendreConteneurs(etat); };
      barre.append(b);
    }
    const garde = liste.filter(c => ctFiltre === 'tous' || (ctFiltre === 'risque' && (c.niveau === 'alerte' || c.niveau === 'critique')) || (ctFiltre === 'maj' && c.niveau === 'info') || (ctFiltre === 'inconnu' && c.niveau === 'inconnu'))
      .sort((a, b) => (CT_RANG[a.niveau] - CT_RANG[b.niveau]) || String(a.nom).localeCompare(String(b.nom), 'fr'));
    const ul = el('ul', 'sec-ct-liste');
    for (const c of garde) {
      const li = el('li', 'sec-ct'); li.dataset.niveau = CT_NIV[c.niveau] || 'ok';
      const tete = el('div', 'sec-ct-tete');
      const nom = el('button', 'sec-ct-nom', c.nom); nom.type = 'button'; nom.title = 'Ouvrir la fiche de ' + (dk.ip || 'SRV-Docker');
      if (dk.ip && typeof ouvrirMachineIp === 'function') nom.onclick = () => ouvrirMachineIp(dk.ip); else nom.disabled = true;   // eslint-disable-line no-undef
      const et = el('span', 'sec-ct-etat', c.etat === 'running' ? (CT_LIB[c.niveau] || '') : 'arrêté'); et.dataset.niveau = c.etat === 'running' ? (CT_NIV[c.niveau] || 'ok') : 'inconnu';
      tete.append(nom, el('span', 'sec-ct-image', c.image || ''), et);
      li.append(tete);
      const comps = c.composants || [];
      if (!comps.length) li.append(el('p', 'sec-ct-rien', 'Aucun logiciel reconnu dans cette image.'));
      const t = el('div', 'sec-ct-comps');
      for (const cp of comps) {
        const [txt, niv] = verdictComposant(cp);
        const l = el('div', 'sec-ct-l'); l.dataset.niveau = niv;
        const v2 = el('span', 'sec-ct-v', cp.v ? cp.v + (cp.approche ? ' (gamme)' : '') : '—');
        l.append(el('strong', null, cp.lib), v2, el('span', 'sec-ct-txt', txt));
        if ((cp.suivies || []).length && cp.statut === 'fin') l.append(el('span', 'sec-ct-conseil', 'encore suivies : ' + cp.suivies.map(s => s.c + (s.fin ? ' (jusqu’au ' + jourFr(s.fin) + ')' : '')).join(', ')));
        // les avis : un lien vers le CERT-FR
        for (const a of (cp.avis || [])) {
          if (!/^https:\/\/www\.cert\.ssi\.gouv\.fr\//.test(String(a.lien || ''))) continue;
          const la = el('a', 'sec-ct-avis', a.ref); la.href = a.lien; la.target = '_blank'; la.rel = 'noopener noreferrer'; la.title = a.titre || ''; l.append(la);
        }
        // (lot 148) et comment corriger, seulement là où le conteneur tourne (un conteneur arrêté n'est pas un risque)
        if (c.etat === 'running') { const cc = conseilCorrection(cp); if (cc) l.append(cc); }
        t.append(l);
      }
      li.append(t);
      // (lot 175) ses bibliothèques, s'il en a (un conteneur arrêté n'est pas lu)
      const rb = bib && bib.parConteneur && bib.parConteneur[c.nom];
      if (rb && c.etat === 'running' && (rb.n || rb.erreur)) {
        if (rb.n) li.append(blocBibliotheques(c.nom, rb, bibDetail && bibDetail[c.nom], ouvertsBib));
        else li.append(el('p', 'sec-ct-rien', 'Bibliothèques : ' + rb.erreur + '.'));
      }
      ul.append(li);
    }
    box.append(ul);
    // les listes qui défilaient reprennent où elles étaient
    for (const x of box.querySelectorAll('.sec-bib-liste')) { const k = x.closest('details[data-cle]'); const st = k && defile.get(k.dataset.cle); if (st) x.scrollTop = st; }
    if (v.docker && v.docker.v) box.append(el('p', 'conf-source', 'Moteur Docker ' + v.docker.v + ' : ' + (v.docker.statut === 'fin' ? 'plus suivi' : (v.docker.statut === 'retard' ? 'une version plus récente existe (' + v.docker.dernier + ')' : (v.docker.statut === 'ok' ? 'suivi' : 'non jugé'))) + '.'));
    box.append(el('p', 'conf-source', 'Un conteneur arrêté n’est pas un risque. « Suivi par Alpine / Debian » : le numéro n’est plus suivi en amont, mais la distribution du conteneur continue ses correctifs.'));
  }

  /* ---- les versions de l'infrastructure ---- */
  function rendreInfra(s) {
    const box = $s('#secInfra'); box.textContent = '';
    const li = s.infra || [];
    if (!li.length) { box.append(el('p', 'sd-attente', 'Lues une fois par jour, sans compte : consoles iLO, ESXi et vCenter, FortiGate (en SNMP).')); return; }
    const ul = el('ul', 'cv-liste conf-liste');
    const tri = { critique: 0, alerte: 1, '': 2 };
    for (const x of li.slice().sort((a, b) => (tri[a.gravite || ''] ?? 2) - (tri[b.gravite || ''] ?? 2))) {
      const nom = nomCourt(x.nom, x.ip);
      const produit = produitCourt(x.produit);
      const niveau = x.gravite === 'critique' ? 'critique' : (x.gravite ? 'alerte' : (x.version ? 'ok' : 'alerte'));
      const texte = nom + ' — ' + (x.version ? produit + ' ' + x.version : produit);
      const quoi = x.detail && x.detail !== x.produit ? x.detail + ' · ' : '';
      const detail = x.version ? quoi + (x.raison ? x.raison + (x.cves ? ' (' + x.cves + ')' : '') : 'aucune faille connue de Phare pour cette version') : (x.erreur || 'version non lue');
      ligne(ul, niveau, x.gravite === 'critique' ? '⚠' : (x.gravite ? '!' : (x.version ? '✓' : '?')), texte, detail,
        x.ip && typeof ouvrirMachineIp === 'function' ? () => ouvrirMachineIp(x.ip) : null, x.ip ? 'Ouvrir la fiche de ' + x.ip : '');   // eslint-disable-line no-undef
    }
    box.append(ul);
    if (li.some(x => /Forti/i.test(x.produit) && !x.version)) {
      box.append(el('p', 'conf-source', 'FortiGate : pour en lire la version, ouvrir le SNMP en lecture à SRV-Docker (10.10.254.56) sur l’interface d’administration.'));
    }
  }

  /* ---- hygiène et exposition ---- */
  function rendreExposition(s, etat) {
    const box = $s('#secExposition');
    // (lot 167) les blocs « comment faire » ouverts le restent quand la page se redessine
    const ouverts = new Set([...box.querySelectorAll('details[data-cle][open]')].map(dd => dd.dataset.cle));
    box.textContent = '';
    const x = s.exposition || {}, c = etat.conformite || {};
    const ul = el('ul', 'cv-liste conf-liste');
    const bl = c.bitlocker || {}, sansBl = (bl.non || 0) + (bl.partiel || 0);
    if (sansBl) ligne(ul, 'critique', nb(sansBl), 'postes sans BitLocker', 'un portable perdu, ses données lisibles', () => aller('conf-bitlocker'));
    const nHs = (c.horsSupport || []).reduce((t, h) => t + h.n, 0);
    if (nHs) ligne(ul, 'critique', nb(nHs), 'systèmes sans correctifs de sécurité', (c.horsSupport || []).slice(0, 3).map(h => h.n + ' × ' + h.libelle).join(' · '), () => aller('conf-support'));
    ligne(ul, x.smb1 ? 'critique' : 'ok', nb(x.smb1 || 0), 'SMBv1 encore accepté', x.smb1 ? 'la porte de WannaCry : à désactiver' : (x.smb1Testes ? 'aucune machine sur ' + nb(x.smb1Testes) + ' testées' : 'test une fois par jour'), x.smb1 ? () => aller('sec-smb1') : null);
    const clair = (x.telnet || 0) + (x.vnc || 0);
    if (clair) ligne(ul, 'alerte', nb(clair), 'administrations en clair', 'Telnet : ' + nb(x.telnet || 0) + ' · VNC : ' + nb(x.vnc || 0) + ' — mots de passe lisibles sur le réseau', () => aller('conf-clair'));
    if (x.ftp) ligne(ul, 'alerte', nb(x.ftp), 'serveurs FTP en clair', 'surtout des imprimantes (numérisation vers FTP)', () => aller('sec-ftp'));
    // (lot 164) agents NSClient++ 0.5, communautés SNMP par défaut, SNMP v1/v2c en clair
    if (x.agentsAnciens) ligne(ul, 'alerte', nb(x.agentsAnciens), 'agents NSClient++ à risque', 'la branche 0.5 (CVE-2025-34079 : code en SYSTEM, CVE-2025-34078), ou une version de sécurité parue depuis : la marche à suivre est dans chaque alerte' + (x.agentDerniere ? ' · dernière publiée : ' + x.agentDerniere : ''), () => aller('sec-agent05'));
    // (lot 188, « tout rassembler dans le même bloc ») le SNMP par défaut n'a plus ses deux lignes ici (« 23 », « 97 ») : tout
    // est dans le bloc « SNMP par défaut » plus bas ; une ligne seulement quand le test n'a rien trouvé
    if (typeof x.snmpDefaut === 'number' && !x.snmpDefaut && !x.snmpDefautImprimantes) ligne(ul, 'ok', '0', 'communauté SNMP par défaut', x.snmpDefautTestes ? 'aucune sur ' + nb(x.snmpDefautTestes) + ' équipements testés' : 'test une fois par jour (« public », « private », en lecture seule)', null);
    if (x.snmpClair) ligne(ul, 'info', nb(x.snmpClair), 'équipements lus en SNMP v1/v2c', 'la communauté passe en clair sur le réseau : à réserver au réseau d’administration' + (x.snmpV3Testes ? ' — ' + nb(x.snmpV3Prets || 0) + ' déjà prêts pour SNMPv3 (détail plus bas)' : ' (SNMPv3 chiffre ; l’inventaire de qui le parle déjà passe une fois par jour)'), null);
    const certs = (etat.certificats || []).filter(ce => ce.etat === 'alerte' || ce.etat === 'critique');
    if (certs.length) ligne(ul, 'alerte', nb(certs.length), 'certificats expirés ou bientôt', certs.slice(0, 4).map(ce => String(ce.libelle || '').split(' · ')[0]).join(', '), null);
    const hs = etat.ecarts && etat.ecarts.nbServicesHorsSchema;
    if (hs) ligne(ul, 'alerte', nb(hs), 'services sensibles hors du schéma', (etat.ecarts.servicesHorsSchema || []).slice(0, 3).map(h => String(h.nom || h.ip).split('.')[0] + ' : ' + (h.services || []).join(', ')).join(' · '), null);
    box.append(ul);
    // (lot 166, « une info : une nouvelle version est dispo, la vôtre n'est pas à risque, voici comment la mettre à jour ») —
    // jamais une alerte : les agents à risque (branche 0.5, version de sécurité parue) ont la leur
    const mj = x.agentsMaj;
    if (mj && mj.n) {
      const d = el('details', 'sec-maj'); d.dataset.cle = 'maj'; d.open = ouverts.has('maj');
      const sm = el('summary');
      const qd =mj.le ? new Date(mj.le).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric' }) : '';
      // (30/11) « 7 agents » : lesquels, au survol (la bulle) et, ouvert, dans la liste cliquable sous la marche à suivre
      const agents = [].concat(mj.machines || []).filter(a => a && a.ip);
      const plusieursV = (mj.versions || []).length > 1;
      const detailAgent = (a) => [a.site, a.ip, plusieursV ? a.v : ''].filter(Boolean).join(' · ');
      const nAg = el('span', agents.length ? 'sec-bulle-qui' : null, plur(mj.n, 'agent', 'agents'));
      if (agents.length) nAg._bulleQui = { titre: plur(agents.length, 'agent', 'agents') + ' à mettre à jour', lignes: agents.map(a => ({ nom: nomCourt(a.nom, a.ip), detail: detailAgent(a) })), pied: 'clic : la liste et la marche à suivre' };
      const qui = el('span', 'sec-maj-qui', ' — ');
      qui.append(nAg, document.createTextNode(' en ' + (mj.versions || []).map(v => v.v + (plusieursV ? ' × ' + v.n : '')).join(', ') + ' : pas de faille connue dans leur version, la mise à jour peut attendre. Comment faire ▾'));
      sm.append(el('span', 'sec-maj-i', 'ℹ'), el('b', null, 'NSClient++ ' + mj.derniere + ' est disponible' + (qd ? ' (sortie le ' + qd + ')' : '')), qui);
      d.append(sm);
      // (ses notes parlent de correctifs de sécurité, sans CVE : on le dit, sans en faire une alerte)
      if (mj.notesSecu) d.append(el('p', 'sec-maj-note', 'Ses notes de version citent des correctifs de sécurité, sans CVE (souvent la console web ou des modules que le kit n’installe pas) : à lire avant de décider — github.com/mickem/nscp/releases/tag/' + mj.derniere + '.'));
      const ol = el('ol', 'sec-maj-etapes');
      for (const t of [
        'Le kit : Installer-NSClient.ps1, avec $version = \'' + mj.derniere + '\' en tête du script, et NSCP-' + mj.derniere + '-x64.msi (github.com/mickem/nscp/releases), dans le même dossier.',
        // (lot 170) l'emplacement du kit vient du profil réseau (noms.kitAgent ; FMT : le dossier nscp du partage NETLOGON)
        'Les poser ' + ((etat.reseau && etat.reseau.noms && etat.reseau.noms.kitAgent) ? 'dans ' + etat.reseau.noms.kitAgent : 'dans le partage d’où la GPO lance le script') + ' : le script de démarrage de la GPO met chaque agent à jour au prochain redémarrage de son serveur.',
        'Sans attendre un redémarrage : lancer Installer-NSClient.ps1 en administrateur sur le serveur (powershell.exe -ExecutionPolicy Bypass -File …, le script n’étant pas signé). Il garde le mot de passe de l’agent, n’autorise que Phare, ne pose ni console web ni NRPE ; journal : C:\\Windows\\Temp\\nscp-phare.log.',
        'Phare relit chaque agent dans les minutes qui suivent : cette information disparaît quand tous sont à jour.']) ol.append(el('li', null, t));
      d.append(ol);
      if (agents.length) {
        const liste = el('div', 'sec-snmp-liste');
        liste.append(el('p', 'sec-snmp-fam', 'Les agents à mettre à jour (' + nb(agents.length) + ')'));
        const u = el('ul');
        for (const a of agents) {
          const li = el('li');
          const b = el('button', 'lien-txt'); b.type = 'button'; b.textContent = nomCourt(a.nom, a.ip);
          b.title = 'Ouvrir la fiche de ' + a.ip;
          if (typeof ouvrirMachineIp === 'function') b.onclick = () => ouvrirMachineIp(a.ip);   // eslint-disable-line no-undef
          else b.disabled = true;
          li.append(b, el('span', 'sec-snmp-ou', [a.site, a.ip].filter(Boolean).join(' · ')), el('span', 'sec-snmp-c', a.v));
          u.append(li);
        }
        liste.append(u);
        d.append(liste);
      }
      box.append(d);
    }
    // (lot 167, 27/11 : 23 alertes d'un coup au premier sondage, sa décision « aucune alerte, tout dans Sécurité ») les
    // appareils qui acceptent « public » ou « private », par famille, et comment corriger — une information, pas une alerte
    const sd = [].concat(x.snmpDefautListe || []).filter(a => a && a.ip);
    // (lot 188) … et les imprimantes en « public » seul (lecture seule, réglage d'usine), dans le même bloc, après
    const sdI = [].concat(x.snmpDefautImprListe || []).filter(a => a && a.ip);
    const nI = Math.max(sdI.length, x.snmpDefautImprimantes || 0);
    if (sd.length || nI) {
      const d = el('details', 'sec-maj sec-snmp'); d.dataset.cle = 'snmp'; d.open = ouverts.has('snmp');
      const sm = el('summary');
      const reseau = sd.filter(a => a.type === 'Equipement reseau'), impr = sd.filter(a => a.type === 'Imprimante'), autres = sd.filter(a => a.type !== 'Equipement reseau' && a.type !== 'Imprimante');
      const lesq = (l) => { const p = l.some(a => a.public), v = l.some(a => a.private); return p && v ? '« public » et « private »' : (v ? '« private »' : '« public »'); };
      const morceaux = [];
      if (reseau.length) morceaux.push(plur(reseau.length, 'équipement réseau', 'équipements réseau') + ' en ' + lesq(reseau));
      if (impr.length) morceaux.push(plur(impr.length, 'copieur', 'copieurs') + ' en ' + lesq(impr));
      if (autres.length) morceaux.push(plur(autres.length, 'autre appareil', 'autres appareils') + ' en ' + lesq(autres));
      const total = sd.length + nI;
      const tete = sd.length ? nb(sd.length) + ' à corriger d’abord (' + morceaux.join(', ') + ')' + (nI ? ', et ' + plur(nI, 'imprimante', 'imprimantes') + ' en « public » seul' : '') : plur(nI, 'imprimante', 'imprimantes') + ' en « public » seul (lecture seule)';
      sm.append(el('span', 'sec-maj-i', 'ℹ'), el('b', null, 'SNMP par défaut sur ' + plur(total, 'appareil', 'appareils')),
        el('span', 'sec-maj-qui', ' — ' + tete + ' : à corriger quand on peut, sans alerte chacun. La liste et comment faire ▾'));
      d.append(sm);
      d.append(el('p', 'sec-maj-note', 'D’abord : la communauté de Phare (Réglages › Accès aux équipements) doit être déclarée sur l’appareil, en lecture seule. Sinon, une fois « public » retiré, Phare ne le lit plus (ports, toners, état).'));
      const ol = el('ol', 'sec-maj-etapes');
      const etapes = [];
      if (reseau.length) etapes.push('Switches HP / Aruba, en SSH : show snmp-server pour voir les communautés ; si celle de Phare manque : snmp-server community "<communauté de Phare>" operator restricted ; puis no snmp-server community public (et private s’il y est), et write memory. Sur ces switches, « public » d’usine donne en principe aussi l’écriture.');
      if (impr.length) etapes.push('Copieurs Konica Minolta : leur page web, en administrateur › Réseau › réglage SNMP (le nom varie selon le modèle) : mettre la communauté de Phare en lecture à la place de « public », et changer ou désactiver « private », la communauté d’écriture, qui permet de reconfigurer l’appareil.');
      if (autres.length) etapes.push('Les autres : le même principe dans leur configuration SNMP — garder la communauté de Phare en lecture, retirer « public » et « private ».');
      if (nI) etapes.push('Imprimantes en « public » seul : moins urgent — « public » n’y donne que la lecture (le réglage d’usine). Leur page web, en administrateur › SNMP : la communauté de Phare en lecture à la place de « public ».');
      etapes.push('Phare refait ce test une fois par jour, en lecture seule : un appareil corrigé quitte cette liste le lendemain.');
      for (const t of etapes) ol.append(el('li', null, t));
      d.append(ol);
      // la liste, par famille ; un clic ouvre la fiche (une liste longue défile dans son cadre)
      const liste = el('div', 'sec-snmp-liste');
      for (const [titre, l] of [['Équipements réseau — à corriger d’abord', reseau], ['Copieurs et imprimantes en « private » — à corriger d’abord', impr], ['Autres — à corriger d’abord', autres], ['Imprimantes en « public » seul — lecture seule', sdI]]) {
        if (!l.length) continue;
        liste.append(el('p', 'sec-snmp-fam', titre + ' (' + nb(l === sdI ? nI : l.length) + ')'));
        const u = el('ul');
        for (const a of l) {
          const li = el('li');
          const b = el('button', 'lien-txt'); b.type = 'button'; b.textContent = nomCourt(a.nom, a.ip);
          b.title = 'Ouvrir la fiche de ' + a.ip;
          if (typeof ouvrirMachineIp === 'function') b.onclick = () => ouvrirMachineIp(a.ip);   // eslint-disable-line no-undef
          else b.disabled = true;
          li.append(b, el('span', 'sec-snmp-ou', [a.site, a.ip].filter(Boolean).join(' · ')), el('span', 'sec-snmp-c', a.public && a.private ? 'public + private' : (a.private ? 'private' : 'public')));
          if (a.private) li.dataset.ecriture = '1';
          u.append(li);
        }
        if (l === sdI && nI > sdI.length) u.append(el('li', 'sec-snmp-plus', '… et ' + plur(nI - sdI.length, 'autre')));
        liste.append(u);
      }
      d.append(liste);
      box.append(d);
    }
    // (lot 199, « on pourrait voir aussi le SNMPv3, pour plus de sécurité ? » — l'inventaire d'abord) qui parle déjà SNMPv3,
    // par modèle : la découverte v3 (sans secret) une fois par jour. Une information : la marche vers le v3, pas une alerte
    const pm = [].concat(x.snmpV3ParModele || []).filter(m => m && m.modele);
    if (x.snmpV3Testes && pm.length) {
      const d = el('details', 'sec-maj sec-snmp sec-v3'); d.dataset.cle = 'snmpv3'; d.open = ouverts.has('snmpv3');
      const sm = el('summary');
      sm.append(el('span', 'sec-maj-i', 'ℹ'), el('b', null, 'SNMPv3 : ' + nb(x.snmpV3Prets || 0) + ' équipement' + ((x.snmpV3Prets || 0) > 1 ? 's' : '') + ' sur ' + nb(x.snmpV3Testes) + ' déjà prêt' + ((x.snmpV3Prets || 0) > 1 ? 's' : '')),
        el('span', 'sec-maj-qui', ' — en v1/v2c, la communauté passe en clair sur le réseau ; le v3 authentifie (SHA) et chiffre (AES). Par modèle ▾'));
      d.append(sm);
      d.append(el('p', 'sec-maj-note', '« Prêt » : le moteur SNMPv3 de l’équipement répond (une découverte sans utilisateur ni secret, une fois par jour, en lecture seule ; sans les onduleurs). Il reste à y créer un utilisateur v3 en lecture seule — et Phare ne lit pas encore en v3 : c’est l’étape suivante.'));
      const liste = el('div', 'sec-snmp-liste');
      for (const m of pm) {
        liste.append(el('p', 'sec-snmp-fam', m.modele + ' — ' + nb(m.prets) + ' sur ' + nb(m.n) + ' prêt' + (m.prets > 1 ? 's' : '')));
        const sans = [].concat(m.sans || []).filter(a => a && a.ip);
        if (!sans.length) continue;
        const u = el('ul');
        for (const a of sans) {
          const li = el('li');
          const b = el('button', 'lien-txt'); b.type = 'button'; b.textContent = nomCourt(a.nom, a.ip); b.title = 'Ouvrir la fiche de ' + a.ip;
          if (typeof ouvrirMachineIp === 'function') b.onclick = () => ouvrirMachineIp(a.ip);   // eslint-disable-line no-undef
          else b.disabled = true;
          li.append(b, el('span', 'sec-snmp-ou', [a.site, a.ip].filter(Boolean).join(' · ')), el('span', 'sec-snmp-c', 'sans v3'));
          u.append(li);
        }
        if (m.n - m.prets > sans.length) u.append(el('li', 'sec-snmp-plus', '… et ' + plur(m.n - m.prets - sans.length, 'autre')));
        liste.append(u);
      }
      d.append(liste);
      box.append(d);
    }
  }

  /* ---- les sites les plus exposés ---- */
  function rendreSites(s) {
    const box = $s('#secSites'); box.textContent = '';
    const sites = (s.exposition && s.exposition.sites) || [];
    if (!sites.length) { box.append(el('p', 'sd-attente', 'Le classement se fait d’après les logiciels, les systèmes et l’exposition de chaque site.')); return; }
    const max = Math.max(...sites.map(x => x.score), 1);
    const ul = el('ul', 'sec-sites');
    for (const x of sites) {
      const li = el('li');
      const b = el('button', 'sec-site'); b.type = 'button'; b.title = 'Voir les équipements exposés de ce site';
      const barre = el('span', 'sec-s-barre'); const plein = el('i'); plein.style.width = Math.max(4, Math.round(x.score / max * 100)) + '%'; barre.append(plein);
      b.append(el('strong', 'sec-s-nom', x.site), barre, el('span', 'sec-s-detail', (x.detail || []).map(d => d.quoi + ' × ' + d.n).join(' · ')));
      // ses machines exposées seulement, avec ce qui expose chacune
      b.onclick = () => aller('sec-site:' + x.site);
      li.append(b); ul.append(li);
    }
    box.append(ul);
    box.append(el('p', 'conf-source', 'Pondéré : faille exploitée et SMBv1 comptent plus qu’un logiciel en retard.'));
  }

  /* ---- les prises des bornes Wi-Fi, pour le BPDU Guard (03/11) ----
     Servies à part (/api/prises-bornes), relues quand le serveur les recalcule
     (toutes les 10 minutes). Une prise par port de switch où une borne est vue,
     groupées par switch ; et les bornes dont la prise n'est pas connue. */
  const VERDICT = {
    eviter: { niveau: 'critique', un: 'prise à éviter', des: 'prises à éviter' },
    verifier: { niveau: 'alerte', un: 'prise à vérifier', des: 'prises à vérifier' },
    possible: { niveau: 'ok', un: 'prise possible', des: 'prises possibles' }
  };
  const SOURCE = { controleur: 'd’après le contrôleur UniFi', lldp: 'd’après LLDP', adresses: 'd’après la table d’adresses du switch' };
  let prises = null, prisesLu = '', prisesEnCours = false, prisesFiltre = '';
  // « GigabitEthernet1/0/2 » -> « Gi1/0/2 » ; « 3 » -> « 3 »
  const portCourt = (p) => String(p || '').replace(/^TenGigabitEthernet/i, 'Te').replace(/^GigabitEthernet/i, 'Gi').replace(/^FastEthernet/i, 'Fa');
  function chargerPrises(calcule) {
    if (prisesEnCours || (prises && prisesLu === calcule)) return;
    prisesEnCours = true;
    fetch('/api/prises-bornes', { cache: 'no-store', credentials: 'same-origin' })
      .then(r => (r.ok ? r.json() : null))
      .then(d => { prisesEnCours = false; if (d && d.resume) { prises = d; prisesLu = calcule; rendrePrises(); } })
      .catch(() => { prisesEnCours = false; });
  }
  // une borne : son nom (fiche d'un clic), sa marque hors UniFi (-marque : seule sur sa ligne)
  function nomBorne(b, marque) {
    const f = document.createDocumentFragment();
    if (b.ip && !b.inconnue && typeof ouvrirMachineIp === 'function') {   // eslint-disable-line no-undef
      const a = el('button', 'sec-b-lien', b.nom); a.type = 'button'; a.title = 'Ouvrir la fiche de ' + b.ip;
      a.onclick = () => ouvrirMachineIp(b.ip);   // eslint-disable-line no-undef
      f.append(a);
    } else {
      // (une U7-Pro d'un autre contrôleur : inconnue de Phare, son adresse au survol)
      const s = el('span', b.inconnue ? 'sec-b-inconnue' : null, b.nom);
      s.title = (b.inconnue ? 'Inconnue de Phare' : '') + (b.ip ? (b.inconnue ? ' · ' : '') + b.ip : '');
      f.append(s);
    }
    if (marque && b.marque && b.marque !== 'UniFi') f.append(el('span', 'sec-b-marque', b.marque));
    return f;
  }
  function rendrePrises() {
    const box = $s('#secBpdu'); box.textContent = '';
    const d = prises;
    const exp = $s('#secBpduExport');
    if (!d || !d.switchsLus) {
      exp.hidden = true;
      box.append(el('p', 'sd-attente', 'Les prises se calculent quelques minutes après le démarrage de Phare, une fois les switchs lus.'));
      return;
    }
    const r = d.resume;
    $s('#secBpduCompte').textContent = '(' + plur(r.bornes, 'borne en ligne', 'bornes en ligne') + ')';
    exp.hidden = false;
    if (!prisesFiltre) prisesFiltre = r.eviter ? 'eviter' : 'possible';
    // les filtres : un verdict à la fois, ou les bornes sans prise connue
    const filtres = el('div', 'sec-b-filtres'); filtres.setAttribute('role', 'group'); filtres.setAttribute('aria-label', 'Afficher');
    const filtre = (cle, n, lib, niveau) => {
      const b = el('button', 'sec-b-filtre'); b.type = 'button'; b.dataset.niveau = niveau;
      b.setAttribute('aria-pressed', String(prisesFiltre === cle));
      b.append(el('strong', null, nb(n)), el('span', null, lib));
      b.onclick = () => { prisesFiltre = cle; rendrePrises(); };
      filtres.append(b);
    };
    for (const v of ['eviter', 'verifier', 'possible']) {
      if (v === 'verifier' && !r.verifier) continue;
      filtre(v, r[v === 'possible' ? 'possibles' : v], r[v === 'possible' ? 'possibles' : v] > 1 ? VERDICT[v].des : VERDICT[v].un, VERDICT[v].niveau);
    }
    filtre('sans', r.sansPrise, r.sansPrise > 1 ? 'bornes sans prise connue' : 'borne sans prise connue', '');
    box.append(filtres);
    // le maillage et ce qui est branché sur une borne : ce qui rendrait une prise dangereuse
    const relaisOuSur = (d.prises || []).filter(p => (p.raisons || []).some(t => /maillage|sur la borne elle-même/.test(t)));
    if (r.maillage) {
      box.append(el('p', 'sec-b-maillage', plur(r.maillage, 'borne reliée', 'bornes reliées') + ' sans câble (maillage) : ' +
        (d.maillage || []).map(m => m.nom + (m.relais ? ' ← ' + m.relais : '')).join(', ') + '. Pas de prise à régler pour elles ; celle de leur borne relais est à éviter.'));
    } else if (!relaisOuSur.length) {
      box.append(el('p', 'au-ok', 'Aucune borne UniFi en maillage, aucune avec un appareil branché sur elle.'));
    }

    if (prisesFiltre === 'sans') {
      box.append(el('p', 'sec-b-expl', 'Leur switch n’est pas lu par Phare (SNMP fermé à SRV-Docker, ou switch ni HP ni UniFi), ou bien elles sont derrière une prise qui porte plusieurs bornes. Avant d’activer le BPDU Guard sur leurs prises, vérifier sur place qu’aucun switch ne s’y cache.'));
      const ul = el('ul', 'sec-b-sites');
      for (const s of d.sansPrise || []) {
        const li = el('li'); const det = el('details');
        const sum = el('summary'); sum.append(el('strong', null, s.site), el('span', null, ' — ' + plur(s.n, 'borne')));
        det.append(sum);
        const par = new Map();   // « derrière SW1607, port 3 » -> bornes
        for (const b of s.bornes) { const k = b.derriere || ''; if (!par.has(k)) par.set(k, []); par.get(k).push(b); }
        for (const [k, bs] of par) {
          const p = el('p', 'sec-b-liste');
          if (k) p.append(el('span', 'sec-b-derriere', 'Derrière ' + k + ' : '));
          bs.forEach((b, i) => { if (i) p.append(', '); p.append(nomBorne(b)); });
          det.append(p);
        }
        li.append(det); ul.append(li);
      }
      if (!(d.sansPrise || []).length) box.append(el('p', 'au-ok', 'La prise de chaque borne en ligne est connue.'));
      box.append(ul);
    } else {
      const liste = (d.prises || []).filter(p => p.verdict === prisesFiltre);
      if (!liste.length) box.append(el('p', 'sd-attente', 'Aucune prise dans ce cas.'));
      // groupées par switch, dans l'ordre du serveur (site, switch, port)
      const groupes = new Map();
      for (const p of liste) { if (!groupes.has(p.switchIp)) groupes.set(p.switchIp, []); groupes.get(p.switchIp).push(p); }
      const zone = el('div', 'sec-b-switchs');
      for (const [ip, ps] of groupes) {
        const g = el('section', 'sec-b-sw');
        const t = el('div', 'sec-b-sw-tete');
        const n = el('button', 'sec-b-lien sec-b-sw-nom', ps[0].switch); n.type = 'button'; n.title = 'Ouvrir la fiche de ' + ip;
        if (typeof ouvrirMachineIp === 'function') n.onclick = () => ouvrirMachineIp(ip);   // eslint-disable-line no-undef
        t.append(n, el('span', 'sec-b-sw-info', [ps[0].site, ps[0].unifi ? 'switch UniFi' : 'switch HP', ip].filter(Boolean).join(' · ')));
        g.append(t);
        const ul = el('ul', 'sec-b-ports');
        for (const p of ps) {
          const li = el('li'); li.dataset.niveau = VERDICT[p.verdict].niveau;
          const port = el('span', 'sec-b-port', 'Port ' + portCourt(p.port));
          if (p.alias) port.append(' ', el('small', null, '(' + p.alias + ')'));
          const bo = el('span', 'sec-b-bornes');
          const bs = p.bornes || [];
          bs.slice(0, bs.length > 4 ? 3 : 4).forEach((b, i) => { if (i) bo.append(', '); bo.append(nomBorne(b, bs.length === 1)); });
          if (bs.length > 4) { const plus = el('span', 'sec-b-plus', ' et ' + (bs.length - 3) + ' autres'); plus.title = bs.slice(3).map(b => b.nom).join(', '); bo.append(plus); }
          const raison = (p.raisons || []).join(' · ') || (SOURCE[p.source] ? 'Borne seule sur la prise, ' + SOURCE[p.source] : 'Borne seule sur la prise');
          li.append(port, bo, el('span', 'sec-b-raison', raison));
          ul.append(li);
        }
        g.append(ul); zone.append(g);
      }
      box.append(zone);
      const aero = liste.filter(p => p.note).length;
      if (aero) box.append(el('p', 'conf-source', plur(aero, 'borne', 'bornes') + ' hors UniFi (Aerohive surtout) : leur spanning-tree doit être coupé. Activer d’abord le BPDU Guard sur une seule de leurs prises, et vérifier que la borne reste en ligne.'));
    }
    box.append(el('p', 'conf-source', 'Calculé' + (typeof horodateCourt === 'function' ? horodateCourt(d.calcule) : '') + ' sur ' + plur(d.switchsLus, 'switch lu', 'switchs lus') + ' (HP en SNMP, UniFi par leur contrôleur). Une prise « possible » ne porte qu’une borne : le BPDU Guard y coupe au plus cette borne, et seulement si un switch se branche à sa place.'));   // eslint-disable-line no-undef
  }
  // l'export : toutes les prises et les bornes sans prise connue, de quoi planifier
  $s('#secBpduExport').addEventListener('click', () => {
    if (!prises) return;
    const esc = celluleCsv;   // (lot 277, app.js) jamais une formule pour Excel : les noms de port viennent des switchs
    const lignes = [['Site', 'Switch', 'Adresse du switch', 'Switch UniFi', 'Port', 'Nom du port', 'Bornes', 'Verdict', 'Raison']];
    const lib = { eviter: 'à éviter', verifier: 'à vérifier', possible: 'possible' };
    for (const p of prises.prises || []) {
      lignes.push([p.site, p.switch, p.switchIp, p.unifi ? 'oui' : 'non', portCourt(p.port), p.alias, (p.bornes || []).map(b => b.nom).join(', '), lib[p.verdict] || p.verdict,
        (p.raisons || []).join(' · ') || (SOURCE[p.source] || '') + (p.note ? ' · ' + p.note : '')]);
    }
    for (const s of prises.sansPrise || []) for (const b of s.bornes) lignes.push([s.site, '', '', '', '', '', b.nom, 'prise inconnue', b.derriere ? 'derrière ' + b.derriere : '']);
    const texte = lignes.map(l => l.map(esc).join(';')).join('\r\n');
    // marque d'ordre des octets : Excel lit alors les accents en UTF-8
    const blob = new Blob([String.fromCharCode(0xFEFF) + texte], { type: 'text/csv;charset=utf-8' });
    const a = document.createElement('a'); a.href = URL.createObjectURL(blob);
    a.download = 'phare-prises-bornes-' + new Date().toISOString().slice(0, 10) + '.csv';
    document.body.append(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 3000);
  });

  /* ---- toutes les prises des switchs, pour le BPDU Guard (05/11) ----
     Servies à part (/api/ports-bpdu), recalculées avec celles des bornes. Par
     switch : les prises sans risque en une liste de ports (et la commande d'un
     switch HP), celles à vérifier ou à éviter une à une, avec leur raison. */
  const VERDICT_P = {
    sur: { niveau: 'ok', un: 'prise sans risque', des: 'prises sans risque' },
    verifier: { niveau: 'alerte', un: 'prise à vérifier', des: 'prises à vérifier' },
    eviter: { niveau: 'critique', un: 'prise à éviter', des: 'prises à éviter' }
  };
  let ports = null, portsLu = '', portsEnCours = false, portsFiltre = 'sur';
  let portsSite = '';   // (13/11) un site à la fois : c'est ainsi qu'on active le BPDU Guard
  function chargerPorts(calcule) {
    if (portsEnCours || (ports && portsLu === calcule)) return;
    portsEnCours = true;
    fetch('/api/ports-bpdu', { cache: 'no-store', credentials: 'same-origin' })
      .then(r => (r.ok ? r.json() : null))
      .then(d => { portsEnCours = false; if (d && d.resume) { ports = d; portsLu = calcule; rendrePorts(); } })
      .catch(() => { portsEnCours = false; });
  }
  function rendrePorts() {
    const box = $s('#secPorts'); box.textContent = '';
    const d = ports, exp = $s('#secPortsExport');
    if (!d || !d.switchsLus) {
      exp.hidden = true;
      box.append(el('p', 'sd-attente', 'Les prises se calculent quelques minutes après le démarrage de Phare, une fois les switchs lus.'));
      return;
    }
    const r = d.resume;
    $s('#secPortsCompte').textContent = '(' + plur(d.switchsLus, 'switch lu', 'switchs lus') + ', ' + plur(r.ports, 'prise') + ')';
    exp.hidden = false;
    // (13/11) le choix du site : la liste de ses switchs seulement, et ses nombres
    const selSite = $s('#secPortsSite'), parSite = new Map();
    for (const sw of d.switchs || []) parSite.set(sw.site || '', (parSite.get(sw.site || '') || 0) + 1);
    if (portsSite && !parSite.has(portsSite)) portsSite = '';
    if (selSite) {
      const sig = [...parSite].map(([k, n]) => k + '=' + n).join('|');
      if (selSite.dataset.sig !== sig) {
        selSite.dataset.sig = sig; selSite.textContent = '';
        const o0 = el('option', null, 'Tous les sites (' + plur((d.switchs || []).length, 'switch', 'switchs') + ')'); o0.value = ''; selSite.append(o0);
        for (const k of [...parSite.keys()].sort((a, b) => a.localeCompare(b, 'fr'))) { const o = el('option', null, (k || 'Sans site') + ' (' + parSite.get(k) + ')'); o.value = k; selSite.append(o); }
      }
      selSite.value = portsSite; selSite.hidden = parSite.size < 2;
      selSite.onchange = () => { portsSite = selSite.value; rendrePorts(); };
    }
    const duSite = (d.switchs || []).filter(sw => !portsSite || (sw.site || '') === portsSite);
    const filtres = el('div', 'sec-b-filtres'); filtres.setAttribute('role', 'group'); filtres.setAttribute('aria-label', 'Afficher');
    const compte = (v) => duSite.reduce((t, sw) => t + sw.ports.filter(p => (v === 'sur' ? (p.verdict === 'possible' || p.verdict === 'libre') : p.verdict === v)).length, 0);
    const nbs = portsSite ? { sur: compte('sur'), verifier: compte('verifier'), eviter: compte('eviter') } : { sur: r.identifies + r.libres, verifier: r.verifier, eviter: r.eviter };
    for (const v of ['sur', 'verifier', 'eviter']) {
      const b = el('button', 'sec-b-filtre'); b.type = 'button'; b.dataset.niveau = VERDICT_P[v].niveau;
      b.setAttribute('aria-pressed', String(portsFiltre === v));
      b.append(el('strong', null, nb(nbs[v])), el('span', null, nbs[v] > 1 ? VERDICT_P[v].des : VERDICT_P[v].un));
      b.onclick = () => { portsFiltre = v; rendrePorts(); };
      filtres.append(b);
    }
    box.append(filtres);
    if (portsFiltre === 'sur' && r.sansMontee) {
      box.append(el('p', 'sec-b-expl', plur(r.sansMontee, 'switch HP', 'switchs HP') + ' dont Phare ne repère pas la liaison montante : elle se cache parmi leurs prises à vérifier. Ils sont signalés ci-dessous.'));
    }
    const zone = el('div', 'sec-b-switchs');
    for (const sw of duSite) {
      const liste = portsFiltre === 'sur' ? [] : sw.ports.filter(p => p.verdict === portsFiltre);
      if (portsFiltre === 'sur' ? !sw.sansRisque : !liste.length) continue;
      const g = el('section', 'sec-b-sw');
      const t = el('div', 'sec-b-sw-tete');
      const n = el('button', 'sec-b-lien sec-b-sw-nom', sw.switch); n.type = 'button'; n.title = 'Ouvrir la fiche de ' + sw.switchIp;
      if (typeof ouvrirMachineIp === 'function') n.onclick = () => ouvrirMachineIp(sw.switchIp);   // eslint-disable-line no-undef
      t.append(n, el('span', 'sec-b-sw-info', [sw.site, sw.unifi ? 'switch UniFi' : 'switch HP', sw.switchIp].filter(Boolean).join(' · ')));
      g.append(t);
      if (portsFiltre === 'sur') {
        const ids = sw.ports.filter(p => p.verdict === 'possible').length, libres = sw.ports.filter(p => p.verdict === 'libre').length;
        const c = el('div', 'sec-p-sur');
        const l1 = el('p', 'sec-p-liste');
        l1.append(el('strong', null, (sw.sansRisque.includes(',') || sw.sansRisque.includes('-') ? 'Ports ' : 'Port ') + sw.sansRisque),
          el('span', null, ' · ' + [ids ? ids + ' avec un appareil identifié' : '', libres ? plur(libres, 'libre') : ''].filter(Boolean).join(', ')));
        c.append(l1);
        if (sw.sansMontee) c.append(el('p', 'sec-p-attention', 'Liaison montante non repérée par Phare : elle est parmi les prises à vérifier, ne l’ajoutez pas.'));
        if (sw.commande) {
          const cmd = el('p', 'sec-p-cmd');
          const cp = el('button', 'lien-txt', 'Copier'); cp.type = 'button'; cp.title = 'Copier la commande (switch HP/Aruba, en mode configuration)';
          cp.onclick = () => {
            if (!navigator.clipboard) return;
            navigator.clipboard.writeText(sw.commande).then(() => { cp.textContent = 'Copiée'; setTimeout(() => { cp.textContent = 'Copier'; }, 1500); }, () => {});
          };
          cmd.append(el('code', null, sw.commande), cp);
          c.append(cmd);
        }
        g.append(c);
      } else {
        const ul = el('ul', 'sec-b-ports');
        for (const p of liste) {
          const li = el('li', 'sec-p-ligne'); li.dataset.niveau = VERDICT_P[portsFiltre].niveau;
          const port = el('span', 'sec-b-port', 'Port ' + portCourt(p.port));
          if (p.alias) port.append(' ', el('small', null, '(' + p.alias + ')'));
          li.append(port, el('span', 'sec-b-raison', p.raison || ''));
          ul.append(li);
        }
        g.append(ul);
      }
      zone.append(g);
    }
    if (!zone.childNodes.length) box.append(el('p', 'sd-attente', 'Aucune prise dans ce cas.'));
    box.append(zone);
    box.append(el('p', 'conf-source', 'Calculé' + (typeof horodateCourt === 'function' ? horodateCourt(d.calcule) : '') + ' sur ' + plur(d.switchsLus, 'switch lu', 'switchs lus') + ' (HP en SNMP, UniFi par leur contrôleur). Retirez aussi de la liste les prises libres que vous gardez pour relier un switch.'));   // eslint-disable-line no-undef
  }
  // l'export : une ligne par prise, de quoi planifier switch par switch
  $s('#secPortsExport').addEventListener('click', () => {
    if (!ports) return;
    const esc = celluleCsv;   // (lot 277, app.js) jamais une formule pour Excel : les noms de port viennent des switchs
    const lib = { possible: 'sans risque (appareil identifié)', libre: 'sans risque (libre)', eviter: 'à éviter', verifier: 'à vérifier' };
    const lignes = [['Site', 'Switch', 'Adresse du switch', 'Switch UniFi', 'Port', 'Nom du port', 'BPDU Guard', 'Pourquoi']];
    for (const sw of ports.switchs || []) for (const p of sw.ports) lignes.push([sw.site, sw.switch, sw.switchIp, sw.unifi ? 'oui' : 'non', portCourt(p.port), p.alias, lib[p.verdict] || p.verdict, p.raison]);
    const blob = new Blob([String.fromCharCode(0xFEFF) + lignes.map(l => l.map(esc).join(';')).join('\r\n')], { type: 'text/csv;charset=utf-8' });
    const a = document.createElement('a'); a.href = URL.createObjectURL(blob);
    a.download = 'phare-bpdu-toutes-prises-' + new Date().toISOString().slice(0, 10) + '.csv';
    document.body.append(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 3000);
  });

  function rendre(etat) {
    const s = etat && etat.securite;
    if (!s) return;
    majOptions(s);
    majBadge(s);
    if (vue.hidden) return;
    if (s.prisesBornes) chargerPrises(s.prisesBornes.calcule);
    else if (!prises && !$s('#secBpdu').childNodes.length) rendrePrises();
    if (s.portsBpdu) chargerPorts(s.portsBpdu.calcule);
    else if (!ports && !$s('#secPorts').childNodes.length) rendrePorts();
    const e = JSON.stringify([etat.conteneurs && etat.conteneurs.versions, etat.conteneurs && etat.conteneurs.bibliotheques, s.calcule, s.logicielsLus, s.veille && s.veille.lu, s.veille && s.veille.erreur, s.logiciels, s.infra, s.exposition, etat.conformite && etat.conformite.calcule, (etat.certificats || []).map(c => c.etat).join(), etat.wifi && [etat.wifi.lu, etat.wifi.sitesEcarts, etat.wifi.sitesAvecBornes]]);   // (lot 188) les chiffres Wi-Fi et certificats suivent
    if (e === empreinte) return;
    empreinte = e;
    rendreChiffres(s, etat);
    rendreVeille(s.veille);
    rendreLogiciels(s);
    rendreInfra(s);
    rendreConteneurs(etat);
    rendreExposition(s, etat);
    rendreSites(s);
  }
  window.PhareSecurite = { rendre, onglet: montrerOnglet, chiffres: () => { if (chiffresDernier) rendreChiffres(chiffresDernier.s, chiffresDernier.etat, {}); } };   // (lot 188) le compte a changé : ses chiffres
})();
