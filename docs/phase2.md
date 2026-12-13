# Phase 2 status

*Last updated 2026-12-12. See [PLAN.md](../PLAN.md) section 9 for the steps.*

| Step | Status |
|---|---|
| 1. Menu bar | **Built**, see below |
| 2. Dock | Next |
| 3. App switching | Hide, Hide Others and Quit work. Cmd-Tab is open |
| 4. Shortcut translation | Open |
| 5. Motion | Open |
| 6. Own artwork | Open. The flower in the menu bar is a first drawing |

![Firefox's own menus in our menu bar](phase2-menu-bar.png)

## The menu bar

It is a program of its own, `larkspur-shell`, which will also draw the Dock. If it crashes, windows
stay where they are and it is back after a second. Only this program can use the protocol behind it
(`larkspur-shell-v1`).

| App | Where its menus come from |
|---|---|
| Made with LarkspurKit | The app describes them (`Application.mainMenu`). The app, Edit, View and Window menus come by themselves |
| GTK 3 and 4 | What the app exports over D-Bus |
| Qt 5 and 6 | The app announces them over D-Bus. Which window they belong to is worked out from the order of its windows |
| Firefox | As for KDE apps. Needs two settings, which our package brings, and `libdbusmenu` |
| All others | A basic menu that types the usual shortcuts: one each for browsers, terminals and the rest |

- Hide, Quit, Minimize, Zoom and Full Screen are carried out by the window server, so they work for
  an app that is frozen. A menu opens after 150 ms at the latest, whatever the app does.
- Beside a full-screen window the bar slides away, and comes when the mouse reaches the top.
- Control-F2 reaches it from the keyboard, and screen readers can read it.
- Cmd-Option-Esc lists the apps to force to quit.
- Sleep, Restart and Shut Down go through systemd. Apps are asked to quit first.

## Decisions

- **Minimizing or closing the last window of an app does not leave the app,** as on the Mac. Native
  apps can go on without windows.
- **A shortcut shown as ⌘ in a Linux app's menu is the one to press here.** The window server
  turns it into the app's own.

## Known gaps

- Restart and Shut Down have not been carried out in a test, only offered.
- Menus of Electron apps stay inside their windows; the bar shows the basic menu for them.
- Some Linux apps put Quit in their File menu as well.
- Pictures in the menus of Linux apps are not shown.
- Log Out and Lock come with the login screen in Phase 3.
