# Topologie.ps1 — ce que les switchs savent et que Phare ignorait : quelle
# machine est branchée sur quel port, quel port chauffe, lequel accumule les
# erreurs, ce qui se cache derrière une prise, et l'état du budget PoE.
#
# Vérifié sur le parc le 2026-10-06 (HP 2530, 1820, 2920) :
#   - compteurs 64 bits de trafic sur toutes les interfaces (ifHCInOctets) ;
#   - descriptions de ports saisies par l'équipe (ifAlias : « DATA ROUTEUR »,
#     « Borne wifi ap0801 », « Rocade switch ») ;
#   - voisins LLDP (switchs, bornes, téléphones Mitel) ;
#   - table des adresses MAC (Q-BRIDGE, à défaut BRIDGE-MIB) ;
#   - SW0802 port 6 : 791 900 erreurs d'entrée quand les autres en ont < 15 ;
#   - le 1820 rend son budget PoE en MILLIWATTS (65000 pour 65 W), contre la
#     RFC 3621 qui dit watts : on le reconnaît à l'ordre de grandeur.
# Et la preuve de bout en bout sur le site 2 : la MAC d'un PC, donnée par
# NetBIOS, retrouvée dans la table de SW0201 -> « PO0210 : SW0201 port 4 ».
#
# Inventaire matériel, vérifié le 2026-10-29 :
#   - ENTITY-MIB répond sur les 1920 (Comware) et les 2530 : le châssis
#     (classe 3) porte série, référence et version logicielle ; les 2530 y
#     déclarent aussi leurs alimentations (classe 6) et ventilateurs (7) ;
#   - les OfficeConnect 1820 n'ont pas d'ENTITY-MIB, mais la branche HP
#     « httpManageable » (1.3.6.1.4.1.11.2.36.1.1.2) donne logiciel, ROM et
#     numéro de série ; leur référence (J9982A) n'est que dans sysDescr ;
#   - les 2530 publient l'état de leurs alimentations et ventilateurs
#     (hpicfSensorTable), qu'ENTITY-MIB compte sans dire s'ils fonctionnent ;
#   - SW0801 (2530, site 8) sert la première requête après un repos en
#     3,6 s (90 s de repos), 4,1 s (150 s), 6,7 s (240 s), puis en 40 ms. Le
#     « rien » d'ENTITY-MIB relevé ce matin-là n'était que cette sieste : la
#     MIB y répond. Sans patience, toute la lecture du switch échouait.
# Les voisins LLDP portent désormais leur adresse de gestion : c'est elle qui
# révèle les équipements que les switchs voient et que le relevé ignore.

