#!/bin/bash
# (Re)start the window server on the VM's screen. Args: command to launch in it.
# LARKSPUR_* and XKB_* variables are passed on, for example
#   LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 LARKSPUR_INPUT_METHOD=fcitx5
here="$(cd "$(dirname "$0")" && pwd)"
cmd=$(printf %q "${1:-}")
vars=""; for v in $(compgen -e | grep -E '^((LARKSPUR|XKB)_|DBUS_SYSTEM_BUS_ADDRESS$)'); do vars+=" -E $(printf %q "$v=${!v}")"; done
"$here/ssh.sh" "systemctl --user stop larkspur 2>/dev/null; systemctl --user reset-failed larkspur 2>/dev/null
systemd-run --user --quiet --unit=larkspur -E LARKSPUR_DEBUG=1 -E LIBSEAT_BACKEND=seatd -E RUST_BACKTRACE=1 -E PATH=/opt/larkspur/bin:\$PATH $vars \
  \$HOME/larkspur/server/target/debug/larkspur-server $cmd
sleep 2; journalctl --user -u larkspur -n 20 --no-pager -o cat --since -3s"
