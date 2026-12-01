# Agent.ps1 — collecte des métriques via les agents NSClient++ déjà déployés sur le
# parc (protocole check_nt, TCP 12489). Lecture seule : seules les commandes de
# consultation sont utilisées, jamais les commandes d'action (redémarrage de
# service, etc.) exposées par la configuration.
#
# Avantage sur WMI/DCOM : aucun droit Windows à accorder, rien à installer, et
# protocole TCP simple -> compatible avec un hébergement en conteneur.
#Requires -Version 7.2

Set-StrictMode -Version Latest

# Commandes check_nt (lecture) : 1=version 2=charge CPU 3=uptime 4=disque 7=mémoire
function Invoke-CheckNt {
    param(
        [Parameter(Mandatory)][string]$Hote,
        [Parameter(Mandatory)][string]$MotDePasse,
        [Parameter(Mandatory)][string]$Requete,
        [int]$Port = 12489,
        [int]$DelaiMs = 1500
    )
    $c = [System.Net.Sockets.TcpClient]::new()
    try {
        $iar = $c.BeginConnect($Hote, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($DelaiMs)) { return $null }
        $c.EndConnect($iar)
        $c.ReceiveTimeout = $DelaiMs; $c.SendTimeout = $DelaiMs
        $s = $c.GetStream()
        $b = [Text.Encoding]::ASCII.GetBytes("$MotDePasse&$Requete`n")
        $s.Write($b, 0, $b.Length); $s.Flush()
        $buf = New-Object byte[] 8192
        $n = $s.Read($buf, 0, $buf.Length)
        if ($n -le 0) { return $null }
        $t = ([Text.Encoding]::UTF8.GetString($buf, 0, $n)).Trim()
        if ($t -match '^ERROR') { return $null }
        return $t
    }
    catch { return $null }
    finally { try { $c.Close() } catch {} }
}

function ConvertTo-NombreAgent {
    param([string]$Texte)
    if ([string]::IsNullOrWhiteSpace($Texte)) { return $null }
    $t = ($Texte -split '[,;]')[0].Trim()
    $d = 0.0
    if ([double]::TryParse($t, [ref]$d)) { return $d }
    return $null
}

