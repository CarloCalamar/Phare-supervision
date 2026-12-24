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
#  28 à 39 : laissées libres pour les prochaines colonnes de Phare (ADRIA, 23/12 : les siennes commencent à 40, pour ne pas
#          donner deux sens à une même colonne à la prochaine fusion)
#  40  gc  cartes graphiques (ADRIA) : charge moyenne sur 5 min, % (moyenne des cartes)
#  41  gm  cartes graphiques : pointe de charge, %
#  42  gv  cartes graphiques : mémoire vidéo utilisée, %
#  43  gt  cartes graphiques : température la plus haute, °C
#  44  gw  cartes graphiques : consommation, W (somme)
#  45  gn  charge de CHAQUE carte quand il y en a plusieurs — « 1=45|2=80 » ; texte
#  46  w   puissance électrique, W (ADRIA) : le serveur entier (compteur Windows « Power Meter ») ou ce que fournit un onduleur
#  47  wp  puissance du processeur, W (ADRIA) : compteur d'énergie d'un serveur Linux (outils/gpu)
#  48  we  puissance ESTIMÉE, W (ADRIA) : un PC allumé (d'après le ping ; 0 = éteint ou en veille), un serveur Linux dont on
#          ne mesure que le processeur et la carte graphique, ou tout autre appareil compté (Get-DetailConso ; 0 = injoignable)
#
# Le CSV plutôt que le JSON : à 288 points par jour et par machine, l'analyse
# d'une ligne doit coûter un `-split`, pas un ConvertFrom-Json.
#
# LES COLONNES S'AJOUTENT TOUJOURS À LA FIN. Les fichiers déjà écrits ont moins
# de champs ; la lecture les traite comme des valeurs inconnues. Insérer une
# colonne au milieu décalerait silencieusement tout l'historique existant.

$script:HISTO_COLONNES = 49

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
    41 = 'max'   # carte graphique : la pointe
    42 = 'max'   # mémoire vidéo : au plus plein, c'est là qu'un calcul échoue
    43 = 'max'   # température : la plus élevée
}

# (ADRIA, 23/12) la colonne 46 : la puissance lue par l'agent d'un serveur physique, ou par le SNMP d'un onduleur ; $null si aucune
function Get-PuissanceW {
    param($Metriques, $Snmp)
    Set-StrictMode -Off
    if ($Metriques -and $Metriques.disponible) {
        foreach ($k in @($Metriques.compteurs)) { if ($k -and $k.nom -eq 'Consommation' -and $k.unite -eq 'W' -and [double]$k.valeur -gt 0) { return [int][math]::Round([double]$k.valeur) } }
    }
    if ($Snmp -and $Snmp.atteignable -and $Snmp.onduleur -and $null -ne $Snmp.onduleur.puissanceW) { return [int]$Snmp.onduleur.puissanceW }
    return $null
}

# (ADRIA, 23/12) LES PUISSANCES DE RÉFÉRENCE des estimations, réglables dans config.json, section « estimation » (mêmes noms).
#   fixeW     un PC fixe allumé, sans son écran : un OptiPlex Micro au repos en tire une dizaine
#   portableW un portable allumé, sa dalle comprise, reconnu à son nom (nomsPortables) ; tout autre PC compte comme un fixe
#   ecranPcW  un écran de bureau (24 pouces : 20 à 30), autant que l'agent GLPI en a relevé sur le PC (Get-EcransPoste), compté
#             allumé tant que son PC l'est, sauf si le PC dit lui-même que ses écrans sont éteints (EtatPostes.ps1)
#   veilleW   un PC qui se dit en veille, écrans compris
#   serveurW  un serveur physique sans capteur (ceux qui en ont un tirent ici 195 à 260 W) ; nasW : un NAS de bureau à disques
#   switchW + portW par port + portActifW par port BRANCHÉ : un switch, par boîtier de la pile, sans ce qu'il fournit en PoE (24 ports : 20 à
#             30 W, 48 ports : 25 à 45 W) — aucun switch du parc ne mesure sa propre puissance ; le PoE qu'il fournit, lui, est mesuré quand il le dit
#             (ligne « PoE fourni », lot 301), et ce qu'il alimente n'est pas recompté ; sinon borneW par borne, diversW par téléphone ou caméra
#   routeurW  un pare-feu ou un routeur ; copieurW, imprimanteW : en moyenne sur la journée, veille comprise ; ecranW : une télé
#   diversW   tout autre appareil allumé (centrale d'alarme, passerelle, automate…)
#   prixKwh   le prix du kWh, en euros, tant que personne ne l'a réglé dans la page (0,20 est un ordre de grandeur)
#   resteW    dans un serveur sans capteur : carte mère, mémoire, disques, ventilateurs ; rendement : celui de son alimentation
#   nomsPortables (FMT, 24/12) les portables de la Fondation : PO… (HP ProBook), PRET… (prêt) et POSPARE… (186 au 24/12) ;
#             PC… (HP Pro Mini, EliteOne) et CL… (clients légers) sont des fixes. À l'ADRIA : « ^PRT »
$script:ESTIMATION = @{ fixeW = 15; portableW = 20; ecranPcW = 25; veilleW = 2; resteW = 40; rendement = 0.9; prixKwh = 0.20; nomsPortables = '^(PO|PRET)'
    serveurW = 150; nasW = 40; switchW = 15; portW = 0.2; portActifW = 0.4; routeurW = 35; borneW = 6; copieurW = 30; imprimanteW = 8; ecranW = 80; diversW = 10 }
