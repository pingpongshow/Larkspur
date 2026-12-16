#!/bin/bash
# Installs next to another system in the emulated PC, then again in place of the first
# Larkspur. Only that may go. Run on the build host, after build.sh. It wipes the virtual drives of pc.sh.
#   test-replace.sh [arm64|x86-64]
set -uo pipefail
export ARCH=${1:-arm64} SIZE=80G; here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"; pc="$here/pc.sh"; failed=0
w() { perl -e "select undef,undef,undef,$1"; }
check() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1: $2"; failed=1; fi; }
up() { for _ in $(seq 40); do "$pc" run true 2>/dev/null && return; w 6; done; return 1; }
run() { "$pc" run "$1" 2>/dev/null; }
off() { run 'systemctl poweroff'; w 15; "$pc" stop 2>/dev/null; }
find_disk='disk=/dev/$(lsblk -dno NAME,SERIAL | awk "\$2 == \"DRIVE1\" { print \$1 }"); PATH=$PATH:/usr/sbin;'
# Where the other one lies, and all it holds.
other() { run "$find_disk"' udevadm settle; p=$(blkid -c /dev/null -t LABEL=OTHER -o device); lsblk -bno START,SIZE,PARTUUID $p | xargs; sha256sum <$p; mount -o ro ${disk}p1 /mnt && cat /mnt/EFI/other/start.efi; umount /mnt'; }
# The parts of the system are named after their content; those for the start and the data are new each time.
ours() { run "$find_disk"' lsblk -no PARTLABEL,PARTUUID $disk | grep -E "^larkspur(-start)? " | sort'; }
started() { up || { "$pc" shot "/tmp/larkspur-replace-$1.png"; echo "(picture: /tmp/larkspur-replace-$1.png)"; }; }
install() {
  "$vm/ssh.sh" "cd ~/$ARCH/os/pc; how=$1;"' s="ssh -q -i key -p 2224 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@127.0.0.1"; tool=/usr/lib/larkspur/bin/larkspur-install
  disk=/dev/$($s lsblk -dno NAME,SERIAL | awk "\$2 == \"DRIVE1\" { print \$1 }")
  print=$($s $tool --disks | grep -A1 "^$disk" | sed -n "s/^.*fingerprint: //p"); python3 ~/larkspur/tests/install_order.py $disk "$print" plain $how | $s $tool | tail -n1 | cut -c1-300' </dev/null | tee /dev/stderr | grep -q '"isDone":true' || { echo "FAIL  It was not installed."; "$pc" stop; exit 1; }
}

"$pc" stop 2>/dev/null; "$pc" wipe; "$pc" start stick; up || { echo "The stick does not start."; exit 1; }
w 20  # Until it has found all its drives.
run "$find_disk"' printf "label: gpt\nsize=512M, type=U, name=start\nsize=6G, type=L, name=other\n" | sfdisk -q $disk; udevadm settle; mkfs.vfat -F32 -n START ${disk}p1 >/dev/null; mount ${disk}p1 /mnt; mkdir -p /mnt/EFI/other; echo starts the other one >/mnt/EFI/other/start.efi; umount /mnt; mkfs.ext4 -q -L OTHER ${disk}p2; mount ${disk}p2 /mnt; head -c 50M /dev/urandom >/mnt/photos; sync; umount /mnt; udevadm settle'
before=$(other); [ -n "$before" ] || { echo "The other system could not be made."; exit 1; }
install free; check "the other system stays at the first one" "$(other)" "$before"; first=$(ours); off
"$pc" start drive >/dev/null; started first; check "the first starts" "$(run 'systemctl is-active larkspur; getent passwd sam | cut -d: -f1' | xargs)" "active sam"
run 'touch /home/sam/first; sync'; off
"$pc" start stick >/dev/null; up; install old; check "the other system stays at the second" "$(other)" "$before"
second=$(ours); check "a start and a data part" "$(wc -l <<<"$second" | xargs)" "2"
check "all of them new" "$(comm -12 <(sort <<<"$first") <(sort <<<"$second"))" ""; off
"$pc" start drive >/dev/null; started second; check "the second starts" "$(run 'systemctl is-active larkspur; getent passwd sam | cut -d: -f1' | xargs)" "active sam"
check "nothing of the first is left" "$(run 'ls /home/sam/first 2>/dev/null')" ""; check "the other one can be read" "$(run 'mount -o ro $(blkid -t LABEL=OTHER -o device || /usr/sbin/blkid -t LABEL=OTHER -o device) /mnt && stat -c %s /mnt/photos; umount /mnt')" "52428800"
check "no service has failed" "$(run 'systemctl --failed --no-legend')" ""; off; [ $failed = 1 ] || "$pc" wipe
[ $failed = 0 ] && echo "ALL PASSED"; exit $failed
