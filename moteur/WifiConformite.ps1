# (lot 179, 30/11) LA CONFORMITÉ WI-FI DES SITES UNIFI — « dans UniFi, trouver des conf Wi-Fi différentes dans des sites que je
# n'aurais pas vues ; voici les paramètres que j'attends pour chaque site (01-DG) » → « oui, chaque jour, dans Sécurité › Wi-Fi
# et dans la carte, site par site ; comparé à un site modèle choisi ».
#
# Une lecture du contrôleur par jour (ouvrier de fond, compte de Phare en LECTURE SEULE) : pour chaque site, ses réseaux Wi-Fi
# (rest/wlanconf), ses réseaux (networkconf : nom et VLAN), ses profils RADIUS (nom), ses réglages (get/setting : Channel AI,
# DFS, largeurs par défaut, maillage, SafeOps) et les radios de ses bornes (stat/device). Tout champ secret est retiré DANS
# l'ouvrier, avant d'en sortir (« x_… », et tout nom qui évoque une clé ou un mot de passe, sauf un simple vrai/faux).
# Le calcul (Get-ConformiteWifi) : pour chaque paramètre, la valeur du site modèle — ou, pour un réseau Wi-Fi que le modèle n'a
# pas, la plus répandue — et les sites qui s'en écartent. Une INFORMATION, jamais une alerte.

# (lot 181, « ça veut dire quoi : oui, 0 5 * * *, 6e+na+ng ») les codes d'UniFi dits en clair : bandes, planning, sécurité…
# Une traduction un pour un (deux valeurs différentes restent différentes) ; un code inconnu reste tel quel.
$script:WIFI_ORDRE_BANDES = @{ ng = 0; '2g' = 0; na = 1; '5g' = 1; '6e' = 2; '6g' = 2 }
$script:WIFI_GHZ = @{ ng = '2,4'; '2g' = '2,4'; na = '5'; '5g' = '5'; '6e' = '6'; '6g' = '6' }
$script:WIFI_LIBELLES = @{
    ap_group_mode = @{ all = 'toutes les bornes'; groups = 'certains groupes de bornes'; devices = 'certaines bornes' }
    setting_preference = @{ auto = 'automatique'; manual = 'manuel' }
    pmf_mode = @{ disabled = 'désactivé'; optional = 'facultatif'; required = 'obligatoire' }
    dtim_mode = @{ default = 'automatique'; custom = 'personnalisé' }
    nas_identifier_type = @{ bssid = 'BSSID'; ap_name = 'nom de la borne'; ap_mac = 'adresse MAC de la borne'; custom = 'personnalisé' }
}
function ConvertTo-LibelleWifi {
    param([string]$Champ, $V)
    if ($null -eq $V -or [string]$V -eq '' -or [string]$V -eq 'off') { return $V }
    $t = $script:WIFI_LIBELLES[$Champ]
    if ($t -and $t.ContainsKey([string]$V)) { return $t[[string]$V] }
    return $V
}
# « na+ng » → « 2,4 + 5 GHz » (dans l'ordre des fréquences)
function ConvertTo-BandesWifi {
    param($Bandes)
    $b = @(@($Bandes) | Where-Object { $_ } | ForEach-Object { [string]$_ } | Sort-Object { if ($script:WIFI_ORDRE_BANDES.ContainsKey($_)) { $script:WIFI_ORDRE_BANDES[$_] } else { 9 } }, { $_ })
    if (-not $b.Count) { return '' }
    return (($b | ForEach-Object { if ($script:WIFI_GHZ.ContainsKey($_)) { $script:WIFI_GHZ[$_] } else { $_ } }) -join ' + ') + ' GHz'
}
# « 0 5 * * * » → « chaque jour à 05:00 » ; un planning plus rare reste écrit tel quel
function ConvertTo-PlanningWifi {
    param([string]$Expr)
    $c = @($Expr.Trim() -split '\s+')
    if ($c.Count -eq 5 -and $c[0] -match '^\d{1,2}$' -and $c[1] -match '^\d{1,2}$' -and $c[2] -eq '*' -and $c[3] -eq '*') {
        $h = '{0:00}:{1:00}' -f [int]$c[1], [int]$c[0]
        if ($c[4] -eq '*') { return "chaque jour à $h" }
        if ($c[4] -eq '1-5') { return "du lundi au vendredi à $h" }
        $jours = @('dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche')
        if ($c[4] -match '^[0-7](,[0-7])*$') { return 'chaque ' + ((@($c[4] -split ',') | ForEach-Object { $jours[[int]$_] }) -join ', ') + " à $h" }
    }
    return "planning « $Expr »"
}
# le protocole de sécurité tel que l'écrit UniFi (« WPA2/WPA3 Personal ») : wpa3_support seul = WPA3 seul ; avec la transition = les deux
function ConvertTo-SecuriteWifi {
    param($W)
    $sec = [string]$W.security
    if ($sec -eq 'open') { return 'ouvert (sans chiffrement)' }
    $type = switch ($sec) { 'wpapsk' { 'Personnel (clé partagée)' } 'wpaeap' { 'Entreprise (RADIUS)' } default { $sec } }
    $mode = if ($W.wpa3_support -and $W.wpa3_transition) { 'WPA2/WPA3' } elseif ($W.wpa3_support) { 'WPA3' }
    else { switch ([string]$W.wpa_mode) { 'wpa2' { 'WPA2' } 'wpa1' { 'WPA' } 'auto' { 'WPA/WPA2' } default { ([string]$W.wpa_mode).ToUpperInvariant() } } }
    return "$mode $type".Trim()
}

