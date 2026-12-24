/* (ADRIA, 23/12/2026) LA CONSOMMATION ÉLECTRIQUE DU PARC — « j'aimerais un graphique sur la vue d'ensemble de la conso de mon parc ».
   Un point toutes les 5 minutes (Add-PointConso, _conso.csv) : 5 PC allumés · 6 serveurs comptés · 11 onduleurs (W) · 40 réseau (W) ·
   44 imprimantes et divers (W) · 46 serveurs (W) · 47 PC (W) · 48 total (W). Le détail du moment vient de l'état (consoDetail).
   Les onduleurs sont dits à part, jamais ajoutés : ils alimentent une partie de ces appareils, on ne sait pas lesquels.
   Se sert d'app.js : lireHistorique, courbeFiche, energieDe, selecteurPeriode, elt. */
(() => {
  const CLE = 'phare.conso.periode', PER = ['jour', 'semaine', 'mois', 'an'];
  let periode = 'jour', demande = 0, lu = 0, prix = 0, regle = null, saisie = false, long = [], longA = 0, detail = null;
  try { const p = localStorage.getItem(CLE); if (PER.includes(p)) periode = p; } catch { /* navigation privée */ }
  const nb = (v, d = 0) => v.toLocaleString('fr-FR', { maximumFractionDigits: d }), pl = (n, mot) => nb(n) + ' ' + mot + (n > 1 ? 's' : '');
  const kwh = (v) => nb(v, v < 100 ? 1 : 0) + ' kWh';
  const euros = (v) => v.toLocaleString('fr-FR', { style: 'currency', currency: 'EUR', maximumFractionDigits: v < 100 ? 2 : 0, minimumFractionDigits: v < 100 ? 2 : 0 });
  const colonne = (pts, c) => pts.filter(p => p[c] !== '' && p[c] != null && !isNaN(+p[c])).map(p => [+p[0], +p[c]]);
  /* (« une estimation du coût en € en direct, avec l'estimation sur les 30 jours, 1 an ») LA PUISSANCE MOYENNE d'une semaine type, d'après
     les semaines ENTIÈRES mesurées (max au plus) : nuits et week-ends compris. Avant 7 jours de mesures, provisoire : tout sauf les PC
     comme mesuré, les PC à leur pointe 10 h par jour, 5 jours sur 7 (le reste du temps : leur minimum, une fois une nuit mesurée). */
  const SEM = 604800;
  /* (« le mieux c'est de pouvoir régler le prix qu'on paie dans l'interface ») LE PRIX DU kWh : dit, et réglé d'un clic par un compte
     connecté (commande prix-kwh, gardé dans donnees/prix-kwh.json) ; le même pour tout le monde. */
  const direPrix = (v) => v.toLocaleString('fr-FR', { style: 'currency', currency: 'EUR', minimumFractionDigits: 2, maximumFractionDigits: 5 });
  function lirePrix(texte) {   // « 0,1534 » ou « 0.1534 € » ; rend { prix } ou { erreur }
    const t = String(texte).replace(/[\s\u00a0€]/g, '').replace(',', '.'), v = /^\d*\.?\d+$/.test(t) ? +t : NaN;
    if (isNaN(v)) return { erreur: 'Écrivez un nombre, par exemple 0,1534.' };
    if (v > 2 && v <= 200) return { erreur: 'Le prix est attendu en euros : ' + (v / 100).toLocaleString('fr-FR', { maximumFractionDigits: 5 }) + ' plutôt que ' + v.toLocaleString('fr-FR', { maximumFractionDigits: 5 }) + ' ?' };
    if (v < .01 || v > 2) return { erreur: 'Le prix doit être compris entre 0,01 et 2 € le kWh.' };
    return { prix: Math.round(v * 1e5) / 1e5 };
  }
  function rendrePrix() {
    const h = document.getElementById('consoPrix'); if (!h || saisie) return;   // une saisie en cours n'est jamais effacée
    h.textContent = ''; h.hidden = !prix; if (!prix) return;
    const b = elt('button', 'btn-secondaire', regle ? 'Modifier' : 'Régler le prix'); b.type = 'button'; b.onclick = saisirPrix;
    const le = regle && regle.le ? new Date(regle.le) : null;
    h.append(elt('span', null, 'Prix du kWh :'), elt('strong', null, direPrix(prix)),
      elt('span', null, regle ? 'réglé' + (regle.par ? ' par ' + regle.par : '') + (le && !isNaN(le) ? ' le ' + le.toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric' }) : '') : 'valeur par défaut, à remplacer par la vôtre'), b);
  }
  function saisirPrix() {
    const h = document.getElementById('consoPrix'); saisie = true; h.textContent = '';
    const f = elt('form'), l = elt('label', null, 'Prix du kWh, en euros'), i = elt('input'), ok = elt('button', 'btn-primaire', 'Enregistrer'), non = elt('button', 'btn-secondaire', 'Annuler');
    const AIDE = 'Le montant total de votre facture divisé par ses kWh donne le prix tout compris (abonnement et taxes).', aide = elt('span', 've-prix-aide', AIDE);
    i.id = 'consoPrixSaisie'; l.htmlFor = i.id; i.type = 'text'; i.inputMode = 'decimal'; i.autocomplete = 'off'; i.maxLength = 12; aide.id = 'consoPrixAide'; aide.setAttribute('aria-live', 'polite'); i.setAttribute('aria-describedby', aide.id);
    i.value = prix.toLocaleString('fr-FR', { minimumFractionDigits: 2, maximumFractionDigits: 5 }); ok.type = 'submit'; non.type = 'button'; f.noValidate = true;
    const fermer = () => { saisie = false; rendrePrix(); const b = h.querySelector('button'); if (b) b.focus(); };
    const dire = (texte, erreur) => { aide.textContent = texte; if (erreur) aide.dataset.erreur = '1'; else delete aide.dataset.erreur; };
    i.oninput = () => dire(AIDE);
    non.onclick = fermer; f.onkeydown = (e) => { if (e.key === 'Escape') { e.stopPropagation(); fermer(); } };
    f.onsubmit = async (e) => {
      e.preventDefault(); const r = lirePrix(i.value); if (r.erreur) { dire(r.erreur, true); i.focus(); return; }
      ok.disabled = true; dire('Enregistrement…');
      if (!(await envoyerCommande({ type: 'prix-kwh', prix: r.prix }))) { ok.disabled = false; dire('Le prix n’a pas été enregistré : connexion nécessaire, ou Phare injoignable.', true); return; }
      prix = r.prix; regle = { prix: r.prix, le: new Date().toISOString() }; attendu = { prix: r.prix, jusqua: Date.now() + 60000 }; fermer(); rendre(true).catch(() => {});
    };
    f.append(l, i, ok, non, aide); h.append(f); i.focus(); i.select();
  }
  // après un enregistrement, un état d'avant peut encore arriver : il ne remet pas l'ancien prix (une minute au plus)
  let attendu = null;
  function prendrePrix(etat) {
    if (!etat || !(+etat.prixKwh > 0)) return;
    if (attendu && Date.now() < attendu.jusqua && +etat.prixKwh !== attendu.prix) return;
    attendu = null; const change = prix && prix !== +etat.prixKwh; prix = +etat.prixKwh; regle = etat.prixKwhRegle || null; rendrePrix();
    if (change) lu = 0;   // changé depuis un autre poste : les coûts sont refaits
  }
  function moyenneW(pts, max) {
    const tous = colonne(pts, 48); if (tous.length < 2) return null;
    const neufs = pts.filter(p => p[40] !== '' && p[40] != null), base = neufs.length ? neufs : pts;   // avant le 23/12 à midi, seuls les PC et quatre serveurs étaient comptés
    const tot = colonne(base, 48), fin = tot[tot.length - 1][0], n = Math.min(max, Math.floor((fin - tot[0][0] + 3600) / SEM));
    if (n >= 1) { const e = energieDe(tot.filter(p => p[0] >= fin - n * SEM - 3600)); if (e.duree) return { w: e.kwh * 3.6e6 / e.duree, semaines: n }; }
    const moy = (c) => { const l = colonne(base, c); return l.length ? l.reduce((a, p) => a + p[1], 0) / l.length : 0; };
    const pc = colonne(pts, 47).map(p => p[1]), nuit = fin - tous[0][0] >= 86400, haut = pc.length ? Math.max(...pc) : 0, bas = nuit && pc.length ? Math.min(...pc) : 0;
    return { w: moy(48) - moy(47) + (haut * 50 + bas * 118) / 168, semaines: 0, pret: tot[0][0] + SEM };
  }
  function couts(jour, annee) {
    const h = document.getElementById('consoCouts'); h.textContent = ''; h.hidden = !prix; if (!prix) return '';
    const tot = colonne(jour, 48), der = tot[tot.length - 1], d = new Date(); d.setHours(0, 0, 0, 0); const minuit = d.getTime() / 1000, auj = tot.filter(p => p[0] >= minuit);
    const tuile = (nom, val, sous) => { const t = elt('div', 've-cout'); t.append(elt('span', null, nom), elt('strong', null, val), elt('span', null, sous)); h.append(t); };
    if (der) tuile('En ce moment', euros(der[1] / 1000 * prix) + '/h', nb(der[1]) + ' W');
    if (auj.length > 1) { const e = energieDe(auj).kwh, tard = auj[0][0] - minuit > 1800; tuile('Aujourd’hui', euros(e * prix), kwh(e) + (tard ? ' depuis ' + new Date(auj[0][0] * 1000).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) : '')); }
    const m30 = moyenneW(annee, 4), m365 = moyenneW(annee, 52); if (!m30 || !m365) return '';
    for (const [nom, m, j] of [['Estimation sur 30 jours', m30, 30], ['Estimation sur 1 an', m365, 365]]) { const k = m.w * j * 24 / 1000, rond = (v) => v >= 100 ? Math.round(v / 10) * 10 : v; tuile(nom, '≈ ' + euros(rond(k * prix)), 'environ ' + kwh(rond(k))); }
    return ' ' + (m365.semaines
      ? 'Estimations au rythme ' + (m365.semaines > 1 ? 'des ' + m365.semaines + ' dernières semaines' + (m30.semaines < m365.semaines ? ' (sur 30 jours : des ' + m30.semaines + ' dernières).' : '.') : 'de la dernière semaine.')
      : 'Estimations provisoires, avec des PC allumés 10 h par jour, 5 jours sur 7 ; elles suivront les vraies mesures à partir du ' + new Date(m365.pret * 1000).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long' }) + '.');
  }
  function groupe(titre, stats, series, unite, opt) {
    const g = elt('div', 'fc-groupe'), tete = elt('div', 'fc-tete'), l1 = elt('div', 'fc-l1'), vals = elt('div', 'fc-vals');
    l1.append(elt('b', 'fc-titre', titre), elt('span', 'fc-stats', stats));
    for (const s of series) { const v = elt('span', 'fc-val'), i = elt('i'); i.style.background = s.couleur; v.append(i, elt('span', 'fc-val-nom', s.nom), elt('strong', null, nb(s.points[s.points.length - 1][1], unite === ' kWh' ? 1 : 0) + unite)); vals.append(v); }
    tete.append(l1, vals); g.append(tete, courbeFiche(Object.assign({ series, unite, titre, hauteur: 170 }, opt)));
    return g;
  }
  /* (« comment tu fais ton calcul ? ») LE DÉTAIL : une ligne par sorte d'appareil, comment sa puissance est connue, et les onduleurs à part */
  // (lot 301) le PoE a sa ligne ; ce qu'il alimente (bornes, téléphones, caméras) n'y est pas recompté
  const METHODES = { mesure: () => 'capteur du serveur, ou de son processeur', ports: () => 'estimé : boîtiers et ports branchés, sans le PoE', poeFourni: () => 'mesuré par les switchs, pertes de leur alimentation comprises',
    poe: () => 'dans « PoE fourni » quand leur prise est alimentée par un switch qui le mesure, sinon forfait',
    forfait: (l) => 'forfait : ' + (Number.isInteger(l.w / l.n) ? '' : 'environ ') + nb(l.w / l.n) + ' W ' + (l.cle === 'imprimante' ? 'en moyenne, veille comprise' : (l.cle === 'ecranPc' ? 'par écran relevé par GLPI (au moins un par PC fixe) ou dit par le PC' : (l.cle === 'pcVeille' ? 'par PC qui se dit en veille' : (l.cle === 'routeur' ? 'par appareil, une fois quel que soit le nombre de ses adresses (lot 302)' : 'par appareil allumé')))) };
  function rendreDetail() {
    const d = document.getElementById('consoDetail'), h = document.getElementById('consoDetailCorps'), l = detail && Array.isArray(detail.lignes) ? detail.lignes : []; if (!d || !h) return;
    d.hidden = !l.length; h.textContent = ''; if (!l.length) return;
    const t = elt('table'), rang = (ou, cel, classe) => { const r = elt('tr', classe); cel.forEach((c, i) => { const x = elt(i ? 'td' : 'th', i === 1 || i === 2 ? 'n' : null, c); if (!i) x.scope = 'row'; r.append(x); }); ou.append(r); };
    const tete = elt('thead'), rt = elt('tr'), corps = elt('tbody'), pied = elt('tfoot');
    ['Appareils allumés', 'Nombre', 'Puissance', 'Méthode'].forEach((x, i) => { const c = elt('th', i === 1 || i === 2 ? 'n' : null, x); c.scope = 'col'; rt.append(c); }); tete.append(rt);
    for (const x of l) rang(corps, [x.nom, x.mode === 'poeFourni' ? pl(x.n, 'prise') : nb(x.n), nb(x.w) + ' W', (METHODES[x.mode] || METHODES.forfait)(x)]);
    rang(pied, ['Total', nb(l.reduce((a, x) => a + (x.mode === 'poeFourni' ? 0 : x.n), 0)), nb(l.reduce((a, x) => a + x.w, 0)) + ' W', ''], 'total');   // des prises ne sont pas des appareils de plus
    if (detail.onduleurs) rang(pied, ['Onduleurs, à part', nb(detail.onduleurs), nb(detail.onduleursW) + ' W', 'mesuré à leur sortie, non ajouté au total']);
    t.append(tete, corps, pied); h.append(t, elt('p', null, 'Un forfait ne suit pas la charge : un PC compte autant au repos que processeur à fond, et ses écrans sont comptés allumés tant qu’il l’est' + (detail.suivis ? ', sauf pour ' + pl(detail.suivis, 'PC').replace(/PCs$/, 'PC') + (detail.suivis > 1 ? ' qui envoient eux-mêmes leur état' : ' qui envoie lui-même son état') + ' (en veille, écrans éteints)' : '') + '. Les machines virtuelles sont comprises dans leur hyperviseur.'));
  }
  async function rendre(force, etat) {
    prendrePrix(etat); if (etat) { detail = etat.consoDetail || null; rendreDetail(); }
    const carte = document.getElementById('veConso'), corps = document.getElementById('consoCorps'); if (!carte || !corps) return;
    if (!force && Date.now() - lu < 100000) return;   // un point toutes les 5 minutes, vu dans les deux minutes
    lu = Date.now(); const n = ++demande, pts = await lireHistorique('ip=_conso&periode=' + periode); if (n !== demande) return;
    const jour = periode === 'jour' ? pts : await lireHistorique('ip=_conso&periode=jour');
    if (periode === 'an') { long = pts; longA = Date.now(); } else if (Date.now() - longA > 1800000) { long = await lireHistorique('ip=_conso&periode=an'); longA = long.length > 1 ? Date.now() : 0; }
    if (n !== demande) return;
    const serie = (c) => colonne(pts, c), resteDe = (l) => { const d = new Map(colonne(l, 44)); return colonne(l, 40).map(p => [p[0], p[1] + (d.get(p[0]) || 0)]); };
    const total = serie(48);
    if (total.length < 2) { if (!force) { carte.hidden = true; lu = 0; } return; }
    carte.hidden = false;
    const per = document.getElementById('consoPeriodes'); per.textContent = '';
    per.append(selecteurPeriode(periode, (p) => { periode = p; try { localStorage.setItem(CLE, p); } catch { /* navigation privée */ } rendre(true); }));
    const e = energieDe(total), jours = { jour: 1, semaine: 7, mois: 30, an: 365 }[periode], w = (v) => nb(v) + ' W';
    const cout = (v) => kwh(v) + (prix ? ' · ' + euros(v * prix) : ''), dit = couts(jour, long);
    if (e.aujourdhui && periode !== 'jour') { const m = new Date().setHours(0, 0, 0, 0) / 1000; e.barres[e.barres.length - 1][1] = Math.round(energieDe(colonne(jour, 48).filter(p => p[0] >= m)).kwh * 10) / 10; }   // la même que « Aujourd’hui »
    corps.textContent = ''; corps.dataset.n = '1';
    corps.append(groupe('Puissance', 'moy. ' + w(e.moy) + ' · max ' + w(e.max) + (e.kwh >= .05 ? ' · ' + cout(e.kwh) : ''),
      [{ nom: 'total', couleur: 'var(--courbe-2)', points: total }, { nom: 'PC', couleur: 'var(--courbe-1)', points: serie(47) }, { nom: 'serveurs', couleur: 'var(--courbe-3)', points: serie(46) }, { nom: 'réseau et autres', couleur: 'var(--courbe-4)', points: resteDe(pts) }].filter(s => s.points.length), ' W', { jours }));
    if (jours > 1 && e.barres.length) { corps.dataset.n = '2'; corps.append(groupe('Énergie par jour', cout(e.kwh) + ' sur la période mesurée', [{ nom: e.aujourdhui ? 'aujourd’hui' : 'dernier jour', couleur: 'var(--courbe-3)', points: e.barres }], ' kWh', { jours, pas: 86400 })); }
    const der = (c) => { const s = serie(c); return s.length ? Math.round(s[s.length - 1][1]) : 0; }, ond = der(11);
    document.getElementById('consoNote').textContent = 'En ce moment : ' + pl(der(5), 'PC').replace(/PCs$/, 'PC') + ' allumé' + (der(5) > 1 ? 's' : '') + ' et ' + pl(der(6), 'serveur') + '.' +
      (ond ? ' Les onduleurs fournissent ' + w(ond) + ', à part : ils alimentent une partie de ces appareils, et d’autres que Phare ne voit pas.' : '') + ' Éclairage, chauffage, climatisation et machines de laboratoire ne sont pas comptés.' + dit;
  }
  window.PhareConso = { rendre: (etat) => rendre(false, etat).catch((e) => console.error('Consommation du parc :', e)), moyenneW };
})();
