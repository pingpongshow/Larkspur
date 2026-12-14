# The welcome screen as the stick starts it, with an installer that only pretends.
#   welcome_setup.sh [recovery]    the second is what the recovery entry of a disk starts with
rm -rf /tmp/welcome; mkdir -p /tmp/welcome/config/larkspur /tmp/welcome/data
recovery=; [ "${1:-}" != recovery ] || recovery=1
cat >/tmp/welcome/installer <<X
#!/bin/sh
exec env LARKSPUR_RECOVERY=$recovery LARKSPUR_INSTALL_TOOL=$HOME/larkspur/tests/fake_install.py FAKE_INSTALL_ORDER=/tmp/welcome/order.json XDG_CONFIG_HOME=/tmp/welcome/config SWIFT_BACKTRACE=enable=yes,color=no,interactive=no $HOME/larkspur/apps/Installer/.build/release/Installer "\$@" 2>>/tmp/Installer.log
X
cat >/tmp/welcome/shell <<'X'
#!/bin/sh
exec env XDG_CONFIG_HOME=/tmp/welcome/config XDG_DATA_HOME=/tmp/welcome/data $HOME/larkspur/shell/.build/release/larkspur-shell
X
cat >/tmp/welcome/start <<'X'
#!/bin/sh
exec env LARKSPUR_WELCOME=/tmp/welcome/installer LARKSPUR_REAL_SHELL=/tmp/welcome/shell sh $HOME/larkspur/image/os/mkosi.extra/usr/lib/larkspur/bin/larkspur-live-shell
X
chmod +x /tmp/welcome/*; : >/tmp/Installer.log
rm -f "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/larkspur-welcomed"
