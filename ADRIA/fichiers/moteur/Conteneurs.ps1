# Conteneurs.ps1 — les conteneurs Docker de la machine qui héberge Phare (lot 75, 16/11/2026).
#
# Phare tourne DANS un conteneur : il ne voit pas Docker, et on ne lui donne pas le socket (il vaut les droits
# root sur le serveur). Une tâche planifiée d'adminfmt (~/phare-conteneurs.sh, chaque minute) écrit donc
# `docker ps -a` en JSON dans le dossier de données — par le droit sudo « docker ps » déjà accordé, en
# lecture seule — et Phare lit ce fichier. Rien n'est écrit quand Docker ne répond pas : la liste vieillit,
# et Phare le dit (elle ne devient pas « vide »).
#
# Ce qui vaut une alerte (jamais un conteneur que Phare n'a pas VU en marche : un vieux conteneur arrêté,
# comme intranet-api-old, n'est pas une panne) :
#   - un conteneur vu en marche qui est arrêté ou mort : CRITIQUE ;
#   - un conteneur défaillant (« unhealthy »), qui redémarre en boucle, en pause, ou qui n'existe plus : alerte ;
#   - la liste elle-même périmée (plus de cinq minutes) ou illisible : alerte.
# Les alertes passent par la confirmation de deux minutes des contrôles d'infrastructure : un
# `docker compose up -d` qui recrée un conteneur n'en fait pas.
#Requires -Version 7.2

Set-StrictMode -Version Latest

$script:CONTENEURS_PEREMPTION_SEC = 300
$script:CONTENEURS_OUBLI_JOURS = 7

# Le fichier écrit par la tâche planifiée, normalisé. Rend $null s'il n'existe pas (rien n'est installé : aucune
# alerte), sinon { lu; hote; erreur; liste[] } — chaque conteneur : nom, image, etat (running, exited, restarting,
# paused, created, dead), statut (le texte de Docker), sante (healthy, unhealthy, starting ou ''), ports, projet,
# service, cree, id.
function Read-ConteneursDocker {
    param([Parameter(Mandatory)][string]$Chemin)
    if (-not [IO.File]::Exists($Chemin)) { return $null }
    $r = [ordered]@{ lu = ''; hote = ''; erreur = ''; liste = @() }
    try {
        $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String -ErrorAction Stop
        $r.lu = [string]$j.lu; $r.hote = [string]$j.hote
        $l = [System.Collections.Generic.List[object]]::new()
        foreach ($c in @($j.conteneurs)) {
            if (-not $c -or -not $c.nom) { continue }
            $statut = [string]$c.statut
            $sante = if ($statut -match '\(unhealthy\)') { 'unhealthy' } elseif ($statut -match '\(healthy\)') { 'healthy' } elseif ($statut -match '\(health: starting\)') { 'starting' } else { '' }
            $l.Add([ordered]@{ nom = [string]$c.nom; image = [string]$c.image; etat = ([string]$c.etat).ToLowerInvariant(); statut = $statut; sante = $sante
                    ports = [string]$c.ports; projet = [string]$c.projet; service = [string]$c.service; cree = [string]$c.cree; id = [string]$c.id
                    # (lot 118) ce que l'image dit de sa version : étiquettes OCI (tâche de l'hôte), pour Versions.ps1 ; absentes d'un vieux fichier
                    version = $(if ($c.PSObject.Properties['version']) { ([string]$c.version -replace '[^\w .:+~/-]', '').Trim() } else { '' }); source = $(if ($c.PSObject.Properties['source']) { [string]$c.source } else { '' }); imgCree = $(if ($c.PSObject.Properties['imgCree']) { [string]$c.imgCree } else { '' }) })
        }
        $r.liste = @($l.ToArray())
    }
    catch { $r.erreur = 'liste illisible : ' + $_.Exception.Message }
    return $r
}

# L'âge de la liste, en secondes (d'après l'heure qu'elle porte) ; $null si cette heure ne se lit pas.
function Get-AgeConteneurs {
    param($Etat, [datetime]$Maintenant = (Get-Date))
    if (-not $Etat -or -not $Etat.lu) { return $null }
    try { return [double]($Maintenant - [datetime]::Parse([string]$Etat.lu, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)).TotalSeconds }
    catch { return $null }
}

