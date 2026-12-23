# Glpi.ps1 — l'inventaire des postes lu dans GLPI (02/11/2026), en LECTURE SEULE :
# mémoire, processeur, disques et leur chiffrement BitLocker, modèle, numéro de
# série, date du dernier inventaire de l'agent.
#
# Phare tourne sous Linux, dans un conteneur : il ne peut pas interroger un PC
# Windows sans agent. L'agent GLPI, lui, est déjà sur les postes (435 fiches sur
# 500 inventoriées automatiquement, mesuré ce jour-là sur glpiv2.fmt.local, un
# GLPI 11 en conteneur derrière le mandataire intranet).
#
# API « legacy » (apirest.php) : jetons d'application et d'utilisateur
# (config.json, section glpi, posés par ~/phare-glpi.sh), profil « Observer ».
# Le certificat du mandataire est VÉRIFIÉ, avec l'autorité interne de la FMT
# (glpi.ca) en plus du magasin du système : jamais d'acceptation aveugle.
# Mesuré : 500 fiches listées en 0,5 s, une fiche complète en 0,12 s.
#Requires -Version 7.2

# Vérification d'un certificat par une autorité donnée, en C# : un rappel
# PowerShell exécuté sur un autre fil que le sien n'a pas d'espace d'exécution.
# L'autorité est chargée côté PowerShell : en C#, le constructeur
# X509Certificate2(chemin) est obsolète depuis .NET 9 et la compilation échoue
# (PowerShell 7.6 du poste de développement ; l'image Docker est en 7.4).
if (-not ('PhareTls' -as [type])) {
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Net.Http;
using System.Net.Security;
using System.Security.Cryptography.X509Certificates;
public static class PhareTls
{
    // Le nom du serveur doit correspondre ; seule la chaîne peut s'appuyer sur
    // l'autorité fournie (CustomRootTrust), en plus du magasin du système.
    public static Func<HttpRequestMessage, X509Certificate2, X509Chain, SslPolicyErrors, bool> Validateur(X509Certificate2 ca)
    {
        return (m, cert, chaine, erreurs) =>
        {
            if (erreurs == SslPolicyErrors.None) return true;
            if ((erreurs & (SslPolicyErrors.RemoteCertificateNameMismatch | SslPolicyErrors.RemoteCertificateNotAvailable)) != 0) return false;
            if (cert == null) return false;
            using (var c = new X509Chain())
            {
                c.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
                c.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
                c.ChainPolicy.CustomTrustStore.Add(ca);
                if (chaine != null) foreach (var e in chaine.ChainElements) c.ChainPolicy.ExtraStore.Add(e.Certificate);
                return c.Build(cert);
            }
        };
    }
}
'@
    }
    catch { }   # sans elle, l'ouvrier note son erreur ; Phare démarre quand même
}

