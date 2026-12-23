# (lot 178, 30/11) LES TÂCHES PLANIFIÉES — « dans les réglages, voir les scripts que tu fais tourner et la crontab, avec la
# dernière fois exécutée et tout ». Réglages › Tâches planifiées (web/taches.js), deux présentations au choix du compte.
#
# Trois familles :
#   · l'HÔTE DOCKER : Phare, dans son conteneur, ne voit ni la crontab ni systemd. Le lecteur root (phare-versions-conteneurs,
#     toutes les deux minutes) en dépose l'inventaire dans donnees/taches-hote.json — les lignes de crontab qui concernent
#     Phare (/etc/cron.d/phare-*, et les lignes « phare » des crontabs d'utilisateur), ses services systemd (phare-*.service),
#     ses scripts — et chaque tâche de l'hôte écrit son compte rendu à chaque passage (donnees/tache-<nom>.json : début, fin,
#     code, message). Un lecteur plus ancien n'en écrit pas : on retombe sur la date des fichiers qu'elles écrivent ;
#   · les SERVEURS DHCP : l'heure du dernier envoi de baux reçu (Dhcp.ps1) ;
#   · PHARE lui-même : ses travaux de fond (relevé, surveillance, GLPI, CERT-FR…), suivis par un observateur en fin de tour
#     (Phare.ps1, $suivreTaches) ; gardés dans donnees/taches-phare.json pour survivre à un redémarrage.

$script:TACHE_RESULTATS = @('ok', 'erreur', 'retard', 'attente', 'inactif', 'inconnu')

# ------------------------------------------------------------------------------------------ la crontab ---
# Une ligne de crontab : « 5 champs + commande », ou « @reboot … ». Trois tâches de Phare sont des boucles maison :
# « a; sleep 15; a; sleep 15; … » chaque minute = toutes les 15 s.
function Get-IntervalleCron {
    # rend l'intervalle attendu entre deux exécutions (TimeSpan), ou $null s'il n'est pas régulier
    param([string]$Planif, [string]$Commande = '')
    $p = ([string]$Planif).Trim() -split '\s+'
    if ($p.Count -lt 5) { return $null }
    if ($Commande -match 'sleep\s+(\d+)' -and $p[0] -eq '*' -and $p[1] -eq '*') { $s = [int]$Matches[1]; if ($s -gt 0 -and $s -lt 60) { return [TimeSpan]::FromSeconds($s) } }
    if ($p[0] -eq '*' -and $p[1] -eq '*') { return [TimeSpan]::FromMinutes(1) }
    if ($p[0] -match '^\*/(\d+)$' -and $p[1] -eq '*') { return [TimeSpan]::FromMinutes([int]$Matches[1]) }
    if ($p[0] -match '^\d+$' -and $p[1] -eq '*') { return [TimeSpan]::FromHours(1) }
    if ($p[0] -match '^\d+$' -and $p[1] -match '^\*/(\d+)$') { return [TimeSpan]::FromHours([int]$Matches[1]) }
    if ($p[0] -match '^\d+$' -and $p[1] -match '^\d+$' -and $p[2] -eq '*' -and $p[3] -eq '*' -and $p[4] -eq '*') { return [TimeSpan]::FromDays(1) }
    if ($p[0] -match '^\d+$' -and $p[1] -match '^\d+$' -and $p[2] -eq '*' -and $p[3] -eq '*' -and $p[4] -match '^\d$') { return [TimeSpan]::FromDays(7) }
    return $null
}

