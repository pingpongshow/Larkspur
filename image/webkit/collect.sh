#!/bin/bash
# The images are made in the dev VM, which can build WebKit for arm64 only. This brings it
# the package for PCs from the x86 VM, where build.sh has run. Run on the build host.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; part=$(mktemp); trap 'rm -f "$part"' EXIT
name=$("$here/../x86-vm/ssh.sh" 'ls -t ~/webkit/larkspur-webkit_*_amd64.deb | head -1' </dev/null); [ -n "$name" ]
"$here/../x86-vm/ssh.sh" "cat $name" </dev/null >"$part"
"$here/../dev-vm/ssh.sh" "mkdir -p ~/webkit; rm -f ~/webkit/*_amd64.deb; cat >~/webkit/$(basename "$name")" <"$part"
[ "$(shasum -a 256 <"$part")" = "$("$here/../dev-vm/ssh.sh" "sha256sum <~/webkit/$(basename "$name")" </dev/null)" ] && basename "$name"
