/* (lot 251, 08/12/2026) LA VUE « HYPERVISEURS » D'UN DATACENTER — « tu serais me faire le schéma réseau : quel serveur est connecté
   sur quel ESXi ? comme pour le réseau mais version serveur », au style de la vue Branchements, puis « mets-le sur Phare, et
   améliore si possible ». Sur la page d'Asten Gouesnou et d'Asten Brest (le même cluster SimpliVity, vu des deux datacenters) :
   - en haut, les switchs du datacenter (ils n'annoncent ni CDP ni LLDP : le port en face des cartes est inconnu) et la
     TOLÉRANCE À LA PANNE D'UN NŒUD (la mémoire allouée aux VM allumées, face à celle d'un seul nœud) ;
   - chaque ESXi en FAÇADE : ses cartes réseau physiques (pointillés = non branchée ; barrette = les VLAN portés), ses deux
     cartes 10 Gb/s en trunk vers les switchs ; la mémoire allouée face à la sienne ;
   - sous lui, une BAIE par VLAN (SimpliVity, serveurs, DMZ), desservie par un câble et un peigne : une carte par VM ALLUMÉE
     (« ne mets pas les VM éteintes »), à l'état que Phare lui connaît EN DIRECT ; un clic ouvre sa fiche.
   Les données : /api/hyperviseurs (Hyperviseurs.ps1), un instantané du vCenter ; « Importer un export du vCenter » remplace la
   place des VM par le CSV de l'onglet « VM » du vCenter, sans toucher à l'inventaire réseau. Tout texte passe par textContent
   ou est échappé. */
