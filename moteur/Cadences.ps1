# (ADRIA, modification locale, 09/12) LES FRÉQUENCES DES TÂCHES, réglables depuis Réglages › Tâches planifiées — « qu'on
# puisse changer quand les tâches s'exécutent depuis l'interface web, par exemple passer le check de conteneur à toutes les
# 3 minutes au lieu de 15 s ». Rangées dans donnees/cadences.json (des secondes, par tâche, et qui l'a changé) ; sans
# réglage, chaque tâche garde sa fréquence d'origine (config.json pour celles qui y sont, sinon celle du code).
#   · les travaux de PHARE : le serveur web pose $Partage.Cadences, la collecte le relit à chaud (sans redémarrage) ;
#   · les tâches de l'HÔTE DOCKER : la crontab de root passe à son rythme de base (15 s, 2 min, 1 h) et le script saute les
#     passages en trop d'après donnees/cadence-<tâche> (un nombre de secondes, écrit ici). Phare, dans son conteneur, ne
#     touche jamais à la crontab. Le script dit dans son compte rendu la fréquence qu'il applique : sans elle (script
#     d'avant), la tâche n'est pas réglable tant que le lecteur du serveur n'est pas réinstallé.
# On ne va jamais plus vite que le rythme de base : seulement plus lentement.

$script:CADENCES_DEFS = @(
    [ordered]@{ id = 'hote:phare-conteneurs'; nom = 'Liste des conteneurs'; min = 15; max = 3600; defaut = 15; fichier = 'cadence-phare-conteneurs' }
    [ordered]@{ id = 'hote:versions-si'; nom = 'Versions et bibliothèques : conteneurs recréés'; min = 120; max = 21600; defaut = 120; fichier = 'cadence-versions-si' }
    [ordered]@{ id = 'hote:versions'; nom = 'Versions et bibliothèques : passage complet'; min = 3600; max = 604800; defaut = 21600; fichier = 'cadence-versions' }
    [ordered]@{ id = 'phare:releve'; nom = 'Relevé réseau planifié'; min = 900; max = 86400 }
    [ordered]@{ id = 'phare:surveillance'; nom = 'Surveillance (ping)'; min = 10; max = 600 }
    [ordered]@{ id = 'phare:metriques'; nom = 'Mesures des serveurs'; min = 60; max = 3600 }
    [ordered]@{ id = 'phare:unifi'; nom = 'Contrôleur UniFi'; min = 30; max = 3600 }
    [ordered]@{ id = 'phare:annuaire'; nom = 'Annuaire (LDAPS)'; min = 300; max = 86400; defaut = 1800 }
    [ordered]@{ id = 'phare:glpi'; nom = 'Inventaire GLPI'; min = 1800; max = 86400; defaut = 10800 }
    [ordered]@{ id = 'phare:topologie'; nom = 'Switchs (SNMP)'; min = 300; max = 86400; defaut = 900 }
    [ordered]@{ id = 'phare:imprimantes'; nom = 'Imprimantes (consommables)'; min = 900; max = 86400 }
    [ordered]@{ id = 'phare:certificats'; nom = 'Certificats'; min = 3600; max = 604800; defaut = 21600 }
    [ordered]@{ id = 'phare:services'; nom = 'Services en ligne'; min = 60; max = 3600; defaut = 300 }
    [ordered]@{ id = 'phare:veille'; nom = 'Veille CERT-FR'; min = 900; max = 86400; defaut = 3600 }
    [ordered]@{ id = 'phare:stockage'; nom = 'Conservation des données'; min = 300; max = 3600; defaut = 600 }
)

function Get-DefCadence {
    param([string]$Id)
    foreach ($d in $script:CADENCES_DEFS) { if ($d.id -ceq $Id) { return $d } }
    return $null
}

