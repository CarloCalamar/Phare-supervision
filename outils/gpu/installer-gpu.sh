#!/bin/bash
# Phare : la charge des cartes graphiques NVIDIA d'un serveur Linux, et la puissance de son processeur (ADRIA, 23/12/2026)
#
#   sudo bash installer-gpu.sh                  installe (ou met à jour)
#   sudo bash installer-gpu.sh --desinstaller   retire tout
#
# Ce qu'il pose :
#   1. /usr/local/sbin/phare-gpu, un petit service (phare-gpu.service) qui lit nvidia-smi toutes les 5 secondes et tient dans
#      /run/phare-gpu/etat la moyenne et la pointe des 5 dernières minutes. Phare ne lit un serveur que toutes les 5 minutes :
#      une charge prise à l'instant raterait la plupart des calculs. Il lit aussi le compteur d'énergie du processeur (RAPL),
#      que Linux réserve à root : le service en reçoit la lecture seule, pour lui seul, à chaque démarrage ;
#   2. /etc/snmp/snmpd.conf.d/phare-gpu.conf : snmpd publie ce fichier (extension « phare-gpu »), en lecture seule, à la
#      communauté que Phare utilise déjà. Rien d'autre n'est ouvert : ni port, ni commande, ni compte.
# Il ne touche ni aux pilotes, ni aux programmes qui utilisent la carte. snmpd est redémarré une fois.
set -u
PROG=/usr/local/sbin/phare-gpu; UNITE=/etc/systemd/system/phare-gpu.service; SNMP=/etc/snmp/snmpd.conf; CONFD=/etc/snmp/snmpd.conf.d; CONF=$CONFD/phare-gpu.conf
OID_GPU=.1.3.6.1.4.1.8072.1.3.2.3.1.2.9.112.104.97.114.101.45.103.112.117   # nsExtendOutputFull."phare-gpu"
ok() { echo "  [ok]  $*"; }; non() { echo "  [!]   $*" >&2; }; arret() { non "ÉCHEC : $*"; exit 1; }

# La configuration snmpd à poser, d'après les fichiers donnés : une communauté bornée à une vue (« -V nom ») doit y voir l'extension
configuration() {
  echo "# Phare : charge des cartes graphiques (posé par installer-gpu.sh, à ne pas modifier)"
  echo "extend phare-gpu /bin/cat /run/phare-gpu/etat"
  cat "$@" 2>/dev/null | sed -n -E 's/^[[:space:]]*r[ow]community6?[[:space:]].*[[:space:]]-V[[:space:]]+([^[:space:]]+).*/\1/p' | sort -u | while read -r v; do echo "view $v included $OID_GPU"; done
}
programme() { cat <<'PY'
#!/usr/bin/python3
# Phare : moyenne et pointe de la charge des cartes NVIDIA sur 5 minutes (posé par installer-gpu.sh)
# Une ligne par carte : v1;heure;n°;nom;charge moyenne;pointe;mémoire utilisée;mémoire totale (Mio);température;watts;limite;mesures
# Puis le processeur : c1;heure;watts en moyenne;pointe;mesures
import collections, glob, os, subprocess, time
RAPL = os.environ.get('PHARE_RAPL', '/sys/class/powercap')
DEST = os.environ.get('PHARE_GPU_FICHIER', '/run/phare-gpu/etat'); FENETRE = 300; PAS = os.environ.get('PHARE_GPU_PAS', '5')
CHAMPS = 'index,name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw,power.limit'
def nombre(x):
    try: return float(x)
    except ValueError: return None          # « [N/A] » : la carte ne donne pas cette mesure
def texte(x): return '' if x is None else '%d' % round(x)
def moyenne(l): l = [x for x in l if x is not None]; return sum(l) / len(l) if l else None
def pointe(l): l = [x for x in l if x is not None]; return max(l) if l else None
cartes = {}; cpu = collections.deque(); avant = {}
def lire(f):
    with open(f) as h: return h.read().strip()
def mesurer_cpu():                         # l'énergie dépensée depuis la mesure d'avant, divisée par le temps passé
    t = time.time(); total = 0; ok = False
    if avant and t - max(x[0] for x in avant.values()) < 2: return
    for d in sorted(glob.glob(RAPL + '/intel-rapl:*')):
        try:
            nom = lire(d + '/name')
            if not nom.startswith('package') and nom != 'dram': continue      # core et uncore sont déjà dans package
            e = int(lire(d + '/energy_uj')); maxi = int(lire(d + '/max_energy_range_uj'))
        except (OSError, ValueError): continue
        if d in avant:
            t0, e0 = avant[d]; total += (e - e0 + (maxi if e < e0 else 0)) / 1e6 / (t - t0); ok = True
        avant[d] = (t, e)
    if ok: cpu.append((t, total))
def ecrire():
    t = time.time(); lignes = []
    for k in sorted(cartes):
        nom, m = cartes[k]
        while m and m[0][0] < t - FENETRE: m.popleft()
        if not m: continue
        c = list(zip(*m)); d = m[-1]
        lignes.append(';'.join(['v1', '%d' % t, str(k), nom, texte(moyenne(c[1])), texte(pointe(c[1])), texte(d[2]), texte(d[3]), texte(pointe(c[4])), texte(moyenne(c[5])), texte(d[6]), str(len(m))]))
    while cpu and cpu[0][0] < t - FENETRE: cpu.popleft()
    if cpu: w = [x[1] for x in cpu]; lignes.append(';'.join(['c1', '%d' % t, texte(moyenne(w)), texte(pointe(w)), str(len(w))]))
    with open(DEST + '.tmp', 'w') as f: f.write('\n'.join(lignes) + '\n')
    os.chmod(DEST + '.tmp', 0o644); os.replace(DEST + '.tmp', DEST)
while True:
    try:
        p = subprocess.Popen(['stdbuf', '-oL', 'nvidia-smi', '--query-gpu=' + CHAMPS, '--format=csv,noheader,nounits', '-l', PAS], stdout=subprocess.PIPE, text=True)
        for ligne in p.stdout:
            v = [x.strip() for x in ligne.split(',')]
            if len(v) != 8 or not v[0].isdigit(): continue
            nom, m = cartes.setdefault(int(v[0]), (v[1].replace(';', ' ')[:60], collections.deque()))
            m.append((time.time(),) + tuple(nombre(x) for x in v[2:])); mesurer_cpu(); ecrire()
        p.wait()
    except OSError: pass
    time.sleep(10)                          # nvidia-smi s'est arrêté (pilote mis à jour…) : on le relance
PY
}
case "${1:-}" in --programme) programme; exit 0;; --conf) shift; configuration "$@"; exit 0;; esac