# les paramètres d'un réseau Wi-Fi, avec leur libellé dans l'interface UniFi (ordre de l'écran de réglage)
$script:WIFI_PARAMS = [ordered]@{
    'Actif' = { param($w, $s) $w.enabled }
    'Réseau (VLAN)' = { param($w, $s) $n = @($s.reseaux | Where-Object { $_._id -eq $w.networkconf_id })[0]; if ($n) { "$($n.name) (VLAN $(if ($n.vlan) { $n.vlan } else { 1 }))" } else { '?' } }
    'Broadcasting APs' = { param($w, $s) ConvertTo-LibelleWifi 'ap_group_mode' $w.ap_group_mode }
    'Radio Band' = { param($w, $s) ConvertTo-BandesWifi $w.wlan_bands }
    'Advanced' = { param($w, $s) ConvertTo-LibelleWifi 'setting_preference' $w.setting_preference }
    'Fast Roaming (802.11r)' = { param($w, $s) $w.fast_roaming_enabled }
    'Handoff Suggestions 5 GHz (802.11v)' = { param($w, $s) if ($w.roaming_assistant_na_enabled) { "oui, sous $($w.roaming_assistant_na_rssi) dBm" } else { $false } }
    'Handoff Suggestions 6 GHz (802.11v)' = { param($w, $s) if ($w.roaming_assistant_6e_enabled) { "oui, sous $($w.roaming_assistant_6e_rssi) dBm" } else { $false } }
    'Minimum Data Rate 2.4 GHz' = { param($w, $s) if ($w.minrate_ng_enabled) { "$([int]$w.minrate_ng_data_rate_kbps / 1000) Mb/s" } else { $false } }
    'Minimum Data Rate 5 GHz' = { param($w, $s) if ($w.minrate_na_enabled) { "$([int]$w.minrate_na_data_rate_kbps / 1000) Mb/s" } else { $false } }
    'Multicast Filtering' = { param($w, $s) $w.bc_filter_enabled }
    'Multicast to Unicast' = { param($w, $s) $w.mcastenhance_enabled }
    'Proxy ARP' = { param($w, $s) $w.proxy_arp }
    'Lock 2.4 GHz to Channel 6' = { param($w, $s) $w.iot_channel_lock }
    'Force WiFi 4 Mode' = { param($w, $s) $w.enhanced_iot }
    'DTIM Interval Lock' = { param($w, $s) $w.iot_dtim_lock }
    'Security Protocol' = { param($w, $s) ConvertTo-SecuriteWifi $w }
    'RADIUS Profile' = { param($w, $s) if ($w.radiusprofile_id) { $p = @($s.radius | Where-Object { $_._id -eq $w.radiusprofile_id })[0]; if ($p) { $p.name } else { '?' } } else { $false } }
    'PMF' = { param($w, $s) ConvertTo-LibelleWifi 'pmf_mode' $w.pmf_mode }
    'Private Pre-Shared Keys' = { param($w, $s) $w.private_preshared_keys_enabled }
    'Hide WiFi Name' = { param($w, $s) $w.hide_ssid }
    'Client Device Isolation' = { param($w, $s) $w.l2_isolation }
    'DNS Assistance' = { param($w, $s) $w.dns_assistance_mode }
    'MLO' = { param($w, $s) $w.mlo_enabled }
    'Band Steering' = { param($w, $s) $w.no2ghz_oui }
    'BSS Transition' = { param($w, $s) $w.bss_transition }
    'UAPSD' = { param($w, $s) $w.uapsd_enabled }
    'MAC Address Filter' = { param($w, $s) $w.mac_filter_enabled }
    'RADIUS MAC Authentication' = { param($w, $s) $w.radius_mac_auth_enabled }
    'Auto 802.11 DTIM Period' = { param($w, $s) ConvertTo-LibelleWifi 'dtim_mode' $w.dtim_mode }
    'NAS ID' = { param($w, $s) ConvertTo-LibelleWifi 'nas_identifier_type' $w.nas_identifier_type }
    'DAS/DAC (CoA)' = { param($w, $s) $w.radius_das_enabled }
    'Show Access Point Name in Beacon' = { param($w, $s) $w.advertise_device_name_in_beacon }
    'WiFi Blackout Schedule' = { param($w, $s) [bool]@($w.schedule_with_duration).Count }
}
# les réglages du site (WiFi, SafeOps)
$script:WIFI_REGLAGES = [ordered]@{
    # « activé, chaque jour à 05:00, sur 2,4 + 5 + 6 GHz » ou « désactivé »
    'Channel AI Optimization' = { param($s) $g = $s.reglages.radio_ai
        if (-not $g.enabled) { return 'désactivé' }
        $q = @('activé'); if ([string]$g.cron_expr) { $q += ConvertTo-PlanningWifi ([string]$g.cron_expr) }; $bd = ConvertTo-BandesWifi $g.radios; if ($bd) { $q += "sur $bd" }
        $q -join ', ' }
    'Extended 5 GHz Spectrum (DFS)' = { param($s) $g = $s.reglages.radio_ai; [bool]@($g.channels_na | Where-Object { [int]$_ -ge 52 }).Count }
    # « 2,4 GHz : 20 MHz, 5 GHz : 40 MHz, 6 GHz : 160 MHz »
    'Default WiFi Speeds' = { param($s) $g = $s.reglages.radio_ai
        (@($g.radios_configuration | Sort-Object { $o = $script:WIFI_ORDRE_BANDES[[string]$_.radio]; if ($null -ne $o) { $o } else { 9 } } | ForEach-Object { "$(ConvertTo-BandesWifi $_.radio) : $($_.channel_width) MHz" }) -join ', ') }
    'Wireless Meshing' = { param($s) $s.reglages.connectivity.enabled }
    'Device Auto-Recovery' = { param($s) $s.reglages.device_supervision.global_supervision_enabled }
    'Power Port Sequencing' = { param($s) "$([int]$s.reglages.global_switch.poe_staging_delay_msec) ms" }
    'Auto STP Edge' = { param($s) $s.reglages.global_switch.auto_stp_edge_detection_enabled }
    'Link Debounce' = { param($s) "$([int]$s.reglages.global_switch.link_debounce) ms" }
}
$script:WIFI_BANDES = [ordered]@{ ng = '2,4 GHz'; na = '5 GHz'; '6e' = '6 GHz' }

