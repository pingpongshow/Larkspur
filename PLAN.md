# Larkspur OS: design plan

*Plan dated 2026-12-11. Named Larkspur on 2026-12-12. A trademark check is still needed before going public.*

## 1. The plan in one page

Build a Linux OS whose **window server, UI toolkit, desktop shell and core apps are our own**, designed together around one consistent interaction model: a global menu bar, a Dock, Command-key shortcuts and documents that apps keep open. Reuse Linux only below the UI: kernel, drivers, systemd, Mesa, audio and networking.

| Decision | Choice | Main reason |
|---|---|---|
| Base | Debian 13, shipped as a read-only image with A/B updates | Stable, large package set, strong arm64 and x86-64 support |
| Window server | Our own Wayland compositor in Rust, on the Smithay library | Full control of windows, animation and input without writing GPU and input plumbing |
| UI toolkit | Our own, in Swift, with AppKit-shaped concepts | One look and behavior everywhere, plus a path for porting AppKit source code |
| Shell and apps | Menu bar, Dock, file manager, Settings and so on, all on our toolkit | This is what makes it not bolt-on |
| Linux apps | Flatpak, plus XWayland for old apps | Usable from the first day |
| Darwin apps | Later: Darling, with its UI layer connected to *our* window server | Best existing foundation, still limited for GUI apps |

**The central idea:** the desktop's behavior lives in the window server, as a small set of primitives (window levels, attached sheets, app-owned menus, material blur, server-run animation). Native apps use them now. Ported and Darwin apps can use the same ones later, so compatibility becomes an additional client instead of a redesign.

**What to expect:** a convincing desktop demo is a few months of work. A daily driver is closer to two years. Running Darwin apps is open-ended and will never cover everything (section 8).

## 2. What "from the ground up" means here

| We build | We reuse |
|---|---|
| Window server and its protocols | Linux kernel, Mesa, libinput, libseat |
| UI toolkit, text controls, animation system | Skia (drawing), HarfBuzz (text shaping), ICU |
| Menu bar, Dock, search, Overview | systemd, D-Bus, PipeWire, NetworkManager, BlueZ, CUPS |
| File manager, Settings, login screen, installer | Debian packages, Flatpak, xdg-desktop-portal |
| App bundle format and launch service | Darling (later, as an optional component) |

**The rule:** no GNOME, KDE or wlroots-based shell, no theme packs, and no GTK or Qt in anything we ship as part of the desktop. (One small GTK service stays in the background, for the few requests of apps that we do not answer ourselves yet, such as printing from a container.)

**The quality bar, for every phase:** no shortcuts. Each piece is built properly the first time, tested end to end, and polished before the next one starts. Anything missing is listed openly in the status document, never hidden behind something that looks finished.

**Non-goals for 1.0:** a custom kernel, our own web engine, phone or tablet support, access to other vendors' cloud services or app stores.

## 3. Architecture

```
+--------------------------------------------------------------------+
|  Native apps (Swift)  |  Linux apps         | Darwin apps (later)  |
|  Files, Settings,     |  GTK, Qt, Electron  |  Mach-O binaries     |
|  Terminal, Preview    |  Flatpak, XWayland  |                      |
+-----------------------+---------------------+----------------------+
|  LarkspurKit (Swift)  |  their own toolkits |  Darling frameworks  |
|  views, menus, text,  |                     |  + our display       |
|  layers, documents    |                     |  backend             |
+-----------------------+---------------------+----------------------+
        |  Wayland core + larkspur-* protocols         |
+--------------------------------------------------------------------+
|  WINDOW SERVER (Rust, Smithay)                                     |
|  window levels, sheets, spaces, materials, animation, gestures,    |
|  key translation, screenshots, security policy                     |
+--------------------------------------------------------------------+
|  SERVICES (Rust, D-Bus): launch, menus, search, settings, notify,  |
|  snapshots, permissions                                            |
+--------------------------------------------------------------------+
|  Debian 13 image: kernel, systemd, Mesa, PipeWire, NetworkManager  |
+--------------------------------------------------------------------+
```

