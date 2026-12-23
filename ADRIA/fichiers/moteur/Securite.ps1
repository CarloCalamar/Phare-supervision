# Securite.ps1 — les failles connues du parc (03/11/2026).
#
#   - Logiciels des postes, lus dans GLPI (Glpi.ps1), comparés à une table de
#     versions sûres : Office hors support, WinRAR et 7-Zip à failles exploitées,
#     TeamViewer, VLC, Java, navigateurs en retard sur le reste du parc.
#   - Veille du CERT-FR (avis et alertes, chacun publié aussi en JSON) rapprochée
#     de ce que Phare connaît du parc, et catalogue KEV de la CISA (failles
#     exploitées, et par des rançongiciels). Lecture seule de sites publics : rien
#     du parc ne part.
#   - Versions de l'infrastructure lues SANS COMPTE : console iLO (/xmldata),
#     ESXi et vCenter (contenu de service de l'API vSphere), FortiGate en SNMP.
#   - SMBv1 encore accepté (une négociation seule : Sondes.ps1).
#
# Les ouvriers (veille, versions) sont autonomes : ils tournent dans la piscine
# de Phare, sans les fonctions de ce fichier.
#Requires -Version 7.2

# ---------------------------------------------------------------- logiciels ---
# id : clé du filtre « Machines » (sec-l-<id>) ; recherche : texte cherché dans les
# noms de logiciels de GLPI ; motif : le nom exact retenu (les mises à jour KB et
# les modules de langue d'Office sont des « logiciels » distincts dans GLPI).
# Un logiciel est touché si : fin (hors support), min (version antérieure),
# retard (majeure en retard de plus de N sur la plus récente DU PARC), presence.
$script:REGLES_LOGICIELS = @(
    @{ id = 'office2016'; recherche = 'Office'; motif = '^Microsoft Office (Standard|Professionnel|Professional|Famille|Home|Entreprise|Enterprise)\b[^(]*\b2016( - [a-z]{2}-[a-z]{2})?$'
       libelle = 'Office 2016'; gravite = 'alerte'; fin = '2025-10-14'; raison = 'hors support depuis le 14/10/2025 : plus aucun correctif de sécurité' }
    @{ id = 'office2019'; recherche = 'Office'; motif = '^Microsoft Office (Standard|Professionnel|Professional|Famille|Home|Entreprise|Enterprise)\b[^(]*\b2019( - [a-z]{2}-[a-z]{2})?$'
       libelle = 'Office 2019'; gravite = 'alerte'; fin = '2025-10-14'; raison = 'hors support depuis le 14/10/2025 : plus aucun correctif de sécurité' }
    @{ id = 'office2021'; recherche = 'Office'; motif = '^Microsoft Office (LTSC )?(Standard|Professionnel|Professional|Famille|Home|Entreprise|Enterprise)\b[^(]*\b2021( - [a-z]{2}-[a-z]{2})?$'
       libelle = 'Office 2021'; gravite = 'alerte'; fin = '2026-10-13'; raison = 'hors support depuis le 13/10/2026 : plus aucun correctif de sécurité' }
    @{ id = 'winrar'; recherche = 'WinRAR'; motif = '^WinRAR\b'; libelle = 'WinRAR'; gravite = 'critique'; min = '7.13'; exploitee = $true
       cves = 'CVE-2023-38831, CVE-2025-8088'; raison = 'failles exploitées par des attaquants, corrigées en 7.13' }
    @{ id = '7zip'; recherche = '7-Zip'; motif = '^7-Zip\b'; libelle = '7-Zip'; gravite = 'alerte'; min = '25.00'
       cves = 'CVE-2025-0411, CVE-2025-11001'; raison = 'failles corrigées en 24.09 et 25.00' }
    @{ id = 'teamviewer'; recherche = 'TeamViewer'; motif = '^TeamViewer\b'; libelle = 'TeamViewer'; gravite = 'alerte'; min = '15.58.4'
       cves = 'CVE-2024-7479, CVE-2024-7481'; raison = 'élévation de privilèges sur le poste, corrigée en 15.58.4' }
    @{ id = 'vlc'; recherche = 'VLC'; motif = '^VLC media player'; libelle = 'VLC'; gravite = 'alerte'; min = '3.0.21'
       cves = 'CVE-2024-46461'; raison = 'faille corrigée en 3.0.21' }
    @{ id = 'java8'; recherche = 'Java'; motif = '^Java 8 Update'; libelle = 'Java 8'; gravite = 'alerte'; min = '8.0.4010'
       raison = "Java 8 d'avant 2024 : des dizaines de failles corrigées depuis" }
    @{ id = 'firefox'; recherche = 'Firefox'; motif = '^Mozilla Firefox(?! ESR)'; libelle = 'Firefox'; gravite = 'alerte'; retard = 2; unique = $true
       raison = 'en retard sur le reste du parc : la mise à jour automatique ne passe pas' }
    @{ id = 'chrome'; recherche = 'Chrome'; motif = '^Google Chrome$'; libelle = 'Chrome'; gravite = 'alerte'; retard = 2; unique = $true
       raison = 'en retard sur le reste du parc : la mise à jour automatique ne passe pas' }
    @{ id = 'acrobat'; recherche = 'Acrobat'; motif = '^Adobe Acrobat'; libelle = 'Acrobat'; gravite = 'alerte'; retard = 0
       raison = "une version plus récente a été publiée" }
    @{ id = 'edge'; recherche = 'Edge'; motif = '^Microsoft Edge$'; libelle = 'Edge'; gravite = 'alerte'; retard = 2; unique = $true
       raison = 'en retard sur le reste du parc : la mise à jour automatique ne passe pas' }
    @{ id = 'anydesk'; recherche = 'AnyDesk'; motif = '^AnyDesk\b'; libelle = 'AnyDesk'; gravite = 'info'; presence = $true
       raison = 'outil de prise en main à distance, à côté de TeamViewer : voulu ?' }
    # versions SUIVIES sans jugement propre : la veille du CERT-FR les compare à ses avis
    @{ id = 'firefoxesr'; motif = '^Mozilla Firefox ESR'; suivi = $true }
    @{ id = 'thunderbird'; motif = '^Mozilla Thunderbird'; suivi = $true; unique = $true }
    @{ id = 'kaspersky'; motif = '^Kaspersky Endpoint Security'; suivi = $true }
    @{ id = 'forticlient'; motif = '^FortiClient'; suivi = $true }
    @{ id = 'keepass'; motif = '^KeePass'; suivi = $true }
    @{ id = 'notepadpp'; motif = '^Notepad\+\+'; suivi = $true }
)

# a < b : -1 ; a = b : 0 ; a > b : 1 — sur les nombres de la chaîne (« 6.10.0 », « 8.0.1910.12 »)
function Compare-VersionPhare {
    param([string]$A, [string]$B)
    $pa = @([regex]::Matches([string]$A, '\d+') | ForEach-Object { [long]$_.Value })
    $pb = @([regex]::Matches([string]$B, '\d+') | ForEach-Object { [long]$_.Value })
    $n = [math]::Max($pa.Count, $pb.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $x = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
        $y = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
        if ($x -lt $y) { return -1 }
        if ($x -gt $y) { return 1 }
    }
    return 0
}

# (ADRIA, 23/12, « il ne faut plus de fausse alerte ») CE QUI EST VRAIMENT INSTALLÉ. GLPI range sous le même nom le programme
# (lu dans le registre : architecture i586 ou x86_64) et le paquet Windows qui l'accompagne (neutral, x64, x86), dont la version
# ne suit pas les mises à jour : « Edge 153 » sur un PC dont Edge est en 159, « Acrobat 26.0.0.1 » à côté de la 26.003.22210.
# Seul le programme compte. Et un navigateur n'est installé qu'une fois : d'une ligne oubliée et de la vraie, la plus récente.
function Get-InstallationsReelles {
    param([hashtable]$Installations)
    Set-StrictMode -Off
    $res = @{}
    if (-not $Installations) { return $res }
    $uniques = @($script:REGLES_LOGICIELS | Where-Object { $_.unique })
    foreach ($id in @($Installations.Keys)) {
        $l = [System.Collections.Generic.List[object]]::new(); $mieux = @{}
        foreach ($x in @($Installations[$id])) {
            if (-not $x -or [string]$x.a -in @('neutral', 'x64', 'x86', 'arm', 'arm64')) { continue }
            $rg = $null; foreach ($u in $uniques) { if ([string]$x.n -match $u.motif) { $rg = $u; break } }
            if (-not $rg) { $l.Add($x) }
            elseif (-not $mieux.ContainsKey($rg.id) -or (Compare-VersionPhare $x.v $mieux[$rg.id].v) -gt 0) { $mieux[$rg.id] = $x }
        }
        foreach ($x in $mieux.Values) { $l.Add($x) }
        if ($l.Count) { $res[[string]$id] = $l }
    }
    return $res
}

