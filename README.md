<p align="center">
  <img src="docs/images/desktop.png" alt="The Larkspur desktop" width="100%">
</p>

<h1 align="center">Larkspur</h1>

<p align="center">
  <b>A calm, complete desktop operating system on Debian.</b><br>
  Its own window server, toolkit, desktop and apps, designed together, and room for the Linux apps you already use.
</p>

<p align="center">
  <a href="docs/guide/install.md">Install</a> ·
  <a href="docs/guide/README.md">Help</a> ·
  <a href="docs/development.md">Build from source</a> ·
  <a href="PLAN.md">Design</a>
</p>

---

## Why Larkspur

Most Linux desktops put together parts made by different people for different purposes. Larkspur
builds the parts you touch every day as one system: the window server, the toolkit, the menu bar
and Dock, and the apps. A shortcut, a menu, a dialog and a drag work the same everywhere, and the
system feels quiet, quick and finished.

Underneath it is Debian 13: its kernel, drivers, firmware, and decades of hard-won stability.

## Highlights

- **A desktop built as one piece.** A global menu bar for every app, Linux apps included. A glass
  Dock that magnifies, with folders as stacks. Overview with any number of desktops, Control
  Center, notifications, and Search (⌘Space) for apps, files, settings, sums and definitions.
- **32 apps that belong together.** Home (the file browser), Browser, Mail, Calendar, Reminders, Contacts, Photos,
  Music, Player, Books, Preview, Text Editor, Terminal, Calculator, Clock, Weather, Dictionary,
  Fonts, Screenshot, Software, Snapshots, Settings, Activity Monitor, Disk Utility, Print Center,
  System Information, Logs and more.
- **Linux apps fit in.** Their menus appear in the menu bar, ⌘ shortcuts are translated for them,
  and they use Larkspur's dialogs, notifications, icons and pointers. Thousands more apps come from
  Flathub through **Software**.
- **Safe to update.** The system is read-only and lives in two places: an update goes into the one
  that isn't running, and if it doesn't start, the previous version comes back by itself. Every
  update is signed.
- **Your files, kept.** Hourly snapshots of every home folder, encrypted backup disks, and a
  recovery system for a forgotten password or a damaged disk.
- **Private by design.** Disk encryption with one password at start-up, apps in containers that see
  only what you give them, no app can watch the screen or keyboard of another, a firewall, signed
  apps, and no tracking of any kind.
- **For everyone.** A screen reader that can operate every control, full keyboard access, reduced
  motion, and the interface in English, German, French and Spanish.
- **Sharp on every screen.** Fractional scaling, HDR film playback, night light, and several screens
  with their own desktops.

## Screenshots

| | |
|:---:|:---:|
| ![Home](docs/images/files.png) **Home** | ![Overview](docs/images/overview.png) **Overview** |
| ![Mail](docs/images/mail.png) **Mail** | ![Calendar](docs/images/calendar.png) **Calendar** |
| ![Photos](docs/images/photos.png) **Photos** | ![Music](docs/images/music.png) **Music** |
| ![Browser](docs/images/browser.png) **Browser** | ![Settings](docs/images/settings.png) **Settings** |
| ![Control Center](docs/images/control-center.png) **Control Center** | ![Search](docs/images/search.png) **Search** |
| ![Weather](docs/images/weather.png) **Weather** | ![Terminal](docs/images/terminal.png) **Terminal** |

More in the [help pages](docs/guide/apps.md).

## Install

Larkspur runs on 64-bit PCs with UEFI (Intel or AMD) and on 64-bit ARM computers. It needs 4 GB of
memory and 32 GB of disk space; 8 GB and 64 GB are better.

1. Download the image from [the releases](https://github.com/pingpongshow/Larkspur/releases), or
   [build one](docs/development.md#building-an-image).
2. Write it to a USB stick.
3. Start the computer from the stick and choose **Try Larkspur** or **Install Larkspur**.

The installer can erase a disk or install beside Windows or another Linux system, with optional
encryption. All the details are in [Installing Larkspur](docs/guide/install.md).

## Documentation

| For people using Larkspur | For people building it |
|---|---|
| [Help: start here](docs/guide/README.md) | [Developing Larkspur](docs/development.md) |
| [Installing](docs/guide/install.md) | [The design and the plan](PLAN.md) |
| [The desktop](docs/guide/desktop.md) | [Updates and recovery](docs/updates.md) · [Snapshots](docs/snapshots.md) |
| [Keyboard shortcuts](docs/guide/shortcuts.md) | [Permissions](docs/permissions.md) · [Software](docs/software.md) |
| [Home](docs/guide/files.md) · [Apps](docs/guide/apps.md) · [Settings](docs/guide/settings.md) | [App bundles and signing](docs/app-bundles.md) |
| [Installing apps](docs/guide/software.md) · [Printing](docs/guide/printing.md) | [Browser engine](docs/browser.md) · [AppKit compatibility](docs/phase5.md) |
| [Security](docs/guide/security.md) · [Updates](docs/guide/updates.md) | [The installer](docs/installer.md) · [USB test system](docs/usb.md) · [Languages](docs/languages.md) |
| [Accessibility and languages](docs/guide/accessibility.md) · [Troubleshooting](docs/guide/troubleshooting.md) | [Audit](docs/audit.md) |

## How it is made

| Layer | Technology |
|---|---|
| Base | Debian 13, systemd, PipeWire, NetworkManager, CUPS, Mesa |
| Window server | Rust, on [Smithay](https://github.com/Smithay/smithay); Wayland with Xwayland for older apps |
| Drawing | [Skia](https://skia.org), through a small C library |
| Toolkit, desktop and apps | Swift 6, with the LarkspurKit toolkit |
| Browser engine | [WebKit](https://webkit.org) |
| Accessibility | [AccessKit](https://accesskit.dev) and AT-SPI, with the Orca screen reader |
| Image and updates | [mkosi](https://github.com/systemd/mkosi), dm-verity, systemd-boot, Btrfs |

## Status

Larkspur is **pre-release (0.1)**. Everything listed above is built and covered by automated
tests, which drive the real desktop in a virtual machine through the keyboard, the pointer and
the accessibility tree. It has been started on real PCs from USB.

Not yet done:

- Tested only lightly on real hardware: laptops with battery and trackpad, several screens, Wi-Fi
  networks, and NVIDIA graphics.
- No update server yet: a new version is installed from a new image.
- Outside reviews of security and accessibility, and a public test.

See [the audit](docs/audit.md) for an honest list of known limits.

## Contributing

Bug reports, testing on real hardware, and translations are especially welcome. Please read
[Developing Larkspur](docs/development.md) first. To report a bug, follow the
[troubleshooting guide](docs/guide/troubleshooting.md#reporting-a-problem).

## License

The license for Larkspur's own code has not been chosen yet. Larkspur builds on many open-source
projects (Debian, Smithay, Skia, WebKit, AccessKit, Swift and others), each under its own license.
