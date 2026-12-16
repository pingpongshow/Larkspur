#!/bin/bash
# An emulated PC in the dev VM, with the stick and an empty drive. Both are files
# there. Run on the build host. Emulation is slow: allow a few minutes.
#   pc.sh start [stick|drive]   with the stick in it, or from its own drive
#   pc.sh run COMMAND | shot FILE.png | type TEXT | key NAME | log | stop | wipe
# ARCH=x86-64 for the other kind of PC. DEBUG=1 writes its whole log to serial.log. DRIVES=2 gives it a second drive,
# CHIP=1 a security chip (TPM) that remembers, KEYS=1 an empty USB drive for recovery keys.
set -euo pipefail
arch=${ARCH:-arm64}; here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"
say() { "$vm/ssh.sh" "cd ~/$arch/os/pc && python3 - $(printf '%q ' "$@")" <<'P'
import os, socket, sys, time
def monitor(*lines):
    s = socket.socket(socket.AF_UNIX); s.connect("monitor"); time.sleep(.2); s.recv(9999)
    for line in lines: s.sendall((line + "\n").encode()); time.sleep(.06)
    time.sleep(.5); s.recv(99999)
what, *rest = sys.argv[1:]
names = {" ": "spc", "-": "minus", ".": "dot", ",": "comma", "/": "slash", "=": "equal", "\n": "ret", "'": "apostrophe", ";": "semicolon"}
if what == "key": monitor(*["sendkey " + k for k in rest])
if what == "type": monitor(*["sendkey " + (names.get(c) or ("shift-" + c.lower() if c.isupper() else c)) for c in rest[0]])
if what == "shot": monitor(f"screendump {os.getcwd()}/screen.png -f png"); time.sleep(2)
P
}
case "${1:-start}" in
start)
  "$vm/ssh.sh" "arch=$arch from=${2:-stick} drives=${DRIVES:-1} debug=${DEBUG:-} chip=${CHIP:-} keys=${KEYS:-} size=${SIZE:-40G} EXTRA=\"${EXTRA:-}\";"'set -e; cd ~/$arch/os; mkdir -p pc; cd pc
  if [ -e pid ] && kill -0 $(cat pid) 2>/dev/null; then echo "already running"; exit 1; fi
  case $arch in
  x86-64) vars=/usr/share/OVMF/OVMF_VARS_4M.ms.fd code=/usr/share/OVMF/OVMF_CODE_4M.secboot.fd
    pc="qemu-system-x86_64 -machine q35,smm=on -global driver=cfi.pflash01,property=secure,value=on -device virtio-vga,xres=1280,yres=800" ;;
  arm64) vars=/usr/share/AAVMF/AAVMF_VARS.ms.fd code=/usr/share/AAVMF/AAVMF_CODE.ms.fd
    pc="qemu-system-aarch64 -machine virt -device virtio-gpu-pci,xres=1280,yres=800" ;;
  esac
  [ -e vars.fd ] || cp $vars vars.fd
  set -- $pc -device qemu-xhci
  # From its drive the firmware decides by what it remembers: a given order would throw that away.
  for n in $(seq $drives); do
    order=; [ $from = drive ] || order=,bootindex=$((n + 1))
    [ -e drive$n.img ] || truncate -s $size drive$n.img
    set -- "$@" -drive if=none,id=d$n,format=raw,file=drive$n.img,discard=unmap -device nvme,drive=d$n,serial=DRIVE$n$order
  done
  if [ $from = stick ]; then
    cp --sparse=always ../out/larkspur.raw stick.img
    set -- "$@" -drive if=none,id=stick,format=raw,file=stick.img -device usb-storage,drive=stick,bootindex=1
  fi
  if [ -n "$keys" ]; then
    if [ ! -e keys.img ]; then truncate -s 64M keys.img; printf "label: dos\nstart=2048, type=c\n" | /usr/sbin/sfdisk -q keys.img; /usr/sbin/mkfs.vfat -F32 -n HOLIDAY --offset 2048 keys.img 64512 >/dev/null 2>&1; echo photo | mcopy -i keys.img@@1M - ::/photo.txt; fi
    set -- "$@" -drive if=none,id=keys,format=raw,file=keys.img -device usb-storage,drive=keys,id=keysdev,serial=KEYS
  fi
  if [ -n "$chip" ]; then
    mkdir -p chip; swtpm socket --tpm2 --tpmstate dir=$PWD/chip --ctrl type=unixio,path=$PWD/chip/socket --terminate --daemon
    case $arch in x86-64) t=tpm-crb ;; *) t=tpm-tis-device ;; esac
    set -- "$@" -chardev socket,id=chip,path=chip/socket -tpmdev emulator,id=tpm,chardev=chip -device $t,tpmdev=tpm
  fi
  # Who tests gets in over the network with a key of this PC only. It goes into
  # the start line of the copy that starts here, so the image knows nothing of it.
  for k in key host; do [ -e $k ] || ssh-keygen -q -t ed25519 -N "" -C "" -f $k; done
  cat >test.service <<U
