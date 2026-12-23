# FortiWifi.ps1 — (ADRIA, modification locale) les bornes FortiAP vues par le contrôleur Wi-Fi du FortiGate.
#
# Phare ne connaît le Wi-Fi que par un contrôleur UniFi. À l'ADRIA, les bornes sont des FortiAP pilotées par le
# FortiGate : ce module lit, en SNMP v2c et EN LECTURE SEULE, deux tables de sa FORTINET-FORTIGATE-MIB :
#   fgWcWtpConfigTable  (…101.14.4.3) : le nom donné à chaque borne dans le FortiGate (son emplacement) ;
#   fgWcWtpSessionTable (…101.14.4.4) : adresse, modèle, micrologiciel, clients, temps de fonctionnement,
#                                       processeur, mémoire, état de la session (2 = en ligne).
# Rien n'est lu des appareils connectés (ni adresse, ni nom). Le résultat : adresse IP de la borne ->
# @{ nom; serie; modele; version; mac; clients; qualite; signalMoy; nbSignal; uptimeSec; cpu; mem; connecte; controleur; lu }.
# La QUALITÉ d'une borne : la moyenne, sur ses clients, d'une note tirée de leur signal (fgWcStaSignal, …101.14.5.1.12 :
# 100 à -60 dBm et au-dessus, 0 à -85 dBm et en dessous). Seuls la borne de chaque client et son signal sont lus.
# Lancé toutes les cinq minutes par un ouvrier de fond (Phare.ps1, « bornes FortiAP »), sans dépendance.
$script:TravailFortiWifi = {
    param($Cibles)
    Set-StrictMode -Off
    $ErrorActionPreference = 'Stop'
    function _lg([int]$n) {
        if ($n -lt 0x80) { return , ([byte[]]@([byte]$n)) }
        $b = [System.Collections.Generic.List[byte]]::new(); $v = $n
        while ($v -gt 0) { $b.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }
        $b.Insert(0, [byte](0x80 -bor $b.Count)); return , ($b.ToArray())
    }
    function _tlv([byte]$t, [byte[]]$c) {
        if ($null -eq $c) { $c = [byte[]]@() }
        $l = _lg $c.Length
        $r = New-Object byte[] (1 + $l.Length + $c.Length)
        $r[0] = $t; [Array]::Copy($l, 0, $r, 1, $l.Length); [Array]::Copy($c, 0, $r, 1 + $l.Length, $c.Length)
        return , $r
    }
    function _cat([object[]]$parts) {
        $ms = [System.IO.MemoryStream]::new(); foreach ($x in $parts) { $ms.Write([byte[]]$x, 0, $x.Length) }; return , ($ms.ToArray())
    }
    function _oid([string]$o) {
        $p = @($o.Split('.') | ForEach-Object { [uint64]$_ })
        $b = [System.Collections.Generic.List[byte]]::new(); $b.Add([byte](40 * $p[0] + $p[1]))
        for ($i = 2; $i -lt $p.Count; $i++) {
            $v = $p[$i]; $t = [System.Collections.Generic.List[byte]]::new(); $t.Add([byte]($v -band 0x7F)); $v = $v -shr 7
            while ($v -gt 0) { $t.Insert(0, [byte](0x80 -bor ($v -band 0x7F))); $v = $v -shr 7 }
            $b.AddRange($t)
        }
        return , (_tlv 0x06 $b.ToArray())
    }
    function _rd([byte[]]$b, [int]$i) {
        $t = $b[$i]; $l = [int]$b[$i + 1]; $i += 2
        if ($l -band 0x80) { $n = $l -band 0x7F; $l = 0; for ($k = 0; $k -lt $n; $k++) { $l = ($l -shl 8) -bor $b[$i + $k] }; $i += $n }
        $v = New-Object byte[] $l; [Array]::Copy($b, $i, $v, 0, $l)
        return @{ t = $t; v = $v; fin = $i + $l }
    }
    function _doid([byte[]]$v) {
        $o = [System.Collections.Generic.List[string]]::new(); $o.Add([string][math]::Floor($v[0] / 40)); $o.Add([string]($v[0] % 40))
        $x = [uint64]0
        for ($i = 1; $i -lt $v.Length; $i++) { $x = ($x -shl 7) -bor ($v[$i] -band 0x7F); if (-not ($v[$i] -band 0x80)) { $o.Add([string]$x); $x = [uint64]0 } }
        return ($o -join '.')
    }
    function _suivant($udp, [string]$ip, [string]$comm, [string]$oid, [int]$id) {
        $vb = _tlv 0x30 (_tlv 0x30 (_cat @((_oid $oid), [byte[]]@(0x05, 0x00))))
        $pdu = _tlv 0xA1 (_cat @((_tlv 0x02 ([byte[]]@([byte]($id -band 0x7F)))), (_tlv 0x02 ([byte[]]@(0))), (_tlv 0x02 ([byte[]]@(0))), $vb))
        $msg = _tlv 0x30 (_cat @((_tlv 0x02 ([byte[]]@(1))), (_tlv 0x04 ([Text.Encoding]::ASCII.GetBytes($comm))), $pdu))
        [void]$udp.Send($msg, $msg.Length, $ip, 161)
        $ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
        $r = $udp.Receive([ref]$ep)
        $m = _rd $r 0; $b = $m.v
        $x = _rd $b 0; $x = _rd $b $x.fin; $p = _rd $b $x.fin
        $pb = $p.v; $x = _rd $pb 0; $x = _rd $pb $x.fin; $x = _rd $pb $x.fin; $vbs = _rd $pb $x.fin
        $vb1 = _rd $vbs.v 0; $o = _rd $vb1.v 0; $val = _rd $vb1.v $o.fin
        if ($val.t -eq 0x80 -or $val.t -eq 0x81 -or $val.t -eq 0x82) { return $null }
        return @{ oid = (_doid $o.v); t = $val.t; v = $val.v }
    }
    function _col($udp, [string]$ip, [string]$comm, [string]$base) {
        $h = @{}; $o = $base
        for ($i = 0; $i -lt 300; $i++) {
            $r = _suivant $udp $ip $comm $o ($i + 1)
            if (-not $r -or -not $r.oid.StartsWith($base + '.')) { break }
            $h[$r.oid.Substring($base.Length + 1)] = $r; $o = $r.oid
        }
        return $h
    }
    $txt = { param($e) if ($e) { [Text.Encoding]::UTF8.GetString($e.v).Trim() } else { '' } }
    $num = { param($e) if ($e -and $e.v.Length) { $n = [uint64]0; foreach ($c in $e.v) { $n = ($n -shl 8) -bor $c }; [double]$n } else { $null } }
    $res = @{}
    foreach ($c in @($Cibles)) {
        $udp = [System.Net.Sockets.UdpClient]::new(); $udp.Client.ReceiveTimeout = 2000
        try {
            $B = '1.3.6.1.4.1.12356.101.14.4'
            $noms = _col $udp $c.ip $c.comm "$B.3.1.3"
            if (-not $noms.Count) { continue }
            $ips = _col $udp $c.ip $c.comm "$B.4.1.3"
            $etat = _col $udp $c.ip $c.comm "$B.4.1.7"
            $upt = _col $udp $c.ip $c.comm "$B.4.1.8"
            $mod = _col $udp $c.ip $c.comm "$B.4.1.12"
            $ver = _col $udp $c.ip $c.comm "$B.4.1.14"
            $cli = _col $udp $c.ip $c.comm "$B.4.1.17"
            $cpu = _col $udp $c.ip $c.comm "$B.4.1.20"
            $mem = _col $udp $c.ip $c.comm "$B.4.1.21"
            $macs = _col $udp $c.ip $c.comm "$B.4.1.6"
            $S = '1.3.6.1.4.1.12356.101.14.5.1'
            $staAp = _col $udp $c.ip $c.comm "$S.3"; $staSig = _col $udp $c.ip $c.comm "$S.12"
            $sig = @{}
            foreach ($kS in @($staSig.Keys)) {
                if (-not $staAp.ContainsKey($kS)) { continue }
                $vS = $staSig[$kS].v; $nS = [int64]0; foreach ($o in $vS) { $nS = ($nS -shl 8) -bor $o }
                if ($vS.Length -gt 0 -and ($vS[0] -band 0x80)) { $nS -= [int64][math]::Pow(2, 8 * $vS.Length) }
                if ($nS -ge 0 -or $nS -lt -110) { continue }
                $sAp = & $txt $staAp[$kS]; if (-not $sig.ContainsKey($sAp)) { $sig[$sAp] = [System.Collections.Generic.List[double]]::new() }
                $sig[$sAp].Add([double]$nS)
            }
            $lu = (Get-Date).ToString('o')
            foreach ($k in @($ips.Keys)) {
                $vIp = $ips[$k].v; if ($vIp.Length -ne 4) { continue }
                $ipB = (@($vIp) | ForEach-Object { [string]$_ }) -join '.'
                $p = $k.Split('.'); $serie = if ($p.Count -gt 2) { -join ($p[2..($p.Count - 1)] | ForEach-Object { [char][int]$_ }) } else { $k }
                $u = & $num $upt[$k]
                $macB = if ($macs.ContainsKey($k) -and $macs[$k].v.Length -eq 6) { (@($macs[$k].v) | ForEach-Object { '{0:x2}' -f $_ }) -join ':' } else { '' }
                $lsS = if ($sig.ContainsKey($serie)) { $sig[$serie] } else { $null }
                $qual = $null; $moy = $null
                if ($lsS -and $lsS.Count) {
                    $moy = [int][math]::Round(($lsS | Measure-Object -Average).Average)
                    $qual = [int][math]::Round((@($lsS | ForEach-Object { [math]::Max(0, [math]::Min(100, ($_ + 85) * 4)) }) | Measure-Object -Average).Average)
                }
                $res[$ipB] = [ordered]@{
                    nom = (& $txt $noms[$k]); serie = $serie; modele = (& $txt $mod[$k]); version = (& $txt $ver[$k]); mac = $macB
                    qualite = $qual; signalMoy = $moy; nbSignal = $(if ($lsS) { $lsS.Count } else { 0 })
                    clients = $(if ($cli.ContainsKey($k)) { [int](& $num $cli[$k]) } else { $null })
                    uptimeSec = $(if ($null -ne $u) { [long][math]::Floor($u / 100) } else { $null })
                    cpu = $(if ($cpu.ContainsKey($k)) { [int](& $num $cpu[$k]) } else { $null })
                    mem = $(if ($mem.ContainsKey($k)) { [int](& $num $mem[$k]) } else { $null })
                    connecte = [bool]($etat.ContainsKey($k) -and (& $num $etat[$k]) -eq 2)
                    controleur = [string]$c.ip; lu = $lu
                }
            }
        } catch { } finally { $udp.Dispose() }
    }
    return , $res
}
