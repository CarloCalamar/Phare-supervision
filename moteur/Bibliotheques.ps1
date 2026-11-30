# (lot 175, 30/11) LES BIBLIOTHÈQUES DES CONTENEURS — « le conteneur boite-a-outils-pdf utilise des bibliothèques JS : lesquelles ?
# Et pas seulement pour ce conteneur, pour le reste aussi. »
#
# D'où ça vient :
#   · donnees/conteneurs-bibliotheques.json, écrit par le lecteur root du serveur (outils/conteneurs/phare-versions-conteneurs,
#     toutes les six heures, et dans les deux minutes pour un conteneur recréé) : pour chaque conteneur, les paquets EXACTS
#     (npm installés, fichiers de verrouillage, composer, licences Nextcloud), les noms et versions lus dans les bandeaux de
#     licence du code (« /*! jQuery v3.7.1 »), et l'empreinte SHA-256 des fichiers JavaScript sans bandeau ;
#   · jsDelivr (data.jsdelivr.com/v1/lookup/hash) reconnaît ces empreintes : le fichier publié sur npm qui a exactement ce
#     contenu (paquet et version). Seule l'empreinte part, jamais le fichier. Réponses gardées (donnees/empreintes-js.json) ;
#   · OSV.dev (api.osv.dev) : les failles connues de chaque paquet à sa version (avis GitHub, FriendsOfPHP…), leur gravité et
#     la version qui les corrige ; le catalogue des failles exploitées (KEV, déjà lu par la veille) dit lesquelles le sont.
#     Seuls partent le nom et la version des paquets. Réponses gardées un jour (donnees/failles-bibliotheques.json).
# Une INFORMATION dans Sécurité › Conteneurs (aucune alerte) : le compte d'abord, l'alerte se décidera sur les vrais nombres.

$script:BIB_GRAVITES = @('critique', 'elevee', 'moyenne', 'faible', 'inconnue')

# Les correctifs publiés HORS du registre : l'avis npm dit « toutes les versions » faute de version corrigée sur npm, alors que
# l'éditeur la publie ailleurs. SheetJS (xlsx) ne publie plus sur npm depuis la 0.18.5 : ses versions corrigées sont sur
# cdn.sheetjs.com (la boîte à outils y prend la 0.20.3). Sans cette table, une version corrigée passerait pour vulnérable.
$script:CORRECTIONS_HORS_REGISTRE = @{
    'npm|xlsx' = @{ 'GHSA-4r6h-8v6p-xvw6' = '0.19.3'; 'CVE-2023-30533' = '0.19.3'; 'GHSA-5pgg-2g8v-p4x9' = '0.20.2'; 'CVE-2024-22363' = '0.20.2' }
}
$script:BIB_RANG = @{ critique = 0; elevee = 1; moyenne = 2; faible = 3; inconnue = 4; '' = 5 }

# Les noms lus dans les bandeaux de licence, ramenés au nom du paquet npm (le reste : en minuscules, espaces → tirets)
$script:BANDEAUX_NPM = @{
    'jquery ui' = 'jquery-ui'; 'jquery mousewheel' = 'jquery-mousewheel'; 'cropper.js' = 'cropperjs'; 'masonry' = 'masonry-layout'
    'evemitter' = 'ev-emitter'; 'getsize' = 'get-size'; 'matchesselector' = 'desandro-matches-selector'; 'rateit' = 'jquery.rateit'
    'tabler' = '@tabler/core'; 'photoswipe lightbox' = 'photoswipe'; 'sheetjs' = 'xlsx'; 'vue.js' = 'vue'; 'chartjs' = 'chart.js'
    'fullcalendar' = 'fullcalendar'; 'highlight.js' = 'highlight.js'; 'font awesome' = '@fortawesome/fontawesome-free'
    # les noms en « .js » qui sont ceux de leur paquet (les autres « x.js » sont des fichiers, écartés plus bas)
    'chart.js' = 'chart.js'; 'video.js' = 'video.js'; 'pdf.js' = 'pdfjs-dist'; 'three.js' = 'three'; 'moment.js' = 'moment'; 'require.js' = 'requirejs'
    'clipboard.js' = 'clipboard'; 'popper.js' = 'popper.js'; 'mark.js' = 'mark.js'; 'list.js' = 'list.js'; 'hammer.js' = 'hammerjs'; 'howler.js' = 'howler'
    'anime.js' = 'animejs'; 'd3.js' = 'd3'; 'sortable' = 'sortablejs'; 'sortable.js' = 'sortablejs'; 'socket.io' = 'socket.io-client'; 'swiper' = 'swiper'
    # (lot 177) « @license Angular v21.2.17 » : Angular 2 et plus, paquet @angular/core ; le paquet npm « angular » est AngularJS 1.x
    'angular' = '@angular/core'; 'angularjs' = 'angular'
}
$script:BANDEAUX_REJETES = @('@since', '@version', '@license', '@author', '@preserve', '@copyright', '@see', '@param', '@returns', '@module',
    'v', 'version', 'license', 'licence', 'copyright', 'build', 'release', 'released', 'author', 'the', 'this', 'see', 'based', 'mit',
    # (lot 177) « lodash 3.1.1 (Custom Build) » : le numéro est celui d'un MODULE lodash d'une seule fonction (lodash.debounce…),
    # pas de lodash entier — les failles de lodash (template, merge…) n'y sont pas. Lodash 4 entier n'écrit pas son numéro dans
    # son bandeau : un lodash daté par un bandeau n'est donc jamais sûr. Les lodash installés ou verrouillés restent comptés.
    'lodash')

