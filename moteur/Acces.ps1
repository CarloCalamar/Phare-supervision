# Acces.ps1 — les accès aux équipements, réglés depuis la page (lot 155, 27/11/2026).
#
# Sa demande : « pouvoir changer la communauté depuis la page web, ou en mettre plusieurs, pareil pour le SNMP et
# NSClient ». Avant : UNE communauté SNMP (config.json, alertes.snmpCommunaute) et UN mot de passe d'agent NSClient++
# (agent.motDePasse), config.json étant monté en lecture seule.
# donnees/acces.json (lisible par root seul : ce sont des secrets) :
#   snmp   { communautes: [ { id; nom; valeur } ] }      dans l'ordre d'essai
#   agent  { motsDePasse: [ { id; nom; valeur } ]; port }
#   modifie { par; le }
# Chaque entrée a un IDENTIFIANT tiré au hasard (pas une empreinte du secret : une empreinte courte se casserait) ; un
# équipement retient celui qui lui répond (snmpCommId, agentMdpId), jamais le secret. La page ne voit que le nom et la
# longueur de chaque secret (Get-AccesPublic) ; le journal ne les écrit jamais.
# SNMP : une mauvaise communauté ne répond pas (délai) — le collecteur en change d'un relevé à l'autre pour un équipement
# muet et retient celle qui répond. Agent : un mauvais mot de passe répond « ERROR » tout de suite — l'agent les essaie
# dans l'ordre, celui retenu d'abord (les agents 0.5 parlent en clair : on n'envoie les autres qu'en cas de refus).
#Requires -Version 7.2

$script:ACCES_MAX = 10

function New-IdAcces { return ([Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(4))).ToLowerInvariant() }

# Les accès tels que config.json les décrit (avant toute page).
function ConvertTo-AccesDepuisConfig {
    param($Config)
    Set-StrictMode -Off
    $sec = { param($n) if ($Config -and ($Config.PSObject.Properties.Name -contains $n) -and $Config.$n) { $Config.$n } else { $null } }
    $al = & $sec 'alertes'; $ag = & $sec 'agent'
    $comm = if ($al -and $al.snmpCommunaute) { [string]$al.snmpCommunaute } else { 'public' }
    $mdp = if ($ag -and $ag.motDePasse) { [string]$ag.motDePasse } else { '' }
    return [ordered]@{
        snmp = [ordered]@{ communautes = @([ordered]@{ id = 'config'; nom = 'Celle de config.json'; valeur = $comm }) }
        agent = [ordered]@{ motsDePasse = @(if ($mdp) { [ordered]@{ id = 'config'; nom = 'Celui de config.json'; valeur = $mdp } }); port = $(if ($ag -and $ag.port) { [int]$ag.port } else { 12489 }) }
        modifie = [ordered]@{ par = ''; le = '' }
    }
}

