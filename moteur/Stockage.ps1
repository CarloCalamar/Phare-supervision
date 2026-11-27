# Stockage.ps1 — la place que prend Phare, et combien de temps il garde ce qu'il garde (lot 151, 27/11/2026).
#
# Sa question : « comment Phare gère le stockage des machines, alertes et tout ? faudrait pas que ça emplafonne le
# disque ; une option pour gérer combien de temps on garde les alertes passées, les événements ». Mesuré le 27/11 sur
# SRV-Docker : 161 Mo de données (dont 135 Mo de tuiles de carte, 18 Mo de courbes, 2,1 Mo de journal), 164 Go libres
# sur 196. Le journal et les courbes étaient déjà élagués (365 et 400 jours, section retention de config.json). En plus :
#   1. la CONSERVATION se règle depuis la page : donnees/conservation.json, qui passe avant la section retention de
#      config.json (monté en lecture seule) — journal (événements, alertes passées), courbes, plafond du cache de carte ;
#   2. PHARE SE SURVEILLE : la place libre du disque de ses données (alerte sous 15 %, critique sous 5 %), un contrôle
#      « STOCKAGE » de la catégorie « Phare » ; personne ne surveillait Phare lui-même ;
#   3. le cache des TUILES est plafonné : au-delà, les tuiles téléchargées le plus anciennement partent d'abord (l'IGN
#      les resservira si on y revient).
# Les sauvegardes de déploiement (~/sauvegardes, hors de portée du conteneur) sont tenues par appliquer.sh : les 30
# dernières.
#Requires -Version 7.2

$script:CONSERVATION_DEFAUT = [ordered]@{ journalJours = 365; historiqueJours = 400; tuilesMo = 500 }
$script:STOCKAGE_SEUIL_ALERTE = 15     # % de place libre
$script:STOCKAGE_SEUIL_CRITIQUE = 5

# « 161 Mo », « 164 Go », « 812 ko ».
function Format-Octets {
    param([double]$Octets)
    if ($Octets -ge 1GB) { return ('{0:0.#} Go' -f ($Octets / 1GB)).Replace('.', ',') }
    if ($Octets -ge 1MB) { return ('{0:0.#} Mo' -f ($Octets / 1MB)).Replace('.', ',') }
    if ($Octets -ge 1KB) { return ('{0:0} ko' -f ($Octets / 1KB)) }
    return ('{0:0} o' -f $Octets)
}

# La conservation demandée, contrôlée : journal 0 (sans limite) ou 90 à 3650 jours (en dessous, « Historique et
# disponibilité » perdrait ses 90 jours) ; courbes 0 ou 31 à 3650 ; cache de carte 100 à 20 000 Mo.
# -Ancien : la conservation en place (les champs absents de l'envoi la gardent). Rend @{ conservation; erreurs }.
function Get-ConservationPropre {
    param($Obj, $Ancien)
    Set-StrictMode -Off
    $lire = { param($o, [string]$k) if ($null -eq $o) { return $null }; if ($o -is [System.Collections.IDictionary]) { return $o[$k] }; $p = $o.PSObject.Properties[$k]; if ($p) { return $p.Value }; return $null }
    $a = if ($Ancien) { $Ancien } else { $script:CONSERVATION_DEFAUT }
    $c = [ordered]@{ journalJours = [int](& $lire $a 'journalJours'); historiqueJours = [int](& $lire $a 'historiqueJours'); tuilesMo = [int](& $lire $a 'tuilesMo') }
    if (-not $c.tuilesMo) { $c.tuilesMo = $script:CONSERVATION_DEFAUT.tuilesMo }
    $erreurs = [System.Collections.Generic.List[string]]::new()
    $entier = { param($v) $n = 0; if ($null -ne $v -and [int]::TryParse([string]$v, [ref]$n)) { return $n }; return $null }
    $j = & $entier (& $lire $Obj 'journalJours')
    if ($null -ne $j) { if ($j -eq 0 -or ($j -ge 90 -and $j -le 3650)) { $c.journalJours = $j } else { $erreurs.Add('journal : 90 jours au moins (Historique et disponibilité compte sur 90 jours), 10 ans au plus, ou sans limite') } }
    $h = & $entier (& $lire $Obj 'historiqueJours')
    if ($null -ne $h) { if ($h -eq 0 -or ($h -ge 31 -and $h -le 3650)) { $c.historiqueJours = $h } else { $erreurs.Add('courbes : 31 jours au moins, 10 ans au plus, ou sans limite') } }
    $t = & $entier (& $lire $Obj 'tuilesMo')
    if ($null -ne $t) { if ($t -ge 100 -and $t -le 20000) { $c.tuilesMo = $t } else { $erreurs.Add('cache de la carte : de 100 Mo à 20 Go') } }
    return @{ conservation = $c; erreurs = @($erreurs) }
}

