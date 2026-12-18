# Troubleshooting

[Help](README.md) › Troubleshooting

## The computer doesn't start from the USB stick

- Open the firmware's boot menu (often F12, F11, F10, F8 or Esc right after power on) and choose
  the stick. Some computers list it twice; choose the entry with "UEFI".
- Larkspur needs UEFI. On very old computers, turn off "Legacy" or "CSM" mode in the firmware.
- If Secure Boot refuses to start it, make sure the firmware trusts Microsoft's third-party
  certificate ("Allow Microsoft 3rd party UEFI CA"), which signs Debian's boot program.
- Write the stick again, as described in [Installing Larkspur](install.md#making-a-usb-stick).

## The screen stays black or the desktop doesn't appear

- After an update: wait. If the new version doesn't reach the desktop, the computer restarts and
  after three tries goes back to the version before by itself.
- Hold the **space bar** while the computer starts and choose **Larkspur Recovery**, then
  **Start Another Version**.
- NVIDIA graphics have not been tried yet. Use the computer's built-in graphics if it has them.

## I forgot my password

- If others can log in as an administrator, they can set a new one in Settings › Users.
- Otherwise start **Larkspur Recovery** (hold the space bar while starting) and choose **Change a
  Password**. An encrypted disk asks for its recovery key first.
- **Without the password or recovery key, an encrypted disk can't be opened**, not even in
  Recovery.

## The disk asks for the recovery key

That happens after a repair, a new main board, or a firmware update, when the security chip no
longer recognizes the computer. Type the recovery key once, then choose a password again.

## An app doesn't respond

- Its menus still open, and **Quit** works. If it doesn't quit, choose **Force Quit…** from the
  flower menu (⌥⌘Esc), or right-click its icon in the Dock: an app that has stopped responding offers **Force Quit**.
- **Activity Monitor** shows what an app is doing and what it uses.
- Crashes are recorded in **Logs** (in Utilities), under **Crashes**.

## A Linux app looks or behaves differently

- Apps that draw their own title bar keep it.
- If a shortcut does something unexpected, add a rule for that app in Settings › Keyboard ›
  Linux Apps, or have its keys passed on unchanged.
- Electron apps keep their menus in their windows.

## Wi-Fi doesn't connect

- Check that Wi-Fi isn't turned off by a switch or key on the computer. Settings says so if it is.
- Networks that need a sign-in page (hotels, trains) open it in Browser.
- For company networks, ask for the user name, password and whether a certificate is needed.
- If no Wi-Fi networks appear at all on a PC with a Broadcom chip, Secure Boot may be keeping
  Broadcom's driver from starting. Turn Secure Boot off in the computer's firmware settings, or
  use Ethernet or a USB Wi-Fi adapter. See [What a computer needs](install.md#what-a-computer-needs).

## The touch screen or the pen doesn't respond

- On a Surface, Secure Boot must be off for the touch controller's driver; see
  [What a computer needs](install.md#what-a-computer-needs). `lsmod | grep ithc` in Terminal says
  whether it started, and `systemctl status 'iptsd@*'` whether the program for touch and the pen
  runs.
- If touch lands in the wrong place on a computer with two screens, it belongs to the built-in one.
- If the keyboard on the screen doesn't come up, the computer may think a keyboard is at hand. Turn
  on **Settings › Accessibility › Accessibility Keyboard**.

## The camera of a MacBook doesn't work

- The FaceTime HD camera of Intel MacBooks from 2013 to 2017 needs Apple's firmware, which
  Larkspur fetches from Apple the first time the Mac is online. Connect to the internet, wait a
  minute and open the app that uses the camera again.
- `systemctl status larkspur-facetimehd` in Terminal says whether it was fetched.

## The printer isn't found

- The printer and the computer must be on the same network.
- Add it by its address in Settings › Printers › **Add by address…**.
- If the firewall is set to **Block all incoming connections**, printers can't be found.

## Sound or a screen is missing

- Choose the output in Control Center or Settings › Sound. Plugged-in headphones and displays with
  sound appear there.
- Settings › Displays lists every screen. A change that makes the screen unreadable goes back by
  itself after 15 seconds.

## Getting more detail

- **System Information** (in Utilities) describes the hardware. **File › Save Report** saves it
  all as text, ready to attach to a bug report.
- **Logs** shows the messages of the current start and the starts before, with errors and warnings
  marked.

## Reporting a problem

Please include what you did, what you expected and what happened, plus Larkspur's version (About
This Computer) and, if you can, a System Information report and the relevant part of Logs.
Leave out anything personal: reports and logs can contain names of files and networks.