function Get-ReglageEstimation {
    param([string]$Nom, $Config)
    Set-StrictMode -Off
    if ($Config -and $Config.estimation -and $null -ne $Config.estimation.$Nom) { return $Config.estimation.$Nom }
    return $script:ESTIMATION[$Nom]
}
# (ADRIA, 23/12, « pouvoir régler le prix qu'on paie dans l'interface ») LE PRIX DU kWh réglé dans la carte de la consommation, gardé
# dans donnees/prix-kwh.json { prix, par, le } ; il passe avant config.json. En euros : 15,34 (des centimes) est refusé.
function ConvertTo-PrixKwh {
    param($Valeur)
    $p = 0.0; $inv = [Globalization.CultureInfo]::InvariantCulture
    $t = if ($Valeur -is [IFormattable]) { $Valeur.ToString($null, $inv) } else { [string]$Valeur }
    if (-not [double]::TryParse($t.Trim().Replace(',', '.'), [Globalization.NumberStyles]::Float, $inv, [ref]$p)) { return $null }
    $p = [math]::Round($p, 5); if (-not ($p -ge 0.01 -and $p -le 2)) { return $null }
    return $p
}
function Read-PrixKwh {
    param([Parameter(Mandatory)][string]$Chemin)
    if (-not [IO.File]::Exists($Chemin)) { return $null }
    try { $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String; $p = ConvertTo-PrixKwh $j.prix; if ($null -ne $p) { return [ordered]@{ prix = $p; par = [string]$j.par; le = [string]$j.le } } } catch {}
    return $null
}
function Save-PrixKwh {
    param([Parameter(Mandatory)][string]$Chemin, [Parameter(Mandatory)][double]$Prix, [string]$Par)
    $o = [ordered]@{ prix = $Prix; par = $Par; le = (Get-Date).ToString('o') }
    try { [IO.File]::WriteAllText("$Chemin.tmp", ($o | ConvertTo-Json)); [IO.File]::Move("$Chemin.tmp", $Chemin, $true); return $o } catch { return $null }
}
# (ADRIA, 23/12, « beaucoup de portables ont plusieurs écrans sur les bureaux, tu as pris en compte ? ») le nombre d'écrans d'un PC,
# d'après GLPI ; un fixe en a au moins un, un portable que GLPI ne connaît pas n'en a aucun. Un PC qui envoie son
# état (EtatPostes.ps1) dit combien il en a, et s'ils sont allumés.
function Get-EcransPoste {
    param($Enreg, $Config)
    Set-StrictMode -Off
    $e = Get-EtatPc $Enreg -Repond
    if ($e) {
        if ([string]$e.etat -eq 'veille' -or $e.allumes -eq $false) { return 0 }
        # la dalle d'un tout-en-un est un écran de plus ; celle d'un portable est comprise dans portableW
        if ($null -ne $e.ecrans) { return [int]$e.ecrans + $(if ([string]$Enreg.nom -notmatch (Get-ReglageEstimation 'nomsPortables' $Config)) { [int]$e.dalles } else { 0 }) }
    }
    $n = if ($Enreg -and $Enreg.glpi) { @($Enreg.glpi.ecrans | Where-Object { $null -ne $_ }).Count } else { 0 }
    if ([string]$Enreg.nom -notmatch (Get-ReglageEstimation 'nomsPortables' $Config)) { $n = [math]::Max(1, $n) }
    return [int]$n
}
# Un PC et ses écrans : ce qu'ils consomment quand il est allumé, d'après son nom ; $null pour une machine virtuelle (comprise dans son hyperviseur).
# -Muet : il ne répond pas au ping, donc éteint (0 W), sauf s'il s'est dit en veille
function Get-PuissancePoste {
    param($Enreg, $Config, [switch]$Muet)
    Set-StrictMode -Off
    if (-not $Enreg -or [string]$Enreg.type -notin 'Poste Windows', 'Machine Windows' -or -not (Test-ServeurPhysique $Enreg)) { return $null }
    if (Test-PcEnVeille $Enreg -Repond:(-not $Muet)) { return [int](Get-ReglageEstimation 'veilleW' $Config) }
    if ($Muet) { return 0 }
    $seul = Get-ReglageEstimation $(if ([string]$Enreg.nom -match (Get-ReglageEstimation 'nomsPortables' $Config)) { 'portableW' } else { 'fixeW' }) $Config
    return [int]([double]$seul + (Get-EcransPoste $Enreg $Config) * [double](Get-ReglageEstimation 'ecranPcW' $Config))
}
# Un serveur dont on mesure le processeur et les cartes graphiques : on ajoute le reste, puis les pertes de l'alimentation
function Get-PuissanceEstimee {
    param($Metriques, $Config)
    Set-StrictMode -Off
    if (-not $Metriques -or -not $Metriques.disponible -or $null -eq $Metriques.cpuWatts) { return $null }
    $w = [double]$Metriques.cpuWatts; foreach ($g in @($Metriques.gpus)) { if ($g -and $null -ne $g.watts) { $w += [double]$g.watts } }
    return [int][math]::Round(($w + [double](Get-ReglageEstimation 'resteW' $Config)) / [double](Get-ReglageEstimation 'rendement' $Config))
}