# La conservation en place : config.json (section retention), puis donnees/conservation.json par-dessus.
function Read-Conservation {
    param([string]$Chemin, $Config)
    Set-StrictMode -Off
    $c = [ordered]@{ journalJours = $script:CONSERVATION_DEFAUT.journalJours; historiqueJours = $script:CONSERVATION_DEFAUT.historiqueJours; tuilesMo = $script:CONSERVATION_DEFAUT.tuilesMo; modifie = [ordered]@{ par = ''; le = '' } }
    if ($Config -and ($Config.PSObject.Properties.Name -contains 'retention') -and $Config.retention) {
        foreach ($k in 'journalJours', 'historiqueJours') { $v = $Config.retention.$k; $n = 0; if ($null -ne $v -and [int]::TryParse([string]$v, [ref]$n) -and $n -ge 0) { $c[$k] = $n } }
    }
    if ($Chemin -and [IO.File]::Exists($Chemin)) {
        try {
            $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String
            $r = Get-ConservationPropre -Obj $j -Ancien $c
            foreach ($k in 'journalJours', 'historiqueJours', 'tuilesMo') { $c[$k] = $r.conservation[$k] }
            if ($j.modifie) { $c.modifie = [ordered]@{ par = [string]$j.modifie.par; le = [string]$j.modifie.le } }
        } catch {}
    }
    return $c
}

function Save-Conservation {
    param($Conservation, [string]$Chemin)
    try { [IO.File]::WriteAllText("$Chemin.tmp", ($Conservation | ConvertTo-Json -Depth 4)); [IO.File]::Move("$Chemin.tmp", $Chemin, $true); return $true } catch { return $false }
}

# Taille d'un dossier (tous ses fichiers), et leur nombre. Un dossier absent : 0.
function Get-TailleDossier {
    param([string]$Chemin)
    $o = [long]0; $n = 0
    if (-not [IO.Directory]::Exists($Chemin)) { return @{ octets = $o; fichiers = $n } }
    try {
        foreach ($f in [IO.DirectoryInfo]::new($Chemin).EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) { $o += $f.Length; $n++ }
    } catch {}
    return @{ octets = $o; fichiers = $n }
}

# La place libre du disque qui porte un dossier : DriveInfo (statvfs sous Linux, la racine sous Windows), sinon « df ».
function Get-PlaceDisque {
    param([string]$Chemin)
    try {
        $nom = if ($IsWindows) { [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Chemin)) } else { $Chemin }
        $d = [IO.DriveInfo]::new($nom)
        if ($d.TotalSize -gt 0) { return @{ total = [long]$d.TotalSize; libre = [long]$d.AvailableFreeSpace } }
    } catch {}
    if (-not $IsWindows) {
        try {
            $l = @(& df -Pk -- $Chemin 2>$null)[-1] -split '\s+'
            if ($l.Count -ge 4) { return @{ total = [long]$l[1] * 1024; libre = [long]$l[3] * 1024 } }
        } catch {}
    }
    return $null
}

