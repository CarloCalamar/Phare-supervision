# Phare : installe sur un PC Windows l'envoi de son état (actif, en veille, écrans allumés) à Phare (ADRIA, 23/12/2026)
#
# À lancer sur le PC, en administrateur, depuis le dossier qui contient aussi Phare-Etat-PC.ps1 :
#     powershell -ExecutionPolicy Bypass -File C:\Temp\phare-etat-pc\Installer-Phare-Etat-PC.ps1
# Il peut aussi être lancé au démarrage par une GPO (compte SYSTEM) : déjà installé à l'identique, il ne fait rien.
# Pour tout retirer (la tâche et le dossier) :
#     powershell -ExecutionPolicy Bypass -File Installer-Phare-Etat-PC.ps1 -Desinstaller
#
# Il copie Phare-Etat-PC.ps1 dans C:\Program Files\Phare\etat-pc (où seuls les administrateurs écrivent), crée la tâche planifiée
# « Phare - état du PC » (SYSTEM, au démarrage, relancée si elle s'arrête) et la lance. Rien d'autre n'est modifié.
# Windows 8 et suivants, Windows PowerShell 4.0 et suivants.
[CmdletBinding()]
param(
    [switch]$Desinstaller,
    [string]$Phare = 'https://phare.exemple.local'
)
$ErrorActionPreference = 'Stop'
$tache = 'Phare - état du PC'
$dossier = Join-Path $env:ProgramFiles 'Phare\etat-pc'
$nomScript = 'Phare-Etat-PC.ps1'
$nomResultat = 'phare-etat-pc-dernier.txt'
$journal = Join-Path $env:windir 'Temp\phare-etat-pc-installation.log'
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
        Stop-ScheduledTask -TaskName $tache -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $tache -Confirm:$false
        Write-Ok "tâche « $tache » retirée"
    }
    foreach ($n in $nomScript, $nomResultat) {
        $f = Join-Path $dossier $n
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; Write-Ok "$n retiré" }
    }
    foreach ($d in $dossier, (Split-Path $dossier -Parent)) {
        if ((Test-Path -LiteralPath $d) -and -not @(Get-ChildItem -LiteralPath $d -Force).Count) { Remove-Item -LiteralPath $d -Force; Write-Ok "dossier vide retiré : $d" }
    }
    exit 0
}

try {
    # ---------------------------------------------------------------- contrôles
    Write-Note "Phare - envoi de l'état de $env:COMPUTERNAME" 'Cyan'
    $source = Join-Path $PSScriptRoot $nomScript; $cible = Join-Path $dossier $nomScript
    if (-not (Test-Path -LiteralPath $source)) { throw "fichier manquant : $source" }
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'le module ScheduledTasks manque (Windows 8 ou plus récent)' }

    # déjà installé à l'identique (passage de la GPO à chaque démarrage) : rien à faire, sinon la relancer
    $existe = Get-ScheduledTask -TaskName $tache -ErrorAction SilentlyContinue
    if ($existe -and (Test-Path -LiteralPath $cible) -and (Get-FileHash -LiteralPath $source).Hash -eq (Get-FileHash -LiteralPath $cible).Hash -and ([string]$existe.Actions[0].Arguments) -like "*-Phare `"$Phare`"*") {
        if ($existe.State -eq 'Disabled') { $null = Enable-ScheduledTask -TaskName $tache; Write-Ok "tâche « $tache » réactivée" }
        if ((Get-ScheduledTask -TaskName $tache).State -ne 'Running') { Start-ScheduledTask -TaskName $tache; Write-Ok "tâche « $tache » relancée" }
        elseif ($bavard) { Write-Ok "déjà installé à l'identique, et en marche : rien à faire" }
        exit 0
    }
    try {
        [Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy
        $null = Invoke-WebRequest -Uri ($Phare.TrimEnd('/') + '/api/sante') -TimeoutSec 20 -UseBasicParsing
        Write-Ok "Phare répond en HTTPS ($Phare)"
    }
    catch {
        Write-Non "Phare ne répond pas en HTTPS : $($_.Exception.Message)"
        Write-Non "Si le message parle du certificat (SSL, TLS, « approbation ») : l'autorité de certification du domaine doit être"
        Write-Non "dans certlm.msc > Autorités de certification racines de confiance."
        throw "rien n'a été installé"
    }

    # ------------------------------------------------- le script et la tâche
    if ($existe) { Stop-ScheduledTask -TaskName $tache -ErrorAction SilentlyContinue }
    if (-not (Test-Path -LiteralPath $dossier)) { $null = New-Item -ItemType Directory -Path $dossier -Force }
    Copy-Item -LiteralPath $source -Destination $cible -Force
    try { Unblock-File -LiteralPath $cible } catch {}
    Write-Ok "script posé dans $dossier"

    $argument = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $cible + '" -Phare "' + $Phare + '"'
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument $argument
    # au démarrage ; et toutes les 10 minutes, pour le relancer s'il s'est arrêté (déjà en marche : Windows ignore la demande)
    $declencheurs = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(10) -RepetitionInterval (New-TimeSpan -Minutes 10) -RepetitionDuration (New-TimeSpan -Days 3650)))
    # sans limite de durée, et aussi sur batterie : sans ces réglages, Windows ne le lancerait pas sur un portable débranché
    $reglages = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    $posee = $false; $erreur = $null
    foreach ($compte in 'S-1-5-18', 'NT AUTHORITY\SYSTEM') {
        try {
            $principal = New-ScheduledTaskPrincipal -UserId $compte -LogonType ServiceAccount -RunLevel Highest
            $null = Register-ScheduledTask -TaskName $tache -Action $action -Trigger $declencheurs -Principal $principal -Settings $reglages -Description 'Dit à Phare si ce PC est actif ou en veille, et si ses écrans sont allumés.' -Force
            $posee = $true; break
        }
        catch { $erreur = $_ }
    }
    if (-not $posee) { throw "la tâche planifiée n'a pas pu être créée : $($erreur.Exception.Message)" }
    Write-Ok "tâche « $tache » créée (au démarrage, sous SYSTEM)"

    # ---------------------------------------------------------- premier envoi
    $resultat = Join-Path $dossier $nomResultat
    if (Test-Path -LiteralPath $resultat) { Remove-Item -LiteralPath $resultat -Force }
    Start-ScheduledTask -TaskName $tache
    if (-not $bavard) { Write-Note '  premier envoi lancé'; exit 0 }   # par la GPO : on n'attend pas au démarrage
    Write-Host '  ...   premier envoi (une minute au plus)'
    $fin = (Get-Date).AddMinutes(1)
    while ((Get-Date) -lt $fin -and -not (Test-Path -LiteralPath $resultat)) { Start-Sleep -Seconds 2 }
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
