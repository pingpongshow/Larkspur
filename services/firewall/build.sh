#!/bin/bash
# Runs INSIDE the dev VM: builds the firewall service and puts it into /opt/larkspur.
#   SYSROOT=DIR TARGET=x86_64-linux-gnu   build for PCs instead
set -euo pipefail
cd "$(dirname "$0")"
prefix=${SYSROOT:-}/opt/larkspur; out=$(mktemp -d); trap 'rm -rf $out' EXIT
clang -std=gnu17 -O2 -g -Wall -Wextra -Werror -fstack-protector-strong -D_FORTIFY_SOURCE=3 -fPIE -pie -Wl,-z,relro,-z,now \
  ${TARGET:+--target=$TARGET --sysroot=$SYSROOT -fuse-ld=lld} firewall.c -o $out/larkspur-firewall $(pkg-config --cflags --libs libsystemd libnftables)
cmp -s $out/larkspur-firewall $prefix/bin/larkspur-firewall || sudo install -Dm755 $out/larkspur-firewall $prefix/bin/larkspur-firewall
