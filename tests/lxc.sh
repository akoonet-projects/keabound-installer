#!/bin/bash
# Test de bout en bout dans un vrai LXC non privilegie (Incus) : tests/lxc.sh debian/13, ou alpine/3.25
# A lancer sur une machine jetable, en root, avec Incus initialise.
set -euo pipefail
cd "$(dirname "$0")/.."
IMAGE=${1:-debian/13}; SYS=${IMAGE%%/*}
R=10.66.0
ici() { incus exec keabound --env GUI_ESSAI="${GUI_ESSAI:-}" -- "$@"; }
contient() { grep "$@" >/dev/null; }     # lit tout, contrairement a grep -q
titre() { echo; echo "### $1"; }
incus network create kb0 ipv4.address=$R.1/24 ipv4.nat=true ipv6.address=fd66::1/64 ipv6.nat=true ipv4.dhcp.ranges=$R.200-$R.250
incus launch "images:$IMAGE" keabound -c security.nesting=true -c limits.memory=2GiB -n kb0
if [ "$SYS" != alpine ]; then
ici sh -c 'until systemctl is-system-running 2>/dev/null | grep -qE "running|degraded"; do sleep 1; done'
# Adresse fixe, comme dans Proxmox
ici sh -c "rm -f /etc/systemd/network/* /etc/netplan/* /run/systemd/network/*; printf '[Match]\nName=eth0\n[Network]\nAddress=$R.53/24\nAddress=fd66::53/64\nGateway=$R.1\nDNS=$R.1\nIPv6AcceptRA=no\n' > /etc/systemd/network/eth0.network; systemctl stop systemd-networkd; ip -4 addr flush scope global; systemctl start systemd-networkd"
else
  sleep 10
  ici sh -c "printf 'auto lo\niface lo inet loopback\nauto eth0\niface eth0 inet static\n  address $R.53/24\n  gateway $R.1\niface eth0 inet6 static\n  address fd66::53/64\n' > /etc/network/interfaces; echo nameserver $R.1 > /etc/resolv.conf"
  incus restart keabound; sleep 5
  for _ in $(seq 30); do if ici getent hosts dl-cdn.alpinelinux.org >/dev/null; then break; fi; sleep 1; done
  ici apk add -q bash
fi
for _ in $(seq 30); do if ici getent hosts github.com >/dev/null; then break; fi; sleep 1; done
[ "$(ici cat /proc/self/uid_map | awk '{print $2}')" != 0 ]          # bien non privilegie
ici mkdir -p /root/k /etc/keabound
tar -cz VERSION install.sh services.sh keabound cherche-dhcp.py | ici tar -xz -C /root/k --no-same-owner
printf '%s\n' "IP=$R.53/24" "PASSERELLE=$R.1" DOMAINE=maison.lan "PLAGE=$R.100-$R.149" IP6=fd66::53/64 PLAGE6=fd66::1000-fd66::1fff LANGUE=fr | ici tee /etc/keabound/keabound.conf >/dev/null

titre "Installation"
ici bash /root/k/install.sh | tee /tmp/install.log
MDP=$(sed -n 's/.*Mot de passe : //p' /tmp/install.log); [ ${#MDP} = 20 ]
DERNIERE=$(git ls-remote --tags https://github.com/akoonet-projects/keabound-gui | grep -oE '20[0-9]{2}\.[0-9]+\.[0-9]+$' | sort -V | tail -1)
[ -n "${GUI_ESSAI:-}" ] || ici grep -x "VERSION = '$DERNIERE'" /opt/keabound/gui/app/app.py      # la derniere interface publiee
ici keabound status
if ici pgrep -x kea-dhcp4; then echo 'Kea ne doit pas demarrer seul'; exit 1; fi
ici keabound test || echo '::warning::resolution Internet incomplete depuis cette machine'

ici keabound backup      # avant tout demarrage de Kea

titre "DNS depuis le reseau, en IPv4 et IPv6"
dig +short @$R.53 keabound.maison.lan | contient -x "$R.53"
dig +short @fd66::53 keabound.maison.lan AAAA | contient -x fd66::53
dig +short @$R.53 -x $R.53 | contient '^keabound'
dig @$R.53 inconnu.maison.lan | contient NXDOMAIN

titre "Interface : connexion, puis page des noms"
curl -fs -c /tmp/c -H 'Content-Type: application/json' -d "{\"mot_de_passe\":\"$MDP\"}" http://$R.53:8053/api/connexion | contient jeton
ici keabound status | contient 'Agents à jour'
if ici grep -rqs "$MDP" /etc /var/lib /opt/keabound/VERSION /var/log; then echo 'mot de passe en clair'; exit 1; fi

titre "DHCP : refus tant qu'un autre serveur repond"
if ici keabound dhcp on 2>&1 | tee /tmp/refus; then exit 1; fi
grep -q "$R.1" /tmp/refus
incus network set kb0 ipv4.dhcp=false ipv6.dhcp=false
ici keabound dhcp on
ici keabound status | contient 'Serveur DHCP : agent à jour'
page_dhcp() { curl -fs -b /tmp/c http://$R.53:8053/api/dhcp | tee /tmp/dhcp.json | python3 -c 'import json, sys; r = json.load(sys.stdin); assert r["type"] == "kea" and not r["erreur"] and not r["alertes"] and r["droits"], r; assert len(r["appareils"]) >= int(sys.argv[1]), r' "$1"; }
page_dhcp 0

ici bash -s < tests/ancien_nom.sh
[ "$(ici cat /var/lib/keabound/comptes.json | tr -d '[:space:]')" = '[]' ]

titre "Un vrai client recoit une adresse de Kea, et son DNS"
incus launch images:debian/13 client -n kb0
for _ in $(seq 40); do if incus exec client -- ip -4 addr show eth0 | contient -E "$R\.1[0-4][0-9]/"; then break; fi; sleep 1; done
incus exec client -- ip -4 addr show eth0 | grep -E "$R\.1[0-4][0-9]/"
incus exec client -- getent hosts keabound.maison.lan | contient "$R.53\|fd66::53"
ici grep "$R.1" /var/lib/kea/kea-leases4.csv
page_dhcp 1

titre "Rechargement et redemarrage de Kea"
pid() { ici pgrep -x kea-dhcp4; }
bail() { incus exec client -- networkctl reconfigure eth0; for _ in $(seq 20); do sleep 1; if incus exec client -- ip -4 addr show eth0 | contient -E "$1"; then return 0; fi; done; return 1; }
avant=$(pid)
ici sed -i "s/$R.100 - $R.149/$R.160 - $R.169/" /etc/kea/kea-dhcp4.conf
ici keabound dhcp reload
[ "$(pid)" = "$avant" ]                                        # sans arret
bail "$R\.16[0-9]/"                                            # la nouvelle plage est bien utilisee
ici cp -p /etc/kea/kea-dhcp4.conf /root/bon.conf
ici sed -i 's/"valid-lifetime": 43200/"valid-lifetime": "erreur"/' /etc/kea/kea-dhcp4.conf
for x in reload restart; do if ici keabound dhcp $x; then echo 'erreur acceptee'; exit 1; fi; done
[ "$(pid)" = "$avant" ]                                        # Kea tourne toujours
ici cp -p /root/bon.conf /etc/kea/kea-dhcp4.conf
ici keabound dhcp restart
[ "$(pid)" != "$avant" ]
ici sed -i "s/$R.160 - $R.169/$R.100 - $R.149/" /etc/kea/kea-dhcp4.conf
ici keabound dhcp reload

titre "Nouveautes de l'interface : ping, Kea, mises a jour, HTTPS"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=dns.example.net -addext subjectAltName=DNS:dns.example.net -keyout /tmp/cle.pem -out /tmp/cert.pem 2>/dev/null
python3 tests/interface.py $R.53 "$MDP" $R
[ "$(ici keabound status | head -1)" = "Keabound $(cat VERSION) - https://dns.example.net" ]
curl -fs -o /dev/null --cacert /tmp/cert.pem --resolve dns.example.net:443:$R.53 https://dns.example.net/
[ "$(curl -s -o /dev/null -w '%{redirect_url}' http://$R.53:8053/)" = https://dns.example.net/ ]
ici keabound https off; curl -fs -o /dev/null http://$R.53:8053/
ici sh -c 'runuser -u keabound -- lego --version'

titre "Redemarrage du conteneur"
incus restart keabound
for _ in $(seq 40); do if curl -fs -o /dev/null http://$R.53:8053/; then break; fi; sleep 1; done
ici keabound status | tee /tmp/etat
[ "$(grep -c ' active$' /tmp/etat)" = 5 ]
dig +short @$R.53 keabound.maison.lan | contient -x "$R.53"

titre "Interface : redemarrer Unbound, et modifier les noms"
ici sh -c 'runuser -u keabound -- ssh -q -i /var/lib/keabound/ssh/id_ed25519 -o UserKnownHostsFile=/var/lib/keabound/ssh/known_hosts keaboundgui@'$R.53' redemarrer' | contient redemarre
dig +short @$R.53 keabound.maison.lan | contient -x "$R.53"
ici sh -c 'runuser -u keabound -- ssh -q -i /var/lib/keabound/ssh/id_ed25519 -o UserKnownHostsFile=/var/lib/keabound/ssh/known_hosts keaboundgui@'$R.53' etat' | contient actif=oui

titre "Mise a jour : les reglages restent, une sauvegarde est faite"
ici sh -c 'echo "# essai" >> /etc/unbound/unbound.conf; sha256sum /etc/unbound/unbound.conf /etc/kea/*.conf /etc/keabound/gui.env > /root/avant'
ici keabound update /root/k > /tmp/maj.log || { cat /tmp/maj.log; exit 1; }
ici sha256sum -c --quiet /root/avant
if grep -q 'Mot de passe :' /tmp/maj.log; then echo 'mot de passe change'; exit 1; fi
curl -fs -H 'Content-Type: application/json' -d "{\"mot_de_passe\":\"$MDP\"}" http://$R.53:8053/api/connexion | contient jeton

titre "Restauration"
ici sh -c 'echo "   local-data: \"essai.maison.lan A 10.66.0.9\"" >> /etc/unbound/a-records.conf; unbound-control reload'
dig +short @$R.53 essai.maison.lan | contient -x 10.66.0.9
# Comme apres une reinstallation : autre cle autorisee, autre empreinte SSH de la machine
reinstaller() { ici bash -c 'rm -f /etc/ssh/ssh_host_*; ssh-keygen -A >/dev/null; if [ -d /run/systemd/system ]; then systemctl restart ssh; else rc-service -q sshd restart; fi; rm -f /tmp/autre*; ssh-keygen -q -t ed25519 -N "" -f /tmp/autre; for f in /var/lib/keabound-gui*/.ssh/authorized_keys; do sed -i "s#ssh-ed25519 .*#$(cut -d" " -f1,2 /tmp/autre.pub)#" "$f"; done'; }
reinstaller
if ici keabound status | contient 'Agents à jour'; then echo 'la liaison devait etre rompue'; exit 1; fi
ici sh -c 'keabound restore "$(ls /var/backups/keabound/*.tar.gz | head -1)"'
[ -z "$(dig +short @$R.53 essai.maison.lan)" ]
ici keabound status | contient 'Agents à jour'
reinstaller
ici sh -c 'keabound restore "$(ls /var/backups/keabound/*.tar.gz | tail -1)"'      # celle-ci connait le serveur DHCP
ici keabound status | tee /tmp/etat
grep -q 'Agents à jour' /tmp/etat; grep -q 'Serveur DHCP : agent à jour' /tmp/etat

titre "Sauvegarde chiffree de l'interface, commande du README"
printf '%s\n' "$MDP" | ici tee /root/mot-de-passe-sauvegarde >/dev/null
grep '^runuser .*app.py sauvegarde' README.md | ici bash -e
ici sh -c 'head -c 11 /root/keabound-gui-*.sauvegarde' | contient unbound-gui

titre "Arret du DHCP, et refus d'ecraser une machine existante"
ici keabound dhcp off
if ici keabound dhcp reload; then exit 1; fi
if ici pgrep "^kea-dhcp"; then exit 1; fi
incus exec client -- sh -c 'apt-get install -y -q unbound >/dev/null 2>&1 || { sleep 5; apt-get update -q >/dev/null; apt-get install -y -q unbound >/dev/null; }'
tar -cz install.sh services.sh VERSION keabound cherche-dhcp.py | incus exec client -- tar -xz -C /root
if incus exec client -- bash /root/install.sh; then exit 1; fi
echo; echo 'Keabound : tout est OK'