**Why two languages?** Rust and Swift meet at a process boundary (Wayland and D-Bus), not through direct function calls. Each side stays idiomatic and can be replaced alone.

### 3.1 Window server

Smithay is MIT licensed and already underlies COSMIC, Niri and Xfce's new compositor. It supplies building blocks, not a desktop, which is what this project needs.

Custom protocols, all versioned from the start:

| Protocol | Purpose |
|---|---|
| `larkspur-window` | Window levels, attached sheets, panels, title bar and toolbar regions, traffic-light button placement, tabs |
| `larkspur-material` | "Blur what is behind this region" with named materials, corner shape and shadow |
| `larkspur-layers` | App submits a tree of layers and animations; the server runs them |
| `larkspur-app` | Links windows to an app identity, so an app can run with no windows |

Trackpad scrolling and gestures need no protocol of ours: the standard ones carry enough. Our copy of Smithay has corrections, kept in `server/vendor`.

`larkspur-layers` matters most for feel: when the server runs animation, motion stays smooth even if the app is busy. **Stage it:** 1.0 uses ordinary surfaces plus server-side blur, shadow and window animation. Full layer trees come after. The window and material protocols must not assume one surface per window, so the second stage does not break the first.

Render with OpenGL ES first. It works on the widest range of hardware and in virtual machines. Add Vulkan later if measurements justify it.

### 3.2 LarkspurKit

- **Core model:** application, window, view, layer, responder chain, menu, document, target/action. Familiar to AppKit developers, with our own names and code.
- **Two levels:** an AppKit-shaped imperative core, which all our apps use. A declarative layer on top, for apps of others, comes after 1.0.
- **Drawing:** Skia on the GPU, with a software fallback. Swift reaches it through our own small C library, `larkspur-graphics`, so Skia can be updated or replaced in one place. **Text:** HarfBuzz and ICU, with fractional glyph positions and no hinting, which keeps the shapes of letters as their designers drew them.
- **Built in from the first control:** accessibility (AT-SPI), keyboard navigation, input methods, right-to-left text, dark mode and display scaling. These are very costly to add later.
- **Known limit:** Swift on Linux has no Objective-C runtime integration. Pure Swift code can port well. Code built on `@objc` and `#selector` will need changes.

### 3.3 Base OS

- `mkosi` builds a signed, read-only `/usr`. `systemd-sysupdate` installs updates to a second slot and falls back to the old one if a boot fails.
- `/home` on Btrfs, with hourly snapshots powering a restore feature (Snapshots).
- Kernel, Mesa and firmware come from Debian backports, so new hardware works without moving the whole base.
- Secure Boot works. Disk encryption (LUKS2) is a choice in the installer, off unless the user turns it on, and can be turned on or off later in Settings. With a security chip (TPM) the password may be short, without one it has to be longer. There is always a written recovery key, and a recovery USB drive if the user wants one.
- Users install apps as bundles or Flatpaks. Developers get containers (Distrobox) for `apt`.
- The visible folders are simple (`/Applications`, `~/Applications`). The underlying Linux layout remains so that Linux software works.

*Alternative considered:* Fedora's bootable containers are more mature as image tooling. Debian wins here on stability. The UI stack does not depend on the choice.

## 4. Desktop features

Phases refer to section 9.

