#!/bin/sh
# Phare : installe sur l'HÔTE DOCKER les tâches qui renseignent Sécurité › Conteneurs. Facultatif : sans elles, Phare
# fonctionne, mais ne voit pas les conteneurs. À lancer une fois, en root, depuis ce dossier :
#     sudo sh installer-versions-conteneurs.sh                       (dossier de données trouvé seul, voir plus bas)
#     sudo sh installer-versions-conteneurs.sh --donnees /opt/phare/donnees
# Pour tout retirer :
#     sudo sh installer-versions-conteneurs.sh --retirer
# Relancer ce script met à jour une installation existante.
#
# Ce qu'il installe (tout en LECTURE SEULE sur Docker) :
#  1. (lot 118) la LISTE des conteneurs : /usr/local/sbin/phare-conteneurs (copie de phare-conteneurs.sh), toutes les 15 s
#     par /etc/cron.d/phare-conteneurs → donnees/conteneurs.json (un « docker ps »). Si une crontab d'utilisateur lance déjà
#     phare-conteneurs.sh (l'installation d'origine le fait ainsi), elle n'est pas installée une seconde fois.
#  2. (lots 118, 150, 175) les VERSIONS et les BIBLIOTHÈQUES de chaque conteneur : /usr/local/sbin/phare-versions-conteneurs,
#     par /etc/cron.d/phare-versions-conteneurs, toutes les six heures et, toutes les deux minutes, les seuls conteneurs
#     nouveaux ou recréés → donnees/conteneurs-versions.json et donnees/conteneurs-bibliotheques.json.
#
# Le dossier de données de Phare : --donnees s'il est donné ; sinon celui du dépôt qui contient ce script (../../donnees, à
# côté de Phare.ps1) ; sinon /mnt/docker-data/docker-shared/phare/donnees (l'installation d'origine).
set -e
CIBLE=/usr/local/sbin/phare-versions-conteneurs
TACHE=/etc/cron.d/phare-versions-conteneurs
CIBLE_LISTE=/usr/local/sbin/phare-conteneurs
TACHE_LISTE=/etc/cron.d/phare-conteneurs
ORIGINE=/mnt/docker-data/docker-shared/phare/donnees
[ "$(id -u)" = 0 ] || { echo "À lancer avec sudo : sudo sh $0"; exit 1; }
ICI=$(cd "$(dirname "$0")" && pwd)

RETIRER=0; DONNEES=''
while [ $# -gt 0 ]; do
  case "$1" in
    --retirer) RETIRER=1 ;;
    --donnees) [ $# -ge 2 ] || { echo "--donnees : le chemin manque"; exit 1; }; DONNEES=$2; shift ;;
    *) echo "Option inconnue : $1"; exit 1 ;;
  esac
  shift
done
if [ -z "$DONNEES" ]; then
  if [ -f "$ICI/../../Phare.ps1" ] && [ -d "$ICI/../../donnees" ]; then DONNEES=$(cd "$ICI/../../donnees" && pwd); else DONNEES=$ORIGINE; fi
