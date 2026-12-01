# Le PROFIL RÉSEAU (lot 170, 27/11/2026, sa demande : « mettre le projet sur GitHub, en pensant que si je l'installe ailleurs
# je n'aurai pas la même configuration réseau — les routeurs en .150, les communautés SNMP, NSClient++… »).
#
# Les CONVENTIONS D'ADRESSAGE d'un parc — ce que Phare devine d'une adresse — vivaient dans le code, aux valeurs de la FMT :
# routeur en .150 (adresses physiques .151 à .153), switchs en .231 à .237, téléphonie en 172.16.<n° du site>, zones des
# serveurs, DMZ, VPN des nomades, datacenters, routeurs à plusieurs VLAN, baux DHCP connus, lieu de la télé… Elles se
# règlent désormais ici, par ordre de priorité croissante :
#   1. des valeurs NEUTRES : aucune convention — Phare ne devine rien d'une adresse ;
#   2. donnees/profil-reseau.json : le profil du parc (modèle : profil-reseau.exemple.json, à la racine du dépôt) ;
#   3. la section « reseau » de config.json, s'il y en a une ;
#   4. les réglages historiques de config.json, toujours lus : decouverte.routeurs, decouverte.plageSwitchs,
#      decouverte.sousReseauxServeurs, datacenters.
# Rien de secret ici : le profil est publié dans l'état (champ « reseau ») pour que la page applique les mêmes conventions.
#
# Modèles d'adresse : « {n} » tient la place du numéro du site — « 10.10.{n}.0/24 » est le réseau du site n,
# « 172.16.{n}.0/24 » sa téléphonie, « 172.16.{n}.1 » son autocom. Un modèle vide désactive la convention.

function New-ProfilReseauNeutre {
    return [ordered]@{
        source      = 'neutre'
        # le routeur d'un site : son dernier octet (null : aucun) ; ses adresses physiques derrière une adresse partagée
        # (VRRP), sans port ouvert ; les réseaux où ce dernier octet n'est PAS un routeur (datacenter…) ; les routeurs qui
        # répondent sur plusieurs réseaux, à réunir sur une ligne : [{ nom ; interfaces : [[ip, libellé du VLAN], …] }]
        # (lot 191) lienMbps : le débit du lien d'un site vers l'extérieur (son abonnement), en Mb/s — la jauge « Lien du
        # site » du switch où est branché le routeur ; null : on la rapporte à la vitesse de la prise
        routeurs    = [ordered]@{ dernierOctet = $null; physiques = @(); exclus = @(); interfaces = @(); lienMbps = $null }
        # les équipements réseau d'un site : de .debut (le switch maître) à .fin (null : aucune convention)
        switchs     = [ordered]@{ debut = $null; fin = $null }
        # la téléphonie de chaque site (modèles, voir plus haut) et son numéro de VLAN
        telephonie  = [ordered]@{ site = ''; reseau = ''; autocom = ''; vlan = 100 }
        # les VLAN par défaut d'un site : son réseau, son Wi-Fi, son réseau usagers (box) — null : inconnu
        vlans       = [ordered]@{ site = 1; wifi = $null; usagers = $null }
        # où sont les serveurs (vide : partout — aucune restriction) ; la DMZ ; les réseaux VPN { cidr = nom }
        zonesServeurs = @()
        dmz         = @()
        vpn         = [ordered]@{}
        # les datacenters (voir config.exemple.json) et le témoin d'un cluster étiré (adresse, vide : aucun)
        datacenters = @()
        arbitre     = ''
        # des baux DHCP connus d'avance { ip = { mac ; nom ; fab ; reserve } }, pour des appareils sans autre identité
        baux        = [ordered]@{}
        # les noms à citer dans les consignes : le serveur qui héberge Phare, l'outil de mise à jour de ses conteneurs,
        # l'endroit d'où la GPO installe l'agent NSClient++, le lieu de la télé
        noms        = [ordered]@{ serveurPhare = ''; outilConteneurs = ''; kitAgent = ''; lieuTele = '' }
    }
}

# fusionne $Ajout dans $Base : un dictionnaire se fusionne clé par clé, le reste (listes, valeurs) remplace
function Merge-ProfilReseau {
    param($Base, $Ajout)
    if ($null -eq $Ajout) { return $Base }
    $cles = if ($Ajout -is [System.Collections.IDictionary]) { @($Ajout.Keys) } else { @($Ajout.PSObject.Properties.Name) }
    foreach ($k in $cles) {
        if ([string]$k -like '_*') { continue }   # « _aide », « _exemple » : des commentaires
        $v = if ($Ajout -is [System.Collections.IDictionary]) { $Ajout[$k] } else { $Ajout.$k }
        $estDico = ($v -is [System.Collections.IDictionary]) -or ($v -is [pscustomobject])
        if ($estDico -and $Base.Contains($k) -and ($Base[$k] -is [System.Collections.IDictionary]) -and $k -ne 'vpn' -and $k -ne 'baux') {
            $Base[$k] = Merge-ProfilReseau $Base[$k] $v
        }
        elseif ($estDico) {
            $d = [ordered]@{}
            $cs = if ($v -is [System.Collections.IDictionary]) { @($v.Keys) } else { @($v.PSObject.Properties.Name) }
            foreach ($c in $cs) { if ([string]$c -like '_*') { continue }; $d[[string]$c] = $(if ($v -is [System.Collections.IDictionary]) { $v[$c] } else { $v.$c }) }
            $Base[$k] = $d
        }
        else { $Base[$k] = $v }
    }
    return $Base
}

