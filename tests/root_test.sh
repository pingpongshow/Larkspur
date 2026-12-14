#!/bin/bash
# Accounts that a newer version of the system brings along, in larkspur-root. Runs anywhere with bash 4.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); t=$(mktemp -d); trap 'rm -rf "$t"' EXIT; failed=0
root=$t/root own=$t/own changes=$t/changes; mkdir -p $root/etc $own/etc $changes/changed
printf 'root:x:0:0:root:/root:/bin/bash\nold:x:990:990::/:/x\nsam:x:1000:1000:Sam,,,:/home/sam:/bin/bash\n' >$root/etc/passwd; printf 'root:x:0:0:root:/root:/bin/bash\nnew:x:991:991:New one:/:/x\nother:x:990:989::/:/x\n' >$own/etc/passwd
printf 'root:!::0\nsam:hash:::\n' >$root/etc/shadow; printf 'root:*::0\nnew:!:::\n' >$own/etc/shadow; : >$changes/changed/passwd; : >$changes/changed/shadow
eval "$(sed -n '/^add() {/,/^}/p' "$here/image/os/mkosi.images/initrd/mkosi.extra/usr/lib/larkspur/larkspur-root")"
for f in passwd shadow group; do add $f; done
check() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1: $2"; failed=1; fi; }
check "new ones are added, and nobody gets the number of somebody else" "$(tail -n2 $root/etc/passwd | paste -sd' ')" "new:x:991:991:New one:/:/x other:x:999:989::/:/x"
check "what was there stays" "$(head -n3 $root/etc/passwd | cut -d: -f1 | paste -sd' ')" "root old sam"
check "passwords stay" "$(paste -sd' ' $root/etc/shadow)" "root:!::0 sam:hash::: new:!:::"
for f in passwd shadow; do add $f; done; check "a second time changes nothing" "$(wc -l <$root/etc/passwd | tr -d ' ')" 5
exit $failed
