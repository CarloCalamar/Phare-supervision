<#
  Installer-NSClient.ps1 - met NSClient++ 0.28.1 sur ce serveur, pour Phare. A poser, avec le MSI, dans le partage d'ou une GPO le lance au demarrage des serveurs.

  A poser dans le meme dossier que NSCP-0.28.1-x64.msi. Aucun mot de passe en clair ici ni
  sur le partage. D'ou vient le mot de passe de l'agent :
    - un agent est deja en place : son mot de passe est repris de son nsclient.ini (en clair, ou
      son empreinte hachee telle quelle, depuis le 03/12) ;
    - aucun agent : l'empreinte HACHEE du mot de passe (mdp-hache.txt, a cote de ce script)
      est posee dans la configuration neuve - sans ce fichier, le serveur n'est pas touche ;
    - quand mdp-hache.txt existe, TOUS les serveurs finissent avec cette meme empreinte :
      celle du mot de passe que Phare utilise.
  Options (a la main, en administrateur) :
    -Publier   sur un serveur DEJA en 0.27.0 que Phare lit : ecrit mdp-hache.txt a cote du script ;
    -Demander  demande le mot de passe au clavier (un serveur a part, un autre domaine).

  Ce qu'il fait : rien si la 0.27.0 est deja la ; sinon il met de cote l'ancienne configuration
  (sans ses mots de passe), installe le programme, les controles et check_nt - ni console web, ni
  NRPE -, n'autorise que Phare ($phare, a regler en tete du script) et n'ouvre le port 12489 qu'a lui. L'installeur
  remplace lui-meme une ancienne version (0.3 a 0.26) ; s'il echoue, l'ancienne configuration est
  remise. Le code 3010 (redemarrage demande) est normal : le redemarrage de la nuit le regle.

  Journal : C:\Windows\Temp\nscp-phare.log (et nscp-msi.log pour le detail de l'installeur).
  Compatible Windows PowerShell 4.0 (Windows Server 2012 R2) et suivants.
#>
param([switch]$Demander, [switch]$Publier)

$ErrorActionPreference = 'Stop'
$version = '0.28.1'
$phare   = 'A.B.C.D'   # A REGLER : l'adresse IP de votre serveur Phare (seule autorisee : allowed hosts et pare-feu)
$ici     = Split-Path -Parent $MyInvocation.MyCommand.Path
$msi     = Join-Path $ici ("NSCP-{0}-x64.msi" -f $version)
$hacheF  = Join-Path $ici 'mdp-hache.txt'
$dossier = Join-Path $env:ProgramFiles 'NSClient++'
$ini     = Join-Path $dossier 'nsclient.ini'
$journal = Join-Path $env:windir 'Temp\nscp-phare.log'
$latin1  = [Text.Encoding]::GetEncoding(28591)   # un octet = un caractere : les fichiers relus sont rendus a l'identique
# (03/12, « il n'a pas l'air de s'installer ») lance a la main, il dit ce qu'il fait ; par la GPO (compte SYSTEM, sans
# session), il ne parle qu'au journal
$bavard  = [bool]($Demander -or $Publier -or [Environment]::UserInteractive)

function Noter([string]$texte) {
    try { Add-Content -Path $journal -Value ("{0} {1}" -f (Get-Date -Format s), $texte) -Encoding ASCII } catch { }
    if ($bavard) { Write-Host $texte }
}

# (17/11) Au demarrage du serveur, le service nscp peut etre encore " en cours " (demarrage ou arret) :
# LIC-BROK-2019 a echoue la nuit du 17/11 sur "Impossible d'arreter le service nscp" en pleine relance,
# l'agent est reste arrete et la regle de pare-feu n'a pas ete posee. On attend donc que le service se
# pose (2 min au plus) et la relance ne leve jamais d'erreur.
function Attendre-Nscp {
    $s = $null
    for ($i = 0; $i -lt 24; $i++) {
        $s = Get-Service nscp -ErrorAction SilentlyContinue
        if (-not $s) { return 'absent' }
        if ($s.Status -eq 'Running' -or $s.Status -eq 'Stopped') { return [string]$s.Status }
        Start-Sleep -Seconds 5
    }
    return [string]$s.Status
}
function Relancer-Nscp {
    if ((Attendre-Nscp) -eq 'absent') { return $false }
    try { Stop-Service nscp -Force -ErrorAction Stop } catch {
        # arret refuse : le processus est tue, le gestionnaire de services voit alors le service arrete
        Get-Process nscp -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    $null = Attendre-Nscp
    for ($i = 0; $i -lt 6; $i++) {
        try { Start-Service nscp -ErrorAction Stop } catch { }
        if ((Attendre-Nscp) -eq 'Running') { return $true }
        Start-Sleep -Seconds 5
    }
    return $false
}
function Ouvrir-Port {
    Get-NetFirewallRule -DisplayName 'NSClient++ pour Phare' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -DisplayName 'NSClient++ pour Phare' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 12489 -RemoteAddress $phare | Out-Null
}

# le mot de passe d'un nsclient.ini : celui du serveur check_nt s'il en a un a lui, sinon le mot de passe commun
function Lire-MotDePasse([string]$texte) {
    $trouves = @{}
    $section = ''
    foreach ($ligne in ($texte -split "`r?`n")) {
        $l = $ligne.Trim()
        if ($l -match '^\[(.+)\]$') { $section = $Matches[1].Trim(); continue }
        if ($l -match '^password\s*=\s*(.*)$' -and -not $trouves.ContainsKey($section)) { $trouves[$section] = $Matches[1].Trim() }
    }
    foreach ($s in '/settings/NSClient/server', '/settings/default') {
        if ($trouves.ContainsKey($s) -and $trouves[$s]) { return $trouves[$s] }
    }
    return ''
}

# le texte d'un nsclient.ini ou le mot de passe commun vaut l'empreinte donnee : la ligne est posee
# juste sous [/settings/default] (creee au besoin), toute autre ligne "password" de cette section
# et celle du serveur check_nt sont retirees ; le reste est rendu tel quel
function Poser-Empreinte([string]$texte, [string]$empreinte) {
    $fin = "`r`n"; if ($texte -notmatch "`r`n" -and $texte -match "`n") { $fin = "`n" }
    $sortie = New-Object System.Collections.Generic.List[string]
    $section = ''; $pose = $false
    foreach ($ligne in ($texte -split "`r?`n")) {
        $l = $ligne.Trim()
        if ($l -match '^\[(.+)\]$') {
            $section = $Matches[1].Trim()
            $sortie.Add($ligne)
            if ($section -eq '/settings/default' -and -not $pose) { $sortie.Add("password = $empreinte"); $pose = $true }
            continue
        }
        if ($l -match '^password\s*=' -and ($section -eq '/settings/default' -or $section -eq '/settings/NSClient/server')) { continue }
        $sortie.Add($ligne)
    }
    if (-not $pose) {
        if ($sortie.Count -and $sortie[$sortie.Count - 1].Trim()) { $sortie.Add('') }
        $sortie.Add('[/settings/default]'); $sortie.Add("password = $empreinte"); $sortie.Add('')
    }
    return ($sortie -join $fin)
}

function Lire-Empreinte {
    if (-not (Test-Path $hacheF)) { return '' }
    $e = ([IO.File]::ReadAllText($hacheF)).Trim()
    if ($e -match '^pbkdf2-sha256\$\S+$') { return $e }
    Noter "mdp-hache.txt ne contient pas une empreinte pbkdf2-sha256 : ignore"
    return ''
}

# (le fichier peut etre lance "point" par un banc d'essai, pour ses seules fonctions)
if ($env:NSCP_ESSAI_FONCTIONS -eq '1') { return }

# l'adresse de Phare doit etre reglee (en tete du script) : sans elle, l'agent n'autoriserait personne
if ($phare -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { Noter ("ECHEC : l'adresse de Phare n'est pas reglee en tete du script (" + '$phare' + " vaut encore '$phare')"); exit 1 }

try {
    $cles = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $installes = @(Get-ItemProperty $cles -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like 'NSClient++*' })
    $aJour = [bool]@($installes | Where-Object { $_.PSObject.Properties['DisplayVersion'] -and ([string]$_.DisplayVersion) -like "$version*" }).Count

    # -Publier : l'empreinte hachee du mot de passe de CE serveur, pour les serveurs sans agent
    if ($Publier) {
        if (-not $aJour -or -not (Test-Path $ini)) { throw "ce serveur n'est pas en $version : lancer -Publier sur un serveur deja migre, que Phare lit" }
        $e = Lire-MotDePasse ($latin1.GetString([IO.File]::ReadAllBytes($ini)))
        if ($e -notmatch '^pbkdf2-sha256\$\S+$') { throw "le mot de passe de ce serveur n'est pas hache dans nsclient.ini : rien n'est publie" }
        [IO.File]::WriteAllText($hacheF, $e, [Text.Encoding]::ASCII)
        Write-Host "Empreinte publiee dans $hacheF ($($e.Length) caracteres). Ce n'est pas le mot de passe : elle ne permet pas de se connecter."
        exit 0
    }

    # 0. reserve aux serveurs : un poste qui recevrait la strategie par erreur n'est pas touche
    $os = Get-WmiObject Win32_OperatingSystem
    if ($os.ProductType -eq 1 -and -not $Demander) {
        # (04/12) lance a la main depuis un poste (le partage NETLOGON ouvert sur son PC) : il le dit, au lieu de sortir sans un mot
        if ($bavard) { Write-Host "Ce poste ($env:COMPUTERNAME) n'est pas un serveur : rien n'est fait. A lancer SUR le serveur (bureau a distance), en administrateur." }
        exit 0
    }
    if ($bavard) { Write-Host "NSClient++ $version pour Phare ($phare) sur $env:COMPUTERNAME - journal : $journal" }

    # 1. deja fait ? On repare seulement ce qu'une installation interrompue a pu laisser (17/11) : la regle
    #    de pare-feu et le service arrete. Rien n'est note au journal quand tout est en ordre.
    if ($aJour) {
        $repare = @()
        if (-not (Get-NetFirewallRule -DisplayName 'NSClient++ pour Phare' -ErrorAction SilentlyContinue)) { Ouvrir-Port; $repare += 'regle de pare-feu posee' }
        if ((Attendre-Nscp) -eq 'Stopped') {
            try { Start-Service nscp -ErrorAction Stop } catch { }
            $repare += $(if ((Attendre-Nscp) -eq 'Running') { 'service nscp redemarre' } else { 'ATTENTION : le service nscp ne demarre pas' })
        }
        if ($repare.Count) { Noter ("deja en $version : " + ($repare -join ' ; ')) }
        elseif ($bavard) { Write-Host "NSClient++ $version est deja installe sur ce serveur : rien a faire (pour une autre version, changer `$version en tete du script et poser son MSI a cote)." }
        exit 0
    }

    # 2. le MSI (au demarrage, le reseau peut tarder un peu)
    for ($i = 0; $i -lt 12 -and -not (Test-Path $msi); $i++) { Start-Sleep -Seconds 5 }
    if (-not (Test-Path $msi)) { throw "MSI introuvable : $msi" }

    # 3. le mot de passe : demande au clavier, repris de l'agent en place, ou l'empreinte publiee
    $ancienOctets = $null; $ancien = ''
    if (Test-Path $ini) { $ancienOctets = [IO.File]::ReadAllBytes($ini); $ancien = $latin1.GetString($ancienOctets) }
    $empreinte = ''; if (-not $Demander) { $empreinte = Lire-Empreinte }
    $mdp = ''; $origine = ''
    if ($Demander) {
        $saisie = Read-Host 'Mot de passe des agents (celui que Phare utilise)' -AsSecureString
        $mdp = (New-Object System.Net.NetworkCredential('', $saisie)).Password; $origine = 'saisi au clavier'
    }
    else {
        $local = Lire-MotDePasse $ancien
        if ($local -and $local -notlike 'pbkdf2-*' -and $local -match '^[\x21-\x7E]+$' -and -not $local.Contains('"')) { $mdp = $local; $origine = "repris de l'agent en place" }
        # (03/12) une MISE A JOUR d'un agent dont le mot de passe est deja hache : son empreinte est reprise telle quelle (le meme
        # mot de passe pour Phare), sans mdp-hache.txt — avant, le script s'arretait la sans rien dire
        elseif ($local -match '^pbkdf2-sha256\$\S+$') { $empreinte = $local; $mdp = 'T' + [guid]::NewGuid().ToString('N'); $origine = "empreinte reprise de l'agent en place" }
        elseif ($empreinte) { $mdp = 'T' + [guid]::NewGuid().ToString('N'); $origine = 'empreinte publiee (mdp-hache.txt)' }
    }
    if (-not $mdp) { Noter "ni agent en place dont reprendre le mot de passe, ni mdp-hache.txt a cote du script : rien n'est fait (voir -Publier, ou -Demander)"; exit 0 }
    if ($mdp -notmatch '^[\x21-\x7E]+$' -or $mdp.Contains('"')) { Noter "mot de passe avec un guillemet, un espace ou un caractere accentue : installation a faire autrement"; exit 0 }

    $avant = ($installes | ForEach-Object { "$($_.DisplayName) $($_.DisplayVersion)" }) -join ', '
    Noter ("debut : " + $(if ($avant) { "en place : $avant" } else { "aucune version installee" }) + $(if ($ancien) { ", un nsclient.ini existe" } else { "" }) + " ; mot de passe : $origine")

    # 4. l'ancienne configuration mise de cote, sans ses mots de passe : l'installeur en ecrit une neuve
    $copie = "$ini.avant-$version"
    if ($ancien) {
        $sansMdp = (($ancien -split "`r?`n") | ForEach-Object { if ($_ -match '^\s*(obfuscated[ _])?password\s*=') { ($_ -replace '=.*$', '= (retire)') } else { $_ } }) -join "`r`n"
        [IO.File]::WriteAllText($copie, $sansMdp, $latin1); Remove-Item $ini -Force
    }

    # 5. l'installation
    # (04/12, code 1603 sur SRV-CONSOLE) depuis la 0.28, les bibliotheques Visual C++ sont une fonctionnalite a part du MSI
    # (« VCRuntime ») : sans elle, nscp.exe ne demarre pas pendant l'installation (il ecrit la configuration) et le MSI echoue.
    # Elle n'existe pas dans les MSI d'avant : la demander a une 0.27 ferait echouer celle-ci.
    $fonctions = 'MainProgram,CheckPlugins,NSCPlugins'
    try { if ([version]$version -ge [version]'0.28.0') { $fonctions = 'MainProgram,VCRuntime,CheckPlugins,NSCPlugins' } } catch { }
    $journalMsi = Join-Path $env:windir 'Temp\nscp-msi.log'
    $arguments = '/i "{0}" /qn /norestart /l*v "{1}" ADDLOCAL={4} CONF_NSCLIENT=1 CONF_CHECKS=1 ALLOWED_HOSTS=127.0.0.1,{2} NSCLIENT_PWD="{3}"' -f $msi, $journalMsi, $phare, $mdp, $fonctions
    $p = Start-Process msiexec.exe -ArgumentList $arguments -Wait -PassThru
    if (0, 3010 -notcontains $p.ExitCode) {
        if ($ancienOctets) { [IO.File]::WriteAllBytes($ini, $ancienOctets); Remove-Item $copie -Force -ErrorAction SilentlyContinue; Start-Service nscp -ErrorAction SilentlyContinue }
        # (04/12) ce que l'installeur dit juste avant son echec (« Return value 3 ») : affiche et note, sans aller lire le journal
        $extrait = ''
        try {
            $lignes = @(Get-Content $journalMsi -Encoding Unicode -ErrorAction Stop)
            $n = ($lignes | Select-String -Pattern 'Return value 3' | Select-Object -First 1)
            if ($n) {
                $de = [math]::Max(0, $n.LineNumber - 40)
                $extrait = (@($lignes[$de..($n.LineNumber - 1)] | Where-Object { $_ -match 'Error|Erreur|CustomAction|failed|echec|Note: 1:|1603|2711|1920|1923|1722' } | Select-Object -Last 8) -join "`r`n")
            }
        } catch { }
        if ($extrait -and $bavard) { Write-Host "Ce que dit l'installeur avant son echec :"; Write-Host $extrait }
        throw "l'installeur a rendu le code $($p.ExitCode) (detail : $journalMsi) ; l'ancienne configuration est remise" + $(if ($extrait) { "`r`n$extrait" } else { '' })
    }

    # 6. l'empreinte publiee : le meme mot de passe que Phare, sur tous les serveurs
    $pose = ''
    if ($empreinte -and (Test-Path $ini)) {
        $neuf = $latin1.GetString([IO.File]::ReadAllBytes($ini))
        if ((Lire-MotDePasse $neuf) -ne $empreinte) {
            [IO.File]::WriteAllText($ini, (Poser-Empreinte $neuf $empreinte), $latin1)
            $pose = ' ; empreinte publiee posee'
            if (-not (Relancer-Nscp)) { $pose += ' ; ATTENTION : le service nscp ne redemarre pas' }
        }
    }

    # 7. le port 12489 : pour Phare seulement
    Ouvrir-Port

    # 8. plus de mot de passe en clair dans le dossier (copies de l'installeur comprises)
    $enClair = $false
    Get-ChildItem $dossier -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '\.(ini|bak|old|backup)(\.|$)' -and $_.Length -lt 5MB } | ForEach-Object {
        $t = $latin1.GetString([IO.File]::ReadAllBytes($_.FullName))
        if ($t.Contains($mdp)) {
            if ($_.FullName -eq $ini) { $enClair = $true }
            else { [IO.File]::WriteAllText($_.FullName, $t.Replace($mdp, '(retire)'), $latin1) }
        }
    }

    # 9. le resultat (un service laisse arrete par l'installeur est demarre)
    if ((Attendre-Nscp) -eq 'Stopped') { try { Start-Service nscp -ErrorAction Stop } catch { } }
    Start-Sleep -Seconds 5
    $service = Get-Service nscp -ErrorAction SilentlyContinue
    $ecoute = [bool](Get-NetTCPConnection -LocalPort 12489 -State Listen -ErrorAction SilentlyContinue)
    $restes = @(Get-ItemProperty $cles -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like 'NSClient++*' -and -not (([string]$_.DisplayVersion) -like "$version*") })
    Noter ("NSClient++ $version installe (code $($p.ExitCode)" + $(if ($p.ExitCode -eq 3010) { ", redemarrage a venir" } else { "" }) + ")$pose ; service : " + $(if ($service) { [string]$service.Status } else { "absent" }) + " ; port 12489 : " + $(if ($ecoute) { "en ecoute" } else { "ferme" }) +
        $(if ($restes.Count) { " ; ATTENTION : une ancienne version reste inscrite (" + (($restes | ForEach-Object { $_.DisplayVersion }) -join ', ') + ")" } else { "" }) +
        $(if ($enClair) { " ; ATTENTION : le mot de passe est encore en clair dans nsclient.ini" } else { "" }))
}
catch {
    Noter ("ECHEC : " + $_.Exception.Message)
    # (17/11) jamais un agent laisse arrete derriere un echec
    try { if ((Test-Path $ini) -and (Attendre-Nscp) -eq 'Stopped') { Start-Service nscp -ErrorAction Stop; Noter "service nscp redemarre apres l'echec" } } catch { }
    if ($bavard) { exit 1 }
}