#!/bin/bash
# Builds the test system that starts from a USB stick. Run on the build host.
#   build.sh [x86-64|arm64]           compile, package and build
#   build.sh [x86-64|arm64] package   skip compiling
# The result is .local/larkspur-usb-x86-64.img or .local/larkspur-usb-arm64.img.
set -euo pipefail
case "${1:-}" in x86-64|arm64) arch=$1; shift ;; *) arch=x86-64 ;; esac
here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"; mkdir -p "$here/.local"
"$vm/sync.sh"
if [ "${1:-}" != package ]; then
  if [ $arch = x86-64 ]; then "$vm/ssh.sh" 'bash larkspur/image/x86-64/build.sh' </dev/null
  else "$vm/build.sh"; "$vm/ssh.sh" 'cd larkspur/server && ~/.cargo/bin/cargo build -q --release' </dev/null; fi
fi
key=$(cat "${VM_KEYS:-$HOME/.larkspur/dev-vm}/id_ed25519.pub")
"$vm/ssh.sh" "KEY=$(printf %q "$key") ARCH=$arch bash -s" <<'R'
set -euo pipefail
export PATH=$PATH:/usr/sbin:/sbin
sudo DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends mkosi qemu-system-x86 ovmf qemu-system-arm qemu-efi-aarch64 systemd-repart \
  erofs-utils dosfstools mtools uidmap bubblewrap patchelf zstd reprepro binutils-x86-64-linux-gnu dpkg-dev >/dev/null
work=~/$ARCH/usb; mkdir -p $work/packages $work/out $work/cache
bash ~/larkspur/image/usb/package.sh $work/packages $ARCH
# mkosi 25.3 registers our package only if the clock moved on between creating
# a folder and copying the first file there, which can take less than a tick.
# It copies files named like this one first and then ignores them.
head -c 100M /dev/zero >$work/packages/wait-for-the-clock.pkg.tar
# A copy, because the login key must not end up in the source tree.
rsync -a --delete --exclude .local ~/larkspur/image/usb/ $work/config/
mkdir -p $work/config/mkosi.extra/usr/lib/larkspur/tests
rsync -a --delete ~/larkspur/tests/ $work/config/mkosi.extra/usr/lib/larkspur/tests/
echo "$KEY" >$work/config/mkosi.extra/etc/ssh/larkspur-developer.pub
cd $work/config
# As root, or files that belong to other users would end up as root's.
sudo mkosi --force --architecture $ARCH --output-directory $work/out --cache-directory $work/cache --volatile-package-directory $work/packages build >$work/log 2>&1 || { tail -60 $work/log; exit 1; }
R
# Bring it over and make sure that it arrived whole.
image="$here/.local/larkspur-usb-$arch.img"; raw="~/$arch/usb/out/larkspur-usb-$arch.raw"
"$vm/ssh.sh" "cat $raw" </dev/null >"$image.part"
[ "$(shasum -a 256 <"$image.part")" = "$("$vm/ssh.sh" "sha256sum <$raw" </dev/null)" ] || { echo "The image was damaged on its way."; exit 1; }
mv "$image.part" "$image"; ls -lh "$image"
