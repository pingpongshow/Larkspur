# Sourced by the scripts here: how to reach the VM. It is the arm64 one on this build host,
# unless VM_DIR names a folder with a vm.conf for another, as ../x86-vm does.
VM_DIR=${VM_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
# Its key is kept outside the project, so that it stays when the project's folder goes.
VM_KEYS=${VM_KEYS:-$HOME/.larkspur/$(basename "$VM_DIR")}
VM_SSH="ssh -q -i $VM_KEYS/id_ed25519 -p 2222 -o UserKnownHostsFile=$VM_KEYS/known_hosts"
[ ! -e "$VM_DIR/vm.conf" ] || . "$VM_DIR/vm.conf"
