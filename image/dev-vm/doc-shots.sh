#!/bin/bash
# Pictures for the documentation: runs the tests that show each part of Larkspur in light appearance on a
# 4K screen at 2x, with our own apps in the Dock, and keeps where the windows were beside each picture.
# They land in .local/shots/doc_NAME; docs/images/make.py then picks and cuts them.
#   doc-shots.sh [NAME...]     only these, by the name of their test (calendar_test and so on)
# Needs a build (build.sh) and test-apps.sh to have run once in the VM. Takes about an hour.
cd "$(dirname "$0")"
export SKIP_BUILD=1 DOC_SHOTS=1 DOC_DOCK=1 LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2
only=" $* "
run() {  # run TEST [VARIABLES...]
  local t=$1; shift
  [ "$only" = "  " ] || [[ "$only" == *" $t "* ]] || return 0
  echo "== $t"; env "$@" ./test.sh "$t" "doc_${t%_test}" 2>&1 | grep -E "^FAIL|PASSED|FAILED" | tail -3
}
menus='GALLERY=menus exec $HOME/larkspur/apps/Gallery/.build/release/Gallery'
monitor='XDG_CONFIG_HOME=/tmp/shell/config exec $HOME/larkspur/apps/ActivityMonitor/.build/release/ActivityMonitor'

# Apps, each with the sample data its test makes.
for t in calculator clock weather_app dictionary fonts player music photos books mail print_center software snapshots; do
  run ${t}_test SHELL_BAR=1 APP="sleep infinity"
done
for t in system_information disk_utility logs; do run ${t}_test SHELL_BAR=1 FILES=1 APP="sleep infinity"; done
for t in calendar reminders contacts accounts; do run ${t}_test SHELL_BAR=1 FILES=1; done
run files_test SHELL_BAR=1 FILES=1
run files_previews_test SHELL_BAR=1 FILES=1
run apps_folder_test SHELL_BAR=1 FILES=1 FILES_CONFIG=/tmp/shell/config SHELL_ENV="HOME=/tmp/files-home CFFIXED_USER_HOME=/tmp/files-home"
run terminal_app_test SHELL_BAR=1 TERMINAL=1
run text_editor_test SHELL_BAR=1 EDITOR_HOME=1
run preview_test SHELL_BAR=1 PREVIEW_HOME=1 ARGS=Documents/Guide.pdf
run activity_monitor_test SHELL_BAR=1 APP="$monitor"
run screenshot_test SHELL_BAR=1 PREVIEW_HOME=1 CAPTURE=1 ARGS=Pictures/Scene.png
run print_pdf_test SHELL_BAR=1 FILES=1
./ssh.sh "[ -d /usr/lib/larkspur/webkit ]" </dev/null && run web_browser_test SHELL_BAR=1 APP="sleep infinity"

# The desktop and the shell.
run settings_test SHELL_BAR=1 STATUS=1 APP="$menus"
run settings_privacy_test SHELL_BAR=1 STATUS=1 APP="sleep 1"
run control_center_test SHELL_BAR=1 STATUS=1 APP="$menus"
run search_panel_test SHELL_BAR=1 FILES=1
run desktop_stacks_test SHELL_BAR=1 DESKTOP=1 APP="$menus"
run lock_test DBUS_SYSTEM_BUS_ADDRESS=unix:path=/tmp/shell/system-bus LARKSPUR_TEST_PASSWORD=larkspur SHELL_BAR=1 STATUS=1 \
  LARKSPUR_LOCK='$HOME/larkspur/apps/Login/.build/release/Login' APP="$menus"
run installer_test SHELL_BAR=1 APP="sleep infinity"
[ "$only" = "  " ] || [[ "$only" == *" welcome_test "* ]] && ./ssh.sh 'bash larkspur/tests/apps/welcome_setup.sh' </dev/null
run welcome_test LARKSPUR_SHELL=/tmp/welcome/start APP="sleep 1"
[ "$only" = "  " ] || [[ "$only" == *" recovery_test "* ]] && ./ssh.sh 'bash larkspur/tests/apps/welcome_setup.sh recovery' </dev/null
run recovery_test LARKSPUR_SHELL=/tmp/welcome/start APP="sleep 1"
# Last, as it opens the libraries that the tests of Music and Photos left.
run doc_scene_test SHELL_BAR=1 FILES=1 STATUS=1