# Les postes dont l'inventaire GLPI date (plus de deux mois, comme les avis suivis ; ou jamais) : leurs versions ont pu changer
# depuis — un avis les dit « à vérifier », pas « touchés ». Rend id GLPI -> vrai.
function Get-InventairesAnciens {
    param($Fiches, [int]$Jours = 60, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $r = @{}
    if (-not $Fiches) { return $r }
    foreach ($k in @($Fiches.Keys)) {
        $d = $null
        try { $d = [datetime]::Parse([string]$Fiches[$k].fiche.inventaire, [Globalization.CultureInfo]::InvariantCulture) } catch {}
        if ($null -eq $d -or ($Maintenant - $d).TotalDays -gt $Jours) { $r[[string]$k] = $true }
    }
    return $r
}

# Les logiciels de chaque poste (id GLPI -> @{ n = nom ; v = version }) jugés par
# les règles. Rend parPoste (id -> touchés) et le résumé par règle.
# (ADRIA, 23/12) -Anciens : les postes à l'inventaire ancien ne sont pas jugés « en retard » sur le parc.
function Get-AnalyseLogiciels {
    param([hashtable]$Installations, [hashtable]$Anciens = @{})
    Set-StrictMode -Off
    $majeure = { param($v) $m = [regex]::Match([string]$v, '\d+'); if ($m.Success) { [int]$m.Value } else { -1 } }
    # la plus récente de chaque logiciel jugé « en retard » : la référence est le parc lui-même
    $maxi = @{}
    foreach ($ins in $Installations.Values) {
        foreach ($l in @($ins)) {
            foreach ($rg in $script:REGLES_LOGICIELS) {
                if (-not $rg.ContainsKey('retard') -or [string]$l.n -notmatch $rg.motif) { continue }
                $mj = & $majeure $l.v
                if (-not $maxi.ContainsKey($rg.id) -or $mj -gt $maxi[$rg.id]) { $maxi[$rg.id] = $mj }
            }
        }
    }
    $parPoste = @{}; $parRegle = @{}
    foreach ($idC in @($Installations.Keys)) {
        foreach ($l in @($Installations[$idC])) {
            foreach ($rg in $script:REGLES_LOGICIELS) {
                if ($rg.suivi -or [string]$l.n -notmatch $rg.motif) { continue }
                $touche = $false; $raison = [string]$rg.raison
                if ($rg.fin -or $rg.presence) { $touche = $true }
                elseif ($rg.min) { $touche = (Compare-VersionPhare $l.v $rg.min) -lt 0 }
                elseif ($rg.ContainsKey('retard') -and $maxi.ContainsKey($rg.id) -and -not $Anciens.ContainsKey([string]$idC)) {
                    $mj = & $majeure $l.v
                    $touche = $mj -ge 0 -and $mj -lt $maxi[$rg.id] - [int]$rg.retard
                    $raison = "version $mj, alors que le parc a déjà la $($maxi[$rg.id]) : " + [string]$rg.raison
                }
                if (-not $touche) { continue }
                if (-not $parPoste.ContainsKey($idC)) { $parPoste[$idC] = [System.Collections.Generic.List[object]]::new() }
                # un poste, une ligne par règle (TeamViewer 11 Host et son « MSI Wrapper »)
                if (@($parPoste[$idC] | Where-Object { $_.r -eq $rg.id }).Count) { continue }
                $parPoste[$idC].Add([ordered]@{ r = $rg.id; l = $rg.libelle; v = [string]$l.v; g = $rg.gravite })
                if (-not $parRegle.ContainsKey($rg.id)) { $parRegle[$rg.id] = @{ postes = @{}; raison = $raison } }
                $parRegle[$rg.id].postes[$idC] = [string]$l.v
            }
        }
    }
    $rang = @{ critique = 0; alerte = 1; info = 2 }
    $resume = @(foreach ($rg in $script:REGLES_LOGICIELS) {
            if (-not $parRegle.ContainsKey($rg.id)) { continue }
            $pr = $parRegle[$rg.id]
            $vers = @($pr.postes.Values | Group-Object | Sort-Object Count -Descending | Select-Object -First 4 | ForEach-Object { [ordered]@{ v = $_.Name; n = $_.Count } })
            [ordered]@{
                id = $rg.id; libelle = $rg.libelle; gravite = $rg.gravite; postes = $pr.postes.Count; versions = $vers
                raison = $(if ($rg.ContainsKey('retard')) { [string]$rg.raison + " (la plus récente : $($maxi[$rg.id]))" } else { [string]$rg.raison })
                cves = [string]$rg.cves; exploitee = [bool]$rg.exploitee
            }
        }) | Sort-Object { $rang[[string]$_.gravite] }, { -$_.postes }
    $postesT = @($parPoste.Keys | Where-Object { @($parPoste[$_] | Where-Object { $_.g -ne 'info' }).Count }).Count
    return @{ parPoste = $parPoste; resume = @($resume); postes = $postesT }
}

# ------------------------------------------------------------ infrastructure ---
# Ce qu'on sait sans la veille : une version sous un seuil connu, ou une gamme
# sortie du support de l'éditeur.
# VMware : le numéro de BUILD dit le correctif (7.0.2 ne dit pas « U3s »). Seuils
# des failles exploitées que la CISA a mises à son catalogue KEV (03/11, après la
# première lecture du parc : vCenter 7.0.0 de 2020, ESXi 7.0.1 et 7.0.2).
$script:REGLES_INFRA = @(
    @{ motif = 'iLO 4'; min = '2.53'; gravite = 'critique'; cves = 'CVE-2017-12542'; raison = 'prise de contrôle de la console sans mot de passe, corrigée en 2.53' }
    @{ motif = 'vCenter|VirtualCenter'; branche = '^7\.0'; buildMin = 24322018; gravite = 'critique'; cves = 'CVE-2021-21972, CVE-2021-21985, CVE-2021-22005, CVE-2024-38812'
       raison = "failles exploitées par des attaquants et des rançongiciels (prise de contrôle sans mot de passe), corrigées au plus tard en 7.0 U3t — et la version 7 n'est plus maintenue depuis le 02/10/2025" }
    @{ motif = 'ESXi'; branche = '^7\.0'; buildMin = 24585291; gravite = 'critique'; cves = 'CVE-2025-22224, CVE-2025-22225, CVE-2025-22226'
       raison = "failles exploitées par des attaquants (sortie d'une machine virtuelle vers l'hôte), corrigées en 7.0 U3s — et la version 7 n'est plus maintenue depuis le 02/10/2025" }
    @{ motif = 'ESXi'; branche = '^8\.0'; buildMin = 24585383; gravite = 'critique'; cves = 'CVE-2025-22224, CVE-2025-22225, CVE-2025-22226'
       raison = "failles exploitées par des attaquants (sortie d'une machine virtuelle vers l'hôte), corrigées en 8.0 U3d" }
    @{ motif = 'ESXi|vCenter|VirtualCenter'; branche = '^6\.'; gravite = 'alerte'; raison = 'version 6 : plus maintenue par VMware depuis le 15/10/2022' }
    @{ motif = 'ESXi|vCenter|VirtualCenter'; branche = '^7\.'; gravite = 'alerte'; raison = 'version 7 : plus maintenue par VMware depuis le 02/10/2025' }
)
function Get-StatutInfra {
    param([string]$Produit, [string]$Version, [string]$Build = '')
    $nb = if ($Build -match '(\d{6,})') { [long]$Matches[1] } else { 0 }
    foreach ($r in $script:REGLES_INFRA) {
        if ($Produit -notmatch $r.motif -or -not $Version) { continue }
        if ($r.buildMin) {
            if ($nb -and $Version -match $r.branche -and $nb -lt [long]$r.buildMin) { return [ordered]@{ gravite = $r.gravite; raison = $r.raison; cves = [string]$r.cves } }
            continue
        }
        if ($r.min -and (Compare-VersionPhare $Version $r.min) -lt 0) { return [ordered]@{ gravite = $r.gravite; raison = $r.raison; cves = [string]$r.cves } }
        if ($r.branche -and $Version -match $r.branche) { return [ordered]@{ gravite = $r.gravite; raison = $r.raison; cves = [string]$r.cves } }
    }
    return $null
}

# Versions lues sans compte. Cibles : @{ ip ; genre = ilo | vmware | fortigate }.
# Aucune donnée d'identification ne part : les certificats (auto-signés) ne sont
# donc pas vérifiés. Le SNMP du FortiGate demande que l'exploitant l'y ouvre.
$script:TravailVersionsInfra = {
    param($Cibles, $Communaute)
    Set-StrictMode -Off
    $res = @{}
    $gest = [System.Net.Http.HttpClientHandler]::new()
    $gest.ServerCertificateCustomValidationCallback = [System.Net.Http.HttpClientHandler]::DangerousAcceptAnyServerCertificateValidator
    $gest.AllowAutoRedirect = $true
    $h = [System.Net.Http.HttpClient]::new($gest); $h.Timeout = [TimeSpan]::FromSeconds(8)
    # SNMP v2c GET, réduit à ce qu'il faut ici (Snmp.ps1 a le même, en plus complet)
    function _tlv([byte]$t, [byte[]]$c) { $l = $c.Length; $lb = if ($l -lt 0x80) { @([byte]$l) } else { $x = [System.Collections.Generic.List[byte]]::new(); $v = $l; while ($v -gt 0) { $x.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }; @([byte](0x80 -bor $x.Count)) + $x.ToArray() }; return @($t) + $lb + $c }
    function _oid([string]$o) {
        $q = $o.Split('.') | ForEach-Object { [uint32]$_ }
        $b = [System.Collections.Generic.List[byte]]::new(); $b.Add([byte](40 * $q[0] + $q[1]))
        for ($i = 2; $i -lt $q.Count; $i++) { $v = $q[$i]; $pile = [System.Collections.Generic.List[byte]]::new(); $pile.Add([byte]($v -band 0x7F)); $v = $v -shr 7; while ($v -gt 0) { $pile.Insert(0, [byte](($v -band 0x7F) -bor 0x80)); $v = $v -shr 7 }; $b.AddRange($pile) }
        return _tlv 0x06 $b.ToArray()
    }
    function _snmpTexte([string]$ip, [string]$comm, [string]$o) {
        $u = [System.Net.Sockets.UdpClient]::new()
        try {
            $u.Client.ReceiveTimeout = 2500; $u.Connect($ip, 161)
            $vb = _tlv 0x30 ((_oid $o) + (_tlv 0x05 @()))
            $pdu = _tlv 0xA0 ((_tlv 0x02 @([byte]1)) + (_tlv 0x02 @([byte]0)) + (_tlv 0x02 @([byte]0)) + (_tlv 0x30 $vb))
            $pkt = [byte[]](_tlv 0x30 ((_tlv 0x02 @([byte]1)) + (_tlv 0x04 ([Text.Encoding]::ASCII.GetBytes($comm))) + $pdu))
            $null = $u.Send($pkt, $pkt.Length)
            $ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
            $r = $u.Receive([ref]$ep)
            # la dernière chaîne d'octets de la réponse est la valeur
            for ($i = $r.Length - 2; $i -ge 0; $i--) { if ($r[$i] -eq 0x04 -and $i + 2 + $r[$i + 1] -eq $r.Length) { return [Text.Encoding]::UTF8.GetString($r, $i + 2, $r[$i + 1]) } }
            return $null
        } catch { return $null } finally { $u.Close() }
    }
    foreach ($c in @($Cibles)) {
        try {
            switch ([string]$c.genre) {
                'ilo' {
                    # /xmldata?item=all : publique sur les iLO 2 à 5 (génération, microcode, serveur)
                    $x = $null
                    foreach ($sch in 'https', 'http') { try { $x = [xml]($h.GetStringAsync("$($sch)://$($c.ip)/xmldata?item=all").GetAwaiter().GetResult()); if ($x.RIMP) { break } } catch { $x = $null } }
                    if ($x -and $x.RIMP -and $x.RIMP.MP) {
                        $res[[string]$c.ip] = [ordered]@{ produit = [string]$x.RIMP.MP.PN; version = [string]$x.RIMP.MP.FWRI; serveur = [string]$x.RIMP.HSI.SPN; serie = ([string]$x.RIMP.HSI.SBSN).Trim() }
                    }
                }
                'vmware' {
                    # le contenu de service de l'API vSphere se lit avant toute connexion :
                    # c'est ainsi qu'un client découvre à quoi il parle (nom, version, build)
                    $corps = '<?xml version="1.0" encoding="UTF-8"?><soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns:vim25="urn:vim25"><soapenv:Body><vim25:RetrieveServiceContent><vim25:_this type="ServiceInstance">ServiceInstance</vim25:_this></vim25:RetrieveServiceContent></soapenv:Body></soapenv:Envelope>'
                    foreach ($sch in 'https', 'http') {
                        try {
                            $rq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Post, "$($sch)://$($c.ip)/sdk")
                            $rq.Content = [System.Net.Http.StringContent]::new($corps, [Text.Encoding]::UTF8, 'text/xml')
                            [void]$rq.Headers.TryAddWithoutValidation('SOAPAction', 'urn:vim25/6.0')
                            $rp = $h.SendAsync($rq).GetAwaiter().GetResult()
                            $t = $rp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                            if ($t -match '<fullName>([^<]+)</fullName>') {
                                $fn = $Matches[1]
                                $res[[string]$c.ip] = [ordered]@{
                                    produit = $(if ($t -match '<name>([^<]+)</name>') { $Matches[1] } else { '' })
                                    version = $(if ($t -match '<version>([^<]+)</version>') { $Matches[1] } else { '' })
                                    build = $(if ($t -match '<build>([^<]+)</build>') { $Matches[1] } else { '' })
                                    complet = $fn
                                }
                                break
                            }
                        } catch {}
                    }
                }
                'fortigate' {
                    # fgSysVersion (FORTINET-FORTIGATE-MIB) : « v7.2.8,build1639,240313 (GA.M) »
                    # (lot 155) la communauté que CE pare-feu a retenue, sinon la commune
                    $cmF = if ($c.comm) { [string]$c.comm } else { [string]$Communaute }
                    $v = _snmpTexte ([string]$c.ip) $cmF '1.3.6.1.4.1.12356.101.4.1.1.0'
                    if ($v) {
                        $m = [regex]::Match($v, 'v?(\d+\.\d+\.\d+)')
                        $res[[string]$c.ip] = [ordered]@{ produit = 'FortiOS'; version = $(if ($m.Success) { $m.Groups[1].Value } else { $v }); complet = $v }
                    }
                    else { $res[[string]$c.ip] = [ordered]@{ produit = 'FortiOS'; version = ''; erreur = 'SNMP fermé : la version ne se lit pas' } }
                }
            }
        } catch {}
    }
    $h.Dispose()
    return $res
}

