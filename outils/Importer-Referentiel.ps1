# Importer-Referentiel.ps1
# -------------------------------------------------------------------------
# Lit le schema reseau de la fondation (document HTML) et en extrait le
# REFERENTIEL DOCUMENTE vers Phare\donnees\referentiel.json :
#   - les sites distants : pole de rattachement, passerelle attendue, type de
#     liaison WAN, IPBX, box, numeros de serie du routeur et du switch ;
#   - les serveurs documentes : nom, IP, DNS, OS, roles, anomalies signalees ;
#   - les IP publiques et leurs redirections.
#
# Phare s'en sert pour regrouper la carte par pole et enrichir le plan de site.
# Le fichier est optionnel : sans lui, Phare fonctionne a l'identique.
#
# A RELANCER quand le schema evolue :
#     pwsh -File outils\Importer-Referentiel.ps1 -Source <schema-reseau.html>
# puis redemarrer Phare. (Format propre au schema reseau de la FMT : a adapter pour un autre document.)
# -------------------------------------------------------------------------
# Extrait le referentiel documente du schema reseau vers un JSON exploitable par Phare.
# A relancer si le schema evolue.
param([string]$Source = '')
$src = if ($Source) { $Source } else { throw 'Indiquer le schema reseau a importer : -Source <fichier .html>' }
$t = [IO.File]::ReadAllText($src)

