# Developing Larkspur

How the source is organized, how to build and test it, and how to make an image.

## The source

| Folder | What it is | Language |
|---|---|---|
| `server/` | The window server: Wayland compositor, input, the Dock's and windows' drawing, Overview, screen sharing, the screen reader's keyboard access | Rust ([Smithay](https://github.com/Smithay/smithay)) |
| `graphics/` | The drawing library on Skia: shapes, text, images, blur, film frames | C++ with a C interface |
| `kit/` | **LarkspurKit**, the toolkit every app uses: windows, views, controls, menus, text, accessibility, translations (`tr()`) | Swift |
| `system/` | Shared services for apps: settings, file types, dialogs, printing, app bundles, keyboard, weather, units | Swift |
| `shell/` | The menu bar, the Dock, Control Center, notifications, Search, the lock screen, portals | Swift |
| `apps/` | The 32 apps, one Swift package each | Swift |
| `data/`, `mailbox/`, `media/`, `web/`, `pages/` | Libraries for contacts and calendars (CalDAV, CardDAV), mail (IMAP, SMTP), sound and film, the WebKit browser engine, and PDF | Swift and C |
| `services/`, `terminal/` | Background services (search index, firewall, wake alarms, the locked-down document reader) and the terminal emulator core | C, Rust |
| `compat/` | AppKit for Larkspur, porting tools, sample ports, and Darling integration | Swift, Python |
| `protocols/` | Larkspur's own Wayland protocols | XML |
| `artwork/` | Icons, wallpapers, sounds, pointers and the program that draws them | |
| `languages/` | Translations: German, French and Spanish catalogs | |
| `image/` | Everything that makes the installable system and the test machines | Shell, mkosi |
| `tests/` | End-to-end tests that drive the real desktop | Python |
| `docs/` | These documents and [the user guide](guide/README.md) | |

[PLAN.md](../PLAN.md) explains the design and the reasons behind it.

## What a build needs

- **Debian 13** (trixie), arm64 or x86-64. Larkspur is developed in a virtual machine, so the
  computer you edit on can be anything.
- **Swift 6.4.3** and stable **Rust**. `image/dev-vm/toolchains.sh` installs both and checks their
  signatures.
- The Debian packages that `image/dev-vm/provision.sh` installs (compilers, Wayland, Mesa, ICU,
  HarfBuzz, CUPS and others).
- **WebKit** for Browser, built as a Debian package by `image/webkit/build.sh`. It takes hours,
  once per version.

Swift 6.4.3 has a bug with two closures in one stored-property statement: declare such
properties separately.

## The development VM

The scripts in `image/dev-vm` run on the computer you edit on and work in a Debian VM:

