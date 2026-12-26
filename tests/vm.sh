#!/bin/bash
# debian.sh dans une vraie machine virtuelle Debian ou Ubuntu (noyau a elle, AppArmor), avec Incus.
# Usage : tests/vm.sh debian/13, ubuntu/24.04 ou ubuntu/26.04
set -euo pipefail
cd "$(dirname "$0")/.."
R=10.67.0
ici() { incus exec debian --env GUI_ESSAI="${GUI_ESSAI:-}" -- "$@"; }
titre() { echo; echo "### VM : $1"; }
contient() { grep "$@" >/dev/null; }
incus network create kb1 ipv4.address=$R.1/24 ipv4.nat=true ipv6.address=none ipv4.dhcp.ranges=$R.200-$R.250
incus launch "images:${1:-debian/13}" debian --vm -c security.secureboot=false -c limits.memory=2GiB -c limits.cpu=2 -n kb1
for _ in $(seq 120); do if ici true 2>/dev/null; then break; fi; sleep 1; done
for _ in $(seq 60); do if ici getent hosts deb.debian.org >/dev/null; then break; fi; sleep 1; done
ici systemd-detect-virt --vm
ici mkdir /root/k; git archive HEAD | ici tar -x -C /root/k
ici sh -c 'apt-get update -q >/dev/null; apt-get install -y -q openssh-server netcat-openbsd python3 >/dev/null'
refus() { if ici env OUI=1 DOMAINE=maison.lan "${@:2}" bash /root/k/debian.sh > /tmp/refus 2>&1; then echo 'accepte a tort'; exit 1; fi; tail -1 /tmp/refus; contient "$1" /tmp/refus; ici test ! -e /etc/keabound; }

titre "Refus, sans rien modifier"
refus 'adresse fixe'
carte=$(ici sh -c "ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1")
ici sh -c "rm -f /etc/systemd/network/* /etc/netplan/* /run/systemd/network/*; printf '[Match]\nName=$carte\n[Network]\nAddress=$R.53/24\nGateway=$R.1\nDNS=$R.1\n' > /etc/systemd/network/fixe.network; systemctl stop systemd-networkd; ip -4 addr flush scope global; systemctl start systemd-networkd"
for _ in $(seq 30); do if ici getent hosts deb.debian.org >/dev/null; then break; fi; sleep 1; done
refus 'valeur invalide pour IP' IP=$R.54/24
refus 'valeur invalide pour PLAGE' PLAGE=10.1.1.1-10.1.1.2
ici sh -c 'systemd-run -q --unit=occupe python3 -m http.server 8053; sleep 2'
refus 'utilise déjà'
ici systemctl stop occupe
ici sh -c 'echo "AllowUsers admin" > /etc/ssh/sshd_config.d/essai.conf'
refus 'keaboundgui keaboundgui-dhcp'

ici ip addr add $R.60/24 dev "$carte"
refus_paquets() { if ici env OUI=1 IP=$R.60/24 bash /root/k/debian.sh > /tmp/refus 2>&1; then exit 1; fi; tail -1 /tmp/refus; contient 'adresse principale' /tmp/refus; ici test ! -e /usr/sbin/unbound; }
ici sh -c 'rm -f /etc/ssh/sshd_config.d/essai.conf'
refus_paquets
ici ip addr del $R.60/24 dev "$carte"
ici rm -rf /etc/keabound /opt/keabound

titre "Installation, avec SSH sur le port 2222, AllowUsers et un nom de machine de 40 caracteres"
LONG=debian-$(printf 'a%.0s' $(seq 33)); ici sh -c "echo $LONG > /etc/hostname; hostname $LONG; echo 127.0.1.1 $LONG >> /etc/hosts"
ici sh -c 'printf "Port 2222\nAllowUsers admin keaboundgui keaboundgui-dhcp\n" > /etc/ssh/sshd_config.d/essai.conf; systemctl disable -q --now ssh.socket 2>/dev/null; systemctl enable -q ssh.service; systemctl restart ssh.service'
# Reponses au clavier : langue, IP, passerelle, domaine, plage, pas d'IPv6, confirmation
printf 'fr\n\n\nmaison.lan\n\n\no\n' | ici bash /root/k/debian.sh | tee /tmp/install.log
contient 'Mot de passe : ' /tmp/install.log
ici keabound status
ici keabound test || echo '::warning::resolution Internet incomplete depuis cette machine'
dig +short @$R.53 "$LONG.maison.lan" | contient -x "$R.53"
ici sh -c 'aa-status 2>/dev/null | grep -E "unbound|kea" || true'

titre "DHCP"
incus network set kb1 ipv4.dhcp=false
ici keabound dhcp on
ici keabound status | contient 'Serveur DHCP : agent à jour'
incus launch images:debian/13 client2 -n kb1
for _ in $(seq 40); do if incus exec client2 -- ip -4 addr show eth0 | contient -E "$R\.1[0-9][0-9]/"; then break; fi; sleep 1; done
incus exec client2 -- ip -4 addr show eth0 | grep -E "$R\.1[0-9][0-9]/"
incus exec client2 -- getent hosts "$LONG.maison.lan"

titre "Redemarrage, mise a jour et seconde installation refusee"
incus restart debian
for _ in $(seq 90); do if curl -fs -o /dev/null http://$R.53:8053/; then break; fi; sleep 1; done
for _ in $(seq 60); do if ici true 2>/dev/null; then break; fi; sleep 1; done
ici keabound update /root/k > /tmp/maj.log || { cat /tmp/maj.log; exit 1; }
ici keabound status | tee /tmp/etat
[ "$(grep -c ' active$' /tmp/etat)" = 4 ]
if ici env OUI=1 bash /root/k/debian.sh; then exit 1; fi

titre "Desinstallation du README"
sed -n '/^Sur un Debian ou un Ubuntu, en root/,$p' README.md | sed -n '/^```bash/,/^```$/p' | grep -v '^```' | sed 's/^apt purge/apt-get purge -y -q/' > /tmp/retrait.sh
ici sh -c 'cat > /root/retrait.sh' < /tmp/retrait.sh
ici bash -e /root/retrait.sh > /tmp/retrait.log 2>&1 || { cat /tmp/retrait.log; exit 1; }
for x in keabound keaboundgui keaboundgui-dhcp; do if ici id $x 2>/dev/null; then echo "compte $x encore present"; exit 1; fi; done
ici sh -c '[ ! -e /usr/sbin/unbound ] && [ ! -e /usr/sbin/kea-dhcp4 ] && [ ! -e /etc/keabound ]'
ici sh -c 'r=$(find /usr/local /etc /var/lib /var/backups /opt -name "*bound*gui*" -o -name "keabound*" 2>/dev/null); [ -z "$r" ] || { echo "reste : $r"; exit 1; }'
echo; echo 'debian.sh : tout est OK'
