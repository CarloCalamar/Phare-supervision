# Collecte.ps1 — lecture de l'inventaire (Active Directory) et contrôles de santé
# de l'infrastructure connue de la Fondation Massé-Trévidy.
# Lecture seule : LDAP, DNS, ping/TCP vers les équipements déjà connus (contrôleurs
# de domaine, passerelles, cibles configurées). Aucune découverte large en v1.
#Requires -Version 7.2

Set-StrictMode -Version Latest

# ---------------------------------------------------------------- utilitaires

function Test-Ping {
    param([string]$Hote, [int]$DelaiMs = 1000)
    # LE VERROU DE LA DÉMONSTRATION (PHARE_DEMO=1, posé par Phare.ps1 -Demo, visible de tous les espaces
    # d'exécution) : aucune adresse hors de la boucle locale n'est sondée — le parc inventé (10.20.x) reste inventé, même
    # si une étape l'essayait par mégarde ; chaque refus est noté (PHARE_DEMO_JOURNAL). Le même garde-fou, écrit en entier
    # (ces fonctions sont recopiées telles quelles dans des tâches de fond), ouvre chaque fonction et tâche qui sonde.
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "Test-Ping $Hote`n") } catch {} }; return -1 }
    try {
        $p = [System.Net.NetworkInformation.Ping]::new()
        $r = $p.Send($Hote, $DelaiMs)
        if ($r.Status -eq 'Success') { return [int]$r.RoundtripTime }
        return -1
    } catch { return -1 }
}

function Test-Tcp {
    param([string]$Hote, [int]$Port, [int]$DelaiMs = 1500)
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "Test-Tcp $Hote`n") } catch {} }; return $false }   # (verrou de la démonstration)
    $c = [System.Net.Sockets.TcpClient]::new()
    try {
        $iar = $c.BeginConnect($Hote, $Port, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne($DelaiMs)) { $c.EndConnect($iar); return $true }
        return $false
    } catch { return $false } finally { $c.Close() }
}

# --- résolution DNS portable (Windows et conteneur Linux) -------------------
# Requête DNS forgée à la main sur UdpClient. Resolve-DnsName et
# Get-DnsClientServerAddress n'existent que sous Windows ; s'en servir ferait
# disparaître tout le contrôle DNS dès qu'on passe en conteneur.

# Serveurs à interroger : ceux déclarés dans config.json d'abord (c'est ce qu'on
# veut en conteneur, où le résolveur local est celui de Docker et non l'AD),
# sinon ceux du système.
function Get-ServeursDns {
    param($Config)
    $liste = @()
    try {
        if ($Config -and ($Config.PSObject.Properties.Name -contains 'dnsServeurs')) {
            $liste = @($Config.dnsServeurs | Where-Object { $_ })
        }
    } catch {}
    if ($liste.Count) { return @($liste | Select-Object -Unique) }
    # Windows
    try {
        $liste = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop |
            ForEach-Object { $_.ServerAddresses } | Where-Object { $_ })
    } catch {}
    if ($liste.Count) { return @($liste | Select-Object -Unique) }
    # Linux : /etc/resolv.conf
    try {
        if ([IO.File]::Exists('/etc/resolv.conf')) {
            foreach ($l in [IO.File]::ReadAllLines('/etc/resolv.conf')) {
                $m = [regex]::Match($l, '^\s*nameserver\s+(\S+)')
                if ($m.Success) { $liste += $m.Groups[1].Value }
            }
        }
    } catch {}
    return @($liste | Where-Object { $_ } | Select-Object -Unique)
}

# ------------------------------------------------------- noms par NetBIOS
#
# Beaucoup de sous-réseaux n'ont pas de zone de résolution INVERSE dans
# l'annuaire : aucun enregistrement PTR, donc aucun nom, et des centaines de
# postes n'apparaissent que sous leur adresse.
#
# Sous Windows, cela se voyait à peine : la pile bascule silencieusement sur
# NetBIOS quand le DNS ne répond rien. Sous Linux — donc dans le conteneur —
# ce repli n'existe pas, et les mêmes machines deviennent anonymes. Phare
# interroge donc NetBIOS lui-même, pour nommer pareil des deux côtés.
#
# Requête d'état de nœud (NBSTAT), UDP 137, adressée à la machine elle-même :
# aucun serveur n'est impliqué. Le nom est encodé « premier niveau » — chaque
# octet devient deux caractères, quartet de poids fort puis faible, additionnés
# de 'A' — et le nom interrogé est « * » complété de quinze zéros.

$script:REQUETE_NBSTAT = $(
    $r = [System.Collections.Generic.List[byte]]::new()
    $r.AddRange([byte[]]@(0x4E, 0x42))                                         # identifiant
    $r.AddRange([byte[]]@(0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00))
    $r.Add(0x20)                                                               # longueur du nom encodé
    $brut = New-Object byte[] 16
    $brut[0] = 0x2A                                                            # « * »
    foreach ($b in $brut) {
        $r.Add([byte](([int]$b -shr 4) + 0x41))
        $r.Add([byte](([int]$b -band 0x0F) + 0x41))
    }
    $r.Add(0x00)
    $r.AddRange([byte[]]@(0x00, 0x21, 0x00, 0x01))                             # NBSTAT, classe IN
    , $r.ToArray()
)

# Extrait le nom de poste d'une réponse NBSTAT.
function Read-NomNbstat {
    param([byte[]]$Reponse)
    if ($null -eq $Reponse -or $Reponse.Length -lt 57) { return '' }
    # en-tête 12 + nom encodé 34 + type 2 + classe 2 + durée 4 + longueur 2
    $i = 56
    $nb = [int]$Reponse[$i]; $i++
    for ($k = 0; $k -lt $nb -and ($i + 18) -le $Reponse.Length; $k++) {
        $nom = [Text.Encoding]::ASCII.GetString($Reponse, $i, 15).Trim()
        $typeNom = [int]$Reponse[$i + 15]
        $groupe = (([int]$Reponse[$i + 16]) -band 0x80) -ne 0   # bit de poids fort = nom de groupe
        $i += 18
        # type 0x00 et nom unique = le nom de la machine ; le reste est domaine,
        # service ou le pseudo-nom __MSBROWSE__ du maître explorateur
        if ($typeNom -eq 0x00 -and -not $groupe -and $nom -and $nom -ne '__MSBROWSE__') { return $nom }
    }
    return ''
}

# L'adresse MAC de la machine : après la liste des noms, la réponse NBSTAT
# porte l'identifiant d'unité, qui est l'adresse de la carte réseau. C'est elle
# qu'on retrouve ensuite dans la table d'adresses d'un switch pour savoir sur
# quel port la machine est branchée.
function Read-MacNbstat {
    param([byte[]]$Reponse)
    if ($null -eq $Reponse -or $Reponse.Length -lt 57) { return '' }
    $nb = [int]$Reponse[56]
    $o = 57 + $nb * 18
    if ($o + 6 -gt $Reponse.Length) { return '' }
    $mac = (($Reponse[$o..($o + 5)] | ForEach-Object { '{0:x2}' -f $_ }) -join ':')
    if ($mac -eq '00:00:00:00:00:00') { return '' }
    return $mac
}

# Nom ET adresse MAC d'un lot d'adresses : ip -> @{ nom; mac }.
function Resolve-NetBiosInfos {
    param([string[]]$Adresses, [int]$DelaiMs = 700, [int]$Lot = 64)
    $infos = @{}
    $cibles = @($Adresses | Where-Object { $_ })
    if ($env:PHARE_DEMO -eq '1') { foreach ($x in @($cibles | Where-Object { [string]$_ -notmatch '^127\.' })) { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "NetBIOS $x`n") } catch {} } }; $cibles = @($cibles | Where-Object { [string]$_ -match '^127\.' }) }   # (verrou de la démonstration)
    if ($cibles.Count -eq 0) { return $infos }
    for ($d = 0; $d -lt $cibles.Count; $d += $Lot) {
        $tranche = @($cibles[$d..([math]::Min($d + $Lot, $cibles.Count) - 1)])
        $clients = @{}; $taches = @{}
        foreach ($ip in $tranche) {
            try {
                $u = [System.Net.Sockets.UdpClient]::new()
                $clients[$ip] = $u
                $u.Connect($ip, 137)
                $null = $u.Send($script:REQUETE_NBSTAT, $script:REQUETE_NBSTAT.Length)
                $taches[$ip] = $u.ReceiveAsync()
            } catch { $taches[$ip] = $null }
        }
        $vivantes = @($taches.Values | Where-Object { $_ })
        if ($vivantes.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll($vivantes, $DelaiMs) } catch {} }
        foreach ($ip in $tranche) {
            $t = $taches[$ip]
            if ($t -and $t.Status -eq 'RanToCompletion') {
                try {
                    $buf = $t.Result.Buffer
                    $infos[$ip] = @{ nom = (Read-NomNbstat -Reponse $buf); mac = (Read-MacNbstat -Reponse $buf) }
                } catch {}
            }
        }
        foreach ($u in $clients.Values) { try { $u.Dispose() } catch {} }
    }
    return $infos
}

# Interroge plusieurs adresses à la fois : toutes les requêtes partent, puis on
# attend une seule fois. Un relevé peut présenter des dizaines d'hôtes sans nom,
# et les interroger en série coûterait le délai multiplié par leur nombre.
function Resolve-NomsNetBios {
    param([string[]]$Adresses, [int]$DelaiMs = 700, [int]$Lot = 64)
    $noms = @{}
    foreach ($kv in (Resolve-NetBiosInfos -Adresses $Adresses -DelaiMs $DelaiMs -Lot $Lot).GetEnumerator()) {
        if ($kv.Value.nom) { $noms[$kv.Key] = $kv.Value.nom }
    }
    return $noms
}

function Resolve-NomNetBios {
    param([Parameter(Mandatory)][string]$Ip, [int]$DelaiMs = 700)
    $n = Resolve-NomsNetBios -Adresses @($Ip) -DelaiMs $DelaiMs
    if ($n.ContainsKey($Ip)) { return $n[$Ip] }
    return ''
}

function Test-ResolutionDns {
    param([Parameter(Mandatory)][string]$Serveur, [Parameter(Mandatory)][string]$Nom, [int]$DelaiMs = 2500)
    if ($env:PHARE_DEMO -eq '1' -and [string]$Serveur -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "DNS $Serveur`n") } catch {} }; return $false }   # (verrou de la démonstration)
    $u = $null
    try {
        # en-tête : identifiant, indicateur « récursion souhaitée », 1 question
        $id = [byte[]]@(0x5A, 0xA5)
        $req = [System.Collections.Generic.List[byte]]::new()
        $req.AddRange($id)
        $req.AddRange([byte[]]@(0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00))
        foreach ($lab in ($Nom -split '\.')) {
            if (-not $lab) { continue }
            $b = [Text.Encoding]::ASCII.GetBytes($lab)
            if ($b.Length -gt 63) { return $false }
            $req.Add([byte]$b.Length); $req.AddRange($b)
        }
        $req.Add(0)                                   # fin du nom
        $req.AddRange([byte[]]@(0x00, 0x01, 0x00, 0x01))   # type A, classe IN

        $u = [System.Net.Sockets.UdpClient]::new()
        $u.Client.ReceiveTimeout = $DelaiMs
        $u.Client.SendTimeout = $DelaiMs
        $u.Connect($Serveur, 53)
        $null = $u.Send($req.ToArray(), $req.Count)
        $t = $u.ReceiveAsync()
        if (-not $t.Wait($DelaiMs)) { return $false }
        $rep = $t.Result.Buffer
        if ($null -eq $rep -or $rep.Length -lt 12) { return $false }
        if ($rep[0] -ne $id[0] -or $rep[1] -ne $id[1]) { return $false }   # pas notre réponse
        $rcode = $rep[3] -band 0x0F
        # On accepte NOERROR comme NXDOMAIN : le serveur a répondu, c'est ce qu'on
        # teste. Seuls un silence ou une erreur serveur comptent comme panne.
        return ($rcode -eq 0 -or $rcode -eq 3)
    }
    catch { return $false }
    finally { if ($u) { try { $u.Dispose() } catch {} } }
}

function Get-NomSite {
    # « 16-Penalle » -> @{ code='16'; nom='Penalle' } ; « 254-DataCenter-FMT » -> 'DataCenter FMT »
    param([string]$Brut)
    if (-not $Brut) { return @{ code = ''; nom = '' } }
    $m = [regex]::Match($Brut, '^(\d+)[-_ ]+(.*)$')
    if ($m.Success) {
        return @{ code = $m.Groups[1].Value; nom = ($m.Groups[2].Value -replace '[-_]', ' ').Trim() }
    }
    return @{ code = ''; nom = ($Brut -replace '[-_]', ' ').Trim() }
}

function Get-TypeSousReseau {
    param([string]$Texte)
    $t = "$Texte".ToLowerInvariant()
    if ($t -match 'hds|datacenter|data center') { return 'datacenter' }
    if ($t -match 'dmz')                         { return 'dmz' }
    if ($t -match 'serveur')                     { return 'serveurs' }
    if ($t -match 'vpn|4g|mobile')               { return 'vpn' }
    if ($t -match 'wifi|wi-fi')                  { return 'wifi' }
    return 'site'
}

# ---------------------------------------------------- inventaire Active Directory

function Get-InventaireAD {
    param([switch]$Demo)

    if ($Demo) { return Get-InventaireDemo }

    $inv = [ordered]@{
        disponible = $false
        domaine    = ''
        message    = ''
        sites      = @()
        parc       = @{ total = 0; postes = 0; serveurs = 0; parSysteme = @() }
        controleurs = @()
    }

    try {
        $racine = [adsi]'LDAP://RootDSE'
        $conf   = [string]$racine.configurationNamingContext.Value
        $defaut = [string]$racine.defaultNamingContext.Value
        $inv.domaine = ($defaut -replace 'DC=', '' -replace ',', '.')
        $inv.disponible = $true

        # Sous-réseaux de sites
        $rech = [adsisearcher]::new([adsi]"LDAP://CN=Subnets,CN=Sites,$conf", '(objectClass=subnet)')
        $rech.PageSize = 500
        [void]$rech.PropertiesToLoad.AddRange(@('name', 'siteobject', 'description', 'location'))
        $sites = foreach ($e in $rech.FindAll()) {
            $cidr  = [string]$e.Properties['name'][0]
            $desc  = if ($e.Properties.Contains('description')) { [string]$e.Properties['description'][0] } else { '' }
            $so    = if ($e.Properties.Contains('siteobject'))  { [string]$e.Properties['siteobject'][0] } else { '' }
            $siteB = ($so -replace '^CN=([^,]+),.*', '$1')
            $n     = Get-NomSite -Brut $siteB
            [pscustomobject]@{
                code = $n.code
                nom  = if ($n.nom) { $n.nom } else { $cidr }
                cidr = $cidr
                type = Get-TypeSousReseau -Texte "$siteB $desc"
                note = $desc
            }
        }
        $inv.sites = @($sites | Sort-Object { if ($_.code) { [int]$_.code } else { 9999 } })

        # Ordinateurs : histogramme par système, poste vs serveur
        $rc = [adsisearcher]::new([adsi]"LDAP://$defaut", '(objectCategory=computer)')
        $rc.PageSize = 1000
        [void]$rc.PropertiesToLoad.AddRange(@('operatingsystem', 'useraccountcontrol'))
        $parSysteme = @{}
        $total = 0; $serveurs = 0
        foreach ($e in $rc.FindAll()) {
            $uac = if ($e.Properties.Contains('useraccountcontrol')) { [int]$e.Properties['useraccountcontrol'][0] } else { 0 }
            if ($uac -band 0x2) { continue }   # compte désactivé : ignoré
            $os = if ($e.Properties.Contains('operatingsystem')) { [string]$e.Properties['operatingsystem'][0] } else { '(inconnu)' }
            if (-not $os) { $os = '(inconnu)' }
            if (-not $parSysteme.ContainsKey($os)) { $parSysteme[$os] = 0 }
            $parSysteme[$os]++
            $total++
            if ($os -match 'Server') { $serveurs++ }
        }
        $inv.parc.total      = $total
        $inv.parc.serveurs   = $serveurs
        $inv.parc.postes     = $total - $serveurs
        $inv.parc.parSysteme = @(
            $parSysteme.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object {
                [pscustomobject]@{ systeme = $_.Key; nombre = $_.Value }
            }
        )

        # Contrôleurs de domaine
        try {
            $dom = [System.DirectoryServices.ActiveDirectory.Domain]::GetCurrentDomain()
            $inv.controleurs = @($dom.DomainControllers | ForEach-Object {
                [pscustomobject]@{ nom = $_.Name; ip = $_.IPAddress; site = $_.SiteName }
            })
        } catch { }
    }
    catch {
        $inv.disponible = $false
        $inv.message = "Annuaire injoignable : $($_.Exception.Message)"
    }

    return $inv
}

# ------------------------------------------------------- contrôles de santé

function Get-CiblesInfra {
    param($Config, $Inventaire)
    $cibles = [System.Collections.Generic.List[object]]::new()

    # Contrôleurs de domaine (annuaire)
    foreach ($dc in @($Inventaire.controleurs)) {
        if (-not $dc.ip) { continue }
        $cibles.Add([pscustomobject]@{
            categorie = 'Annuaire'; libelle = $dc.nom; hote = $dc.ip
            ports = @(
                [pscustomobject]@{ port = 389; nom = 'LDAP' },
                [pscustomobject]@{ port = 53;  nom = 'DNS' },
                [pscustomobject]@{ port = 445; nom = 'SMB' }
            )
            critique = $true
        })
    }

    # Passerelles des interfaces locales (réseau)
    try {
        foreach ($ipc in Get-NetIPConfiguration -ErrorAction Stop) {
            $gw = $ipc.IPv4DefaultGateway.NextHop
            if ($gw) {
                $cibles.Add([pscustomobject]@{
                    categorie = 'Réseau'; libelle = "Passerelle $($ipc.InterfaceAlias)"; hote = $gw
                    ports = @(); critique = $true
                })
            }
        }
    } catch { }

    # Cibles supplémentaires (config.json) : bases de données, hyperviseurs, etc.
    foreach ($c in @($Config.cibles)) {
        if (-not $c.hote) { continue }
        $ports = @()
        if ($c.PSObject.Properties.Name -contains 'ports' -and $c.ports) {
            $ports = @($c.ports | ForEach-Object { [pscustomobject]@{ port = [int]$_; nom = "$_" } })
        }
        $cibles.Add([pscustomobject]@{
            categorie = if ($c.categorie) { $c.categorie } else { 'Autres' }
            libelle   = if ($c.libelle)   { $c.libelle }   else { $c.hote }
            hote      = $c.hote
            ports     = $ports
            critique  = [bool]$c.critique
        })
    }

    return $cibles
}

function Test-Infra {
    param($Config, $Inventaire, [switch]$Demo)

    if ($Demo) { return Test-InfraDemo -Inventaire $Inventaire }

    $cibles = Get-CiblesInfra -Config $Config -Inventaire $Inventaire
    $controles = foreach ($c in $cibles) {
        $ms = Test-Ping -Hote $c.hote -DelaiMs 1000
        $pingOk = $ms -ge 0
        $detailsPorts = @()
        $portKo = $false
        foreach ($p in @($c.ports)) {
            $ouvert = Test-Tcp -Hote $c.hote -Port $p.port -DelaiMs 1200
            if (-not $ouvert) { $portKo = $true }
            $detailsPorts += [pscustomobject]@{ port = $p.port; nom = $p.nom; ouvert = $ouvert }
        }
        $etat = if (-not $pingOk) { if ($c.critique) { 'critique' } else { 'alerte' } }
                elseif ($portKo)  { 'alerte' }
                else              { 'ok' }
        [pscustomobject]@{
            id        = ($c.categorie + '-' + $c.libelle) -replace '[^A-Za-z0-9]', '-'
            categorie = $c.categorie
            libelle   = $c.libelle
            hote      = $c.hote
            etat      = $etat
            ms        = $ms
            ports     = @($detailsPorts)
            vu        = (Get-Date).ToString('o')
        }
    }

    # DNS : résolution via chaque serveur DNS déclaré.
    # La requête est forgée à la main en UDP plutôt que confiée à Resolve-DnsName :
    # ce cmdlet n'existe que sous Windows, et le contrôle DNS disparaissait donc
    # en conteneur Linux — silencieusement, ce qui est pire qu'une panne visible.
    try {
        $serveursDns = @(Get-ServeursDns -Config $Config)
        $nomTest = if ($Inventaire.domaine) { $Inventaire.domaine } else { 'localhost' }
        foreach ($srv in $serveursDns) {
            $t0 = Get-Date
            $ok = Test-ResolutionDns -Serveur $srv -Nom $nomTest -DelaiMs 2500
            $controles += [pscustomobject]@{
                id = "DNS-$srv" -replace '[^A-Za-z0-9]', '-'
                categorie = 'DNS'; libelle = "Résolution via $srv"; hote = $srv
                etat = if ($ok) { 'ok' } else { 'critique' }
                ms = [int]((Get-Date) - $t0).TotalMilliseconds
                ports = @(); vu = (Get-Date).ToString('o')
            }
        }
    } catch { }

    return @($controles)
}

# --------------------------------------------------------------- mode démo

function Get-InventaireDemo {
    # (lot 197) les sites de la démonstration (moteur/Demo.ps1) : une organisation et des noms inventés — avant, la démo
    # reprenait des noms de sites de la Fondation
    $sites = if (Get-Command Get-SitesDemo -ErrorAction Ignore) { @(Get-SitesDemo) } else { @() }
    return [ordered]@{
        disponible  = $true
        domaine     = 'horizon.local'
        message     = 'Données de démonstration (aucun réseau sollicité).'
        sites       = $sites
        parc        = @{
            total = 77; postes = 67; serveurs = 10
            parSysteme = @(
                [pscustomobject]@{ systeme = 'Windows 11 Entreprise'; nombre = 51 },
                [pscustomobject]@{ systeme = 'Windows 10 Entreprise'; nombre = 16 },
                [pscustomobject]@{ systeme = 'Windows Server 2022 Standard'; nombre = 5 },
                [pscustomobject]@{ systeme = 'Windows Server 2019 Standard'; nombre = 2 },
                [pscustomobject]@{ systeme = 'Autres'; nombre = 3 }
            )
        }
        controleurs = @(
            [pscustomobject]@{ nom = 'AD-01.horizon.local'; ip = '10.20.254.10'; site = 'Salle-serveurs' },
            [pscustomobject]@{ nom = 'AD-02.horizon.local'; ip = '10.20.254.11'; site = 'Salle-serveurs' }
        )
    }
}

function Test-InfraDemo {
    param($Inventaire)
    # (lot 197) les contrôles de santé de la démonstration : rien n'est sondé, tout va bien — ce qui tombe, c'est le
    # scénario du parc (moteur/Demo.ps1) qui le joue, sur les machines elles-mêmes
    $modeles = @(
        @{ cat = 'Annuaire'; lib = 'AD-01.horizon.local'; hote = '10.20.254.10'; ms = 1 },
        @{ cat = 'Annuaire'; lib = 'AD-02.horizon.local'; hote = '10.20.254.11'; ms = 2 },
        @{ cat = 'DNS'; lib = 'Résolution via AD-01'; hote = '10.20.254.10'; ms = 4 },
        @{ cat = 'DNS'; lib = 'Résolution via AD-02'; hote = '10.20.254.11'; ms = 5 },
        @{ cat = 'Bases de données'; lib = 'SQL Server (SRV-SQL)'; hote = '10.20.254.14'; ms = 3 },
        @{ cat = 'Hyperviseurs'; lib = 'Proxmox HV-01'; hote = '10.20.254.20'; ms = 2 },
        @{ cat = 'Hyperviseurs'; lib = 'Proxmox HV-02'; hote = '10.20.254.21'; ms = 2 },
        @{ cat = 'Services'; lib = 'Intranet'; hote = '10.20.254.17'; ms = 6 }
    )
    $i = 0
    foreach ($m in $modeles) {
        $i++
        [pscustomobject]@{
            id = "demo-$i"; categorie = $m.cat; libelle = $m.lib; hote = $m.hote
            etat = 'ok'; ms = [int]$m.ms + (Get-Random -Minimum 0 -Maximum 3); ports = @(); vu = (Get-Date).ToString('o')
        }
    }
}
# ====================================================================
#  Relevé réseau — balayage d'un sous-réseau choisi par l'administrateur.
#  Ping concurrent par lots, puis sondage TCP des hôtes qui répondent et
#  résolution inverse. Lancé à la demande, jamais en automatique.
# ====================================================================

$script:SERVICES_PORT = @{
    21='FTP'; 22='SSH'; 23='Telnet'; 25='SMTP'; 53='DNS'; 80='HTTP'; 88='Kerberos'
    110='POP3'; 135='RPC Windows'; 139='NetBIOS'; 143='IMAP'; 161='SNMP'; 389='LDAP'
    443='HTTPS'; 445='Partage SMB'; 465='SMTPS'; 587='SMTP'; 515='Impression'; 631='IPP'
    636='LDAPS'; 993='IMAPS'; 995='POP3S'; 1433='SQL Server'; 1521='Oracle'; 3306='MySQL'
    3389='Bureau a distance'; 5432='PostgreSQL'; 5900='VNC'; 5985='WinRM'; 6379='Redis'
    8006='Proxmox'; 8080='HTTP (8080)'; 8443='HTTPS (8443)'; 9100='Impression'; 27017='MongoDB'
    5060='SIP (telephonie)'; 5061='SIP/TLS'
    5666='Agent NRPE'; 12489='Agent NSClient++'
}

function Get-TypeHote {
    param([int[]]$Ports)
    # Les ports fantômes du mandataire du pare-feu (21, 25, 80, 110, 143, 443,
    # 445, 5060 tous ensemble) sont retirés d'abord : c'est ce qui reste qui
    # décrit la machine. Sans ce tri, 1 100 machines des sites distants
    # tombaient en « Hôte » ou en « Machine Windows » (mesuré le 2026-10-30).
    $p = @(Get-PortsReels -Ports @($Ports) -Fantomes @() -Confirmes @())
    # Certains pare-feu/IPS acceptent la connexion TCP sur TOUS les ports : l'hôte
    # paraît alors tout héberger (FTP + SMTP + POP3 + SIP + ...). Au-delà d'un
    # seuil, l'empreinte n'est plus exploitable : on ne déduit plus de rôle.
    if ($p.Count -ge 10) { return 'Hote' }
    if ($p -contains 8006) { return 'Hyperviseur' }
    if (($p -contains 389) -and ($p -contains 88)) { return 'Controleur de domaine' }
    if (@($p | Where-Object { $_ -in 1433,1521,3306,5432,27017,6379 }).Count) { return 'Base de donnees' }
    if (@($p | Where-Object { $_ -in 9100,515,631 }).Count) { return 'Imprimante' }
    # SIP seulement si la machine ne se comporte pas comme un poste/serveur Windows
    if (($p -contains 5060 -or $p -contains 5061) -and -not @($p | Where-Object { $_ -in 445,3389,135,5985 }).Count) { return 'Telephone IP' }
    if (@($p | Where-Object { $_ -in 3389,445,135,5985,139 }).Count) { return 'Machine Windows' }
    if ($p -contains 22) { return 'Hote Linux / SSH' }
    if (@($p | Where-Object { $_ -in 80,443,8080,8443 }).Count) { return 'Serveur web' }
    if ($p -contains 161) { return 'Equipement reseau' }
    if ($p.Count) { return 'Hote' }
    return 'Hote (ports fermes)'
}

