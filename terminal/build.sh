#!/bin/bash
# Runs INSIDE the dev VM: builds what the Terminal app knows about terminals and
# puts it into /opt/larkspur.
#   TARGET=x86_64-unknown-linux-gnu SYSROOT=DIR OUT=DIR   build for PCs instead
set -euo pipefail
cd "$(dirname "$0")"
prefix=${SYSROOT:-}/opt/larkspur; export PATH=$HOME/.cargo/bin:$PATH
[ -z "${OUT:-}" ] || export CARGO_TARGET_DIR=$OUT
if [ -n "${TARGET:-}" ]; then rustup target add $TARGET >/dev/null 2>&1; fi
cargo build -q --locked --release --lib ${TARGET:+--target $TARGET}
built=${CARGO_TARGET_DIR:-target}/${TARGET:+$TARGET/}release/liblarkspur_terminal.a
put() { cmp -s "$1" "$2" || sudo install -Dm644 "$1" "$2"; }
put $built $prefix/lib/liblarkspur_terminal.a
put include/larkspur_terminal.h $prefix/include/larkspur_terminal.h
pc=$(mktemp); trap 'rm -f $pc' EXIT
cat >$pc <<P
prefix=/opt/larkspur
Name: larkspur-terminal
Description: What a terminal understands
Version: 0.1.0
Libs: -L\${prefix}/lib -llarkspur_terminal -lgcc_s -lm
Cflags: -I\${prefix}/include
P
put $pc $prefix/lib/pkgconfig/larkspur-terminal.pc
