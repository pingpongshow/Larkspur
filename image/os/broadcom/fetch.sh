#!/bin/bash
# Gets the source of Broadcom's Wi-Fi driver from Debian, checked against the checksum of
# Debian's signed index. mkosi.build.chroot compiles it for the kernel of the image.
#   fetch.sh FOLDER   puts the source in FOLDER
# Version -33 is the first that builds for kernel 7: trixie-backports has only -30. Take the one
# of trixie-backports once it is as new. Debian keeps old versions at snapshot.debian.org.
set -euo pipefail
name=broadcom-sta-dkms_6.30.223.271-33_amd64.deb
sha256=54566e3902dcaab235fb096cf61c3736d46572994a6027762e14d37a9d0ebc99
sha1=d590819dec30c56c09b156103c4c53f54f4e92a5
cache=${XDG_CACHE_HOME:-$HOME/.cache}/larkspur; mkdir -p "$cache"; deb=$cache/$name
fits() { echo "$sha256  $1" | sha256sum -c --status 2>/dev/null; }
if ! fits "$deb"; then
  for url in "https://deb.debian.org/debian/pool/non-free/b/broadcom-sta/$name" "https://snapshot.debian.org/file/$sha1"; do
    if curl -sfL -o "$deb.part" "$url" && fits "$deb.part"; then mv "$deb.part" "$deb"; break; fi
  done
  rm -f "$deb.part"
  fits "$deb" || { echo "Broadcom's driver could not be fetched, or it is not the one expected."; exit 1; }
fi
unpacked=$(mktemp -d); dpkg-deb -x "$deb" "$unpacked"
rm -rf "$1"; mkdir -p "$1"
cp -r "$unpacked"/usr/src/broadcom-sta-*/. "$1/"
cp "$unpacked/usr/share/doc/broadcom-sta-dkms/copyright" "$1/copyright"
rm -rf "$unpacked"
