# Phase 5 status: Mac apps

*Last updated 2026-12-15. See [PLAN.md](../PLAN.md) section 8 for the three levels and the
decision gate, and section 9 for the phase.*

| Level | What it means here | Status |
|---|---|---|
| 1. Source ports | Open-source Mac apps in Swift and AppKit, built from their own source on LarkspurKit | **Done.** Five real apps, four without a single change to their code |
| 2. Command-line Mac programs | Intel Mac programs run through Darling, from Terminal | **Done** on x86-64. Not on arm64, see below |
| 3. Graphical Mac programs | AppKit programs built on a Mac, run through Darling, their windows in the Larkspur desktop | **Works for simple AppKit code, through X11.** None of the five real apps is usable. The native Wayland backend is not built |

![The five ports, from their own sources, on Larkspur](phase5-ports.png)

## Level 1: source ports

`compat/AppKit` is a module called AppKit that maps AppKit (and the parts of Foundation that
Linux lacks) onto LarkspurKit: windows, views, controls, tables and outlines, text, menus,
toolbars, sheets, alerts, panels, popovers, window tabs, menu bar items, documents, printing,
pasteboard, drag and drop, and the loading of nibs and storyboards from Xcode's XML.
`compat/portkit` rewrites what Swift on Linux cannot compile (selectors, `@objc`, `@IBAction`,
Objective-C runtime calls) and writes a registry, so that nibs and storyboards can find classes,
actions and outlets by name, as the Objective-C runtime does on a Mac.
`compat/ports/build.sh PORT` takes an app's source at a fixed commit, applies the port's
patches, runs portkit and builds a Larkspur app bundle ([app-bundles.md](app-bundles.md)).

