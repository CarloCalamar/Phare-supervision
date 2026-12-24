# Guide d'utilisation de Phare

Pour l'équipe qui s'en sert au quotidien : comment Phare fonctionne, où trouver l'information, où se règle quoi.
Pour l'installer, voir [INSTALLATION.md](INSTALLATION.md).

---

## 1. En deux mots

Phare surveille le réseau en continu et signale ce qui ne va pas : une machine qui ne répond plus, un disque qui se
remplit, une liaison coupée, un logiciel à risque, un avis du CERT-FR qui concerne le parc.

Tout se consulte dans une page web. **Rien à installer sur les postes**, sauf l'agent NSClient++ sur les serveurs
Windows dont on veut les mesures.

La lecture peut être libre. **Pour agir, il faut être connecté** (bouton « Se connecter », en bas du menu) avec un
compte de l'annuaire membre du groupe choisi à l'installation. Agir, c'est par exemple prendre en charge, renommer,
oublier ou changer un réglage.

---

## 2. D'où viennent les informations

| Source | Ce qu'elle apporte | Rythme |
|---|---|---|
| **Relevé réseau** | Balaye les sous-réseaux des sites de l'annuaire. Pour chaque machine : si elle répond, ses ports ouverts, son nom, son fabricant (d'après l'adresse MAC). Phare en déduit son type : serveur, PC, imprimante… | toutes les 2 h |
| **Surveillance** | Ping des machines surveillées : serveurs, équipements importants, machines épinglées. Phare ne lance l'alerte qu'après deux échecs confirmés, pas au premier ping raté. | toutes les 30 s |
| **Agent NSClient++** | Serveurs Windows : processeur, mémoire, disques, services. Port 12489, chiffré. | toutes les 5 min |
| **SNMP** | Switchs, routeurs, imprimantes, onduleurs : ports, débits, erreurs, consommables, batterie. | en continu |
| **UniFi** | Switchs et bornes UniFi, clients Wi-Fi, et sur quel port ou quelle borne se trouve chaque machine ; le SSID et les débits ↓/↑ de chaque client, le débit des bornes et des switchs (vue « Branchements »). Les **échecs de connexion Wi-Fi** de chaque appareil sur 24 h (clé WPA refusée, refus RADIUS, pas d'adresse DHCP…) : dans sa fiche, et une alerte « à surveiller » pour un appareil bloqué (10 échecs ou plus, aucune connexion réussie) ou instable (30 échecs ou plus, le dernier il y a moins d'une heure) — sauf sur le Wi-Fi des usagers et des invités, et pour les adresses MAC tirées au hasard (téléphones). Chaque matin, les réglages Wi-Fi de chaque site (Sécurité › Wi-Fi). | toutes les 2 min ; échecs Wi-Fi : toutes les 5 min ; réglages Wi-Fi : chaque jour à 06:30 |
| **Ping du parc** | Toutes les machines que la surveillance ne pingue pas (non surveillées, appareils UniFi) : temps de réponse, gigue et pertes, en courbes dans leur fiche. Sans alerte. Un appareil qui ne répond jamais au ping depuis le serveur n'a pas de courbe. | chaque machine toutes les minutes environ, un point toutes les 5 min |
| **GLPI** | Fiche des postes : système, numéro de série, logiciels, dernier utilisateur (champ « Contact »). | toutes les 3 h |
| **Annuaire (LDAPS)** | Sites et sous-réseaux, noms des machines, connexion à la page. | au démarrage, puis régulièrement |
| **DHCP** | Baux du serveur DHCP, si le petit script `outils/dhcp` y est installé. | à chaque envoi du script |
| **CERT-FR** | Avis de sécurité, rapprochés des logiciels et versions présents sur le parc. | toutes les heures |
| **Services en ligne** | État de Microsoft 365 et d'autres services externes. | toutes les 5 min |
| **Conteneurs Docker** | Le lecteur installé sur l'hôte Docker : versions des logiciels de chaque conteneur, et ses bibliothèques (JavaScript, PHP). Les fichiers sans nom de version sont reconnus par jsDelivr d'après leur empreinte ; les failles connues viennent d'OSV.dev. | toutes les 6 h, et dans les 2 min pour un conteneur recréé ; failles : chaque jour |

