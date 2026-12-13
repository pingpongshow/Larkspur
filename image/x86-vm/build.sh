#!/bin/bash
# ../dev-vm/build.sh, for the x86-64 VM.
here="$(cd "$(dirname "$0")" && pwd)"
VM_DIR="$here" exec "$here/../dev-vm/build.sh" "$@"