# Une version : « 1.2.3 », « 1.2.3-beta.1 » — comparées nombre à nombre ; une préversion passe avant la version finale
function Compare-VersionLache {
    param([string]$A, [string]$B)
    $pa = ([string]$A).Trim().TrimStart('v', 'V') -split '-', 2; $pb = ([string]$B).Trim().TrimStart('v', 'V') -split '-', 2
    $na = @($pa[0] -split '[.+]'); $nb = @($pb[0] -split '[.+]')
    for ($i = 0; $i -lt [math]::Max($na.Count, $nb.Count); $i++) {
        $x = if ($i -lt $na.Count) { $na[$i] } else { '0' }; $y = if ($i -lt $nb.Count) { $nb[$i] } else { '0' }
        $lx = 0L; $ly = 0L
        if ([long]::TryParse($x, [ref]$lx) -and [long]::TryParse($y, [ref]$ly)) { if ($lx -ne $ly) { return $(if ($lx -lt $ly) { -1 } else { 1 }) } }
        else { $c = [string]::CompareOrdinal($x, $y); if ($c) { return [math]::Sign($c) } }
    }
    if ($pa.Count -gt 1 -and $pb.Count -eq 1) { return -1 }
    if ($pa.Count -eq 1 -and $pb.Count -gt 1) { return 1 }
    if ($pa.Count -gt 1) {
        # deux préversions : morceau par morceau, les nombres comme des nombres (« beta.2 » avant « beta.10 »)
        $xa = @($pa[1] -split '\.'); $xb = @($pb[1] -split '\.')
        for ($i = 0; $i -lt [math]::Max($xa.Count, $xb.Count); $i++) {
            if ($i -ge $xa.Count) { return -1 }; if ($i -ge $xb.Count) { return 1 }
            $lx = 0L; $ly = 0L
            if ([long]::TryParse($xa[$i], [ref]$lx) -and [long]::TryParse($xb[$i], [ref]$ly)) { if ($lx -ne $ly) { return $(if ($lx -lt $ly) { -1 } else { 1 }) } }
            else { $c = [string]::CompareOrdinal($xa[$i], $xb[$i]); if ($c) { return [math]::Sign($c) } }
        }
    }
    return 0
}

# Un nom de bandeau (« jQuery », « DOMPurify », « Cropper.js », « dd-draggable.ts ») → nom npm, ou '' s'il n'en est pas un
function ConvertTo-NomBibliotheque {
    param([string]$Brut)
    $b = ([string]$Brut).Trim().ToLowerInvariant() -replace '\s+', ' '
    if (-not $b) { return '' }
    if ($script:BANDEAUX_NPM.ContainsKey($b)) { return $script:BANDEAUX_NPM[$b] }
    if ($b -in $script:BANDEAUX_REJETES -or $b -match '\.(ts|tsx|js|jsx|mjs|cjs|vue|css|scss)$' -or $b -match '^\d') { return '' }
    $n = $b -replace ' ', '-'
    if ($n -notmatch '^(@[a-z0-9][\w.~-]{0,100}/)?[a-z0-9][\w.~-]{0,100}$') { return '' }
    return $n
}