# Ouvrier AUTONOME (ne dépend d'aucune fonction externe) : exécuté dans un runspace
# isolé par le collecteur, pour une collecte concurrente qui ne bloque jamais la boucle.
#
# LA LIAISON CHIFFRÉE (16/11/2026, NSClient++ 0.26 à l'essai sur SRV_GLPI). Depuis la 0.12.3,
# l'agent chiffre check_nt par défaut (TLS, certificat qu'il se fabrique à l'installation) ; les
# agents 0.5 du parc parlent en clair. Le mot de passe voyage dans CHAQUE requête : l'ouvrier ne
# l'envoie donc jamais à l'aveugle.
#   $Tls : $true  = cet agent chiffre — TLS exigé, plus jamais de repli en clair ;
#          $false = agent ancien, lu en clair ; s'il ne répond plus, on regarde s'il chiffre
#                   désormais (mis à niveau) ;
#          $null  = jamais lu : la poignée de main TLS d'abord (elle ne porte aucun secret),
#                   le clair seulement si l'agent ne chiffre pas.
#   $Empreinte : le SHA-256 du certificat RETENU à la première rencontre (il est auto-signé :
#          rien d'autre ne l'authentifie). Un autre certificat est refusé AVANT tout envoi —
#          sauf renouvellement à l'échéance (l'ancien, $CertFin, expiré ou à moins de 30 jours
#          de l'être) ; un agent réinstallé s'accepte depuis sa fiche (commande agent-certificat).
# Le résultat dit la liaison (tls), l'empreinte à retenir (empreinte, certFin), un certificat
# refusé (certChange) ou renouvelé (certRenouvele).
# (lot 155) $MotDePasse : une chaîne, ou la liste ordonnée des mots de passe réglés dans la page (@{ id; valeur }, celui
# que cette machine a retenu d'abord). Le suivant n'est essayé QUE si l'agent a répondu « mot de passe refusé » — jamais
# après un silence ou un refus d'adresse (allowed hosts) : un agent 0.5 parle en clair, on ne lui récite pas la liste.
# Le résultat dit lequel a servi (mdpId) ou que tous ont été refusés (mdpRefuse).
$script:TravailAgent = {
    param($Hote, $MotDePasse, $Port, $DelaiMs, $Lecteurs, $Services, $Compteurs, $Tls = $null, $Empreinte = '', $CertFin = '')
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "agent $Hote`n") } catch {} }; throw 'démonstration : aucune adresse hors de la boucle locale' }   # (verrou de la démonstration)
    # (lot 169) detail : ce qui a manqué à la dernière demande (connexion, chiffrement, réponse), pour un message qui dit où
    # la lecture échoue — « Agent injoignable ou poste non autorisé (allowed hosts) » couvrait tout, à tort le plus souvent
    $liaison = @{ tls = $Tls; empreinte = [string]$Empreinte; certFin = [string]$CertFin; refus = $false; renouvele = $false; mauvais = $false; mdp = 0; detail = '' }
    $mdps = @(foreach ($e in @($MotDePasse)) {
            if ($e -is [string]) { if ($e) { @{ id = ''; valeur = $e } } }
            elseif ($e) { $vE = if ($e -is [System.Collections.IDictionary]) { [string]$e['valeur'] } else { [string]$e.valeur }; $iE = if ($e -is [System.Collections.IDictionary]) { [string]$e['id'] } else { [string]$e.id }; if ($vE) { @{ id = $iE; valeur = $vE } } }
        })
    if (-not $mdps.Count) { $mdps = @(@{ id = ''; valeur = '' }) }
    $MotDePasse = [string]$mdps[0].valeur
    $accepter = [System.Net.Security.RemoteCertificateValidationCallback] { param($a, $b, $c, $d) $true }
    # la poignée de main sur une connexion ouverte ; le certificat est comparé à l'empreinte retenue
    # avant que quoi que ce soit ne parte ($null : refusé)
    function _tls($client, [string]$h) {
        $ssl = [System.Net.Security.SslStream]::new($client.GetStream(), $false, $accepter)
        $ssl.AuthenticateAsClient($h)
        $x = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($ssl.RemoteCertificate)
        $vue = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($x.RawData))
        if ($liaison.empreinte -and $vue -ne $liaison.empreinte) {
            $finAv = [datetime]::MinValue
            $echeance = $liaison.certFin -and [datetime]::TryParse($liaison.certFin, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$finAv) -and
                ($finAv.ToUniversalTime() -lt [datetime]::UtcNow.AddDays(30))
            if (-not $echeance) { $liaison.refus = $true; try { $ssl.Dispose() } catch {}; return $null }
            $liaison.renouvele = $true
        }
        $liaison.empreinte = $vue; $liaison.certFin = $x.NotAfter.ToUniversalTime().ToString('o')
        return $ssl
    }
    function _nt([string]$h, [int]$p, [string]$mdp, [string]$req, [int]$t) {
        $c = [System.Net.Sockets.TcpClient]::new()
        $etape = 'connexion'
        try {
            $iar = $c.BeginConnect($h, $p, $null, $null)
            if (-not $iar.AsyncWaitHandle.WaitOne($t)) { $liaison.detail = "le port $p ne répond pas en $t ms (service nscp arrêté, pare-feu ?)"; return $null }
            $c.EndConnect($iar); $c.ReceiveTimeout = $t; $c.SendTimeout = $t
            $etape = 'chiffrement (TLS)'
            $s = if ($liaison.tls -eq $true) { _tls $c $h } else { $c.GetStream() }
            if ($null -eq $s) { return $null }
            $etape = 'envoi de la demande'
            $b = [Text.Encoding]::ASCII.GetBytes("$mdp&$req`n")
            $s.Write($b, 0, $b.Length); $s.Flush()
            $etape = 'lecture de la réponse'
            $buf = New-Object byte[] 8192; $n = $s.Read($buf, 0, $buf.Length)
            if ($n -le 0) { $liaison.detail = "l'agent a fermé la connexion sans répondre (adresse non autorisée dans « allowed hosts » ?)"; return $null }
            $x = ([Text.Encoding]::UTF8.GetString($buf, 0, $n)).Trim()
            if ($x -match '^ERROR') {
                if ($x -match '(?i)password') { $liaison.mauvais = $true }
                # (lot 169, mesuré le 27/11 sur les agents 0.26 et 0.27 : un mot de passe faux reçoit « ERROR: Bad request. »,
                # le bon la version) sur la liaison CHIFFRÉE — l'agent est celui dont le certificat est retenu —, c'est un
                # refus du mot de passe : le suivant réglé dans la page peut être essayé. En clair, on ne récite rien.
                elseif ($req -eq '1' -and $liaison.tls -eq $true -and $x -match '(?i)bad request') { $liaison.mauvais = $true }
                $court = ($x -replace '[\x00-\x1F]', ' '); if ($court.Length -gt 80) { $court = $court.Substring(0, 80) + '…' }
                $liaison.detail = "il répond « $court »"
                return $null
            }
            return $x
        } catch {
            $ex = $_.Exception; while ($ex.InnerException) { $ex = $ex.InnerException }
            $m = [string]$ex.Message
            $liaison.detail = if ($etape -eq 'connexion' -and $m -match '(?i)refus|refused|actively') { "le port $p est fermé (service nscp arrêté ?)" }
                elseif ($m -match '(?i)reset|réinitialis|forcibly|aborted|unexpected EOF|0 bytes|closed the transport') { "l'agent a coupé la connexion pendant : $etape (adresse non autorisée dans « allowed hosts » ?)" }
                elseif ($m -match '(?i)timed out|délai|timeout|did not properly respond') { "pas de réponse en $t ms pendant : $etape" }
                else { "$etape : $m" }
            return $null
        } finally { try { $c.Close() } catch {} }
    }
    # (lot 155) la version (commande 1) avec chaque mot de passe tour à tour, tant que l'agent dit « Invalid password »
    function _v1 {
        for ($k = 0; $k -lt $mdps.Count; $k++) {
            $liaison.mauvais = $false
            $x = _nt $Hote $Port ([string]$mdps[$k].valeur) '1' $DelaiMs
            if ($x) { $liaison.mdp = $k; return $x }
            if (-not $liaison.mauvais -or $liaison.refus) { return $null }
        }
        return $null
    }
    # la poignée de main seule, sans rien envoyer : cet agent chiffre-t-il ?
    function _chiffre([string]$h, [int]$p, [int]$t) {
        $c = [System.Net.Sockets.TcpClient]::new()
        try {
            $iar = $c.BeginConnect($h, $p, $null, $null)
            if (-not $iar.AsyncWaitHandle.WaitOne($t)) { return $false }
            $c.EndConnect($iar); $c.ReceiveTimeout = $t; $c.SendTimeout = $t
            return ($null -ne (_tls $c $h)) -or $liaison.refus
        } catch { return $false } finally { try { $c.Close() } catch {} }
    }
    function _num([string]$t) {
        # Toujours en culture invariante : sur un poste français, « 0.003 »
        # (latence disque en secondes) était refusé ou mal lu. Une virgule seule
        # est prise pour la décimale.
        if ([string]::IsNullOrWhiteSpace($t)) { return $null }
        $s = (($t -split '[;&]')[0]).Trim()
        if ($s -match '^-?\d+,\d+$') { $s = $s.Replace(',', '.') }
        else { $s = ($s -split ',')[0] }
        $v = 0.0
        if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
        return $null
    }
    $r = [ordered]@{
        disponible = $false; source = 'agent'; erreur = $null
        os = $null; version = $null; build = $null; uptimeSec = $null
        ramTotaleOctets = $null; ramUtiliseeOctets = $null; ramPct = $null
        cpuPct = $null; cpuNom = $null; nbCoeurs = $null
        fabricant = $null; modele = $null; disques = @()
        tls = $null; empreinte = $null; certFin = $null; certChange = $false; certRenouvele = $false
    }
    $v = $null
    if ($liaison.tls -eq $true) { $v = _v1 }
    elseif ($liaison.tls -eq $false) {
        $v = _v1
        if (-not $v -and -not $liaison.mauvais -and (_chiffre $Hote $Port $DelaiMs)) { $liaison.tls = $true; if (-not $liaison.refus) { $v = _v1 } }
    }
    else {
        $liaison.tls = [bool](_chiffre $Hote $Port $DelaiMs)
        if (-not $liaison.refus) { $v = _v1 }
    }
    # (lot 155) le mot de passe qui a servi : toutes les requêtes suivantes le reprennent
    $MotDePasse = [string]$mdps[$liaison.mdp].valeur
    $r.mdpId = $(if ($v) { [string]$mdps[$liaison.mdp].id } else { $null })
    $r.mdpRefuse = [bool](-not $v -and $liaison.mauvais)
    if ($liaison.tls -eq $true) { $r.tls = $true; $r.empreinte = $liaison.empreinte; $r.certFin = $liaison.certFin; $r.certRenouvele = [bool]$liaison.renouvele }
    elseif ($v) { $r.tls = $false }
    if ($liaison.refus) {
        $r.certChange = $true
        $r.erreur = "Le certificat de l'agent a changé : rien ne lui est envoyé tant qu'il n'est pas accepté"
        return $r
    }
    if (-not $v -and $r.mdpRefuse) { $r.erreur = $(if ($mdps.Count -gt 1) { "L'agent refuse les $($mdps.Count) mots de passe réglés dans Phare" } else { "L'agent refuse le mot de passe réglé dans Phare" }) + $(if ($liaison.detail) { " ($($liaison.detail))" }); return $r }
    # (lot 169) où la lecture échoue, plutôt que « injoignable ou allowed hosts » pour tout
    if (-not $v) { $r.erreur = "Agent injoignable : " + $(if ($liaison.detail) { $liaison.detail } else { "aucune réponse" }); return $r }
    $r.version = $v; $r.disponible = $true
    $u = _num (_nt $Hote $Port $MotDePasse '3' $DelaiMs)
    if ($null -ne $u) { $r.uptimeSec = [int]$u }
    $m = _nt $Hote $Port $MotDePasse '7' $DelaiMs
    if ($m) {
        $p = $m -split '&'
        if ($p.Count -ge 2) {
            $t = _num $p[0]; $x = _num $p[1]
            if ($t -gt 0) { $r.ramTotaleOctets = [double]$t; $r.ramUtiliseeOctets = [double]$x; $r.ramPct = [int][math]::Round($x / $t * 100) }
        }
    }
    $cl = _num (_nt $Hote $Port $MotDePasse '2&5' $DelaiMs)
    if ($null -ne $cl) { $r.cpuPct = [int][math]::Round($cl) }
    $dq = [System.Collections.Generic.List[object]]::new()
    foreach ($l in $Lecteurs) {
        $d = _nt $Hote $Port $MotDePasse "4&$l" $DelaiMs
        if (-not $d) { continue }
        $p = $d -split '&'
        if ($p.Count -lt 2) { continue }
        $a = _num $p[0]; $b = _num $p[1]
        if ($null -eq $a -or $null -eq $b) { continue }
        $tot = [math]::Max([double]$a, [double]$b); $libre = [math]::Min([double]$a, [double]$b)
        if (-not ($tot -gt 0)) { continue }
        $dq.Add([ordered]@{
            lettre = "${l}:"; totalOctets = $tot; libreOctets = $libre
            tailleGo = [math]::Round($tot / 1GB, 1); libreGo = [math]::Round($libre / 1GB, 1)
            pctLibre = [int][math]::Round($libre / $tot * 100)
        })
    }
    $r.disques = @($dq)

    # Services Windows (commande 5 = SERVICESTATE, lecture seule). Même logique
    # que ConvertFrom-EtatService dans Services.ps1 : l'ouvrier est autonome et
    # ne voit aucune fonction extérieure.
    if ($Services) {
        $sv = [System.Collections.Generic.List[object]]::new()
        foreach ($s in @($Services)) {
            $rep = _nt $Hote $Port $MotDePasse "5&ShowAll&$s" $DelaiMs
            $etat = 'inconnu'
            if ($rep -and $rep -match '^\s*(\d)\s*&\s*(.*)$') {
                $code = [int]$Matches[1]; $txt = $Matches[2]
                if ($txt -match '(?i)failed to open|n.existe pas|does not exist|not found') { $etat = 'absent' }
                elseif ($txt -match '(?i):\s*(start|stop|continue|pause) pending') { $etat = 'transition' }
                elseif ($txt -match '(?i):\s*(started|running)\b') { $etat = 'demarre' }
                elseif ($txt -match '(?i):\s*(stopped|paused)\b') { $etat = 'arrete' }
                elseif ($code -eq 0) { $etat = 'demarre' } elseif ($code -eq 2) { $etat = 'arrete' }
            }
            $sv.Add([ordered]@{ nom = [string]$s; etat = $etat })
        }
        $r.services = @($sv)
    }
    # Compteurs de performance (commande 8 = COUNTER)
    if ($Compteurs) {
        $cp = [System.Collections.Generic.List[object]]::new()
        foreach ($c in @($Compteurs)) {
            $n = if ($c.echantillons) { [math]::Min(5, [math]::Max(1, [int]$c.echantillons)) } else { 1 }
            $lus = [System.Collections.Generic.List[double]]::new()
            for ($k = 0; $k -lt $n; $k++) {
                if ($k) { Start-Sleep -Milliseconds 1000 }
                $v = _num (_nt $Hote $Port $MotDePasse "8&$($c.chemin)" $DelaiMs)
                if ($null -ne $v) { $lus.Add($v) }
            }
            if (-not $lus.Count) { continue }
            $v = ($lus | Measure-Object -Average).Average
            if ($c.facteur) { $v = $v * [double]$c.facteur }
            if ($null -ne $c.complementA) { $v = [double]$c.complementA - $v }
            $cp.Add([ordered]@{ nom = [string]$c.nom; valeur = [math]::Round([math]::Max(0, $v), 1); unite = [string]$c.unite
                    seuilAlerte = $c.seuilAlerte; seuilCritique = $c.seuilCritique })
        }
        $r.compteurs = @($cp)
    }
    return $r
}

