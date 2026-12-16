# Audit of interface, system and security

Begun 2026-12-14. It lists what was looked at, what was found, and what was done about it. What is still open is at the end, with the reason.
This was done by those who build the system. It does not replace the outside review in phase 4 of the plan.

## Security: found and fixed

| Found | Why it matters | Now |
|---|---|---|
| Small pictures of files were drawn by a process of its own, but that process could do all the user can | Files draws one for everything in Downloads. A picture or film made to do harm would have had the whole home folder. Shown with a pretended decoder: it read, changed and removed files and opened connections | Locked in with Landlock and a filter for system calls: it reads the system and that one file, writes in a folder that goes, and reaches nobody. `tests/thumbnail_lock_test.py` attacks it from inside |
| Pictures in notifications, covers of what plays, symbols in the menu bar, pictures of users on the login screen and those in Software were decoded by the program that shows them | Apps in containers hand over such files, and the shell and the login screen have more rights than they do | All go through `larkspur-picture`, which was locked in already, as are PDF files in Preview and what the search reads |
| Any app of the user could look into the memory of the lock screen | It could read the password while it is typed | The program can't be looked into any more, and in the system an app sees only into those that it started (`ptrace_scope`). Checked in `tests/lock_test.py` |
| Apps in containers could change the settings of the displays | A container is there to keep an app from that | They don't see that part of the window server any more (`tests/container_test.py`) |
| An app in a container could give itself the name of another app | It could ask for something as "Settings" | It always has the name that its container says |
| The search used three libraries with known faults (SQLite, quick-xml, zip) | It opens every document by itself. Those parts were locked in, so the harm was small | Newer versions without known faults |
| "Allow" was the button that Return presses in questions about camera and microphone | Such a question may come up while somebody types | No key says yes; the question has to be answered on purpose |
| Remote login (`sshd`), once turned on, would have taken passwords | With a security chip a password may have six characters, as the chip counts the guesses. The network has no such limit | It takes keys only, and never the administrator |
| The kernel showed its addresses and messages to everybody, and followed hints from the network to send elsewhere | Help for other attacks | `sysctl.d/60-larkspur.conf` |
| Six programs of Debian had an administrator's rights without need (`ntfs-3g`, `chage`, `gpasswd`, `ssh-keysign` and others) | A fault in one of them would have made anybody the administrator | Taken from them. Building the image stops if any program outside of a fixed list has such rights |
| The services that find printers and other computers, join Wi-Fi and print were hardly confined | They read what comes from the network | Confined by systemd: none reaches home folders or the settings of the kernel. The first two can also change nothing of the system and use few system calls; for printing, whose drivers need more, that is left open. Joining WPA2 and WPA3 networks, finding services and printing were tried under it |
| Services for containers (podman, `systemd-nsresourced`, `systemd-mountfsd`) started by themselves | Nobody asked for them | Off |
| Files and pipes of others in shared folders could be opened by an administrator's program by mistake | Help for other attacks | `fs.protected_fifos`, `fs.protected_regular` |

## Security: looked at and found right

- **The window server.** What can see the screen, type, lock or place windows above others is open only to the programs that the server started itself, not to those that claim a name. The way in for tests exists only with `LARKSPUR_DEBUG`.
- **Administrator's rights.** Seven small programs run with them, each with a rule of its own. What changes something for everybody asks for an administrator. Requests are checked again on that side: names against fixed forms, files against links put in their place, passwords against line breaks that would have named a second user.
- **From the network** nothing gets in: `sshd` is off until somebody turns it on in the Terminal. The remote desktop listens on this computer alone.
- **Updates** need a signature, can't be older than the system, and only an administrator can say where they come from.
- **Mail and accounts.** The password goes only over a protected connection whose certificate is right, unless somebody chooses "Not Protected" by hand. Pictures from outside are not fetched before the user allows it. Pages have no scripts.
- **Software.** Only whole names of apps, only from the store whose key came with the system.
- **No keys, passwords or personal details** are in the source.
- **Rust libraries** were compared with the public list of faults (`cargo audit`, 2026-12-14). What remains is a note that `zbus_names`, `zvariant` and `cgmath` are no longer maintained under these names. None has a known fault that we use.

## The browser: found and fixed

Looked at on 2026-12-14, with the attacks played in `tests/web_browser_test.py`. How it is protected is described in [browser.md](browser.md).

