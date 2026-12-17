#!/bin/bash
# Runs INSIDE the dev VM: cross-compiles everything for x86-64 PCs.
# The result, with a small Debian to run it in, is in ~/x86-64/root.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive PATH=/opt/swift/usr/bin:$HOME/.cargo/bin:$PATH
SWIFT=6.4.3 SWIFT_KEY=52BB7E3DE28A71BE22EC05FFEF80A866B47A981F TRIPLE=x86_64-unknown-linux-gnu
src=$(cd "$(dirname "$0")/../.." && pwd); base=~/x86-64; root=$base/root
mkdir -p $base

echo "== Debian for x86-64"
sudo apt-get install -yq --no-install-recommends qemu-user-binfmt arch-test mmdebstrap lld >/dev/null
if [ ! -e $root/.complete ]; then
  sudo rm -rf $root
  sudo mmdebstrap --quiet --variant=minbase --architectures=amd64 --include=ca-certificates,libstdc++-14-dev,libc6-dev,\
libwayland-dev,libxkbcommon-dev,libegl-dev,libgles-dev,libgbm-dev,libdrm-dev,libinput-dev,libudev-dev,libseat-dev,libpixman-1-dev,libsystemd-dev,\
libicu-dev,libharfbuzz-dev,libfreetype-dev,libfontconfig-dev,libpng-dev,libjpeg62-turbo-dev,libwebp-dev,libexpat1-dev,zlib1g-dev,libxcb1-dev,libxcb-cursor-dev,libsqlite3-dev,libcurl4-openssl-dev,libpipewire-0.3-dev,libflatpak-dev,libpulse-dev,libcups2-dev,libpam0g-dev,libpoppler-glib-dev,libgdk-pixbuf-2.0-dev,libavformat-dev,libavcodec-dev,libavfilter-dev,libswscale-dev,libswresample-dev,libavutil-dev,\
libegl1,libgles2,libgl1-mesa-dri,fontconfig,fonts-inter,fonts-noto-core,fonts-noto-cjk,xkb-data,libxml2,libcurl4t64,tzdata trixie $root
  sudo touch $root/.complete
fi

echo "== Swift libraries for x86-64"
if [ ! -d $root/opt/swift-$SWIFT ]; then
  T=$base/download; mkdir -p $T; cd $T
  F=swift-$SWIFT-RELEASE-debian13.tar.gz
  U=https://download.swift.org/swift-$SWIFT-release/debian13/swift-$SWIFT-RELEASE/$F
  [ -e "$F" ] || { curl -fsSLo part "$U"; mv part "$F"; }
  curl -fsSLO "$U.sig"
  # The file is sometimes served compressed; zcat -f takes either.
  gpg --list-keys $SWIFT_KEY >/dev/null 2>&1 || curl -fsSL https://www.swift.org/keys/all-keys.asc | zcat -f | gpg --quiet --import
  gpg --status-fd 1 --verify "$F.sig" "$F" 2>/dev/null | grep -q "^\[GNUPG:\] VALIDSIG .*$SWIFT_KEY"
  mkdir -p out; tar xzf "$F" -C out --strip-components=1 --wildcards "*/usr/lib/swift" "*/usr/lib/clang"
  sudo mkdir -p $root/opt/swift-$SWIFT/usr/lib
  sudo cp -a out/usr/lib/{swift,clang} $root/opt/swift-$SWIFT/usr/lib/
  cd /; rm -rf $T
