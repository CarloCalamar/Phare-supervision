# TachesServeurs.ps1 — (ADRIA, modification locale, 07/12/2026) les TÂCHES PLANIFIÉES des serveurs Windows.
#
# Sa demande : « remonter s'il y a des tâches planifiées sur les serveurs, dire ce que c'est, la dernière fois exécutée
# et s'il y a un problème mettre une alerte ».
#
# Phare tourne sous Linux : il ne lit pas le Planificateur de tâches de Windows, et l'agent NSClient++ (check_nt) ne le
# donne pas. Comme pour les baux DHCP (Dhcp.ps1), une tâche planifiée sur chaque serveur (outils/taches-serveurs/
# Phare-Taches-Serveur.ps1, toutes les 15 minutes, compte SYSTEM, lecture seule) lui ENVOIE la liste de ses tâches —
# sans celles de Windows (dossier \Microsoft\) — en HTTPS : POST /api/taches-serveur, avec un jeton (config.json,
# section « tachesServeurs ») et depuis une adresse permise (tachesServeurs.sources). Phare ne reçoit aucun droit.
# Un envoi est rangé SOUS L'ADRESSE QUI L'A FAIT (donnees/taches-serveurs/<adresse>.json) : un serveur ne parle que de
# lui-même. Le relevé les relit chaque minute et les pose sur la machine (rec.tachesWin) ; Get-AlertesMachine
# (Collecte.ps1) en tire une alerte par tâche en échec ou en retard (types « tache-… »), et une si l'envoi s'arrête.
# Le texte des alertes et la fiche (web/app.js, carteTachesServeur) s'appuient sur Get-ProblemeTacheServeur.
#Requires -Version 7.2

Set-StrictMode -Version Latest

$script:TACHESSRV_TAILLE_MAX = 2MB
$script:TACHESSRV_NB_MAX = 400
$script:TACHESSRV_FRAICHEUR_MIN = 60      # au-delà, l'envoi est périmé : la tâche d'envoi du serveur s'est arrêtée
$script:TACHESSRV_ECHEC_JOURS = 30        # un échec plus ancien (tâche ponctuelle oubliée) se montre, sans alerte
$script:TACHESSRV_RETARD_MIN = 60         # une prochaine exécution dépassée de plus d'une heure : en retard

# Les codes de fin qui ne sont PAS des échecs : réussi ; prête, en cours, désactivée, jamais lancée, plus d'exécution
# prévue, pas planifiée, sans déclencheur valide, en file d'attente (0x41300 à 0x41307, 0x41325) ; ouverture de
# session « par lot » refusée mais tâche lancée (0x4131B) ; une instance tournait déjà (0x8004131F).
$script:TACHESSRV_CODES_OK = @(0, 0x41300, 0x41301, 0x41302, 0x41303, 0x41304, 0x41305, 0x41307, 0x4131B, 0x41325, 2147750687)
# Les codes les plus courants, dits en clair
$script:TACHESSRV_CODES = @{
    [int64]0           = 'réussie'
    [int64]1           = 'échec (code 1 : le programme ou le script a signalé une erreur)'
    [int64]2           = 'échec (code 2 : fichier introuvable)'
    [int64]0x41301     = 'en cours d''exécution'
    [int64]0x41303     = 'jamais lancée'
    [int64]0x41306     = 'arrêtée avant la fin (durée maximale dépassée, ou arrêt manuel)'
    [int64]2147750687  = 'déjà en cours au moment de la relancer'
    [int64]2147942402  = 'échec : fichier introuvable (0x80070002)'
    [int64]2147942403  = 'échec : chemin introuvable (0x80070003)'
    [int64]2147942405  = 'échec : accès refusé (0x80070005)'
    [int64]2147943726  = 'échec : nom d''utilisateur ou mot de passe incorrect (0x8007052E)'
    [int64]2147943785  = 'échec : le compte n''a pas le droit d''ouvrir cette session (0x80070569)'
    [int64]2147946720  = 'échec : l''opérateur ou l''administrateur a refusé la demande (0x800710E0)'
    [int64]3221225786  = 'interrompue (0xC000013A)'
    [int64]3221225794  = 'échec : le programme n''a pas pu démarrer (0xC0000142)'
}