# Un envoi de la page, appliqué aux accès en place. Opérations : snmp/agent → ajouter { nom; valeur }, retirer (id),
# monter (id : passe en tête, essayé d'abord), renommer { id; nom } ; agent.port. Rend @{ acces; erreurs; changes }.
function Get-AccesPropre {
    param($Obj, $Ancien)
    Set-StrictMode -Off
    $lire = { param($o, [string]$k) if ($null -eq $o) { return $null }; if ($o -is [System.Collections.IDictionary]) { return $o[$k] }; $p = $o.PSObject.Properties[$k]; if ($p) { return $p.Value }; return $null }
    $erreurs = [System.Collections.Generic.List[string]]::new(); $changes = [System.Collections.Generic.List[string]]::new()
    $copie = { param($l) $r = [System.Collections.Generic.List[object]]::new(); foreach ($e in @($l)) { if ($e) { $r.Add([ordered]@{ id = [string](& $lire $e 'id'); nom = [string](& $lire $e 'nom'); valeur = [string](& $lire $e 'valeur') }) } }; return , $r }
    $a = if ($Ancien) { $Ancien } else { ConvertTo-AccesDepuisConfig $null }
    $listes = @{ snmp = (& $copie (& $lire (& $lire $a 'snmp') 'communautes')); agent = (& $copie (& $lire (& $lire $a 'agent') 'motsDePasse')) }
    $port = [int](& $lire (& $lire $a 'agent') 'port'); if (-not $port) { $port = 12489 }
    $noms = @{ snmp = 'communauté SNMP'; agent = 'mot de passe NSClient++' }
    $e_ = @{ snmp = 'e'; agent = '' }   # l'accord : « communauté ajoutée », « mot de passe ajouté »
    foreach ($s in 'snmp', 'agent') {
        $op = & $lire $Obj $s
        if ($null -eq $op) { continue }
        $l = $listes[$s]
        $aj = & $lire $op 'ajouter'
        if ($aj) {
            $nom = ([string](& $lire $aj 'nom')).Trim(); $val = [string](& $lire $aj 'valeur')
            if ($nom.Length -gt 60 -or $nom -match '[\x00-\x1f<>]') { $erreurs.Add("$($noms[$s]) : nom illisible") }
            elseif (-not $val) { $erreurs.Add("$($noms[$s]) : la valeur manque") }
            elseif ($s -eq 'snmp' -and ($val.Length -gt 64 -or $val -notmatch '^[\x21-\x7e]+$')) { $erreurs.Add('communauté SNMP : 1 à 64 caractères visibles, sans espace ni accent') }
            elseif ($s -eq 'agent' -and ($val.Length -gt 128 -or $val -match '[\x00-\x1f&]')) { $erreurs.Add('mot de passe NSClient++ : 128 caractères au plus, sans « & » (le protocole de l''agent s''en sert de séparateur)') }
            elseif (@($l | Where-Object { $_.valeur -ceq $val }).Count) { $erreurs.Add("$($noms[$s]) : déjà dans la liste") }
            elseif ($l.Count -ge $script:ACCES_MAX) { $erreurs.Add("$($noms[$s]) : $($script:ACCES_MAX) au plus") }
            else { $l.Add([ordered]@{ id = (New-IdAcces); nom = $(if ($nom) { $nom } else { "$($noms[$s]) n°$($l.Count + 1)" }); valeur = $val }); $changes.Add("$($noms[$s]) ajouté$($e_[$s]) « $($l[$l.Count - 1].nom) »") }
        }
        $ret = [string](& $lire $op 'retirer')
        if ($ret) {
            $x = @($l | Where-Object { $_.id -eq $ret })
            if (-not $x.Count) { $erreurs.Add("$($noms[$s]) : introuvable") }
            elseif ($s -eq 'snmp' -and $l.Count -le 1) { $erreurs.Add('il faut garder au moins une communauté SNMP') }
            else { [void]$l.Remove($x[0]); $changes.Add("$($noms[$s]) retiré$($e_[$s]) « $($x[0].nom) »") }
        }
        $mon = [string](& $lire $op 'monter')
        if ($mon) {
            $x = @($l | Where-Object { $_.id -eq $mon })
            if ($x.Count -and $l.IndexOf($x[0]) -gt 0) { [void]$l.Remove($x[0]); $l.Insert(0, $x[0]); $changes.Add("$($noms[$s]) « $($x[0].nom) » essayé$($e_[$s]) d'abord") }
        }
        $ren = & $lire $op 'renommer'
        if ($ren) {
            $x = @($l | Where-Object { $_.id -eq [string](& $lire $ren 'id') }); $nn = ([string](& $lire $ren 'nom')).Trim()
            if (-not $x.Count) { $erreurs.Add("$($noms[$s]) : introuvable") }
            elseif (-not $nn -or $nn.Length -gt 60 -or $nn -match '[\x00-\x1f<>]') { $erreurs.Add("$($noms[$s]) : nom illisible (60 caractères au plus)") }
            elseif ($nn -cne $x[0].nom) { $changes.Add("$($noms[$s]) « $($x[0].nom) » renommé$($e_[$s]) « $nn »"); $x[0].nom = $nn }
        }
        if ($s -eq 'agent') {
            $pt = & $lire $op 'port'; $p = 0
            if ($null -ne $pt -and "$pt" -ne '') { if ([int]::TryParse([string]$pt, [ref]$p) -and $p -ge 1 -and $p -le 65535) { if ($p -ne $port) { $port = $p; $changes.Add("port de l'agent : $p") } } else { $erreurs.Add('port de l''agent : de 1 à 65535') } }
        }
    }
    return @{ erreurs = @($erreurs); changes = @($changes)
        acces = [ordered]@{ snmp = [ordered]@{ communautes = $listes.snmp.ToArray() }; agent = [ordered]@{ motsDePasse = $listes.agent.ToArray(); port = $port }
            modifie = [ordered]@{ par = [string](& $lire (& $lire $a 'modifie') 'par'); le = [string](& $lire (& $lire $a 'modifie') 'le') } } }
}

