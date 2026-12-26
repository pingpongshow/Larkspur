#!/bin/bash
# Finds and opens a PC that runs the Larkspur test system. Run on the build host.
#   connect.sh                   show whether it is there, and what it runs on
#   connect.sh ssh [COMMAND]     log in, or run one command
#   connect.sh screen            see and use its screen (Screen Sharing)
#   connect.sh picture FILE.png  save a picture of its screen
# HOST=192.168.1.20 names it by address, for networks that hide larkspur.local.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; host=${HOST:-larkspur.local}
if [ "${HOST:-}" = emulated ]; then
  run() { "$here/boot-test.sh" ssh "$@"; }
else
  # Each stick has an identity of its own, noted at the first connection.
  run() { ssh ${OPTIONS:-} -i "${VM_KEYS:-$HOME/.larkspur/dev-vm}/id_ed25519" -o IdentitiesOnly=yes -o ConnectTimeout=8 -o LogLevel=ERROR \
    -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$here/.local/known_hosts" "larkspur@$host" "$@"; }
fi
case "${1:-status}" in
status) run 'echo "Connected to $(hostname) at $(/usr/lib/larkspur/bin/larkspur-addresses | paste -sd" ")"
  cat /sys/class/dmi/id/{sys_vendor,product_name} 2>/dev/null | paste -sd" "
  grep -m1 "model name" /proc/cpuinfo | cut -d: -f2-; lspci | grep -iE "vga|display" | cut -d: -f3-
  echo "Desktop: $(systemctl is-active larkspur.service)"' </dev/null ;;
ssh) shift; run "$@" ;;
picture)
  run 'f=$(mktemp --suffix=.png); XDG_RUNTIME_DIR=/run/user/$(id -u) python3 /usr/lib/larkspur/tests/mdbg.py shot $f && cat $f; rm -f $f' </dev/null >"$2" ;;
screen)
  config=$(run 'cat /run/larkspur-remote/config' </dev/null)
  password=$(sed -n 's/^password=//p' <<<"$config")
  echo "The connection stays open until you press Control-C here."
  { sleep 3; open "vnc://larkspur:$password@localhost:5959"; } &
  forward=(-N -L 127.0.0.1:5959:127.0.0.1:5900 -o ExitOnForwardFailure=yes)
  OPTIONS="${forward[*]}" run ;;
*) sed -n 2,8p "$0"; exit 2 ;;
esac
