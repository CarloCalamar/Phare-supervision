# Phare

> **Installer Phare sur un autre parc : voir [INSTALLATION.md](INSTALLATION.md).** Ce document-ci décrit le
> fonctionnement ; ses exemples d'adresses (10.10.x, routeur en .150…) sont ceux du parc où Phare est né, et se
> règlent désormais dans `donnees/profil-reseau.json` (modèle : `profil-reseau.exemple.json`).

Tableau de bord web de supervision du réseau, des bases de données et de
l'infrastructure de la Fondation Massé-Trévidy — dans l'esprit de Scanopy, mais
adapté au poste (PowerShell 7, pas d'installation, pas de droits administrateur).

Phare **lit** l'Active Directory (sites, sous-réseaux, parc de machines) et
**surveille** l'état des équipements connus (contrôleurs de domaine, passerelles,
serveurs et bases que vous déclarez). Il n'écrit rien dans l'annuaire et n'utilise
que le compte Windows qui le lance.

## Lancer

Double-cliquez sur **`Lancer Phare.cmd`** — le navigateur s'ouvre sur le tableau
de bord. Sinon, en ligne de commande :

```
pwsh -File Phare.ps1 -Ouvrir
```

Adresse : <http://localhost:8777/>. `Ctrl+C` dans la fenêtre pour arrêter.

Pour une **démonstration** : double-cliquez sur **`Lancer Phare (démo).cmd`**
(PowerShell 7 requis ; depuis le ZIP de GitHub, l'extraire d'abord). Tout y est
inventé : une organisation (Association Horizon), douze sites posés sur la carte
du Finistère, une salle serveurs, environ 150 équipements — serveurs, postes,
switchs, bornes Wi-Fi, routeurs, imprimantes, onduleur — dont les mesures suivent
l'heure de la journée, avec 24 heures de courbes dès le lancement. Un scénario de
20 minutes recommence sans fin : à 1 minute le serveur de fichiers ne répond plus
(alerte confirmée trois minutes plus tard, fenêtre « Serveur HS » sur la télé),
il revient à 8 minutes ; à 10 minutes un site entier se tait (« Site coupé »,
fenêtre « Routeur HS »), il revient à 15 minutes. La télé (bouton « Mode télé »)
n'a pas d'écran de nuit en démonstration.

Rien n'est sondé hors de ce poste : chaque fonction réseau refuse, en
démonstration, toute adresse hors de la boucle locale (les refus seraient notés
dans `donnees-demo/demo-refus.log`). La configuration du dossier n'est pas
suivie — ni courriel, ni Teams, ni GLPI, ni annuaire — et les données vivent à
part, dans `donnees-demo/` (le supprimer remet la démonstration à neuf).

Options :

| Option        | Effet                                                            |
|---------------|------------------------------------------------------------------|
| `-Ouvrir`     | ouvre le navigateur au démarrage                                 |
| `-Port 8777`  | change le port d'écoute                                          |
| `-Demo`       | démonstration : parc inventé, **rien n'est sondé hors de ce poste** |

## Ce qu'affiche le tableau de bord

**Au lancement, Phare travaille tout seul :** il affiche aussitôt **« Ce poste »** (la
machine qui l'exécute) avec son OS, son uptime et ses jauges RAM / CPU / disque en
direct, et il **scanne automatiquement** vos sous-réseaux — le vôtre et ceux déclarés
dans `config.json` (par défaut `10.10.1.0/24` Siège Serveurs et `10.10.254.0/24`
DataCenter) — puis **toutes les 2 h** (réglable). Vos machines et serveurs apparaissent
donc seuls, sans rien lancer. Les **alertes** s'affichent en grand **en tête du tableau
de bord**.

- **État général** et compteurs (machines, serveurs surveillés, injoignables, sites, alertes, critiques).
- **Alertes actives** (grande carte en tête) : chaque alerte avec sa raison en clair.
- **Santé de l'infrastructure** : contrôles groupés par catégorie (Annuaire, DNS,
  Réseau, Bases de données, Hyperviseurs, Services…), avec latence et ports testés.
  Un état n'est jamais porté par la couleur seule : chaque pastille a sa forme
  (rond ✓ = OK, carré ! = alerte, triangle ✕ = critique).
