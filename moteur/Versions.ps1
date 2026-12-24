# Versions.ps1 — les versions des logiciels DANS les conteneurs Docker, et celles qui sont à risque (lot 118, 24/11/2026).
#
# Sa demande : « je veux que s'il y a une version à risque de PHP ou autre dans un conteneur, que tu me remontes le tout ».
# Le lot 75 ne suivait que l'ÉTAT des conteneurs. Trois choses s'ajoutent ici :
#   1. CE QUI EST INSTALLÉ : deux sources, la plus précise gagne —
#      · donnees/conteneurs-versions.json, écrit toutes les six heures par un script de root sur le serveur
#        (outils/conteneurs/phare-versions-conteneurs, `docker exec` en lecture seule) : versions exactes de PHP, nginx,
#        MariaDB, Redis, Node, du système du conteneur, de Nextcloud… ;
#      · à défaut, ce que dit l'image (« mariadb:10.7 », « php8.3 » dans l'étiquette) et ses étiquettes OCI
#        (org.opencontainers.image.version), par le `docker ps` déjà accordé : moins précis, mais sans rien installer.
#   2. CE QUI N'EST PLUS SUIVI : les fins de support publiques (endoflife.date), relues une fois par jour ; à défaut,
#      l'instantané livré avec Phare (moteur/fins-support.json).
#   3. CE QUI EST VISÉ : les avis du CERT-FR et le catalogue KEV (failles exploitées) de l'onglet Sécurité, auxquels les
#      logiciels des conteneurs sont ajoutés (Get-CataloguePourVeille, Securite.ps1).
#
# Verdict d'un logiciel : fin (plus de correctifs), avis (faille connue, corrigée ailleurs), bientot (fin de support dans
# moins de 90 jours), retard (une version plus récente de la même gamme est sortie), ok, inconnu. Seuls « fin » et « avis »
# sont des RISQUES (alerte) ; « avis » d'une faille exploitée est critique. Le retard de correctifs est montré, sans alerter.
#
# Les fichiers viennent du serveur, mais leur contenu (noms, versions) est contrôlé ici et jamais posé en HTML.
#Requires -Version 7.2

Set-StrictMode -Version Latest

$script:VERSIONS_PEREMPTION_H = 48      # au-delà, la tâche du serveur s'est arrêtée : ses versions ne valent plus
$script:FINS_VALIDITE_JOURS = 21        # une table des fins de support plus vieille : on lui préfère l'instantané livré
$script:FINS_BIENTOT_JOURS = 90
$script:URL_FINS = 'https://endoflife.date/api/'

# Les logiciels reconnus. slug : son nom chez endoflife.date ('' : pas suivi) ; ed / pr : éditeur et produit dans les avis
# du CERT-FR ; github : ses versions publiées, quand endoflife.date ne le suit pas (« glpi », « bookstack », « vaultwarden » :
# gammes majeures, sans date de fin connue) ; retard : une version plus récente de la même gamme compte comme un retard de correctifs (pas pour ce qui
# vient d'une distribution : Debian et Alpine rétroportent les correctifs sans changer le numéro) ; systeme : le système du conteneur.
$script:LOGICIELS_CONTENEUR = [ordered]@{
    'php'           = @{ lib = 'PHP'; slug = 'php'; ed = 'PHP'; pr = 'PHP'; retard = $true }
    'mariadb'       = @{ lib = 'MariaDB'; slug = 'mariadb'; ed = 'MariaDB'; pr = 'MariaDB'; retard = $true }
    'mysql'         = @{ lib = 'MySQL'; slug = 'mysql'; ed = 'Oracle'; pr = 'MySQL'; retard = $true }
    'postgresql'    = @{ lib = 'PostgreSQL'; slug = 'postgresql'; ed = 'PostgreSQL'; pr = 'PostgreSQL'; retard = $true }
    'redis'         = @{ lib = 'Redis'; slug = 'redis'; ed = 'Redis'; pr = 'Redis'; retard = $true }
    'valkey'        = @{ lib = 'Valkey'; slug = 'valkey'; ed = 'Valkey'; pr = 'Valkey'; retard = $true }
    'mongodb'       = @{ lib = 'MongoDB'; slug = 'mongodb'; ed = 'MongoDB'; pr = 'MongoDB'; retard = $true }
    'elasticsearch' = @{ lib = 'Elasticsearch'; slug = 'elasticsearch'; ed = 'Elastic'; pr = 'Elasticsearch'; retard = $true }
    'memcached'     = @{ lib = 'Memcached'; slug = 'memcached'; ed = 'Memcached'; pr = 'Memcached'; retard = $true }
    'rabbitmq'      = @{ lib = 'RabbitMQ'; slug = 'rabbitmq'; ed = 'RabbitMQ'; pr = 'RabbitMQ'; retard = $true }
    'nginx'         = @{ lib = 'nginx'; slug = 'nginx'; ed = 'nginx'; pr = 'nginx'; retard = $true }
    'apache'        = @{ lib = 'Apache'; slug = 'apache-http-server'; ed = 'Apache'; pr = 'Apache HTTP Server'; retard = $false }
    'haproxy'       = @{ lib = 'HAProxy'; slug = 'haproxy'; ed = 'HAProxy'; pr = 'HAProxy'; retard = $true }
    'traefik'       = @{ lib = 'Traefik'; slug = 'traefik'; ed = 'Traefik'; pr = 'Traefik'; retard = $true }
    'tomcat'        = @{ lib = 'Tomcat'; slug = 'tomcat'; ed = 'Apache'; pr = 'Tomcat'; retard = $true }
    'nodejs'        = @{ lib = 'Node.js'; slug = 'nodejs'; ed = 'Node.js'; pr = 'Node.js'; retard = $true }
    'python'        = @{ lib = 'Python'; slug = 'python'; ed = 'Python'; pr = 'Python'; retard = $false }
    'dotnet'        = @{ lib = '.NET'; slug = 'dotnet'; ed = 'Microsoft'; pr = '.NET'; retard = $true }
    'powershell'    = @{ lib = 'PowerShell'; slug = 'powershell'; ed = 'Microsoft'; pr = 'PowerShell'; retard = $true }
    'nextcloud'     = @{ lib = 'Nextcloud'; slug = 'nextcloud'; ed = 'Nextcloud'; pr = 'Nextcloud Server'; retard = $true }
    'grafana'       = @{ lib = 'Grafana'; slug = 'grafana'; ed = 'Grafana'; pr = 'Grafana'; retard = $true }
    'prometheus'    = @{ lib = 'Prometheus'; slug = 'prometheus'; ed = 'Prometheus'; pr = 'Prometheus'; retard = $true }
    'keycloak'      = @{ lib = 'Keycloak'; slug = 'keycloak'; ed = 'Keycloak'; pr = 'Keycloak'; retard = $true }
    'wordpress'     = @{ lib = 'WordPress'; slug = 'wordpress'; ed = 'WordPress'; pr = 'WordPress'; retard = $true }
    'drupal'        = @{ lib = 'Drupal'; slug = 'drupal'; ed = 'Drupal'; pr = 'Drupal'; retard = $true }
    'glpi'          = @{ lib = 'GLPI'; slug = 'glpi'; ed = 'GLPI-Project'; pr = 'GLPI'; retard = $true; github = 'glpi-project/glpi' }
    'bookstack'     = @{ lib = 'BookStack'; slug = 'bookstack'; ed = 'BookStack'; pr = 'BookStack'; retard = $true; github = 'BookStackApp/BookStack' }
    'vaultwarden'   = @{ lib = 'Vaultwarden'; slug = 'vaultwarden'; ed = 'Vaultwarden'; pr = 'Vaultwarden'; retard = $true; github = 'dani-garcia/vaultwarden' }
    'alpine'        = @{ lib = 'Alpine Linux'; slug = 'alpine-linux'; ed = ''; pr = ''; retard = $false; systeme = $true }
    'debian'        = @{ lib = 'Debian'; slug = 'debian'; ed = ''; pr = ''; retard = $false; systeme = $true }
    'ubuntu'        = @{ lib = 'Ubuntu'; slug = 'ubuntu'; ed = ''; pr = ''; retard = $false; systeme = $true }
}
# Les images connues -> le logiciel qu'elles portent (nom de l'image, sans registre ni étiquette).
$script:IMAGES_CONTENEUR = @{
    'mariadb' = 'mariadb'; 'mysql' = 'mysql'; 'postgres' = 'postgresql'; 'postgresql' = 'postgresql'; 'redis' = 'redis'; 'valkey' = 'valkey'
    'mongo' = 'mongodb'; 'mongodb' = 'mongodb'; 'elasticsearch' = 'elasticsearch'; 'memcached' = 'memcached'; 'rabbitmq' = 'rabbitmq'
    'nginx' = 'nginx'; 'httpd' = 'apache'; 'haproxy' = 'haproxy'; 'traefik' = 'traefik'; 'tomcat' = 'tomcat'; 'node' = 'nodejs'; 'php' = 'php'
    'nextcloud' = 'nextcloud'; 'bookstack' = 'bookstack'; 'glpi' = 'glpi'; 'server' = 'vaultwarden'; 'vaultwarden' = 'vaultwarden'
    'wordpress' = 'wordpress'; 'drupal' = 'drupal'; 'grafana' = 'grafana'; 'prometheus' = 'prometheus'; 'keycloak' = 'keycloak'
    'python' = 'python'; 'alpine' = 'alpine'; 'debian' = 'debian'; 'ubuntu' = 'ubuntu'
}

