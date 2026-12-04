# LA DÉMONSTRATION (lot 197, 01/12/2026, sa demande : « une démo propre, avec des faux serveurs, PC, switchs, bornes,
# une fausse alerte au bout d'un moment, une fausse pop-up télé, et des faux sites — la démo reprenait des sites de la
# Fondation »).
#
# Rien de vrai :
#   - une organisation inventée (Association Horizon), douze sites aux noms inventés, posés dans des communes du
#     Finistère (le fond de carte de l'accueil), et une salle serveurs ;
#   - un parc d'environ 150 équipements en 10.20.x : serveurs, postes, switchs, bornes Wi-Fi, routeurs, imprimantes,
#     onduleur. Ils ne sont JAMAIS sondés : le verrou de la démonstration (PHARE_DEMO, en tête de chaque fonction
#     réseau du moteur) refuse toute adresse hors de la boucle locale, et la surveillance comme les mesures les écartent
#     (etatSource = 'demo') ;
#   - des mesures qui vivent (processeur, mémoire, débits, clients Wi-Fi suivent l'heure de la journée), et 24 heures
#     d'historique posées au premier lancement : les courbes des fiches sont pleines d'emblée ;
#   - un SCÉNARIO de 20 minutes, qui recommence : à +1 min le serveur de fichiers ne répond plus (l'alerte se confirme
#     trois minutes plus tard, la télé ouvre sa fenêtre « serveur HS »), il revient à +8 min ; à +10 min un site entier
#     se tait (« site coupé », fenêtre de la télé), il revient à +15 min. Les vraies alertes, le vrai journal, la vraie
#     fenêtre de la télé s'en déclenchent, par le chemin ordinaire.
# La configuration du dossier (config.json) n'est pas suivie en démonstration : ni courriel, ni Teams, ni GLPI, ni
# annuaire, ni écoute hors de ce poste — une démo lancée par erreur dans un dossier de production n'envoie rien à
# personne (Get-ConfigDemo). Les données vivent à part, dans donnees-demo/.

$script:DEMO_ORGANISATION = [ordered]@{ nom = 'Association Horizon'; sigle = 'AH' }
$script:DEMO_SITES = @(
    # (lot 220, « il me faudrait dans la démo un schéma comme on fait là ») le Siège montre tout ce que fait la vue
    # « Branchements » : 3 switchs (dont un qui n'alimente rien), 6 bornes PoE à la suite, un NAS en agrégat, une box usagers
    [ordered]@{ n = 1;  code = 'BRE'; nom = 'Siège Brest';                commune = 'Brest';             switchs = 3; bornes = 6; postes = 12; impr = 2 }
    [ordered]@{ n = 2;  code = 'MOR'; nom = 'Agence de Morlaix';          commune = 'Morlaix';           switchs = 1; bornes = 2; postes = 7;  impr = 1 }
    [ordered]@{ n = 3;  code = 'LAN'; nom = 'Foyer Les Mouettes';         commune = 'Landerneau';        switchs = 1; bornes = 3; postes = 6;  impr = 1 }
    [ordered]@{ n = 4;  code = 'CHA'; nom = 'Maison Ker Avel';            commune = 'Châteaulin';        switchs = 1; bornes = 2; postes = 5;  impr = 1 }
    [ordered]@{ n = 5;  code = 'AUD'; nom = 'Atelier du Port';            commune = 'Audierne';          switchs = 1; bornes = 1; postes = 5;  impr = 1 }
    [ordered]@{ n = 6;  code = 'FOU'; nom = 'Résidence Les Hortensias';   commune = 'Fouesnant';         switchs = 2; bornes = 4; postes = 6;  impr = 1 }
    [ordered]@{ n = 7;  code = 'QPL'; nom = 'Antenne de Quimperlé';       commune = 'Quimperlé';         switchs = 1; bornes = 1; postes = 4;  impr = 1 }
    [ordered]@{ n = 8;  code = 'HUE'; nom = 'Centre de jour Huelgoat';    commune = 'Huelgoat';          switchs = 1; bornes = 2; postes = 5;  impr = 1 }
    [ordered]@{ n = 9;  code = 'CRO'; nom = 'Plateforme de Crozon';       commune = 'Crozon';            switchs = 1; bornes = 1; postes = 4;  impr = 1 }
    [ordered]@{ n = 10; code = 'PLA'; nom = "Service mobile Pont-l'Abbé"; commune = "Pont-l'Abbé";       switchs = 1; bornes = 1; postes = 3;  impr = 0 }
    [ordered]@{ n = 11; code = 'REN'; nom = 'Maison des Familles';        commune = 'Saint-Renan';       switchs = 1; bornes = 2; postes = 6;  impr = 1 }
    [ordered]@{ n = 12; code = 'SPL'; nom = 'Accueil de nuit Saint-Pol';  commune = 'Saint-Pol-de-Léon'; switchs = 1; bornes = 1; postes = 4;  impr = 1 }
)
$script:DEMO_SALLE = [ordered]@{ n = 254; code = 'SRV'; nom = 'Salle serveurs'; commune = 'Brest' }
$script:DEMO_SITE_COUPE = 5   # l'Atelier du Port : le site que le scénario coupe
$script:DEMO_CYCLE_SEC = 1200
# les serveurs de la salle : fin d'adresse, nom, type, système, mémoire (Go), processeur (charge de base, %), disques
# (lettre, taille Go, occupation %), ports ouverts, rôles
$script:DEMO_SERVEURS = @(
    [ordered]@{ o = 10; nom = 'AD-01';          type = 'Controleur de domaine'; os = 'Windows Server 2022 Standard'; ram = 16;  cpu = 9;  disques = @(,@('C:', 120, 47)); ports = @(53, 88, 135, 389, 445, 636, 3389); roles = @('Annuaire', 'DNS') }
    [ordered]@{ o = 11; nom = 'AD-02';          type = 'Controleur de domaine'; os = 'Windows Server 2022 Standard'; ram = 16;  cpu = 7;  disques = @(,@('C:', 120, 44)); ports = @(53, 88, 135, 389, 445, 636, 3389); roles = @('Annuaire', 'DNS') }
    [ordered]@{ o = 12; nom = 'SRV-FICHIERS';   type = 'Serveur Windows';       os = 'Windows Server 2022 Standard'; ram = 32;  cpu = 14; disques = @(@('C:', 120, 52), @('D:', 4000, 68)); ports = @(135, 445, 3389); roles = @('Fichiers'); role = 'fichiers' }
    [ordered]@{ o = 13; nom = 'SRV-APPLI';      type = 'Serveur Windows';       os = 'Windows Server 2019 Standard'; ram = 24;  cpu = 31; disques = @(,@('C:', 200, 61)); ports = @(135, 443, 445, 3389); roles = @('Logiciel métier') }
    [ordered]@{ o = 14; nom = 'SRV-SQL';        type = 'Base de donnees';       os = 'Windows Server 2022 Standard'; ram = 64;  cpu = 22; disques = @(@('C:', 150, 39), @('E:', 1000, 57)); ports = @(135, 445, 1433, 3389); roles = @('SQL Server') }
    [ordered]@{ o = 15; nom = 'SRV-SAUVEGARDE'; type = 'Serveur Windows';       os = 'Windows Server 2022 Standard'; ram = 32;  cpu = 11; disques = @(@('C:', 120, 41), @('D:', 8000, 92)); ports = @(135, 445, 3389, 9392); roles = @('Sauvegarde') }
    [ordered]@{ o = 16; nom = 'SRV-IMPRESSION'; type = 'Serveur Windows';       os = 'Windows Server 2019 Standard'; ram = 8;   cpu = 6;  disques = @(,@('C:', 100, 58)); ports = @(135, 445, 515, 631, 3389); roles = @('Impression') }
    [ordered]@{ o = 17; nom = 'SRV-INTRANET';   type = 'Serveur Linux';         os = 'Debian 12';                    ram = 8;   cpu = 12; disques = @(,@('/', 80, 46)); ports = @(22, 80, 443); roles = @('Intranet') }
    [ordered]@{ o = 20; nom = 'HV-01';          type = 'Hyperviseur';           os = 'Proxmox VE 8.2';               ram = 256; cpu = 38; disques = @(,@('local', 900, 63)); ports = @(22, 443, 8006); roles = @('Hyperviseur') }
    [ordered]@{ o = 21; nom = 'HV-02';          type = 'Hyperviseur';           os = 'Proxmox VE 8.2';               ram = 256; cpu = 33; disques = @(,@('local', 900, 58)); ports = @(22, 443, 8006); roles = @('Hyperviseur') }
)
$script:DEMO_PRENOMS = @('Anne', 'Yann', 'Katell', 'Erwan', 'Gaëlle', 'Loïc', 'Maëlle', 'Ronan', 'Solenn', 'Tanguy', 'Nolwenn', 'Gwenaël', 'Morgane', 'Brieuc', 'Enora', 'Malo')
$script:DEMO_FAMILLES = @('Le Gall', 'Kervella', 'Morvan', 'Le Bihan', 'Guivarc''h', 'Le Roux', 'Tanguy', 'Quéméner', 'Le Goff', 'Cariou', 'Jézéquel', 'Le Floch', 'Péron', 'Abgrall')