# Le fichier du lecteur, contrôlé. $null s'il n'existe pas (lecteur pas encore installé, ou trop ancien pour les bibliothèques).
# Sinon { lu; erreur; parNom = @{ nom -> { id; lu; paquets = @(@{e;n;v;src;ch}); bandeaux = @(@{b;n;v;ch}); empreintes = @(@{h;t;ch});
# fichiers; duree; partiel; erreur } } }
function Read-BibliothequesConteneurs {
    param([Parameter(Mandatory)][string]$Chemin)
    Set-StrictMode -Off
    if (-not [IO.File]::Exists($Chemin)) { return $null }
    $r = [ordered]@{ lu = ''; erreur = ''; parNom = [ordered]@{} }
    $ch = { param($x) $t = [string]$x; if ($t.Length -gt 200) { $t = $t.Substring(0, 200) }; $t -replace '[\x00-\x1f\x7f]', '?' }
    # (lot 176) les outils livrés avec l'image Node (Yarn 1 dans /opt/yarn-v…, npm, corepack) ne sont pas l'application : jamais
    # lancés par elle. Écartés ici aussi, pour un lecteur plus ancien qui les lisait encore.
    $outil = { param($x) [string]$x -match '^/opt/yarn-v[\d.]+/|^/usr/(local/)?lib/node_modules/(npm|corepack|yarn)/' }
    try {
        $j = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -DateKind String -Depth 8 -ErrorAction Stop
        $r.lu = [string]$j.lu
        foreach ($c in @($j.conteneurs)) {
            $nom = [string]$c.nom
            if ($nom -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,79}$') { continue }
            $pq = [System.Collections.Generic.List[object]]::new()
            foreach ($p in @($c.paquets)) {
                $a = @($p); if ($a.Count -lt 5 -or (& $outil $a[4])) { continue }
                $e = [string]$a[0]; $n = [string]$a[1]; $v = [string]$a[2]
                if ($e -notin @('npm', 'Packagist') -or $n -notmatch '^(@[\w.~-]{1,101}/)?[\w.~-]{1,101}(/[\w.~-]{1,101})?$' -or $v -notmatch '^[0-9][0-9A-Za-z.+~-]{0,63}$') { continue }
                # (lot 177) une licence de Nextcloud cite aussi l'application elle-même (« files_pdfviewer 7.0.0-dev.0 ») : pas un paquet npm
                if ([string]$a[3] -eq 'licence' -and $v -match '-dev(\.|$)') { continue }
                $pq.Add([ordered]@{ e = $e; n = $n; v = $v; src = $(if ([string]$a[3] -in @('installe', 'verrou', 'composer', 'licence')) { [string]$a[3] } else { 'installe' }); ch = (& $ch $a[4]) })
            }
            $bd = [System.Collections.Generic.List[object]]::new()
            foreach ($p in @($c.bandeaux)) {
                $a = @($p); if ($a.Count -lt 3 -or (& $outil $a[2])) { continue }
                $n = ConvertTo-NomBibliotheque ([string]$a[0]); $v = [string]$a[1]
                if (-not $n -or $v -notmatch '^[0-9][0-9A-Za-z.+~-]{0,63}$') { continue }
                $bd.Add([ordered]@{ b = (& $ch $a[0]); n = $n; v = $v; ch = (& $ch $a[2]) })
            }
            $em = [System.Collections.Generic.List[object]]::new()
            foreach ($p in @($c.empreintes)) {
                $a = @($p); if ($a.Count -lt 3 -or [string]$a[0] -notmatch '^[0-9a-f]{64}$' -or (& $outil $a[2])) { continue }
                $em.Add([ordered]@{ h = [string]$a[0]; t = [long]$a[1]; ch = (& $ch $a[2]) })
            }
            $r.parNom[$nom] = [ordered]@{ id = $(if ([string]$c.id -match '^[0-9a-f]{6,64}$') { [string]$c.id } else { '' }); lu = [string]$c.lu
                paquets = $pq.ToArray(); bandeaux = $bd.ToArray(); empreintes = $em.ToArray()
                fichiers = [int]$c.fichiers; duree = [double]$c.duree; partiel = [bool]$c.partiel; erreur = (& $ch $c.erreur) }
        }
    }
    catch { $r.erreur = 'bibliothèques illisibles : ' + $_.Exception.Message }
    return $r
}

# Les caches (empreintes reconnues ; failles par paquet ; détail des failles) : fichiers de donnees/, relus au démarrage
function Read-CacheBibliotheques {
    param([Parameter(Mandatory)][string]$Chemin)
    Set-StrictMode -Off
    if (-not [IO.File]::Exists($Chemin)) { return @{} }
    try { $h = [IO.File]::ReadAllText($Chemin) | ConvertFrom-Json -AsHashtable -DateKind String -Depth 12; if ($h -is [hashtable]) { return $h } } catch {}
    return @{}
}
function Save-CacheBibliotheques {
    param([Parameter(Mandatory)][string]$Chemin, [Parameter(Mandatory)]$Cache)
    [IO.File]::WriteAllText("$Chemin.tmp", (ConvertTo-Json -InputObject $Cache -Depth 12 -Compress))
    [IO.File]::Move("$Chemin.tmp", $Chemin, $true)
}

# Ce qui reste à demander : les empreintes jamais vues (ou inconnues depuis plus de 60 jours) ; les paquets dont les failles n'ont
# pas été lues depuis un jour ; les failles dont on n'a pas le détail (ou plus vieux de 7 jours)
function Get-EmpreintesADemander {
    param($Lus, [hashtable]$Cache, [datetime]$Maintenant = (Get-Date), [int]$Max = 400)
    Set-StrictMode -Off
    $vu = [System.Collections.Generic.HashSet[string]]::new(); $out = [System.Collections.Generic.List[string]]::new()
    if (-not $Lus) { return @() }
    # d'abord, TOUS CONTENEURS CONFONDUS, les fichiers qui ont l'air d'une bibliothèque (« .min. », dossiers lib/vendor…), puis le
    # reste (souvent le code de l'application elle-même, que jsDelivr ne connaît pas)
    $tous = foreach ($c in @($Lus.parNom.Values)) { foreach ($e in @($c.empreintes)) { $e } }
    $tri = @($tous | Sort-Object @{ Expression = { if ($_.ch -match '(?i)(\.min\.|/(lib|libs|vendor|vendors|3rdparty|external|assets/js)/)') { 0 } else { 1 } } }, @{ Expression = { [string]$_.ch } })
    foreach ($e in $tri) {
        if (-not $vu.Add($e.h)) { continue }
        $x = $Cache[$e.h]
        if ($x) {
            # (lot 176) reconnue ET vérifiée (datable ou non) : rien à redemander ; reconnue sans vérification (avant le lot 176) : redemandée
            if ([string]$x[0] -and @($x).Count -ge 5 -and [string]$x[4]) { continue }
            if ([string]$x[0]) { $out.Add($e.h); if ($out.Count -ge $Max) { break }; continue }
            $le = [datetime]::MinValue; [void][datetime]::TryParse([string]$x[2], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$le)
            if (($Maintenant - $le).TotalDays -lt 60) { continue }
        }
        $out.Add($e.h); if ($out.Count -ge $Max) { break }
    }
    return $out.ToArray()
}

