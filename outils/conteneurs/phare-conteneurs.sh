#!/bin/sh
# Phare : la liste des conteneurs Docker de ce serveur, écrite toutes les 15 secondes dans le dossier de données de Phare
# (qui la lit). Lecture seule : « docker ps » — le socket Docker n'est pas monté dans Phare. Lancé par root (tâche
# /etc/cron.d/phare-conteneurs, posée par installer-versions-conteneurs.sh), ou par un compte qui a le droit sudo
# « docker ps ». Rien n'est écrit si Docker ne répond pas : Phare voit alors la liste vieillir au lieu de croire qu'il
# n'y a plus aucun conteneur.
# (lot 178) Chaque passage laisse aussi son compte rendu (donnees/tache-phare-conteneurs.json : début, fin, durée, code,
# message), que Phare montre dans Réglages › Tâches planifiées — un échec compris.
# Le dossier de données (la ligne D=) : l'installeur y met le bon chemin.
D=/mnt/docker-data/docker-shared/phare/donnees
if [ "$(id -u)" = 0 ]; then DOCKER=/usr/bin/docker; else DOCKER='sudo -n /usr/bin/docker'; fi
DEBUT=$(date -Iseconds); DEBUT_MS=$(date +%s%3N 2>/dev/null)
# (lot 277, revue du 11/12) écrire SANS SUIVRE DE LIEN : ce dossier est aussi celui du conteneur de Phare, qui pourrait y
# poser, au nom du fichier temporaire, un lien vers un fichier de l'hôte — que ce script aurait alors écrasé. Le temporaire
# a un nom imprévisible (mktemp -u) et sa création est exclusive (dd conv=excl, O_EXCL : un lien déjà là fait échouer
# l'écriture au lieu d'être suivi) ; puis il est renommé (mv : le lien éventuel à l'arrivée est remplacé, jamais suivi).
ecrire() {   # $1 : le chemin final ; le contenu arrive sur l'entrée standard
  t=$(mktemp -u "$(dirname "$1")/.$(basename "$1").XXXXXXXX") || return 1
  if dd of="$t" conv=excl status=none 2>/dev/null && mv -f "$t" "$1"; then return 0; fi
  rm -f "$t"; return 1
}
compte_rendu() {
  FIN_MS=$(date +%s%3N 2>/dev/null)
  case "$DEBUT_MS$FIN_MS" in *[!0-9]*|'') DUREE=null ;; *) DUREE=$((FIN_MS - DEBUT_MS)) ;; esac
  printf '{"id":"phare-conteneurs","hote":"%s","utilisateur":"%s","debut":"%s","fin":"%s","dureeMs":%s,"code":%d,"message":"%s"}\n' \
    "$(hostname)" "$(id -un)" "$DEBUT" "$(date -Iseconds)" "$DUREE" "$1" "$2" | ecrire "$D/tache-phare-conteneurs.json"
}
F='{"nom":{{json .Names}},"image":{{json .Image}},"etat":{{json .State}},"statut":{{json .Status}},"ports":{{json .Ports}},"cree":{{json .CreatedAt}},"projet":{{json (.Label "com.docker.compose.project")}},"service":{{json (.Label "com.docker.compose.service")}},"id":{{json .ID}},"version":{{json (.Label "org.opencontainers.image.version")}},"source":{{json (.Label "org.opencontainers.image.source")}},"imgCree":{{json (.Label "org.opencontainers.image.created")}}}'
L=$($DOCKER ps -a --format "$F") || { compte_rendu 1 "docker ps ne répond pas (droit sudo ou Docker arrêté) : liste non écrite"; exit 1; }
[ -n "$L" ] || { compte_rendu 1 "docker ps : réponse vide, liste non écrite"; exit 1; }
N=$(printf '%s\n' "$L" | wc -l)
printf '{"lu":"%s","hote":"%s","conteneurs":[%s]}\n' "$(date -Iseconds)" "$(hostname)" "$(printf '%s\n' "$L" | paste -sd, -)" | ecrire "$D/conteneurs.json" &&
  compte_rendu 0 "$N conteneurs" || compte_rendu 1 "liste non écrite dans $D"
