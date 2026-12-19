#!/bin/bash
# Installs the files that make Larkspur a proper desktop session. Run in the VM.
set -euo pipefail
cd "$(dirname "$0")"
put() { cmp -s "$1" "$2" || { sudo install -Dm644 "$1" "$2"; changed=1; }; }
changed=
put larkspur-session.target /usr/local/lib/systemd/user/larkspur-session.target
put document-portal.conf /usr/local/lib/systemd/user/xdg-document-portal.service.d/larkspur.conf
put larkspur-portals.conf /usr/local/share/xdg-desktop-portal/larkspur-portals.conf
put 90_larkspur.gschema.override /usr/share/glib-2.0/schemas/90_larkspur.gschema.override
[ ! -d /etc/firefox-esr ] || put firefox.js /etc/firefox-esr/larkspur.js
# Our apps, which run from where they are built. Others find them by these names.
files=apps/Files/.build/release share=/usr/local/share; filled=$(mktemp -d)
fill() { sed "s|@bin@|$(cd ../..; pwd)/$2|" "$1" >"$filled/done"; put "$filled/done" "$3"; }
fill files/org.larkspur.Files.desktop $files $share/applications/org.larkspur.Files.desktop
fill files/org.larkspur.Files.service $files $share/dbus-1/services/org.larkspur.Files.service
fill files/org.larkspur.Files.FileManager1.service $files $share/dbus-1/services/org.larkspur.Files.FileManager1.service
fill files/larkspur-files.service $files /usr/local/lib/systemd/user/larkspur-files.service
put files/larkspur-files.portal $share/xdg-desktop-portal/portals/larkspur-files.portal
put files/larkspur.portal $share/xdg-desktop-portal/portals/larkspur.portal
portal=org.freedesktop.impl.portal.desktop.larkspur.files.service; fill files/$portal $files $share/dbus-1/services/$portal
settings=apps/Settings/.build/release
fill files/org.larkspur.Settings.desktop $settings $share/applications/org.larkspur.Settings.desktop
fill files/org.larkspur.Settings.service $settings $share/dbus-1/services/org.larkspur.Settings.service
fill files/larkspur-settings.service $settings /usr/local/lib/systemd/user/larkspur-settings.service
terminal=apps/Terminal/.build/release
fill files/org.larkspur.Terminal.desktop $terminal $share/applications/org.larkspur.Terminal.desktop
fill files/org.larkspur.Terminal.service $terminal $share/dbus-1/services/org.larkspur.Terminal.service
fill files/larkspur-terminal.service $terminal /usr/local/lib/systemd/user/larkspur-terminal.service
fill files/org.larkspur.TextEditor.desktop apps/TextEditor/.build/release $share/applications/org.larkspur.TextEditor.desktop
fill files/org.larkspur.Preview.desktop apps/Preview/.build/release $share/applications/org.larkspur.Preview.desktop
fill files/org.larkspur.Screenshot.desktop apps/Screenshot/.build/release $share/applications/org.larkspur.Screenshot.desktop
fill files/org.larkspur.ActivityMonitor.desktop apps/ActivityMonitor/.build/release $share/applications/org.larkspur.ActivityMonitor.desktop
fill files/org.larkspur.Calculator.desktop apps/Calculator/.build/release $share/applications/org.larkspur.Calculator.desktop
fill files/org.larkspur.Dictionary.desktop apps/Dictionary/.build/release $share/applications/org.larkspur.Dictionary.desktop
fill files/org.larkspur.Fonts.desktop apps/Fonts/.build/release $share/applications/org.larkspur.Fonts.desktop
fill files/org.larkspur.SystemInformation.desktop apps/SystemInformation/.build/release $share/applications/org.larkspur.SystemInformation.desktop
fill files/org.larkspur.DiskUtility.desktop apps/DiskUtility/.build/release $share/applications/org.larkspur.DiskUtility.desktop
fill files/org.larkspur.Logs.desktop apps/Logs/.build/release $share/applications/org.larkspur.Logs.desktop
fill files/org.larkspur.PrintCenter.desktop apps/PrintCenter/.build/release $share/applications/org.larkspur.PrintCenter.desktop
fill files/org.larkspur.Weather.desktop apps/Weather/.build/release $share/applications/org.larkspur.Weather.desktop
fill files/org.larkspur.Player.desktop apps/Player/.build/release $share/applications/org.larkspur.Player.desktop
# Only where the engine for it was built, see image/webkit/build.sh.
[ ! -e ../../apps/Browser/.build/release/Browser ] || fill files/org.larkspur.Browser.desktop apps/Browser/.build/release $share/applications/org.larkspur.Browser.desktop
fill files/org.larkspur.Photos.desktop apps/Photos/.build/release $share/applications/org.larkspur.Photos.desktop
fill files/org.larkspur.Snapshots.desktop apps/Snapshots/.build/release $share/applications/org.larkspur.Snapshots.desktop
fill files/org.larkspur.Software.desktop apps/Software/.build/release $share/applications/org.larkspur.Software.desktop
put ../../apps/Software/flathub.flatpakrepo /usr/share/larkspur/flathub.flatpakrepo
fill files/org.larkspur.Books.desktop apps/Books/.build/release $share/applications/org.larkspur.Books.desktop
fill files/org.larkspur.Music.desktop apps/Music/.build/release $share/applications/org.larkspur.Music.desktop
# Those that also open something for others, started by the bus if they do not run.
for app in Calendar Reminders Contacts Mail Notes; do
  bin=apps/$app/.build/release; fill files/org.larkspur.$app.desktop $bin $share/applications/org.larkspur.$app.desktop
  sed "s|@app@|$app|g" files/app.bus.service >"$filled/bus"; fill "$filled/bus" $bin $share/dbus-1/services/org.larkspur.$app.service
  sed "s|@app@|$app|g" files/app.user.service >"$filled/user"; fill "$filled/user" $bin /usr/local/lib/systemd/user/larkspur-app-$app.service
