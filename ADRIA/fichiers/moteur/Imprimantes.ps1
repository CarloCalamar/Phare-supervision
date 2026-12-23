# Imprimantes.ps1 — ce que les imprimantes disent d'elles-mêmes : le niveau de
# chaque consommable, le compteur de pages, les erreurs en cours (bourrage,
# porte ouverte, plus de papier…) et leurs propres messages d'alerte.
#
# LECTURE SEULE : GET, GETNEXT et GETBULK, jamais SET. Printer-MIB (RFC 3805)
# et Host-Resources-MIB (RFC 2790).
#
# Mesuré sur le parc le 2026-10-29 :
#   - 107 imprimantes dans l'inventaire. Elles répondent avec la communauté
#     « public », PAS avec celle de la configuration : on essaie l'une puis
#     l'autre. 10.10.3.102 ne répond même qu'en SNMPv1 : repli v1 en dernier ;
#   - 10.10.8.202, RICOH IM C3010 : toner noir 50 %, cyan 7 %, magenta 11 %,
#     jaune 8 % — et « Toner usagé » à 100, qui est le BAC DE RÉCUPÉRATION
#     (classe 4, « réceptacle qui se remplit ») : son niveau est la place qui
#     RESTE. Lu comme un toner, un bac presque plein passerait pour un toner
#     presque vide, et un bac vide pour un toner plein. La RFC le confirme :
#     classe 3 = consommé, classe 4 = réceptacle ;
#   - 10.10.8.203, .204, .211 et 10.10.2.201, HP LaserJet : « Black Cartridge
#     HP CF280X » entre 50 et 60 % ;
#   - les Ricoh écrivent « Toner usagé » en Latin-1 : lu en UTF-8, on
#     affichait « usag� ». D'où : UTF-8 s'il est valide, sinon Windows-1252 ;
#   - une HP ENVY (jet d'encre) annonce une capacité de 0 et un niveau de 0 :
#     c'est « je ne sais pas », pas « vide » — sinon chaque petite imprimante
#     à jet d'encre du parc sonnerait en permanence.

# Colonnes d'historique (voir Historique.ps1) : ajoutées en FIN de ligne,
# comme toujours. Définies ici une seule fois : si un autre chantier a déjà
# pris ces numéros, c'est la seule ligne à changer côté serveur.
$script:IMPR_COL_PAGES = 20      # compteur de pages (cumul)
$script:IMPR_COL_PLUS_BAS = 21   # consommable le plus bas, %
$script:IMPR_COL_TOUS = 23       # (lot 142) chaque consommable, « Noir=95|Cyan=83 »

# Erreurs qui ARRÊTENT l'impression (bits de hrPrinterDetectedErrorState) :
# 1 plus de papier, 3 plus de toner, 4 porte ouverte, 5 bourrage,
# 7 intervention requise. Les autres (papier bas, toner bas, bac de sortie
# presque plein…) n'empêchent pas d'imprimer : elles s'affichent dans la
# fiche, elles ne sonnent pas.
$script:IMPR_ERREURS_BLOQUANTES = @(1, 3, 4, 5, 7)
$script:IMPR_SLUG_ERREUR = @{ 1 = 'papier'; 3 = 'toner'; 4 = 'porte'; 5 = 'bourrage'; 7 = 'intervention' }
# (lot 280) pièces d'usure : leur pourcentage est une durée de vie, pas un niveau (web/app.js, texteConsommable, en garde la liste)
$script:IMPR_TYPES_USURE = @('Tambour', 'Développeur', 'Unité de fusion', 'Unité de nettoyage', 'Unité de transfert', 'Fil corona')

