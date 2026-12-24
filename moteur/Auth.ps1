# Auth.ps1 — connexion par l'annuaire, côté serveur web.
#
# Sans elle, n'importe qui sur l'intranet pouvait acquitter une alerte,
# renommer une machine, la reclasser, la sortir de la surveillance ou lancer
# un relevé — et l'acquittement portait le nom qu'on voulait bien taper.
# Avec elle, chaque action porte l'identité vérifiée par l'annuaire.
#
# Session : jeton aléatoire de 256 bits dans un cookie HttpOnly / SameSite=Strict,
# durée glissante. Les essais ratés sont limités par adresse (5 par 10 min),
# pour qu'on ne puisse pas éprouver des mots de passe à la chaîne — ni
# verrouiller les comptes de l'annuaire au passage.

$script:COOKIE_SESSION = 'phare_session'

function New-JetonSession {
    $b = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Fill($b)
    return ([BitConverter]::ToString($b) -replace '-', '').ToLowerInvariant()
}

# La CLÉ d'une session : l'empreinte SHA-256 de son jeton. Les sessions sont
# gardées sur disque pour qu'un redémarrage de Phare ne déconnecte personne
# (02/11) ; le fichier ne contient ainsi aucun jeton utilisable.
function Get-CleSession {
    param([string]$Jeton)
    return ([BitConverter]::ToString([System.Security.Cryptography.SHA256]::HashData([Text.Encoding]::ASCII.GetBytes($Jeton))) -replace '-', '').ToLowerInvariant()
}

# La session de la requête, ou $null. Prolonge sa durée (glissante).
function Get-SessionRequete {
    param($Contexte, $Sessions, [int]$DureeHeures = 10)
    Set-StrictMode -Off
    $c = $Contexte.Request.Cookies[$script:COOKIE_SESSION]
    if (-not $c -or -not $c.Value -or $c.Value -notmatch '^[0-9a-f]{64}$') { return $null }
    $cle = Get-CleSession $c.Value
    $s = $Sessions[$cle]
    if (-not $s) { return $null }
    if ($s.expire -lt (Get-Date)) { $Sessions.Remove($cle); return $null }
    $s.expire = (Get-Date).AddHours($DureeHeures)
    $s.cle = $cle
    return $s
}

# Sessions sur disque : relues au démarrage (les expirées écartées), écrites à
# chaque connexion ou déconnexion et, pour la durée glissante, de loin en loin.
function Read-SessionsPhare {
    param([string]$Chemin)
    Set-StrictMode -Off
    $t = @{}
    if (-not [IO.File]::Exists($Chemin)) { return $t }
    try {
        $lu = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json
        foreach ($p in $lu.PSObject.Properties) {
            if ($p.Name -notmatch '^[0-9a-f]{64}$') { continue }
            $exp = $null; try { $exp = [datetime]$p.Value.expire } catch {}
            if ($null -eq $exp -or $exp -lt (Get-Date)) { continue }
            # (lot 281) prenom : le givenName lu à la connexion (absent des sessions ouvertes avant : vide)
            $t[$p.Name] = @{ nom = [string]$p.Value.nom; identifiant = [string]$p.Value.identifiant; expire = $exp; depuis = [string]$p.Value.depuis; prenom = [string]$p.Value.prenom }
        }
    } catch {}
    return $t
}
function Save-SessionsPhare {
    param($Sessions, [string]$Chemin)
    try {
        $o = [ordered]@{}
        foreach ($k in @($Sessions.Keys)) { $s = $Sessions[$k]; if ($s -and $s.expire -gt (Get-Date)) { $o[$k] = [ordered]@{ nom = $s.nom; identifiant = $s.identifiant; expire = $s.expire.ToString('o'); depuis = $s.depuis; prenom = [string]$s.prenom } } }
        [IO.File]::WriteAllText("$Chemin.tmp", ($o | ConvertTo-Json -Depth 3)); [IO.File]::Move("$Chemin.tmp", $Chemin, $true)
    } catch {}
}

