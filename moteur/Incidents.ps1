# Phare — historique des incidents et disponibilité.
#
# Ce que Centreon appelait « rapports de disponibilité » : quand est-ce tombé,
# combien de temps, qui s'en est occupé, et au bout du compte quelle part du
# temps chaque machine, chaque site, est resté joignable.
#
# Rien de nouveau n'est stocké : tout se reconstitue à partir du journal
# (donnees\journal.jsonl), où le collecteur écrit chaque ouverture, aggravation
# et clôture d'alerte (Merge-Alertes). Le journal est déjà conservé un an et
# c'est lui qui fait foi ; un second magasin finirait par le contredire.
#
# Ces fonctions tournent dans le fil HTTP de Phare.ps1, sous StrictMode Latest :
# chaque fonction publique coupe StrictMode pour elle-même, car les
# enregistrements relus du JSON n'ont pas tous les mêmes champs.
#
# RÈGLE DE RAPPROCHEMENT (événements d'alerte -> incidents)
#  1. Depuis le 2026-10-20, chaque événement porte `id` = « ip|type » : c'est la
#     clé de l'incident, sans ambiguïté.
#  2. Les événements plus anciens n'ont pas d'id. Leur clé est « cible|type »,
#     le type étant DÉDUIT de la raison (« Injoignable… » -> injoignable,
#     « Non vu depuis… » -> non-vu, « Espace disque faible : C: » -> disque-C…),
#     avec les mêmes noms que les id d'aujourd'hui : un incident ouvert avant le
#     20 et refermé après se recolle tout seul. Une raison non reconnue (contrôles
#     d'infrastructure surtout) donne la clé « cible|raison:<raison normalisée> »
#     (chiffres neutralisés, pour que « Non vu depuis 148 j » et « … 149 j » ne
#     fassent qu'un).
#  3. Un événement daté sans incident ouvert à sa clé cherche, chez la même cible,
#     un incident ancien (sans id) de la même famille : même raison d'abord,
#     sinon le plus ancien. C'est ce qui rattrape une raison qui a dérivé entre
#     l'ouverture et la clôture (« LDAP fermé » devenu « LDAP, SMB fermés »).
#  4. Une clôture sans ouverture connue (alerte ouverte avant que le journal ne
#     garde les alertes, ou ouverture purgée au bout d'un an) devient un incident
#     dont le début est ESTIMÉ d'après le libellé (« rétabli après 3 h » : au
#     moins trois heures) ; il est marqué debutEstime.
#  5. Un même hôte qui porte en même temps deux alertes de même type déduit (un
#     contrôle d'infrastructure et le ping de la machine, avant le 20 octobre)
#     ne fait qu'un incident : c'est la limite de la déduction, sans id.
#  6. Les acquittements n'ont ni id ni cible : on les rattache par le NOM affiché
#     (« NOM : alerte acquittée par X »), parmi les incidents ouverts à cet
#     instant, en préférant la même raison puis la même famille.
#  7. Les alertes de gravité « inconnu » (contrôle dont on ne savait rien, avant
#     qu'on cesse de les lever) ne sont pas des incidents : elles servent à
#     apparier les clôtures, puis sont écartées des rapports.

# Pas de Set-StrictMode ici : chargé dans le fil HTTP (déjà en mode strict), il
# imposerait sinon son mode à qui le charge. Chaque fonction publique règle le sien.
try { Add-Type -AssemblyName System.Text.Json -ErrorAction SilentlyContinue } catch {}

# --------------------------------------------------------------------------
#  Familles d'incidents : regroupent les types fins (disque-C, service-NTDS,
#  infra-CERT-…) en catégories lisibles pour le filtre et les tableaux.
#  L'ordre est celui du menu.
# --------------------------------------------------------------------------
$script:FAMILLES_INCIDENT = [ordered]@{
    'injoignable'     = 'Injoignable'
    'instable'        = 'Liaison qui bascule'
    'liaison'         = 'Qualité de liaison'
    'non-vu'          = 'Non vu'
    'metriques'       = 'Métriques perdues'
    'disque'          = 'Espace disque'
    'prevision'       = 'Disque bientôt plein'
    'ram'             = 'Mémoire'
    'cpu'             = 'Processeur'
    'service'         = 'Service arrêté'
    'service-imprevu' = 'Service non prévu'
    'compteur'        = 'Compteur'
    'ports'           = 'Ports de switch'
    'unifi'           = 'Équipement UniFi'
    'wifi'            = 'Wi-Fi'
    'onduleur'        = 'Onduleur'
    'certificat'      = 'Certificat'
    'hors-support'    = 'Hors support'
    'infra'           = 'Contrôle d''infrastructure'
    'tache'           = 'Tâche planifiée'   # (ADRIA, 07/12/2026) TachesServeurs.ps1
    'autre'           = 'Autre'
}

# Gravités, de la moins à la plus grave. « inconnu » existe dans les anciens
# journaux : il compte pour apparier, jamais comme incident.
$script:RANG_GRAVITE_INCIDENT = @{ 'inconnu' = 0; 'info' = 0; 'alerte' = 1; 'critique' = 2 }

# Fenêtres proposées, comme dans Centreon : la semaine, le mois, le trimestre, l'année.
$script:FENETRES_INCIDENT = @(7, 30, 90, 365)

# Seuils de lecture de la disponibilité (glyphe de la ligne). 99,9 % = 43 min
# d'arrêt par mois, 99 % = plus de 7 h : les deux paliers usuels d'un contrat
# de service. Ils ne servent qu'à l'affichage, pas au calcul.
$script:SEUILS_DISPO_INCIDENT = @{ ok = 99.9; alerte = 99.0 }

$script:RE_DATE_INCIDENT = [regex]::new('"date"\s*:\s*"([^"]+)"', [Text.RegularExpressions.RegexOptions]::Compiled)
$script:RE_CHIFFRES_INCIDENT = [regex]::new('\d+(?:[.,]\d+)?', [Text.RegularExpressions.RegexOptions]::Compiled)

# Raison -> type, pour les événements d'avant les id. Les noms rendus sont
# EXACTEMENT ceux des id d'aujourd'hui (Get-AlertesMachine), pour que les deux
# époques se recollent.
$script:REGLES_TYPE_INCIDENT = @(
    @{ re = '^Injoignable\b'; type = 'injoignable' }
    @{ re = '^Site .+ coupé : le '; type = 'injoignable' }          # raison réécrite par Resolve-Dependances
    @{ re = '^Liaison instable : \d+ changements'; type = 'instable' }
    @{ re = '^Liaison instable : '; type = 'lien-gigue' }
    @{ re = '^Liaison dégradée'; type = 'lien-latence' }
    @{ re = '^Pertes de paquets'; type = 'lien-pertes' }
    @{ re = '^Non vu depuis'; type = 'non-vu' }
    @{ re = '^Métriques indisponibles'; type = 'metriques' }
    @{ re = '^Mémoire (saturée|élevée)'; type = 'ram' }
    @{ re = '^Processeur à'; type = 'cpu' }
    @{ re = '^(Service non prévu|Port\(s\) ouvert\(s\) hors schéma)'; type = 'service-imprevu' }
    @{ re = '^Onduleur sur batterie'; type = 'onduleur-batterie' }
    @{ re = '^Batterie de l''onduleur'; type = 'onduleur-charge' }
    @{ re = '^Autonomie de l''onduleur'; type = 'onduleur-autonomie' }
    @{ re = '^Onduleur chargé'; type = 'onduleur-sortie' }
    @{ re = ' plein dans \d+ jours? au rythme'; type = 'disque-prevision' }
    @{ re = '^Certificat'; type = 'certificat' }
    @{ re = ' hors support depuis '; type = 'hors-support' }
    @{ re = '^Page web injoignable'; type = 'page-web' }            # (lot 280)
)

$script:IncidentsCache = $null      # reconstitution en cours (voir Update-CacheIncidents)
$script:IncidentsMachines = $null   # index de l'inventaire (voir Get-IndexMachinesIncidents)

# --------------------------------------------------------------------------
#  Petits outils
# --------------------------------------------------------------------------

# Date -> secondes depuis l'époque Unix. Les dates du journal sont relues TELLES
# QU'ÉCRITES (chaîne ISO avec décalage) : ConvertFrom-Json les transformerait en
# [datetime], et repasser une date par [string] a déjà décalé des jours entiers
# dans Phare (le bug des « 148 jours »).
function ConvertTo-EpochIncident {
    param($Valeur)
    if ($null -eq $Valeur) { return $null }
    if ($Valeur -is [datetimeoffset]) { return $Valeur.ToUnixTimeMilliseconds() / 1000.0 }
    if ($Valeur -is [datetime]) { return ([datetimeoffset]$Valeur).ToUnixTimeMilliseconds() / 1000.0 }
    $s = [string]$Valeur
    if (-not $s) { return $null }
    $o = [datetimeoffset]::MinValue
    if ([datetimeoffset]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$o)) {
        return $o.ToUnixTimeMilliseconds() / 1000.0
    }
    return $null
}

function ConvertTo-IsoIncident {
    param($Epoch)
    if ($null -eq $Epoch) { return $null }
    return [datetimeoffset]::FromUnixTimeMilliseconds([long][math]::Round([double]$Epoch * 1000)).ToLocalTime().ToString('o')
}