function Champ($bloc, $nom) {
  $m = [regex]::Match($bloc, "$nom\s*:\s*(?:'([^']*)'|`"([^`"]*)`")")
  if (-not $m.Success) { return '' }
  if ($m.Groups[1].Success) { return $m.Groups[1].Value } else { return $m.Groups[2].Value }
}
function Decoupe($texte) {
  # decoupe une liste JS d objets de premier niveau
  $res = @(); $prof = 0; $deb = -1
  for ($i = 0; $i -lt $texte.Length; $i++) {
    $c = $texte[$i]
    if ($c -eq '{') { if ($prof -eq 0) { $deb = $i }; $prof++ }
    elseif ($c -eq '}') { $prof--; if ($prof -eq 0 -and $deb -ge 0) { $res += $texte.Substring($deb, $i - $deb + 1); $deb = -1 } }
  }
  return $res
}

# --- sites distants ---
$m = [regex]::Match($t, 'REMOTE_SITES\s*=\s*\[')
$fin = $t.IndexOf('];', $m.Index)
$blocSites = $t.Substring($m.Index + $m.Length, $fin - $m.Index - $m.Length)
$sites = foreach ($b in (Decoupe $blocSites)) {
  $num = Champ $b 'num'
  if (-not $num) { $mm = [regex]::Match($b, 'num\s*:\s*(\d+)'); if ($mm.Success) { $num = $mm.Groups[1].Value } }
  # (16/11) « canaux » : les appels simultanes vers l exterieur (Business Talk IP) ; « type » (ici « lien »)
  # mele l acces (FTTH, 4G...) et la telephonie (« PLUG », « Relie IPBX ... ») : Phare.ps1 les separe.
  # « obs » : le nom du site chez Orange Business (13/11).
  $mc = [regex]::Match($b, 'canaux\s*:\s*(\d+)')
  [ordered]@{
    code = $num; nom = (Champ $b 'name'); cidr = (Champ $b 'net'); passerelle = (Champ $b 'gw')
    wifi = (Champ $b 'wifi_net'); pole = (Champ $b 'pole'); lien = (Champ $b 'type')
    ipbx = (Champ $b 'ipbx'); canaux = $(if ($mc.Success) { [int]$mc.Groups[1].Value } else { 0 })
    box = (Champ $b 'box'); routeur = (Champ $b 'routeur'); switchSerie = (Champ $b 'su'); obs = (Champ $b 'obs')
  }
}
"sites distants : $($sites.Count)"

# --- serveurs documentes, par zone ---
$m2 = [regex]::Match($t, 'NODES\s*=\s*\{')
$k = $m2.Index + $m2.Length - 1; $prof = 0
for ($i = $k; $i -lt $t.Length; $i++) { $c = $t[$i]; if ($c -eq '{') { $prof++ } elseif ($c -eq '}') { $prof--; if ($prof -eq 0) { $finN = $i; break } } }
$blocNodes = $t.Substring($k, $finN - $k + 1)
$zones = [regex]::Matches($blocNodes, '(\w+)\s*:\s*\[\s*\{')
$serveurs = @()
foreach ($z in $zones) {
  $zn = $z.Groups[1].Value
  $d = $blocNodes.IndexOf("[", $z.Index)
  $p = 0
  for ($i = $d; $i -lt $blocNodes.Length; $i++) { $c = $blocNodes[$i]; if ($c -eq '[') { $p++ } elseif ($c -eq ']') { $p--; if ($p -eq 0) { $fz = $i; break } } }
  $sousBloc = $blocNodes.Substring($d, $fz - $d + 1)
  foreach ($b in (Decoupe $sousBloc)) {
    $roles = @()
    $mr = [regex]::Match($b, "roles\s*:\s*\[([^\]]*)\]")
    if ($mr.Success) { $roles = @([regex]::Matches($mr.Groups[1].Value, "'([^']*)'") | ForEach-Object { $_.Groups[1].Value }) }
    $serveurs += [ordered]@{
      zone = $zn; id = (Champ $b 'id'); nom = (Champ $b 'name'); ip = (Champ $b 'ip'); dns = (Champ $b 'dns')
      os = (Champ $b 'os'); roles = $roles; note = (Champ $b 'note')
      anomalie = [bool]([regex]::IsMatch($b, 'anomaly\s*:\s*true'))
    }
  }
}
"serveurs documentes : $($serveurs.Count) dans $($zones.Count) zones"

# --- IP publiques ---
$m3 = [regex]::Match($t, 'VIPS\s*=\s*\[')
$fin3 = $t.IndexOf('];', $m3.Index)
$vips = foreach ($b in (Decoupe $t.Substring($m3.Index + $m3.Length, $fin3 - $m3.Index - $m3.Length))) {
  [ordered]@{ nom = (Champ $b 'name'); publique = (Champ $b 'pub'); destination = (Champ $b 'dest')
              description = (Champ $b 'desc'); ports = (Champ $b 'port'); detail = (Champ $b 'portdesc'); etat = (Champ $b 'status') }
}
"IP publiques : $($vips.Count)"


# --- ports documentes (PORT_DATA, indexe par l identifiant du noeud) ---
$ports = @{}
$mp = [regex]::Match($t, 'PORT_DATA\s*=\s*\{')
if ($mp.Success) {
  $kp = $mp.Index + $mp.Length - 1; $pp = 0
  for ($i = $kp; $i -lt $t.Length; $i++) { $c = $t[$i]; if ($c -eq '{') { $pp++ } elseif ($c -eq '}') { $pp--; if ($pp -eq 0) { $fp = $i; break } } }
  $blocP = $t.Substring($kp, $fp - $kp + 1)
  foreach ($mm in [regex]::Matches($blocP, "'([^']+)'\s*:\s*\[([^\]]*)\]")) {
    $ports[$mm.Groups[1].Value] = @([regex]::Matches($mm.Groups[2].Value, "'(\d+)'") | ForEach-Object { [int]$_.Groups[1].Value })
  }
}
"ports documentes : $($ports.Count) equipements"
foreach ($s in $serveurs) { if ($s.id -and $ports.ContainsKey($s.id)) { $s['ports'] = $ports[$s.id] } else { $s['ports'] = @() } }
$ref = [ordered]@{
  source = (Split-Path -Leaf $src)
  importe = (Get-Date).ToString('o')
  poles = @('PAPH','Insertion','Médico Social','Protection Enfance','Prévention Spé','Autres')
  couleursPoles = [ordered]@{ 'PAPH'='#61afef'; 'Insertion'='#98c379'; 'Médico Social'='#c678dd'; 'Protection Enfance'='#d19a66'; 'Prévention Spé'='#e06c75'; 'Autres'='#6e7781' }
  sites = @($sites)
  serveurs = @($serveurs)
  ipPubliques = @($vips)
}
$dest = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'donnees') 'referentiel.json'   # Phare\donnees, a cote de outils\
$ref | ConvertTo-Json -Depth 8 | Set-Content $dest -Encoding utf8
"ecrit : $dest  ($([math]::Round((Get-Item $dest).Length/1kb)) Ko)"
"zones de serveurs : $((@($serveurs | Group-Object zone | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '))"
