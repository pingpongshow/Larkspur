#!/bin/bash
# Starts the VM and waits until it can be logged in to. Nothing starts it by itself,
# so run this after the server has restarted.
set -euo pipefail
cd "$(dirname "$0")"; export VM_DIR=$PWD; . ../dev-vm/vm.sh
if on_host "virsh domstate $VM_NAME" >/dev/null 2>&1; then echo "$VM_NAME is already running"; exit; fi
sed "s|@ROOT@|$VM_ROOT|g; s|@NAME@|$VM_NAME|g" domain.xml | on_host "cat > $VM_ROOT/domain.xml"
# passt ends with the VM. The VM gets its own address and cannot reach what
# listens only on the server's 127.0.0.1. passt locks itself in before it starts, which
# fails on a server whose root lives in memory, so it gets a private view of the same files in "root".
on_host "set -e; cd $VM_ROOT; rm -f passt.sock; mkdir -p root
  dns=\$(awk '/^nameserver/ { print \$2; exit }' /etc/resolv.conf)
  unshare --mount sh -c 'mount --rbind / root && cd root && mount --move . / && exec chroot . \"\$@\"' sh \
    $VM_ROOT/passt --one-off --quiet --ipv4-only --socket $VM_ROOT/passt.sock --log-file $VM_ROOT/passt.log \
    --address 10.0.2.15 --netmask 24 --gateway 10.0.2.2 --dns \$dns --no-map-gw --tcp-ports 127.0.0.1/2222:22 --udp-ports none
  virsh -q create domain.xml"
for _ in $(seq 60); do ../dev-vm/ssh.sh true 2>/dev/null && { echo "$VM_NAME is running"; exit; }; sleep 2; done
echo "$VM_NAME started, but cannot be logged in to" >&2; exit 1
