# Snmp.ps1 — supervision des équipements réseau (switchs, routeurs) en SNMP v2c.
# Implémentation 100 % .NET (encodage/décodage BER à la main, UDP) : aucune
# dépendance, aucun objet COM Windows -> fonctionne aussi hors Windows, ce qui
# prépare un hébergement en conteneur.
#
# Lecture seule (GetRequest uniquement). Le port SNMP est l'UDP 161.
#Requires -Version 7.2

Set-StrictMode -Version Latest

$script:OID_SNMP = [ordered]@{
    sysDescr    = '1.3.6.1.2.1.1.1.0'
    sysObjectID = '1.3.6.1.2.1.1.2.0'
    sysUpTime   = '1.3.6.1.2.1.1.3.0'
    sysContact  = '1.3.6.1.2.1.1.4.0'
    sysName     = '1.3.6.1.2.1.1.5.0'
    sysLocation = '1.3.6.1.2.1.1.6.0'
    ifNumber    = '1.3.6.1.2.1.2.1.0'
    ifDescr     = '1.3.6.1.2.1.2.2.1.2'
    ifOperStatus = '1.3.6.1.2.1.2.2.1.8'
    ifAlias     = '1.3.6.1.2.1.31.1.1.1.18'
}

# Ouvrier AUTONOME : tout le SNMP y est inline, pour être exécuté dans un runspace
# isolé par le collecteur (collecte concurrente, jamais bloquante).
$script:TravailSnmp = {
    param($Hote, $Communaute, $DelaiMs, $MaxPorts, $Prises)
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "snmp $Hote`n") } catch {} }; throw 'démonstration : aucune adresse hors de la boucle locale' }   # (verrou de la démonstration)

    function _len([int]$n) {
        if ($n -lt 0x80) { return , [byte]$n }
        $b = [System.Collections.Generic.List[byte]]::new(); $v = $n
        while ($v -gt 0) { $b.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }
        return @([byte](0x80 -bor $b.Count)) + $b.ToArray()
    }
    function _tlv([byte]$tag, [byte[]]$c) { return @($tag) + (_len $c.Length) + $c }
    function _int([int]$v) {
        $b = [System.Collections.Generic.List[byte]]::new()
        if ($v -eq 0) { $b.Add(0) } else { $x = $v; while ($x -ne 0 -and $x -ne -1) { $b.Insert(0, [byte]($x -band 0xFF)); $x = $x -shr 8 }; if ($v -gt 0 -and ($b[0] -band 0x80)) { $b.Insert(0, 0) } }
        return _tlv 0x02 $b.ToArray()
    }
    function _oid([string]$o) {
        $p = $o.TrimStart('.').Split('.') | ForEach-Object { [uint32]$_ }
        $b = [System.Collections.Generic.List[byte]]::new(); $b.Add([byte](40 * $p[0] + $p[1]))
        for ($i = 2; $i -lt $p.Count; $i++) {
            $v = $p[$i]; $pile = [System.Collections.Generic.List[byte]]::new(); $pile.Add([byte]($v -band 0x7F)); $v = $v -shr 7
            while ($v -gt 0) { $pile.Insert(0, [byte](($v -band 0x7F) -bor 0x80)); $v = $v -shr 7 }
            $b.AddRange($pile)
        }
        return _tlv 0x06 $b.ToArray()
    }
    function _rtlv([byte[]]$b, [ref]$pos) {
        if ($pos.Value -ge $b.Length) { return $null }
        $tag = $b[$pos.Value]; $pos.Value++
        $len = $b[$pos.Value]; $pos.Value++
        if ($len -band 0x80) { $n = $len -band 0x7F; $len = 0; for ($i = 0; $i -lt $n; $i++) { $len = ($len -shl 8) -bor $b[$pos.Value]; $pos.Value++ } }
        $val = if ($len -gt 0) { $b[$pos.Value..($pos.Value + $len - 1)] } else { @() }
        $pos.Value += $len
        return @{ tag = $tag; val = [byte[]]$val }
    }
    function _get([string]$ip, [string]$comm, [string]$o, [int]$t) {
        $u = [System.Net.Sockets.UdpClient]::new()
        try {
            $u.Client.ReceiveTimeout = $t; $u.Connect($ip, 161)
            $vb = _tlv 0x30 ((_oid $o) + (_tlv 0x05 @()))
            $pdu = _tlv 0xA0 ((_int 1234) + (_int 0) + (_int 0) + (_tlv 0x30 $vb))
            $pkt = [byte[]](_tlv 0x30 ((_int 1) + (_tlv 0x04 ([Text.Encoding]::ASCII.GetBytes($comm))) + $pdu))
            $null = $u.Send($pkt, $pkt.Length)
            $ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
            $resp = $u.Receive([ref]$ep)
            $etatSnmp.repondu = $true
            $p = 0; $seq = _rtlv $resp ([ref]$p); if (-not $seq) { return $null }
            $p2 = 0
            $null = _rtlv $seq.val ([ref]$p2); $null = _rtlv $seq.val ([ref]$p2)
            $pduR = _rtlv $seq.val ([ref]$p2); if (-not $pduR) { return $null }
            $p3 = 0
            $null = _rtlv $pduR.val ([ref]$p3); $null = _rtlv $pduR.val ([ref]$p3); $null = _rtlv $pduR.val ([ref]$p3)
            $vbl = _rtlv $pduR.val ([ref]$p3); if (-not $vbl) { return $null }
            $p4 = 0; $vb1 = _rtlv $vbl.val ([ref]$p4); if (-not $vb1) { return $null }
            $p5 = 0; $null = _rtlv $vb1.val ([ref]$p5)
            $v = _rtlv $vb1.val ([ref]$p5); if (-not $v) { return $null }
            if ($v.tag -eq 0x04) { return ([Text.Encoding]::UTF8.GetString($v.val)).Trim() }
            if ($v.tag -in 0x02, 0x40, 0x41, 0x42, 0x43, 0x46) { $n = [uint64]0; foreach ($x in $v.val) { $n = ($n -shl 8) -bor $x }; return $n }
            return $null   # noSuchObject / noSuchInstance / endOfMibView
        } catch { return $null } finally { try { $u.Close() } catch {} }
    }

    # (ADRIA, 23/12) l'état de plusieurs interfaces en une seule question : rend une valeur par objet demandé ($null : objet
    # absent), ou $null si l'équipement n'a pas répondu (ou refuse une question aussi longue).
    function _etats([string]$ip, [string]$comm, [string[]]$oids, [int]$t) {
        $u = [System.Net.Sockets.UdpClient]::new()
        try {
            $u.Client.ReceiveTimeout = $t; $u.Connect($ip, 161)
            $vb = @(foreach ($o in $oids) { _tlv 0x30 ((_oid $o) + (_tlv 0x05 @())) })
            $pdu = _tlv 0xA0 ((_int 1235) + (_int 0) + (_int 0) + (_tlv 0x30 $vb))
            $pkt = [byte[]](_tlv 0x30 ((_int 1) + (_tlv 0x04 ([Text.Encoding]::ASCII.GetBytes($comm))) + $pdu))
            $null = $u.Send($pkt, $pkt.Length)
            $ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
            $resp = $u.Receive([ref]$ep)
            $p = 0; $seq = _rtlv $resp ([ref]$p)
            $p2 = 0; $null = _rtlv $seq.val ([ref]$p2); $null = _rtlv $seq.val ([ref]$p2); $pduR = _rtlv $seq.val ([ref]$p2)
            $p3 = 0; $null = _rtlv $pduR.val ([ref]$p3); $err = _rtlv $pduR.val ([ref]$p3); $null = _rtlv $pduR.val ([ref]$p3); $vbl = _rtlv $pduR.val ([ref]$p3)
            if (@($err.val | Where-Object { $_ }).Count) { return $null }
            $p4 = 0; $vals = [System.Collections.Generic.List[object]]::new()
            while ($p4 -lt $vbl.val.Length) {
                $vb1 = _rtlv $vbl.val ([ref]$p4); $p5 = 0; $null = _rtlv $vb1.val ([ref]$p5); $v = _rtlv $vb1.val ([ref]$p5)
                if ($v -and $v.tag -eq 0x02 -and $v.val.Length) { $vals.Add([int]$v.val[-1]) } else { $vals.Add($null) }
            }
            if ($vals.Count -ne $oids.Count) { return $null }
            return , $vals.ToArray()
        } catch { return $null } finally { try { $u.Close() } catch {} }
    }

    # (lot 200) versionSnmp : la version que Phare emploie pour le lire (ici toujours v2c) — montrée sur la fiche et dans les tableaux
    $r = [ordered]@{ atteignable = $false; source = 'snmp'; erreur = $null; versionSnmp = 'v2c'; sysName = $null; sysDescr = $null; sysLocation = $null; uptimeSec = $null; nbPorts = $null; portsActifs = $null; ports = @() }
    $etatSnmp = @{ repondu = $false }   # une réponse est-elle arrivée, même vide ? (posé par _get)
    $d = _get $Hote $Communaute '1.3.6.1.2.1.1.1.0' $DelaiMs
    # (ADRIA, 09/12) une passerelle LoRaWAN Multitech (mPower) répond bien, mais sans le groupe « system » standard :
    # sa vue SNMP ne montre que la branche privée Multitech (1.3.6.1.4.1.995.15). Elle passait pour muette. On ne tente
    # cette branche que si l'équipement a RÉPONDU (objet absent) : un équipement vraiment muet ne coûte pas un délai de plus.
    if ($null -eq $d -and $etatSnmp.repondu) {
        $mtsModele = _get $Hote $Communaute '1.3.6.1.4.1.995.15.1.1.1.0' $DelaiMs   # mtsRouterSystemModelId
        if ($null -ne $mtsModele -and [string]$mtsModele) {
            $mts = [ordered]@{ modele = [string]$mtsModele; serie = $null; firmware = $null; sntpActif = $null; sntpIntervalleMin = $null; sntpServeur = $null; wanActif = $null }
            $mts.serie = [string](_get $Hote $Communaute '1.3.6.1.4.1.995.15.1.1.2.0' $DelaiMs)      # mtsRouterSystemSerialNumber
            $mts.firmware = [string](_get $Hote $Communaute '1.3.6.1.4.1.995.15.1.1.3.0' $DelaiMs)   # mtsRouterSystemFirmware
            $t = _get $Hote $Communaute '1.3.6.1.4.1.995.15.1.1.4.0' $DelaiMs                         # mtsRouterSystemUpTime (TimeTicks)
            if ($null -ne $t) { $r.uptimeSec = [int]([double]$t / 100) }
            # synchronisation de l'heure : 1 = activée, 2 = désactivée (MtsEnabledStatus)
            $v = _get $Hote $Communaute '1.3.6.1.4.1.995.15.19.1.1.0' $DelaiMs
            if ($null -ne $v -and [int]$v -in 1, 2) { $mts.sntpActif = ([int]$v -eq 1) }
            $v = _get $Hote $Communaute '1.3.6.1.4.1.995.15.19.1.2.0' $DelaiMs
            if ($null -ne $v) { $mts.sntpIntervalleMin = [int]$v }
            $v = _get $Hote $Communaute '1.3.6.1.4.1.995.15.19.1.3.1.3.1' $DelaiMs                   # premier serveur SNTP
            if ($null -ne $v) { $mts.sntpServeur = [string]$v }
            # l'interface qui porte la sortie (WAN) en ce moment : table de gestion WAN, colonne « courante » (1 = oui)
            for ($i = 1; $i -le 4; $i++) {
                $nomW = _get $Hote $Communaute "1.3.6.1.4.1.995.15.24.1.1.1.2.$i" $DelaiMs
                if ($null -eq $nomW) { break }
                $cour = _get $Hote $Communaute "1.3.6.1.4.1.995.15.24.1.1.1.4.$i" $DelaiMs
                if ($null -ne $cour -and [int]$cour -eq 1) { $mts.wanActif = [string]$nomW; break }
            }
            $r.atteignable = $true
            $r.sysDescr = "MultiTech $($mts.modele)$(if ($mts.firmware) { ", mPower $($mts.firmware)" })"
            $r.multitech = $mts
            return $r
        }
    }
    if ($null -eq $d) { $r.erreur = $(if ($etatSnmp.repondu) { 'Repond en SNMP, mais sans description (sysDescr) lisible avec cette communaute' } else { 'Aucune reponse SNMP (communaute, ACL de l equipement, ou SNMP desactive)' }); return $r }
    $r.atteignable = $true
    $r.sysDescr = [string]$d
    $r.sysName = [string](_get $Hote $Communaute '1.3.6.1.2.1.1.5.0' $DelaiMs)
    $r.sysLocation = [string](_get $Hote $Communaute '1.3.6.1.2.1.1.6.0' $DelaiMs)
    $t = _get $Hote $Communaute '1.3.6.1.2.1.1.3.0' $DelaiMs
    if ($null -ne $t) { $r.uptimeSec = [int]([double]$t / 100) }   # TimeTicks = centiemes de seconde
    $nb = _get $Hote $Communaute '1.3.6.1.2.1.2.1.0' $DelaiMs
    if ($null -ne $nb) {
        $r.nbPorts = [int]$nb
        $max = [math]::Min([int]$nb, [int]$MaxPorts)
        $ports = [System.Collections.Generic.List[object]]::new(); $actifs = 0
        # (ADRIA, 23/12) « 3 ports actifs » sur une pile qui en a 70 : les interfaces ne se suivent pas d'un boîtier à l'autre, et
        # les premières ne sont pas toujours des prises (NULL0, Vlanif1). Les vraies prises, connues par la lecture détaillée
        # (Get-PrisesSwitch), sont relues par paquets de 25 ; un paquet sans réponse garde l'état de cette lecture. Sans elles
        # (switch jamais lu en détail, ou renuméroté) : les premières interfaces, comme avant.
        $lp = @($Prises | Where-Object { $_ }); $relues = 0
        for ($k = 0; $k -lt $lp.Count; $k += 25) {
            $lot = @($lp[$k..([math]::Min($k + 24, $lp.Count - 1))]); $oidsL = [string[]]@($lot | ForEach-Object { "1.3.6.1.2.1.2.2.1.8.$($_.index)" })
            $et = _etats $Hote $Communaute $oidsL ([math]::Min(1200, [int]$DelaiMs))
            if ($null -eq $et -and ($relues -or $k -eq 0)) { $et = _etats $Hote $Communaute $oidsL ([math]::Min(1200, [int]$DelaiMs)) }
            if ($null -ne $et) { $relues++ }
            for ($j = 0; $j -lt $lot.Count; $j++) {
                if ($null -ne $et -and $null -eq $et[$j]) { continue }
                $up = if ($null -ne $et) { $et[$j] -eq 1 } else { [bool]$lot[$j].up }
                if ($up) { $actifs++ }
                $ports.Add([ordered]@{ index = [int]$lot[$j].index; nom = [string]$lot[$j].nom; operUp = $up })
            }
        }
        if ($ports.Count) { $max = 0 }
        for ($i = 1; $i -le $max; $i++) {
            $st = _get $Hote $Communaute "1.3.6.1.2.1.2.2.1.8.$i" $DelaiMs
            if ($null -eq $st) { continue }
            $nomP = _get $Hote $Communaute "1.3.6.1.2.1.2.2.1.2.$i" $DelaiMs
            $up = ([int]$st -eq 1); if ($up) { $actifs++ }
            $ports.Add([ordered]@{ index = $i; nom = [string]$nomP; operUp = $up })
        }
        $r.ports = @($ports); $r.portsActifs = $actifs
    }

    # Onduleur : MIB UPS normalisée (RFC 1628), puis PowerNet d'APC en repli.
    #
    # Un onduleur dont on ne lit que le sysDescr et l'état du port réseau ne sert
    # à rien : ce qu'on veut savoir, c'est la charge de la batterie, l'autonomie
    # restante et si l'appareil est passé sur batterie. On ne tente ces lectures
    # que si l'équipement s'annonce comme un onduleur, pour ne pas infliger six
    # requêtes supplémentaires à chaque switch du parc.
    $estOnduleur = ([string]$r.sysDescr -match '(?i)\bUPS\b|onduleur|American Power Conversion|\bAPC\b|Eaton|MGE|Riello|Socomec|Liebert|Vertiv')
    if ($estOnduleur) {
        $o = [ordered]@{ chargePct = $null; autonomieMin = $null; surBatterie = $null; chargeSortiePct = $null; tensionEntreeV = $null; temperatureC = $null }

        # RFC 1628 (upsMIB) — commune à beaucoup de constructeurs
        $v = _get $Hote $Communaute '1.3.6.1.2.1.33.1.2.4.0' $DelaiMs      # upsEstimatedChargeRemaining (%)
        if ($null -ne $v) { $o.chargePct = [int]$v }
        $v = _get $Hote $Communaute '1.3.6.1.2.1.33.1.2.3.0' $DelaiMs      # upsEstimatedMinutesRemaining
        if ($null -ne $v) { $o.autonomieMin = [int]$v }
        $v = _get $Hote $Communaute '1.3.6.1.2.1.33.1.2.1.0' $DelaiMs      # upsBatteryStatus : 2 = normal
        if ($null -ne $v) { $o.surBatterie = ([int]$v -ne 2) }
        $v = _get $Hote $Communaute '1.3.6.1.2.1.33.1.4.4.1.5.1' $DelaiMs  # upsOutputPercentLoad
        if ($null -ne $v) { $o.chargeSortiePct = [int]$v }

        # PowerNet (APC) — les cartes NMC ne publient pas toutes la MIB normalisée
        if ($null -eq $o.chargePct) {
            $v = _get $Hote $Communaute '1.3.6.1.4.1.318.1.1.1.2.2.1.0' $DelaiMs   # upsAdvBatteryCapacity
            if ($null -ne $v) { $o.chargePct = [int]$v }
        }
        if ($null -eq $o.autonomieMin) {
            $v = _get $Hote $Communaute '1.3.6.1.4.1.318.1.1.1.2.2.3.0' $DelaiMs   # upsAdvBatteryRunTimeRemaining (TimeTicks)
            if ($null -ne $v) { $o.autonomieMin = [int]([double]$v / 6000) }
        }
        if ($null -eq $o.surBatterie) {
            $v = _get $Hote $Communaute '1.3.6.1.4.1.318.1.1.1.4.1.1.0' $DelaiMs   # upsBasicOutputStatus : 2 = sur secteur
            if ($null -ne $v) { $o.surBatterie = ([int]$v -ne 2) }
        }
        if ($null -eq $o.chargeSortiePct) {
            $v = _get $Hote $Communaute '1.3.6.1.4.1.318.1.1.1.4.2.3.0' $DelaiMs   # upsAdvOutputLoad
            if ($null -ne $v) { $o.chargeSortiePct = [int]$v }
        }
        # (ADRIA, 23/12) la puissance fournie, en watts : la somme des phases (RFC 1628), sinon la valeur d'APC
        $v = _get $Hote $Communaute '1.3.6.1.2.1.33.1.4.4.1.4.1' $DelaiMs          # upsOutputPower, 1re phase
        if ($null -ne $v -and [int]$v -ge 0) {
            $w = [int]$v; $nbL = _get $Hote $Communaute '1.3.6.1.2.1.33.1.4.3.0' $DelaiMs   # upsOutputNumLines
            if ($null -ne $nbL -and [int]$nbL -in 2, 3) { foreach ($iL in 2..[int]$nbL) { $x = _get $Hote $Communaute "1.3.6.1.2.1.33.1.4.4.1.4.$iL" $DelaiMs; if ($null -ne $x -and [int]$x -gt 0) { $w += [int]$x } } }
            $o.puissanceW = $w
        }
        else { $v = _get $Hote $Communaute '1.3.6.1.4.1.318.1.1.1.4.2.8.0' $DelaiMs; if ($null -ne $v -and [int]$v -ge 0) { $o.puissanceW = [int]$v } }   # upsAdvOutputActivePower
        $v = _get $Hote $Communaute '1.3.6.1.4.1.318.1.1.1.3.2.1.0' $DelaiMs       # upsAdvInputLineVoltage
        if ($null -ne $v) { $o.tensionEntreeV = [int]$v }
        $v = _get $Hote $Communaute '1.3.6.1.4.1.318.1.1.1.2.2.2.0' $DelaiMs       # upsAdvBatteryTemperature
        if ($null -ne $v) { $o.temperatureC = [int]$v }

        # on ne pose le bloc que si au moins une valeur est revenue
        if (@($o.Values | Where-Object { $null -ne $_ }).Count) { $r.onduleur = $o }
    }
    return $r
}