# Ouvrier AUTONOME (runspace isolé, aucune fonction extérieure).
$script:TravailTopologie = {
    param($Hote, $Communaute, $DelaiMs)
    Set-StrictMode -Off
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "topologie $Hote`n") } catch {} }; throw 'démonstration : aucune adresse hors de la boucle locale' }   # (verrou de la démonstration)
    function _len([int]$n) { if ($n -lt 0x80) { return , [byte[]]@([byte]$n) }; $b = [System.Collections.Generic.List[byte]]::new(); $v = $n; while ($v -gt 0) { $b.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }; $b.Insert(0, [byte](0x80 -bor $b.Count)); return , $b.ToArray() }
    function _tlv([byte]$tag, [byte[]]$c) { if ($null -eq $c) { $c = [byte[]]@() }; $l = _len $c.Length; $r = New-Object byte[] (1 + $l.Length + $c.Length); $r[0] = $tag; [Array]::Copy($l, 0, $r, 1, $l.Length); [Array]::Copy($c, 0, $r, 1 + $l.Length, $c.Length); return , $r }
    function _cat([object[]]$m) { $t = 0; foreach ($x in $m) { $t += $x.Length }; $r = New-Object byte[] $t; $p = 0; foreach ($x in $m) { [Array]::Copy([byte[]]$x, 0, $r, $p, $x.Length); $p += $x.Length }; return , $r }
    function _int([long]$v) { $b = [System.Collections.Generic.List[byte]]::new(); if ($v -eq 0) { $b.Add(0) } else { $x = $v; while ($x -ne 0 -and $x -ne -1) { $b.Insert(0, [byte]($x -band 0xFF)); $x = $x -shr 8 }; if ($v -gt 0 -and ($b[0] -band 0x80)) { $b.Insert(0, 0) } }; return , (_tlv 0x02 $b.ToArray()) }
    function _oid([string]$o) { $p = $o.TrimStart('.').Split('.') | ForEach-Object { [uint32]$_ }; $b = [System.Collections.Generic.List[byte]]::new(); $b.Add([byte](40 * $p[0] + $p[1])); for ($i = 2; $i -lt $p.Count; $i++) { $v = $p[$i]; $s = [System.Collections.Generic.List[byte]]::new(); $s.Add([byte]($v -band 0x7F)); $v = $v -shr 7; while ($v -gt 0) { $s.Insert(0, [byte](($v -band 0x7F) -bor 0x80)); $v = $v -shr 7 }; $b.AddRange($s) }; return , (_tlv 0x06 $b.ToArray()) }
    function _rd([byte[]]$b, [ref]$pos) { if ($pos.Value -ge $b.Length) { return $null }; $tag = $b[$pos.Value]; $pos.Value++; $len = [int]$b[$pos.Value]; $pos.Value++; if ($len -band 0x80) { $n = $len -band 0x7F; $len = 0; for ($i = 0; $i -lt $n; $i++) { $len = ($len -shl 8) -bor $b[$pos.Value]; $pos.Value++ } }; if ($pos.Value + $len -gt $b.Length) { return $null }; $val = New-Object byte[] $len; if ($len) { [Array]::Copy($b, $pos.Value, $val, 0, $len) }; $pos.Value += $len; return @{ tag = [int]$tag; val = $val } }
    function _doid([byte[]]$v) { if (-not $v -or -not $v.Length) { return '' }; $p = [System.Collections.Generic.List[string]]::new(); $p.Add([string][math]::Floor($v[0] / 40)); $p.Add([string]($v[0] % 40)); $acc = [uint64]0; for ($i = 1; $i -lt $v.Length; $i++) { $acc = ($acc -shl 7) -bor [uint64]($v[$i] -band 0x7F); if (-not ($v[$i] -band 0x80)) { $p.Add([string]$acc); $acc = [uint64]0 } }; return ($p -join '.') }
    function _num($r) { $n = [uint64]0; foreach ($x in $r.val) { $n = ($n -shl 8) -bor [uint64]$x }; return $n }
    function _txt($r) { return ([Text.Encoding]::UTF8.GetString($r.val)).Trim([char]0).Trim() }

    $script:udp = [System.Net.Sockets.UdpClient]::new()
    $script:udp.Client.ReceiveTimeout = $DelaiMs
    $script:udp.Connect($Hote, 161)
    $script:reqId = Get-Random -Minimum 1000 -Maximum 1000000

    # Une requête : GET (0xA0), GETNEXT (0xA1) ou GETBULK (0xA5), sur une ou
    # plusieurs variables à la fois (un seul aller-retour pour tout un groupe).
    # Rend la liste des liaisons variable/valeur de la réponse, ou $null.
    #
    # Un datagramme perdu ou tardif ne doit pas coûter toute la lecture : la
    # MÊME requête (même numéro) est renvoyée, et une réponse tardive au
    # premier envoi est acceptée pendant qu'on attend le second. Les réponses
    # d'un autre numéro sont écartées : périmées, elles étaient prises pour la
    # réponse à la requête suivante et décalaient toute la suite d'un cran.
    function _req([string[]]$oids, [byte]$pdu, [int]$rep = 0, [int]$essais = 2) {
        $script:reqId++
        # (une liste, pas « $x = foreach » : un seul OID donnerait un byte[]
        # nu, que _cat parcourrait octet par octet)
        $vbs = [System.Collections.Generic.List[object]]::new()
        foreach ($o in $oids) { $vbs.Add((_tlv 0x30 (_cat @((_oid $o), (_tlv 0x05 ([byte[]]@())))))) }
        $vb = _tlv 0x30 (_cat $vbs.ToArray())
        $mid = if ($pdu -eq 0xA5) { _cat @((_int 0), (_int $rep)) } else { _cat @((_int 0), (_int 0)) }
        $p = _tlv $pdu (_cat @((_int $script:reqId), $mid, $vb))
        $pkt = _tlv 0x30 (_cat @((_int 1), (_tlv 0x04 ([Text.Encoding]::ASCII.GetBytes($Communaute))), $p))
        $ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
        for ($k = 0; $k -lt $essais; $k++) {
            try { $null = $script:udp.Send($pkt, $pkt.Length) } catch { return $null }
            $limite = [datetime]::UtcNow.AddMilliseconds($DelaiMs)
            while ($true) {
                $reste = [int]($limite - [datetime]::UtcNow).TotalMilliseconds
                if ($reste -lt 1) { break }
                $script:udp.Client.ReceiveTimeout = $reste
                try { $resp = $script:udp.Receive([ref]$ep) } catch { break }
                $q = 0; $seq = _rd $resp ([ref]$q); if (-not $seq) { continue }
                $q = 0; $null = _rd $seq.val ([ref]$q); $null = _rd $seq.val ([ref]$q); $pr = _rd $seq.val ([ref]$q); if (-not $pr) { continue }
                $q = 0; $id = _rd $pr.val ([ref]$q); $null = _rd $pr.val ([ref]$q); $null = _rd $pr.val ([ref]$q); $vbl = _rd $pr.val ([ref]$q)
                if (-not $id -or (_num $id) -ne [uint64]$script:reqId) { continue }
                if (-not $vbl) { return $null }
                $liste = [System.Collections.Generic.List[object]]::new()
                $q = 0
                while ($q -lt $vbl.val.Length) {
                    $un = _rd $vbl.val ([ref]$q); if (-not $un) { break }
                    $w = 0; $o = _rd $un.val ([ref]$w); $v = _rd $un.val ([ref]$w)
                    $liste.Add(@{ oid = (_doid $o.val); tag = $v.tag; val = $v.val })
                }
                return , $liste
            }
        }
        return $null
    }
    # Parcours d'une table : GETBULK par paquets de 25, repli en GETNEXT si
    # l'équipement ne répond pas au GETBULK.
    function _table([string]$base, [int]$max = 2000, [int]$rep = 25) {
        $res = [System.Collections.Generic.List[object]]::new()
        $cur = $base; $bulk = $true
        while ($res.Count -lt $max) {
            $l = if ($bulk) { _req $cur 0xA5 $rep } else { _req $cur 0xA1 }
            if ($null -eq $l -and $bulk -and $res.Count -eq 0) { $bulk = $false; $l = _req $cur 0xA1 }
            if ($null -eq $l -or $l.Count -eq 0) { break }
            $fini = $false
            foreach ($e in $l) {
                if ($e.tag -in 0x80, 0x81, 0x82 -or -not $e.oid.StartsWith($base + '.')) { $fini = $true; break }
                $e.index = $e.oid.Substring($base.Length + 1)
                $res.Add($e); $cur = $e.oid
            }
            if ($fini) { break }
        }
        return , $res
    }
    function _col([string]$base, [scriptblock]$conv, [int]$rep = 25) { $h = @{}; foreach ($e in (_table $base 400 $rep)) { $h[$e.index] = & $conv $e }; return $h }
    # Plusieurs colonnes en UN seul GETBULK : elles avancent de front, la
    # liaison n° i de la réponse appartenant à la colonne (i modulo leur
    # nombre). Chaque aller-retour coûte 40 à 90 ms sur le WAN des sites :
    # quatre colonnes lues ensemble valent une lecture, pas quatre. Une
    # colonne que la réponse n'a pas menée à son terme (table plus longue que
    # prévu, réponse tronquée par l'équipement) est reprise seule.
    # Rend : base -> (index -> liaison).
    function _colonnes([string[]]$bases, [int]$rep) {
        $res = @{}; $finie = @{}
        foreach ($b in $bases) { $res[$b] = @{}; $finie[$b] = $false }
        $l = _req $bases 0xA5 $rep
        if ($l) {
            for ($i = 0; $i -lt $l.Count; $i++) {
                $e = $l[$i]; $b = $bases[$i % $bases.Count]
                if ($finie[$b]) { continue }
                if ($e.tag -in 0x80, 0x81, 0x82 -or -not $e.oid.StartsWith($b + '.')) { $finie[$b] = $true; continue }
                $res[$b][$e.oid.Substring($b.Length + 1)] = $e
            }
        }
        foreach ($b in $bases) {
            if ($finie[$b]) { continue }
            foreach ($e in (_table $b 400)) { $res[$b][$e.index] = $e }
        }
        return $res
    }

    # ------------------------------------------------- inventaire matériel
    function _premier([object[]]$l) { foreach ($x in $l) { if ($null -ne $x) { $t = (([string]$x) -replace '\s+', ' ').Trim(); if ($t) { return $t } } }; return '' }
    # référence constructeur HP / Aruba : J9782A, JG924A, J9982A, JL380A…
    function _ref([string]$t) { if ($t -match '\b(J[A-Z]?\d{3,4}[A-Z])\b') { return $Matches[1] }; return '' }
    function _fab([string]$f) { if ($f -match '(?i)^hewlett[- ]?packard\s+enterprise') { return 'HPE' }; if ($f -match '(?i)^hewlett[- ]?packard') { return 'HP' }; return $f }
    # Le modèle sans marque, référence ni mots creux : « 2530-24G-PoEP »,
    # « 1920-24G », « OfficeConnect 1820 8G PoE+ (65W) ». Sans la marque, parce
    # qu'un même 2530 s'annonce « HP » ou « HPE » selon sa version : le tableau
    # des versions le couperait en deux.
    function _modele([string]$t) {
        $t = ($t -replace '\s+', ' ').Trim()
        $t = $t -replace '(?i)\(Formerly ProCurve\)', '' -replace '(?i)\bSoftware Version\b.*$', '' -replace '\bJ[A-Z]?\d{3,4}[A-Z]\b', ''
        $t = $t -replace '(?i)^\s*(HPE?|Aruba|Hewlett[- ]?Packard(\s+Enterprise)?)\s+', '' -replace '(?i)\bSwitch\b', ''
        return ($t -replace '\s+', ' ').Trim([char[]]@(' ', ',', '-'))
    }
    # sysDescr des trois familles du parc (relevés le 2026-10-29) :
    #   2530 « HP J9782A 2530-24 Switch, revision YB.16.10.0009, ROM YB.15.10 (…) »
    #   1920 « 1920-24G Switch Software Version 5.20.99, Release 1112 Copyright(c)… »
    #   1820 « HPE OfficeConnect Switch 1820 8G PoE+ (65W) J9982A, PT.02.06, Linux …, U-Boot 2012.10-… »
    function _sysdescr([string]$sd) {
        $o = @{ modele = ''; reference = ''; logiciel = ''; microcode = ''; fabricant = '' }
        $s = ($sd -replace '\s+', ' ').Trim()
        if (-not $s) { return $o }
        $o.reference = _ref $s
        if ($s -match '^(?:(?<f>HPE?|Aruba)\s+)?(?:J[A-Z]?\d{3,4}[A-Z]\s+)?(?<m>.+?)\s+Switch,\s*revision\s+(?<v>[A-Z]{1,2}\.\d+(?:\.\d+)+)(?:,\s*ROM\s+(?<rom>[A-Z]{1,2}\.\d+(?:\.\d+)*))?') {
            $o.modele = _modele $Matches['m']; $o.logiciel = $Matches['v']; $o.microcode = [string]$Matches['rom']; $o.fabricant = [string]$Matches['f']
        }
        elseif ($s -match '^(?:(?<f>HPE?|H3C)\s+)?(?<m>\S+(?:\s+\S+)?)\s+Switch Software Version\s+(?<v>\d+(?:\.\d+)+)(?:,?\s*Release\s+(?<r>\w+))?') {
            $o.modele = _modele $Matches['m']; $o.fabricant = [string]$Matches['f']
            $o.logiciel = $Matches['v'] + $(if ($Matches['r']) { " Release $($Matches['r'])" } else { '' })
        }
        elseif ($s -match '^(?:(?<f>HPE?|Aruba)\s+)?(?<m>.+?)\s+J[A-Z]?\d{3,4}[A-Z],\s*(?<v>[A-Z]{1,2}\.\d+(?:\.\d+)+)') {
            $o.modele = _modele $Matches['m']; $o.logiciel = $Matches['v']; $o.fabricant = [string]$Matches['f']
            if ($s -match 'U-Boot\s+(?<u>\S+)') { $o.microcode = 'U-Boot ' + $Matches['u'] }
        }
        else {
            # famille inconnue : ce qui précède la première virgule, comme la
            # colonne « Modèle » du tableau, et une version si elle se laisse voir
            $o.modele = _modele (($s -split ',')[0])
            if ($o.modele.Length -gt 60) { $o.modele = $o.modele.Substring(0, 60).Trim() }
            if ($s -match '(?i)\b(?:revision|version)\s+(?<v>[A-Z]{0,2}\.?\d+(?:\.\d+)+\w*)') { $o.logiciel = $Matches['v'] }
            elseif ($s -match ',\s*(?<v>[A-Z]{1,2}\.\d+(?:\.\d+)+)') { $o.logiciel = $Matches['v'] }
        }
        if (-not $o.fabricant) {
            if ($s -match '^(?<f>HPE?|Aruba|H3C)\s') { $o.fabricant = $Matches['f'] }
            elseif ($s -match 'Hewlett Packard Enterprise') { $o.fabricant = 'HPE' } elseif ($s -match 'Hewlett[- ]Packard') { $o.fabricant = 'HP' }
        }
        return $o
    }
    # Fusion des trois sources, champ par champ : ENTITY-MIB d'abord (le
    # châssis lui-même), la branche HP ensuite, sysDescr en dernier recours.
    # Colonnes d'ENTITY-MIB (entPhysicalTable) : 2 description, 7 nom,
    # 8 rév. matérielle, 9 rév. microcode, 10 rév. logicielle, 11 série,
    # 12 fabricant, 13 modèle. Branche HP : 4 fabricant, 5 référence,
    # 6 logiciel, 7 rév. matérielle, 8 ROM, 9 série.
    function _materiel([hashtable]$ent, [hashtable]$hp, [string]$sd) {
        if (-not $ent) { $ent = @{} }; if (-not $hp) { $hp = @{} }
        $s = _sysdescr $sd
        $m = [ordered]@{
            modele        = _premier @($s.modele, (_modele $ent[13]), (_modele $ent[2]))
            reference     = _premier @((_ref $ent[13]), (_ref $ent[7]), (_ref $ent[2]), (_ref $hp[5]), $s.reference)
            serie         = _premier @($ent[11], $hp[9])
            logiciel      = _premier @($ent[10], $hp[6], $s.logiciel)
            materiel      = _premier @($ent[8], $hp[7])
            # la ROM du 1820 traîne sa date de compilation entre parenthèses
            microcode     = _premier @($ent[9], (([string]$hp[8]) -replace '\s*\(.*\)\s*$', ''), $s.microcode)
            fabricant     = _fab (_premier @($ent[12], $hp[4], $s.fabricant))
            source        = $null
            chassis       = $null
            alimentations = $null
            ventilateurs  = $null
        }
        if ($ent[11] -or $ent[13] -or $ent[10]) { $m.source = 'ENTITY-MIB' }
        elseif ($hp[5] -or $hp[6] -or $hp[9]) { $m.source = 'HP' }
        elseif ($m.modele -or $m.logiciel) { $m.source = 'sysDescr' }
        else { return $null }
        return $m
    }
    # État des alimentations et ventilateurs des ProCurve / Aruba
    # (hpicfSensorTable, colonnes 4 état et 7 description ; 4 = bon,
    # 3 = avertissement, 2 = en panne, 5 = absent), les deux colonnes de front.
    function _capteurs {
        $bs = '1.3.6.1.4.1.11.2.14.11.1.2.6.1'
        $cols = _colonnes @("$bs.4", "$bs.7") 8
        $etat = @{}; $desc = @{}
        foreach ($kv in $cols["$bs.4"].GetEnumerator()) { $etat[$kv.Key] = [int](_num $kv.Value) }
        foreach ($kv in $cols["$bs.7"].GetEnumerator()) { $desc[$kv.Key] = _txt $kv.Value }
        $lignes = foreach ($ix in @($etat.Keys | Sort-Object { [int]$_ })) {
            $d = [string]$desc[$ix]
            $nom = if ($d -match '(?i)power') { 'Alimentation' } elseif ($d -match '(?i)fan') { 'Ventilateur' } elseif ($d -match '(?i)temp') { 'Température' } elseif ($d) { ($d -replace '(?i)\s*sensor$', '').Trim() } else { "Capteur $ix" }
            [ordered]@{ index = [int]$ix; nom = $nom; etat = $(switch ($etat[$ix]) { 4 { 'bon' } 3 { 'alerte' } 2 { 'défaut' } 5 { 'absent' } default { 'inconnu' } }) }
        }
        $lignes = @($lignes)
        # deux alimentations s'appellent toutes deux « Power Supply Sensor » : on les numérote
        foreach ($g in @($lignes | Group-Object { $_.nom } | Where-Object { $_.Count -gt 1 })) {
            $n = 0; foreach ($c in $g.Group) { $n++; $c.nom = "$($c.nom) $n" }
        }
        return , $lignes
    }
    function _inventaire([string]$sysDescr) {
        $be = '1.3.6.1.2.1.47.1.1.1.1'
        # 35 entités sur un 1920 ou un 2530 (dont 28 ports) : un seul GETBULK
        $cls = _col "$be.5" { param($e) [int](_num $e) } 40
        $ixCh = @($cls.Keys | Where-Object { $cls[$_] -eq 3 } | Sort-Object { [int]$_ })
        # chaque châssis en UN aller-retour (huit colonnes) ; une pile en a un
        # par membre, on en lit huit au plus
        $membres = [System.Collections.Generic.List[object]]::new()
        foreach ($ix in @($ixCh | Select-Object -First 8)) {
            $ent = @{}
            $l = _req @(2, 7, 8, 9, 10, 11, 12, 13 | ForEach-Object { "$be.$_.$ix" }) 0xA0
            if ($l) { foreach ($e in $l) { if ($e.tag -eq 0x04) { $t = _txt $e; if ($t) { $ent[[int](($e.oid -split '\.')[-2])] = $t } } } }
            $membres.Add($ent)
        }
        $ent = if ($membres.Count) { $membres[0] } else { @{} }
        # la branche HP seulement quand ENTITY-MIB n'a pas tout dit (1820)
        $hp = @{}
        if (-not $ent[11] -or -not $ent[10]) {
            $l = _req @(4, 5, 6, 7, 8, 9 | ForEach-Object { "1.3.6.1.4.1.11.2.36.1.1.2.$_.0" }) 0xA0
            if ($l) { foreach ($e in $l) { if ($e.tag -eq 0x04) { $t = _txt $e; if ($t) { $hp[[int](($e.oid -split '\.')[-2])] = $t } } } }
        }
        $m = _materiel $ent $hp $sysDescr
        if (-not $m) { return $null }
        if ($cls.Count) {
            $m.chassis = $ixCh.Count
            $m.alimentations = @($cls.Values | Where-Object { $_ -eq 6 }).Count
            $m.ventilateurs = @($cls.Values | Where-Object { $_ -eq 7 }).Count
        }
        if ($membres.Count -gt 1) {
            $m.membres = @(foreach ($x in $membres) { $mm = _materiel $x @{} ''; if ($mm) { [ordered]@{ modele = $mm.modele; reference = $mm.reference; serie = $mm.serie; logiciel = $mm.logiciel } } })
        }
        # leur état, seulement là où ENTITY-MIB déclare des alimentations ou des
        # ventilateurs (2530) : interrogée pour rien, la table coûte 120 ms à un
        # 1820, qui doit parcourir d'autres branches pour répondre qu'il ne l'a pas
        if (@($cls.Values | Where-Object { $_ -in 6, 7 }).Count) {
            $cap = _capteurs
            if ($cap.Count) { $m.capteurs = $cap }
        }
        return $m
    }

    $r = [ordered]@{ atteignable = $false; erreur = $null; sysName = ''; ports = @(); fdb = @{}; arp = @{}; voisins = @(); poe = $null; materiel = $null; stp = $false; duree = 0 }
    $t0 = Get-Date
    try {
        # Patience à la PREMIÈRE requête seulement : un 2530 assoupi met
        # plusieurs secondes à la servir (mesures en tête de fichier), les
        # suivantes repartent en quelques dizaines de millisecondes.
        $d = _req '1.3.6.1.2.1.1.3.0' 0xA0 0 4
        if (-not $d) { $r.erreur = 'Aucune réponse SNMP'; return $r }
        $r.atteignable = $true
        # son propre nom, tel qu'il l'annonce à ses voisins LLDP : c'est lui qui
        # permet de reconnaître un switch câblé sur lui-même ; et sa
        # description, dernier recours de l'inventaire matériel (même requête)
        $sysDescr = ''
        $sn = _req @('1.3.6.1.2.1.1.5.0', '1.3.6.1.2.1.1.1.0') 0xA0
        if ($sn) {
            foreach ($e in $sn) {
                if ($e.tag -ne 0x04) { continue }
                if ($e.oid -eq '1.3.6.1.2.1.1.5.0') { $r.sysName = _txt $e } else { $sysDescr = _txt $e }
            }
        }
        $type  = _col '1.3.6.1.2.1.2.2.1.3' { param($e) [int](_num $e) }
        $nom   = _col '1.3.6.1.2.1.31.1.1.1.1' { param($e) _txt $e }
        $alias = _col '1.3.6.1.2.1.31.1.1.1.18' { param($e) _txt $e }
        $oper  = _col '1.3.6.1.2.1.2.2.1.8' { param($e) [int](_num $e) }
        $vit   = _col '1.3.6.1.2.1.31.1.1.1.15' { param($e) [int](_num $e) }
        $dup   = _col '1.3.6.1.2.1.10.7.2.1.19' { param($e) [int](_num $e) }
        $hin   = _col '1.3.6.1.2.1.31.1.1.1.6' { param($e) [uint64](_num $e) }
        $hout  = _col '1.3.6.1.2.1.31.1.1.1.10' { param($e) [uint64](_num $e) }
        $err   = _col '1.3.6.1.2.1.2.2.1.14' { param($e) [uint64](_num $e) }
        $ports = [System.Collections.Generic.List[object]]::new()
        foreach ($ix in $type.Keys) {
            # interfaces physiques seulement : Ethernet (6) et Gigabit (117)
            if ($type[$ix] -notin 6, 117) { continue }
            $ports.Add([ordered]@{
                    # « GigabitEthernet1/0/1 Interface » est la description PAR DÉFAUT des
                    # 1920 : du bruit, pas une information saisie par l'équipe
                    index = [int]$ix; nom = [string]$nom[$ix]
                    alias = $(if ([string]$alias[$ix] -and -not ([string]$alias[$ix]).StartsWith([string]$nom[$ix])) { [string]$alias[$ix] } else { '' })
                    up = ($oper[$ix] -eq 1); vitesse = $vit[$ix]
                    duplex = $(switch ($dup[$ix]) { 2 { 'half' } 3 { 'full' } default { '' } })
                    octetsIn = $hin[$ix]; octetsOut = $hout[$ix]; erreursIn = $err[$ix]
                })
        }
        $r.ports = @($ports | Sort-Object { $_.index })

        # table d'adresses MAC -> index d'interface
        $bp = _col '1.3.6.1.2.1.17.1.4.1.2' { param($e) [int](_num $e) }
        # (lot 270, « ajoute entre tous les switchs » : les boucles) l'état de chaque prise dans le spanning-tree (BRIDGE-MIB,
        # dot1dStpPortState : 1 coupée, 2 bloquée, 3 écoute, 4 apprentissage, 5 passante, 6 en défaut) : une prise bloquée dont le
        # lien est actif, c'est le câble en trop d'une boucle — le contrôleur UniFi le dit des siens, les HP jamais jusqu'ici
        $stpEtat = _col '1.3.6.1.2.1.17.2.15.1.3' { param($e) [int](_num $e) }
        if ($stpEtat.Count) {
            $stpIfx = @{}
            foreach ($kb in $stpEtat.Keys) { $ifxS = if ($bp.ContainsKey([string]$kb)) { [string]$bp[[string]$kb] } else { [string]$kb }; $stpIfx[$ifxS] = [int]$stpEtat[$kb] }
            foreach ($pS in $r.ports) { if ($stpIfx.ContainsKey([string]$pS.index)) { $pS.stp = switch ($stpIfx[[string]$pS.index]) { 1 { 'disabled' } 2 { 'blocking' } 3 { 'listening' } 4 { 'learning' } 5 { 'forwarding' } 6 { 'broken' } default { '' } } } }
            $r.stp = $true
        }
        # une prise d'un agrégat (HP « Trk1 », LACP) n'est plus un port du pont — son agrégat l'est : deux câbles voulus, pas une boucle
        if ($bp.Count -ge 4) {
            $pontIfx = @{}; foreach ($ib in $bp.Values) { $pontIfx[[string]$ib] = $true }
            foreach ($pS in $r.ports) { if ($pS.up -and -not $pontIfx.ContainsKey([string]$pS.index)) { $pS.lag = $true } }
        }
        $fdbT = _table '1.3.6.1.2.1.17.7.1.2.2.1.2' 4000
        if ($fdbT.Count -eq 0) { $fdbT = _table '1.3.6.1.2.1.17.4.3.1.2' 4000 }
        $fdb = @{}
        foreach ($e in $fdbT) {
            $o = $e.index -split '\.'
            if ($o.Count -lt 6) { continue }
            $mac = (($o[($o.Count - 6)..($o.Count - 1)] | ForEach-Object { '{0:x2}' -f [int]$_ }) -join ':')
            $port = [int](_num $e)
            $fdb[$mac] = if ($bp.ContainsKey([string]$port)) { $bp[[string]$port] } else { $port }
        }
        # (ADRIA, modification locale) les agrégats de liens (LACP : Bridge-Aggregation, Port-channel…). La table d'adresses
        # donne l'interface d'AGRÉGAT, qui n'est pas une prise physique : un serveur en équipe de cartes (et ses VM) n'était
        # placé nulle part. IEEE8023-LAG-MIB, dot3adAggPortAttachedAggID : l'agrégat de chaque port physique. Une adresse vue
        # sur l'agrégat est rapportée à son premier membre actif ; chaque membre sait son agrégat et ses frères.
        $agDe = @{}   # (ADRIA) ifIndex d'un membre -> ifIndex de son agrégat : ses VLAN se lisent sur l'agrégat (plus bas)
        try {
            $attache = _col '1.2.840.10006.300.43.1.2.1.1.13' { param($e) [int](_num $e) }
            $membresAg = @{}
            foreach ($kA in @($attache.Keys)) {
                $agA = [int]$attache[$kA]; if ($agA -le 0) { continue }
                if (-not $membresAg.ContainsKey([string]$agA)) { $membresAg[[string]$agA] = [System.Collections.Generic.List[int]]::new() }
                $membresAg[[string]$agA].Add([int]$kA)
            }
            # (ADRIA, modification locale, « sur le port 4 j'ai rien ? il est tout blanc ») les Eth-Trunk HUAWEI en mode manuel
            # n'apparaissent ni dans IEEE8023-LAG-MIB ni dans ifStackTable. HUAWEI-IF-EXT-MIB les donne : hwTrunkIfIndex
            # (41.1.3.3.1.4.<trunk>) l'interface de l'Eth-Trunk, hwTrunkMemTable (41.1.4.1.1.<col>.<trunk>.<ifIndex>) ses
            # membres. Vérifié le 2026-12-07 sur le S5720 de la pile VLAN4 : Eth-Trunk1 (267) = XGi1/0/4 (109) + XGi4/0/4 (213),
            # vers le LAG 8 du HP 5130 — ses membres n'avaient ni VLAN ni adresses (tout est sur l'Eth-Trunk). Seulement si la
            # MIB standard n'a rien dit : deux requêtes de plus, sans réponse utile, sur un switch d'une autre marque.
            if (-not $membresAg.Count) {
                $tIf = _col '1.3.6.1.4.1.2011.5.25.41.1.3.3.1.4' { param($e) [int](_num $e) }
                if ($tIf.Count) {
                    $memT = _table '1.3.6.1.4.1.2011.5.25.41.1.4.1.1.2' 600
                    foreach ($e in $memT) {
                        $oT = $e.index -split '\.'; if ($oT.Count -lt 2) { continue }
                        $agH = $tIf[[string]$oT[0]]; if (-not $agH -or [int]$agH -le 0) { continue }
                        if (-not $membresAg.ContainsKey([string]$agH)) { $membresAg[[string]$agH] = [System.Collections.Generic.List[int]]::new() }
                        $membresAg[[string]$agH].Add([int]$oT[1])
                    }
                }
            }
            if ($membresAg.Count) {
                $parIxA = @{}; foreach ($pA in $r.ports) { $parIxA[[string]$pA.index] = $pA }
                $versMembre = @{}
                foreach ($agK in @($membresAg.Keys)) {
                    $msA = @($membresAg[$agK] | Where-Object { $parIxA.ContainsKey([string]$_) } | Sort-Object)
                    if ($msA.Count -eq 0) { continue }
                    $actA = @($msA | Where-Object { $parIxA[[string]$_].up })
                    $versMembre[$agK] = $(if ($actA.Count) { $actA[0] } else { $msA[0] })
                    $nomAg = if ($nom.ContainsKey($agK) -and $nom[$agK]) { [string]$nom[$agK] } else { "agrégat $agK" }
                    # au format des agrégats UniFi ({ maitre ; ports }) : la page les dessine déjà — un cadre « LAG », un câble
                    foreach ($mA in $msA) {
                        $agDe[[string]$mA] = [int]$agK
                        $parIxA[[string]$mA].nomAgregat = $nomAg
                        # (ADRIA, fusion du 16/12) le spanning-tree tourne sur l'AGRÉGAT : sur les HP 5130 (Comware), ses ports membres
                        # se disent tous « bloqués » (dot1dStpPortState = 2), les deux bouts de chaque agrégat à la fois — 13 fausses
                        # boucles au cœur, 45 messages en 3 minutes au premier relevé du lot 270. L'état d'un membre ne veut rien dire.
                        $parIxA[[string]$mA].lag = $true
                        if ($parIxA[[string]$mA].Contains('stp')) { $parIxA[[string]$mA].Remove('stp') }
                        if ($msA.Count -ge 2) { $parIxA[[string]$mA].agregat = [ordered]@{ maitre = [int]$msA[0]; ports = [int[]]$msA } }
                    }
                }
                foreach ($macA in @($fdb.Keys)) { $kF = [string]$fdb[$macA]; if ($versMembre.ContainsKey($kF)) { $fdb[$macA] = [int]$versMembre[$kF] } }
            }
        } catch {}
        $r.fdb = $fdb

        # (lot 194, « le switch relié au routeur, pour tous les sites ») la table ARP du switch (ipNetToMediaPhysAddress) :
        # l'adresse MAC de sa passerelle, le routeur du site — que Phare, dans un autre réseau, ne peut pas lire lui-même.
        # Avec la table d'adresses ci-dessus, elle donne la prise où le routeur est branché (Update-Branchements). À part :
        # un switch qui ne la donne pas ne coûte rien au reste.
        try {
            $arp = @{}
            # (lot 195) l'ancienne table (ipNetToMediaTable), sinon la nouvelle (ipNetToPhysicalTable : ifIndex.type.longueur.adresse,
            # IPv4 seulement — type 1, longueur 4) : les petits HPE OfficeConnect ne donnaient rien de la première
            # (lot 198) SANS @( ) : _table rend sa liste emballée (« return , $res ») ; @( ) la ré-emballait, et la boucle ne
            # voyait qu'UN élément — la liste entière : seule une table d'une seule entrée se lisait (11 switchs sur 48)
            $tArp = _table '1.3.6.1.2.1.4.22.1.2' 256; $nouvelle = $false
            if (-not $tArp -or $tArp.Count -eq 0) { $tArp = _table '1.3.6.1.2.1.4.35.1.4' 256; $nouvelle = $true }
            foreach ($e in $tArp) {
                $o = $e.index -split '\.'
                if ($o.Count -lt 5 -or -not $e.val -or $e.val.Length -ne 6) { continue }
                if ($nouvelle -and ($o.Count -lt 7 -or $o[$o.Count - 6] -ne '1' -or $o[$o.Count - 5] -ne '4')) { continue }
                $macA = (($e.val | ForEach-Object { '{0:x2}' -f $_ }) -join ':')
                if ($macA -eq '00:00:00:00:00:00' -or $macA -eq 'ff:ff:ff:ff:ff:ff') { continue }
                $arp[($o[($o.Count - 4)..($o.Count - 1)] -join '.')] = $macA
            }
            $r.arp = $arp
        } catch { $r.arp = @{} }

        # La configuration des ports (06/11, sa demande : « voir la conf des ports
        # dans Phare ») : les VLAN de la table 802.1Q statique — nom, ports membres
        # et ports sans étiquette, en cartes de bits par port de pont —, le VLAN
        # natif (PVID) de chaque port, et les ports coupés à la main (ifAdminStatus).
        # Mesuré sur SW0801 (2530) et SW0802 (1820) : six lectures, quelques dizaines
        # de millisecondes. (Un équipement sans Q-BRIDGE-MIB n'en dit rien : rien ne change.)
        try {
            $vNom = _col '1.3.6.1.2.1.17.7.1.4.3.1.1' { param($e) _txt $e }
            if ($vNom.Count) {
                $bitsDe = { param($e) $l = [System.Collections.Generic.List[int]]::new(); for ($o = 0; $o -lt $e.val.Length; $o++) { for ($b = 0; $b -lt 8; $b++) { if ($e.val[$o] -band (0x80 -shr $b)) { $l.Add($o * 8 + $b + 1) } } }; , $l.ToArray() }
                $vMembres = _col '1.3.6.1.2.1.17.7.1.4.3.1.2' $bitsDe
                $vSans = _col '1.3.6.1.2.1.17.7.1.4.3.1.4' $bitsDe
                $pvid = _col '1.3.6.1.2.1.17.7.1.4.5.1.1' { param($e) [int](_num $e) }
                $admin = _col '1.3.6.1.2.1.2.2.1.7' { param($e) [int](_num $e) }
                $versPont = @{}; foreach ($kb in $bp.Keys) { $versPont[[string]$bp[$kb]] = [int]$kb }
                $r.vlans = @(foreach ($v in @($vNom.Keys | Sort-Object { [int]$_ })) { [ordered]@{ id = [int]$v; nom = [string]$vNom[$v] } })
                foreach ($p in $r.ports) {
                    $p.coupe = ($admin[[string]$p.index] -eq 2)
                    $np = $versPont[[string]$p.index]
                    # (ADRIA) un membre d'agrégat sans port de pont à lui (Eth-Trunk Huawei) : les VLAN de son agrégat
                    $herite = $false
                    if ($null -eq $np -and $agDe.ContainsKey([string]$p.index)) { $np = $versPont[[string]$agDe[[string]$p.index]]; $herite = $true }
                    if ($null -eq $np) { continue }
                    $sans = [System.Collections.Generic.List[int]]::new(); $etiq = [System.Collections.Generic.List[int]]::new()
                    foreach ($v in $vMembres.Keys) {
                        if (@($vMembres[$v]) -notcontains $np) { continue }
                        if (@($vSans[$v]) -contains $np) { $sans.Add([int]$v) } else { $etiq.Add([int]$v) }
                    }
                    # (ADRIA) l'Eth-Trunk Huawei ne déclare pas son PVID parmi ses VLAN sans étiquette (le S5720 de la pile VLAN4
                    # rend le VLAN 1 « étiqueté ») ; un trunk Huawei envoie pourtant son PVID sans étiquette, comme le voit le HP
                    # d'en face : sans quoi la liaison se disait « VLAN différents aux deux bouts »
                    if ($herite -and $sans.Count -eq 0 -and $pvid.ContainsKey([string]$np) -and $etiq.Contains([int]$pvid[[string]$np])) {
                        $null = $etiq.Remove([int]$pvid[[string]$np]); $sans.Add([int]$pvid[[string]$np])
                    }
                    $p.vlanNatif = $(if ($pvid.ContainsKey([string]$np)) { $pvid[[string]$np] } else { $null })
                    $p.vlansSans = @($sans | Sort-Object); $p.vlansEtiq = @($etiq | Sort-Object)
                }
            }
        } catch {}

        # voisins LLDP : nom, port distant, capacités (pont/routeur = liaison vers le cœur)
        $vn = _table '1.0.8802.1.1.2.1.4.1.1.9' 200
        $vp = _col '1.0.8802.1.1.2.1.4.1.1.8' { param($e) _txt $e }
        $vc = _col '1.0.8802.1.1.2.1.4.1.1.12' { param($e) $(if ($e.val.Length) { [int]$e.val[0] } else { 0 }) }
        # ... et de quoi les retrouver dans l'inventaire : description système,
        # identifiant de châssis (une MAC, le plus souvent) et adresse de
        # gestion. Quatre colonnes de front, en un aller-retour, et seulement
        # s'il y a des voisins (une ligne de plus que de voisins : de quoi voir
        # la fin de chaque colonne).
        $vd = @{}; $vt = @{}; $vi = @{}; $vip = @{}
        if ($vn.Count) {
            $bl = '1.0.8802.1.1.2.1.4.1.1'; $bm = '1.0.8802.1.1.2.1.4.2.1.3'
            $cols = _colonnes @("$bl.10", "$bl.4", "$bl.5", $bm) ([math]::Min(25, $vn.Count + 1))
            foreach ($kv in $cols["$bl.10"].GetEnumerator()) { $vd[$kv.Key] = ((_txt $kv.Value) -replace '\s+', ' ').Trim() }
            foreach ($kv in $cols["$bl.4"].GetEnumerator()) { $vt[$kv.Key] = [int](_num $kv.Value) }
            foreach ($kv in $cols["$bl.5"].GetEnumerator()) { $vi[$kv.Key] = $kv.Value.val }
            # lldpRemManAddrTable : l'adresse n'y est pas une valeur mais une
            # partie de l'INDEX (temps.port.indice.sous-type.longueur.a.b.c.d) ;
            # n'importe quelle colonne permet donc de la lire. Sous-type 1 =
            # IPv4 ; l'IPv6 que publient les 2530 est une adresse de lien
            # (fe80::), qui ne désigne rien hors du câble.
            # (triées : un voisin qui annonce plusieurs adresses garde toujours la même)
            foreach ($cleM in @($cols[$bm].Keys | Sort-Object)) {
                $x = $cleM -split '\.'
                if ($x.Count -lt 8 -or $x[3] -ne '1') { continue }
                $a = @($x[4..($x.Count - 1)])
                if ($a.Count -eq 5 -and $a[0] -eq '4') { $a = @($a[1..4]) }
                if ($a.Count -ne 4 -or @($a | Where-Object { [int]$_ -gt 255 }).Count) { continue }
                # même clé que lldpRemTable (temps.port.indice), et sans le temps
                # au cas où un équipement ne le tiendrait pas à jour dans les deux
                foreach ($cle in "$($x[0]).$($x[1]).$($x[2])", "$($x[1]).$($x[2])") { if (-not $vip.ContainsKey($cle)) { $vip[$cle] = ($a -join '.') } }
            }
        }
        $voisins = foreach ($e in $vn) {
            $parts = $e.index -split '\.'
            if ($parts.Count -lt 3) { continue }
            $local = [int]$parts[1]
            $ifx = if ($bp.ContainsKey([string]$local)) { $bp[[string]$local] } else { $local }
            $cap = if ($vc.ContainsKey($e.index)) { $vc[$e.index] } else { 0 }
            # Identifiant de châssis : une MAC (sous-type 4), une adresse (5,
            # famille 1 = IPv4) ou un nom choisi par l'appareil (7) — c'est ainsi
            # que « PC0802 » s'annonce sur SW0802, sans nom système.
            $nomV = _txt $e; $mac = ''; $ipV = ''
            $idc = if ($vi.ContainsKey($e.index)) { [byte[]]$vi[$e.index] } else { [byte[]]@() }
            switch ($vt[$e.index]) {
                4 { if ($idc.Length -eq 6) { $mac = (($idc | ForEach-Object { '{0:x2}' -f $_ }) -join ':') } }
                5 { if ($idc.Length -eq 5 -and $idc[0] -eq 1) { $ipV = ($idc[1..4] -join '.') } }
                7 { if (-not $nomV) { $t = ([Text.Encoding]::ASCII.GetString($idc)).Trim([char]0).Trim(); if ($t -match '^[\x21-\x7E]{1,64}$') { $nomV = $t } } }
            }
            $cleP = "$($parts[1]).$($parts[2])"
            if ($vip.ContainsKey($e.index)) { $ipV = $vip[$e.index] } elseif ($vip.ContainsKey($cleP)) { $ipV = $vip[$cleP] }
            $desc = if ($vd.ContainsKey($e.index)) { [string]$vd[$e.index] } else { '' }
            if ($desc.Length -gt 160) { $desc = $desc.Substring(0, 160).TrimEnd() + '…' }
            [ordered]@{
                ifIndex = $ifx; nom = $nomV; portDistant = $(if ($vp.ContainsKey($e.index)) { $vp[$e.index] } else { '' })
                # bits LLDP : 0x20 pont, 0x08 routeur, 0x10 borne Wi-Fi, 0x04 téléphone
                pont = [bool]($cap -band 0x28); borne = [bool]($cap -band 0x10); telephone = [bool]($cap -band 0x04)
                ip = $ipV; mac = $mac; description = $desc
            }
        }
        $r.voisins = @($voisins)

        # PoE (RFC 3621)
        $pw = _table '1.3.6.1.2.1.105.1.3.1.1.2' 4
        if ($pw.Count) {
            $pc = _table '1.3.6.1.2.1.105.1.3.1.1.4' 4
            $ps = _table '1.3.6.1.2.1.105.1.1.1.6' 200
            $budget = [double](_num $pw[0]); $conso = if ($pc.Count) { [double](_num $pc[0]) } else { $null }
            # milliwatts déguisés en watts : un switch d'accès n'a pas 10 kW de PoE
            if ($budget -ge 10000) { $budget = $budget / 1000; if ($null -ne $conso) { $conso = $conso / 1000 } }
            # (lot 88, 17/11) … ou la consommation SEULE en milliwatts, le budget restant en watts : le HPE
            # OfficeConnect 1920S de SW36201 rendait « 4400 W sur 65 W » pour 4,4 W. Un switch ne fournit pas
            # une fois et demie son budget : au-delà, et si la valeur en milliwatts y tient, c'en est.
            elseif ($null -ne $conso -and $budget -gt 0 -and $conso -gt $budget * 1.5 -and ($conso / 1000) -le $budget * 1.5) { $conso = $conso / 1000 }
            $r.poe = [ordered]@{
                budgetW = [math]::Round($budget, 1)
                consoW = $(if ($null -ne $conso) { [math]::Round($conso, 1) } else { $null })
                portsAlimentes = @($ps | Where-Object { (_num $_) -eq 3 } | ForEach-Object { [int](($_.index -split '\.')[-1]) })
            }
        }

        # inventaire matériel : en dernier et à part, pour qu'un équipement
        # qui s'y prend mal ne coûte jamais la topologie déjà lue
        try { $r.materiel = _inventaire $sysDescr } catch { $r.materiel = $null }
    }
    catch { $r.erreur = $_.Exception.Message }
    finally { try { $script:udp.Close() } catch {} ; $r.duree = [int]((Get-Date) - $t0).TotalMilliseconds }
    return $r
}