- **Sites & sous-réseaux** : lus dans l'Active Directory, complétés par le DHCP
  via `config.json`, et **triés par numéro d'établissement**. La colonne
  Équipements compte **ce que contient l'inventaire pour ce site**, Wi-Fi
  rattaché compris — c'est-à-dire exactement ce que vous obtenez en cliquant
  dessus. Le nombre d'injoignables est un sous-ensemble de ce total.
- **Parc par système** : répartition des machines de l'annuaire par système.
- **Journal des événements** : chaque panne, alerte et rétablissement, horodaté
  (40 derniers, depuis le lancement).
- **Carte** (onglet en haut) : plan des sites autour du cœur réseau, colorés par
  type ; le cœur prend l'état de l'annuaire, du DNS et du réseau. **Cliquez sur un
  site** pour ouvrir le détail de tout ce qui y tourne (postes, téléphones IP,
  bases de données, hyperviseurs, imprimantes, services…), groupé par catégorie.
  Si le site n'a pas encore été relevé, le panneau propose de lancer son relevé.
  Un site déjà relevé porte un anneau et le nombre d'hôtes trouvés.
- **Relevé réseau** (onglet en haut) : vous choisissez un sous-réseau, Phare le
  balaye (ping de chaque adresse, puis sondage des ports des hôtes qui répondent
  et résolution du nom) et liste les machines trouvées avec leur type présumé
  (machine Windows, base de données, hyperviseur, imprimante, téléphone IP,
  équipement réseau…) et les services ouverts. C'est **vous** qui lancez le relevé ;
  rien n'est balayé automatiquement.
- **Machines** (onglet en haut) : l'**inventaire vivant** de toutes les machines
  découvertes, consolidé au fil des relevés et **conservé sur disque**. Recherche et
  filtres (type, état, serveurs surveillés). Cliquez une machine pour son détail
  (état en direct, première/dernière vue, services, site) et activer/couper sa
  **surveillance continue**. Les serveurs (bases, hyperviseurs, contrôleurs de
  domaine, serveurs web, équipements réseau) sont surveillés automatiquement :
  Phare les re-teste en continu et note chaque chute ou rétablissement dans le
  journal. Une ★ marque les machines surveillées. Le détail d'une machine affiche
  ses **métriques** (système, uptime, jauges Mémoire / Processeur / Disque) et ses
  **alertes avec la raison**.
- **Alertes** (onglet en haut) : la liste des alertes actives, chacune avec sa
  gravité (forme + couleur), sa cible et surtout **la raison en clair** —
  « Injoignable (aucune réponse au ping) », « Espace disque faible : C: 4% libre
  (3,2 Go sur 120 Go) », « Mémoire saturée : 94% utilisée », « Non vu depuis 2 j »…
  Cliquez une alerte pour ouvrir la machine. L'état général du tableau de bord
  découle de ces alertes.

### Acquitter une alerte

Comme dans Centreon, le bouton **Acquitter** d'une alerte signale que quelqu'un
la prend en charge. Un petit formulaire s'ouvre par-dessus la page : il rappelle
l'alerte concernée, demande qui intervient (retenu sur le poste, à saisir une
seule fois) et un commentaire facultatif. Échap ou « Annuler » referme.

Une alerte acquittée **reste suivie et reste listée** — rien n'est masqué — mais :

- elle passe en retrait, avec le badge « ✓ acquittée », le nom et l'heure ;
- elle **cesse de peser sur l'état général** : le bandeau ne reste pas rouge
  pour un problème dont on s'occupe déjà ;
- elle descend en fin de liste, derrière les alertes en attente ;
- la grande carte du tableau de bord n'affiche plus que les alertes **en
  attente**, en indiquant combien sont acquittées.

L'acquittement est **levé automatiquement si l'alerte s'aggrave** jusqu'au
critique : c'est une information nouvelle, pas le problème déjà pris en charge.
Le bouton **Réactiver** le retire à la main. Pose et levée sont journalisées.

### Carte groupée par pôle, et référentiel documenté