# un bruit DÉTERMINISTE dans [0 ; 1[ : la même clé et le même instant donnent la même valeur — l'historique posé au premier
# lancement et les mesures vivantes racontent la même journée
function Get-BruitDemo {
    param([string]$Cle, [long]$T = 0)
    [uint32]$h = 2166136261
    foreach ($c in ("$Cle|$T").ToCharArray()) { $h = [uint32](([uint64]($h -bxor [uint32][char]$c) * 16777619) % 4294967296) }
    return ($h % 100000) / 100000.0
}
# l'activité de la journée, de 0,15 la nuit à 1 en milieu d'après-midi (7 h → 19 h), plus calme le week-end
function Get-ActiviteDemo {
    param([datetime]$Moment)
    $h = $Moment.Hour + $Moment.Minute / 60.0
    $a = if ($h -lt 7 -or $h -ge 19) { 0.15 } else { 0.15 + 0.85 * [math]::Sin([math]::PI * ($h - 7) / 12) }
    if ($Moment.DayOfWeek -in @([DayOfWeek]::Saturday, [DayOfWeek]::Sunday)) { $a = [math]::Min($a, 0.35) }
    return $a
}

# --- la configuration : celle du dossier, assainie (rien ne part, rien n'écoute au-dehors) ---
function Get-ConfigDemo {
    param($Config)
    $c = $Config | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $poser = { param($o, [string]$k, $v) $o | Add-Member -NotePropertyName $k -NotePropertyValue $v -Force }
    $a = { param([string]$k) ($c.PSObject.Properties.Name -contains $k) -and $c.$k }
    & $poser $c 'organisation' ([pscustomobject]@{ nom = $script:DEMO_ORGANISATION.nom; sigle = $script:DEMO_ORGANISATION.sigle })
    foreach ($k in 'courriel', 'teams', 'resumeMatin', 'glpi', 'auth', 'unifi', 'traps') { if (& $a $k) { & $poser $c.$k 'actif' $false } }
    if (& $a 'glpi') { & $poser $c.glpi 'inventaire' $false }
    if (& $a 'annuaire') { & $poser $c.annuaire 'serveurs' @(); & $poser $c.annuaire 'motDePasse' '' }
    if (& $a 'agent') { & $poser $c.agent 'motDePasse' '' }
    if (& $a 'alertes') { & $poser $c.alertes 'snmpCommunaute' '' }
    & $poser $c 'cibles' @()
    & $poser $c 'datacenters' @()
    foreach ($k in 'ecoute', 'reseau') { if ($c.PSObject.Properties.Name -contains $k) { $c.PSObject.Properties.Remove($k) } }
    if ((& $a 'decouverte') -and ($c.decouverte.PSObject.Properties.Name -contains 'planification') -and $c.decouverte.planification) { & $poser $c.decouverte.planification 'sousReseaux' @() }
    return $c
}

# --- le profil réseau de la démonstration : routeur en .254, switchs de .240 (le maître) à .249, lien des sites à 100 Mb/s ---
function Get-ProfilDemo {
    $p = New-ProfilReseauNeutre
    $p.source = 'démonstration'
    $p.routeurs.dernierOctet = 254; $p.routeurs.lienMbps = 100
    $p.switchs = [ordered]@{ debut = 240; fin = 249 }
    $p.zonesServeurs = @('10.20.254.0/24')
    $p.noms.lieuTele = "l'accueil du Siège"; $p.noms.serveurPhare = 'PHARE-DEMO'
    return $p
}

# --- l'inventaire (ce que l'annuaire donnerait) : les sites inventés ---
function Get-SitesDemo {
    $l = [System.Collections.Generic.List[object]]::new()
    foreach ($s in $script:DEMO_SITES) { $l.Add([pscustomobject]@{ code = ('{0:00}' -f $s.n); nom = $s.nom; cidr = "10.20.$($s.n).0/24"; type = 'site'; note = "Site $($s.nom)" }) }
    $l.Add([pscustomobject]@{ code = '254'; nom = $script:DEMO_SALLE.nom; cidr = '10.20.254.0/24'; type = 'serveurs'; note = 'Salle serveurs du Siège' })
    return $l
}
# la commune de chaque site, pour la carte de l'accueil (cidr -> commune)
function Get-CommunesDemo {
    $c = [ordered]@{}
    foreach ($s in $script:DEMO_SITES) { $c["10.20.$($s.n).0/24"] = $s.commune }
    $c['10.20.254.0/24'] = $script:DEMO_SALLE.commune
    return $c
}

