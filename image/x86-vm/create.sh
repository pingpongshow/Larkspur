#!/bin/bash
# Creates the x86-64 Debian 13 VM on a Linux server with QEMU and KVM (VM_HOST), in one folder, and starts it.
# Installs nothing on the server and changes none of its settings. See remove.sh.
set -euo pipefail
cd "$(dirname "$0")"; export VM_DIR=$PWD; . ../dev-vm/vm.sh
BASE=https://cloud.debian.org/images/cloud/trixie/latest
IMG=debian-13-generic-amd64.qcow2
# Gives the VM a network without touching the server's. Debian's own build, whose
# checksum is from Debian's signed package list. It is only a file in our folder.
PASST=https://snapshot.debian.org/archive/debian/20261201T000000Z/pool/main/p/passt/passt_0.0~git20250503.587980c-2+deb13u1_amd64.deb
PASST_SHA256=dfbca023b20c84a3345e36bbbe182c18bf262583d31386fc7e3050a708850f0d

if on_host "[ -e $VM_ROOT ]"; then echo "$VM_HOST:$VM_ROOT already exists; nothing to do." >&2; exit 1; fi

rm -rf .local/seed .local/passt; mkdir -p .local/seed .local/passt; KEYS=${VM_KEYS:-$HOME/.larkspur/x86-vm}; mkdir -p -m 700 "$KEYS"
[ -f "$KEYS/id_ed25519" ] || ssh-keygen -q -t ed25519 -N '' -C larkspur-x86 -f "$KEYS/id_ed25519"
sed "s|@SSH_KEY@|$(cat "$KEYS/id_ed25519.pub")|" ../dev-vm/user-data.in > .local/seed/user-data
printf 'instance-id: larkspur-x86-1\nlocal-hostname: larkspur-x86\n' > .local/seed/meta-data
rm -f .local/seed.iso "$KEYS/known_hosts"
hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata -o .local/seed.iso .local/seed

curl -fsSL -o .local/passt.deb "$PASST"
echo "$PASST_SHA256  .local/passt.deb" | shasum -a 256 -c -
tar -xOf .local/passt.deb data.tar.xz | tar -xf - -C .local/passt --strip-components 3 ./usr/bin/passt ./usr/bin/passt.avx2

on_host "mkdir $VM_ROOT && chmod 755 $VM_ROOT"
scp -q -o BatchMode=yes .local/seed.iso .local/passt/passt .local/passt/passt.avx2 "$VM_HOST:$VM_ROOT/"
on_host "set -e; cd $VM_ROOT
  curl -fsSL -o $IMG $BASE/$IMG
  curl -fsSL $BASE/SHA512SUMS | grep ' $IMG\$' | sha512sum -c -
  mv $IMG disk.qcow2; qemu-img resize -q disk.qcow2 80G"
./start.sh
