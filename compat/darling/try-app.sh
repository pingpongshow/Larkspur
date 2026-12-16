#!/bin/bash
# Runs ON THE x86-64 VM: tries a Darwin program or .app through Darling on a private X server and
# keeps its output, its windows and a picture of the screen in ~/darwin/out.
#   compat/darling/try-app.sh PROGRAM-OR-APP [SECONDS] [LOG-LINES]
#   CLICKS="x,y x,y" clicks after SECONDS; XVFB_ARGS adds options to Xvfb.
# Uses Xvfb, xdotool, xwd and ImageMagick (apt install xvfb xdotool x11-apps imagemagick).
set -u
cd ~/darwin; mkdir -p out; name=$(basename "$1" .app); exe=$1
[ -d "$1" ] && exe="$1/Contents/MacOS/$(python3 -c "import plistlib,sys; print(plistlib.load(open(sys.argv[1],'rb'))['CFBundleExecutable'])" "$1/Contents/Info.plist")"
Xvfb :5 -screen 0 1280x800x24 -nolisten tcp ${XVFB_ARGS:-} >/dev/null 2>&1 & xpid=$!
sleep 2
DISPLAY=:5 setsid darling shell "./$exe" > out/$name.log 2>&1 & pid=$!
sleep ${2:-30}
for c in ${CLICKS:-}; do DISPLAY=:5 xdotool mousemove ${c%,*} ${c#*,} click 1; sleep 2; done
DISPLAY=:5 xwd -root -silent | convert xwd:- out/$name.png 2>/dev/null
DISPLAY=:5 xwininfo -root -tree 2>/dev/null | grep -E '^ +0x' > out/$name.windows
kill -- -$pid 2>/dev/null; sleep 1; kill -9 -- -$pid 2>/dev/null
kill $xpid; wait 2>/dev/null
echo "== $name: windows:"; head -5 out/$name.windows; echo "-- log:"; grep -v "shader cache" out/$name.log | tail -${3:-8}
