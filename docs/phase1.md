# Phase 1 status

*Last updated 2026-12-12. See [PLAN.md](../PLAN.md) section 9 for the steps.*

| Step | Status |
|---|---|
| 1. Accessibility | **Done.** See [accessibility.md](accessibility.md) |
| 2. Window protocols | **Done.** Levels, panels, sheets, title bars drawn for apps that have none |
| 3. Several screens | **Done**, with virtual screens and by unplugging the real one. Never with two real monitors |
| 4. Scrolling and gestures | **Built.** Passes with a simulated trackpad. The feel needs a real one |
| 5. Core controls | **Done** |
| 6. Old X11 apps | **Done.** Tested with xterm, xclock and a GTK app in the VM, the first two also on the mini PC at 1x and 2x |
| 7. Robustness | **Done**, see below |
| 8. Bootable images | **Done** for x86-64 and arm64. The arm64 one has only started in an emulated PC |

![On the mini PC, after a real graphics reset](phase1-real-pc.png)

## What must not take the desktop down

| Trouble | What happens | Test |
|---|---|---|
| A frozen app | After 3 seconds the mouse shows a wait sign. Its window can still be moved, minimized and closed. Cmd-Option-Shift-Esc ends it | `frozen_test` |
| A graphics reset | The desktop draws again within 60 ms. Native apps go on, drawing in software until they restart | `gpu_reset_test`, and a real reset of the mini PC |
| A crashing input method | Typing goes on without it, and it starts again | `input_method_crash_test` |
| An app that sends nonsense | Only that app is ended | `fuzz`, `hostile_test` |
| A crash of the X11 helper | Only X11 apps are lost, and the next one starts it again | `x11_test` |
| An app that hoards files or windows | Others are not affected | `flood_test` |

The fuzzer sends random requests to every protocol we accept. It found ways to crash or hang the
server inside Smithay, so we now keep a corrected copy in `server/vendor`.

## On the mini PC (Ryzen 5 3500U, 3440x1440 at 100 Hz)

- The session, window, title bar, scrolling, control, text, browser, frozen app and hoarding app
  tests pass.
- It sleeps and wakes with its windows, screen, network and sound intact.
- Wi-Fi finds networks and both sound outputs are there. Joining a network and hearing the sound
  are untried.
- Scrolling keeps to 10.0 ms a frame, the worst being 10.7 ms.
- Still open: single frames of 50-60 ms when some animations start.

## Decisions

- **No `larkspur-gesture` protocol.** The standard Wayland ones already carry everything the kit
  needs: when fingers touch and lift, pinch, swipe and hold.
- **X11 through a helper,** `xwayland-satellite`, not inside the window server. If it crashes, only X11
  apps are lost, and its windows behave like any other.
- **In virtual machines X11 draws without the graphics card,** which garbled its text there. Real
  graphics are used on a PC.
- **No middle-click paste** (the "primary selection"), as macOS has none.

## Known gaps

- X11: old apps that cannot enlarge themselves, such as xterm, are sharp but tiny at 2x. No game,
  Wine or Java app has been tried. With screens of different sharpness, apps use the lowest. Force Quit does not work on one
  X11 app alone, as they share the helper.
- Screens of a second graphics card are not used. Screens cannot be arranged or mirrored yet.
- Adaptive refresh is untested: no such screen was at hand.
- Games cannot lock the mouse yet.
- Apple's Screen Sharing is untried.