# Ouvrier AUTONOME (espace d'exécution à part). -P : la section glpi de la
# configuration, avec `caChemin` absolu ; -Connus : id -> signature (date de
# modification + dernier inventaire) des fiches déjà lues, pour ne recharger
# que celles qui ont changé. Rend @{ liste; details; erreur }.
$script:TravailInventaireGlpi = {
    param($P, $Connus)
    Set-StrictMode -Off
    $res = @{ liste = [System.Collections.Generic.List[object]]::new(); details = @{}; erreur = $null; ecrans = $null }
    $base = ([string]$P.url).TrimEnd('/')
    if ($base -notmatch '(?i)apirest\.php$') { $base += '/apirest.php' }
    $gest = [System.Net.Http.HttpClientHandler]::new()
    $h = [System.Net.Http.HttpClient]::new($gest)
    $h.Timeout = [TimeSpan]::FromSeconds(30)
    $jeton = $null
    $lire = {
        param($chemin)
        $rq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, "$base/$chemin")
        [void]$rq.Headers.TryAddWithoutValidation('App-Token', [string]$P.appToken)
        if ($jeton) { [void]$rq.Headers.TryAddWithoutValidation('Session-Token', $jeton) }
        else { [void]$rq.Headers.TryAddWithoutValidation('Authorization', "user_token $($P.userToken)") }
        $r = $h.SendAsync($rq).GetAwaiter().GetResult()
        $txt = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if ([int]$r.StatusCode -ge 300) { throw "GLPI $($chemin -replace '\?.*$') : HTTP $([int]$r.StatusCode) $($txt.Substring(0, [math]::Min(160, $txt.Length)))" }
        $plage = $null; $vals = $null
        if ($r.Content.Headers.TryGetValues('Content-Range', [ref]$vals)) { $plage = @($vals)[0] }
        elseif ($r.Headers.TryGetValues('Content-Range', [ref]$vals)) { $plage = @($vals)[0] }
        return @{ corps = $(if ($txt) { $txt | ConvertFrom-Json -Depth 20 } else { $null }); plage = $plage }
    }
    try {
        if ($P.caChemin) { $gest.ServerCertificateCustomValidationCallback = [PhareTls]::Validateur([System.Security.Cryptography.X509Certificates.X509Certificate2]::new([string]$P.caChemin)) }
        $jeton = [string](& $lire 'initSession').corps.session_token
        if (-not $jeton) { throw 'GLPI : pas de jeton de session (jetons refusés)' }
        # la liste, par pages de 500 (la plage dit le total : « 0-499/605 »)
        $debut = 0; $total = 1
        # (« $page » et non « $p » : PowerShell confond $p et $P, la configuration,
        # et la deuxième page partait sans jeton d'application)
        while ($debut -lt $total) {
            $page = & $lire "Computer?range=$debut-$($debut + 499)&expand_dropdowns=true&is_deleted=0"
            foreach ($c in @($page.corps)) { if ($c -and $c.id -and -not $c.is_template) { $res.liste.Add($c) } }
            if ($page.plage -match '/(\d+)$') { $total = [int]$Matches[1] } else { break }
            $debut += 500
        }
        # le détail des seules fiches nouvelles ou modifiées depuis la lecture précédente
        foreach ($c in $res.liste) {
            $sig = "$($c.date_mod)|$($c.last_inventory_update)"
            if ($Connus -and $Connus.ContainsKey([string]$c.id) -and $Connus[[string]$c.id] -eq $sig) { continue }
            try {
                $det = (& $lire "Computer/$($c.id)?with_disks=true&with_devices=true&with_networkports=true&expand_dropdowns=true").corps
                # le système (nom, édition, version, noyau) est à part depuis GLPI 9.5 :
                # c'est l'édition qui dit la fin du support (LTSC, Entreprise, Pro…)
                $os = $null
                try { $os = (& $lire "Computer/$($c.id)/Item_OperatingSystem?expand_dropdowns=true").corps } catch {}
                if ($det) { $det | Add-Member -NotePropertyName _os -NotePropertyValue @($os) -Force }
                $res.details[[string]$c.id] = $det
            }
            catch { }
        }
        # (ADRIA, 23/12, « beaucoup de portables ont plusieurs écrans sur les bureaux ») les écrans reliés à chaque PC, relevés par
        # l'agent : id de l'ordinateur -> noms, en deux lectures pour tout le parc. La dalle d'un portable, que l'agent déclare
        # parfois comme un écran, se reconnaît à son fabricant. Une lecture manquée ($null) garde les écrans de la fois d'avant.
        try {
            $moniteurs = @{}; $relies = @{}
            foreach ($m in @((& $lire 'Monitor?range=0-9999&expand_dropdowns=true&is_deleted=0').corps)) {
                if ($m -and $m.id -and [string]$m.manufacturers_id -notmatch '(?i)^(LG Display|AU ?O(ptronics)?\b|BOE\b|Chi ?Mei|CMN\b|Innolux|InfoVision|IVO\b|CSOT|Tianma|Sharp)') { $moniteurs[[string]$m.id] = [string]$m.name }
            }
            foreach ($x in @((& $lire 'Computer_Item?range=0-9999').corps)) {
                if (-not $x -or [string]$x.itemtype -ne 'Monitor' -or $x.is_deleted -or -not $moniteurs.ContainsKey([string]$x.items_id)) { continue }
                $kO = [string]$x.computers_id; if (-not $relies.ContainsKey($kO)) { $relies[$kO] = [System.Collections.Generic.List[string]]::new() }
                $relies[$kO].Add($moniteurs[[string]$x.items_id])
            }
            $res.ecrans = $relies
        } catch {}
        # Les logiciels (Securite.ps1, 03/11) : la liste de tous, avec leur éditeur
        # (pour la veille du CERT-FR), puis, pour ceux que visent les règles, chaque
        # version et les postes qui l'ont — deux cents appels environ, quel que soit
        # le nombre de postes. Une erreur ici ne gâche pas l'inventaire des postes.
        $res.logiciels = @{}; $res.catalogue = [System.Collections.Generic.List[object]]::new(); $res.logicielsOk = $false
        try {
            $debut = 0; $total = 1
            while ($debut -lt $total -and $debut -lt 20000) {
                $pg = & $lire "Software?range=$debut-$($debut + 999)&expand_dropdowns=true&is_deleted=0"
                foreach ($s in @($pg.corps)) {
                    if ($s -and $s.name) { $res.catalogue.Add(@{ id = [int]$s.id; nom = [string]$s.name; editeur = $(if ([string]$s.manufacturers_id -and [string]$s.manufacturers_id -ne '0') { [string]$s.manufacturers_id } else { '' }) }) }
                }
                if ($pg.plage -match '/(\d+)$') { $total = [int]$Matches[1] } else { break }
                $debut += 1000
            }
            $suivis = @{}
            foreach ($rg in @($P.reglesLogiciels)) { foreach ($s in $res.catalogue) { if ($s.nom -match [string]$rg.motif) { $suivis[[string]$s.id] = $s } } }
            # (ADRIA, 23/12, « il ne faut plus de fausse alerte ») TOUTES les versions, page par page : seules les 1000 premières de
            # chaque logiciel étaient lues, et GLPI en garde 8372 pour Edge, 4711 pour Chrome — les plus récentes manquaient, un PC
            # à jour passait pour en retard. Puis les installations d'un seul tenant (45 000 lignes, 46 appels) au lieu d'un appel
            # par version : 22 s pour tout le parc, contre 164 s pour Edge seul. « a » : l'architecture, qui dit la provenance
            # (Get-InstallationsReelles, Securite.ps1). Une page manquée annule la lecture : celle d'avant est gardée.
            $versions = @{}
            foreach ($s in $suivis.Values) {
                $debut = 0; $total = 1
                while ($debut -lt $total -and $debut -lt 100000) {
                    $pg = & $lire "Software/$($s.id)/SoftwareVersion?range=$debut-$($debut + 999)"
                    foreach ($v in @($pg.corps)) { if ($v -and $v.id) { $versions[[string]$v.id] = @{ n = $s.nom; v = [string]$v.name; a = [string]$v.arch } } }
                    if ($pg.plage -match '/(\d+)$') { $total = [int]$Matches[1] } else { break }
                    $debut += 1000
                }
            }
            $debut = 0; $total = 1
            while ($debut -lt $total -and $debut -lt 2000000) {
                $pg = & $lire "Item_SoftwareVersion?range=$debut-$($debut + 999)"
                foreach ($it in @($pg.corps)) {
                    if (-not $it -or [string]$it.itemtype -ne 'Computer' -or ($it.is_deleted -and [int]$it.is_deleted) -or ($it.is_deleted_item -and [int]$it.is_deleted_item)) { continue }
                    $v = $versions[[string]$it.softwareversions_id]; if (-not $v) { continue }
                    $k = [string]$it.items_id
                    if (-not $res.logiciels.ContainsKey($k)) { $res.logiciels[$k] = [System.Collections.Generic.List[object]]::new() }
                    $res.logiciels[$k].Add($v)
                }
                if ($pg.plage -match '/(\d+)$') { $total = [int]$Matches[1] } else { break }
                $debut += 1000
            }
            $res.logicielsOk = $true
        }
        catch { $res.logicielsErreur = $_.Exception.GetBaseException().Message }
        # la version de GLPI lui-même, que la veille du CERT-FR compare à ses avis
        try { $res.versionGlpi = [string](& $lire 'getGlpiConfig').corps.cfg_glpi.version } catch {}
    }
    catch { $res.erreur = $_.Exception.GetBaseException().Message }
    finally {
        if ($jeton) { try { $null = & $lire 'killSession' } catch {} }
        $h.Dispose()
    }
    return $res
}