# Ouvrier AUTONOME (runspace isolé : aucune fonction extérieure n'y est visible).
# -Communautes : dans l'ordre d'essai ; la première qui fait parler sysDescr
# sert à toute la lecture. Le résultat ne contient JAMAIS la communauté : il dit
# seulement si c'est « public » qui a répondu (communauteParDefaut).
# -Hote peut s'écrire « adresse:port » : réservé aux essais (faux agent local).
$script:TravailImprimante = {
    param($Hote, [string[]]$Communautes, $DelaiMs)
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "imprimante $Hote`n") } catch {} }; throw 'démonstration : aucune adresse hors de la boucle locale' }   # (verrou de la démonstration)
    Set-StrictMode -Off

    # --- codage BER, repris de l'ouvrier de Topologie.ps1 ---
    function _len([int]$n) { if ($n -lt 0x80) { return , [byte[]]@([byte]$n) }; $b = [System.Collections.Generic.List[byte]]::new(); $v = $n; while ($v -gt 0) { $b.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }; $b.Insert(0, [byte](0x80 -bor $b.Count)); return , $b.ToArray() }
    function _tlv([byte]$tag, [byte[]]$c) { if ($null -eq $c) { $c = [byte[]]@() }; $l = _len $c.Length; $r = New-Object byte[] (1 + $l.Length + $c.Length); $r[0] = $tag; [Array]::Copy($l, 0, $r, 1, $l.Length); [Array]::Copy($c, 0, $r, 1 + $l.Length, $c.Length); return , $r }
    function _cat([object[]]$m) { $t = 0; foreach ($x in $m) { $t += $x.Length }; $r = New-Object byte[] $t; $p = 0; foreach ($x in $m) { [Array]::Copy([byte[]]$x, 0, $r, $p, $x.Length); $p += $x.Length }; return , $r }
    function _int([long]$v) { $b = [System.Collections.Generic.List[byte]]::new(); if ($v -eq 0) { $b.Add(0) } else { $x = $v; while ($x -ne 0 -and $x -ne -1) { $b.Insert(0, [byte]($x -band 0xFF)); $x = $x -shr 8 }; if ($v -gt 0 -and ($b[0] -band 0x80)) { $b.Insert(0, 0) } }; return , (_tlv 0x02 $b.ToArray()) }
    function _oid([string]$o) { $p = $o.TrimStart('.').Split('.') | ForEach-Object { [uint32]$_ }; $b = [System.Collections.Generic.List[byte]]::new(); $b.Add([byte](40 * $p[0] + $p[1])); for ($i = 2; $i -lt $p.Count; $i++) { $v = $p[$i]; $s = [System.Collections.Generic.List[byte]]::new(); $s.Add([byte]($v -band 0x7F)); $v = $v -shr 7; while ($v -gt 0) { $s.Insert(0, [byte](($v -band 0x7F) -bor 0x80)); $v = $v -shr 7 }; $b.AddRange($s) }; return , (_tlv 0x06 $b.ToArray()) }
    function _rd([byte[]]$b, [ref]$pos) { if ($pos.Value -ge $b.Length) { return $null }; $tag = $b[$pos.Value]; $pos.Value++; $len = [int]$b[$pos.Value]; $pos.Value++; if ($len -band 0x80) { $n = $len -band 0x7F; $len = 0; for ($i = 0; $i -lt $n; $i++) { $len = ($len -shl 8) -bor $b[$pos.Value]; $pos.Value++ } }; if ($pos.Value + $len -gt $b.Length) { return $null }; $val = New-Object byte[] $len; if ($len) { [Array]::Copy($b, $pos.Value, $val, 0, $len) }; $pos.Value += $len; return @{ tag = [int]$tag; val = $val } }
    function _doid([byte[]]$v) { if (-not $v -or -not $v.Length) { return '' }; $p = [System.Collections.Generic.List[string]]::new(); $p.Add([string][math]::Floor($v[0] / 40)); $p.Add([string]($v[0] % 40)); $acc = [uint64]0; for ($i = 1; $i -lt $v.Length; $i++) { $acc = ($acc -shl 7) -bor [uint64]($v[$i] -band 0x7F); if (-not ($v[$i] -band 0x80)) { $p.Add([string]$acc); $acc = [uint64]0 } }; return ($p -join '.') }

    # Valeur numérique d'une liaison. INTEGER est SIGNÉ : la Printer-MIB code
    # ses valeurs spéciales en négatif (-1 autre, -2 inconnu, -3 « il en
    # reste »). Lu sans signe, -3 devenait 253 : un niveau au-delà de toute
    # capacité. Counter32 / Gauge32 / TimeTicks, eux, sont non signés.
    function _val($e) {
        if (-not $e -or $null -eq $e.val -or $e.val.Length -eq 0 -or $e.val.Length -gt 8) { return $null }
        $n = [long]0
        foreach ($x in $e.val) { $n = ($n -shl 8) -bor [long]$x }
        if ($e.tag -eq 0x02) {
            if (($e.val[0] -band 0x80) -and $e.val.Length -lt 8) { $n = $n - ([long]1 -shl (8 * $e.val.Length)) }
            # certains micrologiciels codent -2 en non signé sur 32 bits (4294967294)
            if ($n -gt 2147483647 -and $n -le 4294967295) { $n = $n - 4294967296 }
            return $n
        }
        if ($e.tag -in 0x41, 0x42, 0x43) { return $n }
        return $null
    }

    # Texte : UTF-8 s'il est valide, sinon Windows-1252. Windows-1252 plutôt
    # que Latin-1 : il ajoute l'apostrophe typographique, les guillemets, le
    # tiret et « œ », qu'emploient les micrologiciels en français. Table écrite
    # à la main : sous Linux, les pages de code de .NET ne sont pas garanties.
    $cp1252 = [int[]]@(0x20AC, 0x81, 0x201A, 0x192, 0x201E, 0x2026, 0x2020, 0x2021, 0x2C6, 0x2030, 0x160, 0x2039, 0x152, 0x8D, 0x17D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x2DC, 0x2122, 0x161, 0x203A, 0x153, 0x9D, 0x17E, 0x178)
    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    function _txt($e) {
        if (-not $e -or $e.tag -ne 0x04 -or -not $e.val -or $e.val.Length -eq 0) { return '' }
        $s = $null
        try { $s = $utf8Strict.GetString($e.val) }
        catch {
            $sb = [System.Text.StringBuilder]::new($e.val.Length)
            foreach ($x in $e.val) { if ($x -ge 0x80 -and $x -le 0x9F) { [void]$sb.Append([char]$cp1252[$x - 0x80]) } else { [void]$sb.Append([char]$x) } }
            $s = $sb.ToString()
        }
        # zéros de fin et blancs de remplissage
        return $s.Trim([char]0).Trim()
    }
    # Teinte normalisée, d'après la table des colorants ou la description.
    function _teinte([string]$t) {
        if (-not $t) { return $null }
        if ($t -match '(?i)tri-?colou?r|trichrom|\bcolou?r\b|\bcouleurs?\b') { return 'couleurs' }
        if ($t -match '(?i)\bblack\b|\bnoire?\b|schwarz|\bnero\b|\bnegro\b|\bbk\b') { return 'noir' }
        if ($t -match '(?i)cyan') { return 'cyan' }
        if ($t -match '(?i)magenta') { return 'magenta' }
        if ($t -match '(?i)yellow|jaune|gelb|giallo') { return 'jaune' }
        return $null
    }

    # État partagé par les fonctions ci-dessous (portée dynamique : elles sont
    # toutes appelées depuis le corps de l'ouvrier).
    $S = @{ udp = $null; comm = ''; version = 1; muet = 0; reqId = (Get-Random -Minimum 1000 -Maximum 1000000); delai = [math]::Max(200, [int]$DelaiMs) }

    # Une requête : GET (0xA0), GETNEXT (0xA1) ou GETBULK (0xA5), sur une ou
    # plusieurs variables. Rend la liste des liaisons variable/valeur, ou $null.
    # La réponse doit porter NOTRE numéro de requête : la réponse tardive d'une
    # requête déjà expirée serait sinon prise pour celle-ci, et le niveau d'un
    # toner se retrouverait sous le nom d'un autre. Trois silences de suite et
    # l'on cesse d'insister : l'imprimante s'est éteinte en cours de lecture.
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
            if (-not $rid -or (_val $rid) -ne $id) { continue }   # réponse à une autre requête
            $S.muet = 0
            # erreur de l'agent (tooBig, noSuchName en v1, genErr…) : rien d'exploitable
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
    # Plusieurs valeurs simples d'une seule requête ; une par une si l'agent la
    # refuse (en v1, une seule variable absente fait échouer toute la requête).
    # Rend oid -> liaison, sans les exceptions (noSuchObject, noSuchInstance).
    function _gets([string[]]$oids) {
        $h = @{}
        $l = _req $oids 0xA0
        if ($l) { foreach ($e in $l) { $h[$e.oid] = $e } }
        elseif ($S.muet -lt 3) { foreach ($o in $oids) { $u = _req @($o) 0xA0; if ($u -and $u.Count) { $h[$u[0].oid] = $u[0] } } }
        foreach ($k in @($h.Keys)) { if ($h[$k].tag -in 0x80, 0x81, 0x82) { $h.Remove($k) } }
        return $h
    }
    # Premier élément d'une colonne (GETNEXT), ou $null.
    function _premier([string]$base) {
        $l = _req @($base) 0xA1
        if ($l -and $l.Count -and $l[0].tag -notin 0x80, 0x81, 0x82 -and $l[0].oid.StartsWith($base + '.')) { return $l[0] }
        return $null
    }
    # Parcours d'une table : GETBULK par paquets de 25 en v2c (repli en GETNEXT
    # si l'équipement l'ignore), GETNEXT seul en v1, qui ne connaît pas GETBULK.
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
                # hors de la table, fin de MIB, ou agent qui tourne en rond
                if ($e.tag -in 0x80, 0x81, 0x82 -or -not $e.oid.StartsWith($prefixe) -or $e.oid -eq $cur) { $fini = $true; break }
                $e.index = $e.oid.Substring($prefixe.Length)
                $res.Add($e); $cur = $e.oid
            }
            if ($fini) { break }
        }
        return , $res
    }
    function _col([string]$base, [int]$max = 60) { $h = @{}; foreach ($e in (_table $base $max)) { $h[$e.index] = $e }; return $h }
    function _el([string]$c, [string]$ix) { if ($col.ContainsKey($c) -and $col[$c].ContainsKey($ix)) { return $col[$c][$ix] }; return $null }

    $r = [ordered]@{
        atteignable = $false; erreur = $null; communauteParDefaut = $false; version = $null
        sysName = ''; modele = ''; serie = ''; pages = $null
        etat = ''; statut = $null; erreurs = @(); codesErreurs = @()
        printerMib = $false; consommables = @(); alertes = @(); duree = 0
    }
    $t0 = [datetime]::UtcNow
    $port = 161; $cible = [string]$Hote
    if ($cible -match '^([^:]+):(\d+)$') { $cible = $Matches[1]; $port = [int]$Matches[2] }
    try {
        $S.udp = [System.Net.Sockets.UdpClient]::new()
        $S.udp.Connect($cible, $port)

        # 1. Qui répond ? SNMPv2c d'abord (il a GETBULK), v1 ensuite ; pour
        #    chaque version, les communautés dans l'ordre reçu. On garde la
        #    première qui fait parler sysDescr.
        $vues = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $comms = [System.Collections.Generic.List[string]]::new()
        foreach ($c in @($Communautes)) { if ($c -and $vues.Add([string]$c)) { $comms.Add([string]$c) } }
        if ($comms.Count -eq 0) { $comms.Add('public') }
        $sysDescr = $null
        :essai foreach ($ver in 1, 0) {
            foreach ($c in $comms) {
                $S.version = $ver; $S.comm = $c; $S.muet = 0
                $d = _req @('1.3.6.1.2.1.1.1.0') 0xA0
                if ($d -and $d.Count -and $d[0].tag -eq 0x04) { $sysDescr = _txt $d[0]; break essai }
            }
        }
        if ($null -eq $sysDescr) { $r.erreur = 'Aucune réponse SNMP (communautés réglées et « public », en v2c puis en v1)'; return $r }
        $r.atteignable = $true
        $r.communauteParDefaut = ($S.comm -ceq 'public')
        $r.version = $(if ($S.version -eq 1) { 'v2c' } else { 'v1' })

        # 2. Grandeurs simples. L'imprimante est d'ordinaire le périphérique n° 1
        #    de la Host-Resources-MIB (vrai sur tout le parc mesuré) ; sinon on
        #    la cherche dans sa propre table.
        $dev = '1'
        $oNom = '1.3.6.1.2.1.1.5.0'
        $g = _gets @($oNom, "1.3.6.1.2.1.25.3.2.1.3.$dev", "1.3.6.1.2.1.43.5.1.1.17.$dev", "1.3.6.1.2.1.43.10.2.1.4.$dev.1",
            "1.3.6.1.2.1.25.3.5.1.1.$dev", "1.3.6.1.2.1.25.3.2.1.5.$dev", "1.3.6.1.2.1.25.3.5.1.2.$dev")
        if (-not $g.ContainsKey("1.3.6.1.2.1.25.3.5.1.1.$dev")) {
            $pi = _premier '1.3.6.1.2.1.25.3.5.1.1'
            if ($pi -and $pi.oid -match '\.(\d+)$' -and $Matches[1] -ne $dev) {
                $dev = $Matches[1]
                $g2 = _gets @("1.3.6.1.2.1.25.3.2.1.3.$dev", "1.3.6.1.2.1.25.3.2.1.5.$dev", "1.3.6.1.2.1.25.3.5.1.2.$dev")
                foreach ($k in $g2.Keys) { $g[$k] = $g2[$k] }
                $g[$pi.oid] = $pi
            }
        }
        $r.sysName = _txt $g[$oNom]
        $descr = _txt $g["1.3.6.1.2.1.25.3.2.1.3.$dev"]
        $modele = if ($descr) { $descr } elseif ($sysDescr -match 'PID:\s*([^,;]+)') { $Matches[1].Trim() } else { (($sysDescr -split ' / |;|,')[0]).Trim() }
        if ($modele.Length -gt 80) { $modele = $modele.Substring(0, 80).TrimEnd() }
        $r.modele = $modele
        $serie = _txt $g["1.3.6.1.2.1.43.5.1.1.17.$dev"]
        if (-not $serie) { $ps = _premier '1.3.6.1.2.1.43.5.1.1.17'; if ($ps) { $serie = _txt $ps } }
        if (-not $serie -and $sysDescr -match 'SN:\s*([^,;]+)') { $serie = $Matches[1].Trim() }
        $r.serie = $serie
        $pg = $g["1.3.6.1.2.1.43.10.2.1.4.$dev.1"]
        if (-not $pg) { $pg = _premier '1.3.6.1.2.1.43.10.2.1.4' }
        $vp = _val $pg
        if ($null -ne $vp -and $vp -ge 0) { $r.pages = [long]$vp }

        # état : hrPrinterStatus (ce que fait l'imprimante) + hrDeviceStatus
        # (sa santé). Mesuré : un Ricoh à qui il manque du papier dans un bac
        # dit « en attente » et « avertissement ».
        $hp = _val $g["1.3.6.1.2.1.25.3.5.1.1.$dev"]
        $hd = _val $g["1.3.6.1.2.1.25.3.2.1.5.$dev"]
        $r.statut = [ordered]@{ imprimante = $hp; peripherique = $hd }
        $txtImpr = @{ 1 = 'autre'; 2 = 'état inconnu'; 3 = 'en attente'; 4 = 'impression en cours'; 5 = 'préchauffage' }
        $txtPerif = @{ 1 = 'état inconnu'; 2 = 'en service'; 3 = 'avertissement'; 4 = 'en test'; 5 = 'en panne' }
        $et = if ($hd -eq 5) { 'en panne' }
              elseif ($hp -in 3, 4, 5) { $txtImpr[[int]$hp] + $(if ($hd -eq 3) { ' · avertissement' } else { '' }) }
              elseif ($null -ne $hd -and $txtPerif.ContainsKey([int]$hd)) { $txtPerif[[int]$hd] }
              else { 'état inconnu' }
        $r.etat = $et.Substring(0, 1).ToUpperInvariant() + $et.Substring(1)

        # erreurs détectées : chaîne de bits, le bit 0 est le poids FORT du
        # premier octet (RFC 2790, complétée par la RFC 3805 jusqu'au bit 14)
        $lib = @('Papier bas', 'Plus de papier', 'Toner bas', 'Plus de toner', 'Porte ouverte', 'Bourrage papier', 'Hors ligne',
            'Intervention requise', "Bac d'entrée absent", 'Bac de sortie absent', 'Consommable absent', 'Bac de sortie presque plein',
            'Bac de sortie plein', "Bac d'entrée vide", 'Maintenance préventive en retard')
        $eb = $g["1.3.6.1.2.1.25.3.5.1.2.$dev"]
        $codes = [System.Collections.Generic.List[int]]::new()
        if ($eb -and $eb.tag -eq 0x04 -and $eb.val -and $eb.val.Length) {
            for ($i = 0; $i -lt [math]::Min($eb.val.Length, 2); $i++) {
                for ($b = 0; $b -lt 8; $b++) {
                    if ($eb.val[$i] -band (0x80 -shr $b)) { $k = $i * 8 + $b; if ($k -lt $lib.Count) { $codes.Add($k) } }
                }
            }
        }
        $r.codesErreurs = $codes.ToArray()
        $r.erreurs = @($codes | ForEach-Object { $lib[$_] })

        # 3. Consommables : toute l'entrée de la table d'un seul parcours
        #    (colonnes 2 à 9, rangées colonne par colonne), puis répartition.
        $col = @{}
        foreach ($e in (_table '1.3.6.1.2.1.43.11.1.1' 400)) {
            $p = $e.index.IndexOf('.')
            if ($p -lt 1) { continue }
            $c = $e.index.Substring(0, $p); $ix = $e.index.Substring($p + 1)
            if (-not $col.ContainsKey($c)) { $col[$c] = @{} }
            $col[$c][$ix] = $e
        }
        $indices = [System.Collections.Generic.List[string]]::new()
        foreach ($c in '6', '5', '9') { if ($col.ContainsKey($c)) { foreach ($k in $col[$c].Keys) { if (-not $indices.Contains($k)) { $indices.Add($k) } } } }
        $r.printerMib = [bool]($indices.Count -or $null -ne $hp)
        $couleurs = @{}
        if ($col.ContainsKey('3')) { foreach ($e in (_table '1.3.6.1.2.1.43.12.1.1.4' 40)) { $couleurs[$e.index] = (_txt $e) } }
        $types = @{
            1 = 'Autre'; 2 = 'Inconnu'; 3 = 'Toner'; 4 = 'Bac de récupération du toner'; 5 = 'Encre'; 6 = "Cartouche d'encre"; 7 = 'Ruban encreur'
            8 = "Bac de récupération de l'encre"; 9 = 'Tambour'; 10 = 'Développeur'; 11 = 'Huile de fusion'; 12 = 'Cire solide'; 13 = 'Ruban de cire'
            14 = 'Cire usagée'; 15 = 'Unité de fusion'; 16 = 'Fil corona'; 17 = "Mèche d'huile de fusion"; 18 = 'Unité de nettoyage'
            19 = 'Tampon de nettoyage du four'; 20 = 'Unité de transfert'; 21 = 'Cartouche de toner'; 22 = 'Huileur de fusion'; 23 = 'Eau'
            24 = 'Eau usagée'; 25 = 'Additif de collage'; 26 = 'Papier usagé'; 27 = 'Reliure'; 28 = 'Cerclage'; 29 = "Fil d'agrafage"
            30 = 'Film rétractable'; 31 = 'Emballage papier'; 32 = 'Agrafes'; 33 = 'Intercalaires'; 34 = 'Couvertures'; 35 = 'Toner mat'; 36 = 'Encre mate'
        }
        # types qui SE REMPLISSENT : toner, encre, cire, eau et papier usagés
        $typesRecus = @(4, 8, 14, 24, 26)
        $liste = [System.Collections.Generic.List[object]]::new()
        foreach ($ix in @($indices | Sort-Object { [int](($_ -split '\.')[0]) }, { [int](($_ -split '\.')[-1]) })) {
            $classe = _val (_el '4' $ix); $type = _val (_el '5' $ix); $desc = _txt (_el '6' $ix)
            $unite = _val (_el '7' $ix); $max = _val (_el '8' $ix); $niv = _val (_el '9' $ix); $ci = _val (_el '3' $ix)
            # Pourcentage de ce qui RESTE (consommable) ou de la place qui reste
            # (réceptacle). Capacité inconnue ou nulle : pas de pourcentage — sauf
            # si l'unité est déjà le pour cent.
            $pct = $null
            if ($null -ne $niv -and $niv -ge 0) {
                if ($null -ne $max -and $max -gt 0) { $pct = [int][math]::Round([math]::Min(100.0, [double]$niv * 100.0 / [double]$max)) }
                elseif ($unite -eq 19 -and $niv -le 100) { $pct = [int]$niv }
            }
            # La classe tranche ; à défaut, le type (toner usagé, encre usagée…)
            $recepteur = if ($null -ne $classe) { ($classe -eq 4) } else { ($null -ne $type -and [int]$type -in $typesRecus) }
            $cv = ''
            if ($null -ne $ci -and $ci -gt 0) { $cle = (($ix -split '\.')[0]) + '.' + $ci; if ($couleurs.ContainsKey($cle)) { $cv = $couleurs[$cle] } }
            $teinte = _teinte $cv
            if (-not $teinte) { $teinte = _teinte $desc }
            $typeFr = if ($null -ne $type -and $types.ContainsKey([int]$type)) { $types[[int]$type] } else { 'Consommable' }
            $nom = if ($desc) { $desc } else { $typeFr + $(if ($teinte) { ' ' + $teinte } else { '' }) }
            if ($nom.Length -gt 80) { $nom = $nom.Substring(0, 79).TrimEnd() + [char]0x2026 }
            # seuils par défaut (15 % / 2 %) ; Get-ResumeImprimante applique ceux de la configuration
            $etat = if ($null -ne $pct) { if ($pct -le 2) { 'vide' } elseif ($pct -le 15) { 'bas' } else { 'ok' } }
                    elseif ($niv -eq -3) { 'ok' }   # « il en reste » : quantité inconnue, mais pas vide
                    else { 'inconnu' }
            $liste.Add([ordered]@{ index = $ix; nom = $nom; type = $typeFr; recepteur = [bool]$recepteur; pct = $pct; niveau = $niv; max = $max; unite = $unite; couleur = $teinte; etat = $etat })
        }
        # 3 bis. Les Brother ne chiffrent pas leurs toners ni leurs encres dans la Printer-MIB (niveau -3, « il en reste ») : ils
        #    les donnent dans leur branche à eux (brInfoMaintenance), une suite d'enregistrements [code, 0x01, longueur, valeur]
        #    close par 0xFF. Deux familles de codes pour noir, cyan, magenta, jaune : 0x81 à 0x84, en pour cent (ADRIA, 16/12),
        #    et 0x6F à 0x72, en centièmes de pour cent (lot 280, 17/12, cinq Brother de la Fondation). Elles sont égales sur la jet
        #    d'encre MFC-J6955DW ; sur la laser HL-L5100DN, 0x81 dit 80 et 0x6F 72,00 — l'imprimante écrit elle-même 80
        #    (« % of Life Remaining(Toner) », /etc/mnt_info.csv, lu le 23/12). 0x81 d'abord, donc, et 0x6F à défaut. Une seule
        #    requête de plus, et seulement quand un toner reste sans chiffre.
        $teinteBrother = @{ noir = @(0x81, 0x6F); cyan = @(0x82, 0x70); magenta = @(0x83, 0x71); jaune = @(0x84, 0x72) }
        $typesColorant = @('Toner', 'Encre', "Cartouche d'encre", 'Cartouche de toner')
        $sansChiffre = @($liste | Where-Object { $null -eq $_.pct -and -not $_.recepteur -and $_.type -in $typesColorant -and $teinteBrother.ContainsKey([string]$_.couleur) })
        if ($sansChiffre.Count -and ($modele -match '(?i)brother' -or $sysDescr -match '(?i)brother')) {
            $oBr = '1.3.6.1.4.1.2435.2.3.9.4.2.1.5.5.8.0'
            $eBr = (_gets @($oBr))[$oBr]
            $bv = @{}
            if ($eBr -and $eBr.tag -eq 0x04 -and $eBr.val) {
                $o = $eBr.val; $p = 0
                while ($p + 3 -le $o.Length -and $o[$p] -ne 0xFF) {
                    $n = [int]$o[$p + 2]
                    if ($n -lt 1 -or $n -gt 4 -or $p + 3 + $n -gt $o.Length) { break }
                    $v = [long]0; for ($i = 0; $i -lt $n; $i++) { $v = ($v -shl 8) -bor [long]$o[$p + 3 + $i] }
                    $bv[[int]$o[$p]] = $v
                    $p += 3 + $n
                }
            }
            foreach ($c in $sansChiffre) {
                $kPct = [int]$teinteBrother[[string]$c.couleur][0]; $kCent = [int]$teinteBrother[[string]$c.couleur][1]
                $pctBr = $null
                if ($bv.ContainsKey($kPct) -and $bv[$kPct] -ge 0 -and $bv[$kPct] -le 100) { $pctBr = [int]$bv[$kPct] }
                elseif ($bv.ContainsKey($kCent) -and $bv[$kCent] -ge 0 -and $bv[$kCent] -le 10000) { $pctBr = [int][math]::Round($bv[$kCent] / 100.0) }
                if ($null -eq $pctBr) { continue }
                $c.pct = $pctBr
                $c.etat = if ($c.pct -le 2) { 'vide' } elseif ($c.pct -le 15) { 'bas' } else { 'ok' }
            }
        }
        $r.consommables = $liste.ToArray()

        # 4. Messages d'alerte de l'imprimante. La gravité « autre » porte des
        #    informations, pas des alertes (mesuré : « Mode économie d'énergie »
        #    sur les Ricoh) ; une description vide est remplacée par le libellé
        #    du code d'alerte (mesuré : une HP ENVY sans papier n'écrit rien).
        $sev = _col '1.3.6.1.2.1.43.18.1.1.2'
        $cod = _col '1.3.6.1.2.1.43.18.1.1.7'
        $des = _col '1.3.6.1.2.1.43.18.1.1.8'
        $libCode = @{
            3 = 'Capot ouvert'; 5 = 'Verrou ouvert'; 8 = 'Bourrage'; 9 = 'Élément manquant'; 10 = 'Élément en fin de vie'; 11 = 'Élément en fin de vie dépassée'
            12 = 'Consommable presque vide'; 13 = 'Consommable vide'; 14 = 'Bac presque plein'; 15 = 'Bac plein'; 22 = 'Élément hors ligne'
            29 = 'Panne réparable'; 30 = 'Panne'; 33 = 'Panne de moteur'; 36 = 'Surchauffe'; 501 = 'Porte ouverte'; 801 = "Bac d'entrée absent"
            807 = 'Papier bas dans un bac'; 808 = 'Plus de papier dans un bac'; 809 = 'Changement de papier demandé'; 810 = 'Alimentation manuelle demandée'
            813 = 'Format de papier indisponible'; 901 = 'Bac de sortie absent'; 902 = 'Bac de sortie presque plein'; 903 = 'Bac de sortie plein'
            1101 = 'Plus de toner'; 1102 = "Plus d'encre"; 1104 = 'Toner presque vide'; 1105 = 'Encre presque vide'
            1107 = 'Bac de récupération du toner presque plein'; 1108 = "Bac de récupération de l'encre presque plein"
            1109 = 'Bac de récupération du toner plein'; 1110 = "Bac de récupération de l'encre plein"; 1111 = 'Tambour en fin de vie'
            1112 = 'Tambour usé'; 1115 = 'Cartouche de toner absente'
        }
        $al = [System.Collections.Generic.List[object]]::new()
        $ixA = [System.Collections.Generic.List[string]]::new()
        foreach ($h in $des, $cod) { foreach ($k in $h.Keys) { if (-not $ixA.Contains($k)) { $ixA.Add($k) } } }
        foreach ($k in $ixA) {
            $gv = if ($sev.ContainsKey($k)) { _val $sev[$k] } else { $null }
            if ($gv -eq 1) { continue }
            $t = if ($des.ContainsKey($k)) { _txt $des[$k] } else { '' }
            # « Pas de papier : Magasin 4 {13500} » : le code interne entre accolades n'aide personne
            $t = ($t -replace '\s*\{\d+\}\s*$', '').Trim()
            if (-not $t -and $cod.ContainsKey($k)) { $cv2 = _val $cod[$k]; if ($null -ne $cv2 -and $libCode.ContainsKey([int]$cv2)) { $t = $libCode[[int]$cv2] } }
            if (-not $t) { continue }
            $al.Add(@{ t = $t; g = $(if ($gv -eq 3) { 0 } else { 1 }) })
        }
        $r.alertes = @($al | Sort-Object { $_.g } | ForEach-Object { $_.t } | Select-Object -Unique | Select-Object -First 10)
    }
    catch { $r.erreur = ($_.Exception.Message -replace '\r?\n', ' ') }
    finally {
        try { if ($S.udp) { $S.udp.Close() } } catch {}
        $r.duree = [int]([datetime]::UtcNow - $t0).TotalMilliseconds
    }
    return $r
}

