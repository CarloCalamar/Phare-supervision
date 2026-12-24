<#
    Phare — tableau de bord de supervision du réseau, des bases de données et de
    l'infrastructure de la Fondation Massé-Trévidy.

    Lecture seule : annuaire Active Directory (LDAP), DNS, et contrôles d'état
    (ping / TCP) vers l'infrastructure déjà connue. Aucune découverte large en v1.

    Lancement :   pwsh -File Phare.ps1 [-Port 8777] [-Ouvrir] [-Demo]
#>
#Requires -Version 7.2
[CmdletBinding()]
param(
    [int]$Port = 8777,
    [string]$Ecoute,
    [switch]$Ouvrir,
    [switch]$Demo
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# La version de Phare, au pied de chaque page (03/11) : la v1, et le numéro du
# lot mis en production avec sa date — à relever à chaque mise en production.
$script:VERSION_PHARE = '2.92'
$script:DATE_VERSION = '2026-12-24'
$Racine = $PSScriptRoot

# (lot 197) LA DÉMONSTRATION (moteur/Demo.ps1) : un parc inventé, ses données à part (donnees-demo/, jamais mêlées à
# celles d'un parc), et le VERROU — PHARE_DEMO=1, lu en tête de chaque fonction réseau du moteur, dans tous les espaces
# d'exécution du processus : aucune adresse hors de la boucle locale n'est sondée ; chaque refus est noté (demo-refus.log)
$NomDonnees = if ($Demo) { 'donnees-demo' } else { 'donnees' }
if ($Demo) {
    $env:PHARE_DEMO = '1'; $env:PHARE_DEMO_DEBUT = (Get-Date).ToString('o')
    New-Item -ItemType Directory -Force -Path (Join-Path $Racine $NomDonnees) | Out-Null
    $env:PHARE_DEMO_JOURNAL = Join-Path (Join-Path $Racine $NomDonnees) 'demo-refus.log'
    . (Join-Path $Racine 'moteur\Demo.ps1')
}
else { foreach ($vD in 'PHARE_DEMO', 'PHARE_DEMO_DEBUT', 'PHARE_DEMO_JOURNAL') { Remove-Item "Env:$vD" -ErrorAction SilentlyContinue } }

# ------------------------------------------------------------------ config
$cheminConfig = Join-Path $Racine 'config.json'
if (-not (Test-Path $cheminConfig)) {
    # (lot 170) une configuration NEUTRE : les conventions d'adressage d'un parc (routeur en .150, switchs en .231…) se
    # règlent dans donnees/profil-reseau.json (modèle : profil-reseau.exemple.json) — voir moteur/Profil.ps1 et INSTALLATION.md
    $defaut = [ordered]@{
        organisation = @{ nom = 'Mon organisation'; sigle = 'ORG' }
        rafraichissementSecondes = 10
        cibles = @()
        decouverte = [ordered]@{
            # « annuaire » = tous les sous-réseaux de sites connus de l'AD
            planification = [ordered]@{ actif = $true; toutesLesMinutes = 120; sousReseaux = @('annuaire') }
            # sous-réseaux rattachés à un site principal (ex. VLAN Wi-Fi d'un établissement)
            rattachements = @()
        }
        metriques = [ordered]@{ actif = $true; cadenceSec = 300; delaiSec = 8; concurrence = 4; protocole = 'Dcom' }
        agent     = [ordered]@{ actif = $true; port = 12489; delaiMs = 1500; motDePasse = ''; lecteurs = @('C', 'D', 'E', 'F') }
        # surveillance par ping : délais larges (sites distants) et double contrôle
        surveillance = [ordered]@{ cadenceSec = 30; delaiPingMs = 1500; delaiConfirmationMs = 2500; echecsAvantAlerte = 2; maxHotes = 400 }
        # durée de conservation ; 0 = on ne purge jamais
        retention = [ordered]@{ journalJours = 365; historiqueJours = 400 }
        # notification par courriel : INACTIVE tant que ce n'est pas renseigné
        courriel  = [ordered]@{
            actif = $false; serveur = ''; port = 25; tls = $false
            utilisateur = ''; motDePasse = ''; de = ''; destinataires = @()
            regroupementMinutes = 5; adresseInterface = ''
        }
        alertes   = [ordered]@{ disqueAlertePct = 10; disqueCritiquePct = 5; ramAlertePct = 90; ramCritiquePct = 97; cpuAlertePct = 95; nonVuJours = 3; basculesParHeure = 4; snmpCommunaute = '' }
        # annuaire par LDAPS : indispensable dans le conteneur (pas d'ADSI sous Linux)
        annuaire  = [ordered]@{ serveurs = @(); port = 636; domaine = ''; compte = ''; motDePasse = ''; certificat = 'empreinte' }
        # connexion des exploitants : INACTIVE tant que l'annuaire n'est pas configuré
        auth      = [ordered]@{ actif = $false; groupe = ''; lectureProtegee = $false; dureeHeures = 10 }
        teams     = [ordered]@{ actif = $false; webhook = ''; regroupementMinutes = 2 }
        glpi      = [ordered]@{ actif = $false; url = ''; appToken = ''; userToken = ''; entite = 0; categorie = 0; verifierCertificat = $true }
        traps     = [ordered]@{ actif = $true; port = 162; communaute = '' }
        certificats = [ordered]@{ cibles = @(); joursAlerte = 30; joursCritique = 7 }
        services  = [ordered]@{ parRoleActif = $true; parRole = @{}; parMachine = @{}; ignorer = @() }
    }
    $defaut | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $cheminConfig -Encoding utf8
}
$Config = Get-Content -LiteralPath $cheminConfig -Raw | ConvertFrom-Json
# (lot 171) L'ASSISTANT DE PREMIER DÉMARRAGE (moteur/Installation.ps1) : ce qu'il a réglé (donnees/config-assistant.json)
# passe par-dessus config.json ; tant que Phare n'est pas configuré, un code d'installation à usage unique, affiché dans
# la console SEULEMENT (docker compose logs phare), ouvre l'assistant dans la page
. (Join-Path $Racine 'moteur\Installation.ps1')
. (Join-Path $Racine 'moteur\Acces.ps1')   # New-IdAcces, Save-Acces : l'assistant écrit les accès
. (Join-Path $Racine 'moteur\Glpi.ps1')    # (lot 172) Read-ReglagesGlpi, Test-ConnexionGlpi : Réglages › GLPI
. (Join-Path $Racine 'moteur\WifiConformite.ps1')   # (lot 179) Save-ModeleWifi : le site modèle choisi dans la page
. (Join-Path $Racine 'moteur\Cadences.ps1')   # (ADRIA, 09/12) les fréquences des tâches réglées dans Réglages › Tâches planifiées
$dossierDonneesP = Join-Path $Racine $NomDonnees
$cheminWifiModeleP = Join-Path $dossierDonneesP 'wifi-modele.json'
$Config = Merge-ConfigAssistant -Config $Config -Dossier $dossierDonneesP
# (lot 197) en démonstration, la configuration du dossier est assainie : nom inventé, ni courriel, ni Teams, ni GLPI, ni
# annuaire, ni écoute hors de ce poste (une démo lancée dans un dossier de production n'envoie rien à personne)
if ($Demo) { $Config = Get-ConfigDemo -Config $Config }
# (en démonstration, jamais — sauf pour l'éprouver : PHARE_ASSISTANT_ESSAI=1, rien ne sort alors de la boucle locale)
$installationNecessaire = [bool](((-not $Demo) -or $env:PHARE_ASSISTANT_ESSAI -eq '1') -and (Test-InstallationNecessaire -Config $Config -Dossier $dossierDonneesP))
$codeInstallation = if ($installationNecessaire) { New-CodeInstallation } else { '' }
$jetonsInstallation = @{}   # jeton de la page qui a donné le bon code -> expiration
$script:RedemarrerApresInstallation = $false
if ($Config.PSObject.Properties.Name -contains 'rafraichissementSecondes') {
    $intervalle = [int]$Config.rafraichissementSecondes
} else { $intervalle = 10 }
if ($intervalle -lt 3) { $intervalle = 3 }

# ----------------------------------------------------------- état partagé
$Partage = [hashtable]::Synchronized(@{})
$Partage.Etat       = '{"demarrage":true}'
$Partage.ResumeMatin = ''   # l'aperçu du résumé du matin (05/11), recalculé toutes les 10 minutes
$Partage.NotifEssai = ''    # (lot 148) le dernier essai des notifications, lu par /api/notifications dès qu'il change
$Partage.TeamsEssai = ''    # (lot 149) le dernier essai du canal Teams, idem
$Partage.Canal = ''         # (lot 149) le canal effectif (avec ses secrets), posé par le serveur web, relu par le collecteur
$Partage.Acces = ''         # (lot 155) les accès SNMP / agent (avec leurs secrets), posés par le serveur web, relus par le collecteur
# (lot 172) les réglages de GLPI (avec ses jetons : jamais servis tels quels) — donnees/glpi.json, sinon config.json —,
# posés AVANT la collecte, relus par elle à chaud quand la page les change
$Partage.Glpi = (Read-ReglagesGlpi -Chemin (Join-Path $dossierDonneesP 'glpi.json') -Config $Config) | ConvertTo-Json -Depth 5 -Compress
$Partage.Conservation = ''  # (lot 151) la conservation effective (journal, courbes, cache de carte), idem
# (ADRIA, 09/12) les fréquences des tâches réglées dans la page (donnees/cadences.json) : posées AVANT la collecte, relues
# par elle à chaud ; les fichiers que lisent les scripts de l'hôte Docker remis d'accord au démarrage
$cadencesP = Read-Cadences -Chemin (Join-Path $dossierDonneesP 'cadences.json')
$Partage.Cadences = ConvertTo-CadencesTexte $cadencesP
try { Sync-FichiersCadencesHote -Dossier $dossierDonneesP -Cadences $cadencesP } catch {}
$Partage.Arret      = $false
$Partage.Version    = 0
$Partage.Battement  = Get-Date
$Partage.Erreur     = $null
$Partage.Commandes  = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
# chronométrage du tour de collecte et des commandes (06/11, /api/sante) ;
# déclarés ici : le fil web, en mode strict, refuse une clé absente
$Partage.Tour = $null; $Partage.TourLent = $null
$Partage.DerniereCommande = $null; $Partage.CommandeLente = $null
# (lot 185, « j'ai encore des décalages entre le moment où je clique et la prise en compte, on peut pas enlever tout court ce
# phénomène ? ») chaque commande reçoit un numéro (CmdSeq, donné par le fil web, qui sert une requête à la fois) ; CmdFaite :
# la dernière dont l'effet est DANS l'état publié — la page l'attend (/api/cmd-faite) au lieu d'attendre sa relecture de 5 s
$Partage.CmdSeq = 0; $Partage.CmdFaite = 0
$Partage.RequeteLente = $null   # (lot 186) la requête la plus lente du fil web (10 min), pour /api/sante
# (lot 70) la mémoire après le dernier ménage : posée à la fin du premier tour — sans cette
# déclaration, /api/sante répondait « The property 'MemoireApresMenage' cannot be found » d'ici là
$Partage.MemoireApresMenage = $null
# la dernière salve du ping de surveillance, et combien ont été « dérangées » (10/11)
$Partage.Ping = $null
# (lot 117) la réception des baux DHCP (Dhcp.ps1) : son résumé, pour /api/sante
$Partage.Dhcp = $null
# (lot 118) les versions dans les conteneurs (Versions.ps1) : leur résumé, pour /api/sante
$Partage.VersionsConteneurs = $null
# (lot 175) les bibliothèques des conteneurs : le détail (servi par /api/bibliotheques) et son résumé (/api/sante)
$Partage.Bibliotheques = '{"conteneurs":[]}'
$Partage.BibliothequesResume = $null
# (lot 178) les tâches planifiées (hôte Docker, serveurs DHCP, travaux de Phare), servies par /api/taches
$Partage.Taches = '{"groupes":[]}'
# (lot 281) le temps qu'il fait, lu par la collecte (Open-Meteo) : son résumé pour /api/sante (lu, code, raison d'un raté) —
# déclaré ici : le fil web, en mode strict, refuse une clé absente
$Partage.Meteo = $null
$Partage.TachesCompte = $null
# (lot 179) la conformité Wi-Fi des sites UniFi : le détail (/api/wifi-conformite), le site modèle choisi, « Relire maintenant »
$Partage.WifiConformite = '{}'
$Partage.WifiModele = Read-ModeleWifi -Chemin $cheminWifiModeleP
$Partage.WifiSuivis = (@(Read-SuivisWifi -Chemin $cheminWifiModeleP) -join "`n")   # (lot 181) les réseaux suivis, un par ligne
$Partage.WifiAttendus = (ConvertTo-Json -InputObject (Read-AttendusWifi -Chemin $cheminWifiModeleP) -Compress)   # (lot 200) les valeurs attendues choisies
$Partage.WifiRelire = $false
$Partage.VersionPhare = [ordered]@{ numero = $script:VERSION_PHARE; date = $script:DATE_VERSION }
$Partage.Reseaux    = [hashtable]::Synchronized(@{})
$Partage.Machines   = '[]'
# L'inventaire pèse plusieurs centaines de Ko. Ce numéro ne change que lorsque
# son contenu change vraiment : l'interface évite ainsi de le retélécharger —
# et de tout redessiner — à chaque battement.
$Partage.MachinesVersion = 0
# détail des ports de chaque switch, servi à part (/api/switch) pour ne pas
# alourdir l'inventaire
$Partage.Switchs    = [hashtable]::Synchronized(@{})
# (lot 208) gardé sur disque (donnees/switchs-detail.json, toutes les 10 minutes) et relu ici, au démarrage : la vue
# « Branchements » a ses ports et ses VLAN tout de suite après un redémarrage, sans attendre la lecture détaillée suivante
try {
    $cheminSD = Join-Path (Join-Path $Racine $NomDonnees) 'switchs-detail.json'
    if ([IO.File]::Exists($cheminSD)) {
        $luSD = [IO.File]::ReadAllText($cheminSD) | ConvertFrom-Json -AsHashtable
        foreach ($kSD in @($luSD.Keys)) { if ([string]$kSD -match '^\d{1,3}(\.\d{1,3}){3}$' -and $luSD[$kSD] -is [string]) { $Partage.Switchs[[string]$kSD] = [string]$luSD[$kSD] } }
    }
} catch {}
# les prises des bornes Wi-Fi et leur verdict pour le BPDU Guard (/api/prises-bornes)
$Partage.PrisesBornes = '{}'
# (lot 96) les switchs qui portent des bornes, d'après ces prises : de quoi les dire « importants » (vide jusqu'au premier calcul)
$Partage.BornesParSwitch = $null
# toutes les prises des switchs lus, pour le BPDU Guard (/api/ports-bpdu, 05/11)
$Partage.PortsBpdu = '{}'
# les ordinateurs de GLPI que Phare n'a jamais vus (/api/glpi-absents, 12/11)
$Partage.GlpiAbsents = '{}'
# Empreintes des certificats des contrôleurs de domaine, retenues à la première
# connexion LDAPS (partagées entre la collecte et le serveur web, qui
# s'authentifient tous deux auprès de l'annuaire).
# la télé du mur (lecture libre) : quand son mini PC a lu l'état pour la
# dernière fois — noté par le serveur web, guetté par la collecte (03/11)
$Partage.TeleVue      = [hashtable]::Synchronized(@{})
$Partage.TeleAdresses = @()
$Partage.TeleRonds    = @()   # (ADRIA, 23/12) les ronds choisis pour elle (Réglages › Télé), dans l'ordre ; vide : elle choisit
$Partage.TelePaysage  = 'littoral'   # (ADRIA, 23/12) et son paysage : littoral ou panorama
$Partage.TeleDepart   = Get-Date
$Partage.CheminEmpreintes = Join-Path (Join-Path $Racine $NomDonnees) 'annuaire-empreintes.json'
$Partage.Empreintes = [hashtable]::Synchronized(@{})
# Jeton connu des seuls fils de Phare : il authentifie les commandes internes
# (le serveur web journalise les connexions par la file de commandes, que les
# clients alimentent aussi).
$Partage.JetonInterne = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
try {
    if ([IO.File]::Exists($Partage.CheminEmpreintes)) {
        foreach ($p in ([IO.File]::ReadAllText($Partage.CheminEmpreintes) | ConvertFrom-Json).PSObject.Properties) { $Partage.Empreintes[$p.Name] = [string]$p.Value }
    }
} catch {}

# -------------------------------------------- collecte en tâche de fond
Import-Module Microsoft.PowerShell.ThreadJob -ErrorAction SilentlyContinue
$collecte = {
    param($Partage, $Racine, $Config, $Demo, $Intervalle)
    try {
        . (Join-Path $Racine 'moteur\Sondes.ps1')
        . (Join-Path $Racine 'moteur\Unifi.ps1')
        . (Join-Path $Racine 'moteur\Collecte.ps1')
        . (Join-Path $Racine 'moteur\Metriques.ps1')
        . (Join-Path $Racine 'moteur\Snmp.ps1')
        . (Join-Path $Racine 'moteur\Agent.ps1')
        . (Join-Path $Racine 'moteur\Historique.ps1')
        . (Join-Path $Racine 'moteur\Courriel.ps1')
        . (Join-Path $Racine 'moteur\Annuaire.ps1')
        . (Join-Path $Racine 'moteur\Services.ps1')
        . (Join-Path $Racine 'moteur\Topologie.ps1')
        . (Join-Path $Racine 'moteur\Imprimantes.ps1')
        . (Join-Path $Racine 'moteur\Certificats.ps1')
        . (Join-Path $Racine 'moteur\Traps.ps1')
        . (Join-Path $Racine 'moteur\Notifications.ps1')
        . (Join-Path $Racine 'moteur\Resume.ps1')
        . (Join-Path $Racine 'moteur\Glpi.ps1')
        . (Join-Path $Racine 'moteur\Securite.ps1')
        . (Join-Path $Racine 'moteur\FortiWifi.ps1')   # (ADRIA, modification locale) les bornes FortiAP du FortiGate
        . (Join-Path $Racine 'moteur\VmGlpi.ps1')      # (ADRIA, modification locale) les VM des hyperviseurs, d'après GLPI
        . (Join-Path $Racine 'moteur\CartesServeurs.ps1')   # (ADRIA, modification locale) les cartes réseau des serveurs, chacune à sa prise
        . (Join-Path $Racine 'moteur\ServicesEnLigne.ps1')
        . (Join-Path $Racine 'moteur\Conteneurs.ps1')
        . (Join-Path $Racine 'moteur\Dhcp.ps1')
        . (Join-Path $Racine 'moteur\TachesServeurs.ps1')   # (ADRIA, modification locale) les tâches planifiées des serveurs Windows
        . (Join-Path $Racine 'moteur\EtatPostes.ps1')       # (ADRIA, 23/12) l'état des PC, envoyé par eux-mêmes (actif, veille, écrans)
        . (Join-Path $Racine 'moteur\Versions.ps1')
        . (Join-Path $Racine 'moteur\Stockage.ps1')   # (lot 151) conservation, place du disque, cache de la carte
        . (Join-Path $Racine 'moteur\Acces.ps1')      # (lot 155) communautés SNMP et mots de passe d'agent réglés dans la page
        . (Join-Path $Racine 'moteur\Profil.ps1')     # (lot 170) le profil réseau : les conventions d'adressage du parc
        . (Join-Path $Racine 'moteur\Bibliotheques.ps1')   # (lot 175) les bibliothèques des conteneurs (jsDelivr, OSV)
        . (Join-Path $Racine 'moteur\Taches.ps1')          # (lot 178) Réglages › Tâches planifiées
        . (Join-Path $Racine 'moteur\Cadences.ps1')        # (ADRIA, 09/12) leurs fréquences, réglées dans la page
        . (Join-Path $Racine 'moteur\WifiConformite.ps1')  # (lot 179) la conformité Wi-Fi des sites UniFi
        . (Join-Path $Racine 'moteur\Demo.ps1')            # (lot 197) la démonstration : le parc inventé et son scénario
        # les enregistrements sont des OrderedDictionary : sous StrictMode, lire une clé
        # absente par .cle lève une erreur. On coupe StrictMode dans la boucle (les
        # fonctions utilisent .Contains / Test-ChampDefini et restent sûres).
        Set-StrictMode -Off
        # Les travaux de fond (métriques, SNMP, topologie, imprimantes, certificats,
        # notifications) tournent dans un JEU d'espaces d'exécution créé une fois et
        # réutilisé. Une instance PowerShell neuve par tâche — quelque 80 000 par
        # jour — laissait de la mémoire derrière chacune : 13 Go en deux jours et
        # demi, sur un serveur de 16 Go partagé avec la base, GLPI et Nextcloud (02/11).
        $script:PiscinePhare = [runspacefactory]::CreateRunspacePool(1, 24)
        $script:PiscinePhare.Open()
        # une tâche : son script, en portée LOCALE (rien d'elle ne reste dans
        # l'espace d'exécution pour la suivante)
        $nouveauTravail = {
            param($Script)
            $p = [powershell]::Create()
            $p.RunspacePool = $script:PiscinePhare
            $null = $p.AddScript([string]$Script, $true)
            $p
        }
        # (lot 186, « on peut pas virer toutes les attentes ? ça fait l'impression que le site lague par moment ») LES OUVRIERS
        # PERMANENTS : un espace d'exécution chacun, ses fonctions chargées UNE fois, qui fait ce qui attend le réseau — un pas
        # du relevé (2 à 7 s mesurés), la lecture du contrôleur UniFi (3 à 4 s), l'annuaire — pendant que le tour continue.
        # Le tour lui confie le travail, repart, et reprend le résultat au tour où il est prêt : une commande n'attend plus
        # jamais le réseau. Un seul travail à la fois par ouvrier.
        $nouvelOuvrier = {
            param([string[]]$Fichiers)
            $rsO = [runspacefactory]::CreateRunspace(); $rsO.Open()
            $psO = [powershell]::Create(); $psO.Runspace = $rsO
            $null = $psO.AddScript('param($f) Set-StrictMode -Off; foreach ($x in $f) { . $x }', $false).AddArgument([string[]]$Fichiers)
            try { $null = $psO.Invoke() } catch {}
            $psO.Commands.Clear(); $psO.Streams.ClearStreams()
            @{ ps = $psO; rs = $rsO; async = $null; scan = $null; debut = $null; avecClients = $false }
        }
        # rend le résultat d'un ouvrier dont le travail est fini (ou $null), et le libère
        $reprendreOuvrier = {
            param($O)
            $resO = $null
            try { $oO = $O.ps.EndInvoke($O.async); if ($oO -and $oO.Count) { $resO = $oO[$oO.Count - 1] } } catch { $resO = @{ erreur = $_.Exception.GetBaseException().Message } }
            $O.ps.Streams.ClearStreams(); $O.ps.Commands.Clear(); $O.async = $null
            $resO
        }
        $ouvrierReleve = & $nouvelOuvrier @((Join-Path $Racine 'moteur\Sondes.ps1'), (Join-Path $Racine 'moteur\Collecte.ps1'))
        # la lecture du contrôleur UniFi : les appareils, la version (une fois l'heure), les clients — rien d'autre ne part
        $script:TravailUnifi = @'
param($P, $avecClients, $avecVersion, $wifiCurseur = -1, $wifiNb = 0)
$r = @{ apps = @(); clients = @(); version = $null; erreur = ''; erreurClients = $null; avecClients = [bool]$avecClients; cert = $null; wifi = $null; erreurWifi = $null }
try { $r.apps = @(Get-AppareilsUnifi -Parametres $P) } catch { $r.erreur = [string]$_.Exception.Message; try { $r.cert = Get-CertUnifiVu } catch {}; return $r }
if ($avecVersion) { try { $r.version = Get-VersionControleurUnifi -Parametres $P } catch {} }
if ($avecClients) { try { $r.clients = @(Get-ClientsUnifi -Parametres $P) } catch { $r.erreurClients = "clients du contrôleur : $($_.Exception.Message)" } }
# (lot 288) les échecs de connexion Wi-Fi de quelques sites, à tour de rôle (Get-EchecsWifiUnifi)
if ([int]$wifiCurseur -ge 0 -and [int]$wifiNb -gt 0) {
    try {
        $tousS = @(Get-SitesUnifi -Parametres $P | Where-Object { $_ -and $_.name } | Sort-Object name)
        if ($tousS.Count) {
            $c0 = [int]$wifiCurseur % $tousS.Count
            $choixS = @(for ($i = 0; $i -lt [math]::Min([int]$wifiNb, $tousS.Count); $i++) { $tousS[($c0 + $i) % $tousS.Count] })
            $r.wifi = @{ sites = (Get-EchecsWifiUnifi -Parametres $P -Sites $choixS); curseur = (($c0 + $choixS.Count) % $tousS.Count); tous = @($tousS | ForEach-Object { [string]$_.name }) }
        }
    } catch { $r.erreurWifi = "échecs de connexion Wi-Fi : $($_.Exception.Message)" }
}
try { $r.cert = Get-CertUnifiVu } catch {}   # (lot 277) le certificat vu, que le collecteur retient ou renouvelle
$r
'@
        $ouvrierUnifi = $null   # créé au premier besoin (un parc sans contrôleur n'en a pas)
        # (lot 288) les échecs de connexion Wi-Fi : la dernière lecture de chaque site (nom UniFi -> @{ le; desc; clients }),
        # le site suivant à lire, et les alertes qu'on en tire (bâties à chaque lecture, ajoutées au calcul des alertes)
        $curseurWifi = 0; $echecsWifi = @{}; $alertesWifi = @(); $wifiLuProchain = [datetime]::MinValue
        # la relecture de l'annuaire (LDAPS) : les ordinateurs, puis l'inventaire des sites ; l'ouvrier est créé à la première relecture
        $script:TravailAnnuaire = @'
param($P, $Emp)
$r = @{ inventaire = $null; ordinateurs = @(); erreur = '' }
try { $r.ordinateurs = @(Get-OrdinateursAnnuaire -Parametres $P -Empreintes $Emp) } catch { $r.erreur = [string]$_.Exception.Message }
try { $r.inventaire = Get-InventaireLdap -Parametres $P -Empreintes $Emp -Ordinateurs $r.ordinateurs } catch { if (-not $r.erreur) { $r.erreur = [string]$_.Exception.Message } }
try { Update-AutoritesAnnuaire -Parametres $P -Empreintes $Emp } catch {}   # (lot 278) une fois par jour : l'autorité des certificats LDAPS
$r
'@
        $ouvrierAnnuaire = $null; $nbEmpA = 0
        # Garde-fou : au-delà de `memoireMaxMo` (4 Go par défaut), Phare se relance —
        # Docker le redémarre — plutôt que d'affamer le serveur qu'il partage.
        $memoireMaxMo = 4096
        try { if (($Config.PSObject.Properties.Name -contains 'memoireMaxMo') -and [int]$Config.memoireMaxMo -ge 512) { $memoireMaxMo = [int]$Config.memoireMaxMo } } catch {}
        $dernierControleMemoire = [datetime]::MinValue
        $inventaire = $null
        $dernierInv = [datetime]::MinValue
        $precedent = @{}
        $journal = [System.Collections.Generic.List[object]]::new()
        $scan = $null
        $portsScan = if ($Config.PSObject.Properties.Name -contains 'decouverte' -and $Config.decouverte.ports) { @($Config.decouverte.ports) }
                     # 12489 : l'agent NSClient++. Sans lui dans la liste, Phare ne
                     # pouvait pas SAVOIR qu'une machine est équipée — donc une
                     # autorisation posée par GPO ne se voyait jamais toute seule.
                     else { @(21,22,23,25,53,80,88,110,135,139,143,161,389,443,445,515,631,636,993,1433,1521,3306,3389,5060,5432,5900,5985,8006,8080,8443,9100,12489,27017) }
        # Mettre sous surveillance toute machine portant un agent de supervision.
        # À laisser actif : c'est ce qui fait qu'une autorisation posée par GPO se
        # traduit d'elle-même en machine supervisée. À couper si le déploiement
        # couvre tout le parc et qu'on ne veut pas superviser les postes de travail.
        $surveillerSiAgent = -not ($Config.PSObject.Properties.Name -contains 'decouverte' -and
            $Config.decouverte.PSObject.Properties.Name -contains 'surveillerSiAgent' -and
            -not $Config.decouverte.surveillerSiAgent)
        # Un poste d'appel malade d'EHPAD tourne jour et nuit et reçoit les appels
        # des résidents. Son choix (03/11) : reconnus, ils ne sont PAS surveillés
        # d'office — il coche « Surveiller » dans la fiche. decouverte.
        # surveillerAppelMalade = true les surveille dès qu'ils sont reconnus.
        $surveillerAppelMalade = [bool]($Config.PSObject.Properties.Name -contains 'decouverte' -and
            $Config.decouverte.PSObject.Properties.Name -contains 'surveillerAppelMalade' -and
            $Config.decouverte.surveillerAppelMalade)
        $surveillerSiAppelMalade = {
            param($r)
            if (-not $surveillerAppelMalade -or [string]$r.type -ne 'Appel malade' -or $r.surveille -or $r.surveilleManuel) { return }
            $r.surveille = $true
            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$(if ($r.nom) { (([string]$r.nom) -split '\.')[0] } else { $r.ip }) : poste d'appel malade, mis sous surveillance"; categorie = 'Phare'; cible = [string]$r.ip; de = $null; vers = 'info' })
        }
        $resumeReseau = @{}

        # persistance : les relevés et le journal survivent aux redémarrages
        $dossierDonnees = Join-Path $Racine $(if ($Demo) { 'donnees-demo' } else { 'donnees' })   # (lot 197) la démonstration à part
        $dossierReseaux = Join-Path $dossierDonnees 'reseaux'
        try { [IO.Directory]::CreateDirectory($dossierReseaux) | Out-Null } catch {}
        # séries temporelles : un fichier par machine + un fichier pour le parc
        $dossierHisto = Join-Path $dossierDonnees 'historique'
        try { [IO.Directory]::CreateDirectory($dossierHisto) | Out-Null } catch {}
        $Partage.Historique = $dossierHisto
        $dernierPointParc = [datetime]::MinValue
        $derniereCompaction = [datetime]::MinValue
        $filesHisto = [System.Collections.Generic.Queue[string]]::new()
        # Conservation : le journal est écrit en ajout seul, il faut l'élaguer ou
        # il grossit sans fin. 0 = on ne purge jamais.
        $retDef = [pscustomobject]@{ journalJours = 365; historiqueJours = 400 }
        $sRet = if (($Config.PSObject.Properties.Name -contains 'retention') -and $Config.retention) { $Config.retention } else { $retDef }
        foreach ($cle in @('journalJours', 'historiqueJours')) {
            if (-not ($sRet.PSObject.Properties.Name -contains $cle) -or $null -eq $sRet.$cle) {
                $sRet | Add-Member -NotePropertyName $cle -NotePropertyValue $retDef.$cle -Force
            }
        }
        $derniereRetention = [datetime]::MinValue
        # (lot 151) la conservation réglée depuis la page ($Partage.Conservation, posé par le serveur web :
        # donnees/conservation.json, sinon config.json), relue à chaud ; la place du disque et le cache de la carte
        $conservationTexte = ''; $plafondTuilesMo = 500
        $mesureStockage = $null; $stockageProchain = (Get-Date).AddMinutes(1); $tuilesProchain = (Get-Date).AddMinutes(3)
        $dernierComptageSites = [datetime]::MinValue
        $dernierNommage = [datetime]::MinValue
        $curseurMonitor = 0
        # Le ping de la surveillance continue part en tâche de fond (06/11) : fait
        # dans le tour, il le tenait 4 à 7 s toutes les 30 s (199 machines par lots
        # de 40, salve de confirmation, repli TCP puis NetBIOS) — et une commande
        # de l'interface (oublier, surveiller…) attendait derrière lui. Un espace
        # d'exécution de la piscine ne voit pas les fonctions du collecteur : on
        # les recopie dans le script de la tâche. En cas d'échec de la tâche, le
        # ping direct reprend (le code d'avant), et l'erreur est affichée.
        $travailPing = "param(`$Ips, `$DelaiMs, `$DelaiConfMs, `$Recs, `$Zones, `$Requete, `$Fantomes)`nSet-StrictMode -Off`n" +
            ((@('Test-PingMulti', 'Test-PingConfirme', 'Test-PortsMulti', 'Get-PortsRepli', 'Test-IpDansCidr', 'Read-NomNbstat', 'Read-MacNbstat', 'Resolve-NetBiosInfos', 'Resolve-NomsNetBios', 'Find-PresentsSansPing') |
                ForEach-Object { "function $_ {`n" + (Get-Item "function:$_").Definition + "`n}" }) -join "`n") + "`n" + @'
$script:REQUETE_NBSTAT = [byte[]]$Requete
$script:PORTS_FANTOMES_SITES = @($Fantomes)
$pings = Test-PingConfirme -Hotes $Ips -DelaiMs $DelaiMs -DelaiConfirmationMs $DelaiConfMs
$presents = @{}
$muettes = @($Recs | Where-Object { -not ($pings[[string]$_.ip] -ge 0) })
if ($muettes.Count) {
    $horsZoneP = { param($ipZ) if (-not @($Zones).Count) { return $false }; -not @($Zones | Where-Object { Test-IpDansCidr -Ip ([string]$ipZ) -Cidr $_ }).Count }   # (lot 170) sans zone : nulle part « hors zone »
    try { $presents = Find-PresentsSansPing -Recs $muettes -EstDistant $horsZoneP } catch {}
}
@{ pings = $pings; presents = $presents }
'@
        $pingEnVol = $null; $pingAIntegrer = $null; $pingParTravail = $true
        # LA MESURE AU CALME (10/11). Le temps d'aller-retour d'un ping est mesuré par
        # .NET DANS le processus : si la collecte travaille pendant que la réponse
        # arrive (calcul des alertes, publication, ramasse-miettes), la mesure gonfle
        # de 10 à 40 ms. Du 06/11 15:55 au 10/11, la tâche partait au MILIEU du tour
        # et le tour continuait. Mesuré sur les 79 routeurs de site : les fenêtres de
        # 5 min à 25 ms d'écart ou plus sont passées de 2,1 % à 19,7 % (autant hors
        # des relevés que pendant : ce ne sont pas eux), la gigue médiane de 1 à 6 ms,
        # et les alertes « Liaison instable » de 2 à 4 par jour à 90–220 (716 alertes
        # en sept jours, dont 522 de cette seule cause). LA PREUVE, par le rang dans
        # la salve (paquets de 40) : les paquets 1 à 3, qui volent pendant que le tour
        # calcule les alertes et publie, avaient 26 %, 52 % et 43 % de fenêtres
        # faussées ; les paquets 4 et 5, partis une fois le tour fini, 2,2 % et 2,5 %.
        # Le conteneur n'est pas bridé (cpu.max sans quota). L'instance d'essai ne le
        # montrait pas, sans que je sache pourquoi (elle mesure pourtant comme la
        # production, dans le processus) : SEULE LA MESURE EN PRODUCTION FAIT FOI.
        # Désormais : la tâche part en FIN de tour, la boucle reste au repos tant
        # qu'elle vole (comme avant le 06/11, où le tour l'attendait), et si un tour
        # démarre quand même pendant son vol (une commande, un trap), la salve est
        # « dérangée » : ses états servent, ses temps de réponse ne sont pas retenus.
        $compteurPing = @{ salves = 0; derangees = 0 }
        # (lot 288, « sur tous les équipements du parc, surveillés ou non, des graphiques de ping, perte de paquets, latence »)
        # LE PING DU PARC : ce que la surveillance ne pingue pas (machines non surveillées, appareils UniFi, dont l'état vient
        # du contrôleur) est pingué à part, une moitié du parc à la fois (selon la parité du dernier octet), entre deux salves
        # de surveillance — JAMAIS en même temps qu'elles : des centaines de pings d'un coup saturent le pool de threads et
        # feraient de faux « injoignable » (voir Test-PingMulti). Aucune alerte : un point d'historique toutes les 5 minutes
        # (colonnes 13 à 15). La boucle ne l'attend pas (elle travaille pendant qu'il vole) : la latence retenue est la
        # MÉDIANE des échantillons, qu'un ping gonflé par le travail du tour ne fausse pas.
        $travailParc = "param(`$Ips, `$DelaiMs)`nSet-StrictMode -Off`nfunction Test-PingMulti {`n" + (Get-Item 'function:Test-PingMulti').Definition + "`n}`n" +
            '@{ pings = (Test-PingMulti -Hotes $Ips -DelaiMs $DelaiMs -Lot 64) }'
        $parcEnVol = $null; $dernierParc = [datetime]::MinValue; $moitieParc = 0
        $echParc = @{}        # ip -> échantillons (ms, −1 = perdu) de la fenêtre de 5 minutes
        $repondParc = @{}     # ip -> dernière réponse : une perte totale ne s'écrit que pour qui a répondu depuis 24 h
        $reprisePlanA = [datetime]::MinValue
        # notification par courriel : file d'attente et envois en vol
        $sMail = if (($Config.PSObject.Properties.Name -contains 'courriel') -and $Config.courriel) { $Config.courriel } else { $null }
        $fileCourriel = [System.Collections.Generic.List[object]]::new()
        # (lot 148) les notifications au choix (relues quand le serveur web les change) et l'essai demandé depuis la page
        $reglesNotifTexte = $null; $reglesNotif = $null; $essaiNotif = $null
        $notifEssaiEtat = [ordered]@{ le = ''; ok = $false; erreur = ''; adresse = ''; n = 0; enCours = $false }
        # (lot 149) le canal réglé depuis la page (relu à chaud) et l'essai du canal Teams
        $canalTexte = ''; $essaiTeams = $null
        $teamsEssaiEtat = [ordered]@{ le = ''; ok = $false; erreur = ''; enCours = $false; cible = 'canal'; n = 0; nb = 0 }
        $teamsEssaiReste = 0; $teamsEssaiErreurs = [System.Collections.Generic.List[string]]::new()   # (lot 158) un essai par webhook
        $envoisEnVol = [System.Collections.Generic.List[object]]::new()
        $dernierCourriel = [datetime]::MinValue
        $cheminJournal = Join-Path $dossierDonnees 'journal.jsonl'
        try {
            foreach ($f in [IO.Directory]::GetFiles($dossierReseaux, '*.json')) {
                try {
                    $txt = [IO.File]::ReadAllText($f); $o = $txt | ConvertFrom-Json
                    if ($o.cidr) { $Partage.Reseaux[$o.cidr] = $txt; $resumeReseau[$o.cidr] = @{ hotes = $o.repondus; scanne = $o.debut } }
                } catch {}
            }
        } catch {}
        if ([IO.File]::Exists($cheminJournal)) {
            try { foreach ($l in (@([IO.File]::ReadAllLines($cheminJournal)) | Select-Object -Last 40)) { if ($l) { try { $journal.Insert(0, ($l | ConvertFrom-Json)) } catch {} } } } catch {}
        }
        $ajouter = {
            param($evt)
            $journal.Insert(0, $evt)
            while ($journal.Count -gt 40) { $journal.RemoveAt($journal.Count - 1) }
            try { [IO.File]::AppendAllText($cheminJournal, (($evt | ConvertTo-Json -Compress) + [Environment]::NewLine)) } catch {}
        }
        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = 'Surveillance démarrée'; categorie = 'Phare'; de = $null; vers = 'info' })

        # magasin de machines (inventaire vivant, consolidé entre les relevés)
        $cheminHotes = Join-Path $dossierDonnees 'hotes.json'
        $hotes = [ordered]@{}
        if ([IO.File]::Exists($cheminHotes)) {
            try { foreach ($r in @([IO.File]::ReadAllText($cheminHotes) | ConvertFrom-Json)) {
                if ($r.ip) { $h = [ordered]@{}; foreach ($pr in $r.PSObject.Properties) { $h[$pr.Name] = $pr.Value }; $hotes[[string]$r.ip] = $h }
            } } catch {}
        }
        # (lot 280, 17/12 : « la page web du serveur GED ne répond plus […] en faire une alerte pop-up télé ») la page de la GED,
        # surveillée d'office. Posée une fois : une adresse changée ou effacée depuis la fiche (pageWeb = '') n'est plus touchée.
        $hGed = $hotes['10.10.254.50']
        if ($hGed -and -not $hGed.Contains('pageWeb') -and @($hGed.roles) -contains 'GED') { $hGed.pageWeb = 'http://ged.fmt.local/'; $hGed.surveille = $true }
        $dernierMonitor = [datetime]::MinValue
        # (lot 80) la dernière fois qu'on a repingué les routeurs RETIRÉS de la surveillance (toutes les 5 min)
        $dernierRoutLibres = [datetime]::MinValue
        # publication (cheap, chaque cycle) vs sauvegarde disque (sur vrai changement)
        $publierMachines = {
            $json = (@($hotes.Values) | ConvertTo-Json -Depth 8 -AsArray)
            if ($json -ne $Partage.Machines) { $Partage.Machines = $json; $Partage.MachinesVersion++ }
        }
        # (lot 277) l'heure de la dernière écriture de hotes.json : la salve de ping (toutes les 35 s environ) ne la réécrit plus
        # à chaque fois — 5,5 Mo, 13 Go par jour sur le disque du serveur —, seulement quand une machine change d'état, et au
        # moins toutes les 5 minutes. La page, elle, est servie de la mémoire à chaque salve, comme avant.
        $ecritureHotes = @{ le = [datetime]::MinValue }
        $sauverHotes = {
            & $publierMachines
            try { [IO.File]::WriteAllText("$cheminHotes.tmp", $Partage.Machines); [IO.File]::Move("$cheminHotes.tmp", $cheminHotes, $true); $ecritureHotes.le = Get-Date }
            catch { $Partage.Erreur = "Sauvegarde machines : $($_.Exception.Message)" }
        }
        & $sauverHotes

        # ================================================================
        #  Extensions du 2026-10-20 : annuaire par LDAPS, cycle de vie des
        #  systèmes, latence des liaisons, topologie et santé des ports,
        #  certificats, traps, fenêtres de maintenance, Teams et GLPI.
        # ================================================================
        $section = { param($nom) if (($Config.PSObject.Properties.Name -contains $nom) -and $Config.$nom) { $Config.$nom } else { $null } }

        # annuaire : LDAPS dès qu'un compte de service est renseigné (seule voie
        # dans le conteneur), sinon l'ADSI de Windows comme avant
        $sAnn = & $section 'annuaire'
        $ldapActif = [bool]($sAnn -and $sAnn.compte -and $sAnn.motDePasse -and @($sAnn.serveurs | Where-Object { $_ }).Count)
        $cycleVie = $null

        # latence : échantillons du moniteur, résumés toutes les 5 minutes
        $echLat = @{}
        $dernierLat = Get-Date

        # topologie et santé des ports (lecture profonde des switchs, 15 min)
        $topoPrec = @{}; $detailSwitch = @{}; $fdbSwitch = @{}; $topoProchain = @{}
        # (ADRIA, 16/12, « pourquoi je n'ai pas le débit de ma liaison montante ? » après un redémarrage) un débit, un taux d'erreurs,
        # c'est l'écart avec la lecture PRÉCÉDENTE du switch : gardée en mémoire seulement, elle se perdait à chaque redémarrage, et la
        # première lecture qui suivait (15 min) n'avait ni débit — montant, du routeur — ni taux d'erreurs. Elle est écrite sur le disque
        # (5 min au plus entre deux écritures) et relue ici quand elle a moins d'une heure : au-delà, une moyenne sur si longtemps ne dit
        # plus le débit du moment, la lecture suivante repart de zéro comme avant.
        $cheminTopoPrec = Join-Path $dossierDonnees 'compteurs-switchs.json'
        $topoPrecSale = $false; $topoPrecSauveA = Get-Date
        if ([IO.File]::Exists($cheminTopoPrec)) {
            try {
                $jTP = [IO.File]::ReadAllText($cheminTopoPrec) | ConvertFrom-Json -DateKind String
                foreach ($prTP in $jTP.PSObject.Properties) {
                    try {
                        $tTP = [datetime]::Parse([string]$prTP.Value.t, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
                        $ageTP = ((Get-Date) - $tTP).TotalMinutes
                        if ($ageTP -lt 0 -or $ageTP -gt 60) { continue }
                        $portsTP = @{}
                        # (16/12) trois compteurs, et l'état spanning-tree de la prise branchée en quatrième (absent des premiers fichiers)
                        foreach ($pp in $prTP.Value.p.PSObject.Properties) { $vTP = @($pp.Value); if ($vTP.Count -ge 3) { $portsTP[[string]$pp.Name] = @{ i = [double]$vTP[0]; o = [double]$vTP[1]; e = [double]$vTP[2]; s = $(if ($vTP.Count -ge 4) { [string]$vTP[3] } else { '' }) } } }
                        if ($portsTP.Count) { $topoPrec[[string]$prTP.Name] = @{ t = $tTP; ports = $portsTP } }
                    } catch {}
                }
            } catch {}
        }
        $sauverTopoPrec = {
            $oTP = [ordered]@{}
            foreach ($ipTP in @($topoPrec.Keys)) {
                $eTP = $topoPrec[$ipTP]; if (-not $eTP -or -not $eTP.t) { continue }
                $pTP = [ordered]@{}; foreach ($kTP in @($eTP.ports.Keys)) { $a = $eTP.ports[$kTP]; $pTP[[string]$kTP] = @([double]$a.i, [double]$a.o, [double]$a.e, [string]$a.s) }
                $oTP[[string]$ipTP] = [ordered]@{ t = ([datetime]$eTP.t).ToString('o'); p = $pTP }
            }
            [IO.File]::WriteAllText("$cheminTopoPrec.tmp", ($oTP | ConvertTo-Json -Depth 6 -Compress)); [IO.File]::Move("$cheminTopoPrec.tmp", $cheminTopoPrec, $true)
        }
        # (lot 270) les ports des switchs UniFi à leur dernière lecture, et le dernier calcul des boucles entre switchs
        $portsUnifiLus = @{}; $bouclesVues = Get-Date
        $topoEnVol = [System.Collections.Generic.List[object]]::new()
        # Équipements que les switchs voient en LLDP sans que le relevé les
        # connaisse, recalculés après chaque lecture de switch. Les vingt
        # premières minutes (le temps que chaque switch ait été lu une fois),
        # on les apprend sans les journaliser : sinon chaque redémarrage
        # réécrirait toute la liste dans le journal.
        $voisinsInconnus = @(); $voisinsSignales = @{}; $voisinsDepuis = Get-Date

        # imprimantes : consommables, compteur de pages, erreurs (Imprimantes.ps1).
        # Une lecture par heure et par imprimante, quatre à la fois : 107
        # imprimantes, deux secondes chacune, c'est une minute de travail par heure.
        $sImpr = & $section 'imprimantes'
        $imprActif = -not ($sImpr -and $sImpr.actif -eq $false)
        $imprCadenceMin = if ($sImpr -and $sImpr.cadenceMinutes) { [int]$sImpr.cadenceMinutes } else { 60 }
        $imprConcurrence = if ($sImpr -and $sImpr.concurrence) { [int]$sImpr.concurrence } else { 4 }
        $imprDelaiMs = if ($sImpr -and $sImpr.delaiMs) { [int]$sImpr.delaiMs } else { 2000 }
        $imprEnVol = [System.Collections.Generic.List[object]]::new()
        $imprAbandon = [System.Collections.Generic.List[object]]::new()
        $imprProchain = @{}
        $imprMenage = [datetime]::MinValue
        # la carte « à commander » repart des relevés gardés dans hotes.json :
        # pas d'accueil vide pendant la première passe après un redémarrage
        $consoEtat = Get-EtatConsommables -Hotes $hotes -Config $Config -Max 15

        # certificats (toutes les 6 heures)
        $sCert = & $section 'certificats'
        $certJoursAlerte = if ($sCert -and $sCert.joursAlerte) { [int]$sCert.joursAlerte } else { 30 }
        $certJoursCritique = if ($sCert -and $sCert.joursCritique) { [int]$sCert.joursCritique } else { 7 }
        # Les certificats lus sont gardés sur disque : sans cela, au redémarrage,
        # leurs alertes se refermaient (« rétabli ») le temps de les relire, puis
        # se rouvraient — un faux rétablissement notifié à chaque démarrage.
        $cheminCertifs = Join-Path $dossierDonnees 'certificats.json'
        $certifs = [ordered]@{}
        if ([IO.File]::Exists($cheminCertifs)) {
            try {
                foreach ($ce0 in @([IO.File]::ReadAllText($cheminCertifs) | ConvertFrom-Json)) {
                    if (-not $ce0.cle) { continue }
                    $o0 = [ordered]@{}; foreach ($pr0 in $ce0.PSObject.Properties) { $o0[$pr0.Name] = $pr0.Value }
                    # l'échéance a pu avancer pendant l'arrêt : on recalcule l'état
                    $ec0 = Get-EtatCertificat ([ordered]@{ ok = $true; expire = $(if ($o0.expire -is [datetime]) { $o0.expire.ToUniversalTime().ToString('o') } else { [string]$o0.expire }) }) -JoursAlerte 30 -JoursCritique 7
                    if ($o0.expire) { $o0.etat = $(if ($o0.cle -like 'hote|*' -and $ec0.etat -eq 'critique') { 'alerte' } else { $ec0.etat }); $o0.raison = $ec0.raison; $o0.jours = $ec0.jours }
                    $certifs[[string]$o0.cle] = $o0
                }
            } catch {}
        }
        $sauverCertifs = {
            try { [IO.File]::WriteAllText("$cheminCertifs.tmp", (@($certifs.Values) | ConvertTo-Json -Depth 5 -AsArray)); [IO.File]::Move("$cheminCertifs.tmp", $cheminCertifs, $true) } catch {}
        }
        $certEnVol = [System.Collections.Generic.List[object]]::new()
        $fileCertifs = [System.Collections.Generic.Queue[object]]::new()
        $dernierCertifs = [datetime]::MinValue

        # prévision de remplissage des disques (toutes les heures, par lots)
        $dernierePrevision = [datetime]::MinValue
        $filePrevision = [System.Collections.Generic.Queue[string]]::new()

        # adresses MAC (NetBIOS), pour la localisation sur les switchs
        $dernierMac = [datetime]::MinValue
        $enMaint = @{}
        $dernierCalcMaint = [datetime]::MinValue
        $empreinteMaintPrec = $null

        # traps SNMP
        $sTraps = & $section 'traps'
        $ecouteTraps = $null
        if (-not $Demo -and -not ($sTraps -and $sTraps.actif -eq $false)) {
            $portTraps = if ($sTraps -and $sTraps.port) { [int]$sTraps.port } else { 162 }
            try {
                $ecouteTraps = [System.Net.Sockets.UdpClient]::new($portTraps)
                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Réception des traps SNMP sur le port $portTraps"; categorie = 'Phare'; de = $null; vers = 'info' })
            }
            catch {
                $ecouteTraps = $null
                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Traps SNMP non reçus : port $portTraps indisponible ($($_.Exception.Message))"; categorie = 'Phare'; de = $null; vers = 'info' })
            }
        }

        # fenêtres de maintenance (persistées)
        $cheminMaint = Join-Path $dossierDonnees 'maintenances.json'
        $maintenances = [System.Collections.Generic.List[object]]::new()
        if ([IO.File]::Exists($cheminMaint)) {
            try { foreach ($m in @([IO.File]::ReadAllText($cheminMaint) | ConvertFrom-Json)) { $v = ConvertTo-FenetreMaintenance $m; if (-not $v.erreur) { $v.cree = [string]$m.cree; $maintenances.Add($v) } } } catch {}
        }
        $sauverMaint = {
            try { [IO.File]::WriteAllText("$cheminMaint.tmp", (@($maintenances) | ConvertTo-Json -Depth 5 -AsArray)); [IO.File]::Move("$cheminMaint.tmp", $cheminMaint, $true) }
            catch { $Partage.Erreur = "Sauvegarde maintenances : $($_.Exception.Message)" }
        }

        # Teams et GLPI
        $sTeams = & $section 'teams'
        $teamsActif = [bool]($sTeams -and $sTeams.actif -and $sTeams.webhook)
        $fileTeams = [System.Collections.Generic.List[object]]::new()
        $hookFileTeams = ''   # (lot 157) le webhook pour lequel la file attend : changé (essai ↔ actif), la file est vidée
        $dernierTeams = [datetime]::MinValue
        # (lot 172) LES RÉGLAGES DE GLPI : depuis la page (Réglages › GLPI : donnees/glpi.json, posé par le serveur web dans
        # $Partage.Glpi), sinon config.json — recalculés sans redémarrer. Dot-sourcé : il réaffecte $sGlpi, $glpiActif
        # (les tickets) et $glpiInventaire (la lecture des postes).
        $glpiTexte = [string]$Partage.Glpi
        $appliquerGlpi = {
            $sGlpi = $null
            if ($glpiTexte) { try { $sGlpi = $glpiTexte | ConvertFrom-Json -DateKind String } catch {} }
            if (-not $sGlpi) { $sGlpi = & $section 'glpi' }
            $glpiActif = [bool]($sGlpi -and $sGlpi.actif -and $sGlpi.url -and $sGlpi.userToken)
            # l'autorité interne qui signe le certificat de GLPI (glpi.ca, relatif à Phare) : les ouvriers (tickets,
            # inventaire) la reçoivent en chemin absolu
            if ($sGlpi -and ($sGlpi.PSObject.Properties.Name -contains 'ca') -and $sGlpi.ca) {
                $caG = [string]$sGlpi.ca; if (-not [IO.Path]::IsPathRooted($caG)) { $caG = Join-Path $Racine $caG }
                if ([IO.File]::Exists($caG)) { $sGlpi | Add-Member -NotePropertyName caChemin -NotePropertyValue $caG -Force }
            }
            # L'inventaire des postes lu dans GLPI (Glpi.ps1), toutes les trois heures : mémoire, processeur, disques,
            # BitLocker. Les tickets (glpi.actif) n'y sont pour rien.
            $glpiInventaire = [bool]($sGlpi -and ($sGlpi.PSObject.Properties.Name -contains 'inventaire') -and $sGlpi.inventaire -and $sGlpi.url -and $sGlpi.appToken -and $sGlpi.userToken -and -not $Demo)
            # les logiciels que visent les règles de sécurité (Securite.ps1) : l'ouvrier GLPI en lit les versions et les postes
            if ($sGlpi) { $sGlpi | Add-Member -NotePropertyName reglesLogiciels -NotePropertyValue @($script:REGLES_LOGICIELS | ForEach-Object { @{ motif = $_.motif } }) -Force }
        }
        . $appliquerGlpi
        $notifEnVol = [System.Collections.Generic.List[object]]::new()
        # Le résumé du matin (05/11) : config.json « resumeMatin » { actif, heure, jours,
        # canaux }, réglé par ~/phare-notifications.sh. Il passe par le relais de la
        # section courriel ou le canal de la section teams même quand les alertes en
        # temps réel y sont coupées (courriel.actif / teams.actif).
        $sResume = & $section 'resumeMatin'
        $heureResume = [TimeSpan]::new(7, 45, 0)
        if ($sResume -and $sResume.heure) { try { $heureResume = [TimeSpan]::Parse([string]$sResume.heure) } catch {} }
        $joursResume = if ($sResume -and $sResume.jours) { @(@($sResume.jours) | ForEach-Object { [int]$_ }) } else { @(1, 2, 3, 4, 5) }
        $cheminResume = Join-Path $dossierDonnees 'resume-matin.json'
        $resumeEtat = @{ dernierJour = ''; envoye = ''; erreur = ''; apercu = [datetime]::MinValue; essai = $false }
        if ([IO.File]::Exists($cheminResume)) {
            try { $rj = [IO.File]::ReadAllText($cheminResume) | ConvertFrom-Json; $resumeEtat.dernierJour = [string]$rj.dernierJour; $resumeEtat.envoye = [string]$rj.envoye; $resumeEtat.erreur = [string]$rj.erreur } catch {}
        }
        $sauverResume = {
            try { [IO.File]::WriteAllText($cheminResume, ([ordered]@{ dernierJour = $resumeEtat.dernierJour; envoye = $resumeEtat.envoye; erreur = $resumeEtat.erreur } | ConvertTo-Json)) }
            catch { $Partage.Erreur = "Résumé du matin : $($_.Exception.Message)" }
        }
        # les canaux réglés : le relais (serveur, expéditeur, destinataires) et le webhook
        $canauxResume = @()
        $voulusR = if ($sResume -and $sResume.canaux) { @($sResume.canaux) } else { @('courriel', 'teams') }
        if ('courriel' -in $voulusR -and $sMail -and $sMail.serveur -and $sMail.de -and @(@($sMail.destinataires) | Where-Object { $_ }).Count) { $canauxResume += 'courriel' }
        if ('teams' -in $voulusR -and $sTeams -and $sTeams.webhook) { $canauxResume += 'teams' }
        # (lot 149) LE CANAL RÉGLÉ DEPUIS LA PAGE ($Partage.Canal, posé par le serveur web : donnees/canal.json, sinon
        # config.json) : relais, webhook, résumé du matin, recalculés sans redémarrer. Dot-sourcé (il réaffecte ces variables).
        $appliquerCanal = {
            $cnA = $null; if ($canalTexte) { try { $cnA = $canalTexte | ConvertFrom-Json -DateKind String } catch {} }
            if ($cnA) {
                $secA = Get-SectionsCanal -Canal $cnA -Config $Config
                $sMail = $secA.mail; $sTeams = $secA.teams; $sResume = $secA.resume
                $teamsActif = [bool]($sTeams -and $sTeams.actif -and $sTeams.webhook)
                $heureResume = [TimeSpan]::new(7, 45, 0)
                if ($sResume.heure) { try { $heureResume = [TimeSpan]::Parse([string]$sResume.heure) } catch {} }
                $joursResume = if (@($sResume.jours).Count) { @(@($sResume.jours) | ForEach-Object { [int]$_ }) } else { @(1, 2, 3, 4, 5) }
                $canauxResume = @()
                $voulusR = @($sResume.canaux)
                if ('courriel' -in $voulusR -and $sMail -and $sMail.serveur -and $sMail.de -and @(@($sMail.destinataires) | Where-Object { $_ }).Count) { $canauxResume += 'courriel' }
                if ('teams' -in $voulusR -and $sTeams -and $sTeams.webhook) { $canauxResume += 'teams' }
            }
        }
        # (lot 172 : l'autorité de GLPI et $glpiInventaire sont posés par $appliquerGlpi, plus haut)
        $glpiInvEnVol = $null
        $glpiInvProchain = (Get-Date).AddMinutes(2)
        $glpiFiches = @{}   # id -> @{ sig; fiche }
        $etatGlpi = [ordered]@{ actif = $glpiInventaire; url = $(if ($sGlpi) { [string]$sGlpi.url } else { '' }); ok = $false; erreur = $null; lu = $null; ordinateurs = 0; rapproches = 0; chiffres = 0; nonChiffres = 0; partiels = 0; absents = $null }
        $dernierDoublons = [datetime]::MinValue   # postes vus à plusieurs adresses (Merge-DoublonsPostes)

        # --- sécurité (03/11) : logiciels à risque, veille du CERT-FR, versions de
        # l'infrastructure, SMBv1 — onglet « Sécurité » ---
        $etatSecurite = [ordered]@{ calcule = $null; logiciels = @(); veille = [ordered]@{ lu = $null; erreur = $null; concernes = @(); avis = 0; kevLu = $null }; infra = @(); exposition = $null }
        $glpiInstallations = $null; $glpiCatalogue = @(); $glpiVersion = $null
        # (lot 278) la PREMIÈRE veille après un démarrage attend la première lecture de GLPI (30 min au plus) : partie avant, sans la
        # version de GLPI ni ses logiciels, elle effaçait les avis de GLPI (40 alertes « Conteneur glpi » refermées puis rouvertes
        # depuis le 01/12) et ceux des postes, jusqu'à la veille suivante
        $glpiLuDepuisDemarrage = $false; $demarrageCollecte = Get-Date
        $cheminVeille = Join-Path $dossierDonnees 'veille.json'
        $cheminKev = Join-Path $dossierDonnees 'kev.json'
        $veilleAvis = [ordered]@{}   # ref -> avis (90 jours)
        $kevCache = @{ lu = $null; ids = @(); rancon = @(); produits = @{} }   # (ADRIA, 23/12) produits : ce que vise chaque faille
        if ([IO.File]::Exists($cheminVeille)) { try { foreach ($av in @([IO.File]::ReadAllText($cheminVeille) | ConvertFrom-Json -Depth 20)) { if ($av.ref) { $veilleAvis[[string]$av.ref] = $av } } } catch {} }
        if ([IO.File]::Exists($cheminKev)) { try { $kj = [IO.File]::ReadAllText($cheminKev) | ConvertFrom-Json; $kpr = @{}; $kpp = $kj.PSObject.Properties['produits']; if ($kpp -and $kpp.Value) { foreach ($kq in $kpp.Value.PSObject.Properties) { $kpr[$kq.Name] = [string]$kq.Value } }; $kevCache = @{ lu = [string]$kj.lu; ids = @($kj.ids); rancon = @($kj.rancon); produits = $kpr } } catch {} }
        $veilleActive = -not $Demo
        # (lot 175) les bibliothèques des conteneurs (jsDelivr, OSV) : comme la veille, sauf pour l'éprouver (PHARE_BIB_ESSAI=1)
        $bibActive = (-not $Demo) -or $env:PHARE_BIB_ESSAI -eq '1'
        $veilleEnVol = $null; $veilleProchain = (Get-Date).AddMinutes(4)
        $infraEnVol = $null; $infraProchain = (Get-Date).AddMinutes(3)
        $fortiWifiEnVol = $null; $fortiWifiProchain = (Get-Date).AddMinutes(1)   # (ADRIA) bornes FortiAP
        $vmsArp = @{}; $vmsArpProchain = (Get-Date).AddMinutes(4)   # (ADRIA) VM muettes au ping, vues dans l'ARP des switchs
        $smb1EnVol = $null; $smb1Prochain = (Get-Date).AddMinutes(6)
        # (lot 164) communautés SNMP par défaut. (lot 170, 27/11, ses courriels de l'onduleur de la DG : « tentative d'accès à
        # l'interface SNMP par un utilisateur non autorisé à partir de 10.10.254.56 » — un essai à chaque redémarrage de Phare,
        # cinq cet après-midi) : une fois par SEMAINE, à compter du dernier test enregistré, plus à chaque démarrage
        $snmpDefEnVol = $null; $snmpDefProchain = $null
        $snmpV3EnVol = $null; $snmpV3Prochain = $null   # (lot 199) l'inventaire SNMPv3
        # (lot 165) les versions publiées de NSClient++ (GitHub), une fois par jour, gardées sur disque pour les jours sans Internet
        $cheminNscp = Join-Path $dossierDonnees 'nscp-versions.json'
        $script:NscpVersions = @(); $script:NscpRef = ''
        # (lot 278) relue ENTIÈRE : seules la version et la date étaient gardées — « version de sécurité » (secu, cves) perdue, aucun
        # agent ne paraissait plus en retard au démarrage : 474 alertes « agent NSClient++ » refermées puis rouvertes 10 à 24 min
        # plus tard (après la lecture GitHub) en 109 redémarrages, depuis le 20/11
        if ([IO.File]::Exists($cheminNscp)) { try { $jn = [IO.File]::ReadAllText($cheminNscp) | ConvertFrom-Json -DateKind String; $script:NscpVersions = @(@($jn.versions) | Where-Object { $_ -and $_.v } | ForEach-Object { $eN = $_; @{ v = [string]$eN.v; le = [string]$eN.le; secu = [bool]$eN.secu; notesSecu = [bool]$eN.notesSecu; cves = @(@($eN.cves) | Where-Object { $_ } | ForEach-Object { [string]$_ }) } }) } catch {} }
        $nscpEnVol = $null; $nscpProchain = (Get-Date).AddMinutes(8)

        # --- supervision avancée : métriques (volatiles) + magasin d'alertes (persisté) ---
        # (lot 277, revue du 11/12) une section de config.json qui ne donne qu'une PARTIE des réglages garde les valeurs par
        # défaut des autres. Avant, elle remplaçait les défauts en bloc : un seuil absent valait $null, et « 40 -gt $null » est
        # vrai — une section « alertes » réduite à { "disqueAlertePct": 15 } donnait, sur une machine saine, « Mémoire saturée :
        # 40 % » en critique, « Processeur à 12 % » et « Non vu depuis quelques secondes », et taisait le disque critique (essai
        # sur Get-AlertesMachine). Une valeur donnée, même 0 ou false, est gardée ; seule une clé absente ou nulle est complétée.
        $completerSection = {
            param($Valeur, $Defaut)
            $r = [ordered]@{}
            foreach ($p in $Defaut.PSObject.Properties) { $r[$p.Name] = $p.Value }
            if ($Valeur -is [System.Collections.IDictionary]) { foreach ($k in @($Valeur.Keys)) { if ($null -ne $Valeur[$k]) { $r[[string]$k] = $Valeur[$k] } } }
            elseif ($null -ne $Valeur) { foreach ($p in $Valeur.PSObject.Properties) { if ($null -ne $p.Value) { $r[$p.Name] = $p.Value } } }
            [pscustomobject]$r
        }
        $sMet = & $completerSection $(if ($Config.PSObject.Properties.Name -contains 'metriques') { $Config.metriques }) ([pscustomobject]@{ actif = $true; cadenceSec = 300; delaiSec = 8; concurrence = 4; protocole = 'Dcom' })
        $seuils = & $completerSection $(if ($Config.PSObject.Properties.Name -contains 'alertes') { $Config.alertes }) ([pscustomobject]@{ disqueAlertePct = 10; disqueCritiquePct = 5; ramAlertePct = 90; ramCritiquePct = 97; cpuAlertePct = 95; nonVuJours = 3; snmpCommunaute = '' })
        $commSnmp = if ($seuils.PSObject.Properties.Name -contains 'snmpCommunaute' -and $seuils.snmpCommunaute) { [string]$seuils.snmpCommunaute } else { 'public' }
        # agents NSClient++ déjà déployés sur le parc : source principale des métriques
        $sAgent = & $completerSection $(if ($Config.PSObject.Properties.Name -contains 'agent') { $Config.agent }) ([pscustomobject]@{ actif = $true; port = 12489; delaiMs = 1500; motDePasse = ''; lecteurs = @('C', 'D', 'E', 'F') })   # (lot 277) complétée de même
        $mdpAgent = if (($sAgent.PSObject.Properties.Name -contains 'motDePasse') -and $sAgent.motDePasse) { [string]$sAgent.motDePasse } else { '' }
        $portAgent = if (($sAgent.PSObject.Properties.Name -contains 'port') -and $sAgent.port) { [int]$sAgent.port } else { 12489 }
        # (lot 155) LES ACCÈS RÉGLÉS DEPUIS LA PAGE ($Partage.Acces, posé par le serveur web : donnees/acces.json, sinon
        # config.json) : plusieurs communautés SNMP, plusieurs mots de passe d'agent, le port de l'agent. Chaque équipement
        # retient l'identifiant de ce qui lui a répondu (snmpCommId, agentMdpId) — jamais le secret. Dot-sourcé.
        $accesTexte = ''
        $commsSnmp = @(@{ id = 'config'; valeur = $commSnmp }); $mdpsAgent = @(if ($mdpAgent) { @{ id = 'config'; valeur = $mdpAgent } })
        $appliquerAcces = {
            $acA = $null; if ($accesTexte) { try { $acA = $accesTexte | ConvertFrom-Json -DateKind String } catch {} }
            if ($acA) {
                $cA = @(foreach ($e in @($acA.snmp.communautes)) { if ($e -and $e.valeur) { @{ id = [string]$e.id; valeur = [string]$e.valeur } } })
                if ($cA.Count) { $commsSnmp = $cA; $commSnmp = [string]$cA[0].valeur }
                $mdpsAgent = @(foreach ($e in @($acA.agent.motsDePasse)) { if ($e -and $e.valeur) { @{ id = [string]$e.id; valeur = [string]$e.valeur } } })
                $mdpAgent = if ($mdpsAgent.Count) { [string]$mdpsAgent[0].valeur } else { '' }
                if ($acA.agent.port) { $portAgent = [int]$acA.agent.port }
            }
        }
        $lecteursAgent = if (($sAgent.PSObject.Properties.Name -contains 'lecteurs') -and @($sAgent.lecteurs).Count) { @($sAgent.lecteurs) } else { @('C', 'D', 'E', 'F') }
        $estWindows = { param($t) $t -in @('Machine Windows', 'Serveur Windows', 'Poste Windows', 'Controleur de domaine', 'Base de donnees', 'Serveur web', 'Hote') }
        # (lot 277, revue du 11/12) LE PREMIER CONTACT AVEC UN AGENT NSClient++. Le mot de passe des agents — le même pour tous
        # les serveurs — partait vers tout agent jamais lu, quel que soit son certificat : une machine posée sur le réseau, le
        # port 12489 ouvert et prise pour un serveur Windows, l'aurait reçu. Un agent JAMAIS LU ne le reçoit plus que si sa
        # machine est un ordinateur de l'annuaire ET que le DNS la place à cette adresse (le nom de l'annuaire résout vers
        # elle) — si la collecte ne lit pas l'annuaire (pas de compte de service, le cas en production) : si le DNS confirme dans
        # les deux sens (l'adresse a ce nom, le nom a cette adresse) —, ou si on lui a fait confiance depuis sa fiche. Les agents
        # déjà lus (empreinte retenue, ou déjà lus en clair) ne changent pas. Une décision est gardée une heure par adresse ;
        # l'annuaire lu par la collecte mais pas encore arrivé (démarrage) : on attend, 30 min au plus (lot 279).
        $confianceAgents = @{}
        $agentDeConfiance = {
            param($r)
            $ipC = [string]$r.ip
            $cC = $confianceAgents[$ipC]
            if ($cC -and ((Get-Date) - $cC.le).TotalMinutes -lt 60) { return $cC }
            $nomC = ([string]$r.nom).Trim().TrimEnd('.').ToLowerInvariant()
            $courtC = ($nomC -split '\.')[0]
            $resC = @{ ok = $false; attendre = $false; motif = ''; le = Get-Date }
            # (lot 279) l'annuaire ne compte que si la COLLECTE le lit (compte de service : $ldapActif) — en production, il ne sert
            # qu'à la connexion des personnes et $osAD reste vide : on attendait alors sans fin. Et l'attente s'arrête à 30 min.
            $avecAnnuaire = [bool]($ldapActif -and ((Get-Date) - $demarrageCollecte).TotalMinutes -lt 30)
            $resoudre = { param($n) $l = @(); try { $tR = [System.Net.Dns]::GetHostAddressesAsync([string]$n); if ($tR.Wait(2000)) { $l = @($tR.Result | ForEach-Object { $_.ToString() }) } } catch {}; $l }
            if ($osAD.Count) {
                if (-not $nomC) { $resC.motif = 'machine sans nom' }
                elseif (-not ($osAD.ContainsKey($nomC) -or $osAD.ContainsKey($courtC))) { $resC.motif = 'machine absente de l''annuaire' }
                else {
                    $domC = if ($sAnn -and $sAnn.domaine) { ([string]$sAnn.domaine).Trim().ToLowerInvariant() } else { '' }
                    $fqC = if ($nomC.Contains('.')) { $nomC } elseif ($domC) { "$courtC.$domC" } else { $courtC }
                    if (@(& $resoudre $fqC) -contains $ipC) { $resC.ok = $true } else { $resC.motif = "le DNS ne place pas $fqC à cette adresse" }
                }
            }
            elseif ($avecAnnuaire) { $resC.attendre = $true; return $resC }   # l'annuaire n'est pas encore lu : rien n'est décidé
            else {
                $nomPtr = ''
                try { $tP = [System.Net.Dns]::GetHostEntryAsync($ipC); if ($tP.Wait(2000)) { $nomPtr = [string]$tP.Result.HostName } } catch {}
                if (-not $nomPtr -or $nomPtr -eq $ipC) { $resC.motif = 'son adresse n''a pas de nom dans le DNS' }
                elseif (@(& $resoudre $nomPtr) -contains $ipC) { $resC.ok = $true }
                else { $resC.motif = "le DNS ne confirme pas $nomPtr à cette adresse" }
            }
            $confianceAgents[$ipC] = $resC
            return $resC
        }
        # (ADRIA, 23/12, « Phare ne lit pas l'agent des Hyper-V ») un hyperviseur n'était jamais demandé à l'agent : pensé pour
        # VMware, qui n'en a pas. Un Hyper-V est un Windows : son agent est lu quand son port est ouvert (vu au relevé). Le même
        # serveur connu à plusieurs adresses (un hyperviseur : son adresse et celle du cluster) n'est lu qu'à UNE — celle déjà lue, autorisée ou
        # confirmée par le DNS, la plus basse s'il y en a deux —, sinon ses alertes sortiraient en double.
        $agentPossible = {
            param($r)
            if (& $estWindows $r.type) { return $true }
            if ([string]$r.type -ne 'Hyperviseur') { return $false }
            $aPort = $false; try { $aPort = @($r.services | Where-Object { [int]$_.port -eq [int]$portAgent }).Count -gt 0 } catch {}
            if (-not $aPort) { return $false }
            $sur = { param($x) if (($x.Contains('agentEmpreinte') -and $x.agentEmpreinte) -or ($x.Contains('agentOk') -and $x.agentOk) -or ($x.Contains('agentAutorise') -and $x.agentAutorise)) { return $true }; $cX = & $agentDeConfiance $x; return [bool]($cX.ok -or $cX.attendre) }
            $k = & $identiteServeur $r; if (-not $k) { return $true }
            $moi = & $sur $r
            foreach ($o in @($hotes.Values)) {
                if ([string]$o.type -ne 'Hyperviseur' -or [string]$o.ip -eq [string]$r.ip -or (& $identiteServeur $o) -ne $k -or -not (& $sur $o)) { continue }
                if ($moi -and [version][string]$o.ip -gt [version][string]$r.ip) { continue }
                # l'autre adresse suffit : l'ancien échec posé sur celle-ci ne veut plus rien dire
                if ($r.Contains('metriques') -and $r.metriques -and -not $r.metriques.disponible) { $r.Remove('metriques') }
                return $false
            }
            return $true
        }
        # (lot 72) un serveur Linux n'a pas d'agent NSClient++ : sa mémoire, son processeur et ses disques se lisent en
        # SNMP (snmpd, Host-Resources-MIB) — le même bloc `metriques` que l'agent, donc les mêmes alertes et jauges
        $estLinuxSnmp = { param($t) $t -in @('Serveur Linux', 'Hote Linux / SSH') }
        $integrerRessources = {
            param($Rh, $Resm)
            $Rh.metriques = $Resm
            if ($Resm -and $Resm.disponible) {
                # trace d'une mesure réussie : une machine jamais lue n'est pas en panne (état de déploiement),
                # seule une machine qui lisait et ne lit plus mérite l'alerte « métriques indisponibles »
                $Rh.mesureOk = (Get-Date).ToString('o')
                if ($Resm.sysName -and -not $Rh.nom -and -not $Rh.nomManuel) { $Rh.nom = [string]$Resm.sysName }
                # (lot 73) la machine qui héberge Phare : le nom que lui donne son système prime sur celui d'un
                # conteneur ou du DNS (« portail.fmt.local » alors qu'elle s'appelle SRV-Docker)
                if ($Rh.local -and $Resm.sysName -and -not $Rh.nomManuel) { $Rh.nom = [string]$Resm.sysName }
            }
        }
        # Surveillance par ping. Les valeurs par défaut tiennent compte d'un parc
        # étalé sur 54 sites derrière des liaisons routées : 800 ms suffisaient au
        # datacenter mais pas aux antennes, d'où des « injoignable » qui se
        # résolvaient seuls au cycle suivant.
        $sSurvDef = [pscustomobject]@{ cadenceSec = 30; delaiPingMs = 1500; delaiConfirmationMs = 2500; echecsAvantAlerte = 2; maxHotes = 400 }
        $sSurv = if (($Config.PSObject.Properties.Name -contains 'surveillance') -and $Config.surveillance) { $Config.surveillance } else { $sSurvDef }
        foreach ($cle in @('cadenceSec', 'delaiPingMs', 'delaiConfirmationMs', 'echecsAvantAlerte', 'maxHotes')) {
            if (-not ($sSurv.PSObject.Properties.Name -contains $cle) -or -not $sSurv.$cle) {
                $sSurv | Add-Member -NotePropertyName $cle -NotePropertyValue $sSurvDef.$cle -Force
            }
        }
        $mesuresEnVol = [System.Collections.Generic.List[object]]::new()
        # mesures arrêtées pour délai dépassé : libérées dès que leur arrêt aboutit
        $mesuresAbandon = [System.Collections.Generic.List[object]]::new()
        $dernierCycleMet = [datetime]::MinValue
        # Au démarrage, on redonne sa chance à l'AGENT sur toute machine qui n'est
        # pas un équipement réseau. Un hôte dont l'agent refusait la connexion
        # avait basculé en SNMP ; si les autorisations ont changé depuis (GPO sur
        # « allowed hosts »), il doit repartir sur l'agent sans attendre un cycle
        # SNMP infructueux — ni rester bloqué dessus s'il répond aux deux.
        $relances = 0
        foreach ($ipk in @($hotes.Keys)) {
            $rk = $hotes[$ipk]
            if ($rk.snmpPrefere -and -not (Test-MesureParSnmp $rk.type)) {
                $rk.snmpPrefere = $false; $relances++
            }
        }
        # Un équipement sans agent n'a pas de bloc `metriques` à fournir : celui
        # qu'il porte est un reliquat d'un cycle où on l'a interrogé à tort avec
        # l'agent. On l'efface, sinon il continue de produire indéfiniment une
        # fausse alerte « Métriques indisponibles : Agent injoignable », alors
        # que la machine est lue correctement en SNMP par ailleurs.
        $nettoyes = 0
        foreach ($ipk in @($hotes.Keys)) {
            $rk = $hotes[$ipk]
            if (-not (Test-MesureParSnmp $rk.type)) { continue }
            if ($rk.Contains('metriques') -and $rk.metriques -and -not $rk.metriques.disponible) { $rk.Remove('metriques'); $nettoyes++ }
        }
        if ($nettoyes) {
            & $sauverHotes
            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$nettoyes équipement(s) SNMP nettoyé(s) d'un relevé d'agent périmé"; categorie = 'Phare'; de = $null; vers = 'info' })
        }

        if ($relances) {
            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$relances machine(s) repassée(s) sur l'agent NSClient++ au démarrage"; categorie = 'Phare'; de = $null; vers = 'info' })
            & $sauverHotes
        }
        $cheminAlertes = Join-Path $dossierDonnees 'alertes.json'
        # conditions vues mais pas encore confirmées (Merge-Alertes) : id -> premier instant vu
        $alertesEnAttente = @{}
        $delaisConfirmation = $null
        try { if ($seuils.PSObject.Properties.Name -contains 'confirmationSec' -and $seuils.confirmationSec) { $delaisConfirmation = $seuils.confirmationSec } } catch {}
        $alertes = [ordered]@{}
        if ([IO.File]::Exists($cheminAlertes)) {
            try { foreach ($a in @([IO.File]::ReadAllText($cheminAlertes) | ConvertFrom-Json)) {
                if ($a.id) {
                    $h = [ordered]@{}; foreach ($pr in $a.PSObject.Properties) { $h[$pr.Name] = $pr.Value }
                    if ($h.Contains('depuis') -and $h['depuis']) { try { $h['depuis'] = ([datetimeoffset]$h['depuis']).ToString('o') } catch {} }
                    $alertes[[string]$a.id] = $h
                }
            } } catch {}
        }
        # acquittements d'alertes refermées depuis moins de 24 h : une alerte qui
        # se rouvre les retrouve (Merge-Alertes, 03/11) — gardés sur disque, pour
        # qu'un redémarrage ne les oublie pas non plus
        $cheminAcquis = Join-Path $dossierDonnees 'acquittements-recents.json'
        $acquisRecents = @{}; $acquisSignature = ''
        if ([IO.File]::Exists($cheminAcquis)) {
            try { foreach ($pr in ([IO.File]::ReadAllText($cheminAcquis) | ConvertFrom-Json).PSObject.Properties) {
                $acquisRecents[$pr.Name] = @{ acquitte = $pr.Value.acquitte; gravite = [string]$pr.Value.gravite; clos = [datetime]$pr.Value.clos; recurrent = [bool]$pr.Value.recurrent }
            } } catch {}
        }
        # Ce qui revient (05/11) : pour chaque alerte — et chaque prise de poste
        # instable —, ses apparitions des 7 derniers jours. « 12 fois en 7 jours »
        # se lit sur l'alerte, sa prise en charge couvre ses retours (Merge-Alertes),
        # la télé ne clignote plus pour elle, et l'onglet Alertes liste ce qui
        # revient souvent, ouvert ou non. Gardé sur disque ; au premier démarrage,
        # tiré du journal. id -> @{ fois = dates; nom; site; cible; raison; gravite; poste }
        $cheminRecurrences = Join-Path $dossierDonnees 'recurrences.json'
        $recurrences = @{}; $recurrencesEtat = @{ sale = $false; purge = [datetime]::MinValue }
        $prisesVues = @{}   # prise de poste instable -> @{ debut; vu } (l'épisode en cours)
        # (ConvertFrom-Json rend déjà des dates pour les chaînes ISO)
        $lireDate = { param($s) if ($s -is [datetime]) { return $s }; try { [datetime]::Parse([string]$s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind) } catch { $null } }
        if ([IO.File]::Exists($cheminRecurrences)) {
            try { foreach ($pr in ([IO.File]::ReadAllText($cheminRecurrences) | ConvertFrom-Json).PSObject.Properties) {
                $v = $pr.Value; $fois = [System.Collections.Generic.List[datetime]]::new()
                foreach ($f in @($v.fois)) { $dt = & $lireDate $f; if ($dt) { $fois.Add($dt.ToLocalTime()) } }
                $recurrences[$pr.Name] = @{ fois = $fois; nom = [string]$v.nom; site = [string]$v.site; cible = [string]$v.cible; raison = [string]$v.raison; gravite = [string]$v.gravite; poste = [bool]$v.poste }
            } } catch {}
        }
        elseif ([IO.File]::Exists($cheminJournal)) {
            # une ouverture d'alerte : « de » vide, « vers » alerte ou critique
            $limiteR = (Get-Date).AddDays(-7)
            try { foreach ($l in [IO.File]::ReadLines($cheminJournal)) {
                if (-not $l.Contains('"categorie":"Alerte"') -or -not $l.Contains('"de":null')) { continue }
                try { $e = $l | ConvertFrom-Json } catch { continue }
                if (-not $e.id -or [string]$e.vers -notin @('alerte', 'critique')) { continue }
                $dt = & $lireDate $e.date
                if (-not $dt -or $dt.ToLocalTime() -lt $limiteR) { continue }
                # (une « saturation » au-delà de la vitesse du port était une erreur de
                # mesure, pas un incident : 24 en une semaine sur SW0801, lot 36)
                if ([string]$e.raison -match "(saturé : |jusqu'à )(\d+) %" -and [int]$Matches[2] -gt 110) { continue }
                $idR = [string]$e.id
                if (-not $recurrences.ContainsKey($idR)) { $recurrences[$idR] = @{ fois = [System.Collections.Generic.List[datetime]]::new(); poste = $false } }
                $r = $recurrences[$idR]; $r.fois.Add($dt.ToLocalTime())
                $r.cible = [string]$e.cible; $r.raison = [string]$e.raison; $r.gravite = [string]$e.vers
                $r.nom = ([string]$e.libelle -split ' : ')[0]
            } } catch {}
            $recurrencesEtat.sale = $true
        }
        # une apparition de plus (ouverture d'alerte, nouvel épisode d'une prise de poste)
        $noterApparition = {
            param([string]$Id, $Infos, [datetime]$Quand)
            if (-not $recurrences.ContainsKey($Id)) { $recurrences[$Id] = @{ fois = [System.Collections.Generic.List[datetime]]::new(); poste = $false } }
            $r = $recurrences[$Id]; $r.fois.Add($Quand)
            if ($Infos) { foreach ($k in 'nom', 'site', 'cible', 'raison', 'gravite', 'poste') { if ($null -ne $Infos[$k]) { $r[$k] = $Infos[$k] } } }
            $recurrencesEtat.sale = $true
        }
        # Les retours passés des prises d'un switch (tirés du journal, quand elles
        # ouvraient encore des alertes) : celles d'un simple poste rejoignent la
        # liste des prises de postes, et quittent « Revient souvent » (05/11).
        $marquerPrisesPostes = {
            param([string]$IpSwitch, $Ports, $Branches)
            $cles = @($recurrences.Keys | Where-Object { $_.StartsWith("$IpSwitch|port-") -and $_ -match '\|port-(bagotte|coupe|err|duplex)-' -and -not $recurrences[$_].poste })
            if (-not $cles.Count) { return }
            $triR = Split-AlertesPrises -Alertes @($cles | ForEach-Object { @{ slug = ($_ -split '\|', 2)[1] } }) -Ports $Ports -Branches $Branches
            foreach ($x in @($triR.postes)) { $recurrences["$IpSwitch|$($x.slug)"].poste = $true; $recurrencesEtat.sale = $true }
        }
        # Les machines branchées sur chaque prise de chaque switch (leur dernière
        # place connue, vue depuis moins de 30 jours) : ip du switch -> nom du
        # port -> enregistrements. Sert au tri des alertes de prise (05/11).
        $branchesDesSwitchs = {
            Set-StrictMode -Off
            $res = @{}; $limiteB = (Get-Date).AddDays(-30)
            foreach ($rb in @($hotes.Values)) {
                $b = $rb.branchement
                if (-not $b -or -not $b.switchIp) { continue }
                $vuB = & $lireDate $b.vu
                if ($vuB -and $vuB -lt $limiteB) { continue }
                $ks = [string]$b.switchIp; $kp = [string]$b.port
                if (-not $res.ContainsKey($ks)) { $res[$ks] = @{} }
                if (-not $res[$ks].ContainsKey($kp)) { $res[$ks][$kp] = [System.Collections.Generic.List[object]]::new() }
                $res[$ks][$kp].Add($rb)
            }
            return $res
        }
        # --- référentiel documenté (schéma réseau) ---
        # Phare découvre le RÉEL ; ce fichier décrit ce qui est DOCUMENTÉ. Il
        # apporte le pôle de rattachement de chaque site, le type de liaison, la
        # passerelle attendue, l'IPBX, et la liste des serveurs avec leurs rôles.
        # Absent, tout continue de fonctionner : c'est un enrichissement.
        $cheminRef = Join-Path $dossierDonnees 'referentiel.json'
        $refSites = @{}; $refServeurs = @{}; $refParNom = @{}; $refPoles = @()
        if ([IO.File]::Exists($cheminRef)) {
            try {
                $ref = [IO.File]::ReadAllText($cheminRef) | ConvertFrom-Json
                foreach ($s in @($ref.sites)) { if ($s.cidr) { $refSites[[string]$s.cidr] = $s } }
                foreach ($v in @($ref.serveurs)) {
                    if ($v.ip) { $refServeurs[[string]$v.ip] = $v }
                    # rapprochement de secours par le nom : une machine peut avoir
                    # changé d'adresse sans que le schéma ait été remis à jour
                    foreach ($n in @([string]$v.nom, [string]$v.dns)) {
                        if (-not $n) { continue }
                        $court = ($n -split '\.')[0].ToLowerInvariant()
                        if ($court -and -not $refParNom.ContainsKey($court)) { $refParNom[$court] = $v }
                        $plein = $n.ToLowerInvariant()
                        if (-not $refParNom.ContainsKey($plein)) { $refParNom[$plein] = $v }
                    }
                }
                if ($ref.poles) { $refPoles = @($ref.poles) }
            } catch { $Partage.Erreur = "Référentiel illisible : $($_.Exception.Message)" }
        }
        # (lot 105, 19/11) Le document d'adressage « DTA 0008 Rév 00 - Infra - Adressage IP fixe » : beaucoup d'anciennes
        # lignes, et du vrai (10.10.23.146 et .147 : l'anti-fugues Live Step que Phare prenait pour des MAC suspectes). Seules les
        # correspondances JUGÉES JUSTES, croisées avec ce que Phare voit, sont reprises (moteur/adressage-dta0008.json) : un nom et
        # une description ; pour 19 d'entre elles, le type. Champs à part (nomAdressage, noteAdressage) : $appliquerRoles efface
        # ceux du schéma réseau sur les machines qui n'y figurent pas. Le type vaut classement manuel (typeSource = 'DTA 0008'),
        # posé UNE fois (adressageApplique) : l'exploitant peut le changer ou revenir à la détection, il n'est pas reposé.
        $adressage = @{}
        try {
            # (lot 170) donnees/adressage.json pour un autre parc (même format : [{ ip ; nom ; note ; type }]) ; celui de la FMT
            # reste moteur/adressage-dta0008.json — l'un comme l'autre hors du dépôt
            foreach ($cheminAdr in @((Join-Path $dossierDonnees 'adressage.json'), (Join-Path (Join-Path $Racine 'moteur') 'adressage-dta0008.json'))) {
                if (-not (Test-Path -LiteralPath $cheminAdr)) { continue }
                foreach ($x in @(Get-Content -LiteralPath $cheminAdr -Raw | ConvertFrom-Json)) { if ($x.ip) { $adressage[[string]$x.ip] = $x } }
                break
            }
        } catch { $Partage.Erreur = "Document d'adressage illisible : $($_.Exception.Message)" }
        $appliquerAdressage = {
            foreach ($ch in @(Set-AdressageDocumente -Hotes $hotes -Adressage $adressage)) {
                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$($ch.ip) ($($ch.nom)) : classé « $($ch.type) » d'après les équipements déclarés (était « $($ch.avant) »)"; categorie = 'Machine'; cible = $ch.ip; de = $null; vers = 'info' })
                & $surveillerSiAppelMalade $hotes[$ch.ip]
            }
        }
        # Rôle documenté d'une machine : AD, DHCP, DNS, WSUS, RADIUS… Phare ne
        # peut pas le deviner depuis le réseau ; le schéma, lui, le sait.
        $appliquerRoles = {
            if ($refServeurs.Count -eq 0) { return }
            foreach ($ipk in @($hotes.Keys)) {
                $rh = $hotes[$ipk]
                $d = $null
                if ($refServeurs.ContainsKey([string]$ipk)) { $d = $refServeurs[[string]$ipk] }
                elseif ($rh.nom) {
                    $n = ([string]$rh.nom).ToLowerInvariant()
                    if ($refParNom.ContainsKey($n)) { $d = $refParNom[$n] }
                    else { $c = ($n -split '\.')[0]; if ($refParNom.ContainsKey($c)) { $d = $refParNom[$c] } }
                }
                if ($null -eq $d) {
                    foreach ($cle in @('roles', 'nomDocumente', 'noteDocumentee', 'zoneDocumentee')) {
                        if ($rh.Contains($cle)) { $rh.Remove($cle) }
                    }
                    continue
                }
                $rh.roles = @($d.roles)
                $rh.nomDocumente = [string]$d.nom
                $rh.zoneDocumentee = [string]$d.zone
                if ($d.note) { $rh.noteDocumentee = [string]$d.note }
                elseif ($rh.Contains('noteDocumentee')) { $rh.Remove('noteDocumentee') }

                # Un équipement décrit dans le schéma mérite d'être surveillé : il y
                # figure parce qu'il compte. On respecte toutefois un choix explicite
                # de l'exploitant (bouton « Surveiller » de la fiche machine).
                if (-not $rh.surveilleManuel) { $rh.surveille = $true }

                # Le type documenté est désormais arbitré par Resolve-TypeHote, qui
                # est le SEUL endroit à en décider. On se contente de signaler que
                # le schéma a servi, pour l'afficher dans la fiche.
                if (-not $rh.typeManuel -and (Get-TypeDocumente -Documente $d)) { $rh.typeDocumente = $true }
                elseif ($rh.Contains('typeDocumente')) { $rh.Remove('typeDocumente') }

                # PORTS : comparer ce qui est documenté à ce qui est réellement
                # ouvert. Un port ouvert non prévu est le signe d'un service
                # installé à l'insu de la documentation — leur propre schéma
                # signale déjà « SQL 1433 actif » sur SRV-COMPTA de cette façon.
                $portsDoc = @($d.ports)
                if ($portsDoc.Count -and $rh.services) {
                    $ouverts = @()
                    try { $ouverts = @($rh.services | ForEach-Object { [int]$_.port }) } catch { $ouverts = @() }
                    # Empreinte inexploitable : le pare-feu devant 10.10.254.0/24 complète
                    # le handshake sur n'importe quel port. Signature : FTP, SMTP, POP3 et
                    # IMAP tous « ouverts » à la fois. On s'abstient de comparer.
                    $bidon = (21 -in $ouverts -and 25 -in $ouverts -and 110 -in $ouverts -and 143 -in $ouverts)
                    if ($ouverts.Count -gt 0 -and -not $bidon) {
                        $enPlus = @($ouverts | Where-Object { $_ -notin $portsDoc } | Sort-Object)
                        if ($enPlus.Count) { $rh.portsEnPlus = $enPlus } elseif ($rh.Contains('portsEnPlus')) { $rh.Remove('portsEnPlus') }
                        # N'ALERTER QUE SUR CE QUI COMPTE. Un écart de port n'est pas en soi
                        # un problème : 139 va avec 445, 515 et 631 vont avec 9100 sur une
                        # imprimante. Ce qui mérite qu'on se déplace, c'est une base de
                        # données, une prise de main à distance ou un protocole en clair
                        # là où la documentation n'en prévoyait pas.
                        $sensibles = @($enPlus | Where-Object { $_ -in $script:PORTS_SENSIBLES.Keys })
                        if ($sensibles.Count) { $rh.portsSensibles = $sensibles } elseif ($rh.Contains('portsSensibles')) { $rh.Remove('portsSensibles') }
                    }
                    else {
                        foreach ($k in @('portsEnPlus', 'portsSensibles')) { if ($rh.Contains($k)) { $rh.Remove($k) } }
                    }
                    $rh.portsDocumentes = $portsDoc
                }
            }
        }
        # Pôle d'un site : celui du référentiel, sinon déduit du type. Le siège et
        # les datacenters n'ont pas de pôle métier : ils forment le cœur.
        $poleDuSite = {
            param($s)
            $cd = [string]$s.cidr
            if ($refSites.ContainsKey($cd) -and $refSites[$cd].pole) { return [string]$refSites[$cd].pole }
            if ([string]$s.type -in @('datacenter', 'dmz', 'serveurs', 'vpn')) { return 'Infrastructure' }
            if ([string]$s.code -in @('01', '1', '101', '108')) { return 'Infrastructure' }
            return 'Autres'
        }

        # --- renommages de sites ---
        # Les établissements changent de nom ; l'annuaire et le DHCP, eux, gardent
        # longtemps l'ancien. Le nom choisi à la main prime donc sur celui déduit,
        # exactement comme le classement manuel d'une machine prime sur la
        # détection. Rangé dans donnees\ et non dans config.json : c'est un état
        # d'exploitation, pas une déclaration de configuration.
        $cheminSites = Join-Path $dossierDonnees 'sites.json'
        $renommages = [ordered]@{}
        if ([IO.File]::Exists($cheminSites)) {
            try {
                foreach ($s in @([IO.File]::ReadAllText($cheminSites) | ConvertFrom-Json)) {
                    if ($s.cidr -and $s.nom) {
                        $h = [ordered]@{}; foreach ($pr in $s.PSObject.Properties) { $h[$pr.Name] = $pr.Value }
                        $renommages[[string]$s.cidr] = $h
                    }
                }
            } catch {}
        }
        $sauverRenommages = {
            try {
                $js = (@($renommages.Values) | ConvertTo-Json -Depth 4 -AsArray)
                [IO.File]::WriteAllText("$cheminSites.tmp", $js); [IO.File]::Move("$cheminSites.tmp", $cheminSites, $true)
            } catch { $Partage.Erreur = "Sauvegarde des noms de sites : $($_.Exception.Message)" }
        }
        # (lot 289, « que le nombre de sites sur l'accueil et la télé soit le vrai nombre de sites physiques ») un réseau de
        # l'annuaire qui n'est PAS un site physique : routeurs 4G de secours, VPN mobile (un routeur 4G aussi), stockage,
        # téléphonie, second réseau d'un même bâtiment. Il reste relevé et surveillé (ses machines, ses alertes) ; il porte
        # nonPhysique, et l'interface ne le compte plus parmi les sites (anneau, carte, liaisons). Sans choix enregistré, un
        # réseau de type « vpn » (nom en VPN, 4G, mobile : Get-TypeSousReseau) n'est pas un site ; le choix de l'exploitant
        # (case du dialogue « Renommer ») prime, dans un sens comme dans l'autre. cidr -> { cidr; nom; nonPhysique; par; le }
        $cheminSitesNonPhysiques = Join-Path $dossierDonnees 'sites-non-physiques.json'
        $sitesNonPhysiques = [ordered]@{}
        if ([IO.File]::Exists($cheminSitesNonPhysiques)) {
            try { foreach ($pr in ([IO.File]::ReadAllText($cheminSitesNonPhysiques) | ConvertFrom-Json).PSObject.Properties) { $sitesNonPhysiques[$pr.Name] = $pr.Value } } catch {}
        }
        $sauverSitesNonPhysiques = {
            try { [IO.File]::WriteAllText("$cheminSitesNonPhysiques.tmp", ($sitesNonPhysiques | ConvertTo-Json -Depth 3)); [IO.File]::Move("$cheminSitesNonPhysiques.tmp", $cheminSitesNonPhysiques, $true) }
            catch { $Partage.Erreur = "Sauvegarde des sites non physiques : $($_.Exception.Message)" }
        }

        # --- commune de chaque site, pour la carte de l'accueil ---
        # Le référentiel ne dit pas où sont les établissements. Le nom donne
        # souvent la commune (« ACT Carhaix ») et l'interface la déduit ; ce
        # qu'elle ne trouve pas, l'exploitant le règle une fois pour toutes.
        # Chaque entrée est soit une commune (texte), soit une adresse géocodée :
        # @{ adresse; commune; lon; lat } — le site tombe alors exactement à sa porte.
        $cheminCommunes = Join-Path $dossierDonnees 'sites-communes.json'
        $communesSites = [ordered]@{}
        if ([IO.File]::Exists($cheminCommunes)) {
            try {
                $lu = [IO.File]::ReadAllText($cheminCommunes) | ConvertFrom-Json
                foreach ($pr in $lu.PSObject.Properties) {
                    if (-not $pr.Value) { continue }
                    if ($pr.Value -is [string]) { $communesSites[[string]$pr.Name] = [string]$pr.Value }
                    elseif ($null -ne $pr.Value.lon -and $null -ne $pr.Value.lat) {
                        $communesSites[[string]$pr.Name] = [ordered]@{ adresse = [string]$pr.Value.adresse; commune = [string]$pr.Value.commune; lon = [double]$pr.Value.lon; lat = [double]$pr.Value.lat }
                    }
                }
            } catch {}
        }
        $sauverCommunes = {
            try {
                [IO.File]::WriteAllText("$cheminCommunes.tmp", ($communesSites | ConvertTo-Json -Depth 2))
                [IO.File]::Move("$cheminCommunes.tmp", $cheminCommunes, $true)
            } catch { $Partage.Erreur = "Sauvegarde des communes des sites : $($_.Exception.Message)" }
        }
        # Applique les renommages à l'inventaire ET aux machines : la colonne
        # « Site » du tableau est une copie, elle doit suivre immédiatement.
        $appliquerNomsSites = {
            if (-not $inventaire -or -not $inventaire.sites) { return }
            $changes = $false
            foreach ($s in @($inventaire.sites)) {
                $cd = [string]$s.cidr
                if (-not $cd -or -not $renommages.Contains($cd)) { continue }
                $voulu = [string]$renommages[$cd].nom
                if ([string]$s.nom -ne $voulu) { $s | Add-Member -NotePropertyName nom -NotePropertyValue $voulu -Force; $changes = $true }
                $s | Add-Member -NotePropertyName nomManuel -NotePropertyValue $true -Force
            }
            # (lot 289) les réseaux qui ne sont pas des sites physiques : marqués (une boucle à part, la précédente saute les sites sans nom choisi)
            foreach ($s in @($inventaire.sites)) {
                if (-not $s) { continue }
                $choixNp = if ($s.cidr -and $sitesNonPhysiques.Contains([string]$s.cidr)) { $sitesNonPhysiques[[string]$s.cidr] } else { $null }
                $np = if ($choixNp) { [bool]$choixNp.nonPhysique } else { [string]$s.type -eq 'vpn' }
                if ($np) { $s | Add-Member -NotePropertyName nonPhysique -NotePropertyValue $true -Force }
                elseif ($s.PSObject.Properties['nonPhysique']) { $s.PSObject.Properties.Remove('nonPhysique') }
                # (lot 290, « le VLAN 100 téléphonie de la direction générale : le site physique, c'est la DG ») le site dont il fait partie
                $pd = if ($np -and $choixNp -and $choixNp.PSObject.Properties['partieDe']) { [string]$choixNp.partieDe } elseif ($np -and $choixNp -and $choixNp -is [System.Collections.IDictionary] -and $choixNp.Contains('partieDe')) { [string]$choixNp['partieDe'] } else { '' }
                if ($pd) { $s | Add-Member -NotePropertyName partieDe -NotePropertyValue $pd -Force }
                elseif ($s.PSObject.Properties['partieDe']) { $s.PSObject.Properties.Remove('partieDe') }
            }
            # (lot 102) l'inventaire, puis les noms choisis à la main pour un sous-réseau qui n'y est pas (10.10.254.0/24)
            $parCidr = Get-NomsSitesParCidr -Sites $inventaire.sites -Renommages $renommages
            $majHotes = $false
            foreach ($ipk in @($hotes.Keys)) {
                $rh = $hotes[$ipk]
                # « Ce poste » garde son libellé, SAUF s'il ne porte que le nom brut de son sous-réseau (lot 103)
                if ($rh.local -and -not ($rh.cidr -and [string]$rh.site -eq [string]$rh.cidr)) { continue }
                $cd = if ($rh.Contains('siteCidr') -and $rh.siteCidr) { [string]$rh.siteCidr } elseif ($rh.cidr) { [string]$rh.cidr } else { '' }
                if (-not $cd -or -not $parCidr.ContainsKey($cd)) { continue }
                if ([string]$rh.site -ne $parCidr[$cd]) { $rh.site = $parCidr[$cd]; $majHotes = $true }
            }
            if ($majHotes) { & $sauverHotes }
            return $changes
        }

        # (lot 191, « chaque switch maître, celui qui est connecté au routeur, a un débit entrant/sortant de 100 Mb/s
        # max ») la prise d'un switch où est branché le routeur du site — d'après la fiche du routeur (branchement), sinon
        # son voisin LLDP — et ses débits : ce qui entre dans le site (↓, reçu du routeur) et ce qui en sort (↑), rapportés
        # au lien du site (profil réseau : routeurs.lienMbps ; à défaut, la vitesse de la prise)
        $lienRouteur = {
            param([string]$IpSw, $Sante, $Resume)
            if (-not $Resume -or -not $Sante) { return }
            # (lot 194) recalculé après chaque placement : un routeur parti ailleurs quitte ce switch
            foreach ($kR in 'routeurPort', 'routeurKbpsIn', 'routeurKbpsOut', 'routeurLienMbps', 'routeurMontante') { if ($Resume.Contains($kR)) { $Resume.Remove($kR) } }
            $pR = $null
            foreach ($rr in @($hotes.Values)) {
                if ([string]$rr.type -ne 'Routeur' -or -not $rr.branchement -or [string]$rr.branchement.switchIp -ne $IpSw) { continue }
                $nomP = [string]$rr.branchement.port
                $pR = @($Sante | Where-Object { [string]$_.nom -eq $nomP -or [string]$_.index -eq $nomP })[0]
                if ($pR) { break }
            }
            if (-not $pR) { $pR = @($Sante | Where-Object { $_.voisinIp -and $hotes.Contains([string]$_.voisinIp) -and [string]$hotes[[string]$_.voisinIp].type -eq 'Routeur' })[0] }
            # (lot 220, « pour moi la liaison montante est sur le port 1 du switch ») le switch est relié au routeur : c'est sa
            # PRISE MONTANTE (▲) qui est mesurée, quand il en a une en marche — à la DG, le port 1 de SW0108, et non le port 20
            # où le routeur passe aussi les VLAN 11 et 18 (le routeur y a plusieurs prises)
            if ($pR) { $mont = @($Sante | Where-Object { $_.uplink -and $_.up })[0]; if ($mont) { $pR = $mont } }
            if ($pR -and $pR.up -and ($null -ne $pR.kbpsIn -or $null -ne $pR.kbpsOut)) {
                $Resume.routeurPort = [string]$pR.nom; $Resume.routeurKbpsIn = $pR.kbpsIn; $Resume.routeurKbpsOut = $pR.kbpsOut
                $Resume.routeurMontante = [bool]$pR.uplink
                $Resume.routeurLienMbps = $(if ($profil.routeurs.lienMbps -gt 0) { [double]$profil.routeurs.lienMbps } elseif ($pR.vitesse -gt 0) { [double]$pR.vitesse } else { $null })
            }
        }

        # --- mises en silence (interventions planifiées) ---
        # Une coupure volontaire ne doit pas peindre le tableau en rouge : à force,
        # on apprend à ignorer la couleur. Le silence est posé sur une machine pour
        # une durée, survit à un redémarrage, et expire tout seul.
        $cheminSilences = Join-Path $dossierDonnees 'silences.json'
        $silences = [ordered]@{}
        if ([IO.File]::Exists($cheminSilences)) {
            try {
                foreach ($s in @([IO.File]::ReadAllText($cheminSilences) | ConvertFrom-Json)) {
                    if ($s.ip) {
                        $h = [ordered]@{}; foreach ($pr in $s.PSObject.Properties) { $h[$pr.Name] = $pr.Value }
                        $silences[[string]$s.ip] = $h
                    }
                }
            } catch {}
        }
        $sauverSilences = {
            try {
                $js = (@($silences.Values) | ConvertTo-Json -Depth 5 -AsArray)
                [IO.File]::WriteAllText("$cheminSilences.tmp", $js); [IO.File]::Move("$cheminSilences.tmp", $cheminSilences, $true)
            } catch { $Partage.Erreur = "Sauvegarde silences : $($_.Exception.Message)" }
        }
        $sauverAlertes = {
            $ja = (@($alertes.Values) | ConvertTo-Json -Depth 8 -AsArray)
            try { [IO.File]::WriteAllText("$cheminAlertes.tmp", $ja); [IO.File]::Move("$cheminAlertes.tmp", $cheminAlertes, $true) }
            catch { $Partage.Erreur = "Sauvegarde alertes : $($_.Exception.Message)" }
        }
        # tickets GLPI ouverts : alerte -> numéro (0 = création en cours). Rebâti
        # depuis le magasin d'alertes, pour qu'un redémarrage n'en ouvre pas un second.
        $ticketsGlpi = @{}
        foreach ($k in @($alertes.Keys)) { $a0 = $alertes[$k]; try { if ($a0.ticket) { $ticketsGlpi[[string]$k] = [int]$a0.ticket } } catch {} }
        # --- « Ce poste » : la machine qui fait tourner Phare, avec ses métriques locales ---
        if ($Demo) {
            # (lot 197) plus de relevé de la boucle locale : ses adresses 127.x n'étaient pas un parc à montrer
            $ipLocale = '127.0.0.1'; $sousReseauxLocaux = @()
        }
        else {
            $ipLocale = $null; $sousReseauxLocaux = @()
            try {
                foreach ($ipc in (Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.IPv4DefaultGateway -and $_.IPv4Address })) {
                    $ad = $ipc.IPv4Address | Select-Object -First 1
                    if ($ad) {
                        if (-not $ipLocale) { $ipLocale = [string]$ad.IPAddress }
                        try { $o = ([string]$ad.IPAddress).Split('.'); if ([int]$ad.PrefixLength -eq 24 -and $o.Count -eq 4) { $sousReseauxLocaux += "$($o[0]).$($o[1]).$($o[2]).0/24" } } catch {}
                    }
                }
            } catch {}
            # Repli portable : `Get-NetIPConfiguration` n'existe que sous Windows.
            # Dans le conteneur, son absence faisait retomber « Ce poste » sur
            # 127.0.0.1 — une entrée qui ne désignait plus rien, et des
            # sous-réseaux locaux vides. L'énumération .NET, elle, marche partout.
            if (-not $ipLocale) {
                try {
                    foreach ($ni in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
                        if ($ni.OperationalStatus -ne 'Up') { continue }
                        if ($ni.NetworkInterfaceType -eq 'Loopback') { continue }
                        if ($ni.Name -match '^(docker|br-|veth|virbr|cni|flannel|cali|vxlan)') { continue }   # (ADRIA, modification locale) jamais une carte de Docker : « Ce poste » est l'adresse du serveur (eth0)
                        foreach ($ua in $ni.GetIPProperties().UnicastAddresses) {
                            if ($ua.Address.AddressFamily -ne 'InterNetwork') { continue }
                            $txt = [string]$ua.Address
                            if ($txt.StartsWith('127.') -or $txt.StartsWith('169.254.')) { continue }
                            if (-not $ipLocale) { $ipLocale = $txt }
                            try {
                                $o = $txt.Split('.')
                                if ([int]$ua.PrefixLength -eq 24 -and $o.Count -eq 4) { $sousReseauxLocaux += "$($o[0]).$($o[1]).$($o[2]).0/24" }
                            } catch {}
                        }
                    }
                } catch {}
            }
            if (-not $ipLocale) { $ipLocale = '127.0.0.1' }
        }
        $sousReseauxLocaux = @($sousReseauxLocaux | Select-Object -Unique)
        try {
            if (-not $hotes.Contains($ipLocale)) { $hotes[$ipLocale] = [ordered]@{ ip = $ipLocale; premierVu = (Get-Date).ToString('o'); services = @() } }
            $rl = $hotes[$ipLocale]
            # (dans le conteneur, « ce poste » est le serveur Linux qui l'héberge,
            # rangé dans son réseau comme ses voisins — plus « Machine Windows »)
            $rl.nom = if ($Demo) { 'PHARE-DEMO' } else { [System.Net.Dns]::GetHostName() }   # (lot 197) en démonstration, pas le nom de ce poste
            # (lot 103) le nom choisi à la main pour ce sous-réseau (« LAN Serveurs »), plutôt que le sous-réseau brut
            if ($IsLinux) { $rl.type = 'Serveur Linux'; $rl.site = $(if ($sousReseauxLocaux.Count) { $cdLoc = [string]$sousReseauxLocaux[0]; if ($renommages.Contains($cdLoc) -and [string]$renommages[$cdLoc].nom) { [string]$renommages[$cdLoc].nom } else { $cdLoc } } else { 'Ce poste' }) }
            else { $rl.type = 'Machine Windows'; $rl.site = 'Ce poste' }
            $rl.local = $true; $rl.surveille = $true; $rl.etat = 'ok'; $rl.ms = 0; $rl.dernierVu = (Get-Date).ToString('o')
            # (lot 73, « mets le srv-docker dans Phare ») sa PROPRE adresse MAC, lue sur sa carte : une fiche
            # d'avant gardait celle d'un équipement OneAccess et le type « Routeur » qui allait avec
            try {
                $macL = ''
                foreach ($niL in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
                    foreach ($uaL in $niL.GetIPProperties().UnicastAddresses) {
                        if ([string]$uaL.Address -eq [string]$ipLocale) { $macL = ([string]$niL.GetPhysicalAddress()); break }
                    }
                    if ($macL) { break }
                }
                if ($macL.Length -eq 12) {
                    $macL = (($macL.ToLowerInvariant() -replace '(..)(?!$)', '$1:'))
                    # ce qui venait de l'ancienne MAC (la prise d'un switch où on la voyait, les mesures de liaison d'un
                    # routeur) ne décrit plus cette machine : retiré, il se recalcule s'il y a lieu
                    if ($rl.Contains('mac') -and [string]$rl.mac -ne $macL) { foreach ($kL in 'branchement', 'lien') { if ($rl.Contains($kL)) { $rl.Remove($kL) } } }
                    $rl.mac = $macL
                    $fabL = Get-FabricantMac $macL
                    if ($fabL) { $rl.fabricant = $fabL } elseif ($rl.Contains('fabricant')) { $rl.Remove('fabricant') }
                }
            } catch {}
        } catch {}
        # Le magasin de machines voyage avec le dossier `donnees\`. En déplaçant
        # Phare d'un poste vers un serveur — ou vers un conteneur —, l'ancienne
        # machine gardait sa marque « Ce poste » : elle restait affichée au site
        # « Ce poste », exclue du reclassement (son type ne bougeait plus) et de
        # la surveillance par ping, avec des métriques figées au jour du
        # déménagement. Cette marque n'appartient qu'à la machine qui exécute
        # réellement Phare.
        $exLocaux = 0; $boucles = [System.Collections.Generic.List[string]]::new()
        foreach ($ipk in @($hotes.Keys)) {
            if ([string]$ipk -eq [string]$ipLocale) { continue }
            $rk = $hotes[$ipk]
            # Une adresse de boucle locale (127.x) qui n'est plus « Ce poste » ne
            # désigne aucune machine du réseau : c'est l'ancien « Ce poste » du
            # conteneur, d'avant qu'il trouve sa vraie adresse. Gardée, elle restait
            # surveillée (toujours joignable, forcément) et comptée parmi les
            # serveurs : « SRV-Docker » en 127.0.0.1, le 30/10. En démo, le relevé
            # de la boucle locale est voulu : on n'y touche pas.
            if (-not $Demo -and ([string]$ipk).StartsWith('127.')) { $boucles.Add("$ipk$(if ($rk.nom) { " ($($rk.nom))" })"); $hotes.Remove($ipk); continue }
            if (-not $rk.local) { continue }
            $rk.Remove('local')
            # le site sera réattribué depuis le sous-réseau au prochain inventaire
            if ([string]$rk.site -eq 'Ce poste') { $rk.site = '' }
            # relevés pris en local sur l'ancien poste : ils ne décrivent plus rien,
            # et leur horodatage ferait croire à une régression des métriques
            if ($rk.Contains('metriques')) { $rk.Remove('metriques') }
            if ($rk.Contains('mesureOk')) { $rk.Remove('mesureOk') }
            $exLocaux++
        }
        if ($exLocaux) {
            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$exLocaux machine(s) ne sont plus « Ce poste » : Phare s'exécute désormais ailleurs"; categorie = 'Phare'; de = $null; vers = 'info' })
        }
        if ($boucles.Count) {
            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Retiré de l'inventaire : $($boucles -join ', '), adresse de boucle locale (ancien « Ce poste »)"; categorie = 'Phare'; de = $null; vers = 'info' })
        }
        $dernierLocal = [datetime]::MinValue
        $osAD = @{}   # nom -> OS (annuaire), pour compléter les métriques des agents
        # (lot 278) ce que le journal a déjà dit des certificats LDAPS : l'autorité lue, le dernier renouvellement accepté (posés par
        # Annuaire.ps1 dans la table des empreintes, par la collecte comme par une connexion à la page)
        $autoritesVues = [string]$Partage.Empreintes['*autorites']; $renouvVu = [string]$Partage.Empreintes['*renouvellement']
        & $sauverHotes

        # (lot 197) LA DÉMONSTRATION : le parc inventé (moteur/Demo.ps1), remis à neuf à chaque lancement, ses communes sur la
        # carte, 24 h d'historique posées une fois ; ensuite, à chaque tour, ses mesures et son scénario (plus bas)
        $debutDemo = Get-Date; $dernierHistoDemo = Get-Date
        if ($Demo) {
            try {
                foreach ($kv in (New-ParcDemo -Maintenant $debutDemo).GetEnumerator()) { $hotes[$kv.Key] = $kv.Value }
                foreach ($kv in (Get-CommunesDemo).GetEnumerator()) { if (-not $communesSites.Contains($kv.Key)) { $communesSites[$kv.Key] = $kv.Value } }
                $null = Update-ParcDemo -Hotes $hotes -Maintenant $debutDemo -Switchs $Partage.Switchs -Debut $debutDemo
                $null = New-HistoriqueDemo -Dossier $dossierHisto -Hotes $hotes -Maintenant $debutDemo
                & $sauverHotes
            } catch { $Partage.Erreur = "Démonstration : $($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)" }
        }

        # --- scans automatiques planifiés (sous-réseaux locaux + configurés) ---
        $planif = if (($Config.PSObject.Properties.Name -contains 'decouverte') -and $Config.decouverte -and ($Config.decouverte.PSObject.Properties.Name -contains 'planification') -and $Config.decouverte.planification) { $Config.decouverte.planification } else { [pscustomobject]@{ actif = $true; toutesLesMinutes = 120; sousReseaux = @() } }
        # (lot 170) LE PROFIL RÉSEAU (moteur/Profil.ps1) : les conventions d'adressage du parc — neutres par défaut,
        # donnees/profil-reseau.json, la section « reseau » de config.json, puis ses réglages historiques
        $profil = Get-ProfilReseau -Config $Config -Dossier $dossierDonnees
        $script:Profil = $profil
        if ($Demo) { $profil = Get-ProfilDemo; $script:Profil = $profil }   # (lot 197) les conventions de la démonstration
        $profilPublic = Get-ProfilReseauPublic $profil
        # plage d'adresses réservée aux équipements réseau (convention du parc ; null : aucune)
        $plageSw = [pscustomobject]@{ debut = $profil.switchs.debut; fin = $profil.switchs.fin }
        # routeurs de site : dernier octet convenu (null : aucun), hors LAN du datacenter
        $confRout = [pscustomobject]@{ dernierOctet = $profil.routeurs.dernierOctet; exclus = @($profil.routeurs.exclus) }
        # Rôle déduit de l'adresse, d'après la convention du parc :
        #   .150        routeur du site, en amont du switch maître
        #   .231        switch maître de l'établissement (le plus souvent le seul)
        #   .232 à .237 switchs secondaires, sur les gros sites uniquement
        # Ce n'est qu'un INDICE : Resolve-TypeHote le laisse contredire par le SNMP,
        # le nom ou l'annuaire. À la DG, 10.10.1.234 est un NAS et non un switch.
        $roleReseauAdresse = {
            param($ip, $cidr)
            try {
                $o = [int](([string]$ip) -split '\.')[3]
                if ($null -ne $confRout.dernierOctet -and $o -eq [int]$confRout.dernierOctet -and -not (@($confRout.exclus) -contains [string]$cidr)) { return 'routeur' }
                # réseaux du datacenter : leur passerelle .254 est une interface du
                # pare-feu (02/11 : 10.10.254.254, MAC Fortinet, passerelle de SRV-Docker)
                if ($o -eq 254 -and (@($confRout.exclus) -contains [string]$cidr)) { return 'passerelle' }
                if ($null -ne $plageSw.debut -and $o -eq [int]$plageSw.debut) { return 'maitre' }
                if ($null -ne $plageSw.debut -and $null -ne $plageSw.fin -and $o -gt [int]$plageSw.debut -and $o -le [int]$plageSw.fin) { return 'switch' }
            } catch {}
            return ''
        }
        # sous-réseaux rattachés à un site principal (Wi-Fi d'un établissement, etc.)
        # sous-réseaux des serveurs de production (Collecte.ps1, Resolve-TypeHote) :
        # hors de ceux-ci, une page web ou un port ne fait pas un serveur
        # (lot 170) d'après le profil (config.json : decouverte.sousReseauxServeurs reste maître) ; sans zone, aucune restriction
        $zonesServeurs = @($profil.zonesServeurs | ForEach-Object { [string]$_ })
        $horsZone = { param($ipZ) if (-not $zonesServeurs.Count) { return $false }; -not @($zonesServeurs | Where-Object { Test-IpDansCidr -Ip ([string]$ipZ) -Cidr $_ }).Count }
        # Les DATACENTERS (12/11, sa demande, d'après GLPI) : les serveurs sont
        # hébergés chez Asten, en double — le nominal à Gouesnou, le secours à Brest.
        # Si l'un tombe, l'autre prend le relais : le cluster SimpliVity étiré (un
        # nœud par datacenter, son arbitre ARBITER à la DG) déplace les machines
        # virtuelles, et le trafic des sites passe par le routeur Orange de l'autre.
        # Chacun est un site de la carte (type « datacenter »), repéré par l'adresse
        # de son routeur ; son nœud est suivi par son contrôleur OmniStack, une
        # machine virtuelle attachée à son serveur. (lot 170) Ils sont décrits dans le profil réseau (ceux de la FMT : son
        # donnees/profil-reseau.json) ; config.json (« datacenters ») peut toujours les redéfinir. Aucun par défaut.
        $datacenters = @($profil.datacenters)
        $arbitreDc = [string]$profil.arbitre   # ARBITER, à la DG : le témoin du cluster SimpliVity (FMT : 10.10.1.240)
        # leur adresse, la première fois : l'exploitant peut ensuite la changer sur la carte
        $semeDc = $false
        foreach ($dcS in $datacenters) {
            if (-not $dcS.cidr -or $null -eq $dcS.lon -or $communesSites.Contains([string]$dcS.cidr)) { continue }
            $communesSites[[string]$dcS.cidr] = [ordered]@{ adresse = [string]$dcS.adresse; commune = [string]$dcS.commune; lon = [double]$dcS.lon; lat = [double]$dcS.lat }; $semeDc = $true
        }
        if ($semeDc) { & $sauverCommunes }
        # La ROUTE DES SITES : quel routeur de datacenter achemine le trafic ? (sonde
        # toutes les 3 minutes, plus bas ; une bascule n'est retenue qu'au second
        # relevé concordant)
        $routeDc = [ordered]@{ via = ''; dc = ''; depuis = $null; le = $null; candidat = ''; fois = 0; cible = '' }
        $sondeRoute = $null; $prochaineSondeRoute = [datetime]::MinValue; $rangSondeRoute = 0; $routeConnue = $false
        # Les réseaux VPN connus (12/11, sa réponse) : 10.10.249.0/24, les postes
        # connectés en VPN — ni un site, ni un réseau inconnu
        # (lot 170) d'après le profil réseau (FMT : 10.10.249.0/24, « VPN des nomades »)
        $reseauxVpn = @{}; foreach ($kV in @($profil.vpn.Keys)) { $reseauxVpn[[string]$kV] = [string]$profil.vpn[$kV] }
        # la TÉLÉPHONIE d'après le profil : un réseau de téléphonie (modèle « 172.16.{n}.0/24 » à la FMT), et l'autocom
        # d'un réseau de téléphonie donné par son préfixe « a.b.c » ('' : pas de convention)
        $estReseauTelephonie = { param([string]$CidrT) [bool](Get-NumeroModele -Modele ([string]$profil.telephonie.reseau) -Valeur $CidrT) }
        $autocomDuReseau = { param([string]$PrefixeT) $nT = Get-NumeroModele -Modele ([string]$profil.telephonie.reseau) -Valeur "$PrefixeT.0/24"; Format-ModeleReseau ([string]$profil.telephonie.autocom) $nT }
        # (lot 264, « faire tout remonter » : la règle du pare-feu « Phare-vers-voix » posée le 11/12, les téléphones répondent) LES
        # RÉSEAUX DE TÉLÉPHONIE QUI RÉPONDENT SONT RELEVÉS. Pour chaque site, celui que donne la convention (« 10.10.{n}.0/24 » →
        # « 172.16.{n}.0/24 »), et ceux déclarés « téléphonie » : si l'autocom (.1) ou une passerelle (.150, .254) y répond au ping, il
        # est rattaché au site et relevé avec lui. Muet (un site sans autocom, les EHPAD), il reste comme avant, sans rien dire.
        # On essaie deux fois par jour ; un réseau ignoré, ou rangé autrement par l'exploitant, n'est pas touché.
        $prefixeVoix = ([string]$profil.telephonie.reseau -split '\{n\}')[0]
        $octetsRouteurVoix = @(@($profil.routeurs.dernierOctet) + @(252, 253, 254) | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
        $prochaineSondeVoix = [datetime]::MinValue
        $rattacherVoix = {
            if (-not $prefixeVoix -or -not $inventaire -or -not $inventaire.sites) { return }
            $cands = @{}
            foreach ($sV in @($inventaire.sites)) {
                $nV = Get-NumeroModele -Modele ([string]$profil.telephonie.site) -Valeur ([string]$sV.cidr)
                $cV = Format-ModeleReseau ([string]$profil.telephonie.reseau) $nV
                if ($cV) { $cands[$cV] = [string]$sV.cidr }
            }
            foreach ($saV in @($sitesAjoutes.Values)) { if ([string]$saV.type -eq 'telephonie' -and $saV.site) { $cands[[string]$saV.cidr] = [string]$saV.site } }
            foreach ($cV in @($cands.Keys)) {
                if ($rattach.ContainsKey($cV) -or $reseauxIgnores.Contains($cV) -or @($inventaire.sites | Where-Object { [string]$_.cidr -eq $cV }).Count -or
                    ($sitesAjoutes.Contains($cV) -and [string]$sitesAjoutes[$cV].type -ne 'telephonie') -or $cV -notmatch '^(\d{1,3}\.){3}0/24$') { $cands.Remove($cV) }
            }
            if (-not $cands.Count) { return }
            $ipsV = @(foreach ($cV in $cands.Keys) { $pV = $cV -replace '0/24$', ''; foreach ($oV in @(1) + $octetsRouteurVoix) { "$pV$oV" } })
            $resV = Test-PingMulti -Hotes $ipsV -DelaiMs 1200
            $neufsV = @()
            foreach ($cV in @($cands.Keys | Sort-Object { [version](($_ -split '/')[0]) })) {
                $pV = $cV -replace '0/24$', ''
                if (@($resV.Keys | Where-Object { ([string]$_).StartsWith($pV) -and [int]$resV[$_] -ge 0 }).Count) { $rattach[$cV] = [string]$cands[$cV]; $rattachAutres[$cV] = $true; $neufsV += $cV }
            }
            if ($neufsV.Count) {
                $connu24.Clear()
                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Téléphonie : $($neufsV.Count) réseau$(if ($neufsV.Count -gt 1) { 'x' }) qui répond$(if ($neufsV.Count -gt 1) { 'ent' }), relevé$(if ($neufsV.Count -gt 1) { 's' }) avec leur site — $($neufsV -join ', ')"; categorie = 'Relevé'; de = $null; vers = 'info' })
            }
        }
        # le type d'une machine d'un réseau de téléphonie : l'autocom, les passerelles, et le reste — ce que rien d'autre ne désigne —
        # des téléphones (le pare-feu ouvre 80, 443 et 5060 pour n'importe quelle adresse : les ports n'y disent rien)
        $typeVoix = {
            param([string]$IpV, [string]$TypeV)
            if (-not $prefixeVoix -or -not $IpV.StartsWith($prefixeVoix)) { return $TypeV }
            if ($autocoms.Contains($IpV)) { return 'Serveur telephonie' }
            if ([int]($IpV -split '\.')[3] -in $octetsRouteurVoix) { return 'Routeur' }
            if ($TypeV -in @('Hote', 'Hote (ports fermes)', 'Hote Linux / SSH', 'Serveur web')) { return 'Telephone IP' }
            return $TypeV
        }
        # les VLAN du profil (FMT : site 1, usagers 29, téléphonie 100) — null : inconnu, rien n'en est déduit        $vlUsagers = $profil.vlans.usagers
        $vlansConnus = @(@($profil.vlans.site, $profil.vlans.usagers) | Where-Object { $null -ne $_ -and "$_" -ne '' } | ForEach-Object { [int]$_ })
        $txtVlan = { param($nV) if ($null -ne $nV -and "$nV" -ne '') { " (VLAN $nV)" } else { '' } }
        # La TÉLÉPHONIE (12/11) : les autocoms (Mitel MiVoice 5000). Ils ne répondent
        # pas au ping, mais leur page d'administration (HTTPS), si — vérifié depuis
        # ce serveur le 12/11 : 172.16.1.1 (DG), 172.16.3.1 (DIME), 172.16.8.1 (Ty
        # Massé) et 172.16.10.1 (RHJ) ouvrent le port 443 quand une adresse voisine
        # inoccupée reste muette (ce n'est donc pas le pare-feu qui répond), avec un
        # certificat « O=Mitel France, OU=R&D MiVoice5000 ». Le schéma réseau dit
        # quel autocom sert chaque site (« ipbx ») ; par convention il est en
        # 172.16.<n° du site>.1. Un autocom que le schéma ne nomme pas (RHJ) est
        # repris du réseau de téléphonie de son site, s'il présente un certificat
        # Mitel. Son certificat est relu chaque minute (TravailCertificat) : trois
        # échecs de suite, et il « ne répond plus depuis le datacenter » — ce qui ne
        # prouve pas une panne du téléphone (à RHJ, le 12/11, c'était un VLAN) :
        # une alerte orange, jamais rouge.
        $autocoms = [ordered]@{}   # ip -> { ip; nom; site; siteCidr; sites; source; ok; echecs; depuis; vu; mitel; sujet }
        $ajouterAutocom = {
            param([string]$IpA, [string]$NomA, [string]$SiteA, [string]$SiteCidrA, [string]$SourceA, $SitesA = @())
            if (-not $IpA -or $autocoms.Contains($IpA)) { return }
            $autocoms[$IpA] = [ordered]@{ ip = $IpA; nom = $NomA; site = $SiteA; siteCidr = $SiteCidrA; sites = @($SitesA); source = $SourceA
                ok = $null; echecs = 0; depuis = $null; vu = $null; mitel = $false; sujet = '' }
        }
        $parIpbx = @{}
        foreach ($rsA in @($refSites.Values)) {
            $nA = ([string]$rsA.ipbx).Trim(); if (-not $nA) { continue }
            if (-not $parIpbx.ContainsKey($nA)) { $parIpbx[$nA] = [System.Collections.Generic.List[string]]::new() }
            $parIpbx[$nA].Add([string]$rsA.nom)
        }
        foreach ($nA in @($parIpbx.Keys | Sort-Object)) {
            $chezA = @($refSites.Values | Where-Object { [string]$_.nom -eq $nA })[0]
            # un seul site s'en sert, sous un autre nom (« CDS », au Centre du Moros) : c'est le sien
            if (-not $chezA -and $parIpbx[$nA].Count -eq 1) { $chezA = @($refSites.Values | Where-Object { ([string]$_.ipbx).Trim() -eq $nA })[0] }
            $ipA = ''; $cidrA = ''
            # (lot 170) l'autocom d'un site par la convention du profil (FMT : site « 10.10.{n}.0/24 » → « 172.16.{n}.1 »)
            $nSiteA = if ($chezA) { Get-NumeroModele -Modele ([string]$profil.telephonie.site) -Valeur ([string]$chezA.cidr) } else { '' }
            $ipConv = Format-ModeleReseau ([string]$profil.telephonie.autocom) $nSiteA
            if ($ipConv) { $ipA = $ipConv; $cidrA = [string]$chezA.cidr }
            else {
                # sinon, un IPBX documenté parmi les serveurs, dans la zone du même nom (« DG » : dg_voice)
                $srvA = @($refServeurs.Values | Where-Object { (@($_.roles) -join ' ') -match '(?i)ipbx' -and [string]$_.zone -match ('(?i)^' + [regex]::Escape($nA) + '_') })[0]
                if ($srvA) { $ipA = [string]$srvA.ip }
            }
            if ($ipA) { & $ajouterAutocom $ipA "Autocom $nA" $nA $cidrA 'schema' @($parIpbx[$nA] | Sort-Object -Unique) }
        }
        # (13/11, sa demande : « pour l'établissement RHJ, tu peux mettre les bâtiments qui sont
        # connectés sur son autocom, car il y en a plusieurs ») Le schéma réseau ne nomme pas tout
        # ce qui dépend d'un autocom — il n'en donne aucun à RHJ, ni aux sites qui se servent du
        # sien. Cela se DÉCLARE depuis le plan d'un site : un site de Phare (par son réseau), ou
        # un bâtiment qui n'a pas de réseau à lui (par son nom). Un site ne dépend que d'un
        # autocom : le déclarer ailleurs le déplace. config.json est en lecture seule : la liste
        # vit dans les données, comme celle des sites ajoutés.
        $cheminAutocomsSites = Join-Path $dossierDonnees 'autocoms-sites.json'
        $autocomsSites = [System.Collections.Generic.List[object]]::new()   # { autocom (ip); cidr; nom; par; le }
        if ([IO.File]::Exists($cheminAutocomsSites)) {
            try {
                foreach ($dA in @([IO.File]::ReadAllText($cheminAutocomsSites) | ConvertFrom-Json)) {
                    if (-not $dA -or -not $dA.autocom -or -not ($dA.cidr -or $dA.nom)) { continue }
                    $leA = if ($dA.le -is [datetime]) { $dA.le.ToString('o') } else { [string]$dA.le }
                    $autocomsSites.Add([ordered]@{ autocom = [string]$dA.autocom; cidr = [string]$dA.cidr; nom = [string]$dA.nom; par = [string]$dA.par; le = $leA })
                }
            } catch {}
        }
        $sauverAutocomsSites = {
            try { [IO.File]::WriteAllText("$cheminAutocomsSites.tmp", (ConvertTo-Json -InputObject @($autocomsSites.ToArray()) -Depth 3)); [IO.File]::Move("$cheminAutocomsSites.tmp", $cheminAutocomsSites, $true) } catch {}
        }
        # Les CONTENEURS DOCKER de la machine qui héberge Phare (lot 75, Conteneurs.ps1) : la liste est écrite
        # chaque minute par une tâche planifiée du serveur (Phare ne voit pas Docker), Phare la lit ; il ne retient
        # que ce qu'il a vu EN MARCHE (un conteneur arrêté depuis toujours n'est pas une panne)
        $cheminConteneurs = Join-Path $dossierDonnees 'conteneurs.json'
        $cheminConteneursVus = Join-Path $dossierDonnees 'conteneurs-vus.json'
        $conteneursEtat = $null; $conteneursLuA = [datetime]::MinValue; $conteneursVusSauveA = Get-Date
        $conteneursVus = [ordered]@{}
        if ([IO.File]::Exists($cheminConteneursVus)) {
            try { $jCV = [IO.File]::ReadAllText($cheminConteneursVus) | ConvertFrom-Json -DateKind String; foreach ($prCV in $jCV.PSObject.Properties) { $conteneursVus[[string]$prCV.Name] = [string]$prCV.Value } } catch {}
        }
        $conteneursVusSig = (@($conteneursVus.Keys) | Sort-Object) -join '|'
        # (lot 118) les VERSIONS dans les conteneurs (Versions.ps1) : celles que le script du serveur y a lues
        # (donnees/conteneurs-versions.json), les fins de support publiques (rafraîchies chaque jour ; un instantané est
        # livré), les avis du CERT-FR qui les visent. Le bilan est refait chaque minute.
        $cheminVersionsC = Join-Path $dossierDonnees 'conteneurs-versions.json'
        $cheminFinsC = Join-Path $dossierDonnees 'fins-support.json'
        $livreFinsC = Join-Path (Join-Path $Racine 'moteur') 'fins-support.json'
        $versionsLues = $null; $versionsLuA = [datetime]::MinValue; $finsSupport = $null
        $versionsBilan = $null; $avisConteneurs = @{}; $versionsSigV = ''   # (lot 150) l'empreinte des versions lues
        $bilanGlpiVersion = $null   # (lot 279) la version de GLPI que le dernier bilan connaissait
        $scriptsConteneurs = Read-ScriptsConteneurs (& $section 'scriptsConteneurs')   # (ADRIA, 23/12) les scripts du serveur que la page indique
        # (lot 151) le dernier résultat de la veille (donnees/veille-dernier.json) : les avis des conteneurs et la liste de
        # l'onglet Sécurité, dès le démarrage — sans lui, les alertes de version se fermaient puis se rouvraient
        $cheminVeilleDernier = Join-Path $dossierDonnees 'veille-dernier.json'
        if ([IO.File]::Exists($cheminVeilleDernier)) {
            try {
                $vd = [IO.File]::ReadAllText($cheminVeilleDernier) | ConvertFrom-Json -Depth 20 -DateKind String
                if ($vd.avisConteneurs) {
                    foreach ($pA in @($vd.avisConteneurs.PSObject.Properties)) {
                        $lA = [System.Collections.Generic.List[object]]::new()
                        foreach ($a in @($pA.Value)) { if ($a -and $a.ref) { $lA.Add([ordered]@{ ref = [string]$a.ref; titre = [string]$a.titre; lien = [string]$a.lien; date = [string]$a.date; x = [bool]$a.x; v = [string]$a.v; corr = [string]$a.corr }) } }
                        if ($lA.Count) { $avisConteneurs[[string]$pA.Name] = $lA }
                    }
                }
                if ($vd.veille -and $vd.veille.lu) { $etatSecurite.veille = $vd.veille }
                if ($vd.PSObject.Properties['glpiVersion'] -and $vd.glpiVersion -and -not $glpiVersion) { $glpiVersion = [string]$vd.glpiVersion }   # (lot 278)
            } catch {}
        }
        $finsEnVol = $null; $finsProchain = (Get-Date).AddMinutes(5)
        # (lot 175) les BIBLIOTHÈQUES des conteneurs (Bibliotheques.ps1) : le fichier du lecteur du serveur, relu quand il change ;
        # les empreintes reconnues par jsDelivr et les failles d'OSV, gardées dans les données ; le bilan refait quand l'un change
        $cheminBib = Join-Path $dossierDonnees 'conteneurs-bibliotheques.json'
        $cheminEmpJs = Join-Path $dossierDonnees 'empreintes-js.json'
        $cheminOsv = Join-Path $dossierDonnees 'failles-bibliotheques.json'
        $bibLues = $null; $bibLuQuand = [datetime]::MinValue; $bibControleA = [datetime]::MinValue; $bibARefaire = $true
        $empJs = Read-CacheBibliotheques -Chemin $cheminEmpJs
        $osvBib = Read-CacheBibliotheques -Chemin $cheminOsv
        if (-not $osvBib.parCle) { $osvBib.parCle = @{} }; if (-not $osvBib.details) { $osvBib.details = @{} }
        $empJsEnVol = $null; $empJsProchain = (Get-Date).AddMinutes(3); $empJsErreur = ''
        $osvEnVol = $null; $osvProchain = (Get-Date).AddMinutes(4); $osvErreur = ''
        $bibResume = $null; $bibEnMarche = $null; $bibSigMarche = '-'
        # (lot 117) les BAUX DHCP envoyés par les serveurs DHCP (Dhcp.ps1, POST /api/dhcp) : relus chaque minute dans
        # donnees/dhcp/, appliqués au reclassement ; un envoi plus vieux que dhcp.fraicheurMinutes ne compte plus
        $sDhcpJ = & $section 'dhcp'
        $fraicheurDhcp = 120
        if ($sDhcpJ -and ($sDhcpJ.PSObject.Properties.Name -contains 'fraicheurMinutes') -and [int]$sDhcpJ.fraicheurMinutes -gt 0) { $fraicheurDhcp = [int]$sDhcpJ.fraicheurMinutes }
        $dossierDhcpJ = Join-Path $dossierDonnees 'dhcp'
        $bauxDhcp = $null; $bauxDhcpLuA = [datetime]::MinValue
        # (ADRIA, modification locale) les TÂCHES PLANIFIÉES envoyées par les serveurs Windows (TachesServeurs.ps1, POST
        # /api/taches-serveur) : relues chaque minute dans donnees/taches-serveurs/, posées sur la machine qui les a envoyées
        $dossierTachesSrvJ = Join-Path $dossierDonnees 'taches-serveurs'
        $tachesSrvLuA = [datetime]::MinValue
        # (ADRIA, 23/12) l'état envoyé par les PC (EtatPostes.ps1, POST /api/etat-poste), relu toutes les 30 secondes
        $dossierEtatPcJ = Join-Path $dossierDonnees 'etat-postes'; $etatPcLuA = [datetime]::MinValue
        # Les SERVICES EN LIGNE (13/11, ServicesEnLigne.ps1) : leurs pages de statut publiques, lues toutes
        # les 5 minutes. Gardés dans les données : les services suivis (le catalogue a ses valeurs
        # d'office), le moment où Phare a vu chaque incident pour la première fois, et les incidents
        # terminés depuis moins de 48 h.
        $cheminPrixKwh = Join-Path $dossierDonnees 'prix-kwh.json'; $prixRegle = Read-PrixKwh -Chemin $cheminPrixKwh   # (ADRIA, 23/12) réglé dans la carte de la consommation
        $consoDetail = $null   # (ADRIA, 23/12) la consommation du parc, ligne par ligne (Get-DetailConso, toutes les 5 minutes)
        $cheminServices = Join-Path $dossierDonnees 'services-en-ligne.json'
        $servicesSuivis = @{}; $servicesVus = [ordered]@{}; $servicesRecents = [System.Collections.Generic.List[object]]::new()
        if ([IO.File]::Exists($cheminServices)) {
            try {
                $jS = [IO.File]::ReadAllText($cheminServices) | ConvertFrom-Json -DateKind String
                if ($jS.suivis) { foreach ($pr in $jS.suivis.PSObject.Properties) { $servicesSuivis[$pr.Name] = [bool]$pr.Value } }
                if ($jS.vus) { foreach ($pr in $jS.vus.PSObject.Properties) { $servicesVus[$pr.Name] = [string]$pr.Value } }
                foreach ($x in @($jS.recents)) { if ($x -and $x.cle) { $servicesRecents.Add([ordered]@{ cle = [string]$x.cle; nom = [string]$x.nom; titre = [string]$x.titre; titreFr = $(if ($x.titreFr) { [string]$x.titreFr } else { Get-TitreFrancais ([string]$x.titre) }); impact = [string]$x.impact; alerte = [bool]$x.alerte; vu = [string]$x.vu; fin = [string]$x.fin; lien = [string]$x.lien }) } }
            } catch {}
        }
        $sauverServices = {
            try {
                $jS = [ordered]@{ suivis = $servicesSuivis; vus = $servicesVus; recents = @($servicesRecents.ToArray()) }
                [IO.File]::WriteAllText("$cheminServices.tmp", ($jS | ConvertTo-Json -Depth 5)); [IO.File]::Move("$cheminServices.tmp", $cheminServices, $true)
            } catch {}
        }
        $serviceSuivi = { param($Src) if ($servicesSuivis.ContainsKey([string]$Src.cle)) { [bool]$servicesSuivis[[string]$Src.cle] } else { [bool]$Src.defaut } }
        $servicesEtat = [ordered]@{}   # cle -> { etat; incidents; lu; erreur; echecs; depuis }
        $servicesEnVol = $null; $prochainServices = (Get-Date).AddSeconds(20); $servicesLu = $null
        # (lot 67) les services dont la page a été relue depuis le démarrage : avant, leur alerte ouverte
        # reste telle quelle (le 13/11 à 16:14, le redémarrage avait refermé celle de Microsoft 365)
        $servicesRelus = @{}; $demarrageServices = Get-Date
        # une lecture rendue par l'ouvrier : l'état de chaque service, le premier moment où Phare a vu
        # chaque incident, et ceux qui viennent de se terminer (gardés 48 h)
        $integrerServices = {
            param($Lus)
            $mtS = Get-Date; $change = $false
            $parCle = @{}; foreach ($l in @($Lus)) { if ($l -and $l.cle) { $parCle[[string]$l.cle] = $l } }
            foreach ($src in $script:SERVICES_EN_LIGNE) {
                $cleS = [string]$src.cle
                if (-not $parCle.ContainsKey($cleS)) { continue }
                $l = $parCle[$cleS]; $avant = $servicesEtat[$cleS]
                $st = $null; $errS = [string]$l.erreur
                if (-not $errS) { try { $st = Read-StatutService -Source $src -Corps ([string]$l.corps) } catch { $errS = 'réponse illisible' } }
                if (-not $st) {
                    # une page muette : l'état d'avant reste trois lectures (un quart d'heure), puis « inconnu »
                    $e = if ($avant) { $avant } else { [ordered]@{ etat = 'inconnu'; incidents = @(); lu = $null; erreur = ''; echecs = 0; depuis = $null } }
                    $e.erreur = $errS; $e.echecs = [int]$e.echecs + 1
                    if ($e.echecs -ge 3) { $e.etat = 'inconnu'; $e.incidents = @() }
                    $servicesEtat[$cleS] = $e; continue
                }
                foreach ($i in @($st.incidents)) {
                    $kV = "$cleS|$($i.id)"
                    if (-not $servicesVus.Contains($kV)) {
                        # (lot 67) Microsoft republie son annonce sous un nouveau numéro à chaque mise à
                        # jour : le même titre, c'est le même incident — il garde le moment où Phare l'a vu
                        $memeT = if ($avant -and $i.titre) { @($avant.incidents | Where-Object { [string]$_.titre -eq [string]$i.titre -and [string]$_.id -ne [string]$i.id -and $_.vu }) | Select-Object -First 1 } else { $null }
                        $servicesVus[$kV] = if ($memeT) { [string]$memeT.vu } else { $mtS.ToString('o') }; $change = $true
                    }
                    $i.vu = [string]$servicesVus[$kV]
                }
                # les incidents qui ne sont plus annoncés : terminés (pas celui qui revient sous un autre numéro)
                if ($avant) {
                    foreach ($i in @($avant.incidents)) {
                        if (@($st.incidents | Where-Object { [string]$_.id -eq [string]$i.id }).Count) { continue }
                        if ($i.titre -and @($st.incidents | Where-Object { [string]$_.titre -eq [string]$i.titre }).Count) { $servicesVus.Remove("$cleS|$($i.id)"); $change = $true; continue }
                        $servicesRecents.Insert(0, [ordered]@{ cle = $cleS; nom = [string]$src.nom; titre = [string]$i.titre; titreFr = [string]$i.titreFr; impact = [string]$i.impact; alerte = [bool]$i.alerte; vu = [string]$i.vu; fin = $mtS.ToString('o'); lien = [string]$i.lien })
                        $servicesVus.Remove("$cleS|$($i.id)"); $change = $true
                    }
                }
                $depuis = if ($st.etat -eq 'ok') { $null } elseif ($avant -and $avant.etat -eq $st.etat -and $avant.depuis) { $avant.depuis } else { $mtS.ToString('o') }
                $servicesEtat[$cleS] = [ordered]@{ etat = [string]$st.etat; incidents = @($st.incidents); lu = $mtS.ToString('o'); erreur = ''; echecs = 0; depuis = $depuis }
                $servicesRelus[$cleS] = $true
            }
            # 48 heures, 40 incidents au plus
            $limS = $mtS.AddHours(-48)
            for ($iR = $servicesRecents.Count - 1; $iR -ge 0; $iR--) {
                $finR = $null; try { $finR = [datetime]::Parse([string]$servicesRecents[$iR].fin, [cultureinfo]::InvariantCulture) } catch {}
                if ($iR -ge 40 -or -not $finR -or $finR -lt $limS) { $servicesRecents.RemoveAt($iR); $change = $true }
            }
            if ($change) { & $sauverServices }
        }
        $autocomsEnVol = [System.Collections.Generic.List[object]]::new(); $prochaineSondeAutocoms = [datetime]::MinValue
        $nouvelles24h = 0; $dernierCompteNeuves = [datetime]::MinValue
        # ouvrier AUTONOME : le port 443 s'ouvre-t-il, et quel certificat présente-t-il ?
        # (joint = la connexion TCP ; le sujet reste vide si la négociation TLS échoue)
        $travailAutocom = {
            param($Hote, $DelaiMs)
            $r = @{ joint = $false; sujet = '' }
            $client = [System.Net.Sockets.TcpClient]::new()
            try {
                $t = $client.ConnectAsync([string]$Hote, 443)
                if (-not $t.Wait([int]$DelaiMs) -or -not $client.Connected) { return $r }
                $r.joint = $true
                try {
                    $cb = [System.Net.Security.RemoteCertificateValidationCallback] { param($s, $c, $ch, $e) return $true }
                    $flux = [System.Net.Security.SslStream]::new($client.GetStream(), $false, $cb)
                    $flux.ReadTimeout = [int]$DelaiMs; $flux.WriteTimeout = [int]$DelaiMs
                    $flux.AuthenticateAsClient([string]$Hote)
                    $r.sujet = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($flux.RemoteCertificate).Subject
                    try { $flux.Dispose() } catch {}
                } catch {}
            } catch {} finally { try { $client.Dispose() } catch {} }
            return $r
        }
        # (lot 280, 17/12 : « la page web du serveur GED ne répond plus, tu peux check et en faire une alerte pop-up télé ») LES
        # PAGES WEB SURVEILLÉES : l'adresse qu'une fiche désigne (pageWeb), demandée chaque minute comme le ferait un navigateur.
        # La connexion seule ne prouve rien : ce matin-là, l'Apache de la GED acceptait la connexion sur le port 80 puis la
        # coupait sans rien rendre. Ouvrier AUTONOME ; le certificat n'est pas jugé (un certificat interne n'empêche pas la page
        # de s'afficher). Rend @{ ok; code; ms; cause; titre } — titre : celui de la page, lu dans ses 64 premiers Ko.
        $pagesEnVol = [System.Collections.Generic.List[object]]::new(); $prochaineSondePages = [datetime]::MinValue
        $travailPageWeb = {
            param($Url, $DelaiMs)
            $r = @{ ok = $false; code = 0; ms = 0; cause = ''; titre = '' }
            $gest = $null; $h = $null; $rep = $null; $cts = $null
            $t0 = [datetime]::UtcNow
            try {
                $gest = [System.Net.Http.HttpClientHandler]::new()
                $gest.ServerCertificateCustomValidationCallback = [System.Net.Http.HttpClientHandler]::DangerousAcceptAnyServerCertificateValidator
                $gest.AllowAutoRedirect = $true; $gest.MaxAutomaticRedirections = 5; $gest.UseCookies = $false; $gest.UseProxy = $false
                $h = [System.Net.Http.HttpClient]::new($gest); $h.Timeout = [TimeSpan]::FromMilliseconds([int]$DelaiMs)
                $q = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, [string]$Url)
                $null = $q.Headers.TryAddWithoutValidation('User-Agent', 'Mozilla/5.0 (Phare, supervision)')
                $null = $q.Headers.TryAddWithoutValidation('Accept', 'text/html,application/xhtml+xml,*/*;q=0.8')
                $rep = $h.SendAsync($q, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
                $r.code = [int]$rep.StatusCode
                # 401 / 403 : le serveur répond, la page demande un compte — elle fonctionne
                $r.ok = ($r.code -lt 400 -or $r.code -in 401, 403)
                if (-not $r.ok) { $r.cause = "erreur HTTP $($r.code)" + $(if ($rep.ReasonPhrase) { " ($($rep.ReasonPhrase))" } else { '' }) }
                try {
                    # le corps, borné : 64 Ko et 5 secondes (un serveur qui s'arrête au milieu ne retient pas l'ouvrier)
                    $cts = [System.Threading.CancellationTokenSource]::new(5000)
                    $flux = $rep.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                    $tampon = [byte[]]::new(65536); $lu = 0
                    while ($lu -lt $tampon.Length) { $n = $flux.ReadAsync($tampon, $lu, $tampon.Length - $lu, $cts.Token).GetAwaiter().GetResult(); if ($n -le 0) { break }; $lu += $n }
                    # cherché en Latin-1 (un octet = un caractère : les positions sont celles des octets), puis le titre seul
                    # décodé en UTF-8 s'il en est (la GED écrit en iso-8859-1, Phare en UTF-8)
                    $mt = [regex]::Match([System.Text.Encoding]::Latin1.GetString($tampon, 0, $lu), '(?is)<title[^>]*>\s*(.*?)\s*</title>')
                    if ($mt.Success) {
                        $tt = $mt.Groups[1].Value
                        try { $tt = [System.Text.UTF8Encoding]::new($false, $true).GetString($tampon, $mt.Groups[1].Index, $mt.Groups[1].Length) } catch {}
                        $r.titre = ([System.Net.WebUtility]::HtmlDecode($tt) -replace '[\x00-\x1f\x7f\s]+', ' ').Trim()
                        if ($r.titre.Length -gt 80) { $r.titre = $r.titre.Substring(0, 80).Trim() }
                    }
                } catch {}
            }
            catch {
                $tout = [System.Collections.Generic.List[object]]::new(); $e = $_.Exception
                while ($e) { $tout.Add($e); $e = $e.InnerException }
                $se = @($tout | Where-Object { $_ -is [System.Net.Sockets.SocketException] })[0]
                $sc = if ($se) { [string]$se.SocketErrorCode } else { '' }
                $r.cause = if (@($tout | Where-Object { $_ -is [System.TimeoutException] -or $_ -is [System.Threading.Tasks.TaskCanceledException] }).Count) { "pas de réponse en $([int]([int]$DelaiMs / 1000)) s" }
                    elseif ($sc -eq 'ConnectionRefused') { 'connexion refusée : le serveur web ne tourne plus' }
                    elseif ($sc -in 'HostNotFound', 'NoData', 'TryAgain') { 'nom introuvable (DNS)' }
                    elseif ($sc -in 'HostUnreachable', 'NetworkUnreachable', 'TimedOut') { 'serveur injoignable' }
                    elseif (($sc -in @('ConnectionReset', 'ConnectionAborted', 'Shutdown')) -or @($tout | Where-Object { $_ -is [System.IO.IOException] }).Count) { 'connexion coupée par le serveur, sans réponse' }
                    elseif (@($tout | Where-Object { $_ -is [System.Security.Authentication.AuthenticationException] }).Count) { 'échec de la connexion sécurisée (TLS)' }
                    else { 'pas de page : ' + (([string]$tout[$tout.Count - 1].Message -replace '\s+', ' ').Trim()) }
            }
            finally {
                $r.ms = [int]([datetime]::UtcNow - $t0).TotalMilliseconds
                foreach ($x in $cts, $rep, $h, $gest) { if ($x) { try { $x.Dispose() } catch {} } }
            }
            return $r
        }
        # (lot 281, 22/12 : l'encart « Bonjour » de l'accueil, « que ça reprenne la météo de Quimper aussi en temps réel ») LE
        # TEMPS QU'IL FAIT, lu tous les quarts d'heure chez Open-Meteo (service gratuit, sans clé ni compte ; ses relevés
        # changent au quart d'heure) par un ouvrier AUTONOME. Seul le serveur l'appelle : les navigateurs n'appellent rien
        # d'extérieur. Réglage facultatif « meteo » de config.json : actif (vrai par défaut), lieu, latitude, longitude (Quimper
        # par défaut). Une lecture ratée est refaite 5 minutes plus tard ; la précédente reste montrée deux heures, puis plus
        # de météo (l'encart reste au beau temps). En démonstration, un temps fixe, sans appel. L'ouvrier rend
        # @{ ok; cause; code; temp; vent; ventDir; nuages; releve }.
        # (Get-ValeurConfig vit dans Auth.ps1, que la collecte ne charge pas : la section par $section, StrictMode coupé ici)
        $sMeteo = & $section 'meteo'
        $meteoActive = -not ($sMeteo -and $sMeteo.actif -eq $false)
        $meteoLieu = if ($sMeteo -and $sMeteo.lieu) { [string]$sMeteo.lieu } else { 'Quimper' }
        $meteoLat = 47.996; $meteoLon = -4.102
        try { if ($sMeteo -and $null -ne $sMeteo.latitude -and $null -ne $sMeteo.longitude) { $meteoLat = [double]$sMeteo.latitude; $meteoLon = [double]$sMeteo.longitude } } catch {}
        if ([math]::Abs($meteoLat) -gt 90 -or [math]::Abs($meteoLon) -gt 180) { $meteoLat = 47.996; $meteoLon = -4.102 }
        $invM = [Globalization.CultureInfo]::InvariantCulture
        $meteoUrl = 'https://api.open-meteo.com/v1/forecast?latitude=' + $meteoLat.ToString($invM) + '&longitude=' + $meteoLon.ToString($invM) +
            '&current=temperature_2m,weather_code,cloud_cover,wind_speed_10m,wind_direction_10m&timezone=Europe%2FParis'
        $meteoEnVol = $null; $prochaineMeteo = [datetime]::MinValue; $meteoPub = $null; $meteoLuLe = $null; $meteoCause = ''
        if ($Demo) {
            $meteoPub = [ordered]@{ code = 2; temp = 9.5; vent = 18; ventDir = 250; nuages = 45; releve = ''; lu = (Get-Date).ToString('o'); lieu = $meteoLieu; lat = $meteoLat; lon = $meteoLon }
            $Partage.Meteo = [ordered]@{ lu = $meteoPub.lu; code = 2; temp = 9.5; cause = $null }
        }
        $travailMeteo = {
            param($Url, $DelaiSec)
            $r = @{ ok = $false; cause = ''; code = $null; temp = $null; vent = $null; ventDir = $null; nuages = $null; releve = '' }
            try {
                $c = (Invoke-RestMethod -Uri ([string]$Url) -TimeoutSec ([int]$DelaiSec) -Headers @{ 'User-Agent' = 'Phare (supervision)' }).current
                if ($null -eq $c -or $null -eq $c.weather_code) { $r.cause = 'réponse sans le temps actuel' }
                else {
                    $r.code = [int]$c.weather_code
                    if ($null -ne $c.temperature_2m) { $r.temp = [math]::Round([double]$c.temperature_2m, 1) }
                    if ($null -ne $c.wind_speed_10m) { $r.vent = [math]::Round([double]$c.wind_speed_10m, 1) }
                    if ($null -ne $c.wind_direction_10m) { $r.ventDir = [int][math]::Round([double]$c.wind_direction_10m) }
                    if ($null -ne $c.cloud_cover) { $r.nuages = [int][math]::Round([double]$c.cloud_cover) }
                    $r.releve = [string]$c.time
                    $r.ok = ($r.code -ge 0 -and $r.code -le 99)
                    if (-not $r.ok) { $r.cause = "code de temps inconnu ($($r.code))" }
                }
            }
            catch { $r.cause = (([string]$_.Exception.Message) -replace '\s+', ' ').Trim() }
            return $r
        }
        # Un serveur « de production » (carte « Serveurs » de l'accueil) : un type de
        # serveur dans ces sous-réseaux — ou, ailleurs, un serveur, hyperviseur ou NAS
        # décrit dans le référentiel (SRV-DG-VEEAM, ESXIFMT-INFRA, les SimpliVity…
        # sont au Siège et en 10.10.250 : leurs alertes ne comptaient pas, 30/10).
        # Ni les machines inconnues hors zone, ni une interface iLO documentée.
        # (ADRIA, 09/12, « rattache les doublons ») un serveur à plusieurs adresses (SRV-HOTE1 et ses deux cartes, SRV-SAUVEGARDE, l'adresse du
        # cluster de SRV-HYPERV-A) ne compte qu'UNE fois au rond Serveurs. Son identité : le nom NetBIOS, à défaut le nom déclaré
        # (avant sa parenthèse), à défaut le nom DNS court — comme ses cartes sur le plan (CartesServeurs.ps1) et la page Machines
        # (app.js, pairesServeurs) ; l'adresse principale : non marquée d'une parenthèse dans l'adressage, puis surveillée, puis la plus basse
        $identiteServeur = {
            param($h)
            $smbN = ''; if ($h.Contains('smb') -and $h.smb) { try { $smbN = [string]$h.smb.nom } catch {} }
            foreach ($n in @($smbN, [string]$h.nomAdressage, [string]$h.nom)) {
                $c = (((($n -split ' \(')[0]) -split '\.')[0]).Trim().ToLowerInvariant()
                if ($c -and $c -notmatch '^\d+$') { return $c }
            }
            return ''
        }
        $aliasServeurs = {
            $g = @{}
            foreach ($h in @($hotes.Values)) {
                if ($h.local -or [string]$h.type -notin @('Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Serveur web', 'Hyperviseur')) { continue }
                $k = & $identiteServeur $h; if (-not $k) { continue }
                if (-not $g.ContainsKey($k)) { $g[$k] = [System.Collections.Generic.List[object]]::new() }
                $g[$k].Add($h)
            }
            $al = [ordered]@{}
            foreach ($l in $g.Values) {
                if ($l.Count -lt 2) { continue }
                $tri = @($l | Sort-Object { if ([string]$_.nomAdressage -match '\(') { 1 } else { 0 } }, { if ($_.surveille) { 0 } else { 1 } }, { try { [version][string]$_.ip } catch { [version]'0.0' } })
                foreach ($x in @($tri | Select-Object -Skip 1)) { $al[[string]$x.ip] = [string]$tri[0].ip }
            }
            return $al
        }
        $estServeurProd = {
            param($h)
            # (ADRIA, 23/12, « oui, compte-le ») la machine qui héberge Phare (srv-docker) compte aussi : surveillée comme les autres,
            # ses alertes entraient déjà dans le rond Serveurs, mais pas elle
            $t = [string]$h.type
            # (ADRIA, 09/12, « les NAS c'est pas des serveurs, à la limite un autre rond pour les NAS ») plus de « NAS / stockage »
            # ici : ils ont leur rond à eux (famille NAS de l'accueil)
            if (-not (& $horsZone $h.ip)) { return $t -in @('Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur', 'Serveur web', 'Hote Linux / SSH') }
            # (ADRIA, 09/12, « j'ai 30 serveurs dans Machines et 19 à l'accueil » ; « j'en ai mis d'autres en surveillé, toujours 19 »)
            # hors des réseaux serveurs : du référentiel, OU mis sous surveillance — les serveurs du VLAN 1 (SRV-APPLI1, SRV-APPLI2,
            # SRV-HOTE1…) n'entraient jamais dans le rond Serveurs de l'accueil, ni leurs alertes
            return ([bool]$h.nomDocumente -or [bool]$h.surveille) -and $t -in @('Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur')
        }
        $rattach = @{}
        if (($Config.PSObject.Properties.Name -contains 'decouverte') -and $Config.decouverte -and ($Config.decouverte.PSObject.Properties.Name -contains 'rattachements')) {
            foreach ($rt in @($Config.decouverte.rattachements)) { if ($rt.cidr -and $rt.site) { $rattach[[string]$rt.cidr] = [string]$rt.site } }
        }
        # --- contrôleur UniFi (Unifi.ps1) : switchs, bornes et passerelles Ubiquiti ---
        # Lu en lecture seule toutes les `cadenceSec` (120 s par défaut). Chaque
        # appareil devient une machine de Phare : son adresse du moment (DHCP), son
        # modèle, son micrologiciel, son état et ses ports — ces derniers au format
        # du SNMP, pour que la fiche, le plan du site et la grille des ports les
        # montrent comme ceux des switchs HP.
        $sUnifi = if (($Config.PSObject.Properties.Name -contains 'unifi') -and $Config.unifi) { $Config.unifi } else { $null }
        $unifiActif = [bool]($sUnifi -and $sUnifi.actif -and $sUnifi.url -and -not $Demo)
        # (lot 186 — essai, copie de démonstration seulement) la lecture UniFi contre un faux contrôleur local
        if ($Demo -and $env:PHARE_UNIFI_ESSAI -eq '1' -and $sUnifi -and $sUnifi.url) { $unifiActif = $true }
        $unifiCadence = if ($sUnifi -and $sUnifi.cadenceSec) { [math]::Max(30, [int]$sUnifi.cadenceSec) } else { 120 }
        $derniereUnifi = [datetime]::MinValue
        # (lot 277, revue du 11/12) LE CERTIFICAT RETENU DU CONTRÔLEUR (Unifi.ps1, PhareEpingle) : donnees/unifi-certificat.json,
        # passé à chaque lecture ; un autre est refusé avant l'envoi du compte, sauf renouvellement à l'échéance. Refusé : la
        # tâche « Contrôleur UniFi » propose de l'accepter (commande unifi-certificat).
        $cheminCertUnifi = Join-Path $dossierDonnees 'unifi-certificat.json'
        $certUnifi = $null; $certUnifiRefuse = $false
        if ([IO.File]::Exists($cheminCertUnifi)) { try { $certUnifi = [IO.File]::ReadAllText($cheminCertUnifi) | ConvertFrom-Json -DateKind String } catch { $certUnifi = $null } }
        $sauverCertUnifi = {
            try {
                if ($certUnifi -and $certUnifi.empreinte) { [IO.File]::WriteAllText("$cheminCertUnifi.tmp", ($certUnifi | ConvertTo-Json)); [IO.File]::Move("$cheminCertUnifi.tmp", $cheminCertUnifi, $true) }
                elseif ([IO.File]::Exists($cheminCertUnifi)) { [IO.File]::Delete($cheminCertUnifi) }
            } catch { $Partage.Erreur = "Certificat du contrôleur UniFi : $($_.Exception.Message)" }
        }
        # les paramètres d'une lecture : la section unifi de config.json, plus le certificat retenu
        $parametresUnifi = {
            $oP = [ordered]@{}
            if ($sUnifi) { foreach ($pP in $sUnifi.PSObject.Properties) { $oP[$pP.Name] = $pP.Value } }
            $oP.empreinte = if ($certUnifi -and $certUnifi.empreinte) { [string]$certUnifi.empreinte } else { '' }
            $oP.empreinteFin = if ($certUnifi -and $certUnifi.fin) { [string]$certUnifi.fin } else { '' }
            [pscustomobject]$oP
        }
        $pingUnifi = @{}   # (lot 263) ip d'un appareil UniFi choisi pour la fenêtre de la télé -> son dernier ping réussi
        # les compteurs des ports de chaque appareil (Get-AlertesUnifi), et la
        # lecture des clients du contrôleur : toutes les dix minutes, elle suffit
        # à dire où chacun est branché
        $precUnifi = @{}
        $histoBornes = @{}   # (lot 146) mac d'une borne -> dernier point d'historique écrit
        $horlogeUnifi = @{ clients = [datetime]::MinValue }
        $unifiCadenceClients = if ($sUnifi -and $sUnifi.cadenceClientsSec) { [math]::Max(120, [int]$sUnifi.cadenceClientsSec) } else { 600 }
        $etatUnifi = [ordered]@{ actif = $unifiActif; url = $(if ($sUnifi) { [string]$sUnifi.url } else { '' }); ok = $false; erreur = $null; lu = $null; appareils = 0; switchs = 0; bornes = 0; passerelles = 0; deconnectes = 0
            # tuiles « Bornes / Switchs UniFi en ligne » de l'accueil : appareils ADOPTÉS
            # seulement, et ceux hors ligne nommés (avec ou sans adresse aujourd'hui)
            bornesTotal = 0; bornesEnLigne = 0; switchsTotal = 0; switchsEnLigne = 0; clientsWifi = 0; horsLigne = @() }
        # Appareils OUBLIÉS par l'exploitant (bouton « Oublier cette machine »),
        # retenus par leur adresse MAC. Un switch UniFi retiré du parc reste connu
        # de son contrôleur tant qu'on ne l'y a pas « oublié » aussi : sans cette
        # mémoire, Phare le recréait toutes les deux minutes, avec son alerte
        # « Déconnecté du contrôleur UniFi » (le 30/10, l'USW Flex 2.5G de la DIAZ).
        # Un appareil oublié qui se RECONNECTE au contrôleur est bien de retour :
        # il reprend sa place.
        $cheminOublies = Join-Path $dossierDonnees 'oublies.json'
        $oublies = @{}
        if ([IO.File]::Exists($cheminOublies)) {
            try { $o = [IO.File]::ReadAllText($cheminOublies) | ConvertFrom-Json; foreach ($pr in $o.PSObject.Properties) { $oublies[$pr.Name] = $pr.Value } } catch {}
        }
        $sauverOublies = {
            try { [IO.File]::WriteAllText("$cheminOublies.tmp", ($oublies | ConvertTo-Json -Depth 3)); [IO.File]::Move("$cheminOublies.tmp", $cheminOublies, $true) } catch {}
        }
        # Sites OUBLIÉS (bouton « Oublier ce site » du plan) : un établissement
        # fermé, avec tout ce qui en dépend — ses sous-réseaux rattachés (Wi-Fi),
        # ses machines, ses appareils UniFi, son adresse sur la carte. config.json
        # est en lecture seule pour le conteneur : la liste vit dans les données,
        # et « Rétablir » la défait.
        $cheminSitesOublies = Join-Path $dossierDonnees 'sites-oublies.json'
        $sitesOublies = [ordered]@{}
        if ([IO.File]::Exists($cheminSitesOublies)) {
            try { $o = [IO.File]::ReadAllText($cheminSitesOublies) | ConvertFrom-Json; foreach ($pr in $o.PSObject.Properties) { $sitesOublies[$pr.Name] = $pr.Value } } catch {}
        }
        $sauverSitesOublies = {
            try { [IO.File]::WriteAllText("$cheminSitesOublies.tmp", ($sitesOublies | ConvertTo-Json -Depth 3)); [IO.File]::Move("$cheminSitesOublies.tmp", $cheminSitesOublies, $true) } catch {}
        }
        # les sous-réseaux des sites oubliés : le leur et ceux qui leur sont rattachés
        $reseauxOublies = {
            $l = [System.Collections.Generic.List[string]]::new()
            foreach ($c in @($sitesOublies.Keys)) { $l.Add([string]$c) }
            foreach ($k in @($rattach.Keys)) { if ($sitesOublies.Contains([string]$rattach[$k])) { $l.Add([string]$k) } }
            $l.ToArray()
        }
        $dansReseauOublie = { param($ipO) if (-not $sitesOublies.Count) { return $false }; [bool]@(@(& $reseauxOublies) | Where-Object { Test-IpDansCidr -Ip ([string]$ipO) -Cidr $_ }).Count }
        # Sites AJOUTÉS depuis Phare (05/11) : un réseau que l'UniFi, GLPI ou les
        # voisins LLDP voient et qu'aucun site ne couvre devient un site (« Ajouter
        # comme site ») ou le Wi-Fi d'un site (« Rattacher »). config.json est en
        # lecture seule : la liste vit dans les données, comme celle des réseaux ignorés.
        $cheminSitesAjoutes = Join-Path $dossierDonnees 'sites-ajoutes.json'
        # (12/11, sa demande : « faudrait pouvoir dire en amont, quand on ajoute, si c'est
        # de la téléphonie FMT pro, un réseau usager sur le VLAN 29, un nouveau sous-réseau
        # car on a ouvert un nouveau site… ») Chaque réseau rangé porte sa NATURE :
        #   site        un nouvel établissement : sur la carte, relevé
        #   wifi        le Wi-Fi professionnel d'un site : rattaché, relevé
        #   reseau      un autre réseau d'un site (caméras, scolaire…) : rattaché, relevé
        #   usager      un réseau usagers (VLAN 29, box à part) : DÉCLARÉ — ni rattaché ni
        #               relevé ; il reste observé (UniFi, LLDP) et paraît sur le plan du site
        #   telephonie  la téléphonie (VLAN 100) : déclarée de même ; son autocom (.1) est
        #               suivi dès qu'il répond
        # La nature d'un réseau déjà rangé se corrige (« nature-ajout ») sans le retirer.
        $sitesAjoutes = [ordered]@{}   # cidr -> { cidr; nom; code; type; site (cidr du site, hors « site ») ; par; le }
        if ([IO.File]::Exists($cheminSitesAjoutes)) {
            try { foreach ($pr in ([IO.File]::ReadAllText($cheminSitesAjoutes) | ConvertFrom-Json).PSObject.Properties) { $sitesAjoutes[$pr.Name] = $pr.Value } } catch {}
        }
        $sauverSitesAjoutes = {
            try { [IO.File]::WriteAllText("$cheminSitesAjoutes.tmp", ($sitesAjoutes | ConvertTo-Json -Depth 3)); [IO.File]::Move("$cheminSitesAjoutes.tmp", $cheminSitesAjoutes, $true) } catch {}
        }
        # (« réseau » : rattaché à un site sans être son Wi-Fi — la téléphonie 172.16.X,
        # des caméras ; ses machines ne passent pas pour des appareils Wi-Fi)
        $rattachAutres = @{}
        foreach ($sa in $sitesAjoutes.Values) {
            if ([string]$sa.type -in @('wifi', 'reseau') -and $sa.site) { $rattach[[string]$sa.cidr] = [string]$sa.site }
            if ([string]$sa.type -eq 'reseau') { $rattachAutres[[string]$sa.cidr] = $true }
        }
        $cheminReseauxIgnores = Join-Path $dossierDonnees 'reseaux-ignores.json'
        $reseauxIgnores = [ordered]@{}   # cidr -> { par; le }
        if ([IO.File]::Exists($cheminReseauxIgnores)) {
            try { foreach ($pr in ([IO.File]::ReadAllText($cheminReseauxIgnores) | ConvertFrom-Json).PSObject.Properties) { $reseauxIgnores[$pr.Name] = $pr.Value } } catch {}
        }
        $sauverReseauxIgnores = {
            try { [IO.File]::WriteAllText("$cheminReseauxIgnores.tmp", ($reseauxIgnores | ConvertTo-Json -Depth 3)); [IO.File]::Move("$cheminReseauxIgnores.tmp", $cheminReseauxIgnores, $true) } catch {}
        }
        # Les adresses vues HORS de tout site, par réseau /24, gardées 7 jours :
        # « a.b.c » -> { ips (ip -> vu); sources; indices (cidr d'un site voisin -> nombre);
        # unifi (nom de site du contrôleur -> nombre); noms (ip -> nom connu); premier; dernier }
        $reseauxVus = @{}
        $connu24 = @{}   # « a.b.c » -> couvert par un site ou un rattachement (cache, vidé à chaque calcul)
        $noterHorsSite = {
            param([string]$Ip, [string]$Source, [string]$SiteIndice, [string]$SiteUnifi, [string]$Nom, $ClientU = $null)
            if ($Ip -notmatch '^(10\.|172\.(1[6-9]|2\d|3[01])\.|192\.168\.)\d{1,3}\.\d{1,3}(\.\d{1,3})?$') { return }
            $p = $Ip.Split('.'); if ($p.Count -ne 4) { return }
            $k = "$($p[0]).$($p[1]).$($p[2])"
            if (-not $connu24.ContainsKey($k)) { $connu24[$k] = [bool]((& $placerIp "$k.1") -or (& $dansReseauOublie "$k.1")) }
            if ($connu24[$k] -or (& $placerIp $Ip)) { return }
            $mt = Get-Date
            if (-not $reseauxVus.ContainsKey($k)) { $reseauxVus[$k] = @{ ips = @{}; sources = @{}; indices = @{}; unifi = @{}; noms = @{}; vlans = @{}; boxes = @{}; ssids = @{}; premier = $mt; dernier = $mt } }
            $r = $reseauxVus[$k]; $r.ips[$Ip] = $mt; $r.sources[$Source] = $mt; $r.dernier = $mt
            # (les indices comptent des ADRESSES distinctes, pas des lectures)
            if ($SiteIndice) { if (-not $r.indices.ContainsKey($SiteIndice)) { $r.indices[$SiteIndice] = @{} }; $r.indices[$SiteIndice][$Ip] = $true }
            if ($SiteUnifi) { if (-not $r.unifi.ContainsKey($SiteUnifi)) { $r.unifi[$SiteUnifi] = @{} }; $r.unifi[$SiteUnifi][$Ip] = $true }
            if ($Nom) { $r.noms[$Ip] = $Nom }
            # (12/11) le VLAN d'un client du contrôleur UniFi : 29 = les usagers, 100 = la téléphonie
            if ($ClientU) {
                $vlC = $null; try { $vlC = Get-VlanClientUnifi -Parametres $sUnifi -Client $ClientU } catch {}
                if ($vlC) {
                    $kv = [string]$vlC.id
                    if (-not $r.vlans.ContainsKey($kv)) { $r.vlans[$kv] = @{ nom = [string]$vlC.nom; ips = @{} } }
                    $r.vlans[$kv].ips[$Ip] = $true
                }
                # (12/11) le SSID d'un client Wi-Fi : de quoi reconnaître le réseau à ranger
                if ($ClientU.ssid) {
                    $ks = [string]$ClientU.ssid
                    if (-not $r.ssids.ContainsKey($ks)) { $r.ssids[$ks] = @{} }
                    $r.ssids[$ks][$Ip] = $true
                }
                # (12/11) la box d'un réseau usagers : sa passerelle (.1 ou .254), vue en
                # filaire sur la prise d'un switch UniFi — de quoi la poser sur le plan
                # du site. Les box sont réglées pareil d'un site à l'autre : une par prise.
                # (12/11) … avec son VLAN : à la DG, 192.168.1.254 sur le port 8 de SW0110 est la
                # passerelle du réseau de déploiement (VLAN 4), pas la box des usagers (port 4 de SW0108)
                if ($ClientU.filaire -and $ClientU.swMac -and $ClientU.swPort -and $Ip -match '\.(1|254)$') {
                    $r.boxes["$Ip|$($ClientU.swMac)"] = @{ ip = $Ip; swMac = [string]$ClientU.swMac; swPort = [int]$ClientU.swPort; vu = $mt
                        vlan = $(if ($vlC) { [int]$vlC.id } else { $null }); vlanNom = $(if ($vlC) { [string]$vlC.nom } else { '' }) }
                }
            }
        }
        $reseauxInconnusPub = @(); $reseauxReconnusPub = @(); $dernierCalculInconnus = [datetime]::MinValue
        # (lot 184, « faut le savoir qu'on doit l'ajouter là, tu peux pas me le remonter sous forme d'alerte ? ») UN NOUVEAU RÉSEAU
        # hors des sites devient une alerte, une par réseau, jusqu'à ce qu'il soit rangé ou ignoré. Pas d'avalanche : pendant les
        # 24 premières heures, Phare APPREND en silence les réseaux déjà là (la liste reste dans la vue d'ensemble) ; ensuite seul
        # un réseau jamais vu sonne, et seulement s'il compte : 2 adresses au moins, ou un équipement réseau (borne ou switch
        # UniFi, voisin LLDP) — pas le téléphone d'un invité réglé à la main. Ce qui est connu ou signalé est gardé sur disque
        # (donnees/reseaux-signales.json) : un redémarrage, qui vide la mémoire des réseaux vus, ne fait rien resonner.
        $cheminReseauxSignales = Join-Path $dossierDonnees 'reseaux-signales.json'
        $reseauxSignales = @{ debut = (Get-Date).ToString('o'); connus = @{} }
        $sauverReseauxSignales = {
            try { [IO.File]::WriteAllText("$cheminReseauxSignales.tmp", (ConvertTo-Json -InputObject $reseauxSignales -Depth 4 -Compress)); [IO.File]::Move("$cheminReseauxSignales.tmp", $cheminReseauxSignales, $true) } catch {}
        }
        if ([IO.File]::Exists($cheminReseauxSignales)) {
            try {
                $luRS = [IO.File]::ReadAllText($cheminReseauxSignales) | ConvertFrom-Json -AsHashtable
                if ($luRS.debut) { $reseauxSignales.debut = [string]$luRS.debut }
                if ($luRS.connus) { foreach ($kRS in @($luRS.connus.Keys)) { $reseauxSignales.connus[[string]$kRS] = $luRS.connus[$kRS] } }
            } catch {}
        } else { & $sauverReseauxSignales }
        $reseauxSignalesActifs = @()
        # (lot 194, « si la conf change, si c'est un autre switch, que tu voies que c'est lui qui est relié au routeur et me
        # l'indiques ») LE SWITCH RELIÉ AU ROUTEUR DE CHAQUE SITE, retenu (donnees/liens-routeurs.json) : un changement — un
        # autre switch, une autre prise — est écrit au journal quand il est confirmé (vu à deux vérifications de suite, 5 min
        # d'écart : un placement qui hésite ne s'annonce pas) ; le premier repérage d'un site ne s'annonce pas, ni rien pendant
        # les 6 premières heures (les routeurs de tous les sites se placent alors, switch après switch : ce n'est pas un changement).
        $cheminLiensRouteurs = Join-Path $dossierDonnees 'liens-routeurs.json'
        $liensRouteurs = @{ debut = (Get-Date).ToString('o'); liens = @{} }
        if ([IO.File]::Exists($cheminLiensRouteurs)) {
            try {
                $luLR = [IO.File]::ReadAllText($cheminLiensRouteurs) | ConvertFrom-Json -AsHashtable
                if ($luLR.debut) { $liensRouteurs.debut = [string]$luLR.debut }
                if ($luLR.liens) { foreach ($kLR in @($luLR.liens.Keys)) { $liensRouteurs.liens[[string]$kLR] = $luLR.liens[$kLR] } }
            } catch {}
        }
        $sauverLiensRouteurs = {
            try { [IO.File]::WriteAllText("$cheminLiensRouteurs.tmp", (ConvertTo-Json -InputObject $liensRouteurs -Depth 6 -Compress)); [IO.File]::Move("$cheminLiensRouteurs.tmp", $cheminLiensRouteurs, $true) } catch {}
        }
        $dernierLiensRouteurs = [datetime]::MinValue
        $dernierSwitchsDetail = (Get-Date)   # (lot 208) le détail des switchs gardé sur disque, toutes les 10 minutes
        $dernierImportance = [datetime]::MinValue   # les switchs importants (05/11), chaque minute
        $debutImportance = Get-Date                  # (lot 96 : l'importance attend les prises des bornes, calculées 3 minutes après le démarrage)
        # Le sous-réseau relevé et le site d'une adresse : celui d'un site de
        # l'inventaire, sinon un réseau rattaché (Wi-Fi) présenté sous son site.
        $placerIp = {
            param($ipP)
            if (-not $inventaire -or -not $inventaire.sites) { return $null }
            foreach ($sx in @($inventaire.sites)) { if ($sx.cidr -and (Test-IpDansCidr -Ip ([string]$ipP) -Cidr ([string]$sx.cidr))) { return @{ cidr = [string]$sx.cidr; siteCidr = [string]$sx.cidr; site = [string]$sx.nom; wifi = $false } } }
            foreach ($rkP in @($rattach.Keys)) {
                if (-not (Test-IpDansCidr -Ip ([string]$ipP) -Cidr ([string]$rkP))) { continue }
                $sx = @($inventaire.sites | Where-Object { [string]$_.cidr -eq [string]$rattach[$rkP] })[0]
                if ($sx) { return @{ cidr = [string]$rkP; siteCidr = [string]$sx.cidr; site = [string]$sx.nom; wifi = -not $rattachAutres.ContainsKey([string]$rkP) } }
            }
            return $null
        }
        # (lot 184 — essai, copie de démonstration seulement) des réseaux vus hors des sites : un nouveau site (routeur en LLDP,
        # deux postes) et le téléphone d'un invité réglé à la main (une adresse : ne doit pas sonner)
        if ($Demo -and $env:PHARE_RESEAUX_ESSAI -eq '1') {
            & $noterHorsSite '10.10.177.150' 'lldp' '' ''
            & $noterHorsSite '10.10.177.20' 'unifi-filaire' '' '' 'PC17720'
            & $noterHorsSite '10.10.177.21' 'unifi-filaire' '' ''
            & $noterHorsSite '192.168.50.7' 'unifi-wifi' '' ''
        }
        # Le système exact d'un poste et la fin de ses correctifs, d'après GLPI :
        # c'est l'ÉDITION qui décide (Windows 11 Entreprise LTSC 24H2 : 2029 ;
        # Windows 10 LTSB 2016 : fini le 13/10/2026). L'annuaire, quand il est lu,
        # dit la même chose ; sans lui (en production), seul GLPI le sait.
        $appliquerSystemesGlpi = {
            foreach ($rS in @($hotes.Values)) {
                if (-not $rS.Contains('glpi') -or -not $rS.glpi -or -not $rS.glpi.os) { continue }
                $osS = [string]$rS.glpi.os; $bS = [int]$rS.glpi.build
                $rS.systeme = ($osS -replace '^Microsoft\s+') + $(if ($rS.glpi.osVersion) { ' ' + [string]$rS.glpi.osVersion }) + $(if ($bS) { " (build $bS)" })
                $fsS = Get-FinSupportOs -Os $osS -Build $bS
                if ($fsS) { $rS.finSupport = $fsS.ToString('yyyy-MM-dd') } elseif ($rS.Contains('finSupport')) { $rS.Remove('finSupport') }
            }
        }
        # Des postes que GLPI connaît et que Phare n'a jamais vus : ils bloquent le
        # ping depuis toujours (pare-feu Windows), le relevé ne les trouve donc pas.
        # L'adresse de leur dernier inventaire (moins de 3 jours) est vérifiée — un
        # port TCP, et leur nom NetBIOS s'il répond — avant d'entrer dans
        # l'inventaire. Un poste déjà connu sous son nom n'est pas repris (un portable
        # pingable en Wi-Fi n'a pas à reparaître par son adresse filaire). Rend le nombre ajouté.
        $decouvrirParGlpi = {
            param($FichesD)
            $rattacheesD = @{}
            foreach ($rD in @($hotes.Values)) { if ($rD.Contains('glpi') -and $rD.glpi -and $rD.glpi.id) { $rattacheesD[[string]$rD.glpi.id] = $true } }
            $limiteD = (Get-Date).AddDays(-3)
            $candidatsD = [System.Collections.Generic.List[object]]::new()
            foreach ($fD in @($FichesD.Values)) {
                if (-not $fD.nom -or $rattacheesD.ContainsKey([string]$fD.id) -or -not @($fD.ips).Count) { continue }
                $diD = ConvertTo-DateLue ([string]$fD.inventaire -replace ' ', 'T')
                if (-not $diD -or $diD -lt $limiteD) { continue }
                foreach ($ipD in @($fD.ips)) {
                    $ipD = [string]$ipD
                    if ($hotes.Contains($ipD) -or (& $dansReseauOublie $ipD)) { continue }
                    $plD = & $placerIp $ipD
                    if ($plD) { $candidatsD.Add([ordered]@{ ip = $ipD; nom = [string]$fD.nom; type = 'Poste Windows'; services = @(); placement = $plD; fiche = [string]$fD.id }) }
                    # hors de tout site : un réseau que Phare ignore (05/11)
                    else { try { & $noterHorsSite $ipD 'glpi' '' '' ([string]$fD.nom) } catch {} }
                }
            }
            if (-not $candidatsD.Count) { return 0 }
            $presentsD = Find-PresentsSansPing -Recs $candidatsD.ToArray() -EstDistant $horsZone -Max 200
            $nD = 0; $maintD = (Get-Date).ToString('o')
            # une seule adresse par poste, la filaire avant celle du Wi-Fi (03/11 :
            # CL1415 était entré deux fois, en 10.10.14.100 et en 10.10.141.13)
            $postesD = @{}
            foreach ($cD in @($candidatsD | Sort-Object { [int][bool]$_.placement.wifi })) {
                if (-not $presentsD.ContainsKey($cD.ip) -or $hotes.Contains($cD.ip) -or $postesD.ContainsKey($cD.fiche)) { continue }
                $postesD[$cD.fiche] = $true
                $portD = [int]$presentsD[$cD.ip]
                $nvD = [ordered]@{ ip = $cD.ip; nom = $cD.nom; premierVu = $maintD; dernierVu = $maintD; etat = 'ok'; ms = -1; pingBloque = $portD; surveille = $false
                    services = @([ordered]@{ port = $portD; nom = [string]$script:SERVICES_PORT[$portD] })
                    cidr = $cD.placement.cidr; siteCidr = $cD.placement.siteCidr; site = $cD.placement.site; trouvePar = 'glpi' }
                if ($cD.placement.wifi) { $nvD.reseau = 'Wi-Fi' }
                $nvD.type = Resolve-TypeHote -TypePorts (Get-TypeHote -Ports @($portD)) -Nom $cD.nom -OsParNom $osAD -Snmp $null -RoleReseau '' -Documente $null -HorsZoneServeurs (& $horsZone $cD.ip)
                $hotes[$cD.ip] = $nvD; $nD++
            }
            if ($nD) { & $ajouter ([pscustomobject]@{ date = $maintD; libelle = "$nD poste(s) trouvé(s) grâce à GLPI : muets au ping, ils répondent sur un port Windows"; categorie = 'Phare'; de = $null; vers = 'info' }) }
            return $nD
        }
        # (ADRIA, modification locale, « ajouter les VM sur le plan même si tu ne les pingues pas ») les machines virtuelles muettes
        # au ping (SRV-APPLI3) : vues dans la table ARP d'un switch avec une MAC Hyper-V ou VMware, absentes de l'inventaire, elles
        # répondent sur un port (Windows, SSH, web) — entrées comme les postes trouvés grâce à GLPI. Leur prise, puis leur hôte,
        # viennent ensuite de la table d'adresses des switchs (moteur/CartesServeurs.ps1).
        $decouvrirVmsArp = {
            $candV = [System.Collections.Generic.List[object]]::new()
            foreach ($ipV in @($vmsArp.Keys)) {
                if ($hotes.Contains($ipV) -or (& $dansReseauOublie $ipV)) { $vmsArp.Remove($ipV); continue }
                $plV = & $placerIp $ipV; if (-not $plV) { $vmsArp.Remove($ipV); continue }
                $candV.Add([ordered]@{ ip = $ipV; nom = ''; type = 'Serveur Windows'; services = @(); placement = $plV; mac = [string]$vmsArp[$ipV] })
            }
            if (-not $candV.Count) { return 0 }
            $presV = Find-PresentsSansPing -Recs $candV.ToArray() -EstDistant $horsZone -Max 50
            $nV = 0; $mV = (Get-Date).ToString('o')
            foreach ($cV in $candV) {
                if (-not $presV.ContainsKey($cV.ip) -or $hotes.Contains($cV.ip)) { continue }
                $portV = [int]$presV[$cV.ip]
                $nomV = ''; try { $nomV = [string]([System.Net.Dns]::GetHostEntry($cV.ip).HostName) } catch {}
                if ($nomV -eq $cV.ip) { $nomV = '' }
                $nvV = [ordered]@{ ip = $cV.ip; nom = $nomV; premierVu = $mV; dernierVu = $mV; etat = 'ok'; ms = -1; pingBloque = $portV; surveille = $false
                    services = @([ordered]@{ port = $portV; nom = [string]$script:SERVICES_PORT[$portV] })
                    cidr = $cV.placement.cidr; siteCidr = $cV.placement.siteCidr; site = $cV.placement.site; trouvePar = 'arp-vm'; mac = $cV.mac; macSource = 'arp' }
                $nvV.type = Resolve-TypeHote -TypePorts (Get-TypeHote -Ports @($portV)) -Nom $nomV -OsParNom $osAD -Snmp $null -RoleReseau '' -Documente $null -HorsZoneServeurs (& $horsZone $cV.ip)
                $hotes[$cV.ip] = $nvV; $vmsArp.Remove($cV.ip); $nV++
            }
            if ($nV) { & $ajouter ([pscustomobject]@{ date = $mV; libelle = "$nV machine(s) virtuelle(s) trouvée(s) par la table ARP des switchs : muettes au ping, elles répondent sur un port"; categorie = 'Phare'; de = $null; vers = 'info' }) }
            return $nV
        }
        # La conformité des postes (carte de l'accueil) : chiffrement BitLocker,
        # fin des correctifs, administration en clair (Telnet, VNC), inventaire
        # GLPI ancien. Recalculée toutes les 10 minutes et après chaque lecture de GLPI.
        $etatConformite = [ordered]@{ calcule = $null }
        $dernierConformite = [datetime]::MinValue
        $calculerConformite = {
            $aujC = (Get-Date).Date
            $postesC = @($hotes.Values | Where-Object { [string]$_.type -in @('Poste Windows', 'Machine Windows', 'Appel malade') })
            $avecGlpiC = @($postesC | Where-Object { $_.Contains('glpi') -and $_.glpi })
            $blC = @{ oui = 0; non = 0; partiel = 0 }
            foreach ($pC in $avecGlpiC) { $bC = [string]$pC.glpi.bitlocker; if ($blC.ContainsKey($bC)) { $blC[$bC]++ } }
            $horsC = @{}; $bientotC = @{}
            foreach ($rC in @($hotes.Values)) {
                if (-not $rC.Contains('finSupport') -or -not $rC.finSupport) { continue }
                $finC = $null
                try { $finC = [datetime]::ParseExact([string]$rC.finSupport, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } catch { continue }
                $libC = if ($rC.Contains('glpi') -and $rC.glpi -and $rC.glpi.os) { ([string]$rC.glpi.os -replace '^Microsoft\s+') + $(if ($rC.glpi.osVersion) { ' ' + [string]$rC.glpi.osVersion }) }
                elseif ($rC.systeme) { [string]$rC.systeme } elseif ($rC.systemeSmb) { [string]$rC.systemeSmb } else { 'Windows' }
                $cleC = "$libC|$($finC.ToString('yyyy-MM-dd'))"
                if ($finC -lt $aujC) { $horsC[$cleC] = 1 + [int]$horsC[$cleC] }
                elseif ($finC -lt $aujC.AddDays(180)) { $bientotC[$cleC] = 1 + [int]$bientotC[$cleC] }
            }
            $enListeC = { param($t) @($t.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { $pp = $_.Key -split '\|'; [ordered]@{ libelle = $pp[0]; fin = $pp[1]; n = $_.Value } }) }
            $telnetC = @{}; $vncC = 0
            foreach ($rC in @($hotes.Values)) {
                $psC = @(); try { $psC = @($rC.services | Where-Object { $_ } | ForEach-Object { [int]$_.port }) } catch {}
                if (23 -in $psC) { $tC = [string]$rC.type; $telnetC[$tC] = 1 + [int]$telnetC[$tC] }
                if (5900 -in $psC) { $vncC++ }
            }
            $limiteC = (Get-Date).AddDays(-30)
            $ancienC = @($avecGlpiC | Where-Object { $dC = ConvertTo-DateLue ([string]$_.glpi.inventaire -replace ' ', 'T'); $dC -and $dC -lt $limiteC }).Count
            $etatConformite.Clear()
            $etatConformite.calcule = (Get-Date).ToString('o')
            $etatConformite.postes = $postesC.Count
            $etatConformite.avecGlpi = $avecGlpiC.Count
            $etatConformite.bitlocker = [ordered]@{ oui = $blC.oui; non = $blC.non; partiel = $blC.partiel }
            $etatConformite.horsSupport = @(& $enListeC $horsC)
            $etatConformite.bientot = @(& $enListeC $bientotC)
            $etatConformite.telnet = [ordered]@{ total = [int](($telnetC.Values | Measure-Object -Sum).Sum); parType = $telnetC }
            $etatConformite.vnc = $vncC
            $etatConformite.inventaireAncien = $ancienC
        }
        # La sécurité (onglet « Sécurité », 03/11) : versions de l'infrastructure
        # jugées, exposition du parc, classement des sites. Les logiciels et la veille
        # se remplissent au retour de GLPI et de l'ouvrier de veille.
        $calculerSecurite = {
            $infraS = [System.Collections.Generic.List[object]]::new()
            foreach ($rS in @($hotes.Values | Where-Object { $_.Contains('versionInfra') -and $_.versionInfra })) {
                $vi = $rS.versionInfra
                $infraS.Add([ordered]@{
                        ip = [string]$rS.ip; site = [string]$rS.site
                        nom = $(if ($rS.nom) { [string]$rS.nom } elseif ($rS.Contains('nomDocumente') -and $rS.nomDocumente) { [string]$rS.nomDocumente } else { '' })
                        produit = [string]$vi.produit; version = [string]$vi.version
                        detail = $(if ($vi.serveur) { [string]$vi.serveur } elseif ($vi.complet) { [string]$vi.complet } else { '' })
                        gravite = [string]$vi.gravite; raison = [string]$vi.raison; cves = [string]$vi.cves; erreur = [string]$vi.erreur; lu = [string]$vi.lu
                    })
            }
            # (et les logiciels de supervision eux-mêmes : le contrôleur UniFi, GLPI)
            $autresS = @()
            if ($etatUnifi.Contains('versionControleur') -and $etatUnifi.versionControleur) { $autresS += @{ nom = 'Contrôleur UniFi'; produit = 'UniFi Network'; version = [string]$etatUnifi.versionControleur } }
            if ($glpiVersion) { $autresS += @{ nom = 'GLPI'; produit = 'GLPI'; version = [string]$glpiVersion } }
            foreach ($ex in $autresS) { $infraS.Add([ordered]@{ ip = ''; site = ''; nom = $ex.nom; produit = $ex.produit; version = $ex.version; detail = ''; gravite = ''; raison = ''; cves = ''; erreur = ''; lu = '' }) }
            $etatSecurite.infra = @($infraS)
            $etatSecurite.exposition = Get-ExpositionSecu -Hotes $hotes
            $etatSecurite.calcule = (Get-Date).ToString('o')
        }
        # Les prises des bornes Wi-Fi, vues pour le BPDU Guard (Topologie.ps1, 03/11) :
        # le détail servi à part (/api/prises-bornes), le résumé dans l'état
        $dernierPrises = (Get-Date).AddMinutes(-7)
        $calculerPrisesBornes = {
            $pb = Get-PrisesBornes -Hotes $hotes -Switchs $Partage.Switchs
            $Partage.PrisesBornes = $pb | ConvertTo-Json -Depth 8 -Compress
            $etatSecurite.prisesBornes = [ordered]@{ calcule = $pb.calcule; switchsLus = $pb.switchsLus; resume = $pb.resume }
            # (lot 96) les switchs qui portent des bornes Wi-Fi : de quoi les dire « importants » (Get-ImportanceSwitchs, chaque minute)
            try { $Partage.BornesParSwitch = Get-BornesParSwitch -PrisesBornes $pb } catch { $Partage.Erreur = "Bornes par switch : $($_.Exception.Message)" }
            # toutes les prises des switchs (05/11), le verdict des bornes repris
            try {
                $pa = Get-PortsBpdu -Hotes $hotes -Switchs $Partage.Switchs -PrisesBornes $pb
                $Partage.PortsBpdu = $pa | ConvertTo-Json -Depth 8 -Compress
                $etatSecurite.portsBpdu = [ordered]@{ calcule = $pa.calcule; switchsLus = $pa.switchsLus; resume = $pa.resume }
            } catch { $Partage.Erreur = "Prises des switchs (BPDU Guard) : $($_.Exception.Message)" }
        }
        # (lot 288) LES ÉCHECS DE CONNEXION WI-FI (Get-EchecsWifiUnifi), à chaque lecture du contrôleur qui en rapporte :
        # la fiche de chaque appareil connu (par son adresse MAC) porte ceux des dernières 24 h (wifiEchecs), et une alerte
        # « à surveiller » part — sa règle, choisie le 22/12 sur 24 h de mesures (réseaux internes : 10 appareils à 10
        # échecs ou plus, 2 à 30 ou plus) — pour un appareil BLOQUÉ (10 échecs ou plus, aucune connexion réussie) ou
        # INSTABLE (30 échecs ou plus, le dernier il y a moins d'une heure : réparé, l'alerte se referme sans attendre que
        # les 24 h s'écoulent ; un bloqué, lui, l'est tant qu'aucune connexion n'a réussi). Pas d'alerte pour le Wi-Fi des usagers et des invités, ni pour une adresse MAC
        # tirée au hasard (téléphones personnels). Point-sourcé : il remplace $alertesWifi.
        $majEchecsWifi = {
            $limW = (Get-Date).AddMinutes(-30)
            foreach ($sW in @($echecsWifi.Keys)) { if ($echecsWifi[$sW].le -lt $limW) { $echecsWifi.Remove($sW) } }   # un site plus relu depuis une demi-heure : oublié
            $parMacW = @{}
            foreach ($rW in @($hotes.Values)) { if ($rW.mac) { $parMacW[([string]$rW.mac).ToLowerInvariant()] = $rW } }
            $vusW = @{}; $nvW = [System.Collections.Generic.List[object]]::new()
            $maintW = Get-Date; $epochW = [long]([datetimeoffset]$maintW).ToUnixTimeMilliseconds()
            foreach ($sW in @($echecsWifi.Keys)) {
                $luW = $echecsWifi[$sW]
                foreach ($cW in @($luW.clients)) {
                    if (-not $cW -or -not $cW.mac) { continue }
                    $recW = $parMacW[[string]$cW.mac]; $borneW = $parMacW[[string]$cW.borne]
                    $nomBorneW = if ($borneW) { "$([string]$borneW.nom) ($([string]$borneW.ip))" } else { '' }
                    $clesW = @($cW.raisons.Keys | Sort-Object { - [int]$cW.raisons[$_] }, { $_ })
                    $raisonsW = (@($clesW | ForEach-Object { "$(Get-LibelleEchecWifi $_) ×$([int]$cW.raisons[$_])" }) -join ', ')
                    $dernierW = if ([long]$cW.dernierKo -gt 0) { [datetimeoffset]::FromUnixTimeMilliseconds([long]$cW.dernierKo).LocalDateTime } else { $null }
                    if ($recW) {
                        $vusW[[string]$recW.ip] = $true
                        $recW.wifiEchecs = [ordered]@{ ko = [int]$cW.ko; ok = [int]$cW.ok; raisons = $raisonsW; ssid = [string]$cW.ssid; borne = $nomBorneW
                            dernierKo = $(if ($dernierW) { $dernierW.ToString('o') } else { '' }); siteUnifi = [string]$luW.desc; le = $luW.le.ToString('o') }
                    }
                    if ([string]$cW.ssid -match '(?i)usager|invit|guest' -or (Test-MacPrivee ([string]$cW.mac))) { continue }
                    $bloqueW = ([int]$cW.ko -ge 10 -and [int]$cW.ok -eq 0); $instableW = ([int]$cW.ko -ge 30)
                    # (un appareil bloqué qui a cessé d'essayer n'en est pas moins déconnecté — l'imprimante du 45-CDS, dernier
                    # essai deux heures plus tôt, le 22/12 : la condition d'une heure ne vaut que pour l'instable)
                    if (-not ($bloqueW -or ($instableW -and ($epochW - [long]$cW.dernierKo) -le 3600000))) { continue }
                    $cibleW = if ($recW) { [string]$recW.ip } else { [string]$cW.mac }
                    $ssidW = if ($cW.ssid) { " $($cW.ssid)" } else { '' }
                    $raisonW = $(if ($bloqueW) { "Ne parvient pas à se connecter au Wi-Fi${ssidW} : $([int]$cW.ko) échecs en 24 h ($raisonsW), aucune connexion réussie" }
                        else { "Connexions au Wi-Fi${ssidW} difficiles : $([int]$cW.ko) échecs en 24 h ($raisonsW) pour $([int]$cW.ok) réussies" }) +
                        $(if ($nomBorneW) { " — borne $nomBorneW" } else { '' }) + ' → ' + (Get-ConseilEchecWifi ([string]$clesW[0]))
                    $nvW.Add([ordered]@{ id = "$cibleW|wifi-echec"; cible = $cibleW
                            cibleNom = $(if ($recW -and $recW.nom) { [string]$recW.nom } elseif ($cW.nom) { [string]$cW.nom } else { [string]$cW.mac })
                            cibleSite = $(if ($recW -and $recW.site) { [string]$recW.site } elseif ($borneW -and $borneW.site) { [string]$borneW.site } else { '' })
                            cibleType = $(if ($recW) { [string]$recW.type } else { '' })
                            gravite = 'alerte'; type = 'wifi-echec'; raison = $raisonW; depuis = $maintW.ToString('o'); valeur = [int]$cW.ko })
                }
            }
            foreach ($rW in @($hotes.Values)) { if ($rW.Contains('wifiEchecs') -and -not $vusW.ContainsKey([string]$rW.ip)) { $rW.Remove('wifiEchecs') } }
            $alertesWifi = $nvW.ToArray()
        }
        $lireUnifi = {
            try {
                $etatChangeU = $false   # (lot 277) un appareil a changé d'état : hotes.json est écrit à la fin de la lecture
                # (lot 186) ce que l'ouvrier UniFi a lu ($resUnifi) : la lecture n'a plus lieu ici, dans le tour
                if ($resUnifi.erreur) { throw [string]$resUnifi.erreur }
                $apps = @($resUnifi.apps)
                # la version du contrôleur lui-même (UniFi Network), lue une fois l'heure par l'ouvrier :
                # la veille du CERT-FR la compare à ses avis
                if ($resUnifi.version) { $etatUnifi.versionControleur = [string]$resUnifi.version }
                $maintenantU = (Get-Date).ToString('o')
                # les appareils oubliés restent oubliés tant qu'ils ne se reconnectent pas
                $retenus = [System.Collections.Generic.List[object]]::new()
                foreach ($ap in $apps) {
                    $macO = [string]$ap.mac
                    if ($ap.ip -and (& $dansReseauOublie $ap.ip)) { continue }   # sur un site oublié
                    if ($macO -and $oublies.ContainsKey($macO)) {
                        if ($ap.etat -ne 'connecte') { continue }
                        $oublies.Remove($macO); & $sauverOublies
                        & $ajouter ([pscustomobject]@{ date = $maintenantU; libelle = "$($ap.nom) ($($ap.ip)) s'est reconnecté au contrôleur UniFi : il reprend sa place"; categorie = 'Phare'; cible = [string]$ap.ip; de = $null; vers = 'info' })
                    }
                    $retenus.Add($ap)
                }
                $apps = @($retenus)
                # Un appareil HORS LIGNE n'a plus d'adresse : celle que donne le
                # contrôleur est la dernière qu'il a eue, et le DHCP la redonne. Le
                # 30/10, AP1903 et AP1901, déconnectées, « occupaient » 10.10.108.51 et
                # .58, devenues PO01SI05 et PO2313 : Phare collait l'identité des bornes
                # sur ces PC. Un appareil hors ligne ne garde donc sa dernière adresse
                # que tant que rien ne dit qu'elle a changé de main (un relevé y a vu
                # une machine après son départ, ou une réponse SMB — jamais d'un
                # appareil UniFi) et, pour une borne (non surveillée), pas plus d'un
                # jour. Sinon il est détaché : compté et nommé par les tuiles de
                # l'accueil, absent de l'inventaire. Un appareil EN LIGNE retrouvé à
                # une autre adresse quitte l'ancienne.
                $ipsParMac = @{}
                foreach ($ipk in @($hotes.Keys)) {
                    $rk = $hotes[$ipk]
                    if ($rk.Contains('unifi') -and $rk.mac) { if (-not $ipsParMac.ContainsKey([string]$rk.mac)) { $ipsParMac[[string]$rk.mac] = [System.Collections.Generic.List[string]]::new() }; $ipsParMac[[string]$rk.mac].Add([string]$ipk) }
                }
                $detacher = {
                    param($ipD, $macD)
                    if (-not $hotes.Contains($ipD)) { return }
                    $rd = $hotes[$ipD]
                    if ([string]$rd.mac -ne [string]$macD -or -not $rd.Contains('unifi')) { return }
                    # rien d'autre que le contrôleur ne connaissait cette adresse : elle disparaît
                    $autre = ($rd.Contains('services') -and @($rd.services).Count) -or $rd.Contains('smb') -or $rd.Contains('web')
                    if (-not $autre) { $hotes.Remove($ipD); return }
                    foreach ($cle in @('unifi', 'etatSource', 'mac', 'mesureOk', 'alertesUnifi', 'alertesBoucles', 'prisesPostes')) { if ($rd.Contains($cle)) { $rd.Remove($cle) } }
                    if ($rd.Contains('snmp') -and $rd.snmp -and [string]$rd.snmp.source -eq 'unifi') { $rd.Remove('snmp') }
                    # son nom et son type redeviennent ceux que le relevé lui trouve
                    if (-not $rd.nomManuel) {
                        $rd.nom = if ($rd.Contains('smb') -and $rd.smb.dnsNom) { [string]$rd.smb.dnsNom } elseif ($rd.Contains('smb') -and $rd.smb.nom) { [string]$rd.smb.nom } elseif ($rd.Contains('nomDetecte')) { [string]$rd.nomDetecte } else { '' }
                    }
                    if (-not $rd.typeManuel) {
                        $psD = @(); if ($rd.services) { try { $psD = @($rd.services | ForEach-Object { [int]$_.port }) } catch { $psD = @() } }
                        $btD = if ($psD.Count) { Get-TypeHote -Ports $psD } else { 'Hote' }
                        $rd.type = Resolve-TypeHote -TypePorts $btD -Nom ([string]$rd.nom) -OsParNom $osAD -Snmp $null -RoleReseau '' -Documente $null -HorsZoneServeurs (& $horsZone $ipD) `
                            -Smb (Get-Preuve $rd 'smb') -Ubnt (Get-Preuve $rd 'ubnt') -Web (Get-Preuve $rd 'web') -Bannieres (Get-Preuve $rd 'bannieres') -Fabricant ([string]$rd.fabricant) -Mac ([string]$rd.mac)
                    }
                    $dvD = ConvertTo-DateLue $rd.dernierVu
                    # (tenue par le contrôleur, c'est dans « reponduLe » que le relevé notait ses réponses)
                    $drD = if ($rd.Contains('reponduLe')) { ConvertTo-DateLue $rd.reponduLe } else { $null }
                    if ($drD -and (-not $dvD -or $drD -gt $dvD)) { $dvD = $drD; $rd.dernierVu = $drD.ToString('o') }
                    if ($rd.Contains('reponduLe')) { $rd.Remove('reponduLe') }
                    $rd.etat = if ($dvD -and ((Get-Date) - $dvD).TotalHours -lt 3) { 'ok' } else { 'inconnu' }
                    if (-not $rd.surveilleManuel -and -not $rd.roles) { $rd.surveille = $false }
                }
                $horsLigne = [System.Collections.Generic.List[object]]::new()
                $lies = [System.Collections.Generic.List[object]]::new()
                # les adresses que tiennent, en ce moment, des appareils UniFi connectés,
                # et ce qui, branché DERRIÈRE chaque appareil, répond au contrôleur
                $ipsConnectes = @{}; $derriereDe = @{}
                foreach ($ap in $apps) {
                    if ($ap.etat -in @('deconnecte', 'battement-perdu', 'isole')) { continue }
                    if ($ap.ip) { $ipsConnectes[[string]$ap.ip] = [string]$ap.nom }
                    if ($ap.uplinkMac) { $derriereDe[[string]$ap.uplinkMac] = 1 + [int]$derriereDe[[string]$ap.uplinkMac] }
                }
                foreach ($ap in $apps) {
                    $ipU = [string]$ap.ip; $macU = [string]$ap.mac
                    if ($ap.etat -notin @('deconnecte', 'battement-perdu', 'isole')) {
                        # en ligne : ses anciennes adresses ne le désignent plus
                        if ($ipsParMac.ContainsKey($macU)) { foreach ($ancienne in @($ipsParMac[$macU])) { if ($ancienne -ne $ipU) { & $detacher $ancienne $macU } } }
                        if ($ipU) { $lies.Add($ap) }
                        continue
                    }
                    # (10/11) DÉCONNECTÉ DU CONTRÔLEUR N'EST PAS ÉTEINT. L'USW-24-PoE de Massé,
                    # muet pour son contrôleur de 00 h 08 au matin, répondait à son adresse et
                    # le switch branché derrière lui restait connecté. Au relevé de 02 h, son
                    # adresse « répondait après son départ » : Phare l'a crue redonnée par le
                    # DHCP, a détaché le switch de l'inventaire (un « hôte Linux » sans nom) et
                    # son alerte s'est refermée — plus rien à l'écran jusqu'au matin.
                    # Deux preuves de vie, désormais :
                    #  - des appareils UniFi CONNECTÉS le donnent pour leur lien montant ;
                    #  - son adresse répond, et rien ne dit qu'une autre machine l'a prise.
                    $vuLe = ConvertTo-DateLue $ap.vuLe
                    $derriere = [int]$derriereDe[$macU]
                    $reprise = ''; $garde = [bool]$ipU; $repond = $false
                    if ($ipU -and $ipsConnectes.ContainsKey($ipU)) {
                        # un autre appareil UniFi, connecté, tient aujourd'hui cette adresse
                        $reprise = [string]$ipsConnectes[$ipU]; $garde = $false
                    }
                    elseif ($ipU -and $hotes.Contains($ipU)) {
                        $rx = $hotes[$ipU]
                        # quand l'adresse a répondu pour la dernière fois : « dernierVu » d'une
                        # fiche ordinaire (relevé, surveillance) ; « reponduLe » d'une fiche tenue
                        # par le contrôleur (le relevé et le ping de surveillance l'y notent)
                        $dvx = ConvertTo-DateLue $rx.dernierVu
                        $drx = if ($rx.Contains('reponduLe')) { ConvertTo-DateLue $rx.reponduLe } else { $null }
                        $smbX = $rx.Contains('smb') -and $rx.smb
                        # … APRÈS que le contrôleur l'a perdu (dix minutes de marge pour
                        # « dernierVu » : la dernière lecture « connecté » peut suivre de peu le
                        # dernier contact ; trois pour « reponduLe », noté seulement une fois perdu)
                        $apres = [bool]($vuLe -and (($dvx -and $dvx -gt $vuLe.AddMinutes(10)) -or ($drx -and $drx -gt $vuLe.AddMinutes(3))))
                        $quand = if ($drx -and (-not $dvx -or $drx -gt $dvx)) { $drx } else { $dvx }
                        # C'est LUI si rien ne dit autre chose : SSH seul (ce qu'expose un appareil
                        # UniFi), ni partage Windows, ni page web, ni autre nom, ni autre adresse MAC.
                        $luiMeme = $false
                        if ($apres -and -not $smbX) {
                            $portsX = @(); try { $portsX = @($rx.services | Where-Object { $_ } | ForEach-Object { [int]$_.port }) } catch { $portsX = @() }
                            $nomX = (([string]$rx.nom) -split '\.')[0]
                            $luiMeme = ($portsX -contains 22) -and -not @($portsX | Where-Object { $_ -ne 22 }).Count -and -not $rx.Contains('web') `
                                -and (-not $nomX -or $nomX -eq (([string]$ap.nom) -split '\.')[0]) `
                                -and (-not $rx.Contains('ubnt') -or -not $rx.ubnt -or -not $rx.ubnt.mac -or ([string]$rx.ubnt.mac).ToLowerInvariant() -eq $macU)
                        }
                        # « répond encore » ne vaut que frais : dix minutes s'il est surveillé (le
                        # ping de surveillance le note toutes les 30 s), quatre heures sinon (un
                        # relevé toutes les deux heures)
                        if ($luiMeme) { $repond = [bool]($quand -and ((Get-Date) - $quand).TotalMinutes -lt $(if ($rx.surveille) { 10 } else { 240 })) }
                        elseif ($smbX -or $apres) {
                            $reprise = if ($smbX -and $rx.smb.dnsNom) { [string]$rx.smb.dnsNom } elseif ($smbX -and $rx.smb.nom) { [string]$rx.smb.nom } elseif ($rx.nom -and [string]$rx.nom -ne [string]$ap.nom) { [string]$rx.nom } else { '' }
                            $garde = $false
                        }
                    }
                    # une borne éteinte depuis plus d'un jour (ou depuis on ne sait quand) n'a plus d'adresse à elle
                    if ($garde -and -not $repond -and -not $derriere -and [string]$ap.typeUnifi -eq 'uap' -and (-not $vuLe -or ((Get-Date) - $vuLe).TotalHours -gt 24)) { $garde = $false }
                    $ap.repondEncore = $repond; $ap.derriere = $derriere
                    # ancienne adresse ailleurs dans l'inventaire : il la quitte aussi
                    if ($ipsParMac.ContainsKey($macU)) { foreach ($ancienne in @($ipsParMac[$macU])) { if ($ancienne -ne $ipU) { & $detacher $ancienne $macU } } }
                    if ($ap.adopte) {
                        # de quoi le reconnaître (10/11, « il ne me dit pas qui c'est » : un switch
                        # jamais renommé s'appelle comme son modèle) : son site, ce que le contrôleur
                        # en dit au juste, sur quelle prise il est branché, ce qui répond derrière lui
                        $siteH = ''; $brH = ''
                        if ($ipU) { foreach ($sx in @($inventaire.sites)) { if ($sx.cidr -and (Test-IpDansCidr -Ip $ipU -Cidr ([string]$sx.cidr))) { $siteH = [string]$sx.nom; break } } }
                        if (-not $siteH -and $ipU) { foreach ($rk in $rattach.Keys) { if (Test-IpDansCidr -Ip $ipU -Cidr $rk) { $sR = @($inventaire.sites | Where-Object { $_.cidr -eq $rattach[$rk] })[0]; if ($sR) { $siteH = [string]$sR.nom }; break } } }
                        # (la prise, si le switch qui la porte est toujours dans l'inventaire)
                        if ($garde -and $hotes.Contains($ipU) -and $hotes[$ipU].Contains('branchement') -and $hotes[$ipU].branchement -and $hotes[$ipU].branchement.switch `
                                -and $hotes[$ipU].branchement.switchIp -and $hotes.Contains([string]$hotes[$ipU].branchement.switchIp)) {
                            $brH = "$($hotes[$ipU].branchement.switch), port $($hotes[$ipU].branchement.port)"
                        }
                        $horsLigne.Add([ordered]@{
                                nom = [string]$ap.nom; modele = [string]$ap.modele; typeUnifi = [string]$ap.typeUnifi; mac = $macU; derniereIp = $ipU
                                depuis = $(if ($vuLe) { $vuLe.ToString('o') } else { $null }); adresse = $garde; repriseePar = $reprise
                                etat = [string]$ap.etat; site = $siteH; siteUnifi = [string]$ap.siteUnifi; repond = $repond; derriere = $derriere
                                amont = [string]$ap.uplinkNom; amontPort = $ap.uplinkPort; branche = $brH
                            })
                    }
                    if ($garde) { $lies.Add($ap) }
                    elseif ($ipU) { & $detacher $ipU $macU }
                }
                $etatUnifi.horsLigne = @($horsLigne)
                $parMac = @{}
                $tauxUnifi = @{}   # mac -> index du port -> erreurs par heure (Get-AlertesUnifi)
                # (lot 189, « pareil pour une borne Wi-Fi » : sa consommation PoE) les watts que fournit chaque prise d'un
                # switch UniFi : une borne branchée sur l'une d'elles les reprend (un switch HP ne les donne pas prise par prise)
                $poeParPrise = @{}
                foreach ($apS in $lies) { if ([string]$apS.typeUnifi -eq 'usw') { foreach ($pS in @($apS.ports)) { if ($pS -and $pS.poeW) { $poeParPrise["$(([string]$apS.mac).ToLowerInvariant())|$([int]$pS.index)"] = [double]$pS.poeW } } } }
                foreach ($ap in $lies) {
                    $ipU = [string]$ap.ip
                    if (-not $ipU) { continue }
                    if (-not $hotes.Contains($ipU)) { $hotes[$ipU] = [ordered]@{ ip = $ipU; premierVu = $maintenantU; surveille = $false } }
                    $rec = $hotes[$ipU]
                    if (-not $rec.nomManuel -and $ap.nom) { $rec.nom = [string]$ap.nom }
                    if (-not $rec.typeManuel) { $rec.type = [string]$ap.type }
                    $rec.mac = [string]$ap.mac
                    # seuls « déconnecté », « battement perdu » et « isolé » disent que
                    # l'appareil ne répond plus ; une mise à jour, un provisionnement ou
                    # une adoption en cours sont passagers et l'appareil, lui, est vivant
                    $connecte = ($ap.etat -notin @('deconnecte', 'battement-perdu', 'isole'))
                    $avantEtatU = [string]$rec.etat
                    $rec.etat = if ($connecte) { 'ok' } else { 'injoignable' }
                    if ($avantEtatU -ne [string]$rec.etat) { $etatChangeU = $true }   # (lot 277) écrit tout de suite (fin de la lecture)
                    $rec.etatSource = 'unifi'
                    if ($connecte) { $rec.dernierVu = $maintenantU; $rec.mesureOk = $maintenantU; if ($rec.Contains('reponduLe')) { $rec.Remove('reponduLe') } }
                    $rec.unifi = [ordered]@{
                        modele = $ap.modele; code = $ap.code; typeUnifi = $ap.typeUnifi; version = $ap.version; etat = $ap.etat
                        # déconnecté du contrôleur, mais vivant (10/11) : son adresse répond
                        # encore, ou des appareils connectés le donnent pour lien montant
                        repondEncore = [bool]$ap.repondEncore; derriere = [int]$ap.derriere; site = [string]$ap.siteUnifi
                        clients = $ap.clients; cpuPct = $ap.cpuPct; memPct = $ap.memPct; temperatureC = $ap.temperatureC; surchauffe = $ap.surchauffe
                        uplinkMac = $ap.uplinkMac; uplinkPort = $ap.uplinkPort; vu = $maintenantU
                        # vu pour la dernière fois par le contrôleur (hors ligne : depuis quand)
                        vuLe = $ap.vuLe
                        # le câble qui le relie (vitesse négociée / possible), le Wi-Fi d'une borne
                        uplinkVitesse = $ap.uplinkVitesse; uplinkMax = $ap.uplinkMax; uplinkType = $ap.uplinkType; uplinkNom = $ap.uplinkNom
                        uplinkBas = $ap.uplinkBas; uplinkHaut = $ap.uplinkHaut   # (lot 183) son débit montant, en kb/s (vue « Branchements »)
                        poeW = $(if ($ap.uplinkMac -and $null -ne $ap.uplinkPort) { $poeParPrise["$([string]$ap.uplinkMac)|$([int]$ap.uplinkPort)"] } else { $null })   # (lot 189)
                        satisfaction = $ap.satisfaction; radios = @($ap.radios); majDisponible = $ap.majDisponible
                    }
                    # (lot 207, « d'où vient la liaison à 100 Mb/s entre le mini switch 10.10.50.12 et SW5002 ? ») un appareil UniFi ne
                    # garde pas la place de « client » que le contrôleur lui donnait AVANT son adoption : le Flex .12, branché le temps
                    # de l'adopter sur le port 12 de SW5002 (100 Mb/s), y restait alors qu'il monte par le Flex .10 à 2,5 Gb/s. Sa
                    # place, c'est son lien montant (uplinkMac / uplinkPort) ; celle des tables d'un switch HP, elle, reste.
                    if ($rec.Contains('branchement') -and $rec.branchement -and [string]$rec.branchement.source -eq 'unifi' -and $ap.uplinkMac) { $rec.Remove('branchement') }
                    # ce que le contrôleur en dit : liaison lente, surchauffe, Wi-Fi,
                    # erreurs et coupures des ports (Unifi.ps1). Les bornes, que Phare
                    # ne surveille pas une à une, ont leurs alertes par ce chemin.
                    # (un appareil aux données inattendues ne doit pas coûter la lecture des autres)
                    try {
                        $gU = Get-AlertesUnifi -Appareil $ap -Prec $precUnifi[[string]$ap.mac] -Maintenant (Get-Date)
                        $precUnifi[[string]$ap.mac] = $gU.prec; $tauxUnifi[[string]$ap.mac] = $gU.taux
                        if (@($gU.alertes).Count) { $rec.alertesUnifi = @($gU.alertes) } elseif ($rec.Contains('alertesUnifi')) { $rec.Remove('alertesUnifi') }
                    } catch {}
                    # ports et description au format du SNMP : rien à changer dans l'interface
                    $portsU = @($ap.ports)
                    $libelleU = switch ([string]$ap.typeUnifi) { 'usw' { 'UniFi Switch' } 'uap' { 'UniFi AP' } default { 'UniFi Gateway' } }
                    $rec.snmp = [ordered]@{
                        atteignable = $connecte; source = 'unifi'; erreur = $null; sysName = [string]$ap.nom
                        sysDescr = "$libelleU $($ap.modele), $($ap.version)"; sysLocation = $null; uptimeSec = $ap.uptimeSec
                        nbPorts = $portsU.Count; portsActifs = @($portsU | Where-Object { $_.operUp }).Count; ports = $portsU
                    }
                    # switchs et passerelles ADOPTÉS sous surveillance (sauf choix contraire de
                    # l'exploitant) ; les bornes, nombreuses, non ; un appareil que le
                    # contrôleur n'a pas adopté (un vieux Flex Mini en attente) n'est pas
                    # une panne à signaler
                    if (-not $rec.surveilleManuel) { $rec.surveille = ([string]$ap.typeUnifi -ne 'uap' -and [bool]$ap.adopte) }
                    # le site : celui dont le sous-réseau contient l'adresse (ou son site principal)
                    $siteU = $null
                    foreach ($sx in @($inventaire.sites)) { if ($sx.cidr -and (Test-IpDansCidr -Ip $ipU -Cidr ([string]$sx.cidr))) { $siteU = $sx; break } }
                    if (-not $siteU) { foreach ($rk in $rattach.Keys) { if (Test-IpDansCidr -Ip $ipU -Cidr $rk) { $siteU = @($inventaire.sites | Where-Object { $_.cidr -eq $rattach[$rk] })[0]; if ($siteU -and -not $rattachAutres.ContainsKey([string]$rk)) { $rec.reseau = 'Wi-Fi' }; break } } }
                    if ($siteU) { $rec.cidr = [string]$siteU.cidr; $rec.siteCidr = [string]$siteU.cidr; $rec.site = [string]$siteU.nom }
                    $parMac[[string]$ap.mac] = $rec
                }
                # un appareil que le contrôleur ne présente plus (retiré, adresse
                # reprise) n'emporte pas ses alertes d'avant dans l'inventaire
                $vusU = @{}; $macsListees = @{}
                foreach ($ap in $lies) { if ($ap.ip) { $vusU[[string]$ap.ip] = $true } }
                foreach ($ap in $apps) { if ($ap.mac) { $macsListees[[string]$ap.mac] = $true } }
                foreach ($ipk in @($hotes.Keys)) {
                    $rk = $hotes[$ipk]
                    if ($vusU.ContainsKey([string]$ipk)) { continue }
                    if ($rk.Contains('alertesUnifi')) { $rk.Remove('alertesUnifi') }
                    if ($rk.Contains('unifi') -and $rk.Contains('prisesPostes')) { $rk.Remove('prisesPostes') }
                    # (10/11) Un appareil que le contrôleur ne LISTE plus du tout (oublié dans
                    # sa console, remplacé) ne peut pas rester « tenu par le contrôleur » :
                    # plus rien ne mettrait son état à jour, il resterait figé — vert ou
                    # rouge — pour toujours. Une heure sans le voir dans la liste, et sa
                    # fiche redevient ordinaire (relevé, surveillance), ou disparaît si le
                    # contrôleur était seul à la connaître.
                    if ([string]$rk.etatSource -eq 'unifi' -and $rk.mac -and $apps.Count -and -not $macsListees.ContainsKey([string]$rk.mac)) {
                        $vuK = if ($rk.Contains('unifi') -and $rk.unifi) { ConvertTo-DateLue $rk.unifi.vu } else { $null }
                        if (-not $vuK -or ((Get-Date) - $vuK).TotalMinutes -ge 60) { & $detacher $ipk ([string]$rk.mac) }
                    }
                }
                # sans sous-réseau connu (réseau d'administration à part), un appareil
                # prend le site de celui auquel il est relié
                for ($passe = 0; $passe -lt 3; $passe++) {
                    foreach ($ap in $apps) {
                        $rec = $parMac[[string]$ap.mac]
                        if (-not $rec -or $rec.siteCidr -or -not $ap.uplinkMac) { continue }
                        $parent = $parMac[[string]$ap.uplinkMac]
                        if ($parent -and $parent.siteCidr) { $rec.cidr = $parent.cidr; $rec.siteCidr = $parent.siteCidr; $rec.site = $parent.site }
                    }
                }
                # un appareil UniFi dans un réseau qu'aucun site ne couvre (05/11)
                try { foreach ($ap in $lies) { if ($ap.ip) { $rx = $parMac[[string]$ap.mac]; & $noterHorsSite ([string]$ap.ip) 'unifi-appareil' $(if ($rx) { [string]$rx.siteCidr } else { '' }) ([string]$ap.siteUnifi) ([string]$ap.nom) } } } catch {}
                # Les clients du contrôleur, toutes les dix minutes : sur quel port de
                # switch UniFi, ou sur quelle borne, est chaque machine de l'inventaire
                # (le 02/11 : 369 appareils filaires situés et 94 en Wi-Fi, quand les
                # tables des switchs HP n'en plaçaient que 119). Un client parti garde
                # sa dernière place connue, datée.
                if ($resUnifi.avecClients) {
                    $horlogeUnifi.clients = Get-Date
                    # une lecture des clients refusée ne doit pas coûter celle des appareils (lue par l'ouvrier, lot 186)
                    $clientsU = @($resUnifi.clients); $etatUnifi.erreurClients = $resUnifi.erreurClients
                    & $jalon 'UniFi : traitement des appareils'   # (lot 185)
                    $parMacApp = @{}
                    foreach ($ap in $apps) { $parMacApp[[string]$ap.mac] = $ap }
                    # combien d'appareils partagent chaque prise (un téléphone et son PC, un petit switch)
                    $surPrise = @{}
                    foreach ($c in $clientsU) { if ($c.filaire -and $c.swMac -and $c.swPort) { $kP = "$($c.swMac)|$($c.swPort)"; $surPrise[$kP] = 1 + [int]$surPrise[$kP] } }
                    $situes = 0
                    # (lot 204) un seul client par adresse (la passerelle VRRP et ses deux routeurs : Select-ClientsUnifiParIp)
                    $garderU = Select-ClientsUnifiParIp -Clients $clientsU -Hotes $hotes -ParMacApp $parMacApp
                    $iU = -1
                    foreach ($c in $clientsU) {
                        $iU++
                        if (-not $garderU.Contains($iU)) { continue }
                        $ipC = [string]$c.ip
                        if (-not $hotes.Contains($ipC)) { continue }
                        $rc = $hotes[$ipC]
                        if ($rc.Contains('unifi')) { continue }   # un appareil UniFi n'est le client de personne
                        if (-not $rc.mac) { $rc.mac = [string]$c.mac }
                        if ($c.fabricant) { $rc.fabricant = [string]$c.fabricant }
                        if ($c.filaire -and $c.swMac -and $parMacApp.ContainsKey([string]$c.swMac)) {
                            $sw = $parMacApp[[string]$c.swMac]
                            $pt = @(@($sw.ports) | Where-Object { [int]$_.index -eq [int]$c.swPort })
                            # (lot 103, Tigwen) Le contrôleur ne connaît pas un switch HP : il place tout ce qui est derrière lui sur le
                            # port qui y mène (« SW1507 p46 », 36 adresses). Quand le switch HP a lu la machine sur SA prise (1 adresse,
                            # il y a moins d'une heure), ce placement plus précis n'est pas écrasé — sans cette garde il faisait le yo-yo
                            # avec celui du contrôleur, réécrit à chaque lecture (Update-Branchements, Topologie.ps1).
                            $gardeHp = $false
                            if ($rc.Contains('branchement') -and $rc.branchement -and [string]$rc.branchement.source -ne 'unifi' -and -not $rc.branchement.cache) {
                                $vuH = $null; try { $vuH = [datetime]$rc.branchement.vu } catch {}
                                # (lot 204) à précision ÉGALE aussi : la place déjà retenue reste (Iris-suite : le switch HPE, port 8, et
                                # SW5102, port 6, une adresse chacun, se reprenaient le routeur toutes les quinze minutes)
                                if ($vuH -and ((Get-Date) - $vuH).TotalMinutes -lt 60 -and [int]$rc.branchement.partage -le [int]$surPrise["$($c.swMac)|$($c.swPort)"]) { $gardeHp = $true }
                            }
                            if (-not $gardeHp) {
                            $rc.branchement = [ordered]@{
                                switch = [string]$sw.nom; switchIp = [string]$sw.ip; port = [string]$c.swPort
                                alias = $(if ($pt.Count -and $pt[0].nom -and [string]$pt[0].nom -ne "Port $($c.swPort)") { [string]$pt[0].nom } else { '' })
                                partage = [int]$surPrise["$($c.swMac)|$($c.swPort)"]; vitesse = $(if ($pt.Count) { $pt[0].vitesse } else { $null })
                                vu = $maintenantU; cache = $false; source = 'unifi'
                            }
                            }
                            if ($rc.Contains('wifi')) { $rc.Remove('wifi') }
                            # (lot 183) son débit vu du switch UniFi (vue « Branchements » du plan d'un site)
                            if ($null -ne $c.kbpsBas -or $null -ne $c.kbpsHaut) { $rc.debit = [ordered]@{ bas = $c.kbpsBas; haut = $c.kbpsHaut; vu = $maintenantU } }
                            $situes++
                            # Un « switch » que seule la convention d'adressage (.231 à .237)
                            # désigne, et que le contrôleur voit SEUL sur sa prise : rien
                            # derrière lui, ce n'est pas un switch (02/11 : 10.10.1.235, carte
                            # HPE à SSH/HTTP/HTTPS — une console iLO —, seule sur le port 12 de
                            # SW0108 ; les vrais switchs HP derrière une prise UniFi y montrent
                            # 4 à 32 adresses). Il prend le type que disent ses ports, et la
                            # convention ne le reprend que si des appareils apparaissent derrière.
                            # (sauf matériel d'un fabricant de réseau : un switch Cisco qui route,
                            # ou dont les appareils sont sur un autre VLAN, ne montre que sa
                            # propre adresse — 10.10.16.232, Cisco SG300, déclassé à tort le 02/11)
                            $seul = $pt.Count -and [int]$pt[0].macs -le 1 -and -not (Test-FabricantReseau ([string]$c.fabricant))
                            if ($seul -and [string]$rc.roleReseau -in @('switch', 'maitre') -and [string]$rc.type -eq 'Equipement reseau' -and -not $rc.typeManuel -and
                                -not (Get-SysDescr (Get-Preuve $rc 'snmp')) -and -not $refServeurs.ContainsKey($ipC)) {
                                $rc.pasUnSwitch = [ordered]@{ switch = [string]$sw.nom; port = [string]$c.swPort; vu = $maintenantU }
                                $rc.Remove('roleReseau'); $rc.reseauPresume = $false; $rc.snmpPrefere = $false
                                $psR = @(); if ($rc.services) { try { $psR = @($rc.services | ForEach-Object { [int]$_.port }) } catch { $psR = @() } }
                                $rc.type = Resolve-TypeHote -TypePorts $(if ($psR.Count) { Get-TypeHote -Ports $psR } else { 'Hote (ports fermes)' }) -Nom ([string]$rc.nom) -OsParNom $osAD -Snmp $null -RoleReseau '' -Documente $null `
                                    -HorsZoneServeurs (& $horsZone $ipC) -Smb (Get-Preuve $rc 'smb') -Ubnt (Get-Preuve $rc 'ubnt') -Web (Get-Preuve $rc 'web') -Bannieres (Get-Preuve $rc 'bannieres') -Fabricant ([string]$rc.fabricant) -Mac ([string]$rc.mac)
                                & $ajouter ([pscustomobject]@{ date = $maintenantU; libelle = "$ipC n'est pas un switch : seul sur le port $($c.swPort) de $($sw.nom) (contrôleur UniFi) — reclassé « $($rc.type) »"; categorie = 'Machine'; cible = $ipC; de = $null; vers = 'info' })
                            }
                            elseif ($rc.Contains('pasUnSwitch') -and (($pt.Count -and [int]$pt[0].macs -gt 1) -or (Test-FabricantReseau ([string]$rc.fabricant)))) {
                                # démenti levé : la convention d'adressage le reprend au reclassement suivant
                                $rc.Remove('pasUnSwitch')
                                & $ajouter ([pscustomobject]@{ date = $maintenantU; libelle = "$ipC redevient un switch (convention d'adressage) : matériel $($rc.fabricant)"; categorie = 'Machine'; cible = $ipC; de = $null; vers = 'info' })
                            }
                        }
                        elseif (-not $c.filaire -and $c.apMac -and $parMacApp.ContainsKey([string]$c.apMac)) {
                            $bo = $parMacApp[[string]$c.apMac]
                            $rc.wifi = [ordered]@{
                                borne = [string]$bo.nom; borneIp = [string]$bo.ip
                                bande = $(switch ([string]$c.radio) { 'ng' { '2,4 GHz' } 'na' { '5 GHz' } '6e' { '6 GHz' } default { '' } })
                                signal = $c.signal; satisfaction = $c.satisfaction; reseau = [string]$c.reseau; vu = $maintenantU
                                # (lot 183) le nom du réseau Wi-Fi (SSID) et le débit, en kb/s (vue « Branchements » du plan d'un site)
                                ssid = [string]$c.ssid; bas = $c.kbpsBas; haut = $c.kbpsHaut
                            }
                            if ($rc.Contains('debit')) { $rc.Remove('debit') }
                            # une machine passée au Wi-Fi n'est plus sur la prise d'où elle venait
                            if ($rc.Contains('branchement') -and [string]$rc.branchement.source -eq 'unifi') { $rc.Remove('branchement') }
                            $situes++
                            # Aucun port ouvert, en Wi-Fi, une adresse MAC privée (tirée au
                            # hasard, comme le font téléphones et tablettes) ou un fabricant de
                            # téléphones : un appareil mobile, pas un « hôte » inconnu.
                            $sansPorts = [string]$rc.type -in @('Hote (ports fermes)', 'Hote') -and -not ($rc.services -and @($rc.services).Count)
                            if ($sansPorts -and ((Test-MacPrivee ([string]$c.mac)) -or (Test-FabricantMobile ([string]$c.fabricant)))) { $rc.mobile = $true }
                            elseif ($rc.Contains('mobile')) { $rc.Remove('mobile') }
                        }
                    }
                    $etatUnifi.clients = $clientsU.Count; $etatUnifi.clientsSitues = $situes; $etatUnifi.clientsLus = $maintenantU
                    # Les clients Wi-Fi de chaque borne et leur signal (05/11) : tous, même
                    # ceux que Phare ne connaît pas (leur nom d'hôte n'est pas gardé) — un
                    # poste « collé » à une borne lointaine se voit à son signal faible.
                    $wifiAp = @{}
                    foreach ($c in $clientsU) {
                        if ($c.filaire -or -not $c.apMac -or $null -eq $c.signal) { continue }
                        $ka = [string]$c.apMac
                        if (-not $wifiAp.ContainsKey($ka)) { $wifiAp[$ka] = @{ total = 0; faibles = 0; tresFaibles = 0; parBande = [ordered]@{}; liste = [System.Collections.Generic.List[object]]::new() } }
                        $wa = $wifiAp[$ka]; $wa.total++
                        $bd = switch ([string]$c.radio) { 'ng' { '2,4 GHz' } 'na' { '5 GHz' } '6e' { '6 GHz' } default { [string]$c.radio } }
                        $wa.parBande[$bd] = 1 + [int]$wa.parBande[$bd]
                        if ([int]$c.signal -lt -75) {
                            $wa.faibles++; if ([int]$c.signal -lt -80) { $wa.tresFaibles++ }
                            $rc = if ($hotes.Contains([string]$c.ip)) { $hotes[[string]$c.ip] } else { $null }
                            $wa.liste.Add([ordered]@{ ip = [string]$c.ip; nom = $(if ($rc -and $rc.nom) { ([string]$rc.nom -split '\.')[0] } else { '' }); fabricant = [string]$c.fabricant
                                    signal = [int]$c.signal; bande = $bd; satisfaction = $c.satisfaction })
                        }
                    }
                    foreach ($ap in $lies) {
                        if ([string]$ap.typeUnifi -ne 'uap' -or -not $parMac.ContainsKey([string]$ap.mac)) { continue }
                        $rb = $parMac[[string]$ap.mac]; $wa = $wifiAp[[string]$ap.mac]
                        if ($wa) {
                            $rb.wifiClients = [ordered]@{ total = $wa.total; faibles = $wa.faibles; tresFaibles = $wa.tresFaibles; parBande = $wa.parBande
                                pires = @($wa.liste | Sort-Object { [int]$_.signal } | Select-Object -First 8); vu = $maintenantU }
                        }
                        elseif ($rb.Contains('wifiClients')) { $rb.Remove('wifiClients') }
                    }
                    # les clients dont l'adresse n'est dans aucun site (05/11) : un réseau
                    # que Phare ignore — avec le site des bornes ou du switch où ils sont
                    try {
                        foreach ($c in $clientsU) {
                            if (-not $c.ip) { continue }
                            $ou = if (-not $c.filaire -and $c.apMac -and $parMac.ContainsKey([string]$c.apMac)) { $parMac[[string]$c.apMac] } elseif ($c.swMac -and $parMac.ContainsKey([string]$c.swMac)) { $parMac[[string]$c.swMac] } else { $null }
                            $apO = if ($c.apMac -and $parMacApp.ContainsKey([string]$c.apMac)) { $parMacApp[[string]$c.apMac] } elseif ($c.swMac -and $parMacApp.ContainsKey([string]$c.swMac)) { $parMacApp[[string]$c.swMac] } else { $null }
                            & $noterHorsSite ([string]$c.ip) $(if ($c.filaire) { 'unifi-filaire' } else { 'unifi-wifi' }) $(if ($ou) { [string]$ou.siteCidr } else { '' }) $(if ($apO) { [string]$apO.siteUnifi } else { '' }) '' $c
                        }
                    } catch {}
                }
                # Les ports des switchs UniFi au format des switchs HP (02/11, sa
                # demande : « remonter le PoE des ports, voir la conso ») : la fiche
                # (tableau des ports, PoE de chaque prise), la colonne « Santé des
                # ports », le PoE du switch et sa courbe, un point par quart d'heure.
                $sousU = @{}   # mac d'un switch -> index du port -> ce qui y est branché (borne, switch)
                foreach ($ap in $lies) {
                    if (-not $ap.uplinkMac -or -not $ap.uplinkPort) { continue }
                    $km = [string]$ap.uplinkMac
                    if (-not $sousU.ContainsKey($km)) { $sousU[$km] = @{} }
                    $sousU[$km][[string]$ap.uplinkPort] = @{ nom = [string]$ap.nom; ip = [string]$ap.ip; borne = ([string]$ap.typeUnifi -eq 'uap') }
                }
                $machPort = @{}   # ip d'un switch -> index du port -> machines que le contrôleur y place
                foreach ($rk in @($hotes.Values)) {
                    $b = $rk.branchement
                    if (-not $b -or [string]$b.source -ne 'unifi') { continue }
                    $ks = [string]$b.switchIp; $kp = [string]$b.port
                    if (-not $machPort.ContainsKey($ks)) { $machPort[$ks] = @{} }
                    if (-not $machPort[$ks].ContainsKey($kp)) { $machPort[$ks][$kp] = [System.Collections.Generic.List[object]]::new() }
                    $machPort[$ks][$kp].Add([ordered]@{ ip = [string]$rk.ip; nom = $(if ($rk.nom) { ([string]$rk.nom -split '\.')[0] } else { [string]$rk.ip }) })
                }
                # (lot 226, « où est branché l'autocom, même si tu ne peux pas le pinger ») mac d'un switch -> index du port ->
                # appareils FILAIRES qu'un administrateur a nommés dans le contrôleur et que Phare ne connaît pas (3 par port au plus)
                # (lot 227) les clients ne sont lus que toutes les dix minutes : entre deux lectures, la dernière liste sert (sans quoi
                # la relecture des ports de 11:30, sans clients, l'écrasait par une liste vide — l'autocom ne venait jamais)
                $horsPort = @{}
                if ($resUnifi.avecClients) {
                    try {
                        foreach ($c in $clientsU) {
                            if (-not $c.filaire -or -not $c.alias -or -not $c.swMac -or -not $c.swPort -or ($c.ip -and $hotes.Contains([string]$c.ip) -and -not $autocoms.Contains([string]$c.ip))) { continue }   # (lot 264) sauf l'autocom
                            $km = [string]$c.swMac; $kp = [string]$c.swPort
                            if (-not $horsPort.ContainsKey($km)) { $horsPort[$km] = @{} }
                            if (-not $horsPort[$km].ContainsKey($kp)) { $horsPort[$km][$kp] = [System.Collections.Generic.List[object]]::new() }
                            if ($horsPort[$km][$kp].Count -lt 3) { $horsPort[$km][$kp].Add([ordered]@{ nom = [string]$c.alias; ip = [string]$c.ip; mac = [string]$c.mac; fabricant = [string]$c.fabricant; vlan = $c.vlan }) }
                        }
                        $horlogeUnifi.horsPort = $horsPort
                    } catch {}
                }
                elseif ($horlogeUnifi.horsPort) { $horsPort = $horlogeUnifi.horsPort }
                $branchesParSwitch = @{}
                try { $branchesParSwitch = & $branchesDesSwitchs } catch {}
                foreach ($ap in $lies) {
                    if ([string]$ap.typeUnifi -ne 'usw' -or -not $ap.ip -or -not $hotes.Contains([string]$ap.ip)) { continue }
                    $rs = $hotes[[string]$ap.ip]
                    # (un switch aux données inattendues ne doit pas coûter la lecture du contrôleur)
                    try {
                    $pu = ConvertTo-PortsUnifi -Appareil $ap -Taux $tauxUnifi[[string]$ap.mac] -Voisins $sousU[[string]$ap.mac] -Machines $machPort[[string]$ap.ip] -Hors $horsPort[[string]$ap.mac]
                    # La prise d'un simple poste qui bagotte n'est plus une alerte (05/11).
                    # (le tri ne doit pas coûter les ports du switch : en cas d'ennui, rien n'est écarté)
                    try {
                        $triU = Split-AlertesPrises -Alertes $(if ($rs.Contains('alertesUnifi')) { $rs.alertesUnifi } else { @() }) -Ports $pu.sante -Branches $branchesParSwitch[[string]$ap.ip]
                        if (@($triU.alertes).Count) { $rs.alertesUnifi = @($triU.alertes) } elseif ($rs.Contains('alertesUnifi')) { $rs.Remove('alertesUnifi') }
                        if (@($triU.postes).Count) { $rs.prisesPostes = @($triU.postes) } elseif ($rs.Contains('prisesPostes')) { $rs.Remove('prisesPostes') }
                        & $marquerPrisesPostes ([string]$ap.ip) $pu.sante $branchesParSwitch[[string]$ap.ip]
                    } catch {}
                    # (lot 260, « j'ai débranché SW0110 : le lien rose vers le serveur ESXi, il me l'a enlevé, pourquoi ? ») un switch que
                    # le contrôleur a perdu : il rend ses ports vides. La dernière lecture faite de son vivant reste — ses prises, ce qui
                    # y est branché —, pour que le plan dise ce qui est derrière lui, jusqu'à son retour.
                    if ([string]$ap.etat -in @('deconnecte', 'battement-perdu', 'isole') -and $Partage.Switchs.ContainsKey([string]$ap.ip)) { continue }
                    try { & $lienRouteur ([string]$ap.ip) $pu.sante $pu.resume } catch {}   # (lot 191)
                    $rs.portsResume = $pu.resume
                    $portsUnifiLus[[string]$ap.ip] = @($pu.sante)   # (lot 270)
                    if ($pu.poe) { $rs.poe = $pu.poe } elseif ($rs.Contains('poe')) { $rs.Remove('poe') }
                    $Partage.Switchs[[string]$ap.ip] = ([ordered]@{ ip = [string]$ap.ip; resume = $pu.resume; poe = $pu.poe; materiel = $null; voisins = @(); vlans = @($ap.vlans | Where-Object { $_ }); ports = @($pu.sante) } | ConvertTo-Json -Depth 6 -Compress)
                    $ph = $precUnifi[[string]$ap.mac]
                    if ($ph -and (-not $ph.histo -or ((Get-Date) - [datetime]$ph.histo).TotalMinutes -ge 15)) {
                        $ph.histo = Get-Date
                        # (lot 142) + mémoire, processeur, ports actifs, uptime, température, clients (Unifi.ps1)
                        $hv = Get-HistoSwitchUnifi -Appareil $ap -Ports $pu
                        if ($hv.Count) { $null = Add-PointColonnes -Dossier $dossierHisto -Ip ([string]$ap.ip) -Valeurs $hv -Maintenant (Get-Date) }
                    }
                    } catch {}
                }
                # (lot 146, « historique Wi-Fi par borne : clients, satisfaction ») chaque borne adoptée qui répond, tous les
                # quarts d'heure : clients, satisfaction, occupation des canaux et clients par bande, mémoire, processeur
                foreach ($ap in $lies) {
                    if ([string]$ap.typeUnifi -ne 'uap' -or -not $ap.ip -or -not $hotes.Contains([string]$ap.ip)) { continue }
                    try {
                        $cleB = [string]$ap.mac
                        if ($histoBornes.ContainsKey($cleB) -and ((Get-Date) - [datetime]$histoBornes[$cleB]).TotalMinutes -lt 15) { continue }
                        $histoBornes[$cleB] = Get-Date
                        $hvB = Get-HistoBorneUnifi -Appareil $ap
                        if ($hvB.Count) { $null = Add-PointColonnes -Dossier $dossierHisto -Ip ([string]$ap.ip) -Valeurs $hvB -Maintenant (Get-Date) }
                    } catch {}
                }
                $etatUnifi.ok = $true; $etatUnifi.erreur = $null; $etatUnifi.lu = $maintenantU
                $etatUnifi.appareils = $apps.Count
                $etatUnifi.switchs = @($apps | Where-Object { $_.typeUnifi -eq 'usw' }).Count
                $etatUnifi.bornes = @($apps | Where-Object { $_.typeUnifi -eq 'uap' }).Count
                $etatUnifi.passerelles = @($apps | Where-Object { $_.typeUnifi -notin 'usw', 'uap' }).Count
                # en ligne = même règle que l'état des machines ci-dessus (une mise à
                # jour ou un provisionnement n'est pas une panne) ; adoptés seulement,
                # comme le tableau de bord du contrôleur
                $adoptes = @($apps | Where-Object { $_.adopte })
                # (12/11) « déconnectés » = hors ligne, la règle des tuiles de l'accueil (la
                # page disait « 2 hors ligne » en haut et « 3 déconnectés » plus bas). Le
                # troisième était un appareil ADOPTÉ en erreur d'adoption (USW Flex Mini de
                # DITEP-MLM, 10.10.2.29) : il passe le trafic, mais le contrôleur ne le
                # gère plus — ni en ligne ni en panne, il est dit « à régler ».
                $etatUnifi.deconnectes = @($adoptes | Where-Object { $_.etat -in @('deconnecte', 'battement-perdu', 'isole') }).Count
                $etatUnifi.aRegler = @($adoptes | Where-Object { $_.etat -in @('erreur-adoption', 'adoption-echouee') } | ForEach-Object {
                        $ipR = [string]$_.ip
                        [ordered]@{ nom = [string]$_.nom; ip = $ipR; etat = [string]$_.etat; typeUnifi = [string]$_.typeUnifi
                            site = $(if ($ipR -and $hotes.Contains($ipR)) { [string]$hotes[$ipR].site } else { [string]$_.siteUnifi }) }
                    })
                $bornesU = @($adoptes | Where-Object { $_.typeUnifi -eq 'uap' }); $switchsU = @($adoptes | Where-Object { $_.typeUnifi -eq 'usw' })
                $etatUnifi.bornesTotal = $bornesU.Count
                $etatUnifi.bornesEnLigne = @($bornesU | Where-Object { $_.etat -notin @('deconnecte', 'battement-perdu', 'isole') }).Count
                $etatUnifi.switchsTotal = $switchsU.Count
                $etatUnifi.switchsEnLigne = @($switchsU | Where-Object { $_.etat -notin @('deconnecte', 'battement-perdu', 'isole') }).Count
                $etatUnifi.clientsWifi = [int](@($bornesU | ForEach-Object { [int]$_.clients }) | Measure-Object -Sum).Sum
                # (lot 277) comme la salve de ping : écrit sur disque si un appareil a changé d'état, sinon au plus toutes les 5 minutes
                # (la lecture repasse toutes les 2 minutes) ; publié pour la page dans tous les cas
                if ($etatChangeU -or ((Get-Date) - $ecritureHotes.le).TotalMinutes -ge 5) { & $sauverHotes } else { & $publierMachines }
            }
            catch {
                $msgU = "Contrôleur UniFi : $($_.Exception.Message)"
                if ($etatUnifi.erreur -ne $msgU) { & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = $msgU; categorie = 'Phare'; de = $null; vers = 'info' }) }
                $etatUnifi.ok = $false; $etatUnifi.erreur = $msgU
            }
        }
        # identification par protocoles pendant les relevés (Sondes.ps1) : active
        # sauf `decouverte.identification = false` dans config.json
        $script:IdentificationActive = $true
        try { if (($Config.decouverte.PSObject.Properties.Name -contains 'identification') -and $Config.decouverte.identification -eq $false) { $script:IdentificationActive = $false } } catch {}
        $filePlan = [System.Collections.Generic.Queue[string]]::new()
        $prochainScanAuto = (Get-Date).AddSeconds(10)
        # Pause de la découverte : balayer le parc sollicite le réseau et les
        # pare-feu. On doit pouvoir l'arrêter d'un clic pendant une intervention,
        # sans arrêter Phare — la surveillance par ping, les métriques et les
        # alertes continuent. L'état survit à un redémarrage : une pause oubliée
        # qui se lèverait toute seule serait une mauvaise surprise.
        $cheminPause = Join-Path $dossierDonnees 'pause.json'
        $pauseDecouverte = $false
        if ([IO.File]::Exists($cheminPause)) {
            try { $pauseDecouverte = [bool](([IO.File]::ReadAllText($cheminPause) | ConvertFrom-Json).decouverte) } catch {}
        }
        $sauverPause = {
            try { [IO.File]::WriteAllText($cheminPause, (@{ decouverte = $pauseDecouverte } | ConvertTo-Json -Compress)) } catch {}
        }
        # Un tour de relevé couvre ~100 sous-réseaux : une ligne de journal par
        # sous-réseau chasserait les incidents de la liste en quelques minutes.
        # On ne retient qu'un résumé par tour ; les relevés manuels, eux, restent
        # détaillés puisqu'on vient de les demander.
        $scanAuto = $false
        $tourReseaux = 0; $tourHotes = 0; $tourDebut = $null

        # Chronométrage du tour (06/11, « encore des délais entre le clic et la
        # prise en compte ») : une commande attend la fin du tour en cours. Chaque
        # étape de plus de 150 ms est notée ; /api/sante montre le dernier tour et
        # le plus long des dix dernières minutes, et ce qu'a attendu la dernière
        # commande. Mesuré avant : 1 à 8 s par tour, dont 4 à 7 s de ping.
        $jalon = {
            param($nomEtape)
            $tJ = $chronoTour.ElapsedMilliseconds; $dJ = $tJ - $jalonTour.prec; $jalonTour.prec = $tJ
            if ($dJ -ge 150) { $etapesTour.Add([ordered]@{ etape = [string]$nomEtape; ms = [int]$dJ }) }
        }
        $noterCommande = {
            param($c)
            $msC = [int](([DateTime]::UtcNow.Ticks - [long]$c.recuTicks) / 10000)
            $nC = [ordered]@{ type = [string]$c.type; ms = $msC; le = (Get-Date).ToString('o') }
            $Partage.DerniereCommande = $nC
            $lente = $Partage.CommandeLente
            if (-not $lente -or $msC -ge [int]$lente.ms -or ((Get-Date) - [datetime]$lente.le).TotalMinutes -ge 10) { $Partage.CommandeLente = $nC }
        }
        # (lot 185) UN POINT DE PASSAGE après chaque étape du tour : les commandes arrivées pendant l'étape sont traitées, et
        # l'état republié aussitôt ($publierEtat, le bloc de publication du tour) — au lieu d'attendre la fin du tour (5 à 25 s).
        # Pas de republication pendant que les contrôles et les alertes se reconstruisent ($etatPartiel) : la commande y est
        # traitée, et la publication de fin de tour, quelques secondes plus loin, la montre. Exécuté dans la portée du tour
        # (« . $pointCommandes »). Mesuré par /api/sante (commande, commandeLente) et par la page (/api/cmd-faite).
        $seqTraitee = [long]0; $publierEtat = $null; $etatPartiel = $false
        # (lot 186) les contrôles tels que publiés : l'instantané COMPLET du dernier tour (ils se reconstruisent pièce à pièce
        # pendant le tour) — une republication à tout moment reste juste, plus de « fenêtre » sans republication
        $controlesPublies = @()
        $pointCommandes = {
            if ($Partage.Commandes.Count -gt 0) {
                . $traiterCommandes
                if ($nbCommandes -gt 0 -and $publierEtat -and -not $etatPartiel) { . $publierEtat }
            }
        }

        # (lot 178, « dans les réglages, voir les scripts que tu fais tourner et la crontab, avec la dernière fois exécutée et
        # tout ») LES TÂCHES PLANIFIÉES (Taches.ps1). Les travaux de fond de Phare sont suivis par un OBSERVATEUR en fin de tour
        # ($suivreTaches) : quand la variable « …EnVol » d'un travail se remplit, il démarre ; quand elle se vide, il a fini
        # (« Stopped » = arrêté au délai dépassé) ; son erreur se lit là où le travail la range. Les travaux faits dans le tour
        # même (relevé, annuaire, UniFi, conservation) se marquent à la main ($tacheDebut / $tacheFin). Un registre gardé dans
        # donnees/taches-phare.json : la dernière exécution survit à un redémarrage.
        # (lot 179) LA CONFORMITÉ WI-FI des sites UniFi (WifiConformite.ps1) : le contrôleur lu chaque matin à 06:30 (après la
        # nuit de Channel AI) par un ouvrier de fond, en lecture seule, secrets retirés ; la lecture gardée dans
        # donnees/wifi-lecture.json, pour recalculer aussitôt quand le site modèle change (donnees/wifi-modele.json).
        $cheminWifiLecture = Join-Path $dossierDonnees 'wifi-lecture.json'
        $wifiLecture = $null; try { if ([IO.File]::Exists($cheminWifiLecture)) { $wifiLecture = [IO.File]::ReadAllText($cheminWifiLecture) | ConvertFrom-Json -Depth 40 -DateKind String } } catch {}
        $wifiActif = [bool]$unifiActif -or ($Demo -and $env:PHARE_WIFI_ESSAI -eq '1')
        $wifiModele = [string]$Partage.WifiModele; $wifiSuivis = [string]$Partage.WifiSuivis; $wifiAttendus = [string]$Partage.WifiAttendus; $wifiNumCalcul = 0; $wifiEnVol = $null; $wifiErreur = ''; $wifiConf = $null; $wifiResume = $null; $wifiARefaire = [bool]$wifiLecture
        $wifiProchain = (Get-Date).Date.AddHours(6).AddMinutes(30); if ($wifiProchain -le (Get-Date)) { $wifiProchain = $wifiProchain.AddDays(1) }
        $wifiLuLe = if ($wifiLecture) { ConvertTo-DateTache $wifiLecture.lu } else { $null }
        if (-not $wifiLuLe -or ((Get-Date) - $wifiLuLe).TotalHours -ge 24) { $wifiProchain = (Get-Date).AddMinutes(5) }   # rien de frais : dans cinq minutes
        # (lot 254) une lecture gardée d'avant le seuil de signal des bornes : refaite sans attendre le lendemain matin
        elseif (-not @($wifiLecture.sites | ForEach-Object { $_.bornes } | ForEach-Object { $_.radios } | Where-Object { $_ -and $_.PSObject.Properties['rssi'] }).Count) { $wifiProchain = (Get-Date).AddMinutes(2) }

        $cheminTachesPhare = Join-Path $dossierDonnees 'taches-phare.json'
        $registreTaches = @{}; try { $registreTaches = Read-RegistreTaches -Chemin $cheminTachesPhare } catch {}
        $etatTaches = @{ aSauver = $false; sauveA = [datetime]::MinValue; demarreLe = (Get-Date).ToString('o'); hote = $null; hoteLuA = [datetime]::MinValue; objets = @{} }
        $defsTaches = @(
            [ordered]@{ id = 'releve'; nom = 'Relevé réseau planifié'; quoi = 'Balaye les sous-réseaux des sites : qui répond, ports ouverts, noms, fabricants'; quand = $(if ([int]$planif.toutesLesMinutes % 60) { "toutes les $([int]$planif.toutesLesMinutes) min" } else { "toutes les $([int]$planif.toutesLesMinutes / 60) h" })
                prochaine = 'prochainScanAuto'; actif = { [bool]$planif.actif -and -not $pauseDecouverte }; pourquoi = { if ($pauseDecouverte) { 'découverte en pause (bouton du menu)' } else { 'désactivé (decouverte.planification)' } } }
            [ordered]@{ id = 'surveillance'; nom = 'Surveillance (ping)'; quoi = 'Les machines surveillées, double contrôle : l''alerte part si l''une ne répond plus'; quand = "toutes les $([int]$sSurv.cadenceSec) s"
                prochaineCalc = { $dernierMonitor.AddSeconds([int]$sSurv.cadenceSec) }; actif = { $true } }   # (marqué à la main : il part après l'observateur, et revient avant lui)
            # (lot 288) marqué à la main, comme la surveillance
            [ordered]@{ id = 'parc'; nom = 'Ping du parc'; quoi = 'Ce que la surveillance ne pingue pas (machines non surveillées, appareils UniFi) : courbes de temps de réponse et de pertes, sans alerte'; quand = 'chaque machine toutes les minutes environ'
                prochaineCalc = { $dernierParc.AddSeconds(30) }; actif = { -not $Demo }; pourquoi = { 'pas sur le parc de démonstration' } }
            [ordered]@{ id = 'metriques'; nom = 'Mesures des serveurs'; quoi = 'Processeur, mémoire, disques, services : agents NSClient++ et WMI'; quand = "chaque serveur toutes les $([math]::Round([int]$sMet.cadenceSec / 60)) min"
                var = 'mesuresEnVol'; liste = $true; actif = { [bool]$sMet.actif }; pourquoi = { 'désactivé (metriques.actif)' } }
            [ordered]@{ id = 'unifi'; nom = 'Contrôleur UniFi'; quoi = 'Switchs, bornes, clients Wi-Fi et branchements'; quand = $(if ($unifiCadence % 60) { "toutes les $unifiCadence s" } else { "toutes les $($unifiCadence / 60) min" })
                prochaineCalc = { $derniereUnifi.AddSeconds([int]$unifiCadence) }; actif = { [bool]$unifiActif }; pourquoi = { 'non réglé (unifi dans config.json)' }
                # (lot 277) certificat du contrôleur refusé : de quoi l'accepter d'ici
                actions = { if ($certUnifiRefuse) { @([ordered]@{ libelle = 'Accepter le nouveau certificat du contrôleur'; commande = [ordered]@{ type = 'unifi-certificat' }
                                note = "Seulement si le contrôleur UniFi vient d’être mis à jour ou réinstallé : son nouveau certificat sera retenu à la lecture suivante." }) } else { @() } } }
            [ordered]@{ id = 'annuaire'; nom = 'Annuaire (LDAPS)'; quoi = 'Sites, sous-réseaux et ordinateurs de l''annuaire'; quand = 'toutes les 30 min'
                prochaineCalc = { $dernierInv.AddSeconds((& $cad 'phare:annuaire')) }; actif = { $true } }
            [ordered]@{ id = 'glpi'; nom = 'Inventaire GLPI'; quoi = 'Postes, logiciels, chiffrement, utilisateur'; quand = 'toutes les 3 h (30 min après une erreur)'
                var = 'glpiInvEnVol'; prochaine = 'glpiInvProchain'; erreur = { $etatGlpi.erreur }; message = { "$([int]$etatGlpi.ordinateurs) ordinateurs, $([int]$etatGlpi.rapproches) rapprochés" }; actif = { [bool]$glpiInventaire }; pourquoi = { 'non réglé (Réglages › GLPI)' } }
            [ordered]@{ id = 'topologie'; nom = 'Switchs (SNMP)'; quoi = 'Ports, voisins, VLAN et branchements de chaque switch'; quand = 'chaque switch toutes les 15 min'; var = 'topoEnVol'; liste = $true; actif = { $true } }
            [ordered]@{ id = 'imprimantes'; nom = 'Imprimantes (consommables)'; quoi = 'Niveaux d''encre et de toner, compteurs'; quand = "chaque imprimante toutes les $imprCadenceMin min"; var = 'imprEnVol'; liste = $true; actif = { $true } }
            [ordered]@{ id = 'certificats'; nom = 'Certificats'; quoi = 'Dates d''expiration des certificats des sites web suivis'; quand = 'toutes les 6 h'; var = 'certEnVol'; liste = $true
                prochaineCalc = { $dernierCertifs.AddSeconds((& $cad 'phare:certificats')) }; actif = { -not $Demo } }
            [ordered]@{ id = 'services'; nom = 'Services en ligne'; quoi = 'Pages de statut de Microsoft 365 et des autres services suivis'; quand = 'toutes les 5 min'; var = 'servicesEnVol'; prochaine = 'prochainServices'; actif = { -not $Demo } }
            [ordered]@{ id = 'veille'; nom = 'Veille CERT-FR'; quoi = 'Avis et alertes du CERT-FR, failles exploitées (CISA), rapprochés du parc'; quand = 'toutes les heures'; var = 'veilleEnVol'; prochaine = 'veilleProchain'
                erreur = { $etatSecurite.veille.erreur }; actif = { [bool]$veilleActive } }
            [ordered]@{ id = 'fins'; nom = 'Fins de support (endoflife.date)'; quoi = 'Dates de fin de support des logiciels des conteneurs'; quand = 'chaque jour'; var = 'finsEnVol'; prochaine = 'finsProchain'; actif = { [bool]$veilleActive } }
            [ordered]@{ id = 'infra'; nom = 'Versions de l''infrastructure'; quoi = 'iLO, ESXi, vCenter, FortiGate : versions et failles'; quand = 'chaque jour'; var = 'infraEnVol'; prochaine = 'infraProchain'; actif = { [bool]$veilleActive } }
            [ordered]@{ id = 'smb1'; nom = 'Test SMBv1'; quoi = 'Machines qui acceptent encore SMBv1'; quand = 'chaque jour'; var = 'smb1EnVol'; prochaine = 'smb1Prochain'; actif = { [bool]$veilleActive } }
            [ordered]@{ id = 'snmpdef'; nom = 'Communautés SNMP par défaut'; quoi = '« public » et « private » encore acceptées (lecture seule, sans les onduleurs)'; quand = 'chaque semaine'; var = 'snmpDefEnVol'; prochaine = 'snmpDefProchain'
                debutMsg = { param($c) "$([int]$c.n) équipements testés" }; actif = { [bool]$veilleActive } }
            [ordered]@{ id = 'snmpv3'; nom = 'Inventaire SNMPv3'; quoi = 'Qui parle déjà SNMPv3 (découverte sans secret, sans les onduleurs)'; quand = 'chaque jour'; var = 'snmpV3EnVol'; prochaine = 'snmpV3Prochain'; actif = { [bool]$veilleActive } }   # (lot 199)
            [ordered]@{ id = 'nscp'; nom = 'Versions de NSClient++ (GitHub)'; quoi = 'Dernière version publiée de l''agent, et versions de sécurité'; quand = 'chaque jour'; var = 'nscpEnVol'; prochaine = 'nscpProchain'; actif = { [bool]$veilleActive } }
            [ordered]@{ id = 'empjs'; nom = 'Fichiers JavaScript (jsDelivr)'; quoi = 'Reconnaît les bibliothèques des conteneurs d''après l''empreinte de leurs fichiers'; quand = 'toutes les 10 min tant qu''il en reste'; var = 'empJsEnVol'; prochaine = 'empJsProchain'
                erreur = { $empJsErreur }; actif = { [bool]$bibActive -and [bool]$bibLues }; pourquoi = { 'en attente du lecteur du serveur' } }
            [ordered]@{ id = 'osv'; nom = 'Failles des bibliothèques (OSV.dev)'; quoi = 'Failles connues des bibliothèques des conteneurs'; quand = 'chaque jour, et pour tout paquet nouveau'; var = 'osvEnVol'; prochaine = 'osvProchain'
                erreur = { $osvErreur }; message = { if ($bibResume) { "$([int]$bibResume.nf) bibliothèques avec faille sur $([int]$bibResume.n)" } else { '' } }; actif = { [bool]$bibActive -and [bool]$bibLues }; pourquoi = { 'en attente du lecteur du serveur' } }
            [ordered]@{ id = 'wifi'; nom = 'Conformité Wi-Fi (UniFi)'; quoi = 'Réseaux Wi-Fi, réglages et largeur des bornes de chaque site, comparés au site modèle'; quand = 'chaque jour à 06:30'
                var = 'wifiEnVol'; prochaine = 'wifiProchain'; erreur = { $wifiErreur }; message = { if ($wifiConf) { "$([int]$wifiConf.resume.sitesEcarts) sites (sur $([int]$wifiConf.resume.sitesAvecBornes) avec bornes) s'écartent du modèle$(if (@($wifiConf.suivis).Count) { ' pour ' + ((@($wifiConf.suivis) | ForEach-Object { "« $_ »" }) -join ', ') + ' et les réglages du site' })" } else { '' } }
                actif = { [bool]$wifiActif }; pourquoi = { 'non réglé (unifi dans config.json)' } }
            [ordered]@{ id = 'stockage'; nom = 'Conservation des données'; quoi = 'Place occupée par Phare et par son disque ; cache de la carte sous son plafond'; quand = 'toutes les 10 min'; prochaine = 'stockageProchain'; actif = { $true } }
        )
        $tacheDebut = { param($id) $e = $registreTaches[$id]; if (-not $e) { $e = New-EtatTache; $registreTaches[$id] = $e }; $e.enCours = $true; $e.debut = (Get-Date).ToString('o'); $e.echeance = '' }
        $tacheFin = {
            param($id, $erreur = '', $message = '')
            $e = $registreTaches[$id]
            if ($e -and $e.enCours) { Complete-EtatTache -Etat $e -Erreur ([string]$erreur) -Message ([string]$message); $etatTaches.aSauver = $true }
        }
        $suivreTaches = {
            $mT = Get-Date
            foreach ($d in $defsTaches) {
                $e = $registreTaches[$d.id]; if (-not $e) { $e = New-EtatTache; $registreTaches[$d.id] = $e }
                if ($d.Contains('var')) {
                    $cur = Get-Variable -Name $d.var -ValueOnly -ErrorAction SilentlyContinue
                    $enVol = if ($d.Contains('liste')) { [bool]($null -ne $cur -and $cur.Count -gt 0) } else { $null -ne $cur }
                    $prec = $etatTaches.objets[$d.id]
                    $finir = {
                        param($p)
                        $err = ''; $st = ''
                        if ($p -is [hashtable] -and $p.ps) { try { $st = [string]$p.ps.InvocationStateInfo.State } catch {} }
                        if ($st -eq 'Stopped') { $err = 'arrêté : délai dépassé' }
                        elseif ($st -eq 'Failed') { $err = 'échec du travail' }
                        else { if ($st -eq 'Completed') { $e.echeance = '' }; if ($d.Contains('erreur')) { try { $err = [string](& $d.erreur) } catch {} } }
                        $msg = ''; if ($d.Contains('message')) { try { $msg = [string](& $d.message) } catch {} }; if (-not $msg) { $msg = [string]$e.messageDebut }
                        Complete-EtatTache -Etat $e -Fin $mT -Erreur $err -Message $msg
                        $etatTaches.aSauver = $true
                    }
                    if ($enVol -and $null -ne $prec -and -not $d.Contains('liste') -and -not [object]::ReferenceEquals($prec, $cur)) { & $finir $prec; $prec = $null }
                    if ($enVol -and $null -eq $prec) {
                        $etatTaches.objets[$d.id] = $(if ($d.Contains('liste')) { $true } else { $cur })
                        $e.enCours = $true
                        $e.debut = $(if ($cur -is [hashtable] -and $cur.ContainsKey('debut') -and $cur.debut) { ([datetime]$cur.debut).ToString('o') } else { $mT.ToString('o') })
                        $e.echeance = $(if ($cur -is [hashtable] -and $cur.ContainsKey('echeance') -and $cur.echeance) { ([datetime]$cur.echeance).ToString('o') } else { '' })
                        $e.messageDebut = $(if ($d.Contains('debutMsg')) { try { [string](& $d.debutMsg $cur) } catch { '' } } else { '' })
                    }
                    elseif (-not $enVol -and $null -ne $prec) { $etatTaches.objets.Remove($d.id); & $finir $prec }
                }
                $pv = $null
                if ($d.Contains('prochaine')) { $pv = Get-Variable -Name $d.prochaine -ValueOnly -ErrorAction SilentlyContinue }
                elseif ($d.Contains('prochaineCalc')) { try { $pv = & $d.prochaineCalc } catch {} }
                $e.prochaine = $(if ($pv -is [datetime] -and $pv.Year -gt 2000) { $pv.ToString('o') } else { '' })
            }
        }

        # (ADRIA, 09/12) LES FRÉQUENCES réglées dans Réglages › Tâches planifiées (Cadences.ps1) — « passer le check de
        # conteneur à toutes les 3 minutes au lieu de 15 s ». Les valeurs d'origine (config.json, sinon celles du code) sont
        # gardées ici ; donnees/cadences.json ($Partage.Cadences, posé par le serveur web) les remplace, relu à chaud. Une
        # fréquence raccourcie avance aussitôt la prochaine échéance ; allongée, elle vaut dès le passage suivant.
        $cadDefaut = @{
            'phare:releve' = [int]([double]$planif.toutesLesMinutes * 60); 'phare:surveillance' = [int]$sSurv.cadenceSec; 'phare:metriques' = [int]$sMet.cadenceSec
            'phare:unifi' = [int]$unifiCadence; 'phare:imprimantes' = [int]([double]$imprCadenceMin * 60)
        }
        foreach ($dC in $script:CADENCES_DEFS) { if (-not $cadDefaut.ContainsKey($dC.id) -and $dC.Contains('defaut')) { $cadDefaut[$dC.id] = [int]$dC.defaut } }
        $cadDem = @{}; $cadencesTexte = $null
        $cad = { param($id) if ($cadDem.ContainsKey($id)) { [int]$cadDem[$id] } else { [int]$cadDefaut[$id] } }
        $appliquerCadences = {
            $cadDem = ConvertFrom-CadencesTexte ([string]$Partage.Cadences)
            $mC = Get-Date
            $sSurv | Add-Member -NotePropertyName cadenceSec -NotePropertyValue (& $cad 'phare:surveillance') -Force
            $sMet | Add-Member -NotePropertyName cadenceSec -NotePropertyValue (& $cad 'phare:metriques') -Force
            $planif | Add-Member -NotePropertyName toutesLesMinutes -NotePropertyValue ((& $cad 'phare:releve') / 60) -Force
            $unifiCadence = & $cad 'phare:unifi'
            $imprCadenceMin = (& $cad 'phare:imprimantes') / 60
            # une fréquence raccourcie : la prochaine échéance n'attend pas plus que la nouvelle fréquence
            $plafond = { param($quand, $id) $lim = $mC.AddSeconds((& $cad $id)); if ($quand -is [datetime] -and $quand -gt $lim) { $lim } else { $quand } }
            $prochainScanAuto = & $plafond $prochainScanAuto 'phare:releve'
            $prochainServices = & $plafond $prochainServices 'phare:services'
            $veilleProchain = & $plafond $veilleProchain 'phare:veille'
            $glpiInvProchain = & $plafond $glpiInvProchain 'phare:glpi'
            $stockageProchain = & $plafond $stockageProchain 'phare:stockage'
            foreach ($k in @($topoProchain.Keys)) { $topoProchain[$k] = & $plafond $topoProchain[$k] 'phare:topologie' }
            foreach ($k in @($imprProchain.Keys)) { $imprProchain[$k] = & $plafond $imprProchain[$k] 'phare:imprimantes' }
            # ce que dit la page
            foreach ($dT in $defsTaches) {
                $txt = Format-Cadence (& $cad ('phare:' + $dT.id))
                switch ($dT.id) {
                    { $_ -in @('releve', 'surveillance', 'unifi', 'annuaire', 'certificats', 'services', 'veille', 'stockage') } { $dT.quand = $txt }
                    'metriques' { $dT.quand = 'chaque serveur ' + $txt }
                    'topologie' { $dT.quand = 'chaque switch ' + $txt }
                    'imprimantes' { $dT.quand = 'chaque imprimante ' + $txt }
                    'glpi' { $dT.quand = $txt + ' (30 min après une erreur)' }
                }
            }
            $cadencesTexte = [string]$Partage.Cadences
        }
        . $appliquerCadences

        while (-not $Partage.Arret) {
            $maintenant = Get-Date
            # un tour qui démarre pendant que le ping de surveillance vole (une commande,
            # un trap) le dérange : ses temps de réponse ne compteront pas (10/11)
            if ($pingEnVol -and -not $pingEnVol.async.IsCompleted) { $pingEnVol.derange = $true }
            $chronoTour = [Diagnostics.Stopwatch]::StartNew(); $jalonTour = @{ prec = 0 }; $etatPartiel = $false
            $etapesTour = [System.Collections.Generic.List[object]]::new()
            try {
                # commandes reçues de l'interface (lancer / arrêter un relevé)
                # (lot 145, « parfois il y a toujours un délai entre l'appui sur un bouton et la prise en compte » — mesuré :
                # 3,5 s d'attente pour des horaires, des tours de 1,7 à 8,5 s dont 7 s de relevé) Le traitement est un BLOC,
                # exécuté dans la portée du tour (« . $traiterCommandes ») : au début du tour, et de nouveau APRÈS LE RELEVÉ —
                # une commande arrivée pendant ses secondes de balayage est traitée et publiée dans ce même tour, au lieu
                # d'attendre la fin du tour puis tout le suivant. $nbCommandes : combien ce passage en a traité.
                $traiterCommandes = {
                $cmdJson = $null; $nbCommandes = 0
                while ($Partage.Commandes.TryDequeue([ref]$cmdJson)) {
                    $nbCommandes++
                    try {
                        $cmd = $cmdJson | ConvertFrom-Json
                        $cmdRefusee = $false   # (lot 277) une commande refusée n'a pas sa ligne « Action » au journal
                        if ($cmd.type -eq 'scan' -and $cmd.cidr) {
                            $scan = New-Decouverte -Cidr "$($cmd.cidr)".Trim(); $scan.auto = $false
                            $scanAuto = $false
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Relevé lancé sur $($scan.cidr)"; categorie = 'Relevé'; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'stop-scan' -and $scan) { $scan.enCours = $false; $scan.message = 'Relevé interrompu' }
                        elseif ($cmd.type -eq 'pause-decouverte') {
                            $pauseDecouverte = [bool]$cmd.on
                            & $sauverPause
                            if ($pauseDecouverte) {
                                # on vide la file et on coupe le relevé en cours :
                                # « pause » doit vouloir dire pause tout de suite
                                $filePlan.Clear()
                                if ($scan -and $scan.enCours) { $scan.enCours = $false; $scan.message = 'Découverte mise en pause' }
                            }
                            else { $prochainScanAuto = (Get-Date).AddSeconds(5) }
                            $txt = if ($pauseDecouverte) { 'Découverte mise en pause' } else { 'Découverte reprise' }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = $txt; categorie = 'Relevé'; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'surveiller' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # choix explicite : il prime sur la mise sous surveillance
                            # automatique des équipements décrits dans le schéma
                            $hotes[[string]$cmd.ip].surveille = [bool]$cmd.on
                            $hotes[[string]$cmd.ip].surveilleManuel = $true
                            & $sauverHotes
                        }
                        elseif ($cmd.type -eq 'agent-certificat' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # (lot 71) le certificat d'un agent a changé hors échéance (agent réinstallé) : accepté depuis
                            # la fiche, l'empreinte retenue est oubliée — la prochaine lecture retient celle qu'elle voit
                            $rc = $hotes[[string]$cmd.ip]
                            foreach ($kAg in 'agentEmpreinte', 'agentCertFin') { if ($rc.Contains($kAg)) { $rc.Remove($kAg) } }
                            $rc.mesureA = $null; $rc.snmpPrefere = $false
                            # (lot 277) l'exploitant fait confiance à cet agent : il recevra le mot de passe même jamais lu, hors annuaire
                            $rc.agentAutorise = $true
                            $nomAg = if ($rc.nom) { [string]$rc.nom } else { [string]$cmd.ip }
                            $parAg = if ($cmd.PSObject.Properties.Name -contains 'par' -and $cmd.par) { " par $([string]$cmd.par)" } else { '' }
                            $quoiAg = if ($cmd.PSObject.Properties.Name -contains 'confiance' -and $cmd.confiance) { 'confiance accordée, le mot de passe des agents lui sera envoyé' } else { 'nouveau certificat accepté' }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Agent de $nomAg : $quoiAg$parAg"; categorie = 'Phare'; de = $null; vers = 'info' })
                            & $sauverHotes
                        }
                        elseif ($cmd.type -eq 'classer' -and $cmd.categorie -and ([string]$cmd.categorie).Trim() -cnotmatch '^[\p{L}\p{N} ()/.\x27\p{Pf}-]{1,40}$') {
                            # (lot 277) une catégorie est un libellé (« Serveur Windows », « NAS / stockage ») : pas de balise, pas
                            # de guillemet, 40 caractères au plus — la page ne propose que sa liste, l'API n'acceptait que du texte libre
                            $Partage.Erreur = 'Classement refusé : catégorie illisible'; $cmdRefusee = $true
                        }
                        elseif ($cmd.type -eq 'classer' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            $rc = $hotes[[string]$cmd.ip]
                            # (lot 105) le choix de l'exploitant remplace un classement venu du document d'adressage
                            if ($rc.Contains('typeSource')) { $rc.Remove('typeSource') }
                            if ($cmd.categorie) {
                                # classement manuel : il prime et n'est plus jamais recalculé
                                $rc.type = [string]$cmd.categorie
                                $rc.typeManuel = $true
                                # la façon d'interroger la machine suit sa catégorie : SNMP pour
                                # un équipement réseau, agent NSClient++ pour tout le reste
                                if (Test-MesureParSnmp $cmd.categorie) { $rc.snmpPrefere = $true; $rc.surveille = $true }
                                else { $rc.snmpPrefere = $false }
                            }
                            else {
                                # retour à la détection automatique : on recalcule tout de suite
                                if ($rc.Contains('typeManuel')) { $rc.Remove('typeManuel') }
                                $ps = @(); if ($rc.services) { try { $ps = @($rc.services | ForEach-Object { [int]$_.port }) } catch { $ps = @() } }
                                $bt = if ($ps.Count) { Get-TypeHote -Ports $ps } else { [string]$rc.type }
                                $roleC = if ($rc.Contains('roleReseau')) { [string]$rc.roleReseau } else { '' }
                                $snmpC = if ($rc.Contains('snmp')) { $rc.snmp } else { $null }
                                $docC = if ($refServeurs.ContainsKey([string]$cmd.ip)) { $refServeurs[[string]$cmd.ip] } else { $null }
                                $rc.type = Resolve-TypeHote -TypePorts $bt -Nom ([string]$rc.nom) -OsParNom $osAD -Snmp $snmpC -RoleReseau $roleC -Documente $docC -HorsZoneServeurs (& $horsZone $cmd.ip) -Fabricant ([string]$rc.fabricant) -Mac ([string]$rc.mac) `
                                    -Smb (Get-Preuve $rc 'smb') -Ubnt (Get-Preuve $rc 'ubnt') -Web (Get-Preuve $rc 'web') -Bannieres (Get-Preuve $rc 'bannieres')
                            }
                            # un poste d'appel malade, classé à la main ou retrouvé, est surveillé
                            & $surveillerSiAppelMalade $rc
                            & $sauverHotes
                        }
                        elseif ($cmd.type -eq 'oublier' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # un appareil connu par son adresse MAC (UniFi…) est retenu comme
                            # oublié : son contrôleur ne le fera pas revenir à la lecture suivante
                            $ro = $hotes[[string]$cmd.ip]
                            $macOubli = if ($ro.Contains('mac')) { ([string]$ro.mac).ToLowerInvariant() } else { '' }
                            if ($macOubli) { $oublies[$macOubli] = [ordered]@{ ip = [string]$cmd.ip; nom = [string]$ro.nom; le = (Get-Date).ToString('o') }; & $sauverOublies }
                            $hotes.Remove([string]$cmd.ip); & $sauverHotes
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$(if ($ro.nom) { $ro.nom } else { $cmd.ip }) ($($cmd.ip)) oublié par l'exploitant"; categorie = 'Phare'; cible = [string]$cmd.ip; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'oublier-conteneur' -and $cmd.nom) {
                            # (ADRIA, modification locale) un conteneur supprimé exprès : Phare ne le signale plus comme disparu
                            # (il ne retient que les conteneurs vus en marche : l'oublier, c'est le retirer de cette liste)
                            $nomOC = [string]$cmd.nom
                            if ($conteneursVus.Contains($nomOC)) { $conteneursVus.Remove($nomOC) }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Conteneur « $nomOC » oublié par l'exploitant"; categorie = 'Phare'; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'oublier-lot' -and $cmd.ips) {
                            # Le ménage de l'exploitant : les machines qu'il a cochées dans la
                            # liste des absents. Comme « oublier », une à une (un appareil connu
                            # par son adresse MAC n'est pas ramené par son contrôleur), mais une
                            # seule ligne au journal pour tout le lot.
                            $nLot = 0; $leLot = (Get-Date).ToString('o')
                            foreach ($ipLot in @($cmd.ips | Select-Object -First 2000)) {
                                $ipLot = [string]$ipLot
                                if (-not $hotes.Contains($ipLot) -or $hotes[$ipLot].local) { continue }
                                $rLot = $hotes[$ipLot]
                                $macLot = if ($rLot.Contains('mac')) { ([string]$rLot.mac).ToLowerInvariant() } else { '' }
                                if ($macLot) { $oublies[$macLot] = [ordered]@{ ip = $ipLot; nom = [string]$rLot.nom; le = $leLot } }
                                $hotes.Remove($ipLot); $nLot++
                            }
                            if ($nLot) {
                                & $sauverOublies; & $sauverHotes
                                & $ajouter ([pscustomobject]@{ date = $leLot; libelle = "$nLot machine(s) absente(s) oubliée(s) par l'exploitant"; categorie = 'Phare'; de = $null; vers = 'info' })
                            }
                        }
                        elseif ($cmd.type -eq 'renommer' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # Renommer un équipement. Beaucoup n'ont aucune entrée DNS
                            # (switchs, bornes, imprimantes posées à la main) et
                            # remontent donc sans nom : seul l'exploitant sait ce que
                            # c'est. Un nom vide rend la main à la détection.
                            $rn = $hotes[[string]$cmd.ip]
                            $nouveau = if ($cmd.nom) { ([string]$cmd.nom).Trim() -replace '[\r\n\t]+', ' ' } else { '' }
                            if ($nouveau.Length -gt 60) { $nouveau = $nouveau.Substring(0, 60) }
                            $ancien = [string]$rn.nom
                            if ($nouveau) {
                                # on garde le nom détecté : sans lui, annuler le
                                # renommage laisserait le nom choisi en place jusqu'au
                                # prochain relevé — l'annulation semblait sans effet
                                if (-not $rn.nomManuel) { $rn.nomDetecte = $ancien }
                                $rn.nom = $nouveau; $rn.nomManuel = $true
                                $deQuoi = if ($ancien) { "« $ancien » devient « $nouveau »" } else { "$($cmd.ip) nommé « $nouveau »" }
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Équipement renommé : $deQuoi"; categorie = 'Machine'; cible = [string]$cmd.ip; de = $ancien; vers = $nouveau; raison = '' })
                            }
                            else {
                                if ($rn.Contains('nomManuel')) { $rn.Remove('nomManuel') }
                                $rn.nom = if ($rn.Contains('nomDetecte')) { [string]$rn.nomDetecte } else { '' }
                                if ($rn.Contains('nomDetecte')) { $rn.Remove('nomDetecte') }
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$($cmd.ip) : retour au nom détecté"; categorie = 'Machine'; cible = [string]$cmd.ip; de = $ancien; vers = [string]$rn.nom; raison = '' })
                            }
                            & $sauverHotes
                        }
                        elseif ($cmd.type -eq 'epingler' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # Épinglage : l'exploitant choisit les machines qu'il veut
                            # voir en permanence sur la page d'accueil.
                            $rp = $hotes[[string]$cmd.ip]
                            if ($cmd.on) { $rp.epingle = $true; $rp.surveille = $true; $rp.surveilleManuel = $true }
                            elseif ($rp.Contains('epingle')) { $rp.Remove('epingle') }
                            & $sauverHotes
                        }
                        elseif ($cmd.type -eq 'renommer-site' -and $cmd.cidr) {
                            $cd = [string]$cmd.cidr
                            $nouveau = if ($cmd.nom) { ([string]$cmd.nom).Trim() -replace '[\r\n\t]+', ' ' } else { '' }
                            if ($nouveau.Length -gt 80) { $nouveau = $nouveau.Substring(0, 80) }
                            $ancien = ''
                            if ($inventaire -and $inventaire.sites) {
                                $sv = @($inventaire.sites | Where-Object { [string]$_.cidr -eq $cd }) | Select-Object -First 1
                                if ($sv) { $ancien = [string]$sv.nom }
                            }
                            if ($nouveau) {
                                $renommages[$cd] = [ordered]@{ cidr = $cd; nom = $nouveau; par = [string]$cmd.par; le = (Get-Date).ToString('o') }
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Site renommé : « $ancien » devient « $nouveau »"; categorie = 'Site'; cible = $cd; de = $ancien; vers = $nouveau; raison = '' })
                            }
                            elseif ($renommages.Contains($cd)) {
                                $renommages.Remove($cd)
                                # le nom déduit reprend la main au prochain rafraîchissement
                                $dernierInv = [datetime]::MinValue
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Site $cd : retour au nom automatique"; categorie = 'Site'; cible = $cd; de = $ancien; vers = ''; raison = '' })
                            }
                            & $sauverRenommages
                            $null = & $appliquerNomsSites
                        }
                        elseif ($cmd.type -eq 'site-physique' -and [string]$cmd.cidr -match '^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$' -and $null -ne $cmd.physique) {
                            # (lot 289) « ce n'est pas un vrai site » : le réseau reste relevé et surveillé, il ne compte plus parmi les sites
                            $cd = [string]$cmd.cidr
                            $sv = if ($inventaire -and $inventaire.sites) { @($inventaire.sites | Where-Object { [string]$_.cidr -eq $cd }) | Select-Object -First 1 } else { $null }
                            if ($sv) {
                                $nonP = -not [bool]$cmd.physique
                                $avantP = [bool]($sv.PSObject.Properties['nonPhysique'] -and $sv.nonPhysique)
                                $avantPd = if ($sv.PSObject.Properties['partieDe']) { [string]$sv.partieDe } else { '' }
                                # (lot 290) le site physique dont il fait partie : un site de l'inventaire, physique, autre que lui
                                $pdC = if ($nonP -and $cmd.PSObject.Properties['partieDe'] -and $cmd.partieDe) { [string]$cmd.partieDe } else { '' }
                                $svPd = if ($pdC -and $pdC -ne $cd) { @($inventaire.sites | Where-Object { [string]$_.cidr -eq $pdC -and -not ($_.PSObject.Properties['nonPhysique'] -and $_.nonPhysique) }) | Select-Object -First 1 } else { $null }
                                if (-not $svPd) { $pdC = '' }
                                $sitesNonPhysiques[$cd] = [ordered]@{ cidr = $cd; nom = [string]$sv.nom; nonPhysique = $nonP; partieDe = $pdC; par = [string]$cmd.par; le = (Get-Date).ToString('o') }
                                & $sauverSitesNonPhysiques
                                $null = & $appliquerNomsSites
                                if ($avantP -ne $nonP -or $avantPd -ne $pdC) {
                                    $quoiNp = if (-not $nonP) { 'compté de nouveau parmi les sites physiques' }
                                              elseif ($svPd) { "rattaché au site « $([string]$svPd.nom) » : il n'est plus compté comme un site à part (réseau toujours surveillé)" }
                                              else { "n'est plus compté parmi les sites physiques (réseau toujours surveillé)" }
                                    & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Site'; cible = $cd; de = $null; vers = 'info'
                                            libelle = "Site « $([string]$sv.nom) » ($cd) $quoiNp$(if ($cmd.par) { " par $($cmd.par)" })" })
                                }
                            }
                        }
                        elseif ($cmd.type -eq 'localiser-site' -and [string]$cmd.cidr -match '^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$') {
                            $cd = [string]$cmd.cidr
                            $commune = if ($cmd.commune) { ([string]$cmd.commune).Trim() -replace '[\r\n\t]+', ' ' } else { '' }
                            if ($commune.Length -gt 80) { $commune = $commune.Substring(0, 80) }
                            $adresse = if ($cmd.adresse) { ([string]$cmd.adresse).Trim() -replace '[\r\n\t]+', ' ' } else { '' }
                            if ($adresse.Length -gt 200) { $adresse = $adresse.Substring(0, 200) }
                            $lon = $null; $lat = $null
                            try { if ($null -ne $cmd.lon -and $null -ne $cmd.lat) { $lon = [double]$cmd.lon; $lat = [double]$cmd.lat } } catch { $lon = $null; $lat = $null }
                            # France métropolitaine seulement : une coordonnée absurde ne se publie pas
                            if ($null -ne $lon -and ($lon -lt -5.5 -or $lon -gt 9.6 -or $lat -lt 41 -or $lat -gt 51.2)) { $lon = $null; $lat = $null }
                            if ($null -ne $lon) { $communesSites[$cd] = [ordered]@{ adresse = $adresse; commune = $commune; lon = [math]::Round($lon, 6); lat = [math]::Round($lat, 6) } }
                            elseif ($commune) { $communesSites[$cd] = $commune }
                            elseif ($communesSites.Contains($cd)) { $communesSites.Remove($cd) }
                            & $sauverCommunes
                            $quoiL = if ($null -ne $lon) { "Site $cd placé au $adresse" } elseif ($commune) { "Site $cd situé à $commune" } else { "Site $cd : retiré de la carte" }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = $quoiL; categorie = 'Site'; cible = $cd; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'oublier-site' -and [string]$cmd.cidr -match '^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$' -and -not $sitesOublies.Contains([string]$cmd.cidr)) {
                            # Un établissement FERMÉ s'oublie avec tout ce qui en dépend : ses
                            # sous-réseaux rattachés (Wi-Fi), ses machines et leurs alertes, son
                            # adresse sur la carte. Il n'est plus relevé, et ni l'annuaire ni
                            # config.json ne le font revenir. Ses appareils UniFi sont retenus
                            # comme oubliés par leur MAC ; un switch emporté et rebranché
                            # ailleurs reviendra, lui, à sa nouvelle place.
                            $cd = [string]$cmd.cidr
                            $sv = if ($inventaire -and $inventaire.sites) { @($inventaire.sites | Where-Object { [string]$_.cidr -eq $cd }) | Select-Object -First 1 } else { $null }
                            $nomSite = if ($sv -and $sv.nom) { [string]$sv.nom } else { $cd }
                            $reseauxSite = @(@($cd) + @($rattach.Keys | Where-Object { [string]$rattach[$_] -eq $cd }))
                            $leS = (Get-Date).ToString('o')
                            $ipsRetirees = @{}
                            foreach ($ipk in @($hotes.Keys)) {
                                $rh = $hotes[$ipk]
                                if ($rh.local) { continue }
                                $cdh = if ($rh.Contains('siteCidr') -and $rh.siteCidr) { [string]$rh.siteCidr } elseif ($rh.cidr) { [string]$rh.cidr } else { '' }
                                if (-not (($cdh -and $cdh -in $reseauxSite) -or @($reseauxSite | Where-Object { Test-IpDansCidr -Ip ([string]$ipk) -Cidr $_ }).Count)) { continue }
                                if ($rh.Contains('unifi') -and $rh.mac) { $oublies[([string]$rh.mac).ToLowerInvariant()] = [ordered]@{ ip = [string]$ipk; nom = [string]$rh.nom; le = $leS; site = $cd } }
                                if ($silences.Contains([string]$ipk)) { $silences.Remove([string]$ipk) }
                                $hotes.Remove($ipk); $ipsRetirees[[string]$ipk] = $true
                            }
                            # leurs alertes s'en vont sans « rétabli » : rien n'a été rétabli
                            foreach ($ida in @($alertes.Keys)) {
                                if (-not $ipsRetirees.ContainsKey([string]$alertes[$ida].cible)) { continue }
                                $alertes.Remove($ida)
                                if ($ticketsGlpi.ContainsKey([string]$ida)) { $ticketsGlpi.Remove([string]$ida) }
                            }
                            # relevés en file ou en cours sur ces sous-réseaux : abandonnés
                            if ($filePlan.Count) { $resteF = @($filePlan.ToArray() | Where-Object { $_ -notin $reseauxSite }); $filePlan.Clear(); foreach ($f in $resteF) { $filePlan.Enqueue([string]$f) } }
                            if ($scan -and $scan.enCours -and [string]$scan.cidr -in $reseauxSite) { $scan.enCours = $false; $scan.message = 'Site oublié : relevé abandonné' }
                            # l'adresse est gardée avec le site, pour « Rétablir »
                            $lieuS = if ($communesSites.Contains($cd)) { $communesSites[$cd] } else { $null }
                            if ($null -ne $lieuS) { $communesSites.Remove($cd); & $sauverCommunes }
                            $sitesOublies[$cd] = [ordered]@{
                                cidr = $cd; nom = $nomSite; code = $(if ($sv) { [string]$sv.code } else { '' }); le = $leS; par = [string]$cmd.par
                                machines = $ipsRetirees.Count; reseaux = @($reseauxSite | Where-Object { $_ -ne $cd }); lieu = $lieuS
                            }
                            & $sauverSitesOublies
                            if ($inventaire -and $inventaire.sites) { $inventaire.sites = @($inventaire.sites | Where-Object { [string]$_.cidr -ne $cd }) }
                            & $sauverOublies; & $sauverSilences; & $sauverAlertes; & $sauverHotes
                            & $ajouter ([pscustomobject]@{ date = $leS; libelle = "Site « $nomSite » ($cd) oublié$(if ($cmd.par) { " par $($cmd.par)" }) : $($ipsRetirees.Count) machine(s) retirée(s)"; categorie = 'Site'; cible = $cd; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'retablir-site' -and $cmd.cidr -and $sitesOublies.Contains([string]$cmd.cidr)) {
                            # « Rétablir » : le site revient avec l'annuaire (ou config.json),
                            # ses appareils UniFi à la lecture suivante du contrôleur, ses
                            # autres machines au relevé, lancé tout de suite
                            $cd = [string]$cmd.cidr
                            $so = $sitesOublies[$cd]
                            $sitesOublies.Remove($cd); & $sauverSitesOublies
                            foreach ($m in @($oublies.Keys)) { if ([string]$oublies[$m].site -eq $cd) { $oublies.Remove($m) } }
                            & $sauverOublies
                            # son adresse, sauf si on lui en a donné une autre entre-temps
                            $lieuR = $so.lieu
                            if ($lieuR -and -not $communesSites.Contains($cd)) {
                                if ($lieuR -is [string]) { $communesSites[$cd] = $lieuR }
                                elseif ($null -ne $lieuR.lon -and $null -ne $lieuR.lat) { $communesSites[$cd] = [ordered]@{ adresse = [string]$lieuR.adresse; commune = [string]$lieuR.commune; lon = [double]$lieuR.lon; lat = [double]$lieuR.lat } }
                                & $sauverCommunes
                            }
                            $dernierInv = [datetime]::MinValue; $derniereUnifi = [datetime]::MinValue
                            foreach ($r in @(@($cd) + @($so.reseaux))) { if ($r -and $r -notin $filePlan.ToArray()) { $filePlan.Enqueue([string]$r) } }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Site « $($so.nom) » ($cd) rétabli$(if ($cmd.par) { " par $($cmd.par)" }) : il revient au prochain relevé"; categorie = 'Site'; cible = $cd; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'silence' -and $cmd.ip) {
                            $hh = [double]$cmd.heures
                            if ($hh -le 0) { $hh = 2 }
                            if ($hh -gt 720) { $hh = 720 }   # un mois au plus : un silence éternel est un oubli
                            $par = if ($cmd.par) { ([string]$cmd.par).Trim() } else { '' }
                            $motif = if ($cmd.motif) { ([string]$cmd.motif).Trim() } else { '' }
                            if ($par.Length -gt 60) { $par = $par.Substring(0, 60) }
                            if ($motif.Length -gt 200) { $motif = $motif.Substring(0, 200) }
                            $silences[[string]$cmd.ip] = [ordered]@{
                                ip = [string]$cmd.ip; depuis = (Get-Date).ToString('o')
                                fin = (Get-Date).AddHours($hh).ToString('o'); par = $par; motif = $motif
                            }
                            & $sauverSilences
                            $nomC = if ($hotes.Contains([string]$cmd.ip) -and $hotes[[string]$cmd.ip].nom) { [string]$hotes[[string]$cmd.ip].nom } else { [string]$cmd.ip }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$nomC : mise en silence pour $hh h$(if ($motif) { " ($motif)" } else { '' })"; categorie = 'Silence'; cible = [string]$cmd.ip; de = 'surveille'; vers = 'silence'; raison = $motif })
                        }
                        elseif ($cmd.type -eq 'reveiller' -and $cmd.ip -and $silences.Contains([string]$cmd.ip)) {
                            $silences.Remove([string]$cmd.ip)
                            & $sauverSilences
                            $nomC = if ($hotes.Contains([string]$cmd.ip) -and $hotes[[string]$cmd.ip].nom) { [string]$hotes[[string]$cmd.ip].nom } else { [string]$cmd.ip }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$nomC : silence levé"; categorie = 'Silence'; cible = [string]$cmd.ip; de = 'silence'; vers = 'surveille'; raison = '' })
                        }
                        elseif ($cmd.type -eq 'ajouter-site' -and [string]$cmd.cidr -match '^(\d{1,3}\.){3}\d{1,3}/(1[6-9]|2\d|3[0-2])$') {
                            # Un réseau hors des sites est rangé selon sa NATURE (05/11, 12/11) : un
                            # site, ou le réseau d'un site, est relevé aussitôt ; un réseau usagers ou
                            # de téléphonie est DÉCLARÉ, sans rattachement ni relevé (il reste
                            # observé par l'UniFi et les voisins LLDP). C'est l'exploitant qui le dit.
                            $cd = [string]$cmd.cidr
                            $genreA = if ([string]$cmd.genre -in @('wifi', 'reseau', 'usager', 'telephonie')) { [string]$cmd.genre } else { 'site' }
                            $declareA = $genreA -in @('usager', 'telephonie')
                            $nomA = ([string]$cmd.nom).Trim() -replace '[\r\n\t]+', ' '
                            if ($nomA.Length -gt 80) { $nomA = $nomA.Substring(0, 80) }
                            $siteA = [string]$cmd.site
                            $siteObj = @($inventaire.sites | Where-Object { [string]$_.cidr -eq $siteA })[0]
                            $refus = if (@($inventaire.sites | Where-Object { [string]$_.cidr -eq $cd }).Count -or $rattach.ContainsKey($cd) -or $sitesAjoutes.Contains($cd)) { "$cd est déjà un site ou un réseau rangé" }
                                     elseif ($genreA -eq 'site' -and -not $nomA) { 'le nom du site manque' }
                                     elseif ($genreA -in @('wifi', 'reseau', 'telephonie') -and -not $siteObj) { 'le site de rattachement est inconnu' }
                                     elseif ($declareA -and $cd -notmatch '^(\d{1,3}\.){3}0/24$') { 'un réseau usagers ou de téléphonie se déclare par /24' }
                                     elseif ($declareA -and $siteA -and -not $siteObj) { 'le site est inconnu' } else { '' }
                            if ($refus) { $Partage.Erreur = "Ajouter $cd : $refus" }
                            else {
                                $codeA = if ($cmd.code) { ([string]$cmd.code).Trim() } elseif ($cd -match '^10\.10\.(\d+)\.0/24$') { $Matches[1] } else { '' }
                                $sitesAjoutes[$cd] = [ordered]@{ cidr = $cd; nom = $(if ($genreA -eq 'site') { $nomA } elseif ($siteObj) { [string]$siteObj.nom } else { '' }); code = $codeA; type = $genreA
                                    site = $(if ($genreA -ne 'site' -and $siteObj) { $siteA } else { '' }); par = [string]$cmd.par; le = (Get-Date).ToString('o') }
                                & $sauverSitesAjoutes
                                if ($genreA -eq 'site') { $inventaire.sites = @(@($inventaire.sites) + @([pscustomobject]@{ code = $codeA; nom = $nomA; cidr = $cd; type = 'site'; note = 'ajouté depuis Phare' })) }
                                elseif (-not $declareA) { $rattach[$cd] = $siteA; if ($genreA -eq 'reseau') { $rattachAutres[$cd] = $true } }
                                $connu24.Clear(); $dernierCalculInconnus = [datetime]::MinValue
                                $quiA = if ($cmd.par) { " par $(([string]$cmd.par).Trim())" } else { '' }
                                $deA = if ($siteObj) { " de « $($siteObj.nom) »" } else { '' }
                                if ($declareA) {
                                    & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Site'; cible = $cd; de = $null; vers = 'info'
                                            libelle = $(if ($genreA -eq 'usager') { "Réseau $cd déclaré réseau usagers$(& $txtVlan $vlUsagers)$deA$quiA : ni relevé ni surveillé" } else { "Réseau $cd déclaré téléphonie$(& $txtVlan $profil.telephonie.vlan)$deA$quiA : relevé avec son site s'il répond, son autocom suivi" }) })
                                }
                                else {
                                    # relevé tout de suite : ce qu'il y a dans ce réseau
                                    $reseauxVus.Remove(($cd -replace '\.0/24$', ''))
                                    if ($cd -notin $filePlan.ToArray()) { $filePlan.Enqueue($cd) }
                                    & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Site'; cible = $cd; de = $null; vers = 'info'
                                            libelle = $(if ($genreA -eq 'site') { "Site « $nomA » ($cd) ajouté$quiA : relevé lancé" } elseif ($genreA -eq 'wifi') { "Réseau $cd rattaché au Wi-Fi de « $($siteObj.nom) »$quiA : relevé lancé" } else { "Réseau $cd rattaché à « $($siteObj.nom) »$quiA : relevé lancé" }) })
                                }
                            }
                        }
                        elseif ($cmd.type -eq 'nature-ajout' -and $cmd.cidr -and $sitesAjoutes.Contains([string]$cmd.cidr)) {
                            # (12/11) La nature d'un réseau déjà rangé se corrige sans le retirer :
                            # « 192.168.1.0/24 (réseau de Siege Utilisateur) : ça, tu vois, c'est un
                            # réseau usager sur VLAN 29 aussi ». Un site, lui, se retire et se rajoute.
                            $cd = [string]$cmd.cidr; $sa = $sitesAjoutes[$cd]
                            $avantN = [string]$sa.type; $genreN = [string]$cmd.genre
                            $siteN = if ($null -ne $cmd.site) { [string]$cmd.site } else { [string]$sa.site }
                            $siteObjN = @($inventaire.sites | Where-Object { [string]$_.cidr -eq $siteN })[0]
                            $declareN = $genreN -in @('usager', 'telephonie')
                            $refusN = if ($avantN -eq 'site' -or $genreN -notin @('wifi', 'reseau', 'usager', 'telephonie')) { 'un site se retire puis se rajoute' }
                                      elseif ($genreN -ne 'usager' -and -not $siteObjN) { 'le site de rattachement est inconnu' }
                                      elseif ($declareN -and $cd -notmatch '^(\d{1,3}\.){3}0/24$') { 'un réseau usagers ou de téléphonie se déclare par /24' }
                                      elseif ($declareN -and $siteN -and -not $siteObjN) { 'le site est inconnu' } else { '' }
                            $siteFinN = if ($siteObjN) { $siteN } else { '' }
                            if ($refusN) { $Partage.Erreur = "Nature de $cd : $refusN" }
                            elseif ($avantN -ne $genreN -or [string]$sa.site -ne $siteFinN) {
                                $leN = if ($sa.le -is [datetime]) { $sa.le.ToString('o') } else { [string]$sa.le }
                                $sitesAjoutes[$cd] = [ordered]@{ cidr = $cd; nom = $(if ($siteObjN) { [string]$siteObjN.nom } else { '' }); code = [string]$sa.code; type = $genreN
                                    site = $siteFinN; par = [string]$sa.par; le = $leN; modifiePar = [string]$cmd.par; modifieLe = (Get-Date).ToString('o') }
                                & $sauverSitesAjoutes
                                $rattach.Remove($cd); $rattachAutres.Remove($cd)
                                # l'autocom repris de ce réseau n'a plus lieu d'être s'il n'est plus de la
                                # téléphonie, ou change de site : la passe suivante le reprend sinon
                                $gardeT = ($genreN -eq 'telephonie' -or ($genreN -eq 'reseau' -and (& $estReseauTelephonie $cd))) -and [string]$sa.site -eq $siteFinN
                                if (-not $gardeT) { foreach ($ipT in @($autocoms.Keys)) { if ([string]$autocoms[$ipT].source -eq 'reseau' -and (Test-IpDansCidr -Ip ([string]$ipT) -Cidr $cd)) { $autocoms.Remove($ipT) } } }
                                if (-not $declareN) {
                                    # rattaché : ses machines se rangent sous le site, relevé tout de suite
                                    $rattach[$cd] = $siteN; if ($genreN -eq 'reseau') { $rattachAutres[$cd] = $true }
                                    $reseauxVus.Remove(($cd -replace '\.0/24$', ''))
                                    if ($cd -notin $filePlan.ToArray()) { $filePlan.Enqueue($cd) }
                                }
                                $connu24.Clear(); $dernierCalculInconnus = [datetime]::MinValue
                                $libN = @{ wifi = 'Wi-Fi d''un site'; reseau = 'réseau d''un site'; usager = "réseau usagers$(& $txtVlan $vlUsagers)"; telephonie = "téléphonie$(& $txtVlan $profil.telephonie.vlan)" }
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Site'; cible = $cd; de = $null; vers = 'info'
                                        libelle = "Réseau $cd : $($libN[$avantN]) → $($libN[$genreN])$(if ($siteObjN) { " · « $($siteObjN.nom) »" })$(if ($cmd.par) { " par $(([string]$cmd.par).Trim())" })$(if (-not $declareN) { ' : relevé lancé' })" })
                            }
                        }
                        elseif ($cmd.type -eq 'retirer-ajout' -and $cmd.cidr -and $sitesAjoutes.Contains([string]$cmd.cidr)) {
                            $cd = [string]$cmd.cidr; $sa = $sitesAjoutes[$cd]; $tyR = [string]$sa.type
                            $sitesAjoutes.Remove($cd); & $sauverSitesAjoutes
                            if ($tyR -in @('wifi', 'reseau', 'telephonie')) { $rattach.Remove($cd); $rattachAutres.Remove($cd) }
                            elseif ($tyR -eq 'site' -and $inventaire -and $inventaire.sites) { $inventaire.sites = @($inventaire.sites | Where-Object { [string]$_.cidr -ne $cd }) }
                            # (l'autocom repris de ce réseau part avec lui ; la passe suivante le reprend s'il y a lieu)
                            foreach ($ipT in @($autocoms.Keys)) { if ([string]$autocoms[$ipT].source -eq 'reseau' -and (Test-IpDansCidr -Ip ([string]$ipT) -Cidr $cd)) { $autocoms.Remove($ipT) } }
                            $connu24.Clear(); $dernierCalculInconnus = [datetime]::MinValue
                            $libR = if ($tyR -eq 'site') { "Site « $($sa.nom) » ($cd) retiré" }
                                    elseif ($tyR -in @('usager', 'telephonie')) { "Réseau $cd : n'est plus déclaré $(if ($tyR -eq 'usager') { 'réseau usagers' } else { 'téléphonie' })" }
                                    else { "Réseau $cd détaché de « $($sa.nom) »" }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$libR$(if ($cmd.par) { " par $(([string]$cmd.par).Trim())" })"; categorie = 'Site'; cible = $cd; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'service-suivi' -and $cmd.cle -and @($script:SERVICES_EN_LIGNE | Where-Object { [string]$_.cle -eq [string]$cmd.cle }).Count) {
                            # (13/11) suivre, ou ne plus suivre, un service en ligne (menu « Services en ligne »)
                            $srcC = @($script:SERVICES_EN_LIGNE | Where-Object { [string]$_.cle -eq [string]$cmd.cle })[0]
                            $ouiC = [bool]$cmd.suivi
                            if ((& $serviceSuivi $srcC) -ne $ouiC) {
                                $servicesSuivis[[string]$srcC.cle] = $ouiC
                                if (-not $ouiC -and $servicesEtat.Contains([string]$srcC.cle)) { $servicesEtat.Remove([string]$srcC.cle) }
                                if ($ouiC) { $prochainServices = Get-Date }   # lu tout de suite
                                & $sauverServices
                                $quiC = if ($cmd.par) { " par $(([string]$cmd.par).Trim())" } else { '' }
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Action'; de = $null; vers = 'info'
                                        libelle = "Services en ligne : « $($srcC.nom) » $(if ($ouiC) { 'est désormais suivi' } else { 'n''est plus suivi' })$quiC" })
                            }
                        }
                        elseif ($cmd.type -eq 'autocom-dependant' -and $cmd.autocom -and $autocoms.Contains([string]$cmd.autocom)) {
                            # (13/11) Ce qui dépend d'un autocom, déclaré depuis le plan d'un site : un site
                            # de Phare (son réseau) ou un bâtiment nommé ; « retirer » défait la déclaration.
                            $ipAD = [string]$cmd.autocom; $aAD = $autocoms[$ipAD]
                            $cdAD = ([string]$cmd.cidr).Trim()
                            $nomAD = (([string]$cmd.nom) -replace '[\x00-\x1f\x7f]+', ' ').Trim()
                            if ($nomAD.Length -gt 60) { $nomAD = $nomAD.Substring(0, 60).Trim() }
                            $siteAD = if ($cdAD) { @($inventaire.sites | Where-Object { [string]$_.cidr -eq $cdAD })[0] } else { $null }
                            $retirerAD = [bool]$cmd.retirer
                            $refusAD = if ($cdAD -and -not $siteAD -and -not $retirerAD) { 'ce site est inconnu' }
                                       elseif ($cdAD -and $cdAD -eq [string]$aAD.siteCidr) { 'c''est le site de cet autocom' }
                                       elseif (-not $cdAD -and -not $nomAD) { 'il manque le site ou le nom du bâtiment' }
                                       else { '' }
                            # le nom de l'autocom tel que Phare l'affiche (« Autocom Masse », et non le « Ty Masse » du schéma)
                            $sxAD = if ($aAD.siteCidr -and $inventaire -and $inventaire.sites) { @($inventaire.sites | Where-Object { [string]$_.cidr -eq [string]$aAD.siteCidr })[0] } else { $null }
                            $nomAutAD = if ($sxAD) { "Autocom $($sxAD.nom)" } else { [string]$aAD.nom }
                            if ($refusAD) { $Partage.Erreur = "Téléphonie, $nomAutAD : $refusAD" }
                            else {
                                # un site : sa déclaration, où qu'elle soit ; un bâtiment nommé : celle de cet autocom
                                $avantAD = @($autocomsSites | Where-Object { if ($cdAD) { [string]$_.cidr -eq $cdAD } else { -not [string]$_.cidr -and [string]$_.autocom -eq $ipAD -and [string]$_.nom -ieq $nomAD } })
                                $dejaAD = @($avantAD | Where-Object { [string]$_.autocom -eq $ipAD }).Count -gt 0
                                $quoiAD = if ($siteAD) { [string]$siteAD.nom } elseif ($cdAD) { $cdAD } else { $nomAD }
                                $quiAD = if ($cmd.par) { " par $(([string]$cmd.par).Trim())" } else { '' }
                                if ($retirerAD) {
                                    $partisAD = @($avantAD | Where-Object { [string]$_.autocom -eq $ipAD })
                                    if ($partisAD.Count) {
                                        if (-not $cdAD) { $quoiAD = [string]$partisAD[0].nom }   # (le nom tel qu'il a été déclaré)
                                        foreach ($dA in $partisAD) { [void]$autocomsSites.Remove($dA) }
                                        & $sauverAutocomsSites
                                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Site'; cible = $(if ($cdAD) { $cdAD } else { $ipAD }); de = $null; vers = 'info'
                                                libelle = "Téléphonie : « $quoiAD » ne dépend plus de « $nomAutAD »$quiAD" })
                                    }
                                }
                                elseif (-not $dejaAD) {
                                    foreach ($dA in $avantAD) { [void]$autocomsSites.Remove($dA) }
                                    $autocomsSites.Add([ordered]@{ autocom = $ipAD; cidr = $cdAD; nom = $quoiAD; par = ([string]$cmd.par).Trim(); le = (Get-Date).ToString('o') })
                                    & $sauverAutocomsSites
                                    & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Site'; cible = $(if ($cdAD) { $cdAD } else { $ipAD }); de = $null; vers = 'info'
                                            libelle = "Téléphonie : $(if ($cdAD) { 'le site' } else { 'le bâtiment' }) « $quoiAD » dépend de « $nomAutAD »$quiAD" })
                                }
                            }
                        }
                        elseif ($cmd.type -eq 'ignorer-reseau' -and [string]$cmd.cidr -match '^(\d{1,3}\.){3}\d{1,3}/\d{1,2}$') {
                            $reseauxIgnores[[string]$cmd.cidr] = [ordered]@{ par = [string]$cmd.par; le = (Get-Date).ToString('o') }
                            & $sauverReseauxIgnores; $dernierCalculInconnus = [datetime]::MinValue
                        }
                        elseif ($cmd.type -eq 'reprendre-reseau' -and $cmd.cidr -and $reseauxIgnores.Contains([string]$cmd.cidr)) {
                            $reseauxIgnores.Remove([string]$cmd.cidr); & $sauverReseauxIgnores; $dernierCalculInconnus = [datetime]::MinValue
                        }
                        elseif ($cmd.type -eq 'notif-essai') {
                            # (lot 148) un essai des notifications choisies, tout de suite, à l'adresse d'essai
                            $essaiNotif = @{ adresse = ([string]$cmd.adresse).Trim(); par = ([string]$cmd.par).Trim() }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Notifications : essai demandé$(if ($cmd.par) { " par $(([string]$cmd.par).Trim())" })"; categorie = 'Action'; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'teams-essai') {
                            # (lot 149) un message d'essai dans le canal Teams réglé, tout de suite
                            # (lot 157) cible « essai » : le canal Teams DE TEST, avec les alertes en cours que les choix retiennent
                            $cibleTE = if ([string]$cmd.cible -eq 'essai') { 'essai' } else { 'canal' }
                            $essaiTeams = @{ par = ([string]$cmd.par).Trim(); cible = $cibleTE }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Teams : essai du canal$(if ($cibleTE -eq 'essai') { ' de test' }) demandé$(if ($cmd.par) { " par $(([string]$cmd.par).Trim())" })"; categorie = 'Action'; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'resume-essai') {
                            # le résumé du matin, tout de suite, sur les canaux réglés (05/11)
                            $resumeEtat.essai = $true
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Résumé du matin : essai demandé$(if ($cmd.par) { " par $(([string]$cmd.par).Trim())" })"; categorie = 'Action'; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'important' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # Switch important (05/11) : rouge s'il ne répond plus, et la
                            # télé clignote à chaque fois. Le choix de la fiche passe avant
                            # ce que Phare déduit (switch principal, amont de bornes).
                            $ri = $hotes[[string]$cmd.ip]
                            $ri.important = [bool]$cmd.on
                            $nomC = if ($ri.nom) { [string]$ri.nom } else { [string]$cmd.ip }
                            $qui = if ($cmd.par) { " (par $(([string]$cmd.par).Trim()))" } else { '' }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Action'; cible = [string]$cmd.ip; de = $null; vers = 'info'
                                    libelle = $(if ($ri.important) { "$nomC : switch important, en rouge s'il ne répond plus$qui" } else { "$nomC : n'est plus tenu pour un switch important$qui" }) })
                            & $sauverHotes
                        }
                        elseif ($cmd.type -eq 'popup-tele' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # (lot 260, « une option sur la fiche des machines, activer ou non le pop-up télé ») popupTele : vrai = si elle
                            # ne répond plus, la grande fenêtre s'ouvre ; faux = jamais pour elle ; absent = la règle de la télé (serveurs,
                            # routeurs, switchs importants). L'activer met la machine sous surveillance : sans alerte, pas de fenêtre.
                            $rt = $hotes[[string]$cmd.ip]
                            # (lot 267) ce qui est coché, clé par clé : « panne », « disque-C », « boucle »… (tele.js, popupListe)
                            $cleT = if ([string]$cmd.cle -match '^[A-Za-z0-9-]{1,40}$') { [string]$cmd.cle } else { 'panne' }
                            $chT = [ordered]@{}; $avT = if ($rt.Contains('popupTele')) { $rt.popupTele } else { $null }
                            if ($avT -is [bool]) { $chT.panne = $avT }
                            elseif ($avT -is [System.Collections.IDictionary]) { foreach ($kT in @($avT.Keys)) { $chT[[string]$kT] = [bool]$avT[$kT] } }
                            elseif ($null -ne $avT) { foreach ($pT in @($avT.PSObject.Properties)) { $chT[[string]$pT.Name] = [bool]$pT.Value } }
                            if ($cmd.auto) { $chT.Remove($cleT) } elseif ($chT.Contains($cleT) -or $chT.Count -lt 40) { $chT[$cleT] = [bool]$cmd.on }
                            if ($chT.Count) { $rt.popupTele = $chT } elseif ($rt.Contains('popupTele')) { $rt.Remove('popupTele') }
                            if ($cmd.on -and -not $rt.surveille) { $rt.surveille = $true; $rt.surveilleManuel = $true }
                            $nomC = if ($rt.nom) { [string]$rt.nom } else { [string]$cmd.ip }
                            $qui = if ($cmd.par) { " (par $(([string]$cmd.par).Trim()))" } else { '' }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Action'; cible = [string]$cmd.ip; de = $null; vers = 'info'
                                    libelle = "$nomC : pop-up télé $(if ($cmd.on) { 'activé' } else { 'désactivé' }) ($($cleT -replace '^disque-', 'disque '))$qui" })
                            & $sauverHotes
                        }
                        elseif ($cmd.type -eq 'page-web' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # (lot 280) la page web surveillée de cette machine : une adresse http(s), lue chaque minute ; vide, elle
                            # ne l'est plus (la clé reste, vide : la page de la GED, posée d'office, ne revient pas)
                            $rw = $hotes[[string]$cmd.ip]
                            $urlW = ([string]$cmd.url).Trim()
                            $uW = $null
                            $refusW = if (-not $urlW) { '' }
                                      elseif ($urlW.Length -gt 300 -or $urlW -match '[\x00-\x20\x7f]') { 'adresse trop longue, ou avec des espaces' }
                                      elseif (-not [uri]::TryCreate($urlW, [UriKind]::Absolute, [ref]$uW) -or $uW.Scheme -notin @('http', 'https')) { 'une adresse en http:// ou https:// est attendue' }
                                      elseif ($uW.UserInfo) { 'pas d''identifiant ni de mot de passe dans l''adresse' }
                                      else { '' }
                            $nomC = if ($rw.nom) { [string]$rw.nom } else { [string]$cmd.ip }
                            if ($refusW) { $Partage.Erreur = "$nomC, page web refusée : $refusW" }
                            elseif ($urlW -ne [string]$rw.pageWeb) {
                                $rw.pageWeb = $urlW
                                if ($rw.Contains('pageWebEtat')) { $rw.Remove('pageWebEtat') }
                                # sans surveillance, pas d'alerte : la désigner met la machine sous surveillance
                                if ($urlW -and -not $rw.surveille) { $rw.surveille = $true; $rw.surveilleManuel = $true }
                                $prochaineSondePages = [datetime]::MinValue   # lue tout de suite
                                $qui = if ($cmd.par) { " (par $(([string]$cmd.par).Trim()))" } else { '' }
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Action'; cible = [string]$cmd.ip; de = $null; vers = 'info'
                                        libelle = $(if ($urlW) { "$nomC : page web surveillée, $urlW$qui" } else { "$nomC : sa page web n'est plus surveillée$qui" }) })
                                & $sauverHotes
                            }
                        }
                        elseif ($cmd.type -eq 'horaires' -and $cmd.ip -and $hotes.Contains([string]$cmd.ip)) {
                            # Heures de service (05/11) : hors de ses heures, une machine
                            # éteinte n'ouvre pas d'alerte (Get-AlertesMachine)
                            $rh = $hotes[[string]$cmd.ip]
                            $nomC = if ($rh.nom) { [string]$rh.nom } else { [string]$cmd.ip }
                            $qui = if ($cmd.par) { " (par $(([string]$cmd.par).Trim()))" } else { '' }
                            if ($cmd.aucun) {
                                if ($rh.Contains('horaires')) { $rh.Remove('horaires') }
                                if ($rh.Contains('horsService')) { $rh.Remove('horsService') }
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$nomC : surveillée en permanence$qui"; categorie = 'Action'; cible = [string]$cmd.ip; de = $null; vers = 'info' })
                                & $sauverHotes
                            }
                            else {
                                $vh = ConvertTo-Horaires $cmd
                                if ($vh.erreur) { $Partage.Erreur = "Heures de service refusées : $($vh.erreur)" }
                                else {
                                    $rh.horaires = $vh
                                    & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$nomC : heures de service $(Format-Horaires $vh)$qui"; categorie = 'Action'; cible = [string]$cmd.ip; de = $null; vers = 'info' })
                                    & $sauverHotes
                                }
                            }
                        }
                        elseif ($cmd.type -eq 'acquitter' -and $cmd.id -and $alertes.Contains([string]$cmd.id)) {
                            # « j'ai vu, je m'en occupe » : l'alerte reste suivie mais cesse
                            # de peser sur l'état général, comme l'acquittement de Centreon
                            $ac = $alertes[[string]$cmd.id]
                            $par = if ($cmd.par) { ([string]$cmd.par).Trim() } else { '' }
                            $note = if ($cmd.note) { ([string]$cmd.note).Trim() } else { '' }
                            if ($par.Length -gt 60) { $par = $par.Substring(0, 60) }
                            if ($note.Length -gt 300) { $note = $note.Substring(0, 300) }
                            $acq = [ordered]@{ le = (Get-Date).ToString('o'); par = $par; note = $note }
                            if ($ac -is [System.Collections.IDictionary]) { $ac['acquitte'] = $acq }
                            else { $ac | Add-Member -NotePropertyName acquitte -NotePropertyValue $acq -Force }
                            $qui = if ($par) { " par $par" } else { '' }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$($ac.cibleNom) : alerte acquittée$qui"; categorie = 'Acquittement'; de = [string]$ac.gravite; vers = 'acquitte'; raison = [string]$ac.raison })
                            & $sauverAlertes
                        }
                        elseif ($cmd.type -eq 'desacquitter' -and $cmd.id -and $alertes.Contains([string]$cmd.id)) {
                            $ac = $alertes[[string]$cmd.id]
                            if ($ac -is [System.Collections.IDictionary]) { if ($ac.Contains('acquitte')) { $ac.Remove('acquitte') } }
                            else { $ac.PSObject.Properties.Remove('acquitte') }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$($ac.cibleNom) : acquittement retiré"; categorie = 'Acquittement'; de = 'acquitte'; vers = [string]$ac.gravite; raison = [string]$ac.raison })
                            & $sauverAlertes
                        }
                        elseif ($cmd.type -eq 'maintenance-ajouter') {
                            $v = ConvertTo-FenetreMaintenance $cmd
                            if ($v.erreur) { $Partage.Erreur = "Fenêtre de maintenance refusée : $($v.erreur)" }
                            else {
                                $v.par = if ($cmd.par) { ([string]$cmd.par).Trim() } else { '' }
                                for ($k = $maintenances.Count - 1; $k -ge 0; $k--) { if ([string]$maintenances[$k].id -eq $v.id) { $maintenances.RemoveAt($k) } }
                                $maintenances.Add($v)
                                & $sauverMaint
                                $joursTxt = (@($v.jours) | ForEach-Object { @('', 'lun', 'mar', 'mer', 'jeu', 'ven', 'sam', 'dim')[$_] }) -join ' '
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Fenêtre de maintenance « $($v.nom) » enregistrée ($joursTxt, $($v.debut)–$($v.fin))$(if ($v.par) { " par $($v.par)" })"; categorie = 'Maintenance'; de = $null; vers = 'info' })
                            }
                        }
                        elseif ($cmd.type -eq 'maintenance-supprimer' -and $cmd.id) {
                            for ($k = $maintenances.Count - 1; $k -ge 0; $k--) {
                                if ([string]$maintenances[$k].id -ne [string]$cmd.id) { continue }
                                $nomF = [string]$maintenances[$k].nom
                                $maintenances.RemoveAt($k)
                                & $sauverMaint
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Fenêtre de maintenance « $nomF » supprimée$(if ($cmd.par) { " par $($cmd.par)" })"; categorie = 'Maintenance'; de = $null; vers = 'info' })
                            }
                        }
                        elseif ($cmd.type -eq 'prix-kwh') {
                            # (ADRIA, 23/12) le prix du kWh, réglé dans la carte de la consommation du parc
                            $pxC = ConvertTo-PrixKwh $cmd.prix
                            if ($null -eq $pxC) { $cmdRefusee = $true }
                            elseif (-not $prixRegle -or [double]$prixRegle.prix -ne $pxC) {
                                $avantC = if ($prixRegle) { [double]$prixRegle.prix } else { [double](Get-ReglageEstimation 'prixKwh' $Config) }
                                $parC = if ($cmd.par) { ([string]$cmd.par).Trim() } else { '' }
                                $nouvC = Save-PrixKwh -Chemin $cheminPrixKwh -Prix $pxC -Par $parC
                                if ($nouvC) {
                                    $prixRegle = $nouvC; $enF = { param($x) ([double]$x).ToString('0.00###', [Globalization.CultureInfo]::InvariantCulture).Replace('.', ',') }
                                    & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Action'; de = $null; vers = 'info'
                                            libelle = "Prix du kWh : $(& $enF $pxC) € (avant : $(& $enF $avantC) €)$(if ($parC) { " — par $parC" })" })
                                }
                                else { $Partage.Erreur = 'Prix du kWh : écriture de donnees/prix-kwh.json impossible' }
                            }
                        }
                        elseif ($cmd.type -eq 'unifi-certificat') {
                            # (lot 277) le certificat du contrôleur UniFi a changé hors échéance (mise à jour du contrôleur) : accepté
                            # d'un clic depuis Réglages › Tâches planifiées — le prochain vu est retenu, la lecture repart aussitôt
                            $certUnifi = $null; $certUnifiRefuse = $false; & $sauverCertUnifi
                            $derniereUnifi = [datetime]::MinValue
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Contrôleur UniFi : nouveau certificat accepté$(if ($cmd.par) { " par $(([string]$cmd.par).Trim())" }) — il est retenu à la lecture qui suit"; categorie = 'Phare'; de = $null; vers = 'info' })
                        }
                        elseif ($cmd.type -eq 'journal' -and $cmd.jeton -and [string]$cmd.jeton -eq [string]$Partage.JetonInterne) {
                            # ligne déposée par le serveur web (connexions) : le jeton interne
                            # garantit qu'elle ne vient pas d'un client
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = [string]$cmd.libelle; categorie = [string]$cmd.categorie; de = $null; vers = $(if ($cmd.vers) { [string]$cmd.vers } else { 'info' }) })
                        }
                        # Traçabilité : quand la connexion par l'annuaire est active, le
                        # serveur web signe chaque commande du nom de l'exploitant. Les
                        # actions que leur gestionnaire ne journalise pas déjà nommément
                        # reçoivent ici leur ligne.
                        if ($cmd.par -and -not $cmdRefusee -and $cmd.type -in @('scan', 'stop-scan', 'pause-decouverte', 'surveiller', 'classer', 'renommer', 'epingler', 'renommer-site', 'localiser-site', 'oublier', 'oublier-lot')) {
                            $objet = if ($cmd.ip) { $c2 = [string]$cmd.ip; if ($hotes.Contains($c2) -and $hotes[$c2].nom) { "$($hotes[$c2].nom) ($c2)" } else { $c2 } } elseif ($cmd.cidr) { [string]$cmd.cidr } else { '' }
                            $quoi = switch ($cmd.type) {
                                'scan' { 'relevé lancé' } 'stop-scan' { 'relevé arrêté' } 'pause-decouverte' { $(if ($cmd.on) { 'découverte mise en pause' } else { 'découverte reprise' }) }
                                'surveiller' { $(if ($cmd.on) { 'mise sous surveillance' } else { 'retrait de la surveillance' }) }
                                'classer' { "classement : « $(if ($cmd.categorie) { $cmd.categorie } else { 'automatique' }) »" }
                                'renommer' { "renommage : « $($cmd.nom) »" } 'epingler' { $(if ($cmd.on) { 'épinglée' } else { 'désépinglée' }) }
                                'renommer-site' { "site renommé : « $($cmd.nom) »" } 'oublier' { 'oubliée' }
                                'oublier-lot' { "ménage : $(@($cmd.ips).Count) machine(s) absente(s) oubliée(s)" }
                                'localiser-site' { $(if ($cmd.adresse) { "site placé au « $($cmd.adresse) »" } elseif ($cmd.commune) { "site situé à « $($cmd.commune) »" } else { 'site retiré de la carte' }) }
                            }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$($cmd.par) : $quoi$(if ($objet) { " — $objet" })"; categorie = 'Action'; cible = [string]$cmd.ip; de = $null; vers = 'info' })
                        }
                        if ($cmd.recuTicks) { & $noterCommande $cmd }
                    } catch { $Partage.Erreur = "Commande invalide : $($_.Exception.Message)" }
                    # (lot 185) traitée (même refusée) : la prochaine publication le dira à la page
                    try { if ($cmd -and $cmd.seq -and [long]$cmd.seq -gt $seqTraitee) { $seqTraitee = [long]$cmd.seq } } catch {}
                }
                }
                . $traiterCommandes
                $commandesDebut = $nbCommandes
                # (lot 185) des commandes au début du tour : publiées tout de suite (l'état est celui, complet, du tour d'avant)
                if ($nbCommandes -gt 0 -and $publierEtat) { . $publierEtat }
                # (lot 149) le canal changé depuis la page : pris en compte dès ce tour
                if ([string]$Partage.Canal -ne [string]$canalTexte) { $canalTexte = [string]$Partage.Canal; . $appliquerCanal }
                # (lot 172) les réglages de GLPI changés depuis la page : appliqués dès ce tour, et l'inventaire relu bientôt
                if ([string]$Partage.Glpi -ne [string]$glpiTexte) {
                    $glpiTexte = [string]$Partage.Glpi; . $appliquerGlpi
                    $etatGlpi.actif = $glpiInventaire; $etatGlpi.url = $(if ($sGlpi) { [string]$sGlpi.url } else { '' })
                    if ($glpiInventaire) { $glpiInvProchain = (Get-Date).AddSeconds(20); $glpiFiches = @{} }
                }
                if ([string]$Partage.Acces -ne [string]$accesTexte) { $accesTexte = [string]$Partage.Acces; . $appliquerAcces }   # (lot 155)
                # (lot 151) la conservation changée depuis la page : un journal raccourci est élagué tout de suite
                if ([string]$Partage.Conservation -and [string]$Partage.Conservation -ne [string]$conservationTexte) {
                    $consA = $null; try { $consA = [string]$Partage.Conservation | ConvertFrom-Json -DateKind String } catch {}
                    if ($consA) {
                        $raccourci = [bool]($conservationTexte -and [int]$consA.journalJours -gt 0 -and ([int]$sRet.journalJours -eq 0 -or [int]$consA.journalJours -lt [int]$sRet.journalJours))
                        $sRet = [pscustomobject]@{ journalJours = [int]$consA.journalJours; historiqueJours = [int]$consA.historiqueJours }
                        if ([int]$consA.tuilesMo -ge 100) { $plafondTuilesMo = [int]$consA.tuilesMo; $tuilesProchain = $maintenant }
                        if ($raccourci) { $derniereRetention = [datetime]::MinValue }
                    }
                    $conservationTexte = [string]$Partage.Conservation
                }
                # (ADRIA, 09/12) une fréquence de tâche changée depuis la page : prise en compte aussitôt
                if ([string]$Partage.Cadences -ne [string]$cadencesTexte) { try { . $appliquerCadences } catch { $Partage.Erreur = "Fréquences des tâches : $($_.Exception.Message)" } }
                & $jalon 'commandes'

                # scans automatiques : enfiler les sous-réseaux dus
                if ($planif.actif -and -not $pauseDecouverte -and $maintenant -ge $prochainScanAuto) {
                    $prochainScanAuto = $maintenant.AddMinutes([double]$planif.toutesLesMinutes)
                    # (lot 264) deux fois par jour, les réseaux de téléphonie qui se sont mis à répondre
                    if (-not $Demo -and $maintenant -ge $prochaineSondeVoix) {
                        $prochaineSondeVoix = $maintenant.AddHours(12)
                        try { & $rattacherVoix; $dernierCalculInconnus = [datetime]::MinValue } catch { $Partage.Erreur = "Réseaux de téléphonie : $($_.Exception.Message)" }
                    }
                    # « annuaire » (ou liste vide) = tous les sous-réseaux de sites connus de l'AD,
                    # pour couvrir TOUT le parc et non une poignée de sous-réseaux figés.
                    $ciblesPlan = if ($Demo) { $sousReseauxLocaux }
                    else {
                        $conf = @(@($planif.sousReseaux) | Where-Object { $_ })
                        $base = if (($conf -contains 'annuaire') -or (-not $conf.Count)) {
                            # (sans les datacenters, 12/11 : un site repéré par son seul routeur, muet au ping)
                            if ($inventaire -and $inventaire.sites) { @($inventaire.sites | Where-Object { -not (($_.PSObject.Properties.Name -contains 'dc') -and $_.dc) } | ForEach-Object { [string]$_.cidr } | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+/\d+$' }) } else { @() }
                        }
                        else { @($conf | Where-Object { $_ -ne 'annuaire' }) }
                        # + les sous-réseaux rattachés (Wi-Fi…), absents de l'annuaire
                        # (sans les sites oubliés ni leurs sous-réseaux rattachés)
                        $oubliesPlan = @(& $reseauxOublies)
                        @($sousReseauxLocaux + $base + @($rattach.Keys)) | Where-Object { $_ -and $_ -notin $oubliesPlan } | Select-Object -Unique
                    }
                    $nbp = 0; foreach ($cp in $ciblesPlan) { $filePlan.Enqueue([string]$cp); $nbp++ }
                    if ($nbp) {
                        & $tacheDebut 'releve'   # (lot 178)
                        $tourDebut = $maintenant; $tourReseaux = 0; $tourHotes = 0
                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Tour de relevé lancé sur $nbp sous-réseau(x)"; categorie = 'Relevé'; de = $null; vers = 'info' })
                    }
                }
                # Un relevé DEMANDÉ À LA MAIN vient de se terminer : on diffère la
                # reprise de la rotation planifiée. Sans ce délai, le sous-réseau
                # suivant démarrait dans la seconde et remplaçait à l'écran le
                # résultat que l'exploitant venait de demander — il voyait ses
                # lignes disparaître sans comprendre pourquoi.
                if ($scan -and -not $scan.enCours -and -not $scanAuto -and -not $scan.repriseDifferee) {
                    $scan.repriseDifferee = $true
                    $reprisePlanA = $maintenant.AddMinutes(3)
                }
                # démarrer le prochain relevé en file si rien n'est en cours
                # (lot 186) … et seulement l'ouvrier du relevé repris : le sous-réseau qu'il vient de finir s'intègre d'abord
                if ((-not $scan -or -not $scan.enCours) -and -not $pauseDecouverte -and -not $ouvrierReleve.async -and
                    $filePlan.Count -gt 0 -and $maintenant -ge $reprisePlanA) {
                    $prochain = $filePlan.Dequeue()
                    # pas de ligne de journal ici : c'est le résumé de fin de tour qui compte
                    try { $scan = New-Decouverte -Cidr $prochain; $scan.auto = $true; $scanAuto = $true }
                    catch { $Partage.Erreur = "Scan auto invalide ($prochain) : $($_.Exception.Message)" }
                }

                # un pas de relevé par tour (reste réactif)
                # (lot 145) sauf dans un tour qui vient de traiter des commandes : il file vers la publication, et leur effet
                # se voit une à deux secondes plus tard au lieu de sept ; le relevé reprend au tour suivant (0,3 s après)
                # (lot 186) LE PAS DU RELEVÉ DANS SON OUVRIER : le tour lance le pas suivant et repart sans attendre le réseau
                # (2 à 7 s par pas : ping, ports, DNS, NetBIOS, sondes) ; un sous-réseau fini est intégré au tour où l'ouvrier le
                # rend. Un relevé arrêté (commande) laisse son pas en vol finir dans le vide ; le suivant attend l'ouvrier libre.
                $releveFini = $false
                if ($ouvrierReleve.async -and $ouvrierReleve.async.IsCompleted) {
                    $resR = & $reprendreOuvrier $ouvrierReleve
                    if ($resR -and $resR -is [System.Collections.IDictionary] -and $resR.erreur) { $Partage.Erreur = "Relevé : $($resR.erreur)" }
                    $scanW = $ouvrierReleve.scan; $ouvrierReleve.scan = $null
                    if ($scanW -and $scan -and [object]::ReferenceEquals($scanW, $scan) -and -not $scan.enCours -and $scan.index -ge $scan.adresses.Count) { $releveFini = $true }
                }
                if ($scan -and $scan.enCours) {
                    $etaitEnCours = $true
                    if (-not $ouvrierReleve.async) {
                        $null = $ouvrierReleve.ps.AddScript('param($s, $p, $i) $script:IdentificationActive = $i; Step-Decouverte -Scan $s -Ports $p -Taille 64', $false).AddArgument($scan).AddArgument([int[]]$portsScan).AddArgument($script:IdentificationActive)
                        $ouvrierReleve.async = $ouvrierReleve.ps.BeginInvoke(); $ouvrierReleve.scan = $scan; $ouvrierReleve.debut = $maintenant
                    }
                }
                if ($releveFini) {
                    if (-not $scan.enCours) {
                        $jsonR = (Format-Decouverte $scan | ConvertTo-Json -Depth 8 -Compress)
                        $Partage.Reseaux[$scan.cidr] = $jsonR
                        $resumeReseau[$scan.cidr] = @{ hotes = $scan.repondus; scanne = (Get-Date).ToString('o') }
                        try { $fR = Join-Path $dossierReseaux (($scan.cidr -replace '[^0-9]', '_') + '.json'); [IO.File]::WriteAllText("$fR.tmp", $jsonR); [IO.File]::Move("$fR.tmp", $fR, $true) }
                        catch { $Partage.Erreur = "Sauvegarde relevé : $($_.Exception.Message)" }
                        if ($scanAuto) { $tourReseaux++; $tourHotes += [int]$scan.repondus }
                        else { & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$($scan.cidr) : $($scan.repondus) hôte(s) relevé(s)"; categorie = 'Relevé'; de = $null; vers = 'info' }) }

                        # fusion dans le magasin de machines
                        # un sous-réseau rattaché (Wi-Fi…) est présenté sous son site principal
                        $cidrSite = if ($rattach.ContainsKey($scan.cidr)) { $rattach[$scan.cidr] } else { $scan.cidr }
                        $rattache = ($cidrSite -ne $scan.cidr)
                        $siteNom = $cidrSite
                        $st = $null
                        if ($inventaire -and $inventaire.sites) { $st = @($inventaire.sites | Where-Object { $_.cidr -eq $cidrSite }) | Select-Object -First 1; if ($st) { $siteNom = $st.nom } }
                        # (lot 102) hors inventaire, le nom choisi à la main (« LAN Serveurs ») plutôt que le sous-réseau brut
                        if (-not $st -and $renommages.Contains([string]$cidrSite) -and [string]$renommages[[string]$cidrSite].nom) { $siteNom = [string]$renommages[[string]$cidrSite].nom }
                        $maintenantIso = (Get-Date).ToString('o')
                        $vus = @{}
                        $estVoixR = [bool](& $estReseauTelephonie ([string]$scan.cidr))   # (lot 264)
                        $changeR = $false   # (lot 278) une machine nouvelle, ou qui change d'état : hotes.json est écrit tout de suite
                        foreach ($h in @($scan.hotes)) {
                            $vus[[string]$h.ip] = $true
                            # (lot 264) sur la téléphonie, une adresse de switch (.231…) est l'interface voix d'un switch déjà suivi
                            # sous son adresse à lui : pas une machine de plus
                            $finR = [int](([string]$h.ip) -split '\.')[3]
                            if ($estVoixR -and $null -ne $plageSw.debut -and $null -ne $plageSw.fin -and $finR -ge [int]$plageSw.debut -and $finR -le [int]$plageSw.fin) { continue }                            # surveillance d'office des serveurs — mais pas d'une simple page web ou d'un
                            # port de base de données hors des sous-réseaux de serveurs (une imprimante,
                            # une caméra : les surveiller produisait des alertes à chaque extinction)
                            if (-not $hotes.Contains([string]$h.ip)) { $hotes[[string]$h.ip] = [ordered]@{ ip = $h.ip; premierVu = $maintenantIso; surveille = ((Est-Serveur $h.type) -and -not (($h.type -in @('Serveur web', 'Base de donnees')) -and (& $horsZone $h.ip))) }; $changeR = $true }
                            $rec = $hotes[[string]$h.ip]
                            # un nom choisi à la main n'est jamais écrasé par un relevé :
                            # beaucoup d'équipements n'ont pas d'entrée DNS et c'est
                            # l'exploitant qui sait ce qu'ils sont
                            # Un relevé sans nom (pas de PTR, pas de NetBIOS : un switch)
                            # n'efface pas le nom appris autrement — sinon le sysName d'un
                            # switch disparaissait à chaque passage, et revenait à la mesure
                            # SNMP suivante : nom vide sur la fiche, une fois sur deux.
                            # (lot 73) … ni le nom du DNS ni le type déduit des ports pour la machine qui héberge Phare : elle
                            # sait qui elle est (« portail », « Routeur » : un ancien nom, une ancienne adresse MAC)
                            if (-not $rec.nomManuel -and $h.nom -and -not $rec.local) { $rec.nom = $h.nom }
                            $rec.services = $h.services
                            $rec.cidr = $scan.cidr; $rec.siteCidr = $cidrSite
                            if ($rattache -and -not $rattachAutres.ContainsKey([string]$scan.cidr)) { $rec.reseau = 'Wi-Fi' } elseif ($rec.Contains('reseau')) { $rec.Remove('reseau') }
                            if (-not $rec.local) { $rec.site = $siteNom }
                            if ([string]$rec.etatSource -eq 'unifi') {
                                # (10/11) Un appareil UniFi tient son état de son contrôleur : le
                                # relevé note seulement que son adresse a répondu. Sans cela, un
                                # switch qui avait perdu le contact avec le contrôleur — mais qui
                                # répondait encore — passait « rétabli » à chaque relevé, puis
                                # retombait deux minutes plus tard (quatre fois dans la nuit du 10/11).
                                $rec.ms = $h.ms; $rec.reponduLe = $maintenantIso
                            }
                            else { if ([string]$rec.etat -ne 'ok') { $changeR = $true }; $rec.etat = 'ok'; $rec.ms = $h.ms; $rec.dernierVu = $maintenantIso }
                            if ($rec.Contains('pingBloque')) { $rec.Remove('pingBloque') }   # il répond de nouveau au ping
                            # l'adresse suggère un rôle réseau : on sonde en SNMP dans tous les
                            # cas, mais le type n'est forcé que si rien de plus sûr ne le dit
                            $role = if ($estVoixR) { '' } else { & $roleReseauAdresse $h.ip $scan.cidr }   # (lot 264) pas de rôle d'après une adresse de téléphonie
                            # démenti par le contrôleur UniFi : seul sur sa prise, pas un switch
                            if ($role -in @('switch', 'maitre') -and $rec.Contains('pasUnSwitch')) { $role = '' }
                            if ($role) {
                                $rec.reseauPresume = $true; $rec.roleReseau = $role
                                # ce que l'exploitant a classé à la main commande aussi le
                                # COMPORTEMENT : on ne va pas sonder en SNMP un NAS déclaré NAS
                                # (un « ne plus surveiller » choisi par l'exploitant tient bon)
                                if (-not $rec.typeManuel) { if (-not $rec.surveilleManuel) { $rec.surveille = $true }; $rec.snmpPrefere = $true }
                            }
                            elseif ($rec.Contains('roleReseau')) { $rec.Remove('roleReseau'); $rec.reseauPresume = $false }
                            # Une machine qui porte un AGENT DE SUPERVISION est, par
                            # définition, destinée à être supervisée : quelqu'un l'y a
                            # installé pour cela. C'est ce qui rend l'ouverture par GPO
                            # effective toute seule — sans cette règle, il fallait cocher
                            # « surveiller » machine par machine après chaque déploiement.
                            # Un choix explicite de l'exploitant (`surveilleManuel`) reste
                            # souverain, y compris pour NE PAS surveiller.
                            if ($surveillerSiAgent -and -not $rec.surveilleManuel) {
                                $aAgent = $false
                                try { $aAgent = @($h.services | Where-Object { [int]$_.port -eq [int]$sAgent.port }).Count -gt 0 } catch {}
                                if ($aAgent -and -not $rec.surveille) {
                                    $rec.surveille = $true
                                    & $ajouter ([pscustomobject]@{ date = $maintenantIso; libelle = "$($(if ($h.nom) { $h.nom } else { $h.ip })) : agent de supervision détecté, mise sous surveillance"; categorie = 'Phare'; cible = [string]$h.ip; de = $null; vers = 'info' })
                                }
                            }
                            # Un hôte qui expose le port SNMP mérite d'être interrogé,
                            # même si rien ne le désigne comme équipement réseau : c'est
                            # ainsi qu'on identifie les onduleurs, les sondes et les
                            # cartes d'administration, qui ne se trahissent pas autrement.
                            if (-not $rec.typeManuel -and -not $rec.snmpPrefere -and -not $rec.local) {
                                $aSnmp = $false
                                try { $aSnmp = @($h.services | Where-Object { [int]$_.port -eq 161 }).Count -gt 0 } catch {}
                                if ($aSnmp) { $rec.snmpPrefere = $true; $rec.surveille = $true }
                            }
                            # ce que la machine a dit d'elle-même pendant le relevé (Sondes.ps1) :
                            # gardé d'un relevé à l'autre, une absence de réponse n'efface rien
                            foreach ($cp in 'smb', 'ubnt', 'web', 'bannieres') {   # (lot 104) + les bannières SSH/FTP/Telnet
                                $vp = $h.$cp
                                if ($null -ne $vp) { $vp.vu = $maintenantIso; $rec[$cp] = $vp }
                            }
                            if ($h.smb) { $wv = Get-WindowsParSmb $h.smb; if ($wv) { $rec.systemeSmb = $wv.libelle } }
                            if (@($h.fantomes).Count) { $rec.portsFantomes = @($h.fantomes) } elseif ($rec.Contains('portsFantomes')) { $rec.Remove('portsFantomes') }
                            if (-not $rec.typeManuel -and -not $rec.local) {
                                $snmpRec = if ($rec.Contains('snmp')) { $rec.snmp } else { $null }
                                $docRec = if ($refServeurs.ContainsKey([string]$h.ip)) { $refServeurs[[string]$h.ip] } else { $null }
                                $rec.type = Resolve-TypeHote -TypePorts ([string]$h.type) -Nom ([string]$rec.nom) -OsParNom $osAD -Snmp $snmpRec -RoleReseau $role -Documente $docRec -HorsZoneServeurs (& $horsZone $h.ip) `
                                    -Smb (Get-Preuve $rec 'smb') -Ubnt (Get-Preuve $rec 'ubnt') -Web (Get-Preuve $rec 'web') -Bannieres (Get-Preuve $rec 'bannieres') -Fabricant ([string]$rec.fabricant) -Mac ([string]$rec.mac)
                                # un équipement réseau reconnu (Ubiquiti en DHCP, hors de la convention
                                # .231-.237) est surveillé et interrogé en SNMP comme les autres switchs
                                # (lot 101) pas une borne du contrôleur UniFi : celui-ci décide de sa surveillance (Test-SurveillerParUbnt)
                                if (Test-SurveillerParUbnt $rec) { $rec.surveille = $true; $rec.snmpPrefere = $true }
                                & $surveillerSiAppelMalade $rec
                                if ($estVoixR) { $rec.type = & $typeVoix ([string]$h.ip) ([string]$rec.type) }   # (lot 264)
                            }
                            # (lot 264) rien n'y est surveillé d'office : l'autocom a déjà son contrôle (orange, jamais rouge), et une
                            # règle de pare-feu retirée ferait tomber quinze réseaux d'un coup
                            if ($estVoixR -and -not $rec.surveilleManuel) { $rec.surveille = $false }
                        }
                        $muets = [System.Collections.Generic.List[object]]::new()
                        foreach ($ipc in @($hotes.Keys)) {
                            $rc = $hotes[$ipc]
                            if ($rc.cidr -ne $scan.cidr -or $rc.local -or $vus.ContainsKey([string]$ipc)) { continue }
                            # Une machine SURVEILLÉE appartient au moniteur, qui exige
                            # plusieurs échecs confirmés avant de la déclarer injoignable.
                            # Le balayage, lui, ne ping qu'une fois et ratisse 254 adresses :
                            # le laisser trancher court-circuitait l'anti-rebond et créait
                            # des alertes qui se refermaient au cycle suivant.
                            if ($rc.surveille) { continue }
                            if ([string]$rc.etatSource -eq 'unifi') { continue }   # son état vient du contrôleur
                            $muets.Add($rc)
                        }
                        # muette au ping ne veut pas dire éteinte : un port TCP connu qui
                        # répond, et c'est elle (Find-PresentsSansPing, Collecte.ps1)
                        $presentsR = @{}
                        if ($muets.Count) { try { $presentsR = Find-PresentsSansPing -Recs $muets.ToArray() -EstDistant $horsZone } catch {} }
                        # (13/11, « moi je ping le 10.10.101.153 et 10.10.108.153 » — deux interfaces du routeur
                        # de la DG que le plan disait « ne répond pas ») Le balayage ne ping qu'UNE fois chaque
                        # adresse, parmi 254 : une machine qui répondait jusque-là et manque ce seul ping passait
                        # « injoignable » jusqu'au tour suivant — une quarantaine de minutes pendant lesquelles
                        # Phare la disait muette alors qu'elle répond. Avant de le dire, on la RAPPELLE, seule
                        # et sans hâte. Ne sont rappelées que celles qui répondaient encore au relevé précédent :
                        # quelques-unes par réseau, une seule fois chacune (ensuite elles sont dites injoignables).
                        $rappel = @{}
                        $aRappeler = @($muets | Where-Object { [string]$_.etat -eq 'ok' -and -not $presentsR.ContainsKey([string]$_.ip) } | Select-Object -First 40 | ForEach-Object { [string]$_.ip })
                        if ($aRappeler.Count -and -not $Demo) { try { $rappel = Test-PingMulti -Hotes $aRappeler -DelaiMs 1500 } catch { $rappel = @{} } }
                        foreach ($rc in $muets) {
                            $ipR = [string]$rc.ip
                            $avantR = [string]$rc.etat
                            if ($presentsR.ContainsKey($ipR)) { $rc.etat = 'ok'; $rc.ms = -1; $rc.dernierVu = $maintenantIso; $rc.pingBloque = [int]$presentsR[$ipR] }
                            elseif ($rappel -and $rappel.ContainsKey($ipR) -and [int]$rappel[$ipR] -ge 0) { $rc.etat = 'ok'; $rc.ms = [int]$rappel[$ipR]; $rc.dernierVu = $maintenantIso }
                            else { $rc.etat = 'injoignable' }
                            if ($avantR -ne [string]$rc.etat) { $changeR = $true }
                        }
                        # (lot 278) comme la salve de ping : écrit tout de suite si une machine est nouvelle ou change d'état, sinon au
                        # plus toutes les 5 minutes — un tour de relevé (111 réseaux, ~35 min toutes les 2 h) réécrivait les 5,5 Mo à
                        # chaque réseau, toutes les 30 s ; publié pour la page dans tous les cas
                        if ($changeR -or ((Get-Date) - $ecritureHotes.le).TotalMinutes -ge 5) { & $sauverHotes } else { & $publierMachines }
                        # fin du tour : une seule ligne de bilan, à la place des ~100 détaillées
                        if ($scanAuto -and $filePlan.Count -eq 0 -and $tourReseaux -gt 0) {
                            $duree = if ($tourDebut) { ' en ' + (Format-Duree $tourDebut $maintenant) } else { '' }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Tour de relevé terminé$duree : $tourReseaux sous-réseau(x), $tourHotes hôte(s) joignable(s)"; categorie = 'Relevé'; de = $null; vers = 'info' })
                            & $tacheFin 'releve' '' "$tourReseaux sous-réseaux, $tourHotes hôtes joignables"   # (lot 178)
                            $tourReseaux = 0; $tourHotes = 0; $tourDebut = $null
                        }
                    }
                }

                & $jalon 'relevé'; . $pointCommandes   # (lot 185)
                # (lot 145) les commandes arrivées pendant le relevé, traitées tout de suite : publiées à la fin de ce tour
                . $traiterCommandes
                if ($nbCommandes) { & $jalon 'commandes (pendant le relevé)' }
                # (lot 186) LA RELECTURE de l'annuaire (toutes les 30 min, 8 s mesurés) part dans son ouvrier ; la PREMIÈRE lecture,
                # elle, reste dans le tour : sans sites connus, tout le parc passerait pour « hors des sites » (lot 184). Ce qu'elle
                # rend est intégré, au tour où c'est prêt, par le même code qu'avant ($invPret).
                $invPret = $false
                if ($ouvrierAnnuaire -and $ouvrierAnnuaire.async) {
                    if ($ouvrierAnnuaire.async.IsCompleted -or ($maintenant - $ouvrierAnnuaire.debut).TotalMinutes -ge 5) {
                        $resA = $null
                        if ($ouvrierAnnuaire.async.IsCompleted) { $resA = & $reprendreOuvrier $ouvrierAnnuaire }
                        else {
                            try { $ouvrierAnnuaire.ps.Stop(); $ouvrierAnnuaire.ps.Dispose(); $ouvrierAnnuaire.rs.Dispose() } catch {}
                            $ouvrierAnnuaire = $null; $resA = @{ erreur = "l'annuaire ne répond plus (lecture abandonnée après 5 minutes)" }
                        }
                        $errAnnuaire = ''; $ordinateursAD = @()
                        if ($resA) {
                            if ($resA.erreur) { $Partage.Erreur = "Annuaire (LDAPS) : $($resA.erreur)"; $errAnnuaire = "LDAPS : $($resA.erreur)" }
                            if ($resA.inventaire) { $inventaire = $resA.inventaire }   # sans réponse : l'inventaire d'avant reste
                            $ordinateursAD = @($resA.ordinateurs | Where-Object { $_ })
                        }
                        try { Save-EmpreintesAnnuaire -Partage $Partage -Avant $nbEmpA } catch {}
                        $invPret = $true
                    }
                }
                elseif (-not $inventaire -or ($maintenant - $dernierInv).TotalSeconds -ge (& $cad 'phare:annuaire')) {   # (ADRIA, 09/12) 30 min, réglable
                    & $tacheDebut 'annuaire'; $errAnnuaire = ''   # (lot 178)
                    # L'annuaire par LDAPS dès qu'un compte de service est configuré :
                    # c'est la seule voie dans le conteneur, où l'ADSI de Windows
                    # n'existe pas. La liste des ordinateurs sert trois fois : le
                    # système de chaque machine, le parc, et le cycle de vie.
                    $ordinateursAD = @()
                    if ($ldapActif -and -not $Demo -and $inventaire) {
                        # (lot 186) une relecture : dans l'ouvrier de l'annuaire, le tour repart
                        if (-not $ouvrierAnnuaire) { $ouvrierAnnuaire = & $nouvelOuvrier @((Join-Path $Racine 'moteur\Sondes.ps1'), (Join-Path $Racine 'moteur\Collecte.ps1'), (Join-Path $Racine 'moteur\Annuaire.ps1')) }
                        $nbEmpA = $Partage.Empreintes.Count
                        $null = $ouvrierAnnuaire.ps.AddScript($script:TravailAnnuaire, $false).AddArgument($sAnn).AddArgument($Partage.Empreintes)
                        $ouvrierAnnuaire.async = $ouvrierAnnuaire.ps.BeginInvoke(); $ouvrierAnnuaire.debut = $maintenant
                        $dernierInv = $maintenant
                    }
                    elseif ($ldapActif -and -not $Demo) {
                        $nbEmp = $Partage.Empreintes.Count
                        try { $ordinateursAD = @(Get-OrdinateursAnnuaire -Parametres $sAnn -Empreintes $Partage.Empreintes) }
                        catch { $Partage.Erreur = "Annuaire (LDAPS) : $($_.Exception.Message)"; $errAnnuaire = "LDAPS : $($_.Exception.Message)" }
                        $inventaire = Get-InventaireLdap -Parametres $sAnn -Empreintes $Partage.Empreintes -Ordinateurs $ordinateursAD
                        try { Update-AutoritesAnnuaire -Parametres $sAnn -Empreintes $Partage.Empreintes } catch {}   # (lot 278)
                        Save-EmpreintesAnnuaire -Partage $Partage -Avant $nbEmp
                        $invPret = $true
                    }
                    else {
                        $inventaire = Get-InventaireAD -Demo:$Demo
                        if (-not $Demo) { try { $ordinateursAD = @(Get-OrdinateursAnnuaire -Parametres $null) } catch {} }
                        $invPret = $true
                    }
                }
                if ($invPret) {
                    if ($ordinateursAD.Count) { $cycleVie = Get-CycleVie -Ordinateurs $ordinateursAD -Maintenant $maintenant }
                    $dernierInv = $maintenant
                    & $tacheFin 'annuaire' $errAnnuaire "$(@($inventaire.sites).Count) sites, $(@($ordinateursAD).Count) ordinateurs"   # (lot 178)
                    # Les sites de config.json COMPLÈTENT l'annuaire (le DHCP connaît des
                    # établissements absents de l'AD), et le remplacent s'il est injoignable.
                    if (($Config.PSObject.Properties.Name -contains 'sites') -and @($Config.sites).Count) {
                        $connus = @{}
                        foreach ($sx in @($inventaire.sites)) { if ($sx.cidr) { $connus[[string]$sx.cidr] = $true } }
                        $ajouts = [System.Collections.Generic.List[object]]::new()
                        foreach ($sc in @($Config.sites)) {
                            if (-not $sc.cidr) { continue }
                            if ($connus.ContainsKey([string]$sc.cidr)) {
                                # (ADRIA, modification locale) un reseau declare qui existe aussi dans l'annuaire garde le batiment et le nom declares
                                $batC = if ($sc.PSObject.Properties.Name -contains 'batiment') { ([string]$sc.batiment).Trim() } else { '' }
                                foreach ($sx in @($inventaire.sites)) { if ([string]$sx.cidr -eq [string]$sc.cidr) { if ($batC) { $sx | Add-Member -NotePropertyName batiment -NotePropertyValue $batC -Force }; if ($sc.nom) { $sx | Add-Member -NotePropertyName nom -NotePropertyValue ([string]$sc.nom) -Force } } }
                                continue
                            }
                            $nomS = if ($sc.nom) { [string]$sc.nom } else { [string]$sc.cidr }
                            $typeS = if ($sc.type) { [string]$sc.type } else { 'site' }
                            # (lot 171) « batiment » : les réseaux d'un même bâtiment, réunis sur la carte quel que soit leur type
                $batS = if ($sc.PSObject.Properties.Name -contains 'batiment') { ([string]$sc.batiment).Trim() } else { '' }
                $ajouts.Add([pscustomobject]@{ code = [string]$sc.code; nom = $nomS; cidr = [string]$sc.cidr; type = $typeS; note = ''; batiment = $batS })
                        }
                        if ($ajouts.Count) { $inventaire.sites = @(@($inventaire.sites) + @($ajouts)) }
                        if (-not $inventaire.disponible) { $inventaire.message = 'Sites lus depuis config.json (annuaire indisponible)' }
                    }
                    # les sites ajoutés depuis Phare (05/11), comme ceux de config.json
                    foreach ($sa in @($sitesAjoutes.Values)) {
                        if ([string]$sa.type -ne 'site' -or -not $sa.cidr) { continue }
                        if (@($inventaire.sites | Where-Object { [string]$_.cidr -eq [string]$sa.cidr }).Count) { continue }
                        $inventaire.sites = @(@($inventaire.sites) + @([pscustomobject]@{ code = [string]$sa.code; nom = [string]$sa.nom; cidr = [string]$sa.cidr; type = 'site'; note = 'ajouté depuis Phare' }))
                    }
                    # les datacenters (12/11) : un site chacun, repéré par son routeur
                    foreach ($dcI in $datacenters) {
                        if (-not $dcI.cidr -or @($inventaire.sites | Where-Object { [string]$_.cidr -eq [string]$dcI.cidr }).Count) { continue }
                        $inventaire.sites = @(@($inventaire.sites) + @([pscustomobject]@{ code = [string]$dcI.code; nom = [string]$dcI.nom; cidr = [string]$dcI.cidr; type = 'datacenter'; note = "Datacenter $($dcI.role)"; dc = [string]$dcI.cle }))
                    }
                    # les sites oubliés par l'exploitant (établissements fermés) ne
                    # reviennent ni avec l'annuaire ni avec config.json
                    if ($sitesOublies.Count -and $inventaire.sites) { $inventaire.sites = @($inventaire.sites | Where-Object { -not $sitesOublies.Contains([string]$_.cidr) }) }
                    $connu24.Clear()
                    # L'annuaire vient d'être relu : il a réintroduit les anciens noms.
                    # Les renommages manuels reprennent la main par-dessus.
                    $null = & $appliquerNomsSites

                    # Remise en ordre. Les sites venus de config.json étaient ajoutés
                    # à la suite de ceux de l'annuaire et restaient en fin de liste :
                    # on retrouvait 28, 32, 48, 52, 53, 60 et 241 après 254.
                    # Tri par numéro d'établissement, puis par sous-réseau.
                    if ($inventaire.sites) {
                        $inventaire.sites = @($inventaire.sites | Sort-Object `
                            @{ Expression = {
                                    $n = 0
                                    if ([int]::TryParse([string]$_.code, [ref]$n)) { $n } else { [int]::MaxValue }
                                } }, `
                            @{ Expression = {
                                    try { ([string]$_.cidr -split '/')[0].Split('.') | ForEach-Object { '{0:000}' -f [int]$_ } | Join-String }
                                    catch { [string]$_.cidr }
                                } })
                    }
                    if (-not $Demo) {
                        if ($ordinateursAD.Count) { $osAD = ConvertTo-OsParNom -Ordinateurs $ordinateursAD }
                        else { try { $osAD = Get-OsParNomAD } catch {} }
                        # système et fin de support portés sur chaque machine connue
                        foreach ($rk in @($hotes.Values)) {
                            # (lot 117) sans nom à elle, celui de son bail DHCP (un poste du domaine y inscrit son nom complet)
                            $nomOs = Get-NomPourClassement $rk
                            if ($rk.local -or -not $nomOs) { continue }
                            $nk = ([string]$nomOs).ToLowerInvariant(); $va = $null
                            if ($osAD.ContainsKey($nk)) { $va = $osAD[$nk] } else { $ck = ($nk -split '\.')[0]; if ($osAD.ContainsKey($ck)) { $va = $osAD[$ck] } }
                            if (-not $va -or -not $va.os) { continue }
                            $bd = if ($va.build) { [int]$va.build } elseif ([string]$va.version -match '\((\d+)\)') { [int]$Matches[1] } else { 0 }
                            $fs = Get-FinSupportOs -Os ([string]$va.os) -Build $bd
                            $rk.systeme = [string]$va.os
                            if ($fs) { $rk.finSupport = $fs.ToString('yyyy-MM-dd') } elseif ($rk.Contains('finSupport')) { $rk.Remove('finSupport') }
                        }
                        # Reclassement de tout le magasin.
                        #
                        # Cette passe était conditionnée à la présence de l'annuaire
                        # (`if ($osAD.Count)`). Sous Linux, l'annuaire est hors de
                        # portée : la passe ne s'exécutait JAMAIS, et chaque machine
                        # gardait indéfiniment le type reçu lors de son dernier
                        # relevé. D'où des dizaines de routeurs .150 restés en
                        # « Machine Windows » malgré la correction du classement.
                        #
                        # Or c'est précisément sans annuaire qu'elle est la plus
                        # utile : le schéma documenté et la convention d'adressage
                        # deviennent alors les seules autorités. On la lance donc
                        # toujours — Resolve-TypeHote sait travailler sans annuaire.
                        $reclasse = $false
                        . $pointCommandes   # (lot 186) entre les deux passes sur toutes les machines (jamais au milieu d'une boucle)
                        foreach ($ipk in @($hotes.Keys)) {
                            $rk = $hotes[$ipk]
                            if ($rk.local) { continue }   # « Ce poste » garde son type
                            # le fabricant de sa carte réseau d'après l'adresse MAC (registre
                            # IEEE) quand le contrôleur UniFi ne l'a pas donné ; un téléphone
                            # reconnu à son fabricant ; un vieux Windows (7, 8, 2008, 2012) lu en
                            # SMB, qui ne reçoit plus de correctifs quelle que soit son édition
                            if ($rk.mac -and -not $rk.fabricant) { $fk = Get-FabricantMac ([string]$rk.mac); if ($fk) { $rk.fabricant = $fk; $reclasse = $true } }
                            # (lot 117) son bail DHCP : le fabricant de sa carte (Phare n'a pas la MAC des sites distants), le
                            # nom que l'appareil se donne, une MAC privée (Dhcp.ps1) — seulement quand des baux sont reçus
                            if ($null -ne $bauxDhcp) {
                                $bk = if ($bauxDhcp.parIp.ContainsKey([string]$ipk)) { $bauxDhcp.parIp[[string]$ipk] } else { $null }
                                if (Set-BailDhcp -Rec $rk -Bail $bk) { $reclasse = $true }
                            }
                            if (-not $rk.mobile -and [string]$rk.type -like 'Hote*' -and $rk.fabricant -and (Test-FabricantMobile ([string]$rk.fabricant))) { $rk.mobile = $true; $reclasse = $true }
                            if (-not $rk.finSupport -and [string]$rk.systemeSmb -match 'build (\d+)') {
                                $bSmb = [int]$Matches[1]
                                if ($bSmb -le 7601) { $rk.finSupport = '2020-01-14' } elseif ($bSmb -le 9600) { $rk.finSupport = '2023-10-10' }
                            }
                            # (lot 99) l'identité précise (« e-diatonis ASx P12 — annuaire téléphonique »,
                            # « Dahua — caméra IP »…), déduite des preuves déjà gardées : rien n'est sondé
                            # ici, et un classement manuel du type ne l'empêche pas (elle dit ce que
                            # l'équipement montre, pas la famille où l'exploitant l'a rangé)
                            try {
                                $idk = Get-IdentiteEquipement -Rec $rk
                                $nvId = if ($idk) { ConvertTo-Json -InputObject $idk -Compress -Depth 4 } else { '' }
                                $ancId = if ($rk.Contains('identite') -and $rk.identite) { ConvertTo-Json -InputObject $rk.identite -Compress -Depth 4 } else { '' }
                                if ($nvId -ne $ancId) {
                                    if ($idk) { $rk.identite = $idk } else { $rk.Remove('identite') }
                                    $reclasse = $true
                                }
                            } catch {}
                            if ($rk.typeManuel) { continue }   # classé à la main : on n'y touche pas
                            # le rôle se déduit de l'adresse : on le réévalue ici pour que les
                            # enregistrements déjà en base reçoivent la distinction switch maître
                            $roleK = & $roleReseauAdresse $rk.ip $rk.cidr
                            if ($roleK -in @('switch', 'maitre') -and $rk.Contains('pasUnSwitch')) { $roleK = '' }
                            if ($roleK) {
                                if ([string]$rk.roleReseau -ne $roleK) { $rk.roleReseau = $roleK; $reclasse = $true }
                                # le choix de l'exploitant prime : un routeur qu'il ne veut plus
                                # surveiller (lien coupé « normal ») n'y est pas remis d'office
                                $rk.reseauPresume = $true; $rk.snmpPrefere = $true
                                if (-not $rk.surveilleManuel) { $rk.surveille = $true }
                            }
                            elseif ($rk.Contains('roleReseau')) { $rk.Remove('roleReseau'); $rk.reseauPresume = $false; $reclasse = $true }
                            # on repart de l'empreinte de ports stockée, puis la hiérarchie
                            # de preuves tranche (SNMP > nom > schéma > annuaire > adresse > ports)
                            $portsSt = @()
                            if ($rk.services) { try { $portsSt = @($rk.services | ForEach-Object { [int]$_.port }) } catch { $portsSt = @() } }
                            # Un relevé ANCIEN (d'avant l'étalonnage des sous-réseaux) porte les
                            # ports fantômes du pare-feu : on les retire, la fiche montre alors
                            # les vrais services sans attendre le prochain passage.
                            $reelsSt = @(Get-PortsReels -Ports $portsSt -Fantomes @() -Confirmes @())
                            if ($reelsSt.Count -lt $portsSt.Count) {
                                $rk.services = @($rk.services | Where-Object { [int]$_.port -in $reelsSt })
                                $rk.portsFantomes = @($portsSt | Where-Object { $_ -notin $reelsSt })
                                $reclasse = $true
                            }
                            # des ports, mais aucun réel : la machine répond au ping et n'offre rien d'autre
                            $base = if ($reelsSt.Count) { Get-TypeHote -Ports $reelsSt } elseif ($portsSt.Count) { 'Hote (ports fermes)' } else { [string]$rk.type }
                            $snmpK = if ($rk.Contains('snmp')) { $rk.snmp } else { $null }
                            $docK = if ($refServeurs.ContainsKey([string]$ipk)) { $refServeurs[[string]$ipk] } else { $null }
                            # un switch sans nom DNS se nomme dans son certificat (CN=SW3506, Avelgenwerzh, 02/11)
                            if (-not $rk.nom -and -not $rk.nomManuel -and $rk.Contains('web') -and $rk.web -and [string]$rk.web.certSujet -match 'CN=(SW\d{3,})\b') { $rk.nom = $Matches[1]; $reclasse = $true }
                            # (lot 117) le nom de son bail DHCP compte aussi, à défaut du sien (conventions de nommage, annuaire)
                            $nt = Resolve-TypeHote -TypePorts $base -Nom (Get-NomPourClassement $rk) -OsParNom $osAD -Snmp $snmpK -RoleReseau $roleK -Documente $docK -HorsZoneServeurs (& $horsZone $ipk) `
                                -Smb (Get-Preuve $rk 'smb') -Ubnt (Get-Preuve $rk 'ubnt') -Web (Get-Preuve $rk 'web') -Bannieres (Get-Preuve $rk 'bannieres') -Fabricant ([string]$rk.fabricant) -Mac ([string]$rk.mac)
                            if ($prefixeVoix -and ([string]$ipk).StartsWith($prefixeVoix)) { $nt = & $typeVoix ([string]$ipk) ([string]$nt) }   # (lot 264)
                            # (10/11) Un appareil tenu par le contrôleur UniFi garde le type que le
                            # contrôleur lui donne. Déconnecté, son SNMP « UniFi » ne compte plus :
                            # cette passe le rangeait « Hôte Linux / SSH » d'après son seul port 22
                            # et lui retirait la surveillance — l'alerte d'un switch déconnecté se
                            # refermait toutes les 30 min, puis se rouvrait à la lecture suivante
                            # du contrôleur (quatre fois dans la nuit du 10/11, à Massé).
                            if ($nt -and $nt -ne $rk.type -and [string]$rk.etatSource -ne 'unifi') {
                                $etaitServeur = Est-Serveur ([string]$rk.type)
                                $rk.type = $nt; $reclasse = $true
                                & $surveillerSiAppelMalade $rk
                                # Une surveillance posée AUTOMATIQUEMENT sur la foi d'un type
                                # désormais démenti (« Serveur web » d'après les ports fantômes
                                # 80/443) est levée : ce poste éteint le soir n'est pas une panne.
                                # Tout autre motif de surveillance est respecté : choix de
                                # l'exploitant, épingle, schéma réseau, rôle réseau, SNMP, agent.
                                if ($etaitServeur -and -not (Est-Serveur $nt) -and $rk.surveille -and -not $rk.surveilleManuel -and -not $rk.epingle -and -not $roleK -and $null -eq $docK -and -not $rk.snmpPrefere) {
                                    $agentK = $false
                                    try { $agentK = @($rk.services | Where-Object { [int]$_.port -eq 12489 }).Count -gt 0 } catch {}
                                    if (-not $agentK) { $rk.surveille = $false }
                                }
                            }
                        }
                        if ($reclasse) { & $sauverHotes }
                    }
                }
                # le contrôleur UniFi, toutes les deux minutes
                # (lot 278) l'autorité des certificats LDAPS lue (ou changée), un certificat de contrôleur renouvelé et accepté : au journal
                try {
                    $autsT = [string]$Partage.Empreintes['*autorites']
                    if ($autsT -and $autsT -ne $autoritesVues) {
                        $autoritesVues = $autsT
                        $nomsT = @(foreach ($bT in ($autsT -split ';')) { if ($bT) { try { $xT = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new([Convert]::FromBase64String($bT)); "$($xT.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)) (jusqu'au $($xT.NotAfter.ToString('dd/MM/yyyy')))" } catch {} } }) | Select-Object -Unique
                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Phare'; de = $null; vers = 'info'
                                libelle = "Annuaire : autorité de certification lue — $($nomsT -join ', ') : un certificat de contrôleur de domaine renouvelé par elle sera accepté" })
                    }
                    $rnT = [string]$Partage.Empreintes['*renouvellement']
                    if ($rnT -and $rnT -ne $renouvVu) {
                        $renouvVu = $rnT; $pT = $rnT -split '\|'
                        $finT = try { ([datetimeoffset]::Parse($pT[5], [Globalization.CultureInfo]::InvariantCulture)).LocalDateTime.ToString('dd/MM/yyyy') } catch { '?' }
                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Phare'; de = $null; vers = 'info'
                                libelle = "Annuaire : le certificat LDAPS de $($pT[0]) a été renouvelé ($($pT[4]), valable jusqu'au $finT) — signé par l'autorité de l'annuaire, la nouvelle empreinte est retenue" })
                        try { Save-EmpreintesAnnuaire -Partage $Partage } catch {}
                    }
                } catch {}
                & $jalon 'annuaire'; . $pointCommandes   # (lot 185)
                if ($unifiActif) {
                    # (lot 186) la lecture du contrôleur part dans son ouvrier ; le tour traite ce qu'il a lu au tour où c'est prêt
                    if (-not $ouvrierUnifi) { $ouvrierUnifi = & $nouvelOuvrier @((Join-Path $Racine 'moteur\Unifi.ps1')) }
                    if ($ouvrierUnifi.async -and ($ouvrierUnifi.async.IsCompleted -or ($maintenant - $ouvrierUnifi.debut).TotalMinutes -ge 3)) {
                        if ($ouvrierUnifi.async.IsCompleted) { $resUnifi = & $reprendreOuvrier $ouvrierUnifi }
                        else {
                            # le contrôleur ne répond plus : la lecture est abandonnée, l'ouvrier refait sa session
                            try { $ouvrierUnifi.ps.Stop() } catch {}
                            try { $ouvrierUnifi.ps.Dispose(); $ouvrierUnifi.rs.Dispose() } catch {}
                            $ouvrierUnifi = & $nouvelOuvrier @((Join-Path $Racine 'moteur\Unifi.ps1'))
                            $resUnifi = @{ erreur = 'le contrôleur ne répond plus (lecture abandonnée après 3 minutes)' }
                        }
                        if (-not $resUnifi) { $resUnifi = @{ erreur = 'lecture du contrôleur sans résultat' } }
                        # (lot 277) le certificat que la lecture a vu : retenu la première fois, renouvelé à l'échéance, ou refusé
                        try {
                            $dcU = Update-CertificatUnifi -Retenu $certUnifi -Vu $resUnifi.cert
                            $certUnifiRefuse = ($dcU.quoi -eq 'refuse')
                            if ($dcU.quoi -in 'premier', 'renouvele') {
                                $certUnifi = $dcU.retenu; & $sauverCertUnifi
                                $finTxtU = try { ([datetimeoffset]::Parse([string]$certUnifi.fin, [Globalization.CultureInfo]::InvariantCulture)).LocalDateTime.ToString('dd/MM/yyyy') } catch { '?' }
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); categorie = 'Phare'; de = $null; vers = 'info'
                                        libelle = $(if ($dcU.quoi -eq 'premier') { "Contrôleur UniFi : son certificat est retenu ($([string]$certUnifi.sujet), valable jusqu'au $finTxtU) — un autre sera refusé avant l'envoi du compte" } else { "Contrôleur UniFi : certificat renouvelé à son échéance, le nouveau est retenu (valable jusqu'au $finTxtU)" }) })
                            }
                        } catch {}
                        & $lireUnifi
                        # (lot 288) les échecs de connexion Wi-Fi des sites lus cette fois
                        try {
                            if ($resUnifi.wifi -and $resUnifi.wifi.sites) {
                                foreach ($sW in @($resUnifi.wifi.sites.Keys)) { $echecsWifi[$sW] = @{ le = Get-Date; desc = [string]$resUnifi.wifi.sites[$sW].desc; clients = @($resUnifi.wifi.sites[$sW].clients) } }
                                $curseurWifi = [int]$resUnifi.wifi.curseur
                                . $majEchecsWifi
                            }
                            $etatUnifi.erreurWifi = [string]$resUnifi.erreurWifi
                        } catch { $etatUnifi.erreurWifi = "échecs de connexion Wi-Fi : $($_.Exception.Message)" }
                        & $tacheFin 'unifi' $(if ($etatUnifi.ok) { '' } else { [string]$etatUnifi.erreur }) "$([int]$etatUnifi.appareils) appareils, $([int]$etatUnifi.clientsWifi) clients Wi-Fi"
                    }
                    elseif (-not $ouvrierUnifi.async -and ($maintenant - $derniereUnifi).TotalSeconds -ge $unifiCadence) {
                        $derniereUnifi = $maintenant
                        & $tacheDebut 'unifi'   # (lot 178)
                        $avecClientsU = ((Get-Date) - $horlogeUnifi.clients).TotalSeconds -ge $unifiCadenceClients
                        $vlU = if ($etatUnifi.Contains('versionControleurLue')) { [string]$etatUnifi.versionControleurLue } else { '' }
                        $avecVersionU = (-not $vlU -or ((Get-Date) - [datetime]$vlU).TotalMinutes -ge 60)
                        if ($avecVersionU) { $etatUnifi.versionControleurLue = (Get-Date).ToString('o') }
                        $null = $ouvrierUnifi.ps.AddScript($script:TravailUnifi, $false).AddArgument((& $parametresUnifi)).AddArgument([bool]$avecClientsU).AddArgument([bool]$avecVersionU)   # (lot 277) + le certificat retenu
                        # (lot 288) les échecs Wi-Fi de TOUS les sites, toutes les 5 minutes (41 sites en 1,1 s mesurés le 22/12)
                        if ((Get-Date) -ge $wifiLuProchain) { $wifiLuProchain = (Get-Date).AddMinutes(5); $null = $ouvrierUnifi.ps.AddArgument([int]$curseurWifi).AddArgument(999) }
                        $ouvrierUnifi.async = $ouvrierUnifi.ps.BeginInvoke(); $ouvrierUnifi.debut = $maintenant
                    }
                }
                # (lot 179) la conformité Wi-Fi : la lecture du contrôleur (ouvrier de fond) chaque matin, ou sur « Relire
                # maintenant » ; le calcul quand une lecture arrive ou que le site modèle change
                if ($wifiActif) {
                    try {
                        if ($Partage.WifiRelire) { $Partage.WifiRelire = $false; if ($null -eq $wifiEnVol) { $wifiProchain = $maintenant } }
                        if ($null -eq $wifiEnVol -and $maintenant -ge $wifiProchain) {
                            $wifiProchain = $maintenant.Date.AddDays(1).AddHours(6).AddMinutes(30)
                            $psW = & $nouveauTravail $script:TravailLectureWifi
                            $null = $psW.AddArgument(@{ url = [string]$sUnifi.url; utilisateur = [string]$sUnifi.utilisateur; motDePasse = [string]$sUnifi.motDePasse
                                    empreinte = $(if ($certUnifi -and $certUnifi.empreinte) { [string]$certUnifi.empreinte } else { '' }); empreinteFin = $(if ($certUnifi -and $certUnifi.fin) { [string]$certUnifi.fin } else { '' }) })   # (lot 277)
                            $wifiEnVol = @{ ps = $psW; async = $psW.BeginInvoke(); echeance = $maintenant.AddMinutes(10) }
                        }
                        elseif ($wifiEnVol -and $wifiEnVol.async.IsCompleted) {
                            $rW = $null
                            try { $o = $wifiEnVol.ps.EndInvoke($wifiEnVol.async); if ($o -and $o.Count) { $rW = $o[0] } } catch {}
                            try { $wifiEnVol.ps.Dispose() } catch {}
                            $wifiEnVol = $null
                            if ($rW -and -not $rW.erreur -and @($rW.sites).Count) {
                                $wifiLecture = $rW; $wifiErreur = ''; $wifiARefaire = $true
                                try { [IO.File]::WriteAllText("$cheminWifiLecture.tmp", (ConvertTo-Json -InputObject $rW -Depth 40 -Compress)); [IO.File]::Move("$cheminWifiLecture.tmp", $cheminWifiLecture, $true) } catch {}
                            }
                            else { $wifiErreur = $(if ($rW -and $rW.erreur) { [string]$rW.erreur } else { 'aucune réponse du contrôleur' }); $wifiProchain = $maintenant.AddHours(1); $wifiARefaire = [bool]$wifiLecture }
                        }
                        elseif ($wifiEnVol -and $maintenant -gt $wifiEnVol.echeance) { try { $wifiEnVol.ps.Stop(); $wifiEnVol.ps.Dispose() } catch {}; $wifiEnVol = $null; $wifiErreur = 'lecture arrêtée : plus de 10 minutes'; $wifiProchain = $maintenant.AddHours(1) }
                        if ([string]$Partage.WifiModele -ne $wifiModele) { $wifiModele = [string]$Partage.WifiModele; $wifiARefaire = $true }
                        if ([string]$Partage.WifiSuivis -cne $wifiSuivis) { $wifiSuivis = [string]$Partage.WifiSuivis; $wifiARefaire = $true }
                        if ([string]$Partage.WifiAttendus -cne $wifiAttendus) { $wifiAttendus = [string]$Partage.WifiAttendus; $wifiARefaire = $true }   # (lot 200)
                        if ($wifiARefaire -and $wifiLecture) {
                            $wifiARefaire = $false
                            $attW = @{}; try { if ($wifiAttendus) { $attW = $wifiAttendus | ConvertFrom-Json -AsHashtable } } catch { $attW = @{} }; if ($null -eq $attW) { $attW = @{} }
                            $wifiConf = Get-ConformiteWifi -Lecture $wifiLecture -Modele $wifiModele -Suivis @($wifiSuivis -split "`n" | Where-Object { $_ }) -Attendus $attW
                            # (lot 202, « il ne me prend pas les valeurs quand je change ») le numéro du calcul : dans la signature, pour que la
                            # page relise le détail après CHAQUE recalcul (une valeur attendue choisie n'y figurait pas), et pour qu'elle le guette
                            $wifiNumCalcul++; $wifiConf.calcul = $wifiNumCalcul
                            # chaque site UniFi ↔ son site dans Phare, d'après l'adresse de ses bornes (l'encart de la carte)
                            $parSitePhare = [ordered]@{}
                            foreach ($sw in $wifiConf.sites) {
                                $nomsP = @(foreach ($ipW in @($sw.ips)) { if ($hotes.Contains([string]$ipW) -and [string]$hotes[[string]$ipW].site) { [string]$hotes[[string]$ipW].site } })
                                $sw.sitePhare = $(if ($nomsP.Count) { ($nomsP | Group-Object | Sort-Object Count -Descending | Select-Object -First 1).Name } else { '' })
                                if ($sw.sitePhare -and -not $parSitePhare.Contains($sw.sitePhare)) { $parSitePhare[$sw.sitePhare] = [ordered]@{ desc = $sw.desc; n = [int]$sw.nSuivis } }
                            }
                            $wifiConf.erreurLecture = $wifiErreur
                            $Partage.WifiConformite = ConvertTo-Json -InputObject $wifiConf -Depth 10 -Compress
                            $wifiResume = [ordered]@{ lu = $wifiConf.lu; modele = $wifiConf.modele; suivis = @($wifiConf.suivis); sites = $wifiConf.resume.sites; sitesAvecBornes = $wifiConf.resume.sitesAvecBornes; sitesEcarts = $wifiConf.resume.sitesEcarts
                                erreur = $wifiErreur; parSitePhare = $parSitePhare; sig = "$($wifiConf.lu)|$($wifiConf.modele)|$(@($wifiConf.suivis) -join ',')|$wifiErreur|$wifiNumCalcul" }
                        }
                        elseif ($wifiResume -and $wifiResume.erreur -ne $wifiErreur) { $wifiARefaire = $true }   # au tour suivant : le détail dit aussi l'échec
                    } catch { $Partage.Erreur = "Conformité Wi-Fi : $($_.Exception.Message)" }
                }
                # l'inventaire des postes dans GLPI (Glpi.ps1) : un ouvrier de fond toutes les
                # trois heures, qui ne recharge que les fiches modifiées depuis sa lecture précédente
                & $jalon 'UniFi'; . $pointCommandes   # (lot 185)
                if ($glpiInventaire) {
                    if ($null -eq $glpiInvEnVol -and $maintenant -ge $glpiInvProchain) {
                        $glpiInvProchain = $maintenant.AddSeconds((& $cad 'phare:glpi'))   # (ADRIA, 09/12) 3 h, réglable
                        $connus = @{}; foreach ($k in @($glpiFiches.Keys)) { $connus[$k] = $glpiFiches[$k].sig }
                        $psG = & $nouveauTravail $script:TravailInventaireGlpi
                        $null = $psG.AddArgument($sGlpi).AddArgument($connus)
                        $glpiInvEnVol = @{ ps = $psG; async = $psG.BeginInvoke(); echeance = $maintenant.AddMinutes(20) }
                    }
                    elseif ($glpiInvEnVol -and $glpiInvEnVol.async.IsCompleted) {
                        $rg = $null
                        try { $o = $glpiInvEnVol.ps.EndInvoke($glpiInvEnVol.async); if ($o -and $o.Count) { $rg = $o[0] } } catch {}
                        try { $glpiInvEnVol.ps.Dispose() } catch {}
                        $glpiInvEnVol = $null
                        if ($rg -and -not $rg.erreur) {
                            try {
                                $vusG = @{}
                                foreach ($c in @($rg.liste)) {
                                    $k = [string]$c.id; $vusG[$k] = $true
                                    if ($rg.details.ContainsKey($k)) { $glpiFiches[$k] = @{ sig = "$($c.date_mod)|$($c.last_inventory_update)"; fiche = (ConvertTo-FicheGlpi -Liste $c -Detail $rg.details[$k]) } }
                                    # (détail manqué cette fois : signature vide, il sera relu au prochain tour)
                                    elseif (-not $glpiFiches.ContainsKey($k)) { $glpiFiches[$k] = @{ sig = ''; fiche = (ConvertTo-FicheGlpi -Liste $c -Detail $null) } }
                                }
                                foreach ($k in @($glpiFiches.Keys)) { if (-not $vusG.ContainsKey($k)) { $glpiFiches.Remove($k) } }
                                # (ADRIA, 23/12) les écrans reliés à chaque PC ; une lecture manquée garde ceux de la fois d'avant
                                if ($null -ne $rg.ecrans) { foreach ($k in @($glpiFiches.Keys)) { $glpiFiches[$k].fiche.ecrans = $(if ($rg.ecrans.ContainsKey($k)) { , [string[]]@($rg.ecrans[$k]) } else { , [string[]]@() }) } }
                                # les logiciels à risque de chaque poste (Securite.ps1, 03/11) ; une
                                # lecture des logiciels manquée garde ceux de la fois d'avant
                                if ($rg.logicielsOk) {
                                    # (ADRIA, 23/12) les programmes seulement, pas les paquets Windows du même nom, restés à une vieille version
                                    $glpiInstallations = Get-InstallationsReelles -Installations $rg.logiciels; $glpiCatalogue = @($rg.catalogue)
                                    $anaL = Get-AnalyseLogiciels -Installations $glpiInstallations -Anciens (Get-InventairesAnciens -Fiches $glpiFiches -Maintenant $maintenant)
                                    $etatSecurite.logiciels = @($anaL.resume)
                                    $etatSecurite.postesLogiciels = [int]$anaL.postes
                                    $etatSecurite.logicielsLus = $maintenant.ToString('o')
                                    foreach ($k in @($glpiFiches.Keys)) { $glpiFiches[$k].fiche.logiciels = $(if ($anaL.parPoste.ContainsKey($k)) { @($anaL.parPoste[$k]) } else { @() }) }
                                }
                                elseif ($rg.logicielsErreur) { & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = "Logiciels GLPI : $($rg.logicielsErreur)"; categorie = 'Phare'; de = $null; vers = 'info' }) }
                                if ($rg.versionGlpi) { $glpiVersion = [string]$rg.versionGlpi }
                        $glpiLuDepuisDemarrage = $true   # (lot 278) la veille peut partir : version et logiciels de GLPI sont connus
                                $fichesG = @{}; foreach ($k in @($glpiFiches.Keys)) { $fichesG[$k] = $glpiFiches[$k].fiche }
                                $etatGlpi.rapproches = Update-InventaireGlpi -Hotes $hotes -Fiches $fichesG -Maintenant $maintenant.ToString('o')

                                # (ADRIA, modification locale) les VM de chaque hyperviseur, d'après GLPI (moteur/VmGlpi.ps1) : chaque VM
                                # est rattachée à son hôte par son nom (hoteVm), l'hôte garde la liste (vmsGlpi) ; le schéma s'en sert
                                try {
                                    $idsV = @{}; foreach ($rV in @($hotes.Values)) { if ([string]$rV.type -eq 'Hyperviseur' -and $rV.Contains('glpi') -and $rV.glpi -and $rV.glpi.id) { $idsV[[string]$rV.ip] = [string]$rV.glpi.id } }
                                    if ($idsV.Count) {
                                        $caV = [string]$sGlpi.ca; if ($caV -and -not [IO.Path]::IsPathRooted($caV)) { $caV = Join-Path $Racine $caV }
                                        $resV = Get-VmHyperviseursGlpi -P $sGlpi -Ids $idsV -CaChemin $caV
                                        try { $resC = Get-CartesGlpi -P $sGlpi -Ids $idsV -CaChemin $caV; foreach ($ipC in @($resC.Keys)) { if ($hotes.Contains($ipC)) { $hotes[$ipC].cartesGlpi = @($resC[$ipC]) } } } catch {}   # (ADRIA) leurs cartes réseau
                                        if ($resV.Count) {
                                            # le nom court exact, sinon le nom « normalisé » : sans ponctuation ni « srv » — la VM
                                            # VSASRV-HYPERV-A de l'inventaire Hyper-V est la machine VSA-HYPERV-A du réseau
                                            $parNomV = @{}; $parNormV = @{}
                                            $normV = { param($x) ((([string]$x -split '\.')[0]).ToLowerInvariant() -replace '[^a-z0-9]', '') -replace 'srv', '' }
                                            foreach ($rV in @($hotes.Values)) {
                                                foreach ($nV in @([string]$rV.nom, [string]$rV.nomAdressage, $(if ($rV.Contains('smb') -and $rV.smb) { [string]$rV.smb.nom } else { '' }))) {
                                                    $cV = (($nV -split '\.')[0]).Trim().ToLowerInvariant(); if ($cV -and -not $parNomV.ContainsKey($cV)) { $parNomV[$cV] = [string]$rV.ip }
                                                    $zV = & $normV $nV; if ($zV.Length -ge 4 -and -not $parNormV.ContainsKey($zV)) { $parNormV[$zV] = [string]$rV.ip }
                                                }
                                            }
                                            # GLPI dit l'hôte de son dernier inventaire (hoteVmGlpi) ; la prise du switch, plus fraîche,
                                            # l'emporte (moteur/CartesServeurs.ps1) — une VM placée ainsi garde son hôte
                                            foreach ($rV in @($hotes.Values)) { if ($rV.Contains('hoteVmGlpi')) { $rV.Remove('hoteVmGlpi') }; if ($rV.Contains('hoteVm') -and [string]$rV['hoteVmSource'] -ne 'prise') { $rV.Remove('hoteVm'); if ($rV.Contains('hoteVmSource')) { $rV.Remove('hoteVmSource') } } }
                                            foreach ($ipH in @($resV.Keys)) {
                                                if (-not $hotes.Contains($ipH)) { continue }
                                                $hotes[$ipH].vmsGlpi = @($resV[$ipH])
                                                foreach ($vV in @($resV[$ipH])) {
                                                    $cV = (([string]$vV.nom -split '\.')[0]).Trim().ToLowerInvariant()
                                                    $ipV = if ($parNomV.ContainsKey($cV)) { $parNomV[$cV] } else { $zV = & $normV $vV.nom; if ($zV.Length -ge 4 -and $parNormV.ContainsKey($zV)) { $parNormV[$zV] } else { $null } }
                                                    if ($ipV -and $ipV -ne $ipH) { $hotes[$ipV].hoteVmGlpi = $ipH; if ([string]$hotes[$ipV]['hoteVmSource'] -ne 'prise') { $hotes[$ipV].hoteVm = $ipH; $hotes[$ipV].hoteVmSource = 'glpi' } }
                                                }
                                            }
                                        }
                                    }
                                } catch { $Partage.Erreur = "VM des hyperviseurs (GLPI) : $($_.Exception.Message)" }
                                # les postes que seul GLPI connaît (muets au ping), puis le
                                # système exact de chacun et la conformité du parc
                                $trouvesG = 0
                                try { $trouvesG = [int](& $decouvrirParGlpi $fichesG) } catch { $Partage.Erreur = "Postes trouvés par GLPI : $($_.Exception.Message)" }
                                if ($trouvesG) { $etatGlpi.rapproches = Update-InventaireGlpi -Hotes $hotes -Fiches $fichesG -Maintenant $maintenant.ToString('o') }
                                $etatGlpi.trouves = $trouvesG
                                & $appliquerSystemesGlpi
                                try { & $calculerConformite; $dernierConformite = $maintenant } catch {}
                                # (et la sécurité : le classement des sites compte les logiciels à risque)
                                try { & $calculerSecurite } catch {}
                                $etatGlpi.ordinateurs = $fichesG.Count
                                $blG = @($fichesG.Values | ForEach-Object { $_.bitlocker })
                                $etatGlpi.chiffres = @($blG | Where-Object { $_ -eq 'oui' }).Count
                                $etatGlpi.nonChiffres = @($blG | Where-Object { $_ -eq 'non' }).Count
                                $etatGlpi.partiels = @($blG | Where-Object { $_ -eq 'partiel' }).Count
                                # (12/11) les ordinateurs de GLPI que Phare n'a jamais vus (« j'ai que
                                # 372 PC ? ») : leur nombre par âge d'inventaire dans l'état, la liste à part
                                try {
                                    $absG = Get-AbsentsGlpi -Hotes $hotes -Fiches $fichesG -Placer $placerIp -ReseauxVpn $reseauxVpn -Maintenant $maintenant
                                    $Partage.GlpiAbsents = $absG | ConvertTo-Json -Depth 5 -Compress
                                    $etatGlpi.absents = [ordered]@{ calcule = $absG.calcule; total = $absG.total; doublons = $absG.doublons; ages = $absG.ages; ou = $absG.ou }
                                } catch { $Partage.Erreur = "Ordinateurs de GLPI jamais vus : $($_.Exception.Message)" }
                                $etatGlpi.ok = $true; $etatGlpi.erreur = $null; $etatGlpi.lu = $maintenant.ToString('o')
                                & $sauverHotes
                            }
                            catch { $etatGlpi.ok = $false; $etatGlpi.erreur = "Inventaire GLPI : $($_.Exception.Message)" }
                        }
                        else {
                            $msgG = "Inventaire GLPI : $(if ($rg) { $rg.erreur -replace '^GLPI\s*:?\s*' } else { 'aucune réponse' })"
                            if ($etatGlpi.erreur -ne $msgG) { & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = $msgG; categorie = 'Phare'; de = $null; vers = 'info' }) }
                            $etatGlpi.ok = $false; $etatGlpi.erreur = $msgG
                            $glpiInvProchain = $maintenant.AddMinutes(30)   # nouvel essai plus tôt
                        }
                    }
                    elseif ($glpiInvEnVol -and $maintenant -gt $glpiInvEnVol.echeance) { try { $glpiInvEnVol.ps.Stop(); $glpiInvEnVol.ps.Dispose() } catch {}; $glpiInvEnVol = $null }
                }
                # un même poste vu à plusieurs adresses n'a qu'une ligne, la plus récente
                # (Collecte.ps1) : au démarrage, puis toutes les cinq minutes. Seul le grand
                # ménage du premier passage va au journal, pas chaque portable qui bouge.
                & $jalon 'GLPI'; . $pointCommandes   # (lot 185)
                if (($maintenant - $dernierDoublons).TotalMinutes -ge 5) {
                    $dernierDoublons = $maintenant
                    try {
                        $fusionsP = @(Merge-DoublonsPostes -Hotes $hotes)
                        if ($fusionsP.Count) {
                            & $sauverHotes
                            if ($fusionsP.Count -ge 10) { & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = "$($fusionsP.Count) anciennes adresses de postes fondues dans la ligne actuelle du poste"; categorie = 'Phare'; de = $null; vers = 'info' }) }
                        }
                    }
                    catch { $Partage.Erreur = "Doublons de postes : $($_.Exception.Message)" }
                }
                # la conformité des postes (carte de l'accueil) et la sécurité, toutes les 10 minutes
                if (($maintenant - $dernierConformite).TotalMinutes -ge 10) {
                    $dernierConformite = $maintenant
                    try { & $calculerConformite } catch { $Partage.Erreur = "Conformité des postes : $($_.Exception.Message)" }
                    try { & $calculerSecurite } catch { $Partage.Erreur = "Sécurité : $($_.Exception.Message)" }
                }
                # les prises des bornes Wi-Fi (BPDU Guard) : toutes les 10 minutes, la
                # première fois 3 minutes après le démarrage (les switchs sont lus)
                # (lot 97) … puis toutes les 4 minutes pendant les 20 premières : les switchs se lisent les uns après les autres, et
                # les switchs « importants » (des bornes dessus) se déduisent de ces prises — 52 au lieu de 54, treize minutes
                # après le lot 96, faute de leurs ports encore lus
                $periodePrises = if (($maintenant - $debutImportance).TotalMinutes -lt 20) { 4 } else { 10 }
                if (($maintenant - $dernierPrises).TotalMinutes -ge $periodePrises) {
                    $dernierPrises = $maintenant
                    try { & $calculerPrisesBornes } catch { $Partage.Erreur = "Prises des bornes : $($_.Exception.Message)" }
                }
                & $jalon 'doublons, conformité, prises'; . $pointCommandes   # (lot 185)
                # --- sécurité (Securite.ps1, 03/11) : trois ouvriers de fond ---
                if ($veilleActive) {
                    # 1. la veille du CERT-FR, toutes les heures : les avis parus, puis le
                    #    rapprochement de tous (90 jours en cache) avec le catalogue du parc
                    if ($null -eq $veilleEnVol -and $maintenant -ge $veilleProchain -and (-not $glpiInventaire -or $glpiLuDepuisDemarrage -or ($maintenant - $demarrageCollecte).TotalMinutes -ge 30)) {
                        $veilleProchain = $maintenant.AddSeconds((& $cad 'phare:veille'))   # (ADRIA, 09/12) 1 h, réglable ; (lot 279) après GLPI
                        # (lot 279) le bilan des versions refait d'abord s'il ne connaît pas encore la version de GLPI qui vient d'être
                        # lue : le 11/12 à 16:49, la lecture de GLPI a libéré la veille avant que le bilan (refait chaque minute) ne
                        # la prenne — catalogue sans GLPI, avis de GLPI effacés, alerte « Conteneur glpi » refermée puis rouverte
                        if ($conteneursEtat -and [string]$bilanGlpiVersion -ne [string]$glpiVersion) {
                            try {
                                $versionsBilan = Get-BilanVersionsConteneurs -Etat $conteneursEtat -Lus $versionsLues -Fins $finsSupport -AvisParCle $avisConteneurs -Maintenant $maintenant -VersionsConnues @{ glpi = [string]$glpiVersion } -Scripts $scriptsConteneurs
                                $bilanGlpiVersion = [string]$glpiVersion
                                $versionsSigV = (@(foreach ($cV in @($versionsBilan.conteneurs)) { if ([string]$cV.etat -eq 'running') { foreach ($pV in @($cV.composants)) { if ($pV.v) { "$($cV.nom):$($pV.k)=$($pV.v)" } } } }) | Sort-Object) -join '|'
                            } catch {}
                        }
                        $relireKev = (-not $kevCache.lu) -or (-not $kevCache.produits.Count) -or (((Get-Date) - [datetime]$kevCache.lu).TotalHours -ge 20)
                        $vuniV = if ($etatUnifi.Contains('versionControleur')) { [string]$etatUnifi.versionControleur } else { '' }
                        $catV = @(Get-CataloguePourVeille -Hotes $hotes -LogicielsGlpi $glpiCatalogue -Installations $glpiInstallations -VersionsGlpi $glpiVersion -VersionUnifi $vuniV -Conteneurs @(Get-LogicielsConteneursVeille -Bilan $versionsBilan) -Autocoms @($autocoms.Values) -Anciens (Get-InventairesAnciens -Fiches $glpiFiches -Maintenant $maintenant))   # (lot 238) + les autocoms
                        $pV = @{ connus = @($veilleAvis.Keys); avis = @($veilleAvis.Values); catalogue = $catV; kev = $kevCache; relireKev = $relireKev; jours = 60
                            # (ADRIA, 23/12) un Mac ou un appareil mobile dans GLPI ? Sinon, ce qui ne vise qu'eux est ignoré
                            autresSystemes = [bool]@($glpiFiches.Values | Where-Object { $_.fiche -and [string]$_.fiche.os -match '(?i)mac ?os|os x|darwin|android|\bi(pad)?os\b' }).Count }
                        $psV = & $nouveauTravail $script:TravailVeille
                        $null = $psV.AddArgument($pV)
                        $veilleEnVol = @{ ps = $psV; async = $psV.BeginInvoke(); echeance = $maintenant.AddMinutes(15) }
                    }
                    elseif ($veilleEnVol -and $veilleEnVol.async.IsCompleted) {
                        $rv = $null
                        try { $o = $veilleEnVol.ps.EndInvoke($veilleEnVol.async); if ($o -and $o.Count) { $rv = $o[0] } } catch {}
                        try { $veilleEnVol.ps.Dispose() } catch {}
                        $veilleEnVol = $null
                        if ($rv) {
                            foreach ($av in @($rv.nouveaux)) { if ($av.ref) { $veilleAvis[[string]$av.ref] = $av } }
                            # (lot 151) gardés un an (avant : 90 jours) : un avis vaut tant qu'un équipement reste touché
                            $limV = (Get-Date).AddDays(-400)
                            foreach ($k in @($veilleAvis.Keys)) { try { if (([datetimeoffset]([string]$veilleAvis[$k].date)).LocalDateTime -lt $limV) { $veilleAvis.Remove($k) } } catch {} }
                            if (@($rv.nouveaux).Count) {
                                try { [IO.File]::WriteAllText("$cheminVeille.tmp", (@($veilleAvis.Values) | ConvertTo-Json -Depth 8 -AsArray)); [IO.File]::Move("$cheminVeille.tmp", $cheminVeille, $true) } catch {}
                            }
                            if ($rv.kev -and @($rv.kev.ids).Count) {
                                $kevCache = $rv.kev
                                try { [IO.File]::WriteAllText("$cheminKev.tmp", ($kevCache | ConvertTo-Json -Depth 4)); [IO.File]::Move("$cheminKev.tmp", $cheminKev, $true) } catch {}
                            }
                            # les équipements de chaque avis (03/11, « quand on clique dessus ») :
                            # reportés sur les machines (rec.failles) pour l'onglet Machines
                            # (« Avis : … ») et la fiche ; l'état n'en garde que le nombre
                            # (lot 118) les avis qui visent un logiciel de conteneur, par conteneur (avant que les cibles ne soient retirées)
                            try { $avisConteneurs = Get-AvisParConteneur $rv.concernes } catch { $Partage.Erreur = "Avis des conteneurs : $($_.Exception.Message)" }
                            try {
                                $parGlpiV = @{}
                                foreach ($rc in $hotes.Values) { if ($rc.Contains('glpi') -and $rc.glpi -and $rc.glpi.id) { $parGlpiV['g' + [string]$rc.glpi.id] = $rc } }
                                foreach ($rc in $hotes.Values) { if ($rc.Contains('failles')) { $rc.Remove('failles') } }
                                foreach ($av in @($rv.concernes)) {
                                    $vusAv = @{}
                                    foreach ($pr in @($av.produits)) {
                                        foreach ($c in @($pr.cibles)) {
                                            $idc = [string]$c.id
                                            # (lot 118) « c<conteneur>|<logiciel> » : la machine qui l'héberge
                                            $estConteneurV = $idc.StartsWith('c') -and $idc.Contains('|')
                                            $rc = if ($idc.StartsWith('g')) { $parGlpiV[$idc] } elseif ($estConteneurV) { $(if ($hotes.Contains($ipLocale)) { $hotes[$ipLocale] } else { $null }) } elseif ($idc.Length -gt 1 -and $hotes.Contains($idc.Substring(1))) { $hotes[$idc.Substring(1)] } else { $null }
                                            if (-not $rc -or $vusAv.ContainsKey([string]$rc.ip)) { continue }
                                            # (« a » : version inconnue, l'équipement est à vérifier — 06/11)
                                            $vusAv[[string]$rc.ip] = [bool]$c.a
                                            if (-not $rc.Contains('failles')) { $rc.failles = [System.Collections.Generic.List[object]]::new() }
                                            $rc.failles.Add([ordered]@{ ref = [string]$av.ref; p = $(if ($estConteneurV) { [string]$pr.produit + ' (conteneur ' + ($idc.Substring(1) -split '\|')[0] + ')' } else { [string]$pr.produit }); v = [string]$c.v; x = [bool]@($pr.exploitees).Count; a = [bool]$c.a })
                                        }
                                        if ($pr -is [System.Collections.IDictionary] -and $pr.Contains('cibles')) { $pr.Remove('cibles') }
                                    }
                                    $av.machines = $vusAv.Count
                                    $av.aVerifier = @($vusAv.Values | Where-Object { $_ }).Count
                                }
                                & $sauverHotes
                            }
                            catch { $Partage.Erreur = "Équipements des avis : $($_.Exception.Message)" }
                            $etatSecurite.veille = [ordered]@{ lu = $maintenant.ToString('o'); erreur = $rv.erreur; concernes = @($rv.concernes | Select-Object -First 40); avis = $veilleAvis.Count; kevLu = $kevCache.lu; kev = @($kevCache.ids).Count; ms = [int]$rv.ms; compares = [int]$rv.compares }
                            # (lot 151) le résultat de la veille, gardé sur disque : au redémarrage, les conteneurs retrouvent leurs
                            # avis tout de suite (avant, leurs alertes se fermaient le temps que la veille repasse — 4 à 7 min —
                            # puis se rouvraient : deux faux messages par conteneur à chaque redémarrage)
                            # (lot 278) + la version de GLPI que cette veille a comparée : relue au démarrage, avant la lecture de GLPI
                            try { [IO.File]::WriteAllText("$cheminVeilleDernier.tmp", ([ordered]@{ lu = $maintenant.ToString('o'); veille = $etatSecurite.veille; avisConteneurs = $avisConteneurs; glpiVersion = $glpiVersion } | ConvertTo-Json -Depth 12 -Compress)); [IO.File]::Move("$cheminVeilleDernier.tmp", $cheminVeilleDernier, $true) } catch {}
                        }
                    }
                    elseif ($veilleEnVol -and $maintenant -gt $veilleEnVol.echeance) { try { $veilleEnVol.ps.Stop(); $veilleEnVol.ps.Dispose() } catch {}; $veilleEnVol = $null }

                    # (lot 118) les fins de support publiques (endoflife.date), une fois par jour : pour juger les versions des conteneurs
                    if ($null -eq $finsEnVol -and $maintenant -ge $finsProchain) {
                        $finsProchain = $maintenant.AddHours(24)
                        $slugsF = @(@($script:LOGICIELS_CONTENEUR.Values | ForEach-Object { [string]$_.slug }) + 'docker-engine' | Where-Object { $_ } | Select-Object -Unique)
                        $psF = & $nouveauTravail $script:TravailFinsSupport
                        $depF = @{}; foreach ($eF in $script:LOGICIELS_CONTENEUR.GetEnumerator()) { if ($eF.Value.Contains('github')) { $depF[[string]$eF.Key] = [string]$eF.Value.github } }
                        $null = $psF.AddArgument($slugsF).AddArgument($script:URL_FINS).AddArgument($depF)
                        $finsEnVol = @{ ps = $psF; async = $psF.BeginInvoke(); echeance = $maintenant.AddMinutes(10) }
                    }
                    elseif ($finsEnVol -and $finsEnVol.async.IsCompleted) {
                        $rf = $null
                        try { $o = $finsEnVol.ps.EndInvoke($finsEnVol.async); if ($o -and $o.Count) { $rf = $o[0] } } catch {}
                        try { $finsEnVol.ps.Dispose() } catch {}
                        $finsEnVol = $null
                        if ($rf -and $rf.produits.Count) {
                            # ce qui n'a pas été relu cette fois garde sa dernière lecture
                            $anciens = Read-FinsSupport -Chemin $cheminFinsC -Livre $livreFinsC -Maintenant $maintenant
                            $prodF = [ordered]@{}
                            if ($anciens) { foreach ($kF in @($anciens.produits.Keys)) { $prodF[$kF] = $anciens.produits[$kF] } }
                            foreach ($kF in @($rf.produits.Keys)) { $prodF[$kF] = $rf.produits[$kF] }
                            try {
                                [IO.File]::WriteAllText("$cheminFinsC.tmp", (ConvertTo-Json -InputObject ([ordered]@{ source = 'endoflife.date'; lu = $rf.lu; produits = $prodF }) -Depth 6 -Compress))
                                [IO.File]::Move("$cheminFinsC.tmp", $cheminFinsC, $true)
                            } catch { $Partage.Erreur = "Fins de support : $($_.Exception.Message)" }
                            $versionsLuA = [datetime]::MinValue
                        }
                        else { $finsProchain = $maintenant.AddHours(6) }   # rien lu (Internet coupé ?) : nouvel essai dans six heures
                    }
                    elseif ($finsEnVol -and $maintenant -gt $finsEnVol.echeance) { try { $finsEnVol.ps.Stop(); $finsEnVol.ps.Dispose() } catch {}; $finsEnVol = $null; $finsProchain = $maintenant.AddHours(6) }

                    # (ADRIA, modification locale) les VM muettes au ping vues dans l'ARP des switchs, tous les quarts d'heure
                    if ($maintenant -ge $vmsArpProchain) {
                        $vmsArpProchain = $maintenant.AddMinutes(15)
                        try { if ($vmsArp.Count) { $null = & $decouvrirVmsArp } } catch { $Partage.Erreur = "VM muettes (ARP des switchs) : $($_.Exception.Message)" }
                    }
                    # (ADRIA, modification locale) les bornes FortiAP vues par le contrôleur Wi-Fi du FortiGate (moteur/FortiWifi.ps1),
                    # toutes les cinq minutes : nom, n° de série, modèle, micrologiciel, clients, temps de fonctionnement, processeur, mémoire
                    try {
                        if ($null -eq $fortiWifiEnVol -and $maintenant -ge $fortiWifiProchain) {
                            $fortiWifiProchain = $maintenant.AddMinutes(5)
                            $ciblesF = @(foreach ($rF in @($hotes.Values)) {
                                    if ($rF.local -or [string]$rF.etat -ne 'ok' -or -not $rF.Contains('snmp') -or -not $rF.snmp -or -not $rF.snmp.atteignable) { continue }
                                    if ("$($rF.snmp.sysDescr) $($rF.snmp.sysName)" -notmatch '(?i)forti') { continue }
                                    @{ ip = [string]$rF.ip; comm = (Get-CommunautePour -Enreg $rF -Communautes $commsSnmp) }
                                })
                            if ($ciblesF.Count) {
                                $psF = & $nouveauTravail $script:TravailFortiWifi
                                $null = $psF.AddArgument($ciblesF)
                                $fortiWifiEnVol = @{ ps = $psF; async = $psF.BeginInvoke(); echeance = $maintenant.AddMinutes(3) }
                            }
                        }
                        elseif ($fortiWifiEnVol -and $fortiWifiEnVol.async.IsCompleted) {
                            $resF = $null
                            try { $oF = $fortiWifiEnVol.ps.EndInvoke($fortiWifiEnVol.async); if ($oF -and $oF.Count) { $resF = $oF[0] } } catch {}
                            try { $fortiWifiEnVol.ps.Dispose() } catch {}
                            $fortiWifiEnVol = $null
                            if ($resF -is [System.Collections.IDictionary]) {
                                foreach ($ipF in @($resF.Keys)) {
                                    if (-not $hotes.Contains([string]$ipF)) { continue }
                                    $hF = $hotes[[string]$ipF]; $bF = $resF[$ipF]; $hF.forti = $bF
                                    # sa MAC (le FortiGate la connaît, pas Phare : la borne est dans un autre réseau), puis SA PRISE dans les
                                    # tables MAC des switchs — y compris une prise marquée « borne », qu'Update-Branchements écarte pour ne pas
                                    # y ranger les clients Wi-Fi : la prise la moins peuplée qui n'est pas une liaison montante
                                    if ($bF.mac) {
                                        if (-not $hF.mac) { $hF.mac = [string]$bF.mac }
                                        $candF = @(foreach ($swF in @($fdbSwitch.Keys)) {
                                                if (-not $detailSwitch.ContainsKey($swF) -or -not $fdbSwitch[$swF] -or -not $fdbSwitch[$swF].ContainsKey([string]$bF.mac)) { continue }
                                                $ixF = [string]$fdbSwitch[$swF][[string]$bF.mac]
                                                $pF = @($detailSwitch[$swF].sante | Where-Object { [string]$_.index -eq $ixF })[0]
                                                if ($pF -and -not $pF.uplink) { @{ ip = [string]$swF; p = $pF } }
                                            })
                                        $cF = @($candF | Sort-Object { [int]$_.p.macs } | Select-Object -First 1)[0]
                                        if ($cF) {
                                            $nomSwF = if ($hotes.Contains($cF.ip) -and $hotes[$cF.ip].nom) { [string]$hotes[$cF.ip].nom } else { [string]$cF.ip }
                                            $hF.branchement = [ordered]@{ switch = $nomSwF; switchIp = [string]$cF.ip; port = [string]$cF.p.nom; alias = [string]$cF.p.alias; partage = [int]$cF.p.macs; vitesse = $cF.p.vitesse; vu = $maintenant.ToString('o'); cache = $false; source = 'fortigate' }
                                        }
                                    }
                                }
                            }
                        }
                        elseif ($fortiWifiEnVol -and $maintenant -gt $fortiWifiEnVol.echeance) { try { $fortiWifiEnVol.ps.Stop(); $fortiWifiEnVol.ps.Dispose() } catch {}; $fortiWifiEnVol = $null }
                    } catch { $Partage.Erreur = "Bornes FortiAP : $($_.Exception.Message)" }

                    # 2. les versions de l'infrastructure, une fois par jour, sans compte
                    if ($null -eq $infraEnVol -and $maintenant -ge $infraProchain) {
                        $infraProchain = $maintenant.AddHours(24)
                        $ciblesI = @(foreach ($rI in @($hotes.Values)) {
                                if ($rI.local -or [string]$rI.etat -ne 'ok') { continue }
                                $tI = [string]$rI.type
                                $wI = if ($rI.Contains('web') -and $rI.web) { "$($rI.web.serveur) $($rI.web.certEmetteur) $($rI.web.certSujet)" } else { '' }
                                if ($tI -eq 'Interface de gestion' -and $wI -match 'iLO') { @{ ip = [string]$rI.ip; genre = 'ilo' } }
                                elseif ($tI -eq 'Hyperviseur' -or $wI -match 'VMware|vcenter') { @{ ip = [string]$rI.ip; genre = 'vmware' } }
                                elseif ($tI -eq 'Pare-feu' -or ($tI -eq 'Routeur' -and "$($rI.nomAdressage) $(if ($rI.Contains('snmp') -and $rI.snmp) { $rI.snmp.sysDescr })" -match '(?i)forti')) { @{ ip = [string]$rI.ip; genre = 'fortigate'; comm = (Get-CommunautePour -Enreg $rI -Communautes $commsSnmp) } }
                            })
                        if ($ciblesI.Count) {
                            $psI2 = & $nouveauTravail $script:TravailVersionsInfra
                            $null = $psI2.AddArgument($ciblesI).AddArgument($commSnmp)
                            $infraEnVol = @{ ps = $psI2; async = $psI2.BeginInvoke(); echeance = $maintenant.AddMinutes(5) }
                        }
                    }
                    elseif ($infraEnVol -and $infraEnVol.async.IsCompleted) {
                        $ri = $null
                        try { $o = $infraEnVol.ps.EndInvoke($infraEnVol.async); if ($o -and $o.Count) { $ri = $o[0] } } catch {}
                        try { $infraEnVol.ps.Dispose() } catch {}
                        $infraEnVol = $null
                        if ($ri) {
                            foreach ($ipV in @($ri.Keys)) {
                                if (-not $hotes.Contains($ipV)) { continue }
                                $v = $ri[$ipV]
                                $vi = [ordered]@{ produit = [string]$v.produit; version = [string]$v.version; lu = $maintenant.ToString('o') }
                                foreach ($ch in 'build', 'complet', 'serveur', 'serie', 'erreur') { if ($v.Contains($ch) -and $v[$ch]) { $vi[$ch] = [string]$v[$ch] } }
                                $stI = Get-StatutInfra -Produit $vi.produit -Version $vi.version -Build $(if ($vi.Contains('build')) { [string]$vi.build } else { '' })
                                if ($stI) { $vi.gravite = $stI.gravite; $vi.raison = $stI.raison; $vi.cves = $stI.cves }
                                $hotes[$ipV].versionInfra = $vi
                            }
                            & $sauverHotes
                            try { & $calculerSecurite } catch {}
                        }
                    }
                    elseif ($infraEnVol -and $maintenant -gt $infraEnVol.echeance) { try { $infraEnVol.ps.Stop(); $infraEnVol.ps.Dispose() } catch {}; $infraEnVol = $null }

                    # 3. SMBv1 encore accepté, une fois par jour : une négociation seule
                    #    (Sondes.ps1), sur les machines qui ont répondu en SMB2
                    if ($null -eq $smb1EnVol -and $maintenant -ge $smb1Prochain) {
                        $smb1Prochain = $maintenant.AddHours(24)
                        $ipsS = @($hotes.Values | Where-Object { -not $_.local -and [string]$_.etat -eq 'ok' -and $_.Contains('smb') -and $_.smb } | ForEach-Object { [string]$_.ip })
                        if ($ipsS.Count) {
                            $psS = & $nouveauTravail 'param($Ips) [PhareSondes]::TesterSmb1Lot([string[]]$Ips, 2000, 12)'
                            $null = $psS.AddArgument($ipsS)
                            $smb1EnVol = @{ ps = $psS; async = $psS.BeginInvoke(); echeance = $maintenant.AddMinutes(10) }
                        }
                    }
                    elseif ($smb1EnVol -and $smb1EnVol.async.IsCompleted) {
                        $rs = $null
                        try { $o = $smb1EnVol.ps.EndInvoke($smb1EnVol.async); if ($o -and $o.Count) { $rs = $o[0] } } catch {}
                        try { $smb1EnVol.ps.Dispose() } catch {}
                        $smb1EnVol = $null
                        if ($rs) {
                            foreach ($k in @($rs.Keys)) { if ($hotes.Contains($k) -and [string]$rs[$k] -in @('oui', 'non')) { $hotes[$k].smb1 = [string]$rs[$k] } }
                            & $sauverHotes
                            try { & $calculerSecurite } catch {}
                        }
                    }
                    elseif ($smb1EnVol -and $maintenant -gt $smb1EnVol.echeance) { try { $smb1EnVol.ps.Stop(); $smb1EnVol.ps.Dispose() } catch {}; $smb1EnVol = $null }

                    # 4. (lot 164) les communautés SNMP par défaut (public, private) encore acceptées, une fois par jour : une
                    #    requête GET en lecture seule, sur les équipements qui parlent SNMP (lus par Phare) et les imprimantes ;
                    #    une communauté que Phare emploie lui-même n'est pas testée
                    if ($null -eq $snmpDefProchain) {
                        # (lot 170) la date du dernier test enregistré (hotes.json) : un redémarrage ne le relance plus
                        $dernierD = @($hotes.Values | Where-Object { $_.Contains('snmpDefaut') -and $_.snmpDefaut -and $_.snmpDefaut.le } | ForEach-Object { ConvertTo-DateLue $_.snmpDefaut.le } | Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1)
                        $snmpDefProchain = if ($dernierD.Count) { ([datetime]$dernierD[0]).AddDays(7) } else { $maintenant.AddMinutes(15) }
                    }
                    if ($null -eq $snmpDefEnVol -and $maintenant -ge $snmpDefProchain) {
                        $snmpDefProchain = $maintenant.AddDays(7)
                        $aTester = @(@('public', 'private') | Where-Object { $cT = $_; -not @($commsSnmp | Where-Object { [string]$_.valeur -ceq $cT }).Count })
                        # (lot 170) sans les onduleurs : une carte APC signale chaque communauté refusée par un courriel
                        $ipsD = @($hotes.Values | Where-Object { -not $_.local -and [string]$_.etat -eq 'ok' -and [string]$_.type -ne 'Onduleur' -and (($_.Contains('snmpCommOk') -and $_.snmpCommOk) -or ($_.Contains('snmp') -and $_.snmp -and $_.snmp.atteignable) -or [string]$_.type -eq 'Imprimante') } | ForEach-Object { [string]$_.ip })
                        if ($aTester.Count -and $ipsD.Count) {
                            $psD = & $nouveauTravail $script:TravailSnmpDefaut
                            $null = $psD.AddArgument($ipsD).AddArgument([string[]]$aTester).AddArgument(900)
                            $snmpDefEnVol = @{ ps = $psD; async = $psD.BeginInvoke(); echeance = $maintenant.AddMinutes(90); n = $ipsD.Count }
                        }
                    }
                    elseif ($snmpDefEnVol -and $snmpDefEnVol.async.IsCompleted) {
                        $rd = $null
                        try { $o = $snmpDefEnVol.ps.EndInvoke($snmpDefEnVol.async); if ($o -and $o.Count) { $rd = $o[0] } } catch {}
                        try { $snmpDefEnVol.ps.Dispose() } catch {}
                        $nD = $snmpDefEnVol.n; $snmpDefEnVol = $null
                        if ($rd) {
                            $nOui = 0
                            foreach ($k in @($rd.Keys)) { if ($hotes.Contains($k)) { $hotes[$k].snmpDefaut = $rd[$k]; if ($rd[$k].public -or $rd[$k].private) { $nOui++ } } }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Sécurité : $nD équipement(s) testé(s) pour les communautés SNMP par défaut (public, private), $nOui les accepte(nt)"; categorie = 'Phare'; de = $null; vers = 'info' })
                            & $sauverHotes
                            try { & $calculerSecurite } catch {}
                        }
                    }
                    elseif ($snmpDefEnVol -and $maintenant -gt $snmpDefEnVol.echeance) { try { $snmpDefEnVol.ps.Stop(); $snmpDefEnVol.ps.Dispose() } catch {}; $snmpDefEnVol = $null }

                    # 4 bis. (lot 199, « on pourrait voir aussi le SNMPv3 ? » — l'inventaire d'abord) QUI PARLE DÉJÀ SNMPv3 : la
                    #    découverte v3 (sans utilisateur ni secret, lecture seule) des mêmes équipements que le test ci-dessus, une
                    #    fois par jour — 10 minutes après le démarrage si rien n'a encore été inventorié
                    if ($null -eq $snmpV3Prochain) {
                        $dernierV3 = @($hotes.Values | Where-Object { $_.Contains('snmpV3') -and $_.snmpV3 -and $_.snmpV3.le } | ForEach-Object { ConvertTo-DateLue $_.snmpV3.le } | Where-Object { $_ } | Sort-Object -Descending)
                        $snmpV3Prochain = if ($dernierV3.Count) { ([datetime]$dernierV3[0]).AddDays(1) } else { $maintenant.AddMinutes(10) }
                    }
                    if ($null -eq $snmpV3EnVol -and $maintenant -ge $snmpV3Prochain) {
                        $snmpV3Prochain = $maintenant.AddDays(1)
                        $ipsV3 = @($hotes.Values | Where-Object { -not $_.local -and [string]$_.etat -eq 'ok' -and [string]$_.type -ne 'Onduleur' -and -not ($_.Contains('unifi') -and $_.unifi) -and (($_.Contains('snmpCommOk') -and $_.snmpCommOk) -or ($_.Contains('snmp') -and $_.snmp -and $_.snmp.atteignable) -or [string]$_.type -eq 'Imprimante') } | ForEach-Object { [string]$_.ip })
                        if ($ipsV3.Count) {
                            $psV3 = & $nouveauTravail $script:TravailSnmpV3
                            $null = $psV3.AddArgument($ipsV3).AddArgument(1200)
                            $snmpV3EnVol = @{ ps = $psV3; async = $psV3.BeginInvoke(); echeance = $maintenant.AddMinutes(30); n = $ipsV3.Count }
                        }
                    }
                    elseif ($snmpV3EnVol -and $snmpV3EnVol.async.IsCompleted) {
                        $rV3 = $null
                        try { $o = $snmpV3EnVol.ps.EndInvoke($snmpV3EnVol.async); if ($o -and $o.Count) { $rV3 = $o[0] } } catch {}
                        try { $snmpV3EnVol.ps.Dispose() } catch {}
                        $nV3 = $snmpV3EnVol.n; $snmpV3EnVol = $null
                        if ($rV3) {
                            $leV3 = (Get-Date).ToString('o'); $nPrets = 0
                            foreach ($k in @($rV3.Keys)) { if ($hotes.Contains($k)) { $x3 = $rV3[$k]; $hotes[$k].snmpV3 = [ordered]@{ actif = [bool]$x3.actif; moteur = [string]$x3.moteur; fab = $x3.fab; le = $leV3 }; if ($x3.actif) { $nPrets++ } } }
                            & $ajouter ([pscustomobject]@{ date = $leV3; libelle = "Sécurité : $nV3 équipement(s) interrogés sur SNMPv3 (découverte, sans secret), $nPrets déjà prêt(s)"; categorie = 'Phare'; de = $null; vers = 'info' })
                            & $sauverHotes
                            try { & $calculerSecurite } catch {}
                        }
                    }
                    elseif ($snmpV3EnVol -and $maintenant -gt $snmpV3EnVol.echeance) { try { $snmpV3EnVol.ps.Stop(); $snmpV3EnVol.ps.Dispose() } catch {}; $snmpV3EnVol = $null }
                    # 5. (lot 165) les versions publiées de NSClient++, une fois par jour (six heures plus tard après un échec)
                    if ($null -eq $nscpEnVol -and $maintenant -ge $nscpProchain -and -not $Demo) {
                        $nscpProchain = $maintenant.AddHours(24)
                        $psV = & $nouveauTravail $script:TravailVersionsNscp
                        $nscpEnVol = @{ ps = $psV; async = $psV.BeginInvoke(); echeance = $maintenant.AddMinutes(2) }
                    }
                    elseif ($nscpEnVol -and $nscpEnVol.async.IsCompleted) {
                        $rv = $null
                        try { $o = $nscpEnVol.ps.EndInvoke($nscpEnVol.async); if ($o -and $o.Count) { $rv = $o[0] } } catch {}
                        try { $nscpEnVol.ps.Dispose() } catch {}
                        $nscpEnVol = $null
                        if ($rv -and $rv.ok) {
                            # (lot 166) une version nouvelle depuis la dernière lecture : une ligne au journal — une info, pas une alerte
                            $derAvant = @(ConvertTo-ListeNscp $script:NscpVersions | Sort-Object ver -Descending | Select-Object -First 1)
                            $script:NscpVersions = @($rv.versions)
                            $derApres = @(ConvertTo-ListeNscp $script:NscpVersions | Sort-Object ver -Descending | Select-Object -First 1)
                            if ($derAvant.Count -and $derApres.Count -and $derApres[0].ver -gt $derAvant[0].ver) {
                                $majN = $null; try { $majN = Get-MajNsclient -Hotes $hotes } catch {}
                                $libN = "NSClient++ $($derApres[0].v) publiée$(if ($derApres[0].le) { " le $($derApres[0].le.ToString('dd/MM/yyyy'))" })" +
                                    $(if ($derApres[0].secu) { " : version de sécurité$(if (@($derApres[0].cves).Count) { ' (' + (@($derApres[0].cves) -join ', ') + ')' }) — les agents plus anciens passent en alerte" }
                                      elseif ($majN -and $majN.n) { " : $($majN.n) agent(s) peuvent être mis à jour, sans faille connue dans leur version (Sécurité, la marche à suivre)" } else { '' })
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = $libN; categorie = 'Phare'; de = $null; vers = 'info' })
                            }
                            try { [IO.File]::WriteAllText("$cheminNscp.tmp", ([ordered]@{ lu = $maintenant.ToString('o'); versions = @($rv.versions) } | ConvertTo-Json -Depth 4)); [IO.File]::Move("$cheminNscp.tmp", $cheminNscp, $true) } catch {}
                            try { & $calculerSecurite } catch {}
                        }
                        else { $nscpProchain = $maintenant.AddHours(6) }
                    }
                    elseif ($nscpEnVol -and $maintenant -gt $nscpEnVol.echeance) { try { $nscpEnVol.ps.Stop(); $nscpEnVol.ps.Dispose() } catch {}; $nscpEnVol = $null; $nscpProchain = $maintenant.AddHours(6) }
                }
                # (lot 175) hors de « veilleActive » : rien ici ne touche le réseau local (jsDelivr et OSV seulement), ce qui permet de
                # l'éprouver sur une copie de démonstration (PHARE_BIB_ESSAI=1)
                if ($bibActive) {
                    # (lot 175) les BIBLIOTHÈQUES des conteneurs. jsDelivr reconnaît les fichiers JavaScript sans bandeau d'après leur
                    # empreinte (400 par tour, toutes les 10 minutes tant qu'il en reste ; une réponse est gardée) ; OSV dit les failles
                    # connues de chaque paquet (une fois par jour, et dès qu'un paquet nouveau paraît ; le détail : 300 par tour)
                    if ($null -eq $empJsEnVol -and $maintenant -ge $empJsProchain -and $bibLues) {
                        $empJsProchain = $maintenant.AddMinutes(10)
                        $demE = @(Get-EmpreintesADemander -Lus $bibLues -Cache $empJs -Maintenant $maintenant -Max 400)
                        if ($demE.Count) {
                            $psE = & $nouveauTravail $script:TravailEmpreintesJs
                            $null = $psE.AddArgument([string[]]$demE).AddArgument(120)
                            $empJsEnVol = @{ ps = $psE; async = $psE.BeginInvoke(); echeance = $maintenant.AddMinutes(8) }
                        }
                    }
                    elseif ($empJsEnVol -and $empJsEnVol.async.IsCompleted) {
                        $rE = $null
                        try { $o = $empJsEnVol.ps.EndInvoke($empJsEnVol.async); if ($o -and $o.Count) { $rE = $o[0] } } catch {}
                        try { $empJsEnVol.ps.Dispose() } catch {}
                        $empJsEnVol = $null
                        if ($rE) {
                            $empJsErreur = [string]$rE.erreur
                            if ((Merge-EmpreintesJs -Cache $empJs -Res $rE.res -Maintenant $maintenant) -gt 0) {
                                try { Save-CacheBibliotheques -Chemin $cheminEmpJs -Cache $empJs } catch { $Partage.Erreur = "Empreintes des bibliothèques : $($_.Exception.Message)" }
                                $bibARefaire = $true
                                if ($null -eq $osvEnVol) { $osvProchain = $maintenant }   # des paquets reconnus : leurs failles au tour suivant
                            }
                            if ($empJsErreur) { $empJsProchain = $maintenant.AddHours(1) }   # jsDelivr injoignable : on réessaie dans une heure
                        }
                    }
                    elseif ($empJsEnVol -and $maintenant -gt $empJsEnVol.echeance) { try { $empJsEnVol.ps.Stop(); $empJsEnVol.ps.Dispose() } catch {}; $empJsEnVol = $null; $empJsProchain = $maintenant.AddHours(1) }
    
                    if ($null -eq $osvEnVol -and $maintenant -ge $osvProchain -and $bibLues) {
                        $osvProchain = $maintenant.AddMinutes(30)
                        $rqO = Get-RequetesOsv -Lus $bibLues -Empreintes $empJs -Osv $osvBib -Maintenant $maintenant -EnMarche $bibEnMarche
                        if (@($rqO.cles).Count -or @($rqO.ids).Count) {
                            $psO = & $nouveauTravail $script:TravailFaillesOsv
                            $null = $psO.AddArgument([string[]]@($rqO.cles)).AddArgument([string[]]@($rqO.ids)).AddArgument(300)
                            $osvEnVol = @{ ps = $psO; async = $psO.BeginInvoke(); echeance = $maintenant.AddMinutes(20) }
                        }
                    }
                    elseif ($osvEnVol -and $osvEnVol.async.IsCompleted) {
                        $rO = $null
                        try { $o = $osvEnVol.ps.EndInvoke($osvEnVol.async); if ($o -and $o.Count) { $rO = $o[0] } } catch {}
                        try { $osvEnVol.ps.Dispose() } catch {}
                        $osvEnVol = $null
                        if ($rO) {
                            $osvErreur = [string]$rO.erreur
                            Merge-FaillesOsv -Cache $osvBib -Res $rO -Maintenant $maintenant
                            try { Save-CacheBibliotheques -Chemin $cheminOsv -Cache $osvBib } catch { $Partage.Erreur = "Failles des bibliothèques : $($_.Exception.Message)" }
                            $bibARefaire = $true
                            if ($osvErreur) { $osvProchain = $maintenant.AddHours(1) }
                            elseif (@($rO.details.Keys).Count -ge 300) { $osvProchain = $maintenant.AddMinutes(5) }   # des détails restent à lire
                        }
                    }
                    elseif ($osvEnVol -and $maintenant -gt $osvEnVol.echeance) { try { $osvEnVol.ps.Stop(); $osvEnVol.ps.Dispose() } catch {}; $osvEnVol = $null; $osvProchain = $maintenant.AddHours(1) }
                }
                & $jalon 'sécurité'; . $pointCommandes   # (lot 185)
                # Surveillance continue : le ping des machines surveillées (30 s) tourne en
                # tâche de fond. Il est LANCÉ EN FIN DE TOUR (voir plus bas, juste avant
                # l'attente) ; ici, on ne fait que reprendre ce qu'il a rendu.
                # Les transitions sont journalisées par le moteur d'alertes (plus bas).
                # la tâche a rendu (le collecteur est réveillé dès qu'elle finit, voir
                # l'attente en fin de tour) ; 90 s sans réponse : arrêtée, ping direct
                if ($pingEnVol -and ($pingEnVol.async.IsCompleted -or $maintenant -gt $pingEnVol.echeance)) {
                    $resP = $null
                    if ($pingEnVol.async.IsCompleted) {
                        try { $oP = $pingEnVol.ps.EndInvoke($pingEnVol.async); if ($oP -and $oP.Count) { $resP = $oP[0] } }
                        catch { $Partage.Erreur = "Ping de surveillance en tâche de fond : $($_.Exception.Message) — ping direct" }
                    }
                    else { try { $pingEnVol.ps.Stop() } catch {}; $Partage.Erreur = 'Ping de surveillance : la tâche de fond n''a pas rendu en 90 s — ping direct' }
                    try { $pingEnVol.ps.Dispose() } catch {}
                    # (lot 178) la fin, pour Réglages › Tâches planifiées
                    & $tacheFin 'surveillance' $(if ($resP -and $null -ne $resP.pings) { '' } elseif ($pingEnVol.async.IsCompleted) { 'rien rendu : ping direct au tour suivant' } else { 'pas de réponse en 90 s : ping direct' }) "$(@($pingEnVol.ips).Count) machine$(if (@($pingEnVol.ips).Count -gt 1) { 's' })"
                    if ($resP -and $null -ne $resP.pings) {
                        # (10/11) « dérangée » : un tour a démarré pendant qu'elle volait —
                        # ses temps d'aller-retour ont pu gonfler, ils ne comptent pas
                        $pingAIntegrer = @{ ips = $pingEnVol.ips; pings = $resP.pings; presents = $(if ($null -ne $resP.presents) { $resP.presents } else { @{} }); derange = [bool]$pingEnVol.derange }
                        $compteurPing.salves++; if ($pingEnVol.derange) { $compteurPing.derangees++ }
                        $Partage.Ping = [ordered]@{ le = (Get-Date).ToString('o'); ms = [int]((Get-Date) - $pingEnVol.debut).TotalMilliseconds; machines = @($pingEnVol.ips).Count
                            derangee = [bool]$pingEnVol.derange; salves = $compteurPing.salves; derangees = $compteurPing.derangees }
                    }
                    else {
                        if (-not $Partage.Erreur) { $Partage.Erreur = 'Ping de surveillance : la tâche de fond n''a rien rendu — ping direct' }
                        $pingParTravail = $false; $dernierMonitor = [datetime]::MinValue
                    }
                    $pingEnVol = $null
                }
                # (lot 288) le ping du parc a rendu (ou dépassé 25 s : arrêté, sa moitié attendra la suivante)
                if ($parcEnVol -and ($parcEnVol.async.IsCompleted -or (Get-Date) -gt $parcEnVol.echeance)) {
                    $resParc = $null
                    if ($parcEnVol.async.IsCompleted) { try { $oParc = $parcEnVol.ps.EndInvoke($parcEnVol.async); if ($oParc -and $oParc.Count) { $resParc = $oParc[0] } } catch {} }
                    else { try { $parcEnVol.ps.Stop() } catch {} }
                    try { $parcEnVol.ps.Dispose() } catch {}
                    & $tacheFin 'parc' $(if ($resParc -and $resParc.pings) { '' } else { 'pas de réponse en 25 s' }) "$(@($parcEnVol.ips).Count) machines"
                    if ($resParc -and $resParc.pings) {
                        $quandParc = Get-Date
                        foreach ($ipPa in $parcEnVol.ips) {
                            if (-not $hotes.Contains($ipPa)) { continue }
                            $msPa = $resParc.pings[$ipPa]
                            if (-not $echParc.ContainsKey($ipPa)) { $echParc[$ipPa] = [System.Collections.Generic.List[int]]::new() }
                            if ($null -ne $msPa -and $msPa -ge 0) { $echParc[$ipPa].Add([int]$msPa); $repondParc[$ipPa] = $quandParc }
                            else { $echParc[$ipPa].Add(-1) }
                        }
                    }
                    $parcEnVol = $null
                }
                if ($pingAIntegrer) {
                    $pingsM = $pingAIntegrer.pings; $presentsM = $pingAIntegrer.presents; $derangeP = [bool]$pingAIntegrer.derange
                    # une machine oubliée entre-temps n'est plus là : on la saute
                    $aVerifier = @(foreach ($ipP in $pingAIntegrer.ips) { if ($hotes.Contains($ipP)) { $hotes[$ipP] } })
                    $pingAIntegrer = $null
                    if ($aVerifier.Count) {
                        $ilYaUneHeure = $maintenant.AddHours(-1)
                        $etatChangeP = $false   # (lot 277) une machine a changé d'état : hotes.json est écrit tout de suite
                        foreach ($rec in $aVerifier) {
                            $msM = $pingsM[[string]$rec.ip]
                            # (10/11) un appareil UniFi déconnecté de son contrôleur garde l'état
                            # que le contrôleur lui donne : on note seulement que son adresse a
                            # répondu (au ping, ou sur son port SSH), rien d'autre
                            # (lot 263) encore connecté, et choisi pour la fenêtre de la télé : s'il ne répond plus au ping alors qu'il y
                            # répondait il y a moins de dix minutes, le contrôleur est relu tout de suite — au lieu d'attendre deux
                            # minutes —, et redemandé à chaque ping tant que ça dure. C'est toujours lui qui dit l'état.
                            if ([string]$rec.etatSource -eq 'unifi' -and [string]$rec.etat -ne 'injoignable') {
                                $ipU2 = [string]$rec.ip
                                if (($null -ne $msM -and $msM -ge 0) -or $presentsM.ContainsKey($ipU2)) { $pingUnifi[$ipU2] = Get-Date }
                                elseif ($pingUnifi.ContainsKey($ipU2) -and ((Get-Date) - $pingUnifi[$ipU2]).TotalMinutes -lt 10 -and ((Get-Date) - $derniereUnifi).TotalSeconds -ge 20) { $derniereUnifi = [datetime]::MinValue }
                                continue
                            }
                            if ([string]$rec.etatSource -eq 'unifi') {
                                if ($msM -ge 0 -or $presentsM.ContainsKey([string]$rec.ip)) { $rec.reponduLe = (Get-Date).ToString('o'); if ($msM -ge 0) { $rec.ms = $msM } }
                                continue
                            }
                            $avantEtat = [string]$rec.etat
                            # échantillon de latence (−1 = perte), résumé toutes les 5 min ;
                            # rien pour une machine qui ne répond qu'en TCP : pas de perte à compter
                            $ipL = [string]$rec.ip
                            $parTcp = -not ($msM -ge 0) -and $presentsM.ContainsKey($ipL)
                            if (-not $echLat.ContainsKey($ipL)) { $echLat[$ipL] = [System.Collections.Generic.List[int]]::new() }
                            # (une salve dérangée dit toujours si la machine répond, mais son
                            # temps de réponse n'est pas retenu : voir le lancement, en fin de tour)
                            if (-not $parTcp -and -not $derangeP) { $echLat[$ipL].Add($(if ($null -ne $msM -and $msM -ge 0) { [int]$msM } else { -1 })) }
                            if ($msM -ge 0) {
                                $rec.etat = 'ok'; $rec.ms = $msM; $rec.dernierVu = (Get-Date).ToString('o'); $rec.echecsPing = 0
                                if ($rec.Contains('pingBloque')) { $rec.Remove('pingBloque') }
                            }
                            elseif ($parTcp) {
                                $rec.etat = 'ok'; $rec.ms = -1; $rec.dernierVu = (Get-Date).ToString('o'); $rec.echecsPing = 0
                                $rec.pingBloque = [int]$presentsM[$ipL]
                            }
                            else {
                                # un échec ponctuel ne suffit pas : il faut N cycles
                                # consécutifs, chacun déjà confirmé par une seconde salve
                                $rec.echecsPing = [int]$rec.echecsPing + 1
                                if ($rec.echecsPing -ge [int]$sSurv.echecsAvantAlerte) { $rec.etat = 'injoignable'; $rec.ms = -1 }
                            }
                            # Instabilité : un hôte qui bascule sans arrêt n'est pas « en
                            # panne », sa liaison est mauvaise. On compte les bascules de
                            # l'heure écoulée pour pouvoir le DIRE, au lieu d'empiler des
                            # alertes qui se résolvent toutes seules.
                            if ($avantEtat -ne [string]$rec.etat) { $etatChangeP = $true }
                            if ($avantEtat -and $avantEtat -ne [string]$rec.etat) {
                                $hist = @()
                                if ($rec.Contains('bascules')) { $hist = @($rec.bascules) }
                                $hist += $maintenant.ToString('o')
                                $gardees = [System.Collections.Generic.List[string]]::new()
                                foreach ($b in $hist) {
                                    $d = ConvertTo-DateLue $b
                                    if ($null -ne $d -and $d -ge $ilYaUneHeure) { $gardees.Add($d.ToString('o')) }
                                }
                                while ($gardees.Count -gt 20) { $gardees.RemoveAt(0) }
                                $rec.bascules = @($gardees)
                            }
                            elseif ($rec.Contains('bascules')) {
                                # purge des bascules trop vieilles, même sans changement
                                $gardees = @(@($rec.bascules) | Where-Object { $d = ConvertTo-DateLue $_; $null -ne $d -and $d -ge $ilYaUneHeure })
                                if ($gardees.Count) { $rec.bascules = $gardees } else { $rec.Remove('bascules') }
                            }
                        }
                        # (lot 277) écrit sur disque si une machine a changé d'état, ou si la dernière écriture date de 5 minutes ;
                        # publié pour la page dans tous les cas
                        if ($etatChangeP -or ((Get-Date) - $ecritureHotes.le).TotalMinutes -ge 5) { & $sauverHotes } else { & $publierMachines }
                    }
                }

                & $jalon 'surveillance'; . $pointCommandes   # (lot 185)
                # nommage des hôtes restés anonymes
                #
                # Vingt-trois sous-réseaux n'ont pas de zone de résolution inverse dans
                # l'annuaire : aucun enregistrement PTR, donc aucun nom. Sous Windows la
                # pile basculait en silence sur NetBIOS et le trou ne se voyait pas ;
                # sous Linux il n'y a pas de repli, et des parcs entiers de postes
                # n'affichaient que leur adresse.
                #
                # On reprend donc les hôtes sans nom par petits lots, sans attendre un
                # nouveau relevé complet. Un hôte qui ne répond pas n'est réessayé qu'au
                # bout d'une heure : beaucoup ne répondront jamais (imprimantes, bornes,
                # machines sans NetBIOS) et il est inutile de les harceler.
                if (($maintenant - $dernierNommage).TotalSeconds -ge 180) {
                    $dernierNommage = $maintenant
                    $limiteNom = $maintenant.AddHours(-1)
                    $anonymes = @($hotes.Values | Where-Object {
                            -not $_.local -and $_.etat -eq 'ok' -and -not [string]$_.nom
                        } | Where-Object {
                            if (-not $_.nomTenteA) { return $true }
                            $d = ConvertTo-DateLue $_.nomTenteA
                            return ($null -eq $d -or $d -lt $limiteNom)
                        } | Select-Object -First 48)

                    if ($anonymes.Count) {
                        $horodate = (Get-Date).ToString('o')
                        $ipsAnon = @($anonymes | ForEach-Object { [string]$_.ip })

                        # d'abord l'annuaire, en parallèle
                        $tDns = @{}
                        foreach ($ip in $ipsAnon) { try { $tDns[$ip] = [System.Net.Dns]::GetHostEntryAsync($ip) } catch { $tDns[$ip] = $null } }
                        $vDns = @($tDns.Values | Where-Object { $_ })
                        if ($vDns.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll($vDns, 800) } catch {} }

                        $trouves = @{}
                        foreach ($ip in $ipsAnon) {
                            $t = $tDns[$ip]
                            if ($t -and $t.Status -eq 'RanToCompletion') {
                                try { $n = $t.Result.HostName; if ($n -and $n -ne $ip) { $trouves[$ip] = $n } } catch {}
                            }
                        }
                        # puis la machine elle-même, pour tout ce qui reste
                        $restants = @($ipsAnon | Where-Object { -not $trouves.ContainsKey($_) })
                        foreach ($kv in (Resolve-NomsNetBios -Adresses $restants).GetEnumerator()) { $trouves[$kv.Key] = $kv.Value }

                        $nommes = 0
                        foreach ($rec in $anonymes) {
                            $rec.nomTenteA = $horodate
                            $ip = [string]$rec.ip
                            if (-not $trouves.ContainsKey($ip)) { continue }
                            $rec.nom = $trouves[$ip]
                            if (-not $rec.nomManuel) { $rec.nomDetecte = $trouves[$ip] }
                            $nommes++
                        }
                        if ($nommes) {
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Nommage : $nommes machine(s) identifiée(s) sur $($anonymes.Count) sans nom"; categorie = 'Phare'; de = $null; vers = 'info' })
                            & $appliquerRoles
                            & $publierMachines
                        }
                        # (lot 277) un nom trouvé : écrit tout de suite ; sinon (seules les heures d'essai ont changé) au plus toutes les 5 minutes
                        if ($nommes -or ((Get-Date) - $ecritureHotes.le).TotalMinutes -ge 5) { & $sauverHotes } else { & $publierMachines }
                    }
                }

                & $jalon 'nommage'; . $pointCommandes   # (lot 185)
                # --- adresses MAC des machines Windows (NetBIOS) ---
                # C'est l'adresse MAC qu'on retrouve dans la table d'un switch pour
                # dire sur quel port une machine est branchée. NetBIOS la donne avec
                # le nom (identifiant d'unité de la réponse). Lots de 64, toutes les
                # 3 minutes ; un échec n'est réessayé qu'au bout d'un jour.
                if (-not $Demo -and ($maintenant - $dernierMac).TotalSeconds -ge 180) {
                    $dernierMac = $maintenant
                    $limiteMac = $maintenant.AddDays(-1)
                    $sansMac = @($hotes.Values | Where-Object {
                            -not $_.local -and $_.etat -eq 'ok' -and -not $_.mac -and [string]$_.type -match 'Windows|Controleur|Base de donnees|Serveur'
                        } | Where-Object {
                            if (-not $_.macTenteA) { return $true }
                            $d = ConvertTo-DateLue $_.macTenteA
                            return ($null -eq $d -or $d -lt $limiteMac)
                        } | Select-Object -First 64)
                    if ($sansMac.Count) {
                        $infosNb = Resolve-NetBiosInfos -Adresses @($sansMac | ForEach-Object { [string]$_.ip })
                        $horoMac = $maintenant.ToString('o')
                        foreach ($rm in $sansMac) {
                            $rm.macTenteA = $horoMac
                            $inf = $infosNb[[string]$rm.ip]
                            if ($inf -and $inf.mac) { $rm.mac = $inf.mac; if (-not $rm.fabricant) { $fm = Get-FabricantMac ([string]$inf.mac); if ($fm) { $rm.fabricant = $fm } } }
                            if ($inf -and $inf.nom -and -not [string]$rm.nom) { $rm.nom = $inf.nom; if (-not $rm.nomManuel) { $rm.nomDetecte = $inf.nom } }
                        }
                    }
                }

                & $jalon 'adresses MAC'; . $pointCommandes   # (lot 185)
                # --- latence des liaisons : résumé toutes les 5 minutes ---
                # Le moniteur pingue toutes les 30 s ; sur la fenêtre, on retient la
                # latence moyenne, la gigue (écart entre le plus lent et le plus
                # rapide) et les pertes. Une référence glissante, nourrie seulement
                # par les fenêtres normales, dit ce qui est « habituel » pour CE lien.
                if (($maintenant - $dernierLat).TotalMinutes -ge 5) {
                    $dernierLat = $maintenant
                    $pcConso = @{}; $pcEcrans = @{}; $pcVeille = @{}   # (ADRIA, 23/12) les PC allumés de cette fenêtre : nom -> W estimés, ses écrans, et s'il est en veille (un PC branché et en Wi-Fi compte une fois)
                    # (lot 288, « tous les équipements du parc ») l'historique de CHAQUE machine pinguée, plus seulement de
                    # quelques types ; et une fenêtre toute perdue s'écrit à 100 % de pertes : la coupure se voit sur la
                    # courbe (elle ne touche toujours pas à la référence du lien, ni à ses alertes)
                    foreach ($ipL in @($echLat.Keys)) {
                        $ech = $echLat[$ipL]; $echLat.Remove($ipL)
                        if (-not $hotes.Contains($ipL) -or $ech.Count -lt 3) { continue }
                        $rl = $hotes[$ipL]
                        $okL = @($ech | Where-Object { $_ -ge 0 })
                        if (-not $okL.Count) {   # tout perdu : c'est « injoignable », pas une latence
                            try { $vP = @{ 15 = 100 }; $wP = Get-PuissancePoste $rl $Config -Muet; if ($null -ne $wP) { $vP[48] = $wP; if ($wP) { $nP = $(if ($rl.nom) { ([string]$rl.nom -replace '\..*$', '').ToUpperInvariant() } else { $ipL }); $pcConso[$nP] = $wP; $pcVeille[$nP] = $true } }; $null = Add-PointColonnes -Dossier $dossierHisto -Ip $ipL -Valeurs $vP -Maintenant $maintenant } catch {}
                            continue
                        }
                        $perteL = [int][math]::Round((1 - $okL.Count / $ech.Count) * 100)
                        $moyL = [int][math]::Round(($okL | Measure-Object -Average).Average)
                        $gigL = [int](($okL | Measure-Object -Maximum).Maximum - ($okL | Measure-Object -Minimum).Minimum)
                        $precL = $rl.lien
                        $refL = if ($precL -and $null -ne $precL.ref) { [double]$precL.ref } else { [double]$moyL }
                        $degr = ($moyL -ge ($refL * 1.5 + 15)); $inst = ($gigL -ge 25); $pert = ($perteL -ge 10)
                        if (-not ($degr -or $inst -or $pert)) { $refL = $refL * 0.95 + $moyL * 0.05 }
                        $rl.lien = [ordered]@{
                            moy = $moyL; gigue = $gigL; perte = $perteL; ref = [math]::Round($refL, 1)
                            degradee = $(if ($degr) { [int]$precL.degradee + 1 } else { 0 })
                            instable = $(if ($inst) { [int]$precL.instable + 1 } else { 0 })
                            pertes = $(if ($pert) { [int]$precL.pertes + 1 } else { 0 })
                            vu = $maintenant.ToString('o')
                        }
                        try { $vP = @{ 13 = $moyL; 14 = $gigL; 15 = $perteL }; $wP = Get-PuissancePoste $rl $Config; if ($null -ne $wP) { $vP[48] = $wP; $nP = $(if ($rl.nom) { ([string]$rl.nom -replace '\..*$', '').ToUpperInvariant() } else { $ipL }); $pcConso[$nP] = $wP; $pcEcrans[$nP] = Get-EcransPoste $rl $Config; $pcVeille[$nP] = Test-PcEnVeille $rl -Repond }; $null = Add-PointColonnes -Dossier $dossierHisto -Ip $ipL -Valeurs $vP -Maintenant $maintenant } catch {}
                    }
                    # (lot 288) le ping du parc : historique seul. Latence = MÉDIANE (la boucle travaille pendant qu'il vole) ;
                    # une fenêtre toute perdue ne s'écrit que pour une machine qui a répondu depuis 24 h — un appareil que le
                    # serveur ne joint pas (réseau d'administration UniFi, poste éteint depuis des semaines) n'a pas de courbe
                    # à 100 % de pertes, il n'en a pas du tout
                    $limiteParc = $maintenant.AddHours(-24)
                    foreach ($ipPa in @($echParc.Keys)) {
                        $ech = $echParc[$ipPa]; $echParc.Remove($ipPa)
                        if (-not $hotes.Contains($ipPa) -or $ech.Count -lt 2) { continue }
                        $okPa = @($ech | Where-Object { $_ -ge 0 } | Sort-Object)
                        if (-not $okPa.Count) {
                            if ($repondParc.ContainsKey($ipPa) -and $repondParc[$ipPa] -ge $limiteParc) { try { $vP = @{ 15 = 100 }; $wP = Get-PuissancePoste $hotes[$ipPa] $Config -Muet; if ($null -ne $wP) { $vP[48] = $wP; if ($wP) { $nP = $(if ($hotes[$ipPa].nom) { ([string]$hotes[$ipPa].nom -replace '\..*$', '').ToUpperInvariant() } else { $ipPa }); $pcConso[$nP] = $wP; $pcVeille[$nP] = $true } }; $null = Add-PointColonnes -Dossier $dossierHisto -Ip $ipPa -Valeurs $vP -Maintenant $maintenant } catch {} }
                            continue
                        }
                        $milieu = [int][math]::Floor($okPa.Count / 2)
                        $medPa = if ($okPa.Count % 2) { $okPa[$milieu] } else { ($okPa[$milieu - 1] + $okPa[$milieu]) / 2 }
                        try { $vP = @{ 13 = [int][math]::Round($medPa); 14 = [int]($okPa[-1] - $okPa[0]); 15 = [int][math]::Round((1 - $okPa.Count / $ech.Count) * 100) }; $wP = Get-PuissancePoste $hotes[$ipPa] $Config; if ($null -ne $wP) { $vP[48] = $wP; $nP = $(if ($hotes[$ipPa].nom) { ([string]$hotes[$ipPa].nom -replace '\..*$', '').ToUpperInvariant() } else { $ipPa }); $pcConso[$nP] = $wP; $pcEcrans[$nP] = Get-EcransPoste $hotes[$ipPa] $Config; $pcVeille[$nP] = Test-PcEnVeille $hotes[$ipPa] -Repond }; $null = Add-PointColonnes -Dossier $dossierHisto -Ip $ipPa -Valeurs $vP -Maintenant $maintenant } catch {}
                    }
                    try { $consoDetail = Get-DetailConso -Postes $pcConso -Ecrans $pcEcrans -Veilles $pcVeille -Hotes @($hotes.Values) -Switchs $Partage.Switchs -Config $Config -Identite $identiteServeur -Maintenant $maintenant -Profil $profil; $null = Add-PointConso -Dossier $dossierHisto -Detail $consoDetail -Maintenant $maintenant } catch { $Partage.Erreur = "Consommation du parc : $($_.Exception.Message)" }
                    # les réponses de plus de deux jours sont oubliées (des adresses DHCP qui ne reviennent pas)
                    foreach ($ipPa in @($repondParc.Keys)) { if ($repondParc[$ipPa] -lt $maintenant.AddDays(-2)) { $repondParc.Remove($ipPa) } }
                }

                & $jalon 'latence'; . $pointCommandes   # (lot 185)
                # --- topologie et santé des ports (lecture profonde, 15 min par switch) ---
                if (-not $Demo) {
                    if ($topoEnVol.Count -lt 2) {
                        $enCoursT = @($topoEnVol | ForEach-Object { $_.ip })
                        $dusT = @($hotes.Values | Where-Object {
                                $_.surveille -and $_.etat -eq 'ok' -and [string]$_.type -eq 'Equipement reseau' -and $_.snmp -and $_.snmp.atteignable -and
                                ([string]$_.ip -notin $enCoursT) -and (-not $topoProchain.ContainsKey([string]$_.ip) -or $topoProchain[[string]$_.ip] -le $maintenant)
                            } | Select-Object -First (2 - $topoEnVol.Count))
                        foreach ($sw in $dusT) {
                            $ipT = [string]$sw.ip
                            $topoProchain[$ipT] = $maintenant.AddSeconds((& $cad 'phare:topologie'))   # (ADRIA, 09/12) 15 min, réglable
                            $psT = & $nouveauTravail $script:TravailTopologie
                            $null = $psT.AddArgument($ipT).AddArgument((Get-CommunautePour -Enreg $sw -Communautes $commsSnmp)).AddArgument(2500)
                            $topoEnVol.Add(@{ ip = $ipT; ps = $psT; async = $psT.BeginInvoke(); echeance = $maintenant.AddMinutes(3) })
                        }
                    }
                    $changeTopo = $false
                    for ($i = $topoEnVol.Count - 1; $i -ge 0; $i--) {
                        $w = $topoEnVol[$i]
                        if ($w.async.IsCompleted) {
                            $lec = $null
                            try { $o = $w.ps.EndInvoke($w.async); if ($o -and $o.Count) { $lec = $o[0] } } catch {}
                            try { $w.ps.Dispose() } catch {}
                            $topoEnVol.RemoveAt($i)
                            if ($lec -and $lec.atteignable -and $hotes.Contains($w.ip)) {
                                $rs = $hotes[$w.ip]
                                $g = Get-SanteSwitch -Lecture $lec -Prec $topoPrec[$w.ip] -Maintenant $maintenant -NomSwitch ([string]$rs.nom) -Reference $(if ($rs.Contains('vitessesRef')) { $rs.vitessesRef } else { $null })
                                # (lot 194, « le switch relié au routeur, pour tous les sites ») la MAC des routeurs, lue dans la
                                # table ARP du switch (sa passerelle) : Phare, dans un autre réseau, ne la voit pas lui-même ; avec
                                # la table d'adresses, elle donne la prise du routeur (Update-Branchements, plus bas). Seulement
                                # pour un routeur sans MAC, ou dont la MAC venait déjà de là (celle du contrôleur UniFi garde la main)
                                try {
                                    # (lot 195) ce que le switch a donné de sa table ARP : de quoi voir d'un coup d'œil qui ne la donne pas
                                    $hotes[$w.ip].arpLu = [ordered]@{ n = @($lec.arp.Keys).Count; le = $maintenant.ToString('o') }
                                    foreach ($ipA in @($lec.arp.Keys)) {
                                        if (-not $hotes.Contains([string]$ipA)) {
                                            # (ADRIA) une machine virtuelle (MAC Hyper-V, VMware) que Phare ne connaît pas : pour la découverte des VM muettes
                                            $macVa = ([string]$lec.arp[$ipA]).ToLowerInvariant()
                                            if ($macVa -match '^(00:15:5d|00:50:56|00:0c:29|00:05:69)') { $vmsArp[[string]$ipA] = $macVa }
                                            continue
                                        }
                                        $rA = $hotes[[string]$ipA]; $macA = [string]$lec.arp[$ipA]
                                        # (ADRIA, modification locale) TOUTES les machines, pas seulement les routeurs : la table ARP du switch
                                        # passerelle (le HPE 5130 : une adresse par machine de chaque VLAN) donne la MAC des machines des autres
                                        # réseaux, que Phare ne voit pas lui-même — Update-Branchements les place ensuite à leur prise
                                        if ($rA.local -or [string]$rA.mac -eq $macA) { continue }
                                        if ($rA.mac -and [string]$rA.macSource -ne 'arp') { continue }
                                        if ($rA.Contains('branchement')) { $rA.Remove('branchement') }   # un routeur remplacé : l'ancienne prise oubliée
                                        $rA.mac = $macA; $rA.macSource = 'arp'
                                        if (-not $rA.fabricant) { $fA = Get-FabricantMac $macA; if ($fA) { $rA.fabricant = $fA } }
                                        $changeTopo = $true
                                    }
                                } catch {}
                                if ($g) {
                                    $topoPrec[$w.ip] = $g.prec; $detailSwitch[$w.ip] = $g; $fdbSwitch[$w.ip] = $lec.fdb; $topoPrecSale = $true
                                    try { & $lienRouteur ([string]$w.ip) $g.sante $g.resume } catch {}   # (lot 191)
                                    $rs.portsResume = $g.resume
                                    $rs.vitessesRef = $g.reference
                                    if ($g.poe) { $rs.poe = $g.poe } elseif ($rs.Contains('poe')) { $rs.Remove('poe') }
                                    # un câble lent vers un appareil UniFi : c'est l'appareil qui le
                                    # dit (vitesse dont il est capable, port) — une alerte, pas deux
                                    $apHp = @(Get-AlertesPorts -Sante $g.sante -Poe $g.poe -Materiel $g.materiel | Where-Object {
                                            -not ($_.slug -like 'port-lent-*' -and $_.voisinIp -and $hotes.Contains([string]$_.voisinIp) -and $hotes[[string]$_.voisinIp].Contains('unifi')) })
                                    # les erreurs ou la négociation de la prise d'un simple poste : la
                                    # liste « Prises de postes instables », plus une alerte (05/11)
                                    $rs.alertesPorts = $apHp
                                    try {
                                        $brHp = (& $branchesDesSwitchs)[[string]$w.ip]
                                        $triHp = Split-AlertesPrises -Alertes $apHp -Ports $g.sante -Branches $brHp
                                        $rs.alertesPorts = @($triHp.alertes)
                                        if (@($triHp.postes).Count) { $rs.prisesPostes = @($triHp.postes) } elseif ($rs.Contains('prisesPostes')) { $rs.Remove('prisesPostes') }
                                        & $marquerPrisesPostes ([string]$w.ip) $g.sante $brHp
                                    } catch {}
                                    # Inventaire matériel. Une lecture qui n'a rien dit garde le
                                    # précédent : un modèle ou un numéro de série ne disparaît pas
                                    # parce qu'un paquet s'est perdu. Ce qui change vraiment (mise
                                    # à jour du logiciel, switch remplacé) va au journal.
                                    if ($g.materiel) {
                                        $avantM = if ($rs.Contains('materiel')) { $rs.materiel } else { $null }
                                        $nomJ = if ($rs.nom) { ([string]$rs.nom -split '\.')[0] } else { [string]$w.ip }
                                        if ($avantM -and $avantM.logiciel -and $g.materiel.logiciel -and [string]$avantM.logiciel -ne [string]$g.materiel.logiciel) {
                                            & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = "$nomJ : logiciel $($avantM.logiciel) → $($g.materiel.logiciel)"; categorie = 'Machine'; cible = [string]$w.ip; de = $null; vers = 'info' })
                                        }
                                        if ($avantM -and $avantM.serie -and $g.materiel.serie -and [string]$avantM.serie -ne [string]$g.materiel.serie) {
                                            & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = "$nomJ : numéro de série $($avantM.serie) → $($g.materiel.serie) (switch remplacé ?)"; categorie = 'Machine'; cible = [string]$w.ip; de = $null; vers = 'info' })
                                        }
                                        $rs.materiel = $g.materiel
                                    }
                                    if ($g.historique) { try { $null = Add-PointColonnes -Dossier $dossierHisto -Ip $w.ip -Valeurs $g.historique -Maintenant $maintenant } catch {} }
                                    $changeTopo = $true
                                }
                            }
                        }
                        elseif ($maintenant -gt $w.echeance) { try { $w.ps.Stop(); $w.ps.Dispose() } catch {}; $topoEnVol.RemoveAt($i) }
                    }
                    # (ADRIA, 16/12) les compteurs des switchs sur le disque, pour qu'un redémarrage n'efface plus les débits
                    if ($topoPrecSale -and ($maintenant - $topoPrecSauveA).TotalMinutes -ge 5) {
                        $topoPrecSale = $false; $topoPrecSauveA = $maintenant
                        try { & $sauverTopoPrec } catch { $Partage.Erreur = "Compteurs des switchs : $($_.Exception.Message)" }
                    }
                    if ($changeTopo) {
                        # (lot 240) l'adresse MAC des machines qu'on ne voit que de loin, apprise par leur nom d'usine ou leur marque
                        try { $null = Set-MacParNom -Hotes $hotes -Fdb $fdbSwitch -Details $detailSwitch } catch { $Partage.Erreur = "Adresses apprises par le nom : $($_.Exception.Message)" }
                        $null = Update-Branchements -Hotes $hotes -Fdb $fdbSwitch -Details $detailSwitch -Maintenant $maintenant

                        # (ADRIA, modification locale) les cartes réseau des serveurs, chacune à SA prise (moteur/CartesServeurs.ps1) :
                        # GLPI, les autres ports de la même carte, les membres d'agrégat LACP, le commutateur virtuel des hyperviseurs
                        try { $null = Update-CartesServeurs -Hotes $hotes -Fdb $fdbSwitch -Details $detailSwitch }
                        catch { $Partage.Erreur = "Cartes réseau des serveurs : $($_.Exception.Message)" }
                        # (lot 194) les routeurs viennent peut-être d'être placés : la prise du routeur de chaque switch, à jour
                        foreach ($kL in @($detailSwitch.Keys)) { if ($hotes.Contains($kL) -and $hotes[$kL].portsResume) { try { & $lienRouteur $kL $detailSwitch[$kL].sante $hotes[$kL].portsResume } catch {} } }
                        foreach ($k in @($detailSwitch.Keys)) {
                            $d = $detailSwitch[$k]
                            $Partage.Switchs[$k] = ([ordered]@{ ip = $k; resume = $d.resume; poe = $d.poe; materiel = $d.materiel; voisins = @($d.voisins); vlans = @($d.vlans | Where-Object { $_ }); ports = @($d.sante) } | ConvertTo-Json -Depth 6 -Compress)
                        }
                        # voisins LLDP dont l'adresse n'est pas dans l'inventaire : la carte
                        # d'accueil les liste ; le journal ne dit que les nouveaux
                        $voisinsInconnus = @(Get-VoisinsInconnus -Details $detailSwitch -Hotes $hotes)
                        # un voisin LLDP dans un réseau qu'aucun site ne couvre (05/11)
                        try { foreach ($vi in $voisinsInconnus) { & $noterHorsSite ([string]$vi.ip) 'lldp' ([string]$vi.siteCidr) '' ([string]$vi.nom) } } catch {}
                        $nouveauxV = @($voisinsInconnus | Where-Object { -not $voisinsSignales.ContainsKey([string]$_.ip) })
                        foreach ($vi in $nouveauxV) { $voisinsSignales[[string]$vi.ip] = $maintenant }
                        if ($nouveauxV.Count -and ($maintenant - $voisinsDepuis).TotalMinutes -ge 20) {
                            $nomsV = ($nouveauxV | Select-Object -First 3 | ForEach-Object { $(if ($_.nom) { "$($_.nom) ($($_.ip))" } else { [string]$_.ip }) }) -join ', '
                            $suiteV = if ($nouveauxV.Count -gt 3) { " et $($nouveauxV.Count - 3) autre(s)" } else { '' }
                            & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = "Vu par les switchs, jamais relevé : $nomsV$suiteV"; categorie = 'Relevé'; de = $null; vers = 'info' })
                        }
                        # une adresse entrée depuis dans l'inventaire n'est plus « signalée »
                        foreach ($kv in @($voisinsSignales.Keys)) { if ($hotes.Contains($kv)) { $voisinsSignales.Remove($kv) } }
                        & $publierMachines
                    }
                }

                # (lot 208) le détail des ports des switchs sur disque (relu au démarrage) : une copie, écrite d'un coup
                if (($maintenant - $dernierSwitchsDetail).TotalMinutes -ge 10) {
                    $dernierSwitchsDetail = $maintenant
                    try {
                        $copieSD = @{}; foreach ($kSD in @($Partage.Switchs.Keys)) { $copieSD[[string]$kSD] = [string]$Partage.Switchs[$kSD] }
                        $cheminSD = Join-Path $dossierDonnees 'switchs-detail.json'
                        [IO.File]::WriteAllText("$cheminSD.tmp", (ConvertTo-Json -InputObject $copieSD -Compress -Depth 2), [Text.UTF8Encoding]::new($false))
                        [IO.File]::Move("$cheminSD.tmp", $cheminSD, $true)
                    } catch {}
                }
                # (lot 194) le switch relié au routeur de chaque site, toutes les 5 minutes : un changement CONFIRMÉ (vu deux fois
                # de suite) est écrit au journal — « Site : le routeur est maintenant branché sur SW…, port … (avant : …) »
                if (($maintenant - $dernierLiensRouteurs).TotalMinutes -ge 5) {
                    $dernierLiensRouteurs = $maintenant
                    $lrChange = $false
                    $lrApprend = $true; try { $lrApprend = ($maintenant - [datetime]$liensRouteurs.debut).TotalHours -lt 6 } catch {}
                    $lrAnnonces = @{}   # (un routeur qui répond sur plusieurs VLAN, au Siège : une seule ligne par site et par changement)
                    # (lot 204) un routeur qui n'a plus de place (une MAC virtuelle placée à tort dans un autre site, oubliée) : son lien part
                    foreach ($kLR in @($liensRouteurs.liens.Keys)) { if ($hotes.Contains($kLR) -and -not $hotes[$kLR].branchement) { $liensRouteurs.liens.Remove($kLR); $lrChange = $true } }
                    $ilYa7j = $maintenant.AddDays(-7)
                    foreach ($rr in @($hotes.Values | Where-Object { [string]$_.type -eq 'Routeur' -and [string]$_.roleReseau -eq 'routeur' -and $_.branchement -and $_.branchement.switchIp })) {
                        $cleLR = [string]$rr.ip
                        $pLRn = [string]$rr.branchement.port
                        $valLR = "$([string]$rr.branchement.switchIp)|$pLRn"
                        $nomLR = "$([string]$rr.branchement.switch), $(if ($pLRn -match '^\d+$') { 'port ' })$pLRn"
                        $siteLR = if ($rr.site) { [string]$rr.site } else { $cleLR }
                        $pLR = $liensRouteurs.liens[$cleLR]
                        if (-not $pLR) { $liensRouteurs.liens[$cleLR] = @{ val = $valLR; nom = $nomLR; site = $siteLR; depuis = $maintenant.ToString('o'); candidat = ''; vus = @{ $valLR = $maintenant.ToString('o') } }; $lrChange = $true; continue }
                        # (lot 204) les places RETENUES ces 7 derniers jours : y revenir est un va-et-vient, pas un changement à annoncer
                        if (-not ($pLR.vus -is [System.Collections.IDictionary])) { $pLR.vus = @{}; if ($pLR.val) { $pLR.vus[[string]$pLR.val] = $maintenant.ToString('o') } }
                        foreach ($kV in @($pLR.vus.Keys)) { $dV = $null; try { $dV = [datetime]$pLR.vus[$kV] } catch {}; if (-not $dV -or $dV -lt $ilYa7j) { $pLR.vus.Remove($kV) } }
                        if ([string]$pLR.val -eq $valLR) {
                            $dVu = $null; if ($pLR.vus.ContainsKey($valLR)) { try { $dVu = [datetime]$pLR.vus[$valLR] } catch {} }
                            if (-not $dVu -or $dVu -lt $maintenant.AddHours(-1)) { $pLR.vus[$valLR] = $maintenant.ToString('o'); $lrChange = $true }   # (rafraîchi d'heure en heure)
                            if ($pLR.candidat) { $pLR.candidat = ''; $lrChange = $true }
                            continue
                        }
                        if ([string]$pLR.candidat -ne $valLR) { $pLR.candidat = $valLR; $lrChange = $true; continue }
                        $dejaVu = $pLR.vus.ContainsKey($valLR)
                        if (-not $lrApprend -and -not $dejaVu -and -not $lrAnnonces.ContainsKey("$siteLR|$valLR")) {
                            $lrAnnonces["$siteLR|$valLR"] = $true
                            & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = "$siteLR : le routeur est maintenant branché sur $nomLR (avant : $([string]$pLR.nom))"; categorie = 'Réseau'; de = $null; vers = 'info' })
                        }
                        $vusLR = $pLR.vus; $vusLR[$valLR] = $maintenant.ToString('o')
                        $liensRouteurs.liens[$cleLR] = @{ val = $valLR; nom = $nomLR; site = $siteLR; depuis = $maintenant.ToString('o'); candidat = ''; vus = $vusLR }; $lrChange = $true
                    }
                    if ($lrChange) { & $sauverLiensRouteurs }
                }

                & $jalon 'topologie'; . $pointCommandes   # (lot 185)
                # --- imprimantes : consommables, pages, erreurs (1 h par imprimante, 4 à la fois) ---
                # Toutes les imprimantes joignables, surveillées ou non : la commande
                # de toner concerne tout le parc. Les alertes, elles, ne sonnent que
                # pour les imprimantes surveillées (Get-AlertesMachine).
                if (-not $Demo -and $imprActif) {
                    if ($imprEnVol.Count -lt $imprConcurrence) {
                        $enCoursI = @($imprEnVol | ForEach-Object { $_.ip }) + @($imprAbandon | ForEach-Object { $_.ip })
                        $dusI = @($hotes.Values | Where-Object {
                                [string]$_.type -eq 'Imprimante' -and $_.etat -eq 'ok' -and -not $_.local -and ([string]$_.ip -notin $enCoursI) -and
                                (-not $imprProchain.ContainsKey([string]$_.ip) -or $imprProchain[[string]$_.ip] -le $maintenant)
                            } | Select-Object -First ($imprConcurrence - $imprEnVol.Count))
                        foreach ($im in $dusI) {
                            $ipI = [string]$im.ip
                            $imprProchain[$ipI] = $maintenant.AddMinutes($imprCadenceMin)
                            $psI = & $nouveauTravail $script:TravailImprimante
                            # (lot 155) la communauté retenue par cette imprimante d'abord, puis les autres réglées, puis « public »
                            $c0I = Get-CommunautePour -Enreg $im -Communautes $commsSnmp
                            $null = $psI.AddArgument($ipI).AddArgument([string[]](Get-CommunautesImprimante -Enreg $im -Communaute $c0I -Autres @($commsSnmp | ForEach-Object { [string]$_.valeur } | Where-Object { $_ -cne $c0I }))).AddArgument($imprDelaiMs)
                            $imprEnVol.Add(@{ ip = $ipI; ps = $psI; async = $psI.BeginInvoke(); echeance = $maintenant.AddSeconds(90) })
                        }
                    }
                    $changeImpr = $false
                    for ($i = $imprEnVol.Count - 1; $i -ge 0; $i--) {
                        $w = $imprEnVol[$i]
                        if (-not $w.async.IsCompleted -and $maintenant -le $w.echeance) { continue }
                        $lec = $null
                        if ($w.async.IsCompleted) {
                            try { $o = $w.ps.EndInvoke($w.async); if ($o -and $o.Count) { $lec = $o[0] } } catch {}
                            try { $w.ps.Dispose() } catch {}
                        }
                        # Délai dépassé : la lecture compte comme manquée. On n'appelle
                        # pas Stop(), qui bloquerait le collecteur jusqu'à la fin de la
                        # réception UDP en cours : l'ouvrier s'arrête seul (trois
                        # silences de suite) et il est libéré dès qu'il a fini.
                        else { $imprAbandon.Add($w) }
                        $imprEnVol.RemoveAt($i)
                        if (-not $hotes.Contains($w.ip)) { continue }
                        $histoI = Update-ImprimanteEnreg -Enreg $hotes[$w.ip] -Lecture $lec -Config $Config -Maintenant $maintenant
                        if ($histoI) { try { $null = Add-PointColonnes -Dossier $dossierHisto -Ip $w.ip -Valeurs $histoI -Maintenant $maintenant } catch {} }
                        $changeImpr = $true
                    }
                    for ($i = $imprAbandon.Count - 1; $i -ge 0; $i--) {
                        $w = $imprAbandon[$i]
                        if ($w.async.IsCompleted) { try { $null = $w.ps.EndInvoke($w.async) } catch {}; try { $w.ps.Dispose() } catch {}; $imprAbandon.RemoveAt($i) }
                    }
                    # ménage : machine reclassée, imprimante qu'on ne lit plus depuis 24 h
                    if (($maintenant - $imprMenage).TotalMinutes -ge 15) {
                        $imprMenage = $maintenant
                        if ((Clear-ImprimanteObsolete -Hotes $hotes -Maintenant $maintenant) -gt 0) { $changeImpr = $true }
                    }
                    if ($changeImpr) {
                        $consoEtat = Get-EtatConsommables -Hotes $hotes -Config $Config -Max 15
                        & $publierMachines
                    }
                }

                & $jalon 'imprimantes'; . $pointCommandes   # (lot 185)
                # --- certificats TLS : toutes les 6 heures, 4 lectures à la fois ---
                if (-not $Demo -and ($maintenant - $dernierCertifs).TotalSeconds -ge (& $cad 'phare:certificats') -and $fileCertifs.Count -eq 0 -and $certEnVol.Count -eq 0) {   # (ADRIA, 09/12) 6 h, réglable
                    $dernierCertifs = $maintenant
                    foreach ($t in @($(if ($sCert) { $sCert.cibles } else { @() }))) {
                        $c = ConvertTo-CibleCertificat ([string]$t)
                        if ($c) { $fileCertifs.Enqueue(@{ cle = "cfg|$($c.libelle)"; hote = $c.hote; port = $c.port; nom = $c.nom; libelle = $c.libelle; ip = $null }) }
                    }
                    # LDAPS des contrôleurs de domaine (expirés depuis 2023 au 2026-10-20)
                    $dcsC = if ($sAnn -and @($sAnn.serveurs | Where-Object { $_ }).Count) { @($sAnn.serveurs | Where-Object { $_ }) } else { @($inventaire.controleurs | ForEach-Object { $_.ip } | Where-Object { $_ }) }
                    foreach ($dc in $dcsC) {
                        $nomDc = if ($hotes.Contains([string]$dc) -and $hotes[[string]$dc].nom) { ([string]$hotes[[string]$dc].nom -split '\.')[0] } else { [string]$dc }
                        $fileCertifs.Enqueue(@{ cle = "ldaps|$dc"; hote = [string]$dc; port = 636; nom = $(if ($hotes.Contains([string]$dc)) { [string]$hotes[[string]$dc].nom } else { $null }); libelle = "$nomDc · LDAPS"; ip = [string]$dc })
                    }
                    # Serveurs surveillés qui servent du HTTPS. Pas le type « Serveur
                    # web » déduit des seuls ports : ce sont surtout des interfaces
                    # d'équipements (imprimantes, NAS, cartes de gestion), dont le
                    # certificat ne concerne personne — sauf rôle web documenté.
                    $rolesWeb = '(?i)\bweb\b|intranet|glpi|\bged\b|itsm|messagerie|nextcloud'
                    foreach ($rh in @($hotes.Values | Where-Object { $_.surveille -and $_.etat -eq 'ok' -and ([string]$_.type -in @('Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur') -or ((@($_.roles) -join ' ') -match $rolesWeb)) })) {
                        $pts = @($rh.services | ForEach-Object { try { [int]$_.port } catch {} })
                        foreach ($pt in @(443, 8443)) {
                            if ($pts -notcontains $pt) { continue }
                            $court = if ($rh.nom) { ([string]$rh.nom -split '\.')[0] } else { [string]$rh.ip }
                            $fileCertifs.Enqueue(@{ cle = "hote|$($rh.ip)|$pt"; hote = [string]$rh.ip; port = $pt; nom = $(if ($rh.nom) { [string]$rh.nom } else { $null }); libelle = "$court · HTTPS$(if ($pt -ne 443) { " $pt" })"; ip = [string]$rh.ip })
                        }
                    }
                    # ce qui n'est plus contrôlé ne doit plus alerter : certificat d'une
                    # machine sortie du périmètre, ou relevé selon une règle ancienne
                    $prevus = @{}
                    foreach ($q in $fileCertifs) { $prevus[[string]$q.cle] = $true }
                    foreach ($k in @($certifs.Keys)) { if (-not $prevus.ContainsKey([string]$k)) { $certifs.Remove($k) } }
                    foreach ($rh in @($hotes.Values | Where-Object { $_.Contains('certificat') })) {
                        if (-not $prevus.ContainsKey("hote|$($rh.ip)|$([int]$rh.certificat.port)")) { $rh.Remove('certificat') }
                    }
                }
                while ($fileCertifs.Count -and $certEnVol.Count -lt 4) {
                    $c = $fileCertifs.Dequeue()
                    $psC2 = & $nouveauTravail $script:TravailCertificat
                    $null = $psC2.AddArgument($c.hote).AddArgument($c.port).AddArgument($c.nom).AddArgument(4000)
                    $certEnVol.Add(@{ cible = $c; ps = $psC2; async = $psC2.BeginInvoke(); echeance = $maintenant.AddSeconds(20) })
                }
                for ($i = $certEnVol.Count - 1; $i -ge 0; $i--) {
                    $w = $certEnVol[$i]
                    if (-not $w.async.IsCompleted -and $maintenant -le $w.echeance) { continue }
                    $lec = $null
                    if ($w.async.IsCompleted) { try { $o = $w.ps.EndInvoke($w.async); if ($o -and $o.Count) { $lec = $o[0] } } catch {} }
                    else { try { $w.ps.Stop() } catch {} }
                    try { $w.ps.Dispose() } catch {}
                    $certEnVol.RemoveAt($i)
                    $c = $w.cible
                    # Certificats découverts sur un serveur : on ne retient que ceux
                    # qu'un utilisateur rencontre. Mesuré le 2026-10-20 : le port 8443
                    # de presque tous les serveurs porte le certificat AUTO-SIGNÉ
                    # « CN=localhost » de la console web de NSClient++, expiré depuis
                    # 2018 à 2022 selon la date d'installation — 25 alertes critiques
                    # sans le moindre intérêt. Un port qui accepte la connexion sans
                    # parler TLS (pare-feu du datacenter) n'est pas non plus un certificat.
                    if ($c.cle -like 'hote|*' -and (-not $lec -or -not $lec.ok -or $lec.autoSigne)) {
                        if ($certifs.Contains($c.cle)) { $certifs.Remove($c.cle) }
                        if ($hotes.Contains([string]$c.ip) -and $hotes[[string]$c.ip].Contains('certificat') -and [int]$hotes[[string]$c.ip].certificat.port -eq [int]$c.port) { $hotes[[string]$c.ip].Remove('certificat') }
                        continue
                    }
                    $ec = Get-EtatCertificat $lec -Maintenant $maintenant -JoursAlerte $certJoursAlerte -JoursCritique $certJoursCritique
                    # Découvert sur un serveur : le service marche encore (le navigateur
                    # avertit) — c'est une alerte, pas une panne. Le critique reste
                    # réservé à ce que l'exploitant déclare et au LDAPS des contrôleurs.
                    if ($c.cle -like 'hote|*' -and $ec.etat -eq 'critique') { $ec.etat = 'alerte' }
                    $certifs[$c.cle] = [ordered]@{
                        cle = $c.cle; libelle = $c.libelle; hote = $c.hote; port = $c.port; ip = $c.ip
                        etat = $ec.etat; raison = $ec.raison; jours = $ec.jours
                        expire = $(if ($lec) { $lec.expire } else { $null }); sujet = $(if ($lec) { $lec.sujet } else { $null })
                        emetteur = $(if ($lec) { $lec.emetteur } else { $null }); autoSigne = $(if ($lec) { [bool]$lec.autoSigne } else { $false })
                        lu = $maintenant.ToString('o')
                    }
                    if ($c.cle -like 'hote|*' -and $hotes.Contains([string]$c.ip)) {
                        if ($lec -and $lec.ok) { $hotes[[string]$c.ip].certificat = [ordered]@{ port = $c.port; etat = $ec.etat; raison = $ec.raison; jours = $ec.jours; expire = $lec.expire; emetteur = $lec.emetteur; autoSigne = [bool]$lec.autoSigne } }
                    }
                    if ($fileCertifs.Count -eq 0 -and $certEnVol.Count -eq 0) { & $sauverCertifs }
                }

                & $jalon 'certificats'; . $pointCommandes   # (lot 185)
                # (lot 197) la démonstration : l'état et les mesures du moment, le scénario (un serveur, puis un site, qui tombent
                # et reviennent) ; les alertes, le journal et la télé suivent par le chemin ordinaire. Un point d'historique par 5 min.
                if ($Demo) {
                    try {
                        $null = Update-ParcDemo -Hotes $hotes -Maintenant $maintenant -Switchs $Partage.Switchs -Debut $debutDemo
                        Update-UnifiDemo -Etat $etatUnifi -Hotes $hotes -Maintenant $maintenant   # les ronds « Bornes » de l'accueil
                        Write-ConteneursDemo -Chemin $cheminConteneurs -Maintenant $maintenant      # et le rond « Docker »
                        if (($maintenant - $dernierHistoDemo).TotalMinutes -ge 5) { $dernierHistoDemo = $maintenant; Add-HistoriqueDemo -Dossier $dossierHisto -Hotes $hotes -Maintenant $maintenant -Debut $debutDemo }
                    } catch { $Partage.Erreur = "Démonstration : $($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)" }
                }
                # --- prévision de remplissage des disques (toutes les heures, par lots) ---
                if (($maintenant - $dernierePrevision).TotalMinutes -ge 60 -and $filePrevision.Count -eq 0) {
                    $dernierePrevision = $maintenant
                    foreach ($rh in @($hotes.Values | Where-Object { $_.surveille -and $_.metriques -and $_.metriques.disponible -and @($_.metriques.disques).Count })) { $filePrevision.Enqueue([string]$rh.ip) }
                }
                # (lot 267) un disque annoncé « plein dans N jours » qui vient d'être agrandi ou vidé (5 points de moins que ce que
                # la prévision croyait) : elle tombe tout de suite, sans attendre l'heure, et se recalcule
                foreach ($rhV in @($hotes.Values)) {
                    if (-not $rhV.prevision -or $null -eq $rhV.prevision.jours -or -not $rhV.metriques -or -not $rhV.metriques.disponible) { continue }
                    $dqV = @($rhV.metriques.disques | Where-Object { $_ -and $_.totalOctets -gt 0 -and ([string]$_.lettre -replace '[^A-Za-z0-9]', '') -eq ([string]$rhV.prevision.lettre -replace '[^A-Za-z0-9]', '') })[0]
                    if ($dqV -and (100 - $dqV.libreOctets / $dqV.totalOctets * 100) -le [double]$rhV.prevision.actuel - 5) {
                        $rhV.Remove('prevision')
                        if (-not $filePrevision.Contains([string]$rhV.ip)) { $filePrevision.Enqueue([string]$rhV.ip) }
                    }
                }
                $depuis7 = [long]([datetimeoffset]$maintenant.AddDays(-7)).ToUnixTimeSeconds()
                for ($k = 0; $k -lt 8 -and $filePrevision.Count; $k++) {
                    $ipP = $filePrevision.Dequeue()
                    if (-not $hotes.Contains($ipP)) { continue }
                    try {
                        $ptsP = @(Get-PointsHistorique -Dossier $dossierHisto -Cle $ipP -Depuis $depuis7 -MaxPoints 400)
                        $pv = Get-PrevisionRemplissage -Points $ptsP
                        if ($pv) { $pv.calcule = $maintenant.ToString('o'); $hotes[$ipP].prevision = $pv }
                        elseif ($hotes[$ipP].Contains('prevision')) { $hotes[$ipP].Remove('prevision') }
                    } catch {}
                }

                & $jalon 'prévision'; . $pointCommandes   # (lot 185)
                # --- traps SNMP : ce que les équipements signalent d'eux-mêmes ---
                if ($ecouteTraps) {
                    $nT = 0
                    while ($ecouteTraps.Available -gt 0 -and $nT -lt 50) {
                        $nT++
                        $src = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
                        $dg = $null
                        try { $dg = $ecouteTraps.Receive([ref]$src) } catch { break }
                        $tr = Read-TrapSnmp $dg
                        if (-not $tr) { continue }
                        if ($sTraps -and $sTraps.communaute -and $tr.communaute -ne [string]$sTraps.communaute) { continue }
                        $ipS = if ($tr.agent -and $hotes.Contains([string]$tr.agent)) { [string]$tr.agent } else { [string]$src.Address }
                        $rT = if ($hotes.Contains($ipS)) { $hotes[$ipS] } else { $null }
                        $nomT = if ($rT -and $rT.nom) { [string]$rT.nom } elseif ($rT -and $rT.nomDocumente) { [string]$rT.nomDocumente } else { $ipS }
                        $detailT = ''
                        if ($null -ne $tr.ifIndex -and $detailSwitch.ContainsKey($ipS)) {
                            $pT = @($detailSwitch[$ipS].sante | Where-Object { $_.index -eq $tr.ifIndex })[0]
                            if ($pT) { $detailT = " (port $($pT.nom)$(if ($pT.alias) { ' — ' + $pT.alias }))" }
                        }
                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$nomT : $($tr.libelle)$detailT"; categorie = 'Trap'; cible = $ipS; de = $null; vers = $(if ($tr.nature -in @('batterie', 'onduleur', 'lien-bas')) { 'alerte' } else { 'info' }) })
                        if ($rT) {
                            # on relit l'équipement tout de suite : l'alerte reflètera la mesure
                            if ($rT.Contains('mesureA')) { $rT.Remove('mesureA') }
                            try {
                                if ($tr.nature -eq 'batterie' -and $rT.snmp -and $rT.snmp.onduleur) { $rT.snmp.onduleur.surBatterie = $true }
                                if ($tr.nature -eq 'secteur' -and $rT.snmp -and $rT.snmp.onduleur) { $rT.snmp.onduleur.surBatterie = $false }
                            } catch {}
                            if ($tr.nature -in @('lien-bas', 'lien-haut')) { $topoProchain[$ipS] = $maintenant }
                        }
                    }
                }

                # métriques locales de « Ce poste » (CIM localhost : fiable, sans droits distants) — sous Windows seulement :
                # il n'y a pas de CIM sous Linux (New-CimSessionOption), l'essai y échouait chaque minute et écrasait la lecture
                # SNMP de la machine (lot 73 : SRV-Docker est lu comme les autres serveurs Linux, par ses ressources SNMP)
                if ($sMet.actif -and -not $IsLinux -and ($maintenant - $dernierLocal).TotalSeconds -ge 60 -and $hotes.Contains($ipLocale)) {
                    $dernierLocal = $maintenant
                    try {
                        $ml = Get-MetriquesHote -Hote 'localhost' -DelaiSec ([int]$sMet.delaiSec)
                        $hotes[$ipLocale].metriques = $ml; $hotes[$ipLocale].mesureA = (Get-Date).ToString('o'); $hotes[$ipLocale].metriquesTentees = $true
                        & $publierMachines
                    } catch {}
                }

                # métriques des serveurs distants surveillés (OS/RAM/disque/CPU) : lancement NON bloquant
                # On garde le pipeline de mesures REMPLI en permanence, au lieu de ne
                # lancer qu'une poignée toutes les cinq minutes.
                #
                # L'ancienne version ne démarrait `concurrence` mesures qu'une fois par
                # `cadenceSec` : 4 machines toutes les 300 s, soit 48 par heure. Avec
                # une poignée de machines interrogeables c'était indolore ; dès que le
                # parc répond, un tour complet prenait plus de quatre heures et les
                # jauges restaient vides ou périmées.
                #
                # `cadenceSec` garde son sens — c'est l'intervalle minimal entre deux
                # mesures D'UNE MÊME machine — mais il ne bride plus le débit global.
                if ($sMet.actif -and $mesuresEnVol.Count -lt $sMet.concurrence) {
                    $dernierCycleMet = $maintenant
                    $enVol = @($mesuresEnVol | ForEach-Object { $_.ip })
                    $limiteMesure = $maintenant.AddSeconds(-[double]$sMet.cadenceSec)
                    # jamais mesurées d'abord : les nouveaux équipements remontent vite
                    $aMesurer = @($hotes.Values | Where-Object {
                            # un appareil UniFi est décrit par son contrôleur : pas de SNMP à tenter
                            # (lot 73) la machine qui héberge Phare, quand c'est un serveur Linux, est lue en SNMP comme les autres
                            $_.surveille -and $_.etat -eq 'ok' -and (-not $_.local -or (& $estLinuxSnmp $_.type)) -and ([string]$_.ip -notin $enVol) -and [string]$_.etatSource -notin @('unifi', 'demo')
                        } | Where-Object {
                            if (-not $_.mesureA) { return $true }
                            $d = ConvertTo-DateLue $_.mesureA
                            return ($null -eq $d -or $d -lt $limiteMesure)
                        } | Sort-Object @{ Expression = { if ($_.metriquesTentees) { 1 } else { 0 } } }, @{ Expression = { if ($_.mesureA) { [string]$_.mesureA } else { '' } } })
                    foreach ($rec in $aMesurer) {
                        if ($mesuresEnVol.Count -ge $sMet.concurrence) { break }
                        # équipement sans agent possible, ou machine qui n'a pas répondu à l'agent -> SNMP
                        $viaSnmp = (Test-MesureParSnmp $rec.type) -or ($rec.snmpPrefere -eq $true)
                        $linuxSnmp = [bool]((& $estLinuxSnmp $rec.type) -and -not (Test-MesureParSnmp $rec.type))
                        if ((-not $viaSnmp) -and (-not $linuxSnmp) -and (-not (& $agentPossible $rec))) { continue }
                        $psm = $null
                        $mode = 'agent'
                        $rallonge = 0
                        $sondeL = $false
                        if ($linuxSnmp) {
                            # (lot 72) un serveur Linux : ses ressources en SNMP, jamais l'agent (il n'y en a pas)
                            $mode = 'ressources'; $rallonge = 8
                            $psm = & $nouveauTravail $script:TravailRessourcesSnmp
                            $null = $psm.AddArgument([string]$rec.ip).AddArgument((Get-CommunautePour -Enreg $rec -Communautes $commsSnmp)).AddArgument([int]([math]::Max(1, $sMet.delaiSec - 1) * 1000))
                        }
                        elseif ($viaSnmp) {
                            $mode = 'snmp'
                            $psm = & $nouveauTravail $script:TravailSnmp
                            $null = $psm.AddArgument([string]$rec.ip).AddArgument((Get-CommunautePour -Enreg $rec -Communautes $commsSnmp)).AddArgument([int]([math]::Max(1, $sMet.delaiSec - 1) * 1000)).AddArgument(52).AddArgument(@(if ([string]$rec.type -eq 'Equipement reseau') { Get-PrisesSwitch -Ip ([string]$rec.ip) -Switchs $Partage.Switchs }))
                        }
                        elseif ($sAgent.actif -and $mdpAgent) {
                            # (lot 277) un agent JAMAIS LU ne reçoit le mot de passe que si sa machine est de confiance
                            # ($agentDeConfiance) ; sinon on le note comme un agent muet — la fiche dit pourquoi et propose de
                            # lui faire confiance — et le SNMP prend le relais, l'agent étant retenté dans l'heure comme avant
                            $dejaLuA = ($rec.Contains('agentEmpreinte') -and $rec.agentEmpreinte) -or ($rec.Contains('agentOk') -and $rec.agentOk) -or ($rec.Contains('agentAutorise') -and $rec.agentAutorise)
                            if (-not $dejaLuA) {
                                $cfA = & $agentDeConfiance $rec
                                if ($cfA.attendre) { continue }
                                if (-not $cfA.ok) {
                                    $rec.metriques = [ordered]@{ disponible = $false; source = 'agent'; disques = @(); confianceRequise = $true
                                        erreur = "agent jamais lu, $($cfA.motif) : Phare ne lui envoie pas le mot de passe des agents. Si c'est bien l'un de vos serveurs, faites-lui confiance depuis cette fiche" }
                                    $rec.agentTenteA = (Get-Date).ToString('o'); $rec.snmpPrefere = $true
                                    $rec.mesureA = (Get-Date).ToString('o'); $rec.metriquesTentees = $true
                                    if (-not ($rec.Contains('agentRetenuNote') -and $rec.agentRetenuNote)) {
                                        $rec.agentRetenuNote = (Get-Date).ToString('o')   # (une ligne au journal par machine, pas à chaque redémarrage)
                                        $nomRA = if ($rec.nom) { [string]$rec.nom } else { [string]$rec.ip }
                                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Agent de $nomRA ($($rec.ip)) jamais lu : mot de passe non envoyé ($($cfA.motif)) — à autoriser depuis sa fiche si c'est un de vos serveurs"; categorie = 'Phare'; cible = [string]$rec.ip; de = $null; vers = 'info' })
                                    }
                                    continue
                                }
                            }
                            # agent NSClient++ : rapide, aucun droit Windows requis. Les
                            # services se déduisent du rôle documenté, les compteurs ne
                            # concernent que les serveurs.
                            $svcA = @(Get-ServicesAttendus -Enreg $rec -Config $Config)
                            $cptA = @(Get-CompteursAttendus -Enreg $rec -Config $Config)
                            # chaque service coûte une requête, chaque compteur trois
                            # échantillons à une seconde d'écart : le délai en tient compte
                            $rallonge = [math]::Ceiling($svcA.Count * 0.5) + (3 * $cptA.Count)
                            # (lot 249, 08/12) les lecteurs : ceux de config.json (C à F), plus ceux que la sonde du jour a
                            # trouvés sur CE serveur — le Y: de SRV-INTEROP (100 Go) et le N: de SRV-FICHIERS n'étaient jamais
                            # lus. Une fois par jour, toutes les lettres de C à Z sont demandées (une requête chacune).
                            $lecA = [System.Collections.Generic.List[string]]::new()
                            foreach ($l in @($lecteursAgent)) { if ($l -and -not $lecA.Contains([string]$l)) { $lecA.Add([string]$l) } }
                            $sondeL = $false
                            $sondeA = if ($rec.Contains('lecteursSondesA') -and $rec.lecteursSondesA) { ConvertTo-DateLue $rec.lecteursSondesA } else { $null }
                            if ($null -eq $sondeA -or $sondeA -lt (Get-Date).AddHours(-24)) {
                                $sondeL = $true; $rallonge += 8
                                foreach ($l in [char[]]'CDEFGHIJKLMNOPQRSTUVWXYZ') { if (-not $lecA.Contains([string]$l)) { $lecA.Add([string]$l) } }
                            }
                            elseif ($rec.Contains('lecteursVus')) {
                                foreach ($l in @($rec.lecteursVus)) { if ([string]$l -match '^[A-Z]$' -and -not $lecA.Contains([string]$l)) { $lecA.Add([string]$l) } }
                            }
                            # (lot 71) la liaison connue avec cet agent : chiffrée (TLS exigé, empreinte du certificat
                            # retenue), en clair (agent ancien, déjà lu ainsi), ou inconnue (le chiffré est essayé d'abord)
                            $tlsA = if ($rec.Contains('agentTls')) { [bool]$rec.agentTls } elseif ($rec.Contains('agentOk') -and $rec.agentOk) { $false } else { $null }
                            $empA = if ($rec.Contains('agentEmpreinte')) { [string]$rec.agentEmpreinte } else { '' }
                            $finA = if ($rec.Contains('agentCertFin')) { [string]$rec.agentCertFin } else { '' }
                            $psm = & $nouveauTravail $script:TravailAgent
                            # (lot 155) les mots de passe réglés, celui que cette machine a retenu d'abord
                            $null = $psm.AddArgument([string]$rec.ip).AddArgument(@(Get-MotsDePasseAgentPour -Enreg $rec -MotsDePasse $mdpsAgent)).AddArgument([int]$portAgent).AddArgument([int]$sAgent.delaiMs).AddArgument(@($lecA)).AddArgument($svcA).AddArgument($cptA).AddArgument($tlsA).AddArgument($empA).AddArgument($finA)
                        }
                        else {
                            # repli : WMI/CIM distant (exige des droits sur la cible)
                            $mode = 'cim'
                            $cible = if ($rec.nom) { [string]$rec.nom } else { [string]$rec.ip }
                            $psm = & $nouveauTravail $script:TravailMetriques
                            $null = $psm.AddArgument($cible).AddArgument([int][math]::Max(2, $sMet.delaiSec - 1)).AddArgument($sMet.protocole)
                        }
                        $mesuresEnVol.Add(@{ ip = [string]$rec.ip; mode = $mode; ps = $psm; async = $psm.BeginInvoke(); echeance = $maintenant.AddSeconds($sMet.delaiSec + 2 + $rallonge); sondeL = ($mode -eq 'agent' -and $sondeL) })
                    }
                }
                # récolte des mesures terminées, SANS jamais attendre
                if ($mesuresEnVol.Count) {
                    for ($i = $mesuresEnVol.Count - 1; $i -ge 0; $i--) {
                        $w = $mesuresEnVol[$i]
                        if ($w.async.IsCompleted) {
                            $resm = $null; try { $om = $w.ps.EndInvoke($w.async); if ($om -and $om.Count) { $resm = $om[0] } } catch { $resm = [ordered]@{ disponible = $false; source = 'cim'; erreur = $_.Exception.Message; disques = @() } }
                            try { $w.ps.Dispose() } catch {}
                            if ($hotes.Contains($w.ip)) {
                                $rh = $hotes[$w.ip]
                                if ($w.mode -eq 'snmp') {
                                    $rh.snmp = $resm
                                    # (lot 155) la communauté qui a répondu est retenue ; muette, la suivante au prochain relevé
                                    Step-CommunauteSnmp -Enreg $rh -Communautes $commsSnmp -Reussi ([bool]($resm -and $resm.atteignable))
                                    if ($resm -and $resm.atteignable) {
                                        # trace d'une mesure réussie : elle distingue « jamais pu
                                        # mesurer » (état du déploiement) de « ne répond plus »
                                        # (incident), seul le second méritant une alerte
                                        $rh.mesureOk = (Get-Date).ToString('o')
                                        $rh.snmpPrefere = $true
                                        if ($resm.sysName -and -not $rh.nom -and -not $rh.nomManuel) { $rh.nom = [string]$resm.sysName }
                                        # le sysDescr tranche : un NAS ou une imprimante qui répond
                                        # en SNMP ne devient pas un switch pour autant
                                        if (-not $rh.typeManuel) {
                                            $portsH = @()
                                            if ($rh.services) { try { $portsH = @($rh.services | ForEach-Object { [int]$_.port }) } catch { $portsH = @() } }
                                            $baseH = if ($portsH.Count) { Get-TypeHote -Ports $portsH } else { [string]$rh.type }
                                            $roleH = if ($rh.Contains('roleReseau')) { [string]$rh.roleReseau } else { '' }
                                            $docH = if ($refServeurs.ContainsKey([string]$w.ip)) { $refServeurs[[string]$w.ip] } else { $null }
                                            $rh.type = Resolve-TypeHote -TypePorts $baseH -Nom ([string]$rh.nom) -OsParNom $osAD -Snmp $resm -RoleReseau $roleH -Documente $docH -HorsZoneServeurs (& $horsZone $w.ip) `
                                                -Smb (Get-Preuve $rh 'smb') -Ubnt (Get-Preuve $rh 'ubnt') -Web (Get-Preuve $rh 'web') -Bannieres (Get-Preuve $rh 'bannieres') -Fabricant ([string]$rh.fabricant) -Mac ([string]$rh.mac)
                                        }
                                        # Un serveur Windows garde l'AGENT comme source principale même
                                        # s'il répond en SNMP : le SNMP d'un Windows ne donne ni
                                        # mémoire, ni processeur, ni disque. Sans cela, un serveur
                                        # répondant aux deux restait interrogé en SNMP, jauges vides.
                                        #
                                        # Mais on ne le renvoie vers l'agent que si l'agent a DÉJÀ
                                        # répondu sur cette machine. Sans cette condition, un
                                        # équipement qui parle SNMP et n'a pas d'agent oscillait d'un
                                        # cycle à l'autre : lecture SNMP réussie -> retour à l'agent ->
                                        # échec -> retour au SNMP… en affichant « Agent injoignable »
                                        # et une fausse alerte de métriques perdues, puisque la lecture
                                        # SNMP réussie avait bien horodaté `mesureOk`.
                                        $rh.snmpPrefere = (Test-MesureParSnmp $rh.type) -or (-not $rh.agentOk)
                                        # (lot 71) … sauf une fois par heure, pour un serveur Windows lu en SNMP faute
                                        # d'agent : on vient peut-être de l'installer (SRV-FICHIERS, SRV-TURBO). Avant,
                                        # l'agent n'y était retenté qu'au redémarrage de Phare. Un essai manqué ne fait
                                        # pas d'alerte : la lecture SNMP qui suit redate « mesureOk ».
                                        if ($rh.snmpPrefere -and -not (Test-MesureParSnmp $rh.type) -and (& $agentPossible $rh)) {
                                            $derAg = if ($rh.Contains('agentTenteA') -and $rh.agentTenteA) { ConvertTo-DateLue $rh.agentTenteA } else { $null }
                                            if ($null -eq $derAg -or $derAg -lt (Get-Date).AddHours(-1)) { $rh.snmpPrefere = $false }
                                        }
                                    }
                                    # muet en SNMP : on repasse par l'agent, sauf pour un équipement
                                    # qui n'en a pas (inutile d'y chercher un agent NSClient++).
                                    # Un serveur posé sur une adresse de la plage réseau doit, lui,
                                    # retomber sur l'agent plutôt que de rester sans mesure.
                                    elseif (-not (Test-MesureParSnmp $rh.type)) { $rh.snmpPrefere = $false }
                                }
                                elseif ($w.mode -eq 'ressources') { & $integrerRessources $rh $resm; Step-CommunauteSnmp -Enreg $rh -Communautes $commsSnmp -Reussi ([bool]($resm -and $resm.disponible)) }
                                else {
                                    $nomH = if ($rh.nom) { [string]$rh.nom } else { '' }
                                    if ($resm -and $nomH) { try { $resm = Add-OsAnnuaire -Metriques $resm -Nom $nomH -OsParNom $osAD } catch {} }
                                    # (lot 71) ce que la lecture a appris de la liaison avec l'agent
                                    $avantRefus = $false
                                    try { $mAv = if ($rh.Contains('metriques')) { $rh.metriques } else { $null }
                                        if ($mAv -is [System.Collections.IDictionary]) { $avantRefus = [bool]($mAv.Contains('certChange') -and $mAv['certChange']) }
                                        elseif ($mAv -and $mAv.PSObject.Properties['certChange']) { $avantRefus = [bool]$mAv.certChange } } catch {}
                                    $rh.metriques = $resm
                                    if ($w.mode -eq 'agent') {
                                        $rh.agentTenteA = (Get-Date).ToString('o')
                                        # (lot 155) le mot de passe qui a servi (son identifiant), essayé d'abord la prochaine fois
                                        if (($resm -is [System.Collections.IDictionary]) -and $resm.Contains('mdpId') -and $resm['mdpId']) { $rh.agentMdpId = [string]$resm['mdpId'] }
                                        # (lot 164) la version de l'agent, gardée même quand une lecture échoue (alerte « agent 0.5 »)
                                        if ($resm -and $resm.disponible -and $resm.version) { $rh.agentVersion = [string]$resm.version }
                                        if (($resm -is [System.Collections.IDictionary]) -and $resm.Contains('tls') -and $null -ne $resm['tls']) {
                                            $nomAg = if ($rh.nom) { [string]$rh.nom } else { [string]$w.ip }
                                            $rh.agentTls = [bool]$resm['tls']
                                            if ($resm['tls'] -and $resm['empreinte'] -and -not $resm['certChange']) {
                                                $empAv = if ($rh.Contains('agentEmpreinte')) { [string]$rh.agentEmpreinte } else { '' }
                                                if ($empAv -ne [string]$resm['empreinte']) {
                                                    $libAg = if (-not $empAv) { "Agent de $nomAg : liaison chiffrée (TLS), l'empreinte de son certificat est retenue" } else { "Agent de $nomAg : certificat renouvelé à son échéance, nouvelle empreinte retenue" }
                                                    & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = $libAg; categorie = 'Phare'; de = $null; vers = 'info' })
                                                }
                                                $rh.agentEmpreinte = [string]$resm['empreinte']; $rh.agentCertFin = [string]$resm['certFin']
                                            }
                                            elseif ($resm['certChange'] -and -not $avantRefus) {
                                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Agent de $nomAg : son certificat a changé — plus rien ne lui est envoyé tant qu'il n'est pas accepté depuis sa fiche"; categorie = 'Phare'; de = $null; vers = 'alerte' })
                                            }
                                        }
                                    }
                                    if ($resm -and $resm.disponible) {
                                        $rh.mesureOk = (Get-Date).ToString('o')
                                        # trace distincte : « l'agent a déjà servi sur cette machine ».
                                        # C'est elle qui autorise à lui redonner la main plus tard,
                                        # au lieu de le supposer présent sur tout ce qui n'est pas
                                        # un switch.
                                        if ($w.mode -eq 'agent') { $rh.agentOk = (Get-Date).ToString('o') }
                                        # (lot 249) la sonde du jour : les lettres trouvées hors de config.json sont retenues. Un volume
                                        # plein à 0 octet libre n'en est pas (lecteur de CD, ISO des outils VMware montée) : il
                                        # sortirait en disque plein critique — il est aussi retiré de cette lecture.
                                        if ($w.sondeL -and ($resm -is [System.Collections.IDictionary]) -and $resm.Contains('disques')) {
                                            $baseL = @(@($lecteursAgent) | ForEach-Object { ([string]$_).ToUpperInvariant() })
                                            $gardes = @(@($resm['disques']) | Where-Object { $_ -and (([string]$_.lettre).TrimEnd(':').ToUpperInvariant() -in $baseL -or [double]$_.libreOctets -gt 0) })
                                            $resm['disques'] = $gardes
                                            $rh.lecteursVus = @($gardes | ForEach-Object { ([string]$_.lettre).TrimEnd(':').ToUpperInvariant() } | Where-Object { $_ -match '^[A-Z]$' -and $_ -notin $baseL })
                                            $rh.lecteursSondesA = (Get-Date).ToString('o')
                                        }
                                    }
                                    # l'agent ne repond pas : tenter le SNMP au prochain cycle
                                    if ($resm -and -not $resm.disponible) { $rh.snmpPrefere = $true }
                                }
                                $rh.mesureA = (Get-Date).ToString('o'); $rh.metriquesTentees = $true
                                # un point de série temporelle : c'est ce qui permettra de voir
                                # un disque se remplir sur la semaine plutôt qu'à l'instant t
                                try {
                                    $mH = if ($rh.Contains('metriques')) { $rh.metriques } else { $null }
                                    $sH = if ($rh.Contains('snmp')) { $rh.snmp } else { $null }
                                    $null = Add-PointHistorique -Dossier $dossierHisto -Ip ([string]$w.ip) -Metriques $mH -Snmp $sH -Maintenant $maintenant
                                    # (ADRIA, 23/12) et la charge de ses cartes graphiques, s'il en a (serveur Linux, outils/gpu)
                                    $vG = Get-ColonnesGpu $mH; $pW = Get-PuissanceW $mH $sH; if ($null -ne $pW) { $vG[46] = $pW }; $pE = Get-PuissanceEstimee $mH $Config; if ($null -ne $pE) { $vG[47] = [int]$mH.cpuWatts; $vG[48] = $pE; $mH.consoEstimeeW = $pE }; if ($vG.Count) { $null = Add-PointColonnes -Dossier $dossierHisto -Ip ([string]$w.ip) -Valeurs $vG -Maintenant $maintenant }
                                } catch {}
                            }
                            $mesuresEnVol.RemoveAt($i)
                        }
                        elseif ($maintenant -gt $w.echeance) {
                            # Arrêt ASYNCHRONE prévu par PowerShell, sans bloquer la boucle ;
                            # la tâche est libérée quand l'arrêt aboutit (plus bas). Un bloc
                            # de script confié à Task.Run s'exécutait hors de son espace
                            # d'exécution : rien ne garantissait la libération (02/11).
                            try { $null = $w.ps.BeginStop($null, $null) } catch {}
                            $mesuresAbandon.Add($w)
                            if ($hotes.Contains($w.ip)) {
                                $rt = $hotes[$w.ip]
                                # LE DÉLAI DÉPASSÉ DOIT ÊTRE ÉCRIT LÀ OÙ LA MESURE ÉTAIT
                                # ATTENDUE. Ce bloc écrivait toujours dans `metriques`,
                                # même pour une interrogation SNMP : un switch dont le
                                # SNMP traînait se retrouvait donc avec de fausses
                                # « métriques indisponibles », alors qu'il n'a jamais
                                # eu de métriques à fournir et que tout allait bien.
                                if ($w.mode -eq 'snmp') {
                                    $rt.snmp = [ordered]@{ atteignable = $false; source = 'snmp'; erreur = 'Délai dépassé'; ports = @() }
                                }
                                else {
                                    $rt.metriques = [ordered]@{ disponible = $false; source = $w.mode; erreur = 'Délai dépassé'; disques = @() }
                                }
                                if ($w.mode -in 'snmp', 'ressources') { Step-CommunauteSnmp -Enreg $rt -Communautes $commsSnmp -Reussi $false }   # (lot 155)
                                $rt.mesureA = (Get-Date).ToString('o'); $rt.metriquesTentees = $true
                            }
                            $mesuresEnVol.RemoveAt($i)
                        }
                    }
                }
                # les mesures arrêtées : libérées (et leur espace rendu au jeu) dès que l'arrêt a abouti
                for ($i = $mesuresAbandon.Count - 1; $i -ge 0; $i--) {
                    $w = $mesuresAbandon[$i]
                    if (-not $w.async.IsCompleted) { continue }
                    try { $null = $w.ps.EndInvoke($w.async) } catch {}
                    try { $w.ps.Dispose() } catch {}
                    $mesuresAbandon.RemoveAt($i)
                }
                # Ménage de la mémoire toutes les 10 minutes : un ramassage complet qui
                # compacte aussi le tas des gros objets (les JSON de l'état et des
                # machines, plusieurs Mo, refaits sans cesse) et rend au système ce qui
                # ne sert plus. Sans limite posée au conteneur, .NET prend pour repère
                # les 16 Go du SERVEUR et ne s'inquiète qu'à 90 % : Phare était monté à
                # 15 Go, le serveur en swap (02/11). Puis le garde-fou : au-delà de
                # $memoireMaxMo, on écrit pourquoi, on sauve, et Docker relance.
                & $jalon 'traps, métriques'; . $pointCommandes   # (lot 185)
                if (($maintenant - $dernierControleMemoire).TotalMinutes -ge 10) {
                    $dernierControleMemoire = $maintenant
                    [System.Runtime.GCSettings]::LargeObjectHeapCompactionMode = [System.Runtime.GCLargeObjectHeapCompactionMode]::CompactOnce
                    [GC]::Collect(2, [GCCollectionMode]::Forced, $true, $true)
                    $moMem = [math]::Round([Environment]::WorkingSet / 1MB)
                    $Partage.MemoireApresMenage = $moMem
                    if ($moMem -gt $memoireMaxMo) {
                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Phare se relance : $moMem Mo de mémoire, au-delà de $memoireMaxMo Mo"; categorie = 'Phare'; de = $null; vers = 'info' })
                        try { & $sauverHotes; & $sauverAlertes } catch {}
                        [Console]::Error.WriteLine("Phare : $moMem Mo de mémoire (plafond $memoireMaxMo Mo) — arrêt pour relance par Docker")
                        [Environment]::Exit(3)
                    }
                }

                # Comptage des équipements par site.
                # LES DEUX CHIFFRES DOIVENT VENIR DE LA MÊME POPULATION. Auparavant,
                # « équipements » comptait les hôtes ayant répondu au DERNIER relevé
                # du sous-réseau, tandis que « injoignables » comptait les machines
                # actuellement muettes DANS L'INVENTAIRE : deux ensembles différents,
                # d'où des lignes absurdes comme « 27 équipements, 39 injoignables ».
                # On compte désormais tout dans l'inventaire, qui est aussi ce qu'on
                # obtient en cliquant sur le site.
                # Recalcul au plus une fois par minute. Pendant un balayage, des
                # machines s'ajoutent en continu : recompter à chaque cycle faisait
                # changer l'empreinte du tableau des sites à chaque battement, donc
                # le reconstruire — la page clignotait toutes les deux secondes.
                # Ces compteurs n'ont aucun besoin d'être à la seconde près.
                if ($inventaire.sites -and ($maintenant - $dernierComptageSites).TotalSeconds -ge 60) {
                    $dernierComptageSites = $maintenant
                    $totParCidr = @{}; $injParCidr = @{}
                    foreach ($rc in $hotes.Values) {
                        if ($rc.local) { continue }
                        # on rattache au site parent (le Wi-Fi d'un établissement compte
                        # dans cet établissement, comme dans le plan du site)
                        $cd = if ($rc.Contains('siteCidr') -and $rc.siteCidr) { [string]$rc.siteCidr } elseif ($rc.cidr) { [string]$rc.cidr } else { '' }
                        if (-not $cd) { continue }
                        if (-not $totParCidr.ContainsKey($cd)) { $totParCidr[$cd] = 0; $injParCidr[$cd] = 0 }
                        $totParCidr[$cd]++
                        if ($rc.etat -eq 'injoignable') { $injParCidr[$cd]++ }
                    }
                    foreach ($s in $inventaire.sites) {
                        $cd = [string]$s.cidr
                        # pôle de rattachement : c'est lui qui regroupe la carte
                        $s | Add-Member -NotePropertyName pole -NotePropertyValue (& $poleDuSite $s) -Force
                        # enrichissement documenté : liaison WAN, IPBX, passerelle attendue
                        if ($refSites.ContainsKey($cd)) {
                            $rs = $refSites[$cd]
                            # (lot 70, ses précisions du 16/11) Le « type » du schéma réseau mêle l'ACCÈS (FTTH, 4G,
                            # WiFi seul) et la TÉLÉPHONIE : « PLUG » — le boîtier d'Orange qui raccorde l'ancien
                            # autocom du site au réseau IP, par le routeur — et « Relié IPBX … ». Seul l'accès est
                            # une liaison ; « canaux » : les appels simultanés vers l'extérieur (Business Talk IP).
                            $typeRs = ([string]$rs.lien).Trim()
                            $telRs = if ($typeRs -match '(?i)^plug$') { 'plug' } elseif ($typeRs -match '(?i)^reli') { 'ipbx' } else { '' }
                            $s | Add-Member -NotePropertyName documente -NotePropertyValue ([ordered]@{
                                    nom = [string]$rs.nom; lien = $(if ($telRs) { '' } else { $typeRs }); ipbx = [string]$rs.ipbx
                                    telephonie = $telRs; canaux = $(if ($rs.PSObject.Properties.Name -contains 'canaux') { [int]$rs.canaux } else { 0 })
                                    passerelle = [string]$rs.passerelle; box = [string]$rs.box
                                    routeur = [string]$rs.routeur; switchSerie = [string]$rs.switchSerie
                                    # (13/11) le nom du site chez Orange Business (« trevidy-FJT ») : pour déclarer un incident
                                    obs = $(if ($rs.PSObject.Properties.Name -contains 'obs') { [string]$rs.obs } else { '' })
                                }) -Force
                        }
                        $vu = $resumeReseau.ContainsKey($cd) -or $totParCidr.ContainsKey($cd)
                        if (-not $vu) { continue }   # jamais relevé : la colonne reste à «  »
                        $s | Add-Member -NotePropertyName hotesReleves -NotePropertyValue ([int]$totParCidr[$cd]) -Force
                        $s | Add-Member -NotePropertyName injoignables -NotePropertyValue ([int]$injParCidr[$cd]) -Force
                    }
                }
                # (lot 186) plus de fenêtre sans republication : la publication lit $controlesPublies, l'instantané complet
                $controles = @(Test-Infra -Config $Config -Inventaire $inventaire -Demo:$Demo)
                # (lot 146, « pour les DNS c'est pareil, on a 2 serveurs DNS pas 1 ») le conteneur ne connaît, dans sa
                # configuration réseau, que le premier serveur DNS : la résolution est AUSSI testée via chaque serveur du
                # schéma qui porte le rôle DNS (AD1, AD2…), et chaque contrôle DNS porte le nom du serveur
                try {
                    if ($refServeurs -and $refServeurs.Count) {
                        $dnsVus = @{}
                        foreach ($c0 in $controles) {
                            if ([string]$c0.categorie -ne 'DNS') { continue }
                            $dnsVus[[string]$c0.hote] = $true
                            if ($refServeurs.ContainsKey([string]$c0.hote) -and [string]$refServeurs[[string]$c0.hote].nom) { $c0.libelle = "Résolution via $([string]$refServeurs[[string]$c0.hote].nom) ($([string]$c0.hote))" }
                        }
                        $nomTestDns = if ($inventaire -and $inventaire.domaine) { [string]$inventaire.domaine } else { 'localhost' }
                        foreach ($ipDns in @($refServeurs.Keys)) {
                            if ($dnsVus.ContainsKey([string]$ipDns)) { continue }
                            if ((@($refServeurs[$ipDns].roles) -join ' ') -notmatch '(?i)\bDNS\b') { continue }
                            $t0D = Get-Date
                            $okD = if ($Demo) { $true } else { Test-ResolutionDns -Serveur ([string]$ipDns) -Nom $nomTestDns -DelaiMs 2500 }
                            $nomD = [string]$refServeurs[$ipDns].nom
                            $controles += [pscustomobject]@{
                                id = ("DNS-" + $ipDns) -replace '[^A-Za-z0-9]', '-'; categorie = 'DNS'
                                libelle = "Résolution via $(if ($nomD) { "$nomD ($ipDns)" } else { [string]$ipDns })"; hote = [string]$ipDns
                                etat = $(if ($okD) { 'ok' } else { 'critique' }); ms = [int]((Get-Date) - $t0D).TotalMilliseconds; ports = @(); vu = (Get-Date).ToString('o')
                            }
                        }
                    }
                } catch {}

                & $jalon 'mémoire, sites'; . $pointCommandes   # (lot 185)
                # --- santé de l'infrastructure, complétée par le référentiel ---
                # Sans l'annuaire (conteneur Linux), Test-Infra ne produisait plus
                # qu'une ou deux lignes de DNS : la carte paraissait vide alors que
                # Phare surveille tout le parc. On la remplit avec ce qu'on SAIT
                # DÉJÀ — l'état relevé des équipements que le schéma désigne comme
                # importants — sans sonder quoi que ce soit de plus.
                if ($refServeurs.Count) {
                    $familles = @(
                        @{ cat = 'Annuaire';         motif = '(?i)\bAD\b|contr[ôo]leur|\bDNS\b|\bDHCP\b' }
                        @{ cat = 'Hyperviseurs';     motif = '(?i)esxi|hyperviseur|vcenter|vmware|hyper-?v|simplivity' }
                        @{ cat = 'Sauvegarde';       motif = '(?i)backup|veeam|avamar|sauvegarde' }
                        @{ cat = 'Bases de données'; motif = '(?i)\bsql\b|base de donn' }
                        @{ cat = 'Services';         motif = '(?i)\bweb\b|\bRDS\b|intranet|\bGED\b|messagerie|\bRH\b|WSUS|RADIUS' }
                    )
                    $dejaVus = @{}
                    foreach ($fam in $familles) {
                        foreach ($ipd in $refServeurs.Keys) {
                            if ($dejaVus.ContainsKey($ipd)) { continue }
                            $d = $refServeurs[$ipd]
                            $r = (@($d.roles) -join ' ')
                            if ($r -notmatch $fam.motif) { continue }
                            $dejaVus[$ipd] = $fam.cat
                            # Un serveur documenté mais jamais relevé n'a pas d'état :
                            # il relève des « écarts avec le schéma », pas de la santé.
                            # L'inclure produisait une alerte sur un équipement dont on
                            # ne sait rien.
                            if (-not $hotes.Contains([string]$ipd)) { continue }
                            $h = $hotes[[string]$ipd]
                            $etatC = if ([string]$h.etat -eq 'injoignable') { 'critique' }
                                     elseif ([string]$h.etat -eq 'ok') { 'ok' } else { 'inconnu' }
                            $msC = if ($null -ne $h.ms -and $h.ms -ge 0) { [int]$h.ms } else { -1 }
                            $controles += [pscustomobject]@{
                                id = ("REF-" + $ipd) -replace '[^A-Za-z0-9]', '-'
                                categorie = $fam.cat
                                libelle = [string]$d.nom
                                hote = [string]$ipd
                                etat = $etatC
                                ms = $msC
                                # `ports` sert au moteur d'alertes pour dire quels
                                # services sont fermés : y glisser les rôles faisait
                                # annoncer « Service injoignable : SimpliVity fermé ».
                                ports = @()
                                roles = @(@($d.roles) | Select-Object -First 3)
                                vu = (Get-Date).ToString('o')
                                # (lot 81, 16/11, « pourquoi 2 fois la même alerte ? » : SRV-WSUS en panne) Cette ligne n'est que le
                                # REFLET de l'état de la fiche de la machine. Surveillée, la machine porte déjà sa propre alerte
                                # « injoignable » (même cause, même instant) : une seconde, « infra-REF-… », se prenait en charge
                                # deux fois et comptait double (incidents, tuile Serveurs). Non surveillée, cette ligne reste la
                                # seule alerte. (Même règle que pour les certificats d'un serveur surveillé, plus bas.)
                                sansAlerte = [bool]$h.surveille
                            }
                        }
                    }
                    # Un serveur de la même FAMILLE que des serveurs documentés (même
                    # préfixe suivi d'un numéro, au moins deux frères au schéma), dans
                    # les sous-réseaux des serveurs, rejoint leur catégorie sous le nom
                    # qu'il se donne lui-même (02/11 : RDS7, 10.10.254.47, à côté de
                    # RDS1 à RDS6 et RDS8) :
                    #  - absent du schéma : marqué « absent du schéma » ;
                    #  - au schéma sous un autre nom (FMT-PROX-BKUP, rôle « Backup »,
                    #    anomalie « PDF indique RDS7 – DNS=fmt-prox-backup ») : il quitte
                    #    sa ligne d'avant, le nom du schéma en regard, à corriger.
                    $familleNom = @{}
                    try {
                    foreach ($ipd in @($dejaVus.Keys)) {
                        if ([string]$refServeurs[$ipd].nom -match '^(.*?[A-Za-z-])\d+$') {
                            $pf = $Matches[1].ToUpperInvariant()
                            if (-not $familleNom.ContainsKey($pf)) { $familleNom[$pf] = @{ cat = $dejaVus[$ipd]; n = 0 } }
                            $familleNom[$pf].n++
                        }
                    }
                    foreach ($ipk in @($hotes.Keys)) {
                        # (le nom d'abord : c'est le test le moins cher, sur 1 600 machines à chaque cycle)
                        $h = $hotes[$ipk]
                        $court = ([string]$h.nom -split '\.')[0]
                        if ($court -notmatch '^(.*?[A-Za-z-])\d+$') { continue }
                        $pfK = $Matches[1].ToUpperInvariant()
                        $fn = $familleNom[$pfK]
                        if (-not $fn -or $fn.n -lt 2 -or (& $horsZone $ipk)) { continue }
                        $idK = ("REF-" + $ipk) -replace '[^A-Za-z0-9]', '-'
                        $nomSchema = ''
                        if ($refServeurs.ContainsKey($ipk)) {
                            $nd = [string]$refServeurs[$ipk].nom
                            # au schéma sous un nom de la famille : il y est déjà
                            if ($nd -match '^(.*?[A-Za-z-])\d+$' -and $Matches[1].ToUpperInvariant() -eq $pfK) { continue }
                            $nomSchema = $nd
                            $controles = @($controles | Where-Object { $_.id -ne $idK })
                        }
                        $controles += [pscustomobject]@{
                            id = $idK; categorie = $fn.cat; libelle = $court.ToUpperInvariant(); hote = [string]$ipk
                            etat = $(if ([string]$h.etat -eq 'injoignable') { 'critique' } elseif ([string]$h.etat -eq 'ok') { 'ok' } else { 'inconnu' })
                            ms = $(if ($null -ne $h.ms -and $h.ms -ge 0) { [int]$h.ms } else { -1 })
                            ports = @(); roles = @(); vu = (Get-Date).ToString('o'); horsSchema = (-not $nomSchema); nomSchema = $nomSchema
                            sansAlerte = [bool]$h.surveille   # (lot 81) la machine surveillée porte déjà son alerte : voir plus haut
                        }
                    }
                    } catch {}   # une ligne de plus dans la carte ne vaut pas un cycle de collecte
                    # Les liaisons de site tiennent en une ligne : soixante-dix-sept
                    # routeurs dans cette carte la rendraient illisible.
                    # seulement les routeurs SURVEILLÉS : un lien coupé « normal » (routeur
                    # retiré de la surveillance par l'exploitant) n'est pas un incident
                    $rts = @($hotes.Values | Where-Object { [string]$_.type -eq 'Routeur' -and -not $_.local -and $_.surveille })
                    if ($rts.Count) {
                        $ko = @($rts | Where-Object { [string]$_.etat -eq 'injoignable' })
                        # Une ligne d'information, pas une alerte (02/11) : chaque routeur
                        # porte déjà la sienne, confirmée en trois minutes. Celle-ci
                        # rebondissait au moindre ping manqué (douze fois en trois jours,
                        # « Service injoignable : DITEP Ancrage »).
                        $controles += [pscustomobject]@{
                            id = 'LIAISONS-SITES'; categorie = 'Liaisons de site'
                            libelle = "$($rts.Count - $ko.Count) routeur(s) joignable(s) sur $($rts.Count)"
                            hote = ''; etat = $(if ($ko.Count -eq 0) { 'ok' } elseif ($ko.Count -le 2) { 'alerte' } else { 'critique' })
                            ms = -1
                            # (un site dont les deux interfaces du routeur sont muettes n'est nommé qu'une fois, 12/11)
                            ports = @($ko | ForEach-Object { [string]$_.site } | Select-Object -Unique | Select-Object -First 5 | ForEach-Object { [pscustomobject]@{ port = 0; nom = $_; ouvert = $false } })
                            vu = (Get-Date).ToString('o')
                            sansAlerte = $true
                        }
                    }
                }
                # Certificats : une ligne chacun dans la carte de santé. Ceux d'un
                # serveur surveillé y figurent pour l'inventaire, mais c'est la
                # machine qui porte l'alerte (sansAlerte) : pas de doublon.
                foreach ($ce in $certifs.Values) {
                    $controles += [pscustomobject]@{
                        id = 'CERT-' + ($ce.cle -replace '[^A-Za-z0-9]', '-'); categorie = 'Certificats'
                        libelle = [string]$ce.libelle; hote = $(if ($ce.ip) { [string]$ce.ip } else { [string]$ce.hote })
                        etat = [string]$ce.etat; ms = -1; ports = @(); vu = [string]$ce.lu
                        raison = [string]$ce.raison; detail = [string]$ce.raison
                        sansAlerte = [bool]($ce.cle -like 'hote|*')
                    }
                }
                # La télé du mur : si son mini PC ne lit plus Phare (navigateur figé,
                # mise en veille, réseau), personne ne s'en aperçoit — on compte
                # justement sur elle pour voir (03/11). Elle relit l'état toutes les
                # 5 s : cinq minutes de silence ne sont pas un hasard.
                foreach ($ipT in @($Partage.TeleAdresses | Where-Object { $_ })) {
                    $vuT = $Partage.TeleVue[$ipT]
                    $depuisT = if ($null -ne $vuT) { [datetime]$vuT } else { [datetime]$Partage.TeleDepart }
                    $muette = ((Get-Date) - $depuisT).TotalMinutes -ge 5
                    $controles += [pscustomobject]@{
                        id = 'TELE-' + ($ipT -replace '[^0-9]', '-'); categorie = 'Affichage'
                        libelle = "Télé du mur ($ipT)"; hote = $ipT
                        etat = $(if ($muette) { 'alerte' } else { 'ok' }); ms = -1; ports = @()
                        vu = $(if ($null -ne $vuT) { ([datetime]$vuT).ToString('o') } else { '' })
                        raison = $(if (-not $muette) { 'lit Phare' }
                                   elseif ($null -ne $vuT) { "La télé ne lit plus Phare depuis $(([datetime]$vuT).ToString('HH:mm')) : navigateur figé, mise en veille ou réseau" }
                                   else { "La télé n'a pas lu Phare depuis son redémarrage : navigateur fermé, mise en veille ou réseau" })
                    }
                }

                # (lot 184) un nouveau réseau hors des sites, jamais rangé : une alerte chacun, jusqu'à ce qu'il soit rangé ou ignoré
                foreach ($riA in @($reseauxSignalesActifs)) {
                    $cA = [string]$riA.cidr
                    $srcA = @(@($riA.sources) | ForEach-Object { switch ([string]$_) { 'unifi-appareil' { 'équipement UniFi' } 'unifi-filaire' { 'client filaire UniFi' } 'unifi-wifi' { 'client Wi-Fi' } 'lldp' { 'voisin LLDP' } 'glpi' { 'GLPI' } default { [string]$_ } } } | Select-Object -Unique)
                    $ouA = @()
                    if ($riA.siteUnifi) { $ouA += "site UniFi « $($riA.siteUnifi) »" }
                    if ($riA.indice -and $riA.indice.site) { $ouA += "près de $($riA.indice.site)" }
                    if ($riA.ssid) { $ouA += "Wi-Fi « $($riA.ssid) »" }
                    $vuA = ''; try { $vuA = ([datetime]$reseauxSignales.connus[$cA].le).ToString('dd/MM à HH:mm') } catch {}
                    $controles += [pscustomobject]@{
                        id = 'RESEAU-' + ($cA -replace '[^0-9]', '-'); categorie = 'Réseau'; libelle = "Nouveau réseau $cA"; hote = $cA
                        etat = 'alerte'; ms = -1; ports = @(); vu = [string]$riA.dernier
                        raison = "Nouveau réseau hors des sites : $([int]$riA.adresses) adresse$(if ([int]$riA.adresses -gt 1) { 's' }) vue$(if ([int]$riA.adresses -gt 1) { 's' })$(if ($srcA.Count) { ' (' + ($srcA -join ', ') + ')' })$(if ($ouA.Count) { ', ' + ($ouA -join ', ') })$(if ($vuA) { ", depuis le $vuA" }) — à ranger dans Vue d'ensemble › Réseau › Réseaux hors des sites (nouveau site, Wi-Fi ou réseau d'un site), ou à ignorer"
                        site = $(if ($riA.indice -and $riA.indice.site) { [string]$riA.indice.site } else { '' })
                    }
                }

                # Les SERVICES EN LIGNE (13/11) : leurs pages de statut, toutes les 5 minutes (ouvrier de
                # fond, 2 minutes au plus) ; la lecture rendue est interprétée ici (Read-StatutService)
                if ($servicesEnVol -and ($servicesEnVol.async.IsCompleted -or $maintenant -gt $servicesEnVol.echeance)) {
                    $lusS = @()
                    if ($servicesEnVol.async.IsCompleted) { try { $lusS = @($servicesEnVol.ps.EndInvoke($servicesEnVol.async)) } catch {} }
                    else { try { $servicesEnVol.ps.Stop() } catch {} }
                    try { $servicesEnVol.ps.Dispose() } catch {}
                    $servicesEnVol = $null
                    if ($lusS.Count) { try { & $integrerServices $lusS; $servicesLu = $maintenant } catch { $Partage.Erreur = "Services en ligne : $($_.Exception.Message)" } }
                }
                if (-not $servicesEnVol -and $maintenant -ge $prochainServices -and -not $Demo) {
                    $prochainServices = $maintenant.AddSeconds((& $cad 'phare:services'))   # (ADRIA, 09/12) 5 min, réglable
                    $srcS = @($script:SERVICES_EN_LIGNE | Where-Object { & $serviceSuivi $_ } | ForEach-Object { @{ cle = [string]$_.cle; url = [string]$_.url } })
                    if ($srcS.Count) {
                        try {
                            $psSvc = & $nouveauTravail $script:TravailServices
                            $null = $psSvc.AddArgument(@{ sources = $srcS })
                            $servicesEnVol = @{ ps = $psSvc; async = $psSvc.BeginInvoke(); echeance = $maintenant.AddMinutes(2) }
                        } catch {}
                    }
                }

                # La TÉLÉPHONIE (12/11) : chaque autocom, une fois par minute — son port
                # 443 et son certificat (ouvrier de fond). Trois échecs de suite et il
                # « ne répond plus depuis le datacenter » ; un contrôle chacun, dans la
                # santé de l'infrastructure. Un candidat que le schéma ne nomme pas
                # n'est montré qu'une fois joint.
                for ($iT = $autocomsEnVol.Count - 1; $iT -ge 0; $iT--) {
                    $wT = $autocomsEnVol[$iT]
                    if (-not $wT.async.IsCompleted -and $maintenant -le $wT.echeance) { continue }
                    $lecT = $null
                    if ($wT.async.IsCompleted) { try { $oT = $wT.ps.EndInvoke($wT.async); if ($oT -and $oT.Count) { $lecT = $oT[0] } } catch {} }
                    else { try { $wT.ps.Stop() } catch {} }
                    try { $wT.ps.Dispose() } catch {}
                    $autocomsEnVol.RemoveAt($iT)
                    $aT = $autocoms[[string]$wT.ip]; if (-not $aT) { continue }
                    if ($lecT -and $lecT.joint) {
                        if ($aT.ok -ne $true) { $aT.depuis = $maintenant }
                        $aT.ok = $true; $aT.echecs = 0; $aT.vu = $maintenant
                        if ($lecT.sujet) { $aT.sujet = [string]$lecT.sujet; if ([string]$lecT.sujet -match '(?i)mitel|mivoice') { $aT.mitel = $true } }
                    }
                    else {
                        $aT.echecs = [int]$aT.echecs + 1
                        if ($aT.echecs -ge 3 -and $aT.ok -eq $true) { $aT.ok = $false; $aT.depuis = $maintenant }
                    }
                }
                if (-not $autocomsEnVol.Count -and $maintenant -ge $prochaineSondeAutocoms -and $autocoms.Count -and -not $Demo) {
                    $prochaineSondeAutocoms = $maintenant.AddSeconds(60)
                    foreach ($aT in @($autocoms.Values)) {
                        try {
                            $psT = & $nouveauTravail $travailAutocom
                            $null = $psT.AddArgument([string]$aT.ip).AddArgument(3000)
                            $autocomsEnVol.Add(@{ ip = [string]$aT.ip; ps = $psT; async = $psT.BeginInvoke(); echeance = $maintenant.AddSeconds(15) })
                        } catch {}
                    }
                }
                # (lot 280) LES PAGES WEB SURVEILLÉES ($travailPageWeb) : chaque minute. Trois échecs de suite (trois minutes)
                # et la page « ne répond plus » (pageWebEtat.ok = faux) : Get-AlertesMachine en fait une alerte critique, que la
                # télé montre en grand (tele.js, genre « web »). Une seule réponse la rétablit.
                for ($iW = $pagesEnVol.Count - 1; $iW -ge 0; $iW--) {
                    $wW = $pagesEnVol[$iW]
                    if (-not $wW.async.IsCompleted -and $maintenant -le $wW.echeance) { continue }
                    $lecW = $null
                    if ($wW.async.IsCompleted) {
                        try { $oW = $wW.ps.EndInvoke($wW.async); if ($oW -and $oW.Count) { $lecW = $oW[0] } } catch {}
                        try { $wW.ps.Dispose() } catch {}
                    }
                    # (ses délais sont bornés : ne devrait pas arriver ; l'arrêt est demandé sans l'attendre)
                    else { try { $null = $wW.ps.BeginStop($null, $null) } catch {} }
                    $pagesEnVol.RemoveAt($iW)
                    $rW = $hotes[[string]$wW.ip]
                    if (-not $rW -or [string]$rW.pageWeb -ne [string]$wW.url) { continue }   # oubliée, ou une autre adresse entre-temps
                    $avW = if ($rW.Contains('pageWebEtat') -and $rW.pageWebEtat -and [string]$rW.pageWebEtat.url -eq [string]$wW.url) { $rW.pageWebEtat } else { $null }
                    $okAvW = if ($avW) { $avW.ok } else { $null }
                    $nW = $maintenant.ToString('o')
                    # (relu de hotes.json, une date ISO revient en [datetime] : la rendre en ISO, pas au format de la culture)
                    $isoW = { param($v) $d = ConvertTo-DateLue $v; if ($d) { $d.ToString('o') } else { $null } }
                    $depAvW = if ($avW) { & $isoW $avW.depuis } else { $null }
                    if ($lecW -and $lecW.ok) {
                        $rW.pageWebEtat = [ordered]@{ url = [string]$wW.url; ok = $true; echecs = 0; code = [int]$lecW.code; ms = [int]$lecW.ms; cause = ''; titre = [string]$lecW.titre
                            vu = $nW; repondu = $nW; premierEchec = $null; depuis = $(if ($okAvW -eq $true -and $depAvW) { $depAvW } else { $nW }) }
                    }
                    else {
                        $echW = $(if ($avW -and $null -ne $avW.echecs) { [int]$avW.echecs } else { 0 }) + 1
                        $prW = if ($echW -gt 1 -and $avW) { & $isoW $avW.premierEchec } else { $null }
                        if (-not $prW) { $prW = $nW }
                        $okW = if ($echW -ge 3) { $false } else { $okAvW }
                        $depW = if ($okW -eq $false -and $okAvW -ne $false) { $prW } else { $depAvW }
                        $rW.pageWebEtat = [ordered]@{ url = [string]$wW.url; ok = $okW; echecs = $echW; code = $(if ($lecW) { [int]$lecW.code } else { 0 }); ms = $(if ($lecW) { [int]$lecW.ms } else { 0 })
                            cause = $(if ($lecW -and $lecW.cause) { [string]$lecW.cause } else { 'pas de réponse de l''ouvrier' }); titre = $(if ($avW) { [string]$avW.titre } else { '' })
                            vu = $nW; repondu = $(if ($avW) { & $isoW $avW.repondu } else { $null }); premierEchec = $prW; depuis = $depW }
                    }
                }
                if (-not $pagesEnVol.Count -and $maintenant -ge $prochaineSondePages -and -not $Demo) {
                    $prochaineSondePages = $maintenant.AddSeconds(60)
                    foreach ($rW in @($hotes.Values | Where-Object { $_.Contains('pageWeb') -and [string]$_.pageWeb })) {
                        try {
                            $psW = & $nouveauTravail $travailPageWeb
                            $null = $psW.AddArgument([string]$rW.pageWeb).AddArgument(15000)
                            $pagesEnVol.Add(@{ ip = [string]$rW.ip; url = [string]$rW.pageWeb; ps = $psW; async = $psW.BeginInvoke(); echeance = $maintenant.AddSeconds(40) })
                        } catch {}
                    }
                }
                # (lot 281) LE TEMPS QU'IL FAIT ($travailMeteo) : tous les quarts d'heure ; une lecture ratée, refaite 5 minutes après
                if ($meteoEnVol -and ($meteoEnVol.async.IsCompleted -or $maintenant -gt $meteoEnVol.echeance)) {
                    $lecM = $null
                    if ($meteoEnVol.async.IsCompleted) {
                        try { $oM = $meteoEnVol.ps.EndInvoke($meteoEnVol.async); if ($oM -and $oM.Count) { $lecM = $oM[0] } } catch {}
                        try { $meteoEnVol.ps.Dispose() } catch {}
                    }
                    else { try { $null = $meteoEnVol.ps.BeginStop($null, $null) } catch {} }
                    $meteoEnVol = $null
                    if ($lecM -and $lecM.ok) {
                        $meteoPub = [ordered]@{ code = $lecM.code; temp = $lecM.temp; vent = $lecM.vent; ventDir = $lecM.ventDir; nuages = $lecM.nuages; releve = [string]$lecM.releve
                            lu = $maintenant.ToString('o'); lieu = $meteoLieu; lat = $meteoLat; lon = $meteoLon }
                        $meteoLuLe = $maintenant; $meteoCause = ''
                    }
                    else {
                        $meteoCause = if ($lecM -and $lecM.cause) { [string]$lecM.cause } else { 'pas de réponse en 40 s' }
                        $prochaineMeteo = $maintenant.AddMinutes(5)
                        if ($meteoPub -and $meteoLuLe -and ($maintenant - $meteoLuLe).TotalHours -gt 2) { $meteoPub = $null }
                    }
                    # le résumé pour /api/sante : de quoi voir, sans connexion, que la météo arrive (ou pourquoi elle manque)
                    $Partage.Meteo = [ordered]@{ lu = $(if ($meteoLuLe) { $meteoLuLe.ToString('o') } else { $null }); code = $(if ($meteoPub) { $meteoPub.code } else { $null })
                        temp = $(if ($meteoPub) { $meteoPub.temp } else { $null }); cause = $(if ($meteoCause) { $meteoCause } else { $null }) }
                }
                if (-not $meteoEnVol -and $meteoActive -and -not $Demo -and $maintenant -ge $prochaineMeteo) {
                    $prochaineMeteo = $maintenant.AddMinutes(15)
                    try {
                        $psM = & $nouveauTravail $travailMeteo
                        $null = $psM.AddArgument($meteoUrl).AddArgument(12)
                        $meteoEnVol = @{ ps = $psM; async = $psM.BeginInvoke(); echeance = $maintenant.AddSeconds(40) }
                    } catch { $meteoCause = (([string]$_.Exception.Message) -replace '\s+', ' ').Trim() }
                }
                # les machines apparues depuis 24 heures, recomptées chaque minute
                if (($maintenant - $dernierCompteNeuves).TotalSeconds -ge 60) {
                    $dernierCompteNeuves = $maintenant; $borneN = $maintenant.AddHours(-24); $nN = 0
                    foreach ($rN in @($hotes.Values)) { if ($rN.premierVu) { $dN = ConvertTo-DateLue $rN.premierVu; if ($dN -and $dN -ge $borneN) { $nN++ } } }
                    $nouvelles24h = $nN
                }
                $telephoniePub = [System.Collections.Generic.List[object]]::new()
                foreach ($aT in @($autocoms.Values)) {
                    if ([string]$aT.source -ne 'schema' -and $null -eq $aT.vu) { continue }
                    # (13/11, sa réponse : « tout est indiqué dans l'onglet 2 » du schéma réseau) Les BÂTIMENTS du
                    # site de l'autocom, quand le schéma en nomme plusieurs sur sa fiche — « RHJ Quimper / Cap
                    # Logement / ACT » : trois bâtiments raccordés au même autocom. Ils comptent avec ce qui en dépend.
                    $batT = @()
                    if ($aT.siteCidr -and $refSites.ContainsKey([string]$aT.siteCidr)) {
                        $batT = @(([string]$refSites[[string]$aT.siteCidr].nom) -split '\s+/\s+' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                        if ($batT.Count -lt 2) { $batT = @() }
                    }
                    # (13/11) ce qui dépend de lui, déclaré depuis Phare : un site (sous son nom du moment ;
                    # oublié, il ne paraît plus) ou un bâtiment nommé — ils comptent avec ceux du schéma
                    $declT = [System.Collections.Generic.List[object]]::new()
                    foreach ($dT in @($autocomsSites | Where-Object { [string]$_.autocom -eq [string]$aT.ip })) {
                        $nomDT = [string]$dT.nom
                        if ($dT.cidr) {
                            $sxD = if ($inventaire -and $inventaire.sites) { @($inventaire.sites | Where-Object { [string]$_.cidr -eq [string]$dT.cidr })[0] } else { $null }
                            if (-not $sxD) { continue }
                            $nomDT = [string]$sxD.nom
                        }
                        elseif ($batT -icontains $nomDT) { continue }   # (déjà nommé par le schéma : pas deux fois)
                        $declT.Add([ordered]@{ cidr = [string]$dT.cidr; nom = $nomDT; par = [string]$dT.par; le = [string]$dT.le })
                    }
                    # (lot 70) un site que le schéma donne à cet autocom, DÉCLARÉ depuis Phare pour un autre, ne
                    # compte plus ici (RHJ-Concarneau, passé de l'autocom Massé à celui de RHJ : « 9 sites » restait)
                    $ailleursT = @($autocomsSites | Where-Object { $_.cidr -and [string]$_.autocom -ne [string]$aT.ip } | ForEach-Object { [string]$_.cidr })
                    $sitesT = @(foreach ($nmT in @($aT.sites)) {
                            $cdT = @($refSites.Keys | Where-Object { [string]$refSites[$_].nom -eq [string]$nmT })[0]
                            if ($cdT -and $ailleursT -contains [string]$cdT) { continue }
                            [string]$nmT
                        })
                    $nST = $sitesT.Count + $declT.Count + [Math]::Max(0, $batT.Count - 1)
                    $quoiT = if ($batT.Count -or @($declT | Where-Object { -not $_.cidr }).Count) { 'sites ou bâtiments' } else { 'sites' }
                    # le nom du site tel que Phare l'affiche aujourd'hui (« Masse », et non le « Ty Masse » du schéma)
                    $siteT = ''
                    if ($aT.siteCidr -and $inventaire -and $inventaire.sites) { $sxT = @($inventaire.sites | Where-Object { [string]$_.cidr -eq [string]$aT.siteCidr })[0]; if ($sxT) { $siteT = [string]$sxT.nom } }
                    $nomT = if ($siteT) { "Autocom $siteT" } else { [string]$aT.nom }
                    $etatT = if ($aT.ok -eq $true) { 'ok' } elseif ($aT.ok -eq $false) { 'alerte' } else { 'inconnu' }
                    $raisonT = if ($aT.ok -eq $true) { $(if ($nST -gt 1) { "répond · $nST $quoiT en dépendent" } else { 'répond' }) }
                               elseif ($aT.ok -eq $false) { 'Ne répond plus depuis le datacenter' + $(if ($nST -gt 1) { " : $nST $quoiT en dépendent" } else { '' }) }
                               else { 'pas encore joint depuis le datacenter' }
                    $controles += [pscustomobject]@{
                        id = 'TEL-' + ([string]$aT.ip -replace '[^0-9]', '-'); categorie = 'Téléphonie'; libelle = $nomT; hote = [string]$aT.ip
                        etat = $etatT; ms = -1; ports = @(); vu = $(if ($aT.vu) { ([datetime]$aT.vu).ToString('o') } else { '' }); raison = $raisonT; site = $siteT; typeCible = 'Autocom'
                    }
                    $telephoniePub.Add([ordered]@{ ip = [string]$aT.ip; nom = $nomT; site = $siteT; siteCidr = [string]$aT.siteCidr; sites = @($sitesT); batiments = @($batT); declares = @($declT.ToArray()); etat = $etatT; mitel = [bool]$aT.mitel
                            depuis = $(if ($aT.depuis) { ([datetime]$aT.depuis).ToString('o') } else { $null }); vu = $(if ($aT.vu) { ([datetime]$aT.vu).ToString('o') } else { $null }) })
                }

                # La ROUTE DES SITES (12/11) : par quel datacenter passe le trafic ? Les
                # routeurs Orange des datacenters ne répondent pas au ping, mais celui
                # qui achemine le trafic répond « durée de vie dépassée » quand on vise
                # un site à 2 sauts (le 1er est le pare-feu). Trois sondes à la fois (2,
                # 3 et 4 sauts) vers le routeur d'un site, par l'utilitaire ping (iputils
                # est dans l'image), toutes les 3 minutes — une minute après une sonde
                # sans réponse, vers un autre site. Une bascule n'est retenue qu'au second
                # relevé concordant : une sonde isolée ne fait pas une panne.
                if ($sondeRoute -and ((@($sondeRoute.procs | Where-Object { -not $_.HasExited }).Count -eq 0) -or ((Get-Date) - $sondeRoute.debut).TotalSeconds -gt 15)) {
                    $sautsR = [System.Collections.Generic.List[string]]::new()
                    foreach ($pR in $sondeRoute.procs) {
                        try {
                            if (-not $pR.HasExited) { $pR.Kill() }
                            else { $oR = $pR.StandardOutput.ReadToEnd(); if ($oR -match 'From (\d{1,3}(?:\.\d{1,3}){3})[^\r\n]*exceeded') { $sautsR.Add($Matches[1]) } }
                        } catch {} finally { try { $pR.Dispose() } catch {} }
                    }
                    $dcVu = $null
                    foreach ($sR in $sautsR) { $dcVu = @($datacenters | Where-Object { [string]$_.routeur.ip -eq $sR })[0]; if ($dcVu) { break } }
                    if ($dcVu) {
                        $ipVu = [string]$dcVu.routeur.ip
                        $routeDc.le = $maintenant; $routeDc.cible = [string]$sondeRoute.cible
                        if (-not $routeDc.via -or $ipVu -eq $routeDc.via) {
                            if (-not $routeDc.via) { $routeDc.depuis = $maintenant }
                            $routeDc.via = $ipVu; $routeDc.dc = [string]$dcVu.nom; $routeDc.candidat = ''; $routeDc.fois = 0
                        }
                        else {
                            if ($routeDc.candidat -eq $ipVu) { $routeDc.fois++ } else { $routeDc.candidat = $ipVu; $routeDc.fois = 1 }
                            if ($routeDc.fois -ge 2) {
                                $ancienDc = $routeDc.dc
                                $routeDc.via = $ipVu; $routeDc.dc = [string]$dcVu.nom; $routeDc.depuis = $maintenant; $routeDc.candidat = ''; $routeDc.fois = 0
                                & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = "Route des sites : le trafic passe désormais par $($dcVu.nom) ($($dcVu.role)), et non plus par $ancienDc"; categorie = 'Datacenter'; cible = $ipVu; de = $null; vers = 'info' })
                            }
                        }
                        $prochaineSondeRoute = $maintenant.AddMinutes(3)
                    }
                    else { $prochaineSondeRoute = $maintenant.AddMinutes(1); $rangSondeRoute++ }
                    $sondeRoute = $null
                }
                if (-not $sondeRoute -and $maintenant -ge $prochaineSondeRoute -and $datacenters.Count) {
                    $prochaineSondeRoute = $maintenant.AddMinutes(3)
                    # un routeur de site qui répond (ni dans un datacenter, ni à la DG)
                    $ciblesR = @($hotes.Values | Where-Object { [string]$_.type -eq 'Routeur' -and [string]$_.roleReseau -eq 'routeur' -and [string]$_.etat -eq 'ok' -and ([string]$_.ip) -match '^10\.10\.\d+\.150$' } | Sort-Object { [version]([string]$_.ip) })
                    if ($ciblesR.Count) {
                        $cibleR = [string]$ciblesR[$rangSondeRoute % $ciblesR.Count].ip
                        $procsR = [System.Collections.Generic.List[object]]::new()
                        foreach ($ttlR in 2, 3, 4) {
                            try {
                                $psiR = [System.Diagnostics.ProcessStartInfo]::new('ping', "-n -c 1 -t $ttlR -W 2 $cibleR")
                                $psiR.RedirectStandardOutput = $true; $psiR.RedirectStandardError = $true; $psiR.UseShellExecute = $false; $psiR.CreateNoWindow = $true
                                $procsR.Add([System.Diagnostics.Process]::Start($psiR))
                            } catch {}
                        }
                        if ($procsR.Count) { $sondeRoute = @{ procs = $procsR; debut = Get-Date; cible = $cibleR } }
                    }
                }
                # route connue : un routeur de datacenter a répondu ces 30 dernières minutes
                $routeConnue = [bool]($routeDc.via -and $routeDc.le -and ($maintenant - [datetime]$routeDc.le).TotalMinutes -lt 30)

                # Les DATACENTERS (12/11) : un contrôle chacun, porté sur la carte par
                # leur site. L'état de leur nœud SimpliVity et la route des sites. Un
                # datacenter qui tombe pendant que l'autre tient est orange (l'autre
                # prend le relais) ; les deux à la fois, rouge ; le trafic passé par le
                # secours, orange sur le nominal (« Bascule »).
                $etatsNoeudsDc = @{}
                foreach ($dcN in $datacenters) {
                    $ipN = if ($dcN.noeud) { [string]$dcN.noeud.ip } else { '' }
                    $etatsNoeudsDc[[string]$dcN.cle] = if ($ipN -and $hotes.Contains($ipN)) { [string]$hotes[$ipN].etat } else { '' }
                }
                foreach ($dcC in $datacenters) {
                    $autreC = @($datacenters | Where-Object { [string]$_.cle -ne [string]$dcC.cle })[0]
                    $koC = $etatsNoeudsDc[[string]$dcC.cle] -eq 'injoignable'
                    $autreKoC = $autreC -and $etatsNoeudsDc[[string]$autreC.cle] -eq 'injoignable'
                    $porteC = $routeConnue -and $routeDc.via -eq [string]$dcC.routeur.ip
                    $nomNC = "$($dcC.noeud.simplivity) ($($dcC.noeud.nom))"
                    $etatC = 'ok'
                    $raisonC = if ($porteC) { 'achemine le trafic des sites' } elseif ($routeConnue) { 'prêt à prendre le relais' } else { 'en ordre' }
                    if ($koC -and $autreKoC) { $etatC = 'critique'; $raisonC = "Les deux datacenters ne répondent plus : le nœud $nomNC est muet, comme celui $(if ([string]$autreC.nom -match '^[AEIOUYÉÈaeiouyéè]') { "d'" } else { 'de ' })$($autreC.nom)" }
                    elseif ($koC) {
                        $etatC = 'alerte'
                        $raisonC = "Le nœud $nomNC ne répond plus" + $(if (-not $autreC) { '' } elseif ([string]$dcC.role -eq 'secours') { " : plus de secours si $($autreC.nom) tombe" } else { " — $($autreC.nom) ($($autreC.role)) prend le relais" })
                    }
                    elseif ([string]$dcC.role -eq 'nominal' -and $routeConnue -and $autreC -and $routeDc.via -eq [string]$autreC.routeur.ip) {
                        $etatC = 'alerte'; $raisonC = "Bascule : le trafic des sites passe par $($autreC.nom) ($($autreC.role)) depuis $(([datetime]$routeDc.depuis).ToString('dd/MM HH:mm'))"
                    }
                    $controles += [pscustomobject]@{
                        id = 'DC-' + [string]$dcC.cle; categorie = 'Datacenters'; libelle = "Datacenter $($dcC.nom) ($($dcC.role))"; hote = [string]$dcC.routeur.ip
                        etat = $etatC; ms = -1; ports = @(); vu = $maintenant.ToString('o'); raison = $raisonC; site = [string]$dcC.nom; typeCible = 'Datacenter'
                    }
                }
                # (13/11) une panne d'un service en ligne suivi, qui touche vraiment le service : une alerte
                foreach ($srcS in $script:SERVICES_EN_LIGNE) {
                    if (-not (& $serviceSuivi $srcS)) { continue }
                    $cleC = [string]$srcS.cle
                    # (lot 67) juste après un démarrage, la page pas encore relue (vingt minutes au plus) :
                    # l'alerte ouverte reste telle quelle, sans « rétabli » ni nouvelle confirmation
                    if (-not $servicesRelus.ContainsKey($cleC) -and ($maintenant - $demarrageServices).TotalMinutes -lt 20) {
                        $aO = @($alertes.Values | Where-Object { [string]$_.type -eq "infra-SVC-$cleC" }) | Select-Object -First 1
                        if ($aO) {
                            $controles += [pscustomobject]@{ id = 'SVC-' + $cleC; categorie = 'Services en ligne'; libelle = [string]$srcS.nom; hote = [string]$aO.cible
                                etat = $(if ([string]$aO.gravite -eq 'critique') { 'critique' } else { 'alerte' }); ms = -1; ports = @(); vu = $maintenant.ToString('o'); raison = [string]$aO.raison }
                        }
                        continue
                    }
                    $cS = $null; try { $cS = Get-ControleService -Source $srcS -Etat $servicesEtat[$cleC] -Maintenant $maintenant } catch {}
                    if ($cS) { $controles += $cS }
                }
                # (lot 75) les conteneurs Docker de la machine qui héberge Phare : la liste écrite par la tâche planifiée du
                # serveur, relue toutes les 10 s (lot 93 ; 20 avant) ; un contrôle en défaut par conteneur tombé, défaillant ou disparu
                # (lot 117) les baux DHCP envoyés par les serveurs DHCP, relus chaque minute (appliqués au reclassement)
                try {
                    if (($maintenant - $bauxDhcpLuA).TotalSeconds -ge 60) {
                        $bauxDhcpLuA = $maintenant
                        $bauxDhcp = Read-BauxDhcp -Dossier $dossierDhcpJ -FraicheurMinutes $fraicheurDhcp -Maintenant $maintenant
                        $Partage.Dhcp = Get-ResumeDhcp $bauxDhcp
                    }
                } catch {}
                # (ADRIA, modification locale) les tâches planifiées des serveurs Windows, relues chaque minute : chaque envoi va
                # sur la machine de l'adresse qui l'a fait (rec.tachesWin) ; une machine qui n'a plus d'envoi perd le champ.
                # Les alertes en sont tirées plus bas (Get-AlertesMachine), la fiche les montre (/api/machines).
                try {
                    if (($maintenant - $tachesSrvLuA).TotalSeconds -ge 60) {
                        $tachesSrvLuA = $maintenant
                        $tachesSrv = Read-TachesServeurs -Dossier $dossierTachesSrvJ -Maintenant $maintenant
                        foreach ($rT in @($hotes.Values)) {
                            $ipT = [string]$rT.ip
                            if ($tachesSrv.ContainsKey($ipT)) { $rT['tachesWin'] = $tachesSrv[$ipT] }
                            elseif ($rT.Contains('tachesWin')) { $rT.Remove('tachesWin') }
                        }
                    }
                } catch { $Partage.Erreur = "Tâches planifiées des serveurs : $($_.Exception.Message)" }
                try { if (($maintenant - $etatPcLuA).TotalSeconds -ge 30) { $etatPcLuA = $maintenant; $null = Update-EtatPostes -Dossier $dossierEtatPcJ -Hotes $hotes -Maintenant $maintenant } }
                catch { $Partage.Erreur = "État des PC : $($_.Exception.Message)" }
                try {
                    if (($maintenant - $conteneursLuA).TotalSeconds -ge 10) { $conteneursLuA = $maintenant; $conteneursEtat = Read-ConteneursDocker -Chemin $cheminConteneurs }
                    if ($conteneursEtat -and $hotes.Contains($ipLocale)) {
                        $nomMachineCV = if ($hotes[$ipLocale].nom) { ([string]$hotes[$ipLocale].nom -split '\.')[0] } else { 'SRV-Docker' }
                        foreach ($cCV in @(Get-ControlesConteneurs -Etat $conteneursEtat -Vus $conteneursVus -Hote ([string]$ipLocale) -Machine $nomMachineCV -Maintenant $maintenant)) { $controles += $cCV }
                        $sigCV = (@($conteneursVus.Keys) | Sort-Object) -join '|'
                        if ($sigCV -ne $conteneursVusSig -or ($maintenant - $conteneursVusSauveA).TotalHours -ge 6) {
                            $conteneursVusSig = $sigCV; $conteneursVusSauveA = $maintenant
                            [IO.File]::WriteAllText("$cheminConteneursVus.tmp", ($conteneursVus | ConvertTo-Json)); [IO.File]::Move("$cheminConteneursVus.tmp", $cheminConteneursVus, $true)
                        }
                    }
                } catch {}

                # (lot 118) les versions dans les conteneurs : fichier du serveur et fins de support relus chaque minute ; une alerte par
                # conteneur en marche à risque (plus suivi, ou faille connue). Le retard de correctifs est montré, sans alerter.
                try {
                    if (($maintenant - $versionsLuA).TotalSeconds -ge 60) {
                        $versionsLuA = $maintenant
                        $versionsLues = Read-VersionsConteneurs -Chemin $cheminVersionsC
                        $finsSupport = Read-FinsSupport -Chemin $cheminFinsC -Livre $livreFinsC -Maintenant $maintenant
                        $versionsBilan = Get-BilanVersionsConteneurs -Etat $conteneursEtat -Lus $versionsLues -Fins $finsSupport -AvisParCle $avisConteneurs -Maintenant $maintenant -VersionsConnues @{ glpi = [string]$glpiVersion } -Scripts $scriptsConteneurs
                        $bilanGlpiVersion = [string]$glpiVersion   # (lot 279) la version de GLPI que ce bilan connaît (voir la veille)
                        $Partage.VersionsConteneurs = [ordered]@{ lu = [string]$versionsBilan.lu; exactes = [bool]$versionsBilan.exactes; perime = [bool]$versionsBilan.perime; finsLu = [string]$versionsBilan.finsLu
                            conteneurs = @($versionsBilan.conteneurs).Count; aRisque = [int]$versionsBilan.nRisque; enRetard = [int]$versionsBilan.nRetard; inconnus = [int]$versionsBilan.nInconnu }
                        # (lot 150) une version a changé (mise à jour d'un conteneur, relue en deux minutes par le lecteur du
                        # serveur) : la veille repasse au tour suivant, sans attendre son heure — la nouvelle version est-elle
                        # encore visée par un avis ?
                        $sigV = (@(foreach ($cV in @($versionsBilan.conteneurs)) { if ([string]$cV.etat -eq 'running') { foreach ($pV in @($cV.composants)) { if ($pV.v) { "$($cV.nom):$($pV.k)=$($pV.v)" } } } }) | Sort-Object) -join '|'
                        if ($versionsSigV -and $sigV -ne $versionsSigV -and $veilleActive -and $null -eq $veilleEnVol) { $veilleProchain = $maintenant }
                        $versionsSigV = $sigV
                    }
                    if ($versionsBilan -and $hotes.Contains($ipLocale)) {
                        foreach ($cVC in @(Get-ControlesVersions -Bilan $versionsBilan -Hote ([string]$ipLocale) -Maintenant $maintenant)) { $controles += $cVC }
                    }
                } catch { $Partage.Erreur = "Versions des conteneurs : $($_.Exception.Message)" }

                # (lot 175) les bibliothèques : le fichier du lecteur relu quand il change (regardé chaque minute) ; le bilan refait
                # quand ce fichier, les empreintes reconnues, les failles d'OSV ou la liste des conteneurs en marche changent
                try {
                    if (($maintenant - $bibControleA).TotalSeconds -ge 60) {
                        $bibControleA = $maintenant
                        $qBib = if ([IO.File]::Exists($cheminBib)) { [IO.File]::GetLastWriteTimeUtc($cheminBib) } else { [datetime]::MinValue }
                        if ($qBib -ne $bibLuQuand) {
                            $bibLuQuand = $qBib; $bibLues = $(if ($qBib -ne [datetime]::MinValue) { Read-BibliothequesConteneurs -Chemin $cheminBib } else { $null }); $bibARefaire = $true
                            # un conteneur relu (mis à jour) : ses fichiers et ses paquets nouveaux sont demandés sans attendre
                            if ($null -eq $empJsEnVol) { $empJsProchain = $maintenant }; if ($null -eq $osvEnVol) { $osvProchain = $maintenant.AddMinutes(2) }
                        }
                        $bibEnMarche = if ($conteneursEtat -and -not $conteneursEtat.erreur) { [string[]]@($conteneursEtat.liste | Where-Object { [string]$_.etat -eq 'running' } | ForEach-Object { [string]$_.nom }) } else { $null }
                        $sigM = if ($null -eq $bibEnMarche) { '-' } else { $bibEnMarche -join '|' }
                        if ($sigM -ne $bibSigMarche) { $bibSigMarche = $sigM; $bibARefaire = $true }
                    }
                    if ($bibARefaire) {
                        $bibARefaire = $false
                        $kevB = [System.Collections.Generic.HashSet[string]]::new([string[]]@(@($kevCache.ids) | ForEach-Object { [string]$_ }))
                        $bb = Get-BilanBibliotheques -Lus $bibLues -Empreintes $empJs -Osv $osvBib -Kev $kevB -EnMarche $bibEnMarche -OsvLu ([string]$osvBib.lu) -OsvErreur $osvErreur -EmpErreur $empJsErreur
                        $bibResume = $bb.resume
                        $Partage.Bibliotheques = ConvertTo-Json -InputObject $bb.api -Depth 10 -Compress
                        $Partage.BibliothequesResume = [ordered]@{ installe = [bool]$bibResume.installe; lu = [string]$bibResume.lu; n = [int]$bibResume.n; nf = [int]$bibResume.nf; kev = [int]$bibResume.kev
                            enAttente = [int]$bibResume.enAttente; osvEnAttente = [int]$bibResume.osvEnAttente; osvLu = [string]$bibResume.osvLu; osvErreur = $osvErreur; empErreur = $empJsErreur }
                    }
                } catch { $Partage.Erreur = "Bibliothèques des conteneurs : $($_.Exception.Message)" }

                # (lot 151) PHARE SE SURVEILLE : ce qu'il occupe et la place de son disque, toutes les dix minutes (Stockage.ps1) ;
                # le cache de la carte ramené sous son plafond, toutes les heures
                try {
                    if ($maintenant -ge $stockageProchain) {
                        $stockageProchain = $maintenant.AddSeconds((& $cad 'phare:stockage'))   # (ADRIA, 09/12) 10 min, réglable
                        & $tacheDebut 'stockage'   # (lot 178)
                        $mesureStockage = Get-MesureStockage -Dossier $dossierDonnees -Maintenant $maintenant
                        & $tacheFin 'stockage' '' $(if ($mesureStockage -and $mesureStockage.disque) { "disque libre : $($mesureStockage.disque.pctLibre) %" } else { '' })
                    }
                    if ($maintenant -ge $tuilesProchain) {
                        $tuilesProchain = $maintenant.AddHours(1)
                        $rT = Limit-CacheTuiles -Dossier (Join-Path $dossierDonnees 'tuiles') -PlafondOctets ([long]$plafondTuilesMo * 1MB)
                        if ($rT.effaces) {
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Conservation : $($rT.effaces) tuile(s) de carte effacée(s) ($(Format-Octets $rT.liberes)), cache ramené sous $plafondTuilesMo Mo"; categorie = 'Phare'; de = $null; vers = 'info' })
                            $stockageProchain = $maintenant
                        }
                    }
                    if ($mesureStockage -and $hotes.Contains($ipLocale)) {
                        foreach ($cS in @(Get-ControleStockage -Mesure $mesureStockage -Hote ([string]$ipLocale) -Maintenant $maintenant)) { $controles += $cS }
                    }
                } catch { $Partage.Erreur = "Stockage : $($_.Exception.Message)" }
                # (lot 186) les contrôles de ce tour sont complets : ce sont eux qu'on publie désormais ; puis un point de passage
                $controlesPublies = $controles
                . $pointCommandes

                # Hors de ses heures de service, une machine éteinte l'est « comme
                # d'habitude » : un cercle gris dans les listes, pas un injoignable
                # surveillé (05/11). Une alerte ouverte pendant le service garde le rouge.
                foreach ($rec in @($hotes.Values | Where-Object { $_.Contains('horaires') -or $_.Contains('horsService') })) {
                    $hsv = $rec.Contains('horaires') -and [string]$rec.etat -eq 'injoignable' -and -not $alertes.Contains("$($rec.ip)|injoignable") -and
                           -not (Test-EnService -Horaires $rec.horaires -Maintenant $maintenant)
                    if ($hsv) { $rec.horsService = $true } elseif ($rec.Contains('horsService')) { $rec.Remove('horsService') }
                }

                # Les switchs importants (05/11) : le principal de chaque site et ceux
                # qui en desservent d'autres ou des bornes (Get-ImportanceSwitchs) ;
                # leur panne reste rouge (Resolve-Dependances). Chaque minute.
                if (($maintenant - $dernierImportance).TotalSeconds -ge 60) {
                    $dernierImportance = $maintenant
                    try {
                        # (lot 96) avec les switchs qui portent des bornes (prises relevées, LLDP, contrôleur). Tant que ces prises ne sont
                        # pas calculées (3 minutes après le démarrage), l'importance déjà posée est gardée — jamais effacée en attendant ;
                        # passé 8 minutes sans elles, la règle d'avant (le seul contrôleur UniFi) reprend
                        $bornesSw = $Partage.BornesParSwitch
                        $impS = $null
                        if ($null -ne $bornesSw -or ($maintenant - $debutImportance).TotalMinutes -ge 8) { $impS = Get-ImportanceSwitchs -Hotes $hotes -Bornes $bornesSw }
                        # (lot 98) l'importance d'un switch lu avant le démarrage attend la relecture de ses ports (Set-ImportanceHotes)
                        if ($null -ne $impS) { Set-ImportanceHotes -Hotes $hotes -Calculee $impS -Lus $Partage.Switchs }
                        foreach ($rI in @($hotes.Values)) {
                            # (10/11) « branché sur SW0802, port 6 » alors que SW0802 a été retiré
                            # de l'inventaire (Massé, passé en UniFi le 06/11) : un branchement
                            # dont le switch n'existe plus ne dit plus rien de vrai, il s'efface
                            if ($rI.Contains('branchement') -and $rI.branchement -and $rI.branchement.switchIp -and -not $hotes.Contains([string]$rI.branchement.switchIp)) { $rI.Remove('branchement') }
                        }
                    } catch { $Partage.Erreur = "Switchs importants : $($_.Exception.Message)" }
                }

                # === alertes unifiées (machines surveillées + contrôles d'infra), avec raison ===
                $actives = [System.Collections.Generic.List[object]]::new()
                # (une borne n'est pas surveillée une à une, mais ce que le contrôleur
                # UniFi en dit — câble lent, Wi-Fi saturé — vaut une alerte)
                # (lot 270, « ajoute entre tous les switchs ») les boucles entre switchs, une fois par minute, d'après les dernières lectures.
                # Après un redémarrage, une boucle connue le reste vingt minutes : le temps que chaque switch ait été relu
                if (($maintenant - $bouclesVues).TotalSeconds -ge 60) {
                    $bouclesVues = $maintenant
                    try {
                        $bcl = Get-BouclesSwitchs -Details $detailSwitch -Unifi $portsUnifiLus -Hotes $hotes
                        foreach ($ipB in @($bcl.Keys)) { $hotes[$ipB].alertesBoucles = @($bcl[$ipB]) }
                        if (($maintenant - $voisinsDepuis).TotalMinutes -ge 20) { foreach ($hB in @($hotes.Values)) { if ($hB.Contains('alertesBoucles') -and -not $bcl.ContainsKey([string]$hB.ip)) { $hB.Remove('alertesBoucles') } } }
                    } catch { $Partage.Erreur = "Boucles entre switchs : $($_.Exception.Message)" }
                }
                foreach ($rec in @($hotes.Values | Where-Object { $_.surveille -or $_.Contains('alertesUnifi') -or $_.Contains('alertesBoucles') })) {
                    $met = if ($rec.Contains('metriques')) { $rec.metriques } else { $null }
                    foreach ($a in (Get-AlertesMachine -Enreg $rec -Metriques $met -Seuils $seuils -Maintenant $maintenant -Ouvertes $alertes)) { $actives.Add($a) }
                }
                # (lot 104) les équipements suspects : sur TOUTES les machines (un inconnu n'est pas surveillé) — Get-AlertesSuspect
                try {
                    # (lot 164) la version d'agent NSClient++ la plus répandue du parc : « installer la 0.26.0, comme les autres »
                    $agentRef = ''
                    $versA = @($hotes.Values | Where-Object { $_.Contains('agentVersion') -and $_.agentVersion } | ForEach-Object { $mA = [regex]::Match([string]$_.agentVersion, '\b\d+\.\d+\.\d+(\.\d+)?\b'); if ($mA.Success) { $mA.Value } })
                    if ($versA.Count) { $agentRef = [string](@($versA | Group-Object | Sort-Object Count -Descending)[0].Name) }
                    $script:NscpRef = $agentRef   # (lot 165) le repli de Get-AgentNsclientAncien quand la liste GitHub manque
                    foreach ($rec in @($hotes.Values)) { foreach ($a in (Get-AlertesSuspect -Rec $rec -Zones $zonesServeurs -Maintenant $maintenant -AgentRef $agentRef)) { $actives.Add($a) } }
                } catch { $Partage.Erreur = "Équipements suspects : $($_.Exception.Message)" }
                foreach ($c in $controles) {
                    if ($c.PSObject.Properties.Name -contains 'sansAlerte' -and $c.sansAlerte) { continue }
                    foreach ($a in (Get-AlertesControle -Controle $c -Maintenant $maintenant)) {
                        # (lot 119, « les alertes pour les conteneurs, mets-les avec le LAN Serveurs ») un conteneur (son état, sa
                        # version) prend le site de la machine qui l'héberge : SRV-Docker est au LAN Serveurs ; sans site, ses
                        # alertes tombaient dans « Sans site »
                        if ([string]$c.categorie -eq 'Conteneurs' -and -not $a.cibleSite -and $hotes.Contains([string]$a.cible) -and $hotes[[string]$a.cible].site) {
                            $a.cibleSite = [string]$hotes[[string]$a.cible].site
                        }
                        $actives.Add($a)
                    }
                }
                # (lot 288) les appareils qui n'arrivent pas à se connecter au Wi-Fi ($majEchecsWifi)
                # (une copie à chaque tour : le magasin des alertes complète celle qu'il reçoit — depuis, acquittement…)
                foreach ($a in @($alertesWifi)) { if ($a) { $cpW = [ordered]@{}; foreach ($kW in @($a.Keys)) { $cpW[$kW] = $a[$kW] }; $actives.Add($cpW) } }
                # corrélation : une liaison de site coupée ne doit produire QU'UNE
                # alerte, celle de l'équipement d'amont, avec le nombre d'équipements
                # qu'elle emporte — et non une alerte par machine derrière
                $apresCorrelation = @(Resolve-Dependances -Hotes $hotes -Alertes $actives.ToArray() -Maintenant $maintenant)
                $actives = [System.Collections.Generic.List[object]]::new()
                foreach ($a in $apresCorrelation) { $actives.Add($a) }
                # (lot 263) la panne d'une machine choisie pour la fenêtre de la télé : marquée (Merge-Alertes la confirme en une minute)
                foreach ($a in $actives) {
                    if ([string]$a.type -eq 'injoignable' -and [string]$a.gravite -eq 'critique' -and $hotes.Contains([string]$a.cible) -and (Test-FenetreChoisie $hotes[[string]$a.cible])) { $a.fenetre = $true }
                }

                # --- silences : les expirés disparaissent d'eux-mêmes ---
                $expires = @()
                foreach ($ips in @($silences.Keys)) {
                    $fin = ConvertTo-DateLue $silences[$ips].fin
                    if ($null -eq $fin -or $fin -le $maintenant) { $expires += $ips }
                }
                if ($expires.Count) {
                    foreach ($ips in $expires) {
                        $nomS = if ($hotes.Contains($ips) -and $hotes[$ips].nom) { [string]$hotes[$ips].nom } else { $ips }
                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "$nomS : fin de la mise en silence"; categorie = 'Silence'; cible = $ips; de = 'silence'; vers = 'surveille'; raison = '' })
                        $silences.Remove($ips)
                    }
                    & $sauverSilences
                }
                # une alerte visant une machine en silence reste suivie mais ne pèse plus
                foreach ($a in $actives) {
                    $c = [string]$a.cible
                    if ($c -and $silences.Contains($c)) { $a.silence = $silences[$c] }
                }
                # le repère est publié sur la machine, pour la vue Machines et le tiroir
                foreach ($ipk in @($hotes.Keys)) {
                    if ($silences.Contains($ipk)) { $hotes[$ipk].silenceJusqua = [string]$silences[$ipk].fin }
                    elseif ($hotes[$ipk].Contains('silenceJusqua')) { $hotes[$ipk].Remove('silenceJusqua') }
                }
                # Fenêtres de maintenance : pendant leur durée, elles valent un
                # silence — l'alerte reste visible et datée, mais ne pèse pas sur
                # l'état général et ne déclenche ni courriel, ni Teams, ni ticket.
                # (≈ 0,2 s pour 1 100 machines : recalculé toutes les 30 s, ou
                # aussitôt qu'une fenêtre est ajoutée ou retirée)
                $empreinteMaint = (@($maintenances | ForEach-Object { $_.id }) -join ',')
                if (($maintenant - $dernierCalcMaint).TotalSeconds -ge 30 -or $empreinteMaint -ne $empreinteMaintPrec) {
                    $dernierCalcMaint = $maintenant; $empreinteMaintPrec = $empreinteMaint
                    $enMaint = @{}
                    if ($maintenances.Count) {
                        foreach ($ipk in @($hotes.Keys)) {
                            $mA = Get-MaintenanceActive -Enreg $hotes[$ipk] -Fenetres $maintenances -Maintenant $maintenant
                            if ($mA) { $enMaint[$ipk] = $mA }
                        }
                    }
                }
                foreach ($a in $actives) {
                    $c = [string]$a.cible
                    if ($c -and $enMaint.ContainsKey($c) -and -not $a.silence) {
                        $a.silence = [ordered]@{ ip = $c; fin = $enMaint[$c].fin.ToString('o'); par = 'Maintenance'; motif = "Fenêtre « $($enMaint[$c].nom) »"; maintenance = $true }
                    }
                }
                foreach ($ipk in @($hotes.Keys)) {
                    if ($enMaint.ContainsKey($ipk)) {
                        $hotes[$ipk].maintenance = $enMaint[$ipk].nom
                        if (-not $silences.Contains($ipk)) { $hotes[$ipk].silenceJusqua = $enMaint[$ipk].fin.ToString('o') }
                    }
                    elseif ($hotes[$ipk].Contains('maintenance')) { $hotes[$ipk].Remove('maintenance') }
                }
                # rôles documentés (AD, DHCP, WSUS…) reportés sur les machines
                & $appliquerRoles
                # (lot 105) le document d'adressage DTA 0008 : noms, descriptions, et les types jugés justes
                try { & $appliquerAdressage } catch { $Partage.Erreur = "Document d'adressage : $($_.Exception.Message)" }

                # --- écarts entre le schéma réseau et la réalité relevée ---
                # Le schéma dit ce qui DEVRAIT être là ; Phare voit ce qui y EST.
                # L'écart entre les deux est précisément ce qu'un inventaire doit
                # faire remonter : un serveur documenté qu'on ne trouve plus, une
                # machine en production que personne n'a documentée.
                $ecarts = $null
                if ($refServeurs.Count) {
                    $vusDoc = @{}
                    foreach ($rh in $hotes.Values) { if ($rh.nomDocumente) { $vusDoc[[string]$rh.nomDocumente] = $rh } }
                    $absents = [System.Collections.Generic.List[object]]::new()
                    foreach ($ipd in $refServeurs.Keys) {
                        $d = $refServeurs[$ipd]
                        if ($vusDoc.ContainsKey([string]$d.nom)) { continue }
                        $absents.Add([ordered]@{ nom = [string]$d.nom; ip = $ipd; roles = @($d.roles); zone = [string]$d.zone })
                    }
                    $nonDoc = @($hotes.Values | Where-Object {
                            -not $_.local -and -not $_.roles -and ($_.type -in @('Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur', 'NAS / stockage'))
                        })
                    # services sensibles ouverts hors schéma (MySQL, Bureau à distance…) :
                    # un écart de documentation, plus une alerte depuis le 30/10
                    $horsSchema = @($hotes.Values | Where-Object { $_.Contains('portsSensibles') -and @($_.portsSensibles).Count })
                    $ecarts = [ordered]@{
                        documentes       = $refServeurs.Count
                        retrouves        = $vusDoc.Count
                        absents          = @($absents | Sort-Object { $_.nom } | Select-Object -First 40)
                        nbAbsents        = $absents.Count
                        nonDocumentes    = @($nonDoc | ForEach-Object { [ordered]@{ ip = [string]$_.ip; nom = [string]$_.nom; type = [string]$_.type; site = [string]$_.site } } | Select-Object -First 40)
                        nbNonDocumentes  = @($nonDoc).Count
                        servicesHorsSchema = @($horsSchema | ForEach-Object {
                                [ordered]@{ ip = [string]$_.ip; nom = [string]$_.nom; site = [string]$_.site
                                    services = @(@($_.portsSensibles) | ForEach-Object { $ns = $script:PORTS_SENSIBLES[[int]$_]; if ($ns) { "$ns ($_)" } else { "port $_" } }) }
                            } | Select-Object -First 40)
                        nbServicesHorsSchema = $horsSchema.Count
                    }
                }
                # -Ecrire : les ouvertures, aggravations et clôtures partent sur disque,
                # pour qu'on puisse répondre à « quand est-ce tombé, pendant combien de temps ».
                # On en profite pour retenir les transitions destinées au courriel.
                $transitions = [System.Collections.Generic.List[object]]::new()
                $ouvertesCeTour = [System.Collections.Generic.List[string]]::new()
                $noterEtRetenir = {
                    param($evt)
                    & $ajouter $evt
                    if ([string]$evt.categorie -eq 'Alerte') {
                        $transitions.Add($evt)
                        # une ouverture (et non une aggravation ni une clôture) : une apparition de plus
                        if ($null -eq $evt.de -and [string]$evt.vers -in @('alerte', 'critique') -and $evt.id) { $ouvertesCeTour.Add([string]$evt.id) }
                    }
                }
                # Les apparitions des 7 derniers jours (une fois toutes les 10 minutes,
                # les plus anciennes s'effacent) ; Merge-Alertes en reçoit le compte.
                if (($maintenant - $recurrencesEtat.purge).TotalMinutes -ge 10) {
                    $recurrencesEtat.purge = $maintenant
                    $limiteR = $maintenant.AddDays(-7)
                    # (une boucle simple : un prédicat en bloc de script coûte ~1 ms par appel)
                    foreach ($k in @($recurrences.Keys)) {
                        $f = $recurrences[$k].fois
                        $gardees = [System.Collections.Generic.List[datetime]]::new()
                        foreach ($x in $f) { if ($x -ge $limiteR) { $gardees.Add($x) } }
                        if ($gardees.Count -ne $f.Count) { $recurrences[$k].fois = $gardees; $recurrencesEtat.sale = $true }
                        if (-not $gardees.Count) { $recurrences.Remove($k) }
                    }
                }
                $nbRetours = @{}
                foreach ($k in $recurrences.Keys) { $nbRetours[$k] = $recurrences[$k].fois.Count }
                $pub = @(Merge-Alertes -Magasin $alertes -Actives $actives.ToArray() -Journal $journal -Ecrire $noterEtRetenir -Maintenant $maintenant -EnAttente $alertesEnAttente -Delais $delaisConfirmation -AcquisRecents $acquisRecents -Recurrences $nbRetours)
                foreach ($idO in $ouvertesCeTour) {
                    $aO = @($pub | Where-Object { [string]$_.id -eq $idO }) | Select-Object -First 1
                    $infosO = if ($aO) { @{ nom = [string]$aO.cibleNom; site = [string]$aO.cibleSite; cible = [string]$aO.cible; raison = [string]$aO.raison; gravite = [string]$aO.gravite } } else { $null }
                    & $noterApparition $idO $infosO $maintenant
                }
                # « 12 fois en 7 jours » : dit sur l'alerte dès la 3e (la télé ne
                # clignote plus pour elle, l'interface le montre)
                foreach ($a in $pub) {
                    $nR = if ($recurrences.ContainsKey([string]$a.id)) { $recurrences[[string]$a.id].fois.Count } else { 0 }
                    if ($a -is [System.Collections.IDictionary]) {
                        if ($nR -ge 3) { $a['retours'] = $nR } elseif ($a.Contains('retours')) { $a.Remove('retours') }
                    }
                    elseif ($nR -ge 3) { $a | Add-Member -NotePropertyName retours -NotePropertyValue $nR -Force }
                    elseif ($a.PSObject.Properties['retours']) { $a.PSObject.Properties.Remove('retours') }
                }
                $sigAcq = (@($acquisRecents.Keys | Sort-Object) | ForEach-Object { $_ + '@' + ([datetime]$acquisRecents[$_].clos).Ticks }) -join '|'
                if ($sigAcq -ne $acquisSignature) {
                    $acquisSignature = $sigAcq
                    try {
                        $jAcq = [ordered]@{}
                        foreach ($k in $acquisRecents.Keys) { $v = $acquisRecents[$k]; $jAcq[$k] = [ordered]@{ acquitte = $v.acquitte; gravite = $v.gravite; clos = ([datetime]$v.clos).ToString('o'); recurrent = [bool]$v.recurrent } }
                        [IO.File]::WriteAllText("$cheminAcquis.tmp", ($jAcq | ConvertTo-Json -Depth 6))
                        [IO.File]::Move("$cheminAcquis.tmp", $cheminAcquis, $true)
                    } catch { $Partage.Erreur = "Sauvegarde acquittements : $($_.Exception.Message)" }
                }
                # Problèmes DE FOND (03/11) : un système hors support, un certificat
                # expiré depuis des jours — ou qui expirera bientôt — ne sont pas des
                # incidents. Ils restent dans les alertes et la conformité, mais la
                # télé ne les montre pas : « le mur ne montre que l'actualité ». Un
                # certificat expiré depuis moins de trois jours, lui, casse des
                # services aujourd'hui : il reste au mur.
                $joursCert = @{}
                foreach ($ce in $certifs.Values) { $joursCert['infra-CERT-' + ($ce.cle -replace '[^A-Za-z0-9]', '-')] = $ce.jours }
                foreach ($a in $pub) {
                    $tA = [string]$a.type
                    $jA = if ($tA -eq 'certificat') { $a.valeur } elseif ($joursCert.ContainsKey($tA)) { $joursCert[$tA] } else { $null }
                    # (lot 118) la version d'un conteneur plus suivie, ou visée par un avis : de fond ; une faille exploitée (critique) non
                    $gA = if ($a -is [System.Collections.IDictionary]) { [string]$a['gravite'] } else { [string]$a.gravite }
                    # (lot 164) un agent 0.5, une communauté SNMP par défaut : des failles durables, pas des incidents — pas au mur
                    # (lot 184) un nouveau réseau à ranger : pas une panne, pas au mur
                    $deFond = ($tA -eq 'hors-support') -or ($tA -in @('suspect-agent-ancien', 'suspect-snmp-defaut')) -or ($tA -like 'infra-RESEAU-*') -or ($tA -like 'infra-VERSION*' -and $gA -ne 'critique') -or ($null -ne $jA -and "$jA" -ne '' -and -not ([int]$jA -lt 0 -and [int]$jA -ge -3))
                    if ($a -is [System.Collections.IDictionary]) {
                        if ($deFond) { $a['fond'] = $true } elseif ($a.Contains('fond')) { $a.Remove('fond') }
                    }
                    elseif ($deFond) { $a | Add-Member -NotePropertyName fond -NotePropertyValue $true -Force }
                }
                & $sauverAlertes

                # Les réseaux hors des sites (05/11), toutes les 10 minutes : ceux que
                # l'UniFi, GLPI ou les voisins LLDP ont vus ces 7 derniers jours, que ni
                # un site ni un rattachement ne couvrent, ni ignorés, ni oubliés.
                if (($maintenant - $dernierCalculInconnus).TotalMinutes -ge 10) {
                    $dernierCalculInconnus = $maintenant; $connu24.Clear()
                    try {
                        $limiteV = $maintenant.AddDays(-7)
                        $nomSiteDe = @{}; foreach ($sx in @($inventaire.sites)) { if ($sx.cidr) { $nomSiteDe[[string]$sx.cidr] = [string]$sx.nom } }
                        # les switchs par leur MAC : où est branchée la box d'un réseau usagers
                        $parMacHote = @{}; foreach ($rh in @($hotes.Values)) { if ($rh.mac) { $parMacHote[([string]$rh.mac).ToLowerInvariant()] = $rh } }
                        # un autocom que le schéma ne nomme pas (RHJ) : la passerelle .1 d'un réseau
                        # de téléphonie rattaché à un site — montré seulement s'il répond
                        # (12/11) et les réseaux DÉCLARÉS depuis Phare, usagers ou téléphonie : leur
                        # nature ne se devine plus, l'exploitant l'a dite (« a.b.c » -> l'entrée) ;
                        # la passerelle .1 d'une téléphonie déclarée est un autocom à suivre
                        $declares = @{}
                        foreach ($saT in @($sitesAjoutes.Values)) {
                            $tyT = [string]$saT.type; $cdT = [string]$saT.cidr
                            # (le test sans capture d'abord : le dernier -match réussi remplit $Matches)
                            if ($saT.nom -and ($tyT -eq 'telephonie' -or ($tyT -eq 'reseau' -and (& $estReseauTelephonie $cdT))) -and $cdT -match '^(\d{1,3}\.\d{1,3}\.\d{1,3})\.0/24$') {
                                & $ajouterAutocom "$($Matches[1]).1" "Autocom $($saT.nom)" ([string]$saT.nom) ([string]$saT.site) 'reseau' @([string]$saT.nom)
                            }
                            if ($tyT -in @('usager', 'telephonie') -and $cdT -match '^(\d{1,3}\.\d{1,3}\.\d{1,3})\.0/24$') { $declares[$Matches[1]] = $saT }
                        }
                        # le VLAN natif d'une prise de switch, d'après sa lecture détaillée (celle de la
                        # fiche du switch) : pour la passerelle dont le contrôleur ne dit pas le réseau
                        $detailsSwK = @{}
                        $vlanDePrise = {
                            param([string]$IpSw, [int]$Port)
                            if (-not $detailsSwK.ContainsKey($IpSw)) {
                                $dJ = $null
                                try { if ($Partage.Switchs.ContainsKey($IpSw)) { $dJ = [string]$Partage.Switchs[$IpSw] | ConvertFrom-Json } } catch {}
                                $detailsSwK[$IpSw] = $dJ
                            }
                            $dS = $detailsSwK[$IpSw]
                            if (-not $dS) { return $null }
                            $pS = @($dS.ports | Where-Object { $_ -and [int]$_.index -eq $Port })[0]
                            if (-not $pS -or $null -eq $pS.vlanNatif -or [int]$pS.vlanNatif -le 0) { return $null }
                            $idV = [int]$pS.vlanNatif
                            $nV = @($dS.vlans | Where-Object { $_ -and [int]$_.id -eq $idV })[0]
                            return @{ id = $idV; nom = $(if ($nV) { [string]$nV.nom } else { '' }) }
                        }
                        $listeI = [System.Collections.Generic.List[object]]::new()
                        $declaresVus = @{}
                        foreach ($k in @($reseauxVus.Keys)) {
                            $r = $reseauxVus[$k]
                            foreach ($ipV in @($r.ips.Keys)) { if ([datetime]$r.ips[$ipV] -lt $limiteV) { $r.ips.Remove($ipV) } }
                            if (-not $r.ips.Count) { $reseauxVus.Remove($k); continue }
                            $cidrK = "$k.0/24"
                            if ((& $placerIp "$k.1") -or (& $dansReseauOublie "$k.1")) { $reseauxVus.Remove($k); continue }
                            $declK = $declares[$k]
                            if ($reseauxIgnores.Contains($cidrK) -or ($sitesAjoutes.Contains($cidrK) -and -not $declK)) { continue }
                            if ($declK) { $declaresVus[$k] = $true }
                            # l'indice : le site dont les bornes ou les switchs portent le plus de ses adresses
                            $ind = $null
                            if ($r.indices.Count) {
                                $mi = @($r.indices.GetEnumerator() | Sort-Object { $_.Value.Count } -Descending)[0]
                                $ind = [ordered]@{ siteCidr = [string]$mi.Key; site = [string]$nomSiteDe[[string]$mi.Key]; adresses = $mi.Value.Count }
                            }
                            $nomU = if ($r.unifi.Count) { [string]@($r.unifi.GetEnumerator() | Sort-Object { $_.Value.Count } -Descending)[0].Key } else { '' }
                            $codeK = if ($k -match '^10\.10\.(\d+)$') { $Matches[1] } else { '' }
                            # (12/11) Ce qu'est ce réseau, quand on le sait — sa réponse : « en
                            # général, ce sont les réseaux usagers (résidents des EHPAD, enfants
                            # des DIME et DITEP, usagers non professionnels), sur le VLAN 29 avec
                            # une box Orange à part ; 10.10.249.0/24, les personnes en VPN » :
                            #   usager      VLAN 29 pour le contrôleur UniFi (« VLAN WIFI INVITE »)
                            #   telephonie  VLAN 100 (« VLAN TELEPHONIE »)
                            #   vpn         un réseau VPN connu
                            #   exterieur   vu par GLPI seul, hors de 10.10.0.0/16 : la maison ou
                            #               l'hôtel où un portable s'est connecté
                            # Les autres restent à ranger (ajouter, rattacher, ignorer).
                            $vlK = $null
                            if ($r.ContainsKey('vlans') -and $r.vlans.Count) {
                                $mv = @($r.vlans.GetEnumerator() | Sort-Object { $_.Value.ips.Count } -Descending)[0]
                                $vlK = [ordered]@{ id = [int]$mv.Key; nom = [string]$mv.Value.nom; adresses = $mv.Value.ips.Count }
                            }
                            # (ce que l'exploitant a déclaré passe avant ce que Phare devine)
                            $genreK = if ($declK) { [string]$declK.type }
                                      elseif ($reseauxVpn.ContainsKey($cidrK)) { 'vpn' }
                                      elseif ($vlK -and $null -ne $vlUsagers -and $vlK.id -eq [int]$vlUsagers) { 'usager' }
                                      elseif ($vlK -and $null -ne $profil.telephonie.vlan -and $vlK.id -eq [int]$profil.telephonie.vlan) { 'telephonie' }
                                      # sans VLAN connu (vu par LLDP seul : des postes Mitel), la
                                      # convention du parc : 172.16.X, la téléphonie du site X
                                      elseif (-not $vlK -and (& $estReseauTelephonie "$k.0/24")) { 'telephonie' }
                                      elseif ($r.sources.Count -eq 1 -and $r.sources.ContainsKey('glpi') -and $k -notmatch '^10\.10\.') { 'exterieur' }
                                      else { '' }
                            # un réseau usager se répète d'un site à l'autre (des box réglées
                            # pareil : 192.168.182.0/24 à Avelgenwerzh comme à Penalle) — chaque
                            # site y a ses appareils. (Tableaux calculés à part : un « $( ) »
                            # aplatirait un tableau d'un seul élément, 12/11.)
                            # (et la passerelle .1 d'un réseau de téléphonie reconnu, vue sur le site)
                            # (lot 170) l'autocom de ce réseau de téléphonie, d'après le profil (FMT : « 172.16.{n}.1 »)
                            $ipAutoK = if ($genreK -eq 'telephonie') { & $autocomDuReseau $k } else { '' }
                            if ($ipAutoK -and $ind -and $ind.site -and $r.ips.ContainsKey($ipAutoK)) { & $ajouterAutocom $ipAutoK "Autocom $($ind.site)" ([string]$ind.site) ([string]$ind.siteCidr) 'reseau' @([string]$ind.site) }
                            $parSiteK = @(); $postesK = @(); $boxesK = @(); $passerellesK = @(); $autresVlansK = @(); $adressesK = $r.ips.Count
                            # (12/11, sa remarque : « à la DG, la box du réseau usagers est sur le port 4 du
                            # SW0108 ; celle de la capture est le sous-réseau de déploiement, sur le VLAN 4,
                            # comme marqué dans UniFi ») Une même plage sert parfois à DEUX réseaux d'un site,
                            # sur deux VLAN. Dans un réseau usagers, les adresses lues sur un autre VLAN (ni
                            # le 29, ni le 1 d'une prise restée sans réglage) ne sont pas des usagers :
                            # comptées à part, et leur passerelle n'est pas la box des usagers.
                            $ipsAutresK = @{}
                            if ($genreK -eq 'usager' -and $r.ContainsKey('vlans')) {
                                foreach ($kvA in @($r.vlans.Keys)) {
                                    if ([int]$kvA -in $vlansConnus) { continue }
                                    $nA = 0; foreach ($ipA in @($r.vlans[$kvA].ips.Keys)) { if ($r.ips.ContainsKey($ipA)) { $ipsAutresK[$ipA] = $true; $nA++ } }
                                    if ($nA) { $autresVlansK += [ordered]@{ id = [int]$kvA; nom = [string]$r.vlans[$kvA].nom; adresses = $nA } }
                                }
                                $adressesK = $r.ips.Count - $ipsAutresK.Count
                            }
                            if ($genreK -in @('usager', 'telephonie')) {
                                $parSiteK = @($r.indices.GetEnumerator() | ForEach-Object {
                                        $nS = 0; foreach ($ipS in @($_.Value.Keys)) { if (-not $ipsAutresK.ContainsKey($ipS)) { $nS++ } }
                                        if ($nS) { [ordered]@{ siteCidr = [string]$_.Key; site = [string]$nomSiteDe[[string]$_.Key]; adresses = $nS } }
                                    } | Sort-Object { $_.adresses } -Descending)
                            }
                            # La box d'un réseau usagers : sur quelle prise de quel switch (7 jours). Son VLAN
                            # est celui que le contrôleur donne au client, à défaut le VLAN natif de sa
                            # prise : sur un autre VLAN, c'est la passerelle d'un AUTRE réseau, dite telle.
                            if ($genreK -eq 'usager' -and $r.ContainsKey('boxes') -and $r.boxes.Count) {
                                foreach ($kb in @($r.boxes.Keys)) { if ([datetime]$r.boxes[$kb].vu -lt $limiteV) { $r.boxes.Remove($kb) } }
                                foreach ($bx in @($r.boxes.Values | Sort-Object { $_.vu } -Descending)) {
                                    $swB = $parMacHote[[string]$bx.swMac]
                                    if (-not $swB) { continue }
                                    $vB = $bx.vlan; $nomVB = [string]$bx.vlanNom
                                    if (-not $vB) { $pvB = & $vlanDePrise ([string]$swB.ip) ([int]$bx.swPort); if ($pvB) { $vB = [int]$pvB.id; $nomVB = [string]$pvB.nom } }
                                    $eB = [ordered]@{ ip = [string]$bx.ip; switchIp = [string]$swB.ip; switch = $(if ($swB.nom) { ([string]$swB.nom -split '\.')[0] } else { [string]$swB.ip }); port = [int]$bx.swPort; siteCidr = [string]$swB.siteCidr
                                        vlan = $(if ($vB) { [int]$vB } else { $null }); vlanNom = $nomVB }
                                    if ($vB -and [int]$vB -notin $vlansConnus) { $passerellesK += $eB } else { $boxesK += $eB }
                                }
                            }
                            if ($genreK -in @('vpn', 'exterieur')) { $postesK = @($r.noms.Values | Sort-Object -Unique) }
                            # (12/11) le SSID de ses clients Wi-Fi : de quoi le reconnaître avant de le ranger
                            $ssidK = ''
                            if ($r.ContainsKey('ssids') -and $r.ssids.Count) { $ssidK = [string]@($r.ssids.GetEnumerator() | Sort-Object { $_.Value.Count } -Descending)[0].Key }
                            $siteDeclK = if ($declK) { [string]$declK.site } else { '' }
                            $listeI.Add([ordered]@{
                                    cidr = $cidrK; adresses = $adressesK; sources = @($r.sources.Keys | Sort-Object)
                                    exemples = @($r.ips.Keys | Where-Object { -not $ipsAutresK.ContainsKey($_) } | Sort-Object { [version]$_ } | Select-Object -First 4 | ForEach-Object { if ($r.noms.ContainsKey($_)) { "$_ ($($r.noms[$_]))" } else { $_ } })
                                    indice = $ind; siteUnifi = $nomU; code = $codeK; premier = $r.premier.ToString('o'); dernier = $r.dernier.ToString('o')
                                    vlan = $vlK; genre = $genreK; nomConnu = $(if ($genreK -eq 'vpn' -and -not $declK) { [string]$reseauxVpn[$cidrK] } else { '' })
                                    parSite = $parSiteK; postes = $postesK; boxes = $boxesK; ssid = $ssidK
                                    passerelles = $passerellesK; autresVlans = $autresVlansK
                                    declare = [bool]$declK; siteDeclare = $siteDeclK
                                    nomSiteDeclare = $(if ($siteDeclK -and $nomSiteDe.ContainsKey($siteDeclK)) { [string]$nomSiteDe[$siteDeclK] } elseif ($declK) { [string]$declK.nom } else { '' })
                                })
                        }
                        # un réseau déclaré que rien n'a vu ces 7 jours reste listé, avec sa nature :
                        # il paraît sur le plan de son site (« je ne vois pas le sous-réseau ajouté »)
                        foreach ($kD in @($declares.Keys | Sort-Object)) {
                            if ($declaresVus.ContainsKey($kD)) { continue }
                            $saD = $declares[$kD]; $siteDeclK = [string]$saD.site
                            $listeI.Add([ordered]@{
                                    cidr = "$kD.0/24"; adresses = 0; sources = @(); exemples = @(); indice = $null; siteUnifi = ''; code = ''; premier = $null; dernier = $null
                                    vlan = $null; genre = [string]$saD.type; nomConnu = ''; parSite = @(); postes = @(); boxes = @(); ssid = ''
                                    passerelles = @(); autresVlans = @()
                                    declare = $true; siteDeclare = $siteDeclK
                                    nomSiteDeclare = $(if ($siteDeclK -and $nomSiteDe.ContainsKey($siteDeclK)) { [string]$nomSiteDe[$siteDeclK] } else { [string]$saD.nom })
                                })
                        }
                        $reseauxInconnusPub = @($listeI | Where-Object { -not $_.genre } | Sort-Object { $_.adresses } -Descending | Select-Object -First 30)
                        $reseauxReconnusPub = @($listeI | Where-Object { $_.genre } | Sort-Object { $_.genre }, { $_.adresses } -Descending)
                        # (lot 184) les nouveaux réseaux à signaler : appris en silence les 24 premières heures, signalés ensuite
                        $apprendRS = $true; try { $apprendRS = ($maintenant - [datetime]$reseauxSignales.debut).TotalHours -lt 24 } catch {}
                        $neufRS = $false
                        foreach ($riS in @($listeI | Where-Object { -not $_.genre -and [int]$_.adresses -gt 0 })) {
                            $cRS = [string]$riS.cidr
                            if ($reseauxSignales.connus.ContainsKey($cRS)) { continue }
                            $compteRS = [int]$riS.adresses -ge 2 -or @(@($riS.sources) | Where-Object { $_ -in @('unifi-appareil', 'lldp') }).Count
                            if ($apprendRS) { $reseauxSignales.connus[$cRS] = @{ le = $maintenant.ToString('o'); base = $true }; $neufRS = $true }
                            elseif ($compteRS) {
                                $reseauxSignales.connus[$cRS] = @{ le = $maintenant.ToString('o'); signale = $true }; $neufRS = $true
                                & $ajouter ([pscustomobject]@{ date = $maintenant.ToString('o'); libelle = "Nouveau réseau hors des sites : $cRS ($([int]$riS.adresses) adresse$(if ([int]$riS.adresses -gt 1) { 's' }))"; categorie = 'Réseau'; cible = $cRS; de = $null; vers = 'alerte' })
                            }
                        }
                        if ($neufRS) { & $sauverReseauxSignales }
                        # ceux qui restent à ranger, pour les alertes (hors de la liste publiée, limitée aux 30 plus gros)
                        $reseauxSignalesActifs = @($listeI | Where-Object { -not $_.genre -and [int]$_.adresses -gt 0 -and $reseauxSignales.connus.ContainsKey([string]$_.cidr) -and $reseauxSignales.connus[[string]$_.cidr].signale })
                    } catch { $Partage.Erreur = "Réseaux hors des sites : $($_.Exception.Message)" }
                }

                # Prises de postes instables (05/11) : écartées des alertes par
                # Split-AlertesPrises, elles forment une liste (accueil, fiche du
                # poste), avec depuis quand et combien de fois en 7 jours. Un épisode
                # est neuf quand la prise était redevenue calme depuis 30 minutes.
                $prisesPub = [System.Collections.Generic.List[object]]::new()
                $vuesCeTour = @{}
                foreach ($rs in @($hotes.Values | Where-Object { $_.Contains('prisesPostes') })) {
                    $nomSw = if ($rs.nom) { ([string]$rs.nom -split '\.')[0] } else { [string]$rs.ip }
                    foreach ($pp in @($rs.prisesPostes)) {
                        if (-not $pp) { continue }
                        $cleP = "$($rs.ip)|$($pp.slug)"
                        $vuesCeTour[$cleP] = $true
                        $ep = $prisesVues[$cleP]
                        if (-not $ep -or ($maintenant - [datetime]$ep.vu).TotalMinutes -ge 30) {
                            $ep = @{ debut = $maintenant; vu = $maintenant }; $prisesVues[$cleP] = $ep
                            $qui = @(@($pp.machines) | ForEach-Object { [string]$_.nom }) -join ', '
                            & $noterApparition $cleP @{ nom = $(if ($qui) { "$qui ($nomSw)" } else { $nomSw }); site = [string]$rs.site; cible = [string]$rs.ip; raison = [string]$pp.raison; gravite = 'alerte'; poste = $true } $maintenant
                        }
                        $ep.vu = $maintenant
                        # combien de fois en 7 jours : la prise, qu'elle ait bagotté, se soit
                        # coupée ou ait fait des erreurs (un PC qu'on éteint fait les deux)
                        $idxP = [string]$pp.slug -replace '^port-[a-z]+-', ''
                        $foisP = 1
                        foreach ($sl in 'bagotte', 'coupe', 'err', 'duplex') {
                            $kS = "$($rs.ip)|port-$sl-$idxP"
                            if ($recurrences.ContainsKey($kS) -and $recurrences[$kS].fois.Count -gt $foisP) { $foisP = $recurrences[$kS].fois.Count }
                        }
                        $prisesPub.Add([ordered]@{
                                id = $cleP; switchIp = [string]$rs.ip; switch = $nomSw; site = [string]$rs.site; port = [string]$pp.port; alias = [string]$pp.alias
                                machines = @($pp.machines); raison = [string]$pp.raison; depuis = $ep.debut.ToString('o'); fois = $foisP
                            })
                    }
                }
                foreach ($k in @($prisesVues.Keys)) { if (-not $vuesCeTour.ContainsKey($k) -and ($maintenant - [datetime]$prisesVues[$k].vu).TotalMinutes -ge 30) { $prisesVues.Remove($k) } }
                # Ce qui revient souvent, ouvert ou non (onglet Alertes) : trois
                # apparitions au moins en 7 jours, les prises de postes à part.
                $ouvertesPar = @{}
                foreach ($a in $pub) { $ouvertesPar[[string]$a.id] = $a }
                $recurrentsPub = @($recurrences.GetEnumerator() | Where-Object { -not $_.Value.poste -and $_.Value.fois.Count -ge 3 } |
                        Sort-Object @{ Expression = { $_.Value.fois.Count }; Descending = $true }, @{ Expression = { $_.Value.fois[$_.Value.fois.Count - 1] }; Descending = $true } |
                        Select-Object -First 25 | ForEach-Object {
                            $v = $_.Value; $o = $ouvertesPar[[string]$_.Key]
                            [ordered]@{
                                id = [string]$_.Key; nom = $v.nom; site = $v.site; cible = $v.cible; raison = $(if ($o) { [string]$o.raison } else { $v.raison })
                                gravite = $(if ($o) { [string]$o.gravite } else { $v.gravite }); fois = $v.fois.Count
                                dernier = $v.fois[$v.fois.Count - 1].ToString('o'); ouverte = [bool]$o
                                acquitte = [bool]($o -and (Test-ChampDefini $o 'acquitte'))
                                # (lot 152) chaque retour à son heure, pour le détail de « Revient souvent » (frise des 7 jours)
                                dates = @($v.fois | Select-Object -Last 60 | ForEach-Object { $_.ToString('o') })
                            }
                        })
                if ($recurrencesEtat.sale) {
                    $recurrencesEtat.sale = $false
                    try {
                        $jRec = [ordered]@{}
                        foreach ($k in $recurrences.Keys) {
                            $v = $recurrences[$k]
                            $jRec[$k] = [ordered]@{ fois = @($v.fois | ForEach-Object { $_.ToString('o') }); nom = $v.nom; site = $v.site; cible = $v.cible; raison = $v.raison; gravite = $v.gravite; poste = [bool]$v.poste }
                        }
                        [IO.File]::WriteAllText("$cheminRecurrences.tmp", ($jRec | ConvertTo-Json -Depth 5))
                        [IO.File]::Move("$cheminRecurrences.tmp", $cheminRecurrences, $true)
                    } catch { $Partage.Erreur = "Sauvegarde des récurrences : $($_.Exception.Message)" }
                }

                # (lot 186) les commandes arrivées pendant le calcul des alertes : traitées, la publication suit
                if ($Partage.Commandes.Count -gt 0) { . $traiterCommandes }
                & $jalon 'alertes'
                # (lot 185) LA PUBLICATION, en bloc : à la fin du tour, et aussi après une commande traitée à un point de passage
                # ($pointCommandes) — dot-sourcé dans la portée du tour, il lit l'état tel qu'il est à ce moment
                $publierEtat = {
                # niveau par hôte (pire gravité de ses alertes) pour colorer le tableau Machines
                $nivParIp = @{}
                $acqParIp = @{}
                foreach ($a in $pub) {
                    if (-not $a.cible) { continue }
                    # une alerte acquittée n'allume plus la ligne, mais la machine
                    # porte un repère pour qu'on sache qu'elle n'est pas tirée d'affaire
                    if ((Test-ChampDefini $a 'acquitte') -or (Test-ChampDefini $a 'silence')) { $acqParIp[[string]$a.cible] = $true; continue }
                    if (-not $nivParIp.ContainsKey($a.cible) -or $a.gravite -eq 'critique') { $nivParIp[$a.cible] = [string]$a.gravite }
                }
                foreach ($ipk in @($hotes.Keys)) {
                    if ($nivParIp.ContainsKey($ipk)) { $hotes[$ipk].niveau = $nivParIp[$ipk] }
                    elseif ($hotes[$ipk].surveille) { $hotes[$ipk].niveau = 'ok' }
                    elseif ($hotes[$ipk].Contains('niveau')) { $hotes[$ipk].Remove('niveau') }
                    if ($acqParIp.ContainsKey($ipk)) { $hotes[$ipk].acquitte = $true }
                    elseif ($hotes[$ipk].Contains('acquitte')) { $hotes[$ipk].Remove('acquitte') }
                }
                & $publierMachines

                $parCat = @{}
                foreach ($c in $controlesPublies) {
                    if (-not $parCat.ContainsKey($c.categorie)) { $parCat[$c.categorie] = @{ ok = 0; alerte = 0; critique = 0; inconnu = 0 } }
                    switch ($c.etat) {
                        'ok'       { $parCat[$c.categorie].ok++ }
                        'alerte'   { $parCat[$c.categorie].alerte++ }
                        'critique' { $parCat[$c.categorie].critique++ }
                        default    { $parCat[$c.categorie].inconnu++ }
                    }
                }
                # l'état global DÉRIVE des alertes actives (infra + machines).
                # Une alerte acquittée est prise en charge : elle reste listée mais
                # ne fait plus passer le bandeau au rouge.
                $vives  = @($pub | Where-Object { -not (Test-ChampDefini $_ 'acquitte') -and -not (Test-ChampDefini $_ 'silence') })
                $nbCrit = @($vives | Where-Object { $_.gravite -eq 'critique' }).Count
                $nbAl   = @($vives | Where-Object { $_.gravite -eq 'alerte' }).Count
                $nbAcq  = @($pub).Count - @($vives).Count
                $global = if ($nbCrit -gt 0) { 'critique' } elseif ($nbAl -gt 0) { 'alerte' } else { 'ok' }
                # la version de l'interface (date du plus récent fichier de web/) :
                # la télé se recharge seule quand elle change, après un déploiement
                $versionWeb = try {
                    $mxW = 0L
                    foreach ($fw in [IO.Directory]::GetFiles((Join-Path $Racine 'web'))) { $tk = [IO.File]::GetLastWriteTimeUtc($fw).Ticks; if ($tk -gt $mxW) { $mxW = $tk } }
                    [string]$mxW
                } catch { '' }
                # la version affichée au pied des pages : web/version.txt (« 1.34 2026-11-03 »),
                # relu à chaque tour — un lot qui ne touche que l'interface la change sans
                # redémarrer Phare (03/11) ; à défaut, celle d'en tête de ce fichier
                try {
                    $vtF = [IO.Path]::Combine($Racine, 'web', 'version.txt')
                    if ([IO.File]::Exists($vtF)) {
                        $vt = @(([IO.File]::ReadAllText($vtF)).Trim() -split '\s+')
                        if ($vt[0] -match '^\d+(\.\d+)+$' -and $vt[0] -ne [string]$Partage.VersionPhare.numero) {
                            $Partage.VersionPhare = [ordered]@{ numero = $vt[0]; date = $(if ($vt.Count -gt 1 -and $vt[1] -match '^\d{4}-\d\d-\d\d$') { $vt[1] } else { [string]$Partage.VersionPhare.date }) }
                        }
                    }
                } catch {}

                $etat = [ordered]@{
                    organisation = $Config.organisation
                    genere       = (Get-Date).ToString('o')
                    # (lot 281) le temps qu'il fait (Open-Meteo, tous les quarts d'heure) pour l'encart « Bonjour » ; $null sinon,
                    # et la raison du dernier raté (rien quand tout va bien)
                    meteo        = $meteoPub
                    meteoCause   = $(if ($meteoCause) { $meteoCause } else { $null })
                    demo         = [bool]$Demo
                    decouvertePause = [bool]$pauseDecouverte
                    machinesVersion = [int]$Partage.MachinesVersion
                    global       = $global
                    versionWeb   = $versionWeb
                    phare        = $Partage.VersionPhare
                    compteurs    = @{ critique = $nbCrit; alerte = $nbAl; acquittees = $nbAcq; total = $pub.Count }
                    alertes      = $pub
                    inventaire   = $inventaire
                    controles    = $controlesPublies
                    evenements   = @($journal)
                    decouverte   = Format-Decouverte $scan
                    machines     = @{
                        total        = $hotes.Count
                        serveurs     = @($hotes.Values | Where-Object { Est-Serveur $_.type }).Count
                        surveilles   = @($hotes.Values | Where-Object { $_.surveille }).Count
                        injoignables = @($hotes.Values | Where-Object { $_.etat -eq 'injoignable' }).Count
                        # le chiffre qui compte : un poste éteint le soir n'est pas une panne,
                        # une machine qu'on a choisi de surveiller et qui ne répond plus, si
                        # (hors de ses heures de service, une machine éteinte ne compte pas, 05/11)
                        surveillesInjoignables = @($hotes.Values | Where-Object { $_.surveille -and $_.etat -eq 'injoignable' -and -not $_.horsService }).Count
                        # les serveurs sous surveillance : la carte « Serveurs » de l'accueil les compte
                        serveursSurveilles = @($hotes.Values | Where-Object { $_.surveille -and (& $estServeurProd $_) } | ForEach-Object { $kS = & $identiteServeur $_; if ($kS) { $kS } else { [string]$_.ip } } | Sort-Object -Unique).Count   # (ADRIA) un serveur, une fois
                        enAlerte     = @($hotes.Values | Where-Object { $_.surveille -and ($_.Contains('niveau')) -and $_.niveau -in @('alerte', 'critique') }).Count
                        # jamais mesurées : l'agent n'autorise pas encore Phare. Ce n'est pas une
                        # panne mais un reste à déployer, d'où un compteur plutôt que des alertes.
                        sansMetriques = @($hotes.Values | Where-Object { $_.surveille -and $_.etat -eq 'ok' -and $_.metriquesTentees -and -not $_.mesureOk }).Count
                        # (12/11) apparues depuis 24 heures : la tuile « Depuis 24 heures » de la
                        # vue d'ensemble (qui ne charge pas l'inventaire) ; recompté chaque minute
                        nouvelles24h = $nouvelles24h
                    }
                    ecarts       = $ecarts
                    # prises de postes instables, et ce qui revient souvent (05/11)
                    prisesPostes = @($prisesPub)
                    recurrents   = @($recurrentsPub)
                    # les réseaux hors des sites, ceux ajoutés depuis Phare, ceux ignorés (05/11)
                    reseauxInconnus = @($reseauxInconnusPub)
                    # (12/11) ceux dont on sait ce qu'ils sont : usagers, téléphonie, VPN, extérieurs
                    reseauxReconnus = @($reseauxReconnusPub)
                    sitesAjoutes = @($sitesAjoutes.Values)
                    reseauxIgnores = @($reseauxIgnores.Keys)
                    # (12/11) les datacenters, la route des sites et l'arbitre du cluster
                    datacenters  = @($datacenters | ForEach-Object {
                            [ordered]@{ cle = [string]$_.cle; nom = [string]$_.nom; role = [string]$_.role; cidr = [string]$_.cidr; adresse = [string]$_.adresse
                                routeur = $_.routeur; noeud = $_.noeud; porteTrafic = [bool]($routeConnue -and $routeDc.via -eq [string]$_.routeur.ip) }
                        })
                    routeDc      = [ordered]@{ connue = $routeConnue; via = [string]$routeDc.via; dc = [string]$routeDc.dc
                        depuis = $(if ($routeDc.depuis) { ([datetime]$routeDc.depuis).ToString('o') } else { $null }); le = $(if ($routeDc.le) { ([datetime]$routeDc.le).ToString('o') } else { $null }); cible = [string]$routeDc.cible }
                    reseau       = $profilPublic   # (lot 170) le profil réseau : les conventions que la page applique aussi
                    arbitreDc    = $arbitreDc
                    arbitreEtat  = $(if ($arbitreDc -and $hotes.Contains($arbitreDc)) { [string]$hotes[$arbitreDc].etat } else { '' })
                    # (12/11) la téléphonie : les autocoms et les sites qui en dépendent
                    telephonie   = @($telephoniePub)
                    # (13/11) les services en ligne : chaque service du catalogue, suivi ou non, son état et
                    # ses incidents en cours ; les incidents terminés depuis 48 h
                    servicesEnLigne = [ordered]@{
                        lu = $(if ($servicesLu) { $servicesLu.ToString('o') } else { $null }); intervalleMin = 5
                        services = @($script:SERVICES_EN_LIGNE | ForEach-Object {
                                $eS = $servicesEtat[[string]$_.cle]; $suiviS = [bool](& $serviceSuivi $_)
                                [ordered]@{ cle = [string]$_.cle; nom = [string]$_.nom; usage = [string]$_.usage; page = [string]$_.page; suivi = $suiviS; seuil = [string]$_.seuil
                                    etat = $(if ($suiviS -and $eS) { [string]$eS.etat } elseif ($suiviS) { 'attente' } else { '' })
                                    depuis = $(if ($eS) { $eS.depuis } else { $null }); lu = $(if ($eS) { $eS.lu } else { $null }); erreur = $(if ($eS) { [string]$eS.erreur } else { '' })
                                    # (@(if …) et non $(if …) : un seul incident resterait une liste)
                                    incidents = @(if ($suiviS -and $eS) { $eS.incidents }) }
                            })
                        recents = @($servicesRecents.ToArray())
                    }
                    # (lot 75) les conteneurs Docker du serveur qui héberge Phare, pour la fiche de cette machine
                    conteneurs   = $(if ($conteneursEtat -and -not $conteneursEtat.erreur) { [ordered]@{ ip = [string]$ipLocale; lu = [string]$conteneursEtat.lu; liste = @($conteneursEtat.liste); versions = $versionsBilan; bibliotheques = $bibResume } } else { $null })
                    # (lot 178) le compte des tâches planifiées par résultat (le menu des Réglages ; le détail : /api/taches)
                    tachesCompte = $Partage.TachesCompte
                    # (lot 179) la conformité Wi-Fi : le résumé (onglet Sécurité › Wi-Fi, encart de la carte ; le détail : /api/wifi-conformite)
                    wifi = $(if ($wifiActif) { $(if ($wifiResume) { $wifiResume } else { [ordered]@{ lu = ''; modele = $wifiModele; erreur = $wifiErreur; enAttente = $true; sig = "attente|$wifiErreur" } }) } else { $null })
                    # le résumé du matin : son réglage et son dernier envoi (l'aperçu : /api/resume-matin)
                    resumeMatin  = [ordered]@{
                        actif = [bool]($sResume -and $sResume.actif); heure = $heureResume.ToString('hh\:mm'); jours = @($joursResume)
                        canaux = @($canauxResume); envoye = $resumeEtat.envoye; erreur = $resumeEtat.erreur
                    }
                    # (lot 151) ce que Phare occupe, la place de son disque, et combien de temps il garde (Réglages > Conservation)
                    stockage     = $mesureStockage
                    conservation = [ordered]@{ journalJours = [int]$sRet.journalJours; historiqueJours = [int]$sRet.historiqueJours; tuilesMo = [int]$plafondTuilesMo }
                    # (lot 155) ce que sert chaque communauté SNMP et chaque mot de passe d'agent (des identifiants et des nombres)
                    acces        = $(try { Get-UsageAcces -Hotes @($hotes.Values) -Communautes $commsSnmp -MotsDePasse $mdpsAgent } catch { $null })
                    # (lot 148) les notifications au choix : le mode, les canaux réglés (sans aucun secret), le dernier essai
                    notifications = [ordered]@{
                        regle = [bool]$reglesNotif; mode = $(if ($reglesNotif) { [string]$reglesNotif.mode } else { '' })
                        relais = [bool]($sMail -and $sMail.serveur -and $sMail.de)
                        destinataires = @(@($(if ($sMail) { $sMail.destinataires } else { @() })) | Where-Object { $_ }).Count
                        teams = [bool]($sTeams -and $sTeams.webhook)
                        teamsEssai = [bool]($sTeams -and $sTeams.webhookEssai)   # (lot 157) le canal Teams de test
                        anciens =[ordered]@{ courriel = [bool](Test-CourrielConfigure $sMail); teams = [bool]$teamsActif }
                        essai = $notifEssaiEtat; essaiTeams = $teamsEssaiEtat   # (lot 149)
                    }
                    # Répartition de secours : sans l'annuaire (conteneur Linux), on
                    # ne connaît pas le système des machines, mais on connaît
                    # toujours leur CATÉGORIE. Mieux vaut une carte juste et utile
                    # qu'une carte vide.
                    parCategorie = @(
                        $hotes.Values | Where-Object { -not $_.local -and $_.type } |
                            Group-Object { [string]$_.type } |
                            Sort-Object Count -Descending |
                            Select-Object -First 12 |
                            ForEach-Object { [ordered]@{ systeme = $_.Name; nombre = $_.Count } }
                    )
                    # (lot 143) CHAQUE type (pas les 12 premiers), son total et ses surveillées : les ronds « famille de
                    # machines » de la vue d'ensemble (imprimantes, onduleurs, NAS, caméras…)
                    parType = @(
                        $hotes.Values | Where-Object { -not $_.local -and $_.type } |
                            Group-Object { [string]$_.type } |
                            ForEach-Object { [ordered]@{ type = $_.Name; total = $_.Count; surveilles = @($_.Group | Where-Object { $_.surveille }).Count } }
                    )
                    # machines épinglées : suivi rapproché sur la page d'accueil
                    epingles     = @(
                        $hotes.Values | Where-Object { $_.epingle } | ForEach-Object {
                            [ordered]@{
                                ip = [string]$_.ip; nom = [string]$_.nom; type = [string]$_.type
                                site = [string]$_.site; etat = [string]$_.etat; ms = $_.ms
                                niveau = [string]$_.niveau; roles = @($_.roles)
                                metriques = $_.metriques; snmp = $_.snmp
                                silenceJusqua = [string]$_.silenceJusqua
                                # (lot 200) la version SNMP employée, et si son moteur SNMPv3 répond (l'inventaire du lot 199)
                                snmpV3 = $_.snmpV3; snmpCommOk = $_.snmpCommOk; forti = $_.forti; hoteVm = $_.hoteVm; hoteVmSource = $_.hoteVmSource; hoteVmGlpi = $_.hoteVmGlpi; vmsGlpi = $_.vmsGlpi; cartesBranchees = $_.cartesBranchees; imprimante = $(if ($_.imprimante) { [ordered]@{ lu = $_.imprimante.lu; version = [string]$_.imprimante.version } } else { $null })
                                # (lot 189, « la conso PoE et le débit », d'un switch et d'une borne) le PoE, le débit de la
                                # liaison montante, et ce que le contrôleur UniFi dit d'une borne — l'essentiel seulement
                                poe = $_.poe
                                # (ADRIA, 16/12) le résumé du ping sur 5 min (temps de réponse, gigue, pertes) : la carte d'une machine
                                # sans agent ni SNMP (la centrale d'alarme) le montre au lieu de « aucune mesure détaillée »
                                lien = $_.lien
                                portsResume = $(if ($_.portsResume) { $rP = $_.portsResume; [ordered]@{ uplinkKbps = $rP.uplinkKbps; uplinkNom = [string]$rP.uplinkNom; uplinkVitesse = $rP.uplinkVitesse; lu = $rP.lu
                                            routeurPort = [string]$rP.routeurPort; routeurKbpsIn = $rP.routeurKbpsIn; routeurKbpsOut = $rP.routeurKbpsOut; routeurLienMbps = $rP.routeurLienMbps
                                            routeurMontante = [bool]$rP.routeurMontante } } else { $null })   # (lot 191 ; lot 220 : la prise montante)
                                unifi = $(if ($_.unifi) { $uE = $_.unifi; [ordered]@{ typeUnifi = [string]$uE.typeUnifi; clients = $uE.clients; satisfaction = $uE.satisfaction
                                            uplinkBas = $uE.uplinkBas; uplinkHaut = $uE.uplinkHaut; uplinkVitesse = $uE.uplinkVitesse; uplinkNom = [string]$uE.uplinkNom; uplinkPort = $uE.uplinkPort
                                            poeW = $uE.poeW; temperatureC = $uE.temperatureC; surchauffe = [bool]$uE.surchauffe } } else { $null })
                            }
                        }
                    )
                    categories   = @($parCat.GetEnumerator() | ForEach-Object {
                        [pscustomobject]@{ nom = $_.Key; ok = $_.Value.ok; alerte = $_.Value.alerte; critique = $_.Value.critique }
                    })
                    # systèmes du parc et leur fin de support (annuaire, comptes actifs)
                    cycleVie     = $cycleVie
                    # fenêtres de maintenance, avec le nombre de machines qu'elles
                    # couvrent en ce moment
                    maintenances = @($maintenances | ForEach-Object {
                            $idM = [string]$_.id
                            [ordered]@{ id = $idM; nom = $_.nom; cibles = @($_.cibles); jours = @($_.jours); debut = $_.debut; fin = $_.fin; par = $_.par
                                enCours = @($enMaint.Values | Where-Object { $_.id -eq $idM }).Count }
                        })
                    certificats  = @($certifs.Values | Sort-Object { if ($null -ne $_.jours) { $_.jours } else { 99999 } })
                    # disques dont la prévision annonce un remplissage, les plus urgents d'abord
                    previsions   = @($hotes.Values | Where-Object { $_.prevision -and $null -ne $_.prevision.jours -and $_.prevision.jours -le 60 } |
                            Sort-Object { $_.prevision.jours } | Select-Object -First 8 | ForEach-Object {
                                [ordered]@{ ip = [string]$_.ip; nom = [string]$_.nom; lettre = $_.prevision.lettre; jours = $_.prevision.jours; pente = $_.prevision.pente; actuel = $_.prevision.actuel }
                            })
                    # consommables d'imprimante sous le seuil « bas », le plus bas
                    # d'abord (15 premiers) et les totaux (Imprimantes.ps1)
                    consommables = $consoEtat
                    # commune de chaque site réglée par l'exploitant (carte de l'accueil)
                    communesSites = $communesSites
                    # (lot 266, « toutes les bornes et tous les switchs que j'ai, plutôt que les UniFi ») ceux d'une AUTRE marque, que le
                    # contrôleur ne connaît pas (HP, Aruba, Aerohive…) : l'accueil les ajoute aux siens. Muet depuis plus d'une semaine et
                    # non surveillé, il a sans doute été retiré : compté à part (« anciens »), pas « hors ligne ».
                    parcAutres = $(
                        $parcA = [ordered]@{ bornes = [ordered]@{ total = 0; enLigne = 0; anciens = 0; horsLigne = [System.Collections.Generic.List[object]]::new() }; switchs = [ordered]@{ total = 0; enLigne = 0; anciens = 0; horsLigne = [System.Collections.Generic.List[object]]::new() } }
                        $limiteA = (Get-Date).AddDays(-7)
                        foreach ($hA in @($hotes.Values)) {
                            $cleA = switch ([string]$hA.type) { 'Borne Wi-Fi' { 'bornes' } 'Equipement reseau' { 'switchs' } default { '' } }
                            if (-not $cleA -or [string]$hA.etatSource -eq 'unifi' -or $hA.horsService) { continue }
                            $gA = $parcA[$cleA]; $etA = [string]$hA.etat
                            if ($etA -eq 'ok') { $gA.total++; $gA.enLigne++; continue }
                            if ($etA -ne 'injoignable') { continue }
                            $vuA = ConvertTo-DateLue $hA.dernierVu
                            if (-not $hA.surveille -and (-not $vuA -or $vuA -lt $limiteA)) { $gA.anciens++; continue }
                            $gA.total++; $gA.horsLigne.Add([ordered]@{ ip = [string]$hA.ip; nom = $(if ($hA.nom) { ([string]$hA.nom -split '\.')[0] } else { [string]$hA.ip }); site = [string]$hA.site })
                        }
                        $parcA)
                    # contrôleur UniFi : lu ou non, combien d'appareils, et l'erreur s'il y en a une
                    unifi = $etatUnifi
                    securite = $etatSecurite
                    # inventaire des postes lu dans GLPI : lu ou non, combien rattachés, BitLocker
                    glpi = $etatGlpi
                    conformite = $etatConformite
                    # établissements oubliés par l'exploitant, qu'on peut rétablir
                    sitesOublies = @($sitesOublies.Values | ForEach-Object { [ordered]@{ cidr = [string]$_.cidr; nom = [string]$_.nom; le = [string]$_.le; par = [string]$_.par; machines = $_.machines; reseaux = @($_.reseaux) } })
                    # sous-réseaux des serveurs de production : la carte « Serveurs » s'y limite…
                    zonesServeurs = $zonesServeurs
                    # …plus les serveurs du référentiel qui sont ailleurs (sauvegarde, hyperviseurs)
                    # (hors zone, seul un serveur documenté compte : on ne passe que ceux-là en revue)
                    serveursHorsZones = @($hotes.Values | Where-Object { (& $horsZone $_.ip) -and (& $estServeurProd $_) } | ForEach-Object { [string]$_.ip })   # (ADRIA, 09/12) référentiel ou surveillés (estServeurProd)
                    # (ADRIA, 09/12) les autres adresses d'un même serveur -> son adresse principale : ses alertes comptent pour lui seul
                    serveursAlias = (& $aliasServeurs)
                    # (ADRIA, 23/12) le coût de la consommation (conso.js) : le prix réglé dans la page, sinon celui par défaut
                    prixKwh = $(if ($prixRegle) { [double]$prixRegle.prix } else { [double](Get-ReglageEstimation 'prixKwh' $Config) })
                    prixKwhRegle = $prixRegle
                    consoDetail = $consoDetail
                    # (lot 260) le choix « pop-up télé » fait dans la fiche de ces machines-là (ip -> vrai / faux)
                    popupTele = $($ptE = [ordered]@{}; foreach ($hE in @($hotes.Values)) { if ($hE.Contains('popupTele')) { $ptE[[string]$hE.ip] = $hE.popupTele } }; $ptE)
                    # (ADRIA, 23/12) les ronds de l'écran « Tout fonctionne » de la télé (vide : son choix automatique)
                    teleRonds = @($Partage.TeleRonds)
                    telePaysage = [string]$Partage.TelePaysage   # (ADRIA, 23/12) littoral ou panorama
                    # inventaire matériel : versions logicielles des switchs par modèle
                    # (pour repérer ceux à mettre à jour), et équipements que les
                    # switchs voient en LLDP sans que le relevé les connaisse
                    versionsSwitchs = @(Get-VersionsSwitchs -Hotes $hotes)
                    voisinsInconnus = @($voisinsInconnus | Where-Object { -not $hotes.Contains([string]$_.ip) })
                    capacites    = [ordered]@{
                        traps = [bool]$ecouteTraps; teams = $teamsActif; glpi = $glpiActif
                        courriel = [bool](Test-CourrielConfigure $sMail); annuaireLdap = $ldapActif
                        switchsLus = $detailSwitch.Count
                        branchees = @($hotes.Values | Where-Object { $_.branchement }).Count
                    }
                }
                $Partage.Etat = $etat | ConvertTo-Json -Depth 12
                $Partage.Version++
                # (lot 185) les commandes traitées jusqu'ici sont dans l'état publié : la page qui les attend relit l'état
                $Partage.CmdFaite = $seqTraitee
                }
                . $publierEtat
                $etatPartiel = $false
                $Partage.Erreur = $null

                & $jalon 'publication'
                # --- notifications : on ne prévient pas de ce dont quelqu'un s'occupe ---
                # Un seul filtrage, partagé par le courriel, Teams et GLPI : en
                # silence, en maintenance ou acquittée, une alerte ne part nulle part.
                $notifiables = [System.Collections.Generic.List[object]]::new()
                foreach ($ev in $transitions) {
                    $c = [string]$ev.cible
                    if ($c -and ($silences.Contains($c) -or $enMaint.ContainsKey($c))) { continue }
                    $acq = $false
                    foreach ($a in $pub) { if ([string]$a.cible -eq $c -and (Test-ChampDefini $a 'acquitte')) { $acq = $true; break } }
                    if ($acq) { continue }
                    $tp = if ([string]$ev.vers -eq 'ok') { 'cloture' } elseif ($ev.de) { 'aggravation' } else { 'ouverture' }
                    # le libellé du journal est « CIBLE : raison » ; on n'en garde que la cible.
                    # (précalculé : un -replace avec virgule dans un littéral de table ne parse pas)
                    $nomCible = ([string]$ev.libelle) -replace ' : .*$', ''
                    $notifiables.Add(@{ type = $tp; id = [string]$ev.id; de = [string]$ev.de; alerte = [ordered]@{ gravite = [string]$ev.vers; cibleNom = $nomCible; raison = [string]$ev.raison; cible = $c } })
                }

                # (lot 148) les notifications AU CHOIX (Notifications.ps1) : avec un réglage, seules les alertes qu'il
                # retient partent sur Teams et par courriel — selon son mode : coupé, essai (le courriel, à l'adresse
                # d'essai seulement), actif. Sans réglage, comme avant (courriel.actif, teams.actif). GLPI : inchangé.
                if ([string]$Partage.ReglesNotif -ne [string]$reglesNotifTexte) {
                    $reglesNotifTexte = [string]$Partage.ReglesNotif
                    $reglesNotif = if ($reglesNotifTexte) { try { Get-ReglesNotifPropres ($reglesNotifTexte | ConvertFrom-Json) } catch { $null } } else { $null }
                }
                $modeNotif = if ($reglesNotif) { [string]$reglesNotif.mode } else { '' }
                $choisieNotif = {
                    param($n)
                    $tyN = ([string]$n.id) -replace '^.*\|', ''
                    $grN = if ($n.type -eq 'cloture') { [string]$n.de } else { [string]$n.alerte.gravite }
                    $ciN = [string]$n.alerte.cible
                    $tmN = if ($ciN -and $hotes.Contains($ciN)) { [string]$hotes[$ciN].type } else { '' }
                    Test-RegleNotif -Regles $reglesNotif.regles -Type $tyN -TypeMachine $tmN -Gravite $grN
                }
                $notifCanaux = if (-not $reglesNotif) { $notifiables } else { @(if ($modeNotif -ne 'coupe') { foreach ($n in $notifiables) { if (& $choisieNotif $n) { $n } } }) }
                # (lot 157) le canal relu ICI aussi : une commande d'essai traitée après le relevé (lot 145) suit souvent de
                # peu l'enregistrement du webhook de test — sans cela, l'essai partait avec l'ancien canal (« aucun webhook »)
                if ([string]$Partage.Canal -ne [string]$canalTexte) { $canalTexte = [string]$Partage.Canal; . $appliquerCanal }
                # (lot 157) Teams comme le courriel : en essai, vers le canal DE TEST seulement (webhookEssai) ; en actif,
                # vers le vrai canal ; sans réglage, comme avant
                # (lot 158) PLUSIEURS webhooks possibles (un par ligne) : une carte vers chacun
                $hooksNotif = @()
                if ($reglesNotif) {
                    if ($modeNotif -eq 'actif' -and $sTeams -and $sTeams.webhook) { $hooksNotif = @(Get-ListeWebhooks ([string]$sTeams.webhook)) }
                    elseif ($modeNotif -eq 'essai' -and $sTeams -and $sTeams.webhookEssai) { $hooksNotif = @(Get-ListeWebhooks ([string]$sTeams.webhookEssai)) }
                }
                elseif ($teamsActif) { $hooksNotif = @(Get-ListeWebhooks ([string]$sTeams.webhook)) }
                $hookNotif = @($hooksNotif) -join "`n"
                if ($hookNotif -ne $hookFileTeams) { $fileTeams.Clear(); $hookFileTeams = $hookNotif }
                $teamsEnvoi = [bool]$hookNotif
                # le relais de courriel, tel que le réglage l'emploie : en essai, vers les seules adresses d'essai
                $relaisNotif = [bool]($sMail -and $sMail.serveur -and $sMail.de)
                $mailNotif = $null
                if (-not $reglesNotif) { if (Test-CourrielConfigure $sMail) { $mailNotif = $sMail } }
                elseif ($relaisNotif -and $modeNotif -ne 'coupe') {
                    $destN = if ($modeNotif -eq 'essai') { @(Get-ListeAdresses ([string]$reglesNotif.adresseEssai)) } else { @(@($sMail.destinataires) | Where-Object { $_ }) }
                    if ($destN.Count) {
                        $mailNotif = [pscustomobject]@{ actif = $true; serveur = $sMail.serveur; port = $sMail.port; tls = $sMail.tls; utilisateur = $sMail.utilisateur; motDePasse = $sMail.motDePasse
                            de = $sMail.de; destinataires = $destN; regroupementMinutes = $sMail.regroupementMinutes; adresseInterface = $sMail.adresseInterface }
                    }
                }
                # Teams : une carte par fenêtre de regroupement
                if ($teamsEnvoi) {
                    foreach ($n in $notifCanaux) { $fileTeams.Add($n) }
                    $fenT = if ($sTeams.regroupementMinutes) { [double]$sTeams.regroupementMinutes } else { 2 }
                    if ($fileTeams.Count -and ($maintenant - $dernierTeams).TotalMinutes -ge $fenT) {
                        $dernierTeams = $maintenant
                        $adr = if ($sMail -and $sMail.adresseInterface) { [string]$sMail.adresseInterface } elseif ($sTeams.adresseInterface) { [string]$sTeams.adresseInterface } else { '' }
                        $carte = Format-CarteTeams -Transitions $fileTeams.ToArray() -Organisation ([string]$Config.organisation.nom) -Adresse $adr -Essai:($reglesNotif -and $modeNotif -eq 'essai')
                        $nbT = $fileTeams.Count
                        $fileTeams.Clear()
                        $kH = 0
                        foreach ($hk in $hooksNotif) {
                            $kH++
                            try {
                                $psN = & $nouveauTravail $script:TravailTeams
                                $null = $psN.AddArgument($hk).AddArgument($carte)
                                $nmH = Get-NomWebhook -Noms $sTeams.noms -Url $hk -Rang $kH -Total @($hooksNotif).Count   # (lot 160) son nom
                                $notifEnVol.Add(@{ quoi = 'teams'; ps = $psN; async = $psN.BeginInvoke(); libelle = "$nbT transition(s)$(if ($reglesNotif -and $modeNotif -eq 'essai') { ' (canal de test)' })$(if ($nmH) { " — $nmH" })" })
                            } catch { $Partage.Erreur = "Teams : $($_.Exception.Message)" }
                        }
                    }
                }
                # (lot 149) « Publier un essai dans Teams » : un court message dans le canal réglé, quel que soit le mode
                if ($essaiTeams) {
                    $parTE = [string]$essaiTeams.par; $cibleTE = [string]$essaiTeams.cible; $essaiTeams = $null
                    $teamsEssaiEtat.le = $maintenant.ToString('o'); $teamsEssaiEtat.ok = $false; $teamsEssaiEtat.erreur = ''; $teamsEssaiEtat.enCours = $false
                    $teamsEssaiEtat.cible = $(if ($cibleTE -eq 'essai') { 'essai' } else { 'canal' }); $teamsEssaiEtat.n = 0
                    $hookTE = if ($cibleTE -eq 'essai') { $(if ($sTeams) { [string]$sTeams.webhookEssai } else { '' }) } else { $(if ($sTeams) { [string]$sTeams.webhook } else { '' }) }
                    $hooksTE = @(Get-ListeWebhooks $hookTE)   # (lot 158) plusieurs : un essai vers chacun
                    $teamsEssaiEtat.nb = $hooksTE.Count; $teamsEssaiReste = 0; $teamsEssaiErreurs.Clear()
                    if (-not $hooksTE.Count) { $teamsEssaiEtat.erreur = $(if ($cibleTE -eq 'essai') { 'aucun webhook Teams de test réglé' } else { 'aucun webhook Teams réglé' }) }
                    else {
                        try {
                            # (lot 157) vers le canal de test : les alertes en cours que les choix retiennent — ce qu'on aurait reçu
                            $lotT = [System.Collections.Generic.List[object]]::new()
                            if ($cibleTE -eq 'essai') {
                                foreach ($a in @($pub)) {
                                    if ((Test-ChampDefini $a 'acquitte') -or (Test-ChampDefini $a 'silence')) { continue }
                                    $nT = @{ type = 'ouverture'; id = [string]$a.id; de = ''; alerte = [ordered]@{ gravite = [string]$a.gravite; cibleNom = $(if ($a.cibleNom) { [string]$a.cibleNom } else { [string]$a.cible }); raison = [string]$a.raison; cible = [string]$a.cible } }
                                    if (-not $reglesNotif -or (& $choisieNotif $nT)) { $lotT.Add($nT) }
                                }
                                $teamsEssaiEtat.n = $lotT.Count
                            }
                            $carteTE = Format-CarteEssaiTeams -Organisation ([string]$Config.organisation.nom) -Adresse ([string]$sTeams.adresseInterface) -Par $parTE -CanalDeTest:($cibleTE -eq 'essai') -Transitions $lotT.ToArray()
                            $kE = 0
                            foreach ($hk in $hooksTE) {
                                $kE++
                                $nmE = Get-NomWebhook -Noms $sTeams.noms -Url $hk -Rang $kE -Total $hooksTE.Count   # (lot 160) son nom
                                $nE = if ($nmE) { " $nmE" } else { '' }
                                $psTE = & $nouveauTravail $script:TravailTeams
                                $null = $psTE.AddArgument($hk).AddArgument($carteTE)
                                $notifEnVol.Add(@{ quoi = 'teams'; ps = $psTE; async = $psTE.BeginInvoke(); libelle = "message d'essai$(if ($cibleTE -eq 'essai') { " (canal de test$nE)" } elseif ($nE) { " (canal$nE)" })"; fait = "Teams : message d'essai publié$(if ($cibleTE -eq 'essai') { " dans le canal de test$nE" } elseif ($nE) { " dans le canal$nE" })"; essaiTeams = $true; rang = $kE; nomW = $nmE })
                                $teamsEssaiReste++
                            }
                            $teamsEssaiEtat.enCours = $true
                        } catch { $teamsEssaiEtat.erreur = $_.Exception.Message }
                    }
                }
                # GLPI : un ticket à l'ouverture (ou l'aggravation) d'une alerte
                # CRITIQUE, un suivi à son rétablissement
                if ($glpiActif) {
                    foreach ($n in $notifiables) {
                        if (-not $n.id -or -not $alertes.Contains($n.id)) {
                            # une alerte close n'est plus dans le magasin : son ticket a été
                            # retenu à part
                            if ($n.type -eq 'cloture' -and $n.id -and $ticketsGlpi.ContainsKey($n.id)) {
                                $tk = $ticketsGlpi[$n.id]; $ticketsGlpi.Remove($n.id)
                                $psG = & $nouveauTravail $script:TravailGlpi
                                $null = $psG.AddArgument($sGlpi).AddArgument('suivi').AddArgument(@{ ticket = $tk; cle = $n.id; contenu = "Phare : rétabli le $((Get-Date).ToString('dd/MM/yyyy à HH:mm')). $($n.alerte.raison)" })
                                $notifEnVol.Add(@{ quoi = 'glpi'; ps = $psG; async = $psG.BeginInvoke(); libelle = "suivi du ticket $tk" })
                            }
                            continue
                        }
                        if ($n.type -eq 'cloture' -or $n.alerte.gravite -ne 'critique' -or $ticketsGlpi.ContainsKey($n.id)) { continue }
                        $ticketsGlpi[$n.id] = 0   # réservé : pas de second ticket pendant la création
                        $al = $alertes[$n.id]
                        $site = if ($al.cibleSite) { " — site $($al.cibleSite)" } else { '' }
                        $titre = "[Phare] CRITIQUE — $($n.alerte.cibleNom) : $($n.alerte.raison)"
                        if ($titre.Length -gt 250) { $titre = $titre.Substring(0, 250) }
                        $corps = "Alerte ouverte par Phare le $((Get-Date).ToString('dd/MM/yyyy à HH:mm')).<br><br><b>Équipement :</b> $($n.alerte.cibleNom) ($($n.alerte.cible))$site<br><b>Raison :</b> $($n.alerte.raison)"
                        $psG = & $nouveauTravail $script:TravailGlpi
                        $null = $psG.AddArgument($sGlpi).AddArgument('creer').AddArgument(@{ titre = $titre; contenu = $corps; urgence = 4; cle = $n.id })
                        $notifEnVol.Add(@{ quoi = 'glpi'; ps = $psG; async = $psG.BeginInvoke(); libelle = $n.alerte.cibleNom })
                    }
                }
                # récolte des envois Teams et GLPI, sans jamais attendre
                for ($i = $notifEnVol.Count - 1; $i -ge 0; $i--) {
                    $w = $notifEnVol[$i]
                    if (-not $w.async.IsCompleted) { continue }
                    $r = $null
                    try { $o = $w.ps.EndInvoke($w.async); if ($o -and $o.Count) { $r = $o[0] } } catch { $r = $_.Exception.Message }
                    try { $w.ps.Dispose() } catch {}
                    $notifEnVol.RemoveAt($i)
                    if ($w.quoi -eq 'teams') {
                        $err = [string]$r
                        $faitT = if ($w.fait) { [string]$w.fait } else { "Teams : $($w.libelle) publiée(s)" }
                        & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = $(if ($err) { "Teams : envoi refusé ($($w.libelle)) — $err" } else { $faitT }); categorie = 'Teams'; de = $null; vers = $(if ($err) { 'echec' } else { 'info' }) })
                        if ($w.resume -and $err) { $resumeEtat.erreur = "Teams : $err"; & $sauverResume }
                        if ($w.essaiTeams) {
                            # (lot 149, lot 158) un essai par webhook : fini quand tous ont répondu, réussi si aucun n'a refusé
                            if ($err) { $teamsEssaiErreurs.Add($(if ($w.nomW) { "$($w.nomW) : $err" } elseif ([int]$teamsEssaiEtat.nb -gt 1) { "n°$($w.rang) : $err" } else { $err })) }
                            $teamsEssaiReste--
                            if ($teamsEssaiReste -le 0) { $teamsEssaiEtat.enCours = $false; $teamsEssaiEtat.ok = ($teamsEssaiErreurs.Count -eq 0); $teamsEssaiEtat.erreur = ($teamsEssaiErreurs -join ' ; ') }
                        }
                    }
                    else {
                        if ($r -and $r.ok -and $r.action -eq 'creer') {
                            $ticketsGlpi[[string]$r.cle] = [int]$r.id
                            if ($alertes.Contains([string]$r.cle)) {
                                $al = $alertes[[string]$r.cle]
                                if ($al -is [System.Collections.IDictionary]) { $al['ticket'] = [int]$r.id } else { $al | Add-Member -NotePropertyName ticket -NotePropertyValue ([int]$r.id) -Force }
                                & $sauverAlertes
                            }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "GLPI : ticket n°$($r.id) ouvert pour $($w.libelle)"; categorie = 'GLPI'; de = $null; vers = 'info' })
                        }
                        elseif ($r -and $r.ok) { & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "GLPI : $($w.libelle) complété"; categorie = 'GLPI'; de = $null; vers = 'info' }) }
                        else {
                            if ($r -and $r.cle -and $ticketsGlpi.ContainsKey([string]$r.cle) -and $ticketsGlpi[[string]$r.cle] -eq 0) { $ticketsGlpi.Remove([string]$r.cle) }
                            $msgG = if ($r -and $r.erreur) { $r.erreur } else { [string]$r }
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "GLPI : échec ($($w.libelle)) — $msgG"; categorie = 'GLPI'; de = $null; vers = 'echec' })
                        }
                    }
                }

                # --- notification par courriel (inactive tant qu'elle n'est pas configurée) ---
                # (lot 148) $mailNotif : le relais tel que le réglage l'emploie (en essai, vers l'adresse d'essai)
                if ($mailNotif) {
                    foreach ($n in $notifCanaux) { $fileCourriel.Add(@{ type = $n.type; alerte = $n.alerte }) }
                    # regroupement : un message par fenêtre, pas un par alerte
                    $fenetre = if ($mailNotif.regroupementMinutes) { [double]$mailNotif.regroupementMinutes } else { 5 }
                    if ($fileCourriel.Count -and ($maintenant - $dernierCourriel).TotalMinutes -ge $fenetre) {
                        $dernierCourriel = $maintenant
                        $mise = Format-CourrielAlertes -Transitions $fileCourriel.ToArray() `
                            -Organisation ([string]$Config.organisation.nom) -Adresse ([string]$mailNotif.adresseInterface)
                        $fileCourriel.Clear()
                        if ($mise) {
                            if ($modeNotif -eq 'essai') { $mise.sujet = '[essai] ' + $mise.sujet }
                            try {
                                $psC = & $nouveauTravail $script:TravailCourriel
                                $null = $psC.AddArgument($mailNotif).AddArgument($mise.sujet).AddArgument($mise.corps)
                                $envoisEnVol.Add(@{ ps = $psC; async = $psC.BeginInvoke(); sujet = $mise.sujet })
                            } catch { $Partage.Erreur = "Courriel : $($_.Exception.Message)" }
                        }
                    }
                }
                else { $fileCourriel.Clear() }
                # (lot 148) « M'envoyer un essai » : tout de suite, à l'adresse donnée, les alertes EN COURS que les règles
                # retiennent (ou, s'il n'y en a aucune, un message qui le dit) — que le mode soit coupé, essai ou actif
                if ($essaiNotif) {
                    $adrE = [string]$essaiNotif.adresse
                    if (-not $adrE -and $reglesNotif) { $adrE = [string]$reglesNotif.adresseEssai }
                    $essaiNotif = $null
                    # (lot 158) plusieurs adresses de test, séparées par des virgules : un seul message, à toutes
                    $adrsE = @(Get-ListeAdresses $adrE | Select-Object -First 10)
                    $adrE = $adrsE -join ', '
                    $notifEssaiEtat.le = $maintenant.ToString('o'); $notifEssaiEtat.adresse = $adrE; $notifEssaiEtat.ok = $false; $notifEssaiEtat.erreur = ''; $notifEssaiEtat.n = 0; $notifEssaiEtat.enCours = $false
                    $invalE = @($adrsE | Where-Object { $_ -notmatch '^[^@\s<>"(),;:]{1,64}@[A-Za-z0-9.-]{1,120}\.[A-Za-z]{2,24}$' })
                    if (-not $adrsE.Count -or $invalE.Count) { $notifEssaiEtat.erreur = $(if ($invalE.Count) { "adresse d'essai invalide : $($invalE[0].Substring(0, [math]::Min(60, $invalE[0].Length)))" } else { "adresse d'essai absente" }) }
                    elseif (-not $relaisNotif) { $notifEssaiEtat.erreur = 'relais de courriel non réglé : Alertes > Réglages > Notifications, « Régler le canal »' }
                    else {
                        $lotE = [System.Collections.Generic.List[object]]::new()
                        foreach ($a in @($pub)) {
                            if ((Test-ChampDefini $a 'acquitte') -or (Test-ChampDefini $a 'silence')) { continue }
                            $nE = @{ type = 'ouverture'; id = [string]$a.id; de = ''; alerte = [ordered]@{ gravite = [string]$a.gravite; cibleNom = $(if ($a.cibleNom) { [string]$a.cibleNom } else { [string]$a.cible }); raison = [string]$a.raison; cible = [string]$a.cible } }
                            if (-not $reglesNotif -or (& $choisieNotif $nE)) { $lotE.Add($nE) }
                        }
                        $notifEssaiEtat.n = $lotE.Count
                        $miseE = if ($lotE.Count) { Format-CourrielAlertes -Transitions $lotE.ToArray() -Organisation ([string]$Config.organisation.nom) -Adresse ([string]$sMail.adresseInterface) } else { $null }
                        $sujetE = if ($miseE) { '[essai] ' + $miseE.sujet } else { '[essai] Phare — notifications' }
                        $intro = "Essai des notifications de Phare$(if ($reglesNotif) { " (mode : $($reglesNotif.mode), $(@($reglesNotif.regles).Count) sorte(s) d'alertes choisie(s))" })." + [Environment]::NewLine +
                            $(if ($lotE.Count) { "Voici les $($lotE.Count) alerte(s) en cours que vos choix retiennent — ce que vous auriez reçu." } else { 'Aucune alerte en cours ne correspond à vos choix en ce moment : ce message prouve seulement que le courriel arrive.' }) + [Environment]::NewLine + [Environment]::NewLine
                        $corpsE = $intro + $(if ($miseE) { [string]$miseE.corps } else { '' })
                        $confE = [pscustomobject]@{ actif = $true; serveur = $sMail.serveur; port = $sMail.port; tls = $sMail.tls; utilisateur = $sMail.utilisateur; motDePasse = $sMail.motDePasse; de = $sMail.de; destinataires = @($adrsE) }
                        try {
                            $psE = & $nouveauTravail $script:TravailCourriel
                            $null = $psE.AddArgument($confE).AddArgument($sujetE).AddArgument($corpsE)
                            $envoisEnVol.Add(@{ ps = $psE; async = $psE.BeginInvoke(); sujet = "$sujetE (à $adrE)"; essai = $true })
                            $notifEssaiEtat.enCours = $true
                        } catch { $notifEssaiEtat.erreur = $_.Exception.Message }
                    }
                }
                # récolte des envois terminés, sans jamais attendre
                for ($i = $envoisEnVol.Count - 1; $i -ge 0; $i--) {
                    $w = $envoisEnVol[$i]
                    if (-not $w.async.IsCompleted) { continue }
                    $err = ''
                    try { $r = $w.ps.EndInvoke($w.async); if ($r -and $r.Count) { $err = [string]$r[0] } } catch { $err = $_.Exception.Message }
                    try { $w.ps.Dispose() } catch {}
                    $libelle = if ($err) { "Courriel NON envoyé ($($w.sujet)) : $err" } else { "Courriel envoyé : $($w.sujet)" }
                    & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = $libelle; categorie = 'Courriel'; de = $null; vers = $(if ($err) { 'echec' } else { 'info' }); raison = $err })
                    if ($err) { $Partage.Erreur = "Courriel : $err" }
                    if ($w.resume -and $err) { $resumeEtat.erreur = "courriel : $err"; & $sauverResume }
                    if ($w.essai) { $notifEssaiEtat.enCours = $false; $notifEssaiEtat.ok = -not $err; $notifEssaiEtat.erreur = $err }   # (lot 148)
                    $envoisEnVol.RemoveAt($i)
                }
                # (lot 148) l'essai se lit tout de suite par /api/notifications : l'état, lui, est publié plus haut dans le
                # tour (il le montrerait un tour plus tard, dix secondes)
                $jsEssai = $notifEssaiEtat | ConvertTo-Json -Compress
                if ($jsEssai -ne [string]$Partage.NotifEssai) { $Partage.NotifEssai = $jsEssai }
                $jsEssaiT = $teamsEssaiEtat | ConvertTo-Json -Compress   # (lot 149)
                if ($jsEssaiT -ne [string]$Partage.TeamsEssai) { $Partage.TeamsEssai = $jsEssaiT }

                # --- le résumé du matin (05/11) : une fois par jour de résumé, dans les
                # trois heures qui suivent son heure (un redémarrage à 14 h n'envoie pas
                # « le matin ») ; l'aperçu, lui, est recalculé toutes les 10 minutes ---
                $isoR = [int]$maintenant.DayOfWeek; if ($isoR -eq 0) { $isoR = 7 }
                $aujR = $maintenant.ToString('yyyy-MM-dd')
                $duR = [bool]($sResume -and $sResume.actif -and $canauxResume.Count -and $joursResume -contains $isoR -and $maintenant.TimeOfDay -ge $heureResume -and
                    $maintenant.TimeOfDay -lt $heureResume.Add([TimeSpan]::FromHours(3)) -and $resumeEtat.dernierJour -ne $aujR)
                $essaiR = [bool]$resumeEtat.essai
                if ($duR -or $essaiR -or ($maintenant - $resumeEtat.apercu).TotalMinutes -ge 10) {
                    $resumeEtat.apercu = $maintenant
                    try {
                        $sitesR = @{}
                        foreach ($rh in $hotes.Values) { if ($rh.site) { $sitesR[[string]$rh.ip] = [string]$rh.site } }
                        # (lot 161) la nuit s'arrête à l'heure du résumé, même pour un aperçu ou un essai de l'après-midi
                        $rN = Get-ResumeNuit -CheminJournal $cheminJournal -Debut (Get-DebutNuit -Maintenant $maintenant -Jours $joursResume) -Fin (Get-FinNuit -Maintenant $maintenant -Heure $heureResume) `
                            -Alertes $pub -Recurrents $recurrentsPub -Prises @($prisesPub) -Sites $sitesR
                        $adrR = if ($sMail -and $sMail.adresseInterface) { [string]$sMail.adresseInterface } elseif ($sTeams -and $sTeams.adresseInterface) { [string]$sTeams.adresseInterface } else { '' }
                        $miseR = Format-ResumeMatin -Resume $rN -Organisation ([string]$Config.organisation.nom) -Adresse $adrR
                        $Partage.ResumeMatin = ([ordered]@{ sujet = $miseR.sujet; corps = $miseR.corps; calcule = $maintenant.ToString('o') } | ConvertTo-Json -Compress)
                        if ($duR -or $essaiR) {
                            if ($duR) { $resumeEtat.dernierJour = $aujR }
                            $resumeEtat.essai = $false
                            $sujetR = if ($essaiR -and -not $duR) { "[essai] $($miseR.sujet)" } else { $miseR.sujet }
                            if (-not $canauxResume.Count) {
                                $resumeEtat.erreur = 'aucun canal réglé (Alertes > Réglages > Notifications, « Régler le canal » ; il faut des destinataires pour le courriel)'
                                & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Résumé du matin : $($resumeEtat.erreur)"; categorie = 'Courriel'; de = $null; vers = 'echec' })
                            }
                            else {
                                $resumeEtat.envoye = $maintenant.ToString('o'); $resumeEtat.erreur = ''
                                foreach ($cn in $canauxResume) {
                                    if ($cn -eq 'courriel') {
                                        $psR = & $nouveauTravail $script:TravailCourriel
                                        $null = $psR.AddArgument($sMail).AddArgument($sujetR).AddArgument($miseR.corps)
                                        $envoisEnVol.Add(@{ ps = $psR; async = $psR.BeginInvoke(); sujet = $sujetR; resume = $true })
                                    }
                                    else {
                                        # (lot 158) vers chacun des vrais canaux Teams
                                        $hooksR = @(Get-ListeWebhooks ([string]$sTeams.webhook)); $kR = 0
                                        foreach ($hk in $hooksR) {
                                            $kR++; $nmR = Get-NomWebhook -Noms $sTeams.noms -Url $hk -Rang $kR -Total $hooksR.Count; $nR = if ($nmR) { " — $nmR" } else { '' }
                                            $psR = & $nouveauTravail $script:TravailTeams
                                            $null = $psR.AddArgument($hk).AddArgument($miseR.carte)
                                            $notifEnVol.Add(@{ quoi = 'teams'; ps = $psR; async = $psR.BeginInvoke(); libelle = "résumé du matin$nR"; fait = "Teams : résumé du matin publié ($sujetR)$nR"; resume = $true })
                                        }
                                    }
                                }
                            }
                            & $sauverResume
                        }
                    } catch { $Partage.Erreur = "Résumé du matin : $($_.Exception.Message)" }
                }

                & $jalon 'notifications, résumé'; . $pointCommandes   # (lot 185)
                # --- séries temporelles du parc : une mesure toutes les 5 min ---
                if (($maintenant - $dernierPointParc).TotalMinutes -ge 5) {
                    $dernierPointParc = $maintenant
                    try {
                        $null = Add-PointParc -Dossier $dossierHisto -Maintenant $maintenant `
                            -Machines $etat.machines.total -Injoignables $etat.machines.injoignables `
                            -Critiques $nbCrit -Alertes $nbAl -SansMetriques $etat.machines.sansMetriques `
                            -Surveillees $etat.machines.surveilles
                    } catch {}
                }
                # Compaction : le détail récent est gardé, le passé est résumé. Un
                # seul fichier par tour pour ne jamais bloquer la boucle, même avec
                # des centaines de machines suivies.
                if (($maintenant - $derniereCompaction).TotalMinutes -ge 2) {
                    $derniereCompaction = $maintenant
                    try {
                        if (-not $filesHisto -or $filesHisto.Count -eq 0) {
                            $filesHisto = [System.Collections.Generic.Queue[string]]::new()
                            foreach ($fh in [IO.Directory]::GetFiles($dossierHisto, '*.csv')) { $filesHisto.Enqueue($fh) }
                        }
                        # (lot 151) 0 = sans limite, comme pour le journal (Compress-Historique effaçait TOUT ce qui précède « maintenant - 0 jour »)
                        $joursH = if ([int]$sRet.historiqueJours -gt 0) { [int]$sRet.historiqueJours } else { 36500 }
                        if ($filesHisto.Count) { $null = Compress-Historique -Chemin $filesHisto.Dequeue() -Maintenant $maintenant -Jours $joursH }
                    } catch {}
                }
                # --- conservation : élagage du journal, une fois par jour ---
                # La première passe a lieu dès le démarrage ($derniereRetention vaut
                # MinValue), ce qui rattrape un arrêt prolongé ; ensuite, une fois
                # par jour. Sur un service qui tourne en continu, cela suffit.
                if ([int]$sRet.journalJours -gt 0 -and ($maintenant - $derniereRetention).TotalHours -ge 24) {
                    $derniereRetention = $maintenant
                    try {
                        $oubliees = Compress-Journal -Chemin $cheminJournal -Jours ([int]$sRet.journalJours)
                        if ($oubliees -gt 0) {
                            & $ajouter ([pscustomobject]@{ date = (Get-Date).ToString('o'); libelle = "Conservation : $oubliees événement(s) de plus de $($sRet.journalJours) jours effacé(s) du journal"; categorie = 'Phare'; de = $null; vers = 'info' })
                        }
                    } catch { $Partage.Erreur = "Élagage du journal : $($_.Exception.Message)" }
                }
            }
            catch {
                $Partage.Erreur = "$($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)"
            }
            # le tour, chronométré (06/11) : ses étapes lentes, et le plus long des
            # dix dernières minutes
            try {
                & $jalon 'parc, journal'; . $pointCommandes   # (lot 185)
                $msTour = [int]$chronoTour.ElapsedMilliseconds
                $infoTour = [ordered]@{ le = (Get-Date).ToString('o'); ms = $msTour; etapes = @($etapesTour | Sort-Object { $_.ms } -Descending | Select-Object -First 6) }
                $Partage.Tour = $infoTour
                $lent = $Partage.TourLent
                if (-not $lent -or $msTour -ge [int]$lent.ms -or ((Get-Date) - [datetime]$lent.le).TotalMinutes -ge 10) { $Partage.TourLent = $infoTour }
            } catch {}
            # (lot 178) les tâches planifiées : l'observateur, l'hôte relu toutes les 30 s, la page publiée ; le registre gardé
            # au plus une fois par minute quand un travail a fini
            try {
                & $suivreTaches
                if (((Get-Date) - $etatTaches.hoteLuA).TotalSeconds -ge 30) {
                    $etatTaches.hoteLuA = Get-Date; $etatTaches.hote = Read-TachesHote -Dossier $dossierDonnees -Cadences $cadDem
                    # (ADRIA, 09/12) la liste des conteneurs écrite moins souvent : elle n'est dite périmée qu'au-delà de
                    # deux fréquences et demie (5 min au moins, comme avant)
                    $tLc = @($etatTaches.hote.taches) | Where-Object { $_.id -eq 'hote:phare-conteneurs' } | Select-Object -First 1
                    $secLc = if ($tLc -and $tLc['cadenceAppliquee']) { [math]::Max([int]$tLc['cadenceAppliquee'], [int](& $cad 'hote:phare-conteneurs')) } else { 15 }
                    $script:CONTENEURS_PEREMPTION_SEC = [int][math]::Max(300, $secLc * 2.5 + 60)
                }
                $defsEval = @(foreach ($d in $defsTaches) { [ordered]@{ id = $d.id; nom = $d.nom; quoi = $d.quoi; quand = $d.quand; actif = [bool](& $d.actif); pourquoi = $(if ($d.Contains('pourquoi')) { [string](& $d.pourquoi) } else { '' })
                            actions = @(if ($d.Contains('actions')) { & $d.actions }) } })   # (lot 277) les boutons d'une tâche (certificat UniFi à accepter)
                $bilanT = Get-BilanTaches -Hote $etatTaches.hote -Dhcp (Get-TachesDhcp -Baux $bauxDhcp -FraicheurMinutes $fraicheurDhcp) -Phare (Get-TachesPhare -Definitions $defsEval -Registre $registreTaches -DemarreLe $etatTaches.demarreLe)
                Add-CadencesBilan -Bilan $bilanT -Demandees $cadDem -Defauts $cadDefaut   # (ADRIA, 09/12) ce qui est réglable, et comment
                $Partage.Taches = ConvertTo-Json -InputObject $bilanT -Depth 8 -Compress
                $Partage.TachesCompte = $bilanT.compte
                if ($etatTaches.aSauver -and ((Get-Date) - $etatTaches.sauveA).TotalSeconds -ge 60) { $etatTaches.aSauver = $false; $etatTaches.sauveA = Get-Date; Save-RegistreTaches -Chemin $cheminTachesPhare -Registre $registreTaches }
            } catch { $Partage.Erreur = "Tâches planifiées : $($_.Exception.Message)" }
            $Partage.Battement = Get-Date
            # --- surveillance continue : le ping des machines surveillées, toutes les
            # 30 s, part ICI, en fin de tour : la collecte se tait pendant qu'il vole
            # (« LA MESURE AU CALME », plus haut). Ses résultats sont repris au tour
            # suivant, à l'étape « surveillance ».
            try {
                # (lot 288) ni pendant le ping du parc : il rend en quelques secondes (25 s au plus), la surveillance part après
                if (-not $Partage.Arret -and -not $pingEnVol -and -not $pingAIntegrer -and -not $parcEnVol -and ((Get-Date) - $dernierMonitor).TotalSeconds -ge [int]$sSurv.cadenceSec) {
                    $dernierMonitor = Get-Date
                    # FENÊTRE GLISSANTE, et non « les N premiers ».
                    #
                    # `Select-Object -First maxHotes` prenait toujours les mêmes, dans
                    # l'ordre d'insertion du magasin : au-delà du plafond, les machines
                    # suivantes n'étaient JAMAIS pinguées — un angle mort silencieux,
                    # d'autant plus large que le parc supervisé grandit. On parcourt
                    # donc l'ensemble par tranches successives : avec 700 machines
                    # surveillées et un plafond de 400, tout le monde est vu en deux
                    # cycles, soit une minute.
                    # un appareil UniFi tient son état du contrôleur, pas du ping : il est
                    # souvent dans un réseau d'administration que le serveur ne joint pas.
                    # (10/11) Mais une fois DÉCONNECTÉ du contrôleur, on essaie son adresse :
                    # si elle répond, c'est le contact avec le contrôleur qui est perdu, pas
                    # l'appareil (« reponduLe », lu à la lecture suivante du contrôleur).
                    $surveillees = @($hotes.Values | Where-Object { $_.surveille -and [string]$_.etatSource -ne 'demo' -and ([string]$_.etatSource -ne 'unifi' -or [string]$_.etat -eq 'injoignable' -or (Test-FenetreChoisie $_)) })   # (lot 197) le parc de démonstration n'est jamais pingué
                    # (lot 80, 16/11 : « ok pour repinger les routeurs retirés de la surveillance ») Un routeur retiré
                    # à la main (lien « coupé normal ») n'était vu qu'aux relevés réseau : son état se périmait
                    # des heures, et deux adresses du MÊME routeur disaient « ok » et « injoignable » (Ploujean,
                    # 10.10.40.150 et .156.150, alors que le routeur était tombé). On les ping donc toutes les
                    # cinq minutes avec les autres, sans rien changer à l'alerte : les alertes ne sont bâties
                    # que pour les machines surveillées (Get-AlertesMachine), et « liaisons des sites » ne
                    # compte que les routeurs surveillés.
                    if (((Get-Date) - $dernierRoutLibres).TotalSeconds -ge 300) {
                        $dernierRoutLibres = Get-Date
                        $surveillees = @($surveillees) + @($hotes.Values | Where-Object { -not $_.surveille -and -not $_.local -and [string]$_.type -eq 'Routeur' -and [string]$_.etatSource -notin @('unifi', 'demo') })
                    }
                    $plafond = [int]$sSurv.maxHotes
                    if ($surveillees.Count -le $plafond) {
                        $aVerifier = $surveillees
                        $curseurMonitor = 0
                    }
                    else {
                        if ($curseurMonitor -ge $surveillees.Count) { $curseurMonitor = 0 }
                        $aVerifier = @($surveillees[$curseurMonitor..([math]::Min($curseurMonitor + $plafond, $surveillees.Count) - 1)])
                        $curseurMonitor += $plafond
                        if ($curseurMonitor -ge $surveillees.Count) { $curseurMonitor = 0 }
                    }
                    if ($aVerifier.Count) {
                        $ipsP = [string[]]@($aVerifier | ForEach-Object { [string]$_.ip })
                        if ($pingParTravail) {
                            # ce que le repli TCP lit de chaque machine, copié : la tâche
                            # ne touche jamais aux enregistrements vivants
                            $recsP = @(foreach ($rP in $aVerifier) { @{ ip = [string]$rP.ip; nom = [string]$rP.nom; type = [string]$rP.type; services = @($rP.services); portsFantomes = @($rP.portsFantomes) } })
                            $psP = & $nouveauTravail $travailPing
                            $null = $psP.AddArgument($ipsP).AddArgument([int]$sSurv.delaiPingMs).AddArgument([int]$sSurv.delaiConfirmationMs).AddArgument($recsP).AddArgument(@($zonesServeurs)).AddArgument($script:REQUETE_NBSTAT).AddArgument(@($script:PORTS_FANTOMES_SITES))
                            $pingEnVol = @{ ps = $psP; async = $psP.BeginInvoke(); ips = $ipsP; debut = Get-Date; echeance = (Get-Date).AddSeconds(90); derange = $false }
                            & $tacheDebut 'surveillance'   # (lot 178)
                        }
                        else {
                            # repli : le ping direct — la collecte l'attend, comme avant le 06/11
                            & $tacheDebut 'surveillance'   # (lot 178)
                            $pingsD = Test-PingConfirme -Hotes $ipsP -DelaiMs ([int]$sSurv.delaiPingMs) -DelaiConfirmationMs ([int]$sSurv.delaiConfirmationMs)
                            & $tacheFin 'surveillance' '' "$(@($ipsP).Count) machine$(if (@($ipsP).Count -gt 1) { 's' }) (ping direct)"
                            $presentsD = @{}
                            $sansPingD = @($aVerifier | Where-Object { -not ($pingsD[[string]$_.ip] -ge 0) })
                            if ($sansPingD.Count) { try { $presentsD = Find-PresentsSansPing -Recs $sansPingD -EstDistant $horsZone } catch {} }
                            $pingAIntegrer = @{ ips = $ipsP; pings = $pingsD; presents = $presentsD; derange = $false }
                        }
                    }
                }
            } catch { $Partage.Erreur = "Lancement du ping de surveillance : $($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)" }
            # (lot 288) LE PING DU PARC, entre deux salves de surveillance : seulement si aucune ne vole ni n'attend d'être
            # reprise, et s'il reste au moins 12 s avant la prochaine. Une moitié du parc par passage (parité du dernier
            # octet) : chaque machine est pinguée toutes les minutes environ, soit cinq échantillons par fenêtre de 5 min.
            try {
                if (-not $Demo -and -not $Partage.Arret -and -not $parcEnVol -and -not $pingEnVol -and -not $pingAIntegrer -and
                    ((Get-Date) - $dernierParc).TotalSeconds -ge 30 -and ([int]$sSurv.cadenceSec - ((Get-Date) - $dernierMonitor).TotalSeconds) -ge 12) {
                    $dernierParc = Get-Date
                    $moitieParc = 1 - $moitieParc
                    # ce que la surveillance ne pingue pas : machines non surveillées, appareils UniFi (leur état vient du
                    # contrôleur) ; pas celles qui bloquent le ping (elles ne répondent qu'en TCP), ni le serveur lui-même
                    $ipsParc = [string[]]@(foreach ($rPa in $hotes.Values) {
                            $ipR = [string]$rPa.ip
                            if ($rPa.local -or $rPa.pingBloque -or [string]$rPa.etatSource -eq 'demo') { continue }
                            if ($rPa.surveille -and [string]$rPa.etatSource -ne 'unifi') { continue }
                            if ($ipR -notmatch '^\d{1,3}\.\d{1,3}\.\d{1,3}\.(\d{1,3})$' -or ([int]$Matches[1] % 2) -ne $moitieParc) { continue }
                            $ipR
                        })
                    if ($ipsParc.Count) {
                        $psPa = & $nouveauTravail $travailParc
                        $null = $psPa.AddArgument($ipsParc).AddArgument(800)
                        $parcEnVol = @{ ps = $psPa; async = $psPa.BeginInvoke(); ips = $ipsParc; debut = Get-Date; echeance = (Get-Date).AddSeconds(25) }
                        & $tacheDebut 'parc'
                    }
                }
            } catch { $Partage.Erreur = "Lancement du ping du parc : $($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)" }
            # cadence accélérée pendant un relevé pour le faire progresser vite
            # (lot 186) un pas de relevé en vol dans son ouvrier : la boucle se repose, et se réveille quand il rend
            $pauseMs = if ($scan -and $scan.enCours -and -not $ouvrierReleve.async) { 300 } else { $Intervalle * 1000 }
            $fin = (Get-Date).AddMilliseconds($pauseMs)
            # On interrompt l'attente dès qu'une commande arrive. Sans cela, un
            # acquittement, un renommage ou une mise en pause patientait jusqu'au
            # tour suivant — jusqu'à dix secondes pendant lesquelles l'interface
            # semblait ne rien faire, puis se contredisait en se resynchronisant.
            # Un trap arrivé réveille aussi la boucle : un onduleur passé sur
            # batterie n'attend pas dix secondes.
            # (10/11) Tant que le ping de surveillance vole, la boucle reste au repos
            # même si la pause est écoulée — un relevé en cours attend la fin de la
            # salve, comme avant le 06/11 — et dès qu'il a rendu, le tour suivant
            # reprend ses résultats.
            while (-not $Partage.Arret -and $Partage.Commandes.Count -eq 0 -and -not ($ecouteTraps -and $ecouteTraps.Available -gt 0) -and -not $pingAIntegrer) {
                # (lot 148) un essai des notifications qui vient d'aboutir : son résultat, sans attendre la fin de la pause
                if ($notifEssaiEtat.enCours -and @($envoisEnVol | Where-Object { $_.essai -and $_.async.IsCompleted }).Count) { break }
                if ($teamsEssaiEtat.enCours -and @($notifEnVol | Where-Object { $_.essaiTeams -and $_.async.IsCompleted }).Count) { break }   # (lot 149)
                # (lot 209, « pourquoi j'ai des trous sur les graphes ») TANT QUE LA SALVE VOLE, on l'attend : le lot 186
                # réveillait la boucle dès qu'un pas de relevé rendait, même en plein vol — la salve était « dérangée »,
                # ses temps de réponse écartés, et pendant les 32 à 38 min d'un tour de relevé (toutes les 2 h) AUCUNE
                # n'était gardée : plus un point de latence sur les 184 machines suivies (mesuré le 03/12 : trous de
                # 02:24 à 02:57, 04:24 à 04:57… sur toutes). Un pas de relevé attend la fin de la salve (quelques s).
                if ($pingEnVol) { if ($pingEnVol.async.IsCompleted -or (Get-Date) -gt $pingEnVol.echeance) { break } }
                else {
                    # (lot 186) un ouvrier a rendu (un pas de relevé, la lecture du contrôleur) : on l'intègre tout de suite
                    if ($ouvrierReleve.async -and $ouvrierReleve.async.IsCompleted) { break }
                    if ($ouvrierUnifi -and $ouvrierUnifi.async -and $ouvrierUnifi.async.IsCompleted) { break }
                    # (lot 288) le ping du parc a rendu alors que la surveillance est due : elle ne l'attend pas une pause de plus
                    if ($parcEnVol -and ($parcEnVol.async.IsCompleted -or (Get-Date) -gt $parcEnVol.echeance) -and ((Get-Date) - $dernierMonitor).TotalSeconds -ge [int]$sSurv.cadenceSec) { break }
                    if ((Get-Date) -ge $fin) { break }
                }
                Start-Sleep -Milliseconds 60
            }
        }
    } catch {
        $Partage.Erreur = "Collecte arrêtée : $($_.Exception.Message)"
    }
}
$job = Start-ThreadJob -ScriptBlock $collecte -ArgumentList $Partage, $Racine, $Config, $Demo.IsPresent, $intervalle

# Le fil HTTP sert /api/historique : il lui faut donc AUSSI ces fonctions. Le
# dot-source du collecteur vit dans son propre espace d'exécution et ne lui
# profite pas. Lecture seule de fichiers : aucun conflit avec l'écrivain.
. (Join-Path $Racine 'moteur\Historique.ps1')
# connexion par l'annuaire (LDAPS)
. (Join-Path $Racine 'moteur\Annuaire.ps1')
. (Join-Path $Racine 'moteur\Auth.ps1')
. (Join-Path $Racine 'moteur\Notifications.ps1')   # (lot 148) les règles des notifications, pour /api/notifications
# (lot 117) la réception des baux DHCP (validation, écriture dans donnees/dhcp/)
. (Join-Path $Racine 'moteur\Dhcp.ps1')
# (ADRIA, modification locale) la réception des tâches planifiées des serveurs (écriture dans donnees/taches-serveurs/)
. (Join-Path $Racine 'moteur\TachesServeurs.ps1')
# (ADRIA, 23/12) l'état des PC envoyé par eux-mêmes (donnees/etat-postes/)
. (Join-Path $Racine 'moteur\EtatPostes.ps1')
# (ADRIA, 16/12) les impressions par personne envoyées par le serveur d'impression (donnees/impressions/)
. (Join-Path $Racine 'moteur\Impressions.ps1')
# historique des incidents et disponibilité, relus dans le journal (lecture seule)
. (Join-Path $Racine 'moteur\Incidents.ps1')
$cheminJournalHttp = Join-Path (Join-Path $Racine $NomDonnees) 'journal.jsonl'
$cheminAlertesHttp = Join-Path (Join-Path $Racine $NomDonnees) 'alertes.json'
# (lot 186) le calcul de /api/incidents (inchangé), et L'OUVRIER WEB qui le fait hors du fil web : un espace d'exécution
# permanent (Incidents.ps1 chargé une fois, son cache gardé d'un appel à l'autre), une file de requêtes, la réponse écrite
# par lui. Relancé s'il s'arrête (trois fois au plus), sinon la route calcule elle-même, comme avant.
$calculIncidents = {
                $j = '{"incidents":[],"erreur":"historique des incidents illisible"}'
                try {
                    $q = $ctx.Request.QueryString
                    $jq = 30; [void][int]::TryParse([string]$q['jours'], [ref]$jq)
                    # ?resume=liste&heures=N : les incidents ouverts ou refermés depuis N
                    # heures (le point du matin de la télé), sur les jours qu'il faut
                    $hL = 14
                    if ([string]$q['resume'] -eq 'liste') { [void][int]::TryParse([string]$q['heures'], [ref]$hL); $hL = [math]::Max(1, [math]::Min(72, $hL)); $jq = [int][math]::Ceiling($hL / 24) }
                    $rap = Get-RapportIncidents -CheminJournal $cheminJournalHttp -CheminAlertes $cheminAlertesHttp `
                        -MachinesJson ([string]$Partage.Machines) -MachinesVersion ([long]$Partage.MachinesVersion) -Jours $jq `
                        -Site ([string]$q['site']) -Ip ([string]$q['ip']) -Type ([string]$q['type']) -Texte ([string]$q['texte'])
                    # ?resume=1 : les seuls chiffres, pour le bandeau de l'accueil (le
                    # calcul est le même et mis en cache, seul l'envoi s'allège)
                    if ([string]$q['resume'] -eq '1') {
                        # et la disponibilité de la LIAISON de chaque site (son routeur),
                        # pour la carte « Sites et liaisons » de l'accueil
                        $lsR = @(@($rap.sites) | Where-Object { $_ -and $_.liaison })
                        $moyR = if ($lsR.Count) { [math]::Round((($lsR | ForEach-Object { [double]$_.liaison.disponibilite }) | Measure-Object -Average).Average, 3) } else { $null }
                        # (12/11) La TENDANCE, pour la vue d'ensemble : les incidents ouverts
                        # chaque jour de la fenêtre (le dernier = aujourd'hui), et ce qui
                        # s'est ouvert et refermé depuis 24 heures.
                        $invR = [Globalization.CultureInfo]::InvariantCulture; $styR = [Globalization.DateTimeStyles]::None
                        $aujR = (Get-Date).Date; $il24R = (Get-Date).AddHours(-24); $nJR = [int]$rap.jours
                        $ouvJR = [int[]]::new($nJR); $criJR = [int[]]::new($nJR); $ouvHR = 0; $refHR = 0; $encHR = 0
                        foreach ($iR in @($rap.incidents)) {
                            $dR = [datetime]::MinValue
                            if (-not [datetime]::TryParse([string]$iR.debut, $invR, $styR, [ref]$dR)) { continue }
                            $ageR = [int][math]::Floor(($aujR - $dR.Date).TotalDays)
                            if ($ageR -ge 0 -and $ageR -lt $nJR) { $ouvJR[$nJR - 1 - $ageR]++; if ([string]$iR.gravite -eq 'critique') { $criJR[$nJR - 1 - $ageR]++ } }
                            if ($dR -ge $il24R) { $ouvHR++; if ($iR.enCours) { $encHR++ } }
                            $fR = [datetime]::MinValue
                            if ($iR.fin -and [datetime]::TryParse([string]$iR.fin, $invR, $styR, [ref]$fR) -and $fR -ge $il24R) { $refHR++ }
                        }
                        $parJourR = @(for ($kR = 0; $kR -lt $nJR; $kR++) { [ordered]@{ jour = $aujR.AddDays($kR - $nJR + 1).ToString('yyyy-MM-dd'); ouverts = $ouvJR[$kR]; critiques = $criJR[$kR] } })
                        $rap = [ordered]@{
                            jours = $rap.jours; chiffres = $rap.chiffres; seuils = $rap.seuils; observeDepuis = $rap.observeDepuis
                            parJour = $parJourR; depuisHier = [ordered]@{ ouverts = $ouvHR; refermes = $refHR; encore = $encHR }
                            liaisons = [ordered]@{
                                disponibilite = $moyR
                                sites = @($lsR | ForEach-Object { [ordered]@{ cle = [string]$_.cle; nom = [string]$_.nom; disponibilite = [double]$_.liaison.disponibilite; coupures = [int]$_.liaison.coupures } })
                            }
                        }
                    }
                    elseif ([string]$q['resume'] -eq 'liste') {
                        $borne = (Get-Date).AddHours(-$hL)
                        $liste = @(@($rap.incidents) | Where-Object {
                                $d0 = [datetime]::MinValue; $d1 = [datetime]::MinValue
                                $_.enCours -or ([datetime]::TryParse([string]$_.debut, [ref]$d0) -and $d0 -ge $borne) -or ($_.fin -and [datetime]::TryParse([string]$_.fin, [ref]$d1) -and $d1 -ge $borne)
                            } | Select-Object -First 60 | ForEach-Object {
                                # (lot 284) et le type : la frise des coupures de la télé (injoignable, service arrêté, conteneur…)
                                [ordered]@{ nom = [string]$_.nom; ip = [string]$_.ip; site = [string]$_.site; raison = [string]$_.raison; gravite = [string]$_.gravite
                                    type = [string]$_.type; debut = [string]$_.debut; fin = $_.fin; dureeSec = $_.dureeSec; enCours = [bool]$_.enCours; acquittePar = $_.acquittePar }
                            })
                        $rap = [ordered]@{ heures = $hL; depuis = $borne.ToString('o'); incidents = $liste }
                    }
                    $j = $rap | ConvertTo-Json -Depth 8 -Compress
                } catch {}
}
$script:BoucleOuvrierWeb = @"
param(`$File, `$Racine, `$Partage, `$CheminJournal, `$CheminAlertes, `$Calcul)
Set-StrictMode -Off
. (Join-Path `$Racine 'moteur\Incidents.ps1')
`$calculIncidents = [scriptblock]::Create(`$Calcul)
`$cheminJournalHttp = `$CheminJournal; `$cheminAlertesHttp = `$CheminAlertes
foreach (`$t in `$File.GetConsumingEnumerable()) {
    `$ctx = `$t.ctx
    `$j = '{"incidents":[],"erreur":"historique des incidents illisible"}'
    try { . `$calculIncidents } catch {}
    try {
        `$b = [Text.Encoding]::UTF8.GetBytes([string]`$j); `$rep = `$ctx.Response
        `$rep.StatusCode = 200; `$rep.ContentType = 'application/json; charset=utf-8'; `$rep.Headers['Cache-Control'] = 'no-store'; `$rep.ContentLength64 = `$b.Length
        try { `$rep.OutputStream.Write(`$b, 0, `$b.Length) } catch {} finally { `$rep.OutputStream.Close() }
    } catch {}
}
"@
$nouvelOuvrierWeb = {
    $fileW = [System.Collections.Concurrent.BlockingCollection[object]]::new()
    $rsW = [runspacefactory]::CreateRunspace(); $rsW.Open()
    $psW = [powershell]::Create(); $psW.Runspace = $rsW
    $null = $psW.AddScript($script:BoucleOuvrierWeb, $false).AddArgument($fileW).AddArgument($Racine).AddArgument($Partage).AddArgument($cheminJournalHttp).AddArgument($cheminAlertesHttp).AddArgument($calculIncidents.ToString())
    @{ file = $fileW; ps = $psW; rs = $rsW; async = $psW.BeginInvoke() }
}
$ouvrierWeb = $null; $ouvrierWebRelances = 0
try { $ouvrierWeb = & $nouvelOuvrierWeb } catch { $ouvrierWeb = $null }
# fond de carte zoomable de la carte du réseau : tuiles du Plan IGN, relayées et gardées
. (Join-Path $Racine 'moteur\Tuiles.ps1')
$dossierTuiles = Join-Path (Join-Path $Racine $NomDonnees) 'tuiles'
$sAuth =if (($Config.PSObject.Properties.Name -contains 'auth') -and $Config.auth) { $Config.auth } else { $null }
$sAnnHttp = if (($Config.PSObject.Properties.Name -contains 'annuaire') -and $Config.annuaire) { $Config.annuaire } else { $null }
$authActive = [bool]((Get-ValeurConfig $sAuth 'actif' $false) -and @(Get-ValeurConfig $sAnnHttp 'serveurs' @() | Where-Object { $_ }).Count)
$lectureProtegee = [bool]($authActive -and (Get-ValeurConfig $sAuth 'lectureProtegee' $false))
$dureeSessionH = [int](Get-ValeurConfig $sAuth 'dureeHeures' 10)
# mandataires de confiance (nginx en HTTPS devant Phare) et adresses en LECTURE
# LIBRE : la télé du mur voit Phare sans se connecter, sans pouvoir agir (02/11)
$mandataires = @(Get-ValeurConfig $sAuth 'mandataires' @() | ForEach-Object { [string]$_ } | Where-Object { $_ })
$lectureLibreConfig = @(Get-ValeurConfig $sAuth 'lectureLibre' @() | ForEach-Object { [string]$_ } | Where-Object { $_ })
# (lot 171) + les télés réglées depuis la page (Réglages › Télé, ou l'assistant) : donnees/tele.json, relu à chaud
$cheminTele = Join-Path (Join-Path $Racine $NomDonnees) 'tele.json'
$demandesTele = [ordered]@{}   # ip -> dernière demande d'une télé tombée sur l'écran de connexion (24 h, 10 au plus)
$appliquerTele = {
    $script:lectureLibre = @(@($lectureLibreConfig) + @(Read-AdressesTele $cheminTele) | Select-Object -Unique)
    # (les adresses seules — « 10.10.108.55 » ou « 10.10.108.55/32 », comme
    # l'écrit phare-connexion.sh —, pas les plages : celles qu'on attend au mur)
    $Partage.TeleRonds = [string[]]@(Read-RondsTele $cheminTele)
    $Partage.TelePaysage = Read-PaysageTele $cheminTele
    $Partage.TeleAdresses = @(if ($lectureProtegee) { $script:lectureLibre | ForEach-Object { if ($_ -match '^(\d{1,3}(?:\.\d{1,3}){3})(?:/32)?$') { $Matches[1] } } })
}
$lectureLibre = @()
& $appliquerTele
# HTTPS SEULEMENT : ce qui n'arrive ni par le mandataire HTTPS (nginx) ni par la
# boucle locale (sonde de santé du conteneur) est renvoyé vers `adresseHttps` —
# sinon un ancien favori en http://…:8777 ferait passer les mots de passe en clair
$httpsSeulement = [bool](Get-ValeurConfig $sAuth 'httpsSeulement' $false)
$adresseHttps = [string](Get-ValeurConfig $sAuth 'adresseHttps' '')
# (lot 117) la réception des baux DHCP : un jeton (32 caractères au moins) et les adresses des serveurs DHCP permis ;
# sans eux, POST /api/dhcp répond « désactivé »
$sDhcpHttp = if (($Config.PSObject.Properties.Name -contains 'dhcp') -and $Config.dhcp) { $Config.dhcp } else { $null }
$dhcpJeton = [string](Get-ValeurConfig $sDhcpHttp 'jeton' '')
$dhcpSources = @(Get-ValeurConfig $sDhcpHttp 'sources' @() | ForEach-Object { [string]$_ } | Where-Object { $_ })
$dhcpActif = [bool]((Get-ValeurConfig $sDhcpHttp 'actif' $false) -and $dhcpJeton.Length -ge 32 -and $dhcpSources.Count)
$dossierDhcp = Join-Path (Join-Path $Racine $NomDonnees) 'dhcp'
# (ADRIA, modification locale) la réception des tâches planifiées des serveurs Windows (TachesServeurs.ps1) : même modèle
# que les baux DHCP — un jeton (32 caractères au moins) et les adresses permises ; config.json, section « tachesServeurs »
$sTachesSrv = if (($Config.PSObject.Properties.Name -contains 'tachesServeurs') -and $Config.tachesServeurs) { $Config.tachesServeurs } else { $null }
$tachesSrvJeton = [string](Get-ValeurConfig $sTachesSrv 'jeton' '')
$tachesSrvSources = @(Get-ValeurConfig $sTachesSrv 'sources' @() | ForEach-Object { [string]$_ } | Where-Object { $_ })
$tachesSrvActif = [bool]((Get-ValeurConfig $sTachesSrv 'actif' $false) -and $tachesSrvJeton.Length -ge 32 -and $tachesSrvSources.Count)
$dossierTachesSrv = Join-Path (Join-Path $Racine $NomDonnees) 'taches-serveurs'
# (ADRIA, 23/12) la réception de l'état des PC (EtatPostes.ps1) : les réseaux des PC, sans jeton (dit dans EtatPostes.ps1)
$sEtatPc = if (($Config.PSObject.Properties.Name -contains 'etatPostes') -and $Config.etatPostes) { $Config.etatPostes } else { $null }
$etatPcSources = @(Get-ValeurConfig $sEtatPc 'sources' @() | ForEach-Object { [string]$_ } | Where-Object { $_ })
$etatPcActif = [bool]((Get-ValeurConfig $sEtatPc 'actif' $false) -and $etatPcSources.Count)
$dossierEtatPc = Join-Path (Join-Path $Racine $NomDonnees) 'etat-postes'
# (ADRIA, 16/12) les impressions par personne (Impressions.ps1) : même jeton et mêmes adresses que les tâches planifiées
$dossierImpressions = Join-Path (Join-Path $Racine $NomDonnees) 'impressions'
# sessions gardées sur disque (clé = empreinte du jeton) : un redémarrage de
# Phare — ou son garde-fou mémoire — ne déconnecte personne
$cheminSessions = Join-Path (Join-Path $Racine $NomDonnees) 'sessions.json'
$sessions = [hashtable]::Synchronized((Read-SessionsPhare -Chemin $cheminSessions))
$sessionsEcrites = Get-Date
# (lot 140) les préférences de chaque compte — les graphes choisis sur les fiches —, gardées sur disque
$cheminPrefs = Join-Path (Join-Path $Racine $NomDonnees) 'preferences.json'
$prefsComptes = Read-PreferencesComptes -Chemin $cheminPrefs
# (lot 205) la disposition de la vue « Branchements » de chaque bâtiment (Disposition.ps1) : commune à tous
. (Join-Path $Racine 'moteur\Disposition.ps1')
$cheminDisposition = Join-Path (Join-Path $Racine $NomDonnees) 'disposition-branchements.json'
# (ADRIA, modification locale) les versions précédentes de chaque disposition (Disposition.ps1, Add-VersionDisposition)
$dossierVersionsDispo = Join-Path (Join-Path $Racine $NomDonnees) 'disposition-versions'
$dispositionBr = Read-DispositionBranchements -Chemin $cheminDisposition
# (lot 251) la vue « Hyperviseurs » des datacenters (Hyperviseurs.ps1) : un instantané du vCenter, relu à chaque demande
. (Join-Path $Racine 'moteur\Hyperviseurs.ps1')
$cheminHyperviseurs = Join-Path (Join-Path $Racine $NomDonnees) 'hyperviseurs.json'
# (lot 148) les notifications au choix (Notifications.ps1) : lues ici, passées à la collecte par $Partage.ReglesNotif
$cheminNotif = Join-Path (Join-Path $Racine $NomDonnees) 'notifications.json'
$rn0 = Read-ReglesNotif -Chemin $cheminNotif
$Partage.ReglesNotif = $(if ($rn0) { $rn0 | ConvertTo-Json -Depth 6 -Compress } else { '' })
# (lot 149) le canal (relais SMTP, webhook Teams, résumé du matin), réglé depuis la page : donnees/canal.json, sinon
# config.json. Le collecteur le relit à chaud ($Partage.Canal, avec ses secrets : jamais servi tel quel).
$cheminCanal = Join-Path (Join-Path $Racine $NomDonnees) 'canal.json'
$canalCourant = Read-Canal -Chemin $cheminCanal -Config $Config
$Partage.Canal = $canalCourant | ConvertTo-Json -Depth 6 -Compress
# (lot 155) les accès aux équipements (communautés SNMP, mots de passe NSClient++, port de l'agent), réglés depuis la
# page : donnees/acces.json, sinon config.json. Le collecteur les relit à chaud ($Partage.Acces : jamais servi tel quel).
. (Join-Path $Racine 'moteur\Acces.ps1')
$cheminAcces = Join-Path (Join-Path $Racine $NomDonnees) 'acces.json'
$accesCourant = Read-Acces -Chemin $cheminAcces -Config $Config
$Partage.Acces = $accesCourant | ConvertTo-Json -Depth 6 -Compress
# (lot 151) la conservation (journal, courbes, cache de la carte), réglée depuis la page : donnees/conservation.json,
# sinon la section retention de config.json ; relue à chaud par le collecteur
. (Join-Path $Racine 'moteur\Stockage.ps1')
$cheminConservation = Join-Path (Join-Path $Racine $NomDonnees) 'conservation.json'
$conservationCourante = Read-Conservation -Chemin $cheminConservation -Config $Config
$Partage.Conservation = $conservationCourante | ConvertTo-Json -Depth 4 -Compress
$cheminCadences = Join-Path (Join-Path $Racine $NomDonnees) 'cadences.json'   # (ADRIA, 09/12) les fréquences des tâches
$echecsConnexion = @{}
if ((Get-ValeurConfig $sAuth 'actif' $false) -and -not $authActive) {
    Write-Host "  Connexion par l'annuaire demandée mais la section « annuaire » n'a aucun serveur : désactivée." -ForegroundColor Yellow
}
# dépose une ligne dans le journal de la collecte (qui seule l'écrit)
function Add-JournalHttp {
    param([string]$Libelle, [string]$Categorie = 'Connexion', [string]$Vers = 'info')
    $Partage.Commandes.Enqueue((@{ type = 'journal'; jeton = $Partage.JetonInterne; libelle = $Libelle; categorie = $Categorie; vers = $Vers } | ConvertTo-Json -Compress))
}
# Les machines d'UN site, pour le plan que montre la télé (qui ne lit pas
# l'inventaire entier) : extraites de l'inventaire publié par System.Text.Json,
# sans le reconvertir en objets PowerShell (2 Mo), et gardées tant qu'il ne
# change pas. Mesuré sous pwsh 7.4 (02/11) : 25 à 90 ms pour 1 611 machines.
if (-not ('PhareJson' -as [type])) {
    Add-Type -TypeDefinition @'
using System.Text;
using System.Text.Json;
public static class PhareJson {
    public static string MachinesDuSite(string json, string cidr) {
        if (string.IsNullOrEmpty(json) || string.IsNullOrEmpty(cidr)) return "[]";
        var sb = new StringBuilder("[");
        using (var doc = JsonDocument.Parse(json)) {
            if (doc.RootElement.ValueKind != JsonValueKind.Array) return "[]";
            bool premier = true;
            foreach (var el in doc.RootElement.EnumerateArray()) {
                if (el.ValueKind != JsonValueKind.Object) continue;
                string site = null; JsonElement p;
                if (el.TryGetProperty("siteCidr", out p) && p.ValueKind == JsonValueKind.String) site = p.GetString();
                if (string.IsNullOrEmpty(site) && el.TryGetProperty("cidr", out p) && p.ValueKind == JsonValueKind.String) site = p.GetString();
                if (site != cidr) continue;
                if (!premier) sb.Append(',');
                sb.Append(el.GetRawText()); premier = false;
            }
        }
        return sb.Append(']').ToString();
    }
}
'@
}
$cachePlans = @{}

# ----------------------------------------------------------- serveur HTTP
# Adresse d'écoute : localhost par défaut (poste de travail). Pour servir l'intranet
# ou tourner en conteneur, mettre "ecoute": "http://+:8777/" dans config.json
# (sous Windows, http://+: exige une réservation : netsh http add urlacl ...).
$prefixe = if ($Ecoute) { $Ecoute }
elseif (($Config.PSObject.Properties.Name -contains 'ecoute') -and $Config.ecoute) { [string]$Config.ecoute }
else { "http://localhost:$Port/" }
$ecouteur = [System.Net.HttpListener]::new()
$ecouteur.Prefixes.Add($prefixe)
try { $ecouteur.Start() }
catch {
    # Le cas de loin le plus fréquent : Phare tourne déjà. Le message brut de .NET
    # (« conflicts with an existing registration ») n'aide personne — on va donc
    # voir qui occupe le port et on dit quoi faire.
    $msg = $_.Exception.Message
    $dejaPris = ($msg -match '(?i)conflicts with an existing registration|already in use|est déjà utilisée')
    $adresse = $prefixe -replace '\+|\*', 'localhost'
    $portEnJeu = if ($prefixe -match ':(\d+)/') { [int]$Matches[1] } else { [int]$Port }
    Write-Host ''
    if ($dejaPris) {
        # SEULE la réponse HTTP sur CE préfixe fait foi. Qu'un Phare tourne
        # ailleurs, sur un autre port, ne dit rien de celui-ci : s'y fier
        # ferait proposer d'arrêter une instance saine sans rapport.
        $cestPhare = $false
        try {
            $s = Invoke-RestMethod ($adresse + 'api/sante') -TimeoutSec 3
            $cestPhare = ($null -ne $s -and @($s.PSObject.Properties.Name) -contains 'collecte')
        } catch {}

        if ($cestPhare) {
            Write-Host "Phare tourne déjà sur $prefixe." -ForegroundColor Yellow
            Write-Host ''
            Write-Host "  Ouvrez simplement  $adresse" -ForegroundColor Cyan
            # On ne nomme un PID que s'il n'y a aucune ambiguïté possible.
            $phare = @()
            try {
                $phare = @(Get-CimInstance Win32_Process -Filter "Name='pwsh.exe'" -ErrorAction Stop |
                    Where-Object { $_.CommandLine -like '*Phare.ps1*' -and $_.ProcessId -ne $PID })
            } catch {}
            Write-Host ''
            if ($phare.Count -eq 1) {
                Write-Host "  Pour l'arrêter et repartir de zéro :" -ForegroundColor Gray
                Write-Host "      Stop-Process -Id $($phare[0].ProcessId) -Force" -ForegroundColor Gray
            }
            elseif ($phare.Count -gt 1) {
                Write-Host "  $($phare.Count) instances de Phare tournent — repérez la bonne avant d'arrêter :" -ForegroundColor Gray
                foreach ($p in $phare) { Write-Host "      PID $($p.ProcessId) : $($p.CommandLine)" -ForegroundColor Gray }
            }
            else {
                Write-Host "  Pour l'arrêter : fermez sa fenêtre, ou" -ForegroundColor Gray
                Write-Host "      Get-CimInstance Win32_Process -Filter `"Name='pwsh.exe'`" | Where-Object CommandLine -like '*Phare.ps1*'" -ForegroundColor Gray
            }
        }
        else {
            Write-Host "Le port $portEnJeu est déjà pris, et ce n'est pas Phare qui répond." -ForegroundColor Yellow
            Write-Host ''
            Write-Host "  Lancez Phare sur un autre port :" -ForegroundColor Gray
            Write-Host "      pwsh -File `"$PSCommandPath`" -Port 8778" -ForegroundColor Gray
            Write-Host "  Pour savoir qui occupe celui-ci :" -ForegroundColor Gray
            Write-Host "      Get-NetTCPConnection -LocalPort $portEnJeu -State Listen" -ForegroundColor Gray
        }
    }
    else {
        Write-Host "Impossible d'écouter sur $prefixe : $msg" -ForegroundColor Red
        if ($prefixe -match '\+|\*') {
            Write-Host ''
            Write-Host "  Une adresse en « + » ou « * » exige une réservation (invite administrateur) :" -ForegroundColor Gray
            Write-Host "      netsh http add urlacl url=$prefixe user=$env:USERDOMAIN\$env:USERNAME" -ForegroundColor Gray
        }
    }
    Write-Host ''
    $Partage.Arret = $true
    return
}

$typesMime = @{
    '.html' = 'text/html; charset=utf-8'; '.css' = 'text/css; charset=utf-8'
    '.js' = 'text/javascript; charset=utf-8'; '.svg' = 'image/svg+xml'
    '.json' = 'application/json; charset=utf-8'; '.ico' = 'image/x-icon'; '.png' = 'image/png'; '.webp' = 'image/webp'
    '.woff2' = 'font/woff2'; '.txt' = 'text/plain; charset=utf-8'
}
$dossierWeb = Join-Path $Racine 'web'

# Inventaire en CSV, pour un audit, un rapprochement de parc ou un tableur.
# Deux détails décident si Excel l'ouvre proprement en France : le séparateur
# POINT-VIRGULE et une marque d'ordre des octets en tête, sans laquelle les
# accents sont illisibles.
# StrictMode est coupé ICI, dans la fonction : les enregistrements relus du JSON
# n'ont pas tous les mêmes propriétés, et lire une propriété absente lève —
# c'est ce qui vidait l'export, l'erreur étant avalée par le catch.
function Get-InventaireCsv {
    param([string]$Json)
    Set-StrictMode -Off
    $sep = ';'
    # mêmes libellés qu'à l'écran : le fichier est fait pour être lu par des gens
    $beau = @{
        'Equipement reseau' = 'Équipement réseau'; 'Controleur de domaine' = 'Contrôleur de domaine'
        'Base de donnees' = 'Base de données'; 'Telephone IP' = 'Téléphone IP'
        'Hote' = 'Hôte'; 'Hote (ports fermes)' = 'Hôte (ports fermés)'; 'Hote Linux / SSH' = 'Hôte Linux / SSH'
        'Machine Windows' = 'Machine Windows'; 'Serveur Windows' = 'Serveur Windows'; 'Poste Windows' = 'Poste Windows'
        'Serveur Linux' = 'Serveur Linux'; 'Pare-feu' = 'Pare-feu'; 'Interface de gestion' = 'Interface de gestion'
        'Automate GTC' = 'Automate GTC'; 'Affichage dynamique' = 'Affichage dynamique'; 'Appel malade' = 'Appel malade'
        'Camera' = 'Caméra'; 'Televiseur' = 'Téléviseur'; 'Serveur telephonie' = 'Serveur de téléphonie'; 'Terminal de paiement' = 'Terminal de paiement'; 'Equipement metier' = 'Équipement métier'; 'Passerelle LoRaWAN' = 'Passerelle LoRaWAN'
        'Alarme' = "Centrale d’alarme"
    }
    $roles = @{ 'maitre' = 'switch maître'; 'switch' = 'switch'; 'routeur' = 'routeur'; 'passerelle' = 'pare-feu' }
    $etats = @{ 'ok' = 'en ligne'; 'injoignable' = 'injoignable' }
    $lignes = [System.Collections.Generic.List[string]]::new()
    $lignes.Add((@('Adresse IP', 'Nom', 'Type', 'Site', 'Sous-reseau', 'Reseau', 'Role reseau',
                'Etat', 'Surveillee', 'Classee a la main', 'Latence ms', 'Systeme', 'Uptime jours',
                'Memoire %', 'Processeur %', 'Disque le plus plein %', 'Volume', 'Modele SNMP',
                'Ports actifs', 'Services ouverts', 'Premiere vue', 'Derniere vue') -join $sep))
    $echappe = {
        param($v)
        $t = if ($null -eq $v) { '' } else { [string]$v }
        $t = $t -replace '[\r\n]+', ' '
        # (lot 277) une cellule qui commence par = + - @ (ou une tabulation) est une FORMULE pour Excel — essai du 11/12 : une
        # machine nommée « =1+1 » s'affichait « 2 ». Les noms, descriptions SNMP et titres de pages viennent des appareils
        # eux-mêmes : une apostrophe en tête les garde en texte. Un simple nombre (« -1 ») reste un nombre.
        if ($t -match '^[=+\-@\t]' -and $t -notmatch '^[+-]?\d+([.,]\d+)?$') { $t = "'" + $t }
        if ($t -match '[";]') { '"' + ($t -replace '"', '""') + '"' } else { $t }
    }
    $machines = @()
    try { $machines = @($Json | ConvertFrom-Json) } catch { return $lignes }
    foreach ($r in $machines) {
        try {
            $mt = $r.metriques; $sn = $r.snmp
            $dispo = ($null -ne $mt -and $mt.disponible)
            $pireD = ''; $volD = ''
            if ($dispo -and $mt.disques) {
                foreach ($dq in @($mt.disques)) {
                    if ($null -eq $dq.pctLibre) { continue }
                    $u = 100 - [int]$dq.pctLibre
                    if ($pireD -eq '' -or $u -gt [int]$pireD) { $pireD = $u; $volD = [string]$dq.lettre }
                }
            }
            $upSec = if ($dispo -and $mt.uptimeSec) { [double]$mt.uptimeSec }
                     elseif ($null -ne $sn -and $sn.atteignable -and $sn.uptimeSec) { [double]$sn.uptimeSec } else { $null }
            $upJ = if ($null -ne $upSec) { [int][math]::Floor($upSec / 86400) } else { '' }
            $svc = if ($r.services) { (@($r.services | ForEach-Object { if ($_.nom) { $_.nom } else { $_.port } }) -join ' ') } else { '' }
            $champs = @(
                $r.ip, $r.nom,
                $(if ($r.type -and $beau.ContainsKey([string]$r.type)) { $beau[[string]$r.type] } else { $r.type }),
                $r.site, $r.cidr, $(if ($r.reseau) { $r.reseau } else { 'Filaire' }),
                $(if ($r.roleReseau -and $roles.ContainsKey([string]$r.roleReseau)) { $roles[[string]$r.roleReseau] } else { $r.roleReseau }),
                $(if ($r.etat -and $etats.ContainsKey([string]$r.etat)) { $etats[[string]$r.etat] } else { $r.etat }),
                $(if ($r.surveille) { 'oui' } else { 'non' }), $(if ($r.typeManuel) { 'oui' } else { 'non' }),
                $(if ($null -ne $r.ms -and $r.ms -ge 0) { $r.ms } else { '' }),
                $(if ($dispo) { $mt.os } else { '' }), $upJ,
                $(if ($dispo -and $null -ne $mt.ramPct) { [int]$mt.ramPct } else { '' }),
                $(if ($dispo -and $null -ne $mt.cpuPct) { [int]$mt.cpuPct } else { '' }),
                $pireD, $volD,
                $(if ($null -ne $sn -and $sn.atteignable) { $sn.sysDescr } else { '' }),
                $(if ($null -ne $sn -and $sn.atteignable -and $null -ne $sn.portsActifs) { "$($sn.portsActifs)/$(if ([string]$r.type -eq 'Equipement reseau' -and @($sn.ports).Count) { @($sn.ports).Count } else { $sn.nbPorts })" } else { '' }),
                $svc, $r.premierVu, $r.dernierVu
            )
            $lignes.Add((@($champs | ForEach-Object { & $echappe $_ }) -join $sep))
        } catch { continue }   # une machine illisible ne doit pas vider tout l'export
    }
    return $lignes
}

function Send-Reponse {
    param($Contexte, [byte[]]$Corps, [string]$Type = 'text/plain; charset=utf-8', [int]$Code = 200)
    $rep = $Contexte.Response
    $rep.StatusCode = $Code
    $rep.ContentType = $Type
    $rep.Headers['Cache-Control'] = 'no-store'
    $rep.ContentLength64 = $Corps.Length
    try { $rep.OutputStream.Write($Corps, 0, $Corps.Length) } catch { } finally { $rep.OutputStream.Close() }
}

Write-Host ""
Write-Host "  Phare — supervision $($Config.organisation.nom)" -ForegroundColor Cyan
Write-Host "  $prefixe" -ForegroundColor Green
if ($Demo) { Write-Host "  (mode démonstration — aucun réseau sollicité)" -ForegroundColor Yellow }
if ($installationNecessaire) {
    # (lot 171) le code de l'assistant de premier démarrage : ici SEULEMENT (console, docker compose logs phare)
    Write-Host ''
    Write-Host "  PREMIER DÉMARRAGE : Phare n'est pas encore configuré." -ForegroundColor Cyan
    Write-Host "  Ouvrez l'interface dans un navigateur ; l'assistant demande ce code d'installation :" -ForegroundColor Cyan
    Write-Host ''
    Write-Host "      Code d'installation : $codeInstallation" -ForegroundColor White
    Write-Host ''
    Write-Host "  (il ne vaut que jusqu'à la fin de l'assistant ; un redémarrage en tire un nouveau)" -ForegroundColor Gray
}
Write-Host "  Ctrl+C pour arrêter." -ForegroundColor DarkGray
Write-Host ""

if ($Ouvrir) { Start-Process $prefixe }

try {
    while ($ecouteur.IsListening) {
        $ctx = $ecouteur.GetContext()
        $chemin = $ctx.Request.Url.AbsolutePath
        $chronoReq = [Diagnostics.Stopwatch]::StartNew()   # (lot 186) le fil web sert une requête à la fois : la plus lente se mesure
        try {
            $session = if ($authActive) { Get-SessionRequete -Contexte $ctx -Sessions $sessions -DureeHeures $dureeSessionH } else { $null }
            # la durée glissante des sessions, reportée sur disque de loin en loin
            if ($authActive -and ((Get-Date) - $sessionsEcrites).TotalMinutes -ge 10) { $sessionsEcrites = Get-Date; Save-SessionsPhare -Sessions $sessions -Chemin $cheminSessions }
            $ipReq = Get-AdresseClient -Contexte $ctx -Mandataires $mandataires
            # lecture libre : sans session, cette adresse (le mini PC de la télé) voit
            # l'affichage télé et n'agit sur rien. Elle ne lit que ce que la télé
            # affiche — l'état, les tuiles de la carte, la disponibilité résumée —,
            # pas l'inventaire, l'historique, les réseaux ni l'export (02/11 : « je
            # vois absolument tout » depuis le mini PC)
            $libreIci = [bool]($lectureProtegee -and -not $session -and $lectureLibre.Count -and (Test-AdresseDansListe -Adresse $ipReq -Liste $lectureLibre))
            if ($libreIci -and $chemin -eq '/api/etat') { $Partage.TeleVue[$ipReq] = Get-Date }
            # (et le plan d'un site, qu'elle montre quand un équipement y tombe ; la
            # liste des incidents de la nuit, pour son point du matin ; et la
            # courbe d'UNE machine sur 24 h, la liaison d'un site coupé — 02/11)
            $qT = $ctx.Request.QueryString
            # (+ le détail des switchs du plan, pour l'arbre du câblage : voisins LLDP)
            $pourTele = ($chemin -eq '/api/etat') -or ($chemin -like '/api/tuile/*') -or ($chemin -eq '/api/plan') -or ($chemin -eq '/api/switch') -or
                ($chemin -eq '/api/disposition' -and $ctx.Request.HttpMethod -eq 'GET') -or   # (lot 261) la disposition du plan d'un bâtiment
                ($chemin -eq '/api/incidents' -and ([string]$qT['resume'] -eq '1' -or [string]$qT['resume'] -eq 'liste')) -or
                ($chemin -eq '/api/historique' -and [string]$qT['ip'] -and -not [string]$qT['parc'] -and @('', 'jour') -contains [string]$qT['periode'])
            $json401 = [Text.Encoding]::UTF8.GetBytes('{"erreur":"connexion requise"}')
            $horsHttps = [bool]($httpsSeulement -and $chemin -ne '/api/sante' -and (Test-HorsMandataire -Contexte $ctx -Mandataires $mandataires))
            if ($horsHttps) {
                # une page : renvoyée vers l'adresse HTTPS ; un appel de données : refusé
                if ($ctx.Request.HttpMethod -eq 'GET' -and $adresseHttps -and $chemin -notlike '/api/*') {
                    $ctx.Response.StatusCode = 301
                    $ctx.Response.RedirectLocation = $adresseHttps.TrimEnd('/') + $ctx.Request.Url.PathAndQuery
                    $ctx.Response.Close()
                }
                else { Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes('{"erreur":"Phare se consulte en HTTPS"}')) -Type $typesMime['.json'] -Code 403 }
            }
            elseif ($chemin -like '/api/installation*') {
                # (lot 171) L'ASSISTANT DE PREMIER DÉMARRAGE (moteur/Installation.ps1). Pas de session : le CODE d'installation,
                # affiché dans la console seule, en tient lieu ; la page qui l'a donné reçoit un jeton (3 h, cookie HttpOnly).
                $codeI = 200; $repI = $null
                $ckI = $ctx.Request.Cookies['phare_installation']; $tokI = if ($ckI) { [string]$ckI.Value } else { '' }
                $ouvertI = [bool]($installationNecessaire -and $tokI -and $jetonsInstallation.ContainsKey($tokI) -and $jetonsInstallation[$tokI] -gt (Get-Date))
                $lireCorpsI = { $lI = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8); try { $tI = $lI.ReadToEnd(); if ($tI) { $tI | ConvertFrom-Json } else { $null } } catch { $null } finally { $lI.Close() } }
                if ($chemin -eq '/api/installation' -and $ctx.Request.HttpMethod -eq 'GET') {
                    $repI = [ordered]@{ necessaire = $installationNecessaire; ouvert = $ouvertI }
                    if ($ouvertI) { $repI.detection = Get-DetectionInstallation }
                }
                elseif (-not $installationNecessaire) { $codeI = 410; $repI = [ordered]@{ ok = $false; erreur = 'Phare est déjà configuré : ses réglages sont dans Réglages, une fois connecté' } }
                elseif ($ctx.Request.HttpMethod -ne 'POST') { $codeI = 405; $repI = [ordered]@{ ok = $false; erreur = 'méthode refusée' } }
                elseif ($chemin -eq '/api/installation/code') {
                    if (Test-AdresseBloquee -Echecs $echecsConnexion -Adresse $ipReq) { $codeI = 429; $repI = [ordered]@{ ok = $false; erreur = "Trop d'essais : réessayez dans quelques minutes" } }
                    elseif (Test-CodeInstallation -Recu ([string](Get-ValeurConfig (& $lireCorpsI) 'code' '')) -Attendu $codeInstallation) {
                        $tokN = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)).ToLowerInvariant()
                        $jetonsInstallation[$tokN] = (Get-Date).AddHours(3)
                        $ctx.Response.AppendHeader('Set-Cookie', "phare_installation=$tokN; Path=/; HttpOnly; SameSite=Strict; Max-Age=10800")
                        Add-JournalHttp "Assistant de premier démarrage ouvert depuis $ipReq"
                        $repI = [ordered]@{ ok = $true; detection = (Get-DetectionInstallation) }
                    }
                    else {
                        Add-EchecConnexion -Echecs $echecsConnexion -Adresse $ipReq
                        Add-JournalHttp "Code d'installation faux depuis $ipReq" -Vers 'echec'
                        $codeI = 401; $repI = [ordered]@{ ok = $false; erreur = 'Ce code ne correspond pas : relisez-le dans les journaux de Phare' }
                    }
                }
                elseif (-not $ouvertI) { $codeI = 401; $repI = [ordered]@{ ok = $false; erreur = "code d'installation requis" } }
                elseif ($chemin -eq '/api/installation/essai-snmp') {
                    # une requête GET de sysDescr par communauté (lecture seule) ; les communautés ne sont pas renvoyées
                    $qI = & $lireCorpsI; $ipI = [string](Get-ValeurConfig $qI 'ip' '')
                    if ($ipI -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { $codeI = 400; $repI = [ordered]@{ ok = $false; erreur = 'adresse illisible' } }
                    else {
                        $rI = 0
                        $resI = @(foreach ($cI in @(Get-ValeurConfig $qI 'communautes' @())) { $rI++; if ([string]$cI) { $dI = Test-SnmpInstallation -Ip $ipI -Communaute ([string]$cI); [ordered]@{ rang = $rI; repond = [bool]$dI; description = [string]$dI } } })
                        $repI = [ordered]@{ ok = $true; ip = $ipI; resultats = @($resI) }
                    }
                }
                elseif ($chemin -eq '/api/installation/essai-annuaire') {
                    # l'annuaire tel que saisi, et VOTRE compte : la connexion marchera-t-elle après l'assistant ?
                    $qI = & $lireCorpsI
                    $servI = @(([string](Get-ValeurConfig $qI 'serveurs' '')) -split '[,;\s]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    $parI = [pscustomobject]@{ serveurs = $servI; port = 636; domaine = [string](Get-ValeurConfig $qI 'domaine' ''); compte = [string](Get-ValeurConfig $qI 'compte' ''); motDePasse = [string](Get-ValeurConfig $qI 'motDePasse' ''); certificat = 'empreinte' }
                    if (-not $servI.Count -or -not $parI.domaine) { $codeI = 400; $repI = [ordered]@{ ok = $false; motif = 'Indiquez le domaine et au moins un contrôleur de domaine' } }
                    else {
                        try {
                            # (lot 203) la réponse d'un essai RÉUSSI n'a pas de « motif » : lue en .motif sous le
                            # mode strict, elle levait « propriété introuvable » et la page affichait « Échec » ; lue par
                            # clé, une clé absente vaut $null
                            $resA = Test-IdentifiantsAnnuaire -Parametres $parI -Utilisateur ([string](Get-ValeurConfig $qI 'utilisateur' '')) -MotDePasse ([string](Get-ValeurConfig $qI 'motDePasseUtilisateur' '')) -Groupe ([string](Get-ValeurConfig $qI 'groupe' '')) -Empreintes @{}
                            $repI = [ordered]@{ ok = [bool]$resA['ok']; nom = [string]$resA['nom']; motif = [string]$resA['motif'] }
                            # le compte de service aussi (il lit les ordinateurs et les sites de l'annuaire) : sans cet
                            # essai, un mauvais mot de passe ne se voyait qu'après l'assistant, dans les journaux
                            if ($parI.compte -and $parI.motDePasse) {
                                $resS = Test-IdentifiantsAnnuaire -Parametres $parI -Utilisateur $parI.compte -MotDePasse $parI.motDePasse -Groupe '' -Empreintes @{}
                                $repI.service = [ordered]@{ ok = [bool]$resS['ok']; motif = [string]$resS['motif'] }
                            }
                        } catch { $repI = [ordered]@{ ok = $false; motif = $_.Exception.Message } }
                    }
                }
                elseif ($chemin -eq '/api/installation/terminer') {
                    $qI = & $lireCorpsI
                    $nomI = if ($qI -and $qI.organisation) { ([string]$qI.organisation.nom).Trim() } else { '' }
                    if (-not $nomI) { $codeI = 400; $repI = [ordered]@{ ok = $false; erreur = "Le nom de l'organisation manque (étape 1)" } }
                    elseif (-not @(Get-ValeurConfig $qI 'sites' @()).Count -and -not (Get-ValeurConfig $qI 'prendreAnnuaire' $false)) { $codeI = 400; $repI = [ordered]@{ ok = $false; erreur = "Aucun réseau à relever : ajoutez-en un, ou prenez ceux de l'Active Directory (étape 1)" } }
                    else {
                        try {
                            $fI = Save-Installation -D $qI -Dossier (Join-Path $Racine $NomDonnees) -Par "l'assistant de premier démarrage ($ipReq)"
                            Add-JournalHttp "Premier démarrage terminé depuis $ipReq : $(@($fI) -join ', ')"
                            $repI = [ordered]@{ ok = $true; fichiers = @($fI) }
                            $script:RedemarrerApresInstallation = $true
                        } catch { $codeI = 500; $repI = [ordered]@{ ok = $false; erreur = "Enregistrement impossible : $($_.Exception.Message)" } }
                    }
                }
                else { $codeI = 404; $repI = [ordered]@{ ok = $false; erreur = 'inconnu' } }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repI | ConvertTo-Json -Depth 6 -Compress))) -Type $typesMime['.json'] -Code $codeI
                # l'assistant est terminé : la boucle s'arrête, Phare repart avec ses réglages (fin du script)
                if ($script:RedemarrerApresInstallation) { Start-Sleep -Milliseconds 400; break }
            }
            elseif ($ctx.Request.HttpMethod -eq 'POST' -and $chemin -eq '/api/connexion') {
                $ipCli = $ipReq
                if (-not $authActive) { Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes('{"ok":false,"motif":"La connexion n''est pas activée"}')) -Type $typesMime['.json'] -Code 400 }
                elseif (Test-AdresseBloquee -Echecs $echecsConnexion -Adresse $ipCli) {
                    Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes('{"ok":false,"motif":"Trop d''essais : réessayez dans quelques minutes"}')) -Type $typesMime['.json'] -Code 429
                }
                else {
                    $lecteur = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                    $q = $null; try { $q = $lecteur.ReadToEnd() | ConvertFrom-Json } catch {} finally { $lecteur.Close() }
                    $util = ([string](Get-ValeurConfig $q 'utilisateur' '')).Trim()
                    $nbEmp = $Partage.Empreintes.Count
                    $res = Test-IdentifiantsAnnuaire -Parametres $sAnnHttp -Utilisateur $util -MotDePasse ([string](Get-ValeurConfig $q 'motDePasse' '')) -Groupe ([string](Get-ValeurConfig $sAuth 'groupe' '')) -Empreintes $Partage.Empreintes
                    Save-EmpreintesAnnuaire -Partage $Partage -Avant $nbEmp
                    $utilJ = $util -replace '[^\w.@\\ -]', ''
                    if ($res.ok) {
                        $jeton = New-JetonSession
                        $sessions[(Get-CleSession $jeton)] = @{ nom = [string]$res.nom; identifiant = [string]$res.identifiant; expire = (Get-Date).AddHours($dureeSessionH); depuis = (Get-Date).ToString('o')
                            prenom = [string]$res.prenom }   # (lot 281) le givenName de l'annuaire, pour le « Bonjour » de l'accueil
                        Save-SessionsPhare -Sessions $sessions -Chemin $cheminSessions
                        Set-CookieSession -Contexte $ctx -Jeton $jeton -DureeSec ($dureeSessionH * 3600)
                        Add-JournalHttp "Connexion de $($res.nom) ($($res.identifiant)) depuis $ipCli"
                        Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes((@{ ok = $true; nom = $res.nom } | ConvertTo-Json -Compress))) -Type $typesMime['.json']
                    }
                    else {
                        Add-EchecConnexion -Echecs $echecsConnexion -Adresse $ipCli
                        Add-JournalHttp "Connexion refusée pour « $utilJ » depuis $ipCli : $($res.motif)" -Vers 'echec'
                        Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes((@{ ok = $false; motif = $res.motif } | ConvertTo-Json -Compress))) -Type $typesMime['.json'] -Code 401
                    }
                }
            }
            elseif ($ctx.Request.HttpMethod -eq 'POST' -and $chemin -eq '/api/dhcp') {
                # (lot 117) les baux DHCP envoyés par la tâche planifiée des serveurs DHCP (Dhcp.ps1) : pas de session,
                # mais une adresse permise (dhcp.sources) et le jeton (en-tête X-Phare-Jeton) ; cinq mauvais jetons en
                # dix minutes bloquent l'adresse, comme les connexions
                $codeD = 200; $repD = $null
                if (-not $dhcpActif) { $codeD = 404; $repD = [ordered]@{ ok = $false; erreur = 'réception des baux DHCP désactivée' } }
                elseif (Test-AdresseBloquee -Echecs $echecsConnexion -Adresse $ipReq) { $codeD = 429; $repD = [ordered]@{ ok = $false; erreur = "trop d’essais : réessayez dans quelques minutes" } }
                elseif (-not (Test-AdresseDansListe -Adresse $ipReq -Liste $dhcpSources)) {
                    $codeD = 403; $repD = [ordered]@{ ok = $false; erreur = 'adresse non permise' }
                    Add-JournalHttp "Baux DHCP refusés : $ipReq n'est pas une source permise" -Vers 'echec'
                }
                elseif (-not (Test-JetonDhcp -Recu ([string]$ctx.Request.Headers['X-Phare-Jeton']) -Attendu $dhcpJeton)) {
                    $codeD = 403; $repD = [ordered]@{ ok = $false; erreur = 'jeton refusé' }
                    Add-EchecConnexion -Echecs $echecsConnexion -Adresse $ipReq
                    Add-JournalHttp "Baux DHCP refusés : mauvais jeton depuis $ipReq" -Vers 'echec'
                }
                elseif ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt $script:DHCP_TAILLE_MAX) {
                    $codeD = 413; $repD = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' }
                }
                else {
                    try {
                        $lecteurD = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        $corpsD = $lecteurD.ReadToEnd(); $lecteurD.Close()
                        $envD = ConvertFrom-EnvoiDhcp -Corps $corpsD -Source $ipReq
                        $null = Save-EnvoiDhcp -Envoi $envD -Dossier $dossierDhcp -Source $ipReq
                        $repD = [ordered]@{ ok = $true; serveur = $envD.serveur; gardes = @($envD.baux).Count; ecartes = [int]$envD.ecartes }
                    }
                    catch {
                        $codeD = 400; $repD = [ordered]@{ ok = $false; erreur = 'envoi illisible : ' + $_.Exception.Message }
                        Add-JournalHttp "Baux DHCP illisibles depuis $ipReq : $($_.Exception.Message)" -Vers 'echec'
                    }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repD | ConvertTo-Json -Compress))) -Type $typesMime['.json'] -Code $codeD
            }
            elseif ($ctx.Request.HttpMethod -eq 'POST' -and $chemin -eq '/api/taches-serveur') {
                # (ADRIA, modification locale) les tâches planifiées envoyées par un serveur Windows (TachesServeurs.ps1),
                # sur le modèle de /api/dhcp : pas de session, une adresse permise (tachesServeurs.sources) et le jeton
                # (X-Phare-Jeton) ; l'envoi est rangé sous l'adresse qui l'a fait — un serveur ne parle que de lui-même
                $codeT = 200; $repT = $null
                if (-not $tachesSrvActif) { $codeT = 404; $repT = [ordered]@{ ok = $false; erreur = 'réception des tâches planifiées désactivée' } }
                elseif (Test-AdresseBloquee -Echecs $echecsConnexion -Adresse $ipReq) { $codeT = 429; $repT = [ordered]@{ ok = $false; erreur = "trop d’essais : réessayez dans quelques minutes" } }
                elseif (-not (Test-AdresseDansListe -Adresse $ipReq -Liste $tachesSrvSources)) {
                    $codeT = 403; $repT = [ordered]@{ ok = $false; erreur = 'adresse non permise' }
                    Add-JournalHttp "Tâches planifiées refusées : $ipReq n'est pas une source permise" -Vers 'echec'
                }
                elseif (-not (Test-JetonDhcp -Recu ([string]$ctx.Request.Headers['X-Phare-Jeton']) -Attendu $tachesSrvJeton)) {
                    $codeT = 403; $repT = [ordered]@{ ok = $false; erreur = 'jeton refusé' }
                    Add-EchecConnexion -Echecs $echecsConnexion -Adresse $ipReq
                    Add-JournalHttp "Tâches planifiées refusées : mauvais jeton depuis $ipReq" -Vers 'echec'
                }
                elseif ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt $script:TACHESSRV_TAILLE_MAX) {
                    $codeT = 413; $repT = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' }
                }
                else {
                    try {
                        $lecteurT = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        $corpsT = $lecteurT.ReadToEnd(); $lecteurT.Close()
                        $envT = ConvertFrom-EnvoiTachesServeur -Corps $corpsT
                        $null = Save-EnvoiTachesServeur -Envoi $envT -Dossier $dossierTachesSrv -Source $ipReq
                        $repT = [ordered]@{ ok = $true; serveur = $envT.serveur; adresse = $ipReq; taches = @($envT.taches).Count }
                    }
                    catch {
                        $codeT = 400; $repT = [ordered]@{ ok = $false; erreur = 'envoi illisible : ' + $_.Exception.Message }
                        Add-JournalHttp "Tâches planifiées illisibles depuis $ipReq : $($_.Exception.Message)" -Vers 'echec'
                    }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repT | ConvertTo-Json -Compress))) -Type $typesMime['.json'] -Code $codeT
            }
            elseif ($ctx.Request.HttpMethod -eq 'POST' -and $chemin -eq '/api/etat-poste') {
                # (ADRIA, 23/12) l'état d'un PC — actif ou en veille, écrans allumés —, envoyé par lui (EtatPostes.ps1) : pas de
                # session ni de jeton, une adresse permise (etatPostes.sources) ; l'envoi ne vaut que pour l'adresse qui l'a fait.
                # Le type application/json est exigé : la page d'un autre site ne peut pas l'envoyer à la place du PC.
                $codeE = 200; $repE = $null
                if (-not $etatPcActif) { $codeE = 404; $repE = [ordered]@{ ok = $false; erreur = 'réception désactivée (section « etatPostes » de config.json)' } }
                elseif (-not (Test-AdresseDansListe -Adresse $ipReq -Liste $etatPcSources)) { $codeE = 403; $repE = [ordered]@{ ok = $false; erreur = 'adresse non permise' } }
                elseif ([string]$ctx.Request.ContentType -notmatch '^application/json\b') { $codeE = 415; $repE = [ordered]@{ ok = $false; erreur = 'application/json attendu' } }
                elseif ($ctx.Request.ContentLength64 -le 0 -or $ctx.Request.ContentLength64 -gt $script:ETATPC_TAILLE_MAX) { $codeE = 413; $repE = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                else {
                    try {
                        $lecteurE = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        $corpsE = $lecteurE.ReadToEnd(); $lecteurE.Close()
                        Save-EnvoiEtatPoste -Envoi (ConvertFrom-EnvoiEtatPoste -Corps $corpsE) -Dossier $dossierEtatPc -Source $ipReq
                        $repE = [ordered]@{ ok = $true; adresse = $ipReq }
                    }
                    catch { $codeE = 400; $repE = [ordered]@{ ok = $false; erreur = 'envoi illisible : ' + $_.Exception.Message } }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repE | ConvertTo-Json -Compress))) -Type $typesMime['.json'] -Code $codeE
            }
            elseif ($ctx.Request.HttpMethod -eq 'POST' -and $chemin -eq '/api/impressions') {
                # (ADRIA, 16/12) les impressions envoyées par le serveur d'impression (Impressions.ps1) : les contrôles de
                # /api/taches-serveur — une adresse permise (tachesServeurs.sources), le jeton (X-Phare-Jeton) — et l'envoi est
                # cumulé sous l'adresse qui l'a fait. La réponse rend le dernier numéro d'événement retenu : le script ne
                # l'enregistre qu'alors, un envoi perdu est rejoué au passage suivant (et pas compté deux fois).
                $codeI = 200; $repI = $null
                if (-not $tachesSrvActif) { $codeI = 404; $repI = [ordered]@{ ok = $false; erreur = 'réception désactivée (section « tachesServeurs » de config.json)' } }
                elseif (Test-AdresseBloquee -Echecs $echecsConnexion -Adresse $ipReq) { $codeI = 429; $repI = [ordered]@{ ok = $false; erreur = "trop d’essais : réessayez dans quelques minutes" } }
                elseif (-not (Test-AdresseDansListe -Adresse $ipReq -Liste $tachesSrvSources)) {
                    $codeI = 403; $repI = [ordered]@{ ok = $false; erreur = 'adresse non permise' }
                    Add-JournalHttp "Impressions refusées : $ipReq n'est pas une source permise" -Vers 'echec'
                }
                elseif (-not (Test-JetonDhcp -Recu ([string]$ctx.Request.Headers['X-Phare-Jeton']) -Attendu $tachesSrvJeton)) {
                    $codeI = 403; $repI = [ordered]@{ ok = $false; erreur = 'jeton refusé' }
                    Add-EchecConnexion -Echecs $echecsConnexion -Adresse $ipReq
                    Add-JournalHttp "Impressions refusées : mauvais jeton depuis $ipReq" -Vers 'echec'
                }
                elseif ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt $script:IMPR_TAILLE_MAX) {
                    $codeI = 413; $repI = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' }
                }
                else {
                    try {
                        $lecteurI = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        $corpsI = $lecteurI.ReadToEnd(); $lecteurI.Close()
                        $envI = ConvertFrom-EnvoiImpressions -Corps $corpsI
                        $resI = Save-EnvoiImpressions -Envoi $envI -Dossier $dossierImpressions -Source $ipReq
                        $repI = [ordered]@{ ok = $true; serveur = $envI.serveur; adresse = $ipReq; dernierId = $resI.dernierId; comptes = $resI.comptes; ignores = $resI.ignores; files = @($envI.files).Count }
                    }
                    catch {
                        $codeI = 400; $repI = [ordered]@{ ok = $false; erreur = 'envoi illisible : ' + $_.Exception.Message }
                        Add-JournalHttp "Impressions illisibles depuis $ipReq : $($_.Exception.Message)" -Vers 'echec'
                    }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repI | ConvertTo-Json -Compress))) -Type $typesMime['.json'] -Code $codeI
            }
            elseif ($ctx.Request.HttpMethod -eq 'POST' -and $chemin -eq '/api/deconnexion') {
                if ($session) { $sessions.Remove($session.cle); Save-SessionsPhare -Sessions $sessions -Chemin $cheminSessions; Add-JournalHttp "Déconnexion de $($session.nom)" }
                Set-CookieSession -Contexte $ctx -Jeton '' -DureeSec 0
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes('{"ok":true}')) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/moi') {
                # (lot 171) une télé (« ?tele=1 ») tombée sur l'écran de connexion : son adresse est proposée dans Réglages › Télé
                if ([string]$ctx.Request.QueryString['tele'] -eq '1' -and $lectureProtegee -and -not $session -and -not $libreIci) {
                    $demandesTele[$ipReq] = Get-Date
                    while ($demandesTele.Count -gt 10) { $demandesTele.RemoveAt(0) }
                }
                # (l'organisation et le groupe : pour l'écran de connexion)
                # (lot 281) prenom : celui de l'annuaire (vide pour une session ouverte avant, ou un compte sans prénom)
                $m = [ordered]@{ authActive = $authActive; lectureProtegee = $lectureProtegee; connecte = [bool]$session; nom = $(if ($session) { $session.nom } else { $null }); lectureLibre = $libreIci
                    prenom = $(if ($session -and $session.Contains('prenom')) { [string]$session.prenom } else { '' })
                    organisation = [string](Get-ValeurConfig (Get-ValeurConfig $Config 'organisation' $null) 'nom' '')
                    groupe = $(if ($authActive) { [string](Get-ValeurConfig $sAuth 'groupe' '') } else { '' }) }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($m | ConvertTo-Json -Compress))) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/tele-acces') {
                # (lot 171, « si la télé change d'IP, je peux le régler depuis l'interface web ? ») Réglages › Télé : les
                # adresses en lecture libre (donnees/tele.json, en plus de celles de config.json), appliquées à chaud ; les
                # télés tombées récemment sur l'écran de connexion, à autoriser d'un clic
                $codeT = 200; $repT = $null
                if ($authActive -and -not $session) { $codeT = 401; $repT = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                elseif ($ctx.Request.HttpMethod -eq 'POST') {
                    $lT = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8); $qT2 = $null
                    try { $qT2 = $lT.ReadToEnd() | ConvertFrom-Json } catch {} finally { $lT.Close() }
                    $parT = if ($session) { [string]$session.nom } else { "la page ($ipReq)" }
                    # (ADRIA, 23/12) trois réglages ici, les adresses, les ronds affichés et le paysage : seul celui qui est envoyé change (un corps
                    # vide ou illisible effaçait jusqu'ici toutes les adresses)
                    $clesT = @(if ($qT2 -is [System.Management.Automation.PSCustomObject]) { $qT2.PSObject.Properties.Name })
                    if ($clesT -contains 'adresses') {
                        $nT = @(Save-AdressesTele -Chemin $cheminTele -Adresses @(Get-ValeurConfig $qT2 'adresses' @()) -Par $parT)
                        & $appliquerTele
                        foreach ($aT in $nT) { if ($demandesTele.Contains($aT)) { $demandesTele.Remove($aT) } }
                        Add-JournalHttp "Télés en lecture libre : $(if ($nT.Count) { $nT -join ', ' } else { 'aucune' }) (par $parT)"
                    }
                    if ($clesT -contains 'ronds') {
                        $nR = @(Save-RondsTele -Chemin $cheminTele -Ronds $qT2.ronds -Par $parT)
                        & $appliquerTele
                        Add-JournalHttp "Ronds de la télé : $(if ($nR.Count) { $nR -join ', ' } else { 'choix automatique' }) (par $parT)"
                    }
                    if ($clesT -contains 'paysage') {
                        $pT = Save-PaysageTele -Chemin $cheminTele -Paysage ([string]$qT2.paysage) -Par $parT
                        & $appliquerTele
                        Add-JournalHttp "Paysage de la télé : $pT (par $parT)"
                    }
                    if (-not (@($clesT) -match '^(adresses|ronds|paysage)$')) { $codeT = 400; $repT = [ordered]@{ ok = $false; erreur = 'rien à régler' } }
                }
                if (-not $repT) {
                    $limT = (Get-Date).AddHours(-24)
                    $repT = [ordered]@{ ok = $true; protegee = [bool]$lectureProtegee; adresses = @(Read-AdressesTele $cheminTele); ronds = @(Read-RondsTele $cheminTele); paysage = (Read-PaysageTele $cheminTele); depuisConfig = @($lectureLibreConfig)
                        demandes = @(@($demandesTele.Keys) | Where-Object { $demandesTele[$_] -gt $limT } | ForEach-Object { [ordered]@{ ip = [string]$_; le = ([datetime]$demandesTele[$_]).ToString('o') } })
                        vues = @(@($Partage.TeleVue.Keys) | ForEach-Object { [ordered]@{ ip = [string]$_; le = ([datetime]$Partage.TeleVue[$_]).ToString('o') } }) }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repT | ConvertTo-Json -Depth 4 -Compress))) -Type $typesMime['.json'] -Code $codeT
            }
            elseif ($chemin -like '/api/glpi*') {
                # (lot 172) Réglages › GLPI : l'API (adresse, jetons), la lecture des postes, les tickets des alertes. Les jetons
                # ne sont jamais renvoyés, sauf à l'œil (connecté, noté au journal) ; un jeton laissé vide garde l'ancien.
                $codeG = 200; $repG = $null
                $cheminGlpi = Join-Path (Join-Path $Racine $NomDonnees) 'glpi.json'
                if ($authActive -and -not $session) { $codeG = 401; $repG = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                else {
                    $parG = if ($session) { [string]$session.nom } else { "la page ($ipReq)" }
                    $courG = Read-ReglagesGlpi -Chemin $cheminGlpi -Config $Config
                    $lireG = { $lG = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8); try { $tG = $lG.ReadToEnd(); if ($tG) { $tG | ConvertFrom-Json } else { $null } } catch { $null } finally { $lG.Close() } }
                    $publicG = { param($g) [ordered]@{ ok = $true; actif = [bool]$g.actif; inventaire = [bool]$g.inventaire; url = [string]$g.url; entite = [int]$g.entite; categorie = [int]$g.categorie
                            appTokenDefini = [bool]$g.appToken; userTokenDefini = [bool]$g.userToken; ca = [string]$g.ca; source = [string]$g.source; modifie = $g.modifie } }
                    if ($chemin -eq '/api/glpi' -and $ctx.Request.HttpMethod -eq 'GET') { $repG = & $publicG $courG }
                    elseif ($ctx.Request.HttpMethod -ne 'POST') { $codeG = 405; $repG = [ordered]@{ ok = $false; erreur = 'méthode refusée' } }
                    elseif ($chemin -eq '/api/glpi') {
                        $qG = & $lireG
                        $urlG = ([string](Get-ValeurConfig $qG 'url' '')).Trim()
                        if ($urlG -and $urlG -notmatch '^https?://[^\s/]+') { $codeG = 400; $repG = [ordered]@{ ok = $false; erreur = "Adresse de GLPI illisible : attendu https://glpi.exemple.local" } }
                        else {
                            $entG = 0; [void][int]::TryParse([string](Get-ValeurConfig $qG 'entite' '0'), [ref]$entG)
                            $catG = 0; [void][int]::TryParse([string](Get-ValeurConfig $qG 'categorie' '0'), [ref]$catG)
                            $appG = [string](Get-ValeurConfig $qG 'appToken' ''); $usrG = [string](Get-ValeurConfig $qG 'userToken' '')
                            $nouvG = [ordered]@{ actif = [bool](Get-ValeurConfig $qG 'actif' $false); inventaire = [bool](Get-ValeurConfig $qG 'inventaire' $false); url = $urlG
                                appToken = $(if ($appG.Trim()) { $appG.Trim() } else { [string]$courG.appToken }); userToken = $(if ($usrG.Trim()) { $usrG.Trim() } else { [string]$courG.userToken })
                                entite = $entG; categorie = $catG; modifie = [ordered]@{ par = $parG; le = (Get-Date).ToString('o') } }
                            if (Save-Acces -Acces $nouvG -Chemin $cheminGlpi) {
                                $courG = Read-ReglagesGlpi -Chemin $cheminGlpi -Config $Config
                                $Partage.Glpi = $courG | ConvertTo-Json -Depth 5 -Compress
                                Add-JournalHttp "Réglages de GLPI enregistrés par $parG : inventaire $(if ($nouvG.inventaire) { 'lu' } else { 'non lu' }), tickets $(if ($nouvG.actif) { 'ouverts' } else { 'non' })$(if ($appG.Trim() -or $usrG.Trim()) { ', jeton(s) changé(s)' })"
                                $repG = & $publicG $courG
                            } else { $codeG = 500; $repG = [ordered]@{ ok = $false; erreur = "Enregistrement impossible (donnees/glpi.json)" } }
                        }
                    }
                    elseif ($chemin -eq '/api/glpi/voir') {
                        $champG = [string](Get-ValeurConfig (& $lireG) 'champ' '')
                        if ($champG -notin @('appToken', 'userToken')) { $codeG = 400; $repG = [ordered]@{ ok = $false; erreur = 'champ inconnu' } }
                        else {
                            Add-JournalHttp "$parG a affiché le jeton $(if ($champG -eq 'appToken') { "d'application" } else { "de l'utilisateur" }) de GLPI"
                            $repG = [ordered]@{ ok = $true; valeur = [string]$courG[$champG] }
                        }
                    }
                    elseif ($chemin -eq '/api/glpi/essai') {
                        # l'essai avec ce qui est saisi (un jeton vide : celui qui est enregistré) ; rien n'est modifié dans GLPI
                        $qG = & $lireG
                        $pG = [pscustomobject]@{ url = $(if ([string](Get-ValeurConfig $qG 'url' '')) { [string]$qG.url } else { [string]$courG.url })
                            appToken = $(if ([string](Get-ValeurConfig $qG 'appToken' '')) { [string]$qG.appToken } else { [string]$courG.appToken })
                            userToken = $(if ([string](Get-ValeurConfig $qG 'userToken' '')) { [string]$qG.userToken } else { [string]$courG.userToken }); caChemin = '' }
                        if ($courG.ca) { $caE = [string]$courG.ca; if (-not [IO.Path]::IsPathRooted($caE)) { $caE = Join-Path $Racine $caE }; if ([IO.File]::Exists($caE)) { $pG.caChemin = $caE } }
                        $repG = Test-ConnexionGlpi -P $pG
                    }
                    else { $codeG = 404; $repG = [ordered]@{ ok = $false; erreur = 'inconnu' } }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repG | ConvertTo-Json -Depth 4 -Compress))) -Type $typesMime['.json'] -Code $codeG
            }
            elseif ($authActive -and -not $session -and ($chemin -eq '/api/commande' -or ($lectureProtegee -and -not ($libreIci -and $pourTele) -and $chemin -like '/api/*' -and $chemin -ne '/api/sante'))) {
                # sans session : les actions sont refusées, et la lecture aussi si
                # la configuration le demande
                Send-Reponse -Contexte $ctx -Corps $json401 -Type $typesMime['.json'] -Code 401
            }
            elseif ($chemin -eq '/api/preferences') {
                # (lot 140) les préférences du COMPTE connecté — les graphes de chaque fiche — : lues en GET, fusionnées en
                # POST ({ "graphes": { "ip": { "clé": "état" } } }, une machine vide = revenir aux défauts). Sans session
                # (connexion désactivée, télé en lecture libre), « compte » est vide : la page garde ses choix dans le
                # navigateur, comme avant.
                $codeP = 200; $repP = $null
                $idP = if ($session) { if ([string]$session.identifiant) { [string]$session.identifiant } else { [string]$session.nom } } else { '' }
                if (-not $idP -or -not (Get-ClePreferences $idP)) { $repP = [ordered]@{ compte = $null } }
                elseif ($ctx.Request.HttpMethod -eq 'POST') {
                    if ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt 262144) { $codeP = 413; $repP = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                    else {
                        $qP = $null; $lecteurP = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        try { $qP = $lecteurP.ReadToEnd() | ConvertFrom-Json } catch {} finally { $lecteurP.Close() }
                        if ($null -eq $qP) { $codeP = 400; $repP = [ordered]@{ ok = $false; erreur = 'envoi illisible' } }
                        else {
                            # (lot 143) les ronds de la vue d'ensemble : envoyés seuls, ou avec des graphes
                            $nomsP = @($qP.PSObject.Properties.Name)
                            if ($nomsP -contains 'graphes') { $null = Merge-PreferencesGraphes -Comptes $prefsComptes -Identifiant $idP -Envoi (Get-ValeurConfig $qP 'graphes' $null) }
                            if ($nomsP -contains 'ronds') { $null = Set-PreferencesRonds -Comptes $prefsComptes -Identifiant $idP -Ronds $qP.ronds }
                            if ($nomsP -contains 'vues') { $null = Set-PreferencesVues -Comptes $prefsComptes -Identifiant $idP -Vues $qP.vues }   # (lot 178)
                            if ($nomsP -contains 'chiffres') { $null = Set-PreferencesChiffres -Comptes $prefsComptes -Identifiant $idP -Chiffres $qP.chiffres }   # (lot 188)
                            if ($nomsP -contains 'prenom') { $null = Set-PreferencesPrenom -Comptes $prefsComptes -Identifiant $idP -Prenom $qP.prenom }   # (lot 281)
                            $repP = [ordered]@{ ok = $true; enregistre = (Save-PreferencesComptes -Comptes $prefsComptes -Chemin $cheminPrefs) }
                        }
                    }
                }
                else { $repP = [ordered]@{ compte = [string]$session.nom; graphes = (Get-PreferencesGraphes -Comptes $prefsComptes -Identifiant $idP); ronds = (Get-PreferencesRonds -Comptes $prefsComptes -Identifiant $idP); vues = (Get-PreferencesVues -Comptes $prefsComptes -Identifiant $idP)
                    chiffres = (Get-PreferencesChiffres -Comptes $prefsComptes -Identifiant $idP)   # (lot 188)
                    prenom = (Get-PreferencesPrenom -Comptes $prefsComptes -Identifiant $idP) } }   # (lot 281) le prénom choisi pour l'accueil ('' = celui de l'annuaire)
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repP | ConvertTo-Json -Depth 6 -Compress))) -Type $typesMime['.json'] -Code $codeP
            }
            elseif ($chemin -eq '/api/notifications') {
                # (lot 148) les notifications au choix : lues par tous ceux qui voient Phare, changées par un compte
                # connecté (à son nom), pour tout le monde. Le canal (relais, webhook) n'y est pas : c'est config.json.
                $codeN = 200; $repN = $null
                if ($ctx.Request.HttpMethod -eq 'POST') {
                    if ($authActive -and -not $session) { $codeN = 401; $repN = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                    elseif ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt 65536) { $codeN = 413; $repN = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                    else {
                        $qN = $null; $lecteurN = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        try { $qN = $lecteurN.ReadToEnd() | ConvertFrom-Json } catch {} finally { $lecteurN.Close() }
                        if ($null -eq $qN) { $codeN = 400; $repN = [ordered]@{ ok = $false; erreur = 'envoi illisible' } }
                        else {
                            $rnN = Get-ReglesNotifPropres $qN
                            $rnN.modifie = [ordered]@{ par = $(if ($session) { [string]$session.nom } else { '' }); le = (Get-Date).ToString('o') }
                            $okN = Save-ReglesNotif -Regles $rnN -Chemin $cheminNotif
                            $Partage.ReglesNotif = $rnN | ConvertTo-Json -Depth 6 -Compress
                            $modesN = @{ coupe = 'coupées'; essai = "en essai vers $($rnN.adresseEssai)"; actif = 'actives' }
                            Add-JournalHttp "Notifications $($modesN[$rnN.mode]), $(@($rnN.regles).Count) sorte(s) d'alertes choisie(s)$(if ($session) { " — par $($session.nom)" })" 'Notifications'
                            $repN = [ordered]@{ ok = $true; enregistre = $okN; reglage = $rnN }
                        }
                    }
                }
                else {
                    # tels quels (JSON déjà sérialisé) : un aller-retour par ConvertFrom-Json changerait les dates en objets,
                    # et l'heure de l'essai ne serait plus la même chaîne que dans l'état
                    $rnS = [string]$Partage.ReglesNotif; if (-not $rnS) { $rnS = 'null' }
                    $esS = [string]$Partage.NotifEssai; if (-not $esS) { $esS = 'null' }
                    $etS = [string]$Partage.TeamsEssai; if (-not $etS) { $etS = 'null' }   # (lot 149)
                    $repN = '{"reglage":' + $rnS + ',"essai":' + $esS + ',"essaiTeams":' + $etS + '}'
                }
                $jsN = if ($repN -is [string]) { $repN } else { $repN | ConvertTo-Json -Depth 8 -Compress }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($jsN)) -Type $typesMime['.json'] -Code $codeN
            }
            elseif ($chemin -eq '/api/canal') {
                # (lot 149) LE CANAL DES NOTIFICATIONS, réglé depuis la page (relais SMTP, webhook Teams, résumé du matin).
                # Lu et changé par un compte connecté seulement ; les secrets (mot de passe SMTP, webhook) entrent par ici
                # mais n'en ressortent JAMAIS (Get-CanalPublic), ni au journal.
                $codeC = 200; $repC = $null
                if ($authActive -and -not $session) { $codeC = 401; $repC = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                elseif ($ctx.Request.HttpMethod -eq 'POST') {
                    if ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt 32768) { $codeC = 413; $repC = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                    else {
                        $qC = $null; $lecteurC = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        try { $qC = $lecteurC.ReadToEnd() | ConvertFrom-Json -DateKind String } catch {} finally { $lecteurC.Close() }
                        if ($null -eq $qC) { $codeC = 400; $repC = [ordered]@{ ok = $false; erreur = 'envoi illisible' } }
                        else {
                            $rC = Get-CanalPropre -Obj $qC -Ancien $canalCourant
                            if (@($rC.erreurs).Count) { $codeC = 400; $repC = [ordered]@{ ok = $false; erreur = (@($rC.erreurs) -join ' ; '); erreurs = @($rC.erreurs) } }
                            else {
                                $nC = $rC.canal
                                $nC.modifie = [ordered]@{ par = $(if ($session) { [string]$session.nom } else { '' }); le = (Get-Date).ToString('o') }
                                $okC = Save-Canal -Canal $nC -Chemin $cheminCanal
                                if (-not $okC) { $codeC = 500; $repC = [ordered]@{ ok = $false; erreur = "canal non enregistré (écriture de donnees/canal.json impossible)" } }
                                else {
                                    $canalCourant = $nC
                                    $Partage.Canal = $nC | ConvertTo-Json -Depth 6 -Compress
                                    # le journal dit ce qui a changé, jamais les secrets
                                    $mC = $nC.courriel
                                    $quoiC = if ($mC.serveur) { "relais $($mC.serveur):$($mC.port)$(if ($mC.tls) { ' STARTTLS' }), expéditeur $($mC.de), $(@($mC.destinataires).Count) destinataire(s)" } else { 'sans relais de courriel' }
                                    $nbHC = @(Get-ListeWebhooks ([string]$nC.teams.webhook)).Count; $nbHE = @(Get-ListeWebhooks ([string]$nC.teams.webhookEssai)).Count   # (lot 158)
                                    $quoiC += "$(if ($nbHC) { ", Teams réglé$(if ($nbHC -gt 1) { " ($nbHC canaux)" })" } else { ', sans Teams' })$(if ($nbHE) { ", Teams de test réglé$(if ($nbHE -gt 1) { " ($nbHE canaux)" })" }), résumé du matin $(if ($nC.resume.actif) { "à $($nC.resume.heure)" } else { 'coupé' })"
                                    if (@($rC.changes).Count) { $quoiC += ' ; ' + (@($rC.changes) -join ', ') }
                                    Add-JournalHttp "Canal des notifications : $quoiC$(if ($session) { " — par $($session.nom)" })" 'Notifications'
                                    $repC = [ordered]@{ ok = $true; canal = (Get-CanalPublic $nC) }
                                }
                            }
                        }
                    }
                }
                else { $repC = [ordered]@{ canal = (Get-CanalPublic $canalCourant) } }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repC | ConvertTo-Json -Depth 6 -Compress))) -Type $typesMime['.json'] -Code $codeC
            }
            elseif ($chemin -eq '/api/acces') {
                # (lot 155) LES ACCÈS AUX ÉQUIPEMENTS : communautés SNMP (plusieurs, essayées dans l'ordre, chaque équipement
                # retient la sienne), mots de passe de l'agent NSClient++ (idem), port de l'agent. Lus et changés par un compte
                # connecté seulement ; les secrets entrent ici et n'en ressortent JAMAIS (Get-AccesPublic : nom et longueur),
                # ni au journal (qui dit seulement le nom de ce qui change).
                $codeA = 200; $repA = $null
                if ($authActive -and -not $session) { $codeA = 401; $repA = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                elseif ($ctx.Request.HttpMethod -eq 'POST') {
                    if ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt 8192) { $codeA = 413; $repA = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                    else {
                        $qA = $null; $lecteurA = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        try { $qA = $lecteurA.ReadToEnd() | ConvertFrom-Json -DateKind String } catch {} finally { $lecteurA.Close() }
                        if ($null -eq $qA) { $codeA = 400; $repA = [ordered]@{ ok = $false; erreur = 'envoi illisible' } }
                        elseif ($qA.PSObject.Properties.Name -contains 'voir') {
                            # (lot 156, sa demande du 27/11 : « faut quand même se connecter avec nos comptes d'admin… un petit
                            # œil pour voir ce que c'est ») UNE valeur, à la demande d'un compte connecté, notée au journal à
                            # son nom — jamais la liste entière, jamais dans l'état ni dans le GET
                            $vT = [string]$qA.voir.type; $vI = [string]$qA.voir.id
                            $lstV = if ($vT -eq 'snmp') { @($accesCourant.snmp.communautes) } elseif ($vT -eq 'agent') { @($accesCourant.agent.motsDePasse) } else { @() }
                            $xV = @($lstV | Where-Object { $_ -and [string]$_.id -eq $vI })
                            if (-not $xV.Count) { $codeA = 400; $repA = [ordered]@{ ok = $false; erreur = 'introuvable (la liste a peut-être changé : rechargez)' } }
                            else {
                                $quoiV = if ($vT -eq 'snmp') { "communauté SNMP « $($xV[0].nom) » affichée" } else { "mot de passe NSClient++ « $($xV[0].nom) » affiché" }
                                Add-JournalHttp "Accès aux équipements : $quoiV$(if ($session) { " — par $($session.nom)" })" 'Phare'
                                $repA = [ordered]@{ ok = $true; valeur = [string]$xV[0].valeur }
                            }
                        }
                        else {
                            $rA = Get-AccesPropre -Obj $qA -Ancien $accesCourant
                            if (@($rA.erreurs).Count) { $codeA = 400; $repA = [ordered]@{ ok = $false; erreur = (@($rA.erreurs) -join ' ; '); erreurs = @($rA.erreurs) } }
                            elseif (-not @($rA.changes).Count) { $repA = [ordered]@{ ok = $true; acces = (Get-AccesPublic $accesCourant) } }
                            else {
                                $nA = $rA.acces
                                $nA.modifie = [ordered]@{ par = $(if ($session) { [string]$session.nom } else { '' }); le = (Get-Date).ToString('o') }
                                $okA = Save-Acces -Acces $nA -Chemin $cheminAcces
                                if (-not $okA) { $codeA = 500; $repA = [ordered]@{ ok = $false; erreur = 'accès non enregistrés (écriture de donnees/acces.json impossible)' } }
                                else {
                                    $accesCourant = $nA
                                    $Partage.Acces = $nA | ConvertTo-Json -Depth 6 -Compress
                                    Add-JournalHttp "Accès aux équipements : $(@($rA.changes) -join ', ')$(if ($session) { " — par $($session.nom)" })" 'Phare'
                                    $repA = [ordered]@{ ok = $true; acces = (Get-AccesPublic $nA) }
                                }
                            }
                        }
                    }
                }
                else { $repA = [ordered]@{ acces = (Get-AccesPublic $accesCourant) } }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repA | ConvertTo-Json -Depth 6 -Compress))) -Type $typesMime['.json'] -Code $codeA
            }
            elseif ($chemin -eq '/api/conservation') {
                # (lot 151) combien de temps Phare garde son journal et ses courbes, et le plafond du cache de la carte :
                # lus dans l'état (etat.conservation), changés ici par un compte connecté, à son nom
                $codeK = 200; $repK = $null
                if ($ctx.Request.HttpMethod -ne 'POST') { $repK = $conservationCourante }
                elseif ($authActive -and -not $session) { $codeK = 401; $repK = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                elseif ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt 4096) { $codeK = 413; $repK = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                else {
                    $qK = $null; $lecteurK = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                    try { $qK = $lecteurK.ReadToEnd() | ConvertFrom-Json -DateKind String } catch {} finally { $lecteurK.Close() }
                    if ($null -eq $qK) { $codeK = 400; $repK = [ordered]@{ ok = $false; erreur = 'envoi illisible' } }
                    else {
                        $rK = Get-ConservationPropre -Obj $qK -Ancien $conservationCourante
                        if (@($rK.erreurs).Count) { $codeK = 400; $repK = [ordered]@{ ok = $false; erreur = (@($rK.erreurs) -join ' ; ') } }
                        else {
                            $nK = $rK.conservation
                            $nK.modifie = [ordered]@{ par = $(if ($session) { [string]$session.nom } else { '' }); le = (Get-Date).ToString('o') }
                            if (-not (Save-Conservation -Conservation $nK -Chemin $cheminConservation)) { $codeK = 500; $repK = [ordered]@{ ok = $false; erreur = 'écriture de donnees/conservation.json impossible' } }
                            else {
                                $conservationCourante = $nK
                                $Partage.Conservation = $nK | ConvertTo-Json -Depth 4 -Compress
                                $jK = { param($n) if ([int]$n -eq 0) { 'sans limite' } else { "$n jours" } }
                                Add-JournalHttp "Conservation : journal $(& $jK $nK.journalJours), courbes $(& $jK $nK.historiqueJours), cache de la carte $($nK.tuilesMo) Mo$(if ($session) { " — par $($session.nom)" })" 'Phare'
                                $repK = [ordered]@{ ok = $true; conservation = $nK }
                            }
                        }
                    }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repK | ConvertTo-Json -Depth 4 -Compress))) -Type $typesMime['.json'] -Code $codeK
            }
            elseif ($ctx.Request.HttpMethod -eq 'POST' -and $chemin -eq '/api/commande') {
                $seqCmd = $null
                $lecteur = [IO.StreamReader]::new($ctx.Request.InputStream, $ctx.Request.ContentEncoding)
                $corpsReq = $lecteur.ReadToEnd(); $lecteur.Close()
                if ($corpsReq) {
                    $cmdObj = $null; try { $cmdObj = $corpsReq | ConvertFrom-Json } catch {}
                    if ($cmdObj -and [string](Get-ValeurConfig $cmdObj 'type' '') -ne 'journal') {
                        # Connecté : l'action est signée de l'identité vérifiée par
                        # l'annuaire, quoi que le navigateur ait envoyé dans « par ».
                        if ($session) { $cmdObj | Add-Member -NotePropertyName par -NotePropertyValue ([string]$session.nom) -Force }
                        # l'heure de réception : le collecteur mesure ce qu'elle a attendu (06/11)
                        $cmdObj | Add-Member -NotePropertyName recuTicks -NotePropertyValue ([DateTime]::UtcNow.Ticks) -Force
                        # (lot 185) son numéro : la page attend que l'état publié l'ait pris en compte (/api/cmd-faite)
                        $seqCmd = [long]$Partage.CmdSeq + 1; $Partage.CmdSeq = $seqCmd
                        $cmdObj | Add-Member -NotePropertyName seq -NotePropertyValue $seqCmd -Force
                        $Partage.Commandes.Enqueue(($cmdObj | ConvertTo-Json -Depth 6 -Compress))
                    }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($(if ($seqCmd) { '{"ok":true,"seq":' + $seqCmd + '}' } else { '{"ok":true}' }))) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/cmd-faite') {
                # (lot 185) quelques octets : jusqu'à quelle commande l'état publié est à jour, et son numéro de version
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes('{"faite":' + [long]$Partage.CmdFaite + ',"version":' + [long]$Partage.Version + '}')) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/switch') {
                # détail des ports d'un switch, servi à part pour ne pas alourdir l'inventaire
                $ipQ = [string]$ctx.Request.QueryString['ip']
                $j = if ($ipQ -and $Partage.Switchs.ContainsKey($ipQ)) { $Partage.Switchs[$ipQ] } else { '{}' }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($j)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/disposition') {
                # (lot 205) la disposition de la vue « Branchements » d'un bâtiment (?cle=…) : lue en GET ; en POST (compte connecté
                # quand la connexion est active), { cle, equipements: { ip: { x, y } }, baies: [ { id, nom, x, y, l, h } ] }
                $codeD = 200; $repD = $null
                if ($ctx.Request.HttpMethod -eq 'POST') {
                    if ($authActive -and -not $session) { $codeD = 401; $repD = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                    elseif ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt 262144) { $codeD = 413; $repD = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                    else {
                        $qD = $null; $lecteurD = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        try { $qD = $lecteurD.ReadToEnd() | ConvertFrom-Json } catch {} finally { $lecteurD.Close() }
                        $cleD = if ($qD) { [string]$qD.cle } else { '' }
                        if (-not (Test-CleDisposition $cleD)) { $codeD = 400; $repD = [ordered]@{ ok = $false; erreur = 'bâtiment illisible' } }
                        else {
                            $vD = ConvertTo-DispositionValide -Envoi $qD
                            if (-not $vD.ok) { $codeD = 400; $repD = [ordered]@{ ok = $false; erreur = $vD.erreur } }
                            else {
                                $parD = if ($session) { [string]$session.nom } else { "la page ($ipReq)" }
                                $nvD = $vD.disposition; $nvD.modifie = [ordered]@{ par = $parD; le = (Get-Date).ToString('o') }
                                # (ADRIA) l'ancienne disposition mise de côté avant d'être remplacée (une fois par quart d'heure, ou
                                # quand presque tout bouge d'un coup : la disposition automatique)
                                try { $null = Add-VersionDisposition -Racine $dossierVersionsDispo -Cle $cleD -Ancienne $dispositionBr.batiments[$cleD] -Nouvelle $nvD } catch {}
                                $dispositionBr.batiments[$cleD] = $nvD
                                if (Save-DispositionBranchements -Disposition $dispositionBr -Chemin $cheminDisposition) {
                                    Add-JournalHttp "Branchements de « $($cleD -replace '^bat:', '') » : disposition enregistrée ($(@($nvD.equipements.Keys).Count) équipements, $(@($nvD.baies).Count) baie(s)) (par $parD)"
                                    $repD = [ordered]@{ ok = $true; disposition = $nvD }
                                } else { $codeD = 500; $repD = [ordered]@{ ok = $false; erreur = 'écriture impossible' } }
                            }
                        }
                    }
                }
                else {
                    $cleD = [string]$ctx.Request.QueryString['cle']
                    if (-not (Test-CleDisposition $cleD)) { $codeD = 400; $repD = [ordered]@{ ok = $false; erreur = 'bâtiment illisible' } }
                    else {
                        $dD = $dispositionBr.batiments[$cleD]
                        $repD = [ordered]@{ ok = $true; cle = $cleD; disposition = $(if ($dD) { $dD } else { [ordered]@{ equipements = @{}; baies = @() } })
                            modifiable = [bool](-not $authActive -or $session) }
                    }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $repD -Depth 8 -Compress))) -Type $typesMime['.json'] -Code $codeD
            }
            elseif ($chemin -eq '/api/disposition/versions') {
                # (ADRIA, modification locale) les versions mises de côté d'une disposition (?cle=…), la plus récente d'abord
                $cleV = [string]$ctx.Request.QueryString['cle']; $codeV = 200
                $repV = if (-not (Test-CleDisposition $cleV)) { $codeV = 400; [ordered]@{ ok = $false; erreur = 'bâtiment illisible' } }
                        else { [ordered]@{ ok = $true; cle = $cleV; versions = @(Get-VersionsDisposition -Racine $dossierVersionsDispo -Cle $cleV) } }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $repV -Depth 5 -Compress))) -Type $typesMime['.json'] -Code $codeV
            }
            elseif ($ctx.Request.HttpMethod -eq 'POST' -and $chemin -eq '/api/disposition/restaurer') {
                # (ADRIA, modification locale) revenir à une version { cle, id } : la disposition en cours est d'abord mise de côté
                # (on peut donc revenir sur ce retour), la version devient la disposition de tous ; écrit au journal
                $codeR = 200; $repR = $null
                if ($authActive -and -not $session) { $codeR = 401; $repR = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                else {
                    $qR = $null; $lecteurR = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                    try { $qR = $lecteurR.ReadToEnd() | ConvertFrom-Json } catch {} finally { $lecteurR.Close() }
                    $cleR = if ($qR) { [string]$qR.cle } else { '' }; $idR = if ($qR) { [string]$qR.id } else { '' }
                    $verR = if (Test-CleDisposition $cleR) { Read-VersionDisposition -Racine $dossierVersionsDispo -Cle $cleR -Id $idR } else { $null }
                    if (-not $verR) { $codeR = 404; $repR = [ordered]@{ ok = $false; erreur = 'version introuvable' } }
                    else {
                        $vR = ConvertTo-DispositionValide -Envoi ([pscustomobject]@{ equipements = $verR.equipements; baies = @($verR.baies) })
                        if (-not $vR.ok) { $codeR = 400; $repR = [ordered]@{ ok = $false; erreur = $vR.erreur } }
                        else {
                            $parR = if ($session) { [string]$session.nom } else { "la page ($ipReq)" }
                            $nvR = $vR.disposition; $nvR.modifie = [ordered]@{ par = $parR; le = (Get-Date).ToString('o'); restaure = $idR }
                            try { $null = Add-VersionDisposition -Racine $dossierVersionsDispo -Cle $cleR -Ancienne $dispositionBr.batiments[$cleR] -Nouvelle $nvR -Forcer } catch {}
                            $dispositionBr.batiments[$cleR] = $nvR
                            if (Save-DispositionBranchements -Disposition $dispositionBr -Chemin $cheminDisposition) {
                                $quandR = if ($verR.modifie -and $verR.modifie.le) { try { ([datetime]$verR.modifie.le).ToString('dd/MM/yyyy HH:mm') } catch { [string]$verR.modifie.le } } else { $idR }
                                Add-JournalHttp "Branchements de « $($cleR -replace '^bat:', '') » : retour à la disposition du $quandR ($(@($nvR.equipements.Keys).Count) équipements) (par $parR)"
                                $repR = [ordered]@{ ok = $true; disposition = $nvR }
                            } else { $codeR = 500; $repR = [ordered]@{ ok = $false; erreur = 'écriture impossible' } }
                        }
                    }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $repR -Depth 8 -Compress))) -Type $typesMime['.json'] -Code $codeR
            }
            elseif ($chemin -eq '/api/hyperviseurs') {
                # (lot 251) la vue « Hyperviseurs » d'un datacenter : l'instantané du vCenter en GET ; en POST (compte connecté quand
                # la connexion est active), { vms: [ … ] } — un nouvel export CSV de l'onglet « VM » du vCenter, lu par la page
                $codeH = 200; $repH = $null
                if ($ctx.Request.HttpMethod -eq 'POST') {
                    if ($authActive -and -not $session) { $codeH = 401; $repH = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                    elseif ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt 1048576) { $codeH = 413; $repH = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                    else {
                        $qH = $null; $lecteurH = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                        try { $qH = $lecteurH.ReadToEnd() | ConvertFrom-Json } catch {} finally { $lecteurH.Close() }
                        $parH = if ($session) { [string]$session.nom } else { "la page ($ipReq)" }
                        $mH = Merge-ExportHyperviseurs -Actuel (Read-Hyperviseurs -Chemin $cheminHyperviseurs) -Envoi $qH -Par $parH
                        if (-not $mH.ok) { $codeH = 400; $repH = [ordered]@{ ok = $false; erreur = $mH.erreur } }
                        elseif (Save-Hyperviseurs -Donnees $mH.donnees -Chemin $cheminHyperviseurs) {
                            $nbOn = @($mH.donnees.vms | Where-Object { $_.on }).Count
                            Add-JournalHttp "Hyperviseurs : nouvel export du vCenter importé ($(@($mH.donnees.vms).Count) VM, dont $nbOn allumées) (par $parH)"
                            $repH = [ordered]@{ ok = $true; donnees = $mH.donnees; modifiable = $true }
                        } else { $codeH = 500; $repH = [ordered]@{ ok = $false; erreur = 'écriture impossible' } }
                    }
                }
                else {
                    $repH = [ordered]@{ ok = $true; donnees = (Read-Hyperviseurs -Chemin $cheminHyperviseurs); modifiable = [bool](-not $authActive -or $session) }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $repH -Depth 10 -Compress))) -Type $typesMime['.json'] -Code $codeH
            }
            elseif ($chemin -eq '/api/wifi-conformite') {
                # (lot 179) la conformité Wi-Fi des sites UniFi : le détail en GET ; en POST (compte connecté), le site modèle
                # ({ "modele": "01-DG" }, '' = la valeur la plus répandue) ou une relecture ({ "relire": true })
                $codeW = 200; $repW = $null
                if ($ctx.Request.HttpMethod -eq 'POST') {
                    if ($authActive -and -not $session) { $codeW = 401; $repW = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                    else {
                        $lW = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8); $qW = $null
                        try { $qW = $lW.ReadToEnd() | ConvertFrom-Json } catch {} finally { $lW.Close() }
                        $parW = if ($session) { [string]$session.nom } else { "la page ($ipReq)" }
                        if ($null -eq $qW) { $codeW = 400; $repW = [ordered]@{ ok = $false; erreur = 'envoi illisible' } }
                        elseif ([bool](Get-ValeurConfig $qW 'relire' $false)) { $Partage.WifiRelire = $true; $repW = [ordered]@{ ok = $true }; Add-JournalHttp "Conformité Wi-Fi : relecture du contrôleur demandée (par $parW)" }
                        elseif ($qW.PSObject.Properties.Name -contains 'attendu') {
                            # (lot 200, « quand il n'y a aucun site modèle, pouvoir choisir la valeur que je souhaite ») { "attendu": { "groupe",
                            # "nom", "valeur" } } : la valeur attendue d'un réglage — une valeur vue sur au moins un site ; '' : la plus répandue
                            $gA = [string]$qW.attendu.groupe; $nA = [string]$qW.attendu.nom; $vA = [string]$qW.attendu.valeur
                            $pA = $null; try { $pA = @(([string]$Partage.WifiConformite | ConvertFrom-Json).parametres | Where-Object { [string]$_.groupe -ceq $gA -and [string]$_.nom -ceq $nA })[0] } catch {}
                            if (-not $pA) { $codeW = 400; $repW = [ordered]@{ ok = $false; erreur = 'réglage inconnu' } }
                            elseif ($vA -and -not @($pA.valeurs | Where-Object { [string]$_.valeur -ceq $vA }).Count) { $codeW = 400; $repW = [ordered]@{ ok = $false; erreur = 'valeur jamais vue pour ce réglage' } }
                            else {
                                $attA = Read-AttendusWifi -Chemin $cheminWifiModeleP
                                if ($vA) { $attA["$gA|$nA"] = $vA } elseif ($attA.ContainsKey("$gA|$nA")) { $attA.Remove("$gA|$nA") }
                                Save-ModeleWifi -Chemin $cheminWifiModeleP -Site ([string]$Partage.WifiModele) -Par $parW -Suivis @(([string]$Partage.WifiSuivis) -split "`n" | Where-Object { $_ }) -Attendus $attA
                                $Partage.WifiAttendus = (ConvertTo-Json -InputObject $attA -Compress)
                                Add-JournalHttp "Conformité Wi-Fi : valeur attendue de « $nA » ($gA) : $(if ($vA) { "« $vA »" } else { 'la plus répandue' }) (par $parW)"
                                $repW = [ordered]@{ ok = $true }
                            }
                        }
                        elseif ($qW.PSObject.Properties.Name -contains 'suivis') {
                            # (lot 181) les réseaux Wi-Fi suivis ({ "suivis": ["FMT-WIFIINTERNE"] } ; [] = tous) : des réseaux que le contrôleur a
                            $sW = @(@($qW.suivis) | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Select-Object -Unique)
                            $ssidsW = @(); try { $ssidsW = @(([string]$Partage.WifiConformite | ConvertFrom-Json).ssids) } catch {}
                            $mauvais = @($sW | Where-Object { $_.Length -gt 64 -or $_ -match '[\x00-\x1f"\\<>]' -or ($ssidsW.Count -and $ssidsW -cnotcontains $_) })
                            if ($sW.Count -gt 40 -or $mauvais.Count) { $codeW = 400; $repW = [ordered]@{ ok = $false; erreur = 'réseau Wi-Fi inconnu du contrôleur' } }
                            else {
                                Save-ModeleWifi -Chemin $cheminWifiModeleP -Site ([string]$Partage.WifiModele) -Par $parW -Suivis $sW
                                $Partage.WifiSuivis = ($sW -join "`n")
                                Add-JournalHttp "Conformité Wi-Fi : réseaux suivis $(if ($sW.Count) { ($sW | ForEach-Object { "« $_ »" }) -join ', ' } else { '« tous »' }) (par $parW)"
                                $repW = [ordered]@{ ok = $true; suivis = $sW }
                            }
                        }
                        else {
                            $mW = ([string](Get-ValeurConfig $qW 'modele' '')).Trim()
                            $choixW = @(); try { $choixW = @(([string]$Partage.WifiConformite | ConvertFrom-Json).choix) } catch {}
                            if ($mW.Length -gt 80 -or $mW -match '[\x00-\x1f"\\<>]') { $codeW = 400; $repW = [ordered]@{ ok = $false; erreur = 'site modèle illisible' } }
                            elseif ($mW -and $choixW.Count -and $mW -cnotin $choixW) { $codeW = 400; $repW = [ordered]@{ ok = $false; erreur = "site « $mW » inconnu du contrôleur" } }
                            else {
                                Save-ModeleWifi -Chemin $cheminWifiModeleP -Site $mW -Par $parW -Suivis @(([string]$Partage.WifiSuivis) -split "`n" | Where-Object { $_ })
                                $Partage.WifiModele = $mW
                                Add-JournalHttp "Conformité Wi-Fi : site modèle « $(if ($mW) { $mW } else { 'valeur la plus répandue' }) » (par $parW)"
                                $repW = [ordered]@{ ok = $true; modele = $mW }
                            }
                        }
                    }
                    # (lot 202, « un énorme décalage entre le clic et le site ») le collecteur, réveillé tout de suite (une commande sans effet) :
                    # il refait le calcul au tour qui part aussitôt, au lieu d'attendre la fin de sa pause
                    if ($repW -and $repW.ok) { try { $Partage.Commandes.Enqueue('{"type":"reveil"}') } catch {} }
                    Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repW | ConvertTo-Json -Compress))) -Type $typesMime['.json'] -Code $codeW
                }
                else { Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes([string]$Partage.WifiConformite)) -Type $typesMime['.json'] }
            }
            elseif ($chemin -eq '/api/taches/cadence') {
                # (ADRIA, 09/12) la fréquence d'une tâche, changée depuis Réglages › Tâches planifiées par un compte connecté, à
                # son nom : { id, sec } ou { id, defaut: true } (retour à la fréquence d'origine). Bornes : Cadences.ps1
                $codeC = 200; $repC = $null
                if ($ctx.Request.HttpMethod -ne 'POST') { $codeC = 405; $repC = [ordered]@{ ok = $false; erreur = 'POST attendu' } }
                elseif ($authActive -and -not $session) { $codeC = 401; $repC = [ordered]@{ ok = $false; erreur = 'connexion requise' } }
                elseif ($ctx.Request.ContentLength64 -lt 0 -or $ctx.Request.ContentLength64 -gt 1024) { $codeC = 413; $repC = [ordered]@{ ok = $false; erreur = 'envoi sans longueur ou trop gros' } }
                else {
                    $qC = $null; $lecteurC = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                    try { $qC = $lecteurC.ReadToEnd() | ConvertFrom-Json -DateKind String } catch {} finally { $lecteurC.Close() }
                    $defC = if ($qC) { Get-DefCadence ([string]$qC.id) } else { $null }
                    if ($null -eq $qC) { $codeC = 400; $repC = [ordered]@{ ok = $false; erreur = 'envoi illisible' } }
                    elseif (-not $defC) { $codeC = 400; $repC = [ordered]@{ ok = $false; erreur = 'tâche inconnue' } }
                    else {
                        $parDefautC = ($qC.PSObject.Properties.Name -contains 'defaut') -and $qC.defaut -eq $true
                        $errC = if ($parDefautC) { '' } else { Test-Cadence -Id $defC.id -Sec $qC.sec }
                        if ($errC) { $codeC = 400; $repC = [ordered]@{ ok = $false; erreur = $errC } }
                        else {
                            # ce qu'elle était, d'après la page publiée par la collecte
                            $avantC = 0
                            try { foreach ($gC in @(([string]$Partage.Taches | ConvertFrom-Json).groupes)) { foreach ($tC in @($gC.taches)) { if ([string]$tC.id -eq $defC.id -and $tC.cadence) { $avantC = [int]$tC.cadence.sec } } } } catch {}
                            $nC = Read-Cadences -Chemin $cheminCadences
                            if ($parDefautC) { $nC.Remove($defC.id) } else { $nC[$defC.id] = [int]$qC.sec }
                            $parC = if ($session) { [string]$session.nom } else { '' }
                            if (-not (Save-Cadences -Chemin $cheminCadences -Cadences $nC -Par $parC)) { $codeC = 500; $repC = [ordered]@{ ok = $false; erreur = 'écriture de donnees/cadences.json impossible' } }
                            else {
                                $Partage.Cadences = ConvertTo-CadencesTexte $nC
                                $quoiC = if ($parDefautC) { 'revient à sa fréquence d''origine' } else { Format-Cadence ([int]$qC.sec) }
                                Add-JournalHttp "Tâches planifiées : « $($defC.nom) » $quoiC$(if ($avantC) { " (au lieu de $(Format-DureeCadence $avantC) entre deux passages)" })$(if ($parC) { " — par $parC" })" 'Phare'
                                $repC = [ordered]@{ ok = $true; id = $defC.id; sec = $(if ($parDefautC) { $null } else { [int]$qC.sec }) }
                            }
                        }
                    }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes(($repC | ConvertTo-Json -Depth 3 -Compress))) -Type $typesMime['.json'] -Code $codeC
            }
            elseif ($chemin -eq '/api/taches') {
                # (lot 178) Réglages › Tâches planifiées : l'hôte Docker (crontab, services), les serveurs DHCP, les travaux de Phare
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes([string]$Partage.Taches)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/bibliotheques') {
                # (lot 175) les bibliothèques de chaque conteneur et leurs failles connues (onglet Sécurité › Conteneurs)
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes([string]$Partage.Bibliotheques)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/prises-bornes') {
                # les prises des bornes Wi-Fi, pour le BPDU Guard (onglet Sécurité)
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes([string]$Partage.PrisesBornes)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/ports-bpdu') {
                # toutes les prises des switchs, pour le BPDU Guard (onglet Sécurité, 05/11)
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes([string]$Partage.PortsBpdu)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/glpi-absents') {
                # les ordinateurs de GLPI que Phare n'a jamais vus (12/11), calculés par la
                # collecte à chaque lecture de GLPI ; la télé (lecture libre) ne les reçoit pas
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes([string]$Partage.GlpiAbsents)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/resume-matin') {
                # l'aperçu du résumé du matin (05/11), calculé par la collecte
                $jR = if ($Partage.ResumeMatin) { [string]$Partage.ResumeMatin } else { '{}' }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($jR)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/etat') {
                $corps = [Text.Encoding]::UTF8.GetBytes($Partage.Etat)
                Send-Reponse -Contexte $ctx -Corps $corps -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/machines') {
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($Partage.Machines)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/plan') {
                # les machines d'un site (son plan), gardées tant que l'inventaire ne change pas
                $cidrQ = [string]$ctx.Request.QueryString['cidr']
                $clePlan = "$($Partage.MachinesVersion)|$cidrQ"
                if (-not $cachePlans.ContainsKey($clePlan)) {
                    if ($cachePlans.Count -gt 60) { $cachePlans.Clear() }
                    $jPlan = '[]'
                    try { $jPlan = [PhareJson]::MachinesDuSite([string]$Partage.Machines, $cidrQ) } catch {}
                    $cachePlans[$clePlan] = $jPlan
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($cachePlans[$clePlan])) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/reseau') {
                $cidr = $ctx.Request.QueryString['cidr']
                $j = if ($cidr -and $Partage.Reseaux.ContainsKey($cidr)) { $Partage.Reseaux[$cidr] } else { '{}' }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($j)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/export') {
                $lignes = Get-InventaireCsv -Json $Partage.Machines
                $texte = ($lignes -join "`r`n") + "`r`n"
                $corps = [byte[]](@([Text.Encoding]::UTF8.GetPreamble()) + @([Text.Encoding]::UTF8.GetBytes($texte)))
                $nomFichier = 'phare-inventaire-' + (Get-Date).ToString('yyyy-MM-dd') + '.csv'
                $ctx.Response.AddHeader('Content-Disposition', "attachment; filename=`"$nomFichier`"")
                Send-Reponse -Contexte $ctx -Corps $corps -Type 'text/csv; charset=utf-8'
            }
            elseif ($chemin -eq '/api/impressions') {
                # (ADRIA, 16/12) les impressions d'une imprimante par personne (Impressions.ps1), pour sa fiche. Des données sur
                # des personnes : connecté seulement, même quand la lecture sans session est permise (lectureProtegee à faux)
                if ($authActive -and -not $session) { Send-Reponse -Contexte $ctx -Corps $json401 -Type $typesMime['.json'] -Code 401 }
                else {
                    $jI = '{"trouve":false}'
                    try {
                        $perI = [string]$ctx.Request.QueryString['periode']; if ($perI -notin @('semaine', 'mois', 'an')) { $perI = 'mois' }
                        $rI = Get-ImpressionsImprimante -Dossier $dossierImpressions -Ip ([string]$ctx.Request.QueryString['ip']) -Periode $perI
                        $jI = $rI | ConvertTo-Json -Depth 5 -Compress
                    } catch { $jI = '{"trouve":false,"erreur":"impressions illisibles"}' }
                    Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($jI)) -Type $typesMime['.json']
                }
            }
            elseif ($chemin -eq '/api/historique') {
                # Séries temporelles d'une machine (?ip=) ou du parc entier (?parc=1).
                # La clé est validée dans Get-CheminHistorique : rien venant de
                # l'URL ne doit pouvoir désigner un fichier hors du dossier.
                $j = '{"points":[]}'
                try {
                    $dh = [string]$Partage.Historique
                    $per = [string]$ctx.Request.QueryString['periode']
                    $jours = switch ($per) { 'semaine' { 7 } 'mois' { 30 } 'an' { 365 } default { 1 } }
                    $depuis = [long]([datetimeoffset]::UtcNow.ToUnixTimeSeconds()) - ($jours * 86400)
                    $cle = if ($ctx.Request.QueryString['parc']) { '_parc' } else { [string]$ctx.Request.QueryString['ip'] }
                    if ($dh -and $cle) {
                        $pts = @(Get-PointsHistorique -Dossier $dh -Cle $cle -Depuis $depuis -MaxPoints 300)
                        # tableau de tableaux : compact à transporter, direct à tracer
                        $j = ([ordered]@{ cle = $cle; periode = $per; jours = $jours; points = $pts } | ConvertTo-Json -Depth 4 -Compress)
                    }
                } catch { $j = '{"points":[],"erreur":"historique illisible"}' }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($j)) -Type $typesMime['.json']
            }
            elseif ($chemin -eq '/api/incidents') {
                # Historique des incidents et disponibilité (Incidents.ps1 : cache et
                # lecture incrémentale du journal). Les paramètres de l'URL ne
                # servent qu'à filtrer du texte, jamais à désigner un fichier.
                # (lot 186) 5,5 s mesurés en production, sous le fil web qui sert UNE requête à la fois : tout Phare attendait
                # (clics, relectures, télé), à chaque appel de l'accueil, d'une fiche ou d'une ligne d'alerte. C'est l'OUVRIER WEB
                # qui le calcule et répond lui-même ; le fil web passe aussitôt à la requête suivante. À défaut : ici, comme avant.
                $delegue = $false
                if ($ouvrierWeb -and $ouvrierWeb.async.IsCompleted) {
                    try { $ouvrierWeb.ps.Dispose(); $ouvrierWeb.rs.Dispose() } catch {}
                    $ouvrierWeb = $null; $ouvrierWebRelances++
                    if ($ouvrierWebRelances -le 3) { try { $ouvrierWeb = & $nouvelOuvrierWeb } catch { $ouvrierWeb = $null } }
                }
                if ($ouvrierWeb) { try { $ouvrierWeb.file.Add(@{ ctx = $ctx }); $delegue = $true } catch { $delegue = $false } }
                if (-not $delegue) {
                    . $calculIncidents
                    Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($j)) -Type $typesMime['.json']
                }
            }
            elseif ($chemin -eq '/api/geocoder') {
                # Adresse → coordonnées, par le géocodeur de l'IGN (Géoplateforme,
                # Base Adresse Nationale). Interrogé ici et non par la page : le
                # navigateur n'appelle jamais internet, seul le serveur le peut.
                # Recherche orientée vers le Finistère, cinq propositions au plus.
                $j = '{"resultats":[]}'
                $texteG = ([string]$ctx.Request.QueryString['q']).Trim()
                # (lot 241, « déplacer les sites à la souris sur la carte pour les mettre vraiment sur le bâtiment, et que tu
                # m'adaptes l'adresse ») le sens inverse : l'adresse la plus proche d'un point posé à la main (?lon=&lat=)
                $lonG = 0.0; $latG = 0.0
                $inverse = [double]::TryParse([string]$ctx.Request.QueryString['lon'], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$lonG) -and
                    [double]::TryParse([string]$ctx.Request.QueryString['lat'], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$latG) -and
                    $lonG -ge -5.5 -and $lonG -le 9.6 -and $latG -ge 41 -and $latG -le 51.2
                if ($inverse) {
                    try {
                        $j = & {
                            Set-StrictMode -Off
                            $inv = [Globalization.CultureInfo]::InvariantCulture
                            $url = 'https://data.geopf.fr/geocodage/reverse?limit=3&index=address&lon=' + $lonG.ToString($inv) + '&lat=' + $latG.ToString($inv)
                            $rep = Invoke-RestMethod -Uri $url -TimeoutSec 6
                            $res = @(foreach ($f in @($rep.features)) {
                                    if (-not $f -or -not $f.geometry) { continue }
                                    [ordered]@{
                                        libelle = [string]$f.properties.label; commune = [string]$f.properties.city; codePostal = [string]$f.properties.postcode
                                        precision = [string]$f.properties.type; distance = $(if ($null -ne $f.properties.distance) { [math]::Round([double]$f.properties.distance) } else { $null })
                                        lon = [double]$f.geometry.coordinates[0]; lat = [double]$f.geometry.coordinates[1]
                                    }
                                })
                            [ordered]@{ resultats = $res } | ConvertTo-Json -Depth 4 -Compress
                        }
                    } catch { $j = '{"resultats":[],"erreur":"Le géocodeur de l''IGN ne répond pas : la position est gardée sans adresse."}' }
                }
                elseif ($texteG.Length -ge 3 -and $texteG.Length -le 200) {
                    try {
                        $j = & {
                            Set-StrictMode -Off   # réponse d'un tiers : des champs peuvent manquer
                            $url = 'https://data.geopf.fr/geocodage/search?limit=5&autocomplete=1&lat=48.2&lon=-4.1&q=' + [uri]::EscapeDataString($texteG)
                            $rep = Invoke-RestMethod -Uri $url -TimeoutSec 6
                            $res = @(foreach ($f in @($rep.features)) {
                                    if (-not $f -or -not $f.geometry) { continue }
                                    [ordered]@{
                                        libelle = [string]$f.properties.label; commune = [string]$f.properties.city; codePostal = [string]$f.properties.postcode
                                        precision = [string]$f.properties.type; score = [math]::Round([double]$f.properties.score, 2)
                                        lon = [double]$f.geometry.coordinates[0]; lat = [double]$f.geometry.coordinates[1]
                                    }
                                })
                            [ordered]@{ resultats = $res } | ConvertTo-Json -Depth 4 -Compress
                        }
                    } catch { $j = '{"resultats":[],"erreur":"Le géocodeur de l''IGN ne répond pas : choisissez la commune."}' }
                }
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($j)) -Type $typesMime['.json']
            }
            elseif ($chemin.StartsWith('/api/tuile/')) {
                # répondue en tâche de fond (Tuiles.ps1) : la boucle ne l'attend pas
                $tu = Get-TuileDemandee -Chemin $chemin -DossierCache $dossierTuiles
                if ($null -eq $tu) { Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes('hors zone')) -Code 404 }
                else { [PhareTuiles]::Servir($ctx, $tu.url, $tu.chemin, $tu.type) }
            }
            elseif ($chemin -eq '/api/sante') {
                # la mémoire du processus, pour suivre de l'extérieur qu'elle reste stable
                # (02/11) : le tas .NET, ce qui y est fragmenté, ce qui est engagé, et
                # la mémoire juste après le dernier ménage (toutes les 10 minutes)
                $gi = [GC]::GetGCMemoryInfo()
                $s = @{ version = $Partage.Version; phare = [string]$Partage.VersionPhare.numero; battement = $Partage.Battement.ToString('o'); erreur = $Partage.Erreur; collecte = $job.State
                    memoireMo = [math]::Round([Environment]::WorkingSet / 1MB); tasMo = [math]::Round($gi.HeapSizeBytes / 1MB)
                    fragmenteMo = [math]::Round($gi.FragmentedBytes / 1MB); engageMo = [math]::Round($gi.TotalCommittedBytes / 1MB)
                    apresMenageMo = $Partage.MemoireApresMenage; espacesExecution = @(Get-Runspace).Count
                    fils = [System.Diagnostics.Process]::GetCurrentProcess().Threads.Count
                    # (06/11) la durée du dernier tour de collecte et ses étapes lentes,
                    # le plus long des 10 dernières minutes ; ce qu'a mis la dernière
                    # commande de l'interface, de sa réception à la fin de son traitement
                    tour = $Partage.Tour; tourLent = $Partage.TourLent
                    commande = $Partage.DerniereCommande; commandeLente = $Partage.CommandeLente
                    requeteLente = $Partage.RequeteLente   # (lot 186)
                    # (10/11) la dernière salve du ping de surveillance : sa durée, et le
                    # nombre de salves dérangées (temps de réponse non retenus) depuis le démarrage
                    ping = $Partage.Ping
                    # (lot 117) les baux DHCP reçus : le nombre d'adresses, et par serveur l'heure du dernier envoi
                    dhcp = $Partage.Dhcp
                    # (lot 118) les versions lues dans les conteneurs, et celles à risque
                    versionsConteneurs = $Partage.VersionsConteneurs; bibliotheques = $Partage.BibliothequesResume
                    meteo = $Partage.Meteo } | ConvertTo-Json -Depth 4   # (lot 281) le temps qu'il fait : dernière lecture, code, raison d'un raté
                Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes($s)) -Type $typesMime['.json']
            }
            else {
                $rel = if ($chemin -eq '/') { 'index.html' } else { $chemin.TrimStart('/') }
                $fichier = Join-Path $dossierWeb $rel
                $complet = [IO.Path]::GetFullPath($fichier)
                if (-not $complet.StartsWith([IO.Path]::GetFullPath($dossierWeb))) {
                    Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes('403')) -Code 403
                }
                elseif (Test-Path -LiteralPath $complet -PathType Leaf) {
                    $ext = [IO.Path]::GetExtension($complet).ToLowerInvariant()
                    $type = if ($typesMime.ContainsKey($ext)) { $typesMime[$ext] } else { 'application/octet-stream' }
                    Send-Reponse -Contexte $ctx -Corps ([IO.File]::ReadAllBytes($complet)) -Type $type
                }
                else {
                    Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes('Introuvable')) -Code 404
                }
            }
        }
        catch {
            try { Send-Reponse -Contexte $ctx -Corps ([Text.Encoding]::UTF8.GetBytes("Erreur : $($_.Exception.Message)")) -Code 500 } catch { }
        }
        # (lot 186) une requête lente fait attendre toutes les autres (clics compris) : la plus lente des 10 dernières minutes,
        # dans /api/sante (requeteLente) — de quoi savoir s'il faut en déporter une
        try {
            $msReq = [int]$chronoReq.ElapsedMilliseconds
            if ($msReq -ge 250) {
                $lenteR = $Partage.RequeteLente
                if (-not $lenteR -or $msReq -ge [int]$lenteR.ms -or ((Get-Date) - [datetime]$lenteR.le).TotalMinutes -ge 10) { $Partage.RequeteLente = [ordered]@{ chemin = [string]$chemin; ms = $msReq; le = (Get-Date).ToString('o') } }
            }
        } catch {}
    }
}
finally {
    $Partage.Arret = $true
    if ($ecouteur.IsListening) { $ecouteur.Stop() }
    $ecouteur.Close()
    Start-Sleep -Milliseconds 300
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    Write-Host "Phare arrêté." -ForegroundColor DarkGray
}
# (lot 171) l'assistant de premier démarrage est terminé : Phare repart avec ses réglages. Dans un conteneur, Docker le
# relance (restart: unless-stopped) ; sinon, il se relance lui-même avec les mêmes paramètres.
if ($script:RedemarrerApresInstallation) {
    Write-Host "Premier démarrage terminé : Phare redémarre avec ses réglages." -ForegroundColor Cyan
    if (-not ([IO.File]::Exists('/.dockerenv') -or $env:container)) {
        $argsR = @('-NoProfile', '-File', $PSCommandPath, '-Port', [string]$Port); if ($Ecoute) { $argsR += @('-Ecoute', $Ecoute) }; if ($Ouvrir) { $argsR += '-Ouvrir' }; if ($Demo) { $argsR += '-Demo' }
        if ($env:PHARE_RELANCE_CACHEE -eq '1') { Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $argsR -WindowStyle Hidden | Out-Null }
        else { Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $argsR | Out-Null }
    }
    exit 0
}

