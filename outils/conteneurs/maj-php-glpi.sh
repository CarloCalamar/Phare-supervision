#!/usr/bin/env bash
# Met à jour PHP dans l'image de GLPI (le système Debian de l'image suit), SANS changer la version de GLPI.
# Pour changer de version de GLPI : maj-glpi.sh, à côté.
#
#   sudo bash maj-php-glpi.sh               met à jour PHP si l'image officielle en apporte un plus récent
#   sudo bash maj-php-glpi.sh --verifier    dit seulement ce qui serait fait
#   sudo bash maj-php-glpi.sh --reconstruire  même si PHP est déjà à jour (correctifs de Debian)
#   sudo bash maj-php-glpi.sh --retour      remet l'image d'avant la dernière mise à jour
#   … --oui                                 sans demander confirmation
#
# L'image officielle « glpi/glpi:<version> » est republiée par l'éditeur quand PHP est corrigé : on la reprend, on refait
# la nôtre par-dessus, puis on remplace le conteneur à l'identique (mêmes volumes, réseaux, ports et variables). La pile
# reste dans Castor : ni compose à recoller, ni pile à supprimer. GLPI n'est coupé que le temps du remplacement ; si le
# nouveau conteneur ne répond pas, l'ancien est remis seul. La base de données n'est pas touchée.
set -uo pipefail

CT=${GLPI_CONTENEUR:-glpi}
IMAGE=${GLPI_IMAGE:-adria/glpi:prod}
DOSSIER=${GLPI_DOSSIER:-/home/docker/glpi-build}
URL=${GLPI_URL:-https://127.0.0.1:4443/}
ATTENTE=${GLPI_ATTENTE:-120}          # secondes laissées à GLPI pour répondre
SECOURS="${IMAGE%:*}:avant-php"       # l'image d'avant, gardée pour --retour
CANDIDATE="${IMAGE%:*}:candidate"

titre() { printf '\n== %s\n' "$*"; }
finir() { printf '\nERREUR : %s\n' "$*" >&2; exit 1; }
php_image()     { docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null | sed -n 's/^PHP_VERSION=//p' | head -1; }
php_conteneur() { docker exec "$CT" php -r 'echo PHP_VERSION;' 2>/dev/null; }
id_image()      { docker image inspect -f '{{.Id}}' "$1" 2>/dev/null; }

MODE=maj; OUI=0
for a in "$@"; do
  case "$a" in
    --verifier) MODE=verifier ;;
    --reconstruire) MODE=reconstruire ;;
    --retour) MODE=retour ;;
    --oui) OUI=1 ;;
    -h|--help|--aide) sed -n '2,15s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) finir "option inconnue : $a (--aide)" ;;
  esac
done

# --- de quoi travailler ?
docker info >/dev/null 2>&1 || finir "Docker ne répond pas à ce compte : lancer avec sudo (sudo bash $0)"
command -v python3 >/dev/null || finir "python3 est absent de ce serveur"
[ "$(docker inspect -f '{{.State.Running}}' "$CT" 2>/dev/null)" = true ] || finir "le conteneur « $CT » ne tourne pas : rien n'est fait"
[ "$(docker inspect -f '{{.Config.Image}}' "$CT")" = "$IMAGE" ] || finir "« $CT » utilise l'image $(docker inspect -f '{{.Config.Image}}' "$CT"), pas $IMAGE : rien n'est fait"
exec 9>"/tmp/maj-php-$CT.verrou" 2>/dev/null && { flock -n 9 || finir "une autre mise à jour est en cours"; }

# Remplace le conteneur par le même, sur l'image $1. L'ancien est gardé, arrêté et renommé, jusqu'à ce que le nouveau
# réponde ; au moindre problème, il est remis. $2 : la version de PHP attendue.
remplacer() {
  CT="$CT" IMAGE="$IMAGE" NOUVELLE="$1" PHP="$2" URL="$URL" ATTENTE="$ATTENTE" python3 -I - <<'PY'
import http.client, json, os, socket, ssl, sys, time, urllib.error, urllib.parse, urllib.request
E = os.environ; CT, IMAGE, NOUVELLE, PHP, URL = E['CT'], E['IMAGE'], E['NOUVELLE'], E['PHP'], E['URL']; ATTENTE = int(E['ATTENTE'])

class Prise(http.client.HTTPConnection):
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); self.sock.settimeout(120); self.sock.connect('/var/run/docker.sock')

