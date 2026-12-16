# Sourced by the scripts here: how to reach the VM. It is the arm64 one on this build host,
# unless VM_DIR names a folder with a vm.conf for another, as ../x86-vm does.
VM_DIR=${VM_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
VM_SSH="ssh -q -i $VM_DIR/.local/id_ed25519 -p 2222 -o UserKnownHostsFile=$VM_DIR/.local/known_hosts"
[ ! -e "$VM_DIR/vm.conf" ] || . "$VM_DIR/vm.conf"
