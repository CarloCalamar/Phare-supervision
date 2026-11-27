# Notifications.ps1 — Microsoft Teams et GLPI.
#
# TEAMS. Les « connecteurs Office 365 » sont en cours de retrait ; leur
# remplaçant est un flux Workflows (« Publier dans un canal lorsqu'une requête
# webhook est reçue »), qui attend une carte adaptative enveloppée dans un
# message. Ce format est aussi accepté par les anciens connecteurs : une seule
# charge utile convient aux deux.
#
# GLPI. Vous l'hébergez déjà : une alerte CRITIQUE ouvre un ticket, son
# rétablissement y ajoute un suivi. Par l'API REST de GLPI (jetons
# d'application et d'utilisateur, à créer dans Configuration > Générale > API).
# Une alerte acquittée ou en silence n'ouvre rien : quelqu'un s'en occupe déjà.
#
# Les deux ouvriers sont AUTONOMES et tournent en tâche de fond : un appel
# HTTP peut prendre des secondes, il ne doit jamais bloquer la collecte.

function Format-CarteTeams {
    # (lot 157) -Essai : le mode Essai, vers le canal de test — le titre le dit
    param([object[]]$Transitions, [string]$Organisation, [string]$Adresse, [switch]$Essai)
    $lignes = [System.Collections.Generic.List[object]]::new()
    $nbCrit = @($Transitions | Where-Object { $_.type -ne 'cloture' -and $_.alerte.gravite -eq 'critique' }).Count
    $nbAl = @($Transitions | Where-Object { $_.type -ne 'cloture' -and $_.alerte.gravite -eq 'alerte' }).Count
    $nbOk = @($Transitions | Where-Object { $_.type -eq 'cloture' }).Count
    $titre = @()
    if ($nbCrit) { $titre += "$nbCrit critique$(if ($nbCrit -gt 1) { 's' })" }
    if ($nbAl) { $titre += "$nbAl alerte$(if ($nbAl -gt 1) { 's' })" }
    if ($nbOk) { $titre += "$nbOk rétabli$(if ($nbOk -gt 1) { 's' })" }
    $lignes.Add([ordered]@{ type = 'TextBlock'; text = "$(if ($Essai) { '[essai] ' })Phare — $($titre -join ', ')"; weight = 'Bolder'; size = 'Medium'; wrap = $true })
    if ($Organisation) { $lignes.Add([ordered]@{ type = 'TextBlock'; text = $Organisation; isSubtle = $true; spacing = 'None'; wrap = $true }) }
    if ($Essai) { $lignes.Add([ordered]@{ type = 'TextBlock'; text = 'Mode Essai : ce message ne part que dans ce canal de test.'; isSubtle = $true; spacing = 'None'; wrap = $true }) }
    foreach ($t in ($Transitions | Select-Object -First 25)) {
        $a = $t.alerte
        # l'état est ÉCRIT : la couleur seule ne se lit pas partout (mobile,
        # daltonisme, notification système)
        $mot = if ($t.type -eq 'cloture') { 'RÉTABLI' } elseif ($a.gravite -eq 'critique') { 'CRITIQUE' } else { 'ALERTE' }
        $coul = if ($t.type -eq 'cloture') { 'Good' } elseif ($a.gravite -eq 'critique') { 'Attention' } else { 'Warning' }
        $lignes.Add([ordered]@{ type = 'TextBlock'; text = "**$mot** · $($a.cibleNom)"; color = $coul; wrap = $true; spacing = 'Medium' })
        if ($a.raison) { $lignes.Add([ordered]@{ type = 'TextBlock'; text = [string]$a.raison; wrap = $true; spacing = 'None' }) }
    }
    if (@($Transitions).Count -gt 25) { $lignes.Add([ordered]@{ type = 'TextBlock'; text = "… et $(@($Transitions).Count - 25) autre(s)"; isSubtle = $true }) }
    $carte = [ordered]@{
        '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'
        type = 'AdaptiveCard'; version = '1.4'; body = @($lignes)
    }
    if ($Adresse) { $carte.actions = @([ordered]@{ type = 'Action.OpenUrl'; title = 'Ouvrir Phare'; url = $Adresse }) }
    $msg = [ordered]@{ type = 'message'; attachments = @([ordered]@{ contentType = 'application/vnd.microsoft.card.adaptive'; contentUrl = $null; content = $carte }) }
    return ($msg | ConvertTo-Json -Depth 12 -Compress)
}