# Une fiche GLPI ramenée à ce que Phare montre. Les disques de GLPI 9.5 sont
# emboîtés sous « name » ; ceux de GLPI 11 sont à plat : les deux sont lus.
# encryption_status : 0 non chiffré, 1 chiffré, 2 partiellement (Item_Disk).
function ConvertTo-FicheGlpi {
    param($Liste, $Detail)
    Set-StrictMode -Off
    $d = if ($Detail) { $Detail } else { $Liste }
    $c = $d
    # (une liste vide arrive en tableau « [] », une liste pleine en objet indexé par id)
    $valeurs = { param($x) if ($null -eq $x) { @() } elseif ($x -is [array]) { @($x) } else { @($x.PSObject.Properties | ForEach-Object { $_.Value }) } }
    $ram = 0.0
    $dev = $d._devices
    $memoires = @(); $proc = $null
    if ($dev -and -not ($dev -is [array])) {
        $memoires = @(& $valeurs $dev.Item_DeviceMemory)
        $proc = @(& $valeurs $dev.Item_DeviceProcessor)[0]
    }
    foreach ($m in $memoires) { if ($m.size) { $ram += [double]$m.size } }
    $disques = @(foreach ($x in @($d._disks)) {
            if ($null -eq $x) { continue }
            $k = if ($x.name -is [psobject] -and $x.name.PSObject.Properties['mountpoint']) { $x.name } else { $x }
            if (-not $k.totalsize -or [double]$k.totalsize -lt 1024) { continue }   # les petites partitions (récupération) ne comptent pas
            [ordered]@{
                lecteur = $(if ($k.mountpoint) { [string]$k.mountpoint } else { [string]$k.name })
                totalMo = [double]$k.totalsize; libreMo = [double]$k.freesize
                chiffre = $(if ($null -ne $k.encryption_status) { [int]$k.encryption_status } else { $null })
                outil = [string]$k.encryption_tool
            }
        })
    # BitLocker du poste : celui du lecteur système (C:), à défaut du plus grand
    $sys = @($disques | Where-Object { $_.lecteur -match '^[Cc]:' })[0]
    if (-not $sys) { $sys = @($disques | Sort-Object { $_.totalMo } -Descending)[0] }
    $bitlocker = if (-not $sys -or $null -eq $sys.chiffre) { $null } elseif ($sys.chiffre -eq 1) { 'oui' } elseif ($sys.chiffre -eq 2) { 'partiel' } else { 'non' }
    $macs = @(); $ips = @()
    if ($d._networkports -and -not ($d._networkports -is [array])) {
        foreach ($t in $d._networkports.PSObject.Properties) {
            foreach ($n in @(& $valeurs $t.Value)) {
                if ($n -and $n.mac -and [string]$n.mac -ne '00:00:00:00:00:00') { $macs += ([string]$n.mac).ToLowerInvariant() }
                # les adresses du dernier inventaire (privées IPv4 seulement : pas
                # la 169.254 d'une carte sans réseau, ni celle d'un VPN public)
                if ($n -and $n.NetworkName) {
                    foreach ($a in @($n.NetworkName.IPAddress)) {
                        $ipA = if ($a -is [string]) { $a } else { [string]$a.name }
                        if ($ipA -match '^(10\.|172\.(1[6-9]|2\d|3[01])\.|192\.168\.)\d+\.\d+(\.\d+)?$') { $ips += $ipA }
                    }
                }
            }
        }
    }
    # le système d'exploitation : « Microsoft Windows 11 Entreprise LTSC », 24H2, noyau 10.0.26100
    $osL = @($d._os | Where-Object { $_ })[0]
    $osNom = ''; $osVer = ''; $build = 0
    if ($osL) {
        $osNom = [string]$osL.operatingsystems_id; if ($osNom -eq '0') { $osNom = '' }
        $osVer = [string]$osL.operatingsystemversions_id; if ($osVer -eq '0') { $osVer = '' }
        if ([string]$osL.operatingsystemkernelversions_id -match '^\d+\.\d+\.(\d+)') { $build = [int]$Matches[1] }
        elseif ([string]$osL.operatingsystemservicepacks_id -match '^(\d{4,})\.') { $build = [int]$Matches[1] }
    }
    return [ordered]@{
        id = [int]$c.id; nom = [string]$c.name; serie = [string]$c.serial; modele = [string]$c.computermodels_id
        fabricant = [string]$c.manufacturers_id; typeGlpi = [string]$c.computertypes_id
        inventaire = [string]$c.last_inventory_update; demarrage = [string]$c.last_boot
        # (lot 173) la session ouverte quand l'agent a fait son inventaire (champ « contact » de GLPI)
        utilisateur = $(if ([string]$c.contact -and [string]$c.contact -ne '&nbsp;') { ([string]$c.contact).Trim() } else { '' })
        ramMo = $(if ($ram) { [int]$ram } else { $null })
        cpu = $(if ($proc) { [string]$proc.deviceprocessors_id } else { $null })
        coeurs = $(if ($proc -and $proc.nbcores) { [int]$proc.nbcores } else { $null })
        disques = $disques; bitlocker = $bitlocker
        os = $osNom; osVersion = $osVer; build = $build
        macs = @($macs | Select-Object -Unique)
        ips = @($ips | Select-Object -Unique)
    }
}