# Raison comparable d'un cycle à l'autre : chiffres neutralisés, casse et
# espaces aplanis. « Non vu depuis 148 j » et « Non vu depuis 149 j » sont la
# même alerte.
function Get-RaisonNormaliseeIncident {
    param([string]$Raison)
    if (-not $Raison) { return '' }
    $s = $script:RE_CHIFFRES_INCIDENT.Replace($Raison.ToLowerInvariant(), '#')
    return ($s -replace '\s+', ' ').Trim()
}

function Get-TypeIncidentDepuisRaison {
    param([string]$Raison)
    if (-not $Raison) { return 'raison:' }
    foreach ($r in $script:REGLES_TYPE_INCIDENT) {
        if ($Raison -match $r.re) { return $r.type }
    }
    # types dont le nom porte une partie variable : on la reconstruit comme
    # Get-AlertesMachine construit son « slug »
    $m = [regex]::Match($Raison, '^Espace disque faible : (\S+)')
    if ($m.Success) { return 'disque-' + ($m.Groups[1].Value -replace '[^A-Za-z0-9]', '') }
    if ($Raison -match '^Service arrêté : ') {
        $m = [regex]::Match($Raison, '\(([^()]+)\)\s*$')
        $nomSvc = if ($m.Success) { $m.Groups[1].Value } else { $Raison.Substring('Service arrêté : '.Length) }
        return 'service-' + ($nomSvc -replace '[^A-Za-z0-9]', '')
    }
    $m = [regex]::Match($Raison, '^Port (\S+) hors service')
    if ($m.Success) { return 'port-' + ($m.Groups[1].Value -replace '[^A-Za-z0-9]', '') }
    return 'raison:' + (Get-RaisonNormaliseeIncident $Raison)
}

function Get-FamilleIncident {
    param([string]$Type, [string]$Raison = '')
    switch -regex ($Type) {
        '^injoignable$'      { return 'injoignable' }
        '^instable$'         { return 'instable' }
        '^lien-'             { return 'liaison' }
        '^non-vu$'           { return 'non-vu' }
        '^metriques$'        { return 'metriques' }
        '^disque-prevision$' { return 'prevision' }
        '^disque-'           { return 'disque' }
        '^ram$'              { return 'ram' }
        '^cpu$'              { return 'cpu' }
        '^service-imprevu$'  { return 'service-imprevu' }
        '^service-'          { return 'service' }
        '^compteur-'         { return 'compteur' }
        '^(port-|poe$)'      { return 'ports' }
        '^unifi-'            { return 'unifi' }
        '^wifi-'             { return 'wifi' }
        '^onduleur-'         { return 'onduleur' }
        '^certificat$'       { return 'certificat' }
        '^infra-CERT'        { return 'certificat' }
        '^infra-'            { return 'infra' }
        '^hors-support$'     { return 'hors-support' }
        '^suspect-'          { return 'suspect' }   # (lot 104) équipements suspects
        '^taches?-'          { return 'tache' }     # (ADRIA) tâches planifiées des serveurs
        '^page-web$'         { return 'page-web' }  # (lot 280) page web surveillée
    }
    if ($Raison -match '^Tâches? planifiées? ') { return 'tache' }
    if ($Raison -match '^(Service injoignable|Contrôle en échec)') { return 'infra' }
    if ($Raison -match '^Certificat') { return 'certificat' }
    return 'autre'
}

# Nom affiché de la cible, tel que le collecteur l'a écrit : « NOM : raison » à
# l'ouverture, « NOM rétabli après 3 h » à la clôture.
function Get-NomDepuisLibelleIncident {
    param([string]$Libelle, [string]$Raison, [bool]$Cloture)
    if (-not $Libelle) { return '' }
    if ($Cloture) {
        $m = [regex]::Match($Libelle, '^(.*) rétabli(?: après .*)?$')
        if ($m.Success) { return $m.Groups[1].Value }
        return $Libelle
    }
    if ($Raison -and $Libelle.EndsWith(' : ' + $Raison)) { return $Libelle.Substring(0, $Libelle.Length - $Raison.Length - 3) }
    $i = $Libelle.IndexOf(' : ')
    if ($i -gt 0) { return $Libelle.Substring(0, $i) }
    return $Libelle
}

# « rétabli après 3 h » -> 10 800 s. Format-Duree arrondit à l'unité inférieure :
# c'est donc une durée MINIMALE, la seule chose qu'on puisse affirmer.
function Get-DureeLibelleIncident {
    param([string]$Libelle)
    if (-not $Libelle) { return $null }
    $m = [regex]::Match($Libelle, 'rétabli après (\d+) (j|h|min)$')
    if ($m.Success) {
        $n = [double]$m.Groups[1].Value
        switch ($m.Groups[2].Value) { 'j' { return $n * 86400 } 'h' { return $n * 3600 } default { return $n * 60 } }
    }
    if ($Libelle -match 'rétabli après quelques secondes$') { return 0.0 }
    return $null
}

# Lecture d'un champ sur un dictionnaire OU un objet relu du JSON.
function Get-ChampIncident {
    param($Objet, [string]$Cle)
    if ($null -eq $Objet) { return $null }
    if ($Objet -is [System.Collections.IDictionary]) { if ($Objet.Contains($Cle)) { return $Objet[$Cle] }; return $null }
    $p = $Objet.PSObject.Properties[$Cle]
    if ($p) { return $p.Value }
    return $null
}

# Longueur totale d'une union d'intervalles (chevauchements comptés une fois).
# Deux tableaux parallèles plutôt qu'un tableau de paires : un double[] seul
# dans un pipeline PowerShell se déplie, et le tri casserait les paires.
function Measure-UnionIntervallesIncident {
    param([double[]]$Debuts, [double[]]$Fins)
    if ($null -eq $Debuts -or $Debuts.Length -eq 0) { return 0.0 }
    $d = [double[]]$Debuts.Clone(); $f = [double[]]$Fins.Clone()
    [Array]::Sort($d, $f)
    $total = 0.0; $cd = $d[0]; $cf = $f[0]
    for ($k = 1; $k -lt $d.Length; $k++) {
        if ($d[$k] -le $cf) { if ($f[$k] -gt $cf) { $cf = $f[$k] } }
        else { $total += ($cf - $cd); $cd = $d[$k]; $cf = $f[$k] }
    }
    $total += ($cf - $cd)
    return $total
}

# Disponibilité en pourcentage, ARRONDIE VERS LE BAS au millième : un parc à
# 99,9996 % ne doit jamais s'afficher « 100 % », qui voudrait dire « aucun arrêt ».
function Get-PourcentDispoIncident {
    param([double]$Indispo, [double]$Observe)
    if ($Observe -le 0) { return $null }
    $r = 1.0 - ($Indispo / $Observe)
    if ($r -lt 0) { $r = 0.0 }
    if ($r -gt 1) { $r = 1.0 }
    # le petit epsilon absorbe l'erreur des flottants : 0,999 × 100 000 vaut
    # 99 899,999… et deviendrait 99,899 % au lieu de 99,9 %
    return [math]::Floor($r * 100000.0 + 1e-6) / 1000.0
}

# Moyenne de pourcentages, arrondie vers le bas au millième (même raison).
function Get-MoyenneDispoIncident {
    param($Valeurs)
    $s = 0.0; $n = 0
    foreach ($v in @($Valeurs)) { if ($null -ne $v) { $s += [double]$v; $n++ } }
    if ($n -eq 0) { return $null }
    return [math]::Floor(($s / $n) * 1000.0 + 1e-6) / 1000.0
}

# --------------------------------------------------------------------------
#  Reconstitution des incidents à partir du journal
# --------------------------------------------------------------------------

function New-EtatIncidents {
    param([string]$Chemin)
    return @{
        Chemin = $Chemin
        Offset = [long]0        # octets déjà analysés (lignes COMPLÈTES seulement)
        Tete = ''               # 256 premiers octets (base64) : détecte une réécriture
        Queue = ''              # 64 octets avant Offset (base64) : idem
        Ouverts = @{}           # clé -> incident en cours
        Liste = [System.Collections.Generic.List[object]]::new()
        NbHerites = 0           # incidents ouverts sans id (anciens événements)
        Silences = @{}          # ip -> fin prévue de la mise en silence (epoch)
        AcqOrphelins = @{}      # « nom|famille » -> acquittement d'une alerte dont on n'a pas vu l'ouverture
        Demarrages = [System.Collections.Generic.List[double]]::new()   # « Surveillance démarrée »
        PremiereT = $null       # date de la première ligne du journal
        DerniereT = $null       # date du dernier événement d'alerte lu
        Lignes = [long]0
        LignesAlerte = [long]0
        Revision = 0            # augmente à chaque changement : sert d'empreinte
        Analyse = @{ mode = ''; ms = 0; lignes = 0 }
    }
}

function ConvertFrom-LigneIncident {
    param([string]$Ligne)
    $o = $null
    try { $o = ConvertFrom-Json -InputObject $Ligne -ErrorAction Stop } catch { return $null }
    if ($null -eq $o) { return $null }
    $m = $script:RE_DATE_INCIDENT.Match($Ligne)
    if (-not $m.Success) { return $null }
    $t = ConvertTo-EpochIncident $m.Groups[1].Value
    if ($null -eq $t) { return $null }
    return @{
        date = $m.Groups[1].Value; t = $t
        categorie = [string]$o.categorie; libelle = [string]$o.libelle
        id = [string]$o.id; cible = [string]$o.cible
        de = [string]$o.de; vers = [string]$o.vers; raison = [string]$o.raison
    }
}

