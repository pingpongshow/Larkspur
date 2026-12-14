# Phase 3 status

*Last updated 2026-12-13. See [PLAN.md](../PLAN.md) section 9 for the steps.*

| Step | Status |
|---|---|
| 1. Files | **Built**, see below |
| 2. Search | **Built**, see below |
| 3. Mission Control and Spaces | **Built**, see below |
| 4. Notifications, Control Center, menu bar extras | **Built**, see below |
| 5. Settings | **Built**, see below |
| 6. Login and lock screen | **Built**, see below |
| 7. Terminal, text editor, Preview, Screenshot, Activity Monitor | **Built**, see below |
| 8. App bundles and launch service, the folders Applications and Utilities | **Built**, see below |
| 9. Installer | |

## Files

![Files with a folder of documents](phase3-files.png)

It is our first real app, `apps/Files`. It runs from the start of the session, so a window opens at
once, and everything that shows a folder leads to it: the Dock, the trash, other apps'
"show in folder", and `xdg-open`.

- **Views:** icons with a size slider, a list with columns to choose, resize and sort by and folders
  that unfold, and columns with a preview at the end. Names sort as people count.
- **Beside the files:** favorites (drag folders in, out and around), disks, servers, the trash, tags.
- **Selecting** with the mouse, a frame, Shift, Command, the arrows, or by typing a name.
- **Copying and moving** by dragging, with the keyboard, or with the menus. Within a disk dragging
  moves, to another disk it copies; Option and Command choose, as on a Mac. If a name is taken it
  asks: replace, keep both, merge folders, or stop. What is replaced goes to the trash.
- **Nothing is lost half way:** a copy gets its name only once it is complete, and after a move to
  another disk the original goes only once the copy is safely on the disk.
- **Undo and redo** for moving, renaming, new folders, tags and the trash, 50 steps back.
- **Spring-loaded folders:** hold files over a folder and it opens, and the next one in it. The window goes
  back afterwards. Escape calls any drag off, in all apps.
- **Quick Look** with the space bar: pictures, PDF pages, videos as a still, text, folders. It follows the selection.
- **Get Info:** size, dates, name, tags, the app that opens it, permissions.
- **Tags** are kept with the file (`user.xdg.tags`), where KDE's apps find them too.
- **Disks** appear as they are plugged in and can be ejected (UDisks).
- **Go to Folder** (⇧⌘G) finds folders and files while you type a path. Tab completes it, and the last ones visited are listed. It also works in the Open and Save dialogs.
- **Connect to Server** (⌘K) keeps favorites and recent servers, and looks for servers on the network. It speaks SMB, SFTP, WebDAV and FTP
  through GNOME's `gvfs`. A server without a folder in its address shows what it shares. Passwords are not kept yet.
- **Previews** are made by a process of its own, which may use little memory and time, so a damaged picture
  cannot take Files down. They are kept where all Linux desktops keep them (`~/.cache/thumbnails`).
- Screen readers read all of it.

- **Archives:** Compress makes a ZIP file, and a double click unpacks ZIP, TAR and many others beside the archive. One that wants to write outside
  its folder is refused. Those with a password are not handled yet.
- **Recents** in the sidebar, and recent folders in the Go menu.

### On the desktop

![Files on the desktop](phase3-desktop.png)

Files also shows the folder Desktop right on the wallpaper, with the disks and servers that are connected.

- Icons lie where you put them, on every screen, also after a restart. They line up unless you choose otherwise, or sort themselves by name, kind, date, size or tags.
- All that works in a window works there: dragging, renaming, Quick Look, tags, undo, the menus. A new folder appears where you clicked.
- A click on the desktop turns to Files, as on a Mac. **View Options** (⌘J) sets the size and what is shown.
- If Files ever falls over, it comes back by itself with everything in place.

Not done: stacks, which gather files of one kind.

### Not done

- Several folders as tabs in one window.
- Windows PCs that announce themselves only by WS-Discovery are not listed when browsing the network; Debian 13 has no package for it. Their address works.
- Burning discs, sharing from the menu, and comments in Get Info.
- A video only shows a still picture in Quick Look, until there is a player.

## Search

![The search panel after two letters](phase3-search.png)

Command-Space opens a panel over whatever is there. It finds apps, files and folders by name and by the words
in them, what the system can do (sleep, wallpaper, keyboard settings), and answers sums and
conversions (`12*3`, `10 km in miles`). Return opens, Command-Return shows a file in Files, Tab
completes. What was chosen for some letters comes first the next time.

