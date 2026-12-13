#!/bin/bash
# Starts what the test of the login screen needs: the pretended computer and a
# pretended greetd. The user "dev" was the last one here.
rm -rf /tmp/shell; mkdir -p /tmp/shell; here="$(dirname "$0")"
bash "$here/status_setup.sh" || exit 1
echo dev >/tmp/shell/last
pkill -f 'python3 .*fake_greetd\.py'
setsid python3 "$here/fake_greetd.py" /tmp/shell/greetd.sock /tmp/shell/greetd.log >/dev/null 2>&1 </dev/null &
for i in $(seq 50); do [ -S /tmp/shell/greetd.sock ] && exit 0; sleep 0.1; done; exit 1
