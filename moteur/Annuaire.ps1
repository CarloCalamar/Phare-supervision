# Annuaire.ps1 — client LDAP écrit en pur .NET, et ce qu'on en tire : les
# ordinateurs du domaine, leur système, et la date à laquelle ce système cesse
# de recevoir des correctifs de sécurité.
#
# POURQUOI UN CLIENT MAISON. `[adsisearcher]` n'existe que sous Windows : dans le
# conteneur, Phare ne voyait plus l'annuaire, donc ni les systèmes, ni les sites,
# ni de quoi authentifier quelqu'un. La bibliothèque LDAP de .NET dépend, sous
# Linux, de libldap et de sa propre configuration TLS — un second comportement à
# maintenir, impossible à éprouver depuis un poste Windows. Comme pour le SNMP et
# le DNS, on parle donc le protocole nous-mêmes : mêmes octets, même résultat,
# sur le poste comme dans le conteneur.
#
# LDAPS UNIQUEMENT (636). Une liaison simple en clair ferait circuler les mots de
# passe sur le réseau, et les contrôleurs récents la refusent de toute façon.
#
# LE CERTIFICAT. Ceux d'ad1 et d'AD2 ont expiré le 01/08/2023 (mesuré le
# 2026-10-20) : une vérification classique échouerait. Le mode par défaut,
# « empreinte », retient l'empreinte du certificat à la première connexion et
# refuse ensuite toute substitution — c'est ce qui protège réellement contre
# une interception, expiration ou pas. « verifier » exige un certificat valide,
# « ignorer » accepte tout (déconseillé).

# ------------------------------------------------------------ codage BER

function ConvertTo-BerLongueur {
    param([int]$N)
    if ($N -lt 0x80) { return , [byte[]]@([byte]$N) }
    $b = [System.Collections.Generic.List[byte]]::new(); $v = $N
    while ($v -gt 0) { $b.Insert(0, [byte]($v -band 0xFF)); $v = $v -shr 8 }
    $b.Insert(0, [byte](0x80 -bor $b.Count))
    return , $b.ToArray()
}

function New-Ber {
    param([byte]$Tag, [byte[]]$Contenu)
    if ($null -eq $Contenu) { $Contenu = [byte[]]@() }
    $l = ConvertTo-BerLongueur $Contenu.Length
    $r = New-Object byte[] (1 + $l.Length + $Contenu.Length)
    $r[0] = $Tag
    [Array]::Copy($l, 0, $r, 1, $l.Length)
    [Array]::Copy($Contenu, 0, $r, 1 + $l.Length, $Contenu.Length)
    return , $r
}

function New-BerEntier {
    param([long]$V, [byte]$Tag = 0x02)
    $b = [System.Collections.Generic.List[byte]]::new()
    if ($V -eq 0) { $b.Add(0) }
    else {
        $x = $V
        while ($x -ne 0 -and $x -ne -1) { $b.Insert(0, [byte]($x -band 0xFF)); $x = $x -shr 8 }
        if ($V -gt 0 -and ($b[0] -band 0x80)) { $b.Insert(0, 0) }
        if ($V -lt 0 -and -not ($b[0] -band 0x80)) { $b.Insert(0, 0xFF) }
    }
    return , (New-Ber $Tag $b.ToArray())
}

function New-BerTexte {
    param([string]$S, [byte]$Tag = 0x04)
    if ($null -eq $S) { $S = '' }
    return , (New-Ber $Tag ([Text.Encoding]::UTF8.GetBytes($S)))
}

function Join-Octets {
    # concatène des tableaux d'octets sans passer par l'opérateur « + »,
    # qui recopie tout à chaque ajout
    param([object]$Morceaux)
    # `@(un seul tableau d'octets)` rend ce tableau lui-même, pas une liste qui le
    # contient : on reconnaît ce cas au lieu de parcourir ses octets un à un
    if ($null -eq $Morceaux) { return , [byte[]]@() }
    if ($Morceaux -is [byte[]]) { return , $Morceaux }
    $total = 0; foreach ($m in $Morceaux) { if ($m) { $total += $m.Length } }
    $r = New-Object byte[] $total; $p = 0
    foreach ($m in $Morceaux) { if ($m) { [Array]::Copy([byte[]]$m, 0, $r, $p, $m.Length); $p += $m.Length } }
    return , $r
}

# Lit un élément TLV dans un tableau. Rend @{ tag; val } et avance la position.
function Read-BerTlv {
    param([byte[]]$B, [ref]$Pos)
    if ($null -eq $B -or $Pos.Value -ge $B.Length) { return $null }
    $tag = $B[$Pos.Value]; $Pos.Value++
    $len = [int]$B[$Pos.Value]; $Pos.Value++
    if ($len -band 0x80) {
        $n = $len -band 0x7F; $len = 0
        for ($i = 0; $i -lt $n; $i++) { $len = ($len -shl 8) -bor [int]$B[$Pos.Value]; $Pos.Value++ }
    }
    if ($Pos.Value + $len -gt $B.Length) { return $null }
    $val = New-Object byte[] $len
    if ($len -gt 0) { [Array]::Copy($B, $Pos.Value, $val, 0, $len) }
    $Pos.Value += $len
    return @{ tag = [int]$tag; val = $val }
}

function ConvertFrom-BerEntier {
    param([byte[]]$V)
    if (-not $V -or $V.Length -eq 0) { return 0 }
    [long]$n = if ($V[0] -band 0x80) { -1 } else { 0 }
    foreach ($x in $V) { $n = ($n -shl 8) -bor [long]$x }
    return $n
}

# ------------------------------------------------------- filtre LDAP (RFC 4515)
#
# Analyse descendante d'un filtre texte « (&(objectCategory=computer)(x=*)) »
# vers son codage BER. Couvre ce dont Phare a besoin : &, |, !, égalité,
# présence, >=, <=, et la correspondance étendue « attr:règle:=valeur » qui
# sert à suivre l'appartenance aux groupes imbriqués.

function ConvertFrom-ValeurFiltre {
    # « \2a » -> octet 0x2A : les caractères spéciaux d'une valeur sont échappés
    param([string]$T)
    $o = [System.Collections.Generic.List[byte]]::new()
    $i = 0
    while ($i -lt $T.Length) {
        if ($T[$i] -eq '\' -and ($i + 2) -lt $T.Length -and $T.Substring($i + 1, 2) -match '^[0-9A-Fa-f]{2}$') {
            $o.Add([Convert]::ToByte($T.Substring($i + 1, 2), 16)); $i += 3
        }
        else {
            foreach ($x in [Text.Encoding]::UTF8.GetBytes([string]$T[$i])) { $o.Add($x) }
            $i++
        }
    }
    return , $o.ToArray()
}