# (ADRIA, 23/12, « un graphique sur la vue d'ensemble de la conso de mon parc ») les serveurs dont on connaît la puissance (mesurée,
# ou estimée comme SRV-GPU), lus depuis moins d'un quart d'heure : nom -> W (un serveur vu à deux adresses ne compte qu'une fois).
# Et ce que fournissent les onduleurs : À PART, jamais additionné — ils alimentent peut-être déjà ces mêmes serveurs.
function Get-PuissanceServeurs {
    param($Hotes, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $r = @{ serveurs = @{}; onduleursW = 0; onduleurs = 0 }
    foreach ($h in $Hotes) {
        if (-not $h -or -not $h.mesureA) { continue }
        $lu = ConvertTo-DateLue $h.mesureA; if ($null -eq $lu -or ($Maintenant - $lu).TotalMinutes -gt 15) { continue }
        $w = Get-PuissanceW $h.metriques $null
        if ($null -eq $w -and $h.metriques -and $h.metriques.disponible -and $h.metriques.consoEstimeeW) { $w = [int]$h.metriques.consoEstimeeW }
        if ($null -ne $w) { $cle = if ($h.nom) { ([string]$h.nom -replace '\..*$', '').ToUpperInvariant() } else { [string]$h.ip }; $r.serveurs[$cle] = $w; continue }
        $u = Get-PuissanceW $null $h.snmp; if ($null -ne $u) { $r.onduleursW += $u; $r.onduleurs++ }
    }
    return $r
}
# (ADRIA, 23/12, « faut tout prendre en compte, ça n'a pas de sens sinon ») LE DÉTAIL DU PARC : tout appareil allumé que Phare connaît, une
# seule fois — un switch vu à plusieurs adresses par son numéro de série, un serveur par son identité. Ne comptent pas : une machine
# virtuelle (dans son hyperviseur), un iDRAC ou un iLO (dans son serveur). Les onduleurs sont À PART, jamais ajoutés (« je ne sais pas ce
# qu'ils alimentent »). Rend { le ; lignes : { cle, groupe, nom, n, w, mode } ; onduleurs ; onduleursW ; parIp }. parIp (« pourquoi je n'ai
# pas le graphique dans les switchs ? ») : la puissance estimée de chaque appareil, à chacune de ses adresses, pour la courbe de sa fiche ;
# Add-PointConso l'écrit puis la retire (elle n'est pas publiée).
$script:LIGNES_CONSO = [ordered]@{
    pcFixe = @('pc', 'PC fixes', 'forfait'); pcPortable = @('pc', 'PC portables', 'forfait'); ecranPc = @('pc', 'Écrans des PC', 'forfait'); pcVeille = @('pc', 'PC en veille', 'forfait')
    srvMesure = @('serveurs', 'Serveurs avec capteur', 'mesure'); srvForfait = @('serveurs', 'Serveurs sans capteur', 'forfait'); nas = @('serveurs', 'NAS', 'forfait')
    switch = @('reseau', 'Switchs', 'ports'); poe = @('reseau', 'PoE fourni par les switchs', 'poeFourni'); borne = @('reseau', 'Bornes Wi-Fi', 'poe'); routeur = @('reseau', 'Pare-feu et routeurs', 'forfait')
    imprimante = @('divers', 'Imprimantes et copieurs', 'forfait'); ecran = @('divers', 'Télés et affichage', 'forfait')
    telephone = @('divers', 'Téléphones IP', 'poe'); camera = @('divers', 'Caméras', 'poe'); divers = @('divers', 'Autres appareils', 'forfait')
}
$script:CONSO_VUS = @{}; $script:CONSO_DEBUT = Get-Date   # les appareils déjà comptés (0 W quand ils ne répondent plus) ; le chargement de ce fichier
$script:RESUMES_SWITCH = @{}   # ip -> { txt ; r } : le détail d'un switch (un gros JSON) n'est relu que s'il a changé
function Get-ResumeSwitch {
    param([string]$Ip, $Switchs)
    Set-StrictMode -Off
    $txt = if ($Switchs -and $Switchs.ContainsKey($Ip)) { [string]$Switchs[$Ip] } else { '' }
    if (-not $txt) { return $null }
    $c = $script:RESUMES_SWITCH[$Ip]; if ($c -and [string]::Equals($c.txt, $txt, [StringComparison]::Ordinal)) { return $c.r }
    $r = $null
    try {
        $j = $txt | ConvertFrom-Json -DateKind String; $n = @($j.ports | Where-Object { $_ }).Count; $al = @($j.poe.portsAlimentes | Where-Object { $_ }).Count
        $r = @{ serie = [string]$j.materiel.serie; ports = $n; actifs = @($j.ports | Where-Object { $_ -and $_.up }).Count; alimentes = $al; boitiers = [math]::Max([math]::Max(1, [int]$j.materiel.chassis), [int][math]::Ceiling($n / 56)); poeW = [double]$j.poe.consoW }
        # (lot 301) ses prises par nom, et celles qui fournissent du PoE avec leurs watts quand le switch les donne (UniFi ; 0 sinon)
        $r.nomsPrises = @{}; $r.poePrises = @{}
        foreach ($pP in @($j.ports | Where-Object { $_ -and $_.nom })) { $r.nomsPrises[[string]$pP.nom] = $true; if ($pP.poe) { $r.poePrises[[string]$pP.nom] = $(if ($pP.poeW -gt 0) { [double]$pP.poeW } else { 0.0 }) } }
        # ses prises, boîtier par boîtier (les numéros d'interface d'une pile ne suivent pas toujours cet ordre)
        $r.prises = @(@($j.ports | Where-Object { $_ }) | ForEach-Object {
                $b = 0; $x = 0; $p = [int]$_.index; if ([string]$_.nom -match '^(X?).*?(\d+)/\d+/(\d+)$') { $b = [int]$Matches[2]; $x = $Matches[1].Length; $p = [int]$Matches[3] }
                @{ index = [int]$_.index; nom = [string]$_.nom; up = [bool]$_.up; o = $b * 100000 + $x * 10000 + $p }
            } | Sort-Object { $_.o }, { $_.index })
    } catch {}
    $script:RESUMES_SWITCH[$Ip] = @{ txt = $txt; r = $r }
    return $r
}
# (ADRIA, 23/12) les prises d'un switch — index, nom, état à la lecture détaillée — pour la mesure SNMP des 5 minutes (TravailSnmp)
function Get-PrisesSwitch {
    param([string]$Ip, $Switchs)
    $r = Get-ResumeSwitch -Ip $Ip -Switchs $Switchs
    if ($r -and $r.ContainsKey('prises')) { return $r.prises }
}
function Get-DetailConso {
    param([hashtable]$Postes, [hashtable]$Ecrans = @{}, [hashtable]$Veilles = @{}, $Hotes, $Switchs, $Config, [scriptblock]$Identite, [datetime]$Maintenant = (Get-Date), $Profil)
    Set-StrictMode -Off
    $reg = { param($n) [double](Get-ReglageEstimation $n $Config) }
    $l = @{}; $plus = { param($cle, $w) if (-not $l.ContainsKey($cle)) { $l[$cle] = @{ n = 0; w = 0.0 } }; $l[$cle].n++; $l[$cle].w += [double]$w }
    $qui = { param($h) $i = if ($Identite) { [string](& $Identite $h) } else { '' }; if (-not $i) { $i = [string]$h.ip }; $i }
    # $Postes : la puissance de chaque PC allumé, écrans compris ; $Ecrans : combien il en a, comptés sur leur propre ligne ; $Veilles : ceux qui sont en veille
    foreach ($k in @($Postes.Keys)) {
        if ($Veilles[$k]) { & $plus 'pcVeille' $Postes[$k]; continue }
        $nE = [int]$Ecrans[$k]; $wE = & $reg 'ecranPcW'
        & $plus $(if ($k -match (Get-ReglageEstimation 'nomsPortables' $Config)) { 'pcPortable' } else { 'pcFixe' }) ($Postes[$k] - $nE * $wE)
        for ($i = 0; $i -lt $nE; $i++) { & $plus 'ecranPc' $wE }
    }
    $s = Get-PuissanceServeurs -Hotes $Hotes -Maintenant $Maintenant; $vus = @{}; $mesures = @{}; $parIp = @{}
    # juste après un redémarrage, un serveur à capteur n'est pas encore lu : son forfait n'entre pas dans SA courbe
    $tot = ($Maintenant - $script:CONSO_DEBUT).TotalMinutes -lt 12
    foreach ($w in $s.serveurs.Values) { & $plus 'srvMesure' $w }
    foreach ($h in $Hotes) { if ($h) { $k = if ($h.nom) { ([string]$h.nom -replace '\..*$', '').ToUpperInvariant() } else { [string]$h.ip }; if ($s.serveurs.ContainsKey($k)) { $mesures['s:' + (& $qui $h)] = $true } } }
    $alimentables = [System.Collections.Generic.List[object]]::new(); $poe = @{}; $poeW = 0.0; $nAlim = 0; $routeurs = [System.Collections.Generic.List[object]]::new()
    foreach ($h in $Hotes) {
        if (-not $h -or -not $h.etat) { continue }
        $t = [string]$h.type; $ip = [string]$h.ip
        if ([string]$h.etat -eq 'injoignable') { if ($script:CONSO_VUS[$ip]) { $parIp[$ip] = 0 }; continue }
        if ($t -in 'Poste Windows', 'Machine Windows', 'Interface de gestion', 'Onduleur' -or -not (Test-ServeurPhysique $h)) { continue }
        if ($t -in 'Serveur Windows', 'Serveur Linux', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur', 'NAS / stockage') {
            $id = 's:' + (& $qui $h); if ($mesures[$id]) { continue }
            $cle = if ($t -eq 'NAS / stockage' -and [string]$h.fabricant -notmatch '(?i)dell|hewlett|lenovo|supermicro') { 'nas' } else { 'srvForfait' }
            $w = & $reg $(if ($cle -eq 'nas') { 'nasW' } else { 'serveurW' }); if (-not $tot) { $parIp[$ip] = $w }
            if ($vus[$id]) { continue }; $vus[$id] = $true; & $plus $cle $w
        }
        elseif ($t -eq 'Equipement reseau') {
            $d = Get-ResumeSwitch -Ip ([string]$h.ip) -Switchs $Switchs
            $id = 'r:' + $(if ($d -and $d.serie) { $d.serie } elseif ($h.nom) { [string]$h.nom } else { $ip })
            $w = if ($d -and $d.ports) { $d.boitiers * (& $reg 'switchW') + $d.ports * (& $reg 'portW') + $d.actifs * (& $reg 'portActifW') } else { (& $reg 'switchW') + 24 * (& $reg 'portW') + 12 * (& $reg 'portActifW') }
            $wPoe = if ($d -and $d.poeW -gt 0) { $d.poeW / (& $reg 'rendement') } else { 0 }
            $parIp[$ip] = $w + $wPoe   # à sa prise : avec le PoE qu'il fournit
            if ($wPoe) { $poe[$ip] = $wPoe / [math]::Max(1, $d.alimentes) }
            if ($vus[$id]) { continue }; $vus[$id] = $true; & $plus 'switch' $w; $poeW += $wPoe; if ($wPoe) { $nAlim += [int]$d.alimentes }
        }
        elseif ($t -eq 'Borne Wi-Fi') { $alimentables.Add(@{ h = $h; cle = 'borne'; forfait = 'borneW' }) }
        elseif ($t -in 'Telephone IP', 'Camera') { $alimentables.Add(@{ h = $h; cle = $(if ($t -eq 'Camera') { 'camera' } else { 'telephone' }); forfait = 'diversW' }) }
        elseif ($t -in 'Routeur', 'Pare-feu') { $routeurs.Add($h) }   # (lot 302) comptés plus bas, une fois par appareil
        elseif ($t -eq 'Imprimante') { $parIp[$ip] = & $reg $(if ("$($h.nom) $($h.nomAdressage) $($h.fabricant)" -match '(?i)copieur|tokyo electric|toshiba|ricoh|konica|kyocera|xerox|sharp') { 'copieurW' } else { 'imprimanteW' }); & $plus 'imprimante' $parIp[$ip] }
        elseif ($t -in 'Televiseur', 'Affichage dynamique') { $parIp[$ip] = & $reg 'ecranW'; & $plus 'ecran' $parIp[$ip] }
        else { $parIp[$ip] = & $reg 'diversW'; & $plus 'divers' $parIp[$ip] }
    }
    # les bornes, les téléphones IP et les caméras : le PoE mesuré de leur switch les couvre déjà ; sinon, leur forfait.
    # (lot 301, « pour des équipements PoE des switchs, ça compte en plus du switch lui-même ? ») avant, seules les bornes étaient
    # couvertes : un téléphone ou une caméra comptait DEUX fois, dans le PoE et à son forfait. Sa prise connue décide (alimentée ou
    # non) ; prise inconnue : couvert dès que son switch mesure du PoE (la règle des bornes). Sa part, pour la courbe de sa fiche :
    # les watts de sa prise quand le switch les donne (UniFi), sinon le PoE du switch partagé entre ses prises alimentées.
    $partPoe = {
        param($h)
        $b = $h.branchement; if (-not $b -or -not $b.switchIp) { return $null }
        $sIp = [string]$b.switchIp; if (-not $poe.ContainsKey($sIp)) { return $null }
        $d = Get-ResumeSwitch -Ip $sIp -Switchs $Switchs; $p = [string]$b.port
        if ($d -and $p -and $d.nomsPrises -and $d.nomsPrises.ContainsKey($p)) {
            if (-not $d.poePrises.ContainsKey($p)) { return $null }
            if ($d.poePrises[$p] -gt 0) { return $d.poePrises[$p] / (& $reg 'rendement') }
        }
        return $poe[$sIp]
    }
    foreach ($x in $alimentables) {
        $part = & $partPoe $x.h; $f = & $reg $x.forfait
        & $plus $x.cle $(if ($null -ne $part) { 0 } else { $f }); $parIp[[string]$x.h.ip] = if ($null -ne $part) { $part } else { $f }
    }
    # (lot 302, « vas-y pour les routeurs ») UN ROUTEUR COMPTE UNE FOIS, pas une fois par adresse : à la FMT, 113 adresses pour une
    # cinquantaine d'appareils. Un routeur répond sur chaque réseau de son site (10.10.n.150, son Wi-Fi 10.10.1xx.150, sa téléphonie
    # 172.16.n.150) ; deux routeurs redondants partagent une adresse virtuelle (VRRP) qui n'est pas un appareil : sa MAC
    # 00:00:5e:00:01:xx, ou, sans MAC, le dernier octet du routeur (profil : .150) d'un site où l'on voit leurs adresses physiques
    # (.151-.153). Sont un même appareil : les adresses d'un groupe « interfaces » du profil (le Siège), celles qui ont la même MAC,
    # le même dernier octet sur les réseaux d'un même site. Un site redondant (adresse virtuelle ou adresses physiques vues) a au
    # moins deux routeurs, même si l'on n'en voit qu'un (lycée de Kerbernez : deux routeurs sur SW5002, un seul répond).
    if ($routeurs.Count) {
        $rw = & $reg 'routeurW'; $pR = if ($Profil -and $Profil.routeurs) { $Profil.routeurs } elseif ($script:Profil -and $script:Profil.routeurs) { $script:Profil.routeurs } else { $null }
        $octR = if ($pR -and $null -ne $pR.dernierOctet) { [int]$pR.dernierOctet } else { -1 }
        $physR = @(if ($pR) { @($pR.physiques) | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ } })
        $grpR = @{}; if ($pR) { $gi = 0; foreach ($g in @($pR.interfaces)) { $gi++; foreach ($x in @($g.ips)) { if ($x) { $grpR[[string]@($x)[0]] = "g:$gi" } } } }
        $siteR = { param($h) if ($h.site) { [string]$h.site } elseif ($h.cidr) { [string]$h.cidr } else { [string]$h.ip } }
        $octDe = { param($h) [int](([string]$h.ip -split '\.')[-1]) }
        $par = @{}   # réunions : clé -> clé parente (appareils « s:/m:/g: », lieux « L: »)
        $rac = { param($k) if (-not $par.ContainsKey($k)) { $par[$k] = $k }; while ($par[$k] -ne $k) { $k = $par[$k] }; $k }
        $uni = { param($a, $b) $x = & $rac $a; $y = & $rac $b; if ($x -ne $y) { $par[$x] = $y } }
        $physSite = @{}; foreach ($h in $routeurs) { if ((& $octDe $h) -in $physR) { $physSite[(& $siteR $h)] = $true } }
        $vrrp = @{}; $grpVirt = @{}; $mbR = [System.Collections.Generic.List[object]]::new()
        foreach ($h in $routeurs) {
            $ipR = [string]$h.ip; $site = & $siteR $h; $o = & $octDe $h; $m = ([string]$h.mac -replace '[^0-9A-Fa-f]', '').ToLowerInvariant()
            if ($m -match '^(00005e000[12]|00000c07ac|00000c9ff)' -or ($o -eq $octR -and $physSite[$site] -and -not $m -and -not $grpR.ContainsKey($ipR))) {
                $vrrp[$site] = $true; if ($grpR.ContainsKey($ipR)) { $grpVirt[$grpR[$ipR]] = $true }
                if ($script:CONSO_VUS[$ipR]) { $parIp[$ipR] = 0 }; continue
            }
            $ks = @("s:$site|$o"); if ($m) { $ks += "m:$m" }; if ($grpR.ContainsKey($ipR)) { $ks += $grpR[$ipR] }
            foreach ($k in $ks) { & $uni $ks[0] $k }
            $mbR.Add(@{ ip = $ipR; site = $site; k = $ks[0] })
        }
        $virtK = @{}; foreach ($g in $grpVirt.Keys) { if ($par.ContainsKey($g)) { $virtK[(& $rac $g)] = $true } }   # le groupe de l'adresse partagée
        $appR = @{}
        foreach ($x in $mbR) {
            $r = & $rac $x.k; if ($virtK[$r]) { if ($script:CONSO_VUS[$x.ip]) { $parIp[$x.ip] = 0 }; continue }
            if (-not $appR.ContainsKey($r)) { $appR[$r] = [System.Collections.Generic.List[object]]::new() }; $appR[$r].Add($x); $parIp[$x.ip] = $rw
        }
        # les lieux : les « sites » d'un même appareil n'en font qu'un (le Siège : un site par VLAN)
        foreach ($r in @($appR.Keys)) { foreach ($x in $appR[$r]) { & $uni ('L:' + $appR[$r][0].site) ('L:' + $x.site) } }
        $nLieu = @{}; foreach ($r in @($appR.Keys)) { $c = & $rac ('L:' + $appR[$r][0].site); $nLieu[$c] = 1 + [int]$nLieu[$c] }
        $redond = @{}; foreach ($sR in @($vrrp.Keys) + @($physSite.Keys)) { $redond[(& $rac "L:$sR")] = $true }   # (pas $s : les onduleurs)
        $nR = $appR.Count; foreach ($c in @($redond.Keys)) { $nR += [math]::Max(0, 2 - [int]$nLieu[$c]) }
        for ($i = 0; $i -lt $nR; $i++) { & $plus 'routeur' $rw }
    }
    foreach ($k in @($parIp.Keys)) { if ($parIp[$k] -gt 0) { $script:CONSO_VUS[$k] = $true } }
    if ($poeW) { $l['poe'] = @{ n = $nAlim; w = $poeW } }   # sa propre ligne (avant : rangé sous « Bornes Wi-Fi ») ; n = ses prises alimentées
    $lignes = @(foreach ($k in $script:LIGNES_CONSO.Keys) { if ($l.ContainsKey($k)) { $d = $script:LIGNES_CONSO[$k]; [ordered]@{ cle = $k; groupe = $d[0]; nom = $d[1]; n = [int]$l[$k].n; w = [int][math]::Round($l[$k].w); mode = $d[2] } } })
    # combien de PC disent eux-mêmes leur état
    $suivis = @{}; foreach ($h in $Hotes) { if ($h -and $h.etatPc -and (Get-EtatPc $h -Repond:([string]$h.etat -ne 'injoignable') -Maintenant $Maintenant)) { $suivis[([string]$h.nom -replace '\..*$', '').ToUpperInvariant()] = $true } }
    return [ordered]@{ le = $Maintenant.ToString('o'); lignes = $lignes; suivis = $suivis.Count; onduleurs = [int]$s.onduleurs; onduleursW = [int]$s.onduleursW; parIp = $parIp }
}
# Le point du parc : _conso.csv, colonnes 5 (PC allumés), 6 (serveurs comptés), 11 (onduleurs, W, à part), 40 (réseau, W), 44 (imprimantes et
# divers, W), 46 (serveurs, W), 47 (PC, W), 48 (total, W : la somme des lignes)
function Add-PointConso {
    param([Parameter(Mandatory)][string]$Dossier, $Detail, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not $Detail -or -not @($Detail.lignes).Count) { return $false }
    if ($Detail.parIp) { foreach ($k in @($Detail.parIp.Keys)) { $null = Add-PointColonnes -Dossier $Dossier -Ip $k -Valeurs @{ 48 = [int][math]::Round($Detail.parIp[$k]) } -Maintenant $Maintenant }; $Detail.Remove('parIp') }
    $w = @{ pc = 0; serveurs = 0; reseau = 0; divers = 0 }; $n = @{ pc = 0; serveurs = 0; reseau = 0; divers = 0 }
    foreach ($x in $Detail.lignes) { $w[$x.groupe] += [int]$x.w; if ($x.cle -notin 'ecranPc', 'pcVeille') { $n[$x.groupe] += [int]$x.n } }   # un écran n'est pas un PC de plus, un PC en veille n'est pas allumé
    $v = @{ 5 = $n.pc; 6 = $n.serveurs; 40 = $w.reseau; 44 = $w.divers; 46 = $w.serveurs; 47 = $w.pc; 48 = $w.pc + $w.serveurs + $w.reseau + $w.divers }
    if ($Detail.onduleurs) { $v[11] = [int]$Detail.onduleursW }
    return (Add-PointColonnes -Dossier $Dossier -Ip '_conso' -Valeurs $v -Maintenant $Maintenant)
}

