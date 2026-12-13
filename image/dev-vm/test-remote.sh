#!/bin/bash
# Run the remote desktop test. Arguments and variables as for test.sh.
here="$(cd "$(dirname "$0")" && pwd)"
"$here/sync.sh"; "$here/ssh.sh" 'bash larkspur/image/session/larkspur-remote-setup ~/.local/share/larkspur-test/remote' </dev/null
LARKSPUR_REMOTE_DESKTOP='wayvnc --render-cursor --config=$HOME/.local/share/larkspur-test/remote/config' "$here/test.sh" remote_test "$@"