function ConvertTo-FiltreLdap {
    param([Parameter(Mandatory)][string]$Filtre)
    $etat = @{ s = $Filtre.Trim(); i = 0 }

    $lireFiltre = $null
    $lireFiltre = {
        if ($etat.s[$etat.i] -ne '(') { throw "Filtre LDAP : « ( » attendu en position $($etat.i)" }
        $etat.i++
        $c = $etat.s[$etat.i]
        $res = $null
        if ($c -eq '&' -or $c -eq '|') {
            $etat.i++
            $parts = [System.Collections.Generic.List[object]]::new()
            while ($etat.s[$etat.i] -eq '(') { $parts.Add((& $lireFiltre)) }
            $res = New-Ber $(if ($c -eq '&') { [byte]0xA0 } else { [byte]0xA1 }) (Join-Octets $parts.ToArray())
        }
        elseif ($c -eq '!') {
            $etat.i++
            $res = New-Ber 0xA2 (& $lireFiltre)
        }
        else {
            $fin = $etat.s.IndexOf(')', $etat.i)
            if ($fin -lt 0) { throw 'Filtre LDAP : « ) » manquante' }
            $item = $etat.s.Substring($etat.i, $fin - $etat.i)
            $etat.i = $fin
            if ($item -match '^([^:=<>~]+):(dn:)?([0-9.]+):=(.*)$') {
                # correspondance étendue : attr:règle:=valeur
                $corps = Join-Octets @(
                    (New-BerTexte $Matches[3] 0x81),
                    (New-BerTexte $Matches[1] 0x82),
                    (New-Ber 0x83 (ConvertFrom-ValeurFiltre $Matches[4])),
                    $(if ($Matches[2]) { New-Ber 0x84 ([byte[]]@(0xFF)) } else { $null })
                )
                $res = New-Ber 0xA9 $corps
            }
            elseif ($item -match '^([^=<>~]+)>=(.*)$') {
                $res = New-Ber 0xA5 (Join-Octets @((New-BerTexte $Matches[1]), (New-Ber 0x04 (ConvertFrom-ValeurFiltre $Matches[2]))))
            }
            elseif ($item -match '^([^=<>~]+)<=(.*)$') {
                $res = New-Ber 0xA6 (Join-Octets @((New-BerTexte $Matches[1]), (New-Ber 0x04 (ConvertFrom-ValeurFiltre $Matches[2]))))
            }
            elseif ($item -match '^([^=]+)=\*$') {
                $res = New-Ber 0x87 ([Text.Encoding]::UTF8.GetBytes($Matches[1]))
            }
            elseif ($item -match '^([^=]+)=(.*)$') {
                if ($Matches[2].Contains('*')) { throw "Filtre LDAP : recherche par motif non prise en charge ($item)" }
                $res = New-Ber 0xA3 (Join-Octets @((New-BerTexte $Matches[1]), (New-Ber 0x04 (ConvertFrom-ValeurFiltre $Matches[2]))))
            }
            else { throw "Filtre LDAP illisible : $item" }
        }
        if ($etat.s[$etat.i] -ne ')') { throw "Filtre LDAP : « ) » attendue en position $($etat.i)" }
        $etat.i++
        return , $res
    }
    $r = & $lireFiltre
    if ($etat.i -ne $etat.s.Length) { throw 'Filtre LDAP : caractères en trop' }
    return , $r
}

# ------------------------------------------------------------- connexion

function Read-FluxOctets {
    param($Flux, [int]$N)
    $buf = New-Object byte[] $N; $lu = 0
    while ($lu -lt $N) {
        $k = $Flux.Read($buf, $lu, $N - $lu)
        if ($k -le 0) { throw 'Connexion LDAP fermée par le serveur' }
        $lu += $k
    }
    return , $buf
}

# Lit un message LDAP complet sur le flux : @{ id; op; contenu; controles }
function Read-MessageLdap {
    param($Flux)
    $t = Read-FluxOctets $Flux 1
    if ($t[0] -ne 0x30) { throw "Réponse LDAP inattendue (0x$('{0:X2}' -f $t[0]))" }
    $l1 = (Read-FluxOctets $Flux 1)[0]
    $len = [int]$l1
    if ($l1 -band 0x80) {
        $n = $l1 -band 0x7F; $lb = Read-FluxOctets $Flux $n; $len = 0
        foreach ($x in $lb) { $len = ($len -shl 8) -bor [int]$x }
    }
    $corps = Read-FluxOctets $Flux $len
    $p = 0
    $id = Read-BerTlv $corps ([ref]$p)
    $op = Read-BerTlv $corps ([ref]$p)
    $ctl = $null
    if ($p -lt $corps.Length) { $ctl = Read-BerTlv $corps ([ref]$p) }
    return @{ id = [int](ConvertFrom-BerEntier $id.val); op = $op.tag; contenu = $op.val; controles = $(if ($ctl) { $ctl.val } else { $null }) }
}

function Read-ResultatLdap {
    # LDAPResult : code, DN correspondant, message de diagnostic
    param([byte[]]$Contenu)
    $p = 0
    $code = Read-BerTlv $Contenu ([ref]$p)
    $null = Read-BerTlv $Contenu ([ref]$p)
    $diag = Read-BerTlv $Contenu ([ref]$p)
    return @{ code = [int](ConvertFrom-BerEntier $code.val); message = $(if ($diag) { [Text.Encoding]::UTF8.GetString($diag.val) } else { '' }) }
}

# (lot 278) UN CERTIFICAT RENOUVELÉ est-il celui de ce contrôleur ? -Autorites : les certificats d'autorité de l'annuaire
# (DER en base64, séparés par « ; »), lus pendant une session déjà sûre. Deux conditions : la chaîne mène à l'une de ces
# autorités (sans révocation, et sans les dates — les certificats actuels ont expiré en 2023 et l'empreinte retenue ne
# regarde pas non plus les dates) ; et un de ses noms DNS désigne le serveur joint (le nom lui-même, ou un nom qui résout
# vers son adresse). Sinon $false : refusé comme avant.
function Test-RenouvellementLdap {
    param([System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificat, [string]$Serveur, [string]$Autorites)
    Set-StrictMode -Off
    if (-not $Certificat -or -not $Autorites -or -not $Serveur) { return $false }
    $cas = @(foreach ($b in ($Autorites -split ';')) { if ($b) { try { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new([Convert]::FromBase64String($b)) } catch {} } })
    if (-not $cas.Count) { return $false }
    $ch = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
    try {
        $ch.ChainPolicy.TrustMode = [System.Security.Cryptography.X509Certificates.X509ChainTrustMode]::CustomRootTrust
        $ch.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
        $ch.ChainPolicy.VerificationFlags = [System.Security.Cryptography.X509Certificates.X509VerificationFlags]::IgnoreNotTimeValid -bor [System.Security.Cryptography.X509Certificates.X509VerificationFlags]::IgnoreCtlNotTimeValid
        foreach ($ca in $cas) { [void]$ch.ChainPolicy.CustomTrustStore.Add($ca); [void]$ch.ChainPolicy.ExtraStore.Add($ca) }
        if (-not $ch.Build($Certificat)) { return $false }
    }
    catch { return $false }
    finally { $ch.Dispose() }
    # les noms DNS du certificat : l'extension « autre nom » (SAN), sinon le CN
    $noms = [System.Collections.Generic.List[string]]::new()
    foreach ($ext in $Certificat.Extensions) {
        if ($ext.Oid.Value -ne '2.5.29.17') { continue }
        try { foreach ($n in ([System.Security.Cryptography.X509Certificates.X509SubjectAlternativeNameExtension]::new($ext.RawData, $false)).EnumerateDnsNames()) { if ($n) { $noms.Add([string]$n) } } }
        catch { foreach ($ligne in ($ext.Format($true) -split "`r?`n|, ")) { if ($ligne -match '(?i)^\s*(DNS Name|DNS)\s*[=:]\s*(\S+)') { $noms.Add($Matches[2]) } } }
    }
    if (-not $noms.Count) { $cn = $Certificat.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::DnsName, $false); if ($cn) { $noms.Add($cn) } }
    $ipJointe = $null
    if (-not [System.Net.IPAddress]::TryParse($Serveur, [ref]$ipJointe)) { return [bool](@($noms | Where-Object { $_ -ieq $Serveur }).Count) }
    foreach ($n in @($noms | Select-Object -Unique)) {
        try { $tR = [System.Net.Dns]::GetHostAddressesAsync([string]$n); if ($tR.Wait(2000) -and (@($tR.Result | ForEach-Object { $_.ToString() }) -contains $ipJointe.ToString())) { return $true } } catch {}
    }
    return $false
}