function Get-ProfilReseau {
    param($Config, [string]$Dossier)
    Set-StrictMode -Off
    $p = New-ProfilReseauNeutre
    $f = if ($Dossier) { Join-Path $Dossier 'profil-reseau.json' } else { '' }
    if ($f -and (Test-Path -LiteralPath $f)) {
        try { $p = Merge-ProfilReseau $p (Get-Content -LiteralPath $f -Raw -Encoding utf8 | ConvertFrom-Json); $p.source = 'donnees/profil-reseau.json' }
        catch { $p.source = "neutre (donnees/profil-reseau.json illisible : $($_.Exception.Message))" }
    }
    if ($Config -and ($Config.PSObject.Properties.Name -contains 'reseau') -and $Config.reseau) {
        $p = Merge-ProfilReseau $p $Config.reseau
        $p.source = $(if ($p.source -eq 'neutre') { 'config.json' } else { $p.source + ' + config.json' })
    }
    # les réglages historiques de config.json restent maîtres
    $dec = if ($Config -and ($Config.PSObject.Properties.Name -contains 'decouverte')) { $Config.decouverte } else { $null }
    if ($dec) {
        if (($dec.PSObject.Properties.Name -contains 'routeurs') -and $dec.routeurs) {
            if ($null -ne $dec.routeurs.dernierOctet) { $p.routeurs.dernierOctet = $dec.routeurs.dernierOctet }
            if ($dec.routeurs.PSObject.Properties.Name -contains 'exclus') { $p.routeurs.exclus = @($dec.routeurs.exclus | ForEach-Object { [string]$_ }) }
        }
        if (($dec.PSObject.Properties.Name -contains 'plageSwitchs') -and $dec.plageSwitchs -and $null -ne $dec.plageSwitchs.debut) {
            $p.switchs = [ordered]@{ debut = $dec.plageSwitchs.debut; fin = $dec.plageSwitchs.fin }
        }
        if (($dec.PSObject.Properties.Name -contains 'sousReseauxServeurs') -and @($dec.sousReseauxServeurs).Count) {
            $p.zonesServeurs = @($dec.sousReseauxServeurs | ForEach-Object { [string]$_ })
        }
    }
    if ($Config -and ($Config.PSObject.Properties.Name -contains 'datacenters') -and @($Config.datacenters).Count) { $p.datacenters = @($Config.datacenters) }
    # listes toujours des listes, nombres toujours des nombres (ou null)
    foreach ($k in 'physiques', 'exclus', 'interfaces') { $p.routeurs[$k] = @($p.routeurs[$k] | Where-Object { $null -ne $_ }) }
    foreach ($k in 'zonesServeurs', 'dmz', 'datacenters') { $p[$k] = @($p[$k] | Where-Object { $null -ne $_ }) }
    return $p
}

# un modèle « 172.16.{n}.1 » pour le numéro n ('' : pas de convention)
function Format-ModeleReseau {
    param([string]$Modele, [string]$Numero)
    if (-not $Modele -or -not $Numero -or $Modele -notmatch '\{n\}') { return '' }
    return $Modele.Replace('{n}', $Numero)
}
# le numéro qu'un modèle lit dans une adresse : « 10.10.{n}.0/24 » et « 10.10.36.0/24 » → « 36 » ('' : ne correspond pas)
function Get-NumeroModele {
    param([string]$Modele, [string]$Valeur)
    if (-not $Modele -or $Modele -notmatch '\{n\}') { return '' }
    $rx = '^' + ([regex]::Escape($Modele)).Replace('\{n}', '(\d+)').Replace('\{n\}', '(\d+)') + '$'
    $m = [regex]::Match([string]$Valeur, $rx)
    return $(if ($m.Success) { $m.Groups[1].Value } else { '' })
}

# ce que la page reçoit (rien de secret) : les conventions dont elle a besoin
function Get-ProfilReseauPublic {
    param($Profil)
    return [ordered]@{
        source = [string]$Profil.source
        routeurs = [ordered]@{ dernierOctet = $Profil.routeurs.dernierOctet; physiques = @($Profil.routeurs.physiques); interfaces = @($Profil.routeurs.interfaces); lienMbps = $Profil.routeurs.lienMbps }
        switchs = $Profil.switchs; telephonie = $Profil.telephonie; vlans = $Profil.vlans
        zonesServeurs = @($Profil.zonesServeurs); dmz = @($Profil.dmz); baux = $Profil.baux; noms = $Profil.noms
    }
}