| Behavior | Our component | Phase |
|---|---|---|
| One menu bar that follows the active app | Shell + menu service | 2 |
| Dock, with optional zoom: running dots, name labels, minimized windows, stacks, trash | Shell + window server | 2 |
| App stays open when its last window closes; Cmd-Tab by app, Cmd-\` by window | `larkspur-app` | 2 |
| Cmd-based shortcuts everywhere | Key translation in window server | 2 |
| Search from the menu bar | Search service + panel | 3 |
| Overview, desktops, full-screen spaces, gestures | Window server | 3 |
| Files: column view, tags, drag and drop, spring-loaded folders | Files app | 3 |
| Quick Preview on the Space bar | Files, with readers that are locked in | 3 |
| Notifications, Control Center, menu bar extras | Shell | 3 |
| System Settings, login, lock screen | Apps on LarkspurKit | 3 |
| Drag-to-install `.app` bundles | Launch service | 3 |
| Restoring earlier versions of files | Btrfs snapshots + UI | 4 |
| Permission prompts (camera, files, screen) | Portals + permission service | 4 |

### Making Linux apps fit in

- **Menus:** read exported menus from GTK and Qt apps. Apps that export none, including many Electron apps, get a basic menu (app name, Edit, Window) from the server.
- **Shortcuts:** translate Cmd-C to Ctrl-C per app, with a separate rule for terminals.
- **Window frame:** our title bar when the app allows it. Many GTK apps draw their own, so they will look slightly foreign. No theme fully fixes this.
- **File dialogs:** portal-aware apps get our native open and save panels.

## 5. "Feels right," as testable targets

Feel is where imitation desktops usually fail, so it gets numbers and automated tests. These are our own starting targets, to be tuned against side-by-side recordings.

| Area | Target |
|---|---|
| Window drag and resize | No missed frames at 60 Hz on a 2020 integrated GPU; 120 Hz where supported |
| Input to screen | Within 2 frames for native apps |
| Scrolling | Follows the finger 1:1, with momentum and rubber-band edges |
| Animation | Spring-based and interruptible; a reversed gesture starts from the current position |
| Busy app | Window still moves and animates while the app is frozen |
| App launch feedback | Dock reacts within 100 ms |
| Display scaling | Crisp at 1x, 1.5x and 2x, with no blurry native UI |

## 6. Apps needed for a real 1.0

A new computer comes with a full set of apps. They are our own, on LarkspurKit, unless the table says otherwise. Names are plain words, never another company's brand, and all names go through the legal review.

Apps live in **`/Applications`**, and tools for looking after the computer in **`/Applications/Utilities`**. Files shows both, with "Applications" in the sidebar, and the Go menu has Applications (⇧⌘A) and Utilities (⇧⌘U). An app that only one user wants can go into `~/Applications`.

**In Applications**

| App | What it does | State |
|---|---|---|
| Files | Files, folders, disks, servers | Built |
| Settings | The whole computer | Built |
| Preview | Pictures and PDF | Built |
| Text Editor | Plain text now, formatted text later | Built |
| Screenshot | Pictures and films of the screen | Built |
| Calculator | Basic, scientific, programmer, conversions, history | Built |
| Clock | World clock, alarms, stopwatch, timers | Built |
| Weather | The forecast of the menu bar, at full size and for several places | Built |
| Dictionary | Definitions and synonyms without a network, from free dictionaries | Built |
| Fonts | See, install and turn off typefaces | Built |
| Calendar | Events, with CalDAV accounts | Built |
| Reminders | Lists with dates, with CalDAV accounts | Built |
| Contacts | People, with CardDAV accounts | Built |
| Player | Films and sound, trimming | Built |
| Music | The music on the computer, albums and playlists | Built |
| Photos | All pictures by date and album, simple corrections | Built |
| Books | EPUB and PDF books, with bookmarks and notes | Built |
| Mail | IMAP accounts, conversations, search, drafts, taking back what was sent | Built |
| Browser | Our own, on the WebKit engine (see below). Firefox can be installed from Software | Done, see `docs/browser.md` |
| Software | Apps from Flathub: find, install, update, remove, and see what each may reach | Built |
| Snapshots | Go back to how files were, also from a backup disk | Built |
| Software Update | A page in Settings | Built |

**In Utilities**

| App | What it does | State |
|---|---|---|
| Activity Monitor | What runs, and what it needs | Built |
| Terminal | The command line | Built |
| Disk Utility | Erase, divide, check and encrypt disks, disk images | Built |
| Print Center | What is being printed, for all printers | Built |
| System Information | Everything about the hardware and the system | Built |
| Logs | What the system and the apps have reported | Built |

An office suite is LibreOffice, from Flathub through the app Software, and not installed at first.

### The browser

Decided on 2026-12-14: our own browser, on LarkspurKit, with WebKit for the pages. Only the engine
is ready-made; windows, tabs, menus and everything else are ours. It replaces Firefox. **Done in its first version**, see [docs/browser.md](docs/browser.md).

| Part |
|---|
| Toolbar |
| Address field |
| Tabs |
| Sidebar |
| Start page |
| Behavior |
| Safety |

Steps:

1. **Done. A small test:** one window with real websites. It measures scrolling, films, typing and use of the graphics chip, also on the mini PC. *If it fails, the choice of engine is opened again.*
2. **Done. WebKit for both processors,** built by us from its released source. WPE is the variant without GTK. Debian 13 has an old one (2.48.3, while the GTK variant gets security updates), so we can't use theirs.
3. **Done. The browser itself,** its tests and an audit of its own.
4. **Lasting. Updates:** every security release of WebKit has to be built, tested and shipped within days, for as long as Larkspur exists. This is the lasting cost of the decision.

Known limits: no extensions at first. Films with copy protection (Netflix and others) do not play in it; most services without it do.
The ways to change that were looked into on 2026-12-14 ([docs/browser.md](docs/browser.md#ways-to-protected-films)):
1. **Open decision:** streaming services as apps of their own, run by Google Chrome, which has the licence on PCs and on ARM.
2. **Open, needs a contract with Google:** the same part inside our own browser. The engine has the place for it.

Firefox can be installed from Software for what our browser can't do. As everywhere, only original icons, pictures and names.

## 7. Legal boundaries

*This is planning guidance, not legal advice. Get a lawyer's review before any public release.*

- **Use only original artwork:** our own name, logo, icons, sounds and wallpapers. Fonts are open: Inter and JetBrains Mono.
- **Copy behavior, not artwork.** Layout conventions are lower risk than a pixel-identical copy, but trade dress and design patents are still a concern. Aim for "instantly familiar," with its own identity.
- **Never ship proprietary system files** of another vendor. Contributors must not work from leaked or decompiled code.
- **Darling is GPL-3.0.** Keep it a separate, optional package that talks to us through a protocol, so our own license choice stays open.
- **Running a Darwin app depends on its license too.** Some restrict where they may run.

## 8. Support for Darwin apps: the honest version

Three levels, from most to least achievable:

| Level | What it gives | Outlook |
|---|---|---|
| 1. Source ports | Open-source Swift apps rebuilt on LarkspurKit | Realistic after 1.0 |
| 2. Command-line Darwin binaries | Run through Darling | Works today in many cases, x86-64 hosts |
| 3. Graphical Darwin binaries | Darling plus our display backend | Simple apps possible; large modern apps unlikely for years |

**Darling today.** It loads Darwin (Mach-O) binaries and reimplements their system frameworks in user space. It includes an AppKit based on Cocotron and an early Metal-to-Vulkan layer. Its own project pages call GUI support "in active development," and its build guide requires an x86-64 Linux host.

**The architecture problem.** New Darwin software is increasingly arm64-only, while Darling's documented host is x86-64. Useful long-term support needs one of these:
1. Darling running arm64 Darwin binaries on arm64 Linux. ARM64 work is reported to be under way, but its state is not verified.
2. Arm64-to-x86 translation, which adds a large performance and engineering cost.

**Likely never:** purchases in other vendors' stores, their cloud and messaging services, apps that need signed entitlements, drivers, and many copy-protected apps.

**What to do now so this stays possible:**
- Keep window server primitives close to what AppKit expects (levels, sheets, panels, menus, layers).
- Support app bundles with an `Info.plist`-style manifest.
- Ship on arm64 as well as x86-64 from the first image.
- Keep protocols language-neutral, so Darling's Objective-C code can use them.

**Decision gate after 1.0:** pick five real AppKit apps, spend a fixed eight weeks on a Darling display backend, then decide. If none is usable, stay with levels 1 and 2 and contribute upstream.

*Status, 2026-12-15:* the five apps were tried ([docs/phase5.md](docs/phase5.md)). Darling's AppKit draws simple Objective-C programs in the Larkspur desktop through X11, after a fix to its IPC namespace. All five real apps fail for reasons a display backend would not fix: storyboards (three), a menu-bar-only app (one) and the old Swift runtime of Darling's system (one). The native Wayland backend is therefore not built, and the tagged Darling release is x86-64 only.

## 9. Roadmap

Estimates assume one full-time experienced developer with AI assistance. They are judgment calls, not commitments. Part-time work stretches them proportionally.

| Phase | Time | Build | Done when |
|---|---|---|---|
| **0. Prove it** | 4-6 weeks | Dev VM, bare window server, one Swift window with a button and text | The three tests below pass |
| **1. Foundation** | 3-4 months | Window management, input, blur and shadows; core toolkit controls; bootable image | Boots to our desktop on real hardware; a native app and Firefox both work |
| **2. Looks right** | 3-4 months | Menu bar, Dock, app switching, shortcut translation, animation | A new user can work for an hour without instruction |
| **3. Works right** | 8-11 months | Files, search, desktops, Settings, notifications, login, installer, the standard apps | Someone uses it as their main computer for two weeks |
| **4. Release 1.0** | 4-6 months | Updates, recovery, snapshots, permissions, accessibility, security review | 20 outside testers; failed updates always roll back |
| **5. Darwin apps** | Open-ended | Source ports, then Darling backend | Decision gate in section 8 |

Total to 1.0: roughly **19-27 months**. The first demo worth showing comes at the end of phase 2, after about 7-10 months. A rough visual prototype is possible sooner, at the end of phase 0.

### Phase 0: three tests that can change the plan

*Status: tests 1 and 3 pass. Test 2 passes on a real PC (Ryzen 5 3500U, 3440×1440 at 60 Hz). Details are in [docs/phase0.md](docs/phase0.md).*

1. **Swift toolkit.** Draw a window with shaped text and a spring animation from Swift, on both arm64 and x86-64. *If tooling or performance is poor, write the toolkit in Rust and give up source ports.*
2. **Server effects.** Blur behind a moving window at full frame rate on an integrated GPU. *If it fails, simplify materials before the design depends on them.*
3. **Foreign apps.** Run Firefox, one GTK app and one Electron app with menus and Cmd shortcuts. *This sets what we can promise about Linux apps.*

### Phase 1: foundation

*Status: all built. Scrolling has not been felt on a real trackpad. Details are in [docs/phase1.md](docs/phase1.md).*

Work through these in order; each one is needed by the next.

1. **Accessibility in LarkspurKit** (AT-SPI), before any more controls exist. *Done when a screen reader can operate the Hello app.* **Done**, see [docs/accessibility.md](docs/accessibility.md).
2. **Window protocols:** `larkspur-window` implemented, with levels, panels, sheets and title bar regions. Windows move and zoom without a round trip through the app. **Done.**
3. **Several screens,** each with its own scale and refresh rate, plugged in and removed while running. Adaptive refresh where the hardware has it. **Done**; not tried with two real monitors.
4. **Scrolling and gestures:** finger tracking, momentum and rubber-band edges, in the kit, through the standard protocols. **Built;** needs a real trackpad to judge the feel.
5. **Core controls:** scroll view, list and table, multi-line text, checkbox, radio, pop-up button, slider, switch, progress, tabs, split view, toolbar, menus, alerts, sheets. Each one ships with keyboard use, accessibility, right-to-left layout, dark look and tests. **Done.**
6. **Old X11 apps** through XWayland, sharp at 2x. **Done.**
7. **Robustness:** a frozen app, a GPU reset, a crashing input method and a hostile app must never take the desktop down. Fuzz every protocol we accept. **Done.**
8. **Bootable image** for x86-64 and arm64 with `mkosi`: boot straight to our desktop, with Wi-Fi, sound, suspend and resume on the chosen laptop. **Done** on the mini PC; the laptop is still to come.

*Main risk:* smoothness on real hardware. Measure it in the first week the laptop is available, not at the end.

### Phase 2: looks right

1. **Menu service and menu bar:** native menus, plus menus exported by GTK and Qt apps, and a basic menu for the rest. *Built; see [docs/phase2.md](docs/phase2.md).*
2. **Dock,** with optional zoom. *Built; see [docs/phase2.md](docs/phase2.md).*
   - A floating, rounded bar of clear glass with evenly spaced app icons and a dot under each running app (identity from `larkspur-app`).
   - A divider, then minimized windows as live thumbnails with a small badge of their app, stacks, and the trash at the end.
   - **Zoom effect, optional:** icons near the pointer grow in a smooth wave and push their neighbours aside, and rise above the bar, which keeps its height. It follows the pointer on every frame. Settings to turn it on or off and to set the icon size and the zoomed size.
   - The app's name in a small bubble above the icon under the pointer.
   - Drag to reorder, add and remove; badges; a bounce while an app starts; a menu on right-click.
   - Settings for left, bottom or right edge, and for hiding by itself.
   - Keyboard use, accessibility, and "reduce motion", which turns the zoom off.
3. **App switching:** Cmd-Tab by app, Cmd-\` by window, hide, hide others, quit. *Built; see [docs/phase2.md](docs/phase2.md).*
4. **Shortcut translation** polished app by app, starting from what Phase 0 built, with settings to change it. *Built; see [docs/phase2.md](docs/phase2.md).*
5. **Motion:** the Magic Lamp effect, window open and close, full-screen and sheet transitions, tuned by measured timing. *Built; see [docs/phase2.md](docs/phase2.md).*
6. **Own artwork:** icons, pointers, wallpapers and sounds, all original. *Built; see [docs/phase2.md](docs/phase2.md).*

*Done when* someone new to Larkspur can work for an hour without instruction.

### Phase 3: works right

*Status: all built; see [docs/phase3.md](docs/phase3.md). It has not been anybody's main computer for two weeks yet.*

1. **Files:** icon, list and column views, tags, spring-loaded folders, Quick Preview, trash, network shares.
2. **Search** from the menu bar, with an index that stays out of the way of the battery.
3. **Overview and desktops,** driven by trackpad gestures.
4. **Notifications, Control Center and menu bar extras.**
5. **Settings:** display, sound, network, Bluetooth, keyboard, trackpad, users, printers, date, language.
6. **Login and lock screen,** where a crash must never reveal the desktop.
7. **Terminal, text editor, Preview, Screenshot, Activity Monitor.**
8. **App bundles and launch service:** drag to install, open-with, file types. The folders Applications and Utilities, with our own apps in them, in Files and in the Go menu.
9. **Live USB and installer:** one stick starts the complete system and installs it. A welcome screen of our own offers *Try Larkspur* (the full desktop, without touching the drives, with the installer in the Dock) and *Install Larkspur*, with disk encryption as a choice, off at first. Then encrypting and decrypting an installed system from Settings.
10. **Standard apps, small ones:** Calculator, Clock, Weather, Dictionary, Fonts; Disk Utility, Print Center, System Information, Logs. Section 6 has the whole list.
11. **Standard apps, the user's data:** Calendar, Reminders, Contacts, with one service that keeps and syncs it, and accounts in Settings.
12. **Standard apps, media:** Player, Music, Photos, Books.
13. **Mail.**

*Done when* someone has used it as their main computer for two weeks.

### Phase 4: release 1.0

*Status: points 1 to 3 are built, and an audit of our own is in [docs/audit.md](docs/audit.md). The final images of 2026-12-15 (x86-64 and arm64) passed it, on the mini PC as well: sleep and waking, video with sound, links, the keyring. What is still open is listed at the end of the audit. Points 4 to 7 need other people; see [docs/phase4.md](docs/phase4.md).*

1. **Updates** to a second system slot, with automatic return to the old one if a start fails.
2. **Recovery system,** and restore from hourly snapshots.
3. **Permissions** for camera, microphone, files and screen recording, and for what opens at login. **Software**, an app for Flathub, and containers for developers.
4. **Outside security review** and the fixes that come from it.
5. **Accessibility review** with people who depend on it.
6. **Legal review:** trademark check for the name, artwork, licenses, and whether Flathub may be the store of a product.
7. **Public beta** with at least 20 testers on the supported laptops.

### Phase 5: Darwin apps

*Status: Level 1 is done: five real open-source AppKit apps build from their own source on LarkspurKit, four of them unchanged, and pass session tests on arm64 and x86-64. Level 2 runs x86-64 Darwin command-line programs through Darling. Level 3 shows simple AppKit programs in the desktop through Darling and X11, but none of five real apps is usable, so the gate below says to stay with Levels 1 and 2 for now. See [docs/phase5.md](docs/phase5.md).*

Section 8 describes the levels and the decision gate. Source ports come first, because they also test how close LarkspurKit is to what AppKit developers know.

## 10. Development setup

Development needs an arm64 or x86-64 workstation with about 200 GB free for the VMs and image builds.

| Purpose | Setup |
|---|---|
| Daily development | Arm64 Debian 13 VM in UTM (already installed) with accelerated OpenGL. Budget 60 GB. |
| Real performance and gestures | An x86-64 laptop with Intel or AMD graphics and a good trackpad. **Needed by phase 1:** VMs cannot validate feel. |
| Darling | The same x86-64 laptop |

**Repository layout**

```
OS/
  PLAN.md
  protocols/      Wayland protocol definitions
  server/         Rust: window server
  services/       Rust: launch, menu, search, settings
  kit/            Swift: LarkspurKit
  shell/          Swift: menu bar, Dock, search panel
  apps/           Swift: Files, Settings, Terminal...
  image/          mkosi configuration, installer
  compat/darling/ later, separate license
  tests/          screenshot, latency and session tests
