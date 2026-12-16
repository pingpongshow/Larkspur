# Updates, snapshots and recovery

[Help](README.md) › Updates, snapshots and recovery

## Software Update

**Settings › Software Update** looks for a new version of Larkspur, says what is new, installs
it with its progress shown, and asks you to restart.

- It looks once a day, not on battery. Installing by itself is off until you turn it on.
- An update can also come from a folder on a USB drive.
- Anyone at the computer can look for updates; installing one asks for an administrator's
  password.

How an update works keeps it safe:

- **The system has two places.** An update is written to the one that is not running, while you
  work. Nothing you are using changes, so a power cut can't leave a half-updated system.
- **Every update is signed.** Without the right signature nothing is installed, wherever it came
  from. An older version is never installed as an "update".
- **It goes back by itself.** If the new version doesn't reach the desktop three times, the
  version before starts again, and Settings tells you so.
- **Go Back…** in Software Update starts the version before by hand.

Apps from Flathub update separately, in Software. See [Installing apps](software.md).

> There is no public update server yet, so Software Update says that no address is set. Updates
> from a USB folder work.

## Snapshots

![Snapshots](../images/snapshots.png)

Every hour Larkspur keeps a picture of everyone's home folder: a **snapshot**. It takes a moment,
and only needs space for what changes afterwards.

- **Kept:** every snapshot of the last 24 hours, one a day for 30 days, and one a week for eight
  weeks. If the disk becomes nearly full, the oldest go first.
- **The Snapshots app** shows any folder as it was at any of those moments, marks what changed or
  disappeared since, opens files as they were, and brings them back: to their place or somewhere
  else. Whatever is replaced goes to the Trash.
- **In Files**, **Older Versions…** in a file's menu shows only the moments when that file was
  different.
- Everyone sees only their own files. A snapshot can't be changed.
- Turning hourly snapshots off, and deleting snapshots, need an administrator.

Snapshots are on the same disk as your files. They protect against mistakes, not against a broken
or stolen disk. For that, use a backup disk.

## Backup disk

Choose a USB disk in the Snapshots app to use for backups. **It is erased and then used for
nothing else.**

- The disk is encrypted, unless you turn that off.
- The latest snapshot is copied when the disk is plugged in, and every hour while it stays. Only
  what is new is copied.
- On the backup disk, a snapshot a week is kept until the disk is full.
- A disk with backups can be opened on another Larkspur computer with its password.

Not available yet: backups over the network, leaving folders out, and restoring a whole computer
from a backup disk during installation.

## Recovery

The start menu has a third entry, **Larkspur Recovery**. It runs the last version known to work,
entirely in memory. To reach it, hold the **space bar** while the computer starts, or click
**Restart to Recovery…** in Settings › Software Update.

![Recovery](../images/recovery.png)

Recovery offers:

- **Change a Password**, for someone who can't log in. An encrypted disk needs its recovery key
  or a current password first.
- **Start Another Version**: the one before, or the newer one again.
- **Open the Desktop**, with Disk Utility, Terminal and Browser, to rescue files or look at the
  disk.

Anyone who can start Recovery can change a password on a disk that is not encrypted, as they
could also take the disk to another computer. Encryption is what protects against that.
