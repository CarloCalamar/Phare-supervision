/* (lot 179, 30/11) LA CONFORMITÉ WI-FI DES SITES UNIFI — « dans Sécurité › onglet Wi-Fi, et aussi dans la carte du réseau,
   site par site ; comparé à un site modèle choisi ». Le détail (/api/wifi-conformite, moteur/WifiConformite.ps1) n'est demandé
   que lorsque son empreinte change (état.wifi.sig : une lecture par jour, un autre site modèle, d'autres réseaux suivis). Une
   INFORMATION : aucune alerte. Tout texte venu du contrôleur passe par textContent.
   (lot 181, « ce qui m'intéresse vraiment c'est FMT-WIFIINTERNE, le reste m'importe peu ») les RÉSEAUX SUIVIS, choisis dans la
   page : eux seuls comptent (pastille, résumé, encart) ; le reste est replié dessous. */
(() => {
  'use strict';
  const el = (t, c, txt) => { const e = document.createElement(t); if (c) e.className = c; if (txt != null) e.textContent = txt; return e; };
  const nb = (n) => Number(n || 0).toLocaleString('fr-FR');
  const pl = (n, s, p) => nb(n) + ' ' + (n > 1 ? p : s);
  const CLE_SANS_BORNE = 'phare.wifi.sansBorne';
  let detail = null, sig = '', enCours = false, dessineSig = '', etatW = null, msg = '';
  let suivisEnCours = null;       // le choix envoyé, montré tel quel jusqu'au recalcul
  let resteOuvert = false;        // « Le reste » de l'onglet, déplié ou non (gardé d'un dessin à l'autre)
  const encartsOuverts = new Set();   // les « autres écarts » dépliés dans le plan d'un site (le plan se redessine souvent)
  const sansBorne = () => { try { return localStorage.getItem(CLE_SANS_BORNE) === '1'; } catch (e) { return false; } };
  const corps = () => document.getElementById('wifiCorps');
  const visible = () => { const c = corps(); return !!(c && c.offsetParent !== null); };
  const dateFr = (iso) => { const d = new Date(iso); return isNaN(d) ? '' : d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' à ' + d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }); };
  const estSuivi = (x) => x.suivi !== false;
  const noms = (l) => (l || []).map(x => '« ' + x + ' »').join(', ');

  function charger(s) {
    if (enCours) return;
    enCours = true;
    fetch('/api/wifi-conformite', { cache: 'no-store', credentials: 'same-origin' })
      .then(r => (r.ok ? r.json() : null))
      .then(d => {
        enCours = false;
        if (!d || !Array.isArray(d.sites)) return;
        detail = d; sig = s; msg = ''; suivisEnCours = null;
        if (visible()) dessiner(true);
        // le plan d'un site ouvert : son encart apparaît
        const vp = document.getElementById('vuePlan');
        if (vp && !vp.hidden && typeof rendrePlanSite === 'function') { try { rendrePlanSite(); } catch (e) { /* le plan se redessinera au prochain état */ } }   // eslint-disable-line no-undef
      })
      .catch(() => { enCours = false; });
  }
  function envoyer(corpsJson, apres) {
    fetch('/api/wifi-conformite', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify(corpsJson) })
      .then(r => r.json().then(d => ({ r, d })).catch(() => ({ r, d: {} })))
      .then(({ r, d }) => {
        const ok = r.ok && d.ok;
        if (!ok) suivisEnCours = null;
        msg = ok ? apres : (r.status === 401 ? 'Connectez-vous pour changer ce réglage.' : 'Refusé : ' + (d.erreur || ('HTTP ' + r.status)));
        dessiner(true);
      })
      .catch(() => { suivisEnCours = null; msg = 'Phare ne répond pas.'; dessiner(true); });
  }

  // ------------------------------------------------------------------------------- Sécurité › onglet Wi-Fi ---
  function badge(w) {
    const b = document.getElementById('secWifiCompte'); if (!b) return;
    const n = w && w.sitesEcarts ? w.sitesEcarts : 0;
    b.textContent = n ? String(n) : '';
    const o = document.getElementById('secOngletWifi');
    const pour = w && w.suivis && w.suivis.length ? ' pour ' + noms(w.suivis) : '';
    if (o) o.title = n ? n + ' site' + (n > 1 ? 's' : '') + ' (avec des bornes) s’écarte' + (n > 1 ? 'nt' : '') + ' du site modèle' + pour : '';
  }
  function dessiner(forcer) {
    const c = corps(); if (!c) return;
    const cle = sig + '|' + sansBorne() + '|' + msg + '|' + (etatW ? etatW.erreur : '') + '|' + (suivisEnCours ? suivisEnCours.join(',') : '-');
    if (!forcer && cle === dessineSig) return;
    dessineSig = cle;
    const sous = document.getElementById('wifiSous');
    c.textContent = '';
    if (!etatW) { if (sous) sous.textContent = ''; c.append(el('p', 'sd-attente', 'Le contrôleur UniFi n’est pas réglé (unifi dans config.json) : rien à comparer.')); return; }
    if (!detail) {
      if (sous) sous.textContent = '';
      c.append(el('p', 'sd-attente', etatW.erreur ? 'Lecture du contrôleur impossible : ' + etatW.erreur : 'Première lecture du contrôleur en cours (quelques minutes après le démarrage de Phare, puis chaque matin à 06:30).'));
      return;
    }
    const d = detail;
    const bornes = {}; for (const s of d.sites) bornes[s.desc] = s.bornes;
    const garde = (site) => sansBorne() || bornes[site] > 0;
    const marque = (site) => site + (bornes[site] > 0 ? '' : '°');
    const pastilles = (sites) => { const sp = el('span', 'wc-sites'); for (const s of sites) sp.append(el('span', 'wc-site' + (bornes[s] > 0 ? '' : ' sans'), marque(s))); return sp; };
    if (sous) sous.textContent = 'Contrôleur lu le ' + dateFr(d.lu) + (d.erreurLecture ? ' — dernière relecture en échec : ' + d.erreurLecture : '') + '. Une information, pas une alerte : rien n’est changé dans UniFi.';
    // la barre : le site modèle, la relecture, les sites sans borne
    const barre = el('div', 'wc-barre');
    const lab = el('label', 'wc-modele'); lab.append(el('span', null, 'Site modèle'));
    const sel = el('select'); sel.setAttribute('aria-label', 'Site modèle');
    const o0 = el('option', null, 'aucun : la valeur la plus répandue'); o0.value = ''; sel.append(o0);
    for (const s of (d.choix || [])) { const o = el('option', null, s); o.value = s; sel.append(o); }
    sel.value = d.modele || '';
    sel.onchange = () => { msg = 'Site modèle enregistré : le calcul est refait au prochain tour de Phare.'; envoyer({ modele: sel.value }, msg); };
    lab.append(sel);
    const rel = el('button', 'btn-secondaire', 'Relire maintenant'); rel.type = 'button';
    rel.onclick = () => { rel.disabled = true; envoyer({ relire: true }, 'Relecture demandée : une à deux minutes.'); };
    const cb = el('label', 'wc-case'); const ci = el('input'); ci.type = 'checkbox'; ci.checked = sansBorne();
    ci.onchange = () => { try { localStorage.setItem(CLE_SANS_BORNE, ci.checked ? '1' : '0'); } catch (e) { /* navigation privée */ } dessiner(true); };
    cb.append(ci, document.createTextNode(' Montrer aussi les sites sans borne (°)'));
    barre.append(lab, rel, cb);
    c.append(barre);
    // (lot 181) les réseaux suivis : une puce par réseau Wi-Fi du contrôleur
    const suivis = suivisEnCours || d.suivis || [];
    const ls = el('div', 'wc-suivis'); ls.setAttribute('role', 'group'); ls.setAttribute('aria-label', 'Réseaux Wi-Fi suivis');
    ls.append(el('span', 'wc-suivis-t', 'Réseaux suivis'));
    for (const ss of (d.ssids || [])) {
      const b = el('button', 'wc-puce', ss); b.type = 'button'; b.setAttribute('aria-pressed', suivis.includes(ss) ? 'true' : 'false');
      b.onclick = () => {
        const nv = suivis.includes(ss) ? suivis.filter(x => x !== ss) : suivis.concat([ss]);
        suivisEnCours = nv;
        envoyer({ suivis: nv }, nv.length ? 'Réseaux suivis enregistrés : le calcul est refait au prochain tour de Phare.' : 'Aucun réseau coché : tout compte de nouveau (au prochain tour de Phare).');
      };
      ls.append(b);
    }
    if (!suivis.length) ls.append(el('span', 'wc-suivis-aide', 'aucun coché : tous les réseaux et les réglages du site comptent'));
    c.append(ls);
    if (msg) c.append(el('p', 'wc-msg', msg));
    const focus = (d.suivis || []).length > 0;
    const r = d.resume || {};
    c.append(el('p', 'wc-resume', (d.modele ? 'Comparé au site modèle « ' + d.modele + ' »' : 'Pas de site modèle : chaque paramètre est comparé à sa valeur la plus répandue') +
      (focus ? ', pour ' + noms(d.suivis) + ' et les réglages du site' : '') + ' — ' +
      pl(r.sitesEcarts || 0, 'site', 'sites') + ' avec bornes sur ' + nb(r.sitesAvecBornes) + ' s’en écarte' + ((r.sitesEcarts || 0) > 1 ? 'nt' : '') + (r.erreursSites ? ' ; ' + pl(r.erreursSites, 'site illisible', 'sites illisibles') : '') + '.'));
    // L'ordre : le ou les réseaux suivis, puis les réglages du site et la largeur des bornes (ils valent pour TOUS les réseaux du
    // site, toujours montrés : « ce n'est pas un SSID »), puis les autres réseaux Wi-Fi, repliés quand des réseaux sont suivis.
    const resteCorps = el('div', 'wc-reste-corps');
    let nReste = 0, nReseauxHaut = 0;
    // un bloc « réseau » : sa présence sur les sites face au modèle (absent / en plus)
    const blocPresence = (liste, titre, cible) => {
      if (!liste.length) return;
      const sec = el('section', 'wc-groupe');
      sec.append(el('h4', null, titre + ' — ' + pl(liste.length, 'réseau', 'réseaux')));
      const ul = el('ul', 'wc-params');
      for (const [nom, v] of liste) {
        const li = el('li'); const t = el('div', 'wc-p');
        t.append(el('strong', null, nom), el('span', 'wc-ref', v.absent.length ? 'diffusé par le modèle' : 'absent du modèle'));
        li.append(t);
        for (const k of ['absent', 'en plus']) {
          if (!v[k].length) continue;
          const l = el('div', 'wc-ecart'); l.append(el('span', 'wc-val', k), el('span', 'wc-n', '(' + v[k].length + ')'), pastilles(v[k])); li.append(l);
        }
        ul.append(li);
      }
      sec.append(ul); cible.append(sec);
    };
    // un groupe de paramètres (un réseau Wi-Fi, ou les réglages du site)
    const blocParams = (titre, ps, cible, classe) => {
      const sec = el('section', 'wc-groupe' + (classe ? ' ' + classe : ''));
      sec.append(el('h4', null, titre + ' — ' + pl(ps.length, 'paramètre différent', 'paramètres différents')));
      const ul = el('ul', 'wc-params');
      for (const p of ps) {
        const li = el('li');
        const t = el('div', 'wc-p');
        t.append(el('strong', null, p.nom), el('span', 'wc-ref', (p.source === 'modele' ? 'modèle : ' : 'le plus répandu : ') + p.ref + ' (' + pl(p.refSites, 'site', 'sites') + ')'));
        li.append(t);
        for (const e of p.ecarts) {
          const l = el('div', 'wc-ecart');
          l.append(el('span', 'wc-val', e.valeur), el('span', 'wc-n', '(' + e.sites.length + ')'), pastilles(e.sites));
          li.append(l);
        }
        ul.append(li);
      }
      sec.append(ul); cible.append(sec);
    };
    // les réseaux Wi-Fi du modèle absents d'un site, et ceux qu'un site a en plus (comptés site par site par le moteur)
    const reseaux = new Map();
    for (const s of d.sites) for (const e of (s.ecarts || [])) {
      if (e.groupe !== 'Réseaux Wi-Fi' || !garde(s.desc)) continue;
      if (!reseaux.has(e.nom)) reseaux.set(e.nom, { absent: [], 'en plus': [], suivi: estSuivi(e) });
      (reseaux.get(e.nom)[e.valeur] || []).push(s.desc);
    }
    // les paramètres, par groupe : les réseaux Wi-Fi (« « X » »), puis les réglages du site
    const groupes = new Map();
    for (const p of (d.parametres || [])) {
      const ecarts = p.ecarts.map(g => ({ valeur: g.valeur, sites: g.sites.filter(garde) })).filter(g => g.sites.length);
      if (!ecarts.length) continue;
      if (!groupes.has(p.groupe)) groupes.set(p.groupe, []);
      groupes.get(p.groupe).push(Object.assign({}, p, { ecarts }));
    }
    const estSsid = (g) => g.startsWith('« ');
    // 1. les réseaux suivis (tous, quand aucun n'est coché)
    const presHaut = [...reseaux].filter(([, v]) => !focus || v.suivi);
    blocPresence(presHaut, focus ? 'Présence sur les sites' : 'Réseaux Wi-Fi face au modèle', c);
    for (const [g, ps] of groupes) {
      if (!estSsid(g) || (focus && !estSuivi(ps[0]))) continue;
      blocParams('Réseau Wi-Fi ' + g, ps, c); nReseauxHaut += ps.length;
    }
    if (focus && !nReseauxHaut && !presHaut.length) {
      c.append(el('p', 'wc-ok', 'Sur tous les sites ' + (sansBorne() ? '' : 'qui ont des bornes ') + 'qui le diffusent, ' + noms(d.suivis) + ' est réglé comme le modèle.'));
    }
    // 2. les réglages du site : toujours là, à part des réseaux
    let nSite = 0;
    for (const [g, ps] of groupes) { if (estSsid(g)) continue; blocParams(g + ' (communs à tous ses réseaux Wi-Fi)', ps, c, 'wc-site-reglages'); nSite += ps.length; }
    if (!focus && !nReseauxHaut && !presHaut.length && !nSite) c.append(el('p', 'wc-ok', 'Tous les sites ' + (sansBorne() ? '' : 'qui ont des bornes ') + 'sont réglés comme le modèle.'));
    // 4. (repliés) les autres réseaux Wi-Fi, quand des réseaux sont suivis
    if (focus) {
      const presBas = [...reseaux].filter(([, v]) => !v.suivi);
      blocPresence(presBas, 'Présence sur les sites', resteCorps); nReste += presBas.length;
      for (const [g, ps] of groupes) { if (!estSsid(g) || estSuivi(ps[0])) continue; blocParams('Réseau Wi-Fi ' + g, ps, resteCorps); nReste += ps.length; }
    }
    // 3. la largeur réelle des bornes (un réglage du site, toujours montré)
    const lg = (d.largeurs || []).filter(x => garde(x.site));
    if (lg.length) {
      const sec = el('section', 'wc-groupe');
      sec.append(el('h4', null, 'Largeur de canal réelle des bornes, face au défaut de leur site (Default WiFi Speeds)'));
      const cadre = el('div', 'wc-cadre'); const tb = el('table', 'wc-table');
      const tr0 = el('tr'); for (const h of ['Site', '2,4 GHz', '5 GHz', '6 GHz']) tr0.append(el('th', null, h));
      const th = el('thead'); th.append(tr0); tb.append(th);
      const tbody = el('tbody');
      const parSite = new Map(); for (const x of lg) { if (!parSite.has(x.site)) parSite.set(x.site, {}); parSite.get(x.site)[x.bande] = x; }
      for (const [s, bandes] of parSite) {
        const tr = el('tr'); tr.append(el('td', 'wc-nom', s + ' (' + pl(bornes[s], 'borne', 'bornes') + ')'));
        for (const b of ['2,4 GHz', '5 GHz', '6 GHz']) {
          const x = bandes[b]; const td = el('td');
          if (x) {
            td.textContent = Object.entries(x.compte).map(([l, n]) => l + ' MHz × ' + n).join(', ');
            if (x.hors) { td.className = 'wc-hors'; td.title = x.hors + ' borne' + (x.hors > 1 ? 's' : '') + ' hors du défaut du site (' + x.defaut + ' MHz)'; td.append(el('small', null, ' (défaut ' + x.defaut + ')')); }
          } else td.textContent = '—';
          tr.append(td);
        }
        tbody.append(tr);
      }
      tb.append(tbody); cadre.append(tb); sec.append(cadre); c.append(sec);
    }
    if (focus && resteCorps.childNodes.length) {
      const det = el('details', 'wc-reste'); det.open = resteOuvert;
      det.addEventListener('toggle', () => { resteOuvert = det.open; });
      const sm = el('summary');
      const autres = (d.ssids || []).filter(x => !(d.suivis || []).includes(x));
      sm.append(el('strong', null, 'Autres réseaux Wi-Fi'), el('span', 'wc-reste-n', autres.join(', ') + (nReste ? ' — ' + pl(nReste, 'point différent', 'points différents') : '')));
      const bt = el('span', 'wc-reste-bouton'); bt.append(el('span', 'wc-reste-voir', 'Voir'), el('span', 'wc-reste-replier', 'Replier'), el('span', 'wc-reste-chev', '▾'));
      sm.append(bt);
      det.append(sm, resteCorps);
      c.append(det);
    }
    c.append(el('p', 'conf-source', '° site sans borne : sa configuration n’est émise nulle part. Un réglage absent d’un réseau Wi-Fi (créé avant que l’option existe) compte pour « non ». Les secrets (mots de passe, clés) ne sont jamais lus.'));
  }

  // ------------------------------------------------------------------- l'encart du plan d'un site (la carte) ---
  // Le site UniFi de ce site : celui dont les bornes ont les adresses des machines du plan.
  function encartSite(s, eqs) {
    if (!detail || !etatW) return null;
    const ips = new Set((eqs || []).map(m => m.ip));
    const w = detail.sites.find(x => (x.ips || []).some(ip => ips.has(ip)));
    if (!w) return null;
    const focus = (detail.suivis || []).length > 0;
    const tous = w.ecarts || [];
    const haut = tous.filter(estSuivi), autres = tous.filter(e => !estSuivi(e));
    const n = haut.length;
    const estModele = detail.modele && w.desc === detail.modele;
    const de = focus ? ' (' + noms(detail.suivis) + ' et réglages du site)' : '';
    const sec = el('section', 'ps-wificonf');
    sec.dataset.etat = n ? 'ecart' : 'ok';
    sec.append(el('h3', 'ps-h', estModele ? 'Réglages Wi-Fi — site modèle « ' + w.desc + ' »'
      : (n ? 'Réglages Wi-Fi : ' + pl(n, 'écart', 'écarts') : 'Réglages Wi-Fi conformes') + (detail.modele ? ' avec « ' + detail.modele + ' »' : ' à la valeur la plus répandue') + de));
    const meta = el('p', 'wc-meta', 'Site UniFi « ' + w.desc + ' », lu le ' + dateFr(detail.lu) + ' · une information, pas une alerte · ');
    const lien = el('button', 'lien-txt', 'tous les sites'); lien.type = 'button';
    lien.onclick = () => { if (typeof basculerVue === 'function') basculerVue('securite'); if (window.PhareSecurite && window.PhareSecurite.onglet) window.PhareSecurite.onglet('wifi'); dessiner(true); window.scrollTo({ top: 0 }); };   // eslint-disable-line no-undef
    meta.append(lien); sec.append(meta);
    // la référence dite telle qu'elle est : le modèle, la valeur la plus répandue (un réseau que le modèle n'a pas), le
    // défaut du site (largeur des bornes)
    const source = {}; for (const p of (detail.parametres || [])) source[p.groupe + '|' + p.nom] = p.source;
    const refTexte = (e) => e.groupe === 'Largeur des bornes' ? 'défaut du site : ' + String(e.ref).replace(/\s*\(défaut du site\)$/, '')
      : e.groupe === 'Réseaux Wi-Fi' ? (e.valeur === 'absent' ? 'diffusé par le modèle' : 'absent du modèle')
      : (source[e.groupe + '|' + e.nom] === 'majorite' ? 'le plus répandu : ' : (detail.modele ? 'modèle : ' : 'le plus répandu : ')) + e.ref;
    const liste = (es) => {
      const ul = el('ul', 'wc-encart');
      for (const e of es) {
        const li = el('li');
        li.append(el('span', 'wc-g', e.groupe), el('strong', null, e.nom), document.createTextNode(' : '), el('span', 'wc-val', e.valeur), el('span', 'wc-ref', ' (' + refTexte(e) + ')'));
        ul.append(li);
      }
      return ul;
    };
    if (n) sec.append(liste(haut));
    if (autres.length) {
      const det = el('details', 'wc-encart-reste'); det.open = encartsOuverts.has(w.desc);
      det.addEventListener('toggle', () => { if (det.open) encartsOuverts.add(w.desc); else encartsOuverts.delete(w.desc); });
      det.append(el('summary', null, pl(autres.length, 'autre écart', 'autres écarts') + ' (autres réseaux Wi-Fi)'), liste(autres));
      sec.append(det);
    }
    return sec;
  }

  window.PhareWifi = {
    rendre: (etat) => {
      const w = etat ? etat.wifi : null; etatW = w;
      badge(w);
      if (w && w.sig && w.sig !== sig && w.lu) charger(w.sig);
      if (visible()) dessiner(false);
    },
    encartSite
  };
  // l'onglet ouvert à la souris ou aux flèches du clavier : il se dessine aussitôt
  const ouvert = (e) => { if (e.target.closest && e.target.closest('#secOnglets')) setTimeout(() => { if (visible()) dessiner(false); }, 0); };
  document.addEventListener('click', ouvert); document.addEventListener('keyup', ouvert);
})();
