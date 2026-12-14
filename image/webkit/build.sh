#!/bin/bash
# Builds the WebKit engine as a Debian package, for the processor it runs on. Run in a VM:
#   image/dev-vm/sync.sh; image/dev-vm/ssh.sh bash larkspur/image/webkit/build.sh    (or image/x86-vm)
# This takes hours. The package is then in ~/webkit. It only holds what lies in
# /usr/lib/larkspur/webkit, so it gets along with any other WebKit.
set -euo pipefail
VERSION=2.54.5
# Goes up with each change of ours to the same version.
REVISION=3
SHA256=f9b8bad19d2873a5a433b2d69877319ad1d910cb10fce7d35e2ae8ac42f6f77c
PREFIX=/usr/lib/larkspur/webkit
JOBS=${JOBS:-7} patches=$(cd "$(dirname "$0")" && pwd)/patches
mkdir -p ~/webkit; cd ~/webkit
name=wpewebkit-$VERSION
[ -e $name.tar.xz ] || curl -fsS -A Mozilla/5.0 -O https://wpewebkit.org/releases/$name.tar.xz
echo "$SHA256  $name.tar.xz" | sha256sum -c --quiet
[ -d $name ] || tar xf $name.tar.xz
# Our own changes to it.
for patch in "$patches"/*.patch; do
  mark=$name/.$(basename "$patch"); [ -e "$mark" ] && continue
  patch -s -d $name -p1 <"$patch"; touch "$mark"
done

sudo DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends \
  build-essential clang lld cmake ninja-build gperf ruby python3 perl unifdef pkg-config gettext bubblewrap xdg-dbus-proxy \
  libglib2.0-dev libharfbuzz-dev libicu-dev libjpeg-dev libepoxy-dev libgcrypt20-dev libsoup-3.0-dev libtasn1-6-dev \
  libxkbcommon-dev libxml2-dev libpng-dev libsqlite3-dev libwebp-dev zlib1g-dev libfontconfig-dev libfreetype-dev \
  libavif-dev libjxl-dev liblcms2-dev libwoff-dev libhyphen-dev libenchant-2-dev libxslt1-dev libdrm-dev libgbm-dev libegl-dev libgles-dev \
  libinput-dev libudev-dev libseccomp-dev libsystemd-dev libmanette-0.2-dev libatk1.0-dev libatk-bridge2.0-dev libssl-dev \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libgstreamer-plugins-bad1.0-dev >/dev/null

# Only our own windows show pages, so it needs none of the ways to do that by itself but
# the one without a display, for tests.
cmake -S $name -B build -G Ninja -DPORT=WPE -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_INSTALL_PREFIX=$PREFIX -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_LIBEXECDIR=libexec -DCMAKE_INSTALL_RPATH=$PREFIX/lib \
  -DCMAKE_C_FLAGS="$(dpkg-buildflags --get CPPFLAGS) -fstack-protector-strong -g0" -DCMAKE_CXX_FLAGS="$(dpkg-buildflags --get CPPFLAGS) -fstack-protector-strong -g0" \
  -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-z,relro,-z,now" -DCMAKE_EXE_LINKER_FLAGS="-Wl,-z,relro,-z,now -pie" \
  -DENABLE_WPE_PLATFORM=ON -DENABLE_WPE_PLATFORM_HEADLESS=ON -DENABLE_WPE_PLATFORM_DRM=OFF -DENABLE_WPE_PLATFORM_WAYLAND=OFF -DENABLE_WPE_LEGACY_API=OFF \
  -DENABLE_BUBBLEWRAP_SANDBOX=ON -DENABLE_WEB_RTC=ON -DENABLE_MINIBROWSER=OFF -DENABLE_WEBDRIVER=OFF \
  -DENABLE_DOCUMENTATION=OFF -DENABLE_INTROSPECTION=OFF -DUSE_FLITE=OFF -DENABLE_SPEECH_SYNTHESIS=OFF -DUSE_LIBBACKTRACE=OFF \
  -DUSE_SYSPROF_CAPTURE=OFF
# The last files need 3 GB each. Should that be too much at once, the rest goes slowly.
nice ninja -C build -j "$JOBS" || nice ninja -C build -j 2

rm -rf package; DESTDIR=$PWD/package ninja -C build install >/dev/null
find package -type f \( -name '*.so*' -o -path '*/libexec/*' \) -exec strip --strip-unneeded {} + 2>/dev/null || true
mkdir -p package/etc/ld.so.conf.d; echo $PREFIX/lib >package/etc/ld.so.conf.d/larkspur-webkit.conf
mkdir -p package/DEBIAN debian; printf 'Source: larkspur-webkit\n\nPackage: larkspur-webkit\nArchitecture: any\n' >debian/control
depends=$(dpkg-shlibdeps -O --ignore-missing-info -lpackage$PREFIX/lib $(find package -type f \( -name '*.so*' -o -path '*/libexec/*' \)) 2>/dev/null | sed -n 's/^shlibs:Depends=//p')
arch=$(dpkg --print-architecture)
cat >package/DEBIAN/control <<C
Package: larkspur-webkit
Version: $VERSION-$REVISION
Architecture: $arch
Section: web
Priority: optional
Maintainer: Larkspur <root@localhost>
Depends: $depends, bubblewrap, xdg-dbus-proxy, gstreamer1.0-plugins-base, gstreamer1.0-gl, gstreamer1.0-plugins-good, gstreamer1.0-plugins-bad, gstreamer1.0-libav, libnice10, gstreamer1.0-nice
Description: Engine that shows web pages, for Larkspur's browser
C
printf '#!/bin/sh\nldconfig\n' | tee package/DEBIAN/postinst >package/DEBIAN/postrm; chmod 755 package/DEBIAN/post*
dpkg-deb --root-owner-group -b package larkspur-webkit_$VERSION-${REVISION}_$arch.deb
ls -la larkspur-webkit_*.deb
