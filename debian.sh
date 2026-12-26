#!/bin/bash
# Keabound : installe Unbound, Kea et Keabound-GUI sur un Debian 13 ou un Ubuntu
# 24.04 ou 26.04 dedie, machine physique ou virtuelle (ou sur un Alpine, par alpine.sh). A lancer en root sur cette machine.
# Chaque question peut etre evitee avec une variable : IP, PASSERELLE, IP6, DOMAINE,
# PLAGE, PLAGE6, LANGUE, et OUI=1 pour accepter les valeurs proposees.
set -euo pipefail
export LC_ALL=C.UTF-8 PATH=/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin

ARCHIVE=https://codeload.github.com/akoonet-projects/keabound-installer/tar.gz/refs/heads/main
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
ici=$(cd "$(dirname "${BASH_SOURCE[0]:-/}")" 2>/dev/null && pwd || true)
if [ ! -f "$ici/install.sh" ] || [ ! -f "$ici/proxmox.sh" ]; then
  { if command -v curl >/dev/null; then curl -fsSL "$ARCHIVE"; else wget -qO- "$ARCHIVE"; fi; } > "$tmp/k.tar.gz" ||
    { echo "ERREUR : téléchargement impossible (dépôt privé ? copiez tout le dossier) / ERROR: download failed (private repository? copy the whole folder)" >&2; exit 1; }
  mkdir "$tmp/k"; tar -xzf "$tmp/k.tar.gz" -C "$tmp/k" --strip-components=1; ici=$tmp/k
fi
# Questions et controles communs aux deux installations
# shellcheck source=proxmox.sh
. "$ici/proxmox.sh"

# L'adresse doit deja etre celle de cette machine
est_ici4() { est_cidr4 "$1" && grep -qF " $1 " <<<"$(ip -4 -o addr show)"; }
est_ici6() { est_cidr6 "$1" && grep -qiF " $1 " <<<"$(ip -6 -o addr show)"; }