function New-IncidentDepuisEvenement {
    param($Etat, $Evt, [string]$Cle, [string]$Type, [double]$DebutT, [string]$Debut, [bool]$Estime)
    $famille = Get-FamilleIncident -Type $Type -Raison $Evt.raison
    $inc = @{
        cle = $Cle; id = $(if ($Evt.id) { $Evt.id } else { '' }); cible = $Evt.cible
        nom = ''; type = $Type; famille = $famille
        gravite = ''; graviteMax = ''; raison = $Evt.raison; raisonNorm = (Get-RaisonNormaliseeIncident $Evt.raison)
        debutT = $DebutT; debut = $Debut; finT = $null; fin = $null
        debutEstime = $Estime; finEstimee = $false
        acqPar = $null; acqLe = $null; silence = $false
        vuT = $Evt.t; evenements = 0
    }
    if ($Evt.cible -and $Etat.Silences.ContainsKey($Evt.cible) -and [double]$Etat.Silences[$Evt.cible] -ge $DebutT) { $inc.silence = $true }
    return $inc
}

# Incident ancien (sans id) de la même cible, pour un événement qui n'a pas
# trouvé d'incident ouvert à sa clé : voir la règle 3 en tête de fichier.
function Find-IncidentHeriteIncident {
    param($Etat, [string]$Cible, [string]$Famille, [string]$RaisonNorm, [bool]$AvecId)
    # même raison d'abord ; sinon celle qui partage le plus long début avec la
    # nouvelle (« ldap fermé » devenu « ldap, dns fermés » retrouve LDAP et non
    # SMB) ; à égalité, le plus ancien
    $meilleur = $null; $prefMax = -1
    foreach ($i in $Etat.Ouverts.Values) {
        if ($i.cible -ne $Cible -or $i.famille -ne $Famille) { continue }
        if ($AvecId -and $i.id) { continue }
        if ($i.raisonNorm -eq $RaisonNorm) { return $i }
        $a = [string]$i.raisonNorm; $n = [math]::Min($a.Length, $RaisonNorm.Length); $p = 0
        while ($p -lt $n -and $a[$p] -eq $RaisonNorm[$p]) { $p++ }
        if ($p -gt $prefMax -or ($p -eq $prefMax -and $i.debutT -lt $meilleur.debutT)) { $meilleur = $i; $prefMax = $p }
    }
    return $meilleur
}

function Set-CleIncident {
    param($Etat, $Inc, [string]$NouvelleCle, [string]$Id)
    [void]$Etat.Ouverts.Remove($Inc.cle)
    $Inc.cle = $NouvelleCle
    if ($Id -and -not $Inc.id) { $Inc.id = $Id; $Etat.NbHerites-- }
    $Etat.Ouverts[$NouvelleCle] = $Inc
}

function Add-EvenementAlerteIncident {
    param($Etat, $Evt)
    $id = $Evt.id
    $type = if ($id -and $id.Contains('|')) { $id.Substring($id.IndexOf('|') + 1) } else { Get-TypeIncidentDepuisRaison $Evt.raison }
    $cle = if ($id) { $id } else { "$($Evt.cible)|$type" }
    $cloture = ($Evt.vers -eq 'ok')
    # un changement de gravité (« de » renseigné) suppose un incident déjà ouvert
    $changement = (-not $cloture) -and $Evt.de -and $Evt.de -ne 'ok'
    $nom = Get-NomDepuisLibelleIncident -Libelle $Evt.libelle -Raison $Evt.raison -Cloture $cloture
    $famille = Get-FamilleIncident -Type $type -Raison $Evt.raison
    $rn = Get-RaisonNormaliseeIncident $Evt.raison
    $Etat.LignesAlerte++
    $Etat.DerniereT = $Evt.t

    $inc = $null
    if ($Etat.Ouverts.ContainsKey($cle)) { $inc = $Etat.Ouverts[$cle] }
    elseif ($Etat.NbHerites -gt 0 -and $Evt.cible) {
        # règle 3 : un ancien incident de la même cible et de la même famille.
        # Jamais pour une OUVERTURE ordinaire : deux contrôles distincts du même
        # hôte (« LDAP fermé », « SMB fermé ») sont deux incidents. Une ouverture
        # avec id ne reprend un ancien incident que s'il dit exactement la même chose.
        $cand = Find-IncidentHeriteIncident -Etat $Etat -Cible $Evt.cible -Famille $famille -RaisonNorm $rn -AvecId ([bool]$id)
        if ($null -ne $cand -and ($cloture -or $changement -or ($id -and $cand.raisonNorm -eq $rn))) {
            $inc = $cand
            Set-CleIncident -Etat $Etat -Inc $inc -NouvelleCle $cle -Id $id
        }
    }

    if ($cloture) {
        if ($null -ne $inc) {
            $inc.finT = $Evt.t; $inc.fin = $Evt.date; $inc.vuT = $Evt.t; $inc.evenements++
            if ($id -and -not $inc.id) { $inc.id = $id; $Etat.NbHerites-- }
            if ($nom -and -not $inc.nom) { $inc.nom = $nom }
            [void]$Etat.Ouverts.Remove($inc.cle)
            if (-not $inc.id) { $Etat.NbHerites-- }
        }
        else {
            # règle 4 : clôture sans ouverture connue -> début estimé d'après le libellé
            $duree = Get-DureeLibelleIncident $Evt.libelle
            $debT = if ($null -ne $duree) { $Evt.t - $duree } else { $Evt.t }
            $inc = New-IncidentDepuisEvenement -Etat $Etat -Evt $Evt -Cle $cle -Type $type -DebutT $debT -Debut (ConvertTo-IsoIncident $debT) -Estime $true
            $g = if ($script:RANG_GRAVITE_INCIDENT.ContainsKey($Evt.de)) { $Evt.de } else { 'alerte' }
            $inc.gravite = $g; $inc.graviteMax = $g; $inc.nom = $nom
            $inc.finT = $Evt.t; $inc.fin = $Evt.date; $inc.evenements = 1
            $ko = $nom.ToLowerInvariant() + '|' + $famille
            if ($Etat.AcqOrphelins.ContainsKey($ko)) {
                $ac = $Etat.AcqOrphelins[$ko]
                $inc.acqPar = $ac.par; $inc.acqLe = $ac.le
                $Etat.AcqOrphelins.Remove($ko)
            }
            $Etat.Liste.Add($inc)
        }
        $Etat.Revision++
        return
    }

    $vers = $Evt.vers
    $rang = if ($script:RANG_GRAVITE_INCIDENT.ContainsKey($vers)) { $script:RANG_GRAVITE_INCIDENT[$vers] } else { 1 }
    if ($null -ne $inc) {
        # aggravation, amélioration, ou réouverture d'une alerte que le magasin
        # avait oubliée (alertes.json remis à zéro) : c'est le MÊME incident
        $rangMax = if ($script:RANG_GRAVITE_INCIDENT.ContainsKey($inc.graviteMax)) { $script:RANG_GRAVITE_INCIDENT[$inc.graviteMax] } else { 1 }
        if ($rang -gt $rangMax -or -not $inc.graviteMax) { $inc.graviteMax = $vers; $inc.raison = $Evt.raison; $inc.raisonNorm = $rn }
        $inc.gravite = $vers
        if ($nom) { $inc.nom = $nom }
        if ($id -and -not $inc.id) { $inc.id = $id; $Etat.NbHerites-- }
        $inc.vuT = $Evt.t; $inc.evenements++
    }
    else {
        # ouverture ; un changement de gravité sans ouverture connue (de non vide)
        # ouvre un incident dont le vrai début est antérieur : il est marqué estimé
        $estime = [bool]($Evt.de -and $Evt.de -ne 'ok')
        $inc = New-IncidentDepuisEvenement -Etat $Etat -Evt $Evt -Cle $cle -Type $type -DebutT $Evt.t -Debut $Evt.date -Estime $estime
        $inc.gravite = $vers; $inc.graviteMax = $vers; $inc.nom = $nom; $inc.evenements = 1
        $Etat.Ouverts[$cle] = $inc
        $Etat.Liste.Add($inc)
        if (-not $id) { $Etat.NbHerites++ }
    }
    $Etat.Revision++
}

