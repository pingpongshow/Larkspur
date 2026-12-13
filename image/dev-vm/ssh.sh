#!/bin/bash
# Run a command in (or log in to) the dev VM.
. "$(dirname "$0")/vm.sh"
exec $VM_SSH -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 dev@127.0.0.1 "$@"
