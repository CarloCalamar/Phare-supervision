/* (lot 171, 27/11/2026) L'ASSISTANT DE PREMIER DÉMARRAGE — sa demande : « lors de la 1re installation, avant de pouvoir se
   connecter, Phare qui demande les infos de base ? communauté SNMP, sous-réseaux, switchs, routeur, VLAN… » ; maquette A
   choisie (étapes à gauche, comme les Réglages). Tant que le serveur dit « necessaire », une couche plein écran recouvre
   la page : le CODE d'installation (affiché dans la console de Phare seulement), puis les étapes, puis « Terminer » —
   Phare enregistre (moteur/Installation.ps1), redémarre et lance son premier relevé.
   Et (« si la télé change d'IP, je peux le régler depuis l'interface web ? ») Réglages › Télé : les adresses des télés.
   (ADRIA, 23/12) Et les ronds qu'elles affichent. */
(() => {
  const el = (t, c, txt) => { const e = document.createElement(t); if (c) e.className = c; if (txt != null) e.textContent = txt; return e; };
  const api = async (url, corps) => {
    const r = await fetch(url, corps === undefined ? { cache: 'no-store' } : { method: 'POST', body: JSON.stringify(corps), headers: { 'Content-Type': 'application/json' } });
    let j = null; try { j = await r.json(); } catch { j = null; }
    return { ok: r.ok, code: r.status, j: j || {} };
  };
  const ipOk = (s) => /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.test(String(s || '').trim()) && String(s).trim().split('.').every(n => +n <= 255);
  const cidrOk = (s) => { const p = String(s || '').trim().split('/'); return p.length === 2 && ipOk(p[0]) && /^\d{1,2}$/.test(p[1]) && +p[1] >= 8 && +p[1] <= 32; };

  /* ---------------------------------------------------------------- l'assistant */
  const ETAPES = ['Code d’installation', 'Organisation et réseaux', 'SNMP et agents', 'Annuaire et connexion', 'Conventions du réseau', 'Télé', 'Premier relevé'];
  const TYPES = [['site', 'Site'], ['serveurs', 'Serveurs'], ['datacenter', 'Datacenter'], ['vpn', 'VPN'], ['dmz', 'DMZ']];
  const TYPES_EQ = [['switch', 'Switch'], ['routeur', 'Routeur'], ['parefeu', 'Pare-feu'], ['borne', 'Borne Wi-Fi'], ['onduleur', 'Onduleur']];
  const d = {
    organisation: { nom: '', sigle: '' }, sites: [], prendreAnnuaire: false, dns: [],
    snmp: { communautes: [''] }, agent: { motDePasse: '', port: 12489 },
    annuaire: { domaine: '', serveurs: '', compte: '', motDePasse: '', groupe: '', connexion: false, lectureProtegee: true, teste: false },
    conventions: { routeur: '', physiques: '', switchDebut: '', switchFin: '', equipements: [], siteModele: '', telReseau: '', telAutocom: '', vlanSite: '1', vlanWifi: '', vlanVoix: '100', vlanUsagers: '', zonesServeurs: null },
    tele: { adresses: '', lieu: '' }
  };
  let det = null, etape = 0, ouvert = false, couche = null, essaiSnmpIp = '';

  // les champs : un libellé, une saisie liée à d, une aide
  function champ(lib, valeur, poser, o = {}) {
    const w = el('label', 'as-champ' + (o.court ? ' court' : ''));
    w.append(el('span', 'as-lib', lib));
    const i = el('input', 'as-in'); i.type = o.type || 'text'; i.value = valeur == null ? '' : valeur; if (o.ph) i.placeholder = o.ph;
    i.autocomplete = 'off'; i.spellcheck = false;
    i.oninput = () => poser(i.value);
    w.append(i);
    if (o.oeil) { const b = el('button', 'as-oeil', '👁'); b.type = 'button'; b.title = 'Afficher'; b.onclick = () => { i.type = i.type === 'password' ? 'text' : 'password'; }; w.append(b); }
    if (o.aide) w.append(el('span', 'as-aide', o.aide));
    return w;
  }
  const case_ = (lib, coche, poser, aide) => {
    const w = el('label', 'as-case'); const c = el('input'); c.type = 'checkbox'; c.checked = !!coche; c.onchange = () => poser(c.checked);
    w.append(c, el('span', null, lib)); if (aide) w.append(el('small', 'as-aide', aide)); return w;
  };
  const choix = (lib, actif, faire) => { const b = el('button', 'as-choix' + (actif ? ' on' : ''), lib); b.type = 'button'; b.onclick = faire; return b; };
  const note = (t, genre) => el('p', 'as-note' + (genre ? ' ' + genre : ''), t);

  // le modèle des sites : « a.b.{n}.0/24 » quand tous les réseaux /24 partagent leurs deux premiers octets
  function modeleSites() {
    const l = d.sites.filter(s => cidrOk(s.cidr) && s.cidr.endsWith('/24')).map(s => s.cidr.split('.'));
    if (!l.length || !l.every(p => p[0] === l[0][0] && p[1] === l[0][1])) return '';
    return l[0][0] + '.' + l[0][1] + '.{n}.0/24';
  }

  function construire() {
    couche = el('div', 'as-couche'); couche.setAttribute('role', 'dialog'); couche.setAttribute('aria-modal', 'true'); couche.setAttribute('aria-label', 'Premier démarrage de Phare');
    const cadre = el('div', 'as-cadre');
    const rail = el('nav', 'as-rail'); rail.setAttribute('aria-label', 'Étapes');
    const logo = el('div', 'as-logo'); logo.append(el('i'), el('b', null, 'Phare')); rail.append(logo, el('p', 'as-mini', 'Premier démarrage'));
    const ol = el('ol', 'as-pas'); rail.append(ol);
    const corps = el('section', 'as-corps'); corps.tabIndex = -1;
    const pied = el('div', 'as-pied');
    cadre.append(rail, el('div', 'as-droite')); cadre.lastChild.append(corps, pied);
    couche.append(cadre);
    document.body.append(couche);
    if (document.querySelector('.appli')) document.querySelector('.appli').inert = true;
    document.documentElement.classList.add('as-ouvert');
    rendre();
  }

  function rendre() {
    const ol = couche.querySelector('.as-pas'), corps = couche.querySelector('.as-corps'), pied = couche.querySelector('.as-pied');
    ol.textContent = ''; corps.textContent = ''; pied.textContent = '';
    ETAPES.forEach((t, i) => {
      const li = el('li', i < etape ? 'fait' : (i === etape ? 'ici' : ''));
      const b = el('button', null); b.type = 'button'; b.disabled = !ouvert || i === 0;
      b.append(el('b', null, i < etape ? '✓' : String(i + 1)), el('span', null, t));
      if (i === etape) b.setAttribute('aria-current', 'step');
      b.onclick = () => { etape = i; rendre(); };
      li.append(b); ol.append(li);
    });
    [etapeCode, etapeReseaux, etapeSnmp, etapeAnnuaire, etapeConventions, etapeTele, etapeFin][etape](corps, pied);
    corps.focus({ preventScroll: true });
  }
  function boutons(pied, o = {}) {
    if (o.plusTard !== false && etape > 0 && etape < ETAPES.length - 1) { const p = el('button', 'as-plus', 'Je ne sais pas, plus tard'); p.type = 'button'; p.onclick = () => { etape++; rendre(); }; pied.append(p); }
    else pied.append(el('span'));
    const d2 = el('div', 'as-btns');
    if (etape > 1) { const r = el('button', 'as-b', '← Retour'); r.type = 'button'; r.onclick = () => { etape--; rendre(); }; d2.append(r); }
    if (o.suivant !== false) { const s = el('button', 'as-b p', o.libelle || ('Suivant : ' + ETAPES[etape + 1] + ' →')); s.type = 'button'; s.onclick = o.action || (() => { etape++; rendre(); }); d2.append(s); }
    pied.append(d2);
    return d2;
  }
  const titre = (c, t, chap) => { c.append(el('h2', null, t)); if (chap) c.append(el('p', 'as-chap', chap)); };

  // 0. le code d'installation
  function etapeCode(c, pied) {
    titre(c, 'Bienvenue dans Phare', 'Phare n’est pas encore configuré. Pour que personne d’autre ne le règle à votre place, saisissez le code d’installation affiché au démarrage, dans ses journaux :');
    c.append(el('pre', 'as-pre', 'docker compose logs phare\n  …\n  Code d’installation : XXXX-XXXX'));
    const i = el('input', 'as-in as-code'); i.placeholder = 'XXXX-XXXX'; i.maxLength = 12; i.autocomplete = 'off'; i.spellcheck = false;
    const msg = el('p', 'as-note'); msg.setAttribute('role', 'status');
    c.append(i, msg, note('Sans Docker, le code est affiché dans la fenêtre PowerShell de Phare. Il ne vaut que jusqu’à la fin de l’assistant ; un redémarrage en tire un nouveau.'));
    const valider = async () => {
      msg.textContent = 'Vérification…'; msg.className = 'as-note';
      const r = await api('/api/installation/code', { code: i.value });
      if (r.ok && r.j.ok) { ouvert = true; det = r.j.detection || null; preremplir(); etape = 1; rendre(); }
      else { msg.textContent = r.j.erreur || 'Code refusé'; msg.className = 'as-note mauvais'; i.select(); }
    };
    i.onkeydown = (e) => { if (e.key === 'Enter') valider(); };
    boutons(pied, { libelle: 'Commencer →', action: valider, plusTard: false });
    setTimeout(() => i.focus(), 50);
  }

  function preremplir() {
    if (!det) return;
    if (!d.sites.length) for (const a of det.adresses || []) if (cidrOk(a.cidr)) d.sites.push({ nom: 'Réseau du serveur', cidr: a.cidr, type: 'serveurs', batiment: '' });
    if (!d.dns.length) d.dns = [...(det.dns || [])];
    if (!d.annuaire.domaine && det.domaine) d.annuaire.domaine = det.domaine;
    if (!d.annuaire.serveurs && (det.dns || []).length) d.annuaire.serveurs = det.dns.join(', ');
    essaiSnmpIp = (det.passerelles || [])[0] || '';
  }
  function boiteDetection(c) {
    if (!det) return;
    const b = el('div', 'as-det'); b.append(el('span', 'as-det-i', '🔎'));
    const t = el('span'); const a = (det.adresses || [])[0];
    t.append(document.createTextNode('Détecté : ce serveur est en '), el('strong', null, a ? a.ip + '/' + a.prefixe : '?'));
    if ((det.passerelles || []).length) t.append(document.createTextNode(', passerelle '), el('strong', null, det.passerelles.join(', ')));
    if ((det.dns || []).length) t.append(document.createTextNode(', DNS '), el('strong', null, det.dns.join(', ')));
    if (det.domaine) t.append(document.createTextNode(', domaine '), el('strong', null, det.domaine));
    b.append(t, el('span', 'as-puce', 'repris')); c.append(b);
  }

  // 1. organisation et réseaux
  function etapeReseaux(c, pied) {
    titre(c, 'Organisation et réseaux', 'Un site par réseau : Phare relève ceux-là. Il en proposera d’autres ensuite, quand il verra des adresses ailleurs. Des réseaux qui portent le même nom de bâtiment sont réunis sur la carte.');
    const g = el('div', 'as-grille2');
    g.append(champ('Nom de l’organisation', d.organisation.nom, v => { d.organisation.nom = v; }, { ph: 'ex. Entreprise Exemple' }),
      champ('Sigle', d.organisation.sigle, v => { d.organisation.sigle = v; }, { ph: 'ex. EX', court: true }));
    c.append(g); boiteDetection(c);
    const t = el('div', 'as-table'); const ent = el('div', 'as-ligne as-ent'); ['Nom du site', 'Réseau', 'Type', 'Bâtiment (facultatif)', ''].forEach(x => ent.append(el('span', null, x))); t.append(ent);
    const dessinerLignes = () => {
      t.querySelectorAll('.as-ligne:not(.as-ent)').forEach(x => x.remove());
      d.sites.forEach((s, i) => {
        const l = el('div', 'as-ligne');
        const nom = el('input', 'as-in'); nom.value = s.nom; nom.placeholder = 'Nom du site'; nom.oninput = () => { s.nom = nom.value; };
        const cidr = el('input', 'as-in mono'); cidr.value = s.cidr; cidr.placeholder = 'ex. 192.168.10.0/24'; cidr.oninput = () => { s.cidr = cidr.value.trim(); cidr.classList.toggle('mauvais', !!s.cidr && !cidrOk(s.cidr)); };
        const ty = el('select', 'as-in'); for (const [v, lib] of TYPES) { const o = el('option', null, lib); o.value = v; ty.append(o); } ty.value = s.type; ty.onchange = () => { s.type = ty.value; };
        const bat = el('input', 'as-in'); bat.value = s.batiment || ''; bat.placeholder = '—'; bat.oninput = () => { s.batiment = bat.value; };
        const x = el('button', 'as-x', '✕'); x.type = 'button'; x.title = 'Retirer ce réseau'; x.onclick = () => { d.sites.splice(i, 1); dessinerLignes(); };
        l.append(nom, cidr, ty, bat, x); t.append(l);
      });
    };
    dessinerLignes(); c.append(t);
    const aj = el('button', 'as-lien', '+ Ajouter un réseau'); aj.type = 'button'; aj.onclick = () => { d.sites.push({ nom: '', cidr: '', type: 'site', batiment: '' }); dessinerLignes(); t.querySelector('.as-ligne:last-child input').focus(); };
    c.append(aj, case_('Relever aussi les sous-réseaux déclarés dans l’Active Directory', d.prendreAnnuaire, v => { d.prendreAnnuaire = v; }, 'à régler à l’étape « Annuaire et connexion »'));
    const msg = el('p', 'as-note mauvais'); c.append(msg);
    boutons(pied, { action: () => {
      if (!d.organisation.nom.trim()) { msg.textContent = 'Donnez au moins le nom de l’organisation.'; return; }
      const faux = d.sites.filter(s => s.cidr && !cidrOk(s.cidr)); if (faux.length) { msg.textContent = 'Réseau illisible : « ' + faux[0].cidr + ' » (attendu : 192.168.10.0/24).'; return; }
      d.sites = d.sites.filter(s => cidrOk(s.cidr));
      if (!d.sites.length && !d.prendreAnnuaire) { msg.textContent = 'Indiquez au moins un réseau, ou prenez ceux de l’Active Directory.'; return; }
      etape++; rendre();
    } });
  }

  // 2. SNMP et agents
  function etapeSnmp(c, pied) {
    titre(c, 'SNMP et agents', 'Les communautés SNMP font parler switchs, routeurs, onduleurs et imprimantes (lecture seule : Phare ne modifie jamais rien). Plusieurs sont possibles : chaque équipement retiendra celle qui lui répond.');
    const zl = el('div', 'as-liste');
    const dessiner = () => {
      zl.textContent = '';
      d.snmp.communautes.forEach((v, i) => {
        const l = el('div', 'as-ligne2');
        const w = champ('Communauté ' + (i + 1), v, x => { d.snmp.communautes[i] = x; }, { type: 'password', oeil: true });
        const x = el('button', 'as-x', '✕'); x.type = 'button'; x.title = 'Retirer'; x.onclick = () => { d.snmp.communautes.splice(i, 1); if (!d.snmp.communautes.length) d.snmp.communautes.push(''); dessiner(); };
        l.append(w, x); zl.append(l);
      });
    };
    dessiner(); c.append(zl);
    const aj = el('button', 'as-lien', '+ Une autre communauté'); aj.type = 'button'; aj.onclick = () => { d.snmp.communautes.push(''); dessiner(); };
    c.append(aj);
    // l'essai sur un équipement (la passerelle détectée, par défaut)
    const es = el('div', 'as-essai');
    const ipI = el('input', 'as-in mono'); ipI.value = essaiSnmpIp; ipI.placeholder = 'adresse d’un switch ou du routeur'; ipI.oninput = () => { essaiSnmpIp = ipI.value.trim(); };
    const bE = el('button', 'as-b', 'Essayer'); bE.type = 'button';
    const res = el('div', 'as-res'); res.setAttribute('role', 'status');
    bE.onclick = async () => {
      const cs = d.snmp.communautes.filter(Boolean);
      if (!ipOk(essaiSnmpIp)) { res.textContent = 'Indiquez l’adresse d’un équipement (la passerelle, un switch…).'; return; }
      if (!cs.length) { res.textContent = 'Saisissez d’abord une communauté.'; return; }
      res.textContent = 'Essai en cours…';
      const r = await api('/api/installation/essai-snmp', { ip: essaiSnmpIp, communautes: cs });
      res.textContent = '';
      if (!r.ok) { res.textContent = r.j.erreur || 'Essai impossible'; return; }
      for (const x of r.j.resultats || []) {
        const p = el('p', x.repond ? 'bon' : 'mauvais');
        p.textContent = 'Communauté ' + x.rang + ' : ' + (x.repond ? 'répond — ' + (x.description || '').slice(0, 160) : 'pas de réponse (communauté refusée, équipement sans SNMP, ou adresse de Phare non autorisée sur l’équipement)');
        res.append(p);
      }
    };
    es.append(el('span', 'as-lib', 'Essayer sur'), ipI, bE); c.append(es, res);
    c.append(el('h3', 'as-h3', 'Agents NSClient++ (serveurs Windows)'));
    const g = el('div', 'as-grille2');
    g.append(champ('Mot de passe des agents', d.agent.motDePasse, v => { d.agent.motDePasse = v; }, { type: 'password', oeil: true, aide: 'celui que vous donnerez au kit outils/nsclient' }),
      champ('Port', d.agent.port, v => { d.agent.port = v; }, { court: true, ph: '12489' }));
    c.append(g, note('Tout se modifie ensuite dans Réglages › Accès aux équipements.'));
    boutons(pied);
  }

  // 3. annuaire et connexion
  function etapeAnnuaire(c, pied) {
    titre(c, 'Annuaire et connexion', 'L’Active Directory, en LDAPS (port 636) : les exploitants se connectent avec leur compte du domaine, et Phare peut y lire les sous-réseaux des sites.');
    const a = d.annuaire, g = el('div', 'as-grille2');
    g.append(champ('Domaine', a.domaine, v => { a.domaine = v; a.teste = false; }, { ph: 'ex. entreprise.local' }),
      champ('Contrôleurs de domaine', a.serveurs, v => { a.serveurs = v; a.teste = false; }, { ph: 'ex. 192.168.1.10, 192.168.1.11', aide: 'nltest /dclist:<domaine> les liste' }),
      champ('Compte de service', a.compte, v => { a.compte = v; a.teste = false; }, { ph: 'ex. svc-phare (un simple utilisateur suffit)' }),
      champ('Son mot de passe', a.motDePasse, v => { a.motDePasse = v; a.teste = false; }, { type: 'password', oeil: true }),
      champ('Groupe des exploitants', a.groupe, v => { a.groupe = v; a.teste = false; }, { ph: 'ex. Phare-Exploitants', aide: 'vide : tout compte du domaine' }));
    c.append(g);
    c.append(el('h3', 'as-h3', 'Essayer avec votre compte'));
    const g2 = el('div', 'as-grille2'); let u = '', p = '';
    g2.append(champ('Votre identifiant', '', v => { u = v; }), champ('Votre mot de passe', '', v => { p = v; }, { type: 'password' }));
    const bE = el('button', 'as-b', 'Essayer la connexion'); bE.type = 'button';
    const res = el('p', 'as-note'); res.setAttribute('role', 'status');
    const caseC = el('div');
    const dessinerCases = () => {
      caseC.textContent = '';
      const cc = case_('Exiger la connexion par l’annuaire', a.connexion, v => { if (v && !a.teste) { res.textContent = 'Essayez d’abord la connexion avec votre compte : sinon, personne ne pourrait plus entrer.'; res.className = 'as-note mauvais'; dessinerCases(); return; } a.connexion = v; dessinerCases(); });
      if (!a.teste) cc.querySelector('input').checked = false;
      caseC.append(cc);
      if (a.connexion) caseC.append(case_('Sans connexion, ne rien montrer (sauf aux télés autorisées)', a.lectureProtegee, v => { a.lectureProtegee = v; }));
    };
    bE.onclick = async () => {
      res.textContent = 'Essai en cours…'; res.className = 'as-note';
      const r = await api('/api/installation/essai-annuaire', { domaine: a.domaine, serveurs: a.serveurs, compte: a.compte, motDePasse: a.motDePasse, groupe: a.groupe, utilisateur: u, motDePasseUtilisateur: p });
      a.teste = !!(r.ok && r.j.ok);
      res.textContent = a.teste ? 'Connexion réussie : ' + (r.j.nom || u) + '. Vous pourrez vous connecter après l’assistant.' : 'Échec : ' + (r.j.motif || r.j.erreur || 'annuaire injoignable');
      // (lot 203) le compte de service, essayé dans la foulée : c'est lui qui lit l'annuaire après l'assistant
      const sv = r.j && r.j.service;
      if (sv) res.textContent += sv.ok ? ' Compte de service accepté.' : ' Attention, compte de service refusé : ' + (sv.motif || 'raison inconnue') + '.';
      res.className = 'as-note ' + (a.teste && (!sv || sv.ok) ? 'bon' : 'mauvais');
      dessinerCases();
    };
    c.append(g2, bE, res, caseC);
    dessinerCases();
    boutons(pied);
  }

  // 4. les conventions du réseau (le profil réseau)
  function etapeConventions(c, pied) {
    titre(c, 'Les conventions de votre réseau', 'Si votre parc suit des règles d’adressage, Phare s’en sert pour reconnaître routeurs, switchs et téléphonie. Rien n’est obligatoire : sans règle, il devine par le SNMP, les noms et les fabricants.');
    const cv = d.conventions, gw = ((det && det.passerelles) || [])[0];
    if (!cv.siteModele) cv.siteModele = modeleSites();
    if (cv.zonesServeurs === null) cv.zonesServeurs = d.sites.filter(s => s.type === 'serveurs').map(s => s.cidr);
    const grille = el('div', 'as-conv');
    const q = (lib, ...contenu) => { const b = el('div', 'as-q'); b.append(el('span', 'as-lib', lib)); const r = el('div', 'as-rep'); r.append(...contenu); b.append(r); grille.append(b); return b; };
    const petit = (v, poser, ph, cls) => { const i = el('input', 'as-in ' + (cls || 'nb')); i.value = v == null ? '' : v; if (ph) i.placeholder = ph; i.oninput = () => poser(i.value.trim()); return i; };
    const qR = q('Le routeur d’un site est toujours en…', document.createTextNode('.'), petit(cv.routeur, v => { cv.routeur = v; }, 'ex. 254'));
    if (gw) qR.lastChild.append(choix('la passerelle le dit : .' + gw.split('.')[3], false, () => { cv.routeur = gw.split('.')[3]; rendre(); }));
    q('Ses adresses physiques (VRRP)', petit(cv.physiques, v => { cv.physiques = v; }, 'ex. 252, 253', 'moyen'));
    q('Les switchs sont en…', document.createTextNode('.'), petit(cv.switchDebut, v => { cv.switchDebut = v; }, 'début'), document.createTextNode(' à .'), petit(cv.switchFin, v => { cv.switchFin = v; }, 'fin'));
    // les équipements connus
    const eqs = el('div', 'as-eqs');
    const dessinerEq = () => {
      eqs.textContent = '';
      cv.equipements.forEach((e, i) => {
        const l = el('div', 'as-eq');
        const ip = petit(e.ip, v => { e.ip = v; }, 'adresse', 'moyen mono');
        const ty = el('select', 'as-in'); for (const [v, lib] of TYPES_EQ) { const o = el('option', null, lib); o.value = v; ty.append(o); } ty.value = e.type; ty.onchange = () => { e.type = ty.value; };
        const nom = petit(e.nom, v => { e.nom = v; }, 'nom (facultatif)', 'moyen');
        const x = el('button', 'as-x', '✕'); x.type = 'button'; x.onclick = () => { cv.equipements.splice(i, 1); dessinerEq(); };
        l.append(ip, ty, nom, x); eqs.append(l);
      });
      const aj = el('button', 'as-lien', '+ un équipement'); aj.type = 'button'; aj.onclick = () => { cv.equipements.push({ ip: '', type: 'switch', nom: '' }); dessinerEq(); };
      eqs.append(aj);
    };
    dessinerEq();
    q('Switchs et routeurs que vous connaissez', eqs).classList.add('large');
    const qT = q('Téléphonie d’un site', petit(cv.telReseau, v => { cv.telReseau = v; }, 'ex. 172.20.{n}.0/24', 'moyen mono'), document.createTextNode(' autocom '), petit(cv.telAutocom, v => { cv.telAutocom = v; }, 'ex. 172.20.{n}.1', 'moyen mono'));
    qT.append(el('small', 'as-aide', cv.siteModele ? '{n} = le numéro du site, lu dans son réseau (' + cv.siteModele + ')' : 'il faut des réseaux de sites en /24 pour cette règle'));
    q('VLAN habituels d’un site', document.createTextNode('réseau '), petit(cv.vlanSite, v => { cv.vlanSite = v; }), document.createTextNode(' Wi-Fi '), petit(cv.vlanWifi, v => { cv.vlanWifi = v; }), document.createTextNode(' voix '), petit(cv.vlanVoix, v => { cv.vlanVoix = v; }), document.createTextNode(' usagers '), petit(cv.vlanUsagers, v => { cv.vlanUsagers = v; }, '—')).classList.add('large');
    const zs = el('div', 'as-rep');
    for (const s of d.sites) {
      const on = cv.zonesServeurs.includes(s.cidr);
      zs.append(choix(s.cidr, on, () => { cv.zonesServeurs = on ? cv.zonesServeurs.filter(x => x !== s.cidr) : [...cv.zonesServeurs, s.cidr]; rendre(); }));
    }
    zs.append(choix('Partout', !cv.zonesServeurs.length, () => { cv.zonesServeurs = []; rendre(); }));
    q('Où sont les serveurs', zs);
    c.append(grille, note('« Je ne sais pas » laisse ces règles vides. Tout se modifie ensuite dans donnees/profil-reseau.json (modèle : profil-reseau.exemple.json).'));
    boutons(pied);
  }

  // 5. la télé
  function etapeTele(c, pied) {
    titre(c, 'Télé', 'Une télé ou un écran de mur affiche Phare en plein écran, sans compte, en lecture seule, depuis son adresse. Si elle change d’adresse, elle se règle ensuite dans Réglages › Télé.');
    const g = el('div', 'as-grille2');
    g.append(champ('Adresse(s) de la télé', d.tele.adresses, v => { d.tele.adresses = v; }, { ph: 'ex. 192.168.1.50', aide: 'une réservation DHCP évite qu’elle change' }),
      champ('Où est-elle ?', d.tele.lieu, v => { d.tele.lieu = v; }, { ph: 'ex. l’accueil, la DG', aide: 'cité si Phare ne lui répond plus : « l’accueil est peut-être coupé du réseau »' }));
    c.append(g, note('Sur la télé : ouvrez Phare puis « Mode télé », ou l’adresse de Phare suivie de « ?tele=1 ».'));
    boutons(pied);
  }

  // 6. le récapitulatif, et « Terminer »
  function etapeFin(c, pied) {
    titre(c, 'Premier relevé', 'Phare enregistre vos réglages, redémarre, puis relève tout de suite vos réseaux : la carte se remplit au fil des minutes.');
    const ul = el('ul', 'as-recap');
    const li = (t, v, vide) => { const x = el('li', vide ? 'vide' : ''); x.append(el('b', null, t), el('span', null, v)); ul.append(x); };
    li('Organisation', d.organisation.nom + (d.organisation.sigle ? ' (' + d.organisation.sigle + ')' : ''));
    li('Réseaux', d.sites.map(s => s.nom + ' ' + s.cidr + (s.batiment ? ' · ' + s.batiment : '')).join(' ; ') + (d.prendreAnnuaire ? ' + ceux de l’AD' : ''), !d.sites.length && !d.prendreAnnuaire);
    const nc = d.snmp.communautes.filter(Boolean).length;
    li('SNMP', nc ? nc + ' communauté' + (nc > 1 ? 's' : '') : 'aucune : à régler ensuite', !nc);
    li('Agents', d.agent.motDePasse ? 'mot de passe réglé, port ' + (d.agent.port || 12489) : 'aucun mot de passe : à régler ensuite', !d.agent.motDePasse);
    li('Annuaire', d.annuaire.domaine ? d.annuaire.domaine + (d.annuaire.connexion ? ' — connexion exigée' : ' — sans connexion exigée') : 'non réglé', !d.annuaire.domaine);
    const cv = d.conventions;
    li('Conventions', [cv.routeur ? 'routeur .' + cv.routeur : '', cv.switchDebut ? 'switchs .' + cv.switchDebut + '–.' + (cv.switchFin || cv.switchDebut) : '', cv.equipements.filter(e => ipOk(e.ip)).length ? cv.equipements.filter(e => ipOk(e.ip)).length + ' équipement(s) connus' : '', cv.telReseau ? 'téléphonie ' + cv.telReseau : ''].filter(Boolean).join(' · ') || 'aucune : Phare devinera', !cv.routeur && !cv.switchDebut);
    li('Télé', d.tele.adresses ? d.tele.adresses + (d.tele.lieu ? ' (' + d.tele.lieu + ')' : '') : 'aucune', !d.tele.adresses);
    c.append(ul);
    if (d.annuaire.connexion) c.append(note('Après le redémarrage, connectez-vous avec votre compte du domaine.', 'bon'));
    const msg = el('p', 'as-note'); msg.setAttribute('role', 'status'); c.append(msg);
    const b = boutons(pied, { libelle: 'Terminer et lancer le premier relevé', action: async () => {
      b.querySelectorAll('button').forEach(x => { x.disabled = true; });
      msg.textContent = 'Enregistrement…'; msg.className = 'as-note';
      const corps = JSON.parse(JSON.stringify(d));
      corps.conventions.siteModele = cv.siteModele; corps.conventions.equipements = cv.equipements.filter(e => ipOk(e.ip));
      const r = await api('/api/installation/terminer', corps);
      if (!r.ok || !r.j.ok) { msg.textContent = r.j.erreur || 'Enregistrement impossible'; msg.className = 'as-note mauvais'; b.querySelectorAll('button').forEach(x => { x.disabled = false; }); return; }
      attendreRedemarrage(c, pied);
    } });
  }
  function attendreRedemarrage(c, pied) {
    c.textContent = ''; pied.textContent = '';
    titre(c, 'Phare redémarre avec vos réglages…', 'Le premier relevé commence dès son retour, dans une à deux minutes. Cette page se recharge d’elle-même.');
    const s = el('div', 'as-attente'); c.append(s);
    const t0 = Date.now();
    const sonder = async () => {
      try { const r = await api('/api/installation'); if (r.ok && r.j.necessaire === false) { location.href = '/'; return; } } catch { /* il redémarre */ }
      if (Date.now() - t0 > 240000) { c.append(note('Phare tarde à revenir : vérifiez « docker compose ps » et « docker compose logs phare ».', 'mauvais')); return; }
      setTimeout(sonder, 2500);
    };
    setTimeout(sonder, 4000);
  }

  async function verifier() {
    let r = null; try { r = await api('/api/installation'); } catch { return; }
    if (!r || !r.ok || !r.j.necessaire) return;
    ouvert = !!r.j.ouvert; det = r.j.detection || null;
    if (ouvert) { preremplir(); etape = 1; }
    construire();
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', verifier); else verifier();

  /* ---------------------------------------------------------------- Réglages › Télé */
  async function rendreTeleAcces() {
    const box = document.getElementById('teleAcces'); if (!box) return;
    const r = await api('/api/tele-acces');
    box.textContent = '';
    lireRondsTele(r);
    if (!r.ok) { box.append(el('p', 'maint-aide', r.code === 401 ? 'Connectez-vous pour régler les télés.' : 'Réglage indisponible.')); return; }
    const j = r.j, adresses = [].concat(j.adresses || []), conf = [].concat(j.depuisConfig || []);
    if (!j.protegee) box.append(el('p', 'tl-ac-note', 'La lecture n’est pas protégée : tout le monde voit Phare sans se connecter, les télés comprises. Ce réglage ne sert que si la connexion est exigée pour lire.'));
    const enregistrer = async (l) => { const p = await api('/api/tele-acces', { adresses: l }); if (!p.ok) alert(p.j.erreur || 'Réglage refusé'); rendreTeleAcces(); };
    const ul = el('ul', 'tl-ac-liste');
    for (const a of conf) { const li = el('li'); li.append(el('span', 'mono', a), el('small', null, 'dans config.json')); ul.append(li); }
    for (const a of adresses) {
      const li = el('li'); const x = el('button', 'lien-txt', 'Retirer'); x.type = 'button'; x.onclick = () => enregistrer(adresses.filter(y => y !== a));
      const vu = [].concat(j.vues || []).find(v => v.ip === a);
      li.append(el('span', 'mono', a), el('small', null, vu ? 'vue le ' + new Date(vu.le).toLocaleString('fr-FR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }) : 'pas encore vue'), x); ul.append(li);
    }
    if (!conf.length && !adresses.length) ul.append(el('li', 'maint-aide', 'Aucune télé autorisée.'));
    box.append(ul);
    const f = el('form', 'tl-ac-ajout'); const i = el('input'); i.type = 'text'; i.placeholder = 'adresse de la télé, ex. 10.10.108.55'; i.autocomplete = 'off';
    const b = el('button', 'btn-secondaire', 'Autoriser'); b.type = 'submit';
    f.onsubmit = (e) => { e.preventDefault(); const v = i.value.trim(); if (!ipOk(v)) { i.setCustomValidity('Une adresse IPv4, ex. 10.10.108.55'); i.reportValidity(); return; } enregistrer([...adresses, v]); };
    i.oninput = () => i.setCustomValidity('');
    f.append(i, b); box.append(f);
    const dem = [].concat(j.demandes || []).filter(x => !adresses.includes(x.ip) && !conf.includes(x.ip));
    if (dem.length) {
      box.append(el('h4', 'tl-ac-h', 'Télés qui ont demandé l’accès (24 h)'));
      const ud = el('ul', 'tl-ac-liste');
      for (const x of dem) {
        const li = el('li'); const a = el('button', 'btn-secondaire', 'Autoriser'); a.type = 'button'; a.onclick = () => enregistrer([...adresses, x.ip]);
        li.append(el('span', 'mono', x.ip), el('small', null, 'tombée sur l’écran de connexion le ' + new Date(x.le).toLocaleString('fr-FR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' })), a); ud.append(li);
      }
      box.append(ud);
    }
    if (typeof rgEtat === 'function') rgEtat('tele', dem.length ? dem.length + ' demande' + (dem.length > 1 ? 's' : '') + ' d’accès' : (adresses.length + conf.length) + ' autorisée' + (adresses.length + conf.length > 1 ? 's' : ''), dem.length ? 'alerte' : '');   // eslint-disable-line no-undef
  }
  /* (ADRIA, 23/12, « dans les réglages de la télé, faudrait qu'on puisse choisir les petits ronds qu'on souhaite voir apparaître, si je
     veux rajouter ou enlever les switchs par exemple ») les ronds affichés, dans l'ordre — ✕ retire, ⠿ déplace (à la souris, ou aux
     flèches gauche et droite), comme sur l'accueil —, et dessous tout ce qui peut en être un : un clic l'ajoute ou le retire. Sans
     choix, la télé montre ceux d'avant ; le premier geste part de ceux-là. */
  let choixRonds = null, fileRonds = Promise.resolve(), attenteRonds = 0;   // choixRonds : null, pas encore lu ; [], choix automatique
  const ronds = () => (window.PhareAccueil && window.PhareAccueil.rondsTele) || null;
  const etatMur = () => { const e = typeof dernierEtat !== 'undefined' ? dernierEtat : null; return e && window.PhareTele && window.PhareTele.pourLeMur ? window.PhareTele.pourLeMur(e) : e; };   // eslint-disable-line no-undef
  function lireRondsTele(r) {
    const bloc = document.getElementById('teleRondsBloc'); if (!bloc) return;
    bloc.hidden = !r.ok || !Array.isArray(r.j.ronds) || !ronds();   // (pas connecté, ou un serveur d'avant : rien à régler)
    if (bloc.hidden || attenteRonds) return;
    choixRonds = r.j.ronds;
    dessinerPaysageTele(r.j.paysage);
    // (relu toutes les minutes : pas pendant qu'on s'en sert, le clavier perdrait sa place)
    if (!bloc.contains(document.activeElement) && !bloc.querySelector('.re-glisse')) dessinerRondsTele();
  }
  // (ADRIA, 23/12) le paysage de la télé : un clic l'enregistre, elle suit au prochain état
  function dessinerPaysageTele(actuel, message, etatMsg) {
    const bloc = document.getElementById('telePaysageBloc'), box = document.getElementById('telePaysage'); if (!box) return;
    bloc.hidden = !actuel; if (!actuel) return;
    const avait = box.contains(document.activeElement) ? document.activeElement.dataset.paysage : '';
    const g = el('div', 'tl-pg'); g.setAttribute('role', 'group'); g.setAttribute('aria-labelledby', 'telePaysageTitre');
    for (const [cle, nom, aide] of [['littoral', 'Littoral', 'dessiné, en aplats'], ['panorama', 'Panorama', 'une image par moment']]) {
      const b = el('button', 'tl-rd-puce'), la = cle === actuel; b.type = 'button'; b.dataset.paysage = cle; b.setAttribute('aria-pressed', String(la));
      const signe = el('i', null, la ? '✓' : ''); signe.setAttribute('aria-hidden', 'true'); b.append(signe, el('span', null, nom), el('small', null, aide));
      b.onclick = async () => {
        if (la) return;
        dessinerPaysageTele(cle, 'Enregistrement…');
        const p = await api('/api/tele-acces', { paysage: cle }).catch(() => ({ ok: false, j: {} }));
        if (p.ok && p.j.paysage) dessinerPaysageTele(p.j.paysage, '✓ Enregistré : la télé suit dans quelques secondes.', 'ok');
        else dessinerPaysageTele(actuel, p.code === 401 ? 'Connectez-vous pour régler les télés.' : (p.j.erreur || 'Phare n’a pas enregistré ce changement.'), 'critique');
      };
      g.append(b);
    }
    const msg = el('span', 'tl-rd-msg', message || ''); msg.setAttribute('role', 'status'); msg.dataset.etat = etatMsg || '';
    box.replaceChildren(g, msg);
    if (avait) { const b = box.querySelector('[data-paysage="' + avait + '"]'); if (b) b.focus({ preventScroll: true }); }
  }
  function listeRondsTele() {
    const R = ronds(), l = (choixRonds || []).filter(R.valide);
    if (l.length) return { auto: false, l };
    const a = window.PhareTele && window.PhareTele.rondsAuto ? window.PhareTele.rondsAuto(etatMur()) : [];
    return { auto: true, l: a.length ? a : ['sites', 'serveurs'] };
  }
  function reglerRondsTele(l, focus) {
    const avant = choixRonds; choixRonds = l; attenteRonds++;
    dessinerRondsTele(focus, 'Enregistrement…');
    fileRonds = fileRonds.then(() => api('/api/tele-acces', { ronds: l })).catch(() => ({ ok: false, j: {} })).then((p) => {
      attenteRonds--;
      if (attenteRonds) return;   // (d'autres gestes suivent : le dernier dira ce qu'il en est)
      if (p.ok && Array.isArray(p.j.ronds)) { choixRonds = p.j.ronds; if (choixRonds.join() !== l.join()) dessinerRondsTele(); direRonds(l.length ? '✓ Enregistré : la télé suit dans quelques secondes.' : '✓ La télé choisit de nouveau ses ronds.', 'ok'); }
      else { choixRonds = avant; dessinerRondsTele(null, p.code === 401 ? 'Connectez-vous pour régler les télés.' : (p.j.erreur || 'Phare n’a pas enregistré ce changement.'), 'critique'); }
    });
  }
  function direRonds(t, etat) { const m = document.querySelector('#teleRonds .tl-rd-msg'); if (m) { m.textContent = t || ''; m.dataset.etat = etat || ''; } }
  function dessinerRondsTele(focus, message, etatMsg) {
    const box = document.getElementById('teleRonds'), R = ronds(); if (!box || !R || !choixRonds) return;
    const { auto, l: liste } = listeRondsTele(), etat = etatMur() || {}, plein = liste.length >= R.max;
    const ch = document.getElementById('teleRondsCompte'); if (ch) ch.textContent = auto ? 'choix automatique' : liste.length + ' sur ' + R.max;
    const rang = el('div', 'tl-rd-rang'); rang.setAttribute('role', 'list'); rang.setAttribute('aria-label', 'Ronds affichés sur la télé, dans l’ordre');
    const cartes = liste.map((cle) => {
      const c = el('div', 'tl-rd'), src = R.carte(cle, etat), a = src && src.querySelector('.bi-anneau'); c.setAttribute('role', 'listitem'); c.dataset.rond = cle;
      if (a && a.querySelector('svg')) { const k = a.cloneNode(true); k.removeAttribute('id'); k.classList.add('tl-rd-rond'); k.setAttribute('aria-hidden', 'true'); c.append(k); c.dataset.etat = src.dataset.etat || ''; }
      else c.append(el('span', 'tl-rd-rond tl-rd-vide', '—'));
      const mots = a && a.querySelector('svg') && src.querySelector('.be-court');
      c.append(el('strong', null, R.nom(cle)), el('small', null, mots ? mots.textContent : 'rien à montrer'));
      return c;
    });
    cartes.forEach((c, i) => {
      const cle = liste[i], nom = R.nom(cle);
      const p = el('button', 'tl-rd-poignee', '⠿'); p.type = 'button'; p.title = 'Glisser pour déplacer'; p.setAttribute('aria-label', 'Déplacer « ' + nom + ' » : flèches gauche et droite, ou glisser');
      p.onkeydown = (ev) => { const j = ev.key === 'ArrowLeft' ? i - 1 : (ev.key === 'ArrowRight' ? i + 1 : -1); if (j < 0 || j >= liste.length) return; ev.preventDefault(); const l = liste.slice(); l.splice(j, 0, l.splice(i, 1)[0]); reglerRondsTele(l, { cle, quoi: '.tl-rd-poignee' }); };
      p.onpointerdown = (ev) => R.glisser(ev, c, i, liste, cartes, (l, k) => reglerRondsTele(l, { cle: k, quoi: '.tl-rd-poignee' }));
      const x = el('button', 'tl-rd-x', '✕'); x.type = 'button'; x.disabled = liste.length < 2; x.title = x.disabled ? 'Il en faut au moins un' : 'Retirer ce rond'; x.setAttribute('aria-label', 'Retirer « ' + nom + ' »');
      x.onclick = () => reglerRondsTele(liste.filter(k => k !== cle), { cle: liste[i + 1] || liste[i - 1], quoi: '.tl-rd-x' });
      c.append(p, x);
    });
    rang.append(...cartes);
    const suite = el('p', 'tl-rd-suite'), msg = el('span', 'tl-rd-msg', message || (auto ? 'Ce sont ceux que la télé choisit toute seule.' : '')); msg.setAttribute('role', 'status'); msg.dataset.etat = etatMsg || '';
    suite.append(msg);
    if (!auto) { const b = el('button', 'lien-txt', 'Revenir au choix automatique'); b.type = 'button'; b.onclick = () => reglerRondsTele([], { quoi: '.tl-rd-puce' }); suite.append(b); }
    const cat = el('div', 'tl-rd-cat'); cat.append(el('h4', 'tl-ac-h', 'Ajouter ou retirer'));
    let groupe = null, boite = null;
    for (const it of R.catalogue(etat)) {
      if (it.groupe !== groupe) { groupe = it.groupe; boite = el('div', 'tl-rd-puces'); boite.setAttribute('role', 'group'); boite.setAttribute('aria-label', groupe); cat.append(el('p', 'tl-rd-g', groupe), boite); }
      const la = liste.includes(it.cle), b = el('button', 'tl-rd-puce'); b.type = 'button'; b.dataset.rond = it.cle; b.setAttribute('aria-pressed', String(la));
      const signe = el('i', null, la ? '✓' : '+'); signe.setAttribute('aria-hidden', 'true'); b.append(signe, el('span', null, it.nom)); if (it.detail) b.append(el('small', null, it.detail));
      b.disabled = la ? liste.length < 2 : plein; b.title = !b.disabled ? (la ? 'Retirer de la télé' : 'Ajouter sur la télé') : (la ? 'Il en faut au moins un' : R.max + ' ronds au plus : retirez-en un d’abord');
      b.onclick = () => reglerRondsTele(la ? liste.filter(k => k !== it.cle) : liste.concat(it.cle), { cle: it.cle, quoi: '.tl-rd-puce' });
      boite.append(b);
    }
    const haut = box.querySelector('.tl-rd-rang') ? box.querySelector('.tl-rd-rang').scrollLeft : 0;
    box.replaceChildren(rang, suite, cat); rang.scrollLeft = haut;
    if (focus) {   // le clavier revient où il était
      const k = focus.cle ? '[data-rond="' + CSS.escape(focus.cle) + '"]' : '', c = box.querySelector(focus.quoi === '.tl-rd-puce' ? '.tl-rd-puce' + k : '.tl-rd' + k + ' ' + focus.quoi);
      if (c && !c.disabled) c.focus({ preventScroll: true });
    }
  }
  document.addEventListener('click', (e) => { const b = e.target.closest && e.target.closest('.rg-item[data-rg="tele"]'); if (b) rendreTeleAcces(); });
  setTimeout(rendreTeleAcces, 1500);
  setInterval(() => { const p = document.getElementById('rgPage-tele'); if (p && !p.hidden && document.visibilityState === 'visible') rendreTeleAcces(); }, 60000);
})();
