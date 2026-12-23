# Installer Phare sur un parc

Phare est un tableau de bord de supervision réseau, serveurs et infrastructure, écrit en **PowerShell 7**, sans
base de données ni dépendance à installer. Il se lance dans un conteneur Docker (recommandé) ou directement avec
`pwsh` sous Windows. Tout ce qui est propre à votre parc se règle dans **trois fichiers, jamais dans le code** :

| Fichier | Contenu | Dans le dépôt ? |
|---|---|---|
| `config.json` | organisation, sites, annuaire, courriel, Teams, GLPI, UniFi, seuils… et les **secrets** | non — modèle : `config.exemple.json` |
| `donnees/profil-reseau.json` | les **conventions d'adressage** du parc (routeur en .x, switchs, téléphonie, VLAN…) | non — modèle : `profil-reseau.exemple.json` |
| `donnees/` (le reste) | ce que Phare apprend et enregistre : inventaire, historique, journal, accès réglés dans la page | non |

> **Avant tout** : Phare interroge les équipements depuis **l'adresse IP du serveur qui l'héberge**. Les agents
> NSClient++ (« allowed hosts » + pare-feu Windows) et les équipements SNMP (listes de contrôle d'accès) doivent
> autoriser **cette adresse**. C'est la cause n° 1 des jauges vides.

---

## 1. Prérequis

- Un serveur **Linux avec Docker** (Compose v2), ou un poste/serveur **Windows avec PowerShell 7**.
- Depuis ce serveur : accès réseau à tout le parc — ICMP (ping), TCP vers les ports à vérifier, **UDP 161** (SNMP),
  **TCP 12489** (agents NSClient++), **TCP 636** (annuaire en LDAPS) ; et vers lui : **TCP 8777** (l'interface),
  **UDP 162** (traps SNMP, facultatif).
- Facultatif : un Active Directory (connexion des exploitants, sous-réseaux des sites), un serveur SMTP, un canal
  Teams, GLPI, un contrôleur UniFi, un serveur DHCP Windows.

## 2. Récupérer Phare

```sh
git clone https://github.com/<votre-compte>/phare.git
cd phare
cp config.exemple.json config.json                         # À FAIRE AVANT « docker compose up » (sinon Docker crée un dossier)
mkdir -p donnees && cp profil-reseau.exemple.json donnees/profil-reseau.json
```

## 2 bis. Le plus simple : l'assistant de premier démarrage

Démarrez Phare tel quel (avec le `config.json` copié du modèle, sans rien y changer) puis ouvrez
`http://<serveur>:8777`. Tant que Phare n'est pas configuré, un **assistant** s'ouvre à la place de l'interface :

1. **Code d'installation** — affiché seulement dans la console de Phare (`docker compose logs phare`) : personne
   d'autre que l'administrateur du serveur ne peut le lire. 5 codes faux bloquent l'adresse quelques minutes ; un
   redémarrage en tire un nouveau ; il ne sert plus une fois l'assistant terminé.
2. **Organisation et réseaux** — ce que le serveur détecte (son réseau, sa passerelle, ses DNS, son domaine) est
   repris ; un site par réseau, avec un nom de **bâtiment** facultatif (les réseaux d'un même bâtiment sont réunis).
3. **SNMP et agents** — les communautés, avec un essai sur la passerelle ; le mot de passe des agents NSClient++.
4. **Annuaire et connexion** — domaine, contrôleurs, compte de service, groupe ; un essai avec **votre** compte,
   obligatoire avant d'exiger la connexion.
5. **Conventions du réseau** — routeur en .x, switchs, équipements connus, téléphonie, VLAN, zones des serveurs.
6. **Télé** — son adresse et son lieu.
7. **Premier relevé** — Phare enregistre tout dans `donnees/`, redémarre et relève aussitôt vos réseaux.

Chaque étape a « Je ne sais pas, plus tard ». Ce que l'assistant écrit (`donnees/config-assistant.json`, `acces.json`,
`profil-reseau.json`, `adressage.json`, `tele.json`, `installation.json`) passe par-dessus `config.json`, qui reste
possible pour tout le reste. L'assistant ne se rouvre pas ; la suite se règle dans **Réglages**, connecté.

## 3. `config.json` — l'essentiel

Le modèle `config.exemple.json` est commenté par son champ `_aide`. À régler au minimum :

- **`organisation`** : `nom` et `sigle` (affichés partout).
- **`ecoute`** : `http://+:8777/` (toutes les adresses ; sous Windows hors Docker, une adresse en `+` exige une
  réservation : `netsh http add urlacl url=http://+:8777/ user=DOMAINE\compte`, ou lancez `pwsh -File Phare.ps1 -Port 8777`
  qui écoute sur `localhost`).
- **`sites`** : un site par sous-réseau — `code` (le numéro du site), `nom`, `cidr`, `type` (`site`, `serveurs`,
  `datacenter`, `vpn`, `dmz`). Sans annuaire, c'est la liste que Phare relève.
- **`decouverte.planification`** : relevé automatique toutes les `toutesLesMinutes` ; `sousReseaux` : `"annuaire"`
  (les sous-réseaux des sites AD) et/ou des CIDR. **`decouverte.rattachements`** : un réseau rattaché à un site
  (son Wi-Fi par exemple).
- **`annuaire`** (LDAPS) : `serveurs` (vos contrôleurs de domaine), `port` 636, `domaine`, `compte` et `motDePasse`
  d'un compte de service en **lecture seule** ; `certificat` : `empreinte` (le certificat est retenu à la première
  connexion — pratique avec une autorité interne), ou `verifier`.
- **`auth`** : `actif` (connexion des exploitants par l'annuaire), `groupe` (le groupe AD autorisé), `lectureProtegee`
  (sans connexion, rien n'est visible), `lectureLibre` (voir [Mode télé](#10-mode-télé)), `mandataires` (le proxy
  HTTPS devant Phare, voir §9).
- **`agent`** : `port` 12489, `motDePasse` (celui des agents NSClient++ — ou réglé ensuite dans la page).
- **`alertes`** : seuils ; `snmpCommunaute` (la communauté SNMP en lecture — ou plusieurs, réglées dans la page).
- **`courriel`**, **`teams`** : se règlent aussi depuis la page (Réglages › Canal), secrets en écriture seule.
- **`glpi`**, **`unifi`** (`actif`, `url`, `utilisateur`, `motDePasse`, `site`), **`dhcp`** (`jeton`), **`traps`**,
  **`certificats`** (`cibles` : les URL dont l'expiration est surveillée), **`services`** : voir §11.

Les **secrets** (mots de passe, communautés, webhooks, jetons) restent dans votre `config.json` ou dans `donnees/` :
le `.gitignore` les tient hors du dépôt. Phare ne les sert jamais tels quels à la page.

## 4. `donnees/profil-reseau.json` — les conventions de votre parc

Phare devine beaucoup d'une adresse… **si votre parc suit des conventions**. Elles se décrivent ici ; une section
absente = aucune convention (Phare ne devine rien). Modèle commenté : `profil-reseau.exemple.json`.

| Section | Exemple | Ce que Phare en fait |
|---|---|---|
| `routeurs.dernierOctet` | `254` | `.254` de chaque site = son routeur (en amont du switch principal) |
| `routeurs.lienMbps` | `100` | le débit du lien de chaque site (son abonnement) : jauges « Entrant » / « Sortant » du switch où est branché le routeur, dans le suivi rapproché |
| `routeurs.physiques` | `[252, 253]` | adresses réelles derrière une adresse partagée (VRRP), sans port ouvert → routeur |
| `routeurs.exclus` | `["192.168.1.0/24"]` | réseaux où cette fin d'adresse n'est pas un routeur |
| `routeurs.interfaces` | voir le modèle | un routeur qui répond sur plusieurs réseaux → une seule ligne |
| `switchs` | `{ "debut": 240, "fin": 249 }` | `.240` switch principal, `.241`–`.249` switchs (un indice, confirmé ou non par SNMP/UniFi) |
| `telephonie` | `site` `192.168.{n}.0/24`, `reseau` `172.20.{n}.0/24`, `autocom` `172.20.{n}.1`, `vlan` 100 | la téléphonie et l'autocom de chaque site |
| `vlans` | `{ "site": 1, "wifi": 20, "usagers": null }` | les VLAN affichés sur le plan des sites |
| `zonesServeurs` | `["192.168.1.0/24"]` | hors de ces réseaux, un port web ne fait pas un « serveur » ; vide = partout |
| `dmz`, `vpn` | | affichage des zones ; les postes en VPN ne sont pas « inconnus » |
| `datacenters`, `arbitre` | | vos datacenters et le témoin d'un cluster étiré (facultatif) |
| `baux` | | des baux DHCP connus d'avance, pour des appareils sans identité |
| `noms` | `serveurPhare`, `outilConteneurs`, `kitAgent`, `lieuTele` | les noms cités dans les consignes et sur la télé |

`{n}` est le numéro du site. Le fichier est relu au **démarrage** de Phare. Les anciens réglages de `config.json`
(`decouverte.routeurs`, `decouverte.plageSwitchs`, `decouverte.sousReseauxServeurs`, `datacenters`) restent lus et
priment ; une section `reseau` dans `config.json` est aussi acceptée.

Facultatif : `donnees/adressage.json` — votre document d'adressage (`[{ "ip", "nom", "note", "type" }]`) : les
noms et types qu'il donne sont repris une fois, comme un classement manuel.

## 5. Démarrer avec Docker

`docker-compose.yml` est prêt :

- **`network_mode: host`** : Phare parle au parc avec l'adresse du serveur (celle à autoriser partout) et écoute sur
  son port 8777 ;
- **`cap_add: NET_RAW`** : le ping ;
- volumes : `config.json` (lecture seule), `donnees/` (l'état de Phare : **à sauvegarder**), et le code (`web/`,
  `moteur/`, `Phare.ps1`) monté depuis l'hôte — une mise à jour = remplacer les fichiers puis
  `docker compose restart phare` (pour `web/` seul, un rechargement de la page suffit).

```sh
docker compose up -d --build
docker compose logs -f phare
curl -s http://127.0.0.1:8777/api/sante        # « collecte » : « Running »
```

- **Docker Compose v1** (l'ancien `docker-compose` 1.x, sans l'extension `docker compose`) : les mêmes commandes avec un
  tiret, `docker-compose up -d --build`, `docker-compose logs -f phare`. Si la construction échoue avec la v1,
  construisez l'image à part (`docker build -t phare:2 .`), puis `docker-compose up -d`.
- **Derrière un mandataire, sur un réseau Docker** (nginx-proxy, Traefik… plutôt que `network_mode: host`) : partez de
  `docker-compose.proxy.exemple.yml`, copié sous le nom `docker-compose.local.yml` (ignoré par git : un `git pull` ne
  crée jamais de conflit) ; ce qui change est écrit en tête du fichier (port 8777 non publié, traps à publier,
  réseaux à saisir à la main dans l'assistant, `auth.mandataires`).

Sans Docker (Windows) : `pwsh -File Phare.ps1` (`-Port 8777`, `-Ouvrir` pour ouvrir le navigateur, `-Demo` pour
un parc fictif sans toucher au réseau). `Lancer Phare.cmd` et `Lancer Phare (démo).cmd` le font d'un double-clic.

## 6. SNMP (switchs, routeurs, onduleurs, imprimantes, bornes)

- **Communautés** : Réglages › Accès aux équipements — plusieurs communautés possibles, essayées dans l'ordre ;
  chaque équipement retient celle qui lui a répondu. Lecture seule : Phare ne fait **jamais** de SET.
- **Listes de contrôle** : autorisez l'adresse du serveur de Phare sur chaque équipement.
- **SNMP v1/v2c** : la communauté passe en clair — réservez-le au réseau d'administration (Phare ne parle pas encore
  SNMPv3 ; l'inventaire quotidien dit déjà quels équipements y sont prêts, dans Sécurité › Mises à jour et hygiène,
  sans aucun réglage). Gardez la communauté v2c tant que Phare ne lit pas en v3.
- **Traps** (facultatif, `traps.actif`, UDP 162) : déclarez le serveur de Phare comme destinataire des traps sur
  les onduleurs et les switchs ; un incident est alors vu en secondes au lieu d'attendre la lecture suivante.
- **Test des communautés par défaut** : une fois par semaine, Phare essaie « public » et « private » (lecture seule)
  sur les équipements qu'il lit en SNMP — **sauf les onduleurs** (une carte APC signale chaque essai refusé par un
  courriel « tentative d'accès non autorisé »). Le résultat est une information de Sécurité, jamais une alerte.

## 7. Agents NSClient++ (serveurs Windows)

Phare lit mémoire, processeur, disques, services et compteurs par le protocole **check_nt** (port 12489) de
[NSClient++](https://github.com/mickem/nscp/releases), en liaison **chiffrée (TLS)** : le certificat de chaque agent
est retenu à la première lecture ; après une réinstallation, acceptez le nouveau depuis la fiche de la machine
(« Accepter le nouveau certificat »).

Le kit `outils/nsclient/Installer-NSClient.ps1` installe l'agent proprement (sans console web ni NRPE, n'autorise
que Phare, ouvre le port 12489 à lui seul, reprend le mot de passe d'un agent en place) :

1. **Réglez en tête du script** `$phare = 'A.B.C.D'` (l'adresse du serveur de Phare) et `$version`.
2. Posez le script et le MSI (`NSCP-<version>-x64.msi`) dans un partage lisible par les ordinateurs, par exemple
   `\\votre.domaine\NETLOGON\nscp`.
3. Le mot de passe : sur un premier serveur, installez avec `-Demander` (saisie au clavier), puis lancez
   `-Publier` : il écrit `mdp-hache.txt` (l'empreinte, pas le mot de passe) à côté du script ; les serveurs suivants
   la reprennent. Réglez le même mot de passe dans Phare (Réglages › Accès aux équipements).
4. **GPO** (Configuration ordinateur › Scripts › Démarrage, onglet **Scripts**, pas « Scripts PowerShell ») :
   programme `powershell.exe`, paramètres
   `-NoProfile -ExecutionPolicy Bypass -File \\votre.domaine\NETLOGON\nscp\Installer-NSClient.ps1`.
   Le script n'est pas signé : sans `-ExecutionPolicy Bypass`, Windows le refuse.
5. À la main, en administrateur : la même ligne. Journal : `C:\Windows\Temp\nscp-phare.log`.

Un message de la fiche dit où une lecture échoue : port fermé, pas de réponse, connexion coupée (adresse non
autorisée), mot de passe refusé (les agents récents répondent alors « Bad request »).

## 8. Annuaire et connexion des exploitants

`annuaire` en **LDAPS** (indispensable dans le conteneur : pas d'ADSI sous Linux). Avec `auth.actif`, on se connecte
avec son compte du domaine ; `auth.groupe` restreint l'accès à un groupe ; chaque action est signée du nom de
l'exploitant dans le journal.

- **Compte de service** : il ne fait que lire l'annuaire (ordinateurs, sites) ; prenez un compte dédié, utilisateur
  simple, sans autre usage. Son mot de passe est gardé dans `donnees/config-assistant.json` (ou `config.json`),
  lisible par son seul propriétaire. L'essai de l'assistant vérifie votre compte **et** le compte de service.
- **Exiger la connexion plus tard** (assistant terminé sans cocher la case) : `"auth": { "actif": true }` dans
  `config.json`, puis redémarrez Phare. Une case laissée vide dans l'assistant n'éteint pas ce que `config.json` allume. Les choix de chacun (graphes, ronds de la vue d'ensemble, chiffres de Sécurité, présentation des pages, décor et
prénom de l'encart « Bonjour ») sont gardés par compte (`donnees/preferences.json`).
- **Météo de l'encart « Bonjour »** : le serveur lit le temps qu'il fait chez Open-Meteo (service gratuit, sans clé ni
  compte) tous les quarts d'heure ; il lui faut une sortie HTTPS vers `api.open-meteo.com`. Le lieu se règle dans
  `config.json` : `"meteo": { "actif": true, "lieu": "Quimper", "latitude": 47.996, "longitude": -4.102 }` (Quimper par
  défaut) ; `"actif": false` coupe la lecture. Les navigateurs n'appellent rien d'extérieur.

## 9. HTTPS

Phare parle HTTP ; mettez un mandataire inverse HTTPS devant (nginx, Traefik…) et déclarez son adresse dans
`auth.mandataires` (Phare lit alors l'adresse réelle du client dans `X-Forwarded-For`) ; avec `auth.httpsSeulement`,
ce qui n'arrive ni par ce mandataire ni par la boucle locale est renvoyé vers `auth.adresseHttps` (un ancien favori
en `http://…:8777` ne fait plus passer les mots de passe en clair).

Avec un mandataire sur le même hôte, fermez aussi le port 8777 au réseau local : `outils/serveur/phare-port-8777.service`
(une règle iptables posée au démarrage ; remplacez `ens192` par l'interface du serveur — la marche à suivre est en tête
du fichier). Le mandataire, lui, joint Phare par `127.0.0.1`.

Si le mandataire est un conteneur sur un réseau Docker, mettez Phare sur ce réseau
(`docker-compose.proxy.exemple.yml`) : le mandataire le joint par `phare:8777`, le port 8777 n'est publié nulle part
(le service iptables est alors inutile) et `auth.mandataires` reçoit le sous-réseau de ce réseau Docker
(`docker network inspect <réseau>`).

## 10. Mode télé

Le bouton **Mode télé** (ou `?tele=1` dans l'adresse) affiche Phare en plein écran pour un mur ou une télé : scènes
qui tournent, alertes en grand, fenêtre « hors service » ; la nuit, l'écran s'éteint.

- La télé n'a pas de compte : son **adresse IP** est autorisée en lecture seule, sans connexion, dans
  **Réglages › Télé** (pris en compte tout de suite, sans redémarrer). Une télé en mode télé qui tombe sur l'écran de
  connexion y est proposée : « Autoriser » d'un clic — c'est le cas quand elle change d'adresse. `auth.lectureLibre`
  dans `config.json` reste lu aussi. Une réservation DHCP évite qu'elle change d'adresse.
- Les **ronds** de l'écran « Tout fonctionne » se choisissent au même endroit (**Ronds affichés**) : les ajouter, les
  retirer, changer leur ordre, 8 au plus. Sans choix, la télé montre les sites, les serveurs, le Wi-Fi et les switchs
  UniFi, et les conteneurs.
- Le **paysage** de ce même écran aussi : « Littoral » (dessiné) ou « Panorama » (une image par moment).
- `noms.lieuTele` du profil réseau (« la DG », « l'accueil »…) : si Phare ne répond plus à la télé, elle affiche
  « <lieu> est peut-être coupé du réseau » et ce qu'il faut vérifier ; `noms.serveurPhare` et
  `noms.outilConteneurs` y sont cités aussi.

## 11. Facultatif

- **Courriel, Teams, résumé du matin** : Réglages › Canal (relais SMTP, webhooks, destinataires, essais).
- **GLPI** (`glpi` : `url`, `appToken`, `userToken`) : postes, logiciels à mettre à jour, BitLocker.
- **UniFi** (`unifi`) : bornes, switchs, clients, branchements, et le SSID et les débits de chaque client (vue
  « Branchements » du plan d'un site) — rien d'autre à installer. Le même compte (lecture seule suffit) sert à la
  **conformité Wi-Fi** (Sécurité › Wi-Fi) : chaque matin à 06:30, les réseaux Wi-Fi, réglages et radios de tous les
  sites du contrôleur, sans aucun champ secret (`donnees/wifi-lecture.json`) ; le site modèle et les valeurs
  attendues choisies réglage par réglage se règlent dans la page (`donnees/wifi-modele.json`).
- **Baux DHCP** (serveur DHCP Windows) : `outils/dhcp/Installer-Phare-Baux-DHCP.ps1` sur le serveur DHCP pousse ses
  baux vers Phare (`dhcp.jeton` dans `config.json`, le même jeton dans le script ; `-Phare https://votre-phare`).
- **Conteneurs Docker** (onglet Sécurité › Conteneurs, tuile Docker de l'accueil) : sur l'hôte Docker, depuis
  `outils/conteneurs/`, **`sudo sh installer-versions-conteneurs.sh`** — une seule commande pose les deux tâches (voir
  le récapitulatif ci-dessous) ; `--donnees /chemin/de/phare/donnees` si le dossier n'est pas trouvé seul. Relancer le
  même script met à jour ; `--retirer` enlève tout. Phare fait reconnaître les fichiers JavaScript par jsDelivr (leur
  empreinte) et demande les failles connues à OSV.dev : seuls partent une empreinte, un nom et une version.
- **Référentiel documenté** : `outils/Importer-Referentiel.ps1` lit un schéma réseau HTML d'un format précis
  (celui du parc d'origine) — à adapter pour un autre document.

## 12. Récapitulatif : ce qui tourne autour de Phare

Phare lui-même tient dans son conteneur et n'a besoin de **rien d'autre** pour superviser le réseau. Ce qui suit est
facultatif : chaque élément ajoute une source d'information. Tout est dans le dépôt.

| Où | Quoi | Quand | Sans lui | Mise en place |
|---|---|---|---|---|
| Hôte Docker (root) | **Liste des conteneurs** — `/usr/local/sbin/phare-conteneurs` → `donnees/conteneurs.json` | toutes les 15 s (`/etc/cron.d/phare-conteneurs`) | pas de vue des conteneurs, ni d'alerte quand l'un s'arrête ou redémarre en boucle | `sudo sh outils/conteneurs/installer-versions-conteneurs.sh` |
| Hôte Docker (root) | **Versions et bibliothèques** des conteneurs — `/usr/local/sbin/phare-versions-conteneurs` → `donnees/conteneurs-versions.json`, `conteneurs-bibliotheques.json` | toutes les 6 h, et toutes les 2 min les conteneurs recréés (`/etc/cron.d/phare-versions-conteneurs`) | versions d'après les étiquettes des images seulement, pas de bibliothèques | la même commande |
| Hôte Docker (root) | **Port 8777 fermé au réseau local** — service systemd `phare-port-8777` | au démarrage | Phare reste joignable en HTTP clair à côté du HTTPS | § 9, `outils/serveur/phare-port-8777.service` |
| Serveur DHCP Windows | **Baux DHCP** poussés vers Phare — tâche planifiée | toutes les 15 min | noms des appareils sans DNS moins bien reconnus | § 11, `outils/dhcp/Installer-Phare-Baux-DHCP.ps1` |
| Serveurs Windows (GPO) | **Agent NSClient++** | au démarrage (installation, mise à jour) | pas de mémoire, disques, services des serveurs | § 7, `outils/nsclient/Installer-NSClient.ps1` |

Tout cela se voit dans la page : **Réglages › Tâches planifiées** — la crontab et les services de l'hôte (relus toutes
les deux minutes par le lecteur du serveur), l'envoi des baux DHCP, les travaux de Phare, avec la dernière exécution, sa
durée, son résultat et la prochaine. Chaque tâche de l'hôte y dépose son compte rendu (`donnees/tache-*.json`), et le
lecteur l'inventaire de ce qui concerne Phare (`donnees/taches-hote.json` : les seuls `/etc/cron.d/phare-*`, les lignes
« phare » des crontabs, les services `phare-*`). En ligne de commande : `ls /etc/cron.d/phare-* /usr/local/sbin/phare-*`
et `systemctl status phare-port-8777`. Les tâches lisent Docker sans rien y changer (`docker ps`, et `docker exec` de
commandes de version seulement) et n'écrivent que dans `donnees/` de Phare.

## 13. Sauvegarder, mettre à jour

- **Sauvegarder** `config.json` et `donnees/` : c'est tout l'état de Phare (y compris les choix faits dans la page :
  site modèle et réseaux suivis du Wi-Fi `wifi-modele.json`, réseaux rangés `sites-ajoutes.json` ou ignorés
  `reseaux-ignores.json`, réseaux déjà signalés `reseaux-signales.json`, préférences des comptes, disposition des
  schémas « Branchements » de chaque bâtiment `disposition-branchements.json`).
- **Première mise en service** : pendant 24 heures, Phare apprend en silence les réseaux hors des sites déjà
  présents ; ensuite, seul un nouveau réseau donne une alerte.
- **Mettre à jour** : `git pull`, puis `docker compose restart phare` (ou `docker restart phare`, ou relancer `pwsh`).
  `donnees/` et `config.json` ne sont jamais touchés par une mise à jour du code. Gardez vos adaptations dans des
  fichiers à vous (`docker-compose.local.yml`, `config.json`) plutôt que dans ceux du dépôt : `git pull` reste sans
  conflit. Évitez de redémarrer Phare pendant l'assistant de premier démarrage : le redémarrage tire un nouveau code.
- Santé et réglages : `/api/sante` (collecte, durée des tours et de leurs étapes, commande et requête les plus lentes,
  mémoire), bas de page (version), Réglages.
