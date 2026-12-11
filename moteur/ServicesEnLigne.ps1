# Phare — les SERVICES EN LIGNE (13/11/2026).
#
# Sa demande : « tu penses c'est jouable de me faire un autre menu avec la détection des pannes
# mondiales ? Exemple : depuis hier 19 h, Microsoft 365 est en panne mondiale, et ça aurait été
# super pratique de le savoir direct. »
#
# Les pannes des services dont le parc dépend, d'après leurs PAGES DE STATUT PUBLIQUES :
#   - Microsoft 365 et Azure : status.cloud.microsoft, la page publique où Microsoft annonce les
#     incidents d'ampleur (api/posts/mac, api/posts/azure — mesuré le 13/11 : « Service
#     degradation », Exchange Online, Outlook, Teams…) ;
#   - les pages « Statuspage » (TeamViewer, AnyDesk, FortiCloud, Ubiquiti, Cloudflare…) :
#     api/v2/incidents/unresolved.json, les incidents en cours ;
#   - Google Workspace : appsstatus/dashboard/incidents.json.
# Rien n'est envoyé, aucun compte : de simples lectures de pages publiques, toutes les 5 minutes,
# par un ouvrier de fond. Une panne qui touche vraiment le service devient une alerte (« Panne du
# service en ligne »), qui passe au mur ; un incident mineur, ou qui ne touche qu'un à-côté (le
# forum de TeamViewer, le 13/11), est seulement montré dans le menu « Services en ligne ».

# Le catalogue : les services suivis d'office (defaut), et ceux qu'on peut ajouter d'un clic.
# seuil : à partir de quel impact une panne devient une alerte — « degrade » (service dégradé)
# ou « panne » (service interrompu) seulement, pour un service dont les incidents « majeurs »
# touchent souvent des produits que le parc n'utilise pas (Cloudflare : Workers, R2…).
$script:SERVICES_EN_LIGNE = @(
    [ordered]@{ cle = 'm365'; nom = 'Microsoft 365'; type = 'microsoft'; url = 'https://status.cloud.microsoft/api/posts/mac'; page = 'https://status.cloud.microsoft/'
        usage = 'Outlook et Exchange Online, Teams, OneDrive, SharePoint, Entra ID'; defaut = $true; seuil = 'degrade' }
    [ordered]@{ cle = 'azure'; nom = 'Microsoft Azure'; type = 'microsoft'; url = 'https://status.cloud.microsoft/api/posts/azure'; page = 'https://azure.status.microsoft/fr-fr/status'
        usage = "l’infrastructure de Microsoft, dont les connexions Entra ID"; defaut = $true; seuil = 'degrade' }
    [ordered]@{ cle = 'teamviewer'; nom = 'TeamViewer'; type = 'statuspage'; url = 'https://status.teamviewer.com/api/v2/incidents/unresolved.json'; page = 'https://status.teamviewer.com/'
        usage = "la prise en main à distance (409 postes l’ont, d’après GLPI)"; defaut = $true; seuil = 'degrade' }
    [ordered]@{ cle = 'anydesk'; nom = 'AnyDesk'; type = 'statuspage'; url = 'https://status.anydesk.com/api/v2/incidents/unresolved.json'; page = 'https://status.anydesk.com/'
        usage = 'la prise en main à distance'; defaut = $true; seuil = 'degrade' }
    [ordered]@{ cle = 'forticloud'; nom = 'FortiCloud'; type = 'statuspage'; url = 'https://status.forticloud.com/api/v2/incidents/unresolved.json'; page = 'https://status.forticloud.com/'
        usage = 'la gestion en ligne des FortiGate et leurs mises à jour FortiGuard'; defaut = $true; seuil = 'degrade' }
    [ordered]@{ cle = 'ubiquiti'; nom = 'Ubiquiti (UniFi)'; type = 'statuspage'; url = 'https://status.ui.com/api/v2/incidents/unresolved.json'; page = 'https://status.ui.com/'
        usage = "les comptes UniFi et l’accès à distance au contrôleur"; defaut = $true; seuil = 'degrade' }
    [ordered]@{ cle = 'cloudflare'; nom = 'Cloudflare'; type = 'statuspage'; url = 'https://www.cloudflarestatus.com/api/v2/incidents/unresolved.json'; page = 'https://www.cloudflarestatus.com/'
        usage = 'une grande part des sites web et des DNS publics (1.1.1.1)'; defaut = $true; seuil = 'panne' }
    [ordered]@{ cle = 'google'; nom = 'Google Workspace'; type = 'google'; url = 'https://www.google.com/appsstatus/dashboard/incidents.json'; page = 'https://www.google.com/appsstatus/dashboard/'
        usage = 'Gmail, Drive, Meet'; defaut = $false; seuil = 'degrade' }
    [ordered]@{ cle = 'dropbox'; nom = 'Dropbox'; type = 'statuspage'; url = 'https://status.dropbox.com/api/v2/incidents/unresolved.json'; page = 'https://status.dropbox.com/'
        usage = 'le partage de fichiers'; defaut = $false; seuil = 'degrade' }
    [ordered]@{ cle = 'github'; nom = 'GitHub'; type = 'statuspage'; url = 'https://www.githubstatus.com/api/v2/incidents/unresolved.json'; page = 'https://www.githubstatus.com/'
        usage = 'le code et les outils de développement'; defaut = $false; seuil = 'degrade' }
    [ordered]@{ cle = 'atlassian'; nom = 'Atlassian'; type = 'statuspage'; url = 'https://status.atlassian.com/api/v2/incidents/unresolved.json'; page = 'https://status.atlassian.com/'
        usage = 'Jira, Confluence, Trello'; defaut = $false; seuil = 'degrade' }
)

