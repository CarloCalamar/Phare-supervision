/* Phare — recherche globale : une palette de commandes.

   Ctrl+K, « / » (hors d'un champ de saisie) ou le bouton « Rechercher » du
   bandeau ouvrent une fenêtre qui retrouve, en quelques lettres et depuis
   n'importe quel écran, une machine, un site, une alerte ou une action.

   Pourquoi, alors que la vue Machines a déjà son filtre ? Ce filtre ne sert
   qu'une fois sur la bonne vue, et ne cherche qu'une sous-chaîne exacte :
   « Penanros » ne trouvait pas « Pénanros », « srv quimper » ne trouvait rien
   (deux mots), une adresse MAC lue sur une étiquette (10-B6-76-1A-BD-9D) ne
   ressemblait jamais à celle relevée (10:b6:76:1a:bd:9d), et une alerte ou un
   site ne se cherchaient pas du tout.

   Script classique chargé APRÈS app.js : il en partage la portée globale. Tout
   vit donc dans une fonction anonyme — une seule « const » de premier niveau
   qui reprendrait un nom de carte.js ou d'app.js empêcherait la page entière
   de démarrer. Seul window.PhareRecherche est exposé (essais, intégration). */
(function () {
  'use strict';

  /* ===================================================== globaux d'app.js ====
     Les « let » et « const » de premier niveau d'app.js se lisent d'ici par leur
     nom, mais ne sont PAS des propriétés de window. Lire un nom absent — ou en
     zone morte, si app.js s'est interrompu avant de le déclarer — lève une
     ReferenceError : chaque lecture passe donc par une fonction protégée. */
  function lireGlobal(lecteur, defaut) {
    try { const v = lecteur(); return (v === undefined || v === null) ? defaut : v; } catch (e) { return defaut; }
  }
  /* Les fonctions DÉCLARÉES d'app.js (basculerVue, ouvrirHote, chargerMachines…),
     elles, sont des propriétés de window : on les appelle par leur nom, et une
     absence ou une erreur ne casse pas la palette. */
  function appeler(nom) {
    const f = window[nom];
    if (typeof f !== 'function') return undefined;
    try { return f.apply(window, Array.prototype.slice.call(arguments, 1)); }
    catch (e) { console.error('Recherche : ' + nom + ' a échoué', e); return undefined; }
  }
  const lesMachines = () => { const m = lireGlobal(() => machinesCache, null); return Array.isArray(m) ? m : []; };
  const etatCourant = () => lireGlobal(() => dernierEtat, null);
  const GLYPHES_SECOURS = { ok: '✓', alerte: '!', critique: '✕', inconnu: '?' };
  function glyphe(n) { const g = lireGlobal(() => GLYPHE, GLYPHES_SECOURS); return g[n] || GLYPHES_SECOURS[n] || '?'; }
  function beauType(t) {
    const f = lireGlobal(() => beau, null);
    try { return f ? f(t) : t; } catch (e) { return t; }
  }
  function duree(iso) {
    const f = lireGlobal(() => DUREE, null);
    try { return (f && iso) ? f(iso) : ''; } catch (e) { return ''; }
  }
  function familleDe(type) {
    const familles = lireGlobal(() => FAMILLES, []);
    for (const f of familles) { if (f && f.types && f.types.indexOf(type) >= 0) return f.nom; }
    return '';
  }
  // (lot 152) une raison d'alerte porte parfois sa consigne (« … → corriger : … », lots 148-149) : la liste n'en montre que
  // le problème, l'aperçu montre la consigne à part
  // (lot 153) plusieurs logiciels séparés par « · » : chacun raccourci ; « ; suivies : … » part avec la consigne
  const courtRaison = (r) => String(r || '').split(' · ').map(p => p.split(' → corriger')[0].replace(/\s+—\s+pas par \S+.*$/, '').replace(/\s*;\s*suivies\s*:.*$/, '')).join(' · ');
  const consigneRaison = (r) => String(r || '').split(' · ').map(p => { const i = p.indexOf('→ corriger : '); return i < 0 ? '' : p.slice(i + 13).replace(/^./, c => c.toUpperCase()); }).filter(Boolean).join('\n');
  const TYPES_SITE_SECOURS = { datacenter: 'Datacenter', dmz: 'DMZ', serveurs: 'Serveurs', vpn: 'VPN', wifi: 'Wi-Fi', site: 'Site' };
  function typeSite(t) { const m = lireGlobal(() => NOM_TYPE, TYPES_SITE_SECOURS); return m[t] || TYPES_SITE_SECOURS[t] || t || ''; }

  /* ===================================================== normalisation =======
     Insensible à la casse ET aux accents : on décompose (NFD) puis on retire les
     diacritiques, si bien que « Pénanros », « PENANROS » et « penanros » se
     valent. Les ligatures œ/æ ne se décomposent pas : on les déplie à la main.
     La plupart des champs sont en ASCII pur : on leur épargne la décomposition,
     l'index de mille machines se construit ainsi en quelques millisecondes. */
  const DIACRITIQUES = /[̀-ͯ]/g;
  const ASCII = /^[\x00-\x7f]*$/;
  function normaliser(s) {
    const t = String(s == null ? '' : s);
    if (ASCII.test(t)) return t.toLowerCase();
    return t.normalize('NFD').replace(DIACRITIQUES, '').toLowerCase()
      .replace(/œ/g, 'oe').replace(/æ/g, 'ae').replace(/[’‘]/g, "'");
  }

  /* « de », « la », « en »… : « antenne de landivisiau » ne doit pas exiger que
     le mot « de » figure dans le nom. Ils ne sont ignorés que s'il reste un
     autre mot : chercher « de » tout seul reste possible. */
  const MOTS_VIDES = new Set(['de', 'du', 'des', 'la', 'le', 'les', 'l', 'd', 'un', 'une', 'et', 'a', 'au', 'aux', 'sur', 'dans', 'en', 'par']);
  function decouper(requete) {
    const bruts = normaliser(requete).split(/[\s,;«»"'()\[\]]+/).filter(Boolean);
    const uniques = Array.from(new Set(bruts));
    const pleins = uniques.filter(t => !MOTS_VIDES.has(t));
    return pleins.length ? pleins : uniques;
  }

  /* Nature de chaque mot tapé : un début d'adresse, une adresse complète, un
     sous-réseau, une MAC ? Un mot peut être plusieurs choses à la fois (« 2 » est
     un code de site et un morceau d'adresse) ; chaque champ prend ce qui lui va. */
  const RE_IP = /^\.?\d{1,3}(\.\d{0,3}){0,3}$/;
  const RE_IP_COMPLETE = /^\d{1,3}(\.\d{1,3}){3}$/;
  const RE_CIDR = /^(\d{1,3}(?:\.\d{1,3}){3})\/(\d{1,2})$/;
  function ipNum(ip) {
    const p = String(ip == null ? '' : ip).split('.');
    if (p.length !== 4) return null;
    let n = 0;
    for (const x of p) { if (!/^\d{1,3}$/.test(x) || +x > 255) return null; n = n * 256 + (+x); }
    return n;
  }
  // arithmétique plutôt que décalages : en JavaScript, ceux-ci passent par des
  // entiers signés de 32 bits, et 192.168.x.x y deviendrait négatif
  function dansCidr(n, base, bits) {
    if (n === null || base === null || !(bits >= 0 && bits <= 32)) return false;
    const taille = Math.pow(2, 32 - bits);
    return Math.floor(n / taille) === Math.floor(base / taille);
  }
  function analyser(t) {
    const a = { t, ip: RE_IP.test(t), ipComplete: RE_IP_COMPLETE.test(t), cidr: null, mac: null,
      num: /^\d+$/.test(t) ? parseInt(t, 10) : null, compact: t.length >= 3 && !/[\s\-_.']/.test(t) };
    const c = RE_CIDR.exec(t);
    if (c && ipNum(c[1]) !== null && +c[2] <= 32) a.cidr = { base: ipNum(c[1]), bits: +c[2] };
    if (!a.ip && !a.cidr) {
      // une MAC se tape avec ou sans séparateurs : 10:b6:76…, 10-B6-76…, 10b6.761a…,
      // 10b676… Sans séparateur, on exige six signes dont un chiffre : « cafe »
      // ou « dc01 » sont des noms, pas des morceaux de MAC.
      const hex = t.replace(/[:\-.]/g, '');
      if (/^[0-9a-f]{4,12}$/.test(hex) &&
          (/[:\-]/.test(t) || /^[0-9a-f]{4}\.[0-9a-f]/.test(t) || (hex.length >= 6 && /\d/.test(hex)))) a.mac = hex;
    }
    return a;
  }

  /* ===================================================== correspondance ======
     Barèmes : exact, préfixe, début de mot, « contient ». Un préfixe sur le nom
     ou l'adresse passe avant un simple « contient », et ce qui NOMME une machine
     passe avant ce qui la décrit (site, rôle, service…) : « srv » doit d'abord
     montrer les SRV-…, pas toutes les machines d'un site dont le nom contient srv. */
  const B_NOM = [100, 80, 60, 40];
  const B_RAISON = [70, 62, 50, 30];
  const B_ANNEXE = [35, 30, 28, 20];
  const B_DETAIL = [15, 14, 12, 8];

  const SEPARATEURS = " .-_/:()|,'+#";
  function debutDeMot(champ, i) {
    if (i === 0) return true;
    const p = champ.charAt(i - 1);
    if (SEPARATEURS.indexOf(p) >= 0) return true;
    // « PO0812 », « SW0201 » : le numéro commence là où finissent les lettres
    return /[a-z]/.test(p) && /\d/.test(champ.charAt(i));
  }
  // 4 exact · 3 préfixe · 2 début de mot · 1 contient · 0 rien
  function niveauTexte(champ, t) {
    if (!champ) return 0;
    if (champ === t) return 4;
    if (champ.startsWith(t)) return 3;
    const i = champ.indexOf(t);
    if (i < 0) return 0;
    for (let k = i; k >= 0; k = champ.indexOf(t, k + 1)) if (debutDeMot(champ, k)) return 2;
    // une lettre seule « contenue » quelque part ne veut rien dire
    return t.length >= 2 ? 1 : 0;
  }
  function scoreIp(ip, t, bonusSite) {
    if (!ip) return 0;
    if (ip === t) return 100;
    if (ip.startsWith(t)) {
      const suite = ip.charAt(t.length);
      // « 10.10.2. » ou « 10.10.2 » : l'octet est complet, c'est bien le site 2 ;
      // « 10.10.2 » trouve aussi 10.10.20 à 29, mais après
      if (t.endsWith('.') || suite === '.' || suite === '/') return bonusSite || 90;
      return 75;
    }
    // ailleurs dans l'adresse : seulement en début d'octet (« .15 », « 2.15 »)
    const u = t.charAt(0) === '.' ? t.slice(1) : t;
    if (!u) return 0;
    for (let k = ip.indexOf(u); k >= 0; k = ip.indexOf(u, k + 1)) {
      if (k > 0 && ip.charAt(k - 1) === '.') {
        const fin = ip.charAt(k + u.length);
        return (fin === '' || fin === '.' || u.endsWith('.')) ? 55 : 50;
      }
    }
    return 0;
  }
  function scoreMac(hexChamp, hexT) {
    if (!hexChamp || !hexT) return 0;
    if (hexChamp === hexT) return 95;
    if (hexChamp.startsWith(hexT)) return 70;
    return hexChamp.indexOf(hexT) >= 0 ? 50 : 0;
  }
  function scoreCidr(c, a) {
    if (a.cidr) {
      if (a.cidr.base === c.base && a.cidr.bits === c.bits) return 100;
      return (a.cidr.bits >= c.bits && dansCidr(a.cidr.base, c.base, c.bits)) ? 60 : 0;
    }
    if (!a.ip) return 0;
    if (a.ipComplete) {
      if (c.n.startsWith(a.t + '/')) return 100;
      return dansCidr(ipNum(a.t), c.base, c.bits) ? 70 : 0;   // l'adresse est DANS ce site
    }
    // Un début d'adresse qui couvre trois octets désigne un site précis : il
    // passe alors devant les machines qu'il contient (95 contre 90).
    const points = (a.t.match(/\./g) || []).length;
    return scoreIp(c.n, a.t, points >= 2 ? 95 : 90);
  }
  function scoreCode(code, a) {
    if (!code) return 0;
    if (a.t === code) return 95;
    if (a.num !== null && a.num === parseInt(code, 10)) return 95;   // « 2 » trouve le site 02
    return code.startsWith(a.t) ? 60 : 0;
  }
  function scoreJeton(entree, a) {
    let meilleur = 0, champ = null;
    for (const c of entree.champs) {
      let s = 0;
      if (c.genre === 'ip') s = a.cidr ? (dansCidr(c.num, a.cidr.base, a.cidr.bits) ? 55 : 0) : (a.ip ? scoreIp(c.n, a.t) : 0);
      else if (c.genre === 'mac') s = a.mac ? scoreMac(c.n, a.mac) : 0;
      else if (c.genre === 'cidr') s = scoreCidr(c, a);
      else if (c.genre === 'code') s = scoreCode(c.n, a);
      else {
        const nv = niveauTexte(c.n, a.t);
        if (nv) s = c.bareme[4 - nv];
        // « srvconsole » trouve SRV-CONSOLE, « wifi » trouve Wi-Fi
        else if (a.compact && c.compact) { const nc = niveauTexte(c.compact, a.t); if (nc) s = c.bareme[nc >= 3 ? 2 : 3]; }
      }
      if (s > meilleur) { meilleur = s; champ = c; }
    }
    return { s: meilleur, champ };
  }
  // TOUS les mots doivent correspondre ; le score additionne leur meilleur champ
  function filtrer(entrees, analyses) {
    const res = [];
    for (const e of entrees) {
      let total = 0; const trouves = [];
      let ok = true;
      for (const a of analyses) {
        const r = scoreJeton(e, a);
        if (!r.s) { ok = false; break; }
        total += r.s;
        if (r.champ && trouves.indexOf(r.champ) < 0) trouves.push(r.champ);
      }
      if (ok) res.push({ entree: e, score: total, trouves });
    }
    return res;
  }

  /* ===================================================== index ===============
     Reconstruit seulement quand app.js remplace l'inventaire ou l'état : il
     REMPLACE le tableau à chaque lecture (jamais en place), une comparaison
     d'identité suffit donc. */
  function ajouterChamp(liste, cle, texte, bareme) {
    if (texte === undefined || texte === null || texte === '') return;
    const t = String(texte), n = normaliser(t);
    const c = { cle, genre: 'texte', texte: t, n, bareme };
    const compact = n.replace(/[\s\-_.']/g, '');
    if (compact !== n && compact.length >= 3) c.compact = compact;
    liste.push(c);
  }
  const estIp = (s) => RE_IP_COMPLETE.test(String(s || ''));
  const courtDe = (nom) => (nom && !estIp(nom) && nom.indexOf('.') > 0) ? nom.slice(0, nom.indexOf('.')) : nom;
  function portCourt(p) { return String(p == null ? '' : p).replace(/^GigabitEthernet/i, 'Gi').replace(/^FastEthernet/i, 'Fa').replace(/^TenGigabitEthernet/i, 'Te'); }

  function etatMachine(m) {
    // mêmes niveaux que le tableau des machines et le plan (etatEquip d'app.js),
    // mais le mot dit la cause : « injoignable » plutôt qu'un « critique » muet
    const injoignable = m.etat === 'injoignable';
    if (m.niveau === 'critique') return { n: 'critique', mot: injoignable ? 'injoignable' : 'critique' };
    if (m.niveau === 'alerte') return { n: 'alerte', mot: injoignable ? 'injoignable' : 'en alerte' };
    if (m.etat === 'ok') return { n: 'ok', mot: 'en ligne' };
    if (injoignable) return { n: m.niveau === 'ok' ? 'ok' : 'critique', mot: 'injoignable' };
    return { n: 'inconnu', mot: 'état inconnu' };
  }

  function entreeMachine(m) {
    const ch = [];
    const nom = m.nom ? String(m.nom) : '';
    const court = courtDe(nom);
    const vus = new Set();
    const nommer = (cle, texte) => {
      const n = normaliser(texte);
      if (!texte || vus.has(n)) return;
      vus.add(n); ajouterChamp(ch, cle, texte, B_NOM);
    };
    // le nom court trouve le nom complet : « srv-console » → SRV-CONSOLE.FMT.local
    nommer('nom', nom); nommer('nom', court);
    nommer('doc', m.nomDocumente);
    const sn = m.snmp;
    if (sn && sn.sysName) { nommer('sysname', String(sn.sysName)); nommer('sysname', courtDe(String(sn.sysName))); }
    nommer('detecte', m.nomDetecte);
    if (m.ip) ch.push({ cle: 'ip', genre: 'ip', texte: String(m.ip), n: String(m.ip), num: ipNum(m.ip) });
    if (m.mac) ch.push({ cle: 'mac', genre: 'mac', texte: String(m.mac), n: normaliser(m.mac).replace(/[^0-9a-f]/g, '') });
    if (m.type) {
      const b = beauType(m.type);
      ajouterChamp(ch, 'type', b, B_ANNEXE);
      if (normaliser(b) !== normaliser(m.type)) ajouterChamp(ch, 'type', m.type, B_ANNEXE);
      const fam = familleDe(m.type);
      if (fam && normaliser(fam) !== normaliser(b)) ajouterChamp(ch, 'type', fam, B_ANNEXE);
    }
    if (m.site) ajouterChamp(ch, 'site', m.site, B_ANNEXE);
    for (const r of (Array.isArray(m.roles) ? m.roles : [])) ajouterChamp(ch, 'role', r, B_ANNEXE);
    if (m.systeme) ajouterChamp(ch, 'systeme', m.systeme, B_ANNEXE);
    const b = m.branchement;
    if (b && b.switch) ajouterChamp(ch, 'branche', b.switch + ' port ' + portCourt(b.port), B_ANNEXE);
    for (const s of (Array.isArray(m.services) ? m.services : [])) {
      if (s && (s.nom || s.port)) ajouterChamp(ch, 'service', s.nom ? s.nom + (s.port ? ' ' + s.port : '') : String(s.port), B_DETAIL);
    }
    const mt = m.metriques;
    if (mt && Array.isArray(mt.services)) for (const s of mt.services) if (s && s.nom) ajouterChamp(ch, 'winsvc', s.nom, B_DETAIL);
    if (m.noteDocumentee) ajouterChamp(ch, 'note', m.noteDocumentee, B_DETAIL);
    if (m.zoneDocumentee) ajouterChamp(ch, 'note', m.zoneDocumentee, B_DETAIL);
    if (m.reseau) ajouterChamp(ch, 'contexte', m.reseau, B_DETAIL);
    // l'état se cherche aussi : « injoignable penanros », « surveillée »
    ajouterChamp(ch, 'etat', etatMachine(m).mot, B_DETAIL);
    if (m.surveille) ajouterChamp(ch, 'etat', 'surveillée', B_DETAIL);
    if (m.epingle) ajouterChamp(ch, 'contexte', 'épinglée', B_DETAIL);
    if (m.silenceJusqua) ajouterChamp(ch, 'contexte', 'en silence', B_DETAIL);
    if (m.maintenance) ajouterChamp(ch, 'contexte', 'maintenance ' + m.maintenance, B_DETAIL);
    // (lot 173) la personne connectée au dernier inventaire GLPI : son identifiant retrouve son poste
    if (m.glpi && m.glpi.utilisateur) ajouterChamp(ch, 'contexte', 'utilisateur ' + m.glpi.utilisateur, B_ANNEXE);
    return { genre: 'machine', cle: 'm:' + m.ip, objet: m, champs: ch, ipNum: ipNum(m.ip), tri: normaliser(court || '') };
  }

  function entreeSite(s) {
    const ch = [];
    ajouterChamp(ch, 'nom', s.nom, B_NOM);
    const d = s.documente || null;
    if (d && d.nom && normaliser(d.nom) !== normaliser(s.nom)) ajouterChamp(ch, 'doc', d.nom, B_NOM);
    if (s.code !== undefined && s.code !== null && s.code !== '') ch.push({ cle: 'code', genre: 'code', texte: String(s.code), n: normaliser(s.code) });
    if (s.cidr) {
      const morceaux = String(s.cidr).split('/');
      const bits = morceaux.length > 1 ? parseInt(morceaux[1], 10) : 24;
      ch.push({ cle: 'cidr', genre: 'cidr', texte: String(s.cidr), n: String(s.cidr), base: ipNum(morceaux[0]), bits });
    }
    if (s.pole) ajouterChamp(ch, 'pole', s.pole, B_ANNEXE);
    const ty = typeSite(s.type);
    if (ty) ajouterChamp(ch, 'type', ty, B_ANNEXE);
    ajouterChamp(ch, 'type', 'site', B_DETAIL);
    if (s.note) ajouterChamp(ch, 'note', s.note, B_DETAIL);
    if (d && d.lien) ajouterChamp(ch, 'note', 'liaison ' + d.lien, B_DETAIL);
    // (lot 70) la téléphonie du schéma réseau : « plug » retrouve les sites sur PLUG Orange
    if (d && d.telephonie === 'plug') ajouterChamp(ch, 'note', 'téléphonie par PLUG Orange', B_DETAIL);
    if (d && d.canaux) ajouterChamp(ch, 'note', d.canaux + (d.canaux > 1 ? ' canaux BTIP' : ' canal BTIP'), B_DETAIL);
    const code = parseInt(s.code, 10);
    return { genre: 'site', cle: 's:' + s.cidr, objet: s, champs: ch, codeNum: isNaN(code) ? 9999 : code };
  }

  function entreeAlerte(a) {
    const ch = [];
    const nom = a.cibleNom ? String(a.cibleNom) : '';
    if (nom && !estIp(nom)) { ajouterChamp(ch, 'nom', nom, B_NOM); if (courtDe(nom) !== nom) ajouterChamp(ch, 'nom', courtDe(nom), B_NOM); }
    if (a.cible && estIp(a.cible)) ch.push({ cle: 'ip', genre: 'ip', texte: String(a.cible), n: String(a.cible), num: ipNum(a.cible) });
    else if (a.cible) ajouterChamp(ch, 'nom', a.cible, B_NOM);
    if (a.raison) ajouterChamp(ch, 'raison', a.raison, B_RAISON);
    if (a.cibleSite) ajouterChamp(ch, 'site', a.cibleSite, B_ANNEXE);
    if (a.cibleType) ajouterChamp(ch, 'type', beauType(a.cibleType), B_ANNEXE);
    for (const r of (Array.isArray(a.cibleRoles) ? a.cibleRoles : [])) ajouterChamp(ch, 'role', r, B_ANNEXE);
    ajouterChamp(ch, 'gravite', a.gravite === 'critique' ? 'critique' : 'alerte', B_ANNEXE);
    if (a.acquitte) { ajouterChamp(ch, 'etat', 'acquittée', B_DETAIL); if (a.acquitte.par) ajouterChamp(ch, 'etat', a.acquitte.par, B_DETAIL); }
    if (a.silence) ajouterChamp(ch, 'etat', 'en silence', B_DETAIL);
    if (a.ticket) ajouterChamp(ch, 'etat', 'ticket ' + a.ticket, B_DETAIL);
    if (a.type) ajouterChamp(ch, 'etat', a.type, B_DETAIL);
    return { genre: 'alerte', cle: 'a:' + a.id, objet: a, champs: ch };
  }

  function entreeAction(x) {
    const ch = [];
    ajouterChamp(ch, 'libelle', x.libelle, B_NOM);
    if (x.detail) ajouterChamp(ch, 'detail', x.detail, B_DETAIL);
    for (const m of (x.mots || [])) ajouterChamp(ch, 'mot', m, B_ANNEXE);
    if (x.cidr) {
      const morceaux = String(x.cidr).split('/');
      ch.push({ cle: 'cidr', genre: 'cidr', texte: x.cidr, n: String(x.cidr), base: ipNum(morceaux[0]), bits: morceaux.length > 1 ? parseInt(morceaux[1], 10) : 24 });
    }
    if (x.code) ch.push({ cle: 'code', genre: 'code', texte: String(x.code), n: normaliser(x.code) });
    return { genre: 'action', cle: 'x:' + x.id, objet: x, champs: ch, ordre: x.ordre || 0 };
  }

  let indexMachines = { source: null, n: -1, entrees: [] };
  let indexEtat = { source: undefined, sitesBruts: [], sites: [], alertes: [] };
  function indexerMachines() {
    const src = lesMachines();
    if (indexMachines.source !== src || indexMachines.n !== src.length) {
      indexMachines = { source: src, n: src.length, entrees: src.filter(m => m && m.ip).map(entreeMachine) };
    }
    return indexMachines.entrees;
  }
  function indexerEtat() {
    const et = etatCourant();
    if (indexEtat.source !== et) {
      const sites = (et && et.inventaire && Array.isArray(et.inventaire.sites)) ? et.inventaire.sites.filter(s => s && s.cidr) : [];
      const alertes = (et && Array.isArray(et.alertes)) ? et.alertes.filter(a => a && a.id) : [];
      indexEtat = { source: et, sitesBruts: sites, sites: sites.map(entreeSite), alertes: alertes.map(entreeAlerte) };
    }
    return indexEtat;
  }

  /* ===================================================== actions =============
     Recalculées à chaque frappe : leur libellé suit l'état du moment (« Mettre
     la découverte en pause » ou « Reprendre… »), lu sur les boutons du bandeau,
     qui en sont la source de vérité. */
  function cliquer(sel) {
    const b = document.querySelector(sel);
    if (!b || b.disabled) return false;
    b.click();
    return true;
  }
  function theme() { const v = appeler('lire', 'phare-theme', 'auto'); return typeof v === 'string' ? v : 'auto'; }
  function reglerTheme(v) {
    if (typeof window.ecrire === 'function') { appeler('ecrire', 'phare-theme', v); appeler('appliquerPrefs'); }
    else { try { localStorage.setItem('phare-theme', v); } catch (e) { /* navigation privée */ } }
  }
  function filtrerAlertes(valeur) {
    appeler('basculerVue', 'alertes');
    // (12/11) la liste est dans l'onglet « En cours » des alertes
    const o = document.getElementById('aOngletActives'); if (o && o.getAttribute('aria-selected') !== 'true') o.click();
    const sel = document.getElementById('aGravite');
    if (sel) { sel.value = valeur; sel.dispatchEvent(new Event('change')); }
  }
  // même remise à zéro que les chiffres du tableau de bord : un filtre oublié
  // (« injoignables », « surveillées ») cacherait des résultats sans le dire
  function voirDansInventaire(q) {
    const e = document.getElementById('mEtat'); if (e) e.value = '';
    const s = document.getElementById('mServeurs'); if (s) s.checked = false;
    window.__famAuto = 'tous';
    window.__qAuto = q;
    appeler('basculerVue', 'machines');
  }
  /* Relever un site passe par le bouton de la vue Relevé : il appelle
     envoyerCommande({ type: 'scan', cidr }) ET retient ce relevé comme celui de
     l'exploitant, si bien que sa progression reste affichée même si un
     balayage automatique démarre ailleurs. À défaut, commande directe. */
  function releverSite(s) {
    appeler('basculerVue', 'releve');   // peuple aussi la liste des sous-réseaux
    const sel = document.getElementById('releveCidr');
    const libre = document.getElementById('releveCidrLibre');
    const go = document.getElementById('releveLancer');
    if (sel && go && Array.prototype.some.call(sel.options, o => o.value === s.cidr)) {
      if (go.disabled) {
        const msg = document.getElementById('releveMsg');
        if (msg) msg.textContent = 'Un relevé est déjà en cours : attendez sa fin, ou arrêtez-le, avant de relever ' + (s.nom || s.cidr) + '.';
        return;
      }
      sel.value = s.cidr;
      if (libre) libre.value = '';
      go.click();
      return;
    }
    appeler('envoyerCommande', { type: 'scan', cidr: s.cidr });
  }

  function actionsStatiques() {
    const acts = [];
    let ordre = 0;
    const ajouter = (x) => { x.ordre = ordre++; acts.push(x); };
    const vue = (id, libelle, detail, mots) => ajouter({ id: 'vue-' + id, libelle, detail, sorte: 'vue', icone: '→', mots, accueil: true, faire: () => appeler('basculerVue', id) });
    vue('ensemble', 'Vue d’ensemble', 'tableau de bord, état général du parc', ['accueil', 'tableau de bord', 'resume']);
    vue('carte', 'Carte de topologie', 'sites groupés par pôle, autour du cœur réseau', ['topologie', 'plan', 'reseau', 'poles']);
    vue('machines', 'Machines', 'inventaire complet du parc', ['inventaire', 'parc', 'liste', 'equipements']);
    vue('alertes', 'Alertes', 'alertes actives et fenêtres de maintenance', ['alarmes', 'incidents', 'problemes']);
    vue('releve', 'Relevé réseau', 'balayer un sous-réseau à la demande', ['relever', 'scan', 'balayage', 'sous-reseau']);
    // filtres de l'inventaire posés ici même : les tuiles de l'accueil qui les
    // portaient (« Injoignables »…) ont été remplacées le 30/10
    const filtreInventaire = (etatM, surveillees) => () => {
      const e = document.getElementById('mEtat'); if (e) e.value = etatM || '';
      const s = document.getElementById('mServeurs'); if (s) s.checked = !!surveillees;
      const q = document.getElementById('mFiltre'); if (q) q.value = '';
      window.__famAuto = 'tous';
      appeler('basculerVue', 'machines');
    };
    ajouter({ id: 'injoignables', libelle: 'Machines injoignables', detail: 'liste des machines qui ne répondent plus au ping', sorte: 'filtre', icone: '≡', mots: ['hors ligne', 'eteintes', 'pannes', 'ping'], faire: filtreInventaire('injoignable', true) });
    ajouter({ id: 'surveillees', libelle: 'Machines surveillées', detail: 'celles que Phare suit en continu', sorte: 'filtre', icone: '≡', mots: ['supervisees', 'suivies', 'serveurs'], faire: filtreInventaire('', true) });
    ajouter({ id: 'nouveaux', libelle: 'Nouveaux appareils', detail: 'apparus sur le réseau ces 7 derniers jours, du plus récent au plus ancien', sorte: 'filtre', icone: '≡', mots: ['nouveaux', 'apparus', 'inconnus', 'recents'], faire: () => { lireGlobal(() => { triApparition = true; }, null); filtreInventaire('nouveaux', false)(); } });   // eslint-disable-line no-undef
    ajouter({ id: 'alertes-critiques', libelle: 'Alertes critiques', detail: 'onglet Alertes, filtré', sorte: 'filtre', icone: '≡', mots: ['pannes', 'urgent', 'graves'], faire: () => filtrerAlertes('critique') });
    ajouter({ id: 'alertes-attente', libelle: 'Alertes en attente', detail: 'non acquittées, personne ne les a prises en charge', sorte: 'filtre', icone: '≡', mots: ['non acquittees', 'a traiter', 'vives'], faire: () => filtrerAlertes('vives') });
    ajouter({ id: 'maintenance', libelle: 'Fenêtres de maintenance', detail: 'silences récurrents : redémarrages, sauvegardes…', sorte: 'vue', icone: '→', mots: ['silence', 'planifiees', 'recurrentes'],
      // (12/11) les fenêtres de maintenance sont dans l'onglet « Réglages » des alertes
      faire: () => { appeler('basculerVue', 'alertes'); const o = document.getElementById('aOngletReglages'); if (o) o.click(); const b = document.getElementById('maintBloc'); if (b && b.scrollIntoView) b.scrollIntoView({ block: 'start' }); } });
    const th = theme();
    ajouter({ id: 'theme-clair', libelle: 'Thème clair', detail: 'fond blanc', sorte: 'réglage', icone: '☀', actif: th === 'light', mots: ['theme', 'jour', 'apparence', 'couleurs'], faire: () => reglerTheme('light') });
    ajouter({ id: 'theme-sombre', libelle: 'Thème sombre', detail: 'fond noir, pour la salle ou la nuit', sorte: 'réglage', icone: '☾', actif: th === 'dark', mots: ['theme', 'nuit', 'apparence', 'noir'], faire: () => reglerTheme('dark') });
    ajouter({ id: 'theme-auto', libelle: 'Thème automatique', detail: 'suit le réglage du système', sorte: 'réglage', icone: '◐', actif: th === 'auto', mots: ['theme', 'systeme', 'apparence'], faire: () => reglerTheme('auto') });
    const bc = document.getElementById('btnCouleurs');
    if (bc) {
      const dal = bc.getAttribute('aria-pressed') === 'true';
      ajouter({ id: 'daltonien', libelle: dal ? 'Revenir aux couleurs normales' : 'Palette adaptée au daltonisme', detail: dal ? 'la palette daltonienne est active' : 'teintes choisies pour la vision des couleurs', sorte: 'réglage', icone: '◉', actif: dal, mots: ['daltonien', 'daltonisme', 'couleurs', 'accessibilite'], faire: () => cliquer('#btnCouleurs') });
    }
    const bd = document.getElementById('btnDecouverte');
    if (bd) {
      const pause = bd.getAttribute('aria-pressed') === 'true';
      ajouter({ id: 'decouverte', libelle: pause ? 'Reprendre la découverte' : 'Mettre la découverte en pause', detail: 'balayage du parc ; la surveillance et les alertes continuent', sorte: 'commande', icone: pause ? '▶' : '⏸', mots: ['decouverte', 'pause', 'balayage', 'reprendre', 'arreter'], faire: () => cliquer('#btnDecouverte') });
    }
    const bk = document.getElementById('btnCompte');
    if (bk && !bk.hidden) {
      const co = bk.getAttribute('aria-pressed') === 'true';
      ajouter({ id: 'compte', libelle: co ? 'Se déconnecter' : 'Se connecter', detail: 'compte du domaine', sorte: 'commande', icone: '◍', mots: ['connexion', 'compte', 'identifiant', 'deconnexion'], faire: () => cliquer('#btnCompte') });
    }
    if (document.getElementById('mExport')) {
      ajouter({ id: 'export', libelle: 'Exporter l’inventaire en CSV', detail: 'pour un tableur, un audit, un rapprochement de parc', sorte: 'commande', icone: '⇩', mots: ['export', 'csv', 'excel', 'tableur', 'telecharger'], faire: () => cliquer('#mExport') });
    }
    return acts;
  }
  function actionReleve(s) {
    return { id: 'releve:' + s.cidr, libelle: 'Relever ' + (s.nom || s.cidr), detail: 'balayer ' + s.cidr + ' — interroge le réseau du site',
      sorte: 'relevé', icone: '⟳', mots: ['relever', 'releve', 'scan', 'balayer', 'balayage'], cidr: s.cidr, code: s.code, ordre: 100, faire: () => releverSite(s) };
  }

  /* ===================================================== recherche ===========
     40 résultats au plus, en quatre groupes. Les sites, alertes et actions sont
     plafonnés : sans cela, « 10.10. » ou le nom d'un site remplissaient la
     liste de machines sans laisser voir le site lui-même. */
  const LIMITE = 40;
  const QUOTA = { site: 6, alerte: 6, action: 5 };
  const ORDRE_GROUPES = { machine: 0, site: 1, alerte: 2, action: 3 };
  const COLLATION = new Intl.Collator('fr', { numeric: true, sensitivity: 'base' });
  const RANG_GRAVITE = (a) => (a.gravite === 'critique' ? 0 : 1) + ((a.acquitte || a.silence) ? 2 : 0);

  function trierMachines(analyses) {
    const parAdresse = analyses.some(a => a.ip || a.cidr);
    return (x, y) => (y.score - x.score)
      || (parAdresse ? 0 : ((!x.entree.tri) - (!y.entree.tri) || COLLATION.compare(x.entree.tri, y.entree.tri)))
      || ((x.entree.ipNum || 0) - (y.entree.ipNum || 0));
  }
  const trierSites = (x, y) => (y.score - x.score) || (x.entree.codeNum - y.entree.codeNum);
  const trierAlertes = (x, y) => (y.score - x.score) || (RANG_GRAVITE(x.entree.objet) - RANG_GRAVITE(y.entree.objet))
    || COLLATION.compare(String(x.entree.objet.raison || ''), String(y.entree.objet.raison || ''));
  const trierActions = (x, y) => (y.score - x.score) || (x.entree.ordre - y.entree.ordre);

  function chercher(requete) {
    const brut = String(requete == null ? '' : requete);
    const jetons = decouper(brut);
    const analyses = jetons.map(analyser);
    if (!analyses.length) return accueil();
    const ie = indexerEtat();
    const resM = filtrer(indexerMachines(), analyses).sort(trierMachines(analyses));
    const resS = filtrer(ie.sites, analyses).sort(trierSites);
    const resA = filtrer(ie.alertes, analyses).sort(trierAlertes);
    // « Relever <site> » : proposé pour tous les sites quand on tape le verbe,
    // sinon seulement pour le ou les deux sites trouvés, et après eux — on ne
    // doit pas lancer un balayage en voulant simplement ouvrir un site.
    const verbe = jetons.some(t => /^(relev|scan|balay)/.test(t));
    let candidats = actionsStatiques().map(entreeAction);
    if (verbe) candidats = candidats.concat(ie.sitesBruts.map(s => entreeAction(actionReleve(s))));
    else if (resS.length >= 1 && resS.length <= 2) {
      candidats = candidats.concat(resS.map(r => { const e = entreeAction(actionReleve(r.entree.objet)); e.malus = 0.5; return e; }));
    }
    const resX = filtrer(candidats, analyses).map(r => { if (r.entree.malus) r.score = Math.round(r.score * r.entree.malus); return r; }).sort(trierActions);

    const xs = resX.slice(0, QUOTA.action), ss = resS.slice(0, QUOTA.site), as = resA.slice(0, QUOTA.alerte);
    let place = LIMITE - xs.length - ss.length - as.length;
    // trop de machines : une ligne mène à la vue Machines, filtrée sur ce mot
    const motSeul = brut.trim();
    const plus = !/\s/.test(motSeul) && resM.length > place;
    if (plus) place -= 1;
    const ms = resM.slice(0, Math.max(0, place));
    const groupes = [];
    if (ms.length) {
      const g = { genre: 'machine', titre: 'Machines', total: resM.length, items: ms, meilleur: ms[0].score };
      if (plus) g.items = ms.concat([{ entree: { genre: 'plus', cle: 'p:' + motSeul, objet: { requete: motSeul, total: resM.length } }, score: 0, trouves: [] }]);
      groupes.push(g);
    }
    if (ss.length) groupes.push({ genre: 'site', titre: 'Sites', total: resS.length, items: ss, meilleur: ss[0].score });
    if (as.length) groupes.push({ genre: 'alerte', titre: 'Alertes', total: resA.length, items: as, meilleur: as[0].score });
    if (xs.length) groupes.push({ genre: 'action', titre: 'Actions', total: resX.length, items: xs, meilleur: xs[0].score });
    // le groupe qui répond le mieux d'abord : « carte » mène à la vue Carte avant
    // les machines dont le nom contient « carte » ; à égalité, ordre habituel
    groupes.sort((a, b) => (b.meilleur - a.meilleur) || (ORDRE_GROUPES[a.genre] - ORDRE_GROUPES[b.genre]));
    return { requete: brut, jetons, analyses, groupes, nb: { machine: resM.length, site: resS.length, alerte: resA.length, action: resX.length } };
  }

  /* Champ vide : de quoi agir sans rien taper — les dernières fiches ouvertes
     d'ici, les alertes en attente, les vues. */
  const CLE_RECENTS = 'phare.recherche.recents';
  function lireRecents() {
    try {
      const v = JSON.parse(localStorage.getItem(CLE_RECENTS) || '[]');
      return Array.isArray(v) ? v.filter(x => x && (x.g === 'm' || x.g === 's') && typeof x.k === 'string').slice(0, 6) : [];
    } catch (e) { return []; }
  }
  function retenirRecent(g, k) {
    try {
      const l = lireRecents().filter(x => !(x.g === g && x.k === k));
      l.unshift({ g, k });
      localStorage.setItem(CLE_RECENTS, JSON.stringify(l.slice(0, 6)));
    } catch (e) { /* navigation privée : la liste restera vide, rien de plus */ }
  }
  function accueil() {
    const ie = indexerEtat();
    const groupes = [];
    const rec = [];
    for (const r of lireRecents()) {
      if (r.g === 'm') { const m = lesMachines().find(x => x && x.ip === r.k); if (m) rec.push({ entree: entreeMachine(m), score: 0, trouves: [] }); }
      else { const s = ie.sitesBruts.find(x => x.cidr === r.k); if (s) rec.push({ entree: entreeSite(s), score: 0, trouves: [] }); }
    }
    if (rec.length) groupes.push({ genre: 'recent', titre: 'Récemment ouverts', total: rec.length, items: rec.slice(0, 5) });
    const vives = ie.alertes.filter(e => !e.objet.acquitte && !e.objet.silence)
      .sort((x, y) => (RANG_GRAVITE(x.objet) - RANG_GRAVITE(y.objet)) || String(y.objet.depuis || '').localeCompare(String(x.objet.depuis || '')));
    if (vives.length) groupes.push({ genre: 'alerte', titre: 'Alertes en attente', total: vives.length, items: vives.slice(0, 5).map(e => ({ entree: e, score: 0, trouves: [] })) });
    const vues = actionsStatiques().filter(x => x.accueil).map(x => ({ entree: entreeAction(x), score: 0, trouves: [] }));
    groupes.push({ genre: 'action', titre: 'Aller à', total: vues.length, items: vues });
    return { requete: '', jetons: [], analyses: [], groupes, nb: null, accueil: true };
  }

  /* ===================================================== surlignage ==========
     On marque dans le texte AFFICHÉ ce qui a été trouvé dans sa forme
     normalisée. Les longueurs diffèrent parfois (« Œ » donne deux lettres, une
     MAC se compare sans ses deux-points) : on garde, pour chaque caractère
     normalisé, la place du caractère d'origine. */
  function correspondance(texte, ignorer) {
    let n = '';
    const deb = [], fin = [];
    let i = 0;
    for (const c of texte) {
      const l = c.length;
      if (!(ignorer && ignorer.test(c))) {
        const k = normaliser(c);
        for (let j = 0; j < k.length; j++) { n += k.charAt(j); deb.push(i); fin.push(i + l); }
      }
      i += l;
    }
    return { n, deb, fin };
  }
  function position(n, t) {
    if (n.startsWith(t)) return 0;
    let premier = -1;
    for (let k = n.indexOf(t); k >= 0; k = n.indexOf(t, k + 1)) { if (debutDeMot(n, k)) return k; if (premier < 0) premier = k; }
    return t.length >= 2 ? premier : -1;
  }
  function plages(texte, termes, ignorer) {
    if (!texte || !termes || !termes.length) return [];
    const c = correspondance(String(texte), ignorer);
    const res = [];
    for (const t of termes) {
      if (!t) continue;
      const p = position(c.n, t);
      if (p < 0) continue;
      res.push([c.deb[p], c.fin[p + t.length - 1]]);
    }
    res.sort((a, b) => a[0] - b[0]);
    const fus = [];
    for (const r of res) { const d = fus[fus.length - 1]; if (d && r[0] <= d[1]) d[1] = Math.max(d[1], r[1]); else fus.push(r.slice()); }
    return fus;
  }
  // texte et <mark> créés un à un : jamais d'innerHTML avec des données
  function remplir(parent, texte, pl, de, a) {
    let i = de;
    for (const p of pl) {
      const d = Math.max(p[0], de), f = Math.min(p[1], a);
      if (f <= d) continue;
      if (d > i) parent.append(texte.slice(i, d));
      const mk = document.createElement('mark');
      mk.textContent = texte.slice(d, f);
      parent.append(mk);
      i = f;
    }
    if (i < a) parent.append(texte.slice(i, a));
  }
  const RE_SEP_MAC = /[:\-.]/;
  const termesTexte = (an) => an.map(a => a.t);
  const termesIp = (an) => an.filter(a => a.ip).map(a => a.t.charAt(0) === '.' ? a.t.slice(1) : a.t);

  /* ===================================================== fenêtre =============*/
  function el(tag, classe, texte) {
    const e = document.createElement(tag);
    if (classe) e.className = classe;
    if (texte !== undefined) e.textContent = texte;
    return e;
  }
  function svgLoupe(classe) {
    const NS = 'http://www.w3.org/2000/svg';
    const s = document.createElementNS(NS, 'svg');
    s.setAttribute('viewBox', '0 0 16 16'); s.setAttribute('aria-hidden', 'true'); s.setAttribute('focusable', 'false');
    if (classe) s.setAttribute('class', classe);
    const c = document.createElementNS(NS, 'circle');
    c.setAttribute('cx', '6.8'); c.setAttribute('cy', '6.8'); c.setAttribute('r', '4.6');
    c.setAttribute('fill', 'none'); c.setAttribute('stroke', 'currentColor'); c.setAttribute('stroke-width', '1.8');
    const p = document.createElementNS(NS, 'path');
    p.setAttribute('d', 'M10.3 10.3 14.2 14.2'); p.setAttribute('stroke', 'currentColor'); p.setAttribute('stroke-width', '2'); p.setAttribute('stroke-linecap', 'round');
    s.append(c, p);
    return s;
  }

  const voile = el('div', 'rch-voile'); voile.hidden = true; voile.id = 'rchVoile';
  const boite = el('div', 'rch-boite');
  boite.setAttribute('role', 'dialog'); boite.setAttribute('aria-modal', 'true'); boite.setAttribute('aria-labelledby', 'rchTitre');
  const titre = el('h2', 'rch-cache', 'Recherche globale'); titre.id = 'rchTitre';
  const tete = el('div', 'rch-tete');
  const etiquette = el('label', 'rch-cache', 'Rechercher une machine, une adresse, un site, une alerte ou une action'); etiquette.htmlFor = 'rchChamp';
  const champ = el('input', 'rch-champ');
  champ.id = 'rchChamp'; champ.type = 'text'; champ.autocomplete = 'off'; champ.spellcheck = false;
  champ.setAttribute('autocapitalize', 'off');
  champ.setAttribute('role', 'combobox'); champ.setAttribute('aria-expanded', 'false');
  champ.setAttribute('aria-controls', 'rchListe'); champ.setAttribute('aria-autocomplete', 'list');
  champ.setAttribute('aria-haspopup', 'listbox'); champ.setAttribute('aria-describedby', 'rchAide');
  champ.placeholder = 'Machine, adresse IP ou MAC, site, alerte, action…';
  const fermerBtn = el('button', 'bouton-ic rch-fermer', '✕');
  fermerBtn.type = 'button'; fermerBtn.setAttribute('aria-label', 'Fermer la recherche'); fermerBtn.title = 'Fermer (Échap)';
  tete.append(svgLoupe('rch-loupe'), etiquette, champ, fermerBtn);
  const aide = el('p', 'rch-aide'); aide.id = 'rchAide';
  aide.append('Nom court ou complet, début d’adresse (',
    el('code', '', '10.10.2.'), '), MAC avec ou sans séparateurs, site, rôle, service, alerte ou action. Tous les mots doivent correspondre.');
  // (lot 152, maquette B choisie le 27/11) l'aide ne prend plus de place à l'écran : elle reste lue par les lecteurs d'écran
  aide.className = 'rch-cache';
  const liste = el('div', 'rch-liste'); liste.id = 'rchListe';
  liste.setAttribute('role', 'listbox'); liste.setAttribute('aria-label', 'Résultats de la recherche');
  const vide = el('div', 'rch-vide'); vide.hidden = true;
  // (lot 152) deux volets : la liste à gauche, l'APERÇU de la sélection à droite (faits, alertes, disponibilité, consigne,
  // boutons) — « avec aperçu », sa maquette B
  const volets = el('div', 'rch-volets');
  const gauche = el('div', 'rch-gauche'); gauche.append(liste, vide);
  const apercu = el('aside', 'rch-apercu'); apercu.setAttribute('aria-label', 'Aperçu de la sélection'); apercu.setAttribute('aria-live', 'polite');
  volets.append(gauche, apercu);
  const pied = el('div', 'rch-pied');
  const raccourci = (touches, quoi) => { const s = el('span', 'rch-touche'); for (const t of touches) s.append(el('kbd', '', t)); s.append(' ' + quoi); return s; };
  const statut = el('span', 'rch-statut'); statut.setAttribute('role', 'status'); statut.setAttribute('aria-live', 'polite');
  pied.append(raccourci(['↑', '↓'], 'choisir'), raccourci(['Entrée'], 'ouvrir'), raccourci(['Tab'], 'boutons de l’aperçu'), raccourci(['Échap'], 'fermer'), statut);
  boite.append(titre, tete, aide, volets, pied);
  voile.append(boite);
  document.body.append(voile);

  /* Le bouton du bandeau : posé dans index.html, à côté de « Découverte ». S'il
     manque (intégration oubliée), on le crée au même endroit plutôt que de
     laisser une fonction que personne ne découvrira. */
  let bouton = document.getElementById('btnRecherche');
  if (!bouton) {
    bouton = el('button', 'bouton-txt');
    bouton.id = 'btnRecherche'; bouton.type = 'button';
    const ic = el('span', 'bt-ic'); ic.setAttribute('aria-hidden', 'true'); ic.append(svgLoupe());
    const kb = el('kbd', 'bt-kbd', 'Ctrl K'); kb.setAttribute('aria-hidden', 'true');
    bouton.append(ic, el('span', 'bt-lib', 'Rechercher'), kb);
    const ref = document.getElementById('btnDecouverte');
    if (ref && ref.parentNode) ref.parentNode.insertBefore(bouton, ref);
    else { const o = document.querySelector('.bandeau .outils'); if (o) o.prepend(bouton); }
  }
  bouton.setAttribute('aria-haspopup', 'dialog');
  bouton.setAttribute('aria-expanded', 'false');
  bouton.setAttribute('aria-keyshortcuts', 'Control+K /');
  if (!bouton.title) bouton.title = 'Rechercher une machine, une adresse, un site, une alerte ou une action (Ctrl+K ou /)';
  bouton.addEventListener('click', () => ouvrir());

  let ouverte = false;
  let focusAvant = null;
  let minuterie = null;
  let chargement = null;
  let options = [];          // { el, item } dans l'ordre affiché
  let actif = -1;
  let signature = '';
  let dernierResultat = null;
  const vu = { machines: null, etat: undefined };

  function dialogueOuvert() { return !!document.querySelector('.dialogue:not([hidden])'); }

  function ouvrir(texte) {
    // un dialogue d'app.js (connexion, acquittement…) a la main : on n'empile pas
    if (!ouverte && dialogueOuvert()) return false;
    if (!ouverte) {
      focusAvant = document.activeElement;
      ouverte = true;
      voile.hidden = false;
      void voile.offsetWidth;            // l'apparition doit se voir : on part de l'état fermé
      voile.classList.add('ouvert');
      bouton.setAttribute('aria-expanded', 'true');
      champ.setAttribute('aria-expanded', 'true');
      minuterie = setInterval(surveiller, 700);
      rafraichirMachines();
      apercuCle = ''; dispoParIp.clear();   // (lot 152) un aperçu frais à chaque ouverture
    }
    if (typeof texte === 'string') champ.value = texte;
    try { champ.focus({ preventScroll: true }); } catch (e) { champ.focus(); }
    champ.select();
    lancer(false);
    return true;
  }
  function fermer(rendreFocus) {
    if (!ouverte) return;
    ouverte = false;
    clearInterval(minuterie); minuterie = null;
    voile.classList.remove('ouvert');
    voile.hidden = true;
    bouton.setAttribute('aria-expanded', 'false');
    champ.setAttribute('aria-expanded', 'false');
    champ.removeAttribute('aria-activedescendant');
    const f = focusAvant; focusAvant = null;
    if (rendreFocus !== false && f && f.isConnected && typeof f.focus === 'function' && f !== document.body) {
      try { f.focus({ preventScroll: true }); } catch (e) { /* élément devenu inerte */ }
    }
  }

  /* L'inventaire n'est chargé par app.js que si la vue Machines, Alertes, un
     plan ou une fiche est ouvert. Vide : on le demande, puis on relance. Déjà
     là : chargerMachines() ne retélécharge que si le serveur annonce une
     version plus récente — sinon la recherche porterait sur un inventaire figé
     depuis la dernière visite de la vue Machines. */
  function rafraichirMachines() {
    if (chargement) return;
    const et = etatCourant();
    const vides = !lesMachines().length;
    if (!vides && !(et && et.machinesVersion != null)) return;
    chargement = Promise.resolve(vides ? appeler('chargerMachines') : appeler('chargerMachines', et.machinesVersion))
      .catch(() => { /* serveur injoignable : on cherche dans ce qu'on a */ })
      .then(() => { chargement = null; if (ouverte) lancer(true); });
    if (vides && ouverte) majStatut(dernierResultat);
  }
  function surveiller() {
    if (!ouverte) return;
    if (lesMachines() !== vu.machines || etatCourant() !== vu.etat) lancer(true);
  }

  // empreinte de ce qui est affiché : on ne refait la liste que si elle change
  function empreinteItem(it) {
    const e = it.entree, o = e.objet || {};
    if (e.genre === 'machine') return e.cle + ':' + o.etat + o.niveau + (o.nom || '') + (o.site || '') + (o.silenceJusqua ? 's' : '');
    if (e.genre === 'site') return e.cle + ':' + o.nom + o.hotesReleves + '/' + o.injoignables;
    if (e.genre === 'alerte') return e.cle + ':' + o.gravite + (o.acquitte ? 'a' : '') + (o.silence ? 's' : '') + o.raison;
    if (e.genre === 'action') return e.cle + ':' + o.libelle + (o.actif ? '1' : '0');
    return e.cle;
  }
  function lancer(garder) {
    vu.machines = lesMachines(); vu.etat = etatCourant();
    const r = chercher(champ.value);
    dernierResultat = r;
    const sig = r.requete + '#' + r.groupes.map(g => g.genre + '=' + (g.total || 0) + '[' + g.items.map(empreinteItem).join('|') + ']').join(';');
    if (garder && sig === signature) { majStatut(r); return; }
    signature = sig;
    const cleActive = (garder && options[actif]) ? options[actif].item.entree.cle : null;
    const defilement = liste.scrollTop;
    rendre(r);
    let i = cleActive ? options.findIndex(o => o.item.entree.cle === cleActive) : -1;
    if (i < 0) i = options.length ? 0 : -1;
    choisir(i, false);
    liste.scrollTop = garder ? defilement : 0;
    majStatut(r);
  }

  const PLURIEL = { machine: ['machine', 'machines'], site: ['site', 'sites'], alerte: ['alerte', 'alertes'], action: ['action', 'actions'] };
  function majStatut(r) {
    if (!r) return;
    const charge = !!chargement && !lesMachines().length;
    let t;
    if (r.accueil) t = charge ? 'Lecture de l’inventaire des machines…' : 'Tapez quelques lettres : nom, adresse, MAC, site, rôle…';
    else {
      const bouts = [];
      for (const g of ['machine', 'site', 'alerte', 'action']) { const n = r.nb[g]; if (n) bouts.push(n + ' ' + PLURIEL[g][n > 1 ? 1 : 0]); }
      t = bouts.length ? bouts.join(', ') : 'Aucun résultat';
      if (charge) t += ' — lecture de l’inventaire des machines…';
    }
    if (statut.textContent !== t) statut.textContent = t;
  }

  function rendre(r) {
    liste.textContent = '';
    options = []; actif = -1;
    for (const g of r.groupes) {
      const grp = el('div', 'rch-groupe');
      grp.setAttribute('role', 'group');
      grp.dataset.genre = g.genre;
      const ti = el('div', 'rch-groupe-titre');
      ti.id = 'rchG-' + g.genre;
      ti.setAttribute('role', 'presentation');
      ti.append(el('span', '', g.titre));
      const montres = g.items.filter(it => it.entree.genre !== 'plus').length;
      ti.append(el('span', 'rch-groupe-nb', (g.total > montres) ? montres + ' sur ' + g.total : String(g.total)));
      grp.setAttribute('aria-labelledby', ti.id);
      grp.append(ti);
      for (const it of g.items) {
        const o = rendreOption(it, r.analyses);
        o.id = 'rchO-' + options.length;
        o.dataset.i = String(options.length);
        options.push({ el: o, item: it });
        grp.append(o);
      }
      liste.append(grp);
    }
    const rien = !options.length;
    liste.hidden = rien;
    vide.hidden = !rien;
    champ.setAttribute('aria-expanded', rien ? 'false' : 'true');
    if (rien) {
      vide.textContent = '';
      vide.append(el('strong', '', 'Aucun résultat pour « ' + r.requete.trim() + ' ».'),
        el('span', '', ' Essayez un début de nom (srv), d’adresse (10.10.2.), une MAC (10:b6:76) ou un site.'));
      if (chargement && !lesMachines().length) vide.append(el('span', 'rch-vide-charge', ' L’inventaire des machines est encore en lecture.'));
    }
  }

  function bout(parent, texte, pl, classe, prefixe) {
    if (texte === undefined || texte === null || texte === '') return;
    if (parent.childNodes.length) parent.append(el('span', 'rch-sep', ' · '));
    const s = el('span', classe || '');
    if (prefixe) s.append(el('span', 'rch-lib', prefixe));
    remplir(s, String(texte), pl || [], 0, String(texte).length);
    parent.append(s);
  }
  // ce qui a fait correspondre une machine sans être déjà à l'écran
  const LIB_CONTEXTE = { mac: 'MAC ', branche: 'branchée sur ', service: 'service ', winsvc: 'service Windows ',
    systeme: '', sysname: 'SNMP ', doc: 'documentée ', detecte: 'détectée ', note: 'note ', contexte: '' };

  function rendreOption(it, an) {
    const e = it.entree;
    const o = el('div', 'rch-opt');
    o.setAttribute('role', 'option');
    o.setAttribute('aria-selected', 'false');
    o.dataset.genre = e.genre;
    const past = el('span', 'rch-pastille'); past.setAttribute('aria-hidden', 'true');
    const corps = el('span', 'rch-corps');
    const l1 = el('span', 'rch-l1'), l2 = el('span', 'rch-l2');
    const etat = el('span', 'rch-etat');
    corps.append(l1, l2);
    o.append(past, corps, etat);
    const tt = termesTexte(an), ti = termesIp(an);

    if (e.genre === 'machine') {
      const m = e.objet, et = etatMachine(m);
      past.dataset.etat = et.n; past.textContent = glyphe(et.n);
      o.dataset.etat = et.n;
      const nom = m.nom ? String(m.nom) : '';
      if (nom) {
        const court = courtDe(nom);
        const pl = plages(nom, tt);
        const fort = el('strong', 'rch-nom'); remplir(fort, nom, pl, 0, court.length); l1.append(fort);
        if (court.length < nom.length) { const dom = el('span', 'rch-domaine'); remplir(dom, nom, pl, court.length, nom.length); l1.append(dom); }
        bout(l2, m.ip, plages(m.ip, ti), 'rch-mono');
      } else {
        const fort = el('strong', 'rch-nom rch-mono'); remplir(fort, String(m.ip), plages(m.ip, ti), 0, String(m.ip).length); l1.append(fort);
      }
      if (m.surveille) { const s = el('span', 'rch-etoile', '★'); s.title = 'Surveillée en continu'; l1.append(s); }
      bout(l2, beauType(m.type || 'Hote'), plages(beauType(m.type || 'Hote'), tt));
      if (m.site) bout(l2, m.site, plages(m.site, tt));
      const roles = Array.isArray(m.roles) ? m.roles : [];
      if (roles.length) {
        const r = el('span', 'rch-roles');
        // le rôle qui a fait correspondre passe devant, même s'il n'est pas premier
        const tries = roles.slice().sort((a, b) => (plages(b, tt).length ? 1 : 0) - (plages(a, tt).length ? 1 : 0));
        for (const x of tries.slice(0, 2)) { const c = el('span', 'rch-role'); remplir(c, String(x), plages(x, tt), 0, String(x).length); r.append(c); }
        if (roles.length > 2) r.append(el('span', 'rch-plus', '+' + (roles.length - 2)));
        if (l2.childNodes.length) l2.append(el('span', 'rch-sep', ' · '));
        l2.append(r);
      }
      const dejaVus = new Set();
      for (const c of it.trouves) {
        if (!(c.cle in LIB_CONTEXTE) || dejaVus.has(c)) continue;
        dejaVus.add(c);
        if (c.cle === 'mac') bout(l2, c.texte, plages(c.texte, an.filter(a => a.mac).map(a => a.mac), RE_SEP_MAC), 'rch-mono', LIB_CONTEXTE.mac);
        else if (c.cle === 'note') { const t = c.texte.length > 70 ? c.texte.slice(0, 69) + '…' : c.texte; bout(l2, t, plages(t, tt), 'rch-note', LIB_CONTEXTE.note); }
        else bout(l2, c.texte, plages(c.texte, tt), c.cle === 'branche' ? 'rch-mono' : '', LIB_CONTEXTE[c.cle]);
      }
      etat.dataset.etat = et.n;
      etat.textContent = et.mot;
      if (m.silenceJusqua || m.maintenance) etat.append(el('span', 'rch-sil', m.maintenance ? ' · ⏸ maintenance' : ' · ⏸ en silence'));
    }
    else if (e.genre === 'site') {
      const s = e.objet;
      const releves = +s.hotesReleves || 0, inj = +s.injoignables || 0;
      // comme sur la carte : l'anneau du site dit s'il compte des injoignables
      const n = !releves ? 'inconnu' : (inj ? 'alerte' : 'ok');
      past.dataset.etat = n; past.textContent = glyphe(n);
      o.dataset.etat = n;
      const fort = el('strong', 'rch-nom'); remplir(fort, String(s.nom || s.cidr), plages(String(s.nom || s.cidr), tt), 0, String(s.nom || s.cidr).length); l1.append(fort);
      if (s.code !== undefined && s.code !== null && s.code !== '') bout(l2, String(s.code), plages(String(s.code), tt), 'rch-mono', 'site ');
      bout(l2, s.cidr, plages(s.cidr, ti), 'rch-mono');
      if (s.pole) bout(l2, s.pole, plages(s.pole, tt), '', 'pôle ');
      const ty = typeSite(s.type);
      if (ty && s.type !== 'site') bout(l2, ty, plages(ty, tt));
      for (const c of it.trouves) if (c.cle === 'doc' || c.cle === 'note') bout(l2, c.texte, plages(c.texte, tt), 'rch-note', c.cle === 'doc' ? 'documenté ' : '');
      etat.dataset.etat = n;
      etat.textContent = !releves ? 'aucun hôte relevé'
        : (inj ? inj + (inj > 1 ? ' injoignables' : ' injoignable') + ' sur ' + releves
          : releves + (releves > 1 ? ' hôtes, tous joignables' : ' hôte, joignable'));
    }
    else if (e.genre === 'alerte') {
      const a = e.objet;
      const n = a.gravite === 'critique' ? 'critique' : 'alerte';
      past.dataset.etat = n; past.textContent = glyphe(n);
      o.dataset.etat = n;
      if (a.acquitte || a.silence) { o.dataset.retrait = '1'; past.dataset.retrait = '1'; }
      const rc = courtRaison(a.raison) || 'Alerte';   // (lot 152) le problème, sans sa consigne
      const fort = el('strong', 'rch-nom rch-raison'); remplir(fort, rc, plages(rc, tt), 0, rc.length); l1.append(fort);
      if (a.cibleNom && a.cibleNom !== a.cible) bout(l2, a.cibleNom, plages(String(a.cibleNom), tt));
      if (a.cible) bout(l2, a.cible, estIp(a.cible) ? plages(a.cible, ti) : plages(a.cible, tt), 'rch-mono');
      if (a.cibleSite) bout(l2, a.cibleSite, plages(String(a.cibleSite), tt));
      if (a.cibleType) bout(l2, beauType(a.cibleType), plages(beauType(a.cibleType), tt));
      if (a.ticket) bout(l2, 'ticket GLPI n°' + a.ticket, []);
      etat.dataset.etat = (a.acquitte || a.silence) ? 'inconnu' : n;
      const dep = duree(a.depuis);
      etat.textContent = (a.acquitte ? '✓ acquittée' : (a.silence ? '⏸ en silence' : (n === 'critique' ? 'critique' : 'alerte'))) + (dep ? ' · ' + dep : '');
    }
    else if (e.genre === 'action') {
      const x = e.objet;
      past.dataset.etat = 'action'; past.textContent = x.icone || '›';
      o.dataset.etat = 'action';
      const fort = el('strong', 'rch-nom'); remplir(fort, x.libelle, plages(x.libelle, tt), 0, x.libelle.length); l1.append(fort);
      if (x.detail) bout(l2, x.detail, plages(x.detail, tt.concat(ti)));
      etat.dataset.etat = x.actif ? 'ok' : 'action';
      etat.textContent = x.actif ? '✓ actif' : ({ vue: 'aller à', filtre: 'liste filtrée', 'réglage': 'réglage', commande: 'action', 'relevé': 'lance un relevé' })[x.sorte] || '';
    }
    else if (e.genre === 'plus') {
      const p = e.objet;
      past.dataset.etat = 'action'; past.textContent = '≡';
      o.dataset.etat = 'action';
      o.classList.add('rch-opt-plus');
      l1.append(el('strong', 'rch-nom', 'Voir les ' + p.total + ' machines dans l’inventaire'));
      bout(l2, 'vue Machines, filtrée sur « ' + p.requete + ' »', []);
      etat.dataset.etat = 'action'; etat.textContent = 'liste complète';
    }
    return o;
  }

  function choisir(i, defiler) {
    if (actif >= 0 && options[actif]) options[actif].el.setAttribute('aria-selected', 'false');
    actif = i;
    const o = options[i];
    if (!o) { champ.removeAttribute('aria-activedescendant'); planifierApercu(); return; }
    o.el.setAttribute('aria-selected', 'true');
    champ.setAttribute('aria-activedescendant', o.el.id);
    planifierApercu();   // (lot 152)
    if (defiler) {
      // en haut de liste, on remonte jusqu'au titre du premier groupe
      if (i === 0) liste.scrollTop = 0;
      else if (o.el.scrollIntoView) o.el.scrollIntoView({ block: 'nearest' });
    }
  }
  function deplacer(d, borne) {
    if (!options.length) return;
    let i = (actif < 0 ? (d > 0 ? -1 : 0) : actif) + d;
    if (borne) i = Math.max(0, Math.min(options.length - 1, i));
    else i = ((i % options.length) + options.length) % options.length;
    choisir(i, true);
  }

  /* ===================================================== aperçu (lot 152) ====
     Ce qu'on sait de la sélection, sans quitter la recherche : les faits, ses alertes en cours, sa disponibilité sur
     30 jours (demandée au serveur, gardée par adresse), la consigne d'une alerte, et des boutons. Tout en texte. */
  let apercuPrevu = 0, apercuCle = '';
  const dispoParIp = new Map();   // ip -> { etat: 'charge'|'ok'|'echec', texte }
  function planifierApercu() { if (apercuPrevu) return; apercuPrevu = requestAnimationFrame(() => { apercuPrevu = 0; rendreApercu(); }); }
  function fait(dl, terme, valeur, mono) {
    if (valeur === undefined || valeur === null || valeur === '') return;
    dl.append(el('dt', '', terme));
    const dd = el('dd', mono ? 'rch-mono' : '');
    if (valeur instanceof Node) dd.append(valeur); else dd.textContent = String(valeur);
    dl.append(dd);
  }
  function boutonApercu(texte, principal, faire) {
    const b = el('button', principal ? 'btn-primaire' : 'btn-secondaire', texte); b.type = 'button';
    b.addEventListener('click', (ev) => { ev.preventDefault(); faire(b); });
    return b;
  }
  function teteApercu(etatN, glypheTxt, titreTxt, motEtat) {
    const t = el('div', 'rch-ap-tete');
    const p = el('span', 'rch-pastille', glypheTxt); p.dataset.etat = etatN; p.setAttribute('aria-hidden', 'true');
    t.append(p, el('h3', 'rch-ap-titre', titreTxt));
    if (motEtat) { const s = el('span', 'rch-etat', motEtat); s.dataset.etat = etatN; t.append(s); }
    return t;
  }
  function blocApercu(titreBloc) { const b = el('section', 'rch-ap-bloc'); b.append(el('h4', '', titreBloc)); return b; }
  function dateCourte(iso) { const d = new Date(iso); return isNaN(d) ? '' : d.toLocaleString('fr-FR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }); }
  function chargerDispo(ip) {
    if (dispoParIp.has(ip)) return;
    dispoParIp.set(ip, { etat: 'charge', texte: 'lecture…' });
    fetch('/api/incidents?jours=30&ip=' + encodeURIComponent(ip), { credentials: 'same-origin', cache: 'no-store' })
      .then(r => r.ok ? r.json() : Promise.reject(new Error('HTTP ' + r.status)))
      .then(j => {
        const m = (j.machines || []).find(x => x.ip === ip);
        const n = (j.incidents || []).length;
        let t;
        if (m && m.disponibilite != null) t = (m.disponibilite >= 100 ? '100' : (Math.floor(m.disponibilite * 100) / 100).toLocaleString('fr-FR', { minimumFractionDigits: 2 })) + ' %' + (m.coupures ? ' · ' + m.coupures + (m.coupures > 1 ? ' coupures' : ' coupure') : ' · aucune coupure');
        else t = n ? n + (n > 1 ? ' incidents' : ' incident') + ' sur 30 jours (machine non surveillée en continu)' : 'aucun incident sur 30 jours';
        dispoParIp.set(ip, { etat: 'ok', texte: t, pct: m ? m.disponibilite : null });
      })
      .catch(() => dispoParIp.set(ip, { etat: 'echec', texte: 'indisponible' }))
      .then(() => { if (ouverte) { apercuCle = ''; rendreApercu(); } });
  }
  function rendreApercu() {
    const o = options[actif];
    const it = o ? o.item : null, e = it ? it.entree : null;
    const d = e && e.genre === 'machine' ? dispoParIp.get(e.objet.ip) : null;
    const cle = e ? e.genre + ':' + e.cle + ':' + (d ? d.etat : '') : 'rien';
    if (cle === apercuCle) return;
    apercuCle = cle;
    apercu.textContent = '';
    if (!e) {
      apercu.append(el('p', 'rch-ap-aide', 'Nom court ou complet, début d’adresse (10.10.2.), MAC avec ou sans séparateurs, site, rôle, service, alerte ou action. Tous les mots doivent correspondre.'));
      return;
    }
    const ac = el('div', 'rch-ap-actions');
    if (e.genre === 'machine') {
      const m = lesMachines().find(x => x && x.ip === e.objet.ip) || e.objet, et = etatMachine(m);
      apercu.append(teteApercu(et.n, glyphe(et.n), courtDe(String(m.nom || m.ip)), et.mot));
      const dl = el('dl', 'rch-ap-faits');
      fait(dl, 'Adresse', m.ip, true); fait(dl, 'MAC', m.mac, true); fait(dl, 'Site', m.site); fait(dl, 'Type', beauType(m.type || 'Hote'));
      fait(dl, 'Système', m.systeme || m.os); if (m.nom && courtDe(String(m.nom)) !== String(m.nom)) fait(dl, 'Nom complet', m.nom);
      const roles = Array.isArray(m.roles) ? m.roles : [];
      if (roles.length) { const r = el('span', 'rch-roles'); for (const x of roles.slice(0, 5)) r.append(el('span', 'rch-role', String(x))); fait(dl, 'Rôles', r); }
      if (m.surveille) fait(dl, 'Surveillance', '★ en continu');
      apercu.append(dl);
      const als = ((etatCourant() || {}).alertes || []).filter(a => a.cible === m.ip);
      const b1 = blocApercu(als.length ? 'Alertes en cours (' + als.length + ')' : 'Alertes');
      if (!als.length) b1.append(el('p', 'rch-ap-doux', 'Aucune alerte en cours.'));
      for (const a of als.slice(0, 4)) { const l = el('p', 'rch-ap-alerte'); l.dataset.etat = a.gravite === 'critique' ? 'critique' : 'alerte'; l.append((a.gravite === 'critique' ? '✕ ' : '! ') + courtRaison(a.raison), el('span', 'rch-ap-doux', ' · ' + (duree(a.depuis) || ''))); b1.append(l); }
      apercu.append(b1);
      const b2 = blocApercu('Disponibilité sur 30 jours');
      if (!d) chargerDispo(m.ip);
      const dd = dispoParIp.get(m.ip) || { texte: 'lecture…' };
      b2.append(el('p', '', dd.texte));
      if (dd.pct != null) { const br = el('div', 'rch-ap-barre'); const i = el('i'); i.style.width = Math.max(2, Math.min(100, (dd.pct - 90) * 10)) + '%'; i.dataset.etat = dd.pct >= 99.9 ? 'ok' : dd.pct >= 99 ? 'alerte' : 'critique'; br.append(i); br.title = 'échelle de 90 à 100 %'; b2.append(br); }
      apercu.append(b2);
      ac.append(boutonApercu('Ouvrir la fiche', true, () => activer(o)));
      const s = indexerEtat().sitesBruts.find(x => x && (x.cidr === m.siteCidr || (m.site && x.nom === m.site)));
      if (s) ac.append(boutonApercu('Plan du site', false, () => { fermer(); retenirRecent('s', s.cidr); appeler('ouvrirPlanSite', s); }));
      ac.append(boutonApercu('Copier l’adresse', false, async (b) => { const okC = await Promise.resolve(appeler('copierTexte', m.ip)); b.textContent = okC ? 'Adresse copiée ✓' : 'Copie impossible'; }));
    } else if (e.genre === 'alerte') {
      const a = e.objet, n = a.gravite === 'critique' ? 'critique' : 'alerte';
      apercu.append(teteApercu(n, glyphe(n), courtRaison(a.raison) || 'Alerte', a.acquitte ? '✓ prise en charge' : (a.silence ? '⏸ en silence' : n)));
      const dl = el('dl', 'rch-ap-faits');
      fait(dl, 'Équipement', a.cibleNom && a.cibleNom !== a.cible ? a.cibleNom : ''); fait(dl, 'Adresse', a.cible, estIp(a.cible));
      fait(dl, 'Site', a.cibleSite); fait(dl, 'Type', a.cibleType ? beauType(a.cibleType) : '');
      const rel = a.depuis ? duree(a.depuis) : '';   // « 25 min », « 8 h »… ou déjà « le 19/11 » : alors la date seule
      fait(dl, 'Depuis', a.depuis ? (/^\d/.test(rel) ? rel + ' (' + dateCourte(a.depuis) + ')' : dateCourte(a.depuis)) : '');
      if (a.ticket) fait(dl, 'Ticket GLPI', 'n°' + a.ticket);
      if (a.acquittePar) fait(dl, 'Prise en charge', a.acquittePar);
      apercu.append(dl);
      const c = consigneRaison(a.raison);
      if (c) { const b = blocApercu('Pour corriger'); b.append(el('p', '', c)); apercu.append(b); }
      if (!a.acquitte) ac.append(boutonApercu('Prendre en charge', true, () => { fermer(false); appeler('acquitter', a); }));
      ac.append(boutonApercu(a.cible ? 'Ouvrir la fiche' : 'Voir dans Alertes', !!a.acquitte, () => activer(o)));
    } else if (e.genre === 'site') {
      const s = e.objet, releves = +s.hotesReleves || 0, inj = +s.injoignables || 0, n = !releves ? 'inconnu' : (inj ? 'alerte' : 'ok');
      apercu.append(teteApercu(n, glyphe(n), String(s.nom || s.cidr), !releves ? 'aucun hôte relevé' : (inj ? inj + ' injoignable' + (inj > 1 ? 's' : '') : 'tous joignables')));
      const dl = el('dl', 'rch-ap-faits');
      fait(dl, 'Code', s.code); fait(dl, 'Réseau', s.cidr, true); fait(dl, 'Pôle', s.pole); fait(dl, 'Type', s.type && s.type !== 'site' ? typeSite(s.type) : '');
      fait(dl, 'Hôtes relevés', releves ? String(releves) : ''); fait(dl, 'Injoignables', inj ? String(inj) : '');
      apercu.append(dl);
      ac.append(boutonApercu('Ouvrir le plan du site', true, () => activer(o)));
    } else if (e.genre === 'action') {
      const x = e.objet;
      apercu.append(teteApercu('action', x.icone || '›', x.libelle, ''));
      if (x.detail) apercu.append(el('p', 'rch-ap-doux', x.detail));
      ac.append(boutonApercu(x.sorte === 'vue' ? 'Y aller' : 'Lancer', true, () => activer(o)));
    } else {
      apercu.append(el('p', 'rch-ap-aide', 'Entrée : la vue Machines, filtrée sur ces mots.'));
      ac.append(boutonApercu('Voir la liste complète', true, () => activer(o)));
    }
    apercu.append(ac);
  }

  async function activer(o) {
    if (!o) return;
    const e = o.item.entree;
    fermer();
    try {
      if (e.genre === 'machine') {
        // l'inventaire a pu être relu depuis : on ouvre la fiche à jour
        const m = lesMachines().find(x => x && x.ip === e.objet.ip) || e.objet;
        retenirRecent('m', m.ip);
        appeler('ouvrirHote', m);
      } else if (e.genre === 'site') {
        retenirRecent('s', e.objet.cidr);
        appeler('ouvrirPlanSite', e.objet);
      } else if (e.genre === 'alerte') {
        await allerAlerte(e.objet);
      } else if (e.genre === 'action') {
        e.objet.faire();
      } else if (e.genre === 'plus') {
        voirDansInventaire(e.objet.requete);
      }
    } catch (err) { console.error('Recherche : action impossible', err); }
  }
  // une alerte mène à la machine visée ; sans machine (contrôle d'infrastructure,
  // hôte absent de l'inventaire), à l'onglet Alertes
  async function allerAlerte(a) {
    if (a.cible) {
      let m = lesMachines().find(x => x && x.ip === a.cible);
      if (!m && !lesMachines().length) {
        try { await Promise.resolve(appeler('chargerMachines')); } catch (e) { /* on se rabat sur l'onglet */ }
        m = lesMachines().find(x => x && x.ip === a.cible);
      }
      if (m) { retenirRecent('m', m.ip); appeler('ouvrirHote', m); return; }
    }
    appeler('basculerVue', 'alertes');
  }

  /* ===================================================== clavier et souris ===*/
  champ.addEventListener('input', () => lancer(false));
  voile.addEventListener('keydown', (ev) => {
    if (ev.isComposing) return;
    switch (ev.key) {
      case 'Escape':
        // arrêté ici : sinon app.js fermerait aussi la fiche ouverte derrière
        ev.preventDefault(); ev.stopPropagation(); fermer(); return;
      case 'ArrowDown': ev.preventDefault(); deplacer(1, false); return;
      case 'ArrowUp': ev.preventDefault(); deplacer(-1, false); return;
      case 'PageDown': ev.preventDefault(); deplacer(6, true); return;
      case 'PageUp': ev.preventDefault(); deplacer(-6, true); return;
      case 'Enter':
        if (ev.target === fermerBtn || apercu.contains(ev.target)) return;   // (lot 152) un bouton de l'aperçu : lui
        ev.preventDefault();
        activer(options[actif]);
        return;
      case 'Tab': {
        // focus prisonnier : le champ, les boutons de l'aperçu (lot 152) et le bouton de fermeture, rien derrière
        ev.preventDefault();
        const f = [champ, ...apercu.querySelectorAll('button:not([disabled])'), fermerBtn];
        const i = f.indexOf(document.activeElement);
        const j = ev.shiftKey ? (i <= 0 ? f.length - 1 : i - 1) : (i < 0 || i >= f.length - 1 ? 0 : i + 1);
        f[j].focus();
        return;
      }
    }
  });
  // filet : un focus parti derrière la fenêtre (clic, lecteur d'écran) revient au champ
  document.addEventListener('focusin', (ev) => {
    if (!ouverte || boite.contains(ev.target) || dialogueOuvert()) return;
    champ.focus();
  });
  // le survol choisit, sans faire défiler (mousemove : une liste redessinée sous
  // une souris immobile ne doit pas déplacer la sélection)
  liste.addEventListener('mousemove', (ev) => {
    const o = ev.target.closest ? ev.target.closest('[role="option"]') : null;
    if (!o) return;
    const i = +o.dataset.i;
    if (i !== actif && options[i]) choisir(i, false);
  });
  // le clic ne doit pas retirer le focus du champ
  liste.addEventListener('mousedown', (ev) => { if (ev.target.closest && ev.target.closest('[role="option"]')) ev.preventDefault(); });
  liste.addEventListener('click', (ev) => {
    const o = ev.target.closest ? ev.target.closest('[role="option"]') : null;
    if (!o) return;
    const i = +o.dataset.i;
    if (options[i]) activer(options[i]);
  });
  fermerBtn.addEventListener('click', () => fermer());
  // un clic À CÔTÉ de la fenêtre la ferme — pas une sélection de texte commencée
  // dedans et relâchée dehors
  let pressionSurVoile = false;
  voile.addEventListener('mousedown', (ev) => { pressionSurVoile = ev.target === voile; });
  voile.addEventListener('click', (ev) => { if (ev.target === voile && pressionSurVoile) fermer(); pressionSurVoile = false; });
  // la molette hors de la liste ne fait pas défiler la page derrière
  voile.addEventListener('wheel', (ev) => { if (!liste.contains(ev.target) && !apercu.contains(ev.target)) ev.preventDefault(); }, { passive: false });

  function estSaisie(cible) {
    if (!cible || cible === document.body || cible === document.documentElement) return false;
    if (cible.isContentEditable) return true;
    const tag = cible.tagName;
    if (tag === 'TEXTAREA' || tag === 'SELECT') return true;
    if (tag !== 'INPUT') return false;
    return !/^(checkbox|radio|button|submit|reset|range|color|file|image)$/i.test(cible.type || 'text');
  }
  document.addEventListener('keydown', (ev) => {
    if (ev.defaultPrevented || ev.isComposing) return;
    const k = ev.key;
    // Ctrl+K (Cmd+K sur Mac) ; AltGr vaut Ctrl+Alt sous Windows : exclu
    if ((ev.ctrlKey || ev.metaKey) && !ev.altKey && !ev.shiftKey && (k === 'k' || k === 'K')) {
      if (!ouverte && dialogueOuvert()) return;
      ev.preventDefault();
      ouvrir();
      return;
    }
    // « / » : seulement hors d'un champ, où il doit rester un caractère comme un autre
    if (k === '/' && !ev.ctrlKey && !ev.metaKey && !ev.altKey && !ouverte && !estSaisie(ev.target) && !dialogueOuvert()) {
      ev.preventDefault();
      ouvrir();
    }
  });

  /* ?recherche=texte : ouvre la palette pré-remplie (captures, liens envoyés à
     un collègue). On attend le premier état : avant lui, la page est encore
     masquée derrière l'écran de chargement, ou derrière la connexion. */
  const demandee = new URLSearchParams(location.search).get('recherche');
  if (demandee !== null) {
    const debut = Date.now();
    const tenter = () => {
      if (etatCourant() && !dialogueOuvert()) { ouvrir(demandee); return; }
      if (Date.now() - debut < 120000) setTimeout(tenter, 150);
    };
    tenter();
  }

  window.PhareRecherche = {
    ouvrir: (t) => ouvrir(t), fermer: () => fermer(), estOuverte: () => ouverte,
    chercher, normaliser, analyser
  };
})();
