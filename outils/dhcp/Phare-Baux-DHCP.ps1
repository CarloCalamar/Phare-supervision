# Phare : envoie à Phare les baux DHCP de ce serveur (lot 117, 24/11/2026)
#
# Posé par Installer-Phare-Baux-DHCP.ps1 sur AD1 (et sur AD2 s'il tient des baux qu'AD1 n'a pas) : une tâche planifiée
# le lance toutes les 15 minutes sous le compte SYSTEM. Il lit les étendues et les baux ACTIFS de CE serveur (lecture
# seule) et les envoie à Phare en HTTPS, avec le jeton de phare-dhcp-jeton.txt. Phare n'a aucun droit sur le DHCP : il
# ne reçoit que ce qu'on lui envoie.
#
# Vie privée : une adresse MAC tirée au hasard (téléphones, tablettes) part sans le nom que l'appareil se donne.
# Rien n'est envoyé si la lecture du DHCP échoue : un bail absent de l'envoi disparaîtrait de Phare.
#
# Le dernier passage se lit dans phare-dhcp-dernier.txt, à côté de ce script (et dans le code de retour de la tâche).
# Pour voir ce qui partirait sans rien envoyer :  powershell -ExecutionPolicy Bypass -File Phare-Baux-DHCP.ps1 -Essai
#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$Phare = 'https://phare.exemple.local',
    [string]$Dossier = $PSScriptRoot,
    [switch]$Essai
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy   # adresse interne : jamais par un mandataire

function Write-Resultat {
    param([string]$Texte, [switch]$Echec)
    $ligne = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $(if ($Echec) { 'ÉCHEC' } else { 'OK' }) + '  ' + $Texte
    if (-not $Essai) {
        try { [IO.File]::WriteAllText((Join-Path $Dossier 'phare-dhcp-dernier.txt'), $ligne + "`r`n", (New-Object System.Text.UTF8Encoding $true)) } catch {}
    }
    Write-Output $ligne
}

try {
    # ---- le jeton
    $cheminJeton = Join-Path $Dossier 'phare-dhcp-jeton.txt'
    $jeton = ''
    if (Test-Path -LiteralPath $cheminJeton) { $jeton = ([IO.File]::ReadAllText($cheminJeton)).Trim() }
    if ($jeton.Length -lt 32 -and -not $Essai) { throw "le jeton manque ou est trop court : $cheminJeton" }

    # ---- les baux actifs de toutes les étendues
    if (-not (Get-Module -ListAvailable -Name DhcpServer)) { throw "le module PowerShell DhcpServer manque sur ce serveur (Install-WindowsFeature RSAT-DHCP)" }
    Import-Module DhcpServer -ErrorAction Stop
    $etendues = @(Get-DhcpServerv4Scope -ErrorAction Stop)
    if (-not $etendues.Count) { throw "ce serveur DHCP n'a aucune étendue : rien à envoyer" }
    $baux = New-Object 'System.Collections.Generic.List[object]'
    $echecs = New-Object 'System.Collections.Generic.List[string]'
    foreach ($e in $etendues) {
        try { $lus = @(Get-DhcpServerv4Lease -ScopeId $e.ScopeId -ErrorAction Stop) }
        catch { $echecs.Add([string]$e.ScopeId); continue }
        foreach ($b in $lus) {
            $etat = [string]$b.AddressState
            if ($etat -ne 'Active' -and $etat -ne 'ActiveReservation') { continue }
            $mac = ([string]$b.ClientId -replace '[^0-9A-Fa-f]', '').ToLowerInvariant()
            if ($mac.Length -ne 12) { continue }   # un identifiant qui n'est pas une adresse MAC Ethernet
            $ligne = [ordered]@{ ip = [string]$b.IPAddress; mac = $mac; etat = $etat }
            # une adresse MAC tirée au hasard (bit « administrée localement ») : un téléphone, une tablette ; sans son nom
            $privee = ([Convert]::ToInt32($mac.Substring(0, 2), 16) -band 2) -eq 2
            if (-not $privee -and $b.HostName) { $ligne['nom'] = [string]$b.HostName }
            if ($b.LeaseExpiryTime) { $ligne['expire'] = ([datetime]$b.LeaseExpiryTime).ToString('yyyy-MM-ddTHH:mm:ss') }
            $baux.Add($ligne)
        }
    }
    if (-not $baux.Count) { throw "aucun bail actif lu ($($echecs.Count) étendue(s) en échec sur $($etendues.Count)) : rien n'est envoyé" }
    if ($echecs.Count -gt [math]::Max(1, [math]::Floor($etendues.Count / 10))) { throw "$($echecs.Count) étendues sur $($etendues.Count) n'ont pas pu être lues ($($echecs -join ', ')) : rien n'est envoyé" }

    # ---- l'envoi, en JSON compact (au-delà d'1 Mo, le mandataire HTTPS de Phare le refuserait)
    $corps = ConvertTo-Json -Compress -Depth 4 -InputObject ([ordered]@{ serveur = $env:COMPUTERNAME; genere = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss'); baux = $baux.ToArray() })
    $octets = [Text.Encoding]::UTF8.GetBytes($corps)
    $ko = [math]::Round($octets.Length / 1024)
    $bilan = "$($baux.Count) baux actifs de $($etendues.Count) étendues ($ko Ko)"
    if ($echecs.Count) { $bilan += ", sans les étendues illisibles $($echecs -join ', ')" }
    if ($Essai) { Write-Resultat "$bilan : essai, rien n'est envoyé"; exit 0 }

    try {
        $rep = Invoke-RestMethod -Uri ($Phare.TrimEnd('/') + '/api/dhcp') -Method Post -Body $octets -ContentType 'application/json; charset=utf-8' -Headers @{ 'X-Phare-Jeton' = $jeton } -TimeoutSec 60 -UseBasicParsing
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
            if ($code -eq 413) { $motif += " : l'envoi de $ko Ko dépasse la limite du mandataire" }
            elseif ($code -eq 404) { $motif += " : la réception n'est pas activée dans Phare" }
            elseif ($code -eq 403) { $motif += " : le jeton ou l'adresse de ce serveur n'est pas celui que Phare attend" }
        }
        elseif ($motif -match 'SSL|TLS|certificat|trust') { $motif += " (ce serveur ne reconnaît pas le certificat de Phare : l'autorité de certification de votre domaine doit être dans les autorités racines de confiance de l'ordinateur)" }
        throw "$bilan, mais $motif"
    }
    Write-Resultat "$bilan envoyés à Phare : $([int]$rep.gardes) gardés$(if ([int]$rep.ecartes) { ", $([int]$rep.ecartes) écartés" })"
    exit 0
}
catch {
    Write-Resultat -Echec ([string]$_.Exception.Message)
    exit 1
}