# --------------------------------------------- exploitation d'une lecture

# Débits, erreurs par heure et repères de port, calculés par différence avec
# la lecture précédente (les compteurs SNMP cumulent depuis le démarrage :
# 791 900 erreurs ne disent rien tant qu'on ne sait pas si elles CROISSENT).
#
# Le détail des ports ne va PAS sur l'enregistrement de la machine : environ
# 3 Ko par switch, il gonflerait /api/machines, retéléchargé à chaque
# changement. Il est servi à part (/api/switch) ; l'enregistrement n'en garde
# qu'un résumé. -Prec : la lecture précédente (compteurs bruts), gardée par le
# collecteur.
# Rend @{ sante; voisins; poe; prec; resume; historique; materiel }.
function Get-SanteSwitch {
    param([Parameter(Mandatory)]$Lecture, $Prec, [datetime]$Maintenant = (Get-Date), [string]$NomSwitch,
        # la meilleure vitesse vue sur chaque port (index -> Mb/s), gardée avec
        # le switch d'une lecture et d'un redémarrage à l'autre ; rendue à jour
        $Reference = $null)
    Set-StrictMode -Off
    if (-not $Lecture.atteignable) { return $null }
    $refs = @{}
    if ($Reference -is [System.Collections.IDictionary]) { foreach ($kr in @($Reference.Keys)) { $refs[[string]$kr] = [int]$Reference[$kr] } }
    elseif ($Reference) { foreach ($pr in $Reference.PSObject.Properties) { $refs[[string]$pr.Name] = [int]$pr.Value } }
    $dt = $null
    if ($Prec -and $Prec.t) { $dt = ($Maintenant - [datetime]$Prec.t).TotalSeconds }
    # Un port peut avoir PLUSIEURS voisins LLDP : c'est même la signature d'un
    # petit switch non supervisé, qui laisse passer les annonces de tout ce
    # qui est branché derrière lui (5 voisins anonymes sur SW0201 Gi1/0/23).
    $voisinsPar = @{}
    foreach ($v in @($Lecture.voisins)) {
        $k = [string]$v.ifIndex
        if (-not $voisinsPar.ContainsKey($k)) { $voisinsPar[$k] = [System.Collections.Generic.List[object]]::new() }
        $voisinsPar[$k].Add($v)
    }
    $aDuLldp = @($Lecture.voisins).Count -gt 0
    # le nom que le switch annonce lui-même prime sur celui de l'inventaire
    $propre = if ($Lecture.sysName) { [string]$Lecture.sysName } else { $NomSwitch }
    $court = if ($propre) { ($propre -split '\.')[0] } else { '' }
    $nbMac = @{}
    foreach ($ifx in $Lecture.fdb.Values) { $k = [string]$ifx; if (-not $nbMac.ContainsKey($k)) { $nbMac[$k] = 0 }; $nbMac[$k]++ }
    # (lot 237, « tu pourrais pas retrouver ? » — les 48 bornes Aerohive de Kerborchis, dont Phare ne connaît pas l'adresse MAC)
    # ce que la table d'adresses voit sur une prise qui n'est pas une montée, quand elle y voit peu de monde (8 au plus) : les
    # adresses et leur fabricant (préfixe IEEE). Une seule : c'est l'appareil branché (macVue, comme le contrôleur UniFi le dit
    # des siens). Le schéma y retrouve les bornes d'un fabricant connu, même sans savoir laquelle est sur quelle prise.
    $macsPar = @{}
    foreach ($kv in @($Lecture.fdb.GetEnumerator())) { $kp = [string]$kv.Value; if (-not $macsPar.ContainsKey($kp)) { $macsPar[$kp] = [System.Collections.Generic.List[string]]::new() }; $macsPar[$kp].Add([string]$kv.Key) }
    $avecFab = [bool](Get-Command Get-FabricantMac -ErrorAction Ignore)
    $sante = [System.Collections.Generic.List[object]]::new()
    $nouveauPrec = @{ t = $Maintenant; ports = @{} }
    $totalErrH = 0.0; $aDesTaux = $false
    # (ADRIA, modification locale) un agrégat de liens dont UN membre voit un switch (LLDP « pont ») est montant tout entier :
    # ses adresses sont rapportées à un seul membre, qui n'a pas forcément le voisin LLDP
    $agDe = {
        param($pX)
        $nA = ''; $oA = $null
        if ($pX -is [System.Collections.IDictionary]) { if ($pX.Contains('nomAgregat')) { $nA = [string]$pX['nomAgregat'] }; if ($pX.Contains('agregat')) { $oA = $pX['agregat'] } }
        else { $pnA = @($pX.PSObject.Properties.Name); if ($pnA -contains 'nomAgregat') { $nA = [string]$pX.nomAgregat }; if ($pnA -contains 'agregat') { $oA = $pX.agregat } }
        return , @($nA, $oA)
    }
    $agMontant = @{}
    foreach ($pA in @($Lecture.ports)) {
        $agA = (& $agDe $pA)[0]
        if (-not $agA -or -not $voisinsPar.ContainsKey([string]$pA.index)) { continue }
        if (@($voisinsPar[[string]$pA.index] | Where-Object { $_.pont -and -not $_.telephone -and -not $_.borne -and ([string]$_.nom -split '\.')[0] -ne $court }).Count) { $agMontant[$agA] = $true }
    }
    foreach ($p in @($Lecture.ports)) {
        $k = [string]$p.index
        # (ADRIA, 16/12) et son état dans le spanning-tree s'il était branché (« s ») : voir $stpConfirme plus bas
        $nouveauPrec.ports[$k] = @{ i = [double]$p.octetsIn; o = [double]$p.octetsOut; e = [double]$p.erreursIn; s = $(if ($p.up) { [string]$p.stp } else { '' }) }
        $bpsIn = $null; $bpsOut = $null; $errH = $null
        if ($dt -and $dt -ge 30 -and $Prec.ports.ContainsKey($k)) {
            $a = $Prec.ports[$k]
            $di = [double]$p.octetsIn - $a.i; $do = [double]$p.octetsOut - $a.o; $de = [double]$p.erreursIn - $a.e
            # compteur revenu à zéro (redémarrage) : fenêtre ignorée ; un débit
            # au-delà de la vitesse du port aussi — un compteur qui saute n'est
            # pas du trafic (SW0801, « saturé : 49 596 % de 100 Mb/s », 24 alertes
            # de ce genre en une semaine, le 05/11)
            $plafond = if ($p.vitesse -gt 0) { [double]$p.vitesse * 1e6 * 1.1 } else { [double]::MaxValue }
            if ($di -ge 0 -and $di * 8 / $dt -le $plafond) { $bpsIn = $di * 8 / $dt }
            if ($do -ge 0 -and $do * 8 / $dt -le $plafond) { $bpsOut = $do * 8 / $dt }
            if ($de -ge 0) { $errH = $de * 3600 / $dt; $totalErrH += $errH; $aDesTaux = $true }
        }
        # (pas « $vs = if (…) { @(…) } » : la sortie d'un if est dépliée, et un
        # voisin unique deviendrait un dictionnaire dont .Count compte les champs)
        $vs = @()
        if ($voisinsPar.ContainsKey($k)) { $vs = @($voisinsPar[$k]) }
        $n = if ($nbMac.ContainsKey($k)) { $nbMac[$k] } else { 0 }
        # (ADRIA, modification locale) son agrégat de liens, et combien de ses adresses sont des machines virtuelles
        $agInfo = & $agDe $p; $agP = $agInfo[0]; $agO = $agInfo[1]
        $nVm = 0; if ($macsPar.ContainsKey($k)) { $nVm = @($macsPar[$k] | Where-Object { $_ -match '^(00:15:5d|00:50:56|00:0c:29|00:05:69|00:1c:14|52:54:00|00:16:3e)' }).Count }
        # Un téléphone s'annonce souvent comme « pont » (il a un port PC) : le bit
        # téléphone l'emporte, sinon le PC chaîné derrière ne serait jamais
        # localisé. Une borne Wi-Fi n'est pas un uplink, mais les MAC qu'elle
        # porte sont des clients sans fil, pas des machines branchées là.
        $versCoeur = @($vs | Where-Object { $_.pont -and -not $_.telephone -and -not $_.borne -and ($_.nom -split '\.')[0] -ne $court }).Count -gt 0
        $borne = @($vs | Where-Object { $_.borne }).Count -gt 0
        # Le switch se voit lui-même : deux de ses ports sont câblés ensemble
        # (mesuré sur SW0201 : Gi1/0/19 <-> Gi1/0/20, liens actifs).
        $boucle = ''
        if ($court) { $soi = @($vs | Where-Object { $_.nom -and ($_.nom -split '\.')[0] -eq $court }); if ($soi.Count) { $boucle = ([string]$soi[0].portDistant -replace '\s*Interface$', '') } }
        # Le nombre d'adresses ne désigne un uplink qu'à défaut de LLDP : là où
        # LLDP parle, une prise à dix adresses sans voisin « pont » est une prise
        # partagée, pas une liaison vers le cœur.
        $uplink = [bool]($versCoeur -or ([string]$p.alias -match '(?i)rocade|uplink|trunk|c(oe|œ)ur|liaison') -or ($n -ge 10 -and -not $aDuLldp) -or ($agP -and $agMontant.ContainsKey($agP)))
        $nomVoisin = @($vs | Where-Object { $_.nom } | ForEach-Object { $_.nom } | Select-Object -First 1)
        # l'adresse de gestion du voisin nommé (pour ouvrir sa fiche d'un clic),
        # à défaut celle du premier voisin qui en annonce une
        $ipVoisin = @($vs | Where-Object { $_.nom -and $_.ip } | ForEach-Object { [string]$_.ip } | Select-Object -First 1)
        if (-not $ipVoisin.Count) { $ipVoisin = @($vs | Where-Object { $_.ip } | ForEach-Object { [string]$_.ip } | Select-Object -First 1) }
        $v = $null
        $pctMax = $null
        if ($p.vitesse -gt 0 -and ($null -ne $bpsIn -or $null -ne $bpsOut)) {
            $pctMax = [int][math]::Round(([math]::Max([double]$bpsIn, [double]$bpsOut)) / ($p.vitesse * 1e6) * 100)
        }
        # Une liaison entre switchs qui a tenu 1 Gb/s et n'en tient plus que 100 :
        # un câble ou une prise qui lâche (02/11). Seulement entre équipements —
        # un PC en veille renégocie à 10 ou 100 Mb/s chaque soir — et pas vers une
        # borne : UniFi le dit lui-même, avec la vitesse dont elle est capable.
        $vref = [math]::Max([int]$refs[$k], $(if ($p.up -and $p.vitesse -gt 0) { [int]$p.vitesse } else { 0 }))
        if ($vref -gt 0) { $refs[$k] = $vref }
        $lent = [bool]($p.up -and $p.vitesse -gt 0 -and $vref -ge 1000 -and $p.vitesse -lt $vref -and $uplink -and -not $borne)
        # (lot 237) les adresses vues sur la prise (8 au plus, hors montée), avec leur fabricant
        $vus = @()
        if ($p.up -and -not $uplink -and $n -ge 1 -and $n -le 8 -and $macsPar.ContainsKey($k)) {
            $vus = @(foreach ($mv in @($macsPar[$k] | Sort-Object)) { [ordered]@{ mac = [string]$mv; fab = $(if ($avecFab) { [string](Get-FabricantMac $mv) } else { '' }) } })
        }
        # (ADRIA, 16/12, « je ne comprends pas ce message, elle est où la boucle ? » — HP-1920, port 8 débranché depuis) une prise qu'on
        # vient de brancher reste bloquée une trentaine de secondes par le spanning-tree (sans « port d'extrémité » réglé) avant de
        # passer : une lecture tombée dans ce créneau la disait « boucle ». Un câble en trop, lui, reste bloqué : l'alerte attend
        # qu'elle le soit, lien actif, à DEUX lectures de suite (15 min). Le HP-1920 se dit « bloqué » sur ses prises débranchées :
        # seul compte l'état d'une prise branchée (« s » de la lecture précédente, vide si elle ne l'était pas).
        $stpAvant = if ($Prec -and $Prec.ports -and $Prec.ports.ContainsKey($k)) { [string]$Prec.ports[$k].s } else { '' }
        $stpConfirme = [bool]($p.up -and ([string]$p.stp -in @('blocking', 'broken')) -and ($stpAvant -in @('blocking', 'broken')))
        $sante.Add([ordered]@{
                index = $p.index; nom = $p.nom; alias = $p.alias; up = $p.up; vitesse = $p.vitesse; duplex = $p.duplex
                stpConfirme = $stpConfirme
                vitesseRef = $(if ($vref -gt 0) { $vref } else { $null }); lent = $lent
                kbpsIn = $(if ($null -ne $bpsIn) { [int][math]::Round($bpsIn / 1000) } else { $null })
                kbpsOut = $(if ($null -ne $bpsOut) { [int][math]::Round($bpsOut / 1000) } else { $null })
                charge = $pctMax
                erreursH = $(if ($null -ne $errH) { [int][math]::Round($errH) } else { $null })
                erreursTotal = [uint64]$p.erreursIn
                macs = $n; uplink = $uplink; borne = $borne; boucle = $boucle
                stp = [string]$p.stp; lag = $(if ($p.lag) { $true } else { $null })   # (lot 270) membre d'un agrégat HP (Trk)
                voisin = $(if ($nomVoisin.Count) { [string]$nomVoisin[0] } else { '' }); nbVoisins = $vs.Count
                voisinIp = $(if ($ipVoisin.Count) { $ipVoisin[0] } else { '' })
                # plusieurs voisins LLDP sur une même prise, ou plusieurs appareils
                # sans aucun voisin : un petit switch non supervisé, très probablement
                # (ADRIA) pas un agrégat LACP (un petit switch non supervisé n'en fait pas), ni la prise d'un hyperviseur (ses VM)
                cache = [bool](-not $uplink -and -not $borne -and -not $boucle -and ($vs.Count -ge 2 -or ($vs.Count -eq 0 -and $n -ge 4)) -and -not $agP -and -not ($n -gt 0 -and $nVm * 2 -ge $n))
                poe = [bool]($Lecture.poe -and @($Lecture.poe.portsAlimentes) -contains $p.index)
                # sa configuration : VLAN natif, VLAN sans étiquette et étiquetés, coupé à la main (06/11)
                vlanNatif = $p.vlanNatif; coupe = [bool]$p.coupe
                # (pas « $(if …) { @(…) } » : un seul VLAN y serait déplié en nombre nu)
                vlansSans = [int[]]@($p.vlansSans | Where-Object { $null -ne $_ }); vlansEtiq = [int[]]@($p.vlansEtiq | Where-Object { $null -ne $_ })
                macVue = $(if ($vus.Count -eq 1) { [string]$vus[0].mac } else { '' }); vus = $vus   # (lot 237)
                agregat = $agO; nomAgregat = $agP   # (ADRIA, modification locale) l'agrégat LACP du port (IEEE8023-LAG-MIB)
                machines = @()
            })
    }
    $up = @($sante | Where-Object { $_.uplink -and $null -ne $_.kbpsIn } | Sort-Object { [math]::Max([double]$_.kbpsIn, [double]$_.kbpsOut) } -Descending | Select-Object -First 1)
    $hist = @{}
    if ($up.Count) { $hist[16] = $up[0].kbpsIn; $hist[17] = $up[0].kbpsOut }
    if ($aDesTaux) { $hist[18] = [int][math]::Round($totalErrH) }
    if ($Lecture.poe -and $null -ne $Lecture.poe.consoW) { $hist[19] = $Lecture.poe.consoW }
    $actifs = @($sante | Where-Object { $_.up })
    $resume = [ordered]@{
        lu = $Maintenant.ToString('o')
        ports = $sante.Count; actifs = $actifs.Count
        enErreur = @($actifs | Where-Object { $null -ne $_.erreursH -and $_.erreursH -ge 100 }).Count
        caches = @($sante | Where-Object { $_.cache }).Count
        voisins = @($Lecture.voisins).Count
        macs = @($Lecture.fdb.Keys).Count
        uplinkKbps = $(if ($up.Count) { [math]::Max([int]$up[0].kbpsIn, [int]$up[0].kbpsOut) } else { $null })
        uplinkNom = $(if ($up.Count) { [string]$up[0].nom } else { '' })
        uplinkVitesse = $(if ($up.Count -and $up[0].vitesse -gt 0) { [int]$up[0].vitesse } else { $null })   # (lot 191) Mb/s, pour la jauge
    }
    return @{
        sante = $sante; voisins = @($Lecture.voisins); poe = $Lecture.poe; prec = $nouveauPrec; reference = $refs
        resume = $resume; historique = $(if ($hist.Count) { $hist } else { $null })
        # modèle, série, versions, alimentations : $null si l'équipement n'a
        # rien dit (le collecteur garde alors l'inventaire précédent)
        materiel = $Lecture.materiel
        # les VLAN du switch, numéro et nom (06/11)
        vlans = @($Lecture.vlans | Where-Object { $_ })
    }
}

