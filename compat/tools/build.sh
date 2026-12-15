#!/bin/sh
# Builds test-input into $1 (default /tmp/compat-tools).
# Needs wayland-scanner, libwayland-dev and libxkbcommon-dev.
set -e
here=$(cd "$(dirname "$0")" && pwd); out=${1:-/tmp/compat-tools}; mkdir -p "$out"
[ "$out/test-input" -nt "$here/test-input.c" ] && exit 0
for p in virtual-pointer virtual-keyboard; do
  wayland-scanner client-header "$here/$p.xml" "$out/$p.h"
  wayland-scanner private-code "$here/$p.xml" "$out/$p.c"
done
cc -O2 -Wall -I"$out" -o "$out/test-input" "$here/test-input.c" "$out/virtual-pointer.c" "$out/virtual-keyboard.c" -lwayland-client -lxkbcommon
