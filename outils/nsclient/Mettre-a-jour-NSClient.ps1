<#
  Mettre-a-jour-NSClient.ps1 - met NSClient++ a jour sur des serveurs, A DISTANCE, sans attendre leur redemarrage.

  Il ne fait rien d'autre que lancer, sur chaque serveur, le kit habituel (Installer-NSClient.ps1, celui de la GPO) :
  memes regles, meme journal (C:\Windows\Temp\nscp-phare.log sur le serveur). Le mot de passe de l'agent est repris de
  son nsclient.ini : rien de secret ici ni sur la ligne de commande. Les serveurs ne sont JAMAIS redemarres.

  A lancer depuis un poste d'administration, en PowerShell ouvert avec un compte administrateur des serveurs :
    1. voir ce qui serait fait, sans rien toucher :
         .\Mettre-a-jour-NSClient.ps1 -Kit \\domaine\NETLOGON\nscp -Serveurs SRV-A,SRV-B -Essai
    2. le faire :
         .\Mettre-a-jour-NSClient.ps1 -Kit \\domaine\NETLOGON\nscp -Serveurs SRV-A,SRV-B

  -Kit      le dossier du kit : Installer-NSClient.ps1 (son adresse de Phare reglee), le MSI NSCP-<version>-x64.msi,
            et mdp-hache.txt s'il existe. Par defaut : le dossier de ce script.
  -Serveurs les noms (ou adresses) des serveurs a mettre a jour. Ceux deja a la version du kit sont laisses tels quels.

  Par serveur : version en place -> copie du kit dans C:\Windows\Temp\nscp-phare (partage C$) -> lancement du kit
  (WinRM ; a defaut, tache planifiee lancee une fois en SYSTEM, comme la GPO) -> ce que le kit a ecrit dans son
  journal -> version apres -> copie effacee. Un serveur a la fois : un seul agent coupe a la fois, une minute ou deux.
  Compatible Windows PowerShell 5.1 et PowerShell 7.
#>
param(
    [Parameter(Mandatory = $true)][string[]]$Serveurs,
    [string]$Kit = '',
    [switch]$Essai
)

$ErrorActionPreference = 'Stop'
if (-not $Kit) { $Kit = Split-Path -Parent $MyInvocation.MyCommand.Path }
# (lance par -File depuis cmd, "a,b" arrive en un seul texte) : virgules, points-virgules et espaces separent les noms
$Serveurs = @($Serveurs | ForEach-Object { $_ -split '[,;\s]+' } | Where-Object { $_ })

# --- le kit : le script d'installation, sa version, son adresse de Phare, le MSI
$installeur = Join-Path $Kit 'Installer-NSClient.ps1'
if (-not (Test-Path $installeur)) { throw "Installer-NSClient.ps1 introuvable dans $Kit" }
$texte = [IO.File]::ReadAllText($installeur)
$mV = [regex]::Match($texte, '(?m)^\$version\s*=\s*''([^'']+)''')
$mP = [regex]::Match($texte, '(?m)^\$phare\s*=\s*''([^'']+)''')
if (-not $mV.Success) { throw "la version n'est pas lisible dans $installeur" }
$version = $mV.Groups[1].Value
if (-not $mP.Success -or $mP.Groups[1].Value -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { throw "l'adresse de Phare n'est pas reglee en tete de $installeur (`$phare)" }
$msi = Join-Path $Kit ("NSCP-{0}-x64.msi" -f $version)
if (-not (Test-Path $msi)) { throw "MSI introuvable : $msi" }
$aCopier = @($installeur, $msi)
$hache = Join-Path $Kit 'mdp-hache.txt'
if (Test-Path $hache) { $aCopier += $hache }

Write-Host ("Kit : NSClient++ {0}, Phare {1} ({2})" -f $version, $mP.Groups[1].Value, $Kit)
if ($Essai) { Write-Host 'ESSAI : rien ne sera copie ni installe.' -ForegroundColor Yellow }

$dossierDistant = 'C:\Windows\Temp\nscp-phare'
$commande = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dossierDistant\Installer-NSClient.ps1"
$tache = 'Phare-NSClient-mise-a-jour'
# la fin d'un passage du kit dans son journal (Installer-NSClient.ps1, Noter)
$finKit = "installe \(code|ECHEC|rien n'est fait|a faire autrement|deja en "

$lireVersion = {
    $cles = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    @(Get-ItemProperty $cles -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like 'NSClient++*' } |
        ForEach-Object { [string]$_.DisplayVersion }) -join ', '
}
function Version-Distante([string]$srv, [bool]$winrm) {
    if ($winrm) { try { return [string](Invoke-Command -ComputerName $srv -ScriptBlock $lireVersion -ErrorAction Stop) } catch { } }
    # sans WinRM : la version du programme, lue par le partage C$
    $exe = "\\$srv\C$\Program Files\NSClient++\nscp.exe"
    if (Test-Path $exe) { return [string](Get-Item $exe).VersionInfo.ProductVersion }
    return ''
}
function Lire-Depuis([string]$fichier, [long]$position) {
    if (-not (Test-Path $fichier)) { return '' }
    $fs = [IO.File]::Open($fichier, 'Open', 'Read', 'ReadWrite')
    try {
        if ($position -gt $fs.Length) { $position = 0 }
        $null = $fs.Seek($position, 'Begin')
        $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::ASCII)
        return $sr.ReadToEnd()
    } finally { $fs.Close() }
}

