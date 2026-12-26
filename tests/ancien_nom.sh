#!/bin/bash
# Dans la machine testee : aucun compte ni agent ne porte l'ancien nom de Keabound-GUI (seul /etc/kea/unbound-gui le garde).
r=$(grep '^unboundgui' /etc/passwd /etc/group; find /usr/local /etc/sudoers.d /var/lib /var/backups /run -name 'unbound*gui*' 2>/dev/null; grep -rl unboundgui /etc/sudoers.d /var/lib/keabound-gui* 2>/dev/null)
[ -z "$r" ] || { echo "Reste de l'ancien nom : $r"; exit 1; }
for c in keaboundgui keaboundgui-dhcp; do id "$c" || exit 1; done
# Ce dont la commande « nettoyer » se sert, avec les chemins de l'agent
for x in userdel pkill flock sudo bash; do echo "$x : $(PATH=/usr/sbin:/usr/bin:/sbin:/bin; readlink -f "$(command -v $x)")" || exit 1; PATH=/usr/sbin:/usr/bin:/sbin:/bin command -v $x >/dev/null || { echo "$x absent"; exit 1; }; done
echo "Aucun ancien nom"
