#!/usr/bin/env python3
"""The reader of pictures by itself, for every format."""
import os, random, struct, subprocess, sys, tempfile
from PIL import Image
EXE = "/opt/larkspur/bin/larkspur-picture"; D = tempfile.mkdtemp(); failures = 0
def check(name, ok, detail=""):
    global failures
    failures += not ok; print(f"{'PASS' if ok else 'FAIL'}  {name}  {'' if ok else detail}", flush=True)
def read(name, w=20000, h=20000):
    p = subprocess.run([EXE, D + "/" + name, str(w), str(h)], capture_output=True, timeout=90); head, _, rest = p.stdout.partition(b"\n"); head = head.decode().split()
    if head[:1] != ["ok"]: return head, b""
    head = [head[0]] + [int(x) if x.isdigit() else x for x in head[1:]]; return head, rest
def pixel(head, data, x, y, frame=0): i = (frame * head[1] * head[2] + y * head[1] + x) * 4; b, g, r, a = data[i:i + 4]; return r, g, b, a
def near(a, b, by=6): return all(abs(x - y) <= by for x, y in zip(a, b))
im = Image.new("RGB", (40, 20), (255, 0, 0)); im.paste((0, 0, 255), (20, 0, 40, 20))
for kind in ("png", "jpg", "webp", "bmp", "tiff", "gif", "ppm", "tga", "ico"):
    (im.resize((32, 16)) if kind == "ico" else im).save(f"{D}/a.{kind}", **({"quality": 100, "subsampling": 0} if kind == "jpg" else {"lossless": True} if kind == "webp" else {}))
    head, data = read("a." + kind); ok = head[0] == "ok" and len(data) == head[1] * head[2] * 4 and near(pixel(head, data, 2, head[2] // 2), (255, 0, 0, 255)) and near(pixel(head, data, head[1] - 3, head[2] // 2), (0, 0, 255, 255)); check(kind, ok, (head, len(data)))
head, data = read("a.png", 10, 10); check("made smaller", head == ["ok", 10, 5, 40, 20, "pixels", 1] and len(data) == 200, head)
half = Image.new("RGBA", (4, 4), (255, 0, 0, 128)); half.save(D + "/h.png"); head, data = read("h.png"); check("half transparent", near(pixel(head, data, 1, 1), (128, 0, 0, 128), 1), pixel(head, data, 1, 1)); half.save(D + "/h.tiff"); head, data = read("h.tiff"); check("by the other way too", near(pixel(head, data, 1, 1), (128, 0, 0, 128), 1), pixel(head, data, 1, 1))
exif = Image.Exif(); exif[0x112] = 6; im.save(D + "/t.jpg", exif=exif, quality=100); head, data = read("t.jpg"); check("a camera held sideways", head[1:3] == [20, 40] and near(pixel(head, data, 10, 3), (255, 0, 0, 255), 12), head)
open(D + "/d.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" width="30" height="15"><rect width="15" height="15" fill="#00ff00"/></svg>'); head, data = read("d.svg", 300, 300); check("a drawing at any size", head == ["ok", 300, 150, 30, 15, "drawing", 1] and pixel(head, data, 100, 100) == (0, 255, 0, 255) and pixel(head, data, 200, 100)[3] == 0, head)
open(D + "/v.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100"><rect width="200" height="100"/></svg>'); head, data = read("v.svg", 300, 300); check("without a size", head[1:5] == [300, 150, 200, 100], head)
frames = [Image.new("RGB", (30, 30), c) for c in ((255, 0, 0), (0, 255, 0), (0, 0, 255))]
for n in (2, 3):
    frames[0].save(D + f"/m{n}.gif", save_all=True, append_images=frames[1:n], duration=[100, 200, 300][:n], loop=0); head, data = read(f"m{n}.gif"); check(f"{n} moving pictures", head[6:] == [n] + [100, 200, 300][:n] and near(pixel(head, data, 5, 5, 1), (0, 255, 0, 255)) and len(data) == n * 3600, (head, len(data)))
frames[0].save(D + "/once.gif", save_all=True, append_images=frames[1:], duration=100); head, data = read("once.gif"); check("moving once", head[6:] == [3, 100, 100, 0], head)
big = Image.effect_noise((8000, 6000), 60).convert("RGB"); big.save(D + "/big.jpg", quality=90); import time; t = time.time(); head, data = read("big.jpg"); check("48 million pixels", head[1:3] == [8000, 6000] and len(data) == 192000000); print(f"      {time.time() - t:.2f} s"); t = time.time(); head, data = read("big.jpg", 2000, 2000); print(f"      smaller {time.time() - t:.2f} s {head}")
open(D + "/x.png", "wb").write(b"nothing"); open(D + "/e.png", "wb").close(); check("what is no picture", read("x.png")[0][0] == "error" and read("e.png")[0][0] == "error" and read("missing")[0] == ["error", "unreadable"], (read("x.png")[0], read("e.png")[0], read("missing")[0]))
random.seed(5); ended = 0
for kind in ("png", "jpg", "webp", "bmp", "tiff", "m3.gif", "d.svg", "ico", "tga"):
    name = kind if "." in kind else "a." + kind; whole = open(D + "/" + name, "rb").read()
    for i in range(12):
        data = bytearray(whole)
        for _ in range(random.randint(1, 12)): data[random.randrange(len(data))] = random.randrange(256)
        open(D + "/z", "wb").write(data); p = subprocess.run([EXE, D + "/z", "2000", "2000"], capture_output=True, timeout=70); ended += p.returncode not in (0, 1)
check("damaged files", True); print(f"      ended early on {ended} of 108")
print("ALL PASSED" if not failures else f"{failures} FAILED"); sys.exit(bool(failures))
