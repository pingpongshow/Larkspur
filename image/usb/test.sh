#!/bin/bash
# Run the end-to-end tests on a PC that runs the test system. Run on the build host.
#   test.sh [TEST]...   files in tests/, by default session_test
# HOST as for connect.sh; HOST=emulated uses the PC of boot-test.sh.
# SHELL_BAR=1 shows the menu bar, which the other tests do not expect.
# LARKSPUR_* variables reach the window server. The demo returns afterwards.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; run() { "$here/connect.sh" ssh "$@"; }
where=/usr/lib/larkspur/tests; failed=0
vars=$(env | grep '^LARKSPUR_' || true)
for test in "${@:-session_test}"; do
  page=windows
  case $test in material_test) app=Materials ;; windows_test|screens_test) app=Gallery ;;
    scrolling_test) app=Gallery page=scrolling ;; text_test) app=Gallery page=text ;;
    controls_test) app=Gallery page=controls ;; browser_test) app=Gallery page=browser ;; title_bar_test) app=foot ;; *) app=Hello ;; esac
  [ $app = foot ] || app=/usr/lib/larkspur/bin/$app
  out="$here/.local/shots/${HOST:-usb}/$test"; mkdir -p "$out"
  run "sudo mkdir -p /run/larkspur; sudo tee /run/larkspur/session.env >/dev/null; rm -rf /tmp/shots; mkdir /tmp/shots; rm -f /tmp/hello.log
    sudo systemctl restart larkspur; for _ in \$(seq 60); do [ -s /tmp/hello.log ] && break; sleep 0.5; done; sleep 2
    export XDG_RUNTIME_DIR=/run/user/\$(id -u) CONFIG=/run/larkspur-remote/config COST=${COST:-} EXPECT=${EXPECT:-}
    cd /tmp && python3 $where/$test.py /tmp/shots" <<E || failed=1
LARKSPUR_SHELL=${SHELL_BAR:+/usr/lib/larkspur/bin/larkspur-shell}
$vars
LARKSPUR_COMMAND=GALLERY=$page LARKSPUR_KIT_STATS=1 exec $app >/tmp/hello.log 2>&1
E
  run 'grep "app draw" /tmp/hello.log | tail -3; journalctl -b -t larkspur -o cat --since -300s | grep -E "ERROR|panic" | grep -v "restore previous state" | tail -5
    tar -C /tmp/shots -c .' </dev/null >"$out.tar" 2>/dev/null
  tar -C "$out" -xf "$out.tar" 2>/dev/null; rm -f "$out.tar"
done
run 'sudo rm -f /run/larkspur/session.env; sudo systemctl restart larkspur' </dev/null
exit $failed
