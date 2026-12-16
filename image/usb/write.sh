#!/bin/bash
# Writes the test system to a USB stick, ERASING it, and checks the result.
#   sudo image/usb/write.sh DISK BYTES [x86-64|arm64]     for example: disk17 64160400896
# Both must match, so that a changed disk number can never hit another drive.
set -euo pipefail
disk=$1 bytes=$2; image="$(cd "$(dirname "$0")" && pwd)/.local/larkspur-usb-${3:-x86-64}.img"
[ "$(id -u)" = 0 ] || { echo "Run this with sudo."; exit 1; }
info=$(diskutil info -plist "$disk"); get() { plutil -extract "$1" raw - <<<"$info"; }
[ "$(get WholeDisk)" = true ] && [ "$(get Internal)" = false ] && [ "$(get BusProtocol)" = USB ] && [ "$(get Size)" = "$bytes" ] ||
  { echo "$disk is not the external USB drive of $bytes bytes. Nothing was written."; exit 1; }
size=$(stat -f %z "$image"); sum=$(shasum -a 256 "$image" | cut -c1-64)
echo "Erasing $disk ($(get MediaName), $((bytes / 1000000000)) GB) and writing Larkspur..."
diskutil unmountDisk force "$disk"
dd if="$image" of="/dev/r$disk" bs=4m status=progress; sync
echo; echo "Checking..."
# The host may mount the new start partition; that would change it.
diskutil unmountDisk force "$disk" >/dev/null 2>&1 || true
[ "$(dd if="/dev/r$disk" bs=4m count=$(((size + 4194303) / 4194304)) 2>/dev/null | head -c "$size" | shasum -a 256 | cut -c1-64)" = "$sum" ] ||
  { echo "What is on the stick differs from the image. Please try again or use another stick."; exit 1; }
diskutil eject "$disk"
echo "Done. The stick is ready and can be removed."
