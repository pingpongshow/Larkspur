#!/bin/bash
# Run a swift command in a package in the VM: swift.sh kit test
here="$(cd "$(dirname "$0")" && pwd)"; dir=$1; shift
"$here/sync.sh" && "$here/ssh.sh" "export PATH=/opt/swift/usr/bin:\$PATH PKG_CONFIG_PATH=/opt/larkspur/lib/pkgconfig:/usr/lib/larkspur/webkit/lib/pkgconfig; cd larkspur/$dir && swift $* --no-color-diagnostics 2>&1"
