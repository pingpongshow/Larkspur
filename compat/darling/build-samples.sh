#!/bin/bash
# Runs ON A MAC with Xcode: builds the Intel Mac programs Darling is tried with, and the five
# ported apps from their own sources, unchanged, into OUT (by default ./mac-samples).
#   compat/darling/build-samples.sh [OUT]
# Copy OUT to ~/mac in the x86-64 VM, then run try-app.sh or session_test.py there.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; out=$(mkdir -p "${1:-mac-samples}" && cd "${1:-mac-samples}" && pwd)
src=$out/src; mkdir -p "$src" "$out/apps"
# Darling's system is macOS 11; Xcode builds for 12 at the least.
target=12.0
clang -arch x86_64 -mmacosx-version-min=$target -framework CoreFoundation "$here/samples/hello.c" -o "$out/hello-c"
swiftc -target x86_64-apple-macos$target -O "$here/samples/count.swift" -o "$out/count-swift"
clang -arch x86_64 -mmacosx-version-min=$target -fobjc-arc -framework Cocoa "$here/samples/steps.m" -o "$out/steps-objc"

# The ported apps, at the commits of compat/ports, built as Xcode builds them.
opts=(-configuration Release ARCHS="x86_64 arm64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= SWIFT_VERSION=5 ENABLE_DEBUG_DYLIB=NO)
fetch() { # PORT-FOLDER-OR-REPO COMMIT
  local d="$src/$(basename "$1" .git)"
  [ -d "$d/.git" ] || git clone -q "$1" "$d"
  git -C "$d" checkout -q "$2"; echo "$d"
}
xcode() { # PROJECT SCHEME
  sed -i '' -E "s/MACOSX_DEPLOYMENT_TARGET = [0-9.]+;/MACOSX_DEPLOYMENT_TARGET = $target;/" "$1/project.pbxproj"
  xcodebuild -project "$1" -scheme "$2" -derivedDataPath "$out/build/$2" "${opts[@]}" build > "$out/build-$2.log" 2>&1 || { tail -5 "$out/build-$2.log"; return 1; }
}
for port in cows-bulls swift-find-files multi-tabbed; do
  (. "$here/../ports/$port/port.conf"; d=$(fetch "$REPO" "$COMMIT"); xcode "$d/$(dirname "$PROJECT")" "$NAME"
   cp -R "$out/build/$NAME/Build/Products/Release/$NAME.app" "$out/apps/")
done
# NetSpeed is one file, built as its README says.
(. "$here/../ports/net-speed/port.conf"; d=$(fetch "$REPO" "$COMMIT"); a="$out/apps/NetSpeed.app/Contents"; mkdir -p "$a/MacOS"
 swiftc -target x86_64-apple-macos$target "$d/main.swift" -o "$a/MacOS/NetSpeed" -framework Cocoa -O
 /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string NetSpeed" -c "Add :CFBundleIdentifier string org.larkspur.trial.NetSpeed" \
   -c "Add :CFBundlePackageType string APPL" -c "Add :LSUIElement bool true" "$a/Info.plist" >/dev/null)
# EasyTables' example with its Carthage libraries, built here instead of by Carthage.
(. "$here/../ports/easy-tables/port.conf"; d=$(fetch "$REPO" "$COMMIT"); mkdir -p "$d/Carthage/Build/Mac"
 for lib in $LIBRARIES; do
   module=${lib%%=*}; rest=${lib#*=}; repo=${rest%@*}; rest=${rest##*@}; commit=${rest%%:*}
   [ "$repo" = . ] && continue
   l=$(fetch "$repo" "$commit"); project=$(ls -d "$l"/*.xcodeproj | head -1)
   scheme=$(xcodebuild -list -project "$project" | awk '/Schemes:/{s=1;next} s&&NF{print $1}' | grep -E "^$module(-Mac)?$" | tail -1)
   xcode "$project" "$scheme"; cp -R "$out/build/$scheme/Build/Products/Release/$module.framework" "$d/Carthage/Build/Mac/"
 done
 xcode "$d/$(dirname "$PROJECT")" "$NAME"
 cp -R "$out/build/$NAME/Build/Products/Release/$NAME.app" "$out/apps/")
ls "$out" "$out/apps"
