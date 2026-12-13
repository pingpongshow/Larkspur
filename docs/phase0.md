# Phase 0 status

*A record of Phase 0, closed 2026-12-12. Later work, which closes many gaps below, is in
[phase1.md](phase1.md). See [PLAN.md](../PLAN.md) section 9 for the three tests.*

![The Hello app, written in Swift](phase0-first-window.png)

| Test | Status |
|---|---|
| 1. Swift toolkit | **Passing on both.** On arm64 it draws with Skia on the GPU. On x86-64 it was tested under emulation, drawing on the CPU; never yet on a real PC. |
| 2. Blur at full frame rate on an integrated GPU | **Built and correct; speed not proven.** It keeps up in the VM, which uses this Mac's fast GPU. The answer needs a real x86-64 PC, so this is deferred to early Phase 1. It blocks nothing: the window server can simplify the look without changing any app. |
| 3. Firefox, GTK and Electron apps with menus and Cmd shortcuts | **Passing on arm64** with Firefox ESR, GNOME Text Editor and a small Electron app. |

![Solid windows, with blur behind a floating panel](phase0-blur.png)

## What works

- **Windows:** close, minimize, zoom, full screen, and resizing from every edge and corner.
  Animations can be reversed half way. Minimized windows wait in a simple shelf, which the Dock will replace.
- **Typing in Swift apps:** text fields with selection, clipboard, undo, the Mac editing
  shortcuts, password fields, accents, non-Latin keyboards, and Chinese input through fcitx5.
- **Blur behind windows** (`larkspur-material-v1`): menus, floating panels and the shelf show
  a blurred, tinted picture of what is behind them, light or dark. It is redone only when something
  behind changes, never for typing on top. Windows, with their title bars and sidebars, are solid.
- **Linux apps:** menus, context menus, clipboard in both directions, full screen, portals, and Mac
  shortcuts (below).
- **Sharp at any scale** from 1x up in quarter steps, light or dark. One setting per session for now.

## Commands (run on the Mac)

| Command | What it does |
|---|---|
| `image/dev-vm/create.sh` | Creates the `larkspur-dev` VM in UTM |
| `image/dev-vm/ssh.sh 'bash -s' < image/dev-vm/provision.sh` | Installs dependencies (then the same with `toolchains.sh`) |
| `image/dev-vm/run-server.sh 'COMMAND'` | Starts a session on the VM's screen running COMMAND |
| `image/dev-vm/test.sh [TEST]` | Builds, then runs one test from `tests/` (`SKIP_BUILD=1` uses the last build) |
| `image/dev-vm/ssh.sh 'bash -s' < image/dev-vm/test-apps.sh` | Installs Firefox, GNOME Text Editor and Electron for the tests |
| `APP="sleep infinity" APP_KIND=firefox image/dev-vm/test.sh foreign_test` | Tests a Linux app (`firefox`, `gtk` or `electron`) |
| `image/dev-vm/ssh.sh 'bash larkspur/image/x86-64/build.sh'` | Cross-compiles everything for x86-64, after `sync.sh` |
| `image/dev-vm/ssh.sh 'bash larkspur/image/x86-64/run.sh PROGRAM'` | Runs an x86-64 program under emulation (see the script) |
| `image/dev-vm/test-all.sh` | Runs everything in every configuration, for milestones |

The same on x86-64, natively, in a VM on a Linux server. Everything there is in the folder
`/mnt/vm/larkspur`, and nothing is installed on the server or changed in its settings:

| Command | What it does |
|---|---|
| `image/x86-vm/create.sh`, then `setup.sh` | Creates and starts the VM, then installs what it needs |
| `image/x86-vm/start.sh`, `stop.sh` | Start it (needed after the server restarts) and shut it down |
| `image/x86-vm/{ssh,sync,build,swift,run-server,test,test-all}.sh` | As in `image/dev-vm` |
| `image/x86-vm/remove.sh --yes` | Deletes the VM and everything else we put on the server |

