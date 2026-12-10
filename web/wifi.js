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
  // (lot 202, « il ne me prend pas les valeurs quand je change, et un énorme décalage entre le clic et le site ») le recalcul
  // GUETTÉ : après un choix enregistré, la page relit le détail toutes les 400 ms (15 s au plus) jusqu'à voir un calcul plus
  // récent (le serveur, réveillé, le refait aussitôt) — plus d'attente du prochain état, ni d'une signature qui ne bougeait pas
  let guet = 0;
  function guetterCalcul(avant) {
    const fin = Date.now() + 15000, mon = ++guet;
    const tour = () => {
      if (mon !== guet) return;
      fetch('/api/wifi-conformite', { cache: 'no-store', credentials: 'same-origin' })
        .then(r => (r.ok ? r.json() : null))
        .then(d => {
          if (mon !== guet) return;
          if (d && Array.isArray(d.sites) && d.calcul != null && +d.calcul > avant) {
            detail = d; suivisEnCours = null; msg = msg.replace(/ — calcul en cours…$/, ' — appliqué.');
            if (visible()) dessiner(true);
            const vp = document.getElementById('vuePlan');
            if (vp && !vp.hidden && typeof rendrePlanSite === 'function') { try { rendrePlanSite(); } catch (e) { /* au prochain état */ } }   // eslint-disable-line no-undef
            return;
          }
          if (Date.now() < fin) setTimeout(tour, 400);
          else { msg = msg.replace(/ — calcul en cours…$/, ' — enregistré ; le calcul s’affichera au prochain tour de Phare.'); if (visible()) dessiner(true); }
        })
        .catch(() => { if (mon === guet && Date.now() < fin) setTimeout(tour, 800); });
    };
    setTimeout(tour, 250);
  }
  function envoyer(corpsJson, apres, guetter) {
    const avant = detail && detail.calcul != null ? +detail.calcul : -1;
    fetch('/api/wifi-conformite', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify(corpsJson) })
      .then(r => r.json().then(d => ({ r, d })).catch(() => ({ r, d: {} })))
      .then(({ r, d }) => {
        const ok = r.ok && d.ok;
        if (!ok) suivisEnCours = null;
        msg = ok ? apres : (r.status === 401 ? 'Connectez-vous pour changer ce réglage.' : 'Refusé : ' + (d.erreur || ('HTTP ' + r.status)));
        dessiner(true);
        if (ok && guetter) guetterCalcul(avant);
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
  /* (lot 200, « je la trouve difficilement lisible » → la maquette C, retouchée : « réglez l'option UAPSD plutôt que juste
     UAPSD ; pourquoi “site” ? ce n'est pas un site ; et où se règle l'option ? ; quand il n'y a aucun site modèle, pouvoir
     choisir la valeur que je souhaite ») UNE CARTE PAR RÉGLAGE : à gauche, l'option en clair, ce qu'elle fait, où elle se règle
     dans UniFi ; à droite, la valeur attendue — celle du site modèle, sinon un choix (la plus répandue par défaut) ; dessous,
     chaque valeur trouvée ailleurs, avec ses sites. En haut, l'essentiel en grand ; en bas, les sites conformes et la largeur
     des bornes en une ligne (le tableau ne revient qu'en cas d'écart). */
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
    const pastilles = (sites) => { const sp = el('div', 'wc2-pills'); for (const s of sites) sp.append(el('span', 'wc2-pill' + (bornes[s] > 0 ? '' : ' sans'), marque(s))); return sp; };
    // (lot 254) les bornes d'un réglage propre à chacune (le seuil de signal) : « AP1902 · Jarlot »
    const pastillesBornes = (bs) => { const sp = el('div', 'wc2-pills'); for (const b of bs) { const x = el('span', 'wc2-pill' + (b.enLigne ? '' : ' sans'), b.nom + ' · ' + b.site + (b.enLigne ? '' : ' (hors ligne)')); if (b.ip) x.title = b.ip; sp.append(x); } return sp; };
    if (sous) sous.textContent = '';
    const focus = (d.suivis || []).length > 0;
    const suivis = suivisEnCours || d.suivis || [];
    const estSsid = (g) => g.startsWith('« ');
    const nomSsid = (g) => g.replace(/^« /, '').replace(/ »$/, '');
    // les réglages en écart, sur les sites gardés ; ceux qui comptent (réseaux suivis, réglages généraux) d'abord
    const params = (d.parametres || []).map(p => Object.assign({}, p, { ecarts: p.ecarts.map(g => ({ valeur: g.valeur, sites: g.sites.filter(garde), bornes: g.bornes })).filter(g => g.sites.length) })).filter(p => p.ecarts.length);
    const haut = params.filter(p => !estSsid(p.groupe) || !focus || estSuivi(p));
    const bas = focus ? params.filter(p => estSsid(p.groupe) && !estSuivi(p)) : [];
    const reseaux = new Map();
    for (const s of d.sites) for (const e of (s.ecarts || [])) {
      if (e.groupe !== 'Réseaux Wi-Fi' || !garde(s.desc)) continue;
      if (!reseaux.has(e.nom)) reseaux.set(e.nom, { absent: [], 'en plus': [], suivi: estSuivi(e) });
      (reseaux.get(e.nom)[e.valeur] || []).push(s.desc);
    }
    const presHaut = [...reseaux].filter(([, v]) => !focus || v.suivi), presBas = focus ? [...reseaux].filter(([, v]) => !v.suivi) : [];
    const sitesG = d.sites.filter(s => garde(s.desc));
    const enEcart = sitesG.filter(s => s.nSuivis > 0), conformes = sitesG.filter(s => !s.nSuivis);

    // ---- le bandeau : l'essentiel en grand, les réglages à droite ----
    const ban = el('div', 'wc2-ban');
    const chiffres = el('div', 'wc2-chiffres');
    const ch = (n, lib, niv) => { const b = el('div', 'wc2-ch'); b.dataset.niveau = niv; b.append(el('strong', null, nb(n)), el('span', null, lib)); return b; };
    chiffres.append(ch(enEcart.length, enEcart.length > 1 ? 'sites s’écartent de l’attendu' : 'site s’écarte de l’attendu', enEcart.length ? 'alerte' : 'ok'),
      ch(conformes.length, conformes.length > 1 ? 'sites conformes' : 'site conforme', 'ok'),
      ch(haut.length + presHaut.length, (haut.length + presHaut.length) > 1 ? 'réglages à revoir' : 'réglage à revoir', 'info'));
    const regl = el('div', 'wc2-regl');
    const lab = el('label', 'wc2-l'); lab.append(el('span', null, 'Site modèle'));
    const sel = el('select'); sel.setAttribute('aria-label', 'Site modèle');
    const o0 = el('option', null, 'aucun : une valeur attendue par réglage'); o0.value = ''; sel.append(o0);
    for (const s of (d.choix || [])) { const o = el('option', null, s); o.value = s; sel.append(o); }
    sel.value = d.modele || '';
    sel.onchange = () => { msg = 'Site modèle « ' + (sel.value || 'aucun') + ' » enregistré — calcul en cours…'; envoyer({ modele: sel.value }, msg, true); };
    lab.append(sel);
    const rel = el('button', 'btn-secondaire', 'Relire maintenant'); rel.type = 'button';
    rel.onclick = () => { rel.disabled = true; envoyer({ relire: true }, 'Relecture demandée : une à deux minutes.'); };
    const cb = el('label', 'wc-case'); const ci = el('input'); ci.type = 'checkbox'; ci.checked = sansBorne();
    ci.onchange = () => { try { localStorage.setItem(CLE_SANS_BORNE, ci.checked ? '1' : '0'); } catch (e) { /* navigation privée */ } dessiner(true); };
    cb.append(ci, document.createTextNode(' sites sans borne (°)'));
    regl.append(lab, rel, cb);
    ban.append(chiffres, regl);
    // (lot 181) les réseaux suivis : une puce par réseau Wi-Fi du contrôleur
    const ls = el('div', 'wc-suivis wc2-suivis'); ls.setAttribute('role', 'group'); ls.setAttribute('aria-label', 'Réseaux Wi-Fi suivis');
    ls.append(el('span', 'wc-suivis-t', 'Réseaux Wi-Fi suivis'));
    for (const ss of (d.ssids || [])) {
      const b = el('button', 'wc-puce', ss); b.type = 'button'; b.setAttribute('aria-pressed', suivis.includes(ss) ? 'true' : 'false');
      b.onclick = () => {
        const nv = suivis.includes(ss) ? suivis.filter(x => x !== ss) : suivis.concat([ss]);
        suivisEnCours = nv;
        envoyer({ suivis: nv }, (nv.length ? 'Réseaux suivis enregistrés' : 'Aucun réseau coché : tous comptent') + ' — calcul en cours…', true);
      };
      ls.append(b);
    }
    if (!suivis.length) ls.append(el('span', 'wc-suivis-aide', 'aucun coché : tous les réseaux comptent'));
    ban.append(ls);
    c.append(ban);
    if (msg) c.append(el('p', 'wc-msg', msg));
    c.append(el('p', 'wc2-sous', (d.modele ? 'Comparé au site modèle « ' + d.modele + ' »' : 'Sans site modèle : chaque réglage a sa valeur attendue (la plus répandue, ou celle que vous choisissez à droite)') +
      ' · ' + (focus ? 'réseau' + (d.suivis.length > 1 ? 'x ' : ' ') + noms(d.suivis) + ' et réglages généraux' : 'tous les réseaux Wi-Fi') + ' · ' + pl(sitesG.length, 'site', 'sites') + (sansBorne() ? '' : ' avec bornes') +
      ' · contrôleur lu le ' + dateFr(d.lu) + (d.erreurLecture ? ' (dernière relecture en échec : ' + d.erreurLecture + ')' : '') + ' · une information : rien n’est changé dans UniFi'));

    // ---- une carte par réglage ----
    const titreSur = (g) => g === 'Bornes Wi-Fi' ? 'Bornes Wi-Fi — un réglage de chaque borne' : estSsid(g) ? 'Réseau Wi-Fi « ' + nomSsid(g) + ' »' : 'Réglage général du site UniFi — vaut pour toutes ses bornes et tous ses réseaux Wi-Fi';
    const carte = (p, cible) => {
      const k = el('section', 'wc2-reg' + (estSsid(p.groupe) ? '' : ' general'));
      const g = el('div', 'wc2-reg-g');
      g.append(el('span', 'wc2-sur', titreSur(p.groupe)), el('h4', null, 'Option « ' + p.nom + ' »'));
      if (p.quoi) g.append(el('p', 'wc2-quoi', p.quoi.charAt(0).toUpperCase() + p.quoi.slice(1) + '.'));
      const ou = estSsid(p.groupe) ? 'UniFi Network › Settings › WiFi › ' + nomSsid(p.groupe) + (p.ou ? ' › ' + p.ou : '') : (p.ou ? 'UniFi Network › ' + p.ou : '');
      if (ou) { const o = el('p', 'wc2-ou'); o.append(el('b', null, 'Où : '), document.createTextNode(ou)); g.append(o); }
      const a = el('div', 'wc2-att');
      const uB = p.unite === 'borne', compte = (n) => uB ? pl(n, 'borne', 'bornes') : pl(n, 'site', 'sites');   // (lot 254)
      if (d.modele && !uB) {
        a.append(el('span', 'wc2-att-t', 'Attendu · site modèle ' + d.modele), el('strong', null, p.ref), el('small', null, pl(p.refSites, 'site', 'sites') + ' ainsi'));
      } else {
        const id = 'wc2-' + Math.random().toString(36).slice(2, 9);
        const lt = el('label', 'wc2-att-t', 'Valeur attendue'); lt.htmlFor = id;
        const s2 = el('select'); s2.id = id;
        for (const v of (p.valeurs || [])) { const o = el('option', null, v.valeur + ' — ' + compte(v.n) + (v.valeur === p.majorite ? ' (la plus répandue)' : '')); o.value = v.valeur; s2.append(o); }
        s2.value = p.ref;
        s2.onchange = () => {
          s2.disabled = true;
          const val = s2.value === p.majorite ? '' : s2.value;
          msg = 'Valeur attendue de « ' + p.nom + ' » : ' + (val ? '« ' + val + ' »' : 'la plus répandue') + ' — calcul en cours…';
          envoyer({ attendu: { groupe: p.groupe, nom: p.nom, valeur: val } }, msg, true);
        };
        a.append(lt, s2, el('small', null, (p.source === 'choisi' ? 'votre choix · ' : 'la plus répandue · ') + compte(p.refSites) + ' ainsi'));
      }
      const hd = el('header'); hd.append(g, a); k.append(hd);
      for (const e of p.ecarts) {
        const l = el('div', 'wc2-ec');
        const v = el('div', 'wc2-ec-v'); v.append(el('strong', null, e.valeur), el('span', null, compte(uB ? e.bornes.length : e.sites.length) + ' à passer à « ' + p.ref + ' »'));
        l.append(v, uB ? pastillesBornes(e.bornes) : pastilles(e.sites)); k.append(l);
      }
      cible.append(k);
    };
    // un réseau Wi-Fi absent d'un site, ou en plus (face au site modèle)
    const cartePres = ([nom, v], cible) => {
      const k = el('section', 'wc2-reg');
      const g = el('div', 'wc2-reg-g');
      g.append(el('span', 'wc2-sur', 'Réseau Wi-Fi ' + nom), el('h4', null, 'Diffusion du réseau'));
      g.append(el('p', 'wc2-quoi', 'Le site modèle ' + (v.absent.length ? 'le diffuse : les sites ci-dessous ne le diffusent pas.' : 'ne le diffuse pas : les sites ci-dessous le diffusent en plus.')));
      const o = el('p', 'wc2-ou'); o.append(el('b', null, 'Où : '), document.createTextNode('UniFi Network › Settings › WiFi')); g.append(o);
      const a = el('div', 'wc2-att'); a.append(el('span', 'wc2-att-t', 'Attendu · site modèle ' + (d.modele || '')), el('strong', null, v.absent.length ? 'diffusé' : 'absent'));
      const hd = el('header'); hd.append(g, a); k.append(hd);
      for (const kk of ['absent', 'en plus']) {
        if (!v[kk].length) continue;
        const l = el('div', 'wc2-ec'); const vv = el('div', 'wc2-ec-v'); vv.append(el('strong', null, kk), el('span', null, pl(v[kk].length, 'site', 'sites'))); l.append(vv, pastilles(v[kk])); k.append(l);
      }
      cible.append(k);
    };
    for (const x of presHaut) cartePres(x, c);
    for (const p of haut) carte(p, c);
    if (!haut.length && !presHaut.length) c.append(el('p', 'wc2-ok-gros', '✓ Tous les sites ' + (sansBorne() ? '' : 'qui ont des bornes ') + 'sont réglés comme attendu' + (focus ? ', pour ' + noms(d.suivis) + ' et les réglages généraux.' : '.')));

    // ---- en bas : les sites conformes, la largeur réelle des bornes ----
    if (conformes.length) { const ok = el('div', 'wc2-ok'); ok.append(el('span', 'wc2-ok-i', '✓'), el('b', null, pl(conformes.length, 'site conforme', 'sites conformes') + ' : '), document.createTextNode(conformes.map(s => marque(s.desc)).join(' · '))); c.append(ok); }
    // (lot 254) le seuil de signal des bornes, sur les bandes où toutes s'accordent
    const rs = (d.rssi || []).filter(x => !x.hors);
    if (rs.length) { const ok = el('div', 'wc2-ok'); ok.append(el('span', 'wc2-ok-i', '✓'), el('b', null, 'RSSI minimal des bornes : '), document.createTextNode(rs.map(x => x.ref + ' en ' + x.bande + ' (' + pl(x.total, 'borne', 'bornes') + ')').join(' · '))); c.append(ok); }
    const lg = (d.largeurs || []).filter(x => garde(x.site));
    const hors = lg.filter(x => x.hors);
    if (lg.length && !hors.length) {
      const ok = el('div', 'wc2-ok'); ok.append(el('span', 'wc2-ok-i', '✓'), el('b', null, 'Largeur réelle des bornes : '), document.createTextNode('toutes au défaut de leur site, sur ' + pl(new Set(lg.map(x => x.site)).size, 'site', 'sites') + ' (le détail ne s’affiche qu’en cas d’écart).')); c.append(ok);
    } else if (hors.length) {
      const k = el('section', 'wc2-reg general');
      const g = el('div', 'wc2-reg-g'); g.append(el('span', 'wc2-sur', 'Bornes Wi-Fi'), el('h4', null, 'Largeur de canal réelle, face au défaut du site'), el('p', 'wc2-quoi', 'Des bornes n’utilisent pas la largeur par défaut de leur site (Default WiFi Speeds) : réglée à la main sur la borne, ou imposée par la radio.'));
      const o = el('p', 'wc2-ou'); o.append(el('b', null, 'Où : '), document.createTextNode('UniFi Network › UniFi Devices › la borne › Settings › Radios')); g.append(o);
      const hd = el('header'); hd.append(g); k.append(hd);
      const cadre = el('div', 'wc-cadre'); const tb = el('table', 'wc-table');
      const tr0 = el('tr'); for (const h of ['Site', 'Bande', 'Bornes', 'Défaut du site']) tr0.append(el('th', null, h));
      const th = el('thead'); th.append(tr0); tb.append(th);
      const tbody = el('tbody');
      for (const x of hors) {
        const tr = el('tr'); tr.append(el('td', 'wc-nom', marque(x.site)), el('td', null, x.bande), el('td', 'wc-hors', Object.entries(x.compte).map(([l, n]) => n + ' en ' + l + ' MHz').join(', ')), el('td', null, x.defaut ? x.defaut + ' MHz' : '—'));
        tbody.append(tr);
      }
      tb.append(tbody); cadre.append(tb); k.append(cadre); c.append(k);
    }
    // ---- les autres réseaux Wi-Fi, repliés quand des réseaux sont suivis ----
    if (focus && (presBas.length || bas.length)) {
      const det = el('details', 'wc-reste'); det.open = resteOuvert;
      det.addEventListener('toggle', () => { resteOuvert = det.open; });
      const sm = el('summary');
      const autres = (d.ssids || []).filter(x => !(d.suivis || []).includes(x));
      sm.append(el('strong', null, 'Autres réseaux Wi-Fi'), el('span', 'wc-reste-n', autres.join(', ') + ' — ' + pl(presBas.length + bas.length, 'réglage différent', 'réglages différents')));
      const bt = el('span', 'wc-reste-bouton'); bt.append(el('span', 'wc-reste-voir', 'Voir'), el('span', 'wc-reste-replier', 'Replier'), el('span', 'wc-reste-chev', '▾'));
      sm.append(bt);
      const rc = el('div', 'wc-reste-corps wc2-reste');
      for (const x of presBas) cartePres(x, rc);
      for (const p of bas) carte(p, rc);
      det.append(sm, rc);
      c.append(det);
    }
    c.append(el('p', 'conf-source', '° site sans borne : sa configuration n’est émise nulle part. Un réglage absent d’un réseau Wi-Fi (créé avant que l’option existe) compte pour « non ». Les chemins « Où » suivent l’interface d’UniFi Network (en anglais) ; les secrets (mots de passe, clés) ne sont jamais lus.'));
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