function ConvertTo-PlanifTexte {
    # « 17 */6 * * * » → « toutes les 6 h (à :17) » ; ce qui n'est pas reconnu est rendu tel quel
    param([string]$Planif, [string]$Commande = '')
    $t = ([string]$Planif).Trim()
    switch -Regex ($t) {
        '^@reboot$' { return 'au démarrage du serveur' }
        '^@hourly$' { return 'toutes les heures' }
        '^@(daily|midnight)$' { return 'chaque jour à minuit' }
        '^@weekly$' { return 'chaque semaine' }
    }
    $p = $t -split '\s+'
    if ($p.Count -lt 5) { return $t }
    $jours = @('dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche')
    if ($Commande -match 'sleep\s+(\d+)' -and $p[0] -eq '*' -and $p[1] -eq '*') { return "toutes les $([int]$Matches[1]) s" }
    if ($p[0] -eq '*' -and $p[1] -eq '*' -and $p[2] -eq '*' -and $p[3] -eq '*' -and $p[4] -eq '*') { return 'chaque minute' }
    if ($p[0] -match '^\*/(\d+)$' -and $p[1] -eq '*') { return "toutes les $([int]$Matches[1]) min" }
    if ($p[2] -eq '*' -and $p[3] -eq '*' -and $p[4] -eq '*') {
        if ($p[0] -match '^\d+$' -and $p[1] -eq '*') { return "toutes les heures (à :$('{0:00}' -f [int]$p[0]))" }
        if ($p[0] -match '^\d+$' -and $p[1] -match '^\*/(\d+)$') { return "toutes les $([int]$Matches[1]) h (à :$('{0:00}' -f [int]$p[0]))" }
        if ($p[0] -match '^\d+$' -and $p[1] -match '^\d+$') { return "chaque jour à $('{0:00}:{1:00}' -f [int]$p[1], [int]$p[0])" }
    }
    if ($p[0] -match '^\d+$' -and $p[1] -match '^\d+$' -and $p[2] -eq '*' -and $p[3] -eq '*' -and $p[4] -match '^[0-7]$') { return "chaque $($jours[[int]$p[4]]) à $('{0:00}:{1:00}' -f [int]$p[1], [int]$p[0])" }
    return $t
}

function Test-ChampCron {
    # un champ de crontab (« * », « */6 », « 1,15 », « 8-18 », « 8-18/2 », « 5 ») contient-il la valeur ?
    param([string]$Champ, [int]$Valeur, [int]$Min)
    foreach ($m in ($Champ -split ',')) {
        $pas = 1; $plage = $m
        if ($m -match '^(.+)/(\d+)$') { $plage = $Matches[1]; $pas = [int]$Matches[2]; if ($pas -lt 1) { $pas = 1 } }
        if ($plage -eq '*') { if ((($Valeur - $Min) % $pas) -eq 0) { return $true }; continue }
        if ($plage -match '^(\d+)-(\d+)$') { $a = [int]$Matches[1]; $b = [int]$Matches[2]; if ($Valeur -ge $a -and $Valeur -le $b -and ((($Valeur - $a) % $pas) -eq 0)) { return $true }; continue }
        if ($plage -match '^\d+$' -and [int]$plage -eq $Valeur) { return $true }
    }
    return $false
}

function Get-ProchaineCron {
    # la prochaine exécution d'une ligne de crontab après $Depuis (minute par minute, sur huit jours au plus) ; $null si inconnue
    param([string]$Planif, [string]$Commande = '', [datetime]$Depuis = (Get-Date), [datetime]$Derniere = [datetime]::MinValue)
    $p = ([string]$Planif).Trim() -split '\s+'
    if ($p.Count -lt 5 -or ([string]$Planif).StartsWith('@')) { return $null }
    # la boucle « sleep 15 » : 15 s après la dernière exécution vue, sinon la minute suivante
    $iv = Get-IntervalleCron -Planif $Planif -Commande $Commande
    if ($iv -and $iv.TotalSeconds -lt 60) {
        if ($Derniere -gt [datetime]::MinValue) { $n = $Derniere + $iv; while ($n -le $Depuis) { $n = $n + $iv }; return $n }
        return $Depuis.AddSeconds(60 - $Depuis.Second).AddMilliseconds(-$Depuis.Millisecond)
    }
    $t = $Depuis.AddSeconds(60 - $Depuis.Second).AddMilliseconds(-$Depuis.Millisecond)
    for ($i = 0; $i -lt 11520; $i++) {
        $dow = [int]$t.DayOfWeek
        $okJour = (Test-ChampCron $p[4] $dow 0) -or ($dow -eq 0 -and (Test-ChampCron $p[4] 7 0))
        if ((Test-ChampCron $p[0] $t.Minute 0) -and (Test-ChampCron $p[1] $t.Hour 0) -and (Test-ChampCron $p[2] $t.Day 1) -and (Test-ChampCron $p[3] $t.Month 1) -and $okJour) { return $t }
        $t = $t.AddMinutes(1)
    }
    return $null
}

