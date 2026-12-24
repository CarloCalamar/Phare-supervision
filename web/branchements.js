/* (lot 205, 03/12) LA VUE « BRANCHEMENTS » D'UN BÂTIMENT — « le schéma de la 1re version, pour tous les bâtiments, à la place
   de Branchements ; à la souris on peut déplacer les équipements et ajouter des encarts pour placer les baies et les
   équipements dedans, les liens entre les équipements bougeant dynamiquement ». Choisi sur le plan du lycée de Kerbernez :
   - chaque switch en FAÇADE, port par port : la couleur d'un port = son VLAN natif, la barrette du bas = ses VLAN étiquetés,
     pointillés = rien de branché, ▲ = vers l'amont ; les autres équipements de baie (routeurs, serveurs, NAS, onduleurs,
     autocoms…) en cartes ;
   - les CÂBLES tirés d'un port à l'autre (LLDP, contrôleur UniFi, tables MAC), couleur du VLAN natif, épaisseur du débit,
     une pastille numérotée + le débit sur chacun ; le tableau des liaisons dessous (VLAN, « mêmes réglages aux deux
     bouts ») ; le tableau des ports du switch choisi (réglage, natif, étiquetés, ce qui y est branché) ;
   - la DISPOSITION (place des équipements, baies) est commune à tous et gardée par bâtiment (/api/disposition) ;
     « Modifier la disposition » : glisser un équipement, « + Baie » pour un encart (nom, taille, déplacé avec son contenu),
     « Disposition automatique », « Enregistrer ». Sans place enregistrée, les équipements se rangent en rangées depuis le
     routeur. Tout texte venu du réseau passe par textContent. */
(() => {
  'use strict';
  const el = (t, c, txt) => { const e = document.createElement(t); if (c) e.className = c; if (txt != null) e.textContent = txt; return e; };
  const SVG = 'http://www.w3.org/2000/svg';
  // les équipements « de baie » (le reste — postes, bornes, imprimantes — se lit sur les ports)
  const TYPES_BAIE = new Set(['Routeur', 'Pare-feu', 'Equipement reseau', 'Serveur Windows', 'Serveur Linux', 'Serveur web', 'Hyperviseur',
    'NAS / stockage', 'NAS', 'Onduleur', 'Serveur telephonie', 'Interface de gestion']);
  const ICO = { 'Routeur': '⇆', 'Pare-feu': '🛡️', 'Serveur Windows': '🗄️', 'Serveur Linux': '🐧', 'Serveur web': '🌐', 'Hyperviseur': '▦',
    'NAS / stockage': '💾', 'NAS': '💾', 'Onduleur': '🔋', 'Serveur telephonie': '☎️', 'Interface de gestion': '🔧', 'Equipement reseau': '🔀',
    'Borne Wi-Fi': '📶', 'Imprimante': '🖨️', 'Camera': '📷', 'Telephone IP': '📞', 'Appel malade': '🔔', 'Automate GTC': '🌡️', 'Televiseur': '📺',
    'Affichage dynamique': '🖥️', 'Poste Windows': '💻', 'Machine Windows': '💻', 'Hote Linux / SSH': '🐧', 'Equipement metier': '⚙️', 'Passerelle LoRaWAN': '📡', 'Terminal de paiement': '💳',
    'Controleur de domaine': '🔑', 'Base de donnees': '🛢️', 'Alarme': '🚨' };
  // (lot 227, « les copieurs à rajouter à tous les plans des sites, et autre équipement qui te semble utile, et pouvoir filtrer
  // les équipements qu'on souhaite voir ») les FAMILLES du schéma : chacune se montre ou se cache d'un clic dans la légende
  // (choix retenu sur ce poste). Les switchs et le routeur restent toujours. Montrées d'office : réseau, bornes, serveurs,
  // téléphonie, copieurs, onduleurs, gestion ; cachées d'office (une case à cocher) : caméras, bâtiment, écrans, métier.
  const FAMILLES = [
    { cle: 'bornes', nom: 'Bornes Wi-Fi', types: ['Borne Wi-Fi'] },
    { cle: 'serveurs', nom: 'Serveurs', types: ['Serveur Windows', 'Serveur Linux', 'Serveur web', 'Hyperviseur', 'Controleur de domaine', 'Base de donnees', 'NAS / stockage', 'NAS'], ajout: true },
    { cle: 'telephonie', nom: 'Téléphonie', types: ['Serveur telephonie'] },
    { cle: 'copieurs', nom: 'Copieurs', un: 'copieur', types: ['Imprimante'], ajout: true, grouper: true },
    { cle: 'energie', nom: 'Onduleurs', types: ['Onduleur'] },
    { cle: 'gestion', nom: 'Gestion (iLO…)', types: ['Interface de gestion'] },
    { cle: 'cameras', nom: 'Caméras', un: 'caméra', types: ['Camera'], ajout: true, cache: true, grouper: true },
    { cle: 'batiment', nom: 'Bâtiment (GTC, alarme, appel malade)', un: 'équipement du bâtiment', types: ['Automate GTC', 'Alarme', 'Appel malade'], ajout: true, cache: true, grouper: true },
    { cle: 'ecrans', nom: 'Écrans', un: 'écran', types: ['Televiseur', 'Affichage dynamique'], ajout: true, cache: true, grouper: true },
    { cle: 'metier', nom: 'Métier (paiement…)', un: 'équipement métier', types: ['Equipement metier', 'Terminal de paiement'], ajout: true, cache: true, grouper: true },
    // (ADRIA, « pourquoi ma passerelle LoRaWAN n'apparaît pas sur le plan ? » ; « une catégorie passerelle LoRaWAN plutôt ») les
    // passerelles des capteurs : montrées d'office, et au plan même sans prise connue (il n'y en a que deux)
    { cle: 'lorawan', nom: 'Passerelles LoRaWAN', un: 'passerelle LoRaWAN', types: ['Passerelle LoRaWAN'], ajout: true },
    { cle: 'autres', nom: 'Autres suivis', types: [] }
  ];
  const familleDe = (m) => { if (/^(Routeur|Pare-feu|Equipement reseau)$/.test(String(m.type || ''))) return 'reseau'; const f = FAMILLES.find(x => x.types.includes(String(m.type || ''))); return f ? f.cle : 'autres'; };
  const TYPES_AJOUT = new Set(FAMILLES.filter(f => f.ajout).flatMap(f => f.types));
  const famillesCachees = () => new Set(lsLire('phare-bx-familles-cachees', FAMILLES.filter(f => f.cache).map(f => f.cle)));
  // (lot 206, « on peut rajouter les équipements surveillés qui apparaissent sur le plan ») : de baie, ou surveillé
  // (lot 209, « les bornes Wi-Fi sur le plan, et tout équipement mis en important ») : les bornes, et ce qui est important (la
  // case de la fiche, ou l'importance que Phare donne à un switch qui dessert des bornes) ou suivi de près
  const important = (m) => m.important === true || (m.important !== false && !!(m.importance || ''));
  // (ADRIA) et toute machine virtuelle d'un hyperviseur : un poste virtuel (WIN11_Talend) fait partie du serveur qui le porte
  const auSchema = (m) => TYPES_BAIE.has(m.type) || TYPES_AJOUT.has(m.type) || !!m.surveille || m.type === 'Borne Wi-Fi' || important(m) || !!m.epingle || !!m.hoteVm;
  // les couleurs des VLAN, dans l'ordre de leurs numéros (les mêmes que le plan du lycée de Kerbernez pour 1 et la suite)
  // (lot 209, « une autre couleur pour le VLAN 29, on dirait un port éteint en gris ») la 6e teinte n'est plus le gris ardoise
  // (#64748b) mais un ocre : la candidate la plus éloignée des 9 autres en vision normale (ΔE 16,4) qui reste lisible sur les
  // deux fonds (contraste 3,6 en sombre, 4,6 en clair) — calculé (OKLab, simulation Machado), pas choisi à l'œil
  // (lot 212) le CODE COULEUR DE LA FONDATION : les VLAN reconnus à leur nom (téléphonie vert, usagers violet, NAC rouge) ; les
  // câbles de rocade en bleu et ceux qui alimentent en PoE en jaune (variables CSS --bx-rocade, --bx-poe : un ton par thème).
  // Les autres VLAN : cyan foncé, rose, orange, fuchsia, brun, framboise, sarcelle — calculées (OKLab, simulation Machado)
  // pour rester loin du code : ΔE 10 à 37 face à lui, contraste ≥ 2,5 sur les deux fonds
  // (lot 212) les formats de feuille proposés à l'impression, en paysage (mm)
  const PAPIERS = { A4: { l: 297, h: 210 }, A3: { l: 420, h: 297 } };
  const VLAN_ROLES =[[/t[ée]l[ée]phon|\bvoip\b|\bvoice\b|\btoip\b/i, '#16a34a'], [/invit|usager|guest|visiteur/i, '#8b5cf6'], [/\bnac\b/i, '#dc2626']];
  // (ADRIA, modification locale, « des couleurs pour les VLAN, tout gris difficile de s'y retrouver » ; « beaucoup qui tirent vers
  // le bleu / vert ») 18 teintes au lieu de 7 : au-delà du 7e VLAN, tout était gris (#94a3b8, la couleur d'un port éteint). Les 10
  // premières (les 10 VLAN de l'ADRIA) : un seul vert, un seul cyan — le bleu est aux rocades, l'or au PoE —, le reste dans les
  // violets, oranges, rouges, roses et bruns, en alternant clair et foncé ; au-delà de 18, la palette reboucle
  const PALETTE = ['#7e22ce', '#f97316', '#c81e1e', '#15803d', '#db2777', '#7c2d12', '#0e7490', '#c026d3', '#b45309', '#9f1239',
    '#65a30d', '#6d28d9', '#0d9488', '#e11d48', '#4338ca', '#be185d', '#86198f', '#047857'];
  // (lot 226) l'icône d'un hyperviseur : un serveur en baie (trois tiroirs, leurs voyants), à la couleur du texte
  const icoServeur = () => {
    const s = document.createElementNS(SVG, 'svg'); s.setAttribute('viewBox', '0 0 20 20'); s.setAttribute('width', '20'); s.setAttribute('height', '20');
    s.setAttribute('aria-hidden', 'true'); s.setAttribute('class', 'bx-ic-svg');
    s.innerHTML = '<g fill="none" stroke="currentColor" stroke-width="1.5"><rect x="2.5" y="2" width="15" height="4.6" rx="1.2"/><rect x="2.5" y="7.7" width="15" height="4.6" rx="1.2"/><rect x="2.5" y="13.4" width="15" height="4.6" rx="1.2"/></g>'
      + '<g fill="#16a34a"><circle cx="5.4" cy="4.3" r="1"/><circle cx="5.4" cy="10" r="1"/><circle cx="5.4" cy="15.7" r="1"/></g>'
      + '<path d="M9 4.3h6M9 10h6M9 15.7h6" stroke="currentColor" stroke-width="1.2" stroke-linecap="round"/>';
    return s;
  };
  // (lot 226) un appareil que le contrôleur UniFi connaît sous un nom de standard téléphonique (l'autocom de la DG)
  const AUTOCOM_RE = /autocom|\bi?pbx\b|\boxe\b|standard t[ée]l|mivoice|\bmx-?one\b/i;
  // (lot 235, « je n'ai pas l'autocom pour RHJ ? … je veux qu'il apparaisse ») un autocom que personne n'a nommé dans le
  // contrôleur : un appareil MITEL, SEUL dans le VLAN de la téléphonie (ni VLAN 1, ni étiqueté), que le switch n'alimente pas —
  // un téléphone Mitel est en PoE, avec le VLAN 100 étiqueté pour le PC branché derrière lui. Compté sur tout le parc le 04/12 :
  // trois prises, les trois autocoms Mitel des switchs relevés (DG : port 7 de SW0108, déjà nommé ; RHJ : port 2 de SW1003 ;
  // Ty Massé : port 4), aucun téléphone. Son nom, son adresse et son état : ceux de l'autocom que Phare suit pour ce site (par
  // sa page d'administration), quand il n'y en a qu'un.
  const MITEL_RE = /^(00:08:5d|08:00:0f)/;
  const telSite = { vlan: 100, ici: [], tous: [] };   // posé par vue() (app.js : telephonieDuSite)
  const autocomSuivi = (ip) => (ip && telSite.tous.find(a => a && a.ip === ip)) || null;
  // (lot 240, Centre de santé de Concarneau) un switch SANS VLAN de téléphonie (SW01SPARE6 : VLAN 1, 22, 29 ; ses téléphones Mitel
  // en 172.16.45.x sur le VLAN 1) : la téléphonie y passe dans le VLAN natif. Et un autocom peut porter deux adresses sur sa prise
  // (deux interfaces : à la DG, 172.16.1.1 et .2 sur le port 7) — lues par la table d'adresses d'un switch SNMP (p.vus)
  const aVlanTel = (vlans) => (Array.isArray(vlans) ? vlans : []).some(v => v && (+v.id === +telSite.vlan || /t[ée]l[ée]phon|voix|voice|toip/i.test(String(v.nom || ''))));
  function autocomsDuPort(p, vlansSwitch) {
    if (!p) return [];
    const nommes = (Array.isArray(p.hors) ? p.hors : []).filter(h => h && AUTOCOM_RE.test(String(h.nom || '')));
    if (nommes.length) return nommes.map(h => Object.assign({}, h, { suivi: autocomSuivi(h.ip) }));
    const vus = (Array.isArray(p.vus) ? p.vus : []).map(v => String(v && v.mac || '').toLowerCase()).filter(Boolean);
    const mac = String(p.macVue || '').toLowerCase() || (vus.length && vus.length <= 2 && vus.every(m => MITEL_RE.test(m)) ? vus[0] : '');
    const vlanOk = +p.vlanNatif === +telSite.vlan || (vlansSwitch !== undefined && !aVlanTel(vlansSwitch));
    if (!p.up || p.uplink || poeDe(p) || !MITEL_RE.test(mac) || !vlanOk || (Array.isArray(p.vlansEtiq) && p.vlansEtiq.length)) return [];
    const a = telSite.ici.length === 1 ? telSite.ici[0] : null;
    return [{ nom: a && a.nom ? a.nom : 'Autocom', ip: a ? a.ip : '', mac, fabricant: 'Mitel', vlan: +p.vlanNatif, deduit: true, suivi: a }];
  }
  const GRILLE = 10, MARGE = 70;
  const BUDGET_TRACES = 150000;   // (lot 225) tracés essayés par dessin, au plus (voir chercher)
  const fr1 = (x) => (Math.round(x * 10) / 10).toLocaleString('fr-FR');
  const vitesse = (v) => !v ? '' : v >= 1000 ? fr1(v / 1000) + ' Gb/s' : v + ' Mb/s';
  const court = (n) => (typeof portCourt === 'function' ? portCourt(n) : String(n || ''));   // eslint-disable-line no-undef
  // (ADRIA, modification locale) le nom DÉCLARÉ d'abord pour une machine (« Imprimante Zebra ZD421 », pas le nom périmé du DNS
  // inverse) ; les équipements réseau et les bornes gardent leur nom
  const nomDe = (m) => (m.nomAdressage && !/^(Routeur|Pare-feu|Equipement reseau|Borne Wi-Fi)$/.test(String(m.type || ''))) ? String(m.nomAdressage)
    : m.nom ? (typeof nomCourt === 'function' ? nomCourt(m) : String(m.nom).split('.')[0]) : (m.ip || '');   // eslint-disable-line no-undef
  const etatDe = (m) => { try { return typeof etatPlan === 'function' ? etatPlan(m) : (m.etat === 'ok' ? 'ok' : 'inconnu'); } catch (e) { return 'inconnu'; } };   // eslint-disable-line no-undef
  /* (lot 257, « quand un équipement tombe, sur le plan le mettre en rouge clignotant, et tous les équipements impactés derrière »)
     CE QUI EST TOMBÉ, ET CE QUI EST COUPÉ DERRIÈRE. Tombé : un équipement surveillé qui ne répond plus (ou une borne, un
     équipement d'infrastructure muet depuis moins de 24 h — un vieil appareil jamais retiré ne clignote pas, ni celui que Phare
     croit remplacé). Coupé derrière : ce qui n'atteint plus le routeur qu'en passant par lui, d'après les câbles du schéma —
     un équipement relié aussi par ailleurs (boucle, deuxième lien) n'en est pas. Ce que Phare a encore vu répondre APRÈS la
     panne n'est pas coupé, quoi qu'en disent les câbles (un switch dont seule l'administration ne répond plus). */
  const alertesDe = (ip) => { try { return typeof alertesDeMachine === 'function' ? (alertesDeMachine(ip) || []) : []; } catch (e) { return []; } };   // eslint-disable-line no-undef
  const machineTombee = (m) => {
    if (!m || m.etat !== 'injoignable' || m.horsService) return null;
    if (m.unifi && (+m.unifi.derriere > 0 || m.unifi.repondEncore)) return null;   // perdu de vue par son contrôleur, mais il fonctionne
    const al = alertesDe(m.ip).filter(a => a.type === 'injoignable');
    if (al.length && !al.some(a => a.gravite === 'critique')) return null;   // « remplacé ? »
    const vu = m.dernierVu ? new Date(m.dernierVu).getTime() : 0;
    if (!m.surveille && !(etatDe(m) === 'muet' && vu && Date.now() - vu < 86400000)) return null;
    const al0 = al[0], t = al0 && al0.depuis ? new Date(al0.depuis).getTime() : 0;
    return { vu: vu || 0, depuis: t || vu || 0, pris: al.length > 0 && al.every(a => a.acquitte || a.silence) };
  };
  function calculerPannes(M, frais) {
    const de = (m) => (m && m.ip && frais.get(m.ip)) || m;
    const tombe = (n) => {
      if (n.groupe) { const l = n.groupe.map(m => machineTombee(de(m))); return l.length && l.every(Boolean) ? l[0] : null; }
      if (n.box || n.tiers || n.nonGere) return null;
      if (n.adresses && n.adresses.length > 1) {   // la carte du routeur réunit ses adresses (nominal, secours, virtuelle) : tombé si aucune de celles que l'on surveille ne répond
        const l = n.adresses.map(ip => frais.get(ip) || (M.parIp.get(ip) === n && n.m.ip === ip ? n.m : null)).filter(Boolean);
        const sv = l.filter(m => m.surveille), ref = sv.length ? sv : l;
        return ref.some(m => m.etat === 'ok') ? null : (ref.map(machineTombee).find(Boolean) || null);
      }
      if (n.hors) return n.suivi && n.suivi.etat === 'alerte' ? { vu: 0, depuis: n.suivi.depuis ? new Date(n.suivi.depuis).getTime() : 0, pris: false } : null;
      return machineTombee(de(n.m));
    };
    const bas = new Map(); for (const n of M.noeuds) { const t = tombe(n); if (t) bas.set(n.ip, t); }
    const res = { sources: [], derriere: new Map(), bas, partiel: new Map() };   // derriere : ip -> ip de la source ; partiel : ip -> { source, vlans }
    if (!bas.size) return res;
    const voisins = new Map(M.noeuds.map(n => [n.ip, new Set()]));
    for (const c of M.cables.concat(M.virtuels || [])) if (voisins.has(c.a) && voisins.has(c.b)) { voisins.get(c.a).add(c.b); voisins.get(c.b).add(c.a); }
    const noeudDe = new Map(M.noeuds.map(n => [n.ip, n]));
    const t0 = Math.max(...[...bas.values()].map(t => t.vu));
    // « encore vu après » : plus d'une minute après la dernière réponse de l'équipement tombé, ET il y a moins de 4 min (à l'heure
    // de Phare : la réponse la plus récente de tout le parc) — un poste lu une fois l'heure, juste avant la panne, ne prouve rien
    // (lot 261 : sur la télé, qui ne lit pas tout le parc, celles du bâtiment)
    let maintenant = 0; for (const m of frais.values()) if (m.dernierVu) maintenant = Math.max(maintenant, new Date(m.dernierVu).getTime() || 0);
    const enVie = (m) => { m = de(m); if (!m || m.etat !== 'ok' || !m.dernierVu || !t0) return false; const v = new Date(m.dernierVu).getTime(); return v > t0 + 60000 && maintenant - v < 240000; };
    const vivant = (n) => n.groupe ? n.groupe.some(enVie) : enVie(n.m);
    // ce qui est atteint : depuis le routeur (sinon le switch principal), et depuis tout ce qui a répondu après la panne
    const estSortie = (n) => !n.box && /^(Routeur|Pare-feu)$/.test(String(n.m.type || ''));
    const sorties = M.noeuds.filter(estSortie);
    const departs = sorties.length ? sorties : M.noeuds.filter(n => n.facade && n.m.roleReseau === 'maitre').slice(0, 1);
    const atteints = new Set(), file = M.noeuds.filter(n => !bas.has(n.ip) && (departs.includes(n) || vivant(n))).map(n => n.ip);
    // le réseau ne passe pas À TRAVERS un serveur ou une imprimante, même reliés à deux switchs : on s'arrête à eux (un
    // hyperviseur mène à ses machines virtuelles). Un appareil vivant relié d'un seul câble prouve, lui, que son switch marche.
    const passe = (n) => !!(n && (n.facade || n.nonGere || n.box || /^(Routeur|Pare-feu|Equipement reseau|Borne Wi-Fi)$/.test(String((n.m || {}).type || ''))));
    const vms = new Map(); for (const c of (M.virtuels || [])) { if (!vms.has(c.a)) vms.set(c.a, new Set()); vms.get(c.a).add(c.b); }
    const departsIp = new Set(file);
    for (const ip of file) atteints.add(ip);
    while (file.length) {
      const ip = file.shift(), n = noeudDe.get(ip), v0 = voisins.get(ip);
      const suivants = passe(n) ? v0 : (departsIp.has(ip) && v0.size === 1) ? v0 : (vms.get(ip) || []);
      for (const v of suivants) if (!atteints.has(v) && !bas.has(v)) { atteints.add(v); file.push(v); }
    }
    // la panne d'origine : celle qui touche ce qui marche encore ; les autres tombés sont derrière elle
    let src = [...bas.keys()].filter(ip => [...voisins.get(ip)].some(v => atteints.has(v)) || departs.some(n => n.ip === ip));
    const vus = new Set(src), suite = src.map(ip => [ip, ip]);
    const etendre = () => { while (suite.length) { const [ip, s] = suite.shift(); for (const v of voisins.get(ip)) if (!vus.has(v) && !atteints.has(v)) { vus.add(v); res.derriere.set(v, s); suite.push([v, s]); } } };
    etendre();
    const sortieBas = departs.length && departs.every(n => bas.has(n.ip)) ? departs[0].ip : '';
    if (sortieBas) for (const n of M.noeuds) if (!vus.has(n.ip) && !atteints.has(n.ip) && !n.box) { vus.add(n.ip); res.derriere.set(n.ip, sortieBas); suite.push([n.ip, sortieBas]); etendre(); }   // le routeur du bâtiment : tout passe par lui, même sans câble connu
    for (const ip of bas.keys()) if (!vus.has(ip)) { vus.add(ip); src.push(ip); suite.push([ip, ip]); etendre(); }   // un morceau sans lien connu avec le routeur
    // le compte : les équipements du plan, et ceux qui n'y sont pas (postes, imprimantes…) branchés sur les switchs coupés
    const ipsAtteintes = new Set(); for (const n of M.noeuds) if (atteints.has(n.ip)) for (const ip of [n.ip, ...(n.adresses || []), ...(n.groupe || []).map(m => m.ip)]) ipsAtteintes.add(ip);
    for (const s of src) {
      const n = noeudDe.get(s), coupes = new Map();
      const ajouter = (m, ip, nom) => { if (ip !== s && !ipsAtteintes.has(ip) && !coupes.has(ip) && !(m && enVie(m))) coupes.set(ip, nom); };
      for (const x of M.noeuds) {
        if (x.ip !== s && res.derriere.get(x.ip) !== s) continue;
        if (x.groupe) for (const m of x.groupe) ajouter(m, m.ip, nomDe(m)); else if (x.ip !== s) ajouter(x.m, x.ip, x.titre || nomDe(x.m));
        if (x.facade) for (const [k, l] of M.occupants) if (k.startsWith(x.ip + '|')) for (const m of l) ajouter(m, m.ip, nomDe(m));
      }
      res.sources.push({ ip: s, n, t: bas.get(s), coupes: [...coupes].map(([ip, nom]) => ({ ip, nom })), partiels: [] });
    }
    // (lot 260, « je ne pouvais plus savoir que j'avais cet équipement derrière, qui ne fonctionnait plus pour le VLAN 4 de
    // déploiement ») TOUCHÉ EN PARTIE : un serveur, une VM… qui répond encore par un autre câble, mais perd celui-ci — et les
    // VLAN qu'aucun autre de ses câbles ne porte. Pas les switchs ni le routeur : ils perdent une branche, pas un service.
    const mort = (ip) => vus.has(ip), vlansDe = (c) => [c.natif, ...(c.etiq || [])].filter(v => v != null).map(Number);
    const noter = (ip, mortIp, vl) => {
      const p = res.partiel.get(ip) || { source: res.derriere.get(mortIp) || mortIp, vlans: new Set() };
      for (const v of vl) p.vlans.add(v); res.partiel.set(ip, p);
    };
    for (const n of M.noeuds) {
      if (mort(n.ip) || passe(n)) continue;
      const mien = M.cables.filter(c => c.a === n.ip || c.b === n.ip), autre = (c) => c.a === n.ip ? c.b : c.a;
      const perdus = mien.filter(c => mort(autre(c))); if (!perdus.length) continue;
      const reste = new Set(mien.filter(c => !mort(autre(c))).flatMap(vlansDe));
      for (const c of perdus) noter(n.ip, autre(c), vlansDe(c).filter(v => !reste.has(v)));
    }
    for (const v of (M.virtuels || [])) if (!mort(v.b)) for (const x of (v.cartes || [])) if (mort(x.switchIp)) noter(v.b, x.switchIp, x.natif != null ? [+x.natif] : []);
    for (const [ip, p] of res.partiel) { const s = res.sources.find(x => x.ip === p.source), n = noeudDe.get(ip); if (s && n) s.partiels.push({ ip, nom: n.titre || nomDe(n.m), vlans: [...p.vlans].sort((a, b) => a - b) }); }
    return res;
  }
  /* (lot 269, « si je coche boucle sur les switchs, tu me mets la pop-up télé avec le plan aussi, et où est la boucle qui clignote en
     rouge sur le lien qui la cause ») LES BOUCLES EN COURS sur les switchs du plan, d'après leurs alertes (ni prises en charge, ni en
     silence : un lien de secours voulu, que l'on a acquitté, ne clignote pas). Quatre sortes :
       - « port-boucle » : un câble entre deux prises du MÊME switch — p et q, ses deux prises (q inconnue : on ne sait que l'une) ;
       - « port-stp » : une prise bloquée par le spanning-tree — le câble du plan qui en part (cable), sinon, quand le plan n'en
         montre qu'un entre ces deux switchs, celui qu'il faut y ajouter (lien), sinon la prise seule. vers : l'autre bout ;
       - (lot 270, « ajoute entre tous les switchs ») « port-double » : plusieurs câbles entre deux switchs ; « port-anneau » : des
         switchs qui se tiennent en rond. Leurs câbles sont dans la valeur de l'alerte (« ip:prise~ip:prise;… »).
     cables : tous ceux du plan qui clignotent ; liens : ceux qu'il y ajoute ; prises : [ip, prise], cerclées ; ips : ses switchs. */
  function calculerBoucles(M) {
    const res = [], vus = new Set();
    const portDe = (n, r) => { r = String(r == null ? '' : r).trim(); return !r ? null : n.ports.find(p => String(p.nom) === r) || n.ports.find(p => String(p.index) === r) || n.ports.find(p => court(p.nom) === court(r)) || null; };
    for (const n of M.noeuds) if (n.facade) for (const a of new Set([n.ip, ...(n.adresses || [])].flatMap(alertesDe))) {
      const x = /^port-(boucle|stp|double|anneau)-(.+)$/.exec(String(a.type || ''));
      if (!x || a.acquitte || a.silence || vus.has(n.ip + a.type)) continue;
      vus.add(n.ip + a.type);
      const b = { ip: n.ip, n, type: x[1], num: x[2], p: n.ports.find(p => String(p.index) === x[2]) || null, q: null, cable: null, lien: null, vers: null, cables: [], liens: [], prises: [], ips: [n.ip], depuis: a.depuis ? new Date(a.depuis).getTime() || 0 : 0 };
      if (b.type === 'boucle') {
        const m = /^Ports (.+?) et (.+?) câblés/.exec(String(a.raison || ''));
        if (m) { b.p = portDe(n, m[1]) || b.p; b.q = portDe(n, m[2]); } else if (b.p) b.q = portDe(n, b.p.boucle);
        if (b.q === b.p) b.q = null;
      } else if (b.type === 'double' || b.type === 'anneau') {
        for (const t of String(a.valeur || '').split(';')) {
          const z = /^([\d.]+):(\d+)~([\d.]+):(\d+)$/.exec(t.trim()), A = z && M.parIp.get(z[1]), B = z && M.parIp.get(z[3]);
          if (!A || !B || !A.facade || !B.facade) continue;
          const pa = A.ports.find(p => String(p.index) === z[2]) || null, pb = B.ports.find(p => String(p.index) === z[4]) || null;
          const entre = M.cables.filter(c => (c.a === A.ip && c.b === B.ip) || (c.a === B.ip && c.b === A.ip));
          if (pa) b.prises.push([A.ip, pa]); if (pb) b.prises.push([B.ip, pb]);
          for (const k of [A.ip, B.ip]) if (!b.ips.includes(k)) b.ips.push(k);
          const sur = (c, ip, p) => { const q = c.a === ip ? c.pa : c.pb; return !!q && !!p && +q.index === +p.index; };
          const c = entre.find(k => sur(k, A.ip, pa) || sur(k, B.ip, pb)) || (b.type === 'anneau' ? entre[0] : null);
          if (c) { if (!b.cables.includes(c)) b.cables.push(c); }
          else b.liens.push({ a: A.ip, b: B.ip, pa, pb, boucle: true, natif: null, etiq: [], vitesse: (pa && pa.vitesse) || null, sources: [] });
        }
        b.nb = b.cables.length + b.liens.length;
        if (b.type === 'double') b.vers = M.parIp.get(b.ips.find(k => k !== n.ip) || '') || null;
      } else if (b.p) {
        const porte = (q) => !!q && (+q.index === +b.p.index || (q.agregat && [].concat(q.agregat.ports || []).map(Number).includes(+b.p.index)));
        b.cable = M.cables.find(c => (c.a === n.ip && porte(c.pa)) || (c.b === n.ip && porte(c.pb))) || null;
        if (b.cable) b.vers = M.parIp.get(b.cable.a === n.ip ? b.cable.b : b.cable.a) || null;
        else {
          const v = ((n.d && n.d.voisins) || []).find(w => String(w.ifIndex) === String(b.p.index)), mac = String(b.p.voisinMac || (v && v.mac) || '').toLowerCase();
          const autre = M.parIp.get(b.p.voisinIp || '') || (v && M.parIp.get(v.ip || '')) || (mac && M.noeuds.find(k => String(k.m.mac || '').toLowerCase() === mac)) || null;
          if (autre && autre !== n) { b.vers = autre; b.lien = { a: n.ip, b: autre.ip, pa: b.p, pb: portDe(autre, b.p.voisinPort || (v && v.portDistant)), boucle: true, natif: null, etiq: [], vitesse: b.p.vitesse || null, sources: [] }; }
        }
      }
      if (b.cable) b.cables.push(b.cable); if (b.lien) b.liens.push(b.lien);
      if (!b.prises.length) { if (b.p) b.prises.push([n.ip, b.p]); if (b.q) b.prises.push([n.ip, b.q]); if (b.lien && b.lien.pb) b.prises.push([b.lien.b, b.lien.pb]); }
      res.push(b);
    }
    return res;
  }
  const numIp = (ip) => String(ip).split('.').reduce((a, b) => a * 256 + (+b || 0), 0);
  const virtuelle = (mac) => /^(00[:-]00[:-]5e[:-]00[:-]0[12]|00[:-]00[:-]0c[:-]07[:-]ac|00[:-]00[:-]0c[:-]9f[:-]f)/i.test(String(mac || ''));
  // (lot 224, « 3 équipements branchés sur un seul port ? ») une machine virtuelle se reconnaît à sa MAC : VMware, Hyper-V,
  // KVM / Proxmox, Xen, VirtualBox, Parallels. Sur la prise d'un hyperviseur, elle passe par SON câble.
  const macDeVm = (mac) => /^(00[:-]0c[:-]29|00[:-]50[:-]56|00[:-]05[:-]69|00[:-]1c[:-]14|00[:-]15[:-]5d|52[:-]54[:-]00|00[:-]16[:-]3e|08[:-]00[:-]27|00[:-]1c[:-]42)/i.test(String(mac || ''));
  const estVm = (m) => !!m && m.type !== 'Hyperviseur' && !/^(Routeur|Pare-feu|Equipement reseau)$/.test(String(m.type || '')) && (macDeVm(m.mac) || !!m.hoteVm);   // (ADRIA) ou une VM connue de GLPI
  // ceux d'une prise, l'hyperviseur d'abord avec ses machines virtuelles : [{ m, vms }]
  const rangerOccupants = (o) => {
    const h = o.find(m => m.type === 'Hyperviseur');
    const vms = h ? o.filter(estVm) : [];
    return (h ? [{ m: h, vms }] : []).concat(o.filter(m => m !== h && !vms.includes(m)).map(m => ({ m, vms: [] })));
  };
  const physique = (p) => !/^(vlan|trk|lag|po\d|port-?channel|null|lo\d|loopback|cpu|mgmt|bridge|bond|br\d|tunnel)/i.test(String(p.nom || ''));
  const etiquettePort = (p) => { const n = court(p.nom); if (/^\d+$/.test(n)) return n; const m = n.match(/(\d+)\s*$/); return m ? (/^[A-Za-z]\d+$/.test(n) ? n : m[1]) : n.slice(0, 3); };
  const natifDe = (p) => { const s = [].concat(p.vlansSans ?? []); return s.length ? +s[0] : (p.vlanNatif != null && +p.vlanNatif > 0 ? +p.vlanNatif : null); };
  const etiqDe = (p) => [].concat(p.vlansEtiq ?? []).map(Number).filter(v => v > 0);
  // (ADRIA, modification locale) une PILE de switchs (IRF, stack) : le membre d'un port se lit dans son nom
  // (« GigabitEthernet3/0/12 » : membre 3). Sur la façade, un bloc par membre, numéroté, séparé des autres — dans le même cadre.
  const membrePile = (p) => { const m = String((p && p.nom) || '').match(/(\d+)\/\d+\/\d+\s*$/); return m ? +m[1] : null; };
  const pileDe = (n) => {
    if (!n || !Array.isArray(n.ports)) return null;
    if (n._pileDe === n.ports) return n._pile;
    const g = new Map();
    for (const p of n.ports) { const k = membrePile(p); const c = k == null || k === 0 ? 'autres' : k; if (!g.has(c)) g.set(c, []); g.get(c).push(p); }
    const num = [...g.keys()].filter(k => k !== 'autres');
    n._pileDe = n.ports;
    n._pile = num.length > 1 ? num.sort((a, b) => a - b).map(k => [k, g.get(k)]).concat(g.has('autres') ? [['autres', g.get('autres')]] : []) : null;
    return n._pile;
  };
  // la rangée d'un port sur la façade à deux rangées : 1 en haut, 2 en bas — comptée dans son membre pour une pile
  const rangPort = (n, p) => {
    const pl = pileDe(n);
    if (pl) { for (const [, l] of pl) { const j = l.indexOf(p); if (j >= 0) return (j % 2) + 1; } return 0; }
    const i = n.ports.indexOf(p); return i < 0 ? 0 : (i % 2) + 1;
  };
  // la colonne d'un port sur la façade, de gauche à droite (la disposition range les équipements dans cet ordre)
  const colonnePort = (n, p) => {
    const pl = n.ports.length > 12 ? pileDe(n) : null;
    if (pl) { let c0 = 1; for (const [, l] of pl) { const j = l.indexOf(p); if (j >= 0) return c0 + 1 + Math.floor(j / 2); c0 += 1 + Math.ceil(l.length / 2); } return 9999; }
    const i = n.ports.indexOf(p); return i < 0 ? 9999 : (n.ports.length > 12 ? Math.floor(i / 2) : i);
  };
  // (lot 212) une prise qui délivre du PoE (HP : drapeau poe ; UniFi : les watts) ; un équipement du réseau (bout de rocade)
  const poeDe = (p) => !!p && (p.poe === true || +p.poeW > 0);
  const enReseau = (n) => !!n && (n.facade || n.tiers || /^(Routeur|Pare-feu|Equipement reseau)$/.test(String(n.m.type || '')));
  const lsLire = (k, d) => { try { const v = localStorage.getItem(k); return v ? JSON.parse(v) : d; } catch (e) { return d; } };
  const lsEcrire = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) { /* navigation privée : sans mémoire */ } };

  // ------------------------------------------------------------------------- la disposition commune, par bâtiment ---
  // (lot 222) Ctrl+Z / Ctrl+Y pendant la modification d'une disposition : un seul écouteur pour la page, la vue en cours y
  // répond (chaque vue redessinée remplace la précédente)
  const raccourcisBx = { vue: null };
  document.addEventListener('keydown', (e) => { if (raccourcisBx.vue && raccourcisBx.vue(e)) e.preventDefault(); });
  const dispos = new Map();   // cle -> { etat: 'attente'|'pret'|'erreur', d: { equipements, baies, modifie }, modifiable }
  function lireDispo(cle, suite) {
    const x = dispos.get(cle);
    if (x && x.etat !== 'erreur') return x;
    const n = { etat: 'attente', d: { equipements: {}, baies: [] }, modifiable: false };
    dispos.set(cle, n);
    fetch('/api/disposition?cle=' + encodeURIComponent(cle), { cache: 'no-store' })
      .then(r => r.json()).then(j => { if (j && j.ok) { n.d = j.disposition || n.d; n.d.equipements = n.d.equipements || {}; n.d.baies = n.d.baies || []; n.modifiable = !!j.modifiable; n.etat = 'pret'; } else n.etat = 'erreur'; })
      .catch(() => { n.etat = 'erreur'; }).finally(() => { if (typeof suite === 'function') suite(); });
    return n;
  }

  // ------------------------------------------------------------------------------------------------- le modèle ---
  function modele(eqs, details, tous, famCachees) {
    const noeuds = [], parIp = new Map(), parMac = new Map();
    // (lot 209, « le VLAN 100, rien sur le routeur ? ») une adresse du routeur d'un AUTRE réseau (la téléphonie, 172.16.10.150)
    // branchée sur un switch du bâtiment : c'est le même routeur, par une autre prise (SW1003 port 23, au site 10)
    const ipsEqs = new Set(eqs.map(m => m.ip)), ipsSw = new Set(eqs.filter(m => m.type === 'Equipement reseau').map(m => m.ip));
    eqs = eqs.concat((tous || []).filter(m => m.type === 'Routeur' && !ipsEqs.has(m.ip) && m.branchement && ipsSw.has(m.branchement.switchIp)));
    for (const m of eqs) {
      if (!auSchema(m)) continue;
      const d = details.get(m.ip) || null;
      const ports = d && Array.isArray(d.ports) ? d.ports.filter(physique).sort((a, b) => (+a.index || 0) - (+b.index || 0)) : [];
      const n = { ip: m.ip, m, d, ports, facade: m.type === 'Equipement reseau' };
      noeuds.push(n); parIp.set(m.ip, n);
      if (m.mac) parMac.set(String(m.mac).toLowerCase(), n);
    }
    // (lot 206, « à la DG ce n'est pas très joli ») un même routeur sous plusieurs adresses — une par réseau du bâtiment, plus la
    // passerelle VRRP — : UNE carte, qui donne ses adresses. Même MAC réelle = même boîtier ; une passerelle VRRP (MAC
    // virtuelle) branchée sur la même prise qu'un routeur réel, c'est lui.
    // (lot 208, « pourquoi ils ne sont pas rattachés aux autres routeurs, à la DG ? ») les routeurs PAR BOÎTIER :
    //   - les passerelles VRRP (MAC virtuelle) d'un bâtiment : une carte « Passerelles VRRP », câblée là où on les voit ;
    //   - même MAC réelle = même boîtier ;
    //   - sans MAC (Phare ne les voit sur aucun port) : une adresse de même fin qu'un boîtier connu le rejoint
    //     (10.10.1.152 et 10.10.101.152 : « Rtr Nominal »), sinon un boîtier par fin d'adresse ;
    //   - un trait pointillé « groupe VRRP » relie les passerelles aux boîtiers des mêmes réseaux.
    // (lot 209, « c'est le même routeur, partout c'est un seul et unique routeur… il peut y avoir des branchements physiques
    // différents, comme à la DG ou avec la téléphonie en VLAN 100, mais c'est un seul routeur ») : TOUS les routeurs d'un
    // bâtiment font UNE carte — ses adresses (un réseau par VLAN, le Wi-Fi, la passerelle VRRP) —, et un câble par prise où on
    // le voit. Le pare-feu, lui, reste à part.
    const alias = new Map(), tousNoeuds = noeuds.slice();
    const routeurs = noeuds.filter(n => n.m.type === 'Routeur')
      .sort((a, b) => (!!b.m.branchement - !!a.m.branchement) || (virtuelle(a.m.mac) - virtuelle(b.m.mac)) || (!b.m.mac - !a.m.mac) || numIp(a.ip) - numIp(b.ip));
    const boites = new Map(), adrBoite = new Map();
    const ranger = (n, cle) => { if (!boites.has(cle)) { boites.set(cle, n); adrBoite.set(cle, [n.ip]); } else { alias.set(n.ip, boites.get(cle)); adrBoite.get(cle).push(n.ip); } };
    for (const n of routeurs) ranger(n, 'routeur');
    const principal = boites.get('routeur');
    if (principal) {
      // son nom : celui que l'on a donné à l'une de ses adresses (« Routeur Orange », « Rtr Nominal »…), sinon « Routeur »
      // (lot 226, « comment ça, Rtr Secours ? ») le nom du NOMINAL d'abord, puis un nom qui n'est ni le secours ni l'adresse
      // virtuelle (VIP) : la carte de la DG s'appelait « Rtr Secours », le premier nom trouvé (ses adresses ont une prise connue)
      const noms = routeurs.filter(n => n.m.nom && !/^\d{1,3}(\.\d{1,3}){3}$/.test(String(n.m.nom)));
      const nomme = noms.find(n => /nominal|principal|\bmain\b/i.test(n.m.nom)) || noms.find(n => !/secours|backup|spare|\bvip\b/i.test(n.m.nom)) || noms[0];
      principal.titre = nomme ? nomDe(nomme.m) : 'Routeur';
    }
    // (ADRIA, modification locale) un même serveur sous plusieurs adresses (« SRV-HOTE1 » et « SRV-HOTE1 (2e adresse) », l'adresse
    // du cluster Hyper-V portée par un nœud…) : UNE carte, qui donne ses adresses — comme le routeur ; chaque câble est gardé
    {
      // (ADRIA, « l'outil ne trouve pas 192.0.2.152 ? ») un serveur SANS NOM n'est regroupé avec personne : son « nom » est son
      // adresse, et la coupe au premier point (pour ôter le domaine) en faisait « 192 » — tous les serveurs sans nom du bâtiment
      // finissaient sur une seule carte (192.0.2.1, .2 et .152)
      const cleSrv = (m) => {
        const brut = String(m.nomAdressage || nomDe(m) || '').replace(/\s*\(.*$/, '').trim();
        if (!brut || brut === m.ip || /^\d{1,3}(\.\d{1,3}){3}$/.test(brut)) return '';
        return brut.split('.')[0].trim().toLowerCase();
      };
      const grp = new Map();
      for (const n of noeuds) {
        if (alias.has(n.ip) || !/^(Hyperviseur|Serveur|NAS)/.test(String(n.m.type || ''))) continue;
        const k = cleSrv(n.m); if (!k || /^\d{1,3}(\.\d{1,3}){3}$/.test(k)) continue;
        if (!grp.has(k)) grp.set(k, []); grp.get(k).push(n);
      }
      for (const l of grp.values()) {
        if (l.length < 2) continue;
        l.sort((a, b) => (/\(/.test(a.m.nomAdressage || '') - /\(/.test(b.m.nomAdressage || '')) || ((b.m.type === 'Hyperviseur') - (a.m.type === 'Hyperviseur')) || (!!b.m.branchement - !!a.m.branchement) || numIp(a.ip) - numIp(b.ip));
        for (const n of l.slice(1)) alias.set(n.ip, l[0]);
      }
    }
    if (alias.size) {
      for (const [ip, r] of alias) { r.adresses = r.adresses || [r.ip]; r.adresses.push(ip); parIp.set(ip, r); }
      for (let k = noeuds.length - 1; k >= 0; k--) if (alias.has(noeuds[k].ip)) noeuds.splice(k, 1);
      for (const r of noeuds) if (r.adresses) r.adresses.sort((a, b) => numIp(a) - numIp(b));
    }
    const relations = [];
    for (const n of noeuds) for (const v of ((n.d && n.d.voisins) || [])) { const c = v.ip && parIp.get(v.ip); if (c && v.mac && !parMac.has(String(v.mac).toLowerCase())) parMac.set(String(v.mac).toLowerCase(), c); }
    const trouverPort = (n, ref) => {
      if (!n || !n.ports.length || ref == null || ref === '') return null;
      const r = String(ref).replace(/^port\s*/i, '').trim();
      return n.ports.find(p => String(p.nom) === r) || n.ports.find(p => String(p.index) === r) || n.ports.find(p => court(p.nom) === court(r)) || null;
    };
    // (lot 224, « 3 équipements branchés sur un seul port ? » — esxifmt-infra, SRV-FOG et arbiter sur le port 18 de SW0108) un
    // hyperviseur et les machines virtuelles vues sur SA prise : un seul câble, celui du serveur physique. (lot 225, « pour
    // les VM, j'aurais plutôt vu 2 liens qui repartent de l'ESXi ») chaque VM garde sa carte, reliée à son hyperviseur par un
    // lien VIRTUEL (pointillés, sans numéro : ce n'est pas un câble) ; plus de câble de la prise vers la VM. Une VM vue
    // ailleurs, ou sans hyperviseur connu, reste comme avant.
    const virtuels = [];
    {
      const prise = (m) => {
        const br = m.branchement; if (!br || !br.switchIp || br.port == null || br.port === '') return '';
        const S = parIp.get(br.switchIp), p = S ? trouverPort(S, br.port) : null;
        return br.switchIp + '|' + (p ? p.index : String(br.port));
      };
      const hyps = new Map();
      for (const n of noeuds) if (n.m.type === 'Hyperviseur') { const k = prise(n.m); if (k && !hyps.has(k)) hyps.set(k, n); }
      // (ADRIA, modification locale) l'hôte d'une VM d'après GLPI (l'inventaire de l'hyperviseur), sinon la prise partagée
      const hypsVus = new Set();
      const hypDe = (m) => { if (m.hoteVm) { const H0 = parIp.get(m.hoteVm); if (H0 && H0.m && H0.m.type === 'Hyperviseur') return H0; } return hyps.get(prise(m)); };
      for (const n of noeuds) {
        if (n.facade || !estVm(n.m)) continue;
        const H = hypDe(n.m); if (!H) continue;
        (H.vms = H.vms || []).push(n.m); n.vmDe = H.ip; hypsVus.add(H);
      }
      for (const H of hypsVus) if (H.vms) {
        H.vms.sort((a, b) => numIp(a.ip) - numIp(b.ip));
        for (const m of H.vms) virtuels.push({ a: H.ip, b: m.ip, pa: null, pb: null, virtuel: true, natif: null, etiq: [], vitesse: null, sources: ['machine virtuelle'] });
      }
    }
    // les câbles : une paire d'équipements = un câble ; LLDP d'abord (les deux ports), puis le contrôleur UniFi, puis les tables MAC
    const cables = new Map();
    const ajouter = (ipA, refA, ipB, refB, source) => {
      if (!ipA || !ipB || !parIp.has(ipA) || !parIp.has(ipB)) return;
      ipA = parIp.get(ipA).ip; ipB = parIp.get(ipB).ip;   // une adresse fusionnée : celle de sa carte
      if (ipA === ipB) return;
      const [a, ra, b, rb] = numIp(ipA) < numIp(ipB) ? [ipA, refA, ipB, refB] : [ipB, refB, ipA, refA];
      // (lot 209, « les ports 23 et 24 sont en agrégat, un lien logique de 2 Gb/s ») une prise membre d'un agrégat : le câble
      // part de son port maître, un seul pour tout l'agrégat
      const maitreDe = (n, p) => (p && p.agregat && +p.agregat.maitre !== +p.index) ? (n.ports.find(x => +x.index === +p.agregat.maitre) || p) : p;
      const pa = maitreDe(parIp.get(a), trouverPort(parIp.get(a), ra)), pb = maitreDe(parIp.get(b), trouverPort(parIp.get(b), rb));
      // (lot 209) le routeur du bâtiment peut avoir plusieurs câbles vers un même switch (une prise par réseau) : un câble par prise
      let k = a + '|' + b;
      if (parIp.get(a).m.type === 'Routeur' || parIp.get(b).m.type === 'Routeur') k += '|' + (pa ? 'a' + pa.index : '') + (pb ? 'b' + pb.index : '');
      const c = cables.get(k) || { a, b, pa: null, pb: null, sources: [] };
      if (pa && !c.pa) c.pa = pa; if (pb && !c.pb) c.pb = pb;
      if (!c.sources.includes(source)) c.sources.push(source);
      cables.set(k, c);
    };
    // (lot 236, « pourquoi le 10.10.6.232 a 2 arrivées sur 2 switchs différents ? ») plusieurs voisins sur UNE prise : un switch
    // qui ne les comprend pas laisse passer les annonces de ce qui est derrière lui (le CDP d'un Cisco SG300, que le HP range avec
    // ses voisins LLDP, sans MAC ni port) — SW0601 port 3 voit USW-24-PoE ET le Cisco, branché sur le port 17 de l'USW ; au site
    // 14, le port 24 du HP-2530 voit SW1403 et un autre Cisco. Le voisin qui voit CE switch en retour (son voisin LLDP, son port
    // montant) est le câble ; les autres sont DERRIÈRE lui (prise inconnue chez lui, sauf si une autre source la donne)
    const refNoeud = (ip, mac) => (ip && parIp.get(ip)) || (mac && parMac.get(String(mac).toLowerCase())) || null;
    const voitEnRetour = (c, n) => {
      const est = (x) => !!x && x.ip === n.ip;
      if (((c.d && c.d.voisins) || []).some(w => est(refNoeud(w.ip, w.mac)))) return true;
      if ((c.ports || []).some(p => est(refNoeud(p.voisinIp, p.voisinMac)))) return true;
      return !!(c.m.unifi && c.m.unifi.uplinkMac && est(refNoeud(null, c.m.unifi.uplinkMac)));
    };
    for (const n of noeuds) {
      const parPrise = new Map();
      for (const v of ((n.d && n.d.voisins) || [])) {
        const c = refNoeud(v.ip, v.mac);
        if (!c || c.ip === n.ip) continue;
        const k = String(v.ifIndex); if (!parPrise.has(k)) parPrise.set(k, []);
        if (!parPrise.get(k).some(x => x.c.ip === c.ip)) parPrise.get(k).push({ v, c });
      }
      for (const liste of parPrise.values()) {
        const retour = liste.length > 1 ? liste.filter(x => voitEnRetour(x.c, n)) : [];
        // (seul un SWITCH a quelque chose derrière lui ; sinon — des bornes vues ensemble sur une prise — rien ne change)
        if (retour.length !== 1 || !retour[0].c.facade) { for (const x of liste) ajouter(n.ip, x.v.ifIndex, x.c.ip, x.v.portDistant, 'LLDP'); continue; }
        const R = retour[0];
        ajouter(n.ip, R.v.ifIndex, R.c.ip, R.v.portDistant, 'LLDP');
        for (const x of liste) if (x !== R) ajouter(R.c.ip, null, x.c.ip, x.v.portDistant, 'LLDP (vu derrière ' + nomDe(R.c.m) + ')');
      }
    }
    for (const n of noeuds) {
      const u = n.m.unifi;
      if (!u || !u.uplinkMac) continue;
      const p = parMac.get(String(u.uplinkMac).toLowerCase());
      const local = n.ports.find(x => x.uplink && x.up);
      if (p) ajouter(p.ip, u.uplinkPort, n.ip, local ? local.index : null, 'contrôleur UniFi');
    }
    // une prise qui mène déjà à un switch : ce que les tables y voient est DERRIÈRE ce switch (un port n'a qu'un câble)
    const versSwitch = new Map();
    for (const c of cables.values()) {
      const A = parIp.get(c.a), B = parIp.get(c.b);
      if (c.pa && B.facade) versSwitch.set(c.a + '|' + c.pa.index, c.b);
      if (c.pb && A.facade) versSwitch.set(c.b + '|' + c.pb.index, c.a);
    }
    // (ADRIA, « qu'est-ce que tu me vois sur ce port ? j'ai 2 équipements ? une borne wifi plus un autre ? » — HW-5720-48G-VLAN4
    // port 40 : le FortiAP du labo, et deux portables vus sur SA prise, dont l'un en Wi-Fi sur elle d'après le FortiGate) une
    // borne fait passer le trafic de ses clients Wi-Fi par son propre câble : le switch apprend leurs adresses MAC sur la prise de
    // la borne. Ce ne sont pas des câbles : un client vu sur la prise d'une borne lui est relié par un lien Wi-Fi (tirets, sans
    // numéro). Pas pour une prise montante, ni une prise qui mène à un switch ou un agrégat ; ni pour ce que le contrôleur UniFi
    // place lui-même sur la prise (un appareil filaire qu'il connaît), ni pour un équipement du réseau ou un hyperviseur.
    const prisesBorne = new Map();   // 'switch|index' -> ip de la borne
    for (const m of (tous || eqs)) {
      if (m.type !== 'Borne Wi-Fi') continue;
      const br = m.branchement; if (!br || !br.switchIp || br.cache || !parIp.has(br.switchIp)) continue;
      const S = parIp.get(br.switchIp), p = trouverPort(S, br.port);
      if (!S.facade || !p || p.uplink || versSwitch.has(S.ip + '|' + p.index) || (p.agregat && Array.isArray(p.agregat.ports) && p.agregat.ports.length > 1)) continue;
      if (!prisesBorne.has(S.ip + '|' + p.index)) prisesBorne.set(S.ip + '|' + p.index, m.ip);
    }
    const borneDe = (m) => {
      const br = m && m.branchement;
      if (!prisesBorne.size || !br || !br.switchIp || br.cache || br.source === 'unifi' || !parIp.has(br.switchIp)) return null;
      if (/^(Borne Wi-Fi|Equipement reseau|Routeur|Pare-feu|Hyperviseur)$/.test(String(m.type || ''))) return null;
      const S = parIp.get(br.switchIp), p = trouverPort(S, br.port);
      const b = p ? prisesBorne.get(S.ip + '|' + p.index) : null;
      return b && b !== m.ip ? b : null;
    };
    for (const n0 of tousNoeuds) {
      if (n0.vmDe) continue;   // (lot 225) une VM passe par le câble de son hyperviseur, reliée à lui par un lien virtuel
      if (borneDe(n0.m)) { n0.wifiDe = borneDe(n0.m); continue; }   // (ADRIA) un client Wi-Fi : lien vers sa borne, plus bas
      // (lot 208) chaque adresse d'un boîtier compte : les passerelles VRRP d'un bâtiment, vues sur plusieurs prises
      const n = Object.assign({}, n0, { ip: parIp.get(n0.ip).ip });
      const br = n.m.branchement;
      if (!br || !br.switchIp || br.cache || !parIp.has(br.switchIp)) continue;
      // (lot 207) un appareil UniFi relié par son lien montant : sa place de « client » du contrôleur est d'avant son
      // adoption (le Flex .12 du lycée, vu sur le port 12 de SW5002 à 100 Mb/s le temps de l'adopter)
      if (br.source === 'unifi' && n.m.unifi && n.m.unifi.uplinkMac && parMac.has(String(n.m.unifi.uplinkMac).toLowerCase())) continue;
      // (lot 209) le routeur sur une prise où le contrôleur ne voit plus RIEN, alors que le switch monte hors UniFi par une autre
      // prise : une vieille place (SW1003 port 20, « Switch default », 0 adresse ; le routeur est sur son port 1) — le port
      // montant le remplace plus bas
      if (n.m.type === 'Routeur' && br.source === 'unifi') {
        const S0 = parIp.get(br.switchIp), p0 = trouverPort(S0, br.port);
        // (lot 227, « pourquoi pas de lien pour ce port ? » — SW0108 port 9, 172.16.1.253, le routeur de SECOURS en VLAN 100) une
        // interface de secours VRRP se tait : 0 adresse sur la prise, mais le contrôleur l'y a vue il y a peu — sa place est bonne
        const vuRecemment = !!br.vu && (Date.now() - Date.parse(br.vu)) < 24 * 3600e3;
        if (p0 && S0.m.unifi && !S0.m.unifi.uplinkMac && p0.macs === 0 && !p0.uplink && !vuRecemment && S0.ports.some(x => x.uplink && x.up)) continue;
      }
      const S = parIp.get(br.switchIp), p = trouverPort(S, br.port);
      const der = p ? versSwitch.get(S.ip + '|' + p.index) : null;
      if (der && der !== n.ip) {
        // (lot 206, « pourquoi le routeur, je n'ai pas la vitesse de liaison ? ») un ROUTEUR vu derrière un switch est au bout de
        // la prise montante de ce switch, quand aucune autre liaison ne la prend (en remontant la chaîne s'il le faut) : à Tigwen,
        // les tables le voient derrière le port 5 de SW1503, qui mène à SW1507, dont le port montant (48) va hors UniFi
        let D = parIp.get(der), pm = null;
        if (n.m.type === 'Routeur' || n.m.type === 'Pare-feu') {
          const vus = new Set([S.ip]);
          for (let k = 0; k < 6 && D && !vus.has(D.ip); k++) {
            vus.add(D.ip);
            const u = D.ports.find(x => x.uplink && x.up);
            if (!u) break;
            const suite = versSwitch.get(D.ip + '|' + u.index);
            if (!suite) { pm = u; break; }
            D = parIp.get(suite);
          }
        }
        if (pm) ajouter(D.ip, pm.index, n.ip, null, 'déduit : port montant de ' + nomDe(D.m));
        else ajouter(der, null, n.ip, null, 'tables MAC (derrière ' + nomDe(parIp.get(der).m) + ')');
      }
      else ajouter(S.ip, br.port, n.ip, null, br.source === 'unifi' ? 'contrôleur UniFi' : 'tables MAC');
    }
    // (lot 209, « le lien du routeur n'arrive pas en face du port… j'ai un trunk avec le VLAN 22 aussi ») un switch UniFi qui monte
    // HORS UniFi (le contrôleur ne connaît pas son amont) monte vers le routeur : sa prise montante est un câble du routeur, avec
    // ses VLAN (SW1003 port 1 : VLAN 1 natif + 22 étiqueté ; SW5002 du lycée : port 5) — sauf si elle mène déjà à un switch connu
    const leRouteur = noeuds.find(n => n.m.type === 'Routeur');
    if (leRouteur) for (const S of noeuds) {
      if (!S.facade || !S.m.unifi || S.m.unifi.uplinkMac) continue;
      const u = S.ports.find(x => x.uplink && x.up);
      if (!u || versSwitch.has(S.ip + '|' + u.index) || u.voisinMac) continue;
      if ([...cables.values()].some(c => (c.a === S.ip && c.pa && c.pa.index === u.index) || (c.b === S.ip && c.pb && c.pb.index === u.index))) continue;
      ajouter(S.ip, u.index, leRouteur.ip, null, 'déduit : port montant de ' + nomDe(S.m) + ' (hors UniFi)');
    }
    // (lot 237, « tu pourrais pas retrouver ? ») le LIBELLÉ d'une prise qui nomme un équipement du bâtiment dont la prise n'est pas
    // connue : le câble part de cette prise — à Kerborchis, les ports des HP portent le nom de leur borne (« AP1444 ») : 44 bornes
    // sur 45 retrouvées sans leur adresse MAC. Un nom porté par deux équipements, ou par deux prises, et une prise qui nomme deux
    // équipements ne disent rien ; ni une montée, ni une prise déjà câblée.
    {
      const lies0 = new Set(), cablees0 = new Set();
      for (const c of cables.values()) { lies0.add(c.a); lies0.add(c.b); if (c.pa) cablees0.add(c.a + '|' + c.pa.index); if (c.pb) cablees0.add(c.b + '|' + c.pb.index); }
      const parNom = new Map();
      for (const n of noeuds) {
        if (n.facade || n.tiers || n.hors || n.vmDe || n.wifiDe || !n.m.nom || /^\d{1,3}(\.\d{1,3}){3}$/.test(String(n.m.nom))) continue;
        const nc = String(n.m.nom).split('.')[0].trim().toLowerCase();
        if (nc.length < 4) continue;
        parNom.set(nc, parNom.has(nc) ? null : (lies0.has(n.ip) ? null : n));   // déjà câblé, ou deux du même nom : rien
      }
      const surPrise = new Map();   // nom -> [{ S, p }]
      for (const S of noeuds) {
        if (!S.facade) continue;
        for (const p of S.ports) {
          if (!p.alias || p.uplink || cablees0.has(S.ip + '|' + p.index)) continue;
          const noms = [...new Set(String(p.alias).toLowerCase().split(/[^a-z0-9_-]+/).filter(w => parNom.get(w)))];
          if (noms.length !== 1) continue;
          if (!surPrise.has(noms[0])) surPrise.set(noms[0], []); surPrise.get(noms[0]).push({ S, p });
        }
      }
      for (const [nc, l] of surPrise) if (l.length === 1) ajouter(l[0].S.ip, l[0].p.index, parNom.get(nc).ip, null, 'libellé de la prise (« ' + String(l[0].p.alias).trim() + ' »)');
    }
    // (lot 209, « la baie réseau scolaire du lycée, avec le switch scolaire et tout ») un voisin LLDP que Phare ne range pas au
    // schéma — un switch d'un autre réseau, que ni Phare ni le contrôleur ne gèrent (le Netgear du réseau scolaire, sur le port 2
    // du Flex .28) — : une carte « switch tiers » câblée sur sa prise. Un poste, une borne, un téléphone restent sur la prise.
    const parMacTous = new Map(); for (const m of (tous || [])) if (m.mac) parMacTous.set(String(m.mac).toLowerCase(), m);
    const NON_RESEAU = /^(Poste|Machine Windows|Imprimante|Borne|Telephone|Appel malade|Camera|Televiseur|Affichage|Terminal|Automate)/;
    for (const n of noeuds.slice()) {
      if (!n.facade) continue;
      const vus = [];
      for (const p of n.ports) if (p.up && p.voisinMac) vus.push({ p, mac: String(p.voisinMac).toLowerCase(), port: p.voisinPort, nom: p.voisin || '' });
      for (const v of ((n.d && n.d.voisins) || [])) {
        if (!v.mac || !v.pont || v.telephone || v.borne) continue;
        const p = n.ports.find(x => +x.index === +v.ifIndex); if (p) vus.push({ p, mac: String(v.mac).toLowerCase(), port: v.portDistant, nom: v.nom || '', ip: v.ip });
      }
      for (const v of vus) {
        if (parMac.has(v.mac) || (v.ip && parIp.has(v.ip))) continue;
        // (lot 239) un voisin qui donne SA PROPRE adresse pour nom de port est un poste (carte réseau, station d'accueil HP) : un
        // switch nomme ses ports (« g2 », « Port 2 », « 1 ») — au lycée, port 2 du switch de la chaufferie, la station du PC PO5010
        if (String(v.port || '').toLowerCase().replace(/-/g, ':') === v.mac) continue;
        const h = parMacTous.get(v.mac) || (v.ip ? (tous || []).find(m => m.ip === v.ip) : null);
        if (h && (NON_RESEAU.test(String(h.type || '')) || auSchema(h))) continue;
        const ip = h && h.ip ? h.ip : 'lldp:' + v.mac;
        if (parIp.has(ip)) { ajouter(n.ip, v.p.index, ip, null, 'LLDP'); continue; }
        const titre = v.nom || (h && h.web && h.web.titre) || (h && h.nom) || '';
        const m = Object.assign({}, h || {}, { ip, mac: v.mac, type: 'Equipement reseau', nom: titre });
        const t = { ip, m, d: null, ports: [], facade: false, tiers: true, portDistant: v.port || '', natif: natifDe(v.p), derriere: v.p.macs || 0 };
        noeuds.push(t); parIp.set(ip, t); parMac.set(v.mac, t);
        ajouter(n.ip, v.p.index, ip, null, 'LLDP (switch hors Phare)');
      }
    }
    // (lot 239, « sur un seul port j'ai 4 équipements… comment c'est possible physiquement ? ») UN PORT, UN CÂBLE. Plusieurs
    // équipements du schéma rangés sur la même prise (le contrôleur UniFi y range tout ce qu'il voit passer par elle) :
    // - l'un d'eux est un switch que la prise voit en LLDP (lycée : SW5002 port 24 → Netgear .3, son port g2), ou le seul switch
    //   du lot : le câble va à lui, les autres sont DERRIÈRE lui (le Netgear .2, l'enregistreur et la caméra Dahua) ;
    // - sinon, un switch que personne ne voit les relie : une carte « petit switch non géré » (déduite) entre la prise et eux
    //   (SW5002 port 4 : la borne AP5001 et le copieur, derrière un petit switch PoE — la borne s'y annonce en LLDP à travers lui).
    {
      // une VIEILLE place ne compte pas : l'équipement n'a pas été revu sur cette prise dans les 24 h qui précèdent la dernière lecture
      // du switch (Tigwen, SW1504 port 15 : la U7 Pro .81 y était rangée d'après une lecture du 17/11, le switch y voit la .96 ; ports
      // 7 à 9 : les bornes Aerohive remplacées par des U7 Pro, injoignables) — sauf si le contrôleur UniFi confirme ce port
      const placeVieille = (N, S, p) => {
        const br = N.m && N.m.branchement;
        if (!br || !br.vu || br.switchIp !== S.ip || String(br.port).replace(/^port\s*/i, '') !== String(p.index)) return false;
        const u = N.m.unifi; if (u && u.uplinkPort != null && String(u.uplinkPort) === String(p.index)) return false;
        const ref = Date.parse((S.d && S.d.resume && S.d.resume.lu) || '') || Date.now(), t = Date.parse(br.vu);
        return t > 0 && ref - t > 24 * 3600e3;
      };
      const parPrise = new Map();
      for (const [k, c] of cables) {
        for (const [ici, la, p] of [[c.a, c.b, c.pa], [c.b, c.a, c.pb]]) {
          const S = parIp.get(ici), N = parIp.get(la);
          if (!p || !S || !N || !S.facade || p.uplink) continue;
          // (un switch dont Phare ne lit pas les ports — les Netgear du lycée — est dessiné en façade vide : il compte ici)
          if ((N.facade && N.ports.length) || N.box || N.hors || N.groupe || N.vmDe || /^(Routeur|Pare-feu)$/.test(String(N.m.type || ''))) continue;
          const kp = S.ip + '|' + p.index;
          if (!parPrise.has(kp)) parPrise.set(kp, { S, p, l: [], vieux: [] });
          // (lot 242, « pourquoi tu ne mets pas l'imprimante sur le mini switch alors ? » — IM0105, plus vue sur le port 10 de SW0111
          // depuis le 04/12, gardait son propre câble à côté de celui du petit switch) une vieille place ne compte pas pour déduire,
          // mais elle suit : derrière le switch de la prise s'il y en a un, sinon elle n'a plus de câble si un autre appareil occupe
          // la prise aujourd'hui (un port, un câble)
          const v = parPrise.get(kp), lst = placeVieille(N, S, p) ? v.vieux : v.l;
          if (!v.l.some(x => x.N === N) && !v.vieux.some(x => x.N === N)) lst.push({ k, N });
        }
      }
      for (const v of parPrise.values()) if (!v.l.length) { v.l = v.vieux; v.vieux = []; }   // que des vieilles places : elles valent ce qu'on a
      const estSwitch = (N) => !!N.tiers || String(N.m.type || '') === 'Equipement reseau';
      // (lot 241, « à la DG, je ne vois pas le petit switch » — SW0111 port 10 : la machine à affranchir ET le poste PC0102, vus
      // ce matin par le contrôleur) les machines qui ne sont pas au schéma (postes…) mais vues récemment sur la même prise comptent
      // aussi : avec un équipement du schéma, elles disent qu'un switch les sépare (une imprimante n'a pas de port pour un PC)
      const autresSur = new Map();
      for (const m of (tous || [])) {
        const br = m && m.branchement; if (!br || !br.switchIp || !parIp.has(br.switchIp) || parIp.has(m.ip) || estVm(m) || m.wifi) continue;
        const S = parIp.get(br.switchIp), p = trouverPort(S, br.port); if (!p || p.uplink || p.borne || placeVieille({ m }, S, p)) continue;
        const kp = S.ip + '|' + p.index; if (!autresSur.has(kp)) autresSur.set(kp, []); autresSur.get(kp).push(m);
      }
      // (une borne sur la prise : les machines qu'on y voit sont ses clients Wi-Fi — l'Escale, port 3 de SW0703 : 10.10.137.x)
      for (const [kp, v] of parPrise) v.autres = v.l.some(x => String(x.N.m.type || '') === 'Borne Wi-Fi') ? [] : (autresSur.get(kp) || []);
      const vuLe = (N) => { const t = Date.parse((N.m.branchement && N.m.branchement.vu) || ''); return t > 0 ? new Date(t).toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) : '?'; };
      for (const { S, p, l, autres, vieux } of parPrise.values()) {
        // (ADRIA, « port 209 » sur la pile Huawei) le NOM du port dans les textes (« Gi4/0/48 ») : son index SNMP (209) ne dit rien ;
        // l'identifiant de la carte (nm:switch:index) garde l'index, pour que sa place enregistrée ne change pas
        const np = court(p.nom) || String(p.index);
        // (derrière une borne, les machines vues sur sa prise sont ses clients Wi-Fi, pas des appareils câblés)
        if (l.length < 2 && !(l.length === 1 && autres.length && !estSwitch(l[0].N) && String(l[0].N.m.type || '') !== 'Borne Wi-Fi')) {
          // un seul appareil sur la prise aujourd'hui : il la tient ; les vieilles places n'y ont plus de câble (sauf derrière un switch)
          const seul = l[0];
          for (const x of vieux) {
            cables.delete(x.k);
            if (seul && estSwitch(seul.N)) ajouter(seul.N.ip, null, x.N.ip, null, 'derrière ' + nomDe(seul.N.m) + ' (vu sur le port ' + np + ' de ' + nomDe(S.m) + ' le ' + vuLe(x.N) + ')');
          }
          continue;
        }
        const vm = String(p.voisinMac || '').toLowerCase();
        let R = l.find(x => estSwitch(x.N) && vm && String(x.N.m.mac || '').toLowerCase() === vm) || null;
        if (!R) { const sws = l.filter(x => estSwitch(x.N)); if (sws.length === 1) R = sws[0]; }
        if (R) {
          for (const x of l) if (x !== R) { cables.delete(x.k); ajouter(R.N.ip, null, x.N.ip, null, 'derrière ' + nomDe(R.N.m) + ' (même prise que lui : port ' + np + ' de ' + nomDe(S.m) + ')'); }
          for (const x of vieux) { cables.delete(x.k); ajouter(R.N.ip, null, x.N.ip, null, 'derrière ' + nomDe(R.N.m) + ' (vu sur le port ' + np + ' de ' + nomDe(S.m) + ' le ' + vuLe(x.N) + ')'); }
          continue;
        }
        const ip = 'nm:' + S.ip + ':' + p.index;
        const t = { ip, m: { ip: '', nom: 'Petit switch non géré', type: 'Equipement reseau', etat: 'inconnu' }, d: null, ports: [], facade: false, tiers: true,
          nonGere: true, derriere: l.length + autres.length, prise: np, switchDe: nomDe(S.m), natif: natifDe(p), autres: autres.map(m => nomDe(m) + (m.ip ? ' (' + m.ip + ')' : '')) };
        noeuds.push(t); parIp.set(ip, t);
        for (const x of l) cables.delete(x.k);
        ajouter(S.ip, p.index, ip, null, 'déduit : ' + (l.length + autres.length) + ' appareils sur la même prise');
        for (const x of l) ajouter(ip, null, x.N.ip, null, 'derrière le port ' + np + ' de ' + nomDe(S.m) + ' (petit switch déduit)');
        for (const x of vieux) { cables.delete(x.k); ajouter(ip, null, x.N.ip, null, 'derrière le port ' + np + ' de ' + nomDe(S.m) + ' (petit switch déduit ; vu là le ' + vuLe(x.N) + ')'); }
      }
    }
    // (lot 209, « une box usagers pour la sortie usagers, sur le VLAN 29 du switch ») une prise SEULE dans le VLAN des usagers (un
    // VLAN « invité », « usagers », « guest » du switch), sans étiqueté, qui n'est ni une montée ni une prise où l'on connaît
    // quelqu'un : la box usagers (SW1003 port 19, VLAN 29, 39 adresses ; port 8 de 10.10.8.33)
    const vlUsagers = new Set();
    for (const n of noeuds) for (const v of ((n.d && n.d.vlans) || [])) if (/invit|usager|guest|visiteur/i.test(String(v.nom || ''))) vlUsagers.add(+v.id);
    if (vlUsagers.size) {
      const connus = new Set();
      for (const m of (tous || eqs)) { const br = m.branchement; if (br && br.switchIp && parIp.has(br.switchIp)) { const p = trouverPort(parIp.get(br.switchIp), br.port); if (p) connus.add(br.switchIp + '|' + p.index); } }
      // (lot 212, « je ne peux pas avoir 2 box usagers, c'est l'un ou l'autre ») UNE box par bâtiment : parmi les prises qui
      // conviennent, celle du switch où arrive le routeur (la box est dans la baie principale), puis celle où un appareil est
      // vu (Tigwen : SW1507 port 47, 1 adresse, à côté du routeur sur le 48 — et non SW1504 port 22, où rien n'est vu)
      const surRouteur = new Set(); for (const c of cables.values()) { const A = parIp.get(c.a), B = parIp.get(c.b); if (A && B && A.m.type === 'Routeur' && B.facade) surRouteur.add(B.ip); if (A && B && B.m.type === 'Routeur' && A.facade) surRouteur.add(A.ip); }
      const candidats = [];
      for (const n of noeuds) {
        if (!n.facade) continue;
        for (const p of n.ports) {
          if (!p.up || p.uplink || p.borne || p.voisinMac || !vlUsagers.has(natifDe(p)) || etiqDe(p).length || connus.has(n.ip + '|' + p.index)) continue;
          if ([...cables.values()].some(c => (c.a === n.ip && c.pa && c.pa.index === p.index) || (c.b === n.ip && c.pb && c.pb.index === p.index))) continue;
          candidats.push({ n, p, score: (surRouteur.has(n.ip) ? 100 : 0) + (p.macs > 0 ? 10 : 0) });
        }
      }
      // (lot 267, « pour le RHJ tu ne me trouves pas la box usagers ? ») … ou la prise, seule dans ce VLAN, d'un switch hors Phare
      // qui s'annonce en LLDP et porte du monde : le switch des usagers, la box est derrière lui (RHJ : SW1003 port 19, un HPE et
      // 41 adresses — l'annonce LLDP faisait écarter la prise, et la box ne paraissait plus)
      for (const t of noeuds) {
        if (!t.tiers || t.nonGere) continue;
        const c = [...cables.values()].find(x => (x.a === t.ip && x.pb) || (x.b === t.ip && x.pa));
        const n = c && parIp.get(c.a === t.ip ? c.b : c.a), p = c && (c.a === t.ip ? c.pb : c.pa);
        if (!n || !n.facade || !p.up || p.uplink || !(p.macs > 1) || !vlUsagers.has(natifDe(p)) || etiqDe(p).length) continue;
        candidats.push({ n, p, t, score: (surRouteur.has(n.ip) ? 100 : 0) + 11 });
      }
      candidats.sort((a, b) => b.score - a.score || numIp(a.n.ip) - numIp(b.n.ip) || (+a.p.index - +b.p.index));
      if (candidats.length) {
        const { n, p, t: par } = candidats[0];
        const ip = 'box:' + n.ip + ':' + p.index;
        const t = { ip, m: { ip, nom: 'Box usagers', type: 'Box usagers' }, d: null, ports: [], facade: false, box: true, natif: natifDe(p), derriere: par ? 0 : p.macs || 0, par: par ? { nom: nomDe(n.m), port: p.index } : null,
          autres: candidats.slice(1).map(x => nomDe(x.n.m) + ' port ' + court(x.p.nom)) };
        noeuds.push(t); parIp.set(ip, t);
        if (par) ajouter(par.ip, null, ip, null, 'déduit : derrière le switch des usagers (port ' + p.index + ' de ' + nomDe(n.m) + ')');
        else ajouter(n.ip, p.index, ip, null, 'déduit : prise seule dans le VLAN des usagers');
      }
    }
    // (lot 211, « comment la borne 10.10.6.42 peut-elle être branchée à 2 switchs en même temps ? ») un équipement — ni routeur ni
    // switch — n'a qu'une prise : quand le LLDP ou le contrôleur UniFi le placent, une place lue dans les tables MAC est retirée
    // (celle de la borne datait du 05/11, sur SW0604 port 12 ; LLDP la voit aujourd'hui sur SW0603 port 2 ; même cas à Tigwen)
    {
      const parBout = new Map();
      for (const [k, c] of cables) for (const ip of [c.a, c.b]) {
        const n = parIp.get(ip);
        if (!n || n.facade || n.tiers || n.box || n.m.type === 'Routeur' || n.m.type === 'Pare-feu') continue;
        if (!parBout.has(ip)) parBout.set(ip, []); parBout.get(ip).push(k);
      }
      for (const ks of parBout.values()) {
        if (ks.length < 2) continue;
        const surs = ks.filter(k => cables.has(k) && cables.get(k).sources.some(s => /^LLDP|contrôleur UniFi/.test(s)));
        if (surs.length) for (const k of ks) if (!surs.includes(k)) cables.delete(k);
      }
    }
    // (lot 225, « je veux aussi un lien physique où est branché le port 8 du SW0110 ») une prise où le contrôleur UniFi voit une
    // MAC que Phare ne connaît pas (macVue), de la même machine virtuelle qu'une VM connue — une MAC VMware automatique
    // (00:0c:29) garde ses cinq premiers octets d'une carte à l'autre : 00:0c:29:e9:07:36 (SRV-FOG) puis …:07:40 (sa 2e carte,
    // VLAN 4 DEPLOIEMENT) — : un câble de cette prise vers l'HYPERVISEUR de la VM, le serveur physique au bout du câble
    {
      const vmParCle = new Map();
      for (const n of noeuds) if (n.vmDe && /^00:0c:29/.test(String(n.m.mac || '').toLowerCase().replace(/-/g, ':'))) vmParCle.set(String(n.m.mac).toLowerCase().replace(/-/g, ':').slice(0, 14), n);
      if (vmParCle.size) for (const S of noeuds) {
        if (!S.facade) continue;
        for (const p of S.ports) {
          const mac = String(p.macVue || '').toLowerCase().replace(/-/g, ':');
          if (!p.up || p.uplink || mac.length !== 17 || (Array.isArray(p.machines) && p.machines.length)) continue;
          const vm = vmParCle.get(mac.slice(0, 14)); if (!vm || String(vm.m.mac).toLowerCase().replace(/-/g, ':') === mac) continue;
          if ([...cables.values()].some(c => (c.a === S.ip && c.pa && +c.pa.index === +p.index) || (c.b === S.ip && c.pb && +c.pb.index === +p.index))) continue;
          const H = parIp.get(vm.vmDe); if (!H || H.ip === S.ip) continue;
          const [a, pa, b, pb] = numIp(S.ip) < numIp(H.ip) ? [S.ip, p, H.ip, null] : [H.ip, null, S.ip, p];
          cables.set(a + '|' + b + '|carte:' + mac, { a, b, pa, pb, sources: ['déduit : 2e carte réseau de ' + nomDe(vm.m) + ' (même machine virtuelle, MAC ' + mac + ')'] });
          (H.cartesVm = H.cartesVm || []).push({ vm: vm.m, mac, switchIp: S.ip, port: court(p.nom), natif: natifDe(p) });
        }
      }
    }
    // (ADRIA, modification locale) les cartes réseau d'un serveur connues de GLPI (cartesBranchees) : un câble par carte, vers
    // la prise du switch où sa MAC est vue — un hyperviseur à deux cartes de gestion a ses deux câbles
    for (const n of noeuds) {
      for (const cB of [].concat((n.m && n.m.cartesBranchees) || [])) {
        if (!cB || !cB.switchIp || cB.port == null || cB.port === '') continue;
        const br = n.m.branchement;
        if (br && br.switchIp === cB.switchIp && String(br.port) === String(cB.port)) continue;
        const S = parIp.get(cB.switchIp); if (!S || !S.facade || S.ip === n.ip) continue;
        const p0 = trouverPort(S, cB.port); if (!p0) continue;
        if (prisesBorne.has(S.ip + '|' + p0.index)) continue;   // (ADRIA) une carte Wi-Fi, vue sur la prise d'une borne : pas un câble
        // un membre d'agrégat : le câble part du port maître, un seul pour tout l'agrégat (comme les autres câbles)
        const p = (p0.agregat && +p0.agregat.maitre !== +p0.index) ? (S.ports.find(x => +x.index === +p0.agregat.maitre) || p0) : p0;
        if ([...cables.values()].some(c => (c.a === S.ip && c.pa && +c.pa.index === +p.index) || (c.b === S.ip && c.pb && +c.pb.index === +p.index))) continue;
        const [a, pa, b, pb] = numIp(S.ip) < numIp(n.ip) ? [S.ip, p, n.ip, null] : [n.ip, null, S.ip, p];
        const srcC = cB.origine === 'agrégat' ? 'membre de l’agrégat de liens ' + (cB.agregat || '') + ' (LACP) : d’après le switch'
          : cB.origine === 'VM' ? 'commutateur virtuel : ses machines virtuelles passent par cette prise'
          : cB.origine === 'déduit' ? 'autre port de la même carte réseau (MAC ' + cB.mac + ') : déduit de la table d’adresses du switch'
          : 'carte ' + (cB.nom || '') + ' (MAC ' + cB.mac + ') : selon GLPI et la table d’adresses du switch';
        cables.set(a + '|' + b + '|carte:' + (cB.mac || cB.switchIp + ':' + cB.port), { a, b, pa, pb, sources: [srcC + (cB.vlan ? ' — VLAN ' + cB.vlan : '')] });
      }
    }
    // (lot 226, « où est branché l'autocom sur le plan, même si tu ne peux pas le pinger : c'est un équipement important de la
    // baie ») un appareil FILAIRE qu'un administrateur a nommé dans le contrôleur UniFi et que Phare ne connaît pas (port.hors) :
    // s'il se nomme comme un standard téléphonique (autocom, IPBX, OXE…), une carte sur sa prise — l'autocom de la DG, Mitel,
    // 172.16.1.1 en VLAN 100, port 7 de SW0108 ; les autres restent dans la bulle du port
    const AUTOCOM = AUTOCOM_RE;
    if (!(famCachees && famCachees.has('telephonie'))) for (const S of noeuds.slice()) {
      if (!S.facade) continue;
      for (const p of S.ports) {
        // (lot 235) nommé dans le contrôleur, ou reconnu à sa prise (autocomsDuPort)
        for (const h of autocomsDuPort(p, (S.d && S.d.vlans) || [])) {
          // (une machine que Phare connaît sur la même prise ne l'empêche pas, sauf si elle est déjà au schéma : à la DG, 172.16.1.2,
          // un autre Mitel du port 7 que Phare range en « téléphone IP » — sans doute une 2e interface de l'autocom)
          const aussi = (Array.isArray(p.machines) ? p.machines : []).filter(x => x && x.ip);
          if (!h || !AUTOCOM.test(String(h.nom || '')) || aussi.some(x => parIp.has(x.ip))) continue;
          // (lot 264) l'autocom que Phare relève désormais lui-même : sa carte existe, elle prend cette prise
          if (h.ip && parIp.has(h.ip)) { ajouter(S.ip, p.index, h.ip, null, 'autocom reconnu sur cette prise'); continue; }
          const ip = 'ctrl:' + String(h.mac || h.ip).toLowerCase();
          if (parIp.has(ip)) continue;
          const sv = h.suivi;
          const t = { ip, m: { ip: h.ip || '', nom: h.nom, type: 'Serveur telephonie', mac: h.mac || '', fabricant: h.fabricant || '',
              etat: sv && sv.etat === 'ok' ? 'ok' : 'inconnu', niveau: sv && sv.etat === 'alerte' ? 'alerte' : '' },
            d: null, ports: [], facade: false, hors: true, deduit: !!h.deduit, suivi: sv || null, vlan: h.vlan, aussi: aussi.map(x => x.nom && x.nom !== x.ip ? x.nom + ' (' + x.ip + ')' : x.ip) };
          noeuds.push(t); parIp.set(ip, t);
          ajouter(S.ip, p.index, ip, null, h.deduit ? 'déduit : appareil Mitel seul en VLAN ' + h.vlan + ', sans PoE' : 'contrôleur UniFi (appareil nommé « ' + h.nom + ' »)');
        }
      }
    }
    // (lot 226, « Rtr Secours ? Ce que je pensais, c'est de mettre les liens de secours un peu en transparence, pour faire
    // comprendre que ce n'est pas leur utilité en priorité ») les câbles du routeur où ne passent QUE des adresses du routeur de
    // secours : son nom (« Rtr Secours »), sa MAC, ou la même fin d'adresse dans les autres réseaux (.153) — pas l'adresse
    // virtuelle VRRP. À la DG : SW0108 ports 2 et 19 (secours) ; le port 20 porte le nominal et le VIP.
    if (principal && routeurs.length > 1) {
      const sec = (m) => /secours|backup|spare/i.test(String(m.nom || ''));
      const fin = (ip) => String(ip).split('.').pop();
      const secMacs = new Set(routeurs.filter(n => sec(n.m) && n.m.mac && !virtuelle(n.m.mac)).map(n => String(n.m.mac).toLowerCase()));
      const secFins = new Set(routeurs.filter(n => sec(n.m)).map(n => fin(n.ip)));
      const autresFins = new Set(routeurs.filter(n => n.m.nom && !sec(n.m)).map(n => fin(n.ip)));
      // (lot 227) une interface du même boîtier : même fabricant (3 premiers octets) et deux des trois derniers octets en commun —
      // le secours de la DG répond en 70:fc:8c:28:6a:fd, 30:6a:fd et 2c:6a:fd selon le réseau (172.16.1.253, port 9)
      const parente = (a, b) => { const x = String(a).toLowerCase().split(/[:-]/), y = String(b).toLowerCase().split(/[:-]/); if (x.length !== 6 || y.length !== 6 || x.slice(0, 3).join() !== y.slice(0, 3).join()) return false; return [3, 4, 5].filter(k => x[k] === y[k]).length >= 2; };
      const deSecours = (n) => sec(n.m) || (!!n.m.mac && !virtuelle(n.m.mac) && ([...secMacs].some(s => parente(s, n.m.mac)) || (secFins.has(fin(n.ip)) && !autresFins.has(fin(n.ip)))));
      if (secFins.size) {
        const parPrise = new Map();
        for (const r of routeurs) {
          const br = r.m.branchement; if (!br || !br.switchIp || !parIp.has(br.switchIp)) continue;
          const S = parIp.get(br.switchIp), p = trouverPort(S, br.port); if (!p) continue;
          const k = S.ip + '|' + p.index; if (!parPrise.has(k)) parPrise.set(k, []); parPrise.get(k).push(r);
        }
        for (const c of cables.values()) {
          const [S, p] = c.a === principal.ip ? [c.b, c.pb] : c.b === principal.ip ? [c.a, c.pa] : [null, null];
          if (!S || !p) continue;
          const l = parPrise.get(S + '|' + p.index) || [];
          if (l.length && l.every(deSecours)) c.secours = true;
        }
        const ns = routeurs.find(n => sec(n.m)); principal.secours = ns ? nomDe(ns.m) : 'secours';
      }
    }
    /* (lot 210, « quand il y a plein de bornes comme à Tigwen : si les ports se suivent, un seul gros lien qui englobe tout, avec
       au bout le nombre de bornes ») Les bornes d'un switch sur des prises QUI SE SUIVENT — une prise vide ou dont l'occupant
       n'est pas au schéma ne coupe pas la suite ; une prise câblée vers autre chose la coupe — : dès 3, UNE carte « N bornes
       Wi-Fi » et UN câble, parti de la prise du milieu, une accolade le long de la façade sur toutes leurs prises. La carte
       prend l'adresse de sa première borne (sa place se garde comme celle d'un équipement). */
    const degre = new Map(); for (const c of cables.values()) { degre.set(c.a, (degre.get(c.a) || 0) + 1); degre.set(c.b, (degre.get(c.b) || 0) + 1); }
    /* (lot 260, « pourquoi les bornes ne sont pas mises ensemble sur le schéma ? », Avelgenwerzh) des bornes dont Phare connaît le
       SWITCH (le contrôleur UniFi le donne) mais pas la prise : l'adresse qu'elles annoncent au switch n'est plus la leur. Si ce
       switch a juste autant de prises libres où il voit une borne (LLDP), ou qui alimentent un appareil en PoE, ce sont elles —
       laquelle est sur laquelle, on ne le sait pas, mais ensemble, si : le groupement ci-dessous les prend. */
    const devinees = [];
    for (const S of noeuds) {
      if (!S.facade || !S.ports.length) continue;
      const sans = [], prises = new Set();
      for (const c of cables.values()) {
        if (c.a !== S.ip && c.b !== S.ip) continue;
        const p = c.a === S.ip ? c.pa : c.pb, n = parIp.get(c.a === S.ip ? c.b : c.a);
        if (p) prises.add(+p.index); else if (n && !n.facade && !n.groupe && n.m.type === 'Borne Wi-Fi' && degre.get(n.ip) === 1) sans.push(c);
      }
      if (!sans.length) continue;
      const libres = (f) => S.ports.filter(p => p.up && !p.uplink && !prises.has(+p.index) && f(p));
      const l = [p => p.borne, p => p.poe && !(Array.isArray(p.machines) && p.machines.length)].map(libres).find(x => x.length === sans.length);
      if (l) sans.forEach((c, i) => { const cote = c.a === S.ip ? 'pa' : 'pb'; c[cote] = l[i]; devinees.push([c, cote]); });
    }
    const plages = (l) => { const r = []; for (const i of l) { const d = r[r.length - 1]; if (d && i === d[1] + 1) d[1] = i; else r.push([i, i]); } return r.map(([a, b]) => a === b ? String(a) : a + '–' + b).join(', '); };
    for (const S of noeuds.slice()) {
      if (!S.facade || !S.ports.length) continue;
      const sur = new Map(), prisesCable = new Set();
      for (const [k, c] of cables) {
        const p = c.a === S.ip ? c.pa : c.b === S.ip ? c.pb : null; if (!p) continue;
        prisesCable.add(+p.index);
        const n = parIp.get(c.a === S.ip ? c.b : c.a);
        if (!n || n.facade || n.tiers || n.box || n.groupe || n.m.type !== 'Borne Wi-Fi' || degre.get(n.ip) !== 1) continue;
        if (!sur.has(+p.index)) sur.set(+p.index, []); sur.get(+p.index).push({ k, n, p });
      }
      if (sur.size < 3) continue;
      const suites = []; let cur = [];
      for (const p of S.ports) { const i = +p.index; if (sur.has(i)) cur.push(i); else if (prisesCable.has(i)) { if (cur.length) suites.push(cur); cur = []; } }
      if (cur.length) suites.push(cur);
      for (const su of suites) {
        const mbr = su.flatMap(i => sur.get(i));
        if (mbr.length < 3) continue;
        // la prise du câble : celle du milieu de la suite, dans la rangée qui en porte le plus (haut ou bas de la façade)
        const rg = (p) => S.ports.length > 12 ? rangPort(S, p) : 0;   // (ADRIA) par membre pour une pile
        const r1 = mbr.filter(x => rg(x.p) === 1).length, rangee = r1 * 2 > mbr.length ? 1 : 2;
        const cand0 = mbr.filter(x => rg(x.p) === rangee || rg(x.p) === 0), cand = cand0.length ? cand0 : mbr;
        const pm = cand[Math.floor((cand.length - 1) / 2)].p;
        const ip = mbr[0].n.ip;
        const membres = mbr.map(x => x.n.m);
        const G = { ip, m: { ip, nom: mbr.length + ' bornes Wi-Fi', type: 'Borne Wi-Fi', etat: membres.every(m => m.etat === 'ok') ? 'ok' : (membres.find(m => m.etat !== 'ok') || {}).etat },
          d: null, ports: [], facade: false, groupe: membres, prises: su.slice(), plages: plages(su), switchIp: S.ip, rangee };
        for (const x of mbr) { cables.delete(x.k); const i = noeuds.indexOf(x.n); if (i >= 0) noeuds.splice(i, 1); parIp.set(x.n.ip, G); }
        noeuds.push(G); parIp.set(ip, G);
        const k = S.ip + '|' + ip;
        cables.set(k, { a: S.ip, b: ip, pa: pm, pb: null, sources: ['bornes regroupées'], groupe: su.slice(), nGroupe: mbr.length });
        if (numIp(ip) < numIp(S.ip)) { const c = cables.get(k); [c.a, c.b, c.pa, c.pb] = [ip, S.ip, null, pm]; }
      }
    }
    // (lot 260) une prise devinée ne vaut que dans un groupe : seule, la borne redevient « prise pas connue » ; et celles d'un
    // même switch restées sans prise (deux ou plus) font UNE carte, au lieu d'une carte et d'un trait pointillé chacune
    for (const [c, cote] of devinees) if ([...cables.values()].includes(c)) c[cote] = null;
    for (const S of noeuds.slice()) {
      if (!S.facade) continue;
      const mbr = [];
      for (const [k, c] of cables) {
        if ((c.a !== S.ip && c.b !== S.ip) || c.pa || c.pb) continue;
        const n = parIp.get(c.a === S.ip ? c.b : c.a);
        if (n && !n.facade && !n.groupe && !n.tiers && n.m.type === 'Borne Wi-Fi' && degre.get(n.ip) === 1) mbr.push({ k, n });
      }
      if (mbr.length < 2) continue;
      const ip = mbr[0].n.ip, membres = mbr.map(x => x.n.m);
      const G = { ip, m: { ip, nom: mbr.length + ' bornes Wi-Fi', type: 'Borne Wi-Fi', etat: membres.every(m => m.etat === 'ok') ? 'ok' : (membres.find(m => m.etat !== 'ok') || {}).etat },
        d: null, ports: [], facade: false, groupe: membres, prises: [], plages: '', switchIp: S.ip, rangee: 2 };
      for (const x of mbr) { cables.delete(x.k); const i = noeuds.indexOf(x.n); if (i >= 0) noeuds.splice(i, 1); parIp.set(x.n.ip, G); }
      noeuds.push(G); parIp.set(ip, G);
      const [a, b] = numIp(S.ip) < numIp(ip) ? [S.ip, ip] : [ip, S.ip];
      cables.set(a + '|' + b, { a, b, pa: null, pb: null, sources: ['contrôleur UniFi (bornes de ce switch, prises pas connues)'], nGroupe: mbr.length });
    }
    // (lot 215, « pourquoi à Kerborchis mes bornes n'ont pas de lien ? ») les bornes dont Phare ne connaît pas la prise — ni leur
    // adresse MAC (Aerohive hors contrôleur, site distant, pas de LLDP) — : UNE carte « N bornes Wi-Fi · prise inconnue », la
    // liste au survol, au lieu de 48 cartes éparpillées en bas du plan
    const sansPrise = [];   // (lot 228) les familles ajoutées dont la prise n'est pas connue : hors du schéma, dans le résumé
    {
      const lies = new Set(); for (const c of cables.values()) { lies.add(c.a); lies.add(c.b); }
      let seules = noeuds.filter(n => !n.facade && !n.groupe && n.m.type === 'Borne Wi-Fi' && !lies.has(n.ip));
      // (lot 237, « tu pourrais pas retrouver ? » — les 48 bornes Aerohive de Kerborchis) des bornes sans prise connue, et des prises
      // où la table d'adresses du switch voit un appareil de LEUR fabricant (p.vus, préfixe IEEE ; ni montée, ni câble déjà posé) :
      // une borne par prise — laquelle, Phare ne le sait pas sans leur adresse MAC. Ces prises, par suites, font des cartes « N
      // bornes Wi-Fi » câblées comme au lot 210. Il reste sans prise autant de bornes qu'il y en a de plus que de prises repérées :
      // si ce sont exactement celles qui ne répondent pas, ce sont elles (leur prise est éteinte) ; sinon la carte « prise
      // inconnue » les garde toutes, et dit combien sont repérées
      let reperees = 0;
      const motsFab = (m) => String(m.fabricant || (m.identite && m.identite.fabricant) || '').split('/').map(x => x.trim().split(/[\s,]+/)[0]).filter(x => x.length >= 4);
      const mots = [...new Set(seules.flatMap(n => motsFab(n.m)))];
      if (seules.length && mots.length) {
        const re = new RegExp('\\b(' + mots.map(x => x.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|') + ')\\b', 'i');
        const cablees = new Set();
        for (const c of cables.values()) {
          if (c.pa) cablees.add(c.a + '|' + c.pa.index); if (c.pb) cablees.add(c.b + '|' + c.pb.index);
          if (Array.isArray(c.groupe)) for (const i of c.groupe) { cablees.add(c.a + '|' + i); cablees.add(c.b + '|' + i); }
        }
        const groupes = [];
        for (const S of noeuds.slice()) {
          if (!S.facade || !S.ports.length) continue;
          const bons = new Set(S.ports.filter(p => p.up && !p.uplink && !cablees.has(S.ip + '|' + p.index) && (Array.isArray(p.vus) ? p.vus : []).some(v => v && re.test(String(v.fab || '')))).map(p => +p.index));
          if (!bons.size) continue;
          const suites = []; let cur = [];
          for (const p of S.ports) { const i = +p.index; if (bons.has(i)) cur.push(p); else if (cablees.has(S.ip + '|' + i)) { if (cur.length) suites.push(cur); cur = []; } }
          if (cur.length) suites.push(cur);
          for (const su of suites) {
            const rg = (p) => S.ports.length > 12 ? rangPort(S, p) : 0;   // (ADRIA) par membre pour une pile
            const r1 = su.filter(p => rg(p) === 1).length, rangee = r1 * 2 > su.length ? 1 : 2;
            const cand0 = su.filter(p => rg(p) === rangee || rg(p) === 0), cand = cand0.length ? cand0 : su;
            const pm = cand[Math.floor((cand.length - 1) / 2)];
            const ip = 'bornes:' + S.ip + ':' + su[0].index, idx = su.map(p => +p.index);
            const fabs = [...new Set(su.flatMap(p => (p.vus || []).map(v => String(v.fab || '')).filter(f => re.test(f))))];
            const G = { ip, m: { ip: '', nom: su.length + ' bornes Wi-Fi', type: 'Borne Wi-Fi', etat: 'ok' }, d: null, ports: [], facade: false,
              groupe: idx.map(() => ({ ip: '', nom: '', type: 'Borne Wi-Fi', etat: 'ok' })), reperees: su.length, fabs, libelles: su.map(p => String(p.alias || '').trim()).filter(Boolean), prises: idx, plages: plages(idx), switchIp: S.ip, rangee, candidates: [] };
            noeuds.push(G); parIp.set(ip, G); groupes.push(G); reperees += su.length;
            const k = S.ip + '|' + ip;
            cables.set(k, { a: S.ip, b: ip, pa: pm, pb: null, sources: ['bornes repérées à leur prise (table d’adresses du switch)'], groupe: idx, nGroupe: su.length });
            if (numIp(ip) < numIp(S.ip)) { const c = cables.get(k); [c.a, c.b, c.pa, c.pb] = [ip, S.ip, null, pm]; }
          }
        }
        if (reperees) {
          const ko = seules.filter(n => etatDe(n.m) !== 'ok'), reste = seules.length - reperees;
          const gardees = reste <= 0 ? [] : ko.length === reste ? ko : seules;
          for (const G of groupes) { G.candidates = seules.map(n => n.m); if (gardees === seules || ko.length > Math.max(0, reste)) G.m.etat = 'inconnu'; }
          for (const n of seules) if (!gardees.includes(n)) { const i = noeuds.indexOf(n); if (i >= 0) noeuds.splice(i, 1); parIp.delete(n.ip); }
          seules = gardees;
        }
      }
      if (seules.length >= 3) {
        const membres = seules.map(n => n.m), ip = seules[0].ip;
        const G = { ip, m: { ip, nom: seules.length + ' bornes Wi-Fi', type: 'Borne Wi-Fi', etat: membres.every(m => m.etat === 'ok') ? 'ok' : (membres.find(m => m.etat !== 'ok') || {}).etat },
          d: null, ports: [], facade: false, groupe: membres, sansPrise: true, sansMac: membres.filter(m => !m.mac).length, repereesAilleurs: reperees };
        for (const n of seules) { const i = noeuds.indexOf(n); if (i >= 0) noeuds.splice(i, 1); parIp.set(n.ip, G); }
        noeuds.push(G); parIp.set(ip, G);
      }
      // (lot 228, « si tu ne sais pas où les mettre, ne les mets pas sur le schéma, ou alors en info à côté ») les copieurs,
      // caméras, automates… dont la prise n'est pas connue (66 copieurs sur 115) ne vont pas au schéma : la ligne du résumé les
      // compte (« 2 copieurs sans prise connue »), la liste au survol ; la recherche les trouve encore. Un équipement épinglé reste.
      for (const f of FAMILLES.filter(x => x.grouper)) {
        const sans = noeuds.filter(n => !n.facade && !n.groupe && f.types.includes(String(n.m.type)) && !lies.has(n.ip) && !n.m.epingle && !n.wifiDe);   // (ADRIA) un client Wi-Fi a sa borne
        if (!sans.length) continue;
        for (const n of sans) { const i = noeuds.indexOf(n); if (i >= 0) noeuds.splice(i, 1); parIp.delete(n.ip); }
        sansPrise.push({ cle: f.cle, un: f.un || f.nom.toLowerCase(), membres: sans.map(n => n.m) });
      }
    }
    // ce qui est branché sur chaque port (toutes les machines du parc, pas seulement celles de baie)
    const occupants = new Map();
    for (const m of (tous || eqs)) {
      const br = m.branchement; if (!br || !br.switchIp || !parIp.has(br.switchIp)) continue;
      const p = trouverPort(parIp.get(br.switchIp), br.port); if (!p) continue;
      const k = br.switchIp + '|' + p.index; if (!occupants.has(k)) occupants.set(k, []);
      if (!occupants.get(k).some(x => x.ip === m.ip)) occupants.get(k).push(m);
    }
    // les VLAN du bâtiment, avec leur nom
    const vlans = new Map();
    for (const n of noeuds) {
      for (const v of ((n.d && n.d.vlans) || [])) if (+v.id > 0 && !vlans.has(+v.id)) vlans.set(+v.id, String(v.nom || ''));
      for (const p of n.ports) { const nv = natifDe(p); if (nv && !vlans.has(nv)) vlans.set(nv, ''); for (const e of etiqDe(p)) if (!vlans.has(e)) vlans.set(e, ''); }
    }
    const ids = [...vlans.keys()].sort((a, b) => a - b);
    // (lot 212, « notre code couleur Fondation : bleu pour les rocades, jaune pour le PoE, vert pour la téléphonie, l'usager en
    // violet, le NAC en rouge, le reste tu improvises ») un VLAN prend la couleur de son RÔLE, reconnu à son nom ; les autres,
    // des teintes calculées loin de ce code (ni bleu, ni jaune, ni gris), dans l'ordre de leurs numéros
    const couleurs = new Map(); let iAutre = 0;
    for (const id of ids) { const nom = vlans.get(id) || '', r = VLAN_ROLES.find(([re]) => re.test(nom)); couleurs.set(id, r ? r[1] : PALETTE[iAutre++ % PALETTE.length]); }   // (ADRIA) plus de gris : la palette reboucle
    // un câble sans prise connue, doublé d'un câble à prise connue entre les mêmes équipements : il est de trop
    for (const [k, c] of [...cables]) if (!c.pa && !c.pb && [...cables.values()].some(x => x !== c && x.a === c.a && x.b === c.b && (x.pa || x.pb))) cables.delete(k);
    const liste = [...cables.values()];
    for (const c of liste) {
      const pv = (c.pa && (natifDe(c.pa) != null || etiqDe(c.pa).length)) ? c.pa : (c.pb && (natifDe(c.pb) != null || etiqDe(c.pb).length) ? c.pb : null);
      c.natif = pv ? natifDe(pv) : null; c.etiq = pv ? etiqDe(pv) : [];
      c.vitesse = (c.pa && c.pa.vitesse) || (c.pb && c.pb.vitesse) || null;
      // un agrégat : la somme de ses prises actives (2 × 1 Gb/s = 2 Gb/s)
      for (const [p, ip] of [[c.pa, c.a], [c.pb, c.b]]) {
        if (!p || !p.agregat || !Array.isArray(p.agregat.ports) || p.agregat.ports.length < 2) continue;
        const n = parIp.get(ip), s = p.agregat.ports.map(i => n.ports.find(x => +x.index === +i)).filter(x => x && x.up && x.vitesse).reduce((t, x) => t + x.vitesse, 0);
        c.agregat = p.agregat.ports.map(Number); if (s) c.vitesse = s; break;
      }
      c.accord = (c.pa && c.pb && (natifDe(c.pa) != null || etiqDe(c.pa).length) && (natifDe(c.pb) != null || etiqDe(c.pb).length))
        ? (natifDe(c.pa) === natifDe(c.pb) && etiqDe(c.pa).sort().join(',') === etiqDe(c.pb).sort().join(',') ? 'oui' : 'non') : '';
    }
    // (ADRIA, modification locale, « le schéma toujours le bordel ») plusieurs câbles entre une même machine et un même switch (un
    // hyperviseur et ses 6 cartes, le Veeam et ses 5) : UN câble, un FAISCEAU, posé sur la prise du milieu ; ses prises sous un
    // cadre « N câbles » sur la façade, comme les bornes regroupées ; le détail de chaque carte reste au survol
    {
      const paires = new Map();
      for (const c of liste) {
        if (c.virtuel || c.groupe || c.agregat) continue;
        const A = parIp.get(c.a), B = parIp.get(c.b); if (!A || !B) continue;
        let S = null, N = null, pS = null;
        if (A.facade && !B.facade && c.pa && !c.pb) { S = A; N = B; pS = c.pa; } else if (B.facade && !A.facade && c.pb && !c.pa) { S = B; N = A; pS = c.pb; } else continue;
        const k = S.ip + '|' + N.ip; if (!paires.has(k)) paires.set(k, []); paires.get(k).push({ c, S, pS });
      }
      const retires = new Set();
      for (const l of paires.values()) {
        if (l.length < 2) continue;
        l.sort((x, y) => colonnePort(x.S, x.pS) - colonnePort(y.S, y.pS));
        const g = l[Math.floor((l.length - 1) / 2)], c = g.c;
        c.groupe = l.map(x => +x.pS.index); c.nGroupe = l.length; c.texteGroupe = l.length + ' câbles'; c.groupeIp = g.S.ip;
        c.vitesse = l.reduce((t, x) => t + (+x.c.vitesse || 0), 0) || c.vitesse;
        c.sources = [l.length + ' câbles vers ' + nomDe(g.S.m) + ' : ' + l.map(x => court(x.pS.nom) + (x.c.natif != null ? ' (VLAN ' + x.c.natif + ')' : '')).join(', ')]
          .concat([...new Set(l.flatMap(x => x.c.sources || []))]);
        for (const x of l) if (x.c !== c) retires.add(x.c);
      }
      if (retires.size) for (let i = liste.length - 1; i >= 0; i--) if (retires.has(liste[i])) liste.splice(i, 1);
    }
    // (lot 227) les VLAN d'une VM, sur son lien virtuel : celui de la prise de son serveur (natif, la prise n'étant pas un
    // trunk), puis ceux de ses autres cartes vues ailleurs (SRV-FOG : VLAN 1 par SW0108 port 18, VLAN 4 par SW0110 port 8)
    for (const v of virtuels) {
      const vm = parIp.get(v.b), H = parIp.get(v.a); if (!vm || !H) continue;
      const l = [], br = vm.m.branchement;
      if (br && br.switchIp && parIp.has(br.switchIp)) { const p = trouverPort(parIp.get(br.switchIp), br.port); if (p && !etiqDe(p).length && natifDe(p) != null) l.push(natifDe(p)); }
      v.cartes = (H.cartesVm || []).filter(x => x.vm === vm.m);
      for (const x of v.cartes) if (x.natif != null && !l.includes(x.natif)) l.push(x.natif);
      v.vlans = l;
    }
    // (ADRIA) les clients Wi-Fi des bornes (voir prisesBorne) : toutes les machines du parc vues sur la prise d'une borne, pour la
    // bulle et le tableau des ports ; et, pour celles du schéma, un lien Wi-Fi vers la borne (ou la carte qui la regroupe) — sauf
    // si un vrai câble la relie déjà ailleurs
    const wifi = new Map(), wifiClients = new Map();   // ip du client -> ip de la borne ; ip de la borne -> [machines]
    for (const m of (tous || eqs)) {
      const b = borneDe(m); if (!b) continue;
      wifi.set(m.ip, b); if (!wifiClients.has(b)) wifiClients.set(b, []); wifiClients.get(b).push(m);
    }
    for (const n of noeuds) {
      if (!n.wifiDe) continue;
      const B = parIp.get(n.wifiDe); if (!B || B === n || !noeuds.includes(B)) continue;
      if (liste.some(c => c.a === n.ip || c.b === n.ip)) continue;
      n.wifiLien = true;
      virtuels.push({ a: B.ip, b: n.ip, pa: null, pb: null, virtuel: true, wifi: true, natif: null, etiq: [], vitesse: null, vlans: [], sources: ['client Wi-Fi de la borne'] });
    }
    return { noeuds, parIp, cables: liste, occupants, vlans, couleurs, ids, relations: relations.filter(r => parIp.has(r.a) && parIp.has(r.b) && r.a !== r.b),
      virtuels: virtuels.filter(v => parIp.has(v.a) && parIp.has(v.b) && noeuds.includes(parIp.get(v.b))), sansPrise, wifi, wifiClients };
  }

  // ------------------------------------------------------------------ la disposition automatique, depuis le routeur ---
  // (lot 209, « tout s'emmêle à la DG » ; « repasser sur tous les schémas ») une disposition EN ARBRE : le switch de cœur (celui
  // des routeurs), le routeur AU-DESSUS de lui, les switchs qu'il alimente À SA DROITE, en rangée, dans l'ordre de ses ports ;
  // les cartes de chaque switch au-dessus de lui (rangée du haut de la façade) ou au-dessous (rangée du bas), en colonnes dans
  // l'ordre des ports. Mesuré sur les 48 bâtiments (banc de revue) : croisements de câbles 44 → 11 à la DG, 241 → 61 à
  // Penalle, 105 → 13 à Tigwen. Les parties sans lien connu à part, en bas. Quelques nouveaux venus dans une disposition faite
  // à la main : chacun près de ce à quoi il est relié, sur une place libre.
  function disposerAuto(M, tailles, fixes) {
    const T = (ip) => tailles.get(ip) || { w: 200, h: 80 };
    const ar = (v) => Math.round(v / GRILLE) * GRILLE;
    const adj = new Map();
    // la rangée de la prise sur la façade (1 en haut, 2 en bas, 0 : une seule rangée ou pas de prise) — voir facade()
    const rangDe = (ip, p) => { const n = M.parIp.get(ip); if (!n || !p || n.ports.length <= 12) return 0; return rangPort(n, p); };   // (ADRIA) par membre pour une pile
    const lien = (a, b, port, rang) => { if (!adj.has(a)) adj.set(a, []); if (!adj.get(a).some(e => e.ip === b)) adj.get(a).push({ ip: b, port, rang }); };
    // (ADRIA, modification locale) l'ordre d'une prise : sa COLONNE sur la façade, pas son numéro d'interface (dans une pile
    // Huawei, le membre 4 a des numéros plus petits que le membre 3 : ses équipements passaient avant, et les câbles se
    // croisaient). Un équipement à plusieurs câbles vers un même switch (un hyperviseur et ses 6 cartes) : la colonne médiane
    // de ses prises, et la rangée qui en porte le plus — plus seulement celles de son premier câble.
    const ordreP = (ip, p) => { const n = M.parIp.get(ip); return n && p ? colonnePort(n, p) * 4 + (rangDe(ip, p) || 0) : 99999; };
    const parPaire = new Map();
    const noter = (a, b, p) => { const k = a + '|' + b; if (!parPaire.has(k)) parPaire.set(k, { a, b, l: [] }); if (p) parPaire.get(k).l.push({ o: ordreP(a, p), r: rangDe(a, p) }); };
    for (const c of M.cables) { noter(c.a, c.b, c.pa); noter(c.b, c.a, c.pb); }
    for (const { a, b, l } of parPaire.values()) {
      if (!l.length) { lien(a, b, 99999, 0); continue; }
      const os = l.map(x => x.o).sort((x, y) => x - y), med = os[Math.floor((os.length - 1) / 2)];
      const n1 = l.filter(x => x.r === 1).length, n2 = l.filter(x => x.r === 2).length;
      lien(a, b, med, !n1 && !n2 ? l[0].r : (n1 >= n2 ? 1 : 2));
    }
    for (const r of (M.relations || [])) { lien(r.a, r.b, 999); lien(r.b, r.a, 999); }
    for (const v of (M.virtuels || [])) { lien(v.a, v.b, 999); lien(v.b, v.a, 999); }   // (lot 225) une VM près de son hyperviseur
    const parIp = new Map(M.noeuds.map(n => [n.ip, n]));
    const libres = M.noeuds.filter(n => !fixes.has(n.ip));
    const pos = new Map();
    if (!libres.length) return pos;
    const GX = 60, GY = 130;

    if (fixes.size) {
      const occupes = [...fixes].map(([ip, p]) => ({ g: p.x, h: p.y, d: p.x + T(ip).w, b: p.y + T(ip).h }));
      const libre = (x, y, w, h) => !occupes.some(r => x < r.d + 40 && x + w > r.g - 40 && y < r.b + 40 && y + h > r.h - 40);
      const reste = [];
      for (const n of libres) {
        const t = T(n.ip);
        const voisin = (adj.get(n.ip) || []).map(e => ({ ip: e.ip, p: fixes.get(e.ip) || pos.get(e.ip) })).find(v => v.p);
        let ok = null;
        if (voisin) {
          const tv = T(voisin.ip), cx = voisin.p.x + tv.w / 2 - t.w / 2, cy = voisin.p.y + tv.h / 2 - t.h / 2;
          const essais = [];
          for (let r = 1; r <= 4 && !ok; r++) essais.push([cx, voisin.p.y - r * (t.h + 80)], [cx, voisin.p.y + tv.h + 80 + (r - 1) * (t.h + 80)],
            [voisin.p.x + tv.w + 60 + (r - 1) * (t.w + 60), cy], [voisin.p.x - 60 - r * t.w - (r - 1) * 60, cy]);
          for (const [x0, y0] of essais) { const x = ar(x0), y = ar(y0); if (x >= 0 && y >= 0 && libre(x, y, t.w, t.h)) { ok = { x, y }; break; } }
        }
        if (ok) { pos.set(n.ip, ok); occupes.push({ g: ok.x, h: ok.y, d: ok.x + t.w, b: ok.y + t.h }); } else reste.push(n);
      }
      let y = Math.max(0, ...occupes.map(r => r.b)) + 140, x = 0, h = 0;
      for (const n of reste) { const t = T(n.ip); if (x > 0 && x + t.w > 1400) { x = 0; y += h + 80; h = 0; } pos.set(n.ip, { x, y }); x += t.w + GX; h = Math.max(h, t.h); }
      return pos;
    }

    // l'arbre : depuis le switch qui porte le plus de routeurs (sinon le plus gros), en largeur, enfants dans l'ordre des ports
    const estRouteur = (n) => n && (n.m.type === 'Routeur' || n.m.type === 'Pare-feu');
    const score = (n) => (adj.get(n.ip) || []).filter(e => estRouteur(parIp.get(e.ip))).length * 1000 + (n.m.roleReseau === 'maitre' ? 500 : 0) + n.ports.length + (adj.get(n.ip) || []).length;
    const candidats = [...M.noeuds.filter(n => n.facade).sort((a, b) => score(b) - score(a)), ...M.noeuds.filter(n => !n.facade && adj.has(n.ip))];
    const vus = new Set(), arbres = [];
    for (const r of candidats) {
      if (vus.has(r.ip) || !adj.has(r.ip)) continue;
      const enfants = new Map(), dessus = [];
      vus.add(r.ip); const file = [r.ip];
      // les routeurs reliés au cœur, et à rien d'autre de plus bas : au-dessus de lui — (lot 212, « le routeur en bas, comme ça
      // les liaisons ne passent pas au travers du switch ») sauf s'ils ne sont branchés que sur UNE rangée de sa façade : ils se
      // rangent alors avec les cartes de cette rangée, sous le switch pour la rangée du bas (Tigwen : SW1507 port 48)
      const rangsVers = (a, b) => new Set(M.cables.filter(c => (c.a === a && c.b === b) || (c.a === b && c.b === a)).map(c => rangDe(a, c.a === a ? c.pa : c.pb)));
      for (const e of (adj.get(r.ip) || []).slice().sort((x, y) => x.port - y.port)) {
        const n = parIp.get(e.ip);
        if (estRouteur(n) && !vus.has(n.ip) && (adj.get(n.ip) || []).every(f => f.ip === r.ip || estRouteur(parIp.get(f.ip)))) {
          const rs = rangsVers(r.ip, n.ip);
          if (rs.size === 1 && (rs.has(1) || rs.has(2))) { const ent = (adj.get(r.ip) || []).find(f => f.ip === n.ip); if (ent) ent.rang = [...rs][0]; continue; }
          vus.add(n.ip); dessus.push(n.ip);
        }
      }
      while (file.length) {
        const a = file.shift(), l = [];
        for (const e of (adj.get(a) || []).slice().sort((x, y) => x.port - y.port)) if (!vus.has(e.ip)) { vus.add(e.ip); l.push(e.ip); file.push(e.ip); }
        enfants.set(a, l);
      }
      // les routeurs reliés à d'autres routeurs du dessus (le groupe VRRP) : au-dessus aussi
      for (const ip of [...vus]) if (!dessus.includes(ip) && ip !== r.ip && estRouteur(parIp.get(ip)) && !(enfants.get(ip) || []).length && dessus.some(d => (adj.get(ip) || []).some(e => e.ip === d))) {
        dessus.push(ip); for (const l of enfants.values()) { const k = l.indexOf(ip); if (k >= 0) l.splice(k, 1); }
      }
      arbres.push({ racine: r.ip, enfants, dessus });
    }
    /* (lot 209, « pour la DG, tout s'emmêle », « repasser sur tous les schémas ») LE BLOC D'UN SWITCH : sa façade, ses
       équipements en grille JUSTE DESSOUS, et ses switchs enfants À SA DROITE, à la même hauteur — une rangée de façades,
       comme une baie couchée. Avant, le switch était centré au-dessus de tout son sous-arbre : le cœur de la DG se
       retrouvait loin de ses propres équipements, et ses câbles traversaient le plan de part en part.
       La grille se remplit PAR COLONNES, dans l'ordre des ports : les petits numéros (à gauche de la façade) dans la
       première colonne, et ainsi de suite — chaque câble descend dans le couloir de sa colonne sans en croiser d'autres. */
    const GXB = 130;   // entre deux colonnes de switchs : un couloir pour les câbles qui les relient
    // une grille de cartes, remplie par colonnes dans l'ordre des ports ; au plus large comme la façade (2 colonnes au moins
    // au-delà de 3 cartes, pas de colonne interminable)
    const grille = (ks, largeur) => {
      if (!ks.length) return { w: 0, h: 0, poser: () => {} };
      const cw = Math.max(...ks.map(k => T(k).w)) + GX, ch = Math.max(...ks.map(k => T(k).h)) + 46;
      let cols = Math.max(1, Math.floor((largeur + GX) / cw));
      if (ks.length > 3) cols = Math.max(cols, 2);
      while (cols < 6 && Math.ceil(ks.length / cols) > cols + 3) cols++;
      cols = Math.min(cols, ks.length);
      const rows = Math.ceil(ks.length / cols);
      return { w: cols * cw - GX, h: rows * ch - 46, poser: (x, y) => ks.forEach((k, i) => pos.set(k, { x: ar(x + Math.floor(i / rows) * cw), y: ar(y + (i % rows) * ch) })) };
    };
    // une COLONNE par switch : sa façade, les cartes de la rangée du HAUT de ses prises au-dessus d'elle, celles de la rangée
    // du BAS en dessous (lot 209 : chaque câble va tout droit, sans contourner le switch). hHaut = ce qui dépasse au-dessus de
    // la ligne des façades, hBas = la façade et ce qui est dessous. Les colonnes se suivent dans l'ordre de l'arbre : le cœur,
    // puis chaque switch qu'il alimente suivi des siens.
    // (lot 212, « ce switch, je l'aurais bien déplacé vers le haut ») un switch qui n'alimente rien d'autre au schéma (SW1508 de
    // Tigwen) n'est plus une colonne au bout de la rangée : il se pose au-dessus de son switch (prise de la rangée du haut) ou
    // au-dessous (rangée du bas), en ligne, au-delà de ses cartes — son câble est court et ne traverse rien
    const enLigne = (ks) => {
      if (!ks.length) return { w: 0, h: 0, poser: () => {} };
      const w = ks.reduce((s, k) => s + T(k).w, 0) + GX * (ks.length - 1), h = Math.max(...ks.map(k => T(k).h));
      return { w, h, poser: (x, y) => { let cx = x; for (const k of ks) { pos.set(k, { x: ar(cx), y: ar(y) }); cx += T(k).w + GX; } } };
    };
    const colonnes = (ip, enfants, l) => {
      const t = T(ip), kids = enfants.get(ip) || [];
      const sansSuite = (k) => !(enfants.get(k) || []).length;
      // (ADRIA, modification locale, « le schéma toujours autant le bordel ») un HYPERVISEUR (une carte, pas un switch) et ses VM,
      // qui n'alimentent rien d'autre : un BLOC posé avec les cartes de son switch — la carte de l'hyperviseur côté façade, ses
      // VM en grille derrière elle. Avant, il faisait une colonne à part, au bout de la rangée des switchs : ses six câbles et
      // ceux de ses VM traversaient tout le plan.
      const blocs = kids.filter(k => !sansSuite(k) && !parIp.get(k).facade && (enfants.get(k) || []).every(v => sansSuite(v) && !parIp.get(v).facade));
      const feuilles = kids.filter(k => sansSuite(k) && !parIp.get(k).facade), sats = kids.filter(k => sansSuite(k) && parIp.get(k).facade);
      const branches = kids.filter(k => !feuilles.includes(k) && !sats.includes(k) && !blocs.includes(k));
      const rg = (k) => ((adj.get(ip) || []).find(e => e.ip === k) || {}).rang;
      const portK = (k) => ((adj.get(ip) || []).find(e => e.ip === k) || {}).port;
      const enBlocs = (ks, haut) => {
        if (!ks.length) return { w: 0, h: 0, poser: () => {} };
        const bl = ks.map(k => {
          const vms = (enfants.get(k) || []).slice();
          const cw = vms.length ? Math.max(...vms.map(v => T(v).w)) + GX : 0;
          const g = grille(vms, Math.max(T(k).w, Math.min(3, Math.ceil(Math.sqrt(vms.length))) * cw - GX));
          return { k, g, w: Math.max(T(k).w, g.w), h: T(k).h + (g.h ? 70 + g.h : 0) };
        });
        const w = bl.reduce((s, b) => s + b.w, 0) + GX * (bl.length - 1), h = Math.max(...bl.map(b => b.h));
        return { w, h, poser: (x, y) => {
          let cx = x;
          for (const b of bl) {
            // collé à la façade : en bas de la bande du haut, en haut de celle du bas ; les VM du côté opposé
            const yb = haut ? y + h - b.h : y, xk = cx + (b.w - T(b.k).w) / 2, xg = cx + (b.w - b.g.w) / 2;
            if (haut) { if (b.g.h) b.g.poser(xg, yb); pos.set(b.k, { x: ar(xk), y: ar(yb + (b.g.h ? b.g.h + 70 : 0)) }); }
            else { pos.set(b.k, { x: ar(xk), y: ar(yb) }); if (b.g.h) b.g.poser(xg, yb + T(b.k).h + 70); }
            cx += b.w + GX;
          }
        } };
      };
      // une bande (au-dessus ou au-dessous de la façade) : les blocs dont les prises sont à gauche de celles des cartes, la grille
      // des cartes, puis les autres blocs — chaque câble monte (ou descend) sans croiser ceux des cartes
      const bande = (fs, bs, haut) => {
        const g = grille(fs, t.w);
        const ps = fs.map(portK).filter(v => v != null).sort((a, b) => a - b), med = ps.length ? ps[Math.floor(ps.length / 2)] : Infinity;
        const bG = enBlocs(bs.filter(k => (portK(k) ?? Infinity) < med), haut), bD = enBlocs(bs.filter(k => !((portK(k) ?? Infinity) < med)), haut);
        const parts = [bG, g, bD].filter(p => p.w);
        const w = parts.reduce((s, p) => s + p.w, 0) + GX * Math.max(0, parts.length - 1), h = Math.max(0, ...parts.map(p => p.h));
        return { w, h, poser: (x, y) => { let cx = x; for (const p of parts) { p.poser(cx, haut ? y + h - p.h : y); cx += p.w + GX; } } };
      };
      const gH = bande(feuilles.filter(k => rg(k) === 1), blocs.filter(k => rg(k) === 1), true);
      const gB = bande(feuilles.filter(k => rg(k) !== 1), blocs.filter(k => rg(k) !== 1), false);
      const sH = enLigne(sats.filter(k => rg(k) === 1)), sB = enLigne(sats.filter(k => rg(k) !== 1));
      l.push({ ip, t, gH, gB, sH, sB, colW: Math.max(t.w, gH.w, gB.w, sH.w, sB.w),
        hHaut: (gH.h ? gH.h + GY : 0) + (sH.h ? sH.h + GY : 0), hBas: t.h + (gB.h ? GY + gB.h : 0) + (sB.h ? GY + sB.h : 0) });
      for (const k of branches) colonnes(k, enfants, l);
      return l;
    };
    const poserCol = (c, x, y) => {
      pos.set(c.ip, { x: ar(x + (c.colW - c.t.w) / 2), y: ar(y) });
      const hautG = c.gH.h ? c.gH.h + GY : 0, basG = c.gB.h ? GY + c.gB.h : 0;
      if (c.gH.h) c.gH.poser(x + (c.colW - c.gH.w) / 2, y - GY - c.gH.h);
      if (c.gB.h) c.gB.poser(x + (c.colW - c.gB.w) / 2, y + c.t.h + GY);
      if (c.sH.h) c.sH.poser(x + (c.colW - c.sH.w) / 2, y - hautG - GY - c.sH.h);
      if (c.sB.h) c.sB.poser(x + (c.colW - c.sB.w) / 2, y + c.t.h + basG + GY);
    };
    /* (lot 211, « tu peux m'agrandir le cadre de la fenêtre ») un bâtiment TRÈS LARGE (Penalle : 8 switchs d'une traite, 20 %
       de zoom) passe à la ligne : les colonnes se rangent sur autant de lignes qu'il faut pour approcher la forme du cadre
       (deux fois plus large que haut) ; l'ordre de l'arbre est gardé, le cœur et son routeur restent en haut à gauche. */
    const RAPPORT = 1.6, ENTRE_LIGNES = 150;   // (lot 212 : 2 → 1,6, mesuré sur les 48 bâtiments ; Penalle 11 → 3 croisements)
    /* (lot 262, « tu peux arranger au mieux le plan d'Avelgenwerzh ? ») L'ÉTOILE : un cœur qui n'alimente que des switchs, quatre
       au moins, eux-mêmes sans autre switch derrière. Le cœur au milieu, le routeur à sa gauche ; au-dessus, les switchs des prises de sa
       rangée du haut, au-dessous ceux de la rangée du bas, dans l'ordre des ports — chaque câble part droit vers le sien, sans
       tourner autour du cœur. Avelgenwerzh : 3 croisements → 0, et un plan deux fois plus large que haut, à la forme de l'écran. */
    const etoile = (a, x0) => {
      const coeur = a.racine, kids = a.enfants.get(coeur) || [], suite = (k) => a.enfants.get(k) || [];
      const sw = kids.filter(k => parIp.get(k).facade), cartes = kids.filter(k => !parIp.get(k).facade);
      const rtr = [...new Set([...a.dessus, ...cartes])];
      if (sw.length < 4 || sw.length > 10 || rtr.length > 2 || rtr.some(k => !estRouteur(parIp.get(k)) || suite(k).length)) return null;
      if (sw.some(k => suite(k).some(g => parIp.get(g).facade || suite(g).length))) return null;
      const rang = (de, k) => ((adj.get(de) || []).find(e => e.ip === k) || {}).rang;
      const haut = sw.filter(k => rang(coeur, k) === 1), dess = sw.filter(k => rang(coeur, k) !== 1), nC = Math.ceil(sw.length / 2);
      while (haut.length > nC) dess.push(haut.pop());
      while (dess.length > nC) haut.push(dess.pop());
      const GV = 70, COULOIR = 115;
      // les cartes d'un switch : sur une ligne si elles y tiennent ; sous lui, toutes, pour ceux du dessous (le couloir vers le
      // cœur reste aux câbles)
      const ranger = (l, t) => { const e = enLigne(l); return e.w <= t.w + 40 ? e : grille(l, t.w); };
      const bloc = (k, sous) => { const t = T(k), l = suite(k), gH = ranger(sous ? [] : l.filter(g => rang(k, g) === 1), t), gB = ranger(sous ? l : l.filter(g => rang(k, g) !== 1), t); return { k, t, gH, gB, w: Math.max(t.w, gH.w, gB.w) }; };
      const H = haut.map(k => bloc(k, false)), B = dess.map(k => bloc(k, true)), cols = [];
      for (let i = 0; i < Math.max(H.length, B.length); i++) cols.push(Math.max(H[i] ? H[i].w : 0, B[i] ? B[i].w : 0));
      const W = cols.reduce((s, v) => s + v, 0) + GXB * (cols.length - 1), tc = T(coeur);
      const lR = rtr.reduce((s, k) => Math.max(s, T(k).w), 0);
      // le routeur à gauche du cœur : s'il dépasse des colonnes, tout se décale d'autant
      const xc0 = (W - tc.w) / 2, debord = Math.max(0, lR ? lR + 160 - xc0 : 0), xc = x0 + debord + xc0;
      const max = (l, f) => l.length ? Math.max(...l.map(f)) : 0, marge = (v) => v ? v + GV : 0;
      const yA = marge(max(H, b => b.gH.h)), finA = H.length ? yA + max(H, b => b.t.h) + marge(max(H, b => b.gB.h)) : 0;
      const yC = finA ? finA + COULOIR : 0, yB = yC + tc.h + COULOIR + marge(max(B, b => b.gH.h));
      const poserLigne = (l, y) => { let cx = x0 + debord; l.forEach((b, i) => {
        const c = cx + cols[i] / 2; pos.set(b.k, { x: ar(c - b.t.w / 2), y: ar(y) });
        if (b.gH.h) b.gH.poser(c - b.gH.w / 2, y - GV - b.gH.h); if (b.gB.h) b.gB.poser(c - b.gB.w / 2, y + b.t.h + GV);
        cx += cols[i] + GXB; }); };
      poserLigne(H, yA); poserLigne(B, yB); pos.set(coeur, { x: ar(xc), y: ar(yC) });
      // le routeur à gauche du cœur : au milieu de la première colonne quand elle est toute à lui (les câbles passent de part et
      // d'autre)
      const px = cols.length > 2 && lR ? Math.min(xc - 160, x0 + debord + (cols[0] + lR) / 2) : xc - 160;
      let yR = yC + (tc.h - (rtr.reduce((s, k) => s + T(k).h + 40, 0) - 40)) / 2;
      for (const k of rtr) { pos.set(k, { x: ar(px - T(k).w), y: ar(yR) }); yR += T(k).h + 40; }
      return { w: debord + W, h: yB + max(B, b => b.t.h + marge(b.gB.h)) };
    };
    let x = 0, bas = 0;
    for (const a of arbres) {
      const et = etoile(a, x); if (et) { x += et.w + 160; bas = Math.max(bas, et.h); continue; }
      const cols = colonnes(a.racine, a.enfants, []);
      const lD = a.dessus.reduce((s, ip) => s + T(ip).w, 0) + GX * Math.max(0, a.dessus.length - 1), hD = a.dessus.length ? Math.max(...a.dessus.map(ip => T(ip).h)) + GY : 0;
      const Wt = cols.reduce((s, c) => s + c.colW, 0) + GXB * (cols.length - 1);
      const Hb = Math.max(...cols.map(c => c.hHaut)) + Math.max(...cols.map(c => c.hBas));
      const nL = Math.max(1, Math.round(Math.sqrt(Wt / (Math.max(200, Hb) * RAPPORT))));
      const Wmax = Wt / nL;
      const lignes = []; let cur = [], w = 0;
      for (const c of cols) {
        const wc = (cur.length ? GXB : 0) + c.colW;
        if (cur.length && w + wc > Wmax * 1.08) { lignes.push(cur); cur = []; w = 0; }
        w += (cur.length ? GXB : 0) + c.colW; cur.push(c);
      }
      if (cur.length) lignes.push(cur);
      // le routeur (les routeurs) au-dessus du CŒUR (et de ses cartes du haut), pas au-dessus de toute la ligne
      const decal = Math.max(0, lD - cols[0].colW) / 2;   // un groupe de routeurs plus large que la colonne du cœur la déborde à gauche
      let dx = x + decal + (cols[0].colW - lD) / 2; for (const ip of a.dessus) { pos.set(ip, { x: ar(dx), y: 0 }); dx += T(ip).w + GX; }
      let y = hD, lMax = 0;
      lignes.forEach((li, n) => {
        const hH = Math.max(...li.map(c => c.hHaut)), hB = Math.max(...li.map(c => c.hBas));
        let cx = x + (n === 0 ? decal : 0);
        for (const c of li) { poserCol(c, cx, y + hH); cx += c.colW + GXB; }
        lMax = Math.max(lMax, cx - GXB - x);
        y += hH + hB + ENTRE_LIGNES;
      });
      x += lMax + 160; bas = Math.max(bas, y - ENTRE_LIGNES);
    }
    // sans lien connu : à part, en bas, sur des rangées
    const seuls = M.noeuds.filter(n => !pos.has(n.ip));
    let sx = 0, sy = bas + (arbres.length ? 160 : 0), sh = 0;
    const lim = Math.max(1200, x - 140);
    for (const n of seuls.sort((a, b) => (b.facade - a.facade) || numIp(a.ip) - numIp(b.ip))) { const t = T(n.ip); if (sx > 0 && sx + t.w > lim) { sx = 0; sy += sh + 70; sh = 0; } pos.set(n.ip, { x: ar(sx), y: ar(sy) }); sx += t.w + GX; sh = Math.max(sh, t.h); }
    ameliorerDisposition(pos, { T, M, parIp, rangDe, estRouteur, fixes });
    return pos;
  }

  // (ADRIA, modification locale, « essaie de faire les câbles le plus courts possible, avec le moins de croisements ») une
  // AMÉLIORATION après la disposition en arbre : deux cartes (pas les switchs, ni le routeur du dessus) reliées au même switch —
  // ou au même hyperviseur — échangent leurs places tant que « longueur des câbles + 400 px par croisement » baisse, sans
  // qu'aucune carte n'en chevauche une autre. Les câbles y sont des segments droits entre la prise (sa colonne sur la façade, en
  // haut ou en bas) et le centre de la carte : une estimation, mais qui suit les tracés réels. 1,5 s au plus.
  function ameliorerDisposition(pos, { T, M, parIp, rangDe, estRouteur, fixes }) {
    const fac = (ip) => { const n = parIp.get(ip); return !!(n && n.facade); };
    const pt = (ip, p) => {
      const q = pos.get(ip); if (!q) return null;
      const t = T(ip), n = parIp.get(ip);
      if (n && n.facade && p) { const rg = rangDe(ip, p); return [q.x + 16 + colonnePort(n, p) * 35, rg === 2 ? q.y + t.h : (rg === 1 ? q.y : q.y + t.h / 2)]; }
      return [q.x + t.w / 2, q.y + t.h / 2];
    };
    const liens = [];
    for (const c of M.cables) if (pos.has(c.a) && pos.has(c.b)) liens.push({ a: c.a, b: c.b, pa: c.pa, pb: c.pb, w: 1 });
    for (const v of (M.virtuels || [])) if (pos.has(v.a) && pos.has(v.b)) liens.push({ a: v.a, b: v.b, pa: null, pb: null, w: 0.5 });
    if (liens.length < 3) return 0;
    const parNoeud = new Map();
    liens.forEach((l, i) => { for (const ip of [l.a, l.b]) { if (!parNoeud.has(ip)) parNoeud.set(ip, []); parNoeud.get(ip).push(i); } });
    const seg = new Array(liens.length);
    const maj = (i) => { const l = liens[i]; seg[i] = [pt(l.a, l.pa), pt(l.b, l.pb)]; };
    for (let i = 0; i < liens.length; i++) maj(i);
    const longueur = (i) => { const s = seg[i]; return (Math.abs(s[0][0] - s[1][0]) + Math.abs(s[0][1] - s[1][1])) * liens[i].w; };
    const o3 = (a, b, c) => Math.sign((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]));
    const croise = (i, j) => {
      const l1 = liens[i], l2 = liens[j];
      if (l1.a === l2.a || l1.a === l2.b || l1.b === l2.a || l1.b === l2.b) return 0;   // un bout commun : pas un croisement
      const [p, q] = seg[i], [r, s] = seg[j];
      if (Math.max(p[0], q[0]) < Math.min(r[0], s[0]) || Math.max(r[0], s[0]) < Math.min(p[0], q[0]) || Math.max(p[1], q[1]) < Math.min(r[1], s[1]) || Math.max(r[1], s[1]) < Math.min(p[1], q[1])) return 0;
      return (o3(p, q, r) !== o3(p, q, s) && o3(r, s, p) !== o3(r, s, q)) ? 1 : 0;
    };
    const PX = 400;
    const coutDe = (idx) => {
      let k = 0; const dans = new Set(idx);
      for (const i of idx) {
        k += longueur(i);
        for (let j = 0; j < liens.length; j++) if (j !== i && !(dans.has(j) && j < i)) k += PX * croise(i, j) * Math.max(liens[i].w, liens[j].w);
      }
      return k;
    };
    const rectDe = (ip, q) => { const t = T(ip); return { g: q.x, h: q.y, d: q.x + t.w, b: q.y + t.h }; };
    const touche = (r, s) => r.g < s.d + 20 && r.d > s.g - 20 && r.h < s.b + 20 && r.b > s.h - 20;
    const chevauche = (ip, q, sauf) => { const r = rectDe(ip, q); for (const [k, p] of pos) { if (k === ip || sauf.has(k)) continue; if (touche(r, rectDe(k, p))) return true; } return false; };
    // ce qui peut bouger, et avec qui : les cartes reliées à un même switch (ou les VM d'un même hyperviseur)
    const mobiles = [...pos.keys()].filter(ip => !fac(ip) && parNoeud.has(ip) && !(fixes && fixes.has(ip)) && !estRouteur(parIp.get(ip)));
    const parent = (ip) => {
      for (const i of parNoeud.get(ip) || []) { const l = liens[i], o = l.a === ip ? l.b : l.a, n = parIp.get(o); if (fac(o) || (n && n.m && n.m.type === 'Hyperviseur' && o !== ip)) return o; }
      return '';
    };
    const groupes = new Map();
    for (const ip of mobiles) { const k = parent(ip); if (!groupes.has(k)) groupes.set(k, []); groupes.get(k).push(ip); }
    const t0 = performance.now(), GARDE = 4000; let echanges = 0;
    // un échange de places entre A et B : le coût de leurs liens avant et après ; rendu tel quel s'il chevauche, ou si « garder »
    // le refuse (alors tout est remis comme avant)
    const essayer = (A, B, garder) => {
      const qa = pos.get(A), qb = pos.get(B);
      const idx = [...new Set([...(parNoeud.get(A) || []), ...(parNoeud.get(B) || [])])];
      const avant = coutDe(idx);
      const na = { x: qb.x, y: qb.y }, nb = { x: qa.x, y: qa.y }, sauf = new Set([A, B]);
      pos.set(A, na); pos.set(B, nb);
      if (touche(rectDe(A, na), rectDe(B, nb)) || chevauche(A, na, sauf) || chevauche(B, nb, sauf)) { pos.set(A, qa); pos.set(B, qb); return null; }
      idx.forEach(maj);
      const delta = coutDe(idx) - avant;
      if (garder(delta)) { echanges++; return delta; }
      pos.set(A, qa); pos.set(B, qb); idx.forEach(maj); return null;
    };
    // 1. les échanges qui améliorent, groupe par groupe, jusqu'à ce qu'aucun n'améliore plus
    for (let passe = 0; passe < 6; passe++) {
      let gain = false;
      for (const l of groupes.values()) for (let x = 0; x < l.length; x++) for (let y = x + 1; y < l.length; y++) {
        if (performance.now() - t0 > GARDE) return echanges;
        if (essayer(l[x], l[y], (dl) => dl < -1) !== null) gain = true;
      }
      if (!gain) break;
    }
    // 2. un RECUIT pour sortir des impasses : des échanges au hasard, un moins bon accepté de moins en moins souvent ; la
    // meilleure disposition vue est gardée. Tirage DÉTERMINISTE (graine fixe) et nombre d'essais fixe : un même plan donne
    // toujours la même disposition, quelle que soit la vitesse du poste
    const grp = [...groupes.values()].filter(l => l.length > 1);
    if (grp.length) {
      let graine = 0x9e3779b9;
      const hasard = () => { graine |= 0; graine = graine + 0x6d2b79f5 | 0; let t = Math.imul(graine ^ graine >>> 15, 1 | graine); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
      const total = () => { let k = 0; for (let i = 0; i < liens.length; i++) { k += longueur(i); for (let j = i + 1; j < liens.length; j++) k += PX * croise(i, j) * Math.max(liens[i].w, liens[j].w); } return k; };
      let courant = total(), meilleur = courant, sauve = new Map(pos), temp = 500;
      const ESSAIS = Math.min(40000, Math.max(8000, 600 * mobiles.length));   // à la mesure du plan : ~1 s pour 60 cartes
      for (let it = 1; it <= ESSAIS; it++) {
        if (performance.now() - t0 > GARDE) break;
        const l = grp[Math.floor(hasard() * grp.length)], A = l[Math.floor(hasard() * l.length)], B = l[Math.floor(hasard() * l.length)];
        if (A === B) continue;
        const tirage = hasard();
        const dl = essayer(A, B, (d) => d < 0 || tirage < Math.exp(-d / temp));
        if (dl !== null) { courant += dl; if (courant < meilleur - 1) { meilleur = courant; sauve = new Map(pos); } }
        if (it % 150 === 0) temp *= 0.93;
      }
      for (const [k, v] of sauve) pos.set(k, v);
    }
    return echanges;
  }

  // ----------------------------------------------------------------------------------------------- les câbles ---
  const chemin = (pts) => {
    const R = 9; let d = 'M' + pts[0].join(',');
    for (let i = 1; i < pts.length - 1; i++) {
      const [x0, y0] = pts[i - 1], [x1, y1] = pts[i], [x2, y2] = pts[i + 1];
      const l1 = Math.hypot(x1 - x0, y1 - y0), l2 = Math.hypot(x2 - x1, y2 - y1), r = Math.min(R, l1 / 2, l2 / 2);
      if (r < 1) { d += ' L' + x1 + ',' + y1; continue; }
      d += ' L' + (x1 - (x1 - x0) / l1 * r) + ',' + (y1 - (y1 - y0) / l1 * r) + ' Q' + x1 + ',' + y1 + ' ' + (x1 + (x2 - x1) / l2 * r) + ',' + (y1 + (y2 - y1) / l2 * r);
    }
    return d + ' L' + pts[pts.length - 1].join(',');
  };

  // ---------------------------------------------------------------------------------------------------- la vue ---
  let bulleG = null;
  const bulleGlobale = () => { if (!bulleG || !bulleG.isConnected) { bulleG = el('div', 'bx-bulle'); bulleG.hidden = true; document.body.append(bulleG); } return bulleG; };
  // une vue quittée (autre page, autre bâtiment) ne laisse pas sa bulle ouverte
  document.addEventListener('pointerdown', (e) => { if (bulleG && !bulleG.hidden && !(e.target.closest && e.target.closest('.bx-port'))) bulleG.hidden = true; }, true);
  const etats = new Map();   // cle -> { zoom, x, y, place, choisi, sansInactifs, edition, brouillon }
  let dernier = { cle: '', sig: '', el: null };

  function empreinte(cle, eqs, details, dispo) {
    const b = [];
    for (const m of eqs) if (auSchema(m)) b.push(m.ip, m.etat, m.nom || '', m.branchement ? m.branchement.switchIp + ':' + m.branchement.port : '', m.unifi ? (m.unifi.uplinkMac || '') + ':' + (m.unifi.uplinkPort || '') : '');
    for (const m of eqs) if (m.branchement && !auSchema(m)) b.push(m.ip + '@' + m.branchement.switchIp + ':' + m.branchement.port);
    for (const [ip, d] of details) b.push(ip, d && d.resume ? d.resume.lu : '');
    return cle + '|' + b.join(',') + '|' + (dispo.etat) + '|' + (dispo.d.modifie ? dispo.d.modifie.le : '');
  }

  function vue(s, eqs, opts) {
    opts = opts || {};
    const cle = String(opts.cle || s.cidr || s.nom);
    const details = opts.details || new Map();
    // (lot 235) la téléphonie du site : le VLAN, l'autocom suivi ici et tous les autres (leur nom, leur adresse, leur état)
    const tl = opts.telephonie || {};
    telSite.vlan = +tl.vlan || 100; telSite.ici = Array.isArray(tl.ici) ? tl.ici : []; telSite.tous = Array.isArray(tl.tous) ? tl.tous : [];
    const sigTel = telSite.tous.map(a => a && a.ip + ':' + a.etat).join(',') + '/' + telSite.ici.map(a => a && a.ip).join(',');
    const relire = () => { dernier.sig = ''; if (typeof opts.rafraichir === 'function') opts.rafraichir(); };
    const dispo = lireDispo(cle, relire);
    const cleEtat = (opts.mur ? 'mur:' : '') + cle;
    if (!etats.has(cleEtat)) etats.set(cleEtat, { zoom: 0.8, x: null, y: null, place: false, choisi: '', sansInactifs: lsLire('phare-br-inactifs', false), edition: false, brouillon: null, masques: new Set(lsLire('phare-br-masques-' + cle, [])) });
    const st = etats.get(cleEtat);
    // en cours de modification : rien n'est refait sous la main de celui qui range
    // (lot 233, « toujours pas mon autocom ») sauf si un équipement est apparu ou a disparu depuis l'entrée en modification —
    // la vue figée ne l'aurait jamais montré — et que rien n'est en cours (geste, enregistrement, nom) : elle est refaite, et la
    // modification continue (ses places sont déjà enregistrées ; seul l'historique Ctrl+Z repart de zéro)
    if (st.edition && dernier.cle === cle && dernier.el) {
      if (dernier.pannes) dernier.pannes(eqs);   // (lot 257)
      if (dernier.el._occupe && dernier.el._occupe()) return dernier.el;
      const fc0 = famillesCachees();
      const ips0 = modele(eqs.filter(m => !auSchema(m) || familleDe(m) === 'reseau' || !fc0.has(familleDe(m))), details, opts.tous, fc0).noeuds.map(n => n.ip).sort().join(',');
      if (ips0 === dernier.ips) return dernier.el;
    }
    const sig = empreinte(cle, eqs, details, dispo) + '|' + sigTel;
    if (dernier.cle === cle && dernier.sig === sig && dernier.el) { if (dernier.pannes) dernier.pannes(eqs); return dernier.el; }   // (lot 257)
    // les switchs du bâtiment qu'on n'a pas encore lus en détail (UniFi compris) : lus, puis la vue se refait
    if (typeof opts.lireDetail === 'function') {
      const manquants = eqs.filter(m => m.type === 'Equipement reseau' && !details.has(m.ip) && (m.unifi || (m.snmp && m.snmp.atteignable)));
      if (manquants.length) Promise.all(manquants.map(m => opts.lireDetail(m.ip).then(d => !!d))).then(r => { if (r.some(Boolean)) relire(); });
    }
    const racine = el('section', 'bx' + (opts.mur ? ' bx-mur' : ''));
    // (ADRIA, « mettre un filtre et enlever les câbles en transparence ») les câbles des autres prises d'un LAG ou d'un faisceau :
    // cachés sauf demande (puce « Câbles en plus » de la légende, choix retenu sur ce poste, pour tous les bâtiments)
    if (!lsLire('phare-bx-cables-en-plus', false)) racine.classList.add('bx-sans-fantomes');
    // (lot 227) le filtre par famille : ce qui est caché ne va pas au schéma (switchs, routeur et pare-feu toujours) ; la
    // disposition garde la place de ce qui est caché
    const famCachees = famillesCachees();
    const candidats = eqs.filter(auSchema);
    const M = modele(eqs.filter(m => !auSchema(m) || familleDe(m) === 'reseau' || !famCachees.has(familleDe(m))), details, opts.tous, famCachees);
    if (!M.noeuds.length) { racine.append(el('p', 'sd-attente', 'Aucun switch, routeur ni serveur relevé dans ce bâtiment.')); dernier = { cle, sig, el: racine }; return racine; }
    if (!st.choisi || !M.parIp.has(st.choisi)) { const f = M.noeuds.find(n => n.facade && n.ports.length && n.m.roleReseau === 'maitre') || M.noeuds.find(n => n.facade && n.ports.length); st.choisi = f ? f.ip : ''; }
    const coul = (v) => M.couleurs.get(+v) || '#94a3b8';
    const vis = (l) => l.filter(v => !st.masques.has(+v));
    const chip = (v, txt) => { const c = el('span', 'bx-vl', txt != null ? txt : String(v)); c.style.setProperty('--c', coul(v)); c.title = 'VLAN ' + v + (M.vlans.get(+v) ? ' · ' + M.vlans.get(+v) : ''); return c; };

    // --- la barre : zoom, modification de la disposition
    const barre = el('div', 'bx-barre');
    const bouton = (txt, titre, f, cls) => { const x = el('button', 'bx-btn' + (cls ? ' ' + cls : ''), txt); x.type = 'button'; x.title = titre; x.onclick = f; return x; };
    const zoomTxt = el('span', 'bx-zoom', Math.round(st.zoom * 100) + ' %');
    const gZoom = el('div', 'bx-groupe');
    // (lot 212, « qu'on puisse imprimer en A3 et que le plan s'adapte ») le format de la feuille, retenu sur ce poste : la page
    // impose ce format à l'impression et le plan s'y met à l'échelle
    const papier = el('select', 'bx-papier'); papier.title = 'Format de la feuille (paysage)'; papier.setAttribute('aria-label', 'Format de la feuille');
    for (const f of Object.keys(PAPIERS)) { const o = el('option', '', f); o.value = f; papier.append(o); }
    papier.value = PAPIERS[lsLire('phare-bx-papier', 'A4')] ? lsLire('phare-bx-papier', 'A4') : 'A4';
    papier.onchange = () => lsEcrire('phare-bx-papier', papier.value);
    // (lot 256, « imprimer juste le plan, sans la partie du haut, pour qu'il prenne un max de place ») ni titre ni légende
    const labSeul = el('label', 'bx-seul'), seul = el('input'); seul.type = 'checkbox'; seul.checked = lsLire('phare-bx-plan-seul', false) === true;
    seul.onchange = () => lsEcrire('phare-bx-plan-seul', seul.checked);
    labSeul.title = 'Imprimer le plan sans le titre ni la légende, en plus grand'; labSeul.append(seul, el('span', '', 'Plan seul'));
    gZoom.append(bouton('−', 'Zoom arrière', () => zoomer(st.zoom / 1.2)), zoomTxt, bouton('+', 'Zoom avant', () => zoomer(st.zoom * 1.2)), bouton('Ajuster', 'Tout le bâtiment dans la fenêtre', () => ajuster()),
      // (ADRIA, fusion du 16/12) le bouton local « Schéma seul » du 09/12 cède la place à la case « Plan seul » du lot 256, qui fait la même chose
      bouton('Imprimer', 'Imprimer le schéma du bâtiment et sa légende (une page paysage, au format choisi à côté)', () => imprimer(papier.value, seul.checked)), papier, labSeul);
    const gEd = el('div', 'bx-groupe bx-ed');
    // (lot 227, « pouvoir rechercher un équipement ») un nom, une adresse, une MAC : sur les cartes, et dans ce qui est branché sur
    // chaque port (un poste, une imprimante…) — les trouvés ressortent, le reste s'estompe ; Entrée : le suivant, Échap : effacer
    const cherche = el('input', 'bx-cherche'); cherche.type = 'search'; cherche.placeholder = 'Chercher : nom, adresse, MAC…';
    cherche.setAttribute('aria-label', 'Chercher un équipement sur le schéma'); cherche.value = st.cherche || '';
    const chercheTx = el('span', 'bx-cherche-tx');
    const gCherche = el('div', 'bx-groupe bx-groupe-cherche'); gCherche.append(cherche, chercheTx);
    barre.append(gZoom, gEd, gCherche);
    const pl = (n, un, des) => n + ' ' + (n > 1 ? des : un);
    const res = el('span', 'bx-resume', [pl(M.noeuds.filter(n => n.facade).length, 'switch', 'switchs'), pl(M.noeuds.filter(n => !n.facade).length, 'autre équipement (de baie ou surveillé)', 'autres équipements (de baie ou surveillés)'), pl(M.cables.length, 'liaison', 'liaisons')].join(' · '));
    barre.append(res);
    // (lot 229) les liaisons qui se longent encore faute de place (rempli au tracé des câbles) — (lot 230) en badge sur le coin du
    // plan, hors de la barre : son apparition ne décale plus la page
    const alerteCables = el('div', 'bx-alerte-cables'), alerteTx = el('span', ''); alerteCables.append(alerteTx);
    // (lot 228) ce qui n'est pas au schéma faute de prise connue : compté ici, la liste au survol
    for (const g of (M.sansPrise || [])) {
      const n = g.membres.length, x = el('span', 'bx-sans-prise', ' · ' + n + ' ' + (n > 1 ? g.un.replace(/^\S+/, '$&s') : g.un) + ' sans prise connue');
      x.title = (n > 1 ? 'Ces équipements ne sont' : 'Cet équipement n’est') + ' pas au schéma : aucun switch lu par Phare (contrôleur UniFi, tables des switchs) ne les voit — branchés derrière un petit switch, sur un autre réseau, ou éteints.\n'
        + g.membres.map(m => '· ' + nomDe(m) + ' — ' + m.ip + ((m.identite && m.identite.produit) ? ' · ' + m.identite.produit : '') + (etatDe(m) !== 'ok' ? ' (' + etatDe(m) + ')' : '')).join('\n');
      res.append(x);
    }

    // --- la légende : les VLAN (un clic les masque ou les montre), et comment lire
    const leg = el('div', 'bx-legende');
    const lv = el('div', 'bx-vlans');
    for (const id of M.ids) {
      const b = el('button', 'bx-vchip' + (st.masques.has(id) ? ' bx-masque' : '')); b.type = 'button';
      b.style.setProperty('--c', coul(id));
      b.append(el('i'), el('b', '', String(id)), el('span', '', M.vlans.get(id) || ''));
      b.title = st.masques.has(id) ? 'VLAN ' + id + ' masqué : cliquer pour le montrer' : 'Cliquer pour masquer le VLAN ' + id;
      b.onclick = () => { if (st.masques.has(id)) st.masques.delete(id); else st.masques.add(id); lsEcrire('phare-br-masques-' + cle, [...st.masques]); dernier.sig = ''; if (typeof opts.rafraichir === 'function') opts.rafraichir(); };
      lv.append(b);
    }
    if (!M.ids.length) lv.append(el('span', 'bx-muet', 'VLAN pas encore lus (lecture détaillée des switchs toutes les 15 minutes)'));
    // (lot 255, « un filtre pour cacher les câbles transparents ») les câbles du routeur de secours, cachés ou non (ce poste)
    const secoursCache = lsLire('phare-bx-secours-cache', false) === true;
    // (lot 212) le code couleur des câbles, avant les VLAN
    const code = el('div', 'bx-code');
    for (const [cls, txt, titre] of [['bx-c-rocade', 'Rocade', 'Câble entre switchs, ou vers le routeur'], ['bx-c-poe', 'PoE', 'Câble qui alimente l’équipement en PoE (le port est en jaune sur la façade)'],
      ['bx-c-routeur', 'Routeur', 'La sortie Internet du bâtiment : sa carte est encadrée, ses prises sont cerclées sur les façades']]) {
      const x = el('span', 'bx-cchip ' + cls); x.title = titre; x.append(el('i'), el('b', '', txt)); code.append(x);
    }
    if (M.cables.some(c => c.secours) && !secoursCache) {   // (lot 226)
      const x = el('span', 'bx-cchip bx-c-secours'); x.title = 'Câble du routeur de secours : en transparence, il ne sert qu’en cas de panne du nominal';
      x.append(el('i'), el('b', '', 'Secours')); code.append(x);
    }
    if ((M.virtuels || []).some(v => !v.wifi)) {   // (lot 225)
      const x = el('span', 'bx-cchip bx-c-vm'); x.title = 'Lien entre un hyperviseur et une machine virtuelle qu’il héberge : ce n’est pas un câble, la VM passe par le câble de son serveur';
      x.append(el('i'), el('b', '', 'Machine virtuelle')); code.append(x);
    }
    if ((M.virtuels || []).some(v => v.wifi)) {   // (ADRIA) les clients Wi-Fi d'une borne
      const x = el('span', 'bx-cchip bx-c-wifi'); x.title = 'Client Wi-Fi d’une borne : ce n’est pas un câble. La borne fait passer le trafic de ses clients par son propre câble, et le switch voit leurs adresses sur la prise de la borne';
      x.append(el('i'), el('b', '', 'Wi-Fi')); code.append(x);
    }
    // (ADRIA) la puce qui montre ou cache les câbles des autres prises (tracerFantomes) ; cachés, ils ne sont même pas calculés :
    // le premier clic les trace
    const prisesEnPlus = (p) => !!(p && p.agregat && Array.isArray(p.agregat.ports) && p.agregat.ports.length > 1);
    if (M.cables.some(c => prisesEnPlus(c.pa) || prisesEnPlus(c.pb) || (c.texteGroupe && Array.isArray(c.groupe) && c.groupe.length > 1))) {
      const x = el('button', 'bx-cchip bx-c-fantome'); x.type = 'button';
      x.append(el('i'), el('b', '', 'Câbles en plus'));
      const maj = () => {
        const vus = !racine.classList.contains('bx-sans-fantomes');
        x.classList.toggle('bx-masque', !vus); x.setAttribute('aria-pressed', String(vus));
        x.title = (vus ? 'Cacher' : 'Montrer') + ' les câbles des autres prises d’un LAG ou d’un faisceau (fins, en transparence, sous les câbles du plan) — choix retenu sur ce poste, pour tous les bâtiments';
      };
      x.onclick = () => {
        const vus = racine.classList.contains('bx-sans-fantomes');   // le nouvel état
        lsEcrire('phare-bx-cables-en-plus', vus);
        racine.classList.toggle('bx-sans-fantomes', !vus); maj();
        if (vus && typeof racine._fantomesAFaire === 'function') { const f = racine._fantomesAFaire; racine._fantomesAFaire = null; f(); }
      };
      maj(); code.append(x);
    }
    // (lot 227) les familles d'équipements : un clic les cache ou les montre (choix retenu sur ce poste, pour tous les bâtiments)
    const fam = el('div', 'bx-vlans bx-familles');
    const compte = new Map(); for (const m of candidats) { const f = familleDe(m); if (f !== 'reseau') compte.set(f, (compte.get(f) || 0) + 1); }
    // (lot 234, « je ne suis pas en modif mais pas d'autocom ») un autocom vu par le contrôleur compte aussi : sans lui, la puce
    // « Téléphonie » n'existait pas à la DG — cachée ailleurs (au lycée), la famille restait cachée ici sans moyen de la remontrer
    for (const m of eqs) {
      if (m.type !== 'Equipement reseau') continue;
      const dd = details.get(m.ip);
      for (const p of ((dd && Array.isArray(dd.ports)) ? dd.ports : [])) for (const h of autocomsDuPort(p, (dd && dd.vlans) || [])) if (h && AUTOCOM_RE.test(String(h.nom || ''))) compte.set('telephonie', (compte.get('telephonie') || 0) + 1);
    }
    if (compte.size) {
      fam.append(el('span', 'bx-fam-tx', 'Équipements :'));
      for (const f of FAMILLES) {
        const n = compte.get(f.cle); if (!n) continue;
        const cache = famCachees.has(f.cle);
        const b = el('button', 'bx-vchip bx-fchip' + (cache ? ' bx-masque' : '')); b.type = 'button';
        // (lot 260, « le filtre Écrans ne fait rien apparaître ») ceux dont la prise n'est pas connue ne sont pas au schéma : le dire
        const hors = cache ? 0 : (((M.sansPrise || []).find(x => x.cle === f.cle) || {}).membres || []).length;
        b.append(el('b', '', f.nom), el('span', '', !hors ? String(n) : hors >= n ? n + ' sans prise' : (n - hors) + ' sur ' + n));
        if (hors && hors >= n) b.classList.add('bx-hors-plan');
        b.title = (hors ? hors + ' sur ' + n + ' : Phare ne sait pas sur quelle prise, ils ne sont pas sur le schéma (leur liste : au survol du résumé, en haut à droite)\n' : '') + (cache ? 'Montrer' : 'Cacher') + ' : ' + f.nom.toLowerCase() + ' (' + n + ' dans ce bâtiment) — choix retenu sur ce poste, pour tous les bâtiments';
        b.onclick = () => {
          if (st.edition) return;
          const s2 = famillesCachees(); if (s2.has(f.cle)) s2.delete(f.cle); else s2.add(f.cle);
          lsEcrire('phare-bx-familles-cachees', [...s2]); relire();
        };
        fam.append(b);
      }
    }
    const nSecours = M.cables.filter(c => c.secours).length;   // (lot 255)
    if (nSecours) {
      const b = el('button', 'bx-vchip bx-fchip' + (secoursCache ? ' bx-masque' : '')); b.type = 'button'; b.setAttribute('aria-pressed', secoursCache ? 'false' : 'true');
      b.append(el('b', '', 'Liens de secours'), el('span', '', String(nSecours)));
      b.title = (secoursCache ? 'Montrer' : 'Cacher') + ' les câbles du routeur de secours (en transparence) — choix retenu sur ce poste, pour tous les bâtiments';
      b.onclick = () => { if (st.edition) return; lsEcrire('phare-bx-secours-cache', !secoursCache); relire(); };
      fam.append(b);
    }
    leg.append(code, fam, lv, el('p', 'bx-lire', 'Câble : bleu = rocade (switch ↔ switch ou routeur), jaune = alimente en PoE, sinon la couleur de son VLAN natif (une liaison qui ne porte qu’un seul VLAN autre que le 1 — téléphonie, scolaire… — prend sa couleur, même vers un switch ou le routeur) ; un trunk est plus épais, ses VLAN étiquetés en petits tirets au centre (et en petits carrés dans son étiquette) ; pointillés = ports pas encore connus · Port : son cadre = son VLAN natif, en jaune = délivre du PoE, barrette = ses VLAN étiquetés, pointillés = rien de branché, ▲ = vers l’amont · survol : le détail ; clic : ses ports dans le tableau'));

    // --- la toile
    const toile = el('div', 'bx-toile'); toile.tabIndex = 0; toile.setAttribute('aria-label', 'Branchements du bâtiment : glisser pour se déplacer, molette pour zoomer');
    const dim = el('div', 'bx-dim'), plan = el('div', 'bx-plan');
    const svg = document.createElementNS(SVG, 'svg'); svg.setAttribute('class', 'bx-cables');
    plan.append(svg); dim.append(plan); toile.append(dim);
    // (lot 206, « l'étiquette de la conf du port est complètement décalée par rapport à la souris ») la bulle vit dans la page
    // elle-même : dans la vue, un parent transformé faisait de sa position « fixe » une position relative à lui
    const bulle = bulleGlobale(); bulle.hidden = true;

    // les équipements
    const nds = new Map();   // ip -> { n, e, x, y }
    const portsEl = new Map();   // ip|index -> bouton
    const occ = (n, p) => M.occupants.get(n.ip + '|' + p.index) || [];
    // (ADRIA, modification locale, « sur le port 4 j'ai rien ? il est tout blanc ») un port actif dont le switch ne donne AUCUN
    // VLAN (Huawei : le membre d'un Eth-Trunk que Phare ne sait pas lire — ses VLAN et ses adresses sont sur l'Eth-Trunk) mais
    // relié par un câble connu : les VLAN lus à l'AUTRE bout de ce câble, marqués comme déduits
    const vlansDeduits = (n, p) => {
      if (!p || !p.up || natifDe(p) != null || etiqDe(p).length) return null;
      for (const [i, c] of M.cables.entries()) {
        const ici = c.a === n.ip ? c.pa : c.b === n.ip ? c.pb : null; if (!ici || +ici.index !== +p.index) continue;
        const la = c.a === n.ip ? c.pb : c.pa, autre = M.parIp.get(c.a === n.ip ? c.b : c.a);
        if (la && (natifDe(la) != null || etiqDe(la).length)) return { nv: natifDe(la), et: etiqDe(la), num: i + 1, la, autre };
      }
      return null;
    };
    const montrer = (b, n, p) => {
      bulle.textContent = '';
      bulle.append(el('b', '', nomDe(n.m) + ' · port ' + court(p.nom) + (p.up ? ' · ' + vitesse(p.vitesse) : ' · rien de branché')));
      if (pileDe(n) && membrePile(p)) bulle.append(el('div', 'bx-muet', 'Switch n° ' + membrePile(p) + ' de la pile'));   // (ADRIA)
      if (p.alias) bulle.append(el('div', 'bx-muet', '« ' + p.alias + ' »'));
      const nv = natifDe(p), et = etiqDe(p);
      if (nv != null) { const x = el('div'); x.append('Natif : ', chip(nv)); bulle.append(x); }
      if (et.length) { const x = el('div'); x.append('Étiquetés : '); et.forEach(v => x.append(chip(v))); bulle.append(x); }
      const dd = vlansDeduits(n, p);
      if (dd) {
        bulle.append(el('div', 'bx-muet', 'Ce switch ne donne aucun VLAN pour ce port (membre d’un agrégat qu’il ne déclare pas ?). Ceux de l’autre bout du câble ' + dd.num + ' (' + (dd.autre ? nomDe(dd.autre.m) : '?') + prise(dd.la, dd.autre) + ') :'));
        if (dd.nv != null) { const x = el('div'); x.append('Natif (déduit) : ', chip(dd.nv)); bulle.append(x); }
        if (dd.et.length) { const x = el('div'); x.append('Étiquetés (déduits) : '); dd.et.forEach(v => x.append(chip(v))); bulle.append(x); }
      }
      if (p.profil) bulle.append(el('div', '', 'Profil : ' + p.profil));
      if (poeDe(p)) bulle.append(el('div', '', 'Délivre du PoE' + (+p.poeW > 0 ? ' : ' + fr1(+p.poeW) + ' W' : '')));
      if (p.agregat && Array.isArray(p.agregat.ports) && p.agregat.ports.length > 1) {
        const tot = p.agregat.ports.map(i => n.ports.find(x => +x.index === +i)).filter(x => x && x.up && x.vitesse).reduce((t, x) => t + +x.vitesse, 0);
        const maitreP = n.ports.find(x => +x.index === +p.agregat.maitre);
        bulle.append(el('div', '', 'Agrégat ' + nomLag(p) + (p.nomAgregat ? ' (' + p.nomAgregat + ')' : '') + ' : ' + prisesLag(p, n).join(' + ') + (tot ? ', ' + vitesse(tot) + ' en tout' : '') + (+p.agregat.maitre === +p.index ? '' : ' — réglage du port ' + (maitreP ? court(maitreP.nom) : p.agregat.maitre))));
      }
      // (ADRIA) les clients Wi-Fi de la borne de cette prise ne sont pas « branchés » : leur ligne à eux
      const o0 = occ(n, p), wf = o0.filter(m => M.wifi && M.wifi.has(m.ip));
      const o = rangerOccupants(o0.filter(m => !wf.includes(m))), dit = (m) => nomDe(m) + (m.ip ? ' (' + m.ip + ')' : '');
      if (o.length) bulle.append(el('div', '', 'Branché : ' + o.slice(0, 6).map(x => dit(x.m) + (x.vms.length ? ', hyperviseur' : '')).join(', ') + (o.length > 6 ? ' et ' + (o.length - 6) + ' autre(s)' : '')));
      if (wf.length) {
        bulle.append(el('div', '', 'En Wi-Fi par la borne : ' + wf.slice(0, 6).map(dit).join(', ') + (wf.length > 6 ? ' et ' + (wf.length - 6) + ' autre(s)' : '')));
        bulle.append(el('div', 'bx-muet', 'Pas des câbles : la borne fait passer le trafic de ses clients Wi-Fi par sa prise'));
      }
      // (lot 224) ses machines virtuelles passent par le même câble ; des MAC de VM sans hyperviseur connu : il est derrière la prise
      for (const x of o) if (x.vms.length) bulle.append(el('div', '', '↳ ' + (x.vms.length > 1 ? x.vms.length + ' machines virtuelles' : '1 machine virtuelle') + ' sur ce serveur, par le même câble : ' + x.vms.slice(0, 6).map(dit).join(', ') + (x.vms.length > 6 ? ' et ' + (x.vms.length - 6) + ' autre(s)' : '')));
      // (lot 226) ce que le contrôleur UniFi y voit et que Phare ne connaît pas, sous le nom qu'un administrateur lui a donné
      const hs = Array.isArray(p.hors) ? p.hors.filter(Boolean) : [];
      if (hs.length) bulle.append(el('div', '', 'Vu par le contrôleur : ' + hs.map(h => h.nom + (h.ip ? ' (' + h.ip + ')' : '') + (h.fabricant ? ', ' + h.fabricant : '')).join(' ; ')));
      const vmSeules = o.filter(x => estVm(x.m)).length;
      if (vmSeules) bulle.append(el('div', 'bx-muet', (vmSeules > 1 ? vmSeules + ' machines virtuelles' : '1 machine virtuelle') + ' (MAC de VM) : un hyperviseur est derrière cette prise'));
      // (lot 232, « pourquoi tu ne me dis pas qui est branché sur ce port ? » — SW0108 port 1, la montée) le câble du schéma qui
      // part de cette prise (ou de son agrégat, ou d'un groupe de bornes) : son numéro, l'autre bout et son port
      const ix = +p.index, agr = p.agregat && Array.isArray(p.agregat.ports) ? p.agregat.ports.map(Number) : [ix];
      M.cables.forEach((c, i) => {
        const ici = c.a === n.ip ? c.pa : c.b === n.ip ? c.pb : null;
        const touche = (ici && (agr.includes(+ici.index) || +ici.index === ix)) || (Array.isArray(c.groupe) && (c.a === n.ip || c.b === n.ip) && c.groupe.map(Number).includes(ix));
        if (!touche) return;
        const autreIp = c.a === n.ip ? c.b : c.a, pl = c.a === n.ip ? c.pb : c.pa, o2 = M.parIp.get(autreIp);
        if (!o2) return;
        const nom2 = o2.groupe ? o2.groupe.length + ' ' + (o2.groupeNom || 'bornes Wi-Fi') : o2.titre ? (c.secours && o2.secours ? o2.secours : o2.titre) : o2.hors ? o2.m.nom : nomDe(o2.m);
        bulle.append(el('div', '', 'Câble ' + (i + 1) + ' → ' + nom2 + (pl ? prise(pl, o2) : '') + (c.secours ? ' (secours)' : '')));
      });
      // (lot 237) ce que la table d'adresses d'un switch lu en SNMP voit sur la prise (8 adresses au plus, avec leur fabricant)
      const vusP = Array.isArray(p.vus) ? p.vus.filter(v => v && v.mac) : [];
      if (!o.length && !hs.length && vusP.length)
        bulle.append(el('div', 'bx-muet', (vusP.length > 1 ? vusP.length + ' adresses vues par le switch : ' : 'Appareil vu par le switch : ') + vusP.slice(0, 3).map(v => v.mac + (v.fab ? ' (' + v.fab + ')' : '')).join(', ') + (vusP.length > 3 ? '…' : '')));
      else if (!o.length && !hs.length && p.macVue && !M.cables.some(c => (c.a === n.ip && c.pa && +c.pa.index === ix) || (c.b === n.ip && c.pb && +c.pb.index === ix)))
        bulle.append(el('div', 'bx-muet', 'Dernier appareil vu par le contrôleur : ' + p.macVue));
      if (p.voisin) bulle.append(el('div', '', 'Voisin LLDP : ' + p.voisin));
      if (p.uplink) bulle.append(el('div', 'bx-muet', 'Port vers l’amont du switch'));
      if (p.coupe) bulle.append(el('div', 'bx-non', 'Port désactivé sur le switch'));
      const r = b.getBoundingClientRect(); bulle.hidden = false;
      const w = bulle.offsetWidth, hh = bulle.offsetHeight;
      let x = r.left + r.width / 2 - w / 2; x = Math.max(8, Math.min(x, innerWidth - w - 8));
      let y = r.top - hh - 10; if (y < 8) y = r.bottom + 10;
      bulle.style.left = x + 'px'; bulle.style.top = y + 'px';
    };
    // (lot 212) les prises où le routeur est branché (switch|index), cerclées sur les façades
    const versRouteur = new Set();
    for (const c of M.cables) for (const [ici, la, p] of [[c.a, c.b, c.pa], [c.b, c.a, c.pb]]) if (p && M.parIp.get(la) && M.parIp.get(la).m.type === 'Routeur') versRouteur.add(ici + '|' + p.index);
    const facade = (n) => {
      const f = el('div', 'bx-n bx-facade'); f.dataset.ip = n.ip; f.dataset.etat = etatDe(n.m);
      const t = el('div', 'bx-tete');
      const nm = el('button', 'bx-nom', nomDe(n.m)); nm.type = 'button'; nm.title = 'Voir ses ports dans le tableau';
      nm.onclick = (e) => { if (st.edition) return; e.stopPropagation(); choisir(n.ip, null); };
      const plT = n.ports.length > 12 ? pileDe(n) : null, nbM = plT ? plT.filter(([k]) => k !== 'autres').length : 0;   // (ADRIA) une pile
      t.append(el('i', 'bx-pastille'), nm, el('span', 'bx-sous', [n.ip, (n.m.identite && n.m.identite.produit) || (n.m.unifi && n.m.unifi.modele) || '', nbM ? 'pile de ' + nbM + ' switchs' : ''].filter(Boolean).join(' · ')));
      if (typeof opts.ouvrir === 'function') { const o = el('button', 'bx-fiche', '↗'); o.type = 'button'; o.title = 'Ouvrir sa fiche'; o.onclick = (e) => { if (st.edition) return; e.stopPropagation(); opts.ouvrir(n.ip); }; t.append(o); }
      f.append(t);
      if (!n.ports.length) { f.append(el('div', 'bx-nonlu', n.d ? 'aucun port physique lu' : 'ports pas encore lus')); return f; }
      const deux = n.ports.length > 12, g = el('div', 'bx-ports' + (deux ? ' bx-deux' : ''));
      // (ADRIA, modification locale) une pile : un bloc de colonnes par membre, précédé de son numéro (colonne de séparation)
      const plF = deux ? pileDe(n) : null, placeP = new Map(), etiqM = [];
      if (plF) { let c0 = 1; for (const [k, l] of plF) { etiqM.push({ k, c: c0 }); l.forEach((p, j) => placeP.set(p, { r: (j % 2) + 1, c: c0 + 1 + Math.floor(j / 2) })); c0 += 1 + Math.ceil(l.length / 2); } }
      n.ports.forEach((p, i) => {
        const b = el('button', 'bx-port ' + (p.up ? 'bx-actif' : 'bx-eteint') + (p.coupe ? ' bx-coupe' : '') + (poeDe(p) ? ' bx-poe' : '') + (versRouteur.has(n.ip + '|' + p.index) ? ' bx-vers-routeur' : ''), etiquettePort(p)); b.type = 'button';
        const dd = vlansDeduits(n, p); if (dd) b.classList.add('bx-deduit');   // (ADRIA) VLAN lus à l'autre bout du câble
        const nv = dd ? dd.nv : natifDe(p); b.style.setProperty('--c', nv != null && !st.masques.has(nv) ? coul(nv) : 'var(--bord-fort)');
        if (deux) { const q = placeP.get(p) || { r: (i % 2) + 1, c: Math.floor(i / 2) + 1 }; b.style.gridRow = String(q.r); b.style.gridColumn = String(q.c); b.dataset.rang = String(q.r); }
        const et = vis(dd ? dd.et : etiqDe(p)); if (et.length) { const q = el('span', 'bx-etq'); et.forEach(v => { const x = el('i'); x.style.background = coul(v); q.append(x); }); b.append(q); }
        if (p.uplink) b.append(el('span', 'bx-haut', '▲'));
        b.setAttribute('aria-label', nomDe(n.m) + ' port ' + court(p.nom) + ', ' + (p.up ? vitesse(p.vitesse) : 'rien de branché') + (nv != null ? ', natif ' + nv : '') + (et.length ? ', étiquetés ' + et.join(' ') : ''));
        b.addEventListener('mouseenter', () => { if (!st.edition) montrer(b, n, p); });
        b.addEventListener('mouseleave', () => { bulle.hidden = true; });
        b.addEventListener('focus', () => { if (!st.edition) montrer(b, n, p); });
        b.addEventListener('blur', () => { bulle.hidden = true; });
        b.addEventListener('click', (e) => { if (st.edition) return; e.stopPropagation(); bulle.hidden = true; choisir(n.ip, p.index); });
        portsEl.set(n.ip + '|' + p.index, b);
        g.append(b);
      });
      // (ADRIA) le numéro de chaque membre de la pile, APRÈS les prises (les cadres retrouvent les prises par leur rang)
      for (const { k, c } of etiqM) {
        const s = el('span', 'bx-membre', k === 'autres' ? '·' : String(k));
        s.title = k === 'autres' ? 'Autres ports' : 'Switch n° ' + k + ' de la pile';
        s.style.cssText = 'grid-row:1 / span 2;grid-column:' + c + ';display:flex;align-items:center;justify-content:center;font:700 12px/1 system-ui,sans-serif;opacity:.7;padding:0 4px;'
          + (c > 1 ? 'border-left:2px dashed var(--bord-fort);margin-left:8px;padding-left:8px;' : '');
        g.append(s);
      }
      // (lot 210, « une conf de port différente quand c'est un agrégat, comme à la DG : on dirait 2 ports séparés ») les prises
      // d'un même agrégat sous UN cadre commun, marqué « LAG » ; le survol de chacune dit l'agrégat et sa vitesse
      // (lot 211, « pourquoi tu m'entoures un port où il n'y a pas de borne ») les cadres suivent EXACTEMENT leurs prises : un
      // contour en escalier sur les deux rangées (un rectangle prenait le port 22, vide, et le 3 avec les bornes 4 à 21) ;
      // tracé une fois la façade mise en page (tracerCadres, au premier dessin des câbles)
      const nP = n.ports.length;
      f._cadres = [];
      const agr = new Map();
      n.ports.forEach((p, i) => { if (p.agregat && Array.isArray(p.agregat.ports) && p.agregat.ports.length > 1) { const k = +p.agregat.maitre; if (!agr.has(k)) agr.set(k, []); agr.get(k).push(i); } });
      // (ADRIA, modification locale, « j'ai du mal à me retrouver quel port est avec quel LAG ») chaque agrégat porte son NUMÉRO
      // (Bridge-Aggregation8, Eth-Trunk 8, Port-channel8 : « LAG 8 ») sur chacun de ses cadres — dans une pile, ses deux moitiés
      // se reconnaissent —, et le survol d'une de ses prises fait ressortir tous ses cadres
      for (const [k, is] of agr) {
        if (is.length < 2) continue;
        const tot = is.reduce((t, i) => t + (n.ports[i].up && n.ports[i].vitesse ? +n.ports[i].vitesse : 0), 0);
        const num = (String(is.map(i => n.ports[i].nomAgregat).find(Boolean) || '').match(/(\d+)\s*$/) || [])[1] || '';
        const nomL = 'LAG' + (num ? ' ' + num : '');
        f._cadres.push({ is, lag: true, id: String(k), court: nomL, texte: nomL + (tot ? ' · ' + vitesse(tot) : ''), couleur: 'var(--texte)' });
        is.forEach(i => { g.children[i].classList.add('bx-agrege'); g.children[i].dataset.lag = String(k); });
      }
      // (lot 210) les bornes regroupées : leurs prises sous un cadre à la couleur du câble, « N bornes »
      // (ADRIA, modification locale, « 6 câbles de branchés ici mais sur le schéma rien ») un faisceau réparti sur plusieurs
      // switchs d'une pile part d'UNE prise : son cadre dit « câble N », les autres « → câble N » ; le survol les fait ressortir
      for (const [ci, c] of M.cables.entries()) {
        if (!c.groupe || (c.a !== n.ip && c.b !== n.ip)) continue;
        const is = c.groupe.map(ix => n.ports.findIndex(p => +p.index === +ix)).filter(i => i >= 0 && i < nP);
        if (is.length < 2) continue;
        const pc = c.a === n.ip ? c.pa : c.pb, porte = pc ? n.ports.findIndex(p => +p.index === +pc.index) : -1;
        f._cadres.push({ is, lag: false, id: 'f' + (ci + 1), num: ci + 1, porte, texte: c.texteGroupe || (c.nGroupe + ' bornes'), couleur: c.natif != null && !st.masques.has(c.natif) ? coul(c.natif) : 'var(--texte)' });
        is.forEach(i => { if (!g.children[i].dataset.lag) g.children[i].dataset.lag = 'f' + (ci + 1); });
      }
      if (f._cadres.some(cd => cd.id)) {
        const viser = (id) => {
          g.classList.toggle('bx-lag-survol', !!id);
          for (const x of g.querySelectorAll('[data-lag]')) x.classList.toggle('bx-lag-vise', !!id && x.dataset.lag === id);
        };
        g.addEventListener('pointerover', (ev) => { const b = ev.target.closest && ev.target.closest('.bx-port[data-lag]'); viser(b ? b.dataset.lag : ''); });
        g.addEventListener('pointerleave', () => viser(''));
      }
      f.append(g);
      return f;
    };
    // le contour d'un groupe de prises : une rangée = un rectangle ; deux rangées = l'union de deux rectangles empilés (8 sommets
    // au plus), arrondie ; l'étiquette au milieu du bord du haut
    const tracerCadres = () => {
      for (const { e } of nds.values()) {
        if (!e._cadres || !e._cadres.length || e._cadresFaits) continue;
        const g = e.querySelector('.bx-ports'); if (!g || !g.offsetWidth) continue;
        e._cadresFaits = true;
        const svgC = document.createElementNS(SVG, 'svg'); svgC.setAttribute('class', 'bx-cadres');
        svgC.setAttribute('width', g.scrollWidth); svgC.setAttribute('height', g.scrollHeight);
        const P = 4;
        // (ADRIA, modification locale, « j'ai du mal à me retrouver ») les étiquettes posées sur cette façade : une nouvelle ne se
        // pose pas sur une autre. Un cadre de la rangée du BAS a la sienne sous la façade (au-dessus, elle couvrait les prises de
        // la rangée du haut) ; à défaut de place, l'autre bord, puis de côté
        const hautG = Math.min(...[...g.children].filter(b => b.classList.contains('bx-port')).map(b => b.offsetTop));
        const etiq = [];
        const poserEtiq = (tx, x, yH, yB, enBas) => {
          g.append(tx);
          const w = tx.offsetWidth, h = tx.offsetHeight;
          const boite = (cx, cy) => ({ g: cx - w / 2 - 2, d: cx + w / 2 + 2, h: cy - h / 2 - 1, b: cy + h / 2 + 1 });
          const libre = (r) => !etiq.some(q => r.g < q.d && r.d > q.g && r.h < q.b && r.b > q.h);
          const ys = enBas ? [yB, yH] : [yH, yB], essais = [];
          for (const y of ys) for (const dx of [0, -(w / 2 + 6), w / 2 + 6, -(w + 10), w + 10]) essais.push([x + dx, y]);
          let ok = essais.find(([cx, cy]) => libre(boite(cx, cy))) || essais[0];
          tx.style.left = Math.round(ok[0]) + 'px'; tx.style.top = Math.round(ok[1]) + 'px'; tx.style.transform = 'translate(-50%, -50%)';
          etiq.push(boite(ok[0], ok[1]));
        };
        for (const cd of e._cadres) {
          const bs = cd.is.map(i => g.children[i]).filter(Boolean).map(b => ({ l: b.offsetLeft, t: b.offsetTop, r: b.offsetLeft + b.offsetWidth, b: b.offsetTop + b.offsetHeight }));
          if (!bs.length) continue;
          const rangs = [...new Set(bs.map(x => x.t))].sort((a, b) => a - b).map(t => { const l = bs.filter(x => x.t === t); return { l: Math.min(...l.map(x => x.l)) - P, r: Math.max(...l.map(x => x.r)) + P, t: t - P, b: Math.max(...l.map(x => x.b)) + P }; });
          let d;
          const A = rangs[0], B = rangs[rangs.length - 1];
          // (ADRIA, modification locale) des prises éloignées sur une même rangée (un agrégat entre deux switchs d'une pile) : un
          // cadre par suite de prises voisines, pas un grand rectangle qui engloberait tout ce qui est entre elles
          const suitesC = [];
          for (const t of [...new Set(bs.map(x => x.t))]) {
            const l = bs.filter(x => x.t === t).sort((a, b) => a.l - b.l), pas = 2 * Math.max(...l.map(x => x.r - x.l));
            let s = null;
            for (const x of l) { if (s && x.l - s.r <= pas) { s.r = x.r; s.b = Math.max(s.b, x.b); } else { s = { l: x.l, r: x.r, t: x.t, b: x.b }; suitesC.push(s); } }
          }
          if (suitesC.length > rangs.length) d = suitesC.map(R => 'M' + (R.l - P) + ',' + (R.t - P) + ' H' + (R.r + P) + ' V' + (R.b + P) + ' H' + (R.l - P) + ' Z').join(' ');
          else if (rangs.length === 1 || A.r < B.l || B.r < A.l) d = rangs.map(R => 'M' + R.l + ',' + R.t + ' H' + R.r + ' V' + R.b + ' H' + R.l + ' Z').join(' ');
          else { const m = (A.b - P + B.t + P) / 2; d = 'M' + A.l + ',' + A.t + ' H' + A.r + ' V' + m + ' H' + B.r + ' V' + B.b + ' H' + B.l + ' V' + m + ' H' + A.l + ' Z'; }
          const p = document.createElementNS(SVG, 'path'); p.setAttribute('d', d); p.setAttribute('class', cd.lag ? 'bx-cadre-lag' : 'bx-cadre-grp'); p.style.setProperty('--gc', cd.couleur);
          if (cd.id) p.setAttribute('data-lag', cd.id);
          svgC.append(p);
          // (ADRIA) des cadres séparés (un agrégat entre deux switchs d'une pile) : l'étiquette sur CHACUN, au milieu de son cadre
          // — sinon le 2e cadre, sans câble (il part du port maître), semblait ne rien porter ; le 1er dit aussi la vitesse
          const parts = suitesC.length > rangs.length
            ? suitesC.map(R => ({ x: (R.l + R.r) / 2, yH: R.t - P, yB: R.b + P, bas: R.t > hautG + 1, g: R.l - P, d: R.r + P }))
            : [{ x: (A.l + A.r) / 2, yH: A.t, yB: B.b, bas: A.t + P > hautG + 1 }];
          // le cadre d'où part le câble d'un faisceau éclaté
          let kC = 0;
          if (!cd.lag && cd.num && parts.length > 1 && cd.porte >= 0 && g.children[cd.porte]) {
            const bp = g.children[cd.porte], bx = bp.offsetLeft + bp.offsetWidth / 2, by = bp.offsetTop + bp.offsetHeight / 2;
            const k = parts.findIndex(q => bx >= q.g && bx <= q.d && by >= q.yH && by <= q.yB); if (k >= 0) kC = k;
          }
          parts.forEach((q, k) => {
            const txt = cd.lag ? (k ? (cd.court || 'LAG') : cd.texte) : (parts.length > 1 && cd.num ? (k === kC ? cd.texte + ' · câble ' + cd.num : '→ câble ' + cd.num) : cd.texte);
            const tx = el('span', 'bx-cadre-tx', txt); tx.style.setProperty('--gc', cd.couleur);
            if (cd.id) tx.dataset.lag = cd.id;
            poserEtiq(tx, q.x, q.yH, q.yB, q.bas);
          });
        }
        g.append(svgC);
      }
    };
    const carte = (n) => {
      const c = el('div', 'bx-n bx-carte'); c.dataset.ip = n.ip; c.dataset.etat = etatDe(n.m); c.dataset.t = n.m.type;
      c.append(el('span', 'bx-ic', ICO[n.m.type] || '•'));
      // (lot 226, « tu veux pas me mettre un logo de serveur plutôt ? ») un hyperviseur : un serveur en baie, dessiné
      if (n.m.type === 'Hyperviseur') { c.firstChild.textContent = ''; c.firstChild.append(icoServeur()); }
      if (n.hors) {
        // (lot 226) un appareil nommé dans le contrôleur UniFi, que Phare ne joint pas (l'autocom de la DG)
        c.classList.add('bx-tiers');
        const tx = el('div', 'bx-tx');
        // (lot 235) l'état de l'autocom que Phare suit à cette adresse (sa page d'administration) ; reconnu à sa prise, sans nom
        const sv = n.suivi, ditSv = !sv ? '' : (sv.etat === 'ok' ? 'répond' : (sv.etat === 'alerte' ? 'ne répond plus' : 'pas encore joint'));
        tx.append(el('b', '', n.m.nom), el('span', 'bx-sous', [n.m.ip, n.m.fabricant ? n.m.fabricant.replace(/\s+(Corporation|Corp\.?|Inc\.?|International|SAS|S\.A\.)$/i, '') : '', n.vlan ? 'VLAN ' + n.vlan : ''].filter(Boolean).join(' · ')),
          el('span', 'bx-sous', 'autocom · ' + (n.deduit ? 'reconnu à sa prise' : 'vu par UniFi') + (sv ? ' · ' + ditSv : (n.deduit ? '' : ', sans ping'))));
        c.append(tx, el('i', 'bx-pastille'));
        c.title = n.m.nom + ' — standard téléphonique (autocom)\n' + [n.m.ip && 'adresse ' + n.m.ip, n.m.mac && 'MAC ' + n.m.mac, n.m.fabricant].filter(Boolean).join(', ')
          + (n.deduit
            ? '\nReconnu à sa prise : un appareil Mitel seul dans le VLAN de la téléphonie (' + n.vlan + '), que le switch n’alimente pas (un téléphone Mitel, lui, est alimenté par le switch). Le nommer dans le contrôleur UniFi lui donne ce nom ici.'
            : '\nNommé « ' + n.m.nom + ' » dans le contrôleur UniFi, qui le voit sur cette prise.')
          + (sv ? '\nPhare le suit par sa page d’administration : ' + (sv.etat === 'ok' ? 'il répond.' : (sv.etat === 'alerte' ? 'il ne répond plus depuis le datacenter.' : 'pas encore joint.'))
            : (n.deduit ? '\nAucun autocom suivi par Phare pour ce site : son adresse n’est pas connue.' : '\nPhare ne le joint pas (pas de ping, réseau de la téléphonie) : pas de fiche, pas d’état.'))
          + (n.aussi && n.aussi.length ? '\nAussi sur la même prise : ' + n.aussi.join(', ') : '');
        // (lot 268, « je ne peux pas cliquer sur les autocoms ») Phare relève désormais la téléphonie (lot 264) : l'autocom a sa
        // fiche, même rangé ailleurs que sous ce bâtiment (celui de la DG est dans « Téléphonie (VLAN 100) »)
        if (n.m.ip && typeof opts.ouvrir === 'function' && (opts.tous || []).some(m => m.ip === n.m.ip)) {
          c.classList.add('bx-clic'); c.title += '\nClic : ouvrir sa fiche';
          c.addEventListener('click', () => { if (!st.edition) opts.ouvrir(n.m.ip); });
        }
        return c;
      }
      if (n.box) {
        c.classList.add('bx-tiers', 'bx-box'); c.firstChild.textContent = '🌐';
        // (lot 226, « les box usagers en surbrillance avec la couleur du VLAN ») comme le routeur, à la couleur de son VLAN
        if (n.natif != null && !st.masques.has(n.natif)) c.style.setProperty('--vc', coul(n.natif));
        const tx = el('div', 'bx-tx');
        tx.append(el('b', '', 'Box usagers'), el('span', 'bx-sous', 'sortie Internet des usagers · VLAN ' + n.natif), el('span', 'bx-sous', n.par ? 'déduite : derrière ce switch, adresse inconnue' : 'déduite : prise seule dans ce VLAN' + (n.derriere > 1 ? ' · ' + n.derriere + ' adresses vues' : '')));
        c.append(tx, el('i', 'bx-pastille'));
        c.title = (n.par ? 'Box usagers (déduite) : le port ' + n.par.port + ' de ' + n.par.nom + ', seul dans le VLAN ' + n.natif + ' des usagers, mène à un switch qui n’est pas à Phare ; la box est derrière lui. Son adresse ne passe pas par ce port : Phare ne la connaît pas.'
          : 'Box usagers (déduite) : la prise est seule dans le VLAN ' + n.natif + ' des usagers, sans autre VLAN, et Phare n’y connaît personne.')
          + (n.autres && n.autres.length ? '\nAutre(s) prise(s) seule(s) dans ce VLAN, écartée(s) : ' + n.autres.join(', ') + ' (la box est prise sur le switch du routeur, là où un appareil est vu).' : '');
        return c;
      }
      if (n.reperees) {
        // (lot 237) des bornes repérées à leur prise par la table d'adresses du switch (leur fabricant), sans savoir laquelle est où
        const sw = M.parIp.get(n.switchIp), une = n.reperees === 1;
        const marques = [...new Set(n.fabs.map(f => f.split(/[\s,]+/)[0]))].join(', ');
        const tx = el('div', 'bx-tx');
        tx.append(el('b', '', n.reperees + (une ? ' borne Wi-Fi' : ' bornes Wi-Fi')), el('span', 'bx-sous', (une ? 'port ' : 'ports ') + n.plages + (marques ? ' · ' + marques : '')),
          el('span', 'bx-sous', une ? 'repérée à sa prise, sans son nom' : 'repérées à leur prise, sans leur nom'));
        c.classList.add('bx-groupe'); c.dataset.etat = n.m.etat === 'ok' ? 'ok' : 'inconnu';
        c.append(tx, el('i', 'bx-pastille'));
        const noms = n.candidates.map(m => nomDe(m)).filter(Boolean).sort((a, b) => a.localeCompare(b, 'fr', { numeric: true }));
        c.title = (une ? 'La prise ' : 'Les ' + n.reperees + ' prises ') + n.plages + ' de ' + (sw ? nomDe(sw.m) : n.switchIp) + (une ? ' porte' : ' portent') + ' un appareil ' + (marques || 'du même fabricant')
          + ' (table d’adresses du switch) : ' + (une ? 'une des bornes' : 'des bornes') + ' du site dont Phare ne connaît pas l’adresse MAC. Laquelle est sur quelle prise : inconnu — avec leurs adresses MAC (bail DHCP d’AD1, par exemple), chacune prendra sa prise, sous son nom.'
          + (n.libelles.length ? '\nLibellé' + (n.libelles.length > 1 ? 's de ces prises' : ' de cette prise') + ' sur le switch : ' + n.libelles.join(', ') + ' (aucune borne de ce nom n’est connue de Phare).' : '')
          + (noms.length ? '\nBornes du site sans prise connue (' + n.candidates.length + ') : ' + noms.join(', ') : '');
        return c;
      }
      if (n.groupe) {
        // (lot 210) des bornes sur des prises qui se suivent : leur nombre, leurs prises, leurs modèles ; le détail au survol
        const mod = new Map(); for (const m of n.groupe) { const x = (m.unifi && m.unifi.modele) || (m.identite && m.identite.produit) || ''; if (x) mod.set(x, (mod.get(x) || 0) + 1); }
        const ko = n.groupe.filter(m => etatDe(m) !== 'ok');
        const tx = el('div', 'bx-tx');
        const modTx = mod.size ? [...mod].map(([x, k]) => x + (k > 1 ? ' ×' + k : '')).join(', ') : '';
        // (lot 227) un groupe d'une autre famille (copieurs…) dit son nom ; ses modèles restent dans la bulle (la carte resterait étroite)
        tx.append(el('b', '', n.groupe.length + ' ' + (n.groupeNom || 'bornes Wi-Fi')), el('span', 'bx-sous', n.sansPrise ? 'prise inconnue' + (modTx && !n.groupeNom ? ' · ' + modTx : '') : (n.plages ? 'ports ' + n.plages : 'prises pas connues') + (modTx ? ' · ' + modTx : '')));
        if (n.sansPrise) tx.append(el('span', 'bx-sous', n.groupeNom ? 'vus sur aucune prise des switchs' : n.sansMac === n.groupe.length ? 'Phare ne connaît pas leur adresse MAC' : n.sansMac + ' sans adresse MAC connue'));
        if (n.sansPrise && n.repereesAilleurs) tx.append(el('span', 'bx-sous', n.repereesAilleurs + ' repérée' + (n.repereesAilleurs > 1 ? 's' : '') + ' sur des prises, sans savoir lesquelles'));
        if (ko.length) tx.append(el('span', 'bx-sous bx-non', ko.length + ' à voir : ' + ko.slice(0, 3).map(nomDe).join(', ') + (ko.length > 3 ? '…' : '')));
        c.classList.add('bx-groupe'); c.dataset.etat = ko.length ? (ko.some(m => etatDe(m) === 'critique') ? 'critique' : etatDe(ko[0])) : 'ok';
        c.append(tx, el('i', 'bx-pastille'));
        const liste = n.groupe.map(m => '· ' + nomDe(m) + ' — ' + m.ip + ((m.identite && m.identite.produit) && n.groupeNom ? ' · ' + m.identite.produit : '') + (etatDe(m) !== 'ok' ? ' (' + etatDe(m) + ')' : '')).join('\n');
        c.title = n.groupeNom
          ? n.groupe.length + ' ' + n.groupeNom + ' dont la prise n’est pas connue : aucun switch lu par Phare (contrôleur UniFi, tables des switchs) ne les voit — branchés derrière un petit switch, un autre réseau, ou éteints.\n' + liste
          : n.sansPrise
          ? n.groupe.length + ' bornes dont la prise n’est pas connue : sans leur adresse MAC (ni contrôleur UniFi, ni LLDP, ni bail DHCP), Phare ne peut pas les retrouver dans les tables des switchs.\n' + liste
          : !n.plages ? n.groupe.length + ' bornes branchées sur ' + nomDe(M.parIp.get(n.switchIp).m) + ', d’après le contrôleur UniFi — sur quelles prises, Phare ne le sait pas :\n' + liste
          : n.groupe.length + ' bornes sur les ports ' + n.plages + ' de ' + nomDe(M.parIp.get(n.switchIp).m) + ' :\n' + liste;
        return c;
      }
      if (n.nonGere) {
        // (lot 239) un petit switch que personne ne voit, déduit de plusieurs équipements sur une même prise
        c.classList.add('bx-tiers', 'bx-non-gere'); c.firstChild.textContent = '🔀';
        const tx = el('div', 'bx-tx');
        tx.append(el('b', '', n.m.nom), el('span', 'bx-sous', 'derrière le port ' + n.prise + ' de ' + n.switchDe + (n.natif != null ? ' · VLAN ' + n.natif : '')),
          el('span', 'bx-sous', 'déduit · ' + n.derriere + ' appareils sur une seule prise' + (n.autres && n.autres.length ? ' (dont ' + n.autres.length + ' hors schéma)' : '')));
        c.append(tx, el('i', 'bx-pastille'));
        c.title = 'Petit switch non géré (déduit)\n' + n.derriere + ' appareils arrivent par le port ' + n.prise + ' de ' + n.switchDe
          + ' : un port ne porte qu’un câble, ils passent donc par un switch que Phare ne voit pas (pas d’adresse, pas d’annonce LLDP — il laisse passer celles des appareils branchés derrière lui).'
          + (n.autres && n.autres.length ? '\nAussi derrière lui, hors du schéma : ' + n.autres.join(', ') : '');
        return c;
      }
      if (n.tiers) {
        // (lot 209) un switch hors Phare, vu en LLDP : sa MAC, son port, le VLAN de la prise qui le porte
        c.classList.add('bx-tiers'); c.firstChild.textContent = '🔀';
        const tx = el('div', 'bx-tx');
        tx.append(el('b', '', n.m.nom || 'Switch tiers'), el('span', 'bx-sous', [/^\d/.test(n.ip) ? n.ip : n.m.mac, n.portDistant ? 'son port ' + n.portDistant : '', n.natif != null ? 'VLAN ' + n.natif : ''].filter(Boolean).join(' · ')));
        tx.append(el('span', 'bx-sous', 'switch hors Phare (vu en LLDP)' + (n.derriere > 1 ? ' · ' + n.derriere + ' adresses derrière' : '')));
        c.append(tx, el('i', 'bx-pastille'));
        c.title = (n.m.nom || 'Switch tiers') + '\nMAC ' + n.m.mac + (n.portDistant ? ', son port ' + n.portDistant : '') + '\nVu en LLDP par le switch où il est branché ; ni Phare ni le contrôleur ne le lisent.';
        return c;
      }
      const adr = n.adresses || [n.ip];
      const tx = el('div', 'bx-tx'); tx.append(el('b', '', n.titre || nomDe(n.m)), el('span', 'bx-sous', [adr.length > 2 ? adr[0] + ' + ' + (adr.length - 1) + ' adresses' : adr.join(' · '), n.m.type].filter(Boolean).join(' · ')));
      // (lot 212, « mettre le routeur Orange en surbrillance, qu'on voie où il est branché très vite ») la carte du routeur ressort :
      // cadre épais et halo à la couleur des rocades, mention de la sortie Internet ; ses prises sont cerclées sur les façades
      if (n.m.type === 'Routeur') { c.classList.add('bx-routeur'); tx.append(el('span', 'bx-sous bx-routeur-tx', 'sortie Internet du bâtiment')); }
      // (lot 226) le nominal et son secours : les câbles du secours sont en transparence
      if (n.secours && M.cables.some(x => x.secours)) tx.append(el('span', 'bx-sous', 'secours : ' + n.secours + (secoursCache ? ' (masqué)' : ' (estompé)')));
      // (lot 225) un hyperviseur compte ses machines virtuelles, chacune sur sa carte au bout d'un lien en pointillés ; une VM dit
      // de qui elle dépend
      if (n.vms && n.vms.length) tx.append(el('span', 'bx-sous', n.vms.length > 1 ? n.vms.length + ' machines virtuelles' : '1 machine virtuelle'));
      if (n.vmDe && M.parIp.get(n.vmDe)) tx.append(el('span', 'bx-sous', 'machine virtuelle · sur ' + nomDe(M.parIp.get(n.vmDe).m)));
      if (n.wifiLien && M.parIp.get(n.wifiDe)) tx.append(el('span', 'bx-sous', 'en Wi-Fi · par ' + nomDe(M.parIp.get(n.wifiDe).m)));   // (ADRIA)
      const clientsWifi = (M.wifiClients && M.wifiClients.get(n.ip)) || [];   // (ADRIA) une borne : ses clients vus sur sa prise
      // (lot 212, « pourquoi la borne a des pointillés ? ») un équipement muet le dit, avec depuis quand : sa place est la dernière
      // connue (AP1502 de Tigwen, muette depuis le 25/11)
      if (n.m.etat === 'injoignable') {
        const d = n.m.dernierVu ? new Date(n.m.dernierVu) : null;
        const muette = el('span', 'bx-sous bx-non', 'ne répond plus' + (d && !isNaN(d) ? ' depuis le ' + d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) : ''));
        muette.title = 'Sa place sur le schéma est la dernière connue'; tx.append(muette);
      }
      c.append(tx, el('i', 'bx-pastille'));
      c.title = nomDe(n.m) + ' — ' + n.m.type + '\n' + adr.join('\n') + (adr.length > 1 ? (n.m.type === 'Routeur' ? '\n(le routeur du bâtiment : une adresse par réseau, Wi-Fi et passerelle VRRP comprises)' : '\n(le même serveur sous plusieurs adresses)') : '')
        + (n.cartesVm && n.cartesVm.length ? '\nAutre(s) câble(s), déduit(s) d’une 2e carte de machine virtuelle : ' + n.cartesVm.map(x => nomDe(M.parIp.get(x.switchIp).m) + ' port ' + x.port + ' (' + nomDe(x.vm) + ')').join(', ') : '')
        + (n.vms && n.vms.length ? '\nSes machines virtuelles, sur le même câble :\n' + n.vms.map(m => '· ' + nomDe(m) + ' — ' + m.ip + (etatDe(m) !== 'ok' ? ' (' + etatDe(m) + ')' : '')).join('\n') : '')
        + (n.wifiLien && M.parIp.get(n.wifiDe) ? '\nEn Wi-Fi par ' + nomDe(M.parIp.get(n.wifiDe).m) + ' : pas de câble, le switch voit son adresse sur la prise de la borne' : '')
        + (clientsWifi.length ? '\nClients Wi-Fi vus sur sa prise :\n' + clientsWifi.slice(0, 12).map(m => '· ' + nomDe(m) + ' — ' + m.ip + (m.type ? ' · ' + m.type : '')).join('\n') + (clientsWifi.length > 12 ? '\n· et ' + (clientsWifi.length - 12) + ' autre(s)' : '') : '')
        + (typeof opts.ouvrir ==='function' ? '\nClic : ouvrir sa fiche' : '');
      c.addEventListener('click', () => { if (!st.edition && typeof opts.ouvrir === 'function' && /^\d/.test(n.ip)) opts.ouvrir(n.ip); });
      return c;
    };
    for (const n of M.noeuds) { const e = n.facade ? facade(n) : carte(n); plan.append(e); nds.set(n.ip, { n, e, x: 0, y: 0 }); }

    // --- (lot 257) les pannes : l'équipement tombé et ce qu'il coupe, en rouge clignotant ; leurs câbles en rouge ; un bandeau
    // au-dessus du plan dit lequel, depuis quand, ce qui est coupé (la liste au survol), et y mène d'un clic
    const bandeauKo = el('div', 'bx-bandeau-ko'); bandeauKo.setAttribute('role', 'alert'); bandeauKo.hidden = true;
    // (lot 259, « je veux bien aussi les liaisons qui clignotent ») ses câbles, et les liens vers ses machines virtuelles, clignotent
    // avec lui ; tout bat ensemble : chaque battement est calé sur la même horloge, celle de la page
    let rouges = new Map(), sigKo = '', sigBoucles = '[]';   // rouges : ip -> pris en charge (fixe) ou non
    const accorder = () => requestAnimationFrame(() => { try { for (const a of racine.getAnimations({ subtree: true })) if (a.animationName === 'bx-clignote') a.startTime = 0; } catch (e) { /* vieux navigateur : chacun son rythme */ } });
    let boucles = [], boucleEls = [];   // (lot 269) les boucles en cours (calculerBoucles), et ce qui les montre
    const colorerCables = () => {
      for (const g of svg.querySelectorAll('g.bx-cable, g.bx-vm-g')) {
        const cb = g.dataset.a ? null : M.cables[+g.getAttribute('data-i')], bouts = g.dataset.a ? [g.dataset.a, g.dataset.b] : cb ? [cb.a, cb.b] : [];
        const ko = bouts.filter(ip => rouges.has(ip)), bcl = g.classList.contains('bx-lien-boucle') || (!!cb && boucles.some(b => b.cables.includes(cb)));
        g.classList.toggle('bx-cable-boucle', bcl);
        g.classList.toggle('bx-cable-ko', bcl || ko.length > 0);
        g.classList.toggle('bx-ko-pris', !bcl && ko.length > 0 && ko.every(ip => rouges.get(ip)));
      }
      if (rouges.size || boucles.length) accorder();
    };
    /* (lot 269) le câble d'une boucle : celui du plan clignote déjà (colorerCables) ; entre deux prises du même switch, un grand
       trait rouge posé par-dessus tout — par le haut ou le bas du switch, ou autour de lui quand l'une est en haut, l'autre en
       bas —, ses prises cerclées ; et une étiquette « BOUCLE » dessus. Refait à chaque dessin des câbles (et, sur la télé, à chaque
       cadrage : tout y a une taille lisible de loin). */
    const dessinerBoucles = () => {
      boucleEls.forEach(x => x.remove()); boucleEls = [];
      racine.querySelectorAll('.bx-port-boucle').forEach(x => x.classList.remove('bx-port-boucle'));
      if (!boucles.length) return;
      const H = opts.mur ? Math.min(130, Math.max(34, 46 / Math.max(0.2, st.zoom))) : 40, o = plan.getBoundingClientRect(), bord = contenu();
      const dessus = document.createElementNS(SVG, 'svg'); dessus.setAttribute('class', 'bx-cables bx-dessus'); dessus.setAttribute('width', lPlan); dessus.setAttribute('height', hPlan);
      plan.append(dessus); boucleEls.push(dessus);
      for (const b of boucles) {
        const x = nds.get(b.ip); if (!x) continue;
        const t = tailles.get(b.ip) || { w: x.e.offsetWidth, h: x.e.offsetHeight }, r = { g: x.x + MARGE, h: x.y + MARGE, d: x.x + MARGE + t.w, b: x.y + MARGE + t.h };
        const prise = (ip, p) => { const e = p && portsEl.get(ip + '|' + p.index); if (!e) return null; e.classList.add('bx-port-boucle'); const q = enLocal(e.getBoundingClientRect(), o); return { x: Math.round(q.x), h: Math.round(q.h), b: Math.round(q.b), bas: e.dataset.rang === '2' }; };
        for (const [ip, p] of b.prises) prise(ip, p);
        const P = prise(b.ip, b.p), Q = prise(b.ip, b.q);
        let px = (r.g + r.d) / 2, py = r.h - 6, ou = 'haut';
        if (P && Q) {
          const yH = Math.round(r.h - H), yB = Math.round(r.b + H), sortie = (k) => [k.x, k.bas ? k.b : k.h];
          let pts;
          if (P.bas === Q.bas) { const y = P.bas ? yB : yH; pts = [sortie(P), [P.x, y], [Q.x, y], sortie(Q)]; px = (P.x + Q.x) / 2; py = y; ou = P.bas ? 'bas' : 'haut'; }
          else {
            const A = P.bas ? Q : P, B = P.bas ? P : Q, D = Math.min(H, 60), xc = Math.round(2 * r.d - A.x - B.x <= A.x + B.x - 2 * r.g ? r.d + D : r.g - D);
            pts = [sortie(A), [A.x, yH], [xc, yH], [xc, yB], [B.x, yB], sortie(B)]; px = (A.x + xc) / 2; py = yH;
          }
          const g = document.createElementNS(SVG, 'g'); g.setAttribute('class', 'bx-cable bx-cable-ko bx-cable-boucle');
          for (const c of ['var(--fond-doux)', 'var(--bx-ko)']) { const l = document.createElementNS(SVG, 'path'); l.setAttribute('d', chemin(pts)); l.setAttribute('fill', 'none'); l.setAttribute('stroke', c); l.setAttribute('stroke-linejoin', 'round'); l.setAttribute('stroke-linecap', 'round'); g.append(l); }
          dessus.append(g);
        } else {
          const ic = b.cables.map(c => M.cables.indexOf(c) + 1), tr = (racine._traces || []).find(k => (k.lien && b.liens.includes(k.lien)) || ic.includes(k.i));
          if (tr) {   // le milieu de son plus long tronçon
            let l = -1; for (let k = 0; k + 1 < tr.route.length; k++) { const [x1, y1] = tr.route[k], [x2, y2] = tr.route[k + 1], lg = Math.abs(x2 - x1) + Math.abs(y2 - y1); if (lg > l) { l = lg; px = (x1 + x2) / 2; py = (y1 + y2) / 2; } }
            ou = 'sur';
          } else if (P) { px = P.x; if (P.bas) { py = r.b + 6; ou = 'bas'; } }
        }

        const e = el('span', 'bx-ko-tx bx-boucle-tx bx-bt-' + ou, 'BOUCLE · ' + (b.type === 'anneau' ? 'anneau de ' + b.ips.length + ' switchs' : b.type === 'double' ? (b.nb > 1 ? b.nb + ' câbles' : 'câble en double') + (b.vers ? ' vers ' + (b.vers.titre || nomDe(b.vers.m)) : '') : P && Q ? 'ports ' + etiquettePort(b.p) + ' et ' + etiquettePort(b.q) : 'port ' + (b.p ? etiquettePort(b.p) : b.num) + (b.vers ? ' vers ' + (b.vers.titre || nomDe(b.vers.m)) : '')));
        plan.append(e); boucleEls.push(e);
        if (bord) { const w = e.offsetWidth / 2, g = bord.x0 + MARGE + w, d = bord.x1 + MARGE - w; px = g > d ? (g + d) / 2 : Math.min(Math.max(px, g), d); }
        e.style.left = Math.round(px) + 'px'; e.style.top = Math.round(py) + 'px';
      }
    };
    const depuisTx = (t) => { if (!t) return ''; const d = new Date(t), h = d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }); return ' depuis ' + (d.toDateString() === new Date().toDateString() ? h : 'le ' + d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' à ' + h); };
    const majPannes = (liste) => {
      let tout = []; try { tout = machinesCache; } catch (e) { /* vue ouverte hors de l'appli */ }   // eslint-disable-line no-undef
      const P = calculerPannes(M, new Map(tout.concat(liste || []).map(m => [m.ip, m])));
      const B = calculerBoucles(M), sgB = JSON.stringify(B.map(b => [b.ip, b.type, b.num, b.q && b.q.index, b.vers && b.vers.ip, b.cables.length, b.liens.length, b.ips]));
      const sg = JSON.stringify([P.sources.map(s => [s.ip, s.t, s.coupes.map(x => x.ip), s.partiels]), [...P.derriere], sgB]);
      if (sg === sigKo) return; sigKo = sg;
      if (sgB !== sigBoucles) { sigBoucles = sgB; boucles = B; if (racine._traces) redessiner(); }   // (lot 269)
      const src = new Map(P.sources.map(s => [s.ip, s]));
      rouges = new Map([...P.sources.map(s => [s.ip, s.t.pris]), ...[...P.derriere].map(([ip, d]) => [ip, !!(src.get(d) && src.get(d).t.pris)])]);
      const nomN = (n) => n ? (n.titre || nomDe(n.m)) : '';
      const ditVlan = (vl, long) => vl.length ? 'VLAN ' + vl.map(v => v + (long && M.vlans.get(v) ? ' ' + String(M.vlans.get(v)).replace(/^VLAN\s+/i, '') : '')).join(', ') + ' coupé' : 'une liaison perdue';   // (lot 260)
      // les touchés en partie, regroupés par ce qu'ils perdent : « VLAN 4 DEPLOIEMENT coupé pour esxifmt-infra, SRV-FOG »
      const partiels = (s) => { const g = new Map(); for (const p of s.partiels) { const q = ditVlan(p.vlans, true); if (!g.has(q)) g.set(q, []); g.get(q).push(p.nom); } return [...g]; };
      for (const [ip, x] of nds) {
        const s = src.get(ip), d = P.derriere.get(ip), pt = !s && d == null ? P.partiel.get(ip) : null, de = src.get(d != null ? d : (pt ? pt.source : '')), pris = s ? s.t.pris : !!(de && de.t.pris);
        x.e.classList.toggle('bx-partiel', !!pt); x.e.classList.toggle('bx-boucle', boucles.some(b => b.ips.includes(ip)));
        x.e.classList.toggle('bx-panne', !!s); x.e.classList.toggle('bx-impacte', !s && d != null); x.e.classList.toggle('bx-ko-pris', pris);
        const vieux = x.e.querySelector(':scope > .bx-ko-tx'); if (vieux) vieux.remove();
        // (lot 273 : rien sur le plan de la télé ; lot 276, « c'est bien sur la version non télé, mets-le sur la télé, légèrement plus
        // gros ») les mêmes petites étiquettes que sur la page — « EN PANNE · 7 équipements coupés », « coupé par SW0110 », « VLAN 4
        // coupé » —, à la taille de la télé (branchements.css, .bx-mur .bx-ko-tx) ; le bandeau du haut ne dit que l'essentiel
        if (s) { const t = el('span', 'bx-ko-tx', 'EN PANNE' + (s.coupes.length ? ' · ' + pl(s.coupes.length, 'équipement coupé', 'équipements coupés') : '')); x.e.append(t); }
        else if (d != null) x.e.append(el('span', 'bx-ko-tx', 'coupé par ' + nomN(M.parIp.get(d))));
        else if (pt) x.e.append(el('span', 'bx-ko-tx bx-ko-partiel', ditVlan([...pt.vlans])));
      }
      bandeauKo.textContent = ''; bandeauKo.hidden = !P.sources.length && !boucles.length;
      for (const s of P.sources) {
        const b = el('button', 'bx-ko-ligne'); b.type = 'button';
        // (lot 276, « en haut de la télé, juste l'info principale en assez gros, pour gagner de la place sur le plan ») une ligne : qui,
        // depuis quand ; ce qu'il coupe, ses étiquettes le disent sur le plan
        if (opts.mur) b.append(el('b', '', nomN(s.n) + ' ne répond plus'), ' ', el('span', '', depuisTx(s.t.depuis).trim() + (s.coupes.length ? ' · ' + pl(s.coupes.length, 'équipement coupé', 'équipements coupés') : '') + (s.t.pris ? ' · pris en charge' : '')));
        else
        b.append(el('b', '', nomN(s.n) + ' ne répond plus'), ' ', el('span', '', depuisTx(s.t.depuis).trim() + (s.coupes.length ? (s.t.depuis ? ' · ' : '') + pl(s.coupes.length, 'équipement coupé derrière', 'équipements coupés derrière') : '') + partiels(s).map(([q, l]) => ' · ' + q + ' pour ' + l.slice(0, 3).join(', ') + (l.length > 3 ? ' et ' + (l.length - 3) + ' autres' : '')).join('') + (s.t.pris ? ' · pris en charge' : '')), ' ', el('i', '', 'Voir'));
        const aussi = s.partiels.length ? '\nTouchés en partie (ils répondent encore par ailleurs) :\n' + s.partiels.map(p => '· ' + p.nom + ' — ' + ditVlan(p.vlans, true)).join('\n') : '';
        b.title = s.coupes.length ? 'Coupés derrière :\n' + s.coupes.slice(0, 30).map(x => '· ' + x.nom + (x.nom !== x.ip && /^\d+(\.\d+){3}$/.test(x.ip) ? ' — ' + x.ip : '')).join('\n') + (s.coupes.length > 30 ? '\n… et ' + (s.coupes.length - 30) + ' autres' : '') : (aussi ? '' : 'Rien de connu derrière lui');
        b.title = (b.title + aussi).trim();
        b.onclick = () => { const x = nds.get(s.ip); if (x) centrerSur(x.e); };
        bandeauKo.append(b);
      }
      for (const k of boucles) {   // (lot 269)
        const b = el('button', 'bx-ko-ligne'), np = k.p ? etiquettePort(k.p) : k.num; b.type = 'button';
        const quoi = k.q ? 'ports ' + np + ' et ' + etiquettePort(k.q) + ' câblés l’un sur l’autre, câble à retirer'
          : k.type === 'anneau' ? 'anneau de ' + k.ips.length + ' switchs (' + k.ips.map(ip => nomN(M.parIp.get(ip))).join(', ') + '), un câble en trop à retirer'
          : k.type === 'double' ? (k.nb > 1 ? k.nb + ' câbles' : 'un câble en double') + (k.vers ? ' vers ' + nomN(k.vers) : '') + ', câble en trop à retirer'
          : k.type === 'boucle' ? 'port ' + np + ' : un câble revient sur ce même switch, à retirer'
          : 'port ' + np + (k.vers ? ' vers ' + (k.vers.titre || nomDe(k.vers.m)) : '') + ' bloqué (spanning-tree), câble en trop à retirer ou lien de secours voulu';
        b.append(el('b', '', 'Boucle sur ' + nomN(k.n)), ' ', el('span', '', quoi + depuisTx(k.depuis).replace(/^ depuis/, ' · depuis')), ' ', el('i', '', 'Voir'));
        if (k.type === 'stp') b.title = 'Un lien de secours voulu : prendre l’alerte en charge, il ne clignotera plus';
        b.onclick = () => { const x = nds.get(k.ip); if (x) centrerSur(x.e); };
        bandeauKo.append(b);
      }
      // (lot 273) sur la télé, trois lignes au plus (lot 275 : trois, plus quatre) : le plan garde sa place
      if (opts.mur) bandeauKo.dataset.n = String(Math.min(3, bandeauKo.children.length));
      if (opts.mur && bandeauKo.children.length > 3) {
        const reste = [...bandeauKo.children].slice(2); reste.forEach(x => x.remove());
        bandeauKo.append(el('div', 'bx-ko-ligne bx-ko-plus', 'et ' + reste.length + ' autre' + (reste.length > 1 ? 's' : '') + ' (pannes ou boucles), dans Phare'));
      }
      colorerCables();
    };

    // --- (lot 227) la recherche : cartes et ports dont un nom, une adresse, une MAC (ou ce qui y est branché) contient le texte
    const norm = (t) => String(t == null ? '' : t).toLowerCase().normalize('NFD').replace(/\p{M}/gu, '');
    const dit = (m) => m ? [m.nom, m.ip, m.mac, m.type, m.fabricant].map(norm).join(' ') : '';
    let trouves = [], iTrouve = -1, attenteCherche = 0;
    const centrerSur = (x) => {
      const r = x.getBoundingClientRect(), t = toile.getBoundingClientRect();
      toile.scrollLeft += (r.left + r.width / 2) - (t.left + t.width / 2); toile.scrollTop += (r.top + r.height / 2) - (t.top + t.height / 2);
    };
    const rechercher = (centrer) => {
      const q = norm(cherche.value.trim()); st.cherche = cherche.value;
      racine.querySelectorAll('.bx-trouve, .bx-contient').forEach(x => x.classList.remove('bx-trouve', 'bx-contient'));
      racine.classList.toggle('bx-cherche-actif', !!q);
      trouves = []; iTrouve = -1;
      if (!q) { chercheTx.textContent = ''; return; }
      for (const [, x] of nds) {
        const n = x.n;
        const texte = [dit(n.m), norm(n.titre), norm((n.adresses || []).join(' ')), ...(n.groupe || []).map(dit), ...(n.vms || []).map(dit), ...(n.candidates || []).map(dit)].join(' ');
        if (texte.includes(q)) { x.e.classList.add('bx-trouve'); trouves.push(x.e); }
        for (const p of n.ports) {
          const occ = M.occupants.get(n.ip + '|' + p.index) || [];
          const t2 = [norm(p.alias), norm(p.voisin), norm(p.macVue), ...occ.map(dit), ...(Array.isArray(p.hors) ? p.hors : []).map(h => norm([h.nom, h.ip, h.mac].join(' '))), ...(Array.isArray(p.vus) ? p.vus : []).map(v => norm(v && v.mac))].join(' ');
          if (t2.includes(q)) { const b = portsEl.get(n.ip + '|' + p.index); if (b) { b.classList.add('bx-trouve'); x.e.classList.add('bx-contient'); trouves.push(b); } }
        }
      }
      const caches = eqs.filter(m => auSchema(m) && familleDe(m) !== 'reseau' && famCachees.has(familleDe(m)) && dit(m).includes(q)).length
        // (lot 234) et l'autocom vu par le contrôleur, quand la téléphonie est cachée
        + (famCachees.has('telephonie') ? eqs.filter(m => m.type === 'Equipement reseau').flatMap(m => { const dd = details.get(m.ip); return ((dd && Array.isArray(dd.ports)) ? dd.ports : []).flatMap(p => autocomsDuPort(p, (dd && dd.vlans) || [])); })
          .filter(h => h && AUTOCOM_RE.test(String(h.nom || '')) && norm([h.nom, h.ip, h.mac].join(' ')).includes(q)).length : 0);
      const horsPlan = (M.sansPrise || []).flatMap(g => g.membres).filter(m => dit(m).includes(q));   // (lot 228)
      chercheTx.textContent = (trouves.length ? trouves.length + (trouves.length > 1 ? ' trouvés' : ' trouvé') : 'rien sur le schéma')
        + (caches ? ' · ' + caches + ' caché' + (caches > 1 ? 's' : '') + ' par le filtre' : '')
        + (horsPlan.length ? ' · ' + horsPlan.map(m => nomDe(m)).slice(0, 3).join(', ') + (horsPlan.length > 3 ? '…' : '') + ' : sans prise connue, hors du schéma' : '')
        + (trouves.length > 1 ? ' · Entrée : suivant' : '');
      if (centrer && trouves.length) { iTrouve = 0; centrerSur(trouves[0]); }
    };
    cherche.addEventListener('input', () => { clearTimeout(attenteCherche); attenteCherche = setTimeout(() => rechercher(true), 220); });
    cherche.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') { e.preventDefault(); if (!trouves.length) rechercher(true); else { iTrouve = (iTrouve + 1) % trouves.length; centrerSur(trouves[iTrouve]); } }
      else if (e.key === 'Escape') { cherche.value = ''; rechercher(false); }
    });
    if (st.cherche) setTimeout(() => rechercher(false), 0);

    // les baies
    const baiesEl = new Map();   // id -> { b, e }
    const dessinerBaie = (b) => {
      const e = el('div', 'bx-baie'); e.dataset.id = b.id;
      const t = el('div', 'bx-baie-tete'); const nm = el('span', 'bx-baie-nom', b.nom); t.append(nm);
      // (lot 222, « pouvoir modifier le nom des baies sur le plan ») le crayon, ou un double-clic sur le nom : le nom devient
      // modifiable (Entrée garde, Échap renonce). Le double-clic seul ne marchait pas : le clic sur l'en-tête lançait le
      // déplacement de la baie, qui captait la souris — le nom, lui, ne lance plus de déplacement
      const ren = el('button', 'bx-baie-renommer', '✎'); ren.type = 'button'; ren.title = 'Renommer cette baie';
      const renommer = () => {
        if (!st.edition || !nm.isConnected) return;
        const i = el('input', 'bx-baie-saisie'); i.value = b.nom; i.maxLength = 60; nm.replaceWith(i); i.focus(); i.select();
        let fait = false;
        const fin = (garder) => {
          if (fait) return; fait = true;
          const nv = i.value.trim();
          if (garder && nv && nv !== b.nom) { memoriser(); b.nom = nv; }
          nm.textContent = b.nom; i.replaceWith(nm);
        };
        i.addEventListener('keydown', (k) => { if (k.key === 'Enter') fin(true); else if (k.key === 'Escape') fin(false); k.stopPropagation(); });
        i.addEventListener('blur', () => fin(true));
      };
      ren.onclick = (ev) => { ev.stopPropagation(); renommer(); };
      nm.addEventListener('dblclick', (ev) => { ev.stopPropagation(); renommer(); });
      t.append(ren);
      // (lot 230, « pouvoir modifier la taille des noms des baies ») A− / A+ : la taille du nom, de 10 à 40 px, propre à chaque baie
      // et enregistrée avec elle
      // (lot 233, « déplacer horizontalement le nom de la baie, un lien passe sur le nom ») son décalage dans l'en-tête (nx)
      // (lot 240, « pouvoir mettre le nom de la baie sur le côté aussi : au lycée, le nom passe sur les câbles ») sa PLACE (c) :
      // en haut (dans l'en-tête), sur le côté gauche ou droit (à la verticale), ou en bas ; nx est son décalage le long de ce bord
      const appliquerTaille = () => {
        nm.style.fontSize = (b.t || 12) + 'px';
        const c = b.c || '';
        nm.classList.toggle('bx-cote', !!c); for (const k of ['g', 'd', 'b']) nm.classList.toggle('bx-cote-' + k, c === k);
        if (!c) { if (nm.parentElement !== t) t.prepend(nm); nm.style.marginLeft = (b.nx || 0) + 'px'; nm.style.top = ''; nm.style.left = ''; }
        else {
          if (nm.parentElement !== e) e.append(nm);
          nm.style.marginLeft = '';
          if (c === 'b') { nm.style.left = (10 + (b.nx || 0)) + 'px'; nm.style.top = ''; } else { nm.style.top = (34 + (b.nx || 0)) + 'px'; nm.style.left = ''; }
        }
      };
      nm.title = 'En modification : glisser pour déplacer le nom · double-clic pour le changer';
      appliquerTaille();
      const cote = el('button', 'bx-baie-police bx-baie-cote', '⤾'); cote.type = 'button';
      cote.title = 'Placer le nom : en haut, sur le côté gauche, sur le côté droit, en bas';
      cote.onclick = (ev) => {
        ev.stopPropagation(); if (!st.edition) return;
        const ordre = ['', 'g', 'd', 'b']; memoriser();
        b.c = ordre[(ordre.indexOf(b.c || '') + 1) % ordre.length]; if (!b.c) delete b.c;
        b.nx = 0; appliquerTaille();
      };
      t.append(cote);
      for (const [txt, pas, titre] of [['A−', -2, 'Nom plus petit'], ['A+', 2, 'Nom plus grand']]) {
        const x = el('button', 'bx-baie-police', txt); x.type = 'button'; x.title = titre;
        x.onclick = (ev) => {
          ev.stopPropagation(); if (!st.edition) return;
          const nv = Math.max(10, Math.min(40, (b.t || 12) + pas)); if (nv === (b.t || 12)) return;
          memoriser(); b.t = nv; appliquerTaille();
        };
        t.append(x);
      }
      const sup = el('button', 'bx-baie-sup', '×'); sup.type = 'button'; sup.title = 'Retirer cette baie (les équipements restent)';
      sup.onclick = (ev) => { ev.stopPropagation(); memoriser(); st.brouillon.baies = st.brouillon.baies.filter(x => x.id !== b.id); e.remove(); baiesEl.delete(b.id); };
      t.append(sup);
      const poignee = el('span', 'bx-baie-taille'); poignee.title = 'Agrandir ou réduire';
      e.append(t, poignee);
      placerBaie(e, b);
      plan.insertBefore(e, plan.children[1] || null);   // sous les équipements, au-dessus des câbles
      baiesEl.set(b.id, { b, e, nom: appliquerTaille });
      return e;
    };
    const placerBaie = (e, b) => { e.style.left = (b.x + MARGE) + 'px'; e.style.top = (b.y + MARGE) + 'px'; e.style.width = b.l + 'px'; e.style.height = b.h + 'px'; };

    // --- les positions : enregistrées, sinon automatiques
    const tailles = new Map();
    const appliquerPositions = (source) => {
      // les tailles réelles d'abord (la façade d'un switch de 48 ports n'est pas celle d'un 8 ports)
      for (const [ip, x] of nds) tailles.set(ip, { w: x.e.offsetWidth, h: x.e.offsetHeight });
      const fixes = new Map();
      for (const [ip, p] of Object.entries(source.equipements || {})) if (nds.has(ip)) fixes.set(ip, { x: +p.x, y: +p.y, h: (tailles.get(ip) || {}).h });
      const auto = disposerAuto(M, tailles, fixes);
      for (const [ip, x] of nds) { const p = fixes.get(ip) || auto.get(ip) || { x: 0, y: 0 }; x.x = p.x; x.y = p.y; poser(x); }
      for (const v of baiesEl.values()) v.e.remove(); baiesEl.clear();
      for (const b of (source.baies || [])) dessinerBaie(b);
      dimensionner();
    };
    const poser = (x) => { x.e.style.left = (x.x + MARGE) + 'px'; x.e.style.top = (x.y + MARGE) + 'px'; };
    let lPlan = 0, hPlan = 0;
    let imp = null;   // (lot 209) la géométrie de la feuille, le temps d'une impression : { k, dx, dy, w, h }
    // (lot 206, « je ne peux pas me déplacer avec un clic gauche dans le plan ») une marge autour du plan : même quand le
    // bâtiment tient dans la fenêtre, on peut le faire glisser
    const marge = { x: 200, y: 160 };
    const dimensionner = () => {
      let w = 400, h = 300;
      for (const x of nds.values()) { const t = tailles.get(x.n.ip) || { w: 200, h: 80 }; w = Math.max(w, x.x + t.w); h = Math.max(h, x.y + t.h); }
      for (const v of baiesEl.values()) { w = Math.max(w, v.b.x + v.b.l); h = Math.max(h, v.b.y + v.b.h); }
      lPlan = w + 2 * MARGE + 60; hPlan = h + 2 * MARGE + 80;
      plan.style.width = lPlan + 'px'; plan.style.height = hPlan + 'px';
      svg.setAttribute('width', lPlan); svg.setAttribute('height', hPlan);
      // (lot 209, « quand on dézoome, il réduit le cadre du schéma en entier ») la toile garde sa hauteur, quel que soit le zoom
      // (lot 211, « tu peux m'agrandir le cadre de la fenêtre ») le cadre prend la hauteur de la fenêtre (moins l'en-tête du
      // bâtiment), quel que soit le bâtiment ; on l'étire à la souris par son coin, et cette hauteur est retenue (ce poste)
      if (opts.mur) { cadrerMur(); return; }
      if (!toile.dataset.h) toile.dataset.h = String(Math.round(lsLire('phare-bx-hauteur', 0) || Math.max(560, innerHeight - 190)));
      toile.style.height = toile.dataset.h + 'px';
      // (lot 209, « toujours pas centré, l'impression ») pendant l'impression, la géométrie de la feuille — quoi qu'il appelle
      // dimensionner() entre-temps (redimensionnement de la toile au passage en page, état rafraîchi) : le plan reste à
      // l'échelle de la feuille, centré par le CSS (50 % de la largeur réelle de la page, quelle qu'elle soit)
      if (imp) {
        plan.style.transform = 'scale(' + imp.k + ')';
        plan.style.left = 'calc(50% - ' + Math.round(imp.w / 2 - imp.dx) + 'px)'; plan.style.top = Math.round(imp.dy) + 'px';
        dim.style.width = '100%'; dim.style.height = Math.ceil(imp.h) + 'px';
        return;
      }
      marge.x = Math.round(Math.max(200, toile.clientWidth * 0.5)); marge.y = Math.round(Math.max(160, toile.clientHeight * 0.5));
      dim.style.width = (lPlan * st.zoom + 2 * marge.x) + 'px'; dim.style.height = (hPlan * st.zoom + 2 * marge.y) + 'px';
      plan.style.left = marge.x + 'px'; plan.style.top = marge.y + 'px';
      plan.style.transform = 'scale(' + st.zoom + ')';
    };

    // --- les câbles, recalculés à chaque mouvement. (lot 206, « des traits qui passent dans les switchs ») Chaque câble
    // cherche, parmi des tracés à angles droits, celui qui ne passe derrière AUCUN équipement, le plus court, et qui ne
    // longe pas un câble déjà posé ; il sort d'une façade par le haut ou le bas de son port, d'une carte par un de ses côtés.
    const pastilles = [];
    const enLocal = (r, o) => ({ g: (r.left - o.left) / st.zoom, d: (r.right - o.left) / st.zoom, h: (r.top - o.top) / st.zoom, b: (r.bottom - o.top) / st.zoom, x: (r.left + r.width / 2 - o.left) / st.zoom, y: (r.top + r.height / 2 - o.top) / st.zoom });
    const dessinerCables = () => {
      if (enImpression) return;   // (lot 218) le plan est dans l'image d'impression : ses câbles, déjà tirés, ne bougent pas
      tracerCadres();
      requestAnimationFrame(() => { if (opts.mur) cadrerMur(); else dessinerBoucles(); colorerCables(); });   // (lot 257) une fois ce dessin fini
      svg.textContent = ''; pastilles.forEach(p => p.remove()); pastilles.length = 0;
      let o = plan.getBoundingClientRect();   // (ADRIA, 09/12) let : relue par tracerFantomes, qui peut venir bien plus tard
      const rects = new Map();
      for (const [ip, x] of nds) { const t = tailles.get(ip) || { w: x.e.offsetWidth, h: x.e.offsetHeight }; rects.set(ip, { g: x.x + MARGE, h: x.y + MARGE, d: x.x + MARGE + t.w, b: x.y + MARGE + t.h }); }
      const obstacles = [...rects.values()];
      let proches = obstacles;   // (lot 208) les équipements voisins du câble cherché : les seuls à éprouver
      const traverse = (x1, y1, x2, y2) => {
        let n = 0;
        for (const r of proches) {
          if (x1 === x2) { if (x1 > r.g - 2 && x1 < r.d + 2 && Math.max(y1, y2) > r.h && Math.min(y1, y2) < r.b) n++; }
          else if (y1 > r.h - 2 && y1 < r.b + 2 && Math.max(x1, x2) > r.g && Math.min(x1, x2) < r.d) n++;
        }
        return n;
      };
      const poses = [];   // les segments déjà posés [x1, y1, x2, y2, épaisseur] : un câble évite d'en longer un autre
      // (lot 224, « trop de câbles qui se marchent dessus, on ne distingue pas la liaison 10 de la 7 et de la 21 ») deux câbles
      // parallèles se « longent » tant que leurs traits (et leur liseré) ne laissent pas un vrai jour entre eux — un trunk fait
      // 7 px : à 8 px l'un de l'autre, deux trunks se touchaient
      // (lot 226) s[5] : le câble à qui appartient le segment (ses propres départs réservés ne le gênent pas)
      let epCourant = 4, idxCourant = -1, mulLonge = 1000;   // (lot 229) mulLonge : le prix d'un collage (bien plus cher quand on retrace un câble resté collé)
      const longe = (x1, y1, x2, y2) => {
        let n = 0;
        for (const s of poses) {
          if (s[5] === idxCourant) continue;
          const ecart = Math.max(7, (epCourant + s[4]) / 2 + 7);
          if (y1 === y2 && s[1] === s[3] && Math.abs(s[1] - y1) < ecart && Math.min(Math.max(x1, x2), Math.max(s[0], s[2])) - Math.max(Math.min(x1, x2), Math.min(s[0], s[2])) > 4) n++;
          else if (x1 === x2 && s[0] === s[2] && Math.abs(s[0] - x1) < ecart && Math.min(Math.max(y1, y2), Math.max(s[1], s[3])) - Math.max(Math.min(y1, y2), Math.min(s[1], s[3])) > 4) n++;
        }
        return n;
      };
      // (lot 224) un croisement à angle droit se lit, mais moins il y en a, mieux c'est
      const croise = (x1, y1, x2, y2) => {
        let n = 0;
        for (const s of poses) {
          if (s[5] === idxCourant) continue;
          if (y1 === y2 && s[0] === s[2]) { if (s[0] > Math.min(x1, x2) + 1 && s[0] < Math.max(x1, x2) - 1 && y1 > Math.min(s[1], s[3]) + 1 && y1 < Math.max(s[1], s[3]) - 1) n++; }
          else if (x1 === x2 && s[1] === s[3]) { if (x1 > Math.min(s[0], s[2]) + 1 && x1 < Math.max(s[0], s[2]) - 1 && s[1] > Math.min(y1, y2) + 1 && s[1] < Math.max(y1, y2) - 1) n++; }
        }
        return n;
      };
      let penalite = 0;   // (lot 224) du dernier tracé évalué : ce qu'il traverse ou longe (sans les croisements)
      const cout = (pts) => {
        let c = 25 * (pts.length - 2); penalite = 0;
        for (let i = 0; i + 1 < pts.length; i++) {
          const [x1, y1] = pts[i], [x2, y2] = pts[i + 1];
          const p = 4000 * traverse(x1, y1, x2, y2) + mulLonge * longe(x1, y1, x2, y2);
          penalite += p; c += Math.abs(x2 - x1) + Math.abs(y2 - y1) + p + 40 * croise(x1, y1, x2, y2);
        }
        return c;
      };
      // les sorties d'un bout : le haut et le bas de son port (façade), sinon les quatre côtés
      const sorties = (ip, p) => {
        const r = rects.get(ip), b = p ? portsEl.get(ip + '|' + p.index) : null;
        // (lot 209) un port de la rangée du haut sort par le haut, un de la rangée du bas par le bas : le câble arrive EN FACE de
        // son port (le port 20, en bas, sortait par le haut, au-dessus du port 19)
        // (lot 225) au pixel près : à un autre zoom, la même prise se mesurait à quelques centièmes près, assez pour changer un tracé
        if (b) { const q0 = enLocal(b.getBoundingClientRect(), o), q = { x: Math.round(q0.x), y: Math.round(q0.y) }; const rg = b.dataset.rang; return { port: true, c: [q.x, q.y], s: rg === '1' ? [[q.x, r.h - 14]] : rg === '2' ? [[q.x, r.b + 14]] : [[q.x, r.h - 14], [q.x, r.b + 14]] }; }
        const cx = (r.g + r.d) / 2, cy = (r.h + r.b) / 2;
        return { c: [cx, cy], s: [[cx, r.h - 14], [cx, r.b + 14], [r.g - 14, cy], [r.d + 14, cy]] };
      };
      // (lot 224) une carte d'où partent plusieurs câbles (le routeur de la DG : 4 câbles vers SW0108) : chacun sa sortie, côte à
      // côte le long du bord, dans l'ordre de leur autre bout (le plus à gauche sort le plus à gauche) — tous partaient du milieu
      // du bord et descendaient l'un sur l'autre
      const etaler = (ip, S, t) => {
        if (S.port || !t || t.n < 2) return S;
        const r = rects.get(ip), cx = (r.g + r.d) / 2, cy = (r.h + r.b) / 2, w = r.d - r.g, h = r.b - r.h;
        const sx = Math.min(18, (w - 24) / (t.n - 1)), sy = Math.min(18, Math.max(0, h - 12) / (t.n - 1));
        const ox = (t.kx - (t.n - 1) / 2) * sx, oy = (t.ky - (t.n - 1) / 2) * sy;
        return { c: [cx, cy], s: [[cx + ox, r.h - 14], [cx + ox, r.b + 14], [r.g - 14, cy + oy], [r.d + 14, cy + oy]],
          ancre: (e) => (e[1] < r.h || e[1] > r.b) ? [e[0], cy] : [cx, e[1]] };
      };
      const ancre = (S, e) => (S.ancre && e ? S.ancre(e) : S.c);
      // (lot 208, « les plans font planter la page ») une recherche BORNÉE : seuls les équipements voisins du câble, les voies
      // les plus proches de son milieu, et un budget — au-delà, les câbles restants prennent un tracé simple
      // (lot 225, « quand je zoome dans le plan de la DG, le lien 8 change de place ») le budget se compte en TRACÉS ESSAYÉS, plus
      // en millisecondes : selon la charge du moment, les derniers câbles avaient ou non droit à la recherche complète, et le
      // même plan sortait autrement d'un dessin à l'autre. Mêmes places = mêmes tracés ; le temps ne sert plus que de garde-fou.
      let t0 = performance.now(), essais = 0;   // (ADRIA) let : les câbles de plus ont leur propre budget (tracerFantomes)
      const plusProches = (l, ref, n) => l.sort((u, v) => Math.abs(u - ref) - Math.abs(v - ref)).slice(0, n);
      const chercher = (A, B) => {
        // (ADRIA, modification locale, « j'arrive pas à déplacer les machines, ça bug énormément ») pendant qu'on déplace un
        // équipement, des tracés SIMPLES (la recherche complète, jusqu'à 2,5 s par dessin sur un grand plan, refaite à chaque
        // mouvement de souris, figeait la page) ; le tracé soigné revient au lâcher
        const presse = !!racine._rapide || essais > BUDGET_TRACES || performance.now() - t0 > 2500;
        let best = null, bestC = Infinity, bestP = 0;
        const essai = (pts) => { essais++; const k = cout(pts); if (k < bestC) { bestC = k; best = pts; bestP = penalite; } };
        const xs = [...A.s, ...B.s].map(p => p[0]), ys = [...A.s, ...B.s].map(p => p[1]);
        const bx0 = Math.min(...xs) - 280, bx1 = Math.max(...xs) + 280, by0 = Math.min(...ys) - 240, by1 = Math.max(...ys) + 240;
        proches = obstacles.filter(r => r.d > bx0 && r.g < bx1 && r.b > by0 && r.h < by1);
        const Y = [], X = [];
        if (!presse) for (const r of proches) { for (let d = 16; d <= 104; d += 8) Y.push(r.h - d, r.b + d); for (let d = 16; d <= 64; d += 8) X.push(r.g - d, r.d + d); }
        for (const ea of A.s) for (const eb of B.s) {
          const [ax, ay] = ea, [bx, by] = eb, ym = (ay + by) / 2, xm = (ax + bx) / 2;
          essai([ea, [ax, by], eb]); essai([ea, [bx, ay], eb]);
          // (lot 224) des couloirs écartés de 18 px près de chaque bout : plusieurs câbles qui arrivent sous une même rangée de
          // ports (le routeur de la DG vers le bas de SW0108) ne prennent plus tous la ligne juste sous le switch
          const yb = [], xb = []; for (const d of [18, 36, 54, 72]) { yb.push(ay - d, ay + d, by - d, by + d); xb.push(ax - d, ax + d, bx - d, bx + d); }
          for (const y of [ym - 12, ym, ym + 12, ...yb, ...plusProches(Y.slice(), ym, 40)]) essai([ea, [ax, y], [bx, y], eb]);
          for (const x of [xm - 12, xm, xm + 12, ...xb, ...plusProches(X.slice(), xm, 24)]) essai([ea, [x, ay], [x, by], eb]);
        }
        if (bestP >= 400 && !presse) {
          // aucun tracé simple ne passe sans traverser un équipement — (lot 224) ni sans longer un autre câble : deux ports l'un
          // au-dessus de l'autre vers un même switch (DITEP-MLM) — : par un couloir vertical, avec deux paliers
          for (const ea of A.s) for (const eb of B.s) {
            const [ax, ay] = ea, [bx, by] = eb;
            const pas = [18, 36, 54, 72];
            const ya = plusProches(Y.slice(), ay, 6).concat(pas.flatMap(d => [ay - d, ay + d])), yb = plusProches(Y.slice(), by, 6).concat(pas.flatMap(d => [by - d, by + d]));
            const xc = plusProches(X.slice(), (ax + bx) / 2, 12).concat([ax - 18, ax + 18, bx - 18, bx + 18]);
            for (const x of xc) for (const u of ya) for (const v of yb) essai([ea, [ax, u], [x, u], [x, v], [bx, v], eb]);
          }
        }
        racine._essais = essais;   // (pour le banc de revue)
        return best;
      };
      pastillesPosees = []; obstaclesPastilles = obstacles;   // les pastilles déjà posées : une nouvelle ne se pose pas dessus
      racine._traces = [];  // (lot 208) les tracés posés, pour le banc de revue des bâtiments (lecture seule)
      // (lot 208) le « groupe VRRP » : un trait fin en pointillés entre les passerelles et les boîtiers de leurs réseaux
      for (const r of (M.relations || [])) {
        if (!rects.has(r.a) || !rects.has(r.b)) continue;
        const A = sorties(r.a, null), B = sorties(r.b, null), best = chercher(A, B);
        const route = [A.c, ...best, B.c].filter((p, k, l) => !k || p[0] !== l[k - 1][0] || p[1] !== l[k - 1][1]);
        const p = document.createElementNS(SVG, 'path'); p.setAttribute('d', chemin(route)); p.setAttribute('fill', 'none'); p.setAttribute('stroke', 'var(--texte-faible)');
        p.setAttribute('stroke-width', 1.5); p.setAttribute('stroke-dasharray', '3 4'); p.setAttribute('class', 'bx-relation'); svg.append(p);
      }
      // (lot 224) les bouts de chaque câble ; sur une carte, le rang de chaque câble selon la place de son autre bout
      // (lot 225) les liens virtuels hyperviseur → VM se tracent avec eux (sorties étalées, écarts), après les câbles numérotés
      // (ADRIA, modification locale, « faire un seul lien logique à la base des hyperV pour réduire le nombre de liens ») les VM
      // d'un hyperviseur (deux ou plus) se tracent en ARBRE : voir tracerArbresVm, après les câbles. Elles sortent ici de la
      // liste des liens tracés un par un (plus le peigne d'avant, qui ne valait que pour des VM toutes du même côté).
      const enArbre = new Set(), arbresVm = [];
      for (const H of M.noeuds) {
        if (!H.vms || !rects.has(H.ip)) continue;
        const vmsP = H.vms.filter(m => rects.has(m.ip)); if (vmsP.length < 2) continue;
        arbresVm.push({ H, vmsP }); for (const m of vmsP) enArbre.add(H.ip + '|' + m.ip);
      }
      // (ADRIA) les VM en arbre restent hors des liens tracés un par un ; (lot 269) et le câble d'une boucle que le plan ne montrait pas
      const lc = M.cables.concat((M.virtuels || []).filter(v => rects.has(v.a) && rects.has(v.b) && !enArbre.has(v.a + '|' + v.b)), boucles.flatMap(b => b.liens).filter(l => rects.has(l.a) && rects.has(l.b)));
      const bouts = lc.map(c => ({ A: sorties(c.a, c.pa), B: sorties(c.b, c.pb) }));
      // L'ordre des sorties le long d'un bord évite que les câbles se croisent en partant : vers la droite, le câble qui tourne
      // le plus loin du bord sort le plus à gauche (son coude passe sous les autres), et à égalité celui qui va le plus loin ;
      // vers la gauche, l'inverse. « Tourner » : là où l'autre bout se prend — la sortie de son port, sinon le centre de sa carte.
      // (lot 255) les câbles de secours cachés ne se tracent pas : ni départ réservé, ni couloir pris aux autres
      const trace = (c) => !(secoursCache && c.secours);
      const parCarte = new Map();
      const noter = (ip, i, autre) => {
        const r = rects.get(ip), cx = (r.g + r.d) / 2, cy = (r.h + r.b) / 2;
        const prise = (S, axe) => S.s.slice().sort((p, q) => Math.abs(p[axe] - (axe ? cy : cx)) - Math.abs(q[axe] - (axe ? cy : cx)))[0];
        const ly = autre.port ? prise(autre, 1)[1] : autre.c[1], lx = autre.c[0];
        if (!parCarte.has(ip)) parCarte.set(ip, []);
        parCarte.get(ip).push({ i, tx: autre.c[0] - cx, ty: autre.c[1] - cy, py: Math.abs(ly - cy), px: Math.abs(lx - cx) });
      };
      lc.forEach((c, i) => { if (!trace(c)) return; const { A, B } = bouts[i]; if (!A.port) noter(c.a, i, B); if (!B.port) noter(c.b, i, A); });
      const ordre = (l, t, p, ecart) => l.slice().sort((u, v) => {
        const gu = u[t] < 0 ? 0 : 1, gv = v[t] < 0 ? 0 : 1; if (gu !== gv) return gu - gv;
        const s = gu ? -1 : 1;   // vers la droite (le bas) : le plus profond d'abord ; vers la gauche (le haut) : en dernier
        return s * (u[p] - v[p]) || s * (Math.abs(u[t]) - Math.abs(v[t])) || u.i - v.i;
      }).map((u, k) => [u.i, k]);
      const rangs = new Map();   // ip|n° du câble -> { n, kx, ky }
      for (const [ip, l] of parCarte) {
        const kx = new Map(ordre(l, 'tx', 'py')), ky = new Map(ordre(l, 'ty', 'px'));
        for (const u of l) rangs.set(ip + '|' + u.i, { n: l.length, kx: kx.get(u.i), ky: ky.get(u.i) });
      }
      // (lot 224) les câbles les plus courts d'abord : ils prennent les couloirs les plus proches, les longs passent autour
      const longueur = (i) => Math.abs(bouts[i].A.c[0] - bouts[i].B.c[0]) + Math.abs(bouts[i].A.c[1] - bouts[i].B.c[1]);
      const aPoser = lc.map((c, i) => i).filter(i => trace(lc[i])).sort((u, v) => longueur(u) - longueur(v) || u - v);
      // (lot 226, l'autocom de la DG : son câble, posé avant, prenait le couloir juste au-dessus du port 1, d'où le câble 5 part
      // forcément) le départ de CHAQUE port câblé est réservé d'avance, 24 px au-delà de sa sortie : les autres câbles ne le
      // longent pas, et le traverser compte un croisement — plus de câble qui file le long d'une rangée de ports
      lc.forEach((c, i) => {
        if (!trace(c)) return;
        for (const S of [bouts[i].A, bouts[i].B]) {
          if (!S.port || S.s.length !== 1) continue;
          const [ex, ey] = S.s[0], dy = Math.sign(ey - S.c[1]);
          poses.push([S.c[0], S.c[1], ex, ey + dy * 24, 4, i]);
        }
      });
      // (lot 229, « il y a toujours des liens qui se superposent, il faudrait interdire cela sur tous les plans ») deux passes :
      // tous les tracés d'abord, puis un tronçon INTÉRIEUR (ni le départ ni l'arrivée d'une prise) encore collé à un autre est
      // décalé de côté jusqu'à laisser un vrai jour, sans traverser d'équipement ni en coller un troisième ; ensuite on dessine
      const R = new Map(), rangPose = new Map(aPoser.map((i, k) => [i, k]));
      const ecartDe = (a, b) => Math.max(7, (a + b) / 2 + 7);
      const ecarter = () => {
        proches = obstacles;
        const troncons = () => {
          const l = [];
          for (const [i, r] of R) {
            const p = r.route, n = p.length;
            for (let k = 1; k + 2 < n; k++) {
              const [x1, y1] = p[k], [x2, y2] = p[k + 1]; if (x1 !== x2 && y1 !== y2) continue;
              const h = y1 === y2, a = Math.min(h ? x1 : y1, h ? x2 : y2), b = Math.max(h ? x1 : y1, h ? x2 : y2);
              if (b - a > 4) l.push({ i, k, h, c: h ? y1 : x1, a, b, ep: r.ep });
            }
          }
          return l;
        };
        const colle = (s, t) => s.i !== t.i && s.h === t.h && Math.abs(s.c - t.c) < ecartDe(s.ep, t.ep) && Math.min(s.b, t.b) - Math.max(s.a, t.a) > 4;
        // un tronçon intérieur se déplace librement ; un tronçon soudé à une sortie (le bas d'un L) seulement s'il est perpendiculaire
        // au départ et s'écarte VERS L'EXTÉRIEUR : la sortie est gardée, un petit coude prolonge le départ (Avelgenwerzh)
        const permis = (t, c) => {
          const p = R.get(t.i).route, n = p.length;
          const bout = (s0, s1) => { const vert = p[s0][0] === p[s1][0], ax = vert ? 1 : 0; return t.h === vert && (c - p[s1][ax]) * Math.sign(p[s1][ax] - p[s0][ax]) > 0; };
          if (t.k === 1 && !bout(0, 1)) return false;
          if (t.k + 1 === n - 2 && !bout(n - 1, n - 2)) return false;
          return true;
        };
        const deplacer = (t, c) => {
          const p = R.get(t.i).route, n = p.length, q = p.map(x => x.slice()), ax = t.h ? 1 : 0;
          q[t.k][ax] = c; q[t.k + 1][ax] = c;
          if (t.k + 1 === n - 2) q.splice(n - 1, 0, p[n - 2].slice());   // la sortie B gardée, le coude avant elle
          if (t.k === 1) q.splice(1, 0, p[1].slice());                     // la sortie A gardée, le coude après elle
          return q;
        };
        // pas plus d'équipements traversés qu'avant (un tracé qui en traversait déjà un, faute de mieux, peut encore s'écarter)
        const nbTraverse = (q) => { let s = 0; for (let j = 1; j + 2 < q.length; j++) { const [x1, y1] = q[j], [x2, y2] = q[j + 1]; s += traverse(x1, y1, x2, y2); } return s; };
        const valide = (q, avant) => nbTraverse(q) <= nbTraverse(avant);
        // dernier recours : le câble est retracé de bout en bout, un collage coûtant cette fois plus cher qu'un long détour (au lycée,
        // le couloir sous la rangée de switchs, ~40 px, portait déjà quatre câbles) ; gardé seulement s'il ne colle plus à rien
        const retraces = new Set();
        const retracer = (j) => {
          const r = R.get(j); epCourant = r.ep; idxCourant = j; mulLonge = 30000;
          const best = chercher(r.A, r.B);
          mulLonge = 1000; idxCourant = -1;
          if (!best) return false;
          const q = [ancre(r.A, best[0]), ...best, ancre(r.B, best[best.length - 1])].filter((p, k, l2) => !k || p[0] !== l2[k - 1][0] || p[1] !== l2[k - 1][1]);
          const ancien = r.route; r.route = q;
          const l2 = troncons();
          if (l2.some(s2 => s2.i === j && l2.some(u => colle(s2, u))) || nbTraverse(q) > nbTraverse(ancien)) { r.route = ancien; return false; }
          for (let k = poses.length - 1; k >= 0; k--) if (poses[k][5] === j && poses[k][6]) poses.splice(k, 1);
          for (let k = 1; k + 2 < q.length; k++) poses.push([q[k][0], q[k][1], q[k + 1][0], q[k + 1][1], r.ep, j, true]);
          return true;
        };
        for (let n = 0; n < 80; n++) {
          const l = troncons(); let fait = false;
          paires: for (const s of l) for (const t of l) {
            if (!colle(s, t)) continue;
            // le câble posé le plus tard (le plus long) s'écarte d'abord, sinon l'autre ; deux départs soudés l'un contre l'autre : rien
            const couple = rangPose.get(t.i) > rangPose.get(s.i) ? [[t, s], [s, t]] : [[s, t], [t, s]];
            for (const [m, f] of couple) {
              const e = ecartDe(m.ep, f.ep);
              for (const mult of [1, 1.6, 2.3, 3, 4, 5.5, 7]) for (const sg of (m.c >= f.c ? [1, -1] : [-1, 1])) {
                const nc = Math.round(f.c + sg * e * mult);
                if (!permis(m, nc)) continue;
                const q = deplacer(m, nc);
                if (!valide(q, R.get(m.i).route)) continue;
                const nm = Object.assign({}, m, { c: nc });
                if (l.some(u => u.i !== m.i && colle(nm, u))) continue;
                R.get(m.i).route = q; fait = true; break paires;
              }
            }
            for (const [m] of couple) if (!retraces.has(m.i)) { retraces.add(m.i); if (retracer(m.i)) { fait = true; break paires; } }
          }
          if (!fait) break;
        }
        // ce qui reste collé, faute de place entre les équipements, se dit dans la barre : on sait quoi écarter
        const l = troncons(), vus = new Set(), restes = [];
        for (const s of l) for (const t of l) {
          if (!colle(s, t) || lc[s.i].virtuel || lc[t.i].virtuel || lc[s.i].boucle || lc[t.i].boucle) continue;
          const a = Math.min(s.i, t.i) + 1, b = Math.max(s.i, t.i) + 1, k = a + '-' + b;
          if (!vus.has(k)) { vus.add(k); restes.push(a + ' et ' + b); }
        }
        alerteTx.textContent = restes.length ? '⚠ Liaisons ' + restes.join(', ') + ' : elles se longent faute de place — écartez les équipements (Modifier la disposition)' : '';
      };
      aPoser.forEach((i) => { const c = lc[i];
        const A = etaler(c.a, bouts[i].A, rangs.get(c.a + '|' + i)), B = etaler(c.b, bouts[i].B, rangs.get(c.b + '|' + i));
        const ve = vis(c.etiq).slice(0, 6), trunk = ve.length > 0;
        let ep = c.virtuel ? 2.5 : c.vitesse >= 2500 ? 6 : c.vitesse >= 1000 ? 4 : c.vitesse ? 2.5 : 3; if (trunk) ep = Math.max(ep, 7);
        epCourant = ep; idxCourant = i;
        const best = chercher(A, B);
        const route = [ancre(A, best[0]), ...best, ancre(B, best[best.length - 1])].filter((p, k, l) => !k || p[0] !== l[k - 1][0] || p[1] !== l[k - 1][1]);
        idxCourant = -1;   // posé : il gêne désormais les suivants, départs compris
        for (let k = 1; k + 2 < route.length; k++) poses.push([route[k][0], route[k][1], route[k + 1][0], route[k + 1][1], ep, i, true]);
        // (lot 224) ses deux départs aussi (du port ou de la carte jusqu'à la sortie, 6 px au-delà) : un câble qui passerait en
        // travers de la sortie d'un autre — le long du bord du routeur — compte un croisement
        const depasse = (p, q) => [q[0] + Math.sign(q[0] - p[0]) * 6, q[1] + Math.sign(q[1] - p[1]) * 6];
        if (route.length > 2) {
          const n = route.length, e1 = depasse(route[0], route[1]), e2 = depasse(route[n - 1], route[n - 2]);
          poses.push([route[0][0], route[0][1], e1[0], e1[1], ep, i, true], [route[n - 1][0], route[n - 1][1], e2[0], e2[1], ep, i, true]);
        }
        R.set(i, { route, A, B, ve, trunk, ep });
      });
      // (ADRIA, modification locale, « j'ai des croisements de partout » sur les VM, « faire un seul lien logique à la base des
      // hyperV ») les VM d'un hyperviseur en ARBRE : UN départ de la carte de l'hyperviseur, puis des branches. Chaque VM se
      // raccroche au point le plus proche de ce qui est déjà tracé (Prim : la VM la moins chère d'abord, arbre de Steiner à
      // angles droits), où qu'on ait posé les cartes, d'un côté ou des deux. Une branche ne passe derrière aucune carte, ne
      // croise ni ne longe l'arbre, et ne se raccroche jamais à la DENT d'une autre VM (son premier tronçon, qui lui est propre,
      // à la couleur de son VLAN) ; un point marque chaque embranchement. Le côté du départ (haut, bas, gauche, droite) : celui
      // qui donne l'arbre le moins cher. Tracé APRÈS les câbles, qu'il évite ; pendant un déplacement, un arbre simplifié.
      const tracerArbresVm = () => {
        if (!arbresVm.length) return;
        const t1 = performance.now();
        // les câbles tels qu'ils sont tracés (après l'écartement) : un arbre ne les longe pas, et les croise le moins possible
        poses.length = 0;
        for (const [i, r] of R) for (let k = 0; k + 1 < r.route.length; k++) poses.push([r.route[k][0], r.route[k][1], r.route[k + 1][0], r.route[k + 1][1], r.ep, i]);
        epCourant = 3.4; idxCourant = -1; mulLonge = 1000;
        const ar = Math.round;
        // les quatre départs d'une carte : [le point sur son bord, 14 px au-delà]
        const cotes = (r) => { const x = ar((r.g + r.d) / 2), y = ar((r.h + r.b) / 2); return [[[x, ar(r.b)], [x, ar(r.b) + 14]], [[x, ar(r.h)], [x, ar(r.h) - 14]], [[ar(r.g), y], [ar(r.g) - 14, y]], [[ar(r.d), y], [ar(r.d) + 14, y]]]; };
        // sans points doublés ni alignés
        const net = (pts) => {
          const q = [];
          for (const p of pts) {
            const z = q[q.length - 1]; if (z && z[0] === p[0] && z[1] === p[1]) continue;
            if (q.length >= 2) { const a = q[q.length - 2]; if ((a[0] === z[0] && z[0] === p[0]) || (a[1] === z[1] && z[1] === p[1])) q.pop(); }
            q.push(p);
          }
          return q;
        };
        const seg = (p, q) => { const h = p[1] === q[1]; return { h, c: h ? p[1] : p[0], a: Math.min(h ? p[0] : p[1], h ? q[0] : q[1]), b: Math.max(h ? p[0] : p[1], h ? q[0] : q[1]) }; };
        // ce qu'une branche fait à l'arbre déjà tracé : le croiser (on croirait un embranchement), le longer de près, le doubler
        const propre = (pts, segs) => {
          let k = 0;
          for (let i = 0; i + 1 < pts.length; i++) {
            const s1 = seg(pts[i], pts[i + 1]);
            for (const s2 of segs) {
              if (s1.h === s2.h) {
                const ov = Math.min(s1.b, s2.b) - Math.max(s1.a, s2.a), dc = Math.abs(s1.c - s2.c);
                if (ov > 4) k += dc === 0 ? (s2.att === false ? 1000 : 150) : (dc < 22 ? 600 : 0);   // passer SUR la dent d'une VM : jamais
                else if (dc > 0 && dc < 30 && -ov < 30) k += 100;   // un « escalier » : deux épines voisines décalées de quelques px
              }
              else if (s2.c > s1.a + 1 && s2.c < s1.b - 1 && s1.c > s2.a + 1 && s1.c < s2.b - 1) k += 400;
            }
          }
          return k;
        };
        // un tronc qui longe une carte à moins de 30 px : collé à une colonne de VM, il obligeait celles d'en face à de longues
        // dents ; l'épine se met au milieu du couloir
        const marge = (pts) => {
          let k = 0;
          for (let i = 0; i + 1 < pts.length; i++) {
            const s = seg(pts[i], pts[i + 1]); if (s.b - s.a < 2) continue;
            for (const r of proches) {
              const lo = s.h ? r.h : r.g, hi = s.h ? r.b : r.d, a = s.h ? r.g : r.h, b = s.h ? r.d : r.b;
              const d = s.c < lo ? lo - s.c : s.c > hi ? s.c - hi : -1; if (d < 0 || d >= 30) continue;
              const ov = Math.min(s.b, b) - Math.max(s.a, a); if (ov > 0) k += ov * (30 - d) / 30 * 4;
            }
          }
          return k;
        };
        const geom = (pts) => { let k = 25 * (pts.length - 2) + marge(pts); for (let i = 0; i + 1 < pts.length; i++) { const [x1, y1] = pts[i], [x2, y2] = pts[i + 1]; k += Math.abs(x2 - x1) + Math.abs(y2 - y1) + 4000 * traverse(x1, y1, x2, y2); } return k; };
        const ext = (pts) => { let k = 0; for (let i = 0; i + 1 < pts.length; i++) { const [x1, y1] = pts[i], [x2, y2] = pts[i + 1]; k += mulLonge * longe(x1, y1, x2, y2) + 40 * croise(x1, y1, x2, y2); } return k; };
        const plusPres = (l, ref, n) => [...new Set(l)].sort((u, v) => Math.abs(u - ref) - Math.abs(v - ref)).slice(0, n);
        // la meilleure façon de raccrocher une VM (ou une épine) à un des tronçons segs[depuis..] (ceux qui l'acceptent) ; obst :
        // les épines pas encore raccrochées, qu'on ne croise pas plus que l'arbre
        const relier = (v, segs, depuis, simple, obst) => {
          const cands = [];
          for (let j = depuis; j < segs.length; j++) {
            const s = segs[j]; if (!s.att) continue;
            for (const [o, e] of v.s) {
              const P = s.h ? [Math.min(s.b, Math.max(s.a, e[0])), s.c] : [s.c, Math.min(s.b, Math.max(s.a, e[1]))];
              const xm = ar((e[0] + P[0]) / 2), ym = ar((e[1] + P[1]) / 2);
              let X = [xm], Y = [ym];
              if (!simple) {
                // les couloirs entre les cartes qui sont sur le chemin
                const x0 = Math.min(e[0], P[0]) - 40, x1 = Math.max(e[0], P[0]) + 40, y0 = Math.min(e[1], P[1]) - 40, y1 = Math.max(e[1], P[1]) + 40;
                for (const r of proches) if (r.d > x0 && r.g < x1 && r.b > y0 && r.h < y1) { X.push(ar(r.g) - 18, ar(r.d) + 18); Y.push(ar(r.h) - 18, ar(r.b) + 18); }
                X = plusPres(X, xm, 5); Y = plusPres(Y, ym, 5);
              }
              const formes = [[o, e, [P[0], e[1]], P], [o, e, [e[0], P[1]], P]];
              for (const x of X) formes.push([o, e, [x, e[1]], [x, P[1]], P]);
              for (const y of Y) formes.push([o, e, [e[0], y], [P[0], y], P]);
              for (const f of formes) {
                const pts = net(f); if (pts.length < 2) continue;
                // une fin de tracé qui LONGE le tronçon visé (dans son axe) : on se raccroche là où elle le quitte (deux pointillés
                // superposés faisaient une ligne plus dense)
                let Q = P;
                while (pts.length > 2) {
                  const z = pts[pts.length - 2], dansAxe = s.h ? z[1] === s.c && z[0] >= s.a && z[0] <= s.b : z[0] === s.c && z[1] >= s.a && z[1] <= s.b;
                  if (!dansAxe) break; pts.pop(); Q = pts[pts.length - 1];
                }
                cands.push({ pts, P: Q, kc: geom(pts) + propre(pts, segs) + (obst && obst.length ? propre(pts, obst) : 0) });
              }
            }
          }
          if (!cands.length) return null;
          cands.sort((u, w) => u.kc - w.kc);
          let best = null;
          for (const c of cands.slice(0, simple ? 1 : 5)) { const k = c.kc + (simple ? 0 : ext(c.pts)); if (!best || k < best.k) best = { k, pts: c.pts, P: c.P, n: segs.length }; }
          return best;
        };
        // la DENT d'une VM : les 36 derniers px avant sa carte, à elle seule (à la couleur de son VLAN) ; au-delà, son premier
        // tronçon devient du tronc, où d'autres VM peuvent se raccrocher (sinon la première VM servie gardait toute sa longue dent,
        // et les suivantes tiraient une ligne parallèle à côté)
        const DENT = 36;
        const decouper = (pts) => {
          const [o, p1] = pts, l = Math.abs(p1[0] - o[0]) + Math.abs(p1[1] - o[1]);
          if (l <= DENT + 8) return pts;
          const cut = [o[0] + Math.sign(p1[0] - o[0]) * DENT, o[1] + Math.sign(p1[1] - o[1]) * DENT];
          return [o, cut, ...pts.slice(1)];
        };
        // (« croisements de partout », suite) les COLONNES de VM : des cartes empilées (leurs largeurs se recouvrent). Chacune a
        // son ÉPINE, droite, dans le couloir tourné vers l'hyperviseur — ou dans le couloir PARTAGÉ avec la colonne d'en face —, et
        // une dent par VM, comme on le dessinerait à la main. L'arbre (Prim) ne relie plus que les épines et les VM isolées.
        const epine = (l, x) => {
          x = ar(x);
          const ys = l.map(([v]) => ar((v.r.h + v.r.b) / 2)), y1 = Math.min(...ys), y2 = Math.max(...ys);
          if (y2 > y1 && traverse(x, y1, x, y2)) return null;
          const dents = [];
          for (const [v, cote] of l) {
            const y = ar((v.r.h + v.r.b) / 2), xe = ar(cote === 'd' ? v.r.d : v.r.g);
            if (cote === 'd' ? xe > x - 8 : xe < x + 8) return null;   // la carte touche l'épine
            if (traverse(xe, y, x, y)) return null;
            dents.push({ v, pts: [[xe, y], [x, y]] });
          }
          return { x, y1, y2, dents };
        };
        const colonnesVm = (vms, rh) => {
          const grp = vms.map((v, i) => i), chef = (i) => grp[i] === i ? i : (grp[i] = chef(grp[i]));
          for (let i = 0; i < vms.length; i++) for (let j = i + 1; j < vms.length; j++) {
            const a = vms[i].r, b = vms[j].r;
            if (Math.min(a.d, b.d) - Math.max(a.g, b.g) >= 0.4 * Math.min(a.d - a.g, b.d - b.g)) grp[chef(i)] = chef(j);
          }
          const par = new Map(); vms.forEach((v, i) => { const k = chef(i); if (!par.has(k)) par.set(k, []); par.get(k).push(v); });
          const C = [...par.values()].filter(l => l.length >= 2).map(l => ({ l, g: Math.min(...l.map(v => v.r.g)), d: Math.max(...l.map(v => v.r.d)), h: Math.min(...l.map(v => v.r.h)), b: Math.max(...l.map(v => v.r.b)) })).sort((a, b) => a.g - b.g);
          const E = [], faites = new Set(), xH = (rh.g + rh.d) / 2;
          for (let i = 0; i + 1 < C.length; i++) {   // deux colonnes face à face : une seule épine, au milieu du couloir
            const A = C[i], B = C[i + 1]; if (faites.has(A) || faites.has(B)) continue;
            if (B.g - A.d < 30 || B.g - A.d > 240 || Math.min(A.b, B.b) - Math.max(A.h, B.h) < 0) continue;
            const e = epine([...A.l.map(v => [v, 'd']), ...B.l.map(v => [v, 'g'])], (A.d + B.g) / 2);
            if (e) { E.push(e); faites.add(A); faites.add(B); }
          }
          for (const A of C) {
            if (faites.has(A)) continue;
            const adroite = (A.g + A.d) / 2 < xH;   // l'épine du côté de l'hyperviseur
            for (const sens of [adroite, !adroite]) for (const dx of [24, 40, 60]) {
              if (faites.has(A)) break;
              const e = epine(A.l.map(v => [v, sens ? 'd' : 'g']), sens ? A.d + dx : A.g - dx);
              if (e) { E.push(e); faites.add(A); }
            }
          }
          return E;
        };
        // l'arbre depuis un départ : Prim, les raccrochements de chaque VM (ou épine) mis à jour avec les seuls tronçons nouveaux
        const construire = (rac, noeuds, simple, dent) => {
          const segs = [];
          const ajouter = (pts, att0) => { for (let i = 0; i + 1 < pts.length; i++) segs.push(Object.assign(seg(pts[i], pts[i + 1]), { att: i >= att0 })); };
          ajouter(rac, 0);
          let total = geom(rac) + (simple ? 0 : ext(rac));
          let obst = noeuds.filter(n => n.E).flatMap(n => n.propres);
          // le raccord d'une épine pèse le nombre de VM qu'elle porte : celle de 13 VM va au plus court vers l'hyperviseur, une VM
          // isolée fait le détour (sinon une épine pouvait pendre au bout d'une boucle tirée pour deux VM posées à l'écart)
          const relierN = (v, depuis) => { const c = relier(v, segs, depuis, simple, obst); if (c && v.E) c.k *= 1 + v.E.dents.length / 4; return c; };
          const best = new Map(noeuds.map(v => [v, relierN(v, 0)]));
          const restent = new Set(noeuds), branches = [];
          for (let garde = 0; restent.size && garde < noeuds.length * (noeuds.length + 2) + 10; garde++) {
            let v0 = null; for (const v of restent) { const m = best.get(v); if (m && (!v0 || m.k < best.get(v0).k)) v0 = v; }
            if (!v0) break;
            const m = best.get(v0);
            // tracé contre un arbre plus petit : s'il croise ou longe désormais une branche posée depuis, il est recherché
            if (m.n < segs.length && propre(m.pts, segs) > propre(m.pts, segs.slice(0, m.n))) { best.set(v0, relierN(v0, 0)); continue; }
            restent.delete(v0); total += m.k;
            const n0 = segs.length;
            if (v0.E) {   // une épine : son raccord, puis elle-même (où d'autres peuvent se raccrocher) et ses dents
              branches.push({ v: v0, pts: m.pts, P: m.P });
              ajouter(m.pts, 0); for (const s of v0.propres) segs.push(Object.assign({}, s));
              obst = obst.filter(s => !v0.propres.includes(s));
            } else {
              const pts = dent ? decouper(m.pts) : m.pts;
              branches.push({ v: v0, pts, P: m.P });
              ajouter(pts, 1);   // sa dent est à elle seule
            }
            for (const v of restent) { const c = relierN(v, n0); const b = best.get(v); if (c && (!b || c.k < b.k)) best.set(v, c); }
          }
          return { total, branches, segs, rac };
        };
        for (const { H, vmsP } of arbresVm) {
          const rh = rects.get(H.ip);
          const vms = vmsP.map(m => { const r = rects.get(m.ip), z = (M.virtuels || []).find(y => y.a === H.ip && y.b === m.ip); return { m, r, s: cotes(r), vv: z ? vis(z.vlans || []) : [] }; });
          const rs = [rh, ...vms.map(v => v.r)], zg = Math.min(...rs.map(r => r.g)) - 240, zd = Math.max(...rs.map(r => r.d)) + 240, zh = Math.min(...rs.map(r => r.h)) - 240, zb = Math.max(...rs.map(r => r.b)) + 240;
          proches = obstacles.filter(r => r.d > zg && r.g < zd && r.b > zh && r.h < zb);
          const simple = !!racine._rapide || performance.now() - t1 > 1500;
          // en simple, un seul départ : le côté tourné vers le gros des VM
          let racs = cotes(rh);
          if (simple) {
            const dx = vms.reduce((s, v) => s + (v.r.g + v.r.d) / 2, 0) / vms.length - (rh.g + rh.d) / 2, dy = vms.reduce((s, v) => s + (v.r.h + v.r.b) / 2, 0) / vms.length - (rh.h + rh.b) / 2;
            racs = [Math.abs(dy) >= Math.abs(dx) * 0.6 ? (dy >= 0 ? racs[0] : racs[1]) : (dx < 0 ? racs[2] : racs[3])];
          }
          // les colonnes et leurs épines ; les VM qui n'en font pas partie se raccrochent seules
          const E = colonnesVm(vms, rh), dansEpine = new Set(E.flatMap(e => e.dents.map(d => d.v)));
          // une épine sous (ou sur) la carte de l'hyperviseur : un départ dans son axe, elle y monte (descend) tout droit
          const dansAxe = [];
          for (const e of E) if (e.x >= rh.g + 4 && e.x <= rh.d - 4) {
            if (e.y1 > rh.b + 20) dansAxe.push([[e.x, ar(rh.b)], [e.x, ar(rh.b) + 14]]);
            if (e.y2 < rh.h - 20) dansAxe.push([[e.x, ar(rh.h)], [e.x, ar(rh.h) - 14]]);
          }
          racs = simple && dansAxe.length ? [dansAxe[0]] : racs.concat(dansAxe);
          const noeuds = [...vms.filter(v => !dansEpine.has(v)), ...E.map(e => ({
            E: e,
            s: [[[e.x, e.y1], [e.x, e.y1 - 14]], [[e.x, e.y2], [e.x, e.y2 + 14]], [[e.x, e.y1], [e.x - 14, e.y1]], [[e.x, e.y1], [e.x + 14, e.y1]], [[e.x, e.y2], [e.x - 14, e.y2]], [[e.x, e.y2], [e.x + 14, e.y2]]],
            propres: [Object.assign(seg([e.x, e.y1], [e.x, e.y2]), { att: true }), ...e.dents.map(d => Object.assign(seg(d.pts[0], d.pts[1]), { att: false }))],
          }))];
          let A = null;
          // deux façons pour les VM seules, le moins cher l'emporte : la dent ENTIÈRE à sa VM, ou COURTE (36 px, le reste devient
          // du tronc où d'autres se raccrochent)
          for (const rac of racs) for (const dent of (simple ? [false] : [false, true])) {
            const t = construire(rac, noeuds, simple, dent);
            if (t.branches.length === noeuds.length && (!A || t.total < A.total)) A = t;
          }
          if (!A) continue;
          const lignes = [[A.rac, ['var(--bx-vm)']]];   // [points, couleurs]
          const couleursDe = (v) => v.vv.length ? v.vv.map(coul) : ['var(--bx-vm)'];
          const jonctions = [];
          for (const b of A.branches) {
            const p = b.pts; jonctions.push(b.P);
            if (b.v.E) {
              const e = b.v.E;
              lignes.push([p.slice().reverse(), ['var(--bx-vm)']], [[[e.x, e.y1], [e.x, e.y2]], ['var(--bx-vm)']]);
              for (const d of e.dents) { lignes.push([d.pts, couleursDe(d.v)]); jonctions.push(d.pts[1]); racine._traces.push({ i: 'vm', a: H.ip, b: d.v.m.ip, route: [d.pts[1], d.pts[0]] }); }
              continue;
            }
            lignes.push([[p[0], p[1]], couleursDe(b.v)]);
            if (p.length > 2) lignes.push([p.slice(1), ['var(--bx-vm)']]);
            racine._traces.push({ i: 'vm', a: H.ip, b: b.v.m.ip, route: net(p).reverse() });
          }
          const trait = (d, stroke, w, dash, decal) => {
            const q = document.createElementNS(SVG, 'path'); q.setAttribute('d', d); q.setAttribute('fill', 'none'); q.setAttribute('stroke', stroke); q.setAttribute('stroke-width', w);
            q.setAttribute('stroke-linecap', 'round'); q.setAttribute('stroke-linejoin', 'round'); if (dash) q.setAttribute('stroke-dasharray', dash); if (decal) q.setAttribute('stroke-dashoffset', decal);
            q.setAttribute('class', 'bx-lien-vm'); svg.append(q);
          };
          for (const [pts] of lignes) trait(chemin(pts), 'var(--fond-doux)', 6, '');
          for (const [pts, cols] of lignes) { const per = 7 * cols.length; cols.forEach((col, k) => trait(chemin(pts), col, 3.4, '0.1 ' + (per - 0.1), k ? String(-k * 7) : '')); }
          // un point à chaque embranchement (trois tronçons ou plus s'y rejoignent)
          const degre = (P) => { let n = 0; for (const s of A.segs) { const u = s.h ? P[0] : P[1], c = s.h ? P[1] : P[0]; if (c !== s.c || u < s.a || u > s.b) continue; n += (u === s.a || u === s.b) ? 1 : 2; } return n; };
          const vus = new Set();
          for (const P of jonctions) {
            const k = P.join(','); if (vus.has(k)) continue; vus.add(k);
            if (degre(P) < 3) continue;
            const c = document.createElementNS(SVG, 'circle'); c.setAttribute('cx', P[0]); c.setAttribute('cy', P[1]); c.setAttribute('r', 3.8);
            c.setAttribute('fill', 'var(--bx-vm)'); c.setAttribute('stroke', 'var(--fond-doux)'); c.setAttribute('stroke-width', 1.5); c.setAttribute('class', 'bx-lien-vm'); svg.append(c);
          }
          // les arbres suivants l'évitent comme un câble
          for (const s of A.segs) poses.push(s.h ? [s.a, s.c, s.b, s.c, 3.4, 'vm:' + H.ip] : [s.c, s.a, s.c, s.b, 3.4, 'vm:' + H.ip]);
        }
      };
      // (ADRIA, modification locale, « voir apparaître les câbles où il y a plusieurs cartes réseau ou branchements […] en
      // transparent et sans tout casser le plan existant ») un AGRÉGAT (LAG) ou un FAISCEAU se trace en un câble, depuis une seule
      // prise : ses AUTRES prises ont désormais chacune leur câble — fin, en transparence, sous les câbles du plan, qui ne bougent
      // pas (tracés après eux, ils les évitent). Un LAG entre deux switchs : les prises de plus appariées dans l'ordre (la 2e de
      // chaque côté ensemble). Le survol de la pastille du câble les fait ressortir avec lui.
      const tracerFantomes = () => {
        // (ADRIA, 09/12, « quand je mets le filtre câbles en plus, ça me fait n'importe quoi ») cachés, ils ne se tracent qu'au
        // clic sur la puce : la page a pu défiler depuis le dessin. La place du plan à l'écran se relit donc ICI, sans quoi chaque
        // prise se mesurait décalée du défilement (450 px de défilement à 30 % : 1 500 px plus haut, des câbles vers le haut du plan)
        o = plan.getBoundingClientRect();
        const groupeF = document.createElementNS(SVG, 'g'); groupeF.setAttribute('class', 'bx-fantomes');
        svg.insertBefore(groupeF, svg.firstChild);
        t0 = performance.now() - 1300; essais = 0;   // 1,2 s pour eux, au plus ; au-delà, des tracés simples
        epCourant = 2.5; idxCourant = -1; mulLonge = 1000;
        const prisesDe = (n, ixs) => ixs.map(ix => n.ports.find(p => +p.index === +ix)).filter(Boolean);
        lc.forEach((c, i) => {
          if (c.virtuel || !R.has(i)) return;
          const NA = M.parIp.get(c.a), NB = M.parIp.get(c.b); if (!NA || !NB) return;
          const deplus = (n, ip, p) => {
            if (!p || !Array.isArray(n.ports)) return [];
            let ixs = [];
            if (p.agregat && Array.isArray(p.agregat.ports) && p.agregat.ports.length > 1) ixs = p.agregat.ports.map(Number);
            else if (c.texteGroupe && c.groupeIp === ip && Array.isArray(c.groupe)) ixs = c.groupe.map(Number);   // un faisceau (pas des bornes)
            return prisesDe(n, ixs.filter(ix => ix !== +p.index));
          };
          const xa = deplus(NA, c.a, c.pa), xb = deplus(NB, c.b, c.pb);
          if (!xa.length && !xb.length) return;
          const r = R.get(i), ep = Math.max(2, Math.min(3, r.ep * 0.5));
          for (let j = 0; j < Math.max(xa.length, xb.length); j++) {
            const pa = xa[j] || null, pb = xb[j] || null;
            // un bout sans prise de plus : la carte d'un équipement ; une façade sans prise appariée, rien (pas deux câbles dans un port)
            if ((!pa && NA.facade) || (!pb && NB.facade)) continue;
            if ((pa && !portsEl.has(c.a + '|' + pa.index)) || (pb && !portsEl.has(c.b + '|' + pb.index))) continue;
            // une prise de la rangée qui tourne le dos à l'autre bout : comme dans la baie, le câble passe DEVANT le switch, dans
            // l'axe de sa prise (sans quoi il coupait la façade n'importe où, faute de pouvoir contourner une pile de 3 600 px)
            const versLAutre = (S, ip, autre) => {
              if (!S.port || S.s.length !== 1) return S;
              const r = rects.get(ip), o = rects.get(autre); if (!r || !o) return S;
              const versLeHaut = S.s[0][1] < S.c[1];
              if (versLeHaut && o.h > r.b) return Object.assign({}, S, { s: [[S.c[0], r.b + 14]] });
              if (!versLeHaut && o.b < r.h) return Object.assign({}, S, { s: [[S.c[0], r.h - 14]] });
              return S;
            };
            const A = versLAutre(sorties(c.a, pa), c.a, c.b), B = versLAutre(sorties(c.b, pb), c.b, c.a);
            const best = chercher(A, B); if (!best) continue;
            const route = [ancre(A, best[0]), ...best, ancre(B, best[best.length - 1])].filter((p, k, l) => !k || p[0] !== l[k - 1][0] || p[1] !== l[k - 1][1]);
            for (let k = 0; k + 1 < route.length; k++) poses.push([route[k][0], route[k][1], route[k + 1][0], route[k + 1][1], ep, 'f' + i + '.' + j, true]);
            const g = document.createElementNS(SVG, 'g'); g.setAttribute('class', 'bx-cable bx-fantome'); g.setAttribute('data-i', String(i)); g.setAttribute('opacity', '0.45');
            const d = chemin(route);
            for (const [stroke, w] of [['var(--fond-doux)', ep + 3], [r.col || 'var(--texte-faible)', ep]]) {
              const p = document.createElementNS(SVG, 'path'); p.setAttribute('d', d); p.setAttribute('fill', 'none'); p.setAttribute('stroke', stroke); p.setAttribute('stroke-width', w);
              p.setAttribute('stroke-linecap', 'round'); p.setAttribute('stroke-linejoin', 'round'); g.append(p);
            }
            const t = document.createElementNS(SVG, 'title'); t.textContent = 'Liaison ' + (i + 1) + ' : une autre prise du même ' + (c.agregat || (pa && pa.agregat) || (pb && pb.agregat) ? 'agrégat' : 'faisceau') + ' (' + [pa && nomDe(NA.m) + ' ' + court(pa.nom), pb && nomDe(NB.m) + ' ' + court(pb.nom)].filter(Boolean).join(' ↔ ') + ')'; g.append(t);
            groupeF.append(g);
            racine._traces.push({ i: 'f' + (i + 1), a: c.a, b: c.b, route });
          }
        });
      };
      ecarter();
      tracerArbresVm();
      aPoser.forEach((i) => { const c = lc[i]; const { route, A, B, ve, trunk, ep } = R.get(i);   // (lot 229) puis on dessine
        racine._traces.push({ i: c.virtuel ? 'vm' : c.boucle ? 'boucle' : i + 1, a: c.a, b: c.b, route, lien: c.boucle ? c : null });
        const d = chemin(route);
        if (c.boucle) {   // (lot 269) rouge, sans numéro : il n'est pas dans le tableau des liaisons
          const g = document.createElementNS(SVG, 'g'); g.setAttribute('class', 'bx-cable bx-lien-boucle bx-cable-ko bx-cable-boucle'); g.dataset.a = c.a; g.dataset.b = c.b;
          for (const col of ['var(--fond-doux)', 'var(--bx-ko)']) { const p = document.createElementNS(SVG, 'path'); p.setAttribute('d', d); p.setAttribute('fill', 'none'); p.setAttribute('stroke', col); p.setAttribute('stroke-linejoin', 'round'); p.setAttribute('stroke-linecap', 'round'); g.append(p); }
          svg.append(g); return;
        }
        // (lot 225) un lien virtuel hyperviseur → machine virtuelle : des points, sans numéro — ce n'est pas un câble
        // (lot 227, « faire comprendre que le VLAN de déploiement est aussi sur le serveur FOG ») ses points prennent les couleurs
        // des VLAN de la VM — celui de la prise de son serveur, et ceux de ses autres cartes (SRV-FOG : VLAN 1 et VLAN 4) —, et une
        // petite pastille « VM » en montre les carrés
        // (ADRIA) un lien Wi-Fi borne → client : des tirets, sans numéro, et une pastille « Wi-Fi » — ce n'est pas un câble
        if (c.virtuel && c.wifi) {
          for (const [stroke, w, dash] of [['var(--fond-doux)', 6, ''], ['var(--bx-vm)', 3, '5 8']]) {
            const p = document.createElementNS(SVG, 'path'); p.setAttribute('d', d); p.setAttribute('fill', 'none'); p.setAttribute('stroke', stroke); p.setAttribute('stroke-width', w);
            p.setAttribute('stroke-linecap', 'round'); p.setAttribute('stroke-linejoin', 'round'); if (dash) p.setAttribute('stroke-dasharray', dash);
            p.setAttribute('class', 'bx-lien-vm bx-lien-wifi'); svg.append(p);
          }
          const cl = M.parIp.get(c.b), bo = M.parIp.get(c.a), br = cl && cl.m.branchement, sw = br && M.parIp.get(br.switchIp);
          const e = el('div', 'bx-pastille-c bx-pastille-vm bx-pastille-wifi'); e.append(el('span', 'bx-trunk', 'Wi-Fi'));
          e.title = nomDe(cl.m) + ' : client Wi-Fi de ' + nomDe(bo.m) + ' (pas un câble)\nLe switch voit son adresse sur la prise de la borne'
            + (sw && br.port ? ' (' + nomDe(sw.m) + ' port ' + court(br.port) + ')' : '') + ' : la borne fait passer le trafic de ses clients Wi-Fi par son câble.';
          poserPastille(e, route, A, B);
          return;
        }
        if (c.virtuel) {
          const vv = vis(c.vlans || []), per = 7 * Math.max(1, vv.length);
          const pts = vv.length ? vv.map((v, k) => [coul(v), String(-k * 7)]) : [['var(--bx-vm)', '']];
          const gVm = document.createElementNS(SVG, 'g'); gVm.setAttribute('class', 'bx-vm-g'); gVm.dataset.a = c.a; gVm.dataset.b = c.b; svg.append(gVm);
          const tracer = (stroke, w, dash, decal) => {
            const p = document.createElementNS(SVG, 'path'); p.setAttribute('d', d); p.setAttribute('fill', 'none'); p.setAttribute('stroke', stroke); p.setAttribute('stroke-width', w);
            p.setAttribute('stroke-linecap', 'round'); p.setAttribute('stroke-linejoin', 'round'); if (dash) p.setAttribute('stroke-dasharray', dash); if (decal) p.setAttribute('stroke-dashoffset', decal);
            p.setAttribute('class', 'bx-lien-vm'); gVm.append(p);
          };
          tracer('var(--fond-doux)', 6, '');
          for (const [col, dec] of pts) tracer(col, 3.4, '0.1 ' + (per - 0.1), dec);
          if (vv.length) {
            const e = el('div', 'bx-pastille-c bx-pastille-vm'); e.append(el('span', 'bx-trunk', 'VM'));
            const pv = el('span', 'bx-pv'); for (const v of vv) { const q = el('i'); q.style.background = coul(v); q.title = 'VLAN ' + v; pv.append(q); } e.append(pv);
            const vm = M.parIp.get(c.b), H = M.parIp.get(c.a);
            e.title = 'Machine virtuelle ' + nomDe(vm.m) + ' sur ' + nomDe(H.m) + ' (pas un câble)\n' + vv.map(v => 'VLAN ' + v + (M.vlans.get(+v) ? ' · ' + M.vlans.get(+v) : '')
              + ((c.cartes || []).find(x => +x.natif === +v) ? ' — sa carte ' + (c.cartes.find(x => +x.natif === +v).mac) + ', ' + nomDe(M.parIp.get(c.cartes.find(x => +x.natif === +v).switchIp).m) + ' port ' + c.cartes.find(x => +x.natif === +v).port : ' — par la prise de son serveur')).join('\n');
            poserPastille(e, route, A, B);
          }
          return;
        }
        // (lot 212) la couleur du câble dit son RÔLE : rocade (switch, routeur, pare-feu des deux côtés) en bleu, câble qui
        // alimente en PoE en jaune, sinon la couleur de son VLAN natif ; les VLAN étiquetés restent en rayures au centre
        // (lot 221, « pourquoi le lien pour la téléphonie n'est pas en vert ? ») un câble qui ne porte QU'UN VLAN de rôle (téléphonie,
        // usagers, NAC), sans étiqueté, prend la couleur de ce VLAN, même entre le routeur et un switch (DG : ports 8 et 9 de
        // SW0108, VLAN 100) ; la couleur de rocade reste aux liaisons qui portent le reste du réseau
        // (lot 223, « quand ce sont des rocades vers des switchs ou un routeur mais qui ne concernent que de l'usager, le lien de
        // la couleur du VLAN ») tout VLAN SEUL autre que celui par défaut : le VLAN 30 « VLAN SCOLAIRE » du lycée vers ses
        // switchs tiers (Netgear du réseau scolaire) ; le VLAN 1 seul et les trunks restent des rocades bleues
        const nomNatif = c.natif != null ? (M.vlans.get(+c.natif) || '') : '';
        const parDefaut = +c.natif === 1 || /d[ée]fau(l)?t/i.test(nomNatif);
        const vlanDeRole = !trunk && c.natif != null && !st.masques.has(c.natif) && (VLAN_ROLES.some(([re]) => re.test(nomNatif)) || !parDefaut);
        const role = vlanDeRole ? '' : roleCable(c);
        const col = role === 'rocade' ? 'var(--bx-rocade)' : role === 'poe' ? 'var(--bx-poe)' : (c.natif != null && !st.masques.has(c.natif) ? coul(c.natif) : 'var(--texte-faible)');
        R.get(i).col = col;   // (ADRIA) pour ses câbles de plus (tracerFantomes)
        // (lot 226) un câble du routeur de secours : tout le câble (liseré, couleur, tirets) en transparence, d'un bloc
        // (lot 228) chaque câble dans son groupe : le survol de sa pastille le fait ressortir
        const dans = document.createElementNS(SVG, 'g'); dans.setAttribute('class', 'bx-cable' + (c.secours ? ' bx-secours' : '')); dans.setAttribute('data-i', String(i));
        if (c.secours) dans.setAttribute('opacity', '0.35');
        svg.append(dans);
        const trait = (stroke, w, dash, decal, bout) => {
          const p = document.createElementNS(SVG, 'path'); p.setAttribute('d', d); p.setAttribute('fill', 'none'); p.setAttribute('stroke', stroke); p.setAttribute('stroke-width', w);
          p.setAttribute('stroke-linecap', bout || 'round'); p.setAttribute('stroke-linejoin', 'round'); if (dash) p.setAttribute('stroke-dasharray', dash); if (decal) p.setAttribute('stroke-dashoffset', decal); dans.append(p);
        };
        trait('var(--fond-doux)', ep + 4); trait(col, ep, c.pa || c.pb ? '' : '7 5');
        // (lot 206, « je ne vois pas mes trunks ») un trunk porte ses VLAN étiquetés au centre — (lot 213, « le lien est jaune pour
        // toi ? et celui-là, il est bleu ? ») en TIRETS FINS ET ESPACÉS : les rayures pleines couvraient le câble, sa couleur (PoE,
        // rocade) ne restait qu'en liseré ; désormais elle se voit entre deux tirets et sur ses bords
        // (lot 216, « les trunks avec le blanc au milieu, pas fan, on dirait 2 câbles ») un trunk est un câble PLEIN, plus épais, de
        // sa couleur ; (lot 217, « tu peux remettre les pointillés pour les VLAN étiquetés ? ») ses VLAN étiquetés en tirets fins et
        // espacés au centre — la couleur du câble se voit entre eux et sur ses bords ; aussi en petits carrés dans sa pastille
        if (trunk) {
          const s = 6, g = 8, per = ve.length * (s + g);
          ve.forEach((v, k) => trait(coul(v), 2.2, s + ' ' + (per - s), String(-k * (s + g)), 'butt'));
        }
        // (lot 228, « difficile de s'y retrouver dans les numéros des liens ») le rond numéroté prend la couleur de SON câble, se
        // pose sur lui (poserPastille), et survoler la pastille fait ressortir le câble, les autres s'estompent
        const e = el('div', 'bx-pastille-c'); const rond = el('span', 'bx-rond', String(i + 1));
        e.style.setProperty('--rc', col); if (role === 'poe') rond.classList.add('bx-rond-clair');
        e.append(rond); e.dataset.i = String(i);
        e.addEventListener('mouseenter', () => { racine.classList.add('bx-survol-cable'); svg.querySelectorAll('g.bx-cable[data-i="' + i + '"]').forEach(g => g.classList.add('bx-actif')); e.classList.add('bx-actif'); });   // (ADRIA) le câble et ses câbles de plus
        e.addEventListener('mouseleave', () => { racine.classList.remove('bx-survol-cable'); svg.querySelectorAll('g.bx-actif').forEach(x => x.classList.remove('bx-actif')); e.classList.remove('bx-actif'); });
        if (c.vitesse) e.append(el('b', c.vitesse < 1000 ? 'bx-lent' : '', vitesse(c.vitesse)));
        // (lot 229, « pour les liens de secours, enlève toute la partie trunk, couleurs des VLAN, secours : juste le numéro et la
        // vitesse ») une pastille du secours se réduit à son numéro et sa vitesse ; le détail reste au survol
        if (trunk && !c.secours) {
          e.append(el('span', 'bx-trunk', 'trunk'));
          const pv = el('span', 'bx-pv'); for (const v of ve) { const i = el('i'); i.style.background = coul(v); i.title = 'VLAN ' + v; pv.append(i); } e.append(pv);
        }
        if (c.agregat && !c.secours) e.append(el('span', 'bx-trunk', 'agrégat'));
        if (c.nGroupe) e.append(el('span', 'bx-trunk', c.texteGroupe || (c.nGroupe + ' bornes')));   // (ADRIA) ou « N câbles »
        if (c.secours) e.classList.add('bx-pastille-secours');
        e.title = 'Liaison ' + (i + 1) + ' : ' + libelleCable(c) + (trunk ? '\nTrunk : natif ' + c.natif + ', étiquetés ' + ve.join(' ') : '')
          + (c.agregat ? '\nAgrégat de ' + c.agregat.length + ' prises (' + c.agregat.join('+') + ') : un seul lien logique' : '')
          + (!c.pa && !c.pb ? '\nPointillés : la prise n’est pas connue (' + (c.sources || []).join(', ') + ')' : '');
        poserPastille(e, route, A, B);
      });
      // (ADRIA) cachés par la puce « Câbles en plus » : tracés seulement quand on les demande
      if (racine.classList.contains('bx-sans-fantomes')) racine._fantomesAFaire = tracerFantomes;
      else { racine._fantomesAFaire = null; tracerFantomes(); }
    };
    // la pastille : sur un segment du tracé, au milieu du plus long d'abord, là où elle ne recouvre ni une autre pastille ni un
    // équipement. (lot 227, « 8 et 9 se marchent dessus à la DG ») elle est MESURÉE avant d'être posée : la place libre se juge
    // sur sa vraie largeur (« 1 Gb/s TRUNK ■■ SECOURS » fait près de 200 px), plus sur 66 px fixes de part et d'autre
    const poserPastille = (e, route, A, B) => {
      const segs = [];
      for (let k = 1; k + 2 < route.length; k++) { const [x1, y1] = route[k], [x2, y2] = route[k + 1]; segs.push({ x1, y1, x2, y2, l: Math.abs(x2 - x1) + Math.abs(y2 - y1) }); }
      segs.sort((u, v) => v.l - u.l);
      e.style.visibility = 'hidden'; plan.append(e);
      const pw = e.offsetWidth + 10, ph = e.offsetHeight + 6, posees = pastillesPosees, obstacles = obstaclesPastilles;
      // (lot 228) sur un tronçon VERTICAL, le rond numéroté se pose sur le câble et le texte part à droite : dans un faisceau, le
      // numéro est sur son câble, pas à cheval sur les voisins
      const rd = e.querySelector('.bx-rond'), dec = rd ? e.offsetWidth / 2 - (rd.offsetLeft + rd.offsetWidth / 2) : 0;
      const libre = (x, y) => !posees.some(p => Math.abs(p[0] - x) < (p[2] + pw) / 2 && Math.abs(p[1] - y) < (p[3] + ph) / 2)
        && !obstacles.some(r => x + pw / 2 > r.g - 4 && x - pw / 2 < r.d + 4 && y + ph / 2 > r.h - 4 && y - ph / 2 < r.b + 4);
      let px = (A.c[0] + B.c[0]) / 2, py = (A.c[1] + B.c[1]) / 2, trouve = false;
      for (const sg of segs) {
        for (const f of [0.5, 0.35, 0.65, 0.2, 0.8, 0.1, 0.9]) { const x = sg.x1 + (sg.x2 - sg.x1) * f + (sg.x1 === sg.x2 ? dec : 0), y = sg.y1 + (sg.y2 - sg.y1) * f; if (libre(x, y)) { px = x; py = y; trouve = true; break; } }
        if (trouve) break;
      }
      if (!trouve && segs.length) { px = (segs[0].x1 + segs[0].x2) / 2 + (segs[0].x1 === segs[0].x2 ? dec : 0); py = (segs[0].y1 + segs[0].y2) / 2; }
      posees.push([px, py, pw, ph]);
      e.style.visibility = '';
      e.style.left = px + 'px'; e.style.top = py + 'px';
      pastilles.push(e);
    };
    let pastillesPosees = [], obstaclesPastilles = [];
    const roleCable = (c) => enReseau(M.parIp.get(c.a)) && enReseau(M.parIp.get(c.b)) ? 'rocade' : (poeDe(c.pa) || poeDe(c.pb) ? 'poe' : '');
    // (ADRIA, modification locale) un agrégat se dit par son numéro et les NOMS de ses prises (« LAG 8 : 1/0/27 + 2/0/27 »), plus
    // par les index SNMP de ses ports (« ports 27+90 », illisible dans une pile)
    const prisesLag = (p, n) => p.agregat.ports.map(ix => { const q = n && Array.isArray(n.ports) ? n.ports.find(x => +x.index === +ix) : null; return q ? court(q.nom) : String(ix); });
    const nomLag = (p) => { const m = String(p.nomAgregat || '').match(/(\d+)\s*$/); return m ? 'LAG ' + m[1] : 'LAG'; };
    const prise = (p, n) => !p ? '' :(p.agregat && Array.isArray(p.agregat.ports) && p.agregat.ports.length > 1 ? ' ' + nomLag(p) + ' (' + prisesLag(p, n).join(' + ') + ')' : ' port ' + court(p.nom));
    const libelleCable = (c) => {
      // (ADRIA) un faisceau (« N câbles ») n'est pas un groupe de bornes : pas de carte « groupe » à ses bouts
      const G = c.groupe ? ([M.parIp.get(c.a), M.parIp.get(c.b)].find(n => n && n.groupe) || null) : null;
      const prisesF = (n) => c.groupe.map(ix => { const q = n.ports.find(x => +x.index === +ix); return q ? court(q.nom) : String(ix); }).join(', ');
      // (lot 226) la carte du routeur sous son nom (« Rtr Nominal ») ; un câble du secours sous le nom du secours
      const bout = (ip, p) => { const n = M.parIp.get(ip); return (n.groupe ? n.groupe.length + ' bornes Wi-Fi' : n.titre ? (c.secours && n.secours ? n.secours : n.titre) : n.hors ? n.m.nom : nomDe(n.m)) + (G && p ? ' ports ' + G.plages : (c.texteGroupe && p ? ' ports ' + prisesF(n) : prise(p, n))); };
      return bout(c.a, c.pa) + ' ↔ ' + bout(c.b, c.pb) + (c.secours ? ' (routeur de secours)' : '');
    };
    let attente = 0;
    const redessiner = () => { cancelAnimationFrame(attente); attente = requestAnimationFrame(dessinerCables); };

    // --- le zoom (le point sous la souris reste sous la souris)
    const zoomer = (z, cx, cy) => {
      z = Math.min(1.6, Math.max(0.2, z));
      const r = toile.getBoundingClientRect();
      const px = cx == null ? r.width / 2 : cx - r.left, py = cy == null ? r.height / 2 : cy - r.top;
      const lx = (toile.scrollLeft + px - marge.x) / st.zoom, ly = (toile.scrollTop + py - marge.y) / st.zoom;
      st.zoom = z; zoomTxt.textContent = Math.round(z * 100) + ' %'; dimensionner();
      // (lot 225) zoomer ne déplace rien sur le plan : les câbles, tirés à l'échelle du plan, grandissent avec lui — on ne les
      // recalcule plus (seulement s'ils n'ont encore jamais été tirés)
      toile.scrollLeft = lx * z + marge.x - px; toile.scrollTop = ly * z + marge.y - py; if (!racine._traces) redessiner();
    };
    /* (lot 261, « à la télé, le plan entier du bâtiment, en plein écran ») la version murale : ce que le plan contient, aussi grand
       que la place le permet, centré ; ni barre, ni légende, ni tableaux (branchements.css, .bx-mur) */
    function cadrerMur() {
      const W = toile.clientWidth, H = toile.clientHeight, c = W && H ? contenu() : null; if (!c) return;
      // (lot 269) une boucle passe autour de son switch, son étiquette au-dessus : de la place sur les bords
      // (lot 276) le trait rouge qui fait le tour d'un switch et son étiquette « BOUCLE » au-dessus ; l'étiquette d'un équipement en
      // panne, posée sur son bord haut
      const bcl = boucles.some(b => b.q), bord = bcl ? 70 : 28, bordY = bcl ? 84 : 40, w = Math.max(1, c.x1 - c.x0), h = Math.max(1, c.y1 - c.y0), z = Math.min(1.7, (W - 2 * bord) / w, (H - 2 * bordY) / h);
      st.zoom = z; plan.style.transform = 'scale(' + z + ')'; plan.style.setProperty('--bx-z', z.toFixed(3));
      plan.style.left = Math.round((W - w * z) / 2 - (c.x0 + MARGE) * z) + 'px'; plan.style.top = Math.round((H - h * z) / 2 - (c.y0 + MARGE) * z) + 'px';
      dim.style.width = '100%'; dim.style.height = '100%';
      dessinerBoucles();
    }
    const ajuster = () => {
      const r = toile.getBoundingClientRect(); if (!r.width) return;
      zoomer(Math.min(1, (r.width - 30) / lPlan, (Math.max(300, toile.clientHeight) - 30) / hPlan));   // (lot 211) le cadre tel qu'il est
      toile.scrollLeft = marge.x + (lPlan * st.zoom - toile.clientWidth) / 2; toile.scrollTop = marge.y + (hPlan * st.zoom - toile.clientHeight) / 2;
    };

    // --- (lot 206, « qu'on puisse imprimer le schéma depuis la page ») une page à part, en clair : le schéma ENTIER à l'échelle
    // d'une page paysage, sa légende, puis le tableau des liaisons ; l'impression s'ouvre quand les styles sont chargés
    // (lot 208, « l'aperçu : il me manque des équipements, c'est tout petit et pas centré ») la vue s'imprime ELLE-MÊME — plus de
    // copie dans une autre fenêtre — : posée seule dans la page le temps de l'impression, en clair, le plan cadré sur ce qu'il
    // contient (pas sur sa marge de travail), aussi grand que la page le permet et centré ; puis tout revient comme avant
    let enImpression = false;
    // ce que le plan contient vraiment, sans sa marge de travail : équipements, baies, pastilles, câbles
    const contenu = () => {
      let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
      for (const x of nds.values()) { const t = tailles.get(x.n.ip) || { w: 200, h: 80 }; x0 = Math.min(x0, x.x); y0 = Math.min(y0, x.y); x1 = Math.max(x1, x.x + t.w); y1 = Math.max(y1, x.y + t.h); }
      for (const v of baiesEl.values()) { x0 = Math.min(x0, v.b.x); y0 = Math.min(y0, v.b.y); x1 = Math.max(x1, v.b.x + v.b.l); y1 = Math.max(y1, v.b.y + v.b.h); }
      for (const p of pastilles) { const px = parseFloat(p.style.left) - MARGE, py = parseFloat(p.style.top) - MARGE; x0 = Math.min(x0, px - 40); x1 = Math.max(x1, px + 40); y0 = Math.min(y0, py - 12); y1 = Math.max(y1, py + 12); }
      // (lot 216, « j'ai les coins en haut à gauche qui sont coupés à l'impression ») les CÂBLES aussi : un câble qui contourne
      // les équipements passe jusqu'à une centaine de points au-dessus ou à gauche du premier — il sortait du cadre de la feuille
      const sansFantomes = racine.classList.contains('bx-sans-fantomes');   // (ADRIA) des câbles en plus cachés : hors du cadre
      for (const t of (racine._traces || [])) if (!(sansFantomes && String(t.i)[0] === 'f')) for (const [px, py] of t.route) { x0 = Math.min(x0, px - MARGE - 8); x1 = Math.max(x1, px - MARGE + 8); y0 = Math.min(y0, py - MARGE - 8); y1 = Math.max(y1, py - MARGE + 8); }
      return isFinite(x0) ? { x0, y0, x1, y1 } : null;
    };
    const imprimer = (format, planSeul) => {
      if (enImpression || imp) return;
      const MARGE_MM = planSeul ? 5 : 12;   // (lot 256) le plan seul va presque au bord de la feuille
      const cont = contenu(); if (!cont) return;
      const { x0, y0, x1, y1 } = cont;
      enImpression = true;
      const bord = planSeul ? 8 : 24;
      // le format de la feuille (le navigateur le propose ; certains pilotes d'imprimante gardent le leur — le schéma s'adapte de
      // toute façon, voir plus bas)
      let stPage = document.getElementById('bx-page');
      if (!stPage) { stPage = document.createElement('style'); stPage.id = 'bx-page'; document.head.append(stPage); }
      stPage.textContent = '@media print { @page { size: ' + (PAPIERS[format] ? format : 'A4') + ' landscape; margin: ' + MARGE_MM + 'mm; } }';
      retenir();
      const parent = racine.parentNode, suivant = racine.nextSibling;
      const theme0 = document.documentElement.getAttribute('data-theme');
      const tete = el('div', 'bx-imp-tete'); tete.append(el('b', '', 'Branchements — ' + (s.nom || cle)), el('span', '', 'Phare · ' + new Date().toLocaleString('fr-FR', { dateStyle: 'short', timeStyle: 'short' })));
      racine.prepend(tete);
      document.documentElement.classList.add('bx-impression'); document.documentElement.setAttribute('data-theme', 'light'); racine.classList.add('bx-imprime'); racine.classList.toggle('bx-imp-seul', !!planSeul);
      document.body.append(racine);
      /* (lot 218, « A4 ou A3 ne change pas mon réglage d'impression, et c'est toujours coupé en haut et à gauche ») le plan passe
         dans une IMAGE VECTORIELLE (SVG) dont le cadre (viewBox) est exactement son contenu, équipements et câbles : le navigateur
         la met lui-même à l'échelle de la place qui reste sur la page, centrée — quels que soient le papier choisi dans la fenêtre
         d'impression, les marges du pilote ou l'échelle. Plus de calcul en pixels pour une feuille supposée. */
      const z = { t: plan.style.transform, l: plan.style.left, h: plan.style.top };
      plan.style.transform = 'none'; plan.style.left = '0px'; plan.style.top = '0px';
      const svgImp = document.createElementNS(SVG, 'svg'); svgImp.setAttribute('class', 'bx-imp-svg');
      svgImp.setAttribute('viewBox', [x0 + MARGE - bord, y0 + MARGE - bord, x1 - x0 + 2 * bord, y1 - y0 + 2 * bord].map(v => Math.round(v)).join(' '));
      svgImp.setAttribute('preserveAspectRatio', 'xMidYMid meet');
      const fo = document.createElementNS(SVG, 'foreignObject'); fo.setAttribute('x', '0'); fo.setAttribute('y', '0'); fo.setAttribute('width', String(lPlan)); fo.setAttribute('height', String(hPlan));
      fo.append(plan); svgImp.append(fo); toile.after(svgImp);
      const fin = () => {
        if (!enImpression) return; enImpression = false; imp = null;
        const sp = document.getElementById('bx-page'); if (sp) sp.textContent = '';   // le format ne reste pas aux autres impressions
        window.removeEventListener('afterprint', fin);
        dim.append(plan); svgImp.remove();
        plan.style.transform = z.t; plan.style.left = z.l; plan.style.top = z.h;
        document.documentElement.classList.remove('bx-impression'); racine.classList.remove('bx-imprime', 'bx-imp-seul'); tete.remove();
        if (theme0) document.documentElement.setAttribute('data-theme', theme0); else document.documentElement.removeAttribute('data-theme');
        if (parent) parent.insertBefore(racine, suivant);
        dimensionner(); revenir(); redessiner();
      };
      window.addEventListener('afterprint', fin);
      setTimeout(() => { try { window.print(); } finally { setTimeout(fin, 300); } }, 60);
    };

    // --- modifier la disposition
    const msg = el('span', 'bx-msg'); msg.setAttribute('role', 'status');
    const AIDE_EDITION = 'Glisser un équipement ou une baie (par son en-tête) · ✎ ou double-clic sur le nom d’une baie · coin bas-droit pour sa taille · Ctrl+Z / Ctrl+Y';
    // (lot 230, « la page bouge vers le haut et le bas lors de la sauvegarde auto ») l'état de l'enregistrement dans une zone de
    // largeur fixe, à part de l'aide (qui ne change plus) : la barre garde sa hauteur, le plan ne saute plus
    const etatSauve = el('span', 'bx-etat-sauve'); etatSauve.setAttribute('role', 'status');
    const direEtat = (t, erreur, detail) => { etatSauve.textContent = t; etatSauve.classList.toggle('bx-non', !!erreur); etatSauve.title = detail || t; };
    const majBarreEdition = () => {
      gEd.textContent = '';
      if (!st.edition && gEd._versions) { gEd._versions.remove(); gEd._versions = null; }   // (ADRIA) le panneau « Versions… » se ferme avec la modification
      if (!st.edition) {
        const b = bouton('Modifier la disposition', dispo.modifiable ? 'Déplacer les équipements à la souris, ajouter des baies' : 'Connectez-vous pour modifier la disposition (commune à tous)', () => entrer());
        b.disabled = !dispo.modifiable || dispo.etat !== 'pret'; gEd.append(b, msg);
        if (dispo.d.modifie && dispo.d.modifie.par) msg.textContent = 'Disposition de ' + dispo.d.modifie.par + (typeof horodateCourt === 'function' ? horodateCourt(dispo.d.modifie.le) : '');   // eslint-disable-line no-undef
        return;
      }
      bAnnuler = bouton('↶', 'Annuler la dernière modification (Ctrl+Z)', () => annulerModif());
      bRefaire = bouton('↷', 'Rétablir la modification annulée (Ctrl+Y)', () => refaireModif());
      // (ADRIA, « mes VM ont l'air d'avoir été décalées toutes seules ») la disposition automatique remplace TOUTES les places, pour
      // tout le monde : un 2e clic la confirme (4 s pour le faire) ; la disposition d'avant reste dans « Versions… »
      const bAuto = bouton('Disposition automatique', 'Le routeur au-dessus du cœur, les switchs en rangée, les équipements de chaque switch au-dessus ou au-dessous de leur port (les baies restent). Remplace TOUTES les places ; celle d’avant reste dans « Versions… »', () => {
        if (!bAuto.classList.contains('bx-confirmer')) {
          bAuto.classList.add('bx-confirmer'); bAuto.textContent = 'Tout replacer ? Cliquer pour confirmer';
          clearTimeout(bAuto._t); bAuto._t = setTimeout(() => { bAuto.classList.remove('bx-confirmer'); bAuto.textContent = 'Disposition automatique'; }, 4000);
          return;
        }
        clearTimeout(bAuto._t); bAuto.classList.remove('bx-confirmer'); bAuto.textContent = 'Disposition automatique';
        memoriser(); st.brouillon.equipements = {}; appliquerPositions(st.brouillon); redessiner();
      });
      const bVersions = bouton('Versions…', 'Les dispositions précédentes, mises de côté par Phare : revenir à l’une d’elles', () => basculerVersions(bVersions));
      gEd.append(bouton('+ Baie', 'Ajouter un encart de baie au milieu de la vue', () => { memoriser(); ajouterBaie(); }),
        bAuto, bVersions,
        bAnnuler, bRefaire,
        bouton('Terminer', 'Quitter la modification (chaque déplacement est déjà enregistré, pour tout le monde)', () => terminer(), 'bx-btn-fort'), etatSauve, msg);
      direEtat('');
      msg.textContent = 'Chaque déplacement s’enregistre tout seul · ' + AIDE_EDITION; msg.title = msg.textContent;
      majHist();
    };
    /* (lot 222, « les retours arrière et avant avec les raccourcis clavier ») l'historique des modifications du brouillon : avant
       chaque changement (glisser un équipement ou une baie, sa taille, ajouter, retirer ou renommer une baie, disposition
       automatique), l'état d'avant est gardé ; Ctrl+Z y revient, Ctrl+Y (ou Ctrl+Maj+Z) refait. 100 pas au plus. */
    const hist = { avant: [], apres: [] };
    let bAnnuler = null, bRefaire = null;
    const etatCourant = () => ({ eq: [...nds].map(([ip, x]) => [ip, x.x, x.y]), baies: JSON.parse(JSON.stringify((st.brouillon && st.brouillon.baies) || [])) });
    const majHist = () => { if (bAnnuler) bAnnuler.disabled = !hist.avant.length; if (bRefaire) bRefaire.disabled = !hist.apres.length; };
    const memoriser = (etat) => { if (!st.edition) return; hist.avant.push(etat || etatCourant()); if (hist.avant.length > 100) hist.avant.shift(); hist.apres = []; majHist(); sauverBientot(); };
    const restaurer = (e) => {
      for (const [ip, x, y] of e.eq) { const n = nds.get(ip); if (n) { n.x = x; n.y = y; poser(n); } }
      st.brouillon.baies = e.baies;
      for (const v of baiesEl.values()) v.e.remove(); baiesEl.clear();
      for (const b of st.brouillon.baies) dessinerBaie(b);
      dimensionner(); redessiner(); majHist(); sauverBientot();   // (lot 229) un Ctrl+Z / Ctrl+Y s'enregistre aussi
    };
    /* (lot 247, « je modifiais le plan du lycée, tout s'est décalé d'un coup ») un lâcher au-delà du bord gauche ou haut recale
       TOUT le plan (places positives) et la vue suit ; mais l'historique gardait les places d'AVANT ce recalage : un Ctrl+Z / Ctrl+Y
       (ou ↶ ↷) faisait sauter tout le plan de l'écart (805 px mesurés au banc). Le recalage décale donc aussi chaque état gardé. */
    const decalerHist = (etats, sx, sy) => {
      for (const e of etats) {
        if (!e) continue;
        for (const q of e.eq) { q[1] += sx; q[2] += sy; }
        for (const b of e.baies || []) { b.x += sx; b.y += sy; }
      }
    };
    const annulerModif = () => { if (!st.edition || !hist.avant.length) return; hist.apres.push(etatCourant()); restaurer(hist.avant.pop()); };
    const refaireModif = () => { if (!st.edition || !hist.apres.length) return; hist.avant.push(etatCourant()); restaurer(hist.apres.pop()); };
    raccourcisBx.vue = (e) => {
      if (!st.edition || !racine.isConnected) return false;
      if (e.target && e.target.closest && e.target.closest('input, textarea, [contenteditable="true"]')) return false;
      const k = String(e.key || '').toLowerCase();
      if ((e.ctrlKey || e.metaKey) && !e.altKey && k === 'z' && !e.shiftKey) { annulerModif(); return true; }
      if ((e.ctrlKey || e.metaKey) && !e.altKey && (k === 'y' || (k === 'z' && e.shiftKey))) { refaireModif(); return true; }
      return false;
    };
    const copie = (d) => JSON.parse(JSON.stringify({ equipements: d.equipements || {}, baies: d.baies || [] }));
    const entrer = () => {
      hist.avant = []; hist.apres = [];
      st.edition = true; st.brouillon = copie(dispo.d);
      for (const [ip, x] of nds) st.brouillon.equipements[ip] = { x: x.x, y: x.y };   // les places automatiques deviennent des places
      racine.classList.add('bx-edition'); majBarreEdition();
      // les baies redessinées depuis le brouillon : un nom changé, une taille, ne touchent pas la disposition enregistrée
      for (const v of baiesEl.values()) v.e.remove(); baiesEl.clear();
      for (const b of st.brouillon.baies) dessinerBaie(b);
    };
    const sortir = (garder) => {
      hist.avant = []; hist.apres = [];
      st.edition = false; racine.classList.remove('bx-edition');
      const src = garder ? dispo.d : dispo.d; st.brouillon = null;
      appliquerPositions(src); redessiner(); majBarreEdition();
    };
    const ajouterBaie = () => {
      if (geste && geste.type === 'pose') { const g0 = geste; geste = null; g0.fin(); }   // une baie encore en main : posée où elle est
      const r = toile.getBoundingClientRect();
      // (lot 228) le centre de la VUE, marge de travail comprise — elle était oubliée : la baie arrivait en bas à droite
      const cx = (toile.scrollLeft - marge.x + r.width / 2) / st.zoom - MARGE, cy = (toile.scrollTop - marge.y + r.height / 2) / st.zoom - MARGE;
      const b = { id: 'b' + Date.now().toString(36), nom: 'Baie ' + (st.brouillon.baies.length + 1), x: Math.round((cx - 230) / GRILLE) * GRILLE, y: Math.round((cy - 150) / GRILLE) * GRILLE, l: 460, h: 300 };
      st.brouillon.baies.push(b); dessinerBaie(b); dimensionner();
      // (lot 228, « quand on ajoute une baie, on ne sait pas où elle arrive : il faudrait la placer avec la souris où on veut ») la
      // nouvelle baie suit la souris (son en-tête sous le pointeur) ; un clic dans le plan la pose, Échap l'annule
      const v = baiesEl.get(b.id); if (!v) return;
      v.e.classList.add('bx-baie-pose'); toile.classList.add('bx-pose');
      const texte = msg.textContent; msg.textContent = 'Cliquez dans le plan pour poser la nouvelle baie · Échap : annuler';
      const esc = (ev) => {
        if (ev.key !== 'Escape' || !geste || geste.type !== 'pose') return;
        ev.preventDefault(); ev.stopPropagation(); geste = null;
        st.brouillon.baies = st.brouillon.baies.filter(x => x.id !== b.id); v.e.remove(); baiesEl.delete(b.id); hist.avant.pop(); majHist(); fin(); sauverBientot();
      };
      const fin = () => { v.e.classList.remove('bx-baie-pose'); toile.classList.remove('bx-pose'); msg.textContent = texte; document.removeEventListener('keydown', esc, true); };
      document.addEventListener('keydown', esc, true);
      geste = { type: 'pose', v, fin, p0: { x: 0, y: 0 } };
    };
    // (lot 229, « le bouton Enregistrer, c'est même chiant : que les déplacements soient sauvegardés direct ») chaque modification
    // s'enregistre seule, 0,7 s après (déplacer, taille, ajouter / retirer / renommer une baie, disposition automatique,
    // Ctrl+Z / Ctrl+Y) ; « Terminer » enregistre ce qui reste et quitte la modification
    let attenteSauve = 0, sauveEnCours = null, sauveErreur = '';
    const sauver = () => {
      clearTimeout(attenteSauve); attenteSauve = 0;
      const corps = { cle, equipements: {}, baies: st.brouillon.baies };
      for (const [ip, x] of nds) corps.equipements[ip] = { x: x.x, y: x.y };
      // les équipements absents de cette vue (un autre réseau du bâtiment, une famille cachée) gardent leur place
      for (const [ip, p] of Object.entries(dispo.d.equipements || {})) if (!nds.has(ip)) corps.equipements[ip] = p;
      direEtat('Enregistrement…');
      sauveEnCours = fetch('/api/disposition', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(corps) })
        .then(r => r.json().then(j => ({ r, j }))).then(({ r, j }) => {
          if (!r.ok || !j.ok) { sauveErreur = (j && j.erreur) || ('erreur ' + r.status); direEtat('Non enregistré', true, 'Non enregistré : ' + sauveErreur); return false; }
          sauveErreur = ''; dispo.d = j.disposition; dispo.d.equipements = dispo.d.equipements || {}; dispo.d.baies = dispo.d.baies || [];
          if (st.edition) direEtat('Enregistré à ' + new Date().toLocaleTimeString('fr-FR'), false, 'Disposition enregistrée pour tout le monde');
          return true;
        }).catch(() => { sauveErreur = 'Phare injoignable'; direEtat('Non enregistré', true, 'Non enregistré : Phare injoignable'); return false; });
      return sauveEnCours;
    };
    const sauverBientot = () => { if (!st.edition) return; clearTimeout(attenteSauve); attenteSauve = setTimeout(sauver, 700); direEtat('Modifié…'); };
    /* (ADRIA, 09/12/2026) LES VERSIONS d'une disposition : Phare met de côté l'ancienne avant de l'écraser (une fois par quart
       d'heure de modification, et toujours avant un grand changement — disposition automatique, retour à une version ; les 40
       dernières, Disposition.ps1). « Versions… » les liste ; « Revenir à celle-ci » (2e clic pour confirmer) la rend à tous, la
       disposition en cours étant elle-même mise de côté : on peut revenir sur ce retour. */
    const quandVersion = (v) => { const d = v.le ? new Date(v.le) : null; return d && !isNaN(d) ? d.toLocaleDateString('fr-FR', { weekday: 'short', day: '2-digit', month: '2-digit' }) + ' à ' + d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : v.id; };
    const revenirVersion = async (v, r) => {
      if (!r.classList.contains('bx-confirmer')) {
        r.classList.add('bx-confirmer'); r.textContent = 'Confirmer ?';
        setTimeout(() => { if (r.isConnected && !r.disabled) { r.classList.remove('bx-confirmer'); r.textContent = 'Revenir à celle-ci'; } }, 4000);
        return;
      }
      r.disabled = true;
      if (attenteSauve) await sauver();   // les derniers déplacements d'abord : ils seront dans la version mise de côté
      let rep = null, j = null;
      try { rep = await fetch('/api/disposition/restaurer', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ cle, id: v.id }) }); j = await rep.json(); } catch (e) { j = null; }
      if (!rep || !rep.ok || !j || !j.ok) { direEtat('Non rétablie', true, 'Non rétablie : ' + ((j && j.erreur) || 'Phare injoignable')); r.disabled = false; return; }
      dispo.d = j.disposition; dispo.d.equipements = dispo.d.equipements || {}; dispo.d.baies = dispo.d.baies || [];
      st.brouillon = copie(dispo.d); hist.avant = []; hist.apres = [];
      appliquerPositions(st.brouillon); redessiner(); majHist();
      direEtat('Disposition du ' + quandVersion(v) + ' rétablie', false, 'Rétablie pour tout le monde ; celle d’avant est dans « Versions… »');
      if (gEd._versions) { gEd._versions.remove(); gEd._versions = null; }
    };
    const basculerVersions = async (b) => {
      if (gEd._versions) { gEd._versions.remove(); gEd._versions = null; return; }
      const p = el('div', 'bx-versions'); gEd._versions = p;
      p.append(el('b', '', 'Dispositions précédentes'), el('span', 'bx-muet', ' — lecture…'));
      gEd.after(p);
      let j = null;
      try { j = await (await fetch('/api/disposition/versions?cle=' + encodeURIComponent(cle), { cache: 'no-store' })).json(); } catch (e) { j = null; }
      if (gEd._versions !== p) return;
      p.textContent = '';
      p.append(el('b', '', 'Dispositions précédentes'), el('span', 'bx-muet', ' · revenir à l’une d’elles la rend à tout le monde ; celle d’aujourd’hui est mise de côté elle aussi'));
      const l = el('ul');
      const vs = (j && j.ok && j.versions) || [];
      if (!j || !j.ok) l.append(el('li', 'bx-non', 'Versions illisibles : ' + ((j && j.erreur) || 'Phare injoignable')));
      else if (!vs.length) l.append(el('li', 'bx-muet', 'Aucune pour l’instant : Phare les garde au fil des modifications (une par quart d’heure, et avant chaque disposition automatique).'));
      for (const v of vs) {
        const li = el('li');
        li.append(el('span', '', quandVersion(v) + (v.par ? ' · ' + v.par : '') + ' · ' + v.equipements + ' équipements' + (v.baies ? ', ' + v.baies + ' baie(s)' : '')));
        const r = bouton('Revenir à celle-ci', 'Remplacer la disposition actuelle par celle-ci, pour tout le monde (2e clic pour confirmer)', () => revenirVersion(v, r));
        li.append(r); l.append(li);
      }
      p.append(l);
    };
    const terminer = () => {
      if (geste && geste.type === 'pose') { const g0 = geste; geste = null; g0.fin(); sauverBientot(); }
      Promise.resolve(attenteSauve ? sauver() : (sauveEnCours || true)).then(ok => {
        if (ok === false || sauveErreur) { direEtat('Non enregistré', true, 'Non enregistré : ' + (sauveErreur || 'erreur') + ' — la modification reste ouverte'); return; }
        sortir(true); dernier.sig = empreinte(cle, eqs, details, dispo);
        msg.textContent = 'Disposition enregistrée pour tout le monde.';
      });
    };

    // --- les gestes : déplacer la toile, un équipement, une baie (et ce qu'elle contient), sa taille
    let geste = null;
    const versLocal = (e) => { const o = plan.getBoundingClientRect(); return { x: (e.clientX - o.left) / st.zoom - MARGE, y: (e.clientY - o.top) / st.zoom - MARGE }; };
    const aimant = (v) => Math.round(v / GRILLE) * GRILLE;
    toile.addEventListener('pointerdown', (e) => {
      if (e.button !== 0) return;
      bulle.hidden = true;
      const pt = versLocal(e);
      // (lot 228) une nouvelle baie qui suit la souris : ce clic la pose là
      if (geste && geste.type === 'pose') {
        e.preventDefault(); const g = geste, b = g.v.b;
        b.x = aimant(pt.x - 40); b.y = aimant(pt.y - 16); placerBaie(g.v.e, b);
        lacher(); g.fin(); sauverBientot(); return;
      }
      if (st.edition) {
        const poi = e.target.closest('.bx-baie-taille'), tb = e.target.closest('.bx-baie-tete'), nd = e.target.closest('.bx-n');
        // (lot 233) le nom d'une baie glisse de gauche à droite dans son en-tête ; tant qu'il n'a pas bougé de 4 px, rien n'est
        // capturé : le double-clic qui le renomme passe toujours
        const nomB = e.target.closest('.bx-baie-nom');
        if (nomB) {
          const vb = baiesEl.get((nomB.closest('.bx-baie') || {}).dataset ? nomB.closest('.bx-baie').dataset.id : '');
          if (vb) geste = { type: 'nom', v: vb, nm: nomB, p0: pt, x0: vb.b.nx || 0, id: e.pointerId, bouge: false, avant: etatCourant() };
          return;
        }
        if (e.target.closest('.bx-baie-sup, .bx-baie-saisie, .bx-baie-nom, .bx-baie-renommer, .bx-baie-police')) return;   // (lot 231) A− / A+ aussi : sinon l'appui lançait le déplacement de la baie, qui captait la souris, et le clic n'arrivait jamais au bouton   // (lot 222) le nom se renomme, ne se traîne pas
        if (poi) { const v = baiesEl.get(poi.parentElement.dataset.id); geste = { type: 'taille', v, p0: pt, l0: v.b.l, h0: v.b.h, id: e.pointerId }; }
        else if (tb) {
          const v = baiesEl.get(tb.parentElement.dataset.id);
          const dedans = [...nds.values()].filter(x => { const t = tailles.get(x.n.ip) || { w: 0, h: 0 }; const cx = x.x + t.w / 2, cy = x.y + t.h / 2; return cx >= v.b.x && cx <= v.b.x + v.b.l && cy >= v.b.y && cy <= v.b.y + v.b.h; });
          geste = { type: 'baie', v, p0: pt, x0: v.b.x, y0: v.b.y, dedans: dedans.map(x => ({ x, x0: x.x, y0: x.y })), id: e.pointerId };
        } else if (nd) { const x = nds.get(nd.dataset.ip); geste = { type: 'equipement', x, p0: pt, x0: x.x, y0: x.y, id: e.pointerId }; nd.classList.add('bx-prise'); }
        if (geste) { geste.avant = etatCourant(); try { toile.setPointerCapture(e.pointerId); } catch (er) { /* rien */ } e.preventDefault(); return; }
      }
      if (e.target.closest('.bx-port, .bx-nom, .bx-fiche, .bx-vm')) return;
      geste = { type: 'toile', cx: e.clientX, cy: e.clientY, sl: toile.scrollLeft, st: toile.scrollTop, bouge: false, id: e.pointerId };
    });
    toile.addEventListener('pointermove', (e) => {
      if (!geste) return;
      if (geste.type === 'toile') {
        const dx = e.clientX - geste.cx, dy = e.clientY - geste.cy;
        if (!geste.bouge && Math.abs(dx) + Math.abs(dy) > 4) { geste.bouge = true; toile.classList.add('bx-glisse'); try { toile.setPointerCapture(geste.id); } catch (er) { /* rien */ } }
        if (geste.bouge) { toile.scrollLeft = geste.sl - dx; toile.scrollTop = geste.st - dy; }
        return;
      }
      const pt = versLocal(e), dx = pt.x - geste.p0.x, dy = pt.y - geste.p0.y;
      if (geste.type === 'nom') {   // (lot 233 ; lot 240 : le long de son bord — à la verticale sur un côté)
        const b = geste.v.b, c = b.c || '', vert = c === 'g' || c === 'd', d = vert ? dy : dx;
        if (!geste.bouge && Math.abs(d) < 4) return;
        if (!geste.bouge) { geste.bouge = true; try { toile.setPointerCapture(geste.id); } catch (er) { /* rien */ } }
        const max = Math.max(0, vert ? b.h - geste.nm.offsetHeight - 44 : b.l - geste.nm.offsetWidth - (c === 'b' ? 20 : 120));
        b.nx = Math.round(Math.max(0, Math.min(max, geste.x0 + d)));
        if (geste.v.nom) geste.v.nom(); else geste.nm.style.marginLeft = b.nx + 'px';
        return;
      }
      // (lot 212, « je ne peux pas le mettre plus haut dans la page ») plus de butée en haut ni à gauche : le plan s'agrandit au lâcher
      if (geste.type === 'pose') { const b = geste.v.b; b.x = aimant(pt.x - 40); b.y = aimant(pt.y - 16); placerBaie(geste.v.e, b); return; }   // (lot 228)
      if (geste.type === 'equipement') { geste.x.x = Math.max(-3000, aimant(geste.x0 + dx)); geste.x.y = Math.max(-3000, aimant(geste.y0 + dy)); poser(geste.x); }
      else if (geste.type === 'baie') {
        const b = geste.v.b; b.x = Math.max(-3000, aimant(geste.x0 + dx)); b.y = Math.max(-3000, aimant(geste.y0 + dy)); placerBaie(geste.v.e, b);
        const ddx = b.x - geste.x0, ddy = b.y - geste.y0;
        for (const d of geste.dedans) { d.x.x = d.x0 + ddx; d.x.y = d.y0 + ddy; poser(d.x); }
      } else if (geste.type === 'taille') { const b = geste.v.b; b.l = Math.max(160, aimant(geste.l0 + dx)); b.h = Math.max(100, aimant(geste.h0 + dy)); placerBaie(geste.v.e, b); }
      redessinerVite();
    });
    // (ADRIA, modification locale) pendant un déplacement : des tracés simples (racine._rapide), au plus un dessin toutes les 90 ms
    let viteMinuterie = 0;
    const redessinerVite = () => { racine._rapide = true; if (viteMinuterie) return; viteMinuterie = setTimeout(() => { viteMinuterie = 0; redessiner(); }, 90); };
    const lacher = () => {
      if (!geste) return;
      clearTimeout(viteMinuterie); viteMinuterie = 0; racine._rapide = false;   // (ADRIA) le tracé soigné revient
      const g = geste; geste = null; toile.classList.remove('bx-glisse');
      plan.querySelectorAll('.bx-prise').forEach(x => x.classList.remove('bx-prise'));
      if (g.type !== 'toile') {
        // un équipement ou une baie posé au-delà du bord haut ou gauche : tout le plan se décale d'autant (les places restent
        // positives), et la vue suit, pour que rien ne bouge à l'écran
        let mx = Infinity, my = Infinity;
        for (const x of nds.values()) { mx = Math.min(mx, x.x); my = Math.min(my, x.y); }
        for (const v of baiesEl.values()) { mx = Math.min(mx, v.b.x); my = Math.min(my, v.b.y); }
        const sx = mx < 0 ? -mx : 0, sy = my < 0 ? -my : 0;
        if (sx || sy) {
          for (const x of nds.values()) { x.x += sx; x.y += sy; poser(x); }
          for (const v of baiesEl.values()) { v.b.x += sx; v.b.y += sy; placerBaie(v.e, v.b); }
          decalerHist([g.avant, ...hist.avant, ...hist.apres], sx, sy);   // (lot 247) l'historique dans le même repère
        }
        dimensionner();
        if (sx || sy) { toile.scrollLeft += sx * st.zoom; toile.scrollTop += sy * st.zoom; }
        redessiner();
        // (lot 222) le geste a vraiment changé quelque chose : l'état d'avant entre dans l'historique (Ctrl+Z)
        if (g.avant && JSON.stringify(etatCourant()) !== JSON.stringify(g.avant)) memoriser(g.avant);
      }
    };
    toile.addEventListener('pointerup', lacher); toile.addEventListener('pointercancel', lacher);
    // (ADRIA, modification locale) une souris à défilement fluide envoie UN cran en une rafale d'événements : le zoom suit la
    // QUANTITÉ de défilement (un cran de 100 px ≈ ×1,12, quel que soit le nombre d'événements) et s'applique une fois par image
    let zoomFacteur = 1, zoomPt = null, zoomMinuterie = 0;
    toile.addEventListener('wheel', (e) => {
      if (!e.ctrlKey && !e.altKey && Math.abs(e.deltaX) > Math.abs(e.deltaY)) return;
      e.preventDefault();
      const d = Math.max(-300, Math.min(300, e.deltaY * (e.deltaMode === 1 ? 40 : (e.deltaMode === 2 ? 800 : 1))));
      zoomFacteur *= Math.exp(-d * 0.00113); zoomPt = [e.clientX, e.clientY];
      if (!zoomMinuterie) zoomMinuterie = setTimeout(() => { zoomMinuterie = 0; const f = zoomFacteur; zoomFacteur = 1; zoomer(st.zoom * f, zoomPt[0], zoomPt[1]); }, 16);
    }, { passive: false });
    // (lot 208) la position retenue en coordonnées DU PLAN (le coin haut-gauche de la fenêtre), pas en pixels de défilement : une
    // toile retirée de la page revient à 0 et la vue se rouvrait dans la marge vide, le bâtiment en bas à droite
    const retenir = () => { if (!racine.isConnected || enImpression) return; st.vx = (toile.scrollLeft - marge.x) / st.zoom; st.vy = (toile.scrollTop - marge.y) / st.zoom; };
    const revenir = () => { toile.scrollLeft = st.vx * st.zoom + marge.x; toile.scrollTop = st.vy * st.zoom + marge.y; };
    toile.addEventListener('scroll', () => { retenir(); bulle.hidden = true; }, { passive: true });
    toile.addEventListener('keydown', (e) => {
      const pas = 60;
      if (e.key === 'ArrowLeft') toile.scrollLeft -= pas; else if (e.key === 'ArrowRight') toile.scrollLeft += pas;
      else if (e.key === 'ArrowUp') toile.scrollTop -= pas; else if (e.key === 'ArrowDown') toile.scrollTop += pas;
      else if (e.key === '+' || e.key === '=') zoomer(st.zoom * 1.2); else if (e.key === '-') zoomer(st.zoom / 1.2); else return;
      e.preventDefault();
    });

    // --- le tableau des liaisons
    const tLiaisons = el('div', 'bx-tableau bx-liaisons');
    {
      const t = el('table'), th = el('thead'), tr0 = el('tr');
      ['', 'Liaison', 'Vitesse', 'Natif', 'Étiquetés', 'Aux deux bouts', 'Lu par'].forEach(x => tr0.append(el('th', '', x))); th.append(tr0); t.append(th);
      const tb = el('tbody');
      M.cables.forEach((c, i) => {
        const tr = el('tr'); const r = el('td'); r.append(el('span', 'bx-rond', String(i + 1))); tr.append(r);
        tr.append(el('td', '', libelleCable(c)));
        tr.append(el('td', 'bx-num' + (c.vitesse && c.vitesse < 1000 ? ' bx-lent' : ''), vitesse(c.vitesse) || '—'));
        const n = el('td'); if (c.natif != null) n.append(chip(c.natif)); else n.append(el('span', 'bx-muet', '—')); tr.append(n);
        const e = el('td'); const ev = el('div', 'bx-vlans-l'); const ve = vis(c.etiq); if (ve.length) ve.forEach(v => ev.append(chip(v))); else ev.append(el('span', 'bx-muet', c.etiq.length ? 'masqués' : 'aucun')); e.append(ev); tr.append(e);
        tr.append(el('td', c.accord === 'oui' ? 'bx-oui' : c.accord === 'non' ? 'bx-non' : 'bx-muet', c.accord === 'oui' ? 'mêmes réglages' : c.accord === 'non' ? 'réglages différents' : 'un seul bout lu'));
        tr.append(el('td', 'bx-muet', c.sources.join(', ')));
        tb.append(tr);
      });
      t.append(tb); tLiaisons.append(t);
      if (!M.cables.length) tLiaisons.append(el('p', 'bx-muet', 'Aucune liaison lue entre ces équipements pour l’instant (LLDP, contrôleur UniFi, tables MAC).'));
    }

    // --- le tableau des ports du switch choisi
    const tPorts = el('div', 'bx-ports-t');
    const remplirPorts = (indexVise) => {
      tPorts.textContent = '';
      const n = M.parIp.get(st.choisi); if (!n || !n.ports.length) return;
      const h = el('div', 'bx-ports-tete');
      h.append(el('h4', '', 'Ports de ' + nomDe(n.m)), el('span', 'bx-muet', [n.ip, (n.m.identite && n.m.identite.produit) || ''].filter(Boolean).join(' · ') + (st.choisiParClic ? '' : ' · cliquer un autre switch du schéma pour voir ses ports')));
      const lab = el('label', 'bx-inactifs'); const cb = el('input'); cb.type = 'checkbox'; cb.checked = st.sansInactifs;
      cb.onchange = () => { st.sansInactifs = cb.checked; lsEcrire('phare-br-inactifs', cb.checked); remplirPorts(); };
      lab.append(cb, document.createTextNode(' Masquer les ports où rien n’est branché')); h.append(lab);
      tPorts.append(h);
      const tw = el('div', 'bx-tableau'), t = el('table'), th = el('thead'), tr0 = el('tr');
      ['Port', 'Lien', 'Réglage', 'Natif', 'Étiquetés', 'Branché'].forEach(x => tr0.append(el('th', '', x))); th.append(tr0); t.append(th);
      const tb = el('tbody');
      for (const p of n.ports) {
        if (st.sansInactifs && !p.up && p.index !== indexVise) continue;
        const tr = el('tr', p.up ? '' : 'bx-inactif'); tr.dataset.index = p.index;
        tr.append(el('td', 'bx-num', court(p.nom)));
        const l = el('td'); const sp = el('span', 'bx-etat' + (p.up ? ' bx-up' : ''), p.up ? vitesse(p.vitesse) || 'actif' : 'inactif'); if (p.up && p.vitesse && p.vitesse < 1000) sp.classList.add('bx-lent'); l.append(sp);
        if (p.poeW) l.append(el('div', 'bx-muet', 'PoE ' + fr1(p.poeW) + ' W')); if (p.uplink) l.append(el('div', 'bx-muet', '▲ amont')); if (p.coupe) l.append(el('div', 'bx-non', 'désactivé'));
        tr.append(l);
        tr.append(el('td', '', p.profil ? 'Profil « ' + p.profil + ' »' : (p.alias || '—')));
        const nv = natifDe(p); const tn = el('td'); if (nv != null) tn.append(chip(nv)); else tn.append(el('span', 'bx-muet', '—')); tr.append(tn);
        const te = el('td'); const ev = el('div', 'bx-vlans-l'); const ve = vis(etiqDe(p)); if (ve.length) ve.forEach(v => ev.append(chip(v))); else ev.append(el('span', 'bx-muet', etiqDe(p).length ? 'masqués' : 'aucun')); te.append(ev); tr.append(te);
        const tbr = el('td'); const o0 = occ(n, p), enWifi = (m) => !!(M.wifi && M.wifi.has(m.ip));
        const o = o0.filter(m => !enWifi(m)).concat(o0.filter(enWifi));   // (ADRIA) les clients Wi-Fi de la borne après elle
        // (lot 224) l'hyperviseur d'abord, ses machines virtuelles en retrait dessous
        const lignes = rangerOccupants(o).flatMap(x => [{ m: x.m }].concat(x.vms.map(m => ({ m, vm: true }))));
        for (const { m, vm } of lignes.slice(0, 8)) { const d = el('div', 'bx-br' + (vm || enWifi(m) ? ' bx-br-vm' : '')); if (vm || enWifi(m)) d.append('↳ '); d.append(el('b', '', nomDe(m))); if (m.ip) d.append(' ', el('span', 'bx-mono', m.ip)); if (m.type) d.append(el('span', 'bx-muet', ' · ' + m.type + (vm || estVm(m) ? ' (machine virtuelle)' : enWifi(m) ? ' (en Wi-Fi, par la borne)' : ''))); tbr.append(d); }
        if (o.length > 8) tbr.append(el('div', 'bx-muet', 'et ' + (o.length - 8) + ' autre(s)'));
        if (!o.length && p.voisin) tbr.append(el('div', '', 'voisin LLDP : ' + p.voisin));
        if (!o.length && !p.voisin && p.up) tbr.append(el('span', 'bx-muet', p.macs ? p.macs + ' adresse(s) vue(s), non identifiée(s)' : 'aucun appareil identifié'));
        tr.append(tbr); tb.append(tr);
      }
      t.append(tb); tw.append(t); tPorts.append(tw);
      // (lot 218, « pourquoi j'ai un switch entouré en bleu et l'autre non ? ») le cadre ne marque que le switch CLIQUÉ (ses ports
      // dans le tableau) ; celui choisi d'office à l'ouverture (le maître, sinon le premier) n'est pas encadré
      for (const x of plan.querySelectorAll('.bx-choisi')) x.classList.remove('bx-choisi');
      const ne = nds.get(n.ip); if (ne && st.choisiParClic) ne.e.classList.add('bx-choisi');
    };
    const choisir = (ip, index) => {
      st.choisi = ip; st.choisiParClic = true; remplirPorts(index);
      if (index != null) { const tr = tPorts.querySelector('tr[data-index="' + index + '"]'); if (tr) { tr.scrollIntoView({ behavior: 'smooth', block: 'center' }); tr.classList.add('bx-flash'); setTimeout(() => tr.classList.remove('bx-flash'), 1600); } }
    };

    racine.append(barre, leg, bandeauKo, alerteCables, toile, el('h4', 'bx-titre', 'Liaisons'), tLiaisons, tPorts);
    majPannes(eqs);   // (lot 257)
    if (st.edition) racine.classList.add('bx-edition');
    majBarreEdition();
    remplirPorts();
    // à l'arrivée : mesurer, poser, tirer les câbles ; la vue d'avant (même bâtiment) sinon tout le bâtiment dans la fenêtre
    requestAnimationFrame(() => {
      if (!racine.isConnected) return;
      appliquerPositions(st.edition && st.brouillon ? st.brouillon : dispo.d);
      if (opts.mur) { dessinerCables(); cadrerMur(); }
      else if (st.place && st.vx != null) { revenir(); dessinerCables(); } else { st.place = true; ajuster(); retenir(); }
    });
    if (typeof ResizeObserver === 'function') {
      let l0 = 0;
      new ResizeObserver(() => {
        const l = toile.clientWidth; if (l !== l0) { l0 = l; redessiner(); }
        // (lot 211) le cadre étiré à la souris (son coin) : sa nouvelle hauteur est gardée — pas pendant une impression
        const h = toile.offsetHeight;
        if (!imp && !enImpression && racine.isConnected && h > 200 && toile.dataset.h && Math.abs(h - +toile.dataset.h) > 2) { toile.dataset.h = String(h); lsEcrire('phare-bx-hauteur', h); dimensionner(); }
      }).observe(toile);
    }
    dernier = { cle, sig, el: racine, pannes: majPannes, ips: M.noeuds.map(n => n.ip).sort().join(',') };
    racine._occupe = () => !!geste || !!attenteSauve || !!racine.querySelector('.bx-baie-saisie');   // (lot 233) un geste, un enregistrement ou un nom en cours
    return racine;
  }

  // (lot 261) la vue murale de la télé : sa mémoire est à part de celle de la page (le plan qu'on y regarde reste en place)
  let dernierMur = { cle: '', sig: '', el: null };
  function mur(s, eqs, opts) {
    const page = dernier; dernier = dernierMur;
    try { return vue(s, eqs, Object.assign({}, opts, { mur: true })); } finally { dernierMur = dernier; dernier = page; }
  }
  window.PhareBranchements = { vue, mur, modele, calculerPannes, calculerBoucles };
})();
