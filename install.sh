#!/bin/bash
# Installe ou met a jour Keabound dans un Debian 13, un Ubuntu LTS
# ou un Alpine dedie. Appele par proxmox.sh,
# debian.sh et « keabound update ». Seul, il prend l'adresse actuelle de la machine :
#   DOMAINE=maison.lan PLAGE=192.168.1.100-192.168.1.199 bash install.sh
set -euo pipefail
umask 022
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive PATH=/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin

# L'interface : toujours sa derniere version publiee
GUI_DEPOT=https://github.com/akoonet-projects/keabound-gui
# lego obtient les certificats Let's Encrypt de Keabound-GUI ; meme version que dans son image Docker
LEGO=4.35.2
declare -A LEGO_SOMME=([amd64]=ee5be4bf457de8e3efa86a51651c75c87f0ee0e4e9f3ae14f6034d68365770f3
  [arm64]=e1f153179098d27ce044aaaa168c0e323d50ae71b0f1a147aa8ae49ac6b14d89)

ETC=/etc/keabound CONF=/etc/keabound/keabound.conf OPT=/opt/keabound DONNEES=/var/lib/keabound
ICI=$(cd "$(dirname "$0")" && pwd)
t() { if [ "${LANGUE:-fr}" = en ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }
dire() { t "$1" "$2"; echo; }
stop() { t "ERREUR : $1" "ERROR: $2" >&2; echo >&2; exit 1; }
adresse() { local a; a=$(gui https 2>/dev/null || true); echo "${a:-http://$HOTE:8053}"; }
etape() { echo; t "== $1" "== $2"; echo; }
attendre() { local n=$1; shift; for _ in $(seq "$n"); do if "$@" >/dev/null 2>&1; then return 0; fi; sleep 1; done; return 1; }
gui() { runuser -u keabound -- bash -c 'set -a; . /etc/keabound/gui.env; set +a; cd /opt/keabound/gui/app; exec /opt/keabound/gui/venv/bin/python app.py "$@"' _ "$@"; }

[ "$(id -u)" = 0 ] || stop "à lancer en root" "run this as root"
# shellcheck source=/dev/null
. /etc/os-release
case "${ID:-}" in
  debian) [ "${VERSION_ID:-}" = 13 ] || stop "Debian 13 est nécessaire" "Debian 13 is required"
    [ -d /run/systemd/system ] || stop "systemd est nécessaire" "systemd is required" ;;
  ubuntu) case "${VERSION_ID:-}" in 24.04|26.04) ;; *) stop "Ubuntu 24.04 ou 26.04 LTS est nécessaire" "Ubuntu 24.04 or 26.04 LTS is required" ;; esac
    [ -d /run/systemd/system ] || stop "systemd est nécessaire" "systemd is required"
    export NEEDRESTART_MODE=a ;;      # pas de question sur les services a relancer
  alpine) [[ "${VERSION_ID:-}" =~ ^3\.([0-9]+) ]] && [ "${BASH_REMATCH[1]}" -ge 23 ] || stop "Alpine 3.23 ou plus récent est nécessaire" "Alpine 3.23 or later is required"
    command -v rc-service >/dev/null || stop "OpenRC est nécessaire" "OpenRC is required" ;;
  *) stop "Debian 13, Ubuntu LTS ou Alpine est nécessaire" "Debian 13, Ubuntu LTS or Alpine is required" ;;
esac
case "$(uname -m)" in x86_64) ARCHI=amd64 ;; aarch64) ARCHI=arm64 ;; *) stop "seuls amd64 et arm64 sont prévus" "only amd64 and arm64 are supported" ;; esac
# shellcheck source=services.sh
. "$ICI/services.sh"

# shellcheck source=/dev/null
[ ! -f "$CONF" ] || . "$CONF"
if [ -f "$ETC/installe" ]; then MAJ=1; else MAJ=""; fi
if [ -z "$MAJ" ] && [ ! -f "$ETC/en-cours" ] && { [ -e /usr/sbin/unbound ] || [ -e /usr/sbin/kea-dhcp4 ]; }; then
  stop "Unbound ou Kea est déjà installé ici. Keabound demande un conteneur neuf, pour ne rien écraser" "Unbound or Kea is already installed here. Keabound needs a fresh container, so that nothing is overwritten"
