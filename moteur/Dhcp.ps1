# Dhcp.ps1 — les baux DHCP des serveurs Windows (lot 117, 24/11/2026).
#
# Sa demande : « Phare ne pourrait pas voir dans le DHCP ? » puis « oui, prépare le branchement ».
#
# Phare tourne sous Linux, dans un conteneur : il ne peut pas lire le DHCP de Windows (AD1 et AD2, 94 étendues).
# Une tâche planifiée sur chaque serveur DHCP (outils/dhcp/Phare-Baux-DHCP.ps1, toutes les 15 minutes) lui ENVOIE
# ses baux actifs en HTTPS (POST /api/dhcp), avec un jeton (config.json, section « dhcp ») et depuis une adresse
# permise (dhcp.sources). Phare ne reçoit aucun droit sur le DHCP : il lit ce qu'on lui envoie. Chaque envoi est
# validé, réduit à l'essentiel, puis écrit dans donnees/dhcp/<serveur>.json ; le relevé le relit chaque minute et
# s'en sert, au reclassement (toutes les 30 min), pour une machine que rien d'autre n'identifie :
#   - le fabricant de sa carte réseau (registre IEEE, Get-FabricantMac) : Phare n'a pas la MAC des machines des sites
#     distants (il les interroge à travers les routeurs) — un TPE Verifone, une centrale d'alarme Ajax… ;
#   - le nom que l'appareil se donne (option 12 du DHCP), pour le classement (conventions de nommage du parc,
#     annuaire : un poste du domaine inscrit son nom complet) et pour l'affichage ;
#   - une adresse MAC privée (tirée au hasard) : un téléphone ou une tablette.
# Vie privée : le nom d'un appareil à MAC privée n'est ni envoyé (le script s'en abstient) ni gardé ; celui d'un
# téléphone reconnu à son fabricant n'est pas gardé non plus (« iPhone de … »).
#Requires -Version 7.2

Set-StrictMode -Version Latest

$script:DHCP_TAILLE_MAX = 8MB        # 94 étendues, quelques milliers de baux : ~1 Mo
$script:DHCP_BAUX_MAX = 60000
$script:DHCP_FRAICHEUR_MIN = 120     # au-delà, un envoi ne compte plus : la tâche s'est arrêtée, ses baux ont pu être rendus

# Un jeton comparé en temps constant (pas de réponse plus rapide pour un début juste).
function Test-JetonDhcp {
    param([string]$Recu, [string]$Attendu)
    if (-not $Attendu -or $Attendu.Length -lt 32 -or -not $Recu) { return $false }
    $a = [Text.Encoding]::UTF8.GetBytes($Recu); $b = [Text.Encoding]::UTF8.GetBytes($Attendu)
    return [System.Security.Cryptography.CryptographicOperations]::FixedTimeEquals($a, $b)
}

