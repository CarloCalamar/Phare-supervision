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
