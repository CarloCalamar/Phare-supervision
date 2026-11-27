# Phare : installe sur un serveur DHCP Windows (AD1, AD2) l'envoi de ses baux à Phare (lot 117, 24/11/2026)
#
# À lancer UNE fois sur le serveur DHCP, en administrateur, depuis ce dossier (il contient phare-dhcp-jeton.txt) :
#     powershell -ExecutionPolicy Bypass -File .\Installer-Phare-Baux-DHCP.ps1
# Pour tout retirer (la tâche et le dossier) :
#     powershell -ExecutionPolicy Bypass -File .\Installer-Phare-Baux-DHCP.ps1 -Desinstaller
#
# Il copie Phare-Baux-DHCP.ps1 et le jeton dans C:\Program Files\Phare\dhcp (lisible par SYSTEM et les administrateurs
# seulement), crée la tâche planifiée « Phare - baux DHCP » (SYSTEM, toutes les 15 minutes) et la lance une fois.
# Il ne change rien au DHCP : le script ne fait que lire les baux.
#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [switch]$Desinstaller,
    [string]$Phare = 'https://phare.exemple.local'
)
$ErrorActionPreference = 'Stop'
$tache = 'Phare - baux DHCP'
$dossier = Join-Path $env:ProgramFiles 'Phare\dhcp'
$nomScript = 'Phare-Baux-DHCP.ps1'
$nomJeton = 'phare-dhcp-jeton.txt'
$nomResultat = 'phare-dhcp-dernier.txt'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Write-Ok { param([string]$T) Write-Host "  [ok]  $T" -ForegroundColor Green }
function Write-Non { param([string]$T) Write-Host "  [!]   $T" -ForegroundColor Yellow }

# ------------------------------------------------------------------ retrait
if ($Desinstaller) {
    if (Get-ScheduledTask -TaskName $tache -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $tache -Confirm:$false
        Write-Ok "tâche « $tache » retirée"
    }
    # seulement les fichiers que l'installation a posés, un par un, puis les dossiers s'ils sont vides
    foreach ($n in $nomScript, $nomJeton, $nomResultat) {
        $f = Join-Path $dossier $n
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; Write-Ok "$n retiré" }
    }
    foreach ($d in $dossier, (Split-Path $dossier -Parent)) {
        if ((Test-Path -LiteralPath $d) -and -not @(Get-ChildItem -LiteralPath $d -Force).Count) { Remove-Item -LiteralPath $d -Force; Write-Ok "dossier vide retiré : $d" }
    }
    return
}

# ---------------------------------------------------------------- contrôles
Write-Host "Phare - envoi des baux DHCP de $env:COMPUTERNAME" -ForegroundColor Cyan
$sourceScript = Join-Path $PSScriptRoot $nomScript
$sourceJeton = Join-Path $PSScriptRoot $nomJeton
foreach ($f in $sourceScript, $sourceJeton) { if (-not (Test-Path -LiteralPath $f)) { throw "fichier manquant : $f" } }
if (([IO.File]::ReadAllText($sourceJeton)).Trim().Length -lt 32) { throw "le jeton ($nomJeton) est trop court" }
if (-not (Get-Module -ListAvailable -Name DhcpServer)) { throw "le module PowerShell DhcpServer manque : Install-WindowsFeature RSAT-DHCP, puis relancer" }
$etendues = @(Get-DhcpServerv4Scope -ErrorAction Stop).Count
Write-Ok "serveur DHCP lu : $etendues étendues"
try {
    [Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy
    $null = Invoke-RestMethod -Uri ($Phare.TrimEnd('/') + '/api/sante') -TimeoutSec 20 -UseBasicParsing
    Write-Ok "Phare répond en HTTPS ($Phare)"
}
catch {
    Write-Non "Phare ne répond pas en HTTPS : $($_.Exception.Message)"
    Write-Non "Si le message parle du certificat (SSL, TLS, « approbation ») : importer l'autorité de certification de la"
    Write-Non "de votre domaine dans certlm.msc > Autorités de certification racines de confiance, puis relancer."
    throw 'rien n''a été installé'
}

# ---------------------------------------------------------------- le dossier
# Program Files : seuls les administrateurs y écrivent. Le dossier est ensuite fermé aux autres (le jeton y est).
if (-not (Test-Path -LiteralPath $dossier)) { $null = New-Item -ItemType Directory -Path $dossier -Force }
$null = & "$env:SystemRoot\System32\icacls.exe" $dossier /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F'
if ($LASTEXITCODE -ne 0) { throw 'les droits du dossier n''ont pas pu être posés' }
Copy-Item -LiteralPath $sourceScript -Destination (Join-Path $dossier $nomScript) -Force
Copy-Item -LiteralPath $sourceJeton -Destination (Join-Path $dossier $nomJeton) -Force
Unblock-File -LiteralPath (Join-Path $dossier $nomScript)
Write-Ok "script et jeton posés dans $dossier (SYSTEM et administrateurs seulement)"

# -------------------------------------------------------- la tâche planifiée
$argument = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $dossier $nomScript) + '"'
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument $argument
$declencheur = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 15) -RepetitionDuration (New-TimeSpan -Days 3650)
$reglages = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
$posee = $false; $erreur = $null
foreach ($compte in 'S-1-5-18', 'NT AUTHORITY\SYSTEM') {
    try {
        $principal = New-ScheduledTaskPrincipal -UserId $compte -LogonType ServiceAccount -RunLevel Highest
        $null = Register-ScheduledTask -TaskName $tache -Action $action -Trigger $declencheur -Principal $principal -Settings $reglages -Description 'Envoie à Phare les baux DHCP actifs de ce serveur (lecture seule), toutes les 15 minutes.' -Force
        $posee = $true; break
    }
    catch { $erreur = $_ }
}
if (-not $posee) { throw "la tâche planifiée n'a pas pu être créée : $($erreur.Exception.Message)" }
Write-Ok "tâche « $tache » créée (toutes les 15 minutes, sous SYSTEM)"

# ---------------------------------------------------------- premier passage
Write-Host '  ...   premier envoi (une minute au plus)'
$resultat = Join-Path $dossier $nomResultat
if (Test-Path -LiteralPath $resultat) { Remove-Item -LiteralPath $resultat -Force }
Start-ScheduledTask -TaskName $tache
$fin = (Get-Date).AddMinutes(5)
while ((Get-Date) -lt $fin) {
    Start-Sleep -Seconds 3
    if ((Test-Path -LiteralPath $resultat) -and (Get-ScheduledTask -TaskName $tache).State -ne 'Running') { break }
}
if (Test-Path -LiteralPath $resultat) {
    $texte = ([IO.File]::ReadAllText($resultat)).Trim()
    if ($texte -match '  OK  ') { Write-Ok $texte } else { Write-Non $texte }
}
else { Write-Non "pas encore de résultat : regarder dans quelques minutes $resultat" }
Write-Host ''
Write-Host "Terminé. Supprimez maintenant ce dossier ($PSScriptRoot) : il contient le jeton." -ForegroundColor Cyan
