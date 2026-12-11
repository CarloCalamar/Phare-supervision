/* Phare — menu « Services en ligne » (13/11/2026).

   Sa demande : « tu penses c'est jouable de me faire un autre menu avec la détection des pannes
   mondiales ? Exemple : depuis hier 19 h, Microsoft 365 est en panne mondiale, et ça aurait été
   super pratique de le savoir direct. »

   Le serveur lit toutes les 5 minutes les pages de statut publiques des services dont le parc
   dépend (moteur/ServicesEnLigne.ps1) et publie etat.servicesEnLigne. Ici : un verdict, une carte par
   service suivi — son état, ses incidents en cours tels que l'éditeur les annonce (en anglais le
   plus souvent : on ne traduit pas ce qu'on ne maîtrise pas), les services touchés, la dernière
   communication et la prochaine —, les incidents terminés depuis 48 h, et le choix des services
   suivis. Une panne qui touche vraiment un service suivi est aussi une ALERTE (« Panne du service
   en ligne »), qui passe au mur ; le badge du menu en compte les services. */
(function () {
  'use strict';
  const vue = document.getElementById('vueServices');
  if (!vue) return;
  const $s = (q) => document.querySelector(q);
  const el = (t, c, txt) => { const e = document.createElement(t); if (c) e.className = c; if (txt != null) e.textContent = txt; return e; };
  const LIB = { ok: 'En service', mineur: 'Incident mineur', degrade: 'Service dégradé', panne: 'En panne', inconnu: 'État inconnu', attente: 'Première lecture en cours' };
  const GLYPHE = { ok: '✓', mineur: 'i', degrade: '!', panne: '✕', inconnu: '?', attente: '…' };
  const RANG = { panne: 0, degrade: 1, mineur: 2, inconnu: 3, attente: 4, ok: 5 };
  const IMPACT = { panne: 'panne', degrade: 'service dégradé', mineur: 'incident mineur', info: 'information' };
  // « 15:20 » aujourd'hui, « hier à 19:05 », « le 11/11 à 08:30 »
  function quand(iso) {
    if (!iso) return '';
    const d = new Date(iso); if (isNaN(d)) return '';
    const h = d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
    const auj = new Date(), hier = new Date(Date.now() - 86400000);
    if (d.toDateString() === auj.toDateString()) return h;
    if (d.toDateString() === hier.toDateString()) return 'hier à ' + h;
    return 'le ' + d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' à ' + h;
  }
  const depuisQuand = (iso) => { const d = new Date(iso); if (!iso || isNaN(d)) return ''; const mn = Math.round((Date.now() - d) / 60000); return mn < 1 ? 'à l’instant' : (mn < 60 ? mn + ' min' : (mn < 1440 ? Math.floor(mn / 60) + ' h ' + String(mn % 60).padStart(2, '0') : Math.floor(mn / 1440) + ' j ' + Math.floor((mn % 1440) / 60) + ' h')); };

  // les choix « suivre / ne plus suivre » envoyés, gardés jusqu'à ce que l'état les montre (une minute au plus)
  const choix = new Map();   // cle -> { suivi, le }
  let derniere = null, cleMontree = '', empreinte = '';

  function services(etat) {
    const sel = (etat && etat.servicesEnLigne) || {};
    const t = Date.now();
    return (sel.services || []).map(s => {
      const c = choix.get(s.cle);
      if (c && (s.suivi === c.suivi || t - c.le > 60000)) choix.delete(s.cle);
      return c && s.suivi !== c.suivi ? Object.assign({}, s, { suivi: c.suivi, etat: c.suivi ? 'attente' : '', incidents: c.suivi ? s.incidents : [], enCours: true }) : s;
    });
  }
  const enAlerte = (s) => s.suivi && (s.incidents || []).some(i => i.alerte);

  // le badge du menu : les services suivis en panne (une panne qui vaut une alerte)
  function majBadge(liste) {
    const bd = $s('#badgeServices'); if (!bd) return;
    const n = liste.filter(enAlerte).length, txt = n ? String(n) : '';
    if (bd.textContent === txt && bd.hidden === !n) return;
    bd.hidden = !n; bd.textContent = txt;
    bd.title = n ? n + (n > 1 ? ' services en ligne en panne' : ' service en ligne en panne') : '';
  }

  function verdict(liste, sel) {
    const v = $s('#svVerdict'); v.textContent = '';
    const suivis = liste.filter(s => s.suivi), pannes = suivis.filter(enAlerte);
    const mineurs = suivis.filter(s => !enAlerte(s) && (s.incidents || []).length);
    const muets = suivis.filter(s => s.etat === 'inconnu');
    const pire = pannes.some(s => s.incidents.some(i => i.alerte && i.impact === 'panne')) ? 'critique' : (pannes.length ? 'alerte' : 'ok');
    v.dataset.etat = !sel.lu ? 'inconnu' : pire;
    const g = el('span', 'sv-v-g', pire === 'critique' ? '✕' : (pire === 'alerte' ? '!' : (sel.lu ? '✓' : '…')));
    const t = el('div', 'sv-v-t');
    if (!sel.lu) t.append(el('strong', null, 'Première lecture des pages de statut en cours…'), el('span', 'sv-v-sous', 'Le serveur les relit toutes les 5 minutes.'));
    else if (pannes.length) {
      t.append(el('strong', null, (pannes.length > 1 ? 'Pannes en cours : ' : 'Panne en cours : ') + pannes.map(s => s.nom + ' (' + (LIB[s.etat] || '').toLowerCase() + ')').join(', ')));
      t.append(el('span', 'sv-v-sous', 'Annoncée' + (pannes.length > 1 ? 's' : '') + ' par l’éditeur : pas une panne de notre réseau. Utile pour répondre aux appels des établissements.'));
    } else {
      t.append(el('strong', null, 'Les ' + suivis.length + ' services suivis fonctionnent'));
      const bouts = [];
      if (mineurs.length) bouts.push(mineurs.length + (mineurs.length > 1 ? ' annoncent un incident mineur ou un à-côté' : ' annonce un incident mineur ou un à-côté') + ' (sans alerte)');
      if (muets.length) bouts.push(muets.map(s => s.nom).join(', ') + ' : page de statut injoignable');
      if (bouts.length) t.append(el('span', 'sv-v-sous', bouts.join(' · ')));
    }
    if (sel.lu) t.append(el('span', 'sv-v-lu', 'Pages de statut relues à ' + new Date(sel.lu).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) + ', toutes les ' + (sel.intervalleMin || 5) + ' minutes.'));
    v.append(g, t);
  }

  // (lot 277) les liens viennent des pages de statut des éditeurs : https seulement (un « javascript: » serait un lien de Phare)
  const lienSur = (u) => (/^https:\/\/[^\s"<>]+$/i.test(String(u || '')) ? String(u) : '#');
  function carteIncident(i) {
    const d = el('article', 'sv-inc'); d.dataset.impact = i.impact || 'info';
    if (!i.alerte) d.dataset.calme = '1';
    const h = el('div', 'sv-inc-tete');
    h.append(el('span', 'sv-inc-imp', IMPACT[i.impact] || i.impact || ''));
    const ti = el('a', 'sv-inc-titre', i.titreFr || i.titre || 'Incident sans titre'); ti.href = lienSur(i.lien); ti.target = '_blank'; ti.rel = 'noopener'; ti.lang = i.titreFr ? 'fr' : 'en';
    ti.title = 'Ouvrir l’annonce de l’éditeur';
    h.append(ti); d.append(h);
    if (i.titreFr && i.titre) { const vo = el('p', 'sv-inc-vo'); vo.append(el('span', 'sv-lib', 'Texte de l’éditeur : ')); const o = el('span', null, i.titre); o.lang = 'en'; vo.append(o); d.append(vo); }
    const meta = [i.statut || '', i.debut ? 'commencé ' + quand(i.debut) : (i.publie ? 'annoncé ' + quand(i.publie) : ''), i.vu ? 'vu par Phare depuis ' + quand(i.vu) + ' (' + depuisQuand(i.vu) + ')' : ''].filter(Boolean);
    d.append(el('p', 'sv-inc-meta', meta.join(' · ')));
    if (!i.alerte) d.append(el('p', 'sv-inc-note', i.aCote ? 'Ne touche qu’un à-côté du service (forum, site web…) : pas d’alerte.' : (i.impact === 'mineur' || i.impact === 'info' ? 'Incident mineur : montré ici, sans alerte.' : 'En dessous du seuil d’alerte de ce service : montré ici, sans alerte.')));
    const tc = i.touches || [];
    if (tc.length) {
      const p = el('p', 'sv-inc-touches'); p.append(el('span', 'sv-lib', 'Touche : '));
      const noms = el('span', null, tc.slice(0, 6).join(', ')); noms.lang = 'en'; p.append(noms);
      if (tc.length > 6) {
        const plus = el('button', 'sv-plus', '+ ' + (tc.length - 6) + ' autre' + (tc.length > 7 ? 's' : '')); plus.type = 'button';
        plus.onclick = () => { plus.remove(); noms.textContent = tc.join(', '); };
        p.append(' ', plus);
      }
      d.append(p);
    }
    if (i.actuel) {
      const q = el('blockquote', 'sv-inc-actuel'); q.lang = 'en';
      const tq = el('span', null, i.actuel); tq.lang = 'en'; q.lang = 'fr';
      q.append(el('span', 'sv-lib', 'Dernière communication de l’éditeur, en anglais' + (i.maj ? ' (' + quand(i.maj) + ')' : '') + ' : '), tq);
      d.append(q);
    }
    if (i.suite) d.append(el('p', 'sv-inc-suite', 'Prochaine communication annoncée ' + quand(i.suite) + '.'));
    return d;
  }

  function carteService(s) {
    const c = el('section', 'sv-carte'); c.dataset.etat = s.etat || 'inconnu'; c.dataset.cle = s.cle;
    if (enAlerte(s)) c.dataset.alerte = '1';
    if (s.cle === cleMontree) c.classList.add('sv-montree');
    const h = el('header', 'sv-c-tete');
    const p = el('span', 'sv-pastille', GLYPHE[s.etat] || '?'); p.dataset.etat = s.etat || 'inconnu'; p.setAttribute('aria-hidden', 'true');
    h.append(p, el('h3', null, s.nom), el('span', 'sv-etat', LIB[s.etat] || s.etat || ''));
    c.append(h);
    c.append(el('p', 'sv-usage', 'Pour ' + s.usage + '.'));
    const incs = s.incidents || [];
    if (incs.length) { const l = el('div', 'sv-incs'); for (const i of incs.slice(0, 3)) l.append(carteIncident(i)); if (incs.length > 3) l.append(el('p', 'sv-aide', '+ ' + (incs.length - 3) + ' autre(s) incident(s) annoncé(s).')); c.append(l); }
    else if (s.etat === 'ok') c.append(el('p', 'sv-rien', 'Aucun incident annoncé par l’éditeur.'));
    else if (s.etat === 'attente') c.append(el('p', 'sv-rien', s.enCours ? 'Suivi demandé : lu dans la minute.' : 'Première lecture en cours…'));
    if (s.erreur) c.append(el('p', 'sv-erreur', 'Page de statut injoignable à la dernière lecture : ' + s.erreur + (s.etat === 'inconnu' ? '.' : ' — état de la lecture précédente.')));
    const pied = el('footer', 'sv-c-pied');
    pied.append(el('span', 'sv-lu', s.lu ? 'Lu à ' + new Date(s.lu).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : ''));
    const a = el('a', 'sv-lien', 'Page de statut ↗'); a.href = lienSur(s.page); a.target = '_blank'; a.rel = 'noopener'; pied.append(a);
    c.append(pied);
    return c;
  }

  function recents(sel) {
    const box = $s('#svRecents'); box.textContent = '';
    const l = sel.recents || [];
    if (!l.length) { box.append(el('p', 'sv-rien', 'Aucun incident terminé depuis 48 heures.')); return; }
    const ul = el('ul', 'sv-r-liste');
    for (const r of l.slice(0, 12)) {
      const li = el('li'); li.dataset.impact = r.impact || 'info';
      const a = el('a', 'sv-r-titre', r.titreFr || r.titre); a.href = lienSur(r.lien); a.target = '_blank'; a.rel = 'noopener'; a.lang = r.titreFr ? 'fr' : 'en'; if (r.titreFr) a.title = 'Texte de l’éditeur : ' + r.titre;
      li.append(el('strong', null, r.nom), a, el('span', 'sv-r-quand', (IMPACT[r.impact] || '') + (r.vu ? ' · vu ' + quand(r.vu) : '') + ' · terminé ' + quand(r.fin)));
      ul.append(li);
    }
    box.append(ul);
  }

  function reglages(liste) {
    const ul = $s('#svSuivis'); ul.textContent = '';
    for (const s of liste) {
      const li = el('li');
      const lab = el('label', 'sv-s');
      const cb = el('input'); cb.type = 'checkbox'; cb.checked = !!s.suivi; cb.disabled = !!s.enCours;
      cb.onchange = async () => {
        cb.disabled = true;
        choix.set(s.cle, { suivi: cb.checked, le: Date.now() });
        const op = typeof operateurMemorise === 'function' ? operateurMemorise() : '';   // eslint-disable-line no-undef
        const ok = typeof envoyerCommande === 'function' ? await envoyerCommande({ type: 'service-suivi', cle: s.cle, suivi: cb.checked, par: op }) : false;   // eslint-disable-line no-undef
        if (!ok) choix.delete(s.cle);
        if (derniere) rendre(derniere, true);
      };
      const t = el('span', 'sv-s-t');
      t.append(el('strong', null, s.nom), el('span', 'sv-s-usage', s.usage), el('span', 'sv-s-seuil', s.seuil === 'panne' ? 'alerte seulement en cas de panne générale' : 'alerte dès que le service est dégradé'));
      lab.append(cb, t); li.append(lab); ul.append(li);
    }
  }

  function rendre(etat, force) {
    if (!etat) return;
    derniere = etat;
    const liste = services(etat), sel = etat.servicesEnLigne || {};
    majBadge(liste);
    if (vue.hidden && !force) return;
    // (rien ne bouge d'un battement à l'autre sauf l'heure : on ne redessine que ce qui a changé)
    const e = JSON.stringify([sel.lu, liste, sel.recents, cleMontree]) + '|' + new Date().getMinutes();
    if (!force && e === empreinte) return;
    empreinte = e;
    verdict(liste, sel);
    const g = $s('#svGrille'); g.textContent = '';
    const suivis = liste.filter(s => s.suivi).sort((a, b) => (enAlerte(b) - enAlerte(a)) || (RANG[a.etat] ?? 9) - (RANG[b.etat] ?? 9));
    if (!suivis.length) g.append(el('p', 'sv-rien', 'Aucun service suivi : cochez-en dans « Services suivis », plus bas.'));
    for (const s of suivis) g.append(carteService(s));
    recents(sel);
    reglages(liste);
  }

  // depuis une alerte : la carte de ce service, mise en avant
  function montrer(cle) {
    cleMontree = cle || '';
    if (derniere) rendre(derniere, true);
    const c = vue.querySelector('.sv-carte[data-cle="' + cle + '"]');
    if (c) c.scrollIntoView({ block: 'start', behavior: 'smooth' });
    setTimeout(() => { if (cleMontree === cle) { cleMontree = ''; const k = vue.querySelector('.sv-montree'); if (k) k.classList.remove('sv-montree'); } }, 6000);
  }

  window.PhareServices = { rendre, montrer };
})();