# Toutes les bibliothèques d'un conteneur, de toutes les sources : 'e|n|v' -> @{ e; n; v; src; ch; nb }. Les empreintes
# reconnues : un même fichier inchangé d'une version à l'autre est rendu à sa PREMIÈRE version — on garde, par paquet et par
# dossier, la plus haute de ses fichiers reconnus (le fichier principal change à chaque version).
function Get-BibliothequesDe {
    param($Conteneur, [hashtable]$Empreintes)
    Set-StrictMode -Off
    $libs = [ordered]@{}
    $ajout = { param($e, $n, $v, $src, $ch)
        $k = "$e|$n|$v"
        if ($libs.Contains($k)) { $libs[$k]['nb'] = [int]$libs[$k]['nb'] + 1 } else { $libs[$k] = [ordered]@{ e = $e; n = $n; v = $v; src = $src; ch = $ch; nb = 1 } } }
    foreach ($p in @($Conteneur.paquets)) { & $ajout $p.e $p.n $p.v $p.src $p.ch }
    foreach ($b in @($Conteneur.bandeaux)) { & $ajout 'npm' $b.n $b.v 'code' $b.ch }
    $parDossier = @{}
    foreach ($e in @($Conteneur.empreintes)) {
        $x = if ($Empreintes) { $Empreintes[$e.h] } else { $null }
        if (-not $x -or -not [string]$x[0]) { continue }
        # (lot 176) un fichier IDENTIQUE dans la dernière version publiée ne date rien (jsDelivr rend la première version qui le
        # contient : « quickjs-eval.js » de pdf.js passait pour la 6.1.200 dans une 6.4.299) : il ne compte pas
        if (@($x).Count -ge 5 -and [string]$x[4] -eq 'stable') { continue }
        $dos = ([string]$e.ch -replace '/[^/]*$', '') -replace '(?i)/(langs?|locales?|i18n|l10n|translations?|lang)(/.*)?$', ''
        $k = [string]$x[0] + '|' + $dos
        if (-not $parDossier.ContainsKey($k) -or (Compare-VersionLache ([string]$x[1]) $parDossier[$k].v) -gt 0) { $parDossier[$k] = @{ n = [string]$x[0]; v = [string]$x[1]; ch = [string]$e.ch } }
    }
    foreach ($k in @($parDossier.Keys | Sort-Object)) { $y = $parDossier[$k]; & $ajout 'npm' $y.n $y.v 'empreinte' $y.ch }
    return $libs
}

# Le détail d'une faille OSV ramené à l'essentiel : { r (résumé) ; g (gravité) ; a (alias : CVE, GHSA) ; fix = @{ 'e|n' = @(versions qui
# corrigent) } ; w (retirée) ; le }
function ConvertFrom-FailleOsv {
    param($V, [string]$Le = '')
    Set-StrictMode -Off
    $g = ''
    $sev = [string]$V.database_specific.severity
    if (-not $sev) { foreach ($a in @($V.affected)) { if ($a.database_specific.severity) { $sev = [string]$a.database_specific.severity; break }; if ($a.ecosystem_specific.severity) { $sev = [string]$a.ecosystem_specific.severity; break } } }
    switch -Regex ($sev) { '^(?i)critical' { $g = 'critique' } '^(?i)high' { $g = 'elevee' } '^(?i)(moderate|medium)' { $g = 'moyenne' } '^(?i)low' { $g = 'faible' } default { $g = 'inconnue' } }
    $fix = [ordered]@{}
    foreach ($a in @($V.affected)) {
        $k = [string]$a.package.ecosystem + '|' + ([string]$a.package.name).ToLowerInvariant()
        foreach ($rg in @($a.ranges)) { foreach ($ev in @($rg.events)) { if ($ev.fixed) { if (-not $fix.Contains($k)) { $fix[$k] = [System.Collections.Generic.List[string]]::new() }; if (-not $fix[$k].Contains([string]$ev.fixed)) { $fix[$k].Add([string]$ev.fixed) } } } }
    }
    $fx = [ordered]@{}; foreach ($k in $fix.Keys) { $fx[$k] = @($fix[$k]) }
    $r = ([string]$V.summary).Trim(); if (-not $r) { $r = (([string]$V.details) -split "`n")[0].Trim() }
    if ($r.Length -gt 220) { $r = $r.Substring(0, 217) + '…' }
    return [ordered]@{ r = $r; g = $g; a = @(@($V.aliases) | Where-Object { [string]$_ -match '^(CVE|GHSA)-' } | Select-Object -First 6); fix = $fx; w = [bool]$V.withdrawn; le = $Le }
}