# une valeur lisible et comparable : vrai/faux → oui/non ; absent ou « off » → non (un réseau créé avant l'option ne l'a pas)
function ConvertTo-ValeurWifi {
    param($V)
    if ($null -eq $V -or ($V -is [string] -and ($V -eq '' -or $V -eq 'off'))) { return 'non' }
    if ($V -is [bool]) { return $(if ($V) { 'oui' } else { 'non' }) }
    return [string]$V
}

# OUVRIER DE FOND : la lecture du contrôleur. Rend @{ lu; sites = @(…) ; erreur }. Aucun secret ne sort d'ici.
$script:TravailLectureWifi = {
    param($Parametres)
    Set-StrictMode -Off
    $secret = [regex]::new('(psk|password|passwd|secret|passphrase|token|_key$|privatekey)', 'IgnoreCase')
    function _propre($o) {
        if ($o -is [System.Collections.IDictionary]) { $r = [ordered]@{}; foreach ($k in @($o.Keys)) { $v = $o[$k]; if ([string]$k -like 'x_*' -or ($secret.IsMatch([string]$k) -and $v -isnot [bool])) { continue }; $r[[string]$k] = _propre $v }; return $r }
        if ($o -is [System.Collections.IList] -and $o -isnot [string]) { return , @(foreach ($x in $o) { _propre $x }) }
        return $o
    }
    $res = @{ lu = (Get-Date).ToString('o'); sites = [System.Collections.Generic.List[object]]::new(); erreur = '' }
    $url = ([string]$Parametres.url).TrimEnd('/')
    $gestion = [System.Net.Http.HttpClientHandler]::new(); $gestion.CookieContainer = [System.Net.CookieContainer]::new(); $gestion.UseCookies = $true
    # (lot 277) le certificat retenu du contrôleur (Unifi.ps1, PhareEpingle) : un autre est refusé avant l'envoi du compte ;
    # sans certificat retenu encore (la lecture du contrôleur le retient), ou sans le type compilé, accepté comme avant
    $vuW = $null
    if ($Parametres.empreinte -and ('PhareEpingle' -as [type])) {
        $finW = [datetime]::MinValue; try { if ($Parametres.empreinteFin) { $finW = ([datetimeoffset]::Parse([string]$Parametres.empreinteFin, [Globalization.CultureInfo]::InvariantCulture)).UtcDateTime } } catch {}
        $vuW = [PhareCertVu]::new()
        $gestion.ServerCertificateCustomValidationCallback = [PhareEpingle]::Validateur(([string]$Parametres.empreinte).ToUpperInvariant(), $finW, $vuW)
    }
    else { $gestion.ServerCertificateCustomValidationCallback = [System.Net.Http.HttpClientHandler]::DangerousAcceptAnyServerCertificateValidator }
    $h = [System.Net.Http.HttpClient]::new($gestion); $h.Timeout = [TimeSpan]::FromSeconds(30)
    try {
        $base = $null
        $corps = @{ username = [string]$Parametres.utilisateur; password = [string]$Parametres.motDePasse; rememberMe = $false } | ConvertTo-Json -Compress
        foreach ($e in @(@{ l = '/api/auth/login'; b = '/proxy/network' }, @{ l = '/api/login'; b = '' })) {
            $r = $h.PostAsync($url + $e.l, [System.Net.Http.StringContent]::new($corps, [Text.Encoding]::UTF8, 'application/json')).GetAwaiter().GetResult()
            $c = [int]$r.StatusCode; $r.Dispose()
            if ($c -eq 404) { continue }
            if ($c -ne 200) { $res.erreur = "connexion au contrôleur refusée (HTTP $c)"; return $res }
            $base = $url + $e.b; break
        }
        if (-not $base) { $res.erreur = 'aucune page de connexion UniFi'; return $res }
        $lire = { param($chemin) $r = $h.GetAsync($base + $chemin).GetAwaiter().GetResult(); $t = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult(); $c = [int]$r.StatusCode; $r.Dispose(); if ($c -ne 200) { throw "HTTP $c sur $chemin" }; @(($t | ConvertFrom-Json -AsHashtable -Depth 30).data) }
        foreach ($st in (& $lire '/api/self/sites')) {
            $n = [uri]::EscapeDataString([string]$st.name)
            try {
                $reg = @{}; foreach ($g in (& $lire "/api/s/$n/get/setting")) { if ($g.key -in 'radio_ai', 'connectivity', 'global_switch', 'device_supervision') { $reg[[string]$g.key] = _propre $g } }
                $bornes = @(foreach ($b in (& $lire "/api/s/$n/stat/device")) {
                        if ([string]$b.type -ne 'uap') { continue }
                        [ordered]@{ nom = $(if ($b.name) { [string]$b.name } else { [string]$b.mac }); mac = [string]$b.mac; ip = [string]$b.ip; modele = [string]$b.model; etat = [int]$b.state
                            # (lot 254) rssi : le seuil de signal (« Minimum RSSI ») de la radio, '' quand il n'est pas activé
                            radios = @(foreach ($rd in @($b.radio_table)) { [ordered]@{ radio = [string]$rd.radio; ht = [string]$rd.ht; canal = [string]$rd.channel; rssi = $(if ($rd.min_rssi_enabled -and $null -ne $rd.min_rssi) { [string][int]$rd.min_rssi } else { '' }) } }) }
                    })
                $res.sites.Add([ordered]@{ name = [string]$st.name; desc = [string]$st.desc
                        wlan = @(foreach ($w in (& $lire "/api/s/$n/rest/wlanconf")) { _propre $w })
                        reseaux = @(foreach ($x in (& $lire "/api/s/$n/rest/networkconf")) { [ordered]@{ _id = [string]$x._id; name = [string]$x.name; vlan = $x.vlan } })
                        radius = @(foreach ($x in (& $lire "/api/s/$n/rest/radiusprofile")) { [ordered]@{ _id = [string]$x._id; name = [string]$x.name } })
                        reglages = $reg; bornes = $bornes })
            }
            catch { $res.sites.Add([ordered]@{ name = [string]$st.name; desc = [string]$st.desc; erreur = $_.Exception.GetBaseException().Message; wlan = @(); reseaux = @(); radius = @(); reglages = @{}; bornes = @() }) }
            Start-Sleep -Milliseconds 100
        }
    }
    catch { $res.erreur = 'lecture du contrôleur : ' + $(if ($vuW -and $vuW.Refuse) { 'certificat du contrôleur changé, connexion refusée avant l''envoi du compte (à accepter dans Réglages › Tâches planifiées, ligne « Contrôleur UniFi »)' } else { $_.Exception.GetBaseException().Message }) }
    finally { $h.Dispose() }
    return $res
}

