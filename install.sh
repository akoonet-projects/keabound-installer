#!/bin/bash
# Installe ou met a jour Keabound dans un Debian 13 dedie. Appele par proxmox.sh,
# debian.sh et « keabound update ». Seul, il prend l'adresse actuelle de la machine :
#   DOMAINE=maison.lan PLAGE=192.168.1.100-192.168.1.199 bash install.sh
set -euo pipefail
umask 022
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive PATH=/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin

# Version d'unbound-gui testee avec cette version de Keabound
GUI_DEPOT=https://github.com/akoonet-projects/unbound-gui
GUI_COMMIT=a7d0ce6aa50d11ab2aa90a903143e500be032d30

ETC=/etc/keabound CONF=/etc/keabound/keabound.conf OPT=/opt/keabound DONNEES=/var/lib/keabound
ICI=$(cd "$(dirname "$0")" && pwd)
t() { if [ "${LANGUE:-fr}" = en ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }
dire() { t "$1" "$2"; echo; }
stop() { t "ERREUR : $1" "ERROR: $2" >&2; echo >&2; exit 1; }
etape() { echo; t "== $1" "== $2"; echo; }
attendre() { local n=$1; shift; for _ in $(seq "$n"); do if "$@" >/dev/null 2>&1; then return 0; fi; sleep 1; done; return 1; }
gui() { runuser -u keabound -- bash -c 'set -a; . /etc/keabound/gui.env; set +a; cd /opt/keabound/gui/app; exec ../venv/bin/python app.py "$@"' _ "$@"; }

[ "$(id -u)" = 0 ] || stop "à lancer en root" "run this as root"
# shellcheck source=/dev/null
. /etc/os-release
[ "${ID:-}${VERSION_ID:-}" = debian13 ] || stop "Debian 13 est nécessaire" "Debian 13 is required"
[ -d /run/systemd/system ] || stop "systemd est nécessaire" "systemd is required"
[ "$(dpkg --print-architecture)" = amd64 ] || [ "$(dpkg --print-architecture)" = arm64 ] || stop "seuls amd64 et arm64 sont prévus" "only amd64 and arm64 are supported"

# shellcheck source=/dev/null
[ ! -f "$CONF" ] || . "$CONF"
if [ -f "$ETC/installe" ]; then MAJ=1; else MAJ=""; fi
if [ -z "$MAJ" ] && [ ! -f "$ETC/en-cours" ] && { [ -e /usr/sbin/unbound ] || [ -e /usr/sbin/kea-dhcp4 ]; }; then
  stop "Unbound ou Kea est déjà installé ici. Keabound demande un conteneur neuf, pour ne rien écraser" "Unbound or Kea is already installed here. Keabound needs a fresh container, so that nothing is overwritten"
fi
install -d -m 755 "$ETC" "$OPT"
[ -n "$MAJ" ] || touch "$ETC/en-cours"

etape "Paquets Debian" "Debian packages"
# Aucun service ne doit demarrer avec sa configuration d'origine
POLITIQUE=/usr/sbin/policy-rc.d
if [ -z "$MAJ" ] && [ ! -e $POLITIQUE ]; then printf '#!/bin/sh\nexit 101\n' > $POLITIQUE; chmod 755 $POLITIQUE; trap 'rm -f $POLITIQUE' EXIT; fi
apt-get update -q
apt-get install -y -q --no-install-recommends unbound dns-root-data kea-dhcp4-server kea-dhcp6-server openssh-server openssh-client sudo git \
  curl ca-certificates iproute2 procps python3 python3-venv
[ -z "$MAJ" ] || apt-get upgrade -y -q
if [ -z "$MAJ" ]; then rm -f $POLITIQUE; trap - EXIT; fi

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
  cat > /etc/unbound/unbound.conf <<U
# Ecrit par Keabound a l'installation, jamais remplace ensuite.
# Noms, blocages, redirections et reseaux autorises se gerent dans unbound-gui.
include-toplevel: "/etc/unbound/unbound.conf.d/*.conf"
server:
  interface: 127.0.0.1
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
  # Les domaines ajoutes dans l'onglet Redirections n'y sont pas soumis.
  private-address: 10.0.0.0/8
  private-address: 172.16.0.0/12
  private-address: 192.168.0.0/16
  private-address: 169.254.0.0/16
  private-address: fc00::/7
  private-address: fe80::/10
  # Le domaine local ne sort jamais sur Internet
  local-zone: "$DOMAINE" static
  # "yes" est necessaire pour la page « Sites demandes » d'unbound-gui
  log-replies: no
U
  if [ ! -f /etc/unbound/a-records.conf ]; then
    { echo "   local-zone: \"$NOM.$DOMAINE\" transparent"
      echo "   local-data: \"$NOM.$DOMAINE A $HOTE\""
      [ -z "$HOTE6" ] || echo "   local-data: \"$NOM.$DOMAINE AAAA $HOTE6\""
      echo "   local-data-ptr: \"$HOTE $NOM.$DOMAINE\""
    } > /etc/unbound/a-records.conf
  fi
  systemctl enable -q unbound; systemctl restart unbound || true     # cree aussi la cle racine, tiree de dns-root-data
  unbound-checkconf >/dev/null
  attendre 20 unbound-control status || stop "Unbound ne démarre pas : journalctl -u unbound" "Unbound does not start: journalctl -u unbound"
fi

# ---------- Kea : configure, mais arrete ----------
if [ -z "$MAJ" ]; then
  etape "Kea (préparé, mais arrêté)" "Kea (ready, but stopped)"
  systemctl disable -q --now kea-dhcp4-server kea-dhcp6-server
  cat > /etc/kea/kea-dhcp4.conf <<K
// Ecrit par Keabound a l'installation, jamais remplace ensuite.
// Les reservations se gerent dans unbound-gui, onglet DHCP.
{
  "Dhcp4": {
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
  "Dhcp6": {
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
  for v in 4 ${PLAGE6:+6}; do chown _kea:_kea "/etc/kea/kea-dhcp$v.conf"; chmod 640 "/etc/kea/kea-dhcp$v.conf"; done
fi

# ---------- unbound-gui, sans Docker ----------
etape "unbound-gui" "unbound-gui"
ANCIEN=$(readlink "$OPT/gui" || true)
NEUF=$OPT/gui-${GUI_COMMIT:0:12}
if [ ! -f "$NEUF/complet" ]; then
  rm -rf "$NEUF"; git init -q "$NEUF"
  git -C "$NEUF" fetch -q --depth 1 "$GUI_DEPOT" "$GUI_COMMIT" || stop "téléchargement d'unbound-gui impossible" "cannot download unbound-gui"
  git -C "$NEUF" -c advice.detachedHead=false checkout -q "$GUI_COMMIT"
  rm -rf "$NEUF/.git" "$NEUF/docs" "$NEUF/tests"
  python3 -m venv "$NEUF/venv"
  "$NEUF/venv/bin/pip" install -q --disable-pip-version-check --no-cache-dir --require-hashes --only-binary :all: -r "$NEUF/requirements.txt"
  touch "$NEUF/complet"
fi
id keabound >/dev/null 2>&1 || useradd --system --home-dir "$DONNEES" --shell /usr/sbin/nologin keabound
install -d -m 700 -o keabound -g keabound "$DONNEES"
if [ ! -f "$ETC/gui.env" ]; then
  # SSH peut ecouter sur un autre port que 22
  mkdir -p /run/sshd
  PORT_SSH=$(/usr/sbin/sshd -T 2>/dev/null | awk '$1 == "port" { p = p ? p : $2 } END { print p ? p : 22 }')
  cat > "$ETC/gui.env" <<E
# Reglages d'unbound-gui. Ensuite : systemctl restart keabound-gui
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
cat > /etc/systemd/system/keabound-gui.service <<S
[Unit]
Description=unbound-gui (Keabound)
After=network-online.target unbound.service ssh.service
Wants=network-online.target

[Service]
User=keabound
EnvironmentFile=$ETC/gui.env
WorkingDirectory=$OPT/gui/app
ExecStart=$OPT/gui/venv/bin/python app.py
Restart=on-failure
RestartSec=5
UMask=0077
MemoryMax=75%
TasksMax=200
NoNewPrivileges=yes
CapabilityBoundingSet=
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
systemctl enable -q --now ssh.service 2>/dev/null || true
repond() { curl -fs -m 3 -o /dev/null http://127.0.0.1:8053/; }
ln -sfn "$NEUF" "$OPT/gui"
systemctl enable -q keabound-gui; systemctl restart keabound-gui
if ! attendre 30 repond; then
  if [ -n "$ANCIEN" ] && [ "$ANCIEN" != "$NEUF" ]; then ln -sfn "$ANCIEN" "$OPT/gui"; systemctl restart keabound-gui; fi
  stop "unbound-gui ne démarre pas : journalctl -u keabound-gui" "unbound-gui does not start: journalctl -u keabound-gui"
fi
CLE=$(cat "$DONNEES/ssh/id_ed25519.pub")
bash "$OPT/gui/server/setup.sh" "$CLE" "$HOTE"
if [ -f "$DONNEES/dhcp.json" ] && grep -q "\"$HOTE\"" "$DONNEES/dhcp.json" && systemctl is-active -q kea-dhcp4-server; then
  bash "$OPT/gui/server/setup-dhcp.sh" "$CLE" "$HOTE"
fi
grep -q 'Agents à jour' <<<"$(gui agents)" || stop "unbound-gui ne joint pas Unbound en SSH : keabound status" "unbound-gui cannot reach Unbound over SSH: keabound status"
for d in "$OPT"/gui-*; do [ "$d" = "$NEUF" ] || [ "$d" = "$ANCIEN" ] || rm -rf "$d"; done

# ---------- commande keabound ----------
install -m 755 "$ICI/keabound" /usr/local/sbin/keabound
install -m 755 "$ICI/cherche-dhcp.py" "$OPT/cherche-dhcp.py"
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
echo "  http://$HOTE:8053"
if [ -n "$MDP" ]; then
  dire "  Compte : admin    Mot de passe : $MDP" "  Account: admin    Password: $MDP"
  dire "  Notez-le maintenant : il n'est gardé nulle part en clair." "  Write it down now: it is not stored in clear text anywhere."
fi
echo
if ! keabound test >/dev/null 2>&1; then
  dire "ATTENTION : Unbound ne résout pas encore les noms d'Internet. Le pare-feu doit laisser ce conteneur sortir vers le port 53 (UDP et TCP) de toute adresse. Pour vérifier : keabound test" "WARNING: Unbound cannot resolve Internet names yet. The firewall must let this container out to port 53 (UDP and TCP) on any address. To check: keabound test"
fi
if ! systemctl is-active -q kea-dhcp4-server; then
  dire "Le DHCP est arrêté. Arrêtez l'ancien, puis lancez ici : keabound dhcp on" "DHCP is stopped. Stop the old one, then run here: keabound dhcp on"
fi