# (ADRIA, 23/12) les colonnes 40 à 45, d'après les cartes graphiques lues (Snmp.ps1, metriques.gpus)
function Get-ColonnesGpu {
    param($Metriques)
    Set-StrictMode -Off   # une machine sans carte n'a pas de champ gpus
    $v = @{}; if (-not $Metriques -or -not $Metriques.disponible) { return $v }; $l = @($Metriques.gpus | Where-Object { $_ }); if (-not $l.Count) { return $v }
    $ch = @($l | ForEach-Object { $_.chargePct } | Where-Object { $null -ne $_ }); if ($ch.Count) { $v[40] = [int][math]::Round(($ch | Measure-Object -Average).Average) }
    $po = @($l | ForEach-Object { $_.chargeMaxPct } | Where-Object { $null -ne $_ }); if ($po.Count) { $v[41] = [int]($po | Measure-Object -Maximum).Maximum }
    $mu = 0.0; $mt = 0.0; foreach ($g in $l) { if ($null -ne $g.memUtiliseeMo -and $g.memTotaleMo -gt 0) { $mu += $g.memUtiliseeMo; $mt += $g.memTotaleMo } }; if ($mt -gt 0) { $v[42] = [int][math]::Round($mu / $mt * 100) }
    $te = @($l | ForEach-Object { $_.tempC } | Where-Object { $null -ne $_ }); if ($te.Count) { $v[43] = [int]($te | Measure-Object -Maximum).Maximum }
    $wa = @($l | ForEach-Object { $_.watts } | Where-Object { $null -ne $_ }); if ($wa.Count) { $v[44] = [int]($wa | Measure-Object -Sum).Sum }
    if ($l.Count -gt 1) { $v[45] = (@($l | Where-Object { $null -ne $_.chargePct } | ForEach-Object { "$([int]$_.index + 1)=$($_.chargePct)" }) -join '|') }
    return $v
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