# Rattache les fiches aux machines de Phare : par le nom court (PC0210 =
# PC0210.FMT.local), à défaut par une adresse MAC. Rend le nombre rattaché.
function Update-InventaireGlpi {
    param([Parameter(Mandatory)]$Hotes, [Parameter(Mandatory)][hashtable]$Fiches, [string]$Maintenant = (Get-Date).ToString('o'))
    Set-StrictMode -Off
    $parNom = @{}; $parMac = @{}; $macPartagee = @{}
    # (deux fiches du même nom — un poste réinstallé — : la plus récemment inventoriée gagne)
    foreach ($f in @($Fiches.Values | Sort-Object { [string]$_.inventaire })) {
        if ($f.nom) { $parNom[([string]$f.nom).ToUpperInvariant()] = $f }
        foreach ($m in @($f.macs)) {
            if (-not $m) { continue }
            if ($parMac.ContainsKey([string]$m) -and $parMac[[string]$m].nom -ne $f.nom) { $macPartagee[[string]$m] = $true }
            $parMac[[string]$m] = $f
        }
    }
    # une MAC de plusieurs postes ne désigne personne : carte virtuelle d'un VPN
    # (00:09:0f:aa:00:01, celle de FortiClient, sur tous les postes qui l'ont)
    foreach ($m in @($macPartagee.Keys)) { $parMac.Remove($m) }
    $n = 0
    foreach ($rec in @($Hotes.Values)) {
        if ($rec.Contains('unifi')) { continue }
        $f = $null
        $court = if ($rec.nom) { (([string]$rec.nom) -split '\.')[0].ToUpperInvariant() } else { '' }
        if ($court -and $parNom.ContainsKey($court)) { $f = $parNom[$court] }
        elseif ($rec.mac -and $parMac.ContainsKey(([string]$rec.mac).ToLowerInvariant())) { $f = $parMac[([string]$rec.mac).ToLowerInvariant()] }
        if ($f) {
            $rec.glpi = [ordered]@{
                id = $f.id; serie = $f.serie; modele = $f.modele; fabricant = $f.fabricant; typeGlpi = $f.typeGlpi
                inventaire = $f.inventaire; demarrage = $f.demarrage; utilisateur = [string]$f.utilisateur; ramMo = $f.ramMo; cpu = $f.cpu; coeurs = $f.coeurs
                disques = @($f.disques); bitlocker = $f.bitlocker; vu = $Maintenant
                os = $f.os; osVersion = $f.osVersion; build = $f.build; ips = @($f.ips)
                # logiciels à risque (règles de Securite.ps1) : [{ r ; l ; v ; g }]
                logiciels = @($f.logiciels | Where-Object { $_ })
                ecrans = $f.ecrans   # (ADRIA, 23/12) les écrans reliés, sans la dalle d'un portable ; $null : pas lus
            }
            $n++
        }
        elseif ($rec.Contains('glpi')) { $rec.Remove('glpi') }
    }
    return $n
}

