#!/usr/bin/env python3
"""Makes the pictures of the documentation from what image/dev-vm/doc-shots.sh took.

  docs/images/make.py [NAME...]

Each picture is a frame of a test: cut to one app's windows with their shadow at full resolution, or the
whole screen made smaller. The tests leave beside each frame where the windows were. Needs ImageMagick."""
import json, os, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SHOTS = os.path.join(HERE, "../../image/dev-vm/.local/shots")
MARGIN = 40      # points around a window, for its shadow
SCREEN = 2560    # width of pictures of the whole screen

# name: (folder, frame, what): what is the program whose windows to show, "screen", or (x, y, w, h) as parts
# of the screen.
PICTURES = {
    "desktop": ("doc_doc_scene", "01-desktop", "screen"),
    "dock": ("doc_doc_scene", "02-dock", (0.18, 0.80, 0.64, 0.20)),
    "overview": ("doc_doc_scene", "03-overview", "screen"),
    "app-switcher": ("doc_doc_scene", "04-switcher", (0.15, 0.30, 0.70, 0.40)),
    "search": ("doc_doc_scene", "05-search", (0.22, 0.12, 0.56, 0.62)),
    "control-center": ("doc_control_center", "2-control", (0.62, 0.0, 0.38, 0.70)),
    "desktop-stacks": ("doc_desktop_stacks", "02-stacked", "screen"),
    "lock": ("doc_lock", "1-locked", "screen"),
    "welcome": ("doc_welcome", "1-welcome", "screen"),
    "recovery": ("doc_recovery", "1-start", "screen"),
    "installer": ("doc_installer", "05-disks", "Installer"),
    "files": ("doc_files", "08-list", "Files"),
    "quick-preview": ("doc_files_previews", "quick-look", "screen"),
    "applications": ("doc_apps_folder", "01-applications", "Files"),
    "browser": ("doc_web_browser", "tabs", "Browser"),
    "mail": ("doc_mail", "3-conversation", "Mail"),
    "calendar": ("doc_calendar", "5-week", "Calendar"),
    "reminders": ("doc_reminders", "1-today", "Reminders"),
    "contacts": ("doc_contacts", "2-card", "Contacts"),
    "photos": ("doc_photos", "library", "Photos"),
    "music": ("doc_music", "album", "Music"),
    "player": ("doc_player", "film", "Player"),
    "books": ("doc_books", "turning", "Books"),
    "preview": ("doc_preview", "04-highlight", "Preview"),
    "text-editor": ("doc_text_editor", "13-code", "TextEditor"),
    "calculator": ("doc_calculator", "7-scientific", "Calculator"),
    "clock": ("doc_clock", "1-world", "Clock"),
    "weather": ("doc_weather_app", "3-weather", "Weather"),
    "dictionary": ("doc_dictionary", "3-lavender", "Dictionary"),
    "fonts": ("doc_fonts", "2-samples", "Fonts"),
    "screenshot": ("doc_screenshot", "08-options", "screen"),
    "software": ("doc_software", "1-start", "Software"),
    "snapshots": ("doc_snapshots", "1-start", "Snapshots"),
    "terminal": ("doc_terminal_app", "02-colours", "Terminal"),
    "activity-monitor": ("doc_activity_monitor", "01-cpu", "ActivityMonitor"),
    "disk-utility": ("doc_disk_utility", "1-computer", "DiskUtility"),
    "print-center": ("doc_print_center", "1-waiting", "PrintCenter"),
    "print-dialog": ("doc_print_pdf", "1-dialog", "TextEditor"),
    "system-information": ("doc_system_information", "1-overview", "SystemInformation"),
    "logs": ("doc_logs", "1-all", "Logs"),
    "settings": ("doc_settings", "04-purple", "Settings"),
    "settings-network": ("doc_settings", "13-network", "Settings"),
    "settings-accounts": ("doc_accounts", "4-added", "Settings"),
    "settings-privacy": ("doc_settings_privacy", "1-page", "Settings"),
}

def magick(*args): subprocess.run(["magick", *map(str, args)], check=True)

def make(name, folder, frame, what):
    source = os.path.join(SHOTS, folder, frame + ".png")
    if not os.path.exists(source): return print(f"{name}: no {folder}/{frame}.png")
    out = os.path.join(HERE, name + ".png")
    size = subprocess.run(["magick", "identify", "-format", "%w %h", source], capture_output=True, text=True, check=True).stdout
    W, H = map(int, size.split())
    if what == "screen":
        magick(source, "-resize", f"{SCREEN}x", "-strip", "-define", "png:compression-level=9", out)
    else:
        if isinstance(what, tuple):
            x, y, w, h = (round(v * s) for v, s in zip(what, (W, H, W, H)))
        else:
            facts = json.load(open(source[:-4] + ".json"))
            screen_w = float(facts["screen"].split()[0]); scale = W / screen_w
            frames = [f for f in facts["windows"] if f[5] == what and f[4] not in ("hidden", "minimized")]
            if not frames: return print(f"{name}: no window of {what} in {folder}/{frame}")
            left = min(f[0] for f in frames) - MARGIN; top = min(f[1] for f in frames) - MARGIN
            right = max(f[0] + f[2] for f in frames) + MARGIN; bottom = max(f[1] + f[3] for f in frames) + MARGIN
            x, y = max(0, round(left * scale)), max(0, round(top * scale))
            w, h = min(W, round(right * scale)) - x, min(H, round(bottom * scale)) - y
        magick(source, "-crop", f"{w}x{h}+{x}+{y}", "+repage", "-strip", "-define", "png:compression-level=9", out)
    print(f"{name}: {folder}/{frame}")

if __name__ == "__main__":
    for name in sys.argv[1:] or PICTURES:
        make(name, *PICTURES[name])
