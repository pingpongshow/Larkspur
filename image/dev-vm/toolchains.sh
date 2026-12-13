#!/bin/bash
# Runs INSIDE the dev VM: installs pinned Swift and stable Rust, verifying both.
set -euo pipefail
SWIFT=6.4.3 SWIFT_KEY=52BB7E3DE28A71BE22EC05FFEF80A866B47A981F # Swift 6.x Release Signing Key
A=$(uname -m); S=; [ "$A" = aarch64 ] && S=-aarch64
T=$(mktemp -d); cd "$T"
if [ ! -x /opt/swift-$SWIFT/usr/bin/swift ]; then
  F=swift-$SWIFT-RELEASE-debian13$S.tar.gz
  U=https://download.swift.org/swift-$SWIFT-release/debian13$S/swift-$SWIFT-RELEASE/$F
  curl -fsSLO "$U"; curl -fsSLO "$U.sig"
  # The file is sometimes served compressed; zcat -f takes either.
  gpg --list-keys $SWIFT_KEY >/dev/null 2>&1 || curl -fsSL https://www.swift.org/keys/all-keys.asc | zcat -f | gpg --quiet --import
  gpg --status-fd 1 --verify "$F.sig" "$F" 2>/dev/null | grep -q "^\[GNUPG:\] VALIDSIG .*$SWIFT_KEY"
  sudo mkdir -p /opt/swift-$SWIFT
  sudo tar xzf "$F" -C /opt/swift-$SWIFT --strip-components=1
  sudo ln -sfn /opt/swift-$SWIFT /opt/swift
  echo 'export PATH=/opt/swift/usr/bin:$PATH' | sudo tee /etc/profile.d/swift.sh >/dev/null
fi
if [ ! -x ~/.cargo/bin/cargo ]; then
  R=https://static.rust-lang.org/rustup/dist/$A-unknown-linux-gnu
  curl -fsSLO "$R/rustup-init"; curl -fsSLO "$R/rustup-init.sha256"
  echo "$(cut -d' ' -f1 rustup-init.sha256)  rustup-init" | sha256sum -c -
  chmod +x rustup-init; ./rustup-init -y --profile default
fi
cd /; rm -rf "$T" # Swift crashes in a folder that is gone.
/opt/swift/usr/bin/swift --version; ~/.cargo/bin/rustc --version
