#!/bin/bash
# Sync the source and build everything in the dev VM.
here="$(cd "$(dirname "$0")" && pwd)"
"$here/sync.sh" && "$here/ssh.sh" 'set -e -o pipefail
# The engine of the browser, see image/webkit.
engine=$(ls -t ~/webkit/larkspur-webkit_*_arm64.deb | head -1)
[ "$(dpkg-query -Wf '${Version}' larkspur-webkit 2>/dev/null)" = "$(dpkg-deb -f "$engine" Version)" ] || sudo DEBIAN_FRONTEND=noninteractive apt-get install -yq "$engine" >/dev/null
export PATH=/opt/swift/usr/bin:$HOME/.cargo/bin:$PATH PKG_CONFIG_PATH=/opt/larkspur/lib/pkgconfig:/usr/lib/larkspur/webkit/lib/pkgconfig
cd larkspur
bash graphics/build-skia.sh >/tmp/skia.log 2>&1 || { tail -30 /tmp/skia.log; exit 1; }
cmake -G Ninja -S graphics -B ~/build/graphics -DCMAKE_CXX_COMPILER=/usr/bin/clang++ -DCMAKE_INSTALL_PREFIX=/opt/larkspur -DCMAKE_INSTALL_LIBDIR=lib >/dev/null
ninja -C ~/build/graphics >/tmp/graphics.log || { cat /tmp/graphics.log; exit 1; }
cmp -s ~/build/graphics/liblarkspur-graphics.so /opt/larkspur/lib/liblarkspur-graphics.so && cmp -s graphics/include/larkspur_graphics.h /opt/larkspur/include/larkspur_graphics.h || {
  sudo ninja -C ~/build/graphics install >/dev/null
  echo /opt/larkspur/lib | sudo tee /etc/ld.so.conf.d/larkspur.conf >/dev/null; sudo ldconfig; }
bash kit/build-accesskit.sh
bash terminal/build.sh
bash services/pages/build.sh
bash services/wake/build.sh
bash services/firewall/build.sh
bash server/build-x11-helper.sh
(cd server && cargo build -q 2>&1)
(cd services/search && cargo build -q --release 2>&1)
bash image/session/install.sh
for app in shell data apps/*/; do (cd $app && swift build -c release --no-color-diagnostics 2>&1 | cut -c1-240); done'
