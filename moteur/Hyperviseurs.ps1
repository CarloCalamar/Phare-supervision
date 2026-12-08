# Hyperviseurs.ps1 — (lot 251, 08/12/2026) la vue « Hyperviseurs » des datacenters : sur quel ESXi tourne chaque VM, les
# cartes réseau physiques des ESXi et les VLAN des VM.
#
# Phare n'a pas (encore) de compte sur le vCenter : ses données sont un INSTANTANÉ, donnees/hyperviseurs.json —
#   - l'inventaire réseau (hôtes, cartes physiques, vSwitch, groupes de ports, VMkernel, réseaux de chaque VM) lu le 08/12 dans
#     le vCenter avec le compte de l'utilisateur, en lecture seule (API vim25) ;
#   - la place des VM (hôte, allumée ou non, IP, vCPU, mémoire), que la page peut REMPLACER par un nouvel export CSV de
#     l'onglet « VM » du vCenter (Merge-ExportHyperviseurs) : l'inventaire réseau, lui, est gardé.
# Le jour où un compte en lecture seule existera, la lecture deviendra automatique ; le format reste le même.
#Requires -Version 7.2

Set-StrictMode -Version Latest

function Read-Hyperviseurs {
    param([Parameter(Mandatory)][string]$Chemin)
    if (-not [IO.File]::Exists($Chemin)) { return $null }
    try { return ([IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -AsHashtable) } catch { return $null }
}

function Save-Hyperviseurs {
    param([Parameter(Mandatory)]$Donnees, [Parameter(Mandatory)][string]$Chemin)
    $tmp = "$Chemin.tmp"
    try {
        [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $Donnees -Depth 10 -Compress), [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $tmp -Destination $Chemin -Force
        return $true
    } catch { try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch {}; return $false }
}

# Un texte venu de la page : sans caractère de contrôle, borné. ($null si absent)
function ConvertTo-TexteHv {
    param($Valeur, [int]$Max = 120)
    if ($null -eq $Valeur) { return '' }
    $t = ([string]$Valeur) -replace '[\x00-\x1F\x7F]', ' '
    $t = $t.Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max) }
    return $t
}

# Le nouvel export de la page : { vms: [ { n, h, on, ip, cpu, ram, os, dns, ctrl, svg } ] } (la page a lu le CSV).
# Rend @{ ok; erreur; donnees } : les VM remplacées, l'inventaire réseau et les réseaux connus de chaque VM gardés.
function Merge-ExportHyperviseurs {
    param($Actuel, $Envoi, [string]$Par = '')
    $vms = @()
    try { $vms = @($Envoi.vms) } catch { $vms = @() }
    if (-not $vms.Count) { return @{ ok = $false; erreur = 'aucune VM dans l''envoi' } }
    if ($vms.Count -gt 1000) { return @{ ok = $false; erreur = 'trop de VM (plus de 1000)' } }
    $anciens = @{}
    if ($Actuel -and $Actuel.Contains('vms')) { foreach ($v in @($Actuel.vms)) { if ($v -and $v.n) { $anciens[[string]$v.n] = $v } } }
    $liste = [System.Collections.Generic.List[object]]::new()
    foreach ($v in $vms) {
        $n = ConvertTo-TexteHv $v.n 80
        if (-not $n) { continue }
        $h = (ConvertTo-TexteHv $v.h 120) -replace '\.fmt\.local$', ''
        if ($h -and $h -notmatch '^[A-Za-z0-9._-]{1,120}$') { return @{ ok = $false; erreur = "hôte illisible pour « $n »" } }
        $ip = ConvertTo-TexteHv $v.ip 15
        if ($ip -and $ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { $ip = '' }
        $cpu = 0; [void][int]::TryParse([string]$v.cpu, [ref]$cpu); if ($cpu -lt 0 -or $cpu -gt 1024) { $cpu = 0 }
        # (une liste d'un seul réseau, rendue par un « if », serait déballée en simple texte : @( … ) la garde en liste)
        $res = @(if ($anciens.ContainsKey($n) -and $anciens[$n].Contains('reseaux')) { $anciens[$n].reseaux | ForEach-Object { ConvertTo-TexteHv $_ 80 } })
        $liste.Add([ordered]@{
            n = $n; h = $h; on = [bool]$v.on; ip = $ip; cpu = $cpu
            ram = ConvertTo-TexteHv $v.ram 20; os = ConvertTo-TexteHv $v.os 120; dns = ConvertTo-TexteHv $v.dns 120
            ctrl = [bool]$v.ctrl; svg = ConvertTo-TexteHv $v.svg 40; reseaux = [object[]]$res
        })
    }
    if (-not $liste.Count) { return @{ ok = $false; erreur = 'aucune VM lisible' } }
    $d = if ($Actuel) { $Actuel } else { [ordered]@{ hotes = @(); vcenter = [ordered]@{} } }
    $d.vms = @($liste)
    $d.placementLe = (Get-Date).ToString('o')
    $d.placementSource = "export CSV du vCenter, importé dans la page$(if ($Par) { " par $Par" })"
    return @{ ok = $true; donnees = $d }
}
