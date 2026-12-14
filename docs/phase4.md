# Phase 4: release 1.0

What is ours to build is built. What needs other people is not done: outside reviews of security, accessibility and the law, and a public test.

| Part of the plan | State | Where it is described |
|---|---|---|
| Updates to a second system slot, with automatic return | Built | [updates.md](updates.md) |
| Recovery, hourly snapshots, backup disk | Built | [updates.md](updates.md), [snapshots.md](snapshots.md) |
| Permissions: camera, microphone, screen, files, apps that open at login | Built | [permissions.md](permissions.md) |
| Software, an app for Flathub; containers for those who write programs | Built | [software.md](software.md) |
| Newer kernel, Mesa and firmware from Debian backports | Built into the image | section 3.3 of [the plan](../PLAN.md) |
| Audit of our own | Begun | [audit.md](audit.md) |
| Outside security review | Open: needs somebody from outside | |
| Accessibility review | Open: needs people who depend on it | [accessibility.md](accessibility.md) has what they can start with |
| Legal review: the name, artwork, licenses, Flathub as the store | Open: needs a lawyer | |
| Public test with 20 people | Open: needs a place to download from, and a key for updates that is kept safe | |

## Sleep

The computer sleeps by itself after 15 minutes without input on battery; on mains only if that is chosen (Settings › Lock Screen). Displays go dark first. It stays awake while an app plays or records sound, while a program says that it works (`systemd-inhibit`), and while somebody looks on from elsewhere. If it must stay awake, it looks again every minute. The live system never sleeps by itself, as it may be installing.
