# Phare : envoie à Phare les impressions de ce serveur d'impression (ADRIA, modification locale, 16/12/2026)
#
# Posé par Installer-Phare-Impressions.ps1 : la tâche planifiée « Phare - impressions » le lance toutes les 15 minutes sous
# le compte SYSTEM. Il LIT le journal Microsoft-Windows-PrintService/Operational (lecture seule ; l'installeur l'a activé) :
# chaque impression terminée y est un événement 307. Il envoie à Phare, en HTTPS et avec le jeton de phare-taches-jeton.txt
# (le même que pour les tâches planifiées), les impressions nouvelles depuis le dernier envoi accepté.
#
# Par impression, il n'envoie QUE : le numéro de l'événement, sa date, le compte de la personne, la file et le nombre de
# pages. Ni le titre du document, ni le poste, ni la taille. Phare n'en garde que le cumul par jour, par file et par
# personne. Il envoie aussi la liste des files de ce serveur et l'adresse IPv4 de leur imprimante (pour les rattacher à la
# bonne fiche dans Phare).
#
# Le numéro du dernier événement accepté par Phare est noté dans phare-impressions-etat.txt : un envoi qui échoue est rejoué
# au passage suivant, sans rien compter deux fois. Le dernier passage se lit dans phare-impressions-dernier.txt.
# Pour voir ce qui partirait sans rien envoyer :  powershell -ExecutionPolicy Bypass -File Phare-Impressions.ps1 -Essai
# Compatible Windows PowerShell 4.0 (Windows Server 2012 R2) et suivants.
#Requires -Version 4.0
[CmdletBinding()]
param(
    [string]$Phare = 'https://phare.exemple.local',
    [string]$Dossier = $PSScriptRoot,
    [switch]$Essai
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell 4 et 5 : $PSScriptRoot est VIDE dans les valeurs par défaut des paramètres (16/12, « Impossible de lier
# l'argument au paramètre Path, car il s'agit d'une chaîne vide » sur SRV-IMPRESSION) — le dossier du script, pris ici
if (-not $Dossier) { $Dossier = Split-Path -Parent $MyInvocation.MyCommand.Path }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy   # adresse interne : jamais par un mandataire
$journalNom = 'Microsoft-Windows-PrintService/Operational'
$parEnvoi = 5000   # au plus par passage : la suite part au passage suivant

function Write-Resultat {
    param([string]$Texte, [switch]$Echec)
    $ligne = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $(if ($Echec) { 'ÉCHEC' } else { 'OK' }) + '  ' + $Texte
    if (-not $Essai) {
        try { [IO.File]::WriteAllText((Join-Path $Dossier 'phare-impressions-dernier.txt'), $ligne + "`r`n", (New-Object System.Text.UTF8Encoding $true)) } catch {}
    }
    Write-Output $ligne
}

# L'adresse IPv4 d'une imprimante, d'après l'hôte de son port (« 192.0.2.200 », « IP_192.0.2.200 », un nom DNS) ; '' sinon.
function Get-Ipv4Imprimante([string]$Hote) {
    $h = ([string]$Hote).Trim()
    if (-not $h) { return '' }
    $a = $null
    if ([System.Net.IPAddress]::TryParse($h, [ref]$a) -and $a.AddressFamily -eq 'InterNetwork') { return $a.ToString() }
    if ($h -match '(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})') {
        if ([System.Net.IPAddress]::TryParse($Matches[1], [ref]$a)) { return $a.ToString() }
    }
    if ($h -match '^[A-Za-z0-9][A-Za-z0-9.-]*$' -and $h -notmatch '^WSD-') {   # un port WSD n'a pas d'adresse à résoudre
        try { $r = @([System.Net.Dns]::GetHostAddresses($h) | Where-Object { $_.AddressFamily -eq 'InterNetwork' }); if ($r.Count) { return $r[0].ToString() } } catch {}
    }
    return ''
}

try {
    # ---- le jeton (le même que celui des tâches planifiées)
    $jeton = ''
    foreach ($n in 'phare-taches-jeton.txt', 'phare-impressions-jeton.txt') {
        $c = Join-Path $Dossier $n
        if (Test-Path -LiteralPath $c) { $jeton = ([IO.File]::ReadAllText($c)).Trim(); break }
    }
    if ($jeton.Length -lt 32 -and -not $Essai) { throw "le jeton manque ou est trop court : phare-taches-jeton.txt, à côté de ce script" }

    # ---- le journal des impressions
    $log = Get-WinEvent -ListLog $journalNom -ErrorAction Stop
    if (-not $log.IsEnabled) { throw "le journal $journalNom est désactivé : relancer Installer-Phare-Impressions.ps1, qui l'active" }

    # ---- d'où repartir : le dernier événement accepté par Phare
    $cheminEtat = Join-Path $Dossier 'phare-impressions-etat.txt'
    $dernier = [int64]0
    if (Test-Path -LiteralPath $cheminEtat) { $t = ([IO.File]::ReadAllText($cheminEtat)).Trim(); if ($t -match '^\d{1,18}$') { $dernier = [int64]$t } }
    # le plus récent du journal : s'il est plus petit que le nôtre, le journal a été vidé, les numéros sont repartis de 1
    $plusRecent = [int64]0
    try { $e0 = @(Get-WinEvent -LogName $journalNom -MaxEvents 1 -ErrorAction Stop); if ($e0.Count) { $plusRecent = [int64]$e0[0].RecordId } } catch {}
    $reprise = $false
    if ($dernier -gt $plusRecent) { $dernier = [int64]0; $reprise = $true }

    # ---- les impressions terminées (307) après ce numéro, les plus anciennes d'abord
    $evts = @()
    try { $evts = @(Get-WinEvent -LogName $journalNom -FilterXPath "*[System[(EventID=307) and (EventRecordID>$dernier)]]" -Oldest -MaxEvents $parEnvoi -ErrorAction Stop) }
    catch { if ([string]$_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw } }
    $travaux = New-Object 'System.Collections.Generic.List[object]'
    foreach ($e in $evts) {
        # Param1 n° du travail, Param2 document (NON envoyé), Param3 personne, Param4 poste (non envoyé), Param5 file,
        # Param6 port, Param7 taille, Param8 pages
        $pr = @($e.Properties)
        if ($pr.Count -lt 8) { continue }
        $n = 0; $null = [int]::TryParse([string]$pr[7].Value, [ref]$n)
        $travaux.Add([ordered]@{ id = [int64]$e.RecordId; t = $e.TimeCreated.ToString('yyyy-MM-ddTHH:mm:ss'); u = [string]$pr[2].Value; f = [string]$pr[4].Value; n = $n })
    }

    # ---- les files de ce serveur et l'adresse de leur imprimante
    $files = New-Object 'System.Collections.Generic.List[object]'
    if (Get-Command Get-Printer -ErrorAction SilentlyContinue) {
        $ports = @{}
        foreach ($p in @(Get-PrinterPort -ErrorAction SilentlyContinue)) { $ports[[string]$p.Name] = $p }
        foreach ($imp in @(Get-Printer -ErrorAction Stop)) {
            $portN = [string]$imp.PortName; $hote = ''
            if ($ports.ContainsKey($portN) -and $ports[$portN].PSObject.Properties['PrinterHostAddress']) { $hote = [string]$ports[$portN].PrinterHostAddress }
            if (-not $hote) { $hote = $portN }
            $files.Add([ordered]@{ nom = [string]$imp.Name; ip = (Get-Ipv4Imprimante $hote); port = $portN; partage = [string]$imp.ShareName })
        }
    }

    # ---- l'envoi, en JSON compact
    $journalInfo = [ordered]@{ taille = [int64]$log.MaximumSizeInBytes; nombre = [int64]$log.RecordCount; plusAncien = '' }
    $corps = ConvertTo-Json -Compress -Depth 4 -InputObject ([ordered]@{
            serveur = $env:COMPUTERNAME; genere = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss'); reprise = $reprise
            journal = $journalInfo; files = $files.ToArray(); travaux = $travaux.ToArray()
        })
    $octets = [Text.Encoding]::UTF8.GetBytes($corps)
    $pages = 0; foreach ($t in $travaux) { $pages += [int]$t.n }
    $bilan = "$($travaux.Count) impression(s) nouvelle(s), $pages page(s), $($files.Count) file(s)" + $(if ($reprise) { ' (journal vidé : reprise au début)' } else { '' }) + " ($([math]::Round($octets.Length / 1024)) Ko)"
    if ($travaux.Count -ge $parEnvoi) { $bilan += ' ; il en reste, la suite part au prochain passage' }
    if ($Essai) {
        Write-Resultat "$bilan : essai, rien n'est envoyé"
        $files | ForEach-Object { New-Object psobject -Property $_ } | Format-Table nom, ip, port, partage -AutoSize | Out-String -Width 200 | Write-Output
        $travaux | Group-Object { $_.u + ' | ' + $_.f } | ForEach-Object { New-Object psobject -Property ([ordered]@{ 'personne | file' = $_.Name; impressions = $_.Count; pages = (($_.Group | ForEach-Object { [int]$_.n }) | Measure-Object -Sum).Sum }) } |
            Sort-Object pages -Descending | Format-Table -AutoSize | Out-String -Width 200 | Write-Output
        exit 0
    }

    try {
        $rep = Invoke-WebRequest -Uri ($Phare.TrimEnd('/') + '/api/impressions') -Method Post -Body $octets -ContentType 'application/json; charset=utf-8' -Headers @{ 'X-Phare-Jeton' = $jeton } -TimeoutSec 60 -UseBasicParsing
        $r = $rep.Content | ConvertFrom-Json
    }
    catch {
        $motif = [string]$_.Exception.Message
        $reponse = $null; try { $reponse = $_.Exception.Response } catch {}
        if ($reponse) {
            $code = [int]$reponse.StatusCode
            $detail = ''
            try {
                $flux = $reponse.GetResponseStream(); try { $flux.Position = 0 } catch {}
                $lecteur = New-Object IO.StreamReader ($flux); $texte = $lecteur.ReadToEnd(); $lecteur.Dispose()
                $detail = [string](($texte | ConvertFrom-Json).erreur)
            } catch {}
            $motif = "Phare a répondu $code"
            if ($detail) { $motif += " ($detail)" }
            if ($code -eq 404) { $motif += " : la réception n'est pas activée dans Phare (ou Phare n'est pas à jour)" }
            elseif ($code -eq 403) { $motif += " : le jeton ou l'adresse de ce serveur n'est pas celui que Phare attend" }
        }
        elseif ($motif -match 'SSL|TLS|certificat|trust|approbation') { $motif += " (ce serveur ne reconnaît pas le certificat de Phare : l'autorité de certification du domaine doit être dans les autorités racines de confiance de l'ordinateur)" }
        throw "$bilan, mais $motif"
    }
    # le numéro retenu par Phare : c'est d'où repartira le prochain passage
    if ([string]$r.dernierId -match '^\d{1,18}$') { [IO.File]::WriteAllText($cheminEtat, [string]$r.dernierId) }
    Write-Resultat "$bilan envoyées à Phare ($([int]$r.comptes) comptée(s), $([int]$r.ignores) déjà reçue(s), pour $($r.adresse))"
    exit 0
}
catch {
    Write-Resultat -Echec ([string]$_.Exception.Message)
    exit 1
}
