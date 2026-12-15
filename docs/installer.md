# The installed system and its installer

Status: built, 2026-12-14. Updates and recovery are described in [updates.md](updates.md).
Opening the disk with a security chip was tested with the x86-64 build in an emulated PC
(`image/os/test-unlock.sh x86-64 chip`): a short password, the stop after too many
guesses, both ways of recovery, and a computer whose chip was replaced.

## One image for both

The USB stick holds the same system that ends up on the drive: a start
partition, and a read-only `/usr` with its checksums (dm-verity). Started from
the stick, everything else is in memory. Installing copies those partitions, so
what was tried is exactly what is installed.

## Starting from the stick

A welcome screen comes first, with two choices (`larkspur-live-shell` starts it in
place of the menu bar and the Dock):

- **Try Larkspur:** the full desktop. Nothing is written to the computer's
  drives, and everything is forgotten when it is turned off. *Install Larkspur*
  stays in the Dock and in Applications, so it can be installed at any time
  without starting again. Wi-Fi networks that were joined go along.
- **Install Larkspur:** the installer at once.

## What is on the drive

| Partition | Size | Holds |
|---|---|---|
| Start (ESP) | 1 GB | shim, systemd-boot, kernels |
| System A + its checksums | 8 GB + 128 MB | `/usr`, read-only, checked while it is read |
| System B + its checksums | the same | Empty at first; the next update goes here |
| Larkspur | the rest | Btrfs in LUKS2 |

- The large volume has subvolumes for the system's changeable part, `/home` and
  snapshots. `/Applications` is in the first.
- **Settings in `/etc`:** the image brings its own, and changes lie over them
  (overlayfs). What nobody changed follows the system when it is updated.
- **Secure Boot** stays on: shim, systemd-boot and kernel are Debian's signed
  ones. The small system that starts first (initrd) is not signed that way yet.

- **No text on the screen** while starting (`fbcon=map:9`): the start picture stays
  until the desktop or the login screen has its first one. To see messages, press
  `e` in the start menu and remove `quiet splash fbcon=map:9`.

## Encryption

- A choice while installing, **off** unless somebody turns it on. The stick itself
  is never encrypted and never asks for a password.
- It can be **turned on and off later** in Settings → Privacy & Security, at once
  and without moving any data. The large volume always has the form of an
  encrypted one (LUKS2). While encryption is off, its key lies open in the
  volume's own header, so everybody can read it, also another Linux. Turning it
  on replaces that key. An SSD may keep a copy of the open key in cells that only
  a laboratory can read; who worries about that encrypts while installing.
- If it is on, it opens with the **account's password** when the computer starts, and
  then logs that user in, so there is one password to type. Settings changes both.
  `passwd` in a terminal changes only the account's.

| Opens the disk | How | Kept in the header as |
|---|---|---|
| Password, with a security chip (TPM 2.0) | 6 characters or more. The chip gives out the key only for the right password, and stops guessing: a few dozen tries, then one every few minutes | `systemd-tpm2` |
| Password, without a chip | 12 characters or more, because a copied disk can be guessed at without a limit | `larkspur-password` |
| Recovery key, always | 256 random bits, shown once. Typed into the same field, with or without dashes | `systemd-recovery` |
| Recovery USB drive, if wanted | A file with a random key of its own on any FAT or exFAT volume. It opens the disk while it is plugged in, like the key of a home. A lost one can be shut out | `larkspur-drive` |

- **Not all computers have a chip**, so nothing depends on it. The installer and
  Settings try the chip on a small file before they trust it with a disk.
- The chip's key is bound to no measurements of the start. So firmware updates
  change nothing, and only another main board or a chip that was cleared needs the
  recovery key. It also means that a changed start system is not noticed. For that
  the initrd has to be signed first, and opening by the chip alone, without a
  password, is not offered before.
- `larkspur-unlock` in the initrd asks and opens. The start picture shows what
  went wrong by the word that it asks with (`wrong`, `wrong-key`, `locked`, `no-chip`).
- `larkspur-disk` changes the keys. Who wants a change has to know the password or
  the recovery key, or has the drive plugged in; turning it on needs an
  administrator. New keys are added before old ones go. After the disk was opened
  with a recovery key or drive, Settings offers to choose a new password.

## Next to another system

- Offered if the disk has a GPT, a start partition, and 32 GB in one free piece.
  Larkspur never makes another system's volumes smaller; the installer says how to
  do that in Windows.
- It gets a start partition of its own (XBOOTLDR) for its kernels. Only the small
  programs that start it go into the other one's, and into a folder of their own.
- A menu shows for five seconds. It lists Windows, and other Linux systems by the
  programs found. An encrypted Windows is started by the firmware itself
  (`reboot-for-bitlocker`), or it would ask for its own recovery key. That setting is written only when Windows is on the disk: the firmware of an emulated ARM PC stops at it.
- Not next to a Linux whose partitions have the same types as ours (root, `/usr`,
  XBOOTLDR), as each would take the other's for its own. A Larkspur that is there
  already can be replaced while the rest stays.
- If it fails, its partitions are removed again.

## The installer

Language and keyboard, disk, encryption, account, summary, progress, done.

- It never selects a disk by itself if there is more than one, and does not list
  the stick it runs from.
- It names what will be lost: the disk, its size, and the systems and volumes
  found on it. Erasing needs a second, explicit confirmation.
- Nothing is written before that confirmation.
- The part that needs the administrator's rights is a separate process. It gets
  passwords through a pipe, never as arguments, files or log lines.
- If something fails, it says what, and whether the disk was already changed.

## Tests

| What | Where |
|---|---|
| The installer's window, with a helper that only pretends | `tests/installer_test.py` |
| The welcome screen | `tests/welcome_test.py` |
| The page in Settings | `tests/settings_disk_test.py` |
| The keys of a disk, on a file | `tests/disk_test.py` |
| Installing with encryption and opening the disk in every way, in an emulated PC | `image/os/test-unlock.sh` |
| Installing beside another system, then replacing that Larkspur: only it goes | `image/os/test-replace.sh` |
| Anything else in an emulated PC | `image/os/pc.sh`, with `CHIP=1` and `KEYS=1` |

**Tests use virtual disks only.** Installing on a real computer's drive needs the
owner's clear yes each time.
