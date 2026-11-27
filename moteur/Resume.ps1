# Le résumé du matin (05/11).
#
# Ce qui s'est passé depuis la veille au soir, envoyé chaque matin par courriel
# ou dans Teams. Le routeur de DITEP Ancrage Foyer Ploujean tombait chaque nuit
# de minuit à sept heures sans que personne le sache : la télé dort la nuit, et
# aucune notification n'était active. Un message par matin, pas un par alerte.
#
# Les alertes en temps réel restent ce qu'elles sont (courriel.actif,
# teams.actif) : le résumé n'emprunte que le relais de courriel ou le canal.

# Début de la « nuit » : 19 h la veille, comme la télé — ou le dernier soir d'un
# jour de résumé (le lundi, vendredi 19 h : le week-end compris).
function Get-DebutNuit {
    param([datetime]$Maintenant = (Get-Date), [int[]]$Jours = @(1, 2, 3, 4, 5), [string]$Soir = '19:00')
    $hs = [TimeSpan]::Parse($Soir)
    for ($k = 1; $k -le 7; $k++) {
        $j = $Maintenant.Date.AddDays(-$k)
        $iso = [int]$j.DayOfWeek; if ($iso -eq 0) { $iso = 7 }
        if ($Jours -contains $iso) { return ($j + $hs) }
    }
    return ($Maintenant.Date.AddDays(-1) + $hs)
}

# (lot 161, « la nuit qui va de 19h00 à 13h52 ? elle dure longtemps la nuit ») Fin de la « nuit » : l'heure du résumé,
# même quand on l'affiche ou l'essaie l'après-midi ; avant cette heure, maintenant.
function Get-FinNuit {
    param([datetime]$Maintenant = (Get-Date), [TimeSpan]$Heure = [TimeSpan]::new(7, 45, 0))
    $h = $Maintenant.Date + $Heure
    if ($Maintenant -gt $h) { return $h }
    return $Maintenant
}

# (lot 161) le problème seul, sans la consigne « → corriger : … » (elle reste dans Phare) — comme problemeCourt de la page
function Get-ProblemeCourt {
    param([string]$Raison)
    return (@(([string]$Raison) -split ' · ' | ForEach-Object { (($_ -split ' → corriger')[0] -replace '\s+—\s+pas par \S+.*$', '' -replace '\s*;\s*suivies\s*:.*$', '').Trim() }) -join ' · ')
}

