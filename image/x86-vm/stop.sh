#!/bin/bash
# Shuts the VM down. Its disk stays; start.sh starts it again.
set -euo pipefail
cd "$(dirname "$0")"; export VM_DIR=$PWD; . ../dev-vm/vm.sh
running() { on_host "virsh domstate $VM_NAME" >/dev/null 2>&1; }
running || { echo "$VM_NAME is not running"; exit; }
on_host "virsh -q shutdown $VM_NAME"
for _ in $(seq 30); do running || { echo "$VM_NAME has stopped"; exit; }; sleep 2; done
echo "It does not react; switching it off"
on_host "virsh -q destroy $VM_NAME"
