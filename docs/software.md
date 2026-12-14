# Software: apps from Flathub

Larkspur's own apps come with the system. All others come from **Flathub**, as Flatpak apps in containers, through the app **Software**.

- **What it shows:** some apps to start with, all apps by group, a search, what is installed and what has an update. Each app has a page with pictures, its license, its size and *What It Can Reach*: the container's permissions in plain words. Orange marks those that the container keeps from little.
- **For one user, without a password.** Everything goes into `~/.local/share/flatpak`. Nothing of the system changes.
- **Updates** come by themselves once a day (`larkspur-apps.timer`), not over a connection that costs money, and can be turned off in its settings.
- **Removing** offers to move the app's data to the Trash. Shared parts that no app needs any more go along.

## How it is made

| Part | What it does |
|---|---|
| `SoftwareWork` | Reads the catalogue (AppStream, 50 MB of XML, with expat) and keeps a short form in `~/.cache/larkspur/software`; puts permissions into words. No windows, so it has unit tests |
| `larkspur-apps` | A small C program on `libflatpak` that fetches, installs, updates and removes, and tells how far it is. Stopping it stops the work cleanly |
| `Software` | The windows |

The catalogue is signed by Flathub, and so is each app. The key comes with us, in `flathub.flatpakrepo`. Only the pictures on an app's page are fetched while looking at it.

`larkspur-apps` takes only whole names of apps from that one store: no files, no addresses, no other sources.

## In the window server

Flatpak makes a way in of its own for each app (`wp_security_context_v1`). An app that comes in that way can't see the settings of the screens, can't open another way in, and always carries the name that its container gives it, so it can't pass for Settings.

## Opening an app for the first time

Larkspur asks before it opens an app that nobody vouches for. Apps that Flatpak has unpacked are not asked about, as the store's signature was checked. A file that merely lies next to them is.

## For those who write programs

`distrobox` and `podman` are in the system: `distrobox create --image debian:13` makes a Debian with `apt`, in a container that sees the home folder. The system itself stays read-only.

## Tests

`apps/Software/Tests`; `tests/software_test.py` with a store that is only pretended; `tests/container_test.py` for the window server; `tests/flatpak_test.py` with the real Flathub, by hand.

## Not there yet

Paid apps, reviews, other stores, apps for all users, choosing a version, changing permissions (only camera and microphone, in Settings).
