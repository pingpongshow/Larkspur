#!/bin/bash
# Copy the source tree into the dev VM (build output stays in the VM).
here="$(cd "$(dirname "$0")" && pwd)"
rsync -a --delete --exclude target --exclude .build --exclude .git --exclude .local \
  -e "ssh -q -i $here/.local/id_ed25519 -p 2222 -o UserKnownHostsFile=$here/.local/known_hosts" \
  "$here/../../" dev@127.0.0.1:larkspur/
