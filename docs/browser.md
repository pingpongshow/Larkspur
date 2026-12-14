# The browser

Our own, on LarkspurKit. Only the engine that reads and draws pages is ready-made: WebKit, the one of Safari, in its variant without any toolkit (WPE).

| Folder | What is in it |
|---|---|
| `image/webkit` | Builds WebKit from its released source, with our changes in `patches`, as a Debian package |
| `web` | Pages in our windows: pictures, mouse, keys, touch, clipboard, questions, downloads. A library that other apps can use, too |
| `apps/Browser` | The app |
| `tests/web_browser_test.py` | Uses everything on the screen, against a site of its own |

## What it can do

- One toolbar: sidebar, back, forward, the address field in the middle, downloads, share, new tab, all tabs.
- The address field shows the name of the site. While one writes it completes known addresses and proposes bookmarks, history and words from the search engine.
- Tabs of the same width, a row only if there are two. Closed ones come back with Shift-Command-T. All tabs as pictures with Shift-Command-\\. Groups of tabs in the sidebar.
- Bookmarks with folders, also from and to the files that other browsers write. Pages to read later. History.
- A reader that shows only the article, with its own letters and colors.
- Two fingers go back and forward, or make the page larger. Find, zoom for each site, full screen, sound off for one tab.
- Passwords in the keyring, strong ones proposed, filled in on a click.
- Private windows, permissions for each site, followers across sites blocked, with a report.

## How the pictures get on the screen

WebKit draws each page in a process of its own, into memory of the graphics chip. We draw that memory into our window without copying it. On the mini PC at 3440x1440 and 100 Hz, shares of one core for browser, page and window server: scrolling 35, 14 and 14 %, a 4K film with 60 pictures a second 30, 9 and 9 %.

Drivers in virtual machines don't name the layouts of their memory. Then the driver chooses one.

## Safety

- The processes for pages and for the network run locked in (`bubblewrap`): no home folder, no other processes. Each site has a process of its own.
- **The address one sees is that of the page one sees.** WebKit already tells the next address while the old page still shows. Passwords, questions and permissions go by the page that shows (`cw_page_address`).
- Passwords are only offered over a protected connection to exactly the same site, never in frames, not to a site with a bad certificate even if it is visited anyway, and only after the user did something in the page.
- Our scripts run where those of the page can't see them.
- Names of downloads come from sites: no folders, no hidden files, no invisible characters, nothing is overwritten.
- Files of the computer are closed to sites. Other apps are opened only after a question.
- A private window has its own storage, in memory only. It leaves nothing in history, icons, settings or passwords.
- The reader takes only text and pictures, without any script, and in a page that may not run any.

## Updating WebKit

WebKit has security releases every few weeks. They must be built, tested and shipped within days:

1. Put the new version and its checksum into `image/webkit/build.sh`; see whether `patches` still apply.
2. Build it in both VMs (2 to 4 hours each), then `image/webkit/collect.sh`.
3. `test-all.sh` runs the tests of `web` and `apps/Browser`; look at some real sites.
4. Build and publish the images.

## Limits

- No extensions.
- Films with copy protection (Netflix and others) don't play. They need a licensed part. Firefox from Software can play them.
- Pages can't be printed yet. This variant of WebKit has no way to do so.
- With two fingers the whole page is laid out larger. It is not a magnifying glass over a part of it.
- Films inside web pages that lie on the computer itself don't play.
