#!/bin/bash
# Builds a ported Mac app into a Larkspur app bundle (docs/app-bundles.md).
#
#   compat/ports/build.sh PORT [OUTPUT-FOLDER]
#
# PORT is a folder in compat/ports with port.conf and, if needed, patches/*.patch (applied to
# the app's source before portkit) and add/*.swift (added after). Runs in the dev VM (arm64)
# or the x86 VM; the app goes to OUTPUT-FOLDER, by default ~/compat/apps.
# Variables: LARKSPUR (the repository, by default the one this script is in),
# SOURCES (where app sources are kept, ~/compat/src), WORK (~/compat/build).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo=${LARKSPUR:-$(cd "$here/../.." && pwd)}
port=$(basename "$1"); conf="$here/$port/port.conf"; out=${2:-$HOME/compat/apps}
[ -f "$conf" ] || { echo "No port called $port"; exit 2; }
NAME= REPO= COMMIT= SOURCE= ID= PLIST= PROJECT= VERSION=1.0 EXCLUDE= RESOURCES= ICON=
. "$conf"
swift=${SWIFT:-$(command -v swift || echo /opt/swift/usr/bin/swift)}
sources=${SOURCES:-$HOME/compat/src}; work=${WORK:-$HOME/compat/build}/$port
export PKG_CONFIG_PATH=/opt/larkspur/lib/pkgconfig:/usr/lib/larkspur/webkit/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}

# The app's source at the commit the port was made for.
cache="$sources/$(basename "$REPO" .git)"
[ -d "$cache/.git" ] || git clone -q "$REPO" "$cache"
git -C "$cache" cat-file -e "$COMMIT^{commit}" 2>/dev/null || git -C "$cache" fetch -q origin
rm -rf "$work/src"; mkdir -p "$work"
git -C "$cache" worktree prune
git -C "$cache" worktree add -q --detach --force "$work/src" "$COMMIT"
for p in "$here/$port"/patches/*.patch; do [ -e "$p" ] && git -C "$work/src" apply --whitespace=nowarn "$p"; done

# portkit, once per computer.
tool="$repo/compat/portkit/.build/release/portkit"
[ -x "$tool" ] || (cd "$repo/compat/portkit" && "$swift" build -c release -q)
pkg="$work/pkg"; rm -rf "$pkg"; mkdir -p "$pkg/Sources/$NAME"
excludes=(); for e in $EXCLUDE; do excludes+=(--exclude "$e"); done
"$tool" "$work/src/$SOURCE" "$pkg/Sources/$NAME" --module "$NAME" --appkit "$repo/compat/AppKit/Sources/AppKit" "${excludes[@]}" 2> >(tee "$work/notes.txt" >&2)
for f in "$here/$port"/add/*.swift; do [ -e "$f" ] && cp "$f" "$pkg/Sources/$NAME/"; done
mv "$pkg/Sources/$NAME/Resources" "$pkg/Resources" 2>/dev/null || mkdir -p "$pkg/Resources"
cat >"$pkg/Package.swift" <<SWIFT
// swift-tools-version:6.0
import PackageDescription
let package = Package(
    name: "$NAME",
    dependencies: [.package(name: "AppKit", path: "$repo/compat/AppKit")],
    targets: [.executableTarget(name: "$NAME", dependencies: [.product(name: "AppKit", package: "AppKit")], exclude: [], swiftSettings: [.unsafeFlags(["-suppress-warnings"])])],
    swiftLanguageModes: [.v5]
)
SWIFT
(cd "$pkg" && "$swift" build -c release 2>&1 | grep -E "error|warning: unre|Compiling|Build complete" | grep -v "^ *|" | sed "s|$pkg/||" | tail -60; exit "${PIPESTATUS[0]}")

# The bundle.
case $(uname -m) in aarch64|arm64) arch=aarch64 ;; *) arch=x86_64 ;; esac
app="$out/$NAME.app"; mkdir -p "$app/Contents/Linux-$arch" "$app/Contents/Resources"
install -m755 "$pkg/.build/release/$NAME" "$app/Contents/Linux-$arch/$NAME"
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
