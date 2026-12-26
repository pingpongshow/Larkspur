# Installing Larkspur

[Help](README.md) › Installing Larkspur

Larkspur starts from a USB stick. From there you can try it without changing anything on the
computer, and install it when you are ready. The installer copies exactly the system you tried.

## What a computer needs

| | Needed | Recommended |
|---|---|---|
| Processor | 64-bit x86 (Intel or AMD) or 64-bit ARM, with UEFI firmware | A processor from the last eight years |
| Memory | 4 GB | 8 GB or more |
| Drive | 32 GB free for Larkspur | 64 GB or more |
| Graphics | Any chip with a Mesa driver (Intel, AMD, many ARM chips) | Intel or AMD graphics |
| Network | Not needed to install | Wi-Fi or Ethernet for updates, mail and the browser |

- Graphics chips from NVIDIA have not been tried yet.
- Some Broadcom Wi-Fi chips have no open driver: BCM4322, BCM4331, BCM4352, BCM4360 and BCM43142,
  found in Macs from 2009 to 2015 and in some laptops from Dell, HP and Lenovo. Larkspur for
  x86-64 includes Broadcom's own driver for these chips. It isn't signed, so on a PC with one of
  them, turn Secure Boot off to use Wi-Fi. Macs have no Secure Boot.
- Secure Boot can stay on. Larkspur starts through Debian's signed boot programs and kernel.
- **Intel Macs from 2013 to 2017** (MacBook Air, MacBook Pro, the 12-inch MacBook) work, with
  Wi-Fi, sound, the keyboard's light and the fans. The FaceTime HD camera needs Apple's firmware,
  which Larkspur may not include: the first time it starts on such a Mac and is online, it fetches
  only that part of an Apple update (about 18 MB), checks it and keeps it. Macs from 2018 to 2020
  have Apple's T2 chip, whose keyboard, trackpad and Wi-Fi have no driver in Linux yet.