# ---------------------------------------------------------------------------------------- l'hôte Docker ---
function Read-JsonTache {
    param([string]$Chemin)
    Set-StrictMode -Off
    if (-not [IO.File]::Exists($Chemin)) { return $null }
    try { return [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String -Depth 8 -ErrorAction Stop } catch { return $null }
}

function ConvertTo-DateTache {
    param($Valeur)
    $d = [datetime]::MinValue
    if ($Valeur -is [datetime]) { return $Valeur }
    # (une date sans fuseau reste telle quelle : ToLocalTime la prendrait pour de l'UTC)
    if ([string]$Valeur -and [datetime]::TryParse([string]$Valeur, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$d)) { if ($d.Kind -eq [DateTimeKind]::Utc) { return $d.ToLocalTime() }; return $d }
    return $null
}

# Les tâches de l'hôte, d'après l'inventaire du lecteur root et les comptes rendus des tâches elles-mêmes. Sans inventaire
# (lecteur plus ancien), les tâches connues d'après les fichiers qu'elles écrivent. Rend @{ hote; lu; inventaire (bool);
# taches = @(lignes) }.
function Read-TachesHote {
    # (ADRIA, 09/12) $Cadences : @{ id = secondes } demandées dans la page (Cadences.ps1) — le script les applique à son
    # prochain passage et dit dans son compte rendu ce qu'il applique (cadence, base) ; on attend le plus long des deux
    param([Parameter(Mandatory)][string]$Dossier, [datetime]$Maintenant = (Get-Date), [hashtable]$Cadences = @{})
    Set-StrictMode -Off
    $inv = Read-JsonTache (Join-Path $Dossier 'taches-hote.json')
    $hbListe = Read-JsonTache (Join-Path $Dossier 'tache-phare-conteneurs.json')
    $hbVers = Read-JsonTache (Join-Path $Dossier 'tache-phare-versions-conteneurs.json')
    $liste = Read-JsonTache (Join-Path $Dossier 'conteneurs.json')
    $vers = Read-JsonTache (Join-Path $Dossier 'conteneurs-versions.json')
    $bib = Read-JsonTache (Join-Path $Dossier 'conteneurs-bibliotheques.json')
    $res = [ordered]@{ hote = ''; lu = ''; inventaire = [bool]$inv; taches = [System.Collections.Generic.List[object]]::new(); scripts = [System.Collections.Generic.List[object]]::new() }
    if ($inv) { $res.hote = [string]$inv.hote; $res.lu = [string]$inv.lu } elseif ($liste) { $res.hote = [string]$liste.hote }
    $propre = { param($x, $n) $t = [string]$x; if ($t.Length -gt $n) { $t = $t.Substring(0, $n) }; $t -replace '[\x00-\x1f\x7f]', ' ' }
    # ce que chaque tâche connue écrit, et ce qu'on en dit
    $connues = @(
        @{ cle = 'phare-conteneurs'; motif = 'phare-conteneurs(\.sh)?(\s|;|$)'; nom = 'Liste des conteneurs'; quoi = 'docker ps → donnees/conteneurs.json (vue des conteneurs, alerte si l''un s''arrête)' }
        @{ cle = 'versions-si'; motif = 'phare-versions-conteneurs.*--si-change'; nom = 'Versions et bibliothèques : conteneurs recréés'; quoi = 'relit les seuls conteneurs nouveaux ou recréés (rien quand rien n''a changé)' }
        @{ cle = 'versions'; motif = 'phare-versions-conteneurs(?!.*--si-change)'; nom = 'Versions et bibliothèques : passage complet'; quoi = 'versions des logiciels et bibliothèques de tous les conteneurs → donnees/conteneurs-versions.json, conteneurs-bibliotheques.json' }
    )
    $lignes = @()
    if ($inv) { $lignes = @($inv.taches) }
    else {
        # sans inventaire : les tâches connues, si leurs fichiers existent (planification d'origine)
        if ($liste) { $lignes += [pscustomobject]@{ source = '(inventaire absent)'; utilisateur = ''; planif = '* * * * *'; commande = 'phare-conteneurs.sh; sleep 15; phare-conteneurs.sh; sleep 15; …' } }
        if ($vers) {
            $lignes += [pscustomobject]@{ source = '(inventaire absent)'; utilisateur = 'root'; planif = '17 */6 * * *'; commande = '/usr/local/sbin/phare-versions-conteneurs' }
            $lignes += [pscustomobject]@{ source = '(inventaire absent)'; utilisateur = 'root'; planif = '*/2 * * * *'; commande = '/usr/local/sbin/phare-versions-conteneurs --si-change' }
        }
    }
    foreach ($l in $lignes) {
        $cmd = & $propre $l.commande 300; $pl = & $propre $l.planif 60
        $c = $connues | Where-Object { $cmd -match $_.motif } | Select-Object -First 1
        $t = [ordered]@{ id = 'hote:' + $(if ($c) { $c.cle } else { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes("$pl|$cmd"))).Substring(0, 10).ToLowerInvariant() })
            groupe = 'hote'; nom = $(if ($c) { $c.nom } else { (($cmd -split '\s+')[0] -split '/')[-1] }); quoi = $(if ($c) { $c.quoi } else { '' })
            quand = (ConvertTo-PlanifTexte -Planif $pl -Commande $cmd); planif = $pl; commande = $cmd; source = (& $propre $l.source 120); utilisateur = (& $propre $l.utilisateur 40)
            debut = ''; derniere = ''; dureeMs = $null; resultat = 'inconnu'; message = ''; prochaine = ''; details = [System.Collections.Generic.List[string]]::new() }
        $der = $null; $code = $null; $msg = ''; $hbC = $null
        if ($c -and $c.cle -eq 'phare-conteneurs') {
            if ($hbListe) { $hbC = $hbListe; $der = ConvertTo-DateTache $hbListe.fin; $t.debut = [string]$hbListe.debut; $code = [int]$hbListe.code; $msg = & $propre $hbListe.message 200; if ($hbListe.dureeMs -ne $null) { $t.dureeMs = [int]$hbListe.dureeMs } }
            elseif ($liste) { $der = ConvertTo-DateTache $liste.lu; $code = 0; $msg = "$(@($liste.conteneurs).Count) conteneurs (d'après le fichier écrit)" }
        }
        elseif ($c -and $c.cle -in @('versions', 'versions-si')) {
            $hb = if ($hbVers) { if ($c.cle -eq 'versions') { $hbVers.complet } else { $hbVers.siChange } } else { $null }
            if ($hb) { $hbC = $hb; $der = ConvertTo-DateTache $hb.fin; $t.debut = [string]$hb.debut; $code = [int]$hb.code; $msg = & $propre $hb.message 200; if ($hb.dureeMs -ne $null) { $t.dureeMs = [int]$hb.dureeMs } }
            elseif ($c.cle -eq 'versions' -and $vers) { $der = ConvertTo-DateTache $vers.lu; $code = 0; $msg = "$(@($vers.conteneurs).Count) conteneurs (d'après le fichier écrit)" }
            if ($c.cle -eq 'versions' -and $bib) { $t.details.Add("bibliothèques lues le $((ConvertTo-DateTache $bib.lu).ToString('dd/MM à HH:mm')) dans $(@($bib.conteneurs).Count) conteneurs") }
        }
        if ($der) { $t.derniere = $der.ToString('o') }
        $iv = Get-IntervalleCron -Planif $pl -Commande $cmd
        $pro = Get-ProchaineCron -Planif $pl -Commande $cmd -Depuis $Maintenant -Derniere $(if ($der) { $der } else { [datetime]::MinValue })
        # (ADRIA, 09/12) un script qui suit la fréquence réglée dans Phare le dit dans son compte rendu (cadence, base) : la
        # crontab ne donne plus que son rythme de base ; on attend la plus longue de la fréquence appliquée et de la demandée
        if ($hbC -and $null -ne $hbC.cadence -and [int]$hbC.cadence -gt 0) {
            $t.cadenceAppliquee = [int]$hbC.cadence; $t.cadenceBase = [int]$hbC.base
            $cv = [int]$hbC.cadence; $dem = $Cadences[[string]$t.id]; if ($dem -and [int]$dem -gt $cv) { $cv = [int]$dem }
            $iv = [TimeSpan]::FromSeconds($cv)
            if ($der) { $p2 = $der.AddSeconds($cv); if (-not $pro -or $p2 -gt $pro) { $pro = $p2 } }
        }
        if ($pro) { $t.prochaine = $pro.ToString('o') }
        if ($null -ne $code -and $code -ne 0) { $t.resultat = 'erreur'; $t.message = $(if ($msg) { $msg } else { "code $code" }) }
        elseif ($der -and $iv -and ($Maintenant - $der).TotalSeconds -gt ($iv.TotalSeconds * 2.5 + 90)) { $t.resultat = 'retard'; $t.message = "pas d'exécution vue depuis le $($der.ToString('dd/MM à HH:mm'))" + $(if ($msg) { " — dernière : $msg" } else { '' }) }
        elseif ($der) { $t.resultat = 'ok'; $t.message = $msg }
        else { $t.resultat = 'inconnu'; $t.message = $(if ($c) { 'aucun compte rendu : le lecteur du serveur est à réinstaller (outils/conteneurs)' } else { 'tâche de l''hôte sans compte rendu' }) }
        $res.taches.Add($t)
    }
    foreach ($s in @($inv.services)) {
        if (-not $s) { continue }
        $actif = [string]$s.actif -eq 'active'
        $nom = & $propre $s.nom 80
        $nomSvc = if ($s.description) { (& $propre $s.description 120) -replace '^Phare\s*:\s*', '' } else { $nom }
        if ($nomSvc) { $nomSvc = $nomSvc.Substring(0, 1).ToUpperInvariant() + $nomSvc.Substring(1) }
        $t = [ordered]@{ id = 'hote:svc:' + $nom; groupe = 'hote'; nom = $nomSvc; quoi = "service systemd $nom"
            quand = $(if ([string]$s.demarrage -eq 'enabled') { 'au démarrage du serveur' } else { 'pas lancé au démarrage' }); planif = 'systemd'; commande = $nom; source = '/etc/systemd/system/' + $nom; utilisateur = 'root'
            debut = ''; derniere = ''; dureeMs = $null; resultat = $(if ($actif) { 'ok' } else { 'erreur' }); message = ''; prochaine = ''; details = [System.Collections.Generic.List[string]]::new() }
        $dep = ConvertTo-DateTache $s.depuis
        if ($dep) { $t.derniere = $dep.ToString('o') }
        $t.message = $(if ($actif) { 'actif' + $(if ($dep) { " depuis le $($dep.ToString('dd/MM/yyyy à HH:mm'))" } else { '' }) } else { "inactif ($([string]$s.actif))" })
        if ([string]$s.demarrage -ne 'enabled') { $t.details.Add("au démarrage : $([string]$s.demarrage)") }
        $res.taches.Add($t)
    }
    foreach ($sc in @($inv.scripts)) {
        if (-not $sc) { continue }
        $d = ConvertTo-DateTache $sc.modifie
        $res.scripts.Add([ordered]@{ chemin = (& $propre $sc.chemin 200); taille = [long]$sc.taille; modifie = $(if ($d) { $d.ToString('o') } else { '' }) })
    }
    return $res
}