fi
sudo ln -sfn /opt/swift-$SWIFT $root/opt/swift
sudo ln -sfn ../../opt/swift-$SWIFT/usr/lib/swift $root/usr/lib/swift # Where the linker looks.
# SwiftPM's description of how to build for that system.
sdk=$base/larkspur-x86-64.artifactbundle; mkdir -p $sdk/x86-64
cat > $sdk/info.json <<J
{"schemaVersion":"1.0","artifacts":{"larkspur-x86-64":{"type":"swiftSDK","version":"1","variants":[{"path":"x86-64"}]}}}
J
cat > $sdk/x86-64/swift-sdk.json <<J
{"schemaVersion":"4.0","targetTriples":{"$TRIPLE":{"sdkRootPath":"$root","swiftResourcesPath":"$root/opt/swift-$SWIFT/usr/lib/swift","toolsetPaths":["toolset.json"]}}}
J
cat > $sdk/x86-64/toolset.json <<J
{"schemaVersion":"1.0","swiftCompiler":{"extraCLIOptions":["-use-ld=lld"]},"linker":{"extraCLIOptions":["-rpath","/opt/swift-$SWIFT/usr/lib/swift/linux","-rpath","/opt/larkspur/lib"]}}
J
swift sdk remove larkspur-x86-64 >/dev/null 2>&1 || true
swift sdk install $sdk

echo "== Drawing library"
SYSROOT=$root TARGET=x86_64 bash $src/graphics/build-skia.sh >$base/skia.log 2>&1 || { tail -30 $base/skia.log; exit 1; }
export PKG_CONFIG_SYSROOT_DIR=$root PKG_CONFIG_LIBDIR=$root/usr/lib/x86_64-linux-gnu/pkgconfig:$root/usr/share/pkgconfig
flags="--target=x86_64-linux-gnu --sysroot=$root"
cmake -G Ninja -S $src/graphics -B $base/graphics -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=x86_64 -DPKG_CONFIG_EXECUTABLE=/usr/bin/pkg-config \
  -DCMAKE_CXX_COMPILER=/usr/bin/clang++ -DCMAKE_CXX_FLAGS="$flags" -DCMAKE_SYSROOT=$root -DSKIA=$root/opt/larkspur/skia \
  -DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld -DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld \
  -DCMAKE_INSTALL_PREFIX=/opt/larkspur -DCMAKE_INSTALL_LIBDIR=lib >/dev/null
ninja -C $base/graphics >$base/graphics.log || { tail -30 $base/graphics.log; exit 1; }
sudo DESTDIR=$root cmake --install $base/graphics >/dev/null
sudo cp $base/graphics/graphics-test $root/opt/larkspur/

echo "== Accessibility library"
SYSROOT=$root TARGET=$TRIPLE bash $src/kit/build-accesskit.sh

echo "== Terminals"
SYSROOT=$root TARGET=$TRIPLE OUT=$base/build/terminal CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=clang \
  CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS="-Clink-arg=--target=x86_64-linux-gnu -Clink-arg=--sysroot=$root -Clink-arg=-fuse-ld=lld" bash $src/terminal/build.sh

echo "== Helper for X11 apps"
# Systems made before it was needed lack these.
[ -e $root/usr/include/xcb/xcb_cursor.h ] && [ -e $root/usr/include/sqlite3.h ] && [ -e $root/usr/include/x86_64-linux-gnu/curl/curl.h ] && [ -e $root/usr/include/pulse/pulseaudio.h ] && [ -e $root/usr/include/pipewire-0.3/pipewire/pipewire.h ] && [ -e $root/usr/include/flatpak/flatpak.h ] && [ -e $root/usr/include/x86_64-linux-gnu/libavformat/avformat.h ] && [ -e $root/usr/include/cups/cups.h ] && [ -e $root/usr/include/security/pam_appl.h ] && [ -e $root/usr/include/poppler/glib/poppler.h ] && [ -e $root/usr/include/gdk-pixbuf-2.0/gdk-pixbuf/gdk-pixbuf.h ] && [ -e $root/usr/include/nftables/libnftables.h ] || {
  sudo cp /etc/resolv.conf $root/etc/resolv.conf
  sudo chroot $root sh -c 'apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends libxcb1-dev libxcb-cursor-dev libsqlite3-dev libcurl4-openssl-dev libpipewire-0.3-dev libflatpak-dev libpulse-dev libcups2-dev libpam0g-dev libpoppler-glib-dev libgdk-pixbuf-2.0-dev libavformat-dev libavcodec-dev libavfilter-dev libswscale-dev libswresample-dev libavutil-dev libnftables-dev' >$base/apt.log 2>&1 || { tail $base/apt.log; exit 1; }
}
SYSROOT=$root TARGET=$TRIPLE bash $src/server/build-x11-helper.sh