# Un incident qui ne touche qu'un à-côté du service : son forum, son site web, sa documentation…
# (le 13/11, l'incident « majeur » de TeamViewer était celui de sa Community)
$script:SERVICES_A_COTE = '(?i)communit|forum|blog|\bweb ?site\b|site web|documentation|\bdocs?\b|marketplace|status ?page|support (portal|site)|academy|training|formation|careers|store|shop|partner portal'

# les statuts, en français
$script:SERVICES_STATUTS_FR = @{
    'investigating' = 'analyse en cours'; 'identified' = 'cause identifiée'; 'monitoring' = 'correctif appliqué, sous surveillance'
    'resolved' = 'résolu'; 'postmortem' = 'résolu'; 'scheduled' = 'maintenance prévue'; 'in_progress' = 'maintenance en cours'; 'verifying' = 'vérification'
    'service degradation' = 'service dégradé'; 'service interruption' = 'service interrompu'; 'restoring service' = 'rétablissement en cours'
    'extended recovery' = 'rétablissement prolongé'; 'investigation suspended' = 'analyse suspendue'; 'service restored' = 'rétabli'
    'false positive' = 'fausse alerte'; 'post-incident report published' = 'rapport publié'
}
function Get-StatutServiceFr([string]$Statut) {
    $k = $Statut.Trim().ToLowerInvariant()
    if ($script:SERVICES_STATUTS_FR.ContainsKey($k)) { return $script:SERVICES_STATUTS_FR[$k] }
    return $Statut.Trim()
}

