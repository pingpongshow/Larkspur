#!/bin/bash
# Gets what Microsoft's Surface computers need beyond Debian's kernel, each checked by its checksum:
#   - the driver of Intel's touch controller (ITHC) of the Surface Pro 7+ and 8, the Laptop 4 and 5,
#     and others of their time, from the patches of the linux-surface project;
#   - two drivers that are in the kernel but that Debian leaves out: the hub through which the
#     Surface Pro 8 and later reach their Type Cover, and the switch that says when it is folded back;
#   - iptsd, which turns what the touch screens and pens of Surface computers send into touches
#     and strokes of the pen.
# mkosi.build.chroot compiles them for the kernel of the image.
#   fetch.sh FOLDER   puts the sources in FOLDER/ithc, FOLDER/aggregator and FOLDER/iptsd
set -euo pipefail
surface=60fd07eeefe191545d9901bc5fd6e1f733a4045e
kernel=v7.3.4
iptsd=v3.1.1
cache=${XDG_CACHE_HOME:-$HOME/.cache}/larkspur; mkdir -p "$cache"
get() {  # get URL FILE SHA256: prints where it is
  local file=$cache/$2 sum=$3
  fits() { echo "$sum  $1" | sha256sum -c --status 2>/dev/null; }
  if ! fits "$file"; then
    curl -sfL -o "$file.part" "$1" || true
    if fits "$file.part"; then mv "$file.part" "$file"; fi
    rm -f "$file.part"
    fits "$file" || { echo "$2 could not be fetched, or it is not the one expected." >&2; exit 1; }
  fi
  echo "$file"
}
rm -rf "$1"; mkdir -p "$1/ithc" "$1/aggregator" "$1/iptsd"

# Only the driver's own files are taken from the patch. It also changes the kernel so that the
# controller's interrupts are let through; the installed system does that with intremap=nosid.
patch=$(get "https://raw.githubusercontent.com/linux-surface/linux-surface/$surface/patches/7.3/0006-ithc.patch" \
  "ithc-$surface.patch" d219860752cb6be580c86029354f6d19b9166f530ed8b9498ac9de08ad810fca)
awk '/^diff --git /{ keep = ($3 ~ /^a\/drivers\/hid\/ithc\//) } keep' "$patch" | (cd "$1/ithc" && patch -s -p4)
[ -f "$1/ithc/ithc-main.c" ] || { echo "The touch controller's driver is not in the patch."; exit 1; }
cat >"$1/ithc/Kbuild" <<'K'
obj-m := ithc.o
ithc-objs := ithc-main.o ithc-regs.o ithc-dma.o ithc-hid.o ithc-legacy.o ithc-quickspi.o ithc-debug.o
ccflags-y := -std=gnu11 -Wno-declaration-after-statement
K

for driver in surface_aggregator_hub:6512e94d93932e5c290e6104749dbe77e824c43845a1e8ce6f9bf6ba1b391cda \
              surface_aggregator_tabletsw:90874804c21a5a3caf4eaefff1f6a3442bfac9b059a3e2b71113d496aacf90a0; do
  name=${driver%%:*}
  cp "$(get "https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain/drivers/platform/surface/$name.c?h=$kernel" \
    "$name-$kernel.c" "${driver#*:}")" "$1/aggregator/$name.c"
done
echo "obj-m := surface_aggregator_hub.o surface_aggregator_tabletsw.o" >"$1/aggregator/Kbuild"

tar -xzf "$(get "https://codeload.github.com/linux-surface/iptsd/tar.gz/refs/tags/$iptsd" "iptsd-$iptsd.tar.gz" \
  914b2618bd1019fd3d64851aa24284d49c76d7cdf9f2db8a7ddb0ab79db95b41)" -C "$1/iptsd" --strip-components=1
