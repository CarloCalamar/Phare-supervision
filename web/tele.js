/* Phare — mode télé (30/10/2026).

   Pour un grand écran au mur : l'essentiel sur une seule page, sans
   défilement, lisible de loin. Les deux bilans (sites, serveurs) et la liste
   « À traiter » à gauche, agrandis selon la taille de l'écran — les chiffres
   clés de l'accueil n'y sont plus (30/10), leur place est allée aux bilans ;
   la carte des sites à droite, cadrée sur tous les sites ; en haut, l'état
   général et une grande horloge. Thème sombre, plein écran, curseur masqué
   au repos.

   Rien n'est dupliqué : le mode télé EMPRUNTE les vrais éléments de l'accueil
   et de la carte (on les déplace dans son cadre, ils continuent d'être
   rafraîchis par leur propre code) et les rend à leur place en sortant.

   On y entre par le bouton « Mode télé » du menu, ou par l'adresse ?tele=1 —
   pour une télé qui ouvre Phare toute seule au démarrage. On en sort par
   Échap ou par le bouton qui apparaît quand la souris bouge. */
(function () {
  'use strict';
  const $t = (s) => document.querySelector(s);
  const btn = $t('#btnTele');
  if (!btn || !$t('#bilanSites')) return;

  const EMPRUNTS = [
    // (lot 79, « les conteneurs à droite, dans la même rubrique que Serveurs ») les sites en bandeau, puis une
    // rangée : Serveurs à gauche, Docker à droite (la rangée « .tl-rang » est créée à l'entrée, retirée à la sortie)
    ['#bilanSites', '.tl-bilans'], ['#bilanServeurs', '.tl-rang'], ['#bilanConteneurs', '.tl-rang'],
    ['#alertesUne', '.tl-alertes'], ['#cgCarte', '.tl-carte']
  ];
  const TXT_ETAT = { ok: 'Tout est opérationnel', alerte: 'Points de vigilance', critique: 'Incident en cours', inconnu: 'Connexion…' };
  const GLYPHE = { ok: '✓', alerte: '!', critique: '✕', inconnu: '…' };
  let actif = false, cadre = null, places = [], themeAvant = null, horloge = 0, calme = 0, recadrage = 0, aCadrer = false;

  function construire() {
    cadre = document.createElement('div');
    cadre.className = 'tele'; cadre.hidden = true;
    cadre.setAttribute('role', 'region'); cadre.setAttribute('aria-label', 'Phare en mode télé');
    // squelette fixe, sans aucune donnée : innerHTML sans risque
    cadre.innerHTML =
      '<header class="tl-tete">' +
      '  <div class="tl-marque"><span class="tl-logo"></span><div><strong>Phare</strong><span class="tl-org"></span></div></div>' +
      '  <div class="tl-centre">' +
      '    <div class="tl-etat" data-etat="inconnu"><span class="tl-g" aria-hidden="true">…</span><span class="tl-lib">Connexion…</span></div>' +
      '    <p class="tl-pourquoi" hidden></p>' +
      '  </div>' +
      '  <div class="tl-meteo" hidden></div>' +   // (lot 284) le temps à Quimper et le soleil, à côté de l'heure
      '  <div class="tl-heure"><span class="tl-date"></span><strong class="tl-horloge">--:--</strong></div>' +
      '  <div class="tl-boutons">' +
      '    <button type="button" class="tl-plein" title="Passer en plein écran">Plein écran</button>' +
      '    <button type="button" class="tl-theme"></button>' +
      '    <button type="button" class="tl-son"></button>' +
      '    <button type="button" class="tl-sortir" title="Quitter le mode télé (Échap)">Quitter le mode télé</button>' +
      '  </div>' +
      '</header>' +
      // « accueil » : les cartes empruntées gardent leur mise en page de l'accueil
      '<div class="tl-gauche"><div class="tl-zoom accueil">' +
      '  <div class="tl-bilans"></div><div class="tl-alertes"></div>' +
      '  <div class="tl-focus" aria-live="polite"></div>' +
      '</div><div class="tl-vpanne" aria-live="polite"></div></div>' +   // (lot 284) le visage « panne » : la panne en grand
      '<div class="tl-carte">' +
      '  <div class="tl-scene" hidden><span class="tl-scene-lib"></span><span class="tl-scene-pos"></span><i class="tl-scene-barre"></i></div>' +
      '</div>' +
      // (lot 284) le visage « calme » : le bandeau du littoral, le grand état et l'heure, les chiffres du parc, trois cartes, la frise du jour
      '<div class="tl-calme">' +
      '  <section class="tl-c-bande bj bj-s6" data-phase="jour"><div class="tl-c-decor bj-decor" aria-hidden="true"></div>' +
      '    <div class="tl-c-txt"><p class="tl-c-etat"><span class="tl-c-g" aria-hidden="true">✓</span><span class="tl-c-lib">Tout fonctionne</span></p>' +
      '      <div class="tl-c-notes" hidden></div>' +
      '      <div class="tl-c-ligne"><strong class="tl-c-heure">--:--</strong><div class="tl-c-droite"><p class="tl-c-date"></p><div class="tl-c-meteo"></div></div></div>' +
      '  </div></section>' +
      '  <div class="tl-c-tuiles"></div>' +
      '  <div class="tl-c-bas"><section class="tl-c-carte tl-c-atraiter"></section><section class="tl-c-carte tl-c-retablis"></section><section class="tl-c-carte tl-c-liaisons"></section></div>' +
      '  <section class="tl-c-frise"></section>' +
      '</div>' +
      // la nuit : l'horloge et l'état, rien d'autre
      '<div class="tl-nuit" aria-hidden="true"><div class="tl-nuit-bloc">' +
      '  <strong class="tl-nuit-heure">--:--</strong><span class="tl-nuit-date"></span>' +
      '  <span class="tl-nuit-etat"></span><span class="tl-nuit-alerte"></span>' +
      '</div></div>' +
      // une nouvelle version que la télé ne peut pas charger seule (plein écran pris au bouton) : le dire (16/11)
      '<button type="button" class="tl-maj" hidden title="Recharger la page (F5), puis un clic pour revenir en plein écran">↻ Mise à jour disponible — F5</button>' +
      // une panne mondiale annoncée par un éditeur : la grande fenêtre (13/11)
      '<div class="tl-panne" role="alert" hidden></div>' +
      // un serveur HS : la fenêtre qui le dit à tout l'écran (lot 82)
      '<div class="tl-hs" role="alert" hidden></div>' +
      // (lot 261) en alternance avec elle : le plan du bâtiment, plein écran, ce qui est tombé en rouge
      '<div class="tl-hs-plan" aria-hidden="true"><header class="tl-hp-tete"></header><div class="tl-hp-corps"></div></div>' +
      // (lot 267) un serveur dont le disque C: est presque plein : une petite fenêtre, dans le coin
      '<div class="tl-mini" role="status" hidden></div>' +
      // (lot 162) plus de nouvelles de Phare : la DG est peut-être coupée — par-dessus tout
      '<div class="tl-coupe" role="alert" hidden></div>' +
      // un nouvel incident : les quatre bords de l'écran clignotent
      '<div class="tl-signal" aria-hidden="true"><i></i><i></i><i></i><i></i></div>';
    const logo = $t('.rail .logo');
    if (logo) cadre.querySelector('.tl-logo').append(logo.cloneNode(true));
    cadre.querySelector('.tl-sortir').onclick = () => sortir();
    cadre.querySelector('.tl-theme').onclick = () => { choisirTheme(themeTele() === 'light' ? 'dark' : 'light'); };
    cadre.querySelector('.tl-plein').onclick = () => pleinEcran();
    cadre.querySelector('.tl-son').onclick = () => { reglerSon(!sonActif()); };
    cadre.querySelector('.tl-maj').onclick = () => location.reload();
    majBoutonSon();
    // le bouton « Plein écran » s'efface quand on y est déjà
    document.addEventListener('fullscreenchange', () => { const b = cadre.querySelector('.tl-plein'); if (b) b.hidden = !!document.fullscreenElement; });
    document.body.append(cadre);
    // la souris réveille le bouton de sortie et le pointeur ; trois secondes de calme les masquent
    // (et, la nuit, elle rallume l'écran pour cinq minutes)
    cadre.addEventListener('mousemove', () => {
      cadre.classList.remove('calme');
      clearTimeout(calme); calme = setTimeout(() => cadre.classList.add('calme'), 3000);
      if (cadre.dataset.nuit) reveiller();
    });
  }

  // agrandissement de la colonne de gauche : un écran de 1600 px de large vaut 1
  function majZoom() {
    if (!cadre) return;
    const z = Math.max(1, Math.min(2.6, Math.min(innerWidth / 1600, innerHeight / 900)));
    cadre.style.setProperty('--zt', z.toFixed(3));
  }

  /* Thème du mode télé : sombre par défaut (plus reposant au mur), clair au
     choix — bouton de l'en-tête, ou ?theme=clair dans l'adresse pour une télé
     sans souris. Le choix est retenu pour la prochaine fois. */
  function themeTele() {
    const p = new URLSearchParams(location.search).get('theme');
    if (p) return /^(clair|light)$/i.test(p) ? 'light' : 'dark';
    try { return localStorage.getItem('phare.tele.theme') === 'light' ? 'light' : 'dark'; } catch (e) { return 'dark'; }
  }
  function choisirTheme(t) {
    try { localStorage.setItem('phare.tele.theme', t); } catch (e) { /* navigation privée */ }
    try {   // l'adresse suit, pour qu'un rafraîchissement garde le choix
      const u = new URL(location.href);
      if (u.searchParams.has('theme')) { u.searchParams.set('theme', t === 'light' ? 'clair' : 'sombre'); history.replaceState(null, '', u.pathname + u.search + u.hash); }
    } catch (e) { /* adresse inchangée */ }
    appliquerTheme();
  }
  function appliquerTheme() {
    const t = themeTele();
    document.documentElement.setAttribute('data-theme', t);
    const b = cadre && cadre.querySelector('.tl-theme');
    if (b) { b.textContent = t === 'light' ? 'Thème sombre' : 'Thème clair'; b.title = 'Passer le mode télé en ' + (t === 'light' ? 'sombre' : 'clair'); }
    // le fond de carte se redessine dans les couleurs du thème
    if (window.PhareCarteGeo) window.PhareCarteGeo.redessiner();
    // (lot 284) et le paysage de l'écran calme (sa palette de nuit diffère d'un thème à l'autre)
    if (actif) { meteoSig = ''; majBande(true); majMeteoTete(visageEtat || etatCourant()); }
  }

  /* Pourquoi l'état est ce qu'il est, à côté du gros message : les alertes en
     attente de la gravité qui fait l'état, regroupées par cause, avec les
     machines touchées. « Certificat expiré : AD2, ad1 · Déconnecté du
     contrôleur UniFi : USW Flex 2.5G 5 (DIAZ) ». */
  /* (lot 78) l'alerte d'un conteneur Docker : « Conteneur « nextcloud-app » arrêté : Exited… » se lisait
     « …arrêté : Conteneur nextcloud-app » (le nom deux fois) ; elle se dit maintenant comme les autres
     causes — « Conteneur arrêté : nextcloud-app » — et se regroupe par cause. */
  const CAUSE_CONTENEUR = [[/^arrêté/, 'Conteneur arrêté'], [/^mort/, 'Conteneur mort'], [/^défaillant/, 'Conteneur défaillant'],
    [/^redémarre en boucle/, 'Conteneur qui redémarre en boucle'], [/^en pause/, 'Conteneur en pause'], [/^n'existe plus/, 'Conteneur disparu']];
  const estConteneur = (a) => /^infra-DOCKER/.test(String(a.type || ''));
  function conteneurDe(a) {
    if (!estConteneur(a)) return null;
    const raison = String(a.raison || '');
    if (a.type === 'infra-DOCKERliste') {
      const m = /conteneurs de (\S+)/.exec(raison);
      return { cause: /illisible/.test(raison) ? 'Liste des conteneurs illisible' : 'Liste des conteneurs non à jour', nom: m ? m[1] : 'SRV-Docker', liste: true };
    }
    const r = /^Conteneur « (.+?) » (.*)$/.exec(raison);
    if (!r) return null;
    const c = CAUSE_CONTENEUR.find(([re]) => re.test(r[2]));
    return { cause: c ? c[1] : 'Conteneur en défaut', nom: r[1], liste: false };
  }
  /* (lot 284) L'en-tête dit la vérité : rouge pour une panne (ce qui ouvre la grande fenêtre, prise en charge ou non), vert
     sinon, avec ce qui reste à traiter dessous — deux avis PHP critiques faisaient « Incident en cours » des semaines durant. */
  function majTete(etat) {
    if (!cadre || !etat) return;
    // plus de nouvelles du serveur depuis une minute : la télé le dit, au lieu
    // de montrer un état figé comme s'il était frais
    const perdu = !!cadre.dataset.perdu;
    let g = 'inconnu', lib = perdu ? 'Connexion perdue' : TXT_ETAT.inconnu, l1 = '', l2 = perdu ? 'Données de ' + heureDe(dernierRecu) + ' : Phare ne répond plus à la télé' : '';
    if (!perdu && ['ok', 'alerte', 'critique'].includes(etat.global)) {
      const v = lireVisage(etat);
      if (v.pannes.length) {
        const d = direPanne(v.pannes[0]), n = v.pannes.length - 1;
        g = 'critique'; lib = 'Panne en cours';
        l1 = d.nom + (n ? ' et ' + n + ' ' + selon(n, 'autre', 'autres') : '');
        l2 = [d.site, depuisCourt(v.pannes[0].a.depuis)].filter(Boolean).join(' · ');
      } else {
        const n = v.aTraiter.length, crit = v.aTraiter.filter(a => a.gravite === 'critique').length, note = notesCalme(v)[0];
        g = 'ok'; lib = v.muets.length ? 'L’essentiel fonctionne' : 'Tout fonctionne';
        l2 = note ? note.t : (n ? n + ' à traiter' + (crit ? ', dont ' + crit + ' ' + selon(crit, 'critique', 'critiques') : ', sans urgence') : 'Rien à traiter');
      }
    }
    const e = cadre.querySelector('.tl-etat');
    e.dataset.etat = g;
    e.querySelector('.tl-g').textContent = GLYPHE[g] || '…';
    e.querySelector('.tl-lib').textContent = lib;
    const p = cadre.querySelector('.tl-pourquoi');
    p.hidden = !(l1 || l2); p.dataset.etat = g; p.classList.toggle('tl-deux', !!l1);
    if (l1) p.replaceChildren(noeud('b', null, l1), noeud('span', null, l2)); else p.textContent = l2;
    const org = etat.organisation && etat.organisation.nom;
    cadre.querySelector('.tl-org').textContent = org || '';
    majMeteoTete(etat);
  }
  // l'horloge : le DOM ne change qu'à la minute (la date, qu'au changement de
  // jour) — le formatage de chaque seconde coûtait sans rien montrer de neuf
  let derniereMinute = -1, dernierJour = -1;
  function majHorloge() {
    if (!cadre) return;
    majPerte();
    const d = new Date(), mn = d.getHours() * 60 + d.getMinutes();
    if (mn === derniereMinute) return;
    derniereMinute = mn;
    const hm = String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0');
    cadre.querySelector('.tl-horloge').textContent = hm;
    cadre.querySelector('.tl-nuit-heure').textContent = hm;
    cadre.querySelector('.tl-c-heure').textContent = hm;   // (lot 284) l'écran calme
    if (d.getDate() !== dernierJour) {
      dernierJour = d.getDate();
      const j = d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
      const jj = j.charAt(0).toUpperCase() + j.slice(1);
      cadre.querySelector('.tl-date').textContent = jj; cadre.querySelector('.tl-nuit-date').textContent = jj; cadre.querySelector('.tl-c-date').textContent = jj;
    }
    majNuit(d); majChrono();
    // (lot 284) l'écran calme glisse de quelques pixels, le paysage suit l'heure, la frise avance
    deriverCalme(d); majBande(false); if (visageEtat) majVisages(visageEtat);
  }

  /* ---- au mur, l'actualité seule (03/11) : un système hors support, un
     certificat expiré depuis des jours ne sont pas des incidents. Le serveur
     les marque « de fond » (a.fond) ; la télé les retire de l'état qu'elle
     affiche — en-tête, bilans, « À traiter », carte, visite, signal —, ils
     restent dans l'application (Conformité, onglet Alertes). */
  // les compteurs et l'état global d'un mur dont la liste d'alertes a changé
  function recompter(etat, alertes) {
    const vives = alertes.filter(a => !a.acquitte && !a.silence);
    const crit = vives.filter(a => a.gravite === 'critique').length, al = vives.filter(a => a.gravite === 'alerte').length;
    const g = ['ok', 'alerte', 'critique'].includes(etat.global) ? (crit ? 'critique' : (al ? 'alerte' : 'ok')) : etat.global;
    return Object.assign({}, etat, { alertes, global: g,
      compteurs: Object.assign({}, etat.compteurs, { critique: crit, alerte: al, acquittees: alertes.length - vives.length, total: alertes.length }) });
  }
  const murs = new WeakMap();   // (un état n'est lu qu'une fois : l'application, l'en-tête et la visite le demandent tour à tour)
  function pourLeMur(etat) {
    if (!etat || !Array.isArray(etat.alertes)) return etat;
    if (murs.has(etat)) return murs.get(etat);
    let e = etat.alertes.some(a => a.fond) ? recompter(etat, etat.alertes.filter(a => !a.fond)) : etat;
    // (lot 286, « quand c'est une alerte critique, le point du site en rouge sur la carte ») ce que la télé appelle une panne est
    // critique au mur, même quand Phare la classe « à surveiller » : la boucle de SW0110 (22/12) disait « Panne en cours » en tête,
    // mais son site restait orange sur la carte. (Pas un conteneur : il n'a pas de site, et « redémarre en boucle » se dit à part.)
    const hausse = new Set(lireVisage(e).pannes.filter(x => x.genre !== 'conteneur' && x.a && x.a.gravite !== 'critique').map(x => x.a));
    if (hausse.size) e = recompter(e, e.alertes.map(a => (hausse.has(a) ? Object.assign({}, a, { gravite: 'critique', graviteDePhare: a.gravite }) : a)));
    murs.set(etat, e); murs.set(e, e);
    return e;
  }

  /* ---- la télé qui ne reçoit plus rien (03/11) : au-delà d'une minute sans
     état frais (serveur arrêté, réseau), l'en-tête dit « Connexion perdue » et
     l'heure des dernières données. Le serveur, de son côté, alerte quand la
     télé ne lit plus Phare. */
  let dernierRecu = 0;   // (l'heure s'écrit par heureDe(), plus bas, avec le point du matin)
  function majPerte() {
    if (!cadre || !dernierRecu) return;
    const perdu = Date.now() - dernierRecu > 60000;
    if (perdu && cadre.dataset.perdu) sonderCoupure();   // (lot 162) toutes les 15 s tant que ça dure : la cause peut changer
    if (perdu === !!cadre.dataset.perdu) return;
    if (perdu) cadre.dataset.perdu = '1'; else delete cadre.dataset.perdu;
    majTete(pourLeMur(etatCourant()));   // (lot 284 : l'état du mur, comme partout ailleurs)
    if (perdu && cadre.dataset.nuit) {
      const e = cadre.querySelector('.tl-nuit-etat'); e.dataset.etat = 'inconnu';
      e.textContent = '… Connexion perdue depuis ' + heureDe(dernierRecu);
    }
    majCoupure(perdu);
  }

  /* ---- (lot 162, « si à la DG on est coupé, avec un switch défaillant ou autre, la télé qui est à la DG ne verrait pas
     l'info ; une pop-up "DG potentiellement coupée, check routeur / switch" ») Plus d'état frais depuis une minute : la
     grande fenêtre, PAR-DESSUS TOUT (l'écran derrière est figé sur des données qui ne disent plus rien de juste), avec un
     diagnostic. La télé interroge /api/sante toutes les 15 s : si le serveur web répond 502 / 503, le réseau passe et c'est
     Phare qui est arrêté ; s'il ne répond plus du tout, le chemin est coupé — la DG (son switch, son routeur) ou le serveur
     lui-même. Elle s'efface au premier état reçu (window.PhareAccueil.rendre, plus bas). */
  let coupeSonde = 0, coupeCause = '', coupeSig = '';
  async function sonderCoupure() {
    if (!cadre || !cadre.dataset.perdu || (coupeSonde && Date.now() - coupeSonde < 15000)) return;
    coupeSonde = Date.now();
    const ctl = new AbortController(), t = setTimeout(() => ctl.abort(), 6000);
    let cause = 'reseau';
    try { const r = await fetch('/api/sante', { cache: 'no-store', signal: ctl.signal }); cause = r.status >= 500 ? 'phare' : 'lent'; } catch (e) { cause = 'reseau'; }
    clearTimeout(t);
    if (cause !== coupeCause) { coupeCause = cause; montrerCoupure(); }
  }
  function majCoupure(perdu) {
    const f = cadre && cadre.querySelector('.tl-coupe'); if (!f) return;
    if (!perdu) { if (!f.hidden) { f.hidden = true; f.textContent = ''; } coupeCause = ''; coupeSig = ''; coupeSonde = 0; return; }
    montrerCoupure(); sonderCoupure();
  }
  // (lot 170) les noms du parc viennent du profil réseau (« noms » de donnees/profil-reseau.json : lieu de la télé, serveur
  // de Phare, outil de mise à jour des conteneurs) — gardés du dernier état reçu ; à la FMT : la DG, SRV-Docker, Castor
  function textesCoupure() {
    const e = etatCourant() || {}, nm = (e.reseau && e.reseau.noms) || {};
    const lieu = String(nm.lieuTele || 'ce site'), Lieu = lieu.charAt(0).toUpperCase() + lieu.slice(1);
    const fem = /^(la |une )/i.test(lieu) ? 'e' : '';
    const srv = nm.serveurPhare ? 'le serveur ' + nm.serveurPhare + ' (Phare)' : 'le serveur de Phare';
    const conteneur = 'Le conteneur « phare »' + (nm.serveurPhare ? ' sur ' + nm.serveurPhare : '') + ' : ' + (nm.outilConteneurs ? nm.outilConteneurs + ', ou ' : '') + 'sudo docker ps';
    return {
      // (avant la première réponse de la sonde, on suppose le réseau : c'est le cas qui demande d'aller voir)
      reseau: { nom: Lieu + ' est peut-être coupé' + fem + ' du réseau', etat: 'Le serveur ne répond plus du tout à cette télé.',
        voir: ['Le switch et le routeur de ' + lieu + ' : voyants, alimentation', 'Un poste de ' + lieu + ' a-t-il encore le réseau et Internet ?', 'Si oui : ' + srv + ' ou le lien ' + (nm.serveurPhare ? 'vers le datacenter' : 'qui y mène')] },
      phare: { nom: 'Phare est arrêté', etat: 'Le réseau passe (le serveur web répond), mais Phare ne répond plus.',
        voir: [conteneur, 'Il redémarre peut-être (mise à jour) : une à deux minutes'] },
      lent: { nom: 'Phare ne donne plus de nouvelles', etat: 'Le serveur répond, mais l’état n’arrive plus à la télé.',
        voir: ['Phare est peut-être surchargé ou en train de redémarrer', conteneur] }
    };
  }
  function montrerCoupure() {
    const f = cadre && cadre.querySelector('.tl-coupe'); if (!f || !cadre.dataset.perdu) return;
    const COUPURES = textesCoupure(), c = COUPURES[coupeCause] || COUPURES.reseau, sig = (coupeCause || 'reseau') + '|' + dernierRecu;
    if (sig === coupeSig && !f.hidden) return;
    coupeSig = sig;
    const n = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
    const boite = n('div', 'tl-p-boite'), corps = n('div', 'tl-p-corps');
    const sur = n('p', 'tl-p-sur'); sur.append(n('span', 'tl-p-g', '⚠'), n('span', null, 'Phare ne répond plus à la télé'));
    corps.append(n('h2', 'tl-p-nom', c.nom), n('p', 'tl-p-etat', c.etat));
    const q = n('p', 'tl-p-quand'), d = n('span', 'tl-p-depuis', 'Plus de nouvelles ' + texteDepuis(dernierRecu));
    d.dataset.debut = dernierRecu; d.dataset.avant = 'Plus de nouvelles '; q.append(d); corps.append(q);
    const ul = n('ul', 'tl-c-voir'); ul.setAttribute('aria-label', 'À vérifier');
    for (const v of c.voir) ul.append(n('li', null, v));
    corps.append(n('p', 'tl-c-titre', 'À vérifier'), ul);
    corps.append(n('p', 'tl-p-pasnous', 'L’écran derrière est figé sur les données de ' + heureDe(dernierRecu) + ' : il ne dit plus rien de juste. Cette fenêtre s’efface d’elle-même dès que Phare répond.'));
    boite.append(sur, corps);
    f.textContent = ''; f.append(boite); f.hidden = false;
  }

  /* ---- après un déploiement (03/11) : la télé se recharge seule quand les
     fichiers de l'interface changent (etat.versionWeb) — avant, il fallait F5
     ou redémarrer le mini PC. Seule exception : une fenêtre ordinaire passée
     en plein écran par le bouton — le navigateur en sortirait au rechargement
     et exigerait un geste pour y revenir. En kiosque (--kiosk) ou en F11, la
     fenêtre est déjà plein écran au chargement : elle le reste. */
  const fenetrePleine = (() => { try { return innerHeight >= screen.height - 2 && innerWidth >= screen.width - 2; } catch (e) { return false; } })();
  let versionVue = null, rechargement = 0;
  function verifierVersion(etat) {
    const v = etat && etat.versionWeb;
    if (!v) return;
    if (versionVue === null) { versionVue = v; return; }
    const maj = cadre && cadre.querySelector('.tl-maj');
    if (v === versionVue || rechargement) return;
    // (16/11, « un bandeau mise à jour disponible, F5 ») : là où la télé ne se recharge pas seule, elle
    // le dit — une languette en haut de l'écran, qu'un clic ou F5 exauce ; sortie du plein écran, elle
    // se recharge d'elle-même au prochain état
    if (document.fullscreenElement && !fenetrePleine) { if (maj) maj.hidden = false; return; }
    if (maj) maj.hidden = true;
    // quinze secondes : le temps que tous les fichiers du déploiement soient en place
    rechargement = setTimeout(() => location.reload(), 15000);
  }
  const etatCourant = () => { try { return typeof dernierEtat !== 'undefined' ? dernierEtat : null; } catch (e) { return null; } };   // eslint-disable-line no-undef

  function entrer(pleinEcran) {
    if (actif) return;
    if (!cadre) construire();
    actif = true;
    // l'accueil reste la vue de dessous : ses données continuent d'arriver
    if (typeof basculerVue === 'function') basculerVue('ensemble');   // eslint-disable-line no-undef
    places = [];
    for (const [sel, dest] of EMPRUNTS) {
      const el = $t(sel); if (!el) continue;
      if (dest === '.tl-rang' && !cadre.querySelector('.tl-rang')) { const rg = document.createElement('div'); rg.className = 'tl-rang'; cadre.querySelector('.tl-bilans').append(rg); }
      places.push({ el, parent: el.parentNode, suivant: el.nextSibling });
      cadre.querySelector(dest).append(el);
    }
    // le thème du mode télé (sombre par défaut, clair au choix) ; celui de
    // l'application revient en sortant
    const racine = document.documentElement;
    themeAvant = racine.getAttribute('data-theme');
    appliquerTheme();
    racine.classList.add('mode-tele');
    cadre.hidden = false;
    // (lot 114) l'état relu tout de suite : les lignes d'alerte du mur (celles d'avant, lisibles de loin) remplacent
    // aussitôt celles de l'accueil (lot 112), sans attendre le prochain battement (5 s)
    if (typeof battement === 'function') battement();   // eslint-disable-line no-undef
    const etat = pourLeMur(etatCourant());
    majZoom(); majHorloge(); majTete(etat);
    horloge = setInterval(majHorloge, 1000);
    tic = 0; defil = setInterval(defilerAlertes, 1000);
    if (window.PhareCarteGeo && etat) window.PhareCarteGeo.rendre(etat);
    // la carte prend sa nouvelle taille, puis se cadre sur tous les sites ; et
    // toutes les dix minutes, au cas où quelqu'un l'aurait déplacée
    setTimeout(() => { if (actif && window.PhareCarteGeo && sceneCourante().type === 'ensemble') window.PhareCarteGeo.toutVoir(false); }, 700);
    aCadrer = true;   // et encore après le premier état reçu (entrée par ?tele=1, avant toute donnée)
    recadrage = setInterval(() => { if (window.PhareCarteGeo && sceneCourante().type === 'ensemble') window.PhareCarteGeo.toutVoir(false); }, 600000);
    // la visite : vue d'ensemble d'abord ; un clic sur un site ouvre son plan
    scenes = [ENSEMBLE]; rang = 0; choisie = null; cadre.dataset.scene = 'ensemble';
    if (window.PhareCarteGeo) window.PhareCarteGeo.surClic = (sites) => choisirSite(sites);
    if (etat) majVisite(etat);
    cadre.classList.add('calme');
    if (pleinEcran) pleinEcran_(); else armerPleinEcran();
    marquerAdresse(true);
  }
  // (nom distinct : le paramètre `pleinEcran` d'entrer() masquerait la fonction)
  function pleinEcran_() { if (document.documentElement.requestFullscreen && !document.fullscreenElement) document.documentElement.requestFullscreen().catch(() => {}); }
  function pleinEcran() { pleinEcran_(); }
  /* Un navigateur n'accorde le plein écran qu'après un geste (un clic, une
     touche) : entré par l'adresse (?tele=1), sans geste, il le refusait — on
     le demande donc au premier geste venu (02/11). Le raccourci de démarrage
     du mini PC en --kiosk, lui, l'ouvre plein écran d'emblée. */
  function armerPleinEcran() {
    if (document.fullscreenElement || !document.documentElement.requestFullscreen) return;
    const geste = (ev) => {
      document.removeEventListener('pointerdown', geste, true);
      document.removeEventListener('keydown', geste, true);
      if (!actif) return;
      pleinEcran_();
      // (lot 83, 16/11 : un rechargement de la télé fermait la fenêtre « serveur HS » — le clic qui ne sert qu'à repasser en plein
      // écran tombait aussi sur elle, qui couvre l'écran et se ferme au clic) : ce premier clic n'atteint que le plein écran
      if (ev && ev.type === 'pointerdown') {
        const avale = (c) => { c.stopPropagation(); c.preventDefault(); document.removeEventListener('click', avale, true); };
        document.addEventListener('click', avale, true);
        setTimeout(() => document.removeEventListener('click', avale, true), 1000);
      }
    };
    document.addEventListener('pointerdown', geste, true);
    document.addEventListener('keydown', geste, true);
  }

  /* Le mini PC de la télé (lecture libre, sans connexion) : l'affichage télé
     SEUL, sans « Quitter » ni Échap — le reste de Phare demande une connexion,
     et le serveur ne sert à cette adresse que ce que la télé affiche (02/11). */
  let kiosque = false;
  function passerKiosque() {
    kiosque = true;
    if (!actif) entrer(false);
    const q = cadre && cadre.querySelector('.tl-sortir');
    if (q) q.hidden = true;
  }

  function sortir() {
    if (!actif || kiosque) return;
    actif = false;
    clearInterval(horloge); clearInterval(recadrage); clearTimeout(calme); clearTimeout(minuteur); clearInterval(barreT); clearInterval(defil);
    const la = listeAlertes(); if (la) { la.scrollTop = 0; delete la.dataset.fondu; la.classList.remove('tl-a-retour'); }
    if (window.PhareCarteGeo) { window.PhareCarteGeo.surClic = null; window.PhareCarteGeo.viser([]); }
    delete cadre.dataset.scene; delete cadre.dataset.nuit; delete cadre.dataset.perdu; dernierRecu = 0;
    cadre.classList.remove('tl-bascule-carte', 'tl-bascule-gauche', 'tl-pause');
    vivesAvant = null; derniereMinute = -1; dernierJour = -1;
    // (lot 284) les deux visages repartent de zéro à la prochaine entrée
    delete cadre.dataset.visage; for (const k of Object.keys(sigs)) delete sigs[k]; bandeCle = ''; visageEtat = null; meteoSig = '';
    retours.pret = false; retours.connus.clear(); retours.liste = [];
    const cm = cadre.querySelector('.tl-calme'); if (cm) cm.style.transform = '';
    clearTimeout(panneMinuteur); panneMinuteur = 0; panneSig = '';
    const fp = cadre.querySelector('.tl-panne'); if (fp) { fp.hidden = true; fp.textContent = ''; }
    clearTimeout(hsMinuteur); hsMinuteur = 0; hsSig = ''; clearInterval(hsPages); hsPages = 0;
    const fh = cadre.querySelector('.tl-hs'); if (fh) { fh.hidden = true; fh.textContent = ''; }
    arreterTour();   // (lot 261)
    const fd = cadre.querySelector('.tl-mini'); if (fd) { fd.hidden = true; fd.textContent = ''; } clearTimeout(mini.minuteur); mini.sig = '';   // (lot 267)
    const fc = cadre.querySelector('.tl-coupe'); if (fc) { fc.hidden = true; fc.textContent = ''; }   // (lot 162)
    for (const p of places.reverse()) {
      if (p.suivant && p.suivant.parentNode === p.parent) p.parent.insertBefore(p.el, p.suivant);
      else p.parent.append(p.el);
    }
    places = [];
    const rangee = cadre.querySelector('.tl-rang'); if (rangee) rangee.remove();   // (lot 79) la rangée Serveurs | Docker, vide une fois les cartes rendues
    const racine = document.documentElement;
    racine.classList.remove('mode-tele');
    if (themeAvant) racine.setAttribute('data-theme', themeAvant); else racine.removeAttribute('data-theme');
    cadre.hidden = true;
    // (lot 114) et en sortant, l'accueil reprend tout de suite ses lignes (avec leur bouton « Prendre en charge »)
    if (typeof battement === 'function') battement();   // eslint-disable-line no-undef
    if (document.fullscreenElement && document.exitFullscreen) document.exitFullscreen().catch(() => {});
    marquerAdresse(false);
    // les emprunts ont changé de taille : la carte et l'accueil se recalent
    if (window.PhareCarteGeo) window.PhareCarteGeo.redessiner();
    btn.focus({ preventScroll: true });
  }

  // ?tele=1 dans l'adresse : un rafraîchissement de la télé y revient tout seul
  function marquerAdresse(on) {
    try {
      const u = new URL(location.href);
      if (on) u.searchParams.set('tele', '1'); else u.searchParams.delete('tele');
      history.replaceState(null, '', u.pathname + (u.search ? u.search : '') + u.hash);
    } catch (e) { /* adresse inchangée */ }
  }

  /* ---- la visite (02/11/2026) ---------------------------------------------
     La télé ne reste plus figée sur la vue d'ensemble. Des sites voisins en
     difficulté (« trois points orange vers Quimper ») : la carte les cadre
     exactement. Un équipement en défaut (un switch qui tombe) : son site de
     près à droite, et à gauche le PLAN du site, l'équipement entouré. Puis
     retour à l'ensemble. Un nouvel incident passe tout de suite à l'écran.
     Une épingle cliquée ouvre le plan de son site ; ← → changent de scène,
     Espace met la visite en pause. La vue d'ensemble dure dix minutes (sa
     demande) ; le matin, de 8 h à 10 h en semaine, une scène « Cette nuit ». */
  const DUREES = { ensemble: 600000, zone: 12000, focus: 25000, site: 45000, nuit: 30000, docker: 20000 };
  const ENSEMBLE = { cle: 'ensemble', type: 'ensemble', lib: 'Vue d’ensemble' };
  const dureeDe = (sc) => DUREES[sc.type];
  let scenes = [ENSEMBLE], rang = 0, minuteur = 0, enPause = false, choisie = null, montree = null;
  const sceneCourante = () => choisie || scenes[rang] || ENSEMBLE;
  const vivesTele = (etat) => (etat.alertes || []).filter(a => !a.acquitte && !a.silence);
  // (16/11, « au mur, un toner vide n'est pas un incident ») : l'alerte d'un consommable d'imprimante
  // reste dans « À traiter », mais n'a ni scène à elle dans la visite, ni signal à son arrivée
  const estConsommable = (a) => /^conso-/.test(String(a.type || ''));
  function siteDe(a, sites) {
    // par le nom du site, son sous-réseau, sinon l'adresse visée
    let s = sites.find(x => x.nom === a.cibleSite || x.cidr === a.cibleSite);
    if (!s && a.cible && window.PhareSite) s = sites.find(x => window.PhareSite.ipDans(a.cible, x.cidr));
    return s || null;
  }
  // le nom court d'une machine (sans le domaine) — une adresse IP reste entière
  const court = (n) => { n = String(n || ''); return (/^\d+(\.\d+){3}$/.test(n) || /\s/.test(n)) ? n : n.split('.')[0]; };
  const nomMachine = (a) => court(String(a.cibleNom || a.cible || '').split(' · ')[0]);
  // les réseaux du même bâtiment que ce site (le siège : trois VLAN, une adresse)
  const batimentDe = (s, sites) => (window.PhareSite && window.PhareSite.batiment) ? window.PhareSite.batiment(s, sites) : [s];
  /* (lot 287, « du coup cette vue plus en détail n'a pas trop d'utilité au final ») La carte d'ensemble ne montre plus que les
     sites en panne critique, en rouge (carte-geo.js) : elle dit déjà où. Le plan du site et le zoom sur son quartier (lot 286)
     sont retirés de la visite ; la vue d'ensemble reste, et le matin le résumé de la nuit (son choix du lot 286). Une épingle
     cliquée ouvre toujours le plan de son site (scène « site »). */
  function calculerScenes() {
    const res = [ENSEMBLE];
    // le matin, ce qui s'est passé pendant la nuit (ou le week-end)
    const d = new Date();
    if (fenetreMatin(d)) res.push({ cle: 'nuit', type: 'nuit', etat: 'ok', lib: d.getDay() === 1 ? 'Ce week-end' : 'Cette nuit' });
    return res;
  }
  // chaque état : la liste des scènes suit
  function majVisite(etat) {
    if (!actif) return;
    majVisages(etat);   // (lot 284) le visage d'abord : l'en-tête, la nuit et la visite le lisent
    surveillerNouveaux(etat); majEcranNuit(etat); majPanne(etat); majHs(etat); majMini(etat);
    const nv = calculerScenes(), cour = sceneCourante();
    scenes = nv;
    if (choisie) { majBandeau(); return; }
    if (cadre.dataset.nuit) { rang = Math.max(0, nv.findIndex(s => s.cle === cour.cle)); return; }   // la nuit, rien ne tourne
    const i = nv.findIndex(s => s.cle === cour.cle);
    if (i < 0) { jouer(0); return; }                     // la scène montrée n'a plus lieu d'être
    rang = i;
    if (!minuteur && nv.length > 1 && !enPause) programmer(dureeDe(cour));
    majBandeau();
  }
  function programmer(duree) {
    clearTimeout(minuteur); minuteur = 0;
    if (enPause || (scenes.length < 2 && !choisie) || (cadre && cadre.dataset.nuit)) return;
    minuteur = setTimeout(() => { minuteur = 0; choisie = null; jouer(rang + 1); }, duree);
  }
  function jouer(i) {
    if (!actif || !cadre) return;
    rang = ((i % scenes.length) + scenes.length) % scenes.length;
    const sc = sceneCourante();
    programmer(dureeDe(sc));
    montrer(sc);
  }
  // une scène à l'écran : un fondu rapide de ce qui change, puis la carte se cadre
  let jeton = 0;
  async function montrer(sc) {
    const n = ++jeton, geo = window.PhareCarteGeo;
    const plan = sc.type === 'focus' || sc.type === 'site';
    // la colonne de gauche change avec un plan, ou avec le résumé de la nuit
    const aGauche = (x) => x && (x.type === 'focus' || x.type === 'site' || x.type === 'nuit' || x.type === 'docker');
    const gaucheChange = aGauche(sc) || aGauche(montree);
    cadre.classList.add('tl-bascule-carte'); if (gaucheChange) cadre.classList.add('tl-bascule-gauche');
    const pret = plan ? remplirFocus(sc) : (sc.type === 'nuit' ? remplirNuit(sc) : (sc.type === 'docker' ? remplirDocker(sc) : Promise.resolve()));
    await new Promise(r => setTimeout(r, 320));
    await pret;
    if (n !== jeton || !actif) return;
    montree = sc;
    cadre.dataset.scene = sc.type;
    replacerFrise();   // (lot 284)
    if (plan) cadrerFocus();   // (le plan vient d'être affiché : la colonne de l'équipement visé défile jusqu'à lui)
    if (geo) {
      // les épingles visées, puis un seul dessin : celui du cadrage (un
      // bâtiment : tous ses réseaux)
      if (plan) { const c = (sc.bat || [sc.site]).map(x => x.cidr); geo.viser(c, false); geo.cadrerSites(c, { zMax: 15 }); }
      else if (sc.type === 'zone') { geo.viser(sc.cidrs, false); geo.cadrerSites(sc.cidrs, { zMax: 15, marge: 220 }); }
      else { geo.viser(sc.cidrs || [], false); geo.toutVoir(false); }
    }
    majBandeau();
    cadre.classList.remove('tl-bascule-carte', 'tl-bascule-gauche');
  }
  // le plan d'un site, lu à part (/api/plan : la télé ne lit pas l'inventaire entier)
  const plans = new Map();
  async function lirePlan(cidr, age) {   // age : au plus vieux de… (30 s)
    const c = plans.get(cidr);
    if (c && Date.now() - c.t < (age || 30000)) return c.eqs;
    let eqs = null;
    try { const r = await fetch('/api/plan?cidr=' + encodeURIComponent(cidr), { cache: 'no-store' }); if (r.ok) eqs = await r.json(); } catch (e) { /* hors d'atteinte : l'ancien plan */ }
    if (Array.isArray(eqs) && window.PhareSite && window.PhareSite.normaliser) eqs.forEach(window.PhareSite.normaliser);
    if (!Array.isArray(eqs)) eqs = c ? c.eqs : [];
    plans.set(cidr, { t: Date.now(), eqs });
    return eqs;
  }
  async function remplirFocus(sc) {
    // un bâtiment : les machines de chacun de ses réseaux
    const bat = sc.bat && sc.bat.length > 1 ? sc.bat : [sc.site];
    const eqs = [].concat(...await Promise.all(bat.map(x => lirePlan(x.cidr))));
    const site = bat.length > 1 && window.PhareSite ? window.PhareSite.siteBatiment(bat) : sc.site;
    const box = cadre.querySelector('.tl-focus'), etat = etatCourant() || {};
    const t = document.createElement('header'); t.className = 'tl-f-tete';
    const h = document.createElement('h2'); h.textContent = site.nom;
    const ou = window.PhareAccueil && window.PhareAccueil.ouEst ? window.PhareAccueil.ouEst(sc.site) : null;
    const m = document.createElement('p');
    m.textContent = [bat.length > 1 ? bat.length + ' réseaux · ' + bat.map(x => x.cidr).join(' · ') : sc.site.cidr, sc.site.pole || '', ou && ou.exact ? '⌖ ' + ou.texte : ''].filter(Boolean).join(' · ');
    t.append(h, m);
    // depuis quand : un chrono qui avance (mis à jour à la minute avec l'horloge)
    const a = sc.alerte || (sc.ip ? vivesTele(etat).find(x => x.cible === sc.ip) : null);
    if (a && a.depuis && !isNaN(Date.parse(a.depuis))) {
      const c = document.createElement('p'); c.className = 'tl-f-depuis'; c.dataset.etat = a.gravite === 'critique' ? 'critique' : 'alerte';
      c.dataset.debut = String(Date.parse(a.depuis)); c.textContent = texteDepuis(+c.dataset.debut);
      t.append(c);
    }
    box.replaceChildren(t);
    if (!window.PhareSite) return;
    // les voisins LLDP des switchs lus : qui est branché sur qui
    const details = new Map();
    if (typeof lireDetailSwitch === 'function') {   // eslint-disable-line no-undef
      const sws = eqs.filter(x => x.type === 'Equipement reseau' && x.snmp && x.snmp.atteignable && !x.unifi);
      const ds = await Promise.all(sws.map(x => lireDetailSwitch(x.ip).catch(() => null)));   // eslint-disable-line no-undef
      sws.forEach((x, i) => { if (ds[i]) details.set(x.ip, ds[i]); });
    }
    const plan = window.PhareSite.construire(site, eqs, { interactif: false, tele: true, focus: sc.ip || null, alertes: etat.alertes || [], details, batiment: bat });
    box.append(plan);
    // un routeur en défaut (site coupé, liaison dégradée) : sa liaison sur 24 h
    const cible = sc.ip ? eqs.find(x => x.ip === sc.ip) : null;
    if (cible && cible.type === 'Routeur' && typeof lireHistorique === 'function' && typeof tracerCourbe === 'function') {   // eslint-disable-line no-undef
      const pts = await lireHistorique('ip=' + encodeURIComponent(cible.ip) + '&periode=jour');   // eslint-disable-line no-undef
      const serie = (col) => pts.filter(p => p[col] !== '' && p[col] != null).map(p => ({ t: +p[0], v: +p[col] }));
      const lat = serie(13), per = serie(15);
      if (lat.length || per.length) {
        // (13/11) Dans la colonne de droite, l'une sous l'autre, À CÔTÉ du réseau du site. Côte à côte
        // au-dessus du plan, elles le repoussaient sous l'écran : le routeur entouré ne se voyait plus.
        const bloc = document.createElement('div'); bloc.className = 'tl-liaison';
        const h = document.createElement('h3'); h.className = 'ps-h'; h.textContent = 'Liaison sur 24 h'; bloc.append(h);
        if (lat.length) bloc.append(tracerCourbe(lat, { titre: 'Latence', unite: ' ms', min: 0, max: null, periode: 'jour', hauteur: 96 }));   // eslint-disable-line no-undef
        if (per.length) bloc.append(tracerCourbe(per, { titre: 'Pertes de paquets', unite: ' %', min: 0, max: 100, seuilAlerte: 10, seuilCritique: 50, periode: 'jour', hauteur: 96 }));   // eslint-disable-line no-undef
        const eq = plan.querySelector('.ps-grille > .ps-equip'), ch = plan.querySelector('.ps-chiffres');
        if (eq) eq.prepend(bloc); else if (ch) ch.after(bloc); else plan.prepend(bloc);
      }
    }
  }
  /* (13/11) L'équipement en défaut doit se VOIR. Mesuré sur les incidents du jour (banc tele64) : la
     colonne de gauche (707 × 751) recevait de 881 à 4 467 px de plan, et l'équipement entouré — la
     raison d'être de la scène — tombait sous l'écran dans quatre scènes sur cinq. L'en-tête, le
     verdict et une ligne de chiffres restent en place ; dessous, le réseau et les équipements se
     partagent la hauteur qui reste, chacun dans sa colonne (tele.css), et celle qui porte l'équipement
     visé défile jusqu'à lui. Un dégradé, en haut ou en bas, dit que le plan continue. */
  function cadrerFocus() {
    const box = cadre && cadre.querySelector('.tl-focus');
    if (!box || !box.offsetParent) return;   // une scène sans plan
    for (const col of box.querySelectorAll('.ps-grille > .ps-reseau > .ps-chaine, .ps-grille > .ps-equip')) {
      col.scrollTop = 0; delete col.dataset.fondu;
      const trop = col.scrollHeight - col.clientHeight;
      if (trop < 4) continue;
      const cible = col.querySelector('.ps-focus');
      let haut = 0;
      if (cible) {
        // (la colonne est agrandie par transform : les rectangles se ramènent aux pixels de mise en page)
        const rc = col.getBoundingClientRect(), r = cible.getBoundingClientRect();
        const z = col.offsetHeight ? rc.height / col.offsetHeight : 1;
        const y = (r.top - rc.top) / z, h = r.height / z;
        // au milieu de la colonne s'il tient ; sinon son haut d'abord (30 px : la place de son anneau)
        haut = Math.max(0, Math.min(trop, Math.round(y - Math.max(30, (col.clientHeight - h) / 2))));
      }
      col.scrollTop = haut;
      col.dataset.fondu = haut > 2 && haut < trop - 2 ? 'deux' : (haut > 2 ? 'haut' : 'bas');
    }
  }
  // une épingle cliquée : le plan de son site (et de son bâtiment), quarante-cinq secondes
  function choisirSite(sites) {
    if (!actif || !sites || !sites.length) return false;
    const e = sites.slice().sort((a, b) => (b.etat === 'critique') - (a.etat === 'critique') || (b.etat !== 'ok') - (a.etat !== 'ok'))[0];
    const a = (e.alertes || [])[0];
    const etat = etatCourant() || {}, bat = batimentDe(e.site, (etat.inventaire && etat.inventaire.sites) || []);
    choisie = { cle: 'site:' + e.site.cidr, type: 'site', site: e.site, bat, ip: a ? a.cible : null, alerte: a || null, etat: e.etat,
      lib: bat.length > 1 && window.PhareSite ? window.PhareSite.nomBatiment(bat) : e.site.nom };
    programmer(DUREES.site);
    montrer(choisie);
    return true;
  }
  // le bandeau de la carte : quelle scène, où l'on en est, le temps qui reste
  function majBandeau() {
    if (!cadre) return;
    const b = cadre.querySelector('.tl-scene'), sc = sceneCourante();
    const visite = scenes.length > 1 || !!choisie;
    b.hidden = !visite;
    if (!visite) return;
    b.dataset.etat = sc.etat || 'ok';
    b.querySelector('.tl-scene-lib').textContent = ({ zone: 'Zoom · ', focus: 'En défaut · ', site: 'Site choisi · ', nuit: 'Le point du matin · ', docker: 'En défaut · ' }[sc.type] || '') + sc.lib;
    b.querySelector('.tl-scene-pos').textContent = choisie ? 'reprise de la visite ensuite' : (rang + 1) + ' / ' + scenes.length + (enPause ? ' · en pause (Espace)' : '');
    // la barre du temps qui reste : un cran par seconde. Animée en continu
    // (CSS ou Web Animations), elle recalculait le style à CHAQUE image sur le
    // fil principal — 400 fois en 12 s au banc (02/11), pour une barre de 3 px.
    // (lot 286 : la durée en fait partie — une panne qui arrive ramène la vue d'ensemble de dix minutes à quarante secondes)
    if (b._cle !== sc.cle + '|' + rang + '|' + !!choisie + '|' + dureeDe(sc)) {
      b._cle = sc.cle + '|' + rang + '|' + !!choisie + '|' + dureeDe(sc);
      barreDebut = Date.now(); barreDuree = dureeDe(sc);
    }
    clearInterval(barreT); barreT = 0;
    majBarre();
    if (!enPause) barreT = setInterval(majBarre, 1000);
  }
  let barreT = 0, barreDebut = 0, barreDuree = 1;
  function majBarre() {
    const b = cadre && cadre.querySelector('.tl-scene-barre'); if (!b) return;
    b.style.transform = 'scaleX(' + Math.max(0.001, Math.min(1, (Date.now() - barreDebut) / barreDuree)).toFixed(3) + ')';
  }

  const deux = (n) => String(n).padStart(2, '0');
  const heureDe = (t) => { const d = new Date(t); return deux(d.getHours()) + ':' + deux(d.getMinutes()); };
  const dureeTexte = (s) => s >= 86400 ? Math.floor(s / 86400) + ' j ' + Math.floor(s % 86400 / 3600) + ' h' : (s >= 3600 ? Math.floor(s / 3600) + ' h ' + deux(Math.floor(s % 3600 / 60)) : Math.max(1, Math.round(s / 60)) + ' min');
  // « depuis 12:05 · 7 min » (au-delà d'un jour, la date)
  function texteDepuis(debut) {
    const d = new Date(debut), s = Math.max(0, (Date.now() - debut) / 1000);
    const quand = (Date.now() - debut < 86400000 && d.getDate() === new Date().getDate()) ? heureDe(debut) : d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' ' + heureDe(debut);
    return 'depuis ' + quand + ' · ' + dureeTexte(s);
  }
  function majChrono() { if (!cadre) return; for (const c of cadre.querySelectorAll('.tl-f-depuis[data-debut], .tl-p-depuis[data-debut], .tl-vp-depuis[data-debut]')) c.textContent = (c.dataset.avant || '') + texteDepuis(+c.dataset.debut); }

  /* ---- le point du matin (02/11) : de 8 h à 10 h en semaine, une scène dit
     ce qui s'est passé depuis la veille à 19 h (le lundi : depuis vendredi) —
     incidents ouverts, refermés, encore en cours. Lu dans le résumé des
     incidents (/api/incidents?resume=liste, ouvert à la télé). */
  // (?matin=1 : la scène à toute heure, pour la voir)
  const MATIN_FORCE = new URLSearchParams(location.search).get('matin') === '1';
  const fenetreMatin = (d) => { const m = d.getHours() * 60 + d.getMinutes(), j = d.getDay(); return MATIN_FORCE || (j !== 0 && j !== 6 && m >= 480 && m < 600); };
  function debutNuit(d) { const x = new Date(d); x.setDate(x.getDate() - (d.getDay() === 1 ? 3 : 1)); x.setHours(19, 0, 0, 0); return x; }
  const nuitLue = { t: 0, d: null };
  async function remplirNuit(sc) {
    const d = new Date(), deb = debutNuit(d), heures = Math.min(72, Math.ceil((d - deb) / 3600000));
    if (!nuitLue.d || Date.now() - nuitLue.t > 300000) {
      try { const r = await fetch('/api/incidents?resume=liste&heures=' + heures, { cache: 'no-store' }); if (r.ok) { nuitLue.d = await r.json(); nuitLue.t = Date.now(); } } catch (e) { /* le dernier lu */ }
    }
    const l = ((nuitLue.d && nuitLue.d.incidents) || []).filter(i => i.enCours || Date.parse(i.debut) >= deb.getTime() || (i.fin && Date.parse(i.fin) >= deb.getTime()));
    const ref = l.filter(i => !i.enCours).length, cours = l.length - ref;
    const box = cadre.querySelector('.tl-focus');
    const t = document.createElement('header'); t.className = 'tl-f-tete';
    const h = document.createElement('h2'); h.textContent = sc.lib;
    const p = document.createElement('p'); p.textContent = 'Depuis ' + deb.toLocaleDateString('fr-FR', { weekday: 'long' }) + ' 19 h';
    t.append(h, p);
    const ch = document.createElement('div'); ch.className = 'ps-chiffres';
    const chiffre = (v, lib, e) => { const c = document.createElement('span'); c.className = 'ps-chiffre'; if (e) c.dataset.etat = e; const b = document.createElement('b'); b.textContent = v; c.append(b, ' ' + lib); ch.append(c); };
    chiffre(l.length, l.length > 1 ? 'incidents' : 'incident', l.length ? 'alerte' : 'ok');
    chiffre(ref, ref > 1 ? 'refermés' : 'refermé', 'ok');
    if (cours) chiffre(cours, 'encore en cours', 'critique');
    const ul = document.createElement('ul'); ul.className = 'tl-n-liste';
    if (!l.length) { const li = document.createElement('li'); li.className = 'tl-n-calme'; li.textContent = '✓ Nuit calme : aucun incident.'; ul.append(li); }
    for (const i of l.slice(0, 9)) {
      const li = document.createElement('li'); li.dataset.etat = i.enCours ? 'critique' : 'ok';
      const g = document.createElement('i'); g.textContent = i.enCours ? '✕' : '✓';
      const q = document.createElement('span'); q.className = 'tl-n-quand';
      q.textContent = heureDe(Date.parse(i.debut)) + (i.fin ? ' → ' + heureDe(Date.parse(i.fin)) : ' → …') + (i.dureeSec ? ' · ' + dureeTexte(+i.dureeSec) : '');
      const n = document.createElement('b'); n.textContent = court(i.nom || i.ip);
      const r = document.createElement('span'); r.className = 'tl-n-raison'; r.textContent = (i.site ? i.site + ' — ' : '') + String(i.raison || '').replace(/\s*\(.*$/, '');
      li.append(g, q, n, r); ul.append(li);
    }
    if (l.length > 9) { const li = document.createElement('li'); li.className = 'tl-n-calme'; li.textContent = '+ ' + (l.length - 9) + ' autre(s)'; ul.append(li); }
    box.replaceChildren(t, ch, ul);
    // les sites touchés, marqués sur la carte d'ensemble
    const sites = ((etatCourant() || {}).inventaire || {}).sites || [];
    sc.cidrs = [...new Set(l.map(i => (sites.find(s => s.nom === i.site) || {}).cidr).filter(Boolean))];
  }

  /* ---- les conteneurs en défaut (lot 78) : la même place que le plan d'un site ou le point du matin. En
     tête, de quel serveur il s'agit et l'heure de la liste ; les chiffres ; puis ce qui ne va pas, le plus
     grave d'abord, chacun avec depuis quand et l'état que Docker en donne ; enfin, d'un mot, tout le reste.
     Le niveau de chaque conteneur est celui de la fiche et de l'accueil (niveauConteneur, app.js). */
  function remplirDocker(sc) {
    const etat = etatCourant() || {}, dk = etat.conteneurs;
    const liste = dk && Array.isArray(dk.liste) ? dk.liste : [];
    const al = vivesTele(etat).filter(estConteneur);
    const alParType = {}; for (const a of al) alParType[a.type] = a.gravite;
    const niveauDe = (c) => (typeof window.niveauConteneur === 'function' ? window.niveauConteneur(c, alParType) : 'ok');
    const statutDe = (c) => (typeof window.statutDocker === 'function' ? window.statutDocker(c) : String(c.statut || ''));
    // ce que la ligne dit : court, et l'échec d'un contrôle de santé en toutes lettres (« en marche depuis… · ÉCHEC » se coupait avant le mot)
    const raisonDe = (c) => (c.etat === 'running' && c.sante === 'unhealthy') ? 'défaillant : son contrôle de santé échoue'
      : (c.etat === 'restarting' ? 'redémarre en boucle' : (c.etat === 'paused' ? 'en pause' : statutDe(c)));
    const alDe = (nom) => al.find(a => { const d = conteneurDe(a); return d && !d.liste && d.nom === nom; });
    const lignes = liste.map(c => ({ c, niv: niveauDe(c) }));
    const enDefaut = lignes.filter(x => x.niv === 'critique' || x.niv === 'alerte')
      .sort((x, y) => (y.niv === 'critique') - (x.niv === 'critique') || String(x.c.nom).localeCompare(String(y.c.nom), 'fr'));
    const noms = new Set(liste.map(c => String(c.nom)));
    const disparus = al.map(a => ({ a, d: conteneurDe(a) })).filter(x => x.d && !x.d.liste && !noms.has(x.d.nom));
    const alListe = al.find(a => a.type === 'infra-DOCKERliste');
    const nbOk = lignes.filter(x => x.niv === 'ok').length, nbArretes = lignes.filter(x => x.niv === 'neutre').length;
    const nbDefaut = enDefaut.length + disparus.length;
    const box = cadre.querySelector('.tl-focus');
    const t = document.createElement('header'); t.className = 'tl-f-tete';
    const h = document.createElement('h2'); h.textContent = sc.lib;
    const p = document.createElement('p');
    p.textContent = dk ? 'Serveur ' + dk.ip + (dk.lu ? ' · liste lue à ' + heureDe(Date.parse(dk.lu)) : '') : 'Liste des conteneurs indisponible';
    t.append(h, p);
    const ch = document.createElement('div'); ch.className = 'ps-chiffres';
    const chiffre = (v, lib, e) => { const c = document.createElement('span'); c.className = 'ps-chiffre'; if (e) c.dataset.etat = e; const b = document.createElement('b'); b.textContent = v; c.append(b, ' ' + lib); ch.append(c); };
    const critique = enDefaut.some(x => x.niv === 'critique') || disparus.some(x => x.a.gravite === 'critique');
    if (nbDefaut) chiffre(nbDefaut, 'en défaut', critique ? 'critique' : 'alerte');
    chiffre(nbOk, 'en marche', 'ok');
    if (nbArretes) chiffre(nbArretes, nbArretes > 1 ? 'arrêtés' : 'arrêté', '');
    const ul = document.createElement('ul'); ul.className = 'tl-n-liste';
    const ligne = (niv, depuis, nom, raison) => {
      const li = document.createElement('li'); li.dataset.etat = niv;
      const g = document.createElement('i'); g.textContent = niv === 'critique' ? '✕' : '!';
      const q = document.createElement('span'); q.className = 'tl-n-quand'; q.textContent = depuis ? texteDepuis(Date.parse(depuis)) : '';
      const n = document.createElement('b'); n.textContent = nom;
      const r = document.createElement('span'); r.className = 'tl-n-raison'; r.textContent = raison;
      li.append(g, q, n, r); ul.append(li);
    };
    const MAX = 8; let n = 0, reste = 0;
    for (const { c, niv } of enDefaut) {
      if (n >= MAX) { reste++; continue; }
      const a = alDe(String(c.nom)); n++;
      ligne(niv, a && a.depuis, c.nom, raisonDe(c));
    }
    for (const { a, d } of disparus) {
      if (n >= MAX) { reste++; continue; }
      n++; ligne(a.gravite === 'critique' ? 'critique' : 'alerte', a.depuis, d.nom, 'n’existe plus (vu en marche, absent de la liste)');
    }
    if (alListe) {
      const r = String(alListe.raison || ''), m = /depuis (\d+ (?:min|h))/.exec(r);
      ligne('alerte', alListe.depuis, 'Liste des conteneurs', /illisible/.test(r) ? 'illisible' : 'plus à jour' + (m ? ' depuis ' + m[1] : '') + ' — Docker ne répond plus, ou la tâche planifiée s’est arrêtée');
    }
    if (reste) { const li = document.createElement('li'); li.className = 'tl-n-calme'; li.dataset.etat = 'ok'; li.textContent = '+ ' + reste + ' autre' + (reste > 1 ? 's' : '') + ' en défaut'; ul.append(li); }
    if (nbOk) { const li = document.createElement('li'); li.className = 'tl-n-calme'; li.dataset.etat = 'ok'; li.textContent = '✓ ' + (nbDefaut ? 'Les ' + nbOk + ' autres' : nbOk) + ' conteneur' + (nbOk > 1 ? 's' : '') + ' en marche.'; ul.append(li); }
    box.replaceChildren(t, ch, ul);
    sc.cidrs = [];   // rien à marquer sur la carte : la vue d'ensemble
    return Promise.resolve();
  }

  /* ---- la nuit (02/11) : hors des heures de bureau — en semaine de 19 h à
     7 h 30, et le week-end — l'écran s'assombrit : l'horloge et l'état, rien
     d'autre ; la télé est ménagée et la visite s'arrête. Le bloc glisse de
     quelques pixels chaque minute (pas d'image figée). ?nuit=20h-7h pour
     d'autres heures, ?nuit=non pour ne jamais l'assombrir ; la souris rallume
     l'écran cinq minutes. */
  const PLAGE_NUIT = (() => {
    const p = new URLSearchParams(location.search).get('nuit');
    if (p && /^(non|off|0)$/i.test(p)) return null;
    const m = p && p.match(/^(\d{1,2})(?:[h:](\d{2})?)?-(\d{1,2})(?:[h:](\d{2})?)?$/i);
    if (m) return { debut: +m[1] * 60 + (+m[2] || 0), fin: +m[3] * 60 + (+m[4] || 0) };
    return { debut: 19 * 60, fin: 7 * 60 + 30 };
  })();
  let reveilJusqua = 0;
  function estNuit(d) {
    if (!PLAGE_NUIT || Date.now() < reveilJusqua) return false;
    // (lot 197) la démonstration se montre à toute heure, week-end compris : pas d'écran de nuit (sauf ?nuit= demandé)
    if (!new URLSearchParams(location.search).get('nuit')) { try { const e = etatCourant(); if (e && e.demo) return false; } catch (x) { /* pas encore d'état */ } }
    const j = d.getDay(); if (j === 0 || j === 6) return true;
    const m = d.getHours() * 60 + d.getMinutes(), a = PLAGE_NUIT.debut, b = PLAGE_NUIT.fin;
    return a > b ? (m >= a || m < b) : (m >= a && m < b);
  }
  function majNuit(d) {
    if (!cadre || !actif) return;
    const n = estNuit(d || new Date());
    if (n === !!cadre.dataset.nuit) { if (n) deriverNuit(d || new Date()); return; }
    if (n) { cadre.dataset.nuit = '1'; clearTimeout(minuteur); minuteur = 0; majEcranNuit(etatCourant()); deriverNuit(d || new Date()); }
    else { delete cadre.dataset.nuit; jouer(0); majPanne(pourLeMur(etatCourant())); majHs(pourLeMur(etatCourant())); }   // au réveil : la vue d'ensemble, la visite reprend, une panne mondiale et un serveur HS se montrent
  }
  function reveiller() { reveilJusqua = Date.now() + 300000; majNuit(); }
  function deriverNuit(d) {
    const k = d.getHours() * 60 + d.getMinutes(), b = cadre.querySelector('.tl-nuit-bloc');
    if (b) b.style.transform = 'translate(' + ((k * 37) % 81 - 40) + 'px,' + ((k * 53) % 61 - 30) + 'px)';
  }
  // (lot 284) la même vérité que l'en-tête : une panne se dit en rouge, en toutes lettres ; sinon « Tout fonctionne » et ce qui attend
  function majEcranNuit(etat) {
    if (!cadre || !etat) return;
    const e = cadre.querySelector('.tl-nuit-etat'), l = cadre.querySelector('.tl-nuit-alerte');
    if (!['ok', 'alerte', 'critique'].includes(etat.global)) { e.dataset.etat = 'inconnu'; e.textContent = GLYPHE.inconnu + ' ' + TXT_ETAT.inconnu; l.textContent = ''; return; }
    const v = lireVisage(etat), n = v.aTraiter.length;
    if (v.pannes.length) {
      const x = v.pannes[0], d = direPanne(x), k = v.pannes.length - 1;
      e.dataset.etat = 'critique'; e.textContent = '✕ Panne en cours' + (k ? ' · ' + (k + 1) + ' équipements' : '');
      l.textContent = '✕ ' + d.nom + (d.site ? ' (' + d.site + ')' : '') + ' — ' + d.etat + (x.a.depuis ? ' · ' + texteDepuis(Date.parse(x.a.depuis)) : '');
    } else {
      e.dataset.etat = 'ok'; e.textContent = '✓ ' + (v.muets.length ? 'L’essentiel fonctionne' : 'Tout fonctionne') + (n ? ' · ' + n + ' à traiter' : '');
      l.textContent = '';
    }
  }

  /* ---- « À traiter » qui défile (02/11) : au mur, sous les deux bilans, la
     liste n'a la place que d'une alerte ou deux. Quand elle déborde, elle
     avance d'une alerte toutes les sept secondes, revient au début en fondu,
     et un dégradé dit qu'il en reste dessous. Un pas, puis le calme : rien
     ne s'anime en continu (la télé n'a pas de carte graphique). Le fil des
     événements, en bas, est retiré à sa demande. */
  const PAS_ALERTES = 7;   // secondes
  let defil = 0, tic = 0;
  const listeAlertes = () => cadre && cadre.querySelector('#alertesUneListe');
  const lignesAlertes = (l) => [...l.children].filter(x => x.offsetHeight);
  function marquerFondu(l, haut) {
    const trop = l.scrollHeight - l.clientHeight, lignes = lignesAlertes(l), base = lignes.length ? lignes[0].offsetTop : 0;
    const coupeHaut = haut > 1 && !lignes.some(x => Math.abs(x.offsetTop - base - haut) < 2);
    const coupeBas = trop > 3 && haut < trop - 1;
    const f = coupeHaut && coupeBas ? 'deux' : (coupeHaut ? 'haut' : (coupeBas ? 'bas' : ''));
    if ((l.dataset.fondu || '') !== f) { if (f) l.dataset.fondu = f; else delete l.dataset.fondu; }
  }
  function defilerAlertes() {
    const l = listeAlertes();
    if (!l || !l.offsetParent || cadre.dataset.nuit) return;   // une scène qui la cache, la nuit
    if (calmeVisible() || (cadre.dataset.visage === 'panne' && cadre.dataset.scene === 'ensemble')) return;   // (lot 284) un visage qui la cache
    marquerFondu(l, l.scrollTop);
    if (enPause || l.matches(':hover') || ++tic < PAS_ALERTES) return;
    tic = 0;
    const trop = l.scrollHeight - l.clientHeight, lignes = lignesAlertes(l);
    if (trop < 4 || lignes.length < 2) { if (l.scrollTop) l.scrollTop = 0; return; }
    const base = lignes[0].offsetTop, haut = l.scrollTop;
    if (haut >= trop - 2) {
      // au bout : retour au début en fondu, plutôt qu'un long défilement à l'envers
      l.classList.add('tl-a-retour');
      setTimeout(() => { l.scrollTop = 0; l.classList.remove('tl-a-retour'); marquerFondu(l, 0); }, 350);
      return;
    }
    const suiv = lignes.find(x => x.offsetTop - base > haut + 2);
    const cible = Math.min(trop, suiv ? suiv.offsetTop - base : trop);
    l.scrollTo({ top: cible, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
    marquerFondu(l, cible);
  }

  /* ---- un nouvel incident (02/11) : les bords de l'écran clignotent dix
     secondes (rouge s'il est critique, orange sinon), la visite le montre
     aussitôt, et un signal sonore retentit si on l'a voulu (bouton « Son »,
     ou ?son=1 ; une télé sans geste a besoin, dans son raccourci,
     --autoplay-policy=no-user-gesture-required). La nuit, seul le critique. */
  let vivesAvant = null;   // clé de l'alerte -> sa gravité au dernier état
  const cleAlerte = (a) => a.id || (a.cible + '|' + a.type);
  function surveillerNouveaux(etat) {
    const v = vivesTele(etat), ids = new Map(v.map(a => [cleAlerte(a), a.gravite]));
    if (vivesAvant) {
      // (05/11) le retour d'un problème qui revient sans cesse n'est pas une nouvelle,
      // sauf pour un switch important ; une alerte qui devient critique en est une
      const nouv = v.filter(a => {
        if (estConsommable(a)) return false;
        const g = vivesAvant.get(cleAlerte(a));
        if (g !== undefined) return a.gravite === 'critique' && g !== 'critique';
        return !(a.retours >= 3 && !a.important);
      });
      if (nouv.length) {
        const g = nouv.some(a => a.gravite === 'critique') ? 'critique' : 'alerte';
        if (!cadre.dataset.nuit || g === 'critique') signaler(g);
      }
    }
    vivesAvant = ids;
  }
  // (une animation par bande, quatorze allers-retours de 0,7 s : dix secondes,
  // au compositeur, sans attendre d'image — un onglet bridé la joue quand même)
  function signaler(g) {
    const s = cadre.querySelector('.tl-signal'); if (!s) return;
    s.dataset.etat = g;
    const calme = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
    for (const b of s.children) {
      if (b._a) b._a.cancel();
      b._a = b.animate(calme ? [{ opacity: 1 }, { opacity: 1 }] : [{ opacity: 0.12 }, { opacity: 1 }],
        { duration: calme ? 10000 : 700, iterations: calme ? 1 : 14, direction: 'alternate', easing: 'ease-in-out' });
    }
    if (sonActif()) bip(g);
  }
  const sonActif = () => {
    try { const v = localStorage.getItem('phare.tele.son'); if (v === '1' || v === '0') return v === '1'; } catch (e) { /* navigation privée */ }
    return new URLSearchParams(location.search).get('son') === '1';
  };
  function reglerSon(on) {
    try { localStorage.setItem('phare.tele.son', on ? '1' : '0'); } catch (e) { /* tant pis */ }
    majBoutonSon();
    if (on) bip('alerte');   // pour l'entendre une fois, et débloquer le son (c'est un geste)
  }
  function majBoutonSon() {
    const b = cadre && cadre.querySelector('.tl-son'); if (!b) return;
    const on = sonActif();
    b.textContent = on ? 'Son : activé' : 'Son : coupé';
    b.title = on ? 'Couper le signal sonore des nouveaux incidents' : 'Un signal sonore à chaque nouvel incident';
  }
  let audio = null;
  function bip(g) {
    try {
      audio = audio || new (window.AudioContext || window.webkitAudioContext)();
      if (audio.state === 'suspended') audio.resume();
      (g === 'critique' ? [880, 660, 880] : [660, 880]).forEach((f, i) => {
        const o = audio.createOscillator(), v = audio.createGain(), t = audio.currentTime + i * 0.24;
        o.type = 'sine'; o.frequency.value = f;
        v.gain.setValueAtTime(0.0001, t); v.gain.exponentialRampToValueAtTime(0.2, t + 0.02); v.gain.exponentialRampToValueAtTime(0.0001, t + 0.2);
        o.connect(v); v.connect(audio.destination); o.start(t); o.stop(t + 0.22);
      });
    } catch (e) { /* pas de son sur ce poste : tant pis */ }
  }

  /* ---- une panne mondiale (13/11) : quand l'éditeur d'un service en ligne
     suivi (Microsoft 365, TeamViewer…) annonce une panne, une grande fenêtre
     le dit à tout l'écran pendant dix minutes — qu'on sache aussitôt que ce
     n'est pas notre réseau. L'alerte, elle, reste dans « À traiter ».
     Chaque panne (une par service : Microsoft republie son annonce sous un
     nouveau numéro à chaque mise à jour) a ses dix minutes, comptées dès
     qu'elle s'affiche et retenues par la télé : un rechargement, un
     redémarrage de Phare (l'alerte absente deux minutes) ne la remontrent
     pas ; une nouvelle panne du même service, une demi-heure après la fin de
     la précédente, si. La nuit, le compte ne court pas : la fenêtre attend le
     matin. Un clic la ferme ; prendre l'alerte en charge, non (lot 67 : une
     panne mondiale est prioritaire au mur). Rien n'y bouge que la
     barre du temps qui reste, au compositeur (pas de carte graphique).
     (lot 68, « l'alerte revient-elle si la panne n'est pas finie ? ») : tant
     qu'elle dure, la fenêtre revient dix minutes toutes les heures (« toujours
     en cours »), aussitôt si la panne s'aggrave (dégradé → interrompu : « elle
     s'aggrave »), et au réveil de la télé le matin (la nuit dure plus d'une
     heure : le rappel tombe à la première lecture du jour). Un clic la ferme
     jusqu'au rappel suivant. */
  // (lot 86, 16/11 : « il faut que les pop-up reviennent plus vite si c'est critique, une fois par heure on peut passer à côté »)
  // un service INTERROMPU (critique) revient toutes les 15 minutes ; un service seulement dégradé, toujours toutes les heures
  const DUREE_PANNE = 600000, RAPPEL_PANNE = 3600000, RAPPEL_PANNE_CRITIQUE = 900000;
  // 1 : panne franche (alerte critique, service interrompu) ; 0 : service dégradé
  const niveauPanne = (x) => (x.a.gravite === 'critique' || x.s.etat === 'panne') ? 1 : 0;
  const ETAT_PANNE = { panne: 'Service interrompu', degrade: 'Service dégradé', mineur: 'Perturbation mineure' };
  let pannesVues = (() => { try { const o = JSON.parse(localStorage.getItem('phare.tele.pannes') || '{}'); return o && typeof o === 'object' ? o : {}; } catch (e) { return {}; } })();
  const garderPannes = () => { try { localStorage.setItem('phare.tele.pannes', JSON.stringify(pannesVues)); } catch (e) { /* le compte vit en mémoire */ } };
  let panneSig = '', panneMinuteur = 0;
  const quandCourt = (t) => { const d = new Date(t); return d.toDateString() === new Date().toDateString() ? heureDe(t) : d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' ' + heureDe(t); };
  // les alertes « infra-SVC-<clé> » en attente, avec leur service et leurs incidents qui alertent
  function pannesDe(etat) {
    const svcs = ((etat.servicesEnLigne || {}).services) || [];
    // (lot 67) prise en charge ou non : une panne mondiale a sa fenêtre (seul un silence la tait)
    return (etat.alertes || []).filter(a => !a.silence && /^infra-SVC-/.test(String(a.type || ''))).map(a => {
      const cle = String(a.type).slice(10), s = svcs.find(x => x.cle === cle) || { cle, nom: cle, incidents: [] };
      const incs = (s.incidents || []).filter(i => i.alerte);
      return { a, s, incs, cles: [cleAlerte(a)] };
    });
  }
  function majPanne(etat) {
    if (!cadre || !actif || !etat) return;
    const now = Date.now(), jour = !cadre.dataset.nuit, p = pannesDe(etat);
    let change = false;
    for (const x of p) for (const k of x.cles) {
      const e = pannesVues[k], nv = niveauPanne(x);
      if (!e) { if (jour) { pannesVues[k] = { t: now, v: now, n: nv, r: '' }; change = true; } continue; }
      // (lot 68) elle s'aggrave, ou une heure a passé depuis son dernier passage : elle revient
      // (la nuit, rien ne bouge : l'aggravation et le rappel attendent le matin)
      if (jour && (nv > (e.n || 0) || now - e.t >= (nv >= 1 ? RAPPEL_PANNE_CRITIQUE : RAPPEL_PANNE))) { e.r = nv > (e.n || 0) ? 'aggravation' : 'rappel'; e.t = now; e.n = nv; e.v = now; e.c = 0; change = true; continue; }
      if (jour && nv < (e.n || 0)) { e.n = nv; change = true; }   // (elle s'atténue : une nouvelle aggravation se dira)
      if (now - e.v > 60000) { e.v = now; change = true; }   // (écrit au plus une fois la minute)
    }
    // un incident disparu depuis une demi-heure s'oublie
    for (const k of Object.keys(pannesVues)) { const e = pannesVues[k]; if (!e || !(now - e.v < 1800000)) { delete pannesVues[k]; change = true; } }
    if (change) garderPannes();
    const vues = !jour ? [] : p.map(x => Object.assign(x, { t: Math.max(...x.cles.map(k => (pannesVues[k] || { t: 0 }).t)), r: (pannesVues[x.cles[0]] || {}).r || '' }))
      .filter(x => now - x.t < DUREE_PANNE && !x.cles.every(k => pannesVues[k] && pannesVues[k].c))
      .sort((x, y) => ((y.a.gravite === 'critique') - (x.a.gravite === 'critique')) || (y.t - x.t));
    montrerPanne(vues);
  }
  function montrerPanne(vues) {
    const f = cadre.querySelector('.tl-panne'); if (!f) return;
    clearTimeout(panneMinuteur); panneMinuteur = 0;
    if (!vues.length) { if (!f.hidden) { f.hidden = true; f.textContent = ''; } panneSig = ''; return; }
    const fin = Math.max(...vues.map(x => x.t)) + DUREE_PANNE;
    panneMinuteur = setTimeout(() => majPanne(pourLeMur(etatCourant())), Math.max(1000, fin - Date.now() + 500));
    // le même contenu : rien ne se refait (la barre continue de se vider)
    const sig = JSON.stringify(vues.map(x => [x.cles, x.t, x.r, x.a.gravite, x.s.etat, x.s.depuis, x.incs.map(i => [i.statut, i.titreFr || i.titre, (i.touches || []).length, i.debut, i.maj || i.publie, i.suite])]));
    if (sig === panneSig && !f.hidden) return;
    const nouvelle = f.hidden;
    panneSig = sig;
    const n = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
    const x = vues[0], i = x.incs[0] || {}, crit = x.a.gravite === 'critique' || x.s.etat === 'panne';
    const boite = n('div', 'tl-p-boite'), corps = n('div', 'tl-p-corps');
    const sur = n('p', 'tl-p-sur'); sur.append(n('span', 'tl-p-g', '⚠'), n('span', null, 'Panne mondiale'));
    if (x.r) sur.append(n('span', 'tl-p-rappel', x.r === 'aggravation' ? '· elle s’aggrave' : '· toujours en cours'));
    corps.append(n('h2', 'tl-p-nom', x.s.nom));
    const lib = ETAT_PANNE[x.s.etat] || 'Service perturbé';
    corps.append(n('p', 'tl-p-etat', lib + (i.statut && i.statut.toLowerCase() !== lib.toLowerCase() ? ' · ' + i.statut : '')));
    const titre = i.titreFr || i.titre;
    if (titre) { const e = n('p', 'tl-p-titre', titre); if (!i.titreFr) e.lang = 'en'; corps.append(e); }
    const tc = x.incs.flatMap(j => j.touches || []).filter((v, k, l) => l.indexOf(v) === k);
    if (tc.length) {
      const e = n('p', 'tl-p-touche'); e.append(n('span', 'tl-p-lib', 'Touche : '));
      const l = n('span', null, tc.slice(0, 5).join(', ') + (tc.length > 5 ? ' et ' + (tc.length - 5) + ' autre' + (tc.length > 6 ? 's' : '') : '')); l.lang = 'en';
      e.append(l); corps.append(e);
    }
    // le début annoncé par l'éditeur, sinon depuis quand Phare la voit (Microsoft
    // ne donne pas toujours d'heure de début : sa date est celle de la dernière annonce)
    const debut = Date.parse(i.debut || '') || 0, vue = Date.parse(x.s.depuis || '') || 0, annonce = Date.parse(i.maj || i.publie || '') || 0;
    const q = n('p', 'tl-p-quand');
    const chrono = (avant, t) => { const d = n('span', 'tl-p-depuis', avant + texteDepuis(t)); d.dataset.debut = t; d.dataset.avant = avant; q.append(d); };
    if (debut) chrono('En cours ', debut); else if (vue) chrono('Vue par Phare ', vue);
    if (annonce) q.append(n('span', null, 'Dernière annonce de l’éditeur : ' + quandCourt(annonce)));
    if (i.suite && Date.parse(i.suite) > Date.now()) q.append(n('span', null, 'Prochaine : ' + quandCourt(Date.parse(i.suite))));
    if (q.childNodes.length) corps.append(q);
    corps.append(n('p', 'tl-p-pasnous', 'Ce n’est pas notre réseau : la panne est chez l’éditeur, pour tous ses clients.'));
    if (vues.length > 1) {
      const e = n('p', 'tl-p-autres'); e.append(n('span', 'tl-p-lib', 'Aussi en panne : '));
      e.append(vues.slice(1).map(y => y.s.nom + ' (' + (ETAT_PANNE[y.s.etat] || 'service perturbé').toLowerCase() + ')').join(' · '));
      corps.append(e);
    }
    const pied = n('div', 'tl-p-pied');
    pied.append(n('span', 'tl-p-reste', 'Cette fenêtre se ferme à ' + heureDe(fin) + ' et revient à ' + heureDe(fin - DUREE_PANNE + (crit ? RAPPEL_PANNE_CRITIQUE : RAPPEL_PANNE)) + ' si la panne dure · l’alerte reste dans « À traiter »'));
    const piste = n('span', 'tl-p-piste'), barre = n('i', 'tl-p-barre'); piste.setAttribute('aria-hidden', 'true'); piste.append(barre);
    boite.append(sur, corps, pied, piste);
    f.textContent = ''; f.append(boite); f.dataset.etat = crit ? 'critique' : 'alerte';
    f.hidden = false;
    // un clic la ferme (l'alerte reste)
    // (fermée jusqu'au rappel suivant, qui garde son heure : une heure après le début de ce passage)
    f.onclick = () => { for (const y of vues) for (const k of y.cles) if (pannesVues[k]) pannesVues[k].c = 1; garderPannes(); majPanne(pourLeMur(etatCourant())); };
    const calme = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
    const reste = Math.max(0, fin - Date.now());
    barre.animate([{ transform: 'scaleX(' + Math.min(1, reste / DUREE_PANNE).toFixed(4) + ')' }, { transform: 'scaleX(0)' }], { duration: Math.max(1, reste), easing: 'linear', fill: 'forwards' });
    if (nouvelle && !calme) boite.animate([{ opacity: 0, transform: 'scale(.94)' }, { opacity: 1, transform: 'none' }], { duration: 380, easing: 'cubic-bezier(.2,.8,.2,1)' });
  }

  /* ---- un serveur HS (lot 82, 16/11 : « une alerte pop-up à la télé quand un serveur est HS ») : une grande fenêtre,
     au milieu de l'écran, dit quel serveur ne répond plus, ce qu'il porte et depuis quand. Même esprit que la panne
     mondiale (ci-dessus), avec ses règles à elle :
       - elle s'ouvre quand l'ALERTE de ce serveur est ouverte (déjà confirmée par Phare : un ping manqué ne la
         déclenche pas), pour les serveurs de production seulement (pas un poste, pas un switch) ;
       - dix minutes, comptées dès qu'elle s'affiche et retenues par la télé : un rechargement, un redémarrage de
         Phare ne la remontrent pas ; un serveur qui reste HS la remet dix minutes tous les quarts d'heure (lot 86) ;
       - un autre serveur qui tombe a sa propre fenêtre, aussitôt ; plusieurs HS ensemble : une seule fenêtre, en liste ;
       - un clic la ferme jusqu'au rappel ; PRENDRE L'ALERTE EN CHARGE dans Phare la ferme aussi (quelqu'un s'en occupe) ;
       - un serveur de retour depuis dix minutes est oublié : sa prochaine panne rouvre la fenêtre ;
       - la nuit, rien ne s'ouvre (l'écran sombre dit déjà l'incident critique en toutes lettres) : la fenêtre attend le
         matin si le serveur est encore HS.
     L'alerte reste dans « À traiter », et le signal (bords qui clignotent, bip si le son est activé) a déjà joué. */
  // (lot 86) tout ce qui ouvre cette fenêtre est CRITIQUE : elle revient toutes les 15 minutes tant que ça dure (dix minutes
  // à l'écran, cinq de calme) — une fois par heure, on pouvait passer à côté
  const DUREE_HS = 600000, RAPPEL_HS = 900000, OUBLI_HS = 600000;
  const TYPES_SERVEUR_TELE = new Set(['Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur', 'NAS / stockage', 'Serveur web', 'Hote Linux / SSH']);
  // (lot 84) Le numéro de la mémoire : le changer fait OUBLIER à chaque télé, une fois, ce qu'elle avait déjà montré — la
  // fenêtre se rouvre pour les serveurs encore HS (dix minutes neuves). C'est le moyen de la rappeler à distance, sans
  // toucher à la télé (la mémoire vit dans son navigateur). 2 : le 16/11, fenêtre fermée par un clic de plein écran.
  const MEMOIRE_HS = '2';
  let hsVus = (() => {
    try {
      if (localStorage.getItem('phare.tele.hs.v') !== MEMOIRE_HS) { localStorage.removeItem('phare.tele.hs'); localStorage.setItem('phare.tele.hs.v', MEMOIRE_HS); return {}; }
      const o = JSON.parse(localStorage.getItem('phare.tele.hs') || '{}'); return o && typeof o === 'object' ? o : {};
    } catch (e) { return {}; }
  })();
  const garderHs = () => { try { localStorage.setItem('phare.tele.hs', JSON.stringify(hsVus)); } catch (e) { /* le compte vit en mémoire */ } };
  let hsSig = '', hsMinuteur = 0, hsPages = 0;
  const TAILLE_PAGE_HS = 5, PAGE_HS_MS = 5000;   // (lot 87) cinq lignes par page, une page toutes les 5 secondes
  /* (lot 85, 16/11 : « pareil pour les routeurs qui ne ping plus, et les switchs importants ») La même fenêtre sert trois
     familles d'équipements, d'après les alertes en attente (ni prises en charge, ni en silence), critiques :
       - un SERVEUR de production : la fiche de la machine (« injoignable ») ou, pour un serveur du schéma que Phare ne
         surveille pas, la ligne de santé « infra-REF-… » ;
       - un ROUTEUR ou un PARE-FEU qui ne répond plus. Un routeur répond sur plusieurs adresses (VLAN 1, Wi-Fi VLAN 22) et
         Phare en fait deux alertes : une seule ligne par routeur (même site, même fin d'adresse ; au Siège le Wi-Fi est en
         .252/.253 pour .152/.153). Quand tout le site se tait, l'alerte dit « Site X coupé » avec le nombre d'équipements ;
       - un SWITCH IMPORTANT (le principal d'un site, ou qui en dessert d'autres) : une alerte marquée « important » —
         un switch seulement « remplacé ? » (orange) n'ouvre rien, ni un switch ordinaire.
     (lot 90, 17/11 : « une grosse pop-up aussi quand ces services tombent ») une quatrième famille :
       - un SERVICE de la synchronisation avec Microsoft 365 (Entra Connect, sur AD1) ARRÊTÉ : l'alerte critique
         « service-ADSync » ou « service-AzureADConnectAuthenticationAgent » de la fiche du serveur (confirmée après
         10 min). La mise à jour de l'agent (simple alerte) n'ouvre rien, ni les autres services Windows.
     (lot 91, 17/11 : « pareil les conteneurs, s'il tombe je veux une pop-up à la télé ») une cinquième :
       - un CONTENEUR Docker de SRV-Docker qui ne tourne plus : ARRÊTÉ (alerte critique : vu en marche, puis tombé) ou
         qui REDÉMARRE EN BOUCLE (orange dans Phare, mais il ne sert plus rien). Un conteneur seulement « défaillant »
         (contrôle de santé), en pause, disparu (supprimé, peut-être exprès) ou une liste périmée n'ouvrent rien.
     Rend [{ a, cle, genre, ips, site, svc, dk }] : cle = 'hs|<ip>' (serveur, switch), 'hs|routeur|<site>|<fin>' (routeur),
     'hs|svc|<ip>|<service>' (service) ou 'hs|docker|<conteneur>' (conteneur). */
  const GENRES_HS = { serveur: ['serveur', 'serveurs'], equipement: ['équipement', 'équipements'], routeur: ['routeur', 'routeurs'], 'pare-feu': ['pare-feu', 'pare-feu'], switch: ['switch', 'switchs'], service: ['service', 'services'], conteneur: ['conteneur', 'conteneurs'], boucle: ['boucle', 'boucles'], intrus: ['appareil inconnu', 'appareils inconnus'], web: ['page web', 'pages web'] };
  // (lot 280) une alerte « page-web » : son adresse dite courte (« ged.fmt.local »), et la cause (« connexion coupée… »)
  const pageDe = (a) => {
    const u = String(a.valeur || ''); let h = u;
    try { const x = new URL(u); h = x.host + (x.pathname && x.pathname !== '/' ? x.pathname : ''); } catch (e) { /* l'adresse telle quelle */ }
    const m = /\s—\s(.+)$/.exec(String(a.raison || ''));
    return { nom: h || nomMachine(a), cause: m ? m[1] : '' };
  };
  const HOTE_DOCKER = 'SRV-Docker';   // (la seule machine dont Phare lit les conteneurs : Conteneurs.ps1)
  const SERVICES_HS = {
    ADSync: { nom: 'Synchronisation Microsoft 365', effet: 'comptes, groupes et mots de passe ne passent plus vers Microsoft 365' },
    AzureADConnectAuthenticationAgent: { nom: 'Authentification Microsoft 365', effet: 'les connexions à Microsoft 365 peuvent échouer' },
    // (lot 250, 08/12 : « le service ne tourne plus sur le SRV-INTEROP mais pas de pop-up à la télé ») SQL Server aussi
    MSSQLSERVER: { nom: 'Base SQL Server', effet: 'les applications qui s\'appuient sur cette base ne fonctionnent plus' },
    // (le type d'alerte perd le « $ » : Collecte.ps1 ne garde que lettres et chiffres → « service-MSSQLSQLEXPRESS »)
    MSSQLSQLEXPRESS: { nom: 'Base SQL Server Express', effet: 'les applications qui s\'appuient sur cette base ne fonctionnent plus' }
  };
  const finAdresse = (ip) => { const o = +String(ip).split('.')[3]; return isNaN(o) ? 0 : (o >= 200 ? o - 100 : o); };
  const nomDeSite = (s) => { s = String(s || ''); return /^\d+\.\d+\.\d+\.\d+\/\d+$/.test(s) ? '' : s; };   // « 10.10.254.0/24 » n'est pas un nom
  function zoneDesServeurs(etat) {
    const zones = etat.zonesServeurs || [], ailleurs = new Set(etat.serveursHorsZones || []);
    const ipDans = window.PhareSite && window.PhareSite.ipDans;
    return (ip) => !zones.length || !ipDans || zones.some(z => ipDans(ip, z)) || ailleurs.has(String(ip));
  }
  /* (lot 260, « une option sur la fiche des machines, activer ou non le pop-up télé ») sans choix dans sa fiche, cette machine
     ouvre-t-elle la fenêtre quand elle ne répond plus ? La règle d'equipementsHs, vue de la fiche. */
  function popupAuto(m, etat) {
    if (m.type === 'Routeur' || m.type === 'Pare-feu') return true;
    if (m.type === 'Equipement reseau') return m.important === true || (m.important !== false && !!(m.importance || ''));
    return TYPES_SERVEUR_TELE.has(m.type) && zoneDesServeurs(etat || {})(m.ip);
  }
  /* (lot 267, « pouvoir choisir ce qui nous met une pop-up télé : le disque C:, le E: mais pas forcément le D:, le fait qu'il ne ping
     plus, les boucles sur les switchs… ») CE QUI OUVRE UNE FENÊTRE, machine par machine. Chaque clé réunit des types d'alerte ; ce qui
     est coché dans la fiche (etat.popupTele[ip] = { clé : vrai ou faux }) passe avant la règle d'office : la panne (popupAuto), un
     service arrêté ou le disque C: d'un serveur, un conteneur. La panne, les services et les conteneurs ouvrent la GRANDE fenêtre —
     (lot 269) et une boucle cochée sur un switch, avec le plan où son câble clignote — ; tout le reste la petite, dans le coin. */
  const POPUP_COURT = { boucle: 'Boucle', ports: 'Port', charge: 'Lien saturé', poe: 'Matériel', liaison: 'Liaison', memoire: 'Mémoire', cpu: 'Processeur', onduleur: 'Onduleur', imprimante: 'Imprimante', wifi: 'Wi-Fi', certificat: 'Certificat' };
  const POPUP_TITRE = { boucle: 'Boucle sur un switch', ports: 'Port à vérifier', charge: 'Lien saturé', poe: 'Switch en difficulté', liaison: 'Liaison dégradée', memoire: 'Mémoire saturée', cpu: 'Processeur saturé', onduleur: 'Onduleur', imprimante: 'Imprimante', wifi: 'Wi-Fi saturé', certificat: 'Certificat', web: 'Sa page web ne répond plus' };
  function popupCle(a) {
    const t = String(a.type || '');
    if (t === 'injoignable' || /^infra-REF-/.test(t)) return 'panne';
    if (t === 'page-web') return 'web';   // (lot 280)
    if (t === 'disque-prevision') return 'disque-' + ((/^(\S+?):? plein dans/.exec(String(a.raison || '')) || [])[1] || '');
    if (/^disque-./.test(t)) return t;
    if (/^service-(?!imprevu)/.test(t)) return 'service';
    if (/^infra-DOCKER/.test(t)) return 'conteneur';
    if (t === 'ram' || /^compteur-Fichier/.test(t)) return 'memoire';
    if (t === 'cpu' || t === 'certificat') return t;
    if (/^port-(boucle|stp|double|anneau)-/.test(t)) return 'boucle';
    if (/^ports?-charge/.test(t)) return 'charge';
    if (t === 'poe' || /^(port-poe-|unifi-surchauffe|materiel-)/.test(t)) return 'poe';
    if (/^port-/.test(t) || t === 'unifi-lien-lent') return 'ports';
    if (/^lien-/.test(t) || t === 'instable') return 'liaison';
    if (/^onduleur-/.test(t)) return 'onduleur';
    if (/^(impr-|conso-)/.test(t)) return 'imprimante';
    return /^wifi-/.test(t) ? 'wifi' : '';
  }
  const popupChoix = (v) => typeof v === 'boolean' ? { panne: v } : (v && typeof v === 'object' ? v : {});   // (lot 260 : un seul oui ou non)
  const popupDit = (etat, ip, cle) => { const v = cle ? popupChoix((etat.popupTele || {})[String(ip)])[cle] : null; return v == null ? null : !!v; };
  // pour la fiche : ce que l'on peut choisir pour cette machine — [{ cle, lib, auto (la règle d'office), actif }]
  function popupListe(m, etat) {
    const t = String(m.type || ''), srv = TYPES_SERVEUR_TELE.has(t), sw = t === 'Equipement reseau', rtr = t === 'Routeur' || t === 'Pare-feu';
    const ch = popupChoix(m.popupTele), mt = m.metriques && m.metriques.disponible ? m.metriques : null, l = [];
    const aj = (cle, lib, auto) => l.push({ cle, lib, auto: !!auto, actif: ch[cle] == null ? !!auto : !!ch[cle] });
    aj('panne', 'Ne répond plus', popupAuto(m, etat));
    for (const d of [].concat((mt && mt.disques) || [])) { const x = String((d && d.lettre) || '').replace(/[^A-Za-z0-9]/g, ''); if (x) aj('disque-' + x, 'Disque ' + (x.length === 1 ? x + ':' : d.lettre) + ' presque plein' + (d.pctLibre != null ? ' (' + d.pctLibre + ' % libre)' : ''), x === 'C' && srv); }
    if (srv && mt && [].concat(mt.services || []).some(x => x && x.etat !== 'absent')) aj('service', 'Un service s’arrête', true);
    if (etat && etat.conteneurs && etat.conteneurs.ip === m.ip) aj('conteneur', 'Un conteneur Docker s’arrête', true);
    if (m.pageWeb) aj('web', 'Sa page web ne répond plus', true);   // (lot 280) en grand, d'office
    if (mt) { aj('memoire', 'Mémoire saturée'); aj('cpu', 'Processeur saturé'); }
    if (sw) { aj('boucle', 'Boucle sur un port'); aj('ports', 'Port qui coupe ou fait des erreurs'); aj('charge', 'Lien saturé'); aj('poe', 'PoE à bout, surchauffe ou panne matérielle'); }
    if (rtr || sw) aj('liaison', 'Liaison lente ou instable');
    if (t === 'Onduleur') aj('onduleur', 'Passe sur batterie, ou batterie faible');
    if (t === 'Imprimante') aj('imprimante', 'Plus de papier, plus d’encre, ou en panne');
    if (t === 'Borne Wi-Fi') aj('wifi', 'Wi-Fi saturé');
    if (m.certificat) aj('certificat', 'Certificat qui expire');
    // un choix fait sur ce qu'on ne voit plus en ce moment (l'agent muet) reste montré
    for (const [k, v] of Object.entries(ch)) if (v && !l.some(x => x.cle === k)) l.push({ cle: k, lib: /^disque-/.test(k) ? 'Disque ' + k.slice(7) + (k.length === 8 ? ':' : '') + ' presque plein' : (POPUP_TITRE[k] || (k === 'service' ? 'Un service s’arrête' : k)), auto: false, actif: true });
    return l;
  }
  // (lot 284) avecPrises : les alertes prises en charge comptent aussi — le visage « panne » de la télé (une panne prise en
  // charge reste une panne ; seule la fenêtre se ferme)
  function equipementsHs(etat, avecPrises) {
    const enZone = zoneDesServeurs(etat);
    // (lot 260) le choix de la fiche passe avant tout : décoché, cela n'ouvre rien ; coché, cela ouvre quel que soit le type de la
    // machine. Un routeur a deux adresses : le refus de l'une vaut pour lui.
    const refus = new Set();
    const par = new Map();
    for (const a of (avecPrises ? (etat.alertes || []).filter(x => !x.silence) : vivesTele(etat))) {
      if (!a.cible) continue;
      let dit = popupDit(etat, a.cible, popupCle(a));
      // (lot 270) une boucle entre switchs ne s'inscrit que sur l'un d'eux : la case « Boucle » cochée sur n'importe lequel la montre
      if (dit !== true && /^port-(double|anneau)-/.test(String(a.type || '')) && String(a.valeur || '').split(/[;~]/).some(t => popupDit(etat, t.split(':')[0], 'boucle') === true)) dit = true;
      const estRouteur = a.cibleType === 'Routeur' || a.cibleType === 'Pare-feu', non = dit === false;
      if (non && !estRouteur) continue;
      // (lot 91) un conteneur qui ne tourne plus : arrêté (critique) ou en boucle de redémarrage
      const dk = conteneurDe(a);
      if (dk && !dk.liste) {
        const boucle = /^redémarre en boucle/.test(String(a.raison || '').replace(/^Conteneur « .+? » /, ''));
        if (a.gravite === 'critique' || boucle) {
          // son application : le projet Docker Compose (« nextcloud », « wiki »), d'après la liste lue
          const c = ((etat.conteneurs && etat.conteneurs.liste) || []).find(k => k && k.nom === dk.nom), projet = c && c.projet && c.projet !== dk.nom ? String(c.projet) : '';
          const cle = 'hs|docker|' + dk.nom; par.set(cle, { a, cle, genre: 'conteneur', ips: [String(a.cible)], site: '', svc: '', dk: dk.nom, projet, boucle: boucle && a.gravite !== 'critique' });
        }
        continue;
      }
      // (lot 269) une boucle sur un switch dont la case est cochée : la grande fenêtre, qui alterne avec le plan
      if (dit === true && popupCle(a) === 'boucle') { const cle = 'hs|boucle|' + a.cible + '|' + a.type; par.set(cle, { a, cle, genre: 'boucle', ips: [String(a.cible)], site: nomDeSite(a.cibleSite) }); continue; }
      if (a.gravite !== 'critique') continue;
      const t = String(a.type || ''), ip = String(a.cible);
      // (lot 104) un appareil non identifié dans le LAN des serveurs : le seul « équipement suspect » qui vaut la fenêtre
      if (t === 'suspect-serveurs') { par.set('hs|intrus|' + ip, { a, cle: 'hs|intrus|' + ip, genre: 'intrus', ips: [ip], site: nomDeSite(a.cibleSite) }); continue; }
      // (lot 280, 17/12 : « la page web du serveur GED ne répond plus […] en faire une alerte pop-up télé ») la page web qu'une
      // fiche fait surveiller : trois échecs de suite (Phare.ps1), une alerte critique — la grande fenêtre, sauf case décochée
      if (t === 'page-web') { par.set('hs|web|' + ip, { a, cle: 'hs|web|' + ip, genre: 'web', ips: [ip], site: '' }); continue; }
      const fiche = t === 'injoignable' && TYPES_SERVEUR_TELE.has(a.cibleType) && enZone(ip);
      const ligne = /^infra-REF-/.test(t) && /^Injoignable/.test(String(a.raison || ''));
      if (fiche || ligne) {   // un serveur : la fiche de la machine dit mieux (site, rôles) que la ligne de santé
        const e = par.get('hs|' + ip);
        if (!e || fiche) par.set('hs|' + ip, { a, cle: 'hs|' + ip, genre: 'serveur', ips: [ip], site: '' });
        continue;
      }
      const svc = t.startsWith('service-') ? t.slice(8) : '';
      // (lot 267) tout service attendu d'un serveur, plus seulement ceux de la liste (DNS, DHCP, WSUS, Veeam…)
      if (svc && svc !== 'imprevu' && (dit === true || TYPES_SERVEUR_TELE.has(a.cibleType) || Object.prototype.hasOwnProperty.call(SERVICES_HS, svc))) {
        const cle = 'hs|svc|' + ip + '|' + svc;
        par.set(cle, { a, cle, genre: 'service', ips: [ip], site: '', svc });
        continue;
      }
      if (t !== 'injoignable') continue;
      if (estRouteur) {
        const site = nomDeSite(a.site || a.cibleSite), cle = 'hs|routeur|' + (site || ip) + '|' + finAdresse(ip);
        if (non) { refus.add(cle); continue; }
        const e = par.get(cle);
        if (!e) par.set(cle, { a, cle, genre: a.cibleType === 'Pare-feu' ? 'pare-feu' : 'routeur', ips: [ip], site });
        else { if (!e.ips.includes(ip)) e.ips.push(ip); if (a.impacts && !e.a.impacts) e.a = a; }   // (l'alerte « site coupé » dit le plus)
        continue;
      }
      if (a.important === true && a.cibleType === 'Equipement reseau') par.set('hs|' + ip, { a, cle: 'hs|' + ip, genre: 'switch', ips: [ip], site: nomDeSite(a.cibleSite) });
      else if (dit === true) par.set('hs|' + ip, { a, cle: 'hs|' + ip, genre: a.cibleType === 'Equipement reseau' ? 'switch' : (TYPES_SERVEUR_TELE.has(a.cibleType) ? 'serveur' : 'equipement'), ips: [ip], site: nomDeSite(a.cibleSite) });
    }
    for (const c of refus) par.delete(c);
    return [...par.values()];
  }
  // (lot 94) le dernier état qui a servi : le clic et la fin des dix minutes recalculent la fenêtre sur LUI (et non sur un
  // autre état) — sinon un équipement pourrait paraître « revenu » à tort, et se rouvrir comme une nouvelle panne
  let hsEtat = null;
  function majHs(etat) {
    if (!cadre || !actif || !etat) return;
    hsEtat = etat;
    const now = Date.now(), jour = !cadre.dataset.nuit, l = equipementsHs(etat);
    let change = false, nouveau = false, du = false;
    for (const x of l) {
      const e = hsVus[x.cle];
      if (!e) { if (jour) { hsVus[x.cle] = { t: now, v: now, r: '' }; nouveau = true; change = true; } continue; }
      // (lot 94, 17/11 : « j'ai re-arrêté un conteneur, je n'ai pas de pop-up ») REVENU puis RETOMBÉ (la télé l'a vu sortir
      // de la liste — « f », plus bas) : une nouvelle panne, la fenêtre se rouvre aussitôt. Avant, il restait « déjà vu »
      // dix minutes après son retour et attendait le rappel du quart d'heure. Un simple rechargement de la télé, lui, ne
      // voit aucun retour : rien ne se rouvre (la mémoire garde son rôle). La nuit, la nouvelle panne attend le matin.
      if (e.f && jour) { delete e.f; nouveau = true; change = true; }
      // un quart d'heure depuis son dernier passage : le rappel est dû (la nuit, il attend le matin)
      if (jour && now - e.t >= RAPPEL_HS) du = true;
      if (now - e.v > 60000) { e.v = now; change = true; }   // (écrit au plus une fois la minute)
    }
    // (lot 87, « les regrouper ») UN événement — un nouvel équipement HS, ou un rappel dû — remet TOUT ce qui est HS en
    // route ensemble : un seul passage de dix minutes, un seul rappel suivant, au lieu d'un compte par équipement
    if (nouveau || du) {
      for (const x of l) { const e = hsVus[x.cle]; if (e) { e.t = now; e.v = now; e.c = 0; e.r = nouveau ? '' : 'rappel'; } }
      change = true;
    }
    // un équipement revenu depuis dix minutes s'oublie ; revenu depuis moins longtemps, son retour est noté (« f ») : s'il
    // retombe, c'est une nouvelle panne (lot 94)
    const presents = new Set(l.map(x => x.cle));
    for (const k of Object.keys(hsVus)) {
      const e = hsVus[k];
      if (!e || !(now - e.v < OUBLI_HS)) { delete hsVus[k]; change = true; }
      else if (!presents.has(k) && !e.f) { e.f = now; change = true; }
    }
    if (change) garderHs();
    // la fenêtre est ouverte tant qu'un passage court (dix minutes, pas fermé d'un clic) : elle montre alors TOUT ce qui est HS,
    // le plus récent d'abord
    const ouverte = jour && l.some(x => { const e = hsVus[x.cle]; return e && now - e.t < DUREE_HS && !e.c; });
    const vues = !ouverte ? [] : l.map(x => Object.assign(x, { t: (hsVus[x.cle] || { t: 0 }).t, r: (hsVus[x.cle] || {}).r || '' }))
      .sort((x, y) => (Date.parse(y.a.depuis || '') || 0) - (Date.parse(x.a.depuis || '') || 0));
    montrerHs(vues);
  }
  /* (lot 267, « une petite pop-up télé quand un serveur a moins de 10 % d'espace sur son C: », puis « pouvoir choisir ce qui nous met
     une pop-up ») LA PETITE FENÊTRE, dans le coin en bas à droite : un disque presque plein dure des jours, il ne doit pas cacher
     le reste. Deux minutes à l'écran, tous les quarts d'heure ; tout de suite pour du nouveau. Prise en charge ou en silence : elle
     ne vient plus. Un clic la ferme jusqu'au rappel. La nuit, et sous une grande fenêtre, elle se tait. */
  const DISQUE_SEUIL = 10, MINI_VUE = 120000, MINI_RAPPEL = 900000, MINI_LIGNES = 3;
  const mini = { t: 0, ferme: false, connus: new Set(), sig: '', minuteur: 0 };
  const cleMini = (a) => String(a.id || a.cible + '|' + a.type);
  function petites(etat) {
    const res = [];
    for (const a of vivesTele(etat)) {
      const cle = a.cible ? popupCle(a) : '';
      if (!cle || cle === 'panne' || cle === 'service' || cle === 'conteneur' || cle === 'boucle' || cle === 'web') continue;   // (lot 269) une boucle : en grand ; (lot 280) une page web aussi
      const dit = popupDit(etat, a.cible, cle), rs = String(a.raison || '');
      // d'office : le C: d'un serveur, sous 10 % ; le reste, si on l'a coché
      if (!(dit == null ? a.type === 'disque-C' && TYPES_SERVEUR_TELE.has(a.cibleType) && a.valeur != null && +a.valeur < DISQUE_SEUIL : dit)) continue;
      const x = { a, cle, ordre: a.gravite === 'critique' ? 0 : 1, plein: null, droite: POPUP_COURT[cle] || '', sous: '' };
      if (/^disque-/.test(cle)) {
        const nom = cle.slice(7) + (cle.length === 8 ? ':' : ''), sous = (/plein sous (\d+ jours?)/.exec(rs) || /plein dans (\d+ jours?)/.exec(rs) || [])[1], reste = (/\(([^()]+?) sur /.exec(rs) || [])[1];
        if (a.type === 'disque-prevision' || a.valeur == null) x.droite = nom + ' bientôt plein';
        else { x.plein = 100 - +a.valeur; x.droite = nom + ' ' + a.valeur + ' % libre'; }
        x.sous = [reste ? reste + ' restants' : '', sous ? 'plein sous ' + sous : ''].filter(Boolean).join(' · ');
      } else x.sous = typeof problemeCourt === 'function' ? problemeCourt(rs) : rs;   // eslint-disable-line no-undef
      res.push(x);
    }
    return res.sort((x, y) => x.ordre - y.ordre || (y.plein || 0) - (x.plein || 0));
  }
  function majMini(etat) {
    const f = cadre && cadre.querySelector('.tl-mini'); if (!f || !actif || !etat) return;
    const now = Date.now(), jour = !cadre.dataset.nuit, l = jour ? petites(etat) : [];
    const grande = cadre.querySelector('.tl-hs:not([hidden]), .tl-panne:not([hidden]), .tl-coupe:not([hidden])');
    if (l.length && !grande && (l.some(x => !mini.connus.has(cleMini(x.a))) || now - mini.t >= MINI_RAPPEL)) { mini.t = now; mini.ferme = false; }
    if (l.length && !grande) mini.connus = new Set(l.map(x => cleMini(x.a)));
    else if (jour && !l.length) mini.connus.clear();
    const ouverte = l.length && !grande && !mini.ferme && now - mini.t < MINI_VUE;
    clearTimeout(mini.minuteur); mini.minuteur = 0;
    if (!ouverte) { if (!f.hidden) { f.hidden = true; f.textContent = ''; } mini.sig = ''; return; }
    mini.minuteur = setTimeout(() => majMini(pourLeMur(etatCourant())), MINI_VUE - (now - mini.t) + 300);
    const sig = JSON.stringify([mini.t, l.map(x => [cleMini(x.a), x.droite, x.sous])]);
    if (sig === mini.sig) return;
    const nouvelle = f.hidden; mini.sig = sig;
    const n = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
    const cles = [...new Set(l.map(x => /^disque-/.test(x.cle) ? 'disque' : x.cle))];
    f.textContent = '';
    f.append(n('p', 'tl-m-titre', cles.length > 1 ? l.length + ' choses à surveiller' : cles[0] === 'disque' ? (l.length > 1 ? l.length + ' disques presque pleins' : 'Disque presque plein') : (POPUP_TITRE[cles[0]] || 'À surveiller')));
    for (const x of l.slice(0, MINI_LIGNES)) {
      const b = n('div', 'tl-m-l'); b.dataset.etat = x.a.gravite === 'critique' ? 'critique' : 'alerte';
      b.append(n('strong', 'tl-m-nom', nomMachine(x.a)), n('span', 'tl-m-pct', x.droite));
      if (x.plein != null) { const j = n('span', 'tl-m-jauge'), i = n('i'); i.style.width = x.plein + '%'; j.append(i); b.append(j); }
      if (x.sous) b.append(n('span', 'tl-m-sous', x.sous));
      f.append(b);
    }
    if (l.length > MINI_LIGNES) f.append(n('p', 'tl-m-sous', 'et ' + (l.length - MINI_LIGNES) + ' autre' + (l.length > MINI_LIGNES + 1 ? 's' : '')));
    f.dataset.etat = l.some(x => x.a.gravite === 'critique') ? 'critique' : 'alerte';
    f.hidden = false;
    f.onclick = () => { mini.ferme = true; majMini(pourLeMur(etatCourant())); };
    if (nouvelle && !(window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches)) f.animate([{ opacity: 0, transform: 'translateY(24px)' }, { opacity: 1, transform: 'none' }], { duration: 320, easing: 'cubic-bezier(.2,.8,.2,1)' });
  }
  /* (lot 261, « quand on a une alerte pop-up à la télé, qu'il montre par intermittence avec l'alerte le plan entier du bâtiment, en
     plein écran, avec les équipements clignotant en rouge, pour pouvoir identifier direct ») tant que la fenêtre est ouverte :
     elle, douze secondes, puis le plan « Branchements » du bâtiment, vingt secondes (un par bâtiment touché, quatre au plus), et
     on recommence. Un plan où rien n'est rouge — un service arrêté, un serveur du datacenter, un équipement dont Phare ne
     connaît pas la prise — n'est pas montré : la fenêtre reste. Un clic ferme tout, comme sur la fenêtre. */
  const TOUR_FENETRE = 12000, TOUR_PLAN = 20000, TOUR_RELIRE = 5000;
  const tour = { cle: '', plans: [], rang: -1, jeton: 0, minuteur: 0, relire: 0 };
  function arreterTour() {
    tour.jeton++; tour.cle = ''; tour.plans = []; tour.rang = -1;
    clearTimeout(tour.minuteur); clearInterval(tour.relire); tour.minuteur = 0; tour.relire = 0;
    const p = cadre && cadre.querySelector('.tl-hs-plan'); if (p) { p.classList.remove('tl-hp-montre'); p.querySelector('.tl-hp-corps').replaceChildren(); }
  }
  function tourHs(vues) {
    const sites = ((hsEtat && hsEtat.inventaire && hsEtat.inventaire.sites) || []).filter(x => !x.dc), plans = new Map();
    for (const x of vues) {
      if (!['switch', 'routeur', 'pare-feu', 'serveur', 'equipement', 'boucle'].includes(x.genre)) continue;
      const s = siteDe(x.a, sites); if (!s) continue;
      const bat = batimentDe(s, sites); if (!plans.has(bat[0].cidr)) plans.set(bat[0].cidr, { site: s, bat });
    }
    const cle = [...plans.keys()].sort().join(',');
    if (cle === tour.cle) return;   // les mêmes bâtiments : le tour continue
    arreterTour(); if (!cle) return;
    tour.cle = cle; tour.plans = [...plans.values()].slice(0, 4);
    const j = tour.jeton; tour.minuteur = setTimeout(() => passer(j), TOUR_FENETRE);
  }
  /* (lot 262, « le plan à la télé, je le veux en clair ») la télé reste sombre, le plan seul est clair : les couleurs du thème clair
     (les variables de la racine, dans app.css) sont reposées sur son cadre — changer le thème de toute la page, deux fois par
     minute, redessinerait aussi la carte. Celles du mode daltonien, s'il est choisi, par-dessus. */
  function eclaircir(boite) {
    if (boite.dataset.clair) return;
    const c = document.documentElement.dataset.couleurs, sels = [':root', ':root[data-theme="light"]'].concat(c ? [':root[data-couleurs="' + c + '"]'] : []);
    for (const f of document.styleSheets) {
      let regles = []; try { regles = f.cssRules; } catch (e) { continue; }   // une feuille d'ailleurs
      for (const r of regles) {
        if (!r.selectorText || !r.style || !r.selectorText.split(',').some(x => sels.includes(x.trim().replace(/'/g, '"')))) continue;
        for (const p of r.style) if (p.startsWith('--')) { boite.style.setProperty(p, r.style.getPropertyValue(p)); boite.dataset.clair = '1'; }
      }
    }
  }
  // le plan d'un bâtiment, à jour, dans son cadre ; vrai s'il montre quelque chose de tombé
  async function poserPlanHs(p, j) {
    const boite = cadre.querySelector('.tl-hs-plan'), corps = boite.querySelector('.tl-hp-corps');
    eclaircir(boite);
    const eqs = [].concat(...await Promise.all(p.bat.map(x => lirePlan(x.cidr, 4000))));
    const details = new Map();
    await Promise.all(eqs.filter(x => x.type === 'Equipement reseau').map(async x => { const d = await lireDetailSwitch(x.ip).catch(() => null); if (d) details.set(x.ip, d); }));   // eslint-disable-line no-undef
    if (j !== tour.jeton) return false;
    const site = p.bat.length > 1 && window.PhareSite ? window.PhareSite.siteBatiment(p.bat) : p.site;
    const v = window.PhareSite && window.PhareSite.planMur ? window.PhareSite.planMur(site, p.bat, eqs, details, () => { if (j === tour.jeton) poserPlanHs(p, j); }) : null;
    if (!v) return false;
    if (corps.firstElementChild !== v || corps.childElementCount !== 1) {
      const t = boite.querySelector('.tl-hp-tete'), h = document.createElement('h2'), q = document.createElement('span');
      h.textContent = site.nom; q.textContent = 'plan du réseau'; t.replaceChildren(h, q);
      corps.replaceChildren(v);
      await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 500))));   // (mesuré, posé, câblé)
      if (j !== tour.jeton) return false;
    }
    return !!v.querySelector('.bx-panne, .bx-impacte, .bx-boucle');
  }
  async function passer(j) {
    if (j !== tour.jeton || !cadre) return;
    const boite = cadre.querySelector('.tl-hs-plan');
    clearInterval(tour.relire); tour.relire = 0;
    let ok = false;
    while (!ok && ++tour.rang < tour.plans.length) {
      // d'un plan au suivant, la fenêtre revient le temps de le préparer
      boite.classList.remove('tl-hp-montre');
      try { ok = await poserPlanHs(tour.plans[tour.rang], j); } catch (e) { ok = false; }
      if (j !== tour.jeton) return;
    }
    if (ok) {
      boite.classList.add('tl-hp-montre');
      const p = tour.plans[tour.rang];
      tour.relire = setInterval(() => { poserPlanHs(p, j).catch(() => { /* la lecture suivante */ }); }, TOUR_RELIRE);
      tour.minuteur = setTimeout(() => passer(j), TOUR_PLAN);
    } else {
      tour.rang = -1; boite.classList.remove('tl-hp-montre');
      tour.minuteur = setTimeout(() => passer(j), TOUR_FENETRE);
    }
  }
  // (lot 269) ce qu'une alerte de boucle dit, en court : « ports 19 et 20 câblés l'un sur l'autre », « port 4 bloqué par le spanning-tree »
  function boucleDite(a) {
    const court = (x) => (/(\d+)\s*$/.exec(x) || ['', x])[1], rs = String(a.raison || ''), m = /^Ports (.+?) et (.+?) câblés/.exec(rs);   // (« Gi1/0/19 » : 19, comme sur le plan)
    if (m) return 'ports ' + court(m[1]) + ' et ' + court(m[2]) + ' câblés l’un sur l’autre';
    const dble = /^Boucle avec (.+?) : /.exec(rs), ann = /^Boucle entre (.+?) : /.exec(rs);   // (lot 270) entre switchs
    if (dble) return 'plusieurs câbles vers ' + dble[1];
    if (ann) return 'anneau entre ' + ann[1];
    const num = (/^port-(?:boucle|stp)-(.+)$/.exec(String(a.type || '')) || [])[1] || '';
    return 'port ' + num + (/^port-stp-/.test(String(a.type || '')) ? ' bloqué par le spanning-tree' : ' : un câble revient sur ce même switch');
  }
  function montrerHs(vues) {
    const f = cadre.querySelector('.tl-hs'); if (!f) return;
    clearTimeout(hsMinuteur); hsMinuteur = 0;
    tourHs(vues);   // (lot 261)
    if (!vues.length) { clearInterval(hsPages); hsPages = 0; if (!f.hidden) { f.hidden = true; f.textContent = ''; } hsSig = ''; return; }
    const fin = Math.max(...vues.map(x => x.t)) + DUREE_HS;
    hsMinuteur = setTimeout(() => majHs(hsEtat || pourLeMur(etatCourant())), Math.max(1000, fin - Date.now() + 500));
    // le même contenu : rien ne se refait (la barre continue de se vider)
    const sig = JSON.stringify(vues.map(x => [x.cle, x.t, x.r, x.genre, x.ips, x.a.depuis, x.a.cibleNom, x.a.impacts || 0, x.a.importance || '', (x.a.cibleRoles || []).join(','), !!x.boucle, x.projet || '', x.genre === 'boucle' ? x.a.raison : '']));
    if (sig === hsSig && !f.hidden) return;
    const nouvelle = f.hidden;
    hsSig = sig;
    clearInterval(hsPages); hsPages = 0;   // le défilement des pages repart avec le nouveau contenu
    const n = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
    const boite = n('div', 'tl-p-boite'), corps = n('div', 'tl-p-corps');
    // l'en-tête dit la famille quand elle est unique (« Routeur HS », « 3 serveurs HS »), sinon « N équipements HS »
    const genres = [...new Set(vues.map(x => x.genre))], mono = genres.length === 1, mots = GENRES_HS[genres[0]] || ['équipement', 'équipements'];
    // (lot 90) un service est « arrêté », pas « HS » ; mêlé à des équipements, on parle de pannes
    // (lot 91) un conteneur aussi : « arrêté » (ou « en panne » quand l'un redémarre en boucle)
    const enPanne = vues.some(x => x.boucle);
    const titre = mono && genres[0] === 'service' ? (vues.length > 1 ? vues.length + ' services arrêtés' : 'Service arrêté')
      : mono && genres[0] === 'conteneur' ? (vues.length > 1 ? vues.length + ' conteneurs ' + (enPanne ? 'en panne' : 'arrêtés') : (enPanne ? 'Conteneur en panne' : 'Conteneur arrêté'))
      : mono && genres[0] === 'intrus' ? (vues.length > 1 ? vues.length + ' appareils inconnus' : 'Appareil inconnu') + ' dans le LAN des serveurs'   // (lot 104)
      : mono && genres[0] === 'boucle' ? (vues.length > 1 ? vues.length + ' boucles' : 'Boucle') + ' sur le réseau'   // (lot 269)
      : mono && genres[0] === 'web' ? (vues.length > 1 ? vues.length + ' pages web injoignables' : 'Page web injoignable')   // (lot 280)
      : mono ? (vues.length > 1 ? vues.length + ' ' + mots[1] + ' HS' : mots[0].charAt(0).toUpperCase() + mots[0].slice(1) + ' HS')
      : vues.length + (genres.includes('boucle') ? ' pannes en cours' : genres.includes('intrus') ? ' alertes critiques' : (genres.includes('service') || genres.includes('conteneur') || genres.includes('web') ? ' pannes critiques' : ' équipements HS'));
    const sur = n('p', 'tl-p-sur'); sur.append(n('span', 'tl-p-g', '✕'), n('span', null, titre));
    if (vues.some(x => x.r)) sur.append(n('span', 'tl-p-rappel', mono && (genres[0] === 'intrus' || genres[0] === 'boucle') ? '· toujours là' : '· toujours HS'));
    const plur = (k, s, p) => k > 1 ? p : s;
    const ligne = (x, grand) => {
      const a = x.a, roles = (a.cibleRoles || []).slice(0, 3).join(' · '), mot = (GENRES_HS[x.genre] || ['équipement'])[0];
      const routeur = x.genre === 'routeur' || x.genre === 'pare-feu';
      const service = x.genre === 'service' ? (SERVICES_HS[x.svc] || { nom: String(a.raison || '').replace(/^Service arrêté : /, '').replace(/\s*\([^()]*\)\s*$/, '') || x.svc, effet: '' }) : null;   // (lot 90)
      const docker = x.genre === 'conteneur';                               // (lot 91)
      const intrus = x.genre === 'intrus';                                  // (lot 104)
      const boucle = x.genre === 'boucle';                                  // (lot 269)
      const web = x.genre === 'web' ? pageDe(a) : null;                     // (lot 280)
      // le nom : celui de la machine ; pour un routeur, le SITE qu'il dessert (son nom à lui ne dit rien : « 10.10.26.150 ») ;
      // pour un service, ce qu'il fait (le serveur qui le porte vient juste dessous) ; pour un conteneur, son nom ; pour une
      // page web, son adresse
      const nom = web ? web.nom : (service ? service.nom : (docker ? x.dk : (routeur && x.site ? x.site : nomMachine(a))));
      const bloc = n('div', grand ? 'tl-hs-un' : 'tl-hs-l');
      bloc.append(n(grand ? 'h2' : 'p', grand ? 'tl-p-nom' : 'tl-hs-nom', nom));
      const q = n('p', 'tl-p-quand'), debut = Date.parse(a.depuis || '') || 0, avant = web ? 'injoignable ' : intrus ? 'repéré ' : boucle ? 'en boucle ' : (service || (docker && !x.boucle) ? 'arrêté ' : (docker ? 'en panne ' : 'HS '));
      if (debut) { const d = n('span', 'tl-p-depuis', avant + texteDepuis(debut)); d.dataset.debut = debut; d.dataset.avant = avant; q.append(d); }
      q.append(n('span', null, x.ips.join(' · ')));
      // ce qui compte pour cette famille : ce que porte le serveur, l'étendue de la coupure d'un routeur, pourquoi un switch
      // est important, ce qu'un service arrêté empêche
      const impacts = routeur && a.impacts ? 'site coupé : ' + a.impacts + ' ' + plur(a.impacts, 'équipement injoignable', 'équipements injoignables') : '';
      // (lot 260) choisi dans sa fiche : ni rôle ni importance à dire, son site
      const lieu = (x.genre === 'equipement' || (x.genre === 'switch' && !a.importance)) ? (x.site || '') : '';
      const pourquoi = x.genre === 'switch' && a.importance ? a.importance + (x.site ? ' · ' + x.site : '') : lieu;
      const plus = web ? nomMachine(a) + (roles ? ' · ' + roles : '') : intrus ? 'à vérifier, ou à classer s’il est légitime' : boucle ? (x.site || '') : (x.genre === 'serveur' ? roles : (routeur ? impacts : (service ? service.effet : (docker ? x.projet : pourquoi))));
      const etat = web ? 'injoignable' + (web.cause ? ' : ' + web.cause : '') : intrus ? 'ni nom, ni type reconnu' : boucle ? boucleDite(a) : (service ? 'arrêté sur ' + nomMachine(a) : (docker ? (x.boucle ? 'redémarre en boucle' : 'arrêté') + ' sur ' + HOTE_DOCKER : 'ne répond plus'));
      if (grand) {
        bloc.append(n('p', 'tl-p-etat', web ? 'La page ne s’affiche plus' + (web.cause ? ' : ' + web.cause : '') : intrus ? 'Appareil non identifié : ni nom, ni type reconnu' : boucle ? 'Boucle : ' + boucleDite(a) : (service ? 'Service arrêté sur ' + nomMachine(a) : (docker ? (x.boucle ? 'Redémarre en boucle sur ' : 'Conteneur arrêté sur ') + HOTE_DOCKER : 'Ne répond plus au ping'))));
        if (plus) { const e = n('p', 'tl-p-touche'); e.append(n('span', 'tl-p-lib', web ? 'Serveur : ' : intrus ? 'Que faire : ' : boucle ? 'Site : ' : (x.genre === 'serveur' ? 'Il porte : ' : (docker ? 'Application : ' : (routeur || service ? 'Conséquence : ' : (lieu ? 'Site : ' : 'Il compte : '))))), plus); bloc.append(e); }
        else if (routeur && x.site) { const e = n('p', 'tl-p-touche'); e.append(n('span', 'tl-p-lib', mot.charAt(0).toUpperCase() + mot.slice(1) + ' du site ' + x.site)); bloc.append(e); }
        bloc.append(q);
      } else {
        const m = n('p', 'tl-hs-etat'); m.append((mono ? '' : mot + ' · ') + etat + (plus ? ' · ' + plus : '')); bloc.append(m, q);
      }
      return bloc;
    };
    const calme = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (vues.length === 1) corps.append(ligne(vues[0], true));
    else {
      // (lot 87) au-delà de cinq lignes, des PAGES qui défilent d'elles-mêmes (toutes les 5 s) : tout ce qui est HS passe à
      // l'écran, plutôt qu'un « et N autres » qu'on ne lit pas. Les pages sont équilibrées (7 → 4 + 3, 12 → 4 + 4 + 4).
      const nbPages = Math.ceil(vues.length / TAILLE_PAGE_HS), taille = Math.ceil(vues.length / nbPages);
      const pages = []; for (let i = 0; i < vues.length; i += taille) pages.push(vues.slice(i, i + taille));
      const liste = n('div', 'tl-hs-liste');
      if (taille >= 4) liste.dataset.dense = '1';   // quatre lignes ou plus par page : plus serrées, pour que cinq tiennent
      const remplir = (k) => { liste.textContent = ''; for (const x of pages[k]) liste.append(ligne(x, false)); };
      remplir(0); corps.append(liste);
      if (pages.length > 1) {
        const pg = n('span', 'tl-hs-pg', '1 / ' + pages.length); pg.setAttribute('aria-live', 'off'); sur.append(pg);
        let k = 0;
        hsPages = setInterval(() => {
          k = (k + 1) % pages.length; remplir(k); pg.textContent = (k + 1) + ' / ' + pages.length;
          if (!calme) liste.animate([{ opacity: 0.15 }, { opacity: 1 }], { duration: 260, easing: 'ease-out' });
        }, PAGE_HS_MS);
      }
    }
    const pied = n('div', 'tl-p-pied');
    pied.append(n('span', 'tl-p-reste', 'Cette fenêtre se ferme à ' + heureDe(fin) + ' (ou au clic) et revient à ' + heureDe(fin - DUREE_HS + RAPPEL_HS) + (mono && genres[0] === 'boucle' ? ' si la boucle dure' : ' si la panne dure') + ' · touche H : la rouvrir · la prise en charge dans Phare la ferme · l’alerte reste dans « À traiter »'));
    const piste = n('span', 'tl-p-piste'), barre = n('i', 'tl-p-barre'); piste.setAttribute('aria-hidden', 'true'); piste.append(barre);
    boite.append(sur, corps, pied, piste);
    f.textContent = ''; f.append(boite); f.dataset.etat = 'critique';
    f.hidden = false;
    // un clic la ferme jusqu'au rappel (l'alerte reste ; le rappel garde son heure : un quart d'heure après le début de ce passage)
    f.onclick = () => { for (const y of vues) if (hsVus[y.cle]) hsVus[y.cle].c = 1; garderHs(); majHs(hsEtat || pourLeMur(etatCourant())); };
    cadre.querySelector('.tl-hs-plan').onclick = f.onclick;   // (lot 261)
    const reste = Math.max(0, fin - Date.now());
    barre.animate([{ transform: 'scaleX(' + Math.min(1, reste / DUREE_HS).toFixed(4) + ')' }, { transform: 'scaleX(0)' }], { duration: Math.max(1, reste), easing: 'linear', fill: 'forwards' });
    if (nouvelle && !calme) boite.animate([{ opacity: 0, transform: 'scale(.94)' }, { opacity: 1, transform: 'none' }], { duration: 380, easing: 'cubic-bezier(.2,.8,.2,1)' });
  }

  /* ---- (lot 284, 22/12, « j'aime bien le A avec les ajouts et tout ») LES DEUX VISAGES DE LA TÉLÉ.
     Au repos — rien de coupé —, la vue d'ensemble devient un tableau d'ambiance : le bandeau du littoral de l'accueil (bonjour.js :
     l'heure, le temps qu'il fait), un grand « Tout fonctionne », l'heure, les chiffres du parc, ce qui reste à traiter (résumé par
     famille), ce qui a été rétabli depuis 24 h, la disponibilité des liaisons sur 30 jours et la frise des coupures du jour. Dès
     qu'un équipement est coupé — ce qui ouvre la grande fenêtre (equipementsHs, prises en charge comprises : une panne prise en
     charge reste une panne) —, la colonne de gauche montre la panne en grand, avec une liste courte, à côté de la carte.
     L'en-tête dit enfin la vérité : rouge pour une panne, vert sinon (deux avis PHP critiques faisaient « Incident en cours »
     des semaines durant). Une panne qui se termine : les bords de l'écran passent au vert, « Rétabli à… » un quart d'heure.
     La visite des sites, l'écran de nuit, les grandes fenêtres : inchangés. */
  const GENRES_PANNE = new Set(['serveur', 'routeur', 'pare-feu', 'switch', 'equipement', 'service', 'conteneur', 'web', 'boucle']);
  const noeud = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
  const selon = (k, s, p) => (k > 1 ? p : s);
  // (ADRIA, 23/12, « à l'ADRIA je n'ai qu'un seul site ») des réseaux qui s'appellent tous « VLAN … » sont ceux d'un même bâtiment :
  // on dit VLAN, pas sites
  const tousVlan = (l) => l.length > 0 && l.every(x => /^vlan\b/i.test(String((x && (x.nom || x.site)) || '')));
  const majuscule = (s) => { s = String(s || ''); return s.charAt(0).toUpperCase() + s.slice(1); };
  // (des espaces insécables : « 16 h 24 » ne se coupe pas en fin de ligne)
  const hFr = (t) => { const d = new Date(t); return d.getHours() + '\u00a0h\u00a0' + deux(d.getMinutes()); };
  const hDec = (h) => { let H = Math.floor(h), m = Math.round((h - H) * 60); if (m === 60) { H++; m = 0; } return H + '\u00a0h\u00a0' + deux(m); };
  // « 9 s », « 7 min », « 3 h 05 », « 4 jours »
  const dureeCourte = (s) => {
    s = Math.max(0, Math.round(s)); if (s < 60) return s + '\u00a0s';
    const m = Math.round(s / 60); if (m < 60) return m + '\u00a0min';
    const h = Math.floor(m / 60); return h < 48 ? h + '\u00a0h' + (m % 60 ? '\u00a0' + deux(m % 60) : '') : Math.floor(h / 24) + '\u00a0jours';
  };
  // « aujourd'hui à 11 h 34 », « hier à 16 h 24 », « le 20 décembre à 9 h 05 »
  const quandFr = (t) => {
    const x = new Date(t), j0 = new Date(), ecart = Math.round((new Date(j0.getFullYear(), j0.getMonth(), j0.getDate()) - new Date(x.getFullYear(), x.getMonth(), x.getDate())) / 864e5);
    return (ecart === 0 ? 'aujourd’hui' : ecart === 1 ? 'hier' : 'le ' + x.toLocaleDateString('fr-FR', { day: 'numeric', month: 'long' })) + ' à ' + hFr(x);
  };
  const depuisCourt = (t) => { const d = Date.parse(t || ''); if (!d) return ''; const s = (Date.now() - d) / 1000; return s > 2 * 86400 ? 'depuis le ' + new Date(d).toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) : 'depuis ' + dureeCourte(s); };
  const pctFr = (p) => (p >= 99.995 ? '100' : (Math.floor(p * 100) / 100).toFixed(2).replace('.', ',')) + ' %';
  const raisonCourte = (a) => {
    const r = typeof problemeCourt === 'function' ? problemeCourt(a.raison) : String(a.raison || '').replace(/\s*→.*$/, '').replace(/\s*\([^)]*\)/g, '');   // eslint-disable-line no-undef
    return String(r || a.type || 'Alerte').trim();
  };
  const ouEst = (a) => [nomMachine(a), nomDeSite(a.cibleSite)].filter(Boolean).join(' · ');

  // ce que la télé dit d'une panne (la même lecture que la grande fenêtre, montrerHs) : le nom, le site, ce qui se passe, ce que cela touche
  function direPanne(x) {
    const a = x.a, routeur = x.genre === 'routeur' || x.genre === 'pare-feu', docker = x.genre === 'conteneur';
    const service = x.genre === 'service' ? (SERVICES_HS[x.svc] || { nom: String(a.raison || '').replace(/^Service arrêté : /, '').replace(/\s*\([^()]*\)\s*$/, '') || x.svc, effet: '' }) : null;
    const web = x.genre === 'web' ? pageDe(a) : null;
    const nom = web ? web.nom : (service ? service.nom : (docker ? x.dk : (routeur && x.site ? x.site : nomMachine(a))));
    const site = routeur ? '' : (x.site || nomDeSite(a.cibleSite));
    const etat = web ? 'page injoignable' + (web.cause ? ' : ' + web.cause : '') : x.genre === 'boucle' ? 'boucle : ' + boucleDite(a)
      : service ? 'arrêté sur ' + nomMachine(a) : docker ? (x.boucle ? 'redémarre en boucle' : 'arrêté') + ' sur ' + HOTE_DOCKER
        : routeur ? (a.cibleType === 'Pare-feu' ? 'le pare-feu' : 'le routeur') + ' ne répond plus'
          : /^Déconnecté du contrôleur/i.test(String(a.raison || '')) ? 'déconnecté du contrôleur UniFi' : 'ne répond plus';
    const roles = (a.cibleRoles || []).slice(0, 3).join(' · ');
    const [lib, plus] = x.genre === 'serveur' && roles ? ['Il porte', roles]
      : routeur && a.impacts ? ['Conséquence', 'site coupé, ' + a.impacts + ' ' + selon(a.impacts, 'équipement injoignable', 'équipements injoignables')]
        : service && service.effet ? ['Conséquence', service.effet]
          : docker && x.projet ? ['Application', x.projet]
            : x.genre === 'switch' ? (a.importance ? ['Il compte', a.importance] : ['Conséquence', 'les appareils branchés derrière lui sont sans réseau']) : ['', ''];
    return { nom, site, etat, lib, plus };
  }
  // ce qui est en panne, ce qui ne répond plus sans être une panne (une imprimante), ce qui reste à traiter
  function lireVisage(etat) {
    const pannes = equipementsHs(etat, true).filter(x => GENRES_PANNE.has(x.genre))
      .sort((x, y) => (Date.parse(y.a.depuis || '') || 0) - (Date.parse(x.a.depuis || '') || 0));
    const dePanne = new Set(pannes.map(x => cleAlerte(x.a))), ipsPanne = new Set([].concat(...pannes.map(x => x.ips.map(String))));
    // (un routeur a deux adresses, deux alertes : la panne n'en garde qu'une, l'autre ne va pas dans « à traiter »)
    const aTraiter = vivesTele(etat).filter(a => !dePanne.has(cleAlerte(a)) && !(a.type === 'injoignable' && ipsPanne.has(String(a.cible))));
    const muets = aTraiter.filter(a => a.gravite === 'critique' && a.type === 'injoignable');
    const mondiales = pannesDe(etat).map(x => x.s.nom).filter((v, i, l) => v && l.indexOf(v) === i);
    return { pannes, muets, mondiales, aTraiter };
  }
  // les familles de « à traiter », dans l'ordre où la télé les dit
  const FAMILLES = [
    ['muet', (t) => t === 'injoignable', 'appareil qui ne répond plus', 'appareils qui ne répondent plus'],
    ['disque', (t) => /^(disque|compteur-Occupation)/.test(t), 'disque presque plein', 'disques presque pleins'],
    ['securite', (t) => /^(infra-VERSION|infra-CERT|suspect|hors-support|certificat)/.test(t), 'avis de sécurité', 'avis de sécurité'],
    ['reseau', (t) => /^(unifi-|ports?-|lien-|instable|wifi-|poe|infra-TEL-|infra-RESEAU)/.test(t), 'liaison ou port à surveiller', 'liaisons ou ports à surveiller'],
    ['impr', (t) => /^(impr-|conso-)/.test(t), 'imprimante à recharger', 'imprimantes à recharger'],
    ['autre', () => true, 'autre point', 'autres points']
  ];
  const familleDe = (a) => FAMILLES.find(f => f[1](String(a.type || '')))[0];
  function parFamille(l) { const p = {}; for (const a of l) (p[familleDe(a)] = p[familleDe(a)] || []).push(a); return p; }
  // la liste courte : ce qui ne répond plus et les disques un par un, une ligne par famille pour la sécurité et le réseau, le reste
  function lignesATraiter(v, max) {
    const p = parFamille(v.aTraiter), L = [];
    const crit = (l) => (l || []).slice().sort((x, y) => (y.gravite === 'critique') - (x.gravite === 'critique'));
    const une = (a) => ({ g: a.gravite === 'critique' ? 'critique' : 'alerte', titre: raisonCourte(a), sous: ouEst(a), droite: depuisCourt(a.depuis) });
    for (const a of crit(p.muet).concat(crit(p.disque))) L.push(une(a));
    for (const [f, mot, un, pluriel] of [['securite', 'Sécurité', 'avis à corriger', 'avis à corriger'], ['reseau', 'Réseau', 'liaison ou port à surveiller', 'liaisons ou ports à surveiller']]) {
      const l = p[f]; if (!l) continue;
      const noms = [...new Set(l.map(nomMachine))];
      L.push({ g: l.some(a => a.gravite === 'critique') ? 'critique-doux' : 'alerte', titre: mot + ' · ' + l.length + ' ' + selon(l.length, un, pluriel), sous: noms.slice(0, 3).join(', ') + (noms.length > 3 ? '…' : ''), droite: '' });
    }
    for (const a of crit((p.impr || []).concat(p.autre || []))) L.push(une(a));
    return { liste: L.slice(0, max), reste: Math.max(0, L.length - max) };
  }
  function listeCourte(v, max, titre) {
    const s = noeud('section', 'tl-l');
    const h = noeud('h2', 'tl-l-titre'); h.append(noeud('span', null, titre), noeud('small', null, String(v.aTraiter.length))); s.append(h);
    const { liste, reste } = lignesATraiter(v, max);
    if (!liste.length) s.append(noeud('p', 'tl-l-vide', '✓ Rien d’autre à traiter'));
    for (const x of liste) {
      const li = noeud('div', 'tl-l-ligne'); li.dataset.g = x.g;
      li.append(noeud('span', 'tl-l-puce', x.g === 'critique' ? '✕' : '!'));
      const t = noeud('div', 'tl-l-txt'); t.append(noeud('b', null, x.titre), noeud('span', null, x.sous)); li.append(t);
      if (x.droite) li.append(noeud('span', 'tl-l-droite', x.droite));
      s.append(li);
    }
    if (reste) s.append(noeud('p', 'tl-l-reste', '+ ' + reste + ' ' + selon(reste, 'autre', 'autres') + ' dans Phare'));
    return s;
  }

  /* les données du jour, lues à part (le serveur les met en cache ; la télé y a accès sans connexion) : les incidents des dernières
     24 heures (frise, rétablis), toutes les cinq minutes ; le résumé sur 30 jours (liaisons des sites), tous les quarts d'heure */
  const journee = { t: 0, d: null, enCours: false }, dispo30 = { t: 0, d: null, enCours: false };
  async function lireDonnees(o, url, age) {
    // (un échec se retente au bout d'une minute, pas à chaque état)
    if (o.enCours || Date.now() - o.t < (o.d ? age : 60000) || (cadre && cadre.dataset.nuit)) return;
    o.enCours = true; o.t = Date.now();
    try { const r = await fetch(url, { cache: 'no-store', credentials: 'same-origin' }); if (r.ok) { const j = await r.json(); if (j && !j.erreur) o.d = j; } } catch (e) { /* la dernière lecture reste */ }
    o.enCours = false;
    if (o.d && actif && visageEtat) majVisages(visageEtat);
  }
  // une coupure : ne plus répondre, un service ou un conteneur arrêté, une page web muette — critiques (le type, depuis le lot 284 ;
  // un serveur plus ancien ne le donne pas : la raison suffit)
  const RE_COUPURE = /^(Injoignable|Site .+ coupé|Service arrêté|Conteneur « .+ » (arrêté|mort)|Ne répond plus|Déconnecté du contrôleur|Page web injoignable)/;
  const estCoupure = (i) => i.gravite === 'critique' && (i.type ? (i.type === 'injoignable' || i.type === 'page-web' || /^service-(?!imprevu)/.test(i.type) || /^infra-DOCKER(?!liste)/.test(i.type) || /^infra-(TEL|REF)-/.test(i.type)) : RE_COUPURE.test(String(i.raison || '')));
  const nomIncident = (i) => court(String(i.nom || '').replace(/\s+\d+\.\d+\.\d+\.\d+$/, '')) || String(i.ip || '');
  // les coupures des dernières 24 h (et celles encore en cours), plus les pannes que l'état montre et que la liste n'a pas encore
  function coupuresJour(v) {
    const t0 = Date.now() - 864e5, l = [];
    for (const i of ((journee.d && journee.d.incidents) || [])) {
      if (!estCoupure(i)) continue;
      const deb = Date.parse(i.debut || ''), fin = i.enCours ? null : Date.parse(i.fin || '');
      if (!deb || (fin !== null && (!fin || fin < t0))) continue;
      // (un appareil oublié, muet depuis des semaines, n'est pas une coupure du jour : en cours depuis plus de 24 h, il n'y entre
      // que s'il est une panne que l'état montre — ajoutée plus bas)
      if (fin === null && deb < t0) continue;
      l.push({ deb, fin, nom: nomIncident(i), site: nomDeSite(i.site), ip: String(i.ip || '') });
    }
    for (const x of v.pannes) {
      if (l.some(e => e.fin === null && x.ips.includes(e.ip))) continue;
      const d = direPanne(x), deb = Date.parse(x.a.depuis || '') || Date.now();
      l.push({ deb, fin: null, nom: d.nom, site: d.site, ip: x.ips[0] });
    }
    return l.sort((a, b) => a.deb - b.deb);
  }
  // une ligne par appareil : ses coupures regroupées
  function regrouper(evts) {
    const g = [];
    for (const e of evts) {
      const cle = e.nom + '|' + e.site, x = g.find(y => y.cle === cle && (y.fin !== null || e.fin !== null));
      if (x) { x.evts.push(e); if (e.fin === null) x.fin = null; } else g.push({ cle, nom: e.nom, site: e.site, ip: e.ip, fin: e.fin, evts: [e] });
    }
    return g;
  }

  /* ---- les rétablis : une panne qui sort de la liste, son alerte disparue (pas seulement mise en silence) */
  const RETOUR_MS = 900000;
  const retours = { connus: new Map(), liste: [], pret: false };
  function suivreRetours(etat, v) {
    const now = Date.now(), vus = new Map(v.pannes.map(x => [x.cle, x]));
    let nouveau = false;
    if (retours.pret && !cadre.dataset.perdu) {
      for (const [cle, y] of retours.connus) {
        if (vus.has(cle) || (etat.alertes || []).some(a => cleAlerte(a) === y.cleA)) continue;
        retours.liste.unshift({ nom: y.nom, site: y.site, debut: y.debut, fin: now }); nouveau = true;
      }
    }
    retours.connus = new Map([...vus].map(([cle, x]) => { const d = direPanne(x); return [cle, { nom: d.nom, site: d.site, debut: Date.parse(x.a.depuis || '') || now, cleA: cleAlerte(x.a) }]; }));
    retours.pret = true;
    retours.liste = retours.liste.filter(r => now - r.fin < RETOUR_MS).slice(0, 3);
    if (nouveau) { signalerRetour(); journee.t = 0; }   // (et la liste du jour relue : la coupure refermée y entre)
  }
  // les bords de l'écran, en vert, quatre battements (pas de son : une bonne nouvelle n'a pas à faire sursauter)
  function signalerRetour() {
    const s = cadre && cadre.querySelector('.tl-signal'); if (!s || cadre.dataset.nuit) return;
    s.dataset.etat = 'ok';
    const reduit = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
    for (const b of s.children) {
      if (b._a) b._a.cancel();
      b._a = b.animate(reduit ? [{ opacity: 0.8 }, { opacity: 0 }] : [{ opacity: 0.1 }, { opacity: 0.9 }], { duration: reduit ? 3000 : 900, iterations: reduit ? 1 : 4, direction: 'alternate', easing: 'ease-in-out' });
    }
  }
  // ce qui se dit sous « Tout fonctionne » : un retour récent, une panne chez un éditeur, un appareil qui ne répond plus
  function notesCalme(v) {
    const n = [], r = retours.liste[0];
    if (r) n.push({ e: 'ok', t: 'Rétabli à ' + heureDe(r.fin) + ' : ' + r.nom + (r.site ? ' (' + r.site + ')' : '') + ', après ' + dureeCourte((r.fin - r.debut) / 1000) + ' de coupure' });
    if (v.mondiales.length) n.push({ e: 'alerte', t: 'Panne chez ' + v.mondiales.slice(0, 2).join(' et ') + ' : l’éditeur, pas notre réseau' });
    if (v.muets.length) {
      const m = v.muets[0], noms = [...new Set(v.muets.map(nomMachine))];
      n.push({ e: 'alerte', t: v.muets.length === 1 ? ouEst(m) + ' ne répond plus' : v.muets.length + ' appareils ne répondent plus : ' + noms.slice(0, 2).join(', ') + (noms.length > 2 ? '…' : '') });
    }
    return n.slice(0, 2);
  }

  /* ---- l'en-tête : la météo de Quimper et le soleil, à côté de l'heure (le même relevé que l'encart de l'accueil) */
  function blocMeteo(m, cls) {
    const b = noeud('div', cls);
    const ic = noeud('span', 'tl-me-ic'); ic.setAttribute('aria-hidden', 'true'); ic.innerHTML = m.icone; b.append(ic);   // (SVG fixe de bonjour.js, sans donnée)
    const t = noeud('div', 'tl-me-txt');
    t.append(noeud('b', null, m.K ? m.lieu + (m.K.temp === null ? '' : ' ' + Math.round(m.K.temp) + ' °C') + ' · ' + m.K.mot : m.lieu));
    t.append(noeud('span', null, 'soleil ' + hDec(m.soleil.lever) + ' → ' + hDec(m.soleil.coucher)));
    b.append(t);
    return b;
  }
  let meteoSig = '';
  function majMeteoTete(etat) {
    const box = cadre && cadre.querySelector('.tl-meteo'); if (!box) return;
    const m = window.PhareBonjour && window.PhareBonjour.decor ? window.PhareBonjour.decor(etat) : null;
    if (!m) { box.hidden = true; meteoSig = ''; return; }
    const sig = [m.p, m.K ? [m.K.code, m.K.temp === null ? '' : Math.round(m.K.temp)].join(',') : '', hDec(m.soleil.lever), hDec(m.soleil.coucher)].join('|');
    if (sig !== meteoSig) { meteoSig = sig; box.replaceChildren(...blocMeteo(m, 'tl-me').childNodes); }
    box.hidden = false;
  }

  /* ---- l'écran calme */
  let visageEtat = null;
  const sigs = {};
  // une partie ne se refait que si ce qu'elle montre a changé (la télé dessine sans carte graphique : pas de repeinture pour rien)
  function poser(cle, box, donnees, faire) { const s = JSON.stringify(donnees); if (sigs[cle] === s || !box) return; sigs[cle] = s; faire(box); }
  let bandeCle = '', bandeNum = 0;
  const CIEL_BANDE = 140;   // (en unités du paysage, large de 1300 : le bandeau de 38 vh sur 16/9 en demande 128)
  /* (ADRIA, 23/12, « sur la télé je veux aussi le style panorama ») le paysage choisi dans Réglages › Télé : le littoral, dessiné, ou le
     panorama, l'image du moment (bonjour.js, photoDe). Elle est chargée et décodée avant de remplacer l'autre : rien ne clignote. */
  const panoramaTele = () => { const e = visageEtat || etatCourant(); return !!e && e.telePaysage === 'panorama'; };
  let photoTele = '';
  function poserPanorama(dec, m) {
    let sc = dec.querySelector(':scope > .bj-scene');
    if (!sc) { sc = noeud('div', 'bj-scene'); photoTele = ''; }
    dec.innerHTML = m.chute(); dec.prepend(sc);
    const PB = window.PhareBonjour;
    if (m.photo === photoTele) { if (PB && PB.vent) PB.vent(sc, m.K); return; }
    const nom = photoTele = m.photo, img = document.createElement('img'); img.className = 'bj-photo bj-la'; img.alt = '';
    // (24/12) les ailes du moulin tournent ici aussi, par crans comme au littoral (tele.css) : le reste de l'image ne bouge pas
    const la = () => {
      if (photoTele !== nom) return;
      const cal = PB && PB.animer ? PB.animer(img, nom, m.K, true) : null;
      if (cal) cal.classList.add('bj-la');
      sc.replaceChildren(...(cal ? [img, cal] : [img]));
    };
    img.onload = () => { if (img.decode) img.decode().then(la, la); else la(); };
    img.onerror = () => { if (photoTele === nom) photoTele = ''; };   // (l'ancienne reste ; redemandée au prochain quart d'heure)
    img.src = 'panorama/' + nom + '.webp';
  }
  function majBande(force) {
    const b = cadre && cadre.querySelector('.tl-c-bande'); if (!b) return;
    const pano = panoramaTele();
    const m = window.PhareBonjour && window.PhareBonjour.decor ? window.PhareBonjour.decor(visageEtat, 'tlbj' + (bandeNum + 1), { ciel: CIEL_BANDE, panorama: pano }) : null;
    if (!m) { if (bandeCle !== 'aucun') { bandeCle = 'aucun'; b.querySelector('.tl-c-decor').replaceChildren(); b.dataset.phase = 'jour'; } return; }
    if (!force && m.cle === bandeCle) return;
    bandeCle = m.cle; bandeNum++;
    b.dataset.phase = m.p; if (m.sombre) b.dataset.sombre = '1'; else delete b.dataset.sombre;
    if (m.K) b.dataset.ciel = m.K.type; else delete b.dataset.ciel;
    // le paysage entier, posé au bas du bandeau ; (lot 286) son ciel monte jusqu'en haut (CIEL_BANDE), le soleil avec : il plafonnait
    // à mi-hauteur, sous un ciel vide. La vitre et ses gouttes partout
    b.classList.toggle('bj-s14', pano); b.classList.toggle('bj-s6', !pano);
    if (pano) { b.dataset.encre = m.encre; poserPanorama(b.querySelector('.tl-c-decor'), m); } else { delete b.dataset.encre; photoTele = ''; }
    if (!pano) b.querySelector('.tl-c-decor').innerHTML = m.couches().map(([cls, c]) => cls === '#html' ? c
      : cls === 'bj-vitre' ? `<svg class="bj-vitre" viewBox="0 0 1600 150" preserveAspectRatio="xMidYMid slice" focusable="false">${c}</svg>`
        : `<svg${cls ? ` class="${cls}"` : ''} viewBox="300 ${-CIEL_BANDE} 1300 ${150 + CIEL_BANDE}" preserveAspectRatio="xMidYMax slice" focusable="false">${c}</svg>`).join('') + '<div class="bj-grain"></div>';
    b.querySelector('.tl-c-meteo').replaceChildren(...blocMeteo(m, 'tl-me').childNodes);
  }
  /* (ADRIA, 23/12, « choisir les petits ronds qu'on souhaite voir apparaître, si je veux rajouter ou enlever les switchs ») les ronds
     réglés dans Réglages › Télé (etat.teleRonds), dans leur ordre ; sans choix, ceux que la télé montrait déjà. Les cinq d'origine
     gardent leurs mots ; les autres, et les bornes ou switchs qui ne sont pas UniFi, prennent ceux de leur carte de l'accueil. */
  const CARTES_RONDS = { sites: '#bilanSites', serveurs: '#bilanServeurs', bornes: '#bilanBornes', switchs: '#bilanSwitchs', docker: '#bilanConteneurs' };
  const rondsAccueil = () => (window.PhareAccueil && window.PhareAccueil.rondsTele) || null;
  const carteRond = (cle, etat) => { const R = rondsAccueil(); return CARTES_RONDS[cle] ? $t(CARTES_RONDS[cle]) : (R ? R.carte(cle, etat) : null); };
  function tuileDeCarte(cle, etat) {
    const c = carteRond(cle, etat), R = rondsAccueil(); if (!c) return null;
    const fait = !!c.querySelector('.bi-anneau svg'), q = fait ? (c.querySelector('.be-court') || c.querySelector('.bi-etat')) : c.querySelector('.bi-resume');
    const mots = String((q && q.textContent) || '').trim().replace(/[.…]+$/, '').replace('au-dessus de ', '≥ ');
    return [R ? R.nom(cle) : cle, '—', mots.charAt(0).toLowerCase() + mots.slice(1), fait ? (c.dataset.etat || 'ok') : 'inconnu'];
  }
  function tuilesTele(etat, v) {
    const u = etat.unifi || {}, m = etat.machines || {}, sites = ((etat.inventaire && etat.inventaire.sites) || []).filter(s => s && !s.nonPhysique);   // (lot 289) les sites physiques seuls, comme l'anneau de l'accueil
    const conts = (etat.conteneurs && Array.isArray(etat.conteneurs.liste)) ? etat.conteneurs.liste : [];
    const de = (g) => v.pannes.filter(x => x.genre === g);
    const coupes = new Set(v.pannes.filter(x => x.genre === 'routeur' || x.genre === 'pare-feu').map(x => x.site || x.ips[0])).size;
    const disques = v.aTraiter.filter(a => /^disque-/.test(String(a.type || '')) && TYPES_SERVEUR_TELE.has(a.cibleType)).length;
    // (lot 284, « des petits ronds verts pour les chiffres, comme sur la vue d'ensemble ») l'anneau de la tuile de l'accueil, recopié :
    // le même calcul, donc toujours le même chiffre (sa clé entre dans la signature : il se recopie quand il change)
    const rond = (cle) => { const c = carteRond(cle), b = c && c.querySelector('.bi-anneau'); return b && b.querySelector('svg') ? String(b._cle || b.innerHTML.length) : ''; };
    const T = {};   // par clé de rond
    T.sites = [tousVlan(sites) ? 'VLAN' : 'Sites', String(sites.length), coupes ? coupes + ' ' + selon(coupes, 'coupé', 'coupés') : 'tous reliés', coupes ? 'critique' : 'ok'];
    const hs = de('serveur').length;
    T.serveurs = ['Serveurs', String(m.serveursSurveilles || 0), hs ? hs + ' HS' : (disques ? disques + ' ' + selon(disques, 'disque presque plein', 'disques presque pleins') : 'en ordre'), hs ? 'critique' : (disques ? 'alerte' : 'ok')];
    if (u.actif && u.ok && u.bornesTotal) {
      const hl = Math.max(0, u.bornesTotal - (u.bornesEnLigne || 0));
      T.bornes = ['Bornes Wi-Fi', (u.bornesEnLigne || 0) + '/' + u.bornesTotal, hl ? hl + ' hors ligne' : 'toutes en ligne', hl ? 'alerte' : 'ok'];
    }
    if (u.actif && u.ok && u.switchsTotal) {
      const sw = de('switch'), hl = Math.max(0, u.switchsTotal - (u.switchsEnLigne || 0));
      T.switchs = ['Switchs', (u.switchsEnLigne || 0) + '/' + u.switchsTotal, sw.length ? sw.length + ' ' + selon(sw.length, 'coupé', 'coupés') + (sw[0].site ? ' · ' + sw[0].site : '') : (hl ? hl + ' hors ligne' : 'tous en ligne'), sw.length ? 'critique' : (hl ? 'alerte' : 'ok')];
    }
    if (conts.length) {
      const dk = de('conteneur').length;
      T.docker = ['Conteneurs', String(conts.filter(c => c.etat === 'running').length), dk ? dk + ' ' + selon(dk, 'arrêté', 'arrêtés') : 'en marche', dk ? 'critique' : 'ok'];
    }
    const R = rondsAccueil(), choix = R ? [...new Set([].concat(etat.teleRonds || []))].filter(R.valide).slice(0, R.max) : [];
    // (une tuile : son nom, son chiffre, ses mots, son état, puis la clé de son rond et celle de son anneau)
    return (choix.length ? choix : Object.keys(T)).map(cle => { const x = T[cle] || tuileDeCarte(cle, etat); return x && x.concat([cle, rond(cle)]); }).filter(Boolean);
  }
  function rendreTuiles(box, T) {
    box.classList.toggle('tl-c-serre', T.length > 5);   // (ADRIA, 23/12) au-delà de cinq, l'anneau passe au-dessus de son nom
    box.replaceChildren(...T.map(([lib, n, sous, e, cleR, cle]) => {
      const t = noeud('div', 'tl-t'); t.dataset.etat = e;
      const cR = cle && carteRond(cleR), b = cR && cR.querySelector('.bi-anneau');
      if (b) {
        const k = b.cloneNode(true); k.removeAttribute('id'); k.classList.add('tl-t-rond'); k.setAttribute('aria-hidden', 'true');
        // (lot 285) le chiffre se règle sur son nombre de chiffres : « 334 » touchait l'anneau
        const bon = k.querySelector('.ba-bon'); k.dataset.chiffres = String(Math.max(1, (bon ? bon.textContent : '').replace(/\D/g, '').length));
        t.append(k);
      }
      else t.append(noeud('strong', 'tl-t-n', n));   // (l'accueil n'a pas encore dessiné son anneau : le chiffre seul)
      t.append(noeud('span', 'tl-t-lib', lib), noeud('span', 'tl-t-sous', sous));
      return t;
    }));
  }
  function rendreCalme(v, etat) {
    const c = cadre.querySelector('.tl-calme'); if (!c) return;
    majBande(false);
    // le grand état, et ce qui se dit dessous
    const notes = notesCalme(v);
    poser('etatCalme', c.querySelector('.tl-c-txt'), [v.muets.length > 0, notes], (box) => {
      box.querySelector('.tl-c-lib').textContent = v.muets.length ? 'L’essentiel fonctionne' : 'Tout fonctionne';
      const nb = box.querySelector('.tl-c-notes');
      nb.replaceChildren(...notes.map(x => { const p = noeud('p', 'tl-c-note', x.t); p.dataset.etat = x.e; return p; }));
      nb.hidden = !notes.length;
    });
    const T = tuilesTele(etat, v);
    poser('tuiles', c.querySelector('.tl-c-tuiles'), T, (box) => rendreTuiles(box, T));
    // ce qui reste à traiter, par famille
    const p = parFamille(v.aTraiter), crit = v.aTraiter.filter(a => a.gravite === 'critique').length;
    // (quatre familles au plus, en mots courts : la carte n'a la hauteur que de deux rangées à 1080 px)
    const COURT = { muet: ['appareil injoignable', 'appareils injoignables'], disque: ['disque presque plein', 'disques presque pleins'], securite: ['avis de sécurité', 'avis de sécurité'],
      reseau: ['liaison ou port', 'liaisons ou ports'], impr: ['imprimante à voir', 'imprimantes à voir'], autre: ['autre point', 'autres points'] };
    let fams = FAMILLES.filter(f => p[f[0]]).map(f => [f[0], p[f[0]]]);
    if (fams.length > 4) fams = fams.slice(0, 3).concat([['autre', [].concat(...fams.slice(3).map(x => x[1]))]]);
    fams = fams.map(([k, l]) => [l.length, COURT[k][l.length > 1 ? 1 : 0], l.some(a => a.gravite === 'critique') ? 'critique' : 'alerte']);
    poser('atraiter', c.querySelector('.tl-c-atraiter'), [v.aTraiter.length, crit, fams], (box) => {
      const n = v.aTraiter.length;
      box.replaceChildren(noeud('h3', null, n ? n + ' ' + selon(n, 'point à traiter', 'points à traiter') + (crit ? ', dont ' + crit + ' ' + selon(crit, 'critique', 'critiques') : ', sans urgence') : 'Rien à traiter'));
      const g = noeud('div', 'tl-c-fams');
      for (const [k, mot, e] of fams) { const q = noeud('p', 'tl-c-fam'); q.dataset.etat = e; q.append(noeud('b', null, String(k)), noeud('span', null, mot)); g.append(q); }
      // (lot 285) « que les chiffres prennent plus de place ; la mention « le détail est dans Phare », on s'en fout » : retirée
      box.append(g); if (!n) box.append(noeud('p', 'tl-c-pied', '✓ Aucune alerte en attente.'));
    });
    // rétabli depuis 24 h : une ligne par appareil
    const ret = regrouper(coupuresJour(v).filter(e => e.fin !== null)).sort((a, b) => Math.max(...b.evts.map(e => e.fin)) - Math.max(...a.evts.map(e => e.fin)));
    poser('retablis', c.querySelector('.tl-c-retablis'), [!!journee.d, ret.map(g => [g.cle, g.evts.map(e => [e.deb, e.fin])])], (box) => {
      box.replaceChildren(noeud('h3', null, 'Rétabli depuis 24 h'));
      if (!journee.d) { box.append(noeud('p', 'tl-c-doux', 'Lecture du journal…')); return; }
      if (!ret.length) { const q = noeud('p', 'tl-c-ret'); q.append(noeud('span', 'tl-c-coche', '✓'), noeud('span', 'tl-c-doux', 'Rien n’a été coupé depuis hier.')); box.append(q); return; }
      for (const g of ret.slice(0, 3)) {
        const q = noeud('p', 'tl-c-ret'), t = noeud('span', null), der = g.evts[g.evts.length - 1];
        const tot = g.evts.reduce((s, e) => s + (e.fin - e.deb), 0) / 1000;
        t.append(noeud('b', null, g.nom + (g.site ? ' · ' + g.site : '')),
          noeud('span', 'tl-c-doux', g.evts.length === 1 ? dureeCourte(tot) + ' de coupure, ' + quandFr(der.deb) : g.evts.length + ' coupures, ' + dureeCourte(tot) + ' en tout · la dernière ' + quandFr(der.deb)));
        q.append(noeud('span', 'tl-c-coche', '✓'), t); box.append(q);
      }
      if (ret.length > 3) box.append(noeud('p', 'tl-c-doux', '+ ' + (ret.length - 3) + ' ' + selon(ret.length - 3, 'autre', 'autres')));
    });
    // les liaisons des sites, sur 30 jours (la même moyenne que la carte « Sites et liaisons » de l'accueil)
    const dd = dispo30.d, li = dd && dd.liaisons, inv = new Set(((etat.inventaire && etat.inventaire.sites) || []).filter(s => s && !s.nonPhysique).map(s => s.cidr));   // (lot 289) hors réseaux qui ne sont pas des sites
    let ls = li ? [].concat(li.sites || []).filter(s => inv.has(s.cle)) : []; if (li && !ls.length) ls = [].concat(li.sites || []);
    const moy = ls.length ? ls.reduce((s, x) => s + (+x.disponibilite || 0), 0) / ls.length : null;
    const pire = ls.slice().sort((a, b) => a.disponibilite - b.disponibilite)[0], coup = ls.reduce((s, x) => s + (+x.coupures || 0), 0);
    const seuils = (dd && dd.seuils) || {}, niv = moy == null ? 'ok' : (moy >= (seuils.ok || 99.9) ? 'ok' : (moy >= (seuils.alerte || 99) ? 'alerte' : 'critique'));
    poser('liaisons', c.querySelector('.tl-c-liaisons'), [ls.length, inv.size, moy, coup, pire && [pire.nom, pire.disponibilite, pire.coupures], dd && dd.jours], (box) => {
      // (lot 285) « 44 sites » à côté du rond « 52 » intriguait : seuls les sites où un routeur est repéré ont une liaison
      // mesurée (VPN, téléphonie, stockage, liens Asten… n'en ont pas) — on dit « sur 52 »
      // (ADRIA, 23/12, « Liaisons de 1 sites sur 8 ») un seul site mesuré : au singulier ; « VLAN » quand ce sont des VLAN
      const vl = tousVlan(ls), un = vl ? 'VLAN' : 'site', des = vl ? 'VLAN' : 'sites';
      box.replaceChildren(noeud('h3', null, !ls.length ? 'Liaisons des sites' : (inv.size > ls.length ? selon(ls.length, 'Liaison de ', 'Liaisons de ') + ls.length + ' ' + selon(ls.length, un, des) + ' sur ' + inv.size : selon(ls.length, 'Liaison du ' + un, 'Liaisons des ' + ls.length + ' ' + des))));
      if (moy == null) { box.append(noeud('p', 'tl-c-doux', dd ? 'Pas encore assez d’historique.' : 'Calcul en cours…')); return; }
      const g = noeud('strong', 'tl-c-grand', pctFr(moy)); g.dataset.etat = niv; box.append(g);
      box.append(noeud('p', 'tl-c-doux', 'disponibles sur ' + (dd.jours || 30) + ' jours · ' + coup + ' ' + selon(coup, 'coupure', 'coupures')));
      if (pire && pire.disponibilite < 99.995) box.append(noeud('p', null, 'La plus fragile : ' + pire.nom + ', ' + pctFr(pire.disponibilite) + (pire.coupures ? ' (' + pire.coupures + ' ' + selon(pire.coupures, 'coupure', 'coupures') + ')' : '')));
    });
    rendreFrise(c.querySelector('.tl-c-frise'), v);
  }

  /* ---- la frise des coupures des dernières 24 h : une piste verte, les coupures posées dessus, une étiquette par appareil */
  function rendreFrise(box, v) {
    if (!box) return;
    const now = Date.now(), t0 = now - 864e5, pct = (t) => Math.max(0, Math.min(100, (t - t0) / 864e5 * 100));
    const evts = coupuresJour(v), groupes = regrouper(evts);
    // la frise avance d'elle-même : refaite toutes les cinq minutes, ou quand ses coupures changent
    poser('frise', box, [!!journee.d, Math.floor(now / 300000), evts.map(e => [e.deb, e.fin, e.nom])], () => {
      const total = evts.reduce((s, e) => s + ((e.fin || now) - Math.max(e.deb, t0)), 0) / 1000, enCours = evts.filter(e => e.fin === null).length;
      const tete = noeud('div', 'tl-fr-tete');
      tete.append(noeud('h3', null, 'Coupures des dernières 24 h'),
        noeud('span', 'tl-fr-resume', !journee.d && !evts.length ? 'lecture du journal…' : evts.length ? evts.length + ' ' + selon(evts.length, 'coupure', 'coupures') + ' · ' + dureeCourte(total) + ' en tout' + (enCours ? ' · ' + (enCours > 1 ? enCours + ' en cours' : 'une en cours') : '') : '✓ aucune coupure'));
      const piste = noeud('div', 'tl-fr-piste');
      const premiere = new Date(t0); premiere.setMinutes(0, 0, 0); premiere.setHours(premiere.getHours() + 1);
      for (let t = premiere.getTime(); t < now; t += 3600e3) {
        const x = new Date(t); if (x.getHours() % 3) continue;
        const g = noeud('span', 'tl-fr-grad' + (x.getHours() === 0 ? ' tl-fr-minuit' : '')); g.style.left = pct(t) + '%';
        g.append(noeud('i', null, x.getHours() === 0 ? 'minuit' : x.getHours() + ' h')); piste.append(g);
      }
      for (const e of evts) {
        const a = pct(e.deb), b = e.fin === null ? 100 : pct(e.fin);
        const s = noeud('span', 'tl-fr-seg' + (e.fin === null ? ' tl-fr-encours' : '')); s.style.left = a + '%'; s.style.width = Math.max(0.45, b - a) + '%'; piste.append(s);
      }
      // les étiquettes : la coupure en cours d'abord, puis les plus longues ; une qui en chevauche une autre se tait (le résumé compte tout)
      const prio = groupes.map(g => ({ g, a: pct(g.evts[0].deb), tot: g.evts.reduce((s, e) => s + ((e.fin || now) - e.deb), 0) }))
        .sort((x, y) => (y.g.fin === null) - (x.g.fin === null) || y.tot - x.tot);
      for (const { g, a } of prio) {
        const e = g.evts[0];
        const detail = g.fin === null ? 'en cours depuis ' + dureeCourte((now - g.evts[g.evts.length - 1].deb) / 1000)
          : g.evts.length === 1 ? dureeCourte((e.fin - e.deb) / 1000) + ', à ' + hFr(e.deb)
            : g.evts.length + ' coupures : ' + g.evts.slice(0, 3).map(x => dureeCourte((x.fin - x.deb) / 1000) + ' à ' + hFr(x.deb)).join(', ') + (g.evts.length > 3 ? '…' : '');
        const lb = noeud('span', 'tl-fr-etiq' + (a > 62 ? ' tl-fr-a-gauche' : '')); lb.style.left = a + '%';
        lb.append(noeud('b', null, g.nom), noeud('span', null, (g.site ? ' · ' + g.site : '') + ' · ' + detail));
        piste.append(lb);
      }
      const n = noeud('span', 'tl-fr-now'); n.append(noeud('i', null, 'maintenant')); piste.append(n);
      box.replaceChildren(tete, piste);
      piste.dataset.aPlacer = '1';
      requestAnimationFrame(() => placerEtiquettes(piste));
    });
  }
  // (mesurées à l'écran : une frise refaite quand l'écran calme est caché attend d'être visible — replacerFrise)
  function placerEtiquettes(piste) {
    if (!piste || !piste.isConnected || !piste.offsetWidth) return;
    delete piste.dataset.aPlacer;
    const pr = piste.getBoundingClientRect(), large = piste.parentNode ? piste.parentNode.clientWidth : pr.width, poses = [];
    for (const lb of piste.querySelectorAll('.tl-fr-etiq')) {
      lb.classList.remove('tl-fr-tue');
      const r = lb.getBoundingClientRect();
      const dehors = r.left < pr.left - 40 || r.right > pr.right + large * 0.08;
      if (dehors || poses.some(q => r.left < q.right + 14 && r.right > q.left - 14)) lb.classList.add('tl-fr-tue'); else poses.push(r);
    }
  }
  const replacerFrise = () => { const p = cadre && cadre.querySelector('.tl-fr-piste[data-a-placer]'); if (p) placerEtiquettes(p); };

  /* ---- le visage « panne » : la panne en grand, les autres dessous, puis la liste courte */
  function rendrePanne(v) {
    const box = cadre.querySelector('.tl-vpanne'); if (!box) return;
    const x = v.pannes[0], d = direPanne(x), autres = v.pannes.slice(1);
    poser('panne', box, [x.cle, d, x.a.depuis, !!x.a.acquitte, x.a.acquittePar || '', autres.map(y => [y.cle, y.a.depuis]), lignesATraiter(v, 4)], () => {
      const carte = noeud('section', 'tl-vp-carte');
      const sur = noeud('p', 'tl-vp-sur'); sur.append(noeud('span', 'tl-vp-g', '✕'), noeud('span', null, 'Panne en cours'));
      const debut = Date.parse(x.a.depuis || '') || 0;
      if (debut) { const s = noeud('span', 'tl-vp-depuis', '· ' + texteDepuis(debut)); s.dataset.debut = debut; s.dataset.avant = '· '; sur.append(s); }
      carte.append(sur, noeud('strong', 'tl-vp-nom', d.nom), noeud('p', 'tl-vp-lieu', majuscule([d.site, d.etat].filter(Boolean).join(' — '))));
      if (d.plus) { const e = noeud('p', 'tl-vp-effet'); e.append(noeud('span', 'tl-vp-lib', d.lib + ' : '), d.plus); carte.append(e); }
      if (x.a.acquitte) carte.append(noeud('p', 'tl-vp-prise', '✓ Pris en charge' + (x.a.acquittePar ? ' par ' + x.a.acquittePar : '')));
      const kids = [carte];
      if (autres.length) {
        const s = noeud('section', 'tl-vp-autres');
        s.append(noeud('h3', null, 'Aussi en panne'));
        for (const y of autres.slice(0, 3)) { const dy = direPanne(y), q = noeud('p', 'tl-vp-autre'); q.append(noeud('b', null, '✕ ' + dy.nom), noeud('span', null, [dy.site, dy.etat, depuisCourt(y.a.depuis)].filter(Boolean).join(' · '))); s.append(q); }
        if (autres.length > 3) s.append(noeud('p', 'tl-c-doux', '+ ' + (autres.length - 3) + ' ' + selon(autres.length - 3, 'autre', 'autres')));
        kids.push(s);
      }
      kids.push(listeCourte(v, autres.length ? Math.max(2, 4 - Math.min(2, autres.length)) : 4, 'À traiter'));
      box.replaceChildren(...kids);
    });
  }

  // chaque état : quel visage, puis ce qu'il montre (l'autre se met à jour aussi, à peu de frais : il peut venir à tout moment)
  function majVisages(etat) {
    if (!cadre || !actif || !etat) return;
    visageEtat = etat;
    const v = lireVisage(etat);
    suivreRetours(etat, v);
    const vis = v.pannes.length ? 'panne' : 'calme';
    if (cadre.dataset.visage !== vis) cadre.dataset.visage = vis;
    lireDonnees(journee, '/api/incidents?resume=liste&heures=24', 300000);
    lireDonnees(dispo30, '/api/incidents?jours=30&resume=1', 900000);
    if (vis === 'panne') rendrePanne(v);
    rendreCalme(v, etat);
    replacerFrise();
    return v;
  }
  // l'écran calme glisse de quelques pixels chaque minute (pas d'image figée des heures durant sur la dalle)
  function deriverCalme(d) {
    const c = cadre && cadre.querySelector('.tl-calme'); if (!c) return;
    const k = d.getHours() * 60 + d.getMinutes();
    c.style.transform = 'translate(' + ((k * 37) % 7 - 3) + 'px,' + ((k * 53) % 5 - 2) + 'px)';
  }
  const calmeVisible = () => !!(cadre && cadre.dataset.visage === 'calme' && cadre.dataset.scene === 'ensemble' && !cadre.dataset.perdu && !cadre.dataset.nuit);

  // (lot 83) la touche H rouvre la fenêtre pour les serveurs encore HS (fermée par un clic, ou par un geste malheureux) :
  // dix minutes neuves, comme à l'arrivée
  function rouvrirHs() {
    const etat = pourLeMur(etatCourant()); if (!etat || !cadre || cadre.dataset.nuit) return false;
    const now = Date.now(), l = equipementsHs(etat);
    for (const x of l) hsVus[x.cle] = { t: now, v: now, r: '' };
    if (l.length) garderHs();
    majHs(etat);
    return l.length > 0;
  }
  btn.onclick = () => entrer(true);
  document.addEventListener('keydown', (e) => {
    if (!actif || document.querySelector('.dialogue:not([hidden])')) return;
    if (cadre.dataset.nuit) { reveiller(); return; }   // la nuit, une touche rallume l'écran
    if (e.key === 'Escape') { sortir(); return; }
    if ((e.key === 'h' || e.key === 'H') && !e.ctrlKey && !e.metaKey && !e.altKey) { rouvrirHs(); return; }
    if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') { e.preventDefault(); choisie = null; jouer(rang + (e.key === 'ArrowRight' ? 1 : -1)); }
    else if (e.key === ' ') {
      e.preventDefault(); enPause = !enPause;
      // à la reprise, la scène repart pour toute sa durée : la barre aussi
      if (enPause) { clearTimeout(minuteur); minuteur = 0; } else { programmer(DUREES[sceneCourante().type]); barreDebut = Date.now(); }
      majBandeau();
    }
  });
  addEventListener('resize', () => { majZoom(); cadrerFocus(); });

  // chaque état reçu : l'en-tête et la carte suivent (le reste se rafraîchit seul)
  if (window.PhareAccueil && window.PhareAccueil.rendre) {
    const rendreAccueil = window.PhareAccueil.rendre;
    window.PhareAccueil.rendre = function (etat) {
      rendreAccueil.call(this, etat);
      if (actif) {
        dernierRecu = Date.now(); if (cadre.dataset.perdu) { delete cadre.dataset.perdu; majCoupure(false); }
        verifierVersion(etat);
        majTete(etat);
        if (window.PhareCarteGeo) window.PhareCarteGeo.rendre(etat);
        if (aCadrer) { aCadrer = false; setTimeout(() => { if (actif && window.PhareCarteGeo && sceneCourante().type === 'ensemble') window.PhareCarteGeo.toutVoir(false); }, 900); }
        majVisite(etat);
      }
    };
  }

  window.PhareTele = { entrer, sortir, actif: () => actif, kiosque: passerKiosque, pourLeMur,
    // (lot 162) pour les bancs d'essai : faire comme si le dernier état datait de -ms (la coupure s'affiche à 60 s)
    perte: (ms) => { dernierRecu = Date.now() - ms; majPerte(); return coupeCause; },
    // la visite, pour les bancs d'essai : les scènes, et en montrer une
    scenes: () => scenes.map(s => s.cle), scene: (i) => { choisie = null; jouer(i); }, signaler: (g) => signaler(g || 'critique'),
    panne: (oublier, poser) => { if (oublier || poser) { pannesVues = poser || {}; garderPannes(); } majPanne(pourLeMur(etatCourant())); return pannesVues; },
    // la fenêtre « serveur HS », pour les bancs d'essai : oublier ou poser la mémoire, et la recalculer ; ou la jouer sur un état donné
    hs: (oublier, poser, etat) => { if (oublier || poser) { hsVus = poser || {}; garderHs(); } majHs(etat || pourLeMur(etatCourant())); return hsVus; },
    popupListe,   // (lot 267) ce que la fiche propose de cocher
    // (ADRIA, 23/12) les ronds que la télé montre sans choix (Réglages › Télé part de ceux-là)
    rondsAuto: (etat) => { const e = etat || pourLeMur(etatCourant()); return e ? tuilesTele(Object.assign({}, e, { teleRonds: [] }), lireVisage(e)).map(x => x[4]) : []; },
    // (lot 284, bancs d'essai) le visage d'un état : pannes, muets, à traiter, et ce que l'en-tête en dit
    visage: (etat) => { const v = lireVisage(etat || pourLeMur(etatCourant()) || {}); return { visage: v.pannes.length ? 'panne' : 'calme', pannes: v.pannes.map(x => x.cle), muets: v.muets.length, aTraiter: v.aTraiter.length, mondiales: v.mondiales, rendu: cadre ? cadre.dataset.visage || '' : '' }; },
    mini: (etat, oublier) => { if (oublier) { mini.t = 0; mini.connus.clear(); mini.ferme = false; } if (etat) majMini(etat); return petites(etat || etatCourant() || {}).map(x => nomMachine(x.a) + ' ' + x.cle); },   // (bancs d'essai)
    tourHs: () => ({ cle: tour.cle, rang: tour.rang, plans: tour.plans.length, montre: !!(cadre && cadre.querySelector('.tl-hs-plan.tl-hp-montre')) }), passerTour: () => { clearTimeout(tour.minuteur); return passer(tour.jeton); },   // (lot 261, bancs d'essai)
    serveursHs: (etat) => equipementsHs(etat).map(x => x.cle), equipementsHs: (etat) => equipementsHs(etat).map(x => ({ cle: x.cle, genre: x.genre, ips: x.ips, site: x.site, svc: x.svc || '', dk: x.dk || '', projet: x.projet || '', boucle: !!x.boucle })), rouvrirHs, armer: armerPleinEcran };
  if (new URLSearchParams(location.search).get('tele') === '1') entrer(false);
})();