| Found | Why it matters | Now |
|---|---|---|
| While a typed address loads, the old page still shows, but WebKit already gives the new address | The old page could have been offered the passwords of the next site | Passwords and questions go by the page that shows |
| A closed tab lived on: one reference too many kept every page, and the View menu kept the last one until the next key | Films went on to sound without a window, and each closed tab kept 300 to 500 MB | Pages end with their tab or window. The test listens whether closed pages still do anything |
| After "Visit Anyway" the browser used a certificate that was no longer there | It crashed, or worse | It is kept |
| Saved passwords were offered to a site that could not prove who it is | Exactly then somebody may be pretending | They are not |
| Data of a picture was released twice on each page | Crashes by chance | Once |
| A page could open the menu with names by itself | Confusing, and near to a wrong press | Only after the user did something |
| Names with line breaks could have looked like other entries of the keyring | A site could hide or fake lines in the list of passwords | Such are not kept |
| A window closed while its address was edited ended the browser | All tabs gone | Fixed |
| "Go Back" from a page that did not come went one page too far | | It shows the page from before |
| Windows that a page fills itself showed the start page | | They show what the page wrote |
| The proposals below the address field were invisible to screen readers | | They are read |

## System and interface: found and fixed

| Found | Now |
|---|---|
| A computer left alone never went to sleep, so a laptop ran until it was empty | It sleeps after 15 minutes on battery, and on mains if one wants. Not while something plays, records or works, or the screen is shared |
| Nothing could be opened at login | Settings › Login Items, and *Options › Open at Login* in the Dock |
| Opening an app from the store asked whether to trust it, though its signature had been checked | It no longer asks for those |
| An hourly backup or an update could be cut off by sleep | They keep the computer awake, but not against the user's own "Sleep" |
| The login screen no longer compiled after a change in the kit | Renamed; all packages are now compiled together before each milestone |
| Two closures in one declaration of stored properties got mixed up by the Swift compiler (6.4.3) | Declared apart everywhere |
| The image lacked `sfdisk` and `bootctl`: no update could have been installed, and recovery could not have started an older version. It also lacked the tools for ext4 disks | Added. `image/os/tools.sh` lists every program of others that ours start, and the test of the image looks for each |
| The kernel from backports could not be installed beside Debian's `linux-base` | That comes from backports, too |
| After displays went dark other than by the usual timer, the password was asked up to 15 seconds late | Asked on time |
| British and American spelling side by side ("Favourites" in Mail, "Favorites" in Files) | American everywhere |
| Two keyboard layouts given by the surroundings were ignored | They count before those of the computer |
| A title of a window, a grid and some deep layouts could crash or hang an app | Fixed, with unit tests |

| **A system started from a stick locked itself after ten minutes, and there is no password that opens it.** It could have happened in the middle of installing | A system to try cannot be locked, and "Lock Screen" is not offered there |
| Films were copied from the graphics chip into memory and back for each picture | The picture is drawn from where it is. On the mini PC a 4K film with 60 pictures a second needs 16 % of one core instead of 111 %, one with 10 bits 7 % instead of 112 %. Where a driver cannot do this, the old way remains |
| The view of a film was woken by the decoder only, and could stand still if that was fast. While the controls were hidden it drew 100 times a second for 24 pictures | It wakes up when the next picture is due, and draws only then |
| System Information showed one processor core, as a file of the kernel was read only in part | Read to its end, there and in two more places |
| Files showed the partitions that only the system needs as disks | Left out |
| A new user had no Desktop, Documents, Downloads and so on | Made at the first login |
| Two devices for sound had the same name | Named by their socket, displays by their own name |
| An app left a crash report when the session ended before it could connect | It ends with a message |
| The computer did not know its own name in the network | `libnss-myhostname` |
| Once the sound server had been gone, apps stayed silent until they were started again. The shell tried to reach it twice as often each time | They begin anew, and there is one try at a time |
| Terminal asked whether to close a window whose shell was just starting | It asks only if something was typed |
| The keyring asked for its password in a window of GTK, after an automatic login or a changed password | The question is ours now, and what is typed goes to the keyring encrypted |
| Asking Settings for a page that does not exist opened a second window | The one that is open comes forward |
| Each user's session tried to start a service for containers, which failed | It is off for users too, like it was for the system |
| A small PC was shown as a notebook, since its maker says so | Without a battery and a lid it is a desktop |
| Installed next to another system, Larkspur did not start on an emulated ARM PC: its firmware stopped at the start menu's setting for encrypted Windows | The setting is only written where Windows is |
| Without a lock screen, a dark screen made the window server try to lock each second | It tries only when there is a lock screen |
| With a stick and an installed Larkspur of the same version, the start system could take the system files of the other one. From the stick, Larkspur could then not be installed again; an installed one would lose them when the stick was pulled | Each uses only those on the disk it was started from (`larkspur-elsewhere`). Their content was always checked, so nothing foreign could get in |
| A site did not learn that its notification was pressed, so a chat could not open what it was about. It could not take one back either | Both work, and titles are shown as they are |