# « toutes les 15 s », « toutes les 3 min », « toutes les 2 h », « toutes les heures », « chaque jour », « tous les 7 jours »
function Format-Cadence {
    param([int]$Sec)
    if ($Sec -le 0) { return '' }
    if ($Sec % 86400 -eq 0) { $n = $Sec / 86400; if ($n -eq 1) { return 'chaque jour' }; return "tous les $n jours" }
    if ($Sec % 3600 -eq 0) { $n = $Sec / 3600; if ($n -eq 1) { return 'toutes les heures' }; return "toutes les $n h" }
    if ($Sec % 60 -eq 0) { return "toutes les $($Sec / 60) min" }
    if ($Sec -gt 60) { return "toutes les $([math]::Floor($Sec / 60)) min $($Sec % 60) s" }
    return "toutes les $Sec s"
}

# « 15 s », « 3 min », « 2 h », « 1 jour », « 7 jours »
# (09/12) PAS « Format-Duree » : ce nom est déjà celui de Collecte.ps1 (Depuis, Maintenant), et ce fichier, dot-sourcé
# après lui, l'écrasait — « rétabli après… », « non vu depuis… » et la fin du tour de relevé plantaient, et l'état de
# Phare n'était plus publié (page bloquée sur « Lecture de l'annuaire… »).
function Format-DureeCadence {
    param([int]$Sec)
    if ($Sec -gt 0 -and $Sec % 86400 -eq 0) { $n = $Sec / 86400; return "$n jour$(if ($n -gt 1) { 's' })" }
    if ($Sec -gt 0 -and $Sec % 3600 -eq 0) { return "$($Sec / 3600) h" }
    if ($Sec -gt 0 -and $Sec % 60 -eq 0) { return "$($Sec / 60) min" }
    return "$Sec s"
}

# Une fréquence demandée : '' si elle convient, sinon ce qui ne va pas
function Test-Cadence {
    param([string]$Id, $Sec)
    $d = Get-DefCadence $Id
    if (-not $d) { return 'tâche inconnue' }
    $n = 0
    if (-not [int]::TryParse([string]$Sec, [ref]$n)) { return 'un nombre entier de secondes est attendu' }
    if ($n -lt [int]$d.min) { return "au moins $(Format-DureeCadence ([int]$d.min)) entre deux passages pour cette tâche" }
    if ($n -gt [int]$d.max) { return "au plus $(Format-DureeCadence ([int]$d.max)) entre deux passages pour cette tâche" }
    return ''
}

# Le texte de $Partage.Cadences (ou de donnees/cadences.json) → @{ id = secondes } : les tâches connues, dans leurs bornes
function ConvertFrom-CadencesTexte {
    param([string]$Texte)
    Set-StrictMode -Off
    $r = @{}
    if (-not $Texte) { return $r }
    $o = $null; try { $o = $Texte | ConvertFrom-Json -ErrorAction Stop } catch { return $r }
    if ($o -and $o.PSObject.Properties.Name -contains 'taches') { $o = $o.taches }
    if (-not $o) { return $r }
    foreach ($p in $o.PSObject.Properties) {
        if (-not (Get-DefCadence ([string]$p.Name))) { continue }
        if (Test-Cadence -Id ([string]$p.Name) -Sec $p.Value) { continue }
        $r[[string]$p.Name] = [int]$p.Value
    }
    return $r
}

function Read-Cadences {
    param([Parameter(Mandatory)][string]$Chemin)
    if (-not [IO.File]::Exists($Chemin)) { return @{} }
    try { return ConvertFrom-CadencesTexte ([IO.File]::ReadAllText($Chemin)) } catch { return @{} }
}

