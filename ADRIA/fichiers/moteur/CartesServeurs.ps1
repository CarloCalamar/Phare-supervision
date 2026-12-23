# (ADRIA, modification locale) Les cartes réseau des serveurs, chacune à SA prise — le schéma Branchements tire un câble par
# carte (cartesBranchees). Quatre sources, de la plus sûre à la plus déduite :
#   1. les cartes que GLPI connaît (cartesGlpi, lues par moteur/VmGlpi.ps1) ;
#   2. les autres ports de la même carte physique : même préfixe, le dernier octet à 7 près (cartes à 2 ou 4 ports), pourvu
#      que la MAC ne soit pas celle d'une AUTRE machine de l'inventaire (des PC achetés ensemble ont des MAC qui se suivent) ;
#   3. les autres membres d'un agrégat de liens (LACP) où une carte est déjà placée ;
#   4. pour un hyperviseur, les prises où passent ses machines virtuelles (son commutateur virtuel).
# L'hôte d'une VM (hoteVm) : l'hyperviseur dont une carte est sur sa prise (hoteVmSource = prise), sinon celui que dit GLPI
# (hoteVmGlpi, hoteVmSource = glpi) — le switch voit la VM là où elle tourne, GLPI là où elle était à son dernier inventaire.
function Update-CartesServeurs {
    param($Hotes, [hashtable]$Fdb, [hashtable]$Details)
    Set-StrictMode -Off
    $reVm = '^(00:15:5d|00:50:56|00:0c:29|00:05:69|00:1c:14|52:54:00|00:16:3e|08:00:27|00:1c:42)'
    # l'identité d'une machine : son nom court — NetBIOS d'abord (le DNS inverse est parfois périmé), puis déclaré, puis DNS
    $identite = {
        param($r)
        $smbN = ''; if ($r.Contains('smb') -and $r['smb']) { try { $smbN = [string]$r['smb'].nom } catch {} }
        foreach ($n in @($smbN, [string]$r['nomAdressage'], [string]$r['nom'])) {
            $c = (((($n -split ' \(')[0]) -split '\.')[0]).Trim().ToLowerInvariant()
            if ($c) { return $c }
        }
        return [string]$r['ip']
    }
    # un switch empilé (IRF) répond sous plusieurs adresses : une prise n'y est comptée qu'une fois
    $cleSw = {
        param($ip)
        $sn = ''; if ($Hotes.Contains($ip) -and $Hotes[$ip].Contains('snmp') -and $Hotes[$ip]['snmp']) { try { $sn = [string]$Hotes[$ip]['snmp'].sysName } catch {} }
        if ($sn) { "$sn|$(@($Details[$ip].sante).Count)" } else { [string]$ip }
    }
    $nomSw = { param($ip) if ($Hotes.Contains($ip) -and $Hotes[$ip]['nom']) { [string]$Hotes[$ip]['nom'] } else { [string]$ip } }
    $portDe = { param($ip, $nomP) if (-not $Details.ContainsKey($ip)) { return $null }; foreach ($pX in @($Details[$ip].sante)) { if ($pX -and [string]$pX.nom -eq [string]$nomP) { return $pX } }; return $null }

    # 1. où chaque MAC est vue : les prises qui ne sont ni montantes, ni bornes Wi-Fi, ni boucles
    $ou = @{}
    foreach ($sw in @($Fdb.Keys)) {
        if (-not $Details.ContainsKey($sw) -or -not $Fdb[$sw]) { continue }
        $parIx = @{}; foreach ($p in @($Details[$sw].sante)) { if ($p) { $parIx[[string]$p.index] = $p } }
        foreach ($kv in @($Fdb[$sw].GetEnumerator())) {
            $p = $parIx[[string]$kv.Value]
            if (-not $p -or $p.uplink -or $p.borne -or $p.boucle) { continue }
            $m = ([string]$kv.Key).ToLowerInvariant()
            if (-not $ou.ContainsKey($m)) { $ou[$m] = [System.Collections.Generic.List[object]]::new() }
            $ou[$m].Add(@{ ip = [string]$sw; p = $p })
        }
    }
    # 2. la MAC de chaque machine de l'inventaire -> son identité
    $macId = @{}
    foreach ($r in @($Hotes.Values)) { $m = ([string]$r['mac']).ToLowerInvariant(); if ($m) { $macId[$m] = (& $identite $r) } }

    # 3. les serveurs, une fois par machine : une 2e adresse du même serveur (même identité) n'a pas ses propres câbles
    # (une machine virtuelle n'a pas de carte physique : elle passe par le commutateur virtuel de son hôte)
    $serveurs = @($Hotes.Values | Where-Object { ([string]$_['type'] -match '^(Hyperviseur|Serveur|NAS)' -or ($_.Contains('cartesGlpi') -and $_['cartesGlpi'])) -and ([string]$_['mac']).ToLowerInvariant() -notmatch $reVm } |
            Sort-Object { if ([string]$_['nomAdressage'] -match '\(') { 1 } else { 0 } }, { if ([string]$_['type'] -eq 'Hyperviseur') { 0 } else { 1 } }, { try { [version]([string]$_['ip']) } catch { [version]'0.0' } })
    $faits = @{}; $res = @{}   # identité -> ip retenue ; ip -> liste de cartes
    foreach ($r in @($Hotes.Values)) { if ($r.Contains('cartesBranchees')) { $r.Remove('cartesBranchees') } }
    foreach ($r in $serveurs) {
        $id = & $identite $r
        if ($faits.ContainsKey($id)) { continue }
        $faits[$id] = [string]$r['ip']
        $macR = ([string]$r['mac']).ToLowerInvariant()
        $cartes = [ordered]@{}
        if ($r.Contains('cartesGlpi')) { foreach ($c in @($r['cartesGlpi'])) { $m = ([string]$c.mac).ToLowerInvariant(); if ($m -and $m -ne $macR -and -not $cartes.Contains($m)) { $cartes[$m] = @{ nom = [string]$c.nom; origine = 'GLPI' } } } }
        $bases = @(@($macR) + @($cartes.Keys) | Where-Object { $_ -and $_.Length -eq 17 -and $_ -notmatch $reVm })
        foreach ($b in $bases) {
            $pre = $b.Substring(0, 14); $der = [Convert]::ToInt32($b.Substring(15, 2), 16)
            foreach ($m in @($ou.Keys)) {
                if ($m.Length -ne 17 -or -not $m.StartsWith($pre) -or $m -eq $macR -or $cartes.Contains($m)) { continue }
                if ([math]::Abs([Convert]::ToInt32($m.Substring(15, 2), 16) - $der) -gt 7) { continue }
                if ($macId.ContainsKey($m) -and $macId[$m] -ne $id) { continue }
                $cartes[$m] = @{ nom = ''; origine = 'déduit' }
            }
        }
        $lC = [System.Collections.Generic.List[object]]::new(); $vus = @{}
        $brR = $r['branchement']
        if ($brR) { $vus["$(& $cleSw ([string]$brR.switchIp))|$([string]$brR.port)"] = $true }
        $net = ([string]$r['ip']) -replace '\.\d+$', '.'
        $brIp = if ($brR) { [string]$brR.switchIp } else { '' }
        foreach ($m in @($cartes.Keys)) {
            if (-not $ou.ContainsKey($m)) { continue }
            $o = @($ou[$m] | Sort-Object { [int]$_.p.macs }, { if ($_.ip -eq $brIp) { 0 } elseif ($_.ip.StartsWith($net)) { 1 } else { 2 } }, { try { [version]$_.ip } catch { [version]'0.0' } } | Select-Object -First 1)
            if ($o.Count -eq 0) { continue }
            $cle = "$(& $cleSw $o[0].ip)|$([string]$o[0].p.nom)"; if ($vus.ContainsKey($cle)) { continue }; $vus[$cle] = $true
            $lC.Add([ordered]@{ nom = [string]$cartes[$m].nom; mac = $m; origine = [string]$cartes[$m].origine; switchIp = [string]$o[0].ip; switch = (& $nomSw $o[0].ip); port = [string]$o[0].p.nom; vitesse = $o[0].p.vitesse; vlan = $o[0].p.vlanNatif; agregat = [string]$o[0].p['nomAgregat'] })
        }
        # les autres membres de l'agrégat de liens d'une prise déjà retenue (la sienne comprise) : un câble chacun
        $retenues = @($lC.ToArray()); if ($brR) { $retenues += [ordered]@{ switchIp = [string]$brR.switchIp; port = [string]$brR.port } }
        foreach ($cB in $retenues) {
            $pB = & $portDe ([string]$cB.switchIp) ([string]$cB.port)
            if (-not $pB -or -not [string]$pB['nomAgregat']) { continue }
            foreach ($pM in @($Details[[string]$cB.switchIp].sante)) {
                if (-not $pM -or [string]$pM['nomAgregat'] -ne [string]$pB['nomAgregat'] -or [string]$pM.nom -eq [string]$pB.nom -or -not $pM.up) { continue }
                $cle = "$(& $cleSw ([string]$cB.switchIp))|$([string]$pM.nom)"; if ($vus.ContainsKey($cle)) { continue }; $vus[$cle] = $true
                $lC.Add([ordered]@{ nom = ''; mac = ''; origine = 'agrégat'; switchIp = [string]$cB.switchIp; switch = (& $nomSw ([string]$cB.switchIp)); port = [string]$pM.nom; vitesse = $pM.vitesse; vlan = $pM.vlanNatif; agregat = [string]$pM['nomAgregat'] })
            }
        }
        $res[[string]$r['ip']] = @{ r = $r; l = $lC; vus = $vus }
    }

    # 4. l'hôte de chaque VM : l'hyperviseur dont la prise, ou une carte, est la sienne
    $prisesHyp = @{}
    foreach ($e in $res.Values) {
        if ([string]$e.r['type'] -ne 'Hyperviseur') { continue }
        foreach ($k in @($e.vus.Keys)) { if (-not $prisesHyp.ContainsKey($k)) { $prisesHyp[$k] = [string]$e.r['ip'] } }
    }
    # Le switch voit où une VM tourne MAINTENANT : une VM migrée d'un nœud du cluster à l'autre est derrière le nouveau, alors
    # que l'inventaire GLPI (hoteVmGlpi) date du dernier passage de l'agent. La prise l'emporte donc ; GLPI ne sert qu'à défaut.
    $primaire = { param($ip) if (-not $ip -or -not $Hotes.Contains($ip)) { return $null }; $i = $faits[(& $identite $Hotes[$ip])]; if ($i -and $res.ContainsKey($i)) { $i } else { $null } }
    $vms = [System.Collections.Generic.List[object]]::new()
    foreach ($v in @($Hotes.Values)) {
        $g = [string]$v['hoteVmGlpi']
        if (-not $g -and $v['hoteVm'] -and [string]$v['hoteVmSource'] -ne 'prise') { $g = [string]$v['hoteVm']; $v.hoteVmGlpi = $g }   # (rattachée avant hoteVmGlpi)
        if ($v.Contains('hoteVm')) { $v.Remove('hoteVm') }; if ($v.Contains('hoteVmSource')) { $v.Remove('hoteVmSource') }
        if ([string]$v['type'] -eq 'Hyperviseur' -or (-not $g -and ([string]$v['mac']).ToLowerInvariant() -notmatch $reVm)) { continue }
        $bV = $v['branchement']; $k = ''; $pV = $null
        if ($bV) { $pV = & $portDe ([string]$bV.switchIp) ([string]$bV.port); if ($pV) { $k = "$(& $cleSw ([string]$bV.switchIp))|$([string]$pV.nom)" } }
        $vms.Add(@{ v = $v; g = $g; k = $k; sw = $(if ($bV) { [string]$bV.switchIp } else { '' }); p = $pV })
    }
    # 5. une prise de VM qu'aucune carte connue n'explique (le commutateur virtuel d'un hyperviseur dont les cartes ne parlent pas
    #    en leur nom) : à l'hyperviseur que GLPI y désigne le plus souvent, avec un bonus s'il a déjà une prise sur le même switch.
    #    Un inventaire GLPI de plus de 14 jours compte cinq fois moins (à l'ADRIA, celui de SRV-HYPERV-B datait de 4 mois : six
    #    VM migrées depuis sur SRV-HYPERV-A lui étaient encore prêtées)
    $poidsG = {
        param($ip)
        $dI = $null; try { $gI = $Hotes[$ip]['glpi']; if ($gI) { $dI = [datetime]::Parse([string]$gI.inventaire) } } catch {}
        if ($dI -and ((Get-Date) - $dI).TotalDays -le 14) { 1.0 } else { 0.2 }
    }
    $votes = @{}
    foreach ($x in $vms) {
        if (-not $x.k -or $prisesHyp.ContainsKey($x.k)) { continue }
        $h = & $primaire $x.g; if (-not $h -or [string]$res[$h].r['type'] -ne 'Hyperviseur') { continue }
        if (-not $votes.ContainsKey($x.k)) { $votes[$x.k] = @{} }
        $votes[$x.k][$h] = (& $poidsG $x.g) + $(if ($votes[$x.k].ContainsKey($h)) { $votes[$x.k][$h] } else { 0 })
    }
    foreach ($k in @($votes.Keys)) {
        $swK = $k.Substring(0, $k.LastIndexOf('|') + 1)
        $meilleur = $null; $score = -1.0
        foreach ($h in @($votes[$k].Keys | Sort-Object)) {
            $s = [double]$votes[$k][$h]
            if (@($res[$h].vus.Keys | Where-Object { $_.StartsWith($swK) }).Count) { $s += 1.5 }
            if ($s -gt $score) { $score = $s; $meilleur = $h }
        }
        if ($meilleur) { $prisesHyp[$k] = $meilleur }
    }
    # 6. l'hôte de chaque VM, et le commutateur virtuel de chaque hyperviseur : les prises où passent ses VM
    foreach ($x in $vms) {
        $v = $x.v
        if ($x.k -and $prisesHyp.ContainsKey($x.k) -and $prisesHyp[$x.k] -ne [string]$v['ip']) {
            $h = $prisesHyp[$x.k]; $v.hoteVm = $h; $v.hoteVmSource = 'prise'
            $e = $res[$h]
            if (-not $e.vus.ContainsKey($x.k)) {
                $e.vus[$x.k] = $true
                $e.l.Add([ordered]@{ nom = ''; mac = ''; origine = 'VM'; switchIp = $x.sw; switch = (& $nomSw $x.sw); port = [string]$x.p.nom; vitesse = $x.p.vitesse; vlan = $x.p.vlanNatif; agregat = [string]$x.p['nomAgregat'] })
            }
        }
        elseif ($x.g) { $v.hoteVm = $x.g; $v.hoteVmSource = 'glpi' }
    }
    $n = 0
    foreach ($e in $res.Values) { if ($e.l.Count) { $e.r.cartesBranchees = $e.l.ToArray(); $n += $e.l.Count } }
    return $n
}