function Get-AdressesCidr {
    param([string]$Cidr, [int]$Max = 1024)
    $parts = $Cidr -split '/'
    if ($parts.Count -ne 2) { throw "CIDR invalide : $Cidr" }
    $octets = [System.Net.IPAddress]::Parse($parts[0].Trim()).GetAddressBytes()
    [array]::Reverse($octets)
    $baseInt = [uint64]([BitConverter]::ToUInt32($octets, 0))
    $prefixe = [int]$parts[1]
    if ($prefixe -lt 0 -or $prefixe -gt 32) { throw "Prefixe invalide : /$prefixe" }
    $h = 32 - $prefixe
    $reseau = [uint64](($baseInt -shr $h) -shl $h)
    $taille = [uint64][math]::Pow(2, $h)
    $debut = if ($prefixe -le 30) { $reseau + 1 } else { $reseau }
    $fin   = if ($prefixe -le 30) { $reseau + $taille - 2 } else { $reseau + $taille - 1 }
    $liste = [System.Collections.Generic.List[string]]::new()
    for ($i = $debut; $i -le $fin -and $liste.Count -lt $Max; $i++) {
        $b = [BitConverter]::GetBytes([uint32]$i); [array]::Reverse($b)
        $liste.Add(([System.Net.IPAddress]::new($b)).ToString())
    }
    return $liste
}

function Test-Ports {
    param([string]$Hote, [int[]]$Ports, [int]$DelaiMs = 800)
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "Test-Ports $Hote`n") } catch {} }; return @() }   # (verrou de la démonstration)
    $clients = @{}; $tasks = @{}
    foreach ($p in $Ports) {
        $c = [System.Net.Sockets.TcpClient]::new()
        $clients[$p] = $c
        try { $tasks[$p] = $c.ConnectAsync($Hote, $p) } catch { $tasks[$p] = $null }
    }
    $valides = @($tasks.Values | Where-Object { $_ })
    if ($valides.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll($valides, $DelaiMs + 300) } catch {} }
    $ouverts = foreach ($p in $Ports) {
        $t = $tasks[$p]
        if ($t -and $t.Status -eq 'RanToCompletion' -and $clients[$p].Connected) { $p }
    }
    foreach ($c in $clients.Values) { try { $c.Close() } catch {} }
    return @($ouverts | Sort-Object)
}

function Resolve-Inverse {
    param([string]$Ip)
    try { $t = [System.Net.Dns]::GetHostEntryAsync($Ip); if ($t.Wait(300)) { $n = $t.Result.HostName; if ($n -and $n -ne $Ip) { return $n } } } catch {}
    $nb = Resolve-NomNetBios -Ip $Ip
    if ($nb) { return $nb }
    return $null
}

function New-Decouverte {
    param([string]$Cidr)
    $adresses = Get-AdressesCidr -Cidr $Cidr -Max 1024
    $tronque = $adresses.Count -ge 1024
    return @{
        enCours = $true; cidr = $Cidr
        adresses = $adresses; index = 0; total = $adresses.Count; repondus = 0
        hotes = [System.Collections.Generic.List[object]]::new()
        debut = (Get-Date).ToString('o'); tronque = $tronque
        message = "Releve de $Cidr en cours..."
    }
}

function Step-Decouverte {
    param($Scan, [int[]]$Ports, [int]$Taille = 32)
    if (-not $Scan -or -not $Scan.enCours) { return }
    $fin = [math]::Min($Scan.index + $Taille, $Scan.adresses.Count)
    $lot = @($Scan.adresses[$Scan.index..($fin - 1)])
    if ($env:PHARE_DEMO -eq '1') { $lot = @($lot | Where-Object { [string]$_ -match '^127\.' }) }   # en démonstration, rien hors de la boucle locale

    # phase 1 : ping du lot, en parallèle
    $pings = @{}
    foreach ($ip in $lot) { try { $pings[$ip] = ([System.Net.NetworkInformation.Ping]::new()).SendPingAsync($ip, 600) } catch { $pings[$ip] = $null } }
    $vp = @($pings.Values | Where-Object { $_ })
    if ($vp.Count) { try { [System.Threading.Tasks.Task]::WaitAll($vp, 1500) } catch {} }
    $repondeurs = foreach ($ip in $lot) { $t = $pings[$ip]; if ($t -and $t.Status -eq 'RanToCompletion' -and $t.Result.Status -eq 'Success') { $ip } }
    $repondeurs = @($repondeurs)

    # ÉTALONNAGE du sous-réseau, une fois par relevé. Deux adresses qui ne
    # répondent pas au ping sont sondées sur les mêmes ports : ce qui « s'ouvre »
    # sur une adresse vide est un fantôme du pare-feu (son mandataire accepte la
    # connexion pour n'importe quelle adresse), pas un service. Deux adresses,
    # et seulement les ports ouverts sur LES DEUX : une machine réelle qui
    # bouderait le ping ne fausse pas le résultat.
    # (config.json : decouverte.identification = false coupe l'étalonnage et les
    # dialogues de protocole ; le relevé redevient un simple ping + connexion TCP)
    if ($script:IdentificationActive -ne $false -and (-not $Scan.ContainsKey('fantomes') -or $null -eq $Scan.fantomes)) {
        $muettes = @($lot | Where-Object { $_ -notin $repondeurs } | Select-Object -Last 2)
        if ($muettes.Count -ge 2) {
            $o1 = @(Test-Ports -Hote $muettes[0] -Ports $Ports -DelaiMs 900)
            $o2 = @(Test-Ports -Hote $muettes[1] -Ports $Ports -DelaiMs 900)
            $Scan.fantomes = @($o1 | Where-Object { $_ -in $o2 })
            $Scan.etalonnage = ($muettes -join ', ')
        }
    }

    if ($repondeurs.Count) {
        # phase 2 : sondage TCP de tous les répondeurs à la fois
        $cli = @{}; $tk = @{}
        foreach ($ip in $repondeurs) { foreach ($p in $Ports) { $k = "$ip|$p"; $c = [System.Net.Sockets.TcpClient]::new(); $cli[$k] = $c; try { $tk[$k] = $c.ConnectAsync($ip, $p) } catch { $tk[$k] = $null } } }
        $vt = @($tk.Values | Where-Object { $_ })
        if ($vt.Count) { try { [System.Threading.Tasks.Task]::WaitAll($vt, 1000) } catch {} }
        # phase 3 : résolution inverse, en parallèle
        $dns = @{}
        foreach ($ip in $repondeurs) { try { $dns[$ip] = [System.Net.Dns]::GetHostEntryAsync($ip) } catch { $dns[$ip] = $null } }
        $vd = @($dns.Values | Where-Object { $_ })
        if ($vd.Count) { try { [System.Threading.Tasks.Task]::WaitAll($vd, 600) } catch {} }

        # phase 3bis : pour tout ce que le DNS n'a pas nommé, on demande à la
        # machine elle-même. Les sous-réseaux sans zone inverse n'ont aucun
        # enregistrement PTR : sans ce repli, des parcs entiers restent anonymes.
        $sansNom = foreach ($ip in $repondeurs) {
            $dt = $dns[$ip]; $n = $null
            if ($dt -and $dt.Status -eq 'RanToCompletion') { try { $n = $dt.Result.HostName } catch {} }
            if (-not $n -or $n -eq $ip) { $ip }
        }
        $netbios = Resolve-NomsNetBios -Adresses @($sansNom)

        $ouvertsPar = @{}; $nomPar = @{}
        foreach ($ip in $repondeurs) {
            $ouverts = foreach ($p in $Ports) { $k = "$ip|$p"; $t = $tk[$k]; if ($t -and $t.Status -eq 'RanToCompletion' -and $cli[$k].Connected) { $p } }
            foreach ($p in $Ports) { try { $cli["$ip|$p"].Close() } catch {} }
            $ouvertsPar[$ip] = @($ouverts | Sort-Object)
            $nom = $null; $dt = $dns[$ip]
            if ($dt -and $dt.Status -eq 'RanToCompletion') { try { $nom = $dt.Result.HostName } catch {} }
            if ((-not $nom -or $nom -eq $ip) -and $netbios.ContainsKey($ip)) { $nom = $netbios[$ip] }
            if ($nom -eq $ip) { $nom = $null }
            $nomPar[$ip] = $nom
        }

        # phase 4 : IDENTIFICATION, en parlant les protocoles (Sondes.ps1).
        # - chaque port suspect d'être un fantôme du pare-feu est confirmé ou écarté ;
        # - 445 est toujours interrogé : la négociation SMB dit le nom de la
        #   machine et sa version de Windows, sans identifiant ;
        # - une machine sans nom montre sa page web (titre, certificat) ;
        # - tout le monde reçoit la question Ubiquiti (UDP 10001).
        $paires = [System.Collections.Generic.List[string]]::new()
        $fantPar = @{}
        foreach ($ip in $repondeurs) {
            $ouv = $ouvertsPar[$ip]
            $fant = if ($Scan.ContainsKey('fantomes') -and $null -ne $Scan.fantomes) { @($Scan.fantomes) }
                    elseif (@($script:PORTS_MANDATAIRE | Where-Object { $_ -in $ouv }).Count -eq $script:PORTS_MANDATAIRE.Count) { $script:PORTS_MANDATAIRE }
                    else { @() }
            $fantPar[$ip] = $fant
            foreach ($p in $ouv) {
                $aConfirmer = ($p -in $fant) -and ($p -in [PhareSondes]::Confirmables)
                $smb = ($p -eq 445)
                $web = (-not $nomPar[$ip]) -and ($p -in @(80, 443, 8080, 8443))
                # (lot 104) la bannière d'un service d'administration dit souvent l'appareil : « SSH-2.0-cryptlib » (carte d'onduleur
                # APC), « dropbear_0.48 » (Linux embarqué de 2006), « OpenSSH … Raspbian » ; lue sans rien envoyer
                $ban = (-not $nomPar[$ip]) -and ($p -in @(21, 22, 23))
                if ($aConfirmer -or $smb -or $web -or $ban) { $paires.Add("${ip}:$p") }
            }
        }
        $ident = @{}
        if ($script:IdentificationActive -eq $false) { $paires.Clear() }
        try {
            $ubntCibles = if ($script:IdentificationActive -eq $false) { @() } else { $repondeurs }
            foreach ($r in [PhareSondes]::Identifier([string[]]$paires.ToArray(), [string[]]$ubntCibles, 2000, 128)) {
                $ipR = [string]$r['ip']
                if (-not $ident.ContainsKey($ipR)) { $ident[$ipR] = [System.Collections.Generic.List[object]]::new() }
                $ident[$ipR].Add($r)
            }
        } catch {}

        foreach ($ip in $repondeurs) {
            $rs = if ($ident.ContainsKey($ip)) { @($ident[$ip]) } else { @() }
            $conf = @($rs | Where-Object { $_['ok'] -eq '1' -and $_['port'] -ne '10001' } | ForEach-Object { [int]$_['port'] })
            $reels = @(Get-PortsReels -Ports $ouvertsPar[$ip] -Fantomes $fantPar[$ip] -Confirmes $conf | Sort-Object)
            $smb = $null; $web = $null; $ubnt = $null; $bann = $null
            foreach ($r in $rs) {
                if ($r['ok'] -ne '1') { continue }
                # (lot 104) les bannières des ports d'administration (21, 22, 23), gardées comme preuve
                if ($r['port'] -in @('21', '22', '23') -and $r['banniere']) {
                    if ($null -eq $bann) { $bann = [ordered]@{} }
                    $bann[[string]$r['port']] = ([string]$r['banniere']).Substring(0, [math]::Min(100, ([string]$r['banniere']).Length))
                    continue
                }
                if ($r['port'] -eq '445' -and ($r.ContainsKey('smbNom') -or $r.ContainsKey('smbVersion'))) {
                    $smb = [ordered]@{ nom = $r['smbNom']; domaine = $r['smbDomaine']; dnsNom = $r['smbDnsNom']; dnsDomaine = $r['smbDnsDomaine']; version = $r['smbVersion']; dialecte = $r['smbDialecte'] }
                }
                elseif ($r['port'] -eq '10001') {
                    $ubnt = [ordered]@{ modele = $r['modele']; plateforme = $r['plateforme']; nom = $r['nom']; firmware = $r['firmware']; mac = $r['mac'] }
                }
                elseif (($r.ContainsKey('titre') -or $r.ContainsKey('serveur') -or $r.ContainsKey('certSujet')) -and $r['port'] -ne '5060') {
                    if ($null -eq $web) { $web = [ordered]@{ port = [int]$r['port']; titre = $r['titre']; serveur = $r['serveur']; certSujet = $r['certSujet']; certEmetteur = $r['certEmetteur']; redirige = $r['redirige']; page = $r['page'] } }
                    else {
                        # Les ports se COMPLÈTENT : la page du 80 renvoie vers 443, et c'est
                        # le certificat du 443 qui dit l'appareil (10.10.35.239 : « 301 Moved
                        # Permanently » en 80, Siemens Desigo PXM30.E en 443 — perdu jusqu'ici).
                        foreach ($cle in 'serveur', 'certSujet', 'certEmetteur', 'redirige', 'page') { if (-not $web[$cle] -and $r[$cle]) { $web[$cle] = $r[$cle] } }
                        if ($r['titre'] -and (-not $web.titre -or [string]$web.titre -match '(?i)^(30\d|moved|found|redirect)')) { $web.titre = $r['titre'] }
                    }
                }
                elseif ($r['port'] -eq '5060' -and $r.ContainsKey('serveur') -and $null -eq $web) {
                    $web = [ordered]@{ port = 5060; titre = $null; serveur = $r['serveur'] }
                }
            }
            $nom = $nomPar[$ip]
            # sans DNS ni NetBIOS, la machine se nomme elle-même : en SMB, ou par la découverte Ubiquiti
            if (-not $nom -and $smb) { $nom = if ($smb.dnsNom) { $smb.dnsNom } else { $smb.nom } }
            if (-not $nom -and $ubnt -and $ubnt.nom) { $nom = $ubnt.nom }
            # … ou dans son certificat : un switch de la FMT (CN=SW3506, 02/11)
            if (-not $nom -and $web -and [string]$web.certSujet -match 'CN=(SW\d{3,})\b') { $nom = $Matches[1] }
            $Scan.repondus++
            $Scan.hotes.Add([pscustomobject]@{
                ip = $ip; nom = $nom; type = (Get-TypeHote -Ports $reels)
                services = @($reels | ForEach-Object { $n = $script:SERVICES_PORT[$_]; if (-not $n) { $n = "port $_" }; @{ port = $_; nom = $n } })
                ms = [int]$pings[$ip].Result.RoundtripTime; vu = (Get-Date).ToString('o')
                smb = $smb; web = $web; ubnt = $ubnt; bannieres = $bann
                fantomes = @($ouvertsPar[$ip] | Where-Object { $_ -notin $reels })
            })
        }
    }

    $Scan.index = $fin
    if ($Scan.index -ge $Scan.adresses.Count) {
        $Scan.enCours = $false
        $Scan.message = "Releve termine : $($Scan.repondus) hote(s) sur $($Scan.total) adresse(s)"
    } else {
        $Scan.message = "Releve de $($Scan.cidr) : $($Scan.index)/$($Scan.total) adresses, $($Scan.repondus) hote(s)"
    }
}

function Format-Decouverte {
    param($Scan)
    if (-not $Scan) { return $null }
    $prog = if ($Scan.total) { [math]::Round($Scan.index / $Scan.total, 3) } else { 0 }
    return @{
        enCours = $Scan.enCours; cidr = $Scan.cidr; message = $Scan.message
        total = $Scan.total; repondus = $Scan.repondus; progression = $prog
        tronque = $Scan.tronque; debut = $Scan.debut
        auto = [bool]$Scan.auto
        hotes = @($Scan.hotes | Sort-Object { try { [version]($_.ip) } catch { $_.ip } })
    }
}

# ====================================================================
#  Supervision continue : magasin de machines et re-vérification.
# ====================================================================

function Test-PingMulti {
    # Par LOTS : lancer plusieurs centaines de pings d'un coup sature le pool de
    # threads quand d'autres collectes tournent, et produit de faux « injoignable ».
    #
    # DEUX PIÈGES CORRIGÉS ICI, mesurés sur le parc (75 alertes ouvertes puis
    # refermées en moins d'une minute, toutes fausses) :
    #  1. les objets Ping n'étaient JAMAIS libérés — chacun détient une socket
    #     brute, à raison de 161 par cycle toutes les 30 s ; au bout de quelques
    #     heures, des lots entiers échouaient d'un coup ;
    #  2. WaitAll échouait pour TOUT le lot, et comme les hôtes sont rangés dans
    #     l'ordre de découverte, un lot = un ou deux sous-réseaux : plusieurs
    #     sites basculaient donc ensemble, ce qui ressemblait à une panne réseau.
    # D'où une marge d'attente plus large et une libération systématique.
    param([string[]]$Hotes, [int]$DelaiMs = 1500, [int]$Lot = 30)
    $res = @{}
    $liste = @($Hotes)
    if ($env:PHARE_DEMO -eq '1') { foreach ($x in @($liste | Where-Object { [string]$_ -notmatch '^127\.' })) { $res[[string]$x] = -1; if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "Test-PingMulti $x`n") } catch {} } }; $liste = @($liste | Where-Object { [string]$_ -match '^127\.' }) }   # (verrou de la démonstration)
    for ($d = 0; $d -lt $liste.Count; $d += $Lot) {
        $f = [math]::Min($d + $Lot, $liste.Count) - 1
        $tranche = @($liste[$d..$f])
        $t = @{}
        $pings = [System.Collections.Generic.List[object]]::new()
        try {
            foreach ($ip in $tranche) {
                try {
                    $p = [System.Net.NetworkInformation.Ping]::new()
                    $pings.Add($p)
                    $t[$ip] = $p.SendPingAsync($ip, $DelaiMs)
                } catch { $t[$ip] = $null }
            }
            $v = @($t.Values | Where-Object { $_ })
            if ($v.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll($v, $DelaiMs + 2500) } catch {} }
            foreach ($ip in $tranche) {
                $tt = $t[$ip]
                $res[$ip] = if ($tt -and $tt.Status -eq 'RanToCompletion' -and $tt.Result.Status -eq 'Success') { [int]$tt.Result.RoundtripTime } else { -1 }
            }
        }
        finally {
            # libérer les sockets avant le lot suivant, sans attendre le ramasse-miettes
            foreach ($p in $pings) { try { $p.Dispose() } catch {} }
        }
    }
    return $res
}

# Un ping qui rate sous charge n'est pas une panne. On repasse donc les SEULS
# échecs dans une seconde salve, plus patiente et par petits paquets : en régime
# normal les échecs sont rares, le surcoût est négligeable, et les faux
# « injoignable » — qui se résolvaient tout seuls dix secondes plus tard —
# disparaissent. La salve de confirmation est bornée : si des dizaines d'hôtes
# tombent d'un coup, c'est une vraie panne (ou un lien coupé), inutile d'y
# passer une minute.
function Test-PingConfirme {
    param(
        [string[]]$Hotes,
        [int]$DelaiMs = 1500,
        [int]$Lot = 40,
        [int]$DelaiConfirmationMs = 2500,
        [int]$MaxConfirmes = 80
    )
    $res = Test-PingMulti -Hotes $Hotes -DelaiMs $DelaiMs -Lot $Lot
    $rates = @($res.Keys | Where-Object { $res[$_] -lt 0 })
    if ($rates.Count -eq 0) { return $res }
    $aRefaire = @($rates | Select-Object -First $MaxConfirmes)
    Start-Sleep -Milliseconds 300   # laisser retomber la charge du premier passage
    $second = Test-PingMulti -Hotes $aRefaire -DelaiMs $DelaiConfirmationMs -Lot $Lot
    foreach ($ip in $aRefaire) { if ($second[$ip] -ge 0) { $res[$ip] = $second[$ip] } }
    return $res
}

# Le journal est écrit en AJOUT SEUL : sans purge, il grossit indéfiniment
# (environ 300 lignes par jour, soit plus de cent mille sur un an). On ne garde
# que les N derniers jours.
#
# La date est extraite par expression régulière et comparée sous forme de chaîne
# « aaaa-mm-jj » : relire chaque ligne avec ConvertFrom-Json coûterait des
# minutes pour un résultat identique. Une ligne dont on ne sait pas lire la date
# est CONSERVÉE : on ne détruit pas à l'aveugle.
function Compress-Journal {
    param([Parameter(Mandatory)][string]$Chemin, [int]$Jours = 365)
    if ($Jours -le 0) { return 0 }
    if (-not [IO.File]::Exists($Chemin)) { return 0 }
    $limite = (Get-Date).AddDays(-$Jours).ToString('yyyy-MM-dd')
    $garde = [System.Collections.Generic.List[string]]::new()
    $supprimees = 0
    try {
        foreach ($l in [IO.File]::ReadAllLines($Chemin)) {
            if (-not $l) { continue }
            $m = [regex]::Match($l, '"date"\s*:\s*"(\d{4}-\d{2}-\d{2})')
            if (-not $m.Success) { $garde.Add($l); continue }
            if ($m.Groups[1].Value -lt $limite) { $supprimees++ } else { $garde.Add($l) }
        }
    } catch { return 0 }
    if ($supprimees -eq 0) { return 0 }
    try {
        [IO.File]::WriteAllLines("$Chemin.tmp", $garde)
        [IO.File]::Move("$Chemin.tmp", $Chemin, $true)
    } catch { return 0 }
    return $supprimees
}

function Est-Serveur {
    param([string]$Type)
    return ($Type -in @('Base de donnees', 'Hyperviseur', 'Controleur de domaine', 'Serveur web', 'Equipement reseau', 'Serveur Windows', 'Serveur Linux', 'Pare-feu'))
}

# ====================================================================
#  Moteur d'alertes : chaque alerte porte une RAISON lisible, un cycle
#  de vie (apparition/clôture) et son instant d'apparition « depuis ».
# ====================================================================

$script:frFR = [cultureinfo]'fr-FR'
function Format-Go {
    param([double]$Octets)
    $go = $Octets / 1GB
    if ($go -ge 1024) { return [string]::Format($script:frFR, '{0:0.#} To', $go / 1024) }
    $dec = if ($go -lt 10) { '0.#' } else { '0' }
    return [string]::Format($script:frFR, "{0:$dec} Go", $go)
}
function Format-Duree {
    param([datetime]$Depuis, [datetime]$Maintenant = (Get-Date))
    $ts = $Maintenant - $Depuis
    if ($ts.TotalDays -ge 1) { return ('{0} j' -f [int][math]::Floor($ts.TotalDays)) }
    if ($ts.TotalHours -ge 1) { return ('{0} h' -f [int][math]::Floor($ts.TotalHours)) }
    if ($ts.TotalMinutes -ge 1) { return ('{0} min' -f [int][math]::Floor($ts.TotalMinutes)) }
    return 'quelques secondes'
}

# Lit une date venant du magasin persisté.
# PIÈGE : ConvertFrom-Json rend des [datetime], pas des chaînes. Or le cast
# [string] d'une date PowerShell utilise le format INVARIANT (10/05/2026 pour le
# 5 octobre) tandis que ::Parse lit en culture COURANTE (fr-FR, donc 10 mai).
# Toute date dont le jour est ≤ 12 était ainsi décalée : une machine vue à
# l'instant était annoncée « non vue depuis 148 jours ». On ne repasse donc
# jamais par une chaîne quand la valeur est déjà une date.
function ConvertTo-DateLue {
    param($Valeur)
    if ($null -eq $Valeur) { return $null }
    if ($Valeur -is [datetime]) { return [datetime]$Valeur }
    if ($Valeur -is [datetimeoffset]) { return ([datetimeoffset]$Valeur).LocalDateTime }
    $s = [string]$Valeur
    if (-not $s) { return $null }
    $o = [datetimeoffset]::MinValue
    if ([datetimeoffset]::TryParse($s, [ref]$o)) { return $o.LocalDateTime }
    return $null
}

# Un même poste vu à plusieurs adresses : Phare range les machines par adresse,
# et un portable qui change de site, de bail DHCP ou passe du câble au Wi-Fi
# laissait son ancienne ligne « injoignable » à côté de la nouvelle (164 postes
# sur deux lignes ou plus le 02/11/2026). Les lignes d'un même nom court sont
# fondues dans la plus récemment vue, qui garde ses anciennes adresses.
# Jamais fondue : une ligne encore joignable (un portable sur sa station
# d'accueil ET en Wi-Fi a bien deux adresses), ni une ligne surveillée ou
# épinglée — un choix de l'exploitant, avec ses alertes. Rend les fusions faites.
$script:TypesPostes = @('Poste Windows', 'Machine Windows', 'Hote (ports fermes)')
function Merge-DoublonsPostes {
    param([Parameter(Mandatory)]$Hotes)
    Set-StrictMode -Off   # (les lignes n'ont pas toutes les mêmes clés)
    $groupes = @{}
    foreach ($r in @($Hotes.Values)) {
        if (-not $r.nom -or $r.local -or $r.Contains('unifi') -or [string]$r.type -notin $script:TypesPostes) { continue }
        $court = (([string]$r.nom) -split '\.')[0].Trim().ToUpperInvariant()
        if (-not $court -or $court -match '^\d+$') { continue }
        if (-not $groupes.ContainsKey($court)) { $groupes[$court] = [System.Collections.Generic.List[object]]::new() }
        $groupes[$court].Add($r)
    }
    $fusions = [System.Collections.Generic.List[object]]::new()
    foreach ($g in $groupes.Values) {
        # (deux « ports fermés » du même nom ne disent pas qu'il s'agit d'un poste)
        if ($g.Count -lt 2 -or -not @($g | Where-Object { $_.type -ne 'Hote (ports fermes)' }).Count) { continue }
        # la plus récemment vue d'abord ; à égalité, l'adresse filaire avant celle du Wi-Fi
        $tries = @($g | Sort-Object @{ Expression = { $d = ConvertTo-DateLue $_.dernierVu; if ($d) { $d } else { [datetime]::MinValue } }; Descending = $true }, @{ Expression = { [int]([string]$_.reseau -eq 'Wi-Fi') } })
        $p = $tries[0]
        foreach ($r in @($tries | Select-Object -Skip 1)) {
            # (une seconde adresse trouvée grâce à GLPI est fondue même si elle répond :
            # c'est le même poste, vu par son autre carte)
            if (($r.etat -eq 'ok' -and [string]$r.trouvePar -ne 'glpi') -or $r.surveille -or $r.epingle) { continue }
            # ses anciennes adresses et la sienne, la plus récente d'abord, sans doublon
            $anciennes = @(@($r.anciennesAdresses) + @([ordered]@{ ip = [string]$r.ip; site = [string]$r.site; vu = $(if ($r.dernierVu) { (ConvertTo-DateLue $r.dernierVu).ToString('o') } else { '' }) }) + @($p.anciennesAdresses)) |
                Where-Object { $_ -and $_.ip -and [string]$_.ip -ne [string]$p.ip }
            $vues = @{}
            $p.anciennesAdresses = @($anciennes | Sort-Object { $d = ConvertTo-DateLue $_.vu; if ($d) { $d } else { [datetime]::MinValue } } -Descending |
                    Where-Object { if ($vues.ContainsKey([string]$_.ip)) { $false } else { $vues[[string]$_.ip] = $true; $true } } | Select-Object -First 8)
            # première apparition : la plus ancienne des deux
            $pa = ConvertTo-DateLue $p.premierVu; $ra = ConvertTo-DateLue $r.premierVu
            if ($ra -and (-not $pa -or $ra -lt $pa)) { $p.premierVu = $ra.ToString('o') }
            # ce que l'exploitant avait décidé sur l'ancienne ligne la suit
            if ($r.typeManuel -and -not $p.typeManuel) { $p.type = $r.type; $p.typeManuel = $true }
            elseif ($p.type -eq 'Hote (ports fermes)' -and $r.type -ne 'Hote (ports fermes)' -and -not $p.typeManuel) { $p.type = $r.type }
            if ($r.nomManuel -and -not $p.nomManuel) { $p.nom = $r.nom; $p.nomManuel = $true }
            if ($r.Contains('glpi') -and -not $p.Contains('glpi')) { $p.glpi = $r.glpi }
            $Hotes.Remove([string]$r.ip)
            $fusions.Add([ordered]@{ nom = [string]$p.nom; ip = [string]$r.ip; vers = [string]$p.ip })
        }
    }
    return $fusions
}