# --------------------------------------------- exploitation d'une lecture

# Date relue du magasin : ConvertFrom-Json rend des [datetime], pas des
# chaînes — et un [string] de date passe par le format invariant (voir
# ConvertTo-DateLue dans Collecte.ps1, dont ceci est le jumeau autonome).
function Get-DateImprimante {
    param($Valeur)
    if ($null -eq $Valeur) { return $null }
    if ($Valeur -is [datetime]) { return [datetime]$Valeur }
    if ($Valeur -is [datetimeoffset]) { return ([datetimeoffset]$Valeur).LocalDateTime }
    $s = [string]$Valeur
    if (-not $s) { return $null }
    $o = [datetimeoffset]::MinValue
    if ([datetimeoffset]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$o)) { return $o.LocalDateTime }
    return $null
}

# Seuils de la section « imprimantes » de la configuration (accepte la
# configuration entière ou la seule section), avec leurs valeurs par défaut.
function Get-SeuilsImprimante {
    param($Config)
    Set-StrictMode -Off
    $s = $null
    if ($Config) {
        if ($Config -is [System.Collections.IDictionary]) { if ($Config.Contains('imprimantes')) { $s = $Config['imprimantes'] } else { $s = $Config } }
        elseif ($Config.PSObject.Properties.Name -contains 'imprimantes') { $s = $Config.imprimantes }
        else { $s = $Config }
    }
    $bas = 15; $vide = 2
    if ($s -and $null -ne $s.seuilBasPct) { $bas = [int]$s.seuilBasPct }
    if ($s -and $null -ne $s.seuilVidePct) { $vide = [int]$s.seuilVidePct }
    return @{ bas = $bas; vide = $vide }
}