fi
install -d -m 755 "$ETC" "$OPT" /usr/local/sbin
[ -n "$MAJ" ] || touch "$ETC/en-cours"

# La cle SSH de l'interface n'est acceptee que depuis l'adresse du serveur : il doit donc se joindre avec elle
if [ -z "$MAJ" ] && [ -n "${IP:-}" ]; then
  SOURCE=$(ip -4 -o route get "${IP%/*}" 2>/dev/null | sed -n 's/.* src \([^ ]*\).*/\1/p')
  [ -z "$SOURCE" ] || [ "$SOURCE" = "${IP%/*}" ] || stop "l'adresse principale de cette machine est $SOURCE, pas ${IP%/*}. Choisissez $SOURCE, ou retirez-la de la machine" "the main address of this machine is $SOURCE, not ${IP%/*}. Choose $SOURCE, or remove it from the machine"
fi

etape "Paquets" "Packages"
if [ $SYSTEME = debian ]; then
  # Aucun service ne doit demarrer avec sa configuration d'origine
  POLITIQUE=/usr/sbin/policy-rc.d
  if [ -z "$MAJ" ] && [ ! -e $POLITIQUE ]; then printf '#!/bin/sh\nexit 101\n' > $POLITIQUE; chmod 755 $POLITIQUE; trap 'rm -f $POLITIQUE' EXIT; fi
  apt-get update -q
  apt-get install -y -q --no-install-recommends unbound dns-root-data kea-dhcp4-server kea-dhcp6-server openssh-server openssh-client sudo git \
    curl ca-certificates openssl iproute2 procps python3 python3-venv
  [ -z "$MAJ" ] || apt-get upgrade -y -q
  if [ -z "$MAJ" ]; then rm -f $POLITIQUE; trap - EXIT; fi
else
  apk update -q
  # Les agents de Keabound-GUI sont ecrits pour les outils GNU, pas pour ceux de BusyBox
  apk add -q bash unbound dnssec-root kea-dhcp4 kea-dhcp6 openssh sudo shadow runuser flock coreutils findutils grep sed tar gawk \
    procps-ng iproute2 util-linux-misc logrotate tzdata git curl ca-certificates openssl perl python3
  [ -z "$MAJ" ] || apk upgrade -q
fi

# ---------- reglages ----------
if [ -z "$MAJ" ]; then
  CARTE=$(ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)
  [ -n "$CARTE" ] || stop "aucune route IPv4 par défaut" "no default IPv4 route"
  IP=${IP:-$(ip -4 -o addr show dev "$CARTE" scope global | awk '{ print $4; exit }')}
  PASSERELLE=${PASSERELLE:-$(ip -4 route show default | sed -n 's/.* via \([^ ]*\).*/\1/p' | head -1)}
  DOMAINE=${DOMAINE:-home.arpa} IP6=${IP6:-} PLAGE6=${PLAGE6:-} LANGUE=${LANGUE:-fr}
  if ! REGLAGES=$(python3 -I - "$IP" "$PASSERELLE" "${PLAGE:-}" "$IP6" "$PLAGE6" "$DOMAINE" "$LANGUE" 2>&1 <<'PY'
import ipaddress as i, re, sys
ip, gw, plage, ip6, plage6, domaine, langue = sys.argv[1:]
def bornes(texte, reseau):
    a, b = (i.ip_address(x.strip()) for x in texte.split('-'))
    assert a in reseau and b in reseau and a <= b, texte
    return f'{a}-{b}'
x = i.IPv4Interface(ip)
assert 8 <= x.network.prefixlen <= 29 and x.ip not in (x.network[0], x.network[-1]), ip
assert i.IPv4Address(gw) in x.network and gw != str(x.ip), gw
if not plage:
    assert x.network.prefixlen == 24, 'PLAGE ?'
    plage = f'{x.network[100]}-{x.network[199]}'
plage = bornes(plage, x.network)
r6 = ''
if ip6:
    y = i.IPv6Interface(ip6)
    assert y.network.prefixlen == 64, ip6
    ip6, r6 = str(y), str(y.network)
    plage6 = plage6 and bornes(plage6, y.network)
assert ip6 or not plage6, plage6
assert re.fullmatch(r'(?=.{1,200}$)[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*', domaine), domaine
assert langue in ('fr', 'en'), langue
for k, v in dict(IP=x, RESEAU=x.network, PASSERELLE=gw, PLAGE=plage, IP6=ip6, RESEAU6=r6, PLAGE6=plage6, DOMAINE=domaine, LANGUE=langue).items():
    print(f"{k}='{v}'")
PY
  ); then stop "réglage invalide : $(tail -1 <<<"$REGLAGES")" "invalid setting: $(tail -1 <<<"$REGLAGES")"; fi
  { echo "# Reglages de l'installation de Keabound"; echo "CARTE='$CARTE'"; echo "$REGLAGES"; } > "$CONF"
  # shellcheck source=/dev/null
  . "$CONF"
