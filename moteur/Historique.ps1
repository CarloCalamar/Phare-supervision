# Séries temporelles des métriques : « comment ce disque s'est-il rempli depuis
# une semaine », « la charge processeur monte-t-elle ? ». Sans historique, Phare
# ne montrait qu'un instantané, incapable de distinguer un pic d'une dérive.
#
# UN FICHIER PAR MACHINE : donnees\historique\<ip>.csv, sans en-tête, en ajout
# seul. Colonnes séparées par « ; », une valeur inconnue est une chaîne vide :
#   0  t   horodatage epoch, en SECONDES UTC. Jamais une date formatée : le
#          formatage de date a déjà coûté ici un décalage silencieux de 148 jours
#          (voir ConvertTo-DateLue dans Collecte.ps1).
#   1  r   mémoire utilisée, %
#   2  c   processeur, %
#   3  d   remplissage du volume le plus plein, %
#   4  dl  lettre de ce volume
#   5  p   ports actifs (équipement réseau)
#   6  u   uptime, en secondes
#   7  b   onduleur : charge de la batterie, %
#   8  a   onduleur : autonomie restante, minutes
#   9  o   onduleur : charge en sortie, %
#  10  s   onduleur : sur batterie (1) ou sur secteur (0)
#  11  v   onduleur : tension d'entrée, V
#  12  tb  onduleur : température de la batterie, °C
#  13  l   latence moyenne du ping sur la fenêtre, ms
#  14  g   gigue (écart entre le ping le plus lent et le plus rapide), ms
#  15  pp  pertes de paquets, %
#  16  di  switch : débit entrant de l'uplink, kbit/s
#  17  do  switch : débit sortant de l'uplink, kbit/s
#  18  eh  switch : erreurs d'entrée, toutes interfaces, par heure
#  19  pw  switch : puissance PoE consommée, W
#  20  pg  imprimante : compteur de pages (cumul depuis la fabrication)
#  21  cb  imprimante : consommable le plus bas (place restante pour un bac
#          de récupération), %
#  22  vol remplissage de CHAQUE volume, « C=45|D=80 » (06/11 : la colonne 3
#          ne garde que le plus plein — sur un serveur dont D: est à 80 %, C:
#          n'avait aucune courbe). Texte : le ré-échantillonnage et la
#          compaction en gardent la première valeur du paquet, ce qui suffit
#          pour un remplissage qui bouge lentement.
#  23  cs  imprimante : CHAQUE consommable, « Noir=95|Cyan=83|Tambour noir=70 »
#          (lot 142, « faudrait avoir le graph de chaque consommable, pas juste
#          le plus bas ») ; texte, comme la colonne 22. Noms sans « ; | = ».
#  24  cl  switch UniFi : clients connectés (lot 142). Les switchs UniFi
#          écrivent aussi, depuis le lot 142, mémoire (1), processeur (2),
#          ports actifs (5), uptime (6) et leur température (12).
#  25  sa  borne UniFi : satisfaction des clients, % (lot 146, « historique
#          Wi-Fi par borne : clients, satisfaction ») ; ses clients en 24, et
#          mémoire, processeur, uptime comme les switchs.
#  26  oc  borne UniFi : occupation du canal par bande, % — « ng=45|na=12|6e=3 »
#          (ng 2,4 GHz, na 5 GHz, 6e 6 GHz) ; texte, comme la colonne 22.
#  27  cb  borne UniFi : clients par bande — « ng=12|na=30 » ; texte.
#
# Le CSV plutôt que le JSON : à 288 points par jour et par machine, l'analyse
# d'une ligne doit coûter un `-split`, pas un ConvertFrom-Json.
#
# LES COLONNES S'AJOUTENT TOUJOURS À LA FIN. Les fichiers déjà écrits ont moins
# de champs ; la lecture les traite comme des valeurs inconnues. Insérer une
# colonne au milieu décalerait silencieusement tout l'historique existant.

$script:HISTO_COLONNES = 28

