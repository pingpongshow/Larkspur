#!/bin/bash
# Gets the source of the driver of the FaceTime HD camera of Intel MacBooks from 2013 to 2017,
# made by people outside Apple, at a commit that is checked by its checksum. mkosi.build.chroot
# compiles it for the kernel of the image. The firmware it needs is Apple's and doesn't go into
# the image: larkspur-facetimehd fetches it on the Mac itself.
#   fetch.sh FOLDER   puts the source in FOLDER
set -euo pipefail
commit=4159eef064e4170cbd94fd6c633cbd04bf589c4d
sha256=808602461767d0cffdaf16445125ce4d3d7871e127e8c45ea0aa4bba034e541a
cache=${XDG_CACHE_HOME:-$HOME/.cache}/larkspur; mkdir -p "$cache"; tar=$cache/facetimehd-$commit.tar.gz
fits() { echo "$sha256  $1" | sha256sum -c --status 2>/dev/null; }
if ! fits "$tar"; then
  curl -sfL -o "$tar.part" "https://codeload.github.com/patjak/facetimehd/tar.gz/$commit" || true
  fits "$tar.part" && mv "$tar.part" "$tar"
  rm -f "$tar.part"
  fits "$tar" || { echo "The camera's driver could not be fetched, or it is not the one expected."; exit 1; }
fi
rm -rf "$1"; mkdir -p "$1"
tar -xzf "$tar" -C "$1" --strip-components=1