fi
HOTE=${IP%/*} HOTE6=${IP6%/*} NOM=$(hostname -s)

# ---------- Unbound ----------
if [ -z "$MAJ" ]; then
  etape "Unbound" "Unbound"
  PROPRE=""
  if [ $SYSTEME = alpine ]; then
    install -d -m 750 -o unbound -g unbound /var/log/unbound
    # Un journal a part : Keabound-GUI sait le lire pour « Sites demandes »
    PROPRE='  chroot: ""
  pidfile: "/run/unbound.pid"
  trust-anchor-file: "/usr/share/dnssec-root/trusted-key.key"
  use-syslog: no
  logfile: "/var/log/unbound/unbound.log"
  log-time-ascii: yes
'
    cat > /etc/logrotate.d/unbound <<'L'
/var/log/unbound/unbound.log {
  daily
  rotate 7
  maxsize 100M
  missingok
  notifempty
  compress
  delaycompress
  create 640 unbound unbound
  su unbound unbound
  postrotate
    /usr/sbin/unbound-control log_reopen >/dev/null 2>&1 || true
  endscript
}
L
    cat > /etc/unbound/unbound.conf.d/remote-control.conf <<'R'
remote-control:
  control-enable: yes
  control-interface: /run/unbound.ctl
R
  fi
  cat > /etc/unbound/unbound.conf <<U
# Ecrit par Keabound a l'installation, jamais remplace ensuite.
# Noms, blocages, redirections et reseaux autorises se gerent dans Keabound-GUI.
include-toplevel: "/etc/unbound/unbound.conf.d/*.conf"
server:
$PROPRE  interface: 127.0.0.1
  interface: $HOTE
${HOTE6:+  interface: $HOTE6
}  ip-freebind: yes
  do-ip6: $([ -n "$HOTE6" ] && echo yes || echo no)
  access-control: 127.0.0.0/8 allow
  access-control: $RESEAU allow
${RESEAU6:+  access-control: $RESEAU6 allow
}  num-threads: 2
  msg-cache-size: 32m
  rrset-cache-size: 64m
  prefetch: yes
  prefetch-key: yes
  edns-buffer-size: 1232
  hide-identity: yes
  hide-version: yes
  qname-minimisation: yes
  harden-glue: yes
  harden-dnssec-stripped: yes
  extended-statistics: yes
  # Une adresse privee dans une reponse venue d'Internet est retiree (DNS rebinding).
  # Les domaines ajoutes dans la page Noms, Redirections, n'y sont pas soumis.
  private-address: 10.0.0.0/8
  private-address: 172.16.0.0/12
  private-address: 192.168.0.0/16
  private-address: 169.254.0.0/16
  private-address: fc00::/7
  private-address: fe80::/10
  # Le domaine local ne sort jamais sur Internet
  local-zone: "$DOMAINE" static
  # "yes" est necessaire pour la page « Sites demandes » de Keabound-GUI
  log-replies: no
U
  if [ ! -f /etc/unbound/a-records.conf ]; then
    { echo "   local-zone: \"$NOM.$DOMAINE\" transparent"
      echo "   local-data: \"$NOM.$DOMAINE A $HOTE\""
      [ -z "$HOTE6" ] || echo "   local-data: \"$NOM.$DOMAINE AAAA $HOTE6\""
      echo "   local-data-ptr: \"$HOTE $NOM.$DOMAINE\""
    } > /etc/unbound/a-records.conf
  fi
  svc_demarrage unbound oui; svc unbound restart || true     # cree aussi la cle racine, tiree de dns-root-data
  unbound-checkconf >/dev/null
  attendre 20 unbound-control status || stop "Unbound ne démarre pas : $(journal_aide unbound)" "Unbound does not start: $(journal_aide unbound)"
fi

# ---------- Kea : configure, mais arrete ----------
# Debian ne cree ce dossier qu'au premier demarrage de Kea
[ -d /var/lib/kea ] || install -d -m 750 -o "$KEA" -g "$KEA" /var/lib/kea
if [ -z "$MAJ" ]; then
  etape "Kea (préparé, mais arrêté)" "Kea (ready, but stopped)"
  for v in dhcp4 dhcp6; do svc_demarrage $v non; if svc_actif $v; then svc $v stop; fi; done
  # Alpine : sans cela, le journal de Kea ne va nulle part une fois sa configuration lue
  journal_kea() { [ $SYSTEME = debian ] || printf '\n    "loggers": [ { "name": "kea-dhcp%s", "severity": "INFO", "output-options": [ { "output": "syslog" } ] } ],' "$1"; }
  cat > /etc/kea/kea-dhcp4.conf <<K
// Ecrit par Keabound a l'installation, jamais remplace ensuite.
// Les reservations se gerent dans Keabound-GUI, page Reseau.
{
  "Dhcp4": {$(journal_kea 4)
    "interfaces-config": { "interfaces": [ "$CARTE" ] },
    "lease-database": { "type": "memfile", "name": "/var/lib/kea/kea-leases4.csv", "lfc-interval": 3600 },
    "authoritative": true,
    "valid-lifetime": 43200,
    "option-data": [
      { "name": "domain-name-servers", "data": "$HOTE" },
      { "name": "domain-name", "data": "$DOMAINE" },
      { "name": "domain-search", "data": "$DOMAINE" }
    ],
    "subnet4": [
      {
        "id": 1,
        "subnet": "$RESEAU",
        "pools": [ { "pool": "${PLAGE/-/ - }" } ],
        "option-data": [ { "name": "routers", "data": "$PASSERELLE" } ],
        "reservations": [ ]
      }
    ]
  }
}
K
  if [ -n "$PLAGE6" ]; then
    cat > /etc/kea/kea-dhcp6.conf <<K
// Ecrit par Keabound a l'installation, jamais remplace ensuite.
{
  "Dhcp6": {$(journal_kea 6)
    "interfaces-config": { "interfaces": [ "$CARTE" ] },
    "lease-database": { "type": "memfile", "name": "/var/lib/kea/kea-leases6.csv", "lfc-interval": 3600 },
    "preferred-lifetime": 28800,
    "valid-lifetime": 43200,
    "option-data": [
      { "name": "dns-servers", "data": "$HOTE6" },
      { "name": "domain-search", "data": "$DOMAINE" }
    ],
    "subnet6": [
      {
        "id": 1,
        "subnet": "$RESEAU6",
        "interface": "$CARTE",
        "pools": [ { "pool": "${PLAGE6/-/ - }" } ],
        "reservations": [ ]
      }
    ]
  }
}
K
  fi
  for v in 4 ${PLAGE6:+6}; do chown "$KEA:$KEA" "/etc/kea/kea-dhcp$v.conf"; chmod 640 "/etc/kea/kea-dhcp$v.conf"; done
fi

# ---------- Keabound-GUI, sans Docker ----------
# Le numero le plus eleve parmi les etiquettes 2026.12.21, sans l'API de GitHub, qui limite les demandes
if [ -n "${GUI_ESSAI:-}" ]; then     # pour les tests : un commit precis, meme sans version publiee
  GUI_COMMIT=$GUI_ESSAI GUI_VERSION="essai ${GUI_ESSAI:0:7}"
else
ETIQUETTES=$(git ls-remote --tags "$GUI_DEPOT") || stop "GitHub ne répond pas : dernière version de Keabound-GUI inconnue" "GitHub does not answer: latest version of Keabound-GUI unknown"
GUI_VERSION=$(sed -nE 's#.*\trefs/tags/(20[0-9]{2}\.[0-9]{1,2}\.[0-9]{1,3})$#\1#p' <<<"$ETIQUETTES" | sort -V | tail -n 1)
[ -n "$GUI_VERSION" ] || stop "aucune version de Keabound-GUI trouvée" "no version of Keabound-GUI found"
# Le commit de cette etiquette ; la ligne en ^{} s'il s'agit d'une etiquette annotee
GUI_COMMIT=$(awk -v r="refs/tags/$GUI_VERSION" '$2 == r || $2 == r "^{}" { c = $1 } END { print c }' <<<"$ETIQUETTES")
fi
etape "Keabound-GUI $GUI_VERSION" "Keabound-GUI $GUI_VERSION"
ANCIEN=$(readlink "$OPT/gui" || true)
NEUF=$OPT/gui-${GUI_COMMIT:0:12}
# Refait aussi apres un changement de version de Python
if [ ! -f "$NEUF/complet" ] || ! "$NEUF/venv/bin/python" -c 'import flask, waitress, dns, markupsafe' 2>/dev/null; then
  rm -rf "$NEUF"; git init -q "$NEUF"
  git -C "$NEUF" fetch -q --depth 1 "$GUI_DEPOT" "$GUI_COMMIT" || stop "téléchargement de Keabound-GUI impossible" "cannot download Keabound-GUI"
  git -C "$NEUF" -c advice.detachedHead=false checkout -q "$GUI_COMMIT"
  # Jusqu'a la 2026.12.21, les agents et leurs comptes portaient l'ancien nom, que ces scripts n'emploient plus
  [ -f "$NEUF/server/keabound-gui-agent" ] || { rm -rf "$NEUF"; stop "Keabound-GUI $GUI_VERSION est trop ancien pour cette version de Keabound : il faut la 2026.12.22 ou une plus récente" "Keabound-GUI $GUI_VERSION is too old for this version of Keabound: 2026.12.22 or later is required"; }
  rm -rf "$NEUF/.git" "$NEUF/docs" "$NEUF/tests"
  python3 -m venv "$NEUF/venv"
  "$NEUF/venv/bin/pip" install -q --disable-pip-version-check --no-cache-dir --require-hashes --only-binary :all: -r "$NEUF/requirements.txt"
  touch "$NEUF/complet"
fi
if [ "$(/usr/local/bin/lego --version 2>/dev/null | awk '{ print $3 }')" != "$LEGO" ]; then
  T=$(mktemp -d)
  curl -fsSL "https://github.com/go-acme/lego/releases/download/v$LEGO/lego_v${LEGO}_linux_$ARCHI.tar.gz" -o "$T/lego.tar.gz" || stop "téléchargement de lego impossible" "cannot download lego"
  echo "${LEGO_SOMME[$ARCHI]}  $T/lego.tar.gz" | sha256sum -c --quiet || stop "lego : empreinte inattendue" "lego: unexpected checksum"
  tar -xzf "$T/lego.tar.gz" -C "$T" lego; install -D -m 755 "$T/lego" /usr/local/bin/lego; rm -rf "$T"
fi
id keabound >/dev/null 2>&1 || useradd --system --home-dir "$DONNEES" --shell /usr/sbin/nologin keabound
install -d -m 700 -o keabound -g keabound "$DONNEES"
if [ ! -f "$ETC/gui.env" ]; then
  # SSH peut ecouter sur un autre port que 22
  mkdir -p /run/sshd
  ssh-keygen -A >/dev/null       # Alpine ne les cree qu'au premier demarrage de SSH
  PORT_SSH=$(/usr/sbin/sshd -T 2>/dev/null | awk '$1 == "port" { p = p ? p : $2 } END { print p ? p : 22 }')
  cat > "$ETC/gui.env" <<E
# Reglages de Keabound-GUI. Ensuite : systemctl restart keabound-gui
DATA=$DONNEES
PORT=8053
PORT_WEB=8053
SERVEURS=$NOM=$HOTE@$PORT_SSH
IP_DOCKER=$HOTE
HEURE_LISTES=4
MESURE_MINUTES=5
JETON_METRIQUES=
# "oui" si l'acces se fait uniquement en HTTPS, derriere un proxy
HTTPS=non
PYTHONDONTWRITEBYTECODE=1
E
  chown root:keabound "$ETC/gui.env"; chmod 640 "$ETC/gui.env"
fi
# Reglages apparus depuis, ajoutes sans toucher aux autres
if ! grep -q '^PORT_HTTPS=' "$ETC/gui.env"; then
  PORT_TLS=443; [ -z "$(ss -Hltn 'sport = :443')" ] || PORT_TLS=8443
  { echo "# Port HTTPS, utilise une fois un certificat installe dans l'interface"; echo "PORT_HTTPS=$PORT_TLS"; echo "PORT_TLS=$PORT_TLS"; } >> "$ETC/gui.env"
fi
grep -q '^COMMANDE_MAJ=' "$ETC/gui.env" || echo 'COMMANDE_MAJ="keabound update"' >> "$ETC/gui.env"

if [ $SYSTEME = debian ]; then
cat > /etc/systemd/system/keabound-gui.service <<S
[Unit]
Description=Keabound-GUI (Keabound)
After=network-online.target unbound.service ssh.service
Wants=network-online.target

[Service]
User=keabound
EnvironmentFile=$ETC/gui.env
WorkingDirectory=$OPT/gui/app
# Detection des appareils par ping, sans droit particulier
ExecStartPre=-+/usr/sbin/sysctl -q -w "net.ipv4.ping_group_range=0 65534"
ExecStart=$OPT/gui/venv/bin/python app.py
Restart=on-failure
RestartSec=5
UMask=0077
MemoryMax=75%
TasksMax=200
NoNewPrivileges=yes
# Seulement pour ouvrir le port 443
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
ProtectSystem=strict
ReadWritePaths=$DONNEES
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
RestrictSUIDSGID=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
S
systemctl daemon-reload
else
cat > /etc/init.d/keabound-gui <<S
#!/sbin/openrc-run
name="keabound-gui"
description="Keabound-GUI (Keabound)"
supervisor=supervise-daemon
command=$OPT/gui/venv/bin/python
command_args=app.py
command_user=keabound:keabound
directory=$OPT/gui/app
no_new_privs=yes
# Seulement pour ouvrir le port 443
capabilities="^cap_net_bind_service"
respawn_delay=5
respawn_max=0
output_log=/var/log/keabound-gui.log
error_log=/var/log/keabound-gui.log

depend() {
  need net
  after unbound sshd
}

start_pre() {
  # Detection des appareils par ping, sans droit particulier
  sysctl -q -w "net.ipv4.ping_group_range=0 65534" >/dev/null 2>&1 || true
  checkpath -f -m 0640 -o keabound:keabound /var/log/keabound-gui.log
  set -a
  . $ETC/gui.env
  set +a
}
S
chmod 755 /etc/init.d/keabound-gui
cat > /etc/logrotate.d/keabound-gui <<'L'
/var/log/keabound-gui.log {
  weekly
  rotate 4
  maxsize 20M
  missingok
  notifempty
  compress
  copytruncate
}
L
# Alpine n'actualise pas seul la liste de ses paquets, que l'interface lit pour annoncer les mises a jour
printf '#!/bin/sh\napk update -q && touch /var/cache/apk\n' > /etc/periodic/daily/keabound-apk; chmod 755 /etc/periodic/daily/keabound-apk
rc-update -q add crond default 2>/dev/null || true; rc-service -q crond start 2>/dev/null || true
fi
svc_demarrage $SSHD oui || true
svc $SSHD start 2>/dev/null || true
repond() { curl -fs -m 3 -o /dev/null http://127.0.0.1:8053/; }
ln -sfn "$NEUF" "$OPT/gui"
svc_demarrage keabound-gui oui; svc keabound-gui restart
if ! attendre 30 repond; then
  if [ -n "$ANCIEN" ] && [ "$ANCIEN" != "$NEUF" ]; then ln -sfn "$ANCIEN" "$OPT/gui"; svc keabound-gui restart; fi
  stop "Keabound-GUI ne démarre pas : $(journal_aide keabound-gui)" "Keabound-GUI does not start: $(journal_aide keabound-gui)"
fi
CLE=$(cat "$DONNEES/ssh/id_ed25519.pub")
bash "$OPT/gui/server/setup.sh" "$CLE" "$HOTE"
if [ -f "$DONNEES/dhcp.json" ] && grep -q "\"$HOTE\"" "$DONNEES/dhcp.json" && svc_actif dhcp4; then
  bash "$OPT/gui/server/setup-dhcp.sh" "$CLE" "$HOTE"
elif id unboundgui-dhcp >/dev/null 2>&1 && ! grep -qs "\"$HOTE\"" "$DONNEES/dhcp.json" "$DONNEES/dhcp_secours.json" &&
  ! grep -qvF "$(cut -d ' ' -f 2 <<<"$CLE")" /var/lib/unbound-gui-dhcp/.ssh/authorized_keys; then
  # DHCP arrete par « keabound dhcp off » : l'interface ne l'utilise plus, elle ne demandera donc pas le retrait de
  # l'ancien compte. Personne d'autre ne s'en sert, puisque seule sa cle y est acceptee.
  SUDO_USER=keaboundgui-dhcp bash "$OPT/gui/server/keabound-gui-dhcp-agent" nettoyer >/dev/null
fi
grep -q 'Agents à jour' <<<"$(gui agents)" || stop "Keabound-GUI ne joint pas Unbound en SSH : keabound status" "Keabound-GUI cannot reach Unbound over SSH: keabound status"
for d in "$OPT"/gui-*; do [ "$d" = "$NEUF" ] || [ "$d" = "$ANCIEN" ] || rm -rf "$d"; done

# ---------- commande keabound ----------
install -m 755 "$ICI/keabound" /usr/local/sbin/keabound
install -m 755 "$ICI/cherche-dhcp.py" "$OPT/cherche-dhcp.py"
install -m 644 "$ICI/services.sh" "$OPT/services.sh"
install -m 644 "$ICI/VERSION" "$OPT/VERSION"

MDP=""
if ! gui motdepasse --present; then
  MDP=$(head -c 512 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-20)
  printf '%s\n' "$MDP" | gui motdepasse >/dev/null
fi
touch "$ETC/installe"; rm -f "$ETC/en-cours"

echo
echo "------------------------------------------------------------"
dire "Keabound $(cat "$OPT/VERSION") est prêt." "Keabound $(cat "$OPT/VERSION") is ready."
echo
echo "  $(adresse)"
if [ -n "$MDP" ]; then
  dire "  Compte : admin    Mot de passe : $MDP" "  Account: admin    Password: $MDP"
  dire "  Notez-le maintenant : il n'est gardé nulle part en clair." "  Write it down now: it is not stored in clear text anywhere."
fi
echo
if ! keabound test >/dev/null 2>&1; then
  dire "ATTENTION : Unbound ne résout pas encore les noms d'Internet. Le pare-feu doit laisser ce conteneur sortir vers le port 53 (UDP et TCP) de toute adresse. Pour vérifier : keabound test" "WARNING: Unbound cannot resolve Internet names yet. The firewall must let this container out to port 53 (UDP and TCP) on any address. To check: keabound test"
fi
if ! svc_actif dhcp4; then
  dire "Le DHCP est arrêté. Arrêtez l'ancien, puis lancez ici : keabound dhcp on" "DHCP is stopped. Stop the old one, then run here: keabound dhcp on"
fi
