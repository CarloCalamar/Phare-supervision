# Unifi.ps1 — les équipements Ubiquiti vus par leur contrôleur (UniFi OS).
#
# Le parc remplace peu à peu ses switchs HP/Aruba par des switchs UniFi, en
# DHCP : ils ne sont plus aux adresses .231-.237 de la convention, et leur SNMP
# n'est pas activé. Le contrôleur, lui, les connaît tous — switchs, bornes,
# passerelles — avec leur adresse du moment, leur modèle, leur micrologiciel,
# leur état et la table de leurs ports. Phare l'interroge en LECTURE SEULE,
# avec un compte « View Only » dédié (config.json, section `unifi`).
#
# API « classique » du contrôleur, la plus stable et la plus complète :
#   UniFi OS (console, UniFi OS Server) : POST /api/auth/login, puis
#     GET /proxy/network/api/s/<site>/stat/device
#   contrôleur autonome (ancien)        : POST /api/login, puis
#     GET /api/s/<site>/stat/device
# La session (cookie) est gardée d'un cycle à l'autre ; on ne se reconnecte que
# si le contrôleur la refuse, pour ne pas remplir son journal de connexions.
#
# Le certificat du contrôleur est auto-signé : aucune autorité ne le garantit.
# (lot 277, revue du 11/12) Il est donc ÉPINGLÉ : retenu à la première lecture
# (donnees/unifi-certificat.json), puis exigé — un autre est refusé AVANT que le
# compte et son mot de passe ne partent, sauf renouvellement à l'échéance (le
# retenu expire dans les 30 jours). Un contrôleur mis à jour qui change de
# certificat s'accepte d'un clic (Réglages › Tâches planifiées, ligne UniFi).
# Jusqu'ici, n'importe quel serveur qui répondait à son adresse recevait le compte.
#Requires -Version 7.2

$script:UnifiSession = $null   # @{ client; base; url; utilisateur; empreinte; vu }

# Le contrôle du certificat, en C# : la poignée de main TLS de HttpClient peut se faire sur un autre fil, où un bloc de
# script PowerShell n'a pas d'espace d'exécution (même raison que PhareTls, Glpi.ps1). Sans ce type — compilation
# impossible —, la lecture se fait comme avant, sans contrôle : elle ne doit pas s'arrêter pour autant.
if (-not ('PhareEpingle' -as [type])) {
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Net.Http;
using System.Net.Security;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
public sealed class PhareCertVu
{
    public string Empreinte = "";
    public DateTime Fin = DateTime.MinValue;
    public DateTime Debut = DateTime.MinValue;
    public string Sujet = "";
    public bool Refuse;
    public bool Renouvele;
}
public static class PhareEpingle
{
    // attendue : SHA-256 du certificat retenu (vide : première rencontre, acceptée et retenue par l'appelant) ;
    // finAttendue (UTC) : son échéance — un AUTRE certificat n'est accepté que si elle tombe dans les 30 jours.
    public static Func<HttpRequestMessage, X509Certificate2, X509Chain, SslPolicyErrors, bool> Validateur(string attendue, DateTime finAttendue, PhareCertVu vu)
    {
        return (m, cert, chaine, erreurs) =>
        {
            if (cert == null) { vu.Refuse = true; return false; }
            string e = Convert.ToHexString(SHA256.HashData(cert.RawData));
            lock (vu) { vu.Empreinte = e; vu.Fin = cert.NotAfter.ToUniversalTime(); vu.Debut = cert.NotBefore.ToUniversalTime(); vu.Sujet = cert.Subject; }
            if (string.IsNullOrEmpty(attendue)) return true;
            if (string.Equals(e, attendue, StringComparison.OrdinalIgnoreCase)) { vu.Refuse = false; return true; }
            if (finAttendue != DateTime.MinValue && finAttendue < DateTime.UtcNow.AddDays(30)) { vu.Renouvele = true; vu.Refuse = false; return true; }
            vu.Refuse = true; return false;
        };
    }
}
'@ -ErrorAction Stop
    }
    catch { }
}

# Les paramètres de lecture : le certificat retenu (empreinte, échéance) vient du collecteur (unifi-certificat.json)
function Get-FinRetenueUnifi {
    param($Parametres)
    $f = [datetime]::MinValue
    if ($Parametres -and $Parametres.empreinteFin) { try { $f = ([datetimeoffset]::Parse([string]$Parametres.empreinteFin, [Globalization.CultureInfo]::InvariantCulture)).UtcDateTime } catch { $f = [datetime]::MinValue } }
    return $f
}

# Ce que la dernière connexion a vu du certificat du contrôleur, pour le collecteur (il retient, renouvelle ou refuse)
$script:UnifiDernierVu = $null   # le PhareCertVu de la dernière connexion tentée (réussie ou refusée)
function Get-CertUnifiVu {
    $v = $script:UnifiDernierVu
    if (-not $v -or -not $v.Empreinte) { return $null }
    return @{ empreinte = [string]$v.Empreinte; fin = $v.Fin.ToString('o'); debut = $v.Debut.ToString('o'); sujet = [string]$v.Sujet; refuse = [bool]$v.Refuse; renouvele = [bool]$v.Renouvele }
}

# La décision du collecteur, une fois la lecture rendue. $Retenu : le certificat retenu (ou $null) ; $Vu : Get-CertUnifiVu.
# Rend @{ retenu; quoi = '' | 'premier' | 'renouvele' | 'refuse' }.
function Update-CertificatUnifi {
    param($Retenu, $Vu)
    Set-StrictMode -Off
    if (-not $Vu -or -not $Vu.empreinte) { return @{ retenu = $Retenu; quoi = '' } }
    if ($Vu.refuse) { return @{ retenu = $Retenu; quoi = 'refuse' } }
    $nouveau = [ordered]@{ empreinte = [string]$Vu.empreinte; fin = [string]$Vu.fin; debut = [string]$Vu.debut; sujet = [string]$Vu.sujet; le = (Get-Date).ToString('o') }
    if (-not $Retenu -or -not $Retenu.empreinte) { return @{ retenu = $nouveau; quoi = 'premier' } }
    if ([string]$Retenu.empreinte -ne [string]$Vu.empreinte) { return @{ retenu = $nouveau; quoi = 'renouvele' } }
    return @{ retenu = $Retenu; quoi = '' }
}

# Codes de modèle les plus courants -> nom commercial (le contrôleur ne donne que le code).
$script:MODELES_UNIFI = @{
    'US8' = 'US-8'; 'US8P60' = 'US-8-60W'; 'US8P150' = 'US-8-150W'; 'US16P150' = 'US-16-150W'; 'US24' = 'US-24'
    'US24P250' = 'US-24-250W'; 'US24P500' = 'US-24-500W'; 'US48' = 'US-48'; 'US48P500' = 'US-48-500W'; 'US48P750' = 'US-48-750W'
    'USMINI' = 'USW-Flex-Mini'; 'USF5P' = 'USW-Flex'; 'USL8LP' = 'USW-Lite-8-PoE'; 'USL8LPB' = 'USW-Lite-8-PoE'; 'USL16LP' = 'USW-Lite-16-PoE'
    'USL16P' = 'USW-16-PoE'; 'USL24' = 'USW-24'; 'USL24P' = 'USW-24-PoE'; 'USL48' = 'USW-48'; 'USL48P' = 'USW-48-PoE'
    'US24PRO' = 'USW-Pro-24-PoE'; 'US24PRO2' = 'USW-Pro-24'; 'US48PRO' = 'USW-Pro-48-PoE'; 'US48PRO2' = 'USW-Pro-48'
    'USW24' = 'USW-24'; 'USWED35' = 'USW-Flex-2.5G'; 'US68P' = 'USW-Enterprise-8-PoE'; 'USAGGPRO' = 'USW-Pro-Aggregation'
    'U7PG2' = 'UAP-AC-Pro'; 'U7LT' = 'UAP-AC-Lite'; 'U7LR' = 'UAP-AC-LR'; 'U7NHD' = 'UAP-nanoHD'; 'UFLHD' = 'UAP-FlexHD'
    'UAL6' = 'U6-Lite'; 'UALR6v2' = 'U6-LR'; 'UAP6MP' = 'U6-Pro'; 'U6M' = 'U6-Mesh'; 'UAE6' = 'U6-Enterprise'
    'U7PRO' = 'U7-Pro'; 'U7PROMAX' = 'U7-Pro-Max'; 'U7MSH' = 'U7-Mesh'; 'UDMPRO' = 'UDM-Pro'; 'UDMPROSE' = 'UDM-SE'; 'UXGPRO' = 'UXG-Pro'
    # vus sur le contrôleur du parc le 2026-10-30 (nombre de ports relevé à l'appui : 26 = 24 + 2 SFP, 52 = 48 + 4, 10 = 8 + 2)
    'USL24PB' = 'USW-24-PoE'; 'USL48PB' = 'USW-48-PoE'; 'USL24B' = 'USW-24'; 'USLP8P' = 'USW-Pro-8-PoE'
    'USL16PB' = 'USW-16-PoE'; 'USL16LPB' = 'USW-Lite-16-PoE'
}

