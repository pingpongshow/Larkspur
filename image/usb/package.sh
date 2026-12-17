#!/bin/bash
# Runs INSIDE the dev VM: puts a build into a Debian package.
#   package.sh OUTPUT-DIRECTORY [x86-64|arm64]
set -euo pipefail
out=$1 arch=${2:-x86-64}; src=$(cd "$(dirname "$0")/../.." && pwd)
# Apps that show what the kit can do, for tests. NO_DEMOS=1 leaves them out of what people get.
demos="Hello Materials Gallery"; [ "${NO_DEMOS:-}" != 1 ] || demos=
# Where things are: x86-64 is built for a Debian of its own, arm64 for this one.
case $arch in
x86-64)
  base=~/x86-64 debian=amd64 machine=X86-64 strip=x86_64-linux-gnu-strip root=~/x86-64/root
  server=$base/build/server/x86_64-unknown-linux-gnu/release/larkspur-server
  search=$base/build/search/x86_64-unknown-linux-gnu/release/larkspur-search
  books=$base/build/data/out/Products/Release-linux-x86_64/larkspur-books
  app() { echo $base/build/$1/out/Products/Release-linux-x86_64/$1; }
  shell=$base/build/shell/out/Products/Release-linux-x86_64/larkspur-shell ;;
arm64)
  debian=arm64 machine=AArch64 strip=strip root=
  server=$src/server/target/release/larkspur-server
  search=$src/services/search/target/release/larkspur-search
  books=$src/data/.build/release/larkspur-books
  app() { echo $src/apps/$1/.build/release/$1; }
  shell=$src/shell/.build/release/larkspur-shell ;;
*) echo "unknown processor: $arch"; exit 2 ;;
esac
work=$(mktemp -d); trap 'rm -rf $work' EXIT; chmod 755 $work
pkg=$work/larkspur lib=$work/larkspur/usr/lib/larkspur
mkdir -p $lib/bin $lib/lib $pkg/DEBIAN $out