# Ouvre une session LDAPS. -Empreintes : table serveur -> empreinte retenue
# (mode « empreinte »). Rend @{ client; flux; id; certificat = @{...} }.
function Connect-Ldap {
    param(
        [Parameter(Mandatory)][string]$Serveur,
        [int]$Port = 636,
        [string]$Certificat = 'empreinte',
        [hashtable]$Empreintes,
        [int]$DelaiMs = 4000
    )
    $client = [System.Net.Sockets.TcpClient]::new()
    $t = $client.ConnectAsync($Serveur, $Port)
    # un refus de connexion lève une exception agrégée : la fenêtre de connexion
    # affichait « Exception calling "Wait"… » au lieu d'une phrase (02/11)
    $joint = $false; try { $joint = $t.Wait($DelaiMs) } catch { $joint = $false }
    if (-not $joint -or -not $client.Connected) { $client.Dispose(); throw "Annuaire injoignable ($Serveur`:$Port)" }
    $vu = @{ sujet = ''; expire = $null; empreinte = ''; emetteur = ''; erreurs = ''; renouvele = $false; autoriteConnue = $false }
    $rappel = [System.Net.Security.RemoteCertificateValidationCallback] {
        param($s, $cert, $chaine, $erreurs)
        $c2 = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($cert)
        $vu.sujet = $c2.Subject; $vu.emetteur = $c2.Issuer; $vu.expire = $c2.NotAfter
        $vu.empreinte = $c2.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256)
        $vu.erreurs = [string]$erreurs
        switch ($Certificat) {
            'ignorer' { return $true }
            'verifier' { return ($erreurs -eq [System.Net.Security.SslPolicyErrors]::None) }
            default {
                if ($null -eq $Empreintes) { return $true }
                if (-not $Empreintes.ContainsKey($Serveur)) { return $true }   # première rencontre : retenue par l'appelant
                if ($Empreintes[$Serveur] -eq $vu.empreinte) { return $true }
                # (lot 278) UN RENOUVELLEMENT : un autre certificat n'est accepté que s'il est signé par une autorité de l'annuaire
                # (lue pendant une session déjà sûre, Update-AutoritesAnnuaire) ET émis au nom de ce serveur — sinon, refusé
                # comme avant. Les certificats LDAPS d'ad1 et d'AD2 ont expiré le 01/08/2023 : leur renouvellement refusait
                # ad1, puis la connexion entière au renouvellement suivant.
                $autsR = [string]$Empreintes['*autorites']
                $vu.autoriteConnue = [bool]$autsR
                if ($autsR -and (Test-RenouvellementLdap -Certificat $c2 -Serveur $Serveur -Autorites $autsR)) { $vu.renouvele = $true; return $true }
                return $false
            }
        }
    }
    $flux = [System.Net.Security.SslStream]::new($client.GetStream(), $false, $rappel)
    try {
        $flux.ReadTimeout = $DelaiMs; $flux.WriteTimeout = $DelaiMs
        $flux.AuthenticateAsClient($Serveur)
    }
    catch {
        $client.Dispose()
        if ($vu.empreinte -and $Empreintes -and $Empreintes.ContainsKey($Serveur) -and $Empreintes[$Serveur] -ne $vu.empreinte) {
            $attendue = [string]$Empreintes[$Serveur]
            $pourquoi = if ($vu.autoriteConnue) { "il n'est pas signé par l'autorité de l'annuaire, ou pas au nom de ce serveur" } else { "l'autorité de l'annuaire n'a pas encore été lue" }
            throw "Le certificat de $Serveur a changé depuis la première connexion : connexion refusée, $pourquoi (empreinte attendue $($attendue.Substring(0, [math]::Min(16, $attendue.Length)))…, présentée $($vu.empreinte.Substring(0, 16))…)"
        }
        throw "Échec TLS avec $Serveur : $($_.Exception.Message)"
    }
    if ($Certificat -eq 'empreinte' -and $Empreintes -and -not $Empreintes.ContainsKey($Serveur)) { $Empreintes[$Serveur] = $vu.empreinte }
    # (lot 278) renouvellement accepté : la nouvelle empreinte est retenue, et l'événement noté pour le journal (le collecteur le dit)
    elseif ($vu.renouvele -and $Empreintes) {
        $ancienne = [string]$Empreintes[$Serveur]
        $Empreintes[$Serveur] = $vu.empreinte
        $Empreintes['*renouvellement'] = "$Serveur|$ancienne|$($vu.empreinte)|$((Get-Date).ToString('o'))|$($vu.sujet)|$($vu.expire.ToString('o'))"
    }
    return @{ client = $client; flux = $flux; id = 0; serveur = $Serveur; certificat = $vu }
}

function Close-Ldap {
    param($Cx)
    if (-not $Cx) { return }
    try {
        $Cx.id++
        $m = New-Ber 0x30 (Join-Octets @((New-BerEntier $Cx.id), (New-Ber 0x42 ([byte[]]@()))))
        $Cx.flux.Write($m, 0, $m.Length)
    } catch {}
    try { $Cx.flux.Dispose() } catch {}
    try { $Cx.client.Dispose() } catch {}
}

function Send-OperationLdap {
    param($Cx, [byte[]]$Op, [byte[]]$Controles)
    $Cx.id++
    $parts = @((New-BerEntier $Cx.id), $Op)
    if ($Controles) { $parts += , (New-Ber 0xA0 $Controles) }
    $m = New-Ber 0x30 (Join-Octets $parts)
    $Cx.flux.Write($m, 0, $m.Length); $Cx.flux.Flush()
    return $Cx.id
}

# Liaison simple. Rend @{ ok; code; message }. Le message d'AD contient un code
# précis (« data 52e » mauvais mot de passe, 533 compte désactivé, 775 verrouillé…).
function Invoke-LiaisonLdap {
    param($Cx, [string]$Identifiant, [string]$MotDePasse)
    if (-not $MotDePasse) { return @{ ok = $false; code = 49; message = 'Mot de passe vide refusé' } }   # sinon : liaison anonyme acceptée
    $op = New-Ber 0x60 (Join-Octets @((New-BerEntier 3), (New-BerTexte $Identifiant), (New-Ber 0x80 ([Text.Encoding]::UTF8.GetBytes($MotDePasse)))))
    $id = Send-OperationLdap $Cx $op
    $m = Read-MessageLdap $Cx.flux
    $r = Read-ResultatLdap $m.contenu
    return @{ ok = ($r.code -eq 0); code = $r.code; message = $r.message }
}

