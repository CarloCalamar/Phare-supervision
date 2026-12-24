# L'ASSISTANT DE PREMIER DÉMARRAGE (lot 171, 27/11/2026, sa demande : « lors de la 1re installation, avant de pouvoir se
# connecter, Phare qui demande les infos de base ? communauté SNMP, sous-réseaux, switchs, routeur, VLAN… » ; choisi sur
# maquette : étapes à gauche, code d'installation, premier relevé tout de suite).
#
# - Tant que Phare n'est pas configuré (pas de donnees/installation.json, et une organisation encore « Mon organisation »),
#   il tire un CODE D'INSTALLATION à usage unique, affiché seulement dans sa console (docker compose logs phare). La page
#   le demande avant tout ; 5 codes faux bloquent l'adresse quelques minutes (comme la connexion).
# - Ce que l'assistant enregistre va dans donnees/ (config.json est en lecture seule dans le conteneur) :
#     config-assistant.json  organisation, sites (+ bâtiment), relevé des sous-réseaux de l'AD, annuaire, connexion, télé
#     acces.json             communautés SNMP et mots de passe des agents (lisible par son seul propriétaire)
#     profil-reseau.json     les conventions d'adressage (moteur/Profil.ps1)
#     adressage.json         les switchs et routeurs connus (classés une fois, comme à la main)
#     installation.json      { faite ; le ; par } : l'assistant ne se rouvre plus
#   Au démarrage, config-assistant.json est appliqué PAR-DESSUS config.json pour ce qu'il règle (Merge-ConfigAssistant).
# - Une installation existante (organisation déjà nommée) est marquée faite d'office : l'assistant ne s'y ouvre jamais.

function Get-FichierInstallation { param([string]$Dossier, [string]$Nom) return (Join-Path $Dossier $Nom) }

function Read-JsonInstallation {
    param([string]$Chemin)
    if (-not $Chemin -or -not [IO.File]::Exists($Chemin)) { return $null }
    try { return ([IO.File]::ReadAllText($Chemin) | ConvertFrom-Json) } catch { return $null }
}