# A program older than its sources would not fit the others: the build was left out.
fresh() {
  local program=$1; shift
  local newer=$(find "$@" -type f \( -name '*.rs' -o -name '*.swift' -o -name '*.xml' -o -name Cargo.toml -o -name Package.swift \) -newer "$program" -print -quit)
  [ -z "$newer" ] || { echo "$program is older than $newer: build it again first."; exit 1; }
}
fresh $server $src/server/src $src/protocols
fresh $shell $src/shell/Sources $src/kit/Sources $src/protocols
for app in Files Settings Contacts PrintCenter ActivityMonitor Installer; do fresh $(app $app) $src/apps/$app/Sources $src/kit/Sources $src/system/Sources; done
install -m755 $server $shell $search $books $lib/bin/
install -m755 $root/opt/larkspur/bin/{xwayland-satellite,larkspur-pages,larkspur-picture,larkspur-wake,larkspur-firewall} $lib/bin/
for app in Files Terminal TextEditor Preview Screenshot ActivityMonitor Calculator Clock Calendar Reminders Notes Contacts Browser Player Music Photos Books Mail Snapshots Software Weather Dictionary Fonts SystemInformation DiskUtility Logs PrintCenter Settings Login Installer $demos; do install -m755 $(app $app) $lib/bin/; done
install -m755 $(dirname $(app Installer))/larkspur-{install,disk,update} $lib/bin/
install -m755 $(dirname $(app Snapshots))/larkspur-snapshots $lib/bin/
install -m755 $(dirname $(app Software))/larkspur-apps $lib/bin/
install -m644 $root/opt/larkspur/lib/{liblarkspur-graphics,libaccesskit}.so.0 $lib/lib/
# Only the Swift libraries that our programs lead to.
# By its full name: $root/opt/swift links to /opt, which is this VM's own arm64 copy.
swift=$root/opt/swift-6.4.3/usr/lib/swift/linux
needs() { readelf -d "$1" | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p'; }
add() { local n; for n in $(needs "$1"); do
  if [ -e $swift/$n ] && [ ! -e $lib/lib/$n ]; then install -m644 $swift/$n $lib/lib/; add $swift/$n; fi; done; }
for app in Files Terminal TextEditor Preview Screenshot ActivityMonitor Calculator Clock Calendar Reminders Notes Contacts Browser Player Music Photos Books Mail Snapshots Software Weather Dictionary Fonts SystemInformation DiskUtility Logs PrintCenter Settings Login Installer larkspur-install larkspur-disk larkspur-update larkspur-snapshots larkspur-apps Hello Materials Gallery larkspur-shell larkspur-books; do add $lib/bin/$app; done
for f in $lib/bin/*; do $strip $f; patchelf --set-rpath '$ORIGIN/../lib' $f; done
for f in $lib/lib/*; do patchelf --set-rpath '$ORIGIN' $f; done

install -m755 $src/image/session/larkspur-remote-setup $lib/bin/
login=$src/image/session/login
install -m755 $login/larkspur-{login-setup,greeter,session,automatic-login,login-window} $lib/bin/
install -Dm644 $login/larkspur.service $pkg/usr/lib/systemd/system/larkspur.service
install -Dm644 $login/plymouth-quit.conf $pkg/usr/lib/systemd/system/plymouth-quit.service.d/larkspur.conf
install -Dm644 -t $pkg/etc/pam.d $login/pam/*
for policy in login disk update snapshots; do install -Dm644 $login/org.larkspur.$policy.policy $pkg/usr/share/polkit-1/actions/org.larkspur.$policy.policy; done
# Two names for one program, as the system asks different questions for them.
ln $lib/bin/larkspur-disk $lib/bin/larkspur-disk-on
ln $lib/bin/larkspur-update $lib/bin/larkspur-update-look
ln $lib/bin/larkspur-snapshots $lib/bin/larkspur-snapshots-ask
ln $lib/bin/larkspur-snapshots $lib/bin/larkspur-snapshots-change
ln $lib/bin/larkspur-update $lib/bin/larkspur-update-change
install -Dm644 $src/image/session/larkspur-session.target $pkg/usr/lib/systemd/user/larkspur-session.target
install -Dm644 $src/image/session/document-portal.conf $pkg/usr/lib/systemd/user/xdg-document-portal.service.d/larkspur.conf
install -Dm644 $src/apps/Software/flathub.flatpakrepo $pkg/usr/share/larkspur/flathub.flatpakrepo
# The translations of all programs, the server's too, see docs/languages.md.
for catalog in $src/languages/*/*.json; do install -Dm644 $catalog $pkg/usr/share/larkspur/languages/${catalog#$src/languages/}; done
for f in service timer; do install -Dm644 $src/image/session/larkspur-apps.$f $pkg/usr/lib/systemd/user/larkspur-apps.$f; done
install -Dm644 $src/image/session/larkspur-portals.conf $pkg/usr/share/xdg-desktop-portal/larkspur-portals.conf
install -Dm644 $src/image/session/90_larkspur.gschema.override $pkg/usr/share/glib-2.0/schemas/90_larkspur.gschema.override
fill() { mkdir -p "$(dirname "$2")"; sed 's|@bin@|/usr/lib/larkspur/bin|' "$src/image/session/files/$1" >"$2"; chmod 644 "$2"; }
fill org.larkspur.Files.desktop $pkg/usr/share/applications/org.larkspur.Files.desktop
fill org.larkspur.TextEditor.desktop $pkg/usr/share/applications/org.larkspur.TextEditor.desktop
fill org.larkspur.Preview.desktop $pkg/usr/share/applications/org.larkspur.Preview.desktop
fill org.larkspur.Screenshot.desktop $pkg/usr/share/applications/org.larkspur.Screenshot.desktop
fill org.larkspur.ActivityMonitor.desktop $pkg/usr/share/applications/org.larkspur.ActivityMonitor.desktop
fill org.larkspur.Calculator.desktop $pkg/usr/share/applications/org.larkspur.Calculator.desktop
fill org.larkspur.Weather.desktop $pkg/usr/share/applications/org.larkspur.Weather.desktop
fill org.larkspur.Fonts.desktop $pkg/usr/share/applications/org.larkspur.Fonts.desktop
fill org.larkspur.DiskUtility.desktop $pkg/usr/share/applications/org.larkspur.DiskUtility.desktop
fill org.larkspur.Logs.desktop $pkg/usr/share/applications/org.larkspur.Logs.desktop
fill org.larkspur.PrintCenter.desktop $pkg/usr/share/applications/org.larkspur.PrintCenter.desktop
fill org.larkspur.SystemInformation.desktop $pkg/usr/share/applications/org.larkspur.SystemInformation.desktop
fill org.larkspur.Dictionary.desktop $pkg/usr/share/applications/org.larkspur.Dictionary.desktop
fill org.larkspur.Browser.desktop $pkg/usr/share/applications/org.larkspur.Browser.desktop
fill org.larkspur.Player.desktop $pkg/usr/share/applications/org.larkspur.Player.desktop
fill org.larkspur.Snapshots.desktop $pkg/usr/share/applications/org.larkspur.Snapshots.desktop
fill org.larkspur.Photos.desktop $pkg/usr/share/applications/org.larkspur.Photos.desktop
fill org.larkspur.Books.desktop $pkg/usr/share/applications/org.larkspur.Books.desktop
fill org.larkspur.Music.desktop $pkg/usr/share/applications/org.larkspur.Music.desktop
for app in Calendar Reminders Contacts Mail Notes; do
  fill org.larkspur.$app.desktop $pkg/usr/share/applications/org.larkspur.$app.desktop
  bus=$pkg/usr/share/dbus-1/services/org.larkspur.$app.service user=$pkg/usr/lib/systemd/user/larkspur-app-$app.service
  fill app.bus.service $bus; fill app.user.service $user; sed -i "s|@app@|$app|g" $bus $user
done
fill org.larkspur.Accounts.service $pkg/usr/share/dbus-1/services/org.larkspur.Accounts.service
fill larkspur-books.service $pkg/usr/lib/systemd/user/larkspur-books.service
fill org.larkspur.Clock.desktop $pkg/usr/share/applications/org.larkspur.Clock.desktop
fill org.larkspur.Clock.service $pkg/usr/share/dbus-1/services/org.larkspur.Clock.service
fill larkspur-clock.service $pkg/usr/lib/systemd/user/larkspur-clock.service
# Not among the apps: an installed system has no use for it. The live system puts it there.
fill org.larkspur.Installer.desktop $lib/live/org.larkspur.Installer.desktop
fill org.larkspur.Terminal.desktop $pkg/usr/share/applications/org.larkspur.Terminal.desktop
fill org.larkspur.Terminal.service $pkg/usr/share/dbus-1/services/org.larkspur.Terminal.service
fill larkspur-terminal.service $pkg/usr/lib/systemd/user/larkspur-terminal.service
fill org.larkspur.Settings.desktop $pkg/usr/share/applications/org.larkspur.Settings.desktop
fill org.larkspur.Settings.service $pkg/usr/share/dbus-1/services/org.larkspur.Settings.service
fill larkspur-settings.service $pkg/usr/lib/systemd/user/larkspur-settings.service
fill org.larkspur.Files.service $pkg/usr/share/dbus-1/services/org.larkspur.Files.service
fill org.larkspur.Files.FileManager1.service $pkg/usr/share/dbus-1/services/org.larkspur.Files.FileManager1.service
install -Dm644 $src/image/session/files/larkspur-files.portal $pkg/usr/share/xdg-desktop-portal/portals/larkspur-files.portal
install -Dm644 $src/image/session/files/larkspur.portal $pkg/usr/share/xdg-desktop-portal/portals/larkspur.portal
portal=org.freedesktop.impl.portal.desktop.larkspur.files.service; fill $portal $pkg/usr/share/dbus-1/services/$portal
fill larkspur-files.service $pkg/usr/lib/systemd/user/larkspur-files.service
fill org.larkspur.Search.service $pkg/usr/share/dbus-1/services/org.larkspur.Search.service
fill larkspur-search.service $pkg/usr/lib/systemd/user/larkspur-search.service
install -Dm644 $src/image/session/60-larkspur.conf $pkg/usr/lib/sysctl.d/60-larkspur.conf
install -Dm644 $src/image/session/larkspur-tmpfiles.conf $pkg/usr/lib/tmpfiles.d/larkspur.conf
# Alarms that wake the computer, see services/wake.
install -Dm644 $src/image/wake/larkspur-wake.service $pkg/usr/lib/systemd/system/larkspur-wake.service
install -Dm644 $src/image/wake/org.larkspur.Wake1.service $pkg/usr/share/dbus-1/system-services/org.larkspur.Wake1.service
install -Dm644 $src/image/wake/org.larkspur.Wake1.conf $pkg/usr/share/dbus-1/system.d/org.larkspur.Wake1.conf
install -Dm644 $src/image/wake/larkspur-wake.sysusers $pkg/usr/lib/sysusers.d/larkspur-wake.conf
# Opens Darwin apps (x86-64) where Darling is installed, see compat/darling and docs/phase5.md.
install -Dm755 $src/compat/darling/darling-open $lib/bin/darling-open
# The firewall, see services/firewall. It is there from the start of the computer.
install -Dm644 $src/image/firewall/larkspur-firewall.service $pkg/usr/lib/systemd/system/larkspur-firewall.service
install -Dm644 $src/image/firewall/org.larkspur.Firewall1.service $pkg/usr/share/dbus-1/system-services/org.larkspur.Firewall1.service
install -Dm644 $src/image/firewall/org.larkspur.Firewall1.conf $pkg/usr/share/dbus-1/system.d/org.larkspur.Firewall1.conf
install -Dm644 $src/image/firewall/larkspur-firewall.sysusers $pkg/usr/lib/sysusers.d/larkspur-firewall.conf
install -Dm644 $src/image/firewall/org.larkspur.firewall.policy $pkg/usr/share/polkit-1/actions/org.larkspur.firewall.policy
mkdir -p $pkg/usr/lib/systemd/system/sysinit.target.wants
ln -s ../larkspur-firewall.service $pkg/usr/lib/systemd/system/sysinit.target.wants/
mkdir -p $pkg/usr/lib/systemd/user/larkspur-session.target.wants
for service in files search clock books; do ln -s ../larkspur-$service.service $pkg/usr/lib/systemd/user/larkspur-session.target.wants/; done
ln -s ../larkspur-apps.timer $pkg/usr/lib/systemd/user/larkspur-session.target.wants/
install -Dm644 $src/image/session/larkspur-mimeapps.list $pkg/usr/share/applications/larkspur-mimeapps.list
python3 $src/artwork/icons.py $pkg/usr/share/icons/Larkspur
# The same for every processor, so the copy for this VM can draw them.
$(ls $src/server/target/{release,debug}/larkspur-server 2>/dev/null | head -1) --write-pointers $pkg/usr/share/icons/Larkspur
python3 $src/artwork/wallpapers.py $pkg/usr/share/backgrounds/larkspur
# Those that move take some minutes, so they are kept until their programs change.
scenes=/var/tmp/larkspur-scenes-$(cat $src/artwork/{scenes,wallpapers}.py | sha256sum | cut -c1-16)
[ -d $scenes ] || { rm -rf $scenes.new; python3 $src/artwork/scenes.py $scenes.new; mv $scenes.new $scenes; }
cp $scenes/* $pkg/usr/share/backgrounds/larkspur/
python3 $src/artwork/sounds.py $pkg/usr/share/sounds/Larkspur
install -Dm644 $src/image/session/firefox.js $pkg/etc/firefox-esr/larkspur.js
install -Dm644 $root/opt/larkspur/skia/LICENSE $pkg/usr/share/doc/larkspur/skia-license
install -Dm644 $root/opt/larkspur/share/doc/accesskit/LICENSE-MIT $pkg/usr/share/doc/larkspur/accesskit-license
install -Dm644 $root/opt/larkspur/share/doc/xwayland-satellite/LICENSE $pkg/usr/share/doc/larkspur/xwayland-satellite-license

programs=($lib/bin/{larkspur-server,larkspur-shell,larkspur-books,larkspur-search,xwayland-satellite,larkspur-pages,larkspur-picture,larkspur-wake,larkspur-firewall,Files,Terminal,TextEditor,Preview,Screenshot,ActivityMonitor,Calculator,Clock,Calendar,Reminders,Notes,Contacts,Browser,Player,Music,Photos,Books,Mail,Snapshots,Software,Weather,Dictionary,Fonts,SystemInformation,DiskUtility,Logs,PrintCenter,Settings,Login,Installer,larkspur-install,larkspur-disk,larkspur-update,larkspur-snapshots,larkspur-apps} $(for d in $demos; do echo $lib/bin/$d; done) $lib/lib/*)
for f in ${programs[@]}; do
  readelf -h $f | grep -q $machine || { echo "$f is not for $arch"; exit 1; }
done

# Which Debian packages provide the other libraries we use. (dpkg-shlibdeps can
# only answer that for the system it runs on.)
depends=$(for f in ${programs[@]}; do needs $f; done | sort -u | while read -r n; do
  [ ! -e $lib/lib/$n ] || continue
  owner=$(dpkg-query --admindir=$root/var/lib/dpkg -S "*/$n" 2>/dev/null | grep -v '^diversion' | sed 's/:.*//' | sort -u)
  [ "$(wc -w <<<"$owner")" = 1 ] || { echo "no single package provides $n: $owner" >&2; exit 1; }
  echo "$owner"
done | sort -u | paste -sd, | sed 's/,/, /g')
[ -n "$depends" ]
# Intel's chips decode films with a driver of their own.
video=; [ $debian = arm64 ] || video=", intel-media-va-driver"
version=0.1~$(date -u +%Y%m%d%H%M%S)
(cd $pkg; find etc -type f | sed "s|^|/|") >$pkg/DEBIAN/conffiles
cat >$pkg/DEBIAN/control <<C
Package: larkspur
Version: $version
Architecture: $debian
Section: x11
Priority: optional
Maintainer: Larkspur <larkspur@localhost>
Depends: $depends, libdbusmenu-gtk3-4, libegl1, libgles2, libgl1-mesa-dri, fonts-inter, fonts-noto-core, fonts-jetbrains-mono, xkb-data, dbus-user-session, at-spi2-core, xwayland, librsvg2-2, pipewire-audio, wireplumber, libcanberra0, libcanberra-pulse, sound-theme-freedesktop, libglib2.0-bin, xdg-desktop-portal-gtk, xdg-utils, desktop-file-utils, shared-mime-info, sudo, udisks2, gvfs, gvfs-backends, gvfs-fuse, poppler-utils, ffmpegthumbnailer, libgdk-pixbuf2.0-bin, qpdf, ffmpeg, libarchive-tools, mesa-va-drivers$video, curl, ca-certificates, heif-gdk-pixbuf, libavif-gdk-pixbuf, libjxl-gdk-pixbuf, cups-client, wordnet-base, pci.ids, usb.ids, systemd-coredump, gnome-keyring, libpam-gnome-keyring, libsecret-tools, btrfs-progs, exfatprogs, ntfs-3g, dosfstools, cryptsetup-bin, libpam-systemd, greetd, accountsservice, polkitd, pkexec, wayvnc, openssh-client, libnftables1
Recommends: qt6-xdgdesktopportal-platformtheme, qt5-xdgdesktopportal-platformtheme
Description: Larkspur desktop
 Window server, toolkit and first apps.
C
# What other programs start when they need a terminal.
cat >$pkg/DEBIAN/postinst <<'C'
#!/bin/sh
set -e
[ "$1" = configure ] || exit 0
update-alternatives --install /usr/bin/x-terminal-emulator x-terminal-emulator /usr/lib/larkspur/bin/Terminal 90
update-alternatives --install /usr/bin/x-www-browser x-www-browser /usr/lib/larkspur/bin/Browser 90
# For apps that are one folder. Who may administer the computer may put them there.
# They are the user's, so they stay when this package goes.
for folder in /Applications /Applications/Utilities; do [ -d $folder ] || install -d -m2775 -g sudo $folder; done
# The user that wakes the computer for alarms, before the bus reads who may have its name.
systemd-sysusers larkspur-wake.conf larkspur-firewall.conf
systemctl reload dbus.service 2>/dev/null || true
C
cat >$pkg/DEBIAN/prerm <<'C'
#!/bin/sh
set -e
[ "$1" = upgrade ] || { update-alternatives --remove x-terminal-emulator /usr/lib/larkspur/bin/Terminal; update-alternatives --remove x-www-browser /usr/lib/larkspur/bin/Browser; }
C
chmod 755 $pkg/DEBIAN/{postinst,prerm}
rm -f $out/larkspur_*.deb
dpkg-deb --root-owner-group -b $pkg $out/larkspur_${version}_$debian.deb
dpkg-deb -f $out/larkspur_*.deb Depends Installed-Size
