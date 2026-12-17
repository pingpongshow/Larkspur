# The apps

[Help](README.md) › The apps

Larkspur comes with a full set of apps, all built on its own toolkit, so they share one look,
one set of shortcuts, and the same open, save and print dialogs. They are in **Applications**
(⇧⌘A in Home); the tools for looking after the computer are in **Applications › Utilities**.

- [Browser](#browser) · [Mail](#mail) · [Calendar](#calendar) · [Reminders](#reminders) ·
  [Notes](#notes) · [Contacts](#contacts)
- [Photos](#photos) · [Music](#music) · [Player](#player) · [Books](#books) ·
  [Preview](#preview)
- [Text Editor](#text-editor) · [Calculator](#calculator) · [Clock](#clock) ·
  [Weather](#weather) · [Dictionary](#dictionary) · [Fonts](#fonts) · [Screenshot](#screenshot)
- [Software](#software) · [Snapshots](#snapshots) · [Settings](settings.md)
- Utilities: [Terminal](#terminal) · [Activity Monitor](#activity-monitor) ·
  [Disk Utility](#disk-utility) · [Print Center](#print-center) ·
  [System Information](#system-information) · [Logs](#logs)

## Browser

![Browser](../images/browser.png)

A web browser on the WebKit engine, with Larkspur's own windows, tabs and menus.

- **Tabs** (⌘T), tab groups, **Tab Overview** (⇧⌘\\), **private windows** (⇧⌘N), a sidebar with
  bookmarks (⌥⌘B), history (⌘Y) and reading list (⇧⌘D), find in page (⌘F), and downloads in the toolbar.
- Tabs are separate rounded shapes with the site's icon, and the tab bar takes on the colour a page
  gives itself. **Pin a tab** (Window › Pin Tab, or the tab's menu) to keep it small at the front; a
  link to another site from a pinned tab opens in a new tab. A speaker in a tab turns its sound off
  and on. **View › Show Tabs in Sidebar** lists the tabs down the side instead, and **History ›
  Recently Closed** brings back tabs and windows.
- The **Favorites Bar** (⇧⌘B) shows your favourites under the toolbar; folders open as menus.
- The **start page** can be changed with the button at its bottom corner: choose which sections show
  (Favorites, Often Visited, Reading List, Recently Closed, Privacy Report) and a background, such as
  the desktop picture.
- **Hide Distracting Items…** in the page menu (Aa) hides what you click on a site, and it stays
  hidden there; **Show Hidden Items** brings it all back.
- When Larkspur is dark, a moon in the address field offers to show a light site dark as well; the
  choice is kept for the site.
- **File › Add to Dock…** makes a site an app of its own: in the Dock and Applications, in a window
  without tabs, with its own cookies and history. Links to other sites open in Browser.
- Browser › Settings › Tabs chooses where tabs are shown, the colour and icons in them, and whether
  tabs nobody looked at for a day, a week or a month close by themselves. Pinned tabs stay.
- **Two fingers** sideways go back and forward; pinch to zoom. **Reader** shows an article
  without clutter.
- **Privacy:** trackers that follow you across sites are blocked, each site runs in a process of
  its own, and the camera, microphone and your location are only used after a question.
- **Passwords** are kept in the system keyring and filled in for you.
- **Pop-up windows** that a site opens by itself are blocked. A button in the address field says
  so and opens them, or always allows them on that site. The page menu (Aa) › Pop-up Windows
  chooses for each site: Block and Notify, Block Without Notice or Allow; Browser › Settings ›
  Websites chooses for all others.
- **Extensions** made for Chrome or Firefox (Manifest V3, the kind most use today) are added from
  their files (`.crx`, `.xpi` or `.zip`) or a folder in Browser › Settings › Extensions.
- **Printing** lays a page out for the paper and orientation you choose; **File › Export as
  PDF…** saves it as a PDF at once. Pages print without their dark backgrounds, as in other
  browsers.
- **Films with copy protection** (Netflix and similar services) don't play. For those, Browser
  offers to open the page in Chrome or Firefox, which can be installed from Software.

## Mail

![Mail](../images/mail.png)

Mail works with any account that speaks IMAP and SMTP.

- **Adding an account** takes your address and password. The servers of large providers are
  known; for others Mail looks them up. Where a provider needs an *app password*, Mail says so
  first.
- **Conversations** keep replies together. Quoted text stays folded until you open it.
- **Privacy:** pictures from the internet are not loaded until you ask, once or always for a
  sender. Links that lead somewhere other than they say are questioned.
- **Sending** waits ten seconds, during which **Take Back** returns the message.
- **Offline:** everything already fetched can be read, moved, flagged and answered. Changes reach
  the server later, in order.
- **Search** everything, also with `from:`, `to:` and `subject:`. Filters, junk, folders,
  signatures and several addresses per account are there too.
- **Categories:** the inbox is sorted into **Primary**, **Transactions**, **Updates** and
  **Promotions**, on your computer only. Categorize Sender moves a sender for good; View › Show
  Mail Categories turns it off.
- **Remind Me** brings a message back to the top of the inbox, unread, at the time you choose.
  **Send Later** (the arrow beside Send) sends tonight, tomorrow or at any time; such messages
  wait in Send Later. Messages you sent that got no answer in three days come back as
  **Follow Up**.
- **VIPs** have a mailbox of their own and a star. **Block Sender** sends their messages straight
  to the Trash; **Mute** silences a conversation.
- **Rules** (Settings) move, flag, archive or delete messages as they come. **Smart Mailboxes**
  keep a search for later.
- New mail arrives at once, with a notification and a count on the Dock icon.

## Calendar

![Calendar](../images/calendar.png)

Day, week, month and year (⌘1 to ⌘4).

- **Draw** an event with the mouse, drag it to another time or day, and drag its edge to make it
  longer. Events can repeat, invite people, remind you, and have a place and notes.
- Changing a repeating event asks whether you mean this one, the ones after it, or all.
- Events keep their time zone, so meetings stay right when you travel.
- Calendars live on this computer or on a CalDAV server (Settings › Internet Accounts). Birthdays
  come from Contacts; other calendars can be subscribed to by address (`webcal:`).
- `.ics` files open and save.
- **Reminders** with a day show among the events, with a circle that ticks them off. Drag one to
  another day or time, or click it to rename it, delete it or open it in Reminders. File › New
  Reminder (⌥⌘N) or a day's menu makes one. **Scheduled Reminders** at the side hides them; its
  menu shows those that are done.

## Reminders

![Reminders](../images/reminders.png)

Lists of things to do, plus **Today**, **Scheduled**, **All**, **Flagged** and **Completed**,
which gather from all lists. Write line by line; indent to make sub-tasks; drag to reorder. Each
reminder can have a day, a time, a repeat, a priority, a flag, tags and notes. Reminders sync with
CalDAV accounts and notify you even when the app is closed.

- **Today** is split into the morning, afternoon and tonight; a reminder written under one of them
  gets that time. **Scheduled** shows each of the next seven days, then the rest of the month and
  the months ahead.
- **Sections** (⌥⌘N) divide a list. View › as Columns shows each section as a column, and
  reminders can be dragged between them. View › Sort By orders a list by due date, creation date,
  priority or title.
- A **Groceries** list (File › New List…, List Type) sorts what you add into aisles such as
  Produce, Dairy or Bakery, in English, German, French and Spanish.
- **Tags**: write `#word` in a reminder to tag it. Tags gather at the side; their menu renames or
  deletes them.
- **Smart lists** (File › New Smart List…) gather by tags, date, time, flag, priority and list.
- Lists can be **pinned** beside Today, put into **groups**, given an icon, and saved as
  **templates** to start new lists from (Settings lists them).

## Notes

Notes in folders, kept on this computer or in the `Notes` folder of a mail account over IMAP, as
on other devices.

- The first line is the title. Format › Title, Heading, Subheading, Body, Monostyled, lists and
  **checklists** (⇧⌘L); tables, links and attached files and pictures.
- **Math**: end a line with `=` to see its result, such as `12 × 3 =`; names set with `x = 4` can be
  used below. Settings choose whether results are shown, suggested or off.
- **Tags**: `#word` tags a note. **Smart folders** gather by tags, dates, checklists, pictures,
  attachments and locks.
- **Pin** notes to the top; view them as a list or a **gallery**; search all notes.
- **Lock** notes with one password for all, with a hint. Locked notes stay encrypted on disk.
- Deleted notes stay in **Recently Deleted** for 30 days and can be recovered.
- File › Import to Notes reads text, Markdown and HTML; notes export as Markdown or PDF and can
  be sent by Mail.

## Contacts

![Contacts](../images/contacts.png)

People and companies in address books and groups, kept on this computer or synced over CardDAV.
Cards open and save as `.vcf`. Mail completes addresses from Contacts, and Calendar shows
birthdays.

- The list has a letter above each part of the alphabet and says below how many cards it holds.
- Below a name are buttons to write, call, send a message, show the address on a map or share
  the card, by Mail or as a `.vcf` file.
- **Add Field** in the editor adds pronouns, other names, related names (mother, partner…),
  dates such as anniversaries, social profiles and instant messaging.
- **Card › Make This My Card** marks your own card; **Go to My Card** (⇧⌘M) finds it again.
- **Card › Look for Duplicates…** finds cards of the same person by name, address or number and
  makes each one card; **Merge Selected Cards** does it for those chosen.
- **File › New Smart Group…** (⌥⌘N) gathers everybody whose card matches rules, such as all
  with a birthday this month or a company that contains some words.
- Settings choose whether the first name is shown before or after the last name, the sort
  order, and whether exported cards carry photos and notes.

## Photos

![Photos](../images/photos.png)

Photos shows what is in your Pictures folder, and any other folders you add in its settings.
Files stay where they are.

- **Library** by **Years** and **Months**, each a large picture that opens what is in it, or
  **All Photos**, with the day at the top; using the time the camera recorded, which **Image ›
  Adjust Date and Time…** can correct.
- The sidebar has **Pinned** (Favorites, Recently Saved, Map), **Albums** and smart albums,
  **Media Types** (Videos, Screenshots, Animated, RAW) and **Utilities**: Imports, Duplicates,
  Hidden and Recently Deleted.
- **Map** shows where photos with a location were taken; a click on a pile shows its photos.
- **Hidden** photos (⌘L) are seen only in the album Hidden. **Recently Deleted** shows what went
  to the Trash in the last 30 days, with the days left, to recover or delete for good.
- **Duplicates** finds the same photo more than once and merges each set, keeping the best copy
  with its albums, favourites, title and keywords. **Image › Duplicate** (⌘D) makes a copy.
- **Info** (⌘I) takes a title, a caption and keywords, which search finds, and shows the place
  on a small map.
- **Smart albums** (⌥⌘N) gather photos by rules: words, camera, keyword, album, kind,
  favourite, edited or date. **Show** in the toolbar shows only favourites, edited photos,
  photos, videos or screenshots; **View › Square Grid** shows whole photos instead.
- **One photo** fills the window; arrow keys or swiping move on, and pinching or a double click
  zooms in. Films play in place.
- **Edit:** under **Adjust**, light, contrast, highlights, shadows, colour, warmth and tint, and
  definition, sharpness, noise reduction and a vignette; the Mac's nine **Filters**; and under
  **Crop**, rotate, straighten and crop, with undo. **Improve by Itself** chooses for you. Edits can be copied to
  other photos.
- **The original is always kept**, so every edit can be changed or undone later.
- **Albums**, favourites, search by name, album, camera or date, **Import** from a folder or
  camera, and **Slideshow** (⇧⌘F).

## Music

![Music](../images/music.png)

Music plays the songs in your Music folder and other folders you add.

- The library follows new, changed and moved files by itself. Albums, artists and covers come
  from the files.
- Plays without a window and without gaps between songs. Shuffle, repeat and **Playing Next**,
  which you reorder by dragging.
- **Genres** sit beside Artists, Albums and Songs; **View › Sort Albums By** puts albums in
  order by title, artist, year or when they came.
- **Playlists** (saved as `.m3u8`) and favourites. **Smart playlists** (⌥⌘N) gather songs by
  rules (artist, genre, year, plays, when last played or added, length, favourite), all or any of
  them, perhaps only so many, and keep up by themselves.
- **Playlist folders** (File › New Playlist Folder) hold playlists and other folders. A folder
  shows and plays the songs of everything in it; its arrow in the sidebar opens and closes it, and
  **Move to Folder** in a playlist's menu puts it somewhere else. A new playlist goes into the
  folder in view.
- **Lyrics** (⌥⌘L) shows the words of what plays: from a `.lrc` file beside the song, line by
  line as it is sung, or from the file's own tags.
- **Window › Equalizer** (⌥⌘E) has ten bands, a preamp and the usual presets, from Acoustic to
  Vocal Booster. **Window › MiniPlayer** (⌥⌘M) is a small window with only what plays.
- **Edit Names** (⌘I) writes titles, artists and covers into the files.
- Songs are evened out in loudness where the files say how loud they are (ReplayGain).
- **Crossfade songs** in Music Settings lets the end of a song fade into the next, over 1 to 12
  seconds. Songs of an album that follow each other still run on without a fade.
- The music keys on the keyboard and the Now Playing tile in Control Center control it.

## Player

![Player](../images/player.png)

Player plays films and sound in nearly every format, using the graphics chip where it can.

- Point at the timeline to see that moment. Arrow keys step picture by picture; ⌥⌘ arrows jump
  ten seconds. Chapters are in the menu.
- **Subtitles** from the film or from files next to it. The chosen languages are remembered.
- **Speed** from half to double without changing the pitch. Long films continue where you left off.
- **Trim** (⌘T) saves a part without losing quality. **Export As** makes it smaller, or keeps
  only the sound.
- **Edit › Rotate Left / Right** (⇧⌘L, ⇧⌘R) and **Flip Horizontal / Vertical** turn the film
  as it is shown; **File › Save…** (⌘S) writes it so, beside the original. **Copy** (⌘C) takes
  the picture that is shown. **File › Share** sends the file by Mail.
- **HDR films** (HDR10 and HLG) are shown with correct colours on ordinary screens.

## Books

![Books](../images/books.png)

EPUB books and PDF files, on a shelf kept in Documents › Books.

- **Home** shows what you are reading, your **reading goals**, what you want to read and what
  came lately. Set minutes a day and books a year in View › Reading Goals…; the streak counts
  the days you met it.
- The library shows **All**, **Want to Read**, **Finished**, books and PDFs, and your own
  collections, as covers or as a list.
- Turn pages with the arrow keys, by swiping, or by clicking at the side. Wide windows show two
  pages. Your place is kept for each book.
- **Appearance:** white, sepia, grey or night; size, font and line spacing.
- **Bookmarks, highlights in five colours or underlined, and notes**, which can be exported as
  text. Look Up a word in Dictionary from the menu of a selection.
- Search the whole book. Nothing in a book can load anything from the internet or run scripts.

## Preview

![Preview](../images/preview.png)

Preview opens pictures and PDF documents.

- **PDF:** one or two pages, thumbnails, the table of contents, highlights and notes, bookmarks
  and a contact sheet at the side; links and search (accents and hyphenated words don't
  matter). It opens where you stopped reading.
- **Mark up** (⇧⌘A): highlight in five colours, underline and strike through; shapes, arrows,
  speech bubbles, stars, a loupe that magnifies, text, sketches that become neat shapes, notes
  and your signature, drawn once with the mouse and kept. On a PDF they are saved into the file
  as real annotations, so other readers show them.
- **Pages:** rotate, delete and reorder by dragging; insert a blank page or pages from another
  document (Edit › Insert).
- **Pictures:** crop, resize, rotate, flip; Adjust Color (⌥⌘C) for exposure, contrast,
  highlights, shadows, saturation, temperature, tint, sepia and sharpness, shown as you move;
  Instant Alpha drags over a colour and makes it transparent.
- **The file itself:** Duplicate, Rename, Move To, Lock, Revert to Saved, Export (PNG, JPEG or
  WebP), Export as PDF, and a copy protected with a password.
- **Slideshow** (⇧⌘F) shows pages or pictures on the whole screen, one after another.
- **Info** (⌘I) shows what the camera wrote, where the picture was taken on a map, and keywords,
  which are kept as tags of the file.
- **Settings:** the background behind pages, one window per file, what 100% means, and the size
  documents open at.
- **Formats:** PNG, JPEG, WebP, SVG, GIF, TIFF, BMP, icons, HEIC, AVIF and JPEG XL.
- Documents and pictures are read by small locked-down helpers, so a malicious file cannot harm
  your computer through Preview.

## Text Editor

![Text Editor](../images/text-editor.png)

For rich text, as TextEdit, and for plain text, as for programs.

- **Rich text** is what a new document is (change it in Settings › New Document). The bar above
  the text sets the paragraph style, the font, its typeface and size, the colour of the letters
  and behind them, bold, italic, underline and strikethrough, the alignment (left, centre,
  justified, right), the line spacing and lists (bullets, dashes, numbers, checklists). The same
  is in **Format › Font**, **Text**, **Paragraph Style** and **List**, with **Copy Style** (⌥⌘C)
  and **Copy Ruler** (⌃⌘C).
- Rich text is saved as **RTF**, which TextEdit, Word, Pages and LibreOffice open, and RTF files
  from them open here with their fonts, sizes, colours, alignment, lists and links. Copying and
  pasting between apps keeps the formatting.
- **Format › Make Plain Text** (⇧⌘T) turns a document into plain text, after asking if it would
  lose its formatting; **Make Rich Text** goes the other way. **Save As…** offers both formats.
- Files keep their encoding, line endings, permissions and links. Saving is all or nothing, so a
  full disk never leaves half a file.
- **Unsaved work is kept** every two seconds and comes back after a crash or power cut.
- If another app changes the file, Text Editor shows it at once.
- Find and replace with whole words, case and regular expressions.
- Tabs, line numbers, wrapping, go to line, and indenting that follows the file. Large files
  (10 MB, 160,000 lines) open in under a second.
- **Print** (⌘P) and **Save as PDF**.
- **File › Duplicate** (⇧⌘S) makes an unsaved copy, as on the Mac; **Rename…** and **Move To…**
  change the file's name and place while it is open. **Save As…** is ⌥⇧⌘S.

## Calculator

![Calculator](../images/calculator.png)

Basic, Scientific, Programmer and Convert (⌘1 to ⌘4).

- Shows the whole expression as you type, and follows the order of operations.
- Counts with 38 digits, so 0.1 + 0.2 is exactly 0.3.
- **Programmer:** 8 to 64 bits, signed or not, in four bases; click a bit to flip it.
- **Convert:** 14 kinds of units and about 30 currencies, with rates from the European Central
  Bank, fetched only while currencies are shown.
- **History** (⌘Y) keeps the last 200 results.
- **View › Decimal Places** shows every result with as many digits after the point, or all
  there are. Edit has Copy and Paste.

## Clock

![Clock](../images/clock.png)

World Clock, Alarms, Stopwatch and Timers (⌘1 to ⌘4).

- **World Clock** knows some 500 cities, as clock tiles or on a world map that shows where it is
  day and night, with each city's sunrise and sunset.
- **Alarms** ring once or on chosen days, with a label, a sound and a snooze of your choice.
  Alarms ring with Do Not Disturb on, **and wake the computer from sleep**.
- **Stopwatch** with laps, as a dial or in digits, with the fastest and slowest lap marked.
- **Timers** run side by side and keep the lengths you used recently; a running timer shows in
  the menu bar.
- Alarms and timers ring even when Clock is closed.

## Weather

![Weather](../images/weather.png)

Up to 20 places, each under its own sky: warnings, the next 24 hours, ten days, and cards for
feels-like, UV, wind, sunrise and sunset, the moon, rain, humidity, visibility, pressure and air
quality. The moon card shows the phase, how much is lit, moonrise or moonset and the next full
moon, all worked out on your computer. Units follow your region; View chooses the temperature,
wind speed, rain and snow, pressure and distance one by one. Nothing is sent until you type a city; then the name, and later the
position rounded to about a kilometre, go to Open-Meteo.com. The first place also appears in the
menu bar.

## Dictionary

![Dictionary](../images/dictionary.png)

Some 147,000 English words with meanings, examples and a thesaurus, all on your computer.
**Look Up** is in the context menu of any text in Larkspur's apps, and ⌘Space defines words too.
**File › Add Dictionary** takes dictd dictionaries, such as FreeDict's translating dictionaries.
**All** (⌘1) shows what every source says about a word on one page, each under its name.

## Fonts

![Fonts](../images/fonts.png)

Every typeface with samples, all its characters, and its license. **Add** fonts with the + button
or by dragging files in; **turn off** a font to hide it from all apps.
**File › New Collection** (⌘N) makes a collection of your own; **Add to Collection** in the menu of
a font puts it there, and the collection's menu in the sidebar renames or deletes it.

## Screenshot

![The screenshot panel](../images/screenshot.png)

⇧⌘5 opens the panel: the whole screen, a window or an area, as a picture or a recording, with a
timer and a choice of where to save: a folder, the clipboard, a new message in Mail or Preview,
which opens the picture at once. ⇧⌘3 and ⇧⌘4 take pictures directly
([shortcuts](shortcuts.md#screenshots-and-recordings)). A thumbnail stays in the corner for five
seconds: click it to mark it up in Preview, or drag it into an app. Recordings are MP4, up to
60 frames a second, with the microphone if you want. No app can see your screen without asking.

## Software

![Software](../images/software.png)

Apps from Flathub. See [Installing apps](software.md).

## Snapshots

![Snapshots](../images/snapshots.png)

Your files as they were at any hour, day or week. See [Snapshots](updates.md#snapshots).

## Terminal

![Terminal](../images/terminal.png)

- Tabs and windows open in the same folder; titles show the folder, what runs and the size.
- **Window › Split Pane** (⌘D) shows the terminal twice, one above the other, as on the Mac: the
  upper part scrolls by itself, to read further up while the lower part goes on. Drag the line
  between them, or **Close Split Pane** (⇧⌘D).
- Command is for the app, Control for the shell. ⌥ arrows move by words, ⌘ arrows to the ends of
  the line.
- Find, 10,000 lines of history or more, links with ⌘-click, seven colour themes, any monospaced
  font, 24-bit colour and mouse support.
- Each command is marked as you press Return, as on the Mac: ⌘↑ and ⌘↓ go from one to the next,
  and **Select Between Marks** (⇧⌘A) takes one command with what it wrote. ⌘Home and ⌘End go to
  the top and the end.
- **File › New Command…** (⇧⌘N) runs one command in a window of its own.
- Closing a tab with something running asks first.
- **New Terminal at Folder** is in Home's context menu.

## Activity Monitor

![Activity Monitor](../images/activity-monitor.png)

What runs and what it uses: **CPU**, **GPU** (graphics load per process and per chip),
**Memory**, **Energy**, **Disk** and **Network**. Sort, search and choose columns; see all
processes, your own, the apps, or a tree. **Quit** or **Force Quit** any process; those of other
users need an administrator, and any signal can be sent. **Info** (⌘I) shows a process' memory,
statistics, open files and program. **Sample Process** watches each thread for three seconds and
says where it waits. **Show Deltas** (⌘J) counts from now on. The Dock icon can show CPU, CPU
history, memory, network or disk instead of the app's icon, and the CPU windows can stay on top.

## Disk Utility

![Disk Utility](../images/disk-utility.png)

- The toolbar has the Mac's tools: **First Aid**, **Partition** (a new part in the largest free
  space), **Erase**, **Restore** (write an image to it), and **Mount** or **Unmount**.
- **Erase** disks or partitions as exFAT, Btrfs, Ext4, NTFS or FAT32, encrypted if you like.
- **Partitions:** add, delete, rename, and resize with everything on them.
- **Check** and repair.
- **Images:** make new ones, open `.img` and `.iso` files, copy a disk to a file, and write an
  image to a stick.
- The disk Larkspur runs from is protected.

## Print Center

Everything waiting to be printed, on all printers or one, and what was printed before. Hold,
move ahead or cancel documents; add, rename, pause and remove printers. See
[Printing and PDF](printing.md).

## System Information

![System Information](../images/system-information.png)

What the computer is made of: processor (with its known security weaknesses), memory,
graphics and displays, disks, USB, sound, battery, temperatures, network, the system, apps and
drivers. **File › Save Report** saves it all as text.

## Logs

![Logs](../images/logs.png)

The system journal: messages from apps, the system and the kernel, warnings and errors, crashes,
and each start of the computer. Search all of it; **Show Only** keeps one program's messages.
As in the Console of the Mac, the search takes `process:name` for one program, `type:error`
(or `warning`, `notice`, `info`, `debug`) for one kind, and `-word` to leave out messages with a word.
Administrators see everything, others their own messages.
