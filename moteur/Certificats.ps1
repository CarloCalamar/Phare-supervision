# Certificats.ps1 — date d'expiration des certificats TLS.
#
# Un certificat expiré ne fait tomber aucun serveur : il fait refuser la
# connexion par les clients, du jour au lendemain, sans que rien n'ait changé
# côté machine. C'est l'archétype de la panne qu'on voit venir des mois à
# l'avance et qu'on découvre le matin même. Mesuré le 2026-10-20 : les
# certificats LDAPS d'ad1 et d'AD2 ont expiré le 01/08/2023.

# Ouvrier AUTONOME : connexion TLS, lecture du certificat présenté, rien d'autre.
$script:TravailCertificat = {
    param($Hote, $Port, $NomServeur, $DelaiMs)
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "certificat $Hote`n") } catch {} }; throw 'démonstration : aucune adresse hors de la boucle locale' }   # (verrou de la démonstration)
    $r = [ordered]@{ ok = $false; erreur = $null; sujet = $null; emetteur = $null; expire = $null; debut = $null; autoSigne = $false; noms = @() }
    $client = [System.Net.Sockets.TcpClient]::new()
    try {
        $t = $client.ConnectAsync($Hote, [int]$Port)
        if (-not $t.Wait($DelaiMs) -or -not $client.Connected) { $r.erreur = "port $Port injoignable"; return $r }
        # on ne juge pas la chaîne ici : on veut LIRE le certificat, même expiré
        $cb = [System.Net.Security.RemoteCertificateValidationCallback] { param($s, $c, $ch, $e) return $true }
        $flux = [System.Net.Security.SslStream]::new($client.GetStream(), $false, $cb)
        $flux.ReadTimeout = $DelaiMs; $flux.WriteTimeout = $DelaiMs
        $sni = if ($NomServeur) { [string]$NomServeur } else { [string]$Hote }
        $flux.AuthenticateAsClient($sni)
        $c2 = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($flux.RemoteCertificate)
        $r.sujet = $c2.Subject; $r.emetteur = $c2.Issuer
        $r.expire = $c2.NotAfter.ToUniversalTime().ToString('o'); $r.debut = $c2.NotBefore.ToUniversalTime().ToString('o')
        $r.autoSigne = ($c2.Subject -eq $c2.Issuer)
        foreach ($ext in $c2.Extensions) {
            if ($ext.Oid.Value -eq '2.5.29.17') { $r.noms = @(($ext.Format($false) -split ',\s*') | ForEach-Object { $_ -replace '^(DNS Name|Nom DNS)=', '' } | Select-Object -First 8) }
        }
        $r.ok = $true
        try { $flux.Dispose() } catch {}
    }
    catch { $r.erreur = $_.Exception.Message -replace '\r?\n', ' ' }
    finally { try { $client.Dispose() } catch {} }
    return $r
}

# Cibles déclarées dans config.json, « certificats.cibles » : « hôte », « hôte:port »
# ou une URL « https://hôte[:port]/… ». Rend @{ hote; port; nom; libelle }.
function ConvertTo-CibleCertificat {
    param([string]$Texte)
    if (-not $Texte) { return $null }
    $t = $Texte.Trim()
    if ($t -match '^(?i)(https|ldaps)://([^/:]+)(?::(\d+))?') {
        $port = if ($Matches[3]) { [int]$Matches[3] } elseif ($Matches[1] -ieq 'ldaps') { 636 } else { 443 }
        return @{ hote = $Matches[2]; port = $port; nom = $Matches[2]; libelle = $t }
    }
    if ($t -match '^([A-Za-z0-9.-]+)(?::(\d+))?$') {
        $port = if ($Matches[2]) { [int]$Matches[2] } else { 443 }
        return @{ hote = $Matches[1]; port = $port; nom = $Matches[1]; libelle = $t }
    }
    return $null
}

# État d'un certificat lu : ok / alerte / critique, avec une raison écrite.
function Get-EtatCertificat {
    param($Lecture, [datetime]$Maintenant = (Get-Date), [int]$JoursAlerte = 30, [int]$JoursCritique = 7)
    if (-not $Lecture -or -not $Lecture.ok) {
        return @{ etat = 'inconnu'; raison = $(if ($Lecture) { "Certificat illisible : $($Lecture.erreur)" } else { 'Pas encore lu' }); jours = $null }
    }
    $fin = [datetime]::Parse([string]$Lecture.expire, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
    $j = [int][math]::Floor(($fin - $Maintenant.ToUniversalTime()).TotalDays)
    $date = $fin.ToLocalTime().ToString('dd/MM/yyyy')
    if ($j -lt 0) { return @{ etat = 'critique'; raison = "Certificat expiré depuis le $date (il y a $(-$j) jours)"; jours = $j } }
    if ($j -le $JoursCritique) { return @{ etat = 'critique'; raison = "Certificat expirant le $date (dans $j jour$(if ($j -gt 1) { 's' }))"; jours = $j } }
    if ($j -le $JoursAlerte) { return @{ etat = 'alerte'; raison = "Certificat expirant le $date (dans $j jours)"; jours = $j } }
    return @{ etat = 'ok'; raison = "Valide jusqu'au $date"; jours = $j }
}