# (lot 149) La carte de « Publier un essai dans Teams » (Alertes > Réglages > Notifications).
function Format-CarteEssaiTeams {
    # (lot 157) -CanalDeTest : vers le canal Teams de test, avec les alertes en cours que les choix retiennent (-Transitions)
    param([string]$Organisation, [string]$Adresse, [string]$Par, [switch]$CanalDeTest, [object[]]$Transitions = @())
    $lignes = [System.Collections.Generic.List[object]]::new()
    $lignes.Add([ordered]@{ type = 'TextBlock'; text = $(if ($CanalDeTest) { '[essai] Phare — canal Teams de test' } else { 'Phare — essai du canal Teams' }); weight = 'Bolder'; size = 'Medium'; wrap = $true })
    if ($Organisation) { $lignes.Add([ordered]@{ type = 'TextBlock'; text = $Organisation; isSubtle = $true; spacing = 'None'; wrap = $true }) }
    if ($CanalDeTest) {
        $nT = @($Transitions).Count
        $lignes.Add([ordered]@{ type = 'TextBlock'; wrap = $true; spacing = 'Medium'
                text = $(if ($nT) { "Ce canal de test reçoit bien les messages de Phare. Voici les $nT alerte(s) en cours que vos choix retiennent — ce que vous auriez reçu." } else { 'Ce canal de test reçoit bien les messages de Phare. Aucune alerte en cours ne correspond à vos choix en ce moment.' }) })
        foreach ($t in (@($Transitions) | Select-Object -First 25)) {
            $a = $t.alerte
            $mot = if ($a.gravite -eq 'critique') { 'CRITIQUE' } else { 'ALERTE' }
            $lignes.Add([ordered]@{ type = 'TextBlock'; text = "**$mot** · $($a.cibleNom)"; color = $(if ($a.gravite -eq 'critique') { 'Attention' } else { 'Warning' }); wrap = $true; spacing = 'Medium' })
            if ($a.raison) { $lignes.Add([ordered]@{ type = 'TextBlock'; text = [string]$a.raison; wrap = $true; spacing = 'None' }) }
        }
        if ($nT -gt 25) { $lignes.Add([ordered]@{ type = 'TextBlock'; text = "… et $($nT - 25) autre(s)"; isSubtle = $true }) }
    }
    else { $lignes.Add([ordered]@{ type = 'TextBlock'; text = "Ce canal reçoit bien les messages de Phare. Les alertes qui y partiront se choisissent dans Alertes > Réglages > Notifications (mode « Actif »)."; wrap = $true; spacing = 'Medium' }) }
    if ($Par) { $lignes.Add([ordered]@{ type = 'TextBlock'; text = "Essai demandé par $Par, le $((Get-Date).ToString('dd/MM/yyyy à HH:mm'))."; isSubtle = $true; wrap = $true }) }
    $carte = [ordered]@{ '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'; type = 'AdaptiveCard'; version = '1.4'; body = @($lignes) }
    if ($Adresse) { $carte.actions = @([ordered]@{ type = 'Action.OpenUrl'; title = 'Ouvrir Phare'; url = $Adresse }) }
    $msg = [ordered]@{ type = 'message'; attachments = @([ordered]@{ contentType = 'application/vnd.microsoft.card.adaptive'; contentUrl = $null; content = $carte }) }
    return ($msg | ConvertTo-Json -Depth 12 -Compress)
}

# Ouvrier : POST du JSON vers le webhook. Rend '' si tout va bien, sinon l'erreur.
$script:TravailTeams = {
    param($Url, $Json)
    $h = [System.Net.Http.HttpClient]::new()
    try {
        $h.Timeout = [TimeSpan]::FromSeconds(20)
        $c = [System.Net.Http.StringContent]::new($Json, [Text.Encoding]::UTF8, 'application/json')
        $r = $h.PostAsync($Url, $c).GetAwaiter().GetResult()
        if ([int]$r.StatusCode -ge 200 -and [int]$r.StatusCode -lt 300) { return '' }
        $corps = ''
        try { $corps = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() } catch {}
        return "HTTP $([int]$r.StatusCode) $($corps.Substring(0, [math]::Min(200, $corps.Length)))"
    }
    catch { return $_.Exception.GetBaseException().Message }
    finally { $h.Dispose() }
}

# Ouvrier GLPI. -Action 'creer' (Donnees : titre, contenu, urgence) ou
# 'suivi' (Donnees : ticket, contenu). Rend @{ ok; id; erreur }.
$script:TravailGlpi = {
    param($P, $Action, $Donnees)
    $res = [ordered]@{ ok = $false; id = $null; erreur = $null; action = $Action; cle = $Donnees.cle }
    $base = ([string]$P.url).TrimEnd('/')
    if ($base -notmatch '(?i)apirest\.php$') { $base += '/apirest.php' }
    $gest = [System.Net.Http.HttpClientHandler]::new()
    # certificat signé par l'autorité interne (glpi.ca) : vérifié avec elle (Glpi.ps1)
    if ($P.caChemin -and ('PhareTls' -as [type])) { $gest.ServerCertificateCustomValidationCallback = [PhareTls]::Validateur([System.Security.Cryptography.X509Certificates.X509Certificate2]::new([string]$P.caChemin)) }
    elseif ($P.verifierCertificat -eq $false) { $gest.ServerCertificateCustomValidationCallback = { param($a, $b, $c, $d) $true } }
    $h = [System.Net.Http.HttpClient]::new($gest)
    $h.Timeout = [TimeSpan]::FromSeconds(20)
    $jeton = $null
    $envoyer = {
        param($methode, $chemin, $corps)
        $rq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($methode), "$base/$chemin")
        if ($P.appToken) { [void]$rq.Headers.TryAddWithoutValidation('App-Token', [string]$P.appToken) }
        if ($jeton) { [void]$rq.Headers.TryAddWithoutValidation('Session-Token', $jeton) }
        else { [void]$rq.Headers.TryAddWithoutValidation('Authorization', "user_token $($P.userToken)") }
        if ($null -ne $corps) { $rq.Content = [System.Net.Http.StringContent]::new(($corps | ConvertTo-Json -Depth 6 -Compress), [Text.Encoding]::UTF8, 'application/json') }
        $r = $h.SendAsync($rq).GetAwaiter().GetResult()
        $txt = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if ([int]$r.StatusCode -ge 300) { throw "GLPI $chemin : HTTP $([int]$r.StatusCode) $($txt.Substring(0, [math]::Min(200, $txt.Length)))" }
        if ($txt) { return ($txt | ConvertFrom-Json) }
        return $null
    }
    try {
        $s = & $envoyer 'GET' 'initSession' $null
        $jeton = [string]$s.session_token
        if (-not $jeton) { throw 'GLPI : pas de jeton de session (jetons d''application ou d''utilisateur refusés)' }
        if ($Action -eq 'creer') {
            $champs = [ordered]@{ name = [string]$Donnees.titre; content = [string]$Donnees.contenu; type = 1; urgency = [int]$Donnees.urgence }
            if ($P.entite) { $champs.entities_id = [int]$P.entite }
            if ($P.categorie) { $champs.itilcategories_id = [int]$P.categorie }
            $r = & $envoyer 'POST' 'Ticket' @{ input = $champs }
            $res.id = [int]$r.id
        }
        elseif ($Action -eq 'suivi') {
            $null = & $envoyer 'POST' "Ticket/$([int]$Donnees.ticket)/ITILFollowup" @{ input = [ordered]@{ itemtype = 'Ticket'; items_id = [int]$Donnees.ticket; content = [string]$Donnees.contenu } }
            $res.id = [int]$Donnees.ticket
        }
        $res.ok = $true
    }
    catch { $res.erreur = $_.Exception.GetBaseException().Message }
    finally {
        if ($jeton) { try { $null = & $envoyer 'GET' 'killSession' $null } catch {} }
        $h.Dispose()
    }
    return $res
}

