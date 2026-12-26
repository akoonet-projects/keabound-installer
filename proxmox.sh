#!/bin/bash
# Keabound : cree un LXC Debian 13, Ubuntu ou Alpine avec Unbound, Kea et Keabound-GUI.
# A lancer en root sur l'hote Proxmox VE.
# Chaque question peut etre evitee avec une variable : SYSTEME (debian, ubuntu ou alpine), CTID, IP, PASSERELLE, IP6,
# PASSERELLE6, DOMAINE, PLAGE, PLAGE6, PONT, VLAN, STOCKAGE, NOM, LANGUE, et OUI=1
# pour accepter les valeurs proposees.
set -euo pipefail
export LC_ALL=C.UTF-8

ARCHIVE=https://codeload.github.com/akoonet-projects/keabound-installer/tar.gz/refs/heads/main
LANGUE=${LANGUE:-}
t() { if [ "$LANGUE" = en ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }
dire() { t "$1" "$2"; echo; }
stop() { t "ERREUR : $1" "ERROR: $2" >&2; echo >&2; exit 1; }

demander() {   # $1 = variable, $2 = question, $3 = valeur proposee, $4 = controle, $5 = vide permis
  local v
  while :; do
    if [ -n "${!1:-}" ]; then v=${!1}
    elif [ -n "${OUI:-}" ]; then v=$3
    else read -rp "$2${3:+ [$3]} : " v || exit 1; v=${v:-$3}; fi
    if [ -z "$v" ] && [ -n "${5:-}" ]; then printf -v "$1" ''; return 0; fi
    if [ -n "$v" ] && "$4" "$v"; then printf -v "$1" '%s' "$v"; return 0; fi
    if [ -n "${!1:-}${OUI:-}" ]; then stop "valeur invalide pour $1 : $v" "invalid value for $1: $v"; fi
    dire "  Valeur invalide" "  Invalid value"
  done
}

# ---------- controles ----------
est_ip4() { local o; [[ "$1" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
  for o in "${BASH_REMATCH[@]:1}"; do [ "$((10#$o))" -le 255 ] && [ "$o" = "$((10#$o))" ] || return 1; done; }
nombre() { local a b c d; IFS=. read -r a b c d <<<"$1"; echo $(((a << 24) + (b << 16) + (c << 8) + d)); }
adresse() { echo "$(($1 >> 24 & 255)).$(($1 >> 16 & 255)).$(($1 >> 8 & 255)).$(($1 & 255))"; }
bornes() { local m=$((32 - ${1#*/})) n; n=$(nombre "${1%/*}"); DEBUT=$((n >> m << m)); FIN=$((DEBUT + (1 << m) - 1)); }
dedans() { local n; n=$(nombre "$1"); [ "$n" -gt "$DEBUT" ] && [ "$n" -lt "$FIN" ]; }
est_cidr4() { [[ "$1" =~ ^[0-9.]+/([0-9]{1,2})$ ]] && [ "${BASH_REMATCH[1]}" -ge 8 ] && [ "${BASH_REMATCH[1]}" -le 29 ] && est_ip4 "${1%/*}" && bornes "$1" && dedans "${1%/*}"; }
est_passerelle() { est_ip4 "$1" && dedans "$1" && [ "$1" != "${IP%/*}" ]; }
est_plage() { local a b; [[ "$1" =~ ^([0-9.]+)\ *-\ *([0-9.]+)$ ]] || return 1; a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]}
  est_ip4 "$a" && est_ip4 "$b" && dedans "$a" && dedans "$b" && [ "$(nombre "$a")" -le "$(nombre "$b")" ]; }
est_ip6() { [[ "$1" == *:* && "$1" =~ ^[0-9a-fA-F:]+$ ]]; }
est_cidr6() { [[ "$1" == */64 ]] && est_ip6 "${1%/*}"; }
est_plage6() { [[ "$1" =~ ^([0-9a-fA-F:]+)\ *-\ *([0-9a-fA-F:]+)$ ]]; }
est_domaine() { [[ "$1" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*$ ]]; }
est_nom() { [[ "$1" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; }
est_systeme() { [[ "$1" =~ ^(debian|ubuntu|alpine)$ ]]; }
est_langue() { [[ "$1" =~ ^(fr|en)$ ]]; }
est_pont() { [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]] && [ -d "/sys/class/net/$1" ]; }
est_vlan() { [[ "$1" =~ ^[0-9]{1,4}$ ]] && [ "$((10#$1))" -ge 1 ] && [ "$((10#$1))" -le 4094 ]; }
est_stockage() { grep -qx -- "$1" <<<"$stockages"; }
est_libre() { [[ "$1" =~ ^[1-9][0-9]{2,8}$ ]] && pvesh get /cluster/nextid --vmid "$1" >/dev/null 2>&1; }

tmp="" cree=""
fin() {
  local c=$?
  [ -z "$tmp" ] || rm -rf "$tmp"
  if [ $c != 0 ] && [ -n "$cree" ]; then
    dire "L'installation a échoué. Pour supprimer le conteneur : pct stop $CTID; pct destroy $CTID" "Installation failed. To delete the container: pct stop $CTID; pct destroy $CTID" >&2
  fi
}

main() {
  [ "$(id -u)" = 0 ] || stop "à lancer en root" "run this as root"
  if ! command -v pct >/dev/null || ! command -v pveam >/dev/null; then stop "à lancer sur l'hôte Proxmox VE. Sur un Debian ordinaire : debian.sh" "run this on the Proxmox VE host. On an ordinary Debian: debian.sh"; fi
  [ "$(uname -m)" = x86_64 ] || stop "seul amd64 est prévu" "only amd64 is supported"

  demander LANGUE "Langue / Language (fr, en)" fr est_langue
  echo
  dire "Keabound : un LXC avec Unbound (DNS), Kea (DHCP) et Keabound-GUI" "Keabound: one LXC with Unbound (DNS), Kea (DHCP) and Keabound-GUI"
  echo

  local pont_defaut stockages stockage_defaut passerelle_defaut stock_modeles modele motif net ici base f
  demander SYSTEME "$(t "Système du conteneur (debian, ubuntu, alpine)" "Container system (debian, ubuntu, alpine)")" debian est_systeme
  demander CTID "$(t "Numéro du conteneur" "Container ID")" "$(pvesh get /cluster/nextid | tr -d '"')" est_libre
  demander NOM "$(t "Nom du conteneur" "Container name")" keabound est_nom
  pont_defaut=$(ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)
  demander PONT "$(t "Pont réseau" "Network bridge")" "${pont_defaut:-vmbr0}" est_pont
  demander VLAN "$(t "VLAN (Entrée pour aucun)" "VLAN (Enter for none)")" "" est_vlan vide
  demander IP "$(t "Adresse IPv4 fixe, avec le masque (ex. 192.168.1.53/24)" "Static IPv4 address, with prefix (e.g. 192.168.1.53/24)")" "" est_cidr4
  bornes "$IP"
  if ping -c 1 -W 1 "${IP%/*}" >/dev/null 2>&1; then stop "${IP%/*} répond déjà : cette adresse est prise" "${IP%/*} already answers: this address is in use"; fi
  passerelle_defaut=$(ip -4 route show default | sed -n 's/.* via \([^ ]*\).*/\1/p' | head -1)
  if [ -z "$passerelle_defaut" ] || ! est_passerelle "$passerelle_defaut"; then passerelle_defaut=$(adresse $((DEBUT + 1))); fi
  demander PASSERELLE "$(t "Passerelle" "Gateway")" "$passerelle_defaut" est_passerelle
  demander DOMAINE "$(t "Domaine local" "Local domain")" home.arpa est_domaine
  if [ "${IP#*/}" = 24 ]; then net="$(adresse $((DEBUT + 100)))-$(adresse $((DEBUT + 199)))"; else net=""; fi
  demander PLAGE "$(t "Plage DHCP (Kea restera arrêté)" "DHCP range (Kea will stay stopped)")" "$net" est_plage
  demander IP6 "$(t "Adresse IPv6 fixe en /64 (Entrée pour aucune)" "Static IPv6 address, /64 (Enter for none)")" "" est_cidr6 vide
  if [ -n "$IP6" ]; then
    demander PASSERELLE6 "$(t "Passerelle IPv6 (Entrée pour aucune)" "IPv6 gateway (Enter for none)")" "" est_ip6 vide
    demander PLAGE6 "$(t "Plage DHCPv6 début-fin (Entrée pour ne pas préparer DHCPv6)" "DHCPv6 range start-end (Enter to skip DHCPv6)")" "" est_plage6 vide
  fi
  stockages=$(pvesm status --content rootdir | awk 'NR > 1 && $3 == "active" { print $1 }')
  [ -n "$stockages" ] || stop "aucun stockage actif n'accepte les conteneurs" "no active storage accepts containers"
  stockage_defaut=$(grep -x local-lvm <<<"$stockages" || head -1 <<<"$stockages")
  demander STOCKAGE "$(t "Stockage" "Storage") ($(tr '\n' ' ' <<<"$stockages" | sed 's/ $//'))" "$stockage_defaut" est_stockage

  echo
  echo "  LXC $CTID ($NOM), $SYSTEME : ${IP}, $PONT${VLAN:+, VLAN $VLAN}, $STOCKAGE, 2 CPU, 2 Go RAM, 8 Go"
  echo "  $DOMAINE, DHCP $PLAGE${IP6:+, $IP6}${PLAGE6:+, DHCPv6 $PLAGE6}"
  if [ -z "${OUI:-}" ]; then read -rp "$(t "Créer ce conteneur ? (o/n)" "Create this container? (y/n)") " f; [[ "$f" =~ ^[oOyY] ]] || exit 1; fi

  # Fichiers de Keabound : ceux a cote de ce script, sinon ceux de GitHub
  tmp=$(mktemp -d); trap fin EXIT
  ici=$(cd "$(dirname "${BASH_SOURCE[0]:-/}")" 2>/dev/null && pwd || true)
  if [ ! -f "$ici/install.sh" ] || [ ! -f "$ici/keabound" ]; then
    curl -fsSL "$ARCHIVE" -o "$tmp/k.tar.gz" || stop "téléchargement de Keabound impossible (dépôt privé ? copiez alors tout le dossier sur cet hôte)" "cannot download Keabound (private repository? then copy the whole folder to this host)"
    mkdir "$tmp/k"; tar -xzf "$tmp/k.tar.gz" -C "$tmp/k" --strip-components=1; ici=$tmp/k
  fi
  tar -C "$ici" -czf "$tmp/keabound.tar.gz" VERSION install.sh services.sh keabound cherche-dhcp.py
  { for f in IP PASSERELLE DOMAINE PLAGE IP6 PLAGE6 LANGUE; do printf '%s=%q\n' "$f" "${!f:-}"; done; } > "$tmp/keabound.conf"

  dire "Modèle de conteneur..." "Container template..."
  case "$SYSTEME" in
    alpine) motif='^alpine-3[.](2[3-9]|[3-9][0-9])-default_.*amd64' ;;
    ubuntu) motif='^ubuntu-(24|26)[.]04-standard_.*amd64' ;;
    *) motif='^debian-13-standard_.*amd64' ;;
  esac
  stock_modeles=$(pvesm status --content vztmpl | awk 'NR > 1 && $3 == "active" { print $1 }')
  stock_modeles=$(grep -x local <<<"$stock_modeles" || head -1 <<<"$stock_modeles")
  [ -n "$stock_modeles" ] || stop "aucun stockage actif n'accepte les modèles de conteneurs" "no active storage accepts container templates"
  pveam update >/dev/null || true
  modele=$(pveam available --section system | awk -v m="$motif" '$2 ~ m { print $2 }' | sort -V | tail -1)
  [ -n "$modele" ] || stop "modèle introuvable : Debian 13, Ubuntu 24.04 ou 26.04, ou Alpine 3.23 et plus récent" "template not found: Debian 13, Ubuntu 24.04 or 26.04, or Alpine 3.23 and later"
  if ! grep -qF "$modele" <<<"$(pveam list "$stock_modeles")"; then pveam download "$stock_modeles" "$modele"; fi
  base="$stock_modeles:vztmpl/$modele"

  net="name=eth0,bridge=$PONT,ip=$IP,gw=$PASSERELLE"
  [ -z "$VLAN" ] || net+=",tag=$VLAN"
  [ -z "$IP6" ] || net+=",ip6=$IP6${PASSERELLE6:+,gw6=$PASSERELLE6}"
  pct create "$CTID" "$base" --hostname "$NOM" --searchdomain "$DOMAINE" --unprivileged 1 --features nesting=1 \
    --cores 2 --memory 2048 --swap 512 --rootfs "$STOCKAGE:8" --net0 "$net" --onboot 1 --startup order=1 \
    --timezone host --description "Keabound : Unbound + Kea + Keabound-GUI - http://${IP%/*}:8053"
  cree=1
  pct start "$CTID"
  for f in $(seq 30); do
    if pct exec "$CTID" -- getent hosts github.com >/dev/null 2>&1; then break; fi
    [ "$f" != 30 ] || stop "le conteneur n'accède pas à Internet : vérifiez l'adresse, la passerelle, le VLAN et le DNS de l'hôte" "the container cannot reach the Internet: check the address, gateway, VLAN and the host's DNS"
    sleep 1
  done
  if [ "$SYSTEME" = alpine ]; then pct exec "$CTID" -- apk add -q bash; fi
  pct exec "$CTID" -- mkdir -p /etc/keabound /root/keabound
  pct push "$CTID" "$tmp/keabound.conf" /etc/keabound/keabound.conf --perms 640
  pct push "$CTID" "$tmp/keabound.tar.gz" /root/keabound.tar.gz
  pct exec "$CTID" -- tar -xzf /root/keabound.tar.gz -C /root/keabound --no-same-owner
  pct exec "$CTID" -- bash /root/keabound/install.sh
  pct exec "$CTID" -- rm -rf /root/keabound /root/keabound.tar.gz
  echo
  dire "Pour entrer dans le conteneur : pct enter $CTID" "To enter the container: pct enter $CTID"
}
# debian.sh reprend les fonctions de ce fichier, sans rien lancer
if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then main "$@"; fi