# Les failles d'une bibliothèque, sans doublon (un même problème publié sous plusieurs identifiants : GHSA, PKSA, CVE…)
function Get-FaillesBibliotheque {
    param($Lib, [hashtable]$Osv, [System.Collections.Generic.HashSet[string]]$Kev)
    Set-StrictMode -Off
    $q = $Osv.parCle["$($Lib.e)|$($Lib.n)|$($Lib.v)"]
    if (-not $q) { return $null }   # pas encore demandé
    $groupes = [System.Collections.Generic.List[object]]::new(); $deQui = @{}
    foreach ($id in @($q.ids)) {
        $d = $Osv.details[[string]$id]
        if ($d -and $d.w) { continue }
        # (lot 177) « MAL-… » : un paquet npm MALVEILLANT qui a pris ce nom (typosquat). Il ne vaut que pour un paquet venu de npm
        # (installé, verrouillé, reconnu à son empreinte) ; un nom lu dans un bandeau ou une licence n'est pas un paquet npm.
        if ([string]$id -like 'MAL-*' -and [string]$Lib.src -in @('code', 'licence')) { continue }
        $cles = @([string]$id) + @($d.a | ForEach-Object { [string]$_ })
        $gr = $null; foreach ($c in $cles) { if ($deQui.ContainsKey($c)) { $gr = $deQui[$c]; break } }
        if (-not $gr) { $gr = [ordered]@{ ids = [System.Collections.Generic.List[string]]::new(); d = $null }; $groupes.Add($gr) }
        $gr.ids.Add([string]$id); foreach ($c in $cles) { $deQui[$c] = $gr }
        # le représentant : celui qui a une gravité, un avis GitHub de préférence
        if ($d -and (-not $gr.d -or ($gr.d.g -eq 'inconnue' -and $d.g -ne 'inconnue') -or ([string]$id -like 'GHSA-*' -and $d.g -ne 'inconnue' -and $gr.rep -notlike 'GHSA-*'))) { $gr.d = $d; $gr.rep = [string]$id }
        if (-not $gr.rep) { $gr.rep = [string]$id }
    }
    $cleFix = "$($Lib.e)|$(([string]$Lib.n).ToLowerInvariant())"
    $hors = $script:CORRECTIONS_HORS_REGISTRE[$cleFix]
    $out = foreach ($gr in $groupes) {
        $d = $gr.d
        $cves = @(@($gr.ids) + @(if ($d) { $d.a }) | Where-Object { [string]$_ -like 'CVE-*' } | Select-Object -Unique)
        $fixes = @(if ($d -and $d.fix -and $d.fix[$cleFix]) { @($d.fix[$cleFix]) })
        # un correctif publié hors du registre : la version installée l'a déjà → pas concernée ; sinon c'est la version à prendre
        if ($hors) {
            $fh = ''; foreach ($c in @(@($gr.ids) + $cves)) { if ($hors.ContainsKey([string]$c)) { $fh = [string]$hors[[string]$c]; break } }
            if ($fh) { if ((Compare-VersionLache $Lib.v $fh) -ge 0) { continue }; $fixes = @($fixes) + $fh }
        }
        $min = ''; foreach ($f in $fixes) { if ((Compare-VersionLache $f $Lib.v) -gt 0 -and (-not $min -or (Compare-VersionLache $f $min) -lt 0)) { $min = $f } }
        [ordered]@{ id = $gr.rep; autres = @($gr.ids | Where-Object { $_ -ne $gr.rep }); r = $(if ($d) { $d.r } else { '' }); g = $(if ($d) { $d.g } else { 'inconnue' })
            cve = $cves; kev = [bool](@($cves | Where-Object { $Kev -and $Kev.Contains([string]$_) }).Count); corr = $min }
    }
    # (la virgule : un tableau vide reste un tableau — « aucune faille » n'est pas « pas encore demandé », qui rend $null)
    return , @($out | Sort-Object @{ Expression = { -[int]$_.kev } }, @{ Expression = { $script:BIB_RANG[[string]$_.g] } }, @{ Expression = { [string]$_.id } })
}