La carte range les sites **par pôle de rattachement** (Infrastructure, PAPH,
Médico Social, Protection Enfance, Insertion, Autres) : chaque pôle occupe un
secteur, marqué d'un arc coloré portant son nom et son effectif. On voit donc
immédiatement quel pôle est touché. Le nom du pôle est **toujours écrit** —
la couleur ne porte jamais seule l'information — et les teintes basculent sur
la palette adaptée au daltonisme avec le bouton ◉.

Ces pôles viennent du **schéma réseau de la fondation**, importé par :

```
pwsh -File outils\Importer-Referentiel.ps1
```

L'outil lit `schema_reseau_FMT_2026.html` et écrit `donnees\referentiel.json` :
pôle de chaque site, passerelle attendue, type de liaison WAN (PLUG, FTTH, 4G),
IPBX de rattachement, box, numéros de série du routeur et du switch, plus les
79 serveurs documentés avec leurs rôles et les IP publiques. Relancez-le quand
le schéma évolue, puis redémarrez Phare.

Le fichier est **facultatif** : sans lui, Phare fonctionne à l'identique et
répartit les sites entre « Infrastructure » et « Autres ».

### Être prévenu par courriel

Un tableau de bord ne sert qu'à qui le regarde. Phare sait envoyer un courriel,
mais **il ne le fait pas tant que la section `courriel` de `config.json` n'est
pas renseignée et `actif` mis à `true`** :

```json
"courriel": {
  "actif": true,
  "serveur": "smtp.exemple.local", "port": 25, "tls": false,
  "utilisateur": "", "motDePasse": "",
  "de": "phare@exemple.fr",
  "destinataires": ["informatique@exemple.fr"],
  "regroupementMinutes": 5,
  "adresseInterface": "http://phare.exemple.local:8777/"
}
```

Trois garde-fous, parce qu'une supervision qui inonde la boîte aux lettres finit
filtrée, et ne sert alors plus à rien :

- seules les **transitions** sont notifiées (apparition, aggravation, retour à
  la normale), jamais l'état courant répété ;
- elles sont **regroupées** : un message par fenêtre de quelques minutes. Une
  coupure de site fait donc **un** courriel, pas dix-huit ;
- une alerte **acquittée ou mise en silence ne déclenche rien** : quelqu'un s'en
  occupe déjà.

L'envoi se fait dans un fil séparé — un serveur SMTP lent ne ralentit jamais la
collecte — et chaque envoi, réussi ou non, est inscrit au journal.

### Écarts avec le schéma réseau

Quand `donnees\referentiel.json` est présent, Phare compare en continu ce qu'il
relève à ce que le schéma décrit :

- les **rôles** documentés (AD, DHCP, DNS, WSUS, RADIUS, Backup…) apparaissent
  sur la fiche de la machine et dans la colonne *Rôles* des serveurs ;