# --- le parc ---
function New-EnregDemo {
    param([string]$Ip, [string]$Nom, [string]$Type, $Site, [int[]]$Ports, [bool]$Surveille, [string]$Oui, [string]$Fabricant, [hashtable]$Demo, [datetime]$Maintenant)
    $o = [int]($Ip.Split('.')[3]); $s = [int]($Ip.Split('.')[2])
    $cidr = "10.20.$s.0/24"
    $mac = ($Oui + (':{0:x2}:{1:x2}:{2:x2}' -f (($s * 7) % 256), (($o * 13 + $s) % 256), (($o * 31 + 7) % 256))).ToLowerInvariant()
    $r = [ordered]@{
        ip = $Ip; nom = $Nom; type = $Type; site = [string]$Site.nom; cidr = $cidr; siteCidr = $cidr
        services = @($Ports | ForEach-Object { [ordered]@{ port = $_; nom = $(if ($script:SERVICES_PORT -and $script:SERVICES_PORT.ContainsKey($_)) { [string]$script:SERVICES_PORT[$_] } else { "$_" }) } })
        etat = 'ok'; ms = 2; premierVu = $Maintenant.AddDays(-(90 + ($o % 40))).ToString('o'); dernierVu = $Maintenant.ToString('o')
        surveille = $Surveille; niveau = 'ok'; etatSource = 'demo'
        mac = $mac; fabricant = $Fabricant
        demo = $Demo
    }
    return $r
}
function New-ParcDemo {
    param([datetime]$Maintenant = (Get-Date))
    $parc = [ordered]@{}
    $salle = $script:DEMO_SALLE
    $iso = $Maintenant.ToString('o')
    # la salle serveurs : serveurs, NAS, onduleur, son switch
    foreach ($sv in $script:DEMO_SERVEURS) {
        $ip = "10.20.254.$($sv.o)"
        $r = New-EnregDemo -Ip $ip -Nom $sv.nom -Type $sv.type -Site $salle -Ports $sv.ports -Surveille $true -Oui '00:15:5d' -Fabricant 'Microsoft Corporation' -Demo @{ genre = 'serveur'; site = 254; role = [string]$sv.role; cpu = $sv.cpu; ram = $sv.ram } -Maintenant $Maintenant
        if ($sv.type -eq 'Hyperviseur') { $r.mac = $r.mac -replace '^00:15:5d', 'b4:96:91'; $r.fabricant = 'Dell Inc.' }
        if ($sv.type -eq 'Serveur Linux') { $r.mac = $r.mac -replace '^00:15:5d', '52:54:00'; $r.fabricant = 'QEMU' }
        $r.roles = @($sv.roles)
        $r.metriques = [ordered]@{ disponible = $true; source = $(if ($sv.type -match 'Linux|Hyperviseur') { 'snmp' } else { 'agent' }); erreur = $null; os = $sv.os; version = $null; build = $null
            uptimeSec = 0; ramTotaleOctets = [double]$sv.ram * 1GB; ramUtiliseeOctets = 0.0; ramPct = 0; cpuPct = 0; cpuNom = $null; nbCoeurs = $null; fabricant = $null; modele = $null
            disques = @(foreach ($d in $sv.disques) { $t = [double]$d[1] * 1GB; $libre = $t * (100 - $d[2]) / 100; [ordered]@{ lettre = [string]$d[0]; totalOctets = $t; libreOctets = $libre; tailleGo = [double]$d[1]; libreGo = [math]::Round($libre / 1GB, 1); pctLibre = [int](100 - $d[2]) } }) }
        $r.mesureA = $iso; $r.mesureOk = $iso; $r.metriquesTentees = $true
        $r.demo.disques = @(foreach ($d in $sv.disques) { [double]$d[2] })
        $parc[$ip] = $r
    }
    $nas = New-EnregDemo -Ip '10.20.254.40' -Nom 'NAS-01' -Type 'NAS / stockage' -Site $salle -Ports @(22, 80, 443, 445, 5000) -Surveille $true -Oui '00:11:32' -Fabricant 'Synology Incorporated' -Demo @{ genre = 'nas'; site = 254 } -Maintenant $Maintenant
    $nas.identite = [ordered]@{ produit = 'Synology RS1221+'; confiance = 'certain'; preuves = @('SNMP : description donnée par l''équipement'); fabricant = 'Synology' }
    $nas.snmp = [ordered]@{ atteignable = $true; source = 'snmp'; erreur = $null; sysName = 'NAS-01'; sysDescr = 'Linux NAS-01 4.4.302+ #72806 SMP x86_64'; sysLocation = 'Salle serveurs'; uptimeSec = 0; nbPorts = 4; portsActifs = 2 }
    $parc['10.20.254.40'] = $nas
    $ond = New-EnregDemo -Ip '10.20.254.250' -Nom 'OND-SALLE' -Type 'Onduleur' -Site $salle -Ports @(80, 161) -Surveille $true -Oui '00:c0:b7' -Fabricant 'American Power Conversion' -Demo @{ genre = 'onduleur'; site = 254 } -Maintenant $Maintenant
    $ond.identite = [ordered]@{ produit = 'APC Smart-UPS SRT 3000'; confiance = 'certain'; preuves = @('SNMP : description donnée par l''équipement'); fabricant = 'APC' }
    $ond.snmp = [ordered]@{ atteignable = $true; source = 'snmp'; erreur = $null; sysName = 'OND-SALLE'; sysDescr = 'APC Web/SNMP Management Card (MB:v4.1.0 PF:v7.0.6 AOS:v7.0.6 APP:v7.0.6)'; sysLocation = 'Salle serveurs'; uptimeSec = 0
        onduleur = [ordered]@{ chargePct = 100; autonomieMin = 42; surBatterie = $false; chargeSortiePct = 34; tensionEntreeV = 231; temperatureC = 24 } }
    $parc['10.20.254.250'] = $ond
    $parc['10.20.254.240'] = New-SwitchDemo -Ip '10.20.254.240' -Nom 'SW-CŒUR' -Site $salle -Maitre $false -Ports 26 -Maintenant $Maintenant
    $parc['10.20.254.254'] = New-RouteurDemo -Site $salle -Maintenant $Maintenant
    # (lot 205) la salle câblée sur SW-CŒUR : la vue « Branchements » y tire un câble par équipement de baie
    $coeur = $parc['10.20.254.240']; $pS = 2
    foreach ($ipS in @($parc.Keys | Where-Object { $_ -like '10.20.254.*' -and $_ -ne '10.20.254.240' } | Sort-Object { [version]$_ })) {
        $rS = $parc[$ipS]; $porte = if ($rS.type -eq 'Routeur') { 24 } else { $pS++; $pS }
        $rS.branchement = [ordered]@{ switch = $coeur.nom; switchIp = $coeur.ip; port = [string]$porte; alias = $(if ($rS.type -eq 'Routeur') { 'Routeur' } else { '' }); partage = 1; vitesse = 1000; vu = $iso; cache = $false; source = 'demo' }
    }
    $coeur.demo.portRouteur = 24

    # les sites
    $i = 0
    foreach ($s in $script:DEMO_SITES) {
        $i++
        $n = $s.n
        $parc["10.20.$n.254"] = New-RouteurDemo -Site $s -Maintenant $Maintenant
        $sws = @()
        for ($k = 0; $k -lt $s.switchs; $k++) {
            $ipS = "10.20.$n.$(240 + $k)"
            $parc[$ipS] = New-SwitchDemo -Ip $ipS -Nom ('SW-{0}-{1:00}' -f $s.code, ($k + 1)) -Site $s -Maitre ($k -eq 0) -Ports $(if ($k -eq 0 -and $s.postes -gt 8) { 26 } elseif ($n -eq 1 -and $k -eq 1) { 26 } else { 10 }) -Maintenant $Maintenant
            $sws += $parc[$ipS]
        }
        $modeles = @('U6-Pro', 'U7-Pro', 'U6-Lite', 'U6-LR')
        for ($k = 0; $k -lt $s.bornes; $k++) {
            $ipB = "10.20.$n.$(200 + $k)"
            $mod = $modeles[($n + $k) % $modeles.Count]
            $b = New-EnregDemo -Ip $ipB -Nom ('AP-{0}-{1:00}' -f $s.code, ($k + 1)) -Type 'Borne Wi-Fi' -Site $s -Ports @(22, 8080) -Surveille $true -Oui 'f4:92:bf' -Fabricant 'Ubiquiti Inc' -Demo @{ genre = 'borne'; site = $n; clients = 6 + (($n * 5 + $k * 3) % 14) } -Maintenant $Maintenant
            $b.identite = [ordered]@{ produit = "Ubiquiti UniFi $mod"; confiance = 'certain'; preuves = @("Contrôleur UniFi : modèle $mod"); fabricant = 'Ubiquiti' }
            # (lot 220) au Siège, les bornes sur le second switch, prises 2 à 7 à la suite : la vue les regroupe en une carte
            $sw = if ($n -eq 1 -and $sws.Count -gt 1) { $sws[1] } else { $sws[$k % $sws.Count] }
            $b.unifi = [ordered]@{ modele = $mod; code = $mod; typeUnifi = 'uap'; version = '6.6.77'; etat = 'connecte'; repondEncore = $false; derriere = 0; site = $s.nom
                clients = 0; cpuPct = 6.0; memPct = 41.0; temperatureC = $null; surchauffe = $false; uplinkMac = $sw.mac; uplinkPort = (2 + $k); vu = $iso; vuLe = $iso
                uplinkVitesse = 1000; uplinkMax = $(if ($mod -eq 'U7-Pro') { 2500 } else { 1000 }); uplinkType = 'wire'; uplinkNom = $sw.nom; uplinkBas = 0; uplinkHaut = 0
                poeW = [math]::Round(7.5 + (($n + $k) % 5) * 1.1, 1); satisfaction = 97; radios = @(); majDisponible = $false }
            $b.branchement = [ordered]@{ switch = $sw.nom; switchIp = $sw.ip; port = [string](2 + $k); alias = "Borne $($b.nom)"; partage = 1; vitesse = 1000; vu = $iso; cache = $false; source = 'demo' }
            $sw.demo.bornes += 1
            $parc[$ipB] = $b
        }
        for ($k = 0; $k -lt $s.impr; $k++) {
            $ipI = "10.20.$n.$(100 + $k)"
            $im = New-EnregDemo -Ip $ipI -Nom ('IMP-{0}-{1:00}' -f $s.code, ($k + 1)) -Type 'Imprimante' -Site $s -Ports @(80, 443, 515, 631, 9100) -Surveille $true -Oui '00:26:73' -Fabricant 'Ricoh Company, Ltd.' -Demo @{ genre = 'imprimante'; site = $n } -Maintenant $Maintenant
            $bas = ($n -eq 3 -and $k -eq 0)
            $conso = @(
                [ordered]@{ index = '1.1'; nom = 'Toner noir'; type = 'Toner'; recepteur = $false; pct = $(if ($bas) { 6 } else { 30 + ($n * 7) % 60 }); couleur = 'noir'; etat = $(if ($bas) { 'bas' } else { 'ok' }) }
                [ordered]@{ index = '1.2'; nom = 'Toner cyan'; type = 'Toner'; recepteur = $false; pct = 25 + ($n * 11) % 70; couleur = 'cyan'; etat = 'ok' }
                [ordered]@{ index = '1.3'; nom = 'Toner magenta'; type = 'Toner'; recepteur = $false; pct = 20 + ($n * 13) % 75; couleur = 'magenta'; etat = 'ok' }
                [ordered]@{ index = '1.4'; nom = 'Toner jaune'; type = 'Toner'; recepteur = $false; pct = 35 + ($n * 17) % 60; couleur = 'jaune'; etat = 'ok' }
            )
            $plusBas = @($conso | Sort-Object { [int]$_.pct } | Select-Object -First 1)[0]
            $im.identite = [ordered]@{ produit = 'Ricoh IM C3000'; confiance = 'certain'; preuves = @('SNMP : description donnée par l''équipement'); fabricant = 'Ricoh' }
            $im.imprimante = [ordered]@{ modele = 'RICOH IM C3000'; serie = ('3{0:D9}' -f ($n * 1000 + $k)); pages = 18000 + $n * 3170 + $k * 911; etat = $(if ($bas) { 'Prête · toner noir presque vide' } else { 'Prête' })
                erreurs = @(); codesErreurs = @(); alertes = @(); plusBas = $plusBas; nbBas = $(if ($bas) { 1 } else { 0 }); consommables = $conso; printerMib = $true; communauteParDefaut = $false; version = '1.12'; lu = $iso }
            $im.branchement = [ordered]@{ switch = $sws[0].nom; switchIp = $sws[0].ip; port = [string](8 - $k); alias = ''; partage = 1; vitesse = 1000; vu = $iso; cache = $false; source = 'demo' }
            $parc[$ipI] = $im
        }
        for ($k = 0; $k -lt $s.postes; $k++) {
            $ipP = "10.20.$n.$(10 + $k)"
            $nomP = 'PC-{0}-{1:000}' -f $s.code, ($k + 1)
            $p = New-EnregDemo -Ip $ipP -Nom $nomP -Type 'Poste Windows' -Site $s -Ports @(135, 139, 445) -Surveille $false -Oui '3c:52:82' -Fabricant 'HP Inc.' -Demo @{ genre = 'poste'; site = $n; eteint = ((($n * 7 + $k * 5) % 9) -eq 0) } -Maintenant $Maintenant
            $pr = $script:DEMO_PRENOMS[($n * 3 + $k) % $script:DEMO_PRENOMS.Count]; $fa = $script:DEMO_FAMILLES[($n * 5 + $k * 2) % $script:DEMO_FAMILLES.Count]
            $p.glpi = [ordered]@{ id = 1000 + $n * 50 + $k; os = $(if ($k % 4 -eq 3) { 'Windows 10 Entreprise' } else { 'Windows 11 Entreprise' }); osVersion = $(if ($k % 4 -eq 3) { '22H2' } else { '24H2' })
                modele = $(if ($k % 3 -eq 0) { 'HP EliteBook 840 G9' } else { 'HP EliteDesk 800 G6' }); fabricant = 'HP'; serie = ('5CG{0:D7}' -f ($n * 100 + $k)); ramMo = 16384; coeurs = 8
                utilisateur = ('{0}.{1}' -f $pr.Substring(0, 1).ToLowerInvariant(), ($fa -replace "[^A-Za-zÀ-ÿ]", '').ToLowerInvariant()); inventaire = $Maintenant.AddDays(-($k % 6)).ToString('o'); vu = $iso; typeGlpi = 'Computer' }
            if ($p.demo.eteint) { $p.etat = 'injoignable'; $p.ms = -1; $p.dernierVu = $Maintenant.AddHours(-(14 + $k)).ToString('o') }
            $sw = if ($n -eq 1) { $sws[$k % 2] } else { $sws[$k % $sws.Count] }   # (lot 220) au Siège, sur les deux switchs de 26 prises
            $portP = if ($n -eq 1) { 10 + [math]::Floor($k / 2) } else { 10 + $k }   # (lot 220) au Siège : prises 10 à 15, l'agrégat (19-20) et la box (23) restent libres
            $p.branchement = [ordered]@{ switch = $sw.nom; switchIp = $sw.ip; port = [string]$portP; alias = ''; partage = 1; vitesse = 1000; vu = $iso; cache = $false; source = 'demo' }
            $parc[$ipP] = $p
        }
        # le routeur, branché sur la dernière prise cuivre du switch maître
        $m = $sws[0]
        $parc["10.20.$n.254"].branchement = [ordered]@{ switch = $m.nom; switchIp = $m.ip; port = [string]$m.demo.portRouteur; alias = 'Routeur'; partage = 1; vitesse = 1000; vu = $iso; cache = $false; source = 'demo' }
        # un second switch : derrière le maître
        if ($sws.Count -gt 1) { $sws[1].branchement = [ordered]@{ switch = $m.nom; switchIp = $m.ip; port = $(if ([int]$m.demo.ports -gt 10) { '25' } else { [string]([int]$m.demo.ports - 1) }); alias = 'Liaison ' + $sws[1].nom; partage = 12; vitesse = 1000; vu = $iso; cache = $false; source = 'demo' } }
        # (lot 220) un troisième switch, derrière le second (sa prise 9), où rien d'autre n'est branché au schéma
        if ($sws.Count -gt 2) { $sws[2].branchement = [ordered]@{ switch = $sws[1].nom; switchIp = $sws[1].ip; port = '9'; alias = 'Liaison ' + $sws[2].nom; partage = 4; vitesse = 1000; vu = $iso; cache = $false; source = 'demo' } }
        # (lot 220) au Siège : un NAS en agrégat sur les prises 19 et 20 du switch maître (voir Get-DetailSwitchDemo)
        if ($n -eq 1) {
            $nasB = New-EnregDemo -Ip "10.20.$n.40" -Nom 'NAS-BRE' -Type 'NAS / stockage' -Site $s -Ports @(22, 80, 443, 445, 5000) -Surveille $true -Oui '00:11:32' -Fabricant 'Synology Incorporated' -Demo @{ genre = 'nas'; site = $n } -Maintenant $Maintenant
            $nasB.identite = [ordered]@{ produit = 'Synology DS923+'; confiance = 'certain'; preuves = @('SNMP : description donnée par l''équipement'); fabricant = 'Synology' }
            $nasB.snmp = [ordered]@{ atteignable = $true; source = 'snmp'; erreur = $null; sysName = 'NAS-BRE'; sysDescr = 'Linux NAS-BRE 4.4.302+ #72806 SMP x86_64'; sysLocation = 'Siège Brest'; uptimeSec = 0; nbPorts = 4; portsActifs = 2 }
            $nasB.branchement = [ordered]@{ switch = $m.nom; switchIp = $m.ip; port = '19'; alias = 'NAS (agrégat)'; partage = 1; vitesse = 1000; vu = $iso; cache = $false; source = 'demo' }
            $parc[$nasB.ip] = $nasB
        }
    }
    # quelques machines suivies de près, d'emblée (le suivi rapproché de l'accueil)
    foreach ($ipE in '10.20.254.12', '10.20.1.240', '10.20.6.200', '10.20.254.250') { if ($parc.Contains($ipE)) { $parc[$ipE].epingle = $true } }
    return $parc
}
function New-SwitchDemo {
    param([string]$Ip, [string]$Nom, $Site, [bool]$Maitre, [int]$Ports, [datetime]$Maintenant)
    $n = [int]$Ip.Split('.')[2]
    $sw = New-EnregDemo -Ip $Ip -Nom $Nom -Type 'Equipement reseau' -Site $Site -Ports @(22, 80, 161) -Surveille $true -Oui '94:60:d5' -Fabricant 'Hewlett Packard Enterprise' -Demo @{ genre = 'switch'; site = $n; maitre = $Maitre; ports = $Ports; bornes = 0; portRouteur = $(if ($Ports -gt 10) { 24 } else { 8 }) } -Maintenant $Maintenant
    $sw.roleReseau = $(if ($Maitre) { 'maitre' } else { 'switch' })
    $mod = if ($Ports -gt 10) { 'HPE OfficeConnect 1920S 24G 2SFP PPoE+ (JL385A)' } else { 'HPE OfficeConnect 1920S 8G PPoE+ (JL383A)' }
    $sw.identite = [ordered]@{ produit = $mod; confiance = 'certain'; preuves = @('SNMP : description donnée par l''équipement'); fabricant = 'HPE' }
    $sw.snmp = [ordered]@{ atteignable = $true; source = 'snmp'; erreur = $null; sysName = $Nom; sysDescr = "$mod, PD.02.22"; sysLocation = [string]$Site.nom; uptimeSec = 0; nbPorts = $Ports; portsActifs = 0 }
    $sw.poe = [ordered]@{ budgetW = $(if ($Ports -gt 10) { 185 } else { 65 }); consoW = 0.0; portsAlimentes = @() }
    $sw.portsResume = [ordered]@{ lu = $Maintenant.ToString('o'); ports = $Ports; actifs = 0; enErreur = 0; caches = 0; voisins = 0; macs = 0; uplinkKbps = $null; uplinkNom = ''; uplinkVitesse = $null }
    return $sw
}
function New-RouteurDemo {
    param($Site, [datetime]$Maintenant)
    $ip = "10.20.$($Site.n).254"
    $r = New-EnregDemo -Ip $ip -Nom ('RTR-{0}' -f $Site.code) -Type 'Routeur' -Site $Site -Ports @(22, 443) -Surveille $true -Oui '00:1e:7a' -Fabricant 'Cisco Systems, Inc' -Demo @{ genre = 'routeur'; site = [int]$Site.n } -Maintenant $Maintenant
    $r.roleReseau = 'routeur'
    $r.identite = [ordered]@{ produit = 'Cisco ISR 1100'; confiance = 'indice'; preuves = @('Adressage : la fin .254 de chaque site'); fabricant = 'Cisco' }
    return $r
}