# Services dont l'apparition hors documentation mérite qu'on aille voir : bases
# de données exposées, prise de main à distance, protocoles en clair. Tout le
# reste (139 à côté de 445, 515 et 631 sur une imprimante) est du bruit normal.
$script:PORTS_SENSIBLES = @{
    21 = 'FTP'; 23 = 'Telnet'; 1433 = 'SQL Server'; 1521 = 'Oracle'; 3306 = 'MySQL'
    3389 = 'Bureau à distance'; 5432 = 'PostgreSQL'; 5900 = 'VNC'; 6379 = 'Redis'; 27017 = 'MongoDB'
}

function Test-ChampDefini {
    param($Objet, [string]$Cle)
    if ($null -eq $Objet) { return $false }
    if ($Objet -is [System.Collections.IDictionary]) { return ($Objet.Contains($Cle) -and $null -ne $Objet[$Cle]) }
    $p = $Objet.PSObject.Properties[$Cle]
    return ($p -and $null -ne $p.Value)
}

function Get-AlertesMachine {
    param([Parameter(Mandatory)]$Enreg, $Metriques = $null, [Parameter(Mandatory)]$Seuils, [datetime]$Maintenant = (Get-Date),
        # les alertes déjà ouvertes (le magasin de Merge-Alertes), pour l'hystérésis des seuils
        $Ouvertes = $null)
    $ip = [string]$Enreg.ip
    $nom = if ((Test-ChampDefini $Enreg 'nom')) { [string]$Enreg.nom } else { $ip }
    # Le site et la nature de l'équipement voyagent AVEC l'alerte : « 172.16.1.1 »
    # ne dit rien à personne, « 172.16.1.1 · Téléphonie · Routeur » situe
    # immédiatement l'incident, sans avoir à ouvrir la fiche.
    $siteA = if (Test-ChampDefini $Enreg 'site') { [string]$Enreg.site } else { '' }
    $typeA = if (Test-ChampDefini $Enreg 'type') { [string]$Enreg.type } else { '' }
    $rolesA = @()
    if (Test-ChampDefini $Enreg 'roles') { $rolesA = @($Enreg.roles) }
    $nowIso = $Maintenant.ToString('o')
    $out = [System.Collections.Generic.List[object]]::new()
    function _a($type, $grav, $raison, $val) { [ordered]@{ id = "$ip|$type"; cible = $ip; cibleNom = $nom; cibleSite = $siteA; cibleType = $typeA; cibleRoles = $rolesA; gravite = $grav; type = $type; raison = $raison; depuis = $nowIso; valeur = $val } }
    # Hystérésis des seuils (02/11) : une alerte déjà ouverte ne se referme
    # qu'une marge en deçà de son seuil. Le fichier d'échange de titan-veeam,
    # entre 79 et 82 %, s'ouvrait et se refermait cinq fois en trois jours.
    # _marges rend la marge à appliquer au seuil d'alerte et au seuil critique.
    $hyst = if ($Seuils.PSObject.Properties.Name -contains 'hysteresePct' -and $null -ne $Seuils.hysteresePct) { [double]$Seuils.hysteresePct } else { 5 }
    function _marges([string]$type, [double]$m) {
        $o = $null
        if ($null -ne $Ouvertes -and $Ouvertes.Contains("$ip|$type")) { $o = $Ouvertes["$ip|$type"] }
        if ($null -eq $o) { return @(0, 0) }
        return @($m, $(if ([string]$o.gravite -eq 'critique') { $m } else { 0 }))
    }

    $etat = if (Test-ChampDefini $Enreg 'etat') { [string]$Enreg.etat } else { '' }
    $inj = ($etat -eq 'injoignable')

    # Heures de service (05/11) : VATECH et CAISSE, deux PC surveillés qu'on
    # éteint chaque soir, ouvraient chacun une alerte critique par soir,
    # refermée le lendemain matin. Hors de ses heures, une machine éteinte
    # n'ouvre rien ; une alerte ouverte pendant le service reste ouverte
    # jusqu'au retour de la machine (sinon le journal dirait « rétabli »).
    $aHoraires = Test-ChampDefini $Enreg 'horaires'
    $horsService = $aHoraires -and -not (Test-EnService -Horaires $Enreg.horaires -Maintenant $Maintenant)
    $ouverte = { param($t) $null -ne $Ouvertes -and $Ouvertes.Contains("$ip|$t") }

    # Un hôte qui bascule sans arrêt n'est pas « en panne » : sa liaison est
    # mauvaise. Le dire franchement vaut mieux qu'empiler des alertes qui se
    # referment toutes seules — et ça oriente vers le bon diagnostic.
    $bascules = 0
    if (Test-ChampDefini $Enreg 'bascules') { $bascules = @($Enreg.bascules).Count }
    $seuilInstable = if ($Seuils.PSObject.Properties.Name -contains 'basculesParHeure' -and $Seuils.basculesParHeure) { [int]$Seuils.basculesParHeure } else { 4 }
    $instable = ($bascules -ge $seuilInstable)

    if ($instable) {
        if (-not $horsService -or (& $ouverte 'instable')) {
            $out.Add((_a 'instable' 'alerte' "Liaison instable : $bascules changements d'état en une heure (le lien tombe et revient)" $bascules))
        }
    }
    # (lot 97, 19/11 : « quand les routeurs ne ping plus, aussi une alerte pop-up sur la télé ») Un routeur, un pare-feu ou un
    # switch IMPORTANT qui bascule sans arrêt (Kerborchis le 19/11 : 13 changements d'état par heure) n'avait plus d'alerte
    # critique : « liaison instable » prenait la place de « injoignable », et la télé ne s'ouvrait jamais pour sa panne. Ceux-là
    # gardent les deux : l'orange dit que la liaison est mauvaise, le rouge que, là, il ne répond plus. Les autres machines
    # (postes, imprimantes…) restent comme avant : un PC qui bascule n'est pas une panne.
    $garderLaPanne = $false
    if ($instable -and $inj) { $garderLaPanne = ($typeA -in @('Routeur', 'Pare-feu')) -or [bool](Get-ImportanceSwitch $Enreg) }
    if ($inj -and (-not $instable -or $garderLaPanne)) {
        # un appareil UniFi tient son état de son contrôleur, pas du ping
        $parUnifi = (Test-ChampDefini $Enreg 'etatSource') -and [string]$Enreg.etatSource -eq 'unifi'
        # (10/11) … et déconnecté du contrôleur ne veut pas dire éteint : si des
        # appareils connectés le donnent pour lien montant, ou si son adresse répond
        # encore, il fonctionne — c'est le contact avec le contrôleur qui est perdu.
        # Une alerte, pas une panne (Phare.ps1, lecture du contrôleur).
        $encore = $parUnifi -and (Test-ChampDefini $Enreg 'unifi') -and (Test-ChampDefini $Enreg.unifi 'repondEncore') -and [bool]$Enreg.unifi.repondEncore
        $derr = if ($parUnifi -and (Test-ChampDefini $Enreg 'unifi') -and (Test-ChampDefini $Enreg.unifi 'derriere')) { [int]$Enreg.unifi.derriere } else { 0 }
        $txtInj = if ($parUnifi) {
            $eu = if ((Test-ChampDefini $Enreg 'unifi') -and (Test-ChampDefini $Enreg.unifi 'etat')) { [string]$Enreg.unifi.etat } else { '' }
            'Déconnecté du contrôleur UniFi' + $(if ($eu -and $eu -ne 'deconnecte') { " (état : $eu)" } else { '' }) + $(
                if ($derr -ge 1) { ", mais il fonctionne : $derr appareil$(if ($derr -gt 1) { 's' }) branché$(if ($derr -gt 1) { 's' }) derrière lui $(if ($derr -gt 1) { 'répondent' } else { 'répond' }) — c'est le contact avec le contrôleur qui est perdu" }
                elseif ($encore) { ', mais son adresse répond encore — c''est le contact avec le contrôleur qui est perdu, pas le réseau' } else { '' })
        } else { 'Injoignable (aucune réponse au ping)' }
        if ($aHoraires) { $txtInj += " pendant ses heures de service ($(Format-Horaires $Enreg.horaires))" }
        # (ADRIA, 23/12, « oui, simple alerte ») une carte de gestion (iDRAC, iLO…) qui ne répond plus n'arrête aucun service : le
        # serveur a sa propre alerte. À surveiller, pas critique — sauf celle qu'on a désignée à la main (« Important », « Pop-up télé »)
        $gestion = $typeA -eq 'Interface de gestion' -and -not (Test-FenetreChoisie $Enreg)
        if (-not $horsService -or (& $ouverte 'injoignable')) { $out.Add((_a 'injoignable' $(if ($encore -or $derr -ge 1 -or $gestion) { 'alerte' } else { 'critique' }) $txtInj $null)) }
    }

    # Un service ouvert que le schéma réseau ne prévoit pas (MySQL sur le
    # serveur GLPI, Bureau à distance…) n'est PAS une alerte : rien n'est en
    # panne, c'est la documentation qui est en retard. Il figure dans les écarts
    # au schéma (panneau « Réseau et sécurité ») et sur la fiche de la machine.
    # Jusqu'au 30/10, cinq « alertes » de ce genre encombraient « À traiter ».

    if (-not $inj -and (Test-ChampDefini $Enreg 'dernierVu')) {
        try {
            $dv = ConvertTo-DateLue $Enreg.dernierVu
            if ($null -ne $dv) {
                $j = ($Maintenant - $dv).TotalDays
                if ($j -ge $Seuils.nonVuJours) { $out.Add((_a 'non-vu' 'alerte' ("Non vu depuis " + (Format-Duree -Depuis $dv -Maintenant $Maintenant)) ([int][math]::Floor($j)))) }
            }
        } catch {}
    }

    # Onduleur : les valeurs arrivent par le bloc `snmp` de l'enregistrement, et
    # non par `$Metriques` — l'appelant ne transmet que `metriques`, qu'un
    # onduleur n'a pas. Un onduleur passé sur batterie signale une coupure de
    # courant : c'est l'alerte la plus urgente qu'il puisse produire, et elle
    # précède de quelques minutes l'extinction de tout ce qu'il alimente.
    if (-not $inj -and (Test-ChampDefini $Enreg 'snmp') -and (Test-ChampDefini $Enreg.snmp 'onduleur')) {
        $ond = $Enreg.snmp.onduleur
        $sCharge = if ($Seuils.PSObject.Properties.Name -contains 'batterieAlertePct' -and $Seuils.batterieAlertePct) { [int]$Seuils.batterieAlertePct } else { 50 }
        $sCritique = if ($Seuils.PSObject.Properties.Name -contains 'batterieCritiquePct' -and $Seuils.batterieCritiquePct) { [int]$Seuils.batterieCritiquePct } else { 25 }
        $sAutonomie = if ($Seuils.PSObject.Properties.Name -contains 'autonomieAlerteMin' -and $Seuils.autonomieAlerteMin) { [int]$Seuils.autonomieAlerteMin } else { 10 }

        if ((Test-ChampDefini $ond 'surBatterie') -and $ond.surBatterie) {
            $detail = ''
            if (Test-ChampDefini $ond 'autonomieMin') { $detail = " — autonomie restante $([int]$ond.autonomieMin) min" }
            $out.Add((_a 'onduleur-batterie' 'critique' "Onduleur sur batterie : coupure du secteur$detail" $null))
        }
        if (Test-ChampDefini $ond 'chargePct') {
            $cp = [int]$ond.chargePct
            if ($cp -lt $sCritique) { $out.Add((_a 'onduleur-charge' 'critique' "Batterie de l'onduleur à $cp%" $cp)) }
            elseif ($cp -lt $sCharge) { $out.Add((_a 'onduleur-charge' 'alerte' "Batterie de l'onduleur à $cp%" $cp)) }
        }
        if (Test-ChampDefini $ond 'autonomieMin') {
            $am = [int]$ond.autonomieMin
            if ($am -lt $sAutonomie) { $out.Add((_a 'onduleur-autonomie' 'alerte' "Autonomie de l'onduleur réduite à $am min" $am)) }
        }
        if (Test-ChampDefini $ond 'chargeSortiePct') {
            $cs = [int]$ond.chargeSortiePct
            if ($cs -gt 90) { $out.Add((_a 'onduleur-sortie' 'alerte' "Onduleur chargé à $cs% de sa capacité" $cs)) }
        }
    }

    # Liaison d'un site (routeur) : latence, gigue et pertes sur des fenêtres de
    # 5 minutes. La latence de chaque site est très stable (gigue ≤ 2 ms sur 39
    # sites sur 40, mesuré le 2026-10-06) : une dérive est un vrai signal. Deux
    # fenêtres consécutives sont exigées, pour qu'un pic isolé ne sonne pas.
    if (-not $inj -and $typeA -eq 'Routeur' -and (Test-ChampDefini $Enreg 'lien')) {
        $li = $Enreg.lien
        if ([int]$li.degradee -ge 2) { $out.Add((_a 'lien-latence' 'alerte' "Liaison dégradée : $($li.moy) ms au lieu de $([int][math]::Round([double]$li.ref)) ms habituellement" $li.moy)) }
        if ([int]$li.instable -ge 2) { $out.Add((_a 'lien-gigue' 'alerte' "Liaison instable : $($li.gigue) ms d'écart entre pings sur 5 min (latence moyenne $($li.moy) ms)" $li.gigue)) }
        if ([int]$li.pertes -ge 2) { $out.Add((_a 'lien-pertes' 'alerte' "Pertes de paquets : $($li.perte) % sur 5 min" $li.perte)) }
    }
    # Santé des ports d'un switch, calculée à la lecture profonde (Topologie.ps1)
    if (-not $inj -and (Test-ChampDefini $Enreg 'alertesPorts')) {
        foreach ($ap in @($Enreg.alertesPorts)) { if ($ap -and $ap.raison) { $out.Add((_a ([string]$ap.slug) ([string]$ap.gravite) ([string]$ap.raison) $ap.valeur)) } }
    }
    # (lot 270) les boucles entre switchs (Topologie.ps1, Get-BouclesSwitchs) : deux câbles entre deux switchs, un anneau
    if (-not $inj -and (Test-ChampDefini $Enreg 'alertesBoucles')) {
        foreach ($ab in @($Enreg.alertesBoucles)) { if ($ab -and $ab.raison) { $out.Add((_a ([string]$ab.slug) ([string]$ab.gravite) ([string]$ab.raison) $ab.valeur)) } }
    }
    # Ce que le contrôleur UniFi dit de l'appareil : liaison lente, surchauffe,
    # Wi-Fi, erreurs et coupures de ses ports (Unifi.ps1, Get-AlertesUnifi)
    if (-not $inj -and (Test-ChampDefini $Enreg 'alertesUnifi')) {
        foreach ($au in @($Enreg.alertesUnifi)) { if ($au -and $au.raison) { $out.Add((_a ([string]$au.slug) ([string]$au.gravite) ([string]$au.raison) $au.valeur)) } }
    }
    # Imprimante : consommable vide ou erreur qui arrête l'impression, lus en
    # SNMP (Imprimantes.ps1). Un consommable seulement BAS n'y figure pas :
    # c'est la carte « Consommables à commander », pas une panne.
    if (-not $inj -and (Test-ChampDefini $Enreg 'alertesImprimante')) {
        foreach ($ai in @($Enreg.alertesImprimante)) { if ($ai -and $ai.raison) { $out.Add((_a ([string]$ai.slug) ([string]$ai.gravite) ([string]$ai.raison) $ai.valeur)) } }
    }
    # Disque qui se remplit : la prévision dit QUAND, des jours avant le seuil
    if (Test-ChampDefini $Enreg 'prevision') {
        $pv = $Enreg.prevision
        if ($null -ne $pv.jours -and [double]$pv.pente -gt 0) {
            $txt = "$($pv.lettre) plein dans $($pv.jours) jour$(if ([int]$pv.jours -gt 1) { 's' }) au rythme actuel (+$($pv.pente) %/jour, $([int]$pv.actuel) % aujourd'hui)"
            if ([int]$pv.jours -le 3) { $out.Add((_a 'disque-prevision' 'critique' $txt $pv.jours)) }
            elseif ([int]$pv.jours -le 14) { $out.Add((_a 'disque-prevision' 'alerte' $txt $pv.jours)) }
        }
    }
    # Certificat TLS d'un serveur (HTTPS) : expiré ou sur le point de l'être
    if (Test-ChampDefini $Enreg 'certificat') {
        $ce = $Enreg.certificat
        if ($ce.etat -in @('alerte', 'critique')) { $out.Add((_a 'certificat' ([string]$ce.etat) "$([string]$ce.raison) — port $($ce.port)" $ce.jours)) }
    }
    # (lot 280, 17/12 : « la page web du serveur GED ne répond plus […] en faire une alerte pop-up télé ») La page web que la
    # fiche désigne (pageWeb), demandée chaque minute (Phare.ps1, $travailPageWeb) : trois échecs de suite et elle « ne répond
    # plus ». Critique : la télé la montre en grand. Une machine injoignable a déjà son alerte, la page n'en ajoute pas.
    if (-not $inj -and (Test-ChampDefini $Enreg 'pageWeb') -and [string]$Enreg.pageWeb -and (Test-ChampDefini $Enreg 'pageWebEtat')) {
        $pw = $Enreg.pageWebEtat
        if ($pw.ok -eq $false -and [string]$pw.url -eq [string]$Enreg.pageWeb -and (-not $horsService -or (& $ouverte 'page-web'))) {
            $cw = if ($pw.cause) { " — $([string]$pw.cause)" } else { '' }
            $out.Add((_a 'page-web' 'critique' "Page web injoignable : $([string]$Enreg.pageWeb)$cw" ([string]$Enreg.pageWeb)))
        }
    }
    # Serveur dont le système ne reçoit plus de correctifs de sécurité. Les
    # postes ne sont PAS alertés un à un (des dizaines de lignes identiques) :
    # ils figurent dans le recensement du cycle de vie.
    if ((Test-ChampDefini $Enreg 'finSupport') -and $typeA -in @('Serveur Windows', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur', 'Serveur web')) {
        try {
            $fsd = [datetime]::ParseExact([string]$Enreg.finSupport, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
            if ($fsd -lt $Maintenant) {
                $sys = if (Test-ChampDefini $Enreg 'systeme') { [string]$Enreg.systeme } else { 'système' }
                $out.Add((_a 'hors-support' 'alerte' "$sys hors support depuis le $($fsd.ToString('dd/MM/yyyy')) : plus aucun correctif de sécurité" ([string]$Enreg.finSupport)))
            }
        } catch {}
    }

    if ($null -ne $Metriques -and (Test-ChampDefini $Metriques 'disponible') -and $Metriques.disponible) {
        if (Test-ChampDefini $Metriques 'disques') {
            foreach ($dq in @($Metriques.disques)) {
                if (-not ($dq.totalOctets -gt 0)) { continue }
                $pct = [int][math]::Round($dq.libreOctets / $dq.totalOctets * 100)
                $lettre = [string]$dq.lettre
                $slug = 'disque-' + ($lettre -replace '[^A-Za-z0-9]', '')
                $txt = "Espace disque faible : $lettre $pct% libre ($(Format-Go $dq.libreOctets) sur $(Format-Go $dq.totalOctets))"
                # (ici c'est l'espace LIBRE qui baisse : la marge relève les seuils)
                $mg = _marges $slug $hyst
                $gravD = if ($pct -lt $Seuils.disqueCritiquePct + $mg[1]) { 'critique' } elseif ($pct -lt $Seuils.disqueAlertePct + $mg[0]) { 'alerte' } else { '' }
                if ($gravD) {
                    # (lot 265, « j'ai quasiment deux fois la même alerte ») le même disque, déjà annoncé « plein dans N jours » :
                    # une seule alerte, qui dit les deux, à la plus grave des deux gravités
                    $pvD = if ((Test-ChampDefini $Enreg 'prevision') -and (([string]$Enreg.prevision.lettre -replace '[^A-Za-z0-9]', '') -eq ($lettre -replace '[^A-Za-z0-9]', ''))) { @($out | Where-Object { [string]$_.type -eq 'disque-prevision' })[0] } else { $null }
                    if ($pvD) {
                        $null = $out.Remove($pvD)
                        $txt += ", plein sous $($Enreg.prevision.jours) jour$(if ([int]$Enreg.prevision.jours -gt 1) { 's' }) à ce rythme"
                        if ([string]$pvD.gravite -eq 'critique') { $gravD = 'critique' }
                    }
                    $out.Add((_a $slug $gravD $txt $pct))
                }
            }
        }
        if (Test-ChampDefini $Metriques 'ramPct') {
            $rp = [int][math]::Round([double]$Metriques.ramPct)
            $mg = _marges 'ram' $hyst
            if ($rp -gt $Seuils.ramCritiquePct - $mg[1]) { $out.Add((_a 'ram' 'critique' "Mémoire saturée : $rp% utilisée" $rp)) }
            elseif ($rp -gt $Seuils.ramAlertePct - $mg[0]) { $out.Add((_a 'ram' 'alerte' "Mémoire élevée : $rp% utilisée" $rp)) }
        }
        if (Test-ChampDefini $Metriques 'cpuPct') {
            $cp = [int][math]::Round([double]$Metriques.cpuPct)
            $mg = _marges 'cpu' $hyst
            if ($cp -gt $Seuils.cpuAlertePct - $mg[0]) { $out.Add((_a 'cpu' 'alerte' "Processeur à $cp% d'utilisation" $cp)) }
        }
        # Services Windows déduits du rôle. Seul un service INSTALLÉ et ARRÊTÉ
        # est une panne ; un service absent est une déduction qui ne s'applique
        # pas à ce serveur (instance SQL nommée, rôle documenté mais retiré…).
        if (Test-ChampDefini $Metriques 'services') {
            foreach ($sv in @($Metriques.services)) {
                if ([string]$sv.etat -ne 'arrete') { continue }
                $lib = if (Get-Command Get-LibelleService -ErrorAction SilentlyContinue) { Get-LibelleService ([string]$sv.nom) } else { [string]$sv.nom }
                $txt = if ($lib -ne [string]$sv.nom) { "Service arrêté : $lib ($($sv.nom))" } else { "Service arrêté : $($sv.nom)" }
                # (lot 89) gravité par service : la mise à jour de l'agent Entra Connect n'est pas critique
                $grav = if (Get-Command Get-GraviteService -ErrorAction SilentlyContinue) { Get-GraviteService ([string]$sv.nom) } else { 'critique' }
                $out.Add((_a ('service-' + ([string]$sv.nom -replace '[^A-Za-z0-9]', '')) $grav $txt ([string]$sv.nom)))
            }
        }
        if (Test-ChampDefini $Metriques 'compteurs') {
            foreach ($k in @($Metriques.compteurs)) {
                if ($null -eq $k.valeur) { continue }
                $v = [double]$k.valeur
                $u = if ($k.unite -eq '%') { '%' } elseif ($k.unite) { ' ' + $k.unite } else { '' }
                $slug = 'compteur-' + ([string]$k.nom -replace '[^A-Za-z0-9]', '')
                # un pourcentage : la marge en points ; une autre unité : 10 % du seuil
                $base = if ($null -ne $k.seuilAlerte) { [double]$k.seuilAlerte } elseif ($null -ne $k.seuilCritique) { [double]$k.seuilCritique } else { 0 }
                $mg = _marges $slug $(if ($k.unite -eq '%') { $hyst } else { [math]::Abs($base) * 0.1 })
                if ($null -ne $k.seuilCritique -and $v -ge [double]$k.seuilCritique - $mg[1]) { $out.Add((_a $slug 'critique' "$($k.nom) : $v$u" $v)) }
                elseif ($null -ne $k.seuilAlerte -and $v -ge [double]$k.seuilAlerte - $mg[0]) { $out.Add((_a $slug 'alerte' "$($k.nom) : $v$u" $v)) }
            }
        }
        if (Test-ChampDefini $Metriques 'ports') {
            foreach ($p in @($Metriques.ports)) {
                if ($p.important -and -not $p.operUp) {
                    $slug = 'port-' + ([string]$p.nom -replace '[^A-Za-z0-9]', '')
                    $r = "Port $($p.nom) hors service" + $(if (Test-ChampDefini $p 'role') { " ($($p.role))" } else { '' })
                    $out.Add((_a $slug 'alerte' $r $p.nom))
                }
            }
        }
    }
    elseif ($null -ne $Metriques -and (Test-ChampDefini $Metriques 'disponible') -and (-not $Metriques.disponible) -and $etat -eq 'ok' -and (Test-ChampDefini $Enreg 'metriquesTentees')) {
        # Une machine qu'on n'a JAMAIS réussi à mesurer n'est pas en panne : c'est
        # l'agent qui n'autorise pas encore Phare (allowed hosts), un état de
        # déploiement. En faire une alerte noyait les vrais incidents sous des
        # dizaines de lignes identiques. On n'alerte donc que sur une RÉGRESSION :
        # une machine qui remontait ses métriques et ne les remonte plus.
        # Un ratage passager n'est pas une panne : une interrogation qui dépasse
        # son délai une fois, et la suivante qui réussit, ne méritent pas
        # d'alerte. On n'alerte que si la dernière mesure RÉUSSIE commence à
        # dater — sans quoi on lisait « Métriques indisponibles (dernière mesure
        # il y a quelques secondes) », ce qui ne veut rien dire.
        $dm = ConvertTo-DateLue $Enreg.mesureOk
        $toleranceMin = if (($Seuils.PSObject.Properties.Name -contains 'metriquesPerduesMin') -and $Seuils.metriquesPerduesMin) { [double]$Seuils.metriquesPerduesMin } else { 20 }
        if ($null -ne $dm -and ($Maintenant - $dm).TotalMinutes -ge $toleranceMin) {
            $err = if (Test-ChampDefini $Metriques 'erreur') { [string]$Metriques.erreur } else { 'hôte non interrogeable' }
            $out.Add((_a 'metriques' 'alerte' ("Métriques indisponibles depuis " + (Format-Duree $dm $Maintenant) + " : $err") $null))
        }
    }
    # (ADRIA, 07/12/2026, « s'il y a un problème mettre une alerte ») les TÂCHES PLANIFIÉES envoyées par le serveur
    # (TachesServeurs.ps1 ; le relevé les pose dans rec.tachesWin, chacune avec son « probleme » déjà jugé) : une alerte
    # par tâche en échec récent ou en retard ; une autre si le serveur n'envoie plus rien (sa tâche d'envoi s'est
    # arrêtée). Une machine injoignable n'en ouvre pas : c'est sa panne qui compte.
    if (-not $inj -and (Test-ChampDefini $Enreg 'tachesWin')) {
        $tw = $Enreg.tachesWin
        if ((Test-ChampDefini $tw 'perime') -and $tw.perime) {
            $dr = if (Test-ChampDefini $tw 'recuLe') { ConvertTo-DateLue $tw.recuLe } else { $null }
            $out.Add((_a 'taches-envoi' 'alerte' ("Tâches planifiées : plus d'envoi de ce serveur" + $(if ($dr) { ' depuis ' + (Format-Duree $dr $Maintenant) } else { '' }) + ' (sa tâche « Phare - tâches planifiées » est-elle arrêtée ?)') $null))
        }
        else {
            foreach ($t in @($tw.taches)) {
                if (-not $t -or -not (Test-ChampDefini $t 'probleme')) { continue }
                $pb = $t.probleme
                if (-not ((Test-ChampDefini $pb 'alerte') -and $pb.alerte)) { continue }
                $dossierT = ([string]$t.dossier).Trim('\')
                $nomT = if ($dossierT) { '\' + $dossierT + '\' + [string]$t.nom } else { [string]$t.nom }
                $sT = ($dossierT + [string]$t.nom) -replace '[^A-Za-z0-9]', ''
                if ($sT.Length -gt 60) { $sT = $sT.Substring(0, 60) }
                $quoi = if ([string]$pb.genre -eq 'retard') { 'en retard' } else { 'en échec' }
                $out.Add((_a ('tache-' + $sT) 'alerte' "Tâche planifiée $quoi : $nomT — $($pb.texte)" $null))
            }
        }
    }
    return $out.ToArray()
}

function Get-AlertesControle {
    param([Parameter(Mandatory)]$Controle, [datetime]$Maintenant = (Get-Date))
    if ($Controle.etat -eq 'ok') { return @() }
    # Un contrôle dont on ne sait rien n'est pas une panne. Alerter sur
    # « inconnu » revient à signaler notre propre ignorance comme un incident.
    if ($Controle.etat -eq 'inconnu' -or -not $Controle.etat) { return @() }
    $portsKo = @($Controle.ports | Where-Object { -not $_.ouvert } | ForEach-Object { $_.nom })
    $raison = if (Test-ChampDefini $Controle 'raison') { [string]$Controle.raison }
              elseif ($Controle.etat -eq 'critique' -and $Controle.ms -lt 0) { 'Injoignable (aucune réponse au ping)' }
              elseif ($portsKo.Count) { "Service injoignable : $($portsKo -join ', ') fermé(s)" }
              else { 'Contrôle en échec' }
    $a = [ordered]@{ id = "$($Controle.hote)|infra-$($Controle.id)"; cible = [string]$Controle.hote; cibleNom = [string]$Controle.libelle; gravite = $Controle.etat; type = "infra-$($Controle.id)"; raison = $raison; depuis = $Maintenant.ToString('o'); valeur = $Controle.ms }
    # (12/11) un contrôle qui vaut pour un site (un datacenter) : l'alerte le dit,
    # et la balise du site prend sa couleur sur la carte
    if ((Test-ChampDefini $Controle 'site') -and $Controle.site) { $a.cibleSite = [string]$Controle.site; if (Test-ChampDefini $Controle 'typeCible') { $a.cibleType = [string]$Controle.typeCible } }
    return , $a
}

# Les switchs IMPORTANTS (05/11) : ceux dont la panne coupe plus qu'une prise —
# le switch principal du site (le « maître » de la convention, en .231) et ceux
# qui desservent d'autres switchs ou des bornes (l'amont que le contrôleur UniFi
# donne à chacune). Muet, un switch important est une panne : rouge partout, et
# la télé clignote à chaque fois, même s'il revient souvent. (Le 05/11,
# 10.10.91.231, switch principal de Prat-Maria, est resté quatre heures en
# orange « remplacé ? » : un Flex Mini de cinq prises était connecté sur le site.)
# Rend ip -> raison (« switch principal du site », « dessert 2 switchs et 3 bornes »).
#
# (lot 96, 17/11, « tous les switchs où il y a des bornes wifi de connectées dessus en switch important ») Les bornes d'un
# switch viennent de DEUX sources : l'amont que le contrôleur UniFi donne à chaque borne (uplinkMac), et les PRISES des
# bornes que Phare relève (-Bornes : Get-BornesParSwitch — LLDP des switchs HP, tables d'adresses, contrôleur). La première
# manquait les bornes branchées sur un switch HP : SW3506 à SW3509 d'Avelgenwerzh en portent 11 à 13 chacun. Une borne vue
# par les deux est comptée une fois (clé : son adresse).
# Un switch dont Phare NE LIT PAS les ports (-Bornes.sitesSansPrise : le site a des bornes sans prise connue), qu'aucune
# source ne désigne, en porte sans doute : il est dit « important » sur présomption, tant qu'il répond ; une fois posée, la
# présomption reste même si le switch se tait (sans quoi l'importance disparaîtrait au moment où elle sert).
function Get-ImportanceSwitchs {
    param([Parameter(Mandatory)]$Hotes, $Bornes = $null)
    $parMac = @{}
    foreach ($r in $Hotes.Values) {
        if ([string]$r.type -eq 'Equipement reseau' -and (Test-ChampDefini $r 'mac')) { $parMac[([string]$r.mac).ToLowerInvariant()] = [string]$r.ip }
    }
    $sousSw = @{}; $bornesDe = @{}
    $porte = { param($ipSw, $id) if (-not $bornesDe.ContainsKey($ipSw)) { $bornesDe[$ipSw] = @{} }; $bornesDe[$ipSw][[string]$id] = 1 }
    foreach ($r in $Hotes.Values) {
        if (-not (Test-ChampDefini $r 'unifi') -or -not (Test-ChampDefini $r.unifi 'uplinkMac')) { continue }
        $ipP = $parMac[([string]$r.unifi.uplinkMac).ToLowerInvariant()]
        if (-not $ipP -or $ipP -eq [string]$r.ip) { continue }
        if ([string]$r.type -eq 'Borne Wi-Fi') { & $porte $ipP ([string]$r.ip) }
        elseif ([string]$r.type -eq 'Equipement reseau') { $sousSw[$ipP] = 1 + [int]$sousSw[$ipP] }
    }
    $parSwitch = $null; $sitesSans = $null
    if ($Bornes -is [System.Collections.IDictionary]) { $parSwitch = $Bornes['parSwitch']; $sitesSans = $Bornes['sitesSansPrise'] }
    if ($parSwitch -is [System.Collections.IDictionary]) {
        foreach ($k in @($parSwitch.Keys)) { foreach ($id in @($parSwitch[$k].Keys)) { & $porte ([string]$k) $id } }
    }
    $presume = 'dessert sans doute des bornes (ses ports ne sont pas lus)'
    $res = @{}
    foreach ($r in $Hotes.Values) {
        if ([string]$r.type -ne 'Equipement reseau') { continue }
        $ip = [string]$r.ip
        if ((Test-ChampDefini $r 'roleReseau') -and [string]$r.roleReseau -eq 'maitre') { $res[$ip] = 'switch principal du site'; continue }
        $ns = [int]$sousSw[$ip]; $nb = if ($bornesDe.ContainsKey($ip)) { [int]$bornesDe[$ip].Count } else { 0 }
        if ($ns + $nb -lt 1) {
            # pas lu (aucun résumé de ports), sur un site dont des bornes n'ont aucune prise connue : il en porte sans doute
            if ($sitesSans -is [System.Collections.IDictionary] -and -not (Test-ChampDefini $r 'portsResume') -and (Test-ChampDefini $r 'site') -and $sitesSans.ContainsKey([string]$r.site)) {
                $enVie = (Test-ChampDefini $r 'etat') -and [string]$r.etat -eq 'ok'
                $deja = (Test-ChampDefini $r 'importance') -and [string]$r.importance -eq $presume
                if ($enVie -or $deja) { $res[$ip] = $presume }
            }
            continue
        }
        $bouts = @()
        if ($ns) { $bouts += "$ns switch$(if ($ns -gt 1) { 's' })" }
        if ($nb) { $bouts += "$nb borne$(if ($nb -gt 1) { 's' })" }
        $res[$ip] = 'dessert ' + ($bouts -join ' et ')
    }
    return $res
}

# Pose l'importance calculée (Get-ImportanceSwitchs) sur les fiches, chaque minute. Une importance qui n'est plus calculée
# s'efface — SAUF celle d'un switch lu avant le démarrage dont les ports ne sont pas encore RELUS (-Lus : ip -> détail des ports,
# $Partage.Switchs) : elle peut tenir à ses prises de bornes, qu'on ne voit pas tant que ses ports ne sont pas relus (Phare lit
# les switchs un par un : 54 sur 93 dix minutes après le démarrage du 19/11). Sans cela, chaque redémarrage aurait effacé
# l'importance des switchs HP qui portent des bornes pendant une vingtaine de minutes. (lot 98)
function Set-ImportanceHotes {
    param([Parameter(Mandatory)]$Hotes, [Parameter(Mandatory)]$Calculee, $Lus = $null)
    foreach ($r in @($Hotes.Values)) {
        $ip = [string]$r.ip
        if ($Calculee.ContainsKey($ip)) { $r.importance = $Calculee[$ip] }
        elseif ($r.Contains('importance')) {
            $attend = $r.Contains('portsResume') -and $r.portsResume -and $null -ne $Lus -and -not $Lus.ContainsKey($ip)
            if (-not $attend) { $r.Remove('importance') }
        }
    }
}

# Pourquoi ce switch est important, ou '' s'il ne l'est pas. Le choix fait dans
# sa fiche (« important » vrai ou faux) passe avant ce que Phare en déduit.
function Get-ImportanceSwitch {
    param($Enreg)
    if ($null -eq $Enreg -or [string]$Enreg.type -ne 'Equipement reseau') { return '' }
    $auto = if (Test-ChampDefini $Enreg 'importance') { [string]$Enreg.importance } else { '' }
    if (Test-ChampDefini $Enreg 'important') {
        if (-not [bool]$Enreg.important) { return '' }
        if ($auto) { return $auto }
        return 'désigné dans sa fiche'
    }
    return $auto
}

# (lot 263) Une machine choisie À LA MAIN pour la grande fenêtre de la télé : le bouton « Pop-up télé » de sa fiche, sinon
# « Important ». (Les switchs que Phare dit importants de lui-même n'en sont pas : leurs mises à jour ouvriraient la fenêtre.)
function Test-FenetreChoisie {
    param($Enreg)
    if ($null -eq $Enreg) { return $false }
    if (Test-ChampDefini $Enreg 'popupTele') {
        # (lot 267) ce qui est coché dans la fiche : ici, sa panne (avant le lot 267, un seul oui ou non)
        $chF = $Enreg.popupTele
        $vF = if ($chF -is [bool]) { $chF } elseif ($chF -is [System.Collections.IDictionary]) { $chF['panne'] } elseif ($chF.PSObject.Properties['panne']) { $chF.panne } else { $null }
        if ($null -ne $vF) { return [bool]$vF }
    }
    return ((Test-ChampDefini $Enreg 'important') -and [bool]$Enreg.important)
}

# Corrélation de pannes : quand la liaison d'un site tombe, chaque équipement# derrière produisait sa propre alerte critique — un mur de dix-huit lignes où
# le coupable est noyé, et dix-huit fois le temps de comprendre. On rattache
# donc chaque hôte à son amont, d'après la convention d'adressage du parc
# (routeur .150 au-dessus du switch maître .231), et on ne publie que la racine,
# en disant combien d'équipements sont derrière.
#
# C'est le parent/enfant de Centreon, mais déduit tout seul : rien à déclarer.
function Resolve-Dependances {
    param(
        [Parameter(Mandatory)]$Hotes,          # dictionnaire ip -> enregistrement
        [Parameter(Mandatory)]$Alertes,        # alertes actives, avant publication
        [datetime]$Maintenant = (Get-Date)
    )
    $actives = @($Alertes)
    if ($actives.Count -eq 0) { return $actives }

    # 1. l'amont de chaque site : routeur d'abord, switch maître ensuite ; et ce
    #    qui, sur le site, répond encore (machines surveillées, appareils UniFi)
    $parSite = @{}
    foreach ($r in $Hotes.Values) {
        $s = if (Test-ChampDefini $r 'siteCidr') { [string]$r.siteCidr }
             elseif (Test-ChampDefini $r 'cidr') { [string]$r.cidr } else { '' }
        if (-not $s) { continue }
        if (-not $parSite.ContainsKey($s)) { $parSite[$s] = @{ routeur = $null; maitre = $null; nom = $s; vivants = 0; unifiOk = 0; unifiSw = [System.Collections.Generic.List[object]]::new() } }
        if ((Test-ChampDefini $r 'site') -and $parSite[$s].nom -eq $s) { $parSite[$s].nom = [string]$r.site }
        $role = if (Test-ChampDefini $r 'roleReseau') { [string]$r.roleReseau } else { '' }
        # (lot 277) un site a souvent plusieurs adresses de routeur (son réseau, son Wi-Fi, sa téléphonie : 36 sites sur 45) ;
        # la racine d'une coupure est celle du RÉSEAU DU SITE, pas la première rencontrée — au siège, c'était 10.10.131.150
        # (l'interface Wi-Fi) au lieu de 10.10.1.150
        if ($role -eq 'routeur' -and ($null -eq $parSite[$s].routeur -or (-not (Test-IpDansCidr -Ip ([string]$parSite[$s].routeur.ip) -Cidr $s) -and (Test-IpDansCidr -Ip ([string]$r.ip) -Cidr $s)))) { $parSite[$s].routeur = $r }
        elseif ($role -eq 'maitre' -and $null -eq $parSite[$s].maitre) { $parSite[$s].maitre = $r }
        $parUnifi = (Test-ChampDefini $r 'etatSource') -and [string]$r.etatSource -eq 'unifi'
        $surv = (Test-ChampDefini $r 'surveille') -and [bool]$r.surveille
        $ok = (Test-ChampDefini $r 'etat') -and [string]$r.etat -eq 'ok'
        if ($ok -and ($surv -or $parUnifi) -and $role -notin @('routeur', 'maitre')) { $parSite[$s].vivants++ }
        if ($ok -and $parUnifi -and [string]$r.type -eq 'Equipement reseau') {
            $parSite[$s].unifiOk++
            # (de quoi juger s'il peut en remplacer un autre : ses prises, depuis quand on le voit)
            $nbP = if ((Test-ChampDefini $r 'portsResume') -and (Test-ChampDefini $r.portsResume 'ports')) { [int]$r.portsResume.ports } else { 0 }
            $parSite[$s].unifiSw.Add(@{ ports = $nbP; premier = $(if (Test-ChampDefini $r 'premierVu') { ConvertTo-DateLue $r.premierVu } else { $null }) })
        }
    }

    # 1 bis. Le parc remplace ses switchs HP par des switchs UniFi en DHCP. Un
    # ancien switch muet, sur un site que des switchs UniFi connectés desservent,
    # a sans doute été retiré : on le dit, en alerte et non en panne. (Le
    # 30/10, « Site DIAZ coupé » alors que trois switchs UniFi de la DIAZ
    # répondaient à leur contrôleur.)
    #
    # Un switch IMPORTANT (Get-ImportanceSwitch) n'y passe que si un switch UniFi
    # capable de prendre sa place — huit prises au moins — est apparu quand il
    # s'est tu (au plus deux jours avant). Sinon c'est une panne : il reste rouge,
    # et la raison dit qu'il est important. (Le 05/11, le switch principal de
    # Prat-Maria, muet depuis 11 h 56, passait pour « remplacé » par un Flex
    # Mini de cinq prises, là depuis octobre.)
    foreach ($a in $actives) {
        if ([string]$a.type -ne 'injoignable') { continue }
        $ip = [string]$a.cible
        if (-not $Hotes.Contains($ip)) { continue }
        $rec = $Hotes[$ip]
        if (-not (Test-ChampDefini $rec 'type') -or [string]$rec.type -ne 'Equipement reseau') { continue }
        $imp = Get-ImportanceSwitch $rec
        $parUnifiR = (Test-ChampDefini $rec 'etatSource') -and [string]$rec.etatSource -eq 'unifi'
        $s = if (Test-ChampDefini $rec 'siteCidr') { [string]$rec.siteCidr } elseif (Test-ChampDefini $rec 'cidr') { [string]$rec.cidr } else { '' }
        if (-not $parUnifiR -and $s -and $parSite.ContainsKey($s) -and [int]$parSite[$s].unifiOk -ge 1) {
            $n = [int]$parSite[$s].unifiOk
            if ($imp) {
                $dv = if (Test-ChampDefini $rec 'dernierVu') { ConvertTo-DateLue $rec.dernierVu } else { $null }
                $n = @($parSite[$s].unifiSw | Where-Object { $_.ports -ge 8 -and ($null -eq $dv -or ($null -ne $_.premier -and $_.premier -ge $dv.AddDays(-2))) }).Count
            }
            if ($n -ge 1) {
                $a.gravite = 'alerte'
                $a.raison = "Ne répond plus, alors que $n switch$(if ($n -gt 1) { 's' }) UniFi du site $(if ($n -gt 1) { 'sont connectés' } else { 'est connecté' }) : remplacé ? Si oui, « Oublier » cette machine dans sa fiche"
                $a.remplacePresume = $true
                continue
            }
        }
        if ($imp) {
            $r0 = [string]$a.raison
            $prefixe = if ($imp -eq 'switch principal du site') { 'Switch principal du site' } elseif ($imp -like 'dessert *') { "Switch important qui $imp" } else { 'Switch important' }
            $a.raison = $prefixe + ' : ' + $(if ($r0) { $r0.Substring(0, 1).ToLowerInvariant() + $r0.Substring(1) } else { 'ne répond plus' })
            $a.important = $true
            $a.importance = $imp
        }
    }
    if ($actives.Count -lt 2) { return $actives }

    # 2. pour chaque site, la racine de panne : le plus en amont qui soit muet —
    #    pourvu que RIEN d'autre ne réponde sur le site : un site dont un switch
    #    ou une machine surveillée répond n'est pas « coupé »
    $racineParSite = @{}
    foreach ($s in $parSite.Keys) {
        $amont = $parSite[$s]
        if ([int]$amont.vivants -gt 0) { continue }
        $racine = $null
        if ($null -ne $amont.routeur -and [string]$amont.routeur.etat -eq 'injoignable') { $racine = @{ rec = $amont.routeur; role = 'routeur' } }
        elseif ($null -ne $amont.maitre -and [string]$amont.maitre.etat -eq 'injoignable') { $racine = @{ rec = $amont.maitre; role = 'switch maître' } }
        if ($null -ne $racine) { $racineParSite[$s] = $racine }
    }
    if ($racineParSite.Count -eq 0) { return $actives }

    # 3. les alertes de joignabilité des équipements SITUÉS DERRIÈRE une racine
    #    sont absorbées par celle de la racine
    $sortie = [System.Collections.Generic.List[object]]::new()
    $impacts = @{}
    foreach ($a in $actives) {
        $type = [string]$a.type
        if ($type -ne 'injoignable' -and $type -ne 'instable') { $sortie.Add($a); continue }
        $ip = [string]$a.cible
        if (-not $Hotes.Contains($ip)) { $sortie.Add($a); continue }
        $rec = $Hotes[$ip]
        $s = if (Test-ChampDefini $rec 'siteCidr') { [string]$rec.siteCidr }
             elseif (Test-ChampDefini $rec 'cidr') { [string]$rec.cidr } else { '' }
        if (-not $s -or -not $racineParSite.ContainsKey($s)) { $sortie.Add($a); continue }
        $racine = $racineParSite[$s]
        if ([string]$racine.rec.ip -eq $ip) { $sortie.Add($a); continue }   # c'est la racine elle-même
        # absorbée : on ne la publie pas, on la compte
        if (-not $impacts.ContainsKey($s)) { $impacts[$s] = 0 }
        $impacts[$s]++
    }

    # 4. réécrire la raison de chaque racine pour qu'elle porte toute l'information
    foreach ($a in $sortie) {
        if ([string]$a.type -ne 'injoignable' -and [string]$a.type -ne 'instable') { continue }
        $ip = [string]$a.cible
        foreach ($s in $racineParSite.Keys) {
            $racine = $racineParSite[$s]
            if ([string]$racine.rec.ip -ne $ip) { continue }
            $n = if ($impacts.ContainsKey($s)) { [int]$impacts[$s] } else { 0 }
            if ($n -lt 1) { continue }
            $nomSite = $parSite[$s].nom
            $a.raison = "Site $nomSite coupé : le $($racine.role) $ip ne répond plus — $n équipement$(if ($n -gt 1) { 's' } else { '' }) derrière lui $(if ($n -gt 1) { 'sont' } else { 'est' }) injoignable$(if ($n -gt 1) { 's' } else { '' })"
            $a.impacts = $n
            $a.site = $nomSite
        }
    }
    return @($sortie)
}

# DÉLAIS DE CONFIRMATION (secondes) : une alerte n'est publiée — et inscrite
# au journal — que si sa condition DURE. Mesuré sur 30 jours de production
# (2026-10-30) : 1 468 incidents, dont 70 % refermés seuls en moins de dix
# minutes — métriques perdues un instant (437), gigue d'une liaison (215),
# ping manqué (227), ports saturés quelques minutes chaque nuit (327). Avec
# les délais ci-dessous, il en serait resté 442. Le premier motif qui
# correspond l'emporte ; config.json (alertes.confirmationSec) passe devant.
$script:CONFIRMATION_DEFAUT = [ordered]@{
    'onduleur-batterie' = 0; 'instable' = 0; 'certificat' = 0; 'hors-support' = 0; 'disque-prevision' = 0
    # (lot 97) un routeur ou un pare-feu qui ne répond plus (Get-DelaiConfirmation -CibleType) : 60 s — sa coupure prive tout un
    # site, et le lien de Kerborchis tombe et revient en une à trois minutes : trois minutes de confirmation n'en laissaient
    # passer presque aucune. (Le ping lui-même exige déjà deux échecs de suite et une salve de confirmation.)
    'injoignable-routeur' = 60
    'injoignable' = 180; 'metriques' = 1800; 'non-vu' = 3600
    # (lot 269) une boucle : deux minutes, elle ouvre la pop-up de la télé ; (lot 272, test sur SW0110 : « Phare ne voit rien » —
    # l'alerte est venue 2 min après la lecture d'UniFi qui l'avait vue, 4 min après le câble ; « oui, toutes les boucles ») aucune
    # attente : une boucle se voit à la lecture du switch, sans faux pas possible (ses propres annonces, ou le spanning-tree qui bloque)
    'port-boucle-*' = 0; 'port-stp-*' = 0; 'port-double-*' = 0; 'port-anneau-*' = 0   # (lot 270) entre switchs
    'lien-*' = 900; 'ports-charge' = 1800; 'port-charge-*' = 1800; 'port-*' = 600; 'poe' = 600; 'materiel-*' = 300
    # UniFi (02/11) : un appareil qui redémarre renégocie son câble, et une borne
    # a des pointes d'occupation passagères. (lot 288) Les échecs de connexion Wi-Fi se comptent déjà sur 24 h : rien à
    # confirmer (sans cette clé, « wifi-* » leur imposait un quart d'heure d'attente)
    'unifi-lien-lent' = 1800; 'unifi-surchauffe' = 300; 'wifi-echec' = 0; 'wifi-*' = 900
    # (lot 89) Entra Connect : services en « début différé », qui restent arrêtés quelques minutes après
    # le redémarrage de la nuit ; et la synchronisation ne passe que toutes les 30 min
    'service-ADSync' = 600; 'service-AzureADConnect*' = 600
    'service-*' = 180; 'disque-*' = 300; 'ram' = 600; 'cpu' = 900; 'compteur-*' = 600
    # (lot 92, 17/11 : « oui je veux une minute ») un conteneur arrêté : 60 s, au lieu de 120 ; (lot 93, « met toujours du
    # temps à venir ») 30 s, la liste étant relevée toutes les 15 s et relue toutes les 10 : deux relevés de suite au
    # moins — une mise à jour « pull + up -d », qui recrée le conteneur en quelques secondes, n'ouvre pas la fenêtre de
    # la télé. La liste périmée garde ses 120 s.
    'infra-DOCKERliste' = 120; 'infra-DOCKER*' = 30
    'infra-*' = 120; '*' = 120
}
function Get-DelaiConfirmation {
    param([string]$Type, $Reglages, [string]$CibleType = '')
    # (lot 97) la panne d'un routeur ou d'un pare-feu a sa clé (« injoignable-routeur ») ; un réglage de config.json qui vise
    # « injoignable » seul continue de s'appliquer à eux, faute d'un réglage pour la leur
    $cle = if ($Type -eq 'injoignable' -and $CibleType -in @('Routeur', 'Pare-feu')) { 'injoignable-routeur' } else { $Type }
    $cherches = if ($cle -ne $Type) { @($cle, $Type) } else { @($Type) }
    foreach ($table in @($Reglages, $script:CONFIRMATION_DEFAUT)) {
        if ($null -eq $table) { continue }
        $dico = $table -is [System.Collections.IDictionary]
        $cles = if ($dico) { @($table.Keys) } else { @($table.PSObject.Properties.Name) }
        # (les défauts : la clé propre d'abord, jamais le repli — « injoignable » vaut 180 s)
        foreach ($quoi in $(if ($table -eq $script:CONFIRMATION_DEFAUT) { @($cle) } else { $cherches })) {
            foreach ($k in $cles) {
                if ($quoi -like [string]$k) {
                    $v = if ($dico) { $table[$k] } else { $table.$k }
                    try { return [int]$v } catch { return 120 }
                }
            }
        }
    }
    return 120
}

function Merge-Alertes {
    param(
        [System.Collections.Specialized.OrderedDictionary]$Magasin,
        $Actives,
        [System.Collections.Generic.List[object]]$Journal,
        # Écrivain du journal persistant. Sans lui, les ouvertures et clôtures
        # d'alerte ne vivraient qu'en mémoire, dans une liste plafonnée à 40
        # entrées que le bruit des relevés chasse en quelques minutes : on
        # perdrait justement l'historique des incidents.
        [scriptblock]$Ecrire,
        [datetime]$Maintenant = (Get-Date),
        # Conditions vues mais pas encore confirmées : id -> premier instant vu.
        # Tenu par l'appelant d'un cycle à l'autre. Absent = publication immédiate.
        [hashtable]$EnAttente = $null,
        $Delais = $null,
        # Acquittements des alertes refermées : id -> @{ acquitte; gravite; clos }.
        # Tenu par l'appelant (et gardé sur disque), purgé au-delà de $DureeAcquisH.
        [hashtable]$AcquisRecents = $null,
        [int]$DureeAcquisH = 24,
        # Ce qui revient sans cesse (05/11) : id -> nombre d'ouvertures sur 7 jours,
        # tenu par l'appelant. Dès la 3e, la prise en charge d'une alerte qui n'est
        # pas critique couvre ses retours une semaine : c'est un problème connu,
        # pas un incident neuf (la gigue de Kerborchis : 23 fois en 7 jours).
        [hashtable]$Recurrences = $null,
        [int]$DureeAcquisRecurrentH = 168
    )
    $nowIso = $Maintenant.ToString('o'); $vues = @{}
    if ($null -ne $AcquisRecents) {
        foreach ($k in @($AcquisRecents.Keys)) {
            $dH = if ($AcquisRecents[$k].recurrent) { $DureeAcquisRecurrentH } else { $DureeAcquisH }
            if (($Maintenant - [datetime]$AcquisRecents[$k].clos).TotalHours -ge $dH) { $AcquisRecents.Remove($k) }
        }
    }
    $noter = {
        param($evt)
        if ($null -ne $Ecrire) { & $Ecrire $evt }
        elseif ($null -ne $Journal) { $Journal.Insert(0, $evt) }
    }
    foreach ($a in @($Actives)) {
        $vues[$a.id] = $true
        if ($Magasin.Contains($a.id)) {
            $orig = $Magasin[$a.id]; $avant = [string]$orig.gravite; $a.depuis = $orig.depuis
            # Un acquittement suit son alerte de cycle en cycle, comme « depuis ».
            # Exception : une alerte qui s'aggrave jusqu'au critique redevient
            # visible — c'est une information nouvelle, pas le problème acquitté.
            if (Test-ChampDefini $orig 'acquitte') {
                $aggrave = ($a.gravite -eq 'critique' -and $avant -ne 'critique')
                if ($aggrave) {
                    & $noter ([pscustomobject]@{ date = $nowIso; libelle = "$($a.cibleNom) : acquittement levé (aggravation)"; categorie = 'Acquittement'; cible = [string]$a.cible; de = 'acquitte'; vers = 'critique'; raison = $a.raison })
                }
                else { $a.acquitte = $orig.acquitte }
            }
            # le ticket GLPI suit aussi son alerte : sans cela il disparaissait au
            # cycle suivant, et un redémarrage en rouvrait un second
            if (Test-ChampDefini $orig 'ticket') { $a.ticket = $orig.ticket }
            $Magasin[$a.id] = $a
            if ($avant -ne $a.gravite) { & $noter ([pscustomobject]@{ date = $nowIso; libelle = "$($a.cibleNom) : $($a.raison)"; categorie = 'Alerte'; id = [string]$a.id; cible = [string]$a.cible; de = $avant; vers = $a.gravite; raison = $a.raison }) }
        }
        else {
            # pas encore confirmée : on attend qu'elle dure, sans rien publier
            if ($null -ne $EnAttente) {
                $delai = Get-DelaiConfirmation -Type ([string]$a.type) -Reglages $Delais -CibleType $(if (Test-ChampDefini $a 'cibleType') { [string]$a.cibleType } else { '' })
                # (lot 263, « je n'ai pas la pop-up télé » : SW0110 débranché quatre minutes, pas d'alerte) une machine choisie pour
                # la fenêtre de la télé : une minute de confirmation, comme un routeur, au lieu de trois
                if ((Test-ChampDefini $a 'fenetre') -and $a.fenetre) { $delai = [math]::Min($delai, 60) }
                if ($delai -gt 0) {
                    if (-not $EnAttente.ContainsKey([string]$a.id)) { $EnAttente[[string]$a.id] = $Maintenant; continue }
                    $premier = [datetime]$EnAttente[[string]$a.id]
                    if (($Maintenant - $premier).TotalSeconds -lt $delai) { continue }
                    # confirmée : elle date de sa première apparition, pas de sa confirmation
                    $a.depuis = $premier.ToString('o')
                }
                $EnAttente.Remove([string]$a.id)
            }
            # Un acquittement survit 24 h à la fermeture de son alerte (03/11) : une
            # alerte qui oscille autour de son seuil (fichier d'échange à 80 %, port
            # qui bagotte) revenait « neuve » et réclamait d'être acquittée de
            # nouveau — « les mêmes reviennent en boucle ». Même machine, même
            # cause, pas plus grave : elle revient déjà prise en charge.
            $repris = ''
            if ($null -ne $AcquisRecents -and $AcquisRecents.ContainsKey([string]$a.id)) {
                $ar = $AcquisRecents[[string]$a.id]
                # (lot 263) … sauf une machine choisie pour la fenêtre de la télé, revenue depuis dix minutes : c'est une nouvelle
                # panne, et déjà prise en charge elle n'ouvrirait rien
                if ((Test-ChampDefini $a 'fenetre') -and $a.fenetre -and ($Maintenant - [datetime]$ar.clos).TotalMinutes -ge 10) { $AcquisRecents.Remove([string]$a.id) }
                else {                if (-not ($a.gravite -eq 'critique' -and [string]$ar.gravite -ne 'critique')) { $a.acquitte = $ar.acquitte; $repris = ' (déjà prise en charge)' }
                }
            }
            $Magasin[$a.id] = $a
            & $noter ([pscustomobject]@{ date = $nowIso; libelle = "$($a.cibleNom) : $($a.raison)$repris"; categorie = 'Alerte'; id = [string]$a.id; cible = [string]$a.cible; de = $null; vers = $a.gravite; raison = $a.raison })
        }
    }
    # une condition disparue avant sa confirmation est oubliée sans bruit :
    # ni alerte, ni ligne au journal, ni courriel
    if ($null -ne $EnAttente) {
        foreach ($id in @($EnAttente.Keys)) { if (-not $vues.ContainsKey($id)) { $EnAttente.Remove($id) } }
    }
    foreach ($id in @($Magasin.Keys)) {
        if (-not $vues.ContainsKey($id)) {
            $clos = $Magasin[$id]
            $duree = ''
            $dd = ConvertTo-DateLue $clos.depuis
            if ($null -ne $dd) { $duree = ' après ' + (Format-Duree $dd $Maintenant) }
            & $noter ([pscustomobject]@{ date = $nowIso; libelle = "$($clos.cibleNom) rétabli$duree"; categorie = 'Alerte'; id = [string]$clos.id; cible = [string]$clos.cible; de = [string]$clos.gravite; vers = 'ok'; raison = $clos.raison })
            if ($null -ne $AcquisRecents -and (Test-ChampDefini $clos 'acquitte')) {
                $recur = ($null -ne $Recurrences -and [int]$Recurrences[[string]$id] -ge 3 -and [string]$clos.gravite -ne 'critique')
                $AcquisRecents[[string]$id] = @{ acquitte = $clos.acquitte; gravite = [string]$clos.gravite; clos = $Maintenant; recurrent = $recur }
            }
            $Magasin.Remove($id)
        }
    }
    # les alertes acquittées passent en fin de liste : quelqu'un s'en occupe déjà
    $rang = @{ critique = 0; alerte = 1 }
    return @($Magasin.Values | Sort-Object `
            @{ Expression = { if (Test-ChampDefini $_ 'acquitte') { 1 } else { 0 } } }, `
            @{ Expression = { $rang[[string]$_.gravite] } }, `
            @{ Expression = { $_.depuis } })
}

# Dictionnaire nom -> système d'exploitation, lu dans l'annuaire. Sert à compléter
# les métriques collectées par agent (check_nt ne donne pas le nom de l'OS).
# Gardé côté collecteur, jamais publié tel quel (538 entrées).
function Get-OsParNomAD {
    $map = @{}
    try {
        $racine = [adsi]'LDAP://RootDSE'
        $defaut = [string]$racine.defaultNamingContext.Value
        $rc = [adsisearcher]::new([adsi]"LDAP://$defaut", '(objectCategory=computer)')
        $rc.PageSize = 1000
        [void]$rc.PropertiesToLoad.AddRange(@('dnshostname', 'name', 'operatingsystem', 'operatingsystemversion'))
        foreach ($e in $rc.FindAll()) {
            if (-not $e.Properties.Contains('operatingsystem')) { continue }
            $os = [string]$e.Properties['operatingsystem'][0]
            if (-not $os) { continue }
            $ver = if ($e.Properties.Contains('operatingsystemversion')) { [string]$e.Properties['operatingsystemversion'][0] } else { $null }
            $val = @{ os = $os; version = $ver }
            if ($e.Properties.Contains('dnshostname')) { $map[([string]$e.Properties['dnshostname'][0]).ToLowerInvariant()] = $val }
            if ($e.Properties.Contains('name')) { $map[([string]$e.Properties['name'][0]).ToLowerInvariant()] = $val }
        }
    } catch {}
    return $map
}

# Complète un relevé de métriques avec l'OS trouvé dans l'annuaire, à partir du nom
# de l'hôte (FQDN ou nom court).
function Add-OsAnnuaire {
    param($Metriques, [string]$Nom, $OsParNom)
    if ($null -eq $Metriques -or -not $Nom -or $null -eq $OsParNom) { return $Metriques }
    if ($Metriques.Contains('os') -and $Metriques.os) { return $Metriques }
    $n = $Nom.ToLowerInvariant()
    $v = $null
    if ($OsParNom.ContainsKey($n)) { $v = $OsParNom[$n] }
    else { $court = ($n -split '\.')[0]; if ($OsParNom.ContainsKey($court)) { $v = $OsParNom[$court] } }
    if ($v) {
        $Metriques.os = $v.os
        if ((-not $Metriques.version) -and $v.version) { $Metriques.version = $v.version }
    }
    return $Metriques
}

# Affine le type d'un hôte avec l'annuaire, bien plus fiable que l'empreinte de
# ports : l'AD sait si la machine tourne sous un OS serveur ou client. Les rôles
# précis déjà identifiés par des ports non ambigus sont conservés.
function Get-TypeDepuisAnnuaire {
    param([string]$TypePorts, [string]$Nom, $OsParNom)
    if (-not $Nom -or $null -eq $OsParNom) { return $TypePorts }
    # NB : 'Telephone IP' n'est PAS préservé — c'est justement le faux positif que
    # produit un pare-feu qui accepte le port SIP. Un vrai téléphone n'est pas dans
    # l'annuaire, donc il conservera son type faute de correspondance.
    if ($TypePorts -in @('Base de donnees', 'Hyperviseur', 'Imprimante', 'Equipement reseau', 'Controleur de domaine')) { return $TypePorts }
    $n = $Nom.ToLowerInvariant()
    $v = $null
    if ($OsParNom.ContainsKey($n)) { $v = $OsParNom[$n] }
    else { $court = ($n -split '\.')[0]; if ($OsParNom.ContainsKey($court)) { $v = $OsParNom[$court] } }
    if (-not $v) { return $TypePorts }
    $os = [string]$v.os
    if ($os -match 'Server') { return 'Serveur Windows' }
    if ($os -match 'Windows') { return 'Poste Windows' }
    return $TypePorts
}

# --- Identification d'un équipement : hiérarchie de preuves ------------------
# La convention d'adressage du parc (.231-.237 = switchs, .150 = routeur) est un
# INDICE, pas une preuve : à la DG, 10.10.1.234 est un NAS. Tout ce qui est plus
# sûr que l'adresse doit donc pouvoir la contredire.

# Un sysDescr SNMP décrit l'équipement lui-même : c'est la meilleure preuve
# dont on dispose. Encore faut-il distinguer un switch d'un NAS ou d'une
# imprimante, qui répondent aussi volontiers en SNMP.
function Test-SignatureReseau {
    param([string]$Description)
    if (-not $Description) { return $false }
    if ($Description -match '(?i)synology|qnap|diskstation|rackstation|truenas|netapp') { return $false }
    if ($Description -match '(?i)jetdirect|laserjet|officejet|kyocera|lexmark|ricoh|canon|epson|brother|xerox|e-studio|sharp mx') { return $false }
    if ($Description -match '(?i)microsoft windows') { return $false }
    return [bool]($Description -match '(?i)switch|router|routeur|procurve|aruba|j9\d{3}|j\d{4}a|comware|cisco|ios software|juniper|mikrotik|ubiquiti|unifi|netgear|d-link|tp-link|zyxel|stormshield|fortigate|fortios|pfsense|sonicwall|firewall|pare-feu|access point|borne wi')
}

# Description que l'équipement donne de lui-même en SNMP (sysDescr, OID 1.3.6.1.2.1.1.1.0).
function Get-SysDescr {
    param($Snmp)
    if ($null -eq $Snmp) { return '' }
    foreach ($cle in @('sysDescr', 'description')) {
        try { if ($Snmp.$cle) { return [string]$Snmp.$cle } } catch {}
    }
    return ''
}

# Onduleurs. Ils se signalent par leur carte réseau d'administration (APC NMC,
# Eaton NetworkCard, Riello NetMan, Socomec NetVision…) dont le sysDescr est
# très reconnaissable. À défaut, par leur nom : « ond », « ups », « asi ».
function Test-SignatureOnduleur {
    param([string]$Description, [string]$Nom)
    if ($Description -match '(?i)\bUPS\b|smart-?ups|back-?ups|symmetra|\bAPC\b|apc nmc|eaton|riello|socomec|netvision|netman|liebert|vertiv|powerware|galaxy\b|merlin gerin|\bMGE\b|onduleur|power ?manag') { return $true }
    if (-not $Nom) { return $false }
    $n = (([string]$Nom) -split '\.')[0]
    return [bool]($n -match '(?i)(^|[-_])(ond|ups|asi)[0-9]*($|[-_]|[0-9])|onduleur')
}

# Bornes Wi-Fi. Dans ce parc elles sont nommées « AP » suivi de leur numéro
# (AP0627, AP1406…). On exige des CHIFFRES après « AP » : sans cela, « APACHE »
# ou « APPLI-SRV » seraient pris pour des bornes.
function Test-SignatureBorneWifi {
    param([string]$Description, [string]$Nom)
    if ($Description -match '(?i)access ?point|\bAP\b.*(unifi|aruba|ruckus|meraki)|unifi ap|\bUAP\b|aironet|\bAIR-[A-Z]|ruckus|meraki mr') { return $true }
    if (-not $Nom) { return $false }
    $n = (([string]$Nom) -split '\.')[0]
    # (« AH-77cf40 » : nom d'usine d'une borne Aerohive, le reste de son adresse MAC)
    return [bool]($n -match '(?i)^ap[0-9]{2,}|(^|[-_])borne[-_]?wifi|^AH-[0-9a-f]{6}$')
}

# Appel malade des EHPAD : les postes qui reçoivent et gèrent les appels des
# résidents. Convention de la FMT, comme PO pour les postes et IM pour les
# imprimantes : « AM » + code du site + numéro (03/11 : AM1401 Kerborchis,
# AM1502 Tigwen, AM9101 Prat-Maria — HP Pro Mini, seuls « AM » de GLPI), et
# « AMCL » + numéro pour un poste client (AMCL1501, Kerborchis, Windows 7,
# confirmé par l'exploitant). Et le matériel d'un fabricant d'appel malade
# (Televic à Penalle, carte réseau lue par le contrôleur UniFi).
function Test-SignatureAppelMalade {
    param([string]$Nom, [string]$Fabricant)
    if ($Fabricant -match '(?i)\btelevic\b|\btunstall\b|\baustco\b|\brauland\b|hill-?rom|\bjeron\b|tektone|west-?com') { return $true }
    if (-not $Nom) { return $false }
    return [bool]((([string]$Nom) -split '\.')[0] -match '(?i)^AM(CL)?[-_]?\d{3,}$')
}

# Fabricant d'une carte réseau d'après les 6 premiers chiffres de son adresse
# MAC : registre public IEEE (moteur/oui.tsv, 40 438 préfixes, chargé une seule
# fois). Le contrôleur UniFi ne le donne que pour ses clients ; 453 machines
# avaient une adresse MAC sans fabricant (03/11). Une adresse privée (tirée au
# hasard par un téléphone : bit « administrée localement ») n'a pas de fabricant.
$script:CheminOui = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'oui.tsv' } else { '' }
$script:OUI = $null
function Get-FabricantMac {
    param([string]$Mac)
    $h = ($Mac -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    if ($h.Length -lt 6) { return '' }
    if ([Convert]::ToInt32($h.Substring(1, 1), 16) -band 2) { return '' }
    if ($null -eq $script:OUI) {
        $script:OUI = [System.Collections.Generic.Dictionary[string, string]]::new(45000)
        if ($script:CheminOui -and [IO.File]::Exists($script:CheminOui)) {
            foreach ($l in [IO.File]::ReadLines($script:CheminOui)) {
                if ($l.Length -gt 7 -and $l[0] -ne '#' -and $l[6] -eq "`t") { $script:OUI[$l.Substring(0, 6)] = $l.Substring(7) }
            }
        }
    }
    $v = $null
    if ($script:OUI.TryGetValue($h.Substring(0, 6), [ref]$v)) { return $v }
    return ''
}

# Le fabricant de la carte réseau (adresse MAC, lu par le contrôleur UniFi) dit
# ce qu'est un appareil qui ne montre rien d'autre : tous ports fermés, pas de
# nom. Seulement des fabricants qui ne font qu'une chose — Intel, Samsung,
# Murata ou Netgear ne disent rien de sûr.
function Get-TypeParFabricant {
    param([string]$Fabricant, [string]$Mac)
    # adresse virtuelle d'un routeur (VRRP : 00:00:5e:00:01:xx, la passerelle partagée)
    if ($Mac -match '(?i)^00[:-]00[:-]5e[:-]00[:-]0[12][:-]') { return 'Routeur' }
    if (-not $Fabricant) { return '' }
    if ($Fabricant -match '(?i)oneaccess') { return 'Routeur' }        # box des opérateurs (Orange)
    if ($Fabricant -match '(?i)\bAPC\b|american power conversion|\beaton\b|socomec|riello') { return 'Onduleur' }
    if ($Fabricant -match '(?i)\bmitel\b|aastra|ALE International|alcatel-lucent enterprise|spectralink|yealink|\bsnom\b|polycom|gigaset|grandstream|fanvil|avaya') { return 'Telephone IP' }
    if ($Fabricant -match '(?i)\bhager\b|siemens building|distech|\bsauter\b|\bwago\b|loxone|\bsomfy\b') { return 'Automate GTC' }
    # (lot 99) caméras et enregistreurs : 10.10.50.220 et .221 (Lycée-KBZ, Dahua) restaient « Hote »
    if ($Fabricant -match '(?i)dahua|hikvision|axis communications|vivotek|hanwha|uniview|reolink|amcrest|foscam|mobotix') { return 'Camera' }
    # (lot 117) des fabricants d'une seule chose, que les baux DHCP font connaître (Phare n'a pas la MAC des sites
    # distants) : terminaux de paiement (10.10.55.3 et .221 Ingenico, 10.10.26.24 Verifone) et centrales d'alarme
    # (10.10.32.24 Ajax Systems, 10.10.45.1 GE Security)
    if ($Fabricant -match '(?i)\bingenico\b|\bverifone\b|\bworldline\b|pax technology') { return 'Terminal de paiement' }
    if ($Fabricant -match '(?i)ajax systems|ge security|\brisco\b|paradox security|texecom|digital security controls|\bvisonic\b') { return 'Alarme' }
    return ''
}

# Une machine qui ne répond pas au ping n'est pas forcément éteinte : un
# pare-feu Windows bloque souvent l'écho ICMP et laisse le reste (03/11 : AM1401
# et AM9101, muets au ping depuis des semaines, allumés, 135 et 139 ouverts).
# Ports à essayer : ses services connus, à défaut ceux d'un poste Windows —
# JAMAIS les ports fantômes du pare-feu des sites (21, 25, 80, 110, 143, 443,
# 445, 5060 répondent pour n'importe quelle adresse), ni ceux écartés pour elle.
$script:PORTS_FANTOMES_SITES = @(21, 25, 80, 110, 143, 443, 445, 5060)
function Get-PortsRepli {
    param($Rec, [bool]$Distant = $true)
    Set-StrictMode -Off
    $ecartes = @(); try { $ecartes = @($Rec.portsFantomes | ForEach-Object { [int]$_ }) } catch {}
    if ($Distant) { $ecartes += $script:PORTS_FANTOMES_SITES }
    $connus = @(); try { $connus = @($Rec.services | Where-Object { $_ } | ForEach-Object { [int]$_.port }) } catch {}
    $connus = @($connus | Where-Object { $_ -notin $ecartes })
    $pref = @(135, 139, 3389, 22, 5985, 9100)
    $ordre = @(@($pref | Where-Object { $_ -in $connus }) + @($connus | Where-Object { $_ -notin $pref }))
    if ($ordre.Count) { return @($ordre | Select-Object -First 3) }
    if ([string]$Rec.type -in @('Poste Windows', 'Machine Windows', 'Serveur Windows', 'Controleur de domaine', 'Appel malade')) { return @(135, 139) }
    return @()
}

# Plusieurs machines à la fois, chacune sur ses ports : rend ip -> premier port
# qui a accepté la connexion (une machine absente n'a répondu sur aucun).
function Test-PortsMulti {
    param([hashtable]$Cibles, [int]$DelaiMs = 800)
    $essais = [System.Collections.Generic.List[object]]::new()
    if ($env:PHARE_DEMO -eq '1' -and $Cibles) { $Cibles = $Cibles.Clone(); foreach ($x in @($Cibles.Keys | Where-Object { [string]$_ -notmatch '^127\.' })) { $Cibles.Remove($x); if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "Test-PortsMulti $x`n") } catch {} } } }   # (verrou de la démonstration)
    foreach ($ip in @($Cibles.Keys)) {
        foreach ($p in @($Cibles[$ip])) {
            $c = [System.Net.Sockets.TcpClient]::new(); $t = $null
            try { $t = $c.ConnectAsync([string]$ip, [int]$p) } catch {}
            $essais.Add(@{ ip = [string]$ip; port = [int]$p; client = $c; tache = $t })
        }
    }
    $taches = @($essais | Where-Object { $_.tache } | ForEach-Object { $_.tache })
    if ($taches.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll($taches, $DelaiMs + 300) } catch {} }
    $ouverts = @{}
    foreach ($e in $essais) {
        if (-not $ouverts.ContainsKey($e.ip) -and $e.tache -and $e.tache.Status -eq 'RanToCompletion' -and $e.client.Connected) { $ouverts[$e.ip] = $e.port }
        try { $e.client.Close() } catch {}
    }
    return $ouverts
}