# État d'un consommable : 'ok' | 'bas' | 'vide' | 'inconnu'. Pour un
# réceptacle, le pourcentage est la place qui reste : « bas » se dit alors
# « presque plein » et « vide », « plein » (l'interface choisit les mots).
function Get-EtatConsommable {
    param($Pct, $Niveau, [int]$SeuilBas = 15, [int]$SeuilVide = 2)
    if ($null -ne $Pct) {
        if ([int]$Pct -le $SeuilVide) { return 'vide' }
        if ([int]$Pct -le $SeuilBas) { return 'bas' }
        return 'ok'
    }
    if ($null -ne $Niveau -and [long]$Niveau -eq -3) { return 'ok' }
    return 'inconnu'
}

# Résumé compact posé sur l'enregistrement ($rec.imprimante) : ce que la fiche,
# le tableau Machines et la carte « à commander » affichent. Le détail brut
# (niveau, capacité, unité) n'y va pas : servi 107 fois dans /api/machines,
# il n'apprendrait rien de plus que le pourcentage. Rend $null si la lecture
# n'a pas abouti.
function Get-ResumeImprimante {
    param([Parameter(Mandatory)][AllowNull()]$Lecture, $Config, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not $Lecture -or -not $Lecture.atteignable) { return $null }
    $s = Get-SeuilsImprimante $Config
    $cons = [System.Collections.Generic.List[object]]::new()
    foreach ($c in @($Lecture.consommables)) {
        if (-not $c) { continue }
        $pct = if ($null -ne $c.pct) { [int]$c.pct } else { $null }
        $cons.Add([ordered]@{
                index = [string]$c.index; nom = [string]$c.nom; type = [string]$c.type; recepteur = [bool]$c.recepteur
                pct = $pct; couleur = $c.couleur
                etat = (Get-EtatConsommable -Pct $pct -Niveau $c.niveau -SeuilBas $s.bas -SeuilVide $s.vide)
            })
    }
    # le plus bas, réceptacles compris : un bac de récupération presque plein
    # est aussi urgent qu'un toner presque vide
    $connus = @($cons | Where-Object { $null -ne $_.pct } | Sort-Object { [int]$_.pct })
    $plusBas = $null
    if ($connus.Count) {
        $b = $connus[0]
        $plusBas = [ordered]@{ nom = $b.nom; pct = [int]$b.pct; etat = $b.etat; couleur = $b.couleur; recepteur = [bool]$b.recepteur }
    }
    return [ordered]@{
        modele = [string]$Lecture.modele; serie = [string]$Lecture.serie
        pages = $(if ($null -ne $Lecture.pages) { [long]$Lecture.pages } else { $null })
        etat = [string]$Lecture.etat
        erreurs = @($Lecture.erreurs | Where-Object { $_ })
        codesErreurs = @($Lecture.codesErreurs | ForEach-Object { [int]$_ })
        alertes = @($Lecture.alertes | Where-Object { $_ } | Select-Object -First 5)
        plusBas = $plusBas
        nbBas = @($cons | Where-Object { $_.etat -in 'bas', 'vide' }).Count
        consommables = $cons.ToArray()
        printerMib = [bool]$Lecture.printerMib
        communauteParDefaut = [bool]$Lecture.communauteParDefaut
        version = [string]$Lecture.version
        lu = $Maintenant.ToString('o')
    }
}

