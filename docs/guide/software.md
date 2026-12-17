# Installing apps

[Help](README.md) › Installing apps

Larkspur's own apps come with the system. Everything else comes from **Flathub** through the app
**Software**, or as an app bundle you download.

## Software: apps from Flathub

![Software](../images/software.png)

- **Browse** suggested apps, all apps by category, or search. Each app has a page with pictures,
  its license, its size, and **What It Can Reach**: what the app may access, in plain words.
  Orange marks access that its container barely limits.
- **Get** on an app's card or **Install** on its page installs it with one click, for your account alone. A ring
  shows how far it is; click it to stop. Then the card says **Open**, or **Update** when there
  is a newer version. No password is needed and nothing of the system changes.
- **Updates** install by themselves once a day, but not over a connection that costs money.
  Turn that off in Software's settings.
- **Remove** an app from its page. Software offers to move the app's data to the Trash too.

Flathub apps run in containers. Each one sees only what it is allowed to, and files only when
you pick them in an open or save dialog. Camera and microphone access is asked for, and can be
changed later in Settings › Privacy & Security.

An office suite (LibreOffice), Firefox, Chrome and thousands of other apps are on Flathub.

## App bundles

A Larkspur app can also be a single folder whose name ends in `.app`.

- **To install**, drag it into Applications.
- **To remove**, drag it to the Trash.
- **The first time** you open an app that did not come with the system, Larkspur asks first.
  An app signed by a developer that Larkspur trusts says who made it. An app that was changed
  after it was signed does not open at all. See [Signed apps](security.md#opening-apps-for-the-first-time).

## Linux apps

Most Linux apps fit in without changes:

- Their menus appear in the menu bar (GTK, Qt and Firefox), and their windows get Larkspur's
  title bar where they allow it.
- ⌘ shortcuts are translated, so ⌘C copies in every app.
- They use Larkspur's open and save dialog, notifications, icons, pointers and sounds.
- Older X11 apps run too.

Apps that draw their own title bar keep it. Electron apps keep their menus inside their windows,
and the menu bar offers a basic menu for them.

## Programs from Debian

The system itself is read-only, so `apt install` doesn't change it. For command-line tools and
development, use a container: Terminal has `distrobox` and `podman`.

```bash
distrobox create --image debian:13 --name dev
distrobox enter dev
sudo apt install build-essential
```

The container sees your home folder, and its programs run in your Terminal.

## Darwin apps

On PCs with Intel or AMD processors, **Darling** can run some programs built for Darwin (Mach-O
binaries for x86-64). It is optional and not installed by default.

- When Darling is installed, such an app bundle appears in Applications and opens like any
  other.
- Command-line programs work in many cases. Simple windowed (AppKit) programs can work; most
  large apps don't yet.
- Darling does not run on ARM computers. Without it, Larkspur says why such an app can't open.

Developers can also rebuild open-source AppKit apps from their source code for Larkspur; see
[the developer guide](../development.md#porting-appkit-apps).