function Get-MotifRefusAd {
    param([string]$Message)
    if ($Message -match 'data 52e') { return 'identifiant ou mot de passe incorrect' }
    if ($Message -match 'data 525') { return 'compte inconnu' }
    if ($Message -match 'data 530') { return 'connexion interdite à cette heure' }
    if ($Message -match 'data 531') { return 'connexion interdite depuis ce poste' }
    if ($Message -match 'data 532') { return 'mot de passe expiré' }
    if ($Message -match 'data 533') { return 'compte désactivé' }
    if ($Message -match 'data 701') { return 'compte expiré' }
    if ($Message -match 'data 773') { return 'le mot de passe doit être changé' }
    if ($Message -match 'data 775') { return 'compte verrouillé' }
    return 'identifiant ou mot de passe incorrect'
}

# Recherche avec pagination (AD plafonne une réponse à 1000 entrées).
# Rend une liste de @{ dn; attrs = @{ nom_minuscule = [string[]] } }.
function Find-Ldap {
    param(
        $Cx,
        [string]$Base,
        [string]$Filtre = '(objectClass=*)',
        [string[]]$Attributs = @(),
        [ValidateSet('base', 'un', 'sous-arbre')][string]$Portee = 'sous-arbre',
        [int]$Page = 500,
        # (lot 278) attributs BINAIRES (cACertificate…) : rendus en base64 au lieu d'un texte UTF-8 qui les abîme
        [string[]]$Binaires = @()
    )
    $codePortee = switch ($Portee) { 'base' { 0 } 'un' { 1 } default { 2 } }
    $f = ConvertTo-FiltreLdap $Filtre
    $attrs = New-Ber 0x30 (Join-Octets @($Attributs | ForEach-Object { , (New-BerTexte $_) }))
    $res = [System.Collections.Generic.List[object]]::new()
    $cookie = [byte[]]@()
    do {
        $op = New-Ber 0x63 (Join-Octets @(
                (New-BerTexte $Base), (New-BerEntier $codePortee 0x0A), (New-BerEntier 0 0x0A),
                (New-BerEntier 0), (New-BerEntier 60), (New-Ber 0x01 ([byte[]]@(0))), $f, $attrs))
        $ctl = $null
        if ($Portee -ne 'base') {
            $valeur = New-Ber 0x30 (Join-Octets @((New-BerEntier $Page), (New-Ber 0x04 $cookie)))
            $ctl = New-Ber 0x30 (Join-Octets @((New-BerTexte '1.2.840.113556.1.4.319'), (New-Ber 0x04 $valeur)))
        }
        $id = Send-OperationLdap $Cx $op $ctl
        $cookie = [byte[]]@()
        while ($true) {
            $m = Read-MessageLdap $Cx.flux
            if ($m.id -ne $id) { continue }
            if ($m.op -eq 0x64) {
                $p = 0
                $dn = Read-BerTlv $m.contenu ([ref]$p)
                $seq = Read-BerTlv $m.contenu ([ref]$p)
                $a = @{}
                $q = 0
                while ($q -lt $seq.val.Length) {
                    $paire = Read-BerTlv $seq.val ([ref]$q)
                    $r = 0
                    $type = Read-BerTlv $paire.val ([ref]$r)
                    $vals = Read-BerTlv $paire.val ([ref]$r)
                    $liste = [System.Collections.Generic.List[string]]::new()
                    $s = 0
                    $nomAt = ([Text.Encoding]::UTF8.GetString($type.val)).ToLowerInvariant()
                    $binAt = ($Binaires -contains $nomAt)
                    while ($vals -and $s -lt $vals.val.Length) { $v = Read-BerTlv $vals.val ([ref]$s); $liste.Add($(if ($binAt) { [Convert]::ToBase64String($v.val) } else { [Text.Encoding]::UTF8.GetString($v.val) })) }
                    $a[$nomAt] = $liste.ToArray()
                }
                $res.Add(@{ dn = [Text.Encoding]::UTF8.GetString($dn.val); attrs = $a })
            }
            elseif ($m.op -eq 0x65) {
                $r = Read-ResultatLdap $m.contenu
                if ($r.code -ne 0 -and $r.code -ne 4) { throw "Recherche LDAP refusée (code $($r.code)) : $($r.message)" }
                # contrôle de pagination de la réponse : le jeton de la page suivante
                if ($m.controles) {
                    $p = 0
                    while ($p -lt $m.controles.Length) {
                        $c = Read-BerTlv $m.controles ([ref]$p)
                        $q = 0
                        $typ = Read-BerTlv $c.val ([ref]$q)
                        if ([Text.Encoding]::UTF8.GetString($typ.val) -ne '1.2.840.113556.1.4.319') { continue }
                        $x = Read-BerTlv $c.val ([ref]$q)
                        if ($x.tag -eq 0x01) { $x = Read-BerTlv $c.val ([ref]$q) }   # criticité facultative
                        $u = 0
                        $sq = Read-BerTlv $x.val ([ref]$u)
                        $w = 0
                        $null = Read-BerTlv $sq.val ([ref]$w)
                        $ck = Read-BerTlv $sq.val ([ref]$w)
                        if ($ck) { $cookie = $ck.val }
                    }
                }
                break
            }
            # 0x73 : renvoi vers un autre annuaire, ignoré
        }
    } while ($cookie.Length -gt 0)
    # Liste DÉPLIÉE : « return , $res » la rendait enveloppée, et @(Find-Ldap …)
    # comptait alors toujours 1 — même pour une recherche vide. Un compte
    # introuvable passait, et l'appartenance à un groupe était toujours vraie.
    return $res.ToArray()
}

function Get-AttributLdap {
    param($Entree, [string]$Nom)
    $k = $Nom.ToLowerInvariant()
    if ($Entree.attrs.ContainsKey($k) -and $Entree.attrs[$k].Count) { return [string]$Entree.attrs[$k][0] }
    return $null
}

# Session complète : connexion au premier contrôleur qui répond, liaison avec
# le compte de service, lecture de la RootDSE. Les paramètres viennent de la
# section « annuaire » de config.json.
function Open-Annuaire {
    param([Parameter(Mandatory)]$Parametres, [hashtable]$Empreintes)
    Set-StrictMode -Off
    $serveurs = @($Parametres.serveurs | Where-Object { $_ })
    if (-not $serveurs.Count) { throw 'Aucun contrôleur de domaine dans la section « annuaire »' }
    $port = if ($Parametres.port) { [int]$Parametres.port } else { 636 }
    $mode = if ($Parametres.certificat) { [string]$Parametres.certificat } else { 'empreinte' }
    $derniere = ''
    foreach ($s in $serveurs) {
        $cx = $null
        try {
            $cx = Connect-Ldap -Serveur $s -Port $port -Certificat $mode -Empreintes $Empreintes
            $ident = [string]$Parametres.compte
            if ($ident -and $ident -notmatch '[@\\=]' -and $Parametres.domaine) { $ident = "$ident@$($Parametres.domaine)" }
            $l = Invoke-LiaisonLdap $cx $ident ([string]$Parametres.motDePasse)
            if (-not $l.ok) { throw "compte de service refusé : $(Get-MotifRefusAd $l.message)" }
            $rd = @(Find-Ldap $cx -Base '' -Portee base -Attributs @('defaultNamingContext', 'configurationNamingContext', 'dnsHostName'))
            if (-not $rd.Count) { throw 'RootDSE illisible' }
            $cx.defaut = Get-AttributLdap $rd[0] 'defaultNamingContext'
            $cx.configuration = Get-AttributLdap $rd[0] 'configurationNamingContext'
            $cx.nomDns = Get-AttributLdap $rd[0] 'dnsHostName'
            return $cx
        }
        catch { $derniere = $_.Exception.Message; Close-Ldap $cx }
    }
    throw "Annuaire injoignable : $derniere"
}