```

**Testing from the first week:** headless server tests, screenshot comparisons, frame-time recording, and a boot test of every image on both architectures.

## 11. Biggest risks

| Risk | Response |
|---|---|
| Scope too large for the team | Phases each end in something usable; section 2 non-goals hold |
| Toolkit becomes a multi-year project | Build only the controls our own apps need, in the order they need them |
| Linux apps feel foreign | Promise "works well," not "identical"; put the effort into native apps |
| Legal challenge over appearance | Original artwork and identity; legal review before going public |
| Hardware support burden | Support one or two named laptops at 1.0 |
| Support for Darwin apps disappoints | Treated as a bonus with a fixed-time test; nothing before 1.0 depends on it |

## 12. First two weeks

1. Set up the git repository and layout above.
2. Create the Debian 13 arm64 VM with working OpenGL.
3. Install Rust and Swift in the VM, and confirm that both build.
4. Build a minimal Smithay server that shows a window, moves it and quits safely.
5. Draw a first window from Swift: title bar, three buttons, text.
6. Draft `larkspur-window` and `larkspur-app`.
7. Record measured timing (Dock, window open and close, scrolling) as references.

## 13. Decisions made so far

| Date | Decision | Reason |
|---|---|---|
| 2026-12-12 | Quality bar: no shortcuts, in any phase | Project rule; see section 2 |
| 2026-12-12 | Skia for drawing, not Cairo | GPU drawing for large sharp windows, built-in effects, active development |
| 2026-12-12 | The name is Larkspur | "Meridian" is already a software product; trademark check still open |
| 2026-12-12 | Tests that passed run again only when a change could affect them | Saves time; the full set runs at milestones |
| 2026-12-12 | Swift stays the toolkit language | It passed the Phase 0 test on arm64 and, under emulation, x86-64 |
| 2026-12-12 | Windows are solid; blur only for the Dock, menus and floating panels | Text and content stay easy to read |
| 2026-12-12 | First real hardware: a mini PC with a Ryzen 5 3500U (graphics speed), then an Intel laptop (trackpad, battery) | Common, affordable hardware |
| 2026-12-12 | The Dock has an optional zoom effect | Design choice |
| 2026-12-12 | The Dock is clear glass with a bright rim, and zooms more | Design choice |
| 2026-12-12 | Firefox, a GTK app and an Electron app are the Phase 0 test apps | Together they cover most Linux software. This does not settle which browser we ship |
| 2026-12-13 | Moving wallpapers, menus with symbols and tinted glass, a see-through Control Center | Design choice |
| 2026-12-13 | A full set of standard apps comes with the system, in Applications and Utilities | Design choice; see section 6 |
| 2026-12-14 | The store is Flathub, through an app of our own | The only large collection whose apps are contained and signed |
| 2026-12-14 | Kernel, Mesa and firmware from Debian backports | New laptops need them; the rest of Debian stays as it is |
| 2026-12-14 | The computer sleeps by itself on battery, not on mains | Saves the battery; a computer at a desk stays reachable |
| 2026-12-14 | A declarative layer of the kit comes after 1.0 | None of our apps needs it, and it is for apps of others |
| 2026-12-14 | Our own browser on WebKit instead of Firefox | Looks and works like the other apps. The cost: we build its security updates |
| 2026-12-18 | Wallpapers stand still; moving ones were taken out | On an 11-inch MacBook Air from 2013 a moving wallpaper kept the processor busy. Meadow, Flow and Drift stay as pictures |

**Why not a theme on an existing desktop?** A theme is ready today, but Larkspur is worth the effort only for what a theme cannot change: how windows, menus, shortcuts and motion behave, one set of controls in every app of ours, and updates that can always be undone.

## 14. Open decisions

| Question | Assumed in this plan |
|---|---|
| Personal project, or public release? | Public eventually, so the legal rules apply from day one |
| Which laptop do we officially support first? | Undecided. Testing so far: a Ryzen mini PC and an Intel laptop |
| License for our code? | Undecided; settle before accepting outside contributions |
| Films with copy protection (Netflix and others)? | For now in Chrome or Firefox, which our browser offers to open. A Widevine contract with Google comes later, if at all ([docs/browser.md](docs/browser.md#ways-to-protected-films)) |

## Sources

- Darling: [repository](https://github.com/darlinghq/darling), [build instructions](https://docs.darlinghq.org/build-instructions.html)
- Window server: [Smithay](https://github.com/Smithay/smithay)
- Base OS: [Debian image-based systems](https://wiki.debian.org/immutable), [sysupdate and bootc compared](https://discourse.gnome.org/t/why-did-gnome-os-choose-systemd-sysupdate-over-bootc/24642)
- Swift: [platform support](https://swift.org/platform-support/)
- VM graphics: [QEMU virtio-gpu](https://www.qemu.org/docs/master/system/devices/virtio/virtio-gpu.html)

**Not confirmed by a source:** the Swift/Objective-C limitation on Linux and the effort estimates are from general knowledge. Phase 0 checks the first.