# --------------------------------------------------------------- la veille ---
# Ouvrier : lit les avis et alertes du CERT-FR parus depuis la dernière fois
# (flux RSS, puis la version JSON de chacun), le catalogue KEV de la CISA une fois
# par jour, et RAPPROCHE le tout du catalogue du parc (Get-CataloguePourVeille).
# $P : @{ connus = refs déjà en cache ; avis = cache ; catalogue ; kev = @{ ids ;
#        rancon ; lu } ; relireKev ; horsLigne (essais) ; jours (fenêtre) }
$script:TravailVeille = {
    param($P)
    Set-StrictMode -Off
    $res = @{ nouveaux = [System.Collections.Generic.List[object]]::new(); kev = $null; concernes = @(); erreur = $null; lus = 0 }
    $h = $null
    if (-not $P.horsLigne) {
        $h = [System.Net.Http.HttpClient]::new(); $h.Timeout = [TimeSpan]::FromSeconds(30)
        $h.DefaultRequestHeaders.UserAgent.ParseAdd('Phare-supervision/1.0')
        $connus = @{}; foreach ($c in @($P.connus)) { $connus[[string]$c] = $true }
        # (le flux des alertes garde aussi les anciennes, de 2015 : la date de
        # publication trie AVANT de lire le JSON de chacune)
        $limiteFlux = (Get-Date).AddDays(-[int]$(if ($P.jours) { $P.jours } else { 60 }))
        try {
            foreach ($flux in @('https://www.cert.ssi.gouv.fr/alerte/feed/', 'https://www.cert.ssi.gouv.fr/avis/feed/')) {
                $xml = [xml]($h.GetStringAsync($flux).GetAwaiter().GetResult())
                foreach ($it in @($xml.rss.channel.item)) {
                    $lien = [string]$it.link
                    if ($lien -notmatch '/(CERTFR-\d{4}-(AVI|ALE)-\d+)/?$') { continue }
                    $ref = $Matches[1]
                    if ($connus.ContainsKey($ref) -or $res.lus -ge 150) { continue }
                    $dPub = $null
                    try { $dPub = [datetimeoffset]::Parse([string]$it.pubDate, [cultureinfo]::InvariantCulture) } catch {}
                    if ($dPub -and $dPub.LocalDateTime -lt $limiteFlux) { continue }
                    try {
                        $j = $h.GetStringAsync($lien.TrimEnd('/') + '/json/').GetAwaiter().GetResult() | ConvertFrom-Json -Depth 20
                        $res.lus++
                        $date = $null
                        if ($dPub) { $date = $dPub.ToString('o') }
                        if (-not $date) { try { $date = ([datetimeoffset]([string]@($j.revisions)[0].revision_date)).ToString('o') } catch { $date = (Get-Date).ToString('o') } }
                        $res.nouveaux.Add([ordered]@{
                                ref = $ref; type = $(if ($ref -match '-ALE-') { 'alerte' } else { 'avis' }); titre = [string]$j.title; date = $date; lien = $lien
                                produits = @(foreach ($s in @($j.affected_systems)) { if ($s) { [ordered]@{ editeur = [string]$s.product.vendor.name; produit = [string]$s.product.name; description = [string]$s.description } } })
                                cves = @(foreach ($c in @($j.cves)) { if ($c -is [string]) { $c } elseif ($c.name) { [string]$c.name } })
                                risques = @(foreach ($r in @($j.risks)) { if ($r.description) { [string]$r.description } })
                            })
                    } catch {}
                }
            }
            if ($P.relireKev) {
                $k = $h.GetStringAsync('https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json').GetAwaiter().GetResult() | ConvertFrom-Json -Depth 6
                $res.kev = @{ lu = (Get-Date).ToString('o'); ids = @($k.vulnerabilities | ForEach-Object { [string]$_.cveID })
                    rancon = @($k.vulnerabilities | Where-Object { $_.knownRansomwareCampaignUse -eq 'Known' } | ForEach-Object { [string]$_.cveID }); produits = @{} }
                # (ADRIA, 23/12) et le produit que vise chaque faille : un avis en cite souvent plusieurs
                foreach ($kv in @($k.vulnerabilities)) { if ($kv.cveID) { $res.kev.produits[[string]$kv.cveID] = [string]$kv.vendorProject + '|' + [string]$kv.product } }
            }
        }
        catch { $res.erreur = $_.Exception.GetBaseException().Message }
        finally { $h.Dispose() }
    }

    # --- rapprochement : chaque produit d'un avis contre le catalogue du parc ---
    $vides = @('inc', 'corporation', 'corp', 'gmbh', 'llc', 'ltd', 'sa', 'sas', 'co', 'the', 'de', 'du', 'des', 'for', 'pour', 'et', 'and', 'x64', 'x86', '64', '32', 'bit', 'bits', 'fr', 'en', 'us', 'edition', 'edtion')
    $mots = {
        param([string]$t)
        $t = ([string]$t).ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', ''
        $t = $t -replace '&', ' ' -replace '[^a-z0-9.+]+', ' ' -replace '(^|\s)\.|\.(\s|$)', ' '
        @($t.Split(' ', [StringSplitOptions]::RemoveEmptyEntries) | Where-Object { $_ -notin $vides })
    }
    $alias = @{ 'hpe' = @('hewlett packard enterprise', 'hpe', 'hewlett packard', 'aruba'); 'hp' = @('hp', 'hewlett packard')
        'rarlab' = @('win rar', 'win.rar', 'rarlab'); '7 zip' = @('igor pavlov', '7 zip'); 'vmware' = @('vmware', 'broadcom'); 'broadcom' = @('vmware', 'broadcom')
        'alcatel lucent enterprise' = @('alcatel'); 'glpi project' = @('glpi', 'teclib'); 'teclib' = @('glpi', 'teclib') }
    # le catalogue, normalisé UNE fois et rangé par éditeur (un millier de logiciels
    # contre quelques milliers de produits d'avis : tout recalculer coûterait des minutes)
    $parEditeur = @{}
    foreach ($e in @($P.catalogue)) {
        $ed = (& $mots ([string]$e.editeur)) -join ' '
        if (-not $ed) { continue }
        if (-not $parEditeur.ContainsKey($ed)) { $parEditeur[$ed] = [System.Collections.Generic.List[object]]::new() }
        $jeu = [System.Collections.Generic.HashSet[string]]::new([string[]]@(& $mots ([string]$e.produit)))
        $parEditeur[$ed].Add(@{ e = $e; mots = $jeu })
    }
    $editeurs = @($parEditeur.Keys)
    $cacheEd = @{}
    $entreesDe = {
        param([string]$editeur)
        $na = (& $mots $editeur) -join ' '
        if (-not $na) { return @() }
        if ($cacheEd.ContainsKey($na)) { return $cacheEd[$na] }
        $l = [System.Collections.Generic.List[object]]::new()
        foreach ($nc in $editeurs) {
            $ok = $nc.Contains($na) -or $na.Contains($nc)
            if (-not $ok) { foreach ($al in @($alias[$na])) { if ($al -and $nc.Contains($al)) { $ok = $true; break } } }
            if ($ok) { $l.AddRange($parEditeur[$nc]) }
        }
        $cacheEd[$na] = $l
        return $l
    }
    # « Firefox versions antérieures à 145 », « FortiOS versions 7.4.x antérieures à 7.4.8 »
    $comparer = {
        param($nv, $nf)
        for ($i = 0; $i -lt [math]::Max($nv.Count, $nf.Count); $i++) { $x = if ($i -lt $nv.Count) { $nv[$i] } else { 0 }; $y = if ($i -lt $nf.Count) { $nf[$i] } else { 0 }; if ($x -ne $y) { return $(if ($x -lt $y) { -1 } else { 1 }) } }
        return 0
    }
    # (lot 148) LES CLAUSES d'un avis : { branche = nombres de la gamme ou $null ; fix = nombres ; fixTxt }. Une gamme se lit
    # « 7.4.x antérieures à 7.4.8 », mais aussi « PowerShell 7.6 versions antérieures à 7.6.10 » — sans « .x », à condition
    # que la correction commence par elle (« Configuration Manager 2603 versions antérieures à 5.0.9146 » : 2603 est un nom,
    # pas une gamme). Faute de quoi « PowerShell 7.7 versions antérieures à 7.7.0 » touchait toute 7.6, même corrigée
    # (CERTFR-2026-AVI-1515 : la 7.6.10 serait restée « à risque »). Toutes les clauses d'une description (« … ; … »).
    $clausesDe = {
        param([string[]]$descriptions)
        $l = [System.Collections.Generic.List[object]]::new()
        foreach ($d in $descriptions) {
            # (lot 238) une version à préfixe de lettres (« PD.02.20 », « YA.16.11.0021 » chez HPE) se lit par ses nombres
            foreach ($m in [regex]::Matches([string]$d, '(?:(\d+(?:\.\d+)*)(\.x)?\s+(?:versions?\s+)?)?ant[ée]rieures?\s+(?:à|a)\s+(?:la\s+version\s+)?v?(?:[A-Z]{1,3}\.)?(\d+(?:\.\d+)*)')) {
                $fixTxt = $m.Groups[3].Value
                $nf = @([regex]::Matches($fixTxt, '\d+') | ForEach-Object { [long]$_.Value })
                $nb = $null
                if ($m.Groups[1].Value) {
                    $b = @([regex]::Matches($m.Groups[1].Value, '\d+') | ForEach-Object { [long]$_.Value })
                    if ($m.Groups[2].Value) { $nb = $b }
                    else {
                        $pre = $b.Count -lt $nf.Count
                        for ($i = 0; $pre -and $i -lt $b.Count; $i++) { if ($b[$i] -ne $nf[$i]) { $pre = $false } }
                        if ($pre) { $nb = $b }
                    }
                }
                $l.Add(@{ branche = $nb; fix = $nf; fixTxt = $fixTxt })
            }
            # (ADRIA, 23/12) « PHP toutes versions 8.0.x » : une gamme entière, sans version qui la corrige
            foreach ($m in [regex]::Matches([string]$d, '(?i)toutes?\s+(?:les\s+)?versions?\s+(\d+(?:\.\d+)*)\.x|(\d+(?:\.\d+)*)\.x\s*,?\s+toutes?\s+(?:les\s+)?versions?')) {
                $l.Add(@{ branche = @([regex]::Matches($m.Groups[1].Value + $m.Groups[2].Value, '\d+') | ForEach-Object { [long]$_.Value }); fix = $null; fixTxt = ''; toutes = $true })
            }
        }
        return , $l
    }
    $dansGamme = {
        param($nv, $nb)
        $dans = $nv.Count -ge $nb.Count
        for ($i = 0; $dans -and $i -lt $nb.Count; $i++) { if ($nv[$i] -ne $nb[$i]) { $dans = $false } }
        return $dans
    }
    $touchee = {
        param([string]$version, [string[]]$descriptions, [string]$suivi = '')
        $generale = $false; $branches = [System.Collections.Generic.List[object]]::new()
        $nv = @([regex]::Matches($version, '\d+') | ForEach-Object { [long]$_.Value })
        $cl = & $clausesDe $descriptions
        foreach ($c in $cl) {
            if ($null -ne $c.branche) {
                $branches.Add($c.branche)
                if (-not (& $dansGamme $nv $c.branche)) { continue }
            }
            else { $generale = $true }
            if ($c.toutes) { return 'oui' }
            if ((& $comparer $nv $c.fix) -lt 0) { return 'oui' }
        }
        # plus ancienne que toutes les gammes que l'avis cite (PHP 5.2 quand l'avis
        # parle des 8.x) : une gamme qui n'est plus maintenue, donc concernée —
        # SAUF si l'avis donne aussi une clause sans gamme, qui a déjà tranché
        # (lot 147, « j'ai encore une version à risque » : « Node.js versions
        # antérieures à 22.23.5 ; Node.js versions 26.x antérieures à 26.13.1 » —
        # la 22.23.5, corrigée selon la première, passait « plus ancienne que la
        # gamme 26 », donc touchée)
        # (ADRIA, 23/12, « il ne faut plus de fausse alerte ») « plus maintenue » se vérifie : l'avis de Node.js du 22/12 ne cite que
        # les 26.x et 27.x parce que les 22.x et 24.x, toujours suivies, ne sont PAS touchées. -suivi (table des fins de support) :
        # « fin » = touchée ; « suivi » = l'éditeur l'aurait citée, donc pas touchée ; inconnu = à vérifier, sans alerte.
        if ($branches.Count -and -not $generale) {
            $plusAncienne = $true
            foreach ($nb in $branches) { if ((& $comparer $nv $nb) -ge 0) { $plusAncienne = $false; break } }
            if ($plusAncienne) { return $(if ($suivi -eq 'fin') { 'oui' } elseif ($suivi -eq 'suivi') { 'non' } else { '?' }) }
        }
        return $(if ($cl.Count) { 'non' } else { '?' })
    }
    # (lot 148) LA VERSION QUI CORRIGE, d'après les clauses de l'avis qui touchent cette version (« PowerShell 7.6 versions
    # antérieures à 7.6.10 » → 7.6.10) : la plus proche au-dessus d'elle, dans sa gamme ou sans gamme. '' : aucune (une gamme
    # que l'avis ne cite plus — en changer). Sa question : « savoir comment faire pour corriger la faille ».
    $corrigee = {
        param([string]$version, [string[]]$descriptions)
        $nv = @([regex]::Matches($version, '\d+') | ForEach-Object { [long]$_.Value })
        $mieux = $null; $mieuxTxt = ''
        foreach ($c in (& $clausesDe $descriptions)) {
            if ($c.toutes -or ($null -ne $c.branche -and -not (& $dansGamme $nv $c.branche))) { continue }
            if ((& $comparer $nv $c.fix) -ge 0) { continue }
            if ($null -eq $mieux -or (& $comparer $c.fix $mieux) -lt 0) { $mieux = $c.fix; $mieuxTxt = $c.fixTxt }
        }
        return $mieuxTxt
    }
    $kevIds = @{}; $kevRancon = @{}
    $kevSrc = if ($res.kev) { $res.kev } else { $P.kev }
    # (ADRIA, 23/12) UNE FAILLE EXPLOITÉE NE L'EST QUE DANS SON PRODUIT : l'avis Fortinet du 18/12 couvre dix produits, ses failles
    # exploitées visent FortiManager, FortiAnalyzer et FortiWeb — le FortiGate n'est pas attaqué par elles. Le catalogue KEV dit le
    # produit : s'il désigne un AUTRE produit de l'avis, celui-ci n'est pas exploité ; au moindre doute, il le reste.
    $exploiteDans = {
        param([string]$cve, [string]$cle, $motsProduits)
        $q = [string]$(if ($kevSrc.produits) { $kevSrc.produits[$cve] } else { '' })
        if (-not $q) { return $true }
        $edK = @(& $mots ($q -split '\|', 2)[0]); $k = @(& $mots ($q -split '\|', 2)[1] | Where-Object { $_ -notin $edK })
        if (-not $k.Count) { return $true }
        $nomme = { param($m) $m = @($m); [bool]($m.Count -and (-not @($m | Where-Object { $_ -notin $k }).Count -or -not @($k | Where-Object { $_ -notin $m }).Count)) }
        if (& $nomme $motsProduits[$cle]) { return $true }
        foreach ($autre in @($motsProduits.Keys)) { if ($autre -ne $cle -and (& $nomme $motsProduits[$autre])) { return $false } }
        return $true
    }
    # (ADRIA, 23/12) ce qui ne vise qu'un autre système : « Office LTSC pour Mac 2021 versions antérieures à 16.118 » déclarait touché
    # l'Office 2021 d'un PC Windows (16.0.x). Ignoré tant que GLPI ne connaît aucun Mac ni appareil mobile. (« iOS », pas « IOS » de Cisco)
    $autreSysteme = '(?:pour|sur|for|on)\s+(?:Mac(?:\s?OS(?:\s?X)?)?|macOS|iOS|iPadOS|Android)\b'
    foreach ($i in @($kevSrc.ids)) { if ($i) { $kevIds[[string]$i] = $true } }
    foreach ($i in @($kevSrc.rancon)) { if ($i) { $kevRancon[[string]$i] = $true } }
    # (lot 151) UN AVIS RESTE TANT QU'UN ÉQUIPEMENT EST TOUCHÉ. Avant, seuls les avis des 60 derniers jours étaient
    # comparés au parc : une faille non corrigée disparaissait d'elle-même deux mois après l'avis (ALE-014, exploitée,
    # visait nextcloud et bookstack : elle se serait éteinte le 20/12 sans que rien ne soit corrigé). Désormais tous les
    # avis gardés (un an, Phare.ps1) sont comparés ; passé 60 jours, un avis ne garde que ses équipements TOUCHÉS (les
    # « à vérifier » d'un vieil avis ne sont que du bruit) et s'efface quand il n'en a plus.
    $limite = (Get-Date).AddDays(-[int]$(if ($P.jours) { $P.jours } else { 60 }))
    $chrono = [Diagnostics.Stopwatch]::StartNew()
    $tous = @(@($P.avis) + @($res.nouveaux))
    $nCompares = $tous.Count   # ($tous est réemployé plus bas comme booléen : compté ici)
    $concernes = [System.Collections.Generic.List[object]]::new()
    foreach ($av in $tous) {
        $dt = $null; try { $dt = [datetime]([datetimeoffset]([string]$av.date)).LocalDateTime } catch {}
        $ancien = [bool]($dt -and $dt -lt $limite)
        # les produits de l'avis, regroupés (un produit, plusieurs gammes décrites)
        $parProduit = [ordered]@{}
        foreach ($pr in @($av.produits)) {
            $nomP = [string]$pr.produit
            # produit « N/A » (« Vulnérabilité dans les produits Kaspersky ») : son nom
            # est en tête de la description, avant « versions »
            if (-not $nomP -or $nomP -match '^\s*N/?A\s*$') {
                $nomP = ([string]$pr.description -split '\s+(?:versions?|ant[ée]rieures?|pour|sans|toutes)\b|\s+\d')[0].Trim()
                # (lot 238) un nom tiré de la description qui se réduit à l'éditeur (« Cisco 8000 Series Routers » → « Cisco ») ne
                # désigne rien : il touchait tout équipement de la marque (CERTFR-2026-AVI-1644 sur le switch Cisco SG300)
                $edMots = @(& $mots ([string]$pr.editeur))
                if (@(& $mots $nomP | Where-Object { $_ -notin $edMots }).Count -eq 0) { continue }
            }
            $cle = ([string]$pr.editeur) + '|' + $nomP
            if (-not $parProduit.Contains($cle)) { $parProduit[$cle] = @{ editeur = [string]$pr.editeur; produit = $nomP; desc = [System.Collections.Generic.List[string]]::new() } }
            $parProduit[$cle].desc.Add([string]$pr.description)
        }
        # (ADRIA, 23/12) les failles exploitées de l'avis, et les mots de chaque produit pour savoir lequel elles visent
        $kevAv = @(@($av.cves) | Where-Object { $kevIds.ContainsKey([string]$_) }); $motsProduits = @{}
        foreach ($cleP in @($parProduit.Keys)) {
            $parProduit[$cleP].cle = $cleP
            if ($kevAv.Count) { $edP = @(& $mots $parProduit[$cleP].editeur); $motsProduits[$cleP] = @(& $mots $parProduit[$cleP].produit | Where-Object { $_ -notin $edP }) }
        }
        $lignes = [System.Collections.Generic.List[object]]::new()
        foreach ($pp in $parProduit.Values) {
            $mp = @(& $mots $pp.produit)
            if (-not $mp.Count) { continue }
            # même éditeur, et tous les mots du produit de l'avis dans le nom du logiciel
            $vus = [System.Collections.Generic.List[object]]::new()
            foreach ($x in (& $entreesDe $pp.editeur)) {
                # un Firefox ESR n'est pas « Firefox » : sa gamme a ses propres correctifs
                if ($x.mots.Contains('esr') -and $mp -notcontains 'esr') { continue }
                $tous = $true
                foreach ($w in $mp) { if (-not $x.mots.Contains($w)) { $tous = $false; break } }
                # (un matériel qui partage son nom avec un logiciel : l'avis doit citer sa famille)
                if ($tous -and $x.e.famille) {
                    $cite = $false
                    foreach ($dd in $pp.desc) { if ([string]$dd -match [string]$x.e.famille) { $cite = $true; break } }
                    $tous = $cite
                }
                if ($tous) { $vus.Add($x.e) }
            }
            if (-not $vus.Count) { continue }
            $desc = @($pp.desc | Where-Object { $P.autresSystemes -or [string]$_ -cnotmatch $autreSysteme -or [string]$_ -cmatch 'Windows|Linux' })
            if (-not $desc.Count) { continue }
            # versions connues : on compte les machines touchées ; sinon « à vérifier »
            $nTouches = 0; $nConnus = 0; $verTouchees = @{}; $presents = 0
            # (ADRIA, 23/12) GLPI tient parfois plusieurs fiches au même nom (sept « Microsoft Edge », une par éditeur écrit autrement) :
            # chacune portait tous les postes, et l'avis annonçait 112 installations pour 16. Un poste ne compte qu'une fois.
            $dejaCompte = @{}
            $cibles = [System.Collections.Generic.List[object]]::new()   # les équipements touchés (« g » + id GLPI, « i » + adresse)
            foreach ($e in $vus) {
                $doubles = 0; $neufs = @{}
                foreach ($vv in @(@($e.versions) + @(@{ v = ''; ids = @($e.ids) }))) {
                    if (-not $vv) { continue }
                    $idsV = @($vv.ids | Where-Object { $_ }); $nNeufs = 0
                    foreach ($id in $idsV) { $kC = "$($e.produit)|$($vv.v)|$id"; if ($dejaCompte.ContainsKey($kC)) { $doubles++ } else { $dejaCompte[$kC] = $true; $nNeufs++ } }
                    $neufs[[string]$vv.v] = $(if ($nNeufs -eq $idsV.Count) { [int]$vv.n } else { $nNeufs })
                }
                $presents += [math]::Max(0, [int]$(if ($e.n) { $e.n } else { 0 }) - $doubles)
                foreach ($vv in @($e.versions)) {
                    if (-not $vv -or -not $vv.v) { continue }
                    $nV = [int]$neufs[[string]$vv.v]; if (-not $nV) { continue }
                    $nConnus += $nV
                    $t = & $touchee ([string]$vv.v) $desc ([string]$vv.s)
                    if ($t -eq 'oui') {
                        $nTouches += $nV; $verTouchees[[string]$vv.v] = [int]$verTouchees[[string]$vv.v] + $nV
                        $corr = & $corrigee ([string]$vv.v) $desc   # (lot 148)
                        foreach ($id in @($vv.ids)) { if ($id) { $cibles.Add(@{ id = [string]$id; v = [string]$vv.v; corr = $corr }) } }
                    }
                    elseif ($t -eq '?') {
                        $nConnus -= $nV
                        # (lot 238) une version que l'avis ne permet pas de situer : ses équipements restent « à vérifier », nommés
                        foreach ($id in @($vv.ids)) { if ($id) { $cibles.Add(@{ id = [string]$id; v = [string]$vv.v; a = $true }) } }
                    }
                }
            }
            # les équipements dont Phare ne connaît pas la version : l'avis reste « à
            # vérifier », mais il dit lesquels (« a » : à vérifier, pas touché)
            $dejaCible = @{}; foreach ($c in $cibles) { $dejaCible[[string]$c.id] = $true }
            foreach ($e in $vus) {
                foreach ($id in @($e.ids)) { if ($id -and -not $dejaCible.ContainsKey([string]$id)) { $dejaCible[[string]$id] = $true; $cibles.Add(@{ id = [string]$id; v = ''; a = $true }) } }
            }
            $statut = if ($nTouches) { 'concerne' } elseif ($nConnus) { 'a-jour' } else { 'a-verifier' }
            if ($statut -eq 'a-jour') { continue }
            # (lot 151) un avis de plus de 60 jours : seulement ses équipements vraiment touchés
            if ($ancien) {
                if ($statut -ne 'concerne') { continue }
                $cibles = [System.Collections.Generic.List[object]]@($cibles | Where-Object { -not $_.a })
            }
            $lignes.Add([ordered]@{
                    produit = $pp.produit; editeur = $pp.editeur; statut = $statut; touches = $nTouches; presents = $presents
                    exemple = [string]$vus[0].libelle; autres = [math]::Max(0, $vus.Count - 1)
                    versions = @($verTouchees.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 4 | ForEach-Object { [ordered]@{ v = $_.Key; n = $_.Value } })
                    description = (@($desc) | Select-Object -First 2) -join ' ; '
                    exploitees = @($kevAv | Where-Object { & $exploiteDans ([string]$_) $pp.cle $motsProduits })
                    cibles = @($cibles)
                })
        }
        if (-not $lignes.Count) { continue }
        $exploitees = @($lignes | ForEach-Object { $_.exploitees } | Select-Object -Unique)
        $concernes.Add([ordered]@{
                ref = $av.ref; type = $av.type; titre = $av.titre; date = $av.date; lien = $av.lien
                statut = $(if (@($lignes | Where-Object { $_.statut -eq 'concerne' }).Count) { 'concerne' } else { 'a-verifier' })
                produits = @($lignes); cves = @($av.cves).Count; exploitees = @($exploitees)
                rancon = [bool](@($exploitees | Where-Object { $kevRancon.ContainsKey([string]$_) }).Count)
                risques = @($av.risques | Select-Object -First 3)
            })
    }
    $res.concernes = @($concernes | Sort-Object @{ e = { if ($_.exploitees.Count) { 0 } elseif ($_.type -eq 'alerte') { 1 } elseif ($_.statut -eq 'concerne') { 2 } else { 3 } } }, @{ e = { $_.date }; Descending = $true })
    $res.ms = [int]$chrono.ElapsedMilliseconds; $res.compares = $nCompares   # (lot 151) le coût du rapprochement, suivi en production
    return $res
}