# Les fichiers lus par les scripts de l'hôte : donnees/cadence-<tâche> (un nombre de secondes), retiré sans réglage
function Sync-FichiersCadencesHote {
    param([Parameter(Mandatory)][string]$Dossier, [Parameter(Mandatory)][hashtable]$Cadences)
    foreach ($d in $script:CADENCES_DEFS) {
        if (-not $d.Contains('fichier')) { continue }
        $f = Join-Path $Dossier $d.fichier
        if ($Cadences.ContainsKey($d.id)) {
            $t = "$([int]$Cadences[$d.id])`n"
            if (-not [IO.File]::Exists($f) -or [IO.File]::ReadAllText($f) -ne $t) { [IO.File]::WriteAllText("$f.tmp", $t); [IO.File]::Move("$f.tmp", $f, $true) }
        }
        elseif ([IO.File]::Exists($f)) { [IO.File]::Delete($f) }
    }
}

function Save-Cadences {
    param([Parameter(Mandatory)][string]$Chemin, [Parameter(Mandatory)][hashtable]$Cadences, [string]$Par = '')
    $t = [ordered]@{}
    foreach ($k in @($Cadences.Keys | Sort-Object)) { $t[$k] = [int]$Cadences[$k] }
    $o = [ordered]@{ taches = $t; modifie = [ordered]@{ par = $Par; le = (Get-Date).ToString('o') } }
    try {
        [IO.File]::WriteAllText("$Chemin.tmp", (ConvertTo-Json -InputObject $o -Depth 4))
        [IO.File]::Move("$Chemin.tmp", $Chemin, $true)
        Sync-FichiersCadencesHote -Dossier ([IO.Path]::GetDirectoryName($Chemin)) -Cadences $Cadences
        return $true
    } catch { return $false }
}

# Le texte publié pour la collecte : le seul dictionnaire { id: secondes }
function ConvertTo-CadencesTexte {
    param([hashtable]$Cadences)
    $t = [ordered]@{}
    foreach ($k in @($Cadences.Keys | Sort-Object)) { $t[$k] = [int]$Cadences[$k] }
    return (ConvertTo-Json -InputObject $t -Compress)
}

# La page : chaque tâche réglable porte « cadence » { sec, defaut, min, max, modifiable, demandee, note }.
# $Defauts : @{ id = secondes } (les valeurs d'origine des travaux de Phare, config.json compris).
function Add-CadencesBilan {
    param([Parameter(Mandatory)]$Bilan, [hashtable]$Demandees = @{}, [hashtable]$Defauts = @{})
    Set-StrictMode -Off
    foreach ($g in @($Bilan.groupes)) {
        foreach ($t in @($g.taches)) {
            $d = Get-DefCadence ([string]$t.id)
            if (-not $d) { continue }
            $dem = if ($Demandees.ContainsKey($d.id)) { [int]$Demandees[$d.id] } else { $null }
            $def = if ($Defauts.ContainsKey($d.id)) { [int]$Defauts[$d.id] } elseif ($d.Contains('defaut')) { [int]$d.defaut } else { 0 }
            $c = [ordered]@{ sec = 0; defaut = $def; min = [int]$d.min; max = [int]$d.max; modifiable = $true; demandee = $dem; note = '' }
            if ($d.id.StartsWith('hote:')) {
                $app = $t['cadenceAppliquee']
                if ($null -eq $app) {
                    $c.modifiable = $false
                    $c.sec = $(if ($dem) { $dem } else { $def })
                    $c.note = 'Pour régler sa fréquence depuis Phare, réinstaller le lecteur du serveur : sudo sh outils/conteneurs/installer-versions-conteneurs.sh --donnees <dossier de données de Phare>'
                }
                else {
                    $base = [int]$t['cadenceBase']; if ($base -gt $c.min) { $c.min = $base }
                    $c.sec = $(if ($dem) { $dem } else { $def })
                    if ([int]$app -ne $c.sec) { $c.note = "nouvelle fréquence prise en compte au prochain passage (elle était $(Format-Cadence ([int]$app)))" }
                    $t.quand = Format-Cadence $c.sec
                }
            }
            else { $c.sec = $(if ($dem) { $dem } else { $def }) }
            $t['cadence'] = $c
        }
    }
}
