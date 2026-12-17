#!/bin/bash
# Starts what tests of the menu bar's far end need: a computer that is only
# pretended (fake_system.py), a screen that can be dimmed, and two speakers
# and a microphone that do not exist.
pkill -f 'fake_system\.py' ; pkill -f 'fake_weather\.py' ; pkill -f 'dbus-daemon.*shell/system\.conf'
mkdir -p /tmp/shell/backlight/panel; echo 1000 >/tmp/shell/backlight/panel/max_brightness; echo 250 >/tmp/shell/backlight/panel/brightness; echo raw >/tmp/shell/backlight/panel/type
# A MacBook's keyboard light, as the SMC gives it.
mkdir -p /tmp/shell/leds/smc::kbd_backlight; echo 255 >/tmp/shell/leds/smc::kbd_backlight/max_brightness; echo 0 >/tmp/shell/leds/smc::kbd_backlight/brightness
cat >/tmp/shell/system.conf <<X
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig><type>system</type><listen>unix:path=/tmp/shell/system-bus</listen><auth>EXTERNAL</auth>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow receive_sender="*"/><allow own="*"/></policy></busconfig>
X
rm -f /tmp/shell/system-bus; dbus-daemon --config-file=/tmp/shell/system.conf --fork
setsid python3 "$(dirname "$0")/fake_system.py" unix:path=/tmp/shell/system-bus >/tmp/shell/fake.log 2>&1 </dev/null &
setsid python3 "$(dirname "$0")/fake_weather.py" 8765 >/dev/null 2>&1 </dev/null &
systemctl --user start pipewire pipewire-pulse wireplumber
for i in $(seq 50); do pactl info >/dev/null 2>&1 && break; sleep 0.1; done
pactl list short modules | awk '/larkspur_test/ { print $1 }' | xargs -r -n1 pactl unload-module
pactl load-module module-null-sink sink_name=larkspur_test_desk sink_properties=device.description=DeskSpeakers >/dev/null
pactl load-module module-null-sink sink_name=larkspur_test_head sink_properties=device.description=BigHeadphones >/dev/null
pactl load-module module-null-sink media.class=Audio/Source/Virtual sink_name=larkspur_test_mic channel_map=mono sink_properties=device.description=DeskMicrophone >/dev/null
# New ones take no settings until something has played.
for d in desk head; do head -c 40000 /dev/zero | timeout 5 pacat --raw -d larkspur_test_$d; pactl set-sink-volume larkspur_test_$d 50%; done
pactl set-default-sink larkspur_test_desk; pactl set-sink-mute larkspur_test_desk 0; pactl set-default-source larkspur_test_mic
for i in $(seq 50); do grep -q . /tmp/shell/fake.log && cat /tmp/shell/fake.log; DBUS_SYSTEM_BUS_ADDRESS=unix:path=/tmp/shell/system-bus busctl --system call larkspur.Fake /fake larkspur.Fake Run s 1 >/dev/null 2>&1 && exit 0; sleep 0.1; done
echo "the pretended computer did not start"; exit 1
