#!/usr/bin/env python3
"""Talk to a running window server (LARKSPUR_DEBUG=1).

mdbg.py stats | reset | windows | animating | cursor | screen | blur
mdbg.py shot OUT.png
"""
import os, socket, struct, sys, tempfile, time, zlib

RUNTIME = os.environ["XDG_RUNTIME_DIR"]

def send(command):
    s = socket.socket(socket.AF_UNIX)
    s.settimeout(5)
    s.connect(f"{RUNTIME}/larkspur-debug.sock")
    s.sendall(command.encode())
    return s.recv(65536).decode()

def display():
    """The server's Wayland socket: the newest one."""
    names = [n for n in os.listdir(RUNTIME) if n.startswith("wayland-") and not n.endswith(".lock")]
    return max(names, key=lambda n: os.stat(f"{RUNTIME}/{n}").st_mtime)

def pixels():
    """What is on screen: width, height and RGB bytes."""
    ppm = tempfile.mktemp(suffix=".ppm", dir=RUNTIME)
    send(f"screenshot {ppm}")
    deadline = time.time() + 5
    while not os.path.exists(ppm):
        if time.time() > deadline:
            sys.exit("no screenshot after 5 s")
        time.sleep(0.02)
    data = open(ppm, "rb").read()
    os.unlink(ppm)
    _, size, _, rgb = data.split(b"\n", 3)
    return (*map(int, size.split()), rgb)

def shot(out):
    """Saves what is on screen and returns it like `pixels`."""
    w, h, rgb = picture = pixels()
    rows = b"".join(b"\0" + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    with open(out, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(rows, 6)) + chunk(b"IEND", b""))
    return picture

if __name__ == "__main__":
    if sys.argv[1] == "shot":
        shot(sys.argv[2])
    else:
        print(send(" ".join(sys.argv[1:])), end="")
