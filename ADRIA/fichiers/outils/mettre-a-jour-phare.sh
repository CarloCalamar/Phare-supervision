#!/usr/bin/env bash
# Met à jour PowerShell dans l'image de Phare (le système Debian de l'image suit, au passage).
#
#   sudo bash mettre-a-jour-phare.sh               la dernière version corrigée de la même gamme (7.6.x)
#   sudo bash mettre-a-jour-phare.sh 7.6.11        cette version-là ; « 7.8 » : la dernière de cette gamme
#   sudo bash mettre-a-jour-phare.sh --verifier    dit seulement ce qui serait fait
#   sudo bash mettre-a-jour-phare.sh --reconstruire  même version, image refaite (correctifs de Debian)
#   sudo bash mettre-a-jour-phare.sh --retour      remet l'image d'avant la dernière mise à jour
#   … --oui                                        sans demander confirmation
#
# Phare tourne pendant toute la construction : il n'est coupé que le temps du remplacement. Si la nouvelle image ne
# se construit pas, Phare n'est pas touché ; si Phare ne redémarre pas bien avec elle, l'ancienne est remise seule.
set -uo pipefail

SANTE=${PHARE_SANTE:-http://127.0.0.1:8777/api/sante}
ATTENTE=${PHARE_ATTENTE:-240}      # secondes laissées à Phare pour repartir
IMAGE=phare:2
SECOURS=phare:avant-maj            # l'image d'avant, gardée pour --retour
DEPOT=https://github.com/PowerShell/PowerShell/releases/download

dire()   { printf '%s\n' "$*"; }
titre()  { printf '\n== %s\n' "$*"; }
erreur() { printf '\nERREUR : %s\n' "$*" >&2; }
finir()  { erreur "$*"; exit 1; }

# (ADRIA, 16/12) l'installation se lit sur le conteneur en service — son dossier, son ou ses fichiers compose, son projet —,
# avec Compose v2 (« docker compose ») ou, à défaut, v1 (« docker-compose ») : à l'ADRIA, Phare vit dans /home/docker/phare,
# créé par docker-compose 1.29 avec docker-compose.adria.yml. Les variables PHARE_DOSSIER / PHARE_COMPOSE / PHARE_PROJET
# l'emportent ; sans conteneur ni variable, les valeurs d'origine.
etiquette() { docker inspect -f "{{index .Config.Labels \"$1\"}}" phare 2>/dev/null | tr -d '\r'; }
DOSSIER=${PHARE_DOSSIER:-$(etiquette com.docker.compose.project.working_dir)}
DOSSIER=${DOSSIER:-/mnt/docker-data/docker-shared/phare}
FICHIERS_COMPOSE=${PHARE_COMPOSE:-$(etiquette com.docker.compose.project.config_files)}
FICHIERS_COMPOSE=${FICHIERS_COMPOSE:-docker-compose.yml}
PROJET=${PHARE_PROJET:-$(etiquette com.docker.compose.project)}
ARGS_COMPOSE=(); IFS=',' read -ra LISTE_COMPOSE <<< "$FICHIERS_COMPOSE"
for f in "${LISTE_COMPOSE[@]}"; do ARGS_COMPOSE+=(-f "$f"); done
[ -n "$PROJET" ] && ARGS_COMPOSE+=(-p "$PROJET")
if docker compose version >/dev/null 2>&1; then COMPOSE=(docker compose)
elif command -v docker-compose >/dev/null 2>&1; then COMPOSE=(docker-compose)
else COMPOSE=(); fi
compose() { "${COMPOSE[@]}" "${ARGS_COMPOSE[@]}" "$@"; }

# --- ce qu'on demande
MODE=maj; OUI=0; DEMANDE=''
for a in "$@"; do
  case "$a" in
    --verifier) MODE=verifier ;;
    --reconstruire) MODE=reconstruire ;;
    --retour) MODE=retour ;;
    --oui) OUI=1 ;;
    -h|--help|--aide) sed -n '2,12s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) [[ "$a" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || finir "« $a » n'est ni une version ni une option (--aide)"; DEMANDE=$a ;;
  esac