echo "== Engine for web pages"
# Built in the x86 VM, see image/webkit/collect.sh.
engine=$(ls -t ~/webkit/larkspur-webkit_*_amd64.deb | head -1)
if ! cmp -s <(sha256sum <$engine) $root/opt/larkspur/webkit.sum; then
  sudo cp /etc/resolv.conf $root/etc/resolv.conf; sudo cp $engine $root/tmp/webkit.deb
  sudo chroot $root sh -c 'apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends --reinstall libsoup-3.0-dev /tmp/webkit.deb && rm /tmp/webkit.deb' >/dev/null
  sha256sum <$engine | sudo tee $root/opt/larkspur/webkit.sum >/dev/null
fi

echo "== Readers of documents and pictures"
SYSROOT=$root TARGET=x86_64-linux-gnu bash $src/services/pages/build.sh
SYSROOT=$root TARGET=x86_64-linux-gnu bash $src/services/wake/build.sh
SYSROOT=$root TARGET=x86_64-linux-gnu bash $src/services/firewall/build.sh

echo "== Toolkit and apps"
export PKG_CONFIG_PATH=$root/opt/larkspur/lib/pkgconfig
build() { (cd $src/$1; shift; swift build --swift-sdk larkspur-x86-64 --scratch-path $base/build/$(basename $PWD) --no-color-diagnostics "$@" 2>&1 | cut -c1-240); }
build kit --build-tests
build apps/Hello -c release
build apps/Materials -c release
build apps/Gallery -c release
build apps/Files -c release
build apps/Terminal -c release
build apps/TextEditor -c release
build apps/Preview -c release
build apps/Screenshot -c release
build apps/Settings -c release
build apps/ActivityMonitor -c release
build apps/Calculator -c release
build apps/Clock -c release
build data -c release
build apps/Calendar -c release
build apps/Reminders -c release
build apps/Notes -c release
build apps/Contacts -c release
build apps/Player -c release
build apps/Music -c release
build apps/Photos -c release
build apps/Books -c release
build apps/Mail -c release
build apps/Snapshots -c release
# SwiftPM reads what pkg-config would say by itself, and loses this one when it compiles for another computer.
build apps/Software -c release -Xcc -I$root/usr/lib/x86_64-linux-gnu/glib-2.0/include
build apps/Weather -c release
web=$root/usr/lib/larkspur/webkit
PKG_CONFIG_LIBDIR=$PKG_CONFIG_LIBDIR:$web/lib/pkgconfig build apps/Browser -c release $(for d in $web/include/wpe-webkit-2.0 $web/include/wpe-webkit-2.0/wpe-platform $root/usr/include/{glib-2.0,libsoup-3.0,libmount,blkid} $root/usr/lib/x86_64-linux-gnu/glib-2.0/include; do echo -Xcc -I$d; done) -Xlinker -L$web/lib \
  $(for l in $(PKG_CONFIG_LIBDIR=$PKG_CONFIG_LIBDIR:$web/lib/pkgconfig pkg-config --libs-only-l wpe-webkit-2.0); do echo -Xlinker $l; done)
build apps/Dictionary -c release
build apps/Fonts -c release
build apps/SystemInformation -c release
build apps/DiskUtility -c release
build apps/Logs -c release
build apps/PrintCenter -c release
build apps/Installer -c release
build apps/Login -c release
build shell -c release

echo "== Window server and services"
rustup target add $TRIPLE >/dev/null 2>&1
(export LARKSPUR_PREFIX=$root/opt/larkspur PKG_CONFIG_ALLOW_CROSS=1
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=clang
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS="-Clink-arg=--target=x86_64-linux-gnu -Clink-arg=--sysroot=$root -Clink-arg=-fuse-ld=lld"
  cd $src/server; export CARGO_TARGET_DIR=$base/build/server; cargo build -q --target $TRIPLE; cargo build -q --release --target $TRIPLE
  cd $src/services/search; CARGO_TARGET_DIR=$base/build/search cargo build -q --release --target $TRIPLE)
echo "== Built for x86-64"
