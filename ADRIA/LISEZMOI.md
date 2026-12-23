# Phare : les ajouts faits à l'ADRIA

Ce dossier rassemble ce qui a été ajouté à Phare à l'ADRIA en décembre 2026, pour le reprendre sur un autre site.
**Phare n'utilise pas ce dossier** : il ne change rien à la version en place tant qu'on n'applique pas le correctif.

- `adria.patch` : toutes les différences avec la version GitHub `6bd84e0` (22/12/2026), 108 fichiers.
- `fichiers/` : les mêmes 108 fichiers, complets, rangés comme à la racine du dépôt. Utile pour lire ou reprendre un seul morceau. Les 43 images du décor « Panorama » n'y sont pas : elles sont dans `adria.patch` et dans `panorama.zip` (à extraire dans `web/`).

Les noms de serveurs et les adresses de l'ADRIA sont remplacés par des exemples (`SRV-IMPRESSION`, `192.0.2.x`, `phare.exemple.local`). Aucun mot de passe, jeton ni communauté SNMP n'est dans ce dossier.

## Tout reprendre

Sur le serveur Linux de l'autre site, dans une copie du dépôt :

```bash
git checkout -b reprise-adria
git apply --3way ADRIA/adria.patch
git diff --cached --stat
```

`--3way` pose les changements même si la version GitHub a évolué depuis. En cas de conflit, git marque les lignes à trancher dans le fichier. Une fois la copie vérifiée, la mettre en service puis redémarrer le conteneur : `Phare.ps1` et `moteur/` ne sont relus qu'au démarrage.

## Reprendre un seul morceau

`git apply --3way --include='outils/gpu/*' ADRIA/adria.patch` ne pose que les fichiers choisis. `Phare.ps1`, `web/app.js` et `web/index.html` mélangent plusieurs sujets : pour ceux-là, chercher les commentaires `(ADRIA` ou `(ADRIA, 23/12)`, qui marquent la plupart des ajouts.

## Ce qu'il faut adapter au site

| Quoi | Où | À l'ADRIA |
|---|---|---|
| Noms des PC portables | `config.json`, section `estimation` : `nomsPortables` (expression régulière) | `PRT` |
| Puissance d'un PC allumé | `estimation` : `fixeW` (sans écran), `portableW`, `ecranPcW` par écran de bureau, et `veilleW` pour un PC qui se dit en veille | 15 W, 20 W, 25 W et 2 W |
| État des PC envoyé par eux-mêmes | `config.json`, section `etatPostes` : `actif` et `sources` (les réseaux des PC) | désactivé tant que la section manque |
| Puissance des autres appareils | `estimation` : `serveurW`, `nasW`, `switchW`, `portW` et `portActifW`, `routeurW`, `borneW`, `copieurW`, `imprimanteW`, `ecranW`, `diversW` | valeurs en tête de `moteur/Historique.ps1` |
| Prix du kWh | dans la page, carte « Consommation électrique du parc » | 0,20 € par défaut |
| Réception des tâches planifiées et des impressions | `config.json`, section `tachesServeurs` : `actif`, `jeton` (32 caractères au moins), `sources` (réseaux acceptés) | un jeton propre à chaque site, jamais sur GitHub |
| Adresse de Phare dans les scripts Windows | paramètre `-Phare` | `https://phare.exemple.local` est un exemple |
| Scripts de mise à jour des conteneurs | `config.json`, section `scriptsConteneurs` : `"conteneur|logiciel"` et le chemin du script sur le serveur | `{ "glpi|php": "/chemin/maj-php-glpi.sh" }` |
| Dossier de Phare sur l'hôte | variable `PHARE_DOSSIER_HOTE` du conteneur | sert à la commande de mise à jour affichée |

**Tout PC dont le nom ne correspond pas à `nomsPortables` est compté comme un fixe.** C'est le premier réglage à faire sur un autre site :

```json
"estimation": { "nomsPortables": "^PORT-", "fixeW": 15, "portableW": 20, "ecranPcW": 25 }
```

## Ce qui a été ajouté

### Consommation électrique
- Tous les appareils allumés sont comptés, une seule fois chacun, avec le détail du calcul dans la carte. Mesuré quand un capteur existe, forfait sinon. Les onduleurs sont affichés à part.
- Écrans de bureau de chaque PC d'après l'inventaire GLPI, montrés dans sa fiche et comptés tant que le PC est allumé. Le compte GLPI de Phare doit pouvoir lire les écrans (`Monitor`). Sans GLPI : un écran par PC fixe, aucun par portable. `moteur/Glpi.ps1`
- État des PC (facultatif) : un script posé sur le PC dit à Phare s'il est actif ou en veille, si ses écrans sont allumés et combien il en a. Un écran éteint ne compte plus, un PC en veille compte 2 W, même s'il répond au ping. Voir `outils/etat-postes/LISEZMOI.txt`. `moteur/EtatPostes.ps1`
- Carte de la vue d'ensemble : puissance, kWh par jour, coût en direct, du jour, sur 30 jours et 1 an, prix du kWh réglable. `moteur/Historique.ps1`, `web/conso.js`, `web/conso.css`
- Courbe dans la fiche de chaque appareil compté : mesurée s'il a un capteur (serveur, onduleur), sinon estimée (PC d'après le ping, switch d'après ses boîtiers, ses ports branchés et son PoE, forfait pour les autres). `moteur/Services.ps1`, `moteur/Snmp.ps1`, `web/app.js`
- Serveur Linux à carte NVIDIA : charge, mémoire, température, puissance de la carte et du processeur. À installer sur ce serveur : `sudo bash installer-gpu.sh`. `outils/gpu/`

