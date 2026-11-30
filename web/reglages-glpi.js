/* (lot 172, 30/11/2026, sa demande : « pour GLPI aussi avec l'API c'est bon ? et rajouter l'option de réglage dans
   l'interface web ») Réglages › GLPI : l'adresse de l'API REST (apirest.php), le jeton d'application et celui de
   l'utilisateur (jamais renvoyés, sauf à l'œil — connecté, noté au journal), la lecture des postes (inventaire, logiciels,
   BitLocker), les tickets ouverts pour les alertes (entité, catégorie) ; un essai de connexion ; l'état de la dernière
   lecture. Enregistré dans donnees/glpi.json (Phare.ps1, /api/glpi), appliqué sans redémarrer. */
(() => {
  const el = (t, c, txt) => { const e = document.createElement(t); if (c) e.className = c; if (txt != null) e.textContent = txt; return e; };
  const api = async (url, corps) => {
    const r = await fetch(url, corps === undefined ? { cache: 'no-store' } : { method: 'POST', body: JSON.stringify(corps), headers: { 'Content-Type': 'application/json' } });
    let j = null; try { j = await r.json(); } catch { j = null; }
    return { ok: r.ok, code: r.status, j: j || {} };
  };
  const quand = (iso) => { const d = new Date(iso); return isNaN(d) ? '' : d.toLocaleString('fr-FR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }); };
  const etatServeur = () => { try { return (typeof dernierEtat !== 'undefined' && dernierEtat && dernierEtat.glpi) || null; } catch { return null; } };   // eslint-disable-line no-undef

  function etatLecture(g) {
    const e = etatServeur();
    if (!g.inventaire) return ['lecture des postes coupée', ''];
    if (!e) return ['', ''];
    if (e.erreur) return ['dernière lecture en échec : ' + e.erreur, 'critique'];
    if (e.lu) return ['lu le ' + quand(e.lu) + ' · ' + (e.ordinateurs || 0) + ' postes', 'ok'];
    return ['première lecture dans quelques minutes', ''];
  }

  async function rendre() {
    const box = document.getElementById('glpiReglages'); if (!box) return;
    const r = await api('/api/glpi');
    box.textContent = '';
    if (!r.ok) { box.append(el('p', 'maint-aide', r.code === 401 ? 'Connectez-vous pour régler GLPI.' : 'Réglage indisponible.')); return; }
    const g = r.j;
    const [txtEtat, nivEtat] = etatLecture(g);
    if (txtEtat) { const p = el('p', 'gl-etat', txtEtat); p.dataset.etat = nivEtat; box.append(p); }
    const f = el('form', 'gl-form'); f.autocomplete = 'off';
    const ligne = (lib, champ, aide) => { const w = el('label', 'gl-champ'); w.append(el('span', 'gl-lib', lib), champ); if (aide) w.append(el('small', 'gl-aide', aide)); f.append(w); return champ; };
    const url = ligne('Adresse de GLPI', Object.assign(el('input'), { type: 'text', value: g.url || '', placeholder: 'https://glpi.exemple.local' }), 'l’adresse de son interface ; Phare y ajoute /apirest.php');
    const jeton = (lib, cle, defini, aide) => {
      const w = el('label', 'gl-champ'); const z = el('span', 'gl-jeton');
      const i = el('input'); i.type = 'password'; i.placeholder = defini ? '•••••••• réglé — laisser vide pour le garder' : 'à coller ici'; i.autocomplete = 'new-password';
      const oeil = el('button', 'gl-oeil', '👁'); oeil.type = 'button'; oeil.title = defini ? 'Afficher le jeton enregistré (noté au journal)' : 'Afficher la saisie';
      oeil.onclick = async () => {
        if (i.type === 'text') { i.type = 'password'; return; }
        if (!i.value && defini) { const v = await api('/api/glpi/voir', { champ: cle }); if (v.ok) i.value = v.j.valeur || ''; }
        i.type = 'text';
      };
      z.append(i, oeil); w.append(el('span', 'gl-lib', lib), z); if (aide) w.append(el('small', 'gl-aide', aide)); f.append(w); return i;
    };
    const app = jeton('Jeton d’application (App-Token)', 'appToken', g.appTokenDefini, 'GLPI › Configuration › Générale › API › un client de l’API');
    const usr = jeton('Jeton de l’utilisateur', 'userToken', g.userTokenDefini, 'GLPI › Mes préférences › Clés d’accès distant › jeton d’API (un compte au profil « Observer » suffit pour lire)');
    const caseG = (lib, coche, aide) => { const w = el('label', 'gl-case'); const c = el('input'); c.type = 'checkbox'; c.checked = !!coche; w.append(c, el('span', null, lib)); if (aide) w.append(el('small', 'gl-aide', aide)); f.append(w); return c; };
    const inv = caseG('Lire les postes dans GLPI', g.inventaire, 'toutes les trois heures : mémoire, processeur, disques, BitLocker, logiciels à mettre à jour');
    const tk = caseG('Ouvrir un ticket GLPI pour les alertes', g.actif, 'et le suivre quand l’alerte se termine (le compte doit pouvoir créer des tickets)');
    const ent = ligne('Entité des tickets', Object.assign(el('input'), { type: 'number', min: 0, value: g.entite || 0 }), '0 : l’entité racine');
    const cat = ligne('Catégorie des tickets', Object.assign(el('input'), { type: 'number', min: 0, value: g.categorie || 0 }), '0 : aucune');
    const majTickets = () => { ent.disabled = cat.disabled = !tk.checked; }; tk.onchange = majTickets; majTickets();
    if (g.ca) f.append(el('p', 'gl-aide', 'Autorité de certification de GLPI : ' + g.ca + ' (config.json, glpi.ca)'));
    const msg = el('p', 'gl-msg'); msg.setAttribute('role', 'status');
    const btns = el('div', 'gl-btns');
    const bE = el('button', 'btn-secondaire', 'Essayer la connexion'); bE.type = 'button';
    const bS = el('button', 'btn-primaire', 'Enregistrer'); bS.type = 'submit';
    bE.onclick = async () => {
      msg.textContent = 'Essai en cours…'; msg.dataset.etat = '';
      const e = await api('/api/glpi/essai', { url: url.value.trim(), appToken: app.value.trim(), userToken: usr.value.trim() });
      msg.textContent = e.j.ok ? 'Connexion réussie' + (e.j.ordinateurs != null ? ' : ' + e.j.ordinateurs + ' ordinateurs visibles par ce compte.' : '.') : 'Échec : ' + (e.j.motif || e.j.erreur || 'GLPI injoignable');
      msg.dataset.etat = e.j.ok ? 'ok' : 'critique';
    };
    f.onsubmit = async (ev) => {
      ev.preventDefault();
      msg.textContent = 'Enregistrement…'; msg.dataset.etat = '';
      const s = await api('/api/glpi', { url: url.value.trim(), appToken: app.value.trim(), userToken: usr.value.trim(), inventaire: inv.checked, actif: tk.checked, entite: ent.value, categorie: cat.value });
      if (!s.ok) { msg.textContent = s.j.erreur || 'Enregistrement refusé'; msg.dataset.etat = 'critique'; return; }
      await rendre();
      const m = document.querySelector('#glpiReglages .gl-msg'); if (m) { m.textContent = 'Enregistré : appliqué tout de suite' + (inv.checked ? ', les postes sont relus dans la minute.' : '.'); m.dataset.etat = 'ok'; }
    };
    btns.append(bE, bS); f.append(btns, msg);
    box.append(f);
    if (g.modifie && g.modifie.le) box.append(el('p', 'gl-aide', 'Modifié le ' + quand(g.modifie.le) + (g.modifie.par ? ' par ' + g.modifie.par : '') + '.'));
    if (typeof rgEtat === 'function') rgEtat('glpi', txtEtat || (g.url ? 'réglé' : 'non réglé'), nivEtat === 'critique' ? 'alerte' : '');   // eslint-disable-line no-undef
  }
  document.addEventListener('click', (e) => { const b = e.target.closest && e.target.closest('.rg-item[data-rg="glpi"]'); if (b) rendre(); });
  setTimeout(rendre, 1600);
})();