function Get-MetriquesSnmp {
    param(
        [Parameter(Mandatory)][string]$Hote,
        [string]$Communaute = 'public',   # (lot 170) plus de communauté du parc en dur : celle de config.json / de la page
        [int]$DelaiSec = 5,
        [int]$MaxPorts = 52
    )
    $ps = [powershell]::Create()
    # le jeu d'espaces d'exécution de Phare quand il existe (Phare.ps1, 02/11)
    if ($script:PiscinePhare) { $ps.RunspacePool = $script:PiscinePhare }
    $null = $ps.AddScript([string]$script:TravailSnmp, $true).AddArgument($Hote).AddArgument($Communaute).AddArgument([int]([math]::Max(1, $DelaiSec - 1) * 1000)).AddArgument($MaxPorts)
    $async = $ps.BeginInvoke()
    if (-not $async.AsyncWaitHandle.WaitOne([int]($DelaiSec * 1000))) {
        try { $null = $ps.BeginStop($null, $null) } catch {}
        return [ordered]@{ atteignable = $false; source = 'snmp'; erreur = "Delai depasse ($DelaiSec s)"; ports = @() }
    }
    try { $out = $ps.EndInvoke($async) } catch { try { $ps.Dispose() } catch {}; return [ordered]@{ atteignable = $false; source = 'snmp'; erreur = $_.Exception.Message; ports = @() } }
    try { $ps.Dispose() } catch {}
    if ($out -and $out.Count) { return $out[0] }
    return [ordered]@{ atteignable = $false; source = 'snmp'; erreur = 'Resultat vide'; ports = @() }
}