[ "$(id -u)" = 0 ] || arret "à lancer avec sudo"
if [ "${1:-}" = "--desinstaller" ]; then
  systemctl disable --now phare-gpu.service 2>/dev/null; rm -f "$UNITE" "$PROG" "$CONF"; systemctl daemon-reload; systemctl restart snmpd; ok "tout est retiré, snmpd redémarré"; exit 0
fi
[ -z "${1:-}" ] || arret "option inconnue : $1"
echo "Phare - charge des cartes graphiques de $(hostname)"
command -v nvidia-smi >/dev/null || arret "nvidia-smi introuvable : pas de pilote NVIDIA sur ce serveur"
nvidia-smi -L >/dev/null 2>&1 || arret "nvidia-smi ne parle pas à la carte : $(nvidia-smi -L 2>&1 | head -1)"
for c in python3 stdbuf systemctl; do command -v $c >/dev/null || arret "$c manque"; done
systemctl is-active --quiet snmpd && [ -f "$SNMP" ] || arret "snmpd n'est pas en marche : c'est par lui que Phare lit ce serveur"
nvidia-smi -L | sed 's/ (UUID.*//; s/^/  [ok]  /'

programme > "$PROG.tmp" && chmod 755 "$PROG.tmp" && mv "$PROG.tmp" "$PROG" || arret "impossible d'écrire $PROG"
QUI=nobody; id Debian-snmp >/dev/null 2>&1 && QUI=Debian-snmp
GRP=$(id -gn "$QUI"); E='/sys/class/powercap/intel-rapl:*/energy_uj'
cat > "$UNITE" <<EOF
[Unit]
Description=Phare - charge des cartes graphiques (moyenne et pointe sur 5 minutes)
After=multi-user.target
[Service]
ExecStartPre=-+/bin/sh -c 'chgrp $GRP $E && chmod g+r $E'
ExecStart=$PROG
User=$QUI
RuntimeDirectory=phare-gpu
RuntimeDirectoryMode=0755
Restart=always
RestartSec=15
Nice=10
ProtectHome=yes
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload && systemctl enable -q phare-gpu.service && systemctl restart phare-gpu.service || arret "le service n'a pas démarré : journalctl -u phare-gpu"
for i in $(seq 1 20); do [ -s /run/phare-gpu/etat ] && break; sleep 1; done
[ -s /run/phare-gpu/etat ] || arret "aucune mesure après 20 s : journalctl -u phare-gpu"
ok "service phare-gpu en marche (compte $QUI) : $(head -1 /run/phare-gpu/etat)"
for i in $(seq 1 15); do grep -q '^c1;' /run/phare-gpu/etat && break; sleep 1; done
if grep -q '^c1;' /run/phare-gpu/etat; then ok "processeur : $(grep '^c1;' /run/phare-gpu/etat | cut -d';' -f3) W"; else non "pas de compteur d'énergie du processeur lisible : seule la carte graphique sera mesurée"; fi

mkdir -p "$CONFD"
if ! grep -q -E "^[[:space:]]*includeDir[[:space:]]+$CONFD" "$SNMP"; then cp -p "$SNMP" "$SNMP.avant-phare-gpu"; printf '\nincludeDir %s\n' "$CONFD" >> "$SNMP"; ok "includeDir ajouté à $SNMP (copie : $SNMP.avant-phare-gpu)"; fi
autres=$(ls "$CONFD"/*.conf 2>/dev/null | grep -v phare-gpu.conf)
configuration "$SNMP" $autres > "$CONF"; chmod 600 "$CONF"
if systemctl restart snmpd && sleep 2 && systemctl is-active --quiet snmpd; then ok "snmpd publie la mesure (extension phare-gpu)"
else rm -f "$CONF"; systemctl restart snmpd; arret "snmpd a refusé la configuration : elle est retirée, il tourne comme avant"; fi
echo; echo "C'est fait. Phare lira la carte à sa prochaine mesure, dans les 5 minutes : fiche du serveur, « Mesures »."
