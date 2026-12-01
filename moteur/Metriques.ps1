# Metriques.ps1 — collecte AGENTLESS des métriques d'une machine Windows (OS, RAM,
# disque, CPU) via WMI/CIM en DCOM. Lecture seule. Chaque collecte est bornée par
# un délai DUR (runspace) pour ne JAMAIS bloquer le collecteur, même si le bind RPC
# d'une cible pare-feutée pend. La collecte distante exige des droits WMI/DCOM sur
# la cible (compte non admin : souvent « Accès refusé », retourné proprement).
#Requires -Version 7.2

Set-StrictMode -Version Latest

# Scriptblock de travail : tout l'accès CIM, retourne une hashtable normalisée.
# Exporté en portée script pour que le collecteur le pilote en récolte concurrente.
$script:TravailMetriques = {
    param($Hote, $DelaiOp, $Protocole)
    if ($env:PHARE_DEMO -eq '1' -and [string]$Hote -notmatch '^(127\.|localhost$)') { if ($env:PHARE_DEMO_JOURNAL) { try { [IO.File]::AppendAllText($env:PHARE_DEMO_JOURNAL, "cim $Hote`n") } catch {} }; throw 'démonstration : aucune adresse hors de la boucle locale' }   # (verrou de la démonstration)
    $r = [ordered]@{
        disponible = $false; source = 'cim'; erreur = $null
        os = $null; version = $null; build = $null; uptimeSec = $null
        ramTotaleOctets = $null; ramUtiliseeOctets = $null; ramPct = $null
        cpuPct = $null; cpuNom = $null; nbCoeurs = $null
        fabricant = $null; modele = $null; disques = @()
    }
    $sess = $null
    try {
        $opt = if ($Protocole -eq 'Wsman') { New-CimSessionOption -Protocol Wsman } else { New-CimSessionOption -Protocol Dcom }
        $sess = New-CimSession -ComputerName $Hote -SessionOption $opt -OperationTimeoutSec $DelaiOp -ErrorAction Stop
        $os = Get-CimInstance -CimSession $sess -ClassName Win32_OperatingSystem -OperationTimeoutSec $DelaiOp -ErrorAction Stop
        $r.os = [string]$os.Caption; $r.version = [string]$os.Version; $r.build = [string]$os.BuildNumber
        if ($os.LastBootUpTime) { $r.uptimeSec = [int]((Get-Date) - $os.LastBootUpTime).TotalSeconds }
        $totKo = [double]$os.TotalVisibleMemorySize; $libKo = [double]$os.FreePhysicalMemory
        if ($totKo -gt 0) {
            $r.ramTotaleOctets = [double]($totKo * 1024)
            $r.ramUtiliseeOctets = [double](($totKo - $libKo) * 1024)
            $r.ramPct = [int][math]::Round(($totKo - $libKo) / $totKo * 100)
        }
        $cs = Get-CimInstance -CimSession $sess -ClassName Win32_ComputerSystem -OperationTimeoutSec $DelaiOp -ErrorAction Stop
        $r.fabricant = [string]$cs.Manufacturer; $r.modele = [string]$cs.Model; $r.nbCoeurs = [int]$cs.NumberOfLogicalProcessors
        $cpus = @(Get-CimInstance -CimSession $sess -ClassName Win32_Processor -OperationTimeoutSec $DelaiOp -ErrorAction Stop)
        if ($cpus.Count) {
            $r.cpuNom = [string]$cpus[0].Name
            $r.cpuPct = [int][math]::Round((@($cpus | ForEach-Object { [int]$_.LoadPercentage }) | Measure-Object -Average).Average)
        }
        $r.disques = @(
            Get-CimInstance -CimSession $sess -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -OperationTimeoutSec $DelaiOp -ErrorAction Stop |
                ForEach-Object {
                    $t = [double]$_.Size; $f = [double]$_.FreeSpace
                    [ordered]@{
                        lettre = [string]$_.DeviceID; totalOctets = $t; libreOctets = $f
                        tailleGo = [math]::Round($t / 1GB, 1); libreGo = [math]::Round($f / 1GB, 1)
                        pctLibre = if ($t -gt 0) { [int][math]::Round($f / $t * 100) } else { 0 }
                    }
                }
        )
        $r.disponible = $true
    }
    catch { $r.erreur = $_.Exception.Message }
    finally { if ($sess) { try { Remove-CimSession $sess -ErrorAction SilentlyContinue } catch {} } }
    return $r
}

function Get-MetriquesHote {
    param(
        [Parameter(Mandatory)][string]$Hote,
        [int]$DelaiSec = 8,
        [ValidateSet('Dcom', 'Wsman')][string]$Protocole = 'Dcom'
    )
    $ps = [powershell]::Create()
    # le jeu d'espaces d'exécution de Phare quand il existe (Phare.ps1, 02/11) :
    # pas d'instance neuve à chaque appel, et une portée locale à chaque tâche
    if ($script:PiscinePhare) { $ps.RunspacePool = $script:PiscinePhare }
    $null = $ps.AddScript([string]$script:TravailMetriques, $true).AddArgument($Hote).AddArgument([int][math]::Max(2, $DelaiSec - 1)).AddArgument($Protocole)
    $async = $ps.BeginInvoke()
    if (-not $async.AsyncWaitHandle.WaitOne([int]($DelaiSec * 1000))) {
        # arrêt asynchrone prévu par PowerShell (un bloc de script confié à
        # Task.Run s'exécutait hors de son espace d'exécution)
        try { $null = $ps.BeginStop($null, $null) } catch {}
        return [ordered]@{ disponible = $false; source = 'cim'; erreur = "Delai depasse ($DelaiSec s)"; disques = @() }
    }
    try { $out = $ps.EndInvoke($async) }
    catch { try { $ps.Dispose() } catch {}; return [ordered]@{ disponible = $false; source = 'cim'; erreur = $_.Exception.Message; disques = @() } }
    try { $ps.Dispose() } catch {}
    if ($out -and $out.Count) { return $out[0] }
    return [ordered]@{ disponible = $false; source = 'cim'; erreur = 'Resultat vide'; disques = @() }
}
