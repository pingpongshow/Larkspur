#!/bin/bash
# Runs INSIDE the dev VM: installs the Linux apps that the tests drive.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
sudo apt-get install -yq --no-install-recommends firefox-esr chromium gnome-text-editor nautilus libreoffice-writer libreoffice-gtk3 npm adwaita-icon-theme \
  python3-pyqt6 libdbusmenu-gtk3-4 gir1.2-gtk-4.0 gir1.2-gtk-3.0 dbus-user-session xdg-desktop-portal-gtk fonts-noto-color-emoji libnss3 libasound2t64 >/dev/null
mkdir -p ~/electron && cd ~/electron
[ -f package.json ] || npm init -y >/dev/null
npm install electron@45.7.0 --no-fund --no-audit >/dev/null 2>&1
# Its own download step; it checks the published checksum.
node node_modules/electron/install.js
node_modules/electron/dist/electron --version
