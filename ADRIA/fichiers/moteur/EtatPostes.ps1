# EtatPostes.ps1 — (ADRIA, 23/12/2026) l'ÉTAT DES PC, dit par eux-mêmes : actif ou en veille, écrans allumés ou éteints.
#
# Sa demande : « est-ce que tu pourrais savoir si un PC est en veille ? », « un PC en veille peut répondre au ping mais consomme
# moins ». Le ping et la prise du switch ne le disent pas. Un petit script sur le PC (outils/etat-postes/Phare-Etat-PC.ps1, tâche
# planifiée sous SYSTEM) est prévenu par Windows quand les écrans s'éteignent et juste avant la veille, et l'envoie en HTTPS :
# POST /api/etat-poste, à chaque changement et toutes les 5 minutes. Réglage : config.json, section « etatPostes »
# { actif ; sources : les réseaux des PC }.
#
# PAS DE JETON, à la différence des serveurs : posé par GPO sur tous les PC, il serait lisible de tous. À la place, un envoi ne
# parle que de la machine QUI L'A FAIT : rangé sous son adresse (donnees/etat-postes/<adresse>.json), il n'est retenu que si Phare
# connaît cette adresse sous le même nom de PC. Un mensonge ne fausserait que les watts estimés de ce PC.

Set-StrictMode -Version Latest

$script:ETATPC_TAILLE_MAX = 4KB
$script:ETATPC_FICHIERS_MAX = 1000
$script:ETATPC_FRAICHEUR_MIN = 12     # un PC actif envoie toutes les 5 minutes : au-delà, le script s'est arrêté, ou le PC
$script:ETATPC_VEILLE_JOURS = 7       # un PC en veille n'envoie plus rien : son dernier mot vaut tant qu'il ne répond pas