function Set-CookieSession {
    param($Contexte, [string]$Jeton, [int]$DureeSec)
    # « Secure » si Phare est servi derrière un mandataire HTTPS (nginx…)
    $sur = ([string]$Contexte.Request.Headers['X-Forwarded-Proto']) -eq 'https' -or $Contexte.Request.IsSecureConnection
    $v = "$($script:COOKIE_SESSION)=$Jeton; Path=/; HttpOnly; SameSite=Strict; Max-Age=$DureeSec"
    if ($sur) { $v += '; Secure' }
    $Contexte.Response.AppendHeader('Set-Cookie', $v)
}

# Limitation des essais ratés par adresse : rend $true si l'adresse est
# temporairement bloquée.
function Test-AdresseBloquee {
    param([hashtable]$Echecs, [string]$Adresse, [int]$Max = 5, [int]$Minutes = 10)
    if (-not $Echecs.ContainsKey($Adresse)) { return $false }
    $recents = @($Echecs[$Adresse] | Where-Object { $_ -gt (Get-Date).AddMinutes(-$Minutes) })
    $Echecs[$Adresse] = $recents
    return ($recents.Count -ge $Max)
}

function Add-EchecConnexion {
    param([hashtable]$Echecs, [string]$Adresse)
    if (-not $Echecs.ContainsKey($Adresse)) { $Echecs[$Adresse] = @() }
    $Echecs[$Adresse] = @($Echecs[$Adresse]) + @(Get-Date)
}

