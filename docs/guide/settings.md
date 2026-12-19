# Settings

[Help](README.md) › Settings

![Settings](../images/settings.png)

Open **Settings** from the flower menu, the Dock, or ⌘Space. Every change takes effect at once.
The search field at the top knows other words for things too ("ethernet" finds Network).
Changes that affect the whole computer ask for an administrator's password.

The sidebar is in the order of the Mac. **General** holds About, Software Update, Storage, Login
Items, Language & Region and Date & Time; the search finds them too.

## Storage

How full the disk is, as a bar with a colour for apps, documents, pictures, music, videos,
downloads, the Trash, and the system with everything else. **Recommendations** empties the Trash
or opens Downloads to look through. Sizes are measured on your computer when the page opens.

## Wi-Fi, Bluetooth and Network

- **Wi-Fi:** join networks, including hidden ones, and forget them. Company networks
  (WPA2/WPA3 Enterprise, 802.1X) take a user name and password, with the server's certificate if
  needed.
- **Bluetooth:** find and pair devices. Pairing shows a code to compare on both devices.
- **Network:** each connection's details, with addresses set by hand (IP address, subnet mask,
  router, DNS) or automatic. **VPN:** add WireGuard or OpenVPN connections from their files.
- **Tailscale:** Tailscale comes with Larkspur. Turn it on (it asks for an administrator), click
  **Sign In…** and sign in in your browser: the computer joins your tailnet, the private network
  of your own devices. **Use Tailscale subnets** reaches the networks your devices share, such as
  your home network, while the network the computer is on is still reached directly. **Exit node**
  sends all traffic through one of your devices, and **Allow local network access** keeps
  printers and other devices nearby reachable meanwhile. Turned on, Tailscale shows in the menu
  bar: its menu has the switch to connect, this computer, the exit node and your devices; click a
  device to copy its address.
- **Firewall:** see [Security and privacy](security.md#firewall).

![Network settings](../images/settings-network.png)

## Appearance, Wallpaper, Desktop & Dock, Menu Bar

- **Appearance:** light, dark, or automatic; nine accent colours; reduce motion. Open windows
  change at once, Linux apps included.
- **Wallpaper:** Larkspur's pictures, your own photos, or a plain colour.
- **Desktop & Dock:** the Dock's size, zoom, position, hiding and minimize effect; whether a
  click on the wallpaper shows the desktop; desktops and Overview.
- **Menu Bar:** what the right end shows, and the clock's format.

## Displays

Resolution, refresh rate, size of everything (scale), rotation, mirroring, arrangement of several
screens, the main screen, and **Night Light** (warmer colours in the evening, on a schedule or
from sunset to sunrise). Tablets and computers whose screen folds back have **Rotate
Automatically**: the screen turns as you hold it while the keyboard is away. A change that makes the screen unreadable goes back by itself after
15 seconds unless you keep it.

## Accessibility

The screen reader, reduced motion and more. See [Accessibility and languages](accessibility.md).

## Notifications and Sound

- **Notifications:** for each app, banners, quiet delivery or nothing.
- **Sound:** output and input devices, volumes, the alert sound, and sound effects.

## Keyboard, Mouse and Trackpad

- **Keyboard:** key repeat; up to four layouts (⌃Space switches, and the menu bar shows which is
  active); system shortcuts; modifier keys (**Swap Command and Option**); **Linux Apps** for
  per-app shortcuts; and whether the Control key edits text.
- **Mouse** and **Trackpad** are set apart from each other: speed, scrolling direction, clicking,
  and gestures.

## Lock Screen, Privacy & Security, Users

- **Lock Screen:** when displays turn off, when the screen locks, and when the computer sleeps.
  For everybody (an administrator's password is asked): a message on the lock screen and the
  login window, whether the login window lists the users or asks for a name and password, and
  whether it shows the Sleep, Restart and Shut Down buttons.
- **Privacy & Security:** disk encryption, the recovery key, app permissions. See
  [Security and privacy](security.md).
- **Users:** add and delete people, change passwords and pictures, choose administrators, and
  turn on automatic login. Deleting someone can keep their files.

## Internet Accounts

Add a **CalDAV** or **CardDAV** server, such as Nextcloud or Fastmail, for calendars, reminders
and contacts. Larkspur finds the calendars and address books by itself. Passwords are kept in the
keyring, never in a file, and only encrypted connections are used. Mail accounts are added in
Mail.

![Internet Accounts](../images/settings-accounts.png)

## Printers and Login Items

- **Printers:** see [Printing and PDF](printing.md).
- **Login Items:** apps that open when you log in, and apps that asked to run in the background.

## Date & Time, Language & Region

- **Date & Time:** set automatically or by hand, the time zone, and the clock in the menu bar.
- **Language & Region:** the language of Larkspur and its apps (English, Deutsch, Français or
  Español), the formats of dates, times and numbers for some 240 regions, 24-hour time, and the
  first day of the week. Larkspur's apps follow at once; Linux apps follow after you log in again.

## Search, Battery, Software Update, About

- **Search:** folders that search leaves out, and whether it reads the words in documents.
- **Battery:** charge, what uses power, and energy modes.
- **Software Update:** see [Updates](updates.md#software-update).
- **About:** the computer's name, Larkspur's version, the hardware, and storage.

## Where settings are kept

Each setting is a small file in `~/.config/larkspur`. Everything that uses a setting watches its
file, so changes apply right away, even if Settings is closed.
