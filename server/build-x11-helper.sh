#!/bin/bash
# Runs INSIDE the dev VM: builds xwayland-satellite, which shows old X11 apps,
# and installs it in /opt/larkspur. It is unchanged, under the MPL-2.0 licence.
#   TARGET=x86_64-unknown-linux-gnu SYSROOT=DIR   build for PCs instead
set -euo pipefail
VERSION=0.8.3 COMMIT=b83eab900644e4c7c77982ce3d44cb490f0c5e1d
root=${SYSROOT:-} prefix=${SYSROOT:-}/opt/larkspur src=~/build/xwayland-satellite
grep -qs "$COMMIT" $prefix/lib/xwayland-satellite.version && exit 0
export PATH=$HOME/.cargo/bin:$PATH
[ -d $src ] || git clone -q --branch v$VERSION https://github.com/Supreeeme/xwayland-satellite $src
git -C $src checkout -q $COMMIT
cd $src
if [ -n "${TARGET:-}" ]; then
  rustup target add $TARGET >/dev/null 2>&1
  export PKG_CONFIG_ALLOW_CROSS=1 PKG_CONFIG_SYSROOT_DIR=$root PKG_CONFIG_LIBDIR=$root/usr/lib/x86_64-linux-gnu/pkgconfig:$root/usr/share/pkgconfig
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=clang BINDGEN_EXTRA_CLANG_ARGS="--target=x86_64-linux-gnu --sysroot=$root"
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS="-Clink-arg=--target=x86_64-linux-gnu -Clink-arg=--sysroot=$root -Clink-arg=-fuse-ld=lld"
fi
cargo build -q --locked --release ${TARGET:+--target $TARGET} 2>&1 | grep -A9 "^error" || true
sudo install -Dm755 target/${TARGET:+$TARGET/}release/xwayland-satellite $prefix/bin/xwayland-satellite
sudo install -Dm644 LICENSE $prefix/share/doc/xwayland-satellite/LICENSE
echo $COMMIT | sudo tee $prefix/lib/xwayland-satellite.version >/dev/null