# (lot 200, « j'aimerais, quand il n'y a aucun site modèle, pouvoir choisir la valeur que je souhaite » ; « réglez l'option
# UAPSD plutôt que juste UAPSD, ce n'est pas parlant — et où se règle l'option ? ») CE QUE FAIT CHAQUE RÉGLAGE, ET OÙ IL SE
# RÈGLE dans UniFi Network : « ou » est la partie de l'écran d'un réseau Wi-Fi (Settings › WiFi › <réseau> › …) ou le
# chemin d'un réglage général du site UniFi (un « site » UniFi : le regroupement du contrôleur, ses réglages valent pour
# toutes ses bornes et tous ses réseaux Wi-Fi).
$script:WIFI_AIDE = @{
    'Actif' = @{ quoi = 'le réseau Wi-Fi est diffusé'; ou = '' }
    'Réseau (VLAN)' = @{ quoi = 'le réseau (VLAN) où arrivent les appareils connectés'; ou = 'Network' }
    'Broadcasting APs' = @{ quoi = 'les bornes qui diffusent ce réseau'; ou = 'Broadcasting APs' }
    'Radio Band' = @{ quoi = 'les bandes de fréquence diffusées'; ou = 'Advanced › Radio Band' }
    'Advanced' = @{ quoi = 'réglages avancés automatiques ou manuels'; ou = 'Advanced' }
    'Fast Roaming (802.11r)' = @{ quoi = 'passage rapide d''une borne à l''autre'; ou = 'Advanced (Manual) › Fast Roaming' }
    'Handoff Suggestions 5 GHz (802.11v)' = @{ quoi = 'en 5 GHz, la borne conseille à l''appareil d''en changer sous ce niveau de signal'; ou = 'Advanced (Manual) › Handoff Suggestions' }
    'Handoff Suggestions 6 GHz (802.11v)' = @{ quoi = 'en 6 GHz, la borne conseille à l''appareil d''en changer sous ce niveau de signal'; ou = 'Advanced (Manual) › Handoff Suggestions' }
    'Minimum Data Rate 2.4 GHz' = @{ quoi = 'débit minimal en 2,4 GHz : les appareils trop lointains sont écartés'; ou = 'Advanced (Manual) › Minimum Data Rate Control' }
    'Minimum Data Rate 5 GHz' = @{ quoi = 'débit minimal en 5 GHz : les appareils trop lointains sont écartés'; ou = 'Advanced (Manual) › Minimum Data Rate Control' }
    'Multicast Filtering' = @{ quoi = 'filtrage du multicast et du broadcast'; ou = 'Advanced (Manual) › Multicast and Broadcast Control' }
    'Multicast to Unicast' = @{ quoi = 'le multicast converti en unicast (vidéo, diffusion d''écran)'; ou = 'Advanced (Manual) › Multicast Enhancement' }
    'Proxy ARP' = @{ quoi = 'la borne répond aux requêtes ARP à la place des appareils'; ou = 'Advanced (Manual) › Proxy ARP' }
    'Lock 2.4 GHz to Channel 6' = @{ quoi = 'le 2,4 GHz bloqué sur le canal 6 (objets connectés)'; ou = 'Advanced (Manual) › IoT' }
    'Force WiFi 4 Mode' = @{ quoi = 'mode WiFi 4 forcé (objets connectés anciens)'; ou = 'Advanced (Manual) › IoT' }
    'DTIM Interval Lock' = @{ quoi = 'intervalle DTIM bloqué (objets connectés)'; ou = 'Advanced (Manual) › IoT' }
    'Security Protocol' = @{ quoi = 'le chiffrement du réseau'; ou = 'Security Protocol' }
    'RADIUS Profile' = @{ quoi = 'le serveur d''authentification (RADIUS)'; ou = 'Security Protocol › RADIUS Profile' }
    'PMF' = @{ quoi = 'protection des trames de gestion (PMF)'; ou = 'Advanced (Manual) › PMF' }
    'Private Pre-Shared Keys' = @{ quoi = 'une clé Wi-Fi différente par groupe d''appareils'; ou = 'Security Protocol' }
    'Hide WiFi Name' = @{ quoi = 'nom du réseau masqué'; ou = 'Advanced (Manual) › Hide WiFi Name' }
    'Client Device Isolation' = @{ quoi = 'les appareils connectés ne se voient pas entre eux'; ou = 'Advanced (Manual) › Client Device Isolation' }
    'DNS Assistance' = @{ quoi = 'assistance DNS de la borne'; ou = 'Advanced (Manual)' }
    'MLO' = @{ quoi = 'Multi-Link Operation (WiFi 7)'; ou = 'Advanced (Manual) › MLO' }
    'Band Steering' = @{ quoi = 'les appareils sont poussés vers le 5 GHz'; ou = 'Advanced (Manual) › Band Steering' }
    'BSS Transition' = @{ quoi = 'la borne peut guider l''appareil vers une meilleure borne (802.11v)'; ou = 'Advanced (Manual) › BSS Transition' }
    'UAPSD' = @{ quoi = 'économie d''énergie des appareils (Unscheduled Automatic Power Save Delivery) : utile aux téléphones, gênante pour quelques appareils anciens'; ou = 'Advanced (Manual) › UAPSD' }
    'MAC Address Filter' = @{ quoi = 'filtrage par adresse MAC'; ou = 'Advanced (Manual) › MAC Address Filter' }
    'RADIUS MAC Authentication' = @{ quoi = 'authentification des adresses MAC par RADIUS'; ou = 'Advanced (Manual) › RADIUS MAC Authentication' }
    'Auto 802.11 DTIM Period' = @{ quoi = 'période DTIM automatique ou fixée'; ou = 'Advanced (Manual) › 802.11 DTIM Period' }
    'NAS ID' = @{ quoi = 'identifiant envoyé au serveur RADIUS'; ou = 'Advanced (Manual) › NAS ID' }
    'DAS/DAC (CoA)' = @{ quoi = 'changement d''autorisation à la volée par RADIUS (CoA)'; ou = 'Advanced (Manual) › DAS/DAC' }
    'Show Access Point Name in Beacon' = @{ quoi = 'le nom de la borne annoncé dans ses balises'; ou = 'Advanced (Manual)' }
    'WiFi Blackout Schedule' = @{ quoi = 'plages horaires où le réseau est coupé'; ou = 'Advanced (Manual) › WiFi Blackout Schedule' }
    'Channel AI Optimization' = @{ quoi = 'choix automatique des canaux des bornes, la nuit'; ou = 'Settings › WiFi › Channel AI' }
    'Extended 5 GHz Spectrum (DFS)' = @{ quoi = 'canaux 5 GHz DFS autorisés (plus de canaux, mais coupures possibles près d''un radar)'; ou = 'Settings › WiFi › Channel AI' }
    'Default WiFi Speeds' = @{ quoi = 'largeur de canal par défaut des bornes, par bande'; ou = 'Settings › WiFi › Default WiFi Speeds' }
    'Wireless Meshing' = @{ quoi = 'les bornes peuvent se relier entre elles sans câble'; ou = 'Settings › WiFi › Wireless Meshing' }
    'Device Auto-Recovery' = @{ quoi = 'un appareil qui ne répond plus est redémarré automatiquement'; ou = 'Settings › System › Device Auto-Recovery' }
    'Minimum RSSI 2,4 GHz' = @{ quoi = 'en 2,4 GHz, la borne déconnecte un appareil reçu sous ce niveau de signal, pour qu''il en rejoigne une plus proche'; ou = 'UniFi Devices › la borne › Settings › Radios › 2.4 GHz › Minimum RSSI' }
    'Minimum RSSI 5 GHz' = @{ quoi = 'en 5 GHz, la borne déconnecte un appareil reçu sous ce niveau de signal, pour qu''il en rejoigne une plus proche'; ou = 'UniFi Devices › la borne › Settings › Radios › 5 GHz › Minimum RSSI' }
    'Minimum RSSI 6 GHz' = @{ quoi = 'en 6 GHz, la borne déconnecte un appareil reçu sous ce niveau de signal, pour qu''il en rejoigne une plus proche'; ou = 'UniFi Devices › la borne › Settings › Radios › 6 GHz › Minimum RSSI' }
    'Power Port Sequencing' = @{ quoi = 'délai entre l''allumage PoE de deux prises d''un switch, au démarrage (évite un pic de courant)'; ou = 'Settings › Networks › Global Switch Settings › Power Port Sequencing' }
    'Auto STP Edge' = @{ quoi = 'les prises vers des appareils passent d''elles-mêmes en « edge » (STP)'; ou = 'Settings › Networks › Global Switch Settings › Auto STP Edge' }
    'Link Debounce' = @{ quoi = 'anti-rebond : délai avant de déclarer tombé un lien qui coupe (masque les micro-coupures)'; ou = 'Settings › Networks › Global Switch Settings › Link Debounce' }
}