# Une date envoyée par le serveur (heure locale, « 2026-12-07T21:00:00 »), relue, ou $null.
function ConvertTo-DateTacheServeur {
    param($Texte)
    $s = [string]$Texte
    if (-not $s) { return $null }
    $d = [datetime]::MinValue
    if (-not [datetime]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)) { return $null }
    if ($d.Year -lt 2000) { return $null }   # 30/11/1999 : la date que Windows donne à une tâche jamais lancée
    return $d
}

# Un texte venu du serveur : sans caractères de contrôle, raccourci.
function ConvertTo-TexteTacheServeur {
    param($Texte, [int]$Max = 200)
    $s = ([string]$Texte) -replace '[\x00-\x1F\x7F]+', ' '
    $s = $s.Trim()
    if ($s.Length -gt $Max) { $s = $s.Substring(0, $Max - 1) + '…' }
    return $s
}

# Le code de fin, en clair.
function Get-TexteResultatTacheServeur {
    param($Code)
    if ($null -eq $Code -or [string]$Code -eq '') { return '' }
    $c = [int64]$Code
    if ($script:TACHESSRV_CODES.ContainsKey($c)) { return $script:TACHESSRV_CODES[$c] }
    $u = if ($c -lt 0) { $c + 4294967296 } else { $c }   # (0xFFFFFFFF vaut -1 en PowerShell : pas de masque)
    $hex = '0x{0:X}' -f [int64]$u
    if ($script:TACHESSRV_CODES_OK -contains $c) { return "sans erreur ($hex)" }
    if ($c -gt 0 -and $c -lt 65536) { return "échec (code $c)" }
    return "échec ($hex)"
}

