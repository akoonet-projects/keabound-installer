# shellcheck shell=bash disable=SC2034
# Differences entre Debian et Ubuntu (systemd) et Alpine (OpenRC). Lu par install.sh et keabound.
if [ -d /run/systemd/system ]; then
  SYSTEME=debian KEA=_kea SSHD=ssh
  svc_nom() { case "$1" in dhcp4|dhcp6) echo "kea-$1-server" ;; *) echo "$1" ;; esac; }
  svc_actif() { systemctl is-active -q "$(svc_nom "$1")"; }
  svc() { systemctl "$2" "$(svc_nom "$1")"; }                          # svc SERVICE start|stop|restart
  svc_demarrage() { systemctl "$([ "$2" = oui ] && echo enable || echo disable)" -q "$(svc_nom "$1")"; }
  svc_hup() { systemctl kill -s HUP --kill-whom=main "$(svc_nom "$1")"; }
  journal_repere() { journalctl -n 0 --show-cursor | sed -n 's/^-- cursor: //p'; }
  journal_depuis() { journalctl -u "$(svc_nom "$1")" -o cat ${2:+--after-cursor="$2"}; }      # SERVICE REPERE
  journal_aide() { echo "journalctl -u $(svc_nom "$1") -n 30"; }
else
  SYSTEME=alpine KEA=kea SSHD=sshd
  svc_nom() { case "$1" in dhcp4|dhcp6) echo "kea-$1" ;; *) echo "$1" ;; esac; }
  # Kea est relance sans fin par OpenRC s'il s'arrete : c'est le processus qui compte
  svc_actif() { case "$1" in dhcp4|dhcp6|unbound) pgrep -x "$(svc_nom "$1")" >/dev/null ;; *) rc-service -q "$1" status >/dev/null 2>&1 ;; esac; }
  svc() { rc-service -q "$(svc_nom "$1")" "$2" 9>&-; }
  svc_demarrage() { if [ "$2" = oui ]; then rc-update -q add "$(svc_nom "$1")" default; else rc-update -q del "$(svc_nom "$1")" default 2>/dev/null || true; fi; }
  svc_hup() { pkill -HUP -x "$(svc_nom "$1")"; }
  journal_repere() { local l; l="fin-$RANDOM$RANDOM$RANDOM"; logger -t keabound "$l"; sleep 0.2; echo "$l"; }
  journal_depuis() { cat /var/log/messages.0 /var/log/messages 2>/dev/null | sed "1,/$2/d" | grep -F "$(svc_nom "$1")"; }
  journal_aide() { case "$1" in unbound) echo "tail -n 30 /var/log/unbound/unbound.log" ;; keabound-gui) echo "tail -n 30 /var/log/keabound-gui.log" ;; *) echo "grep $(svc_nom "$1") /var/log/messages | tail -n 30" ;; esac; }
fi
