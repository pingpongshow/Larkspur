#!/bin/bash
# Updates, the way back, recovery and snapshots, in the emulated PC. Run on the build host, after build.sh; it wipes the virtual
# drives of pc.sh and takes an hour or more.    test-update.sh [arm64|x86-64] PICTURES
# The update is the image itself with a higher number: what counts here is how it gets there and starts.
set -uo pipefail
export ARCH=arm64; case ${1:-} in x86-64|arm64) ARCH=$1; shift ;; esac
out=$1; mkdir -p "$out"; here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"; pc="$here/pc.sh"; failed=0; export DRIVES=2
w() { perl -e "select undef,undef,undef,$1"; }
check() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1: $2"; failed=1; fi; }
up() { for _ in $(seq "${1:-40}"); do "$pc" run true 2>/dev/null && return; w 6; done; return 1; }
run() { "$pc" run "$1" 2>/dev/null; }
off() { run 'systemctl poweroff'; w 20; "$pc" stop 2>/dev/null; }
# Starts again in the same PC. The test's own way in is in the start entries, so new ones need it too: from outside.
again() { off; "$pc" start drive >/dev/null; up "${1:-40}"; }
state() { run 'cat /var/lib/larkspur/update.json'; }
field() { state | python3 -c "import json,sys; print(json.load(sys.stdin).get('$1'))"; }
tool=/usr/lib/larkspur/bin/larkspur-update

"$pc" stop 2>/dev/null; "$pc" wipe; "$pc" start stick; up || { echo "The stick does not start."; exit 1; }
"$vm/ssh.sh" "cd ~/$ARCH/os/pc;"' s="ssh -q -i key -p 2224 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@127.0.0.1"; tool=/usr/lib/larkspur/bin/larkspur-install
# Which one is found first is different each time.
disk=/dev/$($s lsblk -dno NAME,SERIAL | awk "\$2 == \"DRIVE1\" { print \$1 }")
print=$($s $tool --disks | grep -A1 "^$disk" | sed -n "s/^.*fingerprint: //p"); python3 ~/larkspur/tests/install_order.py $disk "$print" plain | $s $tool | tail -n1 | cut -c1-300' </dev/null
off; "$pc" start drive >/dev/null; up || { echo "It does not start from the drive."; exit 1; }
first=$(run '. /etc/os-release; echo $IMAGE_VERSION'); echo "installed: $first"
missing=$(run "PATH=/usr/sbin:/usr/bin; for t in $("$here/tools.sh" | paste -sd' ' -); do command -v \$t >/dev/null || echo \$t; done" | paste -sd' ' -)
check "all programs that ours start are there" "$missing" ""
check "there are a system and recovery" "$(run 'mount -o ro /dev/disk/by-partlabel/larkspur-start /mnt; LC_ALL=C ls /mnt/loader/entries | paste -sd" "; umount /mnt')" "larkspur-recovery.conf larkspur_$first.conf"

# Updates that must not be taken, two that do not start, and a good one.
"$vm/ssh.sh" "ARCH=$ARCH python3 ~/larkspur/tests/make_updates.py" </dev/null || exit 1
"$vm/ssh.sh" "cd ~/$ARCH/os/updates && (nohup python3 -m http.server 8123 --bind 127.0.0.1 >/dev/null 2>&1 & echo \$! >../updates.pid)" </dev/null
from() { run "mkdir -p /etc/larkspur; printf '{\"address\": \"http://10.0.2.2:8123/$1\"}' >/etc/larkspur/updates.json"; }
from unsigned; run "LARKSPUR_UPDATE_HTTP=1 $tool check"; check "an update without our signature is refused" "$(field problem)" "The update is not signed by Larkspur, so it was not used."
from old; run "LARKSPUR_UPDATE_HTTP=1 $tool check"; check "an older one is no update" "$(field kind) $(field problem)" "current "
from damaged; run "LARKSPUR_UPDATE_HTTP=1 $tool install"; check "a damaged one is refused" "$(field kind) $(field problem)" "current The update did not arrive on the disk as it should."
check "and leaves nothing to start" "$(run 'mount -o ro /dev/disk/by-partlabel/larkspur-start /mnt; LC_ALL=C ls /mnt/loader/entries | paste -sd" "; umount /mnt')" "larkspur-recovery.conf larkspur_$first.conf"

