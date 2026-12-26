#!/bin/bash
# Mise a jour depuis une installation dont les agents et les comptes ont l'ancien nom (Keabound 2026.12.6), dans un LXC.
# tests/passage.sh debian/13 [dhcp-arrete|allowusers]
set -euo pipefail
cd "$(dirname "$0")/.."
IMAGE=$1; SYS=${IMAGE%%/*}; CAS=${2:-}; ANCIENNE=2c1ef9f
R=10.69.0
ici() { incus exec keabound --env GUI_ESSAI="${GUI_ESSAI:-}" -- "$@"; }
contient() { grep "$@" >/dev/null; }
titre() { echo; echo "### Passage${CAS:+ ($CAS)} : $1"; }
incus network create kb3 ipv4.address=$R.1/24 ipv4.nat=true ipv6.address=none ipv4.dhcp.ranges=$R.200-$R.250
incus launch "images:$IMAGE" keabound -c security.nesting=true -c limits.memory=2GiB -n kb3
if [ "$SYS" != alpine ]; then
  ici sh -c 'until systemctl is-system-running 2>/dev/null | grep -qE "running|degraded"; do sleep 1; done'
  ici sh -c "rm -f /etc/systemd/network/* /etc/netplan/* /run/systemd/network/*; printf '[Match]\nName=eth0\n[Network]\nAddress=$R.53/24\nGateway=$R.1\nDNS=$R.1\nIPv6AcceptRA=no\n' > /etc/systemd/network/eth0.network; systemctl stop systemd-networkd; ip -4 addr flush scope global; systemctl start systemd-networkd"
else
  sleep 10
  ici sh -c "printf 'auto lo\niface lo inet loopback\nauto eth0\niface eth0 inet static\n  address $R.53/24\n  gateway $R.1\n' > /etc/network/interfaces; echo nameserver $R.1 > /etc/resolv.conf"
  incus restart keabound; sleep 5
  for _ in $(seq 30); do if ici getent hosts dl-cdn.alpinelinux.org >/dev/null; then break; fi; sleep 1; done
  ici apk add -q bash
fi
for _ in $(seq 30); do if ici getent hosts github.com >/dev/null; then break; fi; sleep 1; done
ici mkdir -p /root/ancien /root/k /etc/keabound
git -c safe.directory='*' archive $ANCIENNE | ici tar -x -C /root/ancien
git -c safe.directory='*' archive HEAD | ici tar -x -C /root/k
printf '%s\n' "IP=$R.53/24" "PASSERELLE=$R.1" DOMAINE=maison.lan "PLAGE=$R.100-$R.149" LANGUE=fr | ici tee /etc/keabound/keabound.conf >/dev/null

titre "Ancienne version, avec Kea en marche, un client et deux reservations"
ici bash /root/ancien/install.sh > /tmp/install.log || { tail -40 /tmp/install.log; exit 1; }
MDP=$(sed -n 's/.*Mot de passe : //p' /tmp/install.log); [ ${#MDP} = 20 ]
incus network set kb3 ipv4.dhcp=false
ici keabound dhcp on
incus launch images:debian/13 client -n kb3
bail() { for _ in $(seq 40); do if incus exec client -- ip -4 addr show eth0 | contient -E "$1"; then return 0; fi; sleep 1; done; return 1; }
bail "$R\.1[0-4][0-9]/"
mac=$(incus exec client -- cat /sys/class/net/eth0/address)
python3 tests/passage.py $R.53 "$MDP" $R reserver 02:00:00:00:00:60 imprimante 60
python3 tests/passage.py $R.53 "$MDP" $R reserver "$mac" client 61
incus exec client -- networkctl reconfigure eth0; bail "$R\.61/"
ici id unboundgui; ici id unboundgui-dhcp
if ici id keaboundgui 2>/dev/null; then exit 1; fi
if [ "$CAS" = dhcp-arrete ]; then ici keabound dhcp off; fi
if [ "$CAS" = allowusers ]; then ici sh -c 'echo "AllowUsers unboundgui unboundgui-dhcp" > /etc/ssh/sshd_config.d/essai.conf; systemctl reload ssh'; fi
reservations() { ici python3 -c 'import json, re, sys; t = open("/etc/kea/kea-dhcp4.conf").read(); print(json.dumps(json.loads(re.sub(r"(?m)^\s*//.*$", "", t))["Dhcp4"]["subnet4"][0]["reservations"], sort_keys=True))'; }
avant=$(reservations); echo "Reservations : $avant"; [[ "$avant" == *imprimante* && "$avant" == *client* ]]
ici sh -c 'sha256sum /etc/kea/*.conf /etc/unbound/unbound.conf /etc/unbound/a-records.conf > /root/avant'
pids() { ici sh -c 'pgrep -x unbound; pgrep -x kea-dhcp4 || true' | tr '\n' ' '; }
p=$(pids)

titre "Mise a jour, en interrogeant le DNS sans arret"
rm -f /tmp/fin /tmp/dns; : > /tmp/dns
( while [ ! -e /tmp/fin ]; do
  if [ "$(dig +short +tries=1 +time=2 @$R.53 keabound.maison.lan 2>&1)" = "$R.53" ]; then echo ok; else echo "RATE $(date +%T)"; fi
  sleep 0.1
done >> /tmp/dns ) &
ici keabound update /root/k > /tmp/maj.log 2>&1 || { tail -60 /tmp/maj.log; exit 1; }
grep -i 'attention' /tmp/maj.log || true
[ "$(pids)" = "$p" ]                                        # ni Unbound ni Kea n'ont ete arretes
ici sha256sum -c --quiet /root/avant; [ "$(reservations)" = "$avant" ]
echo "Comptes juste apres : $(ici sh -c 'grep -o "^[a-z]*boundgui[a-z-]*" /etc/passwd' | tr '\n' ' ')"
ici id keaboundgui
if [ "$CAS" = dhcp-arrete ]; then
  if ici id unboundgui-dhcp 2>/dev/null; then echo 'ancien compte DHCP oublie'; exit 1; fi
else
  python3 tests/passage.py $R.53 "$MDP" $R verifier         # l'interface lit tout, avant meme le retrait des anciens comptes
fi

if [ "$CAS" = allowusers ]; then
  titre "SSH refuse encore les nouveaux comptes : les anciens continuent"
  sleep 60; ici id unboundgui; ici id unboundgui-dhcp
  python3 tests/passage.py $R.53 "$MDP" $R verifier
  ici sh -c 'echo "AllowUsers unboundgui unboundgui-dhcp keaboundgui keaboundgui-dhcp" > /etc/ssh/sshd_config.d/essai.conf; systemctl reload ssh'
  ici keabound status
fi

titre "Retrait des anciens comptes, par l'interface elle-meme"
debut=$SECONDS
for _ in $(seq 100); do if ! ici sh -c 'grep -q "^unboundgui" /etc/passwd || [ "$(tr -d "[:space:]" < /var/lib/keabound/comptes.json)" != "[]" ]'; then break; fi; sleep 6; done
echo "Fini apres $((SECONDS - debut)) s"
touch /tmp/fin; wait
ici cat /var/lib/keabound/comptes.json
if [ "$CAS" = dhcp-arrete ]; then
  if ici sh -c 'ls -d /usr/local/sbin/unbound-gui* /etc/sudoers.d/unbound* /var/lib/unbound-gui* 2>/dev/null'; then exit 1; fi
  ici keabound dhcp on
fi
ici bash -s < tests/ancien_nom.sh
echo "DNS : $(grep -c ok /tmp/dns) reponses, $(grep -c RATE /tmp/dns || true) ratees"; grep RATE /tmp/dns | head || true
if grep -q RATE /tmp/dns; then exit 1; fi
ici sha256sum -c --quiet /root/avant; [ "$(reservations)" = "$avant" ]
[ "$CAS" = dhcp-arrete ] || [ "$(pids)" = "$p" ]
python3 tests/passage.py $R.53 "$MDP" $R verifier
incus exec client -- networkctl reconfigure eth0; sleep 2; bail "$R\.61/"
python3 tests/passage.py $R.53 "$MDP" $R reserver 02:00:00:00:00:62 camera 62      # une modification, par le nouveau compte
[[ "$(reservations)" == *camera* && "$(reservations)" == *imprimante* ]]

titre "Restauration d'une sauvegarde d'avant le changement de nom"
ici sh -c 'keabound restore "$(ls /var/backups/keabound/*.tar.gz | head -1)"'
ici keabound status | tee /tmp/etat; contient 'Agents à jour' /tmp/etat
if [ "$CAS" != dhcp-arrete ]; then python3 tests/passage.py $R.53 "$MDP" $R verifier; fi

titre "Desinstallation du README"
if [ "$SYS" = alpine ]; then
  sed -n '/^Sur Alpine, en root/,$p' README.md | sed -n '/^```sh/,/^```$/p'
else
  sed -n '/^Sur un Debian ou un Ubuntu, en root/,$p' README.md | sed -n '/^```bash/,/^```$/p' | sed 's/^apt purge/apt-get purge -y -q/'
fi | grep -v '^```' | ici sh -c 'cat > /root/retrait.sh'
ici sh -e /root/retrait.sh > /tmp/retrait.log 2>&1 || { cat /tmp/retrait.log; exit 1; }
if ici sh -c 'grep -E "^(un|kea)bound" /etc/passwd | grep -v "^unbound:"; find /usr/local /etc /var/lib /var/backups /opt -name "*bound*gui*" | grep .'; then echo 'reste apres desinstallation'; exit 1; fi
echo; echo 'Passage au nouveau nom : tout est OK'
