#!/bin/bash
# Copy the source tree into the dev VM (build output stays in the VM).
here="$(cd "$(dirname "$0")" && pwd)"; . "$here/vm.sh"
rsync -a --delete --exclude target --exclude .build --exclude .git --exclude .local \
  --exclude-from "$here/../../.git/info/exclude" \
  -e "$VM_SSH" \
  "$here/../../" dev@127.0.0.1:larkspur/