# Comment résumer une colonne quand on regroupe plusieurs points en un seul
# (ré-échantillonnage pour le tracé, et compaction sur le disque).
#
# La moyenne convient à une grandeur continue, mais elle EFFACE les incidents :
# une coupure de courant d'une heure, moyennée sur la journée, rend 0,04 — qui
# s'arrondit à zéro. La panne disparaîtrait de l'historique au bout de 30 jours,
# exactement quand on cherche à savoir si elle s'était déjà produite.
# On retient donc le PIRE cas pour ce qui décrit un incident.
$script:HISTO_AGREGAT = @{
    7  = 'min'   # charge batterie : la plus basse atteinte
    8  = 'min'   # autonomie : la plus courte
    9  = 'max'   # charge en sortie : la plus forte
    10 = 'max'   # sur batterie : une seule fois suffit à le retenir
    12 = 'max'   # température : la plus élevée
    14 = 'max'   # gigue : la pire fenêtre
    15 = 'max'   # pertes : idem — une coupure de dix minutes ne doit pas disparaître
    16 = 'max'   # débit : la pointe, c'est elle qui sature
    17 = 'max'
    18 = 'max'   # erreurs : la pire heure
    19 = 'max'   # PoE : la plus forte consommation
    20 = 'max'   # pages : un compteur qui ne fait que croître ; le max est sa valeur en fin de période
    21 = 'min'   # consommable le plus bas : le toner tombé à 0 % ne doit pas disparaître dans la moyenne
    24 = 'max'   # clients d'un switch : la pointe
    25 = 'min'   # satisfaction Wi-Fi : la plus basse, c'est elle qu'on cherche
}

# Écrit une ligne ne portant que certaines colonnes (latence, santé d'un
# switch…), les autres restant vides. -Valeurs : table colonne -> valeur.
# Le tracé ignore les cases vides au lieu d'y couper la courbe : une machine
# dont on mesure la latence toutes les 5 min et les métriques toutes les 12
# n'a pas une courbe en pointillés.
function Add-PointColonnes {
    param(
        [Parameter(Mandatory)][string]$Dossier,
        [Parameter(Mandatory)][string]$Ip,
        [Parameter(Mandatory)][hashtable]$Valeurs,
        [datetime]$Maintenant = (Get-Date)
    )
    $chemin = Get-CheminHistorique -Dossier $Dossier -Cle $Ip
    if (-not $chemin) { return $false }
    $cases = New-Object string[] $script:HISTO_COLONNES
    for ($i = 0; $i -lt $cases.Length; $i++) { $cases[$i] = '' }
    $cases[0] = [string](Get-Epoch $Maintenant)
    $ecrit = $false
    foreach ($k in $Valeurs.Keys) {
        $i = [int]$k
        if ($i -lt 1 -or $i -ge $cases.Length -or $null -eq $Valeurs[$k]) { continue }
        $v = $Valeurs[$k]
        $cases[$i] = if ($v -is [double] -or $v -is [single] -or $v -is [decimal]) { [string][int][math]::Round($v) } else { [string]$v }
        $ecrit = $true
    }
    if (-not $ecrit) { return $false }
    try { [IO.File]::AppendAllText($chemin, ($cases -join ';') + [Environment]::NewLine) } catch { return $false }
    return $true
}