[Service]
RuntimeDirectory=sshd
LoadCredential=k
LoadCredential=h
ExecStart=/usr/sbin/sshd -De -p2200 -f/dev/null -h%d/h -oAuthorizedKeysFile=%d/k -oStrictModes=no -oPermitRootLogin=yes -oUsePAM=yes
U
  printf "[Unit]\nWants=test.service\n" >test.conf
  secret() { echo -n " systemd.set_credential_binary=$1:$(base64 -w0 $2)"; }
  extra="$(secret systemd.extra-unit.test.service test.service)$(secret systemd.unit-dropin.multi-user.target test.conf)$(secret k key.pub)$(secret h host)"
  [ -z "$debug" ] || extra="$extra systemd.journald.forward_to_console=1 loglevel=7 ${EXTRA:-}"
  disk=drive1.img; [ $from = drive ] || disk=stick.img
  at=$disk@@$(/usr/sbin/sfdisk -J $disk | python3 -c "import json,sys; p=json.load(sys.stdin)[\"partitiontable\"][\"partitions\"]; print(([q for q in p if q.get(\"name\")==\"larkspur-start\"] or p)[0][\"start\"]*512)")
  # All of them: an update brings one more, and so does recovery.
  mdir -b -i $at ::/loader/entries | while IFS= read -r entry; do
    rm -f entry.conf; mcopy -n -i $at "$entry" entry.conf
    sed -i "s| systemd.set_credential_binary.*||" entry.conf
    while IFS= read -r line; do case $line in options*) line="$line$extra" ;; esac; printf "%s\n" "$line"; done <entry.conf >entry.new
    mcopy -o -i $at entry.new "$entry"; rm entry.conf entry.new
  done
  "$@" -accel tcg,thread=multi,tb-size=1024 -cpu max -smp 6 -m 4G \
    -drive if=pflash,format=raw,unit=0,readonly=on,file=$code -drive if=pflash,format=raw,unit=1,file=vars.fd \
    -display none -device usb-tablet -device usb-kbd -device virtio-rng-pci \
    -netdev user,id=n,hostfwd=tcp:127.0.0.1:2224-:2200 -device virtio-net-pci,netdev=n \
    -serial file:serial.log -monitor unix:monitor,server,nowait -daemonize -pidfile pid
  echo started' </dev/null ;;
run) shift; "$vm/ssh.sh" "cd ~/$arch/os/pc && ssh -q -i key -p 2224 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=30 root@127.0.0.1 $(printf %q "$*")" ;;
shot) say shot; "$vm/ssh.sh" "cat ~/$arch/os/pc/screen.png" </dev/null >"$2" ;;
type|key) say "$@" ;;
log) "$vm/ssh.sh" "tail -n ${2:-40} ~/$arch/os/pc/serial.log" </dev/null ;;
stop) "$vm/ssh.sh" "cd ~/$arch/os/pc && p=\$(cat pid) && kill \$p; while kill -0 \$p 2>/dev/null; do sleep 0.2; done" </dev/null ;;
wipe) "$vm/ssh.sh" "cd ~/$arch/os/pc && rm -rf drive?.img stick.img keys.img vars.fd chip" </dev/null ;;
*) echo "unknown: $1"; exit 2 ;;
esac
