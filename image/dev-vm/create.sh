#!/bin/bash
# Creates the "larkspur-dev" Debian 13 arm64 VM in UTM. Never touches other VMs.
set -euo pipefail
cd "$(dirname "$0")"
NAME=larkspur-dev
UTMCTL=${UTMCTL:-utmctl}   # UTM's command-line tool, on the PATH
BASE=https://cloud.debian.org/images/cloud/trixie/latest
IMG=debian-13-generic-arm64.qcow2
mkdir -p .local/seed

if "$UTMCTL" list | awk '{print $NF}' | grep -qx "$NAME"; then
  echo "VM $NAME already exists; nothing to do." >&2; exit 1
fi

[ -f .local/$IMG ] || curl -fL -sS -o .local/$IMG "$BASE/$IMG"
curl -fsSL "$BASE/SHA512SUMS" -o .local/SHA512SUMS
(cd .local && grep " $IMG\$" SHA512SUMS | shasum -a 512 -c -)

[ -f .local/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -C larkspur-dev -f .local/id_ed25519
sed "s|@SSH_KEY@|$(cat .local/id_ed25519.pub)|" user-data.in > .local/seed/user-data
printf 'instance-id: larkspur-dev-1\nlocal-hostname: larkspur-dev\n' > .local/seed/meta-data
rm -f .local/seed.iso
hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata -o .local/seed.iso .local/seed

osascript - "$PWD/.local/$IMG" "$PWD/.local/seed.iso" "$NAME" <<'A'
on run argv
  set img to POSIX file (item 1 of argv)
  set seed to POSIX file (item 2 of argv)
  tell application "UTM"
    set vm to make new virtual machine with properties {backend:qemu, configuration:{name:(item 3 of argv), architecture:"aarch64", memory:12288, cpu cores:8, hypervisor:true, uefi:true, drives:{{interface:VirtIO, source:img}, {interface:VirtIO, raw:true, source:seed}}, network interfaces:{{hardware:"virtio-net-pci", mode:emulated, port forwards:{{protocol:TCP, host address:"127.0.0.1", host port:2222, guest port:22}}}}, displays:{{hardware:"virtio-gpu-gl-pci", dynamic resolution:false, native resolution:false}}}}
  end tell
end run
A
osascript resize.applescript "$NAME" 122880 >/dev/null
echo "Created $NAME. Start it with: $UTMCTL start $NAME"