# LE BILAN : par conteneur en marche, ses bibliothèques, celles qui ont une faille connue (la plus grave d'abord) et le compte.
# Rend { api = { lu; conteneurs = @(…) } (servi par /api/bibliotheques) ; resume = { … } (dans l'état, léger) }.
function Get-BilanBibliotheques {
    param($Lus, [hashtable]$Empreintes, [hashtable]$Osv, [System.Collections.Generic.HashSet[string]]$Kev, [string[]]$EnMarche = $null,
        [string]$OsvLu = '', [string]$OsvErreur = '', [string]$EmpErreur = '')
    Set-StrictMode -Off
    if (-not $Osv) { $Osv = @{} }; if (-not $Osv.parCle) { $Osv.parCle = @{} }; if (-not $Osv.details) { $Osv.details = @{} }
    $liste = [System.Collections.Generic.List[object]]::new()
    $res = [ordered]@{ lu = $(if ($Lus) { [string]$Lus.lu } else { '' }); installe = [bool]$Lus; erreur = $(if ($Lus) { [string]$Lus.erreur } else { '' })
        osvLu = $OsvLu; osvErreur = $OsvErreur; empErreur = $EmpErreur; n = 0; nf = 0; kev = 0; enAttente = 0; osvEnAttente = 0; parConteneur = [ordered]@{}; sig = '' }
    if ($Lus) {
        foreach ($nom in @($Lus.parNom.Keys | Sort-Object)) {
            if ($null -ne $EnMarche -and $nom -notin $EnMarche) { continue }
            $c = $Lus.parNom[$nom]
            $libs = Get-BibliothequesDe -Conteneur $c -Empreintes $Empreintes
            $attente = @($c.empreintes | Where-Object { -not $Empreintes -or -not $Empreintes.ContainsKey($_.h) }).Count
            $compte = [ordered]@{ critique = 0; elevee = 0; moyenne = 0; faible = 0; inconnue = 0 }
            $nonLues = 0; $kevC = 0
            # un paquet présent en plusieurs versions (les applications de Nextcloud ont chacune la leur) : UNE ligne, ses versions
            # touchées listées, ses failles sans doublon ; la correction est la plus haute demandée
            $parPaquet = [ordered]@{}
            foreach ($l in $libs.Values) {
                $f = Get-FaillesBibliotheque -Lib $l -Osv $Osv -Kev $Kev
                if ($null -eq $f) { $nonLues++; continue }
                if (-not $f.Count) { continue }
                $kp = "$($l.e)|$($l.n)"
                if (-not $parPaquet.Contains($kp)) { $parPaquet[$kp] = [ordered]@{ e = $l.e; n = $l.n; vs = [System.Collections.Generic.List[string]]::new(); src = $l.src; ch = $l.ch; nb = 0; f = [ordered]@{} } }
                $p = $parPaquet[$kp]
                $p.vs.Add([string]$l.v); $p['nb'] = [int]$p['nb'] + [int]$l.nb
                foreach ($x in @($f)) {
                    if (-not $p.f.Contains([string]$x.id)) { $p.f[[string]$x.id] = $x }
                    elseif ($x.corr -and (-not $p.f[[string]$x.id].corr -or (Compare-VersionLache $x.corr $p.f[[string]$x.id].corr) -gt 0)) { $p.f[[string]$x.id] = $x }
                }
            }
            $avec = [System.Collections.Generic.List[object]]::new()
            foreach ($p in $parPaquet.Values) {
                $f = @($p.f.Values | Sort-Object @{ Expression = { -[int]$_.kev } }, @{ Expression = { $script:BIB_RANG[[string]$_.g] } }, @{ Expression = { [string]$_.id } })
                $g = 'inconnue'; foreach ($x in $f) { if ($script:BIB_RANG[[string]$x.g] -lt $script:BIB_RANG[$g]) { $g = [string]$x.g } }
                $kevL = [bool](@($f | Where-Object { $_.kev }).Count); if ($kevL) { $kevC++ }
                # la version qui corrige TOUTES les failles connues : la plus haute des corrections ; « sans correctif » si l'une n'en a pas
                $corr = ''; $sans = $false; foreach ($x in $f) { if (-not $x.corr) { $sans = $true } elseif (-not $corr -or (Compare-VersionLache $x.corr $corr) -gt 0) { $corr = $x.corr } }
                # ses versions, de la plus ancienne à la plus récente (tri par insertion : quelques versions au plus)
                $tv = [System.Collections.Generic.List[string]]::new()
                foreach ($x in $p.vs) { if ($tv.Contains($x)) { continue }; $i = 0; while ($i -lt $tv.Count -and (Compare-VersionLache $tv[$i] $x) -le 0) { $i++ }; $tv.Insert($i, $x) }
                $vs = $tv.ToArray()
                $compte[$g]++
                $avec.Add([ordered]@{ e = $p.e; n = $p.n; v = $vs[0]; vs = $vs; src = $p.src; ch = $p.ch; nb = $p.nb; g = $g; kev = $kevL; corr = $corr; sansCorr = $sans; f = $f })
            }
            $tri = @($avec | Sort-Object @{ Expression = { -[int]$_.kev } }, @{ Expression = { $script:BIB_RANG[[string]$_.g] } }, @{ Expression = { [string]$_.n } })
            $nNpm = @($libs.Values | Where-Object { $_.e -eq 'npm' }).Count
            $gMax = ''; foreach ($k in $script:BIB_GRAVITES) { if ($compte[$k]) { $gMax = $k; break } }
            $liste.Add([ordered]@{ nom = $nom; lu = [string]$c.lu; partiel = [bool]$c.partiel; erreur = [string]$c.erreur
                n = $libs.Count; nNpm = $nNpm; nPhp = $libs.Count - $nNpm; nf = $tri.Count; g = $gMax; kev = $kevC; compte = $compte
                enAttente = $attente; osvEnAttente = $nonLues; failles = $tri
                libs = @($libs.Values | Sort-Object @{ Expression = { [string]$_.e } }, @{ Expression = { [string]$_.n } }, @{ Expression = { [string]$_.v } } | ForEach-Object { , @($_.e, $_.n, $_.v, $_.src, $_.ch, $_.nb) }) })
            $res.n += $libs.Count; $res.nf += $tri.Count; $res.kev += $kevC; $res.enAttente += $attente; $res.osvEnAttente += $nonLues
            $res.parConteneur[$nom] = [ordered]@{ n = $libs.Count; nf = $tri.Count; g = $gMax; kev = $kevC; compte = $compte; partiel = [bool]$c.partiel; erreur = [string]$c.erreur }
        }
    }
    # l'empreinte du bilan : la page ne recharge la liste détaillée que si elle a changé
    $res.sig = [string](@($liste | ForEach-Object { "$($_.nom):$($_.n):$($_.nf):$($_.enAttente):$($_.osvEnAttente):$($_.g):$($_.kev)" }) -join '|') + "|$($res.lu)|$OsvLu"
    $res.sig = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($res.sig))).Substring(0, 16).ToLowerInvariant()
    return [ordered]@{ api = [ordered]@{ lu = $res.lu; sig = $res.sig; osvLu = $OsvLu; conteneurs = $liste.ToArray() }; resume = $res }
}