After a change, run only the tests it could affect. Tests ignore the real mouse and
keyboard while they run, so it is safe to watch.

| Keys | Action |
|---|---|
| Super+Q, Super+W, Super+M | Quit the app, close, minimize |
| Ctrl+Super+F | Full screen |
| Ctrl+Alt+Backspace | Quit the session |

## Mac shortcuts in Linux apps

Cmd reaches a Linux app as Control, so Cmd-C, V, X, Z, A, F, T and the like work. Cmd and Option with
the arrow and delete keys move and delete as on a Mac. Cmd-Q closes every window of the app. In a
terminal, Cmd-C and Cmd-V copy and paste while Control still belongs to the program inside.

Limits: the apps' own menus still say "Ctrl". The Control key keeps its Linux meaning, so Ctrl-A
selects all instead of going to the start of the line. VS Code, Cmd-click and Chinese input inside Linux apps are
not tested.

## Measurements (arm64 VM, 1280x800, virtual 120 Hz)

| | Median | 95th percentile | Worst |
|---|---|---|---|
| Frame interval, app animation (ideal 8.3 ms) | 9.0 ms | 9.7 ms | 28 ms |
| Frame interval, zooming a window | 8.7 ms | 27 ms | 47 ms |
| Frame interval, the first minimize | 8.8 ms | 22 ms | 50 ms |
| Server drawing time, zooming | 0.6 ms | 2.0 ms | 11 ms |
| Server drawing time, dragging a window | 2.0 ms | 4.0 ms | 6.8 ms |
| One blur update at 4K, waiting for the GPU | 4.3 ms | 7.2 ms | 9.1 ms |
| App drawing time | 0.9 ms | 3.2 ms | 84 ms |

The blur row is per material, for the window pictured above on the build host.

Typical frames are cheap, but some are late, most often as a window starts to zoom or minimize.
Timing each stage showed two causes:

- Shaders finished compiling when first used, which froze the first minimize for 105-173 ms. The
  server now draws once with every shader at startup, and the worst frame there is about 50 ms.
- Handing a finished frame to the virtual display regularly takes 20-35 ms, whatever was drawn. That
  points to the VM, but only real hardware can confirm it.

The virtual display also has no real refresh signal. **Do not read these numbers as proof of smoothness.**

## Findings

- **Swift works as the toolkit language**, on both processors. It reaches Skia through our small C
  library, `larkspur-graphics`. Everything cross-compiles for x86-64 without changes to our code, and
  the x86-64 Hello app passes the same session test as the arm64 one. The x86-64 window server
  compiles but has not been run.
- **Open: one unexplained Swift crash.** The first `swift --version` after installing
  aborted with "out of memory". 75 later runs were fine. Watch for it.
- **Fixed: one bad value from any app crashed the whole session.** Smithay's text-input code panics
  on values the protocol does not define. `server/src/text_input.rs` now cleans them first, and
  `tests/hostile_test.py` proves it. Other Smithay protocols have not been checked this way.
- **Open: Electron draws without the GPU in the VM**, because it fails to create its OpenGL context
  there. It falls back to the CPU. Check it again on real hardware.
- **libinput delays clicks by 50 ms on mice with no middle button.** Very fast drags can then miss
  the edge of a window. Turning the feature off for such mice made no difference in testing.
- **Harmless log noise on exit:** "Failed to restore previous state".

## Known gaps

- Accessibility was missing here; it is now built, see [accessibility.md](accessibility.md).
- No multi-line text, momentum scrolling, menu bar, Dock or Cmd-Tab.
- Minimizing shrinks the window; the genie effect is not built.
- One screen only, and the list of Chinese candidates has fcitx5's own look.
- Not tested: several minimized windows at once, an app that hangs while zooming, recovery from a
  GPU reset, an input method crash.
- `larkspur-window-v1` is only a draft, to be built with the menu bar. `larkspur-app-v1` and
  `larkspur-material-v1` work, but are not frozen.
- Blur: "reduce transparency" for accessibility is not built, and only one screen is handled.
- macOS timing references are not recorded.