# Alertes d'une imprimante, au format de Get-AlertesPorts : @{ slug; gravite;
# raison; valeur }, lues ensuite par Get-AlertesMachine ($rec.alertesImprimante).
#   - consommable VIDE (≤ seuilVidePct), ou réceptacle PLEIN : alerte ;
#   - erreur qui arrête l'impression (bourrage, porte ouverte, plus de papier,
#     plus de toner, intervention requise) : alerte ;
#   - consommable seulement BAS : RIEN. C'est une liste « à commander », pas une
#     panne : 107 imprimantes qui sonnent à 15 % noieraient les vraies pannes.
function Get-AlertesImprimante {
    param($Resume, $Config)
    Set-StrictMode -Off
    $res = [System.Collections.Generic.List[object]]::new()
    if (-not $Resume -or -not $Resume.lu) { return $res.ToArray() }
    $s = Get-SeuilsImprimante $Config
    $tonerVide = $false
    foreach ($c in @($Resume.consommables)) {
        if (-not $c -or $null -eq $c.pct) { continue }
        $pct = [int]$c.pct
        if ($pct -gt $s.vide) { continue }
        $slug = 'conso-' + (([string]$c.index) -replace '[^A-Za-z0-9]', '-')
        if ($c.recepteur) { $raison = "$($c.nom) plein ($pct % de place restante) — à remplacer" }
        # (lot 280) une pièce d'usure (tambour, unité de fusion…) ne se « vide » pas : sa durée de vie est épuisée
        elseif ([string]$c.type -in $script:IMPR_TYPES_USURE) { $raison = "$($c.nom) en fin de vie ($pct %) — à remplacer" }
        else { $raison = "$($c.nom) vide ($pct %) — à remplacer"; $tonerVide = $true }
        $res.Add(@{ slug = $slug; gravite = 'alerte'; raison = $raison; valeur = $pct })
    }
    # Les mots de l'imprimante en complément : « Pas de papier : Magasin 4 »
    # dit à la personne sur place OÙ intervenir.
    $sesMots = @($Resume.alertes | Where-Object { $_ } | Select-Object -First 2)
    $detail = if ($sesMots.Count) { ' — l''imprimante signale : « ' + ($sesMots -join ' », « ') + ' »' } else { '' }
    $libelles = @{ 1 = 'Plus de papier'; 3 = 'Plus de toner'; 4 = 'Porte ouverte'; 5 = 'Bourrage papier'; 7 = 'Intervention requise' }
    foreach ($code in @($Resume.codesErreurs)) {
        if ($null -eq $code) { continue }
        $k = [int]$code
        if ($k -notin $script:IMPR_ERREURS_BLOQUANTES) { continue }
        # « plus de toner » double l'alerte du consommable vide, plus précise
        if ($k -eq 3 -and $tonerVide) { continue }
        $res.Add(@{ slug = 'impr-' + $script:IMPR_SLUG_ERREUR[$k]; gravite = 'alerte'; raison = $libelles[$k] + $detail; valeur = $k })
    }
    return $res.ToArray()
}