# --- le scénario : 20 minutes, qui recommencent ---
function Get-ScenarioDemo {
    param([datetime]$Maintenant = (Get-Date))
    $debut = $Maintenant
    try { if ($env:PHARE_DEMO_DEBUT) { $debut = [datetime]::Parse($env:PHARE_DEMO_DEBUT, [Globalization.CultureInfo]::InvariantCulture) } } catch {}
    $t = [math]::Max(0, ($Maintenant - $debut).TotalSeconds) % $script:DEMO_CYCLE_SEC
    return @{ t = $t; serveurHs = ($t -ge 60 -and $t -lt 480); siteCoupe = ($t -ge 600 -and $t -lt 900) }
}

# les mesures d'un équipement à un instant donné (les mêmes pour l'historique posé et pour le direct)
function Get-MesuresDemo {
    param($Rec, [datetime]$Moment)
    $b = $Rec.demo; $ip = [string]$Rec.ip
    $tm = [long][math]::Floor(([datetimeoffset]$Moment).ToUnixTimeSeconds() / 300)   # une valeur par tranche de 5 minutes
    $act = Get-ActiviteDemo $Moment
    $z = Get-BruitDemo $ip $tm
    $m = @{}
    switch ([string]$b.genre) {
        'serveur' {
            $m.cpu = [int][math]::Min(97, [math]::Round([double]$b.cpu * (0.45 + 0.9 * $act) + $z * 9))
            $m.ram = [int][math]::Min(95, [math]::Round(48 + ([double]$b.cpu % 23) + $act * 12 + $z * 4))
            $m.disques = @($b.disques | ForEach-Object { [double]$_ })
        }
        'switch' {
            $m.actifs = [int][math]::Round([math]::Max(2, [int]$b.ports * (0.35 + 0.45 * $act)))
            $m.uplink = [int][math]::Round((800 + 52000 * $act) * (0.7 + 0.6 * $z))                    # kb/s
            $m.entrant = [int][math]::Round((900 + 64000 * $act) * (0.75 + 0.5 * $z) * $(if ([int]$b.site -eq 1) { 1.25 } else { 0.55 }))
            $m.sortant = [int][math]::Round($m.entrant * (0.12 + 0.1 * (Get-BruitDemo "$ip|s" $tm)))
            $m.poe = [math]::Round(4.0 + 8.2 * [int]$b.bornes + 3.5 * $act + $z * 2, 1)
        }
        'borne' {
            $m.clients = [int][math]::Max(0, [math]::Round([double]$b.clients * (0.1 + 0.95 * $act) + ($z - 0.5) * 3))
            $m.satisfaction = [int](92 + [math]::Round($z * 7))
            $m.bas = [int][math]::Round(150 + $m.clients * (180 + 420 * $z)); $m.haut = [int][math]::Round($m.bas * 0.16)
        }
        'onduleur' { $m.sortie = [int](30 + [math]::Round($act * 6 + $z * 3)); $m.temp = [int](23 + [math]::Round($z * 2)) }
    }
    $m.latence = [int](1 + [math]::Round($z * 3) + $(if ([int]$b.site -ne 254 -and [string]$b.genre -ne 'poste') { 9 } else { 0 }))
    return $m
}