- **In Files,** the field in the toolbar (Command-F) searches the home folder or only the folder that shows,
  and by kind. Disks and servers outside the home folder are looked through by name.
- **The service** (`services/search`, in Rust) is the only part that knows the files. It keeps names and words
  in one database that only the user can read, follows changes as they happen, and reads text,
  PDF, web and office documents in a process of its own that can write no file and make no TCP connection.
- **The battery:** names are gathered at once, as that takes a second or two. Documents are
  read one at a time with the lowest priority. On battery that rests twenty times as long as it works, and below 30% it stops.
- **Measured** in the development VM with 200,000 files: 1.3 s for the first look, 0.7 s for a later
  start, at most 26 ms for an answer, 37 MB of memory, 80 MB on disk, and no processor time at rest.

Not done: searching mail, contacts and calendars (there are no such apps yet), and choosing folders to leave out,
which comes with Settings (the service already obeys `~/.config/larkspur/search.json`).

## Mission Control and Spaces

![All windows side by side, with three desktops above them](phase3-mission-control.png)

| | Keys | Trackpad |
|---|---|---|
| Mission Control: all windows side by side | Control-Up, or the key with three windows on it | three or four fingers up |
| The windows of the app in use, from all desktops | Control-Down | three or four fingers down |
| The desktop without windows | F11 | spread four fingers |
| The desktop to the left or right | Control-Left, Control-Right | three or four fingers sideways |
| Desktop 1 to 9 | none until you choose some | |

All of these can be changed in the keyboard settings, on the page "Desktops".

- **What you see is live.** Windows and the pictures of desktops go on showing what happens in them. Everything follows the
  fingers, and goes on at their speed when they let go.
- **The row at the top** opens as the mouse gets there or a window is dragged up. Drag windows onto a desktop or
  onto the plus, drag desktops into another order, close them with the cross. There can be 16 on a screen.
- **Full screen** is a place of its own in the row, beside the desktop the window came from, and it returns there.
- **Each screen has its own row.** When one is unplugged its desktops join those of the first screen,
  and they go back when it returns. How many there are is remembered.
- **A window held at the edge** of the screen while it is dragged goes along to the next desktop.
- **Command-Tab, the Dock and a click on a window** go to wherever the window is.
- **Keyboard and screen reader:** Tab and the arrows choose windows and desktops, Return goes there, Delete closes a desktop.
  The name of the desktop is spoken. With reduced motion, things fade instead of sliding.
- **Measured** at 1280 x 800 in the development VM: 8.6 ms from frame to frame at 120 Hz (95% below 10 ms).
  At 4K it keeps up with that screen's 60 Hz.

