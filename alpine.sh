#!/bin/sh
# Keabound sur un Alpine Linux dedie. A lancer en root sur cette machine.
# Alpine n'a pas bash : ce fichier l'installe, puis pose les memes questions que debian.sh.
set -eu
ARCHIVE=https://codeload.github.com/akoonet-projects/keabound-installer/tar.gz/refs/heads/main
[ "$(id -u)" = 0 ] || { echo "ERREUR : à lancer en root / ERROR: run this as root" >&2; exit 1; }
[ -f /etc/alpine-release ] || { echo "ERREUR : ce n'est pas Alpine Linux / ERROR: this is not Alpine Linux" >&2; exit 1; }
apk add -q bash coreutils grep iproute2 procps-ng
ici=$(dirname "$0")
if [ -f "$ici/debian.sh" ] && [ -f "$ici/install.sh" ]; then exec bash "$ici/debian.sh"; fi
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
wget -qO "$tmp/k.tar.gz" "$ARCHIVE" || { echo "ERREUR : téléchargement impossible (dépôt privé ? copiez tout le dossier) / ERROR: download failed (private repository? copy the whole folder)" >&2; exit 1; }
mkdir "$tmp/k"; tar -xzf "$tmp/k.tar.gz" -C "$tmp/k" --strip-components=1
bash "$tmp/k/debian.sh"