# Les groupes d'une table site → valeur, comparés à une référence : celle du site modèle ; sinon (lot 200) la valeur choisie
# dans la page pour ce réglage, si elle est encore vue quelque part ; sinon la plus répandue. Rend aussi TOUTES les valeurs
# vues (le choix de la page) et la plus répandue.
function Get-EcartsParametre {
    param([System.Collections.Specialized.OrderedDictionary]$Valeurs, [string]$Modele, [string]$Choisi = '')
    $groupes = @($Valeurs.GetEnumerator() | Group-Object { [string]$_.Value } | Sort-Object Count -Descending)
    if ($groupes.Count -le 1) { return $null }
    $source = 'majorite'
    $ref = [string]$groupes[0].Name
    if ($Modele -and $Valeurs.Contains($Modele)) { $ref = [string]$Valeurs[$Modele]; $source = 'modele' }
    elseif ($Choisi -and @($groupes | Where-Object { [string]$_.Name -ceq $Choisi }).Count) { $ref = $Choisi; $source = 'choisi' }
    $avec = @($groupes | Where-Object { $_.Name -eq $ref })[0]
    return [ordered]@{ ref = $ref; refSites = $(if ($avec) { $avec.Count } else { 0 }); source = $source; majorite = [string]$groupes[0].Name
        valeurs = @(foreach ($g in $groupes) { [ordered]@{ valeur = [string]$g.Name; n = $g.Count } })
        ecarts = @(foreach ($g in $groupes) { if ($g.Name -ne $ref) { [ordered]@{ valeur = [string]$g.Name; sites = @($g.Group | ForEach-Object { [string]$_.Name }) } } }) }
}

