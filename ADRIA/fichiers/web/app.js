/* Phare — interface. Interroge /api/etat et redessine le tableau de bord. */
'use strict';

/* Le garde-fou qui affiche une erreur de démarrage est posé dans index.html,
   avant ce fichier : il doit survivre à une erreur de syntaxe d'app.js. */

/* capture figée : ?fige coupe animations et transitions (bancs headless) */
if (location.search.includes('fige')) {
  const s = document.createElement('style');
  s.textContent = '*,*::before,*::after{animation:none!important;transition:none!important}';
  document.head.append(s);
}

const $ = (s) => document.querySelector(s);
const racine = document.documentElement;
const GLYPHE = { ok: '✓', alerte: '!', critique: '✕', inconnu: '?', pris: '✕', injoignable: '⏻' };   // (lot 167) injoignable : ⏻ dans l'octogone
const ORDRE_CAT = {}; let prochainCat = 0;
function couleurCat(nom) {
  if (!(nom in ORDRE_CAT)) { ORDRE_CAT[nom] = prochainCat % 7; prochainCat++; }
  return `var(--cat-${ORDRE_CAT[nom]})`;
}

/* ---- préférences persistées ---- */
function lire(cle, def) { try { return localStorage.getItem(cle) ?? def; } catch { return def; } }
function ecrire(cle, val) { try { if (val == null) localStorage.removeItem(cle); else localStorage.setItem(cle, val); } catch {} }

/* Chaque bouton DIT dans quel état il est. L'ancien bouton de thème affichait
   toujours « ◐ » quel que soit le mode : impossible de savoir si l'on était en
   clair, en sombre ou en automatique sans cliquer pour voir. */
/* Pictogrammes des outils du menu, dessinés au trait comme ceux des onglets
   (textes fixes, sans donnée : innerHTML sans risque). */
const ICONES_OUTILS = {
  auto: '<svg viewBox="0 0 24 24" focusable="false"><circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16z" fill="currentColor" stroke="none"/></svg>',
  light: '<svg viewBox="0 0 24 24" focusable="false"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>',
  dark: '<svg viewBox="0 0 24 24" focusable="false"><path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/></svg>',
  couleurs: '<svg viewBox="0 0 24 24" focusable="false"><path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/></svg>',
  decouverte: '<svg viewBox="0 0 24 24" focusable="false"><circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><path d="M12 12l6-6"/></svg>',
  pause: '<svg viewBox="0 0 24 24" focusable="false"><circle cx="12" cy="12" r="9"/><path d="M10 9v6M14 9v6"/></svg>',
};
const THEMES = {
  auto:  { val: 'auto',   titre: 'Thème : suit le système. Cliquez pour passer en clair.' },
  light: { val: 'clair',  titre: 'Thème : clair. Cliquez pour passer en sombre.' },
  dark:  { val: 'sombre', titre: 'Thème : sombre. Cliquez pour revenir à l’automatique.' },
};
function appliquerPrefs() {
  const th = lire('phare-theme', 'auto');
  if (th === 'auto') racine.removeAttribute('data-theme'); else racine.setAttribute('data-theme', th);
  const t = THEMES[th] || THEMES.auto;
  const bt = $('#btnTheme');
  bt.querySelector('.bt-ic').innerHTML = ICONES_OUTILS[th] || ICONES_OUTILS.auto;
  bt.querySelector('.bt-val').textContent = t.val;
  bt.title = t.titre;

  const dal = lire('phare-couleurs', '') === 'daltonien';
  if (dal) racine.setAttribute('data-couleurs', 'daltonien'); else racine.removeAttribute('data-couleurs');
  const bc = $('#btnCouleurs');
  bc.setAttribute('aria-pressed', dal ? 'true' : 'false');
  bc.querySelector('.bt-ic').innerHTML = ICONES_OUTILS.couleurs;
  bc.querySelector('.bt-val').textContent = dal ? 'daltonien' : 'standard';
  bc.title = dal
    ? 'Palette adaptée au daltonisme, active. Cliquez pour revenir aux couleurs normales.'
    : 'Passer à la palette adaptée au daltonisme.';
}
/* Le bouton « réduire les animations » a été retiré : il n'apportait rien que
   le système ne fasse déjà. Les animations restent coupées pour qui a demandé
   « mouvement réduit » dans son système d'exploitation, via prefers-reduced-motion. */

$('#btnTheme').onclick = () => {
  const suite = { auto: 'light', light: 'dark', dark: 'auto' };
  ecrire('phare-theme', suite[lire('phare-theme', 'auto')]);
  appliquerPrefs();
};
$('#btnCouleurs').onclick = () => { ecrire('phare-couleurs', lire('phare-couleurs', '') === 'daltonien' ? '' : 'daltonien'); appliquerPrefs(); };
appliquerPrefs();

/* Pause de la découverte. Ce n'est PAS une pause de Phare : la surveillance par
   ping, les métriques et les alertes continuent. Seul le balayage du parc, qui
   sollicite le réseau et les pare-feu, s'arrête — et reprend où il en était. */
let decouvertePause = null;
/* Le collecteur ne dépile les commandes qu'une fois par tour : jusqu'à dix
   secondes peuvent s'écouler entre le clic et la prise en compte. Pendant ce
   temps, l'état publié contredit l'affichage, et le bouton basculait en boucle.
   On retient donc ce qu'on a demandé, et on ignore le serveur jusqu'à ce qu'il
   confirme — ou jusqu'à expiration, auquel cas c'est lui qui a raison. */
let pauseDemandee = null;
let pauseEcheance = 0;
function majBoutonDecouverte(enPause) {
  const b = $('#btnDecouverte'); if (!b) return;
  if (pauseDemandee !== null) {
    if (enPause === pauseDemandee) { pauseDemandee = null; }          // le serveur a suivi
    else if (Date.now() < pauseEcheance) { return; }                  // on patiente
    else { pauseDemandee = null; b.classList.remove('en-attente'); }  // il n'a pas suivi : on cède
  }
  if (decouvertePause === enPause) { b.classList.remove('en-attente'); return; }
  b.classList.remove('en-attente');
  decouvertePause = enPause;
  b.classList.toggle('en-pause', enPause);
  b.setAttribute('aria-pressed', enPause ? 'true' : 'false');
  b.querySelector('.bt-ic').innerHTML = enPause ? ICONES_OUTILS.pause : ICONES_OUTILS.decouverte;
  b.querySelector('.bt-val').textContent = enPause ? 'en pause' : 'active';
  b.title = enPause
    ? 'Le balayage du parc est arrêté. La surveillance et les alertes continuent. Cliquez pour reprendre.'
    : 'Arrêter le balayage du parc (la surveillance et les alertes continuent).';
}
if ($('#btnDecouverte')) {
  $('#btnDecouverte').onclick = () => {
    const vise = !decouvertePause;
    pauseDemandee = null;              // repartir d'une demande propre
    majBoutonDecouverte(vise);         // retour immédiat, sans attendre le collecteur
    pauseDemandee = vise;
    pauseEcheance = Date.now() + 20000;
    $('#btnDecouverte').classList.add('en-attente');
    envoyerCommande({ type: 'pause-decouverte', on: vise })
      .catch(() => { pauseDemandee = null; $('#btnDecouverte').classList.remove('en-attente'); });
  };
}

/* thème forcé par l'URL (?t=c clair, ?t=d sombre) — pratique pour les captures */
const parParam = new URLSearchParams(location.search);
const parT = parParam.get('t');
if (parT === 'd') racine.setAttribute('data-theme', 'dark');
else if (parT === 'c') racine.setAttribute('data-theme', 'light');
if (parParam.get('cb') === '1') racine.setAttribute('data-couleurs', 'daltonien');

/* ---- horloge ---- */
setInterval(() => {
  $('#horloge').textContent = new Date().toLocaleTimeString('fr-FR');
}, 1000);

/* ---- bascule de vue (ensemble / carte) ---- */
let dernierEtat = null;
// (lot 119) la vue d'où l'on a ouvert la fiche d'une machine : son bouton « ← … » y ramène
let ficheRetourVers = 'machines';
function basculerVue(v) {
  // le plan d'un site est une sous-vue de la carte : l'onglet Carte reste actif ; la fiche d'une machine garde
  // l'onglet de la vue d'où on l'a ouverte
  const base = (v === 'fiche') ? ficheRetourVers : v;
  const ongletActif = (base === 'plan') ? 'carte' : base;
  // la bulle d'un port n'a de sens que sur le plan qui l'a ouverte
  if (v !== 'plan') fermerBullePort(false);
  document.querySelectorAll('.onglet').forEach(o => {
    o.classList.toggle('actif', o.dataset.vue === ongletActif);
    // l'onglet courant se dit aussi aux lecteurs d'écran, pas qu'à la couleur
    if (o.dataset.vue === ongletActif) o.setAttribute('aria-current', 'page'); else o.removeAttribute('aria-current');
  });
  $('#vuePlan').hidden = v !== 'plan';
  $('#vueEnsemble').hidden = v !== 'ensemble';
  $('#vueCarte').hidden = v !== 'carte';
  $('#vueReleve').hidden = v !== 'releve';
  if ($('#vueAide')) $('#vueAide').hidden = v !== 'aide';   // (lot 243)
  $('#vueMachines').hidden = v !== 'machines';
  $('#vueAlertes').hidden = v !== 'alertes';
  // (lot 119) la fiche d'une machine, en page : la quitter, c'est ne plus la suivre ni la garder dans l'adresse
  const fiche = $('#vueFiche');
  if (fiche) {
    const quitte = !fiche.hidden && v !== 'fiche';
    fiche.hidden = v !== 'fiche';
    if (quitte) {
      hoteCourant = null; rendreHoteDetail.ip = null;
      if (/^#machine\//.test(location.hash)) { try { history.replaceState(null, '', location.pathname + location.search); } catch (e) { /* tant pis */ } }
    }
  }
  if ($('#vueSecurite')) $('#vueSecurite').hidden = v !== 'securite';
  if (v === 'securite' && dernierEtat && window.PhareSecurite) window.PhareSecurite.rendre(dernierEtat);
  if ($('#vueServices')) $('#vueServices').hidden = v !== 'services';
  if (v === 'services' && dernierEtat && window.PhareServices) window.PhareServices.rendre(dernierEtat);
  if (v === 'carte' && dernierEtat && window.dessinerCarte) window.dessinerCarte(dernierEtat);
  if (v === 'ensemble') { if (calerMur()) { calerMur.fait = true; equilibrerMur(); } }
  if (v === 'releve') peuplerCidr();
  if (v === 'machines') chargerMachines(dernierEtat ? dernierEtat.machinesVersion : null);
  if (v === 'alertes' && dernierEtat) rendreAlertes(dernierEtat.alertes);
}
document.querySelectorAll('.onglet').forEach(o => o.onclick = () => basculerVue(o.dataset.vue));

/* Un chiffre du tableau de bord mène à la liste qu'il résume : on ne doit pas
   avoir à deviner quel filtre reproduit « 62 injoignables ». */
document.querySelectorAll('.chiffre').forEach(b => {
  b.onclick = () => {
    const vers = b.dataset.vers;
    if (vers === 'carte') { basculerVue('carte'); return; }
    const etat = $('#mEtat'), surv = $('#mServeurs'), q = $('#mFiltre');
    if (etat) etat.value = '';
    if (surv) surv.checked = false;
    if (q) q.value = '';
    familleActive = 'tous'; typesConnus = '';
    if (vers === 'injoignables' && etat) etat.value = 'injoignable';
    if (vers === 'surveilles' && surv) surv.checked = true;
    if (vers === 'sansmetriques' && surv) surv.checked = true;
    basculerVue('machines');
    if (vers === 'sansmetriques' && $('#mInfo')) {
      $('#mInfo').textContent = 'Les machines sans jauge n’autorisent pas encore Phare dans leur agent.';
    }
  };
});
/* Paramètres d'URL : on les LIT ici, mais on ne bascule PAS de vue tout de suite.
   basculerVue() déclenche des traitements (calerMur, chargerMachines…) qui lisent
   des const déclarées plus bas dans ce fichier : les appeler ici lèverait une
   ReferenceError de zone morte temporelle, qui avorte silencieusement TOUT le
   reste du script — y compris l'installation de la boucle de rafraîchissement.
   Symptôme vécu : « ?vue=ensemble » laissait la page figée sur « Lecture de
   l'annuaire… » pour toujours. La bascule est donc faite en fin de fichier. */
{ const p0 = new URLSearchParams(location.search);
  const v0 = p0.get('vue'); if (v0 && ['ensemble', 'carte', 'releve', 'machines', 'alertes', 'securite', 'services'].includes(v0)) window.__vueAuto = v0;
  const s0 = p0.get('site'); if (s0) window.__siteAuto = s0;
  const m0 = p0.get('machine'); if (m0) window.__machineAuto = m0;
  const pl0 = p0.get('plan'); if (pl0) window.__planAuto = pl0;
  const f0 = p0.get('fam'); if (f0) window.__famAuto = f0;
  const q0 = p0.get('q'); if (q0) window.__qAuto = q0;
  // « ?port=10.10.2.231:19 » ouvre la bulle de ce port sur le plan (?plan=) :
  // on partage ainsi LE port qui pose problème, et les bancs peuvent le capturer
  const po0 = p0.get('port'); if (po0) window.__portAuto = po0;
  // « ?groupe=site|type » regroupe l'onglet Alertes
  const g0 = p0.get('groupe'); if (g0 === 'site' || g0 === 'type') window.__groupeAuto = g0; }

/* ---- rendu ---- */
const fmtNb = (n) => (n ?? 0).toLocaleString('fr-FR');

function rendreEtatGlobal(etat) {
  const g = (etat && etat.global) || 'inconnu';
  const txt = { ok: 'Tout est opérationnel', alerte: 'Points de vigilance', critique: 'Incident en cours', inconnu: 'Connexion…' };
  const eg = $('#etatGlobal');
  // (lot 121) la pastille sous le logo dit, comme la barre de la nouvelle interface, « 16 alertes à traiter » : le MÊME
  // compte que la bulle du menu et la phrase de l'accueil (lot 107 : ni les prises en charge, ni le silence, ni le fond)
  if (etat && Array.isArray(etat.alertes)) {
    const vives = etat.alertes.filter(a => !a.acquitte && !a.silence), t = vives.filter(a => !a.fond);
    const fond = vives.length - t.length, crit = t.some(a => a.gravite === 'critique');
    eg.dataset.etat = !t.length ? 'ok' : (crit ? 'critique' : 'alerte');
    eg.querySelector('.libelle').textContent = !t.length ? 'Tout est en ordre' : t.length + (t.length > 1 ? ' alertes à traiter' : ' alerte à traiter');
    eg.title = fond ? fond + (fond > 1 ? ' alertes de fond, dans la liste des alertes' : ' alerte de fond, dans la liste des alertes') : '';
  } else {
    eg.dataset.etat = g;
    eg.querySelector('.libelle').textContent = txt[g] || txt.inconnu;
  }
  // l'ancien bilan « État du parc » de l'accueil a laissé place à deux bilans
  // (sites, serveurs ; accueil.js) : s'il revient sur une autre page, on le remplit
  const kp = $('#kpiGlobal');
  if (!kp) return;
  kp.dataset.etat = g;
  // largeur du libellé en cadratins (Inter gras, mesurée au navigateur) : le
  // titre du bilan prend la plus grande taille qui le tient sur une ligne
  kp.style.setProperty('--titre-em', { ok: 10.16, alerte: 9.01, critique: 8.3 }[g] ?? 6.17);
  kp.querySelector('.bi-glyphe').textContent = GLYPHE[g] || GLYPHE.inconnu;
  $('#kGlobalTxt').textContent = txt[g] || txt.inconnu;
}

/* ---- ne reconstruire que ce qui a changé ------------------------------------
   Chaque bloc se redessinait à chaque battement, soit toutes les 3 secondes :
   le DOM était vidé puis reconstruit, les menus clignotaient, et la page
   retombait en haut dès qu'on essayait de faire défiler. On compare donc une
   empreinte des données avant de toucher au DOM. */
const empreintes = {};
let revisionDom = 0;
function aChange(cle, valeur) {
  const s = typeof valeur === 'string' ? valeur : JSON.stringify(valeur);
  if (empreintes[cle] === s) return false;
  empreintes[cle] = s;
  revisionDom++;
  return true;
}
/* Champs qui bougent à chaque passage sans rien changer à ce qu'affiche une
   vignette ou une fiche (dernière vue, latence…) : les compter dans une
   empreinte redessinait le bloc toutes les dix secondes, pour rien. */
const CHAMPS_VOLATILS = new Set(['dernierVu', 'ms', 'mesureA', 'echecsPing']);
function sansVolatils(k, v) { return CHAMPS_VOLATILS.has(k) ? undefined : v; }
/* Le focus clavier survit à la reconstruction d'une liste : on note l'élément
   actif (par son data-id et sa classe) avant, on le retrouve après. Sinon,
   au clavier, chaque rafraîchissement renvoyait en haut de la page. */
function noterFocus(conteneur) {
  const a = document.activeElement;
  if (!a || !conteneur || !conteneur.contains(a) || a === conteneur) return null;
  const porteur = a.closest('[data-id]');
  return { id: porteur ? porteur.dataset.id : null, cls: a.classList.length ? a.classList[0] : a.tagName.toLowerCase(), tag: a.tagName };
}
function rendreFocus(conteneur, f) {
  if (!f || !f.id || !conteneur) return;
  const porteur = [...conteneur.querySelectorAll('[data-id]')].find(x => x.dataset.id === f.id);
  if (!porteur) return;
  const cible = (porteur.classList.contains(f.cls) || porteur.tagName.toLowerCase() === f.cls) ? porteur
    : (porteur.querySelector('.' + CSS.escape(f.cls)) || porteur.querySelector(f.tag));
  if (cible && cible.focus) cible.focus({ preventScroll: true });
}
/* Une ligne cliquable doit l'être au clavier aussi : Entrée ou Espace font
   comme le clic (un tableau de mille machines ne s'ouvrait qu'à la souris). */
function rendreActivable(el, action) {
  el.tabIndex = 0;
  el.addEventListener('keydown', (ev) => {
    if (ev.target !== el) return;   // un bouton ou une case dans la ligne garde sa touche
    if (ev.key === 'Enter' || ev.key === ' ') { ev.preventDefault(); action(); }
  });
}
/* Les durées affichées (« depuis 3 min ») vieillissent alors que la donnée, elle,
   n'a pas changé. On met donc le TEXTE à jour sur place, sans reconstruire la
   ligne : c'était le seul effet secondaire gênant des empreintes. */
function rafraichirDurees() {
  for (const el of document.querySelectorAll('[data-depuis]')) {
    const t = 'depuis ' + DUREE(el.dataset.depuis);
    if (el.textContent !== t) el.textContent = t;
  }
}
/* Filet de sécurité : si une reconstruction fait malgré tout sauter la page,
   on la remet où l'utilisateur l'avait laissée. */
function sansSauter(fn) {
  const y = window.scrollY;
  const r = fn();
  if (window.scrollY !== y) window.scrollTo(0, y);
  return r;
}

/* ---- santé de l'infrastructure ---------------------------------------------
   Une quarantaine de lignes vertes noyaient les deux qui comptaient, et la
   carte déséquilibrait tout l'accueil. Désormais :
   - une catégorie entièrement saine tient en UNE ligne repliée
     (« ✓ Annuaire — 4/4 OK »), qu'un clic déplie ;
   - une catégorie à problèmes montre ses problèmes d'abord, puis
     « N autres OK » repliés.
   Ce qui est déplié est retenu sur ce poste. La latence change à chaque
   passage sans rien changer à la structure : elle est mise à jour SUR PLACE,
   sans reconstruire la carte — un repli ouvert, le focus clavier et la
   hauteur du mur ne bougent donc pas toutes les dix secondes. */
const SANTE_DEPLIES_CLE = 'phare.sante.deplies';
const RANG_GRAVITE = { critique: 3, alerte: 2, inconnu: 1, ok: 0 };
// l'ordre des noms : RDS1, RDS2… RDS10 (les chiffres comptés comme des nombres), RDS-CS ensuite
const ORDRE_NOMS = new Intl.Collator('fr', { numeric: true, sensitivity: 'base', ignorePunctuation: true });
const santeDepliees = new Set((() => {
  try { const v = JSON.parse(localStorage.getItem(SANTE_DEPLIES_CLE) || '[]'); return Array.isArray(v) ? v.map(String) : []; }
  catch { return []; }
})());
const santeLignes = new Map();   // id du contrôle -> élément .lat, pour la mise à jour sur place
// (lot 154) les catégories À PROBLÈME repliées (leurs lignes en défaut cachées sous l'en-tête) — « un bouton pour tout
// réduire et détailler d'un coup »
const SANTE_REPLIEES_CLE = 'phare.sante.repliees';
const santeRepliees = new Set((() => {
  try { const v = JSON.parse(localStorage.getItem(SANTE_REPLIEES_CLE) || '[]'); return Array.isArray(v) ? v.map(String) : []; }
  catch { return []; }
})());
let santeDerniers = null;   // les derniers contrôles reçus : « Tout replier / déplier » redessine sans attendre l'état suivant
function retenirSanteDepliees() {
  try { localStorage.setItem(SANTE_DEPLIES_CLE, JSON.stringify([...santeDepliees])); } catch { /* navigation privée : tant pis */ }
  try { localStorage.setItem(SANTE_REPLIEES_CLE, JSON.stringify([...santeRepliees])); } catch { /* idem */ }
}
/* Ce qu'on écrit à droite d'un contrôle. Un certificat n'a pas de latence :
   il affichait « — » en rouge, ce qui ne disait rien. On y lit sa raison
   (« expiré depuis le 10/03/2025 »). */
function texteDroitControle(c) {
  if (c.ms != null && c.ms >= 0) return { t: c.ms + ' ms', cls: '' };
  const brut = String(c.detail || c.raison || '').replace(/^Certificat\s+/i, '');
  // (lot 154) le problème court : « → corriger : … » et la liste des gammes suivies vont au survol (et à la fiche)
  const d = problemeCourt(brut);
  if (d) return { t: d.charAt(0).toUpperCase() + d.slice(1), cls: 'detail', plein: brut.charAt(0).toUpperCase() + brut.slice(1) };
  // un contrôle agrégé (liaisons de site) n'a ni hôte ni latence : ses
  // pastilles disent déjà tout, un tiret n'y ajouterait que du bruit
  if (!c.hote) return { t: '', cls: '' };
  return { t: '—', cls: c.etat !== 'ok' ? 'ko' : '' };
}
function ligneControle(c) {
  const l = document.createElement('div'); l.className = 'ligne'; l.dataset.etat = c.etat;
  const p = document.createElement('div'); p.className = 'pastille'; p.textContent = GLYPHE[c.etat] || '?';
  const mid = document.createElement('div'); mid.className = 'milieu';
  const nm = document.createElement('span'); nm.className = 'nom'; nm.textContent = c.libelle;
  // un serveur de la famille (RDS7 à côté de RDS1…RDS8) que le schéma réseau ignore
  if (c.horsSchema || c.nomSchema) {
    const hs = document.createElement('span'); hs.className = 'hors-schema';
    hs.textContent = c.nomSchema ? '« ' + c.nomSchema + ' » au schéma' : 'absent du schéma';
    hs.title = c.nomSchema ? 'La machine se nomme ' + c.libelle + ' ; le schéma réseau importé l’appelle « ' + c.nomSchema + ' » : à corriger'
      : 'Rattaché d’après son nom : il manque au schéma réseau importé dans Phare';
    nm.append(' ', hs);
  }
  const hb = document.createElement('div'); hb.className = 'hote';
  if (c.hote) { const ip = document.createElement('span'); ip.textContent = c.hote; hb.append(ip); }
  for (const port of (c.ports || [])) {
    const ps = document.createElement('span');
    // port 0 : la pastille porte un nom de site (liaison coupée), pas un service
    ps.className = 'port ' + (port.ouvert ? 'ouvert' : 'ferme') + (+port.port === 0 && port.nom ? ' lieu' : '');
    ps.textContent = port.nom || port.port; hb.append(ps);
  }
  mid.append(nm, hb);
  const droit = texteDroitControle(c);
  const lat = document.createElement('span'); lat.className = 'lat' + (droit.cls ? ' ' + droit.cls : '');
  lat.textContent = droit.t;
  if (droit.plein && droit.plein !== droit.t) lat.title = droit.plein;   // (lot 154) la raison entière, consigne comprise, au survol
  // une raison écrite a besoin de place : la ligne lui en réserve
  if (droit.cls === 'detail') l.classList.add('avec-detail');
  if (c.id) santeLignes.set(String(c.id), lat);
  l.append(p, mid, lat);
  return l;
}
function rendreSante(controles, force) {
  santeDerniers = controles;
  // (12/11) sans les certificats : ils ont leur onglet dans « Le parc » et leur
  // place dans « Échéances » — une information, une seule fois sur la page
  const liste = (controles || []).filter(c => c.categorie !== 'Certificats');
  // l'empreinte ignore la latence et l'heure du contrôle (voir plus haut)
  const structure = liste.map(c => [c.categorie, c.id, c.libelle, c.hote, c.etat, c.detail || c.raison || '',
    (c.ports || []).map(p => (p.nom || p.port) + (p.ouvert ? '+' : '-')).join(',')]);
  if (!aChange('sante', structure) && !force) {
    for (const c of liste) {
      const lat = c.id != null ? santeLignes.get(String(c.id)) : null;
      if (!lat) continue;
      const t = texteDroitControle(c).t;
      if (lat.textContent !== t) lat.textContent = t;
    }
    return;
  }
  const hote = $('#sante');
  // le focus clavier était peut-être sur un repli : on le lui rendra
  const actif = document.activeElement;
  const focusRepli = (actif && hote.contains(actif) && actif.dataset) ? actif.dataset.repli : null;
  hote.textContent = '';
  santeLignes.clear();
  if (!liste.length) {
    const v = document.createElement('p'); v.className = 'sd-attente';
    v.textContent = 'Aucun contrôle pour l’instant : ils apparaissent avec l’annuaire, le schéma réseau et les cibles déclarées dans config.json.';
    hote.append(v);
    return;
  }
  const groupes = new Map();
  for (const c of liste) { const k = c.categorie || 'Autres'; if (!groupes.has(k)) groupes.set(k, []); groupes.get(k).push(c); }
  // les catégories à problèmes passent devant, la plus grave d'abord ; les
  // saines gardent l'ordre de la collecte
  const ordre = [...groupes.entries()].map(([cat, l], i) => {
    const pire = l.reduce((r, c) => Math.max(r, RANG_GRAVITE[c.etat] ?? 1), 0);
    return { cat, l, i, pire };
  }).sort((a, b) => (b.pire - a.pire) || (a.i - b.i));

  let n = 0;
  for (const { cat, l, pire } of ordre) {
    n++;
    // dans une catégorie : le plus grave d'abord, puis par nom (02/11 : « que les RDS se suivent »)
    const parNom = (a, b) => ORDRE_NOMS.compare(String(a.libelle || ''), String(b.libelle || ''));
    const ko = l.filter(c => c.etat !== 'ok').sort((a, b) => (RANG_GRAVITE[b.etat] ?? 1) - (RANG_GRAVITE[a.etat] ?? 1) || parNom(a, b));
    const ok = l.filter(c => c.etat === 'ok').sort(parNom);
    const etatCat = ko.length ? (Object.keys(RANG_GRAVITE).find(k => RANG_GRAVITE[k] === pire) || 'inconnu') : 'ok';
    const deplie = santeDepliees.has(cat);
    const replie = ko.length > 0 && santeRepliees.has(cat);   // (lot 154) une catégorie en défaut repliée
    const g = document.createElement('div'); g.className = 'cat-groupe'; g.dataset.etat = etatCat;

    // en-tête : glyphe + nom + bilan en toutes lettres — un bouton dans tous les cas depuis le lot 154 : une catégorie
    // en défaut se replie aussi (ses lignes cachées, sa pastille et son bilan restent)
    const tete = document.createElement('button');
    tete.className = 'cat-tete';
    const pa = document.createElement('span'); pa.className = 'pastille'; pa.setAttribute('aria-hidden', 'true'); pa.textContent = GLYPHE[etatCat] || '?';
    const tx = document.createElement('span'); tx.className = 'ct-texte';
    const nm = document.createElement('span'); nm.className = 'ct-nom'; nm.textContent = cat;
    const bi = document.createElement('span'); bi.className = 'ct-bilan';
    bi.textContent = ko.length
      ? ' — ' + ko.length + ' sur ' + l.length + ' à surveiller'
      : ' — ' + l.length + '/' + l.length + ' OK';
    tx.append(nm, bi);
    tete.append(pa, tx);
    g.append(tete);

    // ce qui est replié : toute la catégorie si elle est saine, sinon ses OK
    const corps = document.createElement('div'); corps.className = 'cat-corps'; corps.id = 'santeCat' + n;
    for (const c of ok) corps.append(ligneControle(c));
    corps.hidden = !deplie;
    const brancher = (bouton, libelle) => {
      bouton.type = 'button';
      bouton.dataset.repli = cat;
      bouton.setAttribute('aria-controls', corps.id);
      bouton.setAttribute('aria-expanded', deplie ? 'true' : 'false');
      const ch = document.createElement('span'); ch.className = 'ct-chevron'; ch.setAttribute('aria-hidden', 'true'); ch.textContent = '▸';
      bouton.append(ch);
      if (libelle) bouton.title = libelle;
      bouton.onclick = () => {
        const ouvrir = corps.hidden;
        corps.hidden = !ouvrir;
        bouton.setAttribute('aria-expanded', ouvrir ? 'true' : 'false');
        if (ouvrir) santeDepliees.add(cat); else santeDepliees.delete(cat);
        retenirSanteDepliees();
        majSanteTout();
        // la carte change de hauteur : la colonne voisine se recale
        if (!$('#vueEnsemble').hidden) equilibrerMur();
      };
    };
    if (!ko.length) {
      brancher(tete, 'Afficher ou masquer le détail de « ' + cat + ' »');
      g.append(corps);
    } else {
      // (lot 154) les lignes en défaut, le bouton des OK et leur corps se cachent ensemble sous l'en-tête
      const cachables = ko.map(ligneControle);
      let autres = null;
      if (ok.length) {
        autres = document.createElement('button'); autres.className = 'cat-autres';
        const t = document.createElement('span'); t.textContent = '✓ ' + ok.length + (ok.length > 1 ? ' autres OK' : ' autre OK');
        autres.append(t);
        brancher(autres, 'Afficher ou masquer les contrôles sains de « ' + cat + ' »');
        cachables.push(autres);
      }
      const poser = (ferme) => {
        for (const x of cachables) x.hidden = ferme;
        if (autres) corps.hidden = ferme || !santeDepliees.has(cat);
        tete.setAttribute('aria-expanded', ferme ? 'false' : 'true');
      };
      tete.type = 'button';
      tete.dataset.repli = 'ko:' + cat;
      const ch = document.createElement('span'); ch.className = 'ct-chevron'; ch.setAttribute('aria-hidden', 'true'); ch.textContent = '▸';
      tete.append(ch);
      tete.title = 'Afficher ou masquer les contrôles de « ' + cat + ' »';
      tete.onclick = () => {
        const fermer = tete.getAttribute('aria-expanded') === 'true';
        poser(fermer);
        if (fermer) santeRepliees.add(cat); else santeRepliees.delete(cat);
        retenirSanteDepliees();
        majSanteTout();
        if (!$('#vueEnsemble').hidden) equilibrerMur();
      };
      g.append(...cachables);
      if (autres) g.append(corps);
      poser(replie);
    }
    hote.append(g);
  }
  if (focusRepli) {
    const b = [...hote.querySelectorAll('[data-repli]')].find(x => x.dataset.repli === focusRepli);
    if (b) b.focus();
  }
  majSanteTout();
}
/* (lot 154) « Tout replier / Tout déplier » : d'un coup, toutes les catégories — celles en défaut comprises — en pastilles,
   ou tout le détail, contrôles sains compris. Le libellé dit ce que fera le clic. */
function santeCategories() {
  const cats = new Map();
  for (const c of (santeDerniers || [])) {
    if (c.categorie === 'Certificats') continue;
    const k = c.categorie || 'Autres';
    const v = cats.get(k) || { ko: false };
    if (c.etat !== 'ok') v.ko = true;
    cats.set(k, v);
  }
  return cats;
}
function santeQuelqueChoseOuvert() {
  for (const [cat, v] of santeCategories()) {
    if (v.ko && !santeRepliees.has(cat)) return true;
    if (santeDepliees.has(cat)) return true;
  }
  return false;
}
function majSanteTout() {
  const b = $('#santeTout'); if (!b) return;
  const cats = santeCategories();
  b.hidden = cats.size === 0;
  const ouvert = santeQuelqueChoseOuvert();
  const t = ouvert ? 'Tout replier' : 'Tout déplier';
  if (b.textContent !== t) b.textContent = t;
  b.title = ouvert ? 'Replier toutes les catégories, celles en défaut comprises : il ne reste que leurs pastilles'
    : 'Déplier toutes les catégories et leurs contrôles, sains compris';
}
function basculerSanteTout() {
  const cats = santeCategories();
  if (santeQuelqueChoseOuvert()) {
    santeDepliees.clear();
    for (const [cat, v] of cats) if (v.ko) santeRepliees.add(cat);
  } else {
    santeRepliees.clear();
    for (const cat of cats.keys()) santeDepliees.add(cat);
  }
  retenirSanteDepliees();
  rendreSante(santeDerniers, true);
  if (!$('#vueEnsemble').hidden) equilibrerMur();
}
if ($('#santeTout')) $('#santeTout').onclick = basculerSanteTout;

/* `liste` = [{systeme, nombre}]. Le titre change selon la source : systèmes
   d'exploitation quand l'annuaire répond, catégories d'équipement sinon —
   une carte vide n'apprend rien à personne. */
function rendreParc(liste, titre) {
  const l = liste || [];
  if (!aChange('parc', (titre || '') + '|' + JSON.stringify(l))) return;
  const h2 = document.querySelector('[data-carte="parc"] h2');
  if (h2 && titre) h2.textContent = titre;
  const hote = $('#parc'); hote.textContent = '';
  if (!l.length) {
    const v = document.createElement('p'); v.className = 'sd-attente';
    v.textContent = 'Répartition pas encore connue : elle se remplit avec l’annuaire et les premiers relevés.';
    hote.append(v);
    return;
  }
  const max = Math.max(1, ...l.map(x => x.nombre));
  l.forEach((x, i) => {
    const b = document.createElement('div'); b.className = 'barre';
    const et = document.createElement('div'); et.className = 'etiq';
    const g = document.createElement('span'); g.textContent = beau(x.systeme);
    const n = document.createElement('b'); n.textContent = fmtNb(x.nombre);
    et.append(g, n);
    const piste = document.createElement('div'); piste.className = 'piste';
    const jauge = document.createElement('div'); jauge.className = 'jauge';
    jauge.style.background = `var(--cat-${i % 7})`;
    piste.append(jauge); b.append(et, piste); hote.append(b);
    jauge.style.width = (x.nombre / max * 100) + '%';
  });
}

const NOM_TYPE = { datacenter: 'Datacenter', dmz: 'DMZ', serveurs: 'Serveurs', vpn: 'VPN', wifi: 'Wi-Fi', site: 'Site' };
// (lot 289-290) « pas un site physique », ou « fait partie de … » s'il est rattaché à un site
function libelleNonPhysique(s, sites) {
  const c = s.partieDe && (sites || []).find(x => x.cidr === s.partieDe);
  return c ? 'fait partie de « ' + c.nom + ' »' : 'pas un site physique';
}
function rendreSites(sites, lieux) {
  const ls = lieux || {};
  if (!aChange('sites', [sites, ls])) return;
  const tb = $('#sites'); tb.textContent = '';
  if (!sites.length) {
    const tr = document.createElement('tr'); tr.className = 'ligne-vide';
    const td = document.createElement('td'); td.colSpan = 4;
    td.textContent = 'Aucun site connu : ni l’annuaire ni config.json n’en déclarent pour l’instant.';
    tr.append(td); tb.append(tr);
  }
  for (const s of sites) {
    const tr = document.createElement('tr'); tr.className = 'clic';
    tr.onclick = () => ouvrirPlanSite(s);
    rendreActivable(tr, () => ouvrirPlanSite(s));
    // (lot 114, « que ça tienne dans le carré sans avoir à jouer avec l'ascenseur horizontal ») quatre colonnes au lieu
    // de six : le code et le sous-réseau passent sous le nom du site, en petit
    const c1 = document.createElement('td'); c1.className = 'site-cel';
    const nm = document.createElement('span'); nm.className = 'site-nom'; nm.textContent = s.nom;
    const sous = document.createElement('span'); sous.className = 'site-sous';
    // (lot 289) un réseau qui n'est pas un site physique reste dans la liste (pour le rouvrir), signalé comme tel
    sous.textContent = [s.code, s.cidr, s.nonPhysique ? libelleNonPhysique(s, sites) : ''].filter(Boolean).join(' · ');
    c1.append(nm);
    // (carte étroite : la colonne « Type » s'efface, le type — sauf un simple site — suit le nom ; accueil.css)
    if (s.type && s.type !== 'site') { const tm = document.createElement('span'); tm.className = 'etiquette site-type-mini t-' + s.type; tm.textContent = NOM_TYPE[s.type] || s.type; nm.append(' ', tm); }
    c1.append(sous);
    const c4 = document.createElement('td');
    const e = document.createElement('span'); e.className = 'etiquette t-' + s.type; e.textContent = NOM_TYPE[s.type] || s.type;
    c4.append(e);
    const c5 = document.createElement('td');
    if (s.hotesReleves === undefined || s.hotesReleves === null) { c5.className = 'cidr'; c5.textContent = '—'; }
    else {
      const n = document.createElement('span'); n.textContent = s.hotesReleves;
      c5.append(n);
      if (s.injoignables > 0) { const b = document.createElement('span'); b.className = 'site-ko'; b.textContent = ' ' + s.injoignables + ' injoignable' + (s.injoignables > 1 ? 's' : ''); c5.append(b); }
    }
    // l'adresse du site, et de quoi la donner ou la corriger sans passer par la carte
    const c6 = document.createElement('td'); c6.className = 'site-adr';
    const l = ls[s.cidr];
    const txt = document.createElement('span');
    txt.textContent = (l && typeof l === 'object' && l.adresse) ? l.adresse : (typeof l === 'string' && l ? 'commune : ' + l : '—');
    if (!(l && typeof l === 'object' && l.adresse)) txt.className = 'site-adr-vide';
    const ba = document.createElement('button'); ba.type = 'button'; ba.className = 'bouton-lien';
    ba.textContent = (l && typeof l === 'object' && l.adresse) ? 'Modifier' : 'Donner l’adresse';
    ba.setAttribute('aria-label', ba.textContent + ' — ' + s.nom);
    ba.onclick = (ev) => { ev.stopPropagation(); if (window.PhareAccueil) window.PhareAccueil.situer(s); };
    ba.onkeydown = (ev) => ev.stopPropagation();   // Entrée sur le bouton n'ouvre pas aussi le plan
    c6.append(txt, ba);
    tr.append(c1, c4, c5, c6); tb.append(tr);
  }
  // (lot 289) le compte : les sites physiques seuls, comme l'anneau de l'accueil et la télé ; les autres réseaux à part
  const nPhys = sites.filter(s => !s.nonPhysique).length, nAutres = sites.length - nPhys;
  $('#siteCompte').textContent = sites.length ? '(' + nPhys + (nAutres ? ' + ' + nAutres + ' ' + (nAutres > 1 ? 'réseaux' : 'réseau') : '') + ')' : '';
}

/* calage des cartes : chaque carte rejoint la colonne la plus courte */
/* Depuis la refonte de l'accueil, seules les cartes de détail vivent dans le
   mur ; santé, sites, journal, consommables et fin de support ont leur rangée. */
const MUR_ORDRE = ['previsions', 'versions', 'inconnus', 'certificats', 'parc'];

/* Ouvre la fiche d'une machine depuis n'importe quel écran. La liste des
   machines n'est chargée que par l'onglet Machines : depuis l'accueil, un clic
   sur une machine épinglée la cherchait dans une liste vide, et rien ne se
   passait. On la charge donc d'abord s'il le faut. */
async function ouvrirMachineIp(ip, o) {
  let mm = machinesCache.find(x => x.ip === ip);
  if (!mm) { await chargerMachines(); mm = machinesCache.find(x => x.ip === ip); }
  if (mm) ouvrirHote(mm, o);
}
window.ouvrirMachineIp = ouvrirMachineIp;

/* Suivi rapproché : les machines que l'exploitant garde à l'œil. Une carte par
   machine, avec ce qui compte pour ELLE — mémoire, processeur et disque d'un
   serveur ; secteur, batterie et autonomie d'un onduleur ; ports d'un switch —,
   ses alertes en toutes lettres, un clic pour la fiche, une croix pour la
   retirer. Jusqu'au 30/10, de simples puces sans mesure, en haut de page. */
const epinglesRetires = new Set();   // retirées ici, en attendant que le serveur suive
// (et, depuis le 03/11, AJOUTÉES ici : montrées tout de suite, le serveur ne les
// publiant qu'à la fin de son tour de collecte — « quelques secondes » d'attente)
const epinglesAjoutes = new Map();   // ip -> { m, le }
function dureeCourte(sec) {
  if (sec == null || isNaN(sec)) return '';
  const h = sec / 3600;
  if (h < 1) return Math.max(1, Math.round(sec / 60)) + ' min';
  if (h < 48) return Math.floor(h) + ' h';
  return Math.floor(h / 24) + ' j';
}
function rendreEpingles(liste, alertes) {
  const carte = $('#epingles');
  if (!carte) return;
  const brute = liste || [];
  // une machine retirée l'est pour de bon dès que le serveur ne la publie plus
  for (const ip of [...epinglesRetires]) if (!brute.some(m => m.ip === ip)) epinglesRetires.delete(ip);
  // une machine ajoutée ici, jusqu'à ce que le serveur la publie (une minute au plus)
  for (const [ip, a] of [...epinglesAjoutes]) if (brute.some(m => m.ip === ip) || Date.now() - a.le > 60000) epinglesAjoutes.delete(ip);
  const l = brute.filter(m => !epinglesRetires.has(m.ip)).concat([...epinglesAjoutes.values()].map(a => a.m));
  if (!l.length) { carte.hidden = true; empreintes['epingles'] = null; return; }
  const parIp = new Map();
  for (const a of (alertes || [])) {
    if (a.acquitte || a.silence) continue;
    const t = parIp.get(a.cible) || []; t.push(a); parIp.set(a.cible, t);
  }
  const ips = new Set(l.map(m => m.ip));
  // la durée de marche avance à chaque état reçu : arrondie au jour, elle ne force pas un dessin à chaque battement
  const cle = JSON.stringify([l, [...parIp].filter(([ip]) => ips.has(ip))],
    (k, v) => CHAMPS_VOLATILS.has(k) ? undefined : (k === 'uptimeSec' && typeof v === 'number' ? Math.floor(v / 86400) : v));
  if (!aChange('epingles', cle)) return;
  carte.hidden = false;
  $('#epinglesCompte').textContent = `(${l.length})`;
  const h = $('#epinglesCorps'); h.textContent = '';
  for (const m of l) h.append(carteSuivi(m, parIp.get(m.ip) || []));
  // (12/11) le bandeau : chaque machine en une puce — son état, son nom, la mesure
  // qui compte ; « Détailler » rend les cartes et leurs jauges
  const bande = $('#epinglesBande');
  if (bande) {
    bande.textContent = '';
    for (const m of l) bande.append(puceSuivi(m, parIp.get(m.ip) || []));
    const pb = document.createElement('button'); pb.type = 'button'; pb.className = 'ep-puce ep-puce-plus'; pb.textContent = '+';
    pb.title = 'Suivre une autre machine : cherchez-la, puis « Épingler » dans sa fiche'; pb.setAttribute('aria-label', 'Suivre une autre machine');
    pb.onclick = () => { if (window.PhareRecherche) window.PhareRecherche.ouvrir(''); };
    bande.append(pb);
  }

  // dernière tuile : comment en suivre une autre
  const plus = document.createElement('button'); plus.type = 'button'; plus.className = 'ep-ajout';
  const pg = document.createElement('span'); pg.className = 'ep-plus'; pg.setAttribute('aria-hidden', 'true'); pg.textContent = '+';
  const pt = document.createElement('span');
  const pt1 = document.createElement('strong'); pt1.textContent = 'Suivre une autre machine';
  const pt2 = document.createElement('small'); pt2.textContent = 'cherchez-la, puis « Épingler » dans sa fiche';
  pt.append(pt1, pt2); plus.append(pg, pt);
  plus.onclick = () => { if (window.PhareRecherche) window.PhareRecherche.ouvrir(''); };
  h.append(plus);
}
const etatSuivi = (m) => m.silenceJusqua ? 'silence'
  : (m.niveau && m.niveau !== 'ok') ? m.niveau
    : (m.etat === 'ok' ? 'ok' : (m.etat === 'injoignable' ? (m.horsService ? 'eteint' : 'critique') : 'inconnu'));
/* La puce d'une machine suivie (12/11) : son état, son nom court, et ce qui
   compte pour elle — son alerte la plus grave, sinon sa mesure la plus haute. */
function resumeSuivi(m, als) {
  if (als.length) {
    const a = als.slice().sort((x, y) => (x.gravite === 'critique' ? 0 : 1) - (y.gravite === 'critique' ? 0 : 1))[0];
    return String(a.raison || '').replace(/\s*\((?:[^()]|\([^()]*\))*\)/g, '').replace(/\s+—\s.*$/, '').replace(/\s*:\s.*$/, '') + (als.length > 1 ? ' (+' + (als.length - 1) + ')' : '');
  }
  if (m.silenceJusqua) return 'en silence';
  if (m.etat === 'injoignable') return m.horsService ? 'éteinte, hors service' : 'ne répond pas';
  const mt = m.metriques, sn = m.snmp, ond = sn && sn.onduleur;
  if (ond) return (ond.surBatterie ? 'sur batterie' : 'sur secteur') + (ond.chargePct != null ? ' · batterie ' + Math.round(ond.chargePct) + ' %' : '');
  if (mt && mt.disponible) {
    const c = [];
    if (mt.ramPct != null) c.push(['mémoire', mt.ramPct]);
    if (mt.cpuPct != null) c.push(['processeur', mt.cpuPct]);
    const ds = mt.disques || [];
    if (ds.length) { const pire = ds.reduce((a, b) => (a.pctLibre <= b.pctLibre ? a : b)); c.push(['disque ' + String(pire.lettre || '').replace(/:$/, ''), 100 - pire.pctLibre]); }
    if (c.length) { const [n, v] = c.sort((a, b) => b[1] - a[1])[0]; return n + ' ' + Math.round(v) + ' %'; }
  }
  // (lot 189) une borne : ses clients
  if (m.unifi && m.unifi.typeUnifi === 'uap' && m.unifi.clients != null) return m.unifi.clients + (m.unifi.clients > 1 ? ' clients' : ' client');
  if (sn && sn.atteignable && sn.nbPorts) return (sn.portsActifs ?? '?') + '/' + ((m.type === 'Equipement reseau' || m.type === 'Routeur') ? nbPortsLus(sn) : sn.nbPorts) + ' ports';
  // (ADRIA, 16/12) ni agent ni SNMP : son temps de réponse moyen sur 5 min, et ses pertes s'il y en a
  if (m.etat === 'ok' && m.lien && m.lien.moy != null) return 'ping ' + (m.lien.moy > 0 ? m.lien.moy + ' ms' : '< 1 ms') + (m.lien.perte ? ' · ' + m.lien.perte + ' % perdus' : '');
  return m.etat === 'ok' ? 'répond' : '';
}
function puceSuivi(m, als) {
  const et = etatSuivi(m), nomM = m.nom || m.ip;
  const b = document.createElement('button'); b.type = 'button'; b.className = 'ep-puce'; b.dataset.etat = et; b.dataset.ip = m.ip;
  b.append(pastilleEtat(et === 'silence' ? 'inconnu' : et));
  const n = document.createElement('strong'); n.textContent = /^\d+\.\d+\.\d+\.\d+$/.test(nomM) ? nomM : String(nomM).split('.')[0];
  const r = document.createElement('span'); r.className = 'ep-p-r'; r.textContent = resumeSuivi(m, als);
  b.append(n, r);
  b.title = nomM + ' — ' + [beau(m.type || 'Hôte'), m.ip, m.site].filter(Boolean).join(' · ') + ' — ouvrir la fiche';
  b.onclick = () => ouvrirMachineIp(m.ip);
  return b;
}
// « Détailler » : les cartes du suivi rapproché, avec leurs jauges ; le choix est retenu sur ce poste
{
  const bd = $('#epinglesDetailler'), corps = $('#epinglesCorps');
  if (bd && corps) {
    const poser = (ouvert) => { corps.hidden = !ouvert; bd.setAttribute('aria-expanded', String(ouvert)); bd.textContent = ouvert ? 'Replier' : 'Détailler'; };
    let ouvert = false; try { ouvert = localStorage.getItem('phare.accueil.suivi') === 'detail'; } catch { /* navigation privée */ }
    poser(ouvert);
    bd.onclick = () => { ouvert = !ouvert; poser(ouvert); try { localStorage.setItem('phare.accueil.suivi', ouvert ? 'detail' : ''); } catch { /* tant pis */ } };
  }
}
const suiviCorrOuverts = new Set();   // (lot 216) les machines du suivi dont « Comment corriger » est ouvert
function carteSuivi(m, als) {
  const et = etatSuivi(m);
  const c = document.createElement('article'); c.className = 'ep-carte'; c.dataset.etat = et;
  const nomM = m.nom || m.ip;

  const tete = document.createElement('div'); tete.className = 'ep-tete';
  tete.append(pastilleEtat(et === 'silence' ? 'inconnu' : et));
  // le nom est le bouton ; il couvre toute la carte (voir .ep-nom::after)
  const n = document.createElement('button'); n.type = 'button'; n.className = 'ep-nom'; n.textContent = nomM;
  n.title = 'Ouvrir la fiche de ' + nomM;
  n.onclick = () => ouvrirMachineIp(m.ip);
  tete.append(n);
  // (lot 193, « pourquoi je n'ai pas mon petit logo ici ? ») le switch où est branché le routeur : le même pictogramme que sur sa fiche
  if (m.portsResume && m.portsResume.routeurPort) {
    const nP = String(m.portsResume.routeurPort), lib = 'Relié au routeur · ' + (/^\d+$/.test(nP) ? 'port ' + nP : nP);
    const r = document.createElement('span'); r.className = 'ep-routeur'; r.title = lib; r.setAttribute('role', 'img'); r.setAttribute('aria-label', lib);
    r.append(picto('routeurs')); tete.append(r);
  }
  const x = document.createElement('button'); x.type = 'button'; x.className = 'ep-retirer'; x.textContent = '✕';
  x.setAttribute('aria-label', 'Retirer ' + nomM + ' du suivi rapproché'); x.title = 'Retirer du suivi rapproché';
  x.onclick = () => {
    epinglesRetires.add(m.ip);
    c.remove();
    const puce = [...document.querySelectorAll('#epinglesBande .ep-puce')].find(p => p.dataset.ip === m.ip);
    if (puce) puce.remove();
    const reste = $('#epinglesCorps').querySelectorAll('.ep-carte').length;
    if (!reste) $('#epingles').hidden = true; else $('#epinglesCompte').textContent = `(${reste})`;
    envoyerCommande({ type: 'epingler', ip: m.ip, on: false }).catch(() => { epinglesRetires.delete(m.ip); empreintes['epingles'] = null; });
  };
  tete.append(x);
  c.append(tete);

  const sous = document.createElement('p'); sous.className = 'ep-sous';
  sous.textContent = [beau(m.type || 'Hôte'), m.ip, m.site].filter(Boolean).join(' · ');
  // (lot 200) la version SNMP employée, au bout de la ligne (au survol : le détail)
  { const sE = snmpDe(m); if (sE && !sE.unifi) { sous.append(document.createTextNode(' · '), Object.assign(document.createElement('span'), { className: 'ep-snmp', textContent: 'SNMP ' + sE.v + (sE.v3 ? ' (v3 prêt)' : ''), title: snmpLong(sE) })); } }
  c.append(sous);

  // Les mesures en barres (sa préférence, le 30/10 après-midi : « des barres
  // vertes comme avant, mais mieux faites ») : libellé et complément à gauche,
  // valeur à droite, puis une barre épaisse aux bouts arrondis. La barre est
  // verte, orange ou rouge selon le seuil, et son fond est un ton clair de SA
  // couleur : l'état se lit sur toute la longueur. Au-delà du seuil, un « ! »
  // ou un « ✕ » devant la valeur, pour ne pas dépendre de la seule couleur.
  const mt = m.metriques, sn = m.snmp, ond = sn && sn.onduleur;
  const mes = document.createElement('div'); mes.className = 'ep-mesures';
  // pct : remplissage de la barre (null = pas de barre, une simple valeur)
  const tuile = (nom, val, sous, niveau, pct) => {
    const t = document.createElement('div'); t.className = 'ep-m';
    if (niveau) t.dataset.niveau = niveau;
    const tete = document.createElement('div'); tete.className = 'ep-m-tete';
    const e = document.createElement('span'); e.className = 'ep-m-nom'; e.textContent = nom;
    if (sous) { const s = document.createElement('span'); s.className = 'ep-m-sous'; s.textContent = sous; e.append(s); }
    const v = document.createElement('strong'); v.className = 'ep-m-val';
    if (niveau) { const g = document.createElement('span'); g.className = 'ep-m-g'; g.setAttribute('aria-hidden', 'true'); g.textContent = niveau === 'critique' ? '✕' : '!'; v.append(g); }
    v.append(val);
    tete.append(e, v); t.append(tete);
    if (pct != null) {
      const p = document.createElement('div'); p.className = 'ep-m-piste'; p.setAttribute('aria-hidden', 'true');
      const f = document.createElement('div'); f.className = 'ep-m-barre';
      f.style.width = Math.max(3, Math.min(100, pct)) + '%';
      p.append(f); t.append(p);
    }
    t.title = nom + ' : ' + val + (sous ? ' — ' + sous : '') + (niveau === 'critique' ? ' (critique)' : (niveau === 'alerte' ? ' (à surveiller)' : ''));
    mes.append(t);
  };
  const go = (o) => (o == null ? '' : (o >= 1024 ** 4 ? (o / 1024 ** 4).toLocaleString('fr-FR', { maximumFractionDigits: 1 }) + ' To' : Math.round(o / 1024 ** 3).toLocaleString('fr-FR') + ' Go'));
  const occupation = (pct) => (pct >= 90 ? 'critique' : (pct >= 75 ? 'alerte' : ''));
  if (ond) {
    if (ond.surBatterie != null) tuile('Secteur', ond.surBatterie ? 'coupé, sur batterie' : '✓ présent', '', ond.surBatterie ? 'critique' : '', null);
    // une batterie pleine est une bonne nouvelle : la barre est verte quand elle est haute
    if (ond.chargePct != null) tuile('Batterie', Math.round(ond.chargePct) + ' %', ond.autonomieMin != null ? Math.round(ond.autonomieMin) + ' min d’autonomie' : '', ond.chargePct < 25 ? 'critique' : (ond.chargePct < 50 || (ond.autonomieMin != null && ond.autonomieMin < 10) ? 'alerte' : ''), ond.chargePct);
    if (ond.chargeSortiePct != null) tuile('Charge', Math.round(ond.chargeSortiePct) + ' %', 'de sa capacité', ond.chargeSortiePct > 90 ? 'alerte' : '', ond.chargeSortiePct);
    if (ond.temperatureC != null) tuile('Température', Math.round(ond.temperatureC) + ' °C', '', '', null);
  } else if (mt && mt.disponible) {
    if (mt.ramPct != null) tuile('Mémoire', Math.round(mt.ramPct) + ' %', mt.ramTotaleOctets ? go(mt.ramUtiliseeOctets) + ' sur ' + go(mt.ramTotaleOctets) : '', occupation(mt.ramPct), mt.ramPct);
    if (mt.cpuPct != null) tuile('Processeur', Math.round(mt.cpuPct) + ' %', '', occupation(mt.cpuPct), mt.cpuPct);
    const ds = mt.disques || [];
    if (ds.length) {
      const pire = ds.reduce((a, b) => (a.pctLibre <= b.pctLibre ? a : b));
      const occ = 100 - pire.pctLibre;
      tuile('Disque ' + String(pire.lettre || '').replace(/:$/, ''), occ + ' %', (pire.libreOctets != null ? go(pire.libreOctets) : pire.libreGo + ' Go') + ' libres', occupation(occ), occ);
    }
  } else if (m.unifi && m.unifi.typeUnifi === 'uap') {
    // (lot 189, « pareil pour une borne Wi-Fi ») ce que le contrôleur en dit : ses clients, le débit de son câble, les
    // watts que lui fournit sa prise (connus seulement d'un switch UniFi), sa température
    const u = m.unifi;
    if (u.clients != null) tuile('Clients', String(u.clients), u.satisfaction != null ? 'satisfaction ' + u.satisfaction + ' %' : '', u.satisfaction != null && u.satisfaction < 50 ? 'alerte' : '', null);
    // (la vitesse du câble et le switch qui l'alimente : au survol — en sous-titre, ils étaient coupés)
    if (u.uplinkBas != null || u.uplinkHaut != null) {
      tuile('Débit', '↓ ' + debit(u.uplinkBas) + ' ↑ ' + debit(u.uplinkHaut), '', '', null);
      const tD = mes.lastChild; tD.title = 'Débit : ' + debit(u.uplinkBas) + ' reçus, ' + debit(u.uplinkHaut) + ' envoyés' + (u.uplinkVitesse ? ' — câble à ' + debit(u.uplinkVitesse * 1000) : '') + ' (contrôleur UniFi)';
    }
    if (u.poeW != null) {
      tuile('PoE', wattsFr(u.poeW) + ' W', u.uplinkPort != null ? 'port ' + u.uplinkPort : '', '', null);
      if (u.uplinkNom) mes.lastChild.title = 'PoE : ' + wattsFr(u.poeW) + ' W fournis par ' + u.uplinkNom + (u.uplinkPort != null ? ', port ' + u.uplinkPort : '');
    }
    if (u.temperatureC != null) tuile('Température', Math.round(u.temperatureC) + ' °C', '', u.surchauffe ? 'alerte' : '', null);
    if (!mes.childNodes.length) { const p = document.createElement('p'); p.className = 'ep-vide'; p.textContent = 'Le contrôleur UniFi n’en dit pas plus pour l’instant'; mes.append(p); }
  } else if (sn && sn.atteignable && sn.nbPorts) {
    const reseau = (m.type === 'Equipement reseau' || m.type === 'Routeur');
    const nbP = reseau ? nbPortsLus(sn) : sn.nbPorts;
    tuile(reseau ? 'Ports actifs' : 'Interfaces', (sn.portsActifs ?? '?') + ' / ' + nbP, '', '', (sn.portsActifs || 0) / nbP * 100);
    // (lot 189, sa demande : « la conso PoE et le débit ») ce que le switch fournit en PoE, sur son budget ; le débit de
    // sa liaison montante à la dernière mesure (moyenne entre deux lectures SNMP, 15 min ; l'instant pour un switch UniFi)
    const pz = m.poe;
    if (pz && pz.consoW != null) {
      const pctP = pz.budgetW ? pz.consoW / pz.budgetW * 100 : null, nA = (pz.portsAlimentes || []).length;
      tuile('PoE', wattsFr(pz.consoW) + (pz.budgetW ? ' / ' + wattsFr(pz.budgetW) : '') + ' W', nA ? nA + (nA > 1 ? ' prises' : ' prise') : '', pctP != null && pctP >= 90 ? 'alerte' : '', pctP);
    }
    const pr = m.portsResume;
    const nomPort = (n) => (/^\d+$/.test(String(n)) ? 'port ' + n : String(n));
    const hh = pr && pr.lu ? new Date(pr.lu).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : '';
    if (pr && pr.routeurPort && (pr.routeurKbpsIn != null || pr.routeurKbpsOut != null)) {
      // (lot 191, « chaque switch maître, celui qui est connecté au routeur, a un débit entrant/sortant de 100 Mb/s max »)
      // la prise du routeur : ce qui entre dans le site (↓) et ce qui en sort (↑), en jauge sur le lien du site
      // (sur une seule ligne « ↓ … ↑ … », le libellé était coupé : deux lignes, chacune sa jauge)
      const maxK = pr.routeurLienMbps ? pr.routeurLienMbps * 1000 : null;
      const titreL = (pr.routeurMontante ? 'sur sa liaison montante vers le routeur (' : 'sur la prise du routeur (') + nomPort(pr.routeurPort) + ')' +(maxK ? ', lien du site à ' + debit(maxK) : '') + (hh ? ' — mesuré à ' + hh : '');
      for (const [nomL, k] of [['Entrant', pr.routeurKbpsIn], ['Sortant', pr.routeurKbpsOut]]) {
        if (k == null) continue;
        const pctL = maxK ? k / maxK * 100 : null;
        // (lot 192, « pourquoi entrant 100 Mb/s et sortant rien ? on a la même chose en entrée et en sortie ») le lien est
        // symétrique : « sur 100 Mb/s » sur les deux lignes
        // (lot 219, « des valeurs de fou sur l'entrant/sortant, je ne vois pas ça dans la console UniFi ») le PORT mesuré est écrit
        // (à la DG : le port 20, celui des VLAN 11 et 18 vers le routeur — pas la liaison montante du switch, que la console met
        // en avant) ; c'est un débit DU MOMENT (moyenne du contrôleur sur une trentaine de secondes), il saute d'une lecture à l'autre
        tuile(nomL, debit(k), nomPort(pr.routeurPort) + (pr.routeurMontante ? ' (montante)' : ' (routeur)') + (maxK ? ' · sur ' + debit(maxK) : ''), pctL != null && pctL >= 95 ? 'critique' : (pctL != null && pctL >= 80 ? 'alerte' : ''), pctL);
        mes.lastChild.title = 'Débit ' + nomL.toLowerCase() + ' du site : ' + debit(k) + ', ' + titreL + '\nDébit du moment : la moyenne du contrôleur sur une trentaine de secondes (ou de la dernière lecture SNMP), relue toutes les 2 min — il varie beaucoup d’une lecture à l’autre.';
      }
    } else if (pr && pr.uplinkKbps != null) {
      // le débit de sa liaison montante, en jauge sur la vitesse de la prise (lot 191 : une barre, comme les autres lignes)
      tuile('Débit', debit(pr.uplinkKbps), (pr.uplinkNom ? nomPort(pr.uplinkNom) : 'liaison montante') + (hh ? ' · ' + hh : ''), '', pr.uplinkVitesse ? pr.uplinkKbps / (pr.uplinkVitesse * 1000) * 100 : null);
    }
    // (lot 190, « enlève le nombre de clients sur le switch ») les clients ne se lisent plus que sur une borne
    if (m.unifi && m.unifi.temperatureC != null) tuile('Température', Math.round(m.unifi.temperatureC) + ' °C', '', m.unifi.surchauffe ? 'alerte' : '', null);
  } else if (m.etat === 'ok' && m.lien && m.lien.moy != null) {
    // (ADRIA, 16/12, « reprendre les infos pour la centrale d'alarme dans le suivi rapproché ») ni agent ni SNMP : ce que le ping
    // en dit, résumé toutes les 5 min par le collecteur (m.lien) — temps de réponse, gigue, pertes ; « ! » à partir de deux
    // fenêtres de suite dégradées, instables ou en pertes (la règle de la colonne « liaison » des routeurs). La courbe est sur sa fiche.
    const L = m.lien;
    const hhL = L.vu ? new Date(L.vu).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : '';
    const msTxt = (v) => (v > 0 ? v + ' ms' : '< 1 ms');
    tuile('Temps de réponse', msTxt(L.moy), 'moyenne sur 5 min' + (L.ref != null ? ' · habituel ' + msTxt(Math.round(L.ref)) : ''), L.degradee >= 2 ? 'alerte' : '', null);
    tuile('Gigue', L.gigue + ' ms', 'écart lent / rapide', L.instable >= 2 ? 'alerte' : '', null);
    tuile('Pertes', L.perte + ' %', hhL ? 'mesuré à ' + hhL : '', L.perte >= 50 ? 'critique' : (L.pertes >= 2 ? 'alerte' : ''), null);
  } else {
    const p = document.createElement('p'); p.className = 'ep-vide';
    p.textContent = m.etat === 'injoignable' ? (m.horsService ? 'Éteinte, hors de ses heures de service' : 'Ne répond pas au ping')
      : (m.etat === 'ok' ? 'Répond au ping · aucune mesure détaillée (ni agent, ni SNMP)' : 'Pas encore de mesure');
    mes.append(p);
  }
  c.append(mes);

  // les alertes en attente, en toutes lettres : la plus grave d'abord
  if (als.length) {
    const tri = als.slice().sort((a, b) => (a.gravite === 'critique' ? 0 : 1) - (b.gravite === 'critique' ? 0 : 1));
    // (lot 216, « sur le suivi, c'est pareil, le gros pavé ») le problème seul, sans la consigne ni la liste des CVE, sur trois
    // lignes au plus ; la consigne repliée sous « Comment corriger », le texte entier au survol
    const brut = String(tri[0].raison || '');
    const court = problemeCourt(brut).replace(/\s*\((?:CVE|KB)[^)]*\)/g, '').trim();
    const blocA = document.createElement('div'); blocA.className = 'ep-alerte'; blocA.dataset.niveau = tri[0].gravite === 'critique' ? 'critique' : 'alerte';
    const p = document.createElement('p'); p.className = 'ep-alerte-pb';
    p.textContent = (tri[0].gravite === 'critique' ? '✕ ' : '! ') + court + (tri.length > 1 ? ' (+' + (tri.length - 1) + ')' : '');
    if (court !== brut.trim()) p.title = brut;
    blocA.append(p);
    const corr = detailsCorriger(brut, 'ep-corr');
    if (corr) {
      // la carte est refaite quand ses mesures bougent : « Comment corriger » reste ouvert si on l'avait ouvert
      if (suiviCorrOuverts.has(m.ip)) corr.open = true;
      corr.addEventListener('toggle', () => { if (corr.open) suiviCorrOuverts.add(m.ip); else suiviCorrOuverts.delete(m.ip); });
      blocA.append(corr);
    }
    c.append(blocA);
  }

  // le pied : depuis quand elle tourne, ou qu'elle est en silence
  const up = (mt && mt.disponible && mt.uptimeSec) || (sn && sn.atteignable && sn.uptimeSec) || null;
  const pied = document.createElement('p'); pied.className = 'ep-pied';
  if (m.silenceJusqua) pied.textContent = '⏸ en silence jusqu’à ' + new Date(m.silenceJusqua).toLocaleString('fr-FR', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
  else if (up) pied.textContent = 'en marche depuis ' + dureeCourte(up);
  if (pied.textContent) c.append(pied);
  return c;
}
/* Les écarts avec le schéma réseau restent calculés et publiés dans /api/etat,
   mais n'encombrent plus le tableau de bord : on y vient pour savoir si quelque
   chose va mal maintenant, pas pour auditer la documentation. */

/* journal : changements d'état horodatés ; seuls les nouveaux s'animent */
const TXT_ETAT = { ok: 'rétabli', alerte: 'en alerte', critique: 'en panne', inconnu: 'état inconnu' };
let dernierEvt = null;
function rendreJournal(evts) {
  if (!aChange('journal', evts)) return;
  const ol = $('#journal'); ol.textContent = '';
  if (!evts.length) {
    const li = document.createElement('li'); li.className = 'vide';
    li.textContent = 'Aucun changement d’état depuis le démarrage.'; ol.append(li);
  }
  for (const e of evts) {
    const li = document.createElement('li'); li.dataset.etat = e.vers;
    if (dernierEvt && e.date > dernierEvt) li.classList.add('neuf');
    const p = document.createElement('span'); p.className = 'pastille'; p.textContent = GLYPHE[e.vers] || 'i';
    const h = document.createElement('time'); h.textContent = new Date(e.date).toLocaleTimeString('fr-FR');
    const t = document.createElement('span');
    // (lot 154) le problème court ; la consigne « → corriger : … » entière au survol (elle est dans les alertes)
    const court = problemeCourt(e.libelle);
    t.textContent = e.vers === 'info' ? court : `${court} — ${TXT_ETAT[e.vers] || e.vers}`;
    if (court !== String(e.libelle || '')) t.title = e.libelle;
    li.append(p, h, t); ol.append(li);
  }
  dernierEvt = evts[0]?.date ?? dernierEvt;
  $('#journalCompte').textContent = evts.length ? `(${evts.length})` : '';
}

/* ---- relevé réseau (balayage d'un sous-réseau à la demande) ---- */
function peuplerCidr() {
  const sel = $('#releveCidr'); if (!sel || !dernierEtat) return;
  const sites = dernierEtat.inventaire?.sites || [];
  const actuel = sel.value;
  sel.textContent = '';
  for (const s of sites) {
    const o = document.createElement('option'); o.value = s.cidr; o.textContent = `${s.cidr} — ${s.nom}`;
    sel.append(o);
  }
  if (actuel) sel.value = actuel;
}
/* Le relevé que l'EXPLOITANT a demandé, retenu à part.
   Phare balaie le parc en permanence, sous-réseau par sous-réseau. Le relevé
   planifié suivant démarrait quelques secondes après la fin du relevé manuel et
   prenait sa place dans `etat.decouverte` : le résultat qu'on venait de demander
   était remplacé sous les yeux, sans explication. On garde donc le sien, et on
   signale simplement qu'un balayage automatique tourne par ailleurs. */
let cidrManuel = null;
let releveManuel = null;
$('#releveLancer').onclick = async () => {
  const cidr = ($('#releveCidrLibre').value.trim() || $('#releveCidr').value || '').trim();
  if (!cidr) { $('#releveMsg').textContent = 'Indiquez un sous-réseau.'; return; }
  cidrManuel = cidr; releveManuel = null;
  $('#releveMsg').textContent = 'Lancement…'; $('#releveHotes').textContent = '';
  try { await envoyerCommande({ type: 'scan', cidr }); }
  catch { $('#releveMsg').textContent = 'Serveur injoignable.'; }
};
$('#releveStop').onclick = () => envoyerCommande({ type: 'stop-scan' });

function rendreReleve(d) {
  if (!d) return;
  // Est-ce le relevé demandé ici ? On le retient tant qu'il vit, et après sa fin.
  if (cidrManuel && d.cidr === cidrManuel) { releveManuel = d; }
  let auto = null;
  if (releveManuel && d.cidr !== cidrManuel) {
    // un balayage planifié a pris la main : on continue d'afficher le nôtre
    auto = d;
    d = releveManuel;
  }
  $('#releveMsg').textContent = d.message || '';
  $('#releveProgresEnv').hidden = false;
  $('#releveJauge').style.width = Math.round((d.progression || 0) * 100) + '%';
  $('#releveStop').hidden = !d.enCours;
  $('#releveLancer').disabled = d.enCours;
  const enFond = $('#releveFond');
  if (enFond) {
    enFond.hidden = !auto;
    if (auto) {
      enFond.textContent = (auto.auto ? 'Balayage automatique' : 'Autre relevé') +
        ' en cours sur ' + auto.cidr + ' (' + Math.round((auto.progression || 0) * 100) +
        ' %) — votre relevé de ' + cidrManuel + ' reste affiché ci-dessous.';
    }
  }
  // la liste des hôtes relevés ne se refait que si elle a bougé
  if (!aChange('releve', [d.cidr, d.hotes || [], !!d.enCours])) return;
  const tb = $('#releveHotes'); tb.textContent = '';
  if (!(d.hotes || []).length) {
    const tr = document.createElement('tr'); tr.className = 'ligne-vide';
    const td = document.createElement('td'); td.colSpan = 5;
    td.textContent = d.enCours ? 'Relevé en cours : les hôtes apparaissent ici au fil du balayage.'
      : 'Aucun hôte n’a répondu sur ' + (d.cidr || 'ce sous-réseau') + '.';
    tr.append(td); tb.append(tr);
  }
  for (const h of (d.hotes || [])) {
    const tr = document.createElement('tr');
    const c1 = document.createElement('td'); c1.className = 'cidr'; c1.textContent = h.ip;
    const c2 = document.createElement('td'); c2.textContent = h.nom || '—';
    const c3 = document.createElement('td'); c3.textContent = beau(h.type);
    const c4 = document.createElement('td');
    const svc = h.services || [];
    if (svc.length) for (const s of svc) { const sp = document.createElement('span'); sp.className = 'svc'; sp.textContent = s.nom || s.port; c4.append(sp); }
    else c4.textContent = '—';
    const c5 = document.createElement('td'); c5.className = 'cidr'; c5.textContent = (h.ms >= 0 ? h.ms + ' ms' : '—');
    tr.append(c1, c2, c3, c4, c5); tb.append(tr);
  }
}

/* ---- détail d'un site (clic sur un nœud de la carte) ---- */
/* « Equipement reseau » était déclaré DEUX FOIS ici : la seconde entrée écrasait
   la première en silence. Une seule désormais — « Switch », qui est le mot que
   l'on emploie au quotidien. */
const BEAU_TYPE = {
  'Base de donnees': 'Base de données', 'Controleur de domaine': 'Contrôleur de domaine',
  'Equipement reseau': 'Switch', 'Telephone IP': 'Téléphone IP',
  'Hote': 'Hôte', 'Hote Linux / SSH': 'Hôte Linux / SSH', 'Hote (ports fermes)': 'Hôte (ports fermés)',
  'Serveur Windows': 'Serveur Windows', 'Poste Windows': 'Poste Windows',
  'NAS / stockage': 'NAS / stockage', 'Onduleur': 'Onduleur', 'Borne Wi-Fi': 'Borne Wi-Fi', 'Routeur': 'Routeur',
  // (lot 99) types reconnus à leur page web ou à leur certificat
  'Camera': 'Caméra', 'Televiseur': 'Téléviseur', 'Serveur telephonie': 'Serveur de téléphonie',
  // (lot 104) le classement de « Autres »
  'Terminal de paiement': 'Terminal de paiement', 'Disparu': 'Disparu (plus vu depuis 21 j)',
  // (lot 105) machine à affranchir, développeuse radio, distributeur de balles du golf : l'outil d'un métier
  'Equipement metier': 'Équipement métier',
  // (ADRIA) les passerelles LoRaWAN des capteurs (labo, halle) : une catégorie à elles, « équipement métier » perdait
  'Passerelle LoRaWAN': 'Passerelle LoRaWAN',
  // (lot 116) une centrale d'alarme intrusion (Ajax, GE Security), reconnue à son bail DHCP
  'Alarme': 'Centrale d’alarme'
};
const beau = (t) => BEAU_TYPE[t] || t;
/* (lot 99) L'identité précise d'un équipement (Collecte.ps1, Get-IdentiteEquipement) : « certain » quand l'appareil
   l'a dit lui-même (SNMP, contrôleur UniFi, titre de sa page), « probable » quand sa page ou son certificat le désigne. */
const CONFIANCE_IDENTITE = { certain: 'Certain', probable: 'Probable', indice: 'Indice' };
function blocIdentite(id) {
  const w = document.createElement('div'); w.className = 'sd-identite';
  const t = document.createElement('div'); t.className = 'sd-identite-tete';
  const p = document.createElement('strong'); p.textContent = id.produit;
  const b = document.createElement('span'); b.className = 'badge-confiance'; b.dataset.confiance = id.confiance || 'indice';
  b.textContent = CONFIANCE_IDENTITE[id.confiance] || 'Indice';
  b.title = id.confiance === 'certain' ? 'L’équipement le dit lui-même (SNMP, contrôleur UniFi, titre de sa page)' : 'Déduit de sa page web ou de son certificat : à confirmer si le doute est permis';
  t.append(p, b); w.append(t);
  const sous = [id.fabricant, id.systeme ? 'système : ' + id.systeme : ''].filter(Boolean).join(' · ');
  if (sous) { const s = document.createElement('div'); s.className = 'sd-identite-sous'; s.textContent = sous; w.append(s); }
  const preuves = [].concat(id.preuves || []).filter(Boolean);
  if (preuves.length) {
    const ul = document.createElement('ul'); ul.className = 'sd-identite-preuves';
    for (const x of preuves) { const li = document.createElement('li'); li.textContent = x; ul.append(li); }
    w.append(ul);
  }
  return w;
}
const ICONE = {
  'Base de données': '🗄️', 'Machine Windows': '🖥️', 'Serveur web': '🌐', 'Imprimante': '🖨️',
  'Hyperviseur': '▦', 'Contrôleur de domaine': '🛡️', 'Équipement réseau': '🔀', 'Téléphone IP': '📞', 'Hôte Linux / SSH': '🐧',
  'Serveur Windows': '🗃️', 'Poste Windows': '💻', 'Hôte': '•', 'Hôte (ports fermés)': '•',
  'Switch': '🔀', 'Routeur': '🛰️', 'NAS / stockage': '🗄️', 'Onduleur': '🔋', 'Borne Wi-Fi': '📶', 'Appareil mobile': '📱',
  'Interface de gestion': '🎛️', 'Serveur Linux': '🐧', 'Pare-feu': '🧱', 'Automate GTC': '🌡️', 'Affichage dynamique': '📺',
  'Appel malade': '🛎️', 'Appareil Wi-Fi': '📱',
  'Caméra': '📷', 'Téléviseur': '📺', 'Serveur de téléphonie': '☎️',
  'Terminal de paiement': '💳', 'Disparu (plus vu depuis 21 j)': '⌛', 'Équipement métier': '🧰', 'Passerelle LoRaWAN': '📡', 'Centrale d’alarme': '🚨'
};
// une adresse MAC « privée » : le bit « administrée localement » du premier octet (comme Test-MacPrivee, moteur/Unifi.ps1)
const macPrivee = (mac) => /^[0-9a-f]{2}[:-]/i.test(String(mac || '')) && (parseInt(String(mac).slice(0, 2), 16) & 2) === 2;
/* (lot 116) Les baux DHCP d'AD1 des dernières machines de « Autres », relevés à la main le 24/11 (Get-DhcpServerv4Lease) :
   l'adresse MAC (son fabricant d'après le registre IEEE de Phare, moteur/oui.tsv) et le nom que l'appareil se donne.
   En attendant que Phare lise le DHCP lui-même : les mêmes règles s'appliqueront alors aux baux lus, et cette table
   disparaîtra. Elle ne vaut que pour un « hôte » encore sans identité (une adresse redonnée à un appareil qui se montre
   ne garde pas ce classement). 10.10.26.30 (ATV) n'a pas de bail sur AD1 : adresse fixe, ou bail tenu par AD2. */
// (lot 170) la table vit dans le profil réseau du parc (« baux » de donnees/profil-reseau.json) : vide ailleurs
const bauxConnus = () => { const b = profilReseau().baux; return b && typeof b === 'object' ? b : {}; };
/* (lot 170) LE PROFIL RÉSEAU du parc, publié par le serveur dans l'état (« reseau », moteur/Profil.ps1) : les conventions
   d'adressage — à la FMT, routeur en .150 (adresses physiques .151 à .153), téléphonie en 172.16.<n° du site>, Wi-Fi en
   VLAN 22, DMZ 10.10.253… Ailleurs, rien tant qu'il n'est pas réglé : la page ne devine rien d'une adresse. */
const PROFIL_NEUTRE = { routeurs: { dernierOctet: null, physiques: [], interfaces: [] }, switchs: {}, telephonie: { site: '', reseau: '', autocom: '', vlan: 100 },
  vlans: { site: 1, wifi: null }, zonesServeurs: [], dmz: [], baux: {}, noms: {} };
function profilReseau() { const p = dernierEtat && dernierEtat.reseau; return p && typeof p === 'object' ? p : PROFIL_NEUTRE; }
// « 10.10.{n}.0/24 » et « 10.10.36.0/24 » → « 36 » ; '' quand la valeur ne suit pas le modèle (ou sans modèle)
function numeroModele(modele, valeur) {
  if (!modele || String(modele).indexOf('{n}') < 0) return '';
  const rx = new RegExp('^' + String(modele).replace(/[.*+?^${}()|[\]\\/]/g, '\\$&').replace('\\{n\\}', '(\\d+)') + '$');
  const m = String(valeur == null ? '' : valeur).match(rx);
  return m ? m[1] : '';
}
const formatModele = (modele, n) => (modele && n && String(modele).indexOf('{n}') >= 0 ? String(modele).replace('{n}', n) : '');
const telProfil = () => profilReseau().telephonie || PROFIL_NEUTRE.telephonie;
// une adresse du réseau de téléphonie (FMT : 172.16.<n>.x)
const estIpTelephonie = (ip) => !!numeroModele(telProfil().reseau, String(ip || '').split('.').slice(0, 3).join('.') + '.0/24');
// le VLAN d'un réseau usagers (box) : le sien, sinon celui du profil (FMT : 29), sinon rien de précis
const vlanUsagersDe = (r) => { const id = (r && r.vlan && r.vlan.id) || (profilReseau().vlans || {}).usagers; return id != null && id !== '' ? 'VLAN ' + id : 'réseau usagers'; };
// les routeurs qui répondent sur plusieurs réseaux : [{ nom, ips: [[ip, libellé du VLAN], …] }]
const routeursInterfaces = () => [].concat(profilReseau().routeurs && profilReseau().routeurs.interfaces || []).filter(r => r && Array.isArray(r.ips) && r.ips.length);
// un bail -> le type : « VFI-… » ou Verifone, un TPE ; « Ajax-… », « alarme… », Ajax Systems ou GE Security, une centrale
// d'alarme ; une MAC privée sans nom, un téléphone ou une tablette
function rangerParBail(m, b) {
  const t = (/^vfi-/i.test(b.nom) || /\b(verifone|ingenico|worldline)\b/i.test(b.fab)) ? 'Terminal de paiement'
    : (/^ajax-|alarme/i.test(b.nom) || /\b(ajax systems|ge security)\b/i.test(b.fab)) ? 'Alarme'
      : (!b.nom && macPrivee(b.mac)) ? 'Appareil mobile' : '';
  if (!t) return;
  m.typeOrigine = m.type; m.type = t;
  if (t === 'Appareil mobile') m.mobile = true;
  if (!m.nom && b.nom) m.nom = b.nom;
  if (!m.mac) m.mac = b.mac;
  if (!m.fabricant && b.fab) m.fabricant = b.fab;
  m.reconnu = 'bail DHCP' + (b.reserve ? ' (adresse réservée)' : '') + ' : '
    + [b.nom ? '« ' + b.nom + ' »' : 'sans nom', b.fab ? 'carte réseau ' + b.fab : (macPrivee(b.mac) ? 'adresse MAC privée' : '')].filter(Boolean).join(', ');
}
/* Un « hôte » sans aucun port ouvert, en Wi-Fi, que le contrôleur UniFi
   reconnaît pour un téléphone ou une tablette (adresse MAC privée, fabricant) :
   le serveur le marque `mobile`, l'interface le range parmi les appareils
   mobiles (02/11 : 163 « hôtes aux ports fermés » en Wi-Fi). */
function normaliserMachine(m) {
  // (lot 104) un « hôte » jamais identifié, qui ne répond plus depuis plus de 21 jours : une fiche morte (25 anciennes bornes
  // d'Avelgenwerzh, disparues les 26-27/10), rangée à part plutôt que dans « Autres » — le mode ménage les oublie d'un coup
  const DISPARU_MS = 21 * 86400000;
  if (m && /^Hote/.test(m.type || '') && m.etat !== 'ok' && m.dernierVu && Date.now() - Date.parse(m.dernierVu) > DISPARU_MS) { m.typeOrigine = m.type; m.type = 'Disparu'; }
  else if (m && m.mobile && /^Hote/.test(m.type || '')) m.type = 'Appareil mobile';
  // Sur un réseau Wi-Fi d'un site, sans nom et sans aucun port ouvert : un
  // téléphone, une tablette, un objet connecté de passage — pas un « autre »
  // (03/11 : 139 des 179 « ports fermés », surtout dans les EHPAD).
  else if (m && m.type === 'Hote (ports fermes)' && m.reseau === 'Wi-Fi' && !m.nom) m.type = 'Appareil Wi-Fi';
  // (lot 115, « tu avais trouvé à quoi correspondaient les équipements dans Autres ») un terminal de paiement reconnu au
  // fabricant de sa carte réseau (10.10.55.3 et .221, Golf-KBZ : Ingenico Terminals SAS) — ces fabricants ne font que ça
  else if (m && /^Hote/.test(m.type || '') && /\b(ingenico|verifone|worldline)\b/i.test(m.fabricant || '')) { m.typeOrigine = m.type; m.type = 'Terminal de paiement'; }
  // … et, en Wi-Fi, sans nom, une adresse MAC PRIVÉE (tirée au hasard, comme le font téléphones et tablettes) même avec
  // un port ouvert : 10.10.131.65 (Siège), « iPhone » pour le contrôleur, son port 53 est celui du partage de connexion
  else if (m && m.type === 'Hote' && m.reseau === 'Wi-Fi' && !m.nom && macPrivee(m.mac)) { m.typeOrigine = m.type; m.type = 'Appareil mobile'; m.mobile = true; m.reconnu = 'téléphone ou tablette : adresse MAC privée, en Wi-Fi'; }
  // (lot 116, « range déjà les équipements qu'il reste avec ce que tu m'as dit ») ce que disent leurs baux DHCP : (lot 117)
  // celui que le serveur a reçu d'AD1 / AD2 (m.dhcp), à défaut la table relevée à la main le 24/11
  else if (m && /^Hote/.test(m.type || '') && m.dhcp && m.dhcp.mac) rangerParBail(m, { mac: m.dhcp.mac, nom: m.dhcp.nom || '', fab: m.dhcp.fabricant || '', reserve: !!m.dhcp.reserve });
  else if (m && /^Hote/.test(m.type || '') && Object.prototype.hasOwnProperty.call(bauxConnus(), m.ip)) rangerParBail(m, bauxConnus()[m.ip]);
  // sans nom (ni DNS, ni NetBIOS, ni SMB), celui du schéma réseau plutôt que
  // l'adresse seule (02/11 : « iLO HRVFMT » s'affichait 10.10.1.235)
  if (m && !m.nom && m.nomDocumente) m.nom = m.nomDocumente;
  // (lot 105) à défaut, celui du document d'adressage DTA 0008 (« ON9101 », « Lecteur RFID anti-fugues Live Step »)
  else if (m && !m.nom && m.nomAdressage) m.nom = m.nomAdressage;
  // (lot 117) à défaut encore, celui que l'appareil se donne dans son bail DHCP (jamais celui d'un téléphone : Dhcp.ps1)
  else if (m && !m.nom && m.dhcp && m.dhcp.nom) m.nom = m.dhcp.nom;
  return m;
}
// une borne ou un switch UniFi capable d'au moins 1 Gb/s, relié moins vite
const lienLent = (m) => { const u = m && m.unifi; return !!(u && u.uplinkType === 'wire' && u.uplinkVitesse > 0 && u.uplinkVitesse < 1000 && u.uplinkMax >= 1000); };
const debitMbs = (v) => v >= 1000 ? String(Math.round(v / 100) / 10).replace('.', ',') + ' Gb/s' : v + ' Mb/s';
let siteCourant = null;

function ouvrirSite(site) {
  siteCourant = site;   // (lot 119 : le tiroir ne sert plus qu'aux sites ; la fiche d'une machine est une page)
  $('#sdIcone').textContent = '📍';
  $('#sdNom').textContent = site.nom;
  $('#sdCidr').textContent = site.cidr + ' · ' + (NOM_TYPE[site.type] || site.type);
  $('#siteDetail').classList.remove('tiroir-large');
  $('#siteDetail').hidden = false;
  setTimeout(() => $('#siteDetail').classList.add('ouvert'), 10);
  chargerSiteDetail();
}
window.ouvrirSite = ouvrirSite;
function fermerSite() { $('#siteDetail').classList.remove('ouvert'); setTimeout(() => { $('#siteDetail').hidden = true; }, 250); siteCourant = null; }
$('#sdFermer').onclick = fermerSite;
document.addEventListener('keydown', e => { if (e.key === 'Escape') fermerSite(); });

async function chargerSiteDetail() {
  if (!siteCourant) return;
  const cidr = siteCourant.cidr;
  if (dernierEtat && dernierEtat.decouverte && dernierEtat.decouverte.cidr === cidr) { rendreSiteDetail(dernierEtat.decouverte); return; }
  $('#sdCorps').innerHTML = '<p class="sd-attente">Chargement…</p>';
  try { const r = await fetch('/api/reseau?cidr=' + encodeURIComponent(cidr)); const d = await r.json(); rendreSiteDetail((d && d.hotes) ? d : null); }
  catch { rendreSiteDetail(null); }
}
function lancerReleveSite() {
  if (!siteCourant) return;
  envoyerCommande({ type: 'scan', cidr: siteCourant.cidr });
}

function rendreSiteDetail(d) {
  const corps = $('#sdCorps'); corps.textContent = '';
  const hotes = (d && d.hotes) || [];
  if (d && d.enCours) {
    const pg = document.createElement('div'); pg.className = 'sd-progres';
    const b = document.createElement('div'); b.className = 'sd-jauge'; b.style.width = Math.round((d.progression || 0) * 100) + '%';
    pg.append(b); corps.append(pg);
    const m = document.createElement('p'); m.className = 'sd-attente'; m.textContent = d.message || 'Relevé en cours…'; corps.append(m);
  }
  if (!hotes.length) {
    if (!(d && d.enCours)) {
      const p = document.createElement('p'); p.className = 'sd-attente'; p.textContent = 'Ce site n’a pas encore été relevé.'; corps.append(p);
      const btn = document.createElement('button'); btn.className = 'btn-primaire'; btn.textContent = 'Lancer le relevé de ce site';
      btn.onclick = lancerReleveSite; corps.append(btn);
    }
    return;
  }
  const groupes = {}; for (const h of hotes) (groupes[beau(h.type)] ??= []).push(h);
  const ordre = Object.entries(groupes).sort((a, b) => b[1].length - a[1].length);
  const resume = document.createElement('div'); resume.className = 'sd-resume';
  resume.textContent = `${hotes.length} hôte(s) · ` + ordre.map(([t, l]) => `${l.length} ${t.toLowerCase()}`).join(' · ');
  corps.append(resume);
  for (const [t, liste] of ordre) {
    const sec = document.createElement('section'); sec.className = 'sd-groupe';
    const h = document.createElement('h3');
    // (lot 277) construit en texte, jamais en HTML : le type d'une machine peut venir d'un classement à la main
    const icH = document.createElement('span'); icH.className = 'sd-ic'; icH.textContent = ICONE[t] || '•';
    const txH = document.createElement('span'); txH.textContent = t;
    const nH = document.createElement('span'); nH.className = 'sd-n'; nH.textContent = String(liste.length);
    h.append(icH, ' ', txH, ' ', nH);
    sec.append(h);
    for (const ho of liste) {
      const row = document.createElement('div'); row.className = 'sd-hote';
      const haut = document.createElement('div'); haut.className = 'sd-hote-haut';
      const ip = document.createElement('span'); ip.className = 'cidr'; ip.textContent = ho.ip; haut.append(ip);
      if (ho.nom) { const nm = document.createElement('span'); nm.className = 'sd-nom'; nm.textContent = ho.nom; haut.append(nm); }
      if (ho.ms >= 0) { const ms = document.createElement('span'); ms.className = 'sd-ms'; ms.textContent = ho.ms + ' ms'; haut.append(ms); }
      row.append(haut);
      const svc = ho.services || [];
      if (svc.length) { const sd = document.createElement('div'); sd.className = 'sd-svc'; for (const s of svc) { const sp = document.createElement('span'); sp.className = 'svc'; sp.textContent = s.nom || s.port; sd.append(sp); } row.append(sd); }
      sec.append(row);
    }
    corps.append(sec);
  }
}

/* ---- vue Machines (inventaire vivant, consolidé) ---- */
let machinesCache = [];
/* Un geste fait ici (surveiller, épingler, classer, renommer, mettre en
   silence, heures de service, oublier) se voit tout de suite et RESTE vu : il
   est réappliqué sur chaque inventaire et chaque état reçus, jusqu'à ce que le
   serveur le montre à son tour (une minute au plus). Sans cela, un inventaire
   relu avant que la collecte ait traité la commande défaisait le geste — la
   machine oubliée revenait, la bascule se remettait — puis tout se corrigeait
   quelques secondes plus tard (06/11 ; l'étoile le 03/11, les acquittements
   avant elle). */
const retouches = new Map();     // ip -> { champs: {…}, le }
const oubliesIci = new Map();    // ip -> moment du geste
const silencesIci = new Map();   // ip -> { v: silence|null, le }
const sitesRenommes = new Map(); // cidr -> { nom, le }
const CHAMPS_PRESENCE = new Set(['silenceJusqua']);   // l'heure exacte est celle du serveur
function memeValeur(k, a, b) {
  if (k === 'popupTele') return JSON.stringify(a == null ? {} : a) === JSON.stringify(b == null ? {} : b);   // (lots 260 et 267) ce qui est coché
  if (CHAMPS_PRESENCE.has(k) || typeof b === 'boolean' || b === undefined) return !!a === !!b;
  if (k === 'horaires') return !!a && !!b && a.debut === b.debut && a.fin === b.fin && [].concat(a.jours).join() === [].concat(b.jours).join();
  return a === b;
}
function retoucher(m, champs) {
  for (const [k, v] of Object.entries(champs)) { if (v === undefined) delete m[k]; else m[k] = v; }
  const r = retouches.get(m.ip) || { champs: {} };
  Object.assign(r.champs, champs); r.le = Date.now();
  retouches.set(m.ip, r);
}
// l'ordre n'est pas parti : on ne force plus rien
function annulerRetouche(ip, ...cles) {
  const r = retouches.get(ip); if (!r) return;
  for (const k of cles) delete r.champs[k];
  if (!Object.keys(r.champs).length) retouches.delete(ip);
}
function appliquerRetouches(liste) {
  const t = Date.now();
  for (const [ip, le] of oubliesIci) if (t - le > 60000) oubliesIci.delete(ip);
  if (oubliesIci.size) liste = liste.filter(x => !oubliesIci.has(x.ip));
  for (const [ip, r] of retouches) {
    if (t - r.le > 60000) { retouches.delete(ip); continue; }
    const m = liste.find(x => x.ip === ip);
    if (!m) continue;
    if (Object.keys(r.champs).every(k => memeValeur(k, m[k], r.champs[k]))) { retouches.delete(ip); continue; }
    for (const [k, v] of Object.entries(r.champs)) { if (v === undefined) delete m[k]; else m[k] = v; }
  }
  return liste;
}
// l'état : plus d'alerte ni de suivi pour une machine oubliée ; le silence
// posé ou levé ici, sur ses alertes
function retoucherEtat(etat) {
  retoucherTelephonie(etat);   // ce qui dépend d'un autocom, déclaré ici (13/11)
  if (!etat || (!oubliesIci.size && !silencesIci.size && !sitesRenommes.size)) return etat;
  if (oubliesIci.size) {
    if (Array.isArray(etat.alertes)) etat.alertes = etat.alertes.filter(a => !oubliesIci.has(a.cible));
    if (Array.isArray(etat.epingles)) etat.epingles = etat.epingles.filter(m => !oubliesIci.has(m.ip));
  }
  const t = Date.now();
  // un site renommé ici garde son nouveau nom
  const sites = (etat.inventaire && Array.isArray(etat.inventaire.sites)) ? etat.inventaire.sites : [];
  for (const [cd, r] of sitesRenommes) {
    const s = sites.find(x => x.cidr === cd);
    if (!s || s.nom === r.nom || t - r.le > 60000) { sitesRenommes.delete(cd); continue; }
    s.nom = r.nom; s.nomManuel = true;
  }
  for (const [ip, s] of silencesIci) {
    if (t - s.le > 30000) { silencesIci.delete(ip); continue; }
    const als = (etat.alertes || []).filter(a => a.cible === ip);
    if (als.every(a => !!a.silence === !!s.v)) { silencesIci.delete(ip); continue; }
    for (const a of als) { if (s.v) { if (!a.silence) a.silence = s.v; } else if (a.silence && !a.silence.maintenance) delete a.silence; }
  }
  return etat;
}
let typesConnus = '';
/* L'inventaire pèse plusieurs centaines de Ko : on ne le retélécharge que
   lorsque le collecteur signale qu'il a changé (machinesVersion), sinon on
   redessine à partir du cache. Évite aussi de perdre le défilement en cours. */
let versionMachines = -1;
/* (lot 115) Ce que l'ENSEMBLE de l'inventaire dit d'une machine restée « Autres » (normaliserMachine voit une fiche à la fois) :
   - les adresses .151 à .153 d'un réseau dont la .150 est un routeur, sans aucun port ouvert : ses adresses PHYSIQUES —
     la .150 est l'adresse partagée (VRRP) des routeurs redondants : Kerborchis 10.10.14.151 et .152, Lycée-KBZ
     10.10.50.152 ; au Siège, 10.10.101.152 est l'interface « Utilisateur » de Rtr Nominal (sa configuration, 16/11) ;
   - la dernière adresse d'un appareil UniFi que le contrôleur dit hors ligne (état reçu, unifi.horsLigne), quand plus rien
     n'y répond et que rien n'y montre une autre machine (SSH seul, ni partage, ni page) : 10.10.91.67, Prat-Maria, la U7 Pro
     muette depuis le 20/11 — le serveur détache volontairement une borne éteinte depuis plus d'un jour de son adresse
     (le DHCP peut la redonner), elle redevenait un « hôte Linux » sans nom.
   Le type d'avant reste dans typeOrigine ; la raison s'écrit dans « En bref » (m.reconnu). */
function reconnaitreAutres(liste) {
  const parIp = new Map(liste.map(m => [m.ip, m]));
  const generique = (m) => /^Hote/.test(m.type || '');
  const ports = (m) => { try { return (m.services || []).map(s => +s.port).filter(Boolean); } catch { return []; } };
  // (lot 128, « c'est quoi l'équipement en 10.10.131.252 ? ») une adresse de la table des routeurs du Siège est un routeur
  // quelle que soit sa fin : le test des .151-.153 passait AVANT celui de la table, et 10.10.131.252 — l'interface « VLAN
  // WIFI » de Rtr Nominal, sans adresse MAC connue — restait un « appareil Wi-Fi » sur la page du Siège
  const multi = new Map();
  routeursInterfaces().forEach(r => { for (const [ip, vlan] of r.ips) multi.set(ip, { vlan, qui: r.nom || 'un routeur' }); });   // (lot 170) d'après le profil
  for (const m of liste) {
    const decl = multi.get(m.ip);
    // (normaliserMachine est passée avant : un « hôte aux ports fermés » du Wi-Fi y est déjà devenu « Appareil Wi-Fi »)
    if (decl && (generique(m) || m.type === 'Appareil Wi-Fi') && !ports(m).length) {
      m.typeOrigine = m.typeOrigine || (m.type === 'Appareil Wi-Fi' ? 'Hote (ports fermes)' : m.type); m.type = 'Routeur';
      m.reconnu = 'interface « ' + decl.vlan + ' » de ' + decl.qui + ', d’après sa configuration';
      continue;
    }
    if (!generique(m) || ports(m).length) continue;
    // (lot 170) les adresses physiques des routeurs derrière l'adresse partagée, d'après le profil (FMT : .151 à .153 / .150)
    const pr = profilReseau().routeurs || {}, phys = [].concat(pr.physiques || []).map(Number);
    if (pr.dernierOctet == null || !phys.length) continue;
    const o = String(m.ip || '').split('.');
    if (o.length !== 4 || !phys.includes(+o[3])) continue;
    const r = parIp.get(o.slice(0, 3).join('.') + '.' + pr.dernierOctet);
    if (r && familleDe(r.type) === 'routeurs') {
      m.typeOrigine = m.type; m.type = 'Routeur';
      m.reconnu = 'adresse physique d’un routeur — la .' + pr.dernierOctet + ' du réseau est leur adresse partagée';
    }
  }
  // (lot 270) et leurs adresses physiques sur le Wi-Fi du site (Kerborchis 10.10.141.151 et .152, Lycée-KBZ 10.10.162.152) : muettes sur
  // tous leurs ports, elles passaient pour des « appareils Wi-Fi ». Le Wi-Fi donne ses adresses à des téléphones : il faut que le VLAN 1
  // du MÊME site ait, sous le même numéro, une adresse physique de routeur — et que le Wi-Fi ait la sienne, partagée
  const prW = profilReseau().routeurs || {}, physW = [].concat(prW.physiques || []).map(Number);
  if (prW.dernierOctet != null) for (const m of liste) {
    if (m.reseau !== 'Wi-Fi' || m.nom || !m.siteCidr || !(generique(m) || m.type === 'Appareil Wi-Fi') || ports(m).length) continue;
    const o = String(m.ip || '').split('.'), v1 = String(m.siteCidr).split('/')[0].split('.').slice(0, 3).join('.') + '.';
    if (o.length !== 4 || !physW.includes(+o[3])) continue;
    const estR = (ip) => { const x = parIp.get(ip); return !!x && familleDe(x.type) === 'routeurs'; };
    if (!estR(o.slice(0, 3).join('.') + '.' + prW.dernierOctet) || !estR(v1 + prW.dernierOctet) || !estR(v1 + o[3])) continue;
    m.typeOrigine = m.typeOrigine || 'Hote (ports fermes)'; m.type = 'Routeur';
    m.reconnu = 'adresse physique d’un routeur du site sur le Wi-Fi';
  }
  const horsLigne = (dernierEtat && dernierEtat.unifi && dernierEtat.unifi.horsLigne) || [];
  const TYPE_UNIFI = { uap: 'Borne Wi-Fi', usw: 'Equipement reseau', ugw: 'Routeur', udm: 'Routeur', uxg: 'Routeur' };
  for (const h of horsLigne) {
    const m = h && h.derniereIp ? parIp.get(String(h.derniereIp)) : null;
    if (!m || !generique(m) || m.etat === 'ok' || m.smb || m.web || ports(m).some(p => p !== 22)) continue;
    const t = TYPE_UNIFI[String(h.typeUnifi || '')];
    if (!t) continue;
    m.typeOrigine = m.type; m.type = t;
    if (!m.nom && h.nom) m.nom = String(h.nom);
    const dp = h.depuis ? new Date(h.depuis) : null;
    m.reconnu = 'appareil UniFi hors ligne' + (dp && !isNaN(dp) ? ' depuis le ' + dp.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) : '') + ' : sa dernière adresse';
  }
}
async function chargerMachines(versionServeur) {
  if (window.__famAuto) { if (FAMILLES.some(f => f.cle === window.__famAuto)) familleActive = window.__famAuto; window.__famAuto = null; typesConnus = ''; }
  if (window.__qAuto) { $('#mFiltre').value = window.__qAuto; window.__qAuto = null; }
  const aJour = (versionServeur != null && versionServeur === versionMachines && machinesCache.length);
  if (!aJour) {
    try {
      const r = await fetch('/api/machines', { cache: 'no-store' });
      machinesCache = await r.json();
      if (!Array.isArray(machinesCache)) machinesCache = [];
      machinesCache.forEach(normaliserMachine);
      reconnaitreAutres(machinesCache);
      machinesCache = appliquerRetouches(machinesCache);
      if (versionServeur != null) versionMachines = versionServeur;
    }
    catch { machinesCache = []; }
  }
  majTypesMachines();
  rendreMachines();
  // (13/11) le plan se redessine aussi quand la téléphonie déclarée change ; pas pendant qu'on
  // remplit son formulaire « Ajouter… » (deux minutes au plus sans y toucher)
  const saisieEnCours = saisieDependance && Date.now() - saisieDependance.le < 120000;
  if (!$('#vuePlan').hidden && !saisieEnCours && aChange('plan', (sitePlanCourant ? sitePlanCourant.cidr : '') + '|' + versionMachines + '|' + signatureTelephonie())) rendrePlanSite();
  // Le tiroir de détail se reconstruisait à CHAQUE battement : il clignotait,
  // perdait le défilement, et relançait une lecture d'historique à chaque fois.
  // On ignore volontairement les champs qui bougent sans cesse (dernière vue,
  // latence) : ils ne changent rien à ce qui est affiché en dessous.
  if (hoteCourant) {
    const maj = machinesCache.find(x => x.ip === hoteCourant.ip);
    if (maj) {
      hoteCourant = maj;
      const stable = JSON.stringify(maj, (k, v) => (k === 'dernierVu' || k === 'ms' || k === 'mesureA' || k === 'echecsPing') ? undefined : v);
      if (aChange('hoteDetail', stable)) rendreHoteDetail(maj);
    }
  }
}
/* (lot 112) Pictogrammes au trait, 24 × 24, repris de la nouvelle interface (« les petits logos … j'aime bien ») :
   la main du bouton « Prendre en charge » et une figure par catégorie de machines (les émojis de la barre des
   catégories s'affichaient selon le poste ; un trait se teinte). Chemins FIXES, jamais une donnée. */
const PICTOS = {
  main: 'M7 11V6.5a1.5 1.5 0 0 1 3 0V11M10 10V4.5a1.5 1.5 0 0 1 3 0V10M13 10.5V6a1.5 1.5 0 0 1 3 0v6M16 11.5a1.5 1.5 0 0 1 3 0V15a6 6 0 0 1-6 6h-1a6 6 0 0 1-5.2-3L4.5 14a1.5 1.5 0 0 1 2.5-1.6L7 13',
  tous: 'M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z',
  serveurs: 'M4 4h16v6H4zM4 14h16v6H4zM8 7h.01M8 17h.01',
  postes: 'M3 4h18v12H3zM8 20h8M12 16v4',
  appel: 'M3.5 18.5h17M5.5 18.5a6.5 6.5 0 0 1 13 0M12 12V9.5M10 9.5h4',
  nas: 'M4 6.5C4 4.6 7.6 3 12 3s8 1.6 8 3.5S16.4 10 12 10 4 8.4 4 6.5zM4 6.5v11C4 19.4 7.6 21 12 21s8-1.6 8-3.5v-11M4 12c0 1.9 3.6 3.5 8 3.5s8-1.6 8-3.5',
  onduleurs: 'M3 8h15v8H3zM21 11v2M11.5 9.5 9 12.5h3l-2.5 3',
  bornes: 'M2.5 9a14 14 0 0 1 19 0M6 12.5a9 9 0 0 1 12 0M9.5 16a4 4 0 0 1 5 0M12 19.5h.01',
  lorawan: 'M12 9.5h.01M8.5 6a5 5 0 0 0 0 7M15.5 6a5 5 0 0 1 0 7M5.5 3.5a8.5 8.5 0 0 0 0 12M18.5 3.5a8.5 8.5 0 0 1 0 12M12 12.5V21M9 21h6',   // (ADRIA, 09/12) une antenne qui émet
  reseau: 'M3 7h18v10H3zM7 11h.01M11 11h.01M15 11h.01M7 14h10',
  routeurs: 'M3 14h18v6H3zM7 17h.01M11 17h.01M8 14l-2-6M16 14l2-6M12 14V5',
  impr: 'M6 9V3h12v6M6 17H4v-6h16v6h-2M7 14h10v7H7z',
  tel: 'M5 3h4l2 5-2.5 1.5a11 11 0 0 0 6 6L16 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 5a2 2 0 0 1 2-2z',
  mobiles: 'M7 2.5h10v19H7zM11 18.5h2',
  video: 'M3 7h12v10H3zM15 10.5l6-3.5v10l-6-3.5',
  paiement: 'M3 6h18v12H3zM3 10h18M7 14.5h4',
  metier: 'M4 8h16v11H4zM9 8V5h6v3M4 13h16M12 12v2',
  gestion: 'M3 5h18v14H3zM7 10l3 2-3 2M12 14h5',
  batiment: 'M14 14.76V4.5a2 2 0 0 0-4 0v10.26a4 4 0 1 0 4 0zM12 9v8',
  autres: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM8 12h.01M12 12h.01M16 12h.01',
  disparus: 'M6 3h12M6 21h12M7 3c0 4.5 5 6 5 9s-5 4.5-5 9M17 3c0 4.5-5 6-5 9s5 4.5 5 9',
  // (lot 119) la barre d'actions de la fiche, reprise de la nouvelle interface
  silence: 'M11 5 6 9H3v6h3l5 4zM22 9l-6 6M16 9l6 6',
  oeil: 'M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z',
  ecran: 'M3 4.5h18v11.5H3zM8.5 20h7M12 16v4',
  etoile: 'M12 3.5l2.6 5.3 5.9.9-4.3 4.1 1 5.8L12 16.9l-5.2 2.7 1-5.8L3.5 9.7l5.9-.9z',
  crayon: 'M4 20h4L19 9l-4-4L4 16zM14 6l4 4',
  etiquette: 'M3 12V4h8l9 9-8 8zM7.5 8h.01',
  alertes: 'M12 3.5a6 6 0 0 0-6 6V14l-2 3h16l-2-3V9.5a6 6 0 0 0-6-6zM10 20a2 2 0 0 0 4 0',
  immeuble: 'M4 21V7l8-4 8 4v14M2 21h20M9 21v-5h6v5M8 10h.01M12 10h.01M16 10h.01M8 13.5h.01M12 13.5h.01M16 13.5h.01',
  poubelle: 'M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3',
  ok: 'M5 12.5l4.5 4.5L19 7.5'
};
function picto(nom, cls) {
  const ns = 'http://www.w3.org/2000/svg', s = document.createElementNS(ns, 'svg'), p = document.createElementNS(ns, 'path');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('aria-hidden', 'true'); s.setAttribute('focusable', 'false');
  if (cls) s.setAttribute('class', cls);
  p.setAttribute('d', PICTOS[nom] || PICTOS.autres); s.append(p);
  return s;
}
/* Regroupe les types détaillés en catégories lisibles pour le filtre rapide. */
const FAMILLES = [
  { cle: 'tous', nom: 'Toutes', types: null },
  { cle: 'serveurs', nom: 'Serveurs', types: ['Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Serveur web', 'Hyperviseur'] },
  { cle: 'postes', nom: 'PC', types: ['Poste Windows', 'Machine Windows'] },
  { cle: 'appel', nom: 'Appel malade', types: ['Appel malade'] },
  { cle: 'nas', nom: 'NAS / stockage', types: ['NAS / stockage'] },
  { cle: 'onduleurs', nom: 'Onduleurs', types: ['Onduleur'] },
  { cle: 'bornes', nom: 'Bornes Wi-Fi', types: ['Borne Wi-Fi'] },
  { cle: 'reseau', nom: 'Switchs', types: ['Equipement reseau'] },
  { cle: 'routeurs', nom: 'Routeurs et pare-feu', types: ['Routeur', 'Pare-feu'] },
  { cle: 'impr', nom: 'Imprimantes', types: ['Imprimante'] },
  { cle: 'tel', nom: 'Téléphones', types: ['Telephone IP', 'Serveur telephonie'] },
  { cle: 'mobiles', nom: 'Mobiles et Wi-Fi', types: ['Appareil mobile', 'Appareil Wi-Fi'] },
  { cle: 'video', nom: 'Caméras et écrans', types: ['Camera', 'Televiseur'] },
  { cle: 'paiement', nom: 'Paiement', types: ['Terminal de paiement'] },
  { cle: 'metier', nom: 'Équipements métier', types: ['Equipement metier'] },
  { cle: 'lorawan', nom: 'Passerelles LoRaWAN', types: ['Passerelle LoRaWAN'] },   // (ADRIA)
  { cle: 'gestion', nom: 'Consoles de gestion', types: ['Interface de gestion'] },
  { cle: 'batiment', nom: 'GTC, alarmes et affichage', types: ['Automate GTC', 'Affichage dynamique', 'Alarme'] },
  { cle: 'autres', nom: 'Autres', types: ['Hote Linux / SSH', 'Hote', 'Hote (ports fermes)'] },
  { cle: 'disparus', nom: 'Disparus', types: ['Disparu'] },
];
// les catégories, par groupes, dans l'ordre de la colonne de gauche (12/11)
const GROUPES_FAMILLES = [
  ['', ['tous']],
  ['Serveurs et postes', ['serveurs', 'postes', 'appel']],
  ['Réseau', ['reseau', 'bornes', 'lorawan', 'routeurs']],   // (ADRIA, 09/12) les passerelles LoRaWAN, à côté des bornes Wi-Fi
  ['Périphériques', ['impr', 'tel', 'mobiles', 'video', 'paiement', 'metier']],
  ['Infrastructure', ['nas', 'onduleurs', 'gestion', 'batiment']],
  ['', ['autres', 'disparus']]
];
let familleActive = 'tous';
function familleDe(type) {
  for (const f of FAMILLES) { if (f.types && f.types.includes(type)) return f.cle; }
  return 'autres';
}
/* (lots 78 et 80, « dans routeurs et pare-feu, l'IP VLAN 1 et en dessous l'IP VLAN 22 pour le Wi-Fi », puis « c'est le
   même routeur ») Un routeur répond sur plusieurs adresses, une par réseau, que Phare compte comme autant de
   machines. On les réunit sur UNE ligne : l'adresse du VLAN 1 en haut, les autres dessous avec leur VLAN. Deux sources :
   1. les routeurs du Siège, déclarés ci-dessous d'après la configuration que l'exploitant a donnée (le 16/11) ;
   2. les autres sites : le routeur du Wi-Fi est celui dont le réseau est RATTACHÉ au site comme Wi-Fi (reseau = « Wi-Fi »,
      rattachement que l'exploitant gère dans Phare) et qui finit par le même nombre (.150 ↔ .150). Sans équivalent sûr, il
      reste seul. (Le champ « wifi » du référentiel n'est PAS utilisé : il diverge de Phare et se trompe.)
   (lot 270, « pourquoi ces routeurs ne sont pas fusionnés ? », « et les 172.16 sur les routeurs correspondants aussi »)
   3. les adresses PHYSIQUES (.151 à .153) vont sous l'adresse partagée (.150) du même site, celles du Wi-Fi comme celles du
      VLAN 1 : Kerborchis faisait trois lignes pour une seule paire de routeurs ;
   4. l'adresse de la VOIX (172.16.x) va sous le routeur du même site qui finit par le même nombre ; une .254 (la passerelle)
      sous l'unique routeur du site. Une adresse de voix qui ne correspond à aucune (172.16.8.220, Massé : un AUTRE boîtier,
      d'après sa carte) reste sur sa propre ligne, dite « Voix ». */
// Siège : trois routeurs logiques — l'adresse virtuelle (.150), le nominal (.152) et le secours (.153). Config de « Rtr Nominal » :
// GigabitEthernet 0/0 10.10.1.152 « LAN SERVEUR », 0/0.22 10.10.131.252 « VLAN WIFI », 0/1 172.16.1.252 « LAN VOIX »,
// 0/2.11 10.10.101.152 « LAN UTILISATEUR », 0/2.18 10.10.108.152 « LAN ADMINISTRATEUR ». Le secours suit la même logique
// (.153, Wi-Fi et voix en .253 : ces adresses existent toutes dans l'inventaire) ; la voix de l'adresse virtuelle (.254) est déduite.
// (lot 170) cette table vit dans le profil réseau du parc (routeurs.interfaces de donnees/profil-reseau.json) : routeursInterfaces()
// Rend { extras : adresse du VLAN 1 -> [{ ip, vlan, rec }] (rec : la fiche de Phare, ou null), cachees : adresses réunies à une autre ligne }
function pairesRouteurs() {
  const parIp = new Map(machinesCache.map(m => [m.ip, m]));
  const rs = machinesCache.filter(m => familleDe(m.type) === 'routeurs');
  const extras = new Map(), cachees = new Set(), pris = new Set();
  for (const ifs of routeursInterfaces().map(r => r.ips)) {
    const a = parIp.get(ifs[0][0]);
    if (!a || familleDe(a.type) !== 'routeurs') continue;
    const lst = ifs.slice(1).map(([ip, vlan]) => ({ ip, vlan, rec: parIp.get(ip) || null }));
    extras.set(a.ip, lst); pris.add(a.ip);
    for (const x of lst) { pris.add(x.ip); if (x.rec && familleDe(x.rec.type) === 'routeurs') cachees.add(x.ip); }
  }
  const fin = (ip) => +String(ip).split('.')[3], tete = (ip) => String(ip).split('.').slice(0, 3).join('.') + '.';
  const pr = profilReseau().routeurs || {}, phys = [].concat(pr.physiques || []).map(Number), partage = pr.dernierOctet == null ? null : +pr.dernierOctet;
  const vw = (profilReseau().vlans || {}).wifi, vt = telProfil().vlan;   // (lot 170) les VLAN d'après le profil (FMT : Wi-Fi 22, voix 100)
  // une adresse physique : .151 à .153 d'un réseau dont la .150 est elle-même un routeur
  const physique = (m) => { if (partage == null || !phys.includes(fin(m.ip))) return false; const p = parIp.get(tete(m.ip) + partage); return !!p && familleDe(p.type) === 'routeurs'; };
  const principaux = new Map(), autres = [];
  for (const m of rs) {
    if (pris.has(m.ip) || !m.siteCidr) continue;
    const voix = estIpTelephonie(m.ip), wifi = m.reseau === 'Wi-Fi', ph = physique(m);
    if (!voix && !wifi && !ph && m.cidr === m.siteCidr) { if (!principaux.has(m.siteCidr)) principaux.set(m.siteCidr, []); principaux.get(m.siteCidr).push(m); }
    else if (voix || wifi || ph) autres.push({ m, voix, wifi, ph });
  }
  for (const x of autres) {
    const ps = principaux.get(x.m.siteCidr) || [], o = x.ph ? partage : fin(x.m.ip);
    let c = ps.filter(p => fin(p.ip) === o);
    if (!c.length && x.voix && o === 254) c = ps;
    if (c.length !== 1) continue;
    const vlan = x.voix ? 'Voix' + (vt != null ? ' · VLAN ' + vt : '')
      : x.wifi ? (x.ph ? 'Wi-Fi · physique' : vw != null ? 'VLAN ' + vw + ' · Wi-Fi' : 'Wi-Fi')
      : 'VLAN 1 · physique';
    if (!extras.has(c[0].ip)) extras.set(c[0].ip, []);
    extras.get(c[0].ip).push({ ip: x.m.ip, vlan, rec: x.m, physique: x.ph, rang: x.voix ? 3 : x.wifi ? (x.ph ? 2 : 1) : 0 });
    cachees.add(x.m.ip);
  }
  for (const l of extras.values()) if (l.some(x => x.rang)) l.sort((a, b) => (a.rang || 0) - (b.rang || 0) || fin(a.ip) - fin(b.ip));
  return { extras, cachees };
}
/* (ADRIA, 09/12, « rattache les doublons ») un SERVEUR à plusieurs adresses (SRV-HOTE1 : sa carte LAN et sa carte
   REPLICA ; SRV-SAUVEGARDE : sa carte du VLAN 11 ; SRV-HYPERV-A : l'adresse du cluster Hyper-V) comptait pour autant de
   serveurs. Même rangement que les routeurs : UNE ligne, l'adresse principale en haut, les autres dessous. Le même serveur,
   c'est la même identité — son nom NetBIOS, à défaut le nom déclaré (avant sa parenthèse), à défaut son nom DNS court —,
   comme pour ses cartes sur le plan (moteur/CartesServeurs.ps1). L'adresse principale : celle que le document d'adressage ne
   marque pas d'une parenthèse (« (2e adresse) », « (carte VLAN 11) »), puis la surveillée, puis la plus basse. Seul le
   rangement change : chaque adresse reste relevée, surveillée et alertée comme avant. */
function identiteServeur(m) {
  for (const n of [m.smb && m.smb.nom, m.nomAdressage, m.nom]) {
    const c = String(n || '').split(' (')[0].split('.')[0].trim().toLowerCase();
    if (c && !/^\d+$/.test(c)) return c;
  }
  return '';
}
function pairesServeurs() {
  const groupes = new Map();
  for (const m of machinesCache) {
    if (familleDe(m.type) !== 'serveurs' || m.local) continue;
    const k = identiteServeur(m); if (!k) continue;
    if (!groupes.has(k)) groupes.set(k, []);
    groupes.get(k).push(m);
  }
  const extras = new Map(), cachees = new Set();
  const marquee = (m) => (/\(/.test(String(m.nomAdressage || '')) ? 1 : 0);
  const libelle = (m) => { const p = /\(([^)]+)\)/.exec(String(m.nomAdressage || '')); return p ? p[1] : 'autre adresse'; };
  for (const l of groupes.values()) {
    if (l.length < 2) continue;
    l.sort((a, b) => marquee(a) - marquee(b) || (b.surveille ? 1 : 0) - (a.surveille ? 1 : 0) || numIp(a.ip) - numIp(b.ip));
    extras.set(l[0].ip, l.slice(1).map(x => ({ ip: x.ip, vlan: libelle(x), rec: x })));
    for (const x of l.slice(1)) cachees.add(x.ip);
  }
  return { extras, cachees, principale: 'adresse principale', objet: 'serveur' };
}
/* (lot 271, « ici, sous VRRP, je devrais pouvoir voir toutes les adresses », « idem pour les autres routeurs ») LE ROUTEUR D'UNE
   ADRESSE, quelle qu'elle soit : la ligne de l'onglet des routeurs qui la porte (tete) et ses autres adresses (lst) ; derriere : les
   routeurs qui ont leur propre ligne derrière une adresse partagée (Siège : Rtr Nominal .152 et Rtr Secours .153 derrière la .150) ;
   partagee : l'inverse, l'adresse partagée devant un tel routeur. P : pairesRouteurs() (calculé une fois par l'appelant). */
function groupeRouteur(m, P) {
  if (!m || familleDe(m.type) !== 'routeurs') return null;
  let tete = P.extras.has(m.ip) ? m : null;
  if (!tete) for (const [ip, l] of P.extras) if (l.some(x => x.ip === m.ip)) { tete = machinesCache.find(x => x.ip === ip) || null; break; }
  if (!tete) tete = m;
  const pr = profilReseau().routeurs || {}, phys = [].concat(pr.physiques || []).map(Number), dern = pr.dernierOctet == null ? null : +pr.dernierOctet;
  const o = String(tete.ip).split('.'), base = o.slice(0, 3).join('.') + '.';
  const estTete = (x) => x && familleDe(x.type) === 'routeurs' && !P.cachees.has(x.ip);
  let derriere = [], partagee = null;
  if (dern != null && +o[3] === dern) derriere = machinesCache.filter(x => estTete(x) && x.ip !== tete.ip && x.ip.startsWith(base) && phys.includes(+x.ip.split('.')[3]) && P.extras.has(x.ip));
  else if (dern != null && phys.includes(+o[3])) { const p = machinesCache.find(x => x.ip === base + dern); if (estTete(p) && P.extras.has(p.ip)) partagee = p; }
  return { tete, lst: P.extras.get(tete.ip) || [], derriere, partagee };
}
// le libellé de la première adresse d'une ligne de routeur : voix, Wi-Fi, adresse partagée (VRRP), ou le VLAN 1
function libelleTeteRouteur(m, lst, derriere) {
  const vTel = telProfil().vlan, vw = (profilReseau().vlans || {}).wifi;
  if (estIpTelephonie(m.ip)) return ['Voix' + (vTel != null ? ' · VLAN ' + vTel : ''), 'Adresse sur le réseau de la téléphonie — aucun routeur du site ne porte le même numéro'];
  if (m.reseau === 'Wi-Fi') return [(vw != null ? 'VLAN ' + vw + ' · ' : '') + 'Wi-Fi', 'Adresse du routeur sur le Wi-Fi — son adresse du VLAN 1 n’est pas relevée'];
  if ((lst || []).some(x => x.physique && x.rang === 0) || (derriere || []).length) return ['VLAN 1 · partagée', 'Adresse partagée (VRRP) : deux routeurs se relaient derrière elle — si l’un tombe, l’autre la reprend. Leurs adresses propres sont en dessous.'];
  return ['VLAN 1', 'Adresse du routeur sur le réseau principal (VLAN 1)'];
}
// l'état d'une autre adresse du même routeur : [etat pour data-etat, suite courte, phrase]
function etatAdresseRouteur(r) {
  if (!r) return ['muette', ' · pas vue', 'adresse du même routeur, pas relevée par Phare'];
  if (r.etat === 'ok') return ['', '', 'répond' + (r.ms >= 0 ? ' en ' + r.ms + ' ms' : '')];
  const jour = r.dernierVu && (Date.now() - Date.parse(r.dernierVu)) < 86400000;
  if (jour) return ['injoignable', ' · HS', 'ne répond pas (elle répondait il y a moins d’un jour)'];
  return ['muette', ' · pas vue', 'ne répond pas à Phare' + (r.dernierVu ? ' depuis le ' + new Date(r.dernierVu).toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) : ' (jamais vue)') + ' — réseau peut-être fermé au serveur'];
}
// hauteur d'une ligne de l'onglet des routeurs : une ligne de 17 px par adresse, jamais moins que deux (le pas de base)
const hauteurRouteur = (nbAdresses) => Math.max(56, 22 + 17 * nbAdresses);
function majTypesMachines() {
  const cpt = {};
  for (const m of machinesCache) { const f = familleDe(m.type); cpt[f] = (cpt[f] || 0) + 1; }
  // (lot 78) la liste des routeurs réunit les deux adresses d'un routeur : son nombre est celui des lignes
  if (cpt.routeurs) cpt.routeurs -= pairesRouteurs().cachees.size;
  if (cpt.serveurs) cpt.serveurs -= pairesServeurs().cachees.size;   // (ADRIA) un serveur à plusieurs adresses : une ligne
  const signature = FAMILLES.map(f => f.cle + (f.cle === 'tous' ? machinesCache.length : (cpt[f.cle] || 0))).join('|') + '#' + familleActive;
  if (signature === typesConnus) return;
  typesConnus = signature;
  const h = $('#mFamilles'); if (!h) return;
  h.textContent = '';
  // (12/11) rangées par groupes, en colonne à gauche de la liste : on lit les
  // catégories d'un coup d'œil, leurs nombres alignés — et non plus deux rangées de puces
  for (const [titre, cles] of GROUPES_FAMILLES) {
    const fs = cles.map(c => FAMILLES.find(f => f.cle === c)).filter(f => f && (f.cle === 'tous' || cpt[f.cle] || f.cle === familleActive));
    if (!fs.length) continue;
    if (titre) { const g = document.createElement('span'); g.className = 'mf-groupe'; g.textContent = titre; h.append(g); }
  for (const f of fs) {
    const n = f.cle === 'tous' ? machinesCache.length : (cpt[f.cle] || 0);
    const b = document.createElement('button'); b.type = 'button'; b.className = 'm-fam' + (familleActive === f.cle ? ' actif' : '');
    if (familleActive === f.cle) b.setAttribute('aria-current', 'true');
    // une autre famille : la recherche (tapée, ou posée par une tuile — « unifi »)
    // ne la suit pas ; on voyait « Téléphones 5 » et un tableau vide (02/11)
    b.onclick = () => {
      const q = $('#mFiltre'); if (q && q.value) { q.value = ''; if ($('#mInfo')) $('#mInfo').textContent = ''; }
      familleActive = f.cle; typesConnus = ''; majTypesMachines(); rendreMachines();
    };
    // (lot 112) le pictogramme au trait, à la teinte de sa catégorie (--fam-<clé>, app.css)
    b.dataset.fam = f.cle; b.style.setProperty('--fam', 'var(--fam-' + f.cle + ')');
    const i = picto(f.cle, 'mf-ic');
    const t = document.createElement('span'); t.className = 'mf-nom'; t.textContent = f.nom;
    const c = document.createElement('span'); c.className = 'mf-n'; c.textContent = fmtNb(n);
    b.append(i, t, c); h.append(b);
  }
  }
}

/* Les colonnes utiles dépendent de la catégorie : la RAM d'un switch ou d'une
   imprimante n'a aucun sens, on montre plutôt ses ports, son modèle, ses services. */
const INTITULES = {
  ram: 'Mémoire', cpu: 'CPU', disque: 'Disque',
  ports: 'Ports actifs', modele: 'Modèle', uptime: 'Uptime', services: 'Services détectés',
  roles: 'Rôles', batterie: 'Batterie', svc: 'Services', santePorts: 'Santé des ports', branche: 'Branchement',
  conso: 'Consommables', logiciel: 'Logiciel', poe: 'PoE', snmp: 'SNMP',
  clientsWifi: 'Clients', qualiteWifi: 'Qualité Wi-Fi', cable: 'Câble', fabricant: 'Fabricant', equipement: 'Équipement', liaison: 'Liaison',
  memoire: 'Mémoire', processeur: 'Processeur', stockage: 'Disque C:', bitlocker: 'BitLocker',
  systeme: 'Système', correctifs: 'Correctifs', inventaire: 'Inventaire GLPI',
  logiciels: 'Logiciels à risque', versionInfra: 'Version', failles: 'Faille signalée', exposition: 'Ce qui expose',
  bref: 'En bref',
  // (lot 95) colonnes qu'on peut ajouter à la volée : quand on les a apparues, l'adresse MAC, la latence, le numéro de série
  apparu: 'Apparu', mac: 'Adresse MAC', latence: 'Latence', serie: 'N° de série'
};
// (lot 95) le nom de la liste affichée, pour la fenêtre « Colonnes » : la catégorie, ou le filtre choisi (conformité, sécurité…)
function libelleVueMachines(fe) {
  if (colonnesFiltre(fe)) { const o = $('#mEtat') && $('#mEtat').selectedOptions[0]; return o ? o.textContent.trim() : String(fe); }
  const f = FAMILLES.find(x => x.cle === familleActive);
  return (f ? f.nom : '') + (fe === 'nouveaux' ? ' · apparus en 7 jours' : '');
}
// La liste ouverte depuis la conformité montre POURQUOI chaque machine y est :
// son système et sa date de fin, son chiffrement, ses services en clair…
function colonnesFiltre(fe) {
  switch (fe) {
    case 'conf-bitlocker': return ['bitlocker', 'stockage', 'modele', 'branche'];
    case 'conf-support': case 'conf-bientot': return ['systeme', 'correctifs', 'modele', 'branche'];
    case 'conf-clair': return ['services', 'fabricant', 'modele', 'branche'];
    case 'conf-inventaire': return ['inventaire', 'modele', 'branche'];
    case 'absents': return ['branche', 'fabricant'];
    // l'onglet Sécurité (03/11)
    case 'sec-logiciels': return ['logiciels', 'systeme', 'branche'];
    case 'sec-smb1': return ['systeme', 'services', 'branche'];
    case 'sec-infra': return ['versionInfra', 'fabricant', 'branche'];
    case 'sec-ftp': return ['services', 'fabricant', 'branche'];
    case 'sec-snmpdef': case 'sec-snmpimpr': case 'sec-agent05': return ['exposition', 'fabricant', 'branche'];   // (lot 164)
  }
  if (/^sec-l-/.test(fe || '')) return ['logiciels', 'modele', 'branche'];
  if (/^sec-a-/.test(fe || '')) return ['failles', 'systeme', 'branche'];
  if (/^sec-site:/.test(fe || '')) return ['exposition', 'systeme', 'branche'];
  return null;
}
/* Ce qui expose une machine — les mêmes motifs que le classement des sites
   (Get-ExpositionSecu, Securite.ps1) : SMBv1, console ou hyperviseur à faille,
   système hors support, logiciel à risque, administration en clair. */
function raisonsExposition(m) {
  const r = [];
  const auj = new Date().toISOString().slice(0, 10);
  if (m.smb1 === 'oui') r.push({ t: 'SMBv1', n: 'critique' });
  const vi = m.versionInfra;
  if (vi && vi.gravite === 'critique') {
    const pc = String(vi.produit || '');
    r.push({ t: (/Lights-Out|iLO/i.test(pc) ? 'console iLO' : (/vCenter|VirtualCenter/i.test(pc) ? 'vCenter' : (/ESXi/i.test(pc) ? 'ESXi' : pc))) + ' ' + (vi.version || '') + ' à faille exploitable', n: 'critique' });
  }
  if (m.finSupport && m.finSupport < auj) r.push({ t: 'système hors support', n: 'critique' });
  for (const l of (m.glpi && m.glpi.logiciels) || []) if (l.g !== 'info') r.push({ t: l.l + (l.v ? ' ' + String(l.v).replace(/^ad /, '') : ''), n: l.g === 'critique' ? 'critique' : 'alerte' });
  if ((m.services || []).some(s => +s.port === 23)) r.push({ t: 'Telnet', n: 'alerte' });
  if ((m.services || []).some(s => +s.port === 5900)) r.push({ t: 'VNC', n: 'alerte' });
  // (lot 164)
  const sd = snmpDefautDe(m); if (sd.length) r.push({ t: 'SNMP « ' + sd.join(' » et « ') + ' »', n: 'alerte' });
  const ag = agentAncienDe(m); if (ag) r.push({ t: 'agent NSClient++ ' + ag, n: 'alerte' });
  return r;
}
/* (lot 164) les communautés SNMP par défaut qu'une machine accepte (sonde quotidienne ; une imprimante lue par « public »),
   et la version d'un agent NSClient++ de la branche 0.5 (Get-AgentNsclientAncien, Collecte.ps1) */
function snmpDefautDe(m) {
  const l = [];
  if (m.snmpDefaut && m.snmpDefaut.public) l.push('public');
  if (m.snmpDefaut && m.snmpDefaut.private) l.push('private');
  if (!l.includes('public') && m.imprimante && m.imprimante.lu && m.imprimante.communauteParDefaut) l.push('public');
  return l;
}
function agentAncienDe(m) {
  // (lot 165) le serveur le dit (branche 0.5, version dépassée depuis 60 jours, en retard sur le parc) ; sinon la règle 0.5
  if (m.agentObsolete && m.agentObsolete.num) return m.agentObsolete.num;
  const v = String(m.agentVersion || (m.metriques && m.metriques.source === 'agent' && m.metriques.version) || '');
  const x = /\b(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?\b/.exec(v);
  return x && +x[1] === 0 && +x[2] < 6 ? x[0] : '';
}
/* L'inventaire GLPI d'un poste (Glpi.ps1, 02/11) : mémoire installée, processeur,
   disque système, BitLocker. Un PC n'a pas d'agent de supervision : c'est
   l'agent GLPI qui le décrit, à la date de son dernier inventaire. */
const goMo = (mo) => mo >= 1024 ? String(Math.round(mo / 1024 * 10) / 10).replace('.', ',') + ' Go' : mo + ' Mo';
const cpuCourt = (t) => String(t || '').replace(/\((R|TM)\)/gi, '').replace(/\b(\d+th Gen|Intel|AMD|Core|Processor|CPU|with Radeon.*|w\/ Radeon.*|@.*)\b/gi, '').replace(/\s+/g, ' ').trim();
function disqueSysteme(g) {
  const ds = (g && g.disques) || [];
  return ds.find(d => /^c:/i.test(d.lecteur)) || ds.slice().sort((a, b) => b.totalMo - a.totalMo)[0] || null;
}
const BITLOCKER = { oui: { t: '🔒 chiffré', n: 'ok', r: 3 }, partiel: { t: '◐ partiel', n: 'alerte', r: 1 }, non: { t: '⚠ non chiffré', n: 'alerte', r: 0 } };
/* (02/11) Chaque famille montre ce qui la juge : une borne ses clients, la
   qualité de son Wi-Fi et son câble ; un routeur sa liaison ; un appareil
   quelconque où il est branché (prise d'un switch ou borne Wi-Fi). */
function colonnesFamille(f) {
  if (f === 'reseau') return ['ports', 'santePorts', 'poe', 'branche', 'modele', 'logiciel', 'snmp', 'uptime'];   // (lot 200) la version SNMP
  if (f === 'routeurs') return ['liaison', 'ports', 'modele', 'snmp', 'uptime'];
  if (f === 'nas') return ['modele', 'services', 'branche', 'snmp', 'uptime'];
  // un onduleur : sa batterie d'abord. C'est la seule chose qu'on lui demande.
  if (f === 'onduleurs') return ['batterie', 'modele', 'snmp', 'uptime'];
  if (f === 'bornes') return ['clientsWifi', 'qualiteWifi', 'cable', 'branche', 'modele', 'logiciel', 'uptime'];
  // une imprimante : ce qui va manquer d'abord (toner, tambour, bac plein)
  if (f === 'impr') return ['conso', 'branche', 'modele', 'snmp', 'uptime'];
  if (f === 'tel') return ['branche', 'equipement', 'services', 'uptime'];
  if (f === 'mobiles') return ['branche', 'fabricant'];
  // (lot 99) caméras et écrans : ce que c'est, précisément, avant la marque
  if (f === 'video') return ['branche', 'equipement', 'fabricant', 'services', 'snmp', 'uptime'];
  // une console iLO / iDRAC : où elle est branchée, de quelle marque, ce qu'elle offre
  if (f === 'gestion' || f === 'batiment') return ['branche', 'equipement', 'fabricant', 'services', 'snmp', 'uptime'];
  if (f === 'autres') return ['branche', 'equipement', 'fabricant', 'services', 'snmp', 'uptime'];
  // (lot 104) un terminal de paiement : où il est branché, ce que c'est ; une fiche disparue : depuis quand on ne la voit plus
  if (f === 'paiement') return ['branche', 'equipement', 'fabricant'];
  if (f === 'metier') return ['branche', 'equipement', 'fabricant', 'services', 'snmp'];
  if (f === 'disparus') return ['apparu', 'branche', 'fabricant', 'services'];
  // un serveur se juge d'abord à ce qu'il porte : rôles avant les jauges
  // (lot 201, « la version SNMP ailleurs, pas seulement pour les switchs ? ») aussi pour les serveurs (Linux lu en SNMP), les consoles,
  // la GTC, les caméras, les équipements métier et « Autres » ; pas pour les PC, mobiles, paiement (jamais en SNMP) ni les bornes (UniFi)
  if (f === 'serveurs') return ['roles', 'svc', 'ram', 'cpu', 'disque', 'snmp'];
  // un PC : ce que l'agent GLPI en dit (mémoire, processeur, disque, BitLocker),
  // et la prise (ou la borne) où il est branché
  if (f === 'postes') return ['memoire', 'processeur', 'stockage', 'bitlocker', 'branche'];
  // l'appel malade : où il est branché, sa marque (Televic…), et pour les postes AM ce que dit GLPI
  if (f === 'appel') return ['branche', 'fabricant', 'memoire', 'stockage'];
  // toutes les machines : ce qui résume chacune — et où elle est branchée, quand la liste en a la place
  const lm = $('.m-liste');
  return (lm && lm.clientWidth >= 1280) ? ['bref', 'branche'] : ['bref'];
}
// où un appareil est branché : prise d'un switch, borne Wi-Fi, ou amont UniFi
function brancheTexte(m) {
  const b = m.branchement;
  if (b) return String(b.switch).split('.')[0] + ' · ' + String(b.port).replace('GigabitEthernet', 'Gi') + (b.cache ? ' (prise partagée)' : '');
  if (m.wifi) return '📶 ' + (m.wifi.borne || m.wifi.borneIp) + (m.wifi.bande ? ' · ' + m.wifi.bande : '');
  if (m.unifi && m.unifi.uplinkNom) return m.unifi.uplinkNom + (m.unifi.uplinkPort ? ' · ' + m.unifi.uplinkPort : '');
  return '';
}
/* « En bref » (12/11) : dans la liste de TOUTES les machines, une colonne qui dit de
   chacune ce qui la résume — les jauges d'une machine surveillée, les ports d'un
   switch, les clients d'une borne, la liaison d'un routeur, le système d'un poste,
   sinon son modèle ou son fabricant. Mémoire, CPU et disque y laissaient neuf lignes
   sur dix à « — ». */
function brefMachine(m) {
  const mt = m.metriques, sn = m.snmp, dispo = !!(mt && mt.disponible), snOk = !!(sn && sn.atteignable);
  const f = familleDe(m.type), b = [];
  if (dispo && (mt.ramPct != null || mt.cpuPct != null)) {
    if (mt.ramPct != null) b.push('mémoire ' + Math.round(mt.ramPct) + ' %');
    if (mt.cpuPct != null) b.push('CPU ' + Math.round(mt.cpuPct) + ' %');
    const ds = (mt.disques || []).filter(d => d.pctLibre != null);
    if (ds.length) b.push('disque ' + Math.round(Math.max(...ds.map(d => 100 - (+d.pctLibre)))) + ' %');
  }
  else if (f === 'reseau' && snOk && sn.nbPorts) b.push((sn.portsActifs ?? '?') + ' / ' + nbPortsLus(sn) + ' ports actifs');
  else if (f === 'bornes' && m.unifi && m.unifi.clients != null) b.push(m.unifi.clients + ' client' + (m.unifi.clients > 1 ? 's' : '') + (m.unifi.modele ? ' · ' + m.unifi.modele : ''));
  else if (f === 'routeurs' && m.lien && m.lien.moy != null) b.push('liaison ' + Math.round(m.lien.moy) + ' ms');
  else if (f === 'onduleurs' && snOk && sn.onduleur) b.push(sn.onduleur.surBatterie ? 'sur batterie' : (sn.onduleur.chargePct != null ? 'batterie ' + sn.onduleur.chargePct + ' %' : 'sur secteur'));
  else if ((f === 'postes' || f === 'appel') && (m.systeme || m.systemeSmb)) b.push(String(m.systeme || m.systemeSmb).replace(/\s*\(build[^)]*\)\s*$/, ''));
  if (!b.length && m.unifi && m.unifi.modele) b.push(m.unifi.modele);
  // (lot 107) ce que c'est, d'abord : l'identité (lots 99-106 : « Synology — NAS », « Adresse virtuelle VRRP »…), avant
  // la description SNMP brute ; puis le rôle documenté d'un serveur (« Déploiement FOG »), la description du document
  // d'adressage ; et une carte réseau VMware dit « machine virtuelle », pas « VMware, Inc. » (SRV-WDS, arbiter)
  if (!b.length && m.identite && m.identite.produit) b.push(m.identite.produit);
  if (!b.length && snOk && sn.sysDescr) b.push(String(sn.sysDescr).split(',')[0]);
  if (!b.length && m.glpi) { const t = [m.glpi.fabricant, m.glpi.modele].filter(x => x && x !== '0').join(' '); if (t) b.push(t); }
  if (!b.length && Array.isArray(m.roles) && m.roles.length) b.push(m.roles.join(' · '));
  if (!b.length && m.noteAdressage && m.noteAdressage !== m.nomAdressage && m.noteAdressage !== m.nom) b.push(m.noteAdressage);
  // (lot 115) ce qui a fait reconnaître une machine de « Autres » (reconnaitreAutres, normaliserMachine)
  if (!b.length && m.reconnu) b.push(m.reconnu);
  if (!b.length && m.fabricant) b.push(/^vmware\b/i.test(m.fabricant) ? 'Machine virtuelle VMware' : m.fabricant);
  return b.join(' · ');
}
function celluleColonne(cle, m) {
  const mt = m.metriques, sn = m.snmp;
  const dispo = mt && mt.disponible;
  const snOk = sn && sn.atteignable;
  if (cle === 'ram') {
    return jaugeCellule(dispo && mt.ramPct != null ? mt.ramPct : null,
      dispo && mt.ramTotaleOctets ? (Math.round(mt.ramUtiliseeOctets / 1073741824 * 10) / 10) + ' / ' + (Math.round(mt.ramTotaleOctets / 1073741824 * 10) / 10) + ' Go utilisés' : null);
  }
  if (cle === 'cpu') return jaugeCellule(dispo && mt.cpuPct != null ? mt.cpuPct : null, null);
  if (cle === 'disque') {
    let pct = null, info = null;
    if (dispo && (mt.disques || []).length) {
      const pire = mt.disques.reduce((a, b) => (a.pctLibre <= b.pctLibre ? a : b));
      pct = 100 - pire.pctLibre;
      info = pire.lettre + ' : ' + pire.libreGo + ' Go libres sur ' + pire.tailleGo + ' Go';
    }
    return jaugeCellule(pct, info);
  }
  if (cle === 'ports') {
    const td = document.createElement('td');
    if (snOk && sn.nbPorts) {
      const nbP = (m.type === 'Equipement reseau' || m.type === 'Routeur') ? nbPortsLus(sn) : sn.nbPorts;
      const w = document.createElement('div'); w.className = 'jc'; w.dataset.niveau = 'ok';
      w.title = (sn.portsActifs ?? '?') + ' port(s) actif(s) sur ' + nbP;
      const v = document.createElement('span'); v.className = 'jc-val'; v.textContent = (sn.portsActifs ?? '?') + ' / ' + nbP;
      const p = document.createElement('span'); p.className = 'jc-piste';
      const b = document.createElement('span'); b.className = 'jc-barre';
      b.style.width = Math.round((sn.portsActifs || 0) / nbP * 100) + '%';
      p.append(b); w.append(v, p); td.append(w);
    } else { td.className = 'cidr'; td.textContent = '—'; }
    return td;
  }
  if (cle === 'svc') {
    // services Windows déduits du rôle : on dit d'abord ce qui est arrêté
    const td = document.createElement('td');
    const sv = (dispo && mt.services) ? mt.services.filter(s => s.etat !== 'absent') : [];
    if (!sv.length) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const arr = sv.filter(s => s.etat === 'arrete');
    const w = document.createElement('span'); w.className = 'svc-resume';
    if (arr.length) { w.dataset.niveau = 'critique'; w.textContent = '✗ ' + arr.map(s => s.nom).join(', ') + (arr.length > 1 ? ' arrêtés' : ' arrêté'); }
    else { w.dataset.niveau = 'ok'; w.textContent = '✓ ' + sv.filter(s => s.etat === 'demarre').length + '/' + sv.length + ' démarrés'; }
    w.title = sv.map(s => s.nom + ' : ' + ((ETAT_SERVICE[s.etat] || {}).t || s.etat)).join('\n');
    td.append(w); return td;
  }
  if (cle === 'santePorts') {
    const td = document.createElement('td');
    const r = m.portsResume;
    if (!r) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const pb = [];
    if (r.enErreur) pb.push(r.enErreur + ' port' + (r.enErreur > 1 ? 's' : '') + ' en erreur');
    if (r.caches) pb.push(r.caches + ' switch' + (r.caches > 1 ? 's' : '') + ' caché' + (r.caches > 1 ? 's' : ''));
    if ((m.alertesPorts || []).some(a => /boucle/i.test(a.raison))) pb.push('boucle');
    const w = document.createElement('span'); w.className = 'svc-resume';
    w.dataset.niveau = pb.length ? 'alerte' : 'ok';
    w.textContent = pb.length ? '⚠ ' + pb.join(' · ') : '✓ ' + r.macs + ' appareils, ' + r.voisins + ' voisins';
    td.append(w); return td;
  }
  // (lot 200) la version SNMP employée par Phare ; « v3 prêt » quand le moteur SNMPv3 de l'équipement répond déjà
  if (cle === 'snmp') {
    const td = document.createElement('td'), s = snmpDe(m);
    if (!s) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const w = document.createElement('span'); w.className = 'svc-resume'; if (!s.unifi && (s.v === 'v1' || s.v3)) w.dataset.niveau = s.v === 'v1' ? 'alerte' : 'info';
    w.textContent = s.unifi ? 'UniFi' : s.v + (s.v3 ? ' · v3 prêt' : ''); w.title = snmpLong(s);
    td.append(w); return td;
  }
  // ce que le switch fournit en PoE, sur son budget (HP lu en SNMP, UniFi par le contrôleur)
  if (cle === 'poe') {
    const td = document.createElement('td');
    const p = m.poe;
    if (!p || p.consoW == null) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const w = (x) => String(Math.round(x * 10) / 10).replace('.', ',');
    const pct = p.budgetW ? Math.round(p.consoW / p.budgetW * 100) : null;
    const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = pct != null && pct >= 90 ? 'alerte' : 'ok';
    s.textContent = '⚡ ' + w(p.consoW) + ' W' + (p.budgetW ? ' / ' + w(p.budgetW) + ' W' : '');
    const n = (p.portsAlimentes || []).length;
    s.title = n + ' prise' + (n > 1 ? 's' : '') + ' alimentée' + (n > 1 ? 's' : '') + (pct != null ? ' · ' + pct + ' % du budget' : '');
    td.append(s); return td;
  }
  if (cle === 'bref') {
    const td = document.createElement('td'), t = brefMachine(m);
    td.className = t ? 'm-bref' : 'cidr'; td.textContent = t || '—';
    return td;
  }
  if (cle === 'branche') {
    const td = document.createElement('td'); td.className = 'cidr';
    td.textContent = brancheTexte(m) || '—';
    if (m.wifi && m.wifi.signal != null) td.title = 'Signal ' + m.wifi.signal + ' dBm' + (m.wifi.reseau ? ' · ' + m.wifi.reseau : '');
    return td;
  }
  // le câble d'une borne ou d'un switch UniFi : sa vitesse, ⚠ quand il en tient moins qu'il ne peut
  if (cle === 'cable') {
    const td = document.createElement('td');
    const u = m.unifi, v = u && u.uplinkType === 'wire' ? u.uplinkVitesse : (m.branchement && m.branchement.vitesse);
    if (!v) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = lienLent(m) ? 'alerte' : 'ok';
    s.textContent = (lienLent(m) ? '⚠ ' : '') + debitMbs(v);
    if (u && u.uplinkMax > v) s.title = 'L’appareil sait aller à ' + debitMbs(u.uplinkMax);
    td.append(s); return td;
  }
  if (cle === 'clientsWifi') {
    const td = document.createElement('td'); td.className = 'cidr';
    const n = m.unifi ? m.unifi.clients : (m.forti && m.forti.clients != null ? m.forti.clients : null);   // (ADRIA) FortiAP : selon le FortiGate
    td.textContent = n == null ? '—' : String(n);
    const r = (m.unifi && m.unifi.radios) || [];
    if (r.length) td.title = r.map(x => x.bande + ' : ' + x.clients + ' client' + (x.clients > 1 ? 's' : '') + (x.occupation != null ? ', canal occupé à ' + x.occupation + ' %' : '')).join('\n');
    return td;
  }
  if (cle === 'qualiteWifi') {
    const td = document.createElement('td');
    const fq = !m.unifi && m.forti && m.forti.qualite != null;   // (ADRIA) FortiAP : d'après le signal de ses clients
    const q = m.unifi ? m.unifi.satisfaction : (fq ? m.forti.qualite : null);
    if (q == null) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = q < 50 ? 'alerte' : 'ok';
    s.textContent = q + ' %'; s.title = fq ? 'D’après le signal de ' + m.forti.nbSignal + ' client' + (m.forti.nbSignal > 1 ? 's' : '') + ' (moyenne ' + m.forti.signalMoy + ' dBm), selon le FortiGate' : 'Satisfaction des clients Wi-Fi, selon le contrôleur UniFi';
    td.append(s); return td;
  }
  if (cle === 'fabricant') {
    const td = document.createElement('td'); td.className = 'cidr';
    td.textContent = m.fabricant || (m.mobile ? 'adresse privée' : '—');
    return td;
  }
  // (lot 99) l'équipement précis ; au survol, le degré de confiance et ce qui l'établit
  if (cle === 'equipement') {
    const td = document.createElement('td');
    const id = m.identite;
    // (lot 105) à défaut, ce que dit le document d'adressage DTA 0008
    if ((!id || !id.produit) && (m.noteAdressage || m.nomAdressage)) {
      td.textContent = m.noteAdressage || m.nomAdressage; td.dataset.confiance = 'document';
      td.title = 'D’après les équipements déclarés' + (m.ligneAdressage ? ' (ligne ' + String(m.ligneAdressage).replace(/^L/, '') + ')' : '');
      return td;
    }
    // (lot 115) à défaut encore, ce qui l'a fait reconnaître (reconnaitreAutres, normaliserMachine)
    if ((!id || !id.produit) && m.reconnu) { td.textContent = m.reconnu; td.dataset.confiance = 'indice'; td.title = 'Reconnu par Phare : ' + m.reconnu; return td; }
    if (!id || !id.produit) { td.className = 'cidr'; td.textContent = '—'; return td; }
    td.textContent = id.produit;
    td.title = id.produit + ' — ' + (CONFIANCE_IDENTITE[id.confiance] || 'Indice').toLowerCase() + [].concat(id.preuves || []).map(x => '\n· ' + x).join('');
    if (id.confiance !== 'certain') td.dataset.confiance = id.confiance || 'indice';
    return td;
  }
  // l'inventaire GLPI d'un poste
  if (cle === 'memoire' || cle === 'processeur' || cle === 'stockage' || cle === 'bitlocker') {
    const td = document.createElement('td');
    const g = m.glpi;
    const vide = () => { td.className = 'cidr'; td.textContent = '—'; td.title = g ? '' : 'Pas de fiche GLPI pour cette machine'; return td; };
    if (!g) return vide();
    if (g.inventaire) td.title = 'Inventaire GLPI du ' + g.inventaire.replace(/^(\d{4})-(\d\d)-(\d\d)/, '$3/$2/$1');
    if (cle === 'memoire') { if (!g.ramMo) return vide(); td.className = 'num'; td.textContent = goMo(g.ramMo); return td; }
    if (cle === 'processeur') { if (!g.cpu) return vide(); td.className = 'num'; td.textContent = cpuCourt(g.cpu) + (g.coeurs ? ' · ' + g.coeurs + ' c.' : ''); td.title = g.cpu; return td; }
    // le disque système en jauge, comme ceux des serveurs : la barre est la
    // place prise, le chiffre la place qui reste
    if (cle === 'stockage') {
      const d = disqueSysteme(g); if (!d || !d.totalMo) return vide();
      const libre = d.libreMo / d.totalMo * 100;
      const w = document.createElement('div'); w.className = 'jc'; w.dataset.niveau = libre < 5 ? 'critique' : (libre < 10 ? 'alerte' : 'ok');
      w.title = d.lecteur + ' : ' + goMo(d.libreMo) + ' libres sur ' + goMo(d.totalMo) + ' (' + Math.round(100 - libre) + ' % occupés)';
      const v = document.createElement('span'); v.className = 'jc-val'; v.textContent = goMo(d.libreMo) + ' libres';
      const p = document.createElement('span'); p.className = 'jc-piste';
      const b = document.createElement('span'); b.className = 'jc-barre'; b.style.width = Math.round(100 - libre) + '%';
      p.append(b); w.append(v, p); td.append(w); return td;
    }
    const b = BITLOCKER[g.bitlocker];
    if (!b) return vide();
    // (03/11) « non chiffré » sur presque toutes les lignes : écrit sobrement,
    // une puce orange devant ; le chiffré ressort en vert
    const s = document.createElement('span'); s.className = 'm-bl'; s.dataset.bl = g.bitlocker;
    s.textContent = g.bitlocker === 'non' ? 'non chiffré' : b.t;
    td.append(s); return td;
  }
  // un routeur : sa liaison (latence moyenne, gigue, pertes sur 5 min)
  if (cle === 'liaison') {
    const td = document.createElement('td');
    const l = m.lien;
    if (!l || l.moy == null) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const ko = l.degradee >= 2 || l.instable >= 2 || l.pertes >= 2;
    const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = ko ? 'alerte' : 'ok';
    s.textContent = (ko ? '⚠ ' : '') + l.moy + ' ms' + (l.perte ? ' · ' + l.perte + ' % perdus' : '');
    s.title = 'Gigue ' + l.gigue + ' ms · pertes ' + l.perte + ' %' + (l.ref != null ? ' · habituellement ' + Math.round(l.ref) + ' ms' : '');
    td.append(s); return td;
  }
  if (cle === 'batterie') {
    const td = document.createElement('td');
    const o = (snOk && sn.onduleur) ? sn.onduleur : null;
    if (!o || (o.chargePct == null && o.autonomieMin == null && o.surBatterie == null)) {
      td.className = 'cidr'; td.textContent = '—'; return td;
    }
    // Ici le seuil est INVERSÉ par rapport aux autres jauges : une batterie
    // basse est grave, alors qu'une mémoire basse est saine.
    const pct = o.chargePct;
    let niv = 'ok';
    if (o.surBatterie) niv = 'critique';
    else if (pct != null && pct < 25) niv = 'critique';
    else if (pct != null && pct < 50) niv = 'alerte';
    const w = document.createElement('div'); w.className = 'jc'; w.dataset.niveau = niv;
    const bouts = [];
    if (pct != null) bouts.push(pct + ' % de charge');
    if (o.autonomieMin != null) bouts.push(o.autonomieMin + ' min d\'autonomie');
    if (o.chargeSortiePct != null) bouts.push('sortie à ' + o.chargeSortiePct + ' %');
    if (o.tensionEntreeV != null) bouts.push('entrée ' + o.tensionEntreeV + ' V');
    w.title = (o.surBatterie ? 'SUR BATTERIE — le secteur est coupé. ' : 'Sur secteur. ') + bouts.join(' · ');
    const v = document.createElement('span'); v.className = 'jc-val';
    // jamais la couleur seule : l'état est écrit, et marqué d'un glyphe
    v.textContent = (o.surBatterie ? '⚡ sur batterie ' : '') + (pct != null ? pct + ' %' : '—')
      + (o.autonomieMin != null ? ' · ' + o.autonomieMin + ' min' : '');
    const p = document.createElement('span'); p.className = 'jc-piste';
    const b = document.createElement('span'); b.className = 'jc-barre';
    b.style.width = Math.max(0, Math.min(100, pct == null ? 0 : pct)) + '%';
    p.append(b); w.append(v, p); td.append(w);
    return td;
  }
  if (cle === 'logiciel') {
    const td = document.createElement('td');
    const mt = m.materiel;
    // un switch UniFi : la version que donne le contrôleur, et s'il en a une plus récente
    if ((!mt || !mt.logiciel) && !m.unifi && m.forti && m.forti.version) {   // (ADRIA) FortiAP : la version que donne le FortiGate
      const maj = (v) => +((/-v(\d+)\./.exec(String(v || '')) || [])[1] || 0);
      const plusRecente = Math.max(0, ...machinesCache.filter(x => x.forti && x.forti.version).map(x => maj(x.forti.version)));
      const ancien = maj(m.forti.version) < plusRecente;
      const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = ancien ? 'alerte' : 'ok';
      s.textContent = (ancien ? '⚠ ' : '') + String(m.forti.version).replace(/^FP\w+-/, '');
      if (ancien) s.title = 'Version plus ancienne que celle des autres bornes du parc (selon le FortiGate)';
      td.append(s); return td;
    }
    if ((!mt || !mt.logiciel) && m.unifi && m.unifi.version) {
      const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = m.unifi.majDisponible ? 'alerte' : 'ok';
      s.textContent = (m.unifi.majDisponible ? '⚠ ' : '') + m.unifi.version;
      if (m.unifi.majDisponible) s.title = 'Le contrôleur UniFi propose une version plus récente';
      td.append(s); return td;
    }
    if (!mt || !mt.logiciel) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const recente = versionEnRetard(mt);
    const s = document.createElement('span'); s.className = 'svc-resume';
    s.dataset.niveau = recente ? 'alerte' : 'ok';
    s.textContent = (recente ? '⚠ ' : '') + mt.logiciel;
    if (recente) s.title = 'Le parc a déjà la ' + recente + ' pour ce modèle';
    td.append(s); return td;
  }
  if (cle === 'conso') {
    // le consommable le plus bas, réceptacles compris (un bac de récupération
    // presque plein arrête l'imprimante aussi sûrement qu'un toner vide)
    const td = document.createElement('td');
    const im = m.imprimante, pb = im && im.plusBas;
    if (!pb) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const niv = NIVEAU_CONSO[pb.etat] || 'inconnu';
    const w = document.createElement('div'); w.className = 'jc'; w.dataset.niveau = niv;
    w.title = (im.consommables || []).map(c => c.nom + ' : ' + texteConsommable(c)).join('\n');
    const nom = String(pb.nom || '');
    const v = document.createElement('span'); v.className = 'jc-val';
    v.textContent = (niv === 'critique' ? '✗ ' : (niv === 'alerte' ? '⚠ ' : '')) + (nom.length > 24 ? nom.slice(0, 23) + '…' : nom) + ' ' + pb.pct + ' %'
      + (pb.recepteur ? ' de place' : '') + (im.nbBas > 1 ? ' (+' + (im.nbBas - 1) + ')' : '');
    const p = document.createElement('span'); p.className = 'jc-piste';
    const b = document.createElement('span'); b.className = 'jc-barre'; b.style.width = Math.max(0, Math.min(100, pb.pct)) + '%';
    p.append(b); w.append(v, p); td.append(w); return td;
  }
  if (cle === 'modele') {
    const td = document.createElement('td');
    let t = '';
    // le modèle lu par la Printer-MIB (« RICOH IM C3010 ») plutôt que sysDescr,
    // qui y ajoute versions et numéros de série
    if (m.imprimante && m.imprimante.modele) { t = m.imprimante.modele; if (snOk && sn.sysDescr) td.title = sn.sysDescr; }
    // un switch : le modèle et sa référence lus par l'inventaire matériel
    else if (m.materiel && m.materiel.modele) { t = m.materiel.modele + (m.materiel.reference ? ' · ' + m.materiel.reference : ''); if (snOk && sn.sysDescr) td.title = sn.sysDescr; }
    else if (!(snOk && sn.sysDescr) && m.forti && m.forti.modele) { t = 'FortiAP ' + String(m.forti.modele).replace(/^FP/, ''); td.title = 'n° de série ' + m.forti.serie + ' (selon le FortiGate)'; }   // (ADRIA)
    else if (snOk && sn.sysDescr) { t = String(sn.sysDescr).split(',')[0]; td.title = sn.sysDescr; }
    else if (dispo) { t = [mt.fabricant, mt.modele].filter(Boolean).join(' ') || (mt.os || ''); }
    // un poste : le modèle que l'agent GLPI a lu
    else if (m.glpi && (m.glpi.modele || m.glpi.fabricant)) { t = m.glpi.modele || m.glpi.fabricant; }
    td.textContent = t || '—';
    if (!t) td.className = 'cidr';
    return td;
  }
  // le système exact (GLPI, annuaire, ou à défaut ce que la machine annonce en SMB)
  if (cle === 'systeme') {
    const td = document.createElement('td');
    const t = m.systeme || m.systemeSmb || (dispo && mt.os) || '';
    td.textContent = t || '—'; if (t) td.title = t; else td.className = 'cidr';
    return td;
  }
  // la fin des correctifs de sécurité de ce système, écrite en clair
  if (cle === 'correctifs') {
    const td = document.createElement('td');
    if (!m.finSupport) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const j = Math.floor((new Date(m.finSupport + 'T00:00:00') - Date.now()) / 86400000);
    const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = j < 0 ? 'critique' : (j < 180 ? 'alerte' : 'ok');
    s.textContent = j < 0 ? '✗ fini le ' + dateFr(m.finSupport) : (j < 180 ? '⚠ fin le ' + dateFr(m.finSupport) + ' (' + j + ' j)' : 'jusqu’au ' + dateFr(m.finSupport));
    td.append(s); return td;
  }
  // les logiciels à risque du poste (règles de Securite.ps1, d'après GLPI) ; celui
  // du filtre choisi en tête
  if (cle === 'logiciels') {
    const td = document.createElement('td');
    const ls = (m.glpi && m.glpi.logiciels) || [];
    if (!ls.length) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const fe = $('#mEtat') ? $('#mEtat').value : '';
    const vise = /^sec-l-/.test(fe) ? fe.slice(6) : '';
    for (const l of ls.slice().sort((a, b) => (b.r === vise) - (a.r === vise))) {
      const s = document.createElement('span'); s.className = 'svc-resume';
      s.dataset.niveau = l.g === 'critique' ? 'critique' : (l.g === 'info' ? 'ok' : 'alerte');
      s.textContent = l.l + (l.v ? ' ' + String(l.v).replace(/^ad /, '') : '');
      td.append(s, ' ');
    }
    td.title = ls.map(l => l.l + (l.v ? ' ' + l.v : '')).join(' · ');
    return td;
  }
  // les avis du CERT-FR qui touchent la machine : celui du filtre en tête, avec sa version
  if (cle === 'failles') {
    const td = document.createElement('td');
    const fs = m.failles || [];
    if (!fs.length) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const fe = $('#mEtat') ? $('#mEtat').value : '';
    const ref = /^sec-a-/.test(fe) ? fe.slice(6) : '';
    for (const f of fs.slice().sort((a, b) => (b.ref === ref) - (a.ref === ref)).slice(0, 3)) {
      const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = f.x && !f.a ? 'critique' : 'alerte';
      // (version inconnue de Phare : à vérifier sur l'équipement — 06/11)
      s.textContent = f.p + (f.v ? ' ' + f.v : '') + (f.a ? ' · version à vérifier' : '');
      td.append(s, ' ');
    }
    if (fs.length > 3) td.append('+ ' + (fs.length - 3));
    td.title = fs.map(f => f.ref + ' : ' + f.p + (f.v ? ' ' + f.v : '') + (f.a ? ' (version à vérifier)' : '')).join('\n');
    return td;
  }
  // ce qui expose la machine (classement des sites de l'onglet Sécurité)
  if (cle === 'exposition') {
    const td = document.createElement('td');
    const rs = raisonsExposition(m);
    if (!rs.length) { td.className = 'cidr'; td.textContent = '—'; return td; }
    for (const r of rs) { const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = r.n; s.textContent = r.t; td.append(s, ' · '); }
    td.lastChild.remove();
    td.title = rs.map(r => r.t).join(' · ');
    return td;
  }
  // la version lue sans compte d'une console iLO, d'un ESXi, d'un FortiGate
  if (cle === 'versionInfra') {
    const td = document.createElement('td');
    const v = m.versionInfra;
    if (!v || !(v.version || v.erreur)) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const s = document.createElement('span'); s.className = 'svc-resume';
    s.dataset.niveau = v.gravite === 'critique' ? 'critique' : (v.gravite ? 'alerte' : (v.version ? 'ok' : 'inconnu'));
    const pc = String(v.produit || ''), mi = pc.match(/(?:Lights-Out|iLO)\s*(\d)/i);
    s.textContent = v.version ? (mi ? 'iLO ' + mi[1] : (/VirtualCenter|vCenter/i.test(pc) ? 'vCenter' : pc.replace(/^VMware\s*/, ''))) + ' ' + v.version : v.erreur;
    td.append(s);
    if (v.raison) td.title = v.raison + (v.cves ? ' (' + v.cves + ')' : '');
    return td;
  }
  // la date du dernier inventaire de l'agent GLPI
  if (cle === 'inventaire') {
    const td = document.createElement('td');
    const g = m.glpi;
    if (!g || !g.inventaire) { td.className = 'cidr'; td.textContent = '—'; return td; }
    const age = (Date.now() - Date.parse(String(g.inventaire).replace(' ', 'T'))) / 1000;
    const s = document.createElement('span'); s.className = 'svc-resume'; s.dataset.niveau = age > 30 * 86400 ? 'alerte' : 'ok';
    s.textContent = String(g.inventaire).replace(/^(\d{4})-(\d\d)-(\d\d).*$/, '$3/$2/$1') + (age > 86400 ? ' (il y a ' + dureeCourte(age) + ')' : '');
    td.append(s); return td;
  }
  if (cle === 'uptime') {
    const td = document.createElement('td'); td.className = 'cidr';
    const s = (snOk && sn.uptimeSec != null) ? sn.uptimeSec : ((dispo && mt.uptimeSec != null) ? mt.uptimeSec : ((m.forti && m.forti.uptimeSec != null) ? m.forti.uptimeSec : null));
    td.textContent = (s == null) ? '—' : (s >= 86400 ? Math.floor(s / 86400) + ' j' : Math.floor(s / 3600) + ' h');
    return td;
  }
  if (cle === 'services') {
    const td = document.createElement('td');
    const svc = m.services || [];
    if (!svc.length) { td.className = 'cidr'; td.textContent = '—'; return td; }
    td.title = svc.map(s => s.nom || s.port).join(', ');
    for (const s of svc.slice(0, 4)) { const sp = document.createElement('span'); sp.className = 'svc'; sp.textContent = s.nom || s.port; td.append(sp); }
    if (svc.length > 4) { const p = document.createElement('span'); p.className = 'pc-metr'; p.textContent = '+' + (svc.length - 4); td.append(p); }
    return td;
  }
  if (cle === 'roles') {
    const td = document.createElement('td');
    const r = m.roles || [];
    if (!r.length) {
      td.className = 'cidr';
      td.textContent = '—';
      td.title = 'Aucun rôle documenté dans le schéma réseau pour cette machine.';
      return td;
    }
    td.title = r.join(', ');
    for (const x of r.slice(0, 3)) { const sp = document.createElement('span'); sp.className = 'role'; sp.textContent = x; td.append(sp); }
    if (r.length > 3) { const p = document.createElement('span'); p.className = 'pc-metr'; p.textContent = '+' + (r.length - 3); p.title = r.join(', '); td.append(p); }
    return td;
  }
  // (lot 95) colonnes qu'on ajoute à la volée : quand la machine est apparue, son adresse MAC, sa latence, son numéro de série
  if (cle === 'apparu') {
    const td = document.createElement('td'); td.className = 'cidr';
    td.textContent = m.premierVu ? (horodateCourt(m.premierVu).trim() || '—') : '—';
    if (m.premierVu) td.title = 'Première apparition : ' + new Date(m.premierVu).toLocaleString('fr-FR');
    return td;
  }
  if (cle === 'mac') { const td = document.createElement('td'); td.className = 'cidr'; td.textContent = m.mac || '—'; return td; }
  if (cle === 'latence') {
    const td = document.createElement('td'); td.className = 'cidr';
    td.textContent = (m.ms != null && m.ms >= 0) ? m.ms + ' ms' : '—';
    return td;
  }
  if (cle === 'serie') { const td = document.createElement('td'); td.className = 'cidr'; td.textContent = numeroSerieMachine(m) || '—'; return td; }
  const td = document.createElement('td'); td.className = 'cidr'; td.textContent = '—'; return td;
}

/* Mini-jauge pour le tableau : barre + valeur chiffrée (jamais la couleur seule). */
function jaugeCellule(pct, legende) {
  const td = document.createElement('td');
  if (pct === null || pct === undefined) { td.className = 'cidr'; td.textContent = '—'; return td; }
  const niv = pct >= 90 ? 'critique' : (pct >= 75 ? 'alerte' : 'ok');
  const w = document.createElement('div'); w.className = 'jc'; w.dataset.niveau = niv; w.title = legende || (pct + ' % utilisé');
  const v = document.createElement('span'); v.className = 'jc-val'; v.textContent = pct + ' %';
  const p = document.createElement('span'); p.className = 'jc-piste';
  const b = document.createElement('span'); b.className = 'jc-barre'; b.style.width = Math.max(0, Math.min(100, pct)) + '%';
  p.append(b); w.append(v, p); td.append(w); return td;
}

/* ---- tri du tableau Machines -------------------------------------------------
   Un clic sur un en-tête trie, un second inverse ; le tri est retenu sur ce
   poste (on retrouve chaque matin « les disques les plus pleins d'abord »).
   Chaque colonne trie sur sa VALEUR, pas sur le texte affiché : l'adresse
   10.10.2.10 vient après 10.10.2.9, « 7 j » après « 23 h ». Une valeur absente
   (pas de métrique, pas de SNMP) va TOUJOURS en fin de liste, dans un sens
   comme dans l'autre : sinon un tri de la mémoire commençait par trois cents
   « — ». À valeur égale, l'adresse départage, pour un ordre stable. */
const TRI_MACHINES_CLE = 'phare.tri.machines';
const ENTETES_FIXES = { etat: 'État', ip: 'Adresse', nom: 'Nom', type: 'Type', site: 'Site', vu: 'Vu' };
/* (lot 95) Le catalogue des colonnes du tableau Machines, pour la fenêtre « Colonnes » (colonnes.js) : g = son groupe, d = ce
   qu'elle montre. Toute colonne d'ici sait se dessiner (ligneMachine, celluleColonne) et se trier (valeurTriMachine). Chaque
   catégorie a ses colonnes d'origine (colonnesFamille, colonnesFiltre) ; on en ajoute, retire, déplace, redimensionne. */
const GROUPES_COLONNES_M = ['Identité', 'Mesures', 'Réseau', 'Postes (GLPI)', 'Sécurité', 'Synthèse'];
const COLONNES_M = {
  etat: { g: 'Identité', d: 'La pastille d’état' },
  ip: { g: 'Identité', d: 'Adresse IP' },
  nom: { g: 'Identité', d: 'Nom de la machine' },
  type: { g: 'Identité', d: 'Type d’équipement' },
  site: { g: 'Identité', d: 'Site ou réseau' },
  roles: { g: 'Identité', d: 'Rôles documentés dans le schéma réseau' },
  fabricant: { g: 'Identité', d: 'Fabricant, d’après l’adresse MAC' },
  equipement: { g: 'Identité', d: 'Équipement précis : le produit, d’après sa page web, son certificat ou ce qu’il dit de lui-même' },
  mac: { g: 'Identité', d: 'Adresse MAC' },
  serie: { g: 'Identité', d: 'Numéro de série (GLPI ou switch)' },
  apparu: { g: 'Identité', d: 'Première apparition sur le réseau' },
  vu: { g: 'Identité', d: 'Dernier passage de Phare' },
  ram: { g: 'Mesures', d: 'Mémoire utilisée (agent de supervision)' },
  cpu: { g: 'Mesures', d: 'Charge du processeur (agent)' },
  disque: { g: 'Mesures', d: 'Disque le plus plein (agent)' },
  svc: { g: 'Mesures', d: 'Services Windows déduits du rôle' },
  uptime: { g: 'Mesures', d: 'Temps depuis le dernier démarrage' },
  latence: { g: 'Mesures', d: 'Temps de réponse au ping' },
  liaison: { g: 'Mesures', d: 'Qualité de la liaison d’un routeur' },
  batterie: { g: 'Mesures', d: 'Charge d’un onduleur' },
  conso: { g: 'Mesures', d: 'Consommable le plus bas d’une imprimante' },
  ports: { g: 'Réseau', d: 'Ports actifs d’un switch' },
  santePorts: { g: 'Réseau', d: 'Ports en erreur, boucles' },
  poe: { g: 'Réseau', d: 'Consommation PoE d’un switch' },
  snmp: { g: 'Réseau', d: 'Version SNMP employée par Phare, et SNMPv3 disponible sur l’équipement' },   // (lot 200)
  branche: { g: 'Réseau', d: 'Prise de switch ou borne Wi-Fi' },
  modele: { g: 'Réseau', d: 'Modèle' },
  logiciel: { g: 'Réseau', d: 'Version du logiciel d’un switch ou d’une borne' },
  services: { g: 'Réseau', d: 'Services détectés, par port' },
  cable: { g: 'Réseau', d: 'Vitesse du câble d’une borne ou d’un switch UniFi' },
  clientsWifi: { g: 'Réseau', d: 'Clients connectés à une borne' },
  qualiteWifi: { g: 'Réseau', d: 'Satisfaction des clients Wi-Fi' },
  memoire: { g: 'Postes (GLPI)', d: 'Mémoire installée' },
  processeur: { g: 'Postes (GLPI)', d: 'Processeur' },
  stockage: { g: 'Postes (GLPI)', d: 'Place libre du disque C:' },
  bitlocker: { g: 'Postes (GLPI)', d: 'Chiffrement du disque' },
  systeme: { g: 'Postes (GLPI)', d: 'Système d’exploitation' },
  correctifs: { g: 'Postes (GLPI)', d: 'Fin des correctifs de sécurité' },
  inventaire: { g: 'Postes (GLPI)', d: 'Dernier inventaire GLPI' },
  logiciels: { g: 'Sécurité', d: 'Logiciels à risque' },
  versionInfra: { g: 'Sécurité', d: 'Version d’une console iLO, d’un ESXi…' },
  failles: { g: 'Sécurité', d: 'Avis du CERT-FR qui touchent la machine' },
  exposition: { g: 'Sécurité', d: 'Ce qui expose la machine' },
  bref: { g: 'Synthèse', d: 'Résumé de la machine, selon son type' }
};
/* (lot 101) Les colonnes qu'on PROPOSE d'ajouter dépendent de la liste ouverte : ni BitLocker, ni Mémoire, ni Disque C: sur des
   switchs. Pour chaque colonne qui ne vaut que pour certaines catégories : lesquelles (absente d'ici = utile partout). « Toutes »
   et les listes de filtres (conformité, sécurité : des machines de toutes sortes) proposent tout. Ce qui est déjà affiché reste
   affiché, et la fenêtre sait montrer le reste (« Les montrer »). */
const COLONNES_FAMILLES = (() => {
  const gestionPoste = ['postes', 'appel', 'serveurs'];
  const t = {
    roles: ['serveurs', 'reseau', 'routeurs', 'bornes', 'nas', 'onduleurs', 'gestion', 'batiment', 'autres'],
    ram: ['serveurs', 'postes', 'appel'], cpu: ['serveurs', 'postes', 'appel'], disque: ['serveurs', 'postes', 'appel'],
    svc: ['serveurs'], liaison: ['routeurs'], batterie: ['onduleurs'], conso: ['impr'],
    ports: ['reseau', 'routeurs'], santePorts: ['reseau', 'routeurs'], poe: ['reseau'],
    logiciel: ['reseau', 'bornes', 'routeurs'], cable: ['reseau', 'bornes'], clientsWifi: ['bornes'], qualiteWifi: ['bornes'],
    systeme: ['serveurs', 'postes', 'appel', 'nas', 'autres'], correctifs: ['serveurs', 'postes', 'appel', 'nas', 'autres'],
    versionInfra: ['serveurs', 'gestion'], bref: ['tous']
  };
  for (const k of ['memoire', 'processeur', 'stockage', 'bitlocker', 'inventaire', 'logiciels']) t[k] = gestionPoste;   // l'inventaire GLPI : des postes et des serveurs
  return t;
})();
function colonnePertinente(cle, vue) {
  const m = /^f:([^+]+)/.exec(vue || '');   // « f:reseau », « f:reseau+nouveaux » ; « fe:… » (filtres) : toutes sortes de machines
  if (!m || m[1] === 'tous') return true;
  const fam = COLONNES_FAMILLES[cle];
  return !fam || fam.includes(m[1]);
}
const titreColonneM = (k) => ENTETES_FIXES[k] || INTITULES[k] || k;
// sens du premier clic : le plus préoccupant d'abord quand la colonne en a un
const TRI_SENS_DEFAUT = { etat: 'desc', ram: 'desc', cpu: 'desc', disque: 'desc', ports: 'desc', santePorts: 'desc', poe: 'desc', uptime: 'desc', services: 'desc', svc: 'desc', batterie: 'asc', vu: 'desc', apparu: 'desc', latence: 'desc',
  clientsWifi: 'desc', qualiteWifi: 'asc', cable: 'asc', liaison: 'desc', memoire: 'desc', stockage: 'asc', bitlocker: 'asc', correctifs: 'asc', inventaire: 'asc',
  logiciels: 'desc', versionInfra: 'desc', failles: 'desc', exposition: 'desc' };
const COLLATEUR_FR = new Intl.Collator('fr', { numeric: true, sensitivity: 'base' });
let triMachines = (() => {
  try {
    const t = JSON.parse(localStorage.getItem(TRI_MACHINES_CLE) || 'null');
    if (t && typeof t.cle === 'string' && (t.sens === 'asc' || t.sens === 'desc')) return { cle: t.cle, sens: t.sens };
  } catch { /* stockage indisponible : tri par défaut */ }
  return { cle: 'ip', sens: 'asc' };
})();
function valeurTriMachine(cle, m) {
  const mt = m.metriques, sn = m.snmp;
  const dispo = !!(mt && mt.disponible), snOk = !!(sn && sn.atteignable);
  switch (cle) {
    case 'etat': return RANG_GRAVITE[etatEquip(m)] ?? 1;
    case 'ip': return numIp(String(m.ip || ''));
    case 'nom': return m.nom ? String(m.nom) : null;
    case 'type': return m.type ? beau(m.type) : null;
    case 'site': return m.site || null;
    case 'ram': return dispo && mt.ramPct != null ? +mt.ramPct : null;
    case 'cpu': return dispo && mt.cpuPct != null ? +mt.cpuPct : null;
    case 'disque': {
      const ds = dispo ? (mt.disques || []).filter(d => d.pctLibre != null) : [];
      return ds.length ? Math.max(...ds.map(d => 100 - (+d.pctLibre))) : null;
    }
    case 'ports': return (snOk && sn.nbPorts && sn.portsActifs != null) ? +sn.portsActifs : null;
    case 'snmp': { const s = snmpDe(m); return !s ? null : (s.unifi ? -1 : (s.v === 'v1' ? 0 : 1) + (s.v3 ? 1 : 0)); }   // (lot 200)
    case 'santePorts': {
      const r = m.portsResume; if (!r) return null;
      const boucle = (m.alertesPorts || []).some(a => /boucle/i.test(a.raison)) ? 1 : 0;
      return (r.enErreur || 0) * 100 + (r.caches || 0) * 10 + boucle;
    }
    case 'modele': {
      let t = '';
      if (snOk && sn.sysDescr) t = String(sn.sysDescr).split(',')[0];
      else if (m.forti && m.forti.modele) t = 'FortiAP ' + String(m.forti.modele).replace(/^FP/, '');   // (ADRIA) FortiAP
      else if (dispo) t = [mt.fabricant, mt.modele].filter(Boolean).join(' ') || (mt.os || '');
      return t || null;
    }
    case 'uptime': {
      const s = (snOk && sn.uptimeSec != null) ? sn.uptimeSec : ((dispo && mt.uptimeSec != null) ? mt.uptimeSec : ((m.forti && m.forti.uptimeSec != null) ? m.forti.uptimeSec : null));
      return s == null ? null : +s;
    }
    case 'services': return (m.services || []).length || null;
    case 'svc': {
      const sv = (dispo && mt.services) ? mt.services.filter(s => s.etat !== 'absent') : [];
      // les machines qui ont un service ARRÊTÉ passent devant
      return sv.length ? sv.filter(s => s.etat === 'arrete').length * 1000 + sv.length : null;
    }
    case 'roles': return (m.roles || []).length ? m.roles.join(', ') : null;
    case 'branche': return brancheTexte(m) || null;
    case 'bref': return brefMachine(m) || null;
    case 'poe': return (m.poe && m.poe.consoW != null) ? +m.poe.consoW : null;
    case 'cable': { const u = m.unifi; const v = u && u.uplinkType === 'wire' ? u.uplinkVitesse : (m.branchement && m.branchement.vitesse); return v ? +v : null; }
    case 'clientsWifi': return (m.unifi && m.unifi.clients != null) ? +m.unifi.clients : ((m.forti && m.forti.clients != null) ? +m.forti.clients : null);   // (ADRIA) FortiAP
    case 'qualiteWifi': return (m.unifi && m.unifi.satisfaction != null) ? +m.unifi.satisfaction : ((m.forti && m.forti.qualite != null) ? +m.forti.qualite : null);   // (ADRIA) FortiAP
    case 'fabricant': return m.fabricant || null;
    case 'equipement': return (m.identite && m.identite.produit) || m.noteAdressage || m.nomAdressage || null;
    case 'liaison': return (m.lien && m.lien.moy != null) ? +m.lien.moy : null;
    case 'memoire': return (m.glpi && m.glpi.ramMo) ? +m.glpi.ramMo : null;
    case 'processeur': return (m.glpi && m.glpi.cpu) ? cpuCourt(m.glpi.cpu) : null;
    case 'stockage': { const d = disqueSysteme(m.glpi); return (d && d.totalMo) ? d.libreMo / d.totalMo : null; }
    case 'systeme': return m.systeme || m.systemeSmb || (dispo && mt.os) || null;
    case 'correctifs': return m.finSupport || null;
    case 'inventaire': return (m.glpi && m.glpi.inventaire) || null;
    case 'logiciels': { const ls = (m.glpi && m.glpi.logiciels) || []; return ls.length ? ls.reduce((t, l) => t + (l.g === 'critique' ? 100 : (l.g === 'info' ? 0 : 1)), 0) : null; }
    case 'versionInfra': { const v = m.versionInfra; return v ? (v.gravite === 'critique' ? 2 : (v.gravite ? 1 : 0)) : null; }
    case 'failles': { const fs = m.failles || []; return fs.length ? fs.reduce((t, f) => t + (f.x ? 100 : 1), 0) : null; }
    case 'exposition': { const rs = raisonsExposition(m); return rs.length ? rs.reduce((t, r) => t + (r.n === 'critique' ? 100 : 1), 0) : null; }
    case 'bitlocker': { const b = m.glpi && BITLOCKER[m.glpi.bitlocker]; return b ? b.r : null; }
    case 'batterie': {
      // sur batterie = le plus urgent, puis la charge la plus basse
      const o = (snOk && sn.onduleur) ? sn.onduleur : null;
      if (!o) return null;
      if (o.surBatterie) return -1;
      return o.chargePct != null ? +o.chargePct : null;
    }
    case 'vu': { const t = m.dernierVu ? Date.parse(m.dernierVu) : NaN; return isNaN(t) ? null : t; }
    case 'apparu': { const t = m.premierVu ? Date.parse(m.premierVu) : NaN; return isNaN(t) ? null : t; }
    case 'mac': return m.mac ? String(m.mac).toLowerCase() : null;
    case 'latence': return (m.ms != null && m.ms >= 0) ? +m.ms : null;
    case 'serie': return numeroSerieMachine(m) || null;
  }
  return null;
}
// le numéro de série : celui de l'inventaire GLPI d'un poste, ou celui que le switch donne de lui-même
const numeroSerieMachine = (m) => (m.glpi && m.glpi.serie) || (m.materiel && m.materiel.serie) || '';
// la liste « Apparus récemment » se lit dans l'ordre d'apparition, tant qu'on
// n'a pas choisi un autre tri d'un clic sur un intitulé
let triApparition = true;
function trierMachines(liste, tri) {
  const sens = tri.sens === 'desc' ? -1 : 1;
  const dec = liste.map(m => ({ m, v: valeurTriMachine(tri.cle, m), ip: numIp(String(m.ip || '')) }));
  dec.sort((a, b) => {
    if (a.v == null || b.v == null) return (a.v == null) - (b.v == null) || (a.ip - b.ip);
    const c = (typeof a.v === 'number' && typeof b.v === 'number') ? a.v - b.v : COLLATEUR_FR.compare(String(a.v), String(b.v));
    return c ? c * sens : a.ip - b.ip;
  });
  return dec.map(x => x.m);
}
function changerTriMachines(cle) {
  triApparition = false;
  triMachines = (triMachines.cle === cle)
    ? { cle, sens: triMachines.sens === 'asc' ? 'desc' : 'asc' }
    : { cle, sens: TRI_SENS_DEFAUT[cle] || 'asc' };
  try { localStorage.setItem(TRI_MACHINES_CLE, JSON.stringify(triMachines)); } catch { /* navigation privée : tant pis */ }
  rendreMachines();
  // un nouvel ordre se lit depuis le début
  const env = $('#mCorps') ? $('#mCorps').closest('.tableau-enveloppe') : null;
  if (env) env.scrollTop = 0;
}
function viderFiltresMachines() {
  if ($('#mFiltre')) $('#mFiltre').value = '';
  if ($('#mEtat')) $('#mEtat').value = '';
  if ($('#mServeurs')) $('#mServeurs').checked = false;
  familleActive = 'tous'; typesConnus = '';
  if ($('#mInfo')) $('#mInfo').textContent = '';
  majTypesMachines(); rendreMachines();
}

/* Le tableau ne construit que les lignes VISIBLES (02/11/2026) : 1 600 machines
   reconstruites à chaque nouvel inventaire (toutes les 5 à 10 s) figeaient la
   page plus d'une seconde — et même onglet caché, depuis le plan d'un site ou la
   fiche d'une machine. Lignes d'une seule hauteur (textes sur une ligne, coupés
   « … », entiers au survol) et colonnes de largeur fixe : le défilement ne fait
   rien sauter. */
const FENETRE_M = { lignes: [], cols: [], debut: -1, fin: -1, pas: 38, marge: 15, attente: false };
const LARGEUR_COL = { etat: 58, ip: 128, type: 152, vu: 146, ram: 104, cpu: 104, disque: 104, ports: 104, logiciel: 156, uptime: 78, batterie: 170, svc: 196, branche: 204, conso: 236, poe: 150,
  clientsWifi: 84, qualiteWifi: 112, cable: 120, fabricant: 190, equipement: 270, liaison: 170, memoire: 92, processeur: 190, stockage: 170, bitlocker: 132,
  systeme: 280, correctifs: 190, inventaire: 170, logiciels: 320, versionInfra: 210, failles: 280, exposition: 380, bref: 270,
  apparu: 146, mac: 168, latence: 104, serie: 150,
  // (lot 95) le nom ne se partage plus le reste à parts égales avec le site, les rôles et les services : 133 px sur les
  // serveurs (« esxifmt-infr… », « MAILEVA.F… »). Il a de quoi se lire ; ce qui reste va aux autres colonnes souples.
  nom: 200 };
/* (lot 95) La largeur d'une colonne : celle que l'exploitant lui a donnée (colonnes.js), sinon celle d'origine ; null = souple,
   elle prend ce qui reste (le nom, le site, les rôles, le modèle, les services). Quand plus aucune colonne n'est souple, une
   colonne vide en fin de ligne prend le reste : les largeurs posées restent exactes. « État » ne se redimensionne pas. */
const SOUPLES_MIN = { nom: 170, site: 110 };   // (de quoi se lire ; les autres souples : 120)
function largeurColonneM(k, P) {
  if (k === 'etat') return modeMenage() ? 104 : 72;   // (72 : « ÉTAT » et sa flèche tiennent ; en mode ménage, la colonne porte aussi la case à cocher)
  const u = window.ColonnesM ? ColonnesM.largeur(k) : null;
  // (lot 78) deux adresses et leur VLAN sur deux lignes : la colonne s'élargit pour les routeurs
  if (k === 'ip' && P) return Math.max(276, u || 0);
  return u ?? LARGEUR_COL[k] ?? null;
}
// pose les largeurs sur les <col> du tableau, et sa largeur minimale ; sans redessiner une ligne (appelée à chaque pas d'un glissement)
function appliquerLargeursMachines() {
  const tb = $('#mCorps'); if (!tb) return;
  const table = tb.closest('table'), cg = table.querySelector('colgroup'); if (!cg) return;
  const cles = FENETRE_M.cols || [], P = FENETRE_M.paires;
  let somme = 0, souples = 0;
  cles.forEach((k, i) => {
    const w = largeurColonneM(k, P), col = cg.children[i]; if (!col) return;
    col.style.width = w ? w + 'px' : '';
    somme += w || SOUPLES_MIN[k] || 120; if (!w) souples++;
  });
  const reste = cg.children[cles.length];
  if (reste) reste.style.width = souples ? '0px' : '';
  table.style.minWidth = somme + 'px';
  table.style.setProperty('--m-fige', (cles.length ? (largeurColonneM(cles[0], P) || 72) : 72) + 'px');
}
// la largeur qui montre tout le contenu d'une colonne : un tableau caché reçoit son en-tête et sa cellule pour chaque ligne, et
// le navigateur donne la largeur de la plus large (null : colonne sans contenu à mesurer)
function mesurerColonneMachines(k) {
  const F = FENETRE_M; if (!F.lignes.length || k === 'etat') return null;
  const t = document.createElement('table'); t.className = 'tableau tableau-machines m-mesure'; t.setAttribute('aria-hidden', 'true');
  const th = document.createElement('th'), b = document.createElement('span'); b.className = 'th-tri';
  const lib = document.createElement('span'); lib.textContent = titreColonneM(k);
  const s = document.createElement('span'); s.className = 'th-sens'; s.textContent = '▲';
  b.append(lib, s); th.append(b);
  const hr = document.createElement('tr'); hr.append(th);
  const th0 = document.createElement('thead'); th0.append(hr);
  const tb0 = document.createElement('tbody');
  const n = Math.min(F.lignes.length, 3000);
  for (let i = 0; i < n; i++) {
    const tr = ligneMachine(F.lignes[i], [k], i);   // la ligne ne garde que la cellule de cette colonne (et celle de fin)
    while (tr.children.length > 1) tr.lastElementChild.remove();
    tb0.append(tr);
  }
  t.append(th0, tb0);
  document.body.append(t);
  const w = t.offsetWidth; t.remove();
  return w ? Math.max(64, Math.min(640, Math.ceil(w) + 6)) : null;
}
function ligneMachine(m, cles, rang) {
  const tr = document.createElement('tr'); tr.className = 'clic'; tr.onclick = () => ouvrirHote(m);
  tr.setAttribute('aria-rowindex', String(rang + 2));
  // (lot 109) les gestes de l'explorateur de fichiers, sur toute la ligne : Ctrl + clic coche (et ouvre la sélection),
  // Maj + clic coche la plage depuis la dernière ligne touchée ; sélection ouverte, un clic n'importe où sur la ligne la
  // coche ou la décoche, et le double-clic ouvre la fiche. Pris AVANT les liens de la ligne (phase de capture).
  tr.addEventListener('click', (e) => clicLigneMachine(e, m), true);
  tr.addEventListener('mousedown', (e) => { if (e.button === 0 && (e.shiftKey || e.ctrlKey || e.metaKey)) e.preventDefault(); });   // ni texte surligné, ni cellules de Firefox
  tr.addEventListener('dblclick', (e) => { if (modeMenage() && !(e.target.closest && e.target.closest('.m-coche'))) { e.preventDefault(); ouvrirHote(m); } });
  // au clavier, sélection ouverte : Espace coche, Entrée ouvre la fiche
  tr.addEventListener('keydown', (e) => { if (e.target === tr && e.key === ' ' && modeMenage()) { e.preventDefault(); e.stopImmediatePropagation(); cocherLigne(m, false); } }, true);
  rendreActivable(tr, () => ouvrirHote(m));
  if (modeMenage()) { if (cochable(m) && selectionMenage.has(m.ip)) tr.classList.add('m-choisie'); if (!cochable(m)) tr.classList.add('m-fige'); }
  // (03/11) une machine NON surveillée qui ne répond pas — un PC éteint le soir —
  // n'est pas une panne : un cercle gris, et le rouge reste aux surveillées
  // (05/11) une surveillée éteinte hors de ses heures de service aussi
  // (10/11) UNE MACHINE QUI NE RÉPOND PAS N'EST JAMAIS VERTE. Son alerte prise en
  // charge (ou en silence), le serveur la dit « sans alerte vive » : la ligne
  // affichait la coche verte « en ligne » dans la liste des injoignables (le
  // switch 10.10.91.237 de Prat-Maria). Elle est grise et barrée : « prise en
  // charge ». Pareil pendant les trois minutes de confirmation d'une panne.
  let et = (m.niveau && m.niveau !== 'ok') ? (m.niveau === 'critique' ? 'critique' : 'alerte')
           : (m.etat === 'injoignable' ? ((m.acquitte || m.silenceJusqua) ? 'pris' : (m.surveille && !m.horsService ? 'critique' : 'eteint'))
             : ((m.etat === 'ok' || m.niveau === 'ok') ? 'ok' : 'inconnu'));
  // (lot 167, 27/11, sa demande : « une icône différente pour critique ou injoignable ») une machine qui NE RÉPOND PLUS
  // — son alerte « injoignable » ouverte, ou surveillée pendant les minutes de confirmation — prend ⏻ dans l'octogone,
  // rouge ou orange selon la gravité ; « critique » (l'octogone ✕) reste à celle qui répond mais qu'une alerte grave touche.
  // Un PC non surveillé éteint qui porte une autre alerte garde la pastille de cette alerte.
  let grav = '';
  if (m.etat === 'injoignable' && (et === 'critique' || et === 'alerte')) {
    const alInj = alertesDeMachine(m.ip).find(a => a.type === 'injoignable' && !a.acquitte && !a.silence);
    const enConfirmation = et === 'critique' && !(m.niveau && m.niveau !== 'ok');
    if (alInj || enConfirmation) { grav = (et === 'critique') ? 'critique' : (alInj.gravite === 'critique' ? 'critique' : 'alerte'); et = 'injoignable'; }
  }
  const c0 = document.createElement('td'); c0.append(pastilleEtat(et, grav));
  // (lot 167, « quand on passe la souris qu'il dise pourquoi ») une bulle dit ce qu'a la machine : ses alertes, ou depuis
  // quand elle ne répond plus — l'info-bulle « Critique ou injoignable » ne le disait pas
  if (et === 'critique' || et === 'alerte' || et === 'injoignable' || et === 'pris') {
    c0.classList.add('m-etat-td'); c0._bulle = { m, et, grav };
    c0.firstChild.setAttribute('role', 'img');
    c0.firstChild.setAttribute('aria-label', ({ critique: 'Critique', alerte: 'En alerte', injoignable: 'Injoignable', pris: 'Injoignable, prise en charge' })[et]);
    installerBulleEtat();
  } else c0.title = ({ ok: 'En ligne', eteint: m.horsService ? 'Éteinte hors de ses heures de service' : 'Éteint ou absent (machine non surveillée)', inconnu: 'État inconnu' })[et] || '';
  // le ménage : une case à cocher devant l'état (le clic ne l'ouvre pas)
  // (lot 108) dans toute liste, bouton « Sélectionner » : seule une machine qui ne répond plus se coche (une machine en
  // ligne reviendrait au relevé suivant) ; Maj + clic coche ou décoche toute la plage depuis la case précédente
  if (modeMenage()) {
    const cb = document.createElement('input'); cb.type = 'checkbox'; cb.className = 'm-coche';
    const ok = cochable(m);
    cb.checked = ok && selectionMenage.has(m.ip); cb.disabled = !ok;
    cb.setAttribute('aria-label', 'Cocher ' + (m.nom || m.ip));
    if (!ok) cb.title = m.local ? 'Le poste de Phare ne s’oublie pas' : 'En ligne : elle reviendrait au prochain relevé de son sous-réseau';
    // la case elle-même : Maj + clic donne à toute la plage l'état de la case (cocher ou décocher)
    cb.onclick = (e) => {
      e.stopPropagation();
      const lignes = FENETRE_M.lignes, ici = lignes.findIndex(x => x.ip === m.ip);
      const a = ancreSelection ? lignes.findIndex(x => x.ip === ancreSelection) : -1;
      if (e.shiftKey && a >= 0 && ici >= 0 && a !== ici) {
        const [d, f] = a < ici ? [a, ici] : [ici, a];
        for (let i = d; i <= f; i++) { const x = lignes[i]; if (!cochable(x)) continue; if (cb.checked) selectionMenage.add(x.ip); else selectionMenage.delete(x.ip); }
        dessinerFenetreMachines(true);
      } else { if (cb.checked) selectionMenage.add(m.ip); else selectionMenage.delete(m.ip); tr.classList.toggle('m-choisie', cb.checked); }
      ancreSelection = m.ip; noteMenage = '';
      majBarreMenage();
    };
    cb.onkeydown = (e) => e.stopPropagation();
    const w = document.createElement('span'); w.className = 'm-etat-cel'; w.append(cb, ...c0.childNodes); c0.append(w);
  }
  const c1 = document.createElement('td'); c1.className = 'cidr'; c1.textContent = m.ip;
  // (lots 78 et 80) routeurs : l'adresse du VLAN 1, et dessous celles des autres réseaux du même routeur (Wi-Fi VLAN 22,
  // et pour le Siège utilisateur, administrateur, voix) avec leur VLAN. Une adresse qui ne répond pas est en rouge si
  // Phare l'a vue répondre dans la journée ; sinon (voix, jamais relevée) elle est estompée : c'est un angle mort, pas une panne.
  const P = FENETRE_M.paires;
  // (ADRIA) chez les serveurs, seuls ceux qui ont plusieurs adresses prennent les deux lignes
  if (P && (!P.principale || P.extras.has(m.ip))) {
    const unVlan = (ip, vlan, titre, etatX, suite) => {
      const l = document.createElement('div'); l.className = 'm-ip-l'; l.title = titre; if (etatX) l.dataset.etat = etatX;
      const a = document.createElement('span'); a.textContent = ip;
      const v = document.createElement('span'); v.className = 'm-ip-vlan'; v.textContent = vlan + (suite || '');
      l.append(a, v); return l;
    };
    const lst = P.extras.get(m.ip) || [];
    c1.textContent = ''; c1.classList.add('m-ip-deux'); tr.classList.add('m-deux');
    // (ADRIA) un serveur à plusieurs adresses : « adresse principale » en tête (le reste comme les routeurs du lot 270-271)
    const [libT, titreT] = P.principale ? [P.principale, 'Adresse principale du serveur — dessous, le même serveur vu par une autre carte ou adresse'] : libelleTeteRouteur(m, lst, null);
    c1.append(unVlan(m.ip, libT, titreT));
    for (const x of lst) {
      const r = x.rec, [etatX, suite, phrase0] = etatAdresseRouteur(r), phrase = P.objet ? phrase0.replace('du même routeur', 'du même ' + P.objet) : phrase0, titre = x.vlan + ' — ' + phrase;
      const l = unVlan(x.ip, x.vlan, titre, etatX, suite); l.classList.add('m-ip-x'); c1.append(l);
      // (lot 270) l'adresse réunie n'a plus de ligne à elle dans cet onglet : un clic dessus ouvre SA fiche
      if (r && !modeMenage()) { l.classList.add('m-ip-lien'); l.title = titre + ' — clic : sa fiche'; l.onclick = (e) => { e.stopPropagation(); ouvrirHote(r); }; }
    }
    const h = hauteurRouteur(lst.length + 1); if (h > 56) tr.style.height = h + 'px';
  }
  // le nom se coupe, l'étoile des surveillées reste visible au bout
  const c2 = document.createElement('td');
  const nm = document.createElement('span'); nm.className = 'm-nom';
  // le nom court en avant, le domaine (« .FMT.local ») estompé derrière
  const nomC = String(m.nom || ''), pt = /^\d+\.\d+\.\d+\.\d+$/.test(nomC) ? -1 : nomC.indexOf('.');
  const nt = document.createElement('span'); nt.className = 'm-nom-t'; nt.textContent = nomC ? (pt > 0 ? nomC.slice(0, pt) : nomC) : '—';
  if (pt > 0) { const dm = document.createElement('span'); dm.className = 'm-nom-d'; dm.textContent = nomC.slice(pt); nt.append(dm); }
  nm.append(nt);
  if (m.surveille) { const s = document.createElement('span'); s.className = 'etoile'; s.title = 'Surveillé en continu'; s.textContent = '★'; nm.append(s); }
  // (lot 196, « le petit logo du switch relié au routeur, à côté de son nom dans cette vue ») comme sur sa fiche et sa carte
  if (m.portsResume && m.portsResume.routeurPort) {
    const nP = String(m.portsResume.routeurPort), lib = 'Relié au routeur · ' + (/^\d+$/.test(nP) ? 'port ' + nP : nP);
    const r = document.createElement('span'); r.className = 'm-routeur'; r.title = lib; r.setAttribute('role', 'img'); r.setAttribute('aria-label', lib);
    r.append(picto('routeurs')); nm.append(r);
  }
  c2.append(nm); if (m.nom) c2.title = m.nom;
  const c3 = document.createElement('td'); c3.className = 'm-type'; c3.textContent = beau(m.type || ''); c3.title = c3.textContent;
  const c4 = document.createElement('td'); c4.textContent = m.site || '—'; if (m.site) c4.title = m.site;
  // (lot 95) dans la liste, le site est un lien : la vue du bâtiment, le switch en évidence
  // (lot 258, « je voudrais que tous les sites soient cliquables, comme certains le font ») pour toutes les machines, plus
  // seulement les switchs
  const plan = m.site ? planDeMachine(m) : null;
  if (plan) {
    const a = document.createElement('button'); a.type = 'button'; a.className = 'm-site-lien'; a.textContent = m.site;
    a.title = plan.dc ? m.site + ' : voir le datacenter ' + plan.nom : 'Voir le bâtiment : ' + m.site; c4.title = a.title;
    a.onclick = (e) => { e.stopPropagation(); voirBatiment(m, 'machines'); };
    c4.textContent = ''; c4.append(a);
  }
  // « à 14:32 » aujourd'hui, « le 20/10 à 14:57 » avant : une heure seule
  // faisait passer une machine muette depuis neuf jours pour vue ce matin
  const c6 = document.createElement('td'); c6.className = 'cidr';
  c6.textContent = m.dernierVu ? (horodateCourt(m.dernierVu).trim() || '—') : '—';
  if (m.dernierVu) c6.title = new Date(m.dernierVu).toLocaleString('fr-FR');
  // (lot 95) les cellules dans l'ordre des colonnes choisies : État, Adresse, Nom, Type, Site et Vu sont construites ci-dessus,
  // les autres (métriques, ports du switch, services…) par celluleColonne ; une colonne vide ferme la ligne
  const fixes = { etat: c0, ip: c1, nom: c2, type: c3, site: c4, vu: c6 };
  for (const k of cles) {
    const td = fixes[k] || celluleColonne(k, m);
    if (!fixes[k] && !td.title && !td.firstElementChild && td.textContent.length > 18) td.title = td.textContent;
    if (td.textContent === '—') td.classList.add('m-vide');
    tr.append(td);
  }
  const reste = document.createElement('td'); reste.className = 'td-reste'; reste.setAttribute('aria-hidden', 'true'); tr.append(reste);
  return tr;
}
function espaceurMachines(hauteur, nbCol) {
  const tr = document.createElement('tr'); tr.className = 'm-espace'; tr.setAttribute('aria-hidden', 'true');
  const td = document.createElement('td'); td.colSpan = nbCol; td.style.height = hauteur + 'px';
  tr.append(td); return tr;
}
// dessine les lignes de la fenêtre visible (et une marge de part et d'autre)
function dessinerFenetreMachines(forcer) {
  const tb = $('#mCorps'); if (!tb) return;
  const env = tb.closest('.tableau-enveloppe');
  const F = FENETRE_M, n = F.lignes.length;
  if (!n) return;
  const tete = $('#mEntete') ? $('#mEntete').offsetHeight : 0;
  const haut = env ? Math.max(0, env.scrollTop - tete) : 0, vue = env && env.clientHeight ? env.clientHeight : 600;
  // (lot 80) onglet des routeurs : des lignes de hauteurs différentes (une par adresse) — les cumuls de hauteur
  // remplacent le pas fixe ; ailleurs (F.cumul absent), tout est comme avant
  const C = F.cumul;
  const rang = (y) => { let a = 0, b = n; while (a < b) { const mi = (a + b) >> 1; if (C[mi + 1] <= y) a = mi + 1; else b = mi; } return a; };
  const premier = C ? Math.min(n - 1, rang(haut)) : Math.min(n - 1, Math.floor(haut / F.pas));
  const dernier = C ? Math.min(n, rang(haut + vue) + 1) : Math.min(n, Math.ceil((haut + vue) / F.pas));
  // déjà dessinées : un petit défilement ne coûte rien
  if (!forcer && premier >= F.debut && dernier <= F.fin) return;
  const debut = Math.max(0, premier - F.marge), fin = Math.min(n, dernier + F.marge);
  F.debut = debut; F.fin = fin;
  const nbCol = F.cols.length + 1, frag = document.createDocumentFragment();
  if (debut > 0) frag.append(espaceurMachines(C ? C[debut] : debut * F.pas, nbCol));
  for (let i = debut; i < fin; i++) frag.append(ligneMachine(F.lignes[i], F.cols, i));
  if (fin < n) frag.append(espaceurMachines(C ? C[n] - C[fin] : (n - fin) * F.pas, nbCol));
  tb.replaceChildren(frag);
  // le pas réel (bordures, zoom du navigateur) : mesuré une fois, puis redessiné
  const l = tb.querySelectorAll('tr.clic');
  if (!C && l.length > 2) {
    const pas = l[2].getBoundingClientRect().top - l[1].getBoundingClientRect().top;
    if (pas > 10 && Math.abs(pas - F.pas) > .5) { F.pas = pas; dessinerFenetreMachines(true); }
  }
}
{
  const env = $('#mCorps') ? $('#mCorps').closest('.tableau-enveloppe') : null;
  const suivre = () => {
    if (FENETRE_M.attente) return;
    FENETRE_M.attente = true;
    requestAnimationFrame(() => { FENETRE_M.attente = false; if (!$('#vueMachines').hidden) dessinerFenetreMachines(false); });
  };
  if (env) env.addEventListener('scroll', suivre, { passive: true });
  window.addEventListener('resize', suivre);
}
/* Filtres « Conformité des postes » et « Ménage » du menu d'état : les mêmes
   critères que la carte de l'accueil (calculée par le serveur), appliqués ici à
   l'inventaire pour en donner la liste. */
const TYPES_POSTES_CONF = new Set(['Poste Windows', 'Machine Windows', 'Appel malade']);
function bornesFiltres() {
  const j = (n) => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
  return { auj: j(0), six: j(180), il30j: Date.now() - 30 * 86400000, il7j: Date.now() - 7 * 86400000 };
}
function correspondFiltre(m, fe, b) {
  switch (fe) {
    case 'conf-bitlocker': return TYPES_POSTES_CONF.has(m.type) && !!m.glpi && (m.glpi.bitlocker === 'non' || m.glpi.bitlocker === 'partiel');
    case 'conf-support': return !!m.finSupport && m.finSupport < b.auj;
    case 'conf-bientot': return !!m.finSupport && m.finSupport >= b.auj && m.finSupport < b.six;
    case 'conf-clair': return (m.services || []).some(s => +s.port === 23 || +s.port === 5900);
    case 'conf-inventaire': { if (!m.glpi || !m.glpi.inventaire) return false; const t = Date.parse(String(m.glpi.inventaire).replace(' ', 'T')); return !isNaN(t) && t < b.il30j; }
    case 'absents': { if (m.etat === 'ok' || m.local) return false; const t = Date.parse(m.dernierVu || ''); return !isNaN(t) && t < b.il7j; }
    // l'onglet Sécurité (03/11) : logiciels à risque (GLPI), SMBv1, versions de l'infrastructure, FTP
    case 'sec-logiciels': return !!(m.glpi && m.glpi.logiciels && m.glpi.logiciels.some(l => l.g !== 'info'));
    case 'sec-smb1': return m.smb1 === 'oui';
    case 'sec-infra': return !!(m.versionInfra && m.versionInfra.gravite);
    case 'sec-ftp': return (m.services || []).some(s => +s.port === 21);
    // (lot 164) une communauté SNMP par défaut acceptée ; un agent NSClient++ de la branche 0.5
    // (lot 165) les imprimantes en « public » seul à part : réglage d'usine, comptées sans alerte
    case 'sec-snmpdef': { const l = snmpDefautDe(m); return l.length > 0 && !(m.type === 'Imprimante' && !l.includes('private')); }
    case 'sec-snmpimpr': { const l = snmpDefautDe(m); return m.type === 'Imprimante' && l.includes('public') && !l.includes('private'); }
    case 'sec-agent05': return !!agentAncienDe(m);
  }
  if (/^sec-l-/.test(fe || '')) { const id = fe.slice(6); return !!(m.glpi && m.glpi.logiciels && m.glpi.logiciels.some(l => l.r === id)); }
  // un avis du CERT-FR : les équipements qu'il touche (rec.failles, posé par le serveur)
  if (/^sec-a-/.test(fe || '')) { const ref = fe.slice(6); return (m.failles || []).some(f => f.ref === ref); }
  // un site du classement : ses machines exposées, et elles seules
  if (/^sec-site:/.test(fe || '')) return m.site === fe.slice(9) && raisonsExposition(m).length > 0;
  return true;
}
const filtreSpecial = (fe) => fe === 'absents' || /^(conf|sec)-/.test(fe || '');
/* Le ménage : on coche des machines absentes, on les oublie d'un coup. Rien
   d'automatique — c'est l'exploitant qui choisit (il avait refusé qu'un appareil
   UniFi absent soit oublié seul). Deux clics, comme « Oublier cette machine ». */
const selectionMenage = new Set();
let armeMenage = 0;
/* (lot 108, sa demande du 24/11 : « qu'on puisse sélectionner plusieurs équipements là-dessus pour oublier plusieurs appareils
   d'un coup ») La sélection n'existait que dans « Absents depuis plus de 7 jours » : les anciennes bornes Aerohive de Tigwen,
   remplacées le 19/11, n'y étaient pas encore. Le bouton « Sélectionner » l'ouvre dans toute liste (catégorie, recherche,
   filtre). Seule une machine qui ne répond plus se coche ; le poste de Phare jamais. */
let selectionActive = false;
// (lot 109) la dernière ligne touchée, par son adresse (pas son rang : la liste se rafraîchit et se retrie toute seule),
// d'où part une plage Maj + clic ; et une note brève (« répond encore : ne se coche pas »)
let ancreSelection = '', noteMenage = '', minuteurNote = 0;
const filtreAbsents = () => !!$('#mEtat') && $('#mEtat').value === 'absents';
const modeMenage = () => selectionActive || filtreAbsents();
const cochable = (m) => !!m && m.etat !== 'ok' && !m.local;
function basculerSelection(oui) {
  selectionActive = oui;
  const b = $('#mSelection');
  if (b) { b.setAttribute('aria-pressed', String(oui)); const lib = b.querySelector('.m-sel-lib') || b; lib.textContent = oui ? 'Terminer la sélection' : 'Sélectionner'; }
  if (!oui) { selectionMenage.clear(); ancreSelection = ''; noteMenage = ''; }
  rendreMachines();
}
if ($('#mSelection')) $('#mSelection').onclick = () => basculerSelection(!selectionActive);

/* (lot 167, 27/11, ses demandes : « dans le menu de sélection pour supprimer plusieurs équipements, pouvoir en sortir avec la
   touche Échap », puis « et tous les raccourcis clavier utiles ») Les raccourcis de la page : hors d'un champ de saisie et
   hors des dialogues, qui gardent leur propre Échap. « ? » en montre la liste. Aucun ne modifie rien d'un seul appui :
   « Suppr » arme « Oublier la sélection », un second appui confirme — comme le bouton. Les chiffres se lisent sur la
   touche (ev.code) : sur un clavier AZERTY, la rangée du haut donne « & é " … » sans Maj. */
const VUES_RACCOURCIS = ['ensemble', 'alertes', 'machines', 'securite', 'services', 'carte', 'releve'];
function saisieEnCours(cible) {
  if (!cible || !cible.closest) return false;
  if (cible.isContentEditable) return true;
  const t = cible.closest('input, textarea, select');
  if (!t) return false;
  return t.tagName !== 'INPUT' || !/^(checkbox|radio|button|submit|reset|range|color|file|image)$/i.test(t.type || 'text');
}
const surcoucheOuverte = () => !!document.querySelector('.dialogue:not([hidden]), .tele:not([hidden]), #ecranCnx:not([hidden]), .rch-voile:not([hidden])');
const vueVisible = (id) => { const v = document.getElementById(id); return !!v && !v.hidden; };
document.addEventListener('keydown', (ev) => {
  if (ev.defaultPrevented || ev.isComposing) return;
  const k = ev.key, mod = ev.ctrlKey || ev.metaKey;
  if (k === 'Escape') {
    if (vueVisible('aideRaccourcis')) { ev.preventDefault(); fermerAideRaccourcis(); return; }
    cacherBulleEtat();
    if (surcoucheOuverte() || vueVisible('siteDetail') || bullePortOuverte) return;   // chacun se ferme par son propre Échap
    if (saisieEnCours(ev.target)) { ev.target.blur(); return; }                    // d'abord quitter le champ : rien de tapé ne se perd
    if (vueVisible('vueMachines') && selectionActive) { ev.preventDefault(); basculerSelection(false); return; }
    if (vueVisible('vueMachines') && filtreAbsents() && selectionMenage.size) { ev.preventDefault(); selectionMenage.clear(); ancreSelection = ''; dessinerFenetreMachines(true); majBarreMenage(); return; }
    if (vueVisible('vueFiche')) { ev.preventDefault(); fermerFiche(); }
    return;
  }
  if (surcoucheOuverte() || saisieEnCours(ev.target) || ev.altKey) return;
  if (k === '?' && !mod) { ev.preventDefault(); ouvrirAideRaccourcis(); return; }
  if (vueVisible('vueMachines') && modeMenage()) {
    if (mod && (k === 'a' || k === 'A')) { ev.preventDefault(); const b = document.querySelector('#mMenage .lien-txt'); if (b && !b.disabled) b.click(); return; }
    if (k === 'Delete' && !mod) { const ob = document.querySelector('#mMenage .mm-oublier'); if (ob && !ob.disabled) { ev.preventDefault(); ob.click(); } return; }
  }
  if (mod) return;
  const ch = /^(?:Digit|Numpad)([1-7])$/.exec(ev.code || '');
  if (ch) { const b = document.querySelector('[data-vue="' + VUES_RACCOURCIS[+ch[1] - 1] + '"]'); if (b) { ev.preventDefault(); b.click(); } return; }
  if (vueVisible('vueFiche') && !ev.shiftKey) {
    if (k === 'r' || k === 'R') { ev.preventDefault(); allerAuChamp('sdNomManuel'); return; }
    if (k === 's' || k === 'S') { ev.preventDefault(); allerAuChamp('sdSilence'); }
  }
}, true);   // en capture : il voit encore ouverts le tiroir d'un site, une bulle, un dialogue — que leur propre Échap ferme ensuite
let aideRaccourcisAvant = null;
function ouvrirAideRaccourcis() {
  let d = document.getElementById('aideRaccourcis');
  if (!d) {
    d = elt('div', 'dialogue aide-raccourcis'); d.id = 'aideRaccourcis'; d.hidden = true;
    d.setAttribute('role', 'dialog'); d.setAttribute('aria-modal', 'true'); d.setAttribute('aria-labelledby', 'aideRaccTitre');
    const tete = elt('header', 'dl-tete'); const h = elt('h2', null, 'Raccourcis clavier'); h.id = 'aideRaccTitre';
    const x = elt('button', 'bouton-ic', '✕'); x.type = 'button'; x.setAttribute('aria-label', 'Fermer'); x.onclick = fermerAideRaccourcis;
    tete.append(h, x);
    const corps = elt('div', 'dl-corps ar-corps');
    const GROUPES = [
      ['Partout', [[['Ctrl', 'K'], 'Rechercher une machine, une adresse, un site'], [['/'], 'Rechercher, hors d’un champ'],
        [['1', '…', '7'], 'Vue d’ensemble, Alertes, Machines, Sécurité, Services en ligne, Carte, Relevé'],
        [['Échap'], 'Fermer ce qui est ouvert : bulle, dialogue, sélection, fiche'], [['?'], 'Cette aide']]],
      ['Listes de machines', [[['Ctrl', 'clic'], 'Cocher une machine (ouvre la sélection)'], [['Maj', 'clic'], 'Cocher toute une plage'],
        [['Ctrl', 'A'], 'En sélection : cocher celles qui ne répondent plus'], [['Suppr'], 'En sélection : oublier les cochées — un 2e appui confirme'],
        [['Échap'], 'Terminer la sélection']]],
      ['Fiche d’une machine', [[['R'], 'Renommer : va au champ Nom'], [['S'], 'Mettre en silence : va au champ Silence'],
        [['Entrée'], 'Dans un champ : enregistrer'], [['Échap'], 'Quitter le champ, puis revenir à la liste']]],
      ['Mode télé', [[['←', 'ou', '→'], 'Écran précédent, suivant'], [['Espace'], 'Pause'], [['H'], 'Rouvrir la fenêtre des serveurs hors service'], [['Échap'], 'Quitter le mode télé']]],
    ];
    for (const [titre, lignes] of GROUPES) {
      corps.append(elt('h3', 'ar-titre', titre));
      const dl = elt('dl', 'ar-liste');
      for (const [touches, quoi] of lignes) {
        const dt = elt('dt');
        // « … » et « ou » s'écrivent entre les touches ; sinon, « + » : à presser ensemble
        const mot = (t) => t === '…' || t === 'ou';
        touches.forEach((t, i) => { if (i && !mot(t) && !mot(touches[i - 1])) dt.append(document.createTextNode(' + ')); dt.append(mot(t) ? document.createTextNode(' ' + t + ' ') : elt('kbd', null, t)); });
        dl.append(dt, elt('dd', null, quoi));
      }
      corps.append(dl);
    }
    d.append(tete, corps);
    document.body.append(d);
    // Tab reste dans l'aide ; un clic sur le voile la ferme
    d.addEventListener('keydown', (ev) => { if (ev.key === 'Tab') { ev.preventDefault(); x.focus(); } });
    const voile = $('#voile'); if (voile) voile.addEventListener('click', () => { if (!d.hidden) fermerAideRaccourcis(); });
  }
  if (!d.hidden) return;
  aideRaccourcisAvant = document.activeElement;
  if ($('#voile')) $('#voile').hidden = false;
  d.hidden = false;
  setTimeout(() => { d.classList.add('ouvert'); if ($('#voile')) $('#voile').classList.add('ouvert'); d.querySelector('.bouton-ic').focus(); }, 10);
}
function fermerAideRaccourcis() {
  const d = document.getElementById('aideRaccourcis'); if (!d || d.hidden) return;
  d.classList.remove('ouvert'); d.hidden = true;
  if ($('#voile')) { $('#voile').classList.remove('ouvert'); $('#voile').hidden = true; }
  if (aideRaccourcisAvant && aideRaccourcisAvant.focus) aideRaccourcisAvant.focus({ preventScroll: true });
}
function annoncerMenage(texte) {
  noteMenage = texte; majBarreMenage();
  clearTimeout(minuteurNote); minuteurNote = setTimeout(() => { noteMenage = ''; majBarreMenage(); }, 6000);
}
/* (lot 109) Un clic sur une ligne : Ctrl + clic coche ou décoche (et ouvre la sélection s'il le faut), Maj + clic coche toute la
   plage depuis la dernière ligne touchée, et, sélection ouverte, un clic simple n'importe où coche ou décoche. Hors sélection, un
   clic simple ouvre la fiche, comme avant. La case garde son propre geste (Maj + clic sur une case : la plage prend son état). */
function clicLigneMachine(e, m) {
  if (e.button !== 0) return;
  if (e.target && e.target.closest && e.target.closest('.m-coche')) return;
  const mod = e.ctrlKey || e.metaKey, maj = e.shiftKey;
  if (!modeMenage() && !mod && !maj) return;
  e.preventDefault(); e.stopImmediatePropagation();
  if (!modeMenage()) basculerSelection(true);
  cocherLigne(m, maj);
}
function cocherLigne(m, plage) {
  if (!cochable(m)) {
    const nom = m.nom ? String(m.nom).split('.')[0] : (m.nomAdressage || m.ip);
    annoncerMenage(m.local ? 'Le poste de Phare ne s’oublie pas.' : '« ' + nom + ' » répond encore : elle ne se coche pas (elle reviendrait au prochain relevé).');
    return;
  }
  const lignes = FENETRE_M.lignes, ici = lignes.findIndex(x => x.ip === m.ip);
  const a = ancreSelection ? lignes.findIndex(x => x.ip === ancreSelection) : -1;
  if (plage && a >= 0 && ici >= 0) {
    const [d, f] = a < ici ? [a, ici] : [ici, a];
    for (let i = d; i <= f; i++) if (cochable(lignes[i])) selectionMenage.add(lignes[i].ip);
  } else if (selectionMenage.has(m.ip)) selectionMenage.delete(m.ip);
  else selectionMenage.add(m.ip);
  ancreSelection = m.ip; noteMenage = '';
  dessinerFenetreMachines(true); majBarreMenage();
}
function majBarreMenage() {
  const bar = $('#mMenage'); if (!bar) return;
  bar.hidden = !modeMenage();
  const tbl = document.querySelector('.tableau-machines'); if (tbl) tbl.classList.toggle('m-en-selection', !bar.hidden);
  if (bar.hidden) { selectionMenage.clear(); ancreSelection = ''; noteMenage = ''; return; }
  const lignes = FENETRE_M.lignes, cochables = lignes.filter(cochable);
  const dansListe = new Set(cochables.map(m => m.ip));
  for (const ip of [...selectionMenage]) if (!dansListe.has(ip)) selectionMenage.delete(ip);
  bar.textContent = '';
  const t = document.createElement('span'); t.className = 'mm-compte';
  const n = selectionMenage.size, pl = (k, s) => k + ' ' + s + (k > 1 ? 's' : '');
  t.textContent = (filtreAbsents() ? pl(lignes.length, 'absente') + ' depuis plus de 7 jours'
    : pl(cochables.length, 'machine') + ' qui ne ' + (cochables.length > 1 ? 'répondent' : 'répond') + ' plus, sur ' + lignes.length + ' affichée' + (lignes.length > 1 ? 's' : '')) + ' · ' + pl(n, 'cochée');
  const tout = document.createElement('button'); tout.type = 'button'; tout.className = 'lien-txt';
  tout.textContent = filtreAbsents() ? 'Tout cocher' : 'Cocher celles qui ne répondent plus (' + cochables.length + ')';
  tout.disabled = !cochables.length;
  tout.onclick = () => { for (const ip of dansListe) selectionMenage.add(ip); dessinerFenetreMachines(true); majBarreMenage(); };
  const rien = document.createElement('button'); rien.type = 'button'; rien.className = 'lien-txt'; rien.textContent = 'Tout décocher';
  rien.disabled = !n;
  rien.onclick = () => { selectionMenage.clear(); ancreSelection = ''; dessinerFenetreMachines(true); majBarreMenage(); };
  const ob = document.createElement('button'); ob.type = 'button'; ob.className = 'bouton-oublier mm-oublier';
  ob.disabled = !selectionMenage.size;
  ob.textContent = 'Oublier la sélection (' + selectionMenage.size + ')';
  ob.onclick = () => {
    if (!armeMenage) {
      ob.classList.add('arme'); ob.textContent = 'Confirmer : oublier ' + selectionMenage.size + ' machine' + (selectionMenage.size > 1 ? 's' : '') + ' ?';
      armeMenage = setTimeout(() => { armeMenage = 0; majBarreMenage(); }, 4000);
      return;
    }
    clearTimeout(armeMenage); armeMenage = 0;
    const ips = [...selectionMenage];
    ob.disabled = true; ob.textContent = 'Retrait en cours…';
    envoyerCommande({ type: 'oublier-lot', ips }).then(ok => {
      if (ok) {
        const parti = new Set(ips);
        for (const ip of ips) { oubliesIci.set(ip, Date.now()); retouches.delete(ip); }
        machinesCache = machinesCache.filter(x => !parti.has(x.ip));
        selectionMenage.clear(); empreintes['machines'] = null; rendreMachines();
      } else majBarreMenage();
    });
  };
  // (lot 109) les gestes, en une ligne discrète ; et la note du moment (une machine en ligne qu'on a voulu cocher)
  const aide = document.createElement('span'); aide.className = 'mm-aide';
  aide.textContent = 'Clic : cocher · Maj + clic : une plage · double-clic : la fiche · Ctrl + A : tout cocher · Suppr : oublier · Échap : terminer';
  bar.append(t, tout, rien, aide, ob);
  if (noteMenage) { const nt = document.createElement('span'); nt.className = 'mm-note'; nt.setAttribute('role', 'status'); nt.textContent = noteMenage; bar.append(nt); }
}
/* (lot 277) Une cellule de CSV : entre guillemets si besoin, et jamais une FORMULE pour Excel — une cellule qui commence
   par = + - @ (ou une tabulation, un retour) reçoit une apostrophe en tête ; essai du 11/12 : une machine nommée « =1+1 »
   s'affichait « 2 ». Les noms, descriptions et titres viennent des appareils eux-mêmes. Un simple nombre (« -1 ») reste un
   nombre. Servie aussi aux exports de Sécurité (securite.js). */
function celluleCsv(v) {
  let s = String(v == null ? '' : v);
  if (/^[=+\-@\t\r]/.test(s) && !/^[+-]?\d+([.,]\d+)?$/.test(s)) s = "'" + s;
  return /[;"\r\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s;
}
/* Export de la liste affichée (un filtre, une recherche, une catégorie) : de quoi
   planifier — chiffrement, remplacement des postes hors support… Sans filtre,
   c'est l'export complet du serveur. */
function exporterMachinesCsv(liste) {
  const BL = { oui: 'chiffré', non: 'non chiffré', partiel: 'partiel' };
  const extras = FENETRE_M.paires ? FENETRE_M.paires.extras : null;   // (lots 78 et 80) l'onglet des routeurs : leurs autres adresses en plus
  const col = [['Adresse', m => m.ip], ...(extras ? [['Autres adresses du ' + ((FENETRE_M.paires && FENETRE_M.paires.objet) || 'routeur'), m => (extras.get(m.ip) || []).map(x => x.ip + ' (' + x.vlan + ')').join(' ; ')]] : []), ['Nom', m => m.nom || ''], ['Type', m => beau(m.type || '')], ['Site', m => m.site || ''],
    ['État', m => m.etat === 'ok' ? 'en ligne' : (m.etat || '')], ['Dernière réponse', m => m.dernierVu ? new Date(m.dernierVu).toLocaleString('fr-FR') : ''],
    ['Système', m => m.systeme || m.systemeSmb || ''], ['Fin des correctifs', m => m.finSupport ? dateFr(m.finSupport) : ''],
    ['BitLocker', m => (m.glpi && BL[m.glpi.bitlocker]) || ''], ['Modèle', m => m.glpi ? [m.glpi.fabricant, m.glpi.modele].filter(Boolean).join(' ') : ''],
    ['N° de série', m => (m.glpi && m.glpi.serie) || ''], ['Inventaire GLPI', m => (m.glpi && m.glpi.inventaire) || ''], ['Utilisateur (inventaire GLPI)', m => (m.glpi && m.glpi.utilisateur) || ''],
    ['Fabricant de la carte', m => m.fabricant || ''], ['Équipement précis', m => (m.identite && m.identite.produit) || ''], ['Services', m => (m.services || []).map(s => s.nom || s.port).join(', ')]];
  const esc = celluleCsv;   // (lot 277) jamais une formule pour Excel
  const texte = [col.map(c => c[0]).join(';')].concat(liste.map(m => col.map(c => esc(c[1](m))).join(';'))).join('\r\n');
  // marque d'ordre des octets : Excel lit alors les accents en UTF-8
  const blob = new Blob([String.fromCharCode(0xFEFF) + texte], { type: 'text/csv;charset=utf-8' });
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob);
  a.download = 'phare-machines-' + (($('#mEtat') && $('#mEtat').value) || familleActive) + '-' + new Date().toISOString().slice(0, 10) + '.csv';
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 3000);
}
if ($('#mExport')) $('#mExport').addEventListener('click', (ev) => {
  const filtre = ($('#mEtat') && $('#mEtat').value) || ($('#mFiltre') && $('#mFiltre').value.trim()) || familleActive !== 'tous' || ($('#mServeurs') && $('#mServeurs').checked);
  if (!filtre) return;
  ev.preventDefault();
  exporterMachinesCsv(FENETRE_M.lignes);
});
/* La catégorie affichée en quelques chiffres (03/11) : chacun pose le filtre
   qu'il résume, un second clic l'enlève. Pour les PC, la conformité et les
   logiciels à risque ; partout, SMBv1 s'il y en a. */
function rendreResumeMachines(fe, fs) {
  const box = $('#mResume'); if (!box) return;
  box.textContent = '';
  // (lot 78) routeurs : les chiffres sont ceux des lignes de la liste (l'adresse Wi-Fi est réunie à son routeur)
  const cachees = familleActive === 'routeurs' ? pairesRouteurs().cachees : familleActive === 'serveurs' ? pairesServeurs().cachees : null;
  const base = familleActive === 'tous' ? machinesCache : machinesCache.filter(m => familleDe(m.type) === familleActive && !(cachees && cachees.has(m.ip)));
  if (!base.length) return;
  const b = bornesFiltres();
  const compte = (f) => { let n = 0; for (const m of base) if (f(m)) n++; return n; };
  const nInjS = compte(m => m.etat === 'injoignable' && m.surveille && !m.horsService);
  const tuiles = [
    { n: compte(m => m.etat === 'ok'), l: 'en ligne', niv: 'ok', f: 'ok' },
    { n: compte(m => m.etat === 'injoignable'), l: 'injoignables', niv: nInjS ? 'critique' : 'neutre', f: 'injoignable',
      s: nInjS ? 'dont ' + nInjS + ' surveillée' + (nInjS > 1 ? 's' : '') : (familleActive === 'postes' ? 'éteints, le plus souvent' : '') },
    { n: compte(m => m.niveau && m.niveau !== 'ok'), l: 'en alerte', niv: 'alerte', f: 'alerte', masquerSiVide: true },
    { n: compte(m => m.surveille), l: 'surveillées', niv: 'neutre', surv: true, masquerSiVide: true }
  ];
  if (familleActive === 'postes' || familleActive === 'tous') {
    tuiles.push({ n: compte(m => correspondFiltre(m, 'conf-bitlocker', b)), l: 'sans BitLocker', niv: 'alerte', f: 'conf-bitlocker', masquerSiVide: true, g: 'À corriger' });
    tuiles.push({ n: compte(m => correspondFiltre(m, 'conf-support', b)), l: 'sans correctifs', niv: 'critique', f: 'conf-support', masquerSiVide: true, g: 'À corriger' });
    tuiles.push({ n: compte(m => correspondFiltre(m, 'sec-logiciels', b)), l: 'logiciel à risque', niv: 'alerte', f: 'sec-logiciels', masquerSiVide: true, g: 'À corriger' });
  }
  tuiles.push({ n: compte(m => m.smb1 === 'oui'), l: 'SMBv1 accepté', niv: 'critique', f: 'sec-smb1', masquerSiVide: true, g: 'À corriger' });
  // (12/11) des pastilles sur une ligne, en deux groupes : l'état, puis ce qui est à corriger
  let groupe = null, bloc = null;
  for (const t of tuiles) {
    if (t.masquerSiVide && !t.n) continue;
    const g = t.g || 'État';
    if (g !== groupe) { groupe = g; bloc = document.createElement('span'); bloc.className = 'm-res-bloc'; const et = document.createElement('span'); et.className = 'm-res-groupe'; et.textContent = g; bloc.append(et); box.append(bloc); }
    const actif = t.surv ? fs : (fe === t.f);
    const bt = document.createElement('button'); bt.type = 'button'; bt.className = 'm-res'; bt.dataset.niveau = t.niv;
    bt.setAttribute('aria-pressed', String(!!actif));
    bt.title = actif ? 'Retirer ce filtre' : 'N’afficher que ces machines';
    const n = document.createElement('strong'); n.textContent = fmtNb(t.n);
    const l = document.createElement('span'); l.className = 'm-res-l'; l.textContent = t.l;
    bt.append(n, l);
    if (t.s) { const s = document.createElement('span'); s.className = 'm-res-s'; s.textContent = t.s; bt.append(s); }
    bt.onclick = () => {
      if (t.surv) { const c = $('#mServeurs'); if (c) c.checked = !c.checked; }
      else { const sel = $('#mEtat'); if (sel) sel.value = actif ? '' : t.f; }
      rendreMachines();
    };
    bloc.append(bt);
  }
}
// le tableau prend la hauteur de l'écran : plus de vide sous la liste (03/11)
function ajusterHauteurMachines() {
  const env = $('#mCorps') ? $('#mCorps').closest('.tableau-enveloppe') : null;
  if (!env || $('#vueMachines').hidden) return;
  const haut = env.getBoundingClientRect().top + window.scrollY;
  const barre = document.querySelector('.rail .vues');
  const bas = barre && getComputedStyle(barre).position === 'fixed' ? barre.offsetHeight : 0;
  const h = Math.max(300, Math.floor(window.innerHeight - haut - bas - 52)) + 'px';
  if (env.style.maxHeight !== h) env.style.maxHeight = h;
}
window.addEventListener('resize', () => { if (!$('#vueMachines').hidden) ajusterHauteurMachines(); });
function rendreMachines() {
  // onglet caché (plan d'un site, alertes, fiche ouverte) : rien à construire —
  // et l'empreinte n'est pas consommée, le rendu se fera à l'affichage
  if ($('#vueMachines').hidden) return;
  const q = ($('#mFiltre').value || '').toLowerCase().trim();
  const fe = $('#mEtat').value, fs = $('#mServeurs').checked;
  // (lot 95) les colonnes : celles que Phare choisit pour cette catégorie, ou celles que l'exploitant a retenues pour elle
  // (colonnes.js : choisir, ordonner, redimensionner ; mémorisé sur ce poste). « État » toujours en tête, « Nom » qui reste ;
  // dans les routeurs, « Adresse » aussi (elle porte leurs VLAN).
  const filtreCols = colonnesFiltre(fe);
  const defaut = ['etat', 'ip', 'nom', 'type', 'site', ...(filtreCols || colonnesFamille(familleActive)), 'vu'];
  if (fe === 'nouveaux') defaut.splice(defaut.length - 1, 0, 'apparu');   // « Apparus en 7 jours » : la date où chacune est apparue
  const verrous = ['nom'].concat(familleActive === 'routeurs' ? ['ip'] : []);
  const vueCols = filtreCols ? 'fe:' + String(fe).replace(/^(sec-l|sec-a|sec-site)[-:].*$/, '$1') : 'f:' + familleActive + (fe === 'nouveaux' ? '+nouveaux' : '');
  const CM = window.ColonnesM ? ColonnesM.resoudre(vueCols, defaut, verrous, libelleVueMachines(fe)) : { cles: defaut };
  const cles = CM.cles;
  // Un tri retenu sur une colonne absente de cette catégorie (la mémoire d'un
  // switch…, ou une colonne qu'on a retirée) : on trie par adresse, sans oublier
  // le choix — il revient avec la colonne.
  // « Apparus en 7 jours » : du plus récent au plus ancien — jusqu'à ce qu'on
  // clique un intitulé pour trier autrement
  const depuisN = Date.now() - 7 * 86400000;
  const tri = (fe === 'nouveaux' && triApparition) ? { cle: 'apparu', sens: 'desc' }
    : cles.includes(triMachines.cle) ? triMachines : { cle: 'ip', sens: 'asc' };
  // Le tableau peut compter plus de mille lignes : le reconstruire toutes les
  // trois secondes rendait le défilement impossible. L'empreinte combine la
  // version de l'inventaire (le serveur ne l'incrémente que sur vrai
  // changement), les filtres et le tri — pas besoin de parcourir les données.
  // (lot 108) la sélection ouverte ou fermée change la colonne d'état (les cases) : elle entre dans l'empreinte
  if (!aChange('machines', [versionMachines, q, fe, fs, familleActive, machinesCache.length, tri.cle, tri.sens, cles.join(','), selectionActive ? 'sel' : ''].join('|'))) return;
  // (lot 78) les routeurs : l'adresse du Wi-Fi (VLAN 22) se lit sous celle du VLAN 1, sur la même ligne
  const P = familleActive === 'routeurs' ? pairesRouteurs() : familleActive === 'serveurs' ? pairesServeurs() : null;   // (ADRIA) les serveurs aussi
  FENETRE_M.paires = P;
  rendreResumeMachines(fe, fs);
  ajusterHauteurMachines();
  const bornes = bornesFiltres();
  // (lot 80) le filtre d'état et la recherche en deux temps : l'état se juge sur la ligne (l'adresse du VLAN 1), la
  // recherche aussi sur les autres adresses du même routeur (chercher 10.10.148.150 retrouve la ligne d'ATV)
  const passeEtat = (m) => {
    if (fe === 'alerte') { if (!m.niveau || m.niveau === 'ok') return false; }
    else if (fe === 'nouveaux') { const t = Date.parse(m.premierVu || ''); if (isNaN(t) || t < depuisN || m.local) return false; }
    else if (filtreSpecial(fe)) { if (!correspondFiltre(m, fe, bornes)) return false; }
    else if (fe && (m.etat || 'inconnu') !== fe) return false;
    if (fs && !m.surveille) return false;
    return true;
  };
  // « unifi » et le modèle trouvent les appareils du contrôleur
  // (une ancienne adresse d'un portable, le n° de série ou le modèle GLPI le retrouvent aussi)
  const passeTexte = (m) => {
    if (!q) return true;
    const foin = [m.ip, m.nom, m.type, m.site].join(' ').toLowerCase() + ' ' + (m.services || []).map(s => s.nom || s.port).join(' ').toLowerCase() + (m.unifi ? ' unifi ' + String(m.unifi.modele || '').toLowerCase() : '') + (m.anciennesAdresses || []).map(a => ' ' + a.ip).join('') + (m.glpi ? ' ' + [m.glpi.serie, m.glpi.modele].join(' ').toLowerCase() : '') + (m.identite ? ' ' + String(m.identite.produit || '').toLowerCase() : '') + (m.noteAdressage ? ' ' + String(m.noteAdressage).toLowerCase() : '') + (m.nomAdressage ? ' ' + String(m.nomAdressage).toLowerCase() : '');
    return foin.includes(q);
  };
  const lignes = trierMachines(machinesCache.filter(m => {
    if (familleActive !== 'tous' && familleDe(m.type) !== familleActive) return false;
    if (P && P.cachees.has(m.ip)) return false;   // une adresse du même routeur, réunie à sa ligne
    if (!passeEtat(m)) return false;
    if (passeTexte(m)) return true;
    // la recherche porte aussi sur les autres adresses du routeur (ip, VLAN, nom de leur fiche)
    return !!(P && (P.extras.get(m.ip) || []).some(x => (x.rec && passeTexte(x.rec)) || (q && (x.ip + ' ' + x.vlan).toLowerCase().includes(q))));
  }), tri);
  // (lot 80) les hauteurs de lignes de l'onglet des routeurs, cumulées : le tableau fenêtré en a besoin
  FENETRE_M.cumul = null;
  if (P) { const C = [0]; for (const m of lignes) C.push(C[C.length - 1] + hauteurRouteur((P.extras.get(m.ip) || []).length + 1)); FENETRE_M.cumul = C; }
  // on retient la position de défilement : la reconstruction du tableau la
  // remettait à zéro, rendant la liste impossible à parcourir
  const env = $('#mCorps') ? $('#mCorps').closest('.tableau-enveloppe') : null;
  const defilement = env ? env.scrollTop : 0;
  const defilementPage = window.scrollY;
  // en-tête adapté à la catégorie affichée ; chaque intitulé est un bouton de tri
  const ent = $('#mEntete');
  if (ent) {
    const a = document.activeElement;
    const focusTri = (a && a.classList && a.classList.contains('th-tri')) ? a.dataset.cle : null;
    ent.textContent = '';
    const ajouterTh = (cle, lib) => {
      const th = document.createElement('th'); th.scope = 'col'; th.dataset.cle = cle;
      const b = document.createElement('button'); b.type = 'button'; b.className = 'th-tri'; b.dataset.cle = cle;
      const t = document.createElement('span'); t.textContent = lib;
      const s = document.createElement('span'); s.className = 'th-sens'; s.setAttribute('aria-hidden', 'true');
      if (tri.cle === cle) {
        th.setAttribute('aria-sort', tri.sens === 'asc' ? 'ascending' : 'descending');
        b.classList.add('actif');
        s.textContent = tri.sens === 'asc' ? '▲' : '▼';
        b.title = 'Trié par ' + lib.toLowerCase() + (tri.sens === 'asc' ? ', ordre croissant' : ', ordre décroissant') + ' — cliquer pour inverser';
      } else {
        s.textContent = '↕';
        b.title = 'Trier par ' + lib.toLowerCase();
      }
      b.onclick = () => changerTriMachines(cle);
      b.append(t, s); th.append(b);
      // (lot 95) la poignée du bord droit : glisser pour changer la largeur, double-clic pour l'ajuster au contenu (colonnes.js)
      if (cle !== 'etat') {
        const g = document.createElement('span'); g.className = 'th-grip'; g.setAttribute('aria-hidden', 'true');
        g.title = 'Glisser pour changer la largeur · double-clic : ajuster au contenu'; th.append(g);
      }
      ent.append(th);
      if (focusTri === cle) b.focus({ preventScroll: true });
    };
    for (const k of cles) ajouterTh(k, titreColonneM(k));
    const resteTh = document.createElement('th'); resteTh.className = 'th-reste'; resteTh.setAttribute('aria-hidden', 'true'); ent.append(resteTh);
  }
  // largeurs fixes : la mise en page ne dépend plus du contenu des lignes
  const tb = $('#mCorps'), table = tb.closest('table');
  let cg = table.querySelector('colgroup');
  if (!cg) { cg = document.createElement('colgroup'); table.prepend(cg); }
  cg.textContent = '';
  // (lot 95) une <col> par colonne, et une de plus qui prend le reste ; leurs largeurs : appliquerLargeursMachines. Le nom et le
  // site, sans largeur fixe, prennent ce qui reste : avec les quatre colonnes des PC, plus rien sur un écran de portable
  // (« N », « Si ») — ils gardent de quoi se lire (SOUPLES_MIN) ; au-delà, le tableau défile de côté.
  for (let i = 0; i <= cles.length; i++) cg.append(document.createElement('col'));
  table.setAttribute('aria-rowcount', String(lignes.length + 1));
  FENETRE_M.lignes = lignes; FENETRE_M.cols = cles;
  appliquerLargeursMachines();
  if (!lignes.length) {
    // état vide : dire pourquoi, et proposer la sortie
    tb.textContent = '';
    const tr = document.createElement('tr'); tr.className = 'ligne-vide';
    const td = document.createElement('td'); td.colSpan = cles.length + 1;
    if (machinesCache.length) {
      td.append(document.createTextNode('Aucune machine ne correspond à ces filtres. '));
      const b = document.createElement('button'); b.type = 'button'; b.className = 'lien-txt'; b.textContent = 'Effacer les filtres';
      b.onclick = viderFiltresMachines;
      td.append(b);
    } else {
      td.textContent = 'Aucune machine encore : elles apparaissent au fil des relevés réseau.';
    }
    tr.append(td); tb.append(tr);
  } else {
    dessinerFenetreMachines(true);
  }
  $('#machinesCompte').textContent = `(${lignes.length}${lignes.length !== machinesCache.length ? ' / ' + machinesCache.length : ''})`;
  if (!machinesCache.length) $('#mInfo').textContent = 'Aucune machine encore. Lancez un relevé réseau (onglet Relevé, ou clic sur un site de la carte).';
  // (la phrase d'attente n'a plus rien à dire une fois la liste remplie)
  else if (/au fil des relevés/.test($('#mInfo').textContent)) $('#mInfo').textContent = '';
  if (env && env.scrollTop !== defilement) { env.scrollTop = defilement; dessinerFenetreMachines(true); }
  if (window.scrollY !== defilementPage) window.scrollTo(0, defilementPage);
  majBarreMenage();
}
// choisir « Apparus en… » remet la liste dans l'ordre d'apparition (avant le rendu)
if ($('#mEtat')) $('#mEtat').addEventListener('change', () => { if ($('#mEtat').value === 'nouveaux') triApparition = true; });
['mFiltre', 'mEtat', 'mServeurs'].forEach(id => { const el = $('#' + id); if (el) el.addEventListener(id === 'mFiltre' ? 'input' : 'change', rendreMachines); });

/* ---- vue Alertes (unifiées : machines + infra), avec RAISON ---- */
/* Au-delà d'un jour, la DATE (« depuis le 03/11 ») : « 1 j » arrondi vers le bas
   valait aussi 46 h, et une alerte ouverte depuis l'avant-veille semblait
   revenir chaque matin (05/11). */
const DUREE = (iso) => { const s = (Date.now() - new Date(iso)) / 1000; if (s >= 86400) return 'le ' + new Date(iso).toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }); if (s >= 3600) return Math.floor(s / 3600) + ' h'; if (s >= 60) return Math.floor(s / 60) + ' min'; return "à l'instant"; };
let alertesCache = [];
/* ---- acquittement d'une alerte, comme dans Centreon ----
   Acquitter ne corrige rien et ne masque rien : l'alerte reste suivie et
   listée, mais elle cesse de peser sur l'état général parce que quelqu'un
   l'a prise en charge. Le nom de l'opérateur est retenu sur ce poste pour
   ne pas avoir à le ressaisir à chaque fois. */
/* « à 14:32 » le jour même, « le 03/10 à 14:32 » au-delà : une durée relative
   donnerait « il y a à l'instant », qui ne veut rien dire. */
function horodateCourt(iso) {
  if (!iso) return '';
  const d = new Date(iso);
  if (isNaN(d)) return '';
  const h = d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
  const memeJour = d.toDateString() === new Date().toDateString();
  return memeJour ? ' à ' + h : ' le ' + d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' à ' + h;
}
function operateurMemorise() {
  try { return localStorage.getItem('phare.operateur') || ''; } catch { return ''; }
}
function retenirOperateur(v) {
  try { localStorage.setItem('phare.operateur', v); } catch { /* navigation privée : tant pis */ }
}
/* Un acquittement envoyé mais pas encore pris en compte par le collecteur est
   RÉAPPLIQUÉ sur chaque état reçu, jusqu'à ce que le serveur le confirme.
   Sans cela, le badge apparaissait, disparaissait au rafraîchissement suivant,
   puis revenait — on avait l'impression que rien ne se passait. */
const acqEnAttente = new Map();   // id -> { valeur: objet|null, echeance }
function fusionnerAcquittements(liste) {
  if (!acqEnAttente.size) return liste;
  const t = Date.now();
  for (const a of liste) {
    const p = acqEnAttente.get(a.id);
    if (!p) continue;
    const confirme = (p.valeur === null) ? !a.acquitte : !!a.acquitte;
    if (confirme || t > p.echeance) { acqEnAttente.delete(a.id); continue; }
    if (p.valeur === null) delete a.acquitte; else a.acquitte = p.valeur;
  }
  return liste;
}
// retour visuel immédiat, sans attendre le prochain cycle du collecteur
function appliquerAcquittement(a, v) {
  if (v) a.acquitte = v; else delete a.acquitte;
  acqEnAttente.set(a.id, { valeur: v || null, echeance: Date.now() + 25000 });
  rendreAlertes(alertesCache);
}
/* --- dialogue d'acquittement -------------------------------------------------
   Un formulaire en surimpression plutôt que deux boîtes de saisie du
   navigateur : on y voit l'alerte concernée, on peut annuler, et la fermeture
   au clavier marche. Le même dialogue sert en LOT (sélection de l'onglet
   Alertes) : une seule signature, un seul commentaire pour toutes. */
let acqEnCours = null;
let acqFocusAvant = null;
let acqLot = null;   // alertes acquittées d'un coup, ou null en acquittement unitaire

/* Ce qui ne dépend pas de l'alerte : qui signe, commentaire vierge, voile. */
function montrerDialogueAcq() {
  acqFocusAvant = document.activeElement;
  // connecté : c'est l'identité vérifiée par l'annuaire qui signe, pas un champ libre
  $('#dlgAcqQui').value = compte.connecte ? compte.nom : operateurMemorise();
  $('#dlgAcqQui').readOnly = !!compte.connecte;
  $('#dlgAcqNote').value = '';
  $('#dlgAcqErreur').hidden = true;
  $('#voile').hidden = false;
  $('#dlgAcq').hidden = false;
  setTimeout(() => {
    $('#dlgAcq').classList.add('ouvert'); $('#voile').classList.add('ouvert');
    if (compte.connecte) $('#dlgAcqNote').focus(); else { $('#dlgAcqQui').focus(); $('#dlgAcqQui').select(); }
  }, 10);
}
function ouvrirDialogueAcq(a) {
  acqEnCours = a; acqLot = null;
  $('#dlgAcqTitre').textContent = 'Prendre en charge cette alerte';
  $('#dlgAcqRaison').textContent = a.raison;
  $('#dlgAcqCible').textContent = a.cibleNom + (a.cible && a.cible !== a.cibleNom ? ' · ' + a.cible : '') + ' · depuis ' + DUREE(a.depuis);
  const bo = $('#dlgAcqAlerte');
  bo.dataset.etat = a.gravite;
  bo.querySelector('.pastille').textContent = GLYPHE[a.gravite] || '!';
  if ($('#dlgAcqLot')) { $('#dlgAcqLot').hidden = true; $('#dlgAcqLot').textContent = ''; }
  if ($('#dlgAcqOk')) $('#dlgAcqOk').textContent = 'Acquitter';
  if ($('#dlgAcqNoteAide')) $('#dlgAcqNoteAide').textContent = 'L’alerte restera suivie et visible, mais cessera de peser sur l’état général : elle passera en retrait, avec votre nom. Rien n’est masqué.';
  montrerDialogueAcq();
}
/* Acquittement en lot : on rappelle ce qu'on s'apprête à signer — les
   premières raisons, et combien d'autres — avant d'envoyer quoi que ce soit. */
function ouvrirDialogueAcqLot(liste) {
  const lot = (liste || []).filter(a => a && !a.acquitte);
  if (!lot.length) return;
  if (lot.length === 1) { ouvrirDialogueAcq(lot[0]); return; }
  acqLot = lot; acqEnCours = null;
  const n = lot.length;
  $('#dlgAcqTitre').textContent = 'Prendre en charge ' + n + ' alertes';
  const pire = lot.some(a => a.gravite === 'critique') ? 'critique' : 'alerte';
  const bo = $('#dlgAcqAlerte');
  bo.dataset.etat = pire;
  bo.querySelector('.pastille').textContent = GLYPHE[pire];
  const nbCrit = lot.filter(a => a.gravite === 'critique').length;
  $('#dlgAcqRaison').textContent = n + ' alertes sélectionnées' + (nbCrit ? ', dont ' + nbCrit + ' critique' + (nbCrit > 1 ? 's' : '') : '');
  const sites = [...new Set(lot.map(a => a.cibleSite).filter(Boolean))];
  $('#dlgAcqCible').textContent = sites.length === 1 ? 'site ' + sites[0] : (sites.length ? sites.length + ' sites' : '');
  const ul = $('#dlgAcqLot');
  if (ul) {
    ul.textContent = '';
    for (const a of lot.slice(0, 6)) {
      const li = document.createElement('li'); li.dataset.etat = a.gravite;
      const g = document.createElement('span'); g.className = 'dl-lot-g'; g.setAttribute('aria-hidden', 'true'); g.textContent = GLYPHE[a.gravite] || '!';
      const t = document.createElement('span'); t.textContent = a.raison + (a.cibleNom ? ' — ' + a.cibleNom : '');
      li.append(g, t); ul.append(li);
    }
    if (n > 6) { const li = document.createElement('li'); li.className = 'dl-lot-plus'; li.textContent = '… et ' + (n - 6) + ' autre' + (n - 6 > 1 ? 's' : ''); ul.append(li); }
    ul.hidden = false;
  }
  if ($('#dlgAcqOk')) $('#dlgAcqOk').textContent = 'Acquitter les ' + n + ' alertes';
  if ($('#dlgAcqNoteAide')) $('#dlgAcqNoteAide').textContent = 'Chaque alerte restera suivie et visible, mais cessera de peser sur l’état général. Le commentaire ci-dessous sera porté par toutes.';
  montrerDialogueAcq();
}
function fermerDialogueAcq() {
  $('#dlgAcq').classList.remove('ouvert');
  $('#voile').classList.remove('ouvert');
  $('#dlgAcq').hidden = true;
  $('#voile').hidden = true;
  acqEnCours = null;
  acqLot = null;
  if (acqFocusAvant && acqFocusAvant.focus && acqFocusAvant.isConnected) acqFocusAvant.focus();
}
/* Envoi d'un lot : retour visuel immédiat pour toutes, puis UNE commande par
   alerte, l'une après l'autre. Si la connexion est exigée, la première la
   demande et les suivantes partent signées ; si elle est refusée, on s'arrête
   et on défait ce qui n'est pas parti — rien n'est affiché comme acquitté à
   tort. */
async function envoyerAcquittementsLot(lot, par, note) {
  const le = new Date().toISOString();
  const valeurs = new Map();
  for (const a of lot) {
    const v = { le, par, note };
    valeurs.set(a.id, v);
    acqEnAttente.set(a.id, { valeur: v, echeance: Date.now() + 25000 });
    alertesSelection.delete(a.id);
  }
  rendreAlertes(alertesCache);
  // le bouton d'où l'on venait est désormais inactif (sélection vide) : le
  // focus clavier reprend sur « Tout sélectionner » plutôt que de se perdre
  if ((document.activeElement === document.body || !document.activeElement) && $('#aToutes')) $('#aToutes').focus({ preventScroll: true });
  let envoyees = 0;
  for (const a of lot) {
    const ok = await envoyerCommande({ type: 'acquitter', id: a.id, par, note });
    if (!ok) {
      for (const b of lot.slice(envoyees)) {
        acqEnAttente.delete(b.id);
        const c = alertesCache.find(x => x.id === b.id);
        if (c && c.acquitte === valeurs.get(b.id)) delete c.acquitte;
      }
      rendreAlertes(alertesCache);
      const info = $('#aInfo');
      if (info) info.textContent = (lot.length - envoyees) + ' acquittement(s) non transmis : serveur injoignable ou connexion refusée.';
      return envoyees;
    }
    envoyees++;
  }
  return envoyees;
}
if ($('#dlgAcqForm')) {
  $('#dlgAcqForm').addEventListener('submit', (ev) => {
    ev.preventDefault();
    if (!acqEnCours && !acqLot) return;
    const par = $('#dlgAcqQui').value.trim();
    if (!par) {
      const e = $('#dlgAcqErreur'); e.hidden = false;
      e.textContent = acqLot ? 'Indiquez qui prend en charge ces alertes.' : 'Indiquez qui prend en charge l’alerte.';
      $('#dlgAcqQui').focus();
      return;
    }
    const note = $('#dlgAcqNote').value.trim();
    retenirOperateur(par);
    if (acqLot) {
      const lot = acqLot;
      fermerDialogueAcq();
      envoyerAcquittementsLot(lot, par, note);
      return;
    }
    const a = acqEnCours;
    fermerDialogueAcq();
    appliquerAcquittement(a, { le: new Date().toISOString(), par, note });
    envoyerCommande({ type: 'acquitter', id: a.id, par, note });
  });
  $('#dlgAcqAnnuler').onclick = fermerDialogueAcq;
  $('#dlgAcqFermer').onclick = fermerDialogueAcq;
  // le voile est partagé par tous les dialogues : il ferme celui qui est ouvert
  $('#voile').onclick = () => {
    if (!$('#dlgAcq').hidden) { fermerDialogueAcq(); return; }
    if ($('#dlgSite') && !$('#dlgSite').hidden) { fermerDialogueSite(); }
  };
  // Échap ferme ; Tab reste prisonnier du dialogue tant qu'il est ouvert
  document.addEventListener('keydown', (ev) => {
    if ($('#dlgAcq').hidden) return;
    if (ev.key === 'Escape') { ev.preventDefault(); fermerDialogueAcq(); return; }
    if (ev.key !== 'Tab') return;
    const f = [...$('#dlgAcq').querySelectorAll('button, input, textarea')].filter(x => !x.disabled && x.offsetParent !== null);
    if (!f.length) return;
    const premier = f[0], dernier = f[f.length - 1];
    if (ev.shiftKey && document.activeElement === premier) { ev.preventDefault(); dernier.focus(); }
    else if (!ev.shiftKey && document.activeElement === dernier) { ev.preventDefault(); premier.focus(); }
  });
}
function acquitter(a) { ouvrirDialogueAcq(a); }
function desacquitter(a) {
  appliquerAcquittement(a, null);
  envoyerCommande({ type: 'desacquitter', id: a.id });
}

/* ---- (13/11) deux sortes d'alertes qui mènent ailleurs ----------------------
   - une panne d'un SERVICE EN LIGNE (annoncée par Microsoft, TeamViewer…) : au menu
     « Services en ligne », où l'on voit ce qu'en dit l'éditeur ;
   - une alerte d'un ROUTEUR (site coupé, liaison dégradée, datacenter) : ce sont tous des
     routeurs Orange, et la déclaration se fait sur le site d'Orange Business (sa demande :
     « un bouton pour ouvrir un ticket d'incident chez Orange »). Le formulaire d'Orange ne se
     remplit pas depuis l'extérieur : Phare en donne les réponses — service, offre, site,
     description prête à coller — et, une fois le ticket ouvert, garde son numéro dans la
     prise en charge de l'alerte (« Ticket Orange … »), pour que tout le monde le sache. */
const estAlerteService = (a) => /^infra-SVC-/.test(String((a && a.type) || ''));
function ouvrirServicesEnLigne(a) {
  basculerVue('services');
  if (a && window.PhareServices && window.PhareServices.montrer) window.PhareServices.montrer(String(a.type).replace(/^infra-SVC-/, ''));
}
const estAlerteRouteurOrange = (a) => !!a && !estAlerteService(a) && (a.cibleType === 'Routeur' || /^infra-DC-/.test(String(a.type || '')));
const ticketOrangeDe = (a) => { const m = String((a && a.acquitte && a.acquitte.note) || '').match(/ticket orange\s*:?\s*(\S+)/i); return m ? m[1] : ''; };
const URL_ORANGE_INCIDENT = 'https://support.orange-business.com/sup?id=atl_inc_service';
function boutonOrange(a) {
  const n = ticketOrangeDe(a);
  const b = elt('button', 'a-orange-btn', n ? 'Ticket Orange ' + n : 'Déclarer chez Orange'); b.type = 'button';
  b.title = n ? 'Déclaré chez Orange Business : ticket ' + n + ' — revoir les informations de la déclaration' : 'Ouvrir un ticket d’incident chez Orange Business, avec les informations prêtes à coller';
  b.onclick = (e) => { e.stopPropagation(); declarerChezOrange(a); };
  return b;
}
// ce qu'Orange demandera : le site (son nom chez Orange, son adresse), le routeur, la liaison
function infosOrange(a) {
  const et = dernierEtat || {};
  if (/^infra-DC-/.test(String(a.type || ''))) {
    const dc = (et.datacenters || []).find(d => 'infra-DC-' + d.cle === a.type) || {}, r = dc.routeur || {};
    return { site: 'Datacenter ' + (dc.nom || ''), nomDoc: '', obs: r.nom || '', adresse: '', ref: r.ref || '', su: '', passerelle: '', lien: 'Business VPN (datacenter Asten)', ip: r.ip || a.cible };
  }
  const inv = sitesInventaire(), m = machinesCache.find(x => x.ip === a.cible), cd = m ? (m.siteCidr || m.cidr) : '';
  const s = inv.find(x => x.cidr === cd) || inv.find(x => x.nom === a.cibleSite || x.cidr === a.cibleSite) || inv.find(x => ipDans(a.cible, x.cidr)) || null;
  const doc = (s && s.documente) || {};
  const ou = s && window.PhareAccueil && window.PhareAccueil.ouEst ? window.PhareAccueil.ouEst(s) : null;
  return { site: s ? s.nom : (a.cibleSite || ''), nomDoc: doc.nom || '', obs: doc.obs || '', adresse: ou && ou.exact ? ou.texte : '', commune: ou && !ou.exact ? ou.texte : '',
    ref: doc.routeur || '', su: doc.switchSerie || '', passerelle: doc.passerelle || '', lien: doc.lien || '', ip: a.cible };
}
function texteDeclarationOrange(a, x, par) {
  const d = a.depuis ? new Date(a.depuis) : null;
  const quand = d && !isNaN(d) ? d.toLocaleString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit' }) : '';
  const duree = d && !isNaN(d) ? (() => { const mn = Math.round((Date.now() - d) / 60000); return mn < 60 ? mn + ' min' : (mn < 1440 ? Math.floor(mn / 60) + ' h ' + String(mn % 60).padStart(2, '0') : Math.floor(mn / 1440) + ' j ' + Math.floor((mn % 1440) / 60) + ' h'); })() : '';
  return [
    'Site : ' + (x.nomDoc || x.site) + (x.obs ? ' (' + x.obs + ')' : '') + (x.adresse ? ' — ' + x.adresse : (x.commune ? ' — ' + x.commune : '')),
    // (le « type » du schéma réseau dit aussi « Relié IPBX DIME » : de la téléphonie, pas une liaison)
    'Routeur : ' + x.ip + (x.ref ? ' · réf. ' + x.ref : '') + (x.su ? ' · SU ' + x.su : '') + (x.lien && !/^reli/i.test(x.lien) ? ' · liaison ' + x.lien : ''),
    'Problème : ' + String(a.raison || '').replace(/\s+$/, '') + (quand ? ', depuis ' + quand + (duree ? ' (' + duree + ')' : '') : '') + '.',
    a.impacts ? a.impacts + ' équipement' + (a.impacts > 1 ? 's' : '') + ' du site ' + (a.impacts > 1 ? 'sont injoignables' : 'est injoignable') + ' derrière ce routeur.' : '',
    'Constaté par notre supervision (ping du routeur depuis notre datacenter, toutes les 30 secondes).',
    // (lot 196) le nom de l'organisation vient de la configuration (il était écrit en dur — et sortait en démonstration)
    (() => { const org = (dernierEtat && dernierEtat.organisation && dernierEtat.organisation.nom) || 'notre organisation'; return par ? 'Contact : ' + par + ', ' + org + '.' : 'Contact : ' + org + '.'; })()
  ].filter(Boolean).join('\n');
}
async function copierTexte(t) {
  try { await navigator.clipboard.writeText(t); return true; } catch { /* page sans HTTPS : la méthode ancienne */ }
  try { const z = elt('textarea'); z.value = t; z.style.cssText = 'position:fixed;opacity:0'; document.body.append(z); z.select(); const ok = document.execCommand('copy'); z.remove(); return ok; } catch { return false; }
}
function declarerChezOrange(a) {
  const x = infosOrange(a);
  let dlg = document.getElementById('dlgOrange');
  if (!dlg) { dlg = document.createElement('dialog'); dlg.id = 'dlgOrange'; dlg.className = 'dlg-orange'; document.body.append(dlg); }
  dlg.replaceChildren();
  const f = elt('form', 'do-form'); f.method = 'dialog';
  const tete = elt('header', 'do-tete'); tete.append(elt('h2', null, 'Déclarer l’incident chez Orange Business'));
  const x0 = elt('button', 'do-fermer', '×'); x0.type = 'button'; x0.title = 'Fermer (Échap)'; x0.setAttribute('aria-label', 'Fermer'); x0.onclick = () => dlg.close();
  tete.append(x0); f.append(tete);
  f.append(elt('p', 'do-resume', [x.site, 'routeur ' + x.ip, String(a.raison || '').replace(/\s*—.*$/, ''), a.depuis ? 'depuis ' + DUREE(a.depuis) : ''].filter(Boolean).join(' · ')));
  // une valeur à reporter, et son bouton « Copier »
  const champ = (val, aide) => {
    const s = elt('span', 'do-champ'); s.append(elt('code', null, val));
    const b = elt('button', 'do-copier', 'Copier'); b.type = 'button'; b.title = 'Copier « ' + val + ' »' + (aide ? ' — ' + aide : '');
    b.onclick = async () => { const ok = await copierTexte(val); b.textContent = ok ? 'Copié ✓' : 'Copie refusée'; setTimeout(() => { b.textContent = 'Copier'; }, 1800); };
    s.append(b); return s;
  };
  const ol = elt('ol', 'do-etapes');
  const e1 = elt('li'); e1.append(elt('strong', null, 'Service : '), '« Internet & Réseaux », puis l’offre « Business VPN ».'); ol.append(e1);
  const e2 = elt('li'); e2.append(elt('strong', null, 'Site concerné : '));
  if (x.obs) { e2.append(champ(x.obs, 'le nom du site chez Orange'), elt('span', 'do-aide', ' son nom chez Orange (schéma réseau)')); }
  if (x.adresse || x.commune) { const ad = x.adresse || x.commune; e2.append(elt('span', 'do-ou', x.obs ? ' — sinon : ' : ''), champ(ad, 'l’adresse du site')); const cp = (ad.match(/\b\d{5}\b/) || [])[0]; if (cp) e2.append(elt('span', 'do-aide', ' (ou le code postal ' + cp + ')')); }
  if (!x.obs && !x.adresse && !x.commune) e2.append(elt('span', 'do-aide', x.site ? x.site + ' — son nom chez Orange n’est pas connu de Phare : cherchez par la ville.' : 'site inconnu de Phare : cherchez par la ville.'));
  if (x.ref || x.su) { const r = elt('div', 'do-refs'); r.append(elt('span', 'do-aide', 'Si Orange demande l’équipement : ')); if (x.ref) r.append(champ(x.ref, 'la référence du routeur')); if (x.su) r.append(elt('span', 'do-aide', ' SU '), champ(x.su, 'le SU')); e2.append(r); }
  ol.append(e2);
  const e3 = elt('li'); e3.append(elt('strong', null, 'Description : '), elt('span', 'do-aide', 'à coller dans le formulaire, modifiable ici avant.'));
  const ta = elt('textarea', 'do-texte'); ta.rows = 7; ta.value = texteDeclarationOrange(a, x, operateurMemorise()); ta.setAttribute('aria-label', 'Description de l’incident');
  e3.append(ta); ol.append(e3);
  f.append(ol);
  const act = elt('div', 'do-actions');
  const go = elt('button', 'btn-primaire', 'Copier la description et ouvrir le site d’Orange ↗'); go.type = 'button';
  go.onclick = async () => {
    const ok = await copierTexte(ta.value);
    window.open(URL_ORANGE_INCIDENT, '_blank', 'noopener');
    go.textContent = ok ? 'Description copiée — site d’Orange ouvert dans un nouvel onglet ↗' : 'Site d’Orange ouvert ↗ (copiez la description à la main)';
    suite.classList.add('do-suite-active'); num.focus();
  };
  act.append(go); f.append(act);
  // une fois le ticket ouvert : son numéro, dans la prise en charge de l'alerte
  const suite = elt('div', 'do-suite');
  suite.append(elt('h3', null, 'Une fois le ticket ouvert'), elt('p', 'do-aide', 'Son numéro est gardé dans la prise en charge de l’alerte (« Ticket Orange … ») : tout le monde voit qu’Orange est prévenu.'));
  const l1 = elt('label', 'do-l'); l1.append(elt('span', null, 'N° du ticket Orange'));
  const num = elt('input'); num.type = 'text'; num.maxLength = 40; num.placeholder = 'ex. INC0123456'; num.autocomplete = 'off'; num.value = ticketOrangeDe(a); l1.append(num);
  const l2 = elt('label', 'do-l'); l2.append(elt('span', null, 'Pris en charge par'));
  const qui = elt('input'); qui.type = 'text'; qui.maxLength = 60; qui.value = (a.acquitte && a.acquitte.par) || operateurMemorise(); qui.autocomplete = 'name'; l2.append(qui);
  const ok = elt('button', 'btn-secondaire', 'Enregistrer la prise en charge'); ok.type = 'button';
  const err = elt('p', 'do-erreur'); err.hidden = true;
  ok.onclick = () => {
    const n = num.value.trim(), p = qui.value.trim();
    if (!n) { err.hidden = false; err.textContent = 'Indiquez le numéro du ticket donné par Orange.'; num.focus(); return; }
    if (!p) { err.hidden = false; err.textContent = 'Indiquez qui suit ce ticket.'; qui.focus(); return; }
    retenirOperateur(p);
    const note = 'Ticket Orange ' + n;
    appliquerAcquittement(a, { le: new Date().toISOString(), par: p, note });
    envoyerCommande({ type: 'acquitter', id: a.id, par: p, note });
    dlg.close();
    if (!$('#vuePlan').hidden) rendrePlanSite();
  };
  const ligneS = elt('div', 'do-l-ligne'); ligneS.append(l1, l2, ok);
  suite.append(ligneS, err);
  if (ticketOrangeDe(a)) suite.classList.add('do-suite-active');
  f.append(suite);
  dlg.append(f);
  dlg.onclick = (e) => { if (e.target === dlg) dlg.close(); };   // un clic hors de la fenêtre la ferme
  dlg.showModal();
  go.focus();
}

/* ---- onglet Alertes : filtres, regroupement, sélection multiple ----------
   Quinze alertes d'un site coupé ou d'un même type se traitent d'un geste :
   on filtre, on regroupe, on coche, on acquitte en une fois. La sélection ne
   vise que les alertes AFFICHÉES et non acquittées : ce qu'un filtre masque
   en sort, pour que personne n'acquitte à son insu une alerte qu'il ne voit
   pas. */
const alertesSelection = new Set();
let alertesSelectionnables = [];   // ids des alertes cochables de la vue courante
const GROUPE_ALERTES_CLE = 'phare.alertes.groupe';
const SANS_SITE = '∅';          // valeur du filtre « sans site » (contrôles d'infrastructure)
const FAMILLE_INFRA = 'infra';     // une alerte sans type de machine : un contrôle d'infrastructure
function familleAlerte(a) { return a.cibleType ? familleDe(a.cibleType) : FAMILLE_INFRA; }
function nomFamilleAlerte(cle) {
  if (cle === FAMILLE_INFRA) return 'Contrôles d’infrastructure';
  const f = FAMILLES.find(x => x.cle === cle);
  return f ? f.nom : cle;
}
function texteAlerte(a) {
  return [a.raison, a.cible, a.cibleNom, a.cibleSite, a.cibleType ? beau(a.cibleType) : '', (a.cibleRoles || []).join(' '),
    a.ticket ? 'ticket ' + a.ticket : '', a.acquitte ? (a.acquitte.par || '') + ' ' + (a.acquitte.note || '') : '']
    .join(' ').toLowerCase();
}

/* (lot 112, « j'aime bien le style de police des alertes et le rendu, ainsi que le bouton pour prendre en charge en
   couleur ») La ligne d'alerte de la nouvelle interface, pour l'accueil (À traiter, De fond) et l'onglet Alertes :
   la MACHINE d'abord, en gras, avec son site ; la cause dessous, à l'encre douce, et ce qui la qualifie ; puis depuis
   quand, l'adresse, la nature, qui l'a prise en charge ; à droite, « Prendre en charge », plein, à l'accent.
   Au mur, rien ne change : ligneAlerte garde ses lignes d'avant (lisibles de loin, sans bouton). */
function nomAlerte(a) {
  // le nom court (sans le domaine) et l'adresse à part ; une adresse seule, ou un nom à espaces, reste entier
  const nomC = String(a.cibleNom || '');
  if (nomC && a.cible && nomC !== a.cible) {
    const pt = (/^\d+\.\d+\.\d+\.\d+$/.test(nomC) || /\s/.test(nomC)) ? -1 : nomC.indexOf('.');
    return { nom: pt > 0 ? nomC.slice(0, pt) : nomC, ip: a.cible, complet: nomC };
  }
  return { nom: a.cible || nomC || '—', ip: '', complet: nomC || a.cible || '' };
}
function corpsAlerteNx(a) {
  const n = nomAlerte(a), corps = elt('div', 'al-corps');
  // 1. la machine et son site (ses rôles documentés)
  const tete = elt('div', 'al-tete'), nm = elt('span', 'al-nom', n.nom);
  if (n.complet && n.complet !== n.nom) nm.title = n.complet;
  tete.append(nm);
  if (a.cibleSite) tete.append(elt('span', 'al-site', a.cibleSite));
  for (const r of (a.cibleRoles || []).slice(0, 2)) tete.append(elt('span', 'role', r));
  // 2. la cause, et ce qui la qualifie
  const quoi = elt('div', 'al-quoi');
  const rq = elt('span', 'a-raison', problemeCourt(a.raison)); if (a.raison && rq.textContent !== a.raison) rq.title = a.raison;   // (lot 153)
  quoi.append(rq);
  if (a.ticket) quoi.append(elt('span', 'a-ticket', 'ticket GLPI n°' + a.ticket));
  if (a.impacts) {
    const im = elt('span', 'a-impacts', '+ ' + a.impacts + ' équipement' + (a.impacts > 1 ? 's' : '') + ' derrière');
    im.title = 'Ces équipements ne produisent pas d’alerte séparée : ils sont injoignables à cause de celui-ci.';
    quoi.append(im);
  }
  if (a.retours >= 3) {
    const rt = elt('span', 'a-retours', '↻ ' + a.retours + ' fois en 7 jours');
    rt.title = 'Revient souvent : la prendre en charge une fois couvre ses retours (7 jours ; 24 h pour une alerte critique). La télé ne clignote plus pour elle.';
    quoi.append(rt);
  }
  if (a.silence) {
    const b = elt('span', 'a-acq', '⏸ en silence'), f = a.silence.fin ? new Date(a.silence.fin) : null;
    if (f) b.title = 'Intervention en cours — jusqu’à ' + f.toLocaleString('fr-FR') + (a.silence.motif ? ' : ' + a.silence.motif : '');
    quoi.append(b);
  }
  // 3. depuis quand (le texte vieillit sur place : rafraichirDurees), l'adresse, la nature ; qui l'a prise en charge
  const meta = elt('div', 'al-meta');
  const d = elt('span', 'a-depuis', 'depuis ' + DUREE(a.depuis)); d.dataset.depuis = a.depuis;
  if (a.depuis) d.title = 'Ouverte' + horodateCourt(a.depuis);
  meta.append(d);
  if (n.ip) meta.append(elt('span', 'al-ip', n.ip));
  const nature = a.cibleType ? beau(a.cibleType) : (estAlerteService(a) ? 'Service en ligne' : '');
  if (nature) meta.append(elt('span', 'al-type', nature));
  if (a.acquitte) {
    const tq = a.acquitte.le ? Date.parse(a.acquitte.le) : NaN, j = isNaN(tq) ? null : Math.floor((Date.now() - tq) / 86400000);
    const vieux = j != null && j > 7;
    const q = elt('span', 'al-pris', 'prise en charge' + (a.acquitte.par ? ' par ' + a.acquitte.par : '')
      + (j == null ? '' : ' ' + (j < 1 ? horodateCourt(a.acquitte.le).trim() : 'il y a ' + j + ' j')));
    if (vieux) q.dataset.vieux = '1';
    q.title = 'Prise en charge' + (a.acquitte.par ? ' par ' + a.acquitte.par : '') + horodateCourt(a.acquitte.le) + (a.acquitte.note ? ' : ' + a.acquitte.note : '')
      + (vieux ? ' — depuis plus de 7 jours : toujours d’actualité ?' : '');
    meta.append(q);
  }
  corps.append(tete, quoi, meta);
  if (a.acquitte && a.acquitte.note) corps.append(elt('div', 'al-note', '« ' + a.acquitte.note + ' »'));
  const dc = detailsCorriger(a.raison); if (dc) corps.append(dc);   // (lot 153) la consigne, repliée
  return corps;
}
function boutonPrendreEnCharge(a) {
  const b = elt('button', 'a-acq-btn'); b.type = 'button';
  if (a.acquitte) { b.classList.add('a-reactiver'); b.textContent = 'Réactiver'; b.title = 'Remettre cette alerte en évidence'; }
  else { b.append(picto('main'), document.createTextNode('Prendre en charge')); b.title = 'Signaler que vous la prenez en charge'; }
  b.onclick = (e) => { e.stopPropagation(); if (a.acquitte) desacquitter(a); else acquitter(a); };
  return b;
}
/* Le clic d'une ligne de l'accueil doit AMENER QUELQUE PART. L'inventaire n'y est pas forcément chargé — il ne l'est
   que si la vue Machines, Alertes ou un plan est ouvert : on le va chercher si besoin, et à défaut on filtre la liste
   des machines sur l'adresse. */
async function allerVersCibleAlerte(a) {
  basculerVue('machines');
  let mm = machinesCache.find(x => x.ip === a.cible);
  if (!mm) { await chargerMachines(null); mm = machinesCache.find(x => x.ip === a.cible); }
  if (mm) { ouvrirHote(mm); return; }
  // cible absente de l'inventaire (contrôle d'infrastructure, hôte oublié) : on montre au moins ce qu'on sait
  if ($('#mFiltre')) {
    $('#mFiltre').value = a.cible;
    familleActive = 'tous'; typesConnus = '';
    majTypesMachines(); rendreMachines();
    if ($('#mInfo')) $('#mInfo').textContent = a.cible + ' ne figure pas dans l’inventaire des machines.';
  }
}
function ligneAlerteAccueil(a) {
  const l = elt('div', 'alerte-ligne al-nx'); l.dataset.etat = a.gravite; l.dataset.id = a.id;
  if (a.acquitte || a.silence) l.dataset.acquitte = '1';
  const p = elt('span', 'pastille', GLYPHE[a.gravite] || '!'); p.title = a.gravite === 'critique' ? 'Critique' : 'Alerte';
  const corps = corpsAlerteNx(a);
  // les gestes rares sous la ligne (un ancien switch sans doute remplacé ; un routeur Orange) — la carte est étroite
  const sous = [];
  if (a.remplacePresume && a.cible) sous.push(boutonOublier(a.cible, a.cibleNom || a.cible, () => l.remove()));
  if (estAlerteRouteurOrange(a)) sous.push(boutonOrange(a));
  if (sous.length) { const g = elt('div', 'al-gestes'); g.append(...sous); corps.append(g); }
  const actions = elt('div', 'al-actions'); actions.append(boutonPrendreEnCharge(a));
  if (estAlerteService(a)) {
    // (13/11) une panne d'un service en ligne : ce qu'en dit l'éditeur, dans son menu
    l.classList.add('clic'); l.title = 'Voir ce qu’en dit l’éditeur (Services en ligne)';
    l.onclick = () => ouvrirServicesEnLigne(a);
    rendreActivable(l, () => l.onclick());
  } else if (a.cible) {
    l.classList.add('clic'); l.title = 'Ouvrir la fiche de ' + (a.cibleNom || a.cible);
    l.onclick = () => allerVersCibleAlerte(a);
    rendreActivable(l, () => l.onclick());
  }
  l.append(p, corps, actions);
  return l;
}

function ligneAlerte(a, opts) {
  // (lot 112) hors du mur, la ligne de la nouvelle interface ; ce qui suit ne sert plus qu'au mur
  if (!document.documentElement.classList.contains('mode-tele') && !(opts && opts.selection)) return ligneAlerteAccueil(a);
  const l = document.createElement('div'); l.className = 'alerte-ligne'; l.dataset.etat = a.gravite;
  l.dataset.id = a.id;
  if (a.acquitte || a.silence) l.dataset.acquitte = '1';
  // dans l'onglet Alertes, une case pour la sélection multiple ; une alerte
  // déjà acquittée n'en a pas (rien à acquitter), la colonne reste alignée
  if (opts && opts.selection) {
    l.classList.add('avec-case');
    const cc = document.createElement('label'); cc.className = 'a-case';
    cc.onclick = (e) => e.stopPropagation();   // cocher n'ouvre pas la fiche
    if (!a.acquitte) {
      const cb = document.createElement('input'); cb.type = 'checkbox';
      cb.checked = alertesSelection.has(a.id);
      cb.setAttribute('aria-label', 'Sélectionner : ' + a.raison + (a.cibleNom ? ' — ' + a.cibleNom : ''));
      cb.onchange = () => { if (cb.checked) alertesSelection.add(a.id); else alertesSelection.delete(a.id); majSelectionAlertes(); };
      cc.append(cb);
    } else cc.setAttribute('aria-hidden', 'true');
    l.append(cc);
  }
  const p = document.createElement('span'); p.className = 'pastille'; p.textContent = GLYPHE[a.gravite] || '!';
  // le mot de la gravité : affiché à l'accueil, où la pastille devient une puce
  const pg = document.createElement('span'); pg.className = 'a-grav'; pg.textContent = a.gravite === 'critique' ? ' Critique' : ' Alerte';
  p.append(pg);
  const mid = document.createElement('div'); mid.className = 'milieu';
  // au mur, de loin (10/11) : la cause sans sa parenthèse ni son détail après le
  // tiret — « Espace disque faible : C: 14% libre », pas « (7,1 Go sur 50 Go) » —
  // pour qu'elle tienne sur une ligne et que la liste montre plus d'alertes
  const auMur = document.documentElement.classList.contains('mode-tele');
  const r = document.createElement('div'); r.className = 'a-raison';
  // (lot 78) les parenthèses imbriquées — « (Restarting (1) 5 seconds ago) » — partent en entier, sans laisser de « ) »
  // (lot 153) partout le problème court : la consigne « → corriger » se lit dans la fiche et la recherche
  const rc = problemeCourt(a.raison);
  r.textContent = auMur ? (rc.replace(/\s*\((?:[^()]|\([^()]*\))*\)/g, '').replace(/\s+—\s.*$/, '') || rc) : rc;
  if (!auMur && a.raison && rc !== a.raison) r.title = a.raison;
  // un ticket GLPI ouvert par Phare : on le dit, pour ne pas en ouvrir un second à la main
  if (a.ticket) { const tk = document.createElement('span'); tk.className = 'a-ticket'; tk.textContent = 'ticket GLPI n°' + a.ticket; r.append(' ', tk); }
  if (a.impacts) {
    // panne corrélée : dire combien d'équipements sont emportés, et le dire fort
    const im = document.createElement('span'); im.className = 'a-impacts';
    im.textContent = '+ ' + a.impacts + ' équipement' + (a.impacts > 1 ? 's' : '') + ' derrière';
    im.title = 'Ces équipements ne produisent pas d’alerte séparée : ils sont injoignables à cause de celui-ci.';
    r.append(' ', im);
  }
  // ce qui revient sans cesse (05/11) : un problème connu, pas un incident neuf
  let retoursMur = null;
  if (a.retours >= 3) {
    const rt = document.createElement('span'); rt.className = 'a-retours';
    rt.textContent = '↻ ' + a.retours + ' fois en 7 jours';
    rt.title = 'Revient souvent : la prendre en charge une fois couvre ses retours (7 jours ; 24 h pour une alerte critique). La télé ne clignote plus pour elle.';
    // (au mur, il suit le nom de la machine, plus bas : après une cause longue, il
    // passait à la ligne et grandissait la rangée d'un tiers)
    if (auMur) retoursMur = rt; else r.append(' ', rt);
  }
  if (a.silence) {
    const b = document.createElement('span'); b.className = 'a-acq'; b.textContent = '⏸ en silence';
    const f = a.silence.fin ? new Date(a.silence.fin) : null;
    if (f) b.title = 'Intervention en cours — jusqu’à ' + f.toLocaleString('fr-FR') + (a.silence.motif ? ' : ' + a.silence.motif : '');
    r.append(' ', b);
  }
  if (a.acquitte) {
    // l'état acquitté ne tient pas à la couleur seule : badge lisible + glyphe
    const b = document.createElement('span'); b.className = 'a-acq'; b.textContent = '✓ acquittée';
    r.append(' ', b);
  }
  // De qui s'agit-il ? Une adresse seule n'apprend rien : on ajoute le site et
  // la nature de l'équipement, qui voyagent avec l'alerte.
  const c = document.createElement('div'); c.className = 'a-cible';
  const bouts = [];
  if (auMur) {
    // au mur, de loin (03/11) : le nom court et le site ; l'adresse, la nature
    // et les rôles se lisent dans l'application
    const n0 = String(a.cibleNom || '').split(' · ')[0];
    const nc = /^\d+\.\d+\.\d+\.\d+$/.test(n0) ? n0 : n0.split('.')[0];
    bouts.push(nc || a.cible || '');
    if (a.cibleSite && !nc.includes(a.cibleSite)) bouts.push(a.cibleSite);
  } else {
    if (a.cibleNom && a.cible && a.cibleNom !== a.cible) bouts.push(a.cibleNom);
    if (a.cible) bouts.push(a.cible);
    if (a.cibleType) bouts.push(beau(a.cibleType));
    if (a.cibleSite) bouts.push(a.cibleSite);
  }
  c.textContent = bouts.filter(Boolean).length ? bouts.filter(Boolean).join(' · ') : (a.cibleNom || '');
  if (retoursMur) c.append(' ', retoursMur);
  if (!auMur && (a.cibleRoles || []).length) {
    for (const r of a.cibleRoles.slice(0, 2)) { const sp = document.createElement('span'); sp.className = 'role'; sp.textContent = r; c.append(' ', sp); }
  }
  if (a.acquitte) {
    const q = document.createElement('span'); q.className = 'a-acq-qui';
    const qui = a.acquitte.par ? 'par ' + a.acquitte.par : 'prise en charge';
    q.textContent = ' · ' + qui + horodateCourt(a.acquitte.le) + (a.acquitte.note ? ' : ' + a.acquitte.note : '');
    c.append(q);
  }
  mid.append(r, c);
  if (!auMur) { const dc = detailsCorriger(a.raison); if (dc) mid.append(dc); }   // (lot 153) la consigne, repliée
  // le clic amène quelque part (allerVersCibleAlerte : l'inventaire chargé au besoin)
  if (estAlerteService(a)) {
    // (13/11) une panne d'un service en ligne : ce qu'en dit l'éditeur, dans son menu
    l.classList.add('clic'); l.title = 'Voir ce qu’en dit l’éditeur (Services en ligne)';
    l.onclick = () => ouvrirServicesEnLigne(a);
    rendreActivable(l, () => l.onclick());
  }
  else if (a.cible) {
    l.classList.add('clic');
    l.onclick = () => allerVersCibleAlerte(a);
    rendreActivable(l, () => l.onclick());
  }
  const d = document.createElement('span'); d.className = 'a-depuis';
  d.dataset.depuis = a.depuis; d.textContent = 'depuis ' + DUREE(a.depuis);
  if (a.depuis) d.title = 'Ouverte' + horodateCourt(a.depuis);
  const act = document.createElement('button'); act.type = 'button'; act.className = 'a-acq-btn';
  act.textContent = a.acquitte ? 'Réactiver' : 'Prendre en charge';
  act.title = a.acquitte ? 'Remettre cette alerte en évidence' : 'Signaler que vous la prenez en charge';
  act.onclick = (e) => { e.stopPropagation(); if (a.acquitte) desacquitter(a); else acquitter(a); };
  // un ancien switch que des switchs UniFi ont sans doute remplacé : on peut
  // l'oublier d'ici, sans aller chercher sa fiche
  if (a.remplacePresume && a.cible) mid.append(boutonOublier(a.cible, a.cibleNom || a.cible, () => l.remove()));
  // (13/11) un routeur (Orange) : la déclaration chez Orange, d'ici — pas au mur, où l'on regarde
  if (!auMur && estAlerteRouteurOrange(a)) mid.append(boutonOrange(a));
  l.append(p, mid, d, act); return l;
}

/* Retirer une machine de l'inventaire (commande « oublier » du serveur) : un
   équipement remplacé ou sorti du parc. Le geste se confirme d'un second clic
   dans les quatre secondes. Une machine qui répond encore reviendra d'elle-même
   au prochain relevé de son sous-réseau. */
function boutonOublier(ip, nom, apres, court) {
  const b = document.createElement('button'); b.type = 'button'; b.className = 'bouton-oublier';
  // (lot 120) « court » : « Oublier » avec sa poubelle, comme la barre d'actions de la nouvelle interface
  const lib = court ? 'Oublier' : 'Oublier cette machine';
  const poser = (t) => { b.textContent = ''; if (court) b.append(picto('poubelle')); b.append(document.createTextNode(t)); };
  poser(lib);
  b.title = 'Retirer ' + nom + ' de l’inventaire de Phare (équipement remplacé ou sorti du parc)';
  let arme = 0;
  b.onclick = (e) => {
    e.stopPropagation();
    if (!arme) {
      b.classList.add('arme'); poser(court ? 'Confirmer l’oubli ?' : 'Confirmer : oublier ' + nom + ' ?');
      arme = setTimeout(() => { arme = 0; b.classList.remove('arme'); poser(lib); }, 4000);
      return;
    }
    clearTimeout(arme); arme = 0;
    b.disabled = true; poser('Retrait en cours…');
    const remettre = () => { b.disabled = false; b.classList.remove('arme'); poser(lib); };
    // retirée ici tout de suite, et gardée retirée — de l'inventaire, des
    // alertes, du suivi — jusqu'à ce que le serveur suive (06/11)
    Promise.resolve(envoyerCommande({ type: 'oublier', ip }))
      .then((ok) => {
        if (ok === false) { remettre(); return; }   // connexion refusée, serveur injoignable
        oubliesIci.set(ip, Date.now()); retouches.delete(ip);
        machinesCache = machinesCache.filter(x => x.ip !== ip);
        if (apres) apres();
        if (dernierEtat) { retoucherEtat(dernierEtat); empreintes['epingles'] = null; sansSauter(() => rendre(dernierEtat)); }
      })
      .catch(remettre);
  };
  b.onkeydown = (e) => e.stopPropagation();
  return b;
}
/* Les listes « site » et « catégorie » ne proposent que ce qui a des alertes,
   avec leur nombre. Un filtre posé reste proposé même quand son site n'a plus
   rien (« (0) ») : sinon le menu revenait seul à « Tous » sous la main.
   Les options ne sont refaites que si elles changent : refaire un menu
   déroulant ouvert le referme. */
function majFiltresAlertes() {
  const remplir = (sel, options) => {
    if (!sel) return;
    const v = sel.value;
    if (v && !options.some(o => o[0] === v)) options.push([v, (v === SANS_SITE ? 'Sans site' : (sel === $('#aFamille') ? nomFamilleAlerte(v) : v)) + ' (0)']);
    const sig = JSON.stringify(options);
    if (sel.dataset.sig === sig) return;
    sel.dataset.sig = sig;
    sel.textContent = '';
    for (const [val, txt] of options) { const o = document.createElement('option'); o.value = val; o.textContent = txt; sel.append(o); }
    sel.value = v;
  };
  const nSite = new Map(); let sans = 0;
  const nFam = new Map();
  for (const a of alertesCache) {
    if (a.cibleSite) nSite.set(a.cibleSite, (nSite.get(a.cibleSite) || 0) + 1); else sans++;
    const f = familleAlerte(a); nFam.set(f, (nFam.get(f) || 0) + 1);
  }
  const optSites = [['', 'Tous les sites']];
  for (const s of [...nSite.keys()].sort((x, y) => COLLATEUR_FR.compare(x, y))) optSites.push([s, s + ' (' + nSite.get(s) + ')']);
  if (sans) optSites.push([SANS_SITE, 'Sans site (' + sans + ')']);
  remplir($('#aSite'), optSites);
  const optFam = [['', 'Toutes les catégories']];
  for (const f of [...FAMILLES.map(x => x.cle), FAMILLE_INFRA]) if (nFam.has(f)) optFam.push([f, nomFamilleAlerte(f) + ' (' + nFam.get(f) + ')']);
  remplir($('#aFamille'), optFam);
}
function viderFiltresAlertes() {
  for (const id of ['aGravite', 'aSite', 'aFamille', 'aTexte']) { const el = $('#' + id); if (el) el.value = ''; }
  rendreAlertes(alertesCache);
}
/* Groupes : le plus grave d'abord, puis le plus fourni. */
function groupesAlertes(liste, mode) {
  const m = new Map();
  for (const a of liste) {
    const cle = mode === 'site' ? (a.cibleSite || '') : (a.cibleType ? beau(a.cibleType) : '');
    if (!m.has(cle)) m.set(cle, []);
    m.get(cle).push(a);
  }
  const nomVide = mode === 'site' ? 'Sans site — contrôles d’infrastructure' : 'Contrôles d’infrastructure';
  return [...m.entries()].map(([cle, l]) => {
    const enAttente = l.filter(a => !a.acquitte);
    const pire = enAttente.some(a => a.gravite === 'critique') ? 'critique' : (enAttente.length ? 'alerte' : 'ok');
    return { cle, nom: cle || nomVide, alertes: l, pire, mode };
  }).sort((x, y) => (RANG_GRAVITE[y.pire] - RANG_GRAVITE[x.pire]) || (y.alertes.length - x.alertes.length) || COLLATEUR_FR.compare(x.nom, y.nom));
}
function blocGroupeAlertes(g) {
  const sec = document.createElement('section'); sec.className = 'a-groupe'; sec.dataset.niveau = g.pire;
  const tete = document.createElement('div'); tete.className = 'a-groupe-tete'; tete.dataset.id = 'groupe|' + g.cle;
  const cochables = g.alertes.filter(a => !a.acquitte).map(a => a.id);
  const cc = document.createElement('label'); cc.className = 'a-case';
  if (cochables.length) {
    const cb = document.createElement('input'); cb.type = 'checkbox'; cb.className = 'ag-case';
    cb.dataset.ids = JSON.stringify(cochables);
    cb.setAttribute('aria-label', 'Sélectionner les ' + cochables.length + ' alerte' + (cochables.length > 1 ? 's' : '') + ' à acquitter : ' + g.nom);
    cb.onchange = () => { for (const id of cochables) { if (cb.checked) alertesSelection.add(id); else alertesSelection.delete(id); } majSelectionAlertes(); };
    cc.append(cb);
  }
  /* (lot 141, « dans les alertes, tu peux mettre le lieu / catégorie en plus grand et gros, on a du mal à distinguer des
     alertes où c'est ») le nom précédé de son pictogramme : un repère de lieu (site), une étiquette (type), des serveurs
     (contrôles d'infrastructure, sans site) */
  const titre = document.createElement('h3'); titre.className = 'ag-nom';
  const ic = document.createElement('span'); ic.className = 'ag-ic';
  ic.append(svgIcone(g.mode === 'type' ? 'M3.5 12.5V4.5a1 1 0 0 1 1-1h8l8 8-9 9zM8 8h.01'
    : g.cle ? 'M12 21s-6.5-5.7-6.5-11a6.5 6.5 0 0 1 13 0c0 5.3-6.5 11-6.5 11zM12 12.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z'
    : 'M4 4.5h16v6H4zM4 13.5h16v6H4zM8 7.5h.01M8 16.5h.01'));
  titre.append(ic, document.createTextNode(g.nom));
  // le compte est ÉCRIT, glyphe et mot (une pastille par état, juste après le nom) : la couleur ne fait qu'appuyer
  const nCrit = g.alertes.filter(a => !a.acquitte && a.gravite === 'critique').length;
  const nAl = g.alertes.filter(a => !a.acquitte && a.gravite !== 'critique').length;
  const nAcq = g.alertes.filter(a => a.acquitte).length;
  const compteG = document.createElement('span'); compteG.className = 'ag-compte';
  const pastilleG = (niveau, texte) => { const p = document.createElement('span'); p.className = 'ag-p'; p.dataset.niveau = niveau; p.textContent = texte; compteG.append(p); };
  if (nCrit) pastilleG('critique', '✕ ' + nCrit + ' critique' + (nCrit > 1 ? 's' : ''));
  if (nAl) pastilleG('alerte', '! ' + nAl + ' alerte' + (nAl > 1 ? 's' : ''));
  if (nAcq) pastilleG('acq', '✓ ' + nAcq + ' acquittée' + (nAcq > 1 ? 's' : ''));
  tete.append(cc, titre, compteG);
  sec.append(tete);
  // (12/11) les mêmes lignes en colonnes que la liste par sections
  for (const a of g.alertes) sec.append(ligneAlerteVue(a));
  return sec;
}
/* Barre de sélection et cases : mises à jour SUR PLACE, sans reconstruire la
   liste (cocher ne doit faire ni sauter la page ni perdre le focus). */
function majSelectionAlertes() {
  const n = alertesSelection.size;
  const total = alertesSelectionnables.length;
  const tout = $('#aToutes');
  if (tout) {
    tout.disabled = !total;
    tout.checked = total > 0 && alertesSelectionnables.every(id => alertesSelection.has(id));
    tout.indeterminate = n > 0 && !tout.checked;
    // (12/11) la case est dans l'en-tête des colonnes : son libellé se lit au survol
    tout.title = total ? 'Tout sélectionner (' + total + ')' : 'Rien à prendre en charge dans cette vue';
    tout.setAttribute('aria-label', tout.title);
  }
  if ($('#aToutesLib')) $('#aToutesLib').textContent = total ? 'Tout sélectionner (' + total + ')' : 'Rien à acquitter dans cette vue';
  if ($('#aSelCompte')) $('#aSelCompte').textContent = n ? n + ' alerte' + (n > 1 ? 's' : '') + ' sélectionnée' + (n > 1 ? 's' : '') : '';
  const b = $('#aAcquitterSel');
  if (b) { b.disabled = !n; b.textContent = n > 1 ? 'Prendre en charge les ' + n : 'Prendre en charge'; }
  if ($('#aViderSel')) $('#aViderSel').hidden = !n;
  // la barre de sélection, ancrée au bas de l'écran : là seulement quand il y a une sélection
  if ($('#aSelection')) $('#aSelection').hidden = !n;
  for (const l of document.querySelectorAll('#alertes .alerte-ligne[data-id]')) {
    const cb = l.querySelector('.a-case input');
    if (cb) cb.checked = alertesSelection.has(l.dataset.id);
  }
  for (const cb of document.querySelectorAll('#alertes .ag-case')) {
    let ids = []; try { ids = JSON.parse(cb.dataset.ids || '[]'); } catch { /* liste illisible : case laissée telle quelle */ }
    const k = ids.filter(id => alertesSelection.has(id)).length;
    cb.checked = ids.length > 0 && k === ids.length;
    cb.indeterminate = k > 0 && k < ids.length;
  }
}
/* ---- la liste « En cours » de l'onglet Alertes, refaite le 12/11/2026 ---------
   Sa demande : « le menu des alertes aussi, si tu penses pouvoir l'améliorer
   visuellement ou autre, vas-y ». Sur un grand écran, chaque alerte tenait sur deux
   lignes à gauche, son âge et son bouton 1 300 px plus loin à droite ; les prises en
   charge, grisées, occupaient les deux tiers de la liste. Désormais :
   - trois sections — À TRAITER, DE FOND (rien ne presse, rien ne s'arrange seul),
     PRISES EN CHARGE (les plus anciennes d'abord : au-delà de 7 jours, « à revoir ») ;
   - des colonnes alignées : le problème, la machine, sa nature et son site, depuis
     quand (et qui l'a prise en charge), le geste ;
   - trois pastilles en tête, chacune un filtre ; la sélection multiple dans une barre
     ancrée en bas, qui n'apparaît qu'avec une sélection (cocher ne déplace plus rien).
   La ligne de l'accueil et du mur (ligneAlerte) n'est pas touchée. */
const sectionAlerte = (a) => (a.acquitte || a.silence) ? 'pris' : (a.fond ? 'fond' : 'urgent');
const SECTIONS_ALERTES = [['urgent', 'À traiter'], ['fond', 'De fond'], ['pris', 'Prises en charge']];
const PRIS_REPLIE_CLE = 'phare.alertes.prisReplie';
let alertesPrisReplie = (() => { try { return localStorage.getItem(PRIS_REPLIE_CLE) === '1'; } catch { return false; } })();
// la fiche de la machine, sans quitter la liste ; absente de l'inventaire : la liste des machines, filtrée
async function ouvrirCibleAlerteIci(a) {
  if (estAlerteService(a)) { ouvrirServicesEnLigne(a); return; }
  let mm = machinesCache.find(x => x.ip === a.cible);
  if (!mm) { await chargerMachines(null); mm = machinesCache.find(x => x.ip === a.cible); }
  if (mm) { ouvrirHote(mm); return; }
  basculerVue('machines');
  if ($('#mFiltre')) {
    $('#mFiltre').value = a.cible;
    familleActive = 'tous'; typesConnus = '';
    majTypesMachines(); rendreMachines();
    if ($('#mInfo')) $('#mInfo').textContent = a.cible + ' ne figure pas dans l’inventaire des machines.';
  }
}
// (lot 112) la ligne de la nouvelle interface (corpsAlerteNx), précédée de la case de la sélection
function ligneAlerteVue(a) {
  const l = elt('div', 'alerte-ligne al-rang al-nx'); l.dataset.etat = a.gravite; l.dataset.id = a.id;
  if (a.acquitte || a.silence) l.dataset.acquitte = '1';
  // la case de la sélection ; une alerte déjà prise en charge n'en a pas (la colonne reste alignée)
  const cc = elt('label', 'a-case'); cc.onclick = (e) => e.stopPropagation();
  if (!a.acquitte) {
    const cb = document.createElement('input'); cb.type = 'checkbox'; cb.checked = alertesSelection.has(a.id);
    cb.setAttribute('aria-label', 'Sélectionner : ' + a.raison + (a.cibleNom ? ' — ' + a.cibleNom : ''));
    cb.onchange = () => { if (cb.checked) alertesSelection.add(a.id); else alertesSelection.delete(a.id); majSelectionAlertes(); };
    cc.append(cb);
  } else cc.setAttribute('aria-hidden', 'true');
  const p = elt('span', 'pastille', GLYPHE[a.gravite] || '!');
  p.title = (a.gravite === 'critique' ? 'Critique' : 'Alerte') + (a.acquitte ? ' — prise en charge' : (a.silence ? ' — en silence' : ''));
  const corps = corpsAlerteNx(a);
  // les gestes : un ancien switch que des switchs UniFi ont sans doute remplacé (l'oublier d'ici) ;
  // (13/11) un routeur (Orange) : la déclaration chez Orange ; puis « Prendre en charge »
  const actions = elt('div', 'al-actions');
  if (a.remplacePresume && a.cible) actions.append(boutonOublier(a.cible, a.cibleNom || a.cible, () => l.remove()));
  if (estAlerteRouteurOrange(a)) actions.append(boutonOrange(a));
  actions.append(boutonPrendreEnCharge(a));
  if (a.cible) {
    l.classList.add('clic'); l.title = estAlerteService(a) ? 'Voir ce qu’en dit l’éditeur (Services en ligne)' : 'Ouvrir la fiche de ' + (a.cibleNom || a.cible);
    l.onclick = () => ouvrirCibleAlerteIci(a);
    rendreActivable(l, () => l.onclick());
  }
  l.append(cc, p, corps, actions);
  return l;
}
// l'en-tête de la liste : la case « tout sélectionner » de ce qui est affiché (son libellé : majSelectionAlertes)
function enteteListeAlertes() {
  const t = elt('div', 'al-entete');
  const cc = elt('label', 'a-case'), cb = document.createElement('input'); cb.type = 'checkbox'; cb.id = 'aToutes';
  cb.onchange = () => { for (const id of alertesSelectionnables) { if (cb.checked) alertesSelection.add(id); else alertesSelection.delete(id); } majSelectionAlertes(); };
  cc.append(cb);
  const lib = elt('label', 'al-e-lib'); lib.id = 'aToutesLib'; lib.htmlFor = 'aToutes';
  t.append(cc, lib);
  return t;
}
// une section : son titre, son nombre, ce qu'il faut en retenir, puis ses lignes
function blocSectionAlertes(cle, titre, l) {
  const sec = elt('section', 'a-section'); sec.dataset.section = cle;
  const tete = elt('div', 'a-section-tete'); tete.dataset.id = 'section|' + cle;
  const cochables = l.filter(a => !a.acquitte).map(a => a.id);
  const cc = elt('label', 'a-case');
  if (cochables.length) {
    const cb = document.createElement('input'); cb.type = 'checkbox'; cb.className = 'ag-case';
    cb.dataset.ids = JSON.stringify(cochables);
    cb.setAttribute('aria-label', 'Sélectionner les ' + cochables.length + ' alerte' + (cochables.length > 1 ? 's' : '') + ' : ' + titre);
    cb.onchange = () => { for (const id of cochables) { if (cb.checked) alertesSelection.add(id); else alertesSelection.delete(id); } majSelectionAlertes(); };
    cc.append(cb);
  } else cc.setAttribute('aria-hidden', 'true');
  let sous = '';
  if (cle === 'urgent') { const nc = l.filter(a => a.gravite === 'critique').length; sous = nc ? '✕ ' + nc + ' critique' + (nc > 1 ? 's' : '') : ''; }
  else if (cle === 'fond') sous = 'rien ne presse, rien ne s’arrange seul';
  else {
    const vieux = l.filter(a => a.acquitte && a.acquitte.le && Date.now() - Date.parse(a.acquitte.le) > 7 * 86400000).length;
    sous = vieux ? 'dont ' + vieux + ' depuis plus de 7 jours, à revoir' : 'toutes de moins de 7 jours';
  }
  const h = elt('h3', 'as-nom', titre);
  tete.append(cc, h, elt('span', 'as-n', String(l.length)), elt('span', 'as-sous', sous));
  const corps = elt('div', 'a-section-corps');
  // les prises en charge : les plus anciennes d'abord (celles qu'il faut revoir), et la section se replie
  let lignes = l;
  if (cle === 'pris') {
    const quand = (a) => { const x = a.acquitte && a.acquitte.le ? Date.parse(a.acquitte.le) : NaN; return isNaN(x) ? Infinity : x; };
    lignes = l.slice().sort((x, y) => quand(x) - quand(y));
    const b = elt('button', 'lien-txt as-replier'); b.type = 'button';
    const dire = () => { b.textContent = alertesPrisReplie ? 'Déplier ▾' : 'Replier ▴'; b.setAttribute('aria-expanded', String(!alertesPrisReplie)); corps.hidden = alertesPrisReplie; };
    b.onclick = () => { alertesPrisReplie = !alertesPrisReplie; try { localStorage.setItem(PRIS_REPLIE_CLE, alertesPrisReplie ? '1' : '0'); } catch { /* navigation privée */ } dire(); };
    dire(); tete.append(b);
  }
  sec.append(tete);
  for (const a of lignes) corps.append(ligneAlerteVue(a));
  sec.append(corps);
  return sec;
}
// les trois états en tête, chacun un filtre (un second clic revient à « Toutes »)
function rendreSegmentsAlertes(fg) {
  const box = $('#aSegments'); if (!box) return;
  const nb = { urgent: 0, fond: 0, pris: 0, critique: 0 };
  for (const a of alertesCache) { const s = sectionAlerte(a); nb[s]++; if (s === 'urgent' && a.gravite === 'critique') nb.critique++; }
  const defs = [['', 'Toutes', alertesCache.length, ''], ['urgent', 'À traiter', nb.urgent, nb.critique ? 'critique' : (nb.urgent ? 'alerte' : 'ok')],
    ['fond', 'De fond', nb.fond, 'fond'], ['pris', 'Prises en charge', nb.pris, 'pris']];
  const focus = document.activeElement && box.contains(document.activeElement) ? document.activeElement.dataset.val : null;
  box.textContent = '';
  for (const [val, lib, n, niv] of defs) {
    const b = elt('button', 'a-seg'); b.type = 'button'; b.dataset.val = val; b.dataset.niveau = niv;
    b.setAttribute('aria-pressed', String(fg === val));
    b.append(elt('strong', null, fmtNb(n)), elt('span', null, lib));
    b.onclick = () => { const s = $('#aGravite'); if (s) { s.value = (fg === val) ? '' : val; rendreAlertes(alertesCache); } };
    box.append(b);
    if (focus === val) b.focus({ preventScroll: true });
  }
}
// ouvrir la liste des alertes en cours (onglet « En cours »), au besoin sur un état : 'pris', 'urgent'…
function voirAlertesEnCours(etatVoulu) {
  const g = $('#aGravite'); if (g && etatVoulu != null) g.value = etatVoulu;
  basculerVue('alertes');
  if (window.PhareAlertes) window.PhareAlertes.montrer('a');
  if (etatVoulu != null) rendreAlertes(alertesCache);
}
function rendreAlertes(as) {
  alertesCache = fusionnerAcquittements(as || []);
  // onglet Alertes (liste filtrable complète, acquittées comprises)
  // (« acquittees », l'ancien nom du filtre, reste compris : la recherche, d'anciens liens)
  if ($('#aGravite') && $('#aGravite').value === 'acquittees') $('#aGravite').value = 'pris';
  const fg = $('#aGravite') ? $('#aGravite').value : '';
  const fSite = $('#aSite') ? $('#aSite').value : '';
  const fFam = $('#aFamille') ? $('#aFamille').value : '';
  const fTxt = $('#aTexte') ? $('#aTexte').value.trim().toLowerCase() : '';
  const fGrp = $('#aGroupe') ? $('#aGroupe').value : '';
  // « depuis 3 min » vieillit, mais pas assez vite pour justifier de refaire la
  // liste toutes les 3 s : l'empreinte ignore volontairement cette durée — et
  // la « valeur » mesurée (latence d'un contrôle…), jamais affichée, qui
  // changeait à chaque passage et faisait tout reconstruire.
  // (au mur, les lignes s'écrivent autrement : entrer ou sortir du mode télé les refait)
  const auMur = document.documentElement.classList.contains('mode-tele');
  // (le jour compte aussi : « prise en charge il y a 8 j » change à minuit)
  if (!aChange('alertes', JSON.stringify(alertesCache, (k, v) => (k === 'valeur' ? undefined : v)) + '|' + [fg, fSite, fFam, fTxt, fGrp, auMur, new Date().toDateString()].join('|'))) return;
  const vives = alertesCache.filter(a => !a.acquitte);
  const acq = alertesCache.filter(a => a.acquitte);
  // l'état choisi : une section (à traiter, de fond, prises en charge), ou un ancien filtre
  const parGravite = !fg ? alertesCache
    : fg === 'vives' ? alertesCache.filter(a => sectionAlerte(a) !== 'pris')
      : (fg === 'critique' || fg === 'alerte') ? alertesCache.filter(a => a.gravite === fg)
        : alertesCache.filter(a => sectionAlerte(a) === fg);
  const liste = parGravite.filter(a =>
    (!fSite || (fSite === SANS_SITE ? !a.cibleSite : a.cibleSite === fSite)) &&
    (!fFam || familleAlerte(a) === fFam) &&
    (!fTxt || texteAlerte(a).includes(fTxt)));
  const h = $('#alertes');
  if (h) {
    majFiltresAlertes();
    rendreSegmentsAlertes(fg);
    const focus = noterFocus(h);
    h.textContent = '';
    // la sélection ne garde que ce qui est affiché et encore à acquitter
    alertesSelectionnables = liste.filter(a => !a.acquitte).map(a => a.id);
    const cochables = new Set(alertesSelectionnables);
    for (const id of [...alertesSelection]) if (!cochables.has(id)) alertesSelection.delete(id);
    if (!liste.length) {
      const v = document.createElement('p'); v.className = 'sd-attente';
      if (alertesCache.length) {
        v.append(document.createTextNode('Aucune alerte dans cette sélection. '));
        const b = document.createElement('button'); b.type = 'button'; b.className = 'lien-txt'; b.textContent = 'Effacer les filtres';
        b.onclick = viderFiltresAlertes;
        v.append(b);
      } else v.textContent = 'Aucune alerte active — tout est opérationnel.';
      h.append(v);
    } else if (fGrp === 'site' || fGrp === 'type') {
      h.append(enteteListeAlertes());
      for (const g of groupesAlertes(liste, fGrp)) h.append(blocGroupeAlertes(g));
    } else {
      // (12/11) trois sections : à traiter, de fond, prises en charge
      h.append(enteteListeAlertes());
      for (const [cle, titre] of SECTIONS_ALERTES) {
        const l = liste.filter(a => sectionAlerte(a) === cle);
        if (l.length) h.append(blocSectionAlertes(cle, titre, l));
      }
    }
    rendreFocus(h, focus);
    majSelectionAlertes();
    // l'onglet « En cours » porte ce qui attend quelqu'un (à traiter et de fond)
    const attente = alertesCache.filter(a => sectionAlerte(a) !== 'pris').length;
    const cpt = $('#alertesCompte');
    if (cpt) { cpt.textContent = attente ? String(attente) : ''; cpt.hidden = !attente; cpt.title = attente ? attente + ' alerte' + (attente > 1 ? 's' : '') + ' en attente, ' + (alertesCache.length - attente) + ' prise' + (alertesCache.length - attente > 1 ? 's' : '') + ' en charge' : ''; }
    const info = $('#aInfo');
    if (info) {
      info.textContent = '';
      if (liste.length !== alertesCache.length) {
        // un filtre masque des alertes : le dire, et offrir d'en sortir
        const nomFg = { vives: 'en attente', critique: 'critiques', alerte: 'non critiques' }[fg];
        info.append(liste.length + ' alerte' + (liste.length > 1 ? 's' : '') + (nomFg ? ' ' + nomFg : '') + ' affichée' + (liste.length > 1 ? 's' : '') + ' sur ' + alertesCache.length + ' · ');
        const b = elt('button', 'lien-txt', 'Tout afficher'); b.type = 'button'; b.onclick = viderFiltresAlertes;
        info.append(b);
      }
    }
  }
  // « À traiter », sur la vue d'ensemble : l'URGENT seulement (12/11). Les alertes
  // « de fond » (un système hors support, un certificat expiré de longue date)
  // et les prises en charge occupaient le haut de la liste : elles se lisent
  // dessous, repliées. Au mur, l'état arrive déjà sans alertes de fond.
  const une = $('#alertesUneListe');
  if (une) {
    const focusUne = noterFocus(une);
    une.textContent = '';
    const carte = $('#alertesUne');
    // (lot 67, « ça doit être prioritaire, une alerte mondiale ») : une panne mondiale en tête
    const mondiale = (a) => /^infra-SVC-/.test(String(a.type || '')) ? 1 : 0;
    const urgentes = vives.filter(a => !a.fond).sort((x, y) => mondiale(y) - mondiale(x)), deFond = vives.filter(a => a.fond);
    const niv = urgentes.some(a => a.gravite === 'critique') ? 'critique' : (urgentes.length ? 'alerte' : 'ok');
    if (carte) carte.dataset.niveau = niv;
    $('#alertesUneCompte').textContent = urgentes.length ? `(${urgentes.length})` : '';
    const voir = $('#alertesUneVoir');
    if (!urgentes.length) {
      const v = document.createElement('p'); v.className = 'au-ok';
      v.textContent = deFond.length ? 'Rien d’urgent à traiter.'
        : (acq.length ? `Aucune alerte en attente — ${acq.length} alerte(s) acquittée(s), prises en charge.` : 'Tout est opérationnel — aucune alerte active.');
      une.append(v);
      if (voir) { voir.hidden = !(auMur && acq.length); if (auMur && acq.length) voir.textContent = 'Voir les acquittées'; }
    } else {
      for (const a of urgentes.slice(0, 8)) une.append(ligneAlerte(a));
      const reste = urgentes.length - 8;
      if (voir) {
        const bouts = [];
        if (reste > 0) bouts.push('+ ' + reste + ' autre(s)');
        if (auMur && acq.length) bouts.push(acq.length + ' acquittée(s)');
        if (bouts.length) { voir.hidden = false; voir.textContent = bouts.join(' · ') + ' — tout voir'; } else { voir.hidden = true; }
      }
    }
    rendreFocus(une, focusUne);
    // ce qui n'est pas urgent, sous la liste (pas au mur)
    const suite = $('#alertesUneSuite');
    if (suite) {
      suite.textContent = '';
      if (!auMur && deFond.length) {
        const det = document.createElement('details'); det.className = 'au-fond';
        det.open = !!rendreAlertes.fondOuvert;
        det.addEventListener('toggle', () => { rendreAlertes.fondOuvert = det.open; });
        const hs = deFond.filter(a => a.type === 'hors-support').length, autres = deFond.length - hs;
        const sum = document.createElement('summary');
        const st = document.createElement('strong'); st.textContent = 'De fond (' + deFond.length + ')';
        sum.append(st, ' — ' + [hs ? hs + (hs > 1 ? ' systèmes hors support' : ' système hors support') : '',
          autres ? autres + (autres > 1 ? ' certificats ou échéances dépassés' : ' certificat ou échéance dépassé') : ''].filter(Boolean).join(', ') + ' : rien ne presse, rien ne s’arrange seul');
        det.append(sum);
        for (const a of deFond) det.append(ligneAlerte(a));
        suite.append(det);
      }
      if (!auMur && acq.length) {
        const vieux = acq.filter(a => a.acquitte && a.acquitte.le && Date.now() - new Date(a.acquitte.le) > 7 * 86400000).length;
        const b = document.createElement('button'); b.type = 'button'; b.className = 'au-pris';
        const st = document.createElement('strong'); st.textContent = acq.length + (acq.length > 1 ? ' prises en charge' : ' prise en charge');
        b.append(st, vieux ? ' — dont ' + vieux + ' depuis plus de 7 jours, à revoir' : ' — toutes de moins de 7 jours');
        b.title = 'Voir les alertes prises en charge';
        b.onclick = () => voirAlertesEnCours('pris');
        suite.append(b);
      }
    }
  }
}
if ($('#aGravite')) $('#aGravite').addEventListener('change', () => rendreAlertes(alertesCache));
if ($('#alertesUneVoir')) $('#alertesUneVoir').onclick = () => voirAlertesEnCours();
for (const id of ['aSite', 'aFamille', 'aGroupe']) {
  const el = $('#' + id);
  if (!el) continue;
  el.addEventListener('change', () => {
    // le regroupement est une préférence de lecture : retenue sur ce poste
    if (id === 'aGroupe') { try { localStorage.setItem(GROUPE_ALERTES_CLE, el.value); } catch { /* navigation privée */ } }
    rendreAlertes(alertesCache);
  });
}
if ($('#aTexte')) $('#aTexte').addEventListener('input', () => rendreAlertes(alertesCache));
if ($('#aToutes')) $('#aToutes').addEventListener('change', () => {
  const on = $('#aToutes').checked;
  for (const id of alertesSelectionnables) { if (on) alertesSelection.add(id); else alertesSelection.delete(id); }
  majSelectionAlertes();
});
if ($('#aAcquitterSel')) $('#aAcquitterSel').onclick = () => ouvrirDialogueAcqLot(alertesCache.filter(a => alertesSelection.has(a.id)));
if ($('#aViderSel')) $('#aViderSel').onclick = () => { alertesSelection.clear(); majSelectionAlertes(); };
{
  const g = $('#aGroupe');
  if (g) {
    let v = window.__groupeAuto || '';
    if (!v) { try { v = localStorage.getItem(GROUPE_ALERTES_CLE) || ''; } catch { v = ''; } }
    if (['', 'site', 'type'].includes(v)) g.value = v;
  }
}

/* ---- plan d'un site : qui est quoi, et dans quel état ---- */
const numIp = (ip) => { try { return ip.split('.').map(n => +n).reduce((x, y) => x * 256 + y, 0); } catch { return 0; } };
let sitePlanCourant = null;   // le réseau que visent les gestes (renommer, relever…)
let sitePlanOrigine = null;   // le site ouvert : son bâtiment se retrouve par son adresse
let reseauPlan = 'tous';      // dans un bâtiment : 'tous', ou le sous-réseau de l'onglet choisi
let planBatiment = false;     // vue « tout le bâtiment » (plusieurs réseaux) à l'écran

// o.reseau : ouvrir directement l'onglet d'un réseau du bâtiment
function ouvrirPlanSite(site, o) {
  // la bulle d'un port appartient au plan d'UN site
  if (!sitePlanCourant || !site || sitePlanCourant.cidr !== site.cidr) { fermerBullePort(false); saisieDependance = null; }
  sitePlanCourant = site; sitePlanOrigine = site;
  reseauPlan = (o && o.reseau) || 'tous';
  // (lot 95, « depuis la page des switchs, aller dans la vue du bâtiment ») o.retour : la page d'où l'on vient — le bouton du
  // haut y ramène (« ← Machines ») au lieu de la carte ; o.ip : le switch à mettre en évidence dans le plan
  planRetourVers = (o && o.retour) || 'carte';
  majBoutonRetourPlan();
  planSwitchVise = (o && o.ip) ? { ip: String(o.ip), jusqua: Date.now() + 6000, defile: false } : null;
  // (lot 231, « depuis la carte, la vue d'un bâtiment s'ouvre parfois tout en bas de la page ») la page gardait la hauteur de la
  // vue d'avant (la carte descendue sur sa liste de sites) : venue d'une autre page, la vue du bâtiment part d'en haut — un
  // changement d'onglet de réseau, à l'intérieur du bâtiment, ne bouge rien
  const venuDAilleurs = $('#vuePlan').hidden;
  basculerVue('plan');
  if (venuDAilleurs) window.scrollTo(0, 0);
  rendrePlanSite();
  chargerMachines().then(() => rendrePlanSite());
}
let planRetourVers = 'carte';
let planSwitchVise = null;   // { ip, jusqua, defile } : le switch qu'on est venu voir, entouré quelques secondes
const LIBELLE_RETOUR = { carte: 'Carte', machines: 'Machines', alertes: 'Alertes', ensemble: 'Vue d’ensemble', securite: 'Sécurité', services: 'Services en ligne', releve: 'Relevé réseau', plan: 'Plan du site' };
/* (lot 183) la bascule « Plan | Branchements » en haut du plan d'un site : l'état des boutons, et le choix gardé pour le compte */
// (lot 251) sur la page d'un datacenter, « Plan | Hyperviseurs » (data-dc) ; ailleurs « Plan | Branchements ». Le choix est gardé à
// part pour les datacenters (« plan-dc »)
function majBasculePlan(vue, visible, dc) {
  const g = $('#planVues'); if (!g) return;
  g.hidden = !visible;
  for (const b of g.querySelectorAll('button[data-vue]')) {
    b.setAttribute('aria-pressed', b.dataset.vue === vue ? 'true' : 'false');
    if (b.dataset.vue !== 'plan') b.hidden = !!dc !== (b.dataset.dc === '1');
  }
}
if ($('#planVues')) $('#planVues').addEventListener('click', (e) => {
  const b = e.target.closest('button[data-vue]'); if (!b || b.getAttribute('aria-pressed') === 'true') return;
  vuePrefs(sitePlanOrigine && sitePlanOrigine.dc ? 'plan-dc' : 'plan', b.dataset.vue);
  if (sitePlanOrigine) rendrePlanSite();
});
function majBoutonRetourPlan() {
  const b = $('#planRetour'); if (!b) return;
  b.textContent = '← ' + (LIBELLE_RETOUR[planRetourVers] || 'Carte');
  b.title = 'Revenir à ' + (LIBELLE_RETOUR[planRetourVers] || 'la carte');
}
// le plan vient d'être (re)dessiné : le switch visé est entouré, et amené à l'écran la première fois
function appliquerSwitchVise() {
  const v = planSwitchVise; if (!v) return;
  const carte = [...document.querySelectorAll('#planCorps .plan-sw[data-ip]')].find(x => x.dataset.ip === v.ip);
  if (Date.now() >= v.jusqua) { planSwitchVise = null; if (carte) carte.classList.remove('plan-sw-vise'); return; }
  if (!carte) return;
  carte.classList.add('plan-sw-vise');
  if (!v.defile) { v.defile = true; try { carte.scrollIntoView({ block: 'center', behavior: 'smooth' }); } catch { carte.scrollIntoView(); } }
  clearTimeout(appliquerSwitchVise.minuteur);
  appliquerSwitchVise.minuteur = setTimeout(appliquerSwitchVise, Math.max(50, v.jusqua - Date.now() + 50));
}
// la page où l'on est : le retour d'une vue ouverte depuis elle (la fiche, la liste…)
function vueAppelante() {
  if ($('#vuePlan') && !$('#vuePlan').hidden) return planRetourVers;   // déjà sur un plan : son retour reste le même
  // (lot 119) depuis la fiche d'une machine : la vue d'où on l'avait ouverte
  if ($('#vueFiche') && !$('#vueFiche').hidden) return ficheRetourVers === 'plan' ? planRetourVers : ficheRetourVers;
  const o = document.querySelector('.onglet.actif');
  return (o && o.dataset.vue) || 'carte';
}
// le site (l'entrée de l'inventaire) où se trouve une machine : son plan est la vue du bâtiment
function siteDeMachine(m) {
  const c = m && (m.siteCidr || m.cidr);
  return c ? (sitesInventaire().find(s => s.cidr === c) || null) : null;
}
// (lot 258) … ou, pour un serveur (réseau des serveurs, DMZ, pare-feu du datacenter : pas de plan à eux), la page du
// datacenter nominal, qui les donne tous
function planDeMachine(m) {
  const s = siteDeMachine(m); if (s || !m) return s;
  const et = dernierEtat || {}, c = m.siteCidr || m.cidr;
  if (!(et.zonesServeurs || []).includes(c) && !/^data ?center/i.test(String(m.site || ''))) return null;
  const dcs = sitesInventaire().filter(x => x.dc), nominal = (et.datacenters || []).find(x => x.role === 'nominal');
  return dcs.find(x => nominal && x.dc === nominal.cle) || dcs[0] || null;
}
// ouvre la vue du bâtiment de cette machine, elle en évidence ; faux si Phare n'a pas de plan pour son site
function voirBatiment(m, retour) {
  const s = planDeMachine(m); if (!s) return false;
  if (!$('#siteDetail').hidden) fermerSite();   // (le tiroir ouvert se referme : le plan est dessous)
  // (lot 258) un poste, une imprimante… : c'est le switch où il est branché que le plan met en évidence
  const sw = m.type !== 'Equipement reseau' && m.branchement && m.branchement.switchIp;
  ouvrirPlanSite(s, { ip: sw || m.ip, retour: retour || vueAppelante() });
  return true;
}
window.voirBatiment = voirBatiment;
const sitesInventaire = () => (dernierEtat && dernierEtat.inventaire && dernierEtat.inventaire.sites) || [];
// les onglets d'un bâtiment : le bâtiment entier, puis chaque réseau, avec son état
function rendreOngletsReseaux(bat) {
  const ong = $('#planReseaux'); if (!ong) return;
  ong.hidden = bat.length < 2;
  ong.textContent = '';
  if (bat.length < 2) return;
  const al = dernierEtat ? dernierEtat.alertes : [];
  const eqsDe = (l) => { const c = new Set(l.map(x => x.cidr)); return machinesCache.filter(m => c.has(m.siteCidr || m.cidr)); };
  const etatDe = (l) => {
    const v = alertesDuSite(l.length > 1 ? { reseaux: l } : l[0], al, eqsDe(l)).filter(a => !a.acquitte && !a.silence);
    return v.some(a => a.gravite === 'critique') ? 'critique' : (v.length ? 'alerte' : 'ok');
  };
  const onglet = (cle, lib, sous, etat) => {
    const b = document.createElement('button'); b.type = 'button'; b.className = 'pl-onglet';
    b.setAttribute('aria-pressed', String(reseauPlan === cle)); b.dataset.etat = etat;
    const g = document.createElement('span'); g.className = 'pl-o-g'; g.textContent = GLYPHE[etat] || '✓';
    const t = document.createElement('span'); t.className = 'pl-o-t'; t.textContent = lib;
    const d = document.createElement('span'); d.className = 'pl-o-d'; d.textContent = sous;
    b.append(g, t, d);
    b.onclick = () => { if (reseauPlan === cle) return; reseauPlan = cle; fermerBullePort(false); rendrePlanSite(); };
    ong.append(b);
  };
  onglet('tous', 'Tout le bâtiment', bat.length + ' réseaux · ' + eqsDe(bat).length + ' équipements', etatDe(bat));
  for (const x of bat) onglet(x.cidr, x.nom, x.cidr + ' · ' + eqsDe([x]).length, etatDe([x]));
}
window.ouvrirPlanSite = ouvrirPlanSite;

/* --- renommer un site ------------------------------------------------------
   Même mécanique que le dialogue d'acquittement : un formulaire posé sur la
   page, fermeture au clavier, focus piégé. */
let siteARenommer = null;
let renommeFocusAvant = null;
function ouvrirDialogueSite(site) {
  if (!site) return;
  siteARenommer = site;
  renommeFocusAvant = document.activeElement;
  $('#dlgSiteActuel').textContent = site.nom || site.cidr;
  $('#dlgSiteCidr').textContent = site.cidr + (site.nomManuel ? ' · nom choisi à la main' : ' · nom déduit de l’annuaire');
  $('#dlgSiteNom').value = site.nom || '';
  $('#dlgSiteErreur').hidden = true;
  $('#dlgSiteAuto').hidden = !site.nomManuel;
  $('#dlgSiteNonPhysique').checked = !!site.nonPhysique;   // (lot 289)
  // (lot 290) le site physique dont il fait partie : les sites physiques, sauf lui
  const selP = $('#dlgSitePartieDe'); selP.textContent = '';
  const oAucun = document.createElement('option'); oAucun.value = ''; oAucun.textContent = '— aucun, il reste à part —'; selP.append(oAucun);
  for (const x of sitesInventaire().filter(x => x && x.cidr && x.cidr !== site.cidr && !x.nonPhysique).slice().sort((a, b) => String(a.nom).localeCompare(String(b.nom), 'fr'))) {
    const o = document.createElement('option'); o.value = x.cidr; o.textContent = x.nom + ' (' + x.cidr + ')'; selP.append(o);
  }
  selP.value = site.partieDe || '';
  $('#dlgSitePartie').hidden = !site.nonPhysique;
  $('#voile').hidden = false;
  $('#dlgSite').hidden = false;
  setTimeout(() => { $('#dlgSite').classList.add('ouvert'); $('#voile').classList.add('ouvert'); $('#dlgSiteNom').focus(); $('#dlgSiteNom').select(); }, 10);
}
function fermerDialogueSite() {
  $('#dlgSite').classList.remove('ouvert');
  $('#voile').classList.remove('ouvert');
  $('#dlgSite').hidden = true;
  $('#voile').hidden = true;
  siteARenommer = null;
  if (renommeFocusAvant && renommeFocusAvant.focus) renommeFocusAvant.focus();
}
// nom : le nouveau nom, '' pour revenir au nom automatique, null s'il ne change pas
function envoyerRenommage(nom) {
  const s = siteARenommer; if (!s) return;
  if (nom !== null) {
    envoyerCommande({ type: 'renommer-site', cidr: s.cidr, nom, par: operateurMemorise() });
    // retour immédiat, sans attendre le prochain cycle du collecteur ; le nouveau
    // nom tient jusqu'à ce que le serveur le publie (06/11)
    if (nom) { s.nom = nom; s.nomManuel = true; sitesRenommes.set(s.cidr, { nom, le: Date.now() }); } else { s.nomManuel = false; sitesRenommes.delete(s.cidr); }
  }
  // (lot 289) « ce n'est pas un site physique » : envoyé seulement s'il change
  // (lot 290) et le site dont il fait partie
  const np = $('#dlgSiteNonPhysique').checked, pd = np ? $('#dlgSitePartieDe').value : '';
  if (np !== !!s.nonPhysique || pd !== (s.partieDe || '')) {
    envoyerCommande({ type: 'site-physique', cidr: s.cidr, physique: !np, partieDe: pd, par: operateurMemorise() });
    s.nonPhysique = np; if (pd) s.partieDe = pd; else delete s.partieDe;
  }
  fermerDialogueSite();
  if (sitePlanCourant && sitePlanCourant.cidr === s.cidr) { sitePlanCourant = s; rendrePlanSite(); }
  empreintes['sites'] = null;   // forcer le redessin du tableau des sites
}
if ($('#dlgSiteForm')) {
  $('#dlgSiteForm').addEventListener('submit', (ev) => {
    ev.preventDefault();
    const nom = $('#dlgSiteNom').value.trim();
    if (!nom) {
      const e = $('#dlgSiteErreur'); e.hidden = false; e.textContent = 'Indiquez un nom, ou revenez au nom automatique.';
      $('#dlgSiteNom').focus();
      return;
    }
    envoyerRenommage(nom === siteARenommer.nom ? null : nom);
  });
  $('#dlgSiteAuto').onclick = () => envoyerRenommage('');
  $('#dlgSiteNonPhysique').onchange = () => { $('#dlgSitePartie').hidden = !$('#dlgSiteNonPhysique').checked; };   // (lot 290)
  $('#dlgSiteAnnuler').onclick = fermerDialogueSite;
  $('#dlgSiteFermer').onclick = fermerDialogueSite;
  document.addEventListener('keydown', (ev) => {
    if ($('#dlgSite').hidden) return;
    if (ev.key === 'Escape') { ev.preventDefault(); fermerDialogueSite(); return; }
    if (ev.key !== 'Tab') return;
    const f = [...$('#dlgSite').querySelectorAll('button, input, select')].filter(x => !x.disabled && x.offsetParent !== null);
    if (!f.length) return;
    const premier = f[0], dernier = f[f.length - 1];
    if (ev.shiftKey && document.activeElement === premier) { ev.preventDefault(); dernier.focus(); }
    else if (!ev.shiftKey && document.activeElement === dernier) { ev.preventDefault(); premier.focus(); }
  });
}
if ($('#planRenommer')) $('#planRenommer').onclick = () => ouvrirDialogueSite(sitePlanCourant);
if ($('#planRetour')) $('#planRetour').onclick = () => basculerVue(planRetourVers);
if ($('#planRelever')) $('#planRelever').onclick = () => {
  if (!sitePlanCourant) return;
  // le bâtiment entier : chacun de ses réseaux
  const l = planBatiment ? batimentDe(sitePlanOrigine, sitesInventaire()) : [sitePlanCourant];
  for (const x of l) envoyerCommande({ type: 'scan', cidr: x.cidr });
  $('#planMeta').textContent = l.map(x => x.cidr).join(' · ') + ' · relevé lancé…';
};

/* Oublier un site FERMÉ, avec tout ce qui en dépend : ses sous-réseaux
   rattachés (Wi-Fi), ses machines et leurs alertes, son adresse sur la carte.
   Le geste se confirme d'un second clic dans les cinq secondes ; il se défait
   depuis « Sites oubliés », sous la carte des sites de l'accueil. */
const oubliSitesEnAttente = new Map();   // cidr -> échéance : masqué sans attendre le collecteur
function retirerSitesOublies(etat) {
  if (!oubliSitesEnAttente.size) return;
  const confirmes = new Set((etat.sitesOublies || []).map(s => s.cidr));
  for (const [cd, ech] of oubliSitesEnAttente) if (confirmes.has(cd) || Date.now() > ech) oubliSitesEnAttente.delete(cd);
  if (oubliSitesEnAttente.size && etat.inventaire && Array.isArray(etat.inventaire.sites)) {
    etat.inventaire.sites = etat.inventaire.sites.filter(s => !oubliSitesEnAttente.has(s.cidr));
  }
}
if ($('#planOublier')) {
  const b = $('#planOublier'), lib = 'Oublier ce site';
  let arme = 0, cidrArme = '';
  const desarmer = () => { clearTimeout(arme); arme = 0; cidrArme = ''; b.classList.remove('arme'); b.textContent = lib; };
  b.onclick = () => {
    const s = sitePlanCourant; if (!s) return;
    if (!arme || cidrArme !== s.cidr) {
      desarmer();
      const n = machinesCache.filter(m => (m.siteCidr || m.cidr) === s.cidr).length;
      b.classList.add('arme'); cidrArme = s.cidr;
      b.textContent = 'Confirmer : oublier ce site' + (n ? ' et ses ' + n + ' équipement' + (n > 1 ? 's' : '') : '') + ' ?';
      arme = setTimeout(desarmer, 5000);
      return;
    }
    desarmer();
    b.disabled = true; b.textContent = 'Retrait en cours…';
    Promise.resolve(envoyerCommande({ type: 'oublier-site', cidr: s.cidr, par: operateurMemorise() })).then(ok => {
      b.disabled = false; b.textContent = lib;
      if (!ok) { $('#planMeta').textContent = s.cidr + ' · le site n’a pas pu être oublié, réessayez'; return; }
      oubliSitesEnAttente.set(s.cidr, Date.now() + 120000);
      machinesCache = machinesCache.filter(m => (m.siteCidr || m.cidr) !== s.cidr);
      empreintes['sites'] = null;
      sitePlanCourant = null;
      basculerVue('carte');
      if (dernierEtat) sansSauter(() => rendre(dernierEtat));
    });
  };
}
/* Les sites oubliés, repliés sous la carte des sites de l'accueil, chacun
   avec de quoi le rétablir. */
const retablissementsEnAttente = new Set();
function rendreSitesOublies(liste) {
  const z = $('#acSitesOublies'); if (!z) return;
  liste = (liste || []).filter(s => s && s.cidr);
  for (const cd of [...retablissementsEnAttente]) if (!liste.some(s => s.cidr === cd)) retablissementsEnAttente.delete(cd);
  const sig = JSON.stringify(liste.map(s => [s.cidr, s.nom, s.machines, retablissementsEnAttente.has(s.cidr)]));
  if (z.dataset.sig === sig) return;
  z.dataset.sig = sig;
  const avant = z.querySelector('details');
  const ouvert = !!(avant && avant.open);
  z.textContent = '';
  z.hidden = !liste.length;
  if (!liste.length) return;
  const det = document.createElement('details'); det.open = ouvert;
  const som = document.createElement('summary');
  som.textContent = liste.length + (liste.length > 1 ? ' sites oubliés' : ' site oublié');
  const aide = document.createElement('span'); aide.className = 'acc-aide';
  aide.textContent = ' — établissements fermés, plus relevés ; « Rétablir » les fait revenir';
  som.append(aide); det.append(som);
  const ul = document.createElement('ul');
  for (const s of liste) {
    const li = document.createElement('li');
    const t = document.createElement('span'); t.className = 'so-nom'; t.textContent = s.nom || s.cidr;
    const quand = s.le ? new Date(s.le) : null, n = +s.machines || 0;
    const d = document.createElement('span'); d.className = 'so-detail';
    d.textContent = s.cidr + ((s.reseaux || []).length ? ' + ' + s.reseaux.join(', ') : '')
      + (quand && !isNaN(quand) ? ' · oublié le ' + quand.toLocaleDateString('fr-FR') : '') + (s.par ? ' par ' + s.par : '')
      + (n ? ' · ' + n + ' machine' + (n > 1 ? 's retirées' : ' retirée') : '');
    const b = document.createElement('button'); b.type = 'button'; b.className = 'so-retablir';
    const enCours = retablissementsEnAttente.has(s.cidr);
    b.textContent = enCours ? 'Rétabli : il revient au prochain relevé…' : 'Rétablir';
    b.disabled = enCours;
    b.onclick = () => {
      b.disabled = true; b.textContent = 'Rétablissement…';
      Promise.resolve(envoyerCommande({ type: 'retablir-site', cidr: s.cidr, par: operateurMemorise() })).then(ok => {
        if (ok) { retablissementsEnAttente.add(s.cidr); b.textContent = 'Rétabli : il revient au prochain relevé…'; }
        else { b.disabled = false; b.textContent = 'Rétablir'; }
      });
    };
    li.append(t, d, b); ul.append(li);
  }
  det.append(ul); z.append(det);
}

function etatEquip(m) {
  // (10/11) injoignable n'est jamais « ok » : alerte prise en charge = « pris »
  if (m.niveau && m.niveau !== 'ok') return m.niveau === 'critique' ? 'critique' : 'alerte';
  if (m.etat === 'injoignable') return (m.acquitte || m.silenceJusqua) ? 'pris' : 'critique';
  return (m.etat === 'ok' || m.niveau === 'ok') ? 'ok' : 'inconnu';
}
/* Rôle d'un équipement dans la hiérarchie du site, d'après la convention du
   parc : .150 routeur en amont, .231 switch maître, .232+ switchs secondaires. */
const ROLE_LIB = { routeur: 'Routeur', maitre: 'Switch maître', switch: 'Switch' };
/* Les ports d'un switch lu en SNMP (12/11) : ceux que Phare a lus, une case de
   la grille chacun — et non `ifNumber`, qui compte aussi les VLAN, les agrégats
   et la boucle locale (« 20 / 55 ports actifs » sur un 24 ports + 4 SFP). */
function nbPortsLus(sn) { return (sn && Array.isArray(sn.ports) && sn.ports.length) || (sn && sn.nbPorts) || 0; }
/* Un « switch » que seule la convention d'adressage (.231 à .237) désigne :
   ni SNMP, ni page d'administration, ni port ouvert, ni contrôleur UniFi ne le
   confirment (12/11, Avelgenwerzh : 10.10.35.234 et .237). */
function switchSuppose(m) {
  return ['switch', 'maitre'].includes(m.roleReseau) && !m.typeManuel && !m.unifi && !(m.snmp && m.snmp.atteignable)
    && !m.web && !m.ubnt && !(m.services && m.services.length);
}
/* Carte d'un switch sur le plan. Elle n'est plus UN bouton : son en-tête ouvre
   la fiche, et chaque case de la grille est un bouton à part entière, qui ouvre
   la bulle du port (un bouton ne peut pas en contenir d'autres). Un port
   inactif est une case VIDE, un port actif une case pleine : la forme dit
   l'état, la teinte ne fait qu'appuyer. */
// le modèle d'un switch sans sa marque, le mot « Switch », la référence du constructeur ni la version du
// logiciel (« HPE OfficeConnect Switch 1820 24G PoE+ (185W) J9983A », « 1920-8G Switch Software Version
// 5.20.99 », « UniFi Switch USW-48-PoE ») : au mur comme dans le tableau du plan ; entier au survol
const modeleCourt = (t) => String(t || '').replace(/^(HPE?|Aruba)\s+(OfficeConnect\s+)?/i, '').replace(/^UniFi\s+/i, '').replace(/\s+Software Version.*$/i, '')
  .replace(/\bSwitch\b/gi, ' ').replace(/\bJL?\d{3,4}[A-Z]\b/g, ' ').replace(/\s+/g, ' ').trim() || String(t || '');
function carteCommutateur(sw, interactif = true) {
  const carte = document.createElement('div'); carte.className = 'plan-sw'; carte.dataset.etat = etatEquip(sw);
  carte.dataset.ip = sw.ip;
  if (sw.roleReseau) carte.dataset.role = sw.roleReseau;
  // au mur (mode télé), une carte se regarde : ni fiche ni bulle de port
  const b = document.createElement(interactif ? 'button' : 'div'); b.className = 'psw-ouvrir';
  if (interactif) {
    b.type = 'button';
    b.title = 'Ouvrir la fiche de ' + (sw.nom || sw.ip);
    b.onclick = () => ouvrirHote(sw);
  }
  const h = document.createElement('div'); h.className = 'psw-tete';
  h.append(pastilleEtat(etatEquip(sw)));
  const n = document.createElement('strong'); n.textContent = sw.nom || sw.ip; h.append(n);
  if (ROLE_LIB[sw.roleReseau]) {
    const r = document.createElement('span'); r.className = 'psw-role'; r.textContent = ROLE_LIB[sw.roleReseau]; h.append(r);
  }
  b.append(h);
  const ip = document.createElement('div'); ip.className = 'psw-ip'; ip.textContent = sw.ip; b.append(ip);
  // (lot 200) la version SNMP employée par Phare, à côté de l'adresse (au survol : le détail, SNMPv3 compris)
  { const sP = snmpDe(sw); if (sP) { const sv = document.createElement('span'); sv.className = 'psw-snmp'; sv.textContent = sP.unifi ? ' · UniFi' : ' · SNMP ' + sP.v + (sP.v3 ? ' · v3 prêt' : ''); sv.title = snmpLong(sP); ip.append(sv); } }
  carte.append(b);
  const sn = sw.snmp;
  if (sn && sn.atteignable) {
    if (sn.sysDescr) { const d = document.createElement('div'); d.className = 'psw-modele'; const entier = String(sn.sysDescr).split(',')[0]; d.title = entier; d.textContent = modeleCourt(entier); b.append(d); }
    if (sn.nbPorts) {
      const p = document.createElement('div'); p.className = 'psw-ports'; p.textContent = (sn.portsActifs ?? '?') + ' / ' + nbPortsLus(sn) + ' ports actifs'; b.append(p);
      // le PoE du moment (02/11) : ce que le switch fournit, sur son budget
      // (UniFi : relu toutes les deux minutes ; HP : à la lecture détaillée)
      const poe = sw.poe, wpoe = (x) => String(Math.round(x * 10) / 10).replace('.', ',');
      const alimentes = new Set(((poe && poe.portsAlimentes) || []).map(Number));
      if (poe && poe.consoW != null) {
        const pct = poe.budgetW ? Math.min(100, Math.round(poe.consoW / poe.budgetW * 100)) : null;
        const pe = document.createElement('div'); pe.className = 'psw-poe'; pe.dataset.niveau = pct != null && pct >= 90 ? 'alerte' : 'ok';
        const t = document.createElement('span'); t.textContent = '⚡ PoE ' + wpoe(poe.consoW) + ' W' + (poe.budgetW ? ' / ' + wpoe(poe.budgetW) + ' W' : '');
        pe.append(t);
        if (pct != null) { const j = document.createElement('i'); j.className = 'psw-poe-jauge'; j.style.setProperty('--pct', pct + '%'); j.setAttribute('aria-hidden', 'true'); pe.append(j); }
        pe.title = alimentes.size + ' prise' + (alimentes.size > 1 ? 's' : '') + ' alimentée' + (alimentes.size > 1 ? 's' : '') + (pct != null ? ' · ' + pct + ' % du budget PoE' : '');
        b.append(pe);
      }
      const g = document.createElement('div'); g.className = 'psw-grille';
      g.setAttribute('role', 'group');
      g.setAttribute('aria-label', 'Ports de ' + (sw.nom || sw.ip) + ' : choisir un port pour voir ce qui y est branché');
      for (const pt of (sn.ports || [])) {
        const nomP = portCourt(pt.nom || ('port ' + pt.index));
        const enPoe = pt.operUp && (pt.poeW > 0 || alimentes.has(+pt.index));
        const txtPoe = enPoe ? ' · ⚡ PoE' + (pt.poeW ? ' ' + wpoe(pt.poeW) + ' W' : '') : '';
        if (!interactif) {
          const c = document.createElement('i'); c.className = 'psw-port'; c.dataset.up = pt.operUp ? '1' : '0'; c.dataset.index = pt.index;
          if (enPoe) c.dataset.poe = '1';
          c.title = nomP + (pt.operUp ? ' : actif' : ' : inactif') + txtPoe; g.append(c); continue;
        }
        const c = document.createElement('button'); c.type = 'button'; c.className = 'psw-port';
        c.dataset.up = pt.operUp ? '1' : '0'; c.dataset.index = pt.index;
        if (enPoe) c.dataset.poe = '1';
        c.title = nomP + (pt.operUp ? ' : actif' : ' : inactif') + txtPoe + ' — cliquer pour voir ce qui est branché';
        c.setAttribute('aria-label', nomP + (pt.operUp ? ', actif' : ', inactif'));
        c.setAttribute('aria-expanded', 'false');
        c.setAttribute('aria-controls', 'bullePort');
        c.onclick = (e) => { e.stopPropagation(); ouvrirBullePort(sw, pt, c); };
        g.append(c);
      }
      carte.append(g);
      // repères déjà connus (bouclage, petit switch caché, liaison) : posés tout
      // de suite si la lecture détaillée est en cache, sinon dès qu'elle arrive
      const enCache = detailsSwitchCache.get(sw.ip);
      if (enCache && enCache.d) marquerPortsSwitch(carte, enCache.d);
    }
  } else {
    // pas de lecture SNMP : ce qu'on sait quand même (modèle UniFi, réponse au
    // ping) plutôt qu'un « SNMP non disponible » qui ne disait rien
    const u = sw.unifi, bouts = [];
    if (u && u.modele) bouts.push(u.modele);
    if (sw.etat === 'ok') bouts.push('répond' + (sw.ms != null ? ' en ' + sw.ms + ' ms' : ''));
    else if (sw.etat === 'injoignable') {
      // (10/11) « depuis 09:54 », pas « depuis à 09:54 » ; et un appareil UniFi
      // déconnecté de son contrôleur n'est pas forcément éteint : on le dit
      const depuis = (iso) => 'depuis' + horodateCourt(iso).replace(/^ à /, ' ');
      if (sw.etatSource === 'unifi' && u) {
        bouts.push('déconnecté du contrôleur UniFi' + (u.vuLe ? ' ' + depuis(u.vuLe) : ''));
        if (+u.derriere || u.repondEncore) bouts.push(+u.derriere ? 'il fonctionne encore' : 'son adresse répond encore');
      } else bouts.push(sw.dernierVu ? 'ne répond plus ' + depuis(sw.dernierVu) : 'ne répond pas');
    }
    const d = document.createElement('div'); d.className = 'psw-modele'; d.textContent = bouts.join(' · ') || 'état inconnu'; b.append(d);
    if (!u) {
      const n = document.createElement('div'); n.className = 'psw-nonlu';
      if (switchSuppose(sw)) {
        n.textContent = 'switch supposé : seule son adresse le dit';
        n.title = 'Ni SNMP, ni page d’administration, ni port ouvert : rien d’autre que la convention d’adressage (.231 à .237) ne dit que c’est un switch. Si ce n’en est pas un, « Classer » dans sa fiche.';
      } else n.textContent = 'ports non lus (SNMP fermé à Phare)';
      b.append(n);
    }
  }
  return carte;
}

/* ---- le plan d'un site (refait le 02/11/2026) -------------------------------
   En tête, le VERDICT (en ordre, ou ce qui ne va pas et depuis quand) et les
   chiffres qui comptent ; à gauche la chaîne du réseau, du lien opérateur aux
   bornes Wi-Fi ; à droite les équipements, par famille, en tuiles serrées.
   Une machine non surveillée qui ne répond pas est le plus souvent ÉTEINTE (un
   PC le soir) : grise, pas un triangle rouge. Le même plan sert au mode télé
   (compact, sans boutons, l'équipement en défaut mis en avant). */
const TYPES_INFRA = new Set(['Routeur', 'Pare-feu', 'Equipement reseau', 'Borne Wi-Fi', 'Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Hyperviseur', 'NAS / stockage', 'Base de donnees', 'Serveur web', 'Onduleur', 'Interface de gestion', 'Appel malade']);
const RANG_PLAN = { critique: 0, alerte: 1, muet: 2, inconnu: 3, ok: 4, eteint: 5 };
const GLYPHE_PLAN = { ok: '✓', alerte: '!', critique: '✕', muet: '?', inconnu: '?', eteint: '' };
const LIB_PLAN = { ok: 'en ligne', alerte: 'en alerte', critique: 'en défaut', muet: 'ne répond pas', inconnu: 'état inconnu', eteint: 'éteint ou absent' };
function etatPlan(m) {
  if (m.niveau === 'critique') return 'critique';
  if (m.niveau === 'alerte') return 'alerte';
  if (m.horsService) return 'eteint';   // hors de ses heures de service (05/11)
  if (m.etat === 'injoignable') return m.surveille ? 'critique' : (TYPES_INFRA.has(m.type) ? 'muet' : 'eteint');
  return m.etat === 'ok' ? 'ok' : 'inconnu';
}
// sans le domaine d'un nom d'hôte (PO0154.FMT.local) ; une adresse IP, ou un
// nom d'appareil à espaces (« USW Flex 2.5G 5 »), reste entier
const nomCourt = (m) => {
  if (!m.nom) return m.ip;
  const n = String(m.nom);
  return (/^\d+(\.\d+){3}$/.test(n) || /\s/.test(n)) ? n : n.split('.')[0];
};
function ipDans(ip, cidr) {
  const [base, l] = String(cidr || '').split('/'); const n = +l;
  if (!ip || !base || !(n >= 0 && n <= 32)) return false;
  const masque = n === 0 ? 0 : (0xFFFFFFFF << (32 - n)) >>> 0;
  return ((numIp(String(ip)) & masque) >>> 0) === ((numIp(base) & masque) >>> 0);
}
// les alertes d'un site (ou de chaque réseau d'un bâtiment) : par son nom, son
// sous-réseau, ou l'adresse visée
function alertesDuSite(s, alertes, eqs) {
  const membres = s.reseaux || [s], ips = new Set((eqs || []).map(m => m.ip));
  return (alertes || []).filter(a => (a.cible && ips.has(a.cible)) ||
    membres.some(x => a.cibleSite === x.nom || a.cibleSite === x.cidr || (a.cible && ipDans(a.cible, x.cidr))));
}
/* ---- un bâtiment, plusieurs réseaux (02/11/2026) ---------------------------
   Des sites à la MÊME adresse — le siège : 10.10.1, .101 et .108, trois VLAN
   d'un même bâtiment — se montrent ENSEMBLE : un plan pour le bâtiment, et un
   onglet par réseau pour n'en voir qu'un. Rien à déclarer : c'est l'adresse
   donnée à chacun qui les réunit (un autre numéro de la rue, un autre bâtiment). */
function adresseExacte(s) {
  const ou = window.PhareAccueil && window.PhareAccueil.ouEst ? window.PhareAccueil.ouEst(s) : null;
  return ou && ou.exact ? String(ou.texte || '').trim().toLowerCase().replace(/\s+/g, ' ') : '';
}
/* Un bâtiment à plusieurs réseaux, c'est la DG : des réseaux « serveurs » à la
   même adresse, derrière UN routeur, un VLAN chacun. Deux sites qui partagent
   une adresse (Lycée-KBZ et Golf-KBZ, Jarlot et ACT Morlaix) restent deux
   bâtiments, chacun son routeur (02/11). */
const reseauDG = (x) => !!x && x.type === 'serveurs';
function batimentDe(s, sites) {
  // (lot 171) un bâtiment DÉCLARÉ (« batiment » d'un site, depuis l'assistant ou config.json) réunit ses réseaux, quel que
  // soit leur type ; sinon, la règle d'avant : des réseaux « serveurs » à la même adresse postale exacte (la DG)
  const bat = s && String(s.batiment || '').trim().toLowerCase();
  if (bat) {
    const l = (sites || []).filter(x => String(x.batiment || '').trim().toLowerCase() === bat);
    if (!l.some(x => x.cidr === s.cidr)) l.push(s);
    return l.length > 1 ? l.sort((x, y) => numIp(x.cidr.split('/')[0]) - numIp(y.cidr.split('/')[0])) : [s];
  }
  const a = reseauDG(s) ? adresseExacte(s) : '';
  if (!a) return s ? [s] : [];
  const l = (sites || []).filter(x => reseauDG(x) && adresseExacte(x) === a);
  if (!l.some(x => x.cidr === s.cidr)) l.push(s);
  return l.length > 1 ? l.sort((x, y) => numIp(x.cidr.split('/')[0]) - numIp(y.cidr.split('/')[0])) : [s];
}
// le nom du bâtiment : ce que les noms ont en commun (« Siege »), sinon la rue
function nomBatiment(l) {
  if (l.length < 2) return l.length ? l[0].nom : '';
  if (String(l[0].batiment || '').trim()) return String(l[0].batiment).trim();   // (lot 171) le nom déclaré
  const mots = l.map(s => String(s.nom || '').split(/\s+/));
  const commun = [];
  for (let i = 0; i < mots[0].length; i++) {
    const w = mots[0][i];
    if (mots.every(m => (m[i] || '').toLowerCase() === w.toLowerCase())) commun.push(w); else break;
  }
  if (commun.length) return commun.join(' ');
  const ou = window.PhareAccueil && window.PhareAccueil.ouEst ? window.PhareAccueil.ouEst(l[0]) : null;
  return String((ou && ou.texte) || l[0].nom).replace(/,?\s*\d{5}\b.*$/, '');
}
// le « site » d'un bâtiment : ses réseaux, son nom, ce que l'un d'eux documente
function siteBatiment(l) {
  if (l.length < 2) return l[0];
  const doc = l.find(s => s.documente && (s.documente.lien || s.documente.box || s.documente.telephonie || s.documente.canaux));
  return Object.assign({}, l[0], { nom: nomBatiment(l), reseaux: l, documente: doc ? doc.documente : l[0].documente });
}
function tuileEquip(m, opts) {
  const et = etatPlan(m);
  const t = document.createElement(opts.interactif ? 'button' : 'div');
  t.className = 'ps-tuile'; t.dataset.etat = et; t.dataset.ip = m.ip;
  if (opts.interactif) { t.type = 'button'; t.onclick = () => ouvrirHote(m); }
  if (opts.focus && opts.focus === m.ip) t.classList.add('ps-focus');
  const p = document.createElement('span'); p.className = 'ps-p'; p.dataset.etat = et; p.textContent = GLYPHE_PLAN[et];
  const tx = document.createElement('span'); tx.className = 'ps-t';
  const n = document.createElement('span'); n.className = 'ps-nom'; n.textContent = nomCourt(m);
  const i = document.createElement('span'); i.className = 'ps-ip'; i.textContent = m.ip;
  tx.append(n, i); t.append(p, tx);
  if (m.surveille) { const s = document.createElement('span'); s.className = 'ps-etoile'; s.textContent = '★'; s.title = 'Surveillé en continu'; t.append(s); }
  const mt = m.metriques;
  if (mt && mt.disponible && mt.ramPct != null && et !== 'eteint') { const k = document.createElement('span'); k.className = 'ps-metr'; k.textContent = mt.ramPct + ' %'; k.title = 'Mémoire utilisée'; t.append(k); }
  // dans un bâtiment, le réseau (VLAN) de l'équipement
  const rz = opts.nomsReseaux ? opts.nomsReseaux[m.siteCidr || m.cidr] : '';
  t.title = (m.nom || m.ip) + ' — ' + beau(m.type || 'Hôte') + ' · ' + LIB_PLAN[et] + (rz ? ' · réseau ' + rz : '') + (m.reseau ? ' · ' + m.reseau : '') + (m.surveille ? ' · surveillé' : '');
  return t;
}
const elt = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
/* Le VLAN d'une interface du routeur, d'après la convention de la FMT (02/11) :
   172.16.X = VLAN 100, la téléphonie ; sur un site, son réseau = VLAN 1 et son
   Wi-Fi = VLAN 22 ; à la DG (bâtiment de réseaux « serveurs », un seul
   routeur), le VLAN porte le numéro du réseau : 10.10.101 = VLAN 101. */
const estDG = (bat) => !!bat && bat.length > 1 && bat.every(reseauDG);
// (lot 170) les numéros viennent du profil réseau (FMT : téléphonie 100, site 1, Wi-Fi 22) ; inconnus, ils ne s'écrivent pas
function vlanDe(m, s, dg, batiment) {
  const ip = String(m.ip || ''), vl = profilReseau().vlans || {};
  if (estIpTelephonie(ip)) return { n: telProfil().vlan != null ? +telProfil().vlan : null, role: 'téléphonie' };
  if (dg) {
    const net = (batiment || []).find(x => ipDans(ip, x.cidr));
    return { n: +ip.split('.')[2], role: net ? net.nom : (m.reseau || 'réseau') };
  }
  if (ipDans(ip, s.cidr)) return { n: vl.site != null ? +vl.site : null, role: 'réseau du site' };
  if (/wi-?fi/i.test(m.reseau || '')) return { n: vl.wifi != null ? +vl.wifi : null, role: 'Wi-Fi' };
  return { n: null, role: m.reseau || 'autre réseau' };
}
// le routeur opérateur : une case, une ligne par interface (VLAN, adresse, état)
function carteRouteur(routeurs, s, opts) {
  const ets = routeurs.map(etatPlan);
  const pire = ets.includes('critique') || ets.includes('muet') ? 'critique' : (ets.includes('alerte') ? 'alerte' : (ets.every(e => e === 'ok') ? 'ok' : 'inconnu'));
  const carte = elt('div', 'plan-sw ps-routeur'); carte.dataset.etat = pire; carte.dataset.role = 'routeur';
  if (routeurs.some(r => r.ip === opts.focus)) carte.classList.add('ps-focus');
  const h = elt('div', 'psw-tete'); h.append(pastilleEtat(pire === 'inconnu' ? 'inconnu' : pire), elt('strong', null, (routeurs.find(r => r && r.nomAdressage) || {}).nomAdressage || 'Routeur opérateur') /* (ADRIA, modification locale) le nom déclaré de l'équipement */, elt('span', 'psw-role', 'Routeur'));
  carte.append(h);
  carte.append(elt('div', 'psw-modele', routeurs.length > 1 ? 'un seul appareil · ' + routeurs.length + ' interfaces' : 'interface du site'));
  const ul = elt('ul', 'ps-vlans'), dg = estDG(opts.batiment);
  const lignes = routeurs.map(r => ({ r, v: vlanDe(r, s, dg, opts.batiment) })).sort((a, b) => (a.v.n == null) - (b.v.n == null) || (a.v.n || 0) - (b.v.n || 0) || numIp(a.r.ip) - numIp(b.r.ip));
  for (const { r, v } of lignes) {
    const e = etatPlan(r), li = elt('li'); li.dataset.etat = e;
    const b = elt(opts.interactif ? 'button' : 'div', 'ps-vlan');
    if (opts.interactif) { b.type = 'button'; b.onclick = () => ouvrirHote(r); b.title = 'Ouvrir la fiche de ' + r.ip; }
    if (r.ip === opts.focus) li.classList.add('ps-focus-l');
    b.append(elt('span', 'ps-v-glyphe', GLYPHE_PLAN[e] || '?'), elt('span', 'ps-vlan-n', v.n != null ? 'VLAN ' + v.n : ''),
      elt('span', 'ps-vlan-ip', r.ip), elt('span', 'ps-vlan-role', v.role),
      elt('span', 'ps-vlan-etat', r.etat === 'ok' ? (r.ms != null && r.ms >= 0 ? r.ms + ' ms' : 'répond') : (r.surveille ? 'ne répond pas' : 'sans réponse au relevé')));
    // (13/11, « moi je ping le 10.10.101.153 et 10.10.108.153 ») une interface NON surveillée n'est pas
    // suivie en continu : son état est celui du dernier relevé de son réseau — on ne le dit pas au présent
    if (r.etat !== 'ok' && !r.surveille) li.title = 'Interface non surveillée : elle n’a pas répondu au dernier relevé de son réseau (elle n’est pas suivie en continu). Pour la suivre, « Surveiller » dans sa fiche.';
    li.append(b); ul.append(li);
  }
  carte.append(ul);
  return carte;
}
/* Qui est branché sur qui — à partir du routeur (la box) :
   1. UniFi : chaque appareil donne la MAC de son amont et le port où il y est branché ;
   2. LLDP des switchs lus en SNMP : leurs voisins (adresse, MAC) et le port local ;
   3. la prise vue dans les tables MAC (`branchement`), pour une borne d'une autre marque ;
   4. à défaut, la convention : le switch maître (.231) derrière la box, les
      autres switchs (.232…) derrière lui — dit « d'après l'adressage ».
   Le reste est rangé à part (« câblage non lu ») plutôt que placé au hasard. */
function arbreReseau(routeurs, commut, bornes, details, grouperAmonts) {
  const noeuds = [...commut, ...bornes];
  const parIp = new Map(noeuds.map(m => [m.ip, m]));
  const parMac = new Map(); for (const m of noeuds) if (m.mac) parMac.set(String(m.mac).toLowerCase(), m);
  // (12/11) La MAC d'un switch que Phare ne lit pas (SNMP fermé) est souvent
  // connue de son voisin : la table LLDP d'un switch lu la donne. C'est elle que
  // les bornes UniFi donnent pour leur amont — sans elle, les 50 bornes
  // d'Avelgenwerzh restaient en « câblage non lu », sous quatre switchs vides.
  for (const d of (details || new Map()).values()) for (const v of ((d && d.voisins) || [])) {
    const m = v.ip ? parIp.get(v.ip) : null, k = v.mac ? String(v.mac).toLowerCase() : '';
    if (m && k && !parMac.has(k)) parMac.set(k, m);
  }
  const ipsR = new Set(routeurs.map(r => r.ip));
  const adj = new Map(), portDe = new Map(), estime = new Set();
  const lier = (a, b, portSurA) => {
    if (!a || !b || a === b) return;
    if (!adj.has(a)) adj.set(a, new Set()); if (!adj.has(b)) adj.set(b, new Set());
    adj.get(a).add(b); adj.get(b).add(a);
    if (portSurA && !portDe.has(a + '>' + b)) portDe.set(a + '>' + b, portSurA);
  };
  /* (lot 103, Tigwen : « les bornes en bas du schéma, tu me dis qu'elles sont branchées sur le SW1507 directement ») Le contrôleur
     UniFi ne connaît pas un switch HP : il place tout ce qui est derrière lui sur le port du switch UniFi qui y mène (« SW1507
     port 46 »). Or un port n'a qu'UN câble : quand un switch connu est branché sur ce port, tout ce que le contrôleur y place est
     DERRIÈRE ce switch. On range donc ces appareils sous lui, sans numéro de prise (le contrôleur ne la connaît pas). Deux switchs
     sur la même prise (SW1503 et SW1506, port 31) : l'un est derrière l'autre, on ne sait pas dans quel sens — rien n'est déplacé. */
  const avalDe = new Map();
  for (const m of noeuds) {
    const b = m.branchement;
    if (m.type !== 'Equipement reseau' || !b || b.source !== 'unifi' || b.cache || !b.switchIp) continue;
    const k = b.switchIp + '|' + b.port;
    if (!avalDe.has(k)) avalDe.set(k, []);
    avalDe.get(k).push(m.ip);
  }
  for (const m of noeuds) {
    const u = m.unifi;
    if (u && u.uplinkMac) { const p = parMac.get(String(u.uplinkMac).toLowerCase()); if (p) lier(p.ip, m.ip, u.uplinkPort != null ? 'port ' + u.uplinkPort : ''); }
    const br = m.branchement;
    if (br && br.switchIp && parIp.has(br.switchIp) && !br.cache) {
      const av = (br.source === 'unifi' && +br.partage > 1) ? (avalDe.get(br.switchIp + '|' + br.port) || []) : [];
      if (av.length === 1 && av[0] !== m.ip && parIp.has(av[0])) lier(av[0], m.ip, '');   // derrière le switch branché sur cette prise
      else lier(br.switchIp, m.ip, portCourt(br.port));
    }
  }
  for (const [ip, d] of (details || new Map())) {
    if (!d || !parIp.has(ip)) continue;
    const nomPort = (ifx) => { const p = (d.ports || []).find(x => +x.index === +ifx); return p ? portCourt(p.nom) : ''; };
    for (const v of (d.voisins || [])) {
      const cible = (v.ip && ipsR.has(v.ip)) ? 'R' : (((v.ip && parIp.get(v.ip)) || (v.mac && parMac.get(String(v.mac).toLowerCase())) || {}).ip);
      if (!cible) continue;
      lier(ip, cible, nomPort(v.ifIndex));
      if (v.portDistant && cible !== 'R' && !portDe.has(cible + '>' + ip)) portDe.set(cible + '>' + ip, portCourt(v.portDistant));
    }
  }
  const maitre = commut.find(m => m.roleReseau === 'maitre');
  if (!adj.has('R')) {
    const racinesU = commut.filter(m => m.unifi && !m.unifi.uplinkMac);
    for (const m of (maitre ? [maitre] : (racinesU.length ? racinesU : commut.slice(0, 1)))) { lier('R', m.ip, ''); if (m !== maitre && !(m.unifi && !m.unifi.uplinkMac)) estime.add(m.ip); }
  }
  /* (13/11, Prat-Maria : « je n'ai pas qu'un switch pour ce site ») Un appareil UniFi dit
     la MAC de son amont ; quand c'est celle d'un switch que Phare ne lit pas (SNMP fermé,
     MAC inconnue), il partait en « câblage non lu ». Il se range désormais sous cet amont,
     une ligne « switch non identifié » par MAC (à l'écran ; le mur garde ses cartes). */
  if (grouperAmonts) {
    const parAmont = new Map();
    for (const m of noeuds) {
      const k = m.unifi && m.unifi.uplinkMac ? String(m.unifi.uplinkMac).toLowerCase() : '';
      if (!k || parMac.has(k) || adj.has(m.ip)) continue;
      if (!parAmont.has(k)) parAmont.set(k, []);
      parAmont.get(k).push(m);
    }
    for (const [k, ms] of parAmont) {
      // le constructeur, d'après un appareil connu du même préfixe (8c:85:c1… : Aruba)
      const tousEqs = Array.isArray(grouperAmonts) ? grouperAmonts : noeuds;
      const fab = (tousEqs.find(n => n.mac && n.fabricant && String(n.mac).toLowerCase().slice(0, 8) === k.slice(0, 8)) || {}).fabricant || '';
      const id = 'mac:' + k;
      parIp.set(id, { ip: id, mac: k, pseudo: 'amont', type: 'Equipement reseau', nom: 'Switch non identifié', fabricant: String(fab).split(',')[0].trim(), dessous: ms });
      lier('R', id, '');
      for (const m of ms) lier(id, m.ip, m.unifi.uplinkPort != null ? 'port ' + m.unifi.uplinkPort : '');
    }
  }
  // parcours depuis le routeur : les switchs d'abord, les plus gros d'abord
  const poids = (ip) => { const m = parIp.get(ip); return m ? ((m.type === 'Borne Wi-Fi') * 1000 - nbPortsLus(m.snmp)) : 0; };
  const enfants = new Map(), vu = new Set(['R']), file = ['R'];
  while (file.length) {
    const a = file.shift();
    const vs = [...(adj.get(a) || [])].filter(b => !vu.has(b) && parIp.has(b)).sort((x, y) => poids(x) - poids(y) || numIp(x) - numIp(y));
    for (const b of vs) { vu.add(b); if (!enfants.has(a)) enfants.set(a, []); enfants.get(a).push(b); file.push(b); }
  }
  const inconnus = [];
  for (const m of noeuds) {
    if (vu.has(m.ip)) continue;
    // un switch HP du site sans lecture : derrière le maître, d'après l'adressage
    if (maitre && vu.has(maitre.ip) && m.type === 'Equipement reseau' && !m.unifi) {
      vu.add(m.ip); estime.add(m.ip); if (!enfants.has(maitre.ip)) enfants.set(maitre.ip, []); enfants.get(maitre.ip).push(m.ip);
    }
    // (13/11, Prat-Maria) sans switch maître (pas de .231) : TOUS les switchs du site sans lecture
    // derrière la box, d'après l'adressage — le premier seul y était, les autres « câblage non lu »
    else if (!maitre && m.type === 'Equipement reseau' && !m.unifi) {
      vu.add(m.ip); estime.add(m.ip); if (!enfants.has('R')) enfants.set('R', []); enfants.get('R').push(m.ip);
    } else inconnus.push(m);
  }
  return { enfants, portDe, estime, parIp, inconnus };
}
// les branches sous un appareil : ses switchs (une carte chacun, et leurs
// propres branches), puis ses bornes groupées, chacune avec son port
function rendreBranches(ipParent, arbre, opts) {
  const ids = arbre.enfants.get(ipParent) || [];
  if (!ids.length) return null;
  const box = elt('div', 'ps-enfants');
  const nomP = ipParent === 'R' ? 'la box' : nomCourt(arbre.parIp.get(ipParent) || { ip: ipParent });
  const ou = (ip) => {
    const port = arbre.portDe.get(ipParent + '>' + ip);
    if (arbre.estime.has(ip)) return 'derrière ' + nomP + ', d’après l’adressage';
    return ipParent === 'R' ? 'branché sur la box' : (port ? 'sur le ' + (port.startsWith('port ') ? port : 'port ' + port) + ' de ' + nomP : 'branché sur ' + nomP);
  };
  const ms = ids.map(i => arbre.parIp.get(i)).filter(Boolean);
  for (const m of ms.filter(x => x.type !== 'Borne Wi-Fi')) {
    const n = elt('div', 'ps-n');
    const lb = elt('span', 'ps-branche', '↳ ' + ou(m.ip));
    if (lienLent(m)) { const k = elt('span', 'ps-lent', debitMbs(m.unifi.uplinkVitesse)); k.title = 'Câble à ' + debitMbs(m.unifi.uplinkVitesse) + ' au lieu de 1 Gb/s : câble, prise ou port à vérifier'; lb.append(' ', k); }
    n.append(lb);
    // au mur, une carte pour ce qui compte ; le reste en tuile (et la box des usagers, la sienne)
    const c = m.pseudo === 'usagers' ? carteBoxUsagers(m) : (opts.tele && etatPlan(m) === 'ok' && m.ip !== opts.focus ? tuileEquip(m, opts) : carteCommutateur(m, opts.interactif));
    if (opts.focus === m.ip) c.classList.add('ps-focus');
    n.append(c);
    const sous = rendreBranches(m.ip, arbre, opts);
    if (sous) n.append(sous);
    box.append(n);
  }
  const bo = ms.filter(x => x.type === 'Borne Wi-Fi');
  if (bo.length) {
    const n = elt('div', 'ps-n ps-n-bornes');
    n.append(elt('strong', 'ps-n-titre', '📶 ' + bo.length + (bo.length > 1 ? ' bornes Wi-Fi' : ' borne Wi-Fi')));
    const g = elt('div', 'ps-tuiles');
    for (const m of bo.sort((a, b) => RANG_PLAN[etatPlan(a)] - RANG_PLAN[etatPlan(b)] || numIp(a.ip) - numIp(b.ip))) {
      const t = tuileEquip(m, opts);
      const port = arbre.portDe.get(ipParent + '>' + m.ip);
      if (port) { const k = elt('span', 'ps-port', port.replace(/^port /, 'p.')); k.title = 'Branchée sur le ' + (port.startsWith('port ') ? port : 'port ' + port) + ' de ' + nomP; t.append(k); }
      if (lienLent(m)) { const k = elt('span', 'ps-lent', debitMbs(m.unifi.uplinkVitesse)); k.title = 'Câble à ' + debitMbs(m.unifi.uplinkVitesse) + ' au lieu de 1 Gb/s : câble, prise ou port à vérifier'; t.append(k); }
      const cl = +(m.unifi && m.unifi.clients);
      if (cl) { const k = elt('span', 'ps-metr', cl + ' cl.'); k.title = cl + ' appareil' + (cl > 1 ? 's' : '') + ' connecté' + (cl > 1 ? 's' : ''); t.append(k); }
      g.append(t);
    }
    n.append(g); box.append(n);
  }
  return box;
}
/* La box d'un réseau usagers (12/11, « mettre les réseaux usager sur la carto des
   sites ») : posée sous la prise du switch où le contrôleur UniFi la voit. Le
   réseau des résidents et des usagers non professionnels, sur le VLAN 29, n'est
   ni relevé ni surveillé : une carte en pointillés, sans état. */
function carteBoxUsagers(m) {
  // (13/11) une box par prise : elle porte tous les réseaux usagers vus derrière elle
  const rs = m.reseauxU && m.reseauxU.length ? m.reseauxU : [{ r: m.reseauU || {}, ici: m.ici, ip: m.ip }];
  const r = rs[0].r;
  const carte = elt('div', 'plan-sw ps-box-usagers'); carte.dataset.ip = m.ip;
  const b = elt('div', 'psw-ouvrir');
  const h = elt('div', 'psw-tete'); h.append(elt('span', 'ps-n-ic', '🏠'), elt('strong', null, 'Box usagers'), elt('span', 'psw-role', vlanUsagersDe(r)));
  b.append(h, elt('div', 'psw-ip', rs.length > 1 ? rs.length + ' réseaux derrière cette prise' : m.ip),
    elt('div', 'psw-modele', rs.map(x => x.r.cidr || '').join(' · ') + ' · ' + m.ici + ' appareil' + (m.ici > 1 ? 's' : '') + ' vu' + (m.ici > 1 ? 's' : '') + ' ici ces 7 jours'),
    elt('div', 'psw-nonlu', 'box Orange à part : ni relevée ni surveillée'));
  carte.append(b);
  carte.title = 'Le réseau des résidents et des usagers non professionnels (VLAN 29), sur une box Orange à part';
  return carte;
}
/* Les DATACENTERS (12/11) : les serveurs sont hébergés chez Asten, en double — le
   nominal à Gouesnou, le secours à Brest — et le cluster SimpliVity les déplace de
   l'un à l'autre. Aucune machine n'a donc l'adresse d'un datacenter : son plan
   montre son routeur Orange et la route des sites, son nœud SimpliVity, l'arbitre
   du cluster, l'autre datacenter ; à droite, ce qu'ils hébergent ensemble. */
function machinesDatacenter(s) {
  const et = dernierEtat || {}, dc = (et.datacenters || []).find(x => x.cle === s.dc);
  const ips = new Set([dc && dc.noeud && dc.noeud.ip, et.arbitreDc].filter(Boolean));
  return machinesCache.filter(m => ips.has(m.ip));
}
function corpsDatacenter(s, opts) {
  const et = dernierEtat || {}, dcs = et.datacenters || [], route = et.routeDc || {};
  const dc = dcs.find(x => x.cle === s.dc) || {}, autre = dcs.find(x => x.cle !== s.dc);
  const parIp = (ip) => ip ? machinesCache.find(m => m.ip === ip) : null;
  const heure = (iso) => iso ? new Date(iso).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : '';
  const grille = elt('div', 'ps-grille');
  const res = elt('section', 'ps-reseau'); res.append(elt('h3', 'ps-h', 'Datacenter ' + (dc.role || '')));
  const chaine = elt('div', 'ps-chaine');
  const ligne = (ic, titre, sous, n) => {
    n = n || elt('div', 'ps-n ps-n-lien');
    const t = elt('div', 'ps-n-t'); t.append(elt('strong', null, titre)); if (sous) t.append(elt('span', 'ps-n-sous', sous));
    n.append(elt('span', 'ps-n-ic', ic), t); return n;
  };
  // le routeur Orange : celui qui répond au 2e saut vers un site achemine le trafic
  const r = dc.routeur || {};
  const etatRoute = !route.connue ? 'route des sites pas encore relevée' : (dc.porteTrafic ? 'achemine le trafic des sites (vu à ' + heure(route.le) + ')' : 'en attente : le trafic passe par ' + (route.dc || 'l’autre datacenter'));
  chaine.append(ligne('🌐', 'Routeur Orange' + (r.nom ? ' · ' + r.nom : ''), [r.ip, r.ref ? 'réf. ' + r.ref : '', etatRoute].filter(Boolean).join(' · ')));
  // son nœud SimpliVity (suivi par son contrôleur OmniStack), puis l'arbitre
  const boite = (titre, m, absent) => {
    const b = elt('div', 'ps-n ps-n-bornes'); b.append(elt('strong', 'ps-n-titre', titre));
    if (m) { const g = elt('div', 'ps-tuiles'); g.append(tuileEquip(m, opts)); b.append(g); } else b.append(elt('span', 'ps-n-sous', absent));
    return b;
  };
  const n = dc.noeud || {};
  chaine.append(boite('Nœud ' + [n.simplivity, n.nom, n.esx].filter(Boolean).join(' · '), parIp(n.ip), 'contrôleur OmniStack ' + (n.ip || '?') + ' absent de l’inventaire'));
  chaine.append(boite('Arbitre du cluster, à la DG', parIp(et.arbitreDc), 'ARBITER ' + (et.arbitreDc || '') + ' absent de l’inventaire'));
  // l'autre datacenter
  if (autre) {
    const sa = sitesInventaire().find(x => x.dc === autre.cle);
    const b = elt(opts.interactif && sa ? 'button' : 'div', 'ps-n ps-n-lien ps-n-autre');
    if (b.tagName === 'BUTTON') { b.type = 'button'; b.onclick = () => ouvrirPlanSite(sa); }
    chaine.append(ligne('⇄', (dc.role === 'secours' ? 'Nominal : ' : 'Secours : ') + autre.nom,
      (autre.porteTrafic ? 'achemine le trafic des sites' : 'prêt à prendre le relais') + (b.tagName === 'BUTTON' ? ' · voir son plan' : ''), b));
  }
  res.append(chaine);
  // ce qu'ils hébergent ensemble : les zones de serveurs, la DMZ, la gestion
  const eq = elt('section', 'ps-equip'); eq.append(elt('h3', 'ps-h', 'Hébergé sur les deux datacenters'));
  const sitesI = sitesInventaire();
  const zones = [...new Set([...(et.zonesServeurs || []), ...sitesI.filter(x => !x.dc && (x.type === 'datacenter' || x.type === 'dmz')).map(x => x.cidr)])];
  for (const z of zones) {
    const ms = machinesCache.filter(m => m.cidr === z || m.siteCidr === z);
    if (!ms.length) continue;
    const site = sitesI.find(x => x.cidr === z);
    const f = elt('div', 'ps-fam ps-fam-dc'), h = elt('h4');
    // toutes ses machines, comme les familles du plan d'un site (12/11, « pourquoi je
    // ne vois pas les serveurs ? ») : celles qui ont un souci d'abord, les éteintes
    // repliées quand elles sont nombreuses ; au mur, seulement ce qui ne va pas
    const l = ms.slice().sort((a, b) => RANG_PLAN[etatPlan(a)] - RANG_PLAN[etatPlan(b)] || numIp(a.ip) - numIp(b.ip));
    const c = { ok: 0, critique: 0, alerte: 0, muet: 0, eteint: 0 };
    for (const m of l) { const e = etatPlan(m); if (e in c) c[e]++; }
    const enDmz = [].concat(profilReseau().dmz || []).some(c => c === z || ipDans(String(z).split('/')[0], c));   // (lot 170) d'après le profil
    h.append(elt('span', null, site ? site.nom : (enDmz ? 'DMZ' : 'Serveurs')), elt('span', 'ps-f-n', String(l.length)),
      elt('span', 'ps-f-sous', [z, c.ok ? c.ok + ' en ligne' : '', c.critique ? c.critique + ' en défaut' : '', c.alerte ? c.alerte + ' à surveiller' : '',
        c.muet ? c.muet + (c.muet > 1 ? ' muets' : ' muet') : '', c.eteint ? c.eteint + ' éteint' + (c.eteint > 1 ? 's' : '') : ''].filter(Boolean).join(' · ')));
    f.append(h);
    const allumes = opts.tele ? l.filter(m => !['ok', 'eteint'].includes(etatPlan(m))) : l.filter(m => etatPlan(m) !== 'eteint');
    const eteints = opts.tele ? [] : l.filter(m => etatPlan(m) === 'eteint');
    if (allumes.length) { const g = elt('div', 'ps-tuiles'); for (const m of allumes) g.append(tuileEquip(m, opts)); f.append(g); }
    if (eteints.length) {
      const g = elt('div', 'ps-tuiles'); for (const m of eteints) g.append(tuileEquip(m, opts));
      if (eteints.length > 8 && opts.interactif) { const d = elt('details', 'ps-eteints'); d.append(elt('summary', null, eteints.length + ' éteints ou absents'), g); f.append(d); }
      else f.append(g);
    }
    eq.append(f);
  }
  eq.append(elt('p', 'ps-dc-note', 'Le cluster SimpliVity déplace ces machines d’un datacenter à l’autre : elles ne sont rattachées à aucun des deux. Si l’un tombe, l’autre prend le relais.'));
  grille.append(res, eq);
  return grille;
}
/* ---- le réseau d'un site : un TABLEAU EN ARBRE (12/11, refait le 13/11/2026) ----
   Sa demande, sur le plan de DIME : « le plan du site est bizarre ici, il y en a
   plusieurs pareil […] tu peux refaire entièrement la vue de la carto à l'intérieur
   des sites ». Puis, sur la version en cadres du 12/11 : « ça ne fait pas trop
   ergonomique pour l'œil, tu peux arranger la dispo, mais sinon c'est vraiment pas
   mal ». Les cadres en escalier — un par appareil, de largeurs inégales, les détails
   loin du nom — laissent place à UN tableau, dans le langage de la vue Machines et de
   la liste des alertes : une ligne par appareil, sous celui sur lequel il est branché
   (l'arbre se lit au retrait du nom et à ses fils fins), et des colonnes qui portent
   leur titre : branché sur (le port de l'appareil du dessus), modèle, ports actifs,
   PoE, prises (toujours cliquables). Chaque colonne prend la largeur de son contenu
   (sous-grille) : plus de vide entre un nom et ses détails. Les bornes d'un switch
   tiennent en une ligne ; les box des usagers vues sur la MÊME prise aussi (RHJ :
   trois réseaux derrière le port 19, trois lignes pareilles). Le routeur porte ses
   interfaces et le VLAN 100 (« mets le VLAN 100 dans la partie routeur opérateur
   comme info en plus »). Dessous, les réseaux à part : la téléphonie — l'autocom du
   site ou celui dont il dépend, et ce qui dépend du sien : le schéma réseau, et ce
   qu'on déclare ici (« quel site dépend de qui niveau téléphonie ») —, les usagers
   dont la box n'est pas située, le câblage non lu. La carte d'un switch
   (carteCommutateur) est démontée pour garnir sa ligne : mêmes boutons, mêmes repères
   de ports, rien à refaire ailleurs. */
const numPort = (p) => { const m = String(p || '').match(/(\d+)\s*$/); return m ? +m[1] : 1e9; };
/* Les numéros de « box » du schéma réseau (12/11, sa remarque sur « box 0961649236 » à RHJ :
   « le numéro 09 ne correspond pas au routeur FMT des pros, il correspond à la box usagers :
   il faut l'enlever, pour ne pas induire en erreur — idem pour les autres sites »). Un numéro
   en 09 est celui de la box des usagers : il quitte la ligne du lien opérateur, et se dit
   avec le réseau usagers. */
function numerosBox(doc) {
  const tous = String((doc && doc.box) || '').split(/\s*[\/,;]\s*/).map(x => x.trim()).filter(Boolean);
  const usager = (n) => /^(\+33\s?|0)\s?9/.test(n);
  return { pro: tous.filter(n => !usager(n)), usagers: tous.filter(usager) };
}
const bornesDepliees = new Set();   // « site|switch » des groupes de bornes dépliés à la main
/* La téléphonie d'un site, d'après le schéma réseau (« ipbx » de chaque site), ce qu'on a
   DÉCLARÉ depuis Phare et les autocoms suivis : ceux qui sont ICI (leur site, ou la
   convention 172.16.<n>.1 pour le site 10.10.<n>.0/24), ceux dont le site DÉPEND (une
   déclaration passe avant le schéma), et le réseau attendu (172.16.<n>.0/24). */
function telephonieDuSite(s, tel, batiment) {
  // (à la DG, un seul réseau du bâtiment à l'écran : la téléphonie reste celle du bâtiment)
  const membres = batiment && batiment.length > 1 ? batiment : (s.reseaux || [s]), cidrs = new Set(membres.map(x => x.cidr));
  const nomsRef = membres.map(x => x.documente && x.documente.nom).filter(Boolean);
  // (lot 170) les modèles du profil réseau (FMT : site 10.10.{n}.0/24, autocom 172.16.{n}.1, téléphonie 172.16.{n}.0/24)
  const tp = telProfil();
  const numero = (x) => numeroModele(tp.site, x.cidr);
  const numeros = new Set(membres.map(numero).filter(Boolean));
  const tous = [].concat(tel || []).filter(Boolean);
  const ici = tous.filter(a => a.siteCidr ? cidrs.has(a.siteCidr)
    : (numeros.has(numeroModele(tp.autocom, a.ip)) || membres.some(x => ipDans(a.ip, x.cidr))));
  const declare = tous.filter(a => !ici.includes(a) && [].concat(a.declares || []).some(d => d && d.cidr && cidrs.has(d.cidr)));
  const dont = declare.length ? declare : tous.filter(a => !ici.includes(a) && [].concat(a.sites || []).some(n => nomsRef.includes(n)));
  const n = numero(membres[0]);
  return { ici, dont, declare, convention: formatModele(tp.reseau, n) };
}
// ce qui est raccordé à un autocom : d'abord les BÂTIMENTS de son site, quand le schéma réseau
// en nomme plusieurs sur sa fiche (13/11, « tout est indiqué dans l'onglet 2 » : « RHJ Quimper /
// Cap Logement / ACT ») ; puis les sites que le schéma nomme (un bouton vers leur plan quand
// ils sont à l'inventaire) et ce qu'on a déclaré depuis Phare — un site, ou un bâtiment sans
// réseau à lui. Un site déclaré pour un AUTRE autocom ne compte plus ici.
function dependantsAutocom(a, s, tous) {
  const membres = s.reseaux || [s], ici = new Set(membres.map(x => x.cidr));
  const nomsIci = new Set(membres.map(x => x.nom).concat([s.nom]));
  const inv = sitesInventaire(), vus = new Set(), liste = [];
  const duSite = [].concat(a.batiments || []).filter(Boolean).map(n => ({ nom: n, site: null, declare: null, batiment: true, schema: true }));
  const ailleurs = new Set();
  for (const b of [].concat(tous || [])) if (b && b !== a) for (const d of [].concat(b.declares || [])) if (d && d.cidr) ailleurs.add(d.cidr);
  for (const n of [].concat(a.sites || [])) {
    const x = inv.find(y => y.documente && y.documente.nom === n);
    if ((x && ici.has(x.cidr)) || (!x && nomsIci.has(n))) continue;   // le site de l'autocom lui-même
    if (x) { if (!vus.has(x.cidr) && !ailleurs.has(x.cidr)) { vus.add(x.cidr); liste.push({ nom: x.nom, site: x, declare: null }); } }
    else liste.push({ nom: n, site: null, declare: null });
  }
  for (const d of [].concat(a.declares || [])) {
    if (!d) continue;
    if (d.cidr) {
      if (ici.has(d.cidr) || vus.has(d.cidr)) continue;
      const x = inv.find(y => y.cidr === d.cidr);
      vus.add(d.cidr); liste.push({ nom: (x && x.nom) || d.nom || d.cidr, site: x || null, declare: d });
    } else if (d.nom && !liste.concat(duSite).some(p => String(p.nom).toLowerCase() === String(d.nom).toLowerCase())) liste.push({ nom: d.nom, site: null, declare: d, batiment: true });
  }
  return duSite.concat(liste.sort((p, q) => String(p.nom).localeCompare(String(q.nom), 'fr')));
}
const etatAutocom = (a) => a.etat === 'ok' ? 'ok' : (a.etat === 'alerte' ? 'alerte' : 'muet');
const ditAutocom = (a) => a.etat === 'ok' ? 'répond' : (a.etat === 'alerte' ? 'ne répond plus depuis le datacenter' : 'pas encore joint depuis le datacenter');
/* Ce qui dépend d'un autocom se DÉCLARE depuis le plan (13/11, « pour l'établissement RHJ,
   tu peux mettre les bâtiments qui sont connectés sur son autocom, car il y en a
   plusieurs » : le schéma réseau ne donne d'autocom ni à RHJ, ni aux sites qui se servent
   du sien). Le geste se voit tout de suite et RESTE vu jusqu'à ce que l'état le montre
   (une minute au plus), comme les autres gestes de la page (retoucherEtat). */
const dependancesIci = new Map();   // « autocom|cidr|nom » -> { autocom, cidr, nom, retirer, par, le }
let saisieDependance = null;        // le formulaire « Ajouter… » ouvert : { ip (l'autocom), choix, nom, le }
const cleDependance = (ip, d) => ip + '|' + (d.cidr || '') + '|' + (d.cidr ? '' : String(d.nom || '').trim().toLowerCase());
function retoucherTelephonie(etat) {
  if (!etat || !dependancesIci.size || !Array.isArray(etat.telephonie)) return etat;
  const t = Date.now();
  for (const [k, g] of dependancesIci) {
    const a = etat.telephonie.find(x => x.ip === g.autocom);
    if (!a || t - g.le > 60000) { dependancesIci.delete(k); continue; }
    // (déjà porté sur cet état-ci : s'y retrouver ne dit pas que le serveur l'a pris)
    if (g.sur === etat) continue;
    const liste = [].concat(a.declares || []).filter(Boolean);
    const y = liste.findIndex(d => cleDependance(a.ip, d) === k);
    if ((y >= 0) === !g.retirer) { dependancesIci.delete(k); continue; }   // l'état le montre : plus rien à forcer
    if (g.retirer) liste.splice(y, 1);
    else {
      // un site ne dépend que d'un autocom : il quitte l'autre
      if (g.cidr) for (const b of etat.telephonie) if (b !== a && b.declares) b.declares = [].concat(b.declares).filter(d => d && d.cidr !== g.cidr);
      liste.push({ cidr: g.cidr, nom: g.nom, par: g.par, le: new Date(g.le).toISOString() });
    }
    a.declares = liste; g.sur = etat;
  }
  return etat;
}
function declarerDependance(a, d, retirer) {
  const g = { autocom: a.ip, cidr: d.cidr || '', nom: String(d.nom || '').trim(), retirer: !!retirer, par: operateurMemorise(), le: Date.now() };
  return Promise.resolve(envoyerCommande({ type: 'autocom-dependant', autocom: g.autocom, cidr: g.cidr, nom: g.nom, retirer: g.retirer, par: g.par })).then(ok => {
    if (!ok) return false;
    dependancesIci.set(cleDependance(a.ip, g), g);
    if (dernierEtat) retoucherTelephonie(dernierEtat);
    if (!$('#vuePlan').hidden) rendrePlanSite();
    return true;
  });
}
// (la téléphonie déclarée change : le plan ouvert se redessine, voir chargerMachines)
const signatureTelephonie = () => ((dernierEtat && dernierEtat.telephonie) || []).map(a => a.ip + ':' + [].concat(a.declares || []).map(d => (d && (d.cidr || d.nom)) || '').join(',')).join(';');
function schemaReseau(c) {
  const { s, doc, routeurs, commut, arbre, usagersApart, autresR, vusIci, opts } = c;
  const tousTel = [].concat(opts.telephonie || []).filter(Boolean);
  const tel = telephonieDuSite(s, tousTel, opts.batiment);
  const boite = elt('div', 'sr'), table = elt('div', 'sr-table');
  const annexes = elt('div', 'sr-annexes');
  // les titres des colonnes (retirés plus bas quand le site n'a aucun switch à montrer)
  const entete = elt('div', 'sr-entete'); entete.setAttribute('aria-hidden', 'true');
  for (const [t, aide] of [['Équipement', ''], ['Branché sur', 'Le port de l’appareil du dessus sur lequel celui-ci est branché'], ['Modèle', ''],
    ['Ports actifs', 'Les ports où quelque chose est branché, sur ceux que Phare a lus'], ['PoE', 'Ce que le switch fournit en PoE, sur son budget'],
    ['Prises', 'Une case par port : un clic dit ce qui y est branché']]) {
    const k = elt('span', t === 'PoE' ? 'sr-e-casse' : null, t); if (aide) k.title = aide; entete.append(k);
  }
  table.append(entete); boite.append(table);
  // une ligne : ses fils (l'arbre, dans le retrait du nom), qui elle est, sur quel port du
  // dessus elle est branchée ; puis ses cellules, aux colonnes du tableau
  const ligne = (genre, fils, port) => {
    const l = elt('div', 'sr-ligne'); l.dataset.genre = genre; l.style.setProperty('--sr-n', fils.length);
    if (fils.length) {
      const f = elt('span', 'sr-fils'); f.setAttribute('aria-hidden', 'true');
      for (const t of fils) { const g = elt('span', 'sr-g'); g.dataset.t = t; f.append(g); }
      l.append(f);
    }
    const qui = elt('div', 'sr-qui'), sur = elt('div', 'sr-sur');
    if (port) sur.append(port);
    l.append(qui, sur); table.append(l);
    return { l, qui };
  };
  const identite = (icone, nom, sous) => {
    const d = elt('div', 'sr-id'); d.append(elt('span', 'ps-n-ic', icone), elt('strong', null, nom));
    if (sous) d.append(elt('span', 'sr-sous', sous));
    return d;
  };
  const large = (l, contenu) => { const d = elt('div', 'sr-large'); if (typeof contenu === 'string') { d.classList.add('sr-texte'); d.textContent = contenu; } else d.append(contenu); l.append(d); return d; };
  const lent = (m) => { const k = elt('span', 'ps-lent', debitMbs(m.unifi.uplinkVitesse)); k.title = 'Câble à ' + debitMbs(m.unifi.uplinkVitesse) + ' au lieu de 1 Gb/s : câble, prise ou port à vérifier'; return k; };
  const pluriel = (n, un, des) => n + ' ' + (n > 1 ? des : un);

  // 1. le lien opérateur, tel que le schéma réseau le documente
  const nBox = numerosBox(doc);
  const avecLien = !!(doc && (doc.lien || nBox.pro.length || doc.passerelle));
  if (avecLien) {
    const { l, qui } = ligne('lien', [], null);
    qui.append(identite('🌐', 'Lien opérateur'));
    large(l, [doc.lien, nBox.pro.length ? 'box ' + nBox.pro.join(' / ') : '', doc.passerelle ? 'passerelle ' + doc.passerelle : ''].filter(Boolean).join(' · '));
  }
  // le routeur est branché sur le lien, les switchs sur le routeur : un cran de plus à chaque fois
  const filsRouteur = avecLien ? ['f'] : [], sousRouteur = avecLien ? ['b'] : [];

  // 2. le routeur opérateur : ses interfaces, et le VLAN 100 en information
  const typeS = (s.reseaux ? s.reseaux[0] : s).type;
  const dejaTel = routeurs.some(r => estIpTelephonie(r.ip)) || estIpTelephonie(String((s.reseaux ? s.reseaux[0] : s).cidr).split('/')[0]);
  const avecVlan100 = !dejaTel && (typeS === 'site' || typeS === 'serveurs') && (tel.convention || autresR.length || tel.ici.length || tel.dont.length);
  /* (16/11, ses précisions) Le « type » du schéma réseau disait aussi la TÉLÉPHONIE : « PLUG » — le
     boîtier d'Orange (« PBX Plug ») qui raccorde l'ancien autocom du site au réseau IP, branché sur
     le routeur — et les CANAUX Business Talk IP : le nombre d'appels simultanés vers l'extérieur.
     Le serveur les donne à part (documente.telephonie, documente.canaux) ; ils se disent avec la
     téléphonie du site, plus avec le lien opérateur. */
  const plugTel = !!(doc && doc.telephonie === 'plug'), canauxTel = +(doc && doc.canaux) || 0;
  const ligneVlan100 = () => {
    const a = tel.ici[0] || tel.dont[0];
    const li = elt('li', 'sr-vlan-tel'); li.dataset.etat = a && a.etat === 'alerte' ? 'alerte' : 'info';
    const b = elt(opts.interactif ? 'button' : 'div', 'ps-vlan');
    const nomA = a ? String(a.site || a.nom || '').replace(/^Autocom\s+/, '') : '';
    b.append(elt('span', 'ps-v-glyphe', '☎'), elt('span', 'ps-vlan-n', 'VLAN 100'),
      elt('span', 'ps-vlan-ip', (autresR[0] && autresR[0].r.cidr) || tel.convention || '—'), elt('span', 'ps-vlan-role', 'téléphonie'),
      elt('span', 'ps-vlan-etat', (!a ? (plugTel ? 'autocom du site, sur PLUG Orange' : 'autocom non documenté') : (tel.ici.length ? 'autocom du site' : 'autocom de ' + nomA) + (a.etat === 'ok' ? ' ✓' : (a.etat === 'alerte' ? ' : ne répond plus' : '')))
        + (canauxTel ? ' · ' + canauxTel + (canauxTel > 1 ? ' canaux' : ' canal') : '')));
    if (opts.interactif) {
      b.type = 'button'; b.title = 'La téléphonie du site : son autocom, qui en dépend';
      b.onclick = () => { const k = annexes.querySelector('.sr-tel'); if (k) k.scrollIntoView({ behavior: 'smooth', block: 'center' }); };
    }
    li.append(b); return li;
  };
  if (routeurs.length) {
    const carte = carteRouteur(routeurs, s, opts);
    const { l, qui } = ligne('routeur', filsRouteur, null);
    // (13/11) La ligne ne se teinte que pour une interface SURVEILLÉE en défaut. Une interface non
    // surveillée qui ne répond pas est « muette » : grise, sur sa propre ligne, comme partout ailleurs
    // sur le plan (« plus de triangles rouges » pour ce qu'on ne surveille pas) — quand le verdict de
    // la page dit que tout est en ordre, la ligne du routeur ne dit pas l'inverse (la DG, dont deux
    // interfaces de secours sont muettes ; Prat ar Rouz, routeur muet « normal »). Le mur garde sa carte.
    const etsR = routeurs.map(etatPlan), muettes = etsR.filter(e => e === 'muet').length;
    const etatR = etsR.includes('critique') ? 'critique' : (etsR.includes('alerte') ? 'alerte' : (etsR.includes('ok') ? 'ok' : (muettes ? 'muet' : 'inconnu')));
    l.classList.add('plan-sw', 'ps-routeur'); l.dataset.etat = etatR; l.dataset.role = 'routeur';
    // (« Routeur opérateur » le dit déjà : pas d'étiquette « ROUTEUR » à côté)
    const tete = carte.querySelector('.psw-tete'), role = tete.querySelector('.psw-role'); if (role) role.remove();
    const pastille = tete.querySelector('.pastille'); if (pastille) pastille.replaceWith(pastilleEtat(etatR === 'muet' ? 'inconnu' : etatR));
    qui.append(tete);
    if (routeurs.length > 1) {
      const k = elt('span', 'sr-sous', routeurs.length + ' interfaces' + (muettes && etatR !== 'muet' ? ' · ' + muettes + (muettes > 1 ? ' muettes' : ' muette') : ''));
      k.title = 'Un seul appareil : une interface par réseau (VLAN)' + (muettes ? ' — ' + muettes + ' interface' + (muettes > 1 ? 's' : '') + ' non surveillée' + (muettes > 1 ? 's' : '') + ' ne répond' + (muettes > 1 ? 'ent' : '') + ' pas' : '');
      qui.append(k);
    }
    const ul = carte.querySelector('.ps-vlans');
    if (avecVlan100) ul.append(ligneVlan100());
    large(l, ul);
  } else {
    const { l, qui } = ligne('vide', filsRouteur, null);
    qui.append(identite('?', 'Routeur du site non identifié'));
    if (avecVlan100) { const ul = elt('ul', 'ps-vlans'); ul.append(ligneVlan100()); large(l, ul); }
  }

  // 3. l'arbre du câblage : chaque switch sous celui sur lequel il est branché
  const ligneSwitch = (m, fils, port) => {
    const carte = carteCommutateur(m, opts.interactif);
    const { l, qui } = ligne('switch', fils, port);
    l.classList.add('plan-sw'); l.dataset.ip = m.ip; l.dataset.etat = carte.dataset.etat;
    if (carte.dataset.role) l.dataset.role = carte.dataset.role;
    const ouvrir = carte.querySelector('.psw-ouvrir');
    const pris = (sel) => { const x = ouvrir.querySelector(sel); if (x) x.remove(); return x; };
    const mo = pris('.psw-modele'), nonLu = pris('.psw-nonlu'), jauge = pris('.psw-poe'); pris('.psw-ports');
    // (un appareil sans nom porte son adresse pour nom : pas deux fois)
    if (!m.nom) pris('.psw-ip');
    // (dans l'arbre, le switch maître est celui d'où tout part : son étiquette tient en un mot)
    const role = ouvrir.querySelector('.psw-role'); if (role && m.roleReseau === 'maitre') { role.title = role.textContent; role.textContent = 'maître'; }
    qui.append(ouvrir);
    if (lienLent(m)) qui.append(lent(m));
    const g = carte.querySelector('.psw-grille'), sn = m.snmp;
    if (!g) {
      // pas de prises lues : ce qu'on sait quand même, d'un trait (« répond en 3 ms · ports non lus »)
      const d = large(l, [mo ? mo.textContent : '', nonLu ? nonLu.textContent : ''].filter(Boolean).join(' · '));
      if (nonLu && nonLu.title) d.title = nonLu.title;
      return;
    }
    // le modèle sans sa marque (« HPE OfficeConnect Switch 1820 24G… », « UniFi Switch USW-48-PoE ») ; entier au survol
    const cM = elt('div', 'sr-modele');
    // (… et sans le mot « Switch » ni la référence du constructeur : « Aruba Instant On 1930 24G 4SFP/SFP+ Switch JL682A », « J9773A 2530-24G-PoEP Switch »)
    // (la carte du switch le raccourcit déjà — modeleCourt — et garde le modèle entier dans sa bulle)
    if (mo) { cM.title = mo.title || mo.textContent; cM.textContent = mo.textContent; }
    const cA = elt('div', 'sr-actifs'), nP = nbPortsLus(sn);
    cA.append(elt('b', null, String(sn.portsActifs ?? '?')), ' / ' + nP, elt('span', 'sr-lib', ' ports actifs'));
    cA.title = (sn.portsActifs ?? '?') + ' port' + (sn.portsActifs > 1 ? 's' : '') + ' où quelque chose est branché, sur ' + nP;
    const cP = elt('div', 'sr-poe'), poe = m.poe, w = (x) => String(Math.round(x * 10) / 10).replace('.', ',');
    if (poe && poe.consoW != null) {
      cP.append(elt('span', 'sr-lib', 'PoE '), w(poe.consoW) + (poe.budgetW ? ' / ' + w(poe.budgetW) : '') + ' W');
      if (jauge) { cP.dataset.niveau = jauge.dataset.niveau || 'ok'; cP.title = jauge.title; }
    } else { cP.append(elt('span', 'sr-rien', '—')); cP.title = 'Pas de PoE lu sur ce switch'; }
    // un gros switch (48 ports et ses SFP) : deux rangées égales, comme sa façade, tant que la place le permet
    const nG = g.childElementCount; if (nG > 30) g.style.maxWidth = (Math.ceil(nG / 2) * 19 - 4) + 'px';
    const cG = elt('div', 'sr-ports'); cG.append(g);
    l.append(cM, cA, cP, cG);
  };
  // la box des usagers : UNE ligne par prise, même quand plusieurs réseaux passent par elle
  const ligneBox = (m, fils, port) => {
    const rs = m.reseauxU && m.reseauxU.length ? m.reseauxU : [{ r: m.reseauU || {}, ici: m.ici, ip: m.ip }];
    const { l, qui } = ligne('usagers', fils, port);
    const id = identite('🏠', 'Box usagers', rs.length > 1 ? rs.length + ' réseaux' : '');
    if (rs.length === 1) id.append(elt('span', 'psw-ip', m.ip));
    qui.append(id);
    const d = elt('div', 'sr-texte sr-detail');
    d.append(elt('span', 'sr-etq', [...new Set(rs.map(x => vlanUsagersDe(x.r)))].join(', ')));
    for (const x of rs) {
      const k = elt('span', 'sr-res'); k.append(elt('code', null, x.r.cidr || ''), ' ' + (x.ici ? pluriel(x.ici, 'appareil', 'appareils') : 'aucun appareil'));
      k.title = 'Passerelle ' + x.ip + ' · ' + vusIci(x.ici); d.append(k);
    }
    d.append(elt('span', 'sr-note', 'box Orange à part' + (nBox.usagers.length ? ' (n° ' + nBox.usagers.join(' / ') + ')' : '') + ' · ni relevée ni surveillée'));
    large(l, d);
    l.title = 'Le réseau des résidents et des usagers non professionnels (VLAN 29), sur une box Orange à part';
  };
  // la passerelle d'un autre réseau qui se sert de la même plage, sur un autre VLAN (le déploiement de la DG)
  const lignePasserelle = (m, fils, port) => {
    const r = m.reseauU || {};
    const { l, qui } = ligne('usagers', fils, port);
    const id = identite('⇄', 'Passerelle'); id.append(elt('span', 'psw-ip', m.ip)); qui.append(id);
    const d = elt('div', 'sr-texte sr-detail');
    d.append(elt('span', 'sr-etq', 'VLAN ' + m.vlan + (m.vlanNom ? ' « ' + m.vlanNom + ' »' : '')),
      elt('span', 'sr-note', 'un autre réseau que celui des usagers, sur la même plage ' + (r.cidr || '') + ' · ni relevé ni surveillé'));
    large(l, d);
    l.title = 'Le contrôleur UniFi voit cette passerelle sur le VLAN ' + m.vlan + (m.vlanNom ? ' « ' + m.vlanNom + ' »' : '') + ' : ce n’est pas la box des usagers (VLAN 29)';
  };
  // un switch que Phare ne lit pas, connu seulement par la MAC que ses appareils UniFi donnent pour leur amont
  const ligneAmont = (m, fils) => {
    const { l, qui } = ligne('amont', fils, null);
    l.dataset.etat = 'inconnu';
    qui.append(identite('?', 'Switch non identifié', m.fabricant ? 'MAC ' + m.fabricant : ''));
    const nU = (m.dessous || []).length, nB = (m.dessous || []).filter(x => x.type === 'Borne Wi-Fi').length;
    const d = elt('div', 'sr-texte sr-detail');
    d.append(elt('span', 'sr-etq', 'MAC ' + m.mac),
      elt('span', null, nB === nU ? pluriel(nU, 'borne UniFi branchée dessus', 'bornes UniFi branchées dessus') : pluriel(nU, 'appareil UniFi branché dessus', 'appareils UniFi branchés dessus')),
      elt('span', 'sr-note', 'son adresse n’est pas connue de Phare : sans doute l’un des switchs du site, dont le SNMP est fermé'));
    large(l, d);
    l.title = 'Les appareils UniFi dessous donnent cette MAC pour leur amont. Phare ne sait pas à quelle adresse elle répond : il lui faudrait lire les switchs du site (SNMP), qui le diraient.';
  };
  const ligneBornes = (bo, fils, ipParent, nomP) => {
    const { l, qui } = ligne('bornes', fils, null);
    const en = bo.filter(m => m.etat === 'ok').length;
    qui.append(identite('📶', bo.length + (bo.length > 1 ? ' bornes Wi-Fi' : ' borne Wi-Fi'), en < bo.length ? en + ' en ligne' : ''));
    const portB = (m) => arbre.portDe.get(ipParent + '>' + m.ip) || '';
    const tuile = (m) => {
      const t = tuileEquip(m, opts), port = portB(m);
      if (port) { const k = elt('span', 'ps-port', port.replace(/^port /, 'p.')); k.title = 'Branchée sur le ' + (port.startsWith('port ') ? port : 'port ' + port) + ' de ' + nomP; t.append(k); }
      if (lienLent(m)) t.append(lent(m));
      // (la place des clients est gardée même vide : les ports s'alignent d'une borne à l'autre)
      const cl = +(m.unifi && m.unifi.clients), k = elt('span', 'ps-metr', cl ? cl + ' cl.' : '');
      if (cl) k.title = cl + ' appareil' + (cl > 1 ? 's' : '') + ' connecté' + (cl > 1 ? 's' : '');
      t.append(k);
      return t;
    };
    const tri = bo.slice().sort((x, y) => RANG_PLAN[etatPlan(x)] - RANG_PLAN[etatPlan(y)] || numPort(portB(x)) - numPort(portB(y)) || numIp(x.ip) - numIp(y.ip));
    // Beaucoup de bornes sous un même switch (Avelgenwerzh : treize « U7 Pro » par switch) :
    // celles qui ont un souci restent sous les yeux, les autres se déplient d'un clic
    const soucis = tri.filter(m => etatPlan(m) !== 'ok'), saines = tri.filter(m => etatPlan(m) === 'ok');
    const cellule = elt('div', 'sr-bornes');
    const grille = (liste) => { const g = elt('div', 'ps-tuiles'); for (const m of liste) g.append(tuile(m)); return g; };
    if (bo.length <= 8 || !opts.interactif) cellule.append(grille(tri));
    else {
      if (soucis.length) cellule.append(grille(soucis));
      const cl = saines.reduce((t, m) => t + (+(m.unifi && m.unifi.clients) || 0), 0);
      const det = elt('details', 'sr-plus');
      det.append(elt('summary', null, (soucis.length ? saines.length + ' autres en ligne' : (saines.length > 1 ? 'toutes en ligne' : 'en ligne')) + (cl ? ' · ' + fmtNb(cl) + ' appareil' + (cl > 1 ? 's' : '') + ' connecté' + (cl > 1 ? 's' : '') : '')));
      det.append(grille(saines));
      // (le plan se redessine à chaque nouvel inventaire : ce qu'on a déplié le reste)
      const cle = (s.cidr || '') + '|' + ipParent;
      det.open = bornesDepliees.has(cle);
      det.addEventListener('toggle', () => { if (det.open) bornesDepliees.add(cle); else bornesDepliees.delete(cle); });
      cellule.append(det);
    }
    large(l, cellule);
  };
  const parcourir = (ipParent, prefixe) => {
    const ms = (arbre.enfants.get(ipParent) || []).map(i => arbre.parIp.get(i)).filter(Boolean);
    const nomP = ipParent === 'R' ? 'la box' : nomCourt(arbre.parIp.get(ipParent) || { ip: ipParent });
    const portDe = (m) => arbre.portDe.get(ipParent + '>' + m.ip) || '';
    // (les switchs non identifiés, désignés par leur MAC, après ceux qu'on connaît)
    const sw = ms.filter(x => x.type !== 'Borne Wi-Fi').sort((x, y) => (x.pseudo === 'amont') - (y.pseudo === 'amont') || numPort(portDe(x)) - numPort(portDe(y)) || numIp(x.ip) - numIp(y.ip) || String(x.ip).localeCompare(String(y.ip)));
    const bo = ms.filter(x => x.type === 'Borne Wi-Fi');
    const n = sw.length + (bo.length ? 1 : 0);
    sw.forEach((m, i) => {
      const dernier = i === n - 1, port = portDe(m);
      // le port du dessus, dans sa colonne ; « ≈ » quand seule la convention d'adressage place l'appareil
      let puce = null;
      if (arbre.estime.has(m.ip)) { puce = elt('span', 'sr-port sr-estime', '≈ supposé'); puce.title = 'Derrière ' + nomP + ', d’après l’adressage : aucun switch lu ne dit où il est branché'; }
      else if (port) { puce = elt('span', 'sr-port', /^\d+$/.test(port) ? 'port ' + port : port); puce.title = 'Sur le ' + (/^port /i.test(port) ? port : 'port ' + port) + ' de ' + nomP; }
      const fils = prefixe.concat(dernier ? 'f' : 'c');
      if (m.pseudo === 'usagers') ligneBox(m, fils, puce); else if (m.pseudo === 'passerelle') lignePasserelle(m, fils, puce); else if (m.pseudo === 'amont') ligneAmont(m, fils); else ligneSwitch(m, fils, puce);
      parcourir(m.ip, prefixe.concat(dernier ? 'b' : 'v'));
    });
    if (bo.length) ligneBornes(bo, prefixe.concat('f'), ipParent, nomP);
    return n;
  };
  const nR = parcourir('R', sousRouteur);
  if (!commut.length && !nR) { const { qui } = ligne('vide', sousRouteur.concat('f'), null); qui.append(identite('', 'Aucun switch identifié sur ce site')); }
  // le fil descend de chaque appareil vers ceux qui sont branchés dessous
  const ls = [...table.querySelectorAll(':scope > .sr-ligne')];
  let profondeur = 0;
  ls.forEach((l, i) => {
    const n = +l.style.getPropertyValue('--sr-n'), suiv = ls[i + 1];
    profondeur = Math.max(profondeur, n);
    if (suiv && +suiv.style.getPropertyValue('--sr-n') === n + 1) l.dataset.parent = '1';
  });
  boite.style.setProperty('--sr-prof', profondeur);
  // sans switch à montrer, les colonnes n'ont rien à titrer
  if (!table.querySelector(':scope > .sr-ligne[data-genre="switch"] > .sr-ports')) entete.remove();

  // 4. les réseaux à part : la téléphonie, les usagers sans box située, le câblage non lu
  const annexe = (classe, icone, titre, sous) => {
    const a = elt('section', 'sr-annexe ' + classe), h = elt('h4');
    h.append(elt('span', 'ps-f-ic', icone), elt('span', 'ps-f-nom', titre));
    if (sous) h.append(elt('span', 'ps-f-sous', sous));
    a.append(h); annexes.append(a);
    return a;
  };
  if (avecVlan100 || tel.ici.length) {
    const a = annexe('sr-tel', '☎', 'Téléphonie', 'VLAN 100');
    const ul = elt('ul', 'sr-a-liste');
    const ligneAutocom = (x, texte, vers) => {
      const li = elt('li'); li.dataset.etat = etatAutocom(x);
      // (lot 268, « je ne peux pas cliquer sur les autocoms ») son nom ouvre sa fiche, quand Phare l'a relevé
      const fiche = opts.interactif && machinesCache.some(m => m.ip === x.ip), nomX = fiche ? elt('button', 'lien-txt sr-a-nom', texte) : elt('strong', null, texte);
      if (fiche) { nomX.type = 'button'; nomX.title = 'Ouvrir la fiche de ' + x.ip; nomX.onclick = () => ouvrirMachineIp(x.ip); }
      li.append(elt('span', 'sr-a-g', x.etat === 'ok' ? '✓' : (x.etat === 'alerte' ? '!' : '?')), nomX,
        elt('span', 'sr-a-sous', x.ip + ' · ' + ditAutocom(x) + (x.mitel ? ' · Mitel MiVoice 5000' : '')));
      if (vers && opts.interactif) { const b = elt('button', 'lien-txt', 'Voir ' + vers.nom + ' →'); b.type = 'button'; b.onclick = () => ouvrirPlanSite(vers); li.append(b); }
      ul.append(li);
      return li;
    };
    for (const x of tel.ici) ligneAutocom(x, 'Autocom du site', null);
    for (const x of tel.dont) {
      const nAuto = numeroModele(telProfil().autocom, x.ip), cidrAuto = formatModele(telProfil().site, nAuto);   // (lot 170) d'après le profil
      const chez = sitesInventaire().find(y => y.cidr === x.siteCidr) || (!x.siteCidr && cidrAuto && sitesInventaire().find(y => y.cidr === cidrAuto)) || null;
      const li = ligneAutocom(x, 'Ce site dépend de l’autocom de « ' + String(x.site || x.nom || (chez && chez.nom) || x.ip).replace(/^Autocom\s+/, '') + ' »', chez);
      // déclaré depuis Phare : c'est dit, et cela se retire d'ici
      const d = tel.declare.includes(x) ? [].concat(x.declares || []).find(y => y && y.cidr && (s.reseaux || [s]).some(z => z.cidr === y.cidr)) : null;
      if (d) {
        li.insertBefore(elt('span', 'sr-a-sous sr-a-decl', 'déclaré depuis Phare' + (d.par ? ' par ' + d.par : '')), li.querySelector('.lien-txt:not(.sr-a-nom)'));
        if (opts.interactif) {
          const b = elt('button', 'lien-txt sr-a-retirer', 'Retirer'); b.type = 'button'; b.title = 'Ce site ne dépend plus de cet autocom';
          b.onclick = () => { b.disabled = true; declarerDependance(x, d, true).then(ok => { if (!ok) b.disabled = false; }); };
          li.append(b);
        }
      }
    }
    if (plugTel) {
      const li = elt('li'); li.dataset.etat = 'info';
      // (un site sur PLUG que le schéma rattache aussi à un autocom — le DITEP MLM, à celui du DIME : on ne dit pas « du site »)
      li.append(elt('span', 'sr-a-g', '·'), elt('strong', null, tel.ici.length || tel.dont.length ? 'PLUG Orange sur ce site' : 'Autocom du site, raccordé par un PLUG Orange'),
        elt('span', 'sr-a-sous', 'le boîtier d’Orange qui fait passer ' + (tel.ici.length || tel.dont.length ? 'un ' : 'l’') + 'ancien autocom en IP, par le routeur du site · ni relevé ni surveillé'));
      li.title = 'D’après le schéma réseau (type « PLUG »). Le PLUG est fourni et administré par Orange : il se branche sur le routeur du site d’un côté, sur les accès de l’autocom de l’autre.';
      ul.append(li);
    } else if (!tel.ici.length && !tel.dont.length) {
      const li = elt('li'); li.dataset.etat = 'muet';
      li.append(elt('span', 'sr-a-g', '?'), elt('strong', null, 'Autocom non documenté'), elt('span', 'sr-a-sous', 'le schéma réseau ne dit pas de quel autocom ce site dépend'));
      // … on peut le dire d'ici (un site, pas un bâtiment à plusieurs réseaux)
      if (opts.interactif && tousTel.length && !s.reseaux) {
        const sel = elt('select', 'sr-dep-choix'); sel.setAttribute('aria-label', 'L’autocom dont ce site dépend');
        sel.append(new Option('Indiquer son autocom…', ''));
        for (const x of tousTel.slice().sort((p, q) => String(p.nom).localeCompare(String(q.nom), 'fr'))) sel.append(new Option(x.nom + ' · ' + x.ip, x.ip));
        sel.onchange = () => {
          const x = tousTel.find(y => y.ip === sel.value); if (!x) return;
          sel.disabled = true;
          declarerDependance(x, { cidr: s.cidr, nom: s.nom }, false).then(ok => { if (!ok) { sel.disabled = false; sel.value = ''; } });
        };
        li.append(sel);
      }
      ul.append(li);
    }
    if (canauxTel) {
      const li = elt('li'); li.dataset.etat = 'info';
      li.append(elt('span', 'sr-a-g', '·'), elt('strong', null, canauxTel + (canauxTel > 1 ? ' canaux BTIP' : ' canal BTIP')),
        elt('span', 'sr-a-sous', (canauxTel > 1 ? canauxTel + ' appels simultanés' : 'un seul appel à la fois') + ' vers l’extérieur (Business Talk IP d’Orange) · d’après le schéma réseau'));
      ul.append(li);
    }
    // le réseau de téléphonie : celui qu'on voit ici, sinon celui que la convention prévoit
    for (const { r, ici } of autresR) {
      const autreVlan = r.vlan && r.vlan.id && r.vlan.id !== 100;
      const li = elt('li'); li.dataset.etat = autreVlan ? 'alerte' : 'info';
      li.append(elt('span', 'sr-a-g', autreVlan ? '!' : '·'), elt('strong', null, 'Réseau ' + r.cidr),
        elt('span', 'sr-a-sous', vusIci(ici) + ' · non relevé' + (r.declare ? ' · déclaré depuis Phare' : '')
          + (autreVlan ? ' · le contrôleur UniFi voit ces appareils sur le VLAN ' + r.vlan.id + (r.vlan.nom ? ' « ' + r.vlan.nom + ' »' : '') + ', pas sur le 100' : '')));
      ul.append(li);
    }
    if (!autresR.length && tel.convention) {
      const li = elt('li'); li.dataset.etat = 'info';
      // (à la DG, ce réseau est un site que Phare relève : « Téléphonie (VLAN 100) »)
      const releve = sitesInventaire().find(y => y.cidr === tel.convention);
      li.append(elt('span', 'sr-a-g', '·'), elt('strong', null, 'Réseau ' + tel.convention),
        elt('span', 'sr-a-sous', releve ? 'relevé par Phare : « ' + releve.nom + ' »' : 'd’après la convention du parc (' + String(telProfil().reseau || '').replace('{n}', 'n° du site') + ') · aucun appareil vu ces 7 jours'));
      if (releve && opts.interactif) { const b = elt('button', 'lien-txt', 'Voir ce réseau →'); b.type = 'button'; b.onclick = () => ouvrirPlanSite(releve); li.append(b); }
      ul.append(li);
    }
    a.append(ul);
    // qui dépend de l'autocom d'ici : le schéma réseau, et ce qu'on déclare depuis Phare
    for (const x of tel.ici) {
      const dep = dependantsAutocom(x, s, tousTel);
      if (!dep.length && !opts.interactif) continue;
      /* (13/11, son retour : « je ne peux pas cliquer sur tous les sites dans la partie téléphonie ») Les
         bâtiments du site même — « RHJ Quimper », « Cap Logement », « ACT » — n'ont ni réseau ni plan à
         eux : ils se disent en toutes lettres, pas en pastilles. Une pastille pleine s'ouvre (le plan
         d'un site) ; en pointillés, il n'y a rien à ouvrir (un bâtiment déclaré, un site hors inventaire). */
      const duSite = dep.filter(d => d.schema), autres = dep.filter(d => !d.schema);
      if (duSite.length) {
        const p = elt('p', 'sr-a-titre sr-a-batiments');
        p.append('Sur ce site, ' + duSite.length + ' bâtiments sont raccordés à cet autocom : ');
        duSite.forEach((d, i) => p.append(elt('strong', null, d.nom), i === duSite.length - 1 ? '' : (i === duSite.length - 2 ? ' et ' : ', ')));
        p.append(elt('span', 'sr-a-decl', ' — d’après le schéma réseau ; ils partagent le réseau du site (pas de plan à part).'));
        a.append(p);
      }
      const nB = autres.filter(d => d.batiment).length, nS = autres.length - nB;
      const quoi = [nB ? nB + (nB > 1 ? ' bâtiments' : ' bâtiment') : '', nS ? nS + (nS > 1 ? ' sites' : ' site') : ''].filter(Boolean).join(' et ');
      a.append(elt('p', 'sr-a-titre', !autres.length ? (duSite.length ? 'Aucun autre site n’en dépend, d’après le schéma réseau.' : 'Aucun autre site ne dépend de cet autocom, d’après le schéma réseau.')
        : quoi + (autres.length > 1 ? ' dépendent' : ' dépend') + (duSite.length ? ' aussi' : '') + ' de cet autocom :'));
      const puces = elt('div', 'sr-puces');
      for (const d of autres) {
        const origine = d.declare ? ' — déclaré depuis Phare' + (d.declare.par ? ' par ' + d.declare.par : '') : '';
        let k;
        if (d.site && opts.interactif) { k = elt('button', 'sr-puce', d.nom); k.type = 'button'; k.title = 'Ouvrir le plan de ' + d.nom + origine; k.onclick = () => ouvrirPlanSite(d.site); }
        else {
          k = elt('span', 'sr-puce', d.nom);
          if (d.batiment) { k.dataset.batiment = '1'; k.title = 'Un bâtiment sans réseau à lui dans Phare : pas de plan à ouvrir' + origine; }
          else if (!d.site) { k.dataset.absent = '1'; k.title = 'Au schéma réseau, pas à l’inventaire de Phare'; }
        }
        if (d.declare && opts.interactif) {
          const gp = elt('span', 'sr-puce-groupe'), ret = elt('button', 'sr-puce-x', '×'); ret.type = 'button';
          ret.title = d.nom + ' ne dépend plus de cet autocom'; ret.setAttribute('aria-label', 'Retirer ' + d.nom);
          ret.onclick = () => { ret.disabled = true; declarerDependance(x, d.declare, true).then(ok => { if (!ok) ret.disabled = false; }); };
          gp.append(k, ret); puces.append(gp);
        } else puces.append(k);
      }
      a.append(puces);
      if (!opts.interactif) continue;
      // « Ajouter… » : un site de Phare, ou un bâtiment qui n'a pas de réseau à lui. Le
      // formulaire ouvert survit au plan qui se redessine (saisieDependance).
      const plus = elt('button', 'sr-puce sr-puce-plus', '＋ Ajouter…'); plus.type = 'button';
      plus.title = 'Déclarer un site, ou un bâtiment, qui dépend de cet autocom';
      const form = elt('div', 'sr-dep-form');
      const sel = elt('select', 'sr-dep-choix'); sel.setAttribute('aria-label', 'Le site qui dépend de cet autocom');
      sel.append(new Option('Choisir un site…', ''));
      const pris = new Set(dep.filter(d => d.site).map(d => d.site.cidr)), iciC = new Set((s.reseaux || [s]).map(z => z.cidr));
      const hotes = new Set(tousTel.map(y => y.siteCidr).filter(Boolean));
      const candidats = sitesInventaire().filter(y => y.type === 'site' && !y.dc && !iciC.has(y.cidr) && !pris.has(y.cidr) && !hotes.has(y.cidr))
        .sort((p, q) => String(p.nom).localeCompare(String(q.nom), 'fr'));
      for (const y of candidats) {
        // (un site que le schéma, ou une déclaration, donne à un autre autocom : on le dit — le déclarer ici le déplace)
        const autre = telephonieDuSite(y, tousTel, null).dont[0];
        sel.append(new Option(y.nom + ' · ' + y.cidr + (autre ? ' — aujourd’hui : ' + autre.nom : ''), y.cidr));
      }
      sel.append(new Option('Un bâtiment qui n’est pas un site de Phare…', '+'));
      const nom = elt('input', 'sr-dep-nom'); nom.type = 'text'; nom.maxLength = 60; nom.placeholder = 'Nom du bâtiment'; nom.setAttribute('aria-label', 'Nom du bâtiment');
      const ok = elt('button', 'sr-dep-ok', 'Ajouter'); ok.type = 'button';
      const non = elt('button', 'lien-txt', 'Annuler'); non.type = 'button';
      const noter = () => { if (saisieDependance && saisieDependance.ip === x.ip) Object.assign(saisieDependance, { choix: sel.value, nom: nom.value, le: Date.now() }); };
      const caler = () => { nom.hidden = sel.value !== '+'; ok.disabled = !sel.value || (sel.value === '+' && !nom.value.trim()); };
      const montrer = (oui) => { form.hidden = !oui; plus.hidden = oui; };
      const ouvert = !!saisieDependance && saisieDependance.ip === x.ip;
      if (ouvert) { if ([...sel.options].some(o => o.value === saisieDependance.choix)) sel.value = saisieDependance.choix; nom.value = saisieDependance.nom || ''; }
      caler(); montrer(ouvert);
      sel.onchange = () => { caler(); noter(); if (sel.value === '+') nom.focus(); };
      nom.oninput = () => { caler(); noter(); };
      plus.onclick = () => { saisieDependance = { ip: x.ip, choix: '', nom: '', le: Date.now() }; montrer(true); sel.focus(); };
      non.onclick = () => { saisieDependance = null; sel.value = ''; nom.value = ''; caler(); montrer(false); plus.focus(); };
      const envoyer = () => {
        if (ok.disabled) return;
        const y = candidats.find(z => z.cidr === sel.value);
        const d = y ? { cidr: y.cidr, nom: y.nom } : { cidr: '', nom: nom.value.trim() };
        // (un bâtiment déjà dans la liste — nommé par le schéma, ou déjà déclaré : rien à envoyer)
        if (!y && dep.some(p => String(p.nom).toLowerCase() === d.nom.toLowerCase())) { non.onclick(); return; }
        ok.disabled = true; saisieDependance = null;
        declarerDependance(x, d, false).then(fait => { if (!fait) { saisieDependance = { ip: x.ip, choix: sel.value, nom: nom.value, le: Date.now() }; caler(); } });
      };
      ok.onclick = envoyer;
      nom.onkeydown = (e) => { if (e.key === 'Enter') { e.preventDefault(); envoyer(); } else if (e.key === 'Escape') non.onclick(); };
      form.append(sel, nom, ok, non);
      puces.append(plus); a.append(form);
    }
  }
  if (usagersApart.length) {
    const a = annexe('sr-usagers', '🏠', usagersApart.length > 1 ? 'Réseaux usagers' : 'Réseau usagers', 'VLAN 29 · box Orange à part' + (nBox.usagers.length ? ' · n° ' + nBox.usagers.join(' / ') : ''));
    a.title = 'Le réseau des résidents et des usagers non professionnels : une box Orange à part, sur le VLAN 29. Phare ne le relève pas.';
    const ul = elt('ul', 'sr-a-liste');
    for (const { r, ici } of usagersApart) {
      const li = elt('li'); li.dataset.etat = 'info';
      li.append(elt('span', 'sr-a-g', '·'), elt('strong', null, 'Réseau ' + r.cidr), elt('span', 'sr-a-sous', vusIci(ici) + ' · box pas encore vue sur une prise' + (r.declare ? ' · déclaré depuis Phare' : '')));
      ul.append(li);
    }
    a.append(ul);
  }
  if (arbre.inconnus.length) {
    // (nombreux — Penanros : 34 —, ils prennent toute la largeur plutôt qu'une colonne sans fin)
    const a = annexe('sr-inconnus' + (arbre.inconnus.length > 6 ? ' sr-pleine' : ''), '🔌', 'Câblage non lu', String(arbre.inconnus.length));
    a.title = 'Ni le contrôleur UniFi ni les voisins LLDP des switchs lus ne disent où ces appareils sont branchés';
    const g = elt('div', 'ps-tuiles'); for (const m of arbre.inconnus) g.append(tuileEquip(m, opts)); a.append(g);
  }
  return { arbre: boite, annexes: annexes.childElementCount ? annexes : null };
}
function construirePlanSite(s, eqs, opts) {
  opts = Object.assign({ interactif: true, tele: false, focus: null, alertes: [] }, opts || {});
  if (s.reseaux) { opts.nomsReseaux = {}; for (const x of s.reseaux) opts.nomsReseaux[x.cidr] = x.nom; }
  const el = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
  const racine = el('div', 'ps'); racine.dataset.mode = opts.tele ? 'tele' : 'appli';
  const als = alertesDuSite(s, opts.alertes, eqs);
  const vives = als.filter(a => !a.acquitte && !a.silence);

  // 1. le verdict
  const pire = vives.some(a => a.gravite === 'critique') ? 'critique' : (vives.length ? 'alerte' : (als.length ? 'pris' : 'ok'));
  const v = el('div', 'ps-verdict'); v.dataset.etat = pire;
  v.append(el('span', 'ps-v-g', { critique: '✕', alerte: '!', pris: '✓', ok: '✓' }[pire]));
  const vt = el('div', 'ps-v-t');
  vt.append(el('strong', null, pire === 'ok' ? 'Tout est en ordre sur ce site'
    : pire === 'pris' ? (als.length > 1 ? als.length + ' incidents pris en charge' : 'Incident pris en charge')
    : (vives.length > 1 ? vives.length + (pire === 'critique' ? ' problèmes, dont un critique' : ' points de vigilance') : (pire === 'critique' ? 'Problème critique' : 'Point de vigilance'))));
  if (als.length) {
    const ul = el('ul', 'ps-v-alertes');
    const tri = als.slice().sort((a, b) => (!!a.acquitte - !!b.acquitte) || ((b.gravite === 'critique') - (a.gravite === 'critique')));
    for (const a of tri.slice(0, opts.tele ? 3 : 6)) {
      const li = el('li'); li.dataset.etat = a.acquitte ? 'pris' : (a.gravite === 'critique' ? 'critique' : 'alerte');
      const qui = a.cibleNom && a.cibleNom !== a.cible ? String(a.cibleNom).split('.')[0].split(' · ')[0] : (a.cible || '');
      if (qui) li.append(el('b', null, qui));
      li.append(el('span', 'ps-v-raison', a.raison || ''));
      if (a.depuis) li.append(el('span', 'ps-v-depuis', 'depuis ' + DUREE(a.depuis)));
      if (a.acquitte) li.append(el('span', 'ps-v-pris', 'pris en charge' + (a.acquitte.par ? ' par ' + a.acquitte.par : '')));
      // (02/11) la prendre en charge sans quitter le plan — pas au mur, où l'on regarde
      else if (opts.interactif && !opts.tele && a.id) {
        const pc = el('button', 'ps-v-acq', 'Prendre en charge'); pc.type = 'button';
        pc.title = 'Signaler que vous prenez en charge : ' + (a.raison || '');
        pc.onclick = (e) => { e.stopPropagation(); acquitter(a); };
        li.append(pc);
      }
      // (13/11) le routeur du site (Orange) : la déclaration chez Orange, depuis le plan
      if (opts.interactif && !opts.tele && estAlerteRouteurOrange(a)) li.append(boutonOrange(a));
      if (opts.focus && a.cible === opts.focus) li.classList.add('ps-focus-l');
      ul.append(li);
    }
    if (als.length > (opts.tele ? 3 : 6)) ul.append(el('li', 'ps-v-plus', '+ ' + (als.length - (opts.tele ? 3 : 6)) + ' autre(s)'));
    vt.append(ul);
  } else {
    vt.append(el('span', 'ps-v-sous', eqs.length ? 'Aucune alerte en cours.' : 'Aucun équipement relevé pour l’instant.'));
  }
  v.append(vt); racine.append(v);

  // 2. les chiffres qui comptent
  const n = { tous: eqs.length, ok: 0, eteint: 0, critique: 0, alerte: 0, muet: 0, surv: 0 };
  for (const m of eqs) { const e = etatPlan(m); if (e in n) n[e]++; if (m.surveille) n.surv++; }
  const ch = el('div', 'ps-chiffres');
  // (13/11) chaque chiffre porte sa nature (data-quoi) : au mur, une seule ligne, l'important d'abord (tele.css)
  const chiffre = (val, lib, etat, titre, quoi) => { const c = el('span', 'ps-chiffre'); if (etat) c.dataset.etat = etat; if (quoi) c.dataset.quoi = quoi; c.append(el('b', null, val), document.createTextNode(' ' + lib)); if (titre) c.title = titre; ch.append(c); };
  chiffre(fmtNb(n.tous), n.tous > 1 ? 'équipements' : 'équipement');
  chiffre(fmtNb(n.ok), 'en ligne', 'ok');
  if (n.critique) chiffre(fmtNb(n.critique), 'en défaut', 'critique', null, 'defaut');
  if (n.alerte) chiffre(fmtNb(n.alerte), 'à surveiller', 'alerte', null, 'vigilance');
  if (n.muet) chiffre(fmtNb(n.muet), n.muet > 1 ? 'ne répondent pas' : 'ne répond pas', 'eteint', 'Équipements d’infrastructure non surveillés qui ne répondent pas au ping');
  if (n.eteint) chiffre(fmtNb(n.eteint), n.eteint > 1 ? 'éteints ou absents' : 'éteint ou absent', 'eteint', 'Machines non surveillées qui ne répondent pas : le plus souvent éteintes');
  if (n.surv) chiffre(fmtNb(n.surv), n.surv > 1 ? 'surveillés' : 'surveillé', null, 'Surveillés en continu (★)');
  // la liaison : celle du site, ou la moins bonne des réseaux du bâtiment
  const dsp = window.PhareAccueil && window.PhareAccueil.dispo ? window.PhareAccueil.dispo() : null;
  const li = dsp && dsp.liaisons && (s.reseaux || [s]).map(x => (dsp.liaisons.sites || []).find(y => y.cle === x.cidr)).filter(Boolean)
    .sort((a, b) => a.disponibilite - b.disponibilite)[0];
  if (li && li.disponibilite != null) {
    const sl = dsp.seuils || { ok: 99.9, alerte: 99 };
    chiffre(String(li.disponibilite).replace('.', ',') + ' %', 'de liaison sur 30 j' + (li.coupures ? ' · ' + li.coupures + ' coupure' + (li.coupures > 1 ? 's' : '') : ''),
      li.disponibilite >= sl.ok ? 'ok' : (li.disponibilite >= sl.alerte ? 'alerte' : 'critique'), 'Disponibilité de la liaison du site (son routeur) sur 30 jours', 'liaison');
  }
  const bornesU = eqs.filter(m => m.type === 'Borne Wi-Fi');
  if (bornesU.length) {
    const en = bornesU.filter(m => m.etat === 'ok').length, cl = bornesU.reduce((t, m) => t + (+(m.unifi && m.unifi.clients) || 0), 0);
    chiffre(en + '/' + bornesU.length, (bornesU.length > 1 ? 'bornes Wi-Fi' : 'borne Wi-Fi') + (cl ? ' · ' + fmtNb(cl) + ' client' + (cl > 1 ? 's' : '') : ''), en < bornesU.length ? 'alerte' : 'ok');
    ch.lastElementChild.dataset.wifi = '1';
  }
  racine.append(ch);

  // (12/11) un datacenter a son plan à lui
  if (s.dc) { racine.append(corpsDatacenter(s, opts)); return racine; }
  if (!eqs.length) { racine.append(el('p', 'sd-attente', 'Aucun équipement relevé sur ce site. Lancez un relevé pour découvrir ce qui s’y trouve.')); return racine; }

  // 3. la chaîne du réseau : lien opérateur, routeur(s), switchs, bornes
  // C'EST LE TYPE QUI DÉCIDE, PAS L'ADRESSE (`roleReseau`, déduit de la
  // convention .150 / .231-.237, ne sert qu'à l'ordre : le NAS de la DG, sur
  // une adresse de la plage, passait pour un switch).
  const routeurs = eqs.filter(m => m.type === 'Routeur').sort((a, b) => numIp(a.ip) - numIp(b.ip));
  // le switch maître, les switchs du site (.232…), puis les petits UniFi
  const commut = eqs.filter(m => m.type === 'Equipement reseau')
    .sort((a, b) => (b.roleReseau === 'maitre') - (a.roleReseau === 'maitre') || (!!a.unifi - !!b.unifi) || numIp(a.ip) - numIp(b.ip));
  /* (12/11, sa demande : « le plan du site est bizarre ici, il y en a plusieurs pareil
     […] tu peux refaire entièrement la vue de la carto à l'intérieur des sites ») À
     l'écran, le réseau de TOUS les sites est un arbre en lignes sur toute la largeur
     (schemaReseau), les équipements dessous. La cascade en cartes du matin — une
     grille de cartes de largeurs inégales, les appareils d'un même switch séparés par
     la descendance d'un frère — ne sert plus qu'au mur (mode télé), en colonne. */
  if (!opts.tele) racine.dataset.large = '1';
  const grille = el('div', 'ps-grille');
  const res = el('section', 'ps-reseau'); res.append(el('h3', 'ps-h', s.reseaux ? 'Réseau du bâtiment · ' + s.reseaux.length + ' réseaux' : 'Réseau du site'));
  const chaine = el('div', 'ps-chaine');
  const doc = s.documente;
  const nBoxT = numerosBox(doc);
  if (opts.tele && doc && (doc.lien || nBoxT.pro.length || doc.passerelle)) {
    const nl = el('div', 'ps-n ps-n-lien');
    nl.append(el('span', 'ps-n-ic', '🌐'));
    const t = el('div', 'ps-n-t');
    t.append(el('strong', null, 'Lien opérateur' + (doc.lien ? ' · ' + doc.lien : '')));
    const bouts = [nBoxT.pro.length ? 'box ' + nBoxT.pro.join(' / ') : '', doc.passerelle ? 'passerelle ' + doc.passerelle : ''].filter(Boolean);
    if (bouts.length) t.append(el('span', 'ps-n-sous', bouts.join(' · ')));
    nl.append(t); chaine.append(nl);
  }
  // Le routeur opérateur : UNE case — un seul appareil, ses interfaces par
  // VLAN (02/11 : « on n'a qu'un routeur physique »). Puis l'ARBRE du câblage :
  // chaque switch, chaque borne sous l'appareil sur lequel il est branché, avec
  // le port — et non plus un tri par adresse (le petit Flex passait devant le
  // 24 ports branché sur la box). À la DG aussi, un seul routeur pour tous ses réseaux.
  if (!opts.tele) { /* à l'écran : l'arbre en lignes, plus bas */ }
  else if (!routeurs.length) { const nd = el('div', 'ps-n'); nd.append(el('div', 'ps-n-vide', 'Routeur du site non identifié')); chaine.append(nd); }
  else { const nd = el('div', 'ps-n'); nd.append(carteRouteur(routeurs, s, opts)); chaine.append(nd); }
  const arbre = arbreReseau(routeurs, commut, bornesU, opts.details, opts.tele ? null : eqs);
  // (12/11) Les réseaux reconnus de ce site (un réseau usagers se répète d'un site à
  // l'autre : chaque site compte ses appareils). La box d'un réseau USAGERS (VLAN 29,
  // box Orange à part) se pose sous la prise du switch où le contrôleur UniFi la
  // voit ; sinon, un maillon à part en tête du plan.
  const ciSite = new Set((s.reseaux || [s]).map(x => x.cidr));
  // (un réseau DÉCLARÉ pour ce site depuis Phare y paraît même quand rien n'y a été vu
  // ces 7 jours : « sur la carte du bâtiment, je ne vois pas le sous-réseau ajouté »)
  const vusIci = (ici) => ici ? ici + ' appareil' + (ici > 1 ? 's' : '') + ' vu' + (ici > 1 ? 's' : '') + ' ici ces 7 jours' : 'aucun appareil vu ces 7 jours';
  const reconnusIci = (opts.reseauxReconnus || []).map(r => {
    const ps = [].concat(r.parSite || []).filter(Boolean);
    return { r, ici: (ps.length ? ps : (r.indice ? [r.indice] : [])).filter(p => ciSite.has(p.siteCidr)).reduce((t, p) => t + (+p.adresses || 0), 0) };
  }).filter(x => x.ici > 0 || (x.r.declare && x.r.siteDeclare && ciSite.has(x.r.siteDeclare)));
  const usagersApart = [], boxParPrise = new Map();   // « switch|port » -> la box déjà posée sur cette prise
  for (const x of reconnusIci.filter(y => y.r.genre === 'usager').sort((p, q) => numIp(String(p.r.cidr).split('/')[0]) - numIp(String(q.r.cidr).split('/')[0]))) {
    const b = [].concat(x.r.boxes || []).find(y => y && arbre.parIp.has(y.switchIp) && !arbre.parIp.has(y.ip) && !arbre.inconnus.some(m => m.ip === y.switchIp));
    if (!b) { usagersApart.push(x); continue; }
    // (13/11) plusieurs réseaux usagers derrière la MÊME prise (RHJ : trois, sur le port 19 de
    // SW1003) : une seule box, qui porte ses réseaux — pas trois lignes pareilles
    const prise = b.switchIp + '|' + b.port, deja = boxParPrise.get(prise);
    if (deja) { deja.reseauxU.push({ r: x.r, ici: x.ici, ip: b.ip }); deja.ici += x.ici; continue; }
    const box = { ip: b.ip, nom: 'Box usagers', type: 'Box usagers', pseudo: 'usagers', reseauU: x.r, ici: x.ici, reseauxU: [{ r: x.r, ici: x.ici, ip: b.ip }] };
    boxParPrise.set(prise, box);
    arbre.parIp.set(b.ip, box);
    if (!arbre.enfants.has(b.switchIp)) arbre.enfants.set(b.switchIp, []);
    arbre.enfants.get(b.switchIp).push(b.ip);
    arbre.portDe.set(b.switchIp + '>' + b.ip, 'port ' + b.port);
  }
  // (12/11, « à la DG, celle de la capture est le sous-réseau de déploiement sur le VLAN 4 »)
  // Sur la même plage qu'un réseau usagers, la passerelle d'un AUTRE réseau, lue sur un autre
  // VLAN : posée sous sa prise, dite telle — pas « Box usagers ». (À l'écran ; pas au mur.)
  if (!opts.tele) for (const x of reconnusIci) for (const p of [].concat(x.r.passerelles || [])) {
    if (!p || !arbre.parIp.has(p.switchIp) || arbre.parIp.has(p.ip) || arbre.inconnus.some(m => m.ip === p.switchIp)) continue;
    arbre.parIp.set(p.ip, { ip: p.ip, nom: 'Passerelle', type: 'Passerelle', pseudo: 'passerelle', reseauU: x.r, vlan: p.vlan, vlanNom: p.vlanNom });
    if (!arbre.enfants.has(p.switchIp)) arbre.enfants.set(p.switchIp, []);
    arbre.enfants.get(p.switchIp).push(p.ip);
    arbre.portDe.set(p.switchIp + '>' + p.ip, 'port ' + p.port);
  }
  if (opts.tele && usagersApart.length) {
    const n = el('div', 'ps-n ps-n-lien ps-n-apart');
    const t = el('div', 'ps-n-t');
    t.append(el('strong', null, (usagersApart.length > 1 ? 'Réseaux usagers' : 'Réseau usagers') + ' · box Orange à part · VLAN 29'));
    for (const { r, ici } of usagersApart) t.append(el('span', 'ps-n-sous', r.cidr + ' · ' + vusIci(ici) + ' · box pas encore vue sur une prise'));
    n.append(el('span', 'ps-n-ic', '🏠'), t);
    n.title = 'Le réseau des résidents et des usagers non professionnels : une box Orange à part, sur le VLAN 29. Phare ne le relève pas.';
    chaine.prepend(n);
  }
  const branches = opts.tele ? rendreBranches('R', arbre, opts) : null;
  if (branches) chaine.append(branches);
  if (opts.tele && arbre.inconnus.length) {
    const nb = el('div', 'ps-n ps-n-bornes ps-n-inconnus');
    nb.append(el('strong', 'ps-n-titre', 'Câblage non lu · ' + arbre.inconnus.length));
    nb.title = 'Ni le contrôleur UniFi ni les voisins LLDP des switchs lus ne disent où ces appareils sont branchés';
    const g = el('div', 'ps-tuiles'); for (const m of arbre.inconnus) g.append(tuileEquip(m, opts)); nb.append(g); chaine.append(nb);
  }
  if (opts.tele && !commut.length) chaine.append(el('div', 'ps-n ps-n-vide', 'Aucun switch identifié sur ce site'));
  // (12/11) la téléphonie du site (VLAN 100), que Phare ne relève pas : vue par le
  // contrôleur UniFi ou les voisins LLDP de ses switchs (les usagers sont plus haut)
  // (… et son autocom, quand il est ici : il répond, ou non, depuis le datacenter)
  const autresR = reconnusIci.filter(x => x.r.genre === 'telephonie');
  const autocomsIci = [].concat(opts.telephonie || []).filter(a => a && a.siteCidr && ciSite.has(a.siteCidr));
  if (opts.tele && (autresR.length || autocomsIci.length)) {
    const nb = el('div', 'ps-n ps-n-bornes ps-n-autres');
    nb.append(el('strong', 'ps-n-titre', 'Téléphonie du site'));
    const ul = el('ul', 'ps-autres');
    for (const a of autocomsIci) {
      // (ceux du schéma, ceux déclarés depuis Phare, et les bâtiments du site quand le schéma en nomme plusieurs)
      const li = el('li'), nBat = [].concat(a.batiments || []).length, nS = [].concat(a.sites || []).length + [].concat(a.declares || []).length + Math.max(0, nBat - 1);
      li.dataset.etat = a.etat === 'ok' ? 'ok' : (a.etat === 'alerte' ? 'alerte' : 'muet');
      li.append(el('strong', null, (a.etat === 'ok' ? '✓ ' : (a.etat === 'alerte' ? '! ' : '')) + 'Autocom · ' + a.ip),
        el('span', 'ps-n-sous', (a.etat === 'ok' ? 'répond' : (a.etat === 'alerte' ? 'ne répond plus depuis le datacenter' : 'pas encore joint depuis le datacenter'))
          + (a.mitel ? ' · Mitel MiVoice 5000' : '') + (nS > 1 ? ' · ' + nS + (nBat || [].concat(a.declares || []).some(d => d && !d.cidr) ? ' sites ou bâtiments' : ' sites') + ' en dépendent' : '')));
      ul.append(li);
    }
    for (const { r, ici } of autresR) {
      const li = el('li');
      // (une téléphonie DÉCLARÉE que le contrôleur voit sur un autre VLAN : c'est dit, pas maquillé en « VLAN 1 »)
      const autreVlan = r.vlan && r.vlan.id && r.vlan.id !== 100;
      li.append(el('strong', null, 'VLAN 100 · téléphonie'),
        el('span', 'ps-n-sous', r.cidr + ' · ' + vusIci(ici) + ' · non relevé'
          + (autreVlan ? ' · le contrôleur UniFi voit ces appareils sur le VLAN ' + r.vlan.id + (r.vlan.nom ? ' « ' + r.vlan.nom + ' »' : '') + ', pas sur le 100' : '')));
      ul.append(li);
    }
    nb.append(ul); chaine.append(nb);
  }
  let annexes = null;
  if (opts.tele) res.append(chaine);
  else {
    const sr = schemaReseau({ s, doc, routeurs, commut, arbre, usagersApart, autresR, vusIci, opts });
    res.append(sr.arbre); annexes = sr.annexes;
  }

  // 4. les équipements, par famille (les familles qui ont un souci d'abord)
  const vus = new Set([...routeurs, ...commut, ...bornesU].map(m => m.ip));
  const fam = {}, cleFam = {};
  for (const m of eqs) {
    if (vus.has(m.ip)) continue;
    const t = beau(m.type || 'Hôte'); (fam[t] ??= []).push(m);
    cleFam[t] ??= { cle: familleDe(m.type || 'Hote'), brut: m.type || 'Hote' };
  }
  const eq = el('section', 'ps-equip'); eq.append(el('h3', 'ps-h', 'Équipements'));
  const familles = Object.entries(fam).map(([t, l]) => ({ t, l: l.sort((a, b) => RANG_PLAN[etatPlan(a)] - RANG_PLAN[etatPlan(b)] || numIp(a.ip) - numIp(b.ip)) }))
    .sort((a, b) => RANG_PLAN[etatPlan(a.l[0])] - RANG_PLAN[etatPlan(b.l[0])] || b.l.length - a.l.length);
  const compte = (l) => { const c = { ok: 0, critique: 0, alerte: 0, muet: 0, eteint: 0 }; for (const m of l) { const e = etatPlan(m); if (e in c) c[e]++; } return c; };
  // les morceaux du résumé d'une famille, chacun avec son état (« 1 en ligne · 1 à surveiller »)
  const resume = (c) => [['ok', c.ok ? c.ok + ' en ligne' : ''], ['critique', c.critique ? c.critique + ' en défaut' : ''], ['alerte', c.alerte ? c.alerte + ' à surveiller' : ''],
    ['muet', c.muet ? c.muet + (c.muet > 1 ? ' muets' : ' muet') : ''], ['eteint', c.eteint ? c.eteint + ' éteint' + (c.eteint > 1 ? 's' : '') : '']].filter(x => x[1]);
  if (!opts.tele) {
    /* (lot 127, « pas mal, mais on a du mal à s'y retrouver » après les familles côte à côte du lot 126 ; il a choisi
       sur croquis « groupes + liste » et « toujours le même ordre ») À l'écran : les groupes du menu Machines (Serveurs
       et postes, Réseau, Périphériques, Infrastructure, Autres), et dans chacun UNE LIGNE PAR FAMILLE — son nom dans une
       colonne fixe à gauche, ses tuiles à droite, alignées d'une ligne à l'autre. L'ordre est celui du menu, le même
       d'un site à l'autre ; une famille qui a un souci se voit à ses tuiles et à son résumé en couleur. */
    eq.classList.add('ps-liste');
    // les groupes, sur deux colonnes quand la section est large (plan.css)
    const groupes = el('div', 'ps-groupes'); eq.append(groupes);
    const rangType = (t) => { const k = cleFam[t]; const f = FAMILLES.find(x => x.cle === k.cle); const i = f && f.types ? f.types.indexOf(k.brut) : -1; return i < 0 ? 99 : i; };
    const ordreCle = FAMILLES.map(f => f.cle);
    for (const [titreG, cles] of GROUPES_FAMILLES) {
      if (cles.includes('tous')) continue;
      const ici = familles.filter(x => cles.includes(cleFam[x.t].cle))
        .sort((a, b) => ordreCle.indexOf(cleFam[a.t].cle) - ordreCle.indexOf(cleFam[b.t].cle) || rangType(a.t) - rangType(b.t) || a.t.localeCompare(b.t, 'fr'));
      if (!ici.length) continue;
      const g = el('section', 'ps-groupe');
      const n = ici.reduce((s, x) => s + x.l.length, 0);
      const tg = el('h4', 'ps-g-titre'); tg.append(el('span', null, titreG || 'Autres et disparus'), el('span', 'ps-g-n', n + (n > 1 ? ' appareils' : ' appareil')));
      g.append(tg);
      for (const { t, l } of ici) {
        const c = compte(l);
        const ligne = el('div', 'ps-ligne'); ligne.dataset.pire = c.critique ? 'critique' : c.alerte ? 'alerte' : '';
        const tete = el('div', 'ps-l-tete');
        const nom = el('div', 'ps-l-nom'); nom.append(el('span', 'ps-f-ic', ICONE[t] || '•'), el('span', 'ps-f-nom', t), el('span', 'ps-f-n', String(l.length)));
        const sous = el('div', 'ps-l-sous');
        resume(c).forEach(([e, txt], i) => { if (i) sous.append(' · '); const s = el('span', null, txt); s.dataset.e = e; sous.append(s); });
        tete.append(nom, sous);
        const corps = el('div', 'ps-l-corps');
        const allumes = l.filter(m => etatPlan(m) !== 'eteint'), eteints = l.filter(m => etatPlan(m) === 'eteint');
        const replies = eteints.length > 8 && opts.interactif;
        const montres = replies ? allumes : allumes.concat(eteints);
        if (montres.length) { const gt = el('div', 'ps-tuiles'); for (const m of montres) gt.append(tuileEquip(m, opts)); corps.append(gt); }
        if (replies) {
          const d = el('details', 'ps-eteints'); d.append(el('summary', null, eteints.length + ' éteints ou absents'));
          const gt = el('div', 'ps-tuiles'); for (const m of eteints) gt.append(tuileEquip(m, opts)); d.append(gt); corps.append(d);
          // l'équipement visé par la vue du bâtiment est peut-être un éteint replié : on le déplie
          if (opts.focus && eteints.some(m => m.ip === opts.focus)) d.open = true;
        }
        ligne.append(tete, corps); g.append(ligne);
      }
      groupes.append(g);
    }
  }
  for (const { t, l } of (opts.tele ? familles : [])) {
    // au mur (mode télé) : les cadres d'avant, les familles qui ont un souci d'abord
    const f = el('section', 'ps-fam');
    const h = el('h4');
    const c = compte(l);
    h.append(el('span', 'ps-f-ic', ICONE[t] || '•'), el('span', 'ps-f-nom', t), el('span', 'ps-f-n', String(l.length)));
    h.append(el('span', 'ps-f-sous', resume(c).map(x => x[1]).join(' · ')));
    f.append(h);
    // au mur : seulement ce qui ne va pas (et l'équipement visé)
    const montres = l.filter(m => etatPlan(m) !== 'ok' && etatPlan(m) !== 'eteint' || m.ip === opts.focus);
    if (montres.length) { const g = el('div', 'ps-tuiles'); for (const m of montres) g.append(tuileEquip(m, opts)); f.append(g); }
    eq.append(f);
  }
  grille.append(res); if (annexes) grille.append(annexes); grille.append(eq); racine.append(grille);
  // 5. le Wi-Fi du site (05/11), à l'écran seulement ; la pastille des bornes y mène
  if (!opts.tele) {
    const w = sectionWifiSite(bornesU);
    if (w) {
      racine.append(w);
      const pw = ch.querySelector('[data-wifi]');
      if (pw) { pw.classList.add('clic'); pw.title = 'Voir le Wi-Fi du site : canaux, puissance, signal des appareils'; pw.onclick = () => w.scrollIntoView({ behavior: 'smooth', block: 'start' }); rendreActivable(pw, pw.onclick); }
    }
    // (lot 179) ses réglages Wi-Fi face au site modèle (wifi.js) : le site UniFi dont les bornes sont celles du plan
    if (window.PhareWifi) { try { const c = window.PhareWifi.encartSite(s, eqs); if (c) racine.append(c); } catch (e) { console.error('Wi-Fi :', e); } }
  }
  return racine;
}

/* Le Wi-Fi d'un site (05/11) : par bande, les canaux que ses bornes occupent
   VRAIMENT à leur largeur — en 80 MHz, 36, 40, 44 et 48 ne font qu'un seul
   canal —, l'occupation, la puissance, ce qu'il faudrait changer ; puis les
   appareils au signal faible, collés à une borne lointaine. À Avelgenwerzh,
   tout cela s'était lu à la main dans le contrôleur : 50 bornes en 80 MHz
   sur un seul canal de 80 MHz, des postes à -82 dBm. */
function blocCanal(bande, canal, largeur) {
  const l = largeur || 20, pas = Math.max(1, l / 5);   // en numéros de canal : 20 MHz = 4
  if (bande === '5 GHz') { const base = canal >= 149 ? 149 : 36; const d = base + Math.floor((canal - base) / pas) * pas; return { cle: d + '/' + l, lib: pas > 4 ? d + '–' + (d + pas - 4) : String(d) }; }
  if (bande === '6 GHz') { const d = 1 + Math.floor((canal - 1) / pas) * pas; return { cle: d + '/' + l, lib: pas > 4 ? d + '–' + (d + pas - 4) : String(d) }; }
  return { cle: canal + '/' + l, lib: String(canal) };
}
function sectionWifiSite(bornes) {
  const aps = (bornes || []).filter(m => m.unifi && (m.unifi.radios || []).some(r => r.canal));
  if (!aps.length) return null;
  const el = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
  const pl = (n, un, des) => n + ' ' + (n > 1 ? des : un);
  const sec = el('section', 'ps-wifi');
  const cl = aps.reduce((t, m) => t + (+(m.unifi.clients) || 0), 0);
  sec.append(el('h3', 'ps-h', 'Wi-Fi du site · ' + pl(aps.length, 'borne', 'bornes') + ' · ' + pl(cl, 'client', 'clients')));
  const bandes = el('div', 'pw-bandes');
  for (const b of ['5 GHz', '2,4 GHz', '6 GHz']) {
    const rs = aps.map(m => ({ m, r: (m.unifi.radios || []).find(r => r.bande === b && r.canal) })).filter(x => x.r);
    if (!rs.length) continue;
    const blocs = new Map();
    for (const x of rs) { const k = blocCanal(b, x.r.canal, x.r.largeur); const g = blocs.get(k.cle) || { lib: k.lib, l: x.r.largeur, n: [], occ: [], cl: 0 }; g.n.push(x); if (x.r.occupation != null) g.occ.push(x.r.occupation); g.cl += +x.r.clients || 0; blocs.set(k.cle, g); }
    const liste = [...blocs.values()].sort((a, b) => parseInt(a.lib, 10) - parseInt(b.lib, 10));
    const largeurs = [...new Set(rs.map(x => x.r.largeur).filter(Boolean))].sort((a, b) => a - b);
    const occ = rs.map(x => x.r.occupation).filter(v => v != null).sort((a, b) => a - b);
    const med = occ.length ? occ[Math.floor(occ.length / 2)] : null;
    // En tête : la bande, sa largeur, son occupation. Puis un VERDICT en toutes
    // lettres — les bornes se gênent-elles ? (05/11 : des barres surmontées de
    // « 1 » ne disaient rien à personne) — et le détail des canaux seulement
    // quand plusieurs bornes en partagent un.
    const c = el('div', 'pw-bande');
    const large = Math.max(...rs.map(x => x.r.largeur || 20));
    const t = el('div', 'pw-tete');
    t.append(el('strong', null, b), el('span', null, [largeurs.length ? largeurs.join(' / ') + ' MHz' : '', pl(rs.length, 'borne', 'bornes'), med != null ? 'occupé à ' + med + ' %' : ''].filter(Boolean).join(' · ')));
    c.append(t);
    const dfs = b === '5 GHz' && rs.some(x => x.r.canal >= 52 && x.r.canal <= 144);
    // les canaux de cette largeur qui existent en Europe (le 2,4 GHz : 1, 6 et 11 ou 1, 5, 9 et 13)
    const dispo = b === '2,4 GHz' ? 3 : (b === '5 GHz' ? ({ 20: dfs ? 19 : 4, 40: dfs ? 9 : 2, 80: dfs ? 4 : 1, 160: dfs ? 2 : 1 })[large] : ({ 20: 24, 40: 12, 80: 6, 160: 3, 320: 1 })[large]) || 1;
    const plein = liste.reduce((a, g) => (g.n.length > a.n.length ? g : a), liste[0]);
    const verdict = el('p', 'pw-verdict');
    if (plein.n.length <= 1) { verdict.dataset.niveau = 'ok'; verdict.textContent = '✓ Une borne par canal (' + liste.map(g => g.lib).join(', ') + ') : elles ne se gênent pas.'; }
    // (réparties au mieux : pas plus d'un quart au-dessus d'un partage égal des canaux qui existent)
    else if (plein.n.length <= Math.ceil(rs.length / Math.min(dispo, rs.length)) * 1.25) { verdict.dataset.niveau = 'ok'; verdict.textContent = '✓ Réparties au mieux : ' + dispo + ' canaux de ' + large + ' MHz existent, au plus ' + plein.n.length + ' bornes sur chacun.'; }
    else { verdict.dataset.niveau = 'alerte'; verdict.textContent = '! ' + plein.n.length + ' bornes sur le même canal (' + plein.lib + ') : elles se partagent son temps d’antenne, alors que ' + dispo + ' canaux de ' + large + ' MHz existent.'; }
    c.append(verdict);
    if (plein.n.length > 1) {
      const rangs = el('div', 'pw-rangs');
      for (const g of liste.slice().sort((a, b) => b.n.length - a.n.length || parseInt(a.lib, 10) - parseInt(b.lib, 10)).slice(0, 8)) {
        const ligne = el('div', 'pw-rang');
        const o = g.occ.length ? Math.round(g.occ.reduce((s, v) => s + v, 0) / g.occ.length) : null;
        ligne.title = 'Canal ' + g.lib + (g.l ? ' (' + g.l + ' MHz)' : '') + ' · ' + pl(g.n.length, 'borne', 'bornes') + (o != null ? ' · occupé à ' + o + ' % en moyenne' : '') + ' · ' + pl(g.cl, 'client', 'clients');
        const piste = el('span', 'pw-piste'); const barre = el('span', 'pw-barre'); barre.style.width = Math.max(3, Math.round(g.n.length / plein.n.length * 100)) + '%'; piste.append(barre);
        ligne.append(el('span', 'pw-can', 'canal ' + g.lib), piste, el('span', 'pw-n', pl(g.n.length, 'borne', 'bornes')));
        rangs.append(ligne);
      }
      if (liste.length > 8) rangs.append(el('span', 'pw-reste', '+ ' + pl(liste.length - 8, 'autre canal', 'autres canaux')));
      c.append(rangs);
    }
    // ce qu'il faudrait changer, en clair (Europe : 5 GHz, 4 canaux de 20 MHz sans DFS, 19 avec)
    const conseils = [];
    if (b === '5 GHz') {
      if (rs.length >= 6 && large >= 80) conseils.push('En ' + large + ' MHz, ' + (large >= 160 ? (dfs ? '2 canaux' : '1 canal') : (dfs ? '4 canaux' : '1 seul canal')) + ' pour ' + pl(rs.length, 'borne', 'bornes') + '. En 40 MHz : ' + (dfs ? 9 : 2) + ' canaux ; en 20 MHz : ' + (dfs ? 19 : 4) + '.');
      if (rs.length >= 6 && !dfs) conseils.push('Aucun canal DFS (52 à 144) : les autoriser dans le contrôleur (Extended 5 GHz Spectrum) passe de 4 à 19 canaux de 20 MHz.');
    }
    if (b === '2,4 GHz') {
      // deux canaux à moins de 5 l'un de l'autre se chevauchent (1, 6, 11 ou 13 ne se gênent pas)
      const us = [...new Set(rs.map(x => x.r.canal))].sort((a, b) => a - b);
      const paires = []; for (let i = 0; i < us.length; i++) for (let j = i + 1; j < us.length; j++) if (us[j] - us[i] < 5) paires.push(us[i] + ' et ' + us[j]);
      if (paires.length) conseils.push('Canaux ' + paires.join(', ') + ' : trop proches, ils se chevauchent. Les espacer de 5 (1, 6, 11 ou 13).');
      if (rs.length > 12) conseils.push(pl(rs.length, 'borne', 'bornes') + ' pour 3 canaux : couper le 2,4 GHz sur une partie d’entre elles allège la bande.');
      if (med != null && med >= 70) conseils.push('Bande occupée à ' + med + ' % : la laisser aux appareils qui n’ont qu’elle, ou la couper sur une partie des bornes.');
    }
    if (b === '6 GHz' && rs.length >= 6 && large >= 160) conseils.push('En 160 MHz, 3 canaux seulement en Europe ; en 80 MHz, 6.');
    // la puissance d'émission : son réglage, et ce qu'elle donne
    const modes = {}; for (const x of rs) { const md = x.r.puissanceMode || '?'; modes[md] = (modes[md] || 0) + 1; }
    const dbm = rs.map(x => x.r.puissance).filter(v => v != null).sort((a, b) => a - b);
    const LIB_P = { auto: 'auto', high: 'haute', medium: 'moyenne', low: 'basse', custom: 'réglée à la main' };
    // (le contrôleur ne dit pas toujours le réglage : la puissance mesurée suffit alors)
    const modesConnus = Object.entries(modes).filter(([k]) => k !== '?');
    if (dbm.length || modesConnus.length) {
      c.append(el('p', 'pw-puissance', 'Puissance : ' + [modesConnus.map(([k, n]) => (LIB_P[k] || k) + (modesConnus.length > 1 ? ' (' + n + ')' : '')).join(', '),
        dbm.length ? (dbm[0] === dbm[dbm.length - 1] ? dbm[0] : dbm[0] + ' à ' + dbm[dbm.length - 1]) + ' dBm' : ''].filter(Boolean).join(' · ')));
      if (rs.length >= 6 && (modes.high || 0) >= rs.length / 2) conseils.push('Puissance haute sur ' + pl(modes.high, 'borne', 'bornes') + ' : avec des bornes proches, les appareils restent accrochés à une borne lointaine. « Moyenne » ou « auto » s’y prête mieux.');
    }
    if (conseils.length) { const ul = el('ul', 'pw-conseils'); for (const x of conseils) ul.append(el('li', null, x)); c.append(ul); }
    bandes.append(c);
  }
  sec.append(bandes);
  // les appareils au signal faible, sur tout le site
  const faibles = [];
  let nf = 0, ntf = 0, lu = false;
  // (50 bornes toutes nommées « U7 Pro » à Avelgenwerzh : le nom seul ne situe rien)
  const homonymes = new Set(), vusN = new Set();
  for (const m of aps) { const n = nomCourt(m); if (vusN.has(n)) homonymes.add(n); vusN.add(n); }
  for (const m of aps) {
    const w = m.wifiClients; if (!w) continue;
    lu = true; nf += +w.faibles || 0; ntf += +w.tresFaibles || 0;
    const nb = nomCourt(m) + (homonymes.has(nomCourt(m)) ? ' (' + m.ip + ')' : '');
    for (const p of (w.pires || [])) faibles.push(Object.assign({ borne: nb, borneIp: m.ip }, p));
  }
  if (lu) {
    const f = el('div', 'pw-faibles');
    f.append(el('strong', null, nf ? pl(nf, 'appareil', 'appareils') + ' au signal faible (sous -75 dBm' + (ntf ? ', dont ' + ntf + ' sous -80' : '') + ')' : 'Aucun appareil au signal faible (sous -75 dBm)'));
    if (nf) {
      f.append(el('span', 'pw-f-aide', ' — accrochés à une borne lointaine, ou loin de toute borne : appels qui hachent, débit faible.'));
      const ul = el('ul');
      for (const p of faibles.sort((a, b) => a.signal - b.signal).slice(0, 12)) {
        const li = el('li');
        li.append(el('b', null, p.nom || 'appareil inconnu'), document.createTextNode((p.nom ? '' : (p.fabricant ? ' (' + p.fabricant + ')' : '')) + ' · ' + p.signal + ' dBm · ' + p.bande + ' · sur ' + p.borne));
        if (p.ip) li.title = p.ip;
        ul.append(li);
      }
      f.append(ul);
    }
    sec.append(f);
  }
  return sec;
}
// plusieurs sites ne font UN bâtiment (une bulle, un plan, un onglet par réseau) que s'ils sont la DG
const unBatiment = (l) => l.length > 1 && batimentDe(l[0], l).length === l.length;
window.PhareSite = { construire: construirePlanSite, etat: etatPlan, ipDans, batiment: batimentDe, unBatiment, siteBatiment, nomBatiment, normaliser: normaliserMachine,
  // (lot 261) le plan « Branchements » d'un bâtiment, en version murale, pour la télé : s le site (ou le bâtiment réuni), bat ses
  // réseaux, eqs ses machines ; rend l'élément à poser, ou null
  planMur: (s, bat, eqs, details, rafraichir) => {
    if (!window.PhareBranchements || !window.PhareBranchements.mur) return null;
    const cle = bat.length > 1 ? 'bat:' + (String(bat[0].batiment || '').trim().toLowerCase() || bat[0].cidr) : s.cidr;
    const tel = (dernierEtat && dernierEtat.telephonie) || [];
    return window.PhareBranchements.mur(s, eqs, { details, tous: eqs, cle, rafraichir, telephonie: { vlan: telProfil().vlan, ici: telephonieDuSite(s, tel, bat).ici, tous: tel } });
  } };

/* ---- bulle d'un port : que se passe-t-il derrière CETTE prise ? ------------
   Machines identifiées, voisin LLDP, description saisie sur le switch,
   vitesse, erreurs par heure, PoE, et les repères qui comptent : liaison
   montante, petit switch non supervisé, boucle. Lu dans /api/switch — servi à
   part de l'inventaire (quelques Ko par switch) — et gardé une minute. */
const detailsSwitchCache = new Map();   // ip -> { t, d } (d = null : pas encore lu)
let relectureDetailsPlan = false;       // (lot 230) une relecture du détail des switchs d'un plan en cours
// (lot 231, « toujours pas mon autocom sur le plan ») la relecture ne se faisait qu'au moment où le plan se redessinait : un plan
// simplement regardé ne la déclenchait jamais. Toutes les minutes, tant que le schéma « Branchements » est à l'écran, il se
// redessine — ce qui relit le détail de plus d'une minute (le schéma ne change que si le détail a changé ; jamais pendant une
// modification de la disposition)
setInterval(() => {
  try { if (!document.hidden && sitePlanOrigine && !$('#vuePlan').hidden && vuePrefs('plan') === 'branchements') rendrePlanSite(); } catch { /* rien */ }
}, 60000);
let bullePortOuverte = null;            // { ip, index } de la bulle affichée
function portCourt(nom) { return String(nom || '').replace('GigabitEthernet', 'Gi').replace('FastEthernet', 'Fa').replace(/\s*Interface$/i, ''); }
async function lireDetailSwitch(ip) {
  const c = detailsSwitchCache.get(ip);
  if (c && Date.now() - c.t < 60000) return c.d;
  let d = null;
  try {
    const r = await fetch('/api/switch?ip=' + encodeURIComponent(ip), { cache: 'no-store' });
    if (r.ok) d = await r.json();
  } catch { /* serveur injoignable : la bulle dit ce qu'elle sait sans le détail */ }
  if (!d || !Array.isArray(d.ports)) d = null;   // « {} » : lecture détaillée pas encore faite
  detailsSwitchCache.set(ip, { t: Date.now(), d });
  return d;
}
function portDuDetail(d, index) { return d ? (d.ports || []).find(x => +x.index === +index) || null : null; }
/* Repère d'un port d'après sa lecture détaillée : la forme le dit (coin en
   triangle = à vérifier, case percée = liaison montante), le titre l'écrit. */
// bloqué par le spanning-tree (switch UniFi, 03/11) : le lien est actif, le trafic ne passe plus
const stpBloque = (p) => !!(p && p.up && /^(blocking|discarding|broken)$/.test(p.stp || ''));
function reperePort(p) {
  if (!p) return null;
  if (p.boucle || p.cache || stpBloque(p) || (p.erreursH != null && p.erreursH >= 100) || (p.up && p.duplex === 'half')) return 'verifier';
  if (p.uplink) return 'liaison';
  return null;
}
function marquerPortsSwitch(carte, d) {
  if (!carte || !d) return;
  for (const c of carte.querySelectorAll('.psw-port')) {
    const p = portDuDetail(d, c.dataset.index);
    const r = reperePort(p);
    if (r) c.dataset.repere = r; else delete c.dataset.repere;
    if (!p) continue;
    const bouts = [portCourt(p.nom) + (p.up ? ' : actif' : ' : inactif')];
    if (p.alias) bouts.push('« ' + p.alias + ' »');
    if (p.boucle) bouts.push('⚠ boucle avec ' + portCourt(p.boucle));
    if (stpBloque(p)) bouts.push('⛔ bloqué par le spanning-tree');
    if (p.cache) bouts.push('⚠ petit switch non supervisé');
    if (p.uplink) bouts.push('↑ liaison' + (p.voisin ? ' vers ' + p.voisin : ''));
    c.title = bouts.join(' · ') + ' — cliquer pour le détail';
  }
}
function trouverBoutonPort(ip, index) {
  const carte = [...document.querySelectorAll('#planCorps .plan-sw[data-ip]')].find(x => x.dataset.ip === ip);
  return carte ? [...carte.querySelectorAll('.psw-port')].find(x => +x.dataset.index === +index) || null : null;
}
/* Machines derrière la prise : celles que le serveur a placées sur ce port, et,
   à défaut de lecture détaillée, celles dont la fiche dit « branchée ici ». */
function machinesDuPort(sw, pt, p) {
  const vues = new Map();
  for (const x of listeDe(p && p.machines)) if (x && x.ip) vues.set(x.ip, x.nom || x.ip);
  const nomPort = portCourt(pt.nom);
  for (const m of machinesCache) {
    const b = m.branchement;
    if (b && b.switchIp === sw.ip && portCourt(b.port) === nomPort && !vues.has(m.ip)) vues.set(m.ip, m.nom ? String(m.nom).split('.')[0] : m.ip);
  }
  return [...vues.entries()].map(([ip, nom]) => ({ ip, nom }));
}
function placerBullePort(bouton) {
  const bulle = $('#bullePort'), cont = $('#vuePlan');
  if (!bulle || !cont || !bouton || !bouton.isConnected) return;
  const rc = cont.getBoundingClientRect(), rb = bouton.getBoundingClientRect();
  const larg = bulle.offsetWidth || 340;
  let x = rb.left - rc.left + rb.width / 2 - larg / 2;
  x = Math.max(8, Math.min(x, rc.width - larg - 8));
  bulle.style.left = Math.round(x) + 'px';
  bulle.style.top = Math.round(rb.bottom - rc.top + 10) + 'px';
  // la pointe vise le port, même quand la bulle est décalée vers un bord
  bulle.style.setProperty('--pointe', Math.round(rb.left - rc.left + rb.width / 2 - x) + 'px');
}
function fermerBullePort(rendreLeFocus) {
  const ouverte = bullePortOuverte;
  bullePortOuverte = null;
  const bulle = $('#bullePort');
  if (bulle) bulle.hidden = true;
  if (!ouverte) return;
  const b = trouverBoutonPort(ouverte.ip, ouverte.index);
  if (b) { b.setAttribute('aria-expanded', 'false'); if (rendreLeFocus) b.focus(); }
}
async function ouvrirBullePort(sw, pt, bouton) {
  const bulle = $('#bullePort'); if (!bulle) return;
  // second clic sur le même port : on referme
  if (bullePortOuverte && bullePortOuverte.ip === sw.ip && +bullePortOuverte.index === +pt.index) { fermerBullePort(true); return; }
  fermerBullePort(false);
  bullePortOuverte = { ip: sw.ip, index: pt.index };
  bouton.setAttribute('aria-expanded', 'true');
  $('#bullePortTitre').textContent = String(sw.nom || sw.ip).split('.')[0] + ' · ' + portCourt(pt.nom || ('port ' + pt.index));
  const corps = $('#bullePortCorps'); corps.textContent = '';
  const att = document.createElement('p'); att.className = 'sd-attente'; att.textContent = 'Lecture du port…';
  corps.append(att);
  bulle.hidden = false;
  placerBullePort(bouton);
  $('#bullePortFermer').focus({ preventScroll: true });
  const d = await lireDetailSwitch(sw.ip);
  // entre-temps, une autre bulle a pu prendre la place, ou celle-ci être fermée
  if (!bullePortOuverte || bullePortOuverte.ip !== sw.ip || +bullePortOuverte.index !== +pt.index) return;
  remplirBullePort(sw, pt, d);
  const carte = [...document.querySelectorAll('#planCorps .plan-sw[data-ip]')].find(x => x.dataset.ip === sw.ip);
  if (d) marquerPortsSwitch(carte, d);
  placerBullePort(trouverBoutonPort(sw.ip, pt.index) || bouton);
}
function remplirBullePort(sw, pt, d) {
  const corps = $('#bullePortCorps'); if (!corps) return;
  corps.textContent = '';
  const p = portDuDetail(d, pt.index);
  const up = p ? !!p.up : !!pt.operUp;
  // l'état, en toutes lettres et avec son glyphe
  const etat = document.createElement('p'); etat.className = 'bp-etat'; etat.dataset.etat = up ? 'ok' : 'bas';
  const bouts = [up ? '▲ actif' : '▽ inactif'];
  if (p && up && p.vitesse) bouts.push(p.vitesse >= 1000 ? (p.vitesse / 1000).toString().replace('.', ',') + ' Gb/s' : p.vitesse + ' Mb/s');
  if (p && up && p.duplex) bouts.push(p.duplex === 'half' ? '⚠ half-duplex' : 'full-duplex');
  etat.textContent = bouts.join(' · ');
  corps.append(etat);
  if (p && p.alias) {
    const al = document.createElement('p'); al.className = 'bp-alias';
    al.textContent = '« ' + p.alias + ' »'; al.title = 'Description saisie sur le switch';
    corps.append(al);
  }
  // les repères d'abord : c'est pour eux qu'on clique
  const rep = [];
  if (p && p.boucle) rep.push(['alerte', '⚠ Boucle : ce port est câblé sur ' + portCourt(p.boucle) + ' du même switch. Le spanning-tree en bloque normalement un — câble à retirer.']);
  if (stpBloque(p)) rep.push(['alerte', '⛔ Bloqué par le spanning-tree : le lien est actif mais ne fait plus passer le trafic — un câble forme une boucle (ou c’est un lien de secours voulu).']);
  if (p && p.cache) rep.push(['alerte', '⚠ Petit switch non supervisé derrière la prise : ' + p.macs + ' appareil' + (p.macs > 1 ? 's' : '') + (p.nbVoisins >= 2 ? ', ' + p.nbVoisins + ' voisins LLDP' : '') + '.']);
  if (p && p.erreursH != null && p.erreursH >= 100) rep.push([p.erreursH >= 10000 ? 'critique' : 'alerte', '⚠ ' + fmtNb(p.erreursH) + ' erreurs/h en entrée : câble, prise ou carte réseau à vérifier.']);
  if (p && up && p.duplex === 'half') rep.push(['alerte', '⚠ Half-duplex : négociation de vitesse à vérifier.']);
  if (p && p.uplink) rep.push(['info', '↑ Liaison montante' + (p.voisin ? ' vers ' + p.voisin : '') + ' : les appareils vus ici sont ceux du réseau en aval, pas des machines branchées sur la prise.']);
  if (p && p.borne) rep.push(['info', '📶 Borne Wi-Fi' + (p.voisin ? ' ' + p.voisin : '') + ' : les appareils vus sont ses clients sans fil.']);
  // (lot 103) un port qui mène à un switch : tout ce qu'il voit est derrière lui, pas branché sur ce port
  const msPort = machinesDuPort(sw, pt, p);
  const swAval = msPort.map(x => machinesCache.find(y => y.ip === x.ip)).filter(m => m && m.type === 'Equipement reseau' && m.ip !== sw.ip);
  if (swAval.length && msPort.length > swAval.length) {
    const noms = swAval.map(m => String(m.nom || m.ip).split('.')[0]);
    rep.push(['info', '↓ Ce port mène à ' + noms.join(' et ') + ' (switch' + (swAval.length > 1 ? 's' : '') + ') : les autres appareils listés sont derrière ' + (swAval.length > 1 ? 'l’un d’eux' : 'lui') + ', pas branchés sur ce port.']);
  }
  if (rep.length) {
    const ul = document.createElement('ul'); ul.className = 'bp-reperes';
    for (const [niv, t] of rep) { const li = document.createElement('li'); li.dataset.niveau = niv; li.textContent = t; ul.append(li); }
    corps.append(ul);
  }
  const dl = document.createElement('dl'); dl.className = 'sd-infos bp-infos';
  // qui est branché : la question qu'on se pose en cliquant
  const ms = msPort;
  if (ms.length) {
    const box = document.createElement('span'); box.className = 'bp-machines';
    for (const x of ms) {
      const m = machinesCache.find(y => y.ip === x.ip);
      const bt = document.createElement('button'); bt.type = 'button'; bt.className = 'lien-txt';
      bt.textContent = x.nom + (x.nom !== x.ip ? ' (' + x.ip + ')' : '');
      bt.title = 'Ouvrir la fiche';
      bt.onclick = () => { if (m) ouvrirHote(m); };
      if (!m) bt.disabled = true;
      box.append(bt);
    }
    ligneInfo(dl, 'Branché', box);
  } else if (p && p.macs && !p.uplink) {
    ligneInfo(dl, 'Branché', p.macs + ' appareil' + (p.macs > 1 ? 's' : '') + ' vu' + (p.macs > 1 ? 's' : '') + ', aucun identifié');
  } else if (p) {
    ligneInfo(dl, 'Branché', p.uplink ? 'le réseau en aval (liaison)' : 'aucun appareil vu');
  }
  // voisins LLDP : nom, port d'en face, nature
  const vs = d ? (d.voisins || []).filter(v => +v.ifIndex === +pt.index) : [];
  if (vs.length) {
    const t = vs.slice(0, 4).map(v => {
      const nat = v.telephone ? 'téléphone' : (v.borne ? 'borne Wi-Fi' : (v.pont ? 'switch' : ''));
      return (v.nom || 'anonyme') + (v.portDistant ? ' (port ' + portCourt(v.portDistant) + ')' : '') + (nat ? ' · ' + nat : '');
    }).join(' ; ') + (vs.length > 4 ? ' ; et ' + (vs.length - 4) + ' autre(s)' : '');
    ligneInfo(dl, vs.length > 1 ? 'Voisins LLDP' : 'Voisin LLDP', t);
  } else if (p && p.voisin) ligneInfo(dl, 'Voisin LLDP', p.voisin);
  else if (p) ligneInfo(dl, 'Voisin LLDP', 'aucun');
  if (p) {
    ligneInfo(dl, 'Débit', p.kbpsIn != null
      ? '↓ ' + debit(p.kbpsIn) + ' · ↑ ' + debit(p.kbpsOut) + (p.charge != null ? ' (' + p.charge + ' % de la vitesse)' : '')
      : 'mesuré à la prochaine lecture', (p.charge != null && p.charge >= 90) ? 'alerte' : null);
    ligneInfo(dl, 'Erreurs', (p.erreursH != null ? fmtNb(p.erreursH) + ' /h' : 'taux mesuré à la prochaine lecture')
      + ' · ' + fmtNb(p.erreursTotal || 0) + ' depuis le démarrage du switch',
      (p.erreursH != null && p.erreursH >= 100) ? (p.erreursH >= 10000 ? 'critique' : 'alerte') : null);
    let poe = p.poe ? '⚡ alimenté par le switch' : 'non alimenté';
    if (d && d.poe && d.poe.budgetW) poe += ' · budget du switch : ' + String(d.poe.consoW ?? '?').replace('.', ',') + ' W sur ' + d.poe.budgetW + ' W';
    ligneInfo(dl, 'PoE', poe);
    if (p.macs != null) ligneInfo(dl, 'Adresses MAC', String(p.macs));
    // sa configuration (06/11) : VLAN natif et VLAN étiquetés, avec leur nom
    const vl = vlansDuPort(p, d);
    if (vl) ligneInfo(dl, 'VLAN', vl.long);
    if (p.coupe) ligneInfo(dl, 'Configuration', '⛔ port coupé sur le switch (désactivé)', 'alerte');
  }
  if (dl.children.length) corps.append(dl);
  const pied = document.createElement('p'); pied.className = 'bp-lu';
  if (!d) pied.textContent = 'Lecture détaillée de ce switch pas encore faite (une toutes les 15 minutes) : seul l’état actif / inactif est connu.';
  else if (!p) pied.textContent = 'Interface non physique (VLAN, agrégat, interface nulle…) : pas de détail de prise.';
  else {
    const lu = (d.resume && d.resume.lu) ? horodateCourt(d.resume.lu) : '';
    pied.textContent = (lu ? 'Lu' + lu + ' — l' : 'L') + 'ecture détaillée toutes les 15 minutes.';
  }
  corps.append(pied);
}
if ($('#bullePortFermer')) $('#bullePortFermer').onclick = () => fermerBullePort(true);
document.addEventListener('keydown', (ev) => {
  if (ev.key === 'Escape' && bullePortOuverte) fermerBullePort(true);
});
// un clic ailleurs referme la bulle (pas un clic dedans, ni sur un autre port)
document.addEventListener('pointerdown', (ev) => {
  if (!bullePortOuverte) return;
  const bulle = $('#bullePort');
  if ((bulle && bulle.contains(ev.target)) || (ev.target.closest && ev.target.closest('.psw-port'))) return;
  fermerBullePort(false);
});
window.addEventListener('resize', () => { if (bullePortOuverte) placerBullePort(trouverBoutonPort(bullePortOuverte.ip, bullePortOuverte.index)); });

// l'adresse d'un site vient d'être donnée : son plan le dit tout de suite
document.addEventListener('phare:lieux', () => { if (!$('#vuePlan').hidden) rendrePlanSite(); });
/* (ADRIA, modification locale) VUE PHYSIQUE du plan : un même appareil joignable à plusieurs adresses (une
   par VLAN : le switch cœur en .4 partout) n'y fait qu'UNE ligne. Même type, même nom SNMP, même description,
   même nombre de ports, même durée de fonctionnement à 30 minutes près (les adresses sont mesurées l'une après
   l'autre) et même nombre de ports actifs à un près : c'est le même appareil. Seul le dessin est regroupé : chaque adresse reste relevée et surveillée, et ses
   alertes comptent toujours pour le site. Les liens (branchements, voisins LLDP) qui visaient une adresse
   regroupée sont redirigés vers la ligne gardée. Le bouton de l'en-tête repasse en vue logique (une ligne
   par adresse), choix retenu par le navigateur. */
let planPhysique = (() => { try { return localStorage.getItem('phare.plan.physique') !== '0'; } catch (e) { return true; } })();
function fusionnerAppareils(eqs, details) {
  const alias = new Map();
  if (!planPhysique) return { eqs, details, alias };
  const memeAppareil = (a, b) => Math.abs((+a.snmp.uptimeSec || 0) - (+b.snmp.uptimeSec || 0)) < 30 * 60 && Math.abs((+a.snmp.portsActifs || 0) - (+b.snmp.portsActifs || 0)) <= 1;
  const groupes = new Map();
  for (const m of eqs) {
    const sn = m.snmp;
    if (!(m.type === 'Equipement reseau' || m.type === 'Routeur') || !sn || !sn.atteignable || !sn.sysName || !sn.nbPorts || sn.uptimeSec == null) continue;
    const k = [m.type, sn.sysName, sn.sysDescr || '', sn.nbPorts].join('|');
    if (!groupes.has(k)) groupes.set(k, []);
    groupes.get(k).push(m);
  }
  const rang = (m) => { const e = etatPlan(m); return e === 'critique' ? 0 : (e === 'alerte' ? 1 : 2); };
  const remplacants = new Map(), det2 = new Map(details);
  for (const ms of groupes.values()) {
    const restants = ms.slice();
    while (restants.length > 1) {
      const base = restants.shift(), lot = [base];
      for (let i = restants.length - 1; i >= 0; i--) if (memeAppareil(base, restants[i])) lot.push(restants.splice(i, 1)[0]);
      if (lot.length < 2) continue;
      lot.sort((a, b) => rang(a) - rang(b) || numIp(a.ip) - numIp(b.ip));
      const rep = lot[0], ips = lot.map(m => m.ip).sort((a, b) => numIp(a) - numIp(b));
      const clone = Object.assign({}, rep, { nom: (rep.nom || rep.snmp.sysName) + ' · ' + lot.length + ' adresses', adressesFusionnees: ips });
      if (lot.some(m => m.roleReseau === 'maitre')) clone.roleReseau = 'maitre';
      remplacants.set(rep.ip, clone);
      for (const m of lot) if (m !== rep) alias.set(m.ip, rep.ip);
      if (!det2.has(rep.ip)) { const avec = lot.find(m => details.has(m.ip)); if (avec) det2.set(rep.ip, details.get(avec.ip)); }
    }
  }
  if (!alias.size) return { eqs, details, alias };
  const re = (ip) => alias.get(ip) || ip;
  const eqs2 = [];
  for (const m of eqs) {
    if (alias.has(m.ip)) continue;
    let x = remplacants.get(m.ip) || m;
    if (x.branchement && alias.has(x.branchement.switchIp)) x = Object.assign({}, x, { branchement: Object.assign({}, x.branchement, { switchIp: re(x.branchement.switchIp) }) });
    if (Array.isArray(x.cartesBranchees) && x.cartesBranchees.some(c => c && alias.has(c.switchIp))) x = Object.assign({}, x, { cartesBranchees: x.cartesBranchees.map(c => (c && alias.has(c.switchIp)) ? Object.assign({}, c, { switchIp: re(c.switchIp) }) : c) });   // (ADRIA) cartes GLPI
    eqs2.push(x);
  }
  const det3 = new Map();
  for (const [ip, d] of det2) {
    if (alias.has(ip)) continue;
    det3.set(ip, d && Array.isArray(d.voisins) ? Object.assign({}, d, { voisins: d.voisins.map(v => (v && v.ip && alias.has(v.ip)) ? Object.assign({}, v, { ip: re(v.ip) }) : v) }) : d);
  }
  return { eqs: eqs2, details: det3, alias };
}
function rendrePlanSite() {
  if (!sitePlanOrigine) return;
  // le site à jour (un renommage, une adresse donnée), puis son bâtiment
  const frais = sitesInventaire().find(x => x.cidr === sitePlanOrigine.cidr);
  if (frais) sitePlanOrigine = frais;
  const bat = batimentDe(sitePlanOrigine, sitesInventaire());
  if (bat.length > 1 && reseauPlan !== 'tous' && !bat.some(x => x.cidr === reseauPlan)) reseauPlan = 'tous';
  const membres = bat.length > 1 && reseauPlan !== 'tous' ? bat.filter(x => x.cidr === reseauPlan) : bat;
  planBatiment = membres.length > 1;
  const s = planBatiment ? siteBatiment(membres) : membres[0];
  sitePlanCourant = planBatiment ? sitePlanOrigine : membres[0];
  $('#planNom').textContent = s.nom;
  rendreOngletsReseaux(bat);
  // on inclut les sous-réseaux rattachés au site (Wi-Fi d'un établissement…)
  const cidrs = new Set(membres.map(x => x.cidr));
  // (12/11) un datacenter : aucune machine n'a son adresse — son nœud SimpliVity et l'arbitre
  const eqsBruts = s.dc ? machinesDatacenter(s) : machinesCache.filter(m => cidrs.has(m.siteCidr || m.cidr));
  const detailsBruts = new Map(); for (const [ip, c] of detailsSwitchCache) if (c && c.d) detailsBruts.set(ip, c.d);
  const fusionPlan = s.dc ? { eqs: eqsBruts, details: detailsBruts } : fusionnerAppareils(eqsBruts, detailsBruts);   // (ADRIA) vue physique
  const eqs = fusionPlan.eqs;
  const dcI = s.dc ? ((dernierEtat && dernierEtat.datacenters) || []).find(x => x.cle === s.dc) : null;
  // où est le site : son adresse si on l'a donnée, et le bouton pour la donner ou la corriger
  const ou = window.PhareAccueil && window.PhareAccueil.ouEst ? window.PhareAccueil.ouEst(membres[0]) : null;
  // la ligne sous le nom : sous-réseau(x), nature, adresse
  const reseaux = [...new Set(eqs.map(m => m.cidr).filter(c => c && !cidrs.has(c)))];
  $('#planMeta').textContent = [(s.dc ? 'routeur Orange ' + String(s.cidr).replace(/\/32$/, '') : (planBatiment ? membres.length + ' réseaux · ' + membres.map(x => x.cidr).join(' · ') : s.cidr) + (reseaux.length ? ' + ' + reseaux.join(', ') : '')),
    s.dc ? 'Datacenter ' + ((dcI && dcI.role) || '') : (NOM_TYPE[s.type] || s.type), s.pole || '', ou ? (ou.exact ? '⌖ ' + ou.texte : ou.texte) : '', s.nonPhysique ? libelleNonPhysique(s, sitesInventaire()) : ''].filter(Boolean).join(' · ');   // (lot 289)
  // un bâtiment entier : on le relève et on le place d'un coup ; renommer ou
  // oublier se fait réseau par réseau (son onglet)
  $('#planRenommer').hidden = planBatiment; $('#planOublier').hidden = planBatiment;
  $('#planRelever').textContent = planBatiment ? 'Relever le bâtiment' : 'Relever ce site';
  $('#planRelever').hidden = !!s.dc;   // un datacenter n'a pas de réseau à lui à relever
  // (ADRIA) bascule vue physique (un appareil = une ligne) / vue logique (une ligne par adresse)
  let btPhys = document.getElementById('planPhysique');
  if (!btPhys && $('#planRelever')) {
    btPhys = document.createElement('button'); btPhys.type = 'button'; btPhys.className = 'au-voir'; btPhys.id = 'planPhysique';
    $('#planRelever').before(btPhys);
    btPhys.onclick = () => { planPhysique = !planPhysique; try { localStorage.setItem('phare.plan.physique', planPhysique ? '1' : '0'); } catch (e) { /* tant pis */ } rendrePlanSite(); };
  }
  if (btPhys) {
    btPhys.textContent = planPhysique ? 'Vue logique' : 'Vue physique';
    btPhys.title = planPhysique ? 'Vue physique affichée (un appareil = une ligne). Passer en vue logique : une ligne par adresse IP.' : 'Vue logique affichée (une ligne par adresse IP). Passer en vue physique : un appareil = une ligne.';
    btPhys.hidden = !!s.dc;
  }
  const ba = $('#planAdresse');
  if (ba) {
    ba.textContent = ou && ou.exact ? 'Modifier l’adresse' : 'Donner l’adresse';
    ba.title = planBatiment ? 'Pour les ' + membres.length + ' réseaux du bâtiment' : '';
    ba.onclick = () => { if (window.PhareAccueil) window.PhareAccueil.situer(membres[0], planBatiment ? membres.slice(1) : []); };
  }
  const corps = $('#planCorps');
  // les voisins LLDP des switchs déjà lus : de quoi dire qui est branché sur qui
  const details = fusionPlan.details;   // (ADRIA) vue physique : liens redirigés vers la ligne gardée
  // (lot 183) « Branchements » : qui est branché où, en arbre (branchements.js) — la vue d'origine reste celle par défaut
  const vueBr = !s.dc && !!window.PhareBranchements && vuePrefs('plan') === 'branchements';
  // (lot 251) « Hyperviseurs » : sur la page d'un datacenter, quelle VM tourne sur quel ESXi (hyperviseurs.js)
  const vueHv = !!s.dc && !!window.PhareHyperviseurs && vuePrefs('plan-dc') === 'hyperviseurs';
  majBasculePlan(vueBr ? 'branchements' : vueHv ? 'hyperviseurs' : 'plan', s.dc ? !!window.PhareHyperviseurs : !!window.PhareBranchements, !!s.dc);
  if (vueHv) {
    fermerBullePort(false);
    // l'état de chaque VM selon Phare, en direct : par son adresse, sinon par son nom (une VM sans VMware Tools n'a pas
    // d'adresse dans le vCenter) ; ses alertes vives, en problème court
    const nomsHv = (m) => [nomCourt(m), m.nomAdressage, String(m.nom || '').split('.')[0]].filter(Boolean).map(x => String(x).toLowerCase());
    const etatHv = (ip, nom) => {
      let m = ip ? machinesCache.find(x => x.ip === ip) : null;
      if (!m && nom) { const n = String(nom).toLowerCase(); m = machinesCache.find(x => nomsHv(x).includes(n)); }
      if (!m) return null;
      const al = alertesDeMachine(m.ip).filter(a => !a.acquitte && !a.silence)
        .sort((a, b) => (a.gravite === 'critique' ? 0 : 1) - (b.gravite === 'critique' ? 0 : 1)).map(a => ({ g: a.gravite, t: problemeCourt(a.raison) }));
      return { ip: m.ip, etat: etatPlan(m), alertes: al };
    };
    const v = window.PhareHyperviseurs.vue({ etat: etatHv, ouvrir: (ip) => ouvrirMachineIp(ip) });
    if (corps.firstElementChild !== v || corps.childElementCount !== 1) corps.replaceChildren(v);
    return;
  }
  if (vueBr) {
    fermerBullePort(false);
    // (lot 205) le schéma de chaque bâtiment, façades et câbles (branchements.js) ; sa disposition est celle du BÂTIMENT (son
    // nom déclaré, sinon son premier réseau), quel que soit l'onglet de réseau ouvert
    const cleDisp = bat.length > 1 ? 'bat:' + (String(bat[0].batiment || '').trim().toLowerCase() || bat[0].cidr) : s.cidr;
    // (lot 230, « pourquoi l'autocom met du temps à apparaître ? ») le détail des switchs déjà lus était gardé tant que la page
    // restait ouverte : relu dès qu'il a plus d'une minute, puis le schéma se refait (s'il a changé)
    const vieux = eqs.filter(m => m.type === 'Equipement reseau' && m.ip).map(m => m.ip)
      .filter(ip => { const c = detailsSwitchCache.get(ip); return c && c.d && Date.now() - c.t >= 60000; });
    if (vieux.length && !relectureDetailsPlan) {
      relectureDetailsPlan = true;
      Promise.all(vieux.map(ip => lireDetailSwitch(ip))).finally(() => { relectureDetailsPlan = false; if (!$('#vuePlan').hidden && sitePlanOrigine) rendrePlanSite(); });
    }
    // (lot 235) la téléphonie du site : l'autocom reconnu à sa prise y prend le nom, l'adresse et l'état de celui que Phare suit
    const tousTelBx = (dernierEtat && dernierEtat.telephonie) || [];
    const telBx = { vlan: telProfil().vlan, ici: telephonieDuSite(s, tousTelBx, bat).ici, tous: tousTelBx };
    const v = window.PhareBranchements.vue(s, eqs, { details, tous: machinesCache, cle: cleDisp, lireDetail: lireDetailSwitch, telephonie: telBx,
      rafraichir: () => { if (!$('#vuePlan').hidden && sitePlanOrigine) rendrePlanSite(); }, ouvrir: (ip) => ouvrirMachineIp(ip) });
    if (corps.firstElementChild !== v || corps.childElementCount !== 1) corps.replaceChildren(v);
    return;
  }
  corps.replaceChildren(construirePlanSite(s, eqs, { interactif: true, alertes: dernierEtat ? dernierEtat.alertes : [], details, batiment: bat,
    reseauxReconnus: (dernierEtat && dernierEtat.reseauxReconnus) || [], telephonie: (dernierEtat && dernierEtat.telephonie) || [] }));
  appliquerSwitchVise();   // (lot 95) le switch qu'on est venu voir depuis la liste ou la fiche
  if (!eqs.length) { fermerBullePort(false); return; }
  const avecGrille = eqs.filter(m => (m.type === 'Routeur' || m.type === 'Equipement reseau') && m.snmp && m.snmp.atteignable && m.snmp.nbPorts);
  // la grille se lit seule : la légende dit ce que veulent dire les formes,
  // et qu'un port se clique
  if (avecGrille.length) {
    const lg = document.createElement('p'); lg.className = 'plan-legende';
    const ex = (attrs, txt) => {
      const s = document.createElement('span'); s.className = 'pl-ex';
      const c = document.createElement('i'); c.className = 'pl-case'; c.setAttribute('aria-hidden', 'true');
      for (const [k, v] of Object.entries(attrs)) c.dataset[k] = v;
      s.append(c, document.createTextNode(txt));
      return s;
    };
    const aide = document.createElement('span'); aide.className = 'pl-aide'; aide.textContent = 'Un port se clique :';
    lg.append(aide, ex({ up: '1' }, 'actif'), ex({ up: '0' }, 'inactif'), ex({ up: '1', repere: 'liaison' }, 'liaison montante'),
      ex({ up: '1', repere: 'verifier' }, 'à vérifier'));
    if (avecGrille.some(m => m.poe)) lg.append(ex({ up: '1', poe: '1' }, 'alimenté en PoE'));
    const res = corps.querySelector('.ps-reseau');
    if (res) res.append(lg);
  }

  // Le plan vient d'être redessiné (nouvel inventaire) : une bulle ouverte se
  // raccroche à la NOUVELLE case de son port, sans se refermer ni sauter.
  if (bullePortOuverte) {
    const b = trouverBoutonPort(bullePortOuverte.ip, bullePortOuverte.index);
    if (b) { b.setAttribute('aria-expanded', 'true'); placerBullePort(b); } else fermerBullePort(false);
  }
  // repères des ports (boucle, switch caché, liaison) : lecture détaillée de
  // chaque switch du site, gardée une minute ; si elle apporte des voisins LLDP
  // encore inconnus, l'arbre du câblage se redessine (une fois)
  Promise.all(avecGrille.map(sw => lireDetailSwitch(sw.ip).then(d => ({ sw, d })))).then(rs => {
    let neuf = false;
    for (const { sw, d } of rs) {
      if (!d) continue;
      if (!details.has(sw.ip)) neuf = true;
      const carte = [...document.querySelectorAll('#planCorps .plan-sw[data-ip]')].find(x => x.dataset.ip === sw.ip);
      marquerPortsSwitch(carte, d);
    }
    if (neuf && !$('#vuePlan').hidden && sitePlanOrigine) rendrePlanSite();
  });
  // « ?port=ip:index » (ou ip:nom) : la bulle de ce port, dès que sa case existe
  if (window.__portAuto) {
    const [ipP, qui] = String(window.__portAuto).split(/:(.+)/);
    const sw = avecGrille.find(x => x.ip === ipP);
    if (sw) {
      const pt = (sw.snmp.ports || []).find(x => String(x.index) === qui || portCourt(x.nom) === portCourt(qui));
      const b = pt ? trouverBoutonPort(sw.ip, pt.index) : null;
      if (b) { window.__portAuto = null; ouvrirBullePort(sw, pt, b); }
    }
  }
}

/* ---- courbes d'historique -------------------------------------------------
   Tracées à la main en SVG : l'outil doit fonctionner sur un intranet coupé
   d'Internet, donc pas de bibliothèque de graphiques. Un instantané ne dit pas
   si un disque se remplit ou si une charge dérive — c'est tout l'objet. */

const PERIODES = [
  { cle: 'jour', nom: '24 h' },
  { cle: 'semaine', nom: '7 jours' },
  { cle: 'mois', nom: '30 jours' },
  { cle: 'an', nom: '1 an' },
];
/* carte.js, chargé avant celui-ci, déclare déjà SVGNS et elSvg dans la portée
   globale commune aux deux scripts. On ne redéclare donc rien : un simple
   « const SVGNS » ici suffisait à faire échouer TOUT app.js. */
function elementSvg(nom, attrs) {
  const e = document.createElementNS('http://www.w3.org/2000/svg', nom);
  for (const k in attrs) e.setAttribute(k, attrs[k]);
  return e;
}
async function lireHistorique(requete) {
  try {
    const r = await fetch('/api/historique?' + requete, { cache: 'no-store' });
    const d = await r.json();
    return Array.isArray(d.points) ? d.points : [];
  } catch { return []; }
}
function dateCourte(t, periode) {
  const d = new Date(t * 1000);
  if (periode === 'jour') return d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
  if (periode === 'an') return d.toLocaleDateString('fr-FR', { month: 'short', year: '2-digit' });
  return d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' });
}
function dateLongue(t) {
  const d = new Date(t * 1000);
  return d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' à ' +
         d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
}

/* serie : [{t, v}] — v peut être null (mesure manquante, le tracé s'interrompt).
   cfg : { titre, unite, min, max, seuilAlerte, seuilCritique, periode,
           hauteur (px, 156 par défaut), bandes: [[t0,t1], …], libelleBande,
           series: [{ nom, points: [{t, v}], couleur }] } — plusieurs courbes sur
   un même graphique (les disques d'un serveur, 06/11) ; sinon une seule.
   Les bandes marquent des périodes remarquables derrière la courbe (un onduleur
   passé sur batterie, par exemple) : sans elles, une chute de charge de
   batterie serait inexplicable.

   Refait le 06/11 (« les courbes, plus jolies ») : tracées à leur VRAIE taille.
   Le SVG étiré d'avant (viewBox fixe, preserveAspectRatio="none") écrasait les
   graduations, le texte et le point final selon la largeur de la fiche. Une
   graduation de temps sous l'axe, des valeurs rondes, l'aire en dégradé, et au
   survol la valeur de chaque courbe. */
const PAS_TEMPS = [900, 1800, 3600, 7200, 10800, 21600, 43200, 86400, 172800, 259200, 604800, 2592000, 7776000];
function pasNet(brut) {
  if (!(brut > 0)) return 1;
  const p = Math.pow(10, Math.floor(Math.log10(brut))), f = brut / p;
  return (f <= 1 ? 1 : f <= 2 ? 2 : f <= 2.5 ? 2.5 : f <= 5 ? 5 : 10) * p;
}
// graduations du temps, calées sur l'heure, le jour ou le mois de l'horloge locale
function gradsTemps(t0, t1, nMax) {
  const duree = t1 - t0; if (!(duree > 0)) return [];
  const pas = PAS_TEMPS.find(s => duree / s <= nMax) || PAS_TEMPS[PAS_TEMPS.length - 1];
  const res = [];
  if (pas >= 2592000) {
    const k = Math.round(pas / 2592000);
    const d = new Date(t0 * 1000); d.setHours(0, 0, 0, 0); d.setDate(1); d.setMonth(d.getMonth() + 1);
    while (d.getTime() / 1000 <= t1) { if (d.getMonth() % k === 0) res.push({ t: d.getTime() / 1000, txt: d.toLocaleDateString('fr-FR', { month: 'short' }) + (d.getMonth() === 0 ? ' ' + d.getFullYear() : '') }); d.setMonth(d.getMonth() + 1); }
  } else if (pas >= 86400) {
    const k = Math.round(pas / 86400);
    const d = new Date(t0 * 1000); d.setHours(0, 0, 0, 0); d.setDate(d.getDate() + 1);
    let n = 0;
    while (d.getTime() / 1000 <= t1) {
      const garde = k === 7 ? d.getDay() === 1 : (n % k === 0);
      if (garde) res.push({ t: d.getTime() / 1000, txt: duree <= 15 * 86400 ? d.toLocaleDateString('fr-FR', { weekday: 'short', day: '2-digit' }) : d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) });
      d.setDate(d.getDate() + 1); n++;
    }
  } else {
    const pm = pas / 60;
    const d = new Date(t0 * 1000); d.setSeconds(0, 0);
    const m = d.getHours() * 60 + d.getMinutes();
    d.setHours(0, Math.ceil(m / pm) * pm, 0, 0);
    for (let t = d.getTime() / 1000; t <= t1; t += pas) {
      const x = new Date(t * 1000);
      const minuit = x.getHours() === 0 && x.getMinutes() === 0;
      res.push({ t, txt: minuit ? x.toLocaleDateString('fr-FR', { weekday: 'short', day: '2-digit' }) : x.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }), fort: minuit });
    }
  }
  return res;
}
// Les courbes se redessinent à la largeur de leur carte (fiche élargie,
// fenêtre redimensionnée) ; celles d'une fiche refermée ne sont plus suivies.
const courbesSuivies = new Set();
const observateurCourbes = (typeof ResizeObserver === 'function')
  ? new ResizeObserver((entrees) => requestAnimationFrame(() => { for (const e of entrees) if (e.target._dessiner) e.target._dessiner(); }))
  : null;
function suivreCourbe(env) {
  if (!observateurCourbes) { setTimeout(() => env._dessiner(), 0); return; }
  for (const e of courbesSuivies) if (e._vu && !e.isConnected) { observateurCourbes.unobserve(e); courbesSuivies.delete(e); }
  courbesSuivies.add(env); observateurCourbes.observe(env);
}
let numeroCourbe = 0;
function tracerCourbe(serie, cfg) {
  const bloc = document.createElement('figure');
  bloc.className = 'courbe';
  const u = cfg.unite || '';
  const multi = Array.isArray(cfg.series) && cfg.series.length > 1;
  const series = (Array.isArray(cfg.series) && cfg.series.length ? cfg.series : [{ nom: cfg.titre, points: serie || [] }])
    .map((s, i) => {
      const points = (s.points || []).slice().sort((a, b) => a.t - b.t);
      return { nom: s.nom, couleur: s.couleur || 'var(--accent)', points, mesures: points.filter(p => p.v != null), i };
    });
  if (multi) bloc.classList.add('courbe-multi');

  const tete = document.createElement('figcaption'); tete.className = 'co-tete';
  const nom = document.createElement('span'); nom.className = 'co-nom'; nom.textContent = cfg.titre;
  tete.append(nom);
  const avecMesures = series.filter(s => s.mesures.length);
  if (!avecMesures.length) {
    const v = document.createElement('p'); v.className = 'co-vide';
    v.textContent = 'Pas encore de mesure sur cette période — l’historique se constitue au fil des relevés.';
    bloc.append(tete, v);
    return bloc;
  }

  // Le chiffre du moment et la tendance sont donnés EN TOUTES LETTRES : la
  // courbe seule ne doit jamais être le seul porteur de l'information.
  const resume = (s) => {
    const vals = s.mesures.map(p => p.v);
    const derniere = vals[vals.length - 1], ecart = derniere - vals[0];
    return {
      vals, derniere, ecart,
      mini: Math.min(...vals), maxi: Math.max(...vals),
      moyenne: Math.round(vals.reduce((a, b) => a + b, 0) / vals.length),
      sens: Math.abs(ecart) < 1 ? 'stable' : (ecart > 0 ? 'en hausse de ' + Math.round(ecart) + u : 'en baisse de ' + Math.round(-ecart) + u),
      cle: Math.abs(ecart) < 1 ? 'stable' : (ecart > 0 ? 'hausse' : 'baisse'),
      fleche: Math.abs(ecart) < 1 ? '→' : (ecart > 0 ? '↗' : '↘'),
    };
  };
  for (const s of avecMesures) s.r = resume(s);
  if (!multi) {
    const r = avecMesures[0].r;
    const val = document.createElement('span'); val.className = 'co-val'; val.textContent = r.derniere + u;
    const tend = document.createElement('span'); tend.className = 'co-tend'; tend.dataset.sens = r.cle;
    tend.textContent = r.fleche + ' ' + r.sens;
    tete.append(val, tend);
  } else {
    // la légende : chaque courbe, sa pastille, sa valeur et sa tendance
    const leg = document.createElement('span'); leg.className = 'co-legende';
    for (const s of avecMesures) {
      const it = document.createElement('span'); it.className = 'co-leg';
      const pa = document.createElement('i'); pa.className = 'co-leg-pastille'; pa.style.background = s.couleur;
      const n = document.createElement('span'); n.className = 'co-leg-nom'; n.textContent = s.nom;
      const v = document.createElement('strong'); v.textContent = s.r.derniere + u;
      const t = document.createElement('span'); t.className = 'co-tend'; t.dataset.sens = s.r.cle; t.textContent = s.r.fleche; t.title = s.r.sens;
      it.append(pa, n, v, t); leg.append(it);
    }
    tete.append(leg);
  }
  bloc.append(tete);

  // Un pourcentage se lit sur son échelle complète (un disque à 91 % doit SE VOIR
  // à 91 % de la hauteur). Un comptage, lui, se cadre sur ses valeurs : une série
  // qui va de 1026 à 1031 serait un trait plat collé en haut d'une échelle partant
  // de zéro, et sa variation — la seule chose intéressante — invisible.
  const toutes = avecMesures.flatMap(s => s.r.vals);
  const mini = Math.min(...toutes), maxi = Math.max(...toutes);
  let bas, haut, pasY;
  if (cfg.max != null) {
    bas = cfg.min != null ? cfg.min : 0; haut = cfg.max;
    pasY = (haut - bas === 100) ? 50 : pasNet((haut - bas) / 3);
  } else {
    const marge = Math.max(1, (maxi - mini) * 0.2);
    bas = Math.max(cfg.min != null ? cfg.min : 0, mini - marge); haut = maxi + marge;
    pasY = pasNet((haut - bas) / 3);
    bas = Math.max(cfg.min != null ? cfg.min : -Infinity, Math.floor(bas / pasY) * pasY); haut = Math.ceil(haut / pasY) * pasY;
    if (haut <= bas) haut = bas + pasY;
  }
  const tous = series.flatMap(s => s.points);
  const t0 = Math.min(...tous.map(p => p.t)), t1 = Math.max(...tous.map(p => p.t));
  const bandes = (cfg.bandes || []).filter(b => b && b.length === 2);
  const motBande = bandes.length
    ? ` ${bandes.length} période${bandes.length > 1 ? 's' : ''} ${cfg.libelleBande || 'remarquable' + (bandes.length > 1 ? 's' : '')}.`
    : '';
  const decrire = (s) => `${multi ? s.nom + ' : ' : ''}${s.r.derniere}${u} actuellement, ${s.r.sens}. Minimum ${s.r.mini}${u}, maximum ${s.r.maxi}${u}, moyenne ${s.r.moyenne}${u}.`;
  const ariaTexte = `${cfg.titre}. ` + avecMesures.map(decrire).join(' ') + motBande;
  const gradsY = [];
  for (let v = bas; v <= haut + pasY / 1000; v += pasY) gradsY.push(Math.round(v * 100) / 100);
  const txtY = (v) => (Math.abs(v) >= 10000 ? Math.round(v / 1000) + ' k' : String(Math.round(v * 10) / 10).replace('.', ',')) + u;

  const env = document.createElement('div'); env.className = 'co-env';
  const bulle = document.createElement('div'); bulle.className = 'co-bulle'; bulle.hidden = true;
  env.append(bulle);
  const H = cfg.hauteur || 156, mH = 8, mB = 22;
  const mG = Math.max(28, Math.max(...gradsY.map(v => txtY(v).length)) * 6.3 + 10);
  const mD = multi && avecMesures.length <= 4 ? 30 : 10;
  const id = 'co-deg-' + (++numeroCourbe);

  env._dessiner = () => {
    const W = Math.round(env.clientWidth);
    if (!W) return;
    env._vu = true;
    if (W === env._largeur) return;
    env._largeur = W;
    const x0 = mG, x1 = W - mD, y0 = mH, y1 = H - mB;
    const px = (t) => x0 + (t1 === t0 ? (x1 - x0) : (t - t0) / (t1 - t0) * (x1 - x0));
    const py = (v) => y1 - (Math.min(haut, Math.max(bas, v)) - bas) / (haut - bas) * (y1 - y0);
    const ancien = env.querySelector('svg'); if (ancien) ancien.remove();
    const svg = elementSvg('svg', { width: W, height: H, viewBox: `0 0 ${W} ${H}`, class: 'co-svg', role: 'img', 'aria-label': ariaTexte });

    // l'aire en dégradé : pleine sous la courbe, effacée vers le bas — une par
    // courbe, plus légère quand plusieurs se superposent (les disques, 06/11)
    {
      const defs = elementSvg('defs', {});
      avecMesures.forEach((s, i) => {
        const g = elementSvg('linearGradient', { id: id + '-' + i, x1: 0, y1: 0, x2: 0, y2: 1 });
        g.append(elementSvg('stop', { offset: '0%', style: `stop-color:${s.couleur};stop-opacity:${multi ? .16 : .30}` }));
        g.append(elementSvg('stop', { offset: '100%', style: `stop-color:${s.couleur};stop-opacity:0` }));
        defs.append(g);
      });
      svg.append(defs);
    }
    // bandes en tout premier : elles passent DERRIÈRE la grille et la courbe
    for (const [ba, bb] of bandes) {
      const xa = px(ba), xb = px(bb);
      const r = elementSvg('rect', { x: xa.toFixed(1), y: y0, width: Math.max(1.5, xb - xa).toFixed(1), height: (y1 - y0).toFixed(1), class: 'co-bande' });
      const ti = elementSvg('title');
      ti.textContent = (cfg.libelleBande || 'période remarquable') + ' — ' + dateLongue(ba) + (bb > ba ? ' à ' + dateLongue(bb) : '');
      r.append(ti); svg.append(r);
    }
    // grille horizontale aux valeurs rondes, et leurs graduations
    for (const v of gradsY) {
      const y = Math.round(py(v)) + 0.5;
      svg.append(elementSvg('line', { x1: x0, y1: y, x2: x1, y2: y, class: v === bas ? 'co-axe' : 'co-grille' }));
      const et = elementSvg('text', { x: x0 - 7, y: y + 3.5, class: 'co-grad', 'text-anchor': 'end' });
      et.textContent = txtY(v); svg.append(et);
    }
    // graduations du temps, sous l'axe
    const gt = gradsTemps(t0, t1, Math.max(2, Math.floor((x1 - x0) / 62)));
    for (const g of gt) {
      const x = Math.round(px(g.t)) + 0.5;
      svg.append(elementSvg('line', { x1: x, y1: y1, x2: x, y2: y1 + 4, class: 'co-axe' }));
      const anc = x - x0 < 18 ? 'start' : (x1 - x < 18 ? 'end' : 'middle');
      const et = elementSvg('text', { x, y: H - 5, class: 'co-grad' + (g.fort ? ' co-grad-fort' : ''), 'text-anchor': anc });
      et.textContent = g.txt; svg.append(et);
    }
    // seuils : trait tireté, pour qu'on voie où ça devient grave
    for (const s of [{ v: cfg.seuilAlerte, c: 'alerte', n: 'seuil d’alerte' }, { v: cfg.seuilCritique, c: 'critique', n: 'seuil critique' }]) {
      if (s.v == null || s.v > haut || s.v < bas) continue;
      const y = Math.round(py(s.v)) + 0.5;
      const l = elementSvg('line', { x1: x0, y1: y, x2: x1, y2: y, class: 'co-seuil', 'data-niveau': s.c });
      const ti = elementSvg('title'); ti.textContent = s.n + ' : ' + s.v + u; l.append(ti);
      svg.append(l);
    }
    // Les courbes. On coupe la ligne là où la mesure manque, plutôt que
    // d'inventer : un « trou » est un écart de temps anormal, plus de trois fois
    // le pas habituel de la série (et au moins 20 minutes).
    const fins = [], traits = [];
    avecMesures.forEach((s, iS) => {
      const pas = [];
      for (let i = 1; i < s.mesures.length; i++) pas.push(s.mesures[i].t - s.mesures[i - 1].t);
      pas.sort((a, b) => a - b);
      const seuilTrou = Math.max(1200, (pas.length ? pas[Math.floor(pas.length / 2)] : 0) * 3);
      let d = '', aire = '', ouvert = false, tPrec = null;
      for (const p of s.points) {
        if (p.v == null) { if (ouvert && tPrec != null) aire += 'L' + px(tPrec).toFixed(1) + ' ' + y1 + ' '; ouvert = false; continue; }
        if (tPrec != null && p.t - tPrec > seuilTrou && ouvert) { aire += 'L' + px(tPrec).toFixed(1) + ' ' + y1 + ' '; ouvert = false; }
        tPrec = p.t;
        const X = px(p.t).toFixed(1), Y = py(p.v).toFixed(1);
        d += (ouvert ? 'L' : 'M') + X + ' ' + Y + ' ';
        aire += (ouvert ? 'L' : 'M' + X + ' ' + y1 + ' L') + X + ' ' + Y + ' ';
        ouvert = true;
      }
      const dern = s.mesures[s.mesures.length - 1];
      if (ouvert) aire += 'L' + px(dern.t).toFixed(1) + ' ' + y1 + ' Z';
      // les aires d'abord, toutes ; les traits par-dessus : un fondu ne couvre
      // jamais la ligne d'un autre disque
      if (aire) svg.append(elementSvg('path', { d: aire, class: 'co-aire', fill: `url(#${id}-${iS})` }));
      traits.push(elementSvg('path', { d: d.trim(), class: 'co-ligne', style: `stroke:${s.couleur}` }));
      fins.push({ s, x: px(dern.t), y: py(dern.v) });
    });
    for (const t of traits) svg.append(t);
    for (const f of fins) svg.append(elementSvg('circle', { cx: f.x.toFixed(1), cy: f.y.toFixed(1), r: 3.5, class: 'co-point', style: `fill:${f.s.couleur}` }));
    // plusieurs courbes : leur nom au bout du trait (la couleur n'est jamais seule)
    if (multi && fins.length <= 4) {
      const tri = fins.slice().sort((a, b) => a.y - b.y);
      for (let i = 1; i < tri.length; i++) if (tri[i].y - tri[i - 1].y < 12) tri[i].yl = (tri[i - 1].yl ?? tri[i - 1].y) + 12;
      for (const f of tri) {
        const et = elementSvg('text', { x: (x1 + 7).toFixed(1), y: ((f.yl ?? f.y) + 3.5).toFixed(1), class: 'co-etiq' });
        et.textContent = f.s.nom; svg.append(et);
      }
    }
    // survol : repère vertical, la valeur de chaque courbe à cet instant
    const guide = elementSvg('line', { x1: 0, y1: y0, x2: 0, y2: y1, class: 'co-guide', visibility: 'hidden' });
    svg.append(guide);
    const marques = avecMesures.map(s => { const c = elementSvg('circle', { r: 4, class: 'co-marque', style: `fill:${s.couleur}`, visibility: 'hidden' }); svg.append(c); return c; });
    svg.addEventListener('mousemove', (ev) => {
      const r = svg.getBoundingClientRect();
      const t = t0 + Math.max(0, Math.min(1, (ev.clientX - r.left - x0) / Math.max(1, x1 - x0))) * (t1 - t0);
      let ref = null;
      const lignes = [];
      avecMesures.forEach((s, i) => {
        let plus = s.mesures[0];
        for (const p of s.mesures) if (Math.abs(p.t - t) < Math.abs(plus.t - t)) plus = p;
        if (!ref || Math.abs(plus.t - t) < Math.abs(ref.t - t)) ref = plus;
        marques[i].setAttribute('cx', px(plus.t).toFixed(1)); marques[i].setAttribute('cy', py(plus.v).toFixed(1));
        marques[i].setAttribute('visibility', 'visible');
        lignes.push([s, plus]);
      });
      const gx = px(ref.t);
      guide.setAttribute('x1', gx); guide.setAttribute('x2', gx); guide.setAttribute('visibility', 'visible');
      bulle.textContent = '';
      const quand = document.createElement('span'); quand.className = 'co-bulle-date'; quand.textContent = dateLongue(ref.t);
      bulle.append(quand);
      for (const [s, p] of lignes) {
        const l = document.createElement('span'); l.className = 'co-bulle-l';
        if (multi) { const pa = document.createElement('i'); pa.className = 'co-leg-pastille'; pa.style.background = s.couleur; l.append(pa, document.createTextNode(s.nom + ' ')); }
        const v = document.createElement('strong'); v.textContent = p.v + u; l.append(v);
        bulle.append(l);
      }
      bulle.hidden = false;
      const aDroite = gx > W - 170;
      bulle.style.left = Math.round(gx) + 'px';
      bulle.style.transform = aDroite ? 'translateX(calc(-100% - 10px))' : 'translateX(10px)';
    });
    svg.addEventListener('mouseleave', () => { guide.setAttribute('visibility', 'hidden'); for (const c of marques) c.setAttribute('visibility', 'hidden'); bulle.hidden = true; });
    env.prepend(svg);
  };
  env.style.minHeight = H + 'px';
  bloc.append(env);
  suivreCourbe(env);

  if (!multi) {
    const r = avecMesures[0].r;
    const pied = document.createElement('div'); pied.className = 'co-pied';
    const m = document.createElement('span'); m.className = 'co-stats';
    m.textContent = `min ${r.mini}${u} · moy ${r.moyenne}${u} · max ${r.maxi}${u}`;
    pied.append(m);
    bloc.append(pied);
  }
  return bloc;
}

/* Barre de choix de période, réutilisée par la fiche machine et l'accueil. */
function selecteurPeriode(actuelle, surChangement) {
  const b = document.createElement('div'); b.className = 'co-periodes'; b.setAttribute('role', 'group');
  b.setAttribute('aria-label', 'Période affichée');
  for (const p of PERIODES) {
    const t = document.createElement('button');
    t.type = 'button'; t.className = 'co-per' + (p.cle === actuelle ? ' actif' : '');
    t.textContent = p.nom;
    if (p.cle === actuelle) t.setAttribute('aria-current', 'true');
    t.onclick = () => surChangement(p.cle);
    b.append(t);
  }
  return b;
}

/* (ADRIA, 23/12) L'ÉNERGIE d'une série de puissances [t, watts] : chaque intervalle entre deux mesures compte pour sa durée ; un trou
   (plus de trois fois le pas habituel, 20 min au moins) n'est pas compté ; coupé à minuit, heure locale. Rend les kWh, par jour en
   barres (posées à midi), le temps passé allumé et sa part entre 20 h et 7 h. */
function energieDe(pw) {
  const ec = pw.slice(1).map((p, k) => p[0] - pw[k][0]).sort((x, y) => x - y), trou = Math.max(1200, 3 * (ec.length ? ec[ec.length >> 1] : 0));
  const minuit = (t, j) => { const d = new Date(t * 1000); d.setHours(0, 0, 0, 0); d.setDate(d.getDate() + j); return d.getTime() / 1000; };
  const parJour = new Map(), r = { kwh: 0, marche: 0, nuit: 0, duree: 0 };
  for (let k = 1; k < pw.length; k++) {
    let a = pw[k - 1][0]; const fin = pw[k][0], kw = (pw[k][1] + pw[k - 1][1]) / 2000; if (fin <= a || fin - a > trou) continue;
    r.duree += fin - a;
    if (pw[k - 1][1] > 0) { const h = new Date((a + fin) * 500).getHours(); r.marche += fin - a; if (h >= 20 || h < 7) r.nuit += fin - a; }
    while (a < fin) { const b = Math.min(fin, minuit(a, 1)), e = kw * (b - a) / 3600, c = minuit(a, 0); parJour.set(c, (parJour.get(c) || 0) + e); r.kwh += e; a = b; }
  }
  const js = [...parJour.entries()].sort((x, y) => x[0] - y[0]);
  r.barres = js.map(([c, v]) => [c + 43200, Math.round(v * 10) / 10]);
  r.aujourdhui = js.length > 0 && js[js.length - 1][0] === minuit(Date.now() / 1000, 0);
  r.moy = pw.length ? pw.reduce((s, p) => s + p[1], 0) / pw.length : 0; r.max = pw.reduce((s, p) => Math.max(s, p[1]), 0);
  return r;
}

/* Historique d'une machine. Colonnes du serveur :
   0 t · 1 mémoire% · 2 processeur% · 3 remplissage du volume le plus plein%
   4 lettre du volume · 5 ports actifs · 6 uptime
   7 batterie% · 8 autonomie min · 9 charge sortie% · 10 sur batterie 0/1
   11 tension d'entrée V · 12 température batterie °C */
let periodeHote = 'jour';

/* (ADRIA, 16/12, « sur les imprimantes, des graphs d'impression par personne qui imprime ») Les impressions d'une imprimante,
   par personne : le serveur d'impression (SRV-IMPRESSION, journal PrintService, événement 307) les envoie à Phare, qui les cumule
   par jour, par file et par personne (Impressions.ps1) — ni titre de document, ni poste, ni heure. Une barre par jour (par
   mois sur un an) empilée par personne : les cinq qui impriment le plus en couleur, les autres en gris ; au survol, le détail
   du jour. Puis le classement, chiffré : il tient lieu de tableau (et de relais pour qui ne distingue pas les couleurs). La
   couleur suit la PERSONNE, pas son rang : changer de période ne repeint pas celles qui restent dans les cinq. Connecté
   seulement — ce sont des données sur des personnes. */
let periodeImpr = 'mois';
const PERIODES_IMPR = [{ cle: 'semaine', nom: '7 jours' }, { cle: 'mois', nom: '30 jours' }, { cle: 'an', nom: '1 an' }];
const couleursImpr = new Map();   // ip -> Map(personne -> 1..5)
const imprPlusOuverts = new Set();   // les fiches dont « Voir les autres personnes » est ouvert
async function rendreImpressions(sec, m, periode) {
  let d = null;
  try {
    const r = await fetch('/api/impressions?ip=' + encodeURIComponent(m.ip) + '&periode=' + encodeURIComponent(periode), { cache: 'no-store' });
    if (r.ok) d = await r.json();
  } catch { d = null; }
  if (!d || !d.trouve) { sec.hidden = true; return; }
  sec.textContent = ''; sec.hidden = false;
  const h3 = elt('h3'); h3.append(elt('span', null, 'Impressions par personne'));
  const per = elt('div', 'fc-periodes'); per.setAttribute('role', 'group'); per.setAttribute('aria-label', 'Période affichée');
  for (const p of PERIODES_IMPR) {
    const b = elt('button', 'fp-btn fp-btn-petit', p.nom); b.type = 'button'; b.setAttribute('aria-pressed', String(p.cle === periode));
    b.onclick = () => { periodeImpr = p.cle; sec.dataset.lu = String(Date.now()); rendreImpressions(sec, m, p.cle); };
    per.append(b);
  }
  h3.append(per); sec.append(h3);
  const pers = d.personnes || [], paquets = d.paquets || [], tot = d.total || { pages: 0, travaux: 0 }, files = d.files || [], serveurs = d.serveurs || [];
  // d'où ça vient ; un serveur qui n'envoie plus depuis plus d'une heure se voit
  const recu = d.recuLe ? new Date(d.recuLe) : null, vieux = !!(recu && Date.now() - recu.getTime() > 3600000);
  sec.append(elt('p', 'impr-source' + (vieux ? ' impr-vieux' : ''),
    (files.length > 1 ? 'Files ' : 'File ') + files.map(f => '« ' + f + ' »').join(', ') + (serveurs.length ? ' sur ' + serveurs.join(', ') : '')
    + (recu ? (vieux ? ' · ⚠ dernier envoi reçu' : ' · reçu') + horodateCourt(d.recuLe) + (vieux ? ', le serveur n’envoie plus' : '') : '')));
  const parMois = periode === 'an';
  if (!tot.pages) {
    const v = elt('div', 'fp-vide'); v.append(elt('b', null, 'Aucune impression sur la période'));
    v.append(elt('span', null, 'Les impressions arrivent du serveur d’impression toutes les 15 minutes.'));
    sec.append(v); return;
  }
  const s = (n, un, plusieurs) => fmtNb(n) + ' ' + (n > 1 ? plusieurs : un);
  // les couleurs : les cinq premiers gardent celle qu'ils avaient ; un nouveau venu prend une place libre
  const slots = couleursImpr.get(m.ip) || new Map(); couleursImpr.set(m.ip, slots);
  const top = pers.slice(0, 5).map(p => p.u);
  for (const u of [...slots.keys()]) if (!top.includes(u)) slots.delete(u);
  const pris = new Set(slots.values());
  for (const u of top) if (!slots.has(u)) for (let k = 1; k <= 5; k++) if (!pris.has(k)) { slots.set(u, k); pris.add(k); break; }
  const couleur = (u) => (u && slots.has(u) ? 'var(--impr-' + slots.get(u) + ')' : 'var(--impr-autres)');
  const pastille = (c) => { const i = elt('i'); i.style.background = c; i.setAttribute('aria-hidden', 'true'); return i; };
  const valeurDe = new Map(pers.map(p => [p.u, p.valeurs || []]));
  const totaux = paquets.map((_, i) => pers.reduce((a, p) => a + (+(p.valeurs || [])[i] || 0), 0));

  // ---- les chiffres de la période, en tête
  const actifs = totaux.filter(v => v > 0).length;
  const moy = actifs ? tot.pages / actifs : 0;
  const iPic = totaux.reduce((b, v, i) => (v > totaux[b] ? i : b), 0);
  const chiffres = elt('div', 'impr-chiffres');
  const chiffre = (lib, val, sous) => { const c = elt('div', 'impr-chiffre'); c.append(elt('span', null, lib), elt('strong', null, val)); if (sous) c.append(elt('small', null, sous)); chiffres.append(c); };
  chiffre('Pages', fmtNb(tot.pages), (tot.travaux ? (Math.round(tot.pages / tot.travaux * 10) / 10).toLocaleString('fr-FR') + ' par impression' : ''));
  chiffre('Impressions', fmtNb(tot.travaux));
  chiffre('Personnes', fmtNb(pers.length), pers.length > 1 ? Math.round(pers[0].pages / tot.pages * 100) + ' % pour la 1re' : '');
  chiffre(parMois ? 'Moyenne par mois' : 'Moyenne par jour', fmtNb(Math.round(moy)), s(actifs, parMois ? 'mois' : 'jour imprimé', parMois ? 'mois' : 'jours imprimés'));
  chiffre(parMois ? 'Mois le plus chargé' : 'Jour le plus chargé', s(totaux[iPic], 'page', 'pages'), paquets[iPic] ? paquets[iPic].lib : '');
  sec.append(chiffres);

  // ---- le graphique : une barre par jour (par mois sur un an), empilée du premier du classement (en bas) aux autres
  const tete = elt('div', 'impr-tete-graphe');
  tete.append(elt('b', null, parMois ? 'Pages par mois' : 'Pages par jour'));
  const leg = elt('div', 'impr-legende');
  const graphe = elt('div', 'impr-graphe'); graphe.setAttribute('role', 'img');
  graphe.setAttribute('aria-label', 'Pages imprimées par ' + (parMois ? 'mois' : 'jour') + ' et par personne ; les chiffres sont dans le classement qui suit');
  // le survol d'une personne (légende ou classement) fait ressortir ses parts : les autres pâlissent
  const focaliser = (u) => {
    graphe.classList.toggle('impr-focus', !!u);
    for (const sg of graphe.querySelectorAll('.impr-seg')) sg.classList.toggle('impr-terne', !!u && sg.dataset.u !== u);
  };
  for (const u of top) {
    const l = elt('span', 'impr-leg'); l.append(pastille(couleur(u)), document.createTextNode(u));
    l.onmouseenter = () => focaliser(u); l.onmouseleave = () => focaliser('');
    leg.append(l);
  }
  if (pers.length > 5) { const l = elt('span', 'impr-leg'); l.append(pastille('var(--impr-autres)'), document.createTextNode(s(pers.length - 5, 'autre', 'autres'))); leg.append(l); }
  tete.append(leg); sec.append(tete);
  // une graduation au plus près du plus haut (1 085 -> 1 200, pas 2 000)
  const mx = Math.max(1, ...totaux);
  const p10 = Math.pow(10, Math.floor(Math.log10(mx)));
  const haut = [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10].map(k => k * p10).find(v => v >= mx) || 10 * p10;
  const HAUTEUR = 170;
  const axe = elt('div', 'impr-axe'); axe.setAttribute('aria-hidden', 'true');
  axe.append(elt('span', null, fmtNb(haut)), elt('span', null, fmtNb(haut / 2)), elt('span', null, '0'));
  const zone = elt('div', 'impr-zone');
  const bulle = elt('div', 'fc-bulle impr-bulle'); bulle.hidden = true;
  const aujourdhui = new Date(); const cleAuj = parMois ? '' : aujourdhui.getFullYear() + '-' + String(aujourdhui.getMonth() + 1).padStart(2, '0') + '-' + String(aujourdhui.getDate()).padStart(2, '0');
  paquets.forEach((pq, i) => {
    const col = elt('div', 'impr-col');
    // les week-ends, en fond : on comprend pourquoi la barre manque
    if (!parMois) { const j = new Date(pq.cle + 'T12:00:00').getDay(); if (j === 0 || j === 6) col.classList.add('impr-we'); if (pq.cle === cleAuj) col.classList.add('impr-auj'); }
    const segs = top.map(u => [u, +(valeurDe.get(u)[i]) || 0]);
    const autres = totaux[i] - segs.reduce((a, x) => a + x[1], 0);
    if (autres > 0) segs.push(['', autres]);
    if (totaux[i] > 0) {
      const pile = elt('div', 'impr-pile'); pile.style.height = (totaux[i] / haut * 100) + '%';
      // une part de moins de 3 px rejoint « les autres » au dessin (pas de fines rayures) ; la bulle garde le détail exact
      let gris = 0; const dessin = [];
      for (const [u, v] of segs) { if (!v) continue; if (u && v / haut * HAUTEUR < 3) gris += v; else if (!u) gris += v; else dessin.push([u, v]); }
      if (gris > 0) dessin.push(['', gris]);
      for (const [u, v] of dessin) { const sg = elt('div', 'impr-seg'); sg.dataset.u = u; sg.style.flexGrow = String(v); sg.style.background = couleur(u); pile.append(sg); }
      col.append(pile);
    }
    col.onmouseenter = () => {
      bulle.textContent = '';
      bulle.append(elt('b', null, pq.lib + ' : ' + (totaux[i] ? s(totaux[i], 'page', 'pages') : 'aucune impression')));
      for (const [u, v] of segs) { if (!v) continue; const l = elt('span'); l.append(pastille(couleur(u)), document.createTextNode((u || 'les autres') + ' : ' + fmtNb(v))); bulle.append(l); }
      bulle.hidden = false;
      const centre = col.offsetLeft + col.offsetWidth / 2, demi = bulle.offsetWidth / 2;
      bulle.style.left = Math.max(demi, Math.min(zone.clientWidth - demi, centre)) + 'px';
    };
    col.onmouseleave = () => { bulle.hidden = true; };
    zone.append(col);
  });
  // la moyenne des jours (des mois) imprimés, en pointillé
  if (actifs >= 3 && moy > 0) {
    const ligne = elt('div', 'impr-moy'); ligne.style.bottom = (moy / haut * 100) + '%'; ligne.setAttribute('aria-hidden', 'true');
    ligne.append(elt('span', null, 'moy. ' + fmtNb(Math.round(moy))));
    zone.append(ligne);
  }
  zone.append(bulle);
  // les dates sous l'axe : toutes sur 7 jours et sur un an, une sur cinq sur 30 jours (et la dernière)
  const xs = elt('div', 'impr-x'); xs.setAttribute('aria-hidden', 'true');
  paquets.forEach((pq, i) => {
    const montre = paquets.length <= 12 || (paquets.length - 1 - i) % 5 === 0;
    const sp = elt('span', pq.cle === cleAuj ? 'impr-x-auj' : null, montre ? (parMois || paquets.length <= 7 ? pq.lib : pq.lib.replace(/^\S+\s/, '')) : '');
    xs.append(sp);
  });
  graphe.append(axe, zone, xs); sec.append(graphe);

  // ---- le classement : les dix premiers, le reste dépliable (il tient lieu de tableau des chiffres)
  sec.append(elt('div', 'impr-tete-graphe impr-tete-classement', null));
  sec.lastChild.append(elt('b', null, 'Classement'), elt('span', 'impr-tete-note', 'pages sur la période'));
  const maxP = Math.max(1, +pers[0].pages || 0);
  const ligne = (p, rang) => {
    const li = elt('li', 'impr-ligne' + (slots.has(p.u) ? ' impr-top' : ''));
    const part = Math.round(p.pages / tot.pages * 100);
    const corps = elt('div', 'impr-corps');
    const l1 = elt('div', 'impr-l1'); l1.append(pastille(couleur(p.u)), elt('span', 'impr-nom', p.u));
    const val = elt('span', 'impr-val'); val.append(elt('b', null, fmtNb(p.pages)), document.createTextNode(p.pages > 1 ? ' pages' : ' page')); l1.append(val);
    const l2 = elt('div', 'impr-l2');
    const piste = elt('span', 'impr-piste'), barre = elt('span', 'impr-barre');
    barre.style.width = Math.max(1.5, p.pages / maxP * 100) + '%'; barre.style.background = couleur(p.u); piste.append(barre); piste.setAttribute('aria-hidden', 'true');
    l2.append(piste, elt('span', 'impr-detail', part + ' % · ' + s(p.travaux, 'impression', 'impressions')));
    corps.append(l1, l2);
    li.append(elt('span', 'impr-rang', String(rang)), corps);
    li.title = p.u + ' : ' + s(p.pages, 'page', 'pages') + ' en ' + s(p.travaux, 'impression', 'impressions') + ', ' + part + ' % des pages de la période';
    if (slots.has(p.u)) { li.onmouseenter = () => focaliser(p.u); li.onmouseleave = () => focaliser(''); }
    return li;
  };
  const ol = elt('ol', 'impr-classement'); ol.setAttribute('aria-label', 'Classement des personnes par pages imprimées');
  pers.slice(0, 10).forEach((p, k) => ol.append(ligne(p, k + 1)));
  sec.append(ol);
  if (pers.length > 10) {
    const reste = pers.slice(10), pgs = reste.reduce((a, p) => a + (+p.pages || 0), 0);
    const det = elt('details', 'impr-plus'); det.open = imprPlusOuverts.has(m.ip);
    det.ontoggle = () => { if (det.open) imprPlusOuverts.add(m.ip); else imprPlusOuverts.delete(m.ip); };
    det.append(elt('summary', null, 'Voir les ' + s(reste.length, 'autre personne', 'autres personnes') + ' (' + s(pgs, 'page', 'pages') + ')'));
    const ol2 = elt('ol', 'impr-classement'); ol2.start = 11;
    reste.forEach((p, k) => ol2.append(ligne(p, k + 11)));
    det.append(ol2); sec.append(det);
  }
}
/* (lot 120, « je préfère l'aspect de la nouvelle interface, avec la mesure du débit et tout ») La carte « Mesures » de la
   fiche, comme celle de la nouvelle interface : les périodes en haut à droite, des courbes REGROUPÉES (débit entrant et
   sortant sur un même tracé, en Mb/s ; mémoire et processeur ensemble ; chaque disque), un fondu sous la première, la
   valeur au survol. Avant : une courbe par colonne (« Évolution »), dix petits tracés pour un switch. */
async function rendreHistoriqueHote(conteneur, m, periode) {
  conteneur.textContent = '';
  const h3 = elt('h3'); h3.append(elt('span', null, 'Mesures'));
  const per = elt('div', 'fc-periodes'); per.setAttribute('role', 'group'); per.setAttribute('aria-label', 'Période affichée');
  for (const p of PERIODES) {
    const b = elt('button', 'fp-btn fp-btn-petit', p.nom); b.type = 'button'; b.setAttribute('aria-pressed', String(p.cle === periode));
    b.onclick = () => { periodeHote = p.cle; conteneur.dataset.lu = String(Date.now()); rendreHistoriqueHote(conteneur, m, p.cle); };
    per.append(b);
  }
  h3.append(per); conteneur.append(h3);
  const attente = elt('div', 'fc-squelette'); conteneur.append(attente);
  const pts = await lireHistorique('ip=' + encodeURIComponent(m.ip) + '&periode=' + periode);
  attente.remove();
  const vide = (titre, texte) => { const v = elt('div', 'fp-vide'); v.append(elt('b', null, titre)); if (texte) v.append(elt('span', null, texte)); conteneur.append(v); };
  if (!pts.length) {
    vide('Pas de mesures dans la durée', m.surveille
      ? 'L’historique se constitue à chaque mesure réussie — une machine dont l’agent n’autorise pas Phare n’en aura pas.'
      // (lot 288) le ping du parc : toutes les machines ont leurs courbes de temps de réponse et de pertes
      : (m.pingBloque ? 'Cet appareil ne répond pas au ping (il ne répond qu’en TCP) : pas de courbe de temps de réponse. Les autres mesures sont réservées aux machines surveillées (bouton « Surveiller », en haut).'
        : 'Phare pingue tout le parc : la courbe du temps de réponse et des pertes paraît dans les cinq minutes, si l’appareil répond au ping depuis le serveur. Les autres mesures (mémoire, disques…) sont réservées aux machines surveillées (bouton « Surveiller », en haut).'));
    return;
  }
  // une ligne du fichier ne porte pas toutes les colonnes (latence toutes les 5 min, métriques toutes les 12) : on ne garde
  // que les points où la colonne a une valeur
  const serie = (col, f = 1) => pts.filter(p => p[col] !== '' && p[col] != null && !isNaN(+p[col])).map(p => [+p[0], +p[col] * f]);
  // les disques, CHACUN (06/11) : la colonne 22 porte tous les volumes (« C=45|D=80 ») ; avant elle, la colonne 3 gardait
  // le plus plein sous sa lettre (colonne 4)
  const volumes = new Map();
  for (const p of pts) {
    const tp = +p[0];
    const ajouter = (l, v) => { if (!volumes.has(l)) volumes.set(l, []); volumes.get(l).push([tp, v]); };
    if (p[22]) { for (const x of String(p[22]).split('|')) { const [l, v] = x.split('='); if (l && v !== '' && v != null && !isNaN(+v)) ajouter(l.toUpperCase(), +v); } }
    else if (p[3] !== '' && p[3] != null && p[4]) ajouter(String(p[4]).toUpperCase(), +p[3]);
  }
  const lettres = [...volumes.keys()].sort();
  // (lot 268) les teintes de « Mémoire et processeur », claires en thème sombre ; puis celles du parc
  const TEINTES_VOL = ['var(--courbe-1)', 'var(--courbe-2)', 'var(--courbe-3)', 'var(--cat-5)', 'var(--cat-4)', 'var(--cat-6)'];
  /* (lot 142, « faudrait avoir le graph de chaque consommable, pas juste le plus bas ») chaque consommable d'une imprimante,
     colonne 23 : « Noir=95|Cyan=83|Tambour noir=70 » (relevés depuis le lot 142 ; avant, le plus bas seul). Un toner a la
     couleur de son encre ; les autres (tambour, bac de récupération…) des teintes qui ne s'y confondent pas. */
  const consos = new Map();
  for (const p of pts) {
    if (!p[23]) continue;
    for (const x of String(p[23]).split('|')) {
      const i = x.lastIndexOf('='); if (i < 1) continue;
      const n = x.slice(0, i), v = x.slice(i + 1); if (v === '' || isNaN(+v)) continue;
      if (!consos.has(n)) consos.set(n, []); consos.get(n).push([+p[0], +v]);
    }
  }
  const ENCRES = [[/^noir$/i, 'var(--encre-noir)'], [/^cyan$/i, 'var(--encre-cyan)'], [/^magenta$/i, 'var(--encre-magenta)'], [/^jaune$/i, 'var(--encre-jaune)']];
  const AUTRES_CONSO = ['var(--courbe-3)', 'var(--cat-4)', 'var(--cat-6)', 'var(--cat-2)', 'var(--cat-0)'];
  let nAutresC = 0;
  const seriesC = [...consos.keys()].map(n => { const e = ENCRES.find(([re]) => re.test(n)); return { nom: n, couleur: e ? e[1] : AUTRES_CONSO[nAutresC++ % AUTRES_CONSO.length], points: consos.get(n) }; });
  // une clé de graphe sûre (lettres, chiffres, tirets ; 31 caractères au plus — ce que le serveur retient)
  const cleSure = (n) => n.normalize('NFD').replace(/\p{M}/gu, '').replace(/[^A-Za-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 28) || 'x';
  // les passages sur batterie d'un onduleur : dits en toutes lettres sous les courbes
  const bandesSecteur = [];
  { let debut = null, prec = null;
    for (const p of pts) { const tp = +p[0], sur = (p[10] === '1' || +p[10] === 1); if (sur && debut === null) debut = tp; if (!sur && debut !== null) { bandesSecteur.push([debut, prec == null ? tp : prec]); debut = null; } prec = tp; }
    if (debut !== null) bandesSecteur.push([debut, prec]); }
  /* (lot 139, « qu'on puisse agrandir les graphs et les réduire, ajouter et supprimer des graphs sur chaque équipement selon
     ce qui nous intéresse ») le CATALOGUE des graphes possibles pour CETTE machine — tous ceux dont elle a des mesures —,
     chacun avec sa clé et son affichage par défaut (les pertes et les erreurs, toutes à zéro, et « Allumée depuis » ne
     s'affichent que si on les ajoute). Ce que l'on montre, agrandit, réduit ou retire est retenu par équipement. */
  const catalogue = [];
  const jours = { jour: 1, semaine: 7, mois: 30, an: 365 }[periode] || 1;
  const avec = (l) => l.filter(s => s.points.length);
  // (lot 140) options : stats (la ligne de chiffres sous le titre, à la place de « moy. · max »), pas (des BARRES, une par
  // heure ou par jour, au lieu d'une courbe)
  const ajout = (cle, titre, series, unite, max, defaut = true, opt = {}) => { const s = avec(series); if (s.length) catalogue.push(Object.assign({ cle, titre, series: s, unite, max, defaut }, opt)); };
  const lat = serie(13), gig = serie(14), avecGigue = gig.some(p => p[1] > 0);
  ajout('latence', m.type === 'Routeur' ? 'Liaison du site — temps de réponse' : 'Temps de réponse', [{ nom: 'latence', couleur: 'var(--courbe-1)', points: lat }, { nom: 'gigue', couleur: 'var(--courbe-2)', points: avecGigue ? gig : [] }], ' ms', null);
  // (lot 140, « ajoute des graphiques si tu en vois a rajouter ») la gigue SEULE, à son échelle — quelques ms sous une
  // latence de 40, sa courbe restait collée en bas : c'est elle qui hache une visio
  if (avecGigue) ajout('gigue', 'Gigue', [{ nom: 'gigue', couleur: 'var(--courbe-2)', points: gig }], ' ms', null, false);
  // (lot 288, « des graphiques de ping, perte de paquets, latence ») les pertes s'affichent d'office, même à zéro
  const pertes = serie(15); ajout('pertes', 'Paquets perdus', [{ nom: 'pertes', couleur: 'var(--trait-critique)', points: pertes }], ' %', 100);
  ajout('memcpu', 'Mémoire et processeur', [{ nom: 'mémoire', couleur: 'var(--courbe-1)', points: serie(1) }, { nom: 'processeur', couleur: 'var(--courbe-2)', points: serie(2) }], ' %', 100);
  // (lot 140) chacun seul, à ajouter : suivre le processeur sans que la mémoire, toujours haute, le cache
  ajout('cpu', 'Processeur', [{ nom: 'processeur', couleur: 'var(--courbe-2)', points: serie(2) }], ' %', 100, false);
  ajout('memoire', 'Mémoire', [{ nom: 'mémoire', couleur: 'var(--courbe-1)', points: serie(1) }], ' %', 100, false);
  // (ADRIA, 23/12, « pour le SRV-GPU, les graphiques de la charge de la carte graphique ») colonnes 40 à 45 : la charge est la moyenne
  // des 5 minutes entre deux lectures, la pointe son maximum ; avec plusieurs cartes, la charge de chacune à part
  ajout('gpu', 'Carte graphique', [{ nom: 'charge', couleur: 'var(--courbe-1)', points: serie(40) }, { nom: 'pointe', couleur: 'var(--courbe-2)', points: serie(41) }, { nom: 'mémoire vidéo', couleur: 'var(--courbe-3)', points: serie(42) }], ' %', 100);
  const cartesG = new Map();
  for (const p of pts) if (p[45]) for (const x of String(p[45]).split('|')) { const [n, v] = x.split('='); if (!n || v === '' || isNaN(+v)) continue; if (!cartesG.has(n)) cartesG.set(n, []); cartesG.get(n).push([+p[0], +v]); }
  if (cartesG.size > 1) ajout('gpucartes', 'Charge de chaque carte graphique', [...cartesG.keys()].sort((x, y) => x - y).map((n, i) => ({ nom: 'carte ' + n, couleur: TEINTES_VOL[i % TEINTES_VOL.length], points: cartesG.get(n) })), ' %', 100);
  ajout('gputemp', 'Carte graphique : température', [{ nom: 'température', couleur: 'var(--courbe-2)', points: serie(43) }], ' °C', null);
  ajout('gpuwatts', 'Carte graphique : consommation', [{ nom: 'consommation', couleur: 'var(--courbe-3)', points: serie(44) }], ' W', null, !serie(48).length);
  if (lettres.length) ajout('disques', lettres.length > 1 ? 'Remplissage des disques' : 'Remplissage du disque ' + lettres[0] + ':', lettres.map((l, i) => ({ nom: l + ':', couleur: TEINTES_VOL[i % TEINTES_VOL.length], points: volumes.get(l) })), ' %', 100);
  // (lot 140) plusieurs volumes : chacun en plus, seul (un D: qui se remplit se lit mal parmi cinq courbes)
  if (lettres.length > 1) lettres.forEach((l, i) => ajout('disque-' + l.replace(/[^A-Za-z0-9]/g, c => '_' + c.charCodeAt(0).toString(16)), 'Disque ' + l + ':', [{ nom: l + ':', couleur: TEINTES_VOL[i % TEINTES_VOL.length], points: volumes.get(l) }], ' %', 100, false));
  ajout('debit', 'Débit de la liaison montante', [{ nom: 'entrant', couleur: 'var(--courbe-1)', points: serie(16, 1 / 1000) }, { nom: 'sortant', couleur: 'var(--courbe-3)', points: serie(17, 1 / 1000) }], ' Mb/s', null);
  const err = serie(18); ajout('erreurs', 'Erreurs d’entrée (tous ports)', [{ nom: 'erreurs', couleur: 'var(--trait-critique)', points: err }], '/h', null, err.some(p => p[1] > 0));
  /* (ADRIA, 23/12, « un graphique pour chaque » serveur, puis « oui, l'estimation » pour les PC) la puissance MESURÉE (colonne 46 :
     serveur physique, onduleur) ; à défaut l'ESTIMATION (48) : un PC d'après le ping, un serveur Linux dont on ne mesure que
     le processeur (47) et la carte graphique (44), ou tout autre appareil compté dans le total du parc (« pourquoi je n'ai pas le
     graphique dans les switchs ? » : boîtiers, ports branchés et PoE ; les autres, un forfait). L'énergie : energieDe. */
  const mesureW = serie(46), estime = !mesureW.length, pw = estime ? serie(48) : mesureW, wCpu = estime ? serie(47) : [];
  if (pw.length) {
    const en = energieDe(pw), poste = estime && !wCpu.length, pc = /^(Poste|Machine) Windows$/.test(m.type || ''), nEcrans = ((m.glpi && m.glpi.ecrans) || []).length, direct = !((etatPcDirect(m) || { perime: true }).perime), heures = (s) => Math.round(s / 3600) + ' h', kwh = () => en.kwh >= .05 ? ' · ' + fmtMesure(en.kwh, ' kWh') : '';
    ajout('puissance', serie(7).length ? 'Puissance fournie par l’onduleur' : (poste ? 'Consommation estimée' + (pc ? (direct ? ' (état envoyé par le PC)' : nEcrans ? ' (avec ' + nEcrans + ' écran' + (nEcrans > 1 ? 's' : '') + ')' : '') : (m.type === 'Equipement reseau' ? ' (boîtiers, ports branchés, PoE)' : (m.type === 'Borne Wi-Fi' ? '' : ' (forfait)'))) : (estime ? 'Consommation (total estimé)' : 'Consommation électrique')),
      [{ nom: poste ? 'estimation' : (estime ? 'total estimé' : 'puissance'), couleur: 'var(--courbe-2)', points: pw }]
        .concat(wCpu.length ? [{ nom: 'processeur', couleur: 'var(--courbe-1)', points: wCpu }, { nom: 'carte graphique', couleur: 'var(--courbe-3)', points: serie(44) }] : []), ' W', null, true,
      { stats: () => poste && pc ? 'allumé ' + heures(en.marche) + (en.nuit >= 1800 ? ' (nuit : ' + heures(en.nuit) + ')' : '') + kwh()
        : 'moy. ' + fmtMesure(en.moy, ' W') + ' · max ' + fmtMesure(en.max, ' W') + kwh() });
    if (jours > 1 && en.barres.length) ajout('energie', 'Énergie par jour' + (estime ? ' (estimée)' : ''), [{ nom: en.aujourdhui ? 'aujourd’hui' : 'dernier jour', couleur: 'var(--courbe-3)', points: en.barres }], ' kWh', null, true,
      { pas: 86400, stats: () => fmtMesure(en.kwh, ' kWh') + ' sur la période mesurée' });
  }
  ajout('poe', 'Puissance PoE', [{ nom: 'PoE', couleur: 'var(--courbe-2)', points: serie(19) }], ' W', null);
  ajout('ports', (m.type === 'Equipement reseau' || m.type === 'Routeur') ? 'Ports actifs' : 'Interfaces réseau actives', [{ nom: 'ports', couleur: 'var(--courbe-1)', points: serie(5) }], '', null);
  // (lot 142, « pour les switchs il n'y a que 3 graphs possible ? ») un switch UniFi : ses clients (colonne 24) ; il écrit
  // aussi mémoire, processeur, ports actifs, uptime et température depuis ce lot
  /* (lot 146, « historique Wi-Fi par borne : clients, satisfaction ») une borne : ses clients en tout ET par bande
     (colonne 27), la satisfaction de ses clients (25), l'occupation de chaque canal (26 — voisins compris : c'est elle
     qui dit qu'un canal sature). Les bandes : ng 2,4 GHz, na 5 GHz, 6e 6 GHz. */
  const BANDES = { ng: '2,4 GHz', na: '5 GHz', '6e': '6 GHz' }, TEINTES_BANDES = { ng: 'var(--courbe-2)', na: 'var(--courbe-3)', '6e': 'var(--cat-5)' };
  const parBande = (col) => {
    const mb = new Map();
    for (const p of pts) {
      if (!p[col]) continue;
      for (const x of String(p[col]).split('|')) { const [b, v] = x.split('='); if (!b || v === '' || v == null || isNaN(+v)) continue; if (!mb.has(b)) mb.set(b, []); mb.get(b).push([+p[0], +v]); }
    }
    return ['ng', 'na', '6e'].concat([...mb.keys()].filter(b => !['ng', 'na', '6e'].includes(b))).filter(b => mb.has(b))
      .map(b => ({ nom: BANDES[b] || b, couleur: TEINTES_BANDES[b] || 'var(--cat-6)', points: mb.get(b) }));
  };
  const estBorne = m.type === 'Borne Wi-Fi';
  ajout('clients', estBorne ? 'Clients Wi-Fi' : 'Clients connectés', [{ nom: estBorne ? 'en tout' : 'clients', couleur: 'var(--courbe-1)', points: serie(24) }].concat(estBorne ? parBande(27) : []), '', null);
  ajout('satisfaction', 'Satisfaction des clients Wi-Fi', [{ nom: 'satisfaction', couleur: 'var(--courbe-3)', points: serie(25) }], ' %', 100);
  ajout('occupation', 'Occupation des canaux', parBande(26), ' %', 100);
  ajout('batterie', 'Batterie — charge', [{ nom: 'charge', couleur: 'var(--courbe-3)', points: serie(7) }], ' %', 100);
  ajout('autonomie', 'Batterie — autonomie restante', [{ nom: 'autonomie', couleur: 'var(--courbe-1)', points: serie(8) }], ' min', null);
  ajout('sortie', 'Onduleur — charge en sortie', [{ nom: 'charge', couleur: 'var(--courbe-2)', points: serie(9) }], ' %', 100);
  ajout('tension', 'Tension d’entrée', [{ nom: 'tension', couleur: 'var(--courbe-1)', points: serie(11) }], ' V', null);
  // (la colonne 12 : la batterie d'un onduleur ; depuis le lot 142, aussi l'appareil d'un switch UniFi)
  ajout('temperature', serie(7).length ? 'Température de la batterie' : 'Température', [{ nom: 'température', couleur: 'var(--trait-critique)', points: serie(12) }], ' °C', null);
  // (lot 142) tous les consommables ensemble, par défaut ; chacun seul, en plus ; le plus bas passe en plus quand on les a
  if (seriesC.length) {
    ajout('consos', 'Consommables', seriesC, ' %', 100, true, { stats: () => {
      const bas = seriesC.map(s => [s.nom, s.points[s.points.length - 1][1]]).sort((a, b) => a[1] - b[1])[0];
      return 'le plus bas : ' + bas[0] + ', ' + fmtMesure(bas[1], ' %');
    } });
    if (seriesC.length > 1) for (const s of seriesC) ajout('cs-' + cleSure(s.nom), 'Consommable : ' + s.nom, [s], ' %', 100, false);
  }
  ajout('conso', 'Consommable le plus bas', [{ nom: 'niveau', couleur: 'var(--courbe-3)', points: serie(21) }], ' %', 100, !seriesC.length);
  /* (lot 140) une imprimante : les pages imprimées PAR HEURE (sur 24 h) ou PAR JOUR, par défaut — le compteur, cumul
     depuis la fabrication, ne fait que monter et ne dit rien ; il reste à ajouter. Chaque écart entre deux relevés va dans
     l'heure ou le jour (heure locale) où il est relevé ; un compteur remis à zéro ou absurde est ignoré. */
  const pagesC = serie(20);
  if (pagesC.length > 1) {
    const taille = jours <= 1 ? 3600 : 86400, decal = -new Date().getTimezoneOffset() * 60, paquets = new Map();
    for (let k = 1; k < pagesC.length; k++) {
      const dv = pagesC[k][1] - pagesC[k - 1][1]; if (dv < 0 || dv > 200000) continue;
      const cle = Math.floor((pagesC[k][0] + decal) / taille); paquets.set(cle, (paquets.get(cle) || 0) + dv);
    }
    const parPaquet = [...paquets.entries()].sort((a, b) => a[0] - b[0]).map(([c, v]) => [c * taille - decal + taille / 2, v]);
    // la valeur en gros : celle de l'heure ou du jour en cours s'il a des relevés, sinon la dernière
    const enCours = parPaquet.length && Math.floor((parPaquet[parPaquet.length - 1][0] + decal) / taille) === Math.floor((Date.now() / 1000 + decal) / taille);
    ajout('pagesJour', jours <= 1 ? 'Pages imprimées par heure' : 'Pages imprimées par jour',
      [{ nom: taille === 3600 ? (enCours ? 'cette heure' : 'dernière heure') : (enCours ? 'aujourd’hui' : 'dernier jour'), couleur: 'var(--courbe-1)', points: parPaquet }], '', null, true,
      { pas: taille, libBulle: ' pages', stats: () => parPaquet.reduce((a, p) => a + p[1], 0).toLocaleString('fr-FR') + ' pages sur la période' });
  }
  ajout('pages', 'Pages imprimées (compteur)', [{ nom: 'pages', couleur: 'var(--courbe-1)', points: pagesC }], '', null, !(pagesC.length > 1));
  // (lot 139) à ajouter soi-même : depuis quand la machine tourne (colonne 6, en secondes) ; (lot 140) en tête, le nombre de
  // redémarrages de la période — chaque fois que la durée retombe — au lieu d'une moyenne qui ne voulait rien dire
  /* (lot 143, « le graphique en mode courbe allumée depuis n'a pas beaucoup de sens ») une FRISE des périodes de marche :
     chaque relevé dit quand la machine a DÉMARRÉ (son heure moins sa durée de marche) ; les relevés d'un même démarrage
     (à une demi-heure près, ou deux pas de relevé quand ils sont regroupés) forment une période. */
  const upt = serie(6, 1 / 86400);
  const marches = [];
  { const pasU = upt.slice(1).map((p, k) => p[0] - upt[k][0]).sort((a, b) => a - b);
    const tol = Math.max(1800, 2 * (pasU.length ? pasU[Math.floor(pasU.length / 2)] : 0));
    for (const [t, j] of upt) { const boot = t - j * 86400, r = marches[marches.length - 1]; if (r && Math.abs(boot - r.boot) <= tol) r.fin = t; else marches.push({ boot, debut: t, fin: t }); } }
  const quandLong = (t) => new Date(t * 1000).toLocaleString('fr-FR', { weekday: 'short', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
  ajout('uptime', 'Allumée depuis', [{ nom: 'allumée depuis', couleur: 'var(--courbe-3)', points: upt }], ' j', null, false, { frise: marches, stats: () => {
    const n = marches.length - 1;
    return n > 0 ? n + ' redémarrage' + (n > 1 ? 's' : '') + ' sur la période · le dernier ' + quandLong(marches[marches.length - 1].boot) : 'aucun redémarrage sur la période';
  } });
  /* (lot 138, « je trouve qu'on se perd un peu dans les graphiques des machines ») chaque graphe dit d'abord ses CHIFFRES :
     la valeur actuelle de chaque courbe en gros (sa pastille de couleur sert de légende), la moyenne et le maximum de la
     première sur la période ; les graphes sur deux colonnes quand la fiche est large. Avant : quatre tracés pleine largeur
     identiques, deux heures sous l'axe, rien à lire sans survoler. */
  const fmtMesure = (v, unite) => (Math.abs(v) < 10 && unite !== '' ? String(Math.round(v * 10) / 10).replace('.', ',') : Math.round(v).toLocaleString('fr-FR')) + (unite || '');
  const grilleG = elt('div', 'fc-groupes'); conteneur.append(grilleG);
  /* (lot 139) l'état de chaque graphe, par équipement, retenu dans ce navigateur : « normal », « grand » (toute la largeur,
     plus haut), « replie » (ses chiffres seuls) ou « cache » (retiré). Sans choix, le défaut du catalogue. */
  await chargerPrefsCompte();   // (lot 140) les choix du compte connecté, lus une fois
  const prefs = graphesPrefs(m.ip);
  const etatDe = (g) => prefs[g.cle] || (g.defaut ? 'normal' : 'cache');
  const regler = (cle, etat, focus) => {
    const g = catalogue.find(x => x.cle === cle);
    if (g && etat === (g.defaut ? 'normal' : 'cache')) delete prefs[cle]; else prefs[cle] = etat;
    graphesPrefs(m.ip, prefs); dessiner(focus);
  };
  // le choix des graphes : tous ceux de la machine, à cocher ; et le retour aux graphes par défaut
  const choix = elt('details', 'fc-choix');
  const resume = elt('summary', 'fp-btn fp-btn-petit');
  resume.append(svgIcone('M12 5v14M5 12h14'), document.createTextNode('Graphes'));
  const menu = elt('div', 'fc-choix-menu'); menu.setAttribute('role', 'group'); menu.setAttribute('aria-label', 'Graphes affichés pour cette machine');
  choix.append(resume, menu); h3.append(choix);
  const remplirMenu = () => {
    menu.textContent = '';
    for (const g of catalogue) {
      const lab = elt('label', 'fc-choix-l'), cb = document.createElement('input'); cb.type = 'checkbox'; cb.checked = etatDe(g) !== 'cache';
      cb.onchange = () => regler(g.cle, cb.checked ? 'normal' : 'cache', { cle: g.cle, menu: true });
      lab.append(cb, elt('span', null, g.titre)); if (!g.defaut) lab.append(elt('small', null, 'en plus'));
      menu.append(lab);
    }
    if (Object.keys(prefs).length) {
      const raz = elt('button', 'lien-txt fc-choix-raz', 'Revenir aux graphes par défaut'); raz.type = 'button';
      raz.onclick = () => { for (const k of Object.keys(prefs)) delete prefs[k]; graphesPrefs(m.ip, prefs); dessiner({ menu: true }); };
      menu.append(raz);
    }
  };
  const bouton = (cle, action, titre, chemin) => { const b = elt('button', 'fc-act'); b.type = 'button'; b.dataset.action = action; b.title = titre; b.setAttribute('aria-label', titre); b.append(svgIcone(chemin)); return b; };
  function dessiner(focus) {
    grilleG.textContent = '';
    for (const g of catalogue) {
      const etat = etatDe(g);
      if (etat === 'cache') continue;
      const { titre, series, unite, max } = g;
      const tete = elt('div', 'fc-tete');
      const l1 = elt('div', 'fc-l1'); l1.append(elt('b', 'fc-titre', titre));
      const p0 = series[0].points;
      if (g.stats) l1.append(elt('span', 'fc-stats', g.stats()));
      else if (p0.length > 1) {
        const moy = p0.reduce((a, p) => a + p[1], 0) / p0.length, mx = p0.reduce((a, p) => Math.max(a, p[1]), -Infinity);
        l1.append(elt('span', 'fc-stats', (series.length > 1 ? series[0].nom + ' : ' : '') + 'moy. ' + fmtMesure(moy, unite) + ' · max ' + fmtMesure(mx, unite)));
      }
      // agrandir / taille normale, réduire aux chiffres / afficher la courbe, retirer
      const acts = elt('div', 'fc-acts');
      const bt = etat === 'grand' ? bouton(g.cle, 'taille', 'Taille normale', 'M4 14h6v6M20 10h-6V4M14 10l7-7M3 21l7-7') : bouton(g.cle, 'taille', 'Agrandir ce graphe', 'M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7');
      bt.onclick = () => regler(g.cle, etat === 'grand' ? 'normal' : 'grand', { cle: g.cle, action: 'taille' });
      const br = etat === 'replie' ? bouton(g.cle, 'replier', 'Afficher la courbe', 'M6 9l6 6 6-6') : bouton(g.cle, 'replier', 'Réduire à ses chiffres', 'M18 15l-6-6-6 6');
      br.onclick = () => regler(g.cle, etat === 'replie' ? 'normal' : 'replie', { cle: g.cle, action: 'replier' });
      const bx = bouton(g.cle, 'retirer', 'Retirer ce graphe (« Graphes » pour le remettre)', 'M18 6L6 18M6 6l12 12');
      bx.onclick = () => regler(g.cle, 'cache', { menu: false, apres: g.cle });
      acts.append(bt, br, bx); l1.append(acts);
      const vals = elt('div', 'fc-vals');
      for (const s of series) {
        if (!s.points.length) continue;
        const v = elt('span', 'fc-val'), i = elt('i'); i.style.background = s.couleur;
        v.title = s.nom + ', dernière mesure : ' + new Date(s.points[s.points.length - 1][0] * 1000).toLocaleString('fr-FR', { weekday: 'short', day: '2-digit', hour: '2-digit', minute: '2-digit' });
        v.append(i, elt('span', 'fc-val-nom', s.nom), elt('strong', null, fmtMesure(s.points[s.points.length - 1][1], unite)));
        vals.append(v);
      }
      tete.append(l1, vals);
      const gr = elt('div', 'fc-groupe'); gr.dataset.cle = g.cle; gr.dataset.etat = etat; gr.append(tete);
      if (etat !== 'replie') gr.append(courbeFiche({ series, unite, max, jours, titre, pas: g.pas, libBulle: g.libBulle, frise: g.frise, hauteur: etat === 'grand' ? 280 : 150 }));
      grilleG.append(gr);
    }
    if (!grilleG.children.length) {
      const v = elt('p', 'fc-aucun', catalogue.length ? 'Aucun graphe affiché pour cette machine : « Graphes », en haut, pour en remettre.' : 'Pas de mesure exploitable sur cette période.');
      grilleG.append(v);
    }
    remplirMenu();
    // le clavier reste où il était : sur le même bouton du même graphe, ou dans le menu
    if (focus) {
      let cible = null;
      if (focus.menu) { choix.open = true; cible = focus.cle ? [...menu.querySelectorAll('input')][catalogue.findIndex(x => x.cle === focus.cle)] : resume; }
      else if (focus.cle) cible = grilleG.querySelector('.fc-groupe[data-cle="' + focus.cle + '"] .fc-act[data-action="' + focus.action + '"]');
      else if (focus.apres) cible = resume;
      if (cible) cible.focus();
    }
  }
  dessiner();
  // les coupures sont écrites, pas seulement dessinées
  if (bandesSecteur.length) {
    const total = bandesSecteur.reduce((a, [x, y]) => a + Math.max(0, y - x), 0);
    conteneur.append(elt('p', 'co-resume', '⚡ ' + bandesSecteur.length + ' passage' + (bandesSecteur.length > 1 ? 's' : '') + ' sur batterie sur la période, ' +
      (total >= 3600 ? Math.round(total / 360) / 10 + ' h' : Math.max(1, Math.round(total / 60)) + ' min') + ' au total. Dernier : ' + dateLongue(bandesSecteur[bandesSecteur.length - 1][0]) + '.'));
  }
  // (lot 139 : « aucune mesure exploitable » et « aucun graphe affiché » sont dits dans la grille, par dessiner())
}
/* (lot 139) les graphes choisis pour chaque équipement : { ip: { clé: état } }.
   (lot 140, « si un collègue change avec son compte, ça retient pour lui ? » → « oui ») gardés par Phare AU NOM DU COMPTE
   connecté (GET/POST /api/preferences) : chacun retrouve les siens sur n'importe quel poste. Sans compte (connexion
   désactivée, télé, serveur plus ancien) ou si l'envoi échoue, dans CE navigateur sous « phare-graphes », comme au lot 139 ;
   à la première lecture du compte, ce que le navigateur gardait lui est versé, puis effacé du navigateur. */
let prefsCompte = null, prefsCompteLu = null, prefsEnvoi = Promise.resolve();
function oublierPrefsCompte() { prefsCompte = null; prefsCompteLu = null; setTimeout(prefsCompteChange, 0); }
function prefsLocales() { try { return JSON.parse(localStorage.getItem('phare-graphes') || '{}') || {}; } catch (e) { return {}; } }
function ecrirePrefsLocales(ip, valeur) {
  const tout = prefsLocales();
  if (Object.keys(valeur).length) tout[ip] = valeur; else delete tout[ip];
  try { if (Object.keys(tout).length) localStorage.setItem('phare-graphes', JSON.stringify(tout)); else localStorage.removeItem('phare-graphes'); } catch (e) { /* tant pis : le choix vaut pour cette page */ }
}
// un envoi après l'autre, dans l'ordre des clics ; rend true si Phare l'a enregistré. corps : { graphes } et/ou { ronds }
function envoyerPrefs(corps) {
  const p = prefsEnvoi.then(async () => {
    try {
      const r = await fetch('/api/preferences', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(corps) });
      const d = await r.json().catch(() => ({}));
      return !!(r.ok && d.ok);
    } catch (e) { return false; }
  });
  prefsEnvoi = p.catch(() => false);
  return p;
}
function chargerPrefsCompte() {
  if (!prefsCompteLu) prefsCompteLu = (async () => {
    try {
      const r = await fetch('/api/preferences', { cache: 'no-store' });
      if (!r.ok) return null;
      const d = await r.json();
      if (!d || !d.compte || !d.graphes || typeof d.graphes !== 'object') return null;
      prefsCompte = { graphes: d.graphes, ronds: Array.isArray(d.ronds) ? d.ronds.filter(x => typeof x === 'string') : [], vues: (d.vues && typeof d.vues === 'object' && !Array.isArray(d.vues)) ? d.vues : {},
        chiffres: Array.isArray(d.chiffres) ? d.chiffres.filter(x => typeof x === 'string') : [],   // (lot 188) les chiffres du haut de Sécurité
        prenom: typeof d.prenom === 'string' ? d.prenom : '' };   // (lot 281) le prénom choisi pour le « Bonjour » de l'accueil
      // (lot 281) le prénom choisi dans ce navigateur passe au compte, s'il n'en a pas encore
      const prenomLoc = prenomLocal();
      if (!prefsCompte.prenom && prenomLoc) {
        prefsCompte.prenom = prenomLoc;
        if (await envoyerPrefs({ prenom: prenomLoc })) { try { localStorage.removeItem('phare-prenom'); } catch (e) { } }
      }
      const local = prefsLocales(), aVerser = {};
      for (const ip of Object.keys(local)) if (!(ip in prefsCompte.graphes) && local[ip] && Object.keys(local[ip]).length) aVerser[ip] = local[ip];
      if (Object.keys(aVerser).length) {
        Object.assign(prefsCompte.graphes, aVerser);
        if (await envoyerPrefs({ graphes: aVerser })) { try { localStorage.removeItem('phare-graphes'); } catch (e) { } }
      }
      // (lot 143) les ronds choisis dans ce navigateur passent au compte, s'il n'en a pas encore
      const rondsLoc = rondsLocaux();
      if (!prefsCompte.ronds.length && rondsLoc.length) {
        prefsCompte.ronds = rondsLoc;
        if (await envoyerPrefs({ ronds: rondsLoc })) { try { localStorage.removeItem('phare-ronds'); } catch (e) { } }
      }
      // (lot 188) les chiffres de Sécurité aussi
      const chiffresLoc = chiffresLocaux();
      if (!prefsCompte.chiffres.length && chiffresLoc.length) {
        prefsCompte.chiffres = chiffresLoc;
        if (await envoyerPrefs({ chiffres: chiffresLoc })) { try { localStorage.removeItem('phare-chiffres'); } catch (e) { } }
      }
      return prefsCompte;
    } catch (e) { return null; }
  })();
  return prefsCompteLu;
}
function graphesPrefs(ip, valeur) {
  if (prefsCompte) {
    if (valeur === undefined) return Object.assign({}, prefsCompte.graphes[ip] || {});
    const v = Object.assign({}, valeur);
    if (Object.keys(v).length) prefsCompte.graphes[ip] = v; else delete prefsCompte.graphes[ip];
    // (raté — session échue, Phare redémarré — : le choix reste dans ce navigateur, versé au compte la prochaine fois)
    envoyerPrefs({ graphes: { [ip]: v } }).then(ok => { if (!ok) ecrirePrefsLocales(ip, v); });
    return valeur;
  }
  if (valeur === undefined) return Object.assign({}, prefsLocales()[ip] || {});
  ecrirePrefsLocales(ip, valeur);
  return valeur;
}
/* (lot 178) la présentation choisie pour une page (« taches » : « machine » ou « tableau ») : au nom du compte, comme les
   graphes ; sans compte, dans ce navigateur (« phare-vues »). vuePrefs(page) la lit, vuePrefs(page, valeur) la change. */
function vuesLocales() { try { const v = JSON.parse(localStorage.getItem('phare-vues') || '{}'); return (v && typeof v === 'object') ? v : {}; } catch (e) { return {}; } }
function vuePrefs(page, valeur) {
  if (valeur === undefined) return prefsCompte ? (prefsCompte.vues || {})[page] : vuesLocales()[page];
  const local = () => { try { const v = vuesLocales(); v[page] = valeur; localStorage.setItem('phare-vues', JSON.stringify(v)); } catch (e) { /* tant pis : le choix vaut pour cette page */ } };
  if (prefsCompte) {
    prefsCompte.vues = prefsCompte.vues || {}; prefsCompte.vues[page] = valeur;
    envoyerPrefs({ vues: { [page]: valeur } }).then(ok => { if (!ok) local(); });
  } else local();
  return valeur;
}
/* (lot 281) le prénom choisi pour le « Bonjour » de l'accueil (bonjour.js) : '' = celui de l'annuaire. Au nom du compte, comme
   les vues ; sans compte, dans ce navigateur (« phare-prenom »). prenomPrefs() le lit, prenomPrefs(valeur) le change. */
function prenomLocal() { try { return localStorage.getItem('phare-prenom') || ''; } catch (e) { return ''; } }
function prenomPrefs(valeur) {
  if (valeur === undefined) return prefsCompte ? (prefsCompte.prenom || '') : prenomLocal();
  const v = String(valeur).replace(/\s+/g, ' ').trim().slice(0, 30);
  const local = () => { try { if (v) localStorage.setItem('phare-prenom', v); else localStorage.removeItem('phare-prenom'); } catch (e) { /* tant pis : le choix vaut pour cette page */ } };
  if (prefsCompte) { prefsCompte.prenom = v; envoyerPrefs({ prenom: v }).then(ok => { if (!ok) local(); }); }
  else local();
  return v;
}
/* (lot 143) les ronds de la vue d'ensemble, dans l'ordre (accueil.js) : [] = ceux par défaut. Au nom du compte, comme les
   graphes ; sans compte, dans ce navigateur (« phare-ronds »). */
function rondsLocaux() {
  try { const v = JSON.parse(localStorage.getItem('phare-ronds') || '[]'); return Array.isArray(v) ? v.filter(x => typeof x === 'string').slice(0, 8) : []; } catch (e) { return []; }
}
function rondsPrefs(valeur) {
  if (valeur === undefined) return prefsCompte ? (prefsCompte.ronds || []).slice() : rondsLocaux();
  const v = valeur.filter(x => typeof x === 'string').slice(0, 8);
  const local = () => { try { if (v.length) localStorage.setItem('phare-ronds', JSON.stringify(v)); else localStorage.removeItem('phare-ronds'); } catch (e) { /* tant pis : le choix vaut pour cette page */ } };
  if (prefsCompte) { prefsCompte.ronds = v.slice(); envoyerPrefs({ ronds: v }).then(ok => { if (!ok) local(); }); }
  else local();
  return v;
}
/* (lot 188) les chiffres du haut de Sécurité, dans l'ordre (securite.js) : [] = ceux par défaut. Comme les ronds : au nom
   du compte ; sans compte, dans ce navigateur (« phare-chiffres »). */
function chiffresLocaux() {
  try { const v = JSON.parse(localStorage.getItem('phare-chiffres') || '[]'); return Array.isArray(v) ? v.filter(x => typeof x === 'string').slice(0, 8) : []; } catch (e) { return []; }
}
function chiffresPrefs(valeur) {
  if (valeur === undefined) return prefsCompte ? (prefsCompte.chiffres || []).slice() : chiffresLocaux();
  const v = valeur.filter(x => typeof x === 'string').slice(0, 8);
  const local = () => { try { if (v.length) localStorage.setItem('phare-chiffres', JSON.stringify(v)); else localStorage.removeItem('phare-chiffres'); } catch (e) { /* tant pis : le choix vaut pour cette page */ } };
  if (prefsCompte) { prefsCompte.chiffres = v.slice(); envoyerPrefs({ chiffres: v }).then(ok => { if (!ok) local(); }); }
  else local();
  return v;
}
function prefsDuCompte() { return !!prefsCompte; }
// le compte a changé (connexion, déconnexion) : la vue d'ensemble relit ses ronds, Sécurité ses chiffres
function prefsCompteChange() { chargerPrefsCompte().then(() => { if (window.PhareAccueil && window.PhareAccueil.ronds) window.PhareAccueil.ronds(); if (window.PhareSecurite && window.PhareSecurite.chiffres) window.PhareSecurite.chiffres(); }); }
// un pictogramme au trait (24 × 24) pour les petits boutons des graphes
function svgIcone(d) {
  const ns = 'http://www.w3.org/2000/svg', s = document.createElementNS(ns, 'svg'), p = document.createElementNS(ns, 'path');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('aria-hidden', 'true'); s.setAttribute('focusable', 'false'); p.setAttribute('d', d); s.append(p);
  return s;
}
/* (lot 120) Une courbe à la manière de la nouvelle interface (NX.courbe) : quadrillage léger, fondu sous la première série,
   un repère et une bulle au survol. Les graduations sont du HTML posé à côté du tracé : dans le SVG étiré (viewBox fixe,
   largeur libre), le texte se déformait. Les couleurs sont des variables de la page : elles suivent le thème. */
function courbeFiche(o) {
  // (lot 143) une frise est basse : 64 px (96 agrandie)
  const W = 600, H = o.frise ? ((o.hauteur || 150) > 150 ? 96 : 64) : (o.hauteur || 150), haut = o.frise ? 18 : 8, bas = 4;
  const box = elt('div', 'fc-courbe');
  let t0 = Infinity, t1 = -Infinity, vmaxD = 0, n = 0;
  for (const s of o.series) for (const p of s.points) { n++; if (p[0] < t0) t0 = p[0]; if (p[0] > t1) t1 = p[0]; if (p[1] > vmaxD) vmaxD = p[1]; }
  if (!n) { box.append(elt('p', 'sd-attente', 'Pas encore de mesures.')); return box; }
  // (lot 140) en barres (o.pas : une par heure ou par jour, posée au milieu de son intervalle) : la première et la dernière
  // entières dans le cadre
  if (o.pas) { t0 -= o.pas / 2; t1 += o.pas / 2; }
  if (t1 <= t0) t1 = t0 + 1;
  // (lot 140) des barres comptent des pages : une échelle paire, pour que le milieu tombe sur un nombre entier (pas « 4,4 »)
  // (lot 142) de même pour tout ce qui COMPTE (sans unité : ports, clients, pages) — pas « 9,9 » ports
  const vmax = o.max || ((o.pas || !o.unite) ? Math.max(2, Math.ceil(vmaxD * 1.1 / 2) * 2) : (vmaxD > 0 ? vmaxD * 1.1 : 1));
  const X = (t) => (t - t0) / (t1 - t0) * W, Y = (v) => haut + (1 - Math.min(v, vmax) / vmax) * (H - haut - bas);
  const ns = 'http://www.w3.org/2000/svg', s = (tag, a) => { const e = document.createElementNS(ns, tag); for (const k in a) e.setAttribute(k, a[k]); return e; };
  const svg = s('svg', { viewBox: '0 0 ' + W + ' ' + H, preserveAspectRatio: 'none', role: 'img', 'aria-label': (o.titre || 'Courbe') + ', de 0 à ' + Math.round(vmax) + (o.unite || '') });
  svg.style.height = H + 'px';
  const fmtV = (v) => (vmax < 10 ? String(Math.round(v * 10) / 10).replace('.', ',') : String(Math.round(v))) + (o.unite || '');
  const grille = s('g', { class: 'fc-grille' }); svg.append(grille);
  const plan = elt('div', 'fc-plan');
  if (o.frise) svg.setAttribute('aria-label', (o.titre || 'Frise') + ' : ' + (o.frise.length > 1 ? (o.frise.length - 1) + ' redémarrage' + (o.frise.length > 2 ? 's' : '') : 'aucun redémarrage') + ' sur la période');
  for (const fr of (o.frise ? [] : [0, .5, 1])) {   // (une frise n'a pas d'échelle de valeurs)
    const y = Y(vmax * fr); grille.append(s('line', { x1: 0, x2: W, y1: y, y2: y }));
    const lab = elt('span', 'fc-axe', fmtV(vmax * fr)); lab.style.top = (y / H * 100) + '%'; plan.append(lab);
  }
  /* (lot 138) des repères de temps : toutes les 4 h sur 24 h, chaque jour sur 7, chaque lundi sur 30, chaque mois sur un an —
     un trait léger dans le tracé, l'heure ou la date dessous (avant : seulement le début et la fin) */
  // (le pas suit la durée que les mesures COUVRENT, pas la période demandée : une machine surveillée depuis hier n'a, sur
  // « 7 jours », qu'une journée de points — des repères par jour n'y tomberaient pas)
  const reperesT = [], duree = (t1 - t0) / 86400;
  { const d = new Date(t0 * 1000);
    if (duree <= 2) { const h = duree <= .5 ? 2 : 4; d.setMinutes(0, 0, 0); d.setHours(Math.ceil(d.getHours() / h) * h); for (; d.getTime() / 1000 <= t1; d.setHours(d.getHours() + h)) reperesT.push([d.getTime() / 1000, d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })]); }
    else if (duree <= 8) { d.setHours(24, 0, 0, 0); for (; d.getTime() / 1000 <= t1; d.setDate(d.getDate() + 1)) reperesT.push([d.getTime() / 1000, d.toLocaleDateString('fr-FR', { weekday: 'short', day: 'numeric' })]); }
    else if (duree <= 40) { d.setHours(24, 0, 0, 0); while (d.getDay() !== 1) d.setDate(d.getDate() + 1); for (; d.getTime() / 1000 <= t1; d.setDate(d.getDate() + 7)) reperesT.push([d.getTime() / 1000, d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' })]); }
    else { d.setDate(1); d.setHours(0, 0, 0, 0); d.setMonth(d.getMonth() + 1); for (; d.getTime() / 1000 <= t1; d.setMonth(d.getMonth() + 1)) reperesT.push([d.getTime() / 1000, d.toLocaleDateString('fr-FR', { month: 'short' })]); } }
  for (const [t] of reperesT) grille.append(s('line', { class: 'fc-v', x1: X(t), x2: X(t), y1: haut, y2: H - bas }));
  const defs = s('defs', {}); svg.append(defs);
  // (lot 143) la frise : le fond (pas de mesure), la bande de chaque période de marche — depuis son démarrage s'il tombe
  // dans la période —, un trait à chaque démarrage et son heure au-dessus (tue si deux se chevauchent)
  if (o.frise) {
    const yb = haut + 4, hb = H - haut - bas - 8, coul = (o.series[0] || {}).couleur || 'var(--courbe-3)';
    svg.append(s('rect', { class: 'fc-frise-fond', x: 0, y: yb, width: W, height: hb }));
    let derL = -100;
    for (const r of o.frise) {
      const a = X(Math.max(t0, r.boot)), b = X(r.fin);
      const rc = s('rect', { class: 'fc-frise-marche', x: a.toFixed(1), y: yb, width: Math.max(1.5, b - a).toFixed(1), height: hb }); rc.style.fill = coul; svg.append(rc);
      if (r.boot >= t0) {
        svg.append(s('line', { class: 'fc-frise-boot', x1: a.toFixed(1), x2: a.toFixed(1), y1: haut - 2, y2: H - bas }));
        const pc = a / W * 100;
        if (pc - derL >= 14) {
          const l = elt('span', 'fc-frise-l', '⟲ ' + new Date(r.boot * 1000).toLocaleString('fr-FR', o.jours > 2 ? { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' } : { hour: '2-digit', minute: '2-digit' }));
          l.style.left = Math.min(92, Math.max(6, pc)) + '%'; plan.append(l); derL = pc;
        }
      }
    }
  }
  // (lot 267, « pourquoi je n'ai pas de couleur en dessous des courbes du haut ? ») chaque courbe a sa couleur dessous ; les
  // aires d'abord, les traits par-dessus
  // (lot 268, « un peu horribles, les couleurs ») … et elle s'arrête à la courbe d'en dessous : superposées, les couleurs se
  // mélangeaient (le vert sur le jaune sur le bleu : kaki). Chaque bande garde la sienne, et s'estompe vers le bas.
  const aires = [], traits = [];
  const seuilDe = (pts) => { const pas = pts.slice(1).map((p, k) => p[0] - pts[k][0]).sort((x, y) => x - y); return Math.max(1200, 3 * (pas.length ? pas[Math.floor(pas.length / 2)] : 0)); };
  const coupes = o.series.map(se => seuilDe(se.points));
  // la valeur d'une courbe à l'instant t (null : pas de mesure alors) — les points sont dans l'ordre du temps
  const valeurA = (j, t) => {
    const p = o.series[j].points; let a = 0, b = p.length - 1;
    if (b < 0 || t < p[0][0] || t > p[b][0]) return null;
    while (b - a > 1) { const m = (a + b) >> 1; if (p[m][0] <= t) a = m; else b = m; }
    if (p[a][0] === t || a === b) return p[a][1];
    if (p[b][0] === t) return p[b][1];
    return p[b][0] - p[a][0] > coupes[j] ? null : p[a][1] + (p[b][1] - p[a][1]) * (t - p[a][0]) / (p[b][0] - p[a][0]);
  };
  // (deux courbes qui se CROISENT — mémoire et processeur — gardent leur aire entière : coupées, elles feraient des copeaux)
  const croise = o.series.some((x, i) => o.series.some((y, j) => { if (j <= i) return false; let dessus = false, sous = false; for (const [t, v] of x.points) { const w = valeurA(j, t); if (w == null) continue; if (v > w) dessus = true; else if (v < w) sous = true; if (dessus && sous) return true; } return false; }));
  const dessousDe = (i, t, v) => { let bas2 = 0; if (croise) return 0; o.series.forEach((x, j) => { if (j === i) return; const w = valeurA(j, t); if (w != null && (w < v || (w === v && j < i)) && w > bas2) bas2 = w; }); return bas2; };
  o.series.forEach((se, i) => {
    if (!se.points.length || o.frise) return;
    if (o.pas) {
      const larg = Math.max(1, o.pas / (t1 - t0) * W * 0.72);
      for (const p of se.points) {
        const r = s('rect', { class: 'fc-barre', x: (X(p[0]) - larg / 2).toFixed(1), y: Y(p[1]).toFixed(1), width: larg.toFixed(1), height: Math.max(0, Y(0) - Y(p[1])).toFixed(1) });
        r.style.fill = se.couleur; svg.append(r);
      }
      return;
    }
    /* (lot 138) une courbe s'INTERROMPT là où les mesures manquent (au-delà de trois fois son pas habituel, 20 min au moins) :
       le processeur, mesuré par intervalles, tirait des traits droits de plusieurs heures */
    const seuil = coupes[i], morceaux = [[]];
    se.points.forEach((p, k) => { if (k && p[0] - se.points[k - 1][0] > seuil) morceaux.push([]); morceaux[morceaux.length - 1].push(p); });
    const id = 'fcg' + (courbeFiche.n = (courbeFiche.n || 0) + 1);
    const gr = s('linearGradient', { id, x1: 0, x2: 0, y1: 0, y2: 1 });
    const a = s('stop', { offset: '0', 'stop-opacity': croise ? '.24' : '.28' }), b = s('stop', { offset: '1', 'stop-opacity': '0' });
    a.style.stopColor = se.couleur; b.style.stopColor = se.couleur; gr.append(a, b); defs.append(gr);
    for (const mc of morceaux) {
      const pts = mc.map(p => X(p[0]).toFixed(1) + ',' + Y(p[1]).toFixed(1));
      const dessous = mc.slice().reverse().map(p => X(p[0]).toFixed(1) + ',' + Y(dessousDe(i, p[0], p[1])).toFixed(1));
      aires.push(s('path', { class: 'fc-aire', d: 'M' + pts.join(' L') + ' L' + dessous.join(' L') + ' Z', fill: 'url(#' + id + ')' }));
      // un point isolé se voit quand même : un trait de 1 px de long, aux bouts arrondis
      const pl = s('polyline', { class: 'fc-trace' + (i ? ' fc-trace-2' : ''), points: pts.length > 1 ? pts.join(' ') : pts[0] + ' ' + (X(mc[0][0]) + 1).toFixed(1) + ',' + Y(mc[0][1]).toFixed(1) });
      pl.style.stroke = se.couleur; traits.push(pl);
    }
  });
  for (const e of aires) svg.append(e);
  for (const e of traits) svg.append(e);
  const repere = s('line', { class: 'fc-repere', y1: haut, y2: H - bas, visibility: 'hidden' }); svg.append(repere);
  plan.append(svg);
  const fmtT = (t) => new Date(t * 1000).toLocaleString('fr-FR', o.jours > 2 ? { day: '2-digit', month: '2-digit' } : { hour: '2-digit', minute: '2-digit' });
  // (lot 138) sous le tracé, les repères de temps à leur place (ceux trop près d'un bord sont tus : ils seraient coupés)
  const axeX = elt('div', 'fc-axe-x');
  for (const [t, lib] of reperesT) { const x = (t - t0) / (t1 - t0) * 100; if (x < 4 || x > 96) continue; const sp = elt('span', null, lib); sp.style.left = x + '%'; axeX.append(sp); }
  if (!reperesT.length) { const a = elt('span', null, fmtT(t0)); a.style.left = '0'; a.style.transform = 'none'; const b = elt('span', null, fmtT(t1)); b.style.left = 'auto'; b.style.right = '0'; b.style.transform = 'none'; axeX.append(a, b); }
  const bulle = elt('div', 'fc-bulle'); bulle.hidden = true; plan.append(bulle);
  box.append(plan, axeX);
  svg.addEventListener('mousemove', (ev) => {
    const r = svg.getBoundingClientRect(), x = (ev.clientX - r.left) / r.width * W;
    const t = t0 + x / W * (t1 - t0);
    const lignes = [];
    for (const se of o.series) { let best = null; for (const p of se.points) if (!best || Math.abs(p[0] - t) < Math.abs(best[0] - t)) best = p; if (best) lignes.push([se, best]); }
    if (!lignes.length) return;
    if (o.frise) {
      // (lot 143) la frise : à cet instant, depuis quand elle tournait, et quand elle avait démarré
      repere.setAttribute('x1', x); repere.setAttribute('x2', x); repere.setAttribute('visibility', 'visible');
      const r = o.frise.find(m => t >= Math.max(t0, m.boot) - 60 && t <= m.fin + 60);
      const quand = (u) => new Date(u * 1000).toLocaleString('fr-FR', { weekday: 'short', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
      const jj = r ? (t - r.boot) / 86400 : 0;
      bulle.textContent = quand(t) + ' · ' + (r ? 'allumée depuis ' + (jj >= 1 ? String(Math.round(jj * 10) / 10).replace('.', ',') + ' j' : Math.max(1, Math.round(jj * 24)) + ' h') + ' (démarrée ' + quand(r.boot) + ')' : 'pas de mesure');
      bulle.hidden = false; bulle.style.left = (x / W * 100) + '%';
      return;
    }
    const tt = lignes[0][1][0];
    repere.setAttribute('x1', X(tt)); repere.setAttribute('x2', X(tt)); repere.setAttribute('visibility', 'visible');
    if (o.pas) {
      // (lot 140) une barre : son heure ou son jour, et sa valeur
      const d = new Date((tt - o.pas / 2) * 1000), h = d.getHours();
      bulle.textContent = (o.pas < 86400 ? d.toLocaleDateString('fr-FR', { weekday: 'short', day: '2-digit' }) + ', ' + h + ' h – ' + (h + 1) + ' h' : d.toLocaleDateString('fr-FR', { weekday: 'short', day: '2-digit', month: 'short' })) +
        ' · ' + lignes.map(([se, p]) => fmtV(p[1]) + (o.libBulle || '')).join(' · ');
    }
    else bulle.textContent = new Date(tt * 1000).toLocaleString('fr-FR', { weekday: 'short', day: '2-digit', hour: '2-digit', minute: '2-digit' }) + ' · ' + lignes.map(([se, p]) => se.nom + ' ' + fmtV(p[1])).join(' · ');
    bulle.hidden = false; bulle.style.left = (X(tt) / W * 100) + '%';
  });
  svg.addEventListener('mouseleave', () => { bulle.hidden = true; repere.setAttribute('visibility', 'hidden'); });
  return box;
}

/* Évolution du parc sur l'accueil. Colonnes du serveur :
   0 t · 1 machines · 2 injoignables · 3 critiques · 4 alertes · 5 sans métriques · 6 surveillées
   Un chiffre du moment ne dit pas si la situation se dégrade : la pente, si. */
let periodeParc = 'jour';
let tendancesEnCours = false;
async function rendreTendances(periode) {
  const corps = $('#tendancesCorps'); if (!corps) return;
  const perHote = $('#tendancesPeriodes');
  if (perHote) { perHote.textContent = ''; perHote.append(selecteurPeriode(periode, (p) => { periodeParc = p; rendreTendances(p); })); }
  if (tendancesEnCours) return;
  tendancesEnCours = true;
  try {
    const pts = await lireHistorique('parc=1&periode=' + periode);
    corps.textContent = '';
    if (pts.length < 2) {
      const v = document.createElement('p'); v.className = 'sd-attente';
      v.textContent = 'L’historique du parc se constitue — un point toutes les 5 minutes. Revenez dans un moment.';
      corps.append(v);
      if ($('#tendancesInfo')) $('#tendancesInfo').textContent = '';
      return;
    }
    const serie = (col) => pts.map(p => ({ t: +p[0], v: (p[col] === '' || p[col] == null) ? null : +p[col] }));
    corps.append(tracerCourbe(serie(2), { titre: 'Machines injoignables', unite: '', periode }));
    corps.append(tracerCourbe(serie(4), { titre: 'Alertes en attente', unite: '', periode }));
    corps.append(tracerCourbe(serie(5), { titre: 'Machines sans métriques', unite: '', periode }));
    corps.append(tracerCourbe(serie(1), { titre: 'Machines découvertes', unite: '', periode }));
    if ($('#tendancesInfo')) $('#tendancesInfo').textContent = pts.length + ' points';
  } finally { tendancesEnCours = false; }
}

/* ---- détail d'une machine ---- */
let hoteCourant = null;
/* Catégories proposées au classement manuel (l'ordre est celui du menu). */
const CATEGORIES = [
  'Serveur Windows', 'Serveur Linux', 'Poste Windows', 'Equipement reseau', 'Imprimante', 'Telephone IP',
  'NAS / stockage', 'Onduleur', 'Borne Wi-Fi', 'Base de donnees', 'Routeur', 'Pare-feu', 'Hyperviseur', 'Controleur de domaine', 'Serveur web',
  'Interface de gestion', 'Automate GTC', 'Affichage dynamique', 'Alarme', 'Appel malade', 'Camera', 'Televiseur', 'Serveur telephonie', 'Terminal de paiement', 'Passerelle LoRaWAN', 'Equipement metier', 'Hote Linux / SSH', 'Hote'
];
/* (lot 167, 27/11) Les alertes d'une machine (par son adresse), d'après le dernier état reçu : un index refait seulement
   quand l'état change — la liste des machines le consulte pour chaque ligne dessinée. */
let alIpSource = null, alIpIndex = new Map();
function alertesDeMachine(ip) {
  const src = (dernierEtat && dernierEtat.alertes) || null;
  if (src !== alIpSource) {
    alIpSource = src; alIpIndex = new Map();
    for (const a of src || []) { if (!a || !a.cible) continue; let l = alIpIndex.get(a.cible); if (!l) alIpIndex.set(a.cible, l = []); l.push(a); }
  }
  return alIpIndex.get(ip) || [];
}
/* (lot 167, sa demande : « quand on passe la souris qu'il dise pourquoi, là on ne sait pas ce qu'a le serveur ») La bulle
   de la pastille d'état, dans les listes de machines : l'état (répond ou non, depuis quand), puis ses alertes vives —
   la panne d'abord, les critiques ensuite — en problème court (problemeCourt : la consigne est dans la fiche). Une seule
   bulle pour toute la page, posée au-dessus de tout (position fixe), qui ne prend jamais la souris. */
let bulleEtatEl = null, bulleEtatMinuteur = 0, bulleEtatCible = null;
function installerBulleEtat() {
  if (installerBulleEtat.fait) return;
  installerBulleEtat.fait = true;
  document.addEventListener('mouseover', (e) => {
    const td = e.target && e.target.closest ? e.target.closest('td.m-etat-td') : null;
    if (td === bulleEtatCible) return;
    cacherBulleEtat();
    if (!td || !td._bulle) return;
    bulleEtatCible = td;
    bulleEtatMinuteur = setTimeout(() => montrerBulleEtat(td), 200);
  });
  document.addEventListener('scroll', cacherBulleEtat, true);
  document.addEventListener('mousedown', cacherBulleEtat, true);
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') cacherBulleEtat(); });
  window.addEventListener('blur', cacherBulleEtat);
}
function cacherBulleEtat() {
  clearTimeout(bulleEtatMinuteur); bulleEtatMinuteur = 0; bulleEtatCible = null;
  if (bulleEtatEl) bulleEtatEl.hidden = true;
}
function quandBulle(iso) {
  const d = new Date(iso); if (isNaN(d)) return '';
  const h = d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
  if (d.toDateString() === new Date().toDateString()) return h;
  const hier = new Date(); hier.setDate(hier.getDate() - 1);
  return d.toDateString() === hier.toDateString() ? 'hier ' + h : 'le ' + d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) + ' à ' + h;
}
function montrerBulleEtat(td) {
  if (!td.isConnected || !td._bulle) return;
  const { m, et, grav } = td._bulle;
  if (!bulleEtatEl) { bulleEtatEl = elt('div', 'bulle-etat'); bulleEtatEl.setAttribute('role', 'tooltip'); bulleEtatEl.hidden = true; document.body.append(bulleEtatEl); }
  const b = bulleEtatEl; b.textContent = '';
  const toutes = alertesDeMachine(m.ip);
  const vives = toutes.filter(a => !a.acquitte && !a.silence);
  const prises = toutes.filter(a => a.acquitte || a.silence);
  const rang = (a) => (a.type === 'injoignable' ? 0 : (a.gravite === 'critique' ? 1 : 2));
  vives.sort((a, c) => rang(a) - rang(c) || String(c.depuis || '').localeCompare(String(a.depuis || '')));
  const alInj = vives.find(a => a.type === 'injoignable') || (et === 'pris' ? prises.find(a => a.type === 'injoignable') : null);
  // l'en-tête : l'état, puis répond / ne répond plus
  const tete = elt('div', 'be-tete');
  const lib = ({ critique: 'Critique', alerte: 'En alerte', injoignable: 'Injoignable', pris: 'Injoignable — prise en charge' })[et] || '';
  let detail = '';
  if (et === 'injoignable' || et === 'pris') {
    const depuis = (alInj && alInj.depuis) || m.dernierVu;
    if (depuis) {
      const age = (Date.now() - Date.parse(depuis)) / 1000;
      detail = 'ne répond plus depuis ' + quandBulle(depuis) + (age >= 60 ? ' (' + dureeCourte(age) + ')' : '');
    } else detail = 'ne répond plus';
  } else {
    detail = m.etat === 'ok' ? 'répond' + (m.ms > 0 ? ' (' + m.ms + ' ms)' : (m.ms === 0 ? ' (< 1 ms)' : '')) : (m.etat === 'injoignable' ? 'ne répond pas' : '');
    if (vives.length) detail += (detail ? ' · ' : '') + vives.length + ' alerte' + (vives.length > 1 ? 's' : '');
  }
  tete.append(pastilleEtat(et, grav), elt('strong', null, lib));
  if (detail) tete.append(elt('span', null, '· ' + detail));
  b.append(tete);
  // les alertes : 4 au plus ; une alerte d'un conteneur (ou d'une autre partie de la machine) dit de qui elle parle
  const nomM = String(m.nom || ''), nomC = typeof nomCourt === 'function' ? nomCourt(m) : nomM;
  const montrer = et === 'pris' ? prises : vives;
  const ul = elt('ul', 'be-liste');
  for (const a of montrer.slice(0, 4)) {
    const li = elt('li');
    li.dataset.niveau = et === 'pris' ? 'pris' : (a.gravite === 'critique' ? 'critique' : 'alerte');
    const qui = String(a.cibleNom || '');
    if (qui && qui !== nomM && qui !== nomC && qui !== m.ip) li.append(elt('b', null, qui), document.createTextNode(' — '));
    li.append(document.createTextNode(problemeCourt(a.raison) || a.type || 'alerte'));
    if (et === 'pris' && a.acquitte) li.append(document.createTextNode(' — prise en charge' + (a.acquitte.par ? ' par ' + a.acquitte.par : '') + (a.acquitte.note ? ' : ' + a.acquitte.note : '')));
    else if (et === 'pris' && a.silence) li.append(document.createTextNode(' — en silence'));
    ul.append(li);
  }
  if (!montrer.length) { const li = elt('li', null, et === 'injoignable' ? 'Phare la surveille : l’alerte s’ouvre si elle ne répond toujours pas d’ici quelques minutes.' : 'Le détail est dans la fiche.'); li.dataset.niveau = grav || et; ul.append(li); }
  b.append(ul);
  // le pied : le reste, la dernière réponse, et où lire la marche à suivre
  const pied = [];
  if (montrer.length > 4) pied.push('et ' + (montrer.length - 4) + ' autre' + (montrer.length - 4 > 1 ? 's' : ''));
  if (et !== 'pris' && prises.length) pied.push(prises.length + ' prise' + (prises.length > 1 ? 's' : '') + ' en charge');
  if ((et === 'injoignable' || et === 'pris') && m.dernierVu) pied.push('dernière réponse : ' + dateHeure(m.dernierVu));
  if (m.surveille && (et === 'injoignable' || et === 'pris')) pied.push('surveillée en continu');
  pied.push('clic : la fiche' + (montrer.some(a => consigneDe(a.raison)) ? ', avec la marche à suivre' : ''));
  b.append(elt('div', 'be-pied', pied.join(' · ')));
  // la place : sous la pastille, au-dessus si la fenêtre manque de hauteur ; jamais hors de l'écran
  b.classList.remove('en-haut'); b.style.left = '0px'; b.style.top = '0px'; b.hidden = false;
  const p = (td.querySelector('.pastille') || td).getBoundingClientRect();
  const lw = b.offsetWidth, lh = b.offsetHeight;
  const gauche = Math.max(8, Math.min(p.left - 12, window.innerWidth - lw - 8));
  let haut = p.bottom + 9;
  if (haut + lh > window.innerHeight - 8 && p.top - lh - 9 > 8) { haut = p.top - lh - 9; b.classList.add('en-haut'); }
  b.style.left = Math.round(gauche) + 'px'; b.style.top = Math.round(haut) + 'px';
  b.style.setProperty('--pointe', Math.round(p.left + p.width / 2 - gauche) + 'px');
}
function pastilleEtat(et, grav) { const p = document.createElement('span'); p.className = 'pastille'; p.dataset.etat = et; if (grav) p.dataset.grav = grav; p.textContent = et === 'eteint' ? '' : (GLYPHE[et] || '?'); return p; }
/* (lot 119, 26/11, sa demande : « quand on clique sur une machine, la vue détaillée sur une nouvelle page, comme dans la
   nouvelle interface ») La fiche d'une machine est une PAGE : retour à la vue d'où l'on vient, titre, état et étiquettes,
   barre d'actions, puis ses cartes sur deux colonnes — à droite son état, ses alertes, ses incidents et ses réglages ; à
   gauche ce qu'elle est et ce qu'elle mesure. L'adresse « #machine/<ip> » la rouvre (F5, précédent du navigateur). Le
   tiroir de droite reste celui des sites. Avant : un tiroir de 780 px (880 pour un switch), 1,5 à 3,7 écrans de haut. */
function ouvrirHote(m, o = {}) {
  const ficheEl = $('#vueFiche');
  const dejaOuverte = !!ficheEl && !ficheEl.hidden;
  if (!dejaOuverte) ficheRetourVers = (!$('#vuePlan').hidden) ? 'plan' : vueAppelante();
  if (!$('#siteDetail').hidden) fermerSite();
  const autre = !dejaOuverte || !hoteCourant || hoteCourant.ip !== m.ip;
  hoteCourant = m; siteCourant = null;
  if (!o.sansHistorique) {
    const h = '#machine/' + encodeURIComponent(m.ip);
    try { if (location.hash !== h) history.pushState({ fiche: m.ip }, '', h); } catch (e) { /* tant pis */ }
  }
  basculerVue('fiche');
  hoteCourant = m;
  if (autre) { rendreHoteDetail.ip = null; window.scrollTo(0, 0); }   // une fiche qu'on ouvre repart d'en haut, sans brouillon
  rendreHoteDetail(m);
  if (autre) { const t = $('#fpNom'); if (t) t.focus({ preventScroll: true }); }
}
window.ouvrirHote = ouvrirHote;
// revenir à la vue d'où l'on vient : le précédent du navigateur, quand c'est lui qui a ouvert la fiche
function fermerFiche() {
  if (history.state && history.state.fiche) history.back();
  else basculerVue(ficheRetourVers);
}
window.fermerFiche = fermerFiche;
if ($('#fpRetour')) $('#fpRetour').onclick = fermerFiche;
window.addEventListener('popstate', (ev) => {
  const ip = ev.state && ev.state.fiche;
  if (ip) ouvrirMachineIp(ip, { sansHistorique: true });
  else if ($('#vueFiche') && !$('#vueFiche').hidden) basculerVue(ficheRetourVers);
});
// l'état en toutes lettres, pour l'en-tête (le même raisonnement que la ligne d'état de la fiche)
function etatDeFiche(m) {
  const parUnifi = m.etatSource === 'unifi' && !!m.unifi && m.etat === 'injoignable' && !m.horsService;
  const vivantU = parUnifi && ((+m.unifi.derriere || 0) > 0 || !!m.unifi.repondEncore);
  const et = (m.etat === 'ok') ? 'ok' : (m.etat === 'injoignable' ? (m.horsService ? 'eteint' : (vivantU ? 'alerte' : 'critique')) : 'inconnu');
  const lib = et === 'ok' ? 'En ligne' : (parUnifi ? 'Déconnectée du contrôleur' : (et === 'critique' ? 'Injoignable' : (et === 'eteint' ? 'Éteinte, hors service' : 'État inconnu')));
  return { et, lib };
}
const estImportant = (m) => m.important === true || (m.important !== false && !!(m.importance || ''));
// d'où le bâtiment se rouvre (« ← … » du plan) quand on y va depuis la fiche
const retourDeFiche = () => (ficheRetourVers === 'plan' ? planRetourVers : ficheRetourVers);
// l'en-tête de la page : retour, nom, catégorie · adresse · site, étiquettes, actions
function poserTeteFiche(m) {
  if (!$('#vueFiche')) return;
  const nom = nomCourt(m);
  $('#fpNom').textContent = nom; $('#fpFilNom').textContent = nom;
  $('#fpRetour').textContent = LIBELLE_RETOUR[ficheRetourVers] || 'Machines';   // (lot 120 : « Machines › nom », comme la nouvelle interface)
  $('#fpRetour').title = 'Revenir à ' + (LIBELLE_RETOUR[ficheRetourVers] || 'la liste des machines');
  const ic = $('#fpIcone'); ic.textContent = '';
  const fam = familleDe(m.type); ic.style.setProperty('--fam', 'var(--fam-' + fam + ')'); ic.append(picto(fam));
  const sous = $('#fpSous'); sous.textContent = '';
  sous.append(document.createTextNode(beau(m.type || 'Hôte') + ' · '));
  const ip = elt('span', 'mono'); ip.textContent = m.ip; sous.append(ip);
  if (m.nom && nomCourt(m) !== m.nom) { const nc = elt('span', 'fp-complet'); nc.textContent = ' · ' + m.nom; sous.append(nc); }
  if (m.site) {
    sous.append(document.createTextNode(' · '));
    if (siteDeMachine(m)) {
      const b = elt('button', 'lien-txt'); b.type = 'button'; b.textContent = m.site;
      b.title = 'Ouvrir le plan du site ; cette machine y est mise en évidence';
      b.onclick = () => voirBatiment(m, retourDeFiche());
      sous.append(b);
    } else sous.append(document.createTextNode(m.site));
  }
  const pu = $('#fpPuces'); pu.textContent = '';
  const puce = (t, n) => { const s = elt('span', 'fp-puce'); if (n) s.dataset.niveau = n; s.textContent = t; pu.append(s); };
  const e = etatDeFiche(m);
  puce(e.lib, e.et === 'eteint' || e.et === 'inconnu' ? '' : e.et);
  if (m.surveille) puce('Surveillée', 'info');
  if (m.epingle) puce('Épinglée', 'info');
  if (m.type === 'Equipement reseau' && estImportant(m)) puce('Important', 'info');
  // (lot 192, « une petite icône sur sa fiche pour dire que c'est lui qui est relié au routeur ») le switch où est branché
  // le routeur du site : son lien vers l'extérieur passe par là
  if (m.portsResume && m.portsResume.routeurPort) {
    const nP = String(m.portsResume.routeurPort), rp = elt('span', 'fp-puce fp-puce-routeur'); rp.dataset.niveau = 'info';
    rp.append(picto('routeurs', 'fp-puce-ic'), document.createTextNode('Relié au routeur · ' + (/^\d+$/.test(nP) ? 'port ' + nP : nP)));
    rp.title = 'Le routeur du site est branché sur ce switch (' + (/^\d+$/.test(nP) ? 'port ' + nP : nP) + ') : le lien du site vers l’extérieur passe par lui'
      + (m.portsResume.routeurLienMbps ? ' — ' + debit(m.portsResume.routeurLienMbps * 1000) : '');
    pu.append(rp);
  }
  if (m.silenceJusqua && Date.parse(m.silenceJusqua) > Date.now()) puce('En silence jusqu’à ' + new Date(m.silenceJusqua).toLocaleString('fr-FR', { weekday: 'short', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }), 'alerte');
  actionsFiche(m);
}
// une commande qui vit dans les réglages de la fiche : on y descend, le champ prend la main, la carte s'éclaire
function allerAuChamp(id) {
  const c = $('#' + id); if (!c) return;
  c.scrollIntoView({ block: 'center', behavior: 'smooth' });
  c.focus({ preventScroll: true });
  const carte = c.closest('.sd-sec');
  if (carte) { carte.classList.remove('fp-repere'); void carte.offsetWidth; carte.classList.add('fp-repere'); setTimeout(() => carte.classList.remove('fp-repere'), 1700); }
}
// après une bascule de la barre, la fiche se redessine (les horaires ne s'offrent qu'à une machine surveillée)
function redessinerFiche(m) { if (hoteCourant && hoteCourant.ip === m.ip) { empreintes['hoteDetail'] = null; rendreHoteDetail(m); } }
function surveillerFiche(m, on) {
  envoyerCommande({ type: 'surveiller', ip: m.ip, on }); retoucher(m, { surveille: on, surveilleManuel: true }); apresActionLocale(); redessinerFiche(m);
}
function epinglerFiche(m, on) {
  envoyerCommande({ type: 'epingler', ip: m.ip, on });
  retoucher(m, on ? { epingle: true, surveille: true, surveilleManuel: true } : { epingle: false });
  // le suivi rapproché de l'accueil suit tout de suite, sans attendre le serveur
  if (on) { epinglesRetires.delete(m.ip); epinglesAjoutes.set(m.ip, { m, le: Date.now() }); }
  else { epinglesAjoutes.delete(m.ip); epinglesRetires.add(m.ip); }
  if (dernierEtat) { empreintes['epingles'] = null; rendreEpingles(dernierEtat.epingles, dernierEtat.alertes); }
  apresActionLocale(); redessinerFiche(m);
}

/* (lots 260 et 267, « pouvoir choisir ce qui nous met une pop-up télé ») le bouton « Pop-up télé » ouvre une liste de cases, propre
   à la machine (tele.js, popupListe) : ne répond plus, tel disque, une boucle… La règle de la télé vaut d'office ; une case la
   change pour CETTE machine, et revenir au même avis que la règle efface le choix. Sans surveillance, pas d'alerte, donc pas de
   fenêtre : cocher met la machine sous surveillance. */
let popupOuvert = '';   // l'adresse de la machine dont la liste est ouverte
const popupListeDe = (m) => (window.PhareTele && window.PhareTele.popupListe ? window.PhareTele.popupListe(m, dernierEtat || {}) : []);
function popupTeleFiche(m, x, on) {
  // (lot 265) sur un switch, sa panne : ce que faisait le bouton « Important » (l'alerte reste rouge même s'il va et vient)
  if (x.cle === 'panne' && on && m.type === 'Equipement reseau' && m.important !== true) { envoyerCommande({ type: 'important', ip: m.ip, on: true }); retoucher(m, { important: true }); }
  const auto = !!(popupListeDe(m).find(y => y.cle === x.cle) || x).auto === on;
  envoyerCommande({ type: 'popup-tele', ip: m.ip, cle: x.cle, on, auto });
  const ch = Object.assign({}, typeof m.popupTele === 'boolean' ? { panne: m.popupTele } : m.popupTele);
  if (auto) delete ch[x.cle]; else ch[x.cle] = on;
  retoucher(m, Object.assign({ popupTele: Object.keys(ch).length ? ch : undefined }, on && !m.surveille ? { surveille: true, surveilleManuel: true } : {}));
  apresActionLocale(); redessinerFiche(m);
}
function panneauPopup(m, liste) {
  const p = elt('div', 'fp-popup'); p.id = 'fpPopup'; p.setAttribute('role', 'group'); p.setAttribute('aria-label', 'Ce qui ouvre une fenêtre sur la télé');
  p.append(elt('p', 'fp-popup-t', 'Ouvrir une fenêtre sur la télé quand…'));
  const g = elt('div', 'fp-popup-g');
  for (const x of liste) {
    const l = elt('label', 'fp-popup-l'), c = elt('input'); c.type = 'checkbox'; c.checked = !!m.surveille && x.actif; c.dataset.cle = x.cle;
    c.onchange = () => popupTeleFiche(m, x, c.checked);
    l.append(c, elt('span', null, x.lib)); g.append(l);
  }
  p.append(g, elt('p', 'fp-popup-s', (m.surveille ? '' : 'Cocher une case met aussi la machine sous surveillance. ') + 'La panne, les boucles et les services s’affichent en grand (la panne et les boucles avec le plan), le reste dans un coin de l’écran.'));
  return p;
}
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && popupOuvert && hoteCourant && hoteCourant.ip === popupOuvert) { popupOuvert = ''; redessinerFiche(hoteCourant); } });
// la barre d'actions, comme dans la nouvelle interface ; chaque bouton dit ce qu'il fait au survol
function actionsFiche(m) {
  const bar = $('#fpActions'); if (!bar) return;
  const caseVue = bar.contains(document.activeElement) && document.activeElement.dataset.cle;   // (lot 267) la case qu'on vient de cocher garde le clavier
  bar.textContent = '';
  const btn = (pic, lib, f, o = {}) => {
    const b = elt('button', 'fp-btn'); b.type = 'button';
    b.append(picto(pic), document.createTextNode(lib));
    if (o.presse != null) b.setAttribute('aria-pressed', String(!!o.presse));
    if (o.titre) b.title = o.titre;
    b.onclick = f; bar.append(b); return b;
  };
  const mesAl = ((dernierEtat && dernierEtat.alertes) || []).filter(a => a.cible === m.ip && !a.acquitte);
  const aPrendre = mesAl.slice().sort((a, b) => (b.gravite === 'critique') - (a.gravite === 'critique'))[0];
  if (aPrendre) bar.append(boutonPrendreEnCharge(aPrendre));
  if (m.silenceJusqua && Date.parse(m.silenceJusqua) > Date.now()) btn('silence', 'Lever le silence', () => { const b = $('#sdSilenceLever'); if (b) b.click(); });
  else btn('silence', 'Silence', () => allerAuChamp('sdSilence'), { titre: 'Une durée et un motif : plus d’alerte pendant une intervention' });
  btn('oeil', 'Surveiller', () => surveillerFiche(m, !m.surveille), { presse: !!m.surveille, titre: 'Ping toutes les 30 s, alerte si elle ne répond plus' });
  btn('etoile', 'Épingler', () => epinglerFiche(m, !m.epingle), { presse: !!m.epingle, titre: 'Suivi rapproché sur la page d’accueil ; épinglée, elle est aussi surveillée' });
  const listePop = popupListeDe(m), nPop = m.surveille ? listePop.filter(x => x.actif).length : 0, popOuvert = popupOuvert === m.ip;
  const bPop = btn('ecran', 'Pop-up télé' + (nPop ? ' · ' + nPop : ''), () => { popupOuvert = popOuvert ? '' : m.ip; redessinerFiche(m); }, { presse: nPop > 0, titre: 'Choisir ce qui ouvre une fenêtre sur la télé pour cette machine' });
  bPop.setAttribute('aria-expanded', String(popOuvert)); bPop.setAttribute('aria-controls', 'fpPopup');
  btn('crayon', 'Renommer', () => allerAuChamp('sdNomManuel'), { titre: 'Donner un nom à cette machine' });
  btn('etiquette', 'Classer', () => allerAuChamp('sdCategorie'), { titre: 'Choisir sa catégorie à la main' });
  if (siteDeMachine(m)) btn('immeuble', 'Voir le bâtiment', () => voirBatiment(m, retourDeFiche()), { titre: 'Ouvrir le plan du site ; cette machine y est mise en évidence' });
  const ob = boutonOublier(m.ip, m.nom || m.ip, () => { fermerFiche(); rendreMachines(); empreintes['epingles'] = null; }, true);
  ob.classList.add('fp-oublier'); bar.append(ob);
  if (popOuvert) bar.append(panneauPopup(m, listePop));   // (lot 267)
  if (caseVue) { const c = [...bar.querySelectorAll('.fp-popup input')].find(x => x.dataset.cle === caseVue); if (c) c.focus(); }
}
// (lot 119) la page sur deux colonnes : à droite l'état et ses alertes, les incidents, les réglages ; à gauche le reste
function organiserFiche(corps) {
  // (lot 120) comme la fiche de la nouvelle interface : à droite l'état, le réseau, les alertes, les incidents (puis les
  // réglages) ; à gauche l'identité, les mesures, puis tout ce que Phare lit d'elle
  const enfants = [...corps.children];
  const principal = elt('div', 'fp-principal'), cote = elt('div', 'fp-cote');
  const ORDRE_COTE = ['sd-sec-etat', 'sd-reseau', 'sd-alertes', 'sd-incidents', 'sd-gerer'];
  const aDroite = (e) => ORDRE_COTE.findIndex(c => e.classList.contains(c));
  for (const e of enfants.filter(x => aDroite(x) >= 0).sort((x, y) => aDroite(x) - aDroite(y))) cote.append(e);
  const gauche = enfants.filter(x => aDroite(x) < 0);
  const rang = (e) => (e.classList.contains('sd-ident') ? 0 : (e.classList.contains('sd-histo') ? 1 : 2));
  for (const e of gauche.map((x, i) => [x, i]).sort((a, b) => (rang(a[0]) - rang(b[0])) || (a[1] - b[1])).map(x => x[0])) principal.append(e);
  corps.append(principal, cote);
}
// (lot 119) ses incidents des 14 derniers jours (comme la fiche de la nouvelle interface), lus une fois toutes les 5 min
const incidentsFiche = new Map();   // ip -> { t, l, p }
const LIB_INCIDENT = { injoignable: 'Injoignable', instable: 'Liaison qui bascule', metriques: 'Métriques perdues', ram: 'Mémoire saturée', cpu: 'Processeur saturé', 'non-vu': 'Plus vue', 'hors-support': 'Hors support', certificat: 'Certificat', poe: 'PoE', 'page-web': 'Page web injoignable' };
function libelleIncident(i) {
  if (i.raison) return problemeCourt(i.raison);   // (lot 153) le problème, sans sa consigne
  const t = String(i.type || '');
  if (LIB_INCIDENT[t]) return LIB_INCIDENT[t];
  if (/^disque-prevision$/.test(t)) return 'Disque bientôt plein';
  if (/^disque-/.test(t)) return 'Disque ' + t.slice(7) + ' presque plein';
  if (/^service-/.test(t)) return 'Service arrêté : ' + t.slice(8);
  if (/^lien-/.test(t)) return 'Liaison dégradée';
  if (/^port-(boucle|stp|double|anneau)-/.test(t)) return 'Boucle sur le réseau';
  if (/^port-/.test(t)) return 'Port ' + t.slice(5) + ' hors service';
  if (/^infra-/.test(t)) return 'Contrôle en défaut';
  return t || 'incident';
}
function carteIncidentsFiche(m) {
  const s = carteFiche('Incidents des 14 derniers jours'); s.classList.add('sd-incidents');
  const poser = (l, erreur) => {
    for (const x of [...s.children]) if (x.tagName !== 'H3') x.remove();
    if (erreur) { const p = elt('p', 'sd-attente'); p.textContent = 'Historique indisponible pour le moment.'; s.append(p); return; }
    if (l == null) { const p = elt('p', 'sd-attente'); p.textContent = 'Lecture de l’historique…'; s.append(p); return; }
    if (!l.length) { const p = elt('p', 'sd-attente'); p.textContent = 'Aucun incident depuis 14 jours.'; s.append(p); return; }
    const ol = elt('ol', 'fp-incidents');
    for (const i of l.slice().sort((a, b) => Date.parse(b.debut || 0) - Date.parse(a.debut || 0)).slice(0, 10)) {
      const enCours = !i.fin, sec = ((i.fin ? Date.parse(i.fin) : Date.now()) - Date.parse(i.debut)) / 1000;
      const li = elt('li'); li.dataset.niveau = enCours ? (i.gravite === 'critique' ? 'critique' : 'alerte') : 'ok';
      const q = elt('time'); q.textContent = new Date(i.debut).toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' });
      q.dateTime = String(i.debut || ''); q.title = new Date(i.debut).toLocaleString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit' });
      const t = elt('span'); t.textContent = libelleIncident(i) + ' — ' + (enCours ? 'en cours' : (isNaN(sec) ? '' : dureeCourte(Math.max(60, sec))));
      li.append(q, elt('i'), t); ol.append(li);
    }
    s.append(ol);
    if (l.length > 10) { const p = elt('p', 'sd-pied'); p.textContent = 'Les 10 plus récents sur ' + l.length + '.'; s.append(p); }
  };
  const c = incidentsFiche.get(m.ip);
  if (c && c.l && Date.now() - c.t < 300000) poser(c.l);
  else {
    poser(null);
    let p = c && c.p && Date.now() - c.t < 300000 ? c.p : null;
    if (!p) {
      p = fetch('/api/incidents?jours=14&ip=' + encodeURIComponent(m.ip), { credentials: 'same-origin', cache: 'no-store' })
        .then(r => (r.ok ? r.json() : Promise.reject(new Error(String(r.status)))))
        .then(j => { const l = (j && j.incidents) || []; incidentsFiche.set(m.ip, { t: Date.now(), l, p: null }); return l; });
      incidentsFiche.set(m.ip, { t: Date.now(), l: null, p });
    }
    p.then(l => { if (s.isConnected) poser(l); }).catch(() => { incidentsFiche.delete(m.ip); if (s.isConnected) poser(null, true); });
  }
  return s;
}
/* Ce que l'exploitant est en train de saisir dans la fiche. La fiche est
   redessinée quand la machine change (état, mesures…) : sans ce relevé, un
   motif de silence à moitié tapé disparaissait sous les doigts. */
const CHAMPS_BROUILLON = ['sdNomManuel', 'sdSilence', 'sdSilenceMotif', 'sdPageWeb'];
let nomEnregistre = null;   // (lot 167) { ip, t } : « Enregistré ✓ » sur le bouton du nom, même si la fiche se redessine
// (lot 167) ce qui fait défiler la fiche : depuis le lot 119 c'est la PAGE (le #fpCorps ne défile plus) — le défilement
// gardé au redessin visait le mauvais élément
function defilantDe(el) {
  for (let x = el.parentElement; x && x !== document.body && x !== document.documentElement; x = x.parentElement) {
    const s = getComputedStyle(x);
    if (/(auto|scroll)/.test(s.overflowY) && x.scrollHeight > x.clientHeight + 1) return x;
  }
  return document.scrollingElement || document.documentElement;
}
function lireBrouillonFiche(corps) {
  const b = { valeurs: {}, focus: null, sel: null };
  for (const id of CHAMPS_BROUILLON) {
    const el = corps.querySelector('#' + id);
    if (el && el.value !== (el.dataset.initial || '')) b.valeurs[id] = el.value;
  }
  const a = document.activeElement;
  if (a && corps.contains(a) && a.id) {
    b.focus = a.id;
    try { if (typeof a.selectionStart === 'number') b.sel = [a.selectionStart, a.selectionEnd]; } catch { /* champ sans sélection */ }
  }
  return b;
}
function restaurerBrouillonFiche(corps, b) {
  if (!b) return;
  for (const [id, v] of Object.entries(b.valeurs)) { const el = corps.querySelector('#' + id); if (el) el.value = v; }
  if (!b.focus) return;
  const el = corps.querySelector('#' + CSS.escape(b.focus));
  if (!el) return;
  el.focus({ preventScroll: true });
  if (b.sel && typeof el.setSelectionRange === 'function') { try { el.setSelectionRange(b.sel[0], b.sel[1]); } catch { /* type sans curseur */ } }
}
/* La fiche, refaite le 02/11/2026 : des cartes titrées plutôt qu'une longue
   colonne où tout se suivait sans respiration (« tout se marche dessus »).
   L'état et les alertes en tête, puis qui est la machine, ce qu'elle a, ce
   qu'elle mesure, son évolution, et les réglages groupés tout en bas. */
function carteFiche(titre, aside) {
  const s = document.createElement('section'); s.className = 'sd-sec';
  if (titre) {
    const h = document.createElement('h3');
    const t = document.createElement('span'); t.textContent = titre; h.append(t);
    if (aside) { const a = document.createElement('span'); a.className = 'sd-sec-aside'; a.append(aside); h.append(a); }
    s.append(h);
  }
  return s;
}
// une carte n'est posée que si on y a mis autre chose que son titre
function poserCarte(corps, s) { if ([...s.children].some(e => e.tagName !== 'H3')) corps.append(s); return s; }
function caseGrille(grille, libelle, valeur, opts = {}) {
  const d = document.createElement('div'); if (opts.large) d.className = 'sg-large';
  const l = document.createElement('span'); l.className = 'sg-l'; l.textContent = libelle;
  const v = document.createElement('span'); v.className = 'sg-v' + (opts.mono ? ' mono' : '');
  if (valeur instanceof Node) v.append(valeur); else v.textContent = valeur;
  if (opts.niveau) v.dataset.niveau = opts.niveau;
  d.append(l, v); grille.append(d); return d;
}
const dateHeure = (v) => { const d = new Date(v); return (!v || isNaN(d)) ? '—' : d.toLocaleDateString('fr-FR') + ' à ' + d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }); };
/* Jauge de la fiche : barre + valeur chiffrée, l'état écrit dans la pastille. */
function jaugeFiche(nom, pctRempli, niveau, legende) {
  const g = document.createElement('div'); g.className = 'mg'; g.dataset.niveau = niveau;
  g.append(pastilleEtat(niveau === 'critique' ? 'critique' : (niveau === 'alerte' ? 'alerte' : 'ok')));
  const c = document.createElement('div'); c.className = 'mg-corps';
  const te = document.createElement('div'); te.className = 'mg-tete';
  const n = document.createElement('span'); n.className = 'mg-nom'; n.textContent = nom;
  const val = document.createElement('span'); val.className = 'mg-val'; val.textContent = legende; te.append(n, val);
  const p = document.createElement('div'); p.className = 'mg-piste'; const b = document.createElement('div'); b.className = 'mg-jauge'; b.style.width = Math.max(0, Math.min(100, pctRempli)) + '%';
  p.append(b); c.append(te, p); g.append(c); return g;
}
function rendreHoteDetail(m) {
  const corps = $('#fpCorps');   // (lot 119 : la page de la fiche ; avant, le tiroir #sdCorps)
  // Même machine qu'à l'instant : on garde le défilement, la saisie en cours et
  // l'historique déjà tracé (le relire à chaque redessin faisait clignoter les
  // courbes et remonter la fiche d'un coup).
  const memeMachine = rendreHoteDetail.ip === m.ip && corps.childElementCount > 0;
  rendreHoteDetail.ip = m.ip;
  const brouillon = memeMachine ? lireBrouillonFiche(corps) : null;
  // (lot 167, « aucun décalage quand on fait des actions ») le redessin d'une même fiche ne bouge rien : la page garde sa
  // hauteur le temps de refaire les cartes (une mesure en cours de route ne la raccourcit pas, le navigateur n'a donc pas
  // à remonter), puis le défilement de la PAGE est remis tel quel
  clearTimeout(rendreHoteDetail.verrou);
  const sc = memeMachine ? defilantDe(corps) : null;
  const defil = sc ? sc.scrollTop : 0;
  if (memeMachine) corps.style.minHeight = corps.offsetHeight + 'px'; else corps.style.minHeight = '';
  const ancienHisto = memeMachine ? corps.querySelector('.sd-histo') : null;
  const hautHisto = ancienHisto ? ancienHisto.offsetHeight : 0;
  const ancienImpr = memeMachine ? corps.querySelector('.sd-impr') : null;   // (ADRIA, 16/12) impressions par personne
  corps.textContent = '';
  // une fiche qu'on ouvre se pose carte après carte ; un simple redessin, sans bouger
  clearTimeout(rendreHoteDetail.anim);
  corps.classList.toggle('sd-anime', !memeMachine);
  if (!memeMachine) rendreHoteDetail.anim = setTimeout(() => corps.classList.remove('sd-anime'), 900);

  // (lot 120, « je préfère l'aspect de la nouvelle interface ») les cartes comme dans sa fiche : à gauche l'identité (un
  // bandeau, puis des champs alignés), à droite l'état, le réseau, les alertes. L'état reste écrit en toutes lettres.
  // (hors de ses heures de service, éteinte comme prévu : gris, pas rouge — 05/11 ; un appareil UniFi « déconnecté du
  // contrôleur » qui fonctionne encore — des appareils derrière lui, son adresse qui répond — est dit, en orange — 10/11)
  const parUnifi = m.etatSource === 'unifi' && !!m.unifi && m.etat === 'injoignable' && !m.horsService;
  const nDer = parUnifi ? (+m.unifi.derriere || 0) : 0;
  const vivantU = parUnifi && (nDer > 0 || !!m.unifi.repondEncore);
  const et = (m.etat === 'ok') ? 'ok' : (m.etat === 'injoignable' ? (m.horsService ? 'eteint' : (vivantU ? 'alerte' : 'critique')) : 'inconnu');
  const texteEtat = et === 'ok' ? 'En ligne' + (m.ms >= 0 ? '' : (m.pingBloque ? ' · ne répond pas au ping, vue sur le port ' + m.pingBloque : ''))
    : (parUnifi ? 'Déconnecté du contrôleur UniFi' + (nDer ? ' · il fonctionne encore : ' + nDer + ' appareil' + (nDer > 1 ? 's' : '') + ' derrière lui répond' + (nDer > 1 ? 'ent' : '') : (m.unifi.repondEncore ? ' · son adresse répond encore' : ''))
      : (et === 'critique' ? 'Injoignable' : (et === 'eteint' ? 'Éteinte, hors de ses heures de service' : 'État inconnu')));
  const mesAl = ((dernierEtat && dernierEtat.alertes) || []).filter(a => a.cible === m.ip);
  poserTeteFiche(m);   // (lot 119) l'en-tête de la page : nom, état, étiquettes, actions
  const champs = () => elt('dl', 'fp-champs');
  const champ = (dl, k, v, o = {}) => {
    if (v == null || v === '') return;
    const dd = elt('dd', o.mono ? 'mono' : null);
    if (v instanceof Node) dd.append(v); else dd.textContent = v;
    if (o.niveau) dd.dataset.niveau = o.niveau;
    dl.append(elt('dt', null, k), dd);
  };
  const ageVu = m.dernierVu ? (Date.now() - Date.parse(m.dernierVu)) / 1000 : null;

  // --- l'état (à droite)
  const cEtat = carteFiche('État'); cEtat.classList.add('sd-sec-etat');
  const dE = champs();
  const ve = elt('span', 'fp-etat'); ve.dataset.etat = et; ve.append(elt('i'), document.createTextNode(texteEtat)); champ(dE, 'État', ve);
  champ(dE, 'Dernière réponse', et === 'ok' ? 'maintenant' + (m.ms >= 0 ? ' (' + m.ms + ' ms)' : '')
    : (parUnifi && m.unifi.vuLe ? 'contrôleur : ' + dateHeure(m.unifi.vuLe) : (m.dernierVu ? 'il y a ' + dureeCourte(Math.max(60, ageVu)) + ' (' + dateHeure(m.dernierVu) + ')' : 'jamais')));
  champ(dE, 'Surveillance', m.surveille ? 'en continu' + (m.horaires ? ', de ' + heureFr(m.horaires.debut) + ' à ' + heureFr(m.horaires.fin) : '') : 'au fil des relevés');
  const upS = (m.metriques && m.metriques.disponible && m.metriques.uptimeSec != null) ? m.metriques.uptimeSec : (m.snmp && m.snmp.uptimeSec != null ? m.snmp.uptimeSec : null);
  if (upS != null) champ(dE, 'Allumée depuis', Math.floor(upS / 86400) + ' j ' + Math.floor((upS % 86400) / 3600) + ' h');
  if (m.silenceJusqua && Date.parse(m.silenceJusqua) > Date.now()) champ(dE, 'Silence', 'jusqu’à ' + new Date(m.silenceJusqua).toLocaleString('fr-FR', { weekday: 'short', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }), { niveau: 'alerte' });
  cEtat.append(dE); corps.append(cEtat);

  // --- le réseau (à droite) : ses adresses, sa carte, sa prise, son bail DHCP, ses adresses passées
  const cRes = carteFiche('Réseau'); cRes.classList.add('sd-reseau');
  const dR = champs();
  champ(dR, 'Adresse IP', m.ip, { mono: true });
  champ(dR, 'Adresse MAC', m.mac ? String(m.mac).toLowerCase() : '', { mono: true });
  champ(dR, 'Carte réseau', m.fabricant ? m.fabricant + (m.mobile ? ' (mobile)' : '') : (m.mobile ? 'adresse MAC privée (mobile)' : ''));
  // (lot 200) la version SNMP employée par Phare, et ce que l'inventaire SNMPv3 dit de l'équipement
  { const sF = snmpDe(m); if (sF) champ(dR, 'SNMP', sF.unifi ? 'par le contrôleur UniFi (pas en SNMP)' : sF.v + ' — la communauté passe en clair' + (sF.v3 === true ? ' · SNMPv3 disponible sur l’équipement (prêt pour la bascule)' : (sF.v3 === false ? ' · SNMPv3 non activé sur l’équipement' : ''))); }
  if (m.branchement) champ(dR, 'Branchement', boiteBranchement(m));
  // (lot 117) son bail DHCP, envoyé par le serveur DHCP (AD1, AD2) : sa carte, le nom qu'il se donne, réservé ou non
  if (m.dhcp && m.dhcp.mac) {
    const d = m.dhcp, ex = d.expire ? new Date(d.expire) : null;
    champ(dR, 'Bail DHCP', [String(d.mac).toLowerCase(), d.nom ? '« ' + d.nom + ' »' : '', d.reserve ? 'adresse réservée' : (ex && !isNaN(ex) ? 'jusqu’au ' + ex.toLocaleString('fr-FR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }) : ''), d.serveur ? 'serveur ' + d.serveur : ''].filter(Boolean).join(' · '));
  }
  // un portable change d'adresse : ses lignes d'avant sont fondues dans celle-ci (Collecte.ps1)
  if ((m.anciennesAdresses || []).length) {
    const ul = elt('ul', 'sd-anciennes');
    for (const a of m.anciennesAdresses) {
      const li = elt('li');
      li.append(elt('span', 'mono', a.ip), elt('span', 'sa-quand', [a.site, a.vu ? 'vu' + horodateCourt(a.vu) : ''].filter(Boolean).map(x => ' · ' + x).join('')));
      ul.append(li);
    }
    champ(dR, 'Adresses précédentes', ul);
  }
  cRes.append(dR); corps.append(cRes);

  // --- ses alertes (à droite) : chacune avec sa prise en charge ; aucune, c'est dit
  const cAl = carteFiche('Alertes', mesAl.length ? document.createTextNode(String(mesAl.length)) : null); cAl.classList.add('sd-alertes');
  if (!mesAl.length) {
    const v = elt('div', 'fp-vide');
    const ok = picto('ok', 'fp-vide-ic'); v.append(ok, elt('b', null, 'Aucune alerte'));
    cAl.append(v);
  } else {
    const box = elt('div', 'mh-alertes');
    for (const a of mesAl.slice().sort((x, y) => (y.gravite === 'critique') - (x.gravite === 'critique'))) {
      const li = elt('div', 'mh-alerte'); li.dataset.niveau = a.gravite;
      li.append(pastilleEtat(a.gravite === 'critique' ? 'critique' : 'alerte'));
      const tx = elt('div', 'mh-texte');
      // (lot 153) le problème court ; la consigne repliée ; la carte a son ascenseur (« éviter les menus à rallonge »)
      const rs = elt('span', 'mh-raison', problemeCourt(a.raison)); if (a.raison && rs.textContent !== a.raison) rs.title = a.raison;
      tx.append(rs, elt('small', null, 'depuis ' + DUREE(a.depuis) + (a.acquitte ? ' · pris en charge' + (a.acquitte.par ? ' par ' + a.acquitte.par : '') : '') + (a.silence ? ' · en silence' : '')));
      const dc = detailsCorriger(a.raison, 'mh-corr'); if (dc) tx.append(dc);
      li.append(tx);
      if (!a.silence) li.append(boutonPrendreEnCharge(a));
      box.append(li);
    }
    cAl.append(box);
  }
  corps.append(cAl);

  // --- qui elle est (à gauche) : le bandeau de son identité, puis ses champs
  const ident = carteFiche('Identité'); ident.classList.add('sd-ident');
  const ban = elt('div', 'fp-identite');
  const famI = familleDe(m.type); ban.style.setProperty('--fam', 'var(--fam-' + famI + ')');
  const tI = elt('div', 'fp-identite-t');
  tI.append(elt('strong', null, (m.identite && m.identite.produit) || beau(m.type || 'Hôte')));
  // (lot 128) sans identité précise, ce qui l'a fait reconnaître (reconnaitreAutres, normaliserMachine : « interface « VLAN 22 ·
  // Wi-Fi » de Rtr Nominal du Siège… ») — jusque-là seule la liste des machines le disait
  const sousI = m.identite ? [m.identite.fabricant, m.identite.systeme ? 'système : ' + m.identite.systeme : ''].filter(Boolean).join(' · ') : ([m.reconnu, m.fabricant].filter(Boolean).join(' · '));
  if (sousI) tI.append(elt('small', null, sousI));
  ban.append(picto(famI, 'fp-identite-ic'), tI);
  if (m.identite && m.identite.produit) {
    const b = elt('span', 'badge-confiance', CONFIANCE_IDENTITE[m.identite.confiance] || 'Indice'); b.dataset.confiance = m.identite.confiance || 'indice';
    b.title = m.identite.confiance === 'certain' ? 'L’équipement le dit lui-même (SNMP, contrôleur UniFi, titre de sa page)' : 'Déduit de sa page web ou de son certificat : à confirmer si le doute est permis';
    ban.append(b);
  }
  ident.append(ban);
  const dI = champs();
  if (m.nom && nomCourt(m) !== m.nom) champ(dI, 'Nom complet', m.nom, { mono: true });
  champ(dI, 'Catégorie', beau(m.type || 'Hôte') + (m.typeManuel ? (m.typeSource === 'DTA 0008' ? ' (équipement déclaré)' : ' (classée à la main)') : (m.typeSource ? ' (d’après ' + m.typeSource + ')' : '')));   // (ADRIA) « équipement déclaré »
  // (lot 271) un routeur : TOUTES ses adresses — la ligne de l'onglet des routeurs (adresse partagée, adresses propres des routeurs,
  // Wi-Fi, voix), chacune avec son réseau et ce qu'elle répond ; un clic ouvre la sienne. Et les routeurs derrière une adresse partagée.
  const gR = familleDe(m.type) === 'routeurs' ? groupeRouteur(m, pairesRouteurs()) : null;
  // (ADRIA, fusion du 16/12) la ligne d'une adresse, sortie du bloc des routeurs : les serveurs rattachés s'en servent aussi
  const ligneAdr = (r, ip, vlan, etat, nomR) => {
      const ici = ip === m.ip, b = elt(ici || !r ? 'div' : 'button', 'fp-adr-l' + (ici ? ' fp-adr-ici' : ''));
      if (!ici && r) { b.type = 'button'; b.onclick = () => ouvrirHote(r); }
      if (etat[0]) b.dataset.etat = etat[0];
      b.title = vlan + ' — ' + etat[2] + (ici ? ' (cette fiche)' : r ? ' — clic : sa fiche' : '');
      const pt = elt('span', 'fp-adr-pt'); pt.dataset.etat = etat[0] || 'ok';
      b.append(pt, elt('span', 'fp-adr-ip', ip));
      if (nomR) b.append(elt('span', 'fp-adr-nom', nomR));
      b.append(elt('span', 'fp-adr-v', vlan + etat[1]));
      if (ici) b.append(elt('span', 'fp-adr-note', 'cette fiche'));
      return b;
    };
  if (gR && (gR.lst.length || gR.derriere.length || gR.partagee)) {
    const liste = elt('div', 'fp-adr');
    const tete = gR.tete, libT = gR.partagee && !estIpTelephonie(tete.ip) && tete.reseau !== 'Wi-Fi' ? 'VLAN 1 · physique' : libelleTeteRouteur(tete, gR.lst, gR.derriere)[0];
    liste.append(ligneAdr(tete, tete.ip, libT, etatAdresseRouteur(tete)));
    for (const x of gR.lst) liste.append(ligneAdr(x.rec, x.ip, x.vlan, etatAdresseRouteur(x.rec)));
    champ(dI, 'Adresses' + (gR.lst.length ? ' (' + (gR.lst.length + 1) + ')' : ''), liste);
    const autres = (rs, lib, lb) => { if (!rs.length) return; const l2 = elt('div', 'fp-adr'); for (const r of rs) { l2.append(ligneAdr(r, r.ip, lb, etatAdresseRouteur(r), nomCourt(r) && nomCourt(r) !== r.ip ? nomCourt(r) : '')); } champ(dI, lib, l2); };
    autres(gR.derriere, 'Routeurs derrière', 'VLAN 1 · physique');
    if (gR.partagee) autres([gR.partagee], 'Adresse partagée', 'VLAN 1 · partagée');
  }
  // (ADRIA, fusion du 16/12) un serveur rattaché à d'autres adresses (pairesServeurs) : toutes sur sa fiche, un clic ouvre l'autre
  if (!gR && familleDe(m.type) === 'serveurs') {
    const PS = pairesServeurs();
    let teteS = PS.extras.has(m.ip) ? m : null;
    if (!teteS) for (const [ip, l] of PS.extras) if (l.some(x => x.ip === m.ip)) { teteS = machinesCache.find(x => x.ip === ip) || null; break; }
    if (teteS) {
      const lstS = PS.extras.get(teteS.ip) || [];
      const listeS = elt('div', 'fp-adr');
      listeS.append(ligneAdr(teteS, teteS.ip, PS.principale, etatAdresseRouteur(teteS)));
      for (const x of lstS) listeS.append(ligneAdr(x.rec, x.ip, x.vlan, etatAdresseRouteur(x.rec)));
      champ(dI, 'Adresses (' + (lstS.length + 1) + ')', listeS);
    }
  }
  // rôles documentés : ce que Phare ne peut pas deviner du réseau, le schéma le sait
  if ((m.roles || []).length) {
    const rd = elt('span', 'sd-svc');
    for (const r of m.roles) rd.append(elt('span', 'role', r));
    rd.append(elt('small', 'fp-source', ' d’après le schéma réseau' + (m.nomDocumente ? ' — ' + m.nomDocumente : '') + (m.zoneDocumentee ? ' (' + m.zoneDocumentee + ')' : '')));
    champ(dI, 'Rôles', rd);
  }
  if (m.forti) champ(dI, 'Borne FortiGate', [m.forti.nom, m.forti.connecte === false ? 'hors ligne pour le FortiGate' : '', m.forti.serie ? 'n° ' + m.forti.serie : '', m.forti.version, m.forti.clients != null ? m.forti.clients + ' client' + (m.forti.clients > 1 ? 's' : '') : '', m.forti.cpu != null ? 'processeur ' + m.forti.cpu + ' %' : '', m.forti.mem != null ? 'mémoire ' + m.forti.mem + ' %' : ''].filter(Boolean).join(' · '));   // (ADRIA) selon le contrôleur Wi-Fi du FortiGate
  if (m.hoteVm) {   // (ADRIA) l'hôte vu par le switch (là où elle tourne), sinon celui de l'inventaire GLPI
    const nomH = (ip) => { const x = machinesCache.find(y => y.ip === ip) || {}; return String(x.nomAdressage || x.nom || '').replace(/\s*\(.*$/, '').split('.')[0] || ip; };
    const hG = m.hoteVmGlpi && nomH(m.hoteVmGlpi).toLowerCase() !== nomH(m.hoteVm).toLowerCase() ? ' — GLPI la dit sur ' + nomH(m.hoteVmGlpi) + ' (inventaire plus ancien, migrée depuis ?)' : '';
    champ(dI, 'Machine virtuelle', 'sur ' + nomH(m.hoteVm) + (m.hoteVmSource === 'prise' ? ' (d’après le switch : elle passe par une prise de cet hyperviseur)' + hG : ' (selon GLPI)'));
  }
  if (Array.isArray(m.vmsGlpi) && m.vmsGlpi.length) champ(dI, 'Machines virtuelles', m.vmsGlpi.length + ' selon GLPI : ' + m.vmsGlpi.map(v => v.nom).join(', '));   // (ADRIA)
  // (ADRIA, modification locale) les autres cartes réseau branchées du serveur, chacune à sa prise
  if (Array.isArray(m.cartesBranchees) && m.cartesBranchees.length) {
    const origineC = { GLPI: 'selon GLPI', 'déduit': 'même carte physique', 'agrégat': 'agrégat LACP', VM: 'commutateur virtuel' };
    champ(dI, 'Autres cartes réseau', m.cartesBranchees.map(c => String(c.switch || c.switchIp).split('.')[0] + ' ' + (typeof portCourt === 'function' ? portCourt(c.port) : c.port) + (c.vlan ? ' (VLAN ' + c.vlan + ')' : '') + (c.agregat ? ' [' + c.agregat + ']' : '') + ' — ' + (origineC[c.origine] || c.origine || '')).join(' · '));   // eslint-disable-line no-undef
  }
  if (m.noteDocumentee) champ(dI, 'Note du schéma', m.noteDocumentee);
  // (lot 105) ce qu'en dit le document d'adressage DTA 0008 (repris seulement quand il concorde avec ce que Phare voit)
  if (m.nomAdressage || m.noteAdressage) {
    champ(dI, 'Équipement déclaré', [m.nomAdressage || '', m.noteAdressage && m.noteAdressage !== m.nomAdressage ? m.noteAdressage : ''].filter(Boolean).join(' — ')
      + (m.ligneAdressage ? ' · ligne ' + String(m.ligneAdressage).replace(/^L/, '') : ''));
  }
  // (lot 95) le site, et — quand Phare en a le plan — le chemin vers la vue du bâtiment, cette machine en évidence
  const sBat = siteDeMachine(m);
  if (sBat) {
    const sp = elt('span', 'sd-site-lien'); sp.append(document.createTextNode((m.site || '—') + ' '));
    const bb = elt('button', 'lien-txt', 'Voir le bâtiment →'); bb.type = 'button'; bb.title = 'Ouvrir le plan du site ; cette machine y est mise en évidence';
    bb.onclick = () => voirBatiment(m, retourDeFiche());
    sp.append(bb); champ(dI, 'Site', sp);
  } else champ(dI, 'Site', m.site || '—');
  champ(dI, 'Vue la première fois', dateHeure(m.premierVu));
  if (m.unifi && m.unifi.modele) champ(dI, 'UniFi', [m.unifi.modele, m.unifi.version, m.unifi.clients != null ? m.unifi.clients + ' clients' : ''].filter(Boolean).join(' · '));
  if (m.snmp && m.snmp.sysDescr) champ(dI, 'Description SNMP', m.snmp.sysDescr);
  ident.append(dI);
  const preuves = [].concat((m.identite && m.identite.preuves) || []).filter(Boolean);
  if (preuves.length) {
    const det = elt('details', 'fp-preuves'); det.append(elt('summary', null, 'Sur quoi Phare s’appuie'));
    const ul = elt('ul'); for (const p of preuves) ul.append(elt('li', null, p)); det.append(ul);
    ident.append(det);
  }
  corps.append(ident);
  // le poste (GLPI), système et réseau, UniFi
  blocFicheExtensions(m, corps);
  // métriques (serveurs Windows) : OS, uptime, jauges RAM/CPU/disque
  const mt = m.metriques;
  const alParType = {}; for (const a of mesAl) alParType[a.type] = a.gravite;  // couleur des jauges = vraie alerte
  const jauge = jaugeFiche;
  const go = (o) => Math.round(o / 1073741824 * 10) / 10;
  poserCarte(corps, (() => { const s = carteFiche(); blocImprimante(m, s, jauge); return s; })());
  // (ADRIA, 16/12) une imprimante : ses impressions par personne (serveur d'impression) ; tracées il y a moins de cinq
  // minutes, reprises telles quelles (le serveur d'impression envoie toutes les 15 min). Cachée tant que rien n'arrive.
  if (m.type === 'Imprimante') {
    if (ancienImpr && ancienImpr.dataset.ip === m.ip && Date.now() - (+ancienImpr.dataset.lu || 0) < 300000) corps.append(ancienImpr);
    else {
      const si = document.createElement('section'); si.className = 'sd-sec sd-impr'; si.dataset.ip = m.ip; si.dataset.lu = String(Date.now()); si.hidden = true;
      corps.append(si); rendreImpressions(si, m, periodeImpr);
    }
  }
  poserCarte(corps, (() => { const s = carteFiche(); blocMateriel(m, s); return s; })());
  if (mt && mt.disponible) {
    const s = carteFiche('Métriques', document.createTextNode(m.mesureA ? 'mesuré' + horodateCourt(m.mesureA) : ''));
    const dl2 = document.createElement('dl'); dl2.className = 'sd-infos';
    const upt = (mt.uptimeSec != null) ? (Math.floor(mt.uptimeSec / 86400) + ' j ' + Math.floor((mt.uptimeSec % 86400) / 3600) + ' h') : '—';
    const infosM = [
      ['Système', (mt.os || '') + (mt.build ? ' (build ' + mt.build + ')' : '')],
      ['Uptime', upt],
      ['Machine', [mt.fabricant, mt.modele].filter(Boolean).join(' ')],
      ['Processeur', [mt.cpuNom, mt.nbCoeurs ? mt.nbCoeurs + ' cœurs' : ''].filter(Boolean).join(' · ')],
      // (ADRIA, 23/12) la consommation du serveur entier, donnée par sa carte de gestion à Windows
      ['Consommation', (mt.compteurs || []).filter(k => k.nom === 'Consommation' && k.valeur > 0).map(k => Math.round(k.valeur) + ' W (serveur entier)')[0] || (mt.consoEstimeeW ? 'environ ' + mt.consoEstimeeW + ' W, estimés (processeur mesuré : ' + mt.cpuWatts + ' W)' : '')],
      // (lot 71) la liaison avec l'agent : chiffrée (NSClient++ récent, TLS) ou en clair (agent 0.5)
      ['Agent', mt.source === 'agent' && mt.version ? mt.version + (mt.tls === true ? ' · liaison chiffrée (TLS)' : (mt.tls === false ? ' · liaison en clair' : '')) : ''],
      // (lot 72) un serveur Linux : ses ressources sont lues en SNMP (snmpd), il n'y a pas d'agent
      ['Lecture', mt.source === 'snmp' ? 'SNMP (snmpd, Host-Resources-MIB)' : ''],
    ].filter(([, v]) => v && String(v).trim() && String(v).trim() !== '—');
    for (const [k, v] of infosM) ligneInfo(dl2, k, v);
    s.append(dl2);
    if (mt.ramPct != null) s.append(jauge('Mémoire', mt.ramPct, alParType['ram'] || 'ok', mt.ramPct + ' % · ' + go(mt.ramUtiliseeOctets) + '/' + go(mt.ramTotaleOctets) + ' Go'));
    if (mt.cpuPct != null) s.append(jauge('Processeur', mt.cpuPct, alParType['cpu'] || 'ok', mt.cpuPct + ' %'));
    // (ADRIA, 23/12) ses cartes graphiques : une carte à 100 % travaille, ce n'est pas une alerte — jauges toujours vertes
    { const gs = [].concat(mt.gpus || []).filter(Boolean), goV = (x) => (x / 1024).toLocaleString('fr-FR', { maximumFractionDigits: 1 });
      gs.forEach((g, i) => {
        const n = gs.length > 1 ? ' ' + (i + 1) : '';
        ligneInfo(dl2, 'Carte graphique' + n, [g.nom, g.tempC != null ? g.tempC + ' °C' : '', g.watts != null ? g.watts + ' W' + (g.wattsMax ? ' sur ' + g.wattsMax : '') : ''].filter(Boolean).join(' · '));
        if (g.chargePct != null) s.append(jauge('Carte graphique' + n, g.chargePct, 'ok', g.chargePct + ' % en moyenne sur 5 min' + (g.chargeMaxPct != null ? ' · pointe ' + g.chargeMaxPct + ' %' : '')));
        if (g.memPct != null) s.append(jauge('Mémoire vidéo' + n, g.memPct, 'ok', g.memPct + ' % · ' + goV(g.memUtiliseeMo) + '/' + goV(g.memTotaleMo) + ' Go'));
      }); }
    for (const d of (mt.disques || [])) s.append(jauge('Disque ' + d.lettre, 100 - d.pctLibre, alParType['disque-' + d.lettre.replace(/[^A-Za-z0-9]/g, '')] || 'ok', d.pctLibre + ' % libres · ' + d.libreGo + '/' + d.tailleGo + ' Go'));
    blocServices(mt, s, jauge);
    corps.append(s);
  } else if (mt && !mt.disponible) {
    const s = carteFiche('Métriques');
    const p = document.createElement('p'); p.className = 'sd-attente'; p.textContent = 'Indisponibles : ' + String(mt.erreur || 'hôte non interrogeable').replace(/[.\s]+$/, '') + '.';
    s.append(p);
    // (lot 71) le certificat de l'agent a changé hors échéance : Phare ne lui envoie plus rien. Agent
    // réinstallé ou mis à jour ? On l'accepte d'ici — la prochaine lecture retient le nouveau.
    if (mt.certChange) {
      const b = document.createElement('button'); b.type = 'button'; b.className = 'btn-secondaire'; b.textContent = 'Accepter le nouveau certificat';
      b.title = 'À faire seulement si l’agent NSClient++ de cette machine vient d’être réinstallé ou mis à jour';
      const note = document.createElement('p'); note.className = 'sd-attente'; note.textContent = 'Si l’agent vient d’être réinstallé ou mis à jour, acceptez son nouveau certificat : la prochaine lecture le retiendra.';
      b.onclick = () => {
        b.disabled = true;
        Promise.resolve(envoyerCommande({ type: 'agent-certificat', ip: m.ip })).then(() => { b.textContent = 'Accepté — relecture en cours'; }).catch(() => { b.disabled = false; });
      };
      s.append(note, b);
    }
    // (lot 277) un agent jamais lu, sur une machine que l'annuaire (ou le DNS) ne confirme pas : Phare ne lui envoie pas le
    // mot de passe des agents. Si c'est bien l'un de nos serveurs, on lui fait confiance d'ici.
    if (mt.confianceRequise) {
      const b = document.createElement('button'); b.type = 'button'; b.className = 'btn-secondaire'; b.textContent = 'Faire confiance à cet agent';
      b.title = 'Le mot de passe des agents NSClient++ lui sera envoyé : seulement si cette machine est bien l’un de vos serveurs';
      b.onclick = () => {
        b.disabled = true;
        Promise.resolve(envoyerCommande({ type: 'agent-certificat', ip: m.ip, confiance: true })).then(() => { b.textContent = 'Confiance accordée — lecture en cours'; }).catch(() => { b.disabled = false; });
      };
      s.append(b);
    }
    corps.append(s);
  }
  // (lot 75) les conteneurs Docker du serveur qui héberge Phare
  const dk = dernierEtat && dernierEtat.conteneurs;
  if (dk && dk.ip === m.ip && Array.isArray(dk.liste) && dk.liste.length) corps.append(carteConteneurs(dk, alParType));
  // (ADRIA) les tâches planifiées envoyées par le serveur (TachesServeurs.ps1)
  if (m.tachesWin) corps.append(carteTachesServeur(m.tachesWin));
  // équipement réseau (SNMP)
  const sn = m.snmp;
  if (sn && sn.atteignable) {
    /* SNMP ne compte pas des « ports » mais des INTERFACES RÉSEAU (ifNumber).
       Sur un commutateur les deux coïncident. Sur un serveur Windows, non :
       Windows déclare une interface par carte physique, par carte virtuelle,
       par boucle locale et une dizaine de « WAN Miniport » (PPTP, L2TP,
       IKEv2…). Annoncer « 29 ports » sur un serveur de sauvegarde était donc
       trompeur, et la grille de pastilles suggérait à tort des prises
       physiques. On ne la dessine que pour un vrai équipement réseau. */
    const equipementReseau = (m.type === 'Equipement reseau' || m.type === 'Routeur');
    const s = carteFiche(equipementReseau ? 'Équipement réseau (SNMP)' : 'Informations SNMP');
    const dl3 = document.createElement('dl'); dl3.className = 'sd-infos';
    const upt3 = (sn.uptimeSec != null) ? (Math.floor(sn.uptimeSec / 86400) + ' j ' + Math.floor((sn.uptimeSec % 86400) / 3600) + ' h') : '—';
    const libIf = equipementReseau ? 'Ports actifs' : 'Interfaces réseau actives';
    for (const [k, v] of [['Nom', sn.sysName || '—'], ['Description', sn.sysDescr || '—'], ['Emplacement', sn.sysLocation || '—'], ['Uptime', upt3], [libIf, (sn.portsActifs != null ? sn.portsActifs + ' / ' + ((equipementReseau ? nbPortsLus(sn) : sn.nbPorts) || '?') : '—')]]) ligneInfo(dl3, k, v);
    s.append(dl3);
    // Onduleur : ce qu'on vient vraiment y lire. L'état est écrit en toutes
    // lettres, jamais porté par la seule couleur.
    if (sn.onduleur) {
      const o = sn.onduleur;
      const h4 = document.createElement('h3'); h4.textContent = 'Onduleur'; s.append(h4);
      const dl4 = document.createElement('dl'); dl4.className = 'sd-infos';
      if (o.surBatterie != null) ligneInfo(dl4, 'Alimentation', o.surBatterie ? '⚡ SUR BATTERIE — secteur coupé' : 'Sur secteur', o.surBatterie ? 'critique' : null);
      if (o.chargePct != null) ligneInfo(dl4, 'Charge de la batterie', o.chargePct + ' %');
      if (o.autonomieMin != null) ligneInfo(dl4, 'Autonomie restante', o.autonomieMin + ' min');
      if (o.chargeSortiePct != null) ligneInfo(dl4, 'Charge en sortie', o.chargeSortiePct + ' %');
      if (o.puissanceW != null) ligneInfo(dl4, 'Puissance fournie', o.puissanceW.toLocaleString('fr-FR') + ' W');
      if (o.tensionEntreeV != null) ligneInfo(dl4, 'Tension d\'entrée', o.tensionEntreeV + ' V');
      if (o.temperatureC != null) ligneInfo(dl4, 'Température batterie', o.temperatureC + ' °C');
      s.append(dl4);
    }
    // (ADRIA, 09/12) passerelle LoRaWAN Multitech : ce que sa branche SNMP privée dit d'elle. La radio LoRa n'y
    // figure pas ; l'heure, si : une passerelle sans mise à l'heure date mal ce qu'elle relaie.
    if (sn.multitech) {
      const x = sn.multitech;
      const h5 = document.createElement('h3'); h5.textContent = 'Passerelle Multitech'; s.append(h5);
      const dl5 = document.createElement('dl'); dl5.className = 'sd-infos';
      ligneInfo(dl5, 'Modèle', x.modele || '—');
      if (x.serie) ligneInfo(dl5, 'N° de série', x.serie);
      if (x.firmware) ligneInfo(dl5, 'Firmware (mPower)', x.firmware);
      if (x.sntpActif === false) ligneInfo(dl5, 'Mise à l’heure', 'DÉSACTIVÉE — l’horloge n’est plus remise à l’heure (Setup › Time Configuration)', 'critique');
      else if (x.sntpActif === true) ligneInfo(dl5, 'Mise à l’heure', 'activée' + (x.sntpServeur ? ', ' + x.sntpServeur : '') + (x.sntpIntervalleMin ? ', toutes les ' + x.sntpIntervalleMin + ' min' : ''));
      if (x.wanActif) ligneInfo(dl5, 'Sortie réseau', x.wanActif);
      s.append(dl5);
      const p5 = document.createElement('p'); p5.className = 'sd-pied';
      p5.textContent = 'Le SNMP de la passerelle ne dit rien de la radio LoRa (messages reçus, signal des capteurs) : c’est le logiciel des capteurs qui le montre.';
      s.append(p5);
    }
    if (equipementReseau && (sn.ports || []).length) {
      const grille = document.createElement('div'); grille.className = 'ports-grille';
      // (ADRIA, 23/12) le numéro écrit sur le switch (« 24 », « 2/24 » dans une pile), pas celui de l'interface ; « X » : ses
      // prises 10 Gb/s, quand elles reprennent les mêmes numéros
      const noms = sn.ports.map(pt => /(\d+)\/\d+\/(\d+)$/.exec(pt.nom || '')), pile = new Set(noms.map(x => x && x[1])).size > 1, pris = new Set();
      const numero = sn.ports.map((pt, i) => { let n = noms[i] ? (pile ? noms[i][1] + '/' : '') + noms[i][2] : String(pt.index); if (pris.has(n)) n = 'X' + n; pris.add(n); return n; });
      for (const [i, pt] of sn.ports.entries()) { const sp = document.createElement('span'); sp.className = 'port-case'; sp.dataset.up = pt.operUp ? '1' : '0'; sp.textContent = numero[i]; sp.title = pt.nom + (pt.operUp ? ' : actif' : ' : inactif'); grille.append(sp); }
      s.append(grille);
    }
    else if (!equipementReseau && (sn.ports || []).length) {
      const p = document.createElement('p'); p.className = 'sd-pied';
      p.textContent = 'Il s’agit des interfaces déclarées par le système (cartes physiques, '
        + 'virtuelles, boucle locale, miniports WAN) — pas de prises physiques.';
      s.append(p);
    }
    corps.append(s);
  }
  // un switch : ce qui est branché sur chaque port, débits, erreurs, PoE
  if (m.type === 'Equipement reseau') { const s = carteFiche(); blocPortsSwitch(m, s); corps.append(s); }

  // évolution dans le temps : c'est la pente qui compte, pas l'instantané.
  // Tracée il y a moins de cinq minutes pour cette même machine : on la reprend
  // telle quelle (un point d'historique s'écrit toutes les cinq minutes).
  if (ancienHisto && ancienHisto.dataset.ip === m.ip && Date.now() - (+ancienHisto.dataset.lu || 0) < 300000) {
    corps.append(ancienHisto);
  } else {
    const histo = document.createElement('div'); histo.className = 'sd-sec sd-histo';
    histo.dataset.ip = m.ip; histo.dataset.lu = String(Date.now());
    // la place de l'ancien tracé est tenue le temps de la lecture : sinon la
    // fiche raccourcit d'un coup et tout ce qui est dessous remonte
    if (hautHisto) histo.style.minHeight = hautHisto + 'px';
    corps.append(histo);
    rendreHistoriqueHote(histo, m, periodeHote).finally(() => { histo.style.minHeight = ''; });
  }

  // Les réglages, groupés en bas sur une même grille : intitulé à gauche,
  // commande à droite, chacun à sa place.
  const gerer = carteFiche('Réglages');
  gerer.classList.add('sd-gerer');   // (lot 119) à droite de la page ; surveiller, épingler et oublier sont dans la barre d'actions
  const fo = document.createElement('div'); fo.className = 'sd-form';
  const note = (texte) => { const d = document.createElement('div'); d.className = 'sf-note'; const b = document.createElement('span'); b.className = 'sd-manuel'; b.textContent = texte; d.append(b); return d; };
  // classement manuel : la détection automatique se trompe parfois
  const lc = document.createElement('label'); lc.setAttribute('for', 'sdCategorie'); lc.textContent = 'Catégorie';
  const sel = document.createElement('select'); sel.id = 'sdCategorie';
  const optAuto = document.createElement('option'); optAuto.value = ''; optAuto.textContent = 'Détection automatique';
  sel.append(optAuto);
  for (const c of CATEGORIES) { const o = document.createElement('option'); o.value = c; o.textContent = beau(c); sel.append(o); }
  sel.value = m.typeManuel ? (m.type || '') : '';
  sel.onchange = () => {
    envoyerCommande({ type: 'classer', ip: m.ip, categorie: sel.value });
    // (retour à l'automatique : le type, c'est le serveur qui le recalcule)
    retoucher(m, sel.value ? { type: sel.value, typeManuel: true } : { typeManuel: false });
    poserTeteFiche(m);
    apresActionLocale();
  };
  fo.append(lc, sel);
  if (m.typeManuel) fo.append(note(m.typeSource === 'DTA 0008' ? 'classé d’après les équipements déclarés' : 'classé à la main'));

  // Renommer : beaucoup d'équipements n'ont aucune entrée DNS et remontent sans
  // nom — seul l'exploitant sait ce que c'est.
  const lrn = document.createElement('label'); lrn.setAttribute('for', 'sdNomManuel'); lrn.textContent = 'Nom';
  const brn = document.createElement('div'); brn.className = 'sf-ligne';
  const irn = document.createElement('input');
  irn.type = 'text'; irn.id = 'sdNomManuel'; irn.maxLength = 60; irn.autocomplete = 'off';
  irn.value = m.nom || ''; irn.dataset.initial = m.nom || '';
  irn.placeholder = 'Sans nom — donnez-lui en un';
  const brnOk = document.createElement('button');
  brnOk.type = 'button'; brnOk.className = 'btn-secondaire'; brnOk.textContent = 'Enregistrer'; brnOk.id = 'sdNomOk';
  const envoyerNom = () => {
    const v = irn.value.trim();
    if (v === (m.nom || '')) return;
    envoyerCommande({ type: 'renommer', ip: m.ip, nom: v });
    // (nom effacé : le nom détecté, c'est le serveur qui le rend)
    m.nom = v; retoucher(m, v ? { nom: v, nomManuel: true } : { nomManuel: false });
    if (v) m.nomManuel = true;
    poserTeteFiche(m);
    apresActionLocale();
    // (lot 167, « décalage au moment d'appuyer sur Enregistrer ») la fiche se redessine TOUT DE SUITE — la note « nommé à
    // la main » attendait le retour du serveur (1,3 s mesurée en production, puis la relecture) — et le bouton le dit
    nomEnregistre = { ip: m.ip, t: Date.now() };
    redessinerFiche(m);
    setTimeout(() => { const b = document.getElementById('sdNomOk'); if (b && b.classList.contains('fait')) { b.classList.remove('fait'); b.textContent = 'Enregistrer'; } }, 1900);
  };
  if (nomEnregistre && nomEnregistre.ip === m.ip && Date.now() - nomEnregistre.t < 1800) { brnOk.classList.add('fait'); brnOk.textContent = 'Enregistré ✓'; }
  brnOk.onclick = envoyerNom;
  irn.onkeydown = (ev) => { if (ev.key === 'Enter') { ev.preventDefault(); envoyerNom(); } };
  brn.append(irn, brnOk);
  fo.append(lrn, brn);
  if (m.nomManuel) fo.append(note('nommé à la main'));

  // Mise en silence : une intervention planifiée ne doit pas déclencher
  // d'alerte. Durée ET motif se saisissent ici, dans la fiche : la boîte de
  // saisie du navigateur qui demandait le motif surgissait par-dessus tout,
  // sans rappeler la machine, et ne s'annulait qu'à moitié (Annuler mettait
  // quand même en silence, sans motif).
  const sil = document.createElement('form'); sil.className = 'sd-silence-form';
  sil.setAttribute('aria-label', 'Mise en silence de ' + (m.nom || m.ip));
  sil.noValidate = true;
  let lsil;
  if (m.silenceJusqua) {
    lsil = document.createElement('span'); lsil.className = 'sf-l'; lsil.textContent = 'Silence';
    sil.classList.add('sf-silence-actif');
    const f = new Date(m.silenceJusqua);
    const s = (mesAl.find(a => a.silence) || {}).silence || null;
    const t = document.createElement('span'); t.className = 'sd-sil-actif';
    t.textContent = '⏸ Jusqu’à ' + f.toLocaleString('fr-FR', { weekday: 'short', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' })
      + (s && s.motif ? ' — ' + s.motif : '') + (s && s.par && !s.maintenance ? ' (' + s.par + ')' : '');
    const b = document.createElement('button'); b.type = 'button'; b.className = 'btn-secondaire'; b.id = 'sdSilenceLever';
    b.textContent = 'Lever le silence';
    b.onclick = () => {
      envoyerCommande({ type: 'reveiller', ip: m.ip });
      retoucher(m, { silenceJusqua: undefined }); silencesIci.set(m.ip, { v: null, le: Date.now() });
      rendreHoteDetail(m);
      const r = $('#sdSilence'); if (r) r.focus({ preventScroll: true });
    };
    sil.onsubmit = (ev) => ev.preventDefault();
    sil.append(t, b);
  } else {
    lsil = document.createElement('label'); lsil.setAttribute('for', 'sdSilence'); lsil.textContent = 'Silence';
    sil.classList.add('sf-silence');
    const sel = document.createElement('select'); sel.id = 'sdSilence'; sel.dataset.initial = '';
    for (const [v, n] of [['', 'Durée…'], ['1', '1 heure'], ['2', '2 heures'], ['4', '4 heures'], ['8', 'la journée (8 h)'], ['24', '24 heures'], ['72', '3 jours']]) {
      const o = document.createElement('option'); o.value = v; o.textContent = n; sel.append(o);
    }
    const mot = document.createElement('input'); mot.type = 'text'; mot.id = 'sdSilenceMotif'; mot.maxLength = 200;
    mot.autocomplete = 'off'; mot.dataset.initial = '';
    mot.placeholder = 'Motif : intervention, ticket…';
    mot.setAttribute('aria-label', 'Motif de la mise en silence (facultatif)');
    const ok = document.createElement('button'); ok.type = 'submit'; ok.className = 'btn-secondaire'; ok.id = 'sdSilenceOk';
    ok.textContent = 'Mettre en silence';
    const err = document.createElement('p'); err.className = 'sd-sil-erreur'; err.id = 'sdSilenceErreur'; err.setAttribute('role', 'alert'); err.hidden = true;
    sel.onchange = () => { err.hidden = true; };
    sil.onsubmit = (ev) => {
      ev.preventDefault();
      if (!sel.value) { err.hidden = false; err.textContent = 'Choisissez d’abord une durée.'; sel.focus(); return; }
      const heures = +sel.value, motif = mot.value.trim();
      // retour immédiat ; si l'ordre n'est pas parti (serveur injoignable,
      // connexion refusée), la fiche revient à son état et le dit
      const finSil = new Date(Date.now() + heures * 3600000).toISOString();
      const parSil = compte.connecte ? compte.nom : operateurMemorise();
      retoucher(m, { silenceJusqua: finSil });
      silencesIci.set(m.ip, { v: { ip: m.ip, fin: finSil, motif, par: parSil }, le: Date.now() });
      envoyerCommande({ type: 'silence', ip: m.ip, heures, motif, par: parSil })
        .then(reussi => {
          if (reussi) return;
          annulerRetouche(m.ip, 'silenceJusqua'); silencesIci.delete(m.ip);
          if (!hoteCourant || hoteCourant.ip !== m.ip) return;
          delete m.silenceJusqua; rendreHoteDetail(m);
          // la saisie est rendue telle quelle, pour réessayer sans tout retaper
          if ($('#sdSilence')) $('#sdSilence').value = String(heures);
          if ($('#sdSilenceMotif')) $('#sdSilenceMotif').value = motif;
          const e = $('#sdSilenceErreur'); if (e) { e.hidden = false; e.textContent = 'La mise en silence n’a pas été transmise : serveur injoignable ou connexion refusée.'; }
        });
      rendreHoteDetail(m);
      // le focus passe sur l'action inverse, « Lever le silence »
      const lever = $('#sdSilenceLever'); if (lever) lever.focus({ preventScroll: true });
    };
    sil.append(sel, mot, ok, err);
  }
  fo.append(lsil, sil);
  // heures de service : pour une machine surveillée seulement (05/11)
  if (m.surveille) fo.append(...champHoraires(m));
  fo.append(...champPageWeb(m));   // (lot 280)
  gerer.append(fo);

  // (lot 119) surveiller, épingler, « switch important » et « oublier » : dans la barre d'actions de la page (actionsFiche)
  corps.append(gerer);
  // ses incidents des 14 derniers jours, à côté de son état ; puis la page en deux colonnes
  corps.append(carteIncidentsFiche(m));
  organiserFiche(corps);
  // ce que l'exploitant faisait avant le redessin : saisie, champ actif, défilement
  restaurerBrouillonFiche(corps, brouillon);
  if (sc) {
    if (Math.abs(sc.scrollTop - defil) > 1) sc.scrollTop = defil;
    // la hauteur gardée est rendue quand les courbes sont revenues, sauf si la page devait alors remonter (fiche raccourcie,
    // lue tout en bas) : elle reste jusqu'à la prochaine fiche
    rendreHoteDetail.verrou = setTimeout(() => {
      const avant = sc.scrollTop, h = corps.style.minHeight;
      corps.style.minHeight = '';
      if (Math.abs(sc.scrollTop - avant) > 1) { corps.style.minHeight = h; sc.scrollTop = avant; }
    }, 2500);
  }
}
/* ======================================================================
   Extensions du 2026-10-20 : connexion par l'annuaire, commandes signées,
   fiche enrichie (services, branchement, liaison, prévision, certificat),
   détail des ports d'un switch, fin de support, prévisions, certificats,
   fenêtres de maintenance.
   ====================================================================== */

/* --- connexion par l'annuaire ------------------------------------------- */
let compte = { authActive: false, lectureProtegee: false, connecte: false, nom: null };
let cnxEnAttente = null;
let cnxFocusAvant = null;
async function lireCompte() {
  // (lot 171) « ?tele=1 » : une télé tombée sur l'écran de connexion laisse son adresse, proposée dans Réglages › Télé
  const moiTele = new URLSearchParams(location.search).get('tele') === '1' ? '?tele=1' : '';
  try { const r = await fetch('/api/moi' + moiTele, { cache: 'no-store' }); if (r.ok) compte = await r.json(); } catch { /* serveur ancien : pas de connexion */ }
  majBoutonCompte();
  return compte;
}
function majBoutonCompte() {
  const b = $('#btnCompte'); if (!b) return;
  b.hidden = !compte.authActive;
  b.querySelector('.bt-lib').textContent = compte.connecte ? compte.nom : 'Se connecter';
  b.title = compte.connecte ? 'Connecté — cliquer pour se déconnecter' : 'Se connecter avec son compte du domaine';
  b.setAttribute('aria-pressed', compte.connecte ? 'true' : 'false');
}
function ouvrirConnexion(pourquoi) {
  if (cnxEnAttente) return new Promise(res => { const prec = cnxEnAttente; cnxEnAttente = (ok) => { prec(ok); res(ok); }; });
  cnxFocusAvant = document.activeElement;
  $('#dlgCnxPourquoi').textContent = pourquoi || 'Avec votre compte du domaine : chaque action (acquittement, renommage, maintenance…) portera votre nom.';
  $('#dlgCnxErreur').hidden = true;
  $('#dlgCnxMdp').value = '';
  $('#voile').hidden = false; $('#dlgCnx').hidden = false;
  setTimeout(() => {
    $('#dlgCnx').classList.add('ouvert'); $('#voile').classList.add('ouvert');
    ($('#dlgCnxUtil').value ? $('#dlgCnxMdp') : $('#dlgCnxUtil')).focus();
  }, 10);
  return new Promise(res => { cnxEnAttente = res; });
}
function fermerConnexion(ok) {
  $('#dlgCnx').classList.remove('ouvert'); $('#voile').classList.remove('ouvert');
  $('#dlgCnx').hidden = true; $('#voile').hidden = true;
  const r = cnxEnAttente; cnxEnAttente = null;
  if (r) r(!!ok);
  if (cnxFocusAvant && cnxFocusAvant.focus) cnxFocusAvant.focus();
}
if ($('#dlgCnxForm')) {
  $('#dlgCnxForm').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const util = $('#dlgCnxUtil').value.trim(), mdp = $('#dlgCnxMdp').value;
    const err = $('#dlgCnxErreur');
    if (!util || !mdp) { err.hidden = false; err.textContent = 'Identifiant et mot de passe requis.'; return; }
    $('#dlgCnxOk').disabled = true;
    try {
      const r = await fetch('/api/connexion', { method: 'POST', body: JSON.stringify({ utilisateur: util, motDePasse: mdp }) });
      const d = await r.json().catch(() => ({}));
      if (r.ok && d.ok) {
        compte.connecte = true; compte.nom = d.nom; oublierPrefsCompte();
        majBoutonCompte();
        retenirOperateur(d.nom);
        fermerConnexion(true);
        battement();
      } else {
        err.hidden = false; err.textContent = d.motif || 'Connexion refusée.';
        $('#dlgCnxMdp').value = ''; $('#dlgCnxMdp').focus();
      }
    } catch { err.hidden = false; err.textContent = 'Serveur injoignable.'; }
    finally { $('#dlgCnxOk').disabled = false; }
  });
  $('#dlgCnxAnnuler').onclick = () => fermerConnexion(false);
  $('#dlgCnxFermer').onclick = () => fermerConnexion(false);
  document.addEventListener('keydown', (ev) => {
    if ($('#dlgCnx').hidden) return;
    if (ev.key === 'Escape') { ev.preventDefault(); fermerConnexion(false); return; }
    if (ev.key !== 'Tab') return;
    const f = [...$('#dlgCnx').querySelectorAll('button, input')].filter(x => !x.disabled && x.offsetParent !== null);
    if (!f.length) return;
    const premier = f[0], dernier = f[f.length - 1];
    if (ev.shiftKey && document.activeElement === premier) { ev.preventDefault(); dernier.focus(); }
    else if (!ev.shiftKey && document.activeElement === dernier) { ev.preventDefault(); premier.focus(); }
  });
}
/* --- écran de connexion ------------------------------------------------------
   En lecture protégée, Phare s'ouvre sur une vraie page d'entrée (02/11) plutôt
   que sur un dialogue posé sur un écran vide. Le dialogue reste pour une ACTION
   demandée sans session (la télé en lecture libre). */
let ecranCnxOuvert = false;
const IDENT_CLE = 'phare.identifiant';
function ouvrirEcranConnexion(message) {
  const e = $('#ecranCnx'); if (!e) return false;
  $('#chargement').hidden = true;
  $('#ecCnxNote').textContent = message || 'Avec votre compte du domaine.';
  if (ecranCnxOuvert) return true;
  ecranCnxOuvert = true;
  e.classList.remove('sortie');
  $('#ecCnxOrg').textContent = compte.organisation || '';
  $('#ecCnxReserve').textContent = compte.groupe ? 'Accès réservé au groupe « ' + compte.groupe + ' »' : 'Vérifié par l’annuaire du domaine';
  $('#ecCnxErreur').hidden = true; $('#ecCnxMaj').hidden = true;
  $('#ecCnxOkLib').textContent = 'Se connecter';
  $('#ecCnxMdp').value = ''; $('#ecCnxMdp').type = 'password';
  $('#ecCnxVoir').setAttribute('aria-pressed', 'false'); $('#ecCnxVoir').setAttribute('aria-label', 'Afficher le mot de passe');
  // l'identifiant d'une fois sur l'autre (jamais le mot de passe)
  let ident = ''; try { ident = localStorage.getItem(IDENT_CLE) || ''; } catch { /* navigation privée */ }
  if (ident && !$('#ecCnxUtil').value) $('#ecCnxUtil').value = ident;
  e.hidden = false;
  // l'application, dessous, ne prend ni le focus ni les clics
  if ($('.appli')) $('.appli').inert = true;
  setTimeout(() => ($('#ecCnxUtil').value ? $('#ecCnxMdp') : $('#ecCnxUtil')).focus(), 40);
  return true;
}
function fermerEcranConnexion() {
  const e = $('#ecranCnx'); if (!e || !ecranCnxOuvert) return;
  ecranCnxOuvert = false;
  if ($('.appli')) $('.appli').inert = false;
  e.classList.add('sortie');
  setTimeout(() => { if (!ecranCnxOuvert) { e.hidden = true; e.classList.remove('sortie'); } }, 700);
}
if ($('#ecCnxForm')) {
  const erreurCnx = (t) => {
    $('#ecCnxErreurTexte').textContent = t; $('#ecCnxErreur').hidden = false;
    const c = $('#ecCnxForm'); c.classList.remove('secoue'); void c.offsetWidth; c.classList.add('secoue');
  };
  $('#ecCnxForm').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const util = $('#ecCnxUtil').value.trim(), mdp = $('#ecCnxMdp').value;
    if (!util) { erreurCnx('Indiquez votre identifiant.'); $('#ecCnxUtil').focus(); return; }
    if (!mdp) { erreurCnx('Indiquez votre mot de passe.'); $('#ecCnxMdp').focus(); return; }
    $('#ecCnxErreur').hidden = true;
    const b = $('#ecCnxOk'); b.disabled = true; $('#ecCnxOkLib').textContent = 'Vérification…';
    try {
      const r = await fetch('/api/connexion', { method: 'POST', body: JSON.stringify({ utilisateur: util, motDePasse: mdp }) });
      const d = await r.json().catch(() => ({}));
      if (r.ok && d.ok) {
        try { localStorage.setItem(IDENT_CLE, util); } catch { /* tant pis */ }
        $('#ecCnxMdp').value = '';
        compte.connecte = true; compte.nom = d.nom; oublierPrefsCompte();
        majBoutonCompte(); retenirOperateur(d.nom);
        $('#ecCnxOkLib').textContent = 'Bienvenue, ' + String(d.nom || util).split(' ')[0];
        fermerEcranConnexion();
        battement();
      } else {
        const m = r.status === 429 ? 'Trop d’essais : réessayez dans quelques minutes.' : String(d.motif || 'Connexion refusée.');
        erreurCnx(m.charAt(0).toUpperCase() + m.slice(1));
        $('#ecCnxMdp').value = ''; $('#ecCnxMdp').focus();
      }
    } catch { erreurCnx('Phare ne répond pas : réessayez dans un instant.'); }
    finally { b.disabled = false; if (ecranCnxOuvert) $('#ecCnxOkLib').textContent = 'Se connecter'; }
  });
  // afficher le mot de passe, le temps de le vérifier
  $('#ecCnxVoir').onclick = () => {
    const vis = $('#ecCnxVoir').getAttribute('aria-pressed') !== 'true';
    $('#ecCnxVoir').setAttribute('aria-pressed', String(vis));
    $('#ecCnxVoir').setAttribute('aria-label', vis ? 'Masquer le mot de passe' : 'Afficher le mot de passe');
    $('#ecCnxMdp').type = vis ? 'text' : 'password';
    $('#ecCnxMdp').focus();
  };
  // majuscules verrouillées : on le dit avant que l'annuaire refuse
  const majs = (ev) => { if (ev.getModifierState) $('#ecCnxMaj').hidden = !ev.getModifierState('CapsLock'); };
  $('#ecCnxMdp').addEventListener('keydown', majs);
  $('#ecCnxMdp').addEventListener('keyup', majs);
  $('#ecCnxMdp').addEventListener('blur', () => { $('#ecCnxMaj').hidden = true; });
}
if ($('#btnCompte')) $('#btnCompte').onclick = async () => {
  if (!compte.connecte) { if (await ouvrirConnexion()) battement(); return; }
  try { await fetch('/api/deconnexion', { method: 'POST' }); } catch { }
  compte.connecte = false; compte.nom = null; oublierPrefsCompte(); majBoutonCompte();
  if (compte.lectureProtegee) ouvrirEcranConnexion('Vous êtes déconnecté.');
};
// le voile ferme aussi le dialogue de connexion
{
  const ancien = $('#voile').onclick;
  $('#voile').onclick = (ev) => { if (!$('#dlgCnx').hidden) { fermerConnexion(false); return; } if (ancien) ancien(ev); };
}

/* Toutes les actions passent par ici. Connexion active et absente : le serveur
   répond 401, on propose de se connecter, puis on rejoue l'action — elle part
   alors signée du nom vérifié par l'annuaire. */
async function envoyerCommande(obj) {
  const corps = JSON.stringify(obj);
  try {
    let r = await fetch('/api/commande', { method: 'POST', body: corps });
    if (r.status === 401) {
      await lireCompte();
      const ok = await ouvrirConnexion('Cette action exige d’être connecté : elle sera enregistrée à votre nom.');
      if (!ok) return false;
      r = await fetch('/api/commande', { method: 'POST', body: corps });
    }
    // (lot 185) le numéro de la commande : la page attend que l'état publié l'ait prise en compte
    let seq = 0; try { if (r.ok) seq = +((await r.clone().json()).seq) || 0; } catch { seq = 0; }
    if (r.ok) relanceRapide(seq);
    return r.ok;
  } catch { return false; }
}
/* Après une action (03/11, « l'étoile met plusieurs secondes à apparaître ») :
   ce qui a changé ici se voit TOUT DE SUITE (apresActionLocale), puis l'état est
   relu sans attendre le battement suivant (jusqu'à 5 s) — deux fois, le serveur
   traitant la commande au début de son prochain tour. */
let relancesRapides = [];
/* (lot 185, « on peut pas enlever tout court ce phénomène de décalage ? ») La commande a un NUMÉRO : on demande au
   serveur, quelques octets toutes les 250 ms (/api/cmd-faite), si l'état publié l'a prise en compte — il la traite
   désormais après chaque étape de son tour et republie aussitôt —, et on relit l'état UNE fois, dès que c'est fait. Plus
   de relectures au jugé (0,4 / 1,2 / 2,5 / 4,5 s) qui tombaient parfois trop tôt, puis 5 s d'attente. Pendant
   l'attente, le pouls du pied de page tourne (« prise en compte… »). */
let cmdAttendue = 0, attenteCmd = null;
function relanceRapide(seq) {
  if (seq > 0) {
    for (const t of relancesRapides) clearTimeout(t);
    relancesRapides = [];
    cmdAttendue = Math.max(cmdAttendue, seq);
    if (attenteCmd) return;   // une attente en cours prendra aussi celle-ci
    const debut = Date.now();
    document.body.classList.add('cmd-en-cours');
    const tic = async () => {
      let faite = 0;
      try { const r = await fetch('/api/cmd-faite', { cache: 'no-store' }); if (r.ok) faite = +((await r.json()).faite) || 0; } catch { faite = 0; }
      if (faite >= cmdAttendue || Date.now() - debut > 30000) {
        attenteCmd = null; document.body.classList.remove('cmd-en-cours');
        battement();
        return;
      }
      attenteCmd = setTimeout(tic, 250);
    };
    attenteCmd = setTimeout(tic, 100);
    return;
  }
  // un serveur sans numéro de commande (version d'avant) : les relectures d'avant
  for (const t of relancesRapides) clearTimeout(t);
  // (06/11) le ping de surveillance ne bloque plus la collecte : une commande
  // se voit en 0,3 s le plus souvent, 1 s pour neuf sur dix (mesuré sur
  // l'instance d'essai). Une relecture plus tôt, une dernière pour les alertes.
  // (lot 145) en production, 3,5 s d'attente mesurées pour des horaires : le serveur traite désormais les commandes aussi
  // après son relevé et publie aussitôt ; une relecture de plus, à 2,5 s, entre celles qui encadraient ce délai
  relancesRapides = [400, 1200, 2500, 4500].map(ms => setTimeout(() => battement(), ms));
}
function apresActionLocale() {
  if (!$('#vueMachines').hidden && FENETRE_M.lignes.length) dessinerFenetreMachines(true);
}

/* --- fiche machine : ce que Phare sait désormais en plus ----------------- */
const ETAT_SERVICE = {
  demarre: { g: '✓', t: 'démarré', n: 'ok' }, arrete: { g: '✗', t: 'arrêté', n: 'critique' },
  absent: { g: '—', t: 'non installé', n: 'inconnu' }, transition: { g: '…', t: 'en cours de changement', n: 'alerte' },
  inconnu: { g: '?', t: 'état inconnu', n: 'inconnu' }
};
function ligneInfo(dl, cle, valeur, niveau) {
  const dt = document.createElement('dt'); dt.textContent = cle;
  const dd = document.createElement('dd');
  if (valeur instanceof Node) dd.append(valeur); else dd.textContent = valeur;
  if (niveau) dd.dataset.niveau = niveau;
  dl.append(dt, dd);
}
function dateFr(iso) { const d = new Date(iso); return isNaN(d) ? '' : d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit', year: 'numeric' }); }
/* Système et réseau (services, ports, branchement, Wi-Fi, liaison, prévision,
   certificat) en une carte, le poste (GLPI) et UniFi chacun dans la sienne :
   chaque état écrit en toutes lettres. */
// (lot 120) où la machine est branchée : le switch (sa fiche d'un clic), le port, la vitesse, ce qu'on sait de la prise
function boiteBranchement(m) {
  const b = m.branchement;
  const a = elt('button', 'lien-txt', b.switch + ' · port ' + b.port + (b.alias ? ' (' + b.alias + ')' : '')); a.type = 'button';
  a.title = 'Ouvrir la fiche du switch';
  a.onclick = () => { const x = machinesCache.find(y => y.ip === b.switchIp); if (x) ouvrirHote(x); };
  const box = elt('span'); box.append(a);
  if (b.cache) box.append(document.createTextNode(' — derrière un petit switch non supervisé (' + b.partage + ' appareils sur la prise)'));
  else if (b.partage > 1) box.append(document.createTextNode(' — ' + b.partage + ' appareils sur la prise (téléphone ou petit switch)'));
  if (b.vitesse) box.append(document.createTextNode(' · ' + (b.vitesse >= 1000 ? (b.vitesse / 1000) + ' Gb/s' : b.vitesse + ' Mb/s')));
  // une place vue il y a longtemps : la dernière connue (machine éteinte, partie)
  const ageB = b.vu ? (Date.now() - Date.parse(b.vu)) / 1000 : 0;
  if (ageB > 3600) box.append(document.createTextNode(' — vue il y a ' + dureeCourte(ageB)));
  return box;
}function blocFicheExtensions(m, corps) {
  if (m.glpi) cartePoste(m, corps);
  const s = carteFiche('Système et réseau');
  const dl = document.createElement('dl'); dl.className = 'sd-infos';
  if (m.systeme && !(m.metriques && m.metriques.disponible && m.metriques.os)) ligneInfo(dl, 'Système', m.systeme);
  // ce que la machine a dit d'elle-même pendant le relevé (négociation SMB,
  // découverte Ubiquiti, page d'accueil) — c'est ce qui a servi à la classer
  else if (m.systemeSmb && !(m.metriques && m.metriques.disponible && m.metriques.os)) ligneInfo(dl, 'Système', m.systemeSmb + ' — annoncé par la machine (SMB)');
  if (m.smb && (m.smb.dnsDomaine || m.smb.domaine)) ligneInfo(dl, 'Domaine', (m.smb.dnsDomaine || m.smb.domaine) + (m.smb.nom ? ' · nom NetBIOS ' + m.smb.nom : ''));
  if (m.ubnt && !m.unifi && (m.ubnt.modele || m.ubnt.plateforme)) ligneInfo(dl, 'Ubiquiti', [m.ubnt.modele || m.ubnt.plateforme, m.ubnt.firmware].filter(Boolean).join(' · '));
  // les services vus ouverts au relevé, puis ce qui est ouvert sans être au
  // schéma (informatif : seuls les services sensibles déclenchent une alerte)
  const svc = m.services || [];
  if (svc.length) {
    const sd = document.createElement('span'); sd.className = 'sd-svc';
    for (const x of svc) { const sp = document.createElement('span'); sp.className = 'svc'; sp.textContent = x.nom || x.port; sd.append(sp); }
    ligneInfo(dl, 'Services (' + svc.length + ')', sd);
  }
  if ((m.portsEnPlus || []).length) {
    const p = document.createElement('span');
    const sensibles = new Set(m.portsSensibles || []);
    m.portsEnPlus.forEach((x, i) => {
      if (i) p.append(document.createTextNode(', '));
      const sp = document.createElement('span');
      if (sensibles.has(x)) { sp.className = 'port-sensible'; sp.title = 'Service sensible : à vérifier'; }
      sp.textContent = x;
      p.append(sp);
    });
    p.append(document.createTextNode(' — ouverts, absents du schéma réseau'));
    ligneInfo(dl, 'Hors schéma', p);
  }
  if ((m.portsFantomes || []).length) ligneInfo(dl, 'Ports écartés', m.portsFantomes.join(', ') + ' — ouverts par le pare-feu pour n’importe quelle adresse, pas par la machine');
  if (m.web && (m.web.titre || m.web.serveur)) ligneInfo(dl, 'Page web', [m.web.titre, m.web.serveur].filter(Boolean).join(' — ') + ' (port ' + m.web.port + ')');
  // la version lue sans compte (iLO, ESXi, vCenter, FortiGate) et le test SMBv1 (onglet Sécurité, 03/11)
  const vi = m.versionInfra;
  if (vi && (vi.version || vi.erreur)) {
    const pc = String(vi.produit || ''), mi = pc.match(/(?:Lights-Out|iLO)\s*(\d)/i);
    const nomP = mi ? 'iLO ' + mi[1] : pc;
    ligneInfo(dl, 'Version', vi.version ? nomP + ' ' + vi.version + (vi.serveur ? ' — ' + vi.serveur : '') + (vi.raison ? ' — ⚠ ' + vi.raison + (vi.cves ? ' (' + vi.cves + ')' : '') : '') : nomP + ' — ' + vi.erreur,
      vi.gravite === 'critique' ? 'critique' : (vi.gravite ? 'alerte' : null));
  }
  if (m.smb1) ligneInfo(dl, 'SMBv1', m.smb1 === 'oui' ? '⚠ encore accepté : la porte de WannaCry, à désactiver' : 'refusé', m.smb1 === 'oui' ? 'critique' : null);
  if (m.finSupport) {
    const f = new Date(m.finSupport + 'T00:00:00');
    const j = Math.floor((f - Date.now()) / 86400000);
    if (j < 0) ligneInfo(dl, 'Correctifs', '✗ plus aucun depuis le ' + dateFr(f), 'critique');
    else if (j < 180) ligneInfo(dl, 'Correctifs', '⚠ jusqu’au ' + dateFr(f) + ' (dans ' + j + ' jours)', 'alerte');
    else ligneInfo(dl, 'Correctifs', 'jusqu’au ' + dateFr(f));
  }
  if (m.maintenance) ligneInfo(dl, 'Maintenance', '⏸ fenêtre « ' + m.maintenance + ' » en cours', 'alerte');
  // (lot 120) le branchement est dans la carte « Réseau » de la fiche (boiteBranchement)
  // Sa prise bagotte, se coupe, fait des erreurs (05/11) : ce n'est plus une
  // alerte — un poste, pas l'infrastructure —, mais sa fiche le dit, et celle
  // de son switch liste ses prises de postes instables.
  for (const p of ((dernierEtat && dernierEtat.prisesPostes) || [])) {
    const surLui = p.switchIp === m.ip;
    if (!surLui && !listeDe(p.machines).some(x => x.ip === m.ip)) continue;
    const quoi = String(p.raison || '').replace(/^Port \S+( \([^)]*\))? ?:? ?/, '');
    const qui = listeDe(p.machines).map(x => x.nom).join(', ');
    ligneInfo(dl, 'Prise instable', (surLui ? 'port ' + p.port + (qui ? ' (' + qui + ')' : ' (appareil inconnu)') : p.switch + ' · port ' + p.port) + ' : ' + quoi
      + (p.fois > 1 ? ' — ' + p.fois + ' fois en 7 jours' : ''), 'alerte');
  }
  // en Wi-Fi (contrôleur UniFi) : sa borne, la bande, la force du signal
  if (m.wifi) {
    const w = m.wifi;
    const a = document.createElement('button'); a.type = 'button'; a.className = 'lien-txt';
    a.textContent = w.borne || w.borneIp; a.title = 'Ouvrir la fiche de la borne';
    a.onclick = () => { const x = machinesCache.find(y => y.ip === w.borneIp); if (x) ouvrirHote(x); };
    const box = document.createElement('span'); box.append(document.createTextNode('sur '), a);
    const ageW = w.vu ? (Date.now() - Date.parse(w.vu)) / 1000 : 0;
    box.append(document.createTextNode([w.bande, w.signal != null ? 'signal ' + w.signal + ' dBm' : '', w.reseau].filter(Boolean).map(x => ' · ' + x).join('')
      + (ageW > 3600 ? ' — vu il y a ' + dureeCourte(ageW) : '')));
    ligneInfo(dl, 'Wi-Fi', box, w.signal != null && w.signal < -80 ? 'alerte' : null);
  }
  // (lot 288, « les échecs d'authentification des appareils en Wi-Fi ») ses connexions refusées des dernières 24 h, lues
  // dans le contrôleur UniFi (page « Insights » de l'appareil) : combien, pourquoi, sur quel réseau et quelle borne
  if (m.wifiEchecs && m.wifiEchecs.ko > 0) {
    const e = m.wifiEchecs;
    const quand = e.dernierKo ? ' — le dernier ' + (Date.now() - Date.parse(e.dernierKo) < 86400000 ? 'à ' + new Date(e.dernierKo).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : 'le ' + dateFr(e.dernierKo)) : '';
    const bloque = e.ko >= 10 && !e.ok;
    ligneInfo(dl, 'Échecs Wi-Fi', e.ko + ' en 24 h' + (e.ok ? ', ' + e.ok + ' connexion' + (e.ok > 1 ? 's' : '') + ' réussie' + (e.ok > 1 ? 's' : '') : ', aucune connexion réussie')
      + (e.raisons ? ' (' + e.raisons + ')' : '') + (e.ssid ? ' · ' + e.ssid : '') + (e.borne ? ' · borne ' + e.borne : '') + quand,
    bloque || e.ko >= 30 ? 'alerte' : null);
  }
  if (m.lien && m.lien.moy != null) {
    const l = m.lien;
    const hab = (l.ref != null && Math.abs(l.ref - l.moy) >= 3) ? ' (habituellement ' + Math.round(l.ref) + ' ms)' : '';
    const niv = (l.degradee >= 2 || l.instable >= 2 || l.pertes >= 2) ? 'alerte' : null;
    ligneInfo(dl, 'Liaison', l.moy + ' ms' + hab + ' · gigue ' + l.gigue + ' ms · pertes ' + l.perte + ' %', niv);
  }
  if (m.prevision) {
    const p = m.prevision;
    if (p.jours != null) ligneInfo(dl, 'Prévision', p.lettre + ' plein dans ' + p.jours + ' jour' + (p.jours > 1 ? 's' : '') + ' au rythme actuel (+' + String(p.pente).replace('.', ',') + ' %/jour)', p.jours <= 3 ? 'critique' : (p.jours <= 14 ? 'alerte' : null));
    else ligneInfo(dl, 'Prévision', p.lettre + ' : remplissage stable sur 7 jours');
  }
  if (m.certificat) {
    const c = m.certificat;
    ligneInfo(dl, 'Certificat', (c.etat === 'ok' ? '' : (c.etat === 'critique' ? '✗ ' : '⚠ ')) + c.raison + ' · port ' + c.port + (c.autoSigne ? ' · auto-signé' : ''), c.etat === 'ok' ? null : c.etat);
  }
  if (dl.children.length) { s.append(dl); corps.append(s); }
  // ce que le contrôleur UniFi dit de l'appareil
  if (m.unifi) {
    const u = m.unifi;
    const su = carteFiche('UniFi');
    const du = document.createElement('dl'); du.className = 'sd-infos';
    ligneInfo(du, 'Appareil', [u.modele, u.version ? 'version ' + u.version + (u.majDisponible ? ' (mise à jour disponible)' : '') : '', u.clients != null ? u.clients + ' client' + (u.clients > 1 ? 's' : '') : '', u.temperatureC != null ? Math.round(u.temperatureC) + ' °C' : ''].filter(Boolean).join(' · ')
      + (u.etat && u.etat !== 'connecte' ? ' — ' + u.etat.replace(/-/g, ' ') : ''), u.etat && u.etat !== 'connecte' ? 'critique' : (u.surchauffe ? 'alerte' : null));
    // le câble qui le relie : vitesse négociée, celle dont il est capable, et où
    if (u.uplinkVitesse && u.uplinkType === 'wire') {
      const lent = lienLent(m), e = m.type === 'Borne Wi-Fi' ? 'e' : '';
      ligneInfo(du, 'Câble', (lent ? '⚠ ' : '') + debitMbs(u.uplinkVitesse)
        + (u.uplinkMax > u.uplinkVitesse ? ' (l’appareil sait aller à ' + debitMbs(u.uplinkMax) + ')' : '')
        + (u.uplinkNom ? ' · branché' + e + ' sur ' + u.uplinkNom + (u.uplinkPort ? ', port ' + u.uplinkPort : '') : '')
        + (lent ? ' — câble, prise ou port à vérifier' : ''), lent ? 'alerte' : null);
    }
    if (u.satisfaction != null) ligneInfo(du, 'Qualité Wi-Fi', u.satisfaction + ' % de satisfaction des clients', u.satisfaction < 50 ? 'alerte' : null);
    // chaque radio : le 2,4 GHz est encombré partout (voisins) ; 5 et 6 GHz saturés à 80 %
    for (const r of (u.radios || [])) {
      const sature = (r.radio === 'na' || r.radio === '6e') && r.occupation >= 80;
      ligneInfo(du, 'Wi-Fi ' + r.bande, [r.canal ? 'canal ' + r.canal : '', r.occupation != null ? 'canal occupé à ' + r.occupation + ' %' : '', r.clients + ' client' + (r.clients > 1 ? 's' : '')].filter(Boolean).join(' · '), sature ? 'alerte' : null);
    }
    su.append(du); corps.append(su);
  }
}
/* Le poste vu par l'agent GLPI (Glpi.ps1) : modèle, mémoire, processeur, et
   chaque volume en jauge avec son chiffrement. Ce sont les chiffres du dernier
   inventaire de l'agent, pas une mesure en direct : la date est écrite dessous. */
/* (ADRIA, 23/12, « savoir si un PC est en veille ») l'état que le PC envoie lui-même (m.etatPc, EtatPostes.ps1), avec les mêmes règles
   que Get-EtatPc : perime = il ne vaut plus, on ne sait que ce que dit le ping */
function etatPcDirect(m) {
  const e = m && m.etatPc, age = e ? (Date.now() - new Date(e.recu)) / 60000 : NaN; if (isNaN(age)) return null;
  const veille = e.etat === 'veille', repond = m.etat !== 'injoignable';
  return { veille, repond, age, allumes: e.allumes, ecrans: e.ecrans, dalles: e.dalles, depuis: e.depuis ? new Date(e.depuis) : null, perime: veille ? age > 10080 || (repond && !e.connectee && age > 12) : age > 12 };
}
function tuileEtatPc(m, tuile) {
  const e = etatPcDirect(m); if (!e) return;
  const quand = e.depuis && !isNaN(e.depuis) ? ' depuis ' + (e.depuis.toDateString() === new Date().toDateString() ? '' : 'le ' + e.depuis.toLocaleDateString('fr-FR', { day: 'numeric', month: 'long' }) + ' à ') + e.depuis.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : '';
  if (e.perime) { if (e.repond) tuile('État', '—', 'plus de nouvelles du PC depuis ' + dureeCourte(e.age * 60), null, 'Le PC répond au ping, mais son script « Phare - état du PC » n’envoie plus rien'); return; }
  if (!e.repond && !e.veille) return;   // éteint à l'instant : son dernier mot ne vaut plus
  const n = e.ecrans || 0, ecrans = n ? n + ' écran' + (n > 1 ? 's' : '') + (e.dalles ? ' et celui du PC' : '') : (e.dalles ? 'écran du PC' : 'écran');
  tuile('État', e.veille ? 'En veille' : 'Actif', e.veille ? quand.trim() : (e.allumes === false ? 'écrans éteints' + quand : e.allumes == null ? 'état des écrans inconnu' : ecrans + (n > 1 || (n && e.dalles) ? ' allumés' : ' allumé')), null, 'Envoyé par le PC lui-même, à chaque changement');
}
function cartePoste(m, corps) {
  const g = m.glpi;
  const base = (dernierEtat && dernierEtat.glpi && dernierEtat.glpi.url) ? String(dernierEtat.glpi.url).replace(/\/+$/, '') : '';
  let lien = null;
  if (base && g.id) {
    lien = document.createElement('a'); lien.className = 'lien-txt'; lien.target = '_blank'; lien.rel = 'noopener';
    lien.href = base + '/front/computer.form.php?id=' + encodeURIComponent(g.id); lien.textContent = 'ouvrir dans GLPI ↗';
  }
  const s = carteFiche('Poste', lien);
  if (g.modele || g.fabricant) {
    const md = document.createElement('div'); md.className = 'sd-modele';
    const fort = document.createElement('strong'); fort.textContent = g.modele || g.fabricant;
    const sous = document.createElement('span'); sous.textContent = [g.modele ? g.fabricant : '', g.typeGlpi, g.serie ? 'n° de série ' + g.serie : ''].filter(Boolean).join(' · ');
    md.append(fort); if (sous.textContent) md.append(sous);
    s.append(md);
  }
  const sys = disqueSysteme(g);
  const tuiles = document.createElement('div'); tuiles.className = 'sd-tuiles';
  const tuile = (libelle, valeur, detail, niveau, titre) => {
    const t = document.createElement('div'); t.className = 'sd-tuile'; if (niveau) t.dataset.niveau = niveau; if (titre) t.title = titre;
    const l = document.createElement('span'); l.className = 'st-l'; l.textContent = libelle;
    const v = document.createElement('span'); v.className = 'st-v'; v.textContent = valeur;
    t.append(l, v);
    if (detail) { const d = document.createElement('span'); d.className = 'st-s'; d.textContent = detail; t.append(d); }
    tuiles.append(t);
  };
  tuile('Mémoire', g.ramMo ? goMo(g.ramMo) : '—', g.ramMo ? 'installée' : 'non inventoriée');
  tuile('Processeur', g.cpu ? cpuCourt(g.cpu) : '—', g.coeurs ? g.coeurs + ' cœurs' : '', null, g.cpu || '');
  const bl = BITLOCKER[g.bitlocker];
  tuile('BitLocker', bl ? bl.t : '—', bl ? 'disque système ' + (sys ? sys.lecteur : '') : 'pas d’information', bl ? bl.n : null,
    g.bitlocker === 'non' && sys && sys.outil ? sys.outil + ' présent sur le poste, pas activé' : '');
  // (lot 173, « les sessions Windows connectées sur les PC » → d'abord par GLPI) la personne connectée quand l'agent GLPI
  // a fait son inventaire (champ « contact ») : pas du direct — l'heure de l'inventaire est dite dessous
  if (g.utilisateur) {
    const di = g.inventaire ? new Date(String(g.inventaire).replace(' ', 'T')) : null;
    tuile('Utilisateur', g.utilisateur, di && !isNaN(di) ? 'connecté à l’inventaire du ' + di.toLocaleString('fr-FR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }) : 'au dernier inventaire',
      null, 'La session ouverte quand l’agent GLPI a fait son inventaire — ce n’est pas une mesure en direct');
  }
  tuileEtatPc(m, tuile);
  // (ADRIA, 23/12) les écrans de bureau reliés au PC, comptés dans sa consommation estimée
  if ((g.ecrans || []).length) {
    const par = new Map(); for (const e of g.ecrans) par.set(e || 'modèle inconnu', (par.get(e || 'modèle inconnu') || 0) + 1);
    tuile(g.ecrans.length > 1 ? 'Écrans' : 'Écran', String(g.ecrans.length), [...par].map(([n, k]) => n + (k > 1 ? ' × ' + k : '')).join(', '), null, 'Les écrans branchés sur ce PC quand l’agent GLPI a fait son inventaire');
  }
  s.append(tuiles);
  // les logiciels à risque du poste (onglet Sécurité, 03/11)
  if ((g.logiciels || []).length) {
    const lr = document.createElement('div'); lr.className = 'sd-logiciels';
    const t = document.createElement('span'); t.className = 'sd-l-titre'; t.textContent = 'Logiciels à risque';
    lr.append(t);
    for (const l of g.logiciels) {
      const p = document.createElement('span'); p.className = 'mg-puce';
      p.dataset.niveau = l.g === 'critique' ? 'critique' : (l.g === 'info' ? '' : 'alerte');
      p.textContent = l.l + (l.v ? ' ' + String(l.v).replace(/^ad /, '') : '');
      const regle = ((dernierEtat && dernierEtat.securite && dernierEtat.securite.logiciels) || []).find(x => x.id === l.r);
      if (regle) p.title = regle.raison + (regle.cves ? ' (' + regle.cves + ')' : '');
      lr.append(p);
    }
    s.append(lr);
  }
  // chaque volume : la barre est la place prise, le texte la place qui reste
  for (const d of (g.disques || [])) {
    if (!d.totalMo) continue;
    const libre = d.libreMo / d.totalMo * 100;
    const jg = jaugeFiche('Disque ' + d.lecteur, 100 - libre, libre < 5 ? 'critique' : (libre < 10 ? 'alerte' : 'ok'), goMo(d.libreMo) + ' libres sur ' + goMo(d.totalMo));
    const pu = document.createElement('span'); pu.className = 'mg-puce';
    if (d.chiffre === 1) { pu.textContent = '🔒 chiffré'; pu.dataset.niveau = 'ok'; }
    else if (d.chiffre === 2) { pu.textContent = '◐ partiel'; pu.dataset.niveau = 'alerte'; }
    else if (d.chiffre === 0) { pu.textContent = '⚠ non chiffré'; if (d === sys) pu.dataset.niveau = 'alerte'; if (d.outil) pu.title = d.outil + ' présent, pas activé'; }
    if (pu.textContent) jg.querySelector('.mg-nom').append(pu);
    s.append(jg);
  }
  if (g.inventaire) {
    const age = (Date.now() - Date.parse(String(g.inventaire).replace(' ', 'T'))) / 1000;
    const p = document.createElement('p'); p.className = 'sd-pied';
    p.textContent = 'Inventaire de l’agent GLPI le ' + String(g.inventaire).replace(/^(\d{4})-(\d\d)-(\d\d)\s+(\d\d:\d\d).*$/, '$3/$2/$1 à $4') + (age > 7 * 86400 ? ' — il y a ' + dureeCourte(age) : '');
    if (age > 30 * 86400) p.dataset.niveau = 'alerte';
    s.append(p);
  }
  corps.append(s);
}
/* Services Windows (déduits du rôle) et compteurs de performance. */
function blocServices(mt, corps, jauge) {
  // (lot 93, 17/11 : « pourquoi je les vois alors qu'il n'y a pas ces services sur ce serveur ? ») une case par service
  // INSTALLÉ seulement ; un service que le rôle documenté laissait attendre mais absent n'est plus qu'une ligne discrète
  // sous la grille (l'écart avec le schéma reste dit) ; ceux de Microsoft 365, demandés partout, absents : rien du tout
  const tous = mt.services || [];
  const installes = tous.filter(s => s.etat !== 'absent');
  const absents = tous.filter(s => s.etat === 'absent' && !SERVICES_SI_PRESENTS.has(s.nom));
  if (installes.length || absents.length) {
    const h = document.createElement('h3'); h.textContent = 'Services Windows';
    const sous = document.createElement('span'); sous.className = 'compte'; sous.textContent = 'déduits du rôle documenté';
    h.append(' ', sous); corps.append(h);
    const ul = document.createElement('ul'); ul.className = 'sd-services';
    for (const s of installes) {
      const e = ETAT_SERVICE[s.etat] || ETAT_SERVICE.inconnu;
      const li = document.createElement('li'); li.dataset.niveau = e.n;
      const g = document.createElement('span'); g.className = 'sv-g'; g.textContent = e.g; g.setAttribute('aria-hidden', 'true');
      const n = document.createElement('span'); n.className = 'sv-nom'; n.textContent = LIBELLE_SERVICE[s.nom] || s.nom;
      const t = document.createElement('span'); t.className = 'sv-etat'; t.textContent = e.t;
      li.title = s.nom; li.append(g, n, t); ul.append(li);
    }
    if (installes.length) corps.append(ul);
    if (absents.length) {
      const p = document.createElement('p'); p.className = 'sv-absents';
      const pl = absents.length > 1;
      p.textContent = (pl ? 'Attendus' : 'Attendu') + ' d’après le rôle, mais ' + (pl ? 'absents' : 'absent') + ' de ce serveur : ' + absents.map(s => LIBELLE_SERVICE[s.nom] || s.nom).join(', ');
      p.title = absents.map(s => s.nom).join(', ');
      corps.append(p);
    }
  }
  for (const k of (mt.compteurs || [])) {
    if (k.nom === 'Consommation') continue;   // (ADRIA, 23/12) en watts : une ligne de la carte « Métriques », pas une jauge
    const niv = (k.seuilCritique != null && k.valeur >= k.seuilCritique) ? 'critique' : ((k.seuilAlerte != null && k.valeur >= k.seuilAlerte) ? 'alerte' : 'ok');
    corps.append(jauge(k.nom, k.unite === '%' ? k.valeur : 0, niv, k.valeur + (k.unite === '%' ? ' %' : ' ' + k.unite)));
  }
}
/* (lot 75) Conteneurs Docker du serveur qui héberge Phare. La liste vient d'un fichier que la tâche
   planifiée de l'hôte écrit chaque minute (Conteneurs.ps1). L'état est écrit en toutes lettres, la
   couleur ne fait que le redire. Un conteneur arrêté n'est « tombé » (rouge) que si Phare l'avait vu en
   marche : c'est l'alerte infra-DOCKER… de la machine qui le dit, pas la seule liste — un vieux
   conteneur arrêté de longue date reste neutre. */
const GLYPHE_CONTENEUR = { ok: '✓', alerte: '⚠', critique: '✗', neutre: '■' };
const RANG_CONTENEUR = { critique: 0, alerte: 1, ok: 2, neutre: 3 };
// « 3 weeks » → « 3 sem. » ; « About a minute » → « environ 1 min »
function dureeDocker(t) {
  t = String(t || '').trim();
  if (/^less than a second$/i.test(t)) return 'moins d’une seconde';
  const r = /^(about )?(an?|\d+) ([a-z]+?)s?$/i.exec(t);
  if (!r) return t;
  const n = /^an?$/i.test(r[2]) ? 1 : +r[2];
  const u = { second: 's', minute: 'min', hour: 'h', day: 'j', week: 'sem.', month: 'mois', year: n > 1 ? 'ans' : 'an' }[r[3].toLowerCase()];
  return u ? (r[1] ? 'environ ' : '') + n + ' ' + u : t;
}
function statutDocker(c) {
  const s = String(c.statut || '');
  let r;
  const sante = c.sante === 'healthy' ? ' · contrôle de santé : bon' : (c.sante === 'unhealthy' ? ' · contrôle de santé : ÉCHEC' : (c.sante === 'starting' ? ' · contrôle de santé en cours' : ''));
  if (c.etat === 'running' && (r = /^Up (.+?)(?: \(.*\))?$/.exec(s))) return 'en marche depuis ' + dureeDocker(r[1]) + sante;
  if (c.etat === 'paused' && (r = /^Up (.+?)(?: \(.*\))?$/.exec(s))) return 'en pause (en marche depuis ' + dureeDocker(r[1]) + ')';
  if (c.etat === 'exited' && (r = /^Exited \((-?\d+)\) (.+) ago$/.exec(s))) return 'arrêté il y a ' + dureeDocker(r[2]) + ' (code ' + r[1] + ')';
  if (c.etat === 'restarting' && (r = /^Restarting \((-?\d+)\) (.+) ago$/.exec(s))) return 'redémarre en boucle (dernier arrêt il y a ' + dureeDocker(r[2]) + ', code ' + r[1] + ')';
  if (c.etat === 'created') return 'créé, jamais démarré';
  if (c.etat === 'dead') return 'mort (à supprimer)';
  return s || c.etat;
}
// niveau d'un conteneur (ok, alerte, critique, neutre) : l'alerte de Phare si elle existe, sinon son état Docker.
// Partagé avec le bilan de l'accueil (accueil.js) : un seul endroit dit ce qui est « tombé ».
function niveauConteneur(c, alParType) {
  const al = alParType['infra-DOCKER' + String(c.nom || '').replace(/[^A-Za-z0-9]/g, '')];
  if (al) return al === 'critique' ? 'critique' : 'alerte';
  if (c.etat === 'running') return c.sante === 'unhealthy' ? 'alerte' : 'ok';
  if (c.etat === 'restarting' || c.etat === 'paused') return 'alerte';
  return 'neutre';
}
window.niveauConteneur = niveauConteneur;
// (lot 118) les versions dans un conteneur, pour la fiche : « PHP 8.5.10 », celles à risque d'abord, l'infobulle dit tout
function pucesVersions(c, versions) {
  const v = versions && (versions.conteneurs || []).find(x => x.nom === c.nom);
  if (!v || !(v.composants || []).length) return null;
  const RANG_P = { critique: 0, alerte: 1, info: 2, ok: 3, inconnu: 4 };
  const niv = (cp) => { const exp = (cp.avis || []).some(a => a.x); if (exp) return 'critique'; if (cp.statut === 'fin' || (cp.avis || []).length) return 'alerte'; if (cp.statut === 'retard' || cp.statut === 'bientot') return 'info'; return cp.v ? 'ok' : 'inconnu'; };
  const d = document.createElement('div'); d.className = 'cn-versions';
  const cps = v.composants.slice().sort((a, b) => RANG_P[niv(a)] - RANG_P[niv(b)]);
  for (const cp of cps.slice(0, 4)) {
    const s = document.createElement('span'); s.className = 'cn-v'; s.dataset.niveau = niv(cp);
    s.textContent = cp.lib + (cp.v ? ' ' + cp.v + (cp.approche ? '…' : '') : '');
    s.title = [cp.lib + (cp.v ? ' ' + cp.v : ''), cp.statut === 'fin' ? 'plus suivi' + (cp.fin ? ' depuis le ' + cp.fin.split('-').reverse().join('/') : '') : (cp.statut === 'retard' ? cp.dernier + ' est sortie' : ''), (cp.avis || []).map(a => a.ref).join(', ')].filter(Boolean).join('\n');
    d.append(s);
  }
  if (cps.length > 4) { const s = document.createElement('span'); s.className = 'cn-v'; s.dataset.niveau = 'inconnu'; s.textContent = '+' + (cps.length - 4); s.title = cps.slice(4).map(cp => cp.lib + ' ' + (cp.v || '?')).join('\n'); d.append(s); }
  return d;
}
function carteConteneurs(dk, alParType) {
  const liste = dk.liste;
  const lignes = liste.map(c => ({ c, niveau: niveauConteneur(c, alParType) })).sort((a, b) => (RANG_CONTENEUR[a.niveau] - RANG_CONTENEUR[b.niveau]) || String(a.c.nom).localeCompare(String(b.c.nom), 'fr'));
  const marche = liste.filter(c => c.etat === 'running').length;
  const aside = document.createTextNode(marche + ' / ' + liste.length + ' en marche · liste lue' + horodateCourt(dk.lu));
  const s = carteFiche('Conteneurs Docker', aside);
  const ul = document.createElement('ul'); ul.className = 'sd-conteneurs';
  for (const { c, niveau } of lignes) {
    const li = document.createElement('li'); li.dataset.niveau = niveau;
    li.title = [c.image, c.projet ? 'projet ' + c.projet + (c.service ? ' · service ' + c.service : '') : '', c.ports ? 'ports ' + c.ports : '', c.cree ? 'créé ' + c.cree : '', 'Docker : ' + c.statut].filter(Boolean).join('\n');
    const g = document.createElement('span'); g.className = 'cn-g'; g.textContent = GLYPHE_CONTENEUR[niveau]; g.setAttribute('aria-hidden', 'true');
    const t = document.createElement('div'); t.className = 'cn-t';
    const l1 = document.createElement('div'); l1.className = 'cn-l1';
    const n = document.createElement('span'); n.className = 'cn-nom'; n.textContent = c.nom;
    const im = document.createElement('span'); im.className = 'cn-image'; im.textContent = c.image;
    l1.append(n, im);
    const st = document.createElement('div'); st.className = 'cn-statut'; st.textContent = statutDocker(c);
    t.append(l1, st);
    const pv = pucesVersions(c, dk.versions); if (pv) t.append(pv);
    li.append(g, t); ul.append(li);
  }
  s.append(ul);
  const p = document.createElement('p'); p.className = 'sd-pied';
  p.textContent = 'Lus toutes les minutes sur le serveur (docker ps). Un conteneur arrêté n’alerte que si Phare l’avait vu en marche.' +
    (dk.versions && dk.versions.nRisque ? ' ' + dk.versions.nRisque + (dk.versions.nRisque > 1 ? ' versions à risque' : ' version à risque') + ' : détail dans Sécurité, onglet Conteneurs.' : '');
  s.append(p);
  return s;
}
/* (ADRIA, modification locale, 07/12/2026, « remonter s'il y a des tâches planifiées sur les serveurs, dire ce que c'est,
   la dernière fois exécutée ») LES TÂCHES PLANIFIÉES d'un serveur Windows, envoyées toutes les 15 minutes par sa tâche
   « Phare - tâches planifiées » (outils/taches-serveurs, TachesServeurs.ps1), sans celles de Windows (dossier \Microsoft\).
   Les tâches en défaut d'abord. L'état est écrit en toutes lettres, la couleur ne fait que le redire : orange = en échec
   ou en retard (une alerte est ouverte), gris = désactivée, ou un échec de plus de 30 jours (montré, sans alerte). */
const RANG_TACHE_SRV = { critique: 0, alerte: 1, ok: 2, neutre: 3 };
function niveauTacheServeur(t) {
  if (t.probleme) return t.probleme.alerte ? 'alerte' : 'neutre';
  return t.etat === 'Disabled' ? 'neutre' : 'ok';
}
function dateTacheServeur(s) {
  if (!s) return '';
  const d = new Date(s);
  if (isNaN(d)) return String(s);
  return d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit', year: 'numeric' }) + ' à ' + d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
}
function carteTachesServeur(tw) {
  const liste = Array.isArray(tw.taches) ? tw.taches : [];
  const lignes = liste.map(t => ({ t, niveau: niveauTacheServeur(t) })).sort((a, b) => (RANG_TACHE_SRV[a.niveau] - RANG_TACHE_SRV[b.niveau]) || String(a.t.nom).localeCompare(String(b.t.nom), 'fr'));
  const enDefaut = lignes.filter(x => x.niveau === 'alerte').length, inactives = liste.filter(t => t.etat === 'Disabled').length;
  const resume = liste.length ? [liste.length + (liste.length > 1 ? ' tâches' : ' tâche'), enDefaut ? enDefaut + ' en défaut' : '', inactives ? inactives + (inactives > 1 ? ' désactivées' : ' désactivée') : ''].filter(Boolean).join(' · ') + ' · ' : '';
  const s = carteFiche('Tâches planifiées', document.createTextNode(resume + 'envoyées' + horodateCourt(tw.recuLe)));
  if (tw.perime) {
    const p = document.createElement('p'); p.className = 'sd-attente'; p.dataset.niveau = 'alerte';
    p.textContent = 'Plus d’envoi de ce serveur depuis le ' + dateTacheServeur(tw.recuLe) + ' : cette liste n’est plus à jour (sa tâche « Phare - tâches planifiées » est-elle arrêtée ?).';
    s.append(p);
  }
  if (!liste.length) {
    const p = document.createElement('p'); p.className = 'sd-attente'; p.textContent = 'Aucune tâche planifiée en dehors de celles de Windows.';
    s.append(p); return s;
  }
  const ul = document.createElement('ul'); ul.className = 'sd-conteneurs';
  for (const { t, niveau } of lignes) {
    const dossier = String(t.dossier || '').replace(/^\\+|\\+$/g, '');
    const complet = (dossier ? '\\' + dossier + '\\' : '') + t.nom;
    const li = document.createElement('li'); li.dataset.niveau = niveau;
    li.title = [complet, t.description, t.action ? 'Lance : ' + t.action : '', t.compte ? 'Compte : ' + t.compte : '', t.auteur ? 'Créée par : ' + t.auteur : '', t.planif ? 'Quand : ' + t.planif : ''].filter(Boolean).join('\n');
    const g = document.createElement('span'); g.className = 'cn-g'; g.textContent = GLYPHE_CONTENEUR[niveau]; g.setAttribute('aria-hidden', 'true');
    const tx = document.createElement('div'); tx.className = 'cn-t';
    const l1 = document.createElement('div'); l1.className = 'cn-l1';
    const n = document.createElement('span'); n.className = 'cn-nom'; n.textContent = t.nom;
    const q = document.createElement('span'); q.className = 'cn-image'; q.textContent = [dossier ? '\\' + dossier : '', t.planif].filter(Boolean).join(' · ');
    l1.append(n, q);
    const st = document.createElement('div'); st.className = 'cn-statut';
    const prochaine = t.prochaine && t.etat !== 'Disabled' ? ' · prochaine le ' + dateTacheServeur(t.prochaine) : '';
    if (t.probleme) st.textContent = (t.probleme.genre === 'retard' ? 'En retard : ' : '') + t.probleme.texte + (t.probleme.alerte ? '' : ' (il y a plus de 30 jours, sans alerte)') + prochaine;
    else if (t.etat === 'Disabled') st.textContent = 'Désactivée' + (t.derniere ? ' · dernière exécution le ' + dateTacheServeur(t.derniere) + (t.texteResultat ? ' : ' + t.texteResultat : '') : '');
    else if (t.etat === 'Running') st.textContent = 'En cours d’exécution' + (t.derniere ? ' depuis le ' + dateTacheServeur(t.derniere) : '');
    else st.textContent = (t.derniere ? 'Dernière exécution le ' + dateTacheServeur(t.derniere) + (t.texteResultat ? ' : ' + t.texteResultat : '') : 'Jamais lancée') + prochaine;
    tx.append(l1, st);
    if (t.description) { const dsc = document.createElement('div'); dsc.className = 'cn-image'; dsc.textContent = t.description.length > 160 ? t.description.slice(0, 159) + '…' : t.description; tx.append(dsc); }
    li.append(g, tx); ul.append(li);
  }
  s.append(ul);
  const p = document.createElement('p'); p.className = 'sd-pied';
  p.textContent = 'Envoyées toutes les 15 minutes par le serveur (sans les tâches de Windows). Une tâche en échec ou en retard ouvre une alerte ; un échec de plus de 30 jours se montre sans alerter. Survolez une tâche pour voir ce qu’elle lance et sous quel compte.';
  s.append(p);
  return s;
}
/* Imprimante : consommables lus en SNMP toutes les heures (Imprimantes.ps1).
   L'état est écrit en toutes lettres, la couleur de la barre ne fait que le
   redire. Un bac de récupération se lit à l'envers : son pourcentage est la
   place qui RESTE, il est « presque plein » quand il est bas. */
const NIVEAU_CONSO = { vide: 'critique', bas: 'alerte', ok: 'ok', inconnu: 'inconnu' };
// (lot 280) une pièce d'usure se dit « en fin de vie », pas « vide » ; son pourcentage est sa durée de vie restante
// (la même liste qu'Imprimantes.ps1, IMPR_TYPES_USURE)
const TYPES_USURE = new Set(['Tambour', 'Développeur', 'Unité de fusion', 'Unité de nettoyage', 'Unité de transfert', 'Fil corona']);
function texteConsommable(c) {
  if (c.pct == null) return c.etat === 'ok' ? (c.recepteur ? 'pas encore plein (place non chiffrée)' : 'il en reste (niveau non chiffré)') : 'niveau inconnu';
  if (c.recepteur) {
    if (c.etat === 'vide') return '✗ plein — à remplacer';
    if (c.etat === 'bas') return '⚠ presque plein (' + c.pct + ' % de place)';
    return c.pct + ' % de place';
  }
  if (TYPES_USURE.has(c.type)) {
    if (c.etat === 'vide') return '✗ fin de vie (' + c.pct + ' %) — à remplacer';
    if (c.etat === 'bas') return '⚠ ' + c.pct + ' % de vie — à commander';
    return c.pct + ' % de vie';
  }
  if (c.etat === 'vide') return '✗ vide (' + c.pct + ' %)';
  if (c.etat === 'bas') return '⚠ ' + c.pct + ' % — à commander';
  return c.pct + ' %';
}
// pastille de la couleur du toner : décorative, le nom du consommable la dit déjà
const COULEUR_COLORANT = [[/black|noir/i, '#1f1f1f'], [/cyan/i, '#009fe3'], [/magenta/i, '#e6007e'], [/yellow|jaune/i, '#ffd500']];
function pastilleCouleur(couleur) {
  const t = COULEUR_COLORANT.find(([re]) => re.test(String(couleur || '')));
  if (!t) return null;
  const s = document.createElement('span'); s.className = 'cs-pastille'; s.style.background = t[1];
  s.setAttribute('aria-hidden', 'true'); return s;
}
function blocImprimante(m, corps, jauge) {
  const im = m.imprimante;
  if (!im || !im.lu) return;
  const h = document.createElement('h3'); h.textContent = 'Consommables';
  const sous = document.createElement('span'); sous.className = 'compte'; sous.textContent = 'relevés' + horodateCourt(im.lu);
  h.append(' ', sous); corps.append(h);
  const dl = document.createElement('dl'); dl.className = 'sd-infos';
  if (im.modele) ligneInfo(dl, 'Modèle', im.modele);
  if (im.serie) ligneInfo(dl, 'N° de série', im.serie);
  if (im.pages != null) ligneInfo(dl, 'Pages imprimées', fmtNb(im.pages) + ' depuis la mise en service');
  const err = im.erreurs || [];
  if (err.length) ligneInfo(dl, 'En ce moment', '⚠ ' + err.join(' · '), 'alerte');
  for (const a of (im.alertes || [])) if (!err.includes(a)) ligneInfo(dl, 'Signalé', a);
  if (dl.children.length) corps.append(dl);
  for (const c of (im.consommables || [])) {
    const niv = NIVEAU_CONSO[c.etat] || 'inconnu';
    const g = jauge(c.nom, c.pct != null ? c.pct : 0, niv, texteConsommable(c));
    // la jauge ne connaît que ok / alerte / critique : un niveau inconnu n'est pas « ✓ »
    if (niv === 'inconnu' && g.firstChild) g.firstChild.replaceWith(pastilleEtat('inconnu'));
    const p = pastilleCouleur(c.couleur), n = g.querySelector('.mg-nom');
    if (p && n) n.prepend(p, ' ');
    corps.append(g);
  }
}
/* Switch : inventaire matériel lu en SNMP (ENTITY-MIB, branche HP, sysDescr).
   La version logicielle est comparée à celle des switchs du même modèle du
   PARC : Phare tourne hors ligne, il ne connaît pas la dernière publiée. Deux
   familles de logiciel sous un même nom de modèle (YA / YB sur les 2530) ne se
   comparent pas : leurs numéros ne disent rien l'un de l'autre. */
const familleLogiciel = (v) => String(v || '').replace(/[\d.\s]+/g, ' ').trim().split(' ')[0];
function versionEnRetard(mat) {
  const g = ((dernierEtat && dernierEtat.versionsSwitchs) || []).find(x => x.modele === (mat.modele || mat.reference));
  const recente = g && g.versions && g.versions.length ? g.versions[0].version : null;
  if (!recente || recente === mat.logiciel || familleLogiciel(recente) !== familleLogiciel(mat.logiciel)) return null;
  return recente;
}
function blocMateriel(m, corps) {
  const mt = m.materiel;
  if (!mt) return;
  const h = document.createElement('h3'); h.textContent = 'Matériel';
  const sous = document.createElement('span'); sous.className = 'compte';
  sous.textContent = mt.source === 'ENTITY-MIB' ? 'lu par ENTITY-MIB' : (mt.source === 'HP' ? 'lu dans la branche HP' : 'déduit de la description SNMP');
  h.append(' ', sous); corps.append(h);
  const dl = document.createElement('dl'); dl.className = 'sd-infos';
  if (mt.modele || mt.reference) ligneInfo(dl, 'Modèle', [mt.fabricant, mt.modele].filter(Boolean).join(' ') + (mt.reference ? ' (' + mt.reference + ')' : ''));
  if (mt.serie) ligneInfo(dl, 'N° de série', mt.serie);
  if (mt.logiciel) {
    const recente = versionEnRetard(mt);
    if (recente) ligneInfo(dl, 'Logiciel', '⚠ ' + mt.logiciel + ' — d’autres switchs du parc ont déjà la ' + recente, 'alerte');
    else ligneInfo(dl, 'Logiciel', mt.logiciel);
  }
  const rev = [mt.materiel ? 'révision ' + mt.materiel : '', mt.microcode ? 'ROM ' + mt.microcode : ''].filter(Boolean).join(' · ');
  if (rev) ligneInfo(dl, 'Matériel', rev);
  if ((mt.membres || []).length > 1) ligneInfo(dl, 'Pile', mt.membres.length + ' membres : ' + mt.membres.map(x => [x.modele, x.serie].filter(Boolean).join(' ')).join(' · '));
  const caps = (mt.capteurs || []).filter(c => c.etat !== 'absent');
  for (const c of caps) {
    const t = c.etat === 'bon' ? '✓ en bon état' : (c.etat === 'défaut' ? '✗ en panne' : (c.etat === 'alerte' ? '⚠ anomalie signalée' : '? état inconnu'));
    ligneInfo(dl, c.nom, t, c.etat === 'défaut' ? 'critique' : (c.etat === 'alerte' ? 'alerte' : null));
  }
  if (!caps.length && (mt.alimentations || mt.ventilateurs)) {
    ligneInfo(dl, 'Composants', [mt.alimentations ? mt.alimentations + ' alimentation' + (mt.alimentations > 1 ? 's' : '') : '',
      mt.ventilateurs ? mt.ventilateurs + ' ventilateur' + (mt.ventilateurs > 1 ? 's' : '') : ''].filter(Boolean).join(' · '));
  }
  if (dl.children.length) corps.append(dl);
}
const LIBELLE_SERVICE = {
  NTDS: 'Annuaire Active Directory', Netlogon: 'Ouverture de session réseau', Kdc: 'Kerberos', DFSR: 'Réplication SYSVOL',
  W32Time: 'Heure', DNS: 'Serveur DNS', DHCPServer: 'Serveur DHCP', TermService: 'Bureau à distance', TermServLicensing: 'Licences RDS',
  TSGateway: 'Passerelle RD', LanmanServer: 'Partage de fichiers', MSSQLSERVER: 'SQL Server', 'MSSQL$SQLEXPRESS': 'SQL Server Express', SQLSERVERAGENT: 'Agent SQL',
  WsusService: 'WSUS', W3SVC: 'IIS', VeeamBackupSvc: 'Sauvegarde Veeam', vmms: 'Hyper-V', WDSServer: 'Déploiement WDS',
  IAS: 'RADIUS (NPS)', Spooler: 'Impression', Schedule: 'Tâches planifiées',
  ADSync: 'Synchronisation Microsoft 365', AzureADConnectAuthenticationAgent: 'Authentification Microsoft 365',
  AzureADConnectAgentUpdater: 'Mise à jour Entra Connect'
};
/* (lot 89) demandés à tous les serveurs Windows (Services.ps1, SERVICES_SI_PRESENTS) : absents, ils ne
   sont pas une « déduction qui ne s'applique pas » mais simplement rien, et ne s'affichent pas. */
/* (lot 249) SQL Server, instance par défaut et Express, de même */
const SERVICES_SI_PRESENTS = new Set(['ADSync', 'AzureADConnectAuthenticationAgent', 'AzureADConnectAgentUpdater', 'MSSQLSERVER', 'MSSQL$SQLEXPRESS']);
/* Ports d'un switch : ce qui est branché où, ce qui chauffe, ce qui accumule
   les erreurs. Servi à part (/api/switch) pour ne pas alourdir l'inventaire. */
async function blocPortsSwitch(m, corps) {
  const box = document.createElement('div'); box.className = 'sd-ports';
  const h = document.createElement('h3'); h.textContent = 'Ports';
  corps.append(h, box);
  let d = null;
  try { const r = await fetch('/api/switch?ip=' + encodeURIComponent(m.ip), { cache: 'no-store' }); d = await r.json(); } catch { }
  if (!d || !d.ports) {
    const p = document.createElement('p'); p.className = 'sd-attente';
    p.textContent = 'Lecture détaillée des ports pas encore faite (toutes les 15 minutes par switch).';
    box.append(p); return;
  }
  const r = d.resume || {};
  const res = document.createElement('p'); res.className = 'sd-attente';
  const bouts = [r.actifs + ' port(s) actif(s) sur ' + r.ports];
  if (r.uplinkKbps != null) bouts.push('liaison montante ' + r.uplinkNom + ' : ' + debit(r.uplinkKbps));
  if (d.poe && d.poe.budgetW) bouts.push('PoE ' + String(d.poe.consoW).replace('.', ',') + ' W sur ' + d.poe.budgetW + ' W');
  bouts.push('lu ' + horodateCourt(r.lu).trim());
  res.textContent = bouts.join(' · ') + '.';
  box.append(res);
  // Deux vues du même switch (06/11, « je ne vois pas la conf des ports ») :
  // « Branchements » — ce qui est branché, débits, erreurs — et « Configuration »
  // — nom du port, activé ou coupé, lien, VLAN natif et étiquetés, PoE —, avec
  // l'export de la configuration en .txt. La vue choisie est retenue.
  const onglets = document.createElement('div'); onglets.className = 'sd-ports-vues';
  onglets.setAttribute('role', 'group'); onglets.setAttribute('aria-label', 'Afficher les ports');
  const zone = document.createElement('div');
  let vue = 'branchements';
  try { vue = localStorage.getItem('phare.ports.vue') || 'branchements'; } catch (e) { /* navigation privée */ }
  const montrer = (v) => {
    vue = v;
    try { localStorage.setItem('phare.ports.vue', v); } catch (e) { /* tant pis */ }
    for (const b of onglets.querySelectorAll('button')) b.setAttribute('aria-pressed', String(b.dataset.vue === v));
    zone.textContent = '';
    zone.append(v === 'configuration' ? vueConfigPorts(d, m) : vueBranchementsPorts(d));
  };
  for (const [v, lib] of [['branchements', 'Branchements'], ['configuration', 'Configuration']]) {
    const b = document.createElement('button'); b.type = 'button'; b.className = 'sd-ports-vue'; b.dataset.vue = v; b.textContent = lib;
    b.onclick = () => montrer(v);
    onglets.append(b);
  }
  box.append(onglets, zone);
  montrer(vue === 'configuration' ? 'configuration' : 'branchements');
}
const vitessePort = (v) => !v ? '' : (v >= 1000 ? (v / 1000) + ' G' : v + ' M');
// la vue « Branchements » : ce qui est branché sur chaque port, débits, erreurs
function vueBranchementsPorts(d) {
  const env = document.createElement('div'); env.className = 'tableau-enveloppe';
  const t = document.createElement('table'); t.className = 'tableau tableau-ports';
  // Cinq colonnes : la colonne utile — ce qui est branché — doit rester
  // visible. La description saisie par l'équipe y figure en tête.
  t.innerHTML = '<thead><tr><th>Port</th><th>État</th><th>Débit ↓ / ↑</th><th title="Erreurs d’entrée par heure">Err./h</th><th>Branché</th></tr></thead>';
  const tb = document.createElement('tbody');
  for (const p of d.ports) {
    const tr = document.createElement('tr');
    if (!p.up) tr.className = 'port-bas';
    const c1 = document.createElement('td'); c1.className = 'cidr'; c1.textContent = String(p.nom).replace('GigabitEthernet', 'Gi');
    const c3 = document.createElement('td'); c3.className = 'nowrap';
    c3.textContent = p.coupe ? '⛔ coupé' : (p.up ? ('▲ ' + (vitessePort(p.vitesse) || 'actif') + (p.duplex === 'half' ? ' half' : '')) : '▽ inactif');
    if (p.coupe) c3.title = 'Port désactivé dans la configuration du switch';
    if (p.up && p.duplex === 'half') c3.dataset.niveau = 'alerte';
    const c4 = document.createElement('td'); c4.className = 'cidr nowrap';
    c4.textContent = (p.kbpsIn != null) ? debit(p.kbpsIn) + ' / ' + debit(p.kbpsOut) + (p.charge >= 50 ? ' (' + p.charge + ' %)' : '') : '—';
    if (p.charge >= 90) c4.dataset.niveau = 'alerte';
    const c5 = document.createElement('td'); c5.className = 'cidr';
    c5.textContent = (p.erreursH != null) ? fmtNb(p.erreursH) : '—';
    c5.title = fmtNb(p.erreursTotal) + ' erreur(s) depuis le démarrage du switch';
    if (p.erreursH >= 100) c5.dataset.niveau = p.erreursH >= 10000 ? 'critique' : 'alerte';
    const c6 = document.createElement('td');
    const qui = [];
    if (p.alias) qui.push('« ' + p.alias + ' »');
    if (p.boucle) qui.push('⚠ relié à ' + String(p.boucle).replace('GigabitEthernet', 'Gi') + ' (boucle)');
    if (stpBloque(p)) qui.push('⛔ bloqué par le spanning-tree');
    if (p.uplink) qui.push('↑ liaison' + (p.voisin ? ' vers ' + p.voisin : ''));
    else if (p.borne) qui.push('borne ' + (p.voisin || ''));
    if (p.cache) qui.push('⚠ petit switch non supervisé (' + p.macs + ' appareils)');
    for (const x of listeDe(p.machines)) qui.push(x.nom);
    if (!p.uplink && !p.borne && !p.boucle && p.voisin && !listeDe(p.machines).length) qui.push(p.voisin);
    if (!qui.length && p.macs) qui.push(p.macs + ' appareil' + (p.macs > 1 ? 's' : ''));
    if (p.poe) qui.push('⚡ PoE' + (p.poeW ? ' ' + String(p.poeW).replace('.', ',') + ' W' : ''));
    c6.textContent = qui.join(' · ');
    if (p.boucle || p.cache || stpBloque(p)) c6.dataset.niveau = 'alerte';
    tr.append(c1, c3, c4, c5, c6); tb.append(tr);
  }
  t.append(tb); env.append(t);
  return env;
}
// La vue « Configuration » (06/11) : ce qui est réglé sur chaque port, comme
// on le lirait dans la configuration du switch — et son export en .txt.
function vueConfigPorts(d, m) {
  const f = document.createDocumentFragment();
  const vlansSw = [].concat(d.vlans ?? []);
  const avecVlan = (d.ports || []).some(p => p.vlanNatif != null || [].concat(p.vlansSans ?? []).length);
  const noms = new Map(vlansSw.map(v => [+v.id, v.nom]));
  const nomme = (id) => id + (noms.get(+id) ? ' « ' + noms.get(+id) + ' »' : '');
  const tete = document.createElement('div'); tete.className = 'sd-conf-tete';
  const lv = document.createElement('p'); lv.className = 'sd-attente sd-vlans';
  lv.textContent = vlansSw.length ? 'VLAN définis : ' + vlansSw.map(v => nomme(v.id)).join(' · ')
    : 'Les VLAN ne sont pas lus sur ce switch : un switch UniFi est réglé par son contrôleur (pas encore lu par Phare), un autre ne les publie pas en SNMP.';
  const ex = document.createElement('button'); ex.type = 'button'; ex.className = 'btn-secondaire'; ex.textContent = 'Exporter la configuration (.txt)';
  ex.onclick = () => {
    const nom = String(m.nom || m.ip).split('.')[0];
    const blob = new Blob(['﻿' + texteConfigPorts(d, m)], { type: 'text/plain;charset=utf-8' });
    const a = document.createElement('a'); a.href = URL.createObjectURL(blob);
    a.download = 'conf-ports-' + nom.replace(/[^\w.-]+/g, '_') + '-' + new Date().toISOString().slice(0, 10) + '.txt';
    document.body.append(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 3000);
  };
  tete.append(lv, ex);
  f.append(tete);
  const env = document.createElement('div'); env.className = 'tableau-enveloppe';
  const t = document.createElement('table'); t.className = 'tableau tableau-ports tableau-conf';
  t.innerHTML = '<thead><tr><th>Port</th><th>Nom du port</th><th>Configuration</th><th>Lien</th>' +
    (avecVlan ? '<th title="VLAN sans étiquette (PVID)">VLAN natif</th><th>VLAN étiquetés</th>' : '') + '<th>PoE</th></tr></thead>';
  const tb = document.createElement('tbody');
  const td = (txt, cl) => { const c = document.createElement('td'); if (cl) c.className = cl; c.textContent = txt; return c; };
  for (const p of d.ports) {
    const tr = document.createElement('tr');
    if (!p.up) tr.className = 'port-bas';
    const sans = [].concat(p.vlansSans ?? []), etiq = [].concat(p.vlansEtiq ?? []);
    const natif = sans.length ? sans[0] : p.vlanNatif;
    const etat = td((p.coupe ? '⛔ coupé' : 'activé') + (p.profil ? ' · profil « ' + p.profil + ' »' : ''));
    if (p.coupe) etat.dataset.niveau = 'alerte';
    const lien = td(p.up ? '▲ ' + (vitessePort(p.vitesse) || 'actif') + (p.duplex ? ' ' + p.duplex : '') : '▽ aucun lien', 'nowrap');
    if (p.up && p.duplex === 'half') lien.dataset.niveau = 'alerte';
    tr.append(td(String(p.nom).replace('GigabitEthernet', 'Gi'), 'cidr'), td(p.alias || '—'), etat, lien);
    if (avecVlan) {
      tr.append(td(natif != null ? nomme(natif) + (sans.length > 1 ? ' (et ' + sans.slice(1).map(nomme).join(', ') + ')' : '') : '—'),
        td(etiq.length ? etiq.map(nomme).join(', ') : '—'));
    }
    // (UniFi : le mode PoE réglé — « auto » disponible, « off » coupé)
    tr.append(td(p.poe ? '⚡' + (p.poeW ? ' ' + String(p.poeW).replace('.', ',') + ' W' : ' oui') : (p.poeMode === 'off' ? 'coupé' : (p.poeMode === 'auto' ? 'disponible' : (p.poeMode || '—'))), 'nowrap'));
    tb.append(tr);
  }
  t.append(tb); env.append(t); f.append(env);
  return f;
}
// La configuration des ports d'un switch en texte, à garder ou à envoyer (06/11)
function texteConfigPorts(d, m) {
  const vlansSw = [].concat(d.vlans ?? []);
  const noms = new Map(vlansSw.map(v => [+v.id, v.nom]));
  const nomme = (id) => id + (noms.get(+id) ? ' « ' + noms.get(+id) + ' »' : '');
  const mat = d.materiel || {};
  const l = [];
  l.push('Configuration des ports — ' + String(m.nom || m.ip).split('.')[0] + ' (' + m.ip + ')' + (m.site ? ' · ' + m.site : ''));
  const info = [mat.modele ? mat.modele + (mat.reference ? ' (' + mat.reference + ')' : '') : '', mat.serie ? 'n° de série ' + mat.serie : '', mat.logiciel ? 'logiciel ' + mat.logiciel : ''].filter(Boolean);
  if (info.length) l.push(info.join(', '));
  l.push('Relevé par Phare' + (d.resume && d.resume.lu ? ' le ' + new Date(d.resume.lu).toLocaleString('fr-FR', { dateStyle: 'short', timeStyle: 'short' }) : '') + '.');
  l.push('');
  if (vlansSw.length) { l.push('VLAN définis'); for (const v of vlansSw) l.push('  ' + String(v.id).padEnd(5) + (v.nom || '')); l.push(''); }
  const lignes = d.ports.map(p => {
    const sans = [].concat(p.vlansSans ?? []), etiq = [].concat(p.vlansEtiq ?? []);
    const natif = sans.length ? sans[0] : p.vlanNatif;
    const qui = [];
    if (p.uplink) qui.push('liaison' + (p.voisin ? ' vers ' + p.voisin : ''));
    else if (p.borne) qui.push('borne ' + (p.voisin || ''));
    for (const x of listeDe(p.machines)) qui.push(x.nom);
    if (!p.uplink && !p.borne && p.voisin && !listeDe(p.machines).length) qui.push(p.voisin);
    return [String(p.nom).replace('GigabitEthernet', 'Gi'), p.alias || '—', (p.coupe ? 'COUPÉ' : 'activé') + (p.profil ? ' (profil ' + p.profil + ')' : ''),
      p.up ? 'en service ' + (p.vitesse >= 1000 ? (p.vitesse / 1000) + ' Gb/s' : (p.vitesse || '?') + ' Mb/s') : 'libre',
      natif != null ? String(natif) : '—', etiq.length ? etiq.join(', ') : '—', p.poe ? 'PoE' : (p.poeMode === 'off' ? 'PoE coupé' : ''), qui.join(', ')];
  });
  const titres = ['Port', 'Nom', 'Config.', 'Lien', 'Natif', 'Étiquetés', 'PoE', 'Branché'];
  const larg = titres.map((x, i) => Math.max(x.length, ...lignes.map(r => String(r[i]).length)));
  const fmt = (r) => r.map((x, i) => i === r.length - 1 ? String(x) : String(x).padEnd(larg[i])).join('  ').trimEnd();
  l.push(fmt(titres)); l.push(fmt(larg.map(n => '-'.repeat(n))));
  for (const r of lignes) l.push(fmt(r));
  return l.join('\r\n') + '\r\n';
}
// Une liste venue du serveur, même s'il l'a dépliée en objet seul (un seul
// élément : la liste des machines d'un port UniFi, jusqu'au 06/11)
function listeDe(x) { return x == null ? [] : [].concat(x); }
// Les VLAN d'un port (06/11) : « 1 +22,29 » pour le tableau, et en toutes
// lettres avec leurs noms pour la bulle et l'infobulle ; null si le switch n'en dit rien.
function vlansDuPort(p, d) {
  if (!p) return null;
  // (une liste d'un seul VLAN peut arriver en nombre nu : on la remet en liste)
  const sans = [].concat(p.vlansSans ?? []), etiq = [].concat(p.vlansEtiq ?? []);
  const natif = sans.length ? sans[0] : p.vlanNatif;
  if (natif == null && !etiq.length) return null;
  const noms = new Map([].concat((d && d.vlans) ?? []).map(v => [+v.id, v.nom]));
  const nomme = (id) => id + (noms.get(+id) ? ' « ' + noms.get(+id) + ' »' : '');
  const autresSans = sans.slice(1);
  return {
    court: (natif != null ? String(natif) : '—') + (autresSans.length ? ',' + autresSans.join(',') : '') + (etiq.length ? ' +' + etiq.join(',') : ''),
    long: (natif != null ? nomme(natif) + ' sans étiquette' : 'aucun VLAN sans étiquette') + (autresSans.length ? ' (et ' + autresSans.map(nomme).join(', ') + ')' : '') +
      (etiq.length ? ' · étiquetés : ' + etiq.map(nomme).join(', ') : ' · aucun VLAN étiqueté')
  };
}
// (lot 189) des watts à la française : 4,4 — 84
function wattsFr(x) { return String(Math.round(x * 10) / 10).replace('.', ','); }
/* (lot 200, « pour le SNMPv3 et autre, il faudrait que sur l'équipement, dans les tableaux, la carte et tout, tu mettes la
   version du SNMP utilisée par chaque équipement ») la version que Phare EMPLOIE pour le lire (v2c ou v1 : la communauté
   passe en clair), et ce que l'inventaire SNMPv3 (lot 199) dit de son moteur v3 : { v, v3, unifi } ou null (pas de SNMP). */
function snmpDe(m) {
  if (!m) return null;
  // un appareil UniFi est lu par son contrôleur, jamais en SNMP (une vieille lecture SNMP ne dit rien de ce que Phare emploie)
  if (m.unifi) return { v: '', v3: null, unifi: true };
  const v3 = m.snmpV3 ? !!m.snmpV3.actif : null;
  let v = '';
  if (m.imprimante && m.imprimante.lu) v = m.imprimante.version || 'v2c';
  else if (m.snmp && m.snmp.atteignable) v = m.snmp.versionSnmp || 'v2c';
  else if (m.metriques && m.metriques.disponible && m.metriques.source === 'snmp') v = m.metriques.versionSnmp || 'v2c';
  else if (m.snmpCommOk) v = 'v2c';
  if (!v && m.unifi) return { v: '', v3: null, unifi: true };
  if (!v) return null;
  return { v, v3, unifi: false };
}
function snmpCourt(s) { return !s ? '' : (s.unifi ? 'contrôleur UniFi' : 'SNMP ' + s.v + (s.v3 ? ' · v3 prêt' : '')); }
function snmpLong(s) {
  if (!s) return 'Pas lu en SNMP';
  if (s.unifi) return 'Lu par le contrôleur UniFi, pas en SNMP';
  return 'Lu en SNMP ' + s.v + ' : la communauté passe en clair sur le réseau' +
    (s.v3 === true ? ' — son moteur SNMPv3 répond déjà : prêt pour la bascule (un utilisateur v3 à y créer)' : (s.v3 === false ? ' — SNMPv3 n’y est pas activé' : ''));
}
function debit(kbps) {
  if (kbps == null) return '—';
  if (kbps >= 1000000) return (Math.round(kbps / 100000) / 10).toString().replace('.', ',') + ' Gb/s';
  if (kbps >= 1000) return (Math.round(kbps / 100) / 10).toString().replace('.', ',') + ' Mb/s';
  return kbps + ' kb/s';
}

/* --- accueil : fin de support, prévisions, certificats -------------------- */
function montrerCarte(sel, visible) {
  const c = $(sel); if (!c) return;
  if (c.hidden === !visible) return;
  c.hidden = !visible;
  calerMur.fait = false;   // la répartition en colonnes est à refaire
}
function rendreCycleVie(cv) {
  montrerCarte('[data-carte="cyclevie"]', !!(cv && cv.actifs));
  if (!cv || !cv.actifs) return;
  if (!aChange('cyclevie', [cv.actifs, cv.horsSupport, cv.imminent, (cv.groupes || []).length])) return;
  $('#cvCompte').textContent = cv.actifs + ' machines actives dans l’annuaire';
  const box = $('#cycleVie'); box.textContent = '';
  const res = document.createElement('p'); res.className = 'cv-resume';
  const b = [];
  if (cv.horsSupport) b.push(cv.horsSupport + ' sans correctifs de sécurité');
  if (cv.imminent) b.push(cv.imminent + ' le seront dans moins de 6 mois');
  b.push(cv.aJour + ' à jour');
  res.textContent = b.join(' · ') + '.';
  box.append(res);
  const ul = document.createElement('ul'); ul.className = 'cv-liste';
  for (const g of (cv.groupes || []).filter(x => x.statut !== 'ok')) {
    const li = document.createElement('li'); li.dataset.niveau = g.statut === 'hors-support' ? 'critique' : (g.statut === 'imminent' ? 'alerte' : 'inconnu');
    const det = document.createElement('details');
    const sum = document.createElement('summary');
    const n = document.createElement('strong'); n.textContent = g.nombre;
    const os = document.createElement('span'); os.className = 'cv-os'; os.textContent = g.os + (g.build ? ' (' + g.build + ')' : '');
    const qd = document.createElement('span'); qd.className = 'cv-date';
    qd.textContent = !g.fin ? 'échéance inconnue' : (g.joursRestants < 0 ? '✗ hors support depuis le ' + dateFr(g.fin) : '⚠ fin le ' + dateFr(g.fin) + ' (dans ' + g.joursRestants + ' j)');
    sum.append(n, ' ', os, qd);
    const m = document.createElement('p'); m.className = 'cv-machines'; m.textContent = (g.machines || []).join(', ');
    det.append(sum, m); li.append(det); ul.append(li);
  }
  const ok = (cv.groupes || []).filter(x => x.statut === 'ok');
  if (ok.length) {
    const li = document.createElement('li'); li.dataset.niveau = 'ok';
    li.textContent = '✓ ' + ok.map(g => g.nombre + ' ' + g.os.replace(/^Windows /, '')).join(' · ');
    ul.append(li);
  }
  box.append(ul);
}
/* Conformité des postes (calculée par le serveur, Phare.ps1) : chiffrement,
   correctifs, administration en clair, inventaire ancien. Chaque ligne ouvre
   la liste des machines concernées, qu'on exporte de là en CSV. */
function allerMachines(filtreEtat) {
  const etat = $('#mEtat'), surv = $('#mServeurs'), q = $('#mFiltre');
  if (q) q.value = '';
  if (surv) surv.checked = false;
  if (etat) etat.value = filtreEtat || '';
  familleActive = 'tous'; typesConnus = '';
  basculerVue('machines');
}
function rendreConformite(c) {
  const ok = !!(c && c.calcule && c.postes);
  montrerCarte('[data-carte="conformite"]', ok);
  if (!ok || !aChange('conformite', JSON.stringify(c))) return;
  // (12/11, « j'ai que 372 PC ? ») le nombre est celui des postes VUS sur le réseau ; ceux
  // que GLPI connaît en plus ont leur carte à côté (rendreGlpiAbsents)
  $('#confCompte').textContent = c.postes + ' postes vus sur le réseau' + (c.avecGlpi ? ', dont ' + c.avecGlpi + ' inventoriés par GLPI' : '');
  const box = $('#conformite'); box.textContent = '';
  const ul = document.createElement('ul'); ul.className = 'cv-liste conf-liste';
  const ligne = (niveau, nombre, texte, detail, filtre) => {
    const li = document.createElement('li'); li.dataset.niveau = niveau;
    const b = document.createElement('button'); b.type = 'button'; b.className = 'conf-ligne'; b.title = 'Voir la liste (exportable en CSV)';
    const n = document.createElement('strong'); n.textContent = nombre;
    const t = document.createElement('span'); t.className = 'conf-texte'; t.textContent = texte;
    b.append(n, t);
    if (detail) { const d = document.createElement('span'); d.className = 'conf-detail'; d.textContent = detail; b.append(d); }
    b.onclick = () => allerMachines(filtre);
    li.append(b); ul.append(li);
  };
  const pluriel = (n, mot) => n + ' ' + mot + (n > 1 && !/[sx]$/.test(mot) ? 's' : '');
  const bl = c.bitlocker || {}, sans = (bl.non || 0) + (bl.partiel || 0), tous = sans + (bl.oui || 0);
  if (tous) ligne(sans ? 'critique' : 'ok', sans, sans ? 'postes sans BitLocker' : 'postes, tous chiffrés',
    (bl.oui || 0) + ' chiffré' + ((bl.oui || 0) > 1 ? 's' : '') + ' sur ' + tous + (bl.partiel ? ' · ' + bl.partiel + ' en partie seulement' : ''), 'conf-bitlocker');
  const hs = c.horsSupport || [], nHs = hs.reduce((t, x) => t + x.n, 0);
  ligne(nHs ? 'critique' : 'ok', nHs, nHs ? 'sans correctifs de sécurité' : 'système hors support',
    hs.slice(0, 4).map(x => x.n + ' × ' + x.libelle + ' (fini le ' + dateFr(x.fin) + ')').join(' · '), 'conf-support');
  const bt = c.bientot || [], nBt = bt.reduce((t, x) => t + x.n, 0);
  if (nBt) ligne('alerte', nBt, 'sans correctifs dans moins de 6 mois', bt.slice(0, 4).map(x => x.n + ' × ' + x.libelle + ' (le ' + dateFr(x.fin) + ')').join(' · '), 'conf-bientot');
  const tn = (c.telnet && c.telnet.total) || 0, vnc = c.vnc || 0;
  if (tn || vnc) ligne('alerte', tn + vnc, 'administrations en clair',
    [tn ? 'Telnet : ' + Object.entries(c.telnet.parType || {}).sort((a, b) => b[1] - a[1]).map(([ty, n]) => pluriel(n, beau(ty).toLowerCase())).join(', ') : '', vnc ? 'VNC : ' + vnc : ''].filter(Boolean).join(' · '), 'conf-clair');
  if (c.inventaireAncien) ligne('alerte', c.inventaireAncien, 'postes que GLPI n’a pas vus depuis 30 jours', 'perdus, rangés, sortis du parc ?', 'conf-inventaire');
  box.append(ul);
  const p = document.createElement('p'); p.className = 'conf-source';
  p.textContent = 'D’après GLPI et les relevés · calculé' + horodateCourt(c.calcule) + '.';
  box.append(p);
}
/* Les ordinateurs que GLPI connaît et que Phare n'a JAMAIS vus sur le réseau (12/11,
   « j'ai que 372 PC ? pour moi j'en avais plus ») : Phare ne compte que ce qui a répondu
   un jour sur un réseau qu'il relève. Leur nombre par âge du dernier inventaire vient
   avec l'état (etat.glpi.absents) ; la liste, servie à part (/api/glpi-absents), se
   charge au premier dépliage. Chaque puce est un filtre : récent, le poste vit ailleurs
   (VPN, domicile) ou reste éteint aux heures des relevés ; ancien, sa fiche est sans
   doute à sortir de GLPI ; doublon, un poste réinstallé dont l'ancienne fiche est restée. */
const GA_TRANCHES = [['semaine', 'inventoriés cette semaine'], ['mois', 'il y a 8 à 30 jours'], ['trimestre', 'il y a 1 à 3 mois'],
  ['an', 'il y a 3 à 12 mois'], ['vieux', 'il y a plus d’un an'], ['jamais', 'jamais inventoriés']];
const GA_LIEUX = { site: 'sur un site relevé', vpn: 'en VPN', dehors: 'hors des sites', sans: 'sans adresse' };
let gaListe = null, gaEnCours = false, gaOuvert = false, gaFiltre = '';
function chargerGlpiAbsents() {
  if (gaEnCours) return;
  gaEnCours = true;
  fetch('/api/glpi-absents', { cache: 'no-store', credentials: 'same-origin' })
    .then(r => r.ok ? r.json() : Promise.reject(new Error('HTTP ' + r.status)))
    .then(j => { gaListe = j && Array.isArray(j.liste) ? j : { liste: [], erreur: 'La liste n’est pas encore calculée : elle l’est à chaque lecture de GLPI.' }; })
    .catch(() => { gaListe = { liste: [], erreur: 'La liste n’a pas pu être lue.' }; })
    .finally(() => { gaEnCours = false; empreintes.glpiAbsents = null; if (dernierEtat) rendreGlpiAbsents(dernierEtat.glpi); });
}
const gaFiltree = () => ((gaListe && gaListe.liste) || []).filter(x => !gaFiltre || (gaFiltre === 'doublon' ? x.doublon : (!x.doublon && x.tranche === gaFiltre)));
function exporterGlpiAbsentsCsv() {
  const col = [['Nom', x => x.nom], ['Type', x => x.type], ['Modèle', x => x.modele], ['N° de série', x => x.serie],
    ['Dernier inventaire GLPI', x => x.inventaire ? new Date(x.inventaire).toLocaleString('fr-FR') : 'jamais'], ['Âge (jours)', x => x.jours == null ? '' : x.jours],
    ['Dernière adresse', x => x.ip], ['Où', x => x.lieu || GA_LIEUX[x.ou] || ''], ['Doublon d’une machine vue', x => x.doublon ? 'oui' : '']];
  const esc = celluleCsv;   // (lot 277) jamais une formule pour Excel
  const texte = [col.map(c => c[0]).join(';')].concat(gaFiltree().map(x => col.map(c => esc(c[1](x))).join(';'))).join('\r\n');
  const blob = new Blob([String.fromCharCode(0xFEFF) + texte], { type: 'text/csv;charset=utf-8' });
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob);
  a.download = 'phare-glpi-jamais-vus-' + (gaFiltre || 'tous') + '-' + new Date().toISOString().slice(0, 10) + '.csv';
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 3000);
}
function rendreGlpiAbsents(g) {
  const a = g && g.absents, ok = !!(a && a.total);
  montrerCarte('[data-carte="glpiAbsents"]', ok);
  if (!ok) return;
  // la liste déjà chargée date d'une lecture de GLPI précédente : on la relit
  if (gaOuvert && gaListe && !gaListe.erreur && gaListe.calcule !== a.calcule && !gaEnCours) chargerGlpiAbsents();
  if (!aChange('glpiAbsents', JSON.stringify([a, g.ordinateurs, g.rapproches, gaOuvert, gaFiltre, gaEnCours, gaListe ? [gaListe.calcule, gaListe.erreur, gaListe.liste.length] : 0]))) return;
  const pl = (n, mot) => n + ' ' + mot + (n > 1 ? 's' : '');
  $('#gaCompte').textContent = fmtNb(a.total) + (g.ordinateurs ? ' sur ' + fmtNb(g.ordinateurs) + ' fiches' : '');
  const box = $('#glpiAbsents'); box.textContent = '';
  const ph = elt('p', 'ga-phrase');
  // (les fiches rattachées : le total moins celles-ci — « rapproches » compte des machines, pas des fiches)
  ph.textContent = (g.ordinateurs ? 'GLPI connaît ' + pl(g.ordinateurs, 'ordinateur') + ' ; ' + fmtNb(Math.max(0, g.ordinateurs - a.total)) + ' ont une machine dans Phare, qui ne compte que ce qui a répondu un jour sur un réseau qu’il relève. '
    : 'Phare ne compte que ce qui a répondu un jour sur un réseau qu’il relève. ')
    + (a.total > 1 ? 'Les ' + fmtNb(a.total) + ' autres fiches' : 'L’autre fiche') + ', par âge du dernier inventaire de l’agent GLPI :';
  box.append(ph);
  // les puces : le nombre par âge, et un filtre sur la liste
  const puces = elt('div', 'ga-puces'); puces.setAttribute('role', 'group'); puces.setAttribute('aria-label', 'Filtrer la liste par âge du dernier inventaire');
  const puce = (cle, n, lib) => {
    const b = elt('button', 'ga-puce'); b.type = 'button'; b.disabled = !n;
    b.setAttribute('aria-pressed', String(gaOuvert && gaFiltre === cle));
    b.append(elt('strong', null, fmtNb(n)), elt('span', null, lib));
    b.onclick = () => { const meme = gaOuvert && gaFiltre === cle; gaOuvert = !meme; gaFiltre = meme ? '' : cle; if (gaOuvert && !gaListe) chargerGlpiAbsents(); empreintes.glpiAbsents = null; rendreGlpiAbsents(dernierEtat ? dernierEtat.glpi : g); };
    puces.append(b);
  };
  const ages = a.ages || {};
  for (const [cle, lib] of GA_TRANCHES) puce(cle, +ages[cle] || 0, lib);
  puce('doublon', +a.doublons || 0, 'doublon' + (a.doublons > 1 ? 's' : '') + ' d’une machine vue');
  box.append(puces);
  const ou = a.ou || {};
  const lieux = Object.keys(GA_LIEUX).filter(k => +ou[k]).map(k => fmtNb(ou[k]) + ' ' + GA_LIEUX[k]);
  const lec = elt('p', 'ga-lecture');
  lec.textContent = (lieux.length ? 'Dernière adresse connue : ' + lieux.join(' · ') + '. ' : '')
    + 'Inventorié récemment : le poste vit, mais ailleurs que sur les réseaux relevés (VPN, domicile), ou sans répondre aux relevés (éteint à ces heures, pare-feu fermé). '
    + 'Plus d’un an : sans doute sorti du parc. Jamais inventorié : une fiche que l’agent GLPI n’a jamais remplie — saisie à la main ou importée ; matériel en stock, sorti du parc ou poste sans agent, à vérifier dans GLPI avant de la retirer.';
  box.append(lec);
  const actions = elt('p', 'ga-actions');
  const voir = elt('button', 'btn-secondaire', gaOuvert ? 'Replier la liste ▴' : 'Voir la liste ▾'); voir.type = 'button';
  voir.setAttribute('aria-expanded', String(gaOuvert));
  voir.onclick = () => { gaOuvert = !gaOuvert; gaFiltre = ''; if (gaOuvert && !gaListe) chargerGlpiAbsents(); empreintes.glpiAbsents = null; rendreGlpiAbsents(dernierEtat ? dernierEtat.glpi : g); };
  actions.append(voir);
  box.append(actions);
  if (!gaOuvert) return;
  if (!gaListe || gaEnCours) { box.append(elt('p', 'sd-attente', 'Lecture de la liste…')); return; }
  if (gaListe.erreur) { box.append(elt('p', 'sd-attente', gaListe.erreur)); return; }
  const liste = gaFiltree();
  const titreF = gaFiltre === 'doublon' ? 'doublons d’une machine vue' : (gaFiltre ? (GA_TRANCHES.find(t => t[0] === gaFiltre) || [])[1] : '');
  const exp = elt('button', 'lien-txt', 'Exporter ces ' + liste.length + ' lignes (CSV)'); exp.type = 'button'; exp.onclick = exporterGlpiAbsentsCsv;
  if (liste.length) actions.append(elt('span', 'ga-filtre', titreF ? pl(liste.length, 'fiche') + ' — ' + titreF : pl(liste.length, 'fiche')), exp);
  if (!liste.length) { box.append(elt('p', 'sd-attente', 'Aucune fiche dans cette tranche.')); return; }
  const cadre = elt('div', 'ga-cadre'); cadre.tabIndex = 0; cadre.setAttribute('role', 'region'); cadre.setAttribute('aria-label', 'Ordinateurs de GLPI jamais vus sur le réseau');
  const tb = elt('table', 'ga-table'), th = elt('thead'), trh = elt('tr');
  for (const c of ['Nom', 'Type', 'Modèle', 'Dernier inventaire', 'Dernière adresse']) { const h = elt('th', null, c); h.scope = 'col'; trh.append(h); }
  th.append(trh); tb.append(th);
  const corpsT = elt('tbody');
  for (const x of liste) {
    const tr = elt('tr');
    const nomC = elt('td', 'ga-nom', x.nom || '(sans nom)');
    if (x.doublon && gaFiltre !== 'doublon') nomC.append(elt('span', 'ga-doublon', 'doublon'));
    const inv = x.inventaire ? dateFr(x.inventaire) + ' · ' + (x.jours === 0 ? 'aujourd’hui' : (x.jours === 1 ? 'hier' : 'il y a ' + fmtNb(x.jours) + ' j')) : 'jamais';
    const adr = x.ip ? x.ip + ' · ' + (x.lieu || GA_LIEUX[x.ou] || '') : '—';
    tr.append(nomC, elt('td', null, x.type || '—'), elt('td', null, x.modele || '—'), elt('td', 'ga-inv', inv), elt('td', null, adr));
    corpsT.append(tr);
  }
  tb.append(corpsT); cadre.append(tb); box.append(cadre);
}
function rendrePrevisions(liste) {
  liste = liste || [];
  montrerCarte('[data-carte="previsions"]', liste.length > 0);
  if (!liste.length || !aChange('previsions', liste.map(p => p.ip + p.jours))) return;
  const box = $('#previsions'); box.textContent = '';
  const ul = document.createElement('ul'); ul.className = 'pv-liste';
  for (const p of liste) {
    const li = document.createElement('li'); li.dataset.niveau = p.jours <= 3 ? 'critique' : (p.jours <= 14 ? 'alerte' : 'ok');
    const bt = document.createElement('button'); bt.type = 'button'; bt.className = 'lien-txt';
    bt.textContent = (String(p.nom || p.ip).split('.')[0]) + ' ' + p.lettre;
    bt.onclick = () => { const m = machinesCache.find(x => x.ip === p.ip); if (m) ouvrirHote(m); else chargerMachines().then(() => { const mm = machinesCache.find(x => x.ip === p.ip); if (mm) ouvrirHote(mm); }); };
    const j = document.createElement('strong'); j.textContent = 'plein dans ' + p.jours + ' j';
    const d = document.createElement('span'); d.className = 'pv-detail'; d.textContent = Math.round(p.actuel) + ' % aujourd’hui · +' + String(p.pente).replace('.', ',') + ' %/jour';
    li.append(bt, j, d); ul.append(li);
  }
  box.append(ul);
}
function rendreCertificats(liste) {
  liste = (liste || []).filter(c => c.etat !== 'inconnu');
  montrerCarte('[data-carte="certificats"]', liste.length > 0);
  if (!liste.length || !aChange('certificats', liste.map(c => c.cle + c.etat + c.jours))) return;
  const ko = liste.filter(c => c.etat !== 'ok').length;
  $('#certCompte').textContent = ko ? ko + ' à renouveler sur ' + liste.length : liste.length + ', tous valides';
  const box = $('#certificats'); box.textContent = '';
  const ul = document.createElement('ul'); ul.className = 'ce-liste';
  for (const c of liste.slice(0, 12)) {
    const li = document.createElement('li'); li.dataset.niveau = c.etat;
    const g = document.createElement('span'); g.className = 'ce-g'; g.textContent = c.etat === 'ok' ? '✓' : (c.etat === 'critique' ? '✗' : '⚠');
    const n = document.createElement('span'); n.className = 'ce-nom'; n.textContent = c.libelle;
    const t = document.createElement('span'); t.className = 'ce-etat'; t.textContent = c.raison + (c.autoSigne ? ' · auto-signé' : '');
    li.append(g, n, t); ul.append(li);
  }
  box.append(ul);
}
/* Consommables à commander, tout le parc : une liste d'achats, pas des alertes
   (seul un consommable VIDE alerte, sur la fiche de l'imprimante). */
function rendreConsommables(c) {
  const liste = (c && c.liste) || [];
  montrerCarte('[data-carte="consommables"]', liste.length > 0);
  if (!liste.length || !aChange('consommables', [c.total, c.imprimantes].concat(liste.map(x => x.ip + x.consommable + x.pct)))) return;
  $('#consoCompte').textContent = c.total + ' consommable' + (c.total > 1 ? 's' : '') + ' · ' + c.imprimantes + ' imprimante' + (c.imprimantes > 1 ? 's lues' : ' lue');
  const box = $('#consommables'); box.textContent = '';
  const ul = document.createElement('ul'); ul.className = 'pv-liste cs-liste';
  // une ligne par imprimante : qui passe commande pense « cette imprimante-là »,
  // pas « ce toner-là ». La liste arrive triée, le plus bas d'abord : l'ordre
  // des imprimantes suit donc leur consommable le plus urgent.
  const parImp = new Map();
  for (const x of liste) { if (!parImp.has(x.ip)) parImp.set(x.ip, []); parImp.get(x.ip).push(x); }
  for (const [ip, cs] of parImp) {
    const x = cs[0], vide = cs.find(y => y.etat === 'vide');
    const li = document.createElement('li'); li.dataset.niveau = vide ? 'critique' : 'alerte';
    const bt = document.createElement('button'); bt.type = 'button'; bt.className = 'lien-txt';
    bt.textContent = x.nom + (x.site ? ' · ' + x.site : '');
    bt.onclick = () => { const m = machinesCache.find(y => y.ip === ip); if (m) ouvrirHote(m); else chargerMachines().then(() => { const mm = machinesCache.find(y => y.ip === ip); if (mm) ouvrirHote(mm); }); };
    const v = document.createElement('strong');
    v.textContent = vide ? (vide.recepteur ? '✗ bac plein' : '✗ vide') : '⚠ ' + (cs.length > 1 ? cs.length + ' à commander' : x.pct + ' %');
    const d = document.createElement('span'); d.className = 'pv-detail';
    cs.forEach((y, i) => {
      if (i) d.append(' · ');
      const p = pastilleCouleur(y.couleur); if (p) d.append(p, ' ');
      d.append(y.consommable + ' ' + (y.recepteur ? (y.etat === 'vide' ? 'plein' : 'presque plein') : (y.etat === 'vide' ? 'vide' : y.pct + ' %')));
    });
    if (x.modele) d.append(' — ' + x.modele);
    li.append(bt, v, d); ul.append(li);
  }
  if (c.total > liste.length) {
    const n = c.total - liste.length;
    const li = document.createElement('li'); li.className = 'cs-plus';
    li.textContent = '… et ' + n + ' autre' + (n > 1 ? 's' : '') + ' : colonne « Consommables » des imprimantes, vue Machines';
    ul.append(li);
  }
  box.append(ul);
}
/* Versions logicielles des switchs, par modèle : ceux qui ne sont pas au
   niveau des autres d'abord (« la plus récente » est celle du parc). */
function rendreVersionsSwitchs(liste) {
  liste = (liste || []).filter(g => g.total > 0 && (g.versions || []).length);
  montrerCarte('[data-carte="versions"]', liste.length > 0);
  if (!liste.length || !aChange('versions', liste.map(g => g.modele + g.total + g.enRetard + g.versions.map(v => v.version + v.nombre).join()))) return;
  const retard = liste.reduce((a, g) => a + (g.enRetard || 0), 0), total = liste.reduce((a, g) => a + g.total, 0);
  $('#versionsCompte').textContent = retard ? retard + ' en retard sur ' + total : total + ', tous au niveau du parc';
  const box = $('#versionsSwitchs'); box.textContent = '';
  const ul = document.createElement('ul'); ul.className = 'cv-liste';
  for (const g of liste) {
    const li = document.createElement('li'); li.dataset.niveau = g.enRetard ? 'alerte' : 'ok';
    const det = document.createElement('details');
    const sum = document.createElement('summary');
    const n = document.createElement('strong'); n.textContent = g.total;
    const mo = document.createElement('span'); mo.className = 'cv-os'; mo.textContent = g.modele + ((g.references || []).length ? ' (' + g.references.join(', ') + ')' : '');
    const qd = document.createElement('span'); qd.className = 'cv-date';
    qd.textContent = g.enRetard ? '⚠ ' + g.enRetard + ' sur une version plus ancienne' : '✓ tous en ' + g.versions[0].version;
    sum.append(n, ' ', mo, qd); det.append(sum);
    for (const v of g.versions) {
      const p = document.createElement('p'); p.className = 'cv-machines';
      p.textContent = (v.plusRecente ? '✓ ' : '⚠ ') + v.version + ' — ' + (v.switchs || []).map(s => s.nom).join(', ');
      det.append(p);
    }
    li.append(det); ul.append(li);
  }
  box.append(ul);
}
/* Équipements que les switchs voient (LLDP) sans que le relevé les connaisse :
   le plus souvent des téléphones ou des bornes qui ne répondent pas au ping. */
function rendreVoisinsInconnus(liste) {
  liste = liste || [];
  montrerCarte('[data-carte="inconnus"]', liste.length > 0);
  if (!liste.length || !aChange('inconnus', liste.map(v => v.ip + (v.vuPar || []).length))) return;
  $('#inconnusCompte').textContent = liste.length + ' adresse' + (liste.length > 1 ? 's' : '');
  const box = $('#voisinsInconnus'); box.textContent = '';
  const ul = document.createElement('ul'); ul.className = 'pv-liste';
  for (const v of liste.slice(0, 15)) {
    const li = document.createElement('li');
    const n = document.createElement('span'); n.textContent = v.nom || v.description || 'sans nom';
    const ip = document.createElement('strong'); ip.textContent = v.ip;
    const d = document.createElement('span'); d.className = 'pv-detail';
    if (v.genre) d.append(beau(v.genre) + ' · ');
    d.append('vu sur ');
    (v.vuPar || []).forEach((x, i) => {
      if (i) d.append(', ');
      const bt = document.createElement('button'); bt.type = 'button'; bt.className = 'lien-txt';
      bt.textContent = x.switch + ' · ' + x.port; bt.title = 'Ouvrir la fiche du switch';
      bt.onclick = () => { const s = machinesCache.find(y => y.ip === x.switchIp); if (s) ouvrirHote(s); else chargerMachines().then(() => { const ss = machinesCache.find(y => y.ip === x.switchIp); if (ss) ouvrirHote(ss); }); };
      d.append(bt);
    });
    li.append(n, ip, d); ul.append(li);
  }
  if (liste.length > 15) { const li = document.createElement('li'); li.className = 'cs-plus'; li.textContent = '… et ' + (liste.length - 15) + ' autres'; ul.append(li); }
  box.append(ul);
}

/* --- fenêtres de maintenance (onglet Alertes) ----------------------------- */
const JOURS_COURTS = ['', 'lun', 'mar', 'mer', 'jeu', 'ven', 'sam', 'dim'];
/* Ce qui revient souvent (05/11) : trois apparitions au moins en 7 jours,
   l'alerte ouverte ou non. Un problème à régler une bonne fois — un câble, une
   liaison —, plutôt que douze incidents qui s'ouvrent et se referment. */
let recChoisi = null;          // (lot 152) l'identifiant de la ligne choisie dans le classement
const recDurees = new Map();   // id -> texte de la durée moyenne (lue dans l'historique)
const recIncidents = new Map();   // (lot 159) id -> ses incidents des 7 jours (début, durée) : les barres de la frise
const dureeLisible = (s) => s < 60 ? Math.round(s) + ' s' : s < 3600 ? Math.round(s / 60) + ' min' : Math.floor(s / 3600) + ' h ' + String(Math.round(s / 60) % 60).padStart(2, '0');
// le problème, sans la consigne de correction ajoutée aux raisons (lots 148-149) ; la consigne, à part. (lot 153) Une
// raison peut porter plusieurs logiciels séparés par « · » (MariaDB … · Ubuntu …) : chacun est raccourci, et « ; suivies : …»
// (la liste des gammes encore suivies) part avec la consigne — sa demande : « éviter les menus à rallonge »
const problemeCourt = (r) => String(r || '').split(' · ').map(p => p.split(' → corriger')[0].replace(/\s+—\s+pas par \S+.*$/, '').replace(/\s*;\s*suivies\s*:.*$/, '')).join(' · ');
const consigneDe = (r) => String(r || '').split(' · ').map(p => { const i = p.indexOf('→ corriger : '); return i < 0 ? '' : p.slice(i + 13).replace(/^./, c => c.toUpperCase()); }).filter(Boolean).join('\n');
// la consigne, repliée sous « Comment corriger » (un clic ne déclenche pas la ligne qui la porte)
function detailsCorriger(raison, cls) {
  const c = consigneDe(raison); if (!c) return null;
  const d = elt('details', cls || 'al-corr'); const s = elt('summary', null, 'Comment corriger'); d.append(s);
  for (const l of c.split('\n')) d.append(elt('p', null, l));
  d.addEventListener('click', (e) => e.stopPropagation()); d.addEventListener('keydown', (e) => e.stopPropagation());
  return d;
}
function rendreRecurrents(liste) {
  const bloc = $('#recBloc'); if (!bloc) return;
  liste = liste || [];
  if (!aChange('recurrents', JSON.stringify([liste.map(r => [r.id, r.fois, r.ouverte, r.acquitte, r.gravite, r.raison, r.dernier]), recChoisi]))) return;
  bloc.hidden = !liste.length;
  // (12/11) son onglet : là seulement quand quelque chose revient ; vidé pendant qu'on le lit, retour à « En cours »
  const ong = $('#aOngletRecurrents');
  if (ong) {
    ong.hidden = !liste.length;
    if (!liste.length && ong.getAttribute('aria-selected') === 'true' && window.PhareAlertes) window.PhareAlertes.montrer('a');
    if (liste.length && window.__alertesOngletVoulu === 'r' && window.PhareAlertes) { window.__alertesOngletVoulu = null; window.PhareAlertes.montrer('r'); }
  }
  $('#recCompte').textContent = liste.length ? String(liste.length) : '';
  /* (lot 152, maquette C choisie le 27/11) LE CLASSEMENT à gauche — une barre par problème, du plus au moins revenu — et
     LE DÉTAIL de la ligne choisie à droite : chaque retour à son heure sur 7 jours, la durée moyenne (lue dans
     l'historique), la dernière fois, la consigne de correction, les actions. ↑ ↓ d'une ligne à l'autre. */
  const box = $('#recListe'), focusDedans = box.contains(document.activeElement);
  box.textContent = '';
  if (!liste.some(r => r.id === recChoisi)) recChoisi = liste.length ? liste[0].id : null;
  const max = Math.max(1, ...liste.map(r => r.fois));
  liste.forEach((r, i) => {
    const li = document.createElement('li'); li.className = 'rec-cl'; li.id = 'recO-' + i;
    li.setAttribute('role', 'option'); li.setAttribute('aria-selected', String(r.id === recChoisi)); li.tabIndex = r.id === recChoisi ? 0 : -1;
    li.dataset.etat = r.ouverte ? (r.acquitte ? 'acquitte' : (r.gravite === 'critique' ? 'critique' : 'alerte')) : 'calme';
    li.dataset.gravite = r.gravite === 'critique' ? 'critique' : 'alerte';
    const t = elt('div', 'rec-cl-txt');
    t.append(elt('span', 'rec-cl-quoi', problemeCourt(r.raison) || r.id), elt('span', 'rec-cl-qui', [r.nom, r.site].filter(Boolean).join(' · ')));
    const bw = elt('div', 'rec-cl-barre'); const bb = elt('i'); bb.style.width = (100 * r.fois / max) + '%'; bw.append(bb);
    const et = elt('span', 'rec-cl-etat', r.ouverte ? (r.acquitte ? '✓' : (r.gravite === 'critique' ? '✕' : '!')) : '');
    et.title = r.ouverte ? (r.acquitte ? 'ouverte, prise en charge' : 'ouverte') : 'calme';
    li.append(t, bw, elt('b', 'rec-cl-n', String(r.fois)), et);
    li.onclick = () => { if (recChoisi === r.id) return; recChoisi = r.id; rendreRecurrents(liste); };
    li.onkeydown = (ev) => {
      if (ev.key !== 'ArrowDown' && ev.key !== 'ArrowUp' && ev.key !== 'Home' && ev.key !== 'End') return;
      ev.preventDefault();
      const j = ev.key === 'Home' ? 0 : ev.key === 'End' ? liste.length - 1 : Math.max(0, Math.min(liste.length - 1, i + (ev.key === 'ArrowDown' ? 1 : -1)));
      recChoisi = liste[j].id; rendreRecurrents(liste);
    };
    box.append(li);
  });
  const sel = liste.find(r => r.id === recChoisi);
  if (focusDedans) { const s = box.querySelector('[aria-selected="true"]'); if (s) s.focus({ preventScroll: false }); }
  rendreDetailRecurrent(sel);
}
function rendreDetailRecurrent(r) {
  const d = $('#recDetail'); if (!d) return;
  d.textContent = '';
  if (!r) return;
  const grav = r.gravite === 'critique' ? 'critique' : 'alerte';
  const tete = elt('div', 'rec-dt-tete');
  tete.append(elt('h3', 'rec-dt-titre', problemeCourt(r.raison) || r.id));
  const et = elt('span', 'rec-dt-etat', r.ouverte ? (r.acquitte ? '✓ ouverte, prise en charge' : (grav === 'critique' ? '✕ ouverte' : '! ouverte')) : 'calme');
  et.dataset.etat = r.ouverte ? (r.acquitte ? 'acquitte' : grav) : 'calme';
  tete.append(et);
  d.append(tete, elt('p', 'rec-dt-qui', [r.nom, r.site, r.cible].filter(Boolean).join(' · ')));
  // la frise : 7 jours, chaque retour à son heure
  const fin = Date.now(), debut = fin - 7 * 864e5;
  const axe = elt('div', 'rec-frise'); axe.setAttribute('role', 'img');
  const dates = (r.dates || []).map(x => new Date(x)).filter(x => !isNaN(x) && x >= debut);
  axe.setAttribute('aria-label', dates.length + ' retours sur les 7 derniers jours');
  for (let k = 0; k <= 7; k++) { const tr = elt('i', 'rec-frise-trait'); tr.style.left = (100 * k / 7) + '%'; axe.append(tr); }
  for (let k = 0; k < 7; k++) {
    const jd = new Date(debut + (k + .5) * 864e5);
    const j = elt('span', 'rec-frise-jour', jd.toLocaleDateString('fr-FR', { weekday: 'short' }).replace('.', '') + ' ' + jd.getDate()); j.style.left = (100 * (k + .5) / 7) + '%'; axe.append(j);
  }
  // (lot 159, « à quoi correspond chaque point ? on a l'axe de la date mais pas l'autre ») : plus de points empilés dont
  // la hauteur ne voulait rien dire — une BARRE par retour, sur une seule ligne : elle commence à son heure et dure ce
  // que le problème a duré (l'historique, /api/incidents). Avant d'avoir les durées, ou sans elles : un trait à l'heure.
  const span = fin - debut, quand = (x) => x.toLocaleString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit' });
  const incs = (recIncidents.get(r.id) || []).map(i => ({ d: new Date(i.debut), s: i.enCours ? (fin - new Date(i.debut)) / 1000 : +i.dureeSec || 0, enCours: !!i.enCours }))
    .filter(i => !isNaN(i.d) && i.d.getTime() + i.s * 1000 >= debut);
  const barres = incs.length ? incs : dates.map(x => ({ d: x, s: 0, enCours: false, sansDuree: true }));
  for (const b of barres) {
    const g = Math.max(debut, b.d.getTime()), dr = Math.min(fin, b.d.getTime() + b.s * 1000);
    const p = elt('i', 'rec-frise-barre'); p.dataset.gravite = grav; if (b.enCours) p.dataset.encours = '1';
    p.style.left = (100 * (g - debut) / span) + '%'; p.style.width = 'max(4px, ' + (100 * Math.max(0, dr - g) / span) + '%)';
    p.title = quand(b.d) + (b.sansDuree ? '' : b.enCours ? ' — en cours depuis ' + dureeLisible(b.s) : ' — ' + dureeLisible(b.s));
    axe.append(p);
  }
  axe.setAttribute('aria-label', barres.length + ' retours sur les 7 derniers jours' + (incs.length ? ', chacun avec sa durée' : ''));
  d.append(axe, elt('p', 'rec-frise-legende', incs.length
    ? 'Chaque barre est un retour du problème : elle commence à son heure et dure ce qu’il a duré. Survolez-la pour le détail.'
    : 'Chaque trait est un retour du problème, à son heure. Survolez-le pour le détail.'));
  // les chiffres : retours, durée moyenne (historique, lue une fois par problème), dernière fois
  const f3 = elt('div', 'rec-dt-chiffres');
  const chiffre = (v, lib) => { const x = elt('div'); x.append(elt('b', null, v), elt('span', null, lib)); return x; };
  const duree = recDurees.get(r.id);
  f3.append(chiffre(String(r.fois), 'retours en 7 jours'), chiffre(duree || '…', 'durée moyenne'), chiffre(r.ouverte ? 'en cours' : (horodateCourt(r.dernier) || '').replace(/^ (à|le) /, ''), 'dernière fois'));
  d.append(f3);
  if (!recDurees.has(r.id) && r.cible) {
    recDurees.set(r.id, '…');
    fetch('/api/incidents?jours=7&ip=' + encodeURIComponent(r.cible), { credentials: 'same-origin', cache: 'no-store' })
      .then(x => x.ok ? x.json() : Promise.reject())
      .then(j => {
        recIncidents.set(r.id, (j.incidents || []).filter(i => i.id === r.id && i.debut));   // (lot 159) pour les barres
        const clos = (j.incidents || []).filter(i => i.id === r.id && !i.enCours && i.dureeSec != null);
        const moy = clos.length ? clos.reduce((s, i) => s + i.dureeSec, 0) / clos.length : null;
        recDurees.set(r.id, moy == null ? '—' : (moy < 60 ? Math.round(moy) + ' s' : moy < 3600 ? Math.round(moy / 60) + ' min' : Math.floor(moy / 3600) + ' h ' + String(Math.round(moy / 60) % 60).padStart(2, '0')));
      })
      .catch(() => recDurees.set(r.id, '—'))
      .then(() => { if (recChoisi === r.id) rendreDetailRecurrent(r); });
  }
  const c = consigneDe(r.raison);
  if (c) { const b = elt('section', 'rec-dt-corr'); b.append(elt('h4', null, 'Pour corriger'), elt('p', null, c)); d.append(b); }
  const ac = elt('div', 'rec-dt-actions');
  const al = r.ouverte && !r.acquitte && dernierEtat ? (dernierEtat.alertes || []).find(a => a.id === r.id) : null;
  if (al) { const b = elt('button', 'btn-primaire', 'Prendre en charge ' + (grav === 'critique' ? '24 h' : '7 jours')); b.type = 'button'; b.onclick = () => acquitter(al); ac.append(b); }
  if (r.cible) { const b = elt('button', al ? 'btn-secondaire' : 'btn-primaire', 'Ouvrir la fiche'); b.type = 'button'; b.onclick = () => ouvrirMachineIp(r.cible); ac.append(b); }
  if (ac.childNodes.length) d.append(ac);
}

/* Le résumé du matin (05/11) : ce qui s'est passé depuis la veille à 19 h, chaque
   matin par courriel ou dans Teams. Son canal se règle sur le serveur
   (~/phare-notifications.sh : les secrets ne passent pas par le navigateur) ;
   ici, son état, l'aperçu de la nuit et un essai d'envoi. */
function rendreResumeMatin(r) {
  const bloc = $('#rmBloc'); if (!bloc || !r) return;
  if (!aChange('resumeMatin', JSON.stringify(r))) return;
  bloc.hidden = false;
  const canaux = r.canaux || [], jours = (r.jours || []).join(',');
  const quand = jours === '1,2,3,4,5' ? 'chaque jour de semaine' : (jours === '1,2,3,4,5,6,7' ? 'chaque jour' : 'le ' + (r.jours || []).map(j => JOURS_COURTS[j]).join(', '));
  const par = canaux.map(c => (c === 'teams' ? 'dans Teams' : 'par courriel')).join(' et ');
  const regle = r.actif && canaux.length;
  $('#rmEtat').textContent = regle ? '(' + quand + ' à ' + heureFr(r.heure) + ', ' + par + ')' : '(pas encore réglé)';
  rgEtat('resume', regle ? (quand.charAt(0).toUpperCase() + quand.slice(1)) + ' à ' + heureFr(r.heure) : 'Pas encore réglé', regle ? 'ok' : 'off');   // (lot 163)
  $('#rmAide').textContent = regle
    ? 'Ce qui s’est passé depuis la veille à 19 h (le lundi, depuis vendredi soir) : ce qui est en cours, ce qui est tombé et revenu, ce qui revient souvent.'
      + (r.envoye ? ' Dernier envoi' + horodateCourt(r.envoye) + '.' : '') + (r.erreur ? ' Dernier échec : ' + r.erreur + '.' : '')
    : 'Ce qui s’est passé depuis la veille à 19 h, chaque matin, par le relais de courriel (vers les destinataires du canal) ou dans Teams — réglés plus haut, dans « Notifications ». L’aperçu est déjà calculé.';   // (lot 149)
  $('#rmEssai').hidden = !canaux.length;
}
if ($('#rmApercu')) $('#rmApercu').onclick = async () => {
  const b = $('#rmApercu'), t = $('#rmTexte');
  if (!t.hidden) { t.hidden = true; b.setAttribute('aria-expanded', 'false'); b.textContent = 'Voir le résumé de cette nuit'; return; }
  try {
    const r = await fetch('/api/resume-matin', { cache: 'no-store', credentials: 'same-origin' });
    const j = r.ok ? await r.json() : null;
    t.textContent = j && j.corps ? j.sujet + '\n\n' + j.corps + '\n\n(calculé' + horodateCourt(j.calcule) + ')' : 'Pas encore calculé : il l’est quelques minutes après le démarrage de Phare.';
  } catch { t.textContent = 'Aperçu indisponible : serveur injoignable.'; }
  t.hidden = false; b.setAttribute('aria-expanded', 'true'); b.textContent = 'Masquer le résumé';
};
if ($('#rmEssai')) $('#rmEssai').onclick = async () => {
  const m = $('#rmMsg'); m.textContent = '';
  const ok = await envoyerCommande({ type: 'resume-essai', par: compte.connecte ? compte.nom : operateurMemorise() });
  m.textContent = ok ? 'Essai demandé : il part dans la minute (le journal dit s’il est passé).' : 'L’essai n’a pas été transmis : serveur injoignable ou connexion refusée.';
};

/* (lot 148) LES NOTIFICATIONS AU CHOIX — « que je puisse choisir moi-même les alertes que je veux envoyer, et en ajouter
   d'autres par la suite et en retirer aussi » ; « et qu'on puisse tester les alertes avant de vraiment les activer, avec
   juste une adresse mail de test ». Un mode (coupé, essai vers une adresse, actif), des règles (une sorte d'alerte, sa
   gravité, une famille de machines si l'on veut), un essai tout de suite. Réglage commun, enregistré par Phare au nom de
   qui le change (GET/POST /api/notifications, Notifications.ps1) ; le canal (relais, webhook) reste sur le serveur.
   Les sortes : les préfixes des types d'alerte (relevés dans le journal du 27/11). */
const SORTES_NOTIF = [
  { cle: 'injoignable', groupe: 'Réseau', nom: 'Machine ou site qui ne répond plus', sortes: ['injoignable'], machine: true },
  { cle: 'liaisons', groupe: 'Réseau', nom: 'Liaison d’un site dégradée ou instable', sortes: ['lien-', 'instable'] },
  { cle: 'ports', groupe: 'Réseau', nom: 'Ports de switchs (saturés, coupés, qui bagottent, erreurs, boucles)', sortes: ['port-', 'compteur'], machine: true },
  { cle: 'unifi', groupe: 'Réseau', nom: 'UniFi : appareil déconnecté ou en erreur', sortes: ['unifi-'], machine: true },
  { cle: 'wifi', groupe: 'Réseau', nom: 'Wi-Fi saturé ou de mauvaise qualité', sortes: ['wifi-'] },
  { cle: 'disques', groupe: 'Serveurs et postes', nom: 'Disque presque plein', sortes: ['disque-'], sauf: ['disque-prevision'], machine: true },
  { cle: 'prevision', groupe: 'Serveurs et postes', nom: 'Disque bientôt plein (prévision)', sortes: ['disque-prevision'], machine: true },
  { cle: 'ressources', groupe: 'Serveurs et postes', nom: 'Processeur ou mémoire saturés', sortes: ['cpu', 'ram'], machine: true },
  { cle: 'metriques', groupe: 'Serveurs et postes', nom: 'Mesures indisponibles (agent)', sortes: ['metriques'], machine: true },
  { cle: 'nonvu', groupe: 'Serveurs et postes', nom: 'Machine plus vue depuis des jours', sortes: ['non-vu'], machine: true },
  { cle: 'services', groupe: 'Serveurs et postes', nom: 'Service arrêté ou port hors schéma', sortes: ['service'], machine: true },
  { cle: 'pagesweb', groupe: 'Serveurs et postes', nom: 'Page web qui ne répond plus', sortes: ['page-web'], machine: true },   // (lot 280)
  { cle: 'support', groupe: 'Serveurs et postes', nom: 'Système hors support', sortes: ['hors-support'], machine: true },
  { cle: 'taches', groupe: 'Serveurs et postes', nom: 'Tâche planifiée en échec ou en retard', sortes: ['tache-', 'taches-'], machine: true },   // (ADRIA)
  { cle: 'onduleurs', groupe: 'Matériel', nom: 'Onduleur (sur batterie, autonomie, charge)', sortes: ['onduleur-'] },
  { cle: 'imprimantes', groupe: 'Matériel', nom: 'Imprimante : consommable ou panne (papier…)', sortes: ['conso', 'impr-'] },
  { cle: 'securite', groupe: 'Sécurité', nom: 'Sécurité : agent NSClient++ ancien, SNMP par défaut, service en clair, MAC suspecte…', sortes: ['suspect-'], machine: true },
  { cle: 'certificats', groupe: 'Sécurité', nom: 'Certificat qui expire', sortes: ['certificat', 'infra-CERT'] },
  { cle: 'versions', groupe: 'Sécurité', nom: 'Version à risque dans un conteneur', sortes: ['infra-VERSION'] },
  { cle: 'docker', groupe: 'Infrastructure', nom: 'Conteneur arrêté ou défaillant', sortes: ['infra-DOCKER'] },
  { cle: 'dns', groupe: 'Infrastructure', nom: 'DNS', sortes: ['infra-DNS'] },
  { cle: 'annuaire', groupe: 'Infrastructure', nom: 'Annuaire et serveurs clés', sortes: ['infra-REF'] },
  { cle: 'liaisonsglobal', groupe: 'Infrastructure', nom: 'Contrôle d’ensemble des liaisons', sortes: ['infra-LIAISONS'] },
  { cle: 'enligne', groupe: 'Infrastructure', nom: 'Services en ligne (Microsoft 365…)', sortes: ['infra-SVC'] },
  { cle: 'telephonie', groupe: 'Infrastructure', nom: 'Téléphonie', sortes: ['infra-TEL'] },
  { cle: 'datacenters', groupe: 'Infrastructure', nom: 'Datacenters', sortes: ['infra-DC'] },
  { cle: 'stockage', groupe: 'Infrastructure', nom: 'Disque de Phare presque plein', sortes: ['infra-STOCKAGE'] },   // (lot 151)
  { cle: 'reseaux', groupe: 'Infrastructure', nom: 'Nouveau réseau hors des sites (à ranger)', sortes: ['infra-RESEAU'] },   // (lot 184)
  { cle: 'tout', groupe: 'Tout', nom: 'Toutes les alertes', sortes: ['*'], machine: true },
];
// proposées tant que rien n'est enregistré : les pannes, critiques seulement
const NOTIF_PROPOSE = { mode: 'coupe', adresseEssai: '', regles: [['injoignable', 'critique'], ['disques', 'critique'], ['onduleurs', 'toutes'], ['certificats', 'critique'], ['docker', 'critique'], ['dns', 'toutes'], ['annuaire', 'toutes']].map(([cle, gravite]) => ({ cle, gravite, famille: '' })) };
let notifReglage = null, notifLu = 0, notifProposition = true;
const sorteNotif = (cle) => SORTES_NOTIF.find(s => s.cle === cle);
// une règle telle que le serveur la garde : ses préfixes, et les types de machines de sa famille
function regleNotifComplete(r) {
  const s = sorteNotif(r.cle) || { sortes: r.sortes || [], sauf: r.sauf || [] };
  const f = r.famille ? FAMILLES.find(x => x.cle === r.famille) : null;
  return { cle: r.cle, sortes: s.sortes, sauf: s.sauf || [], gravite: r.gravite === 'toutes' ? 'toutes' : 'critique', famille: f ? f.cle : '', types: f && f.types ? f.types.slice(0, 20) : [] };
}
async function chargerNotifications(force) {
  if (!force && Date.now() - notifLu < 30000) return;
  notifLu = Date.now();
  try {
    const r = await fetch('/api/notifications', { cache: 'no-store', credentials: 'same-origin' });
    if (!r.ok) return;
    const j = await r.json();
    notifProposition = !j.reglage;
    notifReglage = j.reglage || JSON.parse(JSON.stringify(NOTIF_PROPOSE));
    retenirEssai(j.essai); retenirEssaiTeams(j.essaiTeams);
    dessinerNotifications();
  } catch (e) { /* serveur injoignable : on réessaiera */ }
  chargerCanal(force);   // (lot 149)
  chargerAcces(force);   // (lot 155)
}
/* le dernier essai connu : l'état (publié avant l'envoi, donc un tour en retard) ou /api/notifications (tout de suite) —
   le plus récent gagne, et à date égale celui qui a fini. (lot 149) Idem pour l'essai du canal Teams. */
let notifEssai = null, notifEssaiTeams = null;
const plusRecentEssai = (a, e) => (!e || !e.le) ? a : (!a || e.le > a.le || (e.le === a.le && a.enCours && !e.enCours)) ? e : a;
function retenirEssai(e) { notifEssai = plusRecentEssai(notifEssai, e); }
function retenirEssaiTeams(e) { notifEssaiTeams = plusRecentEssai(notifEssaiTeams, e); }
// après « Envoyer un essai » : on suit son résultat de près (une seconde), jusqu'à ce qu'il soit connu
async function suivreEssai(avant, teams) {
  for (let k = 0; k < 40; k++) {
    await new Promise(f => setTimeout(f, 1000));
    try {
      const r = await fetch('/api/notifications', { cache: 'no-store', credentials: 'same-origin' });
      if (!r.ok) continue;
      const j = await r.json();
      retenirEssai(j.essai); retenirEssaiTeams(j.essaiTeams);
      majEtatNotifications();
      const s = teams ? notifEssaiTeams : notifEssai;
      if (s && s.le !== avant && !s.enCours) return;
    } catch (e) { /* on réessaie */ }
  }
}

/* (lot 149) LE CANAL D'ENVOI, RÉGLÉ ICI — « je veux juste configurer les mails et tester depuis l'interface web ; si on
   pouvait gérer tout ça depuis l'interface web, ce serait encore mieux ». Relais SMTP, expéditeur, destinataires
   (facultatifs : pour le mode Actif et le résumé du matin), webhook Teams ; donnees/canal.json, relu par Phare sans
   redémarrer (GET/POST /api/canal, Notifications.ps1). Les SECRETS (mot de passe SMTP, webhook) se tapent ici mais ne
   reviennent jamais : on ne voit que « réglé ». Remplace ~/phare-notifications.sh. */
let canalPublic = null, canalLu = 0, canalRefuse = false, canalOuvert = false, canalInfo = '';
async function chargerCanal(force) {
  if (!force && Date.now() - canalLu < 30000) return;
  canalLu = Date.now();
  try {
    const r = await fetch('/api/canal', { cache: 'no-store', credentials: 'same-origin' });
    if (r.status === 401) { canalRefuse = true; canalPublic = null; }
    else if (r.ok) { canalRefuse = false; canalPublic = (await r.json()).canal || null; }
  } catch (e) { /* serveur injoignable : on réessaiera */ }
  dessinerCanal(); dessinerResumeReglage();
  // (lot 157) la ligne « Teams de test » dépend du canal lu (réglé, ou connexion requise) — jamais sous les doigts
  const cN = $('#ntCorps');
  if (notifReglage && cN && !cN.contains(document.activeElement)) dessinerNotifications();
}
/* (lot 160, « je trouve nul la façon de mettre plusieurs webhooks, sur une fenêtre flottante qui est dynamique ») Les
   webhooks en LIGNES NOMMÉES, comme les accès : le nom, l'adresse raccourcie (entière au survol), Copier, Retirer (second
   clic) ; une ligne pour en ajouter (nom + adresse). Chaque geste est enregistré tout de suite (POST /api/canal { teams:
   { ajouterWebhook | retirerWebhook } }) et ne redessine que la liste — jamais le reste du formulaire du canal. */
const webhooksArmes = new Set();
let webhooksMsg = null;   // { essai, t } : le dernier message, sous la liste concernée
function raccourcirWebhook(u) {
  try { return new URL(u).host + ' … ' + u.slice(-10); } catch { return u.slice(0, 28) + ' … ' + u.slice(-10); }
}
function listeWebhooks(essai) {
  const bloc = elt('div', 'wh-bloc'); bloc.dataset.essai = essai ? '1' : '0';
  const brut = canalPublic && canalPublic.teams ? (essai ? canalPublic.teams.listeEssai : canalPublic.teams.liste) : [];
  const liste = Array.isArray(brut) ? brut : (brut ? [brut] : []);
  const redessiner = (focusNom) => {
    const n = listeWebhooks(essai); bloc.replaceWith(n); majEtatNotifications();
    if (focusNom) { const i = n.querySelector('.wh-in-nom'); if (i) i.focus(); }
  };
  const ul = elt('ul', 'wh-liste'); ul.setAttribute('aria-label', essai ? 'Webhooks Teams de test' : 'Webhooks Teams');
  for (const w of liste) {
    const li = elt('li', 'wh-ligne');
    const mid = elt('div', 'wh-milieu');
    const ad = elt('span', 'wh-adresse', raccourcirWebhook(w.url)); ad.title = w.url;
    mid.append(elt('span', 'wh-nom', w.nom), ad);
    const act = elt('div', 'wh-actions');
    const bc = elt('button', null, 'Copier'); bc.type = 'button'; bc.setAttribute('aria-label', 'Copier l’adresse de « ' + w.nom + ' »');
    bc.onclick = async () => { bc.textContent = (await copierTexte(w.url)) ? 'Copié' : 'Copie refusée'; };
    const cle = (essai ? 'e ' : 'v ') + w.url, arme = webhooksArmes.has(cle);
    const bx = elt('button', arme ? 'cons-arme' : null, arme ? 'Confirmer le retrait' : 'Retirer'); bx.type = 'button';
    bx.setAttribute('aria-label', (arme ? 'Confirmer le retrait de « ' : 'Retirer « ') + w.nom + ' »');
    bx.onclick = async () => {
      if (!webhooksArmes.has(cle)) { webhooksArmes.clear(); webhooksArmes.add(cle); webhooksMsg = { essai, t: 'Cliquez encore pour retirer « ' + w.nom + ' ».' }; redessiner(false); const b2 = [...document.querySelectorAll('.wh-bloc[data-essai="' + (essai ? 1 : 0) + '"] .cons-arme')][0]; if (b2) b2.focus(); return; }
      bx.disabled = true;
      const err = await enregistrerCanalTeams({ retirerWebhook: { url: w.url, essai } });
      webhooksArmes.clear(); webhooksMsg = { essai, t: err || '« ' + w.nom + ' » retiré.' }; redessiner(true);
    };
    act.append(bc, bx); li.append(mid, act); ul.append(li);
  }
  if (!liste.length) ul.append(elt('li', 'wh-vide', canalRefuse ? 'Connectez-vous pour voir et régler les webhooks.'
    : essai ? 'Aucun webhook de test : ajoutez-en un ci-dessous.' : 'Aucun webhook : ajoutez celui du canal ci-dessous.'));
  bloc.append(ul);
  // ajouter : un nom pour s'y retrouver, l'adresse https:// du flux Workflows
  const aj = elt('div', 'wh-ajout');
  const iN = document.createElement('input'); iN.type = 'text'; iN.className = 'wh-in-nom'; iN.maxLength = 60; iN.placeholder = essai ? 'Mon chat Teams' : 'Équipe informatique'; iN.setAttribute('aria-label', 'Nom du webhook à ajouter');
  const iU = document.createElement('input'); iU.type = 'text'; iU.className = 'wh-in-url'; iU.maxLength = 2048; iU.spellcheck = false; iU.autocomplete = 'off';
  iU.placeholder = 'https://… (Teams > Workflows)'; iU.setAttribute('aria-label', 'Adresse du webhook à ajouter');
  const ba = elt('button', 'btn-secondaire', 'Ajouter'); ba.type = 'button';
  const m = elt('p', 'releve-msg wh-msg'); m.setAttribute('aria-live', 'polite');
  if (webhooksMsg && webhooksMsg.essai === essai) m.textContent = webhooksMsg.t;
  if (canalRefuse) { iN.disabled = iU.disabled = ba.disabled = true; }
  const ajouter = async () => {
    const u = iU.value.trim();
    if (!/^https:\/\/[^\s"<>]{8,}$/.test(u)) { m.textContent = 'Collez l’adresse https:// complète du webhook (Teams > Workflows > « Publier dans un canal lorsqu’une requête webhook est reçue »).'; iU.focus(); return; }
    ba.disabled = true;
    const err = await enregistrerCanalTeams({ ajouterWebhook: { nom: iN.value.trim(), url: u, essai } });
    if (err) { m.textContent = err; ba.disabled = false; iU.focus(); return; }   // la saisie reste là, à corriger
    webhooksMsg = { essai, t: 'Ajouté : ' + (iN.value.trim() || 'sans nom') + '.' }; redessiner(true);
  };
  ba.onclick = ajouter;
  for (const i of [iN, iU]) i.onkeydown = (ev) => { if (ev.key === 'Enter') { ev.preventDefault(); ajouter(); } };
  aj.append(iN, iU, ba);
  bloc.append(aj, m);
  return bloc;
}
/* (lot 157) une partie du canal Teams seulement (le webhook de test) : POST /api/canal { teams }, le reste gardé */
async function enregistrerCanalTeams(teams) {
  try {
    const r = await fetch('/api/canal', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify({ teams }) });
    const j = await r.json().catch(() => ({}));
    if (r.status === 401) return 'Connectez-vous pour régler le Teams de test : le changement est enregistré à votre nom.';
    if (!r.ok || !j.ok) return 'Non enregistré : ' + ((j.erreurs && j.erreurs.join(' ; ')) || j.erreur || 'serveur injoignable') + '.';
    canalPublic = j.canal;
    return '';
  } catch (e) { return 'Non enregistré : serveur injoignable.'; }
}
const nbDest = (n) => n ? n + ' destinataire' + (n > 1 ? 's' : '') : 'aucun destinataire';
function dessinerCanal(focus) {
  const box = $('#ntCanal'); if (!box) return;
  box.textContent = '';
  const st = elt('p', 'nt-canaux'); st.id = 'ntCanaux'; st.setAttribute('aria-live', 'polite'); box.append(st);
  const act = elt('div', 'nt-canal-actions');
  // (lot 163) le canal a sa page (« Canal d'envoi ») : le formulaire y est toujours ouvert, plus de « Régler le canal »
  const teamsRegle = canalPublic ? canalPublic.teams.webhookRegle : !!(notifEtatCourant || {}).teams;
  const bt = elt('button', 'btn-secondaire', 'Publier un essai dans Teams'); bt.type = 'button'; bt.id = 'ntEssaiTeams'; bt.hidden = !teamsRegle;
  bt.onclick = async () => {
    const avant = notifEssaiTeams ? notifEssaiTeams.le : '';
    bt.disabled = true;
    const ok = await envoyerCommande({ type: 'teams-essai', par: compte.connecte ? compte.nom : operateurMemorise() });
    if (!ok) { const e = $('#ntEssaiTeamsEtat'); if (e) { e.dataset.etat = 'echec'; e.textContent = 'L’essai n’a pas été transmis : serveur injoignable ou connexion refusée.'; } }
    else await suivreEssai(avant, true);
    const b2 = $('#ntEssaiTeams'); if (b2) b2.disabled = false;
  };
  act.append(bt); box.append(act);
  const et = elt('p', 'nt-essai'); et.id = 'ntEssaiTeamsEtat'; et.setAttribute('aria-live', 'polite'); box.append(et);
  if (canalInfo) box.append(elt('p', 'nt-canal-info', canalInfo));
  if (canalPublic) box.append(formCanal());
  else box.append(elt('p', 'maint-aide', canalRefuse ? 'Connectez-vous pour voir et régler le canal.' : 'Lecture du canal…'));
  majEtatNotifications();
  if (focus && focus.champ) { const c = $('#' + focus.champ); if (c) c.focus(); }
}
function formCanal() {
  const c = canalPublic.courriel, t = canalPublic.teams;
  const f = document.createElement('form'); f.className = 'nt-canal-form'; f.id = 'ntCanalForm'; f.noValidate = true;
  const inp = (type, id, val, o) => { const i = document.createElement('input'); i.type = type; i.id = id; if (val != null) i.value = val; Object.assign(i, o || {}); return i; };
  const champ = (lib, input, aide, large) => { const l = elt('label', 'maint-champ' + (large ? ' maint-large' : '')); l.htmlFor = input.id; l.append(elt('span', null, lib), input); if (aide) l.append(elt('small', 'nt-aide-champ', aide)); return l; };
  const caseA = (id, lib, coche) => { const l = elt('label', 'nt-case'), i = inp('checkbox', id); i.checked = !!coche; l.append(i, document.createTextNode(' ' + lib)); return l; };
  // le courriel
  const fsC = elt('fieldset', 'nt-fs'); fsC.append(elt('legend', null, 'Courriel'));
  const iSrv = inp('text', 'ncServeur', c.serveur, { placeholder: 'ex. votre-domaine.mail.protection.outlook.com', autocomplete: 'off', spellcheck: false, maxLength: 253 });
  const iPort = inp('number', 'ncPort', c.port || 25, { min: 1, max: 65535, inputMode: 'numeric' });
  const iUtil = inp('text', 'ncUtil', c.utilisateur, { placeholder: 'vide : sans compte', autocomplete: 'off', spellcheck: false, maxLength: 256 });
  const iMdp = inp('password', 'ncMdp', '', { placeholder: c.motDePasseRegle ? 'réglé — vide pour le garder' : 'aucun', autocomplete: 'new-password', maxLength: 256 });
  const iDe = inp('email', 'ncDe', c.de, { placeholder: 'phare@votre-domaine.fr', autocomplete: 'off', maxLength: 160 });
  const iDest = inp('text', 'ncDest', (c.destinataires || []).join(', '), { placeholder: 'facultatif — séparés par des virgules', autocomplete: 'off', spellcheck: false, maxLength: 2000 });
  const g1 = elt('div', 'nt-ligne-form');
  g1.append(champ('Relais SMTP', iSrv, 'Port 465 non pris en charge : 25 ou 587, avec STARTTLS.', true), champ('Port', iPort), caseA('ncTls', 'STARTTLS (chiffré)', c.tls));
  const g2 = elt('div', 'nt-ligne-form');
  g2.append(champ('Compte SMTP', iUtil), champ('Mot de passe', iMdp));
  if (c.motDePasseRegle) g2.append(caseA('ncEffMdp', 'effacer le mot de passe', false));
  const g3 = elt('div', 'nt-ligne-form');
  g3.append(champ('Expéditeur', iDe), champ('Destinataires', iDest, 'Pour le mode Actif et le résumé du matin. Vide : seul l’essai part, vers l’adresse de test.', true));
  fsC.append(g1, g2, g3);
  // Teams
  const fsT = elt('fieldset', 'nt-fs'); fsT.append(elt('legend', null, 'Teams'));
  // (lot 160) les webhooks en lignes nommées, enregistrés à chaque geste (listeWebhooks) : plus de zone de texte
  fsT.append(listeWebhooks(false), elt('small', 'nt-aide-champ', 'Chaque webhook (10 au plus) reçoit les alertes en mode Actif et le résumé du matin. Ajouter ou retirer s’enregistre tout de suite. Ils donnent le droit d’écrire dans le canal : visibles des seuls comptes connectés.'));
  // enregistrer
  const pied = elt('div', 'nt-canal-pied');
  // (lot 163) il n'enregistre que le courriel : les webhooks Teams s'enregistrent d'eux-mêmes, ligne par ligne
  const bOk = elt('button', 'btn-primaire', 'Enregistrer le courriel'); bOk.type = 'submit'; bOk.id = 'ncEnregistrer';
  const bAn = elt('button', 'btn-secondaire', 'Annuler les changements'); bAn.type = 'button';
  bAn.onclick = () => { canalInfo = ''; dessinerCanal({ champ: 'ncServeur' }); };   // (lot 163) le formulaire reprend ce qui est enregistré
  const msg = elt('p', 'dl-erreur'); msg.id = 'ncMsg'; msg.setAttribute('role', 'alert');
  pied.append(bOk, bAn); fsC.append(pied, msg); f.append(fsC, fsT);
  f.onsubmit = async (ev) => {
    ev.preventDefault(); msg.textContent = '';
    const courriel = { serveur: iSrv.value.trim(), port: iPort.value.trim(), tls: $('#ncTls').checked, utilisateur: iUtil.value.trim(), de: iDe.value.trim(), destinataires: iDest.value, adresseInterface: c.adresseInterface || (location.origin + '/') };
    if (iMdp.value) courriel.motDePasse = iMdp.value;
    if ($('#ncEffMdp') && $('#ncEffMdp').checked) courriel.effacerMotDePasse = true;
    // (lot 160) les webhooks ne passent plus par ici : chaque ligne s'enregistre d'elle-même
    bOk.disabled = true;
    try {
      const r = await fetch('/api/canal', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify({ courriel }) });
      const j = await r.json().catch(() => ({}));
      if (r.status === 401) msg.textContent = 'Connectez-vous pour régler le canal : le changement est enregistré à votre nom.';
      else if (!r.ok || !j.ok) msg.textContent = 'Canal non enregistré : ' + ((j.erreurs && j.erreurs.join(' ; ')) || j.erreur || 'serveur injoignable') + '.';
      else {
        canalPublic = j.canal;
        canalInfo = 'Courriel enregistré' + horodateCourt(new Date().toISOString()) + '. Pris en compte tout de suite : essayez-le depuis « Notifications », « Essayer »' + (canalPublic.teams.webhookRegle ? ', ou avec « Publier un essai dans Teams » ci-dessus' : '') + '.';
        dessinerCanal({ champ: 'ncEnregistrer' }); dessinerResumeReglage();
        return;
      }
    } catch (e) { msg.textContent = 'Canal non enregistré : serveur injoignable.'; }
    bOk.disabled = false;
  };
  return f;
}
/* (lot 151) CONSERVATION DES DONNÉES — « faudrait pas que ça emplafonne le disque ? une option pour gérer combien de temps
   on garde les alertes passées, les événements ». Ce que Phare occupe (mesuré toutes les dix minutes), la place libre de
   son disque (alerte sous 15 %), et les durées : journal, courbes, plafond du cache de la carte (POST /api/conservation,
   Stockage.ps1). Raccourcir efface aussitôt ce qui dépasse : le bouton demande un second clic. */
const CONS_JOURNAL = [[90, '90 jours'], [180, '6 mois'], [365, '1 an'], [730, '2 ans'], [1095, '3 ans'], [1825, '5 ans'], [0, 'sans limite']];
const CONS_COURBES = [[92, '3 mois'], [183, '6 mois'], [400, '13 mois'], [730, '2 ans'], [1095, '3 ans'], [1825, '5 ans'], [0, 'sans limite']];
const CONS_TUILES = [[200, '200 Mo'], [500, '500 Mo'], [1000, '1 Go'], [2000, '2 Go'], [5000, '5 Go']];
const octetsFr = (o) => o >= 1073741824 ? (o / 1073741824).toLocaleString('fr-FR', { maximumFractionDigits: 1 }) + ' Go'
  : o >= 1048576 ? (o / 1048576).toLocaleString('fr-FR', { maximumFractionDigits: 1 }) + ' Mo' : Math.round((o || 0) / 1024) + ' ko';
const cleCons = (c) => c ? c.journalJours + '|' + c.historiqueJours + '|' + c.tuilesMo : '';
let consForme = '', consMesure = '';
function rendreConservation(s, c) {
  const ul = $('#consPostes'), f = $('#consForm'); if (!ul || !f) return;
  if (s && (s.lu + cleCons(c)) !== consMesure) {
    consMesure = s.lu + cleCons(c);
    const d = s.disque;
    $('#consEtat').textContent = '(' + octetsFr(s.total) + (d ? ' · disque : ' + octetsFr(d.libre) + ' libres sur ' + octetsFr(d.total) : '') + ')';
    rgEtat('cons', octetsFr(s.total) + (d ? ' · disque ' + Math.round(d.pctLibre) + ' % libre' : ''), d ? (d.pctLibre < 5 ? 'critique' : d.pctLibre < 15 ? 'alerte' : 'ok') : 'ok');   // (lot 163)
    ul.textContent = '';
    for (const p of s.postes || []) {
      const li = elt('li', 'cons-poste');
      li.append(elt('span', 'cons-nom', p.nom), elt('span', 'cons-taille', octetsFr(p.octets) + (p.cle === 'tuiles' && c ? ' sur ' + octetsFr(c.tuilesMo * 1048576) + ' permis' : '')));
      ul.append(li);
    }
    if (d) {
      const li = elt('li', 'cons-poste cons-disque'); li.dataset.niveau = d.pctLibre < 5 ? 'critique' : d.pctLibre < 15 ? 'alerte' : 'ok';
      li.append(elt('span', 'cons-nom', 'Place libre sur le disque (alerte sous 15 %)'), elt('span', 'cons-taille', octetsFr(d.libre) + ' · ' + d.pctLibre.toLocaleString('fr-FR') + ' %'));
      ul.append(li);
    }
    ul.append(elt('li', 'cons-mesure', 'Mesuré' + horodateCourt(s.lu) + ', toutes les dix minutes.'));
  }
  // le formulaire ne se refait que si la conservation change, et jamais sous les doigts de quelqu'un
  if (c && cleCons(c) !== consForme && !(consForme && f.contains(document.activeElement))) { consForme = cleCons(c); dessinerConsForm(c); }
}
function dessinerConsForm(c) {
  const f = $('#consForm'); f.textContent = '';
  const sel = (id, lib, opts, val, suffixe, aide) => {
    const l = elt('label', 'maint-champ'); l.htmlFor = id;
    const s = document.createElement('select'); s.id = id;
    for (const [v, t] of opts) s.append(new Option(t, String(v)));
    if (!opts.some(([v]) => v === val)) s.append(new Option(val === 0 ? 'sans limite' : val + ' ' + suffixe, String(val)));   // une valeur de config.json
    s.value = String(val);
    l.append(elt('span', null, lib), s); if (aide) l.append(elt('small', 'nt-aide-champ', aide));
    return l;
  };
  f.append(sel('consJournal', 'Journal (événements, alertes passées)', CONS_JOURNAL, c.journalJours, 'jours'),
    sel('consCourbes', 'Courbes des machines', CONS_COURBES, c.historiqueJours, 'jours', 'Au-delà de 30 jours, une moyenne par jour.'),
    sel('consTuiles', 'Cache de la carte', CONS_TUILES, c.tuilesMo, 'Mo', 'Les tuiles les plus anciennes partent d’abord.'));
  const b = elt('button', 'btn-secondaire', 'Enregistrer'); b.type = 'submit'; b.id = 'consEnregistrer';
  const m = elt('span', 'releve-msg'); m.id = 'consMsg'; m.setAttribute('aria-live', 'polite');
  f.append(b, m);
  let arme = false;
  f.onchange = () => { arme = false; b.textContent = 'Enregistrer'; b.classList.remove('cons-arme'); m.textContent = ''; };
  f.onsubmit = async (ev) => {
    ev.preventDefault();
    const corps = { journalJours: +$('#consJournal').value, historiqueJours: +$('#consCourbes').value, tuilesMo: +$('#consTuiles').value };
    const plusCourt = (n, a) => n > 0 && (a === 0 || n < a);
    const efface = [];
    if (plusCourt(corps.journalJours, c.journalJours)) efface.push('les événements de plus de ' + $('#consJournal').selectedOptions[0].text);
    if (plusCourt(corps.historiqueJours, c.historiqueJours)) efface.push('les points de courbe de plus de ' + $('#consCourbes').selectedOptions[0].text);
    if (corps.tuilesMo < c.tuilesMo) efface.push('des tuiles de carte au-delà de ' + $('#consTuiles').selectedOptions[0].text);
    if (efface.length && !arme) {
      arme = true; b.textContent = 'Confirmer : effacer'; b.classList.add('cons-arme');
      m.textContent = 'Cela effacera aussitôt ' + efface.join(', ') + '. Cliquez encore pour confirmer.';
      return;
    }
    b.disabled = true;
    try {
      const r = await fetch('/api/conservation', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify(corps) });
      const j = await r.json().catch(() => ({}));
      if (r.status === 401) { m.textContent = 'Connectez-vous pour changer la conservation : le changement est enregistré à votre nom.'; b.disabled = false; return; }
      if (!r.ok || !j.ok) { m.textContent = 'Non enregistré : ' + (j.erreur || 'serveur injoignable') + '.'; b.disabled = false; return; }
      consForme = cleCons(j.conservation); dessinerConsForm(j.conservation);
      const m2 = $('#consMsg'); if (m2) m2.textContent = 'Enregistré' + (efface.length ? ' : l’élagage passe dans la minute.' : '.');
      const s2 = $('#consJournal'); if (s2) s2.focus();
    } catch (e) { m.textContent = 'Non enregistré : serveur injoignable.'; b.disabled = false; }
  };
}

/* (lot 155) ACCÈS AUX ÉQUIPEMENTS — « pouvoir changer la communauté depuis la page web, ou en mettre plusieurs, pareil pour
   le SNMP et NSClient ». Les communautés SNMP et les mots de passe de l'agent NSClient++, dans leur ordre d'essai : chaque
   équipement retient celui qui lui répond. Les secrets partent au serveur (POST /api/acces) et n'en reviennent JAMAIS : la
   page n'en voit que le nom et la longueur. Combien d'équipements répondent avec chacun : etat.acces (Get-UsageAcces). */
let accesPublic = null, accesLu = 0, accesRefuse = false, accesUsage = null, accesCleUsage = '', accesEdition = '', accesMsg = null;
const accesArme = new Set();   // les « Retirer » cliqués une fois, en attente du second clic
const accesVus = new Map();    // (lot 156) les valeurs montrées à l'œil, 30 s : « snmp:id » -> { valeur }
const OEIL = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/></svg>';
const OEIL_BARRE = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2 12s3.6-7 10-7c2 0 3.8.7 5.3 1.7M22 12s-3.6 7-10 7c-2 0-3.8-.7-5.3-1.7"/><path d="M9.9 9.9a3 3 0 0 0 4.2 4.2"/><path d="M3 3l18 18"/></svg>';
async function chargerAcces(force) {
  if (!force && Date.now() - accesLu < 30000) return;
  accesLu = Date.now();
  try {
    const r = await fetch('/api/acces', { cache: 'no-store', credentials: 'same-origin' });
    if (r.status === 401) { accesRefuse = true; accesPublic = null; }
    else if (r.ok) { accesRefuse = false; accesPublic = (await r.json()).acces || null; }
  } catch (e) { /* serveur injoignable : on réessaiera */ }
  dessinerAcces(true);
}
// l'état, à chaque tour : le décompte seul (jamais sous les doigts de quelqu'un qui tape)
function rendreAcces(u) {
  const cle = JSON.stringify(u || null);
  if (cle === accesCleUsage) return;
  accesCleUsage = cle; accesUsage = u || null;
  dessinerAcces(false);
}
async function envoyerAcces(corps) {
  try {
    const r = await fetch('/api/acces', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify(corps) });
    const j = await r.json().catch(() => ({}));
    if (r.status === 401) return 'Connectez-vous pour changer les accès : le changement est enregistré à votre nom.';
    if (!r.ok || !j.ok) return 'Non enregistré : ' + (j.erreur || 'serveur injoignable') + '.';
    accesPublic = j.acces || accesPublic; accesArme.clear(); accesEdition = '';
    return '';
  } catch (e) { return 'Non enregistré : serveur injoignable.'; }
}
function dessinerAcces(force) {
  const box = $('#accCorps'); if (!box) return;
  // jamais sous les doigts : un champ en main, ou une saisie pas encore envoyée, attendent (le décompte suivra)
  if (!force && ((box.contains(document.activeElement) && document.activeElement.tagName === 'INPUT')
    || [...box.querySelectorAll('input')].some(i => i.type !== 'number' && i.value))) return;
  const focusId = (box.contains(document.activeElement) && document.activeElement.dataset) ? document.activeElement.dataset.acc : null;
  box.textContent = '';
  if (!accesPublic) {
    box.append(elt('p', 'maint-aide', accesRefuse ? 'Connectez-vous pour voir et régler les accès.' : 'Lecture des accès…'));
    $('#accEtat').textContent = '';
    return;
  }
  const liste = (x) => Array.isArray(x) ? x : (x ? [x] : []);   // un JSON d'un seul élément peut arriver en objet
  const cs = liste(accesPublic.snmp?.communautes), ms = liste(accesPublic.agent?.motsDePasse);
  $('#accEtat').textContent = '(' + cs.length + ' communauté' + (cs.length > 1 ? 's' : '') + ' SNMP · ' + ms.length + ' mot' + (ms.length > 1 ? 's' : '') + ' de passe d’agent)';
  rgEtat('acces', cs.length + ' communauté' + (cs.length > 1 ? 's' : '') + ' · ' + ms.length + ' mot' + (ms.length > 1 ? 's' : '') + ' de passe' + (accesUsage && accesUsage.agentRefus ? ' · ' + accesUsage.agentRefus + ' refus' : ''), accesUsage && accesUsage.agentRefus ? 'alerte' : 'ok');   // (lot 163)
  box.append(
    sectionAcces('snmp', 'Communautés SNMP', 'Pour lire switchs, bornes, imprimantes, pare-feu et serveurs Linux, en lecture seule. Un équipement muet essaie la suivante au relevé d’après.', cs, accesUsage?.snmp),
    sectionAcces('agent', 'Agent NSClient++', 'Pour lire les serveurs et postes Windows. Le suivant n’est essayé que si l’agent répond « mot de passe refusé » — jamais à un agent muet.', ms, accesUsage?.agent));
  const md = accesPublic.modifie;
  if (md && md.le) box.append(elt('p', 'acc-modifie', 'Modifié' + horodateCourt(md.le) + (md.par ? ' par ' + md.par : '') + '.'));
  if (focusId) { const f = [...box.querySelectorAll('[data-acc]')].find(x => x.dataset.acc === focusId); if (f) f.focus(); }
}
function sectionAcces(cle, titre, aide, liste, usage) {
  const s = elt('section', 'acc-sec'); s.setAttribute('aria-label', titre);
  s.append(elt('h4', null, titre), elt('p', 'maint-aide', aide));
  if (cle === 'agent' && accesUsage && accesUsage.agentRefus) {
    const n = accesUsage.agentRefus, noms = accesUsage.agentRefusNoms || [];
    s.append(elt('p', 'acc-refus', '⚠ ' + n + (n > 1 ? ' machines refusent' : ' machine refuse') + ' tous ces mots de passe : ' + noms.join(', ') + (n > noms.length ? '…' : '') + '.'));
  }
  const ol = elt('ol', 'acc-liste');
  // data-acc porte la liste : l'identifiant « config » existe dans les deux (le focus revient au bon bouton)
  const bouton = (txt, id, quoi, titreB) => { const b = elt('button', null, txt); b.type = 'button'; b.dataset.acc = quoi + ':' + cle + ':' + id; if (titreB) b.title = titreB; return b; };
  liste.forEach((e, i) => {
    const li = elt('li', 'acc-ligne');
    li.append(elt('span', 'acc-rang', String(i + 1)));
    const mid = elt('div', 'acc-milieu');
    if (accesEdition === cle + ':' + e.id) {
      const lg = elt('div', 'acc-renom-ligne');
      const inp = document.createElement('input'); inp.type = 'text'; inp.maxLength = 60; inp.value = e.nom; inp.dataset.acc = 'renom:' + e.id;
      inp.setAttribute('aria-label', 'Nouveau nom de « ' + e.nom + ' »');
      const ok = elt('button', 'acc-renom-ok', 'Renommer'); ok.type = 'button';
      const non = elt('button', 'acc-renom-non', 'Annuler'); non.type = 'button';
      const valider = async () => {
        const nn = inp.value.trim();
        if (!nn || nn === e.nom) { accesEdition = ''; dessinerAcces(true); return; }
        ok.disabled = true;
        accesMsg = { cle, t: await envoyerAcces({ [cle]: { renommer: { id: e.id, nom: nn } } }) };
        dessinerAcces(true);
      };
      ok.onclick = valider; non.onclick = () => { accesEdition = ''; dessinerAcces(true); };
      inp.onkeydown = (ev) => { if (ev.key === 'Enter') { ev.preventDefault(); valider(); } else if (ev.key === 'Escape') { accesEdition = ''; dessinerAcces(true); } };
      lg.append(inp, ok, non); mid.append(lg);
      setTimeout(() => { inp.focus(); inp.select(); }, 0);
    } else mid.append(elt('span', 'acc-nom', e.nom));
    const det = elt('span', 'acc-detail');
    // (lot 156) l'œil : la valeur, demandée au serveur pour CETTE entrée (notée au journal), affichée 30 s
    const kV = cle + ':' + e.id, vu = accesVus.get(kV);
    const quoiV = (cle === 'snmp' ? 'la communauté « ' : 'le mot de passe « ') + e.nom + ' »';
    const oeil = elt('button', 'acc-oeil'); oeil.type = 'button'; oeil.dataset.acc = 'oeil:' + cle + ':' + e.id;
    oeil.setAttribute('aria-pressed', vu ? 'true' : 'false');
    oeil.setAttribute('aria-label', (vu ? 'Masquer ' : 'Afficher ') + quoiV); oeil.title = vu ? 'Masquer' : 'Afficher (noté au journal à votre nom)';
    oeil.innerHTML = vu ? OEIL_BARRE : OEIL;
    oeil.onclick = async () => {
      if (accesVus.has(kV)) { accesVus.delete(kV); dessinerAcces(true); return; }
      // occupé, pas « disabled » : un bouton désactivé perd le focus clavier, que le redessin ne saurait plus rendre
      if (oeil.getAttribute('aria-busy') === 'true') return;
      oeil.setAttribute('aria-busy', 'true');
      try {
        const r = await fetch('/api/acces', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify({ voir: { type: cle, id: e.id } }) });
        const j = await r.json().catch(() => ({}));
        if (r.ok && j.ok && typeof j.valeur === 'string') {
          const v = { valeur: j.valeur }; accesVus.set(kV, v);
          setTimeout(() => { if (accesVus.get(kV) === v) { accesVus.delete(kV); dessinerAcces(true); } }, 30000);
        } else accesMsg = { cle, t: r.status === 401 ? 'Connectez-vous pour afficher une valeur.' : 'Non affiché : ' + (j.erreur || 'serveur injoignable') + '.' };
      } catch (er) { accesMsg = { cle, t: 'Non affiché : serveur injoignable.' }; }
      dessinerAcces(true);
    };
    if (vu) {
      det.append(elt('span', 'acc-valeur', vu.valeur), oeil);
      const cp = elt('button', 'acc-oeil acc-copier', 'Copier'); cp.type = 'button'; cp.dataset.acc = 'copier:' + cle + ':' + e.id;
      cp.setAttribute('aria-label', 'Copier ' + quoiV);
      cp.onclick = async () => {
        let fait = false;
        try { if (navigator.clipboard && window.isSecureContext) { await navigator.clipboard.writeText(vu.valeur); fait = true; } } catch (er) { /* refusé : on sélectionne */ }
        if (!fait) { const s = cp.previousSibling && cp.previousSibling.previousSibling; if (s) { const rg = document.createRange(); rg.selectNodeContents(s); const sel = getSelection(); sel.removeAllRanges(); sel.addRange(rg); } }
        cp.textContent = fait ? 'Copié' : 'Sélectionné : Ctrl+C';
      };
      det.append(cp);
    } else det.append(elt('span', 'acc-masque', '•'.repeat(Math.min(Math.max(e.longueur, 1), 10))), oeil, ' ' + e.longueur + ' caractère' + (e.longueur > 1 ? 's' : ''));
    const u = (Array.isArray(usage) ? usage : (usage ? [usage] : [])).find(x => x.id === e.id);
    if (u) {
      det.append(' · ');
      det.append(u.repond ? elt('span', 'acc-repond', 'répond sur ' + u.repond + (u.repond > 1 ? ' équipements' : ' équipement'))
        : elt('span', 'acc-muet', 'aucune réponse pour l’instant'));
    }
    mid.append(det); li.append(mid);
    const act = elt('div', 'acc-actions');
    if (i > 0) {
      const b = bouton('↑ Essayer d’abord', e.id, 'monter', 'Passer en tête : essayé d’abord par les équipements qui n’en ont pas encore retenu');
      b.onclick = async () => { b.disabled = true; accesMsg = { cle, t: await envoyerAcces({ [cle]: { monter: e.id } }) }; dessinerAcces(true); };
      act.append(b);
    }
    const br = bouton('Renommer', e.id, 'renommer');
    br.onclick = () => { accesEdition = cle + ':' + e.id; accesMsg = null; dessinerAcces(true); };
    const seule = cle === 'snmp' && liste.length <= 1;
    const arme = accesArme.has(cle + ':' + e.id);
    const bx = bouton(arme ? 'Confirmer le retrait' : 'Retirer', e.id, 'retirer', seule ? 'Il faut garder au moins une communauté' : '');
    if (arme) bx.classList.add('cons-arme');
    bx.disabled = seule;
    bx.onclick = async () => {
      if (!accesArme.has(cle + ':' + e.id)) {
        accesArme.clear(); accesArme.add(cle + ':' + e.id);
        accesMsg = { cle, t: (u && u.repond ? u.repond + (u.repond > 1 ? ' équipements y répondent' : ' équipement y répond') + ' : ils essaieront les autres. ' : '') + 'Cliquez encore pour retirer « ' + e.nom + ' ».' };
        dessinerAcces(true); return;
      }
      bx.disabled = true; accesMsg = { cle, t: await envoyerAcces({ [cle]: { retirer: e.id } }) }; dessinerAcces(true);
    };
    act.append(br, bx); li.append(act); ol.append(li);
  });
  if (!liste.length) ol.append(elt('li', 'acc-vide', cle === 'agent'
    ? 'Aucun mot de passe : l’agent n’est pas interrogé, les serveurs Windows sont lus en WMI s’ils le permettent.'
    : 'Aucune communauté.'));
  s.append(ol);

  // ajouter : le nom (libre) et la valeur (masquée, jamais réaffichée)
  const f = elt('form', 'acc-ajout'); f.noValidate = true; f.autocomplete = 'off';
  const champ = (lib, type, id, attrs) => {
    const l = elt('label', 'maint-champ'); const i = document.createElement('input'); i.type = type; i.id = id; i.dataset.acc = id;
    Object.assign(i, attrs || {}); l.htmlFor = id; l.append(elt('span', null, lib), i); return [l, i];
  };
  const [lNom, iNom] = champ('Nom (pour s’y retrouver)', 'text', 'accNom-' + cle, { maxLength: 60, placeholder: cle === 'snmp' ? 'Serveurs Linux' : 'Serveurs 2017' });
  const [lVal, iVal] = champ(cle === 'snmp' ? 'Communauté' : 'Mot de passe', 'password', 'accVal-' + cle, { maxLength: cle === 'snmp' ? 64 : 128, autocomplete: 'new-password' });
  iVal.spellcheck = false; iVal.setAttribute('autocapitalize', 'off');
  const ba = elt('button', 'btn-secondaire', 'Ajouter'); ba.type = 'submit'; ba.dataset.acc = 'ajouter-' + cle;
  const m = elt('span', 'releve-msg'); m.setAttribute('aria-live', 'polite');
  if (accesMsg && accesMsg.cle === cle) m.textContent = accesMsg.t;
  f.append(lNom, lVal, ba, m);
  f.onsubmit = async (ev) => {
    ev.preventDefault();
    if (!iVal.value) { m.textContent = (cle === 'snmp' ? 'La communauté' : 'Le mot de passe') + ' manque.'; iVal.focus(); return; }
    ba.disabled = true;
    const t = await envoyerAcces({ [cle]: { ajouter: { nom: iNom.value.trim(), valeur: iVal.value } } });
    iVal.value = '';
    accesMsg = { cle, t: t || (cle === 'snmp' ? 'Communauté ajoutée : les équipements muets l’essaieront à leur prochain relevé.' : 'Mot de passe ajouté : essayé là où l’agent refuse les autres.') };
    dessinerAcces(true);
    if (t) { const v = $('#accVal-' + cle); if (v) v.focus(); }
  };
  s.append(f);

  // le port de l'agent
  if (cle === 'agent') {
    const fp = elt('form', 'acc-ajout'); fp.noValidate = true; fp.autocomplete = 'off';
    const [lP, iP] = champ('Port de l’agent', 'number', 'accPort', { min: 1, max: 65535, value: String(accesPublic.agent?.port || 12489) });
    lP.classList.add('acc-port');
    const bp = elt('button', 'btn-secondaire', 'Enregistrer le port'); bp.type = 'submit'; bp.dataset.acc = 'port';
    const mp = elt('span', 'releve-msg'); mp.setAttribute('aria-live', 'polite');
    if (accesMsg && accesMsg.cle === 'port') mp.textContent = accesMsg.t;
    fp.append(lP, bp, mp);
    fp.onsubmit = async (ev) => {
      ev.preventDefault(); bp.disabled = true;
      const t = await envoyerAcces({ agent: { port: iP.value } });
      accesMsg = { cle: 'port', t: t || 'Enregistré.' }; dessinerAcces(true);
    };
    s.append(fp);
  }
  return s;
}

/* le résumé du matin : allumé ou non, son heure, ses jours, ses canaux (POST /api/canal { resume }) */
function dessinerResumeReglage() {
  const box = $('#rmReglage'); if (!box) return;
  box.textContent = '';
  if (!canalPublic) { if (canalRefuse) box.append(elt('p', 'maint-aide', 'Connectez-vous pour le régler.')); return; }
  const r = canalPublic.resume, c = canalPublic.courriel;
  const f = document.createElement('form'); f.className = 'rm-form'; f.noValidate = true;
  const lA = elt('label', 'nt-case'), iA = document.createElement('input'); iA.type = 'checkbox'; iA.id = 'rmActif'; iA.checked = !!r.actif; lA.append(iA, document.createTextNode(' Envoyer le résumé chaque matin'));
  const lH = elt('label', 'maint-champ'), iH = document.createElement('input'); iH.type = 'time'; iH.id = 'rmHeure'; iH.value = r.heure || '07:45'; lH.htmlFor = 'rmHeure'; lH.append(elt('span', null, 'Heure'), iH);
  const lJ = elt('label', 'maint-champ'), sJ = document.createElement('select'); sJ.id = 'rmJours'; lJ.htmlFor = 'rmJours';
  sJ.append(new Option('du lundi au vendredi', 'semaine'), new Option('tous les jours', 'tous')); sJ.value = (r.jours || []).length === 7 ? 'tous' : 'semaine';
  lJ.append(elt('span', null, 'Jours'), sJ);
  const fsK = elt('fieldset', 'maint-jours'); fsK.append(elt('legend', null, 'Par'));
  for (const [v, t] of [['courriel', 'courriel'], ['teams', 'Teams']]) { const l = elt('label'), i = document.createElement('input'); i.type = 'checkbox'; i.name = 'rmCanal'; i.value = v; i.checked = (r.canaux || []).includes(v); l.append(i, document.createTextNode(' ' + t)); fsK.append(l); }
  const b = elt('button', 'btn-secondaire', 'Enregistrer'); b.type = 'submit';
  const m = elt('span', 'releve-msg'); m.id = 'rmRegMsg'; m.setAttribute('aria-live', 'polite');
  f.append(lA, lH, lJ, fsK, b, m);
  // ce qui manque pour qu'il parte vraiment
  const manque = [];
  if ((r.canaux || []).includes('courriel') && !(c.serveur && (c.destinataires || []).length)) manque.push(c.serveur ? 'par courriel, il faut des destinataires dans le canal' : 'par courriel, il faut d’abord un relais');
  if ((r.canaux || []).includes('teams') && !canalPublic.teams.webhookRegle) manque.push('dans Teams, il faut d’abord un webhook');
  if (r.actif && manque.length) f.append(elt('p', 'nt-aide-canal rm-manque', 'Pour qu’il parte : ' + manque.join(' ; ') + ' (« Régler le canal », plus haut).'));
  f.onsubmit = async (ev) => {
    ev.preventDefault(); m.textContent = '';
    const resume = { actif: iA.checked, heure: iH.value || '07:45', jours: sJ.value === 'tous' ? [1, 2, 3, 4, 5, 6, 7] : [1, 2, 3, 4, 5], canaux: [...f.querySelectorAll('input[name="rmCanal"]:checked')].map(x => x.value) };
    try {
      const rr = await fetch('/api/canal', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify({ resume }) });
      const j = await rr.json().catch(() => ({}));
      if (!rr.ok || !j.ok) { m.textContent = 'Non enregistré : ' + (j.erreur || (rr.status === 401 ? 'connexion requise' : 'serveur injoignable')) + '.'; return; }
      canalPublic = j.canal; dessinerResumeReglage();
      const m2 = $('#rmRegMsg'); if (m2) m2.textContent = 'Enregistré.';
      const a = $('#rmActif'); if (a) a.focus();
    } catch (e) { m.textContent = 'Non enregistré : serveur injoignable.'; }
  };
  box.append(f);
}
/* Le changement s'applique TOUT DE SUITE à la page (le geste suivant part de lui, même si le serveur n'a pas encore
   répondu : sans cela, une gravité puis une famille changées coup sur coup, la seconde effaçait la première), puis les
   envois partent l'un après l'autre. La réponse du serveur ne remplace la page qu'une fois la file vide. */
let notifFile = Promise.resolve(), notifEnvoisEnCours = 0;
function enregistrerNotifications(reg, focus) {
  const nouveau = { mode: reg.mode, adresseEssai: reg.adresseEssai || '', regles: reg.regles.map(r => Object.assign({}, r)), modifie: notifReglage && notifReglage.modifie };
  notifReglage = nouveau; notifProposition = false;
  dessinerNotifications(focus);
  notifEnvoisEnCours++;
  const p = notifFile.then(() => posterNotifications(nouveau, focus));
  notifFile = p.catch(() => {});
  return p;
}
async function posterNotifications(reg, focus) {
  const corps = { mode: reg.mode, adresseEssai: reg.adresseEssai || '', regles: reg.regles.map(regleNotifComplete) };
  let msgErr = '';
  try {
    const r = await fetch('/api/notifications', { method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'same-origin', body: JSON.stringify(corps) });
    if (r.status === 401) msgErr = 'Connectez-vous pour changer les notifications : le réglage est enregistré à votre nom.';
    else {
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.ok) msgErr = 'Réglage non enregistré : ' + (j.erreur || 'serveur injoignable') + '.';
      else if (notifEnvoisEnCours === 1) { notifReglage = j.reglage; dessinerNotifications(focus); }
    }
  } catch (e) { msgErr = 'Réglage non enregistré : serveur injoignable.'; }
  notifEnvoisEnCours--;
  if (msgErr) { await chargerNotifications(true); }   // la page reprend ce que le serveur garde vraiment
  const m = $('#ntMsg'); if (m) m.textContent = msgErr || (notifEnvoisEnCours ? '' : 'Enregistré.');
  return !msgErr;
}
// à chaque état : les canaux réglés et le dernier essai (le formulaire, lui, ne se refait qu'après un geste)
let notifEtatCourant = null;
function rendreNotifications(n) {
  notifEtatCourant = n || null;
  if (n) { retenirEssai(n.essai); retenirEssaiTeams(n.essaiTeams); }
  if (!$('#ntBloc')) return;
  if (!notifReglage) { chargerNotifications(); return; }
  if (!$('#ntCanaux')) dessinerCanal();
  majEtatNotifications();
}
function majEtatNotifications() {
  const n = notifEtatCourant || {}, c = $('#ntCanaux'), e = $('#ntEssaiEtat'), t = $('#ntEtat');
  if (t && notifReglage) t.textContent = '(' + ({ coupe: 'coupées', essai: 'en essai', actif: 'actives' }[notifReglage.mode] || '') + (notifProposition ? ', rien d’enregistré encore' : '') + ')';
  if (notifReglage) {   // (lot 163) l'état dans le menu des réglages
    const nR = (notifReglage.regles || []).length, md = notifReglage.mode;
    rgEtat('notif', ({ coupe: 'Coupées', essai: 'En essai', actif: 'Actives' }[md] || '') + ' · ' + nR + ' sorte' + (nR > 1 ? 's' : '') + ' d’alertes', md === 'actif' ? 'ok' : md === 'essai' ? 'alerte' : 'off');
  }
  {
    const cp = canalPublic && canalPublic.courriel, relais = cp ? !!(cp.serveur && cp.de) : !!n.relais;
    const nbH = canalPublic ? String(canalPublic.teams.webhook || '').split(/\s+/).filter(Boolean).length : (n.teams ? 1 : 0);
    rgEtat('canal', 'Courriel ' + (relais ? '✓' : '✗') + ' · Teams ' + (nbH ? '✓' + (nbH > 1 ? ' (' + nbH + ' canaux)' : '') : '✗'), relais || nbH ? 'ok' : 'off');
  }
  if (c) {
    // (lot 149) le canal : en détail quand on peut le lire (connecté), sinon d'après l'état
    c.textContent = '';
    const ligne = (ok, quoi) => { const s = elt('span', 'nt-canal'); s.dataset.ok = ok ? '1' : '0'; s.textContent = (ok ? '✓ ' : '✗ ') + quoi; c.append(s); };
    const cp = canalPublic && canalPublic.courriel, relais = cp ? !!(cp.serveur && cp.de) : !!n.relais;
    const nd = cp ? (cp.destinataires || []).length : (n.destinataires || 0), teams = canalPublic ? canalPublic.teams.webhookRegle : !!n.teams;
    ligne(relais, !relais ? 'Courriel : pas de relais réglé' : cp ? 'Courriel : ' + cp.serveur + ':' + cp.port + (cp.tls ? ' (STARTTLS)' : '') + ', de ' + cp.de + ', ' + nbDest(nd) : 'Courriel : relais réglé, ' + nbDest(nd));
    // (lot 158) combien de canaux, quand on peut le lire
    const nbH = (s) => String(s || '').split(/\s+/).filter(Boolean).length;
    const nV = canalPublic ? nbH(canalPublic.teams.webhook) : 0, nE = canalPublic ? nbH(canalPublic.teams.webhookEssai) : 0;
    ligne(teams, teams ? 'Teams : ' + (nV > 1 ? nV + ' canaux réglés' : 'webhook réglé') : 'Teams : pas réglé');
    const teamsTest = canalPublic ? !!canalPublic.teams.webhookEssaiRegle : !!n.teamsEssai;   // (lot 157)
    ligne(teamsTest, teamsTest ? 'Teams de test : ' + (nE > 1 ? nE + ' canaux' : 'réglé') : 'Teams de test : pas réglé');
    if (notifReglage && notifReglage.mode === 'actif' && !nd && !teams) c.append(elt('span', 'nt-aide-canal nt-alerte', 'Mode Actif, mais ni destinataire ni Teams : rien ne part.'));
    if (canalRefuse) c.append(elt('span', 'nt-aide-canal', 'Connectez-vous pour voir et régler le canal.'));
  }
  // (lot 157) le dernier essai Teams s'affiche là où il a été demandé : le vrai canal (en haut) ou le canal de test
  const sT = notifEssaiTeams || {}, deTest = sT.cible === 'essai';
  const et = $('#ntEssaiTeamsEtat'), ett = $('#ntEssaiTeamsTestEtat');
  for (const [p, sien] of [[et, !deTest], [ett, deTest]]) {
    if (!p) continue;
    if (!sien || !sT.le) { p.dataset.etat = ''; p.textContent = ''; continue; }
    p.dataset.etat = sT.enCours ? 'encours' : (sT.ok ? 'ok' : 'echec');
    const ou = (deTest ? 'dans le' + (sT.nb > 1 ? 's ' + sT.nb + ' canaux' : ' canal') + ' Teams de test' : 'dans Teams' + (sT.nb > 1 ? ' (' + sT.nb + ' canaux)' : ''));
    p.textContent = sT.enCours ? 'Message d’essai en cours de publication ' + ou + '…'
      : sT.ok ? '✓ Message d’essai publié ' + ou + horodateCourt(sT.le) + (deTest ? ' : ' + (sT.n ? sT.n + ' alerte' + (sT.n > 1 ? 's' : '') + ' en cours retenue' + (sT.n > 1 ? 's' : '') + ' par vos choix.' : 'aucune alerte en cours ne correspond à vos choix (le message le dit).') : '.')
      : '✗ Essai Teams non publié' + horodateCourt(sT.le) + ' : ' + String(sT.erreur || 'raison inconnue').replace(/[.\s]+$/, '') + '.';
  }
  if (e) {
    const s = notifEssai || {};
    e.dataset.etat = s.enCours ? 'encours' : (s.le ? (s.ok ? 'ok' : 'echec') : '');
    e.textContent = !s.le ? '' : s.enCours ? 'Essai en cours d’envoi à ' + s.adresse + '…'
      : s.ok ? '✓ Essai envoyé à ' + s.adresse + horodateCourt(s.le) + ' : ' + (s.n ? s.n + ' alerte' + (s.n > 1 ? 's' : '') + ' en cours retenue' + (s.n > 1 ? 's' : '') + ' par vos choix.' : 'aucune alerte en cours ne correspond à vos choix (le message le dit).')
      : '✗ Essai non envoyé' + horodateCourt(s.le) + ' : ' + String(s.erreur || 'raison inconnue').replace(/[.\s]+$/, '') + '.';
  }
}
/* (lot 163, maquette A choisie le 27/11 : « la partie Réglages, c'est très brouillon, j'ai du mal à me retrouver ») Un menu à
   gauche — six sections, chacune avec son état en une ligne (rgEtat, appelé par chaque section quand elle se dessine) —,
   une section à la fois à droite ; la dernière ouverte est gardée (localStorage). Flèches haut / bas dans le menu. */
const RG_CLE = 'phare.reglages.page';
function montrerReglage(cle, focus) {
  const items = [...document.querySelectorAll('.rg-item')]; if (!items.length) return;
  if (!items.some(b => b.dataset.rg === cle)) cle = 'notif';
  for (const b of items) { if (b.dataset.rg === cle) b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current'); }
  for (const p of document.querySelectorAll('.rg-page')) p.hidden = p.dataset.rg !== cle;
  try { localStorage.setItem(RG_CLE, cle); } catch { /* navigation privée */ }
  if (focus) { const h = document.querySelector('.rg-page[data-rg="' + cle + '"] h3'); if (h) { h.tabIndex = -1; h.focus({ preventScroll: true }); } }
}
function rgEtat(cle, texte, etat) {
  const s = document.querySelector('.rg-item[data-rg="' + cle + '"] .rg-etat'); if (!s) return;
  if (s.textContent !== texte) s.textContent = texte;
  s.dataset.etat = etat || '';
}
(() => {
  const menu = $('.rg-menu'); if (!menu) return;
  for (const b of menu.querySelectorAll('.rg-item')) b.onclick = () => montrerReglage(b.dataset.rg, false);
  menu.onkeydown = (e) => {
    if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;
    const items = [...menu.querySelectorAll('.rg-item')], i = items.indexOf(document.activeElement); if (i < 0) return;
    e.preventDefault(); const n = items[(i + (e.key === 'ArrowDown' ? 1 : items.length - 1)) % items.length]; n.focus(); montrerReglage(n.dataset.rg, false);
  };
  // les renvois d'une section à l'autre (« Canal d'envoi », « Notifications »)
  document.addEventListener('click', (e) => { const l = e.target.closest && e.target.closest('[data-rg-aller]'); if (l) { montrerReglage(l.dataset.rgAller, true); } });
  let k = null; try { k = localStorage.getItem(RG_CLE); } catch { /* navigation privée */ }
  montrerReglage(k || 'notif', false);
})();
function dessinerNotifications(focus) {
  const corps = $('#ntCorps'); if (!corps || !notifReglage) return;
  const reg = notifReglage;
  corps.textContent = '';
  // (lot 149) l'aide est dans la page, le canal au-dessus (#ntCanal, dessinerCanal)
  // le mode
  // (lot 158, « à quoi servent les 3 boutons si on peut faire le test directement ? ») le mode, c'est l'envoi AUTOMATIQUE,
  // au fil des alertes ; les boutons d'essai plus bas, une photo des alertes en cours, une seule fois — la page le dit
  const fs = elt('fieldset', 'nt-mode'); fs.append(elt('legend', null, 'Envoi automatique, au fil des nouvelles alertes'));
  const modes = [['coupe', 'Coupé', 'rien ne part tout seul'], ['essai', 'Essai', 'tout seul, mais vers l’adresse et le Teams de test seulement'], ['actif', 'Actif', 'tout seul, vers Teams et les destinataires du relais']];
  for (const [v, t, d] of modes) {
    const l = elt('label', 'nt-m'), i = document.createElement('input'); i.type = 'radio'; i.name = 'ntMode'; i.value = v; i.checked = reg.mode === v;
    i.onchange = () => { if (i.checked) enregistrerNotifications(Object.assign({}, reg, { mode: v }), { mode: v }); };
    l.append(i, elt('b', null, t), elt('small', null, d)); fs.append(l);
  }
  // (lot 163) trois temps numérotés : 1 quand ça part, 2 ce qui part, 3 essayer
  const blocNt = (n, titre, sous) => { const s = elt('section', 'nt-bloc'); const h = elt('h4', 'nt-bloc-titre'); h.append(elt('span', 'nt-num', String(n)), elt('span', null, titre)); if (sous) h.append(elt('small', null, sous)); s.append(h); return s; };
  fs.querySelector('legend').className = 'nt-legende-cachee';   // (le titre du bloc le dit déjà)
  const b1 = blocNt(1, 'Quand ça part', 'l’envoi automatique, au fil des nouvelles alertes');
  const ph = elt('p', 'nt-phrase');
  ph.append('En ce moment : ', elt('b', null, { coupe: 'rien ne part tout seul.', essai: 'les alertes choisies partent, mais seulement vers l’adresse et le Teams de test.', actif: 'les alertes choisies partent vers Teams et les destinataires du relais.' }[reg.mode] || ''),
    reg.mode === 'coupe' ? ' Passez en Essai quelques jours pour recevoir les vraies alertes, vous seul, avant Actif.' : '');
  b1.append(fs, ph);
  // l'adresse de test
  const ad = elt('div', 'nt-adresse');
  const la = elt('label', null, 'Adresses'); la.htmlFor = 'ntAdresse';
  // (lot 158) plusieurs adresses, séparées par des virgules (10 au plus)
  const ia = document.createElement('input'); ia.type = 'email'; ia.multiple = true; ia.id = 'ntAdresse'; ia.placeholder = 'vous@exemple.fr, collègue@exemple.fr'; ia.value = reg.adresseEssai || ''; ia.autocomplete = 'email'; ia.maxLength = 1700;
  const adresses = (v) => v.split(/[,;\s]+/).filter(Boolean);
  const valide = (v) => { const l = adresses(v); return l.length > 0 && l.length <= 10 && l.every(a => /^[^@\s<>"(),;:]{1,64}@[A-Za-z0-9.-]{1,120}\.[A-Za-z]{2,24}$/.test(a)); };
  const garderAdresse = () => { const v = adresses(ia.value).join(', '); if (v === (reg.adresseEssai || '')) return true; if (v && !valide(v)) { $('#ntMsg').textContent = 'Adresse de test invalide (séparez-les par des virgules, 10 au plus).'; return false; } enregistrerNotifications(Object.assign({}, reg, { adresseEssai: v }), { adresse: true }); return true; };
  ia.onchange = garderAdresse;
  const be = elt('button', 'btn-secondaire', 'Envoyer un essai maintenant'); be.type = 'button'; be.id = 'ntEssai';
  be.onclick = async () => {
    const v = adresses(ia.value).join(', ');
    if (!valide(v)) { $('#ntMsg').textContent = 'Indiquez d’abord une adresse de test valide (plusieurs : séparées par des virgules).'; ia.focus(); return; }
    if (v !== (reg.adresseEssai || '')) await enregistrerNotifications(Object.assign({}, reg, { adresseEssai: v }), { essai: true });
    const avant = notifEssai ? notifEssai.le : '';
    const b1 = $('#ntEssai'); if (b1) b1.disabled = true;   // (le formulaire a pu être redessiné par l'enregistrement)
    const ok = await envoyerCommande({ type: 'notif-essai', adresse: v, par: compte.connecte ? compte.nom : operateurMemorise() });
    const m = $('#ntMsg'); if (m) m.textContent = ok ? 'Essai demandé : son résultat s’affiche ci-dessous dans les secondes qui viennent.' : 'L’essai n’a pas été transmis : serveur injoignable ou connexion refusée.';
    if (ok) await suivreEssai(avant);
    const b2 = $('#ntEssai'); if (b2) b2.disabled = false;
    const m2 = $('#ntMsg'); if (ok && m2 && notifEssai && notifEssai.le !== avant) m2.textContent = '';
  };
  ad.append(la, ia, be);
  const es = elt('p', 'nt-essai'); es.id = 'ntEssaiEtat'; es.setAttribute('aria-live', 'polite');
  // (lot 157) « faudrait pouvoir tester pour le Teams aussi comme pour l'adresse mail » : le canal Teams DE TEST. En mode
  // Essai, les alertes choisies y partent (et seulement là) ; « Publier un essai maintenant » y met les alertes en cours que
  // les choix retiennent. (lot 160) Ses webhooks en lignes nommées (listeWebhooks), plus de zone de texte.
  const at = elt('div', 'nt-teams-test');
  const tete = elt('div', 'nt-teams-tete');
  tete.append(elt('span', 'nt-teams-titre', 'Teams de test'));
  const bt2 = elt('button', 'btn-secondaire', 'Publier un essai maintenant'); bt2.type = 'button'; bt2.id = 'ntEssaiTeamsTest';
  if (canalRefuse) bt2.disabled = true;
  bt2.onclick = async () => {
    const l = (canalPublic && canalPublic.teams && canalPublic.teams.listeEssai) || [];
    if (!(Array.isArray(l) ? l.length : 1)) { const m = $('#ntMsg'); if (m) m.textContent = 'Ajoutez d’abord un webhook de test ci-dessous (Teams > Workflows > « Publier dans un canal lorsqu’une requête webhook est reçue »).'; const i = document.querySelector('.wh-bloc[data-essai="1"] .wh-in-nom'); if (i) i.focus(); return; }
    const avant = notifEssaiTeams ? notifEssaiTeams.le : '';
    bt2.disabled = true;
    const ok = await envoyerCommande({ type: 'teams-essai', cible: 'essai', par: compte.connecte ? compte.nom : operateurMemorise() });
    const m = $('#ntMsg'); if (m) m.textContent = ok ? 'Essai demandé : son résultat s’affiche ci-dessous dans les secondes qui viennent.' : 'L’essai n’a pas été transmis : serveur injoignable ou connexion refusée.';
    if (ok) await suivreEssai(avant, true);
    const b2 = $('#ntEssaiTeamsTest'); if (b2) b2.disabled = false;
    const m2 = $('#ntMsg'); if (ok && m2 && notifEssaiTeams && notifEssaiTeams.le !== avant) m2.textContent = '';
  };
  tete.append(bt2);
  at.append(tete, listeWebhooks(true));
  const est = elt('p', 'nt-essai'); est.id = 'ntEssaiTeamsTestEtat'; est.setAttribute('aria-live', 'polite');
  // (lot 163) bloc 3 : le courriel et Teams côte à côte
  const b3 = blocNt(3, 'Essayer', 'envoie une fois, tout de suite, les alertes en cours que vos choix retiennent — quel que soit le mode');
  const g3 = elt('div', 'nt-essais');
  const c1 = elt('div', 'nt-essai-col'); c1.append(elt('h5', 'nt-essai-titre', 'Courriel de test'), ad, es);
  const c2 = elt('div', 'nt-essai-col'); c2.append(at, est);
  g3.append(c1, c2);
  b3.append(g3, elt('p', 'nt-aide-champ nt-teams-aide', 'Plusieurs adresses : séparées par des virgules. Les webhooks de test : même flux que le vrai canal (Teams > Workflows), dans un canal de test ou une conversation à vous ; visibles des seuls comptes connectés.'));
  // les règles (lot 163 : bloc 2, en tableau)
  const nRg = reg.regles.length;
  const b2 = blocNt(2, 'Ce qui part', nRg + ' sorte' + (nRg > 1 ? 's' : '') + ' d’alertes · celles prises en charge, en silence ou en maintenance ne partent jamais');
  if (nRg) { const th = elt('div', 'nt-regles-tete'); th.setAttribute('aria-hidden', 'true'); th.append(elt('span', null, 'Sorte d’alerte'), elt('span', null, 'Gravité'), elt('span', null, 'Machines')); b2.append(th); }
  const ul = elt('ul', 'nt-regles');
  if (!reg.regles.length) ul.append(elt('li', 'nt-vide', 'Aucune : rien ne part, quel que soit le mode.'));
  reg.regles.forEach((r, i) => {
    const s = sorteNotif(r.cle), li = elt('li', 'nt-r'); li.dataset.cle = r.cle;
    li.append(elt('span', 'nt-nom', s ? s.nom : r.cle));
    const changer = (champ, val) => { const l = reg.regles.map(x => Object.assign({}, x)); l[i][champ] = val; enregistrerNotifications(Object.assign({}, reg, { regles: l }), { cle: r.cle, champ }); };
    const sg = document.createElement('select'); sg.className = 'nt-grav'; sg.dataset.champ = 'gravite'; sg.setAttribute('aria-label', 'Gravité pour « ' + (s ? s.nom : r.cle) + ' »');
    for (const [v, t] of [['critique', 'critiques seulement'], ['toutes', 'critiques et alertes']]) sg.append(new Option(t, v));
    sg.value = r.gravite === 'toutes' ? 'toutes' : 'critique'; sg.onchange = () => changer('gravite', sg.value);
    li.append(sg);
    if (!s || s.machine) {
      const sf = document.createElement('select'); sf.className = 'nt-fam'; sf.dataset.champ = 'famille'; sf.setAttribute('aria-label', 'Machines concernées par « ' + (s ? s.nom : r.cle) + ' »');
      sf.append(new Option('toutes les machines', ''));
      for (const f of FAMILLES) if (f.types && !['tous', 'disparus'].includes(f.cle)) sf.append(new Option(f.nom, f.cle));
      sf.value = r.famille || ''; sf.onchange = () => changer('famille', sf.value);
      li.append(sf);
    }
    else li.append(elt('span', 'nt-fam nt-fam-vide', '—'));   // (lot 163) la colonne reste alignée
    const bx = elt('button', 'nt-retirer', 'Retirer'); bx.type = 'button'; bx.dataset.champ = 'retirer'; bx.setAttribute('aria-label', 'Retirer « ' + (s ? s.nom : r.cle) + ' »');
    bx.onclick = () => { const l = reg.regles.filter((x, k) => k !== i); enregistrerNotifications(Object.assign({}, reg, { regles: l }), { apres: (reg.regles[i + 1] || reg.regles[i - 1] || {}).cle }); };
    li.append(bx); ul.append(li);
  });
  b2.append(ul);
  // ajouter
  const aj = elt('div', 'nt-ajout');
  const ls = elt('label', null, 'Ajouter'); ls.htmlFor = 'ntSorte';
  const ss = document.createElement('select'); ss.id = 'ntSorte'; ss.append(new Option('une sorte d’alerte…', ''));
  const groupes = {};
  for (const s of SORTES_NOTIF) { if (!groupes[s.groupe]) { groupes[s.groupe] = document.createElement('optgroup'); groupes[s.groupe].label = s.groupe; ss.append(groupes[s.groupe]); } groupes[s.groupe].append(new Option(s.nom, s.cle)); }
  const sgA = document.createElement('select'); sgA.id = 'ntGraviteAjout'; sgA.setAttribute('aria-label', 'Gravité de la sorte ajoutée');
  for (const [v, t] of [['critique', 'critiques seulement'], ['toutes', 'critiques et alertes']]) sgA.append(new Option(t, v));
  const ba = elt('button', 'btn-secondaire', 'Ajouter'); ba.type = 'button'; ba.id = 'ntAjouter';
  ba.onclick = () => {
    if (!ss.value) { ss.focus(); return; }
    // déjà là (toutes machines) : le serveur l'écarterait sans rien dire — on le dit, et on mène à sa gravité
    const deja = reg.regles.find(x => x.cle === ss.value && !x.famille);
    if (deja) {
      $('#ntMsg').textContent = '« ' + sorteNotif(ss.value).nom + ' » est déjà dans la liste : changez sa gravité ou ses machines ci-dessus.';
      const g = corps.querySelector('.nt-r[data-cle="' + CSS.escape(ss.value) + '"] .nt-grav'); if (g) g.focus();
      return;
    }
    enregistrerNotifications(Object.assign({}, reg, { regles: reg.regles.concat({ cle: ss.value, gravite: sgA.value, famille: '' }) }), { ajout: ss.value }); };
  aj.append(ls, ss, sgA, ba); b2.append(aj);
  corps.append(b1, b2, b3);
  const pied = elt('p', 'nt-pied');
  const m = elt('span', 'releve-msg'); m.id = 'ntMsg'; m.setAttribute('aria-live', 'polite');
  pied.append(m);
  if (reg.modifie && reg.modifie.le) pied.append(elt('span', 'nt-modifie', 'Modifié' + (reg.modifie.par ? ' par ' + reg.modifie.par : '') + horodateCourt(reg.modifie.le) + '.'));
  corps.append(pied);
  majEtatNotifications();
  if (!focus) return;
  let c = null;
  if (focus.mode) c = corps.querySelector('input[name="ntMode"][value="' + focus.mode + '"]');
  else if (focus.adresse || focus.essai) c = $('#ntAdresse');
  else if (focus.teamsTest) { c = $('#ntHookEssai'); if (focus.info) { const mi = $('#ntMsg'); if (mi) mi.textContent = focus.info; } }
  else if (focus.ajout) c = $('#ntSorte');
  else if (focus.cle) c = corps.querySelector('.nt-r[data-cle="' + CSS.escape(focus.cle) + '"] [data-champ="' + focus.champ + '"]');
  else if (focus.apres) c = corps.querySelector('.nt-r[data-cle="' + CSS.escape(focus.apres) + '"] .nt-retirer');
  (c || $('#ntSorte')).focus();
}

/* Heures de service d'une machine surveillée (05/11) : VATECH et CAISSE, des
   PC éteints chaque soir, ouvraient chacun une alerte critique par soir. Hors
   de ses heures, une machine éteinte n'ouvre rien ; pas allumée à l'heure, si.
   Phare propose les heures que montrent ses 14 derniers jours. */
const suggestionsHoraires = new Map();   // ip -> { t, s } (s : { debut, fin, nuits } ou null)
function suggererHoraires(m, quand) {
  const deja = suggestionsHoraires.get(m.ip);
  // (rendue après coup : la fiche se construit d'abord, la suggestion s'y ajoute)
  if (deja && Date.now() - deja.t < 600000) { if (deja.s) Promise.resolve().then(() => quand(deja.s)); return; }
  suggestionsHoraires.set(m.ip, { t: Date.now(), s: null });
  fetch('/api/incidents?jours=14&ip=' + encodeURIComponent(m.ip), { credentials: 'same-origin', cache: 'no-store' })
    .then(r => (r.ok ? r.json() : null))
    .then(j => {
      // les nuits éteintes : injoignable au moins 6 h, du soir au matin (le week-end compris)
      const nuits = ((j && j.incidents) || []).filter(i => i.type === 'injoignable' && i.fin && !i.debutEstime && !i.finEstimee)
        .map(i => ({ d: new Date(i.debut), f: new Date(i.fin) }))
        .filter(x => x.f - x.d >= 6 * 3600000 && x.d.getHours() >= 15 && x.f.getHours() < 13);
      let s = null;
      if (nuits.length >= 3) {
        const mn = (d) => d.getHours() * 60 + d.getMinutes();
        const hm = (v) => String(Math.floor(v / 60)).padStart(2, '0') + ':' + String(v % 60).padStart(2, '0');
        // rallumée au plus tard à…, éteinte au plus tôt à… : la proposition, à la
        // demi-heure, du côté sûr (pas d'alerte un matin ordinaire)
        const allumee = Math.max(...nuits.map(x => mn(x.f))), eteinte = Math.min(...nuits.map(x => mn(x.d)));
        const deb = Math.ceil(allumee / 30) * 30, fin = Math.floor(eteinte / 30) * 30;
        if (fin - deb >= 120) s = { debut: hm(deb), fin: hm(fin), nuits: nuits.length, allumee: hm(allumee), eteinte: hm(eteinte) };
      }
      suggestionsHoraires.set(m.ip, { t: Date.now(), s });
      if (s) quand(s);
    })
    .catch(() => { /* sans historique : pas de suggestion */ });
}
/* (lot 280, 17/12 : « la page web du serveur GED ne répond plus, tu peux check et en faire une alerte pop-up télé ») LA PAGE WEB
   de cette machine : Phare la demande chaque minute, comme un navigateur (la connexion seule ne suffit pas : ce matin-là, la GED
   acceptait la connexion puis la coupait sans rien rendre). Trois échecs de suite : une alerte critique, et la grande fenêtre de
   la télé (tele.js, genre « web »). L'adresse effacée, elle n'est plus surveillée. */
let pageWebEnregistree = null;   // { ip, t } : « Enregistré ✓ » sur le bouton, même si la fiche se redessine
function etatPageWeb(m) {
  const e = m.pageWebEtat;
  if (!m.pageWeb) return 'Une adresse (http:// ou https://) : Phare la demande chaque minute ; trois échecs de suite ouvrent une alerte critique, et une fenêtre sur la télé.';
  if (!e || e.url !== m.pageWeb) return 'Première lecture dans la minute.';
  const depuis = (iso) => horodateCourt(iso).replace(/^ à /, ' ');   // « depuis 09:31 », « depuis le 16/12 à 18:02 »
  if (e.ok === false) return '✗ Ne répond plus depuis' + depuis(e.depuis) + ' : ' + (e.cause || 'pas de réponse') + '.';
  if (e.ok === true && !e.echecs) return '✓ Répond' + (e.code ? ' (HTTP ' + e.code + ')' : '') + ' en ' + e.ms + ' ms' + (e.titre ? ' · « ' + e.titre + ' »' : '') + ' · lue' + horodateCourt(e.vu) + '.';
  return '⚠ ' + e.echecs + (e.echecs > 1 ? ' échecs de suite' : ' échec') + ' : ' + (e.cause || 'pas de réponse') + ' — l’alerte s’ouvre au troisième.';
}
function champPageWeb(m) {
  const l = elt('label', null, 'Page web'); l.setAttribute('for', 'sdPageWeb');
  const f = elt('form', 'sf-pageweb'); f.noValidate = true;
  f.setAttribute('aria-label', 'Page web surveillée de ' + (m.nom || m.ip));
  const ligne = elt('div', 'sf-ligne');
  const i = elt('input'); i.type = 'text'; i.inputMode = 'url'; i.id = 'sdPageWeb'; i.maxLength = 300; i.autocomplete = 'off'; i.spellcheck = false;
  i.value = m.pageWeb || ''; i.dataset.initial = m.pageWeb || '';
  i.placeholder = 'http://… — aucune page surveillée';
  i.setAttribute('aria-describedby', 'sdPageWebEtat');
  const ok = elt('button', 'btn-secondaire', m.pageWeb ? 'Enregistrer' : 'Surveiller'); ok.type = 'submit'; ok.id = 'sdPageWebOk';
  if (pageWebEnregistree && pageWebEnregistree.ip === m.ip && Date.now() - pageWebEnregistree.t < 1800) { ok.classList.add('fait'); ok.textContent = 'Enregistré ✓'; }
  ligne.append(i, ok);
  const err = elt('p', 'sd-sil-erreur'); err.id = 'sdPageWebErreur'; err.setAttribute('role', 'alert'); err.hidden = true;
  const e = m.pageWebEtat, aide = elt('p', 'sf-aide', etatPageWeb(m)); aide.id = 'sdPageWebEtat';
  if (m.pageWeb && e && e.url === m.pageWeb && e.ok === false) aide.dataset.niveau = 'critique';
  i.oninput = () => { err.hidden = true; };
  f.onsubmit = (ev) => {
    ev.preventDefault();
    const v = i.value.trim(), avant = m.pageWeb || '';
    if (v === avant) return;
    // (le serveur refait ces contrôles : Phare.ps1, commande « page-web »)
    if (v && (v.length > 300 || !/^https?:\/\/[^\s/?#@]+(?:[/?#]\S*)?$/i.test(v))) {
      err.hidden = false; err.textContent = 'Une adresse en http:// ou https:// est attendue, sans espace ni identifiant.'; i.focus(); return;
    }
    retoucher(m, Object.assign({ pageWeb: v }, v && !m.surveille ? { surveille: true, surveilleManuel: true } : {}));
    delete m.pageWebEtat;
    envoyerCommande({ type: 'page-web', ip: m.ip, url: v, par: compte.connecte ? compte.nom : operateurMemorise() })
      .then(reussi => {
        if (reussi) return;
        annulerRetouche(m.ip, 'pageWeb'); m.pageWeb = avant;
        if (!hoteCourant || hoteCourant.ip !== m.ip) return;
        empreintes['hoteDetail'] = null; rendreHoteDetail(m);
        const x = $('#sdPageWebErreur'); if (x) { x.hidden = false; x.textContent = 'Le réglage n’a pas été transmis : serveur injoignable ou connexion refusée.'; }
        const c = $('#sdPageWeb'); if (c) c.value = v;
      });
    pageWebEnregistree = { ip: m.ip, t: Date.now() };
    apresActionLocale(); redessinerFiche(m);
    setTimeout(() => { const b = document.getElementById('sdPageWebOk'); if (b && b.classList.contains('fait')) { b.classList.remove('fait'); b.textContent = m.pageWeb ? 'Enregistrer' : 'Surveiller'; } }, 1900);
    const r = $('#sdPageWebOk'); if (r) r.focus({ preventScroll: true });
  };
  f.append(ligne, err, aide);
  return [l, f];
}
const heureFr = (hm) => { const [h, mi] = String(hm || '').split(':'); return (+h) + ' h ' + mi; };
function champHoraires(m) {
  const l = document.createElement('label'); l.setAttribute('for', 'sdHDebut'); l.textContent = 'Horaires';
  const f = document.createElement('form'); f.className = 'sf-horaires'; f.noValidate = true;
  f.setAttribute('aria-label', 'Heures de service de ' + (m.nom || m.ip));
  const h = m.horaires || null;
  const heure = (id, v, lib) => {
    const i = document.createElement('input'); i.type = 'time'; i.id = id; i.required = true;
    i.value = v; i.dataset.initial = v; i.setAttribute('aria-label', lib); return i;
  };
  const deb = heure('sdHDebut', h ? h.debut : '08:00', 'Début du service');
  const fin = heure('sdHFin', h ? h.fin : '18:00', 'Fin du service');
  const jrs = document.createElement('select'); jrs.id = 'sdHJours'; jrs.setAttribute('aria-label', 'Jours de service');
  for (const [v, n] of [['1,2,3,4,5', 'du lundi au vendredi'], ['1,2,3,4,5,6', 'du lundi au samedi'], ['1,2,3,4,5,6,7', 'tous les jours']]) {
    const o = document.createElement('option'); o.value = v; o.textContent = n; jrs.append(o);
  }
  const jv = h ? (h.jours || []).join(',') : '1,2,3,4,5';
  if (![...jrs.options].some(o => o.value === jv)) { const o = document.createElement('option'); o.value = jv; o.textContent = (h.jours || []).map(j => JOURS_COURTS[j]).join(' '); jrs.append(o); }
  jrs.value = jv; jrs.dataset.initial = jv;
  const plage = document.createElement('div'); plage.className = 'sf-h-plage';
  const a = document.createElement('span'); a.textContent = 'à';
  plage.append(deb, a, fin, jrs);
  const boutons = document.createElement('div'); boutons.className = 'sf-h-boutons';
  const ok = document.createElement('button'); ok.type = 'submit'; ok.className = 'btn-secondaire'; ok.id = 'sdHOk';
  ok.textContent = h ? 'Enregistrer' : 'Surveiller seulement à ces heures';
  boutons.append(ok);
  const err = document.createElement('p'); err.className = 'sd-sil-erreur'; err.id = 'sdHErreur'; err.setAttribute('role', 'alert'); err.hidden = true;
  const par = () => (compte.connecte ? compte.nom : operateurMemorise());
  // l'ordre n'est pas parti : la fiche revient à son état et le dit
  const echec = () => {
    if (!hoteCourant || hoteCourant.ip !== m.ip) return;
    empreintes['hoteDetail'] = null; rendreHoteDetail(m);
    const x = $('#sdHErreur'); if (x) { x.hidden = false; x.textContent = 'Le réglage n’a pas été transmis : serveur injoignable ou connexion refusée.'; }
  };
  if (h) {
    const perm = document.createElement('button'); perm.type = 'button'; perm.className = 'lien-txt'; perm.id = 'sdHPerm';
    perm.textContent = 'Surveiller en permanence';
    perm.onclick = () => {
      const avant = m.horaires;
      retoucher(m, { horaires: undefined, horsService: undefined });
      envoyerCommande({ type: 'horaires', ip: m.ip, aucun: true, par: par() }).then(reussi => { if (!reussi) { annulerRetouche(m.ip, 'horaires', 'horsService'); m.horaires = avant; echec(); } });
      empreintes['hoteDetail'] = null; rendreHoteDetail(m); apresActionLocale();
    };
    boutons.append(perm);
  }
  f.onsubmit = (ev) => {
    ev.preventDefault();
    const v = { debut: deb.value, fin: fin.value, jours: jrs.value.split(',').map(Number) };
    if (!/^\d\d:\d\d$/.test(v.debut) || !/^\d\d:\d\d$/.test(v.fin) || v.debut === v.fin) {
      err.hidden = false; err.textContent = 'Indiquez une heure de début et une heure de fin différentes.'; deb.focus(); return;
    }
    const avant = m.horaires;
    retoucher(m, { horaires: v });
    envoyerCommande({ type: 'horaires', ip: m.ip, debut: v.debut, fin: v.fin, jours: v.jours, par: par() })
      .then(reussi => { if (!reussi) { annulerRetouche(m.ip, 'horaires'); if (avant) m.horaires = avant; else delete m.horaires; echec(); } });
    empreintes['hoteDetail'] = null; rendreHoteDetail(m); apresActionLocale();
    const r = $('#sdHOk'); if (r) r.focus({ preventScroll: true });
  };
  const aide = document.createElement('p'); aide.className = 'sf-aide sf-h-aide';
  aide.textContent = h
    ? (m.horsService ? 'Hors service en ce moment : éteinte comme prévu. ' : '') + 'Hors de ces heures, éteinte, elle n’ouvre pas d’alerte ; pas allumée à l’heure, si.'
    : 'Surveillée en permanence. Un poste qu’on éteint chaque soir peut ne l’être que pendant ses heures de service.';
  f.append(plage, boutons, err, aide);
  suggererHoraires(m, (s) => {
    if (!f.isConnected || f.querySelector('.sf-h-sugg') || (h && h.debut === s.debut && h.fin === s.fin)) return;
    const p = document.createElement('p'); p.className = 'sf-h-sugg';
    p.append(document.createTextNode('Sur 14 jours, éteinte ' + s.nuits + ' soirs : au plus tôt à ' + heureFr(s.eteinte)
      + ', rallumée au plus tard à ' + heureFr(s.allumee) + '. Proposé : '));
    const b = document.createElement('button'); b.type = 'button'; b.className = 'lien-txt';
    b.textContent = 'de ' + heureFr(s.debut) + ' à ' + heureFr(s.fin) + ', en semaine';
    b.title = 'Reprendre ces heures, puis enregistrer';
    b.onclick = () => { deb.value = s.debut; fin.value = s.fin; jrs.value = '1,2,3,4,5'; ok.focus(); };
    p.append(b);
    f.insertBefore(p, aide);
  });
  return [l, f];
}

/* Une fenêtre supprimée ici reste supprimée jusqu'à ce que le serveur suive :
   sinon la ligne revenait à la relecture suivante (06/11). */
const maintRetirees = new Map();   // id -> moment du geste
function rendreMaintenances(liste) {
  liste = liste || [];
  for (const [id, le] of maintRetirees) if (!liste.some(f => f.id === id) || Date.now() - le > 60000) maintRetirees.delete(id);
  if (maintRetirees.size) liste = liste.filter(f => !maintRetirees.has(f.id));
  if (!aChange('maintenances', liste.map(f => f.id + f.enCours))) return;
  $('#maintCompte').textContent = liste.length ? liste.length + (liste.length > 1 ? ' fenêtres' : ' fenêtre') : 'aucune';
  rgEtat('maint', liste.length ? liste.length + (liste.length > 1 ? ' fenêtres' : ' fenêtre') + (liste.some(f => f.enCours) ? ' · une en cours' : '') : 'Aucune', liste.some(f => f.enCours) ? 'alerte' : (liste.length ? 'ok' : 'off'));   // (lot 163)
  const box = $('#maintListe'); box.textContent = '';
  if (!liste.length) {
    const v = document.createElement('p'); v.className = 'maint-vide';
    v.textContent = 'Aucune fenêtre de maintenance pour l’instant : ajoutez-en une ci-dessous (redémarrages du dimanche, sauvegarde de nuit…).';
    box.append(v);
  }
  for (const f of liste) {
    const l = document.createElement('div'); l.className = 'maint-ligne';
    if (f.enCours) l.dataset.actif = '1';
    const n = document.createElement('strong'); n.textContent = f.nom;
    const q = document.createElement('span'); q.className = 'maint-quand';
    q.textContent = (f.jours || []).map(j => JOURS_COURTS[j]).join(' ') + ' · ' + f.debut + '–' + f.fin;
    const c = document.createElement('span'); c.className = 'maint-cibles'; c.textContent = (f.cibles || []).join(', ');
    const e = document.createElement('span'); e.className = 'maint-etat';
    e.textContent = f.enCours ? '⏸ en cours sur ' + f.enCours + ' machine' + (f.enCours > 1 ? 's' : '') : (f.par ? 'par ' + f.par : '');
    const s = document.createElement('button'); s.type = 'button'; s.className = 'btn-secondaire'; s.textContent = 'Supprimer';
    s.onclick = async () => {
      s.disabled = true;
      if (await envoyerCommande({ type: 'maintenance-supprimer', id: f.id })) { maintRetirees.set(f.id, Date.now()); l.remove(); empreintes['maintenances'] = null; }
      else s.disabled = false;
    };
    l.append(n, q, c, e, s); box.append(l);
  }
}
if ($('#maintForm')) {
  $('#maintForm').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const err = $('#maintErreur'); err.hidden = true;
    const nom = $('#maintNom').value.trim();
    const cibles = $('#maintCibles').value.split(/[,;\n]+/).map(x => x.trim()).filter(Boolean);
    const jours = [...$('#maintForm').querySelectorAll('.maint-jours input:checked')].map(x => +x.value);
    const debut = $('#maintDebut').value, fin = $('#maintFin').value;
    const motifCible = /^(\*|site:.{1,80}|\d{1,3}(\.\d{1,3}){3}(\/\d{1,2})?)$/;
    let pb = '';
    if (!nom) pb = 'Donnez un nom à la fenêtre.';
    else if (!cibles.length) pb = 'Indiquez au moins une cible.';
    else if (cibles.some(c => !motifCible.test(c))) pb = 'Cible illisible : « ' + cibles.find(c => !motifCible.test(c)) + ' ». Attendu : adresse, sous-réseau (10.10.1.0/24), site:Nom ou *.';
    else if (!jours.length) pb = 'Cochez au moins un jour.';
    else if (!debut || !fin || debut === fin) pb = 'Indiquez une heure de début et une heure de fin différentes.';
    if (pb) { err.hidden = false; err.textContent = pb; return; }
    if (await envoyerCommande({ type: 'maintenance-ajouter', nom, cibles, jours, debut, fin })) {
      $('#maintForm').reset();
      empreintes['maintenances'] = null;
      setTimeout(battement, 400);
    }
  });
}

/* Rend true seulement si le calage a vraiment eu lieu. Les appelants ne doivent
   marquer « fait » que dans ce cas : tant que la page est masquée, toutes les
   hauteurs valent 0, chaque carte est jugée « la plus courte » et atterrit dans
   la première colonne — la moitié droite de l'écran reste alors vide. */
function calerMur() {
  const mur = $('#mur'); if (!mur) return false;
  if (!mur.offsetParent && mur.offsetHeight === 0) return false;   // page encore masquée
  // la largeur du mur lui-même, menu latéral déduit : trois colonnes s'il y a la place
  const n = mur.clientWidth > 1050 ? 3 : (mur.clientWidth > 680 ? 2 : 1);
  const cartes = MUR_ORDRE.map(k => mur.querySelector(`[data-carte="${k}"]`)).filter(Boolean);
  if (!cartes.length) return false;
  const cols = [];
  mur.textContent = '';
  for (let i = 0; i < n; i++) { const d = document.createElement('div'); d.className = 'col'; cols.push(d); mur.append(d); }
  for (const c of cartes) {
    let min = 0;
    for (let i = 1; i < n; i++) if (cols[i].offsetHeight < cols[min].offsetHeight) min = i;
    cols[min].append(c);
  }
  return true;
}
/* équilibrage : dans une colonne plus courte, une liste défilante (.absorbe)
   montre davantage de lignes pour finir à la hauteur de la plus longue */
function equilibrerMur() {
  const mur = $('#mur'); if (!mur) return;
  const cols = [...mur.querySelectorAll(':scope > .col')];
  if (cols.length < 2) return;
  mur.querySelectorAll('.absorbe').forEach(el => { el.style.maxHeight = ''; });
  const hs = cols.map(c => c.offsetHeight);
  const max = Math.max(...hs);
  if (!max) return;
  cols.forEach((c, i) => {
    const ecart = max - hs[i];
    const ab = c.querySelector('.absorbe');
    if (ab && ecart > 4) ab.style.maxHeight = (ab.clientHeight + ecart) + 'px';
  });
}
let minuterieMur;
window.addEventListener('resize', () => { clearTimeout(minuterieMur); minuterieMur = setTimeout(() => { calerMur(); equilibrerMur(); }, 150); });

function rendre(etat) {
  if (etat.demarrage) return;
  retirerSitesOublies(etat);
  $('#chargement').hidden = true;
  $('#page').hidden = false;

  $('#orgNom').textContent = etat.organisation?.nom || 'Phare';
  document.title = 'Phare — ' + (etat.organisation?.sigle || 'supervision');
  rendreEtatGlobal(etat);

  $('#kSansMetriques').textContent = fmtNb(etat.machines?.sansMetriques);

  // Le panneau d'état dit en une phrase ce qu'il faut retenir, plutôt que de
  // laisser l'utilisateur recomposer le sens à partir de huit chiffres alignés.
  const cr = etat.compteurs?.critique || 0, al = etat.compteurs?.alerte || 0, acq = etat.compteurs?.acquittees || 0;
  // les machines surveillées seulement : le relevé compte aussi des adresses
  // que personne n'occupe (le pare-feu y répond à la place des absents)
  const injSurv = etat.machines?.surveillesInjoignables;
  const inj = injSurv ?? etat.machines?.injoignables ?? 0;
  const bilan = $('#kpiGlobal');
  if (bilan) bilan.dataset.etat = etat.global || 'inconnu';
  const res = $('#kGlobalResume');
  if (res) {
    const bouts = [];
    if (cr) bouts.push(cr + (cr > 1 ? ' alertes critiques' : ' alerte critique'));
    if (al) bouts.push(al + (al > 1 ? ' alertes' : ' alerte'));
    if (!cr && !al) bouts.push('aucune alerte en attente');
    if (inj) bouts.push(inj + (injSurv != null ? (inj > 1 ? ' machines surveillées injoignables' : ' machine surveillée injoignable')
                                               : (inj > 1 ? ' machines injoignables' : ' machine injoignable')));
    res.textContent = bouts.join(' · ') + '.';
  }
  const voir = $('#kGlobalVoir');
  if (voir) { voir.hidden = !(cr || al); voir.onclick = () => voirAlertesEnCours(); }
  const ligneAcq = $('#kAcquitteesLigne');
  if (ligneAcq) { ligneAcq.hidden = !acq; $('#kAcquittees').textContent = fmtNb(acq); }

  rendreEpingles(etat.epingles, etat.alertes);
  const revAvantMur = revisionDom;
  rendreSante(etat.controles || []);
  // Sans annuaire (conteneur Linux), la répartition par système est vide :
  // on bascule alors sur la répartition par catégorie, toujours connue.
  const parSysteme = etat.inventaire?.parc?.parSysteme || [];
  if (parSysteme.length) rendreParc(parSysteme, 'Parc par système');
  else rendreParc(etat.parCategorie || [], 'Parc par catégorie');
  rendreSites(etat.inventaire?.sites || [], etat.communesSites || {});
  rendreSitesOublies(etat.sitesOublies);
  rendreJournal(etat.evenements || []);
  rendreCycleVie(etat.cycleVie);
  rendreConformite(etat.conformite);
  rendreGlpiAbsents(etat.glpi);
  rendrePrevisions(etat.previsions);
  rendreCertificats(etat.certificats);
  rendreConsommables(etat.consommables);
  rendreVersionsSwitchs(etat.versionsSwitchs);
  rendreVoisinsInconnus(etat.voisinsInconnus);
  rendreMaintenances(etat.maintenances);
  const murRefait = (revisionDom !== revAvantMur);
  if (!$('#releveCidr').options.length) peuplerCidr();
  rendreReleve(etat.decouverte);
  rendreAlertes(etat.alertes);
  rendreRecurrents(etat.recurrents);
  rendreResumeMatin(etat.resumeMatin);
  rendreNotifications(etat.notifications);   // (lot 148)
  rendreConservation(etat.stockage, etat.conservation);   // (lot 151)
  rendreAcces(etat.acces);   // (lot 155)
  if (siteCourant && etat.decouverte && etat.decouverte.cidr === siteCourant.cidr) rendreSiteDetail(etat.decouverte);
  if (window.__siteAuto && !rendre.siteFait) { rendre.siteFait = true; const sc = window.__siteAuto; const st = (etat.inventaire && etat.inventaire.sites || []).find(s => s.cidr === sc) || { cidr: sc, nom: sc, type: 'site' }; ouvrirSite(st); }
  if (window.__machineAuto && !rendre.machFait) { rendre.machFait = true; const ipA = window.__machineAuto; chargerMachines().then(() => { const mm = machinesCache.find(x => x.ip === ipA); if (mm) ouvrirHote(mm); }); }
  if (window.__planAuto && !rendre.planFait) {
    rendre.planFait = true; const cd = window.__planAuto;
    const st = ((etat.inventaire && etat.inventaire.sites) || []).find(s => s.cidr === cd) || { cidr: cd, nom: cd, type: 'site' };
    ouvrirPlanSite(st);
  }

  majBoutonDecouverte(!!etat.decouvertePause);
  rafraichirDurees();
  const d = new Date(etat.genere);
  $('#piedGenere').textContent = 'Mis à jour à ' + d.toLocaleTimeString('fr-FR');
  // la version de Phare que sert le serveur (et non celle, peut-être plus ancienne, de la page)
  const vp = etat.phare, pv = $('#piedVersion');
  if (vp && pv && pv.dataset.v !== vp.numero) {
    pv.dataset.v = vp.numero;
    pv.textContent = 'Phare ' + vp.numero + ' · ' + dateFr(vp.date);
    pv.title = 'Version ' + vp.numero + ', mise en production le ' + new Date(vp.date + 'T12:00:00').toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' });
  }
  $('#badgeDemo').hidden = !etat.demo;
  if (etat.inventaire && etat.inventaire.disponible === false) {
    $('#piedErreur').hidden = false; $('#piedErreur').textContent = etat.inventaire.message || 'Annuaire injoignable';
  } else { $('#piedErreur').hidden = true; }

  // L'équilibrage lit puis écrit des hauteurs : le faire à chaque battement
  // provoquait un soubresaut de la page. On ne le refait que si une carte du
  // mur a réellement changé de contenu.
  if (!calerMur.fait && calerMur()) { calerMur.fait = true; equilibrerMur(); }
  else if (murRefait) { equilibrerMur(); }
  // les tendances ne bougent qu'à l'échelle de la minute : inutile de les
  // redessiner à chaque battement, on rafraîchit toutes les 2 minutes
  if (!$('#vueEnsemble').hidden && (!rendre.tendancesA || Date.now() - rendre.tendancesA > 120000)) {
    rendre.tendancesA = Date.now();
    rendreTendances(periodeParc);
    if (window.PhareConso) window.PhareConso.rendre(etat);   // (ADRIA, 23/12) la consommation du parc
  }

  dernierEtat = etat;
  if (!$('#vueCarte').hidden && window.dessinerCarte) window.dessinerCarte(etat);
  // anneau, chiffres clés et carte des sites de l'accueil (accueil.js)
  if (window.PhareAccueil) { try { window.PhareAccueil.rendre(etat); } catch (e) { console.error('Accueil :', e); } }
  // l'onglet Sécurité (securite.js) : ne redessine que s'il est ouvert
  if (window.PhareSecurite) { try { window.PhareSecurite.rendre(etat); } catch (e) { console.error('Sécurité :', e); } }
  // les services en ligne (services.js, 13/11) : le badge du menu toujours, la vue si elle est ouverte
  if (window.PhareServices) { try { window.PhareServices.rendre(etat); } catch (e) { console.error('Services en ligne :', e); } }
  // (lot 178) Réglages › Tâches planifiées (taches.js) : l'état du menu toujours, la page si elle est ouverte
  if (window.PhareTaches) { try { window.PhareTaches.rendre(etat); } catch (e) { console.error('Tâches planifiées :', e); } }
  if (window.PhareWifi) { try { window.PhareWifi.rendre(etat); } catch (e) { console.error('Wi-Fi :', e); } }
}

/* ---- boucle de rafraîchissement ---- */
let derniereVersion = -1;
async function battement() {
  // l'écran de connexion est ouvert : rien à lire tant qu'on n'est pas connecté
  if (ecranCnxOuvert) return;
  try {
    const r = await fetch('/api/etat', { cache: 'no-store' });
    if (r.status === 401) {
      // lecture réservée aux comptes autorisés : l'écran de connexion
      $('#chargement').hidden = true;
      const etaitConnecte = compte.connecte;
      await lireCompte();
      if (compte.lectureProtegee && !compte.lectureLibre) ouvrirEcranConnexion(etaitConnecte ? 'Votre session a pris fin : reconnectez-vous.' : '');
      else if ($('#dlgCnx').hidden) ouvrirConnexion('La consultation de Phare est réservée aux comptes autorisés.').then(ok => ok && battement());
      return;
    }
    let etat = retoucherEtat(await r.json());
    // au mur, l'actualité seule : les problèmes de fond (hors support,
    // certificat expiré de longue date) n'y paraissent pas (tele.js, 03/11)
    if (window.PhareTele && window.PhareTele.actif()) etat = window.PhareTele.pourLeMur(etat);
    const p = $('#pouls'); p.classList.remove('bat'); void p.offsetWidth; p.classList.add('bat');
    sansSauter(() => rendre(etat));
    // chargerMachines est asynchrone : la protection du défilement doit se
    // faire autour de la reconstruction elle-même, dans rendreMachines.
    if (!$('#vueMachines').hidden || !$('#vueAlertes').hidden || !$('#vuePlan').hidden || hoteCourant) {
      chargerMachines(etat.machinesVersion);
    }
  } catch (e) {
    $('#piedErreur').hidden = false; $('#piedErreur').textContent = 'Serveur injoignable';
  }
}
/* Tout est déclaré : on peut enfin honorer le « ?vue= » de l'URL sans risquer
   la zone morte temporelle (voir la lecture des paramètres en haut du fichier). */
if (window.__vueAuto) { try { basculerVue(window.__vueAuto); } catch (e) { console.error('Vue demandée impossible :', e); } }
/* (lot 119) « #machine/<ip> » dans l'adresse (F5 sur une fiche, lien copié) : la fiche se rouvre ; « ← » ramène aux machines */
{ const mF = /^#machine\/(.+)$/.exec(location.hash);
  if (mF) {
    const ipF = decodeURIComponent(mF[1]);
    if (/^\d{1,3}(\.\d{1,3}){3}$/.test(ipF)) {
      try { history.replaceState(null, '', location.pathname + location.search); history.pushState({ fiche: ipF }, '', '#machine/' + encodeURIComponent(ipF)); } catch (e) { /* tant pis */ }
      ficheRetourVers = window.__vueAuto || 'machines';
      ouvrirMachineIp(ipF, { sansHistorique: true }).catch(() => { /* machine inconnue : on reste où l'on est */ });
    }
  } }

/* Cadence : rapide pendant un relevé, pour que la jauge avance visiblement ;
   calme le reste du temps — le collecteur ne publie un nouvel état que toutes
   les 10 s, interroger plus souvent ne rapportait rien. */
lireCompte().finally(() => {
  // lecture protégée et pas de session : la page d'entrée tout de suite, sans
  // attendre le refus du premier état
  if (compte.authActive && compte.lectureProtegee && !compte.connecte && !compte.lectureLibre) { ouvrirEcranConnexion(); return; }
  // le mini PC de la télé (lecture libre) n'affiche QUE le mode télé (02/11)
  if (compte.lectureLibre && window.PhareTele && window.PhareTele.kiosque) window.PhareTele.kiosque();
  battement();
});
let cadenceActuelle = 0;
function reglerCadence() {
  // (au mur, pas de jauge de relevé à faire avancer : cinq secondes suffisent)
  const tele = !!(window.PhareTele && window.PhareTele.actif());
  const vise = (!tele && dernierEtat && dernierEtat.decouverte && dernierEtat.decouverte.enCours) ? 1500 : 5000;
  if (vise === cadenceActuelle) return;
  cadenceActuelle = vise;
  clearInterval(reglerCadence.minuterie);
  reglerCadence.minuterie = setInterval(() => { battement(); reglerCadence(); }, vise);
}
reglerCadence();
