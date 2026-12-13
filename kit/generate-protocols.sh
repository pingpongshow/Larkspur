#!/bin/bash
# Regenerates the checked-in Wayland bindings. Needs wayland-scanner (run in the VM).
set -euo pipefail
cd "$(dirname "$0")/Sources/CWayland"
base=/usr/share/wayland-protocols
rm -f ./*-protocol.c include/*-client-protocol.h
for xml in stable/xdg-shell/xdg-shell stable/viewporter/viewporter stable/tablet/tablet-v2 \
  staging/alpha-modifier/alpha-modifier-v1 staging/fractional-scale/fractional-scale-v1 staging/cursor-shape/cursor-shape-v1 staging/xdg-activation/xdg-activation-v1 \
  unstable/text-input/text-input-unstable-v3 unstable/pointer-gestures/pointer-gestures-unstable-v1 \
  unstable/xdg-foreign/xdg-foreign-unstable-v2; do
  name=$(basename $xml)
  wayland-scanner client-header $base/$xml.xml include/$name-client-protocol.h
  wayland-scanner private-code $base/$xml.xml $name-protocol.c
done
for xml in ../../../protocols/{larkspur-{app,capture,displays,lock,material,shell,window}-v1,foreign/wlr-layer-shell-unstable-v1,foreign/wlr-screencopy-unstable-v1}.xml; do
  name=$(basename $xml .xml)
  wayland-scanner client-header $xml include/$name-client-protocol.h
  wayland-scanner private-code $xml $name-protocol.c
done