# Ce que la page voit : le nom, la longueur, l'identifiant — jamais la valeur.
function Get-AccesPublic {
    param($Acces)
    Set-StrictMode -Off
    $pub = { param($l) @(foreach ($e in @($l)) { if ($e) { [ordered]@{ id = [string]$e.id; nom = [string]$e.nom; longueur = ([string]$e.valeur).Length } } }) }
    return [ordered]@{
        # @( ) : une liste d'un seul élément resterait sinon un objet dans le JSON (la page attend une liste)
        snmp = [ordered]@{ communautes = @(& $pub $Acces.snmp.communautes) }
        agent = [ordered]@{ motsDePasse = @(& $pub $Acces.agent.motsDePasse); port = [int]$Acces.agent.port }
        modifie = [ordered]@{ par = [string]$Acces.modifie.par; le = [string]$Acces.modifie.le }
    }
}

# Les accès en place : donnees/acces.json, sinon config.json.
function Read-Acces {
    param([string]$Chemin, $Config)
    Set-StrictMode -Off
    if ($Chemin -and [IO.File]::Exists($Chemin)) {
        try {
            $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String
            $prendre = { param($l) @(foreach ($e in @($l)) { if ($e -and $e.id -and $e.valeur) { [ordered]@{ id = [string]$e.id; nom = [string]$e.nom; valeur = [string]$e.valeur } } }) }
            $c = & $prendre $j.snmp.communautes
            if (@($c).Count) {
                return [ordered]@{ snmp = [ordered]@{ communautes = @($c) }; agent = [ordered]@{ motsDePasse = @(& $prendre $j.agent.motsDePasse); port = $(if ($j.agent.port) { [int]$j.agent.port } else { 12489 }) }
                    modifie = [ordered]@{ par = [string]$j.modifie.par; le = [string]$j.modifie.le } }
            }
        } catch {}
    }
    return (ConvertTo-AccesDepuisConfig $Config)
}

# Écrit acces.json lisible par son seul propriétaire (root dans le conteneur), comme canal.json.
function Save-Acces {
    param($Acces, [string]$Chemin)
    $tmp = "$Chemin.tmp"
    try {
        $octets = [Text.UTF8Encoding]::new($false).GetBytes(($Acces | ConvertTo-Json -Depth 6))
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
        if ($IsLinux -or $IsMacOS) {
            $o = [IO.FileStreamOptions]::new(); $o.Mode = [IO.FileMode]::CreateNew; $o.Access = [IO.FileAccess]::Write
            $o.UnixCreateMode = [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite
            $fs = [IO.FileStream]::new($tmp, $o)
            try { $fs.Write($octets, 0, $octets.Length) } finally { $fs.Dispose() }
        }
        else { [IO.File]::WriteAllBytes($tmp, $octets) }
        [IO.File]::Move($tmp, $Chemin, $true)
        return $true
    }
    catch { try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } } catch {}; return $false }
}

# La communauté à employer pour un équipement : celle qu'il a retenue (snmpCommId), sinon la première.
function Get-CommunautePour {
    param($Enreg, $Communautes)
    Set-StrictMode -Off
    $l = @($Communautes)
    if (-not $l.Count) { return 'public' }
    $id = if ($Enreg -and ($Enreg -is [System.Collections.IDictionary]) -and $Enreg.Contains('snmpCommId')) { [string]$Enreg['snmpCommId'] } else { '' }
    if ($id) { foreach ($c in $l) { if ($c.id -eq $id) { return [string]$c.valeur } } }
    return [string]$l[0].valeur
}