# Prévision de remplissage : régression linéaire du remplissage du volume le
# plus plein sur les derniers jours. « C: sera plein dans 12 jours » n'est pas
# une mesure de plus : c'est l'historique, enfin lu dans le bon sens.
# Rend $null si les données ne suffisent pas (moins d'un jour, trop peu de
# points, ou le disque vient d'être agrandi ou vidé) ou si le disque ne se remplit pas.
function Get-PrevisionRemplissage {
    param([object[]]$Points, [double]$PenteMin = 0.05)
    $sel = [System.Collections.Generic.List[object]]::new()
    $lettre = ''
    # on part de la fin : c'est la lettre la plus récente qui compte
    for ($i = $Points.Count - 1; $i -ge 0; $i--) {
        $p = $Points[$i]
        if ($p.Count -lt 5 -or [string]$p[3] -eq '') { continue }
        if (-not $lettre) { $lettre = [string]$p[4] }
        if ([string]$p[4] -ne $lettre) { continue }
        # (lot 267, « pourquoi j'ai toujours cette alerte ? j'ai augmenté la taille de C: » — SRV-ACCES, 97 % puis 48 %) le disque
        # s'est vidé ou a grandi d'un coup : ce qui précède ne dit plus rien de son rythme, on ne repart que d'après
        if ($sel.Count -and [double]$p[3] -ge $sel[$sel.Count - 1].d + 5) { break }
        $sel.Add(@{ t = [double]$p[0]; d = [double]$p[3] })
    }
    if ($sel.Count -lt 12) { return $null }
    $t0 = [double]::MaxValue; $t1 = [double]::MinValue
    foreach ($q in $sel) { if ($q.t -lt $t0) { $t0 = $q.t }; if ($q.t -gt $t1) { $t1 = $q.t } }
    if (($t1 - $t0) -lt 86400) { return $null }
    $n = $sel.Count; $sx = 0.0; $sy = 0.0; $sxx = 0.0; $sxy = 0.0; $syy = 0.0
    foreach ($q in $sel) { $x = ($q.t - $t0) / 86400.0; $y = $q.d; $sx += $x; $sy += $y; $sxx += $x * $x; $sxy += $x * $y; $syy += $y * $y }
    $den = $n * $sxx - $sx * $sx
    if ([math]::Abs($den) -lt 1e-9) { return $null }
    $pente = ($n * $sxy - $sx * $sy) / $den          # % par jour
    $origine = ($sy - $pente * $sx) / $n
    # coefficient de détermination : une pente tirée d'un nuage sans tendance
    # ne doit pas annoncer une date
    $varY = $n * $syy - $sy * $sy
    $r2 = if ($varY -gt 1e-9) { [math]::Pow($n * $sxy - $sx * $sy, 2) / ($den * $varY) } else { 0 }
    $dernier = ($sel | Sort-Object { $_.t } | Select-Object -Last 1).d
    if ($pente -lt $PenteMin -or $r2 -lt 0.5) {
        return [ordered]@{ lettre = $lettre; pente = [math]::Round($pente, 2); r2 = [math]::Round($r2, 2); jours = $null; actuel = $dernier }
    }
    $jours = [math]::Max(0, (100 - $dernier) / $pente)
    return [ordered]@{ lettre = $lettre; pente = [math]::Round($pente, 2); r2 = [math]::Round($r2, 2); jours = [int][math]::Floor($jours); actuel = $dernier }
}

function Get-ValeurAgregee {
    param([double[]]$Valeurs, [string]$Mode = 'moy')
    # (lot 244) « -not @(0) » vaut VRAI : un paquet dont la seule mesure était 0 (latence 0 ms, processeur 0 %) passait
    # pour vide — des trous dans les courbes des serveurs calmes (PORTAILRH, 08/12)
    if ($null -eq $Valeurs -or $Valeurs.Count -eq 0) { return $null }
    switch ($Mode) {
        'min' { return [int][math]::Round(($Valeurs | Measure-Object -Minimum).Minimum) }
        'max' { return [int][math]::Round(($Valeurs | Measure-Object -Maximum).Maximum) }
        default { return [int][math]::Round(($Valeurs | Measure-Object -Average).Average) }
    }
}

function Get-CheminHistorique {
    param([Parameter(Mandatory)][string]$Dossier, [Parameter(Mandatory)][string]$Cle)
    # Le nom vient d'une IP, qui peut arriver d'une requête HTTP : on n'accepte
    # que des caractères sûrs, sinon on refuse (pas de remontée de répertoire).
    if ($Cle -notmatch '^[A-Za-z0-9_.-]{1,64}$') { return $null }
    return (Join-Path $Dossier (($Cle -replace '\.', '-') + '.csv'))
}