# Ce que Phare sait du parc, mis en « produits » comparables aux avis : éditeur,
# produit, nombre et versions quand on les connaît.
function Get-CataloguePourVeille {
    param($Hotes, $LogicielsGlpi, [hashtable]$Installations, $VersionsGlpi, [string]$VersionUnifi, $Conteneurs = @(), $Autocoms = @(), [hashtable]$Anciens = @{})
    Set-StrictMode -Off
    $cat = [System.Collections.Generic.List[object]]::new()
    # -ids : les équipements eux-mêmes (« i » + adresse) quand on ne connaît pas leur
    # version — un avis « à vérifier » dit alors LESQUELS (06/11) ; -famille : ce que
    # la description de l'avis doit citer pour les viser (le même nom couvre parfois
    # un logiciel et du matériel : « Desigo CC » n'est pas l'écran PXM30.E)
    $ajouter = {
        param($editeur, $produit, $libelle, $n, $versions, $ids = @(), [string]$famille = '')
        $cat.Add([ordered]@{ editeur = $editeur; produit = $produit; libelle = $libelle; n = $n; versions = @($versions); ids = @($ids); famille = $famille })
    }
    $idsDe = { param($liste) @($liste | ForEach-Object { 'i' + [string]$_.ip }) }
    # 1. les logiciels de GLPI (pas les mises à jour KB ni les modules de langue) ;
    #    chaque version garde ses postes (« g » + id GLPI, « i » + adresse pour le
    #    matériel) : un avis du CERT-FR sait ainsi QUELS équipements il touche
    #    (ADRIA, 23/12) -Anciens : un inventaire de plus de deux mois ne dit plus la version — « à vérifier »
    $parNom = @{}; $parNomAncien = @{}
    if ($Installations) {
        foreach ($idC in @($Installations.Keys)) { foreach ($l in @($Installations[$idC])) {
                if ($Anciens.ContainsKey([string]$idC)) {
                    $k = [string]$l.n; if (-not $parNomAncien.ContainsKey($k)) { $parNomAncien[$k] = [System.Collections.Generic.HashSet[string]]::new() }
                    $null = $parNomAncien[$k].Add('g' + [string]$idC); continue
                }
                $k = [string]$l.n; if (-not $parNom.ContainsKey($k)) { $parNom[$k] = @{} }
                $vv = [string]$l.v; if (-not $parNom[$k].ContainsKey($vv)) { $parNom[$k][$vv] = [System.Collections.Generic.List[string]]::new() }
                $parNom[$k][$vv].Add('g' + [string]$idC)
            } }
    }
    foreach ($s in @($LogicielsGlpi)) {
        $nom = [string]$s.nom
        if (-not $nom -or $nom -match '\(KB\d+\)|^(Security )?Update for|^Mise à jour|Language Pack|Language Interface|Taalprogramma|Herramientas|Outils de v[ée]rification|Proofing|\bMUI\b') { continue }
        $vers = @(); $n = $null
        if ($parNom.ContainsKey($nom)) {
            $vers = @($parNom[$nom].GetEnumerator() | ForEach-Object { [ordered]@{ v = $_.Key; n = $_.Value.Count; ids = @($_.Value) } })
            $n = 0; foreach ($x in $vers) { $n += $x.n }
        }
        $anciensN = @(); if ($parNomAncien.ContainsKey($nom)) { $anciensN = @($parNomAncien[$nom]); $n = [int]$n + $anciensN.Count }
        & $ajouter ([string]$s.editeur) $nom $nom $n $vers $anciensN
    }
    # 2. les systèmes : Windows des postes (GLPI), Windows Server (SMB)
    $recs = @($Hotes.Values)
    $postes = @($recs | Where-Object { $_.glpi -and $_.glpi.os })
    if ($postes.Count) {
        foreach ($g in @($postes | Group-Object { [string]$_.glpi.os })) { & $ajouter 'Microsoft' 'Windows' ([string]$g.Name -replace '^Microsoft ', '') $g.Count @() }
    }
    $srv = @($recs | Where-Object { [string]$_.type -in @('Serveur Windows', 'Controleur de domaine') })
    if ($srv.Count) { & $ajouter 'Microsoft' 'Windows Server' 'Windows Server' $srv.Count @() }
    # 3. le matériel et les services reconnus
    $infra = @($recs | Where-Object { $_.Contains('versionInfra') -and $_.versionInfra.produit })
    foreach ($g in @($infra | Group-Object { [string]$_.versionInfra.produit })) {
        $p0 = [string]$g.Name
        $vers = @($g.Group | Where-Object { $_.versionInfra.version } | Group-Object { [string]$_.versionInfra.version } | ForEach-Object { [ordered]@{ v = $_.Name; n = $_.Count; ids = @($_.Group | ForEach-Object { 'i' + [string]$_.ip }) } })
        $ed = if ($p0 -match 'iLO|Lights') { 'HPE' } elseif ($p0 -match 'Forti') { 'Fortinet' } else { 'VMware' }
        $prod = if ($p0 -match 'iLO|Lights') { 'Integrated Lights-Out iLO' } elseif ($p0 -match 'ESXi') { 'ESXi' } elseif ($p0 -match 'VirtualCenter|vCenter') { 'vCenter Server' } else { $p0 }
        & $ajouter $ed $prod $p0 $g.Count $vers
    }
    $certs = @($recs | Where-Object { $_.web -and $_.web.certEmetteur } | ForEach-Object { [string]$_.web.certEmetteur })
    if (@($recs | Where-Object { [string]$_.type -eq 'Pare-feu' }).Count -or @($certs | Where-Object { $_ -match 'Fortinet' }).Count) {
        # (pas les machines dont le certificat est signé par le FortiGate : il les inspecte, ce ne sont pas des FortiGate)
        if (-not @($infra | Where-Object { [string]$_.versionInfra.produit -eq 'FortiOS' -and $_.versionInfra.version }).Count) { & $ajouter 'Fortinet' 'FortiOS FortiGate' 'FortiGate' 1 @() (& $idsDe @($recs | Where-Object { [string]$_.type -eq 'Pare-feu' })) }
    }
    $uni = @($recs | Where-Object { $_.Contains('unifi') })
    if ($uni.Count -or $VersionUnifi) { & $ajouter 'Ubiquiti' 'UniFi Network Application' 'UniFi Network' 1 $(if ($VersionUnifi) { @([ordered]@{ v = $VersionUnifi; n = 1 }) } else { @() }) }
    $syno = @($recs | Where-Object { $_.web -and [string]$_.web.certEmetteur -match 'Synology' })
    if ($syno.Count) { & $ajouter 'Synology' 'DiskStation Manager DSM' 'Synology DSM' $syno.Count @() (& $idsDe $syno) }
    $omni = @($recs | Where-Object { $_.web -and [string]$_.web.certEmetteur -match 'OmniPCX' })
    if ($omni.Count) { & $ajouter 'Alcatel-Lucent Enterprise' 'OmniPCX Office' 'OmniPCX Office' $omni.Count @() (& $idsDe $omni) }
    $cisco = @($recs | Where-Object { [string]$_.fabricant -match '^Cisco' })
    if ($cisco.Count) { & $ajouter 'Cisco' 'Small Business' 'Cisco Small Business' $cisco.Count @() (& $idsDe $cisco) }
    $sw = @($recs | Where-Object { $_.materiel -and $_.materiel.modele })
    # (lot 238) la version du logiciel des switchs HPE, lue en SNMP : « YA.16.10.0009 » → 16.10.0009, « InstantOn_1830_2.6.0.0 (75) »
    # → 2.6.0.0, « PT.02.06 » → 02.06 — les switchs dont on la connaît sont comparés aux gammes de l'avis, les autres « à vérifier »
    $verLogiciel = { param($r) $l = [string]$r.materiel.logiciel; if ($l -match '(\d+\.\d+(?:\.\d+){0,3})') { $Matches[1] } else { '' } }
    $parVersion = {
        param($liste)
        @($liste | Where-Object { & $verLogiciel $_ } | Group-Object { & $verLogiciel $_ } | ForEach-Object { [ordered]@{ v = $_.Name; n = $_.Count; ids = @($_.Group | ForEach-Object { 'i' + [string]$_.ip }) } })
    }
    $sansVersion = { param($liste) & $idsDe @($liste | Where-Object { -not (& $verLogiciel $_) }) }
    $aruba = @($sw | Where-Object { [string]$_.materiel.modele -match '2530|2920|2930' })
    if ($aruba.Count) { & $ajouter 'HPE' 'Aruba ArubaOS-Switch ArubaOS Switch' 'Switchs HPE Aruba 2530' $aruba.Count (& $parVersion $aruba) (& $sansVersion $aruba) }
    $instant = @($sw | Where-Object { [string]$_.materiel.modele -match 'Instant On' })
    if ($instant.Count) { & $ajouter 'HPE' 'Aruba Instant On Switch' 'Switchs Aruba Instant On' $instant.Count (& $parVersion $instant) (& $sansVersion $instant) }
    $office = @($sw | Where-Object { [string]$_.materiel.modele -match 'OfficeConnect|^19[12]0' })
    foreach ($g in @($office | Group-Object { if ([string]$_.materiel.modele -match '(1820|1920S|1920|1950)') { $Matches[1] } else { 'OfficeConnect' } })) {
        & $ajouter 'HPE' ("OfficeConnect Switch Switches $($g.Name)") ("Switchs HPE OfficeConnect $($g.Name)") $g.Count (& $parVersion $g.Group) (& $sansVersion $g.Group)
    }
    $webR = @($recs | Where-Object { $_.web -and $_.web.serveur })
    foreach ($w in @(
            @{ m = '^Apache/(\d+\.\d+\.\d+)'; e = 'Apache'; p = 'Apache HTTP Server' }
            @{ m = 'PHP/(\d+\.\d+\.\d+)'; e = 'PHP'; p = 'PHP' }
            @{ m = 'OpenSSL/(\d+\.\d+\.\d+\w*)'; e = 'OpenSSL'; p = 'OpenSSL' }
            @{ m = '^nginx/?(\d+\.\d+\.\d+)?'; e = 'nginx'; p = 'nginx' }
            @{ m = '^Microsoft-IIS/(\d+\.\d+)'; e = 'Microsoft'; p = 'IIS' })) {
        $vus = @($webR | Where-Object { [string]$_.web.serveur -match $w.m })
        if (-not $vus.Count) { continue }
        $vers = @($vus | Group-Object { if ([string]$_.web.serveur -match $w.m -and $Matches[1]) { $Matches[1] } else { '' } } | Where-Object { $_.Name } |
                ForEach-Object { [ordered]@{ v = $_.Name; n = $_.Count; ids = @($_.Group | ForEach-Object { 'i' + [string]$_.ip }) } })
        & $ajouter $w.e $w.p $w.p $vus.Count $vers
    }
    $veeam = @($recs | Where-Object { @($_.roles) -match 'Veeam' })
    if ($veeam.Count) { & $ajouter 'Veeam' 'Backup Replication' 'Veeam Backup & Replication' $veeam.Count @() (& $idsDe $veeam) }
    # La GTC Siemens Desigo d'Avelgenwerzh : écran PXM30.E (certificat « O=Siemens,
    # PID:PXM30.E ») et modules TX-OPEN (sous Windows CE). Un avis ne la vise que s'il
    # cite ces familles d'appareils (PXC, PXM, PXG, TX-OPEN…) : le 06/11, l'avis
    # CERTFR-2026-AVI-1464 (« Desigo CC », le logiciel de supervision sur PC Windows,
    # faille exploitée) s'affichait comme concernant le parc, sans un équipement.
    $desigo = @($recs | Where-Object { [string]$_.type -eq 'Automate GTC' -and ("$($_.fabricant) $($_.web.certSujet)" -match 'Siemens' -or [string]$_.web.serveur -match 'WinCE') })
    if ($desigo.Count) {
        $modeles = @($desigo | ForEach-Object { if ([string]$_.web.certSujet -match 'PID:([\w.-]+)') { $Matches[1] } elseif ([string]$_.web.serveur -match 'WinCE') { 'TX-OPEN' } } | Where-Object { $_ } | Sort-Object -Unique)
        & $ajouter 'Siemens' 'Desigo' ('Siemens Desigo' + $(if ($modeles.Count) { ' (' + ($modeles -join ', ') + ')' } else { '' })) $desigo.Count @() (& $idsDe $desigo) '(?i)\bPX[A-Z]?\d|\bPX\b|TX.?OPEN|\bTouch'
    }
    if ($VersionsGlpi) { & $ajouter 'GLPI-Project' 'GLPI' 'GLPI' 1 @([ordered]@{ v = [string]$VersionsGlpi; n = 1 }) }
    # 4. (lot 238, 08/12, « ajoute tous les équipements à la veille CERT-FR, c'est trop important de savoir si on a un équipement
    #    avec une faille de sécu importante ») TOUT LE RESTE DU PARC que Phare connaît : chaque équipement par son fabricant et son
    #    modèle (identité reconnue, carte réseau, contrôleur UniFi), avec sa version quand on la connaît (micrologiciel UniFi,
    #    bannière SSH). Le rapprochement exige le même éditeur et TOUS les mots du produit de l'avis dans le nom d'ici : un avis
    #    « MiVoice MX-ONE » ne touche pas un « MiVoice 5000 ». Les noms d'ici portent donc aussi les mots qu'emploie le CERT-FR
    #    (« Access Points », « Switch », « imprimantes »…). Ce que les familles ci-dessus rangent déjà n'est pas repris.
    $couverts = @{}
    foreach ($r in @($infra + $sw + $syno + $omni + $cisco + $desigo + @($recs | Where-Object { [string]$_.type -eq 'Pare-feu' }))) { if ($r) { $couverts[[string]$r.ip] = $true } }
    $groupes = [ordered]@{}
    $mettre = {
        param([string]$ed, [string]$prod, [string]$lib, $rec, [string]$ver)
        $k = "$ed|$prod"
        if (-not $groupes.Contains($k)) { $groupes[$k] = @{ ed = $ed; prod = $prod; lib = $lib; n = 0; vers = [ordered]@{}; sans = [System.Collections.Generic.List[string]]::new() } }
        $g = $groupes[$k]; $g.n++
        if ($ver) { if (-not $g.vers.Contains($ver)) { $g.vers[$ver] = [System.Collections.Generic.List[string]]::new() }; $g.vers[$ver].Add('i' + [string]$rec.ip) }
        else { $g.sans.Add('i' + [string]$rec.ip) }
    }
    # les mots que le CERT-FR emploie pour chaque sorte d'équipement (singulier et pluriel : « tous les mots de l'avis »)
    $MOTS_TYPE = @{ 'Imprimante' = 'imprimante imprimantes printer printers MFP multifonction multifonctions'; 'Borne Wi-Fi' = 'Access Point Points AP borne bornes Wi-Fi WiFi'
        'Equipement reseau' = 'Switch Switches switchs commutateur commutateurs'; 'Routeur' = 'routeur routeurs router routers'
        'Onduleur' = 'onduleur onduleurs UPS Network Management Card NMC'; 'Camera' = 'camera cameras caméra caméras IP NVR enregistreur'
        'Telephone IP' = 'telephone telephones téléphone téléphones phone phones SIP IP'; 'Serveur telephonie' = 'IPBX PABX autocom autocoms'
        'Terminal de paiement' = 'terminal terminaux paiement payment terminal'; 'NAS / stockage' = 'NAS'; 'Appel malade' = 'appel malade nurse call' }
    # des cartes réseau de série (puces), une adresse aléatoire ou virtuelle : le fabricant de la carte ne dit rien de l'équipement
    $FAB_MUETS = '(?i)^(ICANN|IEEE|VMware|Microsoft|Intel|Realtek|REALTEK|Murata|AzureWave|Hon Hai|Liteon|LITE-ON|Qualcomm|Espressif|Billionton|Hui Zhou|Raspberry|Shenzhen|Chongqing|Guangzhou|Sichuan|Fn-?Link|Universal Global|Apple|Samsung|Xiaomi|Google|Amazon)'
    $vendeur = {
        param($r)
        $f = if ($r.identite -and $r.identite.fabricant) { [string]$r.identite.fabricant } elseif ($r.fabricant) { [string]$r.fabricant } else { '' }
        if (-not $f -or $f -match $FAB_MUETS) { return '' }
        # les éditeurs sous leur nom du CERT-FR (une marque rachetée garde les deux)
        if ($f -match '(?i)aerohive|extreme') { return 'Extreme Networks Aerohive' }
        if ($f -match '(?i)oneaccess|ekinops') { return 'Ekinops OneAccess' }
        if ($f -match '(?i)aastra|mitel') { return 'Mitel Aastra' }
        if ($f -match '(?i)^APC|schneider') { return 'Schneider Electric APC' }
        return (($f -split '\s*/\s*') -join ' ')
    }
    foreach ($r in $recs) {
        if (-not $r -or -not $r.ip -or $couverts.ContainsKey([string]$r.ip)) { continue }
        $t = [string]$r.type
        if ($t -in @('Poste Windows', 'Machine Windows', 'Serveur Windows', 'Controleur de domaine', 'Hote', 'Hote (ports fermes)', 'Hyperviseur')) { continue }   # Windows, ESXi : plus haut
        $mt = [string]$MOTS_TYPE[$t]
        # les appareils UniFi : modèle et micrologiciel du contrôleur
        if ($r.Contains('unifi') -and $r.unifi -and $r.unifi.modele) {
            $tu = [string]$r.unifi.typeUnifi
            $nat = if ($tu -match '^uap') { $MOTS_TYPE['Borne Wi-Fi'] } elseif ($tu -match '^usw') { $MOTS_TYPE['Equipement reseau'] } elseif ($tu -match '^(ugw|udm|uxg|ucg)') { 'Gateway Dream Machine' } else { $mt }
            & $mettre 'Ubiquiti' ("UniFi $nat " + [string]$r.unifi.modele) ('Ubiquiti UniFi ' + [string]$r.unifi.modele) $r ([string]$r.unifi.version)
            continue
        }
        $ed = & $vendeur $r
        if (-not $ed) { continue }
        $prodId = if ($r.identite -and $r.identite.produit -and [string]$r.identite.produit -notmatch '^Adresse virtuelle') { ([string]$r.identite.produit -split ' — ')[0] } else { '' }
        if (-not $prodId -and -not $mt) { continue }   # un fabricant seul, sans sorte d'équipement connue : rien de sûr
        # le nom : le modèle reconnu (« HP LaserJet 400 M401dn »), la marque, les mots de sa sorte
        $prod = (@($prodId, $ed, $mt) | Where-Object { $_ }) -join ' '
        if ($ed -eq 'Extreme Networks Aerohive') { $prod = 'HiveOS Aerohive Extreme ' + $MOTS_TYPE['Borne Wi-Fi'] }
        if ($ed -eq 'Ekinops OneAccess') { $prod = 'OneOS OneAccess ' + $MOTS_TYPE['Routeur'] }
        $lib = if ($prodId) { $prodId } else { "$ed ($t)" }
        & $mettre $ed $prod $lib $r ''
    }
    # les autocoms (ils ne répondent pas au ping : hors de la liste des machines) — Mitel MiVoice 5000, reconnus à leur certificat
    foreach ($a in @($Autocoms)) {
        if (-not $a -or -not $a.ip -or -not $a.mitel) { continue }
        & $mettre 'Mitel Aastra' 'MiVoice 5000 IPBX PABX autocom' 'Autocoms Mitel MiVoice 5000' ([ordered]@{ ip = [string]$a.ip }) ''
    }
    # les serveurs SSH que les machines annoncent (bannière du port 22) : OpenSSH, Dropbear (bornes, onduleurs…), Mocana
    foreach ($r in $recs) {
        if (-not $r -or -not $r.bannieres) { continue }
        $b = [string]$(if ($r.bannieres -is [System.Collections.IDictionary]) { $r.bannieres['22'] } else { $r.bannieres.'22' })
        if (-not $b) { continue }
        if ($b -match '(?i)OpenSSH[_-](\d+\.\d+(?:p\d+)?)') { & $mettre 'OpenBSD' 'OpenSSH' 'OpenSSH' $r $Matches[1] }
        elseif ($b -match '(?i)dropbear(?:[_-](\d+\.\d+))?') { & $mettre 'Dropbear SSH' 'Dropbear SSH' 'Dropbear SSH' $r ([string]$Matches[1]) }
        elseif ($b -match '(?i)Mocana SSH (\d+(?:\.\d+)*)') { & $mettre 'DigiCert Mocana' 'Mocana SSH NanoSSH' 'Mocana SSH' $r $Matches[1] }
    }
    foreach ($g in $groupes.Values) {
        $vers = @(foreach ($kv in $g.vers.GetEnumerator()) { [ordered]@{ v = [string]$kv.Key; n = $kv.Value.Count; ids = @($kv.Value) } })
        & $ajouter $g.ed $g.prod $(if ($g.n -gt 1) { "$($g.lib) (×$($g.n))" } else { $g.lib }) $g.n $vers @($g.sans)
    }
    # (lot 118) les logiciels DANS les conteneurs, quand leur version exacte est connue (Get-LogicielsConteneursVeille,
    # Versions.ps1) : leur identité est « c<conteneur>|<logiciel> » ; les avis qui les visent remontent au conteneur
    foreach ($cV in @($Conteneurs)) {
        if (-not $cV -or -not $cV.v) { continue }
        & $ajouter ([string]$cV.ed) ([string]$cV.pr) ([string]$cV.lib + ' (conteneur ' + [string]$cV.conteneur + ')') 1 @([ordered]@{ v = [string]$cV.v; n = 1; ids = @('c' + [string]$cV.cle); s = [string]$cV.suivi })
    }
    return @($cat)
}