Not done: giving an app a fixed desktop or all of them (the window server can, the Dock's menu does not offer it yet), a wallpaper
for each desktop, hot corners, and two windows side by side in full screen. The gestures have only been
tried with a pretend trackpad; how they feel can only be judged on a laptop.

## Notifications, Control Center and the menu bar's far end

![Control Center, open below its icon in the menu bar](phase3-control-center.png)

- **Notifications** of all Linux apps come in as banners at the top corner and go again after five seconds, unless the mouse is at
  them or they are urgent. Buttons, answers typed right in the banner, progress and pictures work. Throw one out at the
  side to be rid of it. Only the app that sent a notification can change it or take it back.
- **The clock** opens the list of all of them, by app, below a calendar. They outlive a crash of the shell, but not the session.
- **A right click** on one chooses banners, quiet delivery or nothing for its app.
- **Do Not Disturb** is on until you turn it off, or for an hour, until the evening or the next morning. Urgent ones still come through.
- **Control Center** is made of loose tiles of clear glass, as in macOS 26. Edit Controls lets you drag them around, add and remove them. It has Wi-Fi, Bluetooth, Do Not Disturb, battery, light, sound and what plays now, with a page for each that needs more:
  join networks, connect devices, choose speakers and microphone, and choose how much energy to use. A wrong password is told, and not kept.
- **Battery** in the menu bar shows the charge, where the power comes from and which apps use much of it.
- **Weather** in the menu bar shows now, the next hours and the week, for places you choose. Nothing is sent before you choose one; then the place
  goes to Open-Meteo.com. That service is free **for non-commercial use only**: a paid plan or another source is needed if Larkspur is ever sold.
- **An orange dot** beside its icon shows that an app uses the microphone.
- **Icons of apps** that Linux apps put beside the clock appear there too, with their menus.
- **The keys** for sound, light, microphone and music work everywhere, in sixteen steps, or quarters of them with Shift and Option.
- **Menus** are tinted glass with a small picture beside the usual commands, also those of other apps.
- **The mouse** moves from one open panel to the next, as with menus; Control-F8 and the arrows do it with the keyboard. A right click
  chooses what the bar shows.

Not done: networks that need a name and a certificate, and showing a lasting indicator for the camera or a shared screen. Wi-Fi, Bluetooth, battery and
screen light have only been tried with a pretended computer; real devices wait for the laptop.

## Wallpapers that move

Three come with the system: **Meadow, Flow and Drift**, each in a light and a dark version. Any film or moving GIF of your own works too (Settings, Wallpaper).

- They play 30 pictures a second, and stand still while a window covers the screen, while it is locked or off, with reduced motion, and on battery if you like.
- A process that can do nothing but read that one file decodes the film, so a damaged one cannot harm the desktop.

## Settings

![Settings, with the page for dates and times](phase3-settings.png)

One app with a page for each part of the system, found in the flower menu, with Command-Space, or from the panel or menu a
setting belongs to. Its search knows other words for things too ("ethernet" finds Network). What is chosen takes effect at once.

- **Wi-Fi, Bluetooth, Network:** join, forget and hidden networks; find and pair devices, comparing the code that both show;
  addresses; VPNs from a WireGuard or OpenVPN file.
- **Appearance:** light, dark or with the sun, nine colours, less motion. Open windows change with it, Linux apps included.
- **Displays:** resolution, refresh rate, size of everything, where they stand, which is the main one. A change goes back
  by itself after 15 seconds unless it is kept, so a picture that cannot be seen is no trap.
- **Keyboard:** repeat, up to four layouts with a sign in the menu bar (Control-Space changes them), shortcuts, modifier keys, Linux apps.
- **Mouse and Trackpad**, apart from each other. **Wallpaper, Desktop & Dock, Menu Bar, Notifications, Sound, Battery, About.**

- **Date & Time, Language & Region:** time zone, the clock in the menu bar, 24-hour time, formats of 240 countries, first day of the
  week. Our apps follow at once. Linux apps get the language after a restart.
- **Users:** add and delete people, passwords, pictures, who is an administrator. Deleting somebody can keep their files.
- **Printers:** those in the network are found by themselves and need no driver; others by address. Waiting pages, test page,
  and what is wrong, in plain words. Tried with the real CUPS and its pretended printer.
- **Search:** folders it must not look into, and whether it reads documents. **Accessibility:** a screen reader (Orca) that can be
  switched on there and comes back if it fails.

Whatever concerns the whole computer asks for a password, in a dialog of our own that polkit uses for every app. The password goes
only to the system's own checker.

Each setting is a small file in `~/.config/larkspur`. The window server, the shell and the app all watch those files, so none of them
has to be running for another to work.

Not done: turning or mirroring displays, night light, addresses set by hand, networks that need a name and a certificate,
time zone by place, double-click speed, high contrast and zoom.
Mouse and trackpad, Wi-Fi, Bluetooth and VPN have only been tried with pretend devices and a pretended computer.

## Login and lock screen

![The lock screen](phase3-lock.png)

Both are one small program, `apps/Login`. What matters is who decides: the **window server** does, and that program only asks for the password.

- **While it is locked, the window server draws the wallpaper and that program's surfaces, and nothing else.** No key, click or shortcut
  reaches the desktop. If the program crashes or hangs, the screen stays locked and the server starts it again.
  Other programs cannot see the interface that unlocks, and a request to unlock over D-Bus is ignored.
- **If the window server itself fails,** the session ends and the login screen comes. The desktop is never shown without a password.
- It locks with **Control-Command-Q**, from the system menu or search, when displays have been off for a while, and before the computer
  sleeps: sleep waits until the desktop is gone from the screen, so that it cannot flash up afterwards.
- **Displays turn off** after some minutes without input. Films, remote viewers and programs that ask for it keep them on.
  The first key or click only turns them on again. Settings has a page for all of it.
- **The password** goes to PAM, Debian's own checker, with rules in `/etc/pam.d/larkspur-lock`.
- **Login:** everybody with an account, the last one first, "Other…" for a name, and Sleep, Restart, Shut Down. It runs as a user of its own
  with no rights, under `greetd`, a small Debian service that checks the password and starts the session.
- **Log Out** (Shift-Command-Q) asks apps to quit first, like Restart. Automatic login can be switched on in Settings, Users.
- The clock is on every screen; it warns about Caps Lock and shows the keyboard layout if there are several.

Not done: two people logged in at the same time, notifications on the lock screen, fingerprint readers, and the user's own wallpaper on the login screen.

## Terminal

![Terminal](phase3-terminal.png)

`apps/Terminal` draws and handles everything itself; what a program's output means is worked out by `terminal/`, a small library
around `alacritty_terminal`, the engine of a well-known terminal.

- **Keys as on the Mac:** Command is for the app, Control is for the shell. Option and Command with the arrows move by words and to the
  ends of the line, and delete likewise.
- **Tabs and windows.** New ones start in the same folder. Titles say the folder, what runs and the size. Closing something that still
  runs asks first, and says what would end. Without windows it stays open, as on the Mac.
- **Command-W closes a tab.** The window server closes windows by itself, so that it also works if an app hangs. Windows now tell it when they have tabs.
- Find, history of 10,000 lines or more, links with Command, context menu, dragging files in, seven colour themes, any fixed-width font.
- Box drawing and blocks are drawn as shapes, so lines meet at every size. Programs with 24-bit colour, mouse and full screen work.
- **Fast:** 66 MB of text take 1.2 seconds in the test VM, and Control-C works at once meanwhile.
- **Elsewhere:** "New Terminal at Folder" in Files; apps that need a terminal get this one; other programs find it as `x-terminal-emulator`.
- Assistive software gets the lines, the place of every character and the caret. It has not been tried with Orca yet.

Not done: emoji with a skin colour take the place of two, and pictures in the terminal (Sixel) are not shown.

## Opening and saving

![Saving a file](phase3-dialog.png)

There is one dialog for opening and saving, and it is Files itself: the same places, views, search and tags. Every app gets it, as it is
offered the way Linux desktops do (`xdg-desktop-portal`). GTK 3, GTK 4 and Qt 6 apps are tested; Firefox is set to use it but not tried yet.

- It belongs to the window that asked: it opens in the middle of it, must be answered first, goes when the app goes, and the menu bar stays that of the app.
- Files that do not fit are dimmed. When saving, a click on a file lends its name, only the part before the ending is selected, and replacing asks first.
- New Folder, kinds of files, more choices of the app, opening several files or a folder.

Not done: the Edit menu in the menu bar does not reach the name field if another app asked; the keys do.

## Text Editor

![Text Editor](phase3-text-editor.png)

`apps/TextEditor` is for plain text.

- **Files stay as they are:** it finds out the encoding and the line endings and keeps them, along with the rights and links of the file. Saving replaces
  a file in one step, so a full disk cannot leave half of it. If letters do not fit the encoding, it says so before anything is written.
- **Nothing gets lost:** what is not saved is kept beside within two seconds, and comes back after a crash or a power cut.
- **Other apps:** if one changes the file, it shows at once. If one has changes of one's own, saving asks first.
- Find and replace with whole words, case and expressions; all places are marked. Replacing everywhere is one step to undo.
- Tabs, line numbers, lines that wrap or not, going to a line, moving lines to the side. Indentation follows the file.
- **Quick with long files:** 10 MB with 160,000 lines open in 0.4 seconds in the test VM, and typing in them stays quick.

Not done: formatted text (RTF), checking the spelling, printing, versions of a document.

## Preview

![A document](phase3-preview.png)
![A picture](phase3-preview-picture.png)

`apps/Preview` shows pictures and PDF documents, and opens them by default.

- **Documents:** scrolling, one page or two, small pages and the table of contents at the side, links, going to a page. It opens where one stopped reading.
  Searching shows every place in a list and marks it on the page; case, accents and divided words do not matter.
- **Marking text:** highlight in five colours, underline, strike through. Marks are real PDF annotations that other programs show too.
- **Pages** can be turned, deleted and put in another order by dragging. Passwords stay.
- **Pictures:** several in one window. Crop, adjust the size, turn, flip; draw lines, arrows, boxes, ovals, by hand, and write. What was drawn can be moved until it is saved.
  A photo that was only turned is saved without changing a single pixel, and keeps what the camera wrote about it.
- **Formats:** PNG, JPEG, WebP, SVG, GIF (moving), TIFF, BMP, icons, HEIC, AVIF, JPEG XL. Export to PNG, JPEG and WebP; a page of a document as a picture.
- **Printing** with copies, a choice of pages and both sides, through a dialog that every app of ours can use.
- **Quick:** only what is in view is drawn, in just the scale it is seen in. A picture with 54 megapixels turns in 0.2 seconds in the test VM.
- **Safe:** documents and pictures from anywhere can be made to attack the program that reads them. Ours are read by two small helpers
  (`services/pages`) that can open no file but that one, reach no network and start nothing. If one falls over, the app goes on.

Not done: filling in forms, notes and signatures in PDF documents, joining documents, scanning, colour profiles.

## Screenshot

![Choosing a part of the screen](phase3-screenshot.png)

| Keys | |
|---|---|
| ⇧⌘3 | a picture of every screen |
| ⇧⌘4 | draw an area; Space picks a window instead, with its shadow (Option: without) |
| ⇧⌘5, or Print | the panel: screens, windows, areas and films, a timer, where to save |
| ⌃ added | to the clipboard, not into a file |
| ⌃⌘Esc, or the red dot in the menu bar | ends a film |

- **The moment counts:** for ⇧⌘4 the picture is taken when the keys are pressed, so open menus stay in it.
  While drawing, Shift makes a square, Option draws from the middle, and Space moves the area.
- **The thumbnail** in the corner stays for five seconds. A click opens it in Preview with the drawing tools; it can be dragged into an app or the Trash.
- **Files** know how sharp the screen was, so a picture from a 2x screen is not shown twice as large.
- **Films** are H.264 in MP4, up to 60 pictures a second, with the microphone if wanted. A screen that stands still costs almost nothing.
- **Private:** no app can see the screen. Only the window server starts `apps/Screenshot`, through a connection that nothing else can get. It ends by itself
  20 seconds after the last picture. While a film is made, the menu bar always shows it.
- The keys can be changed in Settings, Keyboard.

In the test VM a picture is saved 0.4 seconds after the keys at normal size, and after 1 second at 4K. That includes starting the program.

Not done: films encoded by the graphics chip, the sound of apps in films, cutting a film, and apps that want to share the screen (phase 4).
The microphone has not been tried, as the test VM has none.

## Activity Monitor

![Activity Monitor](phase3-activity-monitor.png)

`apps/ActivityMonitor` shows what runs and what it uses: processor, memory, energy, disk and network.

- **Sort, search and choose columns.** The View menu shows all processes, your own, the apps, or all as a tree of who started what.
- **Below the list** are the sums and a graph for the page you are on.
- **Quit or Force Quit** any process. Those of other users need an administrator's password.
- **Info** (⌘I) shows a process' numbers, its program and what it has open.
- **CPU Usage and CPU History** are small windows that stay in front.
- It uses about 1 % of one processor itself in the test VM.

Not done: graphics chips and graphs in the Dock icon. Network numbers count TCP only.

## Calculator

![Calculator](phase3-calculator.png)

`apps/Calculator` has four modes (⌘1 to ⌘4), and the window takes the size of each.

- **Basic and Scientific** show the whole sum while it is typed, and follow the order of operations. A function takes the number before it, or the one that follows.
- It counts with 38 decimal digits, so 0.1 + 0.2 is 0.3 and √2 × √2 − 2 is 0. The sine of 180° is 0, too.
- **Programmer** works with 8 to 64 bits, signed or not, in four bases. A click turns a single bit over.
- **Convert** knows 14 kinds of units, and 30 or so currencies. The search uses the same table of units. Rates come from the European Central Bank once a day,
  asked for only while currencies are on the screen, and the bank is not told what is converted.
- **History** (⌘Y) keeps the last 200 results, and one click brings one back.
- = again repeats the last step, Delete after a result brings the sum back, and ⌘Z undoes every key.

Not done: graphs and sums with letters in them.

## Clock

![Clock](phase3-clock.png)

`apps/Clock` has a world clock, alarms, a stopwatch and timers (⌘1 to ⌘4).

- **World Clock** knows some 500 cities by name and country. Each clock is light by day and dark by night.
- **Alarms** ring once or on chosen days, with a label and a sound. Snooze is nine minutes. An alarm rings in Focus too.
- **Stopwatch** marks the fastest and the slowest lap, and goes on when the window is closed.
- **Timers** run next to each other. Lengths that were used before start with one click.
- Alarms and timers ring **without a window**. A small service waits for them, also after logging in again, and ends when there is nothing to wait for.
- It waits for a time of day, so it is right after sleep, a new time zone or a clock that was set. What was missed is told, without ringing.

Not done: an alarm does not wake a sleeping computer, and on the lock screen it can be heard but not stopped. There is no map of the world.

## Calendar

![Calendar](phase3-calendar.png)

`apps/Calendar` shows events by day, week, month and year (⌘1 to ⌘4).

- **Events** are drawn with the mouse, dragged to another time or day, and made longer at their edge. They repeat, invite, remind, and have a place and notes.
- **Changing one that repeats** asks whether only this one is meant, the ones after it too, or all.
- **Time zones** stay with each event, so a meeting keeps its time when the computer travels.
- **Calendars** are here or on a server. Birthdays come from Contacts, and others can be subscribed to by address (`webcal:`).
- **Files:** `.ics` files are read and written.

Not done: answering invitations, printing, and showing reminders among the events.

## Reminders

![Reminders](phase3-reminders.png)

`apps/Reminders` has lists, and collects from all of them what is due today, scheduled, flagged or completed.

- **Writing** goes on line by line, and a reminder can have others below it. Dragging puts them in order.
- **Details:** a day, a time, repeating, how important it is, a flag and notes.

Not done: tags, sharing lists, and reminding at a place.

## Contacts

![Contacts](phase3-contacts.png)

`apps/Contacts` keeps people and companies in address books and groups. Cards are read and written as `.vcf`.

Not done: joining cards that are there twice, a card for oneself, dragging into groups, and printing.

## Internet accounts and alerts

![Internet accounts](phase3-accounts.png)

- **Settings ▸ Internet Accounts** adds a server with CalDAV or CardDAV, such as Nextcloud, Fastmail or iCloud. It finds the calendars and address books by itself.
- The **password** is kept in the keyring, never in a file. Without encryption a server is refused, unless it is this computer.
- **One service** in the background, `larkspur-books`, syncs and reminds, also when no window is open. An event's notice can be put off, a reminder's can be ticked.
- **Nothing is lost** without a network: changes wait. If the same entry was changed in both places, the server's version counts and ours is kept beside it.
- Everything is in files of the usual formats, in `~/.local/share/larkspur`. Other programs are told when they change.

Not done: Google's calendars and contacts, which need an agreement with Google.

## Player

![Player](phase3-player.png)

`apps/Player` plays films and music in nearly every format, with FFmpeg and, where there is one, the graphics chip. The window is the film; its controls fade away.

- **Going through a film:** pointing at the line of time shows the picture there. Picture by picture with the arrows, ten seconds with ⌥⌘, chapters in the menu.
- **Subtitles** are in the film or in files beside it, and have the name of their language. Languages are remembered for the next film.
- **Speed** from half to double, without changing the pitch. A long film goes on where it was left.
- **Trim** (⌘T) saves a part without changing its quality. **Export As** writes it smaller, or only the sound.
- The keys of the keyboard, Control Center and other programs can control it (MPRIS).

`media/` is the package behind it, which Music uses too: opening files, sound and pictures at the same time, songs without a gap.

Not done: surround sound, subtitles that are pictures (Blu-ray, DVD), and HDR films in their full range.

## Music

![Music](phase3-music.png)

`apps/Music` plays what is in the folder Music, and in other folders that are added in its settings.

- **The library** finds new, changed and moved files by itself. Albums, artists and songs come from what the files say, covers too.
- **Playing** goes on without a window and without a gap between songs. Shuffle and repeat, and *Playing Next*, whose order changes by dragging.
- **Playlists** are filled by dragging songs or files. They are read and written as `.m3u8`. A heart makes a favourite.
- **Edit Names** (⌘I) writes titles, artists, covers and more into the files, for one song or many. The sound stays as it is.
- **Equally loud:** songs whose file says how loud they are (ReplayGain) are evened out.
- The next day the last song waits where it was.

Not done: lyrics, an equalizer, reading CDs, radio stations and any store.

## Photos

![Photos](phase3-photos.png)

`apps/Photos` shows what is in the folder Pictures, and in other folders that are added in its settings. Files stay where they are.

- **The library** is in order of time, by years, months or days. The time comes from the camera, also in HEIC, AVIF, PNG and films, or else from the file's name.
- **One photo** fills the window. Swiping or the arrow keys lead to the next one, pinching or a double click enlarges it up to its own pixels. Films play in place.
- **Corrections:** light, contrast, highlights, shadows, colour, warmth and tint, nine filters, turning, straightening and cutting, with undo. *Improve by Itself* looks at the photo and chooses. They can be copied to other photos.
- **The original is kept**, so everything can be changed again later or taken back. Corrections always start from it, so nothing gets worse each time. A JPEG that is only turned keeps every pixel. What can't be written, such as HEIC, becomes a JPEG, and comes back with the original.
- **Albums** are filled by dragging; a heart makes a favourite. Both follow files that are moved or renamed.
- **The search** knows names, albums, cameras, days, months and years.
- **Import** from a folder or a camera leaves out what is there already. **Slideshow** (⇧⌘F) fills the screen.

Not done: faces, a map, finding doubles, changing the date, raw files, and corrections of only a part.

## Books

![Books](phase3-books.png)

`apps/Books` keeps EPUB books and PDF files. The shelf is the folder Books in Documents, with other folders if wanted; a book that is opened from elsewhere stays where it is.

- **The shelf** shows covers, with how much was read. Books that were begun or finished have their own places, and collections are filled by dragging.
- **Reading:** pages are turned with the arrow keys, by swiping or with a click at the side. Wide windows show two pages. The place is kept for each book.
- **Appearance:** white, sepia, grey or night, or as the rest of the screen; the size, the font, the space between lines. The place in the text stays when the size changes.
- **Bookmarks, marks in four colours, and notes** stand at the side, and follow a file that is moved. Notes can be exported as text.
- **The search** goes through the whole book.
- **Links** in a book lead there and back again. An address on the net is shown before it is opened. Nothing in a book can load anything from the net, and no scripts run.

Pages are laid out by our own package `pages`, which Mail uses too: HTML and the part of CSS that books and mail use, with tables, floats and pages. It is written in Swift and has no web engine in it.

Not done: books with copy protection, fonts inside books, reading by scrolling, marks in PDF files (Preview has them), and enlarging PDF pages.

## Mail

![Mail](phase3-mail.png)

`apps/Mail` is for accounts that speak IMAP and SMTP. The library `mailbox` does the work, without a picture of its own: it reads and writes messages, talks to the servers, and keeps everything in a database under `~/.local/share/larkspur/mail`.

- **Adding an account** takes an address and a password. The servers of the large providers are known; for others the domain is asked, then Thunderbird's list (which is told the domain, not the address). Where a provider wants an app password, this is said before one is tried. Passwords are kept in the keyring and only ever go over an encrypted line with a valid certificate.
- **Conversations** stand together with one's own answers. Folded parts open with a click; what was quoted is hidden until asked for.
- **Reading is private:** pictures from the net are not fetched until asked for, once or always for that sender. No scripts run. A link that says one address and leads to another is asked about first, and files that could start something are only saved.
- **Writing:** addresses are completed from Contacts and from mail one has sent. Drafts are kept on the server. A sent message waits ten seconds, in which *Take Back* returns it. One that the server refuses stays in the Outbox with the reason.
- **Without a network** everything that was fetched can be read, moved, flagged and answered; it reaches the server later, in the same order.
- **New mail comes at once** (IMAP IDLE), with a notice and a number in the Dock. Mail goes on when its window is closed.
- **Others:** filters, search in everything (also `from:`, `to:`, `subject:`), folders, junk, undo, unsubscribing, `mailto:` links and `.eml` files, several addresses for one account, a signature.

The tests run against a real server (Dovecot) in the virtual machine: `tests/apps/mail_server.py`.

Not done: writing formatted text, rules, smart folders, encrypted or signed mail, POP3, printing, and moving messages between accounts. Microsoft accounts can't be used, as Microsoft only lets in programs that are registered with it; Google and Apple need an app password. Servers with a certificate of their own making are refused.

## Weather

![Weather](phase3-weather-app.png)

`apps/Weather` shows up to 20 places, each under its own sky. The first one is the one in the menu bar; both share one list.

- **For each place:** warnings, the next 24 hours with sunrise and sunset, ten days, and cards for how it feels, UV, wind, sun, rain, humidity,
  visibility, pressure and air quality.
- **Units** follow the region: km/h, miles, hPa or inches of mercury, and the European or the US index for the air. °C and °F are in the View menu.
- **Nothing is sent before a city is typed.** Then the name, and later the position rounded to about a kilometre, go to Open-Meteo.com, without anything about the computer.
- `tests/apps/fake_weather.py` stands in for the service in the tests.

Not done: a map, and a sky that moves. Open-Meteo is free for non-commercial use only.

## Dictionary

![Dictionary](phase3-dictionary.png)

`apps/Dictionary` knows some 147,000 English words, from [WordNet](https://wordnet.princeton.edu). Nothing is sent anywhere.

- **Dictionary** has the meanings with examples. It finds the word behind a form ("geese", "stopped") and offers the likely ones after a slip.
- **Thesaurus** has words that mean the same or the opposite, and those that are broader, narrower or related.
- **Every word** in a text leads on with a click. Back and Forward, and the words that were seen, are there too.
- **Look Up "word"** is in the menu of every text in our apps, in PDFs and in the Terminal. The search (⌘Space) tells what a word means.
- Other programs can ask with `dict:word`.
- **More dictionaries:** File ▸ Add Dictionary takes those of dictd, such as the hundred and more of [FreeDict](https://freedict.org) for translating.

Not done: how words are spoken, where they come from, and dictionaries of other languages that come with the system.

## Fonts

![Fonts](phase3-fonts.png)

`apps/Fonts` shows every typeface with its own letters: all of them, those that were added, those with a fixed width, and those for a language.

- **Samples** of each style with any text in any size, **all characters** with their names in Unicode (⌘C copies one), and what the font says about its makers and its license.
- **Turning off** hides a font from all programs, through fontconfig (`~/.config/fontconfig/conf.d/60-larkspur-off.conf`). Those that Larkspur writes with stay on.
- **Adding:** with the plus, by dragging files into the window, or by opening a font file, which is shown before it is added. Damaged files and fonts that are there already are refused. Added ones lie in `~/.local/share/fonts`; removing puts them into the Trash.
- Files shows font files with two of their letters.

The fonts are drawn straight from their files (`mg_font` in the graphics library, `FontFile` in the kit), so one that is off or not installed looks right too.

Not done: choosing the axes of variable fonts freely, collections, and printing samples.

## Disk Utility

![Disk Utility](phase3-disk-utility.png)

`apps/DiskUtility` works through UDisks, which asks for an administrator where one is needed. `DiskTree` in the system library knows all disks, their parts and what is inside encrypted ones.

- **Erase** whole disks or parts as exFAT, Btrfs, Ext4, NTFS or FAT32, with a password (LUKS2) if wanted, and overwrite everything if wanted.
- **Parts:** add, delete, rename, and make them smaller or larger with all that is on them.
- **Check** and repair. A part that is in use is closed for it and opened again.
- **Images:** make new ones, open `.img` and `.iso` files like disks, copy a disk into a file, and write an image to a stick.
- **The disk that Larkspur runs from is safe.** It, everything that leads to it and the parts that start it can't be erased, deleted or written to from here. Other parts of the same disk can.

Not done: several disks as one (RAID), checking the disk that Larkspur runs from, and adding recovery keys to other disks (Settings has them for Larkspur's own).

## Print Center

![Print Center](phase3-print-center.png)

`apps/PrintCenter` shows what waits for all printers or for one, and what was printed before. Documents can be held, go first or be cancelled; printers can be paused. Printers are added in Settings.

## System Information

![System Information](phase3-system-information.png)

`apps/SystemInformation` tells what the computer is made of: processor with its known weaknesses, memory modules, graphics and displays, disks, USB, cards, sound, battery, temperatures, connections, the system, apps and drivers. File ▸ Save Report puts all of it into a text. "More Info…" in About This Computer opens it. It only reads, and needs no rights for it.

## Logs

![Logs](phase3-logs.png)

`apps/Logs` shows the journal, in which systemd keeps what the system and all apps report. New messages come by themselves; scrolling up brings older ones, back to the first.

- By source: apps, the system, the kernel, warnings and errors, crashes, and each time the computer was started.
- Searching goes through the whole journal. "Show Only" in the menu of a message leaves one program.
- Administrators see all messages (`larkspur-tmpfiles.conf`), others their own.

## Applications

![The folder Applications](phase3-applications.png)

**Applications** (⇧⌘A) shows every app, and **Utilities** (⇧⌘U) in it the tools, such as Terminal and Activity Monitor. Both are in the Go menu.

- An app can be **one folder**, `Name.app`. Drag it into Applications to install it, into the Trash to remove it. Files shows it as one thing.
- The Trash also takes apps when the system's disk and the home folder are two volumes: they are copied home first, and removed only when that is safe.
- Programs from Debian packages and Flathub are shown there too. They cannot be thrown away from here, as their packages own them.
- The **launch service** makes a new app known at once: to the Dock, the search, Open With and programs of other makers.
- Before an app runs **for the first time** that did not come with the system, Larkspur asks. The same goes for launchers that were downloaded.
- `kit/make-app.sh` makes such an app from a finished program. [app-bundles.md](app-bundles.md) tells what is in one.

Not done: signatures that tell who made an app, removing packages, and apps in the Login Items.

## The parts behind it

`system/` is a new package that the shell and our apps share: kinds of files, icons, the trash, copying,
starting apps, D-Bus, settings. The toolkit gained dragging files out of an app, tables whose header
can be used by other views, and alerts with fields.