function Get-Epoch {
    param([datetime]$Date = (Get-Date))
    return [long][math]::Floor(([datetimeoffset]$Date).ToUnixTimeSeconds())
}

# Ajoute un point. Rend $true si quelque chose a été écrit.
function Add-PointHistorique {
    param(
        [Parameter(Mandatory)][string]$Dossier,
        [Parameter(Mandatory)][string]$Ip,
        $Metriques,
        $Snmp,
        [datetime]$Maintenant = (Get-Date)
    )
    $chemin = Get-CheminHistorique -Dossier $Dossier -Cle $Ip
    if (-not $chemin) { return $false }

    $r = ''; $c = ''; $d = ''; $dl = ''; $p = ''; $u = ''
    $b = ''; $a = ''; $o = ''; $s = ''; $v = ''; $tb = ''; $vol = ''
    if ($null -ne $Metriques) {
        $dispo = $false
        try { if ($Metriques.disponible) { $dispo = $true } } catch {}
        if ($dispo) {
            try { if ($null -ne $Metriques.ramPct) { $r = [int][math]::Round([double]$Metriques.ramPct) } } catch {}
            try { if ($null -ne $Metriques.cpuPct) { $c = [int][math]::Round([double]$Metriques.cpuPct) } } catch {}
            try { if ($null -ne $Metriques.uptimeSec) { $u = [long]$Metriques.uptimeSec } } catch {}
            # on retient le volume le PLUS PLEIN : c'est lui qui déclenchera l'alerte
            try {
                $pire = $null
                $tous = [System.Collections.Generic.List[string]]::new()
                foreach ($dq in @($Metriques.disques)) {
                    if (-not ($dq.totalOctets -gt 0)) { continue }
                    $pct = 100 - [int][math]::Round($dq.libreOctets / $dq.totalOctets * 100)
                    if ($null -eq $pire -or $pct -gt $pire.pct) { $pire = @{ pct = $pct; lettre = [string]$dq.lettre } }
                    # chaque volume, nommé par sa lettre (« C: » -> C) ; ni « ; » ni « | » ni « = »
                    $nomV = ([string]$dq.lettre) -replace '[^A-Za-z0-9]', ''
                    if ($nomV -and $tous.Count -lt 12) { $tous.Add("$nomV=$pct") }
                }
                if ($null -ne $pire) { $d = $pire.pct; $dl = ($pire.lettre -replace '[^A-Za-z]', '') }
                $vol = $tous -join '|'
            } catch {}
        }
    }
    if ($null -ne $Snmp) {
        $att = $false
        try { if ($Snmp.atteignable) { $att = $true } } catch {}
        if ($att) {
            try { if ($null -ne $Snmp.portsActifs) { $p = [int]$Snmp.portsActifs } } catch {}
            try { if ('' -eq $u -and $null -ne $Snmp.uptimeSec) { $u = [long]$Snmp.uptimeSec } } catch {}
            try {
                $ond = $Snmp.onduleur
                if ($null -ne $ond) {
                    if ($null -ne $ond.chargePct) { $b = [int]$ond.chargePct }
                    if ($null -ne $ond.autonomieMin) { $a = [int]$ond.autonomieMin }
                    if ($null -ne $ond.chargeSortiePct) { $o = [int]$ond.chargeSortiePct }
                    # le booléen devient 0/1 : une colonne numérique se résume, s'agrège
                    # et se trace comme les autres
                    if ($null -ne $ond.surBatterie) { $s = if ($ond.surBatterie) { 1 } else { 0 } }
                    if ($null -ne $ond.tensionEntreeV) { $v = [int]$ond.tensionEntreeV }
                    if ($null -ne $ond.temperatureC) { $tb = [int]$ond.temperatureC }
                }
            } catch {}
        }
    }
    # rien de mesurable : on n'écrit pas de ligne vide
    if ("$r$c$d$p$b$a$o$s" -eq '') { return $false }

    $ligne = ((Get-Epoch $Maintenant), $r, $c, $d, $dl, $p, $u, $b, $a, $o, $s, $v, $tb) -join ';'
    # les volumes en colonne 22 : les colonnes 13 à 21 (liaison, switch, imprimante)
    # restent vides sur cette ligne
    if ($vol) { $ligne += (';' * 10) + $vol }
    try { [IO.File]::AppendAllText($chemin, $ligne + [Environment]::NewLine) } catch { return $false }
    return $true
}