- un équipement figurant au schéma est **mis sous surveillance automatiquement**
  (sauf si vous l'avez explicitement décoché) ;
- la carte **Écarts avec le schéma** liste les serveurs documentés jamais
  relevés et les machines relevées que le schéma ignore ;
- les **ports ouverts absents du schéma** sont indiqués sur la fiche machine.
  Seuls les **services sensibles** (base de données, bureau à distance, Telnet,
  FTP, VNC) déclenchent une alerte : un écart anodin — 139 à côté de 445, 515 et
  631 sur une imprimante — ne mérite pas qu'on se déplace, et noierait les vrais.

### Renommer un site

Les établissements changent de nom ; l'annuaire et le DHCP gardent longtemps
l'ancien. Ouvrez le **plan d'un site** (clic sur un site de la carte ou du
tableau) puis **Renommer**.

Le nom saisi **prime sur celui que Phare déduit** et s'applique partout : carte,
plan, colonne « Site » du tableau des machines. Il est conservé au redémarrage
et **n'est pas écrasé** quand l'annuaire est relu. Le bouton *Revenir au nom
automatique* annule le renommage. Chaque changement est inscrit au journal.

Stocké dans `donnees\sites.json`, et non dans `config.json` : c'est un choix
d'exploitation, pas une déclaration de configuration.

### Durée de conservation

Phare efface tout seul ce qui est trop vieux. Section `retention` de
`config.json` :

| Clé | Défaut | Ce qui est effacé |
|---|---|---|
| `journalJours` | 365 | événements et transitions d'alerte du journal |
| `historiqueJours` | 400 | points de mesure des courbes |

La purge du journal passe **au démarrage puis une fois par jour** ; elle est
journalisée (« Conservation : N événements de plus de 365 jours effacés »).
Mettre `0` conserve sans limite.

À noter : `alertes.json` ne contient que les alertes **actives** — une alerte
close en disparaît aussitôt, elle ne s'y accumule donc jamais. C'est le journal
qui garde la trace des incidents passés, et c'est lui qui est élagué.

Une ligne de journal dont la date est illisible est **conservée** : on n'efface
pas à l'aveugle. L'élagage lit les dates par expression régulière plutôt que de
relire chaque ligne en JSON — mesuré à 0,1 s pour 29 000 lignes, contre
plusieurs minutes autrement.

### Une liaison coupée ne fait qu'une alerte, pas dix-huit

Quand le lien d'un site tombe, tout ce qui est derrière devient injoignable.
Plutôt qu'un mur d'alertes où le coupable est noyé, Phare **rattache chaque
machine à son amont** d'après la convention d'adressage (routeur `.150`
au-dessus du switch maître `.231`) et ne publie que la racine :

> **Site Massé coupé : le routeur 10.10.8.150 ne répond plus — 18 équipements
> derrière lui sont injoignables**

Les machines absorbées ne disparaissent pas de l'inventaire : elles cessent
seulement de produire chacune leur alerte. C'est le parent/enfant de Centreon,
mais **déduit tout seul** : il n'y a rien à déclarer. Mesuré sur un site complet
hors service : **21 alertes deviennent 3**.

### Mettre une machine en silence pendant une intervention

Dans la fiche d'une machine, **Mettre en silence** suspend ses alertes pour une
durée choisie (1 h à 3 jours), avec un motif. L'alerte reste suivie et listée,
marquée « ⏸ en silence », mais ne pèse plus sur l'état général — une coupure
volontaire ne doit pas peindre le tableau en rouge, sinon on apprend à ignorer
la couleur. Le silence **expire tout seul**, survit à un redémarrage
(`donnees\silences.json`), et la pose comme la levée sont journalisées.

### Exporter l'inventaire

Le bouton **Exporter en CSV** de l'onglet Machines produit l'inventaire complet :
adresse, nom, type, site, sous-réseau, rôle réseau, état, mémoire, processeur,
volume le plus plein, modèle SNMP, ports actifs, services, première et dernière
vue. Le fichier s'ouvre **directement dans Excel en français** — séparateur
point-virgule et marque d'ordre des octets — ce qui a été vérifié en l'ouvrant
réellement : 22 colonnes séparées, accents corrects, nombres vus comme nombres.

### Pourquoi Phare n'alerte pas au premier ping raté

Un ping raté n'est pas une panne. Avant de déclarer une machine injoignable,
Phare exige **deux cycles de surveillance consécutifs en échec**, et chaque
cycle en échec est lui-même **confirmé par une seconde salve** plus patiente,
lancée sur les seules machines qui n'ont pas répondu.

C'est ce qui évite les alertes qui s'ouvrent et se referment toutes seules une
minute plus tard. Réglages dans `config.json`, section `surveillance` :

| Clé | Défaut | Rôle |
|---|---|---|
| `cadenceSec` | 30 | intervalle entre deux tours de surveillance |
| `delaiPingMs` | 1500 | délai d'attente du premier passage |
| `delaiConfirmationMs` | 2500 | délai de la salve de confirmation |
| `echecsAvantAlerte` | 2 | tours consécutifs en échec avant de déclarer injoignable |
| `maxHotes` | 400 | nombre maximum de machines surveillées par tour |

**Liaison instable.** Une machine qui bascule sans arrêt n'est pas en panne :
son lien est mauvais. Au-delà de `alertes.basculesParHeure` (4 par défaut)
changements d'état en une heure, Phare remplace l'alerte « injoignable » par
**« Liaison instable : N changements d'état en une heure »** — ce qui oriente
vers le bon diagnostic au lieu d'empiler des alertes sans objet.

### Graphiques d'évolution

Un instantané ne dit pas si un disque **se remplit** ou si une charge **dérive**.
Phare conserve donc l'historique de chaque mesure réussie et le trace.

- **Fiche d'une machine** → section **Évolution**, avec le choix de la période
  (24 h / 7 jours / 30 jours / 1 an) : remplissage du volume le plus plein,
  processeur, mémoire, et pour un switch le nombre de ports actifs. Les seuils
  d'alerte apparaissent en trait tireté, la valeur du moment et la tendance
  (« ↗ en hausse de 7 % ») sont écrites en toutes lettres à côté de la courbe,
  avec min / moyenne / max. Survolez la courbe pour lire une valeur précise.
- **Tableau de bord** → bandeau **Évolution du parc** : machines injoignables,
  alertes en attente, machines sans métriques, machines découvertes.

Les courbes sont dessinées en SVG par Phare lui-même : **aucune bibliothèque
externe**, l'outil reste utilisable sur un intranet coupé d'Internet.

**Où c'est stocké.** `donnees\historique\<ip>.csv`, un fichier par machine, plus
`_parc.csv`. Le détail des dernières 48 h est conservé tel quel, les 30 jours
suivants sont résumés heure par heure, au-delà jour par jour, et plus rien après
400 jours : un fichier se stabilise autour de 700 lignes au lieu de grossir de
288 lignes par jour. La compaction tourne toute seule, un fichier à la fois.

Une machine dont l'agent n'autorise pas encore Phare n'aura **pas** d'historique :
il n'y a rien à mesurer. C'est le même sujet que « sans métriques » ci-dessous.

### Pourquoi « sans métriques » n'est pas une alerte

Une machine que Phare n'a **jamais** réussi à mesurer n'est pas en panne : son
agent NSClient++ n'autorise simplement pas encore l'adresse de Phare (`allowed
hosts`). En faire une alerte noyait les vrais incidents sous des dizaines de
lignes identiques. Ces machines sont donc comptées dans l'indicateur **« sans
métriques »** du tableau de bord — un reste à déployer, pas une panne.

En revanche, une machine qui **remontait** ses métriques et ne les remonte plus
déclenche bien une alerte, avec la date de la dernière mesure réussie.

### Un clic se voit tout de suite

Phare fait le tour de son réseau en boucle (relevé, UniFi, alertes…), 5 à 25 secondes
par tour. Une commande — prendre en charge, renommer — attendait la fin du tour en
cours, puis la relecture de la page : 12 à 25 secondes. Elle est désormais traitée
entre deux étapes du tour, l'état est republié aussitôt, et la page, qui connaît le
numéro de sa commande, se met à jour dès que le serveur l'a prise en compte : moins
d'une seconde le plus souvent (mesuré sur un tour de 10 s : 2 s en médiane au lieu
de 14,5 s).