# « 8.5.10 », « v26.05.4-ls282 », « 11.8.8-r0-ls228 » -> la version lue au début : « 8.5.10 », « 26.05.4 », « 11.8.8 » ; '' sinon.
function Get-NumeroVersion {
    param([string]$Texte)
    $m = [regex]::Match(([string]$Texte).Trim(), '^[vV]?(\d+(?:\.\d+){0,3})')
    if ($m.Success) { return $m.Groups[1].Value }
    return ''
}

# Les nombres d'une version, pour la comparer : « 8.10 » -> 8, 10.
function Get-NombresVersion {
    param([string]$Version)
    return , @([regex]::Matches([string]$Version, '\d+') | ForEach-Object { [long]$_.Value })
}

# -1 / 0 / 1. (Compare-VersionPhare, Securite.ps1, fait pareil ; celle-ci ne dépend de rien.)
function Compare-VersionConteneur {
    param([string]$A, [string]$B)
    $na = Get-NombresVersion $A; $nb = Get-NombresVersion $B
    for ($i = 0; $i -lt [math]::Max($na.Count, $nb.Count); $i++) {
        $x = if ($i -lt $na.Count) { $na[$i] } else { 0 }; $y = if ($i -lt $nb.Count) { $nb[$i] } else { 0 }
        if ($x -ne $y) { return $(if ($x -lt $y) { -1 } else { 1 }) }
    }
    return 0
}

