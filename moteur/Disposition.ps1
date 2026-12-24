# (lot 205) LA DISPOSITION DE LA VUE « BRANCHEMENTS » D'UN BÂTIMENT — « que l'on puisse déplacer les équipements dans le
# plan à la souris et ajouter des encarts pour placer les baies et les équipements dedans ». Une seule disposition par
# bâtiment, la même pour tous (c'est le plan réel des baies) : la place de chaque équipement (x, y) et les baies (encarts
# nommés, posés et dimensionnés à la souris). Gardée dans donnees/disposition-branchements.json ; modifiable une fois
# connecté, chaque enregistrement est écrit au journal. Rien d'autre n'y est gardé : les liaisons, elles, se relisent.

$script:DISPO_MAX_EQUIPEMENTS = 400
$script:DISPO_MAX_BAIES = 60
$script:DISPO_MAX_COORD = 40000

function Read-DispositionBranchements {
    param([string]$Chemin)
    Set-StrictMode -Off
    $res = @{ batiments = @{} }
    if (-not $Chemin -or -not [IO.File]::Exists($Chemin)) { return $res }
    try {
        $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -AsHashtable
        if ($j -and $j.batiments -is [System.Collections.IDictionary]) { foreach ($k in @($j.batiments.Keys)) { $res.batiments[[string]$k] = $j.batiments[$k] } }
    } catch {}
    return $res
}

function Save-DispositionBranchements {
    param($Disposition, [string]$Chemin)
    $tmp = "$Chemin.tmp"
    try {
        [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $Disposition -Depth 8 -Compress), [Text.UTF8Encoding]::new($false))
        [IO.File]::Move($tmp, $Chemin, $true)
        return $true
    } catch { try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } } catch {}; return $false }
}

# La clé d'un bâtiment, telle que la page l'envoie : « bat:<nom du bâtiment> » ou le réseau « 10.10.50.0/24 ».
function Test-CleDisposition {
    param([string]$Cle)
    return ($Cle -and $Cle.Length -le 120 -and $Cle -match '^(bat:[^\x00-\x1f<>]{1,110}|\d{1,3}(\.\d{1,3}){3}/\d{1,2})$')
}

# Ce que la page envoie, contrôlé et ramené à ce qu'on garde ; rend @{ ok; disposition | erreur }.
# { equipements: { "<ip>": { x, y } }, baies: [ { id, nom, x, y, l, h } ] }
function ConvertTo-DispositionValide {
    param($Envoi)
    Set-StrictMode -Off
    $nombre = { param($v, [double]$min, [double]$max) $d = 0.0; if ($null -eq $v -or -not [double]::TryParse([string]$v, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d) -or [double]::IsNaN($d)) { return $null }; [int][math]::Round([math]::Min($max, [math]::Max($min, $d))) }
    $eqs = [ordered]@{}
    if ($Envoi.equipements) {
        $props = if ($Envoi.equipements -is [System.Collections.IDictionary]) { @($Envoi.equipements.Keys) } else { @($Envoi.equipements.PSObject.Properties.Name) }
        if ($props.Count -gt $script:DISPO_MAX_EQUIPEMENTS) { return @{ ok = $false; erreur = "trop d'équipements ($($props.Count))" } }
        foreach ($ip in $props) {
            # (lot 209) une adresse, ou « lldp:<MAC> » : un switch hors Phare vu en LLDP
            # (lot 229, « quand je déplace l'autocom, il reprend sa position d'avant ») « ctrl:<MAC> » : un appareil nommé dans le
            # contrôleur UniFi que Phare ne connaît pas (l'autocom de la DG) — sa place était jetée sans un mot
            # (lot 237) « bornes:<switch>:<1re prise> » : les bornes repérées à leur prise sur un switch (Kerborchis)
            # (lot 239) « nm:<switch>:<prise> » : un petit switch non géré, déduit (plusieurs équipements sur une prise)
            if ([string]$ip -notmatch '^(\d{1,3}(\.\d{1,3}){3}|lldp:([0-9a-f]{2}:){5}[0-9a-f]{2}|ctrl:([0-9a-f]{2}:){5}[0-9a-f]{2}|(box|bornes|nm):\d{1,3}(\.\d{1,3}){3}:\d{1,5})$') { continue }
            $p = $Envoi.equipements.$ip
            $x = & $nombre $p.x (-$script:DISPO_MAX_COORD) $script:DISPO_MAX_COORD; $y = & $nombre $p.y (-$script:DISPO_MAX_COORD) $script:DISPO_MAX_COORD
            if ($null -eq $x -or $null -eq $y) { continue }
            $eqs[[string]$ip] = [ordered]@{ x = $x; y = $y }
        }
    }
    $baies = [System.Collections.Generic.List[object]]::new()
    foreach ($b in @($Envoi.baies)) {
        if (-not $b) { continue }
        if ($baies.Count -ge $script:DISPO_MAX_BAIES) { return @{ ok = $false; erreur = "trop de baies (au plus $($script:DISPO_MAX_BAIES))" } }
        $x = & $nombre $b.x (-$script:DISPO_MAX_COORD) $script:DISPO_MAX_COORD; $y = & $nombre $b.y (-$script:DISPO_MAX_COORD) $script:DISPO_MAX_COORD
        $l = & $nombre $b.l 120 20000; $h = & $nombre $b.h 80 20000
        if ($null -eq $x -or $null -eq $y -or $null -eq $l -or $null -eq $h) { continue }
        $nom = ([string]$b.nom -replace '[\x00-\x1f]', ' ').Trim(); if ($nom.Length -gt 60) { $nom = $nom.Substring(0, 60) }
        if (-not $nom) { $nom = "Baie $($baies.Count + 1)" }
        $id = [string]$b.id; if ($id -notmatch '^[A-Za-z0-9_-]{1,40}$') { $id = 'b' + [guid]::NewGuid().ToString('N').Substring(0, 10) }
        $baie = [ordered]@{ id = $id; nom = $nom; x = $x; y = $y; l = $l; h = $h }
        # (lot 230, « pouvoir modifier la taille des noms des baies ») la taille du nom, en pixels (10 à 40 ; absente = 12)
        $tb = & $nombre $b.t 10 40; if ($null -ne $tb) { $baie.t = [math]::Round($tb) }
        # (lot 233, « déplacer horizontalement le nom de la baie ») son décalage dans l'en-tête, en pixels (0 à la largeur de la baie)
        $nxb = & $nombre $b.nx 0 20000; if ($null -ne $nxb -and $nxb -gt 0) { $baie.nx = [math]::Round($nxb) }
        # (lot 240, « mettre le nom de la baie sur le côté aussi ») sa place : g (côté gauche), d (côté droit), b (en bas) ; absente = en haut
        if ([string]$b.c -cin @('g', 'd', 'b')) { $baie.c = [string]$b.c }
        $baies.Add($baie)
    }
    return @{ ok = $true; disposition = [ordered]@{ equipements = $eqs; baies = @($baies) } }
}

