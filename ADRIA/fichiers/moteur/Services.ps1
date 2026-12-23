# Services.ps1 — quels services Windows surveiller sur quelle machine, sans
# rien configurer : on les déduit du RÔLE que le schéma réseau attribue au
# serveur (« AD », « DHCP », « RDS », « Backup Veeam »…) et de son type.
#
# L'agent NSClient++ répond, par le protocole que Phare parle déjà :
#   5&ShowAll&W32Time   ->  « 0& W32Time: Started »
#   service inexistant  ->  « 3& Failed to open service … »  (état 3 = inconnu)
# (mesuré sur SRV-CONSOLE le 2026-10-06). Un service attendu mais absent n'est
# donc pas une panne : c'est une déduction qui ne s'applique pas à ce serveur,
# affichée comme telle et jamais alertée. Seul un service INSTALLÉ et ARRÊTÉ
# déclenche une alerte.

# rôle documenté (expression régulière) -> services Windows
$script:SERVICES_PAR_ROLE = [ordered]@{
    '^AD$|annuaire|contr[ôo]leur de domaine' = @('NTDS', 'Netlogon', 'Kdc', 'DFSR', 'W32Time')
    '^DNS'                                   = @('DNS')
    '^DHCP'                                  = @('DHCPServer')
    '^RDS$|bureau.*distance'                 = @('TermService')
    'licences rds'                           = @('TermServLicensing')
    '^RDG$|passerelle rd'                    = @('TSGateway')
    '^Fichiers$|partage'                     = @('LanmanServer')
    '^SQL'                                   = @('MSSQLSERVER', 'SQLSERVERAGENT')
    '^WSUS'                                  = @('WsusService', 'W3SVC')
    '^Web$|^Intranet$|^IIS'                  = @('W3SVC')
    'veeam'                                  = @('VeeamBackupSvc')
    '^Hyper-V$'                              = @('vmms')
    'WDS'                                    = @('WDSServer')
    '^RADIUS$|^NPS$'                         = @('IAS')
    'impression|^Print'                      = @('Spooler')
    't[âa]ches planifi'                      = @('Schedule')
}

# le TYPE suffit parfois (un contrôleur de domaine non documenté reste un DC)
$script:SERVICES_PAR_TYPE = @{
    'Controleur de domaine' = @('NTDS', 'Netlogon', 'Kdc', 'DNS', 'DFSR', 'W32Time')
    'Base de donnees'       = @('MSSQLSERVER')
}

