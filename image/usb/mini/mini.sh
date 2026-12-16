# mini.sh login | pic FILE | run CMD : the new system on the mini PC
# HOST comes from the environment, or from image/usb/.local/mini.conf (not in git): HOST=ADDRESS.
[ -n "${HOST:-}" ] || . "$(dirname "$0")/../.local/mini.conf"; export HOST; cd "$(dirname "$0")/../../.."; c=image/usb/connect.sh
case $1 in
login) $c ssh 'echo "127.0.1.1 larkspur" | sudo tee -a /etc/hosts >/dev/null 2>&1; printf "LARKSPUR_DEBUG=1\n%s\n" "'"${2:-}"'" | sudo tee /run/larkspur/session.env >/dev/null; sudo rm -f /run/larkspur-login/started; sudo systemctl restart larkspur; for _ in $(seq 40); do [ -S /run/user/1000/larkspur-debug.sock ] && break; sleep 0.5; done; sleep 5; pgrep -u larkspur -a larkspur-shell' </dev/null 2>&1 | grep -v "resolve host" ;;
pic) $c ssh 'XDG_RUNTIME_DIR=/run/user/1000 python3 /opt/larkspur/tests/mdbg.py shot /tmp/p.png && cat /tmp/p.png; rm -f /tmp/p.png' </dev/null >$2 ;;
run) $c ssh "export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1; $2" </dev/null 2>&1 | grep -v "resolve host" ;;
esac
