#!/bin/bash
# Runs INSIDE the dev VM: builds the readers of documents and pictures and puts them into /opt/larkspur.
#   SYSROOT=DIR TARGET=x86_64-linux-gnu   build for PCs instead
set -euo pipefail
cd "$(dirname "$0")"
prefix=${SYSROOT:-}/opt/larkspur; out=$(mktemp -d); trap 'rm -rf $out' EXIT
make() {
  clang -std=gnu17 -O2 -g -Wall -Wextra -Wno-deprecated-declarations -fstack-protector-strong -D_FORTIFY_SOURCE=3 -fPIE -pie -Wl,-z,relro,-z,now \
    ${TARGET:+--target=$TARGET --sysroot=$SYSROOT -fuse-ld=lld} $1.c -o $out/larkspur-$1 "${@:2}"
  cmp -s $out/larkspur-$1 $prefix/bin/larkspur-$1 || sudo install -Dm755 $out/larkspur-$1 $prefix/bin/larkspur-$1
}
make pages $(pkg-config --cflags --libs poppler-glib)
make picture $(pkg-config --cflags --libs gdk-pixbuf-2.0) -I$prefix/include -L$prefix/lib -llarkspur-graphics -Wl,-rpath,/opt/larkspur/lib