# Les colonnes d'historique d'un switch UniFi, relevées tous les quarts
# d'heure : débit de la liaison montante (16, 17), erreurs (18), PoE (19) ; et
# (lot 142, « pour les switchs il n'y a que 3 graphs possible ? » → « oui,
# tout ») mémoire (1), processeur (2), ports actifs (5), uptime (6),
# température (12) et clients (24), que le contrôleur donnait déjà sans qu'on
# les garde. -Appareil : un appareil de Get-AppareilsUnifi ; -Ports : la sortie
# de ConvertTo-PortsUnifi. Rend une table colonne -> valeur (vide si rien).
function Get-HistoSwitchUnifi {
    param($Appareil, $Ports)
    Set-StrictMode -Off
    $hv = @{}
    if ($Ports) {
        $upU = @($Ports.sante | Where-Object { $_.uplink -and $_.up } | Select-Object -First 1)
        if ($upU.Count -and $null -ne $upU[0].kbpsIn) { $hv[16] = $upU[0].kbpsIn; $hv[17] = $upU[0].kbpsOut }
        $errU = @($Ports.sante | Where-Object { $null -ne $_.erreursH })
        if ($errU.Count) { $hv[18] = [int](@($errU | ForEach-Object { $_.erreursH }) | Measure-Object -Sum).Sum }
        if ($Ports.poe -and $null -ne $Ports.poe.consoW) { $hv[19] = $Ports.poe.consoW }
        if ($Ports.resume -and $null -ne $Ports.resume.actifs) { $hv[5] = [int]$Ports.resume.actifs }
    }
    if ($Appareil) {
        $nb = { param($v, [double]$min, [double]$max) if ($null -eq $v) { return $null }; $d = 0.0; if (-not [double]::TryParse([string]$v, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $null }; if ($d -lt $min -or $d -gt $max) { return $null }; return $d }
        $v = & $nb $Appareil.memPct 0 100; if ($null -ne $v) { $hv[1] = $v }
        $v = & $nb $Appareil.cpuPct 0 100; if ($null -ne $v) { $hv[2] = $v }
        $v = & $nb $Appareil.uptimeSec 1 2000000000; if ($null -ne $v) { $hv[6] = [long]$v }
        $v = & $nb $Appareil.temperatureC -40 150; if ($null -ne $v) { $hv[12] = $v }
        $v = & $nb $Appareil.clients 0 100000; if ($null -ne $v) { $hv[24] = [int]$v }
    }
    return $hv
}

# (lot 146, « historique Wi-Fi par borne : clients, satisfaction ») les colonnes
# d'historique d'une BORNE UniFi, relevées tous les quarts d'heure : mémoire (1),
# processeur (2), uptime (6), température (12), clients (24), satisfaction (25),
# et par bande l'occupation du canal (26) et les clients (27), en texte
# « ng=45|na=12 ». Rend une table colonne -> valeur (vide si rien).
function Get-HistoBorneUnifi {
    param($Appareil)
    Set-StrictMode -Off
    $hv = @{}
    if (-not $Appareil) { return $hv }
    $nb = { param($v, [double]$min, [double]$max) if ($null -eq $v) { return $null }; $d = 0.0; if (-not [double]::TryParse([string]$v, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $null }; if ($d -lt $min -or $d -gt $max) { return $null }; return $d }
    $v = & $nb $Appareil.memPct 0 100; if ($null -ne $v) { $hv[1] = $v }
    $v = & $nb $Appareil.cpuPct 0 100; if ($null -ne $v) { $hv[2] = $v }
    $v = & $nb $Appareil.uptimeSec 1 2000000000; if ($null -ne $v) { $hv[6] = [long]$v }
    $v = & $nb $Appareil.temperatureC -40 150; if ($null -ne $v) { $hv[12] = $v }
    $v = & $nb $Appareil.clients 0 100000; if ($null -ne $v) { $hv[24] = [int]$v }
    $v = & $nb $Appareil.satisfaction 0 100; if ($null -ne $v) { $hv[25] = [int]$v }
    $occ = [System.Collections.Generic.List[string]]::new(); $cli = [System.Collections.Generic.List[string]]::new()
    foreach ($r in @($Appareil.radios)) {
        if (-not $r) { continue }
        $code = ([string]$r.radio).ToLowerInvariant()
        if ($code -notmatch '^[a-z0-9]{1,4}$') { continue }
        $o = & $nb $r.occupation 0 100; if ($null -ne $o) { $occ.Add("$code=$([int]$o)") }
        $c = & $nb $r.clients 0 100000; if ($null -ne $c) { $cli.Add("$code=$([int]$c)") }
    }
    if ($occ.Count) { $hv[26] = $occ -join '|' }
    if ($cli.Count) { $hv[27] = $cli -join '|' }
    return $hv
}

function Get-TypeUnifi {
    param([string]$TypeUnifi)
    switch -Regex ($TypeUnifi) {
        '^usw$' { return 'Equipement reseau' }
        '^uap$' { return 'Borne Wi-Fi' }
        '^(ugw|udm|uxg|uxgpro)$' { return 'Routeur' }
        default { return 'Equipement reseau' }
    }
}

# Ouvre (ou réutilise) une session sur le contrôleur. Rend la session, ou lève.
function Connect-ControleurUnifi {
    param($Parametres)
    $url = ([string]$Parametres.url).TrimEnd('/')
    if (-not $url) { throw "adresse du contrôleur absente (unifi.url)" }
    $util = [string]$Parametres.utilisateur
    $mdp = [string]$Parametres.motDePasse
    if (-not $util -or -not $mdp) { throw "compte du contrôleur incomplet (unifi.utilisateur / unifi.motDePasse)" }
    $empAttendue = if ($Parametres.empreinte) { ([string]$Parametres.empreinte).ToUpperInvariant() } else { '' }
    $s = $script:UnifiSession
    # (lot 277) une session ouverte avec un autre certificat retenu (premier retenu, accepté d'un clic) est refaite
    if ($s -and $s.url -eq $url -and $s.utilisateur -eq $util -and [string]$s.empreinte -eq $empAttendue) { return $s }
    if ($s) { try { $s.client.Dispose() } catch {}; $script:UnifiSession = $null }

    $gestion = [System.Net.Http.HttpClientHandler]::new()
    $gestion.CookieContainer = [System.Net.CookieContainer]::new()
    $gestion.UseCookies = $true
    # (lot 277) certificat auto-signé du contrôleur : épinglé (voir l'en-tête) ; sans le type compilé, accepté comme avant
    $vu = $null
    if ('PhareEpingle' -as [type]) {
        $vu = [PhareCertVu]::new(); $script:UnifiDernierVu = $vu
        $gestion.ServerCertificateCustomValidationCallback = [PhareEpingle]::Validateur($empAttendue, (Get-FinRetenueUnifi $Parametres), $vu)
    }
    else { $gestion.ServerCertificateCustomValidationCallback = [System.Net.Http.HttpClientHandler]::DangerousAcceptAnyServerCertificateValidator }
    $client = [System.Net.Http.HttpClient]::new($gestion)
    $client.Timeout = [TimeSpan]::FromSeconds(15)
    $corps = @{ username = $util; password = $mdp; rememberMe = $false } | ConvertTo-Json -Compress

    # UniFi OS d'abord, contrôleur autonome ensuite
    foreach ($essai in @(@{ login = '/api/auth/login'; base = '/proxy/network' }, @{ login = '/api/login'; base = '' })) {
        $contenu = [System.Net.Http.StringContent]::new($corps, [Text.Encoding]::UTF8, 'application/json')
        try { $rep = $client.PostAsync($url + $essai.login, $contenu).GetAwaiter().GetResult() }
        catch {
            $client.Dispose()
            if ($vu -and $vu.Refuse) {
                $att = $empAttendue; $pre = [string]$vu.Empreinte
                throw "certificat du contrôleur changé : connexion refusée avant l'envoi du compte (empreinte retenue $($att.Substring(0, [math]::Min(16, $att.Length)))…, présentée $($pre.Substring(0, [math]::Min(16, $pre.Length)))…, valable jusqu'au $($vu.Fin.ToLocalTime().ToString('dd/MM/yyyy'))). Contrôleur mis à jour ? Acceptez son nouveau certificat dans Réglages › Tâches planifiées, ligne « Contrôleur UniFi »"
            }
            throw
        }
        $code = [int]$rep.StatusCode
        if ($code -eq 404) { $rep.Dispose(); continue }
        if ($code -eq 401 -or $code -eq 403) { $rep.Dispose(); $client.Dispose(); throw "identifiants refusés par le contrôleur (HTTP $code)" }
        if ($code -eq 429) { $rep.Dispose(); $client.Dispose(); throw "le contrôleur limite les connexions (HTTP 429) : nouvel essai plus tard" }
        if (-not $rep.IsSuccessStatusCode) { $rep.Dispose(); $client.Dispose(); throw "connexion au contrôleur impossible (HTTP $code)" }
        $rep.Dispose()
        $script:UnifiSession = @{ client = $client; base = $url + $essai.base; url = $url; utilisateur = $util; empreinte = $empAttendue; vu = $vu }
        return $script:UnifiSession
    }
    $client.Dispose()
    throw "aucune page de connexion UniFi à cette adresse"
}

# Une page de l'API du contrôleur (JSON), avec une reconnexion si la session a expiré.
function Get-PageUnifi {
    param($Parametres, [string]$Chemin)
    for ($tour = 0; $tour -lt 2; $tour++) {
        $s = Connect-ControleurUnifi -Parametres $Parametres
        $rep = $s.client.GetAsync("$($s.base)$Chemin").GetAwaiter().GetResult()
        $code = [int]$rep.StatusCode
        $texte = $rep.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $rep.Dispose()
        if ($code -eq 401 -and $tour -eq 0) { try { $s.client.Dispose() } catch {}; $script:UnifiSession = $null; continue }   # session expirée : une reconnexion
        if ($code -ne 200) { throw "lecture refusée par le contrôleur ($Chemin : HTTP $code)" }
        return ($texte | ConvertFrom-Json)
    }
    throw "aucune réponse du contrôleur"
}

# Les sites du contrôleur à lire. Par défaut, TOUS (un par établissement,
# souvent) ; `site` dans config.json en restreint la lecture à un seul.
function Get-SitesUnifi {
    param($Parametres)
    Set-StrictMode -Off
    if ($Parametres.site -and [string]$Parametres.site -ne '*') { return @([pscustomobject]@{ name = [string]$Parametres.site; desc = [string]$Parametres.site }) }
    return @((Get-PageUnifi -Parametres $Parametres -Chemin '/api/self/sites').data)
}

# La version du contrôleur (UniFi Network) : la veille du CERT-FR la compare à
# ses avis. Le site « default » existe sur tout contrôleur (03/11).
function Get-VersionControleurUnifi {
    param($Parametres)
    Set-StrictMode -Off
    $i = @((Get-PageUnifi -Parametres $Parametres -Chemin '/api/s/default/stat/sysinfo').data)[0]
    if ($i -and $i.version) { return [string]$i.version }
    return $null
}

# Lit les équipements du contrôleur, déjà mis en forme pour Phare.
function Get-AppareilsUnifi {
    param($Parametres)
    Set-StrictMode -Off   # réponse d'un tiers : des champs manquent selon le modèle
    $sites = @(Get-SitesUnifi -Parametres $Parametres)
    $sortie = [System.Collections.Generic.List[object]]::new()
    foreach ($st in $sites) {
        if (-not $st -or -not $st.name) { continue }
        $donnees = Get-PageUnifi -Parametres $Parametres -Chemin "/api/s/$([uri]::EscapeDataString([string]$st.name))/stat/device"
        $conf = $null
        foreach ($ap in @(ConvertTo-AppareilsUnifi -Donnees $donnees)) {
            $ap.siteUnifi = $(if ($st.desc) { [string]$st.desc } else { [string]$st.name })
            # les VLAN des ports d'un switch : les réseaux du site, lus une fois l'heure
            if ([string]$ap.typeUnifi -eq 'usw') {
                if ($null -eq $conf) { $conf = Get-ConfReseauUnifi -Parametres $Parametres -Site ([string]$st.name) }
                try { Resolve-VlansUnifi -Appareil $ap -Conf $conf } catch {}
            }
            $sortie.Add($ap)
        }
    }
    return $sortie
}

# La configuration réseau d'un site du contrôleur (06/11, « la conf des ports des
# UniFi ») : ses réseaux (nom, numéro de VLAN) et ses profils de ports, relus une
# fois l'heure. D'un réseau, seuls le nom, le VLAN et le rôle sont lus : sa fiche
# porte aussi des secrets (WAN, VPN), jamais copiés. Une lecture refusée (droits
# du compte) laisse les ports sans VLAN, sans rien casser.
$script:ConfUnifi = @{}
function Get-ConfReseauUnifi {
    param($Parametres, [string]$Site)
    Set-StrictMode -Off
    $c = $script:ConfUnifi[$Site]
    if ($c -and ((Get-Date) - $c.lu).TotalMinutes -lt 60) { return $c }
    $res = @{ lu = Get-Date; reseaux = [ordered]@{}; profils = @{}; defaut = ''; erreur = '' }
    $base = "/api/s/$([uri]::EscapeDataString($Site))"
    try {
        foreach ($n in @((Get-PageUnifi -Parametres $Parametres -Chemin "$base/rest/networkconf").data)) {
            if (-not $n -or -not $n._id) { continue }
            $but = [string]$n.purpose
            if ($but -match '^(wan|remote-user-vpn|site-vpn|vpn)') { continue }
            $v = 1; if ($n.vlan_enabled -and "$($n.vlan)" -match '^\d+$') { $v = [int]$n.vlan }
            $res.reseaux[[string]$n._id] = [ordered]@{ id = $v; nom = [string]$n.name }
            # le réseau par défaut du site (sans VLAN) : le natif d'un port qui n'en dit rien
            if ($v -eq 1 -and -not $res.defaut) { $res.defaut = [string]$n._id }
        }
    } catch { $res.erreur = $_.Exception.Message }
    try {
        foreach ($pc in @((Get-PageUnifi -Parametres $Parametres -Chemin "$base/rest/portconf").data)) {
            if (-not $pc -or -not $pc._id) { continue }
            $res.profils[[string]$pc._id] = [ordered]@{
                nom = [string]$pc.name; natifId = [string]$pc.native_networkconf_id; etiquetage = [string]$pc.tagged_vlan_mgmt
                exclus = @($pc.excluded_networkconf_ids | Where-Object { $_ } | ForEach-Object { [string]$_ })
                etiqIds = @($pc.tagged_networkconf_ids | Where-Object { $_ } | ForEach-Object { [string]$_ })
                forward = [string]$pc.forward; poeMode = [string]$pc.poe_mode
            }
        }
    } catch {}
    $script:ConfUnifi[$Site] = $res
    return $res
}

# Les VLAN de chaque port d'un switch UniFi, en numéros, d'après sa configuration
# (le réglage du port, sinon celui de son profil) et les réseaux du site :
# vlanNatif, vlansSans, vlansEtiq, coupe, profil ; et la liste des VLAN du switch.
function Resolve-VlansUnifi {
    param([Parameter(Mandatory)]$Appareil, $Conf)
    Set-StrictMode -Off
    if (-not $Conf -or -not $Conf.reseaux.Count) { return }
    $tous = @($Conf.reseaux.Keys)
    $num = { param($id) if ($id -and $Conf.reseaux.Contains([string]$id)) { [int]$Conf.reseaux[[string]$id].id } else { $null } }
    foreach ($p in @($Appareil.ports)) {
        $cp = $p.confPort; $ct = $p.confTable
        $profilId = if ($cp -and $cp.profilId) { [string]$cp.profilId } elseif ($ct -and $ct.profilId) { [string]$ct.profilId } else { '' }
        $pr = if ($profilId -and $Conf.profils.ContainsKey($profilId)) { $Conf.profils[$profilId] } else { $null }
        # Un réglage vient du profil du port s'il en suit un, sinon du réglage du
        # port, sinon de la table des ports. (Rien en sortie quand aucun n'en dit
        # rien : un « $null » écrit compterait pour un élément dans @(…) — 06/11.)
        $sources = @(@($pr, $cp, $ct) | Where-Object { $_ })
        $val = { param($k) foreach ($s in $sources) { if ($s.$k -and @($s.$k | Where-Object { $_ }).Count) { return $s.$k } } }
        $forward = [string](& $val 'forward'); $etiquetage = [string](& $val 'etiquetage')
        $p.profil = $(if ($pr) { [string]$pr.nom } else { '' })
        $p.coupe = [bool](-not $p.active -or $forward -eq 'disabled' -or [string]$p.opMode -eq 'disabled')
        $natifId = [string](& $val 'natifId'); if (-not $natifId) { $natifId = $Conf.defaut }
        $natif = & $num $natifId
        $etiq = @()
        if ($etiquetage -eq 'block_all' -or $forward -eq 'native') { $etiq = @() }
        elseif ($forward -eq 'customize' -and @(& $val 'etiqIds' | Where-Object { $_ }).Count) { $etiq = @(@(& $val 'etiqIds' | Where-Object { $_ }) | ForEach-Object { & $num $_ }) }
        else {
            # « auto » (tous), « custom » (tous sauf les exclus), et l'ancien « all »
            $exclus = @(& $val 'exclus' | Where-Object { $_ })
            $etiq = @($tous | Where-Object { $_ -ne $natifId -and $exclus -notcontains $_ } | ForEach-Object { & $num $_ })
        }
        $p.vlanNatif = $natif
        $p.vlansSans = [int[]]@($natif | Where-Object { $null -ne $_ })
        $p.vlansEtiq = [int[]]@($etiq | Where-Object { $null -ne $_ -and $_ -ne $natif } | Sort-Object -Unique)
    }
    $Appareil.vlans = @($Conf.reseaux.Values | Sort-Object { $_.id } | ForEach-Object { [ordered]@{ id = $_.id; nom = $_.nom } })
}

function ConvertTo-AppareilsUnifi {
    param($Donnees)
    Set-StrictMode -Off
    $sortie = [System.Collections.Generic.List[object]]::new()
    foreach ($d in @($Donnees.data)) {
        if (-not $d -or -not $d.mac) { continue }
        $code = [string]$d.model
        $etat = switch ([int]$d.state) { 1 { 'connecte' } 0 { 'deconnecte' } 2 { 'en-attente' } 4 { 'mise-a-jour' } 5 { 'provisionnement' } 6 { 'battement-perdu' } 7 { 'adoption' } 9 { 'erreur-adoption' } 10 { 'adoption-echouee' } 11 { 'isole' } default { "etat-$([int]$d.state)" } }
        # la configuration réglée port par port dans le contrôleur (port_overrides),
        # qui passe avant ce que la table des ports en dit (06/11)
        $surcharges = @{}
        foreach ($o in @($d.port_overrides)) { if ($o -and $null -ne $o.port_idx) { $surcharges[[string]$o.port_idx] = $o } }
        $ports = @(foreach ($p in @($d.port_table)) {
                if ($null -eq $p) { continue }
                $ov = $surcharges[[string]$p.port_idx]
                $reglage = { param($k) if ($ov -and $null -ne $ov.$k) { $ov.$k } else { $p.$k } }
                # les réglages de VLAN, de deux sources gardées à part : le réglage du
                # port (port_overrides) et la table des ports, qui garde des valeurs par
                # défaut (« all ») pour un port qui suit un profil (06/11, SW8503)
                $vlanDe = {
                    param($src)
                    if (-not $src) { return [ordered]@{} }
                    [ordered]@{
                        natifId = [string]$src.native_networkconf_id; etiquetage = [string]$src.tagged_vlan_mgmt
                        exclus = @($src.excluded_networkconf_ids | Where-Object { $_ } | ForEach-Object { [string]$_ })
                        etiqIds = @($src.tagged_networkconf_ids | Where-Object { $_ } | ForEach-Object { [string]$_ })
                        forward = [string]$src.forward; profilId = [string]$src.portconf_id
                    }
                }
                [ordered]@{
                    index = [int]$p.port_idx; nom = $(if ($p.name) { [string]$p.name } else { "Port $($p.port_idx)" })
                    operUp = [bool]$p.up; vitesse = $(if ($p.up -and $p.speed) { [int]$p.speed } else { $null })
                    uplink = [bool]$p.is_uplink; poeW = $(if ($p.poe_enable -and $p.poe_power) { [math]::Round([double]$p.poe_power, 1) } else { $null })
                    # santé du port : erreurs et coupures du lien CUMULÉES depuis le
                    # démarrage du switch (Get-AlertesUnifi en tire des taux), duplex, PoE
                    erreurs = [double]$p.rx_errors + [double]$p.tx_errors
                    coupures = $(if ($null -ne $p.link_down_count) { [int]$p.link_down_count } else { $null })
                    duplex = $(if ($p.up -and $null -ne $p.full_duplex) { if ($p.full_duplex) { 'full' } else { 'half' } } else { $null })
                    poeBon = $(if ($p.poe_enable -and $null -ne $p.poe_good) { [bool]$p.poe_good } else { $null })
                    # trafic du moment (octets/s, moyenne du contrôleur) et adresses vues sur la prise
                    kbpsIn = $(if ($null -ne $p.'rx_bytes-r') { [int][math]::Round([double]$p.'rx_bytes-r' * 8 / 1000) } else { $null })
                    kbpsOut = $(if ($null -ne $p.'tx_bytes-r') { [int][math]::Round([double]$p.'tx_bytes-r' * 8 / 1000) } else { $null })
                    macs = $(if ($null -ne $p.mac_table_count) { [int]$p.mac_table_count } else { 0 })
                    # (lot 225, « je veux un lien physique où est branché le port 8 du SW0110 ») le dernier appareil vu
                    # sur la prise, même hors des réseaux de Phare : sa MAC (00:0c:29:e9:07:40, 2e carte de SRV-FOG
                    # dans le VLAN de déploiement)
                    derniereMac = $(if ($p.up -and $p.last_connection -and $p.last_connection.connected -and $p.last_connection.mac) { ([string]$p.last_connection.mac).ToLowerInvariant() } else { '' })
                    # l'état spanning-tree du port (« forwarding », « blocking »…) : un port
                    # BLOQUÉ garde son lien actif, il ne fait plus passer le trafic (03/11 :
                    # « Port 19: STP Port Blocked » sur SW0110, que Phare taisait)
                    stp = $(if ($p.stp_state) { ([string]$p.stp_state).ToLowerInvariant() } else { '' })
                    boucle = ''
                    # sa configuration (06/11), en identifiants du contrôleur : réseau
                    # natif, réseaux étiquetés (auto = tous, block_all = aucun, custom =
                    # tous sauf les exclus ; ancien modèle : forward all | native |
                    # customize | disabled), profil de port, activé, mode PoE
                    confPort = (& $vlanDe $ov); confTable = (& $vlanDe $p)
                    active = $(if ($null -ne (& $reglage 'enable')) { [bool](& $reglage 'enable') } else { $true })
                    opMode = [string](& $reglage 'op_mode')
                    poeMode = [string](& $reglage 'poe_mode')
                    # (lot 209, « les ports 23 et 24 sont en agrégat pour un lien logique de 2 Gb/s ») le port maître d'un
                    # membre d'agrégat (aggregated_by = son index ; false sur le maître et hors agrégat)
                    agregePar = $(if ($p.aggregated_by -is [bool] -or $null -eq $p.aggregated_by) { 0 } else { [int]$p.aggregated_by })
                    membreAgregat = [bool]$p.lag_member
                }
            })
        # (lot 209, SW0108 de la DG, port 24) Un membre d'agrégat n'a pas de réglage à lui : il suit son port maître. Sa table
        # gardait la valeur par défaut « forward: all », lue comme « tous les VLAN étiquetés », alors que le maître (port 23)
        # suit le profil « Switch default » de la DG — VLAN 1 seul (block_all). Il prend donc le réglage du maître, et chacun
        # connaît son agrégat (les index de ses prises).
        $parIndex = @{}; foreach ($pa in $ports) { $parIndex[[int]$pa.index] = $pa }
        $agregats = @{}
        foreach ($pa in $ports) {
            $m = if ($pa.agregePar -gt 0) { $pa.agregePar } elseif ($pa.membreAgregat -or $pa.opMode -eq 'aggregate') { [int]$pa.index } else { 0 }
            if ($m -le 0) { continue }
            if (-not $agregats.ContainsKey($m)) { $agregats[$m] = [System.Collections.Generic.List[int]]::new() }
            $agregats[$m].Add([int]$pa.index)
        }
        foreach ($m in @($agregats.Keys)) {
            $membres = @($agregats[$m] | Sort-Object -Unique)
            if ($membres.Count -lt 2 -or -not $parIndex.ContainsKey($m)) { continue }
            $maitre = $parIndex[$m]
            foreach ($i in $membres) {
                $pa = $parIndex[$i]
                $pa.agregat = [ordered]@{ maitre = $m; ports = [int[]]$membres }
                if ($i -ne $m) { $pa.confPort = $maitre.confPort; $pa.confTable = $maitre.confTable }
            }
        }
        # Une boucle sur le switch lui-même : un câble entre deux de ses prises. Il
        # reçoit alors ses propres annonces LLDP (son adresse comme voisin), sur
        # chacune des deux prises (SW0110 : ports 11 et 19, le 03/11).
        $moi = ([string]$d.mac).ToLowerInvariant()
        $surMoi = @(@(foreach ($l in @($d.lldp_table)) {
                    if ($l -and $l.chassis_id -and (([string]$l.chassis_id).ToLowerInvariant() -replace '-', ':') -eq $moi -and $l.local_port_idx) { [int]$l.local_port_idx }
                }) | Sort-Object -Unique)
        if ($surMoi.Count) {
            foreach ($pb in $ports) {
                if ($surMoi -notcontains [int]$pb.index) { continue }
                $autre = @($surMoi | Where-Object { $_ -ne [int]$pb.index })
                $pb.boucle = $(if ($autre.Count) { [string]$autre[0] } else { 'même switch' })
            }
        }
        # (lot 209, « la baie réseau scolaire du lycée, avec le switch scolaire et tout ») le voisin LLDP de chaque prise, même un
        # switch que le contrôleur ne gère pas : le Netgear du réseau scolaire, port g3, sur le port 2 du Flex .28 du lycée
        foreach ($l in @($d.lldp_table)) {
            if (-not $l -or -not $l.chassis_id -or -not $l.local_port_idx) { continue }
            $mc = ([string]$l.chassis_id).ToLowerInvariant() -replace '-', ':'
            if ($mc -eq $moi -or $mc -notmatch '^([0-9a-f]{2}:){5}[0-9a-f]{2}$') { continue }
            $pl = @($ports | Where-Object { [int]$_.index -eq [int]$l.local_port_idx })[0]
            if ($pl) { $pl.lldp = [ordered]@{ mac = $mc; port = [string]$l.port_id; nom = [string]$(if ($l.system_name) { $l.system_name } elseif ($l.chassis_name) { $l.chassis_name } else { '' }) } }
        }
        # les radios d'une borne : bande, canal, occupation du canal (tout ce qui
        # l'occupe, voisins compris), clients — et (05/11) la largeur du canal et la
        # puissance d'émission, que le réglage de la radio (radio_table) donne : à
        # Avelgenwerzh, 50 bornes en 80 MHz sur les quatre seuls canaux 36 à 48
        $reglages = @{}
        foreach ($rt in @($d.radio_table)) { if ($rt -and $rt.radio) { $reglages[[string]$rt.radio] = $rt } }
        $radios = @(foreach ($r in @($d.radio_table_stats)) {
                if ($null -eq $r -or -not $r.radio) { continue }
                $rt = $reglages[[string]$r.radio]
                $ht = if ($rt -and $rt.ht) { [regex]::Match([string]$rt.ht, '\d+').Value } else { '' }
                [ordered]@{
                    radio = [string]$r.radio
                    bande = $(switch ([string]$r.radio) { 'ng' { '2,4 GHz' } 'na' { '5 GHz' } '6e' { '6 GHz' } default { [string]$r.radio } })
                    canal = $(if ($r.channel) { [int]$r.channel } else { $null })
                    occupation = $(if ($null -ne $r.cu_total) { [int]$r.cu_total } else { $null })
                    clients = $(if ($null -ne $r.num_sta) { [int]$r.num_sta } else { 0 })
                    largeur = $(if ($ht) { [int]$ht } else { $null })
                    puissance = $(if ($null -ne $r.tx_power -and "$($r.tx_power)" -match '^-?\d+') { [int]$r.tx_power } else { $null })
                    puissanceMode = $(if ($rt -and $rt.tx_power_mode) { [string]$rt.tx_power_mode } else { '' })
                    rssiMin = $(if ($rt -and $rt.min_rssi_enabled -and $null -ne $rt.min_rssi) { [int]$rt.min_rssi } else { $null })
                }
            })
        $ul = $d.uplink
        $cpu = $null; $mem = $null
        if ($d.'system-stats') { try { $cpu = [double]$d.'system-stats'.cpu } catch {}; try { $mem = [double]$d.'system-stats'.mem } catch {} }
        $sortie.Add([ordered]@{
                mac = ([string]$d.mac).ToLowerInvariant(); ip = [string]$d.ip; nom = [string]$d.name
                code = $code; modele = $(if ($script:MODELES_UNIFI.ContainsKey($code)) { $script:MODELES_UNIFI[$code] } else { $code })
                typeUnifi = [string]$d.type; type = (Get-TypeUnifi ([string]$d.type))
                version = [string]$d.version; etat = $etat; adopte = [bool]$d.adopted
                uptimeSec = $(if ($d.uptime) { [double]$d.uptime } else { $null })
                clients = $(if ($null -ne $d.num_sta) { [int]$d.num_sta } else { $null })
                cpuPct = $cpu; memPct = $mem
                temperatureC = $(if ($d.has_temperature -and $null -ne $d.general_temperature) { [double]$d.general_temperature } else { $null })
                surchauffe = [bool]$d.overheating
                uplinkMac = $(if ($d.uplink -and $d.uplink.uplink_mac) { ([string]$d.uplink.uplink_mac).ToLowerInvariant() } else { '' })
                uplinkPort = $(if ($d.uplink -and $d.uplink.uplink_remote_port) { [int]$d.uplink.uplink_remote_port } else { $null })
                # le câble qui le relie : vitesse négociée, et celle dont l'appareil est capable
                uplinkVitesse = $(if ($ul -and $ul.speed) { [int]$ul.speed } else { $null })
                uplinkMax = $(if ($ul -and $ul.max_speed) { [int]$ul.max_speed } else { $null })
                uplinkType = $(if ($ul -and $ul.type) { [string]$ul.type } else { '' })
                uplinkNom = $(if ($ul -and $ul.uplink_device_name) { [string]$ul.uplink_device_name } else { '' })
                # (lot 183) le débit de ce câble montant, en kb/s : ce qui DESCEND vers l'appareil (reçu de l'amont) et ce qui MONTE
                uplinkBas = $(if ($ul -and $null -ne $ul.'rx_bytes-r' -and "$($ul.'rx_bytes-r')" -match '^[\d.]+$') { [int][math]::Round([double]$ul.'rx_bytes-r' * 8 / 1000) } else { $null })
                uplinkHaut = $(if ($ul -and $null -ne $ul.'tx_bytes-r' -and "$($ul.'tx_bytes-r')" -match '^[\d.]+$') { [int][math]::Round([double]$ul.'tx_bytes-r' * 8 / 1000) } else { $null })
                # satisfaction des clients (bornes) : -1 sans client
                satisfaction = $(if ($null -ne $d.satisfaction -and [int]$d.satisfaction -ge 0) { [int]$d.satisfaction } else { $null })
                radios = $radios
                majDisponible = [bool]$d.upgradable
                poeBudgetW = $(if ($d.total_max_power) { [double]$d.total_max_power } else { $null })
                ports = $ports
                vuLe = $(if ($d.last_seen) { [DateTimeOffset]::FromUnixTimeSeconds([long]$d.last_seen).LocalDateTime.ToString('o') } else { $null })
            })
    }
    return $sortie
}

# (lot 183) un débit du contrôleur (octets par seconde) en kb/s ; le premier champ présent, sinon $null
function Get-DebitUnifi {
    param($Objet, [string]$Champ, [string]$Secours = '')
    foreach ($k in @($Champ, $Secours)) {
        if (-not $k) { continue }
        $v = $Objet.$k
        if ($null -ne $v -and "$v" -match '^\d+(\.\d+)?$') { return [int][math]::Round([double]$v * 8 / 1000) }
    }
    return $null
}

# Les clients du contrôleur (stat/sta) : sur quel port de switch UniFi, ou sur
# quelle borne, est chaque appareil, et le fabricant de sa carte réseau. Les
# noms que les clients se donnent ne sont pas gardés : ceux des machines du
# domaine, Phare les a déjà ; ceux des téléphones des invités ne le regardent pas.
function Get-ClientsUnifi {
    param($Parametres)
    Set-StrictMode -Off
    $sortie = [System.Collections.Generic.List[object]]::new()
    foreach ($st in @(Get-SitesUnifi -Parametres $Parametres)) {
        if (-not $st -or -not $st.name) { continue }
        $donnees = Get-PageUnifi -Parametres $Parametres -Chemin "/api/s/$([uri]::EscapeDataString([string]$st.name))/stat/sta"
        foreach ($c in @($donnees.data)) {
            if (-not $c -or -not $c.mac -or -not $c.ip) { continue }
            $sortie.Add([ordered]@{
                    mac = ([string]$c.mac).ToLowerInvariant(); ip = [string]$c.ip; filaire = [bool]$c.is_wired
                    swMac = $(if ($c.sw_mac) { ([string]$c.sw_mac).ToLowerInvariant() } else { '' }); swPort = $(if ($c.sw_port) { [int]$c.sw_port } else { $null })
                    apMac = $(if ($c.ap_mac) { ([string]$c.ap_mac).ToLowerInvariant() } else { '' })
                    radio = [string]$c.radio; signal = $(if ($null -ne $c.signal) { [int]$c.signal } else { $null })
                    satisfaction = $(if ($null -ne $c.satisfaction -and [int]$c.satisfaction -ge 0) { [int]$c.satisfaction } else { $null })
                    reseau = [string]$c.network; fabricant = [string]$c.oui
                    # (lot 226, « où est branché l'autocom, même si Phare ne le joint pas ») le nom qu'un ADMINISTRATEUR a donné
                    # à un appareil FILAIRE dans le contrôleur (« Autocom ») ; jamais celui qu'un appareil se donne lui-même
                    alias = $(if ($c.is_wired -and $c.name) { [string]$c.name } else { '' })
                    # (12/11) son réseau et son site dans le contrôleur : de quoi lire son VLAN
                    reseauId = [string]$c.network_id; siteU = [string]$st.name
                    # … et le VLAN que le contrôleur lui donne en propre (un client Wi-Fi :
                    # celui de son SSID — son réseau n'est pas toujours renseigné), avec le
                    # nom de ce SSID : c'est le réseau qui se nomme, pas l'appareil
                    vlan = $(if ("$($c.vlan)" -match '^\d+$' -and [int]$c.vlan -gt 0) { [int]$c.vlan } else { $null })
                    ssid = $(if (-not $c.is_wired) { [string]$c.essid } else { '' })
                    # (lot 183) son débit en kb/s, vu de la borne ou du switch : « bas » = ce qui lui est envoyé (son
                    # téléchargement, tx de la borne), « haut » = ce qu'il envoie (rx). Un client filaire : les compteurs « wired- ».
                    kbpsBas = $(Get-DebitUnifi $c $(if ($c.is_wired) { 'wired-tx_bytes-r' } else { 'tx_bytes-r' }) 'tx_bytes-r')
                    kbpsHaut = $(Get-DebitUnifi $c $(if ($c.is_wired) { 'wired-rx_bytes-r' } else { 'rx_bytes-r' }) 'rx_bytes-r')
                })
        }
    }
    return $sortie
}

# Le VLAN d'un client du contrôleur (12/11) : son réseau (network_id) dans la
# configuration de son site — 29 « VLAN WIFI INVITE », le réseau des usagers
# (résidents, enfants, box Orange à part) ; 100 la téléphonie. La configuration
# est celle que Get-ConfReseauUnifi garde une heure. Rend @{ id; nom } ou $null.
# À défaut de réseau (12/11 : 192.168.180.0/24, vu par ses seuls clients Wi-Fi,
# restait « à ranger » alors que c'est le VLAN 29), le VLAN que le contrôleur
# donne au client lui-même, nommé d'après le réseau du site qui porte ce numéro.
function Get-VlanClientUnifi {
    param($Parametres, $Client)
    Set-StrictMode -Off
    if (-not $Client -or -not $Client.siteU) { return $null }
    $vlanC = 0; if ("$($Client.vlan)" -match '^\d+$') { $vlanC = [int]$Client.vlan }
    if (-not $Client.reseauId -and $vlanC -le 0) { return $null }
    $conf = Get-ConfReseauUnifi -Parametres $Parametres -Site ([string]$Client.siteU)
    if ($Client.reseauId -and $conf -and $conf.reseaux -and $conf.reseaux.Contains([string]$Client.reseauId)) { return $conf.reseaux[[string]$Client.reseauId] }
    if ($vlanC -le 0) { return $null }
    $nomV = ''
    if ($conf -and $conf.reseaux) { foreach ($n in @($conf.reseaux.Values)) { if ($n -and [int]$n.id -eq $vlanC) { $nomV = [string]$n.nom; break } } }
    return [ordered]@{ id = $vlanC; nom = $nomV }
}

# (lot 288, « remonter les échecs d'authentification des appareils en Wi-Fi », l'imprimante du 45-CDS) LES ÉCHECS DE
# CONNEXION WI-FI. Le contrôleur ne les met PAS dans son journal système (system-log : connexions et déconnexions
# seulement) : il les sert par v2 « wifi-connectivity », la page « Insights » de chaque appareil. Un groupe par
# appareil, une ligne par tentative : failure_reason = SUCCESS, WPA_AUTHENTICATION_FAILURE (clé refusée),
# AUTHENTICATION_FAILURE, RADIUS_AUTHENTICATION_FAILURE, ASSOCIATION_FAILURE, DHCP_TIMEOUT, DNS_TIMEOUT,
# DNS_RESPONSE_NOT_SEEN, TRAFFIC_FAILURE. Les sites demandés (-Sites), sur les dernières 24 h ; seuls les
# appareils qui ont échoué au moins une fois sont rendus. Le nom du SSID vient de la liste des réseaux Wi-Fi du site
# (rest/wlanconf), dont on ne lit QUE l'identifiant et le nom — la fiche porte aussi la clé, jamais copiée —, une fois
# l'heure.
$script:WlanUnifi = @{}
function Get-EchecsWifiUnifi {
    param($Parametres, [object[]]$Sites, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $fin = [long]([datetimeoffset]$Maintenant).ToUnixTimeMilliseconds(); $debut = $fin - 86400000
    $sortie = @{}
    foreach ($st in @($Sites)) {
        if (-not $st -or -not $st.name) { continue }
        $nomS = [string]$st.name; $e = [uri]::EscapeDataString($nomS)
        $wl = $script:WlanUnifi[$nomS]
        if (-not $wl -or ($Maintenant - $wl.le).TotalMinutes -ge 60) {
            $noms = @{}
            try { foreach ($w in @((Get-PageUnifi -Parametres $Parametres -Chemin "/api/s/$e/rest/wlanconf").data)) { if ($w -and $w._id) { $noms[[string]$w._id] = [string]$w.name } } } catch {}
            $wl = @{ le = $Maintenant; noms = $noms }; $script:WlanUnifi[$nomS] = $wl
        }
        $d = $null
        try { $d = Get-PageUnifi -Parametres $Parametres -Chemin "/v2/api/site/$e/wifi-connectivity?start=$debut&end=$fin&apMac=all&clientMac=all&radioBand=all" } catch { continue }   # un site illisible : les autres sont lus
        $parMac = @{}
        foreach ($g in @($d.event_groups)) {
            $c = $g.client; if (-not $c -or -not $c.mac -or $c.is_wired) { continue }
            $mac = ([string]$c.mac).ToLowerInvariant()
            $x = $parMac[$mac]
            if (-not $x) { $x = @{ mac = $mac; nom = [string]$c.name; fabricant = [string]$c.oui; ssid = [string]$wl.noms[[string]$c.wlanconf_id]; ko = 0; ok = 0; raisons = @{}; borne = ''; dernierKo = 0L; dernier = 0L }; $parMac[$mac] = $x }
            foreach ($ev in @($g.events)) {
                if (-not $ev) { continue }
                $t = [long]$ev.start_time; $r = [string]$ev.failure_reason
                if ($t -gt $x.dernier) { $x.dernier = $t; if ($ev.ap_mac) { $x.borne = ([string]$ev.ap_mac).ToLowerInvariant() } }
                if ($r -eq 'SUCCESS') { $x.ok++; continue }
                $x.ko++; if (-not $r) { $r = 'FAILURE' }
                $x.raisons[$r] = [int]$x.raisons[$r] + 1
                if ($t -gt $x.dernierKo) { $x.dernierKo = $t }
            }
        }
        $sortie[$nomS] = @{ desc = $(if ($st.desc) { [string]$st.desc } else { $nomS }); clients = @($parMac.Values | Where-Object { $_.ko -gt 0 }) }
    }
    return $sortie
}

# ce que dit une raison d'échec, en quelques mots, et ce qu'il y a à faire
function Get-LibelleEchecWifi {
    param([string]$Raison)
    switch ($Raison) {
        'WPA_AUTHENTICATION_FAILURE' { return 'clé WPA refusée' }
        'RADIUS_AUTHENTICATION_FAILURE' { return 'refus du serveur RADIUS' }
        'AUTHENTICATION_FAILURE' { return 'authentification refusée' }
        'ASSOCIATION_FAILURE' { return 'association refusée' }
        'DHCP_TIMEOUT' { return 'pas d''adresse IP (DHCP)' }
        { $_ -in 'DNS_TIMEOUT', 'DNS_RESPONSE_NOT_SEEN' } { return 'DNS sans réponse' }
        'TRAFFIC_FAILURE' { return 'connecté, sans trafic' }
        default { return 'échec' }
    }
}
function Get-ConseilEchecWifi {
    param([string]$Raison)
    switch -Regex ($Raison) {
        '^WPA_' { return 'clé Wi-Fi (WPA) à ressaisir dans l''appareil, ou signal trop faible pour finir la négociation' }
        'RADIUS|^AUTHENTICATION' { return 'compte, mot de passe ou certificat refusé : voir le journal du serveur RADIUS (NPS)' }
        'ASSOCIATION' { return 'la borne refuse l''appareil : signal, bande ou filtrage à vérifier' }
        'DHCP' { return 'aucune adresse IP reçue : étendue DHCP de ce réseau à vérifier' }
        'DNS' { return 'le DNS ne répond pas sur ce réseau' }
        'TRAFFIC' { return 'connecté mais rien ne passe : VLAN du SSID à vérifier' }
        default { return 'voir l''appareil dans le contrôleur UniFi (Insights)' }
    }
}

# Une adresse MAC « privée », tirée au hasard par l'appareil (bit « administrée
# localement » du premier octet) : ce que font par défaut téléphones et tablettes.
function Test-MacPrivee {
    param([string]$Mac)
    try { return [bool]([Convert]::ToInt32($Mac.Substring(0, 2), 16) -band 2) } catch { return $false }
}
# Un fabricant de téléphones et de tablettes, d'après le préfixe de la MAC.
function Test-FabricantMobile {
    param([string]$Fabricant)
    return [bool]($Fabricant -match '(?i)\b(apple|samsung|xiaomi|huawei|honor|oneplus|oppo|vivo|realme|motorola|google|nothing|fairphone|wiko|zte|hmd|nokia|sony mobile|lg electronics|tcl)\b')
}

# Un fabricant de matériel réseau, d'après le préfixe de la MAC. HPE en est
# (switchs Aruba/ProCurve), même si ses consoles iLO portent aussi son préfixe :
# celles-là se reconnaissent au schéma ou à leur certificat.
function Test-FabricantReseau {
    param([string]$Fabricant)
    return [bool]($Fabricant -match '(?i)\b(cisco|aruba|juniper|netgear|d-link|tp-link|zyxel|allied telesis|extreme networks|ruckus|mikrotik|fortinet|ubiquiti|cambium|brocade|hewlett packard|hpe|huawei technologies|edgecore|planet technology)\b')
}

# Un débit lisible : 100 Mb/s, 1 Gb/s, 2,5 Gb/s.
function Format-DebitUnifi {
    param([double]$MbS)
    if ($MbS -ge 1000) { return ([string]([math]::Round($MbS / 1000, 1))).Replace('.', ',') + ' Gb/s' }
    return "$([int]$MbS) Mb/s"
}

# Alertes tirées de ce que le contrôleur sait d'un appareil EN LIGNE (02/11).
# Réglées sur le parc lu ce jour-là : 2 bornes U7-Pro (capables de 2,5 Gb/s)
# et 3 switchs reliés à 100 Mb/s ; le 2,4 GHz occupé à 80 % en médiane
# (voisins, micro-ondes) pour un ou deux clients au plus — pas d'alerte sur
# cette bande, elle ne dirait rien de neuf ; le 5 GHz à 40 % au pire.
# Les compteurs d'erreurs et de coupures d'un port sont cumulés depuis le
# démarrage du switch : on les compare à une lecture d'il y a 30 à 65 min
# (-Prec, tenu par l'appelant), jamais à la précédente — deux minutes, c'est
# un PC qui se met en veille compté comme trente coupures par heure.
# Rend @{ alertes = …; prec = … } (alertes au format de Get-AlertesPorts).
function Get-AlertesUnifi {
    param([Parameter(Mandatory)]$Appareil, $Prec, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $u = $Appareil
    # les compteurs de chaque passage, gardés 65 minutes
    $echs = [System.Collections.Generic.List[object]]::new()
    if ($Prec -and $Prec.echantillons) { foreach ($x in @($Prec.echantillons)) { if (($Maintenant - [datetime]$x.t).TotalMinutes -le 65) { $echs.Add($x) } } }
    $avant = @($echs | Where-Object { ($Maintenant - [datetime]$_.t).TotalMinutes -ge 30 } | Select-Object -First 1)
    $courant = @{ t = $Maintenant; ports = @{} }
    foreach ($p in @($u.ports)) { $courant.ports[[string]$p.index] = @{ e = [double]$p.erreurs; c = $p.coupures } }
    $echs.Add($courant)
    # (histo : l'heure du dernier point de courbe, tenue par l'appelant ; bagottes :
    # les ports vus bagotter, tant qu'ils ne sont pas revenus stables — 03/11)
    $bagottes = @{}
    if ($Prec -and $Prec.bagottes) { foreach ($k in @($Prec.bagottes.Keys)) { $bagottes[$k] = $Prec.bagottes[$k] } }
    # (poeVu : les ports qui ont alimenté un appareil en PoE dans les 24 h — une
    # prise coupée ne dit plus ce qu'elle portait, et un appareil alimenté
    # n'est pas un simple poste : voir Split-AlertesPrises, 05/11)
    $poeVu = @{}
    if ($Prec -and $Prec.poeVu) { foreach ($k in @($Prec.poeVu.Keys)) { if (($Maintenant - [datetime]$Prec.poeVu[$k]).TotalHours -le 24) { $poeVu[$k] = $Prec.poeVu[$k] } } }
    foreach ($p in @($u.ports)) { if ($p.poeW -and [double]$p.poeW -gt 0) { $poeVu[[string]$p.index] = $Maintenant.ToString('o') } }
    $prec = @{ echantillons = $echs; histo = $(if ($Prec) { $Prec.histo } else { $null }); bagottes = $bagottes; poeVu = $poeVu }
    $res = [System.Collections.Generic.List[object]]::new()
    $taux = @{}   # index du port -> erreurs par heure sur la fenêtre (pour la fiche)
    if ([string]$u.etat -in @('deconnecte', 'battement-perdu', 'isole')) { return @{ alertes = @(); prec = $prec; taux = $taux } }

    # le câble qui le relie : un appareil capable d'au moins 1 Gb/s qui n'en tient que 100
    if ([string]$u.uplinkType -eq 'wire' -and [int]$u.uplinkVitesse -gt 0 -and [int]$u.uplinkVitesse -lt 1000 -and [int]$u.uplinkMax -ge 1000) {
        $e = if ([string]$u.typeUnifi -eq 'uap') { 'e' } else { '' }   # une borne branchée, un switch branché
        $ou = if ($u.uplinkNom) { " (branché$e sur $($u.uplinkNom)" + $(if ($u.uplinkPort) { ", port $($u.uplinkPort)" } else { '' }) + ')' } else { '' }
        $res.Add(@{ slug = 'unifi-lien-lent'; gravite = 'alerte'; valeur = [int]$u.uplinkVitesse
                raison = "Liaison à $(Format-DebitUnifi $u.uplinkVitesse) au lieu de 1 Gb/s$ou — câble, prise ou port à vérifier" })
    }
    if ($u.surchauffe) {
        $res.Add(@{ slug = 'unifi-surchauffe'; gravite = 'alerte'; valeur = $u.temperatureC
                raison = "Surchauffe signalée par l'appareil" + $(if ($null -ne $u.temperatureC) { " ($([math]::Round([double]$u.temperatureC)) °C)" } else { '' }) + ' — aération ou emplacement à vérifier' })
    }
    # Wi-Fi saturé : 5 et 6 GHz seulement (le 2,4 GHz l'est partout, voir plus haut)
    foreach ($r in @($u.radios)) {
        if ([string]$r.radio -notin @('na', '6e') -or $null -eq $r.occupation -or [int]$r.occupation -lt 80) { continue }
        $res.Add(@{ slug = "wifi-sature-$($r.radio)"; gravite = 'alerte'; valeur = [int]$r.occupation
                raison = "Wi-Fi $($r.bande) saturé : canal $($r.canal) occupé à $($r.occupation) % ($($r.clients) client$(if ([int]$r.clients -gt 1) { 's' }))" })
    }
    if ([string]$u.typeUnifi -eq 'uap' -and $null -ne $u.satisfaction -and [int]$u.satisfaction -lt 50 -and [int]$u.clients -ge 3) {
        $res.Add(@{ slug = 'wifi-qualite'; gravite = 'alerte'; valeur = [int]$u.satisfaction
                raison = "Wi-Fi de mauvaise qualité : $($u.satisfaction) % de satisfaction pour $($u.clients) clients" })
    }
    # les ports d'un switch
    $ref = if ($avant.Count) { $avant[0] } else { $null }
    $minutes = if ($ref) { [int][math]::Round(($Maintenant - [datetime]$ref.t).TotalMinutes) } else { 0 }
    $consoW = 0.0
    foreach ($p in @($u.ports)) {
        if ($p.poeW) { $consoW += [double]$p.poeW }
        $k = [string]$p.index
        $lib = "Port $k" + $(if ($p.nom -and [string]$p.nom -ne "Port $k") { " ($($p.nom))" } else { '' })
        # Un port qui a bagotté puis s'est COUPÉ : avant le 03/11, l'alerte se
        # refermait en « rétabli » (SW0110, ports 5 et 13) alors que le lien,
        # justement, n'était pas revenu. Elle reste tant qu'il ne revient pas.
        $dcP = $null
        if ($ref -and $ref.ports.ContainsKey($k) -and $null -ne $p.coupures -and $null -ne $ref.ports[$k].c) { $dcP = [int]$p.coupures - [int]$ref.ports[$k].c }
        if ($null -ne $dcP -and $dcP -ge 6) { $bagottes[$k] = $Maintenant.ToString('o') }
        if (-not $p.operUp) {
            if ($bagottes.ContainsKey($k)) {
                $depuisB = try { ([datetime]$bagottes[$k]).ToString('HH:mm') } catch { '' }
                $res.Add(@{ slug = "port-coupe-$k"; gravite = 'alerte'; valeur = $k
                        raison = "$lib coupé$(if ($depuisB) { " depuis $depuisB" }) après avoir bagotté : appareil débranché, câble ou prise à vérifier, ou port bloqué par le switch" })
            }
            continue
        }
        if ($bagottes.ContainsKey($k) -and ($null -eq $dcP -or $dcP -lt 6)) { $bagottes.Remove($k) }   # revenu, et stable
        # une boucle sur le switch lui-même (LLDP : deux de ses prises reliées)
        if ($p.boucle) {
            $autreB = [string]$p.boucle
            if ($autreB -eq 'même switch' -or [int]$k -lt [int]$autreB) {
                $bloque = @(@($u.ports) | Where-Object { [string]$_.index -in @($k, $autreB) -and [string]$_.stp -in @('blocking', 'discarding', 'broken') } | ForEach-Object { [string]$_.index })
                $res.Add(@{ slug = "port-boucle-$k"; gravite = 'alerte'; valeur = $k
                        raison = $(if ($autreB -eq 'même switch') { "$lib reçoit les annonces de ce même switch : boucle (un câble entre deux de ses prises) — câble à retirer" }
                            else { "Ports $k et $autreB câblés l'un sur l'autre : boucle sur le même switch$(if ($bloque.Count) { " (le spanning-tree a bloqué le port $($bloque -join ', '))" }) — câble à retirer" }) })
            }
        }
        # bloqué par le spanning-tree sans boucle sur lui-même : un câble en trop
        # ailleurs sur le réseau (ou un lien de secours voulu, que l'on acquitte)
        elseif ([string]$p.stp -in @('blocking', 'discarding', 'broken')) {
            $res.Add(@{ slug = "port-stp-$k"; gravite = 'alerte'; valeur = $k
                    raison = "$lib bloqué par le spanning-tree (STP) : un câble forme une boucle sur le réseau — câble en trop à retirer, ou lien de secours voulu" })
        }
        if ($ref -and $ref.ports.ContainsKey($k)) {
            $a = $ref.ports[$k]
            # compteur revenu à zéro (switch redémarré) : rien à en dire
            $de = [double]$p.erreurs - [double]$a.e
            if ($de -ge 0 -and $minutes -gt 0) { $taux[$k] = [int][math]::Round($de * 60 / $minutes) }
            if ($de -ge 100) {
                $g = if ($de -ge 10000) { 'critique' } else { 'alerte' }
                $res.Add(@{ slug = "port-err-$k"; gravite = $g; valeur = [int]$de; raison = "$lib : $('{0:N0}' -f $de) erreurs en $minutes min — câble, prise ou carte réseau à vérifier" })
            }
            if ($null -ne $p.coupures -and $null -ne $a.c) {
                $dc = [int]$p.coupures - [int]$a.c
                if ($dc -ge 6) { $res.Add(@{ slug = "port-bagotte-$k"; gravite = 'alerte'; valeur = $dc; raison = "$lib : le lien est tombé $dc fois en $minutes min — câble, prise ou appareil à vérifier" }) }
            }
        }
        if ($p.duplex -eq 'half' -and [int]$p.vitesse -ge 100) { $res.Add(@{ slug = "port-duplex-$k"; gravite = 'alerte'; valeur = $p.vitesse; raison = "$lib en half-duplex à $($p.vitesse) Mb/s — négociation à vérifier" }) }
        if ($p.poeBon -eq $false) { $res.Add(@{ slug = "port-poe-$k"; gravite = 'alerte'; valeur = $k; raison = "$lib : alimentation PoE en défaut — l'appareil branché n'est pas alimenté correctement" }) }
    }
    if ($u.poeBudgetW -gt 0 -and $consoW -gt 0) {
        $pct = [int][math]::Round($consoW / [double]$u.poeBudgetW * 100)
        if ($pct -ge 90) { $res.Add(@{ slug = 'poe'; gravite = 'alerte'; valeur = $pct; raison = "Budget PoE presque épuisé : $([math]::Round($consoW)) W sur $([math]::Round([double]$u.poeBudgetW)) W ($pct %)" }) }
    }
    foreach ($x in $res) { if ([string]$x.slug -match '^port-[a-z]+-(.+)$' -and $poeVu.ContainsKey($Matches[1])) { $x.poeRecent = $true } }
    return @{ alertes = $res.ToArray(); prec = $prec; taux = $taux }
}

# Les ports d'un switch UniFi au format de la lecture profonde des switchs HP
# (Get-SanteSwitch) : la fiche (tableau des ports, PoE de chaque prise), la
# colonne « Santé des ports » et la courbe de consommation PoE les montrent
# pareil (02/11 : « remonter le PoE des ports des switchs, voir la conso »).
# -Taux : index -> erreurs par heure (Get-AlertesUnifi) ; -Voisins : index ->
# @{ nom; ip; borne } (bornes et switchs branchés dessous, d'après leur amont) ;
# -Machines : index -> machines que les clients du contrôleur y placent.
function ConvertTo-PortsUnifi {
    param([Parameter(Mandatory)]$Appareil, $Taux, $Voisins, $Machines, $Hors, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $sante = [System.Collections.Generic.List[object]]::new()
    $consoW = 0.0; $alim = [System.Collections.Generic.List[int]]::new(); $enErreur = 0
    foreach ($p in @($Appareil.ports)) {
        $k = [string]$p.index
        $v = if ($Voisins) { $Voisins[$k] } else { $null }
        $errH = if ($Taux -and $Taux.ContainsKey($k)) { [int]$Taux[$k] } else { $null }
        if ($p.poeW) { $consoW += [double]$p.poeW; $alim.Add([int]$p.index) }
        $charge = $null
        if ($p.operUp -and $p.vitesse -gt 0 -and ($null -ne $p.kbpsIn -or $null -ne $p.kbpsOut)) { $charge = [int][math]::Round([math]::Max([double]$p.kbpsIn, [double]$p.kbpsOut) / ($p.vitesse * 1000) * 100) }
        # au-delà de la vitesse du port, c'est la mesure qui est fausse (05/11)
        if ($null -ne $charge -and $charge -gt 110) { $charge = $null }
        if ($p.operUp -and $null -ne $errH -and $errH -ge 100) { $enErreur++ }
        $sante.Add([ordered]@{
                index = [int]$p.index; nom = $k; alias = $(if ($p.nom -and [string]$p.nom -ne "Port $k") { [string]$p.nom } else { '' })
                up = [bool]$p.operUp; vitesse = $p.vitesse; duplex = $p.duplex
                kbpsIn = $(if ($p.operUp) { $p.kbpsIn } else { $null }); kbpsOut = $(if ($p.operUp) { $p.kbpsOut } else { $null }); charge = $charge
                erreursH = $errH; erreursTotal = [uint64]$p.erreurs
                macs = [int]$p.macs; uplink = [bool]$p.uplink; borne = [bool]($v -and $v.borne); boucle = [string]$p.boucle; stp = [string]$p.stp
                macVue = $(if ($p.operUp -and -not $p.uplink) { [string]$p.derniereMac } else { '' })   # (lot 225)
                voisin = $(if ($v) { [string]$v.nom } elseif ($p.lldp -and $p.lldp.nom) { [string]$p.lldp.nom } else { '' }); nbVoisins = $(if ($v -or $p.lldp) { 1 } else { 0 }); voisinIp = $(if ($v) { [string]$v.ip } else { '' })
                # (lot 209) le voisin LLDP de la prise, même hors contrôleur (un switch d'un autre réseau) : sa MAC et son port
                voisinMac = $(if ($p.lldp) { [string]$p.lldp.mac } else { '' }); voisinPort = $(if ($p.lldp) { [string]$p.lldp.port } else { '' })
                cache = $false; poe = [bool]($p.poeW -gt 0); poeW = $p.poeW
                # sa configuration (Resolve-VlansUnifi, 06/11)
                vlanNatif = $p.vlanNatif; coupe = [bool]$p.coupe; profil = [string]$p.profil; poeMode = [string]$p.poeMode
                vlansSans = [int[]]@($p.vlansSans | Where-Object { $null -ne $_ }); vlansEtiq = [int[]]@($p.vlansEtiq | Where-Object { $null -ne $_ })
                # (lot 209) l'agrégat dont la prise fait partie : son port maître et ses prises (« 23+24 »)
                agregat = $(if ($p.agregat) { [ordered]@{ maitre = [int]$p.agregat.maitre; ports = [int[]]@($p.agregat.ports) } } else { $null })
                # (une liste même pour une seule machine : « $(if …) { @(…) } » la dépliait
                # en objet seul, et la fiche d'un switch UniFi s'arrêtait dessus — 06/11)
                machines = @(if ($Machines -and $Machines.ContainsKey($k)) { $Machines[$k] })
                # (lot 226) les appareils filaires nommés dans le contrôleur que Phare ne connaît pas (l'autocom de la DG,
                # 172.16.1.1, sur le port 7 de SW0108) : leur nom, adresse, MAC, fabricant, VLAN
                hors = @(if ($Hors -and $Hors.ContainsKey($k)) { $Hors[$k] })
            })
    }
    $actifs = @($sante | Where-Object { $_.up })
    $up = @($actifs | Where-Object { $_.uplink } | Select-Object -First 1)
    $poe = if ($Appareil.poeBudgetW -or $alim.Count) { [ordered]@{ budgetW = $Appareil.poeBudgetW; consoW = [math]::Round($consoW, 1); portsAlimentes = $alim.ToArray() } } else { $null }
    return @{
        sante = $sante.ToArray(); poe = $poe
        resume = [ordered]@{
            lu = $Maintenant.ToString('o'); ports = $sante.Count; actifs = $actifs.Count; enErreur = $enErreur; caches = 0
            voisins = @($sante | Where-Object { $_.voisin }).Count
            # les adresses vues sur les prises (pas sur la liaison montante, qui les voit toutes)
            macs = [int](@($actifs | Where-Object { -not $_.uplink } | ForEach-Object { $_.macs }) | Measure-Object -Sum).Sum
            uplinkKbps = $(if ($up.Count -and $null -ne $up[0].kbpsIn) { [math]::Max([int]$up[0].kbpsIn, [int]$up[0].kbpsOut) } else { $null })
            uplinkNom = $(if ($up.Count) { [string]$up[0].nom } else { '' })
            uplinkVitesse = $(if ($up.Count -and $up[0].vitesse -gt 0) { [int]$up[0].vitesse } else { $null })   # (lot 191) Mb/s, pour la jauge
        }
    }
}
