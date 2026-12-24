# Keabound

[Français](README.md) · **English**

A ready-to-use DNS and DHCP server for Proxmox VE. One command creates a Debian 13 LXC container with:

- **[Unbound](https://nlnetlabs.nl/projects/unbound/)**: recursive DNS resolver, with DNSSEC;
- **[Kea](https://www.isc.org/kea/)**: DHCP server, for IPv4 and, if you want it, IPv6;
- **[unbound-gui](https://github.com/akoonet-projects/unbound-gui)**: the web interface that manages both, already connected (its interface is in French).

## Disclaimer

- **Use at your own risk.** Keabound is provided as is, without any warranty. The author accepts no liability for bugs, service outages, data loss or any other damage related to its use.
- **Independent project.** The author is not affiliated with NLnet Labs (Unbound), ISC (Kea) or Proxmox. These names are only used to identify the software involved.

## Installation

You need Proxmox VE on an amd64 processor, with a Debian 13 template available, a free static IPv4 address and Internet access.

On the Proxmox host, as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/akoonet-projects/keabound/main/proxmox.sh)"
```

As long as this repository is private, that command does not work: copy the whole folder to the host, then run `bash proxmox.sh` in it.

The script asks its questions, then shows the address of the interface and the password of the `admin` account. **Write it down: it is shown only once.**

| Question | Suggested value |
|---|---|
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

`OUI=1` accepts the suggested values, `PASSERELLE` is the gateway and `DOMAINE` the domain. Other variables: `CTID`, `NOM` (name), `PONT` (bridge), `VLAN`, `STOCKAGE` (storage), `PLAGE` (DHCP range), `IP6`, `PASSERELLE6`, `PLAGE6`, `LANGUE` (language).

The container is unprivileged, with 2 cores, 2 GB of memory and 8 GB of disk.

## Starting DHCP

**Kea is ready but stopped**, because two DHCP servers on the same network interfere with each other. Stop the old one, then in the container:

```bash
keabound dhcp on
```

The command first looks for another IPv4 DHCP server and refuses to start if one answers. It then connects Kea to the DHCP tab of unbound-gui.

Reservations are managed in the interface. Ranges and options are edited in `/etc/kea/kea-dhcp4.conf`.

For IPv6, your router must tell devices to use DHCPv6 (the "Managed" flag in its advertisements).

## Commands

In the container (`pct enter ID`):

| Command | Purpose |
|---|---|
| `keabound status` | state of the services |
| `keabound test` | checks DNS resolution and DNSSEC |
| `keabound dhcp on` / `off` | starts or stops Kea |
| `keabound password` | changes the `admin` password |
| `keabound backup` | backs up to `/var/backups/keabound` (the last 5 are kept) |
| `keabound restore FILE` | restores a backup |
| `keabound update` | backs up, then updates Debian, unbound-gui and Keabound |

`keabound update FOLDER` takes the files from a folder instead of GitHub.

## Updating

`keabound update` changes neither your Unbound configuration, nor Kea's, nor `gui.env`. Each version of Keabound installs one specific version of unbound-gui, the one it was tested with. If the new interface does not start, the previous one is put back.

Only update unbound-gui this way: here it runs without Docker, and its own `install.sh` does not apply. Where its documentation mentions `.env` and `docker compose`, use:

| In the unbound-gui documentation | Here |
|---|---|
| `.env` | `/etc/keabound/gui.env` |
| `docker compose up -d` | `systemctl restart keabound-gui` |
| `docker compose logs` | `journalctl -u keabound-gui` |
| `donnees` volume | `/var/lib/keabound` |

## Good to know

- **A single container is a single point of failure** for DNS and DHCP. For DNS, add a second Unbound server in the Servers tab of the interface and announce both addresses in Kea.
- **Firewall**: Unbound queries Internet servers directly. The container must be allowed out to port 53, UDP and TCP, on any address.
- **Private addresses**: a private address returned by an Internet DNS server is removed from the answer (protection against DNS rebinding). If one of your public domains points to an internal address, declare it as a local name, or add `private-domain: "example.com"` to the `server:` section of `/etc/unbound/unbound.conf`.
- **Requested sites**: this page needs `log-replies: yes` in `/etc/unbound/unbound.conf`. It is off by default, because this log shows everyone's browsing.
- **Changing the container's address** is not supported: install a new one.
- **Memory**: 2 GB is enough for common blocklists. Beyond a million domains, plan for 3 to 4 GB.

## Security

- Do not expose the interface or port 53 to the Internet. Only your local network is allowed to query Unbound.
- The interface uses HTTP. For HTTPS, put it behind a proxy, then set `HTTPS=oui` in `gui.env`.
- unbound-gui runs under an unprivileged account and only reaches Unbound and Kea with an SSH key restricted to its own agents.
- Backups contain this key: do not share them.

## Uninstalling

On the Proxmox host: `pct stop ID && pct destroy ID`. Put another DNS and DHCP server in service first.