# L'adresse IPv4 est-elle dans la liste ? Entrées : adresses (10.10.1.50) ou
# sous-réseaux (10.10.1.0/24).
function Test-AdresseDansListe {
    param([string]$Adresse, $Liste)
    $a = $null
    if (-not [System.Net.IPAddress]::TryParse($Adresse, [ref]$a)) { return $false }
    if ($a.IsIPv4MappedToIPv6) { $a = $a.MapToIPv4() }
    if ($a.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $o = $a.GetAddressBytes(); $n = ([uint64]$o[0] -shl 24) + ([uint64]$o[1] -shl 16) + ([uint64]$o[2] -shl 8) + [uint64]$o[3]
    foreach ($e in @($Liste)) {
        $t = ([string]$e).Trim(); if (-not $t) { continue }
        $base = $t; $long = 32
        if ($t -match '^(.+)/(\d{1,2})$') { $base = $Matches[1]; $long = [int]$Matches[2] }
        $b = $null
        if ($long -gt 32 -or -not [System.Net.IPAddress]::TryParse($base, [ref]$b) -or $b.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { continue }
        $ob = $b.GetAddressBytes(); $nb = ([uint64]$ob[0] -shl 24) + ([uint64]$ob[1] -shl 16) + ([uint64]$ob[2] -shl 8) + [uint64]$ob[3]
        $masque = ([uint64]4294967295 -shl (32 - $long)) -band [uint64]4294967295   # (0xFFFFFFFF vaut -1 en PowerShell)
        if (($n -band $masque) -eq ($nb -band $masque)) { return $true }
    }
    return $false
}

# La requête arrive-t-elle HORS du mandataire HTTPS ? Ni par la boucle locale
# (sonde de santé du conteneur), ni par un mandataire déclaré (auth.mandataires).
function Test-HorsMandataire {
    param($Contexte, $Mandataires = @())
    $a = $Contexte.Request.RemoteEndPoint.Address
    if ($a.IsIPv4MappedToIPv6) { $a = $a.MapToIPv4() }
    $ip = [string]$a
    return -not ($ip -eq '127.0.0.1' -or $ip -eq '::1' -or (Test-AdresseDansListe -Adresse $ip -Liste $Mandataires))
}

# Adresse du client, en tenant compte d'un mandataire inverse DE CONFIANCE : la
# boucle locale, plus `auth.mandataires` (le nginx en HTTPS devant Phare, s'il
# tourne dans un réseau Docker). On lit la DERNIÈRE adresse de X-Forwarded-For,
# celle qu'ajoute le mandataire : la première peut être écrite par le client
# lui-même — et se faire passer pour la télé en lecture libre (02/11).
function Get-AdresseClient {
    param($Contexte, $Mandataires = @())
    $a = $Contexte.Request.RemoteEndPoint.Address
    if ($a.IsIPv4MappedToIPv6) { $a = $a.MapToIPv4() }
    $ip = [string]$a
    $fwd = [string]$Contexte.Request.Headers['X-Forwarded-For']
    if ($fwd -and ($ip -eq '127.0.0.1' -or $ip -eq '::1' -or (Test-AdresseDansListe -Adresse $ip -Liste $Mandataires))) {
        $der = ($fwd -split ',')[-1].Trim()
        if ($der) { return $der }
    }
    return $ip
}

# (lot 140, « si un collègue change avec son compte, ça retient pour lui ? » → « oui »)
# Les PRÉFÉRENCES DE CHAQUE COMPTE : les graphes choisis sur la fiche d'une machine
# (affiché, agrandi, réduit, retiré), gardés par Phare sous l'identifiant de
# l'annuaire, pour que chacun les retrouve depuis n'importe quel poste. Fichier
# donnees/preferences.json : { "identifiant": { "graphes": { "ip": { "clé": "état" } } } }.
# Tout ce qui entre (fichier relu, envoi de la page) est réduit à ce qui est
# permis : des adresses, des clés courtes, quatre états, et des plafonds.
$script:PREF_ETATS = @('normal', 'grand', 'replie', 'cache')
$script:PREF_MAX_IP = 3000      # machines retenues par compte (les plus anciennes oubliées d'abord)
$script:PREF_MAX_CLES = 64      # graphes par machine

# les paires (nom, valeur) d'un objet JSON lu, qu'il soit table ou objet
function Get-PairesObjet {
    param($Objet)
    Set-StrictMode -Off
    $l = [System.Collections.Generic.List[object]]::new()
    if ($Objet -is [System.Collections.IDictionary]) { foreach ($k in @($Objet.Keys)) { $l.Add(@([string]$k, $Objet[$k])) } }
    elseif ($Objet -is [System.Management.Automation.PSCustomObject]) { foreach ($p in $Objet.PSObject.Properties) { $l.Add(@([string]$p.Name, $p.Value)) } }
    return , $l
}

function Get-GraphesPropres {
    param($Graphes)
    Set-StrictMode -Off
    $propre = [ordered]@{}
    foreach ($p in (Get-PairesObjet $Graphes)) {
        if ($propre.Count -ge $script:PREF_MAX_IP) { break }
        if ($p[0] -notmatch '^[0-9A-Za-z.:_-]{1,64}$') { continue }
        $etats = [ordered]@{}
        foreach ($q in (Get-PairesObjet $p[1])) {
            if ($etats.Count -ge $script:PREF_MAX_CLES) { break }
            if ($q[1] -isnot [string]) { continue }
            $e = $q[1].ToLowerInvariant()
            if ($q[0] -cmatch '^[A-Za-z][A-Za-z0-9_-]{0,31}$' -and $script:PREF_ETATS -ccontains $e) { $etats[$q[0]] = $e }
        }
        $propre[$p[0]] = $etats   # (vide : la machine revient à ses graphes par défaut)
    }
    return $propre
}

# l'identifiant d'un compte, tel qu'il range ses préférences (casse ignorée :
# l'annuaire ne la distingue pas)
function Get-ClePreferences {
    param([string]$Identifiant)
    $c = $Identifiant.Trim().ToLowerInvariant()
    if ($c -notmatch '^[^\x00-\x1f"\\/]{1,128}$') { return $null }
    return $c
}

# (lot 143, « qu'on puisse mettre ce qu'on veut à la place des bornes, ou switch
# ou autre » → « libre : choisir, ajouter, retirer ») les RONDS de la vue
# d'ensemble, dans l'ordre : les cinq d'origine, une catégorie de la santé de
# l'infrastructure (« sante:Certificats »), une famille de machines
# (« famille:impr »). 8 au plus, sans doublon ; une liste vide = les ronds par défaut.
$script:PREF_MAX_RONDS = 8
function Get-RondsPropres {
    param($Ronds)
    Set-StrictMode -Off
    $l = [System.Collections.Generic.List[string]]::new()
    if ($null -eq $Ronds -or $Ronds -is [string] -or $Ronds -is [System.Collections.IDictionary] -or $Ronds -is [System.Management.Automation.PSCustomObject]) { return , [string[]]@() }
    foreach ($r in @($Ronds)) {
        if ($l.Count -ge $script:PREF_MAX_RONDS) { break }
        if ($r -isnot [string]) { continue }
        # (les apostrophes par classes Unicode — \x27 droite, \p{Pf} typographique — : PowerShell prend l'apostrophe
        # typographique, écrite telle quelle, pour un guillemet simple, et l'outil d'édition change ses échappements)
        if ($r -cnotmatch '^(sites|serveurs|bornes|switchs|docker|machines|disques|postes|imprimantes|dispo|famille:[a-z]{2,16}|sante:[\p{L}\p{N} \x27\p{Pf}-]{1,40})$') { continue }
        if (-not $l.Contains($r)) { $l.Add($r) }
    }
    return , [string[]]$l.ToArray()
}

# (lot 188, « rajouter les catégories qu'on souhaite en haut, comme pour la vue d'ensemble ») les chiffres du haut de
# Sécurité, choisis et rangés par compte : des identifiants connus seulement, 8 au plus
$script:PREF_MAX_CHIFFRES = 8
$script:CHIFFRES_SECU = @('kev', 'avis', 'logiciels', 'smb1', 'conteneurs', 'snmp', 'bitlocker', 'horssupport', 'clair', 'ftp', 'agents', 'bibliotheques', 'wifi', 'certificats', 'infra')
function Get-ChiffresPropres {
    param($Chiffres)
    Set-StrictMode -Off
    $l = [System.Collections.Generic.List[string]]::new()
    if ($null -eq $Chiffres -or $Chiffres -is [string] -or $Chiffres -is [System.Collections.IDictionary] -or $Chiffres -is [System.Management.Automation.PSCustomObject]) { return , [string[]]@() }
    foreach ($r in @($Chiffres)) {
        if ($l.Count -ge $script:PREF_MAX_CHIFFRES) { break }
        if ($r -isnot [string] -or $script:CHIFFRES_SECU -cnotcontains $r) { continue }
        if (-not $l.Contains($r)) { $l.Add($r) }
    }
    return , [string[]]$l.ToArray()
}
function Get-PreferencesChiffres {
    param([hashtable]$Comptes, [string]$Identifiant)
    $c = Get-ClePreferences $Identifiant
    if ($c -and $Comptes.ContainsKey($c) -and $Comptes[$c].Contains('chiffres')) { return , [string[]]@($Comptes[$c]['chiffres'] | Where-Object { $_ }) }
    return , [string[]]@()
}
function Set-PreferencesChiffres {
    param([hashtable]$Comptes, [string]$Identifiant, $Chiffres)
    $c = Get-ClePreferences $Identifiant
    if (-not $c) { return $false }
    if (-not $Comptes.ContainsKey($c)) { $Comptes[$c] = [ordered]@{ graphes = [ordered]@{}; ronds = [string[]]@(); vues = [ordered]@{} } }
    $Comptes[$c]['chiffres'] = (Get-ChiffresPropres $Chiffres)
    Remove-CompteSansPreferences -Comptes $Comptes -Cle $c
    return $true
}

# (lot 178) la PRÉSENTATION choisie pour une page (« taches » : « machine » groupée par machine, ou « tableau ») —
# les clés et valeurs permises seulement
$script:PREF_VUES = @{ taches = @('machine', 'tableau'); plan = @('plan', 'branchements')   # (lot 183) le plan d'un site : la vue d'origine ou « Branchements »
    accueil = @('littoral', 'epure', 'panorama') }   # (lot 281) l'encart « Bonjour » de la vue d'ensemble : le littoral (6), l'épuré aux ondes tissées (10) ; (ADRIA, 23/12) le panorama (14)
function Get-VuesPropres {
    param($Vues)
    Set-StrictMode -Off
    $propre = [ordered]@{}
    foreach ($p in (Get-PairesObjet $Vues)) {
        if ($script:PREF_VUES.ContainsKey($p[0]) -and $p[1] -is [string] -and $script:PREF_VUES[$p[0]] -ccontains $p[1]) { $propre[$p[0]] = $p[1] }
    }
    return $propre
}

# (lot 281) le PRÉNOM choisi pour le « Bonjour » de l'accueil, quand celui de l'annuaire manque (un compte d'administration
# n'en a souvent pas) ou ne convient pas : des lettres (accents compris), puis lettres, espaces, tirets, points et
# apostrophes (droite \x27 ou typographique \p{Pf}, cf. plus haut), 30 au plus. Vide = revenir à celui de l'annuaire.
$script:PREF_MAX_PRENOM = 30
function Get-PrenomPropre {
    param($Prenom)
    if ($Prenom -isnot [string]) { return '' }
    $p = ($Prenom -replace '\s+', ' ').Trim()
    if ($p.Length -gt $script:PREF_MAX_PRENOM) { $p = $p.Substring(0, $script:PREF_MAX_PRENOM).Trim() }
    if ($p -cnotmatch '^[\p{L}\p{M}][\p{L}\p{M} \x27\p{Pf}.-]*$') { return '' }
    return $p
}
function Get-PreferencesPrenom {
    param([hashtable]$Comptes, [string]$Identifiant)
    $c = Get-ClePreferences $Identifiant
    if ($c -and $Comptes.ContainsKey($c) -and $Comptes[$c].Contains('prenom')) { return [string]$Comptes[$c]['prenom'] }
    return ''
}
# rend $false (rien ne change) pour un prénom illisible ; une chaîne vide efface le choix
function Set-PreferencesPrenom {
    param([hashtable]$Comptes, [string]$Identifiant, $Prenom)
    $c = Get-ClePreferences $Identifiant
    if (-not $c) { return $false }
    $brut = if ($Prenom -is [string]) { $Prenom.Trim() } else { '' }
    $p = Get-PrenomPropre $brut
    if ($brut -and -not $p) { return $false }
    if (-not $Comptes.ContainsKey($c)) { $Comptes[$c] = [ordered]@{ graphes = [ordered]@{}; ronds = [string[]]@(); vues = [ordered]@{} } }
    if ($p) { $Comptes[$c]['prenom'] = $p } elseif ($Comptes[$c].Contains('prenom')) { $Comptes[$c].Remove('prenom') }
    Remove-CompteSansPreferences -Comptes $Comptes -Cle $c
    return $true
}

# un compte qui n'a plus rien de choisi est oublié
function Remove-CompteSansPreferences {
    param([hashtable]$Comptes, [string]$Cle)
    if (-not $Comptes.ContainsKey($Cle)) { return }
    $p = $Comptes[$Cle]
    if (-not $p['graphes'].Count -and -not @($p['ronds'] | Where-Object { $_ }).Count -and -not ($p.Contains('vues') -and $p['vues'].Count) -and
        -not ($p.Contains('chiffres') -and @($p['chiffres'] | Where-Object { $_ }).Count) -and -not ($p.Contains('prenom') -and [string]$p['prenom'])) { $Comptes.Remove($Cle) }
}

function Get-PreferencesVues {
    param([hashtable]$Comptes, [string]$Identifiant)
    $c = Get-ClePreferences $Identifiant
    if ($c -and $Comptes.ContainsKey($c) -and $Comptes[$c].Contains('vues')) { return $Comptes[$c]['vues'] }
    return [ordered]@{}
}

# fusion : chaque page envoyée prend sa nouvelle présentation, les autres ne bougent pas
function Set-PreferencesVues {
    param([hashtable]$Comptes, [string]$Identifiant, $Vues)
    $c = Get-ClePreferences $Identifiant
    if (-not $c) { return $false }
    if (-not $Comptes.ContainsKey($c)) { $Comptes[$c] = [ordered]@{ graphes = [ordered]@{}; ronds = [string[]]@(); vues = [ordered]@{} } }
    if (-not $Comptes[$c].Contains('vues')) { $Comptes[$c]['vues'] = [ordered]@{} }
    $nv = Get-VuesPropres $Vues
    foreach ($k in @($nv.Keys)) { $Comptes[$c]['vues'][$k] = $nv[$k] }
    Remove-CompteSansPreferences -Comptes $Comptes -Cle $c
    return $true
}

function Get-PreferencesRonds {
    param([hashtable]$Comptes, [string]$Identifiant)
    $c = Get-ClePreferences $Identifiant
    if ($c -and $Comptes.ContainsKey($c)) { return , [string[]]@($Comptes[$c]['ronds'] | Where-Object { $_ }) }
    return , [string[]]@()
}

function Set-PreferencesRonds {
    param([hashtable]$Comptes, [string]$Identifiant, $Ronds)
    $c = Get-ClePreferences $Identifiant
    if (-not $c) { return $false }
    if (-not $Comptes.ContainsKey($c)) { $Comptes[$c] = [ordered]@{ graphes = [ordered]@{}; ronds = [string[]]@() } }
    $Comptes[$c]['ronds'] = (Get-RondsPropres $Ronds)
    Remove-CompteSansPreferences -Comptes $Comptes -Cle $c
    return $true
}

function Read-PreferencesComptes {
    param([string]$Chemin)
    Set-StrictMode -Off
    $t = @{}
    if (-not [IO.File]::Exists($Chemin)) { return $t }
    try {
        $lu = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json
        foreach ($p in (Get-PairesObjet $lu)) {
            $c = Get-ClePreferences $p[0]; if (-not $c) { continue }
            $t[$c] = [ordered]@{ graphes = (Get-GraphesPropres (Get-ValeurConfig $p[1] 'graphes' $null)); ronds = (Get-RondsPropres (Get-ValeurConfig $p[1] 'ronds' $null)); vues = (Get-VuesPropres (Get-ValeurConfig $p[1] 'vues' $null))
                chiffres = (Get-ChiffresPropres (Get-ValeurConfig $p[1] 'chiffres' $null)) }   # (lot 188)
            $prL = Get-PrenomPropre (Get-ValeurConfig $p[1] 'prenom' '')   # (lot 281) seulement s'il y en a un
            if ($prL) { $t[$c]['prenom'] = $prL }
        }
    } catch {}
    return $t
}

# les graphes d'un compte (une table vide s'il n'a encore rien choisi)
function Get-PreferencesGraphes {
    param([hashtable]$Comptes, [string]$Identifiant)
    $c = Get-ClePreferences $Identifiant
    if ($c -and $Comptes.ContainsKey($c)) { return $Comptes[$c]['graphes'] }
    return [ordered]@{}
}

# un envoi de la page, fusionné : chaque machine envoyée remplace la sienne (et
# passe en dernier, la plus récente), une machine envoyée vide est oubliée ;
# les autres ne bougent pas. Rend $false si l'identifiant est inutilisable.
function Merge-PreferencesGraphes {
    param([hashtable]$Comptes, [string]$Identifiant, $Envoi)
    $c = Get-ClePreferences $Identifiant
    if (-not $c) { return $false }
    if (-not $Comptes.ContainsKey($c)) { $Comptes[$c] = [ordered]@{ graphes = [ordered]@{}; ronds = [string[]]@() } }
    $g = $Comptes[$c]['graphes']
    $envoi = Get-GraphesPropres $Envoi
    foreach ($ip in @($envoi.Keys)) {
        $g.Remove($ip)
        if ($envoi[$ip].Count) { $g[$ip] = $envoi[$ip] }
    }
    while ($g.Count -gt $script:PREF_MAX_IP) { $g.RemoveAt(0) }
    Remove-CompteSansPreferences -Comptes $Comptes -Cle $c
    return $true
}

function Save-PreferencesComptes {
    param([hashtable]$Comptes, [string]$Chemin)
    try {
        $o = [ordered]@{}
        foreach ($k in @($Comptes.Keys | Sort-Object)) { $o[$k] = $Comptes[$k] }
        [IO.File]::WriteAllText("$Chemin.tmp", ($o | ConvertTo-Json -Depth 6 -Compress)); [IO.File]::Move("$Chemin.tmp", $Chemin, $true)
        return $true
    } catch { return $false }
}

# Lecture tolérante d'un champ de configuration ou d'une requête : le fil web
# tourne en StrictMode, où lire une propriété absente lève une erreur — et un
# config.json ancien n'a pas les sections récentes.
function Get-ValeurConfig {
    param($Objet, [string]$Nom, $Defaut = $null)
    if ($null -eq $Objet) { return $Defaut }
    if ($Objet -is [System.Collections.IDictionary]) { if ($Objet.Contains($Nom) -and $null -ne $Objet[$Nom]) { return $Objet[$Nom] }; return $Defaut }
    $p = $Objet.PSObject.Properties[$Nom]
    if ($p -and $null -ne $p.Value) { return $p.Value }
    return $Defaut
}