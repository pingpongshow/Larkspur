#!/bin/bash
# Build, then run the end-to-end test in a fresh session.
#   test.sh [TEST] [LABEL]   TEST is a file in tests/, by default session_test
# LOAD=1 keeps every CPU busy meanwhile. SKIP_BUILD=1 uses the last build.
# Variables for run-server.sh work here too. LARKSPUR_SOFTWARE=1 tests drawing without a GPU.
# One test at a time: they share the screen of the VM. Others wait their turn.
[ -n "$LARKSPUR_TEST_LOCKED" ] || exec env LARKSPUR_TEST_LOCKED=1 lockf -t 7200 /tmp/larkspur-vm-test.lock "$0" "$@"
here="$(cd "$(dirname "$0")" && pwd)"; . "$here/vm.sh"; test=${1:-session_test}; out="$VM_DIR/.local/shots/${2:-$test}"; mkdir -p "$out"
if [ -z "$SKIP_BUILD" ]; then
  log=$("$here/build.sh") || { echo "$log" | tail -40; echo "BUILD FAILED, nothing was tested"; exit 1; }
fi
# SHELL_BAR=1 shows the menu bar and the Dock, with settings and a trash of their own.
# DOC_DOCK=1 fills that Dock with our own apps, for pictures in the documentation; DOC_SHOTS=1 keeps
# where the windows were beside each picture (image/dev-vm/doc-shots.sh).
if [ -n "$SHELL_BAR" ]; then
  export LARKSPUR_CONFIG=/tmp/shell/config/larkspur LARKSPUR_POWER=/tmp/shell/power
  export LARKSPUR_SHELL='env XDG_CONFIG_HOME=/tmp/shell/config XDG_DATA_HOME=/tmp/shell/data $HOME/larkspur/shell/.build/release/larkspur-shell'
  "$here/ssh.sh" 'rm -rf /tmp/shell; mkdir -p /tmp/shell/config/larkspur /tmp/shell/data; '"${DOC_DOCK:+DOC_DOCK=1}"' python3 larkspur/tests/apps/shell_setup.py'
  # SHELL_ENV adds variables for the shell, such as WAYLAND_DEBUG=1.
  LARKSPUR_SHELL="env $SHELL_ENV ${LARKSPUR_SHELL#env }"
  # STATUS=1 gives the shell a pretended computer with Wi-Fi, Bluetooth, a battery and so on.
  if [ -n "$STATUS" ]; then
    "$here/ssh.sh" 'bash larkspur/tests/apps/status_setup.sh' || exit 1
    LARKSPUR_SHELL="env DBUS_SYSTEM_BUS_ADDRESS=unix:path=/tmp/shell/system-bus LARKSPUR_BACKLIGHT=/tmp/shell/backlight LARKSPUR_LEDS=/tmp/shell/leds LARKSPUR_WEATHER=http://127.0.0.1:8765 ${LARKSPUR_SHELL#env }"
  fi
fi
# FILES=1 starts Files with a home folder for testing. FILES_CONFIG=/tmp/shell/config
# has it share its settings with the shell, as it does in a real session.
if [ -n "$FILES" ]; then
  "$here/ssh.sh" 'python3 larkspur/tests/apps/files_setup.py'
  APP="exec env HOME=/tmp/files-home CFFIXED_USER_HOME=/tmp/files-home XDG_CONFIG_HOME=${FILES_CONFIG:-/tmp/files-home/.config} XDG_DATA_HOME=/tmp/shell/data \$HOME/larkspur/apps/Files/.build/release/Files /tmp/files-home/Documents"
fi
# DESKTOP=1 shows the files of that home folder on the desktop.
if [ -n "$DESKTOP" ]; then
  [ -n "$FILES" ] || "$here/ssh.sh" 'python3 larkspur/tests/apps/files_setup.py'
  "$here/ssh.sh" 'rm -f /tmp/Desktop.log; python3 larkspur/tests/apps/desktop_setup.py'
  export LARKSPUR_DESKTOP='env SWIFT_BACKTRACE=enable=yes,color=no,interactive=no HOME=/tmp/files-home CFFIXED_USER_HOME=/tmp/files-home XDG_CONFIG_HOME=/tmp/files-home/.config XDG_DATA_HOME=/tmp/shell/data $HOME/larkspur/apps/Files/.build/release/Files --desktop >>/tmp/Desktop.log 2>&1'