# Ordre d'essai des communautés : celle qui a répondu la dernière fois
# d'abord. Presque tout le parc répond à « public » et pas à la communauté de
# la configuration : sans cela, chaque lecture commençait par attendre en vain
# la réponse à la mauvaise communauté.
function Get-CommunautesImprimante {
    # (lot 155) -Autres : les autres communautés réglées dans la page, essayées après la première
    param($Enreg, [string]$Communaute, [string[]]$Autres = @())
    Set-StrictMode -Off
    $l = [System.Collections.Generic.List[string]]::new()
    $public = $false
    if ($Enreg -and $Enreg.imprimante -and $Enreg.imprimante.lu -and $Enreg.imprimante.communauteParDefaut) { $public = $true }
    $reglees = @(@($Communaute) + @($Autres))
    foreach ($c in $(if ($public) { @('public') + $reglees } else { $reglees + @('public') })) {
        if ($c -and -not $l.Contains([string]$c)) { $l.Add([string]$c) }
    }
    return $l.ToArray()
}

# Pose une lecture sur l'enregistrement d'une imprimante : résumé
# (imprimante) et alertes (alertesImprimante). Rend les valeurs d'historique
# à écrire (@{ 20 = pages; 21 = plus bas % }) ou $null.
# Une lecture manquée (imprimante éteinte entre le ping et la lecture, SNMP
# lent) n'efface pas ce qu'on savait : un toner ne se vide pas pendant que
# l'imprimante dort. On garde le dernier résumé, daté, avec la trace de
# l'échec, et on ne l'oublie qu'après -OublierApresHeures sans lecture réussie.
# (lot 142, « faudrait avoir le graph de chaque consommable, pas juste le plus
# bas ») les niveaux de CHAQUE consommable chiffré, pour l'historique (colonne
# 23) : « Noir=95|Cyan=83|Magenta=91|Jaune=45|Tambour noir=70 ». Un toner ou une
# encre se nomme par sa couleur ; le reste par son type, et sa couleur s'il en a
# une. Sans « ; | = » (séparateurs du fichier), 40 caractères, 12 au plus ; deux
# noms égaux deviennent « … 2 ». Rend '' s'il n'y a aucun niveau chiffré.
function Get-NiveauxConsommables {
    param($Consommables)
    Set-StrictMode -Off
    $vus = @{}
    $bouts = [System.Collections.Generic.List[string]]::new()
    foreach ($c in @($Consommables)) {
        if (-not $c -or $null -eq $c.pct) { continue }
        if ($bouts.Count -ge 12) { break }
        $teinte = [string]$c.couleur; $type = [string]$c.type
        $nom = if ($teinte -and ($type -match '^(Toner|Cartouche de toner|Encre|Cartouche d.encre|Toner mat|Encre mate)$' -or -not $type -or $type -eq 'Consommable')) {
            $teinte.Substring(0, 1).ToUpperInvariant() + $teinte.Substring(1)
        } elseif ($type -and $type -ne 'Consommable') { $type + $(if ($teinte) { ' ' + $teinte } else { '' }) }
        else { [string]$c.nom }
        $nom = (($nom -replace '[;|=\r\n\t]', ' ') -replace '\s+', ' ').Trim()
        if (-not $nom) { $nom = 'Consommable' }
        if ($nom.Length -gt 40) { $nom = $nom.Substring(0, 40).TrimEnd() }
        $base = $nom; $k = 1
        while ($vus.ContainsKey($nom.ToLowerInvariant())) { $k++; $nom = "$base $k" }
        $vus[$nom.ToLowerInvariant()] = $true
        $bouts.Add("$nom=$([int]$c.pct)")
    }
    return ($bouts -join '|')
}

