#!/bin/bash
# Builds the system that people install, as an image for a USB stick. Run on the build host.
#   build.sh [arm64|x86-64]           compile, package and build
#   build.sh [arm64|x86-64] package   skip compiling
# It stays in the dev VM, in ~/ARCH/os/out. `fetch` in place of `package` only copies it here.
set -euo pipefail
case "${1:-}" in x86-64|arm64) arch=$1; shift ;; *) arch=arm64 ;; esac
here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"
if [ "${1:-}" = fetch ]; then
  mkdir -p "$here/.local"; image="$here/.local/larkspur-$arch.img" raw="~/$arch/os/out/larkspur.raw"
  "$vm/ssh.sh" "cat $raw" </dev/null >"$image.part"
  [ "$(shasum -a 256 <"$image.part")" = "$("$vm/ssh.sh" "sha256sum <$raw" </dev/null)" ] || { echo "The image was damaged on its way."; exit 1; }
  mv "$image.part" "$image"; ls -lh "$image"; exit
fi
"$vm/sync.sh"
if [ "${1:-}" != package ]; then
  if [ $arch = x86-64 ]; then "$vm/ssh.sh" 'bash larkspur/image/x86-64/build.sh' </dev/null
  else "$vm/build.sh"; "$vm/ssh.sh" 'cd larkspur/server && ~/.cargo/bin/cargo build -q --release' </dev/null; fi
fi
"$vm/ssh.sh" "ARCH=$arch UPDATE_ADDRESS=${UPDATE_ADDRESS:-} bash -s" <<'R'
set -euo pipefail
export PATH=$PATH:/usr/sbin:/sbin
sudo DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends mkosi qemu-system-x86 ovmf qemu-system-arm qemu-efi-aarch64 systemd-repart systemd-boot cryptsetup-bin btrfs-progs \
  erofs-utils dosfstools mtools uidmap bubblewrap patchelf zstd reprepro binutils-x86-64-linux-gnu dpkg-dev >/dev/null
work=~/$ARCH/os; mkdir -p $work/packages $work/out $work/cache
NO_DEMOS=1 bash ~/larkspur/image/usb/package.sh $work/packages $ARCH
# The engine of the browser, see image/webkit.
case $ARCH in x86-64) debian=amd64 ;; *) debian=arm64 ;; esac
rm -f $work/packages/larkspur-webkit_*; cp $(ls -t ~/webkit/larkspur-webkit_*_$debian.deb | head -1) $work/packages/
# Plymouth wants a program that makes start systems. mkosi makes ours.
fake=$(mktemp -d); mkdir -p $fake/DEBIAN; chmod 755 $fake
printf "Package: larkspur-no-initramfs\nVersion: 1\nArchitecture: all\nSection: misc\nPriority: optional\nProvides: dracut, initramfs-tools\nMaintainer: Larkspur <larkspur@localhost>\nDescription: Larkspur builds its start system elsewhere\n" >$fake/DEBIAN/control
dpkg-deb --root-owner-group -b $fake $work/packages/larkspur-no-initramfs_1_all.deb >/dev/null; rm -r $fake
# See image/usb/build.sh: gives the clock time to move on.
head -c 100M /dev/zero >$work/packages/wait-for-the-clock.pkg.tar
rsync -a --delete --exclude .local ~/larkspur/image/os/ $work/config/
# Broadcom's Wi-Fi driver, which mkosi.build.chroot compiles for the kernel of the image.
[ $ARCH != x86-64 ] || bash $work/config/broadcom/fetch.sh $work/config/broadcom-sta
# And that of the FaceTime HD camera of MacBooks.
[ $ARCH != x86-64 ] || bash $work/config/facetimehd/fetch.sh $work/config/facetimehd-source
# And what Microsoft's Surface computers need for their touch screens, pens and Type Covers.
[ $ARCH != x86-64 ] || bash $work/config/surface/fetch.sh $work/config/surface-source
# The installer lays out a drive with the same program.
install -Dm755 $work/config/mkosi.images/initrd/mkosi.extra/usr/lib/larkspur/larkspur-root $work/config/mkosi.extra/usr/lib/larkspur/bin/larkspur-root
# The same pictures in both systems, as the second one takes over from the first.
theme=$work/config/mkosi.extra/usr/share/plymouth/themes/larkspur; pictures=/var/tmp/larkspur-boot-$(cat ~/larkspur/artwork/{boot,wallpapers}.py | sha256sum | cut -c1-16)
# Whole or not at all: a run that failed must not leave half of them for the next.
[ -d $pictures ] || { rm -rf $pictures.part; python3 ~/larkspur/artwork/boot.py $pictures.part /usr/local/share/backgrounds/larkspur/Larkspur.jpg; mv $pictures.part $pictures; }
mkdir -p $theme $work/config/mkosi.extra/etc/plymouth; cp $pictures/* ~/larkspur/image/os/plymouth/* $theme/
# Computers whose graphics driver starts later use the picture that the firmware left.
printf "[Daemon]\nTheme=larkspur\nShowDelay=0\nDeviceTimeout=3\n" >$work/config/mkosi.extra/etc/plymouth/plymouthd.conf
for part in usr/share/plymouth etc/plymouth; do mkdir -p $work/config/mkosi.images/initrd/mkosi.extra/$part; cp -a $work/config/mkosi.extra/$part/. $work/config/mkosi.images/initrd/mkosi.extra/$part/; done
# Updates are signed with this key, and every Larkspur knows its other half. The key
# is not in the project. Who publishes Larkspur needs one that never leaves a safe place.
key=${UPDATE_KEY:-$HOME/larkspur-keys/update.pem}
[ -e $key ] || { mkdir -p -m700 $(dirname $key); (umask 077; openssl genpkey -algorithm ed25519 -out $key); }
openssl pkey -in $key -pubout -out $work/config/mkosi.extra/usr/lib/larkspur/update-key.pem
printf '{"address": "%s"}\n' "${UPDATE_ADDRESS:-}" >$work/config/mkosi.extra/usr/lib/larkspur/updates.json
cd $work/config
version=0.1.$(date -u +%Y%m%d%H%M)
sudo rm -f $work/out/larkspur*
# As root, or files that belong to other users would end up as root's.
sudo mkosi --force --architecture $ARCH --image-version $version --output-directory $work/out --cache-directory $work/cache --volatile-package-directory $work/packages build >$work/log 2>&1 || { tail -60 $work/log; exit 1; }
sudo chown -R $(id -u):$(id -g) $work/out
ln -sf larkspur-$version-$ARCH.raw $work/out/larkspur.raw
python3 ~/larkspur/image/os/release.py $work/out $ARCH $version $key "${NOTES:-}"
ls -lh $work/out
R