# Une adresse IPv4 écrite proprement, ou ''.
function ConvertTo-Ipv4Dhcp {
    param([string]$Texte)
    $t = ([string]$Texte).Trim()
    if ($t -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') { return '' }
    foreach ($k in 1..4) { if ([int]$Matches[$k] -gt 255) { return '' } }
    return (1..4 | ForEach-Object { [int]$Matches[$_] }) -join '.'
}

# Une adresse MAC Ethernet (6 octets) en minuscules, séparée par « : », ou '' (un ClientId qui n'en est pas une).
function ConvertTo-MacDhcp {
    param([string]$Texte)
    $h = ([string]$Texte -replace '[^0-9A-Fa-f]', '').ToLowerInvariant()
    if ($h.Length -ne 12) { return '' }
    return ($h -split '(..)' | Where-Object { $_ }) -join ':'
}

# Le bit « administrée localement » du premier octet : une adresse tirée au hasard (téléphones, tablettes).
function Test-MacPriveeDhcp {
    param([string]$Mac)
    try { return [bool]([Convert]::ToInt32($Mac.Substring(0, 2), 16) -band 2) } catch { return $false }
}

# L'envoi d'un serveur DHCP, validé et normalisé : rend { serveur; genere; baux[]; ecartes }. Chaque bail :
# ip, mac, nom (gardé complet : « PO0154.FMT.local » se retrouve dans l'annuaire), reserve, expire, etendue.
# Seuls les baux ACTIFS (et les réservations actives) sont gardés. Lève une erreur lisible si l'envoi ne se lit pas.
function ConvertFrom-EnvoiDhcp {
    param([Parameter(Mandatory)][string]$Corps, [string]$Source = '')
    $j = $Corps | ConvertFrom-Json -DateKind String -ErrorAction Stop
    if ($null -eq $j -or $j -is [array]) { throw 'un objet { serveur, genere, baux } est attendu' }
    $nomsJ = @($j.PSObject.Properties.Name)
    if ($nomsJ -notcontains 'baux') { throw 'la liste « baux » manque' }
    $serveur = if ($nomsJ -contains 'serveur') { ([string]$j.serveur) -replace '[^A-Za-z0-9_-]', '' } else { '' }
    if (-not $serveur) { $serveur = 'dhcp-' + (([string]$Source) -replace '[^0-9]', '-') }
    if ($serveur.Length -gt 40) { $serveur = $serveur.Substring(0, 40) }
    $genere = if ($nomsJ -contains 'genere') { [string]$j.genere } else { '' }
    $liste = [System.Collections.Generic.List[object]]::new(); $ecartes = 0
    foreach ($b in @($j.baux)) {
        if ($null -eq $b -or $b -is [string]) { $ecartes++; continue }
        $p = @($b.PSObject.Properties.Name)
        $val = { param($n) if ($p -contains $n -and $null -ne $b.$n) { [string]$b.$n } else { '' } }
        $ip = ConvertTo-Ipv4Dhcp (& $val 'ip')
        $mac = ConvertTo-MacDhcp (& $val 'mac')
        $etat = & $val 'etat'
        if (-not $ip -or -not $mac -or $etat -notin @('Active', 'ActiveReservation')) { $ecartes++; continue }
        # vie privée : pas de nom pour une adresse tirée au hasard (le script ne l'envoie pas ; au cas où)
        $nom = ''
        if (-not (Test-MacPriveeDhcp $mac)) {
            $nom = ((& $val 'nom') -replace '[^\w.-]', '').Trim('.')
            if ($nom.Length -gt 80) { $nom = $nom.Substring(0, 80) }
        }
        $expire = & $val 'expire'
        if ($expire) { $d = [datetime]::MinValue; if (-not [datetime]::TryParse($expire, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$d)) { $expire = '' } else { $expire = $d.ToString('o') } }
        $liste.Add([ordered]@{ ip = $ip; mac = $mac; nom = $nom; reserve = ($etat -eq 'ActiveReservation'); expire = $expire; etendue = (ConvertTo-Ipv4Dhcp (& $val 'etendue')) })
        if ($liste.Count -ge $script:DHCP_BAUX_MAX) { break }
    }
    return [ordered]@{ serveur = $serveur; genere = $genere; baux = @($liste.ToArray()); ecartes = $ecartes }
}

# L'envoi écrit dans le dossier des baux, un fichier par serveur, d'un coup (fichier temporaire puis renommage).
function Save-EnvoiDhcp {
    param([Parameter(Mandatory)]$Envoi, [Parameter(Mandatory)][string]$Dossier, [string]$Source = '', [datetime]$Maintenant = (Get-Date))
    if (-not [IO.Directory]::Exists($Dossier)) { [void][IO.Directory]::CreateDirectory($Dossier) }
    $f = Join-Path $Dossier ([string]$Envoi.serveur + '.json')
    $doc = [ordered]@{ serveur = [string]$Envoi.serveur; source = $Source; recuLe = $Maintenant.ToString('o'); genere = [string]$Envoi.genere; baux = @($Envoi.baux) }
    [IO.File]::WriteAllText("$f.tmp", (ConvertTo-Json -InputObject $doc -Depth 4 -Compress))
    [IO.File]::Move("$f.tmp", $f, $true)
    return $f
}

# Les baux de tous les serveurs, réunis par adresse. Rend $null s'il n'y a encore aucun envoi (rien d'installé),
# sinon { parIp = @{ ip -> { mac; nom; reserve; expire; serveur } }; serveurs = @({ serveur; recuLe; baux; perime; erreur }) }.
# Un envoi plus vieux que -FraicheurMinutes ne compte plus. Deux serveurs pour la même adresse (basculement) : la
# réservation l'emporte, sinon le bail qui expire le plus tard.
function Read-BauxDhcp {
    param([Parameter(Mandatory)][string]$Dossier, [int]$FraicheurMinutes = $script:DHCP_FRAICHEUR_MIN, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not [IO.Directory]::Exists($Dossier)) { return $null }
    $fichiers = @([IO.Directory]::GetFiles($Dossier, '*.json'))
    if (-not $fichiers.Count) { return $null }
    $parIp = @{}; $serveurs = [System.Collections.Generic.List[object]]::new()
    foreach ($f in $fichiers) {
        $j = $null
        try { $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json -DateKind String -ErrorAction Stop } catch {}
        if (-not $j) { $serveurs.Add([ordered]@{ serveur = [IO.Path]::GetFileNameWithoutExtension($f); recuLe = ''; baux = 0; perime = $true; erreur = 'fichier illisible' }); continue }
        $recu = [datetime]::MinValue
        $lu = [datetime]::TryParse([string]$j.recuLe, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$recu)
        $perime = (-not $lu) -or (($Maintenant - $recu).TotalMinutes -gt $FraicheurMinutes)
        $serveurs.Add([ordered]@{ serveur = [string]$j.serveur; recuLe = [string]$j.recuLe; baux = @($j.baux).Count; perime = $perime; erreur = '' })
        if ($perime) { continue }
        foreach ($b in @($j.baux)) {
            if (-not $b -or -not $b.ip -or -not $b.mac) { continue }
            $ip = [string]$b.ip
            $nv = [ordered]@{ mac = [string]$b.mac; nom = [string]$b.nom; reserve = [bool]$b.reserve; expire = [string]$b.expire; serveur = [string]$j.serveur }
            if ($parIp.ContainsKey($ip)) {
                $a = $parIp[$ip]
                if ($a.reserve -and -not $nv.reserve) { continue }
                if ($a.reserve -eq $nv.reserve -and [string]$a.expire -ge [string]$nv.expire) { continue }
            }
            $parIp[$ip] = $nv
        }
    }
    return [ordered]@{ parIp = $parIp; serveurs = @($serveurs.ToArray()) }
}

# Ce que son bail apprend d'une machine (au reclassement) ; rend $true si l'enregistrement a changé.
#   - rec.dhcp = { mac; nom; reserve; expire; serveur; fabricant } — sans bail, le champ s'en va ;
#   - son fabricant, si Phare n'a ni sa MAC (ou la même) ni son fabricant ;
#   - « mobile » pour une MAC privée sans nom (un « hôte » que rien d'autre n'identifie).
# -Fabricant : adresse MAC -> fabricant (Get-FabricantMac, Collecte.ps1), passé pour les essais.
function Set-BailDhcp {
    param([Parameter(Mandatory)]$Rec, $Bail, [scriptblock]$Fabricant = { param($m) Get-FabricantMac $m }, [scriptblock]$Mobile = { param($f) Test-FabricantMobile $f })
    Set-StrictMode -Off
    $aDhcp = ($Rec -is [System.Collections.IDictionary]) -and $Rec.Contains('dhcp') -and $null -ne $Rec['dhcp']
    if (-not $Bail) {
        if ($Rec -is [System.Collections.IDictionary] -and $Rec.Contains('dhcp')) { $Rec.Remove('dhcp'); return $true }
        return $false
    }
    $mac = [string]$Bail.mac
    $fab = ''; try { $fab = [string](& $Fabricant $mac) } catch {}
    $prive = Test-MacPriveeDhcp $mac
    $nom = [string]$Bail.nom
    if ($prive -or ($fab -and [bool](& $Mobile $fab))) { $nom = '' }   # vie privée : pas le nom d'un téléphone
    $nv = [ordered]@{ mac = $mac; nom = $nom; reserve = [bool]$Bail.reserve; expire = [string]$Bail.expire; serveur = [string]$Bail.serveur; fabricant = $fab }
    $sig = { param($x) if (-not $x) { '' } else { "$($x.mac)|$($x.nom)|$($x.reserve)|$($x.serveur)|$($x.fabricant)" } }
    $change = ((& $sig $(if ($aDhcp) { $Rec['dhcp'] } else { $null })) -ne (& $sig $nv))
    $Rec['dhcp'] = $nv   # (l'expiration avance à chaque renouvellement : gardée, sans compter pour un changement)
    $macRec = ([string]$Rec['mac']).ToLowerInvariant()
    if (-not $Rec['fabricant'] -and $fab -and (-not $macRec -or $macRec -eq $mac)) { $Rec['fabricant'] = $fab; $change = $true }
    if ($prive -and -not $Rec['nom'] -and [string]$Rec['type'] -like 'Hote*' -and -not $Rec['mobile'] -and -not $Rec['typeManuel']) { $Rec['mobile'] = $true; $change = $true }
    return $change
}

# Le nom avec lequel CLASSER une machine (conventions de nommage, annuaire) : le sien, sinon celui de son bail.
function Get-NomPourClassement {
    param($Rec)
    Set-StrictMode -Off
    if ($Rec.nom) { return [string]$Rec.nom }
    $d = $null
    if ($Rec -is [System.Collections.IDictionary]) { if ($Rec.Contains('dhcp')) { $d = $Rec['dhcp'] } } else { $d = $Rec.dhcp }
    if ($d -and $d.nom) { return [string]$d.nom }
    return ''
}

# L'état de la réception, pour /api/sante : un résumé par serveur.
function Get-ResumeDhcp {
    param($Baux)
    if ($null -eq $Baux) { return $null }
    return [ordered]@{ adresses = @($Baux.parIp.Keys).Count; serveurs = @($Baux.serveurs) }
}
