# Snapshots

Status: built, 2026-12-14.

Every hour the system keeps how all home folders are (a read-only Btrfs snapshot
in `/.snapshots/home`, named after its time in UTC). That takes a moment, and
space only for what changes afterwards. The app Snapshots shows them.

- **Kept:** all of the last 24 hours, one for each day of the last 30, and one for
  each week of the last eight. If less than a tenth of the disk is free, the oldest
  go first.
- **Who sees what:** folders keep their owner and rights, so everybody only sees
  their own files. Nobody can change a snapshot.
- **The app** runs as the user. It shows a folder at any moment, with what has changed
  or is gone since, opens files as they were, and brings them back: to their place
  or to another. What is replaced goes to the Trash. *Older Versions…* in Files shows
  only those moments in which a file was different.
- **Backup disk:** a USB disk that is used for nothing else, encrypted unless
  somebody turns that off. The latest snapshot is copied when it is plugged in and
  every hour, and only what is new (`btrfs send`). There, weekly ones are kept until
  the disk is full. A copy that broke off is thrown away. A disk with backups can be
  used again on another computer with its password.
- **Rights:** taking a snapshot and opening the backup disk is free for whoever sits
  at the computer. Deleting one, the hourly switch, and choosing or erasing a disk
  need an administrator (`org.larkspur.snapshots.policy`).

The password of the backup disk is in `/etc/larkspur/backup.key`, which only the
administrator can read. That file lies on the system's disk, so it is only safe from
a thief if that one is encrypted too.

Snapshots are not a backup: without a second disk they are lost with the first one.

Not done: backups to the network, choosing folders that are left out, and bringing
back a whole computer from a backup disk during an installation.