# Acquittements : « NOM : alerte acquittée par QUI », « NOM : acquittement
# retiré », « NOM : acquittement levé (aggravation) ». Ni id ni cible (sauf le
# dernier) : voir la règle 6.
function Add-EvenementAcquittementIncident {
    param($Etat, $Evt)
    $m = [regex]::Match($Evt.libelle, '^(?<nom>.*) : (?<quoi>alerte acquittée(?: par (?<par>.*))?|acquittement retiré|acquittement levé.*)$')
    if (-not $m.Success) { return }
    $nom = $m.Groups['nom'].Value
    $quoi = $m.Groups['quoi'].Value
    $rn = Get-RaisonNormaliseeIncident $Evt.raison
    $famille = Get-FamilleIncident -Type (Get-TypeIncidentDepuisRaison $Evt.raison) -Raison $Evt.raison

    $choix = $null; $note = -1
    foreach ($i in $Etat.Ouverts.Values) {
        $memeCible = ($Evt.cible -and $i.cible -eq $Evt.cible)
        if (-not $memeCible -and $i.nom -ne $nom -and $i.cible -ne $nom) { continue }
        $n = 1
        if ($i.raisonNorm -eq $rn) { $n = 3 } elseif ($i.famille -eq $famille) { $n = 2 }
        if ($n -gt $note -or ($n -eq $note -and $i.debutT -gt $choix.debutT)) { $choix = $i; $note = $n }
    }
    $ko = $nom.ToLowerInvariant() + '|' + $famille
    if ($quoi.StartsWith('alerte acquitt')) {
        $par = if ($m.Groups['par'].Success) { $m.Groups['par'].Value } else { '' }
        if ($null -ne $choix) {
            # on garde la PREMIÈRE prise en charge : c'est elle qui dit combien de
            # temps l'incident est resté sans personne
            if (-not $choix.acqLe) { $choix.acqPar = $par; $choix.acqLe = $Evt.date }
        }
        else { $Etat.AcqOrphelins[$ko] = @{ par = $par; le = $Evt.date } }
    }
    elseif ($quoi -eq 'acquittement retiré') {
        # retiré à la main : la prise en charge n'a pas eu lieu
        if ($null -ne $choix) { $choix.acqPar = $null; $choix.acqLe = $null }
        [void]$Etat.AcqOrphelins.Remove($ko)
    }
    # « levé (aggravation) » : quelqu'un l'avait bien prise en charge, on le garde
    $Etat.Revision++
}

function Add-EvenementSilenceIncident {
    param($Etat, $Evt)
    $ip = $Evt.cible
    if (-not $ip) { return }
    if ($Evt.vers -eq 'silence') {
        $h = 2.0
        $m = [regex]::Match($Evt.libelle, 'pour (\d+) h')
        if ($m.Success) { $h = [double]$m.Groups[1].Value }
        $Etat.Silences[$ip] = $Evt.t + $h * 3600
        # un incident en cours sur cette machine passe « sous intervention »
        foreach ($i in $Etat.Ouverts.Values) { if ($i.cible -eq $ip) { $i.silence = $true } }
    }
    else { [void]$Etat.Silences.Remove($ip) }
    $Etat.Revision++
}

function Test-OctetsIncident {
    param([IO.FileStream]$Flux, [long]$Position, [string]$Attendu)
    if (-not $Attendu) { return $true }
    $ref = [Convert]::FromBase64String($Attendu)
    if ($Position -lt 0 -or $Position + $ref.Length -gt $Flux.Length) { return $false }
    $Flux.Position = $Position
    $lu = [byte[]]::new($ref.Length); $total = 0
    while ($total -lt $lu.Length) { $n = $Flux.Read($lu, $total, $lu.Length - $total); if ($n -le 0) { break }; $total += $n }
    if ($total -ne $ref.Length) { return $false }
    return ([Convert]::ToBase64String($lu) -eq $Attendu)
}

function Get-OctetsIncident {
    param([IO.FileStream]$Flux, [long]$Position, [int]$Longueur)
    if ($Longueur -le 0) { return '' }
    $Flux.Position = $Position
    $b = [byte[]]::new($Longueur); $total = 0
    while ($total -lt $Longueur) { $n = $Flux.Read($b, $total, $Longueur - $total); if ($n -le 0) { break }; $total += $n }
    if ($total -le 0) { return '' }
    return [Convert]::ToBase64String($b, 0, $total)
}

# Mots qui signalent une ligne utile. Tout le reste (relevés, connexions…) est
# du bruit pour l'historique des incidents.
$script:MOTS_CLES_INCIDENT = @('"Alerte"', '"Acquittement"', '"Silence"', 'Surveillance d')

# Applique les lignes utiles d'un bloc de texte, DANS L'ORDRE du fichier.
# Le journal est fait, pour l'essentiel, de relevés : les parcourir une à une en
# PowerShell coûtait ~20 µs chacune, plus de 4 s pour une année. On saute donc
# d'une ligne utile à la suivante avec IndexOf, qui balaie le texte en code
# natif (prochaine occurrence de chaque mot-clé, on traite la plus proche).
# Seules ces lignes-là sont désérialisées.
function Invoke-LignesUtilesIncident {
    param($Etat, [string]$Texte)
    $mots = $script:MOTS_CLES_INCIDENT
    $n = $mots.Count
    $proch = [int[]]::new($n)
    for ($k = 0; $k -lt $n; $k++) { $proch[$k] = $Texte.IndexOf($mots[$k], [StringComparison]::Ordinal) }
    while ($true) {
        $min = -1
        for ($k = 0; $k -lt $n; $k++) { if ($proch[$k] -ge 0 -and ($min -lt 0 -or $proch[$k] -lt $min)) { $min = $proch[$k] } }
        if ($min -lt 0) { break }
        $deb = if ($min -gt 0) { $Texte.LastIndexOf([char]10, $min - 1) + 1 } else { 0 }
        $fin = $Texte.IndexOf([char]10, $min)
        if ($fin -lt 0) { $fin = $Texte.Length }
        $l = $Texte.Substring($deb, $fin - $deb)
        if ($deb -eq 0) { $l = $l.TrimStart([char]0xFEFF) }   # marque d'ordre d'octets éventuelle
        if ($l.Contains('"Alerte"')) {
            $e = ConvertFrom-LigneIncident $l
            if ($null -ne $e -and $e.categorie -eq 'Alerte') { Add-EvenementAlerteIncident -Etat $Etat -Evt $e }
        }
        elseif ($l.Contains('"Acquittement"')) {
            $e = ConvertFrom-LigneIncident $l
            if ($null -ne $e -and $e.categorie -eq 'Acquittement') { Add-EvenementAcquittementIncident -Etat $Etat -Evt $e }
        }
        elseif ($l.Contains('"Silence"')) {
            $e = ConvertFrom-LigneIncident $l
            if ($null -ne $e -and $e.categorie -eq 'Silence') { Add-EvenementSilenceIncident -Etat $Etat -Evt $e }
        }
        elseif ($l.Contains('"Phare"')) {
            # redémarrage de Phare : sert à borner une clôture jamais écrite
            $md = $script:RE_DATE_INCIDENT.Match($l)
            if ($md.Success) { $td = ConvertTo-EpochIncident $md.Groups[1].Value; if ($null -ne $td) { $Etat.Demarrages.Add([double]$td) } }
        }
        # chaque mot-clé repart après cette ligne
        for ($k = 0; $k -lt $n; $k++) {
            if ($proch[$k] -ge 0 -and $proch[$k] -lt $fin) { $proch[$k] = $Texte.IndexOf($mots[$k], $fin, [StringComparison]::Ordinal) }
        }
    }
}

# Lit les lignes COMPLÈTES ajoutées depuis Etat.Offset, par blocs, et les
# applique. Une ligne en cours d'écriture par le collecteur (sans fin de ligne)
# est laissée pour la prochaine fois.
function Read-LignesIncidents {
    param($Etat, [IO.FileStream]$Flux)
    $utf8 = [Text.UTF8Encoding]::new($false)
    $Flux.Position = $Etat.Offset
    $bloc = [byte[]]::new(4MB)
    $reste = 0; $lues = 0
    $chercherPremiere = ($Etat.Offset -eq 0)
    while ($true) {
        if ($reste -ge $bloc.Length) {
            # ligne plus longue qu'un bloc (jamais vu, mais on ne la tronque pas)
            $plus = [byte[]]::new($bloc.Length * 2); [Array]::Copy($bloc, $plus, $reste); $bloc = $plus
        }
        $n = $Flux.Read($bloc, $reste, $bloc.Length - $reste)
        if ($n -le 0) { break }
        $total = $reste + $n
        $finLigne = [Array]::LastIndexOf($bloc, [byte]10, $total - 1)
        if ($finLigne -lt 0) { $reste = $total; continue }
        $texte = $utf8.GetString($bloc, 0, $finLigne + 1)
        # lignes complètes de ce bloc = nombre de fins de ligne (compté en natif)
        $lues += ($texte.Length - $texte.Replace("`n", '').Length)
        if ($chercherPremiere) {
            # date de la toute première ligne datée : début des données
            $p = 0
            while ($chercherPremiere -and $p -lt $texte.Length) {
                $q = $texte.IndexOf([char]10, $p); if ($q -lt 0) { $q = $texte.Length }
                $md = $script:RE_DATE_INCIDENT.Match($texte.Substring($p, $q - $p))
                if ($md.Success) { $Etat.PremiereT = ConvertTo-EpochIncident $md.Groups[1].Value; $chercherPremiere = $false }
                $p = $q + 1
            }
        }
        Invoke-LignesUtilesIncident -Etat $Etat -Texte $texte
        $Etat.Offset += ($finLigne + 1)
        $reste = $total - ($finLigne + 1)
        if ($reste -gt 0) { [Array]::Copy($bloc, $finLigne + 1, $bloc, 0, $reste) }
    }
    $Etat.Lignes += $lues
    if (-not $Etat.Tete) { $Etat.Tete = Get-OctetsIncident -Flux $Flux -Position 0 -Longueur ([int][math]::Min(256, $Etat.Offset)) }
    $lq = [int][math]::Min(64, $Etat.Offset)
    $Etat.Queue = Get-OctetsIncident -Flux $Flux -Position ($Etat.Offset - $lq) -Longueur $lq
    return $lues
}

