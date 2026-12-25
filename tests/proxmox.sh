#!/bin/bash
# Teste proxmox.sh avec de fausses commandes Proxmox : controles de saisie et parametres de pct.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; export T
cat > "$T/faux" <<'F'
#!/bin/bash
c=$(basename "$0"); echo "$c $*" >> "$T/journal"
case "$c $*" in
  "pvesh get /cluster/nextid") echo '"105"' ;;
  "pvesm status --content rootdir") printf 'Name Type Status\nlocal-lvm lvmthin active\nhs dir inactive\nzfs zfspool active\n' ;;
  "pvesm status --content vztmpl") printf 'Name Type Status\nlocal dir active\n' ;;
  "pveam available"*) printf 'system debian-12-standard_12.12-1_amd64.tar.zst\nsystem debian-13-standard_13.1-2_amd64.tar.zst\nsystem ubuntu-24.04-standard_24.04-2_amd64.tar.zst\nsystem ubuntu-25.10-standard_25.10-1_amd64.tar.zst\nsystem alpine-3.22-default_20250617_amd64.tar.xz\nsystem alpine-3.23-default_20260116_amd64.tar.xz\n' ;;
  "ping "*) exit 1 ;;
  "ip "*) echo 'default via 192.168.1.1 dev lo proto static' ;;
  "pct push"*) cp "$3" "$T/$(basename "$4")" ;;
esac
F
chmod +x "$T/faux"; for c in pct pvesh pvesm pveam ping ip; do ln -s faux "$T/$c"; done
export PATH="$T:$PATH"
essai() { : > "$T/journal"; env OUI=1 PONT=lo "$@" bash proxmox.sh > "$T/sortie" 2>&1; }

essai IP=192.168.1.53/24 || { cat "$T/sortie"; exit 1; }
grep -q '^pct create 105 local:vztmpl/debian-13-standard_13.1-2_amd64.tar.zst .*--unprivileged 1 .*--rootfs local-lvm:8 --net0 name=eth0,bridge=lo,ip=192.168.1.53/24,gw=192.168.1.1 ' "$T/journal"
grep -q '^PLAGE=192.168.1.100-192.168.1.199$' "$T/keabound.conf"
[ "$(tar -tzf "$T/keabound.tar.gz" | wc -l)" = 5 ]
essai IP=10.1.2.3/22 PASSERELLE=10.1.0.1 PLAGE=10.1.1.0-10.1.1.200 VLAN=20 STOCKAGE=zfs IP6=fd00::53/64 PASSERELLE6=fd00::1 LANGUE=en
grep -q 'ip=10.1.2.3/22,gw=10.1.0.1,tag=20,ip6=fd00::53/64,gw6=fd00::1 ' "$T/journal"
essai SYSTEME=alpine IP=192.168.1.53/24
grep -q '^pct create 105 local:vztmpl/alpine-3.23-default_20260116_amd64.tar.xz ' "$T/journal"
grep -q '^pct exec 105 -- apk add -q bash$' "$T/journal"
essai SYSTEME=ubuntu IP=192.168.1.53/24
grep -q '^pct create 105 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst ' "$T/journal"
for mauvais in "SYSTEME=arch IP=192.168.1.53/24" IP=192.168.1.53 IP=192.168.1.0/24 IP=192.168.1.300/24 "IP=192.168.1.53/24 PASSERELLE=192.168.2.1" \
  "IP=192.168.1.53/24 PLAGE=192.168.1.200-192.168.1.100" "IP=192.168.1.53/24 STOCKAGE=hs" "IP=192.168.1.53/24 DOMAINE=a_b" "IP=192.168.1.53/24 VLAN=5000" "IP=10.0.0.5/22"; do
  # shellcheck disable=SC2086
  if essai $mauvais || grep -q '^pct create' "$T/journal"; then echo "accepte a tort : $mauvais"; exit 1; fi
done
echo 'proxmox.sh : tout est OK'