# --- à chaque tour : l'état et les mesures du moment ; rend les changements d'état (le journal) ---
function Update-ParcDemo {
    param($Hotes, [datetime]$Maintenant = (Get-Date), $Switchs = $null, [datetime]$Debut = (Get-Date))
    $sc = Get-ScenarioDemo -Maintenant $Maintenant
    $iso = $Maintenant.ToString('o')
    $up = [math]::Max(0, ($Maintenant - $Debut).TotalSeconds)
    $changes = [System.Collections.Generic.List[object]]::new()
    foreach ($r in @($Hotes.Values)) {
        if (-not $r.Contains('demo') -or -not $r.demo -or [string]$r.etatSource -ne 'demo') { continue }
        $b = $r.demo
        $bas = ($sc.serveurHs -and [string]$b.role -eq 'fichiers') -or ($sc.siteCoupe -and [int]$b.site -eq $script:DEMO_SITE_COUPE)
        $voulu = if ($bas -or $b.eteint) { 'injoignable' } else { 'ok' }
        if ([string]$r.etat -ne $voulu) { $changes.Add(@{ ip = [string]$r.ip; nom = [string]$r.nom; de = [string]$r.etat; vers = $voulu; type = [string]$r.type; site = [string]$r.site }); $r.etat = $voulu }
        if ($voulu -ne 'ok') { $r.ms = -1; continue }
        $m = Get-MesuresDemo -Rec $r -Moment $Maintenant
        $r.dernierVu = $iso; $r.ms = $m.latence
        $jours = 24 + (([int]$r.ip.Split('.')[3] * 7) % 120)   # depuis quand il tourne
        switch ([string]$b.genre) {
            'serveur' {
                $mt = $r.metriques
                $mt.cpuPct = $m.cpu; $mt.ramPct = $m.ram; $mt.ramUtiliseeOctets = [double]$mt.ramTotaleOctets * $m.ram / 100
                $mt.uptimeSec = [int]($jours * 86400 + $up)
                $r.mesureA = $iso; $r.mesureOk = $iso
            }
            'switch' {
                $r.snmp.uptimeSec = [int]($jours * 86400 + $up); $r.snmp.portsActifs = $m.actifs
                $pr = $r.portsResume
                $pr.lu = $iso; $pr.actifs = $m.actifs; $pr.macs = $m.actifs + 3
                if ($b.maitre) {
                    $pr.routeurPort = [string]$b.portRouteur; $pr.routeurKbpsIn = $m.entrant; $pr.routeurKbpsOut = $m.sortant; $pr.routeurLienMbps = 100.0
                    $pr.uplinkKbps = $null; $pr.uplinkNom = ''; $pr.uplinkVitesse = $null
                } else { $pr.uplinkKbps = $m.uplink; $pr.uplinkNom = '25'; $pr.uplinkVitesse = 1000 }
                $r.poe.consoW = $m.poe; $r.poe.portsAlimentes = @(2..([math]::Max(2, 1 + [int]$b.bornes)))
                if ($Switchs) { $Switchs[[string]$r.ip] = (Get-DetailSwitchDemo -Rec $r -Hotes $Hotes -Mesures $m | ConvertTo-Json -Depth 6 -Compress) }
            }
            'borne' {
                $u = $r.unifi
                $u.clients = $m.clients; $u.satisfaction = $m.satisfaction; $u.uplinkBas = $m.bas; $u.uplinkHaut = $m.haut; $u.vu = $iso; $u.vuLe = $iso
                $u.cpuPct = [double](4 + $m.clients % 9); $u.memPct = [double](38 + $m.clients % 7)
            }
            'onduleur' { $r.snmp.uptimeSec = [int]($jours * 86400 + $up); $r.snmp.onduleur.chargeSortiePct = $m.sortie; $r.snmp.onduleur.temperatureC = $m.temp }
            'nas' { $r.snmp.uptimeSec = [int]($jours * 86400 + $up) }
        }
    }
    return $changes
}