# (lot 89, 17/11) Services demandés à TOUS les serveurs Windows, gardés seulement là où ils sont
# installés : la synchronisation avec Microsoft 365 (Entra Connect, ex-Azure AD Connect) tourne sur
# AD1 aujourd'hui, mais rien ne dit qu'elle y restera. Ailleurs, l'agent répond « absent » : ni
# alerte (comme tout service absent), ni ligne dans la fiche (app.js les retire). Noms relevés sur
# AD1 par l'agent le 17/11 (le service de mise à jour est AzureADConnectAgentUpdater, sans « Svc »).
$script:SERVICES_SI_PRESENTS = @('ADSync', 'AzureADConnectAuthenticationAgent', 'AzureADConnectAgentUpdater', 'MSSQLSERVER', 'MSSQL$SQLEXPRESS')
# (lot 249, 08/12) SQL Server aussi, instance par défaut et instance Express : une base ajoutée sur un serveur
# (SRV-INTEROP, EAI/DLU) n'ouvre souvent aucun port au réseau — Phare ne la voyait pas. Relevé le 08/12 par
# l'agent : MSSQL$SQLEXPRESS démarré sur MAJ-AV, LIC-BROK-2019, CHARLEMAGNE et SRV-INTEROP ; MSSQLSERVER sur
# aucun des serveurs lus. La base interne de Windows (MSSQL$MICROSOFT##WID) est écartée : arrêtée à dessein sur
# SRV-CONSOLE et RDS1. L'agent SQL n'est pas demandé : arrêté, c'est l'ordinaire d'une édition Express.
$script:TYPES_SERVEUR_WINDOWS = @('Serveur Windows', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur')

# gravité d'un service arrêté : critique par défaut ; la mise à jour de l'agent peut attendre
$script:GRAVITE_SERVICES = @{ 'AzureADConnectAgentUpdater' = 'alerte' }
function Get-GraviteService {
    param([string]$Nom)
    if ($script:GRAVITE_SERVICES.ContainsKey($Nom)) { return $script:GRAVITE_SERVICES[$Nom] }
    return 'critique'
}

# libellés lisibles : « NTDS arrêté » ne parle pas à tout le monde
$script:LIBELLES_SERVICES = @{
    'NTDS' = 'Annuaire Active Directory'; 'Netlogon' = 'Ouverture de session réseau'; 'Kdc' = 'Kerberos'
    'DFSR' = 'Réplication SYSVOL (DFS-R)'; 'W32Time' = 'Synchronisation de l''heure'; 'DNS' = 'Serveur DNS'
    'DHCPServer' = 'Serveur DHCP'; 'TermService' = 'Bureau à distance'; 'TermServLicensing' = 'Licences RDS'
    'TSGateway' = 'Passerelle Bureau à distance'; 'LanmanServer' = 'Partage de fichiers'
    'MSSQLSERVER' = 'SQL Server'; 'MSSQL$SQLEXPRESS' = 'SQL Server Express'; 'SQLSERVERAGENT' = 'Agent SQL Server'; 'WsusService' = 'WSUS'
    'W3SVC' = 'Serveur web IIS'; 'VeeamBackupSvc' = 'Sauvegarde Veeam'; 'vmms' = 'Hyper-V'
    'WDSServer' = 'Déploiement WDS'; 'IAS' = 'RADIUS (NPS)'; 'Spooler' = 'Impression'; 'Schedule' = 'Tâches planifiées'
    'ADSync' = 'Synchronisation Microsoft 365 (Entra Connect)'
    'AzureADConnectAuthenticationAgent' = 'Authentification Microsoft 365 (agent d''authentification directe)'
    'AzureADConnectAgentUpdater' = 'Mise à jour de l''agent Entra Connect'
}

# Compteurs de performance lus par défaut sur les serveurs Windows. Deux
# seulement, choisis parce qu'ils signalent des pannes que ni la RAM ni le CPU
# ne montrent : un stockage saturé (SimpliVity, NAS, disque en fin de vie) et
# une mémoire qui déborde sur le disque.
#
# L'AGENT TRONQUE LES COMPTEURS À L'ENTIER (mesuré : « Avg. Disk sec/Transfer »
# rend toujours « 0 »). Toute grandeur fractionnaire est donc illisible ; on
# prend l'occupation du disque, complément de « % Idle Time ». Trois
# échantillons à une seconde d'écart, moyennés : un pic isolé n'est pas une
# saturation.
$script:COMPTEURS_DEFAUT = @(
    [ordered]@{ nom = 'Occupation disque'; chemin = '\PhysicalDisk(_Total)\% Idle Time'; unite = '%'; complementA = 100; echantillons = 3; seuilAlerte = 85; seuilCritique = 97 }
    [ordered]@{ nom = 'Fichier d''échange'; chemin = '\Paging File(_Total)\% Usage'; unite = '%'; seuilAlerte = 80; seuilCritique = 95 }
)

function Get-LibelleService {
    param([string]$Nom)
    if ($script:LIBELLES_SERVICES.ContainsKey($Nom)) { return $script:LIBELLES_SERVICES[$Nom] }
    return $Nom
}

# Services à interroger sur une machine : rôles documentés + type, plus ce que
# config.json ajoute (« services.parMachine » par nom ou adresse, « services.parRole »),
# moins ce qu'elle exclut (« services.ignorer »).
function Get-ServicesAttendus {
    param([Parameter(Mandatory)]$Enreg, $Config)
    Set-StrictMode -Off
    $res = [System.Collections.Generic.List[string]]::new()
    $ajout = { param($n) if ($n -and -not $res.Contains([string]$n)) { $res.Add([string]$n) } }
    $sc = if ($Config -and ($Config.PSObject.Properties.Name -contains 'services')) { $Config.services } else { $null }
    if ($sc -and $sc.PSObject.Properties.Name -contains 'parRoleActif' -and $sc.parRoleActif -eq $false) { }
    else {
        foreach ($role in @($Enreg.roles)) {
            if (-not $role) { continue }
            foreach ($motif in $script:SERVICES_PAR_ROLE.Keys) {
                if ([string]$role -match "(?i)$motif") { foreach ($s in $script:SERVICES_PAR_ROLE[$motif]) { & $ajout $s } }
            }
            if ($sc -and $sc.parRole) {
                foreach ($p in $sc.parRole.PSObject.Properties) { if ([string]$role -eq $p.Name) { foreach ($s in @($p.Value)) { & $ajout $s } } }
            }
        }
        $t = [string]$Enreg.type
        if ($script:SERVICES_PAR_TYPE.ContainsKey($t)) { foreach ($s in $script:SERVICES_PAR_TYPE[$t]) { & $ajout $s } }
        # (lot 89) Microsoft 365 : sur tout serveur Windows, gardé là où il est installé
        if ($t -in $script:TYPES_SERVEUR_WINDOWS) { foreach ($s in $script:SERVICES_SI_PRESENTS) { & $ajout $s } }
    }
    if ($sc -and $sc.parMachine) {
        $cles = @([string]$Enreg.ip, ([string]$Enreg.nom).ToLowerInvariant(), (([string]$Enreg.nom) -split '\.')[0].ToLowerInvariant())
        foreach ($p in $sc.parMachine.PSObject.Properties) {
            if ($cles -contains $p.Name.ToLowerInvariant()) { foreach ($s in @($p.Value)) { & $ajout $s } }
        }
    }
    if ($sc -and $sc.ignorer) { foreach ($s in @($sc.ignorer)) { [void]$res.Remove([string]$s) } }
    # un nom de service ne contient ni « & » ni saut de ligne : il partirait
    # tel quel dans la requête de l'agent
    return @($res | Where-Object { $_ -match '^[A-Za-z0-9_.$ -]{1,80}$' })
}

# (ADRIA, 23/12) une machine virtuelle se reconnaît à sa carte réseau (Hyper-V, VMware, KVM, Xen)
function Test-ServeurPhysique {
    param($Enreg)
    Set-StrictMode -Off
    if (([string]$Enreg.mac -replace '[^0-9A-Fa-f]', '') -match '^(00155D|005056|000C29|000569|001C14|525400|00163E)') { return $false }
    return ([string]$Enreg.fabricant -notmatch '(?i)microsoft|vmware|qemu|xensource')
}

function Get-CompteursAttendus {
    param([Parameter(Mandatory)]$Enreg, $Config)
    Set-StrictMode -Off
    $estServeur = [string]$Enreg.type -in @('Serveur Windows', 'Controleur de domaine', 'Base de donnees', 'Hyperviseur', 'Serveur web')
    $ag = if ($Config -and ($Config.PSObject.Properties.Name -contains 'agent')) { $Config.agent } else { $null }
    $liste = if ($ag -and $ag.PSObject.Properties.Name -contains 'compteurs') { @($ag.compteurs) } else { $script:COMPTEURS_DEFAUT }
    if (-not $estServeur) { return @() }
    # (ADRIA, 23/12, « et pour la consommation des PC et serveurs ? un graphique pour chacun ») la puissance du SERVEUR ENTIER, que
    # sa carte de gestion (iLO, iDRAC) donne à Windows : compteur « Power Meter », en milliwatts. Vérifié sur SRV-SAUVEGARDE : 262 W,
    # comme son iLO. Une machine virtuelle n'a pas d'alimentation à elle : on ne le lui demande pas.
    if (Test-ServeurPhysique $Enreg) { $liste = @($liste) + @([ordered]@{ nom = 'Consommation'; chemin = '\Power Meter(_Total)\Power'; unite = 'W'; facteur = 0.001 }) }
    return @($liste | Where-Object { $_ -and $_.chemin -and ([string]$_.chemin) -notmatch '[&\r\n]' })
}

# Interprète la réponse de l'agent à « 5&ShowAll&<service> ».
function ConvertFrom-EtatService {
    param([string]$Reponse)
    if (-not $Reponse) { return 'inconnu' }
    if ($Reponse -notmatch '^\s*(\d)\s*&\s*(.*)$') { return 'inconnu' }
    $code = [int]$Matches[1]; $txt = $Matches[2]
    if ($txt -match '(?i)failed to open|n.existe pas|does not exist|not found') { return 'absent' }
    if ($txt -match '(?i):\s*(start|stop|continue|pause) pending') { return 'transition' }
    if ($txt -match '(?i):\s*(started|running)\b') { return 'demarre' }
    if ($txt -match '(?i):\s*(stopped|paused)\b') { return 'arrete' }
    switch ($code) { 0 { return 'demarre' } 2 { return 'arrete' } default { return 'inconnu' } }
}