# L'envoi d'un serveur, validé et normalisé : { serveur; genere; os; taches[] }. Lève une erreur lisible s'il ne se lit pas.
function ConvertFrom-EnvoiTachesServeur {
    param([Parameter(Mandatory)][string]$Corps)
    $j = $Corps | ConvertFrom-Json -DateKind String -ErrorAction Stop
    if ($null -eq $j -or $j -is [array]) { throw 'un objet { serveur, genere, taches } est attendu' }
    $nomsJ = @($j.PSObject.Properties.Name)
    if ($nomsJ -notcontains 'taches') { throw 'la liste « taches » manque' }
    $serveur = if ($nomsJ -contains 'serveur') { ([string]$j.serveur) -replace '[^A-Za-z0-9_.-]', '' } else { '' }
    if ($serveur.Length -gt 63) { $serveur = $serveur.Substring(0, 63) }
    $genere = if ($nomsJ -contains 'genere') { [string]$j.genere } else { '' }
    $os = if ($nomsJ -contains 'os') { ConvertTo-TexteTacheServeur $j.os 120 } else { '' }
    $liste = [System.Collections.Generic.List[object]]::new()
    foreach ($t in @($j.taches)) {
        if ($null -eq $t -or $t -is [string]) { continue }
        $p = @($t.PSObject.Properties.Name)
        $val = { param($n, $max) if ($p -contains $n -and $null -ne $t.$n) { ConvertTo-TexteTacheServeur $t.$n $max } else { '' } }
        $nom = & $val 'nom' 200
        if (-not $nom) { continue }
        $dossier = & $val 'dossier' 300; if (-not $dossier) { $dossier = '\' }
        $etat = & $val 'etat' 20; if ($etat -notin @('Ready', 'Disabled', 'Running', 'Queued', 'Unknown')) { $etat = 'Unknown' }
        $res = $null
        if ($p -contains 'resultat' -and $null -ne $t.resultat -and [string]$t.resultat -match '^-?\d+$') { $res = [int64][string]$t.resultat }
        $manq = 0
        if ($p -contains 'manquees' -and [string]$t.manquees -match '^\d+$') { $manq = [int][math]::Min(100000, [double][string]$t.manquees) }
        $d1 = ConvertTo-DateTacheServeur (& $val 'derniere' 40)
        $d2 = ConvertTo-DateTacheServeur (& $val 'prochaine' 40)
        $liste.Add([ordered]@{
                nom = $nom; dossier = $dossier; etat = $etat
                description = (& $val 'description' 400); auteur = (& $val 'auteur' 120); compte = (& $val 'compte' 120)
                action = (& $val 'action' 400); planif = (& $val 'planif' 200)
                derniere = $(if ($d1) { $d1.ToString('yyyy-MM-ddTHH:mm:ss') } else { '' })
                prochaine = $(if ($d2) { $d2.ToString('yyyy-MM-ddTHH:mm:ss') } else { '' })
                resultat = $res; manquees = $manq
            })
        if ($liste.Count -ge $script:TACHESSRV_NB_MAX) { break }
    }
    return [ordered]@{ serveur = $serveur; genere = $genere; os = $os; taches = @($liste.ToArray()) }
}

# Le nom de fichier d'une adresse : « 192.0.2.24 » -> « 192-0-2-24 », ou '' si ce n'est pas une adresse IPv4.
function Get-NomFichierTachesServeur {
    param([string]$Adresse)
    $a = $null
    if (-not [System.Net.IPAddress]::TryParse([string]$Adresse, [ref]$a)) { return '' }
    if ($a.IsIPv4MappedToIPv6) { $a = $a.MapToIPv4() }
    if ($a.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return '' }
    return ($a.ToString() -replace '\.', '-')
}

# L'envoi écrit sous l'adresse qui l'a fait, d'un coup (fichier temporaire puis renommage).
function Save-EnvoiTachesServeur {
    param([Parameter(Mandatory)]$Envoi, [Parameter(Mandatory)][string]$Dossier, [Parameter(Mandatory)][string]$Source, [datetime]$Maintenant = (Get-Date))
    $nomF = Get-NomFichierTachesServeur $Source
    if (-not $nomF) { throw "adresse d'envoi illisible : $Source" }
    if (-not [IO.Directory]::Exists($Dossier)) { [void][IO.Directory]::CreateDirectory($Dossier) }
    $f = Join-Path $Dossier ($nomF + '.json')
    $doc = [ordered]@{ source = ($nomF -replace '-', '.'); serveur = [string]$Envoi.serveur; recuLe = $Maintenant.ToString('o'); genere = [string]$Envoi.genere; os = [string]$Envoi.os; taches = @($Envoi.taches) }
    [IO.File]::WriteAllText("$f.tmp", (ConvertTo-Json -InputObject $doc -Depth 5 -Compress))
    [IO.File]::Move("$f.tmp", $f, $true)
    return $f
}

# Le problème d'une tâche, ou $null : { genre = 'echec' | 'retard'; texte; alerte (faut-il alerter) }.
#   - désactivée : jamais un problème ;
#   - échec : un code de fin qui n'est pas dans TACHESSRV_CODES_OK ; alerte si la dernière exécution a moins de
#     TACHESSRV_ECHEC_JOURS jours (une vieille tâche ponctuelle en échec se montre, sans alerter) ;
#   - retard : des exécutions manquées, ou une prochaine exécution dépassée de plus d'une heure (au moment de l'envoi).
function Get-ProblemeTacheServeur {
    param([Parameter(Mandatory)]$Tache, [datetime]$Reference = (Get-Date))
    Set-StrictMode -Off
    if ([string]$Tache.etat -eq 'Disabled') { return $null }
    $d1 = ConvertTo-DateTacheServeur $Tache.derniere
    $d2 = ConvertTo-DateTacheServeur $Tache.prochaine
    $quand = { param($d) if ($d) { 'le {0:dd/MM/yyyy} à {0:HH:mm}' -f $d } else { '' } }
    if ($null -ne $Tache.resultat -and [string]$Tache.resultat -ne '' -and $d1) {
        $c = [int64]$Tache.resultat
        if ($script:TACHESSRV_CODES_OK -notcontains $c) {
            $recent = (($Reference - $d1).TotalDays -le $script:TACHESSRV_ECHEC_JOURS)
            return [ordered]@{ genre = 'echec'; alerte = $recent; texte = (Get-TexteResultatTacheServeur $c) + ', dernière exécution ' + (& $quand $d1) }
        }
    }
    $m = [int]$Tache.manquees
    if ($m -gt 0) { return [ordered]@{ genre = 'retard'; alerte = $true; texte = "$m exécution$(if ($m -gt 1) { 's' }) manquée$(if ($m -gt 1) { 's' })" + $(if ($d1) { ', dernière ' + (& $quand $d1) } else { '' }) } }
    if ($d2 -and [string]$Tache.etat -ne 'Running' -and ($Reference - $d2).TotalMinutes -gt $script:TACHESSRV_RETARD_MIN) {
        return [ordered]@{ genre = 'retard'; alerte = $true; texte = 'devait tourner ' + (& $quand $d2) + ' et ne l''a pas fait' }
    }
    return $null
}

# Toutes les tâches reçues, par adresse : @{ ip -> { source; serveur; recuLe; genere; os; perime; taches[] } }.
# Chaque tâche reçoit son problème (probleme = { genre; alerte; texte } ou $null), jugé à l'heure de l'envoi.
function Read-TachesServeurs {
    param([Parameter(Mandatory)][string]$Dossier, [int]$FraicheurMinutes = $script:TACHESSRV_FRAICHEUR_MIN, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $r = @{}
    if (-not [IO.Directory]::Exists($Dossier)) { return $r }
    foreach ($f in @([IO.Directory]::GetFiles($Dossier, '*.json'))) {
        $j = $null
        try { $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json -DateKind String -ErrorAction Stop } catch {}
        if (-not $j -or -not $j.source) { continue }
        $recu = [datetime]::MinValue
        $lu = [datetime]::TryParse([string]$j.recuLe, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$recu)
        if ($lu) { $recu = $recu.ToLocalTime() }
        $perime = (-not $lu) -or (($Maintenant - $recu).TotalMinutes -gt $FraicheurMinutes)
        $ref = ConvertTo-DateTacheServeur $j.genere; if (-not $ref) { $ref = $(if ($lu) { $recu } else { $Maintenant }) }
        $taches = foreach ($t in @($j.taches)) {
            if (-not $t) { continue }
            $o = [ordered]@{}; foreach ($pr in $t.PSObject.Properties) { $o[$pr.Name] = $pr.Value }
            $o['probleme'] = Get-ProblemeTacheServeur -Tache $t -Reference $ref
            $o['texteResultat'] = Get-TexteResultatTacheServeur $t.resultat
            $o
        }
        $r[[string]$j.source] = [ordered]@{ source = [string]$j.source; serveur = [string]$j.serveur; recuLe = [string]$j.recuLe; genere = [string]$j.genere; os = [string]$j.os; perime = $perime; taches = @($taches) }
    }
    return $r
}

# Le « slug » d'une tâche pour le type de son alerte : « tache-ADRIASauvegardeSQL » (le même calcul que
# Get-AlertesMachine, Collecte.ps1 ; l'arrêt des envois est « taches-envoi »).
function Get-TypeAlerteTacheServeur {
    param($Tache)
    $s = (([string]$Tache.dossier).Trim('\') + [string]$Tache.nom) -replace '[^A-Za-z0-9]', ''
    if ($s.Length -gt 60) { $s = $s.Substring(0, 60) }
    return 'tache-' + $s
}

# Le nom d'une tâche tel qu'on le montre : « \ADRIA\Sauvegarde SQL », ou « Sauvegarde SQL » à la racine.
function Get-NomCompletTacheServeur {
    param($Tache)
    $d = ([string]$Tache.dossier).Trim('\')
    if ($d) { return '\' + $d + '\' + [string]$Tache.nom }
    return [string]$Tache.nom
}