# Les machines de -Recs muettes au ping mais bien là : un port TCP répond, et
# si elle donne son nom NetBIOS, c'est le sien (une autre machine a pu prendre
# l'adresse). Rend ip -> port qui a répondu.
function Find-PresentsSansPing {
    param([object[]]$Recs, [scriptblock]$EstDistant = { param($ip) $true }, [int]$DelaiMs = 800, [int]$Max = 120)
    Set-StrictMode -Off
    $cibles = @{}
    foreach ($r in @($Recs | Select-Object -First $Max)) {
        $ports = @(Get-PortsRepli -Rec $r -Distant ([bool](& $EstDistant ([string]$r.ip))))
        if ($ports.Count) { $cibles[[string]$r.ip] = $ports }
    }
    if (-not $cibles.Count) { return @{} }
    $ouverts = Test-PortsMulti -Cibles $cibles -DelaiMs $DelaiMs
    if (-not $ouverts.Count) { return @{} }
    $noms = @{}
    try { $noms = Resolve-NomsNetBios -Adresses @($ouverts.Keys) -DelaiMs 700 } catch {}
    $presents = @{}
    foreach ($ip in @($ouverts.Keys)) {
        $r = @($Recs | Where-Object { [string]$_.ip -eq $ip })[0]
        $court = if ($r -and $r.nom) { (([string]$r.nom) -split '\.')[0].ToUpperInvariant() } else { '' }
        if ($noms.ContainsKey($ip) -and $court -and ([string]$noms[$ip]).ToUpperInvariant() -ne $court) { continue }
        $presents[$ip] = $ouverts[$ip]
    }
    return $presents
}

