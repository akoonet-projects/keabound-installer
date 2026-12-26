#!/bin/bash
# alpine.sh dans une vraie machine virtuelle Alpine, avec Incus. Usage : tests/vm-alpine.sh alpine/3.25
set -euo pipefail
cd "$(dirname "$0")/.."
R=10.68.0
ici() { incus exec debian --env GUI_ESSAI="${GUI_ESSAI:-}" -- "$@"; }
titre() { echo; echo "### VM Alpine : $1"; }
contient() { grep "$@" >/dev/null; }
pret() { for _ in $(seq 120); do if ici getent hosts dl-cdn.alpinelinux.org >/dev/null 2>&1; then return 0; fi; sleep 1; done; return 1; }
incus network create kb2 ipv4.address=$R.1/24 ipv4.nat=true ipv6.address=none ipv4.dhcp.ranges=$R.200-$R.250
incus launch "images:$1" debian --vm -c security.secureboot=false -c limits.memory=2GiB -c limits.cpu=2 -n kb2
pret
ici mkdir /root/k; git archive HEAD | ici tar -x -C /root/k

titre "Refus tant que l'adresse vient d'un serveur DHCP"
if ici env OUI=1 sh /root/k/alpine.sh > /tmp/refus 2>&1; then cat /tmp/refus; exit 1; fi
tail -1 /tmp/refus; contient 'adresse fixe' /tmp/refus; ici test ! -e /etc/keabound
carte=$(ici sh -c "ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1")
ici sh -c "printf 'auto lo\niface lo inet loopback\nauto $carte\niface $carte inet static\n  address $R.53/24\n  gateway $R.1\n' > /etc/network/interfaces; echo nameserver $R.1 > /etc/resolv.conf"
incus restart debian; sleep 5; pret

titre "Installation, reponses au clavier"
printf 'fr\n\n\nmaison.lan\n\n\no\n' | ici sh /root/k/alpine.sh | tee /tmp/install.log
contient 'Mot de passe : ' /tmp/install.log
ici keabound status
ici keabound test || echo '::warning::resolution Internet incomplete depuis cette machine'
nom=$(ici hostname -s)
dig +short @$R.53 "$nom.maison.lan" | contient -x "$R.53"

titre "DHCP"
incus network set kb2 ipv4.dhcp=false
ici keabound dhcp on
ici keabound dhcp reload
incus launch images:debian/13 client3 -n kb2
for _ in $(seq 40); do if incus exec client3 -- ip -4 addr show eth0 | contient -E "$R\.1[0-9][0-9]/"; then break; fi; sleep 1; done
incus exec client3 -- ip -4 addr show eth0 | grep -E "$R\.1[0-9][0-9]/"

titre "Redemarrage et mise a jour"
incus restart debian
for _ in $(seq 90); do if curl -fs -o /dev/null http://$R.53:8053/; then break; fi; sleep 1; done
for _ in $(seq 60); do if ici true 2>/dev/null; then break; fi; sleep 1; done
ici keabound update /root/k > /tmp/maj.log || { cat /tmp/maj.log; exit 1; }
ici keabound status | tee /tmp/etat
[ "$(grep -c ' active$' /tmp/etat)" = 4 ]

titre "Desinstallation du README"
sed -n '/^Sur Alpine, en root/,$p' README.md | sed -n '/^```sh/,/^```$/p' | grep -v '^```' > /tmp/retrait.sh
ici sh -c 'cat > /root/retrait.sh' < /tmp/retrait.sh
ici sh -e /root/retrait.sh > /tmp/retrait.log 2>&1 || { cat /tmp/retrait.log; exit 1; }
for x in keabound keaboundgui keaboundgui-dhcp unboundgui unboundgui-dhcp; do if ici id $x 2>/dev/null; then echo "compte $x encore present"; exit 1; fi; done
ici sh -c '[ ! -e /usr/sbin/unbound ] && [ ! -e /usr/sbin/kea-dhcp4 ] && [ ! -e /etc/keabound ]'
ici sh -c 'r=$(find /usr/local /etc /var/lib /var/backups /opt -name "*bound*gui*" -o -name "keabound*" 2>/dev/null); [ -z "$r" ] || { echo "reste : $r"; exit 1; }'
echo; echo 'alpine.sh : tout est OK'