Ce qui attend le réseau ne bloque plus le tour : un pas du relevé (2 à 7 s), la
lecture du contrôleur UniFi (3 à 4 s) et la relecture de l'annuaire (8 s) se font
dans des **ouvriers permanents** — un espace d'exécution chacun, ses fonctions
chargées une fois — dont le tour reprend le résultat quand il est prêt. Le tour ne
fait plus que calculer, et une commande n'attend jamais qu'une machine réponde.
La première lecture de l'annuaire, au démarrage, reste dans le tour : sans la
liste des sites, tout le parc passerait pour « hors des sites ».

Côté serveur web, même principe : il sert une requête à la fois, et l'historique
des incidents (jusqu'à 5,5 s de calcul, demandé par l'accueil, la fiche d'une
machine, les lignes d'alerte et la télé) faisait attendre tout le reste. Un
**ouvrier web** le calcule et répond lui-même ; le serveur passe aussitôt à la
requête suivante. `/api/sante` donne la requête la plus lente des dix dernières
minutes.

### Un nouveau réseau, une alerte — mais pas d'avalanche

Un sous-réseau qu'aucun site ne couvre (un établissement qui ouvre, un VLAN ajouté)
est vu par le contrôleur UniFi, GLPI ou les voisins LLDP bien avant qu'on pense à le
déclarer. Phare le liste (Vue d'ensemble › Réseau › Réseaux hors des sites) et,
s'il est **nouveau**, en fait une alerte : il ne faut pas avoir à savoir où regarder.
Deux gardes contre le bruit : à la mise en service, Phare **apprend 24 heures en
silence** les réseaux déjà là (sinon chacun aurait sonné d'un coup) ; et un réseau
ne compte qu'avec 2 adresses au moins ou un équipement réseau — pas le téléphone
d'un invité réglé à la main. Ce qui a été signalé est gardé sur disque : un
redémarrage ne fait rien resonner. L'alerte s'efface dès que le réseau est rangé.

### Conformité Wi-Fi : comparer à un site modèle

Trouver « le réglage qui diffère » à la main dans 41 sites UniFi est impossible.
Chaque matin, Phare lit les réglages Wi-Fi de tous les sites (sans aucun secret)
et les compare à un **site modèle** choisi dans la page. Les codes du contrôleur
sont écrits en clair (« activé, chaque jour à 05:00, sur 2,4 + 5 GHz »). On coche
les **réseaux suivis** (le Wi-Fi interne) : eux seuls comptent, avec les réglages
du site, qui valent pour tous ses réseaux ; les autres SSID sont repliés. C'est
une information, pas une alerte : rien n'est changé dans UniFi.

Chaque réglage dit en clair ce qu'il fait (UAPSD : « économie d'énergie des
appareils ») et **où il se règle** dans le contrôleur. Sans site modèle, ou pour s'en écarter, la **valeur
attendue** se choisit réglage par réglage dans la page ; la comparaison est refaite
aussitôt et la page l'affiche dans les secondes qui suivent.

### Branchements : le schéma de baie de chaque bâtiment

Le plan d'un site garde sa présentation, et un bouton **Branchements** montre le
bâtiment comme un schéma de baie. Chaque switch y est en façade, port par port,
aux couleurs de ses VLAN (natif et étiquetés, lus en SNMP ou au contrôleur UniFi).
Les autres équipements de baie (routeurs, serveurs, NAS, onduleurs) sont en cartes,
et des câbles tirés d'un port à l'autre portent une pastille numérotée et le débit.
Dessous, le tableau des liaisons indique si les VLAN sont les mêmes aux deux bouts,
et un second tableau donne les ports du switch choisi, avec ce qui y est branché.
La disposition se fait à la souris : déplacer les équipements, ajouter des
**baies** (encarts nommés que l'on dimensionne, et qui emmènent leur contenu).
Elle est commune à tous, gardée par bâtiment (`donnees/disposition-branchements.json`).
Les liaisons, elles, se relisent toutes seules et suivent les équipements.

### SNMP par défaut : un seul bloc, l'urgent d'abord

Un appareil qui répond encore à « public » ou « private » se compte par dizaines :
une alerte chacun serait une avalanche. C'est donc une information, dans Sécurité ›
Mises à jour et hygiène, et en **un seul bloc** (il y en avait trois : deux lignes
de compte et la liste). En tête, ce qui est à corriger d'abord : les équipements
réseau, où « public » donne souvent aussi l'écriture, et les copieurs qui acceptent
« private », qui permet de les reconfigurer. Ensuite, les imprimantes en « public »
seul — le réglage d'usine, en lecture seule, moins urgent. Pour chaque famille : la
marche à suivre et la liste, un clic menant à la fiche de l'appareil.

### SNMPv3 : savoir où la bascule est possible

Phare lit encore les équipements en SNMP v1/v2c, où la communauté passe en clair.
Pour préparer la bascule, il demande chaque jour à chaque équipement s'il parle
SNMPv3 : une simple demande de découverte, sans identifiant ni secret (onduleurs et
équipements UniFi exceptés). Le bloc **SNMPv3** de Sécurité › Mises à jour et
hygiène compte les équipements prêts, modèle par modèle. La version employée est
affichée partout : colonne **SNMP** du tableau des machines, fiche, cartes du suivi
rapproché et du plan, bulle des Branchements (« v2c · v3 prêt », « v1 », « UniFi »).
Ne retirez pas la communauté v2c tant que Phare ne lit pas en v3 : il perdrait
l'équipement.

### Les chiffres de Sécurité, au choix

Les chiffres du haut de Sécurité se choisissent comme les ronds de la vue
d'ensemble : chacun regarde ce qui le concerne (BitLocker, Wi-Fi, certificats,
SNMP…), 8 au plus, dans l'ordre voulu. Le choix est gardé par compte ; sans
connexion, dans le navigateur, puis versé au compte à la première connexion. Un
chiffre sans donnée (pas de contrôleur UniFi, pas de lecteur de conteneurs) ne
s'affiche pas.

## Mettre Phare en conteneur (Docker Compose)

Les fichiers sont fournis : `Dockerfile`, `docker-compose.yml`, `config.exemple.json`.

```bash
cp config.exemple.json config.json      # puis renseignez agent.motDePasse et vos sites
docker compose up -d
# interface : http://<ip-du-serveur>:8777/
```

**Ce qui fonctionne dans le conteneur** : découverte réseau (ping + ports), métriques
via les **agents NSClient++**, supervision **SNMP** des switchs, moteur d'alertes,
persistance, interface web. C'est l'essentiel de la supervision.

**Ce qui ne fonctionne pas** (ce sont des interfaces propres à Windows) :

| Perdu sous Linux | Conséquence | Contournement |
|---|---|---|
| Lecture de l'**Active Directory** | Pas de liste automatique des sites, pas d'OS par machine | Déclarez vos sites dans la section **`sites`** de `config.json` (Phare bascule dessus tout seul) |
| **WMI/CIM** | Pas de « Ce poste », pas de repli WMI | Sans objet : les métriques viennent des agents |
| `Resolve-DnsName` | Pas de contrôle DNS | Les autres contrôles restent actifs |

**Deux points à ne pas rater :**

1. **L'écoute.** En conteneur il faut écouter sur toutes les interfaces, pas sur
   `localhost` : c'est déjà le cas via `-Ecoute http://+:8777/` dans le `Dockerfile`
   (et `"ecoute"` dans `config.json`). Sous Windows, `http://+:` exige en plus une
   réservation : `netsh http add urlacl url=http://+:8777/ user=DOMAINE\compte`.
2. **L'adresse source change.** Les agents NSClient++ (`allowed hosts`) et les ACL
   SNMP des switchs n'autorisent qu'une IP précise. En `network_mode: host`, c'est
   l'IP du serveur qui héberge le conteneur : elle doit être autorisée, sinon tout
   restera muet.

Le ping a besoin des sockets ICMP : `cap_add: [NET_RAW]` est déjà dans le
`docker-compose.yml` (une variante par `sysctl` y est commentée).

## Métriques et switchs — ce qu'il faut savoir

- **Serveurs Windows (RAM, disque, OS, CPU)** : collectés sans agent, par WMI/CIM.
  Phare interroge en **DCOM** (le compte Windows qui le lance). Pour que ça marche
  sur un serveur **distant**, ce compte doit avoir le **droit d'interrogation WMI à
  distance** et le pare-feu de la cible doit laisser passer **DCOM/RPC (port 135 +
  plage RPC)** — c'est en général un droit d'administration sur le serveur. Sans
  ces droits, la machine reste surveillée (ping) mais affiche « Métriques
  indisponibles : Accès refusé » (c'est normal, pas une panne).
- **Switchs / équipements réseau** : interrogés en **SNMP v2c** (nom, description,
  uptime, nombre de ports et ports actifs). Renseignez la **communauté**
  (`snmpCommunaute` dans `config.json`). Validé sur le parc : switchs HP/HPE
  ProCurve 2530 — modèle, uptime et grille des ports remontent correctement.
  La plupart des équipements filtrent par adresse source : un switch qui ne
  répond pas doit d'abord autoriser l'adresse de Phare.

### Comment Phare décide de ce qu'est un équipement

La convention d'adressage du parc (`.150` routeur, `.231` switch maître,
`.232`–`.237` switchs secondaires) est un **indice**, jamais une preuve : à la
DG, `10.10.1.234` est un NAS. Phare tranche donc par ordre de fiabilité
décroissante, et ne retient l'adresse qu'en dernier recours :

1. **le classement manuel**, s'il y en a un — il n'est jamais recalculé, et il
   commande aussi la façon d'interroger la machine ;
2. **ce que l'équipement dit de lui-même en SNMP** (`sysDescr`) — un Synology
   s'y reconnaît comme un NAS, une JetDirect comme une imprimante ;
3. **le nom de l'hôte** — `nasdg`, `nas2`, `srv-nas1` sont des NAS ;
4. **l'annuaire Active Directory** — le système déclaré ;
5. **l'empreinte des ports TCP** ouverts ;
6. **l'adresse**, seulement si rien de ce qui précède n'a tranché.

Le rôle réseau (routeur / switch maître / switch) reste attaché à l'adresse et
sert au **plan du site**, qui place le routeur en amont, le switch maître en
tête, puis les secondaires. Un équipement de la plage qui se révèle être autre
chose garde donc sa place dans la topologie sans être étiqueté « switch ».

Si Phare se trompe malgré tout, le menu **catégorie** de la fiche machine
reclasse à la main, définitivement.
- **Seuils d'alerte** réglables dans `config.json` (section `alertes`) : `disqueAlertePct`
  (10), `disqueCritiquePct` (5), `ramAlertePct` (90), `ramCritiquePct` (97),
  `cpuAlertePct` (95), `nonVuJours` (3). Section `metriques` : `cadenceSec` (300 = toutes
  les 5 min), `concurrence`, `delaiSec`.

Boutons en haut à droite : thème **clair / sombre / auto** (◐), **couleurs adaptées
au daltonisme** (◉, palette mesurée), **réduction des animations** (⏸). Le choix est
retenu dans le navigateur. On peut aussi forcer par l'URL : `?t=d` (sombre),
`?t=c` (clair), `?cb=1` (daltonien).

## Configuration — `config.json`

Créé au premier lancement. Les contrôleurs de domaine et les passerelles du poste
sont surveillés automatiquement ; ajoutez vos serveurs et bases dans `cibles` :

```json
{
  "rafraichissementSecondes": 10,
  "cibles": [
    { "categorie": "Bases de données", "libelle": "SQL Siège", "hote": "10.10.1.10", "ports": [1433], "critique": true },
    { "categorie": "Hyperviseurs",     "libelle": "Proxmox HDS", "hote": "10.10.245.5", "ports": [8006] },
    { "categorie": "Services",         "libelle": "Portail intranet", "hote": "10.10.1.20", "ports": [443] }
  ]
}
```

- `categorie` : regroupe la cible dans le tableau de bord (texte libre).
- `ports` : ports TCP à vérifier (facultatif ; sans ports, seul le ping est fait).
- `critique` : si vrai, une cible injoignable passe l'état général en « critique ».

Modifiez le fichier puis relancez Phare.

## Portée de la version 1

En place : inventaire (annuaire), carte des sites (cliquable, colorée selon l'état
réel des hôtes relevés), relevé réseau à la demande, **inventaire des machines
persistant**, **surveillance continue des serveurs**, journal persistant. Les
relevés, le magasin de machines et le journal sont **conservés sur disque** (dossier
`donnees\`) et rechargés au démarrage. Suite possible :

- tendances et disponibilité sur 24 h / 7 j (graphes) ;
- alertes par courriel quand un serveur critique tombe ;
- enrichissement des machines par le système d'exploitation de l'annuaire.

Le dossier `donnees\` contient `hotes.json` (inventaire des machines),
`reseaux\*.json` (résultats de chaque relevé) et `journal.jsonl` (événements).
Supprimez-le pour repartir d'une base vierge.

**Le relevé en pratique.** Pour l'essayer sur le vrai réseau : lancez `Lancer Phare.cmd`
(sans « démo »), onglet **Relevé réseau**, choisissez un sous-réseau (ex. `10.10.8.0/24`),
puis **Lancer le relevé**. Un `/24` prend ~15 à 25 s ; la supervision continue de
tourner pendant ce temps. Le balayage est plafonné à 1024 adresses (au-delà, il est
tronqué). Les ports 135 et 445 apparaissent sur beaucoup de machines Windows : c'est
normal.

## Pour mémoire

- Prévu pour **PowerShell 7** (`pwsh`). Testé sur le poste `PO01SI04`, domaine `FMT.local`.
- Servi en **intranet** (sans point dans le nom d'hôte) → zone de sécurité 1, aucun blocage Windows.
- Aucune ressource externe (ni CDN, ni police web) : fonctionne hors ligne.