# Un NAS reste un NAS, même posé sur une adresse réservée aux switchs.
function Test-StockageReseau {
    param([string]$Nom, $Snmp)
    $d = Get-SysDescr $Snmp
    if ($d -match '(?i)synology|qnap|diskstation|rackstation|truenas|netapp|dsm ') { return $true }
    if (-not $Nom) { return $false }
    # le nom court suffit : nas1, nas2, nasdg, srv-nas1… sont tous des NAS du parc
    $n = (([string]$Nom) -split '\.')[0]
    return [bool]($n -match '(?i)(^|[-_])nas([0-9]|[a-z]{0,4}$|[-_]|$)|synology|qnap|(^|[-_])stock(age)?[0-9]*($|[-_])')
}

# Conventions de nommage du parc, relevées sur l'inventaire de production
# (2026-10-30) : postes « PO » + numéro (414), « PC » + numéro (181), postes de
# réserve et de prêt, clients légers « CL » ; imprimantes nommées par leur
# fabricant (Konica Minolta « KM » + 6 chiffres hexadécimaux, Brother « BRN »/
# « BRW » + adresse MAC, HP « HP » + 6, Ricoh « RNP ») ou par le parc (« IM »,
# « COPIEUR ») ; serveurs « SRV » et « RDS ».
function Get-TypeParNom {
    param([string]$Nom, [string]$TypePorts)
    if (-not $Nom) { return '' }
    $n = (([string]$Nom) -split '\.')[0].ToUpperInvariant()
    if ($n -match '^(KM[0-9A-F]{6}|BR[NW][0-9A-F]{12}|NPI[0-9A-F]{6}|HP[0-9A-F]{6}|RNP[0-9A-F]{8,}|EPSON[0-9A-F]{6}|XRX[0-9A-F]{8,}|IM\d{2,}|IMSPARE\d*|CO\d{4}|COPIEUR\w*|IMPRIMANTE\w*)$') { return 'Imprimante' }
    if ($n -match '^(PO\d{3,}|PO\d+SI\d+|POSPARE\d*|PC\d{3,}|PCSPARE\d*|PRET\d+|CL\d{3,}|CAISSE\w*|DESKTOP-\w+|LAPTOP-\w+)$') { return 'Poste Windows' }
    if ($n -match '^(SRV|RDS)') {
        # un serveur Linux (SRV-DOCKER, SRV-WIFI-UNIFI) garde ce que ses ports disent
        if ($TypePorts -in @('Hote Linux / SSH', 'Serveur web', 'NAS / stockage')) { return '' }
        return 'Serveur Windows'
    }
    # (lot 117) les noms que ces appareils se donnent dans leur bail DHCP : « VFI-401-407-614 » (un TPE Verifone : VFI
    # suivi de son numéro de série), « Ajax-002B3115 » (une centrale d'alarme Ajax), « alarme-cds » (nommée par l'exploitant)
    if ($n -match '^VFI-[\d-]{6,}$') { return 'Terminal de paiement' }
    if ($n -match '^AJAX-[0-9A-F]{6,}$|^ALARME') { return 'Alarme' }
    return ''
}

