# Phase 3 status

*Last updated 2026-12-13. See [PLAN.md](../PLAN.md) section 9 for the steps.*

| Step | Status |
|---|---|
| 1. Files | **Built**, see below |
| 2. Search | **Built**, see below |
| 3. Mission Control and Spaces | Next |
| 4. Notifications, Control Center, menu bar extras | |
| 5. Settings | |
| 6. Login and lock screen | |
| 7. Terminal, text editor, Preview, Screenshot, Activity Monitor | |
| 8. App bundles and launch service | |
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
- **Servers** (SMB, SFTP, WebDAV, FTP) through GNOME's `gvfs`, with our own window for address,
  name and password. Passwords are not kept yet; that comes with Settings.
- **Previews** are made by a process of its own, which may use little memory and time, so a damaged picture
  cannot take Files down. They are kept where all Linux desktops keep them (`~/.cache/thumbnails`).
- Screen readers read all of it.

### Not done

- Several folders as tabs in one window.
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

## The parts behind it

`system/` is a new package that the shell and our apps share: kinds of files, icons, the trash, copying,
starting apps, D-Bus, settings. The toolkit gained dragging files out of an app, tables whose header
can be used by other views, and alerts with fields.