# le détail d'un switch, tel que la fiche le lit (/api/switch) : ses prises, qui est branché où, PoE, débits
function Get-DetailSwitchDemo {
    param($Rec, $Hotes, $Mesures)
    $b = $Rec.demo; $ip = [string]$Rec.ip
    $parPort = @{}
    foreach ($h in @($Hotes.Values)) {
        if (-not $h.Contains('branchement') -or -not $h.branchement -or [string]$h.branchement.switchIp -ne $ip) { continue }
        $k = [string]$h.branchement.port
        if (-not $parPort.ContainsKey($k)) { $parPort[$k] = [System.Collections.Generic.List[object]]::new() }
        $parPort[$k].Add($h)
    }
    # (lot 205) les voisins LLDP : le maître voit son secondaire (sa prise montante), le secondaire voit le maître
    $voisins = [System.Collections.Generic.List[object]]::new()
    foreach ($o in @($Hotes.Values)) {
        if (-not $o.Contains('demo') -or -not $o.demo -or [string]$o.demo.genre -ne 'switch' -or [string]$o.ip -eq $ip -or [int]$o.demo.site -ne [int]$b.site) { continue }
        if ($o.Contains('branchement') -and $o.branchement -and [string]$o.branchement.switchIp -eq $ip) { $voisins.Add([ordered]@{ ifIndex = [int]$o.branchement.port; ip = [string]$o.ip; mac = [string]$o.mac; nom = [string]$o.nom; portDistant = [string]$o.demo.ports }) }
        elseif ($Rec.Contains('branchement') -and $Rec.branchement -and [string]$Rec.branchement.switchIp -eq [string]$o.ip) { $voisins.Add([ordered]@{ ifIndex = [int]$b.ports; ip = [string]$o.ip; mac = [string]$o.mac; nom = [string]$o.nom; portDistant = [string]$Rec.branchement.port }) }
    }
    $ports = [System.Collections.Generic.List[object]]::new()
    for ($i = 1; $i -le [int]$b.ports; $i++) {
        $k = [string]$i; $sur = if ($parPort.ContainsKey($k)) { @($parPort[$k]) } else { @() }
        $vivant = @($sur | Where-Object { [string]$_.etat -eq 'ok' })
        $montante = (-not $b.maitre -and $i -eq [int]$b.ports) -or ($b.maitre -and [int]$b.ports -gt 10 -and $i -eq 25) -or ($b.maitre -and [int]$b.ports -le 10 -and $i -eq [int]$b.ports - 1 -and @($parPort[[string]$i]).Count)
        # (lot 220) au Siège : le NAS en agrégat sur les prises 19 et 20 du maître, la box usagers seule sur la 23
        $siege = ($b.maitre -and [int]$b.site -eq 1)
        $agr = ($siege -and $i -in 19, 20); $box = ($siege -and $i -eq 23)
        $versSwitch = @($sur | Where-Object { [string]$_.type -eq 'Equipement reseau' }).Count -gt 0
        $up = ($vivant.Count -gt 0) -or $montante -or $agr -or $box -or (($i * 7 + [int]$b.site) % 5 -eq 0 -and $i -lt [int]$b.ports - 2 -and -not $siege)
        $borne = @($sur | Where-Object { $_.type -eq 'Borne Wi-Fi' }).Count -gt 0
        $routeur = @($sur | Where-Object { $_.type -eq 'Routeur' }).Count -gt 0
        $kIn = $null; $kOut = $null
        if ($up) {
            if ($routeur) { $kIn = $Mesures.entrant; $kOut = $Mesures.sortant }
            elseif ($montante) { $kIn = $Mesures.uplink; $kOut = [int]($Mesures.uplink * 0.3) }
            else { $z = Get-BruitDemo "$ip|$i" ([long]((Get-Date) - [datetime]'2026-01-01').TotalMinutes / 5); $kIn = [int](20 + 900 * $z); $kOut = [int](10 + 300 * $z) }
        }
        $poeW = if ($borne -and $up) { [double]($sur | Where-Object { $_.type -eq 'Borne Wi-Fi' } | Select-Object -First 1).unifi.poeW } else { $null }
        # (lot 205) des VLAN variés : liaisons et routeur en trunk (1 natif, 20/30/100 étiquetés), bornes (20/30), téléphones (100)
        $vN = 1; $vE = @()
        # (lot 220) les liaisons entre switchs et vers le routeur portent aussi le VLAN NAC (999) ; la box usagers est seule dans
        # le VLAN des invités (30)
        if ($routeur -or $montante -or $versSwitch) { $vE = @(20, 30, 100, 999) } elseif ($borne) { $vE = @(20, 30) } elseif ($box) { $vN = 30 } elseif ($up -and -not $sur.Count -and -not $agr) { $vN = 100 }
        $vois = $voisins | Where-Object { [int]$_.ifIndex -eq $i } | Select-Object -First 1
        $ports.Add([ordered]@{
                index = $i; nom = $k; alias = $(if ($routeur) { 'Routeur' } elseif ($montante) { 'Liaison' } elseif ($borne) { 'Borne Wi-Fi' } else { '' }); up = [bool]$up
                vitesse = $(if ($up) { 1000 } else { $null }); duplex = $(if ($up) { 'full' } else { $null }); vitesseRef = 1000; lent = $false
                kbpsIn = $kIn; kbpsOut = $kOut; charge = $(if ($null -ne $kIn) { [int][math]::Round([math]::Max($kIn, [int]$kOut) / 10000) } else { $null })
                erreursH = $(if ($up) { 0 } else { $null }); erreursTotal = 0; macs = $(if ($montante) { 12 } elseif ($box) { 1 } else { $sur.Count }); uplink = [bool]$montante; borne = $borne; boucle = ''
                agregat = $(if ($agr) { [ordered]@{ maitre = 19; ports = [int[]]@(19, 20) } } else { $null })
                voisin = $(if ($vois) { [string]$vois.nom } else { '' }); nbVoisins = $(if ($vois) { 1 } else { 0 }); voisinIp = $(if ($vois) { [string]$vois.ip } else { '' }); cache = $false; poe = ($null -ne $poeW); poeW = $poeW
                vlanNatif = $vN; coupe = $false; vlansSans = [int[]]@($vN); vlansEtiq = [int[]]@($vE)
                machines = @($sur | ForEach-Object { [ordered]@{ ip = [string]$_.ip; nom = [string]$_.nom } })
            })
    }
    return [ordered]@{ ip = $ip; resume = $Rec.portsResume; poe = $Rec.poe; materiel = $null; voisins = @($voisins)
        vlans = @([ordered]@{ id = 1; nom = 'Bureautique' }, [ordered]@{ id = 20; nom = 'Wi-Fi' }, [ordered]@{ id = 30; nom = 'Invités' }, [ordered]@{ id = 100; nom = 'Téléphonie' }, [ordered]@{ id = 999; nom = 'NAC' }); ports = $ports.ToArray() }
}

