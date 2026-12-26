# Keabound

[Français](README.md) · **English**

A ready-to-use DNS and DHCP server, for Proxmox VE, Debian 13, Ubuntu LTS or Alpine Linux. One command creates an LXC container, or sets up your machine, with:

- **[Unbound](https://nlnetlabs.nl/projects/unbound/)**: recursive DNS resolver, with DNSSEC;
- **[Kea](https://www.isc.org/kea/)**: DHCP server, for IPv4 and, if you want it, IPv6;
- **[Keabound-GUI](https://github.com/akoonet-projects/keabound-gui)**: the web interface that manages both, already connected.

This repository, `keabound-installer`, installs everything, interface included. If you already have your own Unbound or Kea servers, you only need [Keabound-GUI](https://github.com/akoonet-projects/keabound-gui).

## Disclaimer

- **Use at your own risk.** Keabound is provided as is, without any warranty. The author accepts no liability for bugs, service outages, data loss or any other damage related to its use.
- **Independent project.** The author is not affiliated with NLnet Labs (Unbound), ISC (Kea) or Proxmox. These names are only used to identify the software involved.

## Installation on Proxmox

You need Proxmox VE on an amd64 processor, with a Debian 13, Ubuntu (24.04 or 26.04) or Alpine (3.23 or later) template available, a free static IPv4 address and Internet access.

On the Proxmox host, as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/akoonet-projects/keabound-installer/main/proxmox.sh)"
```

As long as this repository is private, that command does not work: copy the whole folder to the host, then run `bash proxmox.sh` in it.

The script asks its questions, then shows the address of the interface and the password of the `admin` account. **Write it down: it is shown only once.**

| Question | Suggested value |
|---|---|
| System | `debian` (or `ubuntu`, or `alpine`, lighter) |
| Container ID and name | next free one, `keabound` |
| Network bridge and VLAN | the host's, no VLAN |
| IPv4 address and gateway | no address, the host's gateway |
| Local domain | `home.arpa` |
| DHCP range | .100 to .199 on a /24 network |
| IPv6 address, gateway and DHCPv6 range | none |
| Storage | `local-lvm` if it exists |

To skip all questions:

```bash
LANGUE=en OUI=1 IP=192.168.1.53/24 PASSERELLE=192.168.1.1 DOMAINE=home.lan bash proxmox.sh
```

`OUI=1` accepts the suggested values, `PASSERELLE` is the gateway and `DOMAINE` the domain. Other variables: `SYSTEME` (system), `CTID`, `NOM` (name), `PONT` (bridge), `VLAN`, `STOCKAGE` (storage), `PLAGE` (DHCP range), `IP6`, `PASSERELLE6`, `PLAGE6`, `LANGUE` (language).

The container is unprivileged, with 2 cores, 2 GB of memory and 8 GB of disk.

## Installation on Debian or Ubuntu

For a physical or virtual machine. You need a **dedicated** Debian 13, Ubuntu 24.04 or Ubuntu 26.04, without Unbound or Kea, on amd64 or arm64, with its static IPv4 address already set. As root:

```bash
apt install -y curl
bash -c "$(curl -fsSL https://raw.githubusercontent.com/akoonet-projects/keabound-installer/main/debian.sh)"
```

As long as this repository is private, copy the whole folder to the machine, then run `bash debian.sh` in it.

The script suggests the machine's own address and gateway, and asks for the local domain and the DHCP range. It stops without changing anything if the address comes from a DHCP server, if port 53 or 8053 is already in use, or if SSH restricts the allowed accounts without accepting `keaboundgui` and `keaboundgui-dhcp`.

Without questions: `LANGUE=en OUI=1 DOMAINE=home.lan bash debian.sh`. Other variables: `IP`, `PASSERELLE`, `PLAGE`, `IP6`, `PLAGE6`.

- Plan for 2 cores, 2 GB of memory and 8 GB of disk.
- The script does not change your firewall. If there is one, open ports 53 (UDP and TCP), 67 (UDP), 8053 and 443 (TCP) to the local network, plus 547 (UDP) for DHCPv6. The machine must also be able to reach itself over SSH.
- `keabound update` updates all the packages of the machine.

## Installation on Alpine

For a physical or virtual machine, with a **dedicated** Alpine 3.23 or later and a static IPv4 address already set. As root:

```sh
sh -c "$(wget -qO- https://raw.githubusercontent.com/akoonet-projects/keabound-installer/main/alpine.sh)"
```

As long as this repository is private, copy the whole folder to the machine, then run `sh alpine.sh` in it. The questions, variables, ports to open and `keabound` commands are the same as on Debian.

| | Debian, Ubuntu | Alpine |
|---|---|---|
| Services | `systemctl restart NAME` | `rc-service NAME restart` |
| Kea | `kea-dhcp4-server` | `kea-dhcp4` |
| Unbound log | `journalctl -u unbound` | `/var/log/unbound/unbound.log` |
| Kea log | `journalctl -u kea-dhcp4-server` | `/var/log/messages` |
| Keabound-GUI log | `journalctl -u keabound-gui` | `/var/log/keabound-gui.log` |

- The Unbound and Kea versions are those of your Alpine release, often newer than Debian's.
- `keabound update` stays on the same Alpine release. Before moving to the next one, make a backup; then run `keabound update` again, because Python changes version.

## Starting DHCP

**Kea is ready but stopped**, because two DHCP servers on the same network interfere with each other. Stop the old one, then on the Keabound server, as root:

```bash
keabound dhcp on
```

The command first looks for another IPv4 DHCP server and refuses to start if one answers. It then connects Kea to Keabound-GUI, Network page.

Reservations, networks and ranges are managed in the interface, on the Network page. They apply immediately. Other options are edited in `/etc/kea/kea-dhcp4.conf` (or `kea-dhcp6.conf`), then:

```bash
keabound dhcp reload
```

The command checks the file before loading it. If it contains an error, the error is shown and Kea keeps running with the previous configuration. Devices already connected pick up the new settings when they renew their lease.

For IPv6, your router must tell devices to use DHCPv6 (the "Managed" flag in its advertisements).

## HTTPS

In the interface, Settings > Interface, HTTPS name and certificate: give the interface a name, then import your certificate or request one from Let's Encrypt ([guide](https://github.com/akoonet-projects/keabound-gui/blob/main/README.en.md)).

The HTTPS port is 443, or 8443 if 443 was already in use at installation. Open it in your firewall. To change it, edit both `PORT_HTTPS` and `PORT_TLS` in `/etc/keabound/gui.env`, then restart `keabound-gui`.

If the certificate locks you out, `keabound https off` reopens the interface over HTTP.

## Commands

As root, in the container (`pct enter ID`) or on the machine:

| Command | Purpose |
|---|---|
| `keabound status` | state of the services |
| `keabound test` | checks DNS resolution and DNSSEC |
| `keabound dhcp on` / `off` | starts or stops Kea |
| `keabound dhcp reload` | checks then reloads the Kea configuration, without interruption |
| `keabound dhcp restart` | checks the configuration, then restarts Kea |
| `keabound https off` | reopens the interface over HTTP, if its certificate is a problem |
| `keabound password` | changes the `admin` password |
| `keabound backup` | backs up to `/var/backups/keabound` (the last 5 are kept) |
| `keabound restore FILE` | restores a backup |
| `keabound update` | backs up, then updates the system, Keabound-GUI and Keabound |

`keabound update FOLDER` takes the files from a folder instead of GitHub.

## Updating

The interface announces new versions of Keabound-GUI. To install it: `keabound update`.

`keabound update` changes neither your Unbound configuration, nor Kea's. In `gui.env`, it only adds settings that have appeared since. Installation and updates always take the latest published version of Keabound-GUI. If the new interface does not start, the previous one is put back.

### From 2026.12.8 or earlier

The SSH accounts used by the interface are renamed: `unboundgui` becomes `keaboundgui`, and `unboundgui-dhcp` becomes `keaboundgui-dhcp`. `keabound update` takes care of it, without interrupting DNS or DHCP: the new accounts are added, the interface switches to them, then the old ones are removed, usually within 10 minutes.

If SSH restricts the allowed accounts on this server, add both new names to `AllowUsers` **before** updating. Otherwise the interface keeps using the old accounts; in that case, add the new names, reload SSH, then run `keabound status`.

Backups made by the agents before the change stay in `/var/backups/unbound-gui` and `/var/backups/unbound-gui-dhcp`.

### Docker equivalents

Only update Keabound-GUI this way: here it runs without Docker, and its own `install.sh` does not apply. Where its documentation mentions `.env` and `docker compose`, use:

| In the Keabound-GUI documentation | Here |
|---|---|
| `.env` | `/etc/keabound/gui.env` |
| `docker compose up -d` | `systemctl restart keabound-gui` |
| `docker compose logs` | `journalctl -u keabound-gui` |
| `donnees` volume | `/var/lib/keabound` |

## Good to know

- **A single container is a single point of failure** for DNS and DHCP. For DNS, add a second Unbound server in Settings > Servers and announce both addresses in Kea.
- **Firewall**: Unbound queries Internet servers directly. The container must be allowed out to port 53, UDP and TCP, on any address.
- **Private addresses**: a private address returned by an Internet DNS server is removed from the answer (protection against DNS rebinding). If one of your public domains points to an internal address, declare it as a local name, or add `private-domain: "example.com"` to the `server:` section of `/etc/unbound/unbound.conf`.
- **Requested sites**: this page needs `log-replies: yes` in `/etc/unbound/unbound.conf`. It is off by default, because this log shows everyone's browsing.
- **Changing the server's address** is not supported: it has to be reinstalled.
- **Memory**: 2 GB is enough for common blocklists. Beyond a million domains, plan for 3 to 4 GB.

## Security

- Do not expose the interface or port 53 to the Internet. Only your local network is allowed to query Unbound.
- The interface first opens over HTTP. Install a certificate in it, as described in [HTTPS](#https), or put it behind your HTTPS proxy and set `HTTPS=oui` in `gui.env`.
- Keabound-GUI runs under an unprivileged account and only reaches Unbound and Kea with an SSH key restricted to its own agents.
- Backups contain this key: do not share them.

## Uninstalling

Put another DNS and DHCP server in service first.

On the Proxmox host: `pct stop ID && pct destroy ID`.

On Debian or Ubuntu, as root (**this also deletes the configuration, data and backups**):

```bash
bash /opt/keabound/gui/server/setup.sh --uninstall
bash /opt/keabound/gui/server/setup-dhcp.sh --uninstall
systemctl disable --now keabound-gui
apt purge unbound kea-dhcp4-server kea-dhcp6-server kea-common
rm -rf /opt/keabound /usr/local/bin/lego /etc/keabound /var/lib/keabound /var/backups/keabound /var/backups/keabound-gui /var/backups/keabound-gui-dhcp /var/backups/unbound-gui /var/backups/unbound-gui-dhcp /etc/unbound /etc/kea /var/lib/kea /etc/systemd/system/keabound-gui.service /usr/local/sbin/keabound
userdel keabound
systemctl daemon-reload
```

On Alpine, as root (**same effect**):

```sh
bash /opt/keabound/gui/server/setup.sh --uninstall
bash /opt/keabound/gui/server/setup-dhcp.sh --uninstall
for s in keabound-gui unbound kea-dhcp4 kea-dhcp6; do rc-service --ifstarted $s stop; rc-update del $s default || true; done
apk del unbound kea-dhcp4 kea-dhcp6
rm -rf /opt/keabound /usr/local/bin/lego /etc/keabound /var/lib/keabound /var/backups/keabound /var/backups/keabound-gui /var/backups/keabound-gui-dhcp /var/backups/unbound-gui /var/backups/unbound-gui-dhcp /etc/unbound /etc/kea /var/lib/kea /var/log/unbound /var/log/keabound-gui.log /etc/init.d/keabound-gui /etc/logrotate.d/unbound /etc/logrotate.d/keabound-gui /etc/periodic/daily/keabound-apk /usr/local/sbin/keabound
userdel keabound
```

## License

[MIT + Commons Clause](LICENSE), © 2026 Jérôme Roseau.

- **Allowed**: using Keabound at home or in your company, modifying it and sharing it for free, keeping the license text.
- **Not allowed**: selling it, or selling a service whose value relies mainly on it, including hosting or support.

This summary does not replace the [license text](LICENSE). Unbound, Kea, Keabound-GUI and lego each keep their own license.