### Serveurs et machines virtuelles
- Tâches planifiées des serveurs Windows, avec alerte si l'une échoue ou prend du retard. Script à installer sur chaque serveur, voir `outils/taches-serveurs/LISEZMOI.txt`. `moteur/TachesServeurs.ps1`
- VM rangées sous leur hyperviseur d'après GLPI et les tables des switchs. `moteur/VmGlpi.ps1`, `moteur/CartesServeurs.ps1`
- Hyperviseur Hyper-V lu par NSClient++ ; serveur à plusieurs adresses compté une seule fois ; iDRAC ou iLO injoignable signalée en simple alerte.

### Imprimantes
- Pages imprimées par personne, envoyées par le serveur d'impression, voir `outils/impressions/LISEZMOI.txt`. `moteur/Impressions.ps1`. C'est un suivi de l'activité des salariés : ils doivent en être informés.
- Niveaux d'encre des Brother qui ne les donnent pas dans la table standard. `moteur/Imprimantes.ps1`

### Réseau
- Bornes FortiAP lues dans le contrôleur Wi-Fi du FortiGate : clients, signal, version, prise du switch. `moteur/FortiWifi.ps1`
- Nombre exact de ports actifs, même sur une pile de switchs, et numéro écrit sur l'appareil dans la grille des prises. `moteur/Snmp.ps1`
- Agrégats de liens (dont Eth-Trunk Huawei), piles de switchs, adresses MAC d'après la passerelle. `moteur/Topologie.ps1`
- Boucles : alerte seulement si la prise est bloquée, lien actif, à deux lectures de suite. Débits conservés au redémarrage.
- Passerelles LoRaWAN Multitech lues en SNMP ; liaisons mesurées pour chaque VLAN.
- Courbe du ping pour tout équipement surveillé.

### Schéma de branchement
- Faisceaux de câbles, câbles en plus sur demande, clients Wi-Fi, pannes en rouge avec ce qui est privé de réseau derrière, versions de la disposition, impression du schéma seul. `web/branchements.js`, `moteur/Disposition.ps1`

### Failles et mises à jour
- Moins de fausses alertes. `moteur/Glpi.ps1`, `moteur/Securite.ps1` :
  - toutes les versions de GLPI sont lues (seules les 1000 premières de chaque logiciel l'étaient), en 150 appels au lieu de plusieurs milliers ;
  - les paquets Windows du même nom qu'un programme (Edge, Acrobat) sont ignorés ;
  - une gamme encore suivie que l'avis ne cite pas n'est plus déclarée touchée ;
  - ce qui ne vise que Mac, iOS ou Android est ignoré quand GLPI n'en connaît aucun ;
  - une faille « exploitée » ne compte que pour le produit visé ;
  - un inventaire de plus de deux mois donne « à vérifier ».
- Mise à jour de PHP dans l'image de GLPI, sans changer la version de GLPI : `outils/conteneurs/maj-php-glpi.sh`, à copier sur le serveur. Il suppose une image construite sur place à partir de `glpi/glpi`. Le nom du conteneur, l'image, le dossier et l'adresse se changent par les variables `GLPI_CONTENEUR`, `GLPI_IMAGE`, `GLPI_DOSSIER` et `GLPI_URL`. Commencer par `--verifier`, qui ne modifie rien. La commande s'affiche dans Sécurité, onglet Conteneurs, une fois `scriptsConteneurs` rempli.

### Phare lui-même
- Le paysage de l'accueil va jusqu'aux bords de la page, avec le soleil et la lune dans tout ce ciel. `web/bonjour.css`, `web/bonjour.js`
- Fréquence des travaux réglable depuis la page. `moteur/Cadences.ps1`
- Mise à jour compatible avec docker-compose 1.29, versions des conteneurs mieux reconnues, bouton « Oublier » pour un conteneur supprimé. `outils/mettre-a-jour-phare.sh`, `outils/conteneurs/`, `moteur/Versions.ps1`
- Un troisième décor pour l'accueil, « Panorama » (Personnaliser l'accueil), à côté de Littoral et d'Épuré : une image par moment de la journée et par temps, 43 en tout. `web/panorama/`, `web/bonjour.js`, `web/bonjour.css`, `moteur/Auth.ps1`, `outils/panorama/` (pour les refaire)
- Réglages › Télé : choisir les ronds affichés sur la télé (8 au plus) et leur ordre, et son paysage, Littoral ou Panorama. Sans choix, la télé garde ceux d'avant et le Littoral. `web/assistant.js`, `web/tele.js`, `web/accueil.js`, `moteur/Installation.ps1`, `Phare.ps1`
- Mode télé : halo des textes et bords du paysage corrigés. `web/tele.css`, `web/tele.js`

## Ce qui a été vérifié

Ces ajouts tournent à l'ADRIA avec leurs vrais noms. Pour cette version aux noms remplacés, la syntaxe de tous les scripts a été contrôlée et le correctif a été appliqué à la version `6bd84e0`, avec un résultat identique à `fichiers/`. Elle n'a pas encore tourné sur un autre site.
