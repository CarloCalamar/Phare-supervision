# Traps.ps1 — réception des traps SNMP (UDP 162).
#
# Jusqu'ici Phare INTERROGEAIT : un onduleur passé sur batterie n'était vu
# qu'à sa lecture suivante, jusqu'à cinq minutes plus tard — sur une
# autonomie qui peut n'en compter que dix. Un trap, c'est l'équipement qui
# prévient lui-même, à l'instant. Phare le journalise, et relit aussitôt
# l'équipement pour que l'alerte reflète la mesure, pas seulement le message.
#
# Il faut que l'équipement soit réglé pour envoyer ses traps vers l'adresse
# du serveur Phare (carte NMC APC : Configuration > Notification > Trap
# Receivers ; switchs HP : snmp-server host <ip> community <communauté>).

# OID normalisés (SNMPv2) -> libellé et nature
$script:TRAPS_CONNUS = @{
    '1.3.6.1.6.3.1.1.5.1'     = @{ libelle = 'Redémarrage (démarrage à froid)'; nature = 'info' }
    '1.3.6.1.6.3.1.1.5.2'     = @{ libelle = 'Redémarrage'; nature = 'info' }
    '1.3.6.1.6.3.1.1.5.3'     = @{ libelle = 'Lien tombé'; nature = 'lien-bas' }
    '1.3.6.1.6.3.1.1.5.4'     = @{ libelle = 'Lien rétabli'; nature = 'lien-haut' }
    '1.3.6.1.6.3.1.1.5.5'     = @{ libelle = 'Échec d''authentification SNMP'; nature = 'info' }
    # onduleurs, MIB normalisée (RFC 1628)
    '1.3.6.1.2.1.33.2.1'      = @{ libelle = 'Onduleur sur batterie'; nature = 'batterie' }
    '1.3.6.1.2.1.33.2.2'      = @{ libelle = 'Test de batterie terminé'; nature = 'info' }
    '1.3.6.1.2.1.33.2.3'      = @{ libelle = 'Alarme onduleur'; nature = 'onduleur' }
    '1.3.6.1.2.1.33.2.4'      = @{ libelle = 'Alarme onduleur levée'; nature = 'onduleur' }
    # onduleurs APC (PowerNet, traps v1 « enterprise-specific »)
    '1.3.6.1.4.1.318.0.2'     = @{ libelle = 'Onduleur en surcharge'; nature = 'onduleur' }
    '1.3.6.1.4.1.318.0.5'     = @{ libelle = 'Onduleur sur batterie (coupure secteur)'; nature = 'batterie' }
    '1.3.6.1.4.1.318.0.7'     = @{ libelle = 'Batterie de l''onduleur faible'; nature = 'batterie' }
    '1.3.6.1.4.1.318.0.9'     = @{ libelle = 'Retour sur secteur'; nature = 'secteur' }
    '1.3.6.1.4.1.318.0.11'    = @{ libelle = 'Batterie revenue à un niveau normal'; nature = 'secteur' }
}

# Analyse un datagramme de trap (v1 ou v2c). Rend @{ version; communaute; oid;
# libelle; nature; agent; ifIndex } ou $null si ce n'en est pas un.
function Read-TrapSnmp {
    param([byte[]]$Paquet)
    Set-StrictMode -Off
    function _rd([byte[]]$b, [ref]$pos) { if ($pos.Value -ge $b.Length) { return $null }; $tag = $b[$pos.Value]; $pos.Value++; $len = [int]$b[$pos.Value]; $pos.Value++; if ($len -band 0x80) { $n = $len -band 0x7F; $len = 0; for ($i = 0; $i -lt $n; $i++) { $len = ($len -shl 8) -bor $b[$pos.Value]; $pos.Value++ } }; if ($pos.Value + $len -gt $b.Length) { return $null }; $val = New-Object byte[] $len; if ($len) { [Array]::Copy($b, $pos.Value, $val, 0, $len) }; $pos.Value += $len; return @{ tag = [int]$tag; val = $val } }
    function _doid([byte[]]$v) { if (-not $v -or -not $v.Length) { return '' }; $p = [System.Collections.Generic.List[string]]::new(); $p.Add([string][math]::Floor($v[0] / 40)); $p.Add([string]($v[0] % 40)); $acc = [uint64]0; for ($i = 1; $i -lt $v.Length; $i++) { $acc = ($acc -shl 7) -bor [uint64]($v[$i] -band 0x7F); if (-not ($v[$i] -band 0x80)) { $p.Add([string]$acc); $acc = [uint64]0 } }; return ($p -join '.') }
    function _n([byte[]]$v) { $n = [uint64]0; foreach ($x in $v) { $n = ($n -shl 8) -bor [uint64]$x }; return $n }
    try {
        $p = 0; $msg = _rd $Paquet ([ref]$p)
        if (-not $msg -or $msg.tag -ne 0x30) { return $null }
        $q = 0
        $ver = _rd $msg.val ([ref]$q); $com = _rd $msg.val ([ref]$q); $pdu = _rd $msg.val ([ref]$q)
        if (-not $pdu) { return $null }
        $r = [ordered]@{ version = [int](_n $ver.val) + 1; communaute = [Text.Encoding]::ASCII.GetString($com.val); oid = ''; agent = ''; ifIndex = $null; libelle = ''; nature = 'info' }
        $w = 0
        $liaisons = $null
        if ($pdu.tag -eq 0xA4) {
            # SNMPv1 : entreprise, adresse de l'agent, générique, spécifique
            $ent = _rd $pdu.val ([ref]$w); $adr = _rd $pdu.val ([ref]$w); $gen = _rd $pdu.val ([ref]$w); $spe = _rd $pdu.val ([ref]$w); $null = _rd $pdu.val ([ref]$w)
            $liaisons = _rd $pdu.val ([ref]$w)
            if ($adr.val.Length -eq 4) { $r.agent = ($adr.val | ForEach-Object { [string]$_ }) -join '.' }
            $g = [int](_n $gen.val)
            $r.oid = if ($g -eq 6) { (_doid $ent.val) + '.0.' + [string](_n $spe.val) } else { '1.3.6.1.6.3.1.1.5.' + ($g + 1) }
        }
        elseif ($pdu.tag -eq 0xA7 -or $pdu.tag -eq 0xA6) {
            # SNMPv2c : la 2e liaison porte snmpTrapOID.0
            $null = _rd $pdu.val ([ref]$w); $null = _rd $pdu.val ([ref]$w); $null = _rd $pdu.val ([ref]$w)
            $liaisons = _rd $pdu.val ([ref]$w)
        }
        else { return $null }
        if ($liaisons) {
            $u = 0
            while ($u -lt $liaisons.val.Length) {
                $vb = _rd $liaisons.val ([ref]$u); if (-not $vb) { break }
                $z = 0; $o = _rd $vb.val ([ref]$z); $v = _rd $vb.val ([ref]$z)
                $oid = _doid $o.val
                if ($oid -eq '1.3.6.1.6.3.1.1.4.1.0' -and $v.tag -eq 0x06) { $r.oid = _doid $v.val }
                elseif ($oid -like '1.3.6.1.2.1.2.2.1.1.*' -and $v.tag -eq 0x02) { $r.ifIndex = [int](_n $v.val) }
            }
        }
        if ($script:TRAPS_CONNUS.ContainsKey($r.oid)) { $r.libelle = $script:TRAPS_CONNUS[$r.oid].libelle; $r.nature = $script:TRAPS_CONNUS[$r.oid].nature }
        else { $r.libelle = "Trap $($r.oid)" }
        return $r
    }
    catch { return $null }
}