# La même lecture, sans runspace (essais, lecture ponctuelle) : l'ouvrier lui-même, liaison chiffrée comprise.
function Get-MetriquesAgentChiffre {
    param(
        [Parameter(Mandatory)][string]$Hote,
        [Parameter(Mandatory)][string]$MotDePasse,
        [int]$Port = 12489,
        [int]$DelaiMs = 1500,
        [string[]]$Lecteurs = @('C', 'D', 'E', 'F'),
        $Services = $null, $Compteurs = $null,
        $Tls = $null, [string]$Empreinte = '', [string]$CertFin = ''
    )
    return (& $script:TravailAgent $Hote $MotDePasse $Port $DelaiMs $Lecteurs $Services $Compteurs $Tls $Empreinte $CertFin)
}

# (en clair seulement : gardée pour un agent ancien ; le collecteur passe par l'ouvrier)
function Get-MetriquesAgent {
    param(
        [Parameter(Mandatory)][string]$Hote,
        [Parameter(Mandatory)][string]$MotDePasse,
        [int]$Port = 12489,
        [int]$DelaiMs = 1500,
        [string[]]$Lecteurs = @('C', 'D', 'E', 'F')
    )
    $r = [ordered]@{
        disponible = $false; source = 'agent'; erreur = $null
        os = $null; version = $null; build = $null; uptimeSec = $null
        ramTotaleOctets = $null; ramUtiliseeOctets = $null; ramPct = $null
        cpuPct = $null; cpuNom = $null; nbCoeurs = $null
        fabricant = $null; modele = $null; disques = @()
    }

    # 1) l'agent répond-il ? (si non : inutile d'insister)
    $v = Invoke-CheckNt -Hote $Hote -MotDePasse $MotDePasse -Requete '1' -Port $Port -DelaiMs $DelaiMs
    if (-not $v) { $r.erreur = "Agent injoignable ou poste non autorise (allowed hosts)"; return $r }
    $r.version = $v
    $r.disponible = $true

    # 2) uptime (secondes)
    $u = ConvertTo-NombreAgent (Invoke-CheckNt -Hote $Hote -MotDePasse $MotDePasse -Requete '3' -Port $Port -DelaiMs $DelaiMs)
    if ($null -ne $u) { $r.uptimeSec = [int]$u }

    # 3) mémoire : reponse "total&utilise" en octets
    $m = Invoke-CheckNt -Hote $Hote -MotDePasse $MotDePasse -Requete '7' -Port $Port -DelaiMs $DelaiMs
    if ($m) {
        $p = $m -split '&'
        if ($p.Count -ge 2) {
            $tot = ConvertTo-NombreAgent $p[0]; $uti = ConvertTo-NombreAgent $p[1]
            if ($tot -gt 0) {
                $r.ramTotaleOctets = [double]$tot
                $r.ramUtiliseeOctets = [double]$uti
                $r.ramPct = [int][math]::Round($uti / $tot * 100)
            }
        }
    }

    # 4) charge CPU sur 5 minutes (%)
    $cp = ConvertTo-NombreAgent (Invoke-CheckNt -Hote $Hote -MotDePasse $MotDePasse -Requete '2&5' -Port $Port -DelaiMs $DelaiMs)
    if ($null -ne $cp) { $r.cpuPct = [int][math]::Round($cp) }

    # 5) disques : reponse "libre&total" en octets, lettre par lettre.
    #    Mesure sur l'agent 0.5.2.35 : '58212450304&267855638528' = 54,2 Go libres
    #    sur 249,5 Go. Par securite on prend le plus grand des deux comme total,
    #    l'espace libre ne pouvant jamais depasser la taille du disque.
    $dq = [System.Collections.Generic.List[object]]::new()
    foreach ($l in $Lecteurs) {
        $d = Invoke-CheckNt -Hote $Hote -MotDePasse $MotDePasse -Requete "4&$l" -Port $Port -DelaiMs $DelaiMs
        if (-not $d) { continue }
        $p = $d -split '&'
        if ($p.Count -lt 2) { continue }
        $a = ConvertTo-NombreAgent $p[0]; $b = ConvertTo-NombreAgent $p[1]
        if ($null -eq $a -or $null -eq $b) { continue }
        $tot = [math]::Max([double]$a, [double]$b)
        $libre = [math]::Min([double]$a, [double]$b)
        if (-not ($tot -gt 0)) { continue }
        $dq.Add([ordered]@{
            lettre = "${l}:"; totalOctets = [double]$tot; libreOctets = $libre
            tailleGo = [math]::Round($tot / 1GB, 1); libreGo = [math]::Round($libre / 1GB, 1)
            pctLibre = [int][math]::Round($libre / $tot * 100)
        })
    }
    $r.disques = @($dq)
    return $r
}
