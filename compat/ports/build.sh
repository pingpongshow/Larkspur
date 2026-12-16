#!/bin/bash
# Builds a ported AppKit app into a Larkspur app bundle (docs/app-bundles.md).
#
#   compat/ports/build.sh PORT [OUTPUT-FOLDER]
#
# PORT is a folder in compat/ports with port.conf and, if needed, patches/*.patch (applied to
# the app's source before portkit) and add/*.swift (added after). LIBRARIES in port.conf lists
# libraries the app uses (its own frameworks, or ones from Carthage or CocoaPods), each
# MODULE=REPOSITORY@COMMIT:FOLDER, REPOSITORY "." being the app's own; each is ported as a
# module of its own, in order, with its patches in patches/MODULE/. Runs in the dev VM (arm64)
# or the x86 VM; the app goes to OUTPUT-FOLDER, by default ~/compat/apps.
# Variables: LARKSPUR (the repository, by default the one this script is in),
# SOURCES (where app sources are kept, ~/compat/src), WORK (~/compat/build).
# To build for PCs in the arm64 VM, as image/x86-64/build.sh does: SWIFT_SDK=larkspur-x86-64
# and SYSROOT=~/x86-64/root (the system it builds against).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo=${LARKSPUR:-$(cd "$here/../.." && pwd)}
port=$(basename "$1"); conf="$here/$port/port.conf"; out=${2:-$HOME/compat/apps}
[ -f "$conf" ] || { echo "No port called $port"; exit 2; }
NAME= REPO= COMMIT= SOURCE= ID= PLIST= PROJECT= VERSION=1.0 EXCLUDE= RESOURCES= ICON= LIBRARIES=
. "$conf"
swift=${SWIFT:-$(command -v swift || echo /opt/swift/usr/bin/swift)}
sources=${SOURCES:-$HOME/compat/src}; work=${WORK:-$HOME/compat/build}/$port
SWIFT_SDK=${SWIFT_SDK:-} SYSROOT=${SYSROOT:-}
# Folders the caller names come first.
export PKG_CONFIG_PATH=${PKG_CONFIG_PATH:+$PKG_CONFIG_PATH:}$SYSROOT/opt/larkspur/lib/pkgconfig:$SYSROOT/usr/lib/larkspur/webkit/lib/pkgconfig
case ${SWIFT_SDK:-$(uname -m)} in *x86-64*|*x86_64*) arch=x86_64 triple=x86_64-unknown-linux-gnu ;; *) arch=aarch64 triple=aarch64-unknown-linux-gnu ;; esac
# For another processor, every library comes from the system built for it, never this one's.
[ -z "$SYSROOT" ] || export PKG_CONFIG_SYSROOT_DIR=$SYSROOT PKG_CONFIG_LIBDIR=$SYSROOT/usr/lib/$arch-linux-gnu/pkgconfig:$SYSROOT/usr/share/pkgconfig
sdk_args=(); [ -z "$SWIFT_SDK" ] || sdk_args=(--swift-sdk "$SWIFT_SDK" --scratch-path "$work/pkg/.build-$arch")