# Ce que dit le journal entre -Debut et -Fin, et ce qui est ouvert en ce moment.
# -Alertes : les alertes publiées ; -Recurrents, -Prises : etat.recurrents et
# etat.prisesPostes ; -Sites : adresse -> site (le journal ne le note pas).
# (lot 161, « dedans il y a tout et rien, pas juste ce qui s'est passé la nuit ») : seulement ce qui a COMMENCÉ pendant
# la nuit — un problème ouvert la veille est déjà connu. Leur fin est lue jusqu'à maintenant (un incident de 03:00 refermé
# à 09:00 se lit « 03:00 → 09:00 », pas « en cours ») ; « maintenant » : les alertes encore ouvertes apparues la nuit.
function Get-ResumeNuit {
    param(
        [Parameter(Mandatory)][string]$CheminJournal,
        [Parameter(Mandatory)][datetime]$Debut, [datetime]$Fin = (Get-Date),
        $Alertes = @(), $Recurrents = @(), $Prises = @(), [hashtable]$Sites = @{}
    )
    Set-StrictMode -Off
    $lireD = { param($s) if ($s -is [datetime]) { return $s }; try { [datetime]::Parse([string]$s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind) } catch { $null } }
    $lignes = @()
    if ([IO.File]::Exists($CheminJournal)) { $lignes = [IO.File]::ReadAllLines($CheminJournal) }
    # le journal s'écrit dans l'ordre : on remonte jusqu'au début de la fenêtre
    $i0 = $lignes.Count
    for ($i = $lignes.Count - 1; $i -ge 0; $i--) {
        $m = [regex]::Match($lignes[$i], '"date":"([^"]+)"')
        if ($m.Success) { $dl = & $lireD $m.Groups[1].Value; if ($dl -and $dl -lt $Debut) { break } }
        $i0 = $i
    }
    $parId = @{}
    $incidents = [System.Collections.Generic.List[object]]::new()
    for ($i = $i0; $i -lt $lignes.Count; $i++) {
        $l = $lignes[$i]
        if (-not $l.Contains('"categorie":"Alerte"')) { continue }
        $e = $null; try { $e = $l | ConvertFrom-Json } catch { continue }
        $de = & $lireD $e.date
        $id = [string]$e.id
        if (-not $de -or -not $id) { continue }
        $vers = [string]$e.vers
        $site = if ($e.cible -and $Sites.ContainsKey([string]$e.cible)) { [string]$Sites[[string]$e.cible] } else { '' }
        if (-not $e.de -and $vers -in @('alerte', 'critique')) {
            # (lot 161) seulement ce qui a commencé PENDANT la nuit ; après sa fin, plus rien ne s'ouvre
            if ($de -lt $Debut -or $de -gt $Fin) { continue }
            $inc = [ordered]@{
                id = $id; nom = ([string]$e.libelle -split ' : ')[0]; cible = [string]$e.cible; site = $site; raison = [string]$e.raison; gravite = $vers
                debut = $de; fin = $null; duree = ''; enCours = $true; prisEnCharge = ([string]$e.libelle -like '*(déjà prise en charge)')
            }
            $parId[$id] = $inc; $incidents.Add($inc)
        }
        elseif ($vers -eq 'ok') {
            # refermé : pendant la nuit ou après (lu jusqu'à maintenant) ; ce qui s'était ouvert avant la nuit n'est pas repris
            $duree = if ([string]$e.libelle -match 'rétabli après (.+)$') { $Matches[1] } else { '' }
            if ($parId.ContainsKey($id) -and $parId[$id].enCours) { $x = $parId[$id]; $x.fin = $de; $x.duree = $duree; $x.enCours = $false }
        }
        elseif ($vers -eq 'critique' -and $parId.ContainsKey($id) -and $parId[$id].enCours -and $de -le $Fin) { $parId[$id].gravite = 'critique' }   # aggravation
    }
    # (lot 161) apparu la nuit : une alerte encore ouverte dont le début tombe dans la nuit — sans ce qui est pris en charge,
    # en silence ou « de fond »
    $delaNuit = { param($a) $d = & $lireD $a.depuis; return [bool]($d -and $d -ge $Debut -and $d -le $Fin) }
    $vives = @(@($Alertes) | Where-Object { $_ -and -not $_.acquitte -and -not $_.silence -and -not $_.fond -and (& $delaNuit $_) } |
            Sort-Object @{ Expression = { if ([string]$_.gravite -eq 'critique') { 0 } else { 1 } } }, @{ Expression = { [string]$_.depuis } })
    return [ordered]@{
        debut = $Debut; fin = $Fin
        incidents = @($incidents)
        maintenant = @($vives | ForEach-Object { [ordered]@{ nom = [string]$_.cibleNom; site = [string]$_.cibleSite; raison = [string]$_.raison; gravite = [string]$_.gravite; depuis = [string]$_.depuis; retours = $_.retours } })
        prisesEnCharge = @(@($Alertes) | Where-Object { $_ -and $_.acquitte -and (& $delaNuit $_) }).Count
        recurrents = @(@($Recurrents) | Where-Object { $_ } | Select-Object -First 3)
        prises = @(@($Prises) | Where-Object { $_ } | Sort-Object { [int]$_.fois } -Descending | Select-Object -First 3)
        nbPrises = @(@($Prises) | Where-Object { $_ }).Count
    }
}