function Update-ImprimanteEnreg {
    param([Parameter(Mandatory)]$Enreg, [AllowNull()]$Lecture, $Config, [datetime]$Maintenant = (Get-Date), [int]$OublierApresHeures = 24)
    Set-StrictMode -Off
    $res = Get-ResumeImprimante -Lecture $Lecture -Config $Config -Maintenant $Maintenant
    if ($res) {
        $Enreg.imprimante = $res
        $Enreg.alertesImprimante = @(Get-AlertesImprimante -Resume $res -Config $Config)
        # Une imprimante sans nom (pas d'entrée DNS) prend celui qu'elle se donne
        # — s'il ressemble à un nom d'hôte : « IM0803 » oui, « IM C3010 » non
        # (c'est le modèle, que trois Ricoh partagent).
        $sn = [string]$Lecture.sysName
        if ($sn -and -not $Enreg.nom -and -not $Enreg.nomManuel -and $sn -notmatch '\s' -and
            -not ([string]$res.modele).ToLowerInvariant().Contains($sn.ToLowerInvariant())) { $Enreg.nom = $sn }
        $h = @{}
        if ($null -ne $res.pages) { $h[$script:IMPR_COL_PAGES] = [long]$res.pages }
        if ($res.plusBas) { $h[$script:IMPR_COL_PLUS_BAS] = [int]$res.plusBas.pct }
        $tous = Get-NiveauxConsommables -Consommables $res.consommables
        if ($tous) { $h[$script:IMPR_COL_TOUS] = $tous }
        if ($h.Count) { return $h }
        return $null
    }
    $msg = if ($Lecture -and $Lecture.erreur) { [string]$Lecture.erreur } elseif (-not $Lecture) { 'Délai dépassé' } else { 'Lecture impossible' }
    $echec = [ordered]@{ quand = $Maintenant.ToString('o'); erreur = $msg }
    $prec = if ($Enreg.Contains('imprimante')) { $Enreg.imprimante } else { $null }
    $luPrec = if ($prec) { Get-DateImprimante $prec.lu } else { $null }
    if ($null -ne $luPrec -and ($Maintenant - $luPrec).TotalHours -lt $OublierApresHeures) {
        # on garde les niveaux connus, en notant l'échec (relu du disque, le
        # résumé est un PSCustomObject : Add-Member, pas une affectation)
        if ($prec -is [System.Collections.IDictionary]) { $prec['echec'] = $echec }
        else { $prec | Add-Member -NotePropertyName echec -NotePropertyValue $echec -Force }
        return $null
    }
    # jamais lue, ou trop ancienne : seule reste la trace de l'échec, pour que la
    # fiche dise « ne répond pas en SNMP » plutôt que « pas encore lue »
    $Enreg.imprimante = [ordered]@{ lu = $null; echec = $echec; consommables = @(); nbBas = 0; plusBas = $null }
    if ($Enreg.Contains('alertesImprimante')) { $Enreg.Remove('alertesImprimante') }
    return $null
}