# Les ordinateurs que GLPI connaît et que Phare n'a JAMAIS vus sur le réseau
# (12/11, « j'ai que 372 PC ? pour moi j'en avais plus ») : Phare ne compte que
# les machines qui ont répondu un jour sur un réseau qu'il relève ; GLPI garde
# aussi les portables qui ne se connectent qu'en VPN ou de chez eux, les postes
# rangés dans un placard, et ceux qui sont sortis du parc sans que leur fiche
# soit retirée. La liste se lit par l'âge du dernier inventaire de l'agent :
# récent, le poste vit — ailleurs que sur les réseaux relevés, ou éteint aux
# heures des relevés ; ancien, sa fiche est sans doute à sortir de GLPI. Une
# fiche du même nom qu'une machine de Phare (rattachée, elle, à une fiche plus
# récente) est un doublon : le poste a été réinstallé.
# -Placer : le bloc qui situe une adresse sur un site (rend @{ site } ou $null).
# Rend @{ calcule; ordinateurs; total; doublons; ages; ou; liste } ; les âges et
# les lieux comptent les fiches hors doublons : total = doublons + somme des âges.
function Get-AbsentsGlpi {
    param([Parameter(Mandatory)]$Hotes, [Parameter(Mandatory)][hashtable]$Fiches, [scriptblock]$Placer = $null, [hashtable]$ReseauxVpn = @{}, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $rattachees = @{}; $nomsRattaches = @{}
    foreach ($rec in @($Hotes.Values)) {
        if (-not $rec.Contains('glpi') -or -not $rec.glpi -or -not $rec.glpi.id) { continue }
        $rattachees[[string]$rec.glpi.id] = $true
        if ($rec.nom) { $nomsRattaches[(([string]$rec.nom) -split '\.')[0].ToUpperInvariant()] = $true }
    }
    # (une liste déroulante vide de GLPI se lit « 0 »)
    $propre = { param($v) $s = ([string]$v).Trim(); if ($s -eq '0') { '' } else { $s } }
    $ages = [ordered]@{ semaine = 0; mois = 0; trimestre = 0; an = 0; vieux = 0; jamais = 0 }
    $ou = [ordered]@{ site = 0; vpn = 0; dehors = 0; sans = 0 }
    $doublons = 0
    $liste = [System.Collections.Generic.List[object]]::new()
    foreach ($f in @($Fiches.Values)) {
        if (-not $f -or $rattachees.ContainsKey([string]$f.id)) { continue }
        $nom = ([string]$f.nom).Trim()
        $doublon = [bool]($nom -and $nomsRattaches.ContainsKey($nom.ToUpperInvariant()))
        # l'âge de son dernier inventaire (« 2026-11-12 08:15:02 », heure du serveur)
        $date = [datetime]::MinValue; $jours = $null; $iso = ''
        if ($f.inventaire -and [datetime]::TryParse(([string]$f.inventaire -replace ' ', 'T'), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$date)) {
            $jours = [int][math]::Max(0, [math]::Floor(($Maintenant - $date).TotalDays)); $iso = $date.ToString('yyyy-MM-ddTHH:mm:ss')
        }
        $tranche = if ($null -eq $jours) { 'jamais' } elseif ($jours -le 7) { 'semaine' } elseif ($jours -le 30) { 'mois' } elseif ($jours -le 90) { 'trimestre' } elseif ($jours -le 365) { 'an' } else { 'vieux' }
        # où son dernier inventaire l'a vu : un site relevé, le VPN, ailleurs, nulle part
        $lieu = 'sans'; $nomLieu = ''; $ipVue = ''
        foreach ($ip in @($f.ips)) {
            $ip = [string]$ip; if (-not $ip) { continue }
            if (-not $ipVue) { $ipVue = $ip; $lieu = 'dehors' }
            $pl = $null; if ($Placer) { try { $pl = & $Placer $ip } catch {} }
            if ($pl) { $lieu = 'site'; $nomLieu = [string]$pl.site; $ipVue = $ip; break }
            if ($lieu -ne 'vpn') {
                foreach ($cv in @($ReseauxVpn.Keys)) { if (Test-IpDansCidr -Ip $ip -Cidr ([string]$cv)) { $lieu = 'vpn'; $nomLieu = [string]$ReseauxVpn[$cv]; $ipVue = $ip; break } }
            }
        }
        if ($doublon) { $doublons++ } else { $ages[$tranche]++; $ou[$lieu]++ }
        $liste.Add([ordered]@{
                id = [int]$f.id; nom = $nom; type = (& $propre $f.typeGlpi); modele = (@((& $propre $f.fabricant), (& $propre $f.modele)) | Where-Object { $_ }) -join ' '
                serie = [string]$f.serie; inventaire = $iso; jours = $jours; tranche = $tranche
                ip = $ipVue; ou = $lieu; lieu = $nomLieu; doublon = $doublon
            })
    }
    # les plus récemment inventoriés d'abord (ceux qui vivent), les jamais inventoriés à la fin
    $triee = @($liste | Sort-Object @{ Expression = { if ($null -eq $_.jours) { [int]::MaxValue } else { [int]$_.jours } } }, @{ Expression = { [string]$_.nom } })
    return [ordered]@{
        calcule = $Maintenant.ToString('o'); ordinateurs = $Fiches.Count; total = $liste.Count; doublons = $doublons
        ages = $ages; ou = $ou; liste = $triee
    }
}

# (lot 172, 30/11, sa demande : « pour GLPI aussi avec l'API c'est bon ? et rajouter l'option de réglage dans l'interface
# web ») LES RÉGLAGES DE GLPI DEPUIS LA PAGE (Réglages › GLPI) : donnees/glpi.json, par-dessus la section glpi de
# config.json, lisible par son seul propriétaire (les jetons : Save-Acces) ; le collecteur les relit à chaud
# ($Partage.Glpi). L'autorité de certification (glpi.ca, un fichier du serveur) reste dans config.json.
$script:CHAMPS_GLPI = @('actif', 'inventaire', 'url', 'appToken', 'userToken', 'entite', 'categorie')
function Read-ReglagesGlpi {
    param([string]$Chemin, $Config)
    Set-StrictMode -Off
    $r = [ordered]@{ actif = $false; inventaire = $false; url = ''; appToken = ''; userToken = ''; entite = 0; categorie = 0; ca = ''; modifie = $null; source = 'config.json' }
    $c = if ($Config -and ($Config.PSObject.Properties.Name -contains 'glpi')) { $Config.glpi } else { $null }
    if ($c) { foreach ($p in $c.PSObject.Properties) { $r[$p.Name] = $p.Value } }
    if ($Chemin -and [IO.File]::Exists($Chemin)) {
        try {
            $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String
            foreach ($p in $j.PSObject.Properties) { if ($p.Name -in $script:CHAMPS_GLPI -or $p.Name -eq 'modifie') { $r[$p.Name] = $p.Value } }
            $r.source = 'page'
        } catch {}
    }
    return $r
}

# un essai : la session s'ouvre-t-elle, combien d'ordinateurs l'API voit-elle ? (rien n'est modifié dans GLPI)
function Test-ConnexionGlpi {
    param($P)
    Set-StrictMode -Off
    $base = ([string]$P.url).Trim().TrimEnd('/')
    if (-not $base) { return [ordered]@{ ok = $false; motif = "Indiquez l'adresse de GLPI" } }
    if ($base -notmatch '(?i)apirest\.php$') { $base += '/apirest.php' }
    $gest = [System.Net.Http.HttpClientHandler]::new(); $h = [System.Net.Http.HttpClient]::new($gest); $h.Timeout = [TimeSpan]::FromSeconds(15)
    $jeton = $null
    $appel = {
        param($chemin)
        $rq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, "$base/$chemin")
        [void]$rq.Headers.TryAddWithoutValidation('App-Token', [string]$P.appToken)
        if ($jeton) { [void]$rq.Headers.TryAddWithoutValidation('Session-Token', $jeton) } else { [void]$rq.Headers.TryAddWithoutValidation('Authorization', "user_token $($P.userToken)") }
        $r = $h.SendAsync($rq).GetAwaiter().GetResult()
        $plage = $null; $vals = $null
        if ($r.Content.Headers.TryGetValues('Content-Range', [ref]$vals)) { $plage = @($vals)[0] } elseif ($r.Headers.TryGetValues('Content-Range', [ref]$vals)) { $plage = @($vals)[0] }
        return @{ code = [int]$r.StatusCode; texte = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult(); plage = $plage }
    }
    try {
        if ($P.caChemin) { $gest.ServerCertificateCustomValidationCallback = [PhareTls]::Validateur([System.Security.Cryptography.X509Certificates.X509Certificate2]::new([string]$P.caChemin)) }
        $i = & $appel 'initSession'
        if ($i.code -ge 300) {
            $m = ([string]$i.texte -replace '\s+', ' '); if ($m.Length -gt 160) { $m = $m.Substring(0, 160) + '…' }
            return [ordered]@{ ok = $false; motif = "GLPI refuse la session (HTTP $($i.code)) : $m — vérifiez le jeton d'application, le jeton de l'utilisateur et que l'API est activée (Configuration › Générale › API)" }
        }
        $jeton = [string](($i.texte | ConvertFrom-Json).session_token)
        if (-not $jeton) { return [ordered]@{ ok = $false; motif = 'GLPI ne rend pas de jeton de session' } }
        $c = & $appel 'Computer?range=0-0&is_deleted=0'
        $n = if ([string]$c.plage -match '/(\d+)$') { [int]$Matches[1] } else { $null }
        try { $null = & $appel 'killSession' } catch {}
        return [ordered]@{ ok = $true; ordinateurs = $n }
    }
    catch {
        $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
        $m = [string]$e.Message
        if ($m -match '(?i)certificate|SSL|remote certificate') { $m += " — le certificat de GLPI n'est pas reconnu : indiquez son autorité dans config.json (glpi.ca)" }
        return [ordered]@{ ok = $false; motif = $m }
    }
    finally { $h.Dispose() }
}