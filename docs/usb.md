# USB test system

A complete Larkspur system that a PC starts from a USB stick. It does not use
or change the PC's own drives. It is for testing, not for daily use.

| Step | Command, on the Mac |
|---|---|
| Build | `image/usb/build.sh`, or `image/usb/build.sh arm64` for ARM PCs |
| Try it in an emulated PC (slow) | `image/usb/boot-test.sh start`, then `shot`, `ssh`, `stop` (`ARCH=arm64` in front for ARM) |
| Write a stick, **erasing it** | `sudo image/usb/write.sh DISK BYTES`, with `arm64` at the end for ARM |
| Find a running PC | `image/usb/connect.sh` |
| Log in | `image/usb/connect.sh ssh` |
| See and use its screen | `image/usb/connect.sh screen` |
| Run tests on it | `image/usb/test.sh session_test material_test` |
| Run a whole new image in its memory | `image/usb/memory.sh` |

`HOST=192.168.1.20` in front of a command names the PC by address.

- **`memory.sh`** sends the image from `image/os/build.sh x86-64` to a PC that runs from the stick and changes over
  to it. No drive is written to, and a restart brings back the stick. It needs about 8 GB of memory. The kernel
  stays that of the stick, so a new kernel has to be tried another way.
- **Getting in:** only the key in `image/dev-vm/.local` opens it. The remote
  desktop listens inside the PC only and travels through SSH.
- **Kept on the stick:** Wi-Fi networks, logs, its identity and the remote
  desktop password. Everything else is forgotten at a restart.
- **Secure Boot** can stay on: it uses Debian's signed start programs and kernel.
- **No monitor:** one connector then acts as a 1920x1080 screen. Not yet tried.
- **The lock screen's password is `larkspur`.** The system logs in by itself when it starts. After Log Out, the same password
  gets back in. SSH takes no password, only the key.
- Anyone at the PC's keyboard can do everything, so do not leave it unattended.

## First run on real hardware (2026-12-12)

Mini PC: Ryzen 5 3500U, Vega 8, 3440x1440 at 60 Hz over HDMI, 1x, network
cable. `session_test` and `material_test` passed completely.

| | Median | 95% within | Worst |
|---|---|---|---|
| Blur update | 1.1 ms | 1.4 ms | 1.6 ms |
| Drawing a frame while dragging over blur | 0.9 ms | 1.8 ms | 2.2 ms |
| Time between frames, same drag (ideal 16.7) | 16.7 ms | 17.1 ms | 17.2 ms |

Both open points of that day are settled (2026-12-14): the long frames were those in which the test itself
took a picture of the screen. Without that, the longest takes 5.5 ms. More in [audit.md](audit.md).

Open:
- Starting without a monitor and Apple's Screen Sharing are untried. For Wi-Fi, sound and sleep see
  [phase1.md](phase1.md).