# (lot 283, 22/12, « dans la description de l'AD y a marqué » : « Compte admin Prénom NOM ») LE PRÉNOM D'UN COMPTE, pour le
# « Bonjour » de l'accueil : son givenName s'il a l'air d'un prénom ; sinon, pour un compte d'administration décrit
# « Compte admin Prénom NOM » (leur usage : le champ Prénom de ces comptes vaut « Admin », ou rien), le prénom de la
# description. Une description qui n'est pas un nom (« Compte admin tâches planifiées et services ») ne donne rien.
# Des mots ne sont jamais des prénoms : la même liste que web/bonjour.js (PAS_PRENOM).
$script:PAS_PRENOM = @('admin', 'admins', 'administrateur', 'administratrice', 'administrator', 'adm', 'adm1', 'compte', 'service',
    'support', 'test', 'tests', 'essai', 'utilisateur', 'user', 'informatique', 'info', 'dsi', 'si', 'technicien', 'technicienne', 'tech',
    'invite', 'guest', 'root', 'system', 'systeme', 'helpdesk', 'hotline', 'assistance', 'prestataire', 'stagiaire', 'accueil', 'secretariat',
    'direction', 'sauvegarde', 'backup', 'scan', 'scanner', 'imprimante', 'generique', 'partage', 'commun', 'reseau', 'exploitation', 'local')