# ------------------------------------------------------------------------------------- les serveurs DHCP ---
function Get-TachesDhcp {
    param($Baux, [int]$FraicheurMinutes = 120)
    Set-StrictMode -Off
    $l = [System.Collections.Generic.List[object]]::new()
    $quoi = 'baux DHCP envoyés à Phare (noms et adresses MAC des appareils) — outils/dhcp sur le serveur DHCP'
    if (-not $Baux -or -not @($Baux.serveurs).Count) {
        $l.Add([ordered]@{ id = 'dhcp:aucun'; groupe = 'dhcp'; nom = 'Envoi des baux DHCP'; quoi = $quoi; quand = 'toutes les 15 min'; planif = 'tâche planifiée Windows'; commande = 'Phare-Baux-DHCP.ps1'; source = ''; utilisateur = ''
                debut = ''; derniere = ''; dureeMs = $null; resultat = 'attente'; message = 'aucun envoi reçu : le script n''est pas installé sur un serveur DHCP (facultatif)'; prochaine = ''; details = @() })
        return , $l.ToArray()
    }
    foreach ($s in @($Baux.serveurs)) {
        $d = ConvertTo-DateTache $s.recuLe
        $l.Add([ordered]@{ id = 'dhcp:' + [string]$s.serveur; groupe = 'dhcp'; nom = "Baux DHCP de $([string]$s.serveur)"; quoi = $quoi; quand = 'toutes les 15 min'; planif = 'tâche planifiée Windows'; commande = 'Phare-Baux-DHCP.ps1'; source = [string]$s.serveur; utilisateur = ''
                debut = ''; derniere = $(if ($d) { $d.ToString('o') } else { '' }); dureeMs = $null
                resultat = $(if ($s.erreur) { 'erreur' } elseif ($s.perime) { 'retard' } else { 'ok' })
                message = $(if ($s.erreur) { [string]$s.erreur } elseif ($s.perime) { "rien reçu depuis plus de $FraicheurMinutes min" } else { "$([int]$s.baux) baux" })
                prochaine = $(if ($d) { $d.AddMinutes(15).ToString('o') } else { '' }); details = @() })
    }
    return , $l.ToArray()
}