# Windows lu dans la négociation SMB (Sondes.ps1) : poste ou serveur d'après la
# version ; quand la version est commune aux deux (17763, 14393, 26100), le nom
# tranche, et à défaut c'est « Machine Windows ».
function Get-TypeParSmb {
    param($Smb, [string]$Nom)
    $w = Get-WindowsParSmb $Smb
    if ($null -eq $w) { return '' }
    if ($w.nature -eq 'serveur') { return 'Serveur Windows' }
    if ($w.nature -eq 'poste') { return 'Poste Windows' }
    $parNom = Get-TypeParNom -Nom $Nom -TypePorts 'Machine Windows'
    if ($parNom -in @('Serveur Windows', 'Poste Windows')) { return $parNom }
    return 'Machine Windows'
}

# Réponse à la découverte Ubiquiti : le modèle dit ce qu'est l'équipement.
function Get-TypeUbnt {
    param($Ubnt)
    if ($null -eq $Ubnt) { return '' }
    $m = ''
    try { $m = "$($Ubnt.modele) $($Ubnt.plateforme)" } catch {}
    if (-not $m.Trim()) { return 'Equipement reseau' }
    if ($m -match '(?i)\b(UDM|UDR|UXG|USG|UCG|UGW|UDW|EFG|ER-?\d|EdgeRouter)') { return 'Routeur' }
    if ($m -match '(?i)\b(USW|US-?\d|USL|USM|USF|USP\d|ES-\d|EdgeSwitch|Flex)') { return 'Equipement reseau' }
    if ($m -match '(?i)\b(UAP|U6|U7|UAL|UAE|UK-|UHD|UFL|BZ2|U2|NanoHD|IW-|AC-(Pro|Lite|LR|Mesh))') { return 'Borne Wi-Fi' }
    return 'Equipement reseau'
}

# Page d'accueil web ou en-tête SIP : beaucoup d'équipements s'y nomment.
function Get-TypeParWeb {
    param($Web)
    if ($null -eq $Web) { return '' }
    $t = ''
    try { $t = "$($Web.titre) | $($Web.serveur) | $($Web.certSujet) | $($Web.redirige)" } catch {}
    # (lot 99) l'autorité qui a signé le certificat et la page lue derrière une redirection :
    # elles nomment souvent l'appareil, mais ne servent qu'aux règles du lot 99 (les anciennes
    # ne les regardaient pas, et un nom de fabricant dans un émetteur ne doit pas les réveiller)
    $t2 = $t
    try { $t2 = ("$t | $($Web.certEmetteur) | $($Web.page)") -replace '[ \s]+', ' ' } catch {}   # espaces insécables des certificats compris
    # switch Cisco Small Business (Sx200/300/350) : page de connexion sans titre,
    # sous « /cs<8 hexa>/config/log_off_page.htm » (02/11 : 10.10.16.232, Penalle)
    if ($t -match '(?i)/cs[0-9a-f]{8}/config/|log_off_page\.htm') { return 'Equipement reseau' }
    # Avelgenwerzh, 02/11 — ce que le relevé avait lu sans savoir le lire :
    # - gestion technique du bâtiment : Siemens Desigo (écran PXM30.E « O=Siemens,
    #   OU=BT Division », modules TX-OPEN sous Windows CE), centrale d'air « CTA DF Cuisine » ;
    if ($t -match '(?i)O=Siemens.*OU=BT Division|PID:PX|/txopen/|Microsoft-WinCE|desigo|\bCTA\b|\bGTC\b|\bGTB\b|chaufferie|climatisation|\bsauter\b|distech') { return 'Automate GTC' }
    # - affichage dynamique : lecteurs Innes, système Gekkota ;
    if ($t -match '(?i)gekkota|\.playout') { return 'Affichage dynamique' }
    # (lot 99) ce que la page dit en toutes lettres, avant les règles à fabricant plus larges :
    # - l'annuaire téléphonique d'un autocom Aastra / Mitel (10.10.22.246 PFS, 10.10.2.246
    #   DITEP-MLM : « e-diatonis ASx P12 - Service Annuaire », derrière une redirection) ;
    if ($t2 -match '(?i)e-?diatonis|whitepages_') { return 'Serveur telephonie' }
    # - (lot 105) l'autocom Alcatel-Lucent OmniPCX Office : certificat « OU=OmniPCX Office », signé « OXO Root CA »
    #   (Tigwen 10.10.15.246, Escale 10.10.7.151, Missilien 10.10.23.149, Lycée-KBZ 10.10.50.250 : pris pour des téléphones) ;
    if ($t2 -match '(?i)OmniPCX|OXO Root CA') { return 'Serveur telephonie' }
    # - JAMAIS un « FortiGate » d'après l'émetteur d'un certificat (essai du 19/11 sur le parc réel :
    #   251 machines — bornes Aerohive, postes, switchs — portent un certificat « signé » par
    #   FG180FTK23902250 : le pare-feu RE-SIGNE les certificats qu'il inspecte, le sujet reste
    #   celui de l'appareil, seul l'émetteur devient le sien. L'émetteur ne dit rien de l'appareil
    #   derrière quand un FortiGate est sur le chemin) ;
    # - une caméra ou un enregistreur : l'autorité du certificat se nomme « Dahua Device NVR CA »,
    #   « Dahua Device IPC CA » (10.10.50.220 et .221, Lycée-KBZ) ;
    if ($t2 -match '(?i)dahua|hikvision|axis communications|vivotek|hanwha|uniview|reolink|amcrest|DNVRS-Webs') { return 'Camera' }
    # - un téléviseur connecté : le certificat « Sony TV BRAVIA … Cast ICA » (Widevine) ;
    if ($t2 -match '(?i)\bbravia\b|bravia_|cast ica|chromecast|\bwebos\b|\btizen\b|android tv') { return 'Televiseur' }
    # (lot 104, classement de « Autres ») :
    # - le récepteur sans fil d'un appel malade STT Condigi (10.10.23.46 et .47, Missilien : « WELCOME to Wireless Receiver (WLR) ») ;
    if ($t2 -match '(?i)Wireless Receiver \(WLR\)|condigi') { return 'Appel malade' }
    # - un terminal de paiement (10.10.7.15, Escale : certificat « OU=POS, O=Gemalto ») ;
    if ($t2 -match '(?i)OU=POS,\s*O=Gemalto|O=Gemalto,.*OU=POS|\bingenico\b|\bverifone\b|\bworldline\b') { return 'Terminal de paiement' }
    # - un serveur série Lantronix (10.10.35.230 : la page renvoie vers « secure/ltx_conf.htm ») ;
    if ($t2 -match '(?i)ltx_conf|lantronix') { return 'Interface de gestion' }
    # - switchs : le nom de la FMT dans leur certificat (CN=SW3506…), ou le serveur
    #   web des HPE OfficeConnect / Aruba (« eHTTP »).
    if ($t -match '(?i)CN=SW\d{3,}\b|\beHTTP v') { return 'Equipement reseau' }
    # la console de gestion d'un serveur : HPE iLO (certificat « CN=ILO<série>,
    # O=Hewlett Packard Enterprise, OU=ISS » — la page d'accueil n'a pas de
    # titre, mesuré le 02/11 sur 10.10.1.235), Dell iDRAC, Lenovo XClarity, IPMI
    if ($t -match '(?i)CN=ILO|OU=ISS\b|integrated lights-out|\biLO \d|ilo-server|idrac|integrated dell remote|xclarity|supermicro|\bipmi\b|\bBMC\b') { return 'Interface de gestion' }
    # bornes Wi-Fi Aerohive (Extreme Networks) : leur serveur web est « Hiawatha »
    # (03/11 : Penalle AH-77cf40…, les .238 de Kerborchis, Prat-Maria, des Odyssée…)
    if ($t -match '(?i)\bHiawatha\b') { return 'Borne Wi-Fi' }
    if ($t -match '(?i)konica|bizhub|brother|laserjet|officejet|pagewide|kyocera|taskalfa|ecosys|lexmark|ricoh|aficio|canon|imagerunner|i-sensys|epson|xerox|workcentre|versalink|sharp|toshiba e-studio|km-mfp|jetdirect') { return 'Imprimante' }
    if ($t -match '(?i)mitel|yealink|snom|grandstream|polycom|cisco ip phone|gigaset|aastra|fanvil') { return 'Telephone IP' }
    if ($t -match '(?i)synology|diskstation|qnap|truenas|readynas') { return 'NAS / stockage' }
    if ($t -match '(?i)procurve|aruba|officeconnect|comware|hpe switch|instant on|unifi switch|edgeswitch|netgear prosafe|tp-link.*switch') { return 'Equipement reseau' }
    if ($t -match '(?i)apc|network management card|eaton|netvision|netman') { return 'Onduleur' }
    if ($t -match '(?i)vmware esxi|proxmox') { return 'Hyperviseur' }
    return ''
}

# (lot 104) Les bannières des ports d'administration lues au relevé (port -> texte), en un seul texte.
function Get-TexteBannieres {
    param($Bannieres)
    if ($null -eq $Bannieres) { return '' }
    $v = @()
    try { if ($Bannieres -is [System.Collections.IDictionary]) { $v = @($Bannieres.Values) } else { $v = @($Bannieres.PSObject.Properties | Where-Object { $_.Name -ne 'vu' } | ForEach-Object { $_.Value }) } } catch {}
    return ((@($v | Where-Object { $_ -and ([string]$_) -notmatch '^\d{4}-\d\d-\d\dT' }) | ForEach-Object { [string]$_ }) -join ' | ')
}
# Le type que dit une bannière, seulement quand elle est sans ambiguïté :
# « SSH-2.0-cryptlib » est le serveur SSH des cartes réseau d'onduleur APC (Network Management Card).
function Get-TypeParBanniere {
    param($Bannieres)
    $t = Get-TexteBannieres $Bannieres
    if (-not $t) { return '' }
    if ($t -match '(?i)SSH-2\.0-cryptlib') { return 'Onduleur' }
    if ($t -match '(?i)\bXT100G2 FTP server') { return 'Appel malade' }   # (lot 106) centrale Televic
    return ''
}

# Une preuve gardée sur l'enregistrement d'une machine (smb, ubnt, web), ou $null.
function Get-Preuve {
    param($Rec, [string]$Cle)
    if ($null -ne $Rec -and $Rec -is [System.Collections.IDictionary] -and $Rec.Contains($Cle)) { return $Rec[$Cle] }
    return $null
}

# Types que l'on considère comme établis : l'annuaire ou une empreinte de ports
# sans ambiguïté. Dans ce cas la convention d'adressage ne reprend pas la main.
function Test-TypeEtabli {
    param([string]$Type)
    return ($Type -in @('Serveur Windows', 'Poste Windows', 'Machine Windows', 'Controleur de domaine',
            'Base de donnees', 'Hyperviseur', 'Imprimante', 'NAS / stockage', 'Serveur Linux', 'Interface de gestion', 'Appel malade'))
}

# Décide du type d'un hôte. Le classement manuel est traité par l'appelant : il
# prime sur tout et n'arrive jamais ici.
# Type déduit du schéma réseau documenté (champ `os` d'abord, `roles` ensuite).
# Rend '' si le schéma ne permet pas de conclure.
function Get-TypeDocumente {
    param($Documente)
    if ($null -eq $Documente) { return '' }
    $os = ''; $roles = ''
    try { $os = [string]$Documente.os } catch {}
    try { $roles = (@($Documente.roles) -join ' ') } catch {}
    if ($os -match '(?i)\bapc\b|apc nmc|eaton|riello|socomec|onduleur|\bups\b') { return 'Onduleur' }
    if ($roles -match '(?i)\bups\b|onduleur|alimentation')     { return 'Onduleur' }
    # la carte de gestion d'un serveur (02/11 : 10.10.1.235 « iLO HRVFMT », rôles
    # iLO et IPMI, que la convention d'adressage prenait pour un switch)
    if ("$os $roles" -match '(?i)\bilo\b|lights-out|idrac|\bipmi\b|\bbmc\b|xclarity|\bimm2?\b') { return 'Interface de gestion' }
    if ($roles -match '(?i)borne|access ?point|\bwifi\b.*borne') { return 'Borne Wi-Fi' }
    if ($os -match '(?i)synology|qnap|dsm|truenas')           { return 'NAS / stockage' }
    if ($os -match '(?i)esxi|vmware|simplivity|hyper-?v|proxmox') { return 'Hyperviseur' }
    if ($os -match '(?i)switch|unifi|procurve|aruba|comware')  { return 'Equipement reseau' }
    if ($os -match '(?i)windows server')                       { return 'Serveur Windows' }
    # un serveur Linux : son système passe avant ses rôles (02/11 : UNIFI-CTRL,
    # Debian, rôle « UniFi », était classé switch ; MOBILEIRON, Linux, « hôte »)
    if ($os -match '(?i)linux|debian|ubuntu|centos|red ?hat|rocky|alma|suse|freebsd') { return 'Serveur Linux' }
    if ($roles -match '(?i)\brouteur\b|\brouter\b')            { return 'Routeur' }
    if ($roles -match '(?i)esxi|hyperviseur|vcenter|vmware')   { return 'Hyperviseur' }
    if ($roles -match '(?i)\bswitch\b|ubiquiti|unifi')         { return 'Equipement reseau' }
    if ($roles -match '(?i)\bnas\b|stockage')                  { return 'NAS / stockage' }
    if ($roles -match '(?i)\bsql\b|base de donn')              { return 'Base de donnees' }
    if ($roles -match '(?i)\bAD\b|contr[ôo]leur de domaine')   { return 'Controleur de domaine' }
    if ($roles -match '(?i)imprimante|print')                  { return 'Imprimante' }
    return ''
}

# Équipements qui ne savent se décrire QU'EN SNMP.
#
# Un onduleur, une borne Wi-Fi, un NAS, un switch ou un routeur n'ont pas
# d'agent NSClient++ et n'en auront jamais. Les interroger avec l'agent produit
# « Agent injoignable ou poste non autorisé (allowed hosts) » — un message
# parfaitement trompeur qui désigne un problème d'autorisation inexistant.
#
# Cette liste était écrite en dur, réduite à deux types, à CINQ endroits de
# Phare.ps1 : choix du mode de mesure, remise à zéro au démarrage, classement
# manuel, et les deux branches de récolte. Les catégories Onduleur, Borne Wi-Fi
# et NAS ajoutées plus tard n'ont été reportées dans aucune. D'où un onduleur
# qui répondait en SNMP, dont la lecture réussie était enregistrée, puis
# aussitôt renvoyé vers l'agent au cycle suivant.
# (ADRIA, 09/12) les passerelles LoRaWAN Multitech : sans agent, lisibles en SNMP (branche privée Multitech, voir Snmp.ps1)
$script:TYPES_SNMP = @('Equipement reseau', 'Routeur', 'Onduleur', 'Borne Wi-Fi', 'NAS / stockage', 'Pare-feu', 'Interface de gestion', 'Passerelle LoRaWAN')

function Test-MesureParSnmp {
    param([string]$Type)
    return ([string]$Type -in $script:TYPES_SNMP)
}

# (lot 105) Le document d'adressage DTA 0008 posé sur les machines : nom et description (champs nomAdressage, noteAdressage,
# ligneAdressage), et le type quand la correspondance en donne un — comme un classement à la main (typeManuel, typeSource),
# posé UNE seule fois (adressageApplique) : l'exploitant reste libre de le changer ou de revenir à la détection, et rien
# n'écrase un classement qu'il a fait lui-même. Rend les machines reclassées : @{ ip; nom; type; avant }.
function Set-AdressageDocumente {
    param($Hotes, $Adressage)
    Set-StrictMode -Off
    $chg = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Hotes -or $null -eq $Adressage) { return }
    foreach ($ipk in @($Adressage.Keys)) {
        if (-not $Hotes.Contains([string]$ipk)) { continue }
        $rh = $Hotes[[string]$ipk]; $x = $Adressage[$ipk]
        if ($rh.local) { continue }
        if ([string]$rh.nomAdressage -ne [string]$x.nom) { $rh.nomAdressage = [string]$x.nom }
        if ($x.note) { if ([string]$rh.noteAdressage -ne [string]$x.note) { $rh.noteAdressage = [string]$x.note } } elseif ($rh.Contains('noteAdressage')) { $rh.Remove('noteAdressage') }
        if ($x.ligne -and [string]$rh.ligneAdressage -ne [string]$x.ligne) { $rh.ligneAdressage = [string]$x.ligne }
        if ($x.type -and -not $rh.typeManuel -and -not $rh.adressageApplique) {
            $avant = [string]$rh.type
            $rh.type = [string]$x.type; $rh.typeManuel = $true; $rh.typeSource = 'DTA 0008'; $rh.adressageApplique = $true
            $chg.Add(@{ ip = [string]$ipk; nom = [string]$x.nom; type = [string]$x.type; avant = $avant })
        }
    }
    return $chg.ToArray()   # déroulé : l'appelant fait @(…)
}

# cidr -> nom du site. L'inventaire d'abord ; puis les noms CHOISIS À LA MAIN, qui valent aussi pour un sous-réseau qui n'est PAS
# dans l'inventaire. (lot 102, 19/11) Le LAN des serveurs (10.10.254.0/24) n'y est pas : ses machines portent le nom brut du
# sous-réseau, et le renommage demandé (« LAN Serveurs ») restait sans effet — appliquerNomsSites ne lisait que l'inventaire.
function Get-NomsSitesParCidr {
    param($Sites, $Renommages)
    Set-StrictMode -Off
    $m = @{}
    foreach ($s in @($Sites)) { if ($s -and $s.cidr) { $m[[string]$s.cidr] = [string]$s.nom } }
    if ($Renommages) {
        foreach ($cd in @($Renommages.Keys)) {
            $n = ([string]$Renommages[$cd].nom).Trim()
            if ($n -and -not $m.ContainsKey([string]$cd)) { $m[[string]$cd] = $n }
        }
    }
    return $m
}

# Un équipement qui a répondu à la découverte Ubiquiti (UDP 10001) est mis sous surveillance et interrogé en SNMP : la règle
# est faite pour un switch en DHCP, hors de la convention .231-.237. (lot 101, 19/11) Elle ne vaut PAS pour une BORNE que le
# contrôleur UniFi gère : celui-ci décide (« les bornes, nombreuses, non », lecture du contrôleur), et lui donne son état.
# Les deux règles se contredisaient : l'étoile « surveillé en continu » apparaissait sur les bornes qui avaient répondu à la
# découverte (12 des 23 U7 Pro du site 15), le temps que le contrôleur la retire, puis revenait au relevé suivant.
function Test-SurveillerParUbnt {
    param($Rec)
    Set-StrictMode -Off
    if ($null -eq $Rec -or -not $Rec.Contains('ubnt')) { return $false }
    if (-not (Test-MesureParSnmp ([string]$Rec.type))) { return $false }
    if ($Rec.surveilleManuel) { return $false }
    # une borne du contrôleur : c'est lui qui tranche
    if ($Rec.Contains('unifi') -and $Rec.unifi -and [string]$Rec.unifi.typeUnifi -eq 'uap') { return $false }
    return $true
}

# LES SERVEURS SONT DANS LES SOUS-RÉSEAUX DE PRODUCTION (10.10.254.0/24 et
# 10.10.253.0/24 à la FMT ; config.json : decouverte.sousReseauxServeurs).
# Ailleurs, une page web ou un port de base de données ne fait pas un serveur :
# c'est la page d'administration d'une imprimante, d'une caméra, d'une box. Le
# 30/10, « Serveur web » en 10.10.8.6 et ailleurs ; l'exploitant : « mes
# serveurs de prod ne sont que sur 254 et 253, le reste je ne sais pas ce que
# c'est ». Hors de ces sous-réseaux, un type « serveur » déduit des ports, du
# nom ou d'une version de Windows est ramené à ce qu'on sait vraiment. Ce que
# le schéma réseau documente reste un serveur, où qu'il soit.
# (lot 170) les zones viennent du profil réseau (moteur/Profil.ps1) : plus de valeur par défaut ici
$script:ZONES_SERVEURS_DEFAUT = @()
function Resolve-TypeHote {
    param(
        [string]$TypePorts, [string]$Nom, $OsParNom, $Snmp, [string]$RoleReseau, $Documente,
        $Smb = $null, $Ubnt = $null, $Web = $null,
        [bool]$HorsZoneServeurs = $false,  # l'adresse n'est dans aucun sous-réseau de serveurs
        [string]$Fabricant = '', [string]$Mac = '',
        $Bannieres = $null                 # (lot 104) bannières SSH/FTP/Telnet lues au relevé : port -> texte
    )
    $t = Resolve-TypeHoteBrut -TypePorts $TypePorts -Nom $Nom -OsParNom $OsParNom -Snmp $Snmp -RoleReseau $RoleReseau -Documente $Documente -Smb $Smb -Ubnt $Ubnt -Web $Web -Fabricant $Fabricant -Mac $Mac -Bannieres $Bannieres
    # Dans les sous-réseaux des serveurs, une machine Linux ou Windows EST un
    # serveur (02/11 : SRV-Docker, MobileIron restaient « Hôte Linux / SSH »).
    if (-not $HorsZoneServeurs) {
        if ($t -eq 'Hote Linux / SSH') { return 'Serveur Linux' }
        if ($t -eq 'Machine Windows') { return 'Serveur Windows' }
        return $t
    }
    if (Get-TypeDocumente -Documente $Documente) { return $t }
    # Seules les déductions FAIBLES sont ramenées : un port web ou un port de
    # base de données ouvert. Windows Server, contrôleur de domaine et
    # hyperviseur ont des signatures sûres, et la DG en héberge de vrais hors de
    # 254/253 (titan-veeam, esxifmt-infra, les ESXi en 10.10.250.x).
    switch ($t) {
        'Serveur web' { return 'Hote' }                    # une interface web d'administration
        'Base de donnees' { return 'Hote' }
    }
    return $t
}