# du HTML de Microsoft, un texte brut ligne à ligne
function ConvertFrom-HtmlStatut([string]$Html) {
    $t = [regex]::Replace($Html, '(?i)<br\s*/?>|</div>|</p>|</li>|</h\d>', "`n")
    $t = [regex]::Replace($t, '<[^>]+>', '')
    $t = [System.Net.WebUtility]::HtmlDecode($t)
    return ((($t -split "`n") | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join "`n")
}

# « Friday, November 13, 2026, at 3:00 PM UTC » -> date ISO (ou '')
function ConvertFrom-DateMicrosoft([string]$Texte) {
    $m = [regex]::Match($Texte, '(?i)([A-Z][a-z]+ \d{1,2}, \d{4}),? at (\d{1,2}:\d{2} ?[AP]M) UTC')
    if (-not $m.Success) { return '' }
    try {
        $d = [datetime]::Parse("$($m.Groups[1].Value) $($m.Groups[2].Value)", [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal)
        return ([datetimeoffset]::new([datetime]::SpecifyKind($d, 'Utc'))).ToString('o')
    } catch { return '' }
}

# Le titre d'un incident, EN FRANÇAIS (13/11, sa demande : « si les alertes mondiales pouvaient être en
# français, ça serait parfait »). Pas de service de traduction ici (aucune clé) : les éditeurs écrivent
# leurs titres sur quelques modèles (« Users may be unable to connect to… », « Elevated error rate
# for… »), traduits par des règles. Une phrase n'est rendue que si elle est ENTIÈREMENT reconnue —
# sinon '' : l'alerte se dit alors sans le titre, avec l'état et les services touchés, qui suffisent.
$script:VERBES_FR = [ordered]@{
    'connect to' = 'se connecter à'; 'sign in to' = 'se connecter à'; 'sign into' = 'se connecter à'; 'log in to' = 'se connecter à'; 'sign in' = 'se connecter'
    'access' = 'accéder à'; 'send or receive email' = 'envoyer ou recevoir des courriels'; 'send and receive email' = 'envoyer et recevoir des courriels'
    'send email' = 'envoyer des courriels'; 'receive email' = 'recevoir des courriels'; 'make or receive calls' = 'passer ou recevoir des appels'
    'load' = 'charger'; 'open' = 'ouvrir'; 'join' = 'rejoindre'; 'view' = 'voir'; 'use' = 'utiliser'; 'start' = 'démarrer'; 'save' = 'enregistrer'
    'search' = 'rechercher dans'; 'create' = 'créer'; 'upload' = 'déposer'; 'download' = 'télécharger'; 'edit' = 'modifier'; 'print' = 'imprimer'
    'reach' = 'joindre'; 'authenticate to' = 's''authentifier sur'; 'authenticate' = 's''authentifier'
}
$script:OBJETS_FR = [ordered]@{
    '(?i)^the (?=[A-Z])' = ''
    '(?i)\bNorth America\b' = 'Amérique du Nord'; '(?i)\bSouth America\b' = 'Amérique du Sud'; '(?i)\bAsia( Pacific)?\b' = 'Asie'; '(?i)\bAfrica\b' = 'Afrique'; '(?i)\bAustralia\b' = 'Australie'; '(?i)\bthe United States\b' = 'États-Unis'; '(?i)\bthe UK\b' = 'Royaume-Uni'
    '(?i)\bin (Europe|EMEA|Amérique du Nord|Amérique du Sud|Asie|Afrique|Australie|France)\b' = 'en $1'; '(?i)\bin (États-Unis|Royaume-Uni)\b' = 'au $1'
    '(?i)^(customers|users) (?=en |au )' = ''
    '(?i)\bmultiple (.+?) services\b' = 'plusieurs services $1'; '(?i)\bsome (.+?) features\b' = 'certaines fonctions de $1'; '(?i)\bsome features\b' = 'certaines fonctions'
    '(?i)\btheir mailbox(es)?\b' = 'leur boîte aux lettres'; '(?i)\bOutlook on the web\b' = 'Outlook sur le web'; '(?i)\busing\b' = 'via'; '(?i)\bwhen sending email\b' = 'à l''envoi des courriels'; '(?i)\btheir files\b' = 'leurs fichiers'; '(?i)\bmeetings\b' = 'des réunions'; '(?i)\bfiles\b' = 'des fichiers'
    '(?i)\bthe service\b' = 'le service'; '(?i)\bthe portal\b' = 'le portail'; '(?i)\bthe admin center\b' = 'le centre d''administration'; '(?i)\bemails?\b' = 'les courriels'
    '(?i)(?<!plusieurs )\bservices\b' = 'des services'; '(?i)\bwebsite\b' = 'le site web'; '(?i)\b and \b' = ' et '; '(?i)\b or \b' = ' ou '
    '(?i) in (?=[A-Z])' = ' dans '
}
# des mots anglais qui, restés dans la traduction, la trahiraient : on renonce alors
$script:ANGLAIS_RESTANT = '(?i)\b(the|with|when|from|for|their|some|may|might|are|is|be|to|of|in|on|not|being|which|that|using|after|while|issues?|errors?|delays?|unable|users?|startup|loading|degraded|elevated|increased|intermittent|investigating|experiencing|connections?|updates?|delivery|customers?|sessions?|requests?|traffic|processing|notifications?|events?|sync|synchroni[sz]ation|availability|downloads?|uploads?|logins?|accounts?|calls?|messages?|devices?|regions?|changes?|producing|workers|jobs?|queues?|builds?|reports?|data)\b'
function Get-ObjetFrancais([string]$Texte) {
    $t = $Texte.Trim()
    foreach ($k in $script:OBJETS_FR.Keys) { $t = [regex]::Replace($t, $k, [string]$script:OBJETS_FR[$k]) }
    return $t
}
function Get-TitreFrancais([string]$Titre) {
    Set-StrictMode -Off
    $t = ($Titre -replace '\s+', ' ').Trim().TrimEnd('.')
    if (-not $t) { return '' }
    $res = ''
    $qui = { param($s) switch -Regex ($s) { '^(?i)some\s*$' { 'Certains utilisateurs' } '^(?i)all\s*$' { 'Tous les utilisateurs' } '^(?i)a subset of\s*$' { 'Une partie des utilisateurs' } default { 'Des utilisateurs' } } }
    $m = [regex]::Match($t, '^(?i)(some |all |a subset of )?users (may be|might be|could be|are|were) unable to (.+)$')
    if ($m.Success) {
        $reste = $m.Groups[3].Value; $verbe = $null
        foreach ($v in $script:VERBES_FR.Keys) { if ($reste -match ('^(?i)' + [regex]::Escape($v) + '(\s|$)')) { $verbe = $v; break } }
        if ($verbe) {
            $obj = Get-ObjetFrancais ($reste.Substring($verbe.Length))
            $mode = if ($m.Groups[2].Value -match '(?i)^(are|were)') { 'ne peuvent pas' } else { 'risquent de ne pas pouvoir' }
            $res = (& $qui $m.Groups[1].Value) + " $mode " + $script:VERBES_FR[$verbe] + $(if ($obj) { ' ' + $obj } else { '' })
            $res = $res -replace 'à le ', 'au ' -replace 'à les ', 'aux ' -replace 'à des ', 'à ' -replace 'de le ', 'du '
        }
    }
    if (-not $res) {
        $m = [regex]::Match($t, '^(?i)(some |all )?users (may|might|could) (experience|see|encounter|notice) (delays|issues|errors|failures|degraded performance|intermittent issues|latency)( (with|in|when using|accessing|on) (.+))?$')
        if (-not $m.Success) { $m = [regex]::Match($t, '^(?i)(some |all )?users (are|were) (experiencing|seeing|encountering) (delays|issues|errors|failures|degraded performance|intermittent issues|latency)( (with|in|when using|accessing|on) (.+))?$') }
        # (« … delays receiving email in Outlook » : le geste au gérondif)
        $g = [regex]::Match($t, '^(?i)(some |all )?users (may|might|could|are|were) (experience|see|encounter|notice|experiencing|seeing|encountering) (delays|issues|errors|failures|intermittent issues) (when )?(sending and receiving|sending or receiving|sending|receiving|accessing|connecting to|signing in to|signing into|loading|opening|joining|using|viewing|searching|syncing|uploading|downloading|saving) (.+)$')
        if (-not $m.Success -and $g.Success) {
            $nomG = @{ 'delays' = 'des retards'; 'issues' = 'des problèmes'; 'errors' = 'des erreurs'; 'failures' = 'des échecs'; 'intermittent issues' = 'des problèmes intermittents' }[$g.Groups[4].Value.ToLowerInvariant()]
            $geste = @{ 'sending and receiving' = 'à l''envoi et à la réception de'; 'sending or receiving' = 'à l''envoi ou à la réception de'; 'sending' = 'à l''envoi de'; 'receiving' = 'à la réception de'
                'accessing' = 'pour accéder à'; 'connecting to' = 'pour se connecter à'; 'signing in to' = 'pour se connecter à'; 'signing into' = 'pour se connecter à'; 'loading' = 'au chargement de'; 'opening' = 'à l''ouverture de'
                'joining' = 'pour rejoindre'; 'using' = 'en utilisant'; 'viewing' = 'à l''affichage de'; 'searching' = 'pour rechercher dans'; 'syncing' = 'à la synchronisation de'; 'uploading' = 'au dépôt de'; 'downloading' = 'au téléchargement de'; 'saving' = 'à l''enregistrement de' }[$g.Groups[6].Value.ToLowerInvariant()]
            $modeG = if ($g.Groups[2].Value -match '(?i)^(are|were)') { 'rencontrent' } else { 'risquent de rencontrer' }
            $res = (& $qui $g.Groups[1].Value) + " $modeG $nomG $geste " + (Get-ObjetFrancais $g.Groups[7].Value)
        }
        if ($m.Success) {
            $nom = @{ 'delays' = 'des retards'; 'issues' = 'des problèmes'; 'errors' = 'des erreurs'; 'failures' = 'des échecs'; 'degraded performance' = 'des lenteurs'; 'intermittent issues' = 'des problèmes intermittents'; 'latency' = 'des lenteurs' }[$m.Groups[4].Value.ToLowerInvariant()]
            $mode = if ($m.Groups[2].Value -match '(?i)^(are|were)') { 'rencontrent' } else { 'risquent de rencontrer' }
            $res = (& $qui $m.Groups[1].Value) + " $mode $nom" + $(if ($m.Groups[7].Value) { ' sur ' + (Get-ObjetFrancais $m.Groups[7].Value) } else { '' })
        }
    }
    if (-not $res) {
        $modeles = @(
            @{ r = '^(?i)(elevated|increased|high) error rates? (for|on|in|with|when using) (.+)$'; f = 'Taux d''erreur en hausse sur {3}' }
            @{ r = '^(?i)(elevated|increased|high) (latency|response times?) (for|on|in|with) (.+)$'; f = 'Lenteurs sur {4}' }
            @{ r = '^(?i)degraded performance (for|of|on|in|with) (.+)$'; f = 'Performances dégradées sur {2}' }
            @{ r = '^(?i)(partial|major|full) outage (of|for|in|on|affecting) (.+)$'; f = 'Panne {1} : {3}' }
            @{ r = '^(?i)(.+) (is|are) (down|unavailable|not available|inaccessible)$'; f = '{1} : indisponible' }
            @{ r = '^(?i)(.+) (outage|service disruption|disruption)$'; f = 'Panne : {1}' }
            @{ r = '^(?i)(investigating )?(issues?|problems?) (with|on|in|affecting) (.+)$'; f = 'Problèmes sur {4}' }
            @{ r = '^(?i)(connectivity|connection|login|sign-in|authentication) (issues?|problems?|errors?|failures?)( (for|with|in|on|affecting) (.+))?$'; f = 'Problèmes de {1}{3}' }
            @{ r = '^(?i)(.+) (is|are) (having|experiencing) (intermittent )?(access|connectivity|connection|login|sign-in) issues$'; f = '{1} : problèmes {4}de {5}' }
            @{ r = '^(?i)delays? (in|with|for|on) (.+)$'; f = 'Retards sur {2}' }
        )
        $motsFr = @{ 'connectivity' = 'connexion'; 'connection' = 'connexion'; 'login' = 'connexion'; 'sign-in' = 'connexion'; 'authentication' = 'authentification'; 'access' = 'accès'
            'partial' = 'partielle'; 'major' = 'majeure'; 'full' = 'totale'; 'intermittent ' = 'intermittents ' }
        foreach ($md in $modeles) {
            $m = [regex]::Match($t, $md.r); if (-not $m.Success) { continue }
            $res = [regex]::Replace($md.f, '\{(\d)\}', { param($x) $v = $m.Groups[[int]$x.Groups[1].Value].Value
                    if ($v -match '^ ') { return (' sur ' + (Get-ObjetFrancais ($v.Trim() -replace '^(?i)(for|with|in|on|affecting) ', ''))) }
                    $k = $v.ToLowerInvariant(); if ($motsFr.ContainsKey($k)) { $motsFr[$k] } else { Get-ObjetFrancais $v } })
            break
        }
    }
    if (-not $res) { return '' }
    $res = ($res -replace '\s+', ' ').Trim()
    $res = $res -replace '\bde les ', 'des ' -replace '\bde le ', 'du ' -replace '\bà les ', 'aux ' -replace '\bà le ', 'au ' -replace '\bde (?=[aeéiouhAEÉIOU])', 'd''' -replace '\bsur en ', 'en ' -replace '\bsur au ', 'au ' -replace '\bsur (?=(Europe|EMEA|Amérique|Asie|Afrique|Australie|France)\b)', 'en ' -replace '\bsur (?=(États-Unis|Royaume-Uni)\b)', 'au '
    if ($res -match $script:ANGLAIS_RESTANT) { return '' }
    return $res.Substring(0, 1).ToUpperInvariant() + $res.Substring(1)
}

# (ConvertFrom-Json fait des dates ISO des [datetime] : on les rend en ISO, avec leur décalage)
function ConvertTo-IsoStatut($V) {
    if ($null -eq $V -or "$V" -eq '') { return '' }
    if ($V -is [datetime]) { return $V.ToString('o') }
    if ($V -is [datetimeoffset]) { return $V.ToString('o') }
    return [string]$V
}
$script:RANG_IMPACT = @{ 'info' = 0; 'mineur' = 1; 'degrade' = 2; 'panne' = 3 }

# La réponse d'une page de statut, lue : l'état du service (ok, mineur, degrade, panne) et
# ses incidents en cours — chacun avec son titre, son impact, son statut (en français), ses
# dates, les services touchés, ce qu'en dit la dernière communication, et s'il vaut une alerte.
function Read-StatutService {
    param([Parameter(Mandatory)]$Source, [string]$Corps)
    Set-StrictMode -Off
    $res = [ordered]@{ etat = 'inconnu'; incidents = @() }
    if (-not $Corps) { return $res }
    $j = $Corps | ConvertFrom-Json -Depth 40 -ErrorAction Stop
    $seuil = if ($Source.seuil) { [int]$script:RANG_IMPACT[[string]$Source.seuil] } else { 2 }
    $incidents = [System.Collections.Generic.List[object]]::new()
    switch ([string]$Source.type) {
        'microsoft' {
            $st = [string]$j.Status
            if (-not $st -or $st -match '(?i)^available$|restored|resolved|false positive') { break }
            $texte = ConvertFrom-HtmlStatut ([string]$j.Message)
            # « - Exchange Online: Users may… » : les services touchés
            $touches = @([regex]::Matches($texte, '(?m)^- ([^:\r\n]{2,60}):') | ForEach-Object { $_.Groups[1].Value.Trim() } | Select-Object -Unique)
            $actuel = ''
            $mA = [regex]::Match($texte, '(?im)^Current status:\s*(.+)$'); if ($mA.Success) { $actuel = $mA.Groups[1].Value.Trim() }
            $suite = ''; $mS = [regex]::Match($texte, '(?im)^Next update by:\s*(.+)$'); if ($mS.Success) { $suite = ConvertFrom-DateMicrosoft $mS.Groups[1].Value }
            $debut = ''; $mD = [regex]::Match($texte, '(?im)^Start time:\s*(.+)$'); if ($mD.Success) { $debut = ConvertFrom-DateMicrosoft $mD.Groups[1].Value }
            $impact = if ($st -match '(?i)interruption|outage') { 'panne' } else { 'degrade' }
            $incidents.Add([ordered]@{ id = [string]$j.Id; titre = [string]$j.Title; titreFr = (Get-TitreFrancais ([string]$j.Title)); impact = $impact; statut = (Get-StatutServiceFr $st)
                debut = $debut; publie = (ConvertTo-IsoStatut $j.AuthoredDateTime); maj = (ConvertTo-IsoStatut $j.LastUpdatedTime); suite = $suite
                actuel = $(if ($actuel.Length -gt 600) { $actuel.Substring(0, 600) + '…' } else { $actuel }); touches = @($touches); lien = [string]$Source.page
                aCote = $false; alerte = ([int]$script:RANG_IMPACT[$impact] -ge $seuil) })
        }
        'statuspage' {
            foreach ($i in @($j.incidents)) {
                if (-not $i) { continue }
                $impact = switch ([string]$i.impact) { 'critical' { 'panne' } 'major' { 'degrade' } 'minor' { 'mineur' } default { 'info' } }
                $comps = @(@($i.components) | Where-Object { $_ } | ForEach-Object { [string]$_.name } | Select-Object -Unique)
                # un à-côté : tous ses composants le sont (ou, sans composant, son titre le dit)
                $aCote = if ($comps.Count) { -not @($comps | Where-Object { $_ -notmatch $script:SERVICES_A_COTE }).Count } else { [string]$i.name -match $script:SERVICES_A_COTE }
                $der = @($i.incident_updates | Where-Object { $_ })[0]
                $corpsMaj = if ($der) { ([string]$der.body -replace '\s+', ' ').Trim() } else { '' }
                $incidents.Add([ordered]@{ id = [string]$i.id; titre = [string]$i.name; titreFr = (Get-TitreFrancais ([string]$i.name)); impact = $impact; statut = (Get-StatutServiceFr ([string]$i.status))
                    debut = (ConvertTo-IsoStatut $i.created_at); publie = (ConvertTo-IsoStatut $i.created_at); maj = (ConvertTo-IsoStatut $i.updated_at); suite = ''
                    actuel = $(if ($corpsMaj.Length -gt 600) { $corpsMaj.Substring(0, 600) + '…' } else { $corpsMaj }); touches = @($comps | Select-Object -First 12)
                    # (lot 277) le lien vient de la page de statut de l'éditeur : https seulement (un « javascript: » deviendrait un lien de la page)
                    lien = $(if ([string]$i.shortlink -match '^https://[^\s"<>]+$') { [string]$i.shortlink } else { [string]$Source.page })
                    aCote = [bool]$aCote; alerte = ((-not $aCote) -and [int]$script:RANG_IMPACT[$impact] -ge $seuil) })
            }
        }
        'google' {
            foreach ($i in @($j)) {
                if (-not $i -or $i.end) { continue }   # terminé
                $impact = switch ([string]$i.status_impact) { 'SERVICE_OUTAGE' { 'panne' } 'SERVICE_DISRUPTION' { 'degrade' } 'SERVICE_INFORMATION' { 'info' } default { 'mineur' } }
                $titre = (([string]$i.external_desc) -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
                $titre = ([string]$titre -replace '[#*_`]', '').Trim()
                $der = @($i.most_recent_update)[0]
                $txt = if ($der) { ([string]$der.text -replace '[#*_`]', '' -replace '\s+', ' ').Trim() } else { '' }
                $incidents.Add([ordered]@{ id = [string]$i.id; titre = $titre; titreFr = (Get-TitreFrancais $titre); impact = $impact; statut = $(if ($der -and $der.status) { Get-StatutServiceFr ([string]$der.status) } else { '' })
                    debut = (ConvertTo-IsoStatut $i.begin); publie = (ConvertTo-IsoStatut $i.created); maj = (ConvertTo-IsoStatut $i.modified); suite = ''
                    actuel = $(if ($txt.Length -gt 600) { $txt.Substring(0, 600) + '…' } else { $txt }); touches = @(@($i.affected_products) | ForEach-Object { [string]$_.title } | Select-Object -First 12)
                    lien = $(if ($i.uri) { 'https://www.google.com/appsstatus/dashboard/' + [string]$i.uri } else { [string]$Source.page })
                    aCote = $false; alerte = ([int]$script:RANG_IMPACT[$impact] -ge $seuil) })
            }
        }
    }
    # l'état du service : l'impact le plus fort de ses incidents (un simple avis ne compte pas)
    $pire = 0
    foreach ($x in $incidents) { if (-not $x.aCote) { $r = [int]$script:RANG_IMPACT[[string]$x.impact]; if ($r -gt $pire) { $pire = $r } } }
    $res.etat = switch ($pire) { 3 { 'panne' } 2 { 'degrade' } 1 { 'mineur' } default { 'ok' } }
    # les incidents qui valent une alerte d'abord, puis du plus grave au plus léger
    $res.incidents = @($incidents | Sort-Object @{ e = { -not $_.alerte } }, @{ e = { -[int]$script:RANG_IMPACT[[string]$_.impact] } })
    return $res
}

# Le contrôle d'un service suivi, quand une panne vaut une alerte : « Panne du service en ligne »
# (le mur en fait « Panne du service en ligne : Microsoft 365 »). Rien quand tout va bien.
function Get-ControleService {
    param([Parameter(Mandatory)]$Source, $Etat, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not $Etat) { return $null }
    $al = @(@($Etat.incidents) | Where-Object { $_.alerte })
    if (-not $al.Count) { return $null }
    $i = $al[0]
    $grav = if (@($al | Where-Object { $_.impact -eq 'panne' }).Count) { 'critique' } else { 'alerte' }
    $lib = if ($i.impact -eq 'panne') { 'service interrompu' } else { 'service dégradé' }
    $t = @($i.touches)
    $plus = if ($al.Count -gt 1) { " (+ $($al.Count - 1) autre$(if ($al.Count -gt 2) { 's' }) incident$(if ($al.Count -gt 2) { 's' }))" } else { '' }
    $hote = try { ([uri][string]$Source.page).Host } catch { [string]$Source.cle }
    return [pscustomobject]@{
        id = 'SVC-' + [string]$Source.cle; categorie = 'Services en ligne'; libelle = [string]$Source.nom; hote = $hote
        etat = $grav; ms = -1; ports = @(); vu = $Maintenant.ToString('o')
        # (13/11, « si les alertes mondiales pouvaient être en français ») : rédigée en français — l'état,
        # le titre quand on sait le traduire (Get-TitreFrancais), les services touchés ; le mur en garde
        # « Panne mondiale : Microsoft 365 » (ce qui précède le tiret)
        raison = "Panne mondiale : $($Source.nom) — $($lib)$(if ($i.statut -and $i.statut -ne $lib) { " ($($i.statut))" })$(if ($i.titreFr) { ". $($i.titreFr)" })$plus$(if ($t.Count) { " (touche $(($t | Select-Object -First 3) -join ', ')$(if ($t.Count -gt 3) { " et $($t.Count - 3) autre$(if ($t.Count -gt 4) { 's' })" }))" })"
    }
}

# L'OUVRIER (dans le jeu d'espaces d'exécution de Phare) : les pages de statut, lues toutes en
# même temps. Il ne lit que : rien n'est interprété ici (Read-StatutService le fait, dans le
# collecteur), et chaque réponse est bornée à 600 Ko.
$script:TravailServices = {
    param($P)
    Set-StrictMode -Off
    $h = [System.Net.Http.HttpClient]::new(); $h.Timeout = [TimeSpan]::FromSeconds(15)
    $h.DefaultRequestHeaders.UserAgent.ParseAdd('Phare-supervision/1.0')
    $h.DefaultRequestHeaders.Accept.ParseAdd('application/json')
    $taches = @{}
    foreach ($s in @($P.sources)) { try { $taches[[string]$s.cle] = $h.GetAsync([string]$s.url) } catch { $taches[[string]$s.cle] = $null } }
    foreach ($s in @($P.sources)) {
        $r = [ordered]@{ cle = [string]$s.cle; code = 0; corps = ''; erreur = '' }
        $t = $taches[[string]$s.cle]
        try {
            if (-not $t) { throw 'adresse refusée' }
            $rep = $t.GetAwaiter().GetResult()
            $r.code = [int]$rep.StatusCode
            if ($rep.IsSuccessStatusCode) {
                $c = $rep.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                if ($c.Length -gt 600000) { $r.erreur = 'réponse trop longue' } else { $r.corps = $c }
            } else { $r.erreur = "la page répond HTTP $($r.code)" }
        } catch {
            $ex = $_.Exception; while ($ex.InnerException) { $ex = $ex.InnerException }
            $r.erreur = if ($ex -is [System.Threading.Tasks.TaskCanceledException]) { 'pas de réponse en 15 s' } else { [string]$ex.Message }
        }
        $r
    }
    try { $h.Dispose() } catch {}
}