done
[ "$(id -u)" -eq 0 ] || [ "${PHARE_ESSAI:-}" = 1 ] || finir "à lancer avec sudo : sudo bash $0"
cd "$DOSSIER" 2>/dev/null || finir "dossier introuvable : $DOSSIER (on peut le donner : sudo PHARE_DOSSIER=/chemin/de/phare bash $0)"
[ -s Dockerfile ] || finir "Dockerfile absent de $DOSSIER"
for f in "${LISTE_COMPOSE[@]}"; do [ -s "$f" ] || finir "fichier compose absent : $f (dans $DOSSIER)"; done
[ ${#COMPOSE[@]} -gt 0 ] || finir "ni « docker compose » ni « docker-compose » sur ce serveur"
dire "Phare : $DOSSIER · ${FICHIERS_COMPOSE} · ${COMPOSE[*]}${PROJET:+ · projet $PROJET}"
for c in docker curl python3 sha256sum; do command -v "$c" >/dev/null || finir "commande absente : $c"; done
exec 9>"${PHARE_VERROU:-/run/lock/mettre-a-jour-phare.lock}" && flock -n 9 || finir "une mise à jour est déjà en cours"

TMP=$(mktemp -d) || finir "dossier temporaire impossible"
ETAPE=rien   # rien | construction (Dockerfile modifié, Phare intact) | remplacement (conteneur recréé)

confirmer() {
  [ "$OUI" = 1 ] && return 0
  local r=''; printf '\n%s [o/N] ' "$1"
  read -r r </dev/tty 2>/dev/null || { dire; finir "pas de terminal pour confirmer : ajouter --oui"; }
  [[ "$r" =~ ^[oOyY] ]] || { dire "Abandon, rien n'a été changé."; exit 0; }
}
version_active() { docker exec phare pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' 2>/dev/null | tr -d '\r\n'; }
en_marche() { curl -fsS -m 8 "$SANTE" 2>/dev/null | grep -Eq '"collecte" *: *"Running"'; }
# Phare répond et sa collecte tourne, deux fois à dix secondes d'écart
attendre_phare() {
  local fin=$((SECONDS + ATTENTE))
  while [ $SECONDS -lt $fin ]; do
    if en_marche; then sleep "${PHARE_PAUSE:-10}"; en_marche && return 0; fi
    sleep 3; printf '.'
  done
  return 1
}
# (ADRIA, 16/12) docker-compose 1.29 ne sait plus RECRÉER un conteneur avec un Docker récent : « KeyError: 'ContainerConfig' »,
# après avoir arrêté et renommé l'ancien (« ae5c336e94f2_phare ») — Phare restait arrêté, retour en arrière compris. Avec lui,
# le conteneur du service est donc retiré (par ses étiquettes compose, et par son nom), puis un neuf est créé : les données
# sont dans le volume, le code dans le dépôt, rien ne se perd. Compose v2 recrée comme avant.
demarrer() {
  if [ "${COMPOSE[*]}" = docker-compose ]; then
    local ids
    ids=$( (docker ps -aq --filter "label=com.docker.compose.project=${PROJET:-phare}" --filter label=com.docker.compose.service=phare
            docker ps -aq --filter name=^phare$) | sort -u)
    [ -n "$ids" ] && docker rm -f $ids >/dev/null
    compose up -d --no-build phare
  else
    compose up -d --no-build --force-recreate phare
  fi
}
ancien_dockerfile() { [ -s Dockerfile.avant-maj ] && cat Dockerfile.avant-maj > Dockerfile; }

# Quoi qu'il arrive (échec, Ctrl+C, connexion perdue), on ne laisse pas Phare à moitié changé
a_la_sortie() {
  local code=$?
  trap - EXIT; trap '' INT TERM HUP
  if [ "$ETAPE" != rien ]; then
    ancien_dockerfile
    docker tag "$SECOURS" "$IMAGE"
    if [ "$ETAPE" = remplacement ]; then
      titre "Retour à l'ancienne image"
      demarrer
      if attendre_phare; then dire; dire "L'ancienne version est revenue, Phare fonctionne."
      else dire; erreur "Phare ne répond toujours pas. Voir : sudo docker logs --tail 50 phare"; fi
    else
      dire "Le Dockerfile est remis comme avant ; Phare n'a pas été touché."
    fi
    [ "$code" -eq 0 ] && code=1
  fi
  rm -rf "$TMP"
  exit "$code"
}
trap a_la_sortie EXIT
trap 'exit 130' INT TERM HUP

# --- revenir à l'image d'avant
if [ "$MODE" = retour ]; then
  docker image inspect "$SECOURS" >/dev/null 2>&1 || finir "aucune image d'avant ($SECOURS) à remettre"
  [ -s Dockerfile.avant-maj ] || finir "Dockerfile.avant-maj absent"
  dire "En service : PowerShell $(version_active)"
  dire "À remettre : PowerShell $(sed -n 's/^ARG PWSH_VERSION=//p' Dockerfile.avant-maj)"
  confirmer "Remettre l'ancienne image ?"
  ancien_dockerfile && docker tag "$SECOURS" "$IMAGE" || finir "remise en place impossible"
  demarrer && attendre_phare || finir "Phare ne répond pas. Voir : sudo docker logs --tail 50 phare"
  dire; dire "C'est fait : PowerShell $(version_active)."
  exit 0
fi

# --- quelle version
titre "Versions"
FICHIER=$(sed -n 's/^ARG PWSH_VERSION=//p' Dockerfile | tr -d '\r')
[[ "$FICHIER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || finir "PWSH_VERSION illisible dans le Dockerfile"
grep -Eq '^ARG PWSH_SHA256=[0-9a-f]{64}' Dockerfile || finir "PWSH_SHA256 illisible dans le Dockerfile"
ACTIVE=$(version_active)
if [ "$MODE" = reconstruire ]; then CIBLE=$FICHIER
elif [[ "$DEMANDE" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then CIBLE=$DEMANDE
else
  CIBLE=$(python3 - "${DEMANDE:-${FICHIER%.*}}" <<'PY'
import json, re, sys, time, urllib.request
gamme, vues = sys.argv[1], []
for page in (1, 2, 3):
    for essai in range(3):
        try:
            q = urllib.request.Request("https://api.github.com/repos/PowerShell/PowerShell/releases?per_page=20&page=%d" % page,
                                       headers={"User-Agent": "maj-conteneur", "Accept": "application/vnd.github+json"})
            liste = json.load(urllib.request.urlopen(q, timeout=90)); break
        except Exception as e:
            if essai == 2: sys.exit("GitHub illisible : %s" % e)
            time.sleep(3)
    for r in liste:
        m = re.fullmatch(r"v(\d+\.\d+)\.(\d+)", r.get("tag_name") or "")
        if m and m.group(1) == gamme and not r.get("prerelease") and not r.get("draft"): vues.append(int(m.group(2)))
    if vues or not liste: break
if not vues: sys.exit("aucune version %s.x publiée" % gamme)
print("%s.%d" % (gamme, max(vues)))
PY
) || finir "impossible de connaître la dernière version (on peut la donner : sudo bash $0 7.6.11)"
fi
dire "En service : ${ACTIVE:-inconnue}"
dire "Visée      : $CIBLE"
[ "$(printf '%s\n%s\n' "$FICHIER" "$CIBLE" | sort -V | tail -1)" = "$CIBLE" ] || finir "$CIBLE est plus ancienne que $FICHIER"
if [ "$MODE" != reconstruire ] && [ "$CIBLE" = "$FICHIER" ] && [ "$CIBLE" = "$ACTIVE" ]; then
  dire; dire "Phare est déjà à jour. (Pour refaire l'image avec les correctifs de Debian : --reconstruire)"; exit 0
fi
[ "$MODE" = verifier ] && { dire; dire "Vérification seule : rien n'a été changé."; exit 0; }
confirmer "Mettre Phare à jour ? Il sera coupé une minute environ."

# --- l'empreinte : celle que Microsoft publie ET celle de l'archive téléchargée doivent être la même
EMPREINTE=$(sed -n 's/^ARG PWSH_SHA256=//p' Dockerfile | tr -d '\r')
if [ "$CIBLE" != "$FICHIER" ]; then
  titre "Téléchargement et contrôle de PowerShell $CIBLE"
  ARCHIVE="powershell-$CIBLE-linux-x64.tar.gz"
  for f in hashes.sha256 "$ARCHIVE"; do
    curl -fsSL --retry 3 -m 900 -o "$TMP/$f" "$DEPOT/v$CIBLE/$f" || finir "téléchargement impossible : $f (la version existe-t-elle ?)"
  done
  PUBLIEE=$(python3 - "$TMP/hashes.sha256" "$ARCHIVE" <<'PY'
import sys
b = open(sys.argv[1], "rb").read()   # (publié en UTF-16)
t = b.decode("utf-16") if b[:2] in (b"\xff\xfe", b"\xfe\xff") else b.decode("utf-8-sig")
for l in t.splitlines():
    m = l.split()
    if len(m) == 2 and m[1].lstrip("*") == sys.argv[2]: print(m[0].lower())
PY
)
  EMPREINTE=$(sha256sum "$TMP/$ARCHIVE" | cut -d' ' -f1)
  [[ "$PUBLIEE" =~ ^[0-9a-f]{64}$ ]] || finir "empreinte de $ARCHIVE introuvable dans hashes.sha256"
  [ "$PUBLIEE" = "$EMPREINTE" ] || finir "l'archive téléchargée n'a pas l'empreinte publiée : on s'arrête là"
  dire "Empreinte vérifiée : $EMPREINTE"
fi

# --- la nouvelle image, sans toucher à Phare
titre "Construction de la nouvelle image (quelques minutes, Phare continue de tourner)"
VIEUX_SECOURS=$(docker image inspect -f '{{.Id}}' "$SECOURS" 2>/dev/null || true)
COURANTE=$(docker inspect -f '{{.Image}}' phare 2>/dev/null) || COURANTE=$IMAGE
docker tag "$COURANTE" "$SECOURS" || finir "impossible de garder l'image actuelle de côté"
cat Dockerfile > Dockerfile.avant-maj || finir "impossible de garder le Dockerfile de côté"
ETAPE=construction
sed -E "s/^ARG PWSH_VERSION=.*/ARG PWSH_VERSION=$CIBLE/; s/^ARG PWSH_SHA256=.*/ARG PWSH_SHA256=$EMPREINTE/" Dockerfile.avant-maj > "$TMP/Dockerfile" \
  && cat "$TMP/Dockerfile" > Dockerfile || finir "Dockerfile non modifié"
OPTIONS=(--pull); [ "$MODE" = reconstruire ] && OPTIONS+=(--no-cache)
compose build "${OPTIONS[@]}" phare || finir "la construction a échoué"

titre "Essai de la nouvelle image"
ESSAI=$(docker run --rm --network none --entrypoint pwsh "$IMAGE" -NoLogo -NoProfile -Command \
  '$e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile("/app/Phare.ps1", [ref]$null, [ref]$e); if ($e.Count) { exit 3 }; $PSVersionTable.PSVersion.ToString()' 2>&1 | tr -d '\r\n')
[ "$ESSAI" = "$CIBLE" ] || finir "la nouvelle image annonce « $ESSAI » au lieu de $CIBLE"
dire "Elle démarre, en PowerShell $ESSAI."

# --- le remplacement
titre "Remplacement de Phare"
ETAPE=remplacement
demarrer || finir "le conteneur n'a pas pu être recréé"
attendre_phare || { dire; docker logs --tail 20 phare 2>&1; finir "Phare ne repart pas avec la nouvelle image"; }
ACTIVE=$(version_active)
[ "$ACTIVE" = "$CIBLE" ] || finir "Phare tourne en PowerShell « $ACTIVE » au lieu de $CIBLE"
ETAPE=rien
# l'image de secours de la fois d'avant ne sert plus
if [ -n "$VIEUX_SECOURS" ] && [ "$VIEUX_SECOURS" != "$COURANTE" ]; then docker rmi "$VIEUX_SECOURS" >/dev/null 2>&1; fi
dire; dire "C'est fait : Phare fonctionne avec PowerShell $ACTIVE."
dire "L'alerte s'efface d'elle-même dans les minutes qui suivent."
dire "En cas de souci, pour revenir en arrière : sudo bash $0 --retour"
exit 0