function Resolve-TypeHoteBrut {
    <#
      UNE SEULE AUTORITÉ. Il y avait trois endroits qui décidaient du type et se
      contredisaient : un switch UniFi documenté redevenait « Machine Windows »
      au relevé suivant, et le reclassement semblait sans effet.
      Ordre de confiance, du plus sûr au moins sûr :
        1. ce que l'équipement dit de lui-même en SNMP
        2. le NOM de l'hôte (un « nas1 » reste un NAS)
        3. LE SCHÉMA RÉSEAU documenté (système et rôles)
        4. l'annuaire Active Directory
        5. la convention d'adressage du parc
        6. l'empreinte de ports TCP — la moins fiable : derrière certains
           pare-feu, TOUS les ports paraissent ouverts
      (le classement manuel prime sur tout et n'arrive jamais ici)
    #>
    param(
        [string]$TypePorts,
        [string]$Nom,
        $OsParNom,
        $Snmp,
        [string]$RoleReseau,   # 'maitre' | 'switch' | 'routeur' | '' (déduit de l'adresse)
        $Documente,            # enregistrement du référentiel, ou $null
        $Smb = $null,          # négociation SMB : nom et version de Windows (Sondes.ps1)
        $Ubnt = $null,         # réponse à la découverte Ubiquiti
        $Web = $null,          # titre de la page d'accueil, serveur, certificat
        [string]$Fabricant = '', # fabricant de la carte réseau (contrôleur UniFi)
        [string]$Mac = '',
        $Bannieres = $null       # (lot 104) port -> bannière SSH/FTP/Telnet
    )
    $sysDescr = Get-SysDescr $Snmp
    $snmpOk = $false
    if ($null -ne $Snmp) { try { if ($Snmp.atteignable) { $snmpOk = $true } } catch {} }

    # 0. l'équipement Ubiquiti se décrit lui-même (modèle, plateforme) : aussi sûr qu'un sysDescr
    $parUbnt = Get-TypeUbnt $Ubnt
    if ($parUbnt -and -not ($snmpOk -and $sysDescr)) { return $parUbnt }

    # 1. l'équipement se décrit lui-même
    if ($snmpOk -and $sysDescr) {
        # passerelle UniFi décrite par son contrôleur
        if ($sysDescr -match '(?i)^unifi gateway|dream machine|\bUDM\b|\bUXG\b|\bUSG\b') { return 'Routeur' }
        # l'onduleur passe avant la signature réseau : sa carte d'administration
        # ressemble parfois à celle d'un équipement réseau
        if (Test-SignatureOnduleur -Description $sysDescr -Nom $Nom) { return 'Onduleur' }
        if (Test-StockageReseau -Nom $Nom -Snmp $Snmp) { return 'NAS / stockage' }
        # avant la signature réseau : une borne EST un équipement réseau, mais on
        # veut la distinguer d'un commutateur
        if (Test-SignatureBorneWifi -Description $sysDescr -Nom $Nom) { return 'Borne Wi-Fi' }
        if (Test-SignatureReseau -Description $sysDescr) {
            if ($RoleReseau -eq 'routeur') { return 'Routeur' }
            return 'Equipement reseau'
        }
        if ($sysDescr -match '(?i)jetdirect|laserjet|officejet|kyocera|lexmark|ricoh|canon|epson|brother|xerox|e-studio') { return 'Imprimante' }
    }

    # 1 bis (lot 211, « comment tu vois une borne Wi-Fi en 10.10.6.107 ? ») le certificat de l'appareil passe son NOM : AP0615
    # (10.10.6.107) est une imprimante d'étiquettes Zebra ZD421 (certificat « O=Zebra Technologies, CN=ZD421-… », carte
    # réseau Zebra, page « PRÊTE ») — un vieux nom DNS de borne resté sur une adresse réattribuée
    $certW = ''; try { if ($Web) { $certW = [string]$Web.certSujet } } catch {}
    if ($certW -match '(?i)O=Zebra Technologies' -and $certW -match '(?i)CN=(Z[DTQM]|G[KXCT]|ZE)\d') { return 'Imprimante' }

    # 2. le nom de l'hôte (et pour l'appel malade, son fabricant) — avant la
    # négociation SMB, qui ferait d'un poste d'appel malade un PC comme un autre
    if (Test-SignatureAppelMalade -Nom $Nom -Fabricant $Fabricant) { return 'Appel malade' }
    if (Test-SignatureOnduleur -Description '' -Nom $Nom) { return 'Onduleur' }
    if (Test-SignatureBorneWifi -Description '' -Nom $Nom) { return 'Borne Wi-Fi' }
    if (Test-StockageReseau -Nom $Nom -Snmp $Snmp) { return 'NAS / stockage' }

    # 3. le schéma réseau documenté
    $doc = Get-TypeDocumente -Documente $Documente
    if ($doc) { return $doc }

    # 4. l'annuaire
    $parAnnuaire = ''
    if ($Nom -and $null -ne $OsParNom -and $OsParNom.Count) {
        $t = Get-TypeDepuisAnnuaire -TypePorts $TypePorts -Nom $Nom -OsParNom $OsParNom
        if ($t -ne $TypePorts) { $parAnnuaire = $t }   # l'annuaire a réellement tranché
    }
    if ($parAnnuaire) { return $parAnnuaire }

    # 4 bis. Windows lu dans la négociation SMB : la machine dit sa version
    $parSmb = Get-TypeParSmb -Smb $Smb -Nom $Nom
    if ($parSmb) { return $parSmb }

    # 4 ter. les conventions de nommage du parc (PO…, PC…, KM…, SRV…)
    $parNom = Get-TypeParNom -Nom $Nom -TypePorts $TypePorts
    if ($parNom) { return $parNom }

    # 4 quater. ce que dit sa page d'accueil (imprimante, téléphone, NAS…)
    $parWeb = Get-TypeParWeb $Web
    # Une page qui dit clairement ce qu'est l'appareil passe la convention d'un
    # switch (.231 à .237) : une console iLO, un automate de GTC (10.10.35.235 et
    # .236, Siemens TX-OPEN, pris pour des switchs le 02/11), une imprimante…
    # La convention d'un ROUTEUR, elle, tient (la page d'une box ne dit rien de sûr).
    if ($parWeb -and (-not $RoleReseau -or $parWeb -eq 'Interface de gestion' -or
            ($RoleReseau -in @('switch', 'maitre') -and $parWeb -in @('Automate GTC', 'Affichage dynamique', 'Imprimante', 'NAS / stockage', 'Onduleur', 'Equipement reseau', 'Borne Wi-Fi', 'Camera', 'Televiseur', 'Serveur telephonie', 'Appel malade', 'Terminal de paiement')))) { return $parWeb }

    # 4 quater bis (lot 104). La bannière d'un service d'administration, quand les ports ne disent rien de plus :
    # « SSH-2.0-cryptlib » est la carte réseau d'un onduleur APC (10.10.91.250, Prat-Maria)
    if ($TypePorts -in @('Hote', 'Hote (ports fermes)', 'Hote Linux / SSH', 'Serveur web', '') -and $RoleReseau -notin @('routeur', 'passerelle')) {
        $parBan = Get-TypeParBanniere $Bannieres
        if ($parBan) { return $parBan }
    }

    # 4 quinquies. le fabricant de sa carte réseau, quand l'appareil ne montre rien
    # d'autre (ports fermés ou génériques) ; il passe la convention d'un switch,
    # pas celle d'un routeur. (lot 99) Une page web ne fait pas un serveur : avec elle,
    # seul un fabricant qui ne fait qu'une chose tranche (une caméra, un onduleur) —
    # Mitel, lui, fait des téléphones ET des serveurs d'annuaire.
    if ($TypePorts -in @('Hote', 'Hote (ports fermes)', 'Hote Linux / SSH', 'Serveur web', '') -and $RoleReseau -notin @('routeur', 'passerelle')) {
        $parFab = Get-TypeParFabricant -Fabricant $Fabricant -Mac $Mac
        if ($parFab -and ($TypePorts -ne 'Serveur web' -or $parFab -in @('Camera', 'Onduleur'))) { return $parFab }
        # (lot 104) un NETGEAR qui n'offre qu'une administration SSH et une page de connexion sans titre : un switch administrable
        # (10.10.50.2 et .3, Lycée-KBZ, OpenSSH 8.7, sur la même prise que les caméras : leurs switchs PoE) ; un NAS ou une box
        # NETGEAR, eux, ont une page qui se nomme
        $titreW = ''; if ($Web) { try { $titreW = [string]$Web.titre } catch {} }
        if ($Fabricant -match '(?i)netgear' -and $TypePorts -eq 'Hote Linux / SSH' -and (-not $titreW -or $titreW -match '(?i)^(\d{3}\b|moved|found|redirect)')) { return 'Equipement reseau' }
    }

    # 5. la convention d'adressage.
    # Elle passe AVANT l'empreinte de ports : « .150 = routeur » est une règle du
    # parc, tandis qu'un port 445 vu à travers un pare-feu qui accepte tout ne
    # prouve rien. C'est ce qui faisait apparaître des routeurs en « Machine
    # Windows » dès qu'on interrogeait depuis un autre point du réseau.
    if ($RoleReseau) {
        if ($RoleReseau -eq 'routeur') { return 'Routeur' }
        # .254 des réseaux du datacenter : l'interface du pare-feu (FortiGate)
        if ($RoleReseau -eq 'passerelle') { return 'Pare-feu' }
        return 'Equipement reseau'
    }

    # 6. faute de mieux, l'empreinte de ports
    return $TypePorts
}

# ------------------------------------------------ identité d'un équipement (lot 99)
#
# Le TYPE range un équipement dans une famille (« Hôte », « Téléphone IP »…) ;
# l'IDENTITÉ dit ce que c'est, précisément, et sur QUOI Phare l'affirme.
# 19/11 : 10.10.22.246 restait « Hôte » alors que sa page disait « e-diatonis
# ASx P12 - Service Annuaire » et sa carte réseau Mitel : Phare lisait la
# redirection (« 302 Found »), jamais la page derrière.
#
# Rien n'est sondé ici : l'identité se déduit des preuves déjà gardées sur
# l'enregistrement, de la plus sûre à la moins sûre :
#   1. ce que l'équipement dit de lui-même (modèle d'imprimante lu en SNMP, contrôleur
#      UniFi, découverte Ubiquiti, sysDescr SNMP, agent)          -> « certain »
#   2. la signature de sa page web ou de son certificat           -> « certain » si la
#      page nomme le produit, « probable » si seul le certificat ou l'en-tête le dit
# Un fabricant seul (adresse MAC) n'est PAS une identité : la fiche l'affiche déjà.
# Rend $null quand rien de précis ne se dit.
# les types qui ne disent encore rien : une signature web peut les préciser
$script:TYPES_NEUTRES_IDENTITE = @('Hote', 'Hote (ports fermes)', 'Hote Linux / SSH', 'Serveur web')
$script:SIGNATURES_IDENTITE = @(
    # le modèle suit le nom dans le titre : « ASx P12 » (10.10.22.246), « AMx » (10.10.2.246)
    @{ re = 'e-?diatonis\s+([A-Za-z]{2}x(?:\s+[A-Za-z]\d+)?)?'; fab = 'Aastra / Mitel'; conf = 'certain'; types = @('Serveur telephonie', 'Serveur Linux')
       produit = { param($m) 'e-diatonis' + $(if ($m.Groups[1].Success -and $m.Groups[1].Value.Trim()) { ' ' + $m.Groups[1].Value.Trim() }) + ' — serveur d''annuaire téléphonique' } }
    @{ re = 'OU=OmniPCX Office|OXO Root CA'; fab = 'Alcatel-Lucent Enterprise'; conf = 'certain'; types = @('Serveur telephonie'); produit = 'Alcatel-Lucent OmniPCX Office — autocom' }
    @{ re = 'Dahua Device NVR'; fab = 'Dahua'; conf = 'probable'; types = @('Camera'); produit = 'Dahua — enregistreur vidéo (NVR)' }
    @{ re = 'Dahua Device IPC'; fab = 'Dahua'; conf = 'probable'; types = @('Camera'); produit = 'Dahua — caméra IP' }
    @{ re = 'dahua'; fab = 'Dahua'; conf = 'probable'; types = @('Camera'); produit = 'Dahua — caméra ou enregistreur vidéo' }
    @{ re = 'hikvision'; fab = 'Hikvision'; conf = 'probable'; types = @('Camera'); produit = 'Hikvision — caméra ou enregistreur vidéo' }
    # (pas de signature « FortiGate » : voir Get-TypeParWeb, le pare-feu re-signe les certificats qu'il inspecte)
    @{ re = 'Sony TV BRAVIA'; fab = 'Sony'; conf = 'probable'; types = @('Televiseur'); produit = 'Téléviseur Sony BRAVIA (Google Cast)' }
    @{ re = 'OU=POS,\s*O=Gemalto|O=Gemalto,.*OU=POS'; fab = 'Gemalto'; conf = 'probable'; types = @('Terminal de paiement'); produit = 'Terminal de paiement Gemalto' }
    # (lot 104) le classement de « Autres »
    @{ re = 'Wireless Receiver \(WLR\)'; fab = 'STT Condigi'; conf = 'certain'; types = @('Appel malade'); produit = 'STT Condigi — récepteur sans fil d''appel malade (WLR)' }
    # (lot 106) les types que le document d'adressage DTA 0008 leur a donnés au lot 105 : 10.10.35.230 « Optimiseur
    # d'énergie RSW » (Automate GTC) parle par une passerelle Lantronix ; 10.10.55.251 PrimaGolf (Equipement metier) —
    # sans eux, la garde de type leur retirait l'identité
    @{ re = 'ltx_conf|lantronix'; fab = 'Lantronix'; conf = 'probable'; types = @('Interface de gestion', 'Automate GTC'); produit = 'Lantronix — passerelle série / IP' }
    @{ re = 'APS PRIMA\s*(V\d+)?'; fab = ''; conf = 'certain'; types = @('Equipement metier')
       produit = { param($m) 'APS PRIMA' + $(if ($m.Groups[1].Success) { ' ' + $m.Groups[1].Value }) + ' — gestionnaire de mises à jour' } }
    @{ re = 'O=Siemens.*OU=BT Division|\bdesigo\b|PXM30'; fab = 'Siemens'; conf = 'probable'; types = @('Automate GTC', 'Interface de gestion'); produit = 'Siemens Desigo — gestion technique du bâtiment' }
    @{ re = 'HPE?-iLO-Server|CN=ILO\w+|integrated lights-out'; fab = 'HPE'; conf = 'probable'; types = @('Interface de gestion'); produit = 'HPE iLO — carte de gestion d''un serveur' }
    @{ re = '^\s*(HP\s+(?:Color\s+)?LaserJet[^|]*?)\s+\d{1,3}(?:\.\d{1,3}){3}\s*(?:\||$)'; fab = 'HP'; conf = 'certain'; types = @('Imprimante')
       produit = { param($m) $m.Groups[1].Value.Trim() } }
    @{ re = 'Web Image Monitor'; fab = 'Ricoh'; conf = 'probable'; types = @('Imprimante'); produit = 'Ricoh — imprimante ou copieur (modèle non lu)' }
    # (lot 106) le certificat d'une borne Aerohive le dit aussi (« CN=HiveAP, O=Aerohive ») ; 7 postes Windows gardent celui
    # d'une ancienne borne à leur adresse : la garde de type les écarte
    @{ re = '\bHiawatha\b|O=Aerohive|CN=HiveAP\b'; fab = 'Aerohive / Extreme'; conf = 'probable'; types = @('Borne Wi-Fi', 'Equipement reseau'); produit = 'Borne Wi-Fi Aerohive / Extreme Networks' }
    @{ re = '\beHTTP v'; fab = 'HPE / Aruba'; conf = 'probable'; types = @('Equipement reseau'); produit = 'Switch HPE OfficeConnect / Aruba' }
    # (lot 106) ce que le parc montrait sans que Phare le nomme (inventaire du 19/11 après le lot 105)
    # Aruba Instant On 1830/1930 : interface « /cs<8 chiffres hexa>/hpe/config/… » (les autres, lus en SNMP, le confirment) ;
    # sans « /hpe/ », la même plate-forme chez Cisco (gamme Small Business : 10.10.6.232, 14.232, 16.232, « switch cisco » au DTA)
    @{ re = '/cs[0-9a-f]{8}/hpe/config/|ARUBA - Login Form'; fab = 'HPE / Aruba'; conf = 'probable'; types = @('Equipement reseau'); produit = 'Switch Aruba Instant On (modèle non lu)' }
    @{ re = '/cs[0-9a-f]{8}/?$'; fab = 'Cisco'; conf = 'probable'; types = @('Equipement reseau'); produit = 'Switch Cisco Small Business (modèle non lu)' }
    # certificat d'origine de DSM : « CN=synology.com, O=Synology Inc. »
    @{ re = 'O=Synology Inc'; fab = 'Synology'; conf = 'probable'; types = @('NAS / stockage'); produit = 'Synology — NAS (DiskStation Manager)' }
    # VMware : la page d'accueil du vCenter (« ID_VC_Welcome »), le certificat d'origine d'un ESXi, celui que le vCenter
    # délivre aux hôtes qu'il gère (VMCA)
    @{ re = 'ID_VC_Welcome'; fab = 'VMware (Broadcom)'; conf = 'certain'; types = @('Hyperviseur', 'Serveur Linux'); produit = 'VMware vCenter Server — console des hyperviseurs' }
    @{ re = 'OU=VMware ESX Server Default Certificate'; fab = 'VMware (Broadcom)'; conf = 'probable'; types = @('Hyperviseur'); produit = 'VMware ESXi — hyperviseur' }
    @{ re = 'E=vmca@vmware\.com'; fab = 'VMware (Broadcom)'; conf = 'probable'; types = @('Hyperviseur'); produit = 'VMware ESXi — hyperviseur (certificat délivré par le vCenter)' }
    @{ re = 'OU=Phone Certificate,\s*O=Mitel'; fab = 'Mitel'; conf = 'probable'; types = @('Telephone IP'); produit = 'Téléphone IP Mitel' }
    @{ re = 'support@yealink\.com'; fab = 'Yealink'; conf = 'probable'; types = @('Telephone IP'); produit = 'Téléphone IP Yealink' }
    # Gekkota est le système des lecteurs Innes (DMB400 au DTA)
    @{ re = '^Gekkota\b|/\.playout/'; fab = 'Innes'; conf = 'probable'; types = @('Affichage dynamique', 'Televiseur'); produit = 'Innes — lecteur d''affichage dynamique (Gekkota OS)' }
    # nom d'origine d'une imprimante Brother : BRN (filaire) / BRW (Wi-Fi) + son adresse MAC
    @{ re = 'CN=BR[NW][0-9A-F]{12}\b'; fab = 'Brother'; conf = 'probable'; types = @('Imprimante'); produit = 'Brother — imprimante (modèle non lu)' }
    # « KS_HTTP » : serveur web de l'interface « Remote UI » des Canon (indice fort, pas exclusif : probable)
    @{ re = '^KS_HTTP/'; fab = 'Canon'; conf = 'probable'; types = @('Imprimante'); produit = 'Canon — imprimante (modèle non lu)' }
)
# (lot 106) Les bannières qui nomment l'appareil. confirmeMac : la carte réseau du fabricant attendu rend l'identité « certaine ».
$script:SIGNATURES_BANNIERES = @(
    # « SSH-2.0-cryptlib » est la carte réseau d'un onduleur APC (10.10.91.250, Prat-Maria)
    @{ re = 'SSH-2\.0-cryptlib'; fab = 'APC (Schneider Electric)'; conf = 'probable'; confirmeMac = 'APC|Schneider|American Power'; types = @('Onduleur')
       produit = 'APC — carte réseau d''onduleur (Network Management Card)'; pourquoi = 'le serveur SSH des cartes d''onduleur APC' }
    # « 220 XT100G2 FTP server (GNU inetutils 1.4.1) » : les deux centrales Televic du parc (10.10.16.252 Penalle, 10.10.23.50
    # Missilien, « Deuxième centrale televic » au DTA), carte réseau Televic N.V.
    @{ re = '\bXT100G2 FTP server'; fab = 'Televic'; conf = 'probable'; confirmeMac = 'Televic'; types = @('Appel malade')
       produit = 'Televic — centrale d''appel malade (XT100G2)'; pourquoi = 'le nom que se donne la centrale' }
)

# Le système que laisse deviner l'en-tête d'un serveur web : « (Debian) … lenny »
# est un Debian 5, abandonné depuis 2012. Rend '' quand l'en-tête ne le dit pas.
function Get-SystemeParServeurWeb {
    param([string]$Serveur)
    if (-not $Serveur) { return '' }
    $debian = @{ lenny = '5, fin de support 2012'; squeeze = '6, fin de support 2016'; wheezy = '7, fin de support 2018'
                 jessie = '8, fin de support 2020'; stretch = '9, fin de support 2022'; buster = '10, fin de support 2024' }
    if ($Serveur -match '(?i)\((Debian|Ubuntu)\)') {
        foreach ($nom in $debian.Keys) { if ($Serveur -match "(?i)\b$nom") { return "Debian $($debian[$nom])" } }
    }
    if ($Serveur -match '(?i)IIS/8\.5') { return 'Windows Server 2012 R2 (IIS 8.5)' }
    if ($Serveur -match '(?i)IIS/8\.0') { return 'Windows Server 2012 (IIS 8.0)' }
    if ($Serveur -match '(?i)IIS/7\.5') { return 'Windows Server 2008 R2 (IIS 7.5)' }
    if ($Serveur -match '(?i)IIS/7\.0') { return 'Windows Server 2008 (IIS 7.0)' }
    return ''
}

function Get-IdentiteEquipement {
    param($Rec)
    Set-StrictMode -Off
    if ($null -eq $Rec) { return $null }
    $court = { param($s, $n = 90) $s = ([string]$s) -replace '\s+', ' '; $s = $s.Trim(); if ($s.Length -gt $n) { $s.Substring(0, $n - 1) + '…' } else { $s } }
    $preuves = [System.Collections.Generic.List[string]]::new()
    # Ce que la carte réseau dit, d'après la MAC ACTUELLE et le registre IEEE — pas le champ « fabricant » stocké :
    # celui-ci vient du contrôleur et reste celui d'une ancienne carte quand l'adresse change de main (10.10.15.97 :
    # « HP Inc » sur une borne Ubiquiti), ou s'écrit autrement (« Extreme Networks Headquarters »)
    $fabMac = ''
    if ([string]$Rec.mac) { try { $fabMac = [string](Get-FabricantMac ([string]$Rec.mac)) } catch {} }
    $produit = ''; $fab = $fabMac; $conf = ''

    # 1. l'équipement se décrit lui-même
    $imp = $Rec.imprimante
    if (-not $produit -and $imp -and [string]$imp.modele) {
        $produit = (& $court $imp.modele 80); $conf = 'certain'
        $preuves.Add('SNMP : modèle lu sur l''imprimante')
    }
    $uni = $Rec.unifi
    if (-not $produit -and $uni -and [string]$uni.modele) {
        $produit = 'Ubiquiti UniFi ' + (& $court $uni.modele 40); $conf = 'certain'; $fab = 'Ubiquiti'
        $preuves.Add('Contrôleur UniFi : modèle ' + (& $court $uni.modele 40) + $(if ($uni.version) { ', micrologiciel ' + (& $court $uni.version 30) }))
    }
    $ub = $Rec.ubnt
    if (-not $produit -and $ub -and [string]$ub.modele) {
        $produit = 'Ubiquiti ' + (& $court $ub.modele 40); $conf = 'certain'; $fab = 'Ubiquiti'
        $preuves.Add('Découverte Ubiquiti : modèle ' + (& $court $ub.modele 40) + $(if ($ub.firmware) { ', micrologiciel ' + (& $court $ub.firmware 30) }))
    }
    if (-not $produit) {
        $sd = Get-SysDescr $Rec.snmp
        if ($sd) {
            $l1 = (([string]$sd) -split "[\r\n]+" | Where-Object { $_.Trim() } | Select-Object -First 1)
            # « HP J9773A 2530-24G-PoEP Switch, revision YA.16.11.0004, ROM … » : le produit est avant la première virgule,
            # le reste (révision, ROM, noyau Linux) n'est pas ce que c'est — sauf si la virgule tombe trop tôt pour dire quoi que ce soit
            $avantVirgule = ([string]$l1 -split ',')[0].Trim()
            if ($avantVirgule.Length -ge 6) { $l1 = $avantVirgule }
            # une description qui n'est qu'une PLATE-FORME ne dit pas ce que c'est : « Hardware: Intel64 Family 6 Model 85 …
            # Software: Windows Version… » (un serveur Windows : son système se lit déjà ailleurs), « Linux SRV-NAS2 3.10.108
            # #42962 SMP … armv7l » (un noyau). Et le firmware n'est pas le produit : « … Switch Software Version 5.20.99 »,
            # « APC Web/SNMP Management Card (MB:v4.2.9 PF:v1.1.0 … »
            if ([string]$l1 -match '(?i)^(Hardware:\s|Linux\s+\S+\s+\d+\.\d+|Windows\s)') { $l1 = '' }
            $l1 = ([string]$l1 -replace '(?i)\s+Software Version\b.*$', '' -replace '(?i)\s*\((?:MB|PF|PN|AF1|AOS)\s*:.*$', '').Trim()
            if ($l1) { $produit = (& $court $l1 90); $conf = 'certain'; $preuves.Add('SNMP : description donnée par l''équipement') }
        }
    }
    $met = $Rec.metriques
    if (-not $produit -and $met -and $met.disponible -and ([string]$met.modele -or [string]$met.fabricant)) {
        $produit = ((& $court $met.fabricant 40) + ' ' + (& $court $met.modele 50)).Trim(); $conf = 'certain'
        $preuves.Add('Agent de supervision : matériel déclaré par la machine')
    }

    # 2. la signature de sa page web ou de son certificat : titre d'abord, puis
    # l'autorité du certificat, son sujet, l'en-tête serveur, la redirection
    $web = $Rec.web
    $serveurWeb = ''
    if ($web) {
        $serveurWeb = [string]$web.serveur
        if (-not $produit) {
            $champs = @(@('titre', 'Titre de la page'), @('certEmetteur', 'Autorité du certificat'), @('certSujet', 'Sujet du certificat'),
                @('serveur', 'En-tête serveur'), @('redirige', 'Redirection'), @('page', 'Page lue'))
            :sig foreach ($sig in $script:SIGNATURES_IDENTITE) {
                # une page ne peut pas contredire un type déjà établi (SMB, annuaire, SNMP) : 7 postes
                # Windows du parc gardaient la page d'une ancienne borne Aerohive qui avait leur adresse
                $typeRec = [string]$Rec.type
                if ($typeRec -and $typeRec -notin $script:TYPES_NEUTRES_IDENTITE -and $typeRec -notin @($sig.types)) { continue }
                foreach ($ch in $champs) {
                    # les certificats lus portent des espaces INSÉCABLES (« Dahua·Device·NVR·CA », 0xA0) :
                    # on compare sur des espaces ordinaires, sinon « Dahua Device NVR » ne s'y retrouve pas
                    $v = ([string]$web.($ch[0])) -replace '[ \s]+', ' '
                    if (-not $v) { continue }
                    $m = [regex]::Match($v, $sig.re, 'IgnoreCase')
                    if (-not $m.Success) { continue }
                    $produit = if ($sig.produit -is [scriptblock]) { [string](& $sig.produit $m) } else { [string]$sig.produit }
                    $conf = [string]$sig.conf; $fab = [string]$sig.fab
                    $preuves.Add($ch[1] + ' : « ' + (& $court $v 90) + ' »' + $(if ($ch[0] -eq 'titre' -and $web.page) { ' (page ' + (& $court $web.page 60) + ', derrière une redirection)' }))
                    break sig
                }
            }
        }
    }
    # 3. (lot 104) la bannière d'un service d'administration (SSH, FTP, Telnet) ; (lot 106) en table
    $texteBan = Get-TexteBannieres $Rec.bannieres
    $banCitee = $false
    if (-not $produit -and $texteBan) {
        $typeRecB = [string]$Rec.type
        foreach ($sig in $script:SIGNATURES_BANNIERES) {
            if ($typeRecB -and $typeRecB -notin $script:TYPES_NEUTRES_IDENTITE -and $typeRecB -notin @($sig.types)) { continue }
            if ($texteBan -notmatch "(?i)$($sig.re)") { continue }
            $produit = [string]$sig.produit; $fab = [string]$sig.fab
            $conf = if ($sig.confirmeMac -and $fabMac -match "(?i)$($sig.confirmeMac)") { 'certain' } else { [string]$sig.conf }
            $preuves.Add('Bannière : « ' + (& $court $texteBan 90) + ' », ' + [string]$sig.pourquoi)
            $banCitee = $true
            break
        }
    }
    # 4. (lot 106) une adresse MAC RÉSERVÉE : 00:00:5e:00:01:XX est l'adresse virtuelle du groupe XX de VRRP (RFC 5798),
    # 00:00:0c:07:ac:XX celle d'un groupe HSRP (Cisco). L'adresse IP n'est alors pas un appareil mais un rôle que se passent
    # des routeurs redondants (10.10.1.150 au Siège, devant .152 et .153) ; le registre IEEE n'y lirait que « ICANN, IANA ».
    $macVirtuelle = $false
    if (-not $produit -and [string]$Rec.mac) {
        $typeRecV = [string]$Rec.type
        $macN = ([string]$Rec.mac).ToLowerInvariant() -replace '-', ':'
        if (-not $typeRecV -or $typeRecV -in @($script:TYPES_NEUTRES_IDENTITE + 'Routeur' + 'Pare-feu')) {
            if ($macN -match '^00:00:5e:00:01:([0-9a-f]{2})$') {
                $g = [Convert]::ToInt32($Matches[1], 16)
                $produit = "Adresse virtuelle VRRP (groupe $g) — partagée par des routeurs redondants"; $conf = 'certain'; $fab = ''
                $preuves.Add("Adresse MAC $macN : réservée au protocole VRRP (RFC 5798), groupe $g — elle passe d'un routeur à l'autre en cas de panne")
                $macVirtuelle = $true
            }
            elseif ($macN -match '^00:00:0c:07:ac:([0-9a-f]{2})$') {
                $g = [Convert]::ToInt32($Matches[1], 16)
                $produit = "Adresse virtuelle HSRP (groupe $g) — partagée par des routeurs Cisco redondants"; $conf = 'certain'; $fab = 'Cisco'
                $preuves.Add("Adresse MAC $macN : réservée au protocole HSRP de Cisco, groupe $g — elle passe d'un routeur à l'autre en cas de panne")
                $macVirtuelle = $true
            }
        }
    }
    # le système que laisse deviner une bannière : « OpenSSH_6.7p1 Raspbian-5+deb8u2 », « dropbear_0.48 »
    $sysBan = Get-SystemeParBannieres $texteBan
    if ($produit -and $sysBan -and $texteBan -and -not $banCitee) { $preuves.Add('Bannières : « ' + (& $court $texteBan 90) + ' »') }
    if (-not $produit) { return $null }
    # la carte réseau, quand elle confirme le fabricant (ou le complète) — pas une adresse virtuelle, qui n'est la carte de personne
    if ($fabMac -and -not $macVirtuelle) { $preuves.Add('Carte réseau : ' + (& $court $fabMac 60)) }
    $id = [ordered]@{ produit = $produit; confiance = $conf; preuves = @($preuves.ToArray()) }
    if ($fab) { $id.fabricant = $fab }
    $sys = Get-SystemeParServeurWeb $serveurWeb
    if (-not $sys) { $sys = $sysBan }
    if ($sys) { $id.systeme = $sys }
    return $id
}

# (lot 104) Le système que laisse deviner une bannière SSH / FTP. Rend '' quand elle ne le dit pas.
function Get-SystemeParBannieres {
    param([string]$Texte)
    if (-not $Texte) { return '' }
    $finDebian = @{ '7' = '2018'; '8' = '2020'; '9' = '2022'; '10' = '2024' }
    if ($Texte -match '(?i)Raspbian-\S*\+deb(\d+)') { $v = $Matches[1]; return "Raspbian (Debian $v)" + $(if ($finDebian.ContainsKey($v)) { ", fin de support $($finDebian[$v])" }) }
    if ($Texte -match '(?i)Debian-\S*\+deb(\d+)') { $v = $Matches[1]; if ($finDebian.ContainsKey($v)) { return "Debian $v, fin de support $($finDebian[$v])" } }
    if ($Texte -match '(?i)dropbear_0\.(\d+)') { return "Linux embarqué (dropbear 0.$($Matches[1]), années 2000)" }
    if ($Texte -match '(?i)GNU inetutils 1\.') { return 'Linux embarqué (FTP GNU inetutils 1.x, années 2000)' }
    return ''
}

# ------------------------------------------------ équipements suspects (lot 104, 19/11)
#
# Demande : « si ça te paraît suspect quand tu scannes des équipements bizarres, n'hésite pas à le remonter avec une
# alerte, pas forcément une pop-up à la télé sauf si tu penses que c'est vraiment un danger ». Trois motifs, mesurés sur
# le parc avant d'être retenus (une règle naïve en aurait ouvert des dizaines) :
#  1. un appareil NON IDENTIFIÉ dans un sous-réseau de serveurs (le LAN Serveurs) : critique — la télé l'annonce. Aucun
#     aujourd'hui ;
#  2. une adresse MAC « administrée localement » (tirée au hasard) sur une prise FILAIRE où l'appareil est SEUL : une
#     machine virtuelle, ou une adresse usurpée. Les réseaux Wi-Fi sont écartés (un téléphone derrière une borne Aerohive
#     apparaît sur la prise de la borne : 40 cas ainsi, tous normaux) ; aujourd'hui 10.10.23.146 et .147 (Missilien) ;
#  3. FTP ou Telnet ouvert (mots de passe en clair) sur un système ABANDONNÉ, reconnu à son en-tête web ou à sa bannière
#     (Debian 5 à 9, PHP 5, OpenSSL 0.9/1.0, Boa 0.94, dropbear 0.x, FTP inetutils 1.x) : 10.10.22.246, 10.10.2.246
#     (annuaires e-diatonis), 10.10.23.46 et .47 (récepteurs STT Condigi). Les imprimantes HP et les switchs, qui
#     ouvrent aussi FTP ou Telnet, ont des logiciels maintenus : la règle ne les touche pas.
# Seulement pour un appareil présent (en ligne) : un absent ne menace rien.
$script:LOGICIELS_ABANDONNES = @(
    @{ re = '\blenny|\+deb5'; nom = 'Debian 5 (fin 2012)' }   # « lenny16 » : pas de frontière après
    @{ re = '\bsqueeze|\+deb6'; nom = 'Debian 6 (fin 2016)' }
    @{ re = '\bwheezy|\+deb7'; nom = 'Debian 7 (fin 2018)' }
    @{ re = '\bjessie|\+deb8'; nom = 'Debian 8 (fin 2020)' }
    @{ re = '\bstretch|\+deb9'; nom = 'Debian 9 (fin 2022)' }
    @{ re = 'PHP/5\.'; nom = 'PHP 5 (fin 2018)' }
    @{ re = 'OpenSSL/0\.9|OpenSSL/1\.0\.'; nom = 'OpenSSL 0.9/1.0 (fin 2019)' }
    @{ re = 'Boa/0\.9'; nom = 'serveur web Boa 0.94 (2005)' }
    @{ re = 'dropbear_0\.'; nom = 'SSH dropbear 0.x (années 2000)' }
    @{ re = 'GNU inetutils 1\.'; nom = 'FTP GNU inetutils 1.x (années 2000)' }
)
function Get-LogicielsAbandonnes {
    param($Rec)
    Set-StrictMode -Off
    $txt = (Get-TexteBannieres $Rec.bannieres)
    if ($Rec.web) { $txt += ' | ' + [string]$Rec.web.serveur }
    $vus = [System.Collections.Generic.List[string]]::new()
    foreach ($l in $script:LOGICIELS_ABANDONNES) { if ($txt -match $l.re -and -not $vus.Contains($l.nom)) { $vus.Add($l.nom) } }
    return @($vus.ToArray())
}
# (lot 164) L'agent NSClient++ d'une machine, s'il est de la branche 0.5 (2016-2018, abandonnée) : @{ num; an } ou $null.
# La version vient de la dernière lecture réussie de l'agent (agentVersion), sinon de ses métriques. La 0.5.2.35, dernière
# de la branche, est visée par CVE-2025-34079 (exécution de code en SYSTEM pour qui connaît le mot de passe, interface web
# + ExternalScripts) et CVE-2025-34078 (élévation de privilèges locale) ; le parc est en 0.26.
# (lot 165, « si demain la 0.6 est dépréciée et qu'il y a une 0.7, l'alerte remontera ? » ; lot 166, « pas d'alertes fausses :
# une nouvelle version sans risque de sécu, c'est une info, avec comment faire la mise à jour ») Deux motifs d'ALERTE, rien
# d'autre :
#   cve      : branche 0.5 ou plus ancienne (failles publiées) ;
#   securite : une version plus récente que la sienne est une version de sécurité — ses notes citent un CVE ou une faille
#              (liste des versions de NSClient++ lue chaque jour sur GitHub : $script:NscpVersions = @(@{ v; le; secu; cves })).
# Une simple nouvelle version est une INFORMATION (Get-MajNsclient : la page Sécurité, le journal), jamais une alerte.
# (-Ref et -Grace ne servent plus : gardés pour les appels existants.)
function Get-AgentNsclientAncien {
    param($Rec, $Versions, [string]$Ref, [datetime]$Maintenant = (Get-Date), [int]$Grace = 60)
    Set-StrictMode -Off
    # (lues ici, pas en valeur par défaut : sous StrictMode, une variable pas encore posée y lèverait une erreur)
    if (-not $PSBoundParameters.ContainsKey('Versions')) { $Versions = $script:NscpVersions }
    if (-not $PSBoundParameters.ContainsKey('Ref')) { $Ref = [string]$script:NscpRef }
    if ($null -eq $Rec) { return $null }
    $v = if ($Rec.agentVersion) { [string]$Rec.agentVersion } elseif ($Rec.metriques -and [string]$Rec.metriques.source -eq 'agent' -and $Rec.metriques.version) { [string]$Rec.metriques.version } else { '' }
    $m = [regex]::Match($v, '\b(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?\b')
    if (-not $m.Success) { return $null }
    $va = [version]$m.Value
    $an = [regex]::Match($v, '\b(19|20)\d\d(?=-\d\d-\d\d)')
    $base = @{ num = $m.Value; an = $(if ($an.Success) { $an.Value } else { '' }); branche = $va.Minor; motif = ''; suivante = ''; depuis = $null; derniere = ''; cves = @() }
    $liste = @(ConvertTo-ListeNscp $Versions)
    # (la cible d'une mise à jour : la dernière version publiée quand la liste est connue)
    if ($liste.Count) { $base.derniere = [string](@($liste | Sort-Object ver -Descending)[0].v) }
    if ($va.Major -eq 0 -and $va.Minor -lt 6) { $base.motif = 'cve'; return $base }
    # (lot 166, « pas d'alertes fausses : 50 alertes parce qu'on est en 0.26 alors qu'il n'y a pas de risque, ça pollue ») une
    # alerte SEULEMENT si une version plus récente que la sienne est une version de sécurité (ses notes citent un CVE ou une
    # faille) ; une simple nouvelle version n'est qu'une information, dans Sécurité (Get-MajNsclient)
    $secu = @($liste | Where-Object { $_.secu -and $_.ver -gt $va } | Sort-Object ver | Select-Object -First 1)
    if ($secu.Count) {
        $base.motif = 'securite'; $base.suivante = $secu[0].v; $base.depuis = $secu[0].le; $base.cves = @($secu[0].cves)
        return $base
    }
    return $null
}

# (lot 166) la liste des versions publiées, lue : [pscustomobject]@{ v; ver; le; secu; cves }
function ConvertTo-ListeNscp {
    param($Versions)
    Set-StrictMode -Off
    return @(foreach ($e in @($Versions)) {
            if (-not $e) { continue }
            $mv = [regex]::Match([string]$e.v, '\d+\.\d+\.\d+(\.\d+)?'); if (-not $mv.Success) { continue }
            $le = $null; try { $le = [datetime]::Parse([string]$e.le, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind) } catch {}
            [pscustomobject]@{ v = $mv.Value; ver = [version]$mv.Value; le = $le; secu = [bool]$e.secu; cves = @($e.cves | Where-Object { $_ }); notesSecu = [bool]$e.notesSecu }
        })
}

# (lot 166) L'INFORMATION « une nouvelle version est disponible » : la dernière version publiée, sa date, et les agents du parc
# plus anciens SANS risque connu (ceux à risque ont leur alerte), par version. $null sans liste ou si tout est à jour.
function Get-MajNsclient {
    param($Hotes, $Versions)
    Set-StrictMode -Off
    if (-not $PSBoundParameters.ContainsKey('Versions')) { $Versions = $script:NscpVersions }
    $liste = @(ConvertTo-ListeNscp $Versions)
    if (-not $liste.Count) { return $null }
    $der = @($liste | Sort-Object ver -Descending)[0]
    $parV = [ordered]@{}
    # (30/11, « quand on passe la souris sur 7 agents, de quel agent il s'agit ? ») lesquels : nom, adresse, site, version
    $qui = [System.Collections.Generic.List[object]]::new()
    foreach ($r in @($Hotes.Values)) {
        if (-not $r -or $r.local) { continue }
        $v = if ($r.agentVersion) { [string]$r.agentVersion } elseif ($r.metriques -and [string]$r.metriques.source -eq 'agent' -and $r.metriques.version) { [string]$r.metriques.version } else { '' }
        $m = [regex]::Match($v, '\b\d+\.\d+\.\d+(\.\d+)?\b'); if (-not $m.Success) { continue }
        if ([version]$m.Value -ge $der.ver) { continue }
        if (Get-AgentNsclientAncien $r -Versions $Versions) { continue }   # à risque : il a son alerte
        $parV[$m.Value] = 1 + [int]$parV[$m.Value]
        $qui.Add([ordered]@{ ip = [string]$r.ip; nom = [string]$r.nom; site = [string]$r.site; v = $m.Value })
    }
    $n = 0; foreach ($k in $parV.Keys) { $n += [int]$parV[$k] }
    if (-not $n) { return $null }
    return [ordered]@{ derniere = $der.v; le = $(if ($der.le) { $der.le.ToString('o') } else { '' }); n = $n; notesSecu = [bool]$der.notesSecu
        versions = @($parV.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { [ordered]@{ v = [string]$_.Key; n = [int]$_.Value } })
        machines = @($qui | Sort-Object { if ($_.nom) { $_.nom } else { $_.ip } }) }
}

function Get-AlertesSuspect {
    # (lot 164) -AgentRef : la version d'agent la plus répandue du parc (« comme les autres serveurs »)
    param($Rec, [string[]]$Zones = @(), [datetime]$Maintenant = (Get-Date), [string]$AgentRef = '')
    Set-StrictMode -Off
    $out = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Rec -or $Rec.local -or [string]$Rec.etat -ne 'ok') { return }
    $ip = [string]$Rec.ip
    $nom = if ($Rec.nom) { [string]$Rec.nom } else { $ip }
    $type = [string]$Rec.type
    $nowIso = $Maintenant.ToString('o')
    $roles = @(); if ($Rec.roles) { $roles = @($Rec.roles) }
    $mk = { param($t, $g, $raison) [ordered]@{ id = "$ip|$t"; cible = $ip; cibleNom = $nom; cibleSite = [string]$Rec.site; cibleType = $type; cibleRoles = $roles; gravite = $g; type = $t; raison = $raison; depuis = $nowIso; valeur = $null } }
    $enZone = [bool](@($Zones | Where-Object { $_ -and (Test-IpDansCidr -Ip $ip -Cidr $_) }).Count)
    # (lot 105) un appareil décrit par un document (schéma réseau, document d'adressage DTA 0008) est connu, pas suspect
    $documente = [bool]($Rec.nomDocumente -or $Rec.nomAdressage)
    $nonIdentifie = ($type -like 'Hote*') -and -not $Rec.typeManuel -and -not $Rec.identite -and -not $documente
    # 1. un inconnu dans le LAN des serveurs
    if ($enZone -and $nonIdentifie) {
        $quand = ''; try { $quand = ' (apparu le ' + ([datetime]$Rec.premierVu).ToString('dd/MM à HH:mm') + ')' } catch {}
        $out.Add((& $mk 'suspect-serveurs' 'critique' ("Appareil non identifié dans le sous-réseau des serveurs" + $(if ($Rec.site) { " « $($Rec.site) »" }) + $quand + " : ni nom, ni type reconnu — à vérifier, ou à classer s'il est légitime")))
    }
    # 2. une adresse MAC tirée au hasard sur une prise filaire où l'appareil est seul
    $mac = [string]$Rec.mac
    $br = $Rec.branchement
    $macLocale = $false; try { $macLocale = $mac.Length -ge 2 -and [bool]([Convert]::ToInt32($mac.Substring(0, 2), 16) -band 2) } catch {}
    # (lot 105) sauf un appareil documenté ou classé à la main : l'anti-fugues Live Step de Missilien (10.10.23.146 et .147)
    # tire ses MAC au hasard, et le document d'adressage dit ce qu'il est
    if ($macLocale -and $br -and -not $Rec.wifi -and [string]$Rec.reseau -ne 'Wi-Fi' -and [int]$br.partage -le 1 -and -not $br.cache -and -not $enZone -and $type -notin @('Hyperviseur', 'Serveur Windows', 'Serveur Linux') -and -not $documente -and -not $Rec.typeManuel) {
        $out.Add((& $mk 'suspect-mac' 'alerte' ("Adresse MAC tirée au hasard ($mac) sur une prise filaire où l'appareil est seul ($($br.switch), port $($br.port)) : une machine virtuelle, ou une adresse usurpée — à vérifier")))
    }
    # 3. un service en clair (FTP, Telnet) sur un système abandonné
    $clairs = @(@($Rec.services | Where-Object { $_ -and [int]$_.port -in @(21, 23) }) | ForEach-Object { if ([int]$_.port -eq 21) { 'FTP' } else { 'Telnet' } })
    if ($clairs.Count) {
        $vieux = @(Get-LogicielsAbandonnes $Rec)
        if ($vieux.Count) {
            $out.Add((& $mk 'suspect-clair' 'alerte' (($clairs -join ' et ') + " ouvert" + $(if ($clairs.Count -gt 1) { 's' }) + " (mots de passe en clair) sur un système abandonné : " + ($vieux -join ', ') + " — à isoler, mettre à jour ou fermer")))
        }
    }
    # 4. (lot 164, « remonter les serveurs encore avec de vieilles versions de NSClient++ ») un agent de la branche 0.5
    $ag = Get-AgentNsclientAncien $Rec -Ref $AgentRef -Maintenant $Maintenant
    # (lot 165) ce que la page lit pour son filtre « agent à mettre à jour » (posé ici, à chaque tour ; retiré quand l'agent est à jour)
    if ($Rec -is [System.Collections.IDictionary]) { if ($ag) { $Rec['agentObsolete'] = [ordered]@{ num = $ag.num; motif = $ag.motif } } elseif ($Rec.Contains('agentObsolete')) { $Rec.Remove('agentObsolete') } }
    if ($ag) {
        $derniere = if ($ag.derniere) { $ag.derniere } else { $AgentRef }
        $quoiA = switch ($ag.motif) {
            'cve' { if ($ag.branche -eq 5) { "branche 0.5 abandonnée, visée par CVE-2025-34079 (exécution de code en SYSTEM pour qui connaît le mot de passe de l'agent) et CVE-2025-34078 (élévation de privilèges)" }
                    else { "version abandonnée depuis des années, plus ancienne encore que la branche 0.5 (elle-même visée par CVE-2025-34079 et CVE-2025-34078)" } }
            default { "une mise à jour de sécurité est sortie — la $($ag.suivante)$(if ($ag.depuis) { ", le $(([datetime]$ag.depuis).ToString('dd/MM/yyyy'))" })$(if (@($ag.cves).Count) { " (" + (@($ag.cves) -join ', ') + ")" })$(if ($ag.derniere -and $ag.derniere -ne $ag.suivante) { ", la dernière est la $($ag.derniere)" })" }
        }
        $conseilA = if ($ag.motif -eq 'cve') { " En attendant, couper son interface web et ExternalScripts." } else { '' }
        # (lot 166, « faudrait que Phare dise comment faire pour mettre à jour NSClient++ ») la marche à suivre, celle du kit de
        # la FMT (Installer-NSClient.ps1, déployé par le script de démarrage d'une GPO depuis NETLOGON\nscp le 16/11)
        $vise = if ($derniere) { $derniere } else { '' }
        $msiA = if ($vise) { "NSCP-$vise-x64.msi" } else { 'la MSI x64 de la dernière version' }
        $out.Add((& $mk 'suspect-agent-ancien' 'alerte' ("Agent NSClient++ $($ag.num)$(if ($ag.an) { " ($($ag.an))" }) : $quoiA" +
                    " → corriger : mettre l'agent en $(if ($vise) { $vise } else { 'dernière version' })$(if ($AgentRef -and $AgentRef -eq $vise) { ', comme les autres serveurs du parc' }). 1) Le kit : Installer-NSClient.ps1 (version visée : `$version = '$(if ($vise) { $vise } else { 'x.y.z' })' en tête du script) et $msiA (github.com/mickem/nscp/releases), dans le même dossier." +
                    " 2) Les poser $(if ($script:Profil -and $script:Profil.noms.kitAgent) { "dans $($script:Profil.noms.kitAgent)" } else { "dans le partage d'où la GPO lance le script" }) : le script de démarrage de la GPO met l'agent à jour au prochain redémarrage du serveur." +
                    " 3) Sans attendre un redémarrage : lancer Installer-NSClient.ps1 en administrateur sur le serveur (powershell.exe -ExecutionPolicy Bypass -File …, le script n'étant pas signé). Il garde le mot de passe de l'agent, n'autorise que Phare, ne pose ni console web ni NRPE ; journal : C:\Windows\Temp\nscp-phare.log. Phare relit l'agent dans les minutes qui suivent.$conseilA")))
    }
    # 5. (lots 164-165) une communauté SNMP par défaut acceptée faisait une alerte par appareil. (lot 167, 27/11, sa décision
    #    après 23 alertes d'un coup au premier sondage : « aucune alerte, tout dans Sécurité ») Plus d'alerte : la sonde
    #    quotidienne (TravailSnmpDefaut) garde $Rec.snmpDefaut, et Sécurité › Hygiène et exposition en donne la liste et la
    #    marche à suivre (Get-ExpositionSecu, securite.js). Les alertes « suspect-snmp-defaut » ouvertes se ferment seules.
    return $out.ToArray()   # déroulé : rien quand il n'y a rien
}

