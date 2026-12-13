#!/bin/bash
# Installs the files that make Larkspur a proper desktop session. Run in the VM.
set -euo pipefail
cd "$(dirname "$0")"
put() { cmp -s "$1" "$2" || { sudo install -Dm644 "$1" "$2"; changed=1; }; }
changed=
put larkspur-session.target /usr/local/lib/systemd/user/larkspur-session.target
put larkspur-portals.conf /usr/local/share/xdg-desktop-portal/larkspur-portals.conf
put 90_larkspur.gschema.override /usr/share/glib-2.0/schemas/90_larkspur.gschema.override
[ ! -d /etc/firefox-esr ] || put firefox.js /etc/firefox-esr/larkspur.js
[ -z "$changed" ] || { sudo glib-compile-schemas --strict /usr/share/glib-2.0/schemas; systemctl --user daemon-reload; }
