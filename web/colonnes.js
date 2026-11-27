/* colonnes.js — les colonnes du tableau Machines (lot 95, 17/11/2026).
   Sa demande : « redimensionner les colonnes comme on veut, retirer et ajouter des colonnes à la volée ».

   Ce que ce fichier tient :
   - la MÉMOIRE (localStorage, ce poste) : pour chaque liste (Serveurs, Switchs, une liste de sécurité…), les colonnes choisies et
     leur ordre ; pour chaque colonne, la largeur posée. Une liste qu'on n'a jamais touchée garde les colonnes que Phare lui choisit
     (elles peuvent donc évoluer) ; revenir aux colonnes d'origine efface le choix ;
   - la fenêtre « Colonnes » (bouton de la barre) : les colonnes affichées (monter, descendre, retirer) et celles qu'on peut ajouter,
     par groupes, avec une recherche ;
   - le menu d'un en-tête (clic droit, ou la touche Menu) : masquer, déplacer, ajuster la largeur ;
   - la poignée au bord droit de chaque en-tête : glisser pour redimensionner, double-clic pour ajuster au contenu ;
     Maj + flèches sur un en-tête : ±16 px (Ctrl : ±64).
   Le dessin des lignes et des largeurs reste à app.js (rendreMachines, appliquerLargeursMachines, mesurerColonneMachines) : ici, on
   décide et on retient. « État » est toujours la première colonne et « Nom » ne se retire pas (« Adresse » non plus dans la liste
   des routeurs : elle porte leurs VLAN). Si ce fichier manque, le tableau garde ses colonnes d'origine. */