# --------------------------------------------------------------------------------------------------------------------------
# (ADRIA, modification locale, 09/12/2026, « mes VM ont l'air d'avoir été décalées toutes seules » — un clic sur
# « Disposition automatique » avait remplacé les 70 places du LAN ADRIA, sans retour possible) LES VERSIONS D'UNE DISPOSITION.
# Avant d'écraser la disposition d'un bâtiment, l'ancienne est mise de côté (donnees/disposition-versions/<bâtiment>/) :
#   - au plus une fois par quart d'heure pendant qu'on déplace des cartes (chaque lâcher enregistre : 300 fois par séance) ;
#   - TOUJOURS quand presque tout bouge d'un coup (disposition automatique, retour à une version) : la moitié au moins des
#     équipements communs déplacés, et au moins 8 ;
# les 40 dernières sont gardées. La page les liste (/api/disposition/versions) et peut revenir à l'une d'elles
# (/api/disposition/restaurer), ce qui met d'abord de côté la disposition en cours.
$script:DISPO_VERSIONS_MAX = 40
$script:DISPO_VERSIONS_PAS_MIN = 15

function Get-DossierVersionsDisposition {
    param([Parameter(Mandatory)][string]$Racine, [Parameter(Mandatory)][string]$Cle)
    $lisible = ($Cle -replace '^bat:', '' -replace '[^A-Za-z0-9._-]+', '_').Trim('_')
    if ($lisible.Length -gt 40) { $lisible = $lisible.Substring(0, 40) }
    $h = [System.Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes($Cle))
    $court = -join ($h[0..3] | ForEach-Object { '{0:x2}' -f $_ })
    return (Join-Path $Racine ($lisible + '-' + $court))
}

# Combien d'équipements, présents dans les deux, ont changé de place.
function Measure-DeplacementsDisposition {
    param($Avant, $Apres)
    Set-StrictMode -Off
    $a = if ($Avant -and $Avant.equipements) { $Avant.equipements } else { @{} }
    $b = if ($Apres -and $Apres.equipements) { $Apres.equipements } else { @{} }
    $cles = if ($a -is [System.Collections.IDictionary]) { @($a.Keys) } else { @($a.PSObject.Properties.Name) }
    $communs = 0; $bouges = 0
    foreach ($k in $cles) {
        $pa = $a.$k; $pb = $b.$k
        if ($null -eq $pa -or $null -eq $pb) { continue }
        $communs++
        if ([int]$pa.x -ne [int]$pb.x -or [int]$pa.y -ne [int]$pb.y) { $bouges++ }
    }
    return @{ communs = $communs; bouges = $bouges }
}

