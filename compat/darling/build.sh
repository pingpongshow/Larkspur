#!/bin/bash
# Runs IN THE x86-64 VM (Debian 13): builds Darling from its release tag, with the patches in
# compat/darling/patches, as Debian packages in ~/darling. Darling is GPL-3.0 and stays a
# separate, optional component (PLAN.md section 7). A first build takes several hours; later
# ones reuse the build folder. Install with:
#   sudo apt-get install $(ls ~/darling/*+larkspur*.deb | grep -v -e dbgsym -e cli-devenv_)
# (darling-cli-devenv, the command-line developer tools, conflicts with the GUI packages.)
set -euo pipefail
TAG=v0.1.20260608 COMMIT=e947f0d5a3c6bba27e3631d9bf0da2a9840e6894
here="$(cd "$(dirname "$0")" && pwd)"; top=~/darling; src=$top/src
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q ninja-build libcap-dev linux-headers-amd64 debhelper devscripts \
  lsb-release libtiff-dev libfontconfig-dev >/dev/null
mkdir -p $top
if [ ! -d $src/.git ]; then
  git clone -q --depth 1 --branch $TAG https://github.com/darlinghq/darling.git $src
  git -C $src submodule update -q --init --recursive --depth 1
fi
[ "$(git -C $src rev-parse HEAD)" = $COMMIT ]
for p in "$here"/patches/*.patch; do
  git -C $src apply --reverse --check "$p" 2>/dev/null || git -C $src apply "$p"
done
cd $src
# Debian 13 names the TIFF headers libtiff-dev; Darling asks for the old libtiff5-dev, its only
# unmet build dependency, so the check is skipped (-d).
version=0.1.${TAG#v0.1.}~$(lsb_release -cs)+larkspur1
rm -f debian/changelog
EDITOR=true NAME="Larkspur build" EMAIL=noreply@larkspur.invalid dch -u low -v $version --create --distribution "$(lsb_release -cs)" \
  --package darling "Darling $TAG with Larkspur's patches"
# Darling installs Mach-O files, which strip cannot read (it stops on a data file named "elf").
# -nc keeps a finished build folder, so a patch only rebuilds what it changed.
nc=; [ -d debbuild ] && nc=-nc
# Packages of an earlier build go aside, so that only this build's are installed.
mkdir -p $top/earlier; for d in $top/*.deb; do [ -e "$d" ] && mv "$d" $top/earlier/; done
DEB_BUILD_OPTIONS=nostrip nice -n 10 debuild --preserve-envvar DEB_BUILD_OPTIONS --no-lintian -us -uc -b -d $nc > $top/build.log 2>&1 \
  || { tail -30 $top/build.log; exit 1; }
ls $top/*.deb