# L'exposition du parc : ce qui se voit du réseau sans rien installer, et un
# classement des sites (les plus exposés d'abord).
# (lot 165) Les versions publiées de NSClient++ (GitHub, mickem/nscp), relues une fois par jour : ce qui dit qu'un agent est
# DÉPASSÉ (Get-AgentNsclientAncien, Collecte.ps1). Sans compte : l'API publique suffit (60 requêtes par heure, une par jour
# ici). Ni brouillon ni préversion. Rend @{ ok; versions = @(@{ v; le }); erreur }.
$script:TravailVersionsNscp = {
    Set-StrictMode -Off
    $h = [System.Net.Http.HttpClient]::new(); $h.Timeout = [TimeSpan]::FromSeconds(20)
    try {
        $h.DefaultRequestHeaders.UserAgent.ParseAdd('Phare-supervision')
        $h.DefaultRequestHeaders.Accept.ParseAdd('application/vnd.github+json')
        $j = $h.GetStringAsync('https://api.github.com/repos/mickem/nscp/releases?per_page=100').GetAwaiter().GetResult() | ConvertFrom-Json -DateKind String
        $vs = @(foreach ($r in @($j)) {
                if ($r.draft -or $r.prerelease) { continue }
                $m = [regex]::Match([string]$r.tag_name, '\d+\.\d+\.\d+(\.\d+)?'); if (-not $m.Success) { continue }
                # (lot 166) une version DE SÉCURITÉ : ses notes citent un CVE ou une faille corrigée — c'est elle, et elle
                # seule, qui rend les versions plus anciennes « à risque » (une simple nouvelle version n'est qu'une info)
                $notes = [string]$r.body
                $cves = @([regex]::Matches($notes, 'CVE-\d{4}-\d{4,}') | ForEach-Object { $_.Value } | Select-Object -Unique -First 4)
                # seul un CVE cité fait une version « de sécurité » : les mots seuls trompent (la 0.26.0 renvoie à « la page des
                # correctifs de sécurité » sans en avoir ; la 0.27.0 corrige le serveur web et Checkmk, que le kit n'installe pas).
                # Une ligne « Security fixes » sans CVE est notée à part (notesSecu) : l'information le dit, sans alerte.
                $secu = [bool]$cves.Count
                $notesSecu = [bool]($notes -match '(?im)^\s*[-*#]+\s*(\S+\s*)?\**\s*security fix')
                @{ v = $m.Value; le = [string]$r.published_at; secu = $secu; cves = $cves; notesSecu = $notesSecu }
            })
        return @{ ok = [bool]$vs.Count; versions = $vs; erreur = $(if ($vs.Count) { '' } else { 'aucune version lue' }) }
    }
    catch { return @{ ok = $false; versions = @(); erreur = $_.Exception.GetBaseException().Message } }
    finally { $h.Dispose() }
}

