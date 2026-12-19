# Permissions

What an app has to ask for, who asks, and where the limits are.

| What | Who may | How it is enforced |
|---|---|---|
| Pictures and films of the screen | Only our own Screenshot | The window server shows the protocol to the one program that it has started itself. No other app can even see that it exists |
| Showing the screen to others | Any app, after a question, each time | The app asks the desktop portal, the shell passes that on, and Screenshot lets a person choose a screen or a window. The app gets a stream of that and nothing else |
| Controlling the computer from afar (keys, pointer, scrolling) | Any app, after a question with the screen. An app in a container may be let come back without asking | The app asks `org.freedesktop.portal.RemoteDesktop`; the shell asks as for showing the screen, then passes what the app sends to the window server, which takes it as from the PC's own keyboard and mouse |
| Camera, microphone | Apps in containers (Flatpak) and the websites in a browser, after a question | The portal keeps the answers; Settings › Privacy & Security shows and changes them |
| Files | Apps in containers see only what a person picks in our open and save panel | The file portal |
| Keys and the pointer in other windows, the clipboard in the background | Nobody, but an app let control the computer | There is no such protocol. The clipboard goes to the window that is in front |
| Changes to the system | Administrators, with their password | polkit, one rule for each kind of change |

## What happens when the screen is shown

1. The app calls `org.freedesktop.portal.ScreenCast`. `larkspur-portals.conf` names the shell for it.
2. The shell (`SharePortal.swift`) keeps the request and asks the window server for a picture of the kind `share`.
3. The server starts Screenshot, as for any picture. It asks the shell who wants what (`org.larkspur.Sharing`).
4. A window shows all screens and windows as small pictures. Nothing leaves before *Share* is pressed, and nothing is chosen at first.
5. Screenshot passes the frames to PipeWire (`CSharing`), at most 30 a second, only when something has changed. The portal lets that one app at that one stream.
6. The menu bar shows the same sign as for a film. Pressing it ends all of it, and the app is told.

It also ends when the app goes away, the window is closed, or the screen is unplugged.

## What happens when the computer is controlled from afar

Apps such as RustDesk ask `org.freedesktop.portal.RemoteDesktop`, with a screen from `ScreenCast` in the same session.

1. The shell asks as above, but the window offers only screens (the pointer lands on a screen; a window may move away under it), says that the app can type and use the pointer, and has *Allow* in place of *Share*. With one screen, it is chosen already.
2. An app in a container that asks to be remembered (`persist_mode`) gets *Allow without asking again*, on at first. Its answer is kept in the permission store (table `larkspur`, id `remote-control`), and the app gets restore data naming the screen. The next time it comes back with them, the same screen is shown without a question, while the store still says yes. Settings › Privacy & Security lists these apps under Remote Control, and *Remove* takes it back. Apps not in a container can't be told apart, so they are asked every time.
3. What the app sends (`NotifyPointerMotion`, `…Absolute`, `…Button`, `…Axis`, `…AxisDiscrete`, `NotifyKeyboardKeycode`, `…Keysym`) goes from the shell to the window server (`larkspur_shell_v1.remote_*`). Keys go through the same path as the PC's own keyboard, in the user's layout; a symbol is typed with the key of that layout that has it, with Shift or Option as it needs. A key or button already down is not pressed again, and all that the app holds is let go of when it ends.
4. The menu bar shows the sign as for showing the screen, and pressing it ends it.

Touch is not offered. While the screen is locked, no new control can begin: somebody has to be logged in, with the screen not locked.

## Apps that go on without a window, or open at login

The shell also answers `org.freedesktop.impl.portal.Background`: an app in a container may ask to open at login, and then appears in Settings › Login Items, where it can be turned off. Any app can be added there, or from its menu in the Dock (*Options › Open at Login*). The list is the folder `~/.config/autostart` that all Linux apps know.

## Limits

- **Apps that are not in a container can reach the camera, the microphone and the user's files without asking.** That is how Linux works for programs of the same user, and a switch that only pretended to stop them would be worse than none. Settings says so. The microphone always has its sign in the menu bar, whoever uses it.
- The choice of a screen is not kept for the next time; every time is asked anew. Only apps for remote control in a container may be let come back without asking (above).
- The portal can't tell apps apart that are not in a container, so the question may say "An app".

Tests: `tests/sharing_test.py`, `tests/remote_control_test.py`, `tests/settings_privacy_test.py`.