def api(methode, chemin, corps=None, brut=False):
    c = Prise('localhost'); c.request(methode, chemin, json.dumps(corps) if corps is not None else None, {'Content-Type': 'application/json'})
    r = c.getresponse(); t = r.read(); c.close()
    if r.status >= 400: raise RuntimeError('%s %s : %s %s' % (methode, chemin.split('?')[0], r.status, t.decode('utf-8', 'replace')[:300]))
    return t if brut else (json.loads(t) if t else None)

V = '/v' + api('GET', '/version')['ApiVersion']; q = urllib.parse.quote
ancien = api('GET', V + '/containers/' + q(CT) + '/json'); vieille = api('GET', V + '/images/' + q(ancien['Image'], safe=':') + '/json')['Config']
AID = ancien['Id']; NOM_ANCIEN = CT + '-avant-' + time.strftime('%Y%m%d-%H%M%S')

# les réglages du conteneur, moins ce qui venait de l'ancienne image : la nouvelle apporte les siens (PHP_VERSION, etc.)
cfg = dict(ancien['Config']); cfg['Image'] = IMAGE
cfg['Env'] = [e for e in cfg.get('Env') or [] if e not in (vieille.get('Env') or [])]
cfg['Labels'] = {k: v for k, v in (cfg.get('Labels') or {}).items() if (vieille.get('Labels') or {}).get(k) != v}
for k in ('User', 'WorkingDir', 'Cmd', 'Entrypoint', 'Healthcheck', 'StopSignal', 'Shell', 'OnBuild', 'Volumes'):
    if k in cfg and cfg[k] == vieille.get(k): del cfg[k]
if cfg.get('Hostname') == AID[:12]: cfg.pop('Hostname')
cfg.pop('MacAddress', None)
hote = dict(ancien['HostConfig'])
# un volume sans nom ne figure pas dans HostConfig : le rattacher, sinon le nouveau conteneur en ferait un vide
deja = {m.get('Target') for m in hote.get('Mounts') or []} | {b.split(':')[1] for b in hote.get('Binds') or [] if ':' in b}
for m in ancien.get('Mounts') or []:
    if m.get('Type') == 'volume' and m['Destination'] not in deja:
        hote['Mounts'] = (hote.get('Mounts') or []) + [{'Type': 'volume', 'Source': m['Name'], 'Target': m['Destination'], 'ReadOnly': not m.get('RW', True)}]
res = {}
for n, r in (ancien['NetworkSettings'].get('Networks') or {}).items():
    res[n] = {'Aliases': [a for a in r.get('Aliases') or [] if a != AID[:12]] or None, 'IPAMConfig': r.get('IPAMConfig'), 'Links': r.get('Links'), 'DriverOpts': r.get('DriverOpts')}
mode = hote.get('NetworkMode') or 'default'
# (Castor crée sur « bridge » puis rattache aux réseaux de la pile : ne pas rebrancher un réseau que le conteneur n'a plus)
if res and mode in ('default', 'bridge') and 'bridge' not in res: hote['NetworkMode'] = next(iter(res))
corps = dict(cfg, HostConfig=hote, NetworkingConfig={'EndpointsConfig': res} if res and mode not in ('host', 'none') else {})

def php_de(ident):
    x = api('POST', V + '/containers/' + ident + '/exec', {'AttachStdout': True, 'AttachStderr': False, 'Tty': True, 'Cmd': ['php', '-r', 'echo PHP_VERSION;']})
    return api('POST', V + '/exec/' + x['Id'] + '/start', {'Detach': False, 'Tty': True}, brut=True).decode('utf-8', 'replace').strip()