# --- les conteneurs Docker de la machine (ce qu'écrirait la tâche planifiée de l'hôte) : une liste fraîche à chaque tour ---
function Write-ConteneursDemo {
    param([string]$Chemin, [datetime]$Maintenant = (Get-Date))
    $cree = $Maintenant.AddDays(-12).ToString('yyyy-MM-dd HH:mm:ss')
    $l = @(
        [ordered]@{ nom = 'intranet'; image = 'nginx:1.31'; etat = 'running'; statut = 'Up 12 days (healthy)'; ports = '0.0.0.0:443->443/tcp'; projet = 'intranet'; service = 'web'; cree = $cree; id = 'a1c4e2f09b11' }
        [ordered]@{ nom = 'intranet-db'; image = 'postgres:16.4'; etat = 'running'; statut = 'Up 12 days (healthy)'; ports = '5432/tcp'; projet = 'intranet'; service = 'db'; cree = $cree; id = 'b27d90aa3c42' }
        [ordered]@{ nom = 'wiki'; image = 'requarks/wiki:2.5'; etat = 'running'; statut = 'Up 12 days'; ports = '0.0.0.0:3000->3000/tcp'; projet = 'wiki'; service = 'wiki'; cree = $cree; id = 'c8e1f2d44a90' }
        [ordered]@{ nom = 'phare'; image = 'mcr.microsoft.com/powershell:7.4'; etat = 'running'; statut = 'Up 3 hours'; ports = '0.0.0.0:8777->8777/tcp'; projet = 'phare'; service = 'phare'; cree = $cree; id = 'd5a0b9c11e77' }
        [ordered]@{ nom = 'sauvegarde'; image = 'rclone/rclone:1.68'; etat = 'running'; statut = 'Up 12 days'; ports = ''; projet = 'sauvegarde'; service = 'rclone'; cree = $cree; id = 'e9f3c2a77d05' }
    )
    try { [IO.File]::WriteAllText($Chemin, ([ordered]@{ lu = $Maintenant.ToString('o'); hote = 'SRV-INTRANET'; conteneurs = $l } | ConvertTo-Json -Depth 4 -Compress)) } catch {}
}