# Les contrôles en défaut (le même objet que les autres contrôles d'infrastructure ; Get-AlertesControle en fait des
# alertes « infra-DOCKER… » sur la machine). Met à jour $Vus (nom -> dernière fois vu EN MARCHE, en ISO).
function Get-ControlesConteneurs {
    param($Etat, [Parameter(Mandatory)]$Vus, [Parameter(Mandatory)][string]$Hote, [string]$Machine = 'SRV-Docker', [datetime]$Maintenant = (Get-Date))
    $res = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Etat) { return @() }
    $ctrl = { param($id, $libelle, $etat, $raison) [pscustomobject]@{ id = $id; categorie = 'Conteneurs'; libelle = $libelle; hote = $Hote; etat = $etat; ms = -1; ports = @(); vu = $Maintenant.ToString('o'); raison = $raison } }
    $lireVu = { param($nom) if ($Vus.Contains($nom)) { try { return [datetime]::Parse([string]$Vus[$nom], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind) } catch { } }; return $null }

    if ($Etat.erreur) {
        $res.Add((& $ctrl 'DOCKERliste' "Conteneurs de $Machine" 'alerte' "La liste des conteneurs de $Machine est illisible (fichier écrit par la tâche planifiée d'adminfmt)"))
        return $res.ToArray()
    }
    $age = Get-AgeConteneurs -Etat $Etat -Maintenant $Maintenant
    if ($null -eq $age -or $age -gt $script:CONTENEURS_PEREMPTION_SEC) {
        $depuis = if ($null -eq $age) { 'un temps indéterminé' } elseif ($age -ge 7200) { "$([int][math]::Floor($age / 3600)) h" } else { "$([int][math]::Floor($age / 60)) min" }
        $res.Add((& $ctrl 'DOCKERliste' "Conteneurs de $Machine" 'alerte' "La liste des conteneurs de $Machine n'est plus mise à jour depuis $depuis : la tâche planifiée d'adminfmt s'est arrêtée, ou Docker ne répond plus"))
        return $res.ToArray()   # (une liste périmée ne dit rien de l'état des conteneurs)
    }
    $noms = @{}
    foreach ($c in @($Etat.liste)) {
        $noms[[string]$c.nom] = $c
        # (ADRIA, modification locale) un conteneur PASSAGER n'est pas retenu : lancé à la main sans nom — Docker lui en tire un
        # au hasard, « adjectif_nom » (goofy_satoshi, magical_gagarin) — et hors docker-compose : un « docker run --rm » de test
        # ou de maintenance. Sa fin n'est pas une panne (trois « a disparu » le 07/12, pour des vérifications de syntaxe).
        $projC = ''; try { $projC = [string]$c.projet } catch {}
        $passager = ([string]$c.nom -cmatch '^[a-z]+_[a-z]+\d?$') -and -not $projC
        if ($c.etat -eq 'running' -and -not $passager) { $Vus[[string]$c.nom] = $Maintenant.ToString('o') }
    }
    $oubli = $script:CONTENEURS_OUBLI_JOURS
    foreach ($c in @($Etat.liste)) {
        $nom = [string]$c.nom
        $id = 'DOCKER' + ($nom -replace '[^A-Za-z0-9]', ''); $lib = "Conteneur $nom"
        $vu = & $lireVu $nom
        $recent = ($null -ne $vu) -and (($Maintenant - $vu).TotalDays -le $oubli)
        switch ($c.etat) {
            'running' { if ($c.sante -eq 'unhealthy') { $res.Add((& $ctrl $id $lib 'alerte' "Conteneur « $nom » défaillant : son contrôle de santé échoue (unhealthy)")) } }
            'restarting' { $res.Add((& $ctrl $id $lib 'alerte' "Conteneur « $nom » redémarre en boucle ($($c.statut))")) }
            'paused' { $res.Add((& $ctrl $id $lib 'alerte' "Conteneur « $nom » en pause")) }
            default { if ($recent) { $res.Add((& $ctrl $id $lib 'critique' "Conteneur « $nom » arrêté : $($c.statut)")) } }
        }
        # un conteneur arrêté depuis plus d'une semaine n'est plus « tombé » : il est arrêté — on l'oublie
        if ($c.etat -ne 'running' -and -not $recent -and $Vus.Contains($nom)) { $Vus.Remove($nom) }
    }
    # ceux que Phare a vus en marche et que la liste ne contient plus
    foreach ($nom in @($Vus.Keys)) {
        if ($noms.ContainsKey($nom)) { continue }
        $vu = & $lireVu $nom
        if ($null -ne $vu -and (($Maintenant - $vu).TotalDays -le $oubli)) {
            $id = 'DOCKER' + ($nom -replace '[^A-Za-z0-9]', '')
            $res.Add((& $ctrl $id "Conteneur $nom" 'alerte' "Conteneur « $nom » n'existe plus (vu en marche le $($vu.ToLocalTime().ToString('dd/MM à HH:mm')))"))
        }
        else { $Vus.Remove($nom) }
    }
    return $res.ToArray()
}
