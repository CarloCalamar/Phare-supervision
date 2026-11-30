#!/bin/sh
# Phare : la liste des conteneurs Docker de ce serveur, écrite toutes les 15 secondes dans le dossier de données de Phare
# (qui la lit). Lecture seule : « docker ps » — le socket Docker n'est pas monté dans Phare. Lancé par root (tâche
# /etc/cron.d/phare-conteneurs, posée par installer-versions-conteneurs.sh), ou par un compte qui a le droit sudo
# « docker ps ». Rien n'est écrit si Docker ne répond pas : Phare voit alors la liste vieillir au lieu de croire qu'il
# n'y a plus aucun conteneur.
# Le dossier de données (la ligne D=) : l'installeur y met le bon chemin.
D=/mnt/docker-data/docker-shared/phare/donnees
if [ "$(id -u)" = 0 ]; then DOCKER=/usr/bin/docker; else DOCKER='sudo -n /usr/bin/docker'; fi
F='{"nom":{{json .Names}},"image":{{json .Image}},"etat":{{json .State}},"statut":{{json .Status}},"ports":{{json .Ports}},"cree":{{json .CreatedAt}},"projet":{{json (.Label "com.docker.compose.project")}},"service":{{json (.Label "com.docker.compose.service")}},"id":{{json .ID}},"version":{{json (.Label "org.opencontainers.image.version")}},"source":{{json (.Label "org.opencontainers.image.source")}},"imgCree":{{json (.Label "org.opencontainers.image.created")}}}'
L=$($DOCKER ps -a --format "$F") || exit 1
[ -n "$L" ] || exit 1
T="$D/.conteneurs.json.$$"
printf '{"lu":"%s","hote":"%s","conteneurs":[%s]}\n' "$(date -Iseconds)" "$(hostname)" "$(printf '%s\n' "$L" | paste -sd, -)" > "$T" && mv -f "$T" "$D/conteneurs.json"
