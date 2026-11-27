# Notification par courriel.
#
# Un tableau de bord ne sert qu'à qui le regarde. Pour une équipe de deux ou
# trois personnes, l'alerte doit venir à elles. D'où ce module — mais avec trois
# garde-fous, parce qu'une supervision qui inonde la boîte aux lettres finit par
# être filtrée, et ne sert alors plus à rien :
#
#   1. RIEN N'EST ENVOYÉ TANT QUE LA SECTION `courriel` DE config.json N'EST PAS
#      REMPLIE ET `actif` MIS À VRAI. Par défaut, le module se tait.
#   2. On ne notifie que les TRANSITIONS (apparition, aggravation, retour à la
#      normale), jamais l'état courant répété.
#   3. Les transitions sont regroupées : un message par fenêtre de quelques
#      minutes, pas un par alerte. Une coupure de site fait donc un courriel,
#      pas dix-huit.
#
# Les alertes acquittées ou mises en silence ne déclenchent rien : quelqu'un
# s'en occupe déjà.
#
# Aucune dépendance : System.Net.Mail est dans .NET.

function Test-CourrielConfigure {
    param($Conf)
    if ($null -eq $Conf) { return $false }
    if (-not $Conf.actif) { return $false }
    if (-not $Conf.serveur) { return $false }
    if (-not $Conf.de) { return $false }
    if (-not @($Conf.destinataires).Where({ $_ })) { return $false }
    return $true
}

function Send-CourrielPhare {
    <#
      Rend $null si tout s'est bien passé, sinon le message d'erreur : l'appelant
      l'affiche dans l'interface plutôt que de le perdre.
    #>
    param(
        [Parameter(Mandatory)]$Conf,
        [Parameter(Mandatory)][string]$Sujet,
        [Parameter(Mandatory)][string]$Corps
    )
    if (-not (Test-CourrielConfigure $Conf)) { return 'courriel non configuré' }
    $client = $null; $msg = $null
    try {
        $port = if ($Conf.port) { [int]$Conf.port } else { 25 }
        $client = [System.Net.Mail.SmtpClient]::new([string]$Conf.serveur, $port)
        $client.EnableSsl = [bool]$Conf.tls
        $client.Timeout = 15000
        if ($Conf.utilisateur) {
            $client.Credentials = [System.Net.NetworkCredential]::new([string]$Conf.utilisateur, [string]$Conf.motDePasse)
        }
        else {
            # relais interne ouvert aux machines du domaine : pas d'identifiants
            $client.UseDefaultCredentials = $false
        }
        $msg = [System.Net.Mail.MailMessage]::new()
        $msg.From = [System.Net.Mail.MailAddress]::new([string]$Conf.de, 'Phare — supervision')
        foreach ($d in @($Conf.destinataires)) { if ($d) { $msg.To.Add([string]$d) } }
        $msg.Subject = $Sujet
        $msg.Body = $Corps
        $msg.BodyEncoding = [Text.Encoding]::UTF8
        $msg.SubjectEncoding = [Text.Encoding]::UTF8
        $client.Send($msg)
        return $null
    }
    catch { return $_.Exception.Message }
    finally {
        if ($msg) { try { $msg.Dispose() } catch {} }
        if ($client) { try { $client.Dispose() } catch {} }
    }
}

# Ouvrier autonome : l'envoi SMTP peut prendre une quinzaine de secondes, ce qui
# figerait la boucle de collecte. On l'exécute donc dans un espace d'exécution
# séparé, sans rien attendre. Le bloc doit être AUTONOME (il ne voit aucune
# fonction de ce fichier).
$script:TravailCourriel = {
    param($Conf, [string]$Sujet, [string]$Corps)
    $client = $null; $msg = $null
    try {
        $port = if ($Conf.port) { [int]$Conf.port } else { 25 }
        $client = [System.Net.Mail.SmtpClient]::new([string]$Conf.serveur, $port)
        $client.EnableSsl = [bool]$Conf.tls
        $client.Timeout = 15000
        if ($Conf.utilisateur) { $client.Credentials = [System.Net.NetworkCredential]::new([string]$Conf.utilisateur, [string]$Conf.motDePasse) }
        $msg = [System.Net.Mail.MailMessage]::new()
        $msg.From = [System.Net.Mail.MailAddress]::new([string]$Conf.de, 'Phare - supervision')
        foreach ($d in @($Conf.destinataires)) { if ($d) { $msg.To.Add([string]$d) } }
        $msg.Subject = $Sujet; $msg.Body = $Corps
        $msg.BodyEncoding = [Text.Encoding]::UTF8; $msg.SubjectEncoding = [Text.Encoding]::UTF8
        $client.Send($msg)
        return ''
    }
    catch { return $_.Exception.Message }
    finally {
        if ($msg) { try { $msg.Dispose() } catch {} }
        if ($client) { try { $client.Dispose() } catch {} }
    }
}

# Met en forme un lot de transitions en un message lisible, trié du plus grave
# au moins grave. Rend @{ sujet; corps } ou $null s'il n'y a rien à dire.
function Format-CourrielAlertes {
    param(
        [Parameter(Mandatory)]$Transitions,   # @{ type='ouverture'|'aggravation'|'cloture'; alerte=... }
        [string]$Organisation = '',
        [string]$Adresse = ''
    )
    $t = @($Transitions)
    if ($t.Count -eq 0) { return $null }

    $rang = @{ critique = 0; alerte = 1; ok = 2 }
    $ouvertures = @($t | Where-Object { $_.type -ne 'cloture' } |
        Sort-Object @{ Expression = { $rang[[string]$_.alerte.gravite] } }, @{ Expression = { [string]$_.alerte.cibleNom } })
    $clotures = @($t | Where-Object { $_.type -eq 'cloture' })

    $nbCrit = @($ouvertures | Where-Object { $_.alerte.gravite -eq 'critique' }).Count
    $sujet = if ($nbCrit) { "[Phare] $nbCrit incident(s) critique(s)" }
             elseif ($ouvertures.Count) { "[Phare] $($ouvertures.Count) alerte(s)" }
             else { "[Phare] $($clotures.Count) rétablissement(s)" }
    if ($Organisation) { $sujet += " — $Organisation" }

    $l = [System.Collections.Generic.List[string]]::new()
    if ($ouvertures.Count) {
        $l.Add('CE QUI NE VA PAS')
        $l.Add('')
        foreach ($x in $ouvertures) {
            $a = $x.alerte
            $marque = if ([string]$a.gravite -eq 'critique') { '[CRITIQUE]' } else { '[alerte]  ' }
            $suite = if ($x.type -eq 'aggravation') { ' (aggravation)' } else { '' }
            $l.Add("$marque $($a.cibleNom) — $($a.raison)$suite")
            if ($a.cible -and [string]$a.cible -ne [string]$a.cibleNom) { $l.Add("            $($a.cible)") }
        }
        $l.Add('')
    }
    if ($clotures.Count) {
        $l.Add('REVENU À LA NORMALE')
        $l.Add('')
        foreach ($x in $clotures) { $l.Add("[rétabli]  $($x.alerte.cibleNom) — $($x.alerte.raison)") }
        $l.Add('')
    }
    if ($Adresse) {
        $l.Add("Le détail, l'historique et l'acquittement : $Adresse")
        $l.Add('')
    }
    $l.Add('Message émis par Phare. Une alerte acquittée ou mise en silence ne déclenche pas de courriel.')
    return @{ sujet = $sujet; corps = ($l -join [Environment]::NewLine) }
}
