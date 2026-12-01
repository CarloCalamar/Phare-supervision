# Phare — supervision réseau, serveurs et infrastructure

Tableau de bord web de supervision d'un parc : carte des sites et branchements (qui est branché où), machines,
alertes, sécurité (CERT-FR, logiciels à risque, hygiène, conteneurs et leurs bibliothèques, conformité Wi-Fi UniFi ;
chiffres du haut au choix), services en ligne, tâches planifiées, mode télé. Un clic se voit tout de suite : ce qui
attend le réseau tourne dans des ouvriers permanents, jamais dans le tour. **PowerShell 7**, sans base de données, en conteneur Docker ou
sous Windows.

- **[GUIDE.md](GUIDE.md)** — le mode d'emploi : comment Phare fonctionne, où regarder, les gestes courants, les
  réglages, que faire en cas de souci.
- **[INSTALLATION.md](INSTALLATION.md)** — installer Phare sur un parc : `config.json`, profil réseau
  (`donnees/profil-reseau.json`), Docker, SNMP, agents NSClient++ (kit et GPO), annuaire, HTTPS, mode télé.
- **[LISEZMOI.md](LISEZMOI.md)** — ce que fait Phare et pourquoi il le fait ainsi.

**Le voir en 3 clics** : bouton « Code » › « Download ZIP », clic droit sur le ZIP › « Extraire tout », puis
double-clic sur **`Lancer Phare (démo).cmd`** (PowerShell 7 requis). Une organisation et un parc inventés, des mesures
qui vivent, un serveur puis un site qui tombent et reviennent (alertes, fenêtres de la télé) — rien n'est sondé hors du
poste. Détails : LISEZMOI, « Lancer ».

Rien de propre à un parc dans ce dépôt : la configuration (`config.json`), les secrets et les données (`donnees/`)
restent sur le serveur — modèles : `config.exemple.json`, `profil-reseau.exemple.json`.
