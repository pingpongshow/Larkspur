# Phase 2 status

*Last updated 2026-12-12. See [PLAN.md](../PLAN.md) section 9 for the steps.*

| Step | Status |
|---|---|
| 1. Menu bar | **Built**, see below |
| 2. Dock | **Built**, see below |
| 3. App switching | **Built**, see below |
| 4. Shortcut translation | Open |
| 5. Motion | Open |
| 6. Own artwork | Open. The flower in the menu bar is a first drawing |

![Firefox's own menus in our menu bar](phase2-menu-bar.png)

## The menu bar

It is a program of its own, `larkspur-shell`, which also draws the Dock. If it crashes, windows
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

## The Dock

![The Dock's glass above a landscape](phase2-dock.png)

- **Clear glass.** What is behind it stays recognisable: a light blur, a faint tint, a bright thin
  rim, and edges that bend the picture as a lens does. The window server draws it
  (material `glass`). On white it turns slightly grey, so that it can still be seen.
- **Apps:** a click starts one or brings it to the front, its icon bounces until it has a window,
  and a white dot marks it while it runs. An app that cannot start says so.
- **Right of the line:** minimized windows as small pictures that stay up to date, folders as stacks
  (fan, grid or list), and the trash.
- **Zoom** under the mouse, on by default and optional. It stays off when motion is reduced.
- **Dragging** puts icons in another order, adds apps and folders, removes them, opens files in an
  app, and throws files away. That works with files from any app.
- **Right-click or hold** for an app's menu: its windows, its own commands, Options, Hide, Quit.
- **Badges and progress** from Linux apps that announce them as they do for Ubuntu's dock.
- **Edges:** bottom, left or right, hidden automatically if wanted. It moves to another
  screen when the mouse pushes against the edge there.
- **Keyboard:** Control-F3, arrows, Return. Screen readers read all of it.
- Its settings have a small window until the Settings app exists. They are kept in
  `~/.config/larkspur/dock.json`.

Measured in the VM while the mouse sweeps over the zoom at 1280x800: a frame every 8.8 ms (median;
p99 11 ms), so a steady 120 per second. At 4K at 2x the median was 17.5 ms, with a single worst frame
of 60 ms. The Dock has not run on a real PC yet.

## Switching between apps

![The row of apps](phase2-switcher.png)

| Keys | What they do |
|---|---|
| Cmd-Tab | Go to the app used before. Hold Cmd to see the row of apps, the last one used first |
| Tab, arrows, Home, End, Shift-Tab, \` | Move in the row. A held key stops at the end |
| H, Q | Hide or quit the chosen app without leaving the row |
| Esc, full stop | Cancel |
| Option, when letting go of Cmd | Also bring back a minimized window |
| Cmd-\` | The next window of the same app; with Shift the one before |

- The mouse can choose as well, once it moves. A quick Cmd-Tab shows nothing and switches at once.
- The window server does the switching. The shell only draws, so it works even if the shell is stuck.
- A screen reader says the name of the chosen app.

## Decisions

- **All processes of a program are one app.** Some terminals start one for every window. Cmd-Tab,
  Cmd-\`, hiding and quitting treat them as a Mac would.
- **Minimizing or closing the last window of an app does not leave the app,** as on the Mac. Native
  apps can go on without windows.
- **A shortcut shown as ⌘ in a Linux app's menu is the one to press here.** The window server
  turns it into the app's own.

## Known gaps

- The up and down arrows in the row of apps do nothing yet. On a Mac they show an app's windows,
  which comes with Mission Control in Phase 3. Files cannot be dropped on the row either.
- The Dock has no Open at Login and no Show in Finder yet, and files cannot be dragged out of a
  stack. These come with the file manager and the login screen in Phase 3.
- A picture that is dragged and refused disappears; it will fly back with step 5 (motion).
- Most icons are those that apps bring. Our own come with step 6.
- Restart and Shut Down have not been carried out in a test, only offered.
- Menus of Electron apps stay inside their windows; the bar shows the basic menu for them.
- Some Linux apps put Quit in their File menu as well.
- Pictures in the menus of Linux apps are not shown.
- Log Out and Lock come with the login screen in Phase 3.