## On the mini PC

Looked at on 2026-12-14 on a mini PC (Ryzen 5 3500U, 3440x1440 at 100 Hz), first with the new programs on the stick, then with the whole new image in its memory (`image/usb/memory.sh`, see [usb.md](usb.md)). The PC's own drive was not touched.

- All 25 apps open; a picture of each was looked at.
- Windows, scrolling, blur, controls and text: the automatic tests pass. The overview, the search, menus, the app switcher and the Dock's zoom run at 100 pictures a second; drawing one took 5.5 ms at most, usually 0.5 to 2.
- At rest the processor is idle 99.9 % of the time; about 1.2 GB of memory are in use.
- Network cable, finding Wi-Fi networks, sound devices and Bluetooth work. Our browser plays films with sound, and links from other apps open in it. Joining Wi-Fi was tried with pretended radios in the same PC.
- No service has failed. No account without a password; remote login takes keys only.
- The final image (0.1.202612142139, and on 2026-12-15 0.1.202612150332) was looked at again: nothing failed or crashed, only remote login and the search for printers are open to the network, the system files are read-only, and the browser runs each page in a sandbox.
- Sleep (S3) and waking by the clock work. The lock screen is there, and picture, sound and network go on. The messages about ACPI come from the maker's firmware.

## Interface: how it was looked at

Every app and every page of Settings was looked at in pictures, light and dark, at 1x and at 4K with 2x, side by side: sidebars, toolbars, dialogs, empty states, wording. The automatic tests use each window with the mouse, with the keyboard alone, and through the accessibility tree that a screen reader uses. The complete run (about 100 tests in their different configurations) was done on 2026-12-14. 15 of its runs failed at first:

- 3 showed two faults of the system: the late password and the keyboard layouts (above).
- 7 had not followed changes of the interface, or lacked something in the test computer (a folder for its file server).
- 5 (scrolling, Preview, two of screenshots, sharing the screen) passed when they ran again without a change that explains it. They are sensitive to time, and a fault that shows only now and then can't be ruled out.

All pass now, each after its correction; the complete run was not repeated as a whole.

## Open

- **Apps outside of containers can do all the user can.** They reach files, camera and microphone without being asked, and the settings of the displays. This is so on every Linux desktop. Apps from Flathub are contained.
- **Security updates of WebKit** have to be built by us, for as long as there is this browser.
- **Films and music are decoded inside Player, Music and Photos**, not apart. Only what the user opens gets there.
- **The firewall is off at first.** Nothing listens except for finding printers and other computers, and remote login when someone turns it on. Settings › Network turns it on, with Block All and Stealth mode.
- **Whoever can open the computer's case** is kept out only by encrypting the disk, which is a choice.
- **Signatures of apps:** apps from elsewhere than Flathub may be signed by their developer, whom Larkspur vouches for ([signing](../image/signing/larkspur-sign)). One that was changed afterwards does not open. Unsigned apps still open after a warning. The keys that vouch for developers and sign updates are for tests; there is no server for updates yet.
- **Not tried on real hardware:** several screens at once, installing on a real drive (only on virtual ones), joining a real Wi-Fi network, laptops with battery and trackpad, NVIDIA and Intel graphics.
- **Not there yet:** accounts of Google and Microsoft (they need IDs that only the publisher of Larkspur can register).
- **Languages:** English, German, French and Spanish since 2026-12-15 ([languages.md](languages.md)). The translations have not been read by native speakers yet.
- **Built on 2026-12-15, tried in the VM only:** desktop stacks, Wi-Fi of companies (802.1X), addresses set by hand, turning and mirroring displays, night light (virtual displays can't change their colours, so it was tried in its schedule and its curves, not on a screen), archives with passwords, graphics load, alarms that wake a sleeping computer (the timer was checked in the kernel; the computer was not put to sleep), HDR films, the firewall, signed apps. All need a look on the mini PC.
- **The browser:** extensions (Manifest V3, what most use; not those of Chrome's Web Store with native parts) and printing of pages are there since 2026-12-15; films with copy protection are not ([browser.md](browser.md#ways-to-protected-films)). Such a film was not tried in Chrome or Firefox on Larkspur either, since that needs an account.
- **Weather** comes from a service that is free only for private use.
- **Outside review** of security, accessibility and the law.
