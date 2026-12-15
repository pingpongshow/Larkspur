#!/bin/bash
# Builds the pinned Skia as static libraries in /opt/larkspur/skia. Run in the VM.
#
# The pin is the commit shipped in stable Chrome 159 for Linux. Move it only
# together with a full test run. Text, font and image libraries come from Debian
# so that they receive its security updates.
#
# SYSROOT=DIR TARGET=x86_64 builds for another processor, into DIR/opt/larkspur/skia.
set -euo pipefail
SYSROOT=${SYSROOT:-} TARGET=${TARGET:-$(uname -m)}
export DEBIAN_FRONTEND=noninteractive
SKIA=0426edc17189413179d678b2cb18ba27d97a364b
# Changes with the options below, so that a change builds it again.
BUILT="$SKIA pdf"
PREFIX=$SYSROOT/opt/larkspur/skia
[ "$(cat $PREFIX/REVISION 2>/dev/null)" = "$BUILT" ] && { echo "Skia $BUILT is already built"; exit 0; }

sudo apt-get install -yq --no-install-recommends python3 ninja-build clang libicu-dev libharfbuzz-dev \
  libfreetype-dev libfontconfig-dev libpng-dev libjpeg62-turbo-dev libwebp-dev libexpat1-dev zlib1g-dev libegl-dev libgles-dev >/dev/null
src=~/build/skia; mkdir -p $src; cd $src
[ -d .git ] || { git init -q; git remote add origin https://skia.googlesource.com/skia.git; }
git fetch -q --depth 1 origin $SKIA; git checkout -qf FETCH_HEAD
[ "$(git rev-parse HEAD)" = "$SKIA" ]
python3 bin/fetch-gn
out=out/release cross=
[ -z "$SYSROOT" ] || { out=out/$TARGET cross=",\"--target=$TARGET-linux-gnu\",\"--sysroot=$SYSROOT\""; }
case $TARGET in aarch64) cpu=arm64;; x86_64) cpu=x64;; esac
bin/gn gen $out --args="
  is_official_build=true is_component_build=false target_cpu=\"$cpu\" cc=\"clang\" cxx=\"clang++\"
  extra_cflags=[\"-fPIC\",\"-fvisibility=hidden\"$cross] extra_asmflags=[\"-fPIC\"$cross] extra_cflags_cc=[\"-fvisibility-inlines-hidden\"]
  skia_enable_ganesh=true skia_use_gl=true skia_use_egl=true skia_use_x11=false skia_use_vulkan=false
  skia_enable_graphite=false skia_use_dawn=false
  skia_use_system_icu=true skia_use_system_harfbuzz=true skia_use_system_freetype2=true
  skia_use_system_libpng=true skia_use_system_libjpeg_turbo=true skia_use_system_libwebp=true
  skia_use_system_zlib=true skia_use_system_expat=true
  skia_use_fontconfig=true skia_enable_fontmgr_fontconfig=true skia_use_icu=true skia_use_harfbuzz=true
  skia_enable_skparagraph=true skia_enable_skshaper=true skia_enable_skunicode=true
  skia_enable_pdf=true skia_pdf_subset_harfbuzz=true skia_enable_svg=false skia_enable_skottie=false skia_use_wuffs=false
  skia_use_libavif=false skia_use_libjxl_decode=false skia_use_dng_sdk=false skia_use_piex=false
  skia_use_partition_alloc=false skia_enable_tools=false skia_enable_gpu_debug_layers=false
"
ninja -C $out skia modules/skparagraph modules/skshaper modules/skunicode
sudo rm -rf $PREFIX; sudo mkdir -p $PREFIX/lib
sudo cp $out/*.a $PREFIX/lib/
# Headers keep their layout because Skia includes them relative to its root.
find src/core/SkUTF.h include modules/skparagraph/include modules/skshaper/include modules/skunicode/include modules/skcms -name '*.h' | sudo cpio -pdm --quiet $PREFIX
sudo cp LICENSE $PREFIX/
echo "$BUILT" | sudo tee $PREFIX/REVISION
ls -la $PREFIX/lib
