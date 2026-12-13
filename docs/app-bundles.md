# Apps as one folder

An app for Larkspur can be one folder whose name ends with `.app`. People see it as one thing: they drag it
into **Applications** to install it and into the **Trash** to remove it. Programs that come as Debian packages or
from Flathub appear in Applications as well, but stay where their packages put them.

## What is in it

It is laid out like an app for the Mac, with the programs in folders of their own:

```
Notes.app/
  Contents/
    Info.plist
    Linux-x86_64/Notes       the program for Intel and AMD processors
    Linux-aarch64/Notes      the one for ARM processors
    Linux/Notes              a script that runs on both, used if there is no other
    Libraries/               libraries that come with it
    Resources/Icon.svg       or Icon.png, at least 512 by 512
    Resources/de.lproj/InfoPlist.strings   its name in other languages
```

`Info.plist` is an XML or binary property list. These keys are used:

| Key | What it is |
|---|---|
| `CFBundleIdentifier` | Like `com.example.notes`. Letters, digits, `.`, `-` and `_` |
| `CFBundleName`, `CFBundleDisplayName` | What people see in the Dock and the search |
| `CFBundleExecutable` | The name of the program; its windows should have it as their app id |
| `CFBundleShortVersionString`, `NSHumanReadableCopyright` | Shown in Get Info |
| `CFBundleIconFile` | The icon in `Resources` |
| `CFBundleDocumentTypes` | With `CFBundleTypeName`, `CFBundleTypeExtensions` and `CFBundleTypeMIMETypes`: what it opens |
| `CFBundleURLTypes` | With `CFBundleURLSchemes`: addresses that it opens |
| `LarkspurKeywords` | More words that the search finds it by |
| `LarkspurNeedsTerminal` | True for a program that is used in a terminal |

`kit/make-app.sh` makes one from a finished program:

```bash
kit/make-app.sh .build/release/Notes "Notes" com.example.notes --icon Icon.svg --version 1.0 --opens "Note:note"
```

Our own libraries are in `/usr/lib/larkspur/lib`. They can still change until version 1.0, and an app has to be
built again then.

## How the system gets to know it

The **launch service** (`LaunchService` in `system/`, run by the shell) looks at `/Applications`, `/Applications/Utilities`
and `~/Applications`, and at apps elsewhere once they were opened. For each one it writes a description that all Linux
programs understand to `~/.local/share/larkspur/apps`. So the Dock, the search, Open With and programs of other makers know
an app a moment after it was put there. Kinds of documents that nobody else knows are added too.

- These descriptions count least, so an app cannot take the place of one that came with the system.
- Nothing in `Info.plist` is trusted: names become one line of text, and the program must be inside the app.
- `/Applications` may be changed by those who may administer the computer (the group `sudo`). For everybody else
  an app that is dragged there goes to their own `~/Applications`, which the folder shows too.

## Before it runs for the first time

Larkspur asks once before it opens an app that did not come with the system or from a store, and again when its program has
changed. The same goes for launchers (`.desktop` files) outside the usual folders, as a download could be one.
There are no signatures yet, so it cannot tell who made an app.