# (lot 164) Les communautés SNMP « par défaut » encore acceptées (public, private) : une seule requête GET de sysDescr, en
# v2c puis en v1 — JAMAIS d'écriture. Toute réponse dit la communauté acceptée (une mauvaise ne reçoit rien). Une fois par
# jour, une machine après l'autre, en douceur. Rend @{ ip = [ordered]@{ public = bool; private = bool } } (les communautés
# testées seulement : celles que Phare emploie lui-même ne le sont pas).
$script:TravailSnmpDefaut = {
    param($Ips, $Communautes, $DelaiMs = 900)
    Set-StrictMode -Off
    if ($env:PHARE_DEMO -eq '1') { $Ips = @(@($Ips) | Where-Object { [string]$_ -match '^127\.' }) }   # (verrou de la démonstration)
    function _tlv([byte]$t, [byte[]]$c) { $l = $c.Length; $lb = if ($l -lt 0x80) { @([byte]$l) } else { $x = [System.Collections.Generic.List[byte]]::new(); $v = $l; while ($v -gt 0) { $x.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }; @([byte](0x80 -bor $x.Count)) + $x.ToArray() }; return @($t) + $lb + $c }
    # sysDescr.0 = 1.3.6.1.2.1.1.1.0, déjà encodé
    $oid = [byte[]](0x06, 0x08, 0x2B, 0x06, 0x01, 0x02, 0x01, 0x01, 0x01, 0x00)
    function _repond([string]$ip, [string]$comm, [int]$ver) {
        $u = [System.Net.Sockets.UdpClient]::new()
        try {
            $u.Client.ReceiveTimeout = [int]$DelaiMs; $u.Connect($ip, 161)
            $vb = _tlv 0x30 ($oid + (_tlv 0x05 @()))
            $pdu = _tlv 0xA0 ((_tlv 0x02 @([byte](Get-Random -Minimum 1 -Maximum 120))) + (_tlv 0x02 @([byte]0)) + (_tlv 0x02 @([byte]0)) + (_tlv 0x30 $vb))
            $pkt = [byte[]](_tlv 0x30 ((_tlv 0x02 @([byte]$ver)) + (_tlv 0x04 ([Text.Encoding]::ASCII.GetBytes($comm))) + $pdu))
            $null = $u.Send($pkt, $pkt.Length)
            $ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
            $r = $u.Receive([ref]$ep)
            return [bool]($r -and $r.Length -gt 0)
        } catch { return $false } finally { $u.Close() }
    }
    $res = @{}
    foreach ($ip in @($Ips)) {
        $r = [ordered]@{}
        foreach ($c in @($Communautes)) { $r[[string]$c] = [bool]((_repond ([string]$ip) ([string]$c) 1) -or (_repond ([string]$ip) ([string]$c) 0)) }
        $r['le'] = (Get-Date).ToString('o')
        $res[[string]$ip] = $r
        Start-Sleep -Milliseconds 40
    }
    return $res
}