# ---------------------------------------------------------------------------
# (lot 148) LES NOTIFICATIONS AU CHOIX — « que je puisse choisir moi-même les
# alertes que je veux envoyer, et en ajouter d'autres par la suite et en retirer
# aussi », « et qu'on puisse tester les alertes avant de vraiment les activer,
# avec juste une adresse mail de test ».
# donnees/notifications.json, réglé depuis Alertes > Réglages :
#   mode          coupe (rien ne part) | essai (le courriel, à l'adresse d'essai
#                 seulement) | actif (Teams et les destinataires du relais)
#   adresseEssai  l'adresse de l'essai
#   regles        { cle; sortes[] (préfixes du type d'alerte, « * » = tout) ;
#                 sauf[] ; gravite critique|toutes ; famille ; types[] (types
#                 de machines, vide = toutes) }
#   modifie       { par; le }
# Le CANAL (relais SMTP, webhook Teams) reste dans config.json
# (~/phare-notifications.sh) : ce sont des secrets. GLPI n'est pas concerné.
# Sans fichier, rien ne change : les drapeaux courriel.actif / teams.actif.
# ---------------------------------------------------------------------------
$script:NOTIF_MODES = @('coupe', 'essai', 'actif')
$script:NOTIF_MAX_REGLES = 40
$script:NOTIF_MAX_LISTE = 10   # (lot 158) adresses de test, webhooks : 10 au plus chacun

# (lot 158, « faudrait pouvoir mettre plusieurs adresses mail et webhook ») Les champs restent des TEXTES — ce qui est déjà
# enregistré reste valable — mais en portent plusieurs : les adresses séparées par des virgules, points-virgules ou
# espaces ; les webhooks par des espaces ou des retours à la ligne (une adresse https:// n'en contient jamais).
function Get-ListeAdresses {
    param([string]$Texte)
    $l = [System.Collections.Generic.List[string]]::new()
    foreach ($x in @($Texte -split '[,;\s]+')) { $x = $x.Trim(); if ($x -and -not $l.Contains($x)) { $l.Add($x) } }
    return $l.ToArray()   # (déroulée : les appelants la reprennent dans @( ))
}
function Get-ListeWebhooks {
    param([string]$Texte)
    $l = [System.Collections.Generic.List[string]]::new()
    foreach ($x in @($Texte -split '\s+')) { $x = $x.Trim(); if ($x -and -not $l.Contains($x)) { $l.Add($x) } }
    return $l.ToArray()   # (déroulée : les appelants la reprennent dans @( ))
}
# (lot 160) les noms des webhooks : { adresse -> nom }, relus d'un JSON (objet) ou d'un dictionnaire
function ConvertTo-NomsWebhooks {
    param($Noms)
    Set-StrictMode -Off
    $d = [ordered]@{}
    if ($null -eq $Noms) { return $d }
    # (une liste explicite : avec une seule paire, @( ) aplatirait le couple en deux chaînes)
    $paires = [System.Collections.Generic.List[object]]::new()
    if ($Noms -is [System.Collections.IDictionary]) { foreach ($e in $Noms.GetEnumerator()) { $paires.Add(@([string]$e.Key, [string]$e.Value)) } }
    else { foreach ($p in $Noms.PSObject.Properties) { $paires.Add(@([string]$p.Name, [string]$p.Value)) } }
    foreach ($p in $paires) { $n = ([string]$p[1]).Trim(); if ($p[0] -match '^https://' -and $n -and $n.Length -le 60 -and $n -notmatch '[\x00-\x1f<>]') { $d[$p[0]] = $n } }
    return $d
}
# (lot 160) la liste telle que la page la montre : [{ nom; url }] (le nom par défaut : « Canal n°k »)
function Get-ListeWebhooksNommes {
    param([string]$Texte, $Noms)
    Set-StrictMode -Off
    $k = 0
    return @(foreach ($u in @(Get-ListeWebhooks $Texte)) { $k++; [ordered]@{ nom = $(if ($Noms -and $Noms.Contains($u)) { [string]$Noms[$u] } else { "Canal n°$k" }); url = $u } })
}
# (lot 160) comment nommer un webhook dans le journal et les erreurs : « « Astreinte » », sinon « n°2 » (rien s'il est seul)
function Get-NomWebhook {
    param($Noms, [string]$Url, [int]$Rang, [int]$Total)
    Set-StrictMode -Off
    if ($Noms -and ($Noms -is [System.Collections.IDictionary]) -and $Noms.Contains($Url)) { return "« $($Noms[$Url]) »" }
    if ($Total -gt 1) { return "n°$Rang" }
    return ''
}
# Une liste de webhooks envoyée par la page, contrôlée : rend @{ texte; erreurs } (texte = un webhook par ligne)
function Test-ListeWebhooks {
    param([string]$Texte, [string]$Quoi)
    $erreurs = [System.Collections.Generic.List[string]]::new()
    $l = @(Get-ListeWebhooks $Texte)
    $k = 0
    foreach ($w in $l) {
        $k++
        if ($w.Length -gt 2048 -or $w -notmatch '^https://[^\s"<>]{8,}$') { $erreurs.Add("$Quoi$(if ($l.Count -gt 1) { " n°$k" }) : une adresse https:// complète") }
    }
    if ($l.Count -gt $script:NOTIF_MAX_LISTE) { $erreurs.Add("$Quoi : $($script:NOTIF_MAX_LISTE) au plus") }
    return @{ texte = (@($l) -join "`n"); erreurs = @($erreurs); n = $l.Count }
}

