#!/bin/bash
# ../dev-vm/swift.sh, for the x86-64 VM.
here="$(cd "$(dirname "$0")" && pwd)"
VM_DIR="$here" exec "$here/../dev-vm/swift.sh" "$@"