# Ce qu'il faut demander à OSV : les paquets jamais demandés ou demandés il y a plus d'un jour ; les failles sans détail (ou vieux de 7 jours)
function Get-RequetesOsv {
    param($Lus, [hashtable]$Empreintes, [hashtable]$Osv, [datetime]$Maintenant = (Get-Date), [string[]]$EnMarche = $null)
    Set-StrictMode -Off
    $cles = [System.Collections.Generic.HashSet[string]]::new()
    if ($Lus) {
        foreach ($nom in @($Lus.parNom.Keys)) {
            if ($null -ne $EnMarche -and $nom -notin $EnMarche) { continue }
            foreach ($l in (Get-BibliothequesDe -Conteneur $Lus.parNom[$nom] -Empreintes $Empreintes).Values) { [void]$cles.Add("$($l.e)|$($l.n)|$($l.v)") }
        }
    }
    $vieux = { param($le, $jours) $d = [datetime]::MinValue; -not [datetime]::TryParse([string]$le, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$d) -or ($Maintenant - $d).TotalDays -ge $jours }
    $aDemander = @(foreach ($k in $cles) { $q = if ($Osv -and $Osv.parCle) { $Osv.parCle[$k] } else { $null }; if (-not $q -or (& $vieux $q.le 1)) { $k } })
    $ids = [System.Collections.Generic.HashSet[string]]::new()
    if ($Osv -and $Osv.parCle) { foreach ($k in $cles) { $q = $Osv.parCle[$k]; if ($q) { foreach ($i in @($q.ids)) { $d = if ($Osv.details) { $Osv.details[[string]$i] } else { $null }; if (-not $d -or (& $vieux $d.le 7)) { [void]$ids.Add([string]$i) } } } } }
    return [ordered]@{ cles = @($aDemander | Sort-Object); ids = @($ids | Sort-Object); total = $cles.Count }
}