function Get-ReglesNotifPropres {
    param($Obj)
    Set-StrictMode -Off
    $lire = { param($o, [string]$k) if ($null -eq $o) { return $null }; if ($o -is [System.Collections.IDictionary]) { return $o[$k] }; $p = $o.PSObject.Properties[$k]; if ($p) { return $p.Value }; return $null }
    $mode = [string](& $lire $Obj 'mode'); if ($script:NOTIF_MODES -cnotcontains $mode) { $mode = 'coupe' }
    # (lot 158) plusieurs adresses de test, séparées par des virgules ; les invalides sont écartées (la page les signale avant)
    $adrs = @(Get-ListeAdresses ([string](& $lire $Obj 'adresseEssai')) | Where-Object { $_.Length -le 160 -and $_ -match '^[^@\s<>"(),;:]{1,64}@[A-Za-z0-9.-]{1,120}\.[A-Za-z]{2,24}$' } | Select-Object -First $script:NOTIF_MAX_LISTE)
    $adr = @($adrs) -join ', '
    $regles = [System.Collections.Generic.List[object]]::new()
    $vues = @{}
    foreach ($r in @(& $lire $Obj 'regles')) {
        if ($null -eq $r -or $regles.Count -ge $script:NOTIF_MAX_REGLES) { continue }
        $cle = [string](& $lire $r 'cle'); if ($cle -cnotmatch '^[A-Za-z]{1,24}$') { continue }
        $sortes = @(@(& $lire $r 'sortes') | Where-Object { $_ -is [string] -and $_ -cmatch '^(\*|[A-Za-z][A-Za-z-]{0,30})$' } | Select-Object -Unique -First 8)
        if (-not $sortes.Count) { continue }
        $sauf = @(@(& $lire $r 'sauf') | Where-Object { $_ -is [string] -and $_ -cmatch '^[A-Za-z][A-Za-z-]{0,30}$' } | Select-Object -Unique -First 8)
        $grav = [string](& $lire $r 'gravite'); if ($grav -cnotin @('critique', 'toutes')) { $grav = 'critique' }
        $fam = [string](& $lire $r 'famille'); if ($fam -cnotmatch '^[a-z]{0,16}$') { $fam = '' }
        $types = @(@(& $lire $r 'types') | Where-Object { $_ -is [string] -and $_.Length -le 40 -and $_ -notmatch '[\x00-\x1f"\\<>]' } | Select-Object -Unique -First 20)
        if (-not $fam) { $types = @() }
        $id = "$cle|$grav|$fam"; if ($vues.ContainsKey($id)) { continue }; $vues[$id] = $true
        $regles.Add([ordered]@{ cle = $cle; sortes = [string[]]$sortes; sauf = [string[]]$sauf; gravite = $grav; famille = $fam; types = [string[]]$types })
    }
    $mod = & $lire $Obj 'modifie'
    # relu d'un fichier, ConvertFrom-Json a fait de l'heure un DateTime : [string] la rendrait en « 11/27/2026 10:21:19 »
    $leM = & $lire $mod 'le'; $leS = if ($leM -is [datetime]) { $leM.ToString('o') } else { [string]$leM }
    return [ordered]@{
        mode = $mode; adresseEssai = $adr; regles = $regles.ToArray()
        modifie = [ordered]@{ par = ([string](& $lire $mod 'par')).Trim(); le = $leS }
    }
}

# La règle qui laisse passer une alerte : son type commence par l'une des sortes
# (et par aucune des exceptions), sa gravité convient, sa machine est de la
# famille demandée. -Gravite : celle qui compte (à la clôture, celle d'avant).
function Test-RegleNotif {
    param($Regles, [string]$Type, [string]$TypeMachine, [string]$Gravite)
    foreach ($r in @($Regles)) {
        if ($null -eq $r) { continue }
        $ok = $false
        foreach ($s in @($r.sortes)) { if ($s -ceq '*' -or $Type.StartsWith([string]$s, [StringComparison]::Ordinal)) { $ok = $true; break } }
        if (-not $ok) { continue }
        foreach ($s in @($r.sauf)) { if ($s -and $Type.StartsWith([string]$s, [StringComparison]::Ordinal)) { $ok = $false; break } }
        if (-not $ok) { continue }
        if ([string]$r.gravite -ceq 'critique' -and $Gravite -cne 'critique') { continue }
        if (@($r.types).Count -and @($r.types) -cnotcontains $TypeMachine) { continue }
        return $true
    }
    return $false
}