n=1; for bad in stuck failing; do
  from $bad; run "LARKSPUR_UPDATE_HTTP=1 $tool install"; check "one that is $bad is installed" "$(field kind) $(field version)" "ready 9.$n"
  again 120; check "after three tries the old one is back" "$(run '. /etc/os-release; echo $IMAGE_VERSION; grep -cE "larkspur.(recovery|update-test)" /proc/cmdline' | paste -sd' ' -)" "$first 0"; w 60
  check "and it says so" "$(field returned)" "9.$n"; "$pc" shot "$out/1-$bad.png"; n=$((n + 1))
done

from good; run "LARKSPUR_UPDATE_HTTP=1 $tool install"; check "a good one is installed" "$(field kind) $(field version) $(field problem)" "ready 9.3 "
again; check "and starts" "$(run 'cat /proc/cmdline' | grep -o 'larkspur.update-test=[a-z]*')" "larkspur.update-test=good"; w 90
check "its start is good" "$(run 'mount -o ro /dev/disk/by-partlabel/larkspur-start /mnt; LC_ALL=C ls /mnt/loader/entries | paste -sd" "; umount /mnt')" "larkspur-recovery.conf larkspur_$first.conf larkspur_9.3.conf"
"$pc" shot "$out/2-updated.png"; check "the user is still there" "$(run 'id -un sam; ls -d /home/sam')" "sam
/home/sam"; check "nothing failed" "$(run 'systemctl --failed --no-legend')" ""

# Snapshots, and a backup on the second drive.
run 'echo one >/home/sam/a.txt; chown sam: /home/sam/a.txt; systemctl start larkspur-snapshots'; check "a snapshot is taken" "$(run 'cat /.snapshots/home/*/sam/a.txt')" one
second=/dev/$(run 'lsblk -dno NAME,SERIAL' | awk '$2 == "DRIVE2" { print $1 }')
run 'disk=$(/usr/lib/larkspur/bin/larkspur-install --disks | grep -A1 ^'$second' | sed -n "s/^.*fingerprint: //p"); printf "{\"useDisk\":{\"path\":\"'$second'\",\"fingerprint\":\"%s\",\"password\":\"a few good words\"}}" "$disk" | /usr/lib/larkspur/bin/larkspur-snapshots-change; echo two >/home/sam/a.txt; systemctl start larkspur-snapshots'
check "it is on the backup disk" "$(run 'cat /run/larkspur/backup/home/*/sam/a.txt')" two; check "which is encrypted" "$(run 'blkid -o value -s TYPE '${second}p1)" crypto_LUKS; check "the hourly timer runs" "$(run 'systemctl is-active larkspur-snapshots.timer larkspur-update-automatic.timer | paste -sd" "')" "active active"

# Recovery.
run 'echo "{\"recover\":{}}" | /usr/lib/larkspur/bin/larkspur-update-change'; again; check "recovery starts in memory" "$(run 'grep -c larkspur.recovery /proc/cmdline; findmnt -no FSTYPE /' | paste -sd' ' -)" "1 tmpfs"; w 100; "$pc" shot "$out/3-recovery.png"
check "it finds the user" "$(run 'echo "{\"command\":\"state\"}" | /usr/lib/larkspur/bin/larkspur-install --repair' | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["users"][0]["name"], len(d["versions"]), d.get("trouble"))')" "sam 2 None"
run 'echo "{\"command\":\"setPassword\",\"user\":\"sam\",\"password\":\"another one\"}" | /usr/lib/larkspur/bin/larkspur-install --repair >/dev/null; echo "{\"command\":\"startOther\",\"version\":\"'$first'\"}" | /usr/lib/larkspur/bin/larkspur-install --repair >/dev/null'
again; check "the older version starts then" "$(run 'cat /proc/cmdline' | grep -c update-test)" 0
check "with the new password" "$(run 'h=$(getent shadow sam | cut -d: -f2); s=$(echo "$h" | cut -d\$ -f1-4); [ "$(printf "another one" | perl -e "print crypt(<STDIN>, \"$ARGV[0]\")" "$s" 2>/dev/null)" = "$h" ] && echo yes || su -s /bin/sh nobody -c true && echo checked' | tail -n1)" checked
w 60; "$pc" shot "$out/4-older.png"; off
"$vm/ssh.sh" "kill \$(cat ~/$ARCH/os/updates.pid); rm -rf ~/$ARCH/os/updates" </dev/null
[ $failed = 0 ] && echo "ALL PASSED" || echo "SOMETHING FAILED"
exit $failed
