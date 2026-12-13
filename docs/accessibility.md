# Accessibility

Phase 1, step 1. Finished 2026-12-12, tested in the development VM: the Orca screen reader
reads and operates the Hello app.

## How it works

- **Views describe themselves.** Every control has an `accessibility` description: role, name,
  value, actions and text (`kit/Sources/LarkspurKit/Accessibility.swift`). An app only adds
  `accessibilityLabel` where a name cannot be known, as for a picture.
- **AccessKit** (0.24.0, MIT or Apache-2.0) passes the descriptions to AT-SPI, the Linux
  accessibility service. Nothing is reported until assistive software runs.
- **Text counts characters as people do.** An emoji or accented letter is one. Passwords are
  reported as dots, without word positions.
- **The window server lets the screen reader hear the keyboard**
  (`server/src/screen_reader.rs`), through `org.freedesktop.a11y.KeyboardMonitor`, the interface
  that other desktops share. Orca's commands then work everywhere and never reach the app. Only
  the owner of the bus name `org.gnome.Orca.KeyboardMonitor` is accepted.

## Tests

- `tests/accessibility_test.py` operates the app only through what it says about itself.
- `tests/orca_test.py` runs the real Orca and checks what it says. A stand-in voice
  (`tests/silent_voice/`) writes the speech down, as the VM has no sound.

## Known gaps

- The screen reader is switched on in Settings, under Accessibility. There is no key for it yet, and somebody
  who needs it from the start cannot find that page without help.
- Orca will not start unless `DISPLAY` is set. Sessions set it now that X11 apps are
  supported; the test still uses a false one.
- Orca claims Option-Shift-Left for moving in tables, which blocks selecting by word with the
  keyboard while it runs. It needs Larkspur settings of its own.
- Any program outside a sandbox could take Orca's bus name and listen to the keyboard. Other
  desktops have the same weakness; close it with app permissions.
- Not tried with a braille display, a real voice, or people who depend on a screen reader.