# (lot 199, « on pourrait voir aussi le SNMPv3, pour plus de sécurité ? » — « inventaire d'abord ») QUI PARLE DÉJÀ SNMPv3 :
# la « découverte » que tout gestionnaire SNMPv3 envoie avant de s'authentifier — un GET sans utilisateur ni secret
# (noAuthNoPriv, drapeau « reportable »). Un équipement dont le moteur v3 est actif répond par un REPORT qui porte son
# identifiant de moteur (msgAuthoritativeEngineID) ; sinon il se tait. Rien n'est lu, rien n'est écrit, aucun secret ne
# part. Une fois par jour, en douceur (20 à la fois). Rend @{ ip = [ordered]@{ actif = bool; moteur = 'hex'; fab = n° IANA } }.
$script:TravailSnmpV3 = {
    param($Ips, $DelaiMs = 1200)
    Set-StrictMode -Off
    if ($env:PHARE_DEMO -eq '1') { $Ips = @(@($Ips) | Where-Object { [string]$_ -match '^127\.' }) }   # (verrou de la démonstration)
    function _len([int]$n) { if ($n -lt 0x80) { return , [byte[]]@([byte]$n) }; $b = [System.Collections.Generic.List[byte]]::new(); $v = $n; while ($v -gt 0) { $b.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }; $b.Insert(0, [byte](0x80 -bor $b.Count)); return , $b.ToArray() }
    function _tlv([byte]$t, [byte[]]$c) { if ($null -eq $c) { $c = [byte[]]@() }; $l = _len $c.Length; $r = New-Object byte[] (1 + $l.Length + $c.Length); $r[0] = $t; [Array]::Copy($l, 0, $r, 1, $l.Length); [Array]::Copy($c, 0, $r, 1 + $l.Length, $c.Length); return , $r }
    function _cat([object[]]$m) { $t = 0; foreach ($x in $m) { $t += $x.Length }; $r = New-Object byte[] $t; $p = 0; foreach ($x in $m) { [Array]::Copy([byte[]]$x, 0, $r, $p, $x.Length); $p += $x.Length }; return , $r }
    function _int([int]$v) { $b = [BitConverter]::GetBytes([int32]$v); [Array]::Reverse($b); $i = 0; while ($i -lt 3 -and (($b[$i] -eq 0 -and $b[$i + 1] -lt 0x80) -or ($b[$i] -eq 0xFF -and $b[$i + 1] -ge 0x80))) { $i++ }; return , (_tlv 0x02 ([byte[]]$b[$i..3])) }
    function _rd([byte[]]$b, [int]$p) { if ($p + 2 -gt $b.Length) { return $null }; $t = $b[$p]; $l = [int]$b[$p + 1]; $p += 2; if ($l -band 0x80) { $n = $l -band 0x7F; $l = 0; for ($i = 0; $i -lt $n; $i++) { $l = ($l -shl 8) -bor $b[$p]; $p++ } }; if ($p + $l -gt $b.Length) { return $null }; return @{ tag = $t; deb = $p; fin = $p + $l } }
    $res = @{}
    $liste = @($Ips | Where-Object { $_ })
    for ($d = 0; $d -lt $liste.Count; $d += 20) {
        $tranche = @($liste[$d..([math]::Min($d + 20, $liste.Count) - 1)])
        $envois = @{}
        foreach ($ip in $tranche) {
            $id = Get-Random -Minimum 1000 -Maximum 2000000000
            $usm = _tlv 0x30 (_cat @((_tlv 0x04 ([byte[]]@())), (_int 0), (_int 0), (_tlv 0x04 ([byte[]]@())), (_tlv 0x04 ([byte[]]@())), (_tlv 0x04 ([byte[]]@()))))
            $scoped = _tlv 0x30 (_cat @((_tlv 0x04 ([byte[]]@())), (_tlv 0x04 ([byte[]]@())), (_tlv 0xA0 (_cat @((_int $id), (_int 0), (_int 0), (_tlv 0x30 ([byte[]]@())))))))
            $glob = _tlv 0x30 (_cat @((_int $id), (_int 65507), (_tlv 0x04 ([byte[]]@(4))), (_int 3)))
            $pkt = _tlv 0x30 (_cat @((_int 3), $glob, (_tlv 0x04 $usm), $scoped))
            $u = [System.Net.Sockets.UdpClient]::new()
            try { $u.Connect([string]$ip, 161); $null = $u.Send($pkt, $pkt.Length); $envois[[string]$ip] = @{ u = $u; t = $u.ReceiveAsync() } } catch { try { $u.Dispose() } catch {}; $res[[string]$ip] = [ordered]@{ actif = $false; moteur = ''; fab = $null } }
        }
        $taches = @($envois.Values | ForEach-Object { $_.t })
        if ($taches.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$taches, $DelaiMs) } catch {} }
        foreach ($ip in @($envois.Keys)) {
            $e = $envois[$ip]; $moteur = ''; $fab = $null
            if ($e.t.Status -eq 'RanToCompletion') {
                try {
                    $b = [byte[]]$e.t.Result.Buffer
                    $s = _rd $b 0; $p = $s.deb
                    $v = _rd $b $p; $p = $v.fin                 # version (3)
                    $g = _rd $b $p; $p = $g.fin                 # msgGlobalData
                    $sp = _rd $b $p                             # msgSecurityParameters (OCTET STRING)
                    $us = _rd $b $sp.deb                        # sa séquence USM
                    $ei = _rd $b $us.deb                        # msgAuthoritativeEngineID
                    if ($ei -and $ei.fin -gt $ei.deb) {
                        $eid = [byte[]]$b[$ei.deb..($ei.fin - 1)]
                        $moteur = ($eid | ForEach-Object { '{0:x2}' -f $_ }) -join ''
                        if ($eid.Length -ge 4) { $fab = [int](([int]($eid[0] -band 0x7F) -shl 24) -bor ([int]$eid[1] -shl 16) -bor ([int]$eid[2] -shl 8) -bor [int]$eid[3]) }
                    }
                } catch {}
            }
            $res[$ip] = [ordered]@{ actif = [bool]$moteur; moteur = $moteur; fab = $fab }
            try { $e.u.Dispose() } catch {}
        }
        Start-Sleep -Milliseconds 60
    }
    return $res
}