# ------------------------------------------------------------- les fins de support ---
# La table (endoflife.date, réduite) : { source; lu; produits = @{ php = @( @{ c = '8.3'; e = '2027-12-31' | $true | $false;
# l = '8.3.37'; t = $true si gamme suivie longtemps }, … ) } }. L'instantané livré, ou le fichier rafraîchi dans les données.
function Read-FinsSupport {
    param([Parameter(Mandatory)][string]$Chemin, [Parameter(Mandatory)][string]$Livre, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $lire = {
        param($f)
        if (-not [IO.File]::Exists($f)) { return $null }
        try {
            $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json -AsHashtable -DateKind String -ErrorAction Stop
            if (-not $j -or -not $j['produits'] -or -not $j['produits']['php']) { return $null }
            return @{ source = [string]$j['source']; lu = [string]$j['lu']; produits = $j['produits'] }
        } catch { return $null }
    }
    $frais = & $lire $Chemin
    $secours = & $lire $Livre   # (pas « $livre » : PowerShell ne distingue pas la casse, ce serait le paramètre, typé texte)
    $age = { param($x) if (-not $x) { return 99999.0 }; try { return ($Maintenant - [datetime]::Parse([string]$x.lu, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)).TotalDays } catch { return 99999.0 } }
    if ($frais -and (& $age $frais) -le $script:FINS_VALIDITE_JOURS) { return $frais }
    if ($secours) { if ($frais -and (& $age $frais) -lt (& $age $secours)) { return $frais }; return $secours }
    return $frais
}

# L'ouvrier (autonome, sans les fonctions de ce fichier) : relit les tables de endoflife.date pour les produits demandés.
# Rend { lu; produits; erreurs } ; ce qui n'a pas pu être lu manque : l'appelant garde l'ancien.
$script:TravailFinsSupport = {
    param($Slugs, $Url, $Depots = @{})
    Set-StrictMode -Off
    $res = @{ lu = (Get-Date).ToString('o'); produits = @{}; erreurs = [System.Collections.Generic.List[string]]::new() }
    $h = [System.Net.Http.HttpClient]::new(); $h.Timeout = [TimeSpan]::FromSeconds(20)
    $h.DefaultRequestHeaders.UserAgent.ParseAdd('Phare-supervision/1.0')
    foreach ($s in @($Slugs)) {
        if ([string]$s -notmatch '^[a-z0-9-]{1,40}$' -or $Depots.ContainsKey([string]$s)) { continue }
        try {
            $d = $h.GetStringAsync($Url + $s + '.json').GetAwaiter().GetResult() | ConvertFrom-Json -AsHashtable -DateKind String
            $cy = [System.Collections.Generic.List[object]]::new()
            foreach ($c in @($d)) {
                $o = [ordered]@{ c = [string]$c['cycle']; e = $(if ($c['eol'] -is [bool]) { [bool]$c['eol'] } else { [string]$c['eol'] }); l = [string]$c['latest'] }
                $lt = $c['lts']; if ($lt -and $lt -isnot [bool]) { $o['t'] = $true } elseif ($lt -is [bool] -and $lt) { $o['t'] = $true }
                $cy.Add($o)
            }
            if ($cy.Count) { $res.produits[[string]$s] = @($cy.ToArray()) } else { $res.erreurs.Add("$s : vide") }
        }
        catch { $res.erreurs.Add("$s : " + $_.Exception.GetBaseException().Message) }
    }
    # GLPI, BookStack, Vaultwarden : la dernière version publiée de chaque gamme majeure (GitHub, sans compte)
    foreach ($k in @($Depots.Keys)) {
        if ([string]$Depots[$k] -notmatch '^[A-Za-z0-9_.-]{1,60}/[A-Za-z0-9_.-]{1,60}$') { continue }
        try {
            $d = $h.GetStringAsync('https://api.github.com/repos/' + $Depots[$k] + '/releases?per_page=40').GetAwaiter().GetResult() | ConvertFrom-Json -Depth 8
            $par = @{}
            foreach ($x in @($d)) {
                if ($x.prerelease -or $x.draft) { continue }
                $m = [regex]::Match([string]$x.tag_name, '^[vV]?(\d+(?:\.\d+){1,3})$'); if (-not $m.Success) { continue }
                $ver = $m.Groups[1].Value; $maj = $ver.Split('.')[0]
                if (-not $par.ContainsKey($maj)) { $par[$maj] = $ver; continue }
                $na = @([regex]::Matches($par[$maj], '\d+') | ForEach-Object { [long]$_.Value }); $nb = @([regex]::Matches($ver, '\d+') | ForEach-Object { [long]$_.Value })
                for ($i = 0; $i -lt [math]::Max($na.Count, $nb.Count); $i++) { $p = if ($i -lt $na.Count) { $na[$i] } else { 0 }; $q = if ($i -lt $nb.Count) { $nb[$i] } else { 0 }; if ($p -ne $q) { if ($p -lt $q) { $par[$maj] = $ver }; break } }
            }
            if ($par.Count) { $res.produits[[string]$k] = @(foreach ($mm in @($par.Keys | Sort-Object { [int]$_ } -Descending)) { [ordered]@{ c = $mm; e = $false; l = $par[$mm] } }) }
            else { $res.erreurs.Add("$k : aucune version") }
        }
        catch { $res.erreurs.Add("$k : " + $_.Exception.GetBaseException().Message) }
    }
    $h.Dispose()
    return $res
}

# Une date « AAAA-MM-JJ » -> [datetime], ou $null.
function ConvertTo-DateFin {
    param($Valeur)
    $d = [datetime]::MinValue
    if ($Valeur -is [string] -and [datetime]::TryParseExact($Valeur, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
    return $null
}

# La gamme d'une version chez endoflife.date (« 8.3.14 » -> la gamme « 8.3 ») ; $null si aucune.
function Find-CycleVersion {
    param([string]$Version, $Cycles)
    $nv = Get-NombresVersion $Version
    $trouve = $null; $long = -1
    foreach ($c in @($Cycles)) {
        $nc = Get-NombresVersion ([string]$c.c)
        if (-not $nc.Count -or $nc.Count -gt $nv.Count) { continue }
        $ok = $true
        for ($i = 0; $i -lt $nc.Count; $i++) { if ($nc[$i] -ne $nv[$i]) { $ok = $false; break } }
        if ($ok -and $nc.Count -gt $long) { $trouve = $c; $long = $nc.Count }
    }
    return $trouve
}

# Le verdict d'une version : { statut = fin | bientot | retard | ok | inconnu; fin (AAAA-MM-JJ ou ''); cycle; dernier; suivies }.
# -Retard : une version plus récente de la même gamme compte (pas pour les paquets d'une distribution).
function Get-VerdictVersion {
    param([string]$Slug, [string]$Version, $Fins, [bool]$Retard = $true, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $r = [ordered]@{ statut = 'inconnu'; fin = ''; cycle = ''; dernier = ''; suivies = @() }
    if (-not $Slug -or -not $Fins -or -not $Fins.produits -or -not $Version) { return $r }
    $cycles = @($Fins.produits[$Slug])
    if (-not $cycles.Count) { return $r }
    $estFin = {
        param($c)
        if ($c.e -is [bool]) { return [bool]$c.e }
        $d = ConvertTo-DateFin $c.e
        return ($null -ne $d -and $d -lt $Maintenant.Date)
    }
    # les gammes encore suivies, pour le conseil (« passer à … ») : longtemps suivies d'abord, puis les plus récentes
    $suivies = [System.Collections.Generic.List[object]]::new()
    foreach ($c in $cycles) { if (-not (& $estFin $c)) { $d = ConvertTo-DateFin $c.e; $suivies.Add(@{ c = [string]$c.c; t = [bool]$c.t; e = $d }) } }
    $tri = @($suivies | Sort-Object @{ e = { -not $_.t } }, @{ e = { (Get-NombresVersion $_.c)[0] }; Descending = $true }, @{ e = { $n = Get-NombresVersion $_.c; if ($n.Count -gt 1) { $n[1] } else { 0 } }; Descending = $true } | Select-Object -First 3)
    $r.suivies = @(foreach ($s in $tri) { [ordered]@{ c = $s.c; fin = $(if ($s.e) { $s.e.ToString('yyyy-MM-dd') } else { '' }) } })
    $c = Find-CycleVersion -Version $Version -Cycles $cycles
    if ($null -eq $c) {
        # plus vieille que toutes les gammes connues : plus suivie ; plus récente qu'elles : pas encore connue
        $min = $null
        foreach ($x in $cycles) { if ($null -eq $min -or (Compare-VersionConteneur ([string]$x.c) ([string]$min.c)) -lt 0) { $min = $x } }
        if ($min -and (Compare-VersionConteneur $Version ([string]$min.c)) -lt 0) { $r.statut = 'fin' }
        return $r
    }
    $r.cycle = [string]$c.c; $r.dernier = [string]$c.l
    $d = ConvertTo-DateFin $c.e
    if ($d) { $r.fin = $d.ToString('yyyy-MM-dd') }
    if (& $estFin $c) { $r.statut = 'fin'; return $r }
    if ($d -and ($d - $Maintenant.Date).TotalDays -le $script:FINS_BIENTOT_JOURS) { $r.statut = 'bientot'; return $r }
    if ($Retard -and $r.dernier -and (Compare-VersionConteneur $Version $r.dernier) -lt 0) { $r.statut = 'retard'; return $r }
    $r.statut = 'ok'
    return $r
}

# ------------------------------------------------------------- les versions installées ---
# Les versions lues dans les conteneurs par le script du serveur, contrôlées. Rend $null si le fichier n'existe pas (pas
# installé), sinon { lu; hote; docker; erreur; parNom = @{ nom -> { id; os; osv; logiciels = @{ php -> '8.3.14' } } } }.
function Read-VersionsConteneurs {
    param([Parameter(Mandatory)][string]$Chemin)
    Set-StrictMode -Off
    if (-not [IO.File]::Exists($Chemin)) { return $null }
    $r = [ordered]@{ lu = ''; hote = ''; docker = ''; erreur = ''; parNom = @{} }
    try {
        $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String -ErrorAction Stop
        $r.lu = [string]$j.lu; $r.hote = [string]$j.hote; $r.docker = Get-NumeroVersion ([string]$j.docker)
        foreach ($c in @($j.conteneurs)) {
            $nom = [string]$c.nom
            if ($nom -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,79}$') { continue }
            $logs = [ordered]@{}
            if ($c.logiciels) {
                foreach ($p in @($c.logiciels.PSObject.Properties)) {
                    $k = [string]$p.Name; $v = ([string]$p.Value).Trim()
                    if ($k -match '^[a-z][a-z0-9-]{0,23}$' -and $v -match '^[0-9A-Za-z][0-9A-Za-z .+~_-]{0,39}$') { $logs[$k] = $v }
                }
            }
            $dist = [ordered]@{}
            if ($c.PSObject.Properties['distro'] -and $c.distro) {
                foreach ($p in @($c.distro.PSObject.Properties)) { if ([string]$p.Name -match '^[a-z][a-z0-9-]{0,23}$' -and [string]$p.Value -in @('alpine', 'debian', 'ubuntu')) { $dist[[string]$p.Name] = [string]$p.Value } }
            }
            $id = [string]$c.id
            $os = ([string]$c.os).ToLowerInvariant()
            $r.parNom[$nom] = [ordered]@{ id = $(if ($id -match '^[0-9a-f]{6,64}$') { $id } else { '' }); os = $(if ($os -match '^[a-z0-9-]{1,30}$') { $os } else { '' }); osv = $(if ([string]$c.osv -match '^[0-9][0-9A-Za-z.]{0,19}$') { [string]$c.osv } else { '' }); logiciels = $logs; distro = $dist
                # (ADRIA, 16/12) image construite sur le serveur (sans empreinte de registre) : $true, $false, ou $null si on ne sait pas
                construite = $(if ($c.PSObject.Properties['construite'] -and $c.construite -is [bool]) { [bool]$c.construite } else { $null }) }
        }
    }
    catch { $r.erreur = 'versions illisibles : ' + $_.Exception.Message }
    return $r
}

# Ce que l'image d'un conteneur dit d'elle : « mariadb:10.7 », « glpi-local:php8.3 », « lscr.io/linuxserver/nextcloud » + étiquette de version.
# Rend une liste { k = 'mariadb'; v = '10.7.8'; approche = $false } — approche : seulement la gamme (« 8.3 »), pas la version exacte.
function Get-VersionsImage {
    param([string]$Image, [string]$Etiquette = '')
    $res = [System.Collections.Generic.List[object]]::new()
    $img = ([string]$Image).Trim()
    if (-not $img) { return @() }
    $sansDigest = ($img -split '@')[0]
    $chemin = $sansDigest; $tag = ''
    # (« registre:5000/nom:tag » : la dernière barre sépare le nom ; le deux-points après elle est l'étiquette)
    $ib = $sansDigest.LastIndexOf('/'); $fin = $sansDigest.Substring($ib + 1)
    if ($fin.Contains(':')) { $chemin = $sansDigest.Substring(0, $ib + 1) + ($fin -split ':')[0]; $tag = ($fin -split ':', 2)[1] }
    $base = ($chemin -split '/')[-1].ToLowerInvariant() -replace '-local$', ''
    $v = if ($Etiquette) { Get-NumeroVersion $Etiquette } else { '' }
    $vTag = Get-NumeroVersion $tag
    $k = if ($script:IMAGES_CONTENEUR.ContainsKey($base)) { $script:IMAGES_CONTENEUR[$base] } else { '' }
    if ($base -eq 'server' -and $chemin -notmatch 'vaultwarden') { $k = '' }
    if ($k) {
        # l'étiquette OCI est la version exacte de l'image ; l'étiquette Docker « 10.7 » n'en dit que la gamme
        if ($v) { $res.Add([ordered]@{ k = $k; v = $v; approche = $false }) }
        elseif ($vTag) { $res.Add([ordered]@{ k = $k; v = $vTag; approche = ((Get-NombresVersion $vTag).Count -lt 3) }) }
        else { $res.Add([ordered]@{ k = $k; v = ''; approche = $true }) }
    }
    # « php8.3 », « php8.3-fpm » dans l'étiquette ou le nom : la gamme de PHP
    if ($k -ne 'php') {
        $mp = [regex]::Match("$tag $($base)", 'php[-_]?(\d+\.\d+)')
        if ($mp.Success) { $res.Add([ordered]@{ k = 'php'; v = $mp.Groups[1].Value; approche = $true }) }
    }
    return @($res.ToArray())
}

# Les composants d'un conteneur : { k; lib; v; approche; source = 'conteneur' | 'image'; systeme; verdict… }.
# La source la plus précise gagne (le contenu lu par le script du serveur, sinon l'image).
function Get-ComposantsConteneur {
    param($Conteneur, $Lus, $Fins, [datetime]$Maintenant = (Get-Date), $VersionsConnues = @{})
    Set-StrictMode -Off
    $vus = [ordered]@{}
    # (lot 120) une image linuxserver.io est bâtie sur les paquets de sa distribution (Alpine, parfois Ubuntu) : nginx, PHP,
    # MariaDB y sont les siens, corrigés par elle — l'application seule (Nextcloud, BookStack…) vient de son éditeur. Le
    # lecteur du serveur ne le voyait pas toujours (il se fiait à l'adresse de l'empaqueteur) : nginx 1.28.3 de
    # nextcloud-app, sous Alpine 3.22, était dit « plus suivi » le 26/11
    $imgDistro = ([string]$Conteneur.image) -match '(^|/)linuxserver/'
    $poser = {
        param($k, $v, $approche, $source)
        if (-not $k -or -not $script:LOGICIELS_CONTENEUR.Contains($k)) { return }
        if ($vus.Contains($k)) {
            $a = $vus[$k]
            # la version exacte l'emporte sur la gamme ; le contenu du conteneur sur ce que l'image en dit
            if (($a.source -eq 'conteneur' -and $a.v) -and -not ($source -eq 'conteneur' -and -not $approche)) { return }
            if ($a.v -and -not $v) { return }
        }
        $vus[$k] = @{ k = $k; v = $v; approche = [bool]$approche; source = $source }
    }
    foreach ($x in @(Get-VersionsImage -Image ([string]$Conteneur.image) -Etiquette ([string]$Conteneur.version))) { & $poser $x.k ([string]$x.v) $x.approche 'image' }
    if ($Lus) {
        if ($Lus.os -and $Lus.osv -and $script:LOGICIELS_CONTENEUR.Contains([string]$Lus.os)) { & $poser ([string]$Lus.os) ([string]$Lus.osv) $false 'conteneur' }
        foreach ($k in @($Lus.logiciels.Keys)) { & $poser ([string]$k) (Get-NumeroVersion ([string]$Lus.logiciels[$k])) $false 'conteneur' }
    }
    # le système du conteneur encore suivi ? (un paquet Alpine ou Debian de conteneur suivi reçoit ses correctifs, même si le numéro de
    # version n'est plus suivi en amont)
    $osFin = $false
    if ($Lus -and $Lus.os -and $Lus.osv -and $script:LOGICIELS_CONTENEUR.Contains([string]$Lus.os)) { $vo = Get-VerdictVersion -Slug ([string]$script:LOGICIELS_CONTENEUR[[string]$Lus.os].slug) -Version ([string]$Lus.osv) -Fins $Fins -Retard $false -Maintenant $Maintenant; $osFin = ($vo.statut -eq 'fin') }
    # (lot 120) la version d'une application que Phare connaît par ailleurs (GLPI, par son API) quand ni l'image ni le conteneur ne la disent
    foreach ($k in @($vus.Keys)) {
        $vc = if ($VersionsConnues -and $VersionsConnues.ContainsKey($k)) { Get-NumeroVersion ([string]$VersionsConnues[$k]) } else { '' }
        if ($vc -and (-not $vus[$k].v -or $vus[$k].approche)) { $vus[$k] = @{ k = $k; v = $vc; approche = $false; source = 'application' } }
    }
    $sortie = [System.Collections.Generic.List[object]]::new()
    foreach ($k in @($vus.Keys)) {
        $c = $vus[$k]; $def = $script:LOGICIELS_CONTENEUR[$k]
        $vd = Get-VerdictVersion -Slug ([string]$def.slug) -Version ([string]$c.v) -Fins $Fins -Retard ([bool]$def.retard -and -not $c.approche) -Maintenant $Maintenant
        $st = [string]$vd.statut
        # le paquet d'une distribution (Alpine, Debian…) : c'est elle qui corrige. Son numéro ne dit pas tout — Debian rétroporte sans le
        # changer, Alpine suit les numéros de l'éditeur : en retard de numéro, il l'est vraiment ; « plus suivi en amont » n'est alors
        # pas un risque tant que la distribution, elle, est suivie
        $dist = ''
        if ($c.source -eq 'conteneur' -and $Lus -and $Lus.distro -and $Lus.distro.Contains($k)) { $dist = [string]$Lus.distro[$k] }
        elseif ($c.source -eq 'conteneur' -and $imgDistro -and $Lus -and [string]$Lus.os -in @('alpine', 'debian', 'ubuntu') -and -not $def.systeme -and $k -notin @('nextcloud', 'bookstack', 'glpi', 'vaultwarden', 'wordpress', 'drupal')) { $dist = [string]$Lus.os }
        if ($dist -and -not $osFin) {
            if ($st -in @('fin', 'bientot')) { $st = 'distro' }
            elseif ($dist -ne 'alpine' -and $st -eq 'retard') { $st = 'distro' }
        }
        $sortie.Add([ordered]@{ k = $k; lib = [string]$def.lib; v = [string]$c.v; approche = [bool]$c.approche; source = [string]$c.source; systeme = [bool]$def.systeme; distro = $dist
                statut = $st; fin = [string]$vd.fin; cycle = [string]$vd.cycle; dernier = [string]$vd.dernier; suivies = @($vd.suivies); avis = @() })
    }
    # l'ordre de lecture : le logiciel (la vraie application, d'abord), puis le système
    return @($sortie.ToArray() | Sort-Object @{ e = { [bool]$_.systeme } }, @{ e = { @($script:LOGICIELS_CONTENEUR.Keys).IndexOf([string]$_.k) } })
}

# (lot 148) COMMENT CORRIGER un composant à risque — sa demande : « savoir comment faire pour corriger la faille ».
# Rend $null (rien à corriger) ou { quoi; vers; gamme; tag } :
#   vers   la version qui corrige toutes les failles des avis (la plus haute de leurs corrections), '' si aucune ;
#   gamme  pour un logiciel plus suivi, la gamme suivie conseillée ;
#   quoi   phare      Phare lui-même (PowerShell de son image : outils/mettre-a-jour-phare.sh, sur le serveur)
#          construire une image construite sur le serveur (sans registre, nom inconnu, « -local ») : son Dockerfile
#          tirer      l'étiquette suit la gamme (« 22 », « latest ») : tirer l'image à jour suffit
#          etiquette  l'étiquette fige une version touchée (« 10.7 », « 22.12.0 ») : la changer dans docker-compose.yml
#          base       le système d'une image tirée : une version plus récente de l'image (pull, ou une étiquette plus récente)
# (lot 149) -Interface : l'interface web de mise à jour des conteneurs (Castor, vue dans la liste) — « si dans les alertes
# tu peux dire si on peut les mettre à jour par là ». Elle ne sait que TIRER une image plus récente de la même étiquette :
# « interface » dans le conseil vaut son nom quand c'est le remède (tirer, ou le système d'une image à étiquette mobile),
# '' sinon (image construite sur le serveur, étiquette qui fige une version).
# (ADRIA, 16/12, « ce message est faux sur l'interface web ? ») le dossier de Phare SUR L'HÔTE, pour les commandes que Phare
# fait lancer : la variable PHARE_DOSSIER_HOTE du conteneur (docker-compose.adria.yml : /home/docker/phare), à défaut le
# dossier de l'installation d'origine. Un chemin absolu simple seulement : il est recopié dans une commande sudo.
function Get-DossierPhareHote {
    $d = [string]$env:PHARE_DOSSIER_HOTE
    if ($d -match '^/[A-Za-z0-9._/-]+$') { return $d.TrimEnd('/') }
    return '/mnt/docker-data/docker-shared/phare'
}
# (ADRIA, 23/12, « dire comment faire dans l'interface web comme pour mettre à jour le conteneur Phare ») LES SCRIPTS DU SERVEUR :
# config.json, section « scriptsConteneurs » : { "glpi|php": "/home/docker/maj-php-glpi.sh" } — « conteneur|logiciel », les clés
# des avis. Un chemin absolu simple seulement : il est recopié dans une commande sudo.
function Read-ScriptsConteneurs {
    param($Section)
    Set-StrictMode -Off
    $r = @{}
    if (-not $Section) { return $r }
    foreach ($p in @($Section.PSObject.Properties)) {
        if ([string]$p.Name -match '^[A-Za-z0-9][A-Za-z0-9_.-]*\|[a-z0-9.-]+$' -and [string]$p.Value -match '^(/[A-Za-z0-9._-]+)+$' -and [string]$p.Value -notmatch '/\.\.(/|$)') { $r[[string]$p.Name] = [string]$p.Value }
    }
    return $r
}
function Get-ConseilCorrection {
    # (ADRIA, 16/12) -Construite : l'image n'a pas d'empreinte de registre (script du serveur) — faite ici, même sous un nom
    # « adria/portail » qui ressemble à celui d'une image publiée
    # (ADRIA, 23/12) -Script : le script du serveur qui fait la mise à jour de ce logiciel (Read-ScriptsConteneurs)
    param([string]$Image, $C, [string]$Interface = '', [bool]$Construite = $false, [string]$Script = '')
    Set-StrictMode -Off
    if (-not $C -or -not ($C.statut -eq 'fin' -or @($C.avis).Count)) { return $null }
    $vers = ''
    foreach ($a in @($C.avis)) { $x = [string]$a.corr; if ($x -and (-not $vers -or (Compare-VersionConteneur $x $vers) -gt 0)) { $vers = $x } }
    $gamme = if ($C.statut -eq 'fin' -and @($C.suivies).Count) { [string]@($C.suivies)[0].c } else { '' }
    $img = ([string]$Image).Trim(); $img = ($img -split '@')[0]
    $ib = $img.LastIndexOf('/'); $fin = $img.Substring($ib + 1)
    $nomI = ($fin -split ':')[0].ToLowerInvariant(); $tag = if ($fin.Contains(':')) { ($fin -split ':', 2)[1] } else { '' }
    $locale = $Construite -or ($ib -lt 0 -and -not $script:IMAGES_CONTENEUR.ContainsKey($nomI)) -or $nomI -like '*-local'
    $quoi = 'tirer'
    if ($nomI -eq 'phare' -and [string]$C.k -eq 'powershell') { $quoi = 'phare' }
    elseif ($Script) { $quoi = 'script' }
    elseif ($locale) { $quoi = 'construire' }
    # le système d'une image tirée (l'Ubuntu 20.04 de mariadb:10.7) : c'est l'image qui l'apporte, pas une étiquette « 26.04 »
    elseif ($C.systeme) { $quoi = 'base' }
    else {
        # l'étiquette ne suit la correction que si ses nombres en sont le début (« 22 » pour 22.23.5, « 8.3-fpm » pour 8.3.28)
        $cible = if ($vers) { $vers } else { $gamme }
        $nt = Get-NombresVersion (Get-NumeroVersion $tag)
        if ($nt.Count -and $cible) {
            $nc = Get-NombresVersion $cible
            $suit = $nt.Count -lt $nc.Count
            for ($i = 0; $suit -and $i -lt $nt.Count; $i++) { if ($nt[$i] -ne $nc[$i]) { $suit = $false } }
            if (-not $suit) { $quoi = 'etiquette' }
        }
    }
    $tagOk = if ($tag -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$') { $tag } else { '' }
    # par l'interface : tirer ; le système d'une image tirée, si son étiquette ne fige pas de version (« latest », pas de nombre)
    $parInterface = ($quoi -eq 'tirer') -or ($quoi -eq 'base' -and $tagOk -notmatch '\d')
    return [ordered]@{ quoi = $quoi; vers = $vers; gamme = $gamme; tag = $tagOk; interface = $(if ($Interface -and $parInterface) { $Interface } else { '' }); interfaceVue = $Interface
        script = $(if ($quoi -eq 'phare') { "$(Get-DossierPhareHote)/outils/mettre-a-jour-phare.sh" } elseif ($quoi -eq 'script') { $Script } else { '' }) }   # (ADRIA) le vrai chemin, pour la page
}

# La même chose en quelques mots, pour l'alerte (et donc le courriel) : « → corriger : … ». (lot 149) Et si Castor — l'interface
# de mise à jour des conteneurs — suffit, ou pourquoi pas.
function Get-PhraseCorrection {
    param($Conseil, [string]$Lib)
    Set-StrictMode -Off
    if (-not $Conseil) { return '' }
    $cible = if ($Conseil.vers) { "$Lib $($Conseil.vers) ou plus" } elseif ($Conseil.gamme) { "la gamme $($Conseil.gamme)" } else { 'une version suivie' }
    $ui = [string]$Conseil.interface; $vue = [string]$Conseil.interfaceVue
    $pasUi = if ($vue -and -not $ui) {
        if ([string]$Conseil.quoi -in @('phare', 'construire', 'script')) { " — pas par $vue : l'image est construite sur le serveur" } else { " — pas par $vue seul : l'étiquette « $($Conseil.tag) » fige la version" }
    } else { '' }
    switch ([string]$Conseil.quoi) {
        'phare' { return "→ corriger : sur SRV-Docker, lancer sudo bash $(if ($Conseil.script) { [string]$Conseil.script } else { "$(Get-DossierPhareHote)/outils/mettre-a-jour-phare.sh" })$(if (-not $Conseil.vers -and $Conseil.gamme) { " $($Conseil.gamme)" })$pasUi" }
        'script' { return "→ corriger : sur SRV-Docker, lancer sudo bash $([string]$Conseil.script)$pasUi" }
        # (ADRIA, 16/12) une base « node:22-alpine » suit déjà les correctifs : reconstruire sur une base à jour suffit ; le Dockerfile
        # ne change que s'il fige une version touchée
        'construire' { return "→ corriger : image construite sur le serveur — la reconstruire sur une base à jour (build --pull) pour avoir $cible, puis recréer le conteneur ; si son Dockerfile fige une version touchée, l'y changer d'abord$pasUi" }
        'etiquette' { return "→ corriger : l'étiquette « $($Conseil.tag) » fige une version touchée ; passer à $cible dans docker-compose.yml, puis sudo docker compose up -d$pasUi" }
        'base' {
            if ($ui) { return "→ corriger : le système vient de l'image ; depuis $ui, « mise à jour » de ce conteneur (ou sudo docker compose pull, puis up -d)" }
            return "→ corriger : le système vient de l'image ; une version plus récente de l'image en apporte un suivi (sudo docker compose pull$(if ($Conseil.tag -match '\d') { ', ou une étiquette plus récente que « ' + $Conseil.tag + ' » dans docker-compose.yml' })), puis sudo docker compose up -d$pasUi"
        }
        default {
            if ($ui) { return "→ corriger : depuis $ui, « mise à jour » de ce conteneur (ou sudo docker compose pull, puis up -d) ; il faut $cible" }
            return "→ corriger : tirer l'image à jour ($cible) : sudo docker compose pull, puis sudo docker compose up -d"
        }
    }
}
# « Une phrase » du risque d'un composant, pour l'alerte : « MariaDB 10.7.8 : plus aucun correctif depuis le 09/02/2023 ; gammes encore
# suivies : 11.8 (jusqu'au 04/06/2028), 11.4… ».
function Get-PhraseRisque {
    param($C, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $n = [string]$C.lib + $(if ($C.v) { ' ' + [string]$C.v + $(if ($C.approche) { ' (gamme)' }) } else { '' })
    $fr = { param($d) try { return ([datetime]::ParseExact([string]$d, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)).ToString('dd/MM/yyyy') } catch { return '' } }
    $s = @($C.suivies | ForEach-Object { [string]$_.c + $(if ($_.fin) { ' (jusqu''au ' + (& $fr $_.fin) + ')' }) })
    $conseil = if ($s.Count) { ' ; suivies : ' + ($s -join ', ') } else { '' }
    # (lot 148) et comment corriger, à la fin
    $faire = if ($C.corriger) { ' ' + (Get-PhraseCorrection -Conseil $C.corriger -Lib ([string]$C.lib)) } else { '' }
    if (@($C.avis | Where-Object { $_.x }).Count) {
        $a = @($C.avis | Where-Object { $_.x }) | Select-Object -First 1
        return "$n : faille exploitée par des attaquants ($($a.ref))" + $faire
    }
    if ($C.statut -eq 'fin') { return "$n : plus aucun correctif de sécurité" + $(if ($C.fin) { ' depuis le ' + (& $fr $C.fin) } else { '' }) + $conseil + $faire }
    if (@($C.avis).Count) {
        $refs = @($C.avis | ForEach-Object { [string]$_.ref }) | Select-Object -Unique -First 3
        return "$n : faille connue ($($refs -join ', '))" + $(if ($C.corriger -and $C.corriger.vers) { ", corrigée en $($C.corriger.vers)" } elseif ($C.dernier -and -not $C.approche) { ", dernière version de sa gamme : $($C.dernier)" } else { '' }) + $faire
    }
    return $n
}

# Le bilan publié pour l'interface, à partir de la liste des conteneurs (Read-ConteneursDocker) : chaque conteneur
# reçoit ses composants et son niveau (critique, alerte, info, ok, inconnu). Conteneurs arrêtés : leurs versions sont
# montrées, sans risque (rien ne tourne).
function Get-BilanVersionsConteneurs {
    param($Etat, $Lus, $Fins, $AvisParCle = @{}, [datetime]$Maintenant = (Get-Date), $VersionsConnues = @{}, [hashtable]$Scripts = @{})
    Set-StrictMode -Off
    $vide = [ordered]@{ lu = ''; exactes = $false; perime = $false; finsLu = [string]$(if ($Fins) { $Fins.lu } else { '' }); docker = $null; conteneurs = @() ; nRisque = 0; nRetard = 0; nInconnu = 0 }
    if ($null -eq $Etat -or $Etat.erreur) { return $vide }
    $b = [ordered]@{ lu = ''; exactes = $false; perime = $false; finsLu = [string]$(if ($Fins) { $Fins.lu } else { '' }); docker = $null; conteneurs = @(); nRisque = 0; nRetard = 0; nInconnu = 0 }
    $luOk = $false
    if ($Lus -and -not $Lus.erreur) {
        $b.lu = [string]$Lus.lu
        $age = 999999.0
        try { $age = ($Maintenant - [datetime]::Parse([string]$Lus.lu, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)).TotalHours } catch {}
        $b.perime = ($age -gt $script:VERSIONS_PEREMPTION_H)
        $luOk = -not $b.perime
        $b.exactes = $luOk
    }
    # (lot 149) l'interface web de mise à jour des conteneurs, si elle tourne ici (Castor : ghcr.io/yannleonard/castor)
    $interfaceMaj = if (@(@($Etat.liste) | Where-Object { [string]$_.image -match '(^|/)castor(:|@|$)' -and [string]$_.etat -eq 'running' }).Count) { 'Castor' } else { '' }
    $b.interfaceMaj = $interfaceMaj
    $l = [System.Collections.Generic.List[object]]::new()
    foreach ($c in @($Etat.liste)) {
        $fich = $null
        if ($luOk -and $Lus.parNom.ContainsKey([string]$c.nom)) {
            $x = $Lus.parNom[[string]$c.nom]
            # le conteneur a été recréé depuis la lecture : ses versions ne sont plus celles-là
            $cid = [string]$c.id
            if (-not $x.id -or -not $cid -or $x.id.StartsWith($cid) -or $cid.StartsWith($x.id)) { $fich = $x }
        }
        $comps = @(Get-ComposantsConteneur -Conteneur $c -Lus $fich -Fins $Fins -Maintenant $Maintenant -VersionsConnues $VersionsConnues)
        $niveau = if (-not @($comps | Where-Object { $_.v }).Count) { 'inconnu' } else { 'ok' }
        foreach ($cp in @($comps)) {
            $cle = [string]$c.nom + '|' + [string]$cp.k
            $av = @(); if ($AvisParCle.ContainsKey($cle)) { $av = @($AvisParCle[$cle]) }
            # (lot 150) un avis vaut pour la version qu'il touchait : après une mise à jour (nouvelle version lue), il tombe
            # tout de suite — la veille, relancée aussitôt (Phare.ps1), le remet si la nouvelle version est encore touchée
            $av = @($av | Where-Object { -not [string]$_.v -or -not [string]$cp.v -or [string]$_.v -eq [string]$cp.v })
            $cp.avis = @($av | Select-Object -First 6)
            $construiteC = [bool]($fich -and $fich.Contains('construite') -and $fich.construite -eq $true)   # (ADRIA) faite ici
            $cp.corriger = Get-ConseilCorrection -Image ([string]$c.image) -C $cp -Interface $interfaceMaj -Construite $construiteC -Script ([string]$Scripts[$cle])   # (lot 148, 149)
            if ($cp.statut -in @('fin')) { $niveau = 'alerte' }
            elseif (@($cp.avis).Count -and $niveau -ne 'alerte') { $niveau = 'alerte' }
        }
        # le pire des composants : une faille exploitée est critique
        foreach ($cp in @($comps)) { if (@($cp.avis | Where-Object { $_.x }).Count) { $niveau = 'critique' } }
        $marche = ([string]$c.etat -eq 'running')
        if ($niveau -in @('alerte', 'critique') -and -not $marche) { $niveau = 'ok' }
        $retards = @($comps | Where-Object { $_.statut -in @('retard', 'bientot') }).Count
        if ($niveau -eq 'ok' -and $retards) { $niveau = 'info' }
        if ($niveau -eq 'alerte' -or $niveau -eq 'critique') { $b.nRisque++ } elseif ($niveau -eq 'info') { $b.nRetard++ } elseif ($niveau -eq 'inconnu') { $b.nInconnu++ }
        $l.Add([ordered]@{ nom = [string]$c.nom; etat = [string]$c.etat; image = [string]$c.image; id = [string]$c.id; niveau = $niveau; exact = [bool]($null -ne $fich); composants = @($comps) })
    }
    $b.conteneurs = @($l.ToArray())
    # le moteur Docker du serveur
    if ($Lus -and $luOk -and $Lus.docker) {
        $vd = Get-VerdictVersion -Slug 'docker-engine' -Version ([string]$Lus.docker) -Fins $Fins -Retard $true -Maintenant $Maintenant
        $b.docker = [ordered]@{ v = [string]$Lus.docker; statut = [string]$vd.statut; fin = [string]$vd.fin; dernier = [string]$vd.dernier; suivies = @($vd.suivies) }
    }
    return $b
}

# Les alertes : une par conteneur en marche à risque, sur la machine qui l'héberge. Pas pour le retard de correctifs.
# (id « VERSION<nom> » : une alerte « infra-VERSION… », confirmée comme les autres contrôles.)
function Get-ControlesVersions {
    param($Bilan, [Parameter(Mandatory)][string]$Hote, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    $res = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Bilan) { return @() }
    foreach ($c in @($Bilan.conteneurs)) {
        if ($c.niveau -notin @('alerte', 'critique')) { continue }
        $phrases = @(foreach ($cp in @($c.composants)) { if ($cp.statut -eq 'fin' -or @($cp.avis).Count) { Get-PhraseRisque -C $cp -Maintenant $Maintenant } })
        if (-not $phrases.Count) { continue }
        $res.Add([pscustomobject]@{ id = 'VERSION' + ([string]$c.nom -replace '[^A-Za-z0-9]', ''); categorie = 'Conteneurs'; libelle = "Conteneur $($c.nom)"; hote = $Hote
                etat = [string]$c.niveau; ms = -1; ports = @(); vu = $Maintenant.ToString('o'); raison = ($phrases -join ' · ') })
    }
    # le moteur Docker, plus suivi
    if ($Bilan.docker -and $Bilan.docker.statut -eq 'fin') {
        $d = [ordered]@{ lib = 'Docker Engine'; v = [string]$Bilan.docker.v; approche = $false; fin = [string]$Bilan.docker.fin; statut = 'fin'; avis = @(); suivies = @($Bilan.docker.suivies); dernier = '' }
        $res.Add([pscustomobject]@{ id = 'VERSIONdocker'; categorie = 'Conteneurs'; libelle = 'Moteur Docker'; hote = $Hote; etat = 'alerte'; ms = -1; ports = @(); vu = $Maintenant.ToString('o'); raison = (Get-PhraseRisque -C $d -Maintenant $Maintenant) })
    }
    return $res.ToArray()
}

# Les logiciels des conteneurs en MARCHE, au format du catalogue de la veille (Get-CataloguePourVeille, Securite.ps1).
# Rend une liste { cle = 'conteneur|logiciel'; ed; pr; lib; v; conteneur }.
function Get-LogicielsConteneursVeille {
    param($Bilan)
    Set-StrictMode -Off
    $l = [System.Collections.Generic.List[object]]::new()
    if ($null -eq $Bilan) { return @() }
    foreach ($c in @($Bilan.conteneurs)) {
        if ([string]$c.etat -ne 'running') { continue }
        foreach ($cp in @($c.composants)) {
            $def = $script:LOGICIELS_CONTENEUR[[string]$cp.k]
            # (un paquet Debian ou Ubuntu : le correctif est rétroporté sans changer le numéro, comparer aux avis tromperait)
            if (-not $def -or -not $def.ed -or -not $cp.v -or $cp.approche -or $cp.distro -in @('debian', 'ubuntu')) { continue }
            $l.Add([ordered]@{ cle = [string]$c.nom + '|' + [string]$cp.k; ed = [string]$def.ed; pr = [string]$def.pr; lib = [string]$def.lib; v = [string]$cp.v; conteneur = [string]$c.nom
                    # (ADRIA, 23/12) sa gamme est-elle encore suivie ? Un avis qui ne la cite pas ne la touche que si elle ne l'est plus
                    suivi = $(if ([string]$cp.statut -eq 'fin') { 'fin' } elseif ([string]$cp.statut -in @('ok', 'retard', 'bientot')) { 'suivi' } else { '' }) })
        }
    }
    return @($l.ToArray())
}

# Les avis retenus par la veille (résultat de TravailVeille), rendus par logiciel de conteneur : « nom|logiciel » -> { ref; titre; lien; x }.
# Les cibles d'un avis portent l'identité « c » + cle pour les conteneurs.
function Get-AvisParConteneur {
    param($Concernes)
    Set-StrictMode -Off
    $r = @{}
    foreach ($av in @($Concernes)) {
        foreach ($pr in @($av.produits)) {
            foreach ($c in @($pr.cibles)) {
                $id = [string]$c.id
                if (-not $id.StartsWith('c') -or $id.IndexOf('|') -lt 2 -or $c.a) { continue }
                $cle = $id.Substring(1)
                if (-not $r.ContainsKey($cle)) { $r[$cle] = [System.Collections.Generic.List[object]]::new() }
                if (@($r[$cle] | Where-Object { $_.ref -eq [string]$av.ref }).Count) { continue }
                $r[$cle].Add([ordered]@{ ref = [string]$av.ref; titre = [string]$av.titre; lien = [string]$av.lien; date = [string]$av.date; x = [bool]@($pr.exploitees).Count; v = [string]$c.v; corr = [string]$c.corr })
            }
        }
    }
    return $r
}
