#!/bin/bash
# Runs INSIDE the dev VM: builds the service that wakes the computer for alarms and puts it into /opt/larkspur.
#   SYSROOT=DIR TARGET=x86_64-linux-gnu   build for PCs instead
set -euo pipefail
cd "$(dirname "$0")"
prefix=${SYSROOT:-}/opt/larkspur; out=$(mktemp -d); trap 'rm -rf $out' EXIT
clang -std=gnu17 -O2 -g -Wall -Wextra -Werror -fstack-protector-strong -D_FORTIFY_SOURCE=3 -fPIE -pie -Wl,-z,relro,-z,now \
  ${TARGET:+--target=$TARGET --sysroot=$SYSROOT -fuse-ld=lld} wake.c -o $out/larkspur-wake $(pkg-config --cflags --libs libsystemd)
cmp -s $out/larkspur-wake $prefix/bin/larkspur-wake || sudo install -Dm755 $out/larkspur-wake $prefix/bin/larkspur-wake