function Get-ExpositionSecu {
    param($Hotes)
    Set-StrictMode -Off
    $recs = @($Hotes.Values | Where-Object { -not $_.local })
    $port = { param($r, [int]$n) @($r.services | Where-Object { $_ -and $_.port -and [int]$_.port -eq $n }).Count -gt 0 }
    $smb1 = @($recs | Where-Object { [string]$_.smb1 -eq 'oui' })
    # (lot 164) SNMP par défaut accepté, agents NSClient++ 0.5, et les équipements lus en SNMP v1/v2c (communauté en clair)
    $snmpDef = { param($r) [bool](($r.snmpDefaut -and ($r.snmpDefaut.public -or $r.snmpDefaut.private)) -or ($r.imprimante -and $r.imprimante.lu -and $r.imprimante.communauteParDefaut)) }
    $snmpDefautTous = @($recs | Where-Object { & $snmpDef $_ })
    # (lot 165) les imprimantes en « public » seul à part : réglage d'usine, comptées, pas d'alerte chacune
    $imprPub = { param($r) [string]$r.type -eq 'Imprimante' -and -not ($r.snmpDefaut -and $r.snmpDefaut.private) }
    $snmpDefaut = @($snmpDefautTous | Where-Object { -not (& $imprPub $_) })
    $snmpDefautImpr = @($snmpDefautTous | Where-Object { & $imprPub $_ })
    $agents05 = @($recs | Where-Object { Get-AgentNsclientAncien $_ })
    $snmpClair = @($recs | Where-Object { $_.snmpCommOk -or ($_.snmp -and $_.snmp.atteignable) -or ($_.imprimante -and $_.imprimante.lu) })
    $telnet = @($recs | Where-Object { & $port $_ 23 })
    $ftp = @($recs | Where-Object { & $port $_ 21 })
    $vnc = @($recs | Where-Object { & $port $_ 5900 })
    $sites = @{}
    $noter = {
        param($r, [int]$poids, [string]$quoi)
        $s = [string]$r.site; if (-not $s) { return }
        if (-not $sites.ContainsKey($s)) { $sites[$s] = @{ site = $s; score = 0; quoi = @{} } }
        $sites[$s].score += $poids; $sites[$s].quoi[$quoi] = 1 + [int]$sites[$s].quoi[$quoi]
    }
    $aujourdhui = (Get-Date).ToString('yyyy-MM-dd')
    foreach ($r in $recs) {
        if ([string]$r.smb1 -eq 'oui') { & $noter $r 5 'SMBv1' }
        if ($r.finSupport -and [string]$r.finSupport -lt $aujourdhui) { & $noter $r 3 'système hors support' }
        if ($r.glpi -and $r.glpi.logiciels) {
            foreach ($l in @($r.glpi.logiciels)) { if ([string]$l.g -eq 'critique') { & $noter $r 4 ([string]$l.l) } elseif ([string]$l.g -eq 'alerte') { & $noter $r 1 ([string]$l.l) } }
        }
        if ($r.versionInfra -and $r.versionInfra.gravite -eq 'critique') {
            $pi = [string]$r.versionInfra.produit
            $court = if ($pi -match 'Lights-Out|iLO') { 'console iLO' } elseif ($pi -match 'vCenter|VirtualCenter') { 'vCenter' } elseif ($pi -match 'ESXi') { 'ESXi' } else { $pi }
            & $noter $r 5 ($court + ' à faille exploitable')
        }
        if ((& $port $r 23) -or (& $port $r 5900)) { & $noter $r 2 'administration en clair' }
        if ((& $snmpDef $r) -and -not (& $imprPub $r)) { & $noter $r 3 'SNMP par défaut' }          # (lot 164 ; 165 : sans les imprimantes en « public »)
        if (Get-AgentNsclientAncien $r) { & $noter $r 3 'agent NSClient++ 0.5' }
    }
    $classement = @($sites.Values | Sort-Object { -$_.score } | Select-Object -First 12 | ForEach-Object {
            [ordered]@{ site = $_.site; score = $_.score
                detail = @($_.quoi.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 4 | ForEach-Object { [ordered]@{ quoi = $_.Key; n = $_.Value } }) }
        })
    return [ordered]@{ smb1 = $smb1.Count; smb1Testes = @($recs | Where-Object { $_.smb1 }).Count; telnet = $telnet.Count; ftp = $ftp.Count; vnc = $vnc.Count; sites = $classement
        # (lot 164)
        agentDerniere = [string](@(@($script:NscpVersions) | Where-Object { $_ -and $_.v } | Sort-Object { try { [version]([regex]::Match([string]$_.v, '\d+\.\d+\.\d+(\.\d+)?').Value) } catch { [version]'0.0' } } -Descending | Select-Object -First 1).v)   # (lot 165)
        agentsMaj = (Get-MajNsclient -Hotes $Hotes)   # (lot 166) l'information « nouvelle version disponible », sans risque connu
        snmpDefaut = $snmpDefaut.Count; snmpDefautImprimantes = $snmpDefautImpr.Count; snmpDefautTestes = @($recs | Where-Object { $_.snmpDefaut }).Count; agentsAnciens = $agents05.Count; snmpClair = $snmpClair.Count
        # (lot 199, l'inventaire SNMPv3) parmi les équipements lus en v1/v2c, ceux dont le moteur v3 répond déjà (prêts pour
        # la bascule : un utilisateur v3 à créer), par modèle — les autres sont à activer d'abord, ou ne le savent pas
        # (lot 200) sans les appareils UniFi : le contrôleur les décrit, Phare ne les lit pas en SNMP
        snmpV3Testes = @($snmpClair | Where-Object { $_.snmpV3 -and -not $_.unifi }).Count
        snmpV3Prets = @($snmpClair | Where-Object { $_.snmpV3 -and $_.snmpV3.actif -and -not $_.unifi }).Count
        snmpV3ParModele = @($snmpClair | Where-Object { $_.snmpV3 -and -not $_.unifi } | Group-Object { if ($_.identite -and $_.identite.produit) { [string]$_.identite.produit } else { [string]$_.type } } | Sort-Object Count -Descending | Select-Object -First 30 | ForEach-Object {
                $pasPrets = @($_.Group | Where-Object { -not $_.snmpV3.actif })
                [ordered]@{ modele = [string]$_.Name; n = $_.Count; prets = $_.Count - $pasPrets.Count
                    sans = @($pasPrets | Select-Object -First 6 | ForEach-Object { [ordered]@{ ip = [string]$_.ip; nom = [string]$_.nom; site = [string]$_.site } }) } })
        # (lot 167, « aucune alerte, tout dans Sécurité ») la liste des appareils, pour la marche à suivre de la page
        snmpDefautListe = @($snmpDefaut | Sort-Object { [string]$_.type }, { [string]$_.site }, { [string]$_.nom } | Select-Object -First 300 | ForEach-Object {
                [ordered]@{ ip = [string]$_.ip; nom = [string]$_.nom; site = [string]$_.site; type = [string]$_.type
                    public = [bool](($_.snmpDefaut -and $_.snmpDefaut.public) -or ($_.imprimante -and $_.imprimante.lu -and $_.imprimante.communauteParDefaut)); private = [bool]($_.snmpDefaut -and $_.snmpDefaut.private) } })
        # (lot 188, « tout rassembler dans le même bloc ») les imprimantes en « public » seul (lecture seule, réglage d'usine) :
        # leur liste aussi, dans le bloc « SNMP par défaut », sous les appareils à corriger d'abord
        snmpDefautImprListe = @($snmpDefautImpr | Sort-Object { [string]$_.site }, { [string]$_.nom } | Select-Object -First 300 | ForEach-Object {
                [ordered]@{ ip = [string]$_.ip; nom = [string]$_.nom; site = [string]$_.site; type = [string]$_.type; public = $true; private = $false } }) }
}
