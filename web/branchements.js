/* (lot 183, 30/11) LA VUE « BRANCHEMENTS » DU PLAN D'UN SITE — « une vue détaillée de qui est connecté où, sous cette forme »
   (sa capture de la topologie UniFi). Choisie sur maquettes : l'arbre façon UniFi (A), À CÔTÉ du plan d'origine qu'il garde —
   une bascule « Plan | Branchements » en haut du plan, retenue pour son compte (vuePrefs('plan')).
   L'ossature (routeur, switchs, bornes, et leurs ports) est celle du plan : arbreReseau (app.js) — LLDP, contrôleur UniFi,
   tables MAC, convention d'adressage. On y accroche chaque appareil sur sa prise (branchement), plusieurs appareils sur une même
   prise regroupés (un petit switch ou une borne non lue derrière), et chaque client Wi-Fi sous sa borne, avec son SSID, son
   signal et son débit (contrôleur UniFi, toutes les 2 min). La toile se déplace à la souris et se zoome à la molette ; un switch,
   une borne ou un groupe se replie d'un clic ; un appareil ouvre sa fiche. Tout texte venu du réseau passe par textContent. */
(() => {
  'use strict';
  const el = (t, c, txt) => { const e = document.createElement(t); if (c) e.className = c; if (txt != null) e.textContent = txt; return e; };
  const ICO = { 'Routeur': '⇆', 'Equipement reseau': '🔀', 'Borne Wi-Fi': '📶', 'Poste Windows': '💻', 'Machine Windows': '💻', 'Serveur Windows': '🗄️',
    'Imprimante': '🖨️', 'Appel malade': '🔔', 'Serveur telephonie': '☎️', 'Telephone IP': '📞', 'Hote Linux / SSH': '🐧', 'Onduleur': '🔋',
    'Televiseur': '📺', 'Affichage dynamique': '🖥️', 'Automate GTC': '🌡️', 'Camera': '📷', 'NAS': '🗄️' };
  const frais = (vu) => { const t = Date.parse(vu || ''); return !isNaN(t) && Date.now() - t < 10 * 60000; };
  const fr1 = (x) => (Math.round(x * 10) / 10).toLocaleString('fr-FR');
  const debit = (kb) => kb >= 1000 ? fr1(kb / 1000) + ' Mb/s' : Math.round(kb) + ' kb/s';
  const vitesse = (v) => !v ? '' : v >= 1000 ? fr1(v / 1000) + ' Gb/s' : v + ' Mb/s';
  const sig = (s) => s == null ? '' : (s >= -67 ? 'bon' : s >= -75 ? 'moyen' : 'faible');
  const numPort = (p) => { const n = parseInt(String(p).replace(/^\D+/, ''), 10); return isNaN(n) ? 9999 : n; };
  const nomDe = (m) => {
    if (m.pseudo) return m.nom || 'Switch non identifié';
    if (m.nom) return typeof nomCourt === 'function' ? nomCourt(m) : String(m.nom).split('.')[0];   // eslint-disable-line no-undef
    const q = m.mac ? '…' + String(m.mac).slice(-5) : '';
    if (m.fabricant) return String(m.fabricant).split(/[ ,]/)[0] + (q ? ' ' + q : '');
    return q ? 'appareil ' + q : m.ip;
  };
  const etatDe = (m) => { try { return typeof etatPlan === 'function' ? etatPlan(m) : (m.etat === 'ok' ? 'ok' : 'inconnu'); } catch (e) { return 'inconnu'; } };   // eslint-disable-line no-undef
  // le débit qu'on montre : client Wi-Fi (vu par sa borne), client filaire (vu par le switch UniFi), appareil UniFi (son câble montant)
  const debitDe = (m) => {
    if (m.wifi && frais(m.wifi.vu) && (m.wifi.bas != null || m.wifi.haut != null)) return [m.wifi.bas || 0, m.wifi.haut || 0];
    if (m.debit && frais(m.debit.vu)) return [m.debit.bas || 0, m.debit.haut || 0];
    if (m.unifi && frais(m.unifi.vu) && (m.unifi.uplinkBas != null || m.unifi.uplinkHaut != null)) return [m.unifi.uplinkBas || 0, m.unifi.uplinkHaut || 0];
    return null;
  };

  // ------------------------------------------------------------------------------------------------- le modèle ---
  function modele(s, eqs, tous, details) {
    const numIp = (ip) => String(ip).split('.').reduce((a, b) => a * 256 + (+b || 0), 0);
    const routeurs = eqs.filter(m => m.type === 'Routeur').sort((a, b) => numIp(a.ip) - numIp(b.ip));
    const commut = eqs.filter(m => m.type === 'Equipement reseau')
      .sort((a, b) => (b.roleReseau === 'maitre') - (a.roleReseau === 'maitre') || (!!a.unifi - !!b.unifi) || numIp(a.ip) - numIp(b.ip));
    const bornes = eqs.filter(m => m.type === 'Borne Wi-Fi');
    const A = arbreReseau(routeurs, commut, bornes, details, eqs);   // eslint-disable-line no-undef
    const infra = new Set([...routeurs, ...commut, ...bornes].map(m => m.ip));
    // la prise d'un switch qui mène à un autre switch connu : ce que le contrôleur UniFi y place est DERRIÈRE ce switch (lot 103)
    const prisesVers = new Map();
    for (const [a, bs] of A.enfants) for (const b of bs) {
      const p = A.portDe.get(a + '>' + b), mb = A.parIp.get(b);
      if (p && mb && mb.type === 'Equipement reseau') prisesVers.set(a + '|' + String(p).replace(/^port\s*/i, ''), b);
    }
    // les clients Wi-Fi des bornes du site (leur adresse peut être sur un autre réseau : le Wi-Fi des usagers…)
    const bornesIps = new Set(bornes.map(b => b.ip)), clients = new Map(), pris = new Set();
    for (const m of (tous || [])) {
      if (!m.wifi || !bornesIps.has(m.wifi.borneIp) || infra.has(m.ip) || pris.has(m.ip)) continue;
      pris.add(m.ip);
      if (!clients.has(m.wifi.borneIp)) clients.set(m.wifi.borneIp, []);
      clients.get(m.wifi.borneIp).push(m);
    }
    for (const l of clients.values()) l.sort((a, b) => (b.wifi.signal == null ? -999 : b.wifi.signal) - (a.wifi.signal == null ? -999 : a.wifi.signal));
    // les appareils filaires, sur leur prise ; plusieurs sur une même prise = un groupe
    const prises = new Map(), sans = [];
    for (const m of eqs) {
      if (infra.has(m.ip) || pris.has(m.ip)) continue;
      const b = m.branchement;
      if (!b || !b.switchIp || !A.parIp.has(b.switchIp)) { sans.push(m); continue; }
      let parent = b.switchIp, port = String(b.port || '?');
      const der = prisesVers.get(parent + '|' + port);
      if (der && b.source === 'unifi') { parent = der; port = '?'; }
      const k = parent + '|' + (port === '?' ? '?' + m.ip : port);
      if (!prises.has(k)) prises.set(k, { parent, port, items: [] });
      prises.get(k).items.push(m);
    }
    const appareils = new Map();
    for (const x of prises.values()) {
      if (!appareils.has(x.parent)) appareils.set(x.parent, []);
      if (x.items.length > 1) appareils.get(x.parent).push({ cle: 'g:' + x.parent + '|' + x.port, groupe: x.items, port: x.port });
      else appareils.get(x.parent).push({ cle: x.items[0].ip, m: x.items[0], port: x.port });
    }
    const placesInfra = new Set(); for (const bs of A.enfants.values()) for (const b of bs) placesInfra.add(b);
    return { A, routeurs, clients, appareils, sans: [...A.inconnus.filter(m => !placesInfra.has(m.ip)), ...sans] };
  }

  // les enfants d'un nœud : switchs et bornes de l'ossature, appareils sur leur prise, clients Wi-Fi ; dans l'ordre des ports
  function enfantsDe(M, cle) {
    const out = [];
    for (const ip of (M.A.enfants.get(cle) || [])) {
      const m = M.A.parIp.get(ip); if (!m) continue;
      const p = M.A.portDe.get(cle + '>' + ip);
      out.push({ cle: ip, m, port: p ? String(p).replace(/^port\s*/i, '') : (cle === 'R' ? '' : '?'), estime: M.A.estime.has(ip) });
    }
    for (const x of (M.appareils.get(cle) || [])) out.push(x);
    out.sort((a, b) => numPort(a.port) - numPort(b.port));
    for (const k of (M.clients.get(cle) || [])) out.push({ cle: k.ip, m: k, wifi: true });
    return out;
  }
  const compter = (M, cle) => { let n = 0; for (const x of enfantsDe(M, cle)) n += x.groupe ? x.groupe.length : 1 + (x.m && !x.wifi ? compter(M, x.cle) : 0); return n; };

  // ------------------------------------------------------------------------------------------------- le dessin ---
  const etats = new Map();          // par site : { zoom, x, y, replies, place }
  let dernier = { cle: '', sig: '', el: null };

  function carte(x, st) {
    const m = x.m;
    const n = el('div', 'bc-n'); n.dataset.cle = x.cle;
    if (x.groupe) {
      n.classList.add('bc-groupe');
      n.append(el('span', 'bc-lien', 'port ' + x.port), el('span', 'bc-ic', '⋯'), el('span', 'bc-nom', x.groupe.length + ' appareils'), el('span', 'bc-sous', 'sur la même prise'));
      n.title = 'Plusieurs appareils sur le port ' + x.port + ' : un petit switch ou une borne que Phare ne lit pas est derrière.\n' + x.groupe.map(nomDe).join(', ');
      return n;
    }
    if (x.cle === 'sans') {
      n.classList.add('bc-sans');
      n.append(el('span', 'bc-ic', '?'), el('span', 'bc-nom', 'Sans port connu'), el('span', 'bc-sous', st.nSans + ' appareils'));
      n.title = 'Ce que Phare ne sait pas encore placer sur une prise : bornes et switchs non reliés, appareils jamais vus dans une table MAC.';
      return n;
    }
    n.dataset.t = m.type || ''; n.dataset.etat = etatDe(m);
    if (m.pseudo) n.dataset.pseudo = '1';
    // l'étiquette du lien : la prise, le réseau Wi-Fi, ou ce que l'on suppose
    let lien = '';
    if (x.wifi) lien = m.wifi.ssid || m.wifi.reseau || 'Wi-Fi';
    else if (x.estime) lien = 'd’après l’adressage';
    else if (x.port === '?') lien = 'port ?';
    else if (x.port) lien = 'port ' + x.port;
    if (lien) { const l = el('span', 'bc-lien' + (x.wifi ? ' bc-wifi' : '') + (x.estime || x.port === '?' ? ' bc-incertain' : ''), lien); n.append(l); }
    n.append(el('span', 'bc-ic', ICO[m.type] || (x.wifi ? '📱' : '•')));
    n.append(el('span', 'bc-nom', nomDe(m)));
    let sous = '';
    if (x.wifi) sous = [m.wifi.bande, m.wifi.signal != null ? m.wifi.signal + ' dBm' : ''].filter(Boolean).join(' · ');
    else if (m.pseudo) sous = m.mac ? String(m.mac) : '';
    else sous = [m.ip, m.branchement && m.branchement.vitesse && !m.unifi ? vitesse(m.branchement.vitesse) : (m.unifi && m.unifi.uplinkVitesse ? vitesse(m.unifi.uplinkVitesse) : '')].filter(Boolean).join(' · ');
    const so = el('span', 'bc-sous', sous); if (x.wifi) so.dataset.sig = sig(m.wifi.signal); n.append(so);
    const d = debitDe(m);
    if (d) { const r = el('span', 'bc-debit'); r.append(el('span', 'bc-bas', '↓ ' + debit(d[0])), el('span', 'bc-haut', '↑ ' + debit(d[1]))); n.append(r); }
    // la bulle : tout ce que Phare sait de ce branchement
    const t = [nomDe(m) + (m.type ? ' — ' + m.type : ''), m.ip && !m.pseudo ? 'Adresse : ' + m.ip : '', m.mac ? 'MAC : ' + m.mac : ''];
    if (x.wifi) t.push('Wi-Fi : ' + [m.wifi.ssid, m.wifi.bande, m.wifi.signal != null ? m.wifi.signal + ' dBm' : '', m.wifi.reseau].filter(Boolean).join(' · ') + ' — borne ' + (m.wifi.borne || m.wifi.borneIp));
    else if (x.estime) t.push('Lien supposé d’après la convention d’adressage (aucune lecture ne le confirme)');
    else if (x.port === '?') t.push('Port inconnu : le contrôleur UniFi le voit derrière ce switch, sans en connaître la prise');
    else if (x.port) t.push('Branché sur le port ' + x.port + (m.branchement && m.branchement.vitesse ? ' à ' + vitesse(m.branchement.vitesse) : ''));
    if (d) t.push('Débit : ↓ ' + debit(d[0]) + ' reçu, ↑ ' + debit(d[1]) + ' envoyé (contrôleur UniFi)');
    // (lot 200) la version SNMP employée par Phare (app.js : snmpDe)
    if (!m.pseudo && typeof snmpDe === 'function') { const sB = snmpDe(m); if (sB) t.push(snmpLong(sB)); }   // eslint-disable-line no-undef
    if (!m.pseudo) t.push('Clic : ouvrir sa fiche');
    n.title = t.filter(Boolean).join('\n');
    return n;
  }

  function arbreDom(M, st) {
    const ta = el('div', 'bc-arbre'); ta.style.zoom = String(st.zoom);
    const branche = (x, prof) => {
      const li = el('li'); if (x.estime || x.port === '?') li.className = 'bc-li-incertain';
      const c = carte(x, st); li.append(c);
      const es = x.groupe ? x.groupe.map(m => ({ cle: m.ip, m, port: '' })) : (x.cle === 'sans' ? M.sans.map(m => ({ cle: m.ip, m, port: '' })) : (x.m && !x.wifi ? enfantsDe(M, x.cle) : []));
      if (es.length && prof < 12) {
        const replie = st.replies.has(x.cle);
        const tg = el('button', 'bc-tog', (replie ? '▸ ' : '▾ ') + (x.groupe ? es.length : (x.cle === 'sans' ? es.length : compter(M, x.cle))));
        tg.type = 'button'; tg.dataset.cle = x.cle; tg.title = replie ? 'Déplier' : 'Replier'; tg.setAttribute('aria-expanded', replie ? 'false' : 'true');
        c.append(tg);
        if (!replie) { const ul = el('ul'); for (const e of es) ul.append(branche(e, prof + 1)); li.append(ul); }
      }
      return li;
    };
    const ul0 = el('ul', 'bc-racines'); const li0 = el('li');
    const r = M.routeurs[0];
    const cr = r ? carte({ cle: r.ip, m: r, port: '' }, st) : (() => { const n = el('div', 'bc-n bc-sans'); n.append(el('span', 'bc-ic', '⇆'), el('span', 'bc-nom', 'Routeur du site'), el('span', 'bc-sous', 'non identifié')); return n; })();
    cr.dataset.cle = 'R'; cr.classList.add('bc-racine');
    li0.append(cr);
    const es = enfantsDe(M, 'R');
    if (es.length) { const ul = el('ul'); for (const e of es) ul.append(branche(e, 1)); li0.append(ul); }
    ul0.append(li0);
    if (M.sans.length) { const li = branche({ cle: 'sans' }, 1); li.classList.add('bc-li-sans'); ul0.append(li); }
    ta.append(ul0);
    return ta;
  }

  // une empreinte de ce qui se dessine : l'arbre n'est refait que si elle change (le plan se redessine à chaque état)
  function empreinte(s, eqs, tous, details) {
    const b = [];
    for (const m of eqs) b.push(m.ip, m.etat, m.niveau || '', m.nom || '', m.branchement ? m.branchement.switchIp + ':' + m.branchement.port : '', m.debit ? m.debit.bas + '/' + m.debit.haut : '', m.unifi ? (m.unifi.uplinkMac || '') + (m.unifi.uplinkBas || '') : '');
    for (const m of (tous || [])) if (m.wifi) b.push(m.ip, m.wifi.borneIp, m.wifi.signal, m.wifi.ssid || '', m.wifi.bas, m.wifi.haut);
    return s.cidr + '|' + (details ? details.size : 0) + '|' + b.join(',');
  }

  function vue(s, eqs, opts) {
    opts = opts || {};
    const cle = String(s.cidr || s.nom);
    const sig = empreinte(s, eqs, opts.tous, opts.details);
    if (dernier.cle === cle && dernier.sig === sig && dernier.el) return dernier.el;
    if (!etats.has(cle)) etats.set(cle, { zoom: 0.8, x: null, y: null, replies: new Set(['sans']), place: false });
    const st = etats.get(cle);
    const racine = el('section', 'bc');
    if (!eqs.length) { racine.append(el('p', 'sd-attente', 'Aucun équipement relevé sur ce site.')); dernier = { cle, sig, el: racine }; return racine; }
    const M = modele(s, eqs, opts.tous, opts.details);
    // les prises partagées repliées d'office (on les ouvre au besoin)
    if (!st.vuGroupes) { st.vuGroupes = true; for (const l of M.appareils.values()) for (const x of l) if (x.groupe) st.replies.add(x.cle); }
    st.nSans = M.sans.length;
    const nCl = [...M.clients.values()].reduce((a, l) => a + l.length, 0);
    // la barre
    const barre = el('div', 'bc-barre');
    const b = (txt, titre, f) => { const x = el('button', 'bc-btn', txt); x.type = 'button'; x.title = titre; x.onclick = f; barre.append(x); return x; };
    const toile = el('div', 'bc-toile'); toile.tabIndex = 0; toile.setAttribute('aria-label', 'Branchements du site : glisser pour se déplacer, molette pour zoomer');
    let ta = arbreDom(M, st); toile.append(ta);
    const zoomTxt = el('span', 'bc-zoom', Math.round(st.zoom * 100) + ' %');
    const zoomer = (z, cx, cy) => {
      z = Math.min(1.6, Math.max(0.3, z));
      const r = toile.getBoundingClientRect();
      const px = cx == null ? r.width / 2 : cx - r.left, py = cy == null ? r.height / 2 : cy - r.top;
      const f = z / st.zoom;
      const sx = (toile.scrollLeft + px) * f - px, sy = (toile.scrollTop + py) * f - py;
      st.zoom = z; ta.style.zoom = String(z); zoomTxt.textContent = Math.round(z * 100) + ' %';
      toile.scrollLeft = sx; toile.scrollTop = sy;
    };
    const recentrer = () => {
      const n = toile.querySelector('.bc-racine'); if (!n) return;
      const r = toile.getBoundingClientRect(), rn = n.getBoundingClientRect();
      toile.scrollLeft += (rn.left + rn.width / 2) - (r.left + r.width / 2); toile.scrollTop = 0;
    };
    const redessiner = () => { const x = toile.scrollLeft, y = toile.scrollTop; const nv = arbreDom(M, st); ta.replaceWith(nv); ta = nv; toile.scrollLeft = x; toile.scrollTop = y; };
    b('−', 'Zoom arrière', () => zoomer(st.zoom / 1.2)); barre.append(zoomTxt); b('+', 'Zoom avant', () => zoomer(st.zoom * 1.2));
    b('100 %', 'Taille réelle', () => zoomer(1)); b('Recentrer', 'Revenir au routeur', recentrer);
    b('Tout déplier', 'Ouvrir tous les switchs, bornes et prises partagées', () => { st.replies.clear(); redessiner(); });
    b('Replier les clients Wi-Fi', 'Replier chaque borne sur ses clients', () => { for (const k of M.clients.keys()) st.replies.add(k); redessiner(); });
    const res = el('span', 'bc-resume', (eqs.length - M.sans.length) + ' appareils placés' + (nCl ? ', ' + nCl + ' clients Wi-Fi' : '') + (M.sans.length ? ' · ' + M.sans.length + ' sans port connu' : ''));
    barre.append(res);
    racine.append(barre, toile);
    racine.append(el('p', 'bc-aide', 'Glisser pour se déplacer · molette pour zoomer · ▾ replie un switch, une borne ou une prise partagée · un clic sur un appareil ouvre sa fiche. Débits lus au contrôleur UniFi (↓ reçu, ↑ envoyé), toutes les 2 minutes ; « port ? » : vu derrière ce switch par le contrôleur, prise inconnue.'));
    // les gestes : déplacer, zoomer, replier, ouvrir une fiche
    let glisse = null;
    toile.addEventListener('pointerdown', (e) => { if (e.button !== 0 || e.target.closest('.bc-tog')) return; glisse = { x: e.clientX, y: e.clientY, sl: toile.scrollLeft, st: toile.scrollTop, bouge: false, id: e.pointerId }; });
    toile.addEventListener('pointermove', (e) => {
      if (!glisse) return;
      const dx = e.clientX - glisse.x, dy = e.clientY - glisse.y;
      if (!glisse.bouge && Math.abs(dx) + Math.abs(dy) > 4) { glisse.bouge = true; toile.classList.add('bc-glisse'); try { toile.setPointerCapture(glisse.id); } catch (er) { /* rien */ } }
      if (glisse.bouge) { toile.scrollLeft = glisse.sl - dx; toile.scrollTop = glisse.st - dy; }
    });
    const lacher = (e) => {
      if (!glisse) return;
      const g = glisse; glisse = null; toile.classList.remove('bc-glisse');
      if (g.bouge) return;
      const n = e.target.closest && e.target.closest('.bc-n');
      if (!n || e.type !== 'pointerup') return;
      const c = n.dataset.cle;
      if (n.classList.contains('bc-groupe') || n.classList.contains('bc-sans')) { if (st.replies.has(c)) st.replies.delete(c); else st.replies.add(c); redessiner(); return; }
      if (c && c !== 'R' && !n.dataset.pseudo && typeof opts.ouvrir === 'function') opts.ouvrir(c);
      else if (c === 'R' && M.routeurs[0] && typeof opts.ouvrir === 'function') opts.ouvrir(M.routeurs[0].ip);
    };
    toile.addEventListener('pointerup', lacher); toile.addEventListener('pointercancel', lacher);
    toile.addEventListener('click', (e) => { const t = e.target.closest('.bc-tog'); if (!t) return; const c = t.dataset.cle; if (st.replies.has(c)) st.replies.delete(c); else st.replies.add(c); redessiner(); });
    toile.addEventListener('wheel', (e) => { e.preventDefault(); zoomer(st.zoom * (e.deltaY < 0 ? 1.12 : 1 / 1.12), e.clientX, e.clientY); }, { passive: false });
    toile.addEventListener('keydown', (e) => {
      const pas = 60;
      if (e.key === 'ArrowLeft') toile.scrollLeft -= pas; else if (e.key === 'ArrowRight') toile.scrollLeft += pas;
      else if (e.key === 'ArrowUp') toile.scrollTop -= pas; else if (e.key === 'ArrowDown') toile.scrollTop += pas;
      else if (e.key === '+' || e.key === '=') zoomer(st.zoom * 1.2); else if (e.key === '-') zoomer(st.zoom / 1.2); else return;
      e.preventDefault();
    });
    toile.addEventListener('scroll', () => { st.x = toile.scrollLeft; st.y = toile.scrollTop; }, { passive: true });
    // à l'arrivée dans la page : la vue d'avant (même site), sinon le routeur au centre
    requestAnimationFrame(() => {
      if (!toile.isConnected) return;
      if (st.place && st.x != null) { toile.scrollLeft = st.x; toile.scrollTop = st.y; } else { recentrer(); st.place = true; }
    });
    dernier = { cle, sig, el: racine };
    return racine;
  }

  window.PhareBranchements = { vue, modele };
})();
