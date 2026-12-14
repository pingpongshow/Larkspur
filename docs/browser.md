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

## Streaming services

Tried on 2026-12-14 without any account, on the mini PC and in the VMs. "Plays" means that the picture moved or sound ran.

| Service | Result |
| --- | --- |
| YouTube, Twitch, Kick, TED, Internet Archive, Dailymotion | Plays |
| Tubi, Plex and Pluto TV (live TV), CBS News, Al Jazeera, DW | Plays. Pluto needed an entry in the engine's list of sites (`image/webkit/patches/2-pluto.patch`), as it sends Safari a stream only Safari can play |
| Bandcamp; Apple Music and Deezer (samples) | Plays |
| Netflix, Prime Video | The site and its trailers play. Films are protected |
| Spotify, Disney+, Hulu, HBO Max, Apple TV, Peacock, Paramount+, Crunchyroll, ESPN | The site opens. More can't be seen without an account. Films and songs are protected, so they won't play |
| ABC News live | Doesn't play, with any name the browser gives itself. Probably protected, which is not proven |
| Vimeo, SoundCloud, BBC Sounds, Roku, France 24, NASA+, PBS | Not tried to the end: they wanted a proof of being human, an account, consent to their terms or to cookies, or showed no film |

The engine has no copy protection at all. Widevine (Google), PlayReady (Microsoft) and FairPlay (Apple) are only given to makers who sign a contract. `Protection.swift` answers pages with a proper "not supported", so players that can do without it go on.

### Ways to protected films

Looked into on 2026-12-14.

1. **A browser that has the licence, opened from ours.** Google Chrome brings Widevine for PCs and, since 2026, for ARM. It is on Flathub for both. Firefox brings it for PCs. This needs no contract of ours.
2. **Widevine in our browser.** WebKit has the place for it (`ENABLE_ENCRYPTED_MEDIA`, `ENABLE_THUNDER`): it calls 15 functions of a library `opencdm`, which we would write around Google's `libwidevinecdm.so`. The licence of that file says that nobody may use it without an agreement with Google. Google turned down at least one open-source browser (Metastream, 2019). So this comes only after an agreement.
3. Not an option: copies of the part that work with keys taken from a device (OpenWV and the like). That goes around the protection instead of using it.

A name server that filters advertisements can stop services that live on them. Plex did not play behind one, and did without it.

To find out why a page doesn't work, start the browser with `LARKSPUR_WEB_CONSOLE=1`. What the page reports then goes to its output.

## Limits

- No extensions.
- Films with copy protection (Netflix and others) don't play. They need a licensed part. The browser says so once for each service and offers another browser. See below.
- Pages can't be printed yet. This variant of WebKit has no way to do so.
- With two fingers the whole page is laid out larger. It is not a magnifying glass over a part of it.
- Films inside web pages that lie on the computer itself don't play.