# Après une lecture SNMP : la communauté retenue, ou la suivante pour le prochain relevé. Une communauté qui a déjà
# répondu ici en garde le bénéfice trois silences durant (un équipement qui redémarre ne la perd pas).
function Step-CommunauteSnmp {
    param($Enreg, $Communautes, [bool]$Reussi)
    Set-StrictMode -Off
    $l = @($Communautes)
    if ($l.Count -lt 1 -or -not ($Enreg -is [System.Collections.IDictionary])) { return }
    $id = if ($Enreg.Contains('snmpCommId')) { [string]$Enreg['snmpCommId'] } else { [string]$l[0].id }
    $i = 0; for ($k = 0; $k -lt $l.Count; $k++) { if ($l[$k].id -eq $id) { $i = $k; break } }
    if ($Reussi) { $Enreg['snmpCommId'] = [string]$l[$i].id; $Enreg['snmpCommOk'] = $true; $Enreg['snmpCommEchecs'] = 0; return }
    # une seule communauté : rien à faire tourner, on note seulement qu'elle ne répond plus (le décompte de la page)
    if ($l.Count -lt 2) { if ($Enreg.Contains('snmpCommOk')) { $Enreg['snmpCommOk'] = $false }; return }
    $e = 1 + $(if ($Enreg.Contains('snmpCommEchecs')) { [int]$Enreg['snmpCommEchecs'] } else { 0 })
    $connue = $Enreg.Contains('snmpCommOk') -and $Enreg['snmpCommOk']
    if (-not $connue -or $e -ge 3) { $Enreg['snmpCommId'] = [string]$l[($i + 1) % $l.Count].id; $Enreg['snmpCommEchecs'] = 0; $Enreg['snmpCommOk'] = $false }
    else { $Enreg['snmpCommEchecs'] = $e }
}

# Ce que sert chaque accès, pour la page (etat.acces) : combien d'équipements répondent avec chaque communauté et avec
# chaque mot de passe d'agent, et quelles machines refusent tous les mots de passe. Des identifiants, des nombres et
# des noms de machines — jamais un secret.
function Get-UsageAcces {
    param($Hotes, $Communautes, $MotsDePasse)
    Set-StrictMode -Off
    $cs = @{}; foreach ($c in @($Communautes)) { if ($c) { $cs[[string]$c.id] = 0 } }
    $ms = @{}; foreach ($m in @($MotsDePasse)) { if ($m) { $ms[[string]$m.id] = 0 } }
    $refus = [System.Collections.Generic.List[string]]::new(); $nRefus = 0
    foreach ($h in @($Hotes)) {
        if (-not ($h -is [System.Collections.IDictionary])) { continue }
        if ($h.Contains('snmpCommOk') -and $h['snmpCommOk'] -and $h.Contains('snmpCommId')) { $k = [string]$h['snmpCommId']; if ($cs.ContainsKey($k)) { $cs[$k]++ } }
        $mt = if ($h.Contains('metriques')) { $h['metriques'] } else { $null }
        if (-not $mt -or [string]$mt.source -ne 'agent') { continue }
        if ($mt.disponible -and $h.Contains('agentMdpId')) { $k = [string]$h['agentMdpId']; if ($ms.ContainsKey($k)) { $ms[$k]++ } }
        elseif (-not $mt.disponible -and $mt.mdpRefuse) {
            $nRefus++
            if ($refus.Count -lt 12) { $refus.Add($(if ($h.Contains('nom') -and $h['nom']) { [string]$h['nom'] } else { [string]$h['ip'] })) }
        }
    }
    return [ordered]@{
        snmp = @(foreach ($c in @($Communautes)) { if ($c) { [ordered]@{ id = [string]$c.id; repond = [int]$cs[[string]$c.id] } } })
        agent = @(foreach ($m in @($MotsDePasse)) { if ($m) { [ordered]@{ id = [string]$m.id; repond = [int]$ms[[string]$m.id] } } })
        agentRefus = $nRefus; agentRefusNoms = @($refus)
    }
}

# L'ordre d'essai des mots de passe d'agent pour un équipement : celui qu'il a retenu (agentMdpId) d'abord.
function Get-MotsDePasseAgentPour {
    param($Enreg, $MotsDePasse)
    Set-StrictMode -Off
    $l = @($MotsDePasse); if (-not $l.Count) { return @() }
    $id = if ($Enreg -and ($Enreg -is [System.Collections.IDictionary]) -and $Enreg.Contains('agentMdpId')) { [string]$Enreg['agentMdpId'] } else { '' }
    $tete = @($l | Where-Object { $_.id -eq $id }); $reste = @($l | Where-Object { $_.id -ne $id })
    return @($tete + $reste)
}