# Met de côté la disposition -Ancienne avant qu'elle soit remplacée par -Nouvelle ; -Forcer : sans condition (retour à une
# version). Rend le nom de la version écrite, ou ''.
function Add-VersionDisposition {
    param([Parameter(Mandatory)][string]$Racine, [Parameter(Mandatory)][string]$Cle, $Ancienne, $Nouvelle, [switch]$Forcer, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not $Ancienne -or -not $Ancienne.equipements) { return '' }
    $dossier = Get-DossierVersionsDisposition -Racine $Racine -Cle $Cle
    if (-not [IO.Directory]::Exists($dossier)) { [void][IO.Directory]::CreateDirectory($dossier) }
    $fichiers = @([IO.Directory]::GetFiles($dossier, '*.json') | Sort-Object)
    $ecrire = [bool]$Forcer
    if (-not $ecrire) {
        $m = Measure-DeplacementsDisposition -Avant $Ancienne -Apres $Nouvelle
        $massif = ($m.bouges -ge 8 -and $m.bouges * 2 -ge $m.communs)
        $derniere = if ($fichiers.Count) { [IO.File]::GetLastWriteTime($fichiers[-1]) } else { [datetime]::MinValue }
        $ecrire = $massif -or (($Maintenant - $derniere).TotalMinutes -ge $script:DISPO_VERSIONS_PAS_MIN)
        # rien n'a bougé (un enregistrement qui ne change aucune place) : rien à garder
        if ($m.bouges -eq 0 -and -not $massif) { $ecrire = $false }
    }
    if (-not $ecrire) { return '' }
    $nom = $Maintenant.ToString('yyyyMMdd-HHmmss-fff')
    $f = Join-Path $dossier ($nom + '.json')
    $doc = [ordered]@{ cle = $Cle; misDeCote = $Maintenant.ToString('o'); disposition = $Ancienne }
    [IO.File]::WriteAllText("$f.tmp", (ConvertTo-Json -InputObject $doc -Depth 8 -Compress), [Text.UTF8Encoding]::new($false))
    [IO.File]::Move("$f.tmp", $f, $true)
    $tous = @([IO.Directory]::GetFiles($dossier, '*.json') | Sort-Object)
    if ($tous.Count -gt $script:DISPO_VERSIONS_MAX) { foreach ($x in $tous[0..($tous.Count - $script:DISPO_VERSIONS_MAX - 1)]) { try { [IO.File]::Delete($x) } catch {} } }
    return $nom
}

# Les versions d'un bâtiment, la plus récente d'abord : { id; le (quand cette disposition avait été enregistrée); par;
# misDeCote; equipements; baies }.
function Get-VersionsDisposition {
    param([Parameter(Mandatory)][string]$Racine, [Parameter(Mandatory)][string]$Cle)
    Set-StrictMode -Off
    $dossier = Get-DossierVersionsDisposition -Racine $Racine -Cle $Cle
    if (-not [IO.Directory]::Exists($dossier)) { return @() }
    # (ConvertFrom-Json change les dates ISO en [datetime] : elles repartent en ISO, pas au format de la culture)
    $iso = { param($v) if ($v -is [datetime]) { $v.ToString('o') } else { [string]$v } }
    $res = foreach ($f in @([IO.Directory]::GetFiles($dossier, '*.json') | Sort-Object -Descending)) {
        $j = $null; try { $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json -AsHashtable } catch {}
        if (-not $j -or -not $j.disposition) { continue }
        $d = $j.disposition
        [ordered]@{
            id = [IO.Path]::GetFileNameWithoutExtension($f)
            le = $(if ($d.modifie) { & $iso $d.modifie.le } else { '' }); par = $(if ($d.modifie) { [string]$d.modifie.par } else { '' })
            misDeCote = (& $iso $j.misDeCote)
            equipements = @($d.equipements.Keys).Count; baies = @($d.baies).Count
        }
    }
    return @($res)
}

# Une version, ou $null.
function Read-VersionDisposition {
    param([Parameter(Mandatory)][string]$Racine, [Parameter(Mandatory)][string]$Cle, [Parameter(Mandatory)][string]$Id)
    Set-StrictMode -Off
    if ($Id -notmatch '^\d{8}-\d{6}(-\d{3})?$') { return $null }
    $f = Join-Path (Get-DossierVersionsDisposition -Racine $Racine -Cle $Cle) ($Id + '.json')
    if (-not [IO.File]::Exists($f)) { return $null }
    try { $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json -AsHashtable } catch { return $null }
    if (-not $j -or [string]$j.cle -ne $Cle -or -not $j.disposition) { return $null }
    return $j.disposition
}