fi
case "$DONNEES" in /*) ;; *) echo "--donnees : un chemin absolu, s'il vous plaît"; exit 1 ;; esac
case "$DONNEES" in *[!A-Za-z0-9_./-]*) echo "--donnees : caractères non pris en charge dans « $DONNEES »"; exit 1 ;; esac
DONNEES=${DONNEES%/}

if [ "$RETIRER" = 1 ]; then
  rm -f "$CIBLE" "$TACHE" "$CIBLE_LISTE" "$TACHE_LISTE" "$DONNEES/conteneurs-versions.json" "$DONNEES/conteneurs-bibliotheques.json"
  echo "Retiré : $CIBLE, $TACHE, $CIBLE_LISTE, $TACHE_LISTE, et les versions et bibliothèques lues dans $DONNEES"
  exit 0
fi

[ -f "$ICI/phare-versions-conteneurs" ] || { echo "Fichier manquant : $ICI/phare-versions-conteneurs"; exit 1; }
[ -x /usr/bin/python3 ] || { echo "python3 manque"; exit 1; }
/usr/bin/python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' || { echo "python3 3.8 ou plus requis"; exit 1; }
[ -x /usr/bin/docker ] || { echo "docker manque"; exit 1; }
[ -d "$DONNEES" ] || { echo "Dossier de données de Phare introuvable : $DONNEES (préciser --donnees /chemin/de/phare/donnees)"; exit 1; }
echo "Dossier de données de Phare : $DONNEES"

# 1. la liste des conteneurs
DEJA=$(grep -ls 'phare-conteneurs\.sh' /var/spool/cron/crontabs/* /var/spool/cron/* 2>/dev/null | while read -r f; do basename "$f"; done | paste -sd, - || true)
if [ -n "$DEJA" ]; then
  echo "[--] liste des conteneurs : déjà lancée par la crontab de $DEJA — rien d'installé en plus"
else
  [ -f "$ICI/phare-conteneurs.sh" ] || { echo "Fichier manquant : $ICI/phare-conteneurs.sh"; exit 1; }
  sed "s#^D=.*#D=$DONNEES#" "$ICI/phare-conteneurs.sh" > "$CIBLE_LISTE.nouveau"
  install -o root -g root -m 0755 "$CIBLE_LISTE.nouveau" "$CIBLE_LISTE"; rm -f "$CIBLE_LISTE.nouveau"
  echo "[ok] $CIBLE_LISTE"
  cat > "$TACHE_LISTE" <<EOF
# Phare : la liste des conteneurs Docker, toutes les 15 secondes (lecture seule : « docker ps ») — le rythme de base :
# (ADRIA, 09/12) une fréquence plus lente se règle dans Phare (Réglages › Tâches planifiées), le script saute les passages en trop
SHELL=/bin/sh
PATH=/usr/sbin:/usr/bin:/sbin:/bin
* * * * * root $CIBLE_LISTE; sleep 15; $CIBLE_LISTE; sleep 15; $CIBLE_LISTE; sleep 15; $CIBLE_LISTE
EOF
  chown root:root "$TACHE_LISTE"; chmod 0644 "$TACHE_LISTE"
  echo "[ok] $TACHE_LISTE"
  "$CIBLE_LISTE" && echo "[ok] liste écrite : $DONNEES/conteneurs.json"
fi

# 2. les versions et les bibliothèques
sed "s#/mnt/docker-data/docker-shared/phare/donnees#$DONNEES#g" "$ICI/phare-versions-conteneurs" > "$CIBLE.nouveau"
install -o root -g root -m 0755 "$CIBLE.nouveau" "$CIBLE"; rm -f "$CIBLE.nouveau"
echo "[ok] $CIBLE"
cat > "$TACHE" <<'EOF'
# Phare : versions des logiciels et bibliothèques dans les conteneurs, toutes les six heures (lecture seule)
# (lot 150) et, toutes les deux minutes, seulement les conteneurs nouveaux ou recréés (une mise à jour se voit en
# quelques minutes) : un « docker ps », rien d'autre quand rien n'a changé
# (ADRIA, 09/12) ce sont les rythmes de base (le passage complet est essayé chaque heure à :17) : le script ne passe
# qu'à la fréquence réglée dans Phare (Réglages › Tâches planifiées), six heures et deux minutes par défaut
SHELL=/bin/sh
PATH=/usr/sbin:/usr/bin:/sbin:/bin
17 * * * * root /usr/local/sbin/phare-versions-conteneurs >/dev/null 2>&1
*/2 * * * * root /usr/local/sbin/phare-versions-conteneurs --si-change >/dev/null 2>&1
EOF
chown root:root "$TACHE"
chmod 0644 "$TACHE"
echo "[ok] $TACHE"
echo "Premier passage :"
"$CIBLE" --maintenant