# Tient la reconstitution à jour. Le journal ne fait que grandir entre deux
# purges : on ne relit que la FIN ajoutée depuis la dernière fois. Il n'est
# relu en entier qu'à la première demande, ou s'il a été réécrit (purge
# quotidienne Compress-Journal, restauration) — ce qu'on détecte à sa taille,
# à ses premiers octets et aux derniers octets déjà lus.
#
# Ouverture en partage lecture+écriture+suppression : le collecteur ajoute
# des lignes pendant qu'on lit, et la purge remplace le fichier ; un simple
# ReadLines bloquerait l'un ou l'autre.
function Update-CacheIncidents {
    param([Parameter(Mandatory)][string]$Chemin)
    Set-StrictMode -Off
    $chrono = [Diagnostics.Stopwatch]::StartNew()
    $c = $script:IncidentsCache
    if (-not [IO.File]::Exists($Chemin)) {
        $c = New-EtatIncidents -Chemin $Chemin
        $c.Analyse = @{ mode = 'absent'; ms = 0; lignes = 0 }
        $script:IncidentsCache = $c
        return $c
    }
    $fs = $null
    try {
        $fs = [IO.FileStream]::new($Chemin, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete), 65536)
        $taille = $fs.Length
        $complet = ($null -eq $c -or $c.Chemin -ne $Chemin -or $taille -lt $c.Offset)
        if (-not $complet -and $c.Offset -gt 0) {
            if (-not (Test-OctetsIncident -Flux $fs -Position 0 -Attendu $c.Tete)) { $complet = $true }
            elseif (-not (Test-OctetsIncident -Flux $fs -Position ($c.Offset - [Convert]::FromBase64String($c.Queue).Length) -Attendu $c.Queue)) { $complet = $true }
        }
        if ($complet) { $c = New-EtatIncidents -Chemin $Chemin; $script:IncidentsCache = $c }
        if ($taille -eq $c.Offset) {
            $c.Analyse = @{ mode = 'cache'; ms = [int]$chrono.ElapsedMilliseconds; lignes = 0 }
            return $c
        }
        $lues = Read-LignesIncidents -Etat $c -Flux $fs
        $c.Analyse = @{ mode = $(if ($complet) { 'complet' } else { 'increment' }); ms = [int]$chrono.ElapsedMilliseconds; lignes = $lues }
    }
    catch {
        # fichier momentanément inaccessible (remplacé par la purge à l'instant
        # même) : on rend ce qu'on avait, la prochaine demande relira
        if ($null -eq $c) { $c = New-EtatIncidents -Chemin $Chemin; $script:IncidentsCache = $c }
        $c.Analyse = @{ mode = 'erreur'; ms = [int]$chrono.ElapsedMilliseconds; lignes = 0; erreur = $_.Exception.Message }
    }
    finally { if ($null -ne $fs) { $fs.Dispose() } }
    return $c
}

function Clear-CacheIncidents {
    $script:IncidentsCache = $null
    $script:IncidentsMachines = $null
}

# Ids des alertes réellement actives (donnees\alertes.json, écrit par le
# collecteur). Un incident resté « en cours » dans le journal mais absent de ce
# magasin a été clos sans qu'on l'écrive (magasin remis à zéro, Phare arrêté) :
# Get-Incidents le referme alors à la meilleure date connue.
function Get-AlertesActivesIncident {
    param([string]$Chemin)
    Set-StrictMode -Off
    if (-not $Chemin -or -not [IO.File]::Exists($Chemin)) { return $null }
    try {
        $ids = @{}; $paires = @{}
        foreach ($a in @(ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Chemin)) -ErrorAction Stop)) {
            if ($null -eq $a -or -not $a.id) { continue }
            $ids[[string]$a.id] = $true
            $t = if ($a.type) { [string]$a.type } else { ([string]$a.id).Substring(([string]$a.id).IndexOf('|') + 1) }
            $paires[[string]$a.cible + '|' + (Get-FamilleIncident -Type $t -Raison ([string]$a.raison))] = $true
        }
        return @{ ids = $ids; paires = $paires }
    } catch { return $null }
}

# --------------------------------------------------------------------------
#  Fonctions publiques
# --------------------------------------------------------------------------

<#
.SYNOPSIS
  Incidents reconstitués depuis le journal, qui touchent la fenêtre [Depuis, Maintenant].
.DESCRIPTION
  Rend des tables (copies) : id, cle, cible, nom, type, famille, gravite (la plus
  haute atteinte), raison, debut/fin (ISO, fin vide si en cours), debutT/finT
  (epoch), dureeSec, enCours, acqPar/acqLe, debutEstime, finEstimee, silence.
  -Actives (résultat de Get-AlertesActivesIncident) referme les incidents
  « en cours » que le collecteur ne connaît plus.
#>
function Get-Incidents {
    param(
        [Parameter(Mandatory)][string]$CheminJournal,
        [datetime]$Depuis = (Get-Date).AddDays(-30),
        [datetime]$Maintenant = (Get-Date),
        $Actives = $null,
        [switch]$AvecInconnus
    )
    Set-StrictMode -Off
    $c = Update-CacheIncidents -Chemin $CheminJournal
    $depuisT = ConvertTo-EpochIncident $Depuis
    $nowT = ConvertTo-EpochIncident $Maintenant
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($i in $c.Liste) {
        if (-not $AvecInconnus -and $i.graviteMax -eq 'inconnu') { continue }
        if ($i.debutT -gt $nowT) { continue }
        $k = $i.Clone()
        # rapport « à une date passée » : ce qui se refermait après n'était pas clos
        if ($null -ne $k.finT -and [double]$k.finT -gt $nowT) { $k.finT = $null; $k.fin = $null }
        if ($null -eq $k.finT -and $null -ne $Actives) {
            # un incident daté d'un id doit retrouver CET id ; un ancien (sans id),
            # une alerte active de la même cible et de la même famille
            $connu = if ($k.id) { $Actives.ids.ContainsKey($k.id) }
                     else { $Actives.ids.ContainsKey($k.cle) -or $Actives.paires.ContainsKey([string]$k.cible + '|' + $k.famille) }
            if (-not $connu) {
                # clos sans être écrit : au plus tard au redémarrage suivant son
                # dernier signe de vie (une clôture n'échappe au journal que si
                # Phare était arrêté), sinon à ce dernier signe de vie
                $borne = $null
                foreach ($d in $c.Demarrages) { if ($d -gt $k.vuT) { $borne = $d; break } }
                if ($null -eq $borne) { $borne = $k.vuT }
                $k.finT = [double]$borne; $k.fin = ConvertTo-IsoIncident $borne; $k.finEstimee = $true
            }
        }
        if ($null -ne $k.finT -and $k.finT -lt $depuisT) { continue }
        $finEff = if ($null -ne $k.finT) { [double]$k.finT } else { $nowT }
        $k.dureeSec = [math]::Max(0.0, $finEff - [double]$k.debutT)
        $k.enCours = ($null -eq $k.finT)
        $k.familleLibelle = [string]$script:FAMILLES_INCIDENT[$k.famille]
        $out.Add($k)
    }
    return $out.ToArray()
}

# Index de l'inventaire : ip -> { nom, site, type, surveille… }. L'inventaire
# publié pèse près d'un Mo et change à chaque passage du moniteur (dernière vue,
# latence) : on ne le relit qu'au plus une fois par minute — un nom ou un site
# changé apparaît donc dans les rapports avec au plus une minute de retard.
function New-IndexMachinesIncidents {
    param($Liste)
    Set-StrictMode -Off
    $parIp = @{}; $parNom = @{}; $nomsSites = @{}
    $tout = [System.Collections.Generic.List[object]]::new()
    foreach ($r in @($Liste)) {
        if ($null -eq $r) { continue }
        $ip = [string](Get-ChampIncident $r 'ip')
        if (-not $ip) { continue }
        $cidr = [string](Get-ChampIncident $r 'cidr')
        $siteCle = [string](Get-ChampIncident $r 'siteCidr')
        if (-not $siteCle) { $siteCle = $cidr }
        $m = @{
            ip = $ip; nom = [string](Get-ChampIncident $r 'nom'); site = [string](Get-ChampIncident $r 'site')
            siteCle = $siteCle; cidr = $cidr; type = [string](Get-ChampIncident $r 'type')
            surveille = [bool](Get-ChampIncident $r 'surveille')
            premierVuT = (ConvertTo-EpochIncident (Get-ChampIncident $r 'premierVu'))
            roleReseau = [string](Get-ChampIncident $r 'roleReseau')
            # (ADRIA, 23/12) l'adresse du switch cœur dans un VLAN : sa passerelle (document d'adressage : « Switch HPE 5130 (coeur) »)
            passerelle = [bool]([string](Get-ChampIncident $r 'type') -eq 'Equipement reseau' -and [string](Get-ChampIncident $r 'nomAdressage') -match '(?i)\bc(oe|\u0153)ur\b')
        }
        $parIp[$ip] = $m
        $tout.Add($m)
        if ($m.nom) {
            $n = $m.nom.ToLowerInvariant()
            if (-not $parNom.ContainsKey($n)) { $parNom[$n] = $m }
            $court = ($n -split '\.')[0]
            if ($court -and -not $parNom.ContainsKey($court)) { $parNom[$court] = $m }
        }
        # nom du site : celui des machines du réseau principal d'abord (le Wi-Fi
        # rattaché porte parfois un libellé à lui)
        if ($siteCle -and $m.site) {
            if (-not $nomsSites.ContainsKey($siteCle) -or $cidr -eq $siteCle) { $nomsSites[$siteCle] = $m.site }
        }
    }
    return @{ parIp = $parIp; parNom = $parNom; liste = $tout; nomsSites = $nomsSites }
}