function Read-ReglesNotif {
    param([string]$Chemin)
    if (-not [IO.File]::Exists($Chemin)) { return $null }
    try { return (Get-ReglesNotifPropres ([IO.File]::ReadAllText($Chemin) | ConvertFrom-Json)) } catch { return $null }
}

function Save-ReglesNotif {
    param($Regles, [string]$Chemin)
    try { [IO.File]::WriteAllText("$Chemin.tmp", ($Regles | ConvertTo-Json -Depth 6)); [IO.File]::Move("$Chemin.tmp", $Chemin, $true); return $true } catch { return $false }
}
# ---------------------------------------------------------------------------
# (lot 149) LE CANAL, RÉGLÉ DEPUIS LA PAGE — « le script me demande des destinataires, mais je n'en veux pas pour
# l'instant, je veux juste configurer les mails et tester depuis l'interface web ; si on pouvait gérer tout ça depuis
# l'interface web, ce serait encore mieux ». Remplace ~/phare-notifications.sh.
# donnees/canal.json (lisible par root seul) :
#   courriel  { serveur; port; tls; utilisateur; motDePasse; de; destinataires[] (facultatifs); adresseInterface }
#   teams     { webhook }
#   resume    { actif; heure « HH:MM »; jours [1..7]; canaux [courriel|teams] } — le résumé du matin
#   modifie   { par; le }
# Il passe AVANT les sections courriel / teams / resumeMatin de config.json (monté en lecture seule). Sans fichier,
# le canal effectif est celui de config.json (Read-Canal). Les SECRETS (mot de passe SMTP, webhook) s'écrivent depuis
# la page mais n'en repartent JAMAIS (Get-CanalPublic dit seulement s'ils sont réglés) ; un envoi sans eux, ou vide,
# GARDE l'ancien ; les effacer est un drapeau explicite. Ils ne vont jamais au journal.
# ---------------------------------------------------------------------------
$script:CANAL_MAX_DESTINATAIRES = 20
$script:MOTIF_ADRESSE_COURRIEL = '^[^@\s<>"(),;:]{1,64}@[A-Za-z0-9.-]{1,120}\.[A-Za-z]{2,24}$'

# Le canal tel que config.json le décrit (avant toute page).
function ConvertTo-CanalDepuisConfig {
    param($Config)
    Set-StrictMode -Off
    $sec = { param($n) if ($Config -and ($Config.PSObject.Properties.Name -contains $n) -and $Config.$n) { $Config.$n } else { $null } }
    $m = & $sec 'courriel'; $t = & $sec 'teams'; $r = & $sec 'resumeMatin'
    return [ordered]@{
        courriel = [ordered]@{
            serveur = [string]$m.serveur; port = $(if ($m.port) { [int]$m.port } else { 25 }); tls = [bool]$m.tls
            utilisateur = [string]$m.utilisateur; motDePasse = [string]$m.motDePasse; de = [string]$m.de
            destinataires = @(@($m.destinataires) | Where-Object { $_ } | ForEach-Object { [string]$_ })
            adresseInterface = $(if ($m.adresseInterface) { [string]$m.adresseInterface } elseif ($t.adresseInterface) { [string]$t.adresseInterface } else { '' })
        }
        teams = [ordered]@{ webhook = [string]$t.webhook; webhookEssai = ''; noms = [ordered]@{} }
        resume = [ordered]@{
            actif = [bool]$r.actif; heure = $(if ($r.heure) { [string]$r.heure } else { '07:45' })
            jours = $(if ($r.jours) { @(@($r.jours) | ForEach-Object { [int]$_ }) } else { @(1, 2, 3, 4, 5) })
            canaux = $(if ($r.canaux) { @(@($r.canaux) | ForEach-Object { [string]$_ }) } else { @('courriel', 'teams') })
        }
        modifie = [ordered]@{ par = ''; le = '' }
    }
}