# (lot 204) Une MAC virtuelle de redondance de passerelle : la MÊME d'un site à l'autre pour un même numéro de groupe —
# VRRP IPv4 00:00:5e:00:01:xx et IPv6 00:00:5e:00:02:xx (RFC 5798), HSRP 00:00:0c:07:ac:xx (v1) et 00:00:0c:9f:fx:xx (v2).
function Test-MacVirtuelle {
    param([string]$Mac)
    return ([string]$Mac -match '^(00[:-]00[:-]5e[:-]00[:-]0[12]|00[:-]00[:-]0c[:-]07[:-]ac|00[:-]00[:-]0c[:-]9f[:-]f)')
}

# (lot 204) Le contrôleur UniFi peut donner PLUSIEURS clients pour une adresse : la passerelle VRRP (sa MAC virtuelle)
# et les MAC des deux routeurs qui la portent à tour de rôle. Chacun réécrivait la place de la machine et le dernier
# gagnait : au lycée de Kerbernez, la prise du routeur passait du port 1 au port 5 de SW5002 d'une lecture à l'autre.
# Un seul client par adresse : celui dont la MAC est celle de la fiche, sinon celui de la place déjà retenue, sinon une
# MAC réelle (pas VRRP/HSRP), filaire, sur la plus petite prise. Rend les index des clients à garder.
function Select-ClientsUnifiParIp {
    param([object[]]$Clients, $Hotes, [hashtable]$ParMacApp)
    Set-StrictMode -Off
    $parIp = @{}
    for ($i = 0; $i -lt $Clients.Count; $i++) {
        $ip = [string]$Clients[$i].ip; if (-not $ip) { continue }
        if (-not $parIp.ContainsKey($ip)) { $parIp[$ip] = [System.Collections.Generic.List[int]]::new() }
        $parIp[$ip].Add($i)
    }
    $garder = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($ip in @($parIp.Keys)) {
        $l = $parIp[$ip]
        if ($l.Count -eq 1) { $null = $garder.Add($l[0]); continue }
        $r = if ($Hotes -and $Hotes.Contains($ip)) { $Hotes[$ip] } else { $null }
        $b = if ($r -and $r.branchement -and [string]$r.branchement.source -eq 'unifi') { $r.branchement } else { $null }
        $macR = if ($r -and $r.mac) { ([string]$r.mac).ToLowerInvariant() } else { '' }
        $premier = @($l | Sort-Object `
            { if ($macR -and ([string]$Clients[$_].mac).ToLowerInvariant() -eq $macR) { 0 } else { 1 } },
            { $cl = $Clients[$_]; if ($b -and $cl.filaire -and $cl.swMac -and $ParMacApp -and $ParMacApp.ContainsKey([string]$cl.swMac) -and [string]$ParMacApp[[string]$cl.swMac].nom -eq [string]$b.switch -and [string]$cl.swPort -eq [string]$b.port) { 0 } else { 1 } },
            { if (Test-MacVirtuelle ([string]$Clients[$_].mac)) { 1 } else { 0 } },
            { if ($Clients[$_].filaire -and $Clients[$_].swMac) { 0 } else { 1 } },
            { if ($null -ne $Clients[$_].swPort) { [int]$Clients[$_].swPort } else { 9999 } },
            { [string]$Clients[$_].mac })[0]
        $null = $garder.Add([int]$premier)
    }
    return , $garder
}

# (lot 240, 08/12, « et pour le centre de santé à Concarneau, tu n'arrives à rien me placer sur le schéma ? ») APPRENDRE L'ADRESSE
# MAC d'une machine que Phare ne voit que de loin (site distant, switch lu en SNMP : ni contrôleur UniFi, ni ARP), d'après ce que
# les switchs de SON site voient sur leurs prises d'accès (ni montante, ni borne, 8 adresses au plus) :
#  1. son NOM D'USINE porte l'adresse — « NPIFC63B3 » (HP : NPI + 3 derniers octets), « BRN/BRW » + 6 octets (Brother), « ET »
#     (Lexmark), « XRX » (Xerox), « EPSON », « KM » (Kyocera), « RNP » (Ricoh), « AH- » (borne Aerohive) — et UNE seule adresse
#     du site finit ainsi : au Centre de santé, les 3 HP M501dn sur les ports 12, 24 et 40 de SW01SPARE6 ;
#  2. un COPIEUR d'une marque qui ne fait pas de PC (Ricoh, Konica, Kyocera, Brother…), seul de sa marque sans adresse dans le
#     site, et une seule adresse de cette marque sur les prises d'accès du site : le Ricoh IM C3000, port 31.
# Une adresse déjà connue d'une autre machine n'est jamais prise. Rend le nombre d'adresses apprises (macSource 'nom' / 'fabricant').
function Set-MacParNom {
    param([Parameter(Mandatory)]$Hotes, [Parameter(Mandatory)][hashtable]$Fdb, [hashtable]$Details = @{})
    Set-StrictMode -Off
    $parSite = @{}
    foreach ($swIp in @($Fdb.Keys)) {
        $sw = if ($Hotes.Contains($swIp)) { $Hotes[$swIp] } else { $null }
        $site = if ($sw) { [string]$sw.site } else { '' }
        if (-not $site -or -not $Details.ContainsKey($swIp)) { continue }
        $acces = @{}
        foreach ($p in @($Details[$swIp].sante)) { if ($p -and -not $p.uplink -and -not $p.borne -and -not $p.boucle -and [int]$p.macs -le 8) { $acces[[string]$p.index] = $true } }
        if (-not $parSite.ContainsKey($site)) { $parSite[$site] = @{} }
        foreach ($kv in $Fdb[$swIp].GetEnumerator()) { if ($acces.ContainsKey([string]$kv.Value)) { $parSite[$site][([string]$kv.Key).ToLowerInvariant()] = $true } }
    }
    $connues = @{}; foreach ($r in @($Hotes.Values)) { if ($r -and $r.mac) { $connues[([string]$r.mac).ToLowerInvariant()] = $true } }
    $avecFab = [bool](Get-Command Get-FabricantMac -ErrorAction Ignore)
    $appris = 0
    $poser = { param($r, [string]$mac, [string]$source) $r.mac = $mac; $r.macSource = $source; $connues[$mac] = $true; if (-not $r.fabricant -and $avecFab) { $f = Get-FabricantMac $mac; if ($f) { $r.fabricant = $f } } }
    $MODELES = @('^NPI([0-9A-F]{6})$', '^BR[NW]([0-9A-F]{12})$', '^ET([0-9A-F]{12})$', '^XRX([0-9A-F]{12})$', '^EPSON([0-9A-F]{6})$', '^RNP([0-9A-F]{12}|[0-9A-F]{6})$', '^KM([0-9A-F]{6})$', '^AH-([0-9A-F]{6})$')
    foreach ($r in @($Hotes.Values)) {
        if (-not $r -or $r.mac -or -not $r.nom -or -not $r.site -or -not $parSite.ContainsKey([string]$r.site)) { continue }
        $court = (([string]$r.nom) -split '\.')[0].ToUpperInvariant()
        $hex = $null; foreach ($md in $MODELES) { if ($court -match $md) { $hex = $Matches[1].ToLowerInvariant(); break } }
        if (-not $hex) { continue }
        $cands = @($parSite[[string]$r.site].Keys | Where-Object { ($_ -replace ':', '').EndsWith($hex) -and -not $connues.ContainsKey($_) })
        if ($cands.Count -eq 1) { & $poser $r $cands[0] 'nom'; $appris++ }
    }
    if ($avecFab) {
        $MARQUES = 'ricoh|konica|kyocera|brother|canon|xerox|lexmark|sharp|epson|zebra|toshiba|oki'
        foreach ($site in @($parSite.Keys)) {
            $sans = @($Hotes.Values | Where-Object { $_ -and -not $_.mac -and [string]$_.site -eq $site -and [string]$_.type -eq 'Imprimante' })
            $marqueDe = { param($r) $t = "$($r.identite.fabricant) $($r.identite.produit) $($r.nom)"; if ($t -match "(?i)\b($MARQUES)") { $Matches[1].ToLowerInvariant() } else { '' } }
            foreach ($g in @($sans | Group-Object { & $marqueDe $_ } | Where-Object { $_.Name })) {
                if ($g.Count -ne 1) { continue }
                $cands = @($parSite[$site].Keys | Where-Object { -not $connues.ContainsKey($_) -and [string](Get-FabricantMac $_) -match "(?i)\b$($g.Name)" })
                if ($cands.Count -eq 1) { & $poser $g.Group[0] $cands[0] 'fabricant'; $appris++ }
            }
        }
    }
    return $appris
}

# Où chaque machine est-elle branchée ? Pour chaque MAC connue (NetBIOS), on
# cherche le port de switch qui la porte en ayant le MOINS d'adresses : les
# uplinks voient passer tout le monde, la prise du bureau ne voit que son PC.
# -Fdb : ip du switch -> (mac -> index d'interface) ; -Details : ip du switch
# -> résultat de Get-SanteSwitch. Ajoute aussi, sur chaque port, la liste des
# machines identifiées qui s'y trouvent.
function Update-Branchements {
    param([Parameter(Mandatory)]$Hotes, [Parameter(Mandatory)][hashtable]$Fdb, [Parameter(Mandatory)][hashtable]$Details, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $index = @{}
    foreach ($swIp in @($Fdb.Keys)) {
        if (-not $Details.ContainsKey($swIp)) { continue }
        $sw = if ($Hotes.Contains($swIp)) { $Hotes[$swIp] } else { @{ ip = $swIp; nom = $swIp } }
        $parIfx = @{}
        foreach ($p in @($Details[$swIp].sante)) { $parIfx[[string]$p.index] = $p; $p.machines = @() }
        foreach ($kv in $Fdb[$swIp].GetEnumerator()) {
            $p = $parIfx[[string]$kv.Value]
            # (lot 194) une prise MONTANTE est gardée, marquée : un routeur peut s'y trouver — la prise du switch maître vers le
            # routeur porte souvent « liaison » ou « uplink » dans son nom, et elle était écartée d'office
            if (-not $p -or $p.borne -or $p.boucle) { continue }
            if (-not $index.ContainsKey($kv.Key)) { $index[$kv.Key] = [System.Collections.Generic.List[object]]::new() }
            $index[$kv.Key].Add(@{ sw = $sw; ip = $swIp; port = $p; montante = [bool]$p.uplink })
        }
    }
    $places = 0
    foreach ($rec in @($Hotes.Values)) {
        if (-not $rec.mac) { continue }
        $m = ([string]$rec.mac).ToLowerInvariant()
        if (-not $index.ContainsKey($m)) { continue }
        # une prise montante seulement pour un routeur (ou un pare-feu) : vu d'un switch secondaire, il est derrière la
        # liaison vers le maître (des dizaines d'adresses) ; sur le maître, sur SA prise (une ou deux) — la moins peuplée gagne
        $estRouteur = [string]$rec.type -in @('Routeur', 'Pare-feu')
        $cands = @($index[$m] | Where-Object { $estRouteur -or -not $_.montante })
        if (-not $cands.Count) { continue }
        # (lot 204) le site d'abord : une MAC vue par des switchs de plusieurs sites se place sur un switch du site de la
        # machine. Une MAC virtuelle VRRP est la même d'un site à l'autre pour un même groupe : 10.10.162.150 (Wi-Fi du lycée
        # de Kerbernez, groupe 6) et 10.10.1.150 (Siège, groupe 5) étaient « branchés » sur SW1401, à Kerborchis. Si aucun
        # switch de son site ne la voit, une MAC virtuelle n'est placée nulle part, et sa place prise ailleurs est oubliée.
        $siteR = [string]$rec.site
        if ($siteR) {
            $memeSite = @($cands | Where-Object { [string]$_.sw.site -eq $siteR })
            if ($memeSite.Count) { $cands = $memeSite }
            elseif (Test-MacVirtuelle $m) {
                if ($rec.branchement -and [string]$rec.branchement.source -ne 'unifi' -and $rec -is [System.Collections.IDictionary]) { $rec.Remove('branchement') }
                continue
            }
        }
        # une prise directe passe avant une prise partagée, puis la moins peuplée (un routeur : la moins peuplée seulement —
        # sa prise, box et adresses VRRP comprises, passe vite pour « un petit switch caché », pas la liaison d'un secondaire)
        $c = if ($estRouteur) { @($cands | Sort-Object { [int]$_.port.macs } | Select-Object -First 1)[0] }
        else { @($cands | Sort-Object { [int][bool]$_.port.cache }, { $_.port.macs } | Select-Object -First 1)[0] }
        # (lot 204) pas de va-et-vient : la place déjà retenue par les tables des switchs est gardée tant qu'elle voit encore
        # la machine, sauf si une autre est NETTEMENT plus précise — directe (2 adresses au plus) quand l'actuelle ne l'est pas,
        # deux fois moins peuplée, ou non cachée quand l'actuelle l'est. Les tables vieillissent : le nombre d'adresses d'une
        # prise montante bouge d'une lecture à l'autre, et le routeur de Missilien passait de SW2303 à SW2305 toutes les
        # demi-heures (51 changements au journal en trois jours, 78 à Iris-suite, 21 à Tigwen).
        if ($rec.branchement -and [string]$rec.branchement.source -ne 'unifi') {
            $act = @($cands | Where-Object { [string]$_.ip -eq [string]$rec.branchement.switchIp -and [string]$_.port.nom -eq [string]$rec.branchement.port })[0]
            if ($act -and -not [object]::ReferenceEquals($act, $c)) {
                $mA = [int]$act.port.macs; $mC = [int]$c.port.macs
                $nettement = ($mA -gt 2 -and ($mC -le 2 -or $mC * 2 -le $mA)) -or ([bool]$act.port.cache -and -not [bool]$c.port.cache)
                if (-not $nettement) { $c = $act }
            }
        }
        # placée par le contrôleur UniFi il y a moins d'une demi-heure : il le sait
        # mieux — un switch HP voit aussi, sur une prise ordinaire, les machines
        # d'un switch UniFi branché derrière.
        # (lot 103, 19/11, Tigwen) SAUF quand la prise du contrôleur est PARTAGÉE et celle du switch HP bien plus précise :
        # le contrôleur ne connaît pas un switch HP (SW1504, SW1505) et place tout ce qui est derrière lui sur le port de
        # SW1507 qui y mène (« p46 », 36 adresses), alors que le switch HP, lui, voit chaque borne sur sa propre prise
        # (1 adresse). Le plus précis gagne : la prise qui porte le MOINS d'adresses. À égalité, ou si le contrôleur a la
        # prise la plus précise (un switch UniFi derrière une prise ordinaire du HP), il garde la main.
        if ($rec.branchement -and [string]$rec.branchement.source -eq 'unifi') {
            $vuB = $null; try { $vuB = [datetime]$rec.branchement.vu } catch {}
            if ($vuB -and ($Maintenant - $vuB).TotalMinutes -lt 30) {
                $plusPrecis = (-not [bool]$c.port.cache) -and ([int]$c.port.macs -lt [int]$rec.branchement.partage)
                if (-not $plusPrecis) { continue }
            }
        }
        $nomSw = if ($c.sw.nom) { [string]$c.sw.nom } else { [string]$c.ip }
        $rec.branchement = [ordered]@{
            switch = $nomSw; switchIp = [string]$c.ip
            port = [string]$c.port.nom; alias = [string]$c.port.alias; partage = [int]$c.port.macs
            vitesse = $c.port.vitesse; vu = $Maintenant.ToString('o')
            # derrière un switch non supervisé branché sur ce port
            cache = [bool]$c.port.cache
            # (ADRIA, modification locale) la prise est un membre d'agrégat de liens (LACP) : lequel
            nomAgregat = $(try { [string]$c.port['nomAgregat'] } catch { '' })
        }
        $nomM = if ($rec.nom) { (([string]$rec.nom) -split '\.')[0] } else { [string]$rec.ip }
        $c.port.machines = @($c.port.machines) + @([ordered]@{ ip = [string]$rec.ip; nom = $nomM })
        $places++
    }
    return $places
}

# Alertes tirées de la santé des ports d'un switch, et de son matériel :
# une alimentation ou un ventilateur que le switch déclare lui-même en
# défaut (-Materiel, facultatif : le résultat de l'inventaire).
function Get-AlertesPorts {
    param($Sante, $Poe, $Materiel)
    Set-StrictMode -Off
    $res = [System.Collections.Generic.List[object]]::new()
    $satures = [System.Collections.Generic.List[object]]::new()
    foreach ($p in @($Sante)) {
        if (-not $p -or -not $p.up) { continue }
        $lib = if ($p.alias) { "Port $($p.nom) ($($p.alias))" } else { "Port $($p.nom)" }
        if ($null -ne $p.erreursH -and $p.erreursH -ge 100) {
            $g = if ($p.erreursH -ge 10000) { 'critique' } else { 'alerte' }
            $res.Add(@{ slug = "port-err-$($p.index)"; gravite = $g; raison = "$lib : $('{0:N0}' -f $p.erreursH) erreurs/h en entrée — câble, prise ou carte réseau à vérifier"; valeur = $p.erreursH })
        }
        if ($p.boucle -and [string]$p.nom -lt [string]$p.boucle) {
            # une seule alerte pour la paire
            $res.Add(@{ slug = "port-boucle-$($p.index)"; gravite = 'alerte'; raison = "Ports $($p.nom) et $($p.boucle) câblés l'un sur l'autre : boucle sur le même switch (le spanning-tree en bloque normalement un — câble à retirer)"; valeur = $p.nom })
        }
        # (lot 270) bloquée par le spanning-tree sans être reliée à ce même switch : un câble en trop ailleurs sur le réseau, ou un lien
        # de secours voulu, que l'on prend en charge — comme pour les switchs UniFi (Unifi.ps1)
        # (ADRIA, 16/12) à deux lectures de suite (stpConfirme, Get-SanteSwitch) : une prise qu'on vient de brancher passe par là
        # quelques secondes. Une santé qui ne le dit pas (stpConfirme absent) garde la règle d'avant.
        elseif (-not $p.boucle -and [string]$p.stp -in 'blocking', 'broken' -and ($null -eq $p.stpConfirme -or $p.stpConfirme)) {
            $res.Add(@{ slug = "port-stp-$($p.index)"; gravite = 'alerte'; raison = "$lib bloqué par le spanning-tree (STP) depuis au moins deux lectures : un câble forme une boucle sur le réseau — câble en trop à retirer, ou lien de secours voulu"; valeur = $p.nom })
        }
        if ($p.duplex -eq 'half' -and $p.vitesse -ge 100) {
            $res.Add(@{ slug = "port-duplex-$($p.index)"; gravite = 'alerte'; raison = "$lib en half-duplex à $($p.vitesse) Mb/s — négociation à vérifier"; valeur = $p.vitesse })
        }
        if ($p.lent) {
            $hab = if ([int]$p.vitesseRef -ge 1000) { "$([int]$p.vitesseRef / 1000) Gb/s" } else { "$($p.vitesseRef) Mb/s" }
            # (voisinIp : l'appelant écarte l'alerte quand l'appareil d'en face est UniFi, qui la donne déjà)
            $res.Add(@{ slug = "port-lent-$($p.index)"; gravite = 'alerte'; raison = "$lib : liaison à $($p.vitesse) Mb/s au lieu de $hab habituellement — câble, prise ou port à vérifier"; valeur = $p.vitesse; voisinIp = [string]$p.voisinIp })
        }
        if ($null -ne $p.charge -and $p.charge -ge 90) { $satures.Add(@{ p = $p; lib = $lib }) }
    }
    # Ports saturés : UNE alerte par switch. SW0801 en ouvrait neuf à la fois,
    # chaque nuit, pendant une vingtaine de minutes (327 incidents en 30 jours).
    if ($satures.Count -eq 1) {
        $p = $satures[0].p
        $res.Add(@{ slug = "port-charge-$($p.index)"; gravite = 'alerte'; raison = "$($satures[0].lib) saturé : $($p.charge) % de $($p.vitesse) Mb/s"; valeur = $p.charge })
    }
    elseif ($satures.Count -gt 1) {
        $max = ($satures | ForEach-Object { [int]$_.p.charge } | Measure-Object -Maximum).Maximum
        $noms = @($satures | Select-Object -First 6 | ForEach-Object { [string]$_.p.nom })
        $plus = if ($satures.Count -gt 6) { " et $($satures.Count - 6) autre(s)" } else { '' }
        $res.Add(@{ slug = 'ports-charge'; gravite = 'alerte'; raison = "$($satures.Count) ports saturés (jusqu'à $max %) : $($noms -join ', ')$plus"; valeur = $satures.Count })
    }
    if ($Poe -and $Poe.budgetW -gt 0 -and $null -ne $Poe.consoW) {
        $pct = [int][math]::Round($Poe.consoW / $Poe.budgetW * 100)
        if ($pct -ge 90) { $res.Add(@{ slug = 'poe'; gravite = 'alerte'; raison = "Budget PoE presque épuisé : $($Poe.consoW) W sur $($Poe.budgetW) W ($pct %)"; valeur = $pct }) }
    }
    # Un ventilateur arrêté ne coupe rien sur le moment, mais le switch chauffe
    # dans son placard ; une alimentation en panne sur un switch qui répond
    # encore, c'est la redondance perdue. Dans les deux cas : à remplacer.
    if ($Materiel) {
        foreach ($c in @($Materiel.capteurs)) {
            if (-not $c -or $c.etat -notin 'défaut', 'alerte') { continue }
            $quoi = if ($c.etat -eq 'défaut') { 'en panne' } else { 'signale une anomalie' }
            $res.Add(@{ slug = "materiel-$($c.index)"; gravite = 'alerte'; raison = "$($c.nom) $quoi d'après le switch — pièce à vérifier ou à remplacer"; valeur = $c.etat })
        }
    }
    return $res.ToArray()
}

# LES BOUCLES ENTRE SWITCHS (lot 270, « ajoute entre tous les switchs, ça va de pair »), d'après ce que chaque switch voit au bout de
# ses prises (LLDP des HP, contrôleur UniFi) : deux câbles entre les deux mêmes switchs sans agrégat, ou un anneau de trois switchs et
# plus. Le spanning-tree le dirait, mais une trentaine de switchs HP n'en publient aucun (mesuré le 11/12) : chez eux, rien ne bloque
# un câble en trop. Pour ne jamais crier au loup :
#   - un lien ne compte que si les DEUX switchs se voient l'un l'autre sur une prise active ;
#   - une prise qui en voit plusieurs (un petit switch muet entre eux) ne compte pas : on y verrait de faux anneaux ;
#   - les prises d'un agrégat comptent pour une ;
#   - une boucle que le spanning-tree tient déjà (une prise bloquée sur le chemin) a déjà son alerte, « port-stp ».
# -Details : ip -> lecture d'un switch SNMP (voisins, sante) ; -Unifi : ip -> les ports d'un switch UniFi ; -Hotes : le magasin.
# Rend ip -> @( @{ slug; gravite; raison; valeur } ). valeur : les câbles en cause, « ip:prise~ip:prise;… » (le plan les fait clignoter).
function Get-BouclesSwitchs {
    param([hashtable]$Details, [hashtable]$Unifi, $Hotes)
    Set-StrictMode -Off
    $res = @{}
    $tous = @(@($Details.Keys) + @($Unifi.Keys) | Where-Object { $_ -and $Hotes.Contains([string]$_) } | Sort-Object { try { [version]$_ } catch { [version]'0.0' } } -Unique)
    if ($tous.Count -lt 2) { return $res }
    $macNorm = { param($x) $h = ([string]$x -replace '[^0-9A-Fa-f]', '').ToLowerInvariant(); if ($h.Length -eq 12) { $h } else { '' } }
    $court = { param($x) (([string]$x -split '\.')[0]).Trim().ToLowerInvariant() }
    $estSw = @{}; $parMac = @{}; $parNom = @{}; $nomDe = @{}
    foreach ($ip in $tous) {
        $estSw[$ip] = $true; $h = $Hotes[$ip]
        $mc = & $macNorm $h.mac; if ($mc) { $parMac[$mc] = $ip }
        $nc = & $court $h.nom; if ($nc -and $nc -notmatch '^\d+$') { if ($parNom.ContainsKey($nc)) { $parNom[$nc] = '' } else { $parNom[$nc] = $ip } }
        $nomDe[$ip] = if ($h.nom -and [string]$h.nom -notmatch '^\d+\.\d+\.\d+\.\d+$') { ([string]$h.nom -split '\.')[0] } else { $ip }
    }
    $quelSwitch = { param($de, $vIp, $vMac, $vNom)
        $c = [System.Collections.Generic.List[string]]::new()
        if ($vIp -and $estSw.ContainsKey([string]$vIp)) { $c.Add([string]$vIp) }
        $m1 = & $macNorm $vMac; if ($m1 -and $parMac.ContainsKey($m1)) { $c.Add([string]$parMac[$m1]) }
        if (-not $c.Count) { $n1 = & $court $vNom; if ($n1 -and $parNom.ContainsKey($n1) -and $parNom[$n1]) { $c.Add([string]$parNom[$n1]) } }
        foreach ($x in $c) { if ($x -ne $de) { $x } }
    }
    # 1. ce que chaque prise active voit : switch -> prise -> les switchs voisins
    $vus = @{}; $prise = @{}
    foreach ($ip in $tous) {
        $vus[$ip] = @{}; $prise[$ip] = @{}
        if ($Unifi.ContainsKey($ip)) {
            foreach ($p in @($Unifi[$ip])) {
                if (-not $p -or -not $p.up -or $p.borne) { continue }
                $k = [string]$p.index; $prise[$ip][$k] = $p
                foreach ($x in @(& $quelSwitch $ip $p.voisinIp $p.voisinMac $p.voisin)) { if (-not $vus[$ip].ContainsKey($k)) { $vus[$ip][$k] = @{} }; $vus[$ip][$k][$x] = $true }
            }
        }
        else {
            $d = $Details[$ip]
            foreach ($p in @($d.sante)) { if ($p -and $p.up) { $prise[$ip][[string]$p.index] = $p } }
            foreach ($v in @($d.voisins)) {
                if (-not $v -or $v.telephone -or $v.borne) { continue }
                $k = [string]$v.ifIndex
                if (-not $prise[$ip].ContainsKey($k)) { continue }
                foreach ($x in @(& $quelSwitch $ip $v.ip $v.mac $v.nom)) { if (-not $vus[$ip].ContainsKey($k)) { $vus[$ip][$k] = @{} }; $vus[$ip][$k][$x] = $true }
            }
        }
    }
    # 2. les liens vus des deux côtés ; une prise qui en garde plusieurs est écartée
    $voit = { param($a, $b) foreach ($k in $vus[$a].Keys) { if ($vus[$a][$k].ContainsKey($b)) { return $true } }; return $false }
    foreach ($a in $tous) {
        foreach ($k in @($vus[$a].Keys)) {
            foreach ($b in @($vus[$a][$k].Keys)) { if (-not (& $voit $b $a)) { $vus[$a][$k].Remove($b) } }
            if ($vus[$a][$k].Count -ge 2) { $vus[$a].Remove($k) }
        }
    }
    $prisesVers = { param($a, $b) @(foreach ($k in $vus[$a].Keys) { if ($vus[$a][$k].ContainsKey($b)) { [int]$k } }) | Sort-Object }
    $aretes = [System.Collections.Generic.List[object]]::new()
    $rang = @{}; for ($i = 0; $i -lt $tous.Count; $i++) { $rang[$tous[$i]] = $i }
    foreach ($a in $tous) {
        $voisinsDe = @(foreach ($k in $vus[$a].Keys) { $vus[$a][$k].Keys }) | Where-Object { $rang[$_] -gt $rang[$a] } | Sort-Object { $rang[$_] } -Unique
        foreach ($b in @($voisinsDe)) {
            if (-not $b) { continue }
            $pa = @(& $prisesVers $a $b); $pb = @(& $prisesVers $b $a)
            if ($pa.Count -and $pb.Count) { $aretes.Add(@{ a = $a; b = $b; pa = $pa; pb = $pb }) }
        }
    }
    $bloquee = { param($e) foreach ($k in $e.pa) { if ([string]$prise[$e.a][[string]$k].stp -in 'blocking', 'discarding', 'broken') { return $true } }
        foreach ($k in $e.pb) { if ([string]$prise[$e.b][[string]$k].stp -in 'blocking', 'discarding', 'broken') { return $true } }; return $false }
    $distinctes = { param($ip, $l) @($l | ForEach-Object { $q = $prise[$ip][[string]$_]; if ($q.lag) { 'lag' } elseif ($q.agregat) { "a$($q.agregat.maitre)" } else { "p$_" } } | Select-Object -Unique).Count }
    $nomPrise = { param($ip, $k) $n = [string]$prise[$ip][[string]$k].nom; if ($n) { $n } else { [string]$k } }
    $liens = { param($es) (@($es | ForEach-Object { $e = $_; for ($n = 0; $n -lt [math]::Max($e.pa.Count, $e.pb.Count); $n++) { "$($e.a):$($e.pa[[math]::Min($n, $e.pa.Count - 1)])~$($e.b):$($e.pb[[math]::Min($n, $e.pb.Count - 1)])" } }) -join ';') }
    $poser = { param($ip, $slug, $raison, $valeur) if (-not $res.ContainsKey($ip)) { $res[$ip] = @() }; $res[$ip] += @{ slug = $slug; gravite = 'alerte'; raison = $raison; valeur = $valeur } }
    # 3. deux câbles entre les deux mêmes switchs
    foreach ($e in $aretes) {
        if ((& $distinctes $e.a $e.pa) -lt 2 -or (& $distinctes $e.b $e.pb) -lt 2 -or (& $bloquee $e)) { continue }
        $pl = { param($ip, $l) 'ports ' + (@($l | ForEach-Object { & $nomPrise $ip $_ }) -join ' et ') }
        & $poser $e.a "port-double-$($e.pa[-1])" "Boucle avec $($nomDe[$e.b]) : plusieurs câbles relient les deux switchs sans être agrégés ($(& $pl $e.a $e.pa) ici, $(& $pl $e.b $e.pb) là-bas) — câble en trop à retirer" (& $liens @($e))
    }
    # 4. un anneau : le lien qui ferme un chemin déjà tracé
    $parent = @{}; foreach ($ip in $tous) { $parent[$ip] = $ip }
    $racine = { param($x) while ($parent[$x] -ne $x) { $x = $parent[$x] }; $x }
    $arbre = @{}
    foreach ($e in $aretes) {
        $ra = & $racine $e.a; $rb = & $racine $e.b
        if ($ra -ne $rb) {
            $parent[$ra] = $rb
            foreach ($s in @(@($e.a, $e.b), @($e.b, $e.a))) { if (-not $arbre.ContainsKey($s[0])) { $arbre[$s[0]] = [System.Collections.Generic.List[object]]::new() }; $arbre[$s[0]].Add(@{ vers = $s[1]; e = $e }) }
            continue
        }
        # le chemin de l'un à l'autre dans l'arbre, plus ce lien : l'anneau
        $file = [System.Collections.Generic.Queue[string]]::new(); $file.Enqueue($e.a); $dOu = @{ $e.a = $null }
        while ($file.Count) { $x = $file.Dequeue(); if ($x -eq $e.b) { break }; foreach ($s in @($arbre[$x])) { if ($s -and -not $dOu.ContainsKey($s.vers)) { $dOu[$s.vers] = @{ de = $x; e = $s.e }; $file.Enqueue($s.vers) } } }
        if (-not $dOu.ContainsKey($e.b)) { continue }
        $noeuds = [System.Collections.Generic.List[string]]::new(); $anneau = [System.Collections.Generic.List[object]]::new(); $anneau.Add($e)
        $x = $e.b; $noeuds.Add($x); while ($dOu[$x]) { $anneau.Add($dOu[$x].e); $x = $dOu[$x].de; $noeuds.Add($x) }
        if (@($anneau | Where-Object { & $bloquee $_ }).Count) { continue }
        $noms = @($noeuds | Sort-Object { try { [version]$_ } catch { [version]'0.0' } } | ForEach-Object { $nomDe[$_] })
        & $poser $e.a "port-anneau-$($e.pa[-1])" "Boucle entre $($noms[0..($noms.Count - 2)] -join ', ') et $($noms[-1]) : leurs câbles forment un anneau — un câble en trop à retirer" (& $liens @($anneau))
    }
    return $res
}

# Les alertes de PRISE d'un switch, triées (05/11). Une prise où n'est branché
# qu'un poste — ou un appareil que Phare ne connaît pas — qui bagotte, se
# coupe, fait des erreurs ou négocie mal, ce n'est pas l'infrastructure :
# PC1505 à PC1507 sur SW1507 et la prise 11 de SW1902 faisaient le tiers des
# alertes de la semaine (88 sur 272). Elles quittent les alertes pour la liste
# « Prises de postes instables » (accueil, fiche du poste). Restent des
# alertes : une prise montante, une borne, un switch ou un voisin LLDP
# derrière, un appareil alimenté en PoE (même il y a peu : -Alertes porte
# alors poeRecent), plusieurs adresses (un petit switch caché), ou une machine
# qui n'est pas un poste — ou que l'on surveille, ou que l'on a épinglée.
# -Ports : la santé des ports (Get-SanteSwitch ou ConvertTo-PortsUnifi) ;
# -Branches : nom du port -> enregistrements des machines qui y sont branchées.
# Rend @{ alertes = …; postes = … } (postes : les alertes écartées, avec leur prise).
$script:TYPES_POSTE = @('Poste Windows', 'Poste', 'Machine Windows', 'Hote', 'Hote (ports fermes)', '')
function Split-AlertesPrises {
    param($Alertes, $Ports, [hashtable]$Branches)
    Set-StrictMode -Off
    $garde = [System.Collections.Generic.List[object]]::new()
    $postes = [System.Collections.Generic.List[object]]::new()
    $parIndex = @{}
    foreach ($p in @($Ports)) { if ($p) { $parIndex[[string]$p.index] = $p } }
    foreach ($a in @($Alertes)) {
        if (-not $a) { continue }
        if ([string]$a.slug -notmatch '^port-(bagotte|coupe|err|duplex)-(.+)$') { $garde.Add($a); continue }
        $p = $parIndex[$Matches[2]]
        if (-not $p) { $garde.Add($a); continue }
        $machines = @()
        if ($Branches -and $Branches.ContainsKey([string]$p.nom)) { $machines = @($Branches[[string]$p.nom] | Where-Object { $_ }) }
        $infra = [bool]($a.poeRecent -or $p.uplink -or $p.borne -or $p.voisin -or [int]$p.nbVoisins -gt 0 -or $p.poe -or [double]$p.poeW -gt 0 -or $p.cache -or [int]$p.macs -ge 3)
        if (-not $infra) {
            foreach ($m in $machines) {
                if ($m.surveille -or $m.epingle -or $m.unifi -or [string]$m.type -notin $script:TYPES_POSTE) { $infra = $true; break }
            }
        }
        if ($infra) { $garde.Add($a); continue }
        $postes.Add([ordered]@{
                slug = [string]$a.slug; raison = [string]$a.raison; port = [string]$p.nom; alias = [string]$p.alias
                machines = @($machines | ForEach-Object { [ordered]@{ ip = [string]$_.ip; nom = $(if ($_.nom) { ([string]$_.nom -split '\.')[0] } else { [string]$_.ip }) } })
            })
    }
    return @{ alertes = $garde.ToArray(); postes = $postes.ToArray() }
}

# --------------------------------------------- inventaire matériel du parc

# Clé de tri d'une version : chaque nombre complété à dix chiffres, pour que
# « YB.16.10.0009 » < « YB.16.11.0004 » et « Release 1112 » > « Release 1110 »
# se comparent comme du texte. Les trois écritures du parc (ProCurve, Comware,
# OfficeConnect) s'y prêtent.
function ConvertTo-CleVersion {
    param([string]$Version)
    return [regex]::Replace(([string]$Version).Trim(), '\d+', { param($m) $m.Value.PadLeft(10, '0') })
}

# Versions logicielles des switchs, par modèle : de quoi repérer d'un coup
# d'œil ceux qui ne sont pas au niveau des autres. « La plus récente » est
# celle du PARC, pas la dernière publiée par le constructeur : Phare tourne
# hors ligne et n'en sait rien. Rend une entrée par modèle (ceux qui ont des
# switchs en retard d'abord), versions de la plus récente à la plus ancienne.
function Get-VersionsSwitchs {
    param([Parameter(Mandatory)]$Hotes)
    Set-StrictMode -Off
    $parModele = [ordered]@{}
    foreach ($h in @($Hotes.Values)) {
        $m = $h.materiel
        if (-not $m -or -not $m.logiciel) { continue }
        $cle = if ($m.modele) { [string]$m.modele } else { [string]$m.reference }
        if (-not $cle) { continue }
        if (-not $parModele.Contains($cle)) { $parModele[$cle] = @{ modele = $cle; references = [System.Collections.Generic.List[string]]::new(); versions = @{} } }
        $g = $parModele[$cle]
        if ($m.reference -and -not $g.references.Contains([string]$m.reference)) { $g.references.Add([string]$m.reference) }
        $v = [string]$m.logiciel
        if (-not $g.versions.ContainsKey($v)) { $g.versions[$v] = [System.Collections.Generic.List[object]]::new() }
        $nomH = if ($h.nom) { (([string]$h.nom) -split '\.')[0] } else { [string]$h.ip }
        $g.versions[$v].Add([ordered]@{ ip = [string]$h.ip; nom = $nomH })
    }
    $res = foreach ($k in $parModele.Keys) {
        $g = $parModele[$k]
        $tri = @($g.versions.Keys | Sort-Object { ConvertTo-CleVersion $_ } -Descending)
        $total = 0; foreach ($v in $tri) { $total += $g.versions[$v].Count }
        $aJour = $g.versions[$tri[0]].Count
        [ordered]@{
            modele = [string]$g.modele; references = @($g.references | Sort-Object)
            total = $total; aJour = $aJour; enRetard = $total - $aJour
            versions = @(for ($i = 0; $i -lt $tri.Count; $i++) {
                    [ordered]@{
                        version = $tri[$i]; nombre = $g.versions[$tri[$i]].Count; plusRecente = ($i -eq 0)
                        switchs = @($g.versions[$tri[$i]] | Sort-Object { $_.nom })
                    }
                })
        }
    }
    return @(@($res) | Sort-Object { -[int]$_.enRetard }, { -[int]$_.total }, { $_.modele })
}

# Équipements que les switchs voient en LLDP mais que Phare n'a jamais
# relevés : ils annoncent leur adresse de gestion à leur switch, sans répondre
# au ping du relevé (pare-feu, bornes, téléphones) ou depuis un sous-réseau que
# le relevé ne couvre pas (VLAN d'administration). -Details : ip du switch ->
# résultat de Get-SanteSwitch ; -Hotes : le magasin de machines.
# Rend une entrée par adresse inconnue, avec les switchs et ports qui la voient.
function Get-VoisinsInconnus {
    param([Parameter(Mandatory)][hashtable]$Details, [Parameter(Mandatory)]$Hotes)
    Set-StrictMode -Off
    # connue sous une autre adresse (même MAC) : pas « jamais relevée »
    $macs = @{}
    foreach ($h in @($Hotes.Values)) { if ($h.mac) { $macs[([string]$h.mac).ToLowerInvariant()] = $true } }
    $res = [ordered]@{}
    foreach ($swIp in @($Details.Keys | Sort-Object)) {
        $d = $Details[$swIp]
        if (-not $d) { continue }
        $sw = if ($Hotes.Contains($swIp)) { $Hotes[$swIp] } else { $null }
        $nomSw = if ($sw -and $sw.nom) { (([string]$sw.nom) -split '\.')[0] } else { [string]$swIp }
        $nomsPorts = @{}
        foreach ($p in @($d.sante)) { $nomsPorts[[string]$p.index] = [string]$p.nom }
        foreach ($v in @($d.voisins)) {
            $ip = [string]$v.ip
            if (-not $ip -or $ip -eq $swIp -or $Hotes.Contains($ip)) { continue }
            # ni adresse de bouclage, ni lien local, ni multidiffusion : rien qu'un relevé puisse joindre
            if ($ip -match '^(0|127)\.|^169\.254\.|^(22[4-9]|2[3-5]\d)\.') { continue }
            if ($v.mac -and $macs.ContainsKey(([string]$v.mac).ToLowerInvariant())) { continue }
            if (-not $res.Contains($ip)) {
                $genre = if ($v.telephone) { 'Telephone IP' } elseif ($v.borne) { 'Borne Wi-Fi' } elseif ($v.pont) { 'Equipement reseau' } else { '' }
                $res[$ip] = [ordered]@{
                    ip = $ip; nom = [string]$v.nom; description = [string]$v.description; mac = [string]$v.mac
                    genre = $genre; site = $(if ($sw) { [string]$sw.site } else { '' })
                    siteCidr = $(if ($sw -and $sw.siteCidr) { [string]$sw.siteCidr } elseif ($sw) { [string]$sw.cidr } else { '' })
                    vuPar = [System.Collections.Generic.List[object]]::new()
                }
            }
            $port = if ($nomsPorts.ContainsKey([string]$v.ifIndex)) { $nomsPorts[[string]$v.ifIndex] } else { [string]$v.ifIndex }
            $res[$ip].vuPar.Add([ordered]@{ switch = $nomSw; switchIp = [string]$swIp; port = $port; lu = $(if ($d.resume) { [string]$d.resume.lu } else { '' }) })
        }
    }
    $liste = foreach ($e in $res.Values) { $e.vuPar = @($e.vuPar); $e }
    return @(@($liste) | Sort-Object { $_.site }, { [version]$_.ip })
}

# Les prises des bornes Wi-Fi, vues pour le BPDU Guard (03/11, sa question :
# « je peux activer le BPDU Guard sur les bornes ? »). Le BPDU Guard coupe une
# prise dès qu'un switch s'y annonce : sans risque sur la prise d'une borne
# seule, il couperait des bornes là où la prise porte un switch (plusieurs
# bornes derrière), une borne qui en relaie d'autres en maillage, ou une borne
# qui a un appareil branché sur elle. -Switchs : ip -> détail JSON des ports
# ($Partage.Switchs, HP et UniFi au même format) ; -Hotes : le magasin.
# Rend @{ prises; maillage; sansPrise; resume } — une prise par port de switch
# où une borne est vue, avec son verdict : possible, verifier ou eviter.
function Get-PrisesBornes {
    param([Parameter(Mandatory)]$Hotes, [Parameter(Mandatory)]$Switchs, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    # (un nom tiré du DNS garde ses échappements : « 16\032-RDC-0686 »)
    # (le rappel d'une expression régulière coûte cher : seulement s'il y a un « \ »)
    $court = {
        param($n, $ip)
        if (-not $n) { return [string]$ip }
        $c = (([string]$n) -split '\.')[0]
        if ($c.Contains('\')) { $c = [regex]::Replace($c, '\\(\d{3})', { param($x) [string][char][int]$x.Groups[1].Value }) }
        $c
    }
    # un appareil vu ces dernières 24 h, qui n'est pas un client Wi-Fi : le
    # contrôleur garde la dernière place d'un client parti (10.10.166.79 « derrière »
    # AP1005, muet depuis dix jours)
    $limiteVu = $Maintenant.AddHours(-24)
    $filaireRecent = {
        param($r)
        if ([string]$r.reseau -eq 'Wi-Fi' -or $r.wifi -or $r.mobile) { return $false }
        $dv = $null; try { $dv = [datetime]$r.dernierVu } catch {}
        return [bool]($dv -and $dv -ge $limiteVu)
    }
    $estSwitch = { param($r) [string]$r.type -in @('Equipement reseau', 'Routeur', 'Pare-feu') -or [string]$r.roleReseau -in @('switch', 'maitre') -or ($r.unifi -and [string]$r.unifi.typeUnifi -eq 'usw') }
    $parMac = @{}
    foreach ($h in @($Hotes.Values)) { if ($h.mac) { $parMac[([string]$h.mac).ToLowerInvariant()] = $h } }
    $bornes = @($Hotes.Values | Where-Object { [string]$_.type -eq 'Borne Wi-Fi' })
    $parNom = @{}
    foreach ($b in $bornes) { if ($b.nom) { $parNom[(& $court $b.nom $b.ip).ToLowerInvariant()] = $b } }
    $marque = { param($r) if ($r.unifi) { 'UniFi' } elseif ([string]$r.fabricant -match '(?i)extreme|aerohive') { 'Aerohive' } elseif ($r.fabricant) { ([string]$r.fabricant -split '[ ,]')[0] } else { '' } }

    # le maillage : une borne UniFi reliée sans câble, et la borne qui la relaie
    $relaie = @{}   # ip de la borne relais -> noms des bornes relayées
    $maillage = [System.Collections.Generic.List[object]]::new()
    foreach ($b in $bornes) {
        $u = $b.unifi
        if (-not $u -or [string]$u.uplinkType -ne 'wireless') { continue }
        $parent = $null
        if ($u.uplinkMac -and $parMac.ContainsKey([string]$u.uplinkMac)) { $parent = $parMac[[string]$u.uplinkMac] }
        elseif ($u.uplinkNom -and $parNom.ContainsKey(([string]$u.uplinkNom).ToLowerInvariant())) { $parent = $parNom[([string]$u.uplinkNom).ToLowerInvariant()] }
        $nomB = & $court $b.nom $b.ip
        $maillage.Add([ordered]@{ nom = $nomB; ip = [string]$b.ip; site = [string]$b.site; relais = $(if ($parent) { & $court $parent.nom $parent.ip } else { [string]$u.uplinkNom }) })
        if ($parent) { $kp = [string]$parent.ip; if (-not $relaie.ContainsKey($kp)) { $relaie[$kp] = [System.Collections.Generic.List[string]]::new() }; $relaie[$kp].Add($nomB) }
    }
    # ce qui est branché sur une borne elle-même : ses prises réseau en plus de
    # la sienne (modèles muraux), et les clients filaires que le contrôleur y place
    $surBorne = @{}   # ip de la borne -> ce qui y est branché
    $ipsBornes = @{}; foreach ($b in $bornes) { $ipsBornes[[string]$b.ip] = $true }
    foreach ($h in @($Hotes.Values)) {
        $br = $h.branchement
        if (-not $br -or -not $br.switchIp -or -not $ipsBornes.ContainsKey([string]$br.switchIp) -or -not (& $filaireRecent $h)) { continue }
        $kb = [string]$br.switchIp; if (-not $surBorne.ContainsKey($kb)) { $surBorne[$kb] = [System.Collections.Generic.List[string]]::new() }
        $surBorne[$kb].Add((& $court $h.nom $h.ip))
    }
    foreach ($b in $bornes) {
        if (-not $b.unifi -or -not $b.snmp -or [string]$b.snmp.source -ne 'unifi') { continue }
        foreach ($pb in @($b.snmp.ports)) {
            if (-not $pb -or -not $pb.operUp -or $pb.uplink) { continue }
            $kb = [string]$b.ip; if (-not $surBorne.ContainsKey($kb)) { $surBorne[$kb] = [System.Collections.Generic.List[string]]::new() }
            $surBorne[$kb].Add("un appareil sur sa prise $($pb.index)")
        }
    }

    $prises = [System.Collections.Generic.List[object]]::new()
    $placees = @{}      # ip d'une borne seule sur sa prise (quel qu'en soit le verdict)
    $derriere = @{}     # ip d'une borne vue derrière une prise à plusieurs bornes -> « SW1507, port 45 »
    $lus = 0
    foreach ($swIp in @($Switchs.Keys)) {
        $d = $null
        try { $d = [string]$Switchs[$swIp] | ConvertFrom-Json } catch { continue }
        if (-not $d -or -not $d.ports) { continue }
        $lus++
        $sw = if ($Hotes.Contains([string]$swIp)) { $Hotes[[string]$swIp] } else { $null }
        $estUnifi = [bool]($sw -and $sw.unifi)
        $nomSw = & $court $(if ($sw) { $sw.nom } else { '' }) $swIp
        # les bornes que le switch voit en LLDP (switchs HP), par port
        $lldp = @{}
        foreach ($v in @($d.voisins)) { if ($v -and $v.borne) { $kv = [string]$v.ifIndex; if (-not $lldp.ContainsKey($kv)) { $lldp[$kv] = [System.Collections.Generic.List[object]]::new() }; $lldp[$kv].Add($v) } }
        foreach ($p in @($d.ports)) {
            if (-not $p) { continue }
            $k = [string]$p.index
            $ici = [ordered]@{}   # les bornes de la prise, une fois chacune
            $source = ''
            $ajouterBorne = {
                param($r, $src)
                $cle = [string]$r.ip
                if ($ici.Contains($cle)) { return }
                $ici[$cle] = [ordered]@{ nom = (& $court $r.nom $r.ip); ip = [string]$r.ip; modele = $(if ($r.unifi) { [string]$r.unifi.modele } else { '' }); marque = (& $marque $r) }
                if (-not $source) { $source = $src }
            }
            # le contrôleur UniFi : la borne dont ce port est l'amont
            if ($p.borne -and $p.voisinIp -and $Hotes.Contains([string]$p.voisinIp)) { . $ajouterBorne $Hotes[[string]$p.voisinIp] 'controleur' }
            # LLDP : les bornes qui s'annoncent sur la prise (une U7-Pro d'un
            # autre contrôleur n'est dans aucune fiche : on garde ce qu'elle dit d'elle)
            if ($lldp.ContainsKey($k)) {
                foreach ($v in $lldp[$k]) {
                    $r = $null
                    if ($v.mac -and $parMac.ContainsKey(([string]$v.mac).ToLowerInvariant())) { $r = $parMac[([string]$v.mac).ToLowerInvariant()] }
                    elseif ($v.ip -and $Hotes.Contains([string]$v.ip)) { $r = $Hotes[[string]$v.ip] }
                    if ($r) { . $ajouterBorne $r 'lldp' }
                    else {
                        $cle = if ($v.mac) { [string]$v.mac } else { "lldp-$($ici.Count)" }
                        if (-not $ici.Contains($cle)) { $ici[$cle] = [ordered]@{ nom = $(if ($v.nom) { [string]$v.nom } else { 'borne' }); ip = [string]$v.ip; modele = ''; marque = ''; inconnue = $true } }
                        if (-not $source) { $source = 'lldp' }
                    }
                }
            }
            # les machines que la table d'adresses du switch (ou le contrôleur) place
            # là : les bornes, et ce qui n'est pas un client Wi-Fi de l'une d'elles
            $autres = [System.Collections.Generic.List[string]]::new()
            $switchsIci = [System.Collections.Generic.List[string]]::new()
            foreach ($m in @($p.machines)) {
                $ipM = [string]$m.ip
                if (-not $ipM -or -not $Hotes.Contains($ipM)) { continue }
                $rm = $Hotes[$ipM]
                if ([string]$rm.type -eq 'Borne Wi-Fi') { . $ajouterBorne $rm $(if ($estUnifi) { 'controleur' } else { 'adresses' }) }
                elseif (& $estSwitch $rm) { $switchsIci.Add((& $court $rm.nom $rm.ip)) }
                elseif (& $filaireRecent $rm) { $autres.Add((& $court $rm.nom $rm.ip)) }
            }
            if (-not $ici.Count -and $p.borne) { $ici['?'] = [ordered]@{ nom = $(if ($p.voisin) { [string]$p.voisin } else { 'borne' }); ip = [string]$p.voisinIp; modele = ''; marque = ''; inconnue = $true }; $source = 'lldp' }
            if (-not $ici.Count) { continue }

            $raisons = [System.Collections.Generic.List[string]]::new()
            $eviter = $false; $verifier = $false; $note = ''
            $lib = "$nomSw, port $($p.nom)"
            $liste = @($ici.Values)
            if ($liste.Count -ge 2) {
                $eviter = $true
                $raisons.Add("$($liste.Count) bornes derrière cette prise : un switch y est branché, le BPDU Guard couperait toutes ses bornes")
                foreach ($x in $liste) { if ($x.ip -and -not $derriere.ContainsKey([string]$x.ip)) { $derriere[[string]$x.ip] = $lib } }
            }
            elseif ($switchsIci.Count) {
                # (SW1504 derrière le port 45 de SW1507, avec AP1508 : 03/11)
                $eviter = $true
                $raisons.Add("un switch est branché sur cette prise ($(@($switchsIci | Select-Object -Unique) -join ', ')) : le BPDU Guard le couperait avec ses bornes")
            }
            elseif (-not $estUnifi -and [int]$p.nbVoisins -ge 2) {
                $eviter = $true
                $raisons.Add("$($p.nbVoisins) appareils s'annoncent sur cette prise (LLDP) : un switch entre la prise et la borne")
            }
            if ($p.uplink) { $eviter = $true; $raisons.Add('liaison montante du switch') }
            if ($p.boucle) { $eviter = $true; $raisons.Add("boucle : câblée sur le port $($p.boucle) du même switch") }
            if ([string]$p.stp -in @('blocking', 'discarding', 'broken')) { $eviter = $true; $raisons.Add('bloquée par le spanning-tree : une boucle passe par cette prise') }
            if ($liste.Count -eq 1) {
                $b = $liste[0]
                if ($b.ip -and $relaie.ContainsKey([string]$b.ip)) {
                    $eviter = $true
                    $nR = $relaie[[string]$b.ip]
                    $raisons.Add("relaie $(if ($nR.Count -gt 1) { "$($nR.Count) bornes" } else { 'une borne' }) en maillage ($($nR -join ', ')) : si l'une est un jour câblée, la prise sera coupée avec elles")
                }
                if ($b.ip -and $surBorne.ContainsKey([string]$b.ip)) {
                    $eviter = $true
                    $raisons.Add("branché sur la borne elle-même : $(@($surBorne[[string]$b.ip] | Select-Object -Unique) -join ', ')")
                }
                if ($autres.Count) {
                    $vus = @($autres | Select-Object -Unique)
                    $txt = (@($vus | Select-Object -First 3) -join ', ') + $(if ($vus.Count -gt 3) { " et $($vus.Count - 3) autre$(if ($vus.Count -gt 4) { 's' })" })
                    # (sur un switch UniFi, les clients Wi-Fi d'une borne UniFi sont comptés
                    # sur la borne : un appareil vu sur la prise est donc derrière un switch)
                    if ($estUnifi -and $b.marque -eq 'UniFi') { $eviter = $true; $raisons.Add("aussi sur cette prise : $txt — un switch entre la prise et la borne") }
                    else { $verifier = $true; $raisons.Add("aussi vu sur cette prise : $txt — client Wi-Fi de la borne, ou appareil branché derrière elle ?") }
                }
                if ($b.inconnue) { $verifier = $true; $raisons.Add("borne inconnue de Phare ($($b.nom)$(if ($b.ip) { ", $($b.ip)" }))") }
                elseif ($b.marque -and $b.marque -ne 'UniFi' -and -not $eviter) { $note = "borne $($b.marque) : essayer d'abord sur une seule prise (son spanning-tree doit être coupé)" }
                # (sa prise est connue, même « à éviter » : elle n'est pas « sans prise »)
                if ($b.ip) { $placees[[string]$b.ip] = $true }
            }
            $prises.Add([ordered]@{
                    switch = $nomSw; switchIp = [string]$swIp; unifi = $estUnifi
                    site = $(if ($sw) { [string]$sw.site } else { '' })
                    port = [string]$p.nom; index = $k; alias = [string]$p.alias
                    vitesse = $p.vitesse; poe = [bool]$p.poe; actif = [bool]$p.up
                    bornes = $liste
                    verdict = $(if ($eviter) { 'eviter' } elseif ($verifier) { 'verifier' } else { 'possible' })
                    raisons = @($raisons); note = $note; source = $source
                })
        }
    }

    # les bornes dont la prise n'est pas connue : derrière un switch que Phare ne
    # lit pas (SNMP fermé, ou ni HP ni UniFi), ou d'une prise à plusieurs bornes
    $enMaillage = @{}; foreach ($m in $maillage) { $enMaillage[[string]$m.ip] = $true }
    $parSite = @{}
    foreach ($b in $bornes) {
        $ipB = [string]$b.ip
        if ([string]$b.etat -ne 'ok' -or $placees.ContainsKey($ipB) -or $enMaillage.ContainsKey($ipB)) { continue }
        $site = if ($b.site) { [string]$b.site } else { 'Sans site' }
        if (-not $parSite.ContainsKey($site)) { $parSite[$site] = [System.Collections.Generic.List[object]]::new() }
        $parSite[$site].Add([ordered]@{ nom = (& $court $b.nom $b.ip); ip = $ipB; marque = (& $marque $b); derriere = $(if ($derriere.ContainsKey($ipB)) { $derriere[$ipB] } else { '' }) })
    }
    $sansPrise = @(@($parSite.GetEnumerator()) | Sort-Object { - $_.Value.Count }, { $_.Key } | ForEach-Object {
            [ordered]@{ site = $_.Key; n = $_.Value.Count; bornes = @($_.Value | Sort-Object { $_.nom }) }
        })
    $tri = @($prises | Sort-Object { $_.site }, { $_.switch }, { $n = 0; if ([int]::TryParse(($_.index), [ref]$n)) { $n } else { 0 } })
    return [ordered]@{
        calcule = $Maintenant.ToString('o'); switchsLus = $lus
        prises = $tri; maillage = @($maillage); sansPrise = $sansPrise
        resume = [ordered]@{
            possibles = @($tri | Where-Object { $_.verdict -eq 'possible' }).Count
            verifier = @($tri | Where-Object { $_.verdict -eq 'verifier' }).Count
            eviter = @($tri | Where-Object { $_.verdict -eq 'eviter' }).Count
            sansPrise = [int](@($sansPrise | ForEach-Object { $_.n }) | Measure-Object -Sum).Sum
            maillage = $maillage.Count
            bornes = @($bornes | Where-Object { [string]$_.etat -eq 'ok' }).Count
        }
    }
}

# Les switchs qui PORTENT des bornes Wi-Fi (lot 96, 17/11, sa demande : « tous les switchs où il y a des bornes wifi de
# connectées dessus en switch important »), d'après le résultat de Get-PrisesBornes (une prise = un port où une borne est vue :
# contrôleur UniFi, LLDP des HP, table d'adresses). Rend @{ parSwitch ; sitesSansPrise } :
#  - parSwitch : ip du switch -> les bornes que ses prises montrent (clé : l'adresse de la borne, à défaut son nom) ;
#  - sitesSansPrise : nom du site -> combien de bornes n'ont AUCUNE prise connue (leur switch n'est pas lu : SNMP fermé…). Une
#    borne vue « derrière » une prise à plusieurs bornes a son switch : elle n'est pas comptée.
function Get-BornesParSwitch {
    param($PrisesBornes)
    Set-StrictMode -Off
    $par = @{}; $sans = @{}
    if (-not $PrisesBornes) { return @{ parSwitch = $par; sitesSansPrise = $sans } }
    foreach ($pr in @($PrisesBornes.prises)) {
        if (-not $pr) { continue }
        $k = [string]$pr.switchIp; if (-not $k) { continue }
        if (-not $par.ContainsKey($k)) { $par[$k] = @{} }
        foreach ($bo in @($pr.bornes)) {
            if (-not $bo) { continue }
            $id = if ($bo.ip) { [string]$bo.ip } elseif ($bo.nom) { [string]$bo.nom } else { '?' + $par[$k].Count }
            $par[$k][$id] = 1
        }
    }
    foreach ($g in @($PrisesBornes.sansPrise)) {
        if (-not $g -or -not $g.site) { continue }
        $n = @(@($g.bornes) | Where-Object { $_ -and -not $_.derriere }).Count
        if ($n -gt 0) { $sans[[string]$g.site] = $n }
    }
    return @{ parSwitch = $par; sitesSansPrise = $sans }
}

# Le BPDU Guard sur TOUTES les prises des switchs lus (05/11, sa demande : « tous
# les ports où je peux le mettre, et pas uniquement où il y a des AP »). Les
# règles prudentes de la liste qu'il a reçue le 05/11 :
#  - sans risque : rien de branché, ou un seul appareil IDENTIFIÉ (poste,
#    imprimante, téléphone, borne seule, appel malade…) ;
#  - à éviter : liaison montante, switch ou routeur derrière, boucle, prise
#    bloquée par le spanning-tree, port SFP, ou libellé qui le dit (routeur,
#    rocade, IPBX…) ;
#  - à vérifier : appareil que Phare n'identifie pas (ce peut être le lien vers
#    le routeur), petit switch caché probable, CPL ou base DECT.
# Le libellé donné au port passe avant ce que Phare croit y voir, et le verdict
# d'une prise de borne est celui de Get-PrisesBornes (maillage, appareil branché
# sur la borne…). Un switch HP dont la liaison montante n'est pas repérée est
# signalé : elle se cache parmi ses prises « à vérifier ». -Switchs : ip ->
# détail JSON ($Partage.Switchs) ; -PrisesBornes : le résultat de Get-PrisesBornes.
function Get-PortsBpdu {
    param([Parameter(Mandatory)]$Hotes, [Parameter(Mandatory)]$Switchs, $PrisesBornes = $null, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $court = { param($n, $ip) if (-not $n) { [string]$ip } else { (([string]$n) -split '\.')[0] } }
    $INFRA = @('Routeur', 'Pare-feu', 'Equipement reseau', 'Hyperviseur')
    $NEUTRES = @('', 'Hote', 'Hote (ports fermes)')
    $FINAUX = @('Poste Windows', 'Poste', 'Machine Windows', 'Imprimante', 'Telephone IP', 'Appel malade', 'Borne Wi-Fi', 'Onduleur', 'Automate GTC',
        'Affichage dynamique', 'Camera', 'Televiseur', 'Serveur telephonie', 'Terminal de paiement', 'Equipement metier', 'Passerelle LoRaWAN', 'Alarme', 'Interface de gestion', 'NAS / stockage', 'Serveur Windows', 'Serveur Linux', 'Serveur web', 'Base de donnees') + $NEUTRES
    # ce que Phare place sur chaque prise (UniFi, table d'adresses des HP)
    $br = @{}
    foreach ($r in @($Hotes.Values)) {
        $b = $r.branchement
        if (-not $b -or -not $b.switchIp) { continue }
        $k = "$($b.switchIp)|$($b.port)"
        if (-not $br.ContainsKey($k)) { $br[$k] = [System.Collections.Generic.List[object]]::new() }
        $br[$k].Add($r)
    }
    $bornesVerdict = @{}
    if ($PrisesBornes) { foreach ($pb in @($PrisesBornes.prises)) { $bornesVerdict["$($pb.switchIp)|$($pb.index)"] = $pb } }
    # « 2-8,10,12-14 » : la liste de ports d'une commande de switch ; groupée par
    # préfixe pour les noms longs (« GigabitEthernet1/0/4 » à « …/10 » : Gi1/0/4-10)
    $plages = {
        param([string[]]$noms)
        $groupes = [ordered]@{}; $seuls = [System.Collections.Generic.List[string]]::new()
        foreach ($nm in $noms) {
            if ($nm -match '^(.*?)(\d+)$') {
                $pre = $Matches[1] -replace '^TenGigabitEthernet', 'Te' -replace '^GigabitEthernet', 'Gi' -replace '^FastEthernet', 'Fa'
                if (-not $groupes.Contains($pre)) { $groupes[$pre] = [System.Collections.Generic.List[int]]::new() }
                $groupes[$pre].Add([int]$Matches[2])
            }
            else { $seuls.Add($nm) }
        }
        $out = [System.Collections.Generic.List[string]]::new()
        foreach ($pre in $groupes.Keys) {
            $num = @($groupes[$pre] | Sort-Object -Unique); $i = 0
            # (module d'un ProCurve : « A1-A24 » ; sinon « Gi1/0/4-10 »)
            $fin = if ($pre -match '^[A-Z]$') { $pre } else { '' }
            while ($i -lt $num.Count) {
                $j = $i; while ($j + 1 -lt $num.Count -and $num[$j + 1] -eq $num[$j] + 1) { $j++ }
                $out.Add($(if ($j -gt $i) { "$pre$($num[$i])-$fin$($num[$j])" } else { "$pre$($num[$i])" })); $i = $j + 1
            }
        }
        (@($out) + @($seuls)) -join ','
    }
    # (pas « $switchs » : PowerShell ignore la casse, ce serait le paramètre)
    $lus = [System.Collections.Generic.List[object]]::new()
    foreach ($swIp in @($Switchs.Keys)) {
        $d = $null
        try { $d = [string]$Switchs[$swIp] | ConvertFrom-Json } catch { continue }
        if (-not $d -or -not $d.ports -or -not $Hotes.Contains([string]$swIp)) { continue }
        $sw = $Hotes[[string]$swIp]
        $estUnifi = [bool]$sw.unifi
        $montee = $false
        $ports = [System.Collections.Generic.List[object]]::new()
        # (des boucles simples : 1 300 prises, et un prédicat en bloc de script coûte cher)
        foreach ($p in @($d.ports)) {
            if (-not $p) { continue }
            $nom = [string]$p.nom
            $types = [System.Collections.Generic.SortedSet[string]]::new()
            $noms = [System.Collections.Generic.SortedSet[string]]::new()
            if ($br.ContainsKey("$swIp|$nom")) { foreach ($c in $br["$swIp|$nom"]) { [void]$types.Add([string]$c.type); [void]$noms.Add((& $court $c.nom $c.ip)) } }
            $qui = @($noms) -join ', '
            if ($qui.Length -gt 60) { $qui = $qui.Substring(0, 60) + '…' }
            $amont = $false; $horsFinaux = $false; $nonNeutre = $false
            foreach ($t in $types) { if ($t -in $INFRA) { $amont = $true }; if ($t -notin $FINAUX) { $horsFinaux = $true }; if ($t -notin $NEUTRES) { $nonNeutre = $true } }
            $macs = [int]$p.macs; $voisin = [string]$p.voisin
            $v = ''; $pq = ''
            if ($p.uplink) { $v = 'eviter'; $pq = 'liaison montante'; $montee = $true }
            elseif ($p.boucle) { $v = 'eviter'; $pq = "boucle : câblé sur le port $($p.boucle) du même switch" }
            elseif ([string]$p.stp -in @('blocking', 'discarding', 'broken')) { $v = 'eviter'; $pq = 'bloqué par le spanning-tree : une boucle passe par ce port' }
            elseif ($estUnifi -and $voisin -and -not $p.borne) { $v = 'eviter'; $pq = "switch UniFi derrière : $voisin" }
            elseif ($voisin -match '(?i)^sw\d|switch|procurve|aruba|cisco' -and -not $p.borne) { $v = 'eviter'; $pq = "switch voisin (LLDP) : $voisin" }
            elseif ($amont) { $v = 'eviter'; $pq = "routeur ou switch derrière : $qui"; $montee = $true }
            elseif ($p.cache -or $macs -ge 3) { $v = 'verifier'; $pq = 'petit switch caché probable' + $(if ($macs -ge 2) { " ($macs adresses)" } else { ' (plusieurs appareils vus sur la prise)' }) }
            elseif (-not $p.up) { $v = 'libre'; $pq = 'rien de branché' }
            elseif ($p.borne) { $v = 'possible'; $pq = 'borne seule : ' + $(if ($voisin) { $voisin } else { $qui }) }
            elseif ($types.Count -and -not $horsFinaux -and $nonNeutre) {
                # deux postes sur une prise : un petit switch entre eux (un téléphone
                # et le poste branché derrière lui, eux, sont l'usage)
                $horsTel = 0; foreach ($c in $br["$swIp|$nom"]) { if ([string]$c.type -ne 'Telephone IP') { $horsTel++ } }
                if ($horsTel -ge 2) { $v = 'verifier'; $pq = "$qui : plusieurs appareils sur la prise, petit switch caché probable" }
                else { $v = 'possible'; $pq = "$qui ($((@($types) | Where-Object { $_ }) -join ', '))" }
            }
            else { $v = 'verifier'; $pq = 'appareil non identifié' + $(if ($qui) { " : $qui" } else { '' }) + ' — peut être le lien vers le routeur' }
            # la prise d'une borne : le verdict de la carte des bornes, qui sait
            # reconnaître ses clients Wi-Fi, le maillage, un appareil branché sur elle
            $vb = $bornesVerdict["$swIp|$($p.index)"]
            if ($vb -and $v -ne 'eviter') {
                $v = [string]$vb.verdict
                $pq = if (@($vb.raisons).Count) { @($vb.raisons) -join ' · ' } else { 'borne seule : ' + ((@($vb.bornes) | ForEach-Object { $_.nom }) -join ', ') }
            }
            # le libellé donné au port passe avant ce que Phare croit y voir
            $a = [string]$p.alias
            if ($a) {
                if ($a -match '(?i)\bSFP') { $v = 'eviter'; $pq = "port SFP « $a » : prévu pour les liaisons entre switchs" }
                elseif ($a -match '(?i)rout|uplink|trunk|rocade|c(oe|œ)ur|liaison|arriv|^sw\d|switch|fibre|baie|\bbox\b|\bwan\b|internet|pare-?feu|fortigate|pabx|ipbx|bvpn|orange|telegestion') { $v = 'eviter'; $pq = "libellé du port : « $a »" }
                elseif ($a -match '(?i)cpl|ici.?wifi|dect' -and $v -in @('possible', 'libre')) { $v = 'verifier'; $pq = "libellé du port : « $a » (pont ou base à confirmer)" }
            }
            $ports.Add([ordered]@{ port = $nom; index = [string]$p.index; alias = $a; verdict = $v; raison = $pq })
        }
        if (-not $ports.Count) { continue }
        # (les ports viennent du switch dans leur ordre : 1, 2, 3…)
        $surs = [System.Collections.Generic.List[string]]::new()
        foreach ($x in $ports) { if ($x.verdict -eq 'possible' -or $x.verdict -eq 'libre') { $surs.Add([string]$x.port) } }
        # la commande d'un switch HP ProCurve / Aruba (ports « 1 », « A1 ») — pas
        # d'un Cisco ni d'un switch à ports « GigabitEthernet1/0/4 » : la leur diffère
        $marqueSw = (@([string]$sw.fabricant, $(if ($sw.snmp) { [string]$sw.snmp.sysDescr } else { '' })) -join ' ')
        $listeSurs = if ($surs.Count) { & $plages $surs.ToArray() } else { '' }
        $procurve = -not $estUnifi -and $surs.Count -and $marqueSw -notmatch '(?i)cisco'
        foreach ($x in $surs) { if ($x -notmatch '^[A-Z]?\d+$') { $procurve = $false } }
        $lus.Add([ordered]@{
                switch = (& $court $sw.nom $swIp); switchIp = [string]$swIp; site = [string]$sw.site; unifi = $estUnifi
                sansMontee = (-not $estUnifi -and -not $montee)
                sansRisque = $listeSurs
                commande = $(if ($procurve) { "spanning-tree $listeSurs bpdu-protection" } else { '' })
                ports = $ports.ToArray()
            })
    }
    $tri = @($lus | Sort-Object { $_.site }, { $_.switch })
    $compte = @{ possible = 0; libre = 0; eviter = 0; verifier = 0 }; $nPorts = 0; $nSans = 0
    foreach ($s in $tri) {
        if ($s.sansMontee) { $nSans++ }
        foreach ($x in $s.ports) { $nPorts++; $compte[[string]$x.verdict]++ }
    }
    return [ordered]@{
        calcule = $Maintenant.ToString('o'); switchsLus = $tri.Count
        switchs = $tri
        resume = [ordered]@{
            ports = $nPorts; identifies = $compte.possible; libres = $compte.libre; eviter = $compte.eviter; verifier = $compte.verifier
            sansMontee = $nSans
        }
    }
}