function Get-IndexMachinesIncidents {
    param([string]$Json, [long]$Version = -1, $Machines = $null, [int]$AgeMaxSec = 60)
    Set-StrictMode -Off
    if ($null -ne $Machines) {
        if ($Machines -is [hashtable] -and $Machines.ContainsKey('parIp')) { return $Machines }
        return (New-IndexMachinesIncidents -Liste $Machines)
    }
    $c = $script:IncidentsMachines
    if ($null -ne $c -and ($c.version -eq $Version -or ((Get-Date) - $c.lu).TotalSeconds -lt $AgeMaxSec)) { return $c.index }
    $liste = @()
    if ($Json) { try { $liste = @(ConvertFrom-Json -InputObject $Json -ErrorAction Stop) } catch { $liste = @() } }
    $index = New-IndexMachinesIncidents -Liste $liste
    $script:IncidentsMachines = @{ version = $Version; lu = (Get-Date); index = $index }
    return $index
}

# Machine de l'inventaire visée par un incident : par adresse, sinon par nom
# (les contrôles d'infrastructure visent parfois « ad1.fmt.local »).
function Find-MachineIncident {
    param($Index, $Incident)
    if ($null -eq $Index) { return $null }
    $c = [string]$Incident.cible
    if ($c -and $Index.parIp.ContainsKey($c)) { return $Index.parIp[$c] }
    foreach ($n in @($c, [string]$Incident.nom)) {
        if (-not $n) { continue }
        $k = $n.ToLowerInvariant()
        if ($Index.parNom.ContainsKey($k)) { return $Index.parNom[$k] }
    }
    return $null
}

# Chiffres d'une liste d'incidents sur la fenêtre : nombre, en cours, durée
# cumulée (rognée à la fenêtre), et MTTR = durée moyenne des incidents CLOS
# dans la fenêtre, mesurée en entier (un incident ouvert avant la fenêtre et
# refermé dedans a bien duré tout ce temps).
function Get-ResumeIncidents {
    param($Incidents, [double]$DebutT, [double]$FinT)
    Set-StrictMode -Off
    $n = 0; $enCours = 0; $crit = 0; $acq = 0; $cumul = 0.0; $clos = 0; $sommeClos = 0.0
    foreach ($i in @($Incidents)) {
        if ($null -eq $i) { continue }
        $n++
        if ($i.enCours) { $enCours++ }
        if ($i.graviteMax -eq 'critique') { $crit++ }
        if ($i.acqLe) { $acq++ }
        $f = if ($null -ne $i.finT) { [double]$i.finT } else { $FinT }
        $d = [math]::Max([double]$i.debutT, $DebutT)
        if ($f -gt $d) { $cumul += ($f - $d) }
        if ($null -ne $i.finT -and [double]$i.finT -ge $DebutT) { $clos++; $sommeClos += ([double]$i.finT - [double]$i.debutT) }
    }
    return [ordered]@{
        incidents = $n; enCours = $enCours; critiques = $crit; acquittes = $acq
        dureeCumuleeSec = [math]::Round($cumul); clos = $clos
        mttrSec = $(if ($clos -gt 0) { [math]::Round($sommeClos / $clos) } else { $null })
    }
}

# Machines qui reviennent le plus souvent dans les incidents (au moins deux).
function Get-InstablesIncidents {
    param($Incidents, $Index, [double]$DebutT, [double]$FinT, [int]$Max = 10, [int]$Minimum = 2)
    Set-StrictMode -Off
    $par = @{}
    foreach ($i in @($Incidents)) {
        if ($null -eq $i) { continue }
        $cle = if ($i.cible) { [string]$i.cible } else { [string]$i.nom }
        if (-not $cle) { continue }
        if (-not $par.ContainsKey($cle)) { $par[$cle] = @{ inc = $i; n = 0; duree = 0.0; familles = @{} } }
        $e = $par[$cle]; $e.n++
        $f = if ($null -ne $i.finT) { [double]$i.finT } else { $FinT }
        $d = [math]::Max([double]$i.debutT, $DebutT)
        if ($f -gt $d) { $e.duree += ($f - $d) }
        $lib = [string]$script:FAMILLES_INCIDENT[$i.famille]
        if (-not $e.familles.ContainsKey($lib)) { $e.familles[$lib] = 0 }
        $e.familles[$lib]++
    }
    $classe = @($par.Values | Where-Object { $_.n -ge $Minimum } | Sort-Object @{ Expression = { $_.n }; Descending = $true }, @{ Expression = { $_.duree }; Descending = $true } | Select-Object -First $Max)
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($e in $classe) {
        $m = Find-MachineIncident -Index $Index -Incident $e.inc
        $out.Add([ordered]@{
            ip = $(if ($m) { $m.ip } else { [string]$e.inc.cible })
            nom = $(if ($m -and $m.nom) { $m.nom } elseif ($e.inc.nom) { [string]$e.inc.nom } else { [string]$e.inc.cible })
            site = $(if ($m) { $m.site } else { '' })
            incidents = $e.n
            dureeSec = [math]::Round($e.duree)
            familles = @($e.familles.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { [ordered]@{ libelle = $_.Key; nombre = $_.Value } })
        })
    }
    return $out.ToArray()
}

<#
.SYNOPSIS
  Disponibilité par machine et par site, sur les Jours derniers.