# Contrôle d'un envoi de la page, champ par champ, à partir du canal en place (-Ancien). Rend @{ canal; erreurs; changes }.
# Une section absente de l'envoi est gardée telle quelle ; une section envoyée remplace ses champs (sauf les secrets).
function Get-CanalPropre {
    param($Obj, $Ancien)
    Set-StrictMode -Off
    $lire = { param($o, [string]$k) if ($null -eq $o) { return $null }; if ($o -is [System.Collections.IDictionary]) { return $o[$k] }; $p = $o.PSObject.Properties[$k]; if ($p) { return $p.Value }; return $null }
    $a = if ($Ancien) { $Ancien } else { ConvertTo-CanalDepuisConfig $null }
    $erreurs = [System.Collections.Generic.List[string]]::new(); $changes = [System.Collections.Generic.List[string]]::new()
    $ac = & $lire $a 'courriel'; $at = & $lire $a 'teams'; $ar = & $lire $a 'resume'
    $courriel = [ordered]@{ serveur = [string](& $lire $ac 'serveur'); port = $(if (& $lire $ac 'port') { [int](& $lire $ac 'port') } else { 25 }); tls = [bool](& $lire $ac 'tls')
        utilisateur = [string](& $lire $ac 'utilisateur'); motDePasse = [string](& $lire $ac 'motDePasse'); de = [string](& $lire $ac 'de')
        destinataires = @(@(& $lire $ac 'destinataires') | Where-Object { $_ } | ForEach-Object { [string]$_ }); adresseInterface = [string](& $lire $ac 'adresseInterface') }
    $teams = [ordered]@{ webhook = [string](& $lire $at 'webhook'); webhookEssai = [string](& $lire $at 'webhookEssai')   # (lot 157) le canal de test
        noms = (ConvertTo-NomsWebhooks (& $lire $at 'noms')) }   # (lot 160) le nom donné à chaque webhook
    $resume = [ordered]@{ actif = [bool](& $lire $ar 'actif'); heure = $(if (& $lire $ar 'heure') { [string](& $lire $ar 'heure') } else { '07:45' })
        jours = $(if (& $lire $ar 'jours') { @(@(& $lire $ar 'jours') | ForEach-Object { [int]$_ }) } else { @(1, 2, 3, 4, 5) })
        canaux = $(if (& $lire $ar 'canaux') { @(@(& $lire $ar 'canaux') | ForEach-Object { [string]$_ }) } else { @('courriel', 'teams') }) }
    $c = & $lire $Obj 'courriel'
    if ($null -ne $c) {
        $srv = ([string](& $lire $c 'serveur')).Trim()
        if ($srv -and ($srv.Length -gt 253 -or $srv -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$')) { $erreurs.Add('relais SMTP : nom ou adresse illisible') } else { $courriel.serveur = $srv }
        $pt = [string](& $lire $c 'port'); $p = 0
        if (-not $pt) { $courriel.port = 25 }
        elseif (-not [int]::TryParse($pt, [ref]$p) -or $p -lt 1 -or $p -gt 65535) { $erreurs.Add('port : un nombre de 1 à 65535') }
        elseif ($p -eq 465) { $erreurs.Add("port 465 : il chiffre d'emblée, ce que Phare ne sait pas faire — prendre 587 ou 25, avec STARTTLS") }
        else { $courriel.port = $p }
        $courriel.tls = [bool](& $lire $c 'tls')
        $u = ([string](& $lire $c 'utilisateur')).Trim()
        if ($u.Length -gt 256 -or $u -match '[\x00-\x1f]') { $erreurs.Add('identifiant illisible') } else { $courriel.utilisateur = $u }
        $mdp = & $lire $c 'motDePasse'
        if ($mdp -is [string] -and $mdp.Length) {
            if ($mdp.Length -gt 256 -or $mdp -match '[\x00-\x1f]') { $erreurs.Add('mot de passe illisible') } else { $courriel.motDePasse = $mdp; $changes.Add('mot de passe SMTP changé') }
        }
        if ([bool](& $lire $c 'effacerMotDePasse') -and $courriel.motDePasse) { $courriel.motDePasse = ''; $changes.Add('mot de passe SMTP effacé') }
        if (-not $courriel.utilisateur) { $courriel.motDePasse = '' }   # pas de compte : aucun mot de passe gardé
        $de = ([string](& $lire $c 'de')).Trim()
        if ($de -and $de -notmatch $script:MOTIF_ADRESSE_COURRIEL) { $erreurs.Add("expéditeur : adresse invalide") } else { $courriel.de = $de }
        # destinataires : une liste, ou un texte séparé par des virgules / points-virgules / espaces ; FACULTATIFS
        $brut = & $lire $c 'destinataires'
        $liste = if ($brut -is [string]) { @($brut -split '[,;\s]+') } else { @($brut) }
        $dests = [System.Collections.Generic.List[string]]::new()
        foreach ($d in $liste) {
            $x = ([string]$d).Trim(); if (-not $x) { continue }
            if ($x -notmatch $script:MOTIF_ADRESSE_COURRIEL) { $erreurs.Add("destinataire invalide : « $($x.Substring(0, [math]::Min(60, $x.Length))) »"); continue }
            if (-not ($dests -contains $x)) { $dests.Add($x) }
        }
        if ($dests.Count -gt $script:CANAL_MAX_DESTINATAIRES) { $erreurs.Add("au plus $($script:CANAL_MAX_DESTINATAIRES) destinataires") }
        $courriel.destinataires = @($dests | Select-Object -First $script:CANAL_MAX_DESTINATAIRES)
        $ai = ([string](& $lire $c 'adresseInterface')).Trim()
        if ($ai -and $ai -match '^https?://[^\s"<>]{1,200}$') { $courriel.adresseInterface = $ai }
        if ($courriel.serveur -and -not $courriel.de -and -not $de) { $erreurs.Add("expéditeur : obligatoire dès qu'un relais est donné") }
    }
    $t = & $lire $Obj 'teams'
    if ($null -ne $t) {
        # (lot 158) chacun peut porter PLUSIEURS webhooks (un par ligne, 10 au plus) : le vrai canal, et celui de test
        # (lot 157 : mode Essai, « Publier un essai maintenant »)
        foreach ($cleW in 'webhook', 'webhookEssai') {
            $quoiW = if ($cleW -eq 'webhook') { 'webhook Teams' } else { 'webhook Teams de test' }
            $w = & $lire $t $cleW
            if ($w -is [string] -and $w.Trim()) {
                $vw = Test-ListeWebhooks -Texte $w -Quoi $quoiW
                if (@($vw.erreurs).Count) { foreach ($e in $vw.erreurs) { $erreurs.Add($e) } }
                elseif ($vw.texte -cne [string]$teams[$cleW]) { $teams[$cleW] = $vw.texte; $changes.Add("$quoiW changé$(if ($vw.n -gt 1) { " ($($vw.n) adresses)" })") }
            }
            $cleE = if ($cleW -eq 'webhook') { 'effacerWebhook' } else { 'effacerWebhookEssai' }
            if ([bool](& $lire $t $cleE) -and $teams[$cleW]) { $teams[$cleW] = ''; $changes.Add("$quoiW retiré") }
        }
        # (lot 160, « je trouve nul la façon de mettre plusieurs webhooks ») une ligne à la fois, avec un NOM :
        # ajouterWebhook { nom; url; essai } et retirerWebhook { url; essai }
        $aj = & $lire $t 'ajouterWebhook'
        if ($aj) {
            $cleW = if ([bool](& $lire $aj 'essai')) { 'webhookEssai' } else { 'webhook' }
            $quoiW = if ($cleW -eq 'webhook') { 'webhook Teams' } else { 'webhook Teams de test' }
            $u = ([string](& $lire $aj 'url')).Trim(); $nom = ([string](& $lire $aj 'nom')).Trim()
            $l = [System.Collections.Generic.List[string]]::new(); foreach ($x in @(Get-ListeWebhooks ([string]$teams[$cleW]))) { $l.Add($x) }
            if ($u.Length -gt 2048 -or $u -notmatch '^https://[^\s"<>]{8,}$') { $erreurs.Add("$quoiW : une adresse https:// complète") }
            elseif ($nom.Length -gt 60 -or $nom -match '[\x00-\x1f<>]') { $erreurs.Add("$quoiW : nom illisible (60 caractères au plus)") }
            elseif ($l.Contains($u)) { $erreurs.Add("$quoiW : déjà dans la liste$(if ($teams.noms.Contains($u)) { " (« $($teams.noms[$u]) »)" })") }
            elseif ($l.Count -ge $script:NOTIF_MAX_LISTE) { $erreurs.Add("$quoiW : $($script:NOTIF_MAX_LISTE) au plus") }
            else {
                if (-not $nom) { $nom = "Canal n°$($l.Count + 1)" }
                $l.Add($u); $teams[$cleW] = $l -join "`n"; $teams.noms[$u] = $nom
                $changes.Add("$quoiW ajouté « $nom »")
            }
        }
        $rt = & $lire $t 'retirerWebhook'
        if ($rt) {
            $cleW = if ([bool](& $lire $rt 'essai')) { 'webhookEssai' } else { 'webhook' }
            $quoiW = if ($cleW -eq 'webhook') { 'webhook Teams' } else { 'webhook Teams de test' }
            $u = ([string](& $lire $rt 'url')).Trim()
            $l = @(Get-ListeWebhooks ([string]$teams[$cleW]))
            if (-not ($l -ccontains $u)) { $erreurs.Add("$quoiW : introuvable (la liste a peut-être changé : rechargez)") }
            else { $teams[$cleW] = @($l | Where-Object { $_ -cne $u }) -join "`n"; $changes.Add("$quoiW retiré « $(if ($teams.noms.Contains($u)) { $teams.noms[$u] } else { 'sans nom' }) »") }
        }
        # les noms des webhooks qui ne sont plus dans aucune des deux listes s'en vont avec eux
        $tous = @(Get-ListeWebhooks ([string]$teams.webhook)) + @(Get-ListeWebhooks ([string]$teams.webhookEssai))
        foreach ($k in @($teams.noms.Keys)) { if (-not ($tous -ccontains $k)) { $teams.noms.Remove($k) } }
    }
    $r = & $lire $Obj 'resume'
    if ($null -ne $r) {
        $resume.actif = [bool](& $lire $r 'actif')
        $h = ([string](& $lire $r 'heure')).Trim()
        if ($h) { if ($h -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { $erreurs.Add('heure du résumé : HH:MM') } else { $resume.heure = $h } }
        $js = @(@(& $lire $r 'jours') | ForEach-Object { $n = 0; if ([int]::TryParse([string]$_, [ref]$n) -and $n -ge 1 -and $n -le 7) { $n } } | Sort-Object -Unique)
        if ($js.Count) { $resume.jours = $js } elseif ($resume.actif) { $erreurs.Add('résumé : au moins un jour') }
        $resume.canaux = @(@(& $lire $r 'canaux') | Where-Object { [string]$_ -in @('courriel', 'teams') } | ForEach-Object { [string]$_ } | Select-Object -Unique)
    }
    return @{ erreurs = @($erreurs); changes = @($changes)
        canal = [ordered]@{ courriel = $courriel; teams = $teams; resume = $resume; modifie = [ordered]@{ par = [string](& $lire (& $lire $a 'modifie') 'par'); le = [string](& $lire (& $lire $a 'modifie') 'le') } } }
}

# Ce que la page peut voir : tout, sauf les secrets (seulement s'ils sont réglés).
function Get-CanalPublic {
    param($Canal)
    Set-StrictMode -Off
    if (-not $Canal) { return $null }
    $c = $Canal.courriel; $t = $Canal.teams; $r = $Canal.resume
    return [ordered]@{
        courriel = [ordered]@{ serveur = [string]$c.serveur; port = $(if ($c.port) { [int]$c.port } else { 25 }); tls = [bool]$c.tls; utilisateur = [string]$c.utilisateur
            motDePasseRegle = [bool]([string]$c.motDePasse); de = [string]$c.de; destinataires = @(@($c.destinataires) | ForEach-Object { [string]$_ }); adresseInterface = [string]$c.adresseInterface }
        # (lot 158, sa demande : « je ne vois pas l'intérêt de masquer l'adresse HTTPS ») les adresses des webhooks sont
        # rendues à la page — /api/canal exige une session ; l'état et le journal ne les portent toujours pas
        teams = [ordered]@{ webhookRegle = [bool]([string]$t.webhook); webhookEssaiRegle = [bool]([string]$t.webhookEssai)
            webhook = [string]$t.webhook; webhookEssai = [string]$t.webhookEssai
            # (lot 160) les deux listes, nommées, pour les lignes de la page
            liste = @(Get-ListeWebhooksNommes ([string]$t.webhook) (ConvertTo-NomsWebhooks $t.noms))
            listeEssai = @(Get-ListeWebhooksNommes ([string]$t.webhookEssai) (ConvertTo-NomsWebhooks $t.noms)) }
        resume = [ordered]@{ actif = [bool]$r.actif; heure = [string]$r.heure; jours = @(@($r.jours) | ForEach-Object { [int]$_ }); canaux = @(@($r.canaux) | ForEach-Object { [string]$_ }) }
        modifie = [ordered]@{ par = [string]$Canal.modifie.par; le = [string]$Canal.modifie.le }
    }
}

# Le canal en place : donnees/canal.json, sinon config.json. (DateKind String : les heures restent du texte.)
function Read-Canal {
    param([string]$Chemin, $Config)
    Set-StrictMode -Off
    if ($Chemin -and [IO.File]::Exists($Chemin)) {
        try {
            $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String
            $r = Get-CanalPropre -Obj $j -Ancien (ConvertTo-CanalDepuisConfig $null)
            # (relu tel quel : ses secrets sont posés directement, sans passer par « changé »)
            $r.canal.courriel.motDePasse = [string]$j.courriel.motDePasse; if (-not $r.canal.courriel.utilisateur) { $r.canal.courriel.motDePasse = '' }
            $r.canal.teams.webhook = [string]$j.teams.webhook
            $r.canal.teams.webhookEssai = [string]$j.teams.webhookEssai   # (lot 157)
            $r.canal.teams.noms = ConvertTo-NomsWebhooks $j.teams.noms    # (lot 160)
            $r.canal.modifie = [ordered]@{ par = [string]$j.modifie.par; le = [string]$j.modifie.le }
            return $r.canal
        } catch {}
    }
    return (ConvertTo-CanalDepuisConfig $Config)
}

# Écrit canal.json lisible par son seul propriétaire (root dans le conteneur) : il porte des secrets.
function Save-Canal {
    param($Canal, [string]$Chemin)
    $tmp = "$Chemin.tmp"
    try {
        $octets = [Text.UTF8Encoding]::new($false).GetBytes(($Canal | ConvertTo-Json -Depth 6))
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
        if ($IsLinux -or $IsMacOS) {
            $o = [IO.FileStreamOptions]::new(); $o.Mode = [IO.FileMode]::CreateNew; $o.Access = [IO.FileAccess]::Write
            $o.UnixCreateMode = [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite
            $fs = [IO.FileStream]::new($tmp, $o)
            try { $fs.Write($octets, 0, $octets.Length) } finally { $fs.Dispose() }
        }
        else { [IO.File]::WriteAllBytes($tmp, $octets) }
        [IO.File]::Move($tmp, $Chemin, $true)
        return $true
    }
    catch { try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } } catch {}; return $false }
}

# Les sections telles que le collecteur les emploie ($sMail, $sTeams, $sResume), du canal ; ce que la page ne règle pas
# (actif des anciens drapeaux, fenêtres de regroupement) reste celui de config.json.
function Get-SectionsCanal {
    param($Canal, $Config)
    Set-StrictMode -Off
    $sec = { param($n) if ($Config -and ($Config.PSObject.Properties.Name -contains $n) -and $Config.$n) { $Config.$n } else { $null } }
    $m0 = & $sec 'courriel'; $t0 = & $sec 'teams'
    $c = $Canal.courriel; $t = $Canal.teams; $r = $Canal.resume
    $adr = [string]$c.adresseInterface
    $mail = if ($c.serveur) {
        [pscustomobject]@{ actif = [bool]$m0.actif; serveur = [string]$c.serveur; port = [int]$c.port; tls = [bool]$c.tls; utilisateur = [string]$c.utilisateur; motDePasse = [string]$c.motDePasse
            de = [string]$c.de; destinataires = @($c.destinataires); regroupementMinutes = $m0.regroupementMinutes; adresseInterface = $adr }
    } else { $null }
    # (lot 157) une section Teams dès qu'un des deux webhooks est réglé (le vrai canal, ou celui de test seul)
    $teams = if ($t.webhook -or $t.webhookEssai) { [pscustomobject]@{ actif = [bool]$t0.actif; webhook = [string]$t.webhook; webhookEssai = [string]$t.webhookEssai; noms = (ConvertTo-NomsWebhooks $t.noms); regroupementMinutes = $t0.regroupementMinutes; adresseInterface = $adr } } else { $null }
    $resume = [pscustomobject]@{ actif = [bool]$r.actif; heure = [string]$r.heure; jours = @($r.jours); canaux = @($r.canaux) }
    return @{ mail = $mail; teams = $teams; resume = $resume }
}