# LES RESSOURCES D'UNE MACHINE EN SNMP (lot 72, 16/11/2026) : mémoire, processeur, disques — pour un
# serveur Linux (snmpd), et tout agent qui parle la Host-Resources-MIB, là où Phare n'avait qu'un
# NSClient++ à interroger. Rend le même bloc que l'agent (ramPct, cpuPct, disques[]…), avec
# source = 'snmp' : alertes, jauges et historique n'y voient pas de différence.
#   - mémoire : hrStorage « Physical memory », moins les tampons et le cache (Linux : les lignes
#     « Memory buffers » et « Cached memory ») ; à défaut, UCD-SNMP (memTotalReal…) ;
#   - disques : hrStorage « disque fixe », sans les montages du système (/run, /dev, /sys, /snap,
#     les couches de conteneurs) ; Linux : le point de montage, nommé sans « / » (« / » devient
#     « racine ») pour que les alertes (« Espace disque faible : racine… ») gardent un nom sûr ;
#     Windows : la lettre ;
#   - processeur : la charge moyenne des cœurs (hrProcessorLoad), à défaut UCD ssCpuIdle.
# Ouvrier AUTONOME (runspace isolé). -Hote peut s'écrire « adresse:port » (essais).
$script:TravailRessourcesSnmp = {
    param($Hote, $Communaute, $DelaiMs)
    Set-StrictMode -Off
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "ressources snmp $Hote`n") } catch {} }; throw 'démonstration : aucune adresse hors de la boucle locale' }   # (verrou de la démonstration)

    function _len([int]$n) { if ($n -lt 0x80) { return , [byte[]]@([byte]$n) }; $b = [System.Collections.Generic.List[byte]]::new(); $v = $n; while ($v -gt 0) { $b.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }; $b.Insert(0, [byte](0x80 -bor $b.Count)); return , $b.ToArray() }
    function _tlv([byte]$tag, [byte[]]$c) { if ($null -eq $c) { $c = [byte[]]@() }; $l = _len $c.Length; $r = New-Object byte[] (1 + $l.Length + $c.Length); $r[0] = $tag; [Array]::Copy($l, 0, $r, 1, $l.Length); [Array]::Copy($c, 0, $r, 1 + $l.Length, $c.Length); return , $r }
    function _cat([object[]]$m) { $t = 0; foreach ($x in $m) { $t += $x.Length }; $r = New-Object byte[] $t; $p = 0; foreach ($x in $m) { [Array]::Copy([byte[]]$x, 0, $r, $p, $x.Length); $p += $x.Length }; return , $r }
    function _int([long]$v) { $b = [System.Collections.Generic.List[byte]]::new(); if ($v -eq 0) { $b.Add(0) } else { $x = $v; while ($x -ne 0 -and $x -ne -1) { $b.Insert(0, [byte]($x -band 0xFF)); $x = $x -shr 8 }; if ($v -gt 0 -and ($b[0] -band 0x80)) { $b.Insert(0, 0) } }; return , (_tlv 0x02 $b.ToArray()) }
    function _oid([string]$o) { $p = $o.TrimStart('.').Split('.') | ForEach-Object { [uint32]$_ }; $b = [System.Collections.Generic.List[byte]]::new(); $b.Add([byte](40 * $p[0] + $p[1])); for ($i = 2; $i -lt $p.Count; $i++) { $v = $p[$i]; $s = [System.Collections.Generic.List[byte]]::new(); $s.Add([byte]($v -band 0x7F)); $v = $v -shr 7; while ($v -gt 0) { $s.Insert(0, [byte](($v -band 0x7F) -bor 0x80)); $v = $v -shr 7 }; $b.AddRange($s) }; return , (_tlv 0x06 $b.ToArray()) }
    function _rd([byte[]]$b, [ref]$pos) { if ($pos.Value -ge $b.Length) { return $null }; $tag = $b[$pos.Value]; $pos.Value++; $len = [int]$b[$pos.Value]; $pos.Value++; if ($len -band 0x80) { $n = $len -band 0x7F; $len = 0; for ($i = 0; $i -lt $n; $i++) { $len = ($len -shl 8) -bor $b[$pos.Value]; $pos.Value++ } }; if ($pos.Value + $len -gt $b.Length) { return $null }; $val = New-Object byte[] $len; if ($len) { [Array]::Copy($b, $pos.Value, $val, 0, $len) }; $pos.Value += $len; return @{ tag = [int]$tag; val = $val } }
    function _doid([byte[]]$v) { if (-not $v -or -not $v.Length) { return '' }; $p = [System.Collections.Generic.List[string]]::new(); $p.Add([string][math]::Floor($v[0] / 40)); $p.Add([string]($v[0] % 40)); $acc = [uint64]0; for ($i = 1; $i -lt $v.Length; $i++) { $acc = ($acc -shl 7) -bor [uint64]($v[$i] -band 0x7F); if (-not ($v[$i] -band 0x80)) { $p.Add([string]$acc); $acc = [uint64]0 } }; return ($p -join '.') }
    # valeur numérique : INTEGER signé, Counter32 / Gauge32 / TimeTicks non signés
    function _val($e) {
        if (-not $e -or $null -eq $e.val -or $e.val.Length -eq 0 -or $e.val.Length -gt 8) { return $null }
        $n = [long]0
        foreach ($x in $e.val) { $n = ($n -shl 8) -bor [long]$x }
        if ($e.tag -eq 0x02) {
            if (($e.val[0] -band 0x80) -and $e.val.Length -lt 8) { $n = $n - ([long]1 -shl (8 * $e.val.Length)) }
            if ($n -gt 2147483647 -and $n -le 4294967295) { $n = $n - 4294967296 }
            return $n
        }
        if ($e.tag -in 0x41, 0x42, 0x43) { return $n }
        return $null
    }
    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    function _txt($e) {
        if (-not $e -or $e.tag -ne 0x04 -or -not $e.val -or $e.val.Length -eq 0) { return '' }
        $s = $null
        try { $s = $utf8Strict.GetString($e.val) } catch { $s = [Text.Encoding]::Latin1.GetString($e.val) }
        return $s.Trim([char]0).Trim()
    }

    $S = @{ udp = $null; comm = [string]$Communaute; version = 1; muet = 0; reqId = (Get-Random -Minimum 1000 -Maximum 1000000); delai = 1800 }
    # Une requête : GET (0xA0), GETNEXT (0xA1) ou GETBULK (0xA5). La réponse doit porter NOTRE numéro de requête
    # (une réponse tardive d'une requête expirée serait sinon prise pour celle-ci) ; trois silences de suite :
    # on cesse d'insister.
    function _req([string[]]$oids, [int]$pdu, [int]$rep = 0) {
        if ($S.muet -ge 3) { return $null }
        $S.reqId++
        $id = [long]$S.reqId
        $vbs = [System.Collections.Generic.List[object]]::new()
        foreach ($o in $oids) { $vbs.Add((_tlv 0x30 (_cat @((_oid $o), (_tlv 0x05 ([byte[]]@())))))) }
        $mid = if ($pdu -eq 0xA5) { _cat @((_int 0), (_int $rep)) } else { _cat @((_int 0), (_int 0)) }
        $p = _tlv ([byte]$pdu) (_cat @((_int $id), $mid, (_tlv 0x30 (_cat $vbs.ToArray()))))
        $pkt = _tlv 0x30 (_cat @((_int $S.version), (_tlv 0x04 ([Text.Encoding]::ASCII.GetBytes([string]$S.comm))), $p))
        try { $null = $S.udp.Send($pkt, $pkt.Length) } catch { $S.muet++; return $null }
        $limite = [datetime]::UtcNow.AddMilliseconds($S.delai)
        while ($true) {
            $reste = [int][math]::Ceiling(($limite - [datetime]::UtcNow).TotalMilliseconds)
            if ($reste -le 0) { $S.muet++; return $null }
            $S.udp.Client.ReceiveTimeout = $reste
            $resp = $null
            try { $ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0); $resp = $S.udp.Receive([ref]$ep) } catch { $S.muet++; return $null }
            $q = 0; $seq = _rd $resp ([ref]$q); if (-not $seq) { continue }
            $q = 0; $null = _rd $seq.val ([ref]$q); $null = _rd $seq.val ([ref]$q); $pr = _rd $seq.val ([ref]$q); if (-not $pr) { continue }
            $q = 0; $rid = _rd $pr.val ([ref]$q); $es = _rd $pr.val ([ref]$q); $null = _rd $pr.val ([ref]$q); $vl = _rd $pr.val ([ref]$q)
            if (-not $rid -or (_val $rid) -ne $id) { continue }
            $S.muet = 0
            if (-not $vl -or ($es -and (_val $es) -ne 0)) { return $null }
            $liste = [System.Collections.Generic.List[object]]::new()
            $q = 0
            while ($q -lt $vl.val.Length) {
                $un = _rd $vl.val ([ref]$q); if (-not $un) { break }
                $w = 0; $o = _rd $un.val ([ref]$w); $v = _rd $un.val ([ref]$w)
                if (-not $o -or -not $v) { continue }
                $liste.Add(@{ oid = (_doid $o.val); tag = $v.tag; val = $v.val })
            }
            return , $liste
        }
    }
    # Plusieurs valeurs simples, par lots (un datagramme n'est pas extensible) ; une par une si l'agent refuse un lot.
    # Rend oid -> liaison, sans les exceptions (noSuchObject, noSuchInstance).
    function _gets([string[]]$oids) {
        $h = @{}
        for ($i = 0; $i -lt $oids.Count; $i += 12) {
            $lot = @($oids[$i..([math]::Min($i + 11, $oids.Count - 1))])
            $l = _req $lot 0xA0
            if ($l) { foreach ($e in $l) { $h[$e.oid] = $e } }
            elseif ($S.muet -lt 3) { foreach ($o in $lot) { $u = _req @($o) 0xA0; if ($u -and $u.Count) { $h[$u[0].oid] = $u[0] } } }
        }
        foreach ($k in @($h.Keys)) { if ($h[$k].tag -in 0x80, 0x81, 0x82) { $h.Remove($k) } }
        return $h
    }
    # Une colonne de table : GETBULK par paquets de 25 en v2c (repli en GETNEXT), GETNEXT seul en v1.
    function _table([string]$base, [int]$max = 400) {
        $res = [System.Collections.Generic.List[object]]::new()
        $prefixe = $base + '.'
        $cur = $base; $bulk = ($S.version -eq 1)
        while ($res.Count -lt $max) {
            $l = if ($bulk) { _req @($cur) 0xA5 25 } else { _req @($cur) 0xA1 }
            if ($null -eq $l -and $bulk -and $res.Count -eq 0) { $bulk = $false; $l = _req @($cur) 0xA1 }
            if ($null -eq $l -or $l.Count -eq 0) { break }
            $fini = $false
            foreach ($e in $l) {
                if ($e.tag -in 0x80, 0x81, 0x82 -or -not $e.oid.StartsWith($prefixe) -or $e.oid -eq $cur) { $fini = $true; break }
                $e.index = $e.oid.Substring($prefixe.Length)
                $res.Add($e); $cur = $e.oid
            }
            if ($fini) { break }
        }
        return , $res
    }
    function _col([string]$base, [int]$max = 400) { $h = @{}; foreach ($e in (_table $base $max)) { $h[$e.index] = $e }; return $h }

    $r = [ordered]@{
        disponible = $false; source = 'snmp'; erreur = $null
        os = $null; version = $null; build = $null; uptimeSec = $null
        ramTotaleOctets = $null; ramUtiliseeOctets = $null; ramPct = $null
        cpuPct = $null; cpuNom = $null; nbCoeurs = $null
        fabricant = $null; modele = $null; disques = @(); sysName = $null
    }
    $port = 161; $cible = [string]$Hote
    if ($cible -match '^([^:]+):(\d+)$') { $cible = $Matches[1]; $port = [int]$Matches[2] }
    if (-not $S.comm) { $S.comm = 'public' }
    try {
        $S.udp = [System.Net.Sockets.UdpClient]::new()
        $S.udp.Connect($cible, $port)
        # 1. répond-il ? SNMPv2c d'abord, v1 ensuite (deux essais courts : l'ouvrier a peu de temps)
        $sys = $null
        foreach ($ver in 1, 0) {
            $S.version = $ver; $S.muet = 0; $S.delai = 1800
            $d = _req @('1.3.6.1.2.1.1.1.0') 0xA0
            if ($d -and $d.Count -and $d[0].tag -eq 0x04) { $sys = _txt $d[0]; break }
        }
        if ($null -eq $sys) { $r.erreur = 'Aucune reponse SNMP (communaute, ACL de l equipement, ou SNMP desactive)'; return $r }
        $S.muet = 0; $S.delai = [math]::Max(500, [math]::Min([int]$DelaiMs, 3000))
        $r.versionSnmp = $(if ($S.version -eq 1) { 'v2c' } else { 'v1' })   # (lot 200) la version qui a répondu
        $r.os = if ($sys -match '^Linux \S+ (\S+)') { 'Linux ' + $Matches[1] } elseif ($sys.Length -gt 90) { $sys.Substring(0, 90).TrimEnd() } else { $sys }

        # 2. le stockage (Host-Resources-MIB) : on repère les lignes, puis on ne lit que celles qui servent
        $types = _col '1.3.6.1.2.1.25.2.3.1.2'
        $descr = _col '1.3.6.1.2.1.25.2.3.1.3'
        $lignes = [System.Collections.Generic.List[object]]::new()
        foreach ($ix in $types.Keys) {
            $nomL = if ($descr.ContainsKey($ix)) { _txt $descr[$ix] } else { '' }
            $lignes.Add(@{ ix = [string]$ix; type = (_doid $types[$ix].val); nom = $nomL })
        }
        $lRam = @($lignes | Where-Object { $_.type -eq '1.3.6.1.2.1.25.2.1.2' } | Select-Object -First 1)
        $lTampons = @($lignes | Where-Object { $_.type -eq '1.3.6.1.2.1.25.2.1.1' -and $_.nom -match '^(Cached memory|Memory buffers)$' })
        $exclus = '^/(run|dev|sys|proc|snap)(/|$)|^/var/lib/(docker|containers|kubelet|lxcfs|snapd)|overlay|^/var/snap|/\.snapshots'
        $lVols = [System.Collections.Generic.List[object]]::new()
        foreach ($l in @($lignes | Where-Object { $_.type -eq '1.3.6.1.2.1.25.2.1.4' } | Sort-Object { $_.nom })) {
            $nomV = $null
            if ($l.nom -match '^([A-Za-z]):\\') { $nomV = $Matches[1].ToUpperInvariant() + ':' }
            elseif ($l.nom -eq '/') { $nomV = 'racine' }
            elseif ($l.nom -match '^/' -and $l.nom -notmatch '\s' -and $l.nom -notmatch $exclus) { $nomV = $l.nom.TrimStart('/') }
            if ($nomV -and $lVols.Count -lt 12) { $lVols.Add(@{ ix = $l.ix; nom = $nomV }) }
        }
        $oids = [System.Collections.Generic.List[string]]::new()
        foreach ($l in (@($lRam) + @($lTampons) + @($lVols))) { if ($l -and $l.ix) { foreach ($c in 4, 5, 6) { $oids.Add("1.3.6.1.2.1.25.2.3.1.$c.$($l.ix)") } } }
        $g = if ($oids.Count) { _gets $oids.ToArray() } else { @{} }
        function _octets([string]$ix, [int]$col) {
            $u = _val $g["1.3.6.1.2.1.25.2.3.1.4.$ix"]; $n = _val $g["1.3.6.1.2.1.25.2.3.1.$col.$ix"]
            if ($null -eq $u -or $null -eq $n -or $u -le 0) { return $null }
            return [double]$n * [double]$u
        }
        $dq = [System.Collections.Generic.List[object]]::new()
        foreach ($l in $lVols) {
            $tot = _octets $l.ix 5; $uti = _octets $l.ix 6
            if ($null -eq $tot -or $null -eq $uti -or -not ($tot -gt 0)) { continue }
            $libre = [math]::Max([double]0, [double]($tot - $uti))
            $dq.Add([ordered]@{ lettre = [string]$l.nom; totalOctets = $tot; libreOctets = $libre
                    tailleGo = [math]::Round($tot / 1GB, 1); libreGo = [math]::Round($libre / 1GB, 1); pctLibre = [int][math]::Round($libre / $tot * 100) })
        }
        $r.disques = @($dq)

        # 3. la mémoire : la mémoire physique moins les tampons et le cache, sinon UCD-SNMP
        $totR = $null; $utiR = $null
        if ($lRam.Count -and $lRam[0]) {
            $totR = _octets $lRam[0].ix 5; $utiR = _octets $lRam[0].ix 6
            if ($null -ne $totR -and $null -ne $utiR) { foreach ($l in $lTampons) { $x = _octets $l.ix 6; if ($null -ne $x) { $utiR -= $x } } }
        }
        if ($null -eq $totR -or $null -eq $utiR) {
            $u = _gets @('1.3.6.1.4.1.2021.4.5.0', '1.3.6.1.4.1.2021.4.6.0', '1.3.6.1.4.1.2021.4.14.0', '1.3.6.1.4.1.2021.4.15.0')   # Ko
            $tt = _val $u['1.3.6.1.4.1.2021.4.5.0']; $av = _val $u['1.3.6.1.4.1.2021.4.6.0']
            if ($null -ne $tt -and $null -ne $av -and $tt -gt 0) {
                $bu = _val $u['1.3.6.1.4.1.2021.4.14.0']; $ca = _val $u['1.3.6.1.4.1.2021.4.15.0']
                $totR = [double]$tt * 1024; $utiR = [double]$tt * 1024 - [double]$av * 1024 - $(if ($null -ne $bu) { [double]$bu * 1024 } else { 0 }) - $(if ($null -ne $ca) { [double]$ca * 1024 } else { 0 })
            }
        }
        if ($null -ne $totR -and $null -ne $utiR -and $totR -gt 0) {
            $utiR = [math]::Min([double]$totR, [math]::Max([double]0, [double]$utiR))
            $r.ramTotaleOctets = $totR; $r.ramUtiliseeOctets = $utiR; $r.ramPct = [int][math]::Round($utiR / $totR * 100)
        }

        # 4. le processeur : la charge moyenne des cœurs, sinon la part d'inactivité d'UCD-SNMP
        $cpus = _col '1.3.6.1.2.1.25.3.3.1.2' 128
        $charges = @($cpus.Values | ForEach-Object { _val $_ } | Where-Object { $null -ne $_ })
        if ($charges.Count) {
            $r.cpuPct = [int][math]::Round(($charges | Measure-Object -Average).Average); $r.nbCoeurs = $charges.Count
        }
        else {
            $id = _gets @('1.3.6.1.4.1.2021.11.11.0'); $inactif = _val $id['1.3.6.1.4.1.2021.11.11.0']
            if ($null -ne $inactif -and $inactif -ge 0 -and $inactif -le 100) { $r.cpuPct = [int](100 - $inactif) }
        }

        # 5. le nom et la durée de fonctionnement du SYSTÈME (hrSystemUptime ; sysUpTime est celui de l'agent)
        $h = _gets @('1.3.6.1.2.1.25.1.1.0', '1.3.6.1.2.1.1.3.0', '1.3.6.1.2.1.1.5.0')
        $up = _val $h['1.3.6.1.2.1.25.1.1.0']; if ($null -eq $up) { $up = _val $h['1.3.6.1.2.1.1.3.0'] }
        if ($null -ne $up) { $r.uptimeSec = [long]([double]$up / 100) }
        if ($h.ContainsKey('1.3.6.1.2.1.1.5.0')) { $r.sysName = _txt $h['1.3.6.1.2.1.1.5.0'] }

        # 6. (ADRIA, 23/12, « pour le SRV-GPU, les graphiques de la charge de la carte graphique ») les cartes NVIDIA d'un Linux :
        #    outils/gpu/installer-gpu.sh y pose un service qui tient la moyenne et la pointe des 5 dernières minutes, publiées par
        #    snmpd (nsExtendOutputFull."phare-gpu"), une ligne par carte. Une mesure de plus de 5 min (service arrêté) est ignorée.
        if ([string]$r.os -match '^Linux') {
            $oGpu = '1.3.6.1.4.1.8072.1.3.2.3.1.2.9.112.104.97.114.101.45.103.112.117'
            $lG = [System.Collections.Generic.List[object]]::new(); $epG = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            $nG = { param($x) if ([string]$x -match '^\d{1,7}$') { [int][string]$x } else { $null } }
            foreach ($liG in ((_txt (_gets @($oGpu))[$oGpu]) -split "`n")) {
                $cG = $liG.Trim() -split ';'
                # le processeur (compteur d'énergie RAPL) : « c1;heure;watts;pointe;mesures »
                if ($cG[0] -eq 'c1' -and $cG.Count -ge 5 -and $cG[1] -match '^\d{9,11}$' -and [math]::Abs($epG - [long]$cG[1]) -le 300) { $r.cpuWatts = & $nG $cG[2]; $r.cpuWattsMax = & $nG $cG[3]; continue }
                if ($cG.Count -lt 12 -or $cG[0] -ne 'v1' -or $cG[1] -notmatch '^\d{9,11}$' -or [math]::Abs($epG - [long]$cG[1]) -gt 300 -or $lG.Count -ge 8) { continue }
                $mu = & $nG $cG[6]; $mt = & $nG $cG[7]
                $lG.Add([ordered]@{ index = (& $nG $cG[2]); nom = [string]$cG[3]; chargePct = (& $nG $cG[4]); chargeMaxPct = (& $nG $cG[5]); memUtiliseeMo = $mu; memTotaleMo = $mt
                        memPct = $(if ($null -ne $mu -and $mt -gt 0) { [int][math]::Round($mu / $mt * 100) } else { $null }); tempC = (& $nG $cG[8]); watts = (& $nG $cG[9]); wattsMax = (& $nG $cG[10]) })
            }
            if ($lG.Count) { $r.gpus = @($lG.ToArray()) }
        }

        if ($null -ne $r.ramPct -or $null -ne $r.cpuPct -or $dq.Count) { $r.disponible = $true }
        else { $r.erreur = 'SNMP repond, mais sans donnees de ressources (Host Resources MIB masquee ou absente : verifier la vue de la communaute)' }
    }
    catch { $r.erreur = $_.Exception.Message }
    finally { try { if ($S.udp) { $S.udp.Close() } } catch {} }
    return $r
}

