#!/bin/bash
# Installs the compilers, libraries and test apps in the VM. Once, after create.sh.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
for step in provision toolchains test-apps; do echo "== $step"; "$here/ssh.sh" 'bash -s' < "$here/../dev-vm/$step.sh"; done
# The login session needs a fresh start to find the D-Bus that was just installed.
"$here/stop.sh"; "$here/start.sh"