# ------------------------------------------------------------------------- les travaux de Phare (registre) ---
function New-EtatTache { [ordered]@{ debut = ''; fin = ''; dureeMs = $null; resultat = ''; message = ''; n = 0; enCours = $false; echeance = ''; prochaine = ''; derniereErreur = ''; derniereErreurLe = '' } }

function Read-RegistreTaches {
    param([Parameter(Mandatory)][string]$Chemin)
    Set-StrictMode -Off
    $r = @{}
    $j = Read-JsonTache $Chemin
    if ($j) {
        foreach ($p in $j.PSObject.Properties) {
            if ([string]$p.Name -notmatch '^[a-z0-9-]{1,32}$') { continue }
            $e = New-EtatTache
            foreach ($k in 'debut', 'fin', 'resultat', 'message', 'derniereErreur', 'derniereErreurLe') { $e[$k] = [string]$p.Value.$k }
            if ($null -ne $p.Value.dureeMs) { $e.dureeMs = [long]$p.Value.dureeMs }
            $e.n = 0   # le compte repart au démarrage
            $r[[string]$p.Name] = $e
        }
    }
    return $r
}

function Save-RegistreTaches {
    param([Parameter(Mandatory)][string]$Chemin, [Parameter(Mandatory)][hashtable]$Registre)
    $o = [ordered]@{}
    foreach ($k in @($Registre.Keys | Sort-Object)) {
        $e = $Registre[$k]
        $o[$k] = [ordered]@{ debut = $e.debut; fin = $e.fin; dureeMs = $e.dureeMs; resultat = $e.resultat; message = $e.message; derniereErreur = $e.derniereErreur; derniereErreurLe = $e.derniereErreurLe }
    }
    [IO.File]::WriteAllText("$Chemin.tmp", (ConvertTo-Json -InputObject $o -Depth 4 -Compress))
    [IO.File]::Move("$Chemin.tmp", $Chemin, $true)
}