# ------------------------------------------------- fenêtres de maintenance
#
# Une mise en silence couvre une intervention ponctuelle. Les redémarrages du
# dimanche, la sauvegarde de nuit qui sature un lien, la coupure électrique
# programmée tous les premiers samedis : ce sont des événements RÉCURRENTS,
# qu'on ne veut ni voir sonner chaque semaine, ni oublier de remettre sous
# surveillance. Une fenêtre vise des adresses, des sous-réseaux (CIDR), des
# sites (« site:Ty Masse ») ou tout (« * »), certains jours, entre deux heures —
# éventuellement à cheval sur minuit.

function Test-IpDansCidr {
    param([string]$Ip, [string]$Cidr)
    try {
        $p = $Cidr -split '/'
        $bits = if ($p.Count -gt 1) { [int]$p[1] } else { 32 }
        $a = [System.Net.IPAddress]::Parse($Ip).GetAddressBytes(); $b = [System.Net.IPAddress]::Parse($p[0]).GetAddressBytes()
        if ($a.Length -ne 4 -or $b.Length -ne 4) { return $false }
        $va = ([uint32]$a[0] -shl 24) -bor ([uint32]$a[1] -shl 16) -bor ([uint32]$a[2] -shl 8) -bor [uint32]$a[3]
        $vb = ([uint32]$b[0] -shl 24) -bor ([uint32]$b[1] -shl 16) -bor ([uint32]$b[2] -shl 8) -bor [uint32]$b[3]
        $masque = if ($bits -le 0) { [uint32]0 } else { [uint32](([uint64]4294967295 -shl (32 - $bits)) -band [uint64]4294967295) }
        return (($va -band $masque) -eq ($vb -band $masque))
    } catch { return $false }
}

# Valide une fenêtre reçue de l'interface ; rend la fenêtre propre ou une erreur.
function ConvertTo-FenetreMaintenance {
    param($Brut)
    Set-StrictMode -Off
    $nom = ([string]$Brut.nom).Trim()
    if (-not $nom -or $nom.Length -gt 80) { return @{ erreur = 'Nom de fenêtre manquant ou trop long' } }
    $cibles = @(@($Brut.cibles) | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Select-Object -Unique)
    if (-not $cibles.Count) { return @{ erreur = 'Aucune cible (adresse, sous-réseau, site:Nom ou *)' } }
    foreach ($c in $cibles) {
        if ($c -eq '*' -or $c -match '^site:.{1,80}$' -or $c -match '^\d{1,3}(\.\d{1,3}){3}(/\d{1,2})?$') { continue }
        return @{ erreur = "Cible illisible : « $c »" }
    }
    $jours = @(@($Brut.jours) | ForEach-Object { [int]$_ } | Where-Object { $_ -ge 1 -and $_ -le 7 } | Sort-Object -Unique)
    if (-not $jours.Count) { return @{ erreur = 'Aucun jour choisi' } }
    foreach ($h in @($Brut.debut, $Brut.fin)) { if ([string]$h -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { return @{ erreur = "Heure illisible : « $h » (attendu HH:MM)" } } }
    if ([string]$Brut.debut -eq [string]$Brut.fin) { return @{ erreur = 'Le début et la fin sont identiques' } }
    return [ordered]@{
        id = $(if ($Brut.id) { [string]$Brut.id } else { [guid]::NewGuid().ToString('N').Substring(0, 12) })
        nom = $nom; cibles = $cibles; jours = $jours; debut = [string]$Brut.debut; fin = [string]$Brut.fin
        par = [string]$Brut.par; cree = (Get-Date).ToString('o')
    }
}

# La fenêtre de maintenance active pour cette machine, ou $null.
# Rend @{ nom; fin (datetime) }.
function Get-MaintenanceActive {
    param([Parameter(Mandatory)]$Enreg, [object[]]$Fenetres, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not $Fenetres) { return $null }
    $ip = [string]$Enreg.ip
    foreach ($f in $Fenetres) {
        $vise = $false
        foreach ($c in @($f.cibles)) {
            $c = [string]$c
            if ($c -eq '*') { $vise = $true }
            elseif ($c -like 'site:*') { $s = $c.Substring(5).Trim(); if ($s -and ([string]$Enreg.site -eq $s)) { $vise = $true } }
            elseif ($c.Contains('/')) { if (Test-IpDansCidr -Ip $ip -Cidr $c) { $vise = $true } }
            elseif ($c -eq $ip) { $vise = $true }
            if ($vise) { break }
        }
        if (-not $vise) { continue }
        $hd = [TimeSpan]::Parse([string]$f.debut); $hf = [TimeSpan]::Parse([string]$f.fin)
        # la fenêtre commencée hier soir peut encore courir ce matin
        foreach ($j in 0, -1) {
            $jour = $Maintenant.Date.AddDays($j)
            $iso = [int]$jour.DayOfWeek; if ($iso -eq 0) { $iso = 7 }
            if (@($f.jours) -notcontains $iso) { continue }
            $deb = $jour + $hd
            $fin = $jour + $hf
            if ($hf -le $hd) { $fin = $fin.AddDays(1) }
            if ($Maintenant -ge $deb -and $Maintenant -lt $fin) { return @{ nom = [string]$f.nom; fin = $fin; id = [string]$f.id } }
        }
    }
    return $null
}

# Heures de service d'une machine (05/11) : l'inverse d'une fenêtre de
# maintenance — la machine n'est attendue allumée que ces jours-là (1 = lundi
# … 7 = dimanche), de « début » à « fin » (une fin avant le début court
# jusqu'au lendemain). Sans horaires lisibles : toujours en service.
function Test-EnService {
    param($Horaires, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not $Horaires) { return $true }
    try { $hd = [TimeSpan]::Parse([string]$Horaires.debut); $hf = [TimeSpan]::Parse([string]$Horaires.fin) } catch { return $true }
    $jours = @(@($Horaires.jours) | ForEach-Object { [int]$_ })
    if (-not $jours.Count -or $hd -eq $hf) { return $true }
    foreach ($j in 0, -1) {
        $jour = $Maintenant.Date.AddDays($j)
        $iso = [int]$jour.DayOfWeek; if ($iso -eq 0) { $iso = 7 }
        if ($jours -notcontains $iso) { continue }
        $deb = $jour + $hd; $fin = $jour + $hf
        if ($hf -le $hd) { $fin = $fin.AddDays(1) }
        if ($Maintenant -ge $deb -and $Maintenant -lt $fin) { return $true }
    }
    return $false
}

# Valide des heures de service reçues de l'interface ; rend les horaires
# propres ou une erreur.
function ConvertTo-Horaires {
    param($Brut)
    Set-StrictMode -Off
    foreach ($h in @($Brut.debut, $Brut.fin)) { if ([string]$h -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { return @{ erreur = "Heure illisible : « $h » (attendu HH:MM)" } } }
    if ([string]$Brut.debut -eq [string]$Brut.fin) { return @{ erreur = 'Le début et la fin sont identiques' } }
    $jours = @(@($Brut.jours) | ForEach-Object { [int]$_ } | Where-Object { $_ -ge 1 -and $_ -le 7 } | Sort-Object -Unique)
    if (-not $jours.Count) { return @{ erreur = 'Aucun jour choisi' } }
    return [ordered]@{ debut = [string]$Brut.debut; fin = [string]$Brut.fin; jours = $jours }
}

# « 9 h 00 – 17 h 30, en semaine »
function Format-Horaires {
    param($Horaires)
    Set-StrictMode -Off
    $j = @(@($Horaires.jours) | ForEach-Object { [int]$_ } | Sort-Object)
    $noms = @($j | ForEach-Object { @('', 'lun', 'mar', 'mer', 'jeu', 'ven', 'sam', 'dim')[$_] }) -join ' '
    $jt = if (($j -join ',') -eq '1,2,3,4,5') { 'en semaine' } elseif ($j.Count -eq 7) { 'tous les jours' } else { $noms }
    $hm = { param($s) $p = ([string]$s) -split ':'; "$([int]$p[0]) h $($p[1])" }
    return "$(& $hm $Horaires.debut) – $(& $hm $Horaires.fin), $jt"
}