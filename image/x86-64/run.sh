#!/bin/bash
# Runs INSIDE the dev VM: runs an x86-64 program from ~/x86-64/build under emulation.
#   run.sh PROGRAM [ARG...]   PROGRAM is a path below ~/x86-64
# It sees the current Wayland session but no GPU, so it draws in software.
set -euo pipefail
base=~/x86-64; root=$base/root
run=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
sudo mkdir -p $root/mnt/x86-64 $root$run
# A private set of mounts, which disappears together with the program.
exec sudo unshare --mount --propagation private bash -c '
  root=$1 base=$2 run=$3 user=$4 program=$5; shift 5
  mount --bind $base $root/mnt/x86-64; mount --bind $run $root$run
  mount -t proc proc $root/proc; mount --rbind /dev $root/dev; mount -t tmpfs tmp $root/tmp
  exec chroot --userspec=$user $root /usr/bin/env -i HOME=/tmp PATH=/usr/bin:/bin LANG=C.UTF-8 \
    LD_LIBRARY_PATH=/opt/swift/usr/lib/swift/linux:/opt/larkspur/lib XDG_RUNTIME_DIR=$run \
    WAYLAND_DISPLAY='"${WAYLAND_DISPLAY:-}"' LARKSPUR_SOFTWARE=1 LARKSPUR_KIT_STATS=1 /mnt/x86-64/$program "$@"
' _ $root $base "$run" "$(id -u):$(id -g)" "$@"