function Write-JsonInstallation {
    # -Prive (lot 203) : lisible par son seul propriétaire, comme acces.json — config-assistant.json garde le mot de
    # passe du compte de service de l'annuaire
    param([string]$Chemin, $Objet, [switch]$Prive)
    $tmp = "$Chemin.tmp"
    $octets = [Text.UTF8Encoding]::new($false).GetBytes(($Objet | ConvertTo-Json -Depth 10))
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
    if ($Prive -and ($IsLinux -or $IsMacOS)) {
        $o = [IO.FileStreamOptions]::new(); $o.Mode = [IO.FileMode]::CreateNew; $o.Access = [IO.FileAccess]::Write
        $o.UnixCreateMode = [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite
        $fs = [IO.FileStream]::new($tmp, $o)
        try { $fs.Write($octets, 0, $octets.Length) } finally { $fs.Dispose() }
    }
    else { [IO.File]::WriteAllBytes($tmp, $octets) }
    [IO.File]::Move($tmp, $Chemin, $true)
}

# Phare a-t-il besoin de l'assistant ? (une configuration déjà faite est marquée, une fois pour toutes)
function Test-InstallationNecessaire {
    param($Config, [string]$Dossier)
    Set-StrictMode -Off
    $f = Get-FichierInstallation $Dossier 'installation.json'
    $i = Read-JsonInstallation $f
    if ($i) { return -not [bool]$i.faite }
    $nom = ''; try { $nom = [string]$Config.organisation.nom } catch {}
    if ($nom -and $nom -ne 'Mon organisation') {
        try { if (-not (Test-Path -LiteralPath $Dossier)) { New-Item -ItemType Directory -Path $Dossier -Force | Out-Null }; Write-JsonInstallation $f ([ordered]@{ faite = $true; le = (Get-Date).ToString('o'); par = 'configuration existante' }) } catch {}
        return $false
    }
    return $true
}

# un code de 8 caractères, sans les signes qu'on confond (0/O, 1/I/L) : « K7Q4-9XWM »
function New-CodeInstallation {
    $alpha = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'
    $o = [Security.Cryptography.RandomNumberGenerator]::GetBytes(8)
    $c = -join ($o | ForEach-Object { $alpha[$_ % $alpha.Length] })
    return $c.Substring(0, 4) + '-' + $c.Substring(4, 4)
}
function Test-CodeInstallation {
    param([string]$Recu, [string]$Attendu)
    $n = { param($s) ([string]$s).ToUpperInvariant() -replace '[^A-Z0-9]', '' }
    $a = & $n $Attendu; $r = & $n $Recu
    if (-not $a -or $r.Length -ne $a.Length) { return $false }
    return [Security.Cryptography.CryptographicOperations]::FixedTimeEquals([Text.Encoding]::ASCII.GetBytes($r), [Text.Encoding]::ASCII.GetBytes($a))
}

# ce que le serveur sait de son réseau : ses adresses (et leur réseau), sa passerelle, ses DNS, son suffixe DNS
function Get-DetectionInstallation {
    Set-StrictMode -Off
    $ad = [System.Collections.Generic.List[object]]::new(); $gw = [System.Collections.Generic.List[string]]::new()
    $dns = [System.Collections.Generic.List[string]]::new(); $suffixe = ''
    foreach ($ni in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($ni.OperationalStatus -ne 'Up' -or $ni.NetworkInterfaceType -eq 'Loopback' -or $ni.Name -match '^(docker|br-|veth|virbr|lo)') { continue }
        $pr = $null; try { $pr = $ni.GetIPProperties() } catch { continue }
        foreach ($u in $pr.UnicastAddresses) {
            if ($u.Address.AddressFamily -ne 'InterNetwork') { continue }
            $ip = $u.Address.ToString(); $lg = [int]$u.PrefixLength
            if ($ip -like '169.254.*' -or $lg -le 0 -or $lg -gt 32) { continue }
            $o = $u.Address.GetAddressBytes(); $m = [uint32]0; foreach ($b in $o) { $m = ($m -shl 8) -bor $b }
            $masque = if ($lg -eq 32) { [uint32]::MaxValue } else { [uint32]((([uint64]1 -shl 32) - 1) -bxor ((([uint64]1) -shl (32 - $lg)) - 1)) }
            $r = $m -band $masque
            $cidr = '{0}.{1}.{2}.{3}/{4}' -f (($r -shr 24) -band 255), (($r -shr 16) -band 255), (($r -shr 8) -band 255), ($r -band 255), $lg
            $ad.Add([ordered]@{ ip = $ip; prefixe = $lg; cidr = $cidr; interface = $ni.Name })
        }
        foreach ($g in $pr.GatewayAddresses) { if ($g.Address.AddressFamily -eq 'InterNetwork' -and $g.Address.ToString() -ne '0.0.0.0' -and -not $gw.Contains($g.Address.ToString())) { $gw.Add($g.Address.ToString()) } }
        foreach ($d in $pr.DnsAddresses) { if ($d.AddressFamily -eq 'InterNetwork' -and -not $dns.Contains($d.ToString()) -and $d.ToString() -notlike '127.*') { $dns.Add($d.ToString()) } }
        if (-not $suffixe -and $pr.DnsSuffix) { $suffixe = [string]$pr.DnsSuffix }
    }
    if (-not $suffixe -and [IO.File]::Exists('/etc/resolv.conf')) {
        $l = @(Get-Content '/etc/resolv.conf' -ErrorAction SilentlyContinue | Where-Object { $_ -match '^\s*(search|domain)\s+(\S+)' })
        if ($l.Count -and $l[0] -match '^\s*(search|domain)\s+(\S+)') { $suffixe = $Matches[2] }
    }
    return [ordered]@{ adresses = @($ad); passerelles = @($gw); dns = @($dns); domaine = $suffixe; serveur = [Environment]::MachineName }
}

# un GET de sysDescr (lecture seule) : le texte de l'équipement, ou $null — pour l'essai d'une communauté dans l'assistant
function Test-SnmpInstallation {
    param([string]$Ip, [string]$Communaute, [int]$DelaiMs = 1500)
    function _tlv([byte]$t, [byte[]]$c) { $l = $c.Length; $lb = if ($l -lt 0x80) { @([byte]$l) } else { $x = [System.Collections.Generic.List[byte]]::new(); $v = $l; while ($v -gt 0) { $x.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }; @([byte](0x80 -bor $x.Count)) + $x.ToArray() }; return @($t) + $lb + $c }
    $oid = [byte[]](0x06, 0x08, 0x2B, 0x06, 0x01, 0x02, 0x01, 0x01, 0x01, 0x00)
    foreach ($ver in 1, 0) {
        $u = [System.Net.Sockets.UdpClient]::new()
        try {
            $u.Client.ReceiveTimeout = $DelaiMs; $u.Connect($Ip, 161)
            $pdu = _tlv 0xA0 ((_tlv 0x02 @([byte](Get-Random -Minimum 1 -Maximum 120))) + (_tlv 0x02 @([byte]0)) + (_tlv 0x02 @([byte]0)) + (_tlv 0x30 (_tlv 0x30 ($oid + (_tlv 0x05 @())))))
            $pkt = [byte[]](_tlv 0x30 ((_tlv 0x02 @([byte]$ver)) + (_tlv 0x04 ([Text.Encoding]::ASCII.GetBytes($Communaute))) + $pdu))
            $null = $u.Send($pkt, $pkt.Length)
            $ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
            $r = $u.Receive([ref]$ep)
            if (-not $r -or -not $r.Length) { continue }
            # la valeur : ce qui suit l'OID de sysDescr dans la réponse (une OCTET STRING)
            for ($i = 0; $i -le $r.Length - $oid.Length - 2; $i++) {
                $ok = $true; for ($j = 0; $j -lt $oid.Length; $j++) { if ($r[$i + $j] -ne $oid[$j]) { $ok = $false; break } }
                if (-not $ok) { continue }
                $p = $i + $oid.Length
                if ($r[$p] -ne 0x04) { break }
                $n = [int]$r[$p + 1]; $d = $p + 2
                if ($n -band 0x80) { $k = $n -band 0x7F; $n = 0; for ($q = 0; $q -lt $k; $q++) { $n = ($n -shl 8) -bor $r[$d + $q] }; $d += $k }
                $n = [Math]::Min($n, $r.Length - $d)
                return ([Text.Encoding]::UTF8.GetString($r, $d, $n) -replace '[\x00-\x1F]', ' ').Trim()
            }
            return '(réponse reçue)'
        } catch { } finally { $u.Close() }
    }
    return $null
}

# ce qu'enregistre l'assistant (le corps reçu de la page, déjà en objet) ; rend les fichiers écrits
function Save-Installation {
    param($D, [string]$Dossier, [string]$Par)
    Set-StrictMode -Off
    if (-not (Test-Path -LiteralPath $Dossier)) { New-Item -ItemType Directory -Path $Dossier -Force | Out-Null }
    $ecrits = [System.Collections.Generic.List[string]]::new()
    $ipOk = { param($s) [string]$s -match '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$' -and -not (@($Matches[1..4] | Where-Object { [int]$_ -gt 255 }).Count) }
    $cidrOk = { param($s) $p = ([string]$s).Split('/'); $p.Count -eq 2 -and (& $ipOk $p[0]) -and $p[1] -match '^\d{1,2}$' -and [int]$p[1] -ge 8 -and [int]$p[1] -le 32 }
    # (une liste : « a, b; c » ou un tableau — -split, car .Split(@(',', ';', ' ')) prend le tableau pour UN séparateur)
    $liste = { param($v) @(@($v) | ForEach-Object { [string]$_ -split '[,;\s]+' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $num = { param($v) if ($null -eq $v -or "$v" -eq '') { $null } elseif ("$v" -match '^\d{1,4}$') { [int]$v } else { $null } }

    # 1. organisation, sites, annuaire, connexion, télé
    $sites = @(foreach ($s in @($D.sites)) {
            if (-not $s -or -not (& $cidrOk $s.cidr)) { continue }
            $o3 = ([string]$s.cidr).Split('/')[0].Split('.')[2]
            $t = if ([string]$s.type -in @('site', 'serveurs', 'datacenter', 'vpn', 'dmz')) { [string]$s.type } else { 'site' }
            [ordered]@{ code = $(if ($s.code) { [string]$s.code } else { $o3 }); nom = $(if ($s.nom) { ([string]$s.nom).Trim() } else { [string]$s.cidr }); cidr = [string]$s.cidr; type = $t; batiment = ([string]$s.batiment).Trim() }
        })
    $ann = $D.annuaire; $tele = $D.tele
    $cfg = [ordered]@{
        organisation = [ordered]@{ nom = ([string]$D.organisation.nom).Trim(); sigle = ([string]$D.organisation.sigle).Trim() }
        sites = @($sites)
        decouverte = [ordered]@{ planification = [ordered]@{ actif = $true; toutesLesMinutes = 120; sousReseaux = @(if ($D.prendreAnnuaire) { 'annuaire' }) } }
        annuaire = [ordered]@{ serveurs = @(& $liste $ann.serveurs | Where-Object { $_ }); port = 636; domaine = ([string]$ann.domaine).Trim(); compte = ([string]$ann.compte).Trim(); motDePasse = [string]$ann.motDePasse; certificat = 'empreinte' }
        auth = [ordered]@{ actif = [bool]$ann.connexion; groupe = ([string]$ann.groupe).Trim(); lectureProtegee = [bool]($ann.connexion -and $ann.lectureProtegee) }
        dnsServeurs = @(& $liste $D.dns | Where-Object { & $ipOk $_ })
    }
    Write-JsonInstallation (Get-FichierInstallation $Dossier 'config-assistant.json') $cfg -Prive; $ecrits.Add('config-assistant.json')
    $adrTele = @(& $liste $tele.adresses | Where-Object { & $ipOk $_ })
    if ($adrTele.Count) { $null = Save-AdressesTele -Chemin (Get-FichierInstallation $Dossier 'tele.json') -Adresses $adrTele -Par $Par; $ecrits.Add('tele.json') }

    # 2. communautés SNMP et mots de passe des agents (Acces.ps1, lisible par son seul propriétaire)
    $comms = @(& $liste $D.snmp.communautes | Select-Object -Unique)
    $mdpA = [string]$D.agent.motDePasse
    if ($comms.Count -or $mdpA) {
        $acc = [ordered]@{
            snmp = [ordered]@{ communautes = @($i = 0; foreach ($c in $comms) { $i++; [ordered]@{ id = (New-IdAcces); nom = "Communauté $i"; valeur = $c } }) }
            agent = [ordered]@{ motsDePasse = @(if ($mdpA) { [ordered]@{ id = (New-IdAcces); nom = 'Agents'; valeur = $mdpA } }); port = $(if (& $num $D.agent.port) { & $num $D.agent.port } else { 12489 }) }
            modifie = [ordered]@{ par = $Par; le = (Get-Date).ToString('o') }
        }
        if (Save-Acces -Acces $acc -Chemin (Get-FichierInstallation $Dossier 'acces.json')) { $ecrits.Add('acces.json') }
    }

    # 3. le profil réseau (moteur/Profil.ps1) : seulement ce qui a été dit
    $cv = $D.conventions
    $pr = [ordered]@{ _aide = "Profil réseau écrit par l'assistant de premier démarrage le $((Get-Date).ToString('dd/MM/yyyy')). Modèle commenté : profil-reseau.exemple.json." }
    $ro = & $num $cv.routeur
    if ($null -ne $ro) { $pr.routeurs = [ordered]@{ dernierOctet = $ro; physiques = @(& $liste $cv.physiques | ForEach-Object { & $num $_ } | Where-Object { $null -ne $_ }) } }
    $sd = & $num $cv.switchDebut; $sf = & $num $cv.switchFin
    if ($null -ne $sd) { $pr.switchs = [ordered]@{ debut = $sd; fin = $(if ($null -ne $sf) { $sf } else { $sd }) } }
    if ($cv.telReseau -and ([string]$cv.telReseau) -match '\{n\}') {
        $pr.telephonie = [ordered]@{ site = [string]$cv.siteModele; reseau = [string]$cv.telReseau; autocom = [string]$cv.telAutocom; vlan = $(if (& $num $cv.vlanVoix) { & $num $cv.vlanVoix } else { 100 }) }
    }
    $pr.vlans = [ordered]@{ site = $(if ($null -ne (& $num $cv.vlanSite)) { & $num $cv.vlanSite } else { 1 }); wifi = (& $num $cv.vlanWifi); usagers = (& $num $cv.vlanUsagers) }
    $pr.zonesServeurs = @(& $liste $cv.zonesServeurs | Where-Object { & $cidrOk $_ })
    $pr.dmz = @($sites | Where-Object { $_.type -eq 'dmz' } | ForEach-Object { $_.cidr })
    $vpn = [ordered]@{}; foreach ($s in @($sites | Where-Object { $_.type -eq 'vpn' })) { $vpn[$s.cidr] = $s.nom }; $pr.vpn = $vpn
    $pr.noms = [ordered]@{ lieuTele = ([string]$tele.lieu).Trim() }
    Write-JsonInstallation (Get-FichierInstallation $Dossier 'profil-reseau.json') $pr; $ecrits.Add('profil-reseau.json')

    # 4. les switchs et routeurs connus : le document d'adressage, appliqué une fois comme un classement à la main
    $TYPES = @{ switch = 'Equipement reseau'; routeur = 'Routeur'; parefeu = 'Pare-feu'; borne = 'Borne Wi-Fi'; onduleur = 'Onduleur' }
    $eqs = @(foreach ($e in @($cv.equipements)) { if ($e -and (& $ipOk $e.ip) -and $TYPES.ContainsKey([string]$e.type)) { [ordered]@{ ip = [string]$e.ip; nom = ([string]$e.nom).Trim(); note = "déclaré à l'installation"; type = $TYPES[[string]$e.type] } } })
    if ($eqs.Count) { Write-JsonInstallation (Get-FichierInstallation $Dossier 'adressage.json') @($eqs); $ecrits.Add('adressage.json') }

    Write-JsonInstallation (Get-FichierInstallation $Dossier 'installation.json') ([ordered]@{ faite = $true; le = (Get-Date).ToString('o'); par = $Par; fichiers = @($ecrits) })
    $ecrits.Add('installation.json')
    return @($ecrits)
}

# (lot 171, « si la télé change d'IP, je peux le régler depuis l'interface web ? ») les adresses des télés, en lecture
# libre : donnees/tele.json, réglé depuis Réglages › Télé ou l'assistant, AJOUTÉ à auth.lectureLibre de config.json
# (lot 277, revue du 11/12) une adresse de télé, ou une PETITE plage (/24 au plus large) : « 0.0.0.0/0 », accepté jusqu'ici
# par un appel direct de l'API, ouvrait la lecture sans connexion à tout le réseau. La page n'envoie que des adresses seules ;
# phare-connexion.sh écrit « adresse/32 ». Les plages plus larges restent possibles dans config.json (auth.lectureLibre).
function Test-AdresseTele {
    param([string]$A)
    if ($A -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?:/(\d{1,2}))?$') { return $false }
    foreach ($k in 1..4) { if ([int]$Matches[$k] -gt 255) { return $false } }
    if ($Matches.ContainsKey(5) -and ([int]$Matches[5] -lt 24 -or [int]$Matches[5] -gt 32)) { return $false }
    return $true
}
function Read-AdressesTele {
    param([string]$Chemin)
    $j = Read-JsonInstallation $Chemin
    if (-not $j) { return @() }
    return @(@($j.adresses) | ForEach-Object { [string]$_ } | Where-Object { Test-AdresseTele $_ } | Select-Object -Unique)
}
function Save-AdressesTele {
    param([string]$Chemin, [string[]]$Adresses, [string]$Par)
    $l = @(@($Adresses) | ForEach-Object { ([string]$_).Trim() } | Where-Object { Test-AdresseTele $_ } | Select-Object -Unique)
    Write-JsonInstallation $Chemin ([ordered]@{ adresses = @($l); ronds = @(Read-RondsTele $Chemin); paysage = (Read-PaysageTele $Chemin); modifie = [ordered]@{ par = $Par; le = (Get-Date).ToString('o') } })
    return @($l)
}
# (ADRIA, 23/12, « dans les réglages de la télé, faudrait qu'on puisse choisir les petits ronds qu'on souhaite voir apparaître ») les
# ronds de l'écran « Tout fonctionne », dans l'ordre : les mêmes clés que ceux de l'accueil (Get-RondsPropres, Auth.ps1), 8 au plus.
# Aucun : la télé choisit seule, comme avant. Ils vivent dans le même fichier que les adresses : régler l'un garde l'autre.
function Read-RondsTele {
    param([string]$Chemin)
    $j = Read-JsonInstallation $Chemin
    if (-not $j -or -not ($j.PSObject.Properties.Name -contains 'ronds')) { return @() }
    $l = Get-RondsPropres @($j.ronds)
    return @($l)
}
function Save-RondsTele {
    param([string]$Chemin, $Ronds, [string]$Par)
    $l = Get-RondsPropres @($Ronds)
    Write-JsonInstallation $Chemin ([ordered]@{ adresses = @(Read-AdressesTele $Chemin); ronds = @($l); paysage = (Read-PaysageTele $Chemin); modifie = [ordered]@{ par = $Par; le = (Get-Date).ToString('o') } })
    return @($l)
}
# (ADRIA, 23/12, « sur la télé je veux aussi le style panorama ») le paysage de ce même écran : littoral (le dessin) ou panorama (les images)
function Read-PaysageTele {
    param([string]$Chemin)
    $j = Read-JsonInstallation $Chemin
    if ($j -and ($j.PSObject.Properties.Name -contains 'paysage') -and [string]$j.paysage -ceq 'panorama') { return 'panorama' }
    return 'littoral'
}
function Save-PaysageTele {
    param([string]$Chemin, [string]$Paysage, [string]$Par)
    $p = if ($Paysage -ceq 'panorama') { 'panorama' } else { 'littoral' }
    Write-JsonInstallation $Chemin ([ordered]@{ adresses = @(Read-AdressesTele $Chemin); ronds = @(Read-RondsTele $Chemin); paysage = $p; modifie = [ordered]@{ par = $Par; le = (Get-Date).ToString('o') } })
    return $p
}

# au démarrage : ce que l'assistant a réglé passe PAR-DESSUS config.json (organisation, sites, relevé, annuaire, connexion, DNS)
function Merge-ConfigAssistant {
    param($Config, [string]$Dossier)
    Set-StrictMode -Off
    $fA = Get-FichierInstallation $Dossier 'config-assistant.json'
    $a = Read-JsonInstallation $fA
    if (-not $a) { return $Config }
    # (lot 203) un fichier écrit par une version d'avant reste lisible par tous : il garde le mot de passe du compte de service
    if ($IsLinux -or $IsMacOS) { try { [IO.File]::SetUnixFileMode($fA, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite) } catch {} }
    if (-not $Config) { $Config = [pscustomobject]@{} }
    $poser = { param($o, [string]$k, $v) if ($o.PSObject.Properties.Name -contains $k) { $o.$k = $v } else { $o | Add-Member -NotePropertyName $k -NotePropertyValue $v } }
    foreach ($k in 'organisation', 'sites', 'dnsServeurs') { if ($a.PSObject.Properties.Name -contains $k -and $null -ne $a.$k) { & $poser $Config $k $a.$k } }
    foreach ($k in 'annuaire', 'auth') {
        if (-not ($a.PSObject.Properties.Name -contains $k) -or -not $a.$k) { continue }
        if (-not ($Config.PSObject.Properties.Name -contains $k) -or -not $Config.$k) { & $poser $Config $k ([pscustomobject]@{}) }
        foreach ($p in $a.$k.PSObject.Properties) {
            # (lot 203) une case NON cochée dans l'assistant n'éteint pas ce que config.json allume : on peut
            # exiger la connexion plus tard par « auth.actif »: true dans config.json, sans refaire l'assistant
            if ($k -eq 'auth' -and $p.Name -in 'actif', 'lectureProtegee' -and -not $p.Value) { continue }
            & $poser $Config.$k $p.Name $p.Value
        }
    }
    if ($a.decouverte -and $a.decouverte.planification) {
        if (-not ($Config.PSObject.Properties.Name -contains 'decouverte') -or -not $Config.decouverte) { & $poser $Config 'decouverte' ([pscustomobject]@{}) }
        & $poser $Config.decouverte 'planification' $a.decouverte.planification
    }
    return $Config
}
