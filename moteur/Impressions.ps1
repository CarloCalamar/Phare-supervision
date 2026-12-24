# Impressions.ps1 — (ADRIA, modification locale, 16/12/2026) les IMPRESSIONS PAR PERSONNE, envoyées par le serveur
# d'impression.
#
# Sa demande : « sur les imprimantes, on pourrait avoir en plus des graphs d'impression par personne qui imprime ? »
#
# Une imprimante ne dit pas en SNMP qui imprime : c'est le serveur d'impression qui le sait (à l'ADRIA, SRV-IMPRESSION : les files
# sont déployées par GPO depuis \\srv-impression). Windows note chaque impression terminée dans le journal
# Microsoft-Windows-PrintService/Operational (événement 307 : personne, poste, file, port, taille, pages). Comme pour les
# tâches planifiées (TachesServeurs.ps1), une tâche planifiée sur le serveur (outils/impressions/Phare-Impressions.ps1,
# toutes les 15 minutes, compte SYSTEM, lecture seule) ENVOIE à Phare les impressions nouvelles depuis son dernier envoi :
# POST /api/impressions, avec le jeton et depuis une adresse permises de la section « tachesServeurs » (les mêmes serveurs).
#
# Ce que Phare garde, et rien d'autre : par JOUR, par FILE et par PERSONNE, le nombre de pages et de travaux — ni le titre
# des documents, ni le poste, ni l'heure (le script ne les envoie pas). Rangé sous l'adresse du serveur qui l'a envoyé
# (donnees/impressions/<adresse>.json), 400 jours. Les numéros d'événement (RecordId) évitent de compter deux fois un envoi
# rejoué ; un journal vidé (numéros revenus en arrière) est signalé par le script (« reprise »).
# La fiche d'une imprimante (web/app.js, carteImpressions) lit GET /api/impressions?ip=…&periode=… — connecté seulement :
# ce sont des données sur des personnes. Une file est rattachée à l'imprimante par l'adresse IPv4 de son port, que le
# serveur d'impression résout lui-même.
#Requires -Version 7.2

Set-StrictMode -Version Latest

$script:IMPR_TAILLE_MAX = 8MB
$script:IMPR_TRAVAUX_MAX = 20000      # par envoi (le script en envoie 5 000 au plus)
$script:IMPR_FILES_MAX = 300
$script:IMPR_JOURS_GARDES = 400

# Un texte d'envoi : sans caractère de contrôle, coupé.
function ConvertTo-TexteImpression {
    param($Valeur, [int]$Max = 200)
    $t = ([string]$Valeur) -replace '[\x00-\x1f\x7f]', ' '
    $t = $t.Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max) }
    return $t
}

# Une personne : le compte sans domaine (« ADRIA\jdupont » -> « jdupont »), en minuscules ; '' si illisible.
function ConvertTo-PersonneImpression {
    param($Valeur)
    $t = ConvertTo-TexteImpression $Valeur 120
    if ($t -match '\\') { $t = ($t -split '\\')[-1] }
    if ($t -match '@') { $t = ($t -split '@')[0] }
    return $t.Trim().ToLowerInvariant()
}