| App | License | What it exercises | Changes to its code |
|---|---|---|---|
| [Cows and Bulls](https://github.com/slekens/cows-bulls) | MIT | A storyboard, a view-based table, a text field and a button | None |
| [Find Files](https://github.com/angelosstaboulis/SwiftFindFiles) | MIT | Outlets to cells, a table of plain `NSText` views, the home folder | None |
| [MultiTabbed](https://github.com/DivineDominion/NSWindow-Tabbing) | MIT | Two storyboards, window controllers, native window tabs (Command-T, the tab bar's +, Command-W) | None |
| [NetSpeed](https://github.com/jodacame/NetSpeed) | MIT | A menu bar item drawn from attributed text, a popover, no window | One patch: reads `/proc/net/dev` instead of the Mac's routing sysctl |
| [EasyTables](https://github.com/marcoconti83/EasyTables) example | MIT | Three libraries ported as modules of their own (EasyTables, [Cartography](https://github.com/robb/Cartography) and [ClosureControls](https://github.com/marcoconti83/ClosureControls), from Carthage), Auto Layout in code, sorting by column, filtering, a context menu, a modal alert | None |

How to build one, in the dev VM (arm64) or the x86-64 VM:

```
compat/ports/build.sh cows-bulls          # ~/compat/apps/CowsBulls.app
```

In the x86-64 VM they build natively; there the drawing library must be at least as new as
the kit (it now has PDF output), so the test used one built from the same commit into a
folder of its own. Building for PCs from the arm64 VM, as the image does, is
`SWIFT_SDK=larkspur-x86-64 SYSROOT=~/x86-64/root`; it reaches the kit and stops there until
the image's x86-64 system is rebuilt with the PDF drawing library.

**Tests.** `compat/AppKit` has 28 unit tests and portkit 10, none needing a display.
`tests/compat_ports_test.py` runs each built app in a sway session of its own (no screen), with a
virtual pointer and keyboard (`compat/tools/test-input`) and a private D-Bus, and drives it the
way a person would: it plays a game of Cows and Bulls, searches a folder in Find Files, opens,
switches and closes tabs in MultiTabbed, opens NetSpeed's popover from its menu bar item, and in
EasyTables selects, filters, sorts by a header, converts a row from the context menu and
removes one through the alert (Escape cancels, Return confirms). AppKit's test dump
(`APPKIT_DUMP`, then the signal SIGUSR1) writes every window, view, alert and menu as JSON
for the checks. All 57 checks pass on arm64 and on x86-64.

**What is not like the Mac yet**, all of it seen in these apps:

- The tab bar's + always shows. The kit's tab bar cannot hide it.
- Window titles that do not fit are cut short by the kit's title bar ("Bulls and Co…").
- A menu bar item's picture is drawn once per change of its title, not again when the theme
  changes.
- NetSpeed's list of apps by traffic stays empty: it runs the Mac's `nettop`.
- Each tab of a window keeps its own toolbar, but the toolbar is not swapped when tabs change.

**What a port needs from LarkspurKit.** A small set of SPI in `kit/Sources/LarkspurKit/Compat.swift`:
drawing a view's picture for AppKit's `cacheDisplay`, the character under a point of a text
view, and access to the canvas and the application loop for modal sessions. It is additive.

## Level 2: command-line Mac programs

Darling [v0.1.20260608](https://github.com/darlinghq/darling/releases/tag/v0.1.20260608) is
built from its tag in the x86-64 VM as Debian packages (`compat/darling/build.sh`), with one
patch of ours (below). Darling is GPL-3.0, so it stays a separate, optional component, as PLAN.md
section 7 requires; nothing of ours links to it.

- `darling shell sw_vers` reports macOS 11.7.4.
- An Intel Mac program in C with CoreFoundation and one in Swift with Foundation, both built on a
  Mac with Xcode 27 (`compat/darling/samples`, `compat/darling/build-samples.sh`), run from
  Terminal: `darling shell ./hello-c` and `echo … | darling shell ./count-swift` give the same
  output as on the Mac.
- Programs are named by a path relative to the current folder, or by their Mac path:
  inside Darling, Linux's files are under `/Volumes/SystemRoot`.
- Xcode 27 builds for macOS 12 at the least. Darling's system is 11.7, which does not stop the
  programs above, but newer Swift code can need symbols its Swift runtime lacks (see EasyTables
  below).

**On arm64: no.** Darling's build requires an x86-64 host, and it runs Intel Mac programs only.
Apple's arm64 Mac programs would need Darling to run arm64 Mach-O on arm64 Linux, which its
project reports as work in progress; the tagged release builds for x86-64 only (its CMakeLists
sets the processor to x86-64). Intel
programs would need an x86-64 translator such as FEX or box64 under Darling, which is untried
and would be slow to start. On ARM computers Level 1 is the only level.

## Level 3: graphical Mac programs

**What works.** An AppKit program written in Objective-C and built on a Mac
(`compat/darling/samples/steps.m`: a window, a label and a button) opens through Darling in a
Larkspur session on x86-64. Darling's AppKit (Cocotron) draws it through X11, and
xwayland-satellite brings it into the window server like any old X11 app: it gets Larkspur's
title bar, a Dock icon and the menu bar's app name, and a click on its button changes its label.

![A Mac binary's AppKit window in the Larkspur desktop, after its button was clicked](phase5-darling.png)

That needed one fix to Darling (`compat/darling/patches/0001-share-ipc-namespace.patch`):
Darling put its container in an IPC namespace of its own, where X11's shared memory (MIT-SHM)
cannot reach the X server, so every window stayed black ("Failed to attach to x11 shm"). The
container now shares the user's IPC namespace; the host name stays private.

**The five real apps.** Each was built on a Mac from the same source and commit as its port,
unchanged, for Intel (`compat/darling/build-samples.sh`), and tried with
`compat/darling/try-app.sh`.

| App | Result under Darling | Why |
|---|---|---|
| Cows and Bulls | An Open panel instead of its window | Darling's AppKit cannot load storyboards (`NSMainStoryboardFile`), and falls back to the document Open panel |
| Find Files | The same | A storyboard |
| MultiTabbed | The same | Two storyboards |
| NetSpeed | Nothing visible | It has only a menu bar item; Darling's AppKit shows none under X11 |
| EasyTables | Does not start | Its frameworks need a symbol (`_stdlib_isOSVersionAtLeastOrVariantVersion`) that Darling's macOS 11 Swift runtime lacks |

Two more limits showed up in the small programs:

- An AppKit method newer than Darling's AppKit hangs the app instead of failing:
  `+[NSTextField labelWithString:]` (macOS 10.12) is missing, and the app stops there for good.
- Darling draws an empty title strip of its own inside the window, under Larkspur's title bar,
  and its menus stay its own: the menu bar shows only the X11 fallback menus.

**The display backend.** Darling's AppKit and CoreGraphics load their window system from
`.backend` bundles (`X11.backend` in each, about 6,500 lines). A Larkspur backend would add a
`Wayland.backend` to both, talking to our window server directly: windows as xdg toplevels with
our window protocol for sheets, panels and levels, pictures through `wl_shm` (file descriptors,
which cross Darling's namespaces), the app's menus through our menu protocol, and input from the
seat. It is not built. The trial above says why it is not next: every one of the five real apps
fails for reasons a display backend would not fix (storyboards, the Swift runtime, missing
modern AppKit), while the X11 route already shows what Darling's AppKit can draw.

**The decision gate** (PLAN.md section 8) asks whether any of five real apps is usable through
Darling. Today none is, so Larkspur stays with Levels 1 and 2, keeps Darling optional, and sends
the namespace fix upstream. Level 3 is worth another look when Darling has storyboards, a newer
Swift runtime and arm64.

## Opening Mac app bundles

`AppBundle` in LarkspurSystem already tells a Mac bundle (`Contents/MacOS`) from one of ours
and says it is for the Mac. `compat/darling/darling-open APP.app` opens such a bundle through
Darling, from its own folder so the paths work inside Darling. Using it from the launch service
when Darling is installed is a change to `system/` (AppBundle and LaunchService), which belongs
to the system's owners and is not made yet.

## How it was tested

| What | Where | Result |
|---|---|---|
| AppKit unit tests | dev VM, arm64 | 28 pass |
| portkit unit tests | dev VM, arm64 | 10 pass |
| The five ports, session test | dev VM, arm64, sway without a screen | 57 checks pass |
| The five ports, built and session test | x86-64 VM | build; 57 checks pass |
| Darling CLI programs | x86-64 VM | pass |
| Darling GUI in a Larkspur session (`compat/darling/session_test.py`) | x86-64 VM | 6 checks pass |
| The five real apps through Darling | x86-64 VM, Xvfb | none usable, as above |

## What is left

- The launch service opening Mac bundles through `darling-open` (in `system/`).
- Darling as an optional component of the x86-64 image (its packages, built by
  `compat/darling/build.sh`).
- More ports. Candidates looked at: mino (needs Carbon hot keys and the Security framework),
  markdown-playgrounds, gameoflife (mostly SwiftUI, which compat/AppKit does not cover).
- SwiftUI is not covered at all; many current Mac apps use it.
