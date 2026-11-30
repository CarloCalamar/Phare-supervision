#!/bin/sh
# Phare : installe le lecteur des versions dans les conteneurs (lot 118). À lancer UNE fois sur SRV-Docker, avec sudo :
#     sudo sh installer-versions-conteneurs.sh
# Pour tout retirer :
#     sudo sh installer-versions-conteneurs.sh --retirer
#
# Il copie phare-versions-conteneurs dans /usr/local/sbin (root, 0755), crée la tâche /etc/cron.d/phare-versions-conteneurs
# (toutes les six heures, en root ; lot 150 : plus, toutes les deux minutes, les seuls conteneurs nouveaux ou recréés) et la
# lance une fois. Relancer ce script met à jour une installation existante. Lecture seule : « docker exec » des commandes de version, un seul
# fichier écrit (donnees/conteneurs-versions.json de Phare).
# (lot 175) Le même passage lit aussi les BIBLIOTHÈQUES de chaque conteneur (npm, composer, bandeaux de licence, empreintes des
# fichiers JavaScript), depuis l'hôte, en lecture seule et sans suivre de lien : un second fichier, donnees/conteneurs-bibliotheques.json.
set -e
CIBLE=/usr/local/sbin/phare-versions-conteneurs
TACHE=/etc/cron.d/phare-versions-conteneurs
JSON=/mnt/docker-data/docker-shared/phare/donnees/conteneurs-versions.json
JSON_BIB=/mnt/docker-data/docker-shared/phare/donnees/conteneurs-bibliotheques.json
[ "$(id -u)" = 0 ] || { echo "À lancer avec sudo : sudo sh $0"; exit 1; }

if [ "$1" = "--retirer" ]; then
  rm -f "$CIBLE" "$TACHE" "$JSON" "$JSON_BIB"
  echo "Retiré : $CIBLE, $TACHE, $JSON et $JSON_BIB"
  exit 0
fi

ICI=$(cd "$(dirname "$0")" && pwd)
[ -f "$ICI/phare-versions-conteneurs" ] || { echo "Fichier manquant : $ICI/phare-versions-conteneurs"; exit 1; }
[ -x /usr/bin/python3 ] || { echo "python3 manque"; exit 1; }
/usr/bin/python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' || { echo "python3 3.8 ou plus requis"; exit 1; }
[ -x /usr/bin/docker ] || { echo "docker manque"; exit 1; }
[ -d "$(dirname "$JSON")" ] || { echo "Dossier de données de Phare introuvable : $(dirname "$JSON")"; exit 1; }

install -o root -g root -m 0755 "$ICI/phare-versions-conteneurs" "$CIBLE"
echo "[ok] $CIBLE"
cat > "$TACHE" <<'EOF'
# Phare : versions des logiciels dans les conteneurs, toutes les six heures (lecture seule)
# (lot 150) et, toutes les deux minutes, seulement les conteneurs nouveaux ou recréés (une mise à jour se voit en
# quelques minutes) : un « docker ps », rien d'autre quand rien n'a changé
SHELL=/bin/sh
PATH=/usr/sbin:/usr/bin:/sbin:/bin
17 */6 * * * root /usr/local/sbin/phare-versions-conteneurs >/dev/null 2>&1
*/2 * * * * root /usr/local/sbin/phare-versions-conteneurs --si-change >/dev/null 2>&1
EOF
chown root:root "$TACHE"
chmod 0644 "$TACHE"
echo "[ok] $TACHE"
echo "Premier passage :"
"$CIBLE"