# Ce que Phare occupe, poste par poste, et la place du disque : pour la page (Réglages > Conservation) et le contrôle.
function Get-MesureStockage {
    param([Parameter(Mandatory)][string]$Dossier, [datetime]$Maintenant = (Get-Date))
    $tout = Get-TailleDossier $Dossier
    $courbes = Get-TailleDossier (Join-Path $Dossier 'historique')
    $tuiles = Get-TailleDossier (Join-Path $Dossier 'tuiles')
    $taille = { param($f) $p = Join-Path $Dossier $f; if ([IO.File]::Exists($p)) { return [long]([IO.FileInfo]::new($p).Length) }; return [long]0 }
    $journal = & $taille 'journal.jsonl'
    $inventaire = & $taille 'hotes.json'
    $veille = (& $taille 'veille.json') + (& $taille 'kev.json')
    $autres = [math]::Max([long]0, $tout.octets - $courbes.octets - $tuiles.octets - $journal - $inventaire - $veille)
    $d = Get-PlaceDisque $Dossier
    return [ordered]@{
        lu = $Maintenant.ToString('o'); total = $tout.octets; fichiers = $tout.fichiers
        postes = @(
            [ordered]@{ cle = 'journal'; nom = 'Journal (événements, alertes passées)'; octets = $journal }
            [ordered]@{ cle = 'courbes'; nom = 'Courbes des machines'; octets = $courbes.octets; fichiers = $courbes.fichiers }
            [ordered]@{ cle = 'tuiles'; nom = 'Cache de la carte (tuiles IGN)'; octets = $tuiles.octets; fichiers = $tuiles.fichiers }
            [ordered]@{ cle = 'inventaire'; nom = 'Inventaire des machines'; octets = $inventaire }
            [ordered]@{ cle = 'veille'; nom = 'Avis du CERT-FR et failles exploitées'; octets = $veille }
            [ordered]@{ cle = 'autres'; nom = 'Le reste (réglages, alertes en cours…)'; octets = $autres }
        )
        # (en double : [math]::Max(1, …) choisissait Int32, et un disque de plus de 2 Go débordait)
        disque = $(if ($d) { [ordered]@{ total = $d.total; libre = $d.libre; pctLibre = [math]::Round(100.0 * [double]$d.libre / [math]::Max(1.0, [double]$d.total), 1) } } else { $null })
    }
}

# Le cache des tuiles ramené sous son plafond (à 90 % de lui, pour ne pas recommencer à la tuile suivante) : les
# fichiers les plus anciennement écrits partent d'abord. Rend @{ effaces; liberes } (0 s'il n'y avait rien à faire).
function Limit-CacheTuiles {
    param([Parameter(Mandatory)][string]$Dossier, [Parameter(Mandatory)][long]$PlafondOctets)
    $res = @{ effaces = 0; liberes = [long]0 }
    if (-not [IO.Directory]::Exists($Dossier) -or $PlafondOctets -le 0) { return $res }
    $fichiers = [System.Collections.Generic.List[IO.FileInfo]]::new()
    $total = [long]0
    try { foreach ($f in [IO.DirectoryInfo]::new($Dossier).EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) { $fichiers.Add($f); $total += $f.Length } } catch { return $res }
    if ($total -le $PlafondOctets) { return $res }
    $cible = [long]($PlafondOctets * 0.9)
    foreach ($f in @($fichiers | Sort-Object LastWriteTimeUtc)) {
        if ($total -le $cible) { break }
        try { $l = $f.Length; $f.Delete(); $total -= $l; $res.effaces++; $res.liberes += $l } catch {}
    }
    return $res
}

# Le contrôle « Disque des données de Phare » (catégorie « Phare ») : alerte sous 15 % de place libre, critique sous 5 %.
function Get-ControleStockage {
    param($Mesure, [Parameter(Mandatory)][string]$Hote, [datetime]$Maintenant = (Get-Date))
    if (-not $Mesure -or -not $Mesure.disque) { return @() }
    $d = $Mesure.disque
    $pct = [double]$d.pctLibre
    $etat = if ($pct -lt $script:STOCKAGE_SEUIL_CRITIQUE) { 'critique' } elseif ($pct -lt $script:STOCKAGE_SEUIL_ALERTE) { 'alerte' } else { 'ok' }
    $raison = "Disque des données de Phare : $(Format-Octets $d.libre) libres sur $(Format-Octets $d.total) ($(([string]$pct).Replace('.', ',')) %) ; Phare y occupe $(Format-Octets $Mesure.total)"
    if ($etat -ne 'ok') { $raison += " — en dessous de $(if ($etat -eq 'critique') { $script:STOCKAGE_SEUIL_CRITIQUE } else { $script:STOCKAGE_SEUIL_ALERTE }) % libres" }
    return @([pscustomobject]@{ id = 'STOCKAGE'; categorie = 'Phare'; libelle = 'Disque des données de Phare'; hote = $Hote; etat = $etat; ms = -1; ports = @(); vu = $Maintenant.ToString('o'); raison = $raison })
}