# L'envoi relu et contrôlé ; une exception dit ce qui ne va pas
function ConvertFrom-EnvoiEtatPoste {
    param([Parameter(Mandatory)][string]$Corps)
    Set-StrictMode -Off
    $j = $Corps | ConvertFrom-Json -ErrorAction Stop
    if ($j -isnot [pscustomobject]) { throw 'un objet JSON est attendu' }
    if ([string]$j.pc -notmatch '^[A-Za-z0-9_-]{1,63}$') { throw 'nom de PC' }
    if ([string]$j.etat -cnotin 'actif', 'veille') { throw 'etat' }
    if ($null -ne $j.allumes -and $j.allumes -isnot [bool]) { throw 'allumes' }
    $nombre = { param($v, [string]$nom, [int]$max) if ($null -eq $v) { return $null }; if (($v -isnot [long] -and $v -isnot [int]) -or $v -lt 0 -or $v -gt $max) { throw $nom }; return [int]$v }
    return [ordered]@{ pc = ([string]$j.pc).ToUpperInvariant(); etat = [string]$j.etat; allumes = $j.allumes; ecrans = (& $nombre $j.ecrans 'ecrans' 16); dalles = (& $nombre $j.dalles 'dalles' 4)
        depuisSec = (& $nombre $j.depuisSec 'depuisSec' 31622400); connectee = ($j.connectee -eq $true) }
}
# L'heure est celle de Phare : l'horloge du PC ne compte pas
function Save-EnvoiEtatPoste {
    param([Parameter(Mandatory)]$Envoi, [Parameter(Mandatory)][string]$Dossier, [Parameter(Mandatory)][string]$Source, [datetime]$Maintenant = (Get-Date))
    $nomF = Get-NomFichierTachesServeur $Source
    if (-not $nomF) { throw "adresse d'envoi illisible : $Source" }
    if (-not [IO.Directory]::Exists($Dossier)) { [void][IO.Directory]::CreateDirectory($Dossier) }
    $f = Join-Path $Dossier ($nomF + '.json')
    if (-not [IO.File]::Exists($f) -and [IO.Directory]::GetFiles($Dossier, '*.json').Count -ge $script:ETATPC_FICHIERS_MAX) { throw 'trop de postes' }
    $depuis = if ($null -ne $Envoi.depuisSec) { $Maintenant.AddSeconds(-$Envoi.depuisSec).ToString('o') } else { $null }
    $doc = [ordered]@{ source = ($nomF -replace '-', '.'); pc = $Envoi.pc; recu = $Maintenant.ToString('o'); etat = $Envoi.etat; allumes = $Envoi.allumes; ecrans = $Envoi.ecrans; dalles = $Envoi.dalles; depuis = $depuis; connectee = $Envoi.connectee }
    [IO.File]::WriteAllText("$f.tmp", (ConvertTo-Json -InputObject $doc -Compress)); [IO.File]::Move("$f.tmp", $f, $true)
}
# Les envois posés sur les machines (rec.etatPc) : le plus récent de chaque PC, à toutes ses adresses (câble et Wi-Fi). Rend le
# nombre de PC retenus. Une adresse que Phare connaît sous un autre nom (DHCP) ne compte pas.
function Update-EtatPostes {
    param([Parameter(Mandatory)][string]$Dossier, [Parameter(Mandatory)]$Hotes, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $court = { param($n) ([string]$n -replace '\..*$', '').ToUpperInvariant() }; $par = @{}
    if ([IO.Directory]::Exists($Dossier)) {
        foreach ($f in [IO.Directory]::GetFiles($Dossier, '*.json')) {
            try {
                $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json -DateKind String -ErrorAction Stop
                $recu = ConvertTo-DateLue $j.recu; if ($null -eq $recu) { continue }
                if (($Maintenant - $recu).TotalDays -gt 30) { [IO.File]::Delete($f); continue }
                $h = $Hotes[[string]$j.source]; if (-not $h -or -not $j.pc -or (& $court $h.nom) -ne [string]$j.pc) { continue }
                if ($par[[string]$j.pc] -and $par[[string]$j.pc].le -ge $recu) { continue }
                $par[[string]$j.pc] = @{ le = $recu; e = [ordered]@{ etat = [string]$j.etat; allumes = $j.allumes; ecrans = $j.ecrans; dalles = $j.dalles; depuis = $j.depuis; recu = $j.recu; connectee = [bool]$j.connectee } }
            } catch {}
        }
    }
    foreach ($h in @($Hotes.Values)) {
        $p = if ($h.nom -and [string]$h.type -in 'Poste Windows', 'Machine Windows') { $par[(& $court $h.nom)] } else { $null }
        if ($p) { $h['etatPc'] = $p.e } elseif ($h.Contains('etatPc')) { $h.Remove('etatPc') }
    }
    return $par.Count
}
# L'état d'un PC s'il vaut encore, sinon $null (on retombe sur le ping). -Repond : le PC répond au ping — une veille profonde n'y
# répond pas : passé 12 minutes, c'est le script qui n'a pas dit le réveil. Une veille « connectée », elle, peut répondre.
function Get-EtatPc {
    param($Enreg, [switch]$Repond, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not $Enreg -or -not $Enreg.etatPc) { return $null }
    $e = $Enreg.etatPc; $recu = ConvertTo-DateLue $e.recu; if ($null -eq $recu) { return $null }
    $age = ($Maintenant - $recu).TotalMinutes
    if ([string]$e.etat -eq 'veille') {
        if ($age -gt $script:ETATPC_VEILLE_JOURS * 1440 -or ($Repond -and -not $e.connectee -and $age -gt $script:ETATPC_FRAICHEUR_MIN)) { return $null }
        return $e
    }
    if ($age -gt $script:ETATPC_FRAICHEUR_MIN) { return $null }
    return $e
}
function Test-PcEnVeille {
    param($Enreg, [switch]$Repond)
    Set-StrictMode -Off
    $e = Get-EtatPc $Enreg -Repond:$Repond
    return [bool]($e -and [string]$e.etat -eq 'veille')
}