# Ce que les ouvriers ont rapporté, versé dans les caches
function Merge-EmpreintesJs {
    param([hashtable]$Cache, $Res, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    # une entrée : @(paquet, version, quand, fichier dans le paquet, vérification) — vérification : « stable » (identique dans la
    # dernière version : ne date rien), « change » (différent dans la dernière : la version tient), « derniere » (c'est la dernière)
    $n = 0
    if ($Res) { foreach ($h in @($Res.Keys)) { $x = @($Res[$h]); $Cache[[string]$h] = @([string]$x[0], [string]$x[1], $Maintenant.ToString('o'), [string]$x[2], [string]$x[3]); $n++ } }
    return $n
}
function Merge-FaillesOsv {
    param([hashtable]$Cache, $Res, [datetime]$Maintenant = (Get-Date))
    Set-StrictMode -Off
    if (-not $Cache.parCle) { $Cache.parCle = @{} }; if (-not $Cache.details) { $Cache.details = @{} }
    $le = $Maintenant.ToString('o')
    if ($Res.parCle) { foreach ($k in @($Res.parCle.Keys)) { $Cache.parCle[[string]$k] = @{ ids = @($Res.parCle[$k]); le = $le } } }
    if ($Res.details) { foreach ($id in @($Res.details.Keys)) { $Cache.details[[string]$id] = ConvertFrom-FailleOsv -V $Res.details[$id] -Le $le } }
    if (-not $Res.erreur) { $Cache.lu = $le }
}

# OUVRIER DE FOND : jsDelivr reconnaît des empreintes. Rend @{ res = @{ sha -> @(nom, version, fichier, vérification) ('' si
# inconnu) } ; erreur }. Une erreur (réseau, limite) arrête le tour : ce qui n'a pas été demandé le sera au suivant.
# (lot 176) jsDelivr rend la PREMIÈRE version qui contient ce fichier ; un fichier resté identique (traduction, petit module
# annexe) daterait donc la bibliothèque à tort. Chaque fichier reconnu est comparé à celui de la dernière version publiée du
# paquet (liste des fichiers et de leurs empreintes, data.jsdelivr.com/v1/packages/npm/<nom>@<version>?structure=flat).
$script:TravailEmpreintesJs = {
    param($Empreintes, $PauseMs = 120)
    Set-StrictMode -Off
    $res = @{}; $erreur = ''
    $h = [System.Net.Http.HttpClient]::new(); $h.Timeout = [TimeSpan]::FromSeconds(30)
    $h.DefaultRequestHeaders.UserAgent.ParseAdd('Phare-supervision/1.0')
    $dernieres = @{}; $listes = @{}
    $lire = { param($u) $r = $h.GetAsync($u).GetAwaiter().GetResult(); if (-not $r.IsSuccessStatusCode) { throw "HTTP $([int]$r.StatusCode)" }; $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json -Depth 8 }
    try {
        foreach ($e in @($Empreintes)) {
            if ([string]$e -notmatch '^[0-9a-f]{64}$') { continue }
            try {
                $r = $h.GetAsync('https://data.jsdelivr.com/v1/lookup/hash/' + $e).GetAwaiter().GetResult()
                if ([int]$r.StatusCode -eq 404) { $res[$e] = @('', '', '', '') }
                elseif ($r.IsSuccessStatusCode) {
                    $j = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
                    # « npm » seulement : « gh » désigne un dépôt GitHub (souvent l'application elle-même), pas une bibliothèque publiée
                    if ([string]$j.type -eq 'npm' -and [string]$j.name -match '^(@[\w.~-]{1,101}/)?[\w.~-]{1,101}$' -and [string]$j.version -match '^[0-9][0-9A-Za-z.+~-]{0,63}$') {
                        $nom = [string]$j.name; $ver = [string]$j.version; $fic = [string]$j.file; $verif = ''
                        try {
                            if (-not $dernieres.ContainsKey($nom)) { $dernieres[$nom] = [string](& $lire ('https://data.jsdelivr.com/v1/packages/npm/' + $nom)).tags.latest }
                            $der = $dernieres[$nom]
                            if ($der -and $der -eq $ver) { $verif = 'derniere' }
                            elseif ($der -and $fic) {
                                $k = "$nom@$der"
                                if (-not $listes.ContainsKey($k)) {
                                    $l = @{}; foreach ($f in @((& $lire ('https://data.jsdelivr.com/v1/packages/npm/' + $k + '?structure=flat')).files)) { $l[[string]$f.name] = [string]$f.hash }
                                    $listes[$k] = $l
                                }
                                # même fichier, même empreinte (base64 du SHA-256) dans la dernière version : il ne date rien
                                $b64 = [Convert]::ToBase64String([Convert]::FromHexString($e))
                                $verif = if ($listes[$k][$fic] -eq $b64) { 'stable' } else { 'change' }
                            }
                        } catch { $verif = '' }   # vérification impossible ce tour-ci : redemandée au suivant
                        $res[$e] = @($nom, $ver, $fic, $verif)
                    }
                    else { $res[$e] = @('', '', '', '') }
                }
                else { $erreur = "jsDelivr : HTTP $([int]$r.StatusCode)"; break }
            }
            catch { $erreur = 'jsDelivr : ' + $_.Exception.GetBaseException().Message; break }
            if ($PauseMs -gt 0) { Start-Sleep -Milliseconds $PauseMs }
        }
    }
    finally { $h.Dispose() }
    return @{ res = $res; erreur = $erreur }
}

# OUVRIER DE FOND : OSV.dev. Les failles de chaque paquet ('e|n|v'), puis le détail de celles qu'on n'a pas.
# Rend @{ parCle = @{ cle -> @(ids) } ; details = @{ id -> objet OSV brut (champs utiles) } ; erreur }.
$script:TravailFaillesOsv = {
    param($Cles, $IdsConnusADetailler, $MaxDetails = 300)
    Set-StrictMode -Off
    $parCle = @{}; $details = @{}; $erreur = ''
    $h = [System.Net.Http.HttpClient]::new(); $h.Timeout = [TimeSpan]::FromSeconds(60)
    $h.DefaultRequestHeaders.UserAgent.ParseAdd('Phare-supervision/1.0')
    $aDetailler = [System.Collections.Generic.HashSet[string]]::new(); foreach ($i in @($IdsConnusADetailler)) { [void]$aDetailler.Add([string]$i) }
    try {
        $cl = @($Cles)
        for ($i = 0; $i -lt $cl.Count; $i += 500) {
            $lot = @($cl[$i..([math]::Min($i + 499, $cl.Count - 1))])
            $q = @(foreach ($k in $lot) { $m = ([string]$k) -split '\|', 3; [ordered]@{ package = [ordered]@{ ecosystem = $m[0]; name = $m[1] }; version = $m[2] } })
            try {
                $corps = [System.Net.Http.StringContent]::new((ConvertTo-Json -InputObject ([ordered]@{ queries = $q }) -Depth 5 -Compress), [Text.Encoding]::UTF8, 'application/json')
                $r = $h.PostAsync('https://api.osv.dev/v1/querybatch', $corps).GetAwaiter().GetResult()
                if (-not $r.IsSuccessStatusCode) { $erreur = "OSV : HTTP $([int]$r.StatusCode)"; break }
                $j = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json -Depth 10
                $rs = @($j.results)
                for ($k = 0; $k -lt $lot.Count -and $k -lt $rs.Count; $k++) {
                    $ids = @(@($rs[$k].vulns) | ForEach-Object { [string]$_.id } | Where-Object { $_ -match '^[A-Za-z0-9][\w.:-]{2,60}$' })
                    $parCle[[string]$lot[$k]] = $ids
                    foreach ($x in $ids) { [void]$aDetailler.Add($x) }
                }
            }
            catch { $erreur = 'OSV : ' + $_.Exception.GetBaseException().Message; break }
        }
        $n = 0
        foreach ($id in $aDetailler) {
            if ($n -ge $MaxDetails) { break }
            try {
                $r = $h.GetAsync('https://api.osv.dev/v1/vulns/' + [uri]::EscapeDataString($id)).GetAwaiter().GetResult()
                $n++
                if ([int]$r.StatusCode -eq 404) { continue }
                if (-not $r.IsSuccessStatusCode) { $erreur = "OSV (détail) : HTTP $([int]$r.StatusCode)"; break }
                $v = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json -Depth 20
                $details[$id] = [ordered]@{ summary = [string]$v.summary; details = $(if ($v.details) { ([string]$v.details).Substring(0, [math]::Min(400, ([string]$v.details).Length)) } else { '' })
                    aliases = @($v.aliases); withdrawn = [string]$v.withdrawn; database_specific = $v.database_specific
                    affected = @(foreach ($a in @($v.affected)) { [ordered]@{ package = $a.package; ranges = $a.ranges; database_specific = $a.database_specific; ecosystem_specific = $a.ecosystem_specific } }) }
            }
            catch { $erreur = 'OSV (détail) : ' + $_.Exception.GetBaseException().Message; break }
            Start-Sleep -Milliseconds 40
        }
    }
    finally { $h.Dispose() }
    return @{ parCle = $parCle; details = $details; erreur = $erreur }
}