.DESCRIPTION
  Indisponibilité d'une machine = union de ses incidents « injoignable », rognés
  à la fenêtre. Chaque machine est jugée sur la part de la fenêtre où Phare la
  connaissait (première vue) et où le journal existait : on n'invente pas des
  semaines de bon fonctionnement avant la première ligne.
  Par site : moyenne des machines surveillées, et liaison = incidents
  « injoignable » du routeur du site (celui du réseau principal d'abord). Le
  chiffre de tête d'un site est le plus mauvais des deux : quand la liaison
  tombe, la corrélation de Phare n'alerte que sur le routeur, et les machines
  derrière lui paraîtraient intactes.
  Rend aussi MTTR, nombre d'incidents et machines les plus instables pour la
  liste fournie.
#>
function Get-Disponibilite {
    param(
        [Parameter(Mandatory)]$Incidents,
        $Machines = @(),
        [int]$Jours = 30,
        [datetime]$Maintenant = (Get-Date),
        $DebutDonnees = $null
    )
    Set-StrictMode -Off
    if ($null -eq $Machines) { $Machines = @() }
    $index = Get-IndexMachinesIncidents -Machines $Machines
    $finT = ConvertTo-EpochIncident $Maintenant
    $fenT = $finT - ($Jours * 86400.0)
    $donT = ConvertTo-EpochIncident $DebutDonnees
    if ($null -eq $donT -and $null -ne $script:IncidentsCache) { $donT = $script:IncidentsCache.PremiereT }
    $couvT = if ($null -ne $donT -and [double]$donT -gt $fenT) { [double]$donT } else { $fenT }

    # intervalles « injoignable » par cible, rognés à la fenêtre couverte
    $iv = @{}
    $coupures = @{}
    foreach ($i in @($Incidents)) {
        if ($null -eq $i -or $i.type -ne 'injoignable') { continue }
        $m = Find-MachineIncident -Index $index -Incident $i
        $ip = if ($m) { $m.ip } else { [string]$i.cible }
        if (-not $ip) { continue }
        $d = [math]::Max([double]$i.debutT, $couvT)
        $f = if ($null -ne $i.finT) { [math]::Min([double]$i.finT, $finT) } else { $finT }
        if (-not $coupures.ContainsKey($ip)) { $coupures[$ip] = 0 }
        $coupures[$ip]++
        if ($f -le $d) { continue }
        if (-not $iv.ContainsKey($ip)) { $iv[$ip] = @{ d = [System.Collections.Generic.List[double]]::new(); f = [System.Collections.Generic.List[double]]::new() } }
        $iv[$ip].d.Add($d); $iv[$ip].f.Add($f)
    }
    # nombre d'incidents (tous types) par machine, pour les listes
    $nbInc = @{}
    foreach ($i in @($Incidents)) {
        if ($null -eq $i) { continue }
        $m = Find-MachineIncident -Index $index -Incident $i
        $ip = if ($m) { $m.ip } else { [string]$i.cible }
        if (-not $ip) { continue }
        if (-not $nbInc.ContainsKey($ip)) { $nbInc[$ip] = 0 }
        $nbInc[$ip]++
    }

    $mesure = {
        param([string]$Ip, [double]$Depuis)
        if (-not $iv.ContainsKey($Ip)) { return 0.0 }
        $dd = [System.Collections.Generic.List[double]]::new(); $ff = [System.Collections.Generic.List[double]]::new()
        for ($k = 0; $k -lt $iv[$Ip].d.Count; $k++) {
            $a = [math]::Max($iv[$Ip].d[$k], $Depuis); $b = $iv[$Ip].f[$k]
            if ($b -gt $a) { $dd.Add($a); $ff.Add($b) }
        }
        return (Measure-UnionIntervallesIncident -Debuts $dd.ToArray() -Fins $ff.ToArray())
    }

    $machinesOut = [System.Collections.Generic.List[object]]::new()
    $parSite = @{}
    foreach ($m in $index.liste) {
        if (-not $m.surveille -and -not $iv.ContainsKey($m.ip) -and -not $coupures.ContainsKey($m.ip)) { continue }
        $obsDebut = $couvT
        if ($null -ne $m.premierVuT -and [double]$m.premierVuT -gt $obsDebut) { $obsDebut = [double]$m.premierVuT }
        # une machine découverte après le début de ses propres incidents (cas des
        # relevés rejoués) : on part du premier incident
        if ($iv.ContainsKey($m.ip)) { $premierInc = ($iv[$m.ip].d | Measure-Object -Minimum).Minimum; if ($premierInc -lt $obsDebut) { $obsDebut = [math]::Max($couvT, $premierInc) } }
        $obs = $finT - $obsDebut
        if ($obs -le 0) { continue }
        $indispo = & $mesure $m.ip $obsDebut
        $ligne = [ordered]@{
            ip = $m.ip; nom = $(if ($m.nom) { $m.nom } else { $m.ip }); site = $m.site; siteCle = $m.siteCle
            type = $m.type; surveille = $m.surveille
            disponibilite = (Get-PourcentDispoIncident -Indispo $indispo -Observe $obs)
            indispoSec = [math]::Round($indispo); observeSec = [math]::Round($obs)
            coupures = $(if ($coupures.ContainsKey($m.ip)) { $coupures[$m.ip] } else { 0 })
            incidents = $(if ($nbInc.ContainsKey($m.ip)) { $nbInc[$m.ip] } else { 0 })
        }
        $machinesOut.Add($ligne)
        $sc = if ($m.siteCle) { $m.siteCle } else { '' }
        if (-not $parSite.ContainsKey($sc)) { $parSite[$sc] = [System.Collections.Generic.List[object]]::new() }
        $parSite[$sc].Add($ligne)
    }

    # routeurs par site : celui du réseau principal d'abord (le Wi-Fi a souvent
    # son propre .150, qui n'est pas la liaison du site)
    $routeurs = @{}
    foreach ($m in $index.liste) {
        if ($m.type -ne 'Routeur' -and $m.roleReseau -ne 'routeur') { continue }
        if (-not $m.siteCle) { continue }
        if (-not $routeurs.ContainsKey($m.siteCle)) { $routeurs[$m.siteCle] = [System.Collections.Generic.List[object]]::new() }
        $routeurs[$m.siteCle].Add($m)
    }
    # (ADRIA, 23/12, « je n'ai qu'un seul site, il faudrait les 8 liaisons des VLAN ») un réseau sans routeur à lui est un VLAN du
    # bâtiment : sa liaison, c'est sa passerelle — l'adresse du switch cœur dans ce VLAN, si Phare la surveille
    foreach ($m in $index.liste) {
        if (-not $m.passerelle -or -not $m.surveille -or -not $m.siteCle) { continue }
        if ($routeurs.ContainsKey($m.siteCle) -and -not @($routeurs[$m.siteCle] | Where-Object { $_.passerelle }).Count) { continue }
        if (-not $routeurs.ContainsKey($m.siteCle)) { $routeurs[$m.siteCle] = [System.Collections.Generic.List[object]]::new() }
        $routeurs[$m.siteCle].Add($m)
    }

    $sitesOut = [System.Collections.Generic.List[object]]::new()
    foreach ($sc in $parSite.Keys) {
        $lst = $parSite[$sc]
        $surv = @($lst | Where-Object { $_.surveille -and $null -ne $_.disponibilite })
        $dispoM = Get-MoyenneDispoIncident ($surv | ForEach-Object { $_.disponibilite })
        $liaison = $null
        if ($sc -and $routeurs.ContainsKey($sc)) {
            $choisis = @($routeurs[$sc] | Where-Object { $_.cidr -eq $sc })
            if (-not $choisis.Count) { $choisis = @($routeurs[$sc]) }
            $dd = [System.Collections.Generic.List[double]]::new(); $ff = [System.Collections.Generic.List[double]]::new(); $nbC = 0
            foreach ($r in $choisis) {
                if ($coupures.ContainsKey($r.ip)) { $nbC += $coupures[$r.ip] }
                if (-not $iv.ContainsKey($r.ip)) { continue }
                for ($k = 0; $k -lt $iv[$r.ip].d.Count; $k++) { $dd.Add($iv[$r.ip].d[$k]); $ff.Add($iv[$r.ip].f[$k]) }
            }
            $indL = Measure-UnionIntervallesIncident -Debuts $dd.ToArray() -Fins $ff.ToArray()
            $liaison = [ordered]@{
                ips = @($choisis | ForEach-Object { $_.ip })
                noms = @($choisis | ForEach-Object { if ($_.nom) { $_.nom } else { $_.ip } })
                disponibilite = (Get-PourcentDispoIncident -Indispo $indL -Observe ($finT - $couvT))
                indispoSec = [math]::Round($indL); coupures = $nbC
            }
        }
        $tete = $dispoM
        if ($null -ne $liaison -and $null -ne $liaison.disponibilite -and ($null -eq $tete -or $liaison.disponibilite -lt $tete)) { $tete = $liaison.disponibilite }
        $nomSite = if ($sc -and $index.nomsSites.ContainsKey($sc)) { $index.nomsSites[$sc] } elseif ($sc) { $sc } else { 'Hors site' }
        $sitesOut.Add([ordered]@{
            cle = $sc; nom = $nomSite
            machines = $surv.Count
            disponibilite = $tete; dispoMachines = $dispoM
            indispoSec = [math]::Round((($lst | Measure-Object indispoSec -Sum).Sum))
            coupures = [int](($lst | Measure-Object coupures -Sum).Sum)
            machinesTouchees = @($lst | Where-Object { $_.indispoSec -gt 0 }).Count
            incidents = [int](($lst | Measure-Object incidents -Sum).Sum)
            liaison = $liaison
        })
    }

    # les pires d'abord ; Sort-Object passe l'élément dans $_ (pas en paramètre)
    $tri = { if ($null -eq $_.disponibilite) { 1000.0 } else { [double]$_.disponibilite } }
    $machinesTri = @($machinesOut | Sort-Object @{ Expression = $tri }, @{ Expression = { $_.indispoSec }; Descending = $true }, @{ Expression = { $_.coupures }; Descending = $true }, @{ Expression = { $_.nom } })
    $sitesTri = @($sitesOut | Sort-Object @{ Expression = $tri }, @{ Expression = { $_.indispoSec }; Descending = $true }, @{ Expression = { $_.nom } })

    $survTout = @($machinesOut | Where-Object { $_.surveille -and $null -ne $_.disponibilite })
    $resume = Get-ResumeIncidents -Incidents $Incidents -DebutT $fenT -FinT $finT
    $parc = [ordered]@{
        disponibilite = (Get-MoyenneDispoIncident ($survTout | ForEach-Object { $_.disponibilite }))
        machines = $survTout.Count
        machinesTouchees = @($survTout | Where-Object { $_.indispoSec -gt 0 }).Count
        indispoSec = [math]::Round((($survTout | Measure-Object indispoSec -Sum).Sum))
        coupures = [int](($machinesOut | Measure-Object coupures -Sum).Sum)
        incidents = $resume.incidents; enCours = $resume.enCours; clos = $resume.clos; mttrSec = $resume.mttrSec
    }
    return [ordered]@{
        jours = $Jours
        depuis = (ConvertTo-IsoIncident $fenT); jusqua = (ConvertTo-IsoIncident $finT)
        observeDepuis = (ConvertTo-IsoIncident $couvT)
        parc = $parc
        sites = $sitesTri
        machines = $machinesTri
        instables = @(Get-InstablesIncidents -Incidents $Incidents -Index $index -DebutT $fenT -FinT $finT)
    }
}

# Texte sans accents ni casse, pour la recherche : « equipement » doit trouver
# « Équipement ».
function Get-TexteCherchableIncident {
    param([string]$Texte)
    if (-not $Texte) { return '' }
    $d = $Texte.ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD)
    $sb = [Text.StringBuilder]::new($d.Length)
    foreach ($ch in $d.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

<#
.SYNOPSIS
  Rapport complet servi par /api/incidents : chiffres, incidents, disponibilité.
.DESCRIPTION
  Filtres : -Site (cidr du site ou nom), -Ip, -Type (famille ou type exact),
  -Texte (machine, adresse, raison, site, qui a acquitté…). Fenêtre : 7, 30,
  90 ou 365 jours. Les machines viennent soit de -MachinesJson (l'inventaire
  publié, mis en cache selon -MachinesVersion), soit de -Machines.
  La disponibilité ne dépend que des incidents « injoignable » : le filtre de
  type ne la change pas, il agit sur la liste, les chiffres et les instables.
#>
function Get-RapportIncidents {
    param(
        [Parameter(Mandatory)][string]$CheminJournal,
        [string]$MachinesJson = '',
        [long]$MachinesVersion = -1,
        $Machines = $null,
        [string]$CheminAlertes = '',
        [int]$Jours = 30,
        [string]$Site = '',
        [string]$Ip = '',
        [string]$Type = '',
        [string]$Texte = '',
        [datetime]$Maintenant = (Get-Date),
        [int]$Limite = 5000
    )
    Set-StrictMode -Off
    $chrono = [Diagnostics.Stopwatch]::StartNew()
    if ($Jours -le 0) { $Jours = 30 }
    $Jours = @($script:FENETRES_INCIDENT | Where-Object { $_ -ge $Jours } | Select-Object -First 1)[0]
    if (-not $Jours) { $Jours = 365 }
    $Site = ([string]$Site).Trim(); $Ip = ([string]$Ip).Trim(); $Type = ([string]$Type).Trim(); $Texte = ([string]$Texte).Trim()
    if ($Texte.Length -gt 100) { $Texte = $Texte.Substring(0, 100) }

    $index = if ($null -ne $Machines) { Get-IndexMachinesIncidents -Machines $Machines } else { Get-IndexMachinesIncidents -Json $MachinesJson -Version $MachinesVersion }
    $actives = if ($CheminAlertes) { Get-AlertesActivesIncident -Chemin $CheminAlertes } else { $null }
    $finT = ConvertTo-EpochIncident $Maintenant
    $fenT = $finT - ($Jours * 86400.0)
    $tous = @(Get-Incidents -CheminJournal $CheminJournal -Depuis ([datetimeoffset]::FromUnixTimeMilliseconds([long]($fenT * 1000)).LocalDateTime) -Maintenant $Maintenant -Actives $actives)
    $cache = $script:IncidentsCache

    # enrichissement par l'inventaire : nom actuel, site, nature de l'équipement
    $siteMin = $Site.ToLowerInvariant()
    $aiguille = Get-TexteCherchableIncident $Texte
    $base = [System.Collections.Generic.List[object]]::new()
    foreach ($i in $tous) {
        $m = Find-MachineIncident -Index $index -Incident $i
        $i.ip = if ($m) { $m.ip } else { [string]$i.cible }
        $i.nomAffiche = if ($m -and $m.nom) { $m.nom } elseif ($i.nom) { [string]$i.nom } else { [string]$i.cible }
        $i.site = if ($m) { $m.site } else { '' }
        $i.siteCle = if ($m) { $m.siteCle } else { '' }
        $i.typeMachine = if ($m) { $m.type } else { '' }
        if ($Site -and -not ($i.siteCle -eq $Site -or ([string]$i.site).ToLowerInvariant() -eq $siteMin)) { continue }
        if ($Ip -and $i.ip -ne $Ip -and $i.cible -ne $Ip) { continue }
        if ($aiguille) {
            $foin = Get-TexteCherchableIncident (@($i.nomAffiche, $i.nom, $i.cible, $i.raison, $i.site, $i.typeMachine, $i.familleLibelle, $i.acqPar) -join ' ')
            if (-not $foin.Contains($aiguille)) { continue }
        }
        $base.Add($i)
    }
    # familles présentes (avant le filtre de type, pour que le menu garde ses choix)
    $parFamille = @{}
    foreach ($i in $base) { if (-not $parFamille.ContainsKey($i.famille)) { $parFamille[$i.famille] = 0 }; $parFamille[$i.famille]++ }
    $familles = [System.Collections.Generic.List[object]]::new()
    foreach ($k in $script:FAMILLES_INCIDENT.Keys) {
        if ($parFamille.ContainsKey($k) -or $k -eq $Type) { $familles.Add([ordered]@{ cle = $k; libelle = $script:FAMILLES_INCIDENT[$k]; nombre = $(if ($parFamille.ContainsKey($k)) { $parFamille[$k] } else { 0 }) }) }
    }
    $filtres = [System.Collections.Generic.List[object]]::new()
    foreach ($i in $base) { if (-not $Type -or $i.famille -eq $Type -or $i.type -eq $Type) { $filtres.Add($i) } }

    # disponibilité : machines du périmètre (site / adresse / texte), incidents
    # « injoignable » du même périmètre, quel que soit le filtre de type
    $ipsRetenues = @{}
    foreach ($i in $base) { if ($i.ip) { $ipsRetenues[$i.ip] = $true } }
    $perimetre = [System.Collections.Generic.List[object]]::new()
    foreach ($m in $index.liste) {
        if ($Site -and -not ($m.siteCle -eq $Site -or ([string]$m.site).ToLowerInvariant() -eq $siteMin)) { continue }
        if ($Ip -and $m.ip -ne $Ip) { continue }
        if ($aiguille -and -not $ipsRetenues.ContainsKey($m.ip)) {
            # une machine reste dans le périmètre si l'un de ses incidents répond
            # à la recherche (« disque » doit garder les machines concernées)
            $foin = Get-TexteCherchableIncident (@($m.nom, $m.ip, $m.site, $m.type) -join ' ')
            if (-not $foin.Contains($aiguille)) { continue }
        }
        $perimetre.Add($m)
    }
    $idxPerimetre = New-IndexMachinesIncidents -Liste @()
    foreach ($m in $perimetre) {
        $idxPerimetre.parIp[$m.ip] = $m; $idxPerimetre.liste.Add($m)
        if ($m.siteCle -and $m.site -and -not $idxPerimetre.nomsSites.ContainsKey($m.siteCle)) { $idxPerimetre.nomsSites[$m.siteCle] = $index.nomsSites[$m.siteCle] }
    }
    foreach ($k in $index.parNom.Keys) { if ($idxPerimetre.parIp.ContainsKey($index.parNom[$k].ip)) { $idxPerimetre.parNom[$k] = $index.parNom[$k] } }
    $donnees = if ($null -ne $cache) { $cache.PremiereT } else { $null }
    $dispo = Get-Disponibilite -Incidents $base.ToArray() -Machines $idxPerimetre -Jours $Jours -Maintenant $Maintenant -DebutDonnees $(if ($null -ne $donnees) { ConvertTo-IsoIncident $donnees } else { $null })

    $resume = Get-ResumeIncidents -Incidents $filtres.ToArray() -DebutT $fenT -FinT $finT
    $chiffres = [ordered]@{
        incidents = $resume.incidents; enCours = $resume.enCours; critiques = $resume.critiques; acquittes = $resume.acquittes
        dureeCumuleeSec = $resume.dureeCumuleeSec; clos = $resume.clos; mttrSec = $resume.mttrSec
        disponibilite = $dispo.parc.disponibilite; machinesSurveillees = $dispo.parc.machines
        machinesTouchees = $dispo.parc.machinesTouchees
    }

    # liste : la plus récente d'abord
    $tries = @($filtres | Sort-Object @{ Expression = { $_.debutT }; Descending = $true })
    $lignes = [System.Collections.Generic.List[object]]::new()
    foreach ($i in ($tries | Select-Object -First $Limite)) {
        $lignes.Add([ordered]@{
            id = $(if ($i.id) { $i.id } else { $i.cle })
            cible = [string]$i.cible; ip = [string]$i.ip; nom = [string]$i.nomAffiche
            site = [string]$i.site; siteCle = [string]$i.siteCle; typeMachine = [string]$i.typeMachine
            type = [string]$i.type; famille = [string]$i.famille; familleLibelle = [string]$i.familleLibelle
            raison = [string]$i.raison; gravite = [string]$i.graviteMax
            debut = [string]$i.debut; fin = $i.fin
            dureeSec = [math]::Round([double]$i.dureeSec); enCours = [bool]$i.enCours
            acquittePar = $i.acqPar; acquitteLe = $i.acqLe
            debutEstime = [bool]$i.debutEstime; finEstimee = [bool]$i.finEstimee; silence = [bool]$i.silence
        })
    }

    # tous les sites connus, pour le menu (indépendant des filtres)
    $sitesListe = @($index.nomsSites.GetEnumerator() | Sort-Object Value | ForEach-Object { [ordered]@{ cle = $_.Key; nom = $_.Value } })

    return [ordered]@{
        genere = (ConvertTo-IsoIncident $finT)
        jours = $Jours
        depuis = (ConvertTo-IsoIncident $fenT); jusqua = (ConvertTo-IsoIncident $finT)
        donneesDepuis = $(if ($null -ne $donnees) { ConvertTo-IsoIncident $donnees } else { $null })
        observeDepuis = $dispo.observeDepuis
        filtres = [ordered]@{ site = $Site; ip = $Ip; type = $Type; texte = $Texte }
        seuils = [ordered]@{ ok = $script:SEUILS_DISPO_INCIDENT.ok; alerte = $script:SEUILS_DISPO_INCIDENT.alerte }
        chiffres = $chiffres
        familles = $familles.ToArray()
        sitesListe = $sitesListe
        sites = $dispo.sites
        machines = $dispo.machines
        instables = @(Get-InstablesIncidents -Incidents $filtres.ToArray() -Index $index -DebutT $fenT -FinT $finT)
        total = $filtres.Count
        tronque = ($filtres.Count -gt $Limite)
        incidents = $lignes.ToArray()
        analyse = [ordered]@{
            mode = $(if ($null -ne $cache) { $cache.Analyse.mode } else { '' })
            lecturesMs = $(if ($null -ne $cache) { $cache.Analyse.ms } else { 0 })
            lignesLues = $(if ($null -ne $cache) { $cache.Analyse.lignes } else { 0 })
            lignesJournal = $(if ($null -ne $cache) { $cache.Lignes } else { 0 })
            evenementsAlerte = $(if ($null -ne $cache) { $cache.LignesAlerte } else { 0 })
            calculMs = [int]$chrono.ElapsedMilliseconds
        }
    }
}