# Un travail de Phare terminé : sa durée, son résultat (une erreur rapportée, ou le délai dépassé)
function Complete-EtatTache {
    param([Parameter(Mandatory)]$Etat, [datetime]$Fin = (Get-Date), [string]$Erreur = '', [string]$Message = '')
    $Etat.enCours = $false
    $Etat.fin = $Fin.ToString('o')
    $d = ConvertTo-DateTache $Etat.debut
    $Etat.dureeMs = $(if ($d) { [long][math]::Max(0, ($Fin - $d).TotalMilliseconds) } else { $null })
    $ech = ConvertTo-DateTache $Etat.echeance
    if (-not $Erreur -and $ech -and $Fin -gt $ech.AddSeconds(5)) { $Erreur = 'arrêté : délai dépassé' }
    if ($Erreur) { $Etat.resultat = 'erreur'; $Etat.message = $Erreur; $Etat.derniereErreur = $Erreur; $Etat.derniereErreurLe = $Etat.fin }
    else { $Etat.resultat = 'ok'; $Etat.message = $Message }
    $Etat.echeance = ''
    $Etat.n = [int]$Etat.n + 1
}

# Les lignes des travaux de Phare pour la page : définitions (nom, quoi, quand, actif) + registre
function Get-TachesPhare {
    param([Parameter(Mandatory)]$Definitions, [Parameter(Mandatory)][hashtable]$Registre, [datetime]$Maintenant = (Get-Date), [string]$DemarreLe = '')
    Set-StrictMode -Off
    $l = [System.Collections.Generic.List[object]]::new()
    foreach ($d in $Definitions) {
        $e = $Registre[$d.id]; if (-not $e) { $e = New-EtatTache }
        $res = [string]$e.resultat; $msg = [string]$e.message
        if (-not $d.actif) { $res = 'inactif'; $msg = $(if ($d.pourquoi) { [string]$d.pourquoi } else { 'non réglé' }) }
        elseif ($e.enCours) { $res = $(if ($res) { $res } else { 'attente' }) }
        elseif (-not $e.fin) { $res = 'attente'; $msg = 'pas encore passé depuis le démarrage de Phare' + $(if ($DemarreLe) { " ($((ConvertTo-DateTache $DemarreLe).ToString('dd/MM à HH:mm')))" } else { '' }) }
        $details = [System.Collections.Generic.List[string]]::new()
        if ($e.derniereErreur -and $res -ne 'erreur') { $de = ConvertTo-DateTache $e.derniereErreurLe; $details.Add("dernière erreur$(if ($de) { ' le ' + $de.ToString('dd/MM à HH:mm') }) : $($e.derniereErreur)") }
        if ([int]$e.n) { $details.Add("$([int]$e.n) passage$(if ([int]$e.n -gt 1) { 's' }) depuis le démarrage de Phare") }
        $l.Add([ordered]@{ id = 'phare:' + $d.id; groupe = 'phare'; nom = [string]$d.nom; quoi = [string]$d.quoi; quand = [string]$d.quand; planif = ''; commande = ''; source = 'Phare'; utilisateur = ''
                debut = [string]$e.debut; derniere = [string]$e.fin; dureeMs = $e.dureeMs; resultat = $res; message = $msg; prochaine = $(if ($d.actif) { [string]$e.prochaine } else { '' }); enCours = [bool]$e.enCours; details = $details.ToArray()
                # (lot 277) les boutons que la tâche propose (le certificat du contrôleur UniFi à accepter)
                actions = @(if (($d -is [System.Collections.IDictionary] -and $d.Contains('actions')) -or ($d -isnot [System.Collections.IDictionary] -and $d.PSObject.Properties['actions'])) { @($d.actions) | Where-Object { $_ } }) })
    }
    return , $l.ToArray()
}