(function () {
  'use strict';
  const CLE = 'phare.colonnes.machines';
  const MIN = 56, MAX = 900;

  function lire() {
    try {
      const o = JSON.parse(localStorage.getItem(CLE) || 'null');
      if (o && o.v === 1 && o.vues && typeof o.vues === 'object' && o.larg && typeof o.larg === 'object') return o;
    } catch (e) { /* stockage indisponible (navigation privée) : les colonnes d'origine */ }
    return { v: 1, vues: {}, larg: {} };
  }
  let stock = lire();
  function ecrire() { try { localStorage.setItem(CLE, JSON.stringify(stock)); } catch (e) { /* tant pis : le choix vit le temps de la page */ } }

  let ctx = null;            // ce que rendreMachines a résolu en dernier : { vue, cles, defaut, verrous, libelle, perso }
  let menu = null, menuOrigine = '';
  let sigPanneau = '', filtreAjout = '', montrerTout = false;

  const $ = (id) => document.getElementById(id);
  const el = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; };
  const bouton = (txt, cls, fn) => { const b = el('button', cls, txt); b.type = 'button'; if (fn) b.onclick = fn; return b; };
  const connue = (k) => typeof COLONNES_M !== 'undefined' && !!COLONNES_M[k];
  const titre = (k) => (typeof titreColonneM === 'function' ? titreColonneM(k) : k);
  const desc = (k) => (typeof COLONNES_M !== 'undefined' && COLONNES_M[k] && COLONNES_M[k].d) || '';
  const appliquer = () => { if (typeof appliquerLargeursMachines === 'function') appliquerLargeursMachines(); };
  const redessiner = () => { if (typeof rendreMachines === 'function') rendreMachines(); };

  /* ------------------------------------------------------------------ le choix des colonnes */
  // Résout les colonnes d'une liste : le choix retenu pour elle, sinon celles d'origine. « État » en tête, les verrouillées présentes.
  function resoudre(vue, defaut, verrous, libelle) {
    const voulues = stock.vues[vue];
    let cles = Array.isArray(voulues) ? voulues.filter((k, i, a) => typeof k === 'string' && connue(k) && a.indexOf(k) === i) : [];
    if (!cles.length) cles = defaut.slice();
    cles = ['etat'].concat(cles.filter(k => k !== 'etat'));
    for (const v of verrous) if (!cles.includes(v)) cles.splice(Math.min(1, cles.length), 0, v);
    const perso = !(cles.length === defaut.length && cles.every((k, i) => k === defaut[i]));
    ctx = { vue, cles, defaut: defaut.slice(), verrous: verrous.slice(), libelle: libelle || '', perso };
    majBouton();
    if (panneauOuvert() && sigPanneau !== vue + '|' + cles.join(',')) construirePanneau();
    return { cles: cles.slice(), perso };
  }
  function poser(cles) {
    if (!ctx) return;
    const c = ['etat'].concat(cles.filter(k => k !== 'etat'));
    const egal = c.length === ctx.defaut.length && c.every((k, i) => k === ctx.defaut[i]);
    if (egal) delete stock.vues[ctx.vue]; else stock.vues[ctx.vue] = c;
    ecrire(); redessiner();
  }
  const verrouillee = (k) => k === 'etat' || (ctx && ctx.verrous.includes(k));
  function masquer(k) { if (ctx && !verrouillee(k)) poser(ctx.cles.filter(x => x !== k)); }
  function ajouter(k) {
    if (!ctx || ctx.cles.includes(k) || !connue(k)) return;
    const c = ctx.cles.slice(), i = c.indexOf('vu');
    if (i >= 0 && i === c.length - 1) c.splice(i, 0, k); else c.push(k);   // avant « Vu » quand il ferme la ligne
    poser(c);
  }
  function deplacer(k, d) {
    if (!ctx) return;
    const c = ctx.cles.slice(), i = c.indexOf(k), j = i + d;
    if (i < 1 || j < 1 || j >= c.length) return;   // « État » (rang 0) ne bouge pas, et rien ne passe devant lui
    const t = c[i]; c[i] = c[j]; c[j] = t; poser(c);
  }
  function reinitialiser() { if (ctx) { delete stock.vues[ctx.vue]; ecrire(); redessiner(); } }
  function largeursOrigine() { stock.larg = {}; ecrire(); appliquer(); majBouton(); }

  /* ------------------------------------------------------------------ les largeurs */
  function largeur(k) { const w = stock.larg[k]; return (typeof w === 'number' && w >= MIN && w <= MAX) ? w : null; }
  function poserLargeur(k, w, persister) {
    stock.larg[k] = Math.max(MIN, Math.min(MAX, Math.round(w)));
    if (persister !== false) { ecrire(); majBouton(); }
    appliquer();
  }
  function oublierLargeur(k) { delete stock.larg[k]; ecrire(); majBouton(); appliquer(); }
  function ajusterAuContenu(k) {
    const w = typeof mesurerColonneMachines === 'function' ? mesurerColonneMachines(k) : null;
    if (w) poserLargeur(k, w);
  }
  // glisser la poignée : la largeur suit le pointeur, mémorisée au relâchement (les écouteurs sont sur la fenêtre : le pointeur
  // peut quitter l'en-tête, et un redessin du tableau en cours de geste ne l'interrompt pas)
  function demarrerRedim(e, g) {
    if (e.button > 0) return;
    const th = g.closest('th'), k = th && th.dataset.cle; if (!k) return;
    e.preventDefault();
    const x0 = e.clientX, w0 = th.getBoundingClientRect().width;
    g.classList.add('actif'); document.body.classList.add('m-redim');
    const bouge = (ev) => poserLargeur(k, w0 + ev.clientX - x0, false);
    const fin = () => {
      window.removeEventListener('pointermove', bouge); window.removeEventListener('pointerup', fin); window.removeEventListener('pointercancel', fin);
      g.classList.remove('actif'); document.body.classList.remove('m-redim'); ecrire(); majBouton();
    };
    window.addEventListener('pointermove', bouge); window.addEventListener('pointerup', fin); window.addEventListener('pointercancel', fin);
  }
  function toucheEntete(e) {
    const b = e.target.closest && e.target.closest('.th-tri'); if (!b) return;
    if (e.shiftKey && !e.altKey && (e.key === 'ArrowLeft' || e.key === 'ArrowRight')) {
      const k = b.dataset.cle, th = b.closest('th'); if (!k || k === 'etat') return;
      e.preventDefault();
      poserLargeur(k, th.getBoundingClientRect().width + (e.ctrlKey || e.metaKey ? 64 : 16) * (e.key === 'ArrowRight' ? 1 : -1));
    }
  }

  /* ------------------------------------------------------------------ le bouton de la barre */
  function majBouton() {
    const b = $('mColonnes'); if (!b || !ctx) return;
    const n = $('mColonnesN'); if (n) n.textContent = String(ctx.cles.length);
    const perso = ctx.perso || ctx.cles.some(k => largeur(k) != null);
    if (perso) b.dataset.perso = '1'; else delete b.dataset.perso;
    b.title = 'Choisir, ordonner et dimensionner les colonnes de « ' + ctx.libelle + ' »' + (perso ? ' — personnalisé' : '');
  }

  /* ------------------------------------------------------------------ la fenêtre « Colonnes » */
  const panneauOuvert = () => { const p = $('mColPanel'); return !!p && !p.hidden; };
  function ouvrirPanneau(focus) {
    const p = $('mColPanel'), b = $('mColonnes'); if (!p || !ctx) return;
    fermerMenu(false);
    construirePanneau();
    p.hidden = false; if (b) b.setAttribute('aria-expanded', 'true');
    // la fenêtre s'ouvre vers la gauche du bouton ; si elle sortait de l'écran, vers la droite
    // (page étroite : la feuille de style l'accroche au bas de l'écran, rien à calculer)
    if (getComputedStyle(p).position === 'absolute') {
      p.style.right = '0px'; p.style.left = 'auto';
      if (p.getBoundingClientRect().left < 8) { p.style.left = '0px'; p.style.right = 'auto'; }
    } else { p.style.right = ''; p.style.left = ''; }
    if (focus) p.focus({ preventScroll: true });
  }
  function fermerPanneau(rendreFocus) {
    const p = $('mColPanel'), b = $('mColonnes'); if (!p) return;
    p.hidden = true; if (b) { b.setAttribute('aria-expanded', 'false'); if (rendreFocus) b.focus(); }
  }
  function filtrerAjouts(p) {
    const q = filtreAjout.trim().toLowerCase();
    let visibles = 0;
    for (const li of p.querySelectorAll('.mcp-ajout-ligne')) { const ok = !q || li.dataset.txt.includes(q); li.hidden = !ok; if (ok) visibles++; }
    for (const g of p.querySelectorAll('.mcp-grp')) g.hidden = !g.querySelector('.mcp-ajout-ligne:not([hidden])');
    const v = p.querySelector('.mcp-vide'); if (v) v.hidden = visibles > 0;
  }
  function construirePanneau() {
    const p = $('mColPanel'); if (!p || !ctx) return;
    sigPanneau = ctx.vue + '|' + ctx.cles.join(',');
    const actif = document.activeElement;
    const ref = (actif && p.contains(actif) && actif.dataset) ? (actif.dataset.ref || '') : '';
    const defile = p.scrollTop;
    p.textContent = '';
    const act = (glyphe, quoi, k, libelle, inactif, fn) => {
      const b = bouton(glyphe, 'mcp-act', fn); b.dataset.ref = quoi + ':' + k;
      b.setAttribute('aria-label', libelle); b.title = libelle; b.disabled = !!inactif; return b;
    };
    // l'en-tête : le titre, la liste concernée, le retour aux colonnes d'origine
    const tete = el('div', 'mcp-tete');
    tete.append(el('strong', 'mcp-titre', 'Colonnes'), el('span', 'mcp-vue', ctx.libelle));
    const raz = bouton('Rétablir', 'mcp-lien', reinitialiser);
    raz.title = 'Revenir aux colonnes d’origine de cette liste'; raz.dataset.ref = 'raz:'; raz.disabled = !ctx.perso;
    tete.append(raz);
    p.append(tete, el('p', 'mcp-aide', 'Glissez le bord d’un en-tête pour changer sa largeur (double-clic : ajuster au contenu ; Maj + flèches, au clavier). Clic droit sur un en-tête : masquer, déplacer.'));
    // les colonnes affichées, dans l'ordre
    p.append(el('h4', 'mcp-sous', 'Affichées (' + ctx.cles.length + ')'));
    const ul = el('ul', 'mcp-liste'); ul.setAttribute('aria-label', 'Colonnes affichées');
    ctx.cles.forEach((k, i) => {
      const li = el('li', 'mcp-ligne'), n = el('span', 'mcp-nom', titre(k));
      n.title = desc(k); li.append(n);
      const a = el('span', 'mcp-actions');
      if (k === 'etat') a.append(el('span', 'mcp-fixe', 'toujours en tête'));
      else {
        a.append(act('↑', 'monter', k, 'Monter « ' + titre(k) + ' »', i <= 1, () => deplacer(k, -1)),
          act('↓', 'descendre', k, 'Descendre « ' + titre(k) + ' »', i >= ctx.cles.length - 1, () => deplacer(k, 1)));
        if (verrouillee(k)) a.append(el('span', 'mcp-fixe', 'fixe'));
        else a.append(act('✕', 'retirer', k, 'Retirer « ' + titre(k) + ' »', false, () => masquer(k)));
      }
      li.append(a); ul.append(li);
    });
    p.append(ul);
    // celles qu'on peut ajouter, par groupes
    p.append(el('h4', 'mcp-sous', 'Ajouter une colonne'));
    const cherche = el('input', 'mcp-cherche'); cherche.type = 'search'; cherche.placeholder = 'Chercher : mémoire, MAC, série, PoE…';
    cherche.value = filtreAjout; cherche.dataset.ref = 'cherche:'; cherche.setAttribute('aria-label', 'Chercher une colonne à ajouter');
    cherche.oninput = () => { filtreAjout = cherche.value; filtrerAjouts(p); };
    p.append(cherche);
    const groupes = (typeof GROUPES_COLONNES_M !== 'undefined' ? GROUPES_COLONNES_M : []);
    // (lot 101) seulement les colonnes qui ont un sens pour cette liste ; « Les montrer » pour le reste
    const pertinente = (k) => (typeof colonnePertinente === 'function' ? colonnePertinente(k, ctx.vue) : true);
    let nbAjout = 0, nbHors = 0;
    for (const g of groupes) {
      const toutes = Object.keys(COLONNES_M).filter(k => COLONNES_M[k].g === g && !ctx.cles.includes(k));
      const ks = montrerTout ? toutes : toutes.filter(pertinente);
      nbHors += toutes.length - ks.length;
      if (!ks.length) continue;
      const bloc = el('div', 'mcp-grp'); bloc.append(el('h5', 'mcp-groupe', g));
      const l = el('ul', 'mcp-liste');
      for (const k of ks) {
        nbAjout++;
        const li = el('li', 'mcp-ajout-ligne'); li.dataset.txt = (titre(k) + ' ' + desc(k) + ' ' + k).toLowerCase();
        const b = bouton('', 'mcp-ajout', () => ajouter(k)); b.dataset.ref = 'ajout:' + k;
        b.setAttribute('aria-label', 'Ajouter « ' + titre(k) + ' »' + (desc(k) ? ' — ' + desc(k) : ''));
        b.append(el('span', 'mcp-plus', '+'), el('span', 'mcp-nom', titre(k)), el('span', 'mcp-desc', desc(k)));
        li.append(b); l.append(li);
      }
      bloc.append(l); p.append(bloc);
    }
    const vide = el('p', 'mcp-vide', nbAjout ? 'Aucune colonne ne correspond.' : (nbHors ? 'Toutes les colonnes de cette liste sont affichées.' : 'Toutes les colonnes sont affichées.')); vide.hidden = true; p.append(vide);
    if (!nbAjout) vide.hidden = false;
    // les colonnes sans rapport avec cette liste : cachées d'office, montrées à la demande (et de nouveau cachées à la demande)
    if (nbHors || montrerTout) {
      const hors = el('p', 'mcp-hors');
      const lien = bouton(montrerTout ? 'Ne montrer que les colonnes de cette liste' : 'Les montrer', 'mcp-lien', () => { montrerTout = !montrerTout; construirePanneau(); });
      lien.dataset.ref = 'hors:';
      lien.title = montrerTout ? 'Revenir aux colonnes qui ont un sens pour cette liste' : 'Afficher aussi les colonnes qui ne concernent pas cette liste (la mémoire d’un switch…)';
      hors.append(el('span', null, montrerTout ? 'Toutes les colonnes sont proposées. ' : nbHors + (nbHors > 1 ? ' autres colonnes ne concernent' : ' autre colonne ne concerne') + ' pas cette liste. '), lien);
      p.append(hors);
    }
    // le pied
    const pied = el('div', 'mcp-pied');
    const lo = bouton('Largeurs d’origine', 'mcp-lien', largeursOrigine); lo.dataset.ref = 'larg:'; lo.title = 'Effacer toutes les largeurs posées (toutes les listes)';
    pied.append(lo, bouton('Fermer', 'mcp-fermer', () => fermerPanneau(true)));
    p.append(pied);
    filtrerAjouts(p);
    // le focus et le défilement restent où l'on était (retirer une ligne ne renvoie pas en haut)
    p.scrollTop = defile;
    if (ref) {
      let c = p.querySelector('[data-ref="' + ref + '"]:not(:disabled)');
      if (!c) { const k = ref.slice(ref.indexOf(':') + 1); if (k) c = p.querySelector('[data-ref$=":' + k + '"]:not(:disabled)'); }
      if (c) { c.focus({ preventScroll: true }); if (c.setSelectionRange && c.value) c.setSelectionRange(c.value.length, c.value.length); }
      else p.focus({ preventScroll: true });
    }
  }

  /* ------------------------------------------------------------------ le menu d'un en-tête */
  function fermerMenu(rendreFocus) {
    if (!menu) return;
    menu.remove(); menu = null;
    if (rendreFocus && menuOrigine) {
      const b = document.querySelector('#mEntete th[data-cle="' + menuOrigine + '"] .th-tri');
      if (b) b.focus();
    }
  }
  function menuEntete(th, e) {
    fermerMenu(false); if (!ctx) return;
    const k = th.dataset.cle, i = ctx.cles.indexOf(k); if (i < 0) return;
    menuOrigine = k;
    menu = el('div', 'm-colmenu'); menu.setAttribute('role', 'menu'); menu.setAttribute('aria-label', 'Colonne « ' + titre(k) + ' »');
    const item = (txt, fn, inactif) => {
      const b = bouton(txt, 'mcm-item'); b.setAttribute('role', 'menuitem'); b.disabled = !!inactif;
      if (!inactif) b.onclick = () => { fermerMenu(false); fn(); };
      menu.append(b); return b;
    };
    const sep = () => menu.append(el('div', 'mcm-sep'));
    item('Masquer « ' + titre(k) + ' »', () => masquer(k), verrouillee(k));
    item('Déplacer à gauche', () => deplacer(k, -1), k === 'etat' || i <= 1);
    item('Déplacer à droite', () => deplacer(k, 1), k === 'etat' || i >= ctx.cles.length - 1);
    sep();
    item('Ajuster la largeur au contenu', () => ajusterAuContenu(k), k === 'etat');
    item('Largeur d’origine', () => oublierLargeur(k), k === 'etat' || largeur(k) == null);
    sep();
    item('Choisir les colonnes…', () => ouvrirPanneau(true));
    menu.onkeydown = (ev) => {
      const lst = [...menu.querySelectorAll('.mcm-item:not(:disabled)')], j = lst.indexOf(document.activeElement);
      if (!lst.length) return;
      if (ev.key === 'ArrowDown') { ev.preventDefault(); lst[(j + 1) % lst.length].focus(); }
      else if (ev.key === 'ArrowUp') { ev.preventDefault(); lst[(j - 1 + lst.length) % lst.length].focus(); }
      else if (ev.key === 'Home') { ev.preventDefault(); lst[0].focus(); }
      else if (ev.key === 'End') { ev.preventDefault(); lst[lst.length - 1].focus(); }
      else if (ev.key === 'Tab') fermerMenu(false);
    };
    let x = e.clientX, y = e.clientY;
    if (!x && !y) { const r = th.getBoundingClientRect(); x = r.left + 12; y = r.bottom; }   // ouvert au clavier : sous l'en-tête
    document.body.append(menu);
    const r = menu.getBoundingClientRect();
    menu.style.left = Math.max(8, Math.min(x, innerWidth - r.width - 8)) + 'px';
    menu.style.top = Math.max(8, Math.min(y, innerHeight - r.height - 8)) + 'px';
    const premier = menu.querySelector('.mcm-item:not(:disabled)'); if (premier) premier.focus();
  }

  /* ------------------------------------------------------------------ mise en route */
  function init() {
    const ent = $('mEntete'); if (!ent) return;
    ent.addEventListener('pointerdown', (e) => { const g = e.target.closest && e.target.closest('.th-grip'); if (g) demarrerRedim(e, g); });
    ent.addEventListener('dblclick', (e) => {
      const g = e.target.closest && e.target.closest('.th-grip'); if (!g) return;
      e.preventDefault(); const th = g.closest('th'); if (th && th.dataset.cle) ajusterAuContenu(th.dataset.cle);
    });
    ent.addEventListener('contextmenu', (e) => {
      const th = e.target.closest && e.target.closest('th[data-cle]'); if (!th) return;
      e.preventDefault(); menuEntete(th, e);
    });
    ent.addEventListener('keydown', toucheEntete);
    const b = $('mColonnes');
    if (b) b.addEventListener('click', () => { if (panneauOuvert()) fermerPanneau(false); else ouvrirPanneau(true); });
    // un clic ailleurs ferme le menu et la fenêtre ; Échap aussi (et lui seul : le reste de la page ne le voit pas)
    document.addEventListener('pointerdown', (e) => {
      if (menu && !e.target.closest('.m-colmenu')) fermerMenu(false);
      if (panneauOuvert() && !e.target.closest('.m-colwrap')) fermerPanneau(false);
    }, true);
    document.addEventListener('keydown', (e) => {
      if (e.key !== 'Escape') return;
      if (menu) { e.stopPropagation(); fermerMenu(true); }
      else if (panneauOuvert()) { e.stopPropagation(); fermerPanneau(true); }
    }, true);
    window.addEventListener('resize', () => fermerMenu(false));
    // l'ombre sous les colonnes figées, seulement quand le tableau a défilé de côté
    const env = document.querySelector('#vueMachines .tableau-enveloppe');
    if (env) env.addEventListener('scroll', () => { env.classList.toggle('m-defile-x', env.scrollLeft > 2); fermerMenu(false); }, { passive: true });
    // un tableau déjà dessiné avant ce fichier : on le redessine avec les colonnes retenues
    const v = $('vueMachines'); if (v && !v.hidden) redessiner();
  }

  window.ColonnesM = {
    resoudre, largeur, poserLargeur, oublierLargeur, ajusterAuContenu, masquer, ajouter, deplacer, reinitialiser,
    ouvrirPanneau, fermerPanneau, etat: () => (ctx ? { vue: ctx.vue, cles: ctx.cles.slice(), perso: ctx.perso } : null),
    memoire: () => JSON.parse(JSON.stringify(stock)), oublier: () => { stock = { v: 1, vues: {}, larg: {} }; ecrire(); }
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
