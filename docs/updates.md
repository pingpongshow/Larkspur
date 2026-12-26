# Updates and recovery

Status: built, 2026-12-14. How it was tested is at the end.

## A second place for the system

An installed disk has two places for a system: one runs, the other is empty or
has the version before. An update goes into the other one while people work, and
the next start uses it. Nothing that runs is changed, so there is no half
updated system.

1. `larkspur-update` fetches a list (`larkspur-arm64.json`) and its signature.
   The public half of the key is in the system (`/usr/lib/larkspur/update-key.pem`,
   Ed25519). Without a right signature nothing happens, wherever the files came from.
2. The entry of the old version is taken away first, then the new one is
   written: kernel and start system by their SHA-256, `/usr` and its checksums
   into the partitions. A broken line goes on where it was.
3. `/usr` is read back from the disk, every block against the signed root hash.
4. Only now the partitions get their names, and the start menu its entry, with
   three tries (`larkspur_VERSION+3.conf`).

An older version is never offered as an update, also if somebody copies an old
list with its right signature.

## The way back

- systemd-boot takes away one try at each start. `larkspur-update-started.service`
  looks whether the desktop or the login screen is there and stays for 15
  seconds. Then the version is good, and its entry loses the counter.
- If the desktop does not come up, the computer starts again. If the start gets
  stuck earlier, `larkspur-return.service` does that from the emergency mode, and
  `panic=15` from a kernel that stops.
- After three starts the version before comes back by itself. Settings and a
  notice say so, and that version is not installed by itself again.
- Settings, Software Update, *Go Back…* starts the version before by hand.

`/etc` is laid over the settings of the system, so what nobody changed is renewed.
The accounts were changed by the first user, so `larkspur-root` adds the accounts
that programs of a new version need (`tests/root_test.sh`).

## Software Update in Settings

Looks for a newer version, says what is new, installs it with its progress, and
asks for the restart. It looks every day unless that is turned off (not on
battery, and at a different time on each computer); installing by itself is off
until somebody wants it. An update can also come from a folder on a drive.
Looking is free for everybody at the computer; changing something needs an
administrator (`org.larkspur.update.policy`).

## Where updates come from

`image/os/build.sh` makes everything for an update in `out/update`
(`image/os/release.py`). These files go into a folder of any web server with
HTTPS; its address is given to the build as `UPDATE_ADDRESS`. **There is no such
server yet**, so builds have no address, and Settings says so.

The key for signing is made in the dev VM at `~/larkspur-keys/update.pem`, outside
of the project. Keep a copy of it elsewhere: without it, no installed Larkspur can be
updated any more. It is for tests. Before anything is published, a key has to be
made that stays on a device that is not on the network, and `UPDATE_KEY` names it.

## Recovery

The start menu has a third entry, *Larkspur Recovery*: the version that is known to
work, started the way it starts from the USB stick, in memory and with nothing from
the disk. Hold the space bar while the computer starts, or use the button in
Software Update. It offers:

- **Change a Password**, for somebody who can't log in. An encrypted disk needs its
  recovery key or password first, and then gets the new one too.
- **Start Another Version**: the one before, or the newer one again.
- **Open the Desktop**, with Disk Utility, Terminal and the browser.

Who can start recovery can change a password if the disk is not encrypted. That is
so on every computer whose disk is not encrypted, as the disk could also be read
in another one; Settings says what encryption is for.

## Tests

`image/os/test-update.sh` does all of it in an emulated PC with Secure Boot and two drives: it installs Larkspur, refuses updates that are unsigned, older or damaged, installs one whose kernel stops and one that fails later, sees the old version come back after three tries each, then installs a good one, takes a snapshot and an encrypted backup, starts recovery, changes a password there, and goes back to the older version. First done on 2026-12-14 with the arm64 image. The "updates" there are the same system with a higher number, so what is tested is how an update arrives and starts, not a change of the system itself.
