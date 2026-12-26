#!/bin/bash
# Runs INSIDE the dev VM: installs build dependencies.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -q
sudo apt-get install -yq --no-install-recommends build-essential git curl ca-certificates gnupg pkg-config clang cmake ninja-build rsync \
  libwayland-dev libxcb1-dev libxcb-cursor-dev xwayland xterm x11-apps python3-pil wayland-protocols libxkbcommon-dev libudev-dev libinput-dev libgbm-dev libdrm-dev libseat-dev seatd libegl-dev libgles-dev libpixman-1-dev libsystemd-dev libnftables-dev libpulse-dev libcups2-dev libpam0g-dev \
  libegl1 libgles2 libgl1-mesa-dri mesa-utils mesa-utils-bin kmscube weston foot grim wayland-utils \
  libicu-dev libharfbuzz-dev libfreetype-dev libfontconfig-dev fonts-inter fonts-jetbrains-mono fonts-hack \
  libcurl4-openssl-dev libedit2 libncurses-dev libpython3-dev libsqlite3-0 libstdc++-14-dev libxml2-dev libz3-dev tzdata unzip zlib1g-dev binutils-gold
sudo systemctl enable --now seatd
# For drawing our artwork, and for sound.
sudo apt-get install -yq --no-install-recommends pulseaudio-utils python3-dbus python3-numpy librsvg2-bin vorbis-tools pipewire pipewire-pulse pipewire-audio-client-libraries wireplumber libcanberra0 libcanberra-pulse sound-theme-freedesktop libglib2.0-bin
sudo apt-get install -yq --no-install-recommends python3-evdev gir1.2-atspi-2.0 at-spi2-core orca wl-clipboard fcitx5 fcitx5-chinese-addons fonts-noto-core fonts-noto-cjk
# What Settings changes. cups-ipp-utils has a pretend printer for the tests.
sudo apt-get install -yq --no-install-recommends accountsservice locales pkexec cups cups-client cups-filters cups-ipp-utils avahi-daemon libnss-mdns
# What Preview reads documents and pictures with, and what its tests make some with.
sudo apt-get install -yq --no-install-recommends libpoppler-glib-dev libgdk-pixbuf-2.0-dev libavformat-dev libavcodec-dev libavfilter-dev libswscale-dev libswresample-dev libavutil-dev qpdf ffmpeg libarchive-tools python3-cairo heif-gdk-pixbuf libavif-gdk-pixbuf libjxl-gdk-pixbuf
# What Software, Screenshot, the data of the apps and Browser are compiled with.
sudo apt-get install -yq --no-install-recommends libflatpak-dev libpipewire-0.3-dev libsqlite3-dev libsoup-3.0-dev libglib2.0-dev lld patchelf
# What tells programs which app opens what.
sudo apt-get install -yq --no-install-recommends desktop-file-utils shared-mime-info xdg-utils
# Lets the tests create a virtual mouse and keyboard. Dev VM only.
echo 'KERNEL=="uinput", GROUP="input", MODE="0660"' | sudo tee /etc/udev/rules.d/70-uinput-tests.rules >/dev/null
echo uinput | sudo tee /etc/modules-load.d/uinput.conf >/dev/null
sudo udevadm control --reload && sudo modprobe uinput && sudo udevadm settle
sudo loginctl enable-linger "$USER"
