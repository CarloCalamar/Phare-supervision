# Phare : envoie à Phare les tâches planifiées de ce serveur (ADRIA, modification locale, 07/12/2026)
#
# Posé par Installer-Phare-Taches-Serveur.ps1 : la tâche planifiée « Phare - tâches planifiées » le lance toutes les
# 15 minutes sous le compte SYSTEM. Il LIT le Planificateur de tâches (lecture seule) — sans les tâches de Windows
# (dossier \Microsoft\) ni les tâches de mise à jour des navigateurs — et envoie la liste à Phare en HTTPS, avec le jeton
# de phare-taches-jeton.txt. Phare n'a aucun droit sur ce serveur : il ne reçoit que ce qu'on lui envoie, et le range
# sous l'adresse de ce serveur.
#
# Par tâche : nom, dossier, état, description, auteur, compte, ce qu'elle lance, quand, dernière et prochaine exécution,
# code de fin, exécutions manquées. Dans la ligne de commande, ce qui suit « password », « /p », « pwd »… est masqué.
#
# Le dernier passage se lit dans phare-taches-dernier.txt, à côté de ce script (et dans le code de retour de la tâche).
# Pour voir ce qui partirait sans rien envoyer :  powershell -ExecutionPolicy Bypass -File Phare-Taches-Serveur.ps1 -Essai
# Compatible Windows PowerShell 4.0 (Windows Server 2012 R2) et suivants.
#Requires -Version 4.0
[CmdletBinding()]
param(
    [string]$Phare = 'https://phare.exemple.local',
    [string]$Dossier = $PSScriptRoot,
    [switch]$Essai
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell 4 et 5 : $PSScriptRoot est VIDE dans les valeurs par défaut des paramètres (vu le 16/12 sur SRV-IMPRESSION avec
# l'envoi des impressions, même écriture) — le dossier du script, pris ici
if (-not $Dossier) { $Dossier = Split-Path -Parent $MyInvocation.MyCommand.Path }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy   # adresse interne : jamais par un mandataire

# les tâches de maintenance des navigateurs et de Windows hors du dossier \Microsoft\ : du bruit, pas des tâches du service
$ignorer = @('User_Feed_Synchronization-*', 'CreateExplorerShellUnelevatedTask', 'MicrosoftEdgeUpdateTask*', 'GoogleUpdateTask*',
    'GoogleUpdaterTask*', 'OneDrive *', 'Optimize Start Menu Cache Files-*', 'Optimize Push Notification Data File-*',
    'Firefox Background Update *', 'SoftLandingCreativeManagementTask', 'npcapwatchdog')
$joursSemaine = @('dim', 'lun', 'mar', 'mer', 'jeu', 'ven', 'sam')

function Write-Resultat {
    param([string]$Texte, [switch]$Echec)
    $ligne = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $(if ($Echec) { 'ÉCHEC' } else { 'OK' }) + '  ' + $Texte
    if (-not $Essai) {
        try { [IO.File]::WriteAllText((Join-Path $Dossier 'phare-taches-dernier.txt'), $ligne + "`r`n", (New-Object System.Text.UTF8Encoding $true)) } catch {}
    }
    Write-Output $ligne
}

# « PT15M » -> « 15 min », « P1D » -> « 1 j »
function Get-DureeLisible([string]$Iso) {
    if (-not $Iso) { return '' }
    try { $ts = [System.Xml.XmlConvert]::ToTimeSpan($Iso) } catch { return $Iso }
    if ($ts.TotalDays -ge 1 -and ($ts.TotalDays % 1) -eq 0) { return "$([int]$ts.TotalDays) j" }
    if ($ts.TotalHours -ge 1 -and ($ts.TotalHours % 1) -eq 0) { return "$([int]$ts.TotalHours) h" }
    return "$([int]$ts.TotalMinutes) min"
}

# Quand la tâche tourne, en clair : « chaque jour à 02:00 », « au démarrage », « …, puis toutes les 15 min »
function Get-Planification($Tache) {
    $morceaux = New-Object 'System.Collections.Generic.List[string]'
    foreach ($d in @($Tache.Triggers)) {
        if (-not $d) { continue }
        if ($d.PSObject.Properties['Enabled'] -and $d.Enabled -eq $false) { continue }
        $classe = [string]$d.CimClass.CimClassName
        $debut = $null
        if ($d.PSObject.Properties['StartBoundary'] -and $d.StartBoundary) { try { $debut = [datetime]$d.StartBoundary } catch {} }
        $heure = if ($debut) { $debut.ToString('HH:mm') } else { '' }
        $texte = ''
        if ($classe -like '*DailyTrigger') { $texte = $(if ([int]$d.DaysInterval -gt 1) { "tous les $($d.DaysInterval) jours à $heure" } else { "chaque jour à $heure" }) }
        elseif ($classe -like '*WeeklyTrigger') {
            $j = @(); for ($b = 0; $b -lt 7; $b++) { if (([int]$d.DaysOfWeek) -band (1 -shl $b)) { $j += $joursSemaine[$b] } }
            $texte = "chaque semaine (" + ($j -join ', ') + ") à $heure"
        }
        elseif ($classe -like '*Monthly*Trigger') { $texte = "chaque mois à $heure" }
        elseif ($classe -like '*TimeTrigger') { $texte = $(if ($debut) { 'le ' + $debut.ToString('dd/MM/yyyy') + " à $heure" } else { 'une fois' }) }
        elseif ($classe -like '*BootTrigger') { $texte = 'au démarrage' }
        elseif ($classe -like '*LogonTrigger') { $texte = "à l'ouverture de session" + $(if ($d.PSObject.Properties['UserId'] -and $d.UserId) { " de $($d.UserId)" } else { '' }) }
        elseif ($classe -like '*IdleTrigger') { $texte = "quand l'ordinateur est inactif" }
        elseif ($classe -like '*EventTrigger') { $texte = 'sur un événement du journal' }
        elseif ($classe -like '*SessionStateChangeTrigger') { $texte = 'sur un changement de session' }
        elseif ($classe -like '*RegistrationTrigger') { $texte = 'à la création de la tâche' }
        else { $texte = $classe -replace '^MSFT_Task', ''; if ($texte -eq 'Trigger' -or -not $texte) { $texte = 'autre déclencheur' } }
        $rep = $null; try { $rep = $d.Repetition } catch {}
        if ($rep -and $rep.Interval) { $texte += ', puis toutes les ' + (Get-DureeLisible $rep.Interval) + $(if ($rep.Duration) { ' pendant ' + (Get-DureeLisible $rep.Duration) } else { '' }) }
        $morceaux.Add($texte)
    }
    return ($morceaux -join ' ; ')
}

# Ce que la tâche lance ; ce qui suit un mot de passe dans la ligne de commande est masqué
function Get-ActionLisible($Tache) {
    $l = New-Object 'System.Collections.Generic.List[string]'
    foreach ($a in @($Tache.Actions)) {
        if (-not $a) { continue }
        if ($a.PSObject.Properties['Execute'] -and $a.Execute) {
            $t = ([string]$a.Execute + ' ' + [string]$a.Arguments).Trim()
            $t = [regex]::Replace($t, '(?i)((?:pass(?:word|wd)?|pwd|mdp|secret|token|apikey|api-key)(?:\s*[:=]\s*|\s+))("[^"]*"|''[^'']*''|\S+)', '$1***')
            $t = [regex]::Replace($t, '(?i)(\s[/-]p(?:w|wd|ass)?(?:[:=]|\s+))("[^"]*"|\S+)', '$1***')
            $l.Add($t)
        }
        elseif ($a.PSObject.Properties['ClassId'] -and $a.ClassId) { $l.Add('composant COM ' + $a.ClassId) }
        else { $l.Add(([string]$a.CimClass.CimClassName) -replace '^MSFT_Task', '') }
    }
    return ($l -join ' ; ')
}

function Get-DateEnvoi($d) {
    if (-not $d) { return '' }
    try { $x = [datetime]$d } catch { return '' }
    if ($x.Year -lt 2000) { return '' }   # 30/11/1999 : jamais lancée
    return $x.ToString('yyyy-MM-ddTHH:mm:ss')
}

try {
    # ---- le jeton
    $cheminJeton = Join-Path $Dossier 'phare-taches-jeton.txt'
    $jeton = ''
    if (Test-Path -LiteralPath $cheminJeton) { $jeton = ([IO.File]::ReadAllText($cheminJeton)).Trim() }
    if ($jeton.Length -lt 32 -and -not $Essai) { throw "le jeton manque ou est trop court : $cheminJeton" }

    # ---- les tâches (hors Windows)
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'le module ScheduledTasks manque (Windows Server 2012 ou plus récent)' }
    $toutes = @(Get-ScheduledTask -ErrorAction Stop)
    $liste = New-Object 'System.Collections.Generic.List[object]'
    foreach ($t in $toutes) {
        if ([string]$t.TaskPath -like '\Microsoft\*') { continue }
        $nom = [string]$t.TaskName
        $saute = $false; foreach ($m in $ignorer) { if ($nom -like $m) { $saute = $true; break } }
        if ($saute) { continue }
        $info = $null; try { $info = $t | Get-ScheduledTaskInfo -ErrorAction Stop } catch {}
        $compte = ''
        if ($t.Principal) { $compte = $(if ($t.Principal.UserId) { [string]$t.Principal.UserId } else { [string]$t.Principal.GroupId }) }
        $ligne = [ordered]@{
            nom         = $nom
            dossier     = [string]$t.TaskPath
            etat        = [string]$t.State
            description = [string]$t.Description
            auteur      = [string]$t.Author
            compte      = $compte
            action      = (Get-ActionLisible $t)
            planif      = (Get-Planification $t)
            derniere    = $(if ($info) { Get-DateEnvoi $info.LastRunTime } else { '' })
            prochaine   = $(if ($info) { Get-DateEnvoi $info.NextRunTime } else { '' })
            resultat    = $(if ($info -and $null -ne $info.LastTaskResult) { [int64]$info.LastTaskResult } else { $null })
            manquees    = $(if ($info -and $info.NumberOfMissedRuns) { [int]$info.NumberOfMissedRuns } else { 0 })
        }
        $liste.Add($ligne)
    }

    # ---- l'envoi, en JSON compact
    $os = ''; try { $os = [string](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).Caption } catch {}
    $corps = ConvertTo-Json -Compress -Depth 4 -InputObject ([ordered]@{ serveur = $env:COMPUTERNAME; genere = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss'); os = $os; taches = $liste.ToArray() })
    $octets = [Text.Encoding]::UTF8.GetBytes($corps)
    $enDefaut = @($liste | Where-Object { $_.etat -ne 'Disabled' -and $null -ne $_.resultat -and $_.derniere -and @(0, 0x41300, 0x41301, 0x41302, 0x41303, 0x41325) -notcontains $_.resultat }).Count
    $bilan = "$($liste.Count) tâche(s) hors Windows sur $($toutes.Count), dont $enDefaut avec un code de fin d'échec ($([math]::Round($octets.Length / 1024)) Ko)"
    if ($Essai) {
        Write-Resultat "$bilan : essai, rien n'est envoyé"
        $liste | ForEach-Object { New-Object psobject -Property $_ } | Format-Table nom, etat, derniere, resultat, prochaine, planif -AutoSize | Out-String -Width 220 | Write-Output
        exit 0
    }

    try {
        $rep = Invoke-WebRequest -Uri ($Phare.TrimEnd('/') + '/api/taches-serveur') -Method Post -Body $octets -ContentType 'application/json; charset=utf-8' -Headers @{ 'X-Phare-Jeton' = $jeton } -TimeoutSec 60 -UseBasicParsing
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
            if ($code -eq 404) { $motif += " : la réception n'est pas activée dans Phare" }
            elseif ($code -eq 403) { $motif += " : le jeton ou l'adresse de ce serveur n'est pas celui que Phare attend" }
        }
        elseif ($motif -match 'SSL|TLS|certificat|trust|approbation') { $motif += " (ce serveur ne reconnaît pas le certificat de Phare : l'autorité de certification du domaine doit être dans les autorités racines de confiance de l'ordinateur)" }
        throw "$bilan, mais $motif"
    }
    Write-Resultat "$bilan envoyées à Phare ($([int]$r.taches) reçues pour $($r.adresse))"
    exit 0
}
catch {
    Write-Resultat -Echec ([string]$_.Exception.Message)
    exit 1
}
