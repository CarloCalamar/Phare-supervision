# Phare : installe sur le serveur d'impression l'envoi de ses impressions à Phare (ADRIA, modification locale, 16/12/2026)
#
# À lancer sur le serveur d'impression (SRV-IMPRESSION), en administrateur, depuis le dossier qui contient aussi
# Phare-Impressions.ps1 et phare-taches-jeton.txt (le jeton des tâches planifiées : le même) :
#     powershell -ExecutionPolicy Bypass -File \\SRV-AD\NETLOGON\phare-taches\Installer-Phare-Impressions.ps1
# Déjà installé à l'identique, il ne fait rien. Pour tout retirer (la tâche et le dossier) :
#     powershell -ExecutionPolicy Bypass -File Installer-Phare-Impressions.ps1 -Desinstaller
#
# Ce qu'il fait :
#   1. il ACTIVE le journal Microsoft-Windows-PrintService/Operational (désactivé par défaut sous Windows), à 50 Mo — les
#      événements les plus anciens s'effacent d'eux-mêmes. C'est le seul réglage qu'il change sur le serveur ;
#   2. il copie Phare-Impressions.ps1 et le jeton dans C:\Program Files\Phare\impressions (lisible par SYSTEM et les
#      administrateurs seulement) ;
#   3. il crée la tâche planifiée « Phare - impressions » (SYSTEM, toutes les 15 minutes) et la lance une fois.
# Le retrait laisse le journal activé (il ne gêne pas) ; pour le couper :
#     wevtutil sl Microsoft-Windows-PrintService/Operational /e:false
# Compatible Windows PowerShell 4.0 (Windows Server 2012 R2) et suivants.
#Requires -Version 4.0
[CmdletBinding()]
param(
    [switch]$Desinstaller,
    [string]$Phare = 'https://phare.exemple.local'
)
$ErrorActionPreference = 'Stop'
$tache = 'Phare - impressions'
$dossier = Join-Path $env:ProgramFiles 'Phare\impressions'
$nomScript = 'Phare-Impressions.ps1'
$nomJeton = 'phare-taches-jeton.txt'
$nomResultat = 'phare-impressions-dernier.txt'
$nomEtat = 'phare-impressions-etat.txt'
$journalNom = 'Microsoft-Windows-PrintService/Operational'
$tailleJournal = 52428800   # 50 Mo : des dizaines de milliers d'impressions
$journal = Join-Path $env:windir 'Temp\phare-impressions-installation.log'
$bavard = [Environment]::UserInteractive
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Write-Note { param([string]$T, [string]$Couleur = 'Gray')
    try { Add-Content -Path $journal -Value ((Get-Date -Format s) + ' ' + $T) -Encoding UTF8 } catch {}
    if ($bavard) { Write-Host $T -ForegroundColor $Couleur }
}
function Write-Ok { param([string]$T) Write-Note "  [ok]  $T" 'Green' }
function Write-Non { param([string]$T) Write-Note "  [!]   $T" 'Yellow' }

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Write-Non 'à lancer en administrateur'; exit 1 }

# ------------------------------------------------------------------ retrait
if ($Desinstaller) {
    if (Get-ScheduledTask -TaskName $tache -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $tache -Confirm:$false
        Write-Ok "tâche « $tache » retirée"
    }
    foreach ($n in $nomScript, $nomJeton, $nomResultat, $nomEtat) {
        $f = Join-Path $dossier $n
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; Write-Ok "$n retiré" }
    }
    foreach ($d in $dossier, (Split-Path $dossier -Parent)) {
        if ((Test-Path -LiteralPath $d) -and -not @(Get-ChildItem -LiteralPath $d -Force).Count) { Remove-Item -LiteralPath $d -Force; Write-Ok "dossier vide retiré : $d" }
    }
    Write-Note "  le journal $journalNom reste activé (wevtutil sl $journalNom /e:false pour le couper)"
    exit 0
}