# --- le résumé « contrôleur UniFi » des ronds de l'accueil, d'après les bornes de la démonstration ---
function Update-UnifiDemo {
    param($Etat, $Hotes, [datetime]$Maintenant = (Get-Date))
    $bD = @($Hotes.Values | Where-Object { [string]$_.etatSource -eq 'demo' -and [string]$_.type -eq 'Borne Wi-Fi' })
    $enL = @($bD | Where-Object { [string]$_.etat -eq 'ok' })
    $Etat.actif = $true; $Etat.ok = $true; $Etat.erreur = $null; $Etat.lu = $Maintenant.ToString('o')
    $Etat.appareils = $bD.Count; $Etat.bornes = $bD.Count; $Etat.bornesTotal = $bD.Count; $Etat.bornesEnLigne = $enL.Count; $Etat.deconnectes = $bD.Count - $enL.Count
    $Etat.clientsWifi = [int](@($enL | ForEach-Object { [int]$_.unifi.clients }) | Measure-Object -Sum).Sum
    $Etat.horsLigne = @($bD | Where-Object { [string]$_.etat -ne 'ok' } | ForEach-Object { [ordered]@{ nom = [string]$_.nom; modele = [string]$_.unifi.modele; typeUnifi = 'uap'; mac = [string]$_.mac; derniereIp = [string]$_.ip; site = [string]$_.site; etat = 'deconnecte'; repond = $false; derriere = 0 } })
}

# --- l'historique : 24 heures posées au premier lancement (un fichier par équipement absent), puis un point par 5 minutes ---
function Get-ColonnesDemo {
    param($Rec, [datetime]$Moment, [datetime]$Debut)
    $b = $Rec.demo; $m = Get-MesuresDemo -Rec $Rec -Moment $Moment
    $v = @{ 13 = $m.latence; 14 = [int]($m.latence / 3); 15 = 0 }
    $jours = 24 + (([int]$Rec.ip.Split('.')[3] * 7) % 120)
    $u = [long]($jours * 86400 + ($Moment - $Debut).TotalSeconds)
    switch ([string]$b.genre) {
        'serveur' {
            $v[1] = $m.ram; $v[2] = $m.cpu; $v[6] = $u
            $ds = @($Rec.metriques.disques); if ($ds.Count) { $pire = @($ds | Sort-Object { [int]$_.pctLibre } | Select-Object -First 1)[0]; $v[3] = 100 - [int]$pire.pctLibre; $v[4] = ([string]$pire.lettre).TrimEnd(':') }
            $v[22] = (@($ds | ForEach-Object { "$(([string]$_.lettre).TrimEnd(':'))=$(100 - [int]$_.pctLibre)" }) -join '|')
        }
        'switch' { $v[5] = $m.actifs; $v[6] = $u; $v[19] = $m.poe; if ($b.maitre) { $v[16] = $m.entrant; $v[17] = $m.sortant } else { $v[16] = $m.uplink; $v[17] = [int]($m.uplink * 0.3) } }
        'borne' { $v[24] = $m.clients; $v[25] = $m.satisfaction; $v[1] = 38 + $m.clients % 7; $v[2] = 4 + $m.clients % 9; $v[6] = $u }
        'onduleur' { $v[7] = 100; $v[8] = 42; $v[9] = $m.sortie; $v[10] = 0; $v[11] = 231; $v[12] = $m.temp }
        default { }
    }
    return $v
}
function New-HistoriqueDemo {
    param([string]$Dossier, $Hotes, [datetime]$Maintenant = (Get-Date))
    if (-not (Test-Path -LiteralPath $Dossier)) { New-Item -ItemType Directory -Force -Path $Dossier | Out-Null }
    $n = 0
    foreach ($r in @($Hotes.Values)) {
        if (-not $r.Contains('demo') -or -not $r.demo -or [string]$r.demo.genre -in @('poste', 'imprimante')) { continue }
        $chemin = Get-CheminHistorique -Dossier $Dossier -Cle ([string]$r.ip)
        if (-not $chemin -or (Test-Path -LiteralPath $chemin)) { continue }
        $lignes = [System.Collections.Generic.List[string]]::new()
        for ($k = 288; $k -ge 1; $k--) {
            $t = $Maintenant.AddMinutes(-5 * $k)
            $cases = New-Object string[] $script:HISTO_COLONNES
            for ($i = 0; $i -lt $cases.Length; $i++) { $cases[$i] = '' }
            $cases[0] = [string](Get-Epoch $t)
            foreach ($kv in (Get-ColonnesDemo -Rec $r -Moment $t -Debut $Maintenant).GetEnumerator()) { if ([int]$kv.Key -lt $cases.Length -and $null -ne $kv.Value) { $cases[[int]$kv.Key] = [string]$kv.Value } }
            $lignes.Add($cases -join ';')
        }
        [IO.File]::WriteAllLines($chemin, $lignes)
        $n++
    }
    return $n
}
function Add-HistoriqueDemo {
    param([string]$Dossier, $Hotes, [datetime]$Maintenant = (Get-Date), [datetime]$Debut = (Get-Date))
    foreach ($r in @($Hotes.Values)) {
        if (-not $r.Contains('demo') -or -not $r.demo -or [string]$r.demo.genre -in @('poste', 'imprimante') -or [string]$r.etat -ne 'ok') { continue }
        try { $null = Add-PointColonnes -Dossier $Dossier -Ip ([string]$r.ip) -Valeurs (Get-ColonnesDemo -Rec $r -Moment $Maintenant -Debut $Debut) -Maintenant $Maintenant } catch {}
    }
}