function Test-PrenomPlausible {
    param([string]$Prenom)
    $p = ([string]$Prenom).Trim()
    # des lettres (accents compris), puis lettres, espaces, tirets, apostrophes (droite \x27, typographique \p{Pf}) ; 40 au plus
    if (-not $p -or $p.Length -gt 40 -or $p -cnotmatch '^[\p{L}\p{M}][\p{L}\p{M} \x27\p{Pf}-]*$') { return $false }
    $sans = -join @($p.Normalize([Text.NormalizationForm]::FormD).ToCharArray() | Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' })
    foreach ($m in ($sans.ToLowerInvariant() -split '[\s\-]+')) { if ($m -and $script:PAS_PRENOM -contains $m) { return $false } }
    return $true
}
function Get-PrenomDeDescription {
    param([string]$Description)
    $d = (([string]$Description) -replace '[\x00-\x1f\x7f]', ' ').Trim()
    $m = [regex]::Match($d, '^(?i)compte\s+(?:d[\x27\p{Pf}]\s*)?(?:admin(?:istrat(?:eur|rice|ion))?|adm)\s+(?:de\s+|d[\x27\p{Pf}]\s*|pour\s+)?(.+)$')
    if (-not $m.Success) { return '' }
    $mots = @($m.Groups[1].Value.Trim() -split '\s+' | Where-Object { $_ })
    if ($mots.Count -lt 2 -or $mots.Count -gt 4) { return '' }
    $nom = [System.Collections.Generic.List[string]]::new(); $prenom = [System.Collections.Generic.List[string]]::new()
    foreach ($w in $mots) {
        if ($w -cmatch '^\p{Lu}[\p{Lu}\x27\p{Pf}\-]+$') { $nom.Add($w) }                                     # le NOM, en capitales
        elseif ($w -cmatch '^\p{Lu}[\p{Ll}\p{M}]+(?:-\p{Lu}[\p{Ll}\p{M}]+)*$') { $prenom.Add($w) }           # Prénom, Jean-Pierre
        else { return '' }                                                                                  # un mot ordinaire : pas un nom
    }
    if (-not $nom.Count -or -not $prenom.Count -or $prenom.Count -gt 2) { return '' }
    $p = $prenom -join ' '
    if (Test-PrenomPlausible $p) { return $p }
    return ''
}
function Get-PrenomCompte {
    param([string]$GivenName, [string]$Description)
    $g = (([string]$GivenName) -replace '[\x00-\x1f\x7f]', '').Trim()
    if ($g.Length -gt 40) { $g = $g.Substring(0, 40).Trim() }
    if (Test-PrenomPlausible $g) { return $g }
    return (Get-PrenomDeDescription $Description)
}

# Vérifie un identifiant et un mot de passe, et l'appartenance à un groupe
# (groupes imbriqués compris, par la règle LDAP_MATCHING_RULE_IN_CHAIN).
# Rend @{ ok; nom; motif }.
function Test-IdentifiantsAnnuaire {
    param([Parameter(Mandatory)]$Parametres, [string]$Utilisateur, [string]$MotDePasse, [string]$Groupe, [hashtable]$Empreintes)
    Set-StrictMode -Off
    if (-not $Utilisateur -or -not $MotDePasse) { return @{ ok = $false; motif = 'Identifiant et mot de passe requis' } }
    $court = $Utilisateur -replace '^.*\\', '' -replace '@.*$', ''
    if ($court -notmatch '^[A-Za-z0-9._ -]{1,64}$') { return @{ ok = $false; motif = 'Identifiant invalide' } }
    $ident = if ($Utilisateur -match '[@\\]') { $Utilisateur } elseif ($Parametres.domaine) { "$court@$($Parametres.domaine)" } else { $court }
    $port = if ($Parametres.port) { [int]$Parametres.port } else { 636 }
    $mode = if ($Parametres.certificat) { [string]$Parametres.certificat } else { 'empreinte' }
    $derniere = 'Annuaire injoignable'
    foreach ($s in @($Parametres.serveurs | Where-Object { $_ })) {
        $cx = $null
        try {
            $cx = Connect-Ldap -Serveur $s -Port $port -Certificat $mode -Empreintes $Empreintes -DelaiMs 3000
            $l = Invoke-LiaisonLdap $cx $ident $MotDePasse
            if (-not $l.ok) { return @{ ok = $false; motif = (Get-MotifRefusAd $l.message) } }
            $rd = @(Find-Ldap $cx -Base '' -Portee base -Attributs @('defaultNamingContext', 'configurationNamingContext'))
            $base = Get-AttributLdap $rd[0] 'defaultNamingContext'
            $confU = Get-AttributLdap $rd[0] 'configurationNamingContext'   # (lot 279) pour l'autorité des certificats
            # (lot 277, revue du 11/12) LE COMPTE QUI S'EST CONNECTÉ, pas un homonyme. La liaison se fait avec l'identité tapée
            # (« alice@fmt.bzh », « FMT\alice », ou « alice » complété du domaine) ; le compte était ensuite cherché par son seul
            # nom court (sAMAccountName = alice). Si l'adresse de connexion (UPN) d'un compte X commence comme le nom court d'un
            # compte Y, X entrait sous le nom de Y, avec les groupes de Y. On suit l'ordre de l'annuaire : l'UPN exact d'abord ;
            # à défaut, l'UPN implicite (nom court @ domaine de l'annuaire) ; « DOMAINE\nom » : le nom court.
            # (lot 281) givenName : le prénom, pour le « Bonjour » de l'accueil (lu avec le compte de la personne, comme le reste) ;
            # (lot 283) description : « Compte admin Prénom NOM », pour les comptes d'administration sans vrai prénom
            $attrsU = @('displayName', 'distinguishedName', 'sAMAccountName', 'userPrincipalName', 'givenName', 'description')
            $u = @()
            if ($ident -match '^(.+)@([^@]+)$') {
                $prefU = $Matches[1]; $suffU = $Matches[2].ToLowerInvariant()
                $escI = $ident -replace '\\', '\5c' -replace '\(', '\28' -replace '\)', '\29' -replace '\*', '\2a'
                $u = @(Find-Ldap $cx -Base $base -Filtre "(&(objectCategory=person)(userPrincipalName=$escI))" -Attributs $attrsU)
                # (ADRIA, modification locale) connexion aussi par l'adresse e-mail : à défaut d'UPN exact, le compte dont l'attribut
                # mail est EXACTEMENT l'identité tapée — un seul, sinon rien (pas de rapprochement par le nom court, cf. lot 277)
                if (-not $u.Count) {
                    $uM = @(Find-Ldap $cx -Base $base -Filtre "(&(objectCategory=person)(mail=$escI))" -Attributs $attrsU)
                    if ($uM.Count -eq 1) { $u = $uM }
                }
                if (-not $u.Count) {
                    $dnsBase = (@([regex]::Matches([string]$base, '(?i)DC=([^,]+)') | ForEach-Object { $_.Groups[1].Value }) -join '.').ToLowerInvariant()
                    $dnsConf = ([string]$Parametres.domaine).ToLowerInvariant()
                    if ($prefU -ieq $court -and ($suffU -eq $dnsBase -or ($dnsConf -and $suffU -eq $dnsConf))) {
                        $u = @(Find-Ldap $cx -Base $base -Filtre "(&(objectCategory=person)(sAMAccountName=$court))" -Attributs $attrsU)
                    }
                }
            }
            else { $u = @(Find-Ldap $cx -Base $base -Filtre "(&(objectCategory=person)(sAMAccountName=$court))" -Attributs $attrsU) }
            if (-not $u.Count) { return @{ ok = $false; motif = 'Compte introuvable dans l''annuaire' } }
            $dnU = $u[0].dn
            $nom = Get-AttributLdap $u[0] 'displayName'
            $samU = Get-AttributLdap $u[0] 'sAMAccountName'
            $idU = if ($samU) { $samU } else { $court }
            if (-not $nom) { $nom = $idU }
            # (lot 281, 283) le prénom : le givenName s'il en a l'air, sinon celui de la description « Compte admin Prénom NOM » ;
            # vide sinon (la page dit alors « Bonjour » tout court, ou le prénom choisi dans « Personnaliser l'accueil »)
            $prenomU = Get-PrenomCompte -GivenName (Get-AttributLdap $u[0] 'givenName') -Description (Get-AttributLdap $u[0] 'description')
            if ($Groupe) {
                $escG = $Groupe -replace '\\', '\5c' -replace '\(', '\28' -replace '\)', '\29' -replace '\*', '\2a'
                $g = @(Find-Ldap $cx -Base $base -Filtre "(&(objectCategory=group)(cn=$escG))" -Attributs @('cn'))
                if (-not $g.Count) { return @{ ok = $false; motif = "Groupe « $Groupe » introuvable dans l'annuaire" } }
                $esc = $g[0].dn -replace '\\', '\5c' -replace '\(', '\28' -replace '\)', '\29' -replace '\*', '\2a'
                $escU = $dnU -replace '\\', '\5c' -replace '\(', '\28' -replace '\)', '\29' -replace '\*', '\2a'
                $m = @(Find-Ldap $cx -Base $base -Filtre "(&(distinguishedName=$escU)(memberOf:1.2.840.113556.1.4.1941:=$esc))" -Attributs @('cn'))
                if (-not $m.Count) { return @{ ok = $false; motif = "Accès réservé aux membres du groupe « $Groupe »" } }
            }
            # (lot 279) l'autorité des certificats LDAPS, lue au plus une fois par jour sur CETTE session (déjà vérifiée : empreinte
            # retenue, personne authentifiée et du bon groupe) — la collecte n'a pas de compte de service en production. Sans effet
            # sur la connexion elle-même, qui est acquise.
            if ($Empreintes -and $confU -and -not (Test-AutoritesAJour $Empreintes)) { try { Set-AutoritesLues -Empreintes $Empreintes -Liste (Read-AutoritesLdap -Cx $cx -Configuration $confU) } catch {} }
            return @{ ok = $true; nom = $nom; identifiant = $idU; prenom = $prenomU }
        }
        catch { $derniere = $_.Exception.Message }
        finally { Close-Ldap $cx }
    }
    return @{ ok = $false; motif = $derniere }
}

# ------------------------------------------------ ordinateurs et sites

# Liste des ordinateurs du domaine, par l'ADSI de Windows si aucun compte de
# service n'est configuré, sinon par LDAPS (seule voie dans le conteneur).
function Get-OrdinateursAnnuaire {
    param($Parametres, [hashtable]$Empreintes)
    Set-StrictMode -Off
    $liste = [System.Collections.Generic.List[object]]::new()
    $ajouter = {
        param($nom, $dns, $os, $ver, $uac, $llt)
        $build = 0
        if ($ver -match '\((\d+)\)') { $build = [int]$Matches[1] }
        $dern = $null
        if ($llt) { try { $dern = [datetime]::FromFileTimeUtc([long]$llt) } catch {} }
        $liste.Add([pscustomobject]@{
                nom = [string]$nom; dns = [string]$dns; os = [string]$os; version = [string]$ver; build = $build
                desactive = [bool]([int]$uac -band 2); dernierLogon = $dern
            })
    }
    if ($Parametres -and $Parametres.compte) {
        $cx = Open-Annuaire -Parametres $Parametres -Empreintes $Empreintes
        try {
            foreach ($e in (Find-Ldap $cx -Base $cx.defaut -Filtre '(objectCategory=computer)' -Attributs @('name', 'dNSHostName', 'operatingSystem', 'operatingSystemVersion', 'userAccountControl', 'lastLogonTimestamp'))) {
                & $ajouter (Get-AttributLdap $e 'name') (Get-AttributLdap $e 'dNSHostName') (Get-AttributLdap $e 'operatingSystem') `
                    (Get-AttributLdap $e 'operatingSystemVersion') (Get-AttributLdap $e 'userAccountControl') (Get-AttributLdap $e 'lastLogonTimestamp')
            }
        }
        finally { Close-Ldap $cx }
        return $liste.ToArray()
    }
    $racine = [adsi]'LDAP://RootDSE'
    $defaut = [string]$racine.defaultNamingContext.Value
    $rc = [adsisearcher]::new([adsi]"LDAP://$defaut", '(objectCategory=computer)')
    $rc.PageSize = 1000
    [void]$rc.PropertiesToLoad.AddRange(@('name', 'dnshostname', 'operatingsystem', 'operatingsystemversion', 'useraccountcontrol', 'lastlogontimestamp'))
    foreach ($e in $rc.FindAll()) {
        $p = $e.Properties
        $v = { param($k) if ($p.Contains($k)) { $p[$k][0] } else { $null } }
        & $ajouter (& $v 'name') (& $v 'dnshostname') (& $v 'operatingsystem') (& $v 'operatingsystemversion') (& $v 'useraccountcontrol') (& $v 'lastlogontimestamp')
    }
    return $liste.ToArray()
}

# Sous-réseaux de sites lus par LDAPS (équivalent de la lecture ADSI de
# Get-InventaireAD, pour le conteneur).
function Get-SousReseauxAnnuaire {
    param([Parameter(Mandatory)]$Parametres, [hashtable]$Empreintes)
    Set-StrictMode -Off
    $cx = Open-Annuaire -Parametres $Parametres -Empreintes $Empreintes
    try {
        $r = Find-Ldap $cx -Base "CN=Subnets,CN=Sites,$($cx.configuration)" -Filtre '(objectClass=subnet)' -Attributs @('name', 'siteObject', 'description', 'location')
        $dcs = Find-Ldap $cx -Base $cx.defaut -Filtre '(&(objectCategory=computer)(userAccountControl:1.2.840.113556.1.4.803:=8192))' -Attributs @('name', 'dNSHostName')
        return @{
            domaine = ($cx.defaut -replace 'DC=', '' -replace ',', '.')
            sousReseaux = @($r | ForEach-Object { [pscustomobject]@{ cidr = (Get-AttributLdap $_ 'name'); site = ((Get-AttributLdap $_ 'siteObject') -replace '^CN=([^,]+),.*', '$1'); description = (Get-AttributLdap $_ 'description') } })
            controleurs = @($dcs | ForEach-Object { [pscustomobject]@{ nom = (Get-AttributLdap $_ 'dNSHostName'); ip = $null; site = '' } })
        }
    }
    finally { Close-Ldap $cx }
}

# ------------------------------------------------------- cycle de vie

# Fin des correctifs de sécurité (support étendu Microsoft, hors extension
# payante ESU). Pour Windows 10 et 11, la date dépend de la VERSION (build) et
# de l'ÉDITION : une même « Windows 11 » s'arrête à des dates différentes en
# Professionnel et en Entreprise.
function Get-FinSupportOs {
    param([string]$Os, [int]$Build)
    if (-not $Os) { return $null }
    $ent = $Os -match 'Entreprise|Enterprise|ducation'
    $ltsc = $Os -match 'LTSC|LTSB'
    $iot = $Os -match 'IoT'
    if ($Os -match 'Server') {
        if ($Os -match '2003') { return [datetime]'2015-07-14' }
        if ($Os -match '2008') { return [datetime]'2020-01-14' }
        if ($Os -match '2012') { return [datetime]'2023-10-10' }
        if ($Os -match '2016') { return [datetime]'2027-01-12' }
        if ($Os -match '2019') { return [datetime]'2029-01-09' }
        if ($Os -match '2022') { return [datetime]'2031-10-14' }
        if ($Os -match '2025') { return [datetime]'2034-10-10' }
        return $null
    }
    if ($Os -match 'Windows (XP|Vista|7)\b') { return [datetime]'2020-01-14' }
    if ($Os -match 'Windows 8') { return [datetime]'2023-01-10' }
    if ($Os -match 'Windows 10') {
        if ($ltsc) {
            switch ($Build) {
                10240 { return [datetime]'2025-10-14' }
                14393 { return [datetime]'2026-10-13' }
                17763 { return [datetime]'2029-01-09' }
                19044 { if ($iot) { return [datetime]'2032-01-13' } else { return [datetime]'2027-01-12' } }
            }
            return $null
        }
        return [datetime]'2025-10-14'
    }
    if ($Os -match 'Windows 11') {
        if ($ltsc -and $Build -eq 26100) { if ($iot) { return [datetime]'2034-10-10' } else { return [datetime]'2029-10-09' } }
        switch ($Build) {
            22000 { if ($ent) { return [datetime]'2024-10-08' } else { return [datetime]'2023-10-10' } }
            22621 { if ($ent) { return [datetime]'2025-10-14' } else { return [datetime]'2024-10-08' } }
            22631 { if ($ent) { return [datetime]'2026-11-10' } else { return [datetime]'2025-11-11' } }
            26100 { if ($ent) { return [datetime]'2027-10-12' } else { return [datetime]'2026-10-13' } }
            26200 { if ($ent) { return [datetime]'2028-10-10' } else { return [datetime]'2027-10-12' } }
        }
        return $null
    }
    return $null
}

# Recensement : les comptes ACTIFS (non désactivés, vus depuis moins de 90
# jours) regroupés par système, avec leur échéance. Les comptes fantômes d'un
# annuaire jamais nettoyé fausseraient tout.
function Get-CycleVie {
    param([object[]]$Ordinateurs, [datetime]$Maintenant = (Get-Date), [int]$JoursActif = 90, [int]$JoursImminent = 180)
    $actifs = @($Ordinateurs | Where-Object { -not $_.desactive -and $_.dernierLogon -and $_.dernierLogon -ge $Maintenant.ToUniversalTime().AddDays(-$JoursActif) -and $_.os })
    $groupes = foreach ($g in ($actifs | Group-Object os, build)) {
        $x = $g.Group[0]
        $fin = Get-FinSupportOs -Os $x.os -Build $x.build
        $statut = if ($null -eq $fin) { 'inconnu' } elseif ($fin -lt $Maintenant) { 'hors-support' } elseif ($fin -lt $Maintenant.AddDays($JoursImminent)) { 'imminent' } else { 'ok' }
        [ordered]@{
            os = $x.os; build = $x.build; nombre = $g.Count
            fin = $(if ($fin) { $fin.ToString('yyyy-MM-dd') } else { $null })
            joursRestants = $(if ($fin) { [int][math]::Floor(($fin - $Maintenant).TotalDays) } else { $null })
            statut = $statut
            serveur = [bool]($x.os -match 'Server')
            machines = @($g.Group | Sort-Object nom | ForEach-Object { $_.nom })
        }
    }
    $groupes = @($groupes | Sort-Object @{ e = { switch ($_.statut) { 'hors-support' { 0 } 'imminent' { 1 } 'inconnu' { 2 } default { 3 } } } }, @{ e = { if ($null -ne $_.joursRestants) { $_.joursRestants } else { 99999 } } }, @{ e = { $_.nombre }; Descending = $true })
    $somme = { param($st) [int](($groupes | Where-Object { $_.statut -eq $st } | ForEach-Object { $_.nombre } | Measure-Object -Sum).Sum) }
    return [ordered]@{
        genere = $Maintenant.ToString('o')
        actifs = $actifs.Count
        total = @($Ordinateurs).Count
        horsSupport = (& $somme 'hors-support')
        imminent = (& $somme 'imminent')
        aJour = (& $somme 'ok')
        inconnu = (& $somme 'inconnu')
        groupes = $groupes
    }
}

# Inventaire complet lu par LDAPS, sous la même forme que Get-InventaireAD
# (sites, parc par système, contrôleurs) : dans le conteneur, c'est lui qui
# remplace la lecture ADSI de Windows.
function Get-InventaireLdap {
    param([Parameter(Mandatory)]$Parametres, [hashtable]$Empreintes, [object[]]$Ordinateurs)
    Set-StrictMode -Off
    $inv = [ordered]@{ disponible = $false; domaine = ''; message = ''; sites = @(); parc = @{ total = 0; postes = 0; serveurs = 0; parSysteme = @() }; controleurs = @(); source = 'ldaps' }
    try {
        $l = Get-SousReseauxAnnuaire -Parametres $Parametres -Empreintes $Empreintes
        $inv.domaine = $l.domaine
        $inv.disponible = $true
        $inv.sites = @($l.sousReseaux | ForEach-Object {
                $n = Get-NomSite -Brut $_.site
                [pscustomobject]@{ code = $n.code; nom = $(if ($n.nom) { $n.nom } else { $_.cidr }); cidr = $_.cidr; type = (Get-TypeSousReseau -Texte "$($_.site) $($_.description)"); note = [string]$_.description }
            } | Sort-Object { if ($_.code) { [int]$_.code } else { 9999 } })
        $inv.controleurs = @($l.controleurs)
        $actifs = @($Ordinateurs | Where-Object { -not $_.desactive })
        $inv.parc.total = $actifs.Count
        $inv.parc.serveurs = @($actifs | Where-Object { $_.os -match 'Server' }).Count
        $inv.parc.postes = $inv.parc.total - $inv.parc.serveurs
        $inv.parc.parSysteme = @($actifs | Group-Object { if ($_.os) { $_.os } else { '(inconnu)' } } | Sort-Object Count -Descending | ForEach-Object { [pscustomobject]@{ systeme = $_.Name; nombre = $_.Count } })
    }
    catch { $inv.message = "Annuaire injoignable : $($_.Exception.Message)" }
    return $inv
}

# Table nom -> @{ os; version } attendue par le reste de Phare ($osAD), clés
# en minuscules, nom court ET nom DNS.
function ConvertTo-OsParNom {
    param([object[]]$Ordinateurs)
    $map = @{}
    foreach ($o in $Ordinateurs) {
        if (-not $o.os) { continue }
        $val = @{ os = $o.os; version = $o.version; build = $o.build }
        if ($o.dns) { $map[([string]$o.dns).ToLowerInvariant()] = $val }
        if ($o.nom) { $map[([string]$o.nom).ToLowerInvariant()] = $val }
    }
    return $map
}
# (lot 278) LES AUTORITÉS DE L'ANNUAIRE : les certificats d'autorité publiés dans la configuration de l'AD (Public Key Services :
# « Certification Authorities » et « AIA »), lus au plus une fois par jour pendant une session déjà sûre (empreinte retenue,
# compte de service). Rangés dans la table des empreintes sous la clé réservée « *autorites » (DER en base64, séparés par
# « ; ») : ils permettent d'accepter un certificat de contrôleur RENOUVELÉ (Test-RenouvellementLdap). En cas d'échec : rien.
function Update-AutoritesAnnuaire {
    param([Parameter(Mandatory)]$Parametres, [hashtable]$Empreintes)
    Set-StrictMode -Off
    if ($null -eq $Empreintes -or (Test-AutoritesAJour $Empreintes)) { return }
    $cx = Open-Annuaire -Parametres $Parametres -Empreintes $Empreintes
    try { Set-AutoritesLues -Empreintes $Empreintes -Liste (Read-AutoritesLdap -Cx $cx -Configuration $cx.configuration) }
    finally { Close-Ldap $cx }
}

# (lot 279) les autorités ont-elles été lues depuis moins d'un jour ?
function Test-AutoritesAJour {
    param([hashtable]$Empreintes)
    $lu = $null
    try { if ($Empreintes['*autoritesLu']) { $lu = [datetimeoffset]::Parse([string]$Empreintes['*autoritesLu'], [Globalization.CultureInfo]::InvariantCulture).LocalDateTime } } catch {}
    return [bool]($lu -and ((Get-Date) - $lu).TotalHours -lt 24)
}

# (lot 279) les certificats d'autorité, lus sur une session DÉJÀ ouverte et liée (compte de service, ou la personne qui se
# connecte : en production la collecte n'a pas de compte de service, l'annuaire ne sert qu'aux connexions). DER en base64.
function Read-AutoritesLdap {
    param($Cx, [string]$Configuration)
    Set-StrictMode -Off
    $l = [System.Collections.Generic.List[string]]::new()
    if (-not $Cx -or -not $Configuration) { return , $l }
    foreach ($b in @("CN=Certification Authorities,CN=Public Key Services,CN=Services,$Configuration", "CN=AIA,CN=Public Key Services,CN=Services,$Configuration")) {
        try {
            foreach ($e in @(Find-Ldap $Cx -Base $b -Portee un -Filtre '(objectClass=certificationAuthority)' -Attributs @('cACertificate') -Binaires @('cacertificate'))) {
                foreach ($v in @($e.attrs['cacertificate'])) {
                    if (-not $v -or $l.Contains($v)) { continue }
                    # un vrai certificat d'autorité seulement
                    try { $x = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new([Convert]::FromBase64String($v)); if ($x.Subject) { $l.Add($v) } } catch {}
                }
            }
        } catch {}
    }
    return , $l
}

# (lot 279) range les autorités lues ; l'heure de lecture est notée même sans résultat (nouvel essai le lendemain)
function Set-AutoritesLues {
    param([hashtable]$Empreintes, $Liste)
    if ($null -eq $Empreintes) { return }
    if (@($Liste).Count) { $Empreintes['*autorites'] = (@($Liste) -join ';') }
    $Empreintes['*autoritesLu'] = (Get-Date).ToString('o')
}

# Enregistre les empreintes retenues (mode « empreinte ») quand elles changent. Appelée par la collecte et par le serveur web,
# chacun dans son fil. (lot 278) Comparées au fichier, et non plus seulement comptées : une empreinte RENOUVELÉE, ou les
# autorités de l'annuaire, changent le contenu sans changer le nombre. -Avant est gardé pour les appels existants.
function Save-EmpreintesAnnuaire {
    param($Partage, [int]$Avant = -1)
    try {
        $h = [ordered]@{}
        foreach ($k in @($Partage.Empreintes.Keys | Sort-Object)) { $h[[string]$k] = [string]$Partage.Empreintes[$k] }
        $js = $h | ConvertTo-Json
        $deja = ''; try { if ([IO.File]::Exists($Partage.CheminEmpreintes)) { $deja = [IO.File]::ReadAllText($Partage.CheminEmpreintes) } } catch {}
        if ($js -eq $deja) { return }
        [IO.Directory]::CreateDirectory((Split-Path $Partage.CheminEmpreintes)) | Out-Null
        [IO.File]::WriteAllText($Partage.CheminEmpreintes + '.tmp', $js)
        [IO.File]::Move($Partage.CheminEmpreintes + '.tmp', $Partage.CheminEmpreintes, $true)
    } catch {}
}