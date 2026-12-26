#!/bin/bash
# Starts the image in an emulated PC inside the dev VM. Run on the build host.
# The PC has Secure Boot on, starts from a USB stick and has an internal drive,
# which must be the same afterwards. Emulation is slow: allow a few minutes.
#   boot-test.sh start | ssh [COMMAND] | shot FILE.png | stop
# ARCH=arm64 for the other kind of PC.
set -euo pipefail
arch=${ARCH:-x86-64}
here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"
case "${1:-start}" in
start)
  "$vm/ssh.sh" "arch=$arch;"'set -e; cd ~/$arch/usb; mkdir -p pc; cd pc
  if [ -e pid ] && kill -0 $(cat pid) 2>/dev/null; then echo "already running"; exit 1; fi
  case $arch in
  x86-64) vars=/usr/share/OVMF/OVMF_VARS_4M.ms.fd code=/usr/share/OVMF/OVMF_CODE_4M.secboot.fd
    pc="qemu-system-x86_64 -machine q35,smm=on -global driver=cfi.pflash01,property=secure,value=on -device virtio-vga,xres=1280,yres=800" ;;
  arm64) vars=/usr/share/AAVMF/AAVMF_VARS.ms.fd code=/usr/share/AAVMF/AAVMF_CODE.ms.fd
    pc="qemu-system-aarch64 -machine virt -device virtio-gpu-pci,xres=1280,yres=800" ;;
  esac
  cp $vars vars.fd
  cp --sparse=always ../out/larkspur-usb-$arch.raw stick.img
  # An internal drive with Windows-like partitions and data to compare.
  truncate -s 256M drive.img
  printf "label: gpt\nsize=100M, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B\nsize=100M, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name=Windows\n" | /usr/sbin/sfdisk -q drive.img
  mkfs.vfat -F32 --offset 2048 drive.img 100000 >/dev/null 2>&1 || /usr/sbin/mkfs.vfat -F32 --offset 2048 drive.img 100000 >/dev/null
  sha256sum drive.img >drive.sum
  $pc -accel tcg,thread=multi,tb-size=2048 -cpu max -smp 6 -m 4G \
    -drive if=pflash,format=raw,unit=0,readonly=on,file=$code \
    -drive if=pflash,format=raw,unit=1,file=vars.fd \
    -device qemu-xhci -drive if=none,id=stick,format=raw,file=stick.img -device usb-storage,drive=stick,bootindex=1 \
    -drive if=none,id=drive,format=raw,file=drive.img -device nvme,drive=drive,serial=internal \
    -display none -device usb-tablet -device usb-kbd \
    -netdev user,id=n,hostfwd=tcp:127.0.0.1:2223-:22 -device e1000e,netdev=n \
    -serial file:serial.log -monitor unix:monitor,server,nowait -daemonize -pidfile pid
  echo started' </dev/null ;;
ssh)
  shift
  keys=${VM_KEYS:-$HOME/.larkspur/dev-vm}; key="$keys/id_ed25519"; known="-o UserKnownHostsFile=$keys/known_hosts"
  exec ssh ${OPTIONS:-} -q -i "$key" -p 2223 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=60 \
    -o ProxyCommand="ssh -q -i $key -p 2222 $known -W %h:%p dev@127.0.0.1" larkspur@127.0.0.1 "$@" ;;
shot)
  "$vm/ssh.sh" "arch=$arch;"'cd ~/$arch/usb/pc; rm -f screen.png; python3 - <<P
import os, socket, time
s = socket.socket(socket.AF_UNIX); s.connect("monitor"); time.sleep(.3); s.recv(9999)
s.sendall(f"screendump {os.getcwd()}/screen.png -f png\n".encode()); time.sleep(3); s.recv(9999)
P
cat screen.png' </dev/null >"$2" ;;
stop)
  "$vm/ssh.sh" "arch=$arch;"'cd ~/$arch/usb/pc; kill $(cat pid) 2>/dev/null; while kill -0 $(cat pid) 2>/dev/null; do sleep 0.2; done
  sha256sum -c drive.sum && echo "the internal drive is unchanged"' </dev/null ;;
esac