# A repository's source at a commit, into a folder.
checkout() { # REPOSITORY COMMIT FOLDER
  local cache="$sources/$(basename "$1" .git)"
  [ -d "$cache/.git" ] || git clone -q "$1" "$cache"
  git -C "$cache" cat-file -e "$2^{commit}" 2>/dev/null || git -C "$cache" fetch -q origin
  rm -rf "$3"
  git -C "$cache" worktree prune
  git -C "$cache" worktree add -q --detach --force "$3" "$2"
}
# The app's source at the commit the port was made for.
mkdir -p "$work"
checkout "$REPO" "$COMMIT" "$work/src"
for p in "$here/$port"/patches/*.patch; do [ -e "$p" ] && git -C "$work/src" apply --whitespace=nowarn "$p"; done

# portkit, once per computer.
tool="$repo/compat/portkit/.build/release/portkit"
[ -x "$tool" ] || (cd "$repo/compat/portkit" && "$swift" build -c release -q)
pkg="$work/pkg"; rm -rf "$pkg"; mkdir -p "$pkg/Sources/$NAME" "$pkg/Resources"
appkit_dep='.product(name: "AppKit", package: "AppKit")'
uses=(); lib_targets=""; lib_deps=""
: >"$work/notes.txt"
for lib in $LIBRARIES; do
  module=${lib%%=*}; rest=${lib#*=}; lrepo=${rest%@*}; rest=${rest##*@}; lcommit=${rest%%:*}; folder=${rest#*:}
  if [ "$lrepo" = . ]; then lsrc="$work/src/$folder"
  else
    checkout "$lrepo" "$lcommit" "$work/lib-$module"; lsrc="$work/lib-$module/$folder"
    for p in "$here/$port/patches/$module"/*.patch; do [ -e "$p" ] && git -C "$work/lib-$module" apply --whitespace=nowarn "$p"; done
  fi
  "$tool" "$lsrc" "$pkg/Sources/$module" --module "$module" --library --appkit "$repo/compat/AppKit/Sources/AppKit" "${uses[@]}" 2> >(tee -a "$work/notes.txt" >&2)
  [ -d "$pkg/Sources/$module/Resources" ] && { cp -R "$pkg/Sources/$module/Resources/." "$pkg/Resources/"; rm -rf "$pkg/Sources/$module/Resources"; }
  lib_targets="$lib_targets .target(name: \"$module\", dependencies: [$appkit_dep$lib_deps], swiftSettings: [.unsafeFlags([\"-suppress-warnings\"])]),"
  lib_deps="$lib_deps, \"$module\""
  uses+=(--uses "$module=$pkg/Sources/$module")
done
excludes=(); for e in $EXCLUDE; do excludes+=(--exclude "$e"); done
"$tool" "$work/src/$SOURCE" "$pkg/Sources/$NAME" --module "$NAME" --appkit "$repo/compat/AppKit/Sources/AppKit" "${excludes[@]}" "${uses[@]}" 2> >(tee -a "$work/notes.txt" >&2)
for f in "$here/$port"/add/*.swift; do [ -e "$f" ] && cp "$f" "$pkg/Sources/$NAME/"; done
[ -d "$pkg/Sources/$NAME/Resources" ] && { cp -R "$pkg/Sources/$NAME/Resources/." "$pkg/Resources/"; rm -rf "$pkg/Sources/$NAME/Resources"; }
cat >"$pkg/Package.swift" <<SWIFT
// swift-tools-version:6.0
import PackageDescription
let package = Package(
    name: "$NAME",
    dependencies: [.package(name: "AppKit", path: "$repo/compat/AppKit")],
    targets: [$lib_targets .executableTarget(name: "$NAME", dependencies: [$appkit_dep$lib_deps], exclude: [], swiftSettings: [.unsafeFlags(["-suppress-warnings"])])],
    swiftLanguageModes: [.v5]
)
SWIFT
(cd "$pkg" && "$swift" build -c release "${sdk_args[@]}" 2>&1 | grep -E "error|warning: unre|Compiling|Build complete" | grep -v "^ *|" | sed "s|$pkg/||" | tail -60; exit "${PIPESTATUS[0]}")

# The bundle.
app="$out/$NAME.app"; mkdir -p "$app/Contents/Linux-$arch" "$app/Contents/Resources"
built="$pkg/.build/release/$NAME"; [ -z "$SWIFT_SDK" ] || built="$pkg/.build-$arch/$triple/release/$NAME"
install -m755 "$built" "$app/Contents/Linux-$arch/$NAME"
# Larkspur's libraries and the Swift runtime where Larkspur keeps them (image/x86-64/build.sh).
runtime=$(readlink -f "$(dirname "$(readlink -f "$swift")")/../lib/swift/linux")
patchelf --set-rpath "\$ORIGIN/../Libraries:/opt/larkspur/lib:/usr/lib/larkspur/lib:$runtime" "$app/Contents/Linux-$arch/$NAME"
cp -R "$pkg/Resources/." "$app/Contents/Resources/"
for r in $RESOURCES; do cp -R "$work/src/$r" "$app/Contents/Resources/"; done
[ -z "$ICON" ] || cp "$work/src/$ICON" "$app/Contents/Resources/"
python3 "$here/info-plist.py" "$app/Contents/Info.plist" "$NAME" "$ID" "$VERSION" ${PLIST:+--plist "$work/src/$PLIST"} ${PROJECT:+--project "$work/src/$PROJECT"}
[ -z "$ICON" ] || python3 - "$app/Contents/Info.plist" "$(basename "$ICON")" <<'PY'
import plistlib, sys
p = sys.argv[1]; info = plistlib.load(open(p, "rb")); info["CFBundleIconFile"] = sys.argv[2]; plistlib.dump(info, open(p, "wb"))
PY
echo "$app"
