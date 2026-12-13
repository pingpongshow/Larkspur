# Phase 2 status

*Last updated 2026-12-12. See [PLAN.md](../PLAN.md) section 9 for the steps.*

| Step | Status |
|---|---|
| 1. Menu bar | **Built**, see below |
| 2. Dock | **Built**, see below |
| 3. App switching | **Built**, see below |
| 4. Shortcut translation | **Built**, see below |
| 5. Motion | Built; speeds and curves not yet compared with recordings of a Mac |
| 6. Own artwork | **Built**, see below |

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

## Shortcuts in Linux apps

![The keyboard settings](phase2-keyboard.png)

Cmd works as Control in every Linux app, and the keys for moving through text are those of a Mac
(phase 0). New is what differs from app to app:

| App | Examples |
|---|---|
| Firefox | Cmd-1 to 9 for tabs, Cmd-Option-arrows, Cmd-Y history, Cmd-J downloads, Cmd-Option-I inspector |
| Chromium, Chrome, Brave, Edge, Vivaldi | The same with their own keys, Cmd-Shift-J downloads |
| File managers | Cmd-Up, Cmd-Down, Cmd-[ and ], Cmd-Delete, Cmd-I, Cmd-Shift-G, Cmd-Shift-full stop |
| LibreOffice, GIMP | Cmd-Shift-Z redoes, Cmd-Option-F replaces (LibreOffice) |
| VS Code and its relatives | Cmd-G, Cmd-Option-F, moving between tabs and cursors |
| Remote desktops, virtual machines, Steam games | Get every key unchanged, apart from those of the system |

- **Control edits text as on a Mac:** Control-A, E, F, B, N, P, D, H and K, also with Shift.
  Control-click opens the context menu. Not in terminals or Emacs, and it can be turned off.
- **Settings** are in the flower menu under Keyboard: shortcuts of the system, what each modifier key
  does, and shortcuts of your own for all Linux apps or a single one. Menus show those instead.
- **Swap Command and Option** puts Command next to the space bar on a PC keyboard.
- They are kept in `~/.config/larkspur/keyboard.json`. The window server reads it itself, so they work
  without the shell. A file with a mistake leaves everything as it was.

Tested in Firefox, Chromium, GNOME Text Editor, Electron, GNOME Files, LibreOffice Writer and foot.

## Motion

![A window on its way into the Dock](phase2-genie.png)

- **Genie:** a minimized window bends towards its place in the Dock and slides in, and comes out the same
  way, with the Dock at any edge. Shift makes it slow. Asked to come back half way, it turns around.
  A sheet goes along in its window.
- **Scale** is the other choice, in the Dock's settings under "Minimize windows with".
- **Opening and closing:** windows grow a little and fade in, and fade away when closed. Sheets come out of
  the title bar and go back there. Menus fade when they close, but not when another follows.
- **Full screen:** the window grows while what it showed fades into what the app draws for the new size.
  Its corners and shadow go gradually.
- **A drag that nothing takes** flies back to where it began.
- **With reduced motion** all of these only fade. `LARKSPUR_REDUCE_MOTION=1` turns it on until there are
  settings for it.
- The window server moves pictures of windows, taken when the motion starts. So it is smooth even if the app
  is busy, and an app that has quit can still fade.

## Artwork

![The wallpaper window](phase2-wallpaper.png)

Everything is our own, and written as programs that draw or compute it (`artwork/`, and `cursor.rs` for
the pointers). So it can be made again in any size, and no license of others is involved.

| What | Where it is used |
|---|---|
| **Icons** for apps, folders, kinds of files, devices and signs | Our apps, the Dock, alerts, and Linux apps through the icon theme `Larkspur`. Papers show the ending of the file's name |
| **Pointers** | Drawn sharp for every scale. Linux apps, X11 apps too, get the same as the pointer theme `Larkspur`. The one for waiting is our flower, turning |
| **Wallpapers:** Larkspur, Petals, Silk, Dunes, Aurora, Prism | Each in a light and a dark version, 3840x2400. It fades from one to the other with the appearance |
| **Sounds:** eight alerts, and more than twenty for what happens | Alerts, the trash, removing from the Dock, and login. Linux apps get them as the sound theme `Larkspur` |

- **Wallpaper…** in the flower menu chooses one of ours, a photo or a plain colour, and how it fills the
  screen. Photos can be dropped on the window. They are read in a restricted process of
  their own, so a damaged photo cannot take the window server down.
- **Sound…** in the flower menu chooses the alert and its volume, and turns effects and the sound at login
  on or off.
- **A shortcut or key that nothing takes** makes the alert sound in our apps, as on a Mac. Linux apps reach
  the same alert when they ask for the system's bell.
- **New windows** open clear of the Dock, and are made smaller if they do not fit on the screen.

## Decisions

- **All processes of a program are one app.** Some terminals start one for every window. Cmd-Tab,
  Cmd-\`, hiding and quitting treat them as a Mac would.
- **Minimizing or closing the last window of an app does not leave the app,** as on the Mac. Native
  apps can go on without windows.
- **A shortcut shown as ⌘ in a Linux app's menu is the one to press here.** The window server
  turns it into the app's own.

- **Your own shortcuts come first,** then what an app is known to need, then the general rules.
- **Quitting is a rule too.** Firefox quits by its own shortcut, as only then does it remember all of
  its windows. Apps without such a rule are asked to close their windows.

## Known gaps

- The rules for VS Code, GIMP, Chrome, Brave, Edge, Vivaldi, KDE's and other file managers, and for
  remote desktops, are written from general knowledge of those apps and have not been tried in them.
- A Mac's other Control keys (T, O, Y, L and V) are passed on to Linux apps as they are.
- Hiding, minimizing, full screen and Force Quit have fixed shortcuts.
- The up and down arrows in the row of apps do nothing yet. On a Mac they show an app's windows,
  which comes with Mission Control in Phase 3. Files cannot be dropped on the row either.
- The Dock has no Open at Login and no Show in Finder yet, and files cannot be dragged out of a
  stack. These come with the file manager and the login screen in Phase 3.
- The speeds and curves of the animations are set by eye and from general knowledge of a Mac. The plan
  asks for a comparison with recordings of one, which is still to be done.
- A window of an app that crashes disappears without fading.
- Once in an animation a frame comes about 50 ms late in the test VM, as before this step.
- All screens show the same wallpaper. A choice for each of them comes with the Settings app.
- The sounds were checked by measuring recordings of them in the VM. Nobody has judged them by ear yet, and
  no real loudspeaker has played them.
- There are sounds for screenshots, the volume keys, devices, the battery and messages, but nothing in
  Larkspur plays them until Phase 3. Linux apps that ask for them get them already.
- Apps of others keep their own icons. Those are not put into our shape.
- Restart and Shut Down have not been carried out in a test, only offered.
- Menus of Electron apps stay inside their windows; the bar shows the basic menu for them.
- Some Linux apps put Quit in their File menu as well.
- Pictures in the menus of Linux apps are not shown.
- Log Out and Lock come with the login screen in Phase 3.