principal() {
  local carte ligne occupes sshd defaut f
  [ "$(id -u)" = 0 ] || stop "à lancer en root" "run this as root"
  if command -v pveversion >/dev/null; then stop "ceci est un hôte Proxmox : utilisez proxmox.sh, qui crée un conteneur" "this is a Proxmox host: use proxmox.sh, which creates a container"; fi
  # shellcheck source=/dev/null
  case "$(. /etc/os-release; echo "${ID:-}${VERSION_ID:-}")" in
    debian13|ubuntu24.04|ubuntu26.04|alpine3.2[3-9]*|alpine3.[3-9][0-9]*) ;;
    *) stop "il faut Debian 13, Ubuntu 24.04 ou 26.04, ou Alpine 3.23 et plus récent" "Debian 13, Ubuntu 24.04 or 26.04, or Alpine 3.23 and later is required" ;;
  esac
  [ ! -f /etc/keabound/installe ] || stop "Keabound est déjà installé. Pour le mettre à jour : keabound update" "Keabound is already installed. To update it: keabound update"
  if [ ! -f /etc/keabound/en-cours ]; then
    if [ -e /usr/sbin/unbound ] || [ -e /usr/sbin/kea-dhcp4 ]; then stop "Unbound ou Kea est déjà installé ici. Keabound demande une machine dédiée, pour ne rien écraser" "Unbound or Kea is already installed here. Keabound needs a dedicated machine, so that nothing is overwritten"; fi
    # 127.0.0.53 et .54 : systemd-resolved, qui ne gene pas
    occupes=$(ss -H -lntu | awk '$5 !~ /^127\.0\.0\.5[34]/ && $5 ~ /:(53|8053)$/ { print $5 }' | sort -u | tr '\n' ' ')
    [ -z "$occupes" ] || stop "un autre programme utilise déjà : $occupes" "another program already uses: $occupes"
  fi

  demander LANGUE "Langue / Language (fr, en)" fr est_langue
  echo
  dire "Keabound : Unbound (DNS), Kea (DHCP) et Keabound-GUI sur cette machine" "Keabound: Unbound (DNS), Kea (DHCP) and Keabound-GUI on this machine"
  echo

  sshd=$( [ ! -x /usr/sbin/sshd ] || { mkdir -p /run/sshd; /usr/sbin/sshd -T 2>/dev/null; } || true)
  if grep -qiE '^allow(users|groups) ' <<<"$sshd" && ! { grep -qix 'allowusers keaboundgui' <<<"$sshd" && grep -qix 'allowusers keaboundgui-dhcp' <<<"$sshd"; }; then
    stop "SSH limite les comptes autorisés. Ajoutez « keaboundgui keaboundgui-dhcp » à AllowUsers dans sshd_config, rechargez SSH, puis relancez ce script" "SSH restricts the allowed accounts. Add \"keaboundgui keaboundgui-dhcp\" to AllowUsers in sshd_config, reload SSH, then run this script again"
  fi

  carte=$(ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)
  [ -n "$carte" ] || stop "aucune route IPv4 par défaut" "no default IPv4 route"
  defaut=$(ip -4 -o addr show dev "$carte" scope global | awk '{ print $4; exit }')
  demander IP "$(t "Adresse IPv4 de cette machine" "IPv4 address of this machine")" "$defaut" est_ici4
  ligne=$(grep -F " $IP " <<<"$(ip -4 -o addr show)")
  # Sous Alpine, le client DHCP ne marque pas toujours l'adresse comme temporaire
  if [[ "$ligne" == *" dynamic "* ]] || pgrep -x 'udhcpc|dhcpcd' >/dev/null; then
    dire "ATTENTION : $IP est donnée par un serveur DHCP. Un serveur DNS et DHCP a besoin d'une adresse fixe, réglée sur la machine." "WARNING: $IP is given by a DHCP server. A DNS and DHCP server needs a static address, set on the machine itself."
    stop "réglez une adresse fixe, puis relancez ce script" "set a static address, then run this script again"
  fi
  bornes "$IP"
  defaut=$(ip -4 route show default | sed -n 's/.* via \([^ ]*\).*/\1/p' | head -1)
  demander PASSERELLE "$(t "Passerelle" "Gateway")" "$defaut" est_passerelle
  demander DOMAINE "$(t "Domaine local" "Local domain")" home.arpa est_domaine
  if [ "${IP#*/}" = 24 ]; then defaut="$(adresse $((DEBUT + 100)))-$(adresse $((DEBUT + 199)))"; else defaut=""; fi
  demander PLAGE "$(t "Plage DHCP (Kea restera arrêté)" "DHCP range (Kea will stay stopped)")" "$defaut" est_plage
  # Seule une adresse IPv6 fixe est proposee
  defaut=$(ip -6 -o addr show dev "$carte" scope global -dynamic 2>/dev/null | awk '$4 ~ /\/64$/ { print $4; exit }' || true)
  demander IP6 "$(t "Adresse IPv6 fixe de cette machine, en /64 (Entrée si aucune)" "Static IPv6 address of this machine, /64 (Enter if none)")" "$defaut" est_ici6 vide
  if [ -n "$IP6" ]; then
    demander PLAGE6 "$(t "Plage DHCPv6 début-fin (Entrée pour ne pas préparer DHCPv6)" "DHCPv6 range start-end (Enter to skip DHCPv6)")" "" est_plage6 vide
  fi

  echo
  echo "  $(hostname -s) ($carte) : $IP, $DOMAINE, DHCP $PLAGE${IP6:+, $IP6}${PLAGE6:+, DHCPv6 $PLAGE6}"
  if [ -z "${OUI:-}" ]; then read -rp "$(t "Installer ? (o/n)" "Install? (y/n)") " f; [[ "$f" =~ ^[oOyY] ]] || exit 1; fi

  mkdir -p /etc/keabound
  (umask 027; for f in IP PASSERELLE DOMAINE PLAGE IP6 PLAGE6 LANGUE; do printf '%s=%q\n' "$f" "${!f:-}"; done > /etc/keabound/keabound.conf)
  bash "$ici/install.sh"
}
principal