- Also included: the speakers' amplifiers of many recent laptops, graphics firmware for AMD, Intel
  and NVIDIA (which runs NVIDIA's cards since 2018 with the open driver), films decoded by the
  graphics chip, Thunderbolt docks, and firmware updates of the computer and its devices
  (`fwupdmgr` in Terminal).
- **Vulkan**, which some games and apps draw with, runs on graphics from AMD, on Intel's since about
  2015 and on NVIDIA's with the open driver. On Intel graphics of 2012 to 2014, as in MacBooks of
  2013 and 2014, its driver is incomplete, and some apps pass over it: they then draw with the
  processor, which is slow, or with OpenGL if they can. Apps made with wgpu use it anyway when
  started with `WGPU_ALLOW_UNDERLYING_NONCOMPLIANT_ADAPTER=1` before their name in Terminal.
- **Touch screens and pens** work on computers where Linux drives them, as most laptops and
  tablets with Windows do: see [Touch screens and pens](desktop.md#touch-screens-and-pens).
- **Microsoft Surface:** the Surface Pro 8 works with its touch screen, the Surface Pen, the Type
  Cover and turning the screen; so do the Pro 7+, the Laptop 4 and 5, the Laptop Studio and others
  with Intel's touch controller. The touch controller's driver comes from the linux-surface project
  and isn't signed, so turn Secure Boot off first: in the Surface's own settings (hold the
  volume-up button while turning it on), **Security › Secure Boot › Disabled**. The Surface then
  shows a red bar at every start; that is expected. On the USB stick, touch responds a little more
  slowly; the installed system has the full speed. The cameras of the Surface Pro 8 and later have
  no driver in Linux yet.
- **Apple's MacBooks with a touch screen** have Apple's own processors, which Larkspur doesn't
  start on yet; neither do the other Macs with Apple's processors.
- A security chip (TPM 2.0) is used when there is one, but is not required.

## Getting Larkspur

Download the image for your computer from [the releases](https://github.com/pingpongshow/Larkspur/releases):
`larkspur-VERSION-x86-64.img.xz` for PCs and Macs with Intel or AMD processors, or
`larkspur-VERSION-arm64.img.xz` for ARM computers. Each release lists their checksums in
`SHA256SUMS`. To check a download, compare the release's line with the output of:

```bash
shasum -a 256 larkspur-VERSION-x86-64.img.xz
```

The image is compressed. Unpack it with `xz -d larkspur-VERSION-x86-64.img.xz` to get the
`.img` file below. Some tools, such as GNOME Disks, also read the `.xz` file as it is. You can
also build the image yourself, as described in
[the developer guide](../development.md#building-an-image).

## Making a USB stick

You need a USB stick of 16 GB or more. **Everything on the stick is erased.**

- **On Larkspur:** open Disk Utility, choose the stick in the sidebar, then choose **Write an
  Image to It…** from the Disk menu (or right-click the stick) and pick the `.img` file.
- **On another Linux system:** use its disk tool ("Restore Disk Image"), or in a terminal:

  ```bash
  xz -dc larkspur-VERSION-x86-64.img.xz | sudo dd of=/dev/sdX bs=4M status=progress conv=fsync
  ```

  Replace `/dev/sdX` with the stick. `lsblk` lists the drives; picking the wrong one erases it.
- **Elsewhere:** any tool that writes a raw disk image works.

## Starting from the stick

1. Plug in the stick and turn on the computer.
2. Open the firmware's boot menu. The key differs by maker: often F12, F11, F10, F8 or Esc,
   pressed right after power on.
3. Choose the USB stick.

A welcome screen comes first, with two choices:

![The welcome screen](../images/welcome.png)

- **Try Larkspur** starts the full desktop. Nothing is written to the computer's drives, and
  everything is forgotten when you turn it off. **Install Larkspur** stays in the Dock and in
  Applications, so you can install at any time. Wi-Fi networks you joined go along.
- **Install Larkspur** opens the installer at once.

## Installing

![The installer](../images/installer.png)

The installer takes you through these steps: language and keyboard, disk, encryption, your
account, a summary, then the installation itself.

### Choosing a disk

- If the computer has more than one disk, nothing is chosen for you. The USB stick you started
  from is never offered.
- Each disk shows its size and the systems and volumes found on it, so you know what would be
  lost.
- **Erase the whole disk** needs a second, explicit confirmation. Nothing is written before that.

### Next to another system

Larkspur can be installed beside Windows or another Linux system when the disk has a GPT
partition table, a start (EFI) partition, and 32 GB of free space in one piece.

- Larkspur never shrinks another system's volumes. If there is not enough free space, make room
  in the other system first (in Windows: Disk Management › Shrink Volume), then start the
  installer again.
- A menu appears for five seconds at every start and lists the systems found.
- A Windows system encrypted with BitLocker is started by the firmware itself, so it does not
  ask for its recovery key.
- If the installation fails, the partitions it made are removed again.

### Encryption

Encryption protects your files if the computer is lost or stolen. It is **off** unless you turn
it on, and can be turned on or off later in Settings › Privacy & Security without moving any data.

When it is on, the disk opens with **your account's password** when the computer starts, and
you are logged in at the same time, so there is one password to type.

| How the disk opens | Details |
|---|---|
| Password, with a security chip (TPM 2.0) | At least 6 characters. The chip stops guessing after a few dozen tries |
| Password, without a chip | At least 12 characters, because a copied disk could be guessed at without limit |
| Recovery key | Always made, and shown once. **Write it down and keep it somewhere safe** |
| Recovery USB drive (optional) | A small key file on any USB drive. The disk opens while it is plugged in |

See [Security and privacy](security.md#disk-encryption) for more.

### Your account

Your full name, an account name, a password, and a name for the computer on the network.
This account is an administrator: its password is asked for before the system is changed.

### Installing and the first start

The progress shows each step. When it is done, remove the stick and restart. If anything
fails, the installer says what went wrong and whether the disk had already been changed.

## What is on the disk

| Partition | Size | Holds |
|---|---|---|
| Start (EFI) | 1 GB | The boot programs and kernels |
| System A | 8 GB | The system, read-only, checked as it is read |
| System B | 8 GB | Empty at first. The next update is written here |
| Larkspur | The rest | Your files, settings and apps (Btrfs, encryptable) |

Because the system has two places, an update never changes the system that is running, and a
failed update goes back by itself. See [Updates, snapshots and recovery](updates.md).

## After installing

- Join a network in the menu bar or in Settings › Wi-Fi.
- Add mail, calendar and contact accounts in Settings › Internet Accounts.
- Choose an appearance, wallpaper and accent colour in Settings › Appearance and Wallpaper.
- Find more apps in **Software**. See [Installing apps](software.md).
- Plug in a USB disk to use it for backups. See [Backup disk](updates.md#backup-disk).