$bilan = New-Object System.Collections.Generic.List[object]
foreach ($srv in $Serveurs) {
    $srv = $srv.Trim(); if (-not $srv) { continue }
    Write-Host ''; Write-Host "== $srv" -ForegroundColor Cyan
    $ligne = [ordered]@{ Serveur = $srv; Avant = ''; Apres = ''; Voie = ''; Resultat = '' }
    try {
        if (-not (Test-Path "\\$srv\C$\Windows")) { throw "partage C$ inaccessible (serveur eteint, pare-feu, ou compte sans droits d'administrateur sur lui)" }
        $winrm = $false
        try { $null = Test-WSMan -ComputerName $srv -ErrorAction Stop; $winrm = $true } catch { }
        $ligne.Voie = $(if ($winrm) { 'WinRM' } else { 'tache planifiee' })
        $ligne.Avant = Version-Distante $srv $winrm
        Write-Host ("   en place : {0} ; voie : {1}" -f $(if ($ligne.Avant) { $ligne.Avant } else { 'aucun NSClient++' }), $ligne.Voie)
        if ($ligne.Avant -like "$version*") { $ligne.Apres = $ligne.Avant; $ligne.Resultat = 'deja a jour'; Write-Host '   deja a jour : rien a faire'; continue }
        if ($Essai) { $ligne.Resultat = "a mettre a jour vers $version"; Write-Host "   serait mis a jour vers $version"; continue }

        # 1. le kit sur le serveur
        $dossierUnc = "\\$srv\C$\Windows\Temp\nscp-phare"
        New-Item -ItemType Directory -Force -Path $dossierUnc | Out-Null
        foreach ($f in $aCopier) { Copy-Item -LiteralPath $f -Destination $dossierUnc -Force }
        $journal = "\\$srv\C$\Windows\Temp\nscp-phare.log"
        $position = 0; if (Test-Path $journal) { $position = (Get-Item $journal).Length }

        # 2. le kit lance sur place
        Write-Host '   installation en cours (une a trois minutes)...'
        if ($winrm) {
            Invoke-Command -ComputerName $srv -ErrorAction Stop -ArgumentList $commande -ScriptBlock {
                param($c) $null = & cmd.exe /c "$c >NUL 2>&1"
            }
        }
        else {
            $sortie = & schtasks.exe /Create /S $srv /RU SYSTEM /SC ONCE /ST 00:00 /TN $tache /TR $commande /RL HIGHEST /F 2>&1
            if ($LASTEXITCODE -ne 0) { throw "ni WinRM, ni tache planifiee a distance : $(($sortie | Out-String).Trim())" }
            $sortie = & schtasks.exe /Run /S $srv /TN $tache 2>&1
            if ($LASTEXITCODE -ne 0) { throw "la tache planifiee ne demarre pas : $(($sortie | Out-String).Trim())" }
            $limite = (Get-Date).AddMinutes(15)
            do { Start-Sleep -Seconds 10 } until ((Lire-Depuis $journal $position) -match $finKit -or (Get-Date) -gt $limite)
            $null = & schtasks.exe /Delete /S $srv /TN $tache /F 2>&1
        }

        # 3. ce que le kit en dit, et la version apres
        $nouveau = (Lire-Depuis $journal $position).Trim()
        if ($nouveau) { foreach ($l in ($nouveau -split "`r?`n")) { Write-Host "   journal : $l" } }
        $ligne.Apres = Version-Distante $srv $winrm
        $ok = $ligne.Apres -like "$version*"
        $ligne.Resultat = $(if ($ok -and $nouveau -match 'ATTENTION') { 'a jour, avec une ATTENTION (voir le journal)' }
            elseif ($ok) { 'mis a jour' }
            elseif ($nouveau -match 'ECHEC[^\r\n]*') { $Matches[0] }
            elseif ($nouveau) { 'pas a jour : voir le journal' }
            else { "pas de fin dans le journal : voir C:\Windows\Temp\nscp-phare.log sur le serveur" })
        Write-Host ("   apres : {0} -> {1}" -f $(if ($ligne.Apres) { $ligne.Apres } else { '?' }), $ligne.Resultat) -ForegroundColor $(if ($ok) { 'Green' } else { 'Red' })
        Remove-Item -LiteralPath $dossierUnc -Recurse -Force -ErrorAction SilentlyContinue
    }
    catch {
        $ligne.Resultat = "ERREUR : $($_.Exception.Message)"
        Write-Host "   $($ligne.Resultat)" -ForegroundColor Red
    }
    finally { $bilan.Add([pscustomobject]$ligne) }
}

Write-Host ''
$bilan | Format-Table -AutoSize -Wrap
Write-Host "Dans Phare, la nouvelle version apparait a la lecture suivante de l'agent (quelques minutes)."