def repond():
    ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE   # l'adresse locale, certificat au nom public
    try: return urllib.request.build_opener(urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=ctx)).open(URL, timeout=8).status
    except urllib.error.HTTPError as x: return x.code
    except Exception: return 0

def remettre(pourquoi, nouveau):
    print('   %s : l\'ancien conteneur est remis' % pourquoi, flush=True)
    if nouveau:
        try: print('   journal du nouveau :\n' + api('GET', V + '/containers/' + nouveau + '/logs?stdout=1&stderr=1&tail=15', brut=True).decode('utf-8', 'replace')[-1500:])
        except Exception: pass
        api('DELETE', V + '/containers/' + nouveau + '?force=1')
    if api('GET', V + '/containers/' + AID + '/json')['Name'] != '/' + CT: api('POST', V + '/containers/' + AID + '/rename?name=' + q(CT))
    api('POST', V + '/containers/' + AID + '/start')
    fin = time.time() + ATTENTE
    while time.time() < fin and not 200 <= repond() < 500: time.sleep(2)
    print('   ancien conteneur : ' + ('il répond' if 200 <= repond() < 500 else 'IL NE RÉPOND PAS, voir : docker logs ' + CT)); sys.exit(1)

nouveau = None; debut = time.time()
try:
    api('POST', V + '/containers/' + AID + '/stop?t=30'); api('POST', V + '/containers/' + AID + '/rename?name=' + q(NOM_ANCIEN))
    corps['Image'] = NOUVELLE   # l'empreinte exacte pour créer…
    api('POST', V + '/images/' + q(NOUVELLE, safe=':') + '/tag?repo=' + q(IMAGE.rsplit(':', 1)[0], safe='') + '&tag=' + q(IMAGE.rsplit(':', 1)[1])); corps['Image'] = IMAGE   # … et l'étiquette, que Castor et Phare lisent
    nouveau = api('POST', V + '/containers/create?name=' + q(CT), corps)['Id']; api('POST', V + '/containers/' + nouveau + '/start')
except Exception as x: remettre(str(x), nouveau)
except KeyboardInterrupt: remettre('interrompu', nouveau)
try:
    code = 0; php = ''; fin = time.time() + ATTENTE
    while time.time() < fin:
        etat = api('GET', V + '/containers/' + nouveau + '/json')['State']
        if etat.get('Restarting') or not etat.get('Running'): remettre('le nouveau conteneur s\'arrête (%s)' % etat.get('Status'), nouveau)
        code = repond()
        if 200 <= code < 500: php = php_de(nouveau); break
        time.sleep(2)
    if not 200 <= code < 500: remettre('GLPI ne répond pas après %d s (code %s)' % (ATTENTE, code), nouveau)
    if PHP and php != PHP: remettre('PHP %s au lieu de %s' % (php or 'illisible', PHP), nouveau)
except SystemExit: raise
except (Exception, KeyboardInterrupt) as x: remettre('vérification impossible (%s)' % x, nouveau)
api('DELETE', V + '/containers/' + AID)   # (sans v=1 : les volumes restent)
print('   GLPI répond (code %s), PHP %s, coupure de %d s environ' % (code, php, time.time() - debut))
PY
}

confirmer() { [ "$OUI" = 1 ] && return 0; local r; read -rp "$1 (o/N) " r || r=n; [[ "$r" =~ ^[oOyY] ]] || { echo "Rien n'est fait."; exit 0; }; }

ICI=$(php_conteneur); [ -n "$ICI" ] || finir "la version de PHP de « $CT » ne se lit pas"
IDICI=$(docker inspect -f '{{.Image}}' "$CT")

