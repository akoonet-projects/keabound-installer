# Keabound

**Français** · [English](README.en.md)

Un serveur DNS et DHCP prêt à l'emploi pour Proxmox VE. Une commande crée un conteneur LXC Debian 13 avec :

- **[Unbound](https://nlnetlabs.nl/projects/unbound/)** : résolveur DNS récursif, avec DNSSEC ;
- **[Kea](https://www.isc.org/kea/)** : serveur DHCP, en IPv4 et, si vous le souhaitez, en IPv6 ;
- **[unbound-gui](https://github.com/akoonet-projects/unbound-gui)** : l'interface web qui gère les deux, déjà reliée.

## Avertissement

- **Utilisation à vos risques et périls.** Keabound est fourni tel quel, sans aucune garantie. L'auteur dégage toute responsabilité en cas de bug, de coupure de service, de perte de données ou de tout autre dommage lié à son utilisation.
- **Projet indépendant.** L'auteur n'est affilié ni à NLnet Labs (Unbound), ni à l'ISC (Kea), ni à Proxmox. Ces noms sont cités uniquement pour indiquer les logiciels utilisés.

## Installation

Il faut Proxmox VE sur un processeur amd64, avec un modèle Debian 13 disponible, une adresse IPv4 fixe libre et un accès à Internet.

Sur l'hôte Proxmox, en root :

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/akoonet-projects/keabound/main/proxmox.sh)"
```

Tant que ce dépôt est privé, cette commande ne fonctionne pas : copiez tout le dossier sur l'hôte, puis lancez `bash proxmox.sh` dans ce dossier.

Le script pose ses questions, puis affiche l'adresse de l'interface et le mot de passe du compte `admin`. **Notez-le : il n'est affiché qu'une fois.**

| Question | Valeur proposée |
|---|---|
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

Autres variables : `CTID`, `NOM`, `PONT`, `VLAN`, `STOCKAGE`, `PLAGE`, `IP6`, `PASSERELLE6`, `PLAGE6`, `LANGUE`.

Le conteneur est non privilégié, avec 2 cœurs, 2 Go de mémoire et 8 Go de disque.

## Démarrer le DHCP

**Kea est prêt mais arrêté**, car deux serveurs DHCP sur le même réseau se gênent. Arrêtez l'ancien, puis dans le conteneur :

```bash
keabound dhcp on
```

La commande cherche d'abord un autre serveur DHCP en IPv4 et refuse de démarrer s'il en répond un. Elle relie ensuite Kea à l'onglet DHCP d'unbound-gui.

Les réservations se gèrent dans l'interface. Les plages et les options se modifient dans `/etc/kea/kea-dhcp4.conf`.

En IPv6, c'est votre routeur qui doit indiquer aux appareils d'utiliser DHCPv6 (option « Managed » de ses annonces).

## Commandes

Dans le conteneur (`pct enter NUMÉRO`) :

| Commande | Rôle |
|---|---|
| `keabound status` | état des services |
| `keabound test` | vérifie la résolution DNS et DNSSEC |
| `keabound dhcp on` / `off` | démarre ou arrête Kea |
| `keabound password` | change le mot de passe du compte `admin` |
| `keabound backup` | sauvegarde dans `/var/backups/keabound` (les 5 dernières sont gardées) |
| `keabound restore FICHIER` | remet une sauvegarde en place |
| `keabound update` | sauvegarde, puis met à jour Debian, unbound-gui et Keabound |

`keabound update DOSSIER` prend les fichiers dans un dossier au lieu de GitHub.

## Mise à jour

`keabound update` ne modifie ni votre configuration d'Unbound, ni celle de Kea, ni `gui.env`. Chaque version de Keabound installe une version précise d'unbound-gui, celle avec laquelle elle a été testée. Si la nouvelle interface ne démarre pas, la précédente est remise.

Mettez unbound-gui à jour uniquement de cette façon : ici, il fonctionne sans Docker et son propre `install.sh` ne convient pas. Là où sa documentation parle de `.env` et de `docker compose`, utilisez :

| Dans la documentation d'unbound-gui | Ici |
|---|---|
| `.env` | `/etc/keabound/gui.env` |
| `docker compose up -d` | `systemctl restart keabound-gui` |
| `docker compose logs` | `journalctl -u keabound-gui` |
| volume `donnees` | `/var/lib/keabound` |

## À savoir

- **Un seul conteneur est un point de panne unique** pour le DNS et le DHCP. Pour le DNS, ajoutez un second serveur Unbound dans l'onglet Serveurs de l'interface et annoncez les deux adresses dans Kea.
- **Pare-feu** : Unbound interroge directement les serveurs d'Internet. Le conteneur doit pouvoir sortir vers le port 53, en UDP et en TCP, vers toute adresse.
- **Adresses privées** : une adresse privée renvoyée par un DNS d'Internet est retirée de la réponse (protection contre le « DNS rebinding »). Si un de vos domaines publics pointe vers une adresse interne, déclarez-le dans Noms locaux, ou ajoutez `private-domain: "exemple.fr"` à la section `server:` de `/etc/unbound/unbound.conf`.
- **Sites demandés** : cette page demande `log-replies: yes` dans `/etc/unbound/unbound.conf`. C'est désactivé par défaut, car ce journal montre la navigation de chacun.
- **Changer l'adresse du conteneur** n'est pas prévu : réinstallez-en un.
- **Mémoire** : 2 Go suffisent pour les listes de blocage courantes. Pour plus d'un million de domaines, prévoyez 3 à 4 Go.

## Sécurité

- N'exposez ni l'interface ni le port 53 sur Internet. Seul votre réseau local est autorisé à interroger Unbound.
- L'interface est en HTTP. Pour du HTTPS, placez-la derrière un proxy, puis mettez `HTTPS=oui` dans `gui.env`.
- unbound-gui tourne sous un compte sans droits et ne joint Unbound et Kea que par une clé SSH limitée à ses propres agents.
- Les sauvegardes contiennent cette clé : ne les partagez pas.

## Désinstallation

Sur l'hôte Proxmox : `pct stop NUMÉRO && pct destroy NUMÉRO`. Remettez d'abord en service un autre DNS et un autre DHCP.
