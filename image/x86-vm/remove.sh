#!/bin/bash
# Removes the VM and everything else we put on the server: remove.sh --yes
set -euo pipefail
cd "$(dirname "$0")"; export VM_DIR=$PWD; . ../dev-vm/vm.sh
[ "${1:-}" = --yes ] || { echo "This deletes $VM_HOST:$VM_ROOT with the VM $VM_NAME. To go on: $0 --yes"; exit 1; }
./stop.sh
# The log is the one thing libvirt writes elsewhere, in memory.
on_host "rm -rf --one-file-system $VM_ROOT; rm -f /var/log/libvirt/qemu/$VM_NAME.log"
rm -rf .local
echo "Removed"