# La même lecture, sans runspace du collecteur (essais, lecture ponctuelle).
function Get-RessourcesSnmp {
    param([Parameter(Mandatory)][string]$Hote, [string]$Communaute = 'public', [int]$DelaiMs = 3000)
    $ps = [powershell]::Create()
    $pool = Get-Variable -Scope Script -Name PiscinePhare -ValueOnly -ErrorAction SilentlyContinue
    if ($pool) { $ps.RunspacePool = $pool }
    $null = $ps.AddScript([string]$script:TravailRessourcesSnmp, $true).AddArgument($Hote).AddArgument($Communaute).AddArgument($DelaiMs)
    $async = $ps.BeginInvoke()
    if (-not $async.AsyncWaitHandle.WaitOne($DelaiMs * 8 + 5000)) {
        try { $null = $ps.BeginStop($null, $null) } catch {}
        return [ordered]@{ disponible = $false; source = 'snmp'; erreur = 'Delai depasse'; disques = @() }
    }
    try { $out = $ps.EndInvoke($async) } catch { try { $ps.Dispose() } catch {}; return [ordered]@{ disponible = $false; source = 'snmp'; erreur = $_.Exception.Message; disques = @() } }
    try { $ps.Dispose() } catch {}
    if ($out -and $out.Count) { return $out[0] }
    return [ordered]@{ disponible = $false; source = 'snmp'; erreur = 'Resultat vide'; disques = @() }
}