# Phare — image Linux. Contient PowerShell 7 et de quoi faire du ping.
#
# CE QUI FONCTIONNE dans ce conteneur :
#   découverte réseau (ping + ports TCP + DNS inverse), métriques via les agents
#   NSClient++, supervision SNMP des équipements réseau, contrôle DNS, moteur
#   d'alertes et corrélation, historique et courbes, acquittement, mise en
#   silence, export CSV, courriel, persistance et interface web.
#
# CE QUI NE FONCTIONNE PAS sous Linux (interfaces propres à Windows) :
#   - lecture de l'ACTIVE DIRECTORY : ni les sites, ni la table nom → système.
#     Conséquence concrète : déclarez vos sites dans la section "sites" de
#     config.json (voir config.exemple.json), et le classement des machines perd
#     l'arbitrage de l'annuaire — il s'appuie alors sur le SNMP, le nom d'hôte
#     et l'empreinte de ports.
#   - WMI/CIM, donc la carte « Ce poste » reste sans métriques.
#   - la détection automatique des sous-réseaux locaux (Get-NetIPConfiguration).
#
# POWERSHELL 7.6 (03/11/2026). PowerShell 7.4 n'est plus maintenu après le
# 10/11/2026 et Microsoft ne publie pas d'image 7.6 : on part de Debian 13 et
# de l'archive officielle, vérifiée par son empreinte SHA-256 (celle du fichier
# hashes.sha256 publié avec la version, encodé en UTF-16). Pour la version
# suivante : changer PWSH_VERSION et PWSH_SHA256, puis reconstruire.
# 27/11/2026 : 7.6.9 → 7.6.10 (CERTFR-2026-AVI-1515, « PowerShell 7.6 versions
# antérieures à 7.6.10 » ; empreinte relue dans hashes.sha256 ET recalculée sur
# l'archive téléchargée).
FROM debian:13-slim

ARG PWSH_VERSION=7.6.10
ARG PWSH_SHA256=e261cabc91c78a9afe8d1e5f24731ab0d38204735ab2ec94b0af55102652e10d

# iputils-ping : .NET s'appuie dessus pour le ping quand il n'a pas CAP_NET_RAW
# libicu76, libssl3t64 : globalisation et TLS de .NET
# locales : la même langue que l'ancienne image Microsoft (en_US.UTF-8)
# curl : le temps du téléchargement seulement
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl iputils-ping tzdata libicu76 libssl3t64 locales \
 && sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen && locale-gen \
 && curl -fsSL -o /tmp/pwsh.tar.gz "https://github.com/PowerShell/PowerShell/releases/download/v${PWSH_VERSION}/powershell-${PWSH_VERSION}-linux-x64.tar.gz" \
 && echo "${PWSH_SHA256}  /tmp/pwsh.tar.gz" | sha256sum -c - \
 && mkdir -p /opt/microsoft/powershell/7 \
 && tar -xzf /tmp/pwsh.tar.gz -C /opt/microsoft/powershell/7 \
 && chmod +x /opt/microsoft/powershell/7/pwsh \
 && ln -s /opt/microsoft/powershell/7/pwsh /usr/bin/pwsh \
 && rm -f /tmp/pwsh.tar.gz \
 && apt-get purge -y curl && apt-get autoremove -y \
 && rm -rf /var/lib/apt/lists/*

ENV TZ=Europe/Paris \
    LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    POWERSHELL_TELEMETRY_OPTOUT=1
WORKDIR /app

COPY Phare.ps1 ./
COPY config.exemple.json ./
COPY moteur/ ./moteur/
COPY web/ ./web/
COPY outils/ ./outils/

# les relevés, le magasin de machines, les alertes, l'historique et le journal
# vivent ici — ainsi que referentiel.json et sites.json s'ils existent
RUN mkdir -p /app/donnees
VOLUME ["/app/donnees"]

EXPOSE 8777

# en conteneur, il faut écouter sur toutes les interfaces et non sur localhost
ENTRYPOINT ["pwsh", "-NoLogo", "-ExecutionPolicy", "Bypass", "-File", "/app/Phare.ps1"]
CMD ["-Port", "8777", "-Ecoute", "http://+:8777/"]