# Le résumé mis en forme : @{ sujet; corps (texte du courriel); carte (JSON Teams) }.
function Format-ResumeMatin {
    param([Parameter(Mandatory)]$Resume, [string]$Organisation = '', [string]$Adresse = '')
    Set-StrictMode -Off
    $jours = @('dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi')
    $mois = @('', 'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre')
    $d0 = [datetime]$Resume.debut; $d1 = [datetime]$Resume.fin
    $weekEnd = ($d1 - $d0).TotalHours -gt 30
    $nuit = if ($weekEnd) { 'ce week-end' } else { 'cette nuit' }
    $moisDebut = if ($d0.Month -ne $d1.Month) { " $($mois[$d0.Month])" } else { '' }
    $periode = "$(if ($weekEnd) { 'Du' } else { 'Nuit du' }) $($jours[[int]$d0.DayOfWeek]) $($d0.Day)$moisDebut au $($jours[[int]$d1.DayOfWeek]) $($d1.Day) $($mois[$d1.Month]) ($($d0.ToString('HH:mm')) → $($d1.ToString('HH:mm')))"
    # « 07:12 » le jour du résumé, « ven. 22:58 » avant
    $quand = { param($d) if ($null -eq $d) { return 'avant' }; $d = [datetime]$d; if ($d.Date -eq $d1.Date) { return $d.ToString('HH:mm') }; return $jours[[int]$d.DayOfWeek].Substring(0, 3) + '. ' + $d.ToString('HH:mm') }
    # (un « site » qui n'est qu'un sous-réseau, la zone des serveurs, n'apprend rien)
    $qui = { param($nom, $site) $n = [string]$nom; if ($site -and $site -notmatch '^\d+(\.\d+){3}/\d+$' -and $n -notlike "*$site*") { "$n ($site)" } else { $n } }
    $inc = @($Resume.incidents); $vives = @($Resume.maintenant)
    $nbCrit = @($vives | Where-Object { $_.gravite -eq 'critique' }).Count
    # (lot 161) le sujet ne parle que de la nuit
    $sujet = if ($nbCrit) { "[Phare] $nbCrit critique$(if ($nbCrit -gt 1) { 's' }) apparue$(if ($nbCrit -gt 1) { 's' }) $nuit, encore en cours" }
             elseif ($vives.Count) { "[Phare] $($vives.Count) alerte$(if ($vives.Count -gt 1) { 's' }) apparue$(if ($vives.Count -gt 1) { 's' }) $nuit, encore en cours" }
             elseif ($inc.Count) { "[Phare] $($inc.Count) incident$(if ($inc.Count -gt 1) { 's' }) $nuit, $(if ($inc.Count -gt 1) { 'tous rétablis' } else { 'rétabli' })" }
             else { "[Phare] $(if ($weekEnd) { 'Week-end calme' } else { 'Nuit calme' })" }
    if ($Organisation) { $sujet += " — $Organisation" }

    $l = [System.Collections.Generic.List[string]]::new()
    $blocs = [System.Collections.Generic.List[object]]::new()   # pour la carte Teams : @{ titre; lignes }
    $l.Add("Phare — $periode"); $l.Add('')
    # (lot 161) encore en cours, apparu pendant la nuit (ce qui date de la veille est déjà connu)
    $lv = [System.Collections.Generic.List[string]]::new()
    foreach ($v in ($vives | Select-Object -First 15)) {
        $mot = if ($v.gravite -eq 'critique') { 'CRITIQUE' } else { 'alerte  ' }
        $dep = if ($v.depuis) { " — depuis $(& $quand $v.depuis)" } else { '' }
        $rt = if ([int]$v.retours -ge 3) { " ($($v.retours) fois en 7 jours)" } else { '' }
        $lv.Add("$mot  $(& $qui $v.nom $v.site) — $(Get-ProblemeCourt $v.raison)$dep$rt")
    }
    if ($vives.Count -gt 15) { $lv.Add("… et $($vives.Count - 15) autre(s)") }
    $pc = [int]$Resume.prisesEnCharge
    if (-not $vives.Count) { $lv.Add("Rien de ce qui est apparu $nuit n'est encore en cours.$(if ($pc) { " ($pc alerte$(if ($pc -gt 1) { 's' }) de la nuit prise$(if ($pc -gt 1) { 's' }) en charge.)" })") }
    elseif ($pc) { $lv.Add("(+ $pc alerte$(if ($pc -gt 1) { 's' }) de la nuit prise$(if ($pc -gt 1) { 's' }) en charge)") }
    $blocs.Add(@{ titre = "APPARU $($nuit.ToUpper()), ENCORE EN COURS"; lignes = $lv })
    # la nuit, (lot 161) regroupée par problème : « 6 fois entre 01:12 et 04:45 » plutôt que six lignes
    $ln = [System.Collections.Generic.List[string]]::new()
    $groupes = [ordered]@{}
    foreach ($x in @($inc | Sort-Object { [datetime]$_.debut })) { $k = [string]$x.id; if (-not $groupes.Contains($k)) { $groupes[$k] = [System.Collections.Generic.List[object]]::new() }; $groupes[$k].Add($x) }
    # le critique d'abord (une liaison de site coupée huit heures), puis dans l'ordre de la nuit
    $tries = @($groupes.Values | Sort-Object @{ Expression = { if (@($_ | Where-Object { $_.gravite -eq 'critique' }).Count) { 0 } else { 1 } } }, @{ Expression = { [datetime]$_[0].debut } })
    foreach ($g in ($tries | Select-Object -First 15)) {
        $x = $g[0]; $der = $g[$g.Count - 1]
        $crit = [bool]@($g | Where-Object { $_.gravite -eq 'critique' }).Count
        $mot = if ($crit) { 'CRITIQUE' } else { 'alerte' }
        $pris = [bool]@($g | Where-Object { $_.prisEnCharge }).Count
        if ($g.Count -eq 1) {
            $dq = & $quand $x.debut; $fq = & $quand $x.fin
            $duree = if ($x.duree) { " ($($x.duree))" } else { '' }
            # (une alerte se note à sa confirmation : ouverte et refermée dans la même minute, on ne le répète pas)
            $plage = if ($x.enCours) { "$dq → en cours" } elseif ($dq -eq $fq) { "$fq$duree" } else { "$dq → $fq$duree" }
        }
        else {
            $plage = "$($g.Count) fois entre $(& $quand $x.debut) et $(& $quand $der.debut)$(if ($der.enCours) { ', encore en cours' })"
        }
        $ln.Add("$plage  $(& $qui $x.nom $x.site) — $(Get-ProblemeCourt $x.raison) [$mot$(if ($pris) { ', déjà pris en charge' })]")
    }
    if ($tries.Count -gt 15) { $ln.Add("… et $($tries.Count - 15) autre(s) : onglet Alertes > Historique et disponibilité") }
    if (-not $tries.Count) { $ln.Add('Aucun incident.') }
    $titreN = if ($tries.Count -lt $inc.Count) { "$($nuit.ToUpper()) : $($tries.Count) PROBLÈME$(if ($tries.Count -gt 1) { 'S' }), $($inc.Count) INCIDENTS" } else { "$($nuit.ToUpper()) : $($inc.Count) INCIDENT$(if ($inc.Count -gt 1) { 'S' })" }
    $blocs.Add(@{ titre = $titreN; lignes = $ln })
    # ce qui revient, les prises de postes
    if (@($Resume.recurrents).Count) {
        $lr = [System.Collections.Generic.List[string]]::new()
        foreach ($r in $Resume.recurrents) { $lr.Add("$($r.fois) fois  $(& $qui $r.nom $r.site) — $(Get-ProblemeCourt $r.raison)") }
        $blocs.Add(@{ titre = 'REVIENT SOUVENT (7 JOURS)'; lignes = $lr })
    }
    if ([int]$Resume.nbPrises) {
        $lp = [System.Collections.Generic.List[string]]::new()
        foreach ($p in $Resume.prises) {
            $nomsP = @(@($p.machines) | ForEach-Object { [string]$_.nom }) -join ', '
            $quoi = [string]$p.raison -replace '^Port \S+( \([^)]*\))? ?:? ?', '' -replace ' — câble.*$', '' -replace ' : appareil débranché.*$', ''
            $lp.Add("$(if ($nomsP) { $nomsP } else { 'appareil inconnu' }) ($($p.switch) port $($p.port)) : $quoi")
        }
        if ([int]$Resume.nbPrises -gt @($Resume.prises).Count) { $lp.Add("… et $([int]$Resume.nbPrises - @($Resume.prises).Count) autre(s)") }
        $blocs.Add(@{ titre = "PRISES DE POSTES INSTABLES : $($Resume.nbPrises)"; lignes = $lp })
    }
    foreach ($b in $blocs) { $l.Add($b.titre); foreach ($x in $b.lignes) { $l.Add("  $x") }; $l.Add('') }
    if ($Adresse) { $l.Add("Le détail : $Adresse") }
    $l.Add('Résumé envoyé chaque matin par Phare. Les alertes en temps réel ne passent pas par ce message.')
    $corps = $l -join [Environment]::NewLine

    # la carte Teams : les mêmes blocs
    $corpsCarte = [System.Collections.Generic.List[object]]::new()
    $corpsCarte.Add([ordered]@{ type = 'TextBlock'; text = ($sujet -replace '^\[Phare\] ', 'Phare — '); weight = 'Bolder'; size = 'Medium'; wrap = $true })
    $corpsCarte.Add([ordered]@{ type = 'TextBlock'; text = $periode; isSubtle = $true; spacing = 'None'; wrap = $true })
    foreach ($b in $blocs) {
        $corpsCarte.Add([ordered]@{ type = 'TextBlock'; text = $b.titre; weight = 'Bolder'; spacing = 'Medium'; wrap = $true })
        foreach ($x in $b.lignes) {
            $coul = if ($x -like 'CRITIQUE*' -or $x -like '*[[]CRITIQUE*') { 'Attention' } else { 'Default' }
            $corpsCarte.Add([ordered]@{ type = 'TextBlock'; text = $x; wrap = $true; spacing = 'None'; color = $coul })
        }
    }
    $carte = [ordered]@{ '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'; type = 'AdaptiveCard'; version = '1.4'; body = @($corpsCarte) }
    if ($Adresse) { $carte.actions = @([ordered]@{ type = 'Action.OpenUrl'; title = 'Ouvrir Phare'; url = $Adresse }) }
    $msg = [ordered]@{ type = 'message'; attachments = @([ordered]@{ contentType = 'application/vnd.microsoft.card.adaptive'; contentUrl = $null; content = $carte }) }
    return @{ sujet = $sujet; corps = $corps; carte = ($msg | ConvertTo-Json -Depth 12 -Compress) }
}