# LE CALCUL. $Lecture : ce que l'ouvrier a rendu. $Modele : la description du site modèle (« 01-DG »), ou '' (la majorité).
# Rend { lu; modele; erreur; parametres = @({ groupe; nom; ref; source; refSites; ecarts }) ; sites = @({ desc; name; bornes; ips;
# ecarts = @({ groupe; nom; valeur; ref }) }) ; resume }
function Get-ConformiteWifi {
    # (lot 181, « ce qui m'intéresse vraiment, c'est FMT-WIFIINTERNE ») $Suivis : les réseaux Wi-Fi suivis. Chaque écart porte
    # « suivi » : faux seulement pour un AUTRE réseau Wi-Fi (ses paramètres, ou lui absent / en plus) ; le résumé ne compte que
    # les suivis. Vide : tout.
    # (lot 200) $Attendus : la valeur choisie dans la page pour un réglage (« groupe|nom » → valeur), sans site modèle
    param($Lecture, [string]$Modele = '', [string[]]$Suivis = @(), [hashtable]$Attendus = @{})
    Set-StrictMode -Off
    $res = [ordered]@{ lu = [string]$Lecture.lu; modele = ''; erreur = [string]$Lecture.erreur; parametres = [System.Collections.Generic.List[object]]::new(); sites = [System.Collections.Generic.List[object]]::new(); resume = $null }
    $sites = @($Lecture.sites | Where-Object { $_ -and -not $_.erreur } | Sort-Object { if ([string]$_.desc -match '^(\d+)') { [int]$Matches[1] } else { 99999 } }, { [string]$_.desc })
    if ($Modele -and @($sites | Where-Object { [string]$_.desc -eq $Modele }).Count) { $res.modele = $Modele }
    $ssids = @($sites | ForEach-Object { $_.wlan } | ForEach-Object { [string]$_.name } | Where-Object { $_ } | Select-Object -Unique | Sort-Object)
    $suivisOk = @($Suivis | Where-Object { $_ -and $ssids -ccontains $_ } | Select-Object -Unique)
    $res.ssids = $ssids; $res.suivis = $suivisOk
    # (« Réglages du site : ça aussi je le veux toujours, ce n'est pas un SSID ») seuls les AUTRES réseaux Wi-Fi sortent du compte :
    # les réglages du site et la largeur des bornes valent pour tous ses réseaux, ils comptent toujours
    $estSuivi = { param($groupe, $nom)
        if (-not $suivisOk.Count) { return $true }
        $estReseau = $groupe -eq 'Réseaux Wi-Fi' -or $groupe.StartsWith('« ')
        if (-not $estReseau) { return $true }
        foreach ($x in $suivisOk) { if ($groupe -ceq "« $x »" -or ($groupe -eq 'Réseaux Wi-Fi' -and $nom -ceq "« $x »")) { return $true } }
        return $false }
    $parSite = [ordered]@{}; foreach ($s in $sites) { $parSite[[string]$s.desc] = [System.Collections.Generic.List[object]]::new() }
    $noter = { param($groupe, $nom, $e) if (-not $e) { return }
        $su = [bool](& $estSuivi $groupe $nom)
        $aide = $script:WIFI_AIDE[$nom]
        $res.parametres.Add([ordered]@{ groupe = $groupe; nom = $nom; ref = $e.ref; source = $e.source; refSites = $e.refSites; ecarts = $e.ecarts; suivi = $su
                majorite = $e.majorite; valeurs = $e.valeurs; quoi = $(if ($aide) { [string]$aide.quoi } else { '' }); ou = $(if ($aide) { [string]$aide.ou } else { '' }) })   # (lot 200)
        foreach ($g in $e.ecarts) { foreach ($d in $g.sites) { $parSite[$d].Add([ordered]@{ groupe = $groupe; nom = $nom; valeur = $g.valeur; ref = $e.ref; suivi = $su }) } } }
    # 1. chaque réseau Wi-Fi, paramètre par paramètre, sur les sites qui l'ont
    foreach ($ss in $ssids) {
        $avec = @($sites | Where-Object { @($_.wlan | ForEach-Object { [string]$_.name }) -contains $ss })
        foreach ($k in $script:WIFI_PARAMS.Keys) {
            $vals = [ordered]@{}
            foreach ($s in $avec) { $w = @($s.wlan | Where-Object { [string]$_.name -eq $ss })[0]; $vals[[string]$s.desc] = ConvertTo-ValeurWifi (& $script:WIFI_PARAMS[$k] $w $s) }
            & $noter "« $ss »" $k (Get-EcartsParametre -Valeurs $vals -Modele $res.modele -Choisi ([string]$Attendus["« $ss »|$k"]))
        }
    }
    # les réseaux du modèle absents d'un site, et ceux qu'un site a en plus
    if ($res.modele) {
        $m = @($sites | Where-Object { [string]$_.desc -eq $res.modele })[0]
        $ssm = @($m.wlan | ForEach-Object { [string]$_.name })
        foreach ($s in $sites) {
            if ([string]$s.desc -eq $res.modele) { continue }
            $sss = @($s.wlan | ForEach-Object { [string]$_.name })
            foreach ($x in $ssm | Where-Object { $_ -notin $sss }) { $parSite[[string]$s.desc].Add([ordered]@{ groupe = 'Réseaux Wi-Fi'; nom = "« $x »"; valeur = 'absent'; ref = 'présent'; suivi = [bool](& $estSuivi 'Réseaux Wi-Fi' "« $x »") }) }
            foreach ($x in $sss | Where-Object { $_ -notin $ssm }) { $parSite[[string]$s.desc].Add([ordered]@{ groupe = 'Réseaux Wi-Fi'; nom = "« $x »"; valeur = 'en plus'; ref = 'absent'; suivi = [bool](& $estSuivi 'Réseaux Wi-Fi' "« $x »") }) }
        }
    }
    # 2. les réglages du site
    foreach ($k in $script:WIFI_REGLAGES.Keys) {
        $vals = [ordered]@{}; foreach ($s in $sites) { $vals[[string]$s.desc] = ConvertTo-ValeurWifi (& $script:WIFI_REGLAGES[$k] $s) }
        & $noter 'Réglages du site' $k (Get-EcartsParametre -Valeurs $vals -Modele $res.modele -Choisi ([string]$Attendus["Réglages du site|$k"]))
    }
    # 3. la largeur RÉELLE des bornes, bande par bande, face à la largeur par défaut de leur site
    $largeurs = [System.Collections.Generic.List[object]]::new()
    foreach ($s in $sites) {
        if (-not @($s.bornes).Count) { continue }
        $defaut = @{}; foreach ($rc in @($s.reglages.radio_ai.radios_configuration)) { $defaut[[string]$rc.radio] = [string]$rc.channel_width }
        foreach ($b in $script:WIFI_BANDES.Keys) {
            $rs = @($s.bornes | ForEach-Object { $_.radios } | Where-Object { [string]$_.radio -eq $b -and [string]$_.ht })
            if (-not $rs.Count) { continue }
            $compte = [ordered]@{}; foreach ($g in ($rs | Group-Object { [string]$_.ht } | Sort-Object { [int]$_.Name })) { $compte[[string]$g.Name] = $g.Count }
            $hors = @($rs | Where-Object { $defaut.ContainsKey($b) -and [string]$_.ht -ne $defaut[$b] }).Count
            $largeurs.Add([ordered]@{ site = [string]$s.desc; bande = $script:WIFI_BANDES[$b]; defaut = $(if ($defaut.ContainsKey($b)) { $defaut[$b] } else { '' }); compte = $compte; hors = $hors; total = $rs.Count })
            if ($hors) {
                $detail = (@($compte.GetEnumerator() | ForEach-Object { "$($_.Value) en $($_.Name) MHz" }) -join ', ')
                $parSite[[string]$s.desc].Add([ordered]@{ groupe = 'Largeur des bornes'; nom = $script:WIFI_BANDES[$b]; valeur = $detail; ref = "$($defaut[$b]) MHz (défaut du site)"; suivi = $true })
            }
        }
    }
    # 4. (lot 254, « sur les bornes faudrait aussi me mettre le RSSI comme on a mis partout ») le seuil de signal de CHAQUE BORNE,
    # bande par bande : un réglage de la borne, pas du site. La référence : la valeur choisie dans la page, sinon la plus
    # répandue sur toutes les bornes (-75 dBm en 5 et 6 GHz, aucun en 2,4 GHz depuis le 04/12) ; le site modèle n'y change rien.
    # Une lecture d'avant ce lot n'a pas le seuil ($null) : rien n'est dit.
    $rssi = [System.Collections.Generic.List[object]]::new()
    foreach ($b in $script:WIFI_BANDES.Keys) {
        $nom = "Minimum RSSI $($script:WIFI_BANDES[$b])"
        $vals = [ordered]@{}; $qui = @{}
        foreach ($s in $sites) {
            foreach ($x in @($s.bornes)) {
                foreach ($rd in @($x.radios)) {
                    if (-not $x -or [string]$rd.radio -ne $b -or $null -eq $rd.rssi) { continue }
                    $cle = "$($s.desc)`n$(if ($x.mac) { $x.mac } else { $x.nom })"
                    $vals[$cle] = $(if ([string]$rd.rssi -eq '') { 'aucun' } else { "$($rd.rssi) dBm" })
                    $qui[$cle] = [ordered]@{ site = [string]$s.desc; nom = [string]$x.nom; ip = [string]$x.ip; enLigne = ([int]$x.etat -eq 1) }
                }
            }
        }
        if (-not $vals.Count) { continue }
        $e = Get-EcartsParametre -Valeurs $vals -Choisi ([string]$Attendus["Bornes Wi-Fi|$nom"])
        $hors = if ($e) { $vals.Count - [int]$e.refSites } else { 0 }
        $rssi.Add([ordered]@{ bande = $script:WIFI_BANDES[$b]; ref = $(if ($e) { $e.ref } else { [string]@($vals.Values)[0] }); total = $vals.Count; hors = $hors })
        if (-not $e) { continue }
        $aide = $script:WIFI_AIDE[$nom]
        $ecB = @(foreach ($g in $e.ecarts) {
                $bs = @($g.sites | ForEach-Object { $qui[[string]$_] })
                [ordered]@{ valeur = $g.valeur; sites = @($bs | ForEach-Object { $_.site } | Select-Object -Unique); bornes = $bs } })
        $res.parametres.Add([ordered]@{ groupe = 'Bornes Wi-Fi'; nom = $nom; unite = 'borne'; ref = $e.ref; source = $e.source; refSites = $e.refSites; ecarts = $ecB; suivi = $true
                majorite = $e.majorite; valeurs = $e.valeurs; quoi = [string]$aide.quoi; ou = [string]$aide.ou })
        foreach ($g in $ecB) { foreach ($d in $g.sites) {
                $noms = @($g.bornes | Where-Object { $_.site -ceq $d } | ForEach-Object { $_.nom })
                $parSite[$d].Add([ordered]@{ groupe = 'Bornes Wi-Fi'; nom = $nom; valeur = "$($g.valeur) sur $($noms -join ', ')"; ref = $e.ref; suivi = $true }) } }
    }
    $res.rssi = $rssi.ToArray()
    foreach ($s in $sites) {
        $es = $parSite[[string]$s.desc].ToArray()
        $res.sites.Add([ordered]@{ desc = [string]$s.desc; name = [string]$s.name; bornes = @($s.bornes).Count; ips = @($s.bornes | ForEach-Object { [string]$_.ip } | Where-Object { $_ })
                ecarts = $es; nSuivis = @($es | Where-Object { $_.suivi }).Count })
    }
    $avecB = @($res.sites | Where-Object { $_.bornes -gt 0 })
    $res.resume = [ordered]@{ sites = $sites.Count; sitesAvecBornes = $avecB.Count; sitesEcarts = @($avecB | Where-Object { $_.nSuivis }).Count
        sitesEcartsTout = @($avecB | Where-Object { @($_.ecarts).Count }).Count
        sitesEcartsSansBorne = @($res.sites | Where-Object { $_.bornes -eq 0 -and $_.nSuivis }).Count; erreursSites = @($Lecture.sites | Where-Object { $_.erreur }).Count }
    $res.largeurs = $largeurs.ToArray()
    $res.choix = @($sites | ForEach-Object { [string]$_.desc })
    return $res
}

