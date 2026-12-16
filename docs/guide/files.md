# Files and folders

[Help](README.md) › Files and folders

**Files** shows your folders, disks, servers and the Trash. It also draws the desktop, and it is
the dialog every app uses to open and save.

![Files](../images/files.png)

## Views

- **Icons** (⌘1) with a size slider, **List** (⌘2) with columns you can choose, resize and sort
  by, and folders that unfold, and **Columns** (⌘3) with a preview of the selected file at the end.
- **View Options** (⌘J) sets the icon size, the sort order and what is shown.
- **The sidebar** holds favourites (drag folders in, out and around), recent files, disks,
  servers, the Trash and tags. ⌥⌘S hides it.
- **Show Path Bar** (⌥⌘P) and **Show Status Bar** (⌘/) are in the View menu.
- Names sort as people count: "File 2" comes before "File 10".

## Selecting, copying and moving

- Select with a click, a frame drawn around files, Shift or ⌘ for more, the arrow keys, or by
  typing the start of a name.
- **Drag** to move within a disk, or to copy to another disk. Hold ⌥ to copy instead, or ⌘ to
  move instead.
- ⌘C then ⌘V copies; ⌘C then ⌥⌘V moves.
- If a name is taken, Files asks whether to replace, keep both, merge folders, or stop. What is
  replaced goes to the Trash.
- Nothing is lost half way: a copy gets its name only when it is complete, and a file moved to
  another disk is removed only after the copy is safe.
- **Undo** (⌘Z) works for moving, renaming, new folders, tags and the Trash, 50 steps back.
- **Spring-loaded folders:** hold dragged files over a folder and it opens.
- Escape cancels any drag.

## Quick Preview

![Quick Preview](../images/quick-preview.png)

Select a file and press **Space** to look at it without opening an app: pictures, PDF pages,
films, text and folders. The preview follows the selection, so the arrow keys move through a
folder. Space again closes it.

## Get Info

⌘I shows a file's size, dates, name, tags, the app that opens it, who may read and change it,
and, for an app, who signed it.

## Tags

Seven colour tags are in the sidebar and in each file's menu. Click a tag in the sidebar to see
everything with it. Tags are kept with the file itself, where other Linux file managers find
them too.

## Searching

- ⌘F in a Files window searches your home folder, or only the folder you are in. Choose a kind
  (document, picture, film and so on) to narrow it.
- ⌘Space searches from anywhere. See [Search](desktop.md#search).

## The desktop

Files shows the Desktop folder on the wallpaper, with connected disks and servers.

- Icons stay where you put them, on every screen and after a restart. They can line up or sort
  themselves by name, kind, date, size or tags.
- **Use Stacks** (⌃⌘0, or right-click the desktop) gathers files of the same kind into stacks.
  Click a stack to open it.
- Everything that works in a window works on the desktop: dragging, renaming, Quick Preview,
  tags, undo and the menus.
- **Click the wallpaper** where no file lies to move all windows aside, and click it again to
  bring them back. Settings › Desktop & Dock turns this off.
- **Quitting Files** (⌘Q) closes its windows, and Files starts again at once, so the desktop
  stays.

![The desktop with stacks](../images/desktop-stacks.png)

## Archives

- **Compress** in a file's menu makes a ZIP file. **Compress with Password…** encrypts it with
  AES-256; the password is asked twice.
- **Double-click** an archive to unpack it next to itself. ZIP, TAR, 7z, RAR and many more work.
  An archive with a password asks for it.
- An archive that tries to write outside its folder is refused.

## Disks and servers

- Disks appear as they are plugged in. Eject them (⌘E) before unplugging.
- **Connect to Server** (⌘K) connects to SMB (Windows and most network drives), SFTP, WebDAV
  and FTP. It keeps favourite and recent servers, and lists servers it finds on the network.
- **Go to Folder** (⇧⌘G) completes paths as you type; Tab completes.

## The Trash

- ⌘Delete moves a file to the Trash; ⌥⌘Delete deletes it at once, after a question.
- Open the Trash from the Dock to put files back.
- **Empty Trash** (⇧⌘Delete) asks first.

## Applications and Utilities

![Applications](../images/applications.png)

**Applications** (⇧⌘A) shows every app. **Utilities** (⇧⌘U) holds the tools for looking after
the computer, such as Terminal and Activity Monitor. Apps installed from Flathub or Debian
packages appear there too. See [Installing apps](software.md).

## Opening and saving

The open and save dialog is Files itself, with the same sidebar, views, search and tags, in
every app, including Linux apps.

- When saving, click a file to borrow its name. Replacing a file asks first.
- **New Folder** works right in the dialog.
- ⇧⌘G goes to a folder by typing its path.

## Older versions of files

If snapshots are on, **Older Versions…** in a file's menu shows each moment the file was
different, and brings one back. See [Snapshots](updates.md#snapshots).