| Script | What it does |
|---|---|
| `create.sh` | Makes the arm64 VM `larkspur-dev` in [UTM](https://mac.getutm.app/) from Debian's cloud image, with an SSH key in `~/.larkspur/dev-vm`, outside the project |
| `provision.sh`, `toolchains.sh` | Run inside the VM once: packages, Swift and Rust |
| `sync.sh` | Copies the source into the VM (`~/larkspur`); build results stay there |
| `ssh.sh 'command'` | Runs a command in the VM |
| `build.sh` | Syncs, then builds the graphics library, the server, kit, system, shell and every app |
| `test.sh NAME` | Runs one end-to-end test from `tests/` in a fresh session (see below) |
| `test-all.sh` | Every test in every configuration, about twenty minutes |

`image/x86-vm` has the same scripts for an x86-64 VM on a Linux server with QEMU and KVM. It
reads the server's address from the `VM_HOST` variable or `image/x86-vm/.local/host.conf`, and
keeps everything in one folder there.

Any other Debian 13 machine works too: run `provision.sh` and `toolchains.sh` on it and follow the
steps of `build.sh` by hand.

### Building one part

```bash
image/dev-vm/sync.sh
image/dev-vm/ssh.sh 'cd larkspur/apps/Calculator && swift build -c release'
image/dev-vm/ssh.sh 'cd larkspur/server && ~/.cargo/bin/cargo build --release'
```

Swift builds need `PATH=/opt/swift/usr/bin:$PATH` and
`PKG_CONFIG_PATH=/opt/larkspur/lib/pkgconfig:/usr/lib/larkspur/webkit/lib/pkgconfig`.

## Tests

- **Unit tests** are in each package: `swift test` in `kit`, `system`, `shell`, apps and
  libraries; `cargo test` in `server`.
- **End-to-end tests** in `tests/` start the window server in the VM, open apps, and drive them
  with the keyboard, the pointer, and the accessibility tree a screen reader uses. They save
  screenshots to `image/dev-vm/.local/shots/TEST/` and print `ALL PASSED` or each failure.

```bash
cd image/dev-vm
SKIP_BUILD=1 SHELL_BAR=1 ./test.sh calculator_test
```

| Variable | Effect |
|---|---|
| `SKIP_BUILD=1` | Use the last build |
| `SHELL_BAR=1` | Start the menu bar and Dock, with settings of their own |
| `FILES=1` | Start Files with a test home folder |
| `STATUS=1` | A simulated computer with Wi-Fi, Bluetooth and a battery |
| `LARKSPUR_MODE=3840x2160 LARKSPUR_SCALE=2` | A 4K screen at 2x |
| `LARKSPUR_APPEARANCE=dark` | Dark appearance |

Only one test runs at a time; they share the VM's screen.

`tests/languages_check.py` finds interface text that isn't marked for translation, and catalogs
that miss a string.

## Building an image

```bash
image/os/build.sh x86-64     # or arm64
image/os/build.sh x86-64 fetch
```

The first command builds everything for that processor in the VM, packages it, and makes the
installable image with [mkosi](https://github.com/systemd/mkosi). The second copies it to
`image/os/.local/larkspur-x86-64.img` and checks it. Write it to a stick as described in
[Installing Larkspur](guide/install.md#making-a-usb-stick).

- `image/os/test-update.sh` installs the image in an emulated PC with Secure Boot and tests
  updates, going back, snapshots, backups and recovery.
- On x86-64 the image includes Broadcom's Wi-Fi driver for chips that have no open driver.
  `image/os/broadcom/fetch.sh` gets its source from Debian and checks it, `mkosi.build.chroot`
  compiles it for the image's kernel, and `broadcom/wl.rules` gives it only those chips. Its
  license allows passing it on unchanged, for use with Broadcom chips, with Broadcom's terms
  alongside. Every image carries them in `/usr/share/doc/broadcom-wl/copyright`. Read them
  before you publish an image, because whoever passes the driver on agrees to them.
- `image/usb/` makes a test system that starts from a stick and never touches the PC's drives,
  for trying hardware. See [usb.md](usb.md).
- Updates are signed with an Ed25519 key named by `UPDATE_KEY`; their address is
  `UPDATE_ADDRESS`. See [updates.md](updates.md).

## Signing apps

`image/signing/larkspur-sign` makes developer keys, vouches for developers, and signs app
bundles. See [app-bundles.md](app-bundles.md).

## Porting AppKit apps

`compat/AppKit` is a source-compatible AppKit for Larkspur. Many open-source apps written with
AppKit build with few or no changes; `compat/portkit` converts their resources, and
`compat/ports` has examples. See [phase5.md](phase5.md).

## Translations

Interface text is marked with `tr("…")` and looked up in `languages/LANG/MODULE.json`.
Placeholders can change order, and plurals follow the rules of each language. To add a language,
copy a catalog folder, translate it, and run `tests/languages_check.py`. [languages.md](languages.md) has
the details and the conventions of each language.

## Conventions

- Windows are solid. Only floating things blur: the Dock, menus, panels and notifications.
- Every control describes itself for the screen reader; tests use that description.
- Text in the interface is short, plain and translatable. No jargon where a plain word works.
- After a change, run the tests it could affect; run `test-all.sh` before a milestone.