(() => {
  'use strict';
  const SVG = 'http://www.w3.org/2000/svg';
  const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  // les VLAN des ESXi FMT (une teinte chacun, lisible sur les deux thèmes) ; un VLAN inconnu prend le gris
  const VLAN = { 1119: '#0f8a7e', 1118: '#c08a1e', 1521: '#7c3aed', 1522: '#a855f7', 1523: '#c084fc', 1533: '#94a3b8' };
  const BAIES = {
    svt: { t: 'SimpliVity — VLAN 1521 · 1522 · 1523', s: 'gestion, stockage, fédération entre les nœuds', c: VLAN[1521] },
    srv: { t: 'VLAN 1119 · VLAN_SERVEURS', s: '10.10.254.0/24', c: VLAN[1119] },
    dmz: { t: 'VLAN 1118 · VLAN_DMZ_WEB', s: '10.10.253.0/24', c: VLAN[1118] }
  };
  const ORDRE_BAIES = ['svt', 'srv', 'dmz'];
  // le rôle d'une VM, d'après son nom : icône, rang (pour ranger les cartes) et libellé court
  const ROLES = [
    [/^OmniStack/i, '🧊', 0, 'contrôleur SimpliVity'], [/^AD\d/i, '🏛️', 1, 'AD · DNS · DHCP'],
    [/^vcenter/i, '⚙️', 2, 'vCenter'], [/^WSUS/i, '🔄', 2, 'WSUS'], [/^MAJ-AV/i, '🛡️', 2, 'antivirus · SQL Express'],
    [/^SRV-ACCES/i, '🔑', 2, 'ADFS · NPS'], [/^LIC-BROK/i, '🎫', 2, 'licences RDS · broker'], [/^SRV-Docker/i, '🐳', 2, 'Docker · Phare'],
    [/^SRV-WIFI-UNIFI/i, '📶', 2, 'contrôleur UniFi'], [/^SRV_GLPI/i, '🎧', 2, 'GLPI'], [/^cv-proxy/i, '💾', 2, 'proxy Commvault'],
    [/^MobileIron/i, '📱', 2, 'MDM'], [/^SRV-CONSOLE/i, '🧰', 2, 'consoles'], [/^SRV-PROFIL/i, '👤', 2, 'profils VHDX'],
    [/^SRV-FICHIERS/i, '📁', 2, 'fichiers'],
    [/^RDS-CS/i, '🖥️', 3, 'RDS centre de santé'], [/^RDS/i, '🖥️', 3, 'RDS'],
    [/^FMT-REMOTE/i, '🔒', 5, 'passerelle RDS'], [/^PORTAILRH/i, '🌐', 5, 'portail RH'], [/^BREDEA-WEB/i, '🌐', 5, 'Bredea web'],
    [/^SRV-COMPTA/i, '💰', 4, 'SQL Server · compta RH'], [/^BREDEA-COMPTA/i, '💰', 4, 'Bredea compta'], [/^CHARLEMAGNE/i, '🎓', 4, 'vie scolaire · SQL'],
    [/^FOCAT/i, '⏱️', 4, 'Focat'], [/^GED/i, '📚', 4, 'GED Efalia'], [/^MAILEVA/i, '📨', 4, 'Maileva'],
    [/^SRV-INTEROP/i, '🔗', 4, 'EAI DLU · SQL Express'], [/TURBO/i, '🏦', 4, 'TurboSE']
  ];
  const role = (v) => ROLES.find(r => r[0].test(v.n)) || [null, '🖥️', 4, ''];
  const go = (s) => { const n = parseFloat(String(s || '').replace(/[^\d,.]/g, '').replace(',', '.')) || 0; return /To/i.test(s) ? n * 1024 : /Mo/i.test(s) ? n / 1024 : n; };
  const fmtGo = (n) => Math.round(n).toLocaleString('fr-FR') + ' Go';
  const date = (iso) => { const d = iso ? new Date(iso) : null; return d && !isNaN(d) ? d.toLocaleDateString('fr-FR') + ' à ' + d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : '?'; };
  const baieDe = (v) => {
    const r = [].concat(v.reseaux || []);   // (une liste, même si un ancien fichier en a fait un simple texte)
    if (v.ctrl || r.some(x => /SVT_|MGMT_SIMPLIVITY/i.test(x))) return 'svt';
    if (r.some(x => /DMZ/i.test(x)) || /^10\.10\.253\./.test(v.ip || '')) return 'dmz';
    return 'srv';
  };

  let donnees = null, modifiable = false, chargement = null, erreurLecture = '', message = '';
  let racine = null, opts = {}, signature = '';
  function charger(forcer) {
    if (chargement && !forcer) return chargement;
    chargement = fetch('/api/hyperviseurs', { cache: 'no-store' })
      .then(r => r.ok ? r.json() : Promise.reject(new Error('HTTP ' + r.status)))
      .then(j => { donnees = j.donnees || null; modifiable = !!j.modifiable; erreurLecture = ''; })
      .catch(e => { erreurLecture = 'Lecture impossible (' + e.message + ').'; })
      .finally(() => { signature = ''; dessiner(); });
    return chargement;
  }

  /* ---- l'export CSV de l'onglet « VM » du vCenter (français ou anglais) : champs entre guillemets, virgules et sauts de
     ligne dedans (l'en-tête « État de fonctionnement de VMware Tools » est coupé en deux lignes) ---- */
  function lireCsv(texte) {
    const t = String(texte).replace(/^﻿/, ''), lignes = []; let champ = '', ligne = [], guil = false;
    for (let i = 0; i < t.length; i++) {
      const c = t[i];
      if (guil) { if (c === '"') { if (t[i + 1] === '"') { champ += '"'; i++; } else guil = false; } else champ += c; continue; }
      if (c === '"') guil = true;
      else if (c === ',') { ligne.push(champ); champ = ''; }
      else if (c === '\n' || c === '\r') { if (c === '\r' && t[i + 1] === '\n') i++; ligne.push(champ); champ = ''; if (ligne.some(x => x !== '')) lignes.push(ligne); ligne = []; }
      else champ += c;
    }
    ligne.push(champ); if (ligne.some(x => x !== '')) lignes.push(ligne);
    return lignes;
  }
  const COLONNES = {
    n: ['Nom', 'Name'], etat: ['État', 'State', 'Power State'], h: ['Hôte', 'Host'], ip: ['Adresse IP', 'IP Address'], cpu: ['CPU', 'CPUs'],
    ram: ['Taille mémoire', 'Memory Size'], os: ['SE invité', 'Guest OS'], dns: ['Nom DNS', 'DNS Name'], gere: ['Géré par', 'Managed By'], svg: ['Last Backup']
  };
  function vmsDuCsv(texte) {
    const l = lireCsv(texte); if (l.length < 2) throw new Error('fichier vide');
    const tete = l[0].map(x => x.replace(/\s+/g, ' ').trim()), ix = {};
    for (const [k, noms] of Object.entries(COLONNES)) ix[k] = tete.findIndex(x => noms.includes(x));
    for (const k of ['n', 'h', 'etat']) if (ix[k] < 0) throw new Error('il manque la colonne « ' + COLONNES[k][0] + ' » (export de l’onglet « VM » du vCenter attendu)');
    const val = (r, k) => ix[k] >= 0 ? String(r[ix[k]] || '').trim() : '';
    return l.slice(1).filter(r => val(r, 'n')).map(r => ({
      n: val(r, 'n'), h: val(r, 'h'), on: /sous tension|powered on/i.test(val(r, 'etat')), ip: (val(r, 'ip').split(',')[0] || '').trim(),
      cpu: parseInt(val(r, 'cpu'), 10) || 0, ram: val(r, 'ram'), os: val(r, 'os'), dns: val(r, 'dns'), ctrl: /simplivity/i.test(val(r, 'gere')), svg: val(r, 'svg')
    }));
  }
  function importer(fichier) {
    message = 'Lecture de « ' + fichier.name + ' »…'; signature = ''; dessiner();
    fichier.text().then(t => {
      const vms = vmsDuCsv(t);
      return fetch('/api/hyperviseurs', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ vms }) })
        .then(r => r.json().then(j => ({ r, j })));
    }).then(({ r, j }) => {
      if (!r.ok || !j.ok) throw new Error(j && j.erreur ? j.erreur : 'HTTP ' + r.status);
      donnees = j.donnees; message = 'Export importé : ' + j.donnees.vms.length + ' VM, dont ' + j.donnees.vms.filter(v => v.on).length + ' allumées.';
    }).catch(e => { message = 'Import refusé : ' + e.message; })
      .finally(() => { signature = ''; dessiner(); });
  }

  /* ---- le dessin ---- */
  const CW = 200, CH = 60, GUT = 52, COLW = CW + 18, ECART = 60, MARGE = 24;
  // 4 colonnes de cartes par ESXi (la forme du schéma validé) ; le zoom et le déplacement font le reste
  const largeurPour = (cols, nb) => MARGE * 2 + (GUT + cols * COLW) * nb + ECART * Math.max(0, nb - 1);
  function dessiner() {
    if (!racine || !racine.isConnected) return;
    const etatDe = opts.etat || (() => null);
    const vmsOn = donnees ? (donnees.vms || []).filter(v => v.on) : [];
    // l'état de chaque VM selon Phare (en direct), et l'adresse que Phare lui connaît quand le vCenter n'en donne pas
    const etats = new Map(vmsOn.map(v => [v.n, etatDe(v.ip, v.n)]));
    const COLS = 4, HOTE_W = GUT + COLS * COLW;
    const sig = JSON.stringify([donnees && donnees.placementLe, donnees && (donnees.vms || []).length, [...etats], message, erreurLecture, modifiable]);
    const toileAv = racine.querySelector('.hv-toile');
    if (sig === signature && toileAv) { dimensionner(); revenir(); return; }
    signature = sig;
    racine.replaceChildren();
    const barre = document.createElement('div'); barre.className = 'hv-barre'; racine.append(barre);
    if (!donnees) {
      const p = document.createElement('p'); p.className = 'hv-vide';
      p.textContent = erreurLecture || (chargement ? 'Lecture de l’inventaire du vCenter…' : 'Aucun inventaire du vCenter pour l’instant.');
      racine.append(p); if (modifiable) barre.append(boutonImport()); return;
    }
    const info = document.createElement('div'); info.className = 'hv-info';
    const vc = donnees.vcenter || {};
    info.innerHTML = `<b>Cluster SIMPLIVITY</b> · vCenter ${esc(vc.nom || '')} ${esc(vc.ip ? '(' + vc.ip + ')' : '')} · le même cluster sert les deux datacenters`
      + `<br><span>Réseau des ESXi lu dans le vCenter le ${esc(date(donnees.reseauLe))} · place des VM : ${esc(date(donnees.placementLe))} (${esc(donnees.placementSource || '')})</span>`;
    barre.append(info);
    // la tolérance à la panne d'un nœud : la mémoire allouée à toutes les VM allumées, face à celle d'un seul nœud
    const hotesT = donnees.hotes || [], ramOn = vmsOn.reduce((s, v) => s + go(v.ram), 0), ramNoeud = Math.min(...hotesT.map(h => h.ramGo || 0));
    if (hotesT.length > 1 && ramNoeud > 0) {
      const pct = Math.round(ramOn / ramNoeud * 100), tient = ramOn <= ramNoeud * 0.95;
      const t = document.createElement('div'); t.className = 'hv-carte hv-tol' + (tient ? '' : ' hv-tol-ko');
      t.innerHTML = `<span class="hv-ic">${tient ? '🛟' : '⚠️'}</span><div class="hv-tx"><b>Si un nœud tombe</b><span>l’autre porte ${fmtGo(ramOn)} sur ${fmtGo(ramNoeud)} (${pct} %) — ${tient ? 'ça tient' : 'ça ne tient pas'}</span><span class="hv-jauge"><i style="width:${Math.min(100, pct)}%"></i></span></div>`;
      t.title = 'Mémoire allouée à toutes les VM allumées du cluster, face à la mémoire physique d’un seul nœud. Les contrôleurs SimpliVity (72 Go chacun) sont comptés : celui du nœud tombé ne redémarre pas, la marge réelle est un peu plus large.';
      barre.append(t);
    }
    // (« je ne peux pas me déplacer dedans comme les autres sites ») le zoom et la toile de la vue Branchements : − / % / + /
    // Ajuster, glisser pour se déplacer, molette pour zoomer, flèches et + / − au clavier, le cadre étiré par son coin
    const actions = document.createElement('div'); actions.className = 'hv-actions';
    const bouton = (txt, titre, f) => { const x = document.createElement('button'); x.type = 'button'; x.className = 'bx-btn'; x.textContent = txt; x.title = titre; x.onclick = f; return x; };
    const gZoom = document.createElement('div'); gZoom.className = 'bx-groupe';
    const zTxt = document.createElement('span'); zTxt.className = 'bx-zoom hv-zoom'; zTxt.textContent = Math.round((st.zoom || 1) * 100) + ' %';
    gZoom.append(bouton('−', 'Zoom arrière', () => zoomer(st.zoom / 1.2)), zTxt, bouton('+', 'Zoom avant', () => zoomer(st.zoom * 1.2)),
      bouton('Ajuster', 'Tout le schéma dans le cadre', () => ajusterVue()));
    actions.append(gZoom); if (modifiable) actions.append(boutonImport()); barre.append(actions);
    if (message) { const m = document.createElement('p'); m.className = 'hv-msg'; m.textContent = message; racine.append(m); }

    const toile = document.createElement('div'); toile.className = 'bx-toile hv-toile'; toile.tabIndex = 0;
    toile.setAttribute('aria-label', 'Hyperviseurs du cluster : glisser pour se déplacer, molette pour zoomer');
    const dim = document.createElement('div'); dim.className = 'hv-dim';
    const plan = document.createElement('div'); plan.className = 'hv-plan';
    const svg = document.createElementNS(SVG, 'svg'); svg.setAttribute('class', 'hv-cables');
    plan.append(svg); dim.append(plan); toile.append(dim); racine.append(toile);
    brancherGestes(toile);
    const pied = document.createElement('p'); pied.className = 'hv-pied'; racine.append(pied);

    const n = (cls, html, x, y) => { const d = document.createElement('div'); d.className = cls; d.innerHTML = html; d.style.left = x + 'px'; d.style.top = y + 'px'; plan.append(d); return d; };
    const trait = (d, a) => { const p = document.createElementNS(SVG, 'path'); p.setAttribute('d', d); for (const k in a) p.setAttribute(k, a[k]); svg.append(p); return p; };
    const hotes = (donnees.hotes || []).slice().sort((a, b) => a.nom.localeCompare(b.nom, 'fr', { numeric: true }));
    const largeur = largeurPour(COLS, hotes.length);
    // le plan a sa largeur AVANT qu'on y pose quoi que ce soit : une carte à largeur libre se mesurerait repliée mot par mot
    plan.style.width = largeur + 'px'; plan.style.height = '1px';
    const tousVlans = [...new Set(hotes.flatMap(h => (h.pg || []).map(g => g.vlan)))].sort((a, b) => a - b);
    const carres = (vl) => `<span class="hv-pv">${vl.map(x => `<i style="background:${VLAN[x] || '#94a3b8'}" title="VLAN ${x}"></i>`).join('')}</span>`;

    // en haut : les switchs du datacenter, et la tolérance à la panne d'un nœud
    const sw = n('hv-n', `<div class="hv-carte hv-inconnu"><span class="hv-ic">🔀</span><div class="hv-tx"><b>Switchs du datacenter</b><span>non identifiés : ils n’annoncent ni CDP ni LLDP aux ESXi — le port en face de chaque carte est inconnu</span></div></div>`, 0, 22);
    sw.style.left = (largeur / 2 - sw.offsetWidth / 2) + 'px';
    const swX = parseFloat(sw.style.left), swBas = 22 + sw.offsetHeight, swW = sw.offsetWidth;
    let hautMax = 0, numCable = 0;
    const cachees = (donnees.vms || []).filter(v => !v.on).length;
    hotes.forEach((H, hi) => {
      const X0 = MARGE + hi * (HOTE_W + ECART);
      const L = vmsOn.filter(v => v.h === H.nom || v.h === H.nom.replace(/\.fmt\.local$/i, ''));
      const ramH = L.reduce((s, v) => s + go(v.ram), 0), cpuH = L.reduce((s, v) => s + (v.cpu || 0), 0);
      const gestion = ((H.vmk || []).find(k => k.d === 'vmk0') || {}).ip || '';
      const actives = (H.pnic || []).filter(p => p.mb > 0), libres = (H.pnic || []).filter(p => !p.mb);
      const yF = 205;
      const pctH = H.ramGo ? Math.round(ramH / H.ramGo * 100) : 0;
      const fac = n('hv-n', `<div class="hv-facade"><div class="hv-tete"><span class="hv-pastille hv-ok"></span><span class="hv-nom">${esc(H.nom)}</span>`
        + `<span class="hv-sous">${esc(H.modele || '')} · ${H.coeurs || '?'} cœurs · ${esc((H.esxi || '').replace('VMware ', '').replace(/ build-\d+/, ''))} · gestion ${esc(gestion)}</span></div>`
        + `<div class="hv-ligne-ports"><div class="hv-ports">${(H.pnic || []).map(p => p.mb
          ? `<span class="hv-port" title="${esc(p.d + ' · ' + p.mac + ' · ' + p.pilote + ' · ' + p.mb / 1000 + ' Gb/s')}">${esc(p.d.replace('vmnic', ''))}<span class="hv-etq">${tousVlans.map(x => `<i style="background:${VLAN[x] || '#94a3b8'}"></i>`).join('')}</span></span>`
          : `<span class="hv-port hv-eteint" title="${esc(p.d + ' · ' + p.mac + ' · ' + p.pilote + ' · non branchée')}">${esc(p.d.replace('vmnic', ''))}</span>`).join('')}</div>`
        + `<div class="hv-ports-tx">${libres.length ? `<b>${esc(libres.map(p => p.d).join(', '))}</b> : non branchées<br>` : ''}<b>${esc(actives.map(p => p.d).join(' + '))}</b> : ${actives.length ? actives[0].mb / 1000 : '?'} Gb/s → vSwitch0, tous les VLAN</div></div>`
        + `<div class="hv-mem"><span>${L.length} VM · ${cpuH} vCPU · mémoire allouée ${fmtGo(ramH)} sur ${fmtGo(H.ramGo || 0)}</span><span class="hv-jauge"><i style="width:${Math.min(100, pctH)}%"></i></span></div></div>`, 0, yF);
      fac.style.left = (X0 + HOTE_W / 2 - fac.offsetWidth / 2) + 'px';
      const fx = parseFloat(fac.style.left), fBas = yF + fac.offsetHeight;
      const ports = fac.querySelectorAll('.hv-port');
      // les cartes actives montent en trunk vers les switchs ; une pastille pour elles deux (l'équipe du vSwitch0)
      const xsT = [], numsT = []; let ymT = 1e9;
      (H.pnic || []).forEach((p, i) => {
        if (!p.mb) return;
        numCable++;
        const pt = ports[i], px = fx + pt.offsetLeft + pt.offsetWidth / 2, py = yF + pt.offsetTop;
        const k = numCable - 1, tx = swX + swW * (0.2 + 0.6 * k / Math.max(1, hotes.length * 2 - 1)), ymid = swBas + 26 + (k % 2) * 12;
        const d = `M${px} ${py} V${ymid} H${tx} V${swBas}`;
        trait(d, { class: 'hv-rocade' }); trait(d, { class: 'hv-rocade-fil' });
        xsT.push(px); numsT.push(numCable); ymT = Math.min(ymT, ymid);
      });
      if (xsT.length) n('hv-pc', `<span class="hv-rond" style="--rc:var(--hv-rocade)">${numsT.join(' · ')}</span>${xsT.length} × ${actives[0].mb / 1000} Gb/s <span class="hv-trunk">trunk</span>${carres(tousVlans)}`,
        (Math.min(...xsT) + Math.max(...xsT)) / 2, (ymT + yF) / 2);
      // une baie par VLAN, un câble par baie depuis le vSwitch0, un peigne vers chaque carte
      const vmk = (H.vmk || []).map(k => ({ vmk: true, n: k.d === 'vmk0' ? 'vmk0 · gestion ESXi' : k.d + ' · stockage SimpliVity', ip: k.ip, pg: k.pg }));
      const groupes = ORDRE_BAIES.map(b => [b, [...L.filter(v => baieDe(v) === b)
        .sort((a, c) => (c.ctrl - a.ctrl) || (role(a)[2] - role(c)[2]) || a.n.localeCompare(c.n, 'fr', { numeric: true })), ...(b === 'svt' ? vmk : [])]]);
      const yBande = fBas + 14;
      let y = yBande + ORDRE_BAIES.length * 7 + 22;
      const pos = new Map();
      groupes.forEach(([b, g], fi) => {
        if (!g.length) return;
        const B = BAIES[b], lignes = Math.ceil(g.length / COLS), hB = 34 + lignes * (CH + 16) + 4;
        const ba = n('hv-baie', `<div class="hv-baie-tete" style="color:${B.c}">${esc(B.t)}<small>${esc(B.s)} · ${g.filter(v => !v.vmk).length} VM</small></div>`, X0, y);
        ba.style.width = HOTE_W + 'px'; ba.style.height = hB + 'px'; ba.firstElementChild.title = B.t + ' — ' + B.s;
        g.forEach((v, k) => {
          const cx = X0 + GUT + (k % COLS) * COLW, cy = y + 34 + Math.floor(k / COLS) * (CH + 16);
          if (v.vmk) n('hv-n', `<div class="hv-carte hv-vmk" title="${esc(v.n + ' — ' + v.pg)}"><span class="hv-ic">🔌</span><div class="hv-tx"><b>${esc(v.n)}</b><span>${esc(v.ip)} · ${esc(v.pg)}</span><em>interface VMkernel</em></div><span class="hv-pastille hv-ok"></span></div>`, cx, cy);
          else {
            const r = role(v), e = etats.get(v.n), ip = v.ip || (e && e.ip) || '';
            const cls = v.ctrl ? 'ok' : !e ? 'inconnu' : e.etat;
            const al = e ? (e.alertes || []) : [];
            const l2 = al.length && (cls === 'alerte' || cls === 'critique') ? `<em class="hv-al-${cls}">⚠ ${esc(al[0].t)}</em>`
              : cls === 'critique' || cls === 'muet' ? `<em class="hv-al-critique">ne répond pas</em>` : `<em>${v.cpu} vCPU · ${esc(v.ram)}</em>`;
            const bulle = [v.n, (v.cpu + ' vCPU · ' + v.ram), [].concat(v.reseaux || []).join(', '), (v.os || ''), !e && !v.ctrl ? 'pas suivie par Phare' : '', ...al.map(a => a.t)].filter(Boolean).join('\n');
            const c = n('hv-n', `<div class="hv-carte${e && opts.ouvrir ? ' hv-cliquable' : ''}"><span class="hv-ic">${r[1]}</span><div class="hv-tx"><b>${esc(v.n)}</b><span>${esc(ip || '—')}${r[3] ? ' · ' + esc(r[3]) : ''}</span>${l2}</div><span class="hv-pastille hv-${cls}"></span></div>`, cx, cy);
            c.title = bulle;
            if (e && e.ip && opts.ouvrir) c.firstElementChild.onclick = () => opts.ouvrir(e.ip);
          }
          pos.set(v, { x: cx, y: cy });
        });
        const a = ports[(H.pnic || []).findIndex(p => p.mb)] || ports[0];
        const sx = fx + (a ? a.offsetLeft + a.offsetWidth : 0) + 2 + (fi - 1) * 8, laneY = yBande + fi * 7, xl = X0 + 12 + fi * 7;
        const rangs = {}; g.forEach(v => { const q = pos.get(v); (rangs[q.y] = rangs[q.y] || []).push(q); });
        const ys = Object.keys(rangs).map(Number).sort((p, q) => p - q);
        trait(`M${sx} ${fBas} V${laneY} H${xl} V${ys[ys.length - 1] - 8}`, { stroke: B.c, 'stroke-width': 3.5, fill: 'none', 'stroke-linejoin': 'round' });
        for (const ry of ys) {
          const xs = rangs[ry].map(q => q.x + CW / 2);
          trait(`M${xl} ${ry - 8} H${Math.max(...xs)}`, { stroke: B.c, 'stroke-width': 2, fill: 'none' });
          for (const x of xs) trait(`M${x} ${ry - 8} V${ry}`, { stroke: B.c, 'stroke-width': 2, fill: 'none' });
        }
        y += hB + 18;
      });
      hautMax = Math.max(hautMax, y);
    });
    const ailleurs = vmsOn.filter(v => !hotes.some(h => v.h === h.nom || v.h === h.nom.replace(/\.fmt\.local$/i, '')));
    plan.style.width = largeur + 'px'; plan.style.height = (hautMax + 10) + 'px';
    svg.setAttribute('width', largeur); svg.setAttribute('height', hautMax + 10);
    plan.dataset.l = largeur; plan.dataset.h = hautMax + 10;
    // les groupes de ports qui ne servent à rien (ni VM allumée, ni VMkernel)
    const servis = new Set([...vmsOn.flatMap(v => [].concat(v.reseaux || [])), ...hotes.flatMap(h => (h.vmk || []).map(k => k.pg))]);
    const inutiles = tousVlans.filter(x => !hotes.some(h => (h.pg || []).some(g => g.vlan === x && servis.has(g.n))));
    pied.textContent = [
      'Survol d’une carte ou d’un port : son détail ; un clic sur une VM ouvre sa fiche.',
      cachees ? cachees + ' VM éteinte' + (cachees > 1 ? 's ne sont pas montrées' : ' n’est pas montrée') + '.' : '',
      ailleurs.length ? ailleurs.length + ' VM allumée' + (ailleurs.length > 1 ? 's' : '') + ' sur un hôte inconnu de l’inventaire réseau : ' + ailleurs.map(v => v.n + ' (' + v.h + ')').join(', ') + '.' : '',
      inutiles.length ? 'Groupe' + (inutiles.length > 1 ? 's' : '') + ' de ports sans aucune VM allumée : ' + inutiles.map(x => ((hotes[0].pg || []).find(g => g.vlan === x) || { n: '?' }).n + ' (VLAN ' + x + ')').join(', ') + '.' : '',
      'Un instantané : le cluster peut déplacer des VM d’un nœud à l’autre (vMotion, HA) ; « Importer un export du vCenter » le remet à jour.'
    ].filter(Boolean).join(' ');
    // la première fois : toute la largeur du schéma (sans descendre sous 65 %), le haut en vue ; ensuite (état rafraîchi,
    // import), la vue reste où on l'avait laissée
    if (st.zoom == null) {
      st.zoom = Math.max(0.65, Math.min(1, (toile.clientWidth - 30) / largeur)); dimensionner();
      toile.scrollLeft = marge.x + (largeur * st.zoom - toile.clientWidth) / 2; toile.scrollTop = marge.y - 12; retenir();
    } else { dimensionner(); revenir(); }
  }

  /* ---- le zoom et le déplacement, comme la vue Branchements : le plan est posé dans une surface plus grande que lui (une
     demi-fenêtre de marge autour), mis à l'échelle ; la position retenue l'est en coordonnées DU PLAN ---- */
  const st = { zoom: null, vx: 0, vy: 0 }, marge = { x: 200, y: 160 };
  const lsLire = (k, d) => { try { const v = JSON.parse(localStorage.getItem(k)); return v == null ? d : v; } catch (e) { return d; } };
  const elts = () => racine ? { toile: racine.querySelector('.hv-toile'), dim: racine.querySelector('.hv-dim'), plan: racine.querySelector('.hv-plan'), txt: racine.querySelector('.hv-zoom') } : {};
  function dimensionner() {
    const { toile, dim, plan, txt } = elts(); if (!toile || !plan || !dim) return;
    const l = +plan.dataset.l || 1, h = +plan.dataset.h || 1, z = st.zoom || 1;
    // la hauteur du cadre : celle de la vue Branchements (la fenêtre moins l'en-tête, ou celle qu'on lui a donnée par son coin)
    if (!toile.dataset.h) toile.dataset.h = String(Math.round(lsLire('phare-bx-hauteur', 0) || Math.max(560, innerHeight - 190)));
    toile.style.height = toile.dataset.h + 'px';
    marge.x = Math.round(Math.max(200, toile.clientWidth * 0.5)); marge.y = Math.round(Math.max(160, toile.clientHeight * 0.5));
    dim.style.width = (l * z + 2 * marge.x) + 'px'; dim.style.height = (h * z + 2 * marge.y) + 'px';
    plan.style.left = marge.x + 'px'; plan.style.top = marge.y + 'px'; plan.style.transform = 'scale(' + z + ')';
    if (txt) txt.textContent = Math.round(z * 100) + ' %';
  }
  function retenir() { const { toile } = elts(); if (!toile || !racine.isConnected || !st.zoom) return; st.vx = (toile.scrollLeft - marge.x) / st.zoom; st.vy = (toile.scrollTop - marge.y) / st.zoom; }
  function revenir() { const { toile } = elts(); if (!toile || !st.zoom) return; toile.scrollLeft = st.vx * st.zoom + marge.x; toile.scrollTop = st.vy * st.zoom + marge.y; }
  // le point sous la souris reste sous la souris
  function zoomer(z, cx, cy) {
    const { toile } = elts(); if (!toile || !st.zoom) return;
    z = Math.min(1.6, Math.max(0.2, z));
    const r = toile.getBoundingClientRect();
    const px = cx == null ? r.width / 2 : cx - r.left, py = cy == null ? r.height / 2 : cy - r.top;
    const lx = (toile.scrollLeft + px - marge.x) / st.zoom, ly = (toile.scrollTop + py - marge.y) / st.zoom;
    st.zoom = z; dimensionner();
    toile.scrollLeft = lx * z + marge.x - px; toile.scrollTop = ly * z + marge.y - py; retenir();
  }
  function ajusterVue() {
    const { toile, plan } = elts(); if (!toile || !plan) return;
    const l = +plan.dataset.l || 1, h = +plan.dataset.h || 1;
    st.zoom = Math.min(1, (toile.clientWidth - 30) / l, (Math.max(300, toile.clientHeight) - 30) / h); dimensionner();
    toile.scrollLeft = marge.x + (l * st.zoom - toile.clientWidth) / 2; toile.scrollTop = marge.y + (h * st.zoom - toile.clientHeight) / 2; retenir();
  }
  function brancherGestes(toile) {
    let geste = null, finGlisse = 0;   // (l'heure de la fin d'un glissé : le clic qui le suit aussitôt est avalé, pas les suivants)
    toile.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || e.target.closest('button, input, label')) return;
      geste = { cx: e.clientX, cy: e.clientY, sl: toile.scrollLeft, st: toile.scrollTop, bouge: false, id: e.pointerId };
    });
    toile.addEventListener('pointermove', (e) => {
      if (!geste) return;
      const dx = e.clientX - geste.cx, dy = e.clientY - geste.cy;
      if (!geste.bouge && Math.abs(dx) + Math.abs(dy) > 4) { geste.bouge = true; toile.classList.add('bx-glisse'); try { toile.setPointerCapture(geste.id); } catch (er) { /* rien */ } }
      if (geste.bouge) { toile.scrollLeft = geste.sl - dx; toile.scrollTop = geste.st - dy; }
    });
    const lacher = () => { if (!geste) return; if (geste.bouge) finGlisse = Date.now(); geste = null; toile.classList.remove('bx-glisse'); };
    toile.addEventListener('pointerup', lacher); toile.addEventListener('pointercancel', lacher);
    // un glissé qui finit sur une VM n'ouvre pas sa fiche
    toile.addEventListener('click', (e) => { if (Date.now() - finGlisse < 300) { e.stopPropagation(); e.preventDefault(); finGlisse = 0; } }, true);
    toile.addEventListener('wheel', (e) => { if (!e.ctrlKey && !e.altKey && Math.abs(e.deltaX) > Math.abs(e.deltaY)) return; e.preventDefault(); zoomer(st.zoom * (e.deltaY < 0 ? 1.12 : 1 / 1.12), e.clientX, e.clientY); }, { passive: false });
    toile.addEventListener('scroll', retenir, { passive: true });
    toile.addEventListener('keydown', (e) => {
      const pas = 60;
      if (e.key === 'ArrowLeft') toile.scrollLeft -= pas; else if (e.key === 'ArrowRight') toile.scrollLeft += pas;
      else if (e.key === 'ArrowUp') toile.scrollTop -= pas; else if (e.key === 'ArrowDown') toile.scrollTop += pas;
      else if (e.key === '+' || e.key === '=') zoomer(st.zoom * 1.2); else if (e.key === '-') zoomer(st.zoom / 1.2); else return;
      e.preventDefault();
    });
    // le cadre étiré par son coin : sa hauteur est retenue (la même que celle des Branchements, sur ce poste)
    if (window.ResizeObserver) new ResizeObserver(() => requestAnimationFrame(() => {
      const h = toile.offsetHeight;
      if (racine.isConnected && h > 200 && toile.dataset.h && Math.abs(h - +toile.dataset.h) > 2) {
        toile.dataset.h = String(h); try { localStorage.setItem('phare-bx-hauteur', JSON.stringify(h)); } catch (er) { /* rien */ }
        dimensionner(); revenir();
      }
    })).observe(toile);
  }
  function boutonImport() {
    const lab = document.createElement('label'); lab.className = 'au-voir hv-import';
    lab.title = 'Dans le vCenter : cluster SIMPLIVITY › onglet VM › Exporter (CSV, toutes les lignes). La place des VM est remplacée ; le réseau des ESXi reste celui lu dans le vCenter.';
    lab.textContent = 'Importer un export du vCenter';
    const f = document.createElement('input'); f.type = 'file'; f.accept = '.csv,text/csv'; f.hidden = true;
    f.onchange = () => { if (f.files && f.files[0]) importer(f.files[0]); f.value = ''; };
    lab.tabIndex = 0; lab.onkeydown = (e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); f.click(); } };
    lab.append(f); return lab;
  }
  let surRedim = false;
  function vue(o) {
    opts = o || {};
    if (!racine) { racine = document.createElement('div'); racine.className = 'hv'; }
    if (!surRedim) { surRedim = true; addEventListener('resize', () => { if (racine && racine.isConnected) { dimensionner(); revenir(); } }); }
    if (!donnees && !chargement) charger();
    // dessiné une fois dans la page (les mesures en ont besoin)
    requestAnimationFrame(() => dessiner());
    return racine;
  }
  window.PhareHyperviseurs = { vue, lireCsv, vmsDuCsv };
})();