if [ "$MODE" = retour ]; then
  [ -n "$(id_image "$SECOURS")" ] || finir "aucune image d'avant ($SECOURS)"
  [ "$(id_image "$SECOURS")" != "$IDICI" ] || { echo "« $CT » est déjà sur l'image d'avant (PHP $ICI)."; exit 0; }
  echo "PHP en service : $ICI ; image d'avant : PHP $(php_image "$SECOURS")"
  confirmer "Remettre l'image d'avant ?"
  titre "Remplacement du conteneur"
  remplacer "$(id_image "$SECOURS")" "$(php_image "$SECOURS")" || { docker tag "$IDICI" "$IMAGE"; finir "retour impossible : « $CT » est resté sur PHP $ICI"; }
  exit 0
fi

# --- ce que l'éditeur propose
[ -s "$DOSSIER/Dockerfile" ] || finir "Dockerfile absent de $DOSSIER"
BASE=$(sed -n 's/^FROM[[:space:]]\{1,\}\([^[:space:]]\{1,\}\).*/\1/p' "$DOSSIER/Dockerfile" | tail -1)
[ -n "$BASE" ] || finir "le Dockerfile ne dit pas de quelle image il part"
titre "Image officielle $BASE"
docker pull -q "$BASE" >/dev/null || finir "téléchargement impossible : $BASE"
NEUF=$(php_image "$BASE"); [ -n "$NEUF" ] || finir "la version de PHP de $BASE ne se lit pas"
echo "   PHP en service dans GLPI : $ICI"
echo "   PHP de l'image officielle : $NEUF"
RECENT=$(printf '%s\n%s\n' "$ICI" "$NEUF" | sort -V | tail -1)
if [ "$ICI" = "$NEUF" ] && [ "$MODE" != reconstruire ]; then echo; echo "PHP est déjà à jour. (--reconstruire : reprendre aussi les correctifs de Debian)"; exit 0; fi
if [ "$RECENT" != "$NEUF" ]; then echo; echo "L'image officielle est plus ancienne que ce qui tourne : rien n'est fait."; exit 0; fi
if [ "$MODE" = verifier ]; then echo; echo "À faire : sudo bash $0   (PHP $ICI -> $NEUF, GLPI reste en ${BASE##*:})"; exit 0; fi

LIBRE=$(df --output=avail -BG "$(docker info -f '{{.DockerRootDir}}')" 2>/dev/null | tail -1 | tr -dc '0-9')
[ "${LIBRE:-9}" -ge 2 ] || finir "moins de 2 Go libres pour Docker ($LIBRE Go)"
confirmer "Passer de PHP $ICI à $NEUF ? GLPI (${BASE##*:}) sera coupé une minute environ."

titre "Construction (GLPI tourne pendant ce temps)"
JOURNAL=$(mktemp /tmp/maj-php-glpi.XXXXXX)
docker build -t "$CANDIDATE" "$DOSSIER" >"$JOURNAL" 2>&1 || { tail -25 "$JOURNAL"; finir "la construction a échoué : GLPI n'est pas touché (journal : $JOURNAL)"; }
rm -f "$JOURNAL"
NOUVELLE=$(id_image "$CANDIDATE"); VU=$(php_image "$CANDIDATE")
[ "$VU" = "$NEUF" ] || finir "l'image construite a PHP ${VU:-illisible} au lieu de $NEUF : GLPI n'est pas touché"
if [ "$IDICI" = "$NOUVELLE" ]; then docker rmi "$CANDIDATE" >/dev/null 2>&1; echo; echo "L'image est déjà la même : rien à remplacer."; exit 0; fi
echo "   image prête : PHP $VU"

titre "Remplacement du conteneur"
remplacer "$NOUVELLE" "$NEUF" || { docker tag "$IDICI" "$IMAGE"; docker rmi "$CANDIDATE" >/dev/null 2>&1; finir "mise à jour annulée : GLPI est resté sur PHP $ICI"; }
docker tag "$IDICI" "$SECOURS"            # seulement après une réussite : un échec n'écrase pas l'image d'avant
docker rmi "$CANDIDATE" >/dev/null 2>&1   # l'étiquette d'essai seulement : l'image est en service

echo; echo "Terminé : PHP $ICI -> $NEUF. Phare le voit dans les cinq minutes."
echo "Retour arrière : sudo bash $0 --retour"
