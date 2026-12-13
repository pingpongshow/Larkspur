#!/bin/bash
# Makes an app that can be dragged into the folder Applications.
#
#   make-app.sh PROGRAM NAME IDENTIFIER [--icon FILE.svg|.png] [--version 1.0] [--to FOLDER]
#               [--opens "Kind of document:ending,ending"]... [--scheme NAME]... [--copyright TEXT] [--category NAME]
#
# PROGRAM is for the processor of this computer. Call it again with --to the same
# folder and the program for another one to have both in one app. See docs/app-bundles.md.
set -euo pipefail
usage() { sed -n '2,9s/^# \{0,1\}//p' "$0"; exit 2; }
[ $# -ge 3 ] || usage
program=$1 name=$2 id=$3; shift 3
icon= version=1.0 to=. copyright= category= documents= schemes=
text() { printf %s "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
while [ $# -gt 1 ]; do
  case $1 in
  --icon) icon=$2 ;;
  --version) version=$2 ;;
  --to) to=$2 ;;
  --copyright) copyright=$2 ;;
  --category) category=$2 ;;
  --scheme) schemes+="<string>$(text "$2")</string>" ;;
  --opens)
    endings=$(for ending in $(tr , ' ' <<<"${2#*:}"); do printf '<string>%s</string>' "$(text "$ending")"; done)
    documents+="<dict><key>CFBundleTypeName</key><string>$(text "${2%%:*}")</string><key>CFBundleTypeExtensions</key><array>$endings</array></dict>" ;;
  *) usage ;;
  esac
  shift 2
done
[ $# = 0 ] || usage
[[ $id =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "An identifier is like com.example.notes: $id"; exit 2; }
case $name in */* | .*) echo "This name cannot be that of a file: $name"; exit 2 ;; esac
case $(readelf -h "$program" | sed -n 's/ *Machine: *//p') in
AArch64) processor=aarch64 ;;
*X86-64*) processor=x86_64 ;;
*) echo "$program is no program for a processor that Larkspur runs on."; exit 1 ;;
esac

app=$to/$name.app file=$(basename "$program")
mkdir -p "$app/Contents/Linux-$processor" "$app/Contents/Resources"
install -m755 "$program" "$app/Contents/Linux-$processor/$file"
# Our libraries are part of the system.
patchelf --set-rpath '$ORIGIN/../Libraries:/usr/lib/larkspur/lib' "$app/Contents/Linux-$processor/$file"
[ -z "$icon" ] || install -m644 "$icon" "$app/Contents/Resources/Icon.${icon##*.}"
{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<plist version="1.0"><dict>'
  line() { [ -z "$2" ] || echo "  <key>$1</key><string>$(text "$2")</string>"; }
  line CFBundleIdentifier "$id"
  line CFBundleName "$name"
  line CFBundleExecutable "$file"
  line CFBundleShortVersionString "$version"
  line NSHumanReadableCopyright "$copyright"
  line LSApplicationCategoryType "${category:+public.app-category.$category}"
  [ -z "$icon" ] || line CFBundleIconFile "Icon.${icon##*.}"
  [ -z "$documents" ] || echo "  <key>CFBundleDocumentTypes</key><array>$documents</array>"
  [ -z "$schemes" ] || echo "  <key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key><array>$schemes</array></dict></array>"
  echo '</dict></plist>'
} >"$app/Contents/Info.plist"
echo "$app"
