#!/bin/bash
# Installs with encryption in the emulated PC, and opens the disk in every way. Run on
# the build host, after build.sh. It wipes the virtual drives of pc.sh, and takes half an hour.
#   test-unlock.sh [arm64|x86-64] [chip] PICTURES
# With `chip` the PC has a security chip and the password is short (x86-64 only:
# Debian's kernel for arm64 has no driver for the emulated one).
set -uo pipefail
export ARCH=arm64; chip=
while [ $# -gt 1 ]; do case $1 in x86-64|arm64) ARCH=$1 ;; chip) chip=1 ;; esac; shift; done
out=$1; mkdir -p "$out"; here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"; pc="$here/pc.sh"; failed=0
[ -z "$chip" ] || export CHIP=1
w() { perl -e "select undef,undef,undef,$1"; }
check() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1: $2"; failed=1; fi; }
up() { for _ in $(seq "${1:-30}"); do "$pc" run true 2>/dev/null && return; w 6; done; return 1; }
enter() { "$pc" type "$1"; "$pc" key ret; }
with() { up; check "$1" "$("$pc" run 'cat /run/larkspur-opened-with' 2>/dev/null)" "$2"; }
# What the start picture asked with, each once.
asked() { "$pc" run 'journalctl -b -o cat | sed -n "s/^asks: //p" | uniq | paste -sd" "' 2>/dev/null; }
off() { "$pc" run 'systemctl poweroff' 2>/dev/null; w 15; "$pc" stop 2>/dev/null; }
password="test password"; [ -z "$chip" ] || password=lark42
recovery=$(printf 'cbdefghi-%.0s' 1 2 3 4 5 6 7 8); recovery=${recovery%-}

"$pc" stop 2>/dev/null; "$pc" wipe; KEYS=1 "$pc" start stick; up || { echo "The stick does not start."; exit 1; }
w 20; "$pc" shot "$out/0-stick.png"
"$vm/ssh.sh" "cd ~/$ARCH/os/pc; chip=$chip;"' s="ssh -q -i key -p 2224 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@127.0.0.1"; tool=/usr/lib/larkspur/bin/larkspur-install
$s $tool --list >disks.json
drive=$(python3 -c "import json; print(next(p[\"path\"]+\",\"+d[\"serial\"]+\"/\"+p[\"id\"] for d in json.load(open(\"disks.json\")) for p in d[\"parts\"] if p[\"label\"]==\"HOLIDAY\"))")
disk=/dev/$($s lsblk -dno NAME,SERIAL | awk "\$2 == \"DRIVE1\" { print \$1 }") # They are found in any order.
print=$($s $tool --disks | grep -A1 "^$disk" | sed -n "s/^.*fingerprint: //p")
python3 ~/larkspur/tests/install_order.py $disk "$print" ${chip:+chip} "drive=$drive" | $s $tool | tail -n2 | cut -c1-600
$s "cryptsetup luksDump --dump-json-metadata \$(blkid -t TYPE=crypto_LUKS -o device | head -n1)" | python3 -c "import json,sys; d=json.load(sys.stdin); print(\"kept in the header:\", sorted(t[\"type\"] for t in d[\"tokens\"].values()), len(d[\"keyslots\"]), \"keys\")"
mdir -/ -b -i keys.img@@1M ::/' </dev/null
off

"$pc" start drive; w 60; "$pc" shot "$out/1-asks.png"; enter wrongone; w 15; "$pc" shot "$out/2-wrong.png"; enter "$password"; with "the password opens it" password
check "a wrong one was told" "$(asked)" "password wrong"
w 80; "$pc" shot "$out/3-desktop.png"; check "nothing failed" "$("$pc" run 'systemctl --failed --no-legend')" ""; check "and the user is logged in" "$("$pc" run 'loginctl list-sessions --no-legend | grep -q " sam " && echo yes')" yes
off
KEYS=1 "$pc" start drive; with "the recovery drive opens it without a question" recovery-drive; off
if [ -n "$chip" ]; then
  "$pc" start drive; w 60; for n in $(seq 40); do enter "nope$n"; w 4; done; w 10; "$pc" shot "$out/4-locked.png"; enter "$password"; w 15; "$pc" shot "$out/5-still-locked.png"
  check "guessing is stopped, for the right password too" "$(up 4 && echo open)" ""
  enter "${recovery//-/}"; with "the recovery key still opens it, without dashes" recovery-key; check "and it was told why" "$(asked)" "password wrong locked"; off
  "$vm/ssh.sh" "rm -rf ~/$ARCH/os/pc/chip" </dev/null; "$pc" start drive; w 60; enter "$password"; w 20; "$pc" shot "$out/6-other-chip.png"
else "$pc" start drive; w 60; fi
enter "cbdefghj${recovery#cbdefghi}"; w 15; "$pc" shot "$out/7-wrong-key.png"; enter "$recovery"; with "the recovery key opens it" recovery-key
[ -z "$chip" ] || check "another chip was told" "$(asked)" "password no-chip wrong-key"
w 80; "$pc" shot "$out/8-desktop.png"; off
[ $failed = 0 ] && echo "ALL PASSED" || echo "SOMETHING FAILED"
exit $failed
