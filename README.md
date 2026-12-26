# Keabound

**Français** · [English](README.en.md)

Un serveur DNS et DHCP prêt à l'emploi, pour Proxmox VE, Debian 13, Ubuntu LTS ou Alpine Linux. Une commande crée un conteneur LXC, ou prépare votre machine, avec :

- **[Unbound](https://nlnetlabs.nl/projects/unbound/)** : résolveur DNS récursif, avec DNSSEC ;
- **[Kea](https://www.isc.org/kea/)** : serveur DHCP, en IPv4 et, si vous le souhaitez, en IPv6 ;
- **[Keabound-GUI](https://github.com/akoonet-projects/keabound-gui)** : l'interface web qui gère les deux, déjà reliée.

Ce dépôt, `keabound-installer`, installe tout, interface comprise. Si vous avez déjà vos serveurs Unbound ou Kea, prenez seulement [Keabound-GUI](https://github.com/akoonet-projects/keabound-gui).

## Avertissement

- **Utilisation à vos risques et périls.** Keabound est fourni tel quel, sans aucune garantie. L'auteur dégage toute responsabilité en cas de bug, de coupure de service, de perte de données ou de tout autre dommage lié à son utilisation.
- **Projet indépendant.** L'auteur n'est affilié ni à NLnet Labs (Unbound), ni à l'ISC (Kea), ni à Proxmox. Ces noms sont cités uniquement pour indiquer les logiciels utilisés.

## Installation sur Proxmox

Il faut Proxmox VE sur un processeur amd64, avec un modèle Debian 13, Ubuntu (24.04 ou 26.04) ou Alpine (3.23 ou plus récent) disponible, une adresse IPv4 fixe libre et un accès à Internet.

Sur l'hôte Proxmox, en root :

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/akoonet-projects/keabound-installer/main/proxmox.sh)"
```

Tant que ce dépôt est privé, cette commande ne fonctionne pas : copiez tout le dossier sur l'hôte, puis lancez `bash proxmox.sh` dans ce dossier.

Le script pose ses questions, puis affiche l'adresse de l'interface et le mot de passe du compte `admin`. **Notez-le : il n'est affiché qu'une fois.**

| Question | Valeur proposée |
|---|---|
| Système | `debian` (ou `ubuntu`, ou `alpine`, plus léger) |
| Numéro et nom du conteneur | le prochain libre, `keabound` |
| Pont réseau et VLAN | celui de l'hôte, sans VLAN |
| Adresse IPv4 et passerelle | aucune adresse, passerelle de l'hôte |
| Domaine local | `home.arpa` |
| Plage DHCP | de .100 à .199 sur un réseau en /24 |
| Adresse IPv6, passerelle et plage DHCPv6 | aucune |
| Stockage | `local-lvm` s'il existe |

Pour ne répondre à aucune question :

```bash
OUI=1 IP=192.168.1.53/24 PASSERELLE=192.168.1.1 DOMAINE=maison.lan bash proxmox.sh
```

Autres variables : `SYSTEME`, `CTID`, `NOM`, `PONT`, `VLAN`, `STOCKAGE`, `PLAGE`, `IP6`, `PASSERELLE6`, `PLAGE6`, `LANGUE`.

Le conteneur est non privilégié, avec 2 cœurs, 2 Go de mémoire et 8 Go de disque.

## Installation sur un Debian ou un Ubuntu

Pour une machine physique ou virtuelle. Il faut un Debian 13, un Ubuntu 24.04 ou un Ubuntu 26.04 **dédié**, sans Unbound ni Kea, en amd64 ou arm64, dont l'adresse IPv4 fixe est déjà réglée. En root :

```bash
apt install -y curl
bash -c "$(curl -fsSL https://raw.githubusercontent.com/akoonet-projects/keabound-installer/main/debian.sh)"
```

Tant que ce dépôt est privé, copiez tout le dossier sur la machine, puis lancez `bash debian.sh` dans ce dossier.

Le script propose l'adresse et la passerelle de la machine, et demande le domaine local et la plage DHCP. Il s'arrête sans rien modifier si l'adresse vient d'un serveur DHCP, si le port 53 ou 8053 est déjà utilisé, ou si SSH limite les comptes autorisés sans accepter `keaboundgui` et `keaboundgui-dhcp`.

Sans questions : `OUI=1 DOMAINE=maison.lan bash debian.sh`. Autres variables : `IP`, `PASSERELLE`, `PLAGE`, `IP6`, `PLAGE6`, `LANGUE`.

- Prévoyez 2 cœurs, 2 Go de mémoire et 8 Go de disque.
- Le script ne change pas votre pare-feu. S'il y en a un, ouvrez au réseau local les ports 53 (UDP et TCP), 67 (UDP), 8053 et 443 (TCP), plus 547 (UDP) pour DHCPv6. La machine doit aussi pouvoir se joindre elle-même en SSH.
- `keabound update` met à jour tous les paquets de la machine.

## Installation sur Alpine

Pour une machine physique ou virtuelle, avec un Alpine 3.23 ou plus récent **dédié** et une adresse IPv4 fixe déjà réglée. En root :

```sh
sh -c "$(wget -qO- https://raw.githubusercontent.com/akoonet-projects/keabound-installer/main/alpine.sh)"
```

Tant que ce dépôt est privé, copiez tout le dossier sur la machine, puis lancez `sh alpine.sh` dans ce dossier. Les questions, les variables, les ports à ouvrir et les commandes `keabound` sont les mêmes que sur Debian.

| | Debian, Ubuntu | Alpine |
|---|---|---|
| Services | `systemctl restart NOM` | `rc-service NOM restart` |
| Kea | `kea-dhcp4-server` | `kea-dhcp4` |
| Journal d'Unbound | `journalctl -u unbound` | `/var/log/unbound/unbound.log` |
| Journal de Kea | `journalctl -u kea-dhcp4-server` | `/var/log/messages` |
| Journal de Keabound-GUI | `journalctl -u keabound-gui` | `/var/log/keabound-gui.log` |

- Les versions d'Unbound et de Kea sont celles de votre Alpine, souvent plus récentes que celles de Debian.
- `keabound update` reste dans la même version d'Alpine. Avant de passer à la suivante, faites une sauvegarde ; relancez ensuite `keabound update`, car Python change de version.

## Démarrer le DHCP

**Kea est prêt mais arrêté**, car deux serveurs DHCP sur le même réseau se gênent. Arrêtez l'ancien, puis sur le serveur Keabound, en root :

```bash
keabound dhcp on
```

La commande cherche d'abord un autre serveur DHCP en IPv4 et refuse de démarrer s'il en répond un. Elle relie ensuite Kea à Keabound-GUI, page Réseau.

Les réservations, les réseaux et les plages se gèrent dans l'interface, page Réseau. Elles s'appliquent aussitôt. Les autres options se modifient dans `/etc/kea/kea-dhcp4.conf` (ou `kea-dhcp6.conf`), puis :

```bash
keabound dhcp reload
```

La commande vérifie le fichier avant de le charger. S'il contient une erreur, elle l'affiche et Kea continue avec la configuration précédente. Les appareils déjà connectés prennent les nouveaux réglages au renouvellement de leur bail.

En IPv6, c'est votre routeur qui doit indiquer aux appareils d'utiliser DHCPv6 (option « Managed » de ses annonces).

## HTTPS

Dans l'interface, Réglages > Interface, « Nom et certificat HTTPS » : donnez un nom à l'interface, puis importez votre certificat ou demandez-en un à Let's Encrypt ([mode d'emploi](https://github.com/akoonet-projects/keabound-gui#nom-et-certificat-https)).

Le port HTTPS est le 443, ou le 8443 si le 443 était déjà pris à l'installation. Ouvrez-le dans votre pare-feu. Pour le changer, modifiez à la fois `PORT_HTTPS` et `PORT_TLS` dans `/etc/keabound/gui.env`, puis redémarrez `keabound-gui`.

Si le certificat vous empêche d'entrer, `keabound https off` rouvre l'interface en HTTP.

## Commandes

En root, dans le conteneur (`pct enter NUMÉRO`) ou sur la machine :

| Commande | Rôle |
|---|---|
| `keabound status` | état des services |
| `keabound test` | vérifie la résolution DNS et DNSSEC |
| `keabound dhcp on` / `off` | démarre ou arrête Kea |
| `keabound dhcp reload` | vérifie puis recharge la configuration de Kea, sans coupure |
| `keabound dhcp restart` | vérifie la configuration, puis redémarre Kea |
| `keabound https off` | rouvre l'interface en HTTP, si son certificat pose problème |
| `keabound password` | change le mot de passe du compte `admin` |
| `keabound backup` | sauvegarde dans `/var/backups/keabound` (les 5 dernières sont gardées) |
| `keabound restore FICHIER` | remet une sauvegarde en place |
| `keabound update` | sauvegarde, puis met à jour le système, Keabound-GUI et Keabound |

`keabound update DOSSIER` prend les fichiers dans un dossier au lieu de GitHub.

## Mise à jour

L'interface annonce les nouvelles versions de Keabound-GUI. Pour l'installer : `keabound update`.

`keabound update` ne modifie ni votre configuration d'Unbound, ni celle de Kea. Dans `gui.env`, elle n'ajoute que les réglages apparus depuis. L'installation et la mise à jour prennent toujours la dernière version publiée de Keabound-GUI. Si la nouvelle interface ne démarre pas, la précédente est remise.

### Depuis la 2026.12.8 ou une version plus ancienne

Les comptes SSH utilisés par l'interface changent de nom : `unboundgui` devient `keaboundgui`, et `unboundgui-dhcp` devient `keaboundgui-dhcp`. `keabound update` s'en occupe, sans couper ni le DNS ni le DHCP : les nouveaux comptes sont ajoutés, l'interface passe dessus, puis les anciens sont retirés, en général dans les 10 minutes.

Si SSH limite les comptes autorisés sur ce serveur, ajoutez les deux nouveaux noms à `AllowUsers` **avant** la mise à jour. Sinon, l'interface continue avec les anciens comptes ; ajoutez alors les nouveaux noms, rechargez SSH, puis lancez `keabound status`.

Les sauvegardes faites par les agents avant le changement restent dans `/var/backups/unbound-gui` et `/var/backups/unbound-gui-dhcp`.

### Équivalences avec Docker

Mettez Keabound-GUI à jour uniquement de cette façon : ici, il fonctionne sans Docker et son propre `install.sh` ne convient pas. Là où sa documentation parle de `.env` et de `docker compose`, utilisez :

| Dans la documentation de Keabound-GUI | Ici |
|---|---|
| `.env` | `/etc/keabound/gui.env` |
| `docker compose up -d` | `systemctl restart keabound-gui` |
| `docker compose logs` | `journalctl -u keabound-gui` |
| volume `donnees` | `/var/lib/keabound` |

## À savoir

- **Un seul conteneur est un point de panne unique** pour le DNS et le DHCP. Pour le DNS, ajoutez un second serveur Unbound dans Réglages > Serveurs et annoncez les deux adresses dans Kea.
- **Pare-feu** : Unbound interroge directement les serveurs d'Internet. Le conteneur doit pouvoir sortir vers le port 53, en UDP et en TCP, vers toute adresse.
- **Adresses privées** : une adresse privée renvoyée par un DNS d'Internet est retirée de la réponse (protection contre le « DNS rebinding »). Si un de vos domaines publics pointe vers une adresse interne, déclarez-le dans Noms locaux, ou ajoutez `private-domain: "exemple.fr"` à la section `server:` de `/etc/unbound/unbound.conf`.
- **Sites demandés** : cette page demande `log-replies: yes` dans `/etc/unbound/unbound.conf`. C'est désactivé par défaut, car ce journal montre la navigation de chacun.
- **Changer l'adresse du serveur** n'est pas prévu : il faut le réinstaller.
- **Mémoire** : 2 Go suffisent pour les listes de blocage courantes. Pour plus d'un million de domaines, prévoyez 3 à 4 Go.

## Sécurité

- N'exposez ni l'interface ni le port 53 sur Internet. Seul votre réseau local est autorisé à interroger Unbound.
- L'interface s'ouvre d'abord en HTTP. Installez-y un certificat, comme indiqué dans [HTTPS](#https), ou placez-la derrière votre proxy HTTPS et mettez `HTTPS=oui` dans `gui.env`.
- Keabound-GUI tourne sous un compte sans droits et ne joint Unbound et Kea que par une clé SSH limitée à ses propres agents.
- Les sauvegardes contiennent cette clé : ne les partagez pas.

## Désinstallation

Remettez d'abord en service un autre DNS et un autre DHCP.

Sur l'hôte Proxmox : `pct stop NUMÉRO && pct destroy NUMÉRO`.

Sur un Debian ou un Ubuntu, en root (**efface aussi la configuration, les données et les sauvegardes**) :

```bash
bash /opt/keabound/gui/server/setup.sh --uninstall
bash /opt/keabound/gui/server/setup-dhcp.sh --uninstall
systemctl disable --now keabound-gui
apt purge unbound kea-dhcp4-server kea-dhcp6-server kea-common
rm -rf /opt/keabound /usr/local/bin/lego /etc/keabound /var/lib/keabound /var/backups/keabound /var/backups/keabound-gui /var/backups/keabound-gui-dhcp /var/backups/unbound-gui /var/backups/unbound-gui-dhcp /etc/unbound /etc/kea /var/lib/kea /etc/systemd/system/keabound-gui.service /usr/local/sbin/keabound
userdel keabound
systemctl daemon-reload
```

Sur Alpine, en root (**même effet**) :

```sh
bash /opt/keabound/gui/server/setup.sh --uninstall
bash /opt/keabound/gui/server/setup-dhcp.sh --uninstall
for s in keabound-gui unbound kea-dhcp4 kea-dhcp6; do rc-service --ifstarted $s stop; rc-update del $s default || true; done
apk del unbound kea-dhcp4 kea-dhcp6
rm -rf /opt/keabound /usr/local/bin/lego /etc/keabound /var/lib/keabound /var/backups/keabound /var/backups/keabound-gui /var/backups/keabound-gui-dhcp /var/backups/unbound-gui /var/backups/unbound-gui-dhcp /etc/unbound /etc/kea /var/lib/kea /var/log/unbound /var/log/keabound-gui.log /etc/init.d/keabound-gui /etc/logrotate.d/unbound /etc/logrotate.d/keabound-gui /etc/periodic/daily/keabound-apk /usr/local/sbin/keabound
userdel keabound
```

## Licence

[MIT + Commons Clause](LICENSE), © 2026 Jérôme Roseau.

- **Autorisé** : utiliser Keabound chez vous ou dans votre entreprise, le modifier et le partager gratuitement, en gardant le texte de la licence.
- **Interdit** : le vendre, ou vendre un service dont la valeur repose surtout sur lui, y compris l'hébergement ou l'assistance.

Ce résumé ne remplace pas le [texte de la licence](LICENSE). Unbound, Kea, Keabound-GUI et lego gardent chacun leur propre licence.