# le site modèle choisi dans la page (donnees/wifi-modele.json) : { site; suivis; attendus; par; le }
function Read-ModeleWifi {
    param([Parameter(Mandatory)][string]$Chemin)
    Set-StrictMode -Off
    if (-not [IO.File]::Exists($Chemin)) { return '' }
    try { return [string]([IO.File]::ReadAllText($Chemin) | ConvertFrom-Json).site } catch { return '' }
}
# (lot 181) les réseaux Wi-Fi suivis, dans le même fichier : { site; suivis = @(…); par; le }
function Read-SuivisWifi {
    param([Parameter(Mandatory)][string]$Chemin)
    Set-StrictMode -Off
    if (-not [IO.File]::Exists($Chemin)) { return @() }
    try { return @(@(([IO.File]::ReadAllText($Chemin) | ConvertFrom-Json).suivis) | Where-Object { $_ } | ForEach-Object { [string]$_ }) } catch { return @() }
}
# (lot 200) les valeurs attendues choisies dans la page : { « groupe|nom » = valeur }
function Read-AttendusWifi {
    param([Parameter(Mandatory)][string]$Chemin)
    Set-StrictMode -Off
    $r = @{}
    if (-not [IO.File]::Exists($Chemin)) { return $r }
    try { $a = ([IO.File]::ReadAllText($Chemin) | ConvertFrom-Json).attendus; if ($a) { foreach ($p in $a.PSObject.Properties) { if ([string]$p.Value) { $r[[string]$p.Name] = [string]$p.Value } } } } catch {}
    return $r
}
function Save-ModeleWifi {
    param([Parameter(Mandatory)][string]$Chemin, [string]$Site, [string]$Par, [string[]]$Suivis = @(), [hashtable]$Attendus = $null)
    # (lot 200) les valeurs attendues : gardées telles quelles si on ne les donne pas
    if ($null -eq $Attendus) { $Attendus = Read-AttendusWifi -Chemin $Chemin }
    $att = [ordered]@{}; foreach ($k in @($Attendus.Keys | Sort-Object)) { if ([string]$Attendus[$k]) { $att[[string]$k] = [string]$Attendus[$k] } }
    [IO.File]::WriteAllText("$Chemin.tmp", ([ordered]@{ site = $Site; suivis = @($Suivis | Where-Object { $_ }); attendus = $att; par = $Par; le = (Get-Date).ToString('o') } | ConvertTo-Json -Compress))
    [IO.File]::Move("$Chemin.tmp", $Chemin, $true)
}