Pour reconnaître les équipements, Phare s'appuie aussi sur le **profil réseau** : les conventions d'adressage du
parc (« le routeur d'un site est en .150 », « les switchs sont entre .231 et .240 »…). Ces conventions se règlent
une fois, dans l'assistant d'installation ou dans `donnees/profil-reseau.json`.

---

## 3. Lire une pastille

| Pastille | Signification |
|---|---|
| Rond vert | Répond, rien à signaler. |
| Carré orange | Une alerte. |
| Octogone rouge (qui bat) | Critique. |
| Octogone avec ⏻ | Ne répond plus : rouge pour un équipement important, orange sinon. |
| Rond gris | Alerte prise en charge par quelqu'un : toujours suivie, mais en retrait. |
| Cercle vide | Éteinte ou absente. Ce n'est pas une panne : par exemple un PC éteint le soir. |

**Survolez une pastille** : une bulle dit *pourquoi* la machine est dans cet état.

La forme compte autant que la couleur, pour rester lisible quelle que soit la vision des couleurs. Le bouton
« Couleurs », en bas du menu, propose d'autres jeux de teintes.

---

## 4. Où regarder

Le menu de gauche a deux parties : **Surveiller** et **Explorer**. Les touches **1** à **7** ouvrent les vues
dans l'ordre du menu.

### Vue d'ensemble (1) — le premier coup d'œil

- **L'encart « Bonjour »**, tout en haut : le salut et votre prénom, la date, le temps qu'il fait à Quimper et la
  phrase qui résume la situation. Deux décors : **Panorama**, celui d'office (une image par moment de la journée et par
  temps, bord à bord, avec la pluie, la brume, l'orage ou la neige quand il en fait ; y bougent les ailes du moulin au
  vent réel, les mouettes, les voiliers qui traversent la baie, l'eau qui ondule, les éclats du soleil ou de la lune
  sur la mer, les étoiles et, par nuit claire, une étoile filante ; le soir et la nuit, les fenêtres allumées
  vacillent et le phare se reflète dans l'eau à chaque éclat ; à la télé, les ailes seules, par crans), ou **Épuré**
  (une carte sobre aux couleurs de l'heure). Le prénom vient de l'annuaire ; à défaut, ou pour en changer, tapez-le
  dans « Personnaliser l'accueil ». La météo est lue par le serveur tous les quarts d'heure (Open-Meteo) ; sans elle,
  l'encart reste au beau temps.
- **Les ronds**, en haut : pour chaque famille, le nombre de machines « en ordre / total ». Le bouton
  « Personnaliser l'accueil » permet d'en ajouter, d'en retirer ou de les déplacer, jusqu'à 8, et de choisir le décor
  de l'encart et le prénom. Ces choix sont gardés par compte.
- **Les sites** : l'état de chaque site. Le rond « Sites et liaisons », la carte et la télé ne comptent que les sites
  physiques. Les réseaux qui n'en sont pas (routeurs 4G de secours, VPN mobile, stockage, téléphonie, second réseau
  d'un même bâtiment) restent dans la liste, marqués « pas un site physique », et sont toujours surveillés.
- **À traiter** : les alertes qui n'ont pas encore été prises en charge.
- **Suivi rapproché** : les machines épinglées, chacune avec ses mesures : mémoire, processeur et disque d'un
  serveur ; ports actifs, consommation PoE (sur le budget du switch) et débit de la liaison montante d'un switch
  (à la dernière lecture : toutes les 15 min en SNMP, en direct pour un switch UniFi), en jauge sur la vitesse de la
  prise — et, pour le switch où est branché le routeur du site, ses débits **entrant** et **sortant** en jauge sur le
  lien du site (100 Mb/s, réglé dans le profil réseau : `routeurs.lienMbps`), sa fiche et sa carte portant le
  pictogramme « Relié au routeur · port n ». Ce switch est retrouvé seul sur chaque site dont un switch se lit : la
  table ARP d'un switch donne l'adresse MAC de sa passerelle (le routeur), sa table d'adresses la prise où elle est
  branchée. S'il change (un autre switch, une autre prise), le journal le dit : « Site : le routeur est maintenant
  branché sur SW…, port … (avant : …) » ; clients, débit du câble et
  PoE d'une borne Wi-Fi (les watts seulement si elle est branchée sur un switch UniFi, un switch HP ne les donnant
  pas prise par prise). Une alerte en cours s'y lit en trois lignes au plus (le problème) ; la marche à suivre est
  repliée sous « Comment corriger ».
- **Consommation électrique du parc** (sous le suivi rapproché, dès la deuxième mesure) : la puissance de tous les
  appareils allumés, chacun compté une fois, en kWh par jour et en euros (en direct, du jour, sur 30 jours et 1 an ;
  prix du kWh réglable dans la carte). Mesurée quand l'appareil a un capteur (serveurs, onduleurs, PoE), estimée
  sinon ; « Comment c'est calculé » en donne le détail. Le PoE que fournissent les switchs a sa propre ligne, en plus
  du switch lui-même ; ce qu'il alimente (bornes, téléphones IP, caméras) n'est donc pas recompté. Un routeur vu sur
  plusieurs réseaux de son site compte une fois, et l'adresse partagée de deux routeurs redondants (VRRP) n'est pas un
  appareil : un site redondant compte deux routeurs, même si l'on n'en voit qu'un. Les portables
  sont reconnus à leur nom (PO…, PRET…), les autres PC comptent comme des fixes, avec les écrans que GLPI leur connaît. La fiche d'un appareil compté montre sa
  courbe.
- **Échéances** : ce qui arrive, daté : disques qui seront pleins au rythme actuel, fins de correctifs de sécurité,
  certificats qui expirent.
- **Santé de l'infrastructure** : ce qui est en défaut.
- **Derniers événements**.
- **Le parc**, plus bas : conformité des postes, fins de support, consommables à commander, logiciel des switchs,
  certificats, disques qui se remplissent, machines connues de GLPI mais jamais vues sur le réseau.
- **Onglet Réseau › Réseaux hors des sites** : les réseaux que le contrôleur UniFi, GLPI ou les voisins LLDP voient
  et qu'aucun site ne couvre (un nouveau sous-réseau, le Wi-Fi d'un site, la téléphonie…). **Ranger ce réseau…** dit
  ce qu'il est — un nouveau site (mis sur la carte et relevé), le Wi-Fi ou un autre réseau d'un site, un réseau
  usagers, la téléphonie — ou **Ignorer**. Un **nouveau** réseau donne aussi une alerte (voir Alertes) : pas besoin
  de venir vérifier ici.