# Une adresse IPv4 lisible, ou ''.
function ConvertTo-Ipv4Impression {
    param($Valeur)
    $a = $null
    if ([System.Net.IPAddress]::TryParse(([string]$Valeur).Trim(), [ref]$a) -and $a.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { return $a.ToString() }
    return ''
}

# Lit et valide un envoi du script. Rend [ordered]@{ serveur; genere; reprise; journal; files; travaux }.
function ConvertFrom-EnvoiImpressions {
    param([Parameter(Mandatory)][string]$Corps)
    $j = $Corps | ConvertFrom-Json -DateKind String -ErrorAction Stop
    if ($null -eq $j -or $j -is [array]) { throw 'un objet { serveur, genere, files, travaux } est attendu' }
    $noms = @($j.PSObject.Properties.Name)
    if ($noms -notcontains 'travaux') { throw 'la liste « travaux » manque' }
    $serveur = if ($noms -contains 'serveur') { ([string]$j.serveur) -replace '[^A-Za-z0-9_.-]', '' } else { '' }
    if ($serveur.Length -gt 63) { $serveur = $serveur.Substring(0, 63) }
    $genere = if ($noms -contains 'genere') { ConvertTo-TexteImpression $j.genere 40 } else { '' }
    $reprise = [bool]($noms -contains 'reprise' -and $j.reprise -eq $true)
    $journal = [ordered]@{ taille = $null; nombre = $null; plusAncien = '' }
    if ($noms -contains 'journal' -and $j.journal -and $j.journal -isnot [string]) {
        $pj = @($j.journal.PSObject.Properties.Name)
        if ($pj -contains 'taille' -and [string]$j.journal.taille -match '^\d+$') { $journal.taille = [int64][string]$j.journal.taille }
        if ($pj -contains 'nombre' -and [string]$j.journal.nombre -match '^\d+$') { $journal.nombre = [int64][string]$j.journal.nombre }
        if ($pj -contains 'plusAncien') { $journal.plusAncien = ConvertTo-TexteImpression $j.journal.plusAncien 40 }
    }
    $files = [System.Collections.Generic.List[object]]::new()
    if ($noms -contains 'files') {
        foreach ($f in @($j.files)) {
            if ($null -eq $f -or $f -is [string]) { continue }
            $pf = @($f.PSObject.Properties.Name)
            $nom = if ($pf -contains 'nom') { ConvertTo-TexteImpression $f.nom 200 } else { '' }
            if (-not $nom) { continue }
            $files.Add([ordered]@{
                    nom = $nom
                    ip = $(if ($pf -contains 'ip') { ConvertTo-Ipv4Impression $f.ip } else { '' })
                    port = $(if ($pf -contains 'port') { ConvertTo-TexteImpression $f.port 120 } else { '' })
                    partage = $(if ($pf -contains 'partage') { ConvertTo-TexteImpression $f.partage 200 } else { '' })
                })
            if ($files.Count -ge $script:IMPR_FILES_MAX) { break }
        }
    }
    $travaux = [System.Collections.Generic.List[object]]::new()
    foreach ($t in @($j.travaux)) {
        if ($null -eq $t -or $t -is [string]) { continue }
        $pt = @($t.PSObject.Properties.Name)
        if ($pt -notcontains 'id' -or [string]$t.id -notmatch '^\d{1,18}$') { continue }
        $jour = if ($pt -contains 't') { [string]$t.t } else { '' }
        if ($jour -notmatch '^(\d{4}-\d{2}-\d{2})T\d{2}:\d{2}') { continue }
        $jour = $Matches[1]
        $u = if ($pt -contains 'u') { ConvertTo-PersonneImpression $t.u } else { '' }
        $f = if ($pt -contains 'f') { ConvertTo-TexteImpression $t.f 200 } else { '' }
        if (-not $u -or -not $f) { continue }
        $n = 0
        if ($pt -contains 'n' -and [string]$t.n -match '^\d{1,7}$') { $n = [int][string]$t.n }
        $travaux.Add([ordered]@{ id = [int64][string]$t.id; jour = $jour; u = $u; f = $f; n = $n })
        if ($travaux.Count -ge $script:IMPR_TRAVAUX_MAX) { break }
    }
    return [ordered]@{ serveur = $serveur; genere = $genere; reprise = $reprise; journal = $journal; files = @($files.ToArray()); travaux = @($travaux.ToArray()) }
}

# Le nom de fichier d'une adresse : « 192.0.2.24 » -> « 192-0-2-24 », ou '' si ce n'est pas une adresse IPv4.
function Get-NomFichierImpressions {
    param([string]$Adresse)
    $a = $null
    if (-not [System.Net.IPAddress]::TryParse([string]$Adresse, [ref]$a)) { return '' }
    if ($a.IsIPv4MappedToIPv6) { $a = $a.MapToIPv4() }
    if ($a.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return '' }
    return ($a.ToString() -replace '\.', '-')
}

# Le document d'un serveur d'impression, relu : des dictionnaires (jours -> file -> personne -> @(pages, travaux)).
function Read-DocImpressions {
    param([Parameter(Mandatory)][string]$Chemin)
    $doc = $null
    if ([IO.File]::Exists($Chemin)) {
        try { $doc = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -AsHashtable -DateKind String } catch { $doc = $null }
    }
    if ($doc -isnot [hashtable]) { $doc = @{} }
    foreach ($k in 'source', 'serveur', 'recuLe', 'genere') { if (-not $doc.ContainsKey($k)) { $doc[$k] = '' } }
    if (-not $doc.ContainsKey('dernierId') -or [string]$doc['dernierId'] -notmatch '^\d+$') { $doc['dernierId'] = [int64]0 } else { $doc['dernierId'] = [int64][string]$doc['dernierId'] }
    if (-not $doc.ContainsKey('files') -or $null -eq $doc['files']) { $doc['files'] = @() }
    if (-not $doc.ContainsKey('jours') -or $doc['jours'] -isnot [hashtable]) { $doc['jours'] = @{} }
    if (-not $doc.ContainsKey('journal')) { $doc['journal'] = $null }
    return $doc
}

# Cumule un envoi dans le document de son serveur (fichier temporaire puis renommage).
# Rend [ordered]@{ fichier; dernierId; comptes; ignores }.
function Save-EnvoiImpressions {
    param([Parameter(Mandatory)]$Envoi, [Parameter(Mandatory)][string]$Dossier, [Parameter(Mandatory)][string]$Source, [datetime]$Maintenant = (Get-Date))
    $nomF = Get-NomFichierImpressions $Source
    if (-not $nomF) { throw "adresse d'envoi illisible : $Source" }
    if (-not [IO.Directory]::Exists($Dossier)) { [void][IO.Directory]::CreateDirectory($Dossier) }
    $f = Join-Path $Dossier ($nomF + '.json')
    $doc = Read-DocImpressions -Chemin $f
    # un journal vidé sur le serveur : ses numéros repartent de 1, ceux d'avant ne valent plus rien
    $dernier = if ($Envoi.reprise) { [int64]0 } else { [int64]$doc['dernierId'] }
    $max = $dernier; $comptes = 0; $ignores = 0
    $jours = $doc['jours']
    foreach ($t in @($Envoi.travaux)) {
        if ([int64]$t.id -le $dernier) { $ignores++; continue }
        if (-not $jours.ContainsKey($t.jour)) { $jours[$t.jour] = @{} }
        $parFile = $jours[$t.jour]
        if (-not $parFile.ContainsKey($t.f)) { $parFile[$t.f] = @{} }
        $parPers = $parFile[$t.f]
        $avant = if ($parPers.ContainsKey($t.u)) { @($parPers[$t.u]) } else { @(0, 0) }
        $parPers[$t.u] = @(([int64]$avant[0] + [int64]$t.n), ([int64]$avant[1] + 1))
        if ([int64]$t.id -gt $max) { $max = [int64]$t.id }
        $comptes++
    }
    # 400 jours, pas plus
    $limite = $Maintenant.Date.AddDays(-$script:IMPR_JOURS_GARDES).ToString('yyyy-MM-dd')
    foreach ($kj in @($jours.Keys)) { if ([string]$kj -lt $limite) { $jours.Remove($kj) } }
    $doc['source'] = ($nomF -replace '-', '.')
    $doc['serveur'] = [string]$Envoi.serveur
    $doc['recuLe'] = $Maintenant.ToString('o')
    $doc['genere'] = [string]$Envoi.genere
    $doc['dernierId'] = $max
    $doc['journal'] = $Envoi.journal
    if (@($Envoi.files).Count) { $doc['files'] = @($Envoi.files) }
    [IO.File]::WriteAllText("$f.tmp", (ConvertTo-Json -InputObject $doc -Depth 8 -Compress))
    [IO.File]::Move("$f.tmp", $f, $true)
    return [ordered]@{ fichier = $f; dernierId = $max; comptes = $comptes; ignores = $ignores }
}

# Les impressions d'UNE imprimante (son adresse IPv4), sur une période, par personne.
#   semaine : 7 jours, un paquet par jour ; mois : 30 jours, un par jour ; an : 12 mois, un par mois.
# Rend [ordered]@{ trouve; files; serveurs; recuLe; periode; paquets = @({ cle; lib }); personnes = @({ u; pages; travaux;
#   valeurs = @(pages par paquet) }) triées par pages ; total = { pages; travaux } }.
# trouve = $false : aucun serveur d'impression ne connaît de file vers cette adresse (la fiche ne montre pas la carte).
function Get-ImpressionsImprimante {
    param([Parameter(Mandatory)][string]$Dossier, [Parameter(Mandatory)][string]$Ip, [string]$Periode = 'mois', [datetime]$Maintenant = (Get-Date))
    $ipN = ConvertTo-Ipv4Impression $Ip
    $vide = [ordered]@{ trouve = $false; files = @(); serveurs = @(); recuLe = ''; periode = $Periode; paquets = @(); personnes = @(); total = [ordered]@{ pages = 0; travaux = 0 } }
    if (-not $ipN -or -not [IO.Directory]::Exists($Dossier)) { return $vide }
    $parMois = ($Periode -eq 'an')
    $nbJours = switch ($Periode) { 'semaine' { 7 } 'an' { 365 } default { 30 } }
    if ($Periode -notin @('semaine', 'an')) { $Periode = 'mois' }
    # les paquets, du plus ancien au plus récent
    $paquets = [System.Collections.Generic.List[object]]::new()
    $culture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    if ($parMois) {
        $m0 = [datetime]::new($Maintenant.Year, $Maintenant.Month, 1)
        for ($i = 11; $i -ge 0; $i--) { $d = $m0.AddMonths(-$i); $paquets.Add([ordered]@{ cle = $d.ToString('yyyy-MM'); lib = $d.ToString('MMM yy', $culture) }) }
    }
    else {
        for ($i = $nbJours - 1; $i -ge 0; $i--) { $d = $Maintenant.Date.AddDays(-$i); $paquets.Add([ordered]@{ cle = $d.ToString('yyyy-MM-dd'); lib = $d.ToString('ddd dd/MM', $culture) }) }
    }
    $indice = @{}; for ($i = 0; $i -lt $paquets.Count; $i++) { $indice[$paquets[$i].cle] = $i }
    $premier = $paquets[0].cle
    $files = [System.Collections.Generic.List[string]]::new(); $serveurs = [System.Collections.Generic.List[string]]::new(); $recu = ''
    $pers = @{}
    foreach ($fich in [IO.Directory]::GetFiles($Dossier, '*.json')) {
        $doc = Read-DocImpressions -Chemin $fich
        $noms = @(@($doc['files']) | Where-Object { $_ -and ([string]$_['ip']) -eq $ipN } | ForEach-Object { [string]$_['nom'] })
        if (-not $noms.Count) { continue }
        foreach ($n in $noms) { if (-not $files.Contains($n)) { $files.Add($n) } }
        if ($doc['serveur'] -and -not $serveurs.Contains([string]$doc['serveur'])) { $serveurs.Add([string]$doc['serveur']) }
        if ([string]$doc['recuLe'] -gt $recu) { $recu = [string]$doc['recuLe'] }
        foreach ($kj in @($doc['jours'].Keys)) {
            $jour = [string]$kj
            if ($jour.Substring(0, [math]::Min($jour.Length, $premier.Length)) -lt $premier) { continue }
            $clePaquet = if ($parMois) { $jour.Substring(0, 7) } else { $jour }
            if (-not $indice.ContainsKey($clePaquet)) { continue }
            $iP = $indice[$clePaquet]
            $parFile = $doc['jours'][$kj]
            foreach ($nf in $noms) {
                if (-not $parFile.ContainsKey($nf)) { continue }
                foreach ($ku in @($parFile[$nf].Keys)) {
                    $v = @($parFile[$nf][$ku])
                    if (-not $pers.ContainsKey($ku)) { $pers[$ku] = [ordered]@{ u = [string]$ku; pages = [int64]0; travaux = [int64]0; valeurs = [int64[]]::new($paquets.Count) } }
                    $p = $pers[$ku]
                    $p.pages += [int64]$v[0]; $p.travaux += [int64]$v[1]; $p.valeurs[$iP] += [int64]$v[0]
                }
            }
        }
    }
    if (-not $files.Count) { return $vide }
    $liste = @($pers.Values | Sort-Object @{ Expression = { $_.pages }; Descending = $true }, @{ Expression = { $_.u }; Descending = $false })
    $tot = [ordered]@{ pages = [int64]0; travaux = [int64]0 }
    foreach ($p in $liste) { $tot.pages += [int64]$p.pages; $tot.travaux += [int64]$p.travaux }
    return [ordered]@{ trouve = $true; files = @($files.ToArray()); serveurs = @($serveurs.ToArray()); recuLe = $recu; periode = $Periode
        paquets = @($paquets.ToArray()); personnes = @($liste | ForEach-Object { [ordered]@{ u = $_.u; pages = $_.pages; travaux = $_.travaux; valeurs = @($_.valeurs) } }); total = $tot }
}