# LE BILAN de la page : trois groupes, dans l'ordre ; les comptes par résultat pour le menu des Réglages
function Get-BilanTaches {
    param($Hote, $Dhcp, $Phare, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $groupes = [System.Collections.Generic.List[object]]::new()
    $nomHote = if ($Hote -and $Hote.hote) { [string]$Hote.hote } else { '' }
    $groupes.Add([ordered]@{ id = 'hote'; nom = 'Hôte Docker' + $(if ($nomHote) { " ($nomHote)" } else { '' }); note = $(if ($Hote -and -not $Hote.inventaire) { 'Crontab non lue : le lecteur du serveur est à réinstaller (sudo sh outils/conteneurs/installer-versions-conteneurs.sh) — en attendant, d''après les fichiers que les tâches écrivent.' } elseif ($Hote -and $Hote.lu) { "Crontab et services lus le $((ConvertTo-DateTache $Hote.lu).ToString('dd/MM à HH:mm')) par le lecteur du serveur." } else { '' })
            # (lot 277) @( … ) et non $( … ) : « $( @(x) ) » rend l'élément SEUL quand il n'y en a qu'un — une tâche unique partait
            # en objet dans le JSON, et la page des tâches s'arrêtait sous son en-tête (vu sur la démonstration, 11/12)
            taches = @(if ($Hote) { $Hote.taches }); scripts = @(if ($Hote) { $Hote.scripts }) })
    $groupes.Add([ordered]@{ id = 'dhcp'; nom = 'Serveurs DHCP'; note = ''; taches = @($Dhcp); scripts = @() })
    $groupes.Add([ordered]@{ id = 'phare'; nom = 'Phare'; note = 'Les travaux de fond de Phare, dans son conteneur.'; taches = @($Phare); scripts = @() })
    $compte = [ordered]@{ total = 0; ok = 0; erreur = 0; retard = 0; attente = 0; inactif = 0; inconnu = 0 }
    foreach ($g in $groupes) { foreach ($t in @($g.taches)) { $compte.total++; $r = [string]$t.resultat; if ($compte.Contains($r)) { $compte[$r]++ } } }
    return [ordered]@{ lu = $Maintenant.ToString('o'); compte = $compte; groupes = $groupes.ToArray() }
}