function Add-PointParc {
    param(
        [Parameter(Mandatory)][string]$Dossier,
        [int]$Machines, [int]$Injoignables, [int]$Critiques, [int]$Alertes,
        [int]$SansMetriques, [int]$Surveillees,
        [datetime]$Maintenant = (Get-Date)
    )
    # Mêmes colonnes pour tout le parc : t;machines;injoignables;critiques;alertes;sansMetriques;surveillees
    $chemin = Join-Path $Dossier '_parc.csv'
    $ligne = ((Get-Epoch $Maintenant), $Machines, $Injoignables, $Critiques, $Alertes, $SansMetriques, $Surveillees) -join ';'
    try { [IO.File]::AppendAllText($chemin, $ligne + [Environment]::NewLine) } catch { return $false }
    return $true
}

# Lit les points d'une série, éventuellement ré-échantillonnés pour que le tracé
# reste léger : au-delà de MaxPoints, on moyenne par tranches de temps égales.
function Get-PointsHistorique {
    param(
        [Parameter(Mandatory)][string]$Dossier,
        [Parameter(Mandatory)][string]$Cle,
        [long]$Depuis = 0,
        [int]$MaxPoints = 300
    )
    $chemin = if ($Cle -eq '_parc') { Join-Path $Dossier '_parc.csv' } else { Get-CheminHistorique -Dossier $Dossier -Cle $Cle }
    if (-not $chemin -or -not [IO.File]::Exists($chemin)) { return @() }

    $brut = [System.Collections.Generic.List[object]]::new()
    try {
        foreach ($l in [IO.File]::ReadAllLines($chemin)) {
            if (-not $l) { continue }
            $p = $l -split ';'
            if ($p.Count -lt 2) { continue }
            $t = 0L
            if (-not [long]::TryParse($p[0], [ref]$t)) { continue }
            if ($t -lt $Depuis) { continue }
            $brut.Add($p)
        }
    } catch { return @() }
    if ($brut.Count -eq 0) { return @() }

    # ré-échantillonnage par tranches égales (moyenne de chaque colonne numérique)
    $n = $brut.Count
    if ($n -le $MaxPoints) { return @($brut | ForEach-Object { , $_ }) }

    $t0 = [long]$brut[0][0]; $t1 = [long]$brut[$n - 1][0]
    $largeur = [math]::Max(1, [math]::Ceiling(($t1 - $t0 + 1) / $MaxPoints))
    $paquets = [ordered]@{}
    foreach ($p in $brut) {
        $cle = [long][math]::Floor(([long]$p[0] - $t0) / $largeur)
        if (-not $paquets.Contains($cle)) { $paquets[$cle] = [System.Collections.Generic.List[object]]::new() }
        $paquets[$cle].Add($p)
    }
    $sortie = [System.Collections.Generic.List[object]]::new()
    foreach ($k in $paquets.Keys) {
        $lot = $paquets[$k]
        $moy = @([string]([long]$lot[0][0]))
        for ($col = 1; $col -lt $script:HISTO_COLONNES; $col++) {
            $vals = @()
            foreach ($x in $lot) {
                if ($col -ge $x.Count) { continue }
                $nb = 0.0
                if ([double]::TryParse([string]$x[$col], [ref]$nb)) { $vals += $nb }
            }
            if ($vals.Count) {
                $mode = if ($script:HISTO_AGREGAT.ContainsKey($col)) { $script:HISTO_AGREGAT[$col] } else { 'moy' }
                $moy += [string](Get-ValeurAgregee -Valeurs ([double[]]$vals) -Mode $mode)
            }
            else {
                # colonne non numérique (lettre, volumes), ou absente des lignes
                # anciennes : la première valeur NON VIDE du paquet — une ligne de
                # latence en tête du paquet n'efface plus les disques (06/11)
                $txt = ''
                foreach ($x in $lot) { if ($col -lt $x.Count -and [string]$x[$col] -ne '') { $txt = [string]$x[$col]; break } }
                $moy += $txt
            }
        }
        $sortie.Add($moy)
    }
    return @($sortie)
}