done
fill files/org.larkspur.Accounts.service data/.build/release $share/dbus-1/services/org.larkspur.Accounts.service
fill files/larkspur-books.service data/.build/release /usr/local/lib/systemd/user/larkspur-books.service
clock=apps/Clock/.build/release
fill files/org.larkspur.Clock.desktop $clock $share/applications/org.larkspur.Clock.desktop
fill files/org.larkspur.Clock.service $clock $share/dbus-1/services/org.larkspur.Clock.service
fill files/larkspur-clock.service $clock /usr/local/lib/systemd/user/larkspur-clock.service
# For apps that are one folder. Who may administer the computer may put them there.
for folder in /Applications /Applications/Utilities; do [ -d $folder ] || sudo install -d -m2775 -g sudo $folder; done
# What other programs start when they need a terminal.
[ ! -x ../../$terminal/Terminal ] || sudo update-alternatives --quiet --install /usr/bin/x-terminal-emulator x-terminal-emulator "$(cd ../..; pwd)/$terminal/Terminal" 90
fill files/org.larkspur.Search.service services/search/target/release $share/dbus-1/services/org.larkspur.Search.service
fill files/larkspur-search.service services/search/target/release /usr/local/lib/systemd/user/larkspur-search.service
put 60-larkspur.conf /etc/sysctl.d/60-larkspur.conf; [ "$(cat /proc/sys/fs/inotify/max_user_watches)" = 1048576 ] || sudo sysctl -qp /etc/sysctl.d/60-larkspur.conf
put larkspur-mimeapps.list $share/applications/larkspur-mimeapps.list
[ -z "$changed" ] || sudo update-desktop-database -q $share/applications
rm -rf "$filled"
# Our icons and pointers, drawn anew each time; files that are the same stay untouched.
theme=$(mktemp -d); trap 'rm -rf "$theme"' EXIT
python3 ../../artwork/icons.py "$theme"; ../../server/target/debug/larkspur-server --write-pointers "$theme"; chmod -R a+rX "$theme"
sudo rsync -rlc --mkpath --delete "$theme/" /usr/local/share/icons/Larkspur/
# The sounds and the wallpapers only if their programs have changed, as they take a while.
sounds=/usr/local/share/sounds/Larkspur
if ! cmp -s ../../artwork/sounds.py $sounds/.source; then
  python3 ../../artwork/sounds.py "$theme/sounds"; cp ../../artwork/sounds.py "$theme/sounds/.source"
  sudo rsync -rlc --mkpath --delete "$theme/sounds/" $sounds/
fi
pictures=/usr/local/share/backgrounds/larkspur
if ! cmp -s ../../artwork/wallpapers.py $pictures/.source; then
  python3 ../../artwork/wallpapers.py "$theme/wallpapers"; cp ../../artwork/wallpapers.py "$theme/wallpapers/.source"
  sudo rsync -rc --mkpath "$theme/wallpapers/" $pictures/
fi
# The scenes take a moment. Wallpapers stand still: films of older versions go.
scenes=$pictures/.scenes
if ! cat ../../artwork/{scenes,wallpapers}.py | cmp -s - $scenes; then
  rm -rf "$theme/scenes"; python3 ../../artwork/scenes.py "$theme/scenes"; cat ../../artwork/{scenes,wallpapers}.py > "$theme/scenes/.scenes"
  sudo rsync -rc --mkpath "$theme/scenes/" $pictures/
fi
sudo rm -f $pictures/*.mp4
schemas=/usr/share/glib-2.0/schemas
[ -z "$changed" ] && [ $schemas/gschemas.compiled -nt $schemas/90_larkspur.gschema.override ] || { sudo glib-compile-schemas --strict $schemas; systemctl --user daemon-reload; }