### Alertes (2)

| Onglet | Contenu |
|---|---|
| En cours | Groupées par site et par type. C'est ici qu'on **prend en charge** une alerte. |
| Revient souvent | Ce qui tombe et remonte en boucle. L'onglet n'apparaît que s'il y a quelque chose. |
| Historique et disponibilité | Les incidents passés et le taux de disponibilité. |
| Réglages | Tous les réglages faits depuis la page (voir § 6). |

**Nouveau réseau hors des sites** : quand un réseau qu'aucun site ne couvre apparaît (2 adresses au moins, ou un
équipement réseau — borne, switch, voisin LLDP), une alerte orange le signale, avec ce qui l'a vu et où le ranger.
Elle disparaît d'elle-même quand le réseau est rangé ou ignoré (Vue d'ensemble › Réseau). Elle ne passe pas sur la
télé. À la mise en service, Phare apprend pendant 24 heures, en silence, les réseaux déjà présents : seuls les
nouveaux sonnent ensuite (les anciens restent dans la liste de la vue d'ensemble).

### Machines (3)

- À gauche, les **familles** : Serveurs, PC, Réseau, Bornes, Imprimantes, Téléphones…
- Au-dessus de la liste :
  - un champ de recherche (nom, adresse, site, service, numéro de série) ;
  - un **filtre d'état** : injoignables, en alerte, apparues en 7 jours, BitLocker non activé, sans correctifs de
    sécurité, logiciel à risque, absentes depuis plus de 7 jours…
- **Colonnes** : choisir et ordonner les colonnes du tableau.
- **Exporter en CSV** : tout l'inventaire dans un tableur.
- **Sélectionner** : cocher plusieurs machines (ou Ctrl + clic, Maj + clic) pour les oublier d'un coup.
- **Un clic sur une ligne ouvre la fiche de la machine** :

| Carte de la fiche | Contenu |
|---|---|
| État | Ce qu'elle a, maintenant. |
| Alertes | Ses alertes en cours. |
| Incidents des 14 derniers jours | Ses coupures récentes. |
| Réseau | Adresse, VLAN, switch et port, borne Wi-Fi ; ses échecs de connexion Wi-Fi des dernières 24 h (combien, pourquoi, réseau, borne). |
| Identité | Nom, type, fabricant, modèle. |
| Poste | Ce que dit GLPI : système, numéro de série, **utilisateur**, date d'inventaire. |
| SNMP | La version que Phare emploie pour la lire (v2c ou v1 : la communauté passe en clair) et ce que l'inventaire quotidien dit de son SNMPv3 (« disponible, prêt pour la bascule » ou « non activé ») ; « par le contrôleur UniFi » pour un appareil UniFi. La même information est en colonne « SNMP » dans la liste des équipements réseau, des routeurs, des NAS, des onduleurs et des imprimantes, sur la carte du suivi rapproché et sur celle d'un switch dans le plan. |
| Métriques et graphes | Processeur, mémoire, disques, latence… Le temps de réponse et les paquets perdus existent pour **toutes** les machines, surveillées ou non (ping du parc). Chaque graphe peut être agrandi, réduit, retiré ou ajouté ; le choix est gardé par compte. |
| Réglages | Surveillance, silence, catégorie, nom. |

### Sécurité (4)

En haut, une rangée de **chiffres** (par défaut : failles exploitées, avis du CERT-FR, postes à logiciel à risque,
SMBv1, conteneurs à risque). Un clic sur un chiffre ouvre l'onglet qui le détaille. **Personnaliser les chiffres** les
choisit comme les ronds de la vue d'ensemble : le titre d'un chiffre devient un menu pour le remplacer, ✕ le retire,
⠿ le déplace (souris ou flèches du clavier), « Ajouter un chiffre » en ajoute, jusqu'à 8. Au choix : SNMP par défaut,
postes sans BitLocker, systèmes sans correctifs, administrations en clair, FTP en clair, agents NSClient++,
bibliothèques avec faille, sites Wi-Fi en écart, certificats, infrastructure vulnérable… Le choix est gardé par compte
(dans le navigateur sans connexion) ; « Revenir aux chiffres par défaut » remet ceux d'origine.

| Onglet | Contenu |
|---|---|
| Avis du CERT-FR | Seulement ceux qui touchent un logiciel ou un matériel présent sur le parc. Tout le parc y est comparé : logiciels (GLPI, conteneurs, pages web), systèmes, et **chaque équipement** par son fabricant et son modèle — bornes et switchs UniFi (avec leur micrologiciel), bornes Aerohive, switchs HPE/Aruba (avec la version de leur logiciel), imprimantes, routeurs, onduleurs, caméras, téléphones, appels malades, terminaux de paiement, autocoms Mitel MiVoice 5000 — ainsi que les serveurs SSH annoncés (OpenSSH, Dropbear). Un avis touche un équipement quand il cite son éditeur et tous les mots de son produit : « touché » si sa version est connue et antérieure au correctif, sinon « à vérifier », avec la liste des équipements. |
| Mises à jour et hygiène | Logiciels à mettre à jour (la pastille de l'onglet les compte), SMBv1, FTP en clair, communautés SNMP par défaut, agents NSClient++ anciens. Pour chaque point : **comment corriger**. Le **SNMP par défaut** tient en un seul bloc : d'abord les appareils à corriger (équipements réseau en « public », copieurs en « private », qui permet d'écrire), puis les imprimantes en « public » seul (lecture seule, moins urgent), avec la marche à suivre et la liste par famille ; un clic sur un nom ouvre sa fiche. Le bloc **SNMPv3** dit, par modèle, quels équipements lus en v1/v2c (la communauté passe en clair) ont déjà leur moteur SNMPv3 actif : une découverte sans utilisateur ni secret, une fois par jour, sans les onduleurs — la première étape vers le v3 (authentifié, chiffré), que Phare ne lit pas encore. |
| Infrastructure et sites | Versions vulnérables (iLO, ESXi, switchs…) et exposition par site. |
| Conteneurs | Images Docker à mettre à jour, avec la marche à suivre. En bas de chaque carte, **Bibliothèques** : le compte, puis, avec le bouton **Voir le détail**, celles qui ont une faille connue (gravité, version qui corrige, lien vers l'avis) et la liste complète. C'est une information, pas une alerte. |
| BPDU Guard | Les prises des switchs et des bornes Wi-Fi, site par site : où activer sans risque cette protection contre les boucles. |
| Wi-Fi | Les réglages Wi-Fi de chaque site UniFi (un « site » UniFi : un regroupement du contrôleur, ses réglages valent pour toutes ses bornes). En haut, l'essentiel : sites qui s'écartent de l'attendu, sites conformes, réglages à revoir ; le **site modèle**, les **réseaux suivis** (par exemple le Wi-Fi interne : les autres sont repliés dessous) et « Relire maintenant ». Puis **une carte par réglage** : l'option en clair (ce qu'elle fait), **où elle se règle** dans UniFi Network (Settings › WiFi › le réseau › …, ou un réglage général du site UniFi), à droite la **valeur attendue** — celle du site modèle, sinon à choisir dans la liste (la plus répandue par défaut) —, et dessous chaque valeur trouvée ailleurs avec ses sites (« 13 sites à passer à « 200 ms » »). En bas, les sites conformes et la largeur réelle des bornes en une ligne (le détail ne s'affiche qu'en cas d'écart). Lu chaque matin à 06:30. Une information : rien n'est changé dans UniFi, aucun secret n'est lu. |

Un défaut répandu sur tout le parc (par exemple une communauté SNMP « public ») est **signalé ici, en information**.
Il ne déclenche pas d'alertes en rafale.

### Services en ligne (5)

L'état de Microsoft 365 et des autres services externes. Quand ça ne marche pas, on sait tout de suite si ça vient
de chez nous ou de chez eux.

### Carte du réseau (6)

- Les sites et leurs liaisons.
- **Placer** (en haut à gauche de la carte, connecté) : tirer l'épingle d'un site sur son bâtiment (zoomer d'abord ; le fond
  « Satellite » montre les toits). Lâchée, sa **position GPS** est proposée avec **l'adresse la plus proche** (géocodeur de
  l'IGN, par le serveur de Phare) : « Enregistrer » ou « Annuler ». Les réseaux posés au même endroit suivent ensemble ;
  Échap quitte le mode.
- Un clic sur un site ouvre **son plan** : routeur, switchs, bornes, et les machines branchées sur chaque port.
- En haut du plan, **Plan | Branchements** : « Branchements » montre le bâtiment comme un schéma de baie. Chaque switch
  y apparaît en **façade**, port par port : le cadre d'un port est la couleur de son VLAN natif, la barrette du bas ses
  VLAN étiquetés, un port **en jaune** délivre du PoE, les pointillés un port où rien n'est
  branché et ▲ le port vers l'amont. Les ports d'un **agrégat** (LAG) sont sous un cadre commun « LAG 2 Gb/s ». Les
  routeurs, serveurs, NAS, onduleurs, autocoms, **bornes** et **équipements surveillés ou importants** sont en cartes ;
  le **routeur** du bâtiment n'a qu'une carte (toutes ses adresses), encadrée, au nom du routeur **nominal**, avec la
  mention « sortie Internet du bâtiment », et les ports où il est branché sont cerclés ; les câbles où ne passe que le
  routeur de **secours** (son nom, ses adresses MAC) sont **estompés**. Les **copieurs** sont aussi au schéma ; ceux dont
  la prise n'est pas connue n'y sont pas, la ligne du résumé les compte (« 2 copieurs sans prise connue », la liste au
  survol) ; un **autocom** a sa carte sur sa prise : celui que le contrôleur UniFi voit sous ce nom (« Autocom », « IPBX »…),
  ou, sans nom, un appareil **Mitel seul dans le VLAN de la téléphonie, que le switch n'alimente pas** (un téléphone Mitel,
  lui, est en PoE) — la carte prend le nom, l'adresse et l'état de l'autocom que Phare suit pour le site (« Autocom RHJ ·
  172.16.10.1 · répond »). Le nommer dans UniFi lui donne ce nom-là. Les bornes sur des ports qui se suivent sont regroupées
  (« 13 bornes Wi-Fi », un seul câble, leurs ports sous un cadre en tirets). Le **libellé d'un port** qui nomme un
  équipement dont le port n'est pas connu (« AP1444 » sur un HP) place cet équipement sur ce port. Une borne qui reste sans
  port (adresse MAC inconnue de Phare) est repérée sur les ports où le switch voit un appareil de son fabricant
  (« 3 bornes Wi-Fi · ports 3–5 · repérées à leur prise, sans leur nom ») ; à défaut, une seule carte « port inconnu ».
  La bulle d'un port d'un switch HP dit l'adresse et le fabricant de l'appareil que le switch y voit. Phare **apprend
  l'adresse MAC** d'une machine qu'il ne voit que de loin (switch lu en SNMP, sans contrôleur UniFi) quand son nom d'usine la
  porte (« NPIFC63B3 » pour une HP, « BRN… » Brother, « KM… » Kyocera/Konica, « RNP… » Ricoh…) ou, pour un copieur, quand il
  est le seul de sa marque sur le site et qu'un seul appareil de cette marque est vu sur les ports : elle prend alors sa place.
  Un autocom est aussi reconnu sur un switch sans VLAN de téléphonie (Mitel seul sur sa prise, sans PoE). Une **box usagers** (port seul dans le VLAN des usagers) et les
  **switchs tiers** vus en LLDP ont leur carte ; la box usagers ressort, encadrée à la couleur de son VLAN. Un
  **hyperviseur** (ESXi, Hyper-V, Proxmox… : icône de serveur) a le câble du port ;
  les machines virtuelles vues sur ce même port (reconnues à leur adresse MAC VMware, Hyper-V, KVM…) ont chacune leur carte,
  reliée à l'hyperviseur par un **lien en pointillés ronds** (ce n'est pas un câble : il n'a pas de numéro), aux couleurs
  des VLAN de la machine (une petite pastille « VM » en montre les carrés : SRV-FOG, VLAN 1 et VLAN 4) ; la bulle du
  port dit « hyperviseur, avec 2 machines virtuelles ». Quand un port d'un switch UniFi voit une **autre carte réseau d'une
  de ces machines virtuelles** (même début d'adresse MAC VMware), Phare en déduit un deuxième câble vers l'hyperviseur
  (DG : SW0110 port 8, la carte de SRV-FOG dans le VLAN de déploiement).
- **Les câbles** relient les ports exacts (LLDP, contrôleur UniFi, tables d'adresses) en contournant les équipements, avec
  une pastille numérotée et le débit. Un port qui voit plusieurs voisins (un switch qui laisse passer les annonces CDP d'un
  Cisco branché derrière lui) n'a qu'un câble : vers le voisin qui le voit en retour ; les autres sont placés derrière ce
  voisin (« LLDP (vu derrière …) »). **Un port, un câble** : quand plusieurs équipements arrivent par un même port (le
  contrôleur UniFi range sur le port tout ce qu'il voit passer par lui), le câble va au switch que le port voit en LLDP et
  les autres sont dessinés derrière lui ; sans switch connu, une carte « **petit switch non géré** » (déduite, cadre en
  pointillés) se place entre le port et eux — un poste vu sur le même port qu'une imprimante compte aussi (« dont 1 hors
  schéma », nommé au survol), mais pas les clients Wi-Fi d'une borne. Une place qui n'a pas été revue depuis plus de 24 h n'entre pas en compte : l'appareil passe derrière le switch
  du port (« vu là le 01/12 »), ou n'a plus de câble si un autre appareil tient le port aujourd'hui. Un
  appareil qui annonce sa propre adresse pour nom de port (station d'accueil, carte réseau d'un PC) n'est pas un switch. Leur couleur dit leur rôle : **bleu** pour une rocade (entre switchs, ou vers le
  routeur), **jaune** pour un câble qui alimente en PoE, sinon la couleur de son VLAN natif (téléphonie en vert, usagers
  en violet, NAC en rouge, reconnus à leur nom). Un **trunk** est plus épais, ses VLAN étiquetés en petits tirets au
  centre et en petits carrés dans sa pastille ; un agrégat n'a qu'un câble (« 2 Gb/s · agrégat »). Pointillés : le port
  n'est pas connu. Plusieurs câbles qui partent d'une même carte (le routeur) sortent chacun à leur place le long du bord,
  et deux câbles parallèles gardent un jour entre eux : ils ne se superposent plus. Le **rond numéroté** d'une pastille a la
  couleur de son câble et se pose dessus ; **survoler une pastille** fait ressortir son câble. Le tableau **Liaisons** en dessous
  donne pour chacun le VLAN natif, les étiquetés, et si les réglages sont les mêmes aux deux bouts.
- **Équipements** (dans la légende) : un clic sur une famille la cache ou la montre — bornes, serveurs, téléphonie,
  copieurs, onduleurs, gestion ; caméras, bâtiment (GTC, alarme, appel malade), écrans et métier sont cachés d'office.
  Le choix est retenu sur le poste, pour tous les bâtiments. Les switchs et le routeur restent toujours.
- **Chercher** (dans la barre) : un nom, une adresse, une MAC — les cartes et les **ports** où se trouve ce qui est cherché
  (un poste, une imprimante branchés sur un switch) sont cerclés, le reste s'estompe ; **Entrée** passe au suivant,
  **Échap** efface. Ce qui est caché par le filtre est compté à part.
- Survoler un port donne son détail (VLAN, PoE, agrégat, ce qui y est branché, ce que le contrôleur UniFi y voit sous un nom) ;
  un clic montre les ports du switch dans le tableau. Un clic sur un VLAN de la légende le masque ou le montre. Glisser la toile pour se déplacer, molette pour
  zoomer, « Ajuster » pour tout voir ; le cadre du schéma s'étire par son coin bas-droit. **Imprimer** sort le schéma et
  sa légende sur une page paysage, au format choisi à côté (**A4** ou **A3**), à l'échelle de la feuille.
- **Modifier la disposition** (connecté) : glisser les équipements à la souris (au-delà du bord, le plan s'agrandit), les
  câbles suivent ; **+ Baie** ajoute un encart qui suit la souris : un clic le pose où l'on veut, Échap l'annule (✎ ou double-clic sur son nom pour le changer, **A− / A+** pour la taille du nom, **⤾** pour placer le nom en haut, sur le côté gauche ou droit (à la verticale) ou en bas, glisser le nom pour le décaler le long de son bord, coin bas-droit pour sa
  taille, le déplacer par son en-tête emmène ce qu'il contient) ; **Ctrl+Z** annule la dernière modification et **Ctrl+Y**
  (ou Ctrl+Maj+Z) la rétablit, comme les boutons ↶ ↷ ; **Disposition automatique** range tout : le routeur au-dessus ou au-dessous du
  switch de cœur selon la rangée de ses ports, les switchs en rangée (sur deux lignes pour un grand bâtiment), les
  équipements de chaque switch au-dessus ou au-dessous de leur port. **Chaque modification s'enregistre toute seule**
  (« Enregistré à 11:56 »), pour tout le monde — une disposition par bâtiment, notée au journal ; **Terminer** quitte la
  modification. Deux câbles ne se superposent jamais : s'il n'y a vraiment pas la place entre deux équipements, la barre le
  dit (« ⚠ Liaisons 1 et 12 : elles se longent faute de place — écartez les équipements »). Les câbles du routeur de
  secours n'ont, dans leur pastille, que leur numéro et leur vitesse.
- Plusieurs sous-réseaux d'un même bâtiment sont regroupés sous ce bâtiment.

### Relevé réseau (7)

Balayer à la demande un sous-réseau que vous choisissez, sans attendre le relevé planifié.

### Partout

| Commande | Effet |
|---|---|
| **Ctrl + K** ou **/** | Rechercher une machine, une adresse, un site, un utilisateur, avec un aperçu. |
| **?** | Liste de tous les raccourcis clavier. |
| **Échap** | Ferme ce qui est ouvert : bulle, dialogue, sélection, fiche. |
| Mode télé (bas du menu) | L'essentiel en plein écran, lisible de loin, qui fait défiler ses écrans. Flèches ← et → pour changer d'écran, Espace pour la pause, Échap pour sortir. Deux visages : **quand tout va**, un écran calme (« Tout fonctionne », l'heure, la météo — le paysage suit le temps qu'il fait, pluie comprise ; pour ménager le mini PC, le décor reste immobile sauf les ailes du moulin et la pluie quand il pleut —, les chiffres en anneaux comme sur la vue d'ensemble, ce qui reste à traiter, ce qui est revenu depuis 24 heures, la disponibilité des liaisons sur 30 jours et une frise des coupures de la journée) ; **quand un équipement important tombe**, la panne en grand avec son site et sa durée, et son site en rouge sur la carte ; à son retour, un bandeau vert « Rétabli ». Sur la carte de la télé, seuls les sites en panne critique sont rouges (deux pannes, deux sites rouges) : les autres restent verts, et « à surveiller » n'y paraît pas. Les points de vigilance (PoE, liaisons, disques…) restent dans « à traiter » sans écran à eux ; le matin, un passage « Cette nuit » résume la nuit. Une épingle cliquée ouvre le plan réseau de son site. |
| Découverte (bas du menu) | Met en pause le relevé automatique, par exemple pendant une intervention lourde. |
| Thème (bas du menu) | Clair, sombre, ou automatique. |

---

## 5. Les gestes courants

Les gestes se font dans la fiche d'une machine (barre du haut) ou dans la liste des alertes.

| Geste | Effet |
|---|---|
| **Prendre en charge** | Votre nom et un commentaire (cause, numéro de ticket). L'alerte reste visible, avec votre nom, mais ne pèse plus sur l'état général. |
| **Silence** | Une durée et un motif : plus aucune alerte pendant une intervention. Raccourci **S**. |
| **Surveiller** | Ping toutes les 30 s, alerte si la machine ne répond plus. |
| **Épingler** | La machine passe dans le « Suivi rapproché » de l'accueil. Une machine épinglée est aussi surveillée. |
| **Important** (équipements réseau) | S'il ne répond plus : alerte rouge, et la télé clignote. |
| **Renommer** | Donner un nom lisible. Raccourci **R**. |
| **Classer** | Corriger à la main la catégorie que Phare a devinée. |
| **Voir le bâtiment** | Ouvre le plan du site, la machine en évidence. |
| **Oublier** | Retire une machine qui n'existe plus. Si elle répond encore, elle reviendra au prochain relevé de son sous-réseau. |
| **Pas un site physique** (plan du site › Renommer) | Cocher « Ce n'est pas un site physique » : le réseau sort du compte des sites (accueil, carte, télé) et reste relevé et surveillé. « Il fait partie du site » le rattache à son site (la téléphonie de la DG : ses alertes paraissent sur la DG). Un réseau nommé VPN, 4G ou mobile l'est d'office ; décocher le remet parmi les sites. Un site sans adresse : « Placer ce site sur la carte » › **Ouvrir la page du site**. |
| **Ranger un réseau** (Vue d'ensemble › Réseau) | Un réseau hors des sites devient un site, le Wi-Fi ou un réseau d'un site, un réseau usagers ou la téléphonie ; « Ignorer » le fait taire. Son alerte « nouveau réseau » s'efface aussitôt. |

Pour un silence qui revient chaque semaine (redémarrages du dimanche, sauvegarde de nuit…), mieux vaut une
**fenêtre de maintenance** (voir § 6) : on la pose une fois, et on n'a plus à y penser.

---

## 6. Les réglages

### Dans la page : Alertes › Réglages

Réservés aux comptes connectés. Ils s'appliquent tout de suite, sans redémarrer Phare.

| Réglage | Ce qu'on y règle |
|---|---|
| **Notifications** | Ce qui part sur Teams et par courriel, et quand, sorte d'alerte par sorte d'alerte (par exemple « Nouveau réseau hors des sites », avec la gravité « toutes »). Bouton « Essayer », vers une adresse ou un Teams de test. |
| **Canal d'envoi** | Relais de courriel (SMTP), destinataires, webhooks Teams. Le mot de passe SMTP n'est jamais réaffiché. |
| **Résumé du matin** | Ce qui s'est passé depuis la veille au soir, chaque matin par courriel ou dans Teams. Aperçu et essai d'envoi. |
| **Fenêtres de maintenance** | Silences récurrents : des jours, une plage horaire, des cibles (sous-réseau, adresse, `site:Nom`, ou `*` pour tout). Pendant la fenêtre, les alertes restent visibles mais ne déclenchent ni courriel, ni Teams, ni ticket. |
| **Accès aux équipements** | Communautés SNMP et mots de passe des agents NSClient++. Plusieurs valeurs possibles : Phare essaie chacune. Un œil les montre, et chaque consultation est journalisée. |
| **Conservation des données** | Combien de temps Phare garde son journal et ses courbes ; la place qu'il occupe sur son disque. |
| **Télé** | Adresses des télés, qui voient Phare sans se connecter, en lecture seule. Si une télé change d'adresse, on autorise la nouvelle ici. Une télé tombée sur l'écran de connexion y est proposée : bouton « Autoriser ». On y choisit aussi les ronds de l'écran « Tout fonctionne » (8 au plus, dans l'ordre voulu) ; la télé suit en quelques secondes. |
| **GLPI** | Adresse de l'API et jetons. Phare y lit les postes et peut ouvrir un ticket pour chaque alerte. Bouton d'essai de connexion. |
| **Tâches planifiées** | Tout ce qui tourne pour Phare : la crontab et les services du serveur Docker, l'envoi des baux DHCP, les travaux de Phare (relevé, surveillance, GLPI, CERT-FR…). Pour chacun : quand il passe, la dernière fois, sa durée, son résultat, la prochaine ; la fréquence des travaux de Phare se règle ici. Deux présentations, « Par machine » ou « Tableau », gardées pour votre compte. L'entrée du menu dit d'un coup d'œil s'il y a une tâche en erreur ou en retard. Les tâches planifiées des serveurs Windows y paraissent aussi, avec une alerte si l'une échoue ou prend du retard, une fois le script `outils/taches-serveurs` installé sur le serveur. |

### Sur le serveur (administrateur)

| Fichier | Contenu |
|---|---|
| `config.json` | Annuaire, groupe autorisé à se connecter, sites, ports, seuils d'alerte (disque, mémoire…). Redémarrer Phare après modification. |
| `donnees/profil-reseau.json` | Conventions d'adressage (routeurs, switchs, VLAN). Modèle : `profil-reseau.exemple.json`. |
| `config.json`, sections facultatives | `estimation` (puissances et noms des portables pour la consommation), `tachesServeurs` (réception des tâches planifiées et des impressions : jeton et réseaux permis), `etatPostes` (état envoyé par les PC), `scriptsConteneurs`. Absentes, ces réceptions restent fermées. Détail : [ADRIA/LISEZMOI.md](ADRIA/LISEZMOI.md). |

Le détail de chaque clé est dans [INSTALLATION.md](INSTALLATION.md).

---

## 7. En cas de souci

### Un serveur affiche « Agent injoignable » ou « L'agent refuse… »

Le message dit où ça bloque :

| Le message contient… | Que faire |
|---|---|
| « le port 12489 est fermé » | Vérifier que le service `nscp` tourne sur le serveur, et que son pare-feu laisse passer le port. |
| « l'agent a coupé la connexion » ou « a fermé la connexion sans répondre » | Ajouter l'adresse de Phare dans `allowed hosts` de `nsclient.ini`, puis redémarrer le service. |
| « L'agent refuse le mot de passe réglé dans Phare » | Le mot de passe de l'agent ne correspond à aucun de ceux d'*Accès aux équipements* : corriger l'un ou l'autre. |

Après une mise à jour de NSClient++, comptez quelques minutes avant que les mesures reviennent.

### Une alerte paraît fausse

1. Survolez la pastille pour lire la raison.
2. Si c'est voulu (machine éteinte exprès, intervention en cours) : **Silence** ou **Prendre en charge**.
3. Si c'est un mauvais classement : **Classer**.

### Phare lui-même

- Après un geste (prendre en charge, renommer, surveiller…), le point en bas du menu **respire** le temps que le
  serveur le prenne en compte — en général moins d'une seconde — puis la page se met à jour d'elle-même.
- La version est au pied de chaque page.
- La santé se lit sur `/api/sante`.
- Les journaux du conteneur : `docker compose logs phare`.
