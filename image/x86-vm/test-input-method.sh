#!/bin/bash
# ../dev-vm/test-input-method.sh, for the x86-64 VM.
here="$(cd "$(dirname "$0")" && pwd)"
VM_DIR="$here" exec "$here/../dev-vm/test-input-method.sh" "$@"