# Ménage : une machine qui n'est plus classée imprimante perd ses relevés et
# ses alertes d'imprimante ; une imprimante que l'on ne lit plus depuis
# -OublierApresHeures (injoignable, donc plus interrogée) aussi — sans cela,
# la carte « à commander » listerait le toner d'une imprimante retirée.
# Rend le nombre d'enregistrements nettoyés.
function Clear-ImprimanteObsolete {
    param([Parameter(Mandatory)]$Hotes, [datetime]$Maintenant = (Get-Date), [int]$OublierApresHeures = 24)
    Set-StrictMode -Off
    $n = 0
    $valeurs = if ($Hotes -is [System.Collections.IDictionary]) { @($Hotes.Values) } else { @($Hotes) }
    foreach ($h in $valeurs) {
        if (-not ($h -is [System.Collections.IDictionary])) { continue }
        if (-not $h.Contains('imprimante') -and -not $h.Contains('alertesImprimante')) { continue }
        $oublier = ([string]$h.type -ne 'Imprimante')
        if (-not $oublier -and $h.imprimante) {
            $ref = if ($h.imprimante.lu) { Get-DateImprimante $h.imprimante.lu } elseif ($h.imprimante.echec) { Get-DateImprimante $h.imprimante.echec.quand } else { $null }
            $oublier = ($null -eq $ref -or ($Maintenant - $ref).TotalHours -ge $OublierApresHeures)
        }
        if ($oublier) {
            if ($h.Contains('imprimante')) { $h.Remove('imprimante') }
            if ($h.Contains('alertesImprimante')) { $h.Remove('alertesImprimante') }
            $n++
        }
    }
    return $n
}

# Consommables à commander, tout le parc : chaque consommable sous le seuil
# « bas » (vides compris), le plus bas d'abord. Les imprimantes NON surveillées
# en font partie : la commande de toner concerne tout le parc, même là où l'on
# ne veut pas d'alerte.
function Get-ConsommablesACommander {
    param([Parameter(Mandatory)]$Hotes, $Config)
    Set-StrictMode -Off
    $s = Get-SeuilsImprimante $Config
    $liste = [System.Collections.Generic.List[object]]::new()
    $valeurs = if ($Hotes -is [System.Collections.IDictionary]) { @($Hotes.Values) } else { @($Hotes) }
    foreach ($h in $valeurs) {
        # une machine reclassée garde son relevé jusqu'au prochain ménage : on ne la liste plus
        if (-not $h -or [string]$h.type -ne 'Imprimante') { continue }
        $im = $h.imprimante
        if (-not $im -or -not $im.lu) { continue }
        $nomI = if ($h.nom) { ([string]$h.nom -split '\.')[0] } elseif ($h.nomDocumente) { [string]$h.nomDocumente } else { [string]$h.ip }
        foreach ($c in @($im.consommables)) {
            if (-not $c -or $null -eq $c.pct) { continue }
            $pct = [int]$c.pct
            if ($pct -gt $s.bas) { continue }
            $liste.Add([ordered]@{
                    ip = [string]$h.ip; nom = $nomI; site = [string]$h.site; modele = [string]$im.modele
                    consommable = [string]$c.nom; type = [string]$c.type; couleur = $c.couleur; recepteur = [bool]$c.recepteur
                    pct = $pct; etat = $(if ($pct -le $s.vide) { 'vide' } else { 'bas' })
                })
        }
    }
    # à égalité de niveau, par site puis par imprimante : un ordre stable,
    # sinon la carte d'accueil se réordonnerait à chaque battement
    return @($liste | Sort-Object @{ Expression = { $_.pct } }, @{ Expression = { $_.site } }, @{ Expression = { $_.nom } }, @{ Expression = { $_.consommable } })
}

# Bloc publié dans l'état (/api/etat) pour la carte d'accueil : les -Max
# premiers à commander, et les totaux qui disent ce que la liste ne montre pas.
function Get-EtatConsommables {
    param([Parameter(Mandatory)]$Hotes, $Config, [int]$Max = 15)
    Set-StrictMode -Off
    $tous = @(Get-ConsommablesACommander -Hotes $Hotes -Config $Config)
    $lues = 0; $muettes = 0
    $valeurs = if ($Hotes -is [System.Collections.IDictionary]) { @($Hotes.Values) } else { @($Hotes) }
    foreach ($h in $valeurs) {
        if (-not $h -or [string]$h.type -ne 'Imprimante' -or -not $h.imprimante) { continue }
        if ($h.imprimante.lu) { $lues++ } elseif ($h.imprimante.echec) { $muettes++ }
    }
    return [ordered]@{
        total = $tous.Count
        vides = @($tous | Where-Object { $_.etat -eq 'vide' }).Count
        imprimantes = $lues
        # (lot 146) combien d'imprimantes ont au moins un consommable à commander (le rond « Imprimantes à commander »)
        imprimantesBas = @($tous | ForEach-Object { $_.ip } | Select-Object -Unique).Count
        imprimantesVides = @($tous | Where-Object { $_.etat -eq 'vide' } | ForEach-Object { $_.ip } | Select-Object -Unique).Count
        muettes = $muettes
        liste = @($tous | Select-Object -First $Max)
    }
}
