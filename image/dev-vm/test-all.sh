#!/bin/bash
# Every automated test, in every configuration. Takes about twenty minutes, so use it
# before a milestone. After a change, run only the tests it could affect.
# Needs test-apps.sh to have run once in the VM.
cd "$(dirname "$0")"; failed=0
run() { echo "== $1"; shift; env "$@" 2>&1 | grep -E "^FAIL|PASSED|FAILED|^round|rror|panic"; [ "${PIPESTATUS[0]}" = 0 ] || failed=1; }
echo "== unit tests"
./swift.sh kit test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "KIT: UNIT TESTS FAILED"; failed=1; }
./swift.sh system test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "SYSTEM: UNIT TESTS FAILED"; failed=1; }
./swift.sh shell test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "SHELL: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Login test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "LOGIN: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Installer test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "INSTALLER: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Snapshots test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "SNAPSHOTS: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Software test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "SOFTWARE: UNIT TESTS FAILED"; failed=1; }
./ssh.sh 'bash larkspur/tests/root_test.sh; sudo python3 larkspur/tests/snapshot_test.py larkspur/apps/Snapshots/.build/release/larkspur-snapshots-test' </dev/null | grep -vE "^PASS"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "SNAPSHOTS ON BTRFS: FAILED"; failed=1; }
./ssh.sh 'sudo python3 larkspur/tests/disk_test.py larkspur/apps/Installer/.build/release/larkspur-disk' </dev/null | grep -vE "^PASS"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "KEYS OF A DISK: FAILED"; failed=1; }
./swift.sh apps/Preview test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "PREVIEW: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Screenshot test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "SCREENSHOT: UNIT TESTS FAILED"; failed=1; }
for reader in pages picture; do ./ssh.sh "python3 larkspur/tests/${reader}_test.py" </dev/null | grep -vE "^PASS" ; [ "${PIPESTATUS[0]}" = 0 ] || { echo "READER OF ${reader}: FAILED"; failed=1; }; done
./swift.sh apps/Calculator test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "CALCULATOR: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Clock test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "CLOCK: UNIT TESTS FAILED"; failed=1; }
./swift.sh data test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "DATA: UNIT TESTS FAILED"; failed=1; }
./swift.sh media test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "MEDIA: UNIT TESTS FAILED"; failed=1; }
./swift.sh pages test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "PAGES: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Calendar test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "CALENDAR: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Reminders test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "REMINDERS: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Notes test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "NOTES: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Contacts test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "CONTACTS: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Player test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "PLAYER: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Music test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "MUSIC: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Photos test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "PHOTOS: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Books test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "BOOKS: UNIT TESTS FAILED"; failed=1; }
./swift.sh mailbox test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "MAIL LIBRARY: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Mail test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "MAIL: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Weather test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "WEATHER: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Dictionary test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "DICTIONARY: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Fonts test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "FONTS: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/SystemInformation test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "SYSTEM INFORMATION: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/DiskUtility test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "DISK UTILITY: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Logs test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "LOGS: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/PrintCenter test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "PRINT CENTER: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/TextEditor test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "TEXT EDITOR: UNIT TESTS FAILED"; failed=1; }
./swift.sh apps/Terminal test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "TERMINAL: UNIT TESTS FAILED"; failed=1; }
./ssh.sh 'cd larkspur/terminal && ~/.cargo/bin/cargo test -q 2>&1 | grep "test result"; [ ${PIPESTATUS[0]} = 0 ]' || failed=1
./ssh.sh 'cd larkspur/server && ~/.cargo/bin/cargo test -q 2>&1 | grep "test result"; [ ${PIPESTATUS[0]} = 0 ]' || failed=1
./ssh.sh 'cd larkspur/services/search && ~/.cargo/bin/cargo test -q 2>&1 | grep "test result"; [ ${PIPESTATUS[0]} = 0 ]' || failed=1
run "session, 1x" ./test.sh
./ssh.sh 'python3 ~/larkspur/tests/search_test.py --large' | grep -E "^FAIL|PASSED|FAILED" || failed=1
export SKIP_BUILD=1
./ssh.sh '~/build/graphics/graphics-test | tail -1' || failed=1
echo "== firewall"; ./ssh.sh 'python3 larkspur/tests/firewall_test.py | grep -E "^FAIL|PASSED|FAILED"; [ ${PIPESTATUS[0]} = 0 ]' </dev/null || failed=1
run "session, busy CPU" LOAD=1 ./test.sh session_test load
run "session, 4K at 2x" LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh session_test hidpi
run "session, 4K at 1.5x" LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=1.5 ./test.sh session_test fractional
run "session, no GPU" LARKSPUR_SOFTWARE=1 ./test.sh session_test software
run "session, dark" LARKSPUR_APPEARANCE=dark ./test.sh session_test dark
run "resizing, 4K at 2x" LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh resize_soak
for scale in 1 1.5 2; do run "pointer, ${scale}x" LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=$scale ./test.sh pointer_test; done
run "window kinds" APP="exec \$HOME/larkspur/apps/Gallery/.build/release/Gallery" ./test.sh windows_test
run "several screens" APP="exec \$HOME/larkspur/apps/Gallery/.build/release/Gallery" ./test.sh screens_test
gallery='exec $HOME/larkspur/apps/Gallery/.build/release/Gallery'
for page in text controls browser scrolling; do run "page: $page" APP="GALLERY=$page $gallery" ./test.sh ${page}_test; done
for page in controls browser; do run "accessibility of $page" APP_KIND=$page APP="GALLERY=$page $gallery" ./test.sh accessibility_controls_test; done
run "our title bars" APP="exec foot" ./test.sh title_bar_test
run "our title bars, 1.5x" LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=1.5 APP="exec foot" ./test.sh title_bar_test title_bar_fractional
run "frozen app" ./test.sh frozen_test
run "graphics restart" ./test.sh gpu_reset_test
run "hoarding app" ./test.sh flood_test
run "app in a container" ./test.sh container_test
run "input method crash" ./test-input-method.sh input_method_crash_test
run "X11 apps" APP="sleep infinity" ./test.sh x11_test
run "X11 apps, 4K at 2x" LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh x11_test x11_hidpi
run "random requests" ./test.sh fuzz
run "accessibility" ./test.sh accessibility_test
run "screen reader" ./test.sh orca_test
run "accents" XKB_DEFAULT_LAYOUT=us XKB_DEFAULT_VARIANT=intl LAYOUT=intl ./test.sh layout_test accents
run "Russian keyboard" XKB_DEFAULT_LAYOUT=ru LAYOUT=ru ./test.sh layout_test russian
run "Chinese input" ./test-input-method.sh
run "hostile app" ./test-input-method.sh hostile_test
run "another app's menus" APP="exec weston-terminal" ./test.sh menu_test
run "shortcuts in a terminal" APP="exec foot bash /home/dev/larkspur/tests/apps/terminal.sh" ./test.sh terminal_test
materials='exec $HOME/larkspur/apps/Materials/.build/release/Materials'
run "blur, 1x" APP="$materials" ./test.sh material_test
run "blur, 4K at 2x" LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$materials" ./test.sh material_test material_4k
run "blur, 4K at 1.5x, dark" LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=1.5 APP="$materials" ./test.sh material_test material_dark
for app in firefox chromium gtk electron; do run "Linux app: $app" APP="sleep infinity" APP_KIND=$app ./test.sh foreign_test $app; done
run "shortcuts of Files and Writer" APP="sleep infinity" ./test.sh rules_test
run "keyboard settings" SHELL_BAR=1 APP="exec foot cat -v" ./test.sh keyboard_test
run "keyboard settings, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="exec foot cat -v" ./test.sh keyboard_test keyboard_dark
menus='GALLERY=menus exec $HOME/larkspur/apps/Gallery/.build/release/Gallery'
run "menu bar" SHELL_BAR=1 APP="$menus" ./test.sh menu_bar_test
run "menu bar, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh menu_bar_test menu_bar_dark
for app in qt gtk3 gtk4 basic firefox; do run "menus of: $app" SHELL_BAR=1 APP="sleep infinity" APP_KIND=$app ./test.sh menu_apps_test menus_$app; done
run "window kinds below a menu bar" SHELL_BAR=1 APP="$gallery" ./test.sh windows_test windows_bar
run "Dock" SHELL_BAR=1 APP="$menus" ./test.sh dock_test
run "Dock, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh dock_test dock_dark
run "Dock: drops, full screen, several screens" SHELL_BAR=1 APP="$menus" ./test.sh dock_more_test
run "Dock, reduced motion" SHELL_BAR=1 LARKSPUR_REDUCE_MOTION=1 APP="$menus" ./test.sh dock_still_test
run "motion" SHELL_BAR=1 APP="$gallery" ./test.sh motion_test
run "motion, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$gallery" ./test.sh motion_test motion_dark
run "motion, no GPU" SHELL_BAR=1 LARKSPUR_SOFTWARE=1 APP="$gallery" ./test.sh motion_test motion_software
run "motion, reduced" SHELL_BAR=1 LARKSPUR_REDUCE_MOTION=1 APP_KIND=calm APP="$gallery" ./test.sh motion_test motion_calm
run "switching apps" SHELL_BAR=1 APP="$menus" ./test.sh switcher_test
run "switching apps, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh switcher_test switcher_dark
run "Overview" SHELL_BAR=1 APP="$menus" ./test.sh spaces_test
run "Overview, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh spaces_test spaces_dark
run "Overview, reduced motion" SHELL_BAR=1 LARKSPUR_REDUCE_MOTION=1 APP_KIND=calm APP="$menus" ./test.sh spaces_test spaces_calm
run "Overview, several screens" SHELL_BAR=1 APP="$menus" ./test.sh spaces_screens_test
run "wallpaper" SHELL_BAR=1 APP="sleep infinity" ./test.sh wallpaper_test
run "wallpaper, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh wallpaper_test wallpaper_dark
run "notifications" SHELL_BAR=1 STATUS=1 APP="$menus" ./test.sh notifications_test
run "notifications, 4K at 2x, dark" SHELL_BAR=1 STATUS=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh notifications_test notifications_dark
run "Control Center" SHELL_BAR=1 STATUS=1 APP="$menus" ./test.sh control_center_test
run "Control Center, 4K at 2x, dark" SHELL_BAR=1 STATUS=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh control_center_test control_center_dark
run "weather" SHELL_BAR=1 STATUS=1 APP="$menus" ./test.sh weather_test
run "weather, 4K at 2x, dark" SHELL_BAR=1 STATUS=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh weather_test weather_dark
run "settings" SHELL_BAR=1 STATUS=1 APP="$menus" ./test.sh settings_test
run "settings, 4K at 2x, dark" SHELL_BAR=1 STATUS=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh settings_test settings_dark
run "settings of the login window" SHELL_BAR=1 STATUS=1 APP="$menus" ./test.sh settings_lock_test
system='XDG_SESSION_ID=7 LARKSPUR_PASSWORD_HELPER=$HOME/larkspur/tests/apps/fake_password_helper.py'
run "settings of the whole computer" SHELL_BAR=1 STATUS=1 SHELL_ENV="$system" APP="$menus" ./test.sh settings_system_test
run "settings of the whole computer, 4K at 2x, dark" SHELL_BAR=1 STATUS=1 SHELL_ENV="$system" LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh settings_system_test settings_system_dark
run "disk encryption in Settings" SHELL_BAR=1 STATUS=1 APP="sleep 1" ./test.sh settings_disk_test
run "disk encryption in Settings, 4K at 2x, dark" SHELL_BAR=1 STATUS=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep 1" ./test.sh settings_disk_test settings_disk_dark
echo "== previews locked in"; ./ssh.sh 'python3 larkspur/tests/thumbnail_lock_test.py | grep -E "^FAIL|PASSED|FAILED"; [ ${PIPESTATUS[0]} = 0 ]' </dev/null || failed=1
run "login items in Settings" SHELL_BAR=1 STATUS=1 APP="sleep 1" ./test.sh settings_login_items_test
run "camera and microphone in Settings" SHELL_BAR=1 STATUS=1 APP="sleep 1" ./test.sh settings_privacy_test
run "software update" SHELL_BAR=1 STATUS=1 LARKSPUR_UPDATE_STATE=/tmp/shell/update/update.json ./test.sh settings_update_test
run "installer" SHELL_BAR=1 APP="sleep infinity" ./test.sh installer_test
for l in de fr es; do run "languages: $l" SHELL_BAR=1 DOC_DOCK=1 SHELL_ENV=LANG=${l}_$(echo $l | tr a-z A-Z).UTF-8 APP="sleep infinity" ./test.sh languages_test languages_$l; done
run "installer, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh installer_test installer_dark
./ssh.sh 'bash larkspur/tests/apps/welcome_setup.sh' </dev/null
run "welcome screen of the USB stick" LARKSPUR_SHELL=/tmp/welcome/start APP="sleep 1" ./test.sh welcome_test
./ssh.sh 'bash larkspur/tests/apps/welcome_setup.sh recovery' </dev/null
run "recovery" LARKSPUR_SHELL=/tmp/welcome/start APP="sleep 1" ./test.sh recovery_test
computer='DBUS_SYSTEM_BUS_ADDRESS=unix:path=/tmp/shell/system-bus LARKSPUR_TEST_PASSWORD=larkspur' login='$HOME/larkspur/apps/Login/.build/release/Login'
run "lock screen" $computer SHELL_BAR=1 STATUS=1 LARKSPUR_LOCK="$login" APP="$menus" ./test.sh lock_test
run "lock screen, several screens" $computer SHELL_BAR=1 STATUS=1 LARKSPUR_LOCK="$login" APP="$menus" ./test.sh lock_screens_test
run "lock screen, right to left" $computer SHELL_BAR=1 STATUS=1 LARKSPUR_LOCK="env LANG=ar_EG.UTF-8 $login" APP="$menus" ./test.sh lock_test lock_rtl
run "lock screen, 4K at 2x, dark" $computer SHELL_BAR=1 STATUS=1 LARKSPUR_LOCK="$login" LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh lock_test lock_dark
./ssh.sh 'bash larkspur/tests/apps/login_setup.sh' </dev/null
run "login screen" $computer LARKSPUR_LOGIN=1 LARKSPUR_LOCK="env GREETD_SOCK=/tmp/shell/greetd.sock LARKSPUR_LOGIN_STATE=/tmp/shell LARKSPUR_LOGIN_WINDOW=/tmp/shell/login-window.json $login" APP=true ./test.sh login_test
run "printers" SHELL_BAR=1 APP="sleep infinity" ./test.sh printers_test
run "sounds" SHELL_BAR=1 APP="sleep infinity" ./test.sh sound_test
run "Files" SHELL_BAR=1 FILES=1 ./test.sh files_test
run "Files, 4K at 2x, dark" SHELL_BAR=1 FILES=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh files_test files_dark
run "files on the desktop" SHELL_BAR=1 DESKTOP=1 APP="$menus" ./test.sh desktop_test
run "files on the desktop, 4K at 2x, dark" SHELL_BAR=1 DESKTOP=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="$menus" ./test.sh desktop_test desktop_dark
run "stacks on the desktop" SHELL_BAR=1 DESKTOP=1 APP="$menus" ./test.sh desktop_stacks_test
run "Files with other apps" SHELL_BAR=1 FILES=1 ./test.sh files_system_test
run "Files: disks and servers" SHELL_BAR=1 FILES=1 ./test.sh files_places_test
run "Files: Go to Folder" SHELL_BAR=1 FILES=1 ./test.sh go_to_folder_test
run "Files: previews" SHELL_BAR=1 FILES=1 ./test.sh files_previews_test
run "Home: tabs, gallery, preview, Customize Folder" SHELL_BAR=1 FILES=1 ./test.sh home_test
run "searching in Files" SHELL_BAR=1 FILES=1 ./test.sh files_search_test
run "searching in Files, 4K at 2x, dark" SHELL_BAR=1 FILES=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh files_search_test files_search_dark
run "search" SHELL_BAR=1 FILES=1 ./test.sh search_panel_test
run "search, 4K at 2x, dark" SHELL_BAR=1 FILES=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh search_panel_test search_dark
run "text with many lines" APP='GALLERY=text exec $HOME/larkspur/apps/Gallery/.build/release/Gallery' ./test.sh text_test
run "Open and Save dialogs in GTK and Qt apps" SHELL_BAR=1 FILES=1 ./test.sh file_dialog_test
run "Open and Save dialogs, 4K at 2x, dark" SHELL_BAR=1 FILES=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh file_dialog_test file_dialog_dark
run "Terminal" SHELL_BAR=1 TERMINAL=1 ./test.sh terminal_app_test
run "Terminal, 4K at 2x, dark" SHELL_BAR=1 TERMINAL=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh terminal_app_test terminal_dark
run "Text Editor" SHELL_BAR=1 EDITOR_HOME=1 ./test.sh text_editor_test
run "Text Editor, 4K at 2x, dark" SHELL_BAR=1 EDITOR_HOME=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh text_editor_test text_editor_dark
run "Preview" SHELL_BAR=1 PREVIEW_HOME=1 ARGS=Documents/Guide.pdf ./test.sh preview_test
run "Preview, 4K at 2x, dark" SHELL_BAR=1 PREVIEW_HOME=1 ARGS=Documents/Guide.pdf LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh preview_test preview_dark
run "printing from Preview" SHELL_BAR=1 PREVIEW_HOME=1 ARGS=Documents/Protected.pdf ./test.sh preview_print_test
run "Print to PDF without a printer" SHELL_BAR=1 FILES=1 ./test.sh print_pdf_test
run "Print to PDF, dark" SHELL_BAR=1 FILES=1 LARKSPUR_APPEARANCE=dark ./test.sh print_pdf_test print_pdf_dark
run "Alarms that wake the computer" SHELL_BAR=1 APP="sleep infinity" ./test.sh wake_alarm_test
run "Printing web pages" SHELL_BAR=1 FILES=1 ./test.sh browser_print_test
run "screenshots" SHELL_BAR=1 PREVIEW_HOME=1 CAPTURE=1 ARGS=Pictures/Scene.png ./test.sh screenshot_test
run "another app shows the screen" SHELL_BAR=1 CAPTURE=1 APP="sleep infinity" ./test.sh sharing_test
run "another app controls the computer" SHELL_BAR=1 STATUS=1 CAPTURE=1 APP="sleep infinity" ./test.sh remote_control_test
run "Applications and Utilities" SHELL_BAR=1 FILES=1 FILES_CONFIG=/tmp/shell/config SHELL_ENV="HOME=/tmp/files-home CFFIXED_USER_HOME=/tmp/files-home" ./test.sh apps_folder_test
run "apps at rest" SHELL_BAR=1 APP="sleep infinity" ./test.sh idle_test
monitor='XDG_CONFIG_HOME=/tmp/shell/config exec $HOME/larkspur/apps/ActivityMonitor/.build/release/ActivityMonitor'
run "Activity Monitor" SHELL_BAR=1 APP="$monitor" ./test.sh activity_monitor_test
run "Activity Monitor, 4K at 2x, dark" SHELL_BAR=1 APP="$monitor" LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh activity_monitor_test monitor_dark
run "screenshots, 4K at 1.5x, dark" SHELL_BAR=1 PREVIEW_HOME=1 CAPTURE=1 ARGS=Pictures/Scene.png LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=1.5 ./test.sh screenshot_test screenshot_dark
run "screenshots, several screens" SHELL_BAR=1 PREVIEW_HOME=1 CAPTURE=1 ARGS=Pictures/Scene.png ./test.sh screenshot_screens_test
run "Calculator" SHELL_BAR=1 APP="sleep infinity" ./test.sh calculator_test
run "Calculator, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh calculator_test calculator_dark
run "Clock" SHELL_BAR=1 APP="sleep infinity" ./test.sh clock_test
run "Weather app" SHELL_BAR=1 APP="sleep infinity" ./test.sh weather_app_test
run "Dictionary" SHELL_BAR=1 APP="sleep infinity" ./test.sh dictionary_test
run "Fonts" SHELL_BAR=1 APP="sleep infinity" ./test.sh fonts_test
run "System Information" FILES=1 SHELL_BAR=1 APP="sleep infinity" ./test.sh system_information_test
run "About This Computer" SHELL_BAR=1 APP="sleep infinity" ./test.sh about_test
run "Disk Utility" FILES=1 SHELL_BAR=1 APP="sleep infinity" ./test.sh disk_utility_test
run "Logs" FILES=1 SHELL_BAR=1 APP="sleep infinity" ./test.sh logs_test
run "Print Center" SHELL_BAR=1 APP="sleep infinity" ./test.sh print_center_test
run "Clock, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh clock_test clock_dark
run "Weather app, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh weather_app_test weather_app_dark
run "Dictionary, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh dictionary_test dictionary_dark
run "Fonts, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh fonts_test fonts_dark
run "System Information, 4K at 2x, dark" FILES=1 SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh system_information_test system_information_dark
run "Disk Utility, 4K at 2x, dark" FILES=1 SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh disk_utility_test disk_utility_dark
run "Logs, 4K at 2x, dark" FILES=1 SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh logs_test logs_dark
run "Calendar" SHELL_BAR=1 FILES=1 ./test.sh calendar_test
run "Reminders" SHELL_BAR=1 FILES=1 ./test.sh reminders_test
run "Notes" SHELL_BAR=1 FILES=1 ./test.sh notes_test
run "Contacts" SHELL_BAR=1 FILES=1 ./test.sh contacts_test
run "accounts on a server" SHELL_BAR=1 FILES=1 ./test.sh accounts_test
run "Player" SHELL_BAR=1 APP="sleep infinity" ./test.sh player_test
run "Player, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh player_test player_dark
run "Music" SHELL_BAR=1 APP="sleep infinity" ./test.sh music_test
run "Photos" SHELL_BAR=1 APP="sleep infinity" ./test.sh photos_test
run "Books" SHELL_BAR=1 APP="sleep infinity" ./test.sh books_test
run "Software" SHELL_BAR=1 APP="sleep infinity" ./test.sh software_test
run "Snapshots" SHELL_BAR=1 FILES=1 APP="sleep infinity" ./test.sh snapshots_test
# Where the engine for it was built, see image/webkit/build.sh.
./ssh.sh "[ -d /usr/lib/larkspur/webkit ]" </dev/null && {
  ./swift.sh web test | grep -E "Test run|✘|error:"; ./swift.sh apps/Browser test | grep -E "Test run|✘|error:"; [ "${PIPESTATUS[0]}" = 0 ] || { echo "BROWSER: UNIT TESTS FAILED"; failed=1; }
  run "Browser" SHELL_BAR=1 APP="sleep infinity" ./test.sh web_browser_test
  run "Browser extensions" SHELL_BAR=1 APP="sleep infinity" ./test.sh browser_extensions_test
  run "Browser and the system" SHELL_BAR=1 STATUS=1 APP="sleep infinity" ./test.sh web_system_test
  run "Browser, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh web_browser_test browser_dark
  run "Browser as Safari" SHELL_BAR=1 APP="sleep infinity" ./test.sh browser_tabs_test
  run "Browser and pop-up windows" SHELL_BAR=1 APP="sleep infinity" ./test.sh browser_popups_test
  run "Browser as Safari, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh browser_tabs_test browser_tabs_dark
}
run "Questions of the keyring" SHELL_BAR=1 APP="sleep infinity" ./test.sh keyring_test
run "Mail" SHELL_BAR=1 APP="sleep infinity" ./test.sh mail_test
run "Music, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh music_test music_dark
run "Photos, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh photos_test photos_dark
run "Books, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh books_test books_dark
run "Mail, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh mail_test mail_dark
run "alerts of the calendar and reminders" SHELL_BAR=1 STATUS=1 APP="sleep infinity" ./test.sh book_alerts_test
for t in calendar reminders contacts accounts; do run "$t, 4K at 2x, dark" SHELL_BAR=1 FILES=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 ./test.sh ${t}_test ${t}_dark; done
run "Print Center, 4K at 2x, dark" SHELL_BAR=1 LARKSPUR_APPEARANCE=dark LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2 APP="sleep infinity" ./test.sh print_center_test print_center_dark
run "Terminal with Files and search" SHELL_BAR=1 FILES=1 ./test.sh terminal_system_test
[ $failed = 0 ] && echo "EVERYTHING PASSED" || echo "SOMETHING FAILED"
exit $failed
