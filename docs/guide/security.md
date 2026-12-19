# Security and privacy

[Help](README.md) › Security and privacy

## Passwords and administrators

- The first account is an **administrator**. Changes that affect the whole computer (other users,
  disks, updates, the firewall) ask for an administrator's password.
- Passwords for websites, mail and internet accounts are kept in the **keyring**, which opens
  when you log in. They are never written to plain files.
- The system itself is read-only. An app can't change it, even with your password, except through
  Larkspur's own tools.

## Disk encryption

Encryption keeps your files unreadable without your password, for example if the computer is lost.
Turn it on or off in **Settings › Privacy & Security › Disk Encryption** (or while installing).
Turning it on or off doesn't move your files and you can keep working, but it takes some time.

- The disk opens with your **login password** when the computer starts, and you are logged in at
  the same time.
- With a security chip (TPM 2.0), the chip limits how often a password can be guessed, so 6
  characters are enough. Without one, the password must have 12 characters or more.
- A **recovery key** is made and shown once. **Write it down and keep it apart from the
  computer.** It opens the disk if the password is forgotten. **New Key…** replaces it.
- A **recovery USB drive** is optional: with it plugged in, the disk opens without a password.
- After a repair, a new main board or a firmware update, the chip may not recognize the computer;
  then the recovery key is asked for once, and you choose a password again.

> Without the password or recovery key, nobody can open an encrypted disk, including you.

![Privacy & Security](../images/settings-privacy.png)

## App permissions

| What | Who may use it |
|---|---|
| **Screen pictures and recordings** | Only Larkspur's Screenshot. Other apps can't even see that it is possible |
| **Showing your screen** (video calls) | Any app, after you pick a screen or window each time. A sign in the menu bar shows it; click it to stop |
| **Controlling the computer from afar** (RustDesk and other remote-control apps) | Any app, after you pick the screen. A Flathub app may be allowed to come back without asking (*Allow without asking again*); take that back under Remote Control in Settings › Privacy & Security. A sign in the menu bar shows it; click it to stop |
| **Camera and microphone** | Flathub apps and websites, after a question. Change your answers in Settings › Privacy & Security |
| **Your files** | Flathub apps see only what you pick in an open or save dialog |
| **Keys and the clipboard of other apps** | Nobody, except an app you let control the computer. Only the window in front gets keys and the clipboard |
| **Opening at login and running in the background** | Apps you allow; see Settings › Login Items |

**Apps that are not in a container**, such as programs you build or install from a `.deb`, can do
what your account can: read your files and use the camera and microphone without asking. That is
how Linux works for programs you run, and Settings says so. The microphone's sign always appears in
the menu bar when it is in use, whoever uses it.

## Opening apps for the first time

Before an app that did not come with Larkspur opens for the first time, Larkspur asks.

- **Flathub apps** are not asked about: Flathub signs them, and the signature is checked.
- **Signed apps** say who made them. Larkspur vouches for each developer who can sign.
- **An app changed after it was signed** doesn't open.
- **Unsigned apps** open after a warning, if you choose to.

## Firewall

**Settings › Network › Firewall.** The firewall is off at first: Larkspur doesn't listen to the
network, except so that printers and other computers can find it, and for remote login if you
turn that on.

- **Block all incoming connections:** not even printers and other computers can find this one.
- **Stealth mode:** the computer doesn't answer pings.
- **Allow remote login (SSH):** only when remote login is on.

## Browser and Mail

- Browser blocks trackers that follow you across sites, asks before a site uses the camera,
  microphone or your location, and runs each site separately.
- Mail doesn't load pictures from the internet until you ask, as they can tell a sender when you
  read their message. It warns about links that lead somewhere other than they say.

## Privacy

- **Search** indexes your files on your computer; nothing leaves it.
- **Weather** sends only the city you type, and later your position rounded to about a kilometre,
  to Open-Meteo.com. **Calculator** fetches exchange rates from the European Central Bank only
  while currencies are shown.
- Larkspur collects no usage data and has no accounts of its own.
