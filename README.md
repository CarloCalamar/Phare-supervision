# Phare — supervision réseau, serveurs et infrastructure

Tableau de bord web de supervision d'un parc : carte des sites et branchements (qui est branché où), machines,
alertes, sécurité (CERT-FR, logiciels à risque, hygiène, conteneurs et leurs bibliothèques, conformité Wi-Fi UniFi),
services en ligne, tâches planifiées, mode télé. **PowerShell 7**, sans base de données, en conteneur Docker ou
sous Windows.

- **[GUIDE.md](GUIDE.md)** — le mode d'emploi : comment Phare fonctionne, où regarder, les gestes courants, les
  réglages, que faire en cas de souci.
- **[INSTALLATION.md](INSTALLATION.md)** — installer Phare sur un parc : `config.json`, profil réseau
  (`donnees/profil-reseau.json`), Docker, SNMP, agents NSClient++ (kit et GPO), annuaire, HTTPS, mode télé.
- **[LISEZMOI.md](LISEZMOI.md)** — ce que fait Phare et pourquoi il le fait ainsi.

Rien de propre à un parc dans ce dépôt : la configuration (`config.json`), les secrets et les données (`donnees/`)
restent sur le serveur — modèles : `config.exemple.json`, `profil-reseau.exemple.json`.
