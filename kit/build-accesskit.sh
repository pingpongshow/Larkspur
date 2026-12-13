#!/bin/bash
# Runs INSIDE the dev VM: builds AccessKit, which makes our apps known to
# screen readers, and installs it in /opt/larkspur.
#   TARGET=x86_64-unknown-linux-gnu SYSROOT=DIR   build for PCs instead
set -euo pipefail
VERSION=0.24.0 COMMIT=ce2ce6f463609c61b96f4b35bb7d85b609c15f1c
root=${SYSROOT:-} prefix=${SYSROOT:-}/opt/larkspur src=~/build/accesskit-c
grep -qs "$COMMIT" $prefix/lib/accesskit.version && exit 0
export PATH=$HOME/.cargo/bin:$PATH
[ -d $src ] || git clone -q https://github.com/AccessKit/accesskit-c $src
git -C $src fetch -q origin $COMMIT 2>/dev/null || true
git -C $src checkout -q $COMMIT
cd $src
flags="-Clink-arg=-Wl,-soname,libaccesskit.so.0 -Cstrip=debuginfo"
if [ -n "${TARGET:-}" ]; then
  rustup target add $TARGET >/dev/null 2>&1
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=clang
  flags+=" -Clink-arg=--target=x86_64-linux-gnu -Clink-arg=--sysroot=$root -Clink-arg=-fuse-ld=lld"
fi
RUSTFLAGS="$flags" cargo build -q --locked --release --lib ${TARGET:+--target $TARGET}
sudo install -Dm755 target/${TARGET:+$TARGET/}release/libaccesskit.so $prefix/lib/libaccesskit.so.0
sudo ln -sfn libaccesskit.so.0 $prefix/lib/libaccesskit.so
sudo install -Dm644 include/accesskit.h $prefix/include/accesskit.h
sudo install -Dm644 LICENSE-MIT $prefix/share/doc/accesskit/LICENSE-MIT
sudo mkdir -p $prefix/lib/pkgconfig
sudo tee $prefix/lib/pkgconfig/accesskit.pc >/dev/null <<P
prefix=/opt/larkspur
Name: accesskit
Description: Accessibility for user interface toolkits
Version: $VERSION
Libs: -L\${prefix}/lib -laccesskit
Cflags: -I\${prefix}/include
P
echo $COMMIT | sudo tee $prefix/lib/accesskit.version >/dev/null
[ -n "$root" ] || sudo ldconfig
