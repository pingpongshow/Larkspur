#!/bin/bash
# Puts the current source on a PC that runs the test system, over the network.
# Run on the build host. HOST as for connect.sh. The PC forgets it when it restarts;
# for that, write a new stick.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"
"$vm/sync.sh"
[ -n "${SKIP_BUILD:-}" ] || "$vm/ssh.sh" 'bash larkspur/image/x86-64/build.sh' </dev/null
"$vm/ssh.sh" 'bash larkspur/image/usb/package.sh ~/x86-64/package x86-64' </dev/null
"$vm/ssh.sh" 'cat ~/x86-64/package/larkspur_*.deb' </dev/null | "$here/connect.sh" ssh 'cat >/tmp/larkspur.deb'
COPYFILE_DISABLE=1 tar --no-xattrs -C "$here/../.." -c tests | "$here/connect.sh" ssh 'sudo tar -C /usr/lib/larkspur -x --no-same-owner'
"$here/connect.sh" ssh 'export DEBIAN_FRONTEND=noninteractive
  sudo dpkg --unpack /tmp/larkspur.deb >/dev/null
  # The stick has no package tools to fetch what is missing, so name it.
  sudo dpkg --configure larkspur 2>&1 | grep "depends on" || true
  rm /tmp/larkspur.deb; sudo systemctl restart larkspur; sleep 3; systemctl is-active larkspur; dpkg-query -W larkspur' </dev/null
