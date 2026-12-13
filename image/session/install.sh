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
# Our icons and pointers, drawn anew each time; files that are the same stay untouched.
theme=$(mktemp -d); trap 'rm -rf "$theme"' EXIT
python3 ../../artwork/icons.py "$theme"; ../../server/target/debug/larkspur-server --write-pointers "$theme"; chmod -R a+rX "$theme"
sudo rsync -rlc --mkpath --delete "$theme/" /usr/local/share/icons/Larkspur/
# The wallpapers take a minute, so only if their program has changed.
pictures=/usr/local/share/backgrounds/larkspur
if ! cmp -s ../../artwork/wallpapers.py $pictures/.source; then
  python3 ../../artwork/wallpapers.py "$theme/wallpapers"; cp ../../artwork/wallpapers.py "$theme/wallpapers/.source"
  sudo rsync -rc --mkpath --delete "$theme/wallpapers/" $pictures/
fi
schemas=/usr/share/glib-2.0/schemas
[ -z "$changed" ] && [ $schemas/gschemas.compiled -nt $schemas/90_larkspur.gschema.override ] || { sudo glib-compile-schemas --strict $schemas; systemctl --user daemon-reload; }
