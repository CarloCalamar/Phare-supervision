# VmGlpi.ps1 — (ADRIA, modification locale) les machines virtuelles de chaque hyperviseur, d'après GLPI.
#
# L'agent GLPI installé sur un hôte Hyper-V inventorie ses machines virtuelles (onglet « Virtualisation » de la fiche
# ordinateur, ComputerVirtualMachine). Phare range une VM sous son hyperviseur quand ils partagent UNE prise de switch ;
# à l'ADRIA, les hôtes répartissent le trafic des VM sur deux cartes (et deux membres de l'IRF) : la prise ne dit pas
# l'hôte. GLPI, si. Après chaque lecture de l'inventaire GLPI, Phare demande ici la liste des VM des machines classées
# « Hyperviseur » (lecture seule, le même compte API que l'inventaire) et la rattache aux machines du même nom.
function Get-VmHyperviseursGlpi {
    param($P, [hashtable]$Ids, [string]$CaChemin)
    Set-StrictMode -Off
    $res = @{}
    if (-not $P -or -not $P.url -or -not $P.appToken -or -not $P.userToken -or -not $Ids -or -not $Ids.Count) { return $res }
    $base = ([string]$P.url).Trim().TrimEnd('/'); if ($base -notmatch '(?i)apirest\.php$') { $base += '/apirest.php' }
    $gest = [System.Net.Http.HttpClientHandler]::new()
    if ($CaChemin -and [IO.File]::Exists($CaChemin)) { $gest.ServerCertificateCustomValidationCallback = [PhareTls]::Validateur([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CaChemin)) }
    $h = [System.Net.Http.HttpClient]::new($gest); $h.Timeout = [TimeSpan]::FromSeconds(15)
    $jeton = $null
    $appel = {
        param($chemin)
        $rq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, "$base/$chemin")
        [void]$rq.Headers.TryAddWithoutValidation('App-Token', [string]$P.appToken)
        if ($jeton) { [void]$rq.Headers.TryAddWithoutValidation('Session-Token', $jeton) } else { [void]$rq.Headers.TryAddWithoutValidation('Authorization', "user_token $($P.userToken)") }
        $r = $h.SendAsync($rq).GetAwaiter().GetResult()
        $t = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if (-not $r.IsSuccessStatusCode) { throw "GLPI HTTP $([int]$r.StatusCode)" }
        if ($t) { $t | ConvertFrom-Json }
    }
    try {
        $jeton = [string](& $appel 'initSession').session_token
        foreach ($ip in @($Ids.Keys)) {
            try {
                $vms = @(& $appel "Computer/$($Ids[$ip])/ComputerVirtualMachine")
                $res[$ip] = @($vms | Where-Object { $_ -and $_.name } | ForEach-Object { [ordered]@{ nom = [string]$_.name; etat = [int]$_.virtualmachinestates_id; vcpu = $_.vcpu; ramMo = $_.ram } })
            } catch { }
        }
    }
    finally { if ($jeton) { try { [void](& $appel 'killSession') } catch {} }; $h.Dispose() }
    return $res
}

# Les cartes réseau d'un serveur, d'après GLPI (NetworkPort de sa fiche) : leur nom et leur MAC, sans les cartes
# virtuelles (vEthernet Hyper-V, VMware…) — Phare les place chacune à sa prise (Phare.ps1, après Update-Branchements).
function Get-CartesGlpi {
    param($P, [hashtable]$Ids, [string]$CaChemin)
    Set-StrictMode -Off
    $res = @{}
    if (-not $P -or -not $P.url -or -not $P.appToken -or -not $P.userToken -or -not $Ids -or -not $Ids.Count) { return $res }
    $base = ([string]$P.url).Trim().TrimEnd('/'); if ($base -notmatch '(?i)apirest\.php$') { $base += '/apirest.php' }
    $gest = [System.Net.Http.HttpClientHandler]::new()
    if ($CaChemin -and [IO.File]::Exists($CaChemin)) { $gest.ServerCertificateCustomValidationCallback = [PhareTls]::Validateur([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CaChemin)) }
    $h = [System.Net.Http.HttpClient]::new($gest); $h.Timeout = [TimeSpan]::FromSeconds(15)
    $jeton = $null
    $appel = {
        param($chemin)
        $rq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, "$base/$chemin")
        [void]$rq.Headers.TryAddWithoutValidation('App-Token', [string]$P.appToken)
        if ($jeton) { [void]$rq.Headers.TryAddWithoutValidation('Session-Token', $jeton) } else { [void]$rq.Headers.TryAddWithoutValidation('Authorization', "user_token $($P.userToken)") }
        $r = $h.SendAsync($rq).GetAwaiter().GetResult()
        $t = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if (-not $r.IsSuccessStatusCode) { throw "GLPI HTTP $([int]$r.StatusCode)" }
        if ($t) { $t | ConvertFrom-Json }
    }
    $vm = '^(00:0c:29|00:50:56|00:05:69|00:1c:14|00:15:5d|52:54:00|00:16:3e|08:00:27|00:1c:42)'
    try {
        $jeton = [string](& $appel 'initSession').session_token
        foreach ($ip in @($Ids.Keys)) {
            try {
                $vus = @{}
                $res[$ip] = @(@(& $appel "Computer/$($Ids[$ip])/NetworkPort?range=0-200") | ForEach-Object {
                        $m = ([string]$_.mac).ToLowerInvariant().Replace('-', ':')
                        if ($m.Length -eq 17 -and $m -ne '00:00:00:00:00:00' -and $m -notmatch $vm -and -not $vus.ContainsKey($m)) { $vus[$m] = $true; [ordered]@{ nom = [string]$_.name; mac = $m } }
                    })
            } catch { }
        }
    }
    finally { if ($jeton) { try { [void](& $appel 'killSession') } catch {} }; $h.Dispose() }
    return $res
}