try {
    # ---------------------------------------------------------------- contrôles
    Write-Note "Phare - envoi des impressions de $env:COMPUTERNAME" 'Cyan'
    $sourceScript = Join-Path $PSScriptRoot $nomScript
    $sourceJeton = Join-Path $PSScriptRoot $nomJeton
    if (-not (Test-Path -LiteralPath $sourceJeton)) { $sourceJeton = Join-Path $PSScriptRoot 'phare-impressions-jeton.txt' }
    if (-not (Test-Path -LiteralPath $sourceScript)) { throw "fichier manquant : $sourceScript" }
    if (-not (Test-Path -LiteralPath $sourceJeton)) { throw "le jeton manque : mettre phare-taches-jeton.txt (le même que pour les tâches planifiées) dans $PSScriptRoot" }
    if (([IO.File]::ReadAllText($sourceJeton)).Trim().Length -lt 32) { throw "le jeton ($sourceJeton) est trop court" }
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'le module ScheduledTasks manque (Windows Server 2012 ou plus récent)' }
    if (-not (Get-Command Get-Printer -ErrorAction SilentlyContinue)) { Write-Non "le module PrintManagement manque : les files ne seront pas rattachées à leur imprimante dans Phare" }

    # ---------------------------------------------------------------- le journal des impressions
    $log = Get-WinEvent -ListLog $journalNom -ErrorAction Stop
    if (-not $log.IsEnabled -or $log.MaximumSizeInBytes -lt $tailleJournal) {
        $null = & "$env:SystemRoot\System32\wevtutil.exe" sl $journalNom /e:true /ms:$tailleJournal
        if ($LASTEXITCODE -ne 0) { throw "le journal $journalNom n'a pas pu être activé (wevtutil : code $LASTEXITCODE)" }
        Write-Ok "journal des impressions activé ($([math]::Round($tailleJournal / 1MB)) Mo ; les plus anciennes s'effacent d'elles-mêmes)"
    }
    elseif ($bavard) { Write-Ok "journal des impressions déjà activé ($([math]::Round($log.MaximumSizeInBytes / 1MB)) Mo)" }

    # déjà installé à l'identique : rien à faire
    $cibleScript = Join-Path $dossier $nomScript; $cibleJeton = Join-Path $dossier $nomJeton
    $tacheExiste = [bool](Get-ScheduledTask -TaskName $tache -ErrorAction SilentlyContinue)
    if ($tacheExiste -and (Test-Path -LiteralPath $cibleScript) -and (Test-Path -LiteralPath $cibleJeton)) {
        $memeScript = ((Get-FileHash -LiteralPath $sourceScript).Hash -eq (Get-FileHash -LiteralPath $cibleScript).Hash)
        $memeJeton = (([IO.File]::ReadAllText($sourceJeton)).Trim() -eq ([IO.File]::ReadAllText($cibleJeton)).Trim())
        $memeAdresse = ([string](Get-ScheduledTask -TaskName $tache).Actions[0].Arguments) -like "*-Phare `"$Phare`"*"
        if ($memeScript -and $memeJeton -and $memeAdresse) {
            if ((Get-ScheduledTask -TaskName $tache).State -eq 'Disabled') { Enable-ScheduledTask -TaskName $tache | Out-Null; Write-Ok "tâche « $tache » réactivée" }
            elseif ($bavard) { Write-Ok "déjà installé à l'identique : rien à faire" }
            exit 0
        }
    }

    try {
        [Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy
        $null = Invoke-WebRequest -Uri ($Phare.TrimEnd('/') + '/api/sante') -TimeoutSec 20 -UseBasicParsing
        Write-Ok "Phare répond en HTTPS ($Phare)"
    }
    catch {
        Write-Non "Phare ne répond pas en HTTPS : $($_.Exception.Message)"
        Write-Non "Si le message parle du certificat (SSL, TLS, « approbation ») : importer l'autorité de certification du"
        Write-Non "domaine dans certlm.msc > Autorités de certification racines de confiance, puis relancer."
        throw "la tâche n'a pas été installée (le journal, lui, est activé)"
    }

    # ---------------------------------------------------------------- le dossier
    # Program Files : seuls les administrateurs y écrivent. Le dossier est ensuite fermé aux autres (le jeton y est).
    if (-not (Test-Path -LiteralPath $dossier)) { $null = New-Item -ItemType Directory -Path $dossier -Force }
    $null = & "$env:SystemRoot\System32\icacls.exe" $dossier /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F'
    if ($LASTEXITCODE -ne 0) { throw "les droits du dossier n'ont pas pu être posés" }
    Copy-Item -LiteralPath $sourceScript -Destination $cibleScript -Force
    Copy-Item -LiteralPath $sourceJeton -Destination $cibleJeton -Force
    try { Unblock-File -LiteralPath $cibleScript } catch {}
    Write-Ok "script et jeton posés dans $dossier (SYSTEM et administrateurs seulement)"

    # -------------------------------------------------------- la tâche planifiée
    $argument = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $cibleScript + '" -Phare "' + $Phare + '"'
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument $argument
    $declencheur = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 15) -RepetitionDuration (New-TimeSpan -Days 3650)
    $reglages = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    $posee = $false; $erreur = $null
    foreach ($compte in 'S-1-5-18', 'NT AUTHORITY\SYSTEM') {
        try {
            $principal = New-ScheduledTaskPrincipal -UserId $compte -LogonType ServiceAccount -RunLevel Highest
            $null = Register-ScheduledTask -TaskName $tache -Action $action -Trigger $declencheur -Principal $principal -Settings $reglages -Description 'Envoie à Phare les impressions de ce serveur (personne, file, pages ; lecture seule du journal PrintService), toutes les 15 minutes.' -Force
            $posee = $true; break
        }
        catch { $erreur = $_ }
    }
    if (-not $posee) { throw "la tâche planifiée n'a pas pu être créée : $($erreur.Exception.Message)" }
    Write-Ok "tâche « $tache » créée (toutes les 15 minutes, sous SYSTEM)"

    # ---------------------------------------------------------- premier passage
    $resultat = Join-Path $dossier $nomResultat
    if (Test-Path -LiteralPath $resultat) { Remove-Item -LiteralPath $resultat -Force }
    Start-ScheduledTask -TaskName $tache
    if (-not $bavard) { Write-Note '  premier envoi lancé'; exit 0 }
    Write-Host '  ...   premier envoi (une minute au plus)'
    $fin = (Get-Date).AddMinutes(3)
    while ((Get-Date) -lt $fin) {
        Start-Sleep -Seconds 3
        if ((Test-Path -LiteralPath $resultat) -and (Get-ScheduledTask -TaskName $tache).State -ne 'Running') { break }
    }
    if (Test-Path -LiteralPath $resultat) {
        $texte = ([IO.File]::ReadAllText($resultat)).Trim()
        if ($texte -match '  OK  ') { Write-Ok $texte } else { Write-Non $texte }
    }
    else { Write-Non "pas encore de résultat : regarder dans quelques minutes $resultat" }
    exit 0
}
catch {
    Write-Non ("ÉCHEC : " + $_.Exception.Message)
    exit 1
}
