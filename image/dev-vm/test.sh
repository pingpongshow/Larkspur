#!/bin/bash
# Build, then run the end-to-end test in a fresh session.
#   test.sh [TEST] [LABEL]   TEST is a file in tests/, by default session_test
# LOAD=1 keeps every CPU busy meanwhile. SKIP_BUILD=1 uses the last build.
# Variables for run-server.sh work here too. LARKSPUR_SOFTWARE=1 tests drawing without a GPU.
here="$(cd "$(dirname "$0")" && pwd)"; test=${1:-session_test}; out="$here/.local/shots/${2:-$test}"; mkdir -p "$out"
if [ -z "$SKIP_BUILD" ]; then
  log=$("$here/build.sh") || { echo "$log" | tail -40; echo "BUILD FAILED, nothing was tested"; exit 1; }
fi
# SHELL_BAR=1 shows the menu bar.
[ -z "$SHELL_BAR" ] || export LARKSPUR_SHELL='$HOME/larkspur/shell/.build/release/larkspur-shell'
"$here/run-server.sh" "${APP:-LARKSPUR_KIT_STATS=1 exec \$HOME/larkspur/apps/Hello/.build/release/Hello} >/tmp/hello.log 2>&1" >/dev/null
"$here/ssh.sh" "mkdir -p /tmp/shots && rm -f /tmp/shots/*.png; ${LARKSPUR_SOFTWARE:+EXPECT=software} ${LAYOUT:+LAYOUT=$LAYOUT} ${APP_KIND:+APP_KIND=$APP_KIND} ${COST:+COST=$COST} ${LARKSPUR_APPEARANCE:+LARKSPUR_APPEARANCE=$LARKSPUR_APPEARANCE} ${LOAD:+bash larkspur/tests/under_load.sh} python3 larkspur/tests/$test.py /tmp/shots"; status=$?
"$here/ssh.sh" 'tail -3 /tmp/hello.log | grep "app draw"; journalctl --user -u larkspur --no-pager -o cat --since -120s | grep -E "ERROR|panic" | grep -v "restore previous state" | tail -5; systemctl --user show larkspur -p Result'
rsync -a --delete -e "ssh -q -i $here/.local/id_ed25519 -p 2222 -o UserKnownHostsFile=$here/.local/known_hosts" dev@127.0.0.1:/tmp/shots/ "$out/"
exit $status