# Compaction : garder le détail récent et résumer le passé, sinon un fichier
# grossit de 288 lignes par jour et par machine indéfiniment.
#   < 48 h   : tous les points
#   2-30 j   : une moyenne par heure
#   > 30 j   : une moyenne par jour, jusqu'à 400 jours
function Compress-Historique {
    param(
        [Parameter(Mandatory)][string]$Chemin,
        [datetime]$Maintenant = (Get-Date),
        [int]$Jours = 400
    )
    if (-not [IO.File]::Exists($Chemin)) { return 0 }
    $lignes = @()
    try { $lignes = [IO.File]::ReadAllLines($Chemin) } catch { return 0 }
    if ($lignes.Count -lt 600) { return 0 }   # pas la peine de réécrire pour si peu

    $now = Get-Epoch $Maintenant
    $seuilFin = $now - (48 * 3600)
    $seuilHeure = $now - (30 * 86400)
    $seuilVieux = $now - ([long]$Jours * 86400)

    $paquets = [ordered]@{}
    $garde = [System.Collections.Generic.List[string]]::new()
    foreach ($l in $lignes) {
        if (-not $l) { continue }
        $p = $l -split ';'
        $t = 0L
        if (-not [long]::TryParse($p[0], [ref]$t)) { continue }
        if ($t -lt $seuilVieux) { continue }                       # trop ancien : oublié
        if ($t -ge $seuilFin) { $garde.Add($l); continue }          # récent : intact
        $pas = if ($t -ge $seuilHeure) { 3600 } else { 86400 }
        $cle = [long]([math]::Floor($t / $pas) * $pas)
        if (-not $paquets.Contains($cle)) { $paquets[$cle] = [System.Collections.Generic.List[object]]::new() }
        $paquets[$cle].Add($p)
    }

    $resume = [System.Collections.Generic.List[string]]::new()
    foreach ($k in $paquets.Keys) {
        $lot = $paquets[$k]
        $cols = @([string]$k)
        for ($col = 1; $col -lt $script:HISTO_COLONNES; $col++) {
            $vals = @()
            foreach ($x in $lot) {
                if ($col -ge $x.Count) { continue }
                $nb = 0.0
                if ([double]::TryParse([string]$x[$col], [ref]$nb)) { $vals += $nb }
            }
            if ($vals.Count) {
                $mode = if ($script:HISTO_AGREGAT.ContainsKey($col)) { $script:HISTO_AGREGAT[$col] } else { 'moy' }
                $cols += [string](Get-ValeurAgregee -Valeurs ([double[]]$vals) -Mode $mode)
            }
            else {
                $txt = ''
                foreach ($x in $lot) { if ($col -lt $x.Count -and [string]$x[$col] -ne '') { $txt = [string]$x[$col]; break } }
                $cols += $txt
            }
        }
        $resume.Add(($cols -join ';'))
    }

    $final = @($resume) + @($garde) | Sort-Object { [long](($_ -split ';')[0]) }
    $avant = $lignes.Count
    try {
        [IO.File]::WriteAllLines("$Chemin.tmp", $final)
        [IO.File]::Move("$Chemin.tmp", $Chemin, $true)
    } catch { return 0 }
    return ($avant - $final.Count)
}