fi
# TERMINAL=1 starts our Terminal with a home folder for testing. ARGS are for it.
if [ -n "$TERMINAL" ]; then
  "$here/ssh.sh" 'rm -rf /tmp/terminal-home; mkdir -p /tmp/terminal-home/{Documents,Downloads} /tmp/terminal-home/Work/"My Project"; cd /tmp/terminal-home; echo "export PS1=\"\\\$ \" HISTFILE=" >.bash_profile; echo hello >Documents/note.txt'
  APP="env SWIFT_BACKTRACE=enable=yes,color=no,interactive=no HOME=/tmp/terminal-home CFFIXED_USER_HOME=/tmp/terminal-home XDG_CONFIG_HOME=/tmp/terminal-home/.config \$HOME/larkspur/apps/Terminal/.build/release/Terminal $ARGS; echo \"ended: \$?\""
fi
# EDITOR_HOME=1 starts our Text Editor with a home folder for testing.
if [ -n "$EDITOR_HOME" ]; then
  "$here/ssh.sh" 'python3 larkspur/tests/apps/editor_setup.py'
  APP="env SWIFT_BACKTRACE=enable=yes,color=no,interactive=no HOME=/tmp/editor-home CFFIXED_USER_HOME=/tmp/editor-home XDG_CONFIG_HOME=/tmp/editor-home/.config XDG_STATE_HOME=/tmp/editor-home/.local/state \$HOME/larkspur/apps/TextEditor/.build/release/TextEditor $ARGS; echo \"ended: \$?\""
fi
# PREVIEW_HOME=1 starts Preview with a home folder for testing. ARGS are the files to open.
if [ -n "$PREVIEW_HOME" ]; then
  "$here/ssh.sh" 'python3 larkspur/tests/apps/preview_setup.py'
  APP="cd /tmp/preview-home; env SWIFT_BACKTRACE=enable=yes,color=no,interactive=no HOME=/tmp/preview-home CFFIXED_USER_HOME=/tmp/preview-home XDG_CONFIG_HOME=/tmp/preview-home/.config \$HOME/larkspur/apps/Preview/.build/release/Preview $ARGS; echo \"ended: \$?\""
fi
# CAPTURE=1 has the program for pictures of the screen, with the home folder that Preview uses.
if [ -n "$CAPTURE" ]; then
  export LARKSPUR_SCREENSHOT='env SWIFT_BACKTRACE=enable=yes,color=no,interactive=no HOME=/tmp/preview-home CFFIXED_USER_HOME=/tmp/preview-home XDG_CONFIG_HOME=/tmp/preview-home/.config $HOME/larkspur/apps/Screenshot/.build/release/Screenshot >>/tmp/Screenshot.log 2>&1'
  "$here/ssh.sh" 'rm -f /tmp/Screenshot.log; mkdir -p /tmp/preview-home/Desktop'
fi
"$here/run-server.sh" "( ${APP:-LARKSPUR_KIT_STATS=1 exec \$HOME/larkspur/apps/Hello/.build/release/Hello} ) >/tmp/hello.log 2>&1" >/dev/null
"$here/ssh.sh" "mkdir -p /tmp/shots && rm -f /tmp/shots/*.png /tmp/shots/*.json; ${DOC_SHOTS:+DOC_SHOTS=1} ${LARKSPUR_SOFTWARE:+EXPECT=software} ${LAYOUT:+LAYOUT=$LAYOUT} ${APP_KIND:+APP_KIND=$APP_KIND} ${COST:+COST=$COST} ${LARKSPUR_APPEARANCE:+LARKSPUR_APPEARANCE=$LARKSPUR_APPEARANCE} ${LOAD:+bash larkspur/tests/under_load.sh} python3 larkspur/tests/$test.py /tmp/shots"; status=$?
"$here/ssh.sh" 'tail -3 /tmp/hello.log | grep "app draw"; journalctl --user -u larkspur --no-pager -o cat --since -120s | grep -E "ERROR|panic" | grep -v "restore previous state" | tail -5; systemctl --user show larkspur -p Result'
rsync -a --delete -e "$VM_SSH" dev@127.0.0.1:/tmp/shots/ "$out/"
exit $status